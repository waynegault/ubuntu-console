"""Hermetic tests for depth confirmation of sweep finalists.

No GPU or llama-bench binary: measurement is injected, discovery is
exercised with fake env/which/exists. The hardware path is Wayne's
on-box validation.
"""

from __future__ import annotations

import pytest

from tools.autotune.depth_confirm import (
    Finalist,
    confirm_finalists_at_depth,
    find_llama_bench,
    parse_finalist,
)
from tools.autotune.depth_probe import DepthProbeError, DepthProbeRecord


def _rec(depth: int, mean: float, stddev: float) -> DepthProbeRecord:
    return DepthProbeRecord(
        test="tg",
        depth=depth,
        n_prompt=0,
        n_gen=128,
        mean_tps=mean,
        stddev_tps=stddev,
        reps=3,
        engine_build="b13152",
        engine_commit="1e8a47fce",
        backends="CUDA",
    )


def _measure(table):
    def measure(finalist: Finalist):
        rows = table[finalist.name]
        if isinstance(rows, Exception):
            raise rows
        return rows

    return measure


def test_progress_names_each_finalist_before_probing() -> None:
    """A healthy wait must not look hung (Dell 2026-12-22 kill)."""
    seen: list[str] = []
    table = {
        "a": [_rec(0, 100.0, 1.0), _rec(8192, 90.0, 1.0)],
        "b": [_rec(0, 80.0, 1.0), _rec(8192, 70.0, 1.0)],
    }
    confirm_finalists_at_depth(
        "m.gguf",
        [Finalist("a"), Finalist("b")],
        measure=_measure(table),
        progress=seen.append,
    )
    assert len(seen) == 2
    assert "finalist 1/2" in seen[0] and "'a'" in seen[0]
    assert "finalist 2/2" in seen[1] and "llama-bench" in seen[1]


def test_parse_finalist() -> None:
    assert parse_finalist("base") == Finalist("base", "")
    assert parse_finalist("q8kv=-ctk q8_0 -ctv q8_0") == Finalist("q8kv", "-ctk q8_0 -ctv q8_0")
    with pytest.raises(ValueError):
        parse_finalist("=-ctk q8_0")


def test_find_llama_bench_discovery_order() -> None:
    def exists(p: str) -> bool:
        return p.endswith("build-cuda/bin/llama-bench")

    # conventional build dir when PATH misses (Wayne's ASUS shape)
    found = find_llama_bench(env={}, which=lambda _: None, exists=exists)
    assert found.endswith("llama.cpp/build-cuda/bin/llama-bench")
    # env wins over discovery; explicit wins over env
    assert (
        find_llama_bench(
            env={"AUTOTUNE_LLAMA_BENCH": "/x/build-cuda/bin/llama-bench"}, which=lambda _: None, exists=exists
        )
        == "/x/build-cuda/bin/llama-bench"
    )
    # bad explicit path is an error, not a fallthrough
    with pytest.raises(DepthProbeError, match="not an executable"):
        find_llama_bench("/nope/llama-bench", env={}, which=lambda _: "/usr/bin/llama-bench", exists=lambda _: False)
    # nothing anywhere: clear remedy in the message
    with pytest.raises(DepthProbeError, match="AUTOTUNE_LLAMA_BENCH"):
        find_llama_bench(env={}, which=lambda _: None, exists=lambda _: False)


def test_certified_when_same_winner_clears_noise_at_both_depths() -> None:
    table = {
        "q8kv": [_rec(0, 276.0, 2.24), _rec(8192, 197.29, 15.44)],
        "f16kv": [_rec(0, 240.0, 2.0), _rec(8192, 150.0, 3.0)],
    }
    out = confirm_finalists_at_depth(
        "model.gguf",
        [Finalist("q8kv", "-ctk q8_0"), Finalist("f16kv")],
        measure=_measure(table),
    )
    assert out["status"] == "certified"
    assert out["winner"] == "q8kv"
    assert out["provisional_reasons"] == []
    deep = out["per_depth"]["8192"]
    assert deep["winner"] == "q8kv"
    assert deep["margin_exceeds_noise"] is True
    cand = {c["name"]: c for c in deep["candidates"]}
    assert cand["q8kv"]["mean_tps"] == 197.29
    assert cand["q8kv"]["stddev_tps"] == 15.44
    assert cand["q8kv"]["engine_build"] == "b13152"


def test_depth_winners_disagreeing_is_provisional() -> None:
    table = {
        "fast-empty": [_rec(0, 300.0, 1.0), _rec(8192, 120.0, 1.0)],
        "steady": [_rec(0, 250.0, 1.0), _rec(8192, 190.0, 1.0)],
    }
    out = confirm_finalists_at_depth("m", [Finalist("fast-empty"), Finalist("steady")], measure=_measure(table))
    assert out["status"] == "provisional"
    assert out["winner"] is None
    assert any("disagree" in r for r in out["provisional_reasons"])


def test_probe_failure_never_silently_certifies() -> None:
    table = {
        "ok": [_rec(0, 276.0, 2.24), _rec(8192, 197.29, 15.44)],
        "broken": DepthProbeError("could not start llama-bench"),
    }
    out = confirm_finalists_at_depth("m", [Finalist("ok"), Finalist("broken")], measure=_measure(table))
    assert out["status"] == "provisional"
    assert "broken" in out["errors"]
    assert any("probe failed" in r for r in out["provisional_reasons"])


def test_margin_inside_stddev_noise_is_provisional() -> None:
    # 1% margin, ~8% CV at depth (the ASUS depth-8192 noise shape)
    table = {
        "a": [_rec(0, 276.0, 2.0), _rec(8192, 197.0, 15.44)],
        "b": [_rec(0, 240.0, 2.0), _rec(8192, 195.0, 15.0)],
    }
    out = confirm_finalists_at_depth("m", [Finalist("a"), Finalist("b")], measure=_measure(table))
    assert out["status"] == "provisional"
    assert out["per_depth"]["8192"]["margin_exceeds_noise"] is False
    assert any("does not exceed" in r for r in out["provisional_reasons"])


def _rec_reps(depth: int, mean: float, stddev: float, reps: int) -> DepthProbeRecord:
    return DepthProbeRecord(
        test="tg",
        depth=depth,
        n_prompt=0,
        n_gen=128,
        mean_tps=mean,
        stddev_tps=stddev,
        reps=reps,
        engine_build="b13152",
        engine_commit="1e8a47fce",
        backends="CUDA",
    )


def test_more_reps_shrink_the_noise_screen() -> None:
    # Same means/stddevs, different reps: the compared quantities are
    # means, so noise is the SE of the difference. At reps=3 a 3.7%
    # margin inside ~5-8% CVs is provisional (Basalt row 13 shape);
    # at reps=30 the same margin clears 2xSE and certifies. The old
    # raw-CV screen could never certify at any rep count.
    def table(reps: int):
        return {
            "k8v4": [_rec_reps(0, 143.7, 6.51, reps), _rec_reps(8192, 122.7, 6.02, reps)],
            "nvfp4": [_rec_reps(0, 128.37, 5.54, reps), _rec_reps(8192, 118.3, 9.44, reps)],
        }

    few = confirm_finalists_at_depth("m", [Finalist("k8v4"), Finalist("nvfp4")], measure=_measure(table(3)))
    assert few["status"] == "provisional"
    assert few["per_depth"]["8192"]["margin_noise_pct"] > few["per_depth"]["8192"]["margin_pct"]
    many = confirm_finalists_at_depth("m", [Finalist("k8v4"), Finalist("nvfp4")], measure=_measure(table(30)))
    assert many["status"] == "certified"
    assert many["winner"] == "k8v4"
