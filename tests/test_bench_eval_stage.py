"""Hermetic tests for the `model bench` capability-eval stage (11e v175, opt-in since v179)."""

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
        + "model bench --no-eval 5 qwen\n"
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
        + "model bench 5 qwen\n"
        + 'printf "EVAL=%s\\n" "${LLM_BENCH_EVAL-<unset>}"\n'
    )
    assert res.returncode == 0, res.stderr
    assert "ARGS:5 qwen" in res.stdout
    assert "EVAL=<unset>" in res.stdout


def test_bench_no_eval_alone_sends_no_selectors() -> None:
    """`model bench --no-eval` benches every row with the eval stage off."""
    res = _run(_source() + '__model_bench() { printf "ARGS:[%s]\\n" "$*"; }\n' + "model bench --no-eval\n")
    assert res.returncode == 0, res.stderr
    assert "ARGS:[]" in res.stdout


def test_bench_eval_flag_is_consumed_not_matched_as_selector() -> None:
    """`model bench --eval 5` must reach __model_bench as `5`, stage on.

    Criterion: owner decision 2026-12-09 — the stage is opt-in, and `--eval`
    is the per-run opt-in.
    """
    res = _run(
        _source()
        + '__model_bench() { printf "ARGS:%s\\n" "$*"; }\n'
        + "model bench --eval 5\n"
        + 'printf "EVAL=%s\\n" "${LLM_BENCH_EVAL-<unset>}"\n'
    )
    assert res.returncode == 0, res.stderr
    assert "ARGS:5" in res.stdout
    assert "EVAL=1" in res.stdout


def test_bench_eval_enabled_is_opt_in() -> None:
    """__bench_eval_enabled: OFF unless LLM_BENCH_EVAL asks for it.

    Criterion: owner decision 2026-12-09 — a routine bench must be deterministic
    and must not depend on whatever answers 127.0.0.1:$LLM_PORT, so unset is off
    and only an explicit on-value enables the stage.
    """
    cases = (("", "1"), ("0", "1"), ("false", "1"), ("off", "1"), ("1", "0"), ("true", "0"), ("yes", "0"), ("on", "0"))
    for value, expected in cases:
        res = _run(
            _source() + "__bench_eval_enabled; printf 'RC=%s\\n' \"$?\"\n",
            env={"LLM_BENCH_EVAL": value} if value else {},
        )
        assert res.returncode == 0, res.stderr
        assert f"RC={expected}" in res.stdout, (value, res.stdout)


def test_bench_eval_row_defined_inside_model_bench() -> None:
    """__bench_eval_row is DEFINED inside __model_bench (dynamic scope over b_* rows).

    Asserted on the definition line, not on a count of mentions: v178 added a
    `declare -fx __bench_eval_row …` line inside the same body, so a bare count
    read 3 where the property still held.
    """
    res = _run(_source() + 'declare -f __model_bench | grep -c "function __bench_eval_row ()"\n')
    assert res.returncode == 0, res.stderr
    assert res.stdout.strip() == "1"


def test_bench_eval_skips_perf_on_clamped_card() -> None:
    """v184: a clamped card skips only the perf phase inside the row runner.

    The row's VOID verdict does not exist until the runner exits, so the
    runner reads the still-running clock sampler itself and sets
    LLM_BENCH_SKIP_PERF for the eval frame — outcomes and contract are
    clock-independent and must still run.
    """
    res = _run(
        _source()
        + "declare -f __model_bench | grep -q 'LLM_BENCH_SKIP_PERF=1'; echo SKIP=$?\n"
        + "declare -f __model_bench | grep -q 'declare -fx.*__bench_clock_level'; echo EXPORTED=$?\n"
    )
    assert res.returncode == 0, res.stderr
    assert res.stdout.split() == ["SKIP=0", "EXPORTED=0"]
