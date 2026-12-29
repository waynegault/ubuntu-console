"""Hermetic end-to-end tests for scripts/autotune-model.sh under AUTOTUNE_SELFTEST=0.

Drives the full bash engine against an ephemeral loopback ThreadingHTTPServer
masquerading as `llama-server` and a stub `nvidia-smi`, isolated via
`TAC_TEST_TMPDIR`, `HOME`, `LLAMA_DRIVE_ROOT`, and private cycle/suspend/result files.
"""

from __future__ import annotations

import os
import socket
import stat
import subprocess
import sys
from pathlib import Path

import pytest

REPO_ROOT = Path(__file__).resolve().parents[1]
AUTOTUNE_MODEL = REPO_ROOT / "scripts" / "autotune-model.sh"
MAKE_GGUF = REPO_ROOT / "tests" / "helpers" / "make-gguf-fixture.py"

FAKE_SERVER_CODE = '''"""Ephemeral OpenAI-compatible fake llama-server for hermetic autotune E2E."""
import argparse
import http.server
import json
import os
import signal
import socketserver
import sys

TPS = float(os.environ.get("FAKE_SERVER_TPS", "55.0"))
PREFILL = float(os.environ.get("FAKE_SERVER_PREFILL", "220.0"))


class ReusableThreadingHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def make_handler(ctx_val: int):
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, format: str, *args) -> None:
            return

        def do_GET(self) -> None:
            if self.path == "/health":
                body = json.dumps({"status": "ok"}, separators=(",", ":")).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            if self.path == "/props":
                body = json.dumps({"default_generation_settings": {"n_ctx": ctx_val}}).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            self.send_response(404)
            self.end_headers()

        def do_POST(self) -> None:
            length = int(self.headers.get("Content-Length", "0"))
            raw = self.rfile.read(length) if length else b"{}"
            req = json.loads(raw.decode("utf-8") or "{}")
            if self.path != "/v1/chat/completions":
                self.send_response(404)
                self.end_headers()
                return
            if req.get("stream"):
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.end_headers()
                chunk = json.dumps({"choices": [{"delta": {"content": "ok"}}]})
                self.wfile.write(f"data: {chunk}\\n\\n".encode("utf-8"))
                self.wfile.write(b"data: [DONE]\\n\\n")
                self.wfile.flush()
                return
            max_tok = int(req.get("max_tokens") or 16)
            prompt_tok = 64
            payload = {
                "choices": [{"message": {"role": "assistant", "content": "ok"}}],
                "usage": {"prompt_tokens": prompt_tok, "completion_tokens": max_tok},
                "timings": {
                    "predicted_per_second": TPS,
                    "prompt_per_second": PREFILL,
                    "predicted_ms": 100.0,
                },
            }
            body = json.dumps(payload).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    return Handler


def main() -> int:
    if "--version" in sys.argv:
        print("version: 10999 (abcdef012)")
        return 0
    parser = argparse.ArgumentParser(add_help=False)
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=18082)
    parser.add_argument("--ctx-size", type=int, default=4096)
    args, _ = parser.parse_known_args()
    srv = ReusableThreadingHTTPServer((args.host, args.port), make_handler(args.ctx_size))

    def _stop(_signum, _frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGTERM, _stop)
    try:
        srv.serve_forever(poll_interval=0.1)
    except KeyboardInterrupt:
        pass
    finally:
        srv.server_close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
'''


def _free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return int(sock.getsockname()[1])


def _write_exec(path: Path, content: str) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")
    path.chmod(path.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    return path


def _clean_env() -> dict[str, str]:
    """Return a copy of os.environ scrubbed of host-profile/LLM/TAC vars."""
    prefixes = ("LLAMA_", "LLM_", "TAC_", "TACTICAL_", "HF_", "AUTOTUNE_", "HEAVY_JOB_")
    return {k: v for k, v in os.environ.items() if not k.startswith(prefixes) and k not in ("VIRTUAL_ENV", "REPO")}


def _resolve_profile_paths(sandbox: Path, profile: str | None) -> tuple[Path, Path, str]:
    home_dir = sandbox / "home"
    drive_dir = sandbox / "drive"
    env = _clean_env()
    env["HOME"] = str(home_dir)
    env["LLAMA_DRIVE_ROOT"] = str(drive_dir)
    if profile:
        env["LLM_HOST_PROFILE"] = profile
    cmd = (
        f"source '{REPO_ROOT / 'scripts' / '01-constants.sh'}' >/dev/null 2>&1; "
        'printf "%s|%s|%s" "${LLM_REGISTRY:-}" "${LLAMA_MODEL_DIR:-}" "${LLM_REGISTRY_HEADER:-}"'
    )
    res = subprocess.run(["bash", "-c", cmd], env=env, capture_output=True, text=True, check=True)
    parts = res.stdout.split("|", 2)
    reg_path = Path(parts[0])
    model_dir = Path(parts[1])
    # Sanity-check hermeticity: never touch paths outside tmp_path.
    assert str(sandbox) in str(reg_path), f"registry escaped sandbox: {reg_path}"
    assert str(sandbox) in str(model_dir), f"model_dir escaped sandbox: {model_dir}"
    return reg_path, model_dir, parts[2]


def _setup_e2e_sandbox(
    tmp_path: Path,
    *,
    profile: str | None = None,
    vram_total_mib: int = 81920,
    vram_free_mib: int = 81920,
    sm_clock: int = 1500,
    max_clock: int = 1500,
    pstate: str = "P0",
    throttle_hex: str = "0x0000000000000000",
    mem_bus_pct: int = 62,
    initial_row: str | None = None,
    fake_tps: str = "55.0",
) -> tuple[dict[str, str], Path, Path]:
    sandbox = tmp_path / "sb"
    bin_dir = sandbox / "bin"
    home_dir = sandbox / "home"
    drive_dir = sandbox / "drive"
    (sandbox / "tac-state").mkdir(parents=True, exist_ok=True)
    (sandbox / ".llm").mkdir(parents=True, exist_ok=True)
    (home_dir / "logs").mkdir(parents=True, exist_ok=True)
    drive_dir.mkdir(parents=True, exist_ok=True)

    reg_path, model_dir, header = _resolve_profile_paths(sandbox, profile)
    model_dir.mkdir(parents=True, exist_ok=True)
    reg_path.parent.mkdir(parents=True, exist_ok=True)

    gguf_dest = model_dir / "stub.gguf"
    subprocess.run(
        [sys.executable, str(MAKE_GGUF), "plain-ctx", str(gguf_dest)],
        cwd=REPO_ROOT,
        check=True,
        capture_output=True,
    )
    if initial_row is None:
        ngl_init = "24" if profile == "intel-xe-cuda" else "999"
        initial_row = (
            f"1|Stub Model|stub.gguf|0.1G|Q4_K_M/q8_0/q8_0|qwen2|{ngl_init}|32768|4096|12|"
            "1024|256|1|256|native|auto|on|0|no|no|no"
        )
    reg_path.write_text(header + "\n" + initial_row + "\n", encoding="utf-8")

    fake_server = _write_exec(bin_dir / "fake-llama-server", f"#!{sys.executable}\n{FAKE_SERVER_CODE}")
    for rel_srv in (
        Path("llama.cpp/build-cuda/bin/llama-server"),
        Path("llama.cpp/build/bin/llama-server"),
    ):
        link = home_dir / rel_srv
        link.parent.mkdir(parents=True, exist_ok=True)
        link.symlink_to(fake_server)

    smi_path = _write_exec(
        bin_dir / "nvidia-smi",
        f"""#!/bin/sh
case "$*" in
    # THE SAMPLER'S QUERY IS SIX FIELDS, AND THIS FIXTURE MODELLED FOUR (measured 2026-12-16).
    # scripts/autotune-model.sh builds it by concatenating two strings —
    # clocks.sm,clocks.max.sm,temperature.gpu,clocks_throttle_reasons.active then
    # ,power.draw,utilization.memory — and this stub answered only the first with four columns.
    # That pattern is a PREFIX of the real query, so it matched the sampler's too, and
    # `utilization.memory` (column 6, which tools.autotune bus-trend reads) was never modelled.
    # Every row in this file therefore looked like a card that CANNOT report the memory bus —
    # which is this repo's ASUS box on unified memory, not the XPS these cases describe.  With
    # the bus silent, tools.autotune clocks.clock_verdict's v229 rule refuses any window whose
    # level sits under the floor, so a row that the XPS criterion says must certify was VOIDed.
    # 62% is this repo's own measured decode reading (autotune-model.sh v212 header, 2026-12-13).
    *clocks.sm,clocks.max.sm,temperature.gpu,clocks_throttle_reasons.active,power.draw,utilization.memory,utilization.gpu*)
        printf '%s, %s, 45, %s, 25.0, %s, 95\\n' '{sm_clock}' '{max_clock}' '{throttle_hex}' '{mem_bus_pct}' ;;
    *clocks.sm,clocks.max.sm,temperature.gpu,clocks_throttle_reasons.active,power.draw,utilization.memory*)
        printf '%s, %s, 45, %s, 25.0, %s\\n' '{sm_clock}' '{max_clock}' '{throttle_hex}' '{mem_bus_pct}' ;;
    *clocks.sm,clocks.max.sm,temperature.gpu,clocks_throttle_reasons.active*)
        printf '%s, %s, 45, %s\\n' '{sm_clock}' '{max_clock}' '{throttle_hex}' ;;
    *pstate*clocks_throttle_reasons.active*)
        printf '%s, %s, %s, %s\\n' '{pstate}' '{sm_clock}' '{max_clock}' '{throttle_hex}' ;;
    *clocks_throttle_reasons.active*)
        printf '%s\\n' '{throttle_hex}' ;;
    *clocks.sm,clocks.max.sm*)
        printf '%s, %s\\n' '{sm_clock}' '{max_clock}' ;;
    *memory.total*)
        printf '%s\\n' '{vram_total_mib}' ;;
    *memory.free*)
        printf '%s\\n' '{vram_free_mib}' ;;
    *memory.used*)
        printf '%s\\n' '{vram_total_mib - vram_free_mib}' ;;
    *temperature.gpu*)
        printf '45, %s\\n' '{sm_clock}' ;;
    *)
        printf '0\\n' ;;
esac
""",
    )
    dmesg_stub = _write_exec(bin_dir / "dmesg", "#!/bin/sh\nexit 0\n")
    journalctl_stub = _write_exec(bin_dir / "journalctl", "#!/bin/sh\nexit 0\n")
    _write_exec(bin_dir / "systemctl", "#!/bin/sh\nexit 1\n")
    _write_exec(bin_dir / "pkill", "#!/bin/sh\nexit 0\n")
    _write_exec(bin_dir / "pgrep", "#!/bin/sh\nexit 1\n")

    holders_file = sandbox / "vram_holders.empty"
    holders_file.write_text("", encoding="utf-8")
    uptime_file = sandbox / "uptime"
    uptime_file.write_text("1000.00 1000.00\n", encoding="utf-8")
    # CONTENTION INSTRUMENTS ARE BOX FACTS TOO (Nightly 2026-12-22, run 50963414016):
    # the verdict read the real /proc/loadavg and /proc/pressure/cpu, so the nightly
    # runner's own load stamped this fake-server row INDICATIVE. Pin both quiet.
    loadavg_file = sandbox / "loadavg"
    loadavg_file.write_text("0.10 0.10 0.10 1/100 1234\n", encoding="utf-8")
    pressure_file = sandbox / "pressure-cpu"
    pressure_file.write_text(
        "some avg10=0.00 avg60=0.00 avg300=0.00 total=0\nfull avg10=0.00 avg60=0.00 avg300=0.00 total=0\n",
        encoding="utf-8",
    )
    result_file = sandbox / "autotune.result"

    env = _clean_env()
    if profile:
        env["LLM_HOST_PROFILE"] = profile
    env.update(
        {
            "HOME": str(home_dir),
            "LLAMA_DRIVE_ROOT": str(drive_dir),
            # The child's `python3` must be the interpreter pytest runs under: in CI the
            # sandbox has no .venv, so a bare PATH resolved /usr/bin/python3, which cannot
            # import tools.autotune_record's pydantic (measured 2026-12-11: three e2e cases
            # red on the runner while green locally, where .venv supplied it).
            "PATH": f"{Path(sys.executable).parent}:{bin_dir}:/usr/local/bin:/usr/bin:/bin",
            "TAC_TEST_TMPDIR": str(sandbox),
            "TAC_HARNESS_SNAPSHOT": str(REPO_ROOT),
            "TAC_HARNESS_ORIG_REPO": str(REPO_ROOT),
            "HEAVY_JOB_HELD": "1",
            # HERMETIC DECLARATION (2026-12-11).  This sandbox drives a fake llama-server and
            # a stub nvidia-smi; it contends with nothing.  Without the declaration the CI
            # gate reads the REAL box — measured here: a just-cancelled run left a fresh
            # Runner.Worker log, the gate refused (correctly, for a real job), and this file's
            # rows were never saved, so `row[44]` raised IndexError.  `_tac_ci_gate` honours
            # this flag, and the runner hold is a no-op through the stubbed systemctl/pgrep.
            "TAC_BENCH_HERMETIC": "1",
            "AUTOTUNE_SELFTEST": "0",
            "AUTOTUNE_SPEC_SWEEP": "0",
            "AUTOTUNE_ENGRAM_SWEEP": "0",
            "AUTOTUNE_THREAD_SWEEP": "0",
            "LLM_AUTOTUNE_KV_QUANTS": "q8_0/q8_0",
            "LLM_AUTOTUNE_BEAM_ROUNDS": "1",
            "LLM_AUTOTUNE_BEAM_FLAT_PCT": "100",
            "LLM_AUTOTUNE_WARM_MAX_SECONDS": "2",
            "AUTOTUNE_CLAMP_WAIT_SECONDS": "2",
            "LLM_AUTOTUNE_BASELINE_GAP_MAX": "999999",
            "LLM_AUTOTUNE_VRAM_CAP_MULT": "4194304",
            "AUTOTUNE_PORT": str(_free_port()),
            "LLAMA_CUDA_SERVER_BIN": str(fake_server),
            "TAC_SMI_BIN": str(smi_path),
            # CLOCK INSTRUMENT IS A BOX FACT TOO (2026-12-28): the sampler
            # prefers the NVML stream (autotune v294), which reads the REAL
            # card straight past the stub smi — idle clocks, util ~7, every
            # sample filtered unloaded, P1 unjudged, row INDICATIVE.  Four
            # cases red on CI and locally while the stub modelled a clean
            # card.  Pin the smi loop so the stub is the instrument, and
            # the stub answers the sampler's seven-field query above.
            "TAC_CLOCK_SAMPLER": "smi",
            "TAC_DMESG_BIN": str(dmesg_stub),
            "TAC_JOURNALCTL_BIN": str(journalctl_stub),
            "TAC_UPTIME_FILE": str(uptime_file),
            "TAC_LOADAVG_FILE": str(loadavg_file),
            "TAC_PRESSURE_CPU_FILE": str(pressure_file),
            "LLM_AUTOTUNE_VRAM_HOLDERS_FILE": str(holders_file),
            "LLM_REGISTRY": str(reg_path),
            "LLM_STATE_DIR": str(sandbox / ".llm"),
            "TAC_STATE_DIR": str(sandbox / "tac-state"),
            "CUDA_CYCLE_FILE": str(sandbox / "cycles"),
            "CUDA_STALL_FILE": str(sandbox / "stalls"),
            "CUDA_STALL_SIG_FILE": str(sandbox / "stall-sig"),
            "TAC_VRAM_BASELINE_FILE": str(sandbox / "vram-baseline"),
            "LLM_AUTOTUNE_PHASE_FILE": str(sandbox / "phase"),
            "LLAMA_WATCHDOG_CUDA_SUSPEND_FILE": str(sandbox / "watchdog.suspend"),
            "INVESTIGATOR_GPU_LOCK": str(sandbox / "missing-gpu.lock"),
            "LLM_AUTOTUNE_RESULT_FILE": str(result_file),
            "FAKE_SERVER_TPS": fake_tps,
            "FAKE_SERVER_PREFILL": "220.0",
        }
    )
    return env, reg_path, result_file


def _parse_kv(result_file: Path) -> dict[str, str]:
    out: dict[str, str] = {}
    for line in result_file.read_text(encoding="utf-8").splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            out[k] = v
    return out


def test_e2e_clean_certification_writes_verified_certified_row(tmp_path: Path) -> None:
    """AUTOTUNE_SELFTEST=0 against loopback fake llama-server cleanly certifies and persists col 45=certified."""
    env, reg_path, result_file = _setup_e2e_sandbox(tmp_path, fake_tps="55.0")
    res = subprocess.run(
        ["bash", str(AUTOTUNE_MODEL), "1", "--workload", "chat"],
        cwd=REPO_ROOT,
        env=env,
        capture_output=True,
        text=True,
        timeout=120,
        check=False,
    )
    assert res.returncode == 0, res.stdout + "\n" + res.stderr
    kv = _parse_kv(result_file)
    assert kv.get("outcome") == "certified", kv
    assert kv.get("meas_state") == "certified", kv
    row = reg_path.read_text(encoding="utf-8").splitlines()[1].split("|")
    assert row[17] == "55"
    assert row[18] == "yes"
    assert row[44] == "certified"


# TWO SEQUENTIAL AUTOTUNE RUNS, EACH SUBPROCESS-BOUNDED AT 120s, CANNOT FIT THE
# CI lane's per-test --timeout=120: measured 129.76s and passing on the ASUS
# under Behavioral BATS contention (2026-12-29, successor head 45097e1d, where
# the 120s bound killed it).  300s is the two subprocess bounds plus setup;
# a genuine hang still fails inside each subprocess bound first.
@pytest.mark.timeout(300)
def test_e2e_thermal_throttle_0x20_is_thermal_limited_and_keeps_certified(tmp_path: Path) -> None:
    """A throttled re-run is thermal-limited and does not supersede a certified row.

    CRITERION: Wayne's ruling of 2026-12-16 (scripts/autotune-model.sh v238), verbatim — "a row
    measured at a recorded thermal share should certify with that share attached, rather than
    being refused" — extended by v239 to the P1 floor arm.  The sustained-thermal branch no
    longer sets `indicative`, and tests/unit/100-autotune-review-fixes.bats exists to catch it
    stamping indicative again.

    This case used to assert the OPPOSITE ("0x20 stamps indicative and keeps a previously
    certified row intact"), which is the pre-v238 criterion: it passed until v238 landed on
    2026-12-16 and failed every run after, with reason=certified.  Rewritten to the ruling, not
    to the implementation: every expectation below was measured at this revision.

    SUPERSEDED LABEL (2026-12-23, autotune v277): the figure is still saved
    with its share attached and never VOID solely for being thermal, but it
    is meas_state=thermal-limited — not certified-unclamped, not comparable
    to one — and a prior certified row is kept over it, exactly as over an
    indicative re-measure.  Expected second run (FAKE_SERVER_TPS=60, 0x20):
      autotune.result  outcome=thermal-limited meas_state=thermal-limited
      registry row 1   tps=55 (kept) meas_state=certified
    The share travels into the measurement record (`--thermal-pct`), pinned
    at the source by the v238/v239 cases in tests/unit/100.
    """
    # Step 1: obtain a real certified baseline row at 55 tps, unthrottled.
    env_clean, reg_path, result_clean = _setup_e2e_sandbox(tmp_path, fake_tps="55.0")
    first = subprocess.run(
        ["bash", str(AUTOTUNE_MODEL), "1", "--workload", "chat"],
        cwd=REPO_ROOT,
        env=env_clean,
        capture_output=True,
        text=True,
        timeout=120,
        check=False,
    )
    assert first.returncode == 0, first.stdout + "\n" + first.stderr
    assert _parse_kv(result_clean).get("meas_state") == "certified"

    # Step 2: re-run the same row under a constant 0x20 (SW thermal slowdown) at HIGHER TPS
    # (60 > 55) so early-keep does not short-circuit and the throttled measurement is the one
    # that decides.  Catches: the thermal branch stamping indicative again (the pre-v238 rule),
    # certifying unclamped (the pre-v277 label), or overwriting the certified row.
    env_th = env_clean.copy()
    env_th["FAKE_SERVER_TPS"] = "60.0"
    env_th["AUTOTUNE_PORT"] = str(_free_port())
    smi_path = Path(env_th["TAC_SMI_BIN"])
    _write_exec(
        smi_path,
        """#!/bin/sh
case "$*" in
    *clocks.sm,clocks.max.sm,temperature.gpu,clocks_throttle_reasons.active,power.draw,utilization.memory,utilization.gpu*)
        printf '1500, 1500, 84, 0x0000000000000020, 25.0, 62, 95\\n' ;;
    *clocks.sm,clocks.max.sm,temperature.gpu,clocks_throttle_reasons.active*)
        printf '1500, 1500, 84, 0x0000000000000020\\n' ;;
    *pstate*clocks_throttle_reasons.active*)
        printf 'P0, 1500, 1500, 0x0000000000000020\\n' ;;
    *clocks_throttle_reasons.active*)
        printf '0x0000000000000020\\n' ;;
    *clocks.sm,clocks.max.sm*)
        printf '1500, 1500\\n' ;;
    *memory.total*|*memory.free*)
        printf '81920\\n' ;;
    *memory.used*)
        printf '0\\n' ;;
    *temperature.gpu*)
        printf '84, 1500\\n' ;;
    *)
        printf '0\\n' ;;
esac
""",
    )
    second = subprocess.run(
        ["bash", str(AUTOTUNE_MODEL), "1", "--workload", "chat"],
        cwd=REPO_ROOT,
        env=env_th,
        capture_output=True,
        text=True,
        timeout=120,
        check=False,
    )
    assert second.returncode == 0, second.stdout + "\n" + second.stderr
    kv = _parse_kv(result_clean)
    # v277: thermal-limited, not certified-unclamped and not indicative.
    assert kv.get("meas_state") == "thermal-limited", kv
    assert kv.get("outcome") == "thermal-limited", kv
    row = reg_path.read_text(encoding="utf-8").splitlines()[1].split("|")
    # The prior certified row is kept over the thermal-limited re-measure.
    assert row[17] == "55", row[17]
    assert row[18] == "yes"
    assert row[44] == "certified"


def test_e2e_clamped_p1_clock_refuses_card_clamped(tmp_path: Path) -> None:
    """A card that REPORTS a clamp at a low clock triggers card_clamped and never writes certified.

    Criterion (Wayne, 2026-12-11): the refusal is evidence-based — the clock alone is not proof.
    Here the stub reports SW Power Cap (0x4) at 20% of max, which is the card naming a limit.
    """
    env, reg_path, result_file = _setup_e2e_sandbox(
        tmp_path,
        sm_clock=300,
        max_clock=1500,
        pstate="P8",
        throttle_hex="0x0000000000000004",
        fake_tps="25.0",
    )
    res = subprocess.run(
        ["bash", str(AUTOTUNE_MODEL), "1", "--workload", "chat"],
        cwd=REPO_ROOT,
        env=env,
        capture_output=True,
        text=True,
        timeout=120,
        check=False,
    )
    assert res.returncode != 0, res.stdout + "\n" + res.stderr
    kv = _parse_kv(result_file)
    assert kv.get("classification") == "card_clamped", kv
    row = reg_path.read_text(encoding="utf-8").splitlines()[1].split("|")
    assert (row[44] if len(row) > 44 else "") != "certified"


def test_e2e_low_clock_without_reported_clamp_is_not_refused(tmp_path: Path) -> None:
    """A low clock with GpuIdle-only reasons is DVFS, not a clamp, so the row must certify.

    Measured 2026-12-11 on XPS15-9520: a partially-offloaded row at 37% of max clock with
    throttle reasons 0x1, no Modern Standby in 24 h and the keeper nudging every 30 s was
    VOIDed as "clamped", burning a boot's cycle budget without certifying a row.  This case
    fails if the gate ever returns to deciding the clamp from the clock percentage alone.
    """
    env, reg_path, result_file = _setup_e2e_sandbox(
        tmp_path,
        sm_clock=300,
        max_clock=1500,
        pstate="P8",
        throttle_hex="0x0000000000000001",
        fake_tps="25.0",
    )
    res = subprocess.run(
        ["bash", str(AUTOTUNE_MODEL), "1", "--workload", "chat"],
        cwd=REPO_ROOT,
        env=env,
        capture_output=True,
        text=True,
        timeout=120,
        check=False,
    )
    out = res.stdout + "\n" + res.stderr
    assert "VOID: P1 card clamped" not in out, out
    assert "VOID: card clamped" not in out, out
    kv = _parse_kv(result_file)
    assert kv.get("classification") != "card_clamped", kv
    row = reg_path.read_text(encoding="utf-8").splitlines()[1].split("|")
    assert row[44] == "certified", row


def test_e2e_intel_xe_cuda_discrete_profile_parity(tmp_path: Path) -> None:
    """Under intel-xe-cuda discrete 4 GiB profile, discrete gpu_carve and LLAMA_THREAD_CAP=6 are enforced."""
    env, reg_path, result_file = _setup_e2e_sandbox(
        tmp_path,
        profile="intel-xe-cuda",
        vram_total_mib=4096,
        vram_free_mib=4096,
        fake_tps="36.5",
    )
    res = subprocess.run(
        ["bash", str(AUTOTUNE_MODEL), "1", "--workload", "chat"],
        cwd=REPO_ROOT,
        env=env,
        capture_output=True,
        text=True,
        timeout=120,
        check=False,
    )
    assert res.returncode == 0, res.stdout + "\n" + res.stderr
    kv = _parse_kv(result_file)
    assert kv.get("meas_state") == "certified", kv
    row = reg_path.read_text(encoding="utf-8").splitlines()[1].split("|")
    assert int(row[9]) <= 6  # LLAMA_THREAD_CAP=6 enforced for P-cores on i9-12900HK
    assert row[17] == "36.5"
    assert row[48] == "4096"  # discrete gpu_carve saved accurately
    assert row[44] == "certified"
