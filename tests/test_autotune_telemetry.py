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

def test_absent_and_malformed_unknown_never_fabricated(tmp_path):
    assert telemetry_from_samples(None).status == "unknown"
    bad = tmp_path / "bad.csv"
    bad.write_text("nonsense\n")
    t = telemetry_from_samples(bad)
    assert t.status == "unknown" and t.pct_of_max is None
    with pytest.raises(ValueError):
        telemetry_from_samples(None, floor_pct=0)

def _rec(depth, mean):
    return DepthProbeRecord(test="tg", depth=depth, n_prompt=0, n_gen=128,
        mean_tps=mean, stddev_tps=0.1, reps=3, engine_build="b1",
        engine_commit="abc", backends="CUDA")

def _confirm(telemetry=None):
    table = {"base": [_rec(0, 200.0), _rec(8192, 190.0)],
             "q8kv": [_rec(0, 180.0), _rec(8192, 170.0)]}
    return confirm_finalists_at_depth("m.gguf", [Finalist("base"), Finalist("q8kv")],
        measure=lambda f: table[f.name], telemetry=telemetry)

def test_clamped_finalist_never_certifies():
    r = _confirm({"base": ProbeTelemetry(status="clamped", low_pct=30,
                                          reason="clock clamped: working stretch 30% of max, floor 60%")})
    assert r["status"] == "provisional" and r["winner"] is None
    assert any("clamped" in x for x in r["provisional_reasons"])
    assert r["telemetry"]["base"]["status"] == "clamped"
    assert r["telemetry"]["q8kv"]["status"] == "unknown"

def test_absent_telemetry_unknown_not_blocking():
    r = _confirm()
    assert r["status"] == "certified" and r["winner"] == "base"
    assert r["telemetry"]["base"]["status"] == "unknown"
