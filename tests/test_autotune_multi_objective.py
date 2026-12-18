"""Hermetic tests for multi-objective, depth-aware autotune scoring.

Pure logic: no GPU, no llama-bench, no I/O. The ASUS flip case uses
Wayne's measured tg figures (base 266.1 -> q8kv 200.4 across depths);
pp/headroom/load values there are illustrative fixtures, not claims.
"""

from __future__ import annotations

import json
import math
from typing import Any

import pytest

from tools.autotune.depth_probe import DepthProbeRecord
from tools.autotune.multi_objective import (
    CandidateMeasurement,
    ObjectiveWeights,
    ScoringConstraints,
    measurements_from_depth_records,
    score_candidates,
)

GIB = float(1 << 30)


def _m(name: str, depth: int = 8192, **over: Any) -> CandidateMeasurement:
    values: dict[str, Any] = {
        "pp_tps": 10_000.0,
        "tg_tps": 200.0,
        "memory_headroom_bytes": 8 * GIB,
        "load_time_s": 10.0,
        "fits_memory": True,
    }
    values.update(over)
    return CandidateMeasurement(name=name, depth=depth, **values)


def test_asus_depth_flip_reported_not_averaged() -> None:
    result = score_candidates(
        [
            _m("base", 0, pp_tps=20_000.0, tg_tps=266.1, memory_headroom_bytes=10 * GIB),
            _m("q8kv", 0, pp_tps=19_000.0, tg_tps=257.5, memory_headroom_bytes=11 * GIB),
            _m("base", 8192, pp_tps=13_800.0, tg_tps=197.7, memory_headroom_bytes=10 * GIB),
            _m("q8kv", 8192, pp_tps=14_500.0, tg_tps=200.4, memory_headroom_bytes=11 * GIB),
        ]
    )
    assert result.winners_by_depth == {0: "base", 8192: "q8kv"}
    assert result.depth_disagreement is True
    assert any("not averaged" in r for r in result.disagreement_reasons)
    payload = result.as_dict()
    assert "aggregate" not in payload and "overall_winner" not in payload
    json.dumps(payload)  # JSON-ready, no NaN/inf leaking through


def test_explicit_weights_change_ranking_and_are_reported() -> None:
    rows = [_m("decode", pp_tps=5_000.0, tg_tps=300.0), _m("prefill", pp_tps=20_000.0, tg_tps=150.0)]
    tg_heavy = score_candidates(rows, weights=ObjectiveWeights(pp_tps=0, tg_tps=1, memory_headroom_bytes=0, load_time_s=0))
    pp_heavy = score_candidates(rows, weights=ObjectiveWeights(pp_tps=2, tg_tps=0, memory_headroom_bytes=0, load_time_s=0))
    assert tg_heavy.per_depth[0].winner == "decode"
    assert pp_heavy.per_depth[0].winner == "prefill"
    assert pp_heavy.weights["pp_tps"] == 1.0
    assert math.isclose(sum(tg_heavy.weights.values()), 1.0)


def test_missing_objective_flagged_never_invented() -> None:
    result = score_candidates([_m("complete"), _m("no-load", load_time_s=None, tg_tps=999.0)])
    depth = result.per_depth[0]
    flagged = next(s for s in depth.scores if s.name == "no-load")
    assert flagged.score is None
    assert flagged.missing_objectives == ("load_time_s",)
    assert depth.certified_ranking == ("complete",)
    assert depth.pareto_frontier == ("complete",)


@pytest.mark.parametrize("bad", [math.nan, math.inf, -math.inf, 0.0, -1.0, "fast", True])
def test_unusable_objective_values_are_unmeasured(bad: Any) -> None:
    result = score_candidates([_m("bad", tg_tps=bad), _m("good")])
    flagged = next(s for s in result.per_depth[0].scores if s.name == "bad")
    assert flagged.score is None
    assert flagged.missing_objectives == ("tg_tps",)
    assert result.per_depth[0].winner == "good"


@pytest.mark.parametrize(
    ("over", "reason"),
    [
        ({"fits_memory": False}, "does not fit"),
        ({"fits_memory": None}, "memory fit unknown"),
        ({"provisional": True}, "provisional"),
    ],
)
def test_hard_constraints_exclude_from_certified_ranking(over: dict[str, Any], reason: str) -> None:
    result = score_candidates([_m("fast-but-gated", tg_tps=999.0, **over), _m("eligible")])
    depth = result.per_depth[0]
    gated = next(s for s in depth.scores if s.name == "fast-but-gated")
    assert gated.score is not None  # shown for diagnosis...
    assert gated.certified_eligible is False  # ...but never certified
    assert any(reason in r for r in gated.exclusion_reasons)
    assert depth.certified_ranking == ("eligible",)
    assert depth.pareto_frontier == ("eligible",)


def test_min_depth_gates_shallow_depth() -> None:
    rows = [_m("a", 0, tg_tps=300.0), _m("b", 0), _m("a", 8192, tg_tps=300.0), _m("b", 8192)]
    result = score_candidates(rows, constraints=ScoringConstraints(min_depth=8192))
    assert result.winners_by_depth == {0: None, 8192: "a"}
    shallow = result.per_depth[0]
    assert shallow.certified_ranking == () and shallow.pareto_frontier == ()
    assert all(any("below minimum" in r for r in s.exclusion_reasons) for s in shallow.scores)
    assert result.depth_disagreement is True


def test_pareto_frontier_keeps_tradeoffs_drops_dominated() -> None:
    result = score_candidates(
        [
            _m("balanced"),
            _m("dominated", pp_tps=9_000.0, tg_tps=190.0, memory_headroom_bytes=7 * GIB, load_time_s=12.0),
            _m("decode-king", pp_tps=8_000.0, tg_tps=260.0, memory_headroom_bytes=6 * GIB, load_time_s=14.0),
        ]
    )
    assert set(result.per_depth[0].pareto_frontier) == {"balanced", "decode-king"}


def test_identical_candidates_both_on_frontier_and_tie_names_no_winner() -> None:
    result = score_candidates([_m("a"), _m("b")])
    depth = result.per_depth[0]
    assert set(depth.pareto_frontier) == {"a", "b"}
    assert depth.tie is True and depth.winner is None


def test_normalisation_is_per_depth_never_pooled() -> None:
    result = score_candidates(
        [
            _m("x", 0, tg_tps=100.0),
            _m("y", 0, tg_tps=200.0),
            _m("x", 8192, tg_tps=80.0),
            _m("y", 8192, tg_tps=40.0),
        ]
    )
    shallow = next(s for s in result.per_depth[0].scores if s.name == "x")
    deep = next(s for s in result.per_depth[1].scores if s.name == "x")
    assert shallow.components["tg_tps"] == 0.5
    # Best at its own depth scores 1.0 even though 80 < 100 absolutely:
    # depths are separate populations, so no pooled reference exists.
    assert deep.components["tg_tps"] == 1.0


def test_candidate_absent_at_a_depth_is_flagged_there() -> None:
    result = score_candidates([_m("both", 0), _m("both", 8192), _m("shallow-only", 0)])
    deep = result.per_depth[1]
    absent = next(s for s in deep.scores if s.name == "shallow-only")
    assert absent.score is None
    assert set(absent.missing_objectives) == {"pp_tps", "tg_tps", "memory_headroom_bytes", "load_time_s"}
    assert deep.winner == "both"


def test_headroom_and_load_time_actually_count() -> None:
    result = score_candidates(
        [
            _m("roomy-fast-load", memory_headroom_bytes=16 * GIB, load_time_s=5.0),
            _m("tight-slow-load", memory_headroom_bytes=2 * GIB, load_time_s=40.0),
        ]
    )
    depth = result.per_depth[0]
    assert depth.winner == "roomy-fast-load"
    winner = next(s for s in depth.scores if s.name == "roomy-fast-load")
    assert winner.components["memory_headroom_bytes"] == 1.0
    assert winner.components["load_time_s"] == 1.0
    assert winner.score is not None and 0.0 < winner.score <= 1.0


def test_invalid_inputs_raise() -> None:
    with pytest.raises(ValueError, match="at least one"):
        score_candidates([])
    with pytest.raises(ValueError, match="duplicate"):
        score_candidates([_m("a"), _m("a")])
    with pytest.raises(ValueError, match="depth"):
        score_candidates([_m("a", depth=-1)])
    with pytest.raises(ValueError, match="name"):
        score_candidates([_m("  ")])
    with pytest.raises(ValueError, match="min_depth"):
        score_candidates([_m("a")], constraints=ScoringConstraints(min_depth=-1))


@pytest.mark.parametrize(
    "weights",
    [
        ObjectiveWeights(pp_tps=0, tg_tps=0, memory_headroom_bytes=0, load_time_s=0),
        ObjectiveWeights(tg_tps=-1.0),
        ObjectiveWeights(tg_tps=math.nan),
        ObjectiveWeights(tg_tps=True),  # type: ignore[arg-type]  # bool must be rejected, not read as 1.0
    ],
)
def test_invalid_weights_raise(weights: ObjectiveWeights) -> None:
    with pytest.raises(ValueError, match="weight"):
        score_candidates([_m("a")], weights=weights)


def _record(test: str, depth: int, mean: float) -> DepthProbeRecord:
    return DepthProbeRecord(
        test=test, depth=depth, n_prompt=512 if test == "pp" else 0,
        n_gen=128 if test == "tg" else 0, mean_tps=mean, stddev_tps=1.0, reps=3,
    )


def test_adapter_from_depth_records_keeps_unmeasured_unmeasured() -> None:
    rows = measurements_from_depth_records(
        "base",
        [_record("pp", 0, 20_000.0), _record("tg", 0, 266.1), _record("tg", 8192, 197.7)],
        fits_memory=True,
    )
    assert [(r.depth, r.pp_tps, r.tg_tps) for r in rows] == [(0, 20_000.0, 266.1), (8192, None, 197.7)]
    # Headroom/load were not supplied: flagged missing, never invented.
    result = score_candidates(rows)
    assert all(s.score is None for d in result.per_depth for s in d.scores)
    assert "memory_headroom_bytes" in result.per_depth[0].scores[0].missing_objectives
    assert "pp_tps" in result.per_depth[1].scores[0].missing_objectives
