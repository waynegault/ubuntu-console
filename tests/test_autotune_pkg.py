"""Hermetic unit tests for ``tools/autotune`` decision math, models, CLI, and HTTP probes."""

from __future__ import annotations

import http.server
import json
import subprocess
import sys
import threading
import time
from pathlib import Path
from typing import Any

import pytest
from pydantic import ValidationError

from tools.autotune import (
    AutotuneResult,
    ClampEvidenceResult,
    ClockSampleStats,
    ClockVerdictResult,
    HttpProbeMetrics,
    SampleSpreadResult,
    TtftStreamResult,
    anchors,
    beam_anchors_flat,
    beam_round_improved,
    bench_preflight_step,
    bench_request_once,
    build_autotune_result,
    build_ttft_payload,
    bus_trend,
    clamp_evidence,
    classify_and_label,
    classify_failure,
    clock_low_pct,
    clock_state_from_samples,
    clock_throttle_from_samples,
    clock_verdict,
    collapse_cause,
    collapse_verdict,
    combos,
    engram_off_fits,
    ctx_that_kv_affords,
    failure_label,
    format_clock_sample,
    kv_bytes_per_element,
    measurement_verdict,
    moe_descent_next,
    nvml_clock_sample,
    oom_remedy,
    position_drift,
    power_trend,
    probe_regime,
    reasoning_flags,
    regime_change,
    render_autotune_result,
    sample_spread,
    spec_monotonic_stop,
    task_quality_probe,
    ttft_preflight,
    ttft_stream_probe,
    write_autotune_result,
)
from tools.autotune.cli import main as cli_main
from tools.autotune.clocks import clock_throttle_counts_from_samples
from tools.llm_client import LLMClientError


# ── Pydantic v2 strictness ──────────────────────────────────────────────────


def test_models_reject_extra_fields_and_bool_numbers() -> None:
    with pytest.raises(ValidationError):
        ClockSampleStats.model_validate(
            {"drift_pct": 0, "pct_of_max": 80, "temp_med_c": 60, "sm_med_mhz": 2400, "extra_field": 1}
        )
    with pytest.raises(ValidationError):
        ClockSampleStats.model_validate({"drift_pct": True, "pct_of_max": 80, "temp_med_c": 60, "sm_med_mhz": 2400})
    with pytest.raises(ValidationError):
        ClampEvidenceResult.model_validate({"clamped": False, "sample_count": True})
    with pytest.raises(ValidationError):
        SampleSpreadResult.model_validate({"full_pct": True, "trimmed_pct": 0.0})
    with pytest.raises(ValidationError):
        ClockVerdictResult.model_validate({"verdict": "bogus"})
    with pytest.raises(ValidationError):
        HttpProbeMetrics.model_validate(
            {
                "decode_tps": 12.5,
                "prefill_tps": 50.0,
                "fail_type": "",
                "delivered_tokens": True,
                "prompt_tokens": 10,
                "elapsed_ms": 100,
            }
        )
    with pytest.raises(ValidationError):
        TtftStreamResult.model_validate({"ttft_ms": 10, "token_count": 0, "bytes_read": 0})


# ── clocks.py ───────────────────────────────────────────────────────────────


def test_clock_state_from_samples_edge_cases(tmp_path: Path) -> None:
    assert clock_state_from_samples(tmp_path / "missing.csv") is None

    single = tmp_path / "single.csv"
    single.write_text("2400,3003,62\n", encoding="utf-8")
    assert clock_state_from_samples(single) is None

    steady = tmp_path / "steady.csv"
    steady.write_text("2400,3003,62\n2450,3003,63\n2420,3003,64\n2410,3003,64\n", encoding="utf-8")
    assert clock_state_from_samples(steady) == ClockSampleStats(
        drift_pct=0, pct_of_max=80, temp_med_c=63, sm_med_mhz=2415
    )

    decimal_temp = tmp_path / "decimal.csv"
    decimal_temp.write_text("780,2100,59.50,0x1\n780,2100,60.40,0x1\n", encoding="utf-8")
    assert clock_state_from_samples(decimal_temp) == ClockSampleStats(
        drift_pct=0, pct_of_max=37, temp_med_c=59, sm_med_mhz=780
    )

    trend = tmp_path / "trend.csv"
    trend.write_text("2700,3003,70\n2650,3003,72\n2250,3003,74\n2200,3003,75\n", encoding="utf-8")
    st = clock_state_from_samples(trend)
    assert st is not None
    assert st.drift_pct > 10
    assert st.pct_of_max == 81


def test_nvml_clock_sample_format_and_unavailable_fallback(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    # Captured Dell loaded row, 2026-12-28: NVML answered 735/2100 MHz,
    # 75 C, throttle 0x20, 30.77 W, util.memory 67%, util.gpu 95% under a
    # sustained decode where every nvidia-smi form hung past its timeout.
    row = format_clock_sample(735, 2100, 75, 0x20, 30.77, 67, 95)
    assert row == "735,2100,75,0x0000000000000020,30.77,67,95"
    # The row round-trips through the window statistics as a loaded sample.
    samples = tmp_path / "nvml.csv"
    samples.write_text((row + "\n") * 4, encoding="utf-8")
    assert clock_state_from_samples(samples) == ClockSampleStats(
        drift_pct=0, pct_of_max=35, temp_med_c=75, sm_med_mhz=735
    )
    assert clock_throttle_from_samples(samples) is True
    # NVML absent (ASUS GB10 shape): no row, CLI exit 2, caller falls back
    # to nvidia-smi rather than judging an empty window.
    assert nvml_clock_sample("/nonexistent/libnvidia-ml.so") is None
    monkeypatch.setenv("TAC_NVML_LIB", "/nonexistent/libnvidia-ml.so")
    assert cli_main(["clock-sample"]) == 2
    assert cli_main(["clock-sample-stream", "--interval", "0.5"]) == 2


def test_clock_throttle_from_samples(tmp_path: Path) -> None:
    assert clock_throttle_from_samples(tmp_path / "missing.csv") is False

    clean = tmp_path / "clean.csv"
    clean.write_text("2400,3003,65,0x0000000000000001\n2400,3003,66,0x0000000000000004\n", encoding="utf-8")
    assert clock_throttle_from_samples(clean) is False

    th = tmp_path / "th.csv"
    th.write_text("2400,3003,70,0x0000000000000001\n2400,3003,72,0x0000000000000060\n", encoding="utf-8")
    assert clock_throttle_from_samples(th) is True


def test_clamp_evidence_bits_and_power(tmp_path: Path) -> None:
    assert clamp_evidence(tmp_path / "absent.csv") is None
    empty = tmp_path / "empty.csv"
    empty.write_text("# comment only\n", encoding="utf-8")
    assert clamp_evidence(empty) is None

    benign = tmp_path / "benign.csv"
    benign.write_text("780,2100,60,0x0000000000000101\n1830,2100,74,0x0000000000000400\n", encoding="utf-8")
    ev = clamp_evidence(benign)
    assert ev is not None and ev.clamped is False

    low_cap = tmp_path / "low_cap.csv"
    low_cap.write_text("780,2100,60,0x0000000000000400\n", encoding="utf-8")
    ev2 = clamp_evidence(low_cap)
    assert ev2 is not None and ev2.clamped is True

    low_w = tmp_path / "low_w.csv"
    low_w.write_text("780,2100,60,0x1,4.2,10\n780,2100,60,0x1,4.4,10\n", encoding="utf-8")
    assert clamp_evidence(low_w, clamp_power_w=0) == ClampEvidenceResult(
        clamped=False, sample_count=2, low_clock_samples=2, clamped_samples=0
    )
    ev3 = clamp_evidence(low_w, clamp_power_w=5)
    assert ev3 is not None and ev3.clamped is True and ev3.low_clock_power_median_w == 4.3


def test_clamp_evidence_needs_a_MOSTLY_slow_window_not_a_capped_dip(tmp_path: Path) -> None:
    """A cap covering part of the window must not condemn a measurement made in the rest.

    Measured 2026-12-15 10:40-11:05, `model autotune 4 10 11 12 15 16 17`: rows 10 and 11
    certified 48.02 and 57.66 tps at 68-76% of max clock, then both VOIDed as "P1 card clamped
    at 35% of max clock" on a couple of 735 MHz samples carrying 0x4 (SW Power Cap).  A 45 W
    laptop card obeying its own power limit mid-decode is not a clamp: the row held 87% of its
    clock for 20 of 22 samples, which is proof the card could reach the floor.

    The criterion, from the two conditions the verdict is defined by: the window must be MOSTLY
    below the floor, AND most of those slow samples must carry the card's own cap bit.  Both
    halves are asserted, so this cannot pass by answering "not clamped" unconditionally — a
    genuine clamp, which holds the clock low for the whole window, must still be refused
    (Wayne's 2026-12-02 ruling: no point benching a clamped card).
    """
    dip = tmp_path / "capped_dip.csv"
    dip.write_text(
        "".join(["1837,2100,72,0x1\n"] * 20) + "735,2100,76,0x4\n735,2100,76,0x4\n",
        encoding="utf-8",
    )
    ev = clamp_evidence(dip)
    assert ev is not None
    assert ev.clamped is False, "a two-sample dip must not void a window that held 87%"
    assert (ev.sample_count, ev.low_clock_samples, ev.clamped_samples) == (22, 2, 2)

    sustained = tmp_path / "capped_all.csv"
    sustained.write_text("".join(["735,2100,76,0x4\n"] * 22), encoding="utf-8")
    ev2 = clamp_evidence(sustained)
    assert ev2 is not None
    assert ev2.clamped is True, "a window held low across its whole length is a clamp"

    # A CPU-bound row is slow without the card claiming anything: v202 keeps it measurable.
    cpu_bound = tmp_path / "cpu_bound.csv"
    cpu_bound.write_text("".join(["735,2100,76,0x1\n"] * 22), encoding="utf-8")
    ev3 = clamp_evidence(cpu_bound)
    assert ev3 is not None
    assert ev3.clamped is False, "a low clock the card does not attribute to a cap is the row's own DVFS"


def test_bus_trend_and_clock_verdict_v212(tmp_path: Path) -> None:
    steady_bus = tmp_path / "steady_bus.csv"
    steady_bus.write_text(
        "1035,1800,70,0x0,28,62\n780,1800,70,0x0,28,63\n1035,1800,70,0x0,28,61\n780,1800,70,0x0,28,62\n",
        encoding="utf-8",
    )
    tr = bus_trend(steady_bus)
    assert tr is not None and tr <= 10
    # v226: a steady bus alone no longer promotes a trend — the window must also have STAYED in
    # the boosted regime (low end 82% here), because a wander that crosses the floor is a real
    # comparability failure and a wander inside the band is not.
    assert clock_verdict("47", "82", "0", str(tr), "82").verdict == "ok"

    moving_bus = tmp_path / "moving_bus.csv"
    moving_bus.write_text(
        "1035,1800,70,0x0,28,80\n1035,1800,70,0x0,28,82\n780,1800,70,0x0,28,20\n780,1800,70,0x0,28,22\n",
        encoding="utf-8",
    )
    tr2 = bus_trend(moving_bus)
    assert tr2 is not None and tr2 > 10
    assert clock_verdict("47", "82", "0", str(tr2)).verdict == "trend"
    # v228 CHANGES THIS EXPECTATION, and the change is the defect it fixes.  v212 pinned
    # `""` (unreadable bus) -> trend, but this box's unified memory reports 0 in EVERY sample
    # (measured 2026-12-15: 0 while utilization.gpu read 90 through a 13.6 tps decode) and
    # the sampler's column is empty when the driver omits it — so an absent bus forced a
    # demotion on every row here by construction.  Criterion: an unreadable bus is neutral; a
    # low end that crossed below the floor demotes on its own; a readable bus that moved
    # demotes; a boosted window with a steady bus stands.
    assert clock_verdict("47", "82", "0", "", "82").verdict == "ok"
    assert clock_verdict("47", "82", "0", "3", "82").verdict == "ok"
    assert clock_verdict("47", "82", "0", "abc", "82").verdict == "ok"
    assert clock_verdict("47", "82", "0", "", "20").verdict == "trend"
    # v229: a window whose LEVEL is under the floor, on a card that cannot report the bus, is
    # refused.  Criterion from the 2026-12-15 07:57 run: row 4 measured 13.1-14.7 tps at SM
    # 669-692 MHz (22% of 3003) for its whole length and was CERTIFIED at 14.37 tps, because the
    # clamp branch above needs evidence this card cannot give.  Caught here: a steady window at
    # 22% of the clock reading `ok`, which is what let a clamped figure reach certification.
    assert clock_verdict("3", "22", "0", "", "22").verdict == "floor"
    # ...and the v212 contract survives: a READABLE bus at that level is a bandwidth-bound row,
    # not a clamp, so it must still stand.
    assert clock_verdict("3", "22", "0", "4", "22").verdict == "ok"
    assert clock_verdict("5", "30", "1", "3").verdict == "floor"
    assert clock_verdict("bad", "80").verdict == "unknown"


def test_power_trend_reads_the_state_a_decode_ran_in_v228(tmp_path: Path) -> None:
    """Catches: a readiness/trend signal that cannot see the card change state on unified memory.

    Criterion (2026-12-15, this box): ``utilization.memory`` is 0 and ``clocks.mem`` is N/A, so
    the bus cannot answer.  Per-token power can: the same request read 44.97 tps at 2567 MHz /
    ~48 W and 18.3-20.6 tps at 663-780 MHz / 3.3 W.  A window whose halves sat in ONE state
    must read a high band share; one that spans both must read low.
    """
    one_state = tmp_path / "one_state.csv"
    one_state.write_text(
        "663,3003,42,0x0,3.35\n670,3003,42,0x0,3.36\n700,3003,42,0x0,3.40\n720,3003,42,0x0,3.44\n",
        encoding="utf-8",
    )
    one = power_trend(one_state)
    assert one is not None and one <= 5

    two_states = tmp_path / "two_states.csv"
    # The fall comes AFTER the card reached the floor: a leading cold sample is
    # the sampler's startup head and is trimmed for every statistic, so the
    # regime change this case pins must be expressed inside the working window.
    two_states.write_text(
        "2550,3003,42,0x0,47.00\n2587,3003,42,0x0,48.14\n663,3003,42,0x0,3.35\n700,3003,42,0x0,3.40\n",
        encoding="utf-8",
    )
    # The halves sat at ~48 W and ~3.4 W: a spread that no tolerance could mistake for one state.
    two = power_trend(two_states)
    assert two is not None and two > 50

    # Fewer than 2 readable readings in a half is "cannot tell", not a number.
    thin = tmp_path / "thin.csv"
    thin.write_text("663,3003,42,0x0,3.35\n", encoding="utf-8")
    assert power_trend(thin) is None
    assert power_trend(tmp_path / "absent.csv") is None


def test_collapse_cause_asks_whether_the_clock_moved_v228() -> None:
    """Catches the 2026-12-14 halt: a >=2x ratio called an adapter degradation on a card that
    only changed clock regime, with the operator told to restart WSL.

    Criterion: a ratio is attributable only when both probes held one regime.
    """
    # The incident's own shape: boosted baseline (2587 MHz, low end 86%) then a clamped probe
    # (663-780 MHz, low end 22%) at 13.20 tps.  Not a collapse.
    assert probe_regime("86") == "boosted"
    assert probe_regime("22") == "clamped"
    assert regime_change("boosted", "clamped") == "changed"
    assert collapse_cause("boosted", "clamped") == "clock"

    # Both probes clamped: neither figure is a measurement, and the GPU has still not failed.
    assert regime_change("clamped", "clamped") == "floor"
    assert collapse_cause("clamped", "clamped") == "clock"

    # Both probes at or above the floor and the tps halved: the only shape that fits an adapter
    # degradation, and the only one that licenses the restart advice.
    assert regime_change("boosted", "boosted") == "same"
    assert collapse_cause("boosted", "boosted") == "degraded"

    # An unreadable window claims neither cause: 0.0-1.0 has no "floor" fallback here, because a
    # silent fallback would be the same defect one level down.
    assert probe_regime("") == "unknown"
    assert probe_regime("abc") == "unknown"
    assert regime_change("unknown", "boosted") == "unknown"
    assert collapse_cause("unknown", "boosted") == "unattributable"
    assert collapse_cause("", "") == "unattributable"


def test_clock_low_pct_reads_the_working_window_not_the_files_edges(tmp_path: Path) -> None:
    """The low end must describe the stretch the decode ran, not the row's coldest sample.

    Measured 2026-12-15 10:16-11:05, `model autotune 4 10 11 12 15 16 17`: the low end read
    35% on ALL THREE rows while their own certification windows read 87%, 68% and 68%.  The
    sample file OPENS ON A COLD CARD — `_bench_clock_sampler` truncates it when the bench
    spawns and samples at once, before the decode has driven the clock up — so a bare
    percentile of the whole file is pinned to that head, and `clock_verdict`'s regime arm
    (v227) plus `probe_regime` both read that 35% as "the window was already at the floor".

    What each assertion would catch:

    * the warm window reads 87%: the old whole-file 10th percentile returns 35 here, so a
      regression to measuring the file re-reds this.
    * the held-low window reads 35%: the trim must not launder a card that really was held at
      the floor for its whole length — that is Wayne's 2026-12-02 ruling and the reason the
      clamp term exists at all.
    * the steady window keeps its own low end: a trim that simply discards the lower half
      would report 97 here, which is no longer a low end.
    """
    warm = tmp_path / "warm.csv"
    warm.write_text(
        "".join(["210,2100,45,0x1\n"] * 10)  # cold head: the card parking before the decode
        + "".join(["735,2100,60,0x4\n"] * 10)  # still ramping
        + "".join(["1837,2100,72,0x1\n"] * 120),  # the decode itself
        encoding="utf-8",
    )
    assert clock_low_pct(warm) == 87

    held_low = tmp_path / "held_low.csv"
    held_low.write_text("".join(["735,2100,76,0x4\n"] * 130), encoding="utf-8")
    assert clock_low_pct(held_low) == 35

    steady = tmp_path / "steady.csv"
    steady.write_text(
        "1830,2100,70,0x0,20,60\n2050,2100,70,0x0,20,60\n2100,2100,70,0x0,20,60\n1900,2100,70,0x0,20,60\n",
        encoding="utf-8",
    )
    assert clock_low_pct(steady) == 87

    # Unreadable or too short is "cannot tell", not a number: the caller keeps its strict path.
    assert clock_low_pct(tmp_path / "missing.csv") is None
    one = tmp_path / "one.csv"
    one.write_text("1837,2100,72,0x1\n", encoding="utf-8")
    assert clock_low_pct(one) is None


def test_every_window_statistic_trims_the_same_cold_head(tmp_path: Path) -> None:
    """One window, one trim: every statistic must describe the working stretch.

    ``clock_low_pct`` learned to drop the cold head in v231 (the sampler starts
    before the decode drives the card up), but drift/pct/temp, throttle share,
    clamp evidence and the power/bus trends still read the whole file — so the
    same window could read low-end 87% while its drift and clamp counts were
    computed over the parked card.  Paired falsifier: the held-low window must
    keep reading held-low in every statistic (the trim must not launder a
    genuine clamp, Wayne's 2026-12-02 ruling).
    """
    cold = tmp_path / "cold_head.csv"
    cold.write_text(
        "".join(["210,2100,45,0x20,3.0,10\n"] * 10)  # parked, thermal bit set
        + "".join(["1837,2100,72,0x1,30.0,60\n"] * 20),  # the decode itself
        encoding="utf-8",
    )
    assert clock_low_pct(cold) == 87
    assert clock_state_from_samples(cold) == ClockSampleStats(
        drift_pct=0, pct_of_max=87, temp_med_c=72, sm_med_mhz=1837
    )
    assert clock_throttle_counts_from_samples(cold) == (0, 20)
    ev = clamp_evidence(cold)
    assert ev is not None
    assert (ev.clamped, ev.sample_count, ev.low_clock_samples) == (False, 20, 0)
    assert power_trend(cold) == 0
    assert bus_trend(cold) == 0

    held = tmp_path / "held_low.csv"
    held.write_text("".join(["735,2100,76,0x24,4.0,10\n"] * 20), encoding="utf-8")
    assert clock_low_pct(held) == 35
    st = clock_state_from_samples(held)
    assert st is not None and st.pct_of_max == 35
    assert clock_throttle_counts_from_samples(held) == (20, 20)
    ev2 = clamp_evidence(held)
    assert ev2 is not None and ev2.clamped is True and ev2.sample_count == 20


def test_loaded_samples_only_when_utilization_column_present(tmp_path: Path) -> None:
    """Idle gaps between probe requests are not a clamp (Basalt sampler, v20).

    Captured shape (bin/basalt-lane.sh, canonical 7 columns):
    sm,max,temp,throttle,power,util.memory,utilization.gpu — spaces stripped.
    Loaded decode on this box reads ~2587/3003 MHz at util 90 / ~48 W; the
    gap between requests parks at 663 MHz, util 0, ~3.35 W.  A window that
    is mostly gap must judge by its loaded samples, while a window loaded
    AND held low (the Modern Standby shape: 87-95% busy at 663 MHz) must
    still read clamped — both directions, so neither verdict is vacuous.
    """
    gappy = tmp_path / "basalt_gappy.csv"
    gappy.write_text(
        "".join(["663,3003,42,0x0000000000000001,3.35,0,0\n"] * 30)  # idle gaps
        + "".join(["2587,3003,62,0x0000000000000001,48.14,0,90\n"] * 20),  # decode
        encoding="utf-8",
    )
    assert clock_low_pct(gappy) == 86
    st = clock_state_from_samples(gappy)
    assert st is not None and st.pct_of_max == 86 and st.sm_med_mhz == 2587
    ev = clamp_evidence(gappy)
    assert ev is not None
    assert (ev.clamped, ev.sample_count, ev.low_clock_samples) == (False, 20, 0)
    assert clock_throttle_counts_from_samples(gappy) == (0, 20)

    # Loaded and held low with a cap bit: the genuine clamp still refuses.
    clamped = tmp_path / "basalt_clamped.csv"
    clamped.write_text(
        "".join(["663,3003,42,0x0000000000000004,3.35,0,95\n"] * 20),
        encoding="utf-8",
    )
    assert clock_low_pct(clamped) == 22
    ev2 = clamp_evidence(clamped)
    assert ev2 is not None and ev2.clamped is True and ev2.sample_count == 20

    # Idle-only (or utilisation unreadable): unknown, never a fabricated clamp.
    idle = tmp_path / "basalt_idle.csv"
    idle.write_text(
        "".join(["663,3003,42,0x0000000000000001,3.35,0,0\n"] * 20),
        encoding="utf-8",
    )
    assert clock_low_pct(idle) is None
    assert clock_state_from_samples(idle) is None
    assert clamp_evidence(idle) is None
    na = tmp_path / "basalt_na.csv"
    na.write_text("663,3003,42,0x1,3.35,0,[N/A]\n663,3003,42,0x1,3.35,0,[N/A]\n", encoding="utf-8")
    assert clock_low_pct(na) is None

    # Legacy shape without column 7 is judged whole, exactly as before:
    # the same parked rows in 3-column form still read held-low.
    legacy = tmp_path / "legacy.csv"
    legacy.write_text("".join(["663,3003,42\n"] * 20), encoding="utf-8")
    assert clock_low_pct(legacy) == 22


def test_sample_spread_and_position_drift() -> None:
    s1 = sample_spread([85.29, 89.62, 84.22, 59.08, 90.48])
    assert s1.full_pct == pytest.approx(34.70, abs=0.01)
    assert s1.trimmed_pct < 25.0

    s2 = sample_spread([85.0, 89.0, 40.0, 42.0, 84.0])
    assert s2.trimmed_pct > 25.0

    s3 = sample_spread([80.0, 84.0])
    assert s3.full_pct == s3.trimmed_pct

    assert position_drift("22.66", "23.77") == "4.67"
    assert position_drift("23.77", "22.66") == "4.67"
    assert position_drift("10", "20") == "50.00"
    assert position_drift("0", "20") == ""
    assert position_drift("?", "20") == ""


# ── failures.py ─────────────────────────────────────────────────────────────


def test_classify_failure_priority_and_labels(tmp_path: Path) -> None:
    assert classify_failure(tmp_path / "missing.log") == "unclassified"

    vintage = tmp_path / "vintage.log"
    vintage.write_text("key not found in model: blk.0.ffn_down_exps\nout of memory\n", encoding="utf-8")
    res = classify_and_label(vintage)
    assert res.classification == "loader_vintage"
    assert "LAYOUT mismatch" in res.label and "sha256" in res.label

    oom = tmp_path / "oom.log"
    oom.write_text(
        "ggml_backend_cuda_buffer_type_alloc_buffer: allocating 61440 MiB: cudaMalloc failed\n", encoding="utf-8"
    )
    assert classify_failure(oom) == "resource_exhausted"

    arch = tmp_path / "arch.log"
    arch.write_text("llama_model_load: error loading model: unknown model architecture: 'gpt-oss'\n", encoding="utf-8")
    assert classify_failure(arch) == "unsupported_arch"

    # AUTOTUNE-SHARD-001: a missing split-GGUF shard is a download fault, ordered
    # before the load regex whose "no such file" would otherwise claim it; an OOM
    # on the same split set still wins, and the label never says "unsupported"
    # as a verdict on the model.
    shard = tmp_path / "shard.log"
    shard.write_text(
        "llama_model_load: error loading model: failed to open "
        "'/models/AD-00002-of-00003.gguf' for reading: No such file or directory\n",
        encoding="utf-8",
    )
    shard_res = classify_and_label(shard)
    assert shard_res.classification == "incomplete_download"
    assert "incomplete split GGUF" in shard_res.label
    assert "not unsupported" in shard_res.label and "row unchanged" in shard_res.label

    shard_oom = tmp_path / "shard-oom.log"
    shard_oom.write_text(
        "llama_model_load: loading model from '/models/AD-00001-of-00003.gguf'\n"
        "ggml_backend_cuda_buffer_type_alloc_buffer: allocating 61440.00 MiB: "
        "cudaMalloc failed: out of memory\n",
        encoding="utf-8",
    )
    assert classify_failure(shard_oom) == "resource_exhausted"

    launch = tmp_path / "launch.log"
    launch.write_text('error while handling argument "--nonsense": invalid argument\n', encoding="utf-8")
    assert classify_failure(launch) == "launch_error"

    clamped_lbl = failure_label("card_clamped", clock_floor_pct=65)
    assert "65% clock floor" in clamped_lbl and "standby-keeper" in clamped_lbl

    # An indicative save is not a launch failure (Nightly 2026-12-22): its label
    # must not fall through to the unclassified-launch text.
    indicative_lbl = failure_label("indicative")
    assert indicative_lbl.startswith("indicative") and "unclassified" not in indicative_lbl


# ── verdicts.py & sizing.py ─────────────────────────────────────────────────


def test_measurement_verdict_matrix() -> None:
    assert measurement_verdict("1.77", "16", "0").verdict == "certified"
    r1 = measurement_verdict("20.0", "16", "0")
    assert r1.verdict == "refuse" and "load 20.0 on 16 cores" in r1.reason
    assert measurement_verdict("20.0", "16", "1").verdict == "indicative"
    r2 = measurement_verdict("1.0", "16", "0", "0", "", "2")
    assert r2.verdict == "refuse" and "2 CI runner worker(s)" in r2.reason
    r3 = measurement_verdict("1.0", "16", "0", "0", "15.2", "0")
    assert r3.verdict == "refuse" and "cpu pressure 15.2%" in r3.reason
    assert measurement_verdict("20.0", "16", "1", "1").verdict == "indicative"
    assert measurement_verdict("?", "16", "0").verdict == "refuse"


def test_measurement_verdict_refuses_a_load_that_is_most_of_the_machine() -> None:
    """Load below the core count is not "quiet" — 63% of the box certified a 10x scatter.

    Measured 2026-12-16 22:35-22:48, row 10 (Qwen2.5 1.5B MoE): the certification's five samples
    were 6.55 6.06 66.42 62.83 19.27 — two populations ten-fold apart, 89.58% spread — while the
    old rule (`load > cores`) passed it, because 7.53 does not exceed 12.  The same run's beam
    probes at one window scattered 19.70 to 118.05 tps.

    What each assertion would catch:

    * 7.53 on 12 cores refused: the row that actually happened.  A regression to `load > cores`
      returns certified here.
    * 2.28 on 12 cores certified: the run that DID certify cleanly at 31.62 tps with 5.83%
      spread.  A bound set too tight would refuse the sweep's own overhead and block every row.
    * the reason names the fraction and the bound, so the operator can see which side of it
      they are on rather than reading a bare verdict.
    * `load_frac_max_pct="0"` disables the test and leaves the absolute one, so the knob is a
      knob and not a trap.
    """
    r = measurement_verdict("7.53", "12", "0")
    assert r.verdict == "refuse", "63% of the machine must not certify a figure"
    assert "63% of the machine" in r.reason and "bound 50%" in r.reason

    assert measurement_verdict("2.28", "12", "0").verdict == "certified"

    # The knob: disabled, the absolute test alone decides, so 7.53 passes as it did before.
    assert measurement_verdict("7.53", "12", "0", load_frac_max_pct="0").verdict == "certified"
    # And a load above the cores is still refused with the fraction test off.
    assert measurement_verdict("13.0", "12", "0", load_frac_max_pct="0").verdict == "refuse"


def test_collapse_beam_spec_and_sizing() -> None:
    assert collapse_verdict("50.0", "20.0") is True
    assert collapse_verdict("1200.0", "20.0") is False
    assert collapse_verdict("50.0", "30.0") is False

    assert beam_anchors_flat("5", ["40.0", "41.5", "30.0"]) is None
    assert beam_anchors_flat("5", ["40.0", "41.5"]) == ("40.0", "41.5")

    assert beam_round_improved("41.78", "41.78", "2") is False
    assert beam_round_improved("41.78", "42.10", "2") is False
    assert beam_round_improved("41.78", "43.00", "2") is True
    assert beam_round_improved("0", "38.50", "2") is True

    assert spec_monotonic_stop("40.0", "0.60", "37.0", "0.50") is True
    assert spec_monotonic_stop("40.0", "0.60", "39.0", "0.50") is False

    assert combos(58000, 110000, True) == ["4096:1024", "2048:512", "1024:256"]
    assert combos(2500, 32000, False) == ["1024:256"]
    assert anchors(58000, 110000, True)[0] == "4096:1024"
    assert anchors(2500, 32000, False) == ["2048:512", "1024:512", "1024:256", "512:128"]

    assert moe_descent_next("") == 8
    assert moe_descent_next("64") == 999
    assert moe_descent_next("999") is None
    assert oom_remedy("24", 0, True, True) == "none"
    assert oom_remedy("24", 0, True, False) == "release"
    assert oom_remedy("auto", 0, True, False) == "experts"

    assert kv_bytes_per_element("f16") == 2.0
    assert kv_bytes_per_element("q8_0") == 1.06
    assert engram_off_fits("3000", "500", "4096", "512") == 0
    assert engram_off_fits("3500", "500", "4096", "512") == 1
    assert engram_off_fits("", "500", "4096") == 2


def test_ctx_that_kv_affords_bounds_the_ceiling_by_what_the_KV_can_hold() -> None:
    """The ceiling must be the largest ctx the KV budget pays for, rounded down.

    Measured 2026-12-15 19:15-19:37, `model autotune 4` on intel-xe-cuda.  The preflight
    printed `kv budget 1840 MiB` and `kv geometry: layers=28 kv_heads=8 head_dim=128 ->
    59.36 MiB/1k`, then climbed to ctx 61,440 anyway: the climb took its ceiling from
    START_CTX x mult, never from the budget, so the row could not be held on the card and
    CERTIFIED 6.06 tps.  Its own empty-cache probe at 30,720 read 49.41.

    The expected values come from the CRITERION — the largest multiple of 512 whose KV cost,
    priced as ``per_1k * ctx / 1024`` MiB (the unit ``__kv_mb_per_1k`` computes in), does not
    exceed the budget — not from whatever the function happens to return.  The docstring above
    is itself the witness for that unit: "30,720, at 1,781 MiB" is 59.36 x 30720 / 1024 = 1,780.8.
    The two pins moved from 30,720/61,952 when the divisor was corrected from 1000 to 1024
    tokens (2026-12-23); under the 1000 divisor the ceiling was 2.4 % low and, on a Dell row,
    clamped 65,536 -> 64,000 while printing a need that already fit the budget.

    What each assertion would catch:

    * 31,232 for (1840, 59.36): the largest 512-step that fits — it costs 1,810.5 MiB, and the
      next step, 31,744, costs 1,840.2 and does not.  A regression that stops pricing the budget
      returns 0 and no longer caps anything.
    * that 61,440 needs more than the budget: the arithmetic fact the clamp exists for, so a
      later "just round up" cannot silently re-admit the ctx that certified 6 tps.
    * 62,976 for the q4_0 geometry: the bound follows the quant actually in use rather than a
      single figure — q4_0 halves the cost, so the same budget affords twice the window.
    * 0 when either figure cannot be read: unpriced must stay unpriced, not become a guess.
    """
    assert ctx_that_kv_affords("1840", "59.36", "512") == 31232
    assert 59.36 * 31232 / 1024 <= 1840 < 59.36 * 31744 / 1024

    budget_mib = 1840
    needed_at_61440 = 59.36 * 61440 / 1024
    assert needed_at_61440 > budget_mib, "the clamp exists because 61,440 does not fit"

    assert ctx_that_kv_affords("1840", "29.68", "512") == 62976
    assert ctx_that_kv_affords("", "59.36") == 0
    assert ctx_that_kv_affords("1840", "") == 0
    assert ctx_that_kv_affords("0", "59.36") == 0


# ── http_probe.py + CLI ─────────────────────────────────────────────────────


def _start_mock_server() -> tuple[http.server.ThreadingHTTPServer, threading.Thread, str]:
    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            if self.path == "/props":
                body = json.dumps({"default_generation_settings": {"n_ctx": 8192}}).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            self.send_response(404)
            self.end_headers()

        def do_POST(self) -> None:
            length = int(self.headers.get("Content-Length") or 0)
            if length:
                self.rfile.read(length)
            if self.path.startswith("/inflated/"):
                time.sleep(0.01)
                body = json.dumps(
                    {
                        "usage": {"completion_tokens": 200, "prompt_tokens": 100},
                        "timings": {"predicted_per_second": 0, "prompt_per_second": 0, "predicted_ms": 500.0},
                    }
                ).encode("utf-8")
            elif self.path.startswith("/sentinel/"):
                time.sleep(0.01)
                body = json.dumps(
                    {
                        "usage": {"completion_tokens": 10, "prompt_tokens": 10},
                        "timings": {"predicted_per_second": 1500.0, "prompt_per_second": 200.0, "predicted_ms": 5.0},
                    }
                ).encode("utf-8")
            elif self.path.startswith("/error/"):
                self.send_response(500)
                self.end_headers()
                return
            elif self.path == "/stream_silent":
                body = b""
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Content-Length", "0")
                self.end_headers()
                self.wfile.write(body)
                return
            elif self.path == "/stream_reasoning":
                body = (
                    b'data: {"choices":[{"delta":{"reasoning_content":"think"}}]}\n\n'
                    b'data: {"choices":[{"delta":{"content":"ans"}}]}\n\n'
                    b"data: [DONE]\n\n"
                )
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            elif self.path.startswith("/fast/"):
                body = json.dumps(
                    {
                        "usage": {"completion_tokens": 16, "prompt_tokens": 32},
                        "timings": {"predicted_per_second": 42.5, "prompt_per_second": 120.0, "predicted_ms": 376.0},
                    }
                ).encode("utf-8")
            elif self.path.startswith("/decision_json/"):
                body = json.dumps({"error": "Model does not support text generation; use /v1/systemone"}).encode(
                    "utf-8"
                )
            elif self.path.startswith("/empty_usage/"):
                body = json.dumps({"usage": {"completion_tokens": 0, "prompt_tokens": 4}}).encode("utf-8")
            elif self.path.startswith("/legal_pass/"):
                body = json.dumps(
                    {
                        "choices": [{"message": {"role": "assistant", "content": "VERDICT: VALIDATED\nAll clear."}}],
                        "usage": {"completion_tokens": 8, "prompt_tokens": 12},
                    }
                ).encode("utf-8")
            elif self.path.startswith("/agentic_fenced/"):
                body = json.dumps(
                    {
                        "choices": [
                            {
                                "message": {
                                    "role": "assistant",
                                    "content": '```json\n[{"tool":"summarize","arguments":{"text":"rent"}}]\n```',
                                }
                            }
                        ],
                        "usage": {"completion_tokens": 12, "prompt_tokens": 12},
                    }
                ).encode("utf-8")
            else:
                time.sleep(0.01)
                body = json.dumps(
                    {
                        "usage": {"completion_tokens": 16, "prompt_tokens": 32},
                        "timings": {"predicted_per_second": 42.5, "prompt_per_second": 120.0, "predicted_ms": 376.0},
                    }
                ).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, format: str, *args: Any) -> None:
            return

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    thread = threading.Thread(target=server.serve_forever, daemon=True)
    thread.start()
    host_raw, port = server.server_address[:2]
    host = host_raw.decode("ascii") if isinstance(host_raw, bytes) else host_raw
    return server, thread, f"http://{host}:{port}"


def test_http_probes_and_stream(tmp_path: Path) -> None:
    server, thread, base_url = _start_mock_server()
    try:
        payload_file = tmp_path / "payload.json"
        payload_file.write_text(
            json.dumps({"messages": [{"role": "user", "content": "hi"}], "max_tokens": 64}), encoding="utf-8"
        )
        metrics_file = tmp_path / "metrics"
        served_ctx_file = tmp_path / "served_ctx"

        ok, res = bench_request_once(
            health_url=base_url,
            payload_path=payload_file,
            timeout_s=5.0,
            mode="quick",
            acc_len="1.2",
            acc_rate="0.5",
            spec_block=8,
            metrics_path=metrics_file,
            served_ctx_path=served_ctx_file,
        )
        assert ok is True
        assert res.decode_tps == 42.5
        assert res.served_ctx == 8192
        assert served_ctx_file.read_text(encoding="utf-8").strip() == "8192"
        assert "42.5|120||1.2|0.5|8|8192" in metrics_file.read_text(encoding="utf-8")

        # Counter-inflation clamp: max_tokens=64 caps completion_tokens=200 -> 64*1000/500 = 128.0
        ok_inf, res_inf = bench_request_once(
            health_url=f"{base_url}/inflated",
            payload_path=payload_file,
            timeout_s=5.0,
            mode="quick",
            acc_len="0",
            acc_rate="0",
            spec_block=0,
            metrics_path=metrics_file,
            served_ctx_path=served_ctx_file,
        )
        assert ok_inf is True
        assert res_inf.delivered_tokens == 64
        assert res_inf.decode_tps == 128.0

        # Sentinel in filled mode rejects >= 1000 tps as oom
        ok_sent, res_sent = bench_request_once(
            health_url=f"{base_url}/sentinel",
            payload_path=payload_file,
            timeout_s=5.0,
            mode="filled",
            acc_len="0",
            acc_rate="0",
            spec_block=0,
            metrics_path=metrics_file,
            served_ctx_path=served_ctx_file,
        )
        assert ok_sent is False
        assert res_sent.fail_type == "oom"
        assert metrics_file.read_text(encoding="utf-8").strip() == "0|0|oom"

        # HTTP 500 cleanly closes HTTPError without ResourceWarning
        ok_err, _ = bench_request_once(
            health_url=f"{base_url}/error",
            payload_path=payload_file,
            timeout_s=5.0,
            mode="quick",
            acc_len="0",
            acc_rate="0",
            spec_block=0,
            metrics_path=metrics_file,
            served_ctx_path=served_ctx_file,
        )
        assert ok_err is False

        assert ttft_preflight(base_url, timeout_s=5.0) is True
        assert ttft_preflight(f"{base_url}/error", timeout_s=5.0) is False

        stream_payload = tmp_path / "ttft.json"
        build_ttft_payload(128, stream_payload, "hello world ")
        built = json.loads(stream_payload.read_text(encoding="utf-8"))
        assert built["stream"] is True and built["max_tokens"] == 64

        body_file = tmp_path / "body"
        with pytest.raises(LLMClientError, match="without a content token"):
            ttft_stream_probe(f"{base_url}/stream_silent", stream_payload, time.time_ns(), body_file)

        st = ttft_stream_probe(f"{base_url}/stream_reasoning", stream_payload, time.time_ns(), body_file)
        assert st.token_count == 2
        assert st.ttft_ms >= 0

        # Sub-millisecond mock response still records elapsed_ms >= 1 and succeeds
        ok_fast, res_fast = bench_request_once(
            health_url=f"{base_url}/fast",
            payload_path=payload_file,
            timeout_s=5.0,
            mode="quick",
            acc_len="0",
            acc_rate="0",
            spec_block=0,
            metrics_path=metrics_file,
            served_ctx_path=served_ctx_file,
        )
        assert ok_fast is True
        assert res_fast.elapsed_ms >= 1
    finally:
        server.shutdown()
        thread.join(timeout=2)
        server.server_close()


def test_cli_help_and_dispatch(capsys: pytest.CaptureFixture[str]) -> None:
    proc = subprocess.run(
        [sys.executable, "-m", "tools.autotune", "--help"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        timeout=10,
        check=False,
    )
    assert proc.returncode == 0
    assert "clock-verdict" in proc.stdout

    rc = cli_main(["clock-verdict", "--floor", "60", "--tol", "10", "--", "47", "82", "0", "5", "82"])
    assert rc == 0
    assert capsys.readouterr().out == "ok"

    # Malformed env-derived integer flags fall back cleanly instead of aborting argparse
    rc_bad = cli_main(["clock-verdict", "--floor", "bad", "--tol", "nope", "--", "47", "82", "0", "5", "82"])
    assert rc_bad == 0
    assert capsys.readouterr().out == "ok"
    rc_lbl = cli_main(["failure-label", "--floor", "bad", "--", "card_clamped"])
    assert rc_lbl == 0
    assert "60% clock floor" in capsys.readouterr().out


def test_reasoning_flags_and_shell_parity() -> None:
    assert reasoning_flags("Qwen4-35B-A3B.gguf", "qwen4exp", "") == ["--reasoning-budget", "96"]
    assert reasoning_flags("model.gguf", "qwen4moe", "") == ["--reasoning-budget", "96"]
    assert reasoning_flags("Qwen4-35B-A3B.gguf", "qwen3", "") == ["--reasoning-budget", "96"]
    assert reasoning_flags("Llama-3-8B.gguf", "llama", "") == []
    assert reasoning_flags("Qwen4-35B-A3B.gguf", "qwen4exp", "0") == ["--reasoning-budget", "0"]
    assert reasoning_flags("Qwen4-35B-A3B.gguf", "qwen4exp", "-1") == ["--reasoning-budget", "-1"]
    assert reasoning_flags("Qwen4-35B-A3B.gguf", "qwen4exp", "off") == []
    assert reasoning_flags("Qwen4-35B-A3B.gguf", "qwen4exp", "bad-val") == []

    # Verify autotune-model.sh wires reasoning_args into BOTH _launch_server and _launch_ttft_server
    am_src = Path(__file__).resolve().parents[1] / "scripts" / "autotune-model.sh"
    am_text = am_src.read_text(encoding="utf-8")
    assert am_text.count("-m tools.autotune reasoning-flags") == 2
    assert am_text.count('"${reasoning_args[@]}"') == 2

    # Verify exact parity with scripts/11e-llm-model.sh:__model_launch_reasoning_flags
    e11_src = Path(__file__).resolve().parents[1] / "scripts" / "11e-llm-model.sh"
    cases = [
        ("Qwen4-35B-A3B.gguf", "qwen4exp", ""),
        ("Llama-3-8B.gguf", "llama", ""),
        ("Qwen4-35B-A3B.gguf", "qwen4exp", "0"),
        ("Qwen4-35B-A3B.gguf", "qwen4exp", "off"),
    ]
    for row_file, row_arch, override in cases:
        script = f"""
        eval "$(sed -n '/^function __model_launch_reasoning_flags()/,/^}}/p' '{e11_src}')"
        LLAMA_REASONING_BUDGET='{override}' __model_launch_reasoning_flags '{row_file}' '{row_arch}'
        """
        proc = subprocess.run(
            ["bash", "-c", script],
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=10,
            check=False,
        )
        assert proc.returncode == 0
        shell_out = [line for line in proc.stdout.splitlines() if line]
        assert shell_out == reasoning_flags(row_file, row_arch, override)


def test_bench_preflight_step_variants(tmp_path: Path) -> None:
    server, thread, base_url = _start_mock_server()
    try:
        assert bench_preflight_step(base_url, timeout_s=5.0) == "ready"
        assert bench_preflight_step(f"{base_url}/empty_usage", timeout_s=5.0) == "retry"
        assert bench_preflight_step(f"{base_url}/decision_json", timeout_s=5.0) == "decision_err"

        log_file = tmp_path / "bench.log"
        log_file.write_text("error: this is a decision model without text generation\n", encoding="utf-8")
        assert bench_preflight_step(f"{base_url}/empty_usage", log_file, timeout_s=5.0) == "decision_err"
        assert bench_preflight_step(f"{base_url}/error", log_file, timeout_s=5.0) == "decision_err"

        assert cli_main(["bench-preflight-step", "--url", base_url]) == 0
        assert cli_main(["bench-preflight-step", "--url", f"{base_url}/empty_usage"]) == 1
        assert cli_main(["bench-preflight-step", "--url", f"{base_url}/decision_json"]) == 2
    finally:
        server.shutdown()
        thread.join(timeout=2)
        server.server_close()


def test_task_quality_probe_variants(capsys: pytest.CaptureFixture[str]) -> None:
    server, thread, base_url = _start_mock_server()
    try:
        t_ok, c_ok, msg = task_quality_probe(f"{base_url}/legal_pass", "legal", "Check doc", timeout_s=5.0)
        assert t_ok is True and c_ok is True and "passed" in msg

        t_ok2, c_ok2, msg2 = task_quality_probe(f"{base_url}/agentic_fenced", "agentic", "Call tool", timeout_s=5.0)
        assert t_ok2 is True and c_ok2 is False and "fenced-json" in msg2

        t_ok3, c_ok3, msg3 = task_quality_probe(f"{base_url}/error", "legal", "Check doc", timeout_s=5.0)
        assert t_ok3 is False and c_ok3 is False and "no response" in msg3

        assert (
            cli_main(
                [
                    "task-quality-probe",
                    "--url",
                    f"{base_url}/legal_pass",
                    "--workload",
                    "legal",
                    "--prompt",
                    "Check doc",
                    "--timeout",
                    "5",
                ]
            )
            == 0
        )
        assert "passed" in capsys.readouterr().out
        assert (
            cli_main(
                [
                    "task-quality-probe",
                    "--url",
                    f"{base_url}/error",
                    "--workload",
                    "legal",
                    "--prompt",
                    "Check doc",
                    "--timeout",
                    "5",
                ]
            )
            == 3
        )
        capsys.readouterr()
    finally:
        server.shutdown()
        thread.join(timeout=2)
        server.server_close()


def test_autotune_result_validation_and_bool_rejection() -> None:
    with pytest.raises(ValidationError):
        AutotuneResult.model_validate({"outcome": "certified", "unexpected": 1})

    with pytest.raises(ValidationError, match="boolean"):
        AutotuneResult(exit_rc=True)
    with pytest.raises(ValidationError, match="boolean"):
        AutotuneResult(best_ctx=False)
    with pytest.raises(ValidationError, match="boolean"):
        AutotuneResult(baseline_held_mib=True)
    with pytest.raises(ValueError, match="boolean"):
        build_autotune_result(rc=True)


def test_autotune_result_certified_census_and_kept_certified(tmp_path: Path) -> None:
    out_file = tmp_path / "result.env"
    res = build_autotune_result(
        rc=0,
        meas_state="certified",
        model_file="Qwen4-35B-A3B.gguf",
        row_num="4",
        baseline_mode="census",
        baseline_as_of="2026-12-13T12:00:00Z",
        baseline_held_mib=2100,
        baseline_cap_mib=12288,
        baseline_tenants="llama-cuda-qwen3embedding-embed.service",
        baseline_tenant_count=1,
        best_ctx=131072,
        best_b="4096",
        best_u="1024",
        best_tps="42.15",
        row_kept_certified=True,
    )
    rendered = write_autotune_result(out_file, res)
    disk_text = out_file.read_text(encoding="utf-8")
    assert disk_text == rendered
    lines = disk_text.splitlines()
    assert lines[0:3] == ["outcome=certified", "stage=certified", "classification=certified"]
    assert "exit_rc=0" in lines
    assert "model=Qwen4-35B-A3B.gguf" in lines
    assert "row=4" in lines
    assert "baseline=census" in lines
    assert "baseline_held_mib=2100" in lines
    assert "baseline_cap_mib=12288" in lines
    assert "baseline_tenants=llama-cuda-qwen3embedding-embed.service" in lines
    assert "baseline_tenant_count=1" in lines
    assert "config=ctx=131072 batch=4096 ubatch=1024 tps=42.15" in lines
    assert "state=certified" in lines
    assert "meas_state=certified" in lines
    assert lines[-1] == "registry_state=kept_certified"


def test_autotune_result_launch_collapse_preflight_and_cli(tmp_path: Path) -> None:
    fail_file = tmp_path / "fail"
    fail_file.write_text(
        "\n".join(
            [
                "classification=resource_exhausted",
                "config=ctx=65536 batch=4096 ubatch=1024 ngl=999",
                "log=/tmp/bench.log",
                "tail=cudaMalloc failed: out of memory",
                "tail=failed to allocate KV buffer",
            ]
        )
        + "\n",
        encoding="utf-8",
    )
    cli_out = tmp_path / "cli_result.env"
    rc = cli_main(
        [
            "write-result",
            "--out",
            str(cli_out),
            "--rc",
            "1",
            "--model",
            "Big.gguf",
            "--row",
            "2",
            "--fail-file",
            str(fail_file),
            "--final-registry-state",
            "untested",
        ]
    )
    assert rc == 0
    launch_lines = cli_out.read_text(encoding="utf-8").splitlines()
    assert launch_lines[:3] == [
        "outcome=not_certified",
        "stage=launch",
        "classification=resource_exhausted",
    ]
    assert "reason=resource exhaustion (OOM / failed allocation)" in launch_lines
    assert "config=ctx=65536 batch=4096 ubatch=1024 ngl=999" in launch_lines
    assert "log=/tmp/bench.log" in launch_lines
    assert "tail=cudaMalloc failed: out of memory" in launch_lines
    assert "tail=failed to allocate KV buffer" in launch_lines
    assert launch_lines[-1] == "registry_state=untested"

    collapse_res = build_autotune_result(
        rc=3,
        collapse_detail="certified 5.0 tps vs 25.0 tps earlier (>=2x drop)",
        exit3_reason="tps_collapse",
        model_file="Collapse.gguf",
        row_num="1",
    )
    collapse_text = render_autotune_result(collapse_res)
    assert "stage=collapse" in collapse_text
    assert "classification=adapter_degraded" in collapse_text
    assert "detail=certified 5.0 tps vs 25.0 tps earlier (>=2x drop)" in collapse_text
    assert "exit3_reason=tps_collapse" in collapse_text

    clock_res = build_autotune_result(
        rc=1,
        preflight_stage="clock",
        preflight_class="card_clamped",
        preflight_detail="SM stayed at 45% (clamped)",
        model_file="Clamp.gguf",
        row_num="3",
    )
    clock_text = render_autotune_result(clock_res, clock_floor_pct=65)
    assert "stage=clock" in clock_text
    assert "classification=card_clamped" in clock_text
    assert "below the 65% clock floor" in clock_text
    assert "detail=SM stayed at 45% (clamped)" in clock_text


def test_a_transport_failure_is_named_rather_than_called_a_crash() -> None:
    """The class the harness reads back must distinguish three different next steps.

    Measured 2026-12-13 at ctx 40,960: the server completed the sample
    (``eval time 71813.99 ms / 256 tokens``) and the row was filed as
    ``unclassified crash (no failure token recorded)``, because the probe died on an exception
    the old handler did not catch and so never wrote a class.  Criterion: a timeout, a
    truncated response and any other wire fault each carry their own token, and nothing is
    left blank.
    """
    import http.client as http_client

    from tools.autotune.http_probe import _classify_probe_error

    assert _classify_probe_error(TimeoutError("timed out")) == "request_timeout"
    assert _classify_probe_error(OSError("Connection reset by peer")) == "response_truncated"
    assert _classify_probe_error(http_client.RemoteDisconnected("closed")) == "response_truncated"
    assert _classify_probe_error(http_client.IncompleteRead(b"x", 10)) == "response_truncated"
    assert _classify_probe_error(ValueError("bad payload")) == "probe_error"


def test_the_thermal_bit_is_judged_as_a_share_not_a_single_sample(tmp_path: Path) -> None:
    """A flicker of the driver's SW-thermal bit must not condemn a whole measurement.

    Measured 2026-12-13 21:19: a row that cleared the floor at ctx 27,648 (trimmed spread 2.59%)
    was stamped INDICATIVE for "SW Thermal Slowdown was ACTIVE during measurement", on a card
    reading 63 C with `sw_thermal_slowdown: Not Active` minutes later.  The sampler takes ~130
    samples per bench, and the old predicate answered "seen in ANY sample".

    Criterion: a single flagged sample out of many reports a share near zero; a sustained cap
    reports 100%.
    """
    from tools.autotune.clocks import (
        clock_throttle_counts_from_samples,
        clock_throttle_from_samples,
        clock_throttle_pct_from_samples,
    )

    flicker = tmp_path / "flicker.csv"
    rows = ["1800,2100,70,0x0000000000000000,25.0,60"] * 137
    rows.append("1800,2100,71,0x0000000000000020,25.0,60")
    flicker.write_text("\n".join(rows) + "\n", encoding="utf-8")
    assert clock_throttle_counts_from_samples(flicker) == (1, 138)
    assert clock_throttle_pct_from_samples(flicker) == 0
    # The old predicate still sees the bit — that is the behaviour being replaced, and it stays
    # available for callers that want "was it ever seen".
    assert clock_throttle_from_samples(flicker) is True

    sustained = tmp_path / "sustained.csv"
    sustained.write_text("\n".join(["1800,2100,88,0x0000000000000020,30.0,60"] * 40) + "\n", encoding="utf-8")
    assert clock_throttle_pct_from_samples(sustained) == 100
    assert clock_throttle_counts_from_samples(sustained) == (40, 40)


def test_a_clock_trend_must_cross_a_regime_to_demote(tmp_path: Path) -> None:
    """Two boosted halves are comparable however much they wiggle.

    Measured 2026-12-14 03:57 in the model-bench autotune stage: a row cleared the floor at
    ctx 26,112 with 33.31 tps and was demoted for "SM clock trend 15% > 10%", where the half
    medians were ~1,830 and ~2,100 MHz — both boosted, so the 15% was their ratio, not a change
    of state.

    Criterion: a drift above tolerance with a steady bus demotes only when the window's LOW END
    fell below the clock floor; an unreadable low end keeps the strict refuse.
    """
    from tools.autotune.clocks import clock_verdict

    # boosted throughout (low 87%) and a steady bus → the figure stands
    assert clock_verdict("15", "87", "0", "5", "87", floor_pct=60, tol_pct=10).verdict == "ok"
    # part of the window sat in the cold regime (low 18%) → still a trend
    assert clock_verdict("15", "87", "0", "5", "18", floor_pct=60, tol_pct=10).verdict == "trend"
    # an unreadable low end cannot promote the row
    assert clock_verdict("15", "87", "0", "5", "", floor_pct=60, tol_pct=10).verdict == "trend"
    # a trending bus keeps its own refusal whatever the level
    assert clock_verdict("15", "87", "0", "40", "87", floor_pct=60, tol_pct=10).verdict == "trend"
    # and an in-tolerance window is still ok
    assert clock_verdict("3", "87", "0", "5", "85", floor_pct=60, tol_pct=10).verdict == "ok"


def test_trend_arm_is_refutable_by_no_clamp_evidence_dell_row10(tmp_path: Path) -> None:
    """Paired falsifier, Dell row 10 shapes (2026-12-21).

    P1 held steady at 735/2100 (35%) and was demoted by the trend arm, which
    never consulted the card's throttle bits — floor honoured the v202
    no-clamp evidence, trend could not be refuted by anything.  Criterion:
    the held-low shape with NO cap bits and a steady bus must not read
    trend; the identical shape with 0x20 on most samples must still demote
    (floor).  Only the pair distinguishes "evidence honoured" from "arm
    disabled".
    """
    held_low = tmp_path / "held_low_no_cap.csv"
    held_low.write_text("735,2100,75,0x1,12,60\n" * 48, encoding="utf-8")
    ev = clamp_evidence(held_low)
    assert ev is not None and ev.clamped is False
    tr = bus_trend(held_low)
    assert tr is not None and tr <= 10
    low = clock_low_pct(held_low)
    assert low == 35
    # P1's drift figure (37) against its OWN evidence: no clamp, steady bus.
    assert clock_verdict("37", "35", "0", str(tr), str(low)).verdict == "ok"
    # A moving bus still trends even with no cap bits.
    assert clock_verdict("37", "35", "0", "18", "35").verdict == "trend"
    # Unreadable evidence keeps the strict refuse.
    assert clock_verdict("37", "35", "", "5", "35").verdict == "floor"

    capped = tmp_path / "held_low_capped.csv"
    capped.write_text("735,2100,75,0x20,12,60\n" * 48, encoding="utf-8")
    ev2 = clamp_evidence(capped)
    assert ev2 is not None and ev2.clamped is True
    assert clock_verdict("37", "35", "1", str(tr), "35").verdict == "floor"
