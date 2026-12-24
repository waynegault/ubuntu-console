"""Hermetic tests for autotune and bench safety fixes."""

from __future__ import annotations

import os
import shutil
import stat
import subprocess
import time
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent


def _run_bash(script: str, *, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
    run_env = os.environ.copy()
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


def test_model_autotune_clean_room_does_not_force_contended_by_default(tmp_path: Path) -> None:
    """Quiet `model autotune` leaves TAC_CONTENDED unset so quiet runs certify."""
    stub_dir = tmp_path / "stub"
    stub_dir.mkdir()
    wrapper = stub_dir / "rows.sh"
    wrapper.write_text(
        '#!/usr/bin/env bash\nprintf "wl=%s cont=%s args=%s\\n" "$LLM_AUTOTUNE_WORKLOAD" "${TAC_CONTENDED-<unset>}" "$*"\n',
        encoding="utf-8",
    )
    wrapper.chmod(0o755)

    env = os.environ.copy()
    env.pop("TAC_CONTENDED", None)
    env["STUB_DIR"] = str(stub_dir)

    script = f"""
source "{REPO_ROOT}/scripts/11e-llm-model.sh" >/dev/null 2>&1
__autotune_script_path() {{ printf "%s/rows.sh\\n" "$STUB_DIR"; }}
__model_autotune_clean_room 3 --workload chat
"""
    res = subprocess.run(
        ["bash", "-c", script],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="strict",
        timeout=15,
        env=env,
        check=False,
    )
    assert res.returncode == 0, res.stderr
    assert res.stdout.strip() == "wl=chat cont=<unset> args=3"


def test_model_autotune_clean_room_passes_contended_when_flag_given(tmp_path: Path) -> None:
    """Explicit `--allow-contended` still exports TAC_CONTENDED=1."""
    stub_dir = tmp_path / "stub"
    stub_dir.mkdir()
    wrapper = stub_dir / "rows.sh"
    wrapper.write_text(
        '#!/usr/bin/env bash\nprintf "wl=%s cont=%s args=%s\\n" "$LLM_AUTOTUNE_WORKLOAD" "${TAC_CONTENDED-<unset>}" "$*"\n',
        encoding="utf-8",
    )
    wrapper.chmod(0o755)

    env = os.environ.copy()
    env.pop("TAC_CONTENDED", None)
    env["STUB_DIR"] = str(stub_dir)

    script = f"""
source "{REPO_ROOT}/scripts/11e-llm-model.sh" >/dev/null 2>&1
__autotune_script_path() {{ printf "%s/rows.sh\\n" "$STUB_DIR"; }}
__model_autotune_clean_room 3 --workload legal --allow-contended
"""
    res = subprocess.run(
        ["bash", "-c", script],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="strict",
        timeout=15,
        env=env,
        check=False,
    )
    assert res.returncode == 0, res.stderr
    assert res.stdout.strip() == "wl=legal cont=1 args=3"


def test_direct_model_bench_respects_global_heavy_job_lock(tmp_path: Path) -> None:
    """Direct `__model_bench` refuses (rc=3) when HEAVY_JOB_LOCK is held by another process."""
    heavy_lock = tmp_path / "heavy-job.lock"
    registry = tmp_path / "models.conf"
    registry.write_text("1|test|test.gguf|1G|Q4|llama|4096|4096|99|512|128|1|128|native|1|1|50|yes\n", encoding="utf-8")

    # Hold heavy-job.lock in a background process until we terminate it.
    holder = subprocess.Popen(
        ["flock", "-x", str(heavy_lock), "sleep", "30"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    try:
        # Wait briefly for flock to acquire the lock.
        time.sleep(0.15)
        env = os.environ.copy()
        env.pop("HEAVY_JOB_HELD", None)
        env.update(
            {
                "HEAVY_JOB_LOCK": str(heavy_lock),
                "LLM_BENCH_HEAVY_LOCK_WAIT_SECONDS": "1",
                "LLM_REGISTRY": str(registry),
                "LLM_BENCH_PID_FILE": str(tmp_path / "bench.pid"),
                "LLM_BENCH_LOCK_FILE": str(tmp_path / "bench.lock"),
            }
        )
        script = f"""
source "{REPO_ROOT}/scripts/11e-llm-model.sh" >/dev/null 2>&1
__tac_info() {{ printf '%s: %s\\n' "$1" "$2"; }}
__tac_cleanup_stale_locks() {{ return 0; }}
_tac_adapter_health_check() {{ return 0; }}
__model_bench 1
"""
        res = subprocess.run(
            ["bash", "-c", script],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="strict",
            timeout=15,
            env=env,
            check=False,
        )
        assert res.returncode == 3, (
            f"expected rc=3 on busy heavy-job lock, got {res.returncode}: {res.stdout} {res.stderr}"
        )
        assert "Heavy-job lock still busy" in res.stdout
    finally:
        holder.terminate()
        holder.wait(timeout=5)


def test_model_bench_unwritable_state_dir_reports_error_not_saved(tmp_path: Path) -> None:
    """Failed TSV writes must return non-zero, print an error, and never print Saved."""
    ro_state = tmp_path / "ro_state"
    ro_state.mkdir()
    models_dir = tmp_path / "models"
    models_dir.mkdir()
    (models_dir / "test.gguf").write_bytes(b"GGUF")
    registry = tmp_path / "models.conf"
    registry.write_text(
        "1|TestModel|test.gguf|1.0G|Q4_K_M|llama|4096|4096|99|512|128|1|128|native|1|1|50.0|yes\n",
        encoding="utf-8",
    )
    ro_state.chmod(stat.S_IRUSR | stat.S_IXUSR)
    try:
        env = os.environ.copy()
        env.update(
            {
                "HEAVY_JOB_HELD": "1",
                "LLM_REGISTRY": str(registry),
                "LLAMA_MODEL_DIR": str(models_dir),
                "LLM_STATE_DIR": str(ro_state),
                "TAC_CACHE_DIR": str(tmp_path / "cache"),
                "LLM_BENCH_PID_FILE": str(tmp_path / "bench.pid"),
                "LLM_BENCH_LOCK_FILE": str(tmp_path / "bench.lock"),
                "LLM_BENCH_WATCHDOG_TIMER": "nonexistent-test-timer.timer",
                "LLAMA_WATCHDOG_CUDA_SUSPEND_FILE": str(tmp_path / "cuda.suspend"),
                "LLM_BENCH_COOLDOWN_SEC": "0",
                "LLM_TPS_CACHE": str(tmp_path / "tps.cache"),
                "LLM_WINDOW_MISMATCH_CACHE": str(tmp_path / "win.cache"),
                "LLM_LOG_FILE": str(tmp_path / "llama.log"),
                "UIWidth": "80",
                # Stubbed probes + sandboxed state: this run cannot contend, and inside a
                # CI job the box check can only see the job itself as "CI in flight".
                "TAC_BENCH_HERMETIC": "1",
            }
        )
        script = f"""
source "{REPO_ROOT}/scripts/11e-llm-model.sh" >/dev/null 2>&1
__tac_info() {{ printf '%s: %s\\n' "$1" "$2"; }}
__tac_header() {{ :; }}
__tac_footer() {{ :; }}
__tac_cleanup_stale_locks() {{ return 0; }}
_tac_adapter_health_check() {{ return 0; }}
_tac_suspend_acquire() {{ return 0; }}
_tac_suspend_release() {{ return 0; }}
_tac_cleanroom_enter() {{ return 0; }}
_tac_cleanroom_restore() {{ return 0; }}
__llm_backend_normalize() {{ printf '%s\\n' "${{1:-native}}"; }}
__llm_autotune_done_for_model() {{ return 0; }}
__llm_quant_rating() {{ printf 'good\\n'; }}
__llm_health_timeout() {{ printf '30\\n'; }}
__llm_burn_request_timeout() {{ printf '30\\n'; }}
__llm_bench_perf_prep() {{ :; }}
__bench_build_identity() {{ printf 'drv\\tcuda\\tbuild\\tarch\\n'; }}
__model_stop() {{ return 0; }}
__bench_run_with_timeout() {{ printf '42.0' > "$LLM_TPS_CACHE"; return 0; }}
__model_bench 1
"""
        res = subprocess.run(
            ["bash", "-c", script],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="strict",
            # The snippet sources 11e and runs __model_bench under stubs. 20s held on the
            # ASUS and timed out on the XPS (measured 2026-12-02, nightly on XPS15-9520),
            # which is a slower shell for this path; 90s is headroom, not a changed bar --
            # the assertion is the exit status and the message, not the clock.
            timeout=90,
            env=env,
            check=False,
        )
        assert res.returncode == 1, f"expected rc=1 on unwritable state dir, got {res.returncode}: {res.stdout}"
        assert "Failed to save benchmark TSV" in res.stdout
        assert "Saved:" not in res.stdout
        assert list(ro_state.iterdir()) == []
    finally:
        ro_state.chmod(stat.S_IRWXU)


def test_worktree_wrappers_use_their_own_checkout(tmp_path: Path) -> None:
    """`bin/autotune-rows.sh` and `bin/bench-rows.sh` resolve REPO and bin/tac-exec from their own tree."""
    wt = tmp_path / "worktree"
    (wt / "bin").mkdir(parents=True)
    (wt / "scripts").mkdir(parents=True)
    state_dir = tmp_path / "state"
    state_dir.mkdir()

    shutil.copy2(REPO_ROOT / "bin" / "autotune-rows.sh", wt / "bin" / "autotune-rows.sh")
    shutil.copy2(REPO_ROOT / "bin" / "bench-rows.sh", wt / "bin" / "bench-rows.sh")
    for lib_name in (
        "_tac-bin-lib.sh",
        "_tac-lib-gpu.sh",
        "_tac-lib-ci.sh",
        "_tac-lib-cleanroom.sh",
        # The wrapper sources this BEFORE anything else to snapshot itself
        # (`__tac_freeze_reexec`).  Without it the sandbox aborted with
        # "No such file or directory" and the case read as a wrapper fault.
        "_tac-freeze.sh",
    ):
        shutil.copy2(REPO_ROOT / "bin" / lib_name, wt / "bin" / lib_name)

    # Minimal stub 01-constants.sh inside the worktree to prove it is sourced from wt, not canonical REPO.
    (wt / "scripts" / "01-constants.sh").write_text(
        f'export LLM_STATE_DIR="{state_dir}"\n'
        'export LLAMA_CUDA_LANE_UNIT="test-lane.service"\n'
        'export TAC_HOST_PRIMARY_LANE="test-lane.service"\n'
        # A stubbed run contends with nothing; on the CI runner the gate's box check can
        # only answer "in flight" (the job itself is the CI), so the suite declares the
        # hermetic seam rather than reading the machine it runs on.
        'export TAC_BENCH_HERMETIC="1"\n'
        'export _WT_CONSTANTS_LOADED="yes"\n',
        encoding="utf-8",
    )

    # Stub bin/tac-exec inside the worktree to record that bench-rows.sh invokes THIS checkout's tac-exec.
    tac_exec_marker = tmp_path / "tac-exec.called"
    wt_tac_exec = wt / "bin" / "tac-exec"
    wt_tac_exec.write_text(
        f'#!/usr/bin/env bash\nprintf "repo=%s args=%s\\n" "$PWD" "$*" > "{tac_exec_marker}"\nexit 0\n',
        encoding="utf-8",
    )
    wt_tac_exec.chmod(0o755)

    # Stub scripts/run-autotune-batch.sh inside the worktree.
    batch_marker = tmp_path / "batch.called"
    wt_batch = wt / "scripts" / "run-autotune-batch.sh"
    wt_batch.write_text(
        f'#!/usr/bin/env bash\nprintf "repo=%s args=%s\\n" "$PWD" "$*" > "{batch_marker}"\nexit 0\n',
        encoding="utf-8",
    )
    wt_batch.chmod(0o755)

    # Override hardware-touching helpers in the worktree's _tac-bin-lib.sh.
    with (wt / "bin" / "_tac-bin-lib.sh").open("a", encoding="utf-8") as fh:
        fh.write(
            "\n_tac_suspend_acquire() { return 0; }\n"
            "_tac_suspend_release() { return 0; }\n"
            "_tac_cleanroom_enter() { return 0; }\n"
            "_tac_cleanroom_restore() { return 0; }\n"
            "_tac_gpu_wait_baseline() { printf 'verdict=pass\\n'; return 0; }\n"
            "_tac_gpu_used_mib() { printf '0\\n'; }\n"
            "_tac_cuda_lane_unit() { printf 'test-lane.service\\n'; }\n"
            "_tac_is_retired() { return 1; }\n"
            "_tac_retired_reason() { return 1; }\n"
        )

    gate = tmp_path / "gate-ok"
    gate.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
    gate.chmod(0o755)

    env = os.environ.copy()
    env.pop("REPO", None)
    env.update(
        {
            "HEAVY_JOB_HELD": "1",
            "AUTOTUNE_QUIET_GATE": str(gate),
            "CUDA_CYCLE_FILE": str(tmp_path / "ledger"),
            "LLAMA_WATCHDOG_CUDA_SUSPEND_FILE": str(tmp_path / "suspend"),
            # THE FOREIGN-OWNER SEAM (2026-12-03).  bin/autotune-rows.sh now refuses BEFORE
            # its clean-room when another agent's run holds the investigator GPU lock, and
            # an unset path resolves to the PRODUCTION one — so this case measured the box,
            # not the wrapper, and exited 5 on a live ingest.  A nonexistent sandbox path is
            # the same hermeticity 12/58/68/82/88/92 already use: absence is "free".
            "INVESTIGATOR_GPU_LOCK": str(tmp_path / "nonexistent-gpu.lock"),
            "BENCH_RESUME_PLAN": str(tmp_path / "bench-resume.rows"),
            # The hermetic seam is an ENVIRONMENT declaration, not a repo constant: the
            # wrapper sources _tac-freeze.sh and calls __tac_freeze_reexec BEFORE it loads
            # 01-constants.sh, so a value written only into the stub constants was invisible
            # to the freeze, which re-exec'd into /tmp and changed PWD (measured 2026-12-11).
            "TAC_BENCH_HERMETIC": "1",
        }
    )

    res_at = subprocess.run(
        ["bash", str(wt / "bin" / "autotune-rows.sh"), "test.gguf"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="strict",
        timeout=20,
        env=env,
        check=False,
    )
    assert res_at.returncode == 0, f"autotune-rows failed: {res_at.stdout} {res_at.stderr}"
    assert batch_marker.read_text(encoding="utf-8").strip() == f"repo={wt.resolve()} args=test.gguf"

    res_bench = subprocess.run(
        ["bash", str(wt / "bin" / "bench-rows.sh"), "test.gguf"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="strict",
        timeout=20,
        env=env,
        check=False,
    )
    assert res_bench.returncode == 0, f"bench-rows failed: {res_bench.stdout} {res_bench.stderr}"
    assert tac_exec_marker.read_text(encoding="utf-8").strip() == f"repo={wt.resolve()} args=model bench test.gguf"


def test_run_autotune_batch_display_row_for_bare_number_and_unknown_file(tmp_path: Path) -> None:
    """`run-autotune-batch.sh` displays bare row numbers as themselves and unknown files as '?'."""
    wt = tmp_path / "batch_wt"
    (wt / "scripts").mkdir(parents=True)
    (wt / "bin").mkdir(parents=True)

    shutil.copy2(REPO_ROOT / "scripts" / "run-autotune-batch.sh", wt / "scripts" / "run-autotune-batch.sh")
    (wt / "bin" / "_tac-bin-lib.sh").write_text(
        "_tac_suspend_held() { return 1; }\n"
        "_tac_cleanroom_stops_allowed() { return 1; }\n"
        "_tac_dxg_health_check() { return 0; }\n"
        "_tac_is_retired() { return 1; }\n",
        encoding="utf-8",
    )
    (wt / "env.sh").write_text(
        "export TAC_LOAD_DEGRADED=0\n"
        "export LLAMA_CUDA_LANE_UNIT=test-lane.service\n"
        "export TAC_HOST_PRIMARY_LANE=test-lane.service\n"
        'export LLM_REGISTRY="' + str(tmp_path / "models.conf") + '"\n'
        "warn() { printf '%s\\n' \"$*\" >&2; }\n"
        "sleep() { :; }\n"
        "__llm_train_lane_holder() { return 0; }\n"
        "__llm_gpu_foreign_owner() { return 1; }\n"
        "__llm_kill_cuda_llama_servers() { return 0; }\n"
        "__llm_registry_row_for_file() { return 0; }\n",
        encoding="utf-8",
    )
    (wt / "scripts" / "autotune-model.sh").write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
    (wt / "scripts" / "autotune-model.sh").chmod(0o755)
    (tmp_path / "models.conf").write_text("#|name|file\n", encoding="utf-8")
    (tmp_path / "cycles").write_text("33\n", encoding="utf-8")

    # Stub timeout/ss/nvidia-smi on PATH so drain_vram completes immediately without touching host GPU.
    stub_bin = tmp_path / "stub_bin"
    stub_bin.mkdir()
    (stub_bin / "timeout").write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
    (stub_bin / "ss").write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
    for exe in (stub_bin / "timeout", stub_bin / "ss"):
        exe.chmod(0o755)

    env = os.environ.copy()
    env.update(
        {
            "HEAVY_JOB_HELD": "1",
            "TAC_TEST_TMPDIR": str(tmp_path),
            "CUDA_CYCLE_FILE": str(tmp_path / "cycles"),
            "CUDA_CYCLE_BUDGET": "60",
            "PATH": f"{stub_bin}:{env.get('PATH', '')}",
        }
    )

    res = subprocess.run(
        ["bash", str(wt / "scripts" / "run-autotune-batch.sh"), "9", "missing.gguf"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="strict",
        timeout=20,
        env=env,
        check=False,
    )
    assert res.returncode == 0, f"run-autotune-batch failed: {res.stdout}\n{res.stderr}"
    assert "[1/2] model 9 (row 9, cyc 33/60)" in res.stdout
    assert "[2/2] model missing.gguf (row ?, cyc 33/60)" in res.stdout
    assert "(row , " not in res.stdout


def test_model_bench_aggregates_row_failures_into_exit_code(tmp_path: Path) -> None:
    """A sweep with a failed row must not exit 0 over a saved TSV.

    Row 1's runner fails (rc=2, never healthy), row 2 measures 42 tps.
    The aggregated verdict is the first failure (2), the TSV still saves
    both rows, and the summary names the failed-row count.  The control
    run (both rows measure) exits 0, so the aggregate is not a constant.
    """
    models_dir = tmp_path / "models"
    models_dir.mkdir()
    (models_dir / "fail.gguf").write_bytes(b"GGUF")
    (models_dir / "ok.gguf").write_bytes(b"GGUF")
    registry = tmp_path / "models.conf"
    registry.write_text(
        "1|FailModel|fail.gguf|1.0G|Q4_K_M|llama|4096|4096|99|512|128|1|128|native|1|1|50.0|yes\n"
        "2|OkModel|ok.gguf|1.0G|Q4_K_M|llama|4096|4096|99|512|128|1|128|native|1|1|50.0|yes\n",
        encoding="utf-8",
    )
    state_dir = tmp_path / "state"
    state_dir.mkdir()
    env = os.environ.copy()
    env.update(
        {
            "HEAVY_JOB_HELD": "1",
            "LLM_REGISTRY": str(registry),
            "LLAMA_MODEL_DIR": str(models_dir),
            "LLM_STATE_DIR": str(state_dir),
            "TAC_CACHE_DIR": str(tmp_path / "cache"),
            "LLM_BENCH_PID_FILE": str(tmp_path / "bench.pid"),
            "LLM_BENCH_LOCK_FILE": str(tmp_path / "bench.lock"),
            # The BOX-WIDE locks belong in the sandbox too: unpinned they resolve to
            # /tmp/heavy-job.lock(.serve), so this case read the real box's holder record
            # (the sibling unwritable-state-dir case stubs the cleanup away for the same
            # reason).  Measured 2026-12-24: this case alone passes in 0.44 s and inside
            # its own file in 2.5 s, but it stalled >90 s in the CI suite.
            "HEAVY_JOB_LOCK": str(tmp_path / "heavy.lock"),
            "HEAVY_JOB_SERVE_LOCK": str(tmp_path / "heavy.lock.serve"),
            # A closed port and a 1 s eval bound: nothing this case runs may reach the
            # live lane, whose health answers on 18091 while a runner job is in flight.
            "LLM_PORT": "1",
            "LLM_BENCH_EVAL_REQUEST_TIMEOUT": "1",
            "LLM_BENCH_WATCHDOG_TIMER": "nonexistent-test-timer.timer",
            "LLAMA_WATCHDOG_CUDA_SUSPEND_FILE": str(tmp_path / "cuda.suspend"),
            "LLM_BENCH_COOLDOWN_SEC": "0",
            "LLM_BENCH_EVAL": "0",
            "LLM_TPS_CACHE": str(tmp_path / "tps.cache"),
            "LLM_WINDOW_MISMATCH_CACHE": str(tmp_path / "win.cache"),
            "LLM_LOG_FILE": str(tmp_path / "llama.log"),
            "ACTIVE_LLM_FILE": str(tmp_path / "active_llm"),
            "UIWidth": "80",
            "TAC_BENCH_HERMETIC": "1",
            "SUDO_LOG": str(tmp_path / "sudo.log"),
        }
    )
    script = f"""
source "{REPO_ROOT}/scripts/11e-llm-model.sh" >/dev/null 2>&1
__tac_info() {{ printf '%s: %s\\n' "$1" "$2"; }}
__tac_header() {{ :; }}
__tac_footer() {{ :; }}
__tac_cleanup_stale_locks() {{ return 0; }}
_tac_adapter_health_check() {{ return 0; }}
_tac_suspend_acquire() {{ return 0; }}
_tac_suspend_release() {{ return 0; }}
_tac_cleanroom_enter() {{ return 0; }}
_tac_cleanroom_restore() {{ return 0; }}
__llm_backend_normalize() {{ printf '%s\\n' "${{1:-native}}"; }}
__llm_autotune_done_for_model() {{ return 0; }}
# Stubbed for the same reason the sibling case stubs it: the real sweep reaps stale
# holders under /tmp, and this case must not consult the box's lock state at all.
__tac_cleanup_stale_locks() {{ return 0; }}
__llm_quant_rating() {{ printf 'good\\n'; }}
__llm_health_timeout() {{ printf '30\\n'; }}
__llm_burn_request_timeout() {{ printf '30\\n'; }}
__llm_bench_perf_prep() {{ :; }}
__bench_build_identity() {{ printf 'drv\\tcuda\\tbuild\\tarch\\n'; }}
__model_stop() {{ return 0; }}
__bench_run_with_timeout() {{
    if [[ "$3" == "fail.gguf" && "${{FAIL_FIRST:-1}}" == "1" ]]; then return 2; fi
    printf '42.0' > "$LLM_TPS_CACHE"; return 0
}}
# The privileged VRAM clear must not run in a hermetic bench (11g v20).  The shim records every
# sudo call and is proved to work by the one call before the log is cleared, so the assertion
# below is about a real invocation that did not happen, not an absent string.
sudo() {{ printf '%s\\n' "$*" >> "$SUDO_LOG"; return 0; }}
sudo -n true
: > "$SUDO_LOG"
__model_bench 1 2
"""
    res = subprocess.run(
        ["bash", "-c", script],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="strict",
        timeout=90,
        env=env,
        check=False,
    )
    assert res.returncode == 2, (
        f"failed row vanished from the exit code: rc={res.returncode}: {res.stdout} {res.stderr}"
    )
    assert "1 row(s) failed — aggregated exit rc=2" in res.stdout, res.stdout
    # The hermetic seam covers the HOST, not just the CI gate: a run that stubs the server and the
    # smi must not reach for the privileged VRAM clear either (11g v20).  Caught here because the
    # guard was missing: two real 22.1 s clears blew this case's 90 s cap before row 2.
    sudo_log = tmp_path / "sudo.log"
    assert sudo_log.read_text(encoding="utf-8") == "", (
        "a hermetic bench ran a privileged helper: " + sudo_log.read_text(encoding="utf-8")
    )
    tsvs = list(state_dir.glob("bench_*.tsv"))
    assert len(tsvs) == 1, f"bench TSV not saved: {list(state_dir.iterdir())}"
    tsv = tsvs[0].read_text(encoding="utf-8")
    assert "FAIL" in tsv and "42.0" in tsv, tsv

    env["FAIL_FIRST"] = "0"
    res_ok = subprocess.run(
        ["bash", "-c", script],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="strict",
        timeout=90,
        env=env,
        check=False,
    )
    assert res_ok.returncode == 0, f"clean sweep must exit 0: {res_ok.stdout} {res_ok.stderr}"
    assert "row(s) failed" not in res_ok.stdout, res_ok.stdout
