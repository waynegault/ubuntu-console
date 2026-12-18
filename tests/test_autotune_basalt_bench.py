"""Basalt endpoint bench: stubs are captured ASUS response shapes.

Health/models bodies are the 2026-12-18 captures (json.dumps spacing,
kv supported/experimental lists); timings keys are the lane --smoke set.
"""

from __future__ import annotations

import pytest

from tools.autotune.basalt_bench import (
    BasaltBenchError,
    confirm_basalt_candidates,
    kv_candidates_from_models,
    parse_health,
    parse_timings,
    probe_endpoint,
)
from tools.autotune.depth_probe import DepthProbeRecord
from tools.autotune.telemetry import ProbeTelemetry

CAPTURED_HEALTH = {
    "status": "ok",
    "max_context": 32768,
    "model": "Qwen4-35B-A3B",
    "loaded": True,
    "loading": False,
    "service": "basalt",
}
CAPTURED_MODELS = {
    "object": "list",
    "data": [
        {
            "id": "Qwen4-35B-A3B",
            "status": {"value": "loaded"},
            "kv": {"supported": ["fp16", "int8", "nvfp4", "k8v4", "k8v5"], "default": "fp16", "experimental": ["k8v5"]},
            "basalt": {"gpus": 1, "kv": "int8"},
            "context_length": 32768,
        }
    ],
}


def test_captured_health_and_kv_candidates():
    assert parse_health(CAPTURED_HEALTH)
    assert not parse_health({"loaded": True, "loading": True})
    # k8v5 is engine-flagged experimental: never swept.
    assert kv_candidates_from_models(CAPTURED_MODELS) == ("fp16", "int8", "nvfp4", "k8v4")


def _transport(tg_by_depth):
    def send(path, payload):
        assert path == "/v1/chat/completions"
        words = payload["messages"][0]["content"].count("alpha")
        depth = 8192 if words > 4096 else 0
        return {
            "timings": {
                "prompt_n": words + 8,
                "prompt_per_second": 900.0,
                "predicted_n": 128,
                "predicted_ms": 1300.0,
                "predicted_per_second": tg_by_depth[depth],
            }
        }

    return send


def test_probe_endpoint_records_per_depth():
    records = probe_endpoint(reps=3, transport=_transport({0: 97.0, 8192: 80.0}))
    tg = {(r.test, r.depth): r for r in records}
    assert tg[("tg", 0)].mean_tps == 97.0
    assert tg[("tg", 8192)].mean_tps == 80.0
    assert tg[("pp", 8192)].n_prompt > 8192
    assert all(r.engine_build == "basalt-0.8.0" for r in records)


def test_short_prompt_is_unmeasured_not_depth_zero():
    with pytest.raises(BasaltBenchError, match="far short"):
        parse_timings(
            {"timings": {"prompt_n": 100, "prompt_per_second": 1.0, "predicted_n": 1, "predicted_per_second": 1.0}},
            depth=8192,
        )
    with pytest.raises(BasaltBenchError, match="no timings"):
        parse_timings({}, depth=0)


def _rec(depth, mean, test="tg"):
    return DepthProbeRecord(
        test=test,
        depth=depth,
        n_prompt=512,
        n_gen=128,
        mean_tps=mean,
        stddev_tps=0.5,
        reps=3,
        engine_build="basalt-0.8.0",
        backends="basalt",
    )


def _candidates():
    return {
        "int8": [_rec(0, 97.0), _rec(8192, 80.0), _rec(0, 900.0, "pp")],
        "fp16": [_rec(0, 90.0), _rec(8192, 74.0), _rec(0, 850.0, "pp")],
    }


def test_confirm_certifies_consistent_winner():
    r = confirm_basalt_candidates(_candidates(), ctx=32768)
    assert r["status"] == "certified" and r["serving_kv"] == "int8"
    assert r["meas_state"] == "certified" and r["tps"] == 97.0
    assert r["prefill_tps"] == 900.0 and r["tg_depth_tps"] == 80.0


def test_clamped_candidate_is_indicative_never_certified():
    tele = {"int8": ProbeTelemetry(status="clamped", low_pct=30, reason="clock clamped")}
    r = confirm_basalt_candidates(_candidates(), ctx=32768, telemetry=tele)
    assert r["status"] == "provisional" and r["meas_state"] == "indicative"
    assert r["serving_kv"] == "int8"  # best measured still serves, labelled
