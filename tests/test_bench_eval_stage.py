"""Hermetic tests for the `model bench` capability-eval stage (11e v175)."""

from __future__ import annotations

import os
import subprocess
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent


def _run(script: str, *, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    run_env = os.environ.copy()
    run_env.pop("LLM_BENCH_EVAL", None)
    if env is not None:
        run_env.update(env)
    return subprocess.run(
        ["bash", "-c", script],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="strict",
        timeout=30,
        env=run_env,
        check=False,
    )


def _source() -> str:
    return f'source "{REPO_ROOT}/scripts/11e-llm-model.sh" >/dev/null 2>&1\n'


def test_bench_no_eval_flag_is_consumed_not_matched_as_selector() -> None:
    """`model bench --no-eval 5 qwen` must reach __model_bench as `5 qwen`."""
    res = _run(
        _source()
        + '__model_bench() { printf "ARGS:%s\\n" "$*"; }\n'
        + 'model bench --no-eval 5 qwen\n'
        + 'printf "EVAL=%s\\n" "${LLM_BENCH_EVAL-<unset>}"\n'
    )
    assert res.returncode == 0, res.stderr
    assert "ARGS:5 qwen" in res.stdout
    assert "EVAL=0" in res.stdout


def test_bench_without_flag_passes_selectors_through() -> None:
    """Plain selectors are untouched and LLM_BENCH_EVAL stays unset."""
    res = _run(
        _source()
        + '__model_bench() { printf "ARGS:%s\\n" "$*"; }\n'
        + 'model bench 5 qwen\n'
        + 'printf "EVAL=%s\\n" "${LLM_BENCH_EVAL-<unset>}"\n'
    )
    assert res.returncode == 0, res.stderr
    assert "ARGS:5 qwen" in res.stdout
    assert "EVAL=<unset>" in res.stdout


def test_bench_no_eval_alone_sends_no_selectors() -> None:
    """`model bench --no-eval` benches every row with the eval stage off."""
    res = _run(
        _source()
        + '__model_bench() { printf "ARGS:[%s]\\n" "$*"; }\n'
        + 'model bench --no-eval\n'
    )
    assert res.returncode == 0, res.stderr
    assert "ARGS:[]" in res.stdout


def test_bench_eval_enabled_honours_env() -> None:
    """__bench_eval_enabled is the single gate for LLM_BENCH_EVAL."""
    for value, expected in (("0", "1"), ("false", "1"), ("1", "0"), ("", "0")):
        res = _run(
            _source() + "__bench_eval_enabled; printf 'RC=%s\\n' \"$?\"\n",
            env={"LLM_BENCH_EVAL": value} if value else {},
        )
        assert res.returncode == 0, res.stderr
        assert f"RC={expected}" in res.stdout, (value, res.stdout)


def test_bench_eval_row_defined_inside_model_bench() -> None:
    """__bench_eval_row lives inside __model_bench (dynamic scope over b_* rows)."""
    res = _run(_source() + 'declare -f __model_bench | grep -c "__bench_eval_row"\n')
    assert res.returncode == 0, res.stderr
    assert res.stdout.strip() == "2"  # the call site plus its definition line
