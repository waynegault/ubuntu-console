"""Hermetic tests for the cost instruments: roofline ceiling, launch ledger, history.

The expected values come from outside the implementation:

* the roofline inequality ``tps <= bandwidth / bytes_touched_per_token`` (the
  definition of a memory-bound decode), and the certified figures read from
  ``/home/wayne/models/active/models.conf`` on 2026-12-13 with the size unit taken
  from ``scripts/11e-llm-model.sh:1324`` (``bytes/1024**3`` — GiB, not GB);
* the launch ledger's ground truth is the sweep's own ``cycles: A → B`` counter and
  the result lines a real log writes (quoted verbatim from
  ``~/.llm/autotune-logs/autotune-20261213-015347-rows-4_to_4.log``);
* the spread arithmetic is ``(max-min)/median*100`` over the five samples that log
  records.
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path
from typing import Any

import pytest
from pydantic import ValidationError

from tools.autotune.estimate import (
    RowReading,
    calibrate_bandwidth,
    classify,
    decode_ceiling,
    gib_to_bytes,
    kv_ceiling_tokens,
)
from tools.autotune.history import (
    SecondPosition,
    append_record,
    build_record,
    full_spread_pct,
    read_records,
)
from tools.autotune.ledger import aggregate, parse_log_text, render

BUS_GB_S = 171.0  # calibrated below from the certified rows; see test_calibrate
BUS_BYTES_S = BUS_GB_S * 1_000_000_000.0


# ── estimate.py: the ceiling is the definition, not a tolerance ──────────────


def test_roofline_ceiling_is_bus_over_bytes_touched() -> None:
    reading = RowReading(model_bytes=2_000_000_000, certified_tps=0.5)
    ceiling = decode_ceiling(reading, 1_000_000_000.0)
    assert ceiling.bytes_per_token == 2_000_000_000
    assert ceiling.decode_tps_ceiling == pytest.approx(0.5)
    assert ceiling.pct_of_ceiling == pytest.approx(1.0)
    # Exactly at the ceiling is possible; only ABOVE it is impossible.
    assert classify(ceiling).verdict == "within-ceiling"


def test_roofline_active_bytes_replace_the_file_size() -> None:
    dense = RowReading(model_bytes=gib_to_bytes(10), certified_tps=5.0)
    moe = RowReading(model_bytes=gib_to_bytes(10), active_bytes=gib_to_bytes(1), certified_tps=5.0)
    dense_ceiling = decode_ceiling(dense, BUS_BYTES_S)
    moe_ceiling = decode_ceiling(moe, BUS_BYTES_S)
    assert dense_ceiling.active_source == "model"
    assert moe_ceiling.active_source == "active"
    assert moe_ceiling.bytes_per_token == gib_to_bytes(1)
    assert moe_ceiling.decode_tps_ceiling == pytest.approx(dense_ceiling.decode_tps_ceiling * 10, rel=1e-3)


def test_roofline_reads_a_registry_size_as_gib() -> None:
    # scripts/11e-llm-model.sh:1324 computes size_gb as fbytes/1024/1024/1024.
    assert gib_to_bytes(2.0) == 2 * 1024**3
    assert gib_to_bytes(0.8) == int(0.8 * 1024**3)


def test_roofline_refuses_a_boolean_size() -> None:
    with pytest.raises(ValidationError):
        RowReading(model_bytes=True, certified_tps=1.0)


def test_roofline_refuses_an_unknown_field() -> None:
    # Through an Any-valued mapping, not a literal keyword: the case exists to prove
    # Pydantic's extra="forbid" refuses the field at runtime, and mypy rejects an
    # unknown literal keyword before the constructor is ever reached (measured
    # 2026-12-14, run 49176990853 — the Mypy step failed on this line alone).
    fields: dict[str, Any] = {"model_bytes": 1, "certified_tps": 1.0, "bandwidth": 1}
    with pytest.raises(ValidationError):
        RowReading(**fields)


def test_calibrate_bandwidth_is_the_max_implied() -> None:
    readings = [
        RowReading(label="1B", model_bytes=gib_to_bytes(0.8), certified_tps=172.89),
        RowReading(label="3B", model_bytes=gib_to_bytes(2.0), certified_tps=79.63),
    ]
    # 79.63 tps times 2 GiB is the tightest row, so it sets the bus floor.
    assert calibrate_bandwidth(readings) == pytest.approx(79.63 * gib_to_bytes(2.0), rel=1e-9)
    assert calibrate_bandwidth(readings) / 1e9 == pytest.approx(171.0, rel=2e-3)


def test_calibrated_bus_makes_every_certified_row_possible() -> None:
    """The four registry rows, one calibrating bus figure, no row above its ceiling.

    Source: /home/wayne/models/active/models.conf (read 2026-12-13) — 172.89 (0.8 GiB),
    79.63 (2.0 GiB), 42.15 (58.0 GiB, 3B active) — with row 3 excluded because its
    active size is not recorded (see the test below).
    """
    rows = [
        RowReading(label="1B", model_bytes=gib_to_bytes(0.8), certified_tps=172.89),
        RowReading(label="3B", model_bytes=gib_to_bytes(2.0), certified_tps=79.63),
        RowReading(
            label="35B-A3B", model_bytes=gib_to_bytes(58.0), active_bytes=gib_to_bytes(3.2), certified_tps=42.15
        ),
    ]
    bus = calibrate_bandwidth(rows)
    ceilings = [decode_ceiling(row, bus) for row in rows]
    for ceiling in ceilings:
        assert classify(ceiling).verdict == "within-ceiling", ceiling
    # The row that set the bus sits at its ceiling; the others have headroom.
    tightest = max(ceilings, key=lambda c: c.pct_of_ceiling or 0.0)
    assert tightest.pct_of_ceiling == pytest.approx(1.0)


def test_a_dense_reading_of_a_large_moe_row_is_impossible() -> None:
    """Catches: an estimator that assumes the file is read per token and so
    "validates" a MoE row against a ceiling six times below its own figure."""
    dense = RowReading(label="coder-next", model_bytes=gib_to_bytes(48.4), certified_tps=52.11)
    assert classify(decode_ceiling(dense, BUS_BYTES_S)).verdict == "impossible-rate"
    # Any active size small enough makes the same figure possible — which is the
    # signal that the caller owes an active-parameter figure, not that the row lies.
    with_active = RowReading(
        label="coder-next", model_bytes=gib_to_bytes(48.4), active_bytes=gib_to_bytes(1.0), certified_tps=52.11
    )
    assert classify(decode_ceiling(with_active, BUS_BYTES_S)).verdict == "within-ceiling"


def test_kv_ceiling_leaves_room_for_the_model() -> None:
    pool = gib_to_bytes(100)
    model = gib_to_bytes(10)
    assert kv_ceiling_tokens(pool, model, 100_000.0) == int((pool - model) / 100_000.0)


def test_kv_ceiling_is_zero_when_the_model_does_not_fit() -> None:
    assert kv_ceiling_tokens(gib_to_bytes(10), gib_to_bytes(12), 1000.0) == 0


# ── ledger.py: attribution, and the refusal to hide what it could not place ──

# Lines quoted verbatim from autotune-20261213-015347-rows-4_to_4.log.
_LOG = """\
  cycles:  0 → 4  (this row spent 4; 56 of 60 remain)
  ── Phase 4: filled-cache TPS floor recovery & certification ──
  ---------------------
  fast-path: quick probe 37.37 tps >= 2x floor (10) — running 5-sample filled certification directly
  warm-up p1: SM clock 2346/3003 MHz (78%), peak 2346/3003 MHz (78%)
    ... still loading (60s / 660s)
    ... still loading (120s / 660s)
  ctx 465,408 - filled 36.12 tps (prefill 1,791 tok/s)
  ── Phase 5a: spec-decode sweep (ngram, draft-mtp) ──
  -------------------------------------
  ngram block 4: 33.13 tps (accept len 0, rate 0)
  ngram block 8: 36.46 tps (accept len 0, rate 0)
  draft-mtp block 2: 33.04 tps (accept len 2.13, rate 0.56723)
  time:    01:54:54 → 02:44:23 UTC  (49m 29s)
"""


def test_ledger_attributes_launches_to_the_phase_that_announced_them() -> None:
    ledger = parse_log_text(_LOG, path="synthetic")
    by_name = {phase.name: phase for phase in ledger.phases}
    assert ledger.launches == 4
    assert ledger.cycles_spent == 4
    assert ledger.unattributed == 0
    assert ledger.duration_s == 49 * 60 + 29
    assert by_name["Phase 4: filled-cache TPS floor recovery & certification"].launches == 1
    assert by_name["Phase 5a: spec-decode sweep"].launches == 3


def test_ledger_counts_each_run_longest_load_wait() -> None:
    ledger = parse_log_text(_LOG, path="synthetic")
    by_name = {phase.name: phase for phase in ledger.phases}
    # Two contiguous 'still loading' lines belong to ONE launch: 120s, not 180s.
    assert by_name["Phase 4: filled-cache TPS floor recovery & certification"].load_wait_s == 120
    assert ledger.load_wait_s == 120


def test_ledger_reports_unattributed_rather_than_dropping_them() -> None:
    text = _LOG.replace("cycles:  0 → 4", "cycles:  0 → 10")
    ledger = parse_log_text(text)
    assert ledger.launches == 4
    assert ledger.unattributed == 6


def test_ledger_does_not_count_a_warmup_as_a_launch() -> None:
    """Catches: double counting, which would inflate a phase's cost by ~1 per launch."""
    text = "  ── Phase 4: certification ──\n  warm-up p1: SM clock 2346/3003 MHz (78%)\n"
    ledger = parse_log_text(text)
    assert ledger.launches == 0


def test_ledger_does_not_double_count_a_probes_followup_note() -> None:
    """Catches: counting the note that explains a probe as a second launch.

    Both lines are verbatim from the row-4 sweep; the second is the verdict on the
    first, not another measurement.
    """
    text = (
        "  ── Phase 1: context probe ──\n"
        "  Test 1: ctx 310,272 - 11.92 tps\n"
        "  Test 1: ctx 310,272 - 11.92 tps is BELOW the certified 42.15 tps at ctx 1,048,576\n"
        "  ngram block 4: 33.13 tps (accept len 0, rate 0)\n"
        "  ngram block 4: faster but accepted 0 tokens — NOT recorded (pure overhead)\n"
    )
    assert parse_log_text(text).launches == 2


def test_ledger_counts_both_engram_arms_from_one_line() -> None:
    # Verbatim: the sweep prints both arms on one line, and each arm was a load.
    text = "  ── Engram offload sweep: on vs off ──\n  engram on : 39.89 tps    engram off: 38.11 tps\n"
    assert parse_log_text(text).launches == 2


def test_ledger_collapses_a_phase_header_per_context() -> None:
    """Catches: one phase split into a row per ctx, which hides its total cost."""
    text = (
        "  ── Phase 2: beam search at ctx=262144  (batch/ubatch, empty-cache) ──\n"
        "  combo 512/128 - 12.77 tps\n"
        "  ── Phase 2: beam search at ctx=1048576  (batch/ubatch, empty-cache) ──\n"
        "  combo 1024/256 - 13.29 tps\n"
    )
    ledger = parse_log_text(text)
    assert [(p.name, p.launches) for p in ledger.phases] == [("Phase 2: beam search", 2)]


def test_ledger_aggregate_sums_phases_across_logs() -> None:
    one = parse_log_text(_LOG, path="a")
    two = parse_log_text(_LOG, path="b")
    merged = aggregate([one, two])
    assert merged.launches == 8
    assert merged.cycles_spent == 8
    assert merged.load_wait_s == 240
    assert "2 log(s)" in render(merged)


# ── history.py: the samples and the second position's fate, persisted ───────

_SAMPLES = [33.55, 36.81, 37.26, 37.82, 37.29]


def test_history_derives_median_and_full_spread() -> None:
    # (max - min) / median * 100 = (37.82 - 33.55) / 37.26 * 100 = 11.46
    assert full_spread_pct(_SAMPLES) == pytest.approx(11.46, abs=0.01)
    record = build_record(
        model="m.gguf",
        ctx=465_408,
        batch=4096,
        ubatch=512,
        samples=_SAMPLES,
        second_position=SecondPosition(state="measured", tps=40.12, drift_pct=1.66),
        meas_state="certified",
    )
    assert record.median == pytest.approx(37.26)
    assert record.second_position.state == "measured"


def test_history_keeps_no_figure_distinct_from_not_run() -> None:
    """Catches: collapsing the two, which erases exactly the fact v217 was decided on."""
    no_figure = build_record(
        model="m.gguf",
        ctx=1024,
        batch=512,
        ubatch=128,
        samples=[10.0],
        second_position=SecondPosition(state="no-figure"),
        meas_state="certified",
    )
    not_run = build_record(
        model="m.gguf",
        ctx=1024,
        batch=512,
        ubatch=128,
        samples=[10.0],
        second_position=SecondPosition(state="not-run"),
        meas_state="certified",
    )
    assert no_figure.second_position.state != not_run.second_position.state


def test_history_refuses_a_sample_that_is_not_positive() -> None:
    with pytest.raises(ValidationError):
        build_record(
            model="m.gguf",
            ctx=1024,
            batch=512,
            ubatch=128,
            samples=[10.0, 0.0],
            second_position=SecondPosition(state="not-run"),
            meas_state="certified",
        )


def test_history_appends_and_round_trips(tmp_path: Path) -> None:
    path = tmp_path / "history.jsonl"
    first = build_record(
        model="a.gguf",
        ctx=1024,
        batch=512,
        ubatch=128,
        samples=[10.0, 10.5],
        second_position=SecondPosition(state="measured", tps=10.4, drift_pct=1.0),
        meas_state="certified",
        ts_utc="2026-12-13T18:00:00Z",
    )
    second = build_record(
        model="b.gguf",
        ctx=2048,
        batch=1024,
        ubatch=256,
        samples=[20.0],
        second_position=SecondPosition(state="no-figure"),
        meas_state="indicative",
        ts_utc="2026-12-13T18:05:00Z",
    )
    append_record(str(path), first)
    append_record(str(path), second)
    records = read_records(str(path))
    assert [r.model for r in records] == ["a.gguf", "b.gguf"]
    assert records[1].second_position.state == "no-figure"
    assert path.read_text(encoding="utf-8").count("\n") == 2


def test_history_fails_loudly_on_a_corrupt_line(tmp_path: Path) -> None:
    path = tmp_path / "history.jsonl"
    path.write_text('{"model": "x"}\n', encoding="utf-8")
    with pytest.raises(ValueError, match="not a measurement record"):
        read_records(str(path))


# ── the shell-facing contract: key=value out, one appended line in ──────────


def test_cli_roofline_prints_the_keys_a_caller_parses(tmp_path: Path) -> None:
    before = sorted(p.name for p in tmp_path.iterdir())
    result = subprocess.run(
        [
            sys.executable,
            "-m",
            "tools.autotune",
            "roofline",
            "--model-gib",
            "2.0",
            "--certified-tps",
            "79.63",
            "--bandwidth-gb-s",
            "171.0",
        ],
        capture_output=True,
        text=True,
        check=True,
    )
    # 171.0 GB/s over 2 GiB = 171e9 / 2147483648 = 79.6281 tps
    assert "decode_tps_ceiling=79.6281" in result.stdout
    assert "verdict=within-ceiling" in result.stdout
    assert sorted(p.name for p in tmp_path.iterdir()) == before


def test_cli_history_append_writes_one_record(tmp_path: Path) -> None:
    path = tmp_path / "history.jsonl"
    result = subprocess.run(
        [
            sys.executable,
            "-m",
            "tools.autotune",
            "history-append",
            "--file",
            str(path),
            "--model",
            "m.gguf",
            "--ctx",
            "1024",
            "--batch",
            "512",
            "--ubatch",
            "128",
            "--samples",
            "10.0 10.5 10.2",
            "--p2-state",
            "not-run",
            "--meas-state",
            "certified",
        ],
        capture_output=True,
        text=True,
        check=True,
    )
    assert "p2 not-run" in result.stdout
    records = read_records(str(path))
    assert len(records) == 1
    assert records[0].median == pytest.approx(10.2)


def test_cli_history_append_refuses_a_poisoned_figure_by_name(tmp_path: Path) -> None:
    """Catches the 2026-12-28 sweep losing two rows' history to a traceback.

    The caller captured a spread note into its p2 tps on rows 10 and 17 of that
    day's run, so `float(args.p2_tps)` raised `ValueError: could not convert string
    to float: '  note: sample spread 22.05% …'` out of main(), and
    autotune-history.jsonl recorded nothing for either row — indistinguishable,
    later, from a row that was never certified.

    Wrong outcome detected: an uncaught traceback (rc != 2, no value recorded) or a
    refusal that does not name `--p2-tps`, leaving the poisoned argument to be
    read back out of the log.
    """
    path = tmp_path / "history.jsonl"
    result = subprocess.run(
        [
            sys.executable,
            "-m",
            "tools.autotune",
            "history-append",
            "--file",
            str(path),
            "--model",
            "m.gguf",
            "--ctx",
            "1024",
            "--batch",
            "512",
            "--ubatch",
            "128",
            "--samples",
            "10.0 10.5 10.2",
            "--p2-state",
            "measured",
            "--p2-tps",
            "  note: sample spread 22.05% over all 5 samples, 1.48% over the middle 3",
            "--meas-state",
            "indicative",
        ],
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 2, f"a poisoned figure must be refused, not crash: {result.stderr}"
    assert "Traceback" not in result.stderr, result.stderr
    assert "--p2-tps is not a number" in result.stderr, result.stderr
    assert not path.exists() or read_records(str(path)) == []
