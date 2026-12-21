"""The consecutive-stall chain belongs to a ROW, not to the boot.

Measured 2026-11-23 in ubuntu-console: the 120B's three readiness timeouts filled
`/dev/shm/autotune-degrade-stalls-<boot>`, and the very next row — Calme-4x7B, 13.6G,
never tried — exited 3 at 8/60 with no load attempted and the ledger unmoved.  The
counter is boot-scoped, so the chain outlived the row that earned it and refused work
that had not been shown to fail.

What the case would catch: a row start that inherits a full chain and refuses before its
first launch.  It drives the real script under AUTOTUNE_SELFTEST (canned curves, no
server, no lane stand-down) against a throwaway HOME, so it needs no model store and
writes nothing outside tmp_path.
"""

from __future__ import annotations

import os
import subprocess
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
SCRIPT = REPO_ROOT / "scripts" / "autotune-model.sh"
CONSTANTS = REPO_ROOT / "scripts" / "01-constants.sh"


def _registry_header() -> str:
    """The one header definition, so the fixture row has the live column count."""
    res = subprocess.run(
        [
            "bash",
            "-c",
            f"source '{CONSTANTS}' >/dev/null 2>&1; printf '%s' \"$LLM_REGISTRY_HEADER\"",
        ],
        capture_output=True,
        text=True,
        check=True,
    )
    return res.stdout


def _stub_side_commands(tmp_path: Path) -> Path:
    """Stub the commands that touch the box: `pkill` and `nvidia-smi`.

    A test must not tear down a live worker, and the kill is a real side effect rather
    than the behaviour under test, so `pkill` is a no-op for the run.

    `nvidia-smi` is the script's VRAM probe, and the box's own card is NOT the subject:
    measured 2026-12-04, the probe read total='' free='' at rc=0 on this box, so
    autotune-model.sh failed closed at "cannot read VRAM" before the stall chain the
    case is about was ever reached.  The card state is a box fact with its own coverage
    (tests/test_dxg_health.py), so the probe is stubbed with a steady 32 GiB card.
    """
    stub = tmp_path / "bin"
    stub.mkdir()
    pkill = stub / "pkill"
    pkill.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
    pkill.chmod(0o755)
    smi = stub / "nvidia-smi"
    smi.write_text(
        "#!/bin/sh\n"
        'case "$*" in\n'
        "  *memory.total*) echo 32768 ;;\n"
        "  *memory.free*) echo 32000 ;;\n"
        "  *memory.used*) echo 768 ;;\n"
        "  *pstate*) echo P0 ;;\n"
        "esac\n"
        "exit 0\n",
        encoding="utf-8",
    )
    smi.chmod(0o755)
    return stub


def test_a_full_stall_chain_does_not_refuse_the_next_row(tmp_path: Path) -> None:
    (tmp_path / "models" / "active").mkdir(parents=True)
    # The store is derived from $HOME by the host profile, which clears an inherited
    # LLAMA_MODEL_DIR, so a throwaway HOME is what makes this hermetic.
    (tmp_path / "models" / "active" / "dummy.gguf").write_bytes(b"GGUF" + b"\x00" * 2048)

    registry = tmp_path / "models.conf"
    registry.write_text(
        _registry_header()
        + "\n"
        + "1|Dummy|dummy.gguf|0.0G|Q4_K_M/q8_0/q8_0|qwen2|999|32768|6|1024|256|1|256"
        + "|native|auto|on|0|no|no|no\n",
        encoding="utf-8",
    )
    stalls = tmp_path / "stalls"
    stalls.write_text("3\n", encoding="utf-8")
    cycles = tmp_path / "cycles"
    cycles.write_text("0\n", encoding="utf-8")
    stub = _stub_side_commands(tmp_path)

    env = {
        **os.environ,
        "HOME": str(tmp_path),
        # The probe is resolved through PATH; TAC_SMI_BIN pins the samplers that name it
        # directly, so an inherited box value cannot reintroduce the real card.
        "TAC_SMI_BIN": str(stub / "nvidia-smi"),
        # THE STORE IS A BOX FACT. The ASUS profile derives it from $HOME; the XPS derives
        # it from LLAMA_DRIVE_ROOT (/mnt/m by default), so a throwaway HOME alone left the
        # fixture invisible there and the run died on "/mnt/m/active/dummy.gguf" (measured
        # 2026-12-02, nightly on XPS15-9520). Both knobs point at the same tmp tree.
        "LLAMA_DRIVE_ROOT": str(tmp_path / "models"),
        "PATH": f"{stub}:{os.environ['PATH']}",
        "AUTOTUNE_SELFTEST": "1",
        "LLAMA_MAX_PROBE_CTX": "32768",
        "CUDA_STALL_FILE": str(stalls),
        "CUDA_CYCLE_FILE": str(cycles),
        "LLAMA_WATCHDOG_CUDA_SUSPEND_FILE": str(tmp_path / "suspend"),
        "TAC_TEST_TMPDIR": str(tmp_path),
        "TAC_DMESG_BIN": "/bin/true",
        "LLM_REGISTRY": str(registry),
        "LLM_STATE_DIR": str(tmp_path / ".llm"),
        # The script re-execs itself under bin/heavy-job, which takes a BOX-WIDE flock at
        # /tmp/heavy-job.lock and QUEUES INDEFINITELY when it is held.  Unpinned, this test
        # was not hermetic: it waited on whatever real heavy job was running, and on a busy
        # box that meant the pytest timeout killed it (measured 2026-12-02: run 46887007818,
        # the `Run Python tests` step hung here while an investigator job held the lock).
        # It is a fixture, not batch work, so it must not contend for the box's lock at all.
        "HEAVY_JOB_LOCK": str(tmp_path / "heavy-job.lock"),
        # HERMETIC (2026-12-11): this file drives the real script with AUTOTUNE_SELFTEST
        # canned curves and a sandboxed lock.  Without the declaration the CI gate read the
        # RUNNER and refused (rc=1, "CI is IN FLIGHT") inside the runner's own job —
        # measured run 48883789747, two cases red only in CI.
        "TAC_BENCH_HERMETIC": "1",
    }
    res = subprocess.run(
        ["bash", str(SCRIPT), "1"],
        env=env,
        capture_output=True,
        text=True,
        check=False,
        timeout=300,
    )
    output = res.stdout + res.stderr

    # Pre-fix this refused with exit 3 on the chain the previous row left behind.
    assert "consecutive launches stalled" not in output, output[-2000:]
    assert res.returncode == 0, output[-2000:]
    # A reset, not a bypass: the new row starts from an empty chain.
    assert stalls.read_text(encoding="utf-8").strip() in ("", "0")


def test_a_spec_sweep_winner_must_survive_the_same_window_recheck(tmp_path: Path) -> None:
    """v174: the sweep winner is re-measured adjacent before spec_type is stamped.

    _SELFTEST_SPEC_GAIN makes every spec-on bench_ctx call return gain x baseline with
    draft-acceptance metrics, so the ngram sweep records a winner; the recheck then
    compares arm vs no-spec in the same window.  What the case would catch: the old
    code stamping BEST_TPS from the sweep single sample with no margin check — the new
    code must print the confirmed-in-window line and the coverage record.
    """
    (tmp_path / "models" / "active").mkdir(parents=True)
    (tmp_path / "models" / "active" / "dummy.gguf").write_bytes(b"GGUF" + b"\x00" * 2048)

    registry = tmp_path / "models.conf"
    registry.write_text(
        _registry_header()
        + "\n"
        + "1|Dummy|dummy.gguf|0.0G|Q4_K_M/q8_0/q8_0|qwen2|999|32768|6|1024|256|1|256"
        + "|native|auto|on|0|no|no|no\n",
        encoding="utf-8",
    )
    stalls = tmp_path / "stalls"
    stalls.write_text("0\n", encoding="utf-8")
    cycles = tmp_path / "cycles"
    cycles.write_text("0\n", encoding="utf-8")
    stub = _stub_side_commands(tmp_path)

    env = {
        **os.environ,
        "HOME": str(tmp_path),
        "TAC_SMI_BIN": str(stub / "nvidia-smi"),
        "LLAMA_DRIVE_ROOT": str(tmp_path / "models"),
        "PATH": str(stub) + ":" + os.environ["PATH"],
        "AUTOTUNE_SELFTEST": "1",
        "_SELFTEST_SPEC_GAIN": "1.20",
        "_SELFTEST_FLOOR_ABOVE": "400000",
        "LLAMA_MAX_PROBE_CTX": "32768",
        "CUDA_STALL_FILE": str(stalls),
        "CUDA_CYCLE_FILE": str(cycles),
        "LLAMA_WATCHDOG_CUDA_SUSPEND_FILE": str(tmp_path / "suspend"),
        "TAC_TEST_TMPDIR": str(tmp_path),
        "TAC_DMESG_BIN": "/bin/true",
        "LLM_REGISTRY": str(registry),
        "LLM_STATE_DIR": str(tmp_path / ".llm"),
        "HEAVY_JOB_LOCK": str(tmp_path / "heavy-job.lock"),
        # HERMETIC (2026-12-11): this file drives the real script with AUTOTUNE_SELFTEST
        # canned curves and a sandboxed lock.  Without the declaration the CI gate read the
        # RUNNER and refused (rc=1, "CI is IN FLIGHT") inside the runner's own job —
        # measured run 48883789747, two cases red only in CI.
        "TAC_BENCH_HERMETIC": "1",
    }
    res = subprocess.run(
        ["bash", str(SCRIPT), "1"],
        env=env,
        capture_output=True,
        text=True,
        check=False,
        timeout=300,
    )
    output = res.stdout + res.stderr

    assert res.returncode == 0, output[-3000:]
    assert "spec-decode winner confirmed in-window" in output, output[-3000:]
    assert "spec sweep ngram: 4/4 blocks" in output, output[-3000:]
    assert "no block beat the no-spec baseline" not in output


def _run_probabilistic_case(tmp_path: Path, extra_env: dict[str, str]) -> str:
    """Drive the selftest sweep with a dflash sidecar and a stub llama-server.

    The stub's --help carries the flag shape Wayne's ASUS build advertises
    (--spec-draft-sampling {greedy,probabilistic}); the sweep must probe it
    rather than assume it.  _SELFTEST_SPEC_GAIN makes the greedy draft arm
    win; _SELFTEST_PROB_GAIN scales the probabilistic arm per n_max.
    """
    (tmp_path / "models" / "active").mkdir(parents=True)
    (tmp_path / "models" / "active" / "dummy.gguf").write_bytes(b"GGUF" + b"\x00" * 2048)
    (tmp_path / "models" / "active" / "dflash-dummy.gguf").write_bytes(b"GGUF" + b"\x00" * 2048)
    registry = tmp_path / "models.conf"
    registry.write_text(
        _registry_header()
        + "\n"
        + "1|Dummy|dummy.gguf|0.0G|Q4_K_M/q8_0/q8_0|qwen2|999|32768|6|1024|256|1|256"
        + "|native|auto|on|0|no|no|no\n",
        encoding="utf-8",
    )
    (tmp_path / "stalls").write_text("0\n", encoding="utf-8")
    (tmp_path / "cycles").write_text("0\n", encoding="utf-8")
    stub = _stub_side_commands(tmp_path)
    # The stub sits where 01-constants derives the binary from LLAMA_BUILD_DIR, which
    # only holds with the host profile out of the way (see LLM_HOST_PROFILE below): a
    # matched profile exports its own LLAMA_CUDA_SERVER_BIN, and the probe then runs
    # the box's real binary.  Measured 2026-12-21: that build does not advertise
    # --spec-draft-sampling, so both cases reported the arm "not attempted" and never
    # reached the behaviour they test.
    server = tmp_path / "llama" / "build" / "bin" / "llama-server"
    server.parent.mkdir(parents=True)
    server.write_text(
        "#!/bin/sh\n"
        'case "$*" in\n'
        "  *--help*) echo '  --spec-draft-sampling {greedy,probabilistic}' ;;\n"
        "  *--version*) echo 'version: 0.0.0-stub (build 1, commit stub)' ;;\n"
        "esac\n"
        "exit 0\n",
        encoding="utf-8",
    )
    server.chmod(0o755)
    env = {
        **os.environ,
        "HOME": str(tmp_path),
        "TAC_SMI_BIN": str(stub / "nvidia-smi"),
        "LLAMA_DRIVE_ROOT": str(tmp_path / "models"),
        "PATH": str(stub) + ":" + os.environ["PATH"],
        "AUTOTUNE_SELFTEST": "1",
        "_SELFTEST_SPEC_GAIN": "1.20",
        "_SELFTEST_SPEC_GAIN_DRAFT": "1.05",
        "_SELFTEST_FLOOR_ABOVE": "400000",
        "LLAMA_MAX_PROBE_CTX": "32768",
        "LLAMA_ROOT": str(tmp_path / "llama"),
        "LLAMA_BUILD_DIR": str(tmp_path / "llama" / "build"),
        # A profile-less box leaves this unset and the script's arithmetic
        # reads it unguarded; pin it so the case is hermetic anywhere.
        "LLAMA_CPU_THREADS_BASE": "6",
        "CUDA_STALL_FILE": str(tmp_path / "stalls"),
        "CUDA_CYCLE_FILE": str(tmp_path / "cycles"),
        "LLAMA_WATCHDOG_CUDA_SUSPEND_FILE": str(tmp_path / "suspend"),
        "TAC_TEST_TMPDIR": str(tmp_path),
        "TAC_DMESG_BIN": "/bin/true",
        "LLM_REGISTRY": str(registry),
        "LLM_STATE_DIR": str(tmp_path / ".llm"),
        "HEAVY_JOB_LOCK": str(tmp_path / "heavy-job.lock"),
        "TAC_BENCH_HERMETIC": "1",
        # No matched profile: a profile exports its own LLAMA_CUDA_SERVER_BIN, and
        # 01-constants keeps that over the LLAMA_BUILD_DIR-derived stub, so the probe
        # would run the box's real binary instead of this harness's.
        "LLM_HOST_PROFILE": "generic",
        **extra_env,
    }
    res = subprocess.run(
        ["bash", str(SCRIPT), "1"],
        env=env,
        capture_output=True,
        text=True,
        check=False,
        timeout=300,
    )
    output = res.stdout + res.stderr
    assert res.returncode == 0, output[-3000:]
    return output


def test_probabilistic_sampling_wins_after_greedy_winner(tmp_path: Path) -> None:
    output = _run_probabilistic_case(tmp_path, {"_SELFTEST_PROB_GAIN": "5:1.10 7:1.25"})
    assert "probabilistic block 5" in output, output[-3000:]
    assert "probabilistic block 7" in output, output[-3000:]
    assert "spec-decode winner: draft-dflash2 block 7" in output, output[-3000:]
    assert "sampling probabilistic" in output, output[-3000:]


def test_probabilistic_selection_win_that_fails_recheck_keeps_greedy(tmp_path: Path) -> None:
    output = _run_probabilistic_case(
        tmp_path,
        {"_SELFTEST_PROB_GAIN": "5:1.10 7:1.25", "_SELFTEST_PROB_SELECTION_ONLY": "1"},
    )
    assert "did not beat" in output and "greedy" in output, output[-3000:]
    assert "sampling greedy" in output, output[-3000:]
    assert "sampling probabilistic)" not in output, output[-3000:]
