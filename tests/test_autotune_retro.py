"""Hermetic tests for the autotune retrospective (``tools.autotune retro``).

Every expected value below is stated by a criterion, not read off the implementation:

* the gate's boundaries are the ones ``scripts/autotune-model.sh``
  (``_p1_certifies_without_p2``) applies — trimmed spread **at or below** the strict bound,
  rate **at or above** the floor;
* ``summarise`` is the median plus a nearest-rank 90th percentile, arithmetically defined;
* the coefficient of variation is sample standard deviation over the mean, and its expected
  value is worked out in the test from the five samples, not from a run.
"""

from __future__ import annotations

import json
import logging
import math
import re
from pathlib import Path

import pytest

from tools.autotune.cli import main
from tools.autotune.retro import (
    GateBacktest,
    LogMeasurement,
    RowEvidence,
    backtest_gate,
    coefficient_of_variation_pct,
    load_registry,
    render_report,
    scan_log,
    spread_by_stratum,
    summarise,
)

REPO_ROOT = Path(__file__).resolve().parent.parent


def _registry_header() -> list[str]:
    """The live registry header, read from the constant that defines it."""
    text = (REPO_ROOT / "scripts" / "01-constants.sh").read_text(encoding="utf-8")
    match = re.search(r"LLM_REGISTRY_HEADER='(#\|[^']*)'", text)
    assert match, "LLM_REGISTRY_HEADER not found — the constant moved"
    return match.group(1).lstrip("#|").split("|")


def _registry_row(header: list[str], **values: str) -> str:
    """Render one registry line with the named columns set and the rest blank."""
    row = ["1"] + [values.get(column, "") for column in header]
    return "|".join(row)


def test_summarise_reports_the_median_and_a_nearest_rank_p90() -> None:
    # Criterion: median of 1..10 is (5+6)/2 = 5.5; the nearest-rank p90 of ten ordered
    # values is the 9th, which is 9 (rank = ceil(0.9 * 10) = 9).
    stat = summarise([float(v) for v in range(1, 11)])
    assert stat is not None
    assert (stat.n, stat.minimum, stat.median, stat.p90, stat.maximum) == (10, 1.0, 5.5, 9.0, 10.0)


def test_summarise_of_nothing_is_none_not_zero() -> None:
    # An empty distribution has no floor; reporting 0.0 would be a floor of zero.
    assert summarise([]) is None


def test_coefficient_of_variation_is_sample_stdev_over_mean() -> None:
    # Criterion: stdev with n-1.  The five samples below are the ones a measured row printed
    # (85.29 89.62 84.22 59.08 90.48); the arithmetic is reproducible by hand:
    #   mean = 81.738, sum of squared deviations = 670.7105, var = /4 = 167.6776
    #   sd = 12.9490, cv = 12.9490 / 81.738 * 100 = 15.84 (2 dp)
    samples = [85.29, 89.62, 84.22, 59.08, 90.48]
    mean = sum(samples) / len(samples)
    sd = math.sqrt(sum((value - mean) ** 2 for value in samples) / (len(samples) - 1))
    assert coefficient_of_variation_pct(samples) == round(sd * 100.0 / mean, 2)
    assert coefficient_of_variation_pct(samples) == pytest.approx(15.84, abs=0.01)


def test_coefficient_of_variation_needs_two_samples_and_a_positive_mean() -> None:
    assert coefficient_of_variation_pct([42.0]) is None
    assert coefficient_of_variation_pct([0.0, 0.0]) is None


def test_gate_boundaries_are_inclusive_on_spread_and_floor() -> None:
    # Criterion: `awk s <= w` and `awk t >= f` in _p1_certifies_without_p2, so a spread of
    # exactly the bound and a rate of exactly the floor both count as clean.
    rows = [
        RowEvidence(name="at-bound", tps=10.0, spread_trimmed_pct=10.0),
        RowEvidence(name="over-bound", tps=40.0, spread_trimmed_pct=10.01),
        RowEvidence(name="at-floor", tps=10.0, spread_trimmed_pct=1.0),
        RowEvidence(name="below-floor", tps=9.99, spread_trimmed_pct=1.0),
        RowEvidence(name="no-spread", tps=40.0),
        RowEvidence(name="no-tps", spread_trimmed_pct=1.0),
    ]
    result = backtest_gate(rows, strict_spread_pct=10.0, floor_tps=10.0, drift_bound_pct=25.0)
    assert [row.model for row in result.skipped] == ["at-bound", "at-floor"]
    assert result.verified == 2
    assert result.undecidable == 2


def test_gate_false_negative_is_a_skip_whose_drift_exceeded_the_bound() -> None:
    # Criterion: a skipped row is only safe if the second position agreed within the bound
    # that demotes it (AUTOTUNE_DRIFT_WARN_PCT).  Strictly greater than the bound is over it.
    rows = [
        RowEvidence(name="safe", tps=40.0, spread_trimmed_pct=1.0, drift_pct=25.0),
        RowEvidence(name="unsafe", tps=40.0, spread_trimmed_pct=1.0, drift_pct=25.01),
        RowEvidence(name="unmeasured", tps=40.0, spread_trimmed_pct=1.0),
    ]
    result = backtest_gate(rows, strict_spread_pct=10.0, floor_tps=10.0, drift_bound_pct=25.0)
    assert [row.model for row in result.false_negatives] == ["unsafe"]


def test_load_registry_maps_columns_by_name_and_skips_a_short_row(
    tmp_path: Path, caplog: pytest.LogCaptureFixture
) -> None:
    header = _registry_header()
    for column in ("file", "tps", "meas_spread_pct", "meas_drift_pct", "gpu_layers", "size_gb", "meas_state"):
        assert column in header, f"registry column {column!r} is gone — the parser needs updating"
    good = _registry_row(
        header,
        file="model.gguf",
        tps="33.44",
        meas_spread_pct="4.50",
        meas_drift_pct="6.62",
        gpu_layers="28",
        size_gb="1.1",
        meas_state="certified",
    )
    path = tmp_path / "models.conf"
    path.write_text("#|" + "|".join(header) + "\n" + good + "\n" + "2|truncated|row\n", encoding="utf-8")

    with caplog.at_level(logging.WARNING, logger="tools.autotune.retro"):
        rows = load_registry(path)

    assert len(rows) == 1
    assert rows[0].name == "model.gguf"
    assert rows[0].tps == 33.44
    assert rows[0].spread_trimmed_pct == 4.5
    assert rows[0].offload == "partial"
    assert rows[0].size_band == "1-3G"
    assert "skipped" in caplog.text


def test_missing_registry_raises_rather_than_reading_as_empty(tmp_path: Path) -> None:
    with pytest.raises(OSError):
        load_registry(tmp_path / "absent.conf")


def test_scan_log_keeps_the_signed_position_pair(tmp_path: Path) -> None:
    log = tmp_path / "autotune-20261213-120000-rows.log"
    log.write_text(
        "\n".join(
            [
                "[1/2] model first.gguf (row 4, cyc 0/60) ... [4] First (1.9G, 999 gpu layers)",
                "  winner:  ctx=26,112  batch=1,024/256    note: sample spread 18.53% over all 5 samples,",
                "9.04% over the middle 3 — the single high and single low sample are excluded",
                "    samples: 10.90 10.86 10.82 10.80 12.10",
                "  position drift 17.79% (p1=12.11 p2=9.09) — within the 25% hazard bound",
                "[2/2] model second.gguf (row 6, cyc 20/60) ... [6] Second (2.0G, 999 gpu layers)",
                "  the second-position re-measurement produced no figure — stamping this row INDICATIVE",
            ]
        ),
        encoding="utf-8",
    )
    blocks = scan_log(log)
    assert [block.model for block in blocks] == ["first.gguf", "second.gguf"]
    assert blocks[0].cycles_at_start == 0
    assert blocks[0].drift_signed_pct == pytest.approx(round((9.09 - 12.11) * 100 / 12.11, 2))
    assert blocks[0].drift_signed_pct is not None and blocks[0].drift_signed_pct < 0
    assert blocks[0].samples == (10.90, 10.86, 10.82, 10.80, 12.10)
    assert blocks[1].drift_signed_pct is None


def test_render_report_withholds_a_conclusion_below_the_minimum() -> None:
    rows = [RowEvidence(name=f"m{index}.gguf", tps=40.0, spread_trimmed_pct=4.0) for index in range(2)]
    backtest = backtest_gate(rows, strict_spread_pct=10.0, floor_tps=10.0, drift_bound_pct=25.0)
    report = render_report(registry_path=Path("models.conf"), rows=rows, logs=[], backtest=backtest, min_n=10)
    assert "WITHHELD" in report
    assert "below 10" in report


def test_render_report_names_the_missing_clock_term() -> None:
    # The gate has three terms; the registry persists two.  A report that quietly assumed the
    # third would present an incomplete replay as a complete one.
    rows = [RowEvidence(name="m.gguf", tps=40.0, spread_trimmed_pct=4.0)]
    backtest = backtest_gate(rows, strict_spread_pct=10.0, floor_tps=10.0, drift_bound_pct=25.0)
    report = render_report(registry_path=Path("models.conf"), rows=rows, logs=[], backtest=backtest)
    assert "clock term is not persisted" in report


def test_spread_by_stratum_counts_rows_that_record_no_spread() -> None:
    rows = [
        RowEvidence(name="a", spread_trimmed_pct=4.0, ngl=999, size_gb=1.5),
        RowEvidence(name="b", spread_trimmed_pct=8.0, ngl=999, size_gb=2.5),
        RowEvidence(name="c", ngl=999, size_gb=1.5),
    ]
    overall, by_stratum, missing = spread_by_stratum(rows)
    assert missing == 1
    assert overall is not None and overall.n == 2
    assert list(by_stratum) == ["full/1-3G"]


def test_cli_retro_refuses_without_a_registry(capsys: pytest.CaptureFixture[str]) -> None:
    assert main(["retro"]) == 2
    assert "--registry" in capsys.readouterr().err


def test_cli_retro_json_round_trips_the_counts(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    header = _registry_header()
    path = tmp_path / "models.conf"
    path.write_text(
        "#|"
        + "|".join(header)
        + "\n"
        + _registry_row(header, file="m.gguf", tps="40", meas_spread_pct="4", meas_drift_pct="2")
        + "\n",
        encoding="utf-8",
    )
    assert main(["retro", "--registry", str(path), "--json"]) == 0
    payload = json.loads(capsys.readouterr().out)
    assert payload["rows"] == 1
    assert payload["gate"]["skipped"] == ["m.gguf"]


def test_gate_backtest_defaults_are_the_values_the_report_prints() -> None:
    # Criterion: the report must describe the gate it actually replayed.
    empty: GateBacktest = backtest_gate([], strict_spread_pct=10.0, floor_tps=10.0, drift_bound_pct=25.0)
    assert (empty.strict_spread_pct, empty.floor_tps, empty.drift_bound_pct) == (10.0, 10.0, 25.0)
    assert empty.skipped == [] and empty.false_negatives == []


def test_log_measurement_drift_is_none_when_a_position_is_absent() -> None:
    assert LogMeasurement(model="m", p1_tps=12.11).drift_signed_pct is None
    assert LogMeasurement(model="m", p2_tps=9.09).drift_signed_pct is None
