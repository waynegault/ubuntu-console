"""Hermetic tests for the depth-aware llama-bench probe seam.

No GPU or llama-bench binary: argv building and JSON parsing are pure,
and the runner is injected. The one hardware-touching path
(subprocess) is exercised only on-box by Wayne.
"""

from __future__ import annotations

import json
import os

import pytest

from tools.autotune.confirmation import confirm_top_k_at_depths
from tools.autotune.depth_probe import (
    DepthProbeError,
    build_llama_bench_args,
    depth_probe_callable,
    parse_depths,
    parse_llama_bench_rows,
    run_depth_probe,
)

ROWS = [
    {"n_prompt": 512, "n_gen": 0, "n_depth": 0, "avg_ts": 900.0, "stddev_ts": 12.5,
     "build_number": 13141, "build_commit": "abc1234", "backends": "CUDA"},
    {"n_prompt": 0, "n_gen": 128, "n_depth": 0, "avg_ts": 100.0, "stddev_ts": 1.5,
     "build_number": 13141, "build_commit": "abc1234", "backends": "CUDA"},
    {"n_prompt": 0, "n_gen": 128, "n_depth": 8192, "avg_ts": 62.0, "stddev_ts": 2.25,
     "build_number": 13141, "build_commit": "abc1234", "backends": "CUDA"},
    {"n_prompt": 512, "n_gen": 128, "n_depth": 0, "avg_ts": 50.0, "stddev_ts": 1.0},
    {"n_prompt": 0, "n_gen": 128, "n_depth": 32768, "avg_ts": 0.0, "stddev_ts": 0.0},
]


def test_args_carry_depths_and_reps() -> None:
    args = build_llama_bench_args("model.gguf")
    assert args[args.index("-d") + 1] == "0,8192"
    assert args[args.index("-r") + 1] == "3"
    assert args[args.index("-p") + 1] == "512"
    assert args[args.index("-n") + 1] == "128"
    assert build_llama_bench_args("m", depths=[8192], extra="-fa on")[-2:] == ["-fa", "on"]


def test_parse_depths_validation() -> None:
    assert parse_depths("0,8192") == [0, 8192]
    for bad in ("", "0,0", "-1", "x"):
        with pytest.raises(ValueError):
            parse_depths(bad)


def test_rows_become_per_depth_records_with_stddev_and_provenance() -> None:
    records = parse_llama_bench_rows(ROWS, reps=3)
    tg = {(r.test, r.depth): r for r in records}
    assert set(tg) == {("pp", 0), ("tg", 0), ("tg", 8192)}  # combined + zero rows dropped
    deep = tg[("tg", 8192)]
    assert deep.mean_tps == 62.0
    assert deep.stddev_tps == 2.25
    assert deep.engine_build == "b13141"
    assert deep.engine_commit == "abc1234"
    assert deep.as_dict()["depth"] == 8192


def test_run_depth_probe_uses_injected_runner() -> None:
    seen: list[list[str]] = []

    def fake_runner(argv: list[str]) -> str:
        seen.append(argv)
        return "log noise\n" + json.dumps(ROWS)

    records = run_depth_probe("model.gguf", depths=(0, 8192), runner=fake_runner)
    assert seen[0][0] == "llama-bench"
    assert seen[0][seen[0].index("-d") + 1] == "0,8192"
    assert {r.depth for r in records} == {0, 8192}
    with pytest.raises(DepthProbeError):
        run_depth_probe("m", runner=lambda argv: "no json here")


def test_depth_callable_feeds_confirmation_per_depth() -> None:
    per_candidate = {
        "shallow-fast": parse_llama_bench_rows([
            {"n_prompt": 0, "n_gen": 128, "n_depth": 0, "avg_ts": 120.0, "stddev_ts": 1.0},
            {"n_prompt": 0, "n_gen": 128, "n_depth": 8192, "avg_ts": 40.0, "stddev_ts": 1.0},
        ]),
        "deep-steady": parse_llama_bench_rows([
            {"n_prompt": 0, "n_gen": 128, "n_depth": 0, "avg_ts": 100.0, "stddev_ts": 1.0},
            {"n_prompt": 0, "n_gen": 128, "n_depth": 8192, "avg_ts": 80.0, "stddev_ts": 1.0},
        ]),
    }
    probe = depth_probe_callable(lambda name: per_candidate[name])
    assert probe("shallow-fast", 32768) is None  # unmeasured, never zero
    results = confirm_top_k_at_depths(["shallow-fast", "deep-steady"], probe, rounds=3)
    assert results[0].winner == "shallow-fast"
    assert results[8192].winner == "deep-steady"
    deep = {c.name: c for c in results[8192].candidates}
    assert deep["deep-steady"].depth == 8192
    assert deep["deep-steady"].stddev_tps == 0.0


def test_malformed_rows_never_crash_or_fabricate_depth_zero() -> None:
    rows = [
        {"n_prompt": "512", "n_gen": 0, "n_depth": 0, "avg_ts": 900.0},
        {"n_prompt": 0, "n_gen": 128, "n_depth": -1, "avg_ts": 100.0},
        {"n_prompt": 0, "n_gen": 128, "avg_ts": 100.0},
        {"n_prompt": 0, "n_gen": 128, "n_depth": 0, "avg_ts": float("nan")},
        {"n_prompt": 0, "n_gen": 128, "n_depth": 0, "avg_ts": 100.0, "stddev_ts": float("inf")},
        {"n_prompt": 0, "n_gen": 128, "n_depth": 0, "avg_ts": 999.0},
    ]
    records = parse_llama_bench_rows(rows)
    assert [(r.test, r.depth, r.mean_tps, r.stddev_tps) for r in records] == [("tg", 0, 100.0, 0.0)]


def test_build_args_rejects_bad_model_reps_ngl_extra() -> None:
    for kwargs in ({"model": "  "}, {"model": "m", "reps": True}, {"model": "m", "ngl": -1}, {"model": "m", "extra": "'unclosed"}):
        with pytest.raises(ValueError):
            build_llama_bench_args(**kwargs)


def test_run_depth_probe_rejects_bad_timeout() -> None:
    with pytest.raises(ValueError):
        run_depth_probe("m.gguf", runner=lambda argv: "[]", timeout_s=0)


def test_depth_probe_default_ngl_follows_the_box_profile(monkeypatch: pytest.MonkeyPatch) -> None:
    """Dell audit: depth probe/confirm defaulted ngl=99, so a Dell run that
    did not pass --ngl probed at full offload instead of its profile's 24.
    The shell exports LLAMA_GPU_LAYERS from the host profile; the default
    must follow it, and only fall back to 99 when no profile spoke."""
    seen: list[list[str]] = []

    def fake_runner(argv: list[str]) -> str:
        seen.append(argv)
        return json.dumps(ROWS)

    monkeypatch.setenv("LLAMA_GPU_LAYERS", "24")
    run_depth_probe("model.gguf", depths=(0,), runner=fake_runner)
    assert seen[0][seen[0].index("-ngl") + 1] == "24"

    monkeypatch.delenv("LLAMA_GPU_LAYERS")
    run_depth_probe("model.gguf", depths=(0,), runner=fake_runner)
    assert seen[1][seen[1].index("-ngl") + 1] == "99"
    assert os.environ.get("LLAMA_GPU_LAYERS") is None
