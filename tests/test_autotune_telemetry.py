"""Hermetic thermal/clock clamp gate tests: synthetic samples only."""

from __future__ import annotations

import pytest

from tools.autotune.depth_confirm import Finalist, confirm_finalists_at_depth
from tools.autotune.depth_probe import DepthProbeRecord
from tools.autotune.telemetry import ProbeTelemetry, telemetry_from_samples


def _samples(tmp_path, sm, mx=3000, n=20):
    p = tmp_path / "samples.csv"
    p.write_text("\n".join(f"{sm},{mx},65" for _ in range(n)) + "\n")
    return p


def test_healthy_samples_ok(tmp_path):
    t = telemetry_from_samples(_samples(tmp_path, 2900))
    assert t.status == "ok" and t.pct_of_max is not None


def test_clamped_samples_flagged(tmp_path):
    t = telemetry_from_samples(_samples(tmp_path, 900))  # 30% of max, standby precedent
    assert t.status == "clamped" and "floor 60%" in (t.reason or "")


def _samples_with_bits(tmp_path, sm, mask, mx=3000, n=20):
    """Samples carrying a throttle mask in column 4, as SMI_QUERY now captures."""
    p = tmp_path / "samples-bits.csv"
    p.write_text("\n".join(f"{sm},{mx},65,{mask}" for _ in range(n)) + "\n")
    return p


def test_a_sustained_thermal_share_is_thermal_limited_with_the_share_attached(tmp_path):
    """Dell 2026-12-23: rows 17/18 certified with 56 % and 88 % thermal shares, then every
    finalist of both was refused here as "clock clamped: working stretch 39 % of max" and the
    depth records came back PROVISIONAL.  Wayne's ruling is that a row measured at a recorded
    thermal share stands thermal-limited WITH that share attached (not certified-unclamped,
    not VOID), so the gate must carry the share, not
    convert it into a refusal.  Catches: the depth gate re-litigating a verdict the autotune
    already made, which made every depth confirmation on a hot box provisional.
    """
    t = telemetry_from_samples(_samples_with_bits(tmp_path, 900, "0x20"))  # 30 % of max, hot
    assert t.status == "thermal"
    assert t.thermal_pct == 100
    assert "thermal-limited" in (t.reason or "") and "attached" in (t.reason or "")
    assert "not certified-unclamped" in (t.reason or "")


def test_a_host_clamp_without_the_thermal_bit_still_refuses(tmp_path):
    """The falsifier for the case above: same low clock, no thermal bit — that is the host
    holding the card down (Modern Standby precedent) and it must stay `clamped`."""
    t = telemetry_from_samples(_samples_with_bits(tmp_path, 900, "0x0"))
    assert t.status == "clamped"
    assert t.thermal_pct == 0


def test_a_thermal_blip_below_the_bound_does_not_explain_a_low_clock(tmp_path):
    """One hot sample in twenty is a blip, not a share: the bound (50 %) is what the
    LLM_AUTOTUNE_THERMAL_FRACTION_PCT ruling stands on, so a single sample must not certify."""
    p = tmp_path / "mixed.csv"
    p.write_text("900,3000,65,0x20\n" + "900,3000,65,0x0\n" * 19 + "\n")
    t = telemetry_from_samples(p)
    assert t.status == "clamped"
    assert t.thermal_pct == 5


def test_a_thermally_explained_finalist_does_not_force_provisional():
    """The depth record carries the share instead of a refusal (v238's rule, depth edition)."""
    tele = ProbeTelemetry(
        status="thermal", low_pct=39, thermal_pct=56, reason="thermal share 56% of samples (bound 50%)"
    )
    r = _confirm({"base": tele})
    assert r["status"] == "certified"
    assert r["telemetry"]["base"]["thermal_pct"] == 56


def test_absent_and_malformed_unknown_never_fabricated(tmp_path):
    assert telemetry_from_samples(None).status == "unknown"
    bad = tmp_path / "bad.csv"
    bad.write_text("nonsense\n")
    t = telemetry_from_samples(bad)
    assert t.status == "unknown" and t.pct_of_max is None
    with pytest.raises(ValueError):
        telemetry_from_samples(None, floor_pct=0)


def _rec(depth, mean):
    return DepthProbeRecord(
        test="tg",
        depth=depth,
        n_prompt=0,
        n_gen=128,
        mean_tps=mean,
        stddev_tps=0.1,
        reps=3,
        engine_build="b1",
        engine_commit="abc",
        backends="CUDA",
    )


def _confirm(telemetry=None):
    table = {"base": [_rec(0, 200.0), _rec(8192, 190.0)], "q8kv": [_rec(0, 180.0), _rec(8192, 170.0)]}
    return confirm_finalists_at_depth(
        "m.gguf", [Finalist("base"), Finalist("q8kv")], measure=lambda f: table[f.name], telemetry=telemetry
    )


def test_clamped_finalist_never_certifies():
    r = _confirm(
        {
            "base": ProbeTelemetry(
                status="clamped", low_pct=30, reason="clock clamped: working stretch 30% of max, floor 60%"
            )
        }
    )
    assert r["status"] == "provisional" and r["winner"] is None
    assert any("clamped" in x for x in r["provisional_reasons"])
    assert r["telemetry"]["base"]["status"] == "clamped"
    assert r["telemetry"]["q8kv"]["status"] == "unknown"


def test_absent_telemetry_unknown_not_blocking():
    r = _confirm()
    assert r["status"] == "certified" and r["winner"] == "base"
    assert r["telemetry"]["base"]["status"] == "unknown"
