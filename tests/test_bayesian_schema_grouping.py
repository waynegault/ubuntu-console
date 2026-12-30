"""Schema/grouping tests for the Bayesian preregistration gaps.

Preregistered readiness needs, per case: depth recorded, build
provenance, stddev recorded, and a group key (box, model, depth) so
grouped leave-one-out can hold out a whole group.  These tests pin:
old history records (none of the new fields) still read back with the
fields honestly absent; new records derive stddev from the recorded
samples and a group only when box+depth are known; grouped LOO holds
out every observation sharing the group (and the candidate name), so a
same-group twin cannot teach the held-out answer.  Advisory only:
nothing here lets the surrogate decide certification.
"""

from __future__ import annotations

import json
import statistics
from pathlib import Path

import pytest
from pydantic import ValidationError

from tools.autotune.history import SecondPosition, build_record, read_records
from tools.autotune.models import SurrogateCandidate, SurrogateObservation
from tools.autotune.priors import validate_surrogate_loo


def test_old_history_record_reads_with_new_fields_absent(tmp_path: Path) -> None:
    path = tmp_path / "history.jsonl"
    path.write_text(
        json.dumps(
            {
                "schema_version": 1,
                "ts_utc": "2026-12-15T13:25:00Z",
                "box": "asus-n1n-rtx-spark",
                "model": "m.gguf",
                "ctx": 32768,
                "batch": 1024,
                "ubatch": 256,
                "samples": [50.0, 51.0],
                "median": 50.5,
                "second_position": {"state": "measured", "tps": 50.0, "drift_pct": 1.0},
                "meas_state": "certified",
            }
        )
        + "\n",
        encoding="utf-8",
    )
    (record,) = read_records(str(path))
    # Absent, not defaulted into existence: readiness counts must see 0.
    assert record.depth is None
    assert record.engine_build == ""
    assert record.group == ""
    assert record.stddev_tps is None


def test_new_record_derives_stddev_and_group() -> None:
    samples = [50.0, 52.0, 51.0, 53.0, 49.0]
    record = build_record(
        model="m.gguf",
        box="asus-n1n-rtx-spark",
        ctx=32768,
        batch=1024,
        ubatch=256,
        samples=samples,
        second_position=SecondPosition(state="measured", tps=50.0, drift_pct=1.0),
        meas_state="certified",
        depth=8192,
        engine_build="1.2.0-dev (build 13729, commit a7309679f)",
    )
    assert record.stddev_tps == pytest.approx(statistics.stdev(samples), abs=1e-3)
    assert record.group == "asus-n1n-rtx-spark|m.gguf|depth=8192"
    assert record.engine_build.startswith("1.2.0-dev")


def test_group_not_derived_without_depth() -> None:
    """Unknown depth must not pool into a fabricated group."""
    record = build_record(
        model="m.gguf",
        box="asus-n1n-rtx-spark",
        ctx=32768,
        batch=1024,
        ubatch=256,
        samples=[50.0, 51.0],
        second_position=SecondPosition(state="not-run"),
        meas_state="certified",
        engine_build="build-x",
    )
    assert record.depth is None
    assert record.group == ""


def test_observation_group_key_rules() -> None:
    full = SurrogateObservation(
        name="c1",
        mean_tps=50.0,
        certified=True,
        box="asus-n1n-rtx-spark",
        depth=0,
        engine_build="build-x",
    )
    assert full.group_key == "asus-n1n-rtx-spark|c1|depth=0"
    explicit = SurrogateObservation(name="c1", group="g1")
    assert explicit.group_key == "g1"
    bare = SurrogateObservation(name="c1", mean_tps=50.0)
    assert bare.group_key == ""
    with pytest.raises(ValidationError):
        SurrogateObservation(name="c1", depth=-1)


def _loo_fixture() -> tuple[list[SurrogateCandidate], list[SurrogateObservation]]:
    candidates = [
        SurrogateCandidate(
            name=f"c{i}",
            features={"x": float(i)},
            prior_mean_tps=100.0,
            prior_weight=1.0,
            prior_sd_tps=5.0,
        )
        for i in range(6)
    ]
    observations = [
        SurrogateObservation(
            name=f"c{i}",
            mean_tps=100.0,
            stddev_tps=1.0,
            certified=True,
            box="box-a",
            depth=0,
            engine_build="build-x",
            group=f"box-a|m{i}|depth=0",
        )
        for i in range(6)
    ]
    return candidates, observations


def test_grouped_loo_scores_one_row_per_group() -> None:
    candidates, observations = _loo_fixture()
    # A certified twin in c0's group (different config name in the same
    # group is represented by a second c0 observation) must not create a
    # second scored row, and must be held out with the group.
    observations.append(
        SurrogateObservation(
            name="c0",
            mean_tps=100.0,
            stddev_tps=1.0,
            certified=True,
            box="box-a",
            depth=0,
            engine_build="build-x",
            group="box-a|m0|depth=0",
        )
    )
    result = validate_surrogate_loo(candidates, observations, baseline_tps=100.0, min_n=30)
    assert result.verdict == "insufficient-data"  # 6 groups < preregistered 30
    assert result.n == 6
    assert {row.group for row in result.rows} == {f"box-a|m{i}|depth=0" for i in range(6)}
    assert result.as_dict()["rows"][0]["group"].startswith("box-a|")


def test_grouped_loo_twin_cannot_teach_held_out_answer() -> None:
    """A wild same-group twin must not move the held-out prediction.

    Falsifier: with name-only holdout, a provisional twin under a
    different candidate name but the same group would stay in the fit
    and drag the prediction; grouped holdout removes it, so the
    prediction equals the no-twin prediction.
    """
    candidates, observations = _loo_fixture()
    clean = validate_surrogate_loo(candidates, observations, baseline_tps=100.0)
    poisoned = [
        *observations,
        SurrogateObservation(
            name="c1",
            mean_tps=400.0,
            stddev_tps=1.0,
            certified=False,
            box="box-a",
            depth=0,
            engine_build="build-x",
            group="box-a|m0|depth=0",
        ),
    ]
    dirty = validate_surrogate_loo(candidates, poisoned, baseline_tps=100.0)
    clean_c0 = next(row for row in clean.rows if row.name == "c0")
    dirty_c0 = next(row for row in dirty.rows if row.name == "c0")
    assert dirty_c0.predicted_mean_tps == pytest.approx(clean_c0.predicted_mean_tps)
