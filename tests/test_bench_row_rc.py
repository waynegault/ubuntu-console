"""A bench row's real exit code and clock verdict must reach the caller.

Criterion — 11e v185 and the run that exposed it: a row that measured must not be filed
as failed.  `bench_20261210_010616.tsv` holds two rows that recorded **43.2** and **35.9**
tps and both carried the note `run failed (rc=)`; the rc was empty because the caller
invoked the attempt inside `$(...)`, so the function's out-param died in the subshell.

The `__bench_*` helpers are defined inside `__model_bench`'s body (bash has no
function-local functions, so they register when the bench runs), which means sourcing the
module does not define them.  They are extracted by name and driven directly — if a body
changes shape the extraction stops finding its closing brace and this file errors, which
is the loud failure wanted here.

What each case would catch:
  1. the runner's rc not reaching the parent frame — every row reads as a failure with
     no code, which is exactly the row the operator cannot act on;
  2. a clamped card losing its VOID verdict — a clamped measurement is recorded as a
     real one;
  3. an unknown rc rendering as a blank — a lost code that reads as a set code.
"""

from __future__ import annotations

import os
import subprocess
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
MODULE = REPO_ROOT / "scripts" / "11g-llm-bench.sh"

EXTRACTED = (
    "__bench_clock_level",
    "__bench_clock_stats",
    "__bench_standby_evidence",
    "__bench_verdicts",
    "__bench_clock_note",
    "__bench_row_attempt",
    "__bench_rc_reason",
)


def _function(name: str) -> str:
    text = MODULE.read_text(encoding="utf-8")
    start = text.index(f"function {name}() {{")
    end = text.index("\n}\n", start) + 3
    return text[start:end]


def _run(script: str) -> subprocess.CompletedProcess[str]:
    run_env = os.environ.copy()
    for var in (
        "LLM_BENCH_EVAL",
        "LLM_BENCH_CLOCK_FLOOR_PCT",
        "LLM_BENCH_EVAL_PERF_TIMEOUT",
        "LLM_BENCH_CLOCK_MIN_LOADED_SAMPLES",
    ):
        run_env.pop(var, None)
    # Pin standby evidence: a unit case must not query the host event log.
    run_env["LLM_BENCH_STANDBY_EVIDENCE"] = "absent"
    return subprocess.run(
        ["bash", "-c", script],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="strict",
        timeout=60,
        env=run_env,
        check=False,
    )


def _harness(*, runner_rc: int, clock_samples: str = "") -> str:
    """Drive __bench_row_attempt with a stubbed row runner and a real clock verdict.

    The stubs are the minimum the attempt touches: the clock sampler, the runner itself,
    the clamp lift and the notice printer.  The rc capture, the clock note and the reason
    sentence all run from the extracted definitions under test.
    """
    body = f'''
__tac_info() {{ printf 'INFO|%s|%s\\n' "$1" "$2"; }}
__bench_clock_start() {{ :; }}
__bench_clock_stop() {{ :; }}
__bench_unclamp() {{ return 1; }}
__bench_eval_enabled() {{ return 1; }}
__bench_run_with_timeout() {{ return {runner_rc}; }}
bench_log_dir=$(mktemp -d)
bench_model_timeout=600
b_num=(1) b_name=(stub-model) b_file=(stub.gguf) b_size=(45.1G) b_gpu=(999) b_arch=(stub)
printf '%s' "{clock_samples}" > "$bench_log_dir/.clock-1.log"
__bench_row_attempt 0
printf 'RC=[%s]\\n' "${{__BENCH_ROW_RC-<unset>}}"
printf 'NOTE=[%s]\\n' "${{__BENCH_CLK_NOTE-<unset>}}"
printf 'REASON3=[%s]\\n' "$(__bench_rc_reason 3 0)"
printf 'REASON_EMPTY=[%s]\\n' "$(__bench_rc_reason "" 0)"
rm -rf "$bench_log_dir"
'''
    return "\n".join(_function(name) for name in EXTRACTED) + "\n" + body


def test_runner_rc_reaches_the_caller_and_a_sane_card_has_no_note() -> None:
    """rc=3 is reported as rc 3; no clock samples reads unjudged, not sane."""
    res = _run(_harness(runner_rc=3))
    assert res.returncode == 0, res.stderr
    assert "RC=[3]" in res.stdout, res.stdout
    assert "NOTE=[clock unjudged (n=0 loaded sample(s) < 10)]" in res.stdout, res.stdout
    assert "REASON3=[burn failed]" in res.stdout, res.stdout


def test_zero_rc_survives_and_a_clamped_card_keeps_its_void_verdict() -> None:
    """A 19 %-of-max clock is VOID even though the runner exited 0."""
    res = _run(_harness(runner_rc=0, clock_samples="600, 3003, 90\n" * 20))
    assert res.returncode == 0, res.stderr
    assert "RC=[0]" in res.stdout, res.stdout
    # No thermal columns in this log: no sustained-thermal claim is
    # possible, so the honest label stays VOID (v25), quality separate.
    assert "NOTE=[VOID: card clamped at 19% of max clock (" in res.stdout, res.stdout
    assert "perf VOID, quality verdict stands separately]" in res.stdout, res.stdout


def test_one_loaded_sample_cannot_call_a_clamp() -> None:
    """Dell 2026-12-22: one loaded sample at 22% among ~100 CPU-bound
    samples (util 38-40%) skipped the eval perf profile; the full log
    median was 71% (n=20).  A median of one must judge nothing."""
    samples = "460, 2100, 55\n" + "900, 2100, 39\n" * 99
    res = _run(_harness(runner_rc=0, clock_samples=samples))
    assert res.returncode == 0, res.stderr
    # v23: too few loaded samples is recorded as unjudged (n named), never
    # as the empty note a judged-sane card carries — and never as VOID.
    assert "NOTE=[clock unjudged (n=1 loaded sample(s) < 10)]" in res.stdout, res.stdout
    assert "clamped" not in res.stdout, res.stdout


def test_full_window_median_above_floor_is_sane() -> None:
    """The same row's full log: 20 loaded samples, median 71% — sane."""
    samples = "1491, 2100, 60\n" * 20 + "900, 2100, 39\n" * 80
    res = _run(_harness(runner_rc=0, clock_samples=samples))
    assert res.returncode == 0, res.stderr
    assert "NOTE=[]" in res.stdout, res.stdout


def test_an_empty_rc_names_itself_instead_of_rendering_blank() -> None:
    """`(rc=)` in a row note is unreadable; a lost code must say so."""
    res = _run(_harness(runner_rc=0))
    assert res.returncode == 0, res.stderr
    assert "REASON_EMPTY=[run failed (rc=unknown)]" in res.stdout, res.stdout
    assert "(rc=)]" not in res.stdout, res.stdout


def test_call_site_is_a_plain_statement_not_a_command_substitution() -> None:
    """A FORM guard, not behaviour: the row loop cannot run without a GPU.

    The three cases above prove the function's contract; none of them executes
    `__model_bench`'s row loop, which is where the defect lived.  This tripwire only
    stops that exact shape coming back — it is not evidence the bench works, and it is
    reported as a tripwire rather than as verification.
    """
    code = [
        line.strip() for line in MODULE.read_text(encoding="utf-8").splitlines() if not line.lstrip().startswith("#")
    ]
    calls = [line for line in code if line.startswith("__bench_row_attempt ")]
    assert calls == ['__bench_row_attempt "$i"'], calls
