# Ubuntu Console — Agent Architecture & Quality Rules

These workspace rules govern all AI agent contributions across `/home/wayne/github-wsl/ubuntu-console`. Every change must preserve hardware box-awareness, strict `.venv` execution, Pydantic v2 validation, hermetic testing, and zero technical debt.

---

## 1. Box-Awareness & Hardware Profile Optimization

This repository runs in production across two distinct hardware boxes and must never hardcode one machine's assumptions into shared code. The full two-box standard — the box table, dependency builds, per-box state and the verification rule — is `docs/box-sensitive-code.md`; a change correct on one box is not evidence for the other.

1. **Asus ProArt P16 / RTX Spark N1X (`asus-n1n-rtx-spark`)**:
   - **Architecture**: `aarch64` (`10x Cortex-X925 + 10x Cortex-A725`, 20 logical CPUs), NVIDIA Blackwell GB10 / RTX Spark N1X (`sm_121a`, `LLAMA_CUDA_ARCH="121a-real"`, `LLAMA_CUDA_FA_QUANTS="all"`).
   - **Memory Model**: **128 GB unified LPDDR5X** — the GPU has no separate VRAM; the card's memory IS the system pool (`TAC_HOST_PROFILE_SHARED_MEMORY=1`). Sizes against the guest/pool with a `12288 MiB` host reserve (`LLAMA_FIT_KEEP_RESERVE_MB=12288`), full offload (`LLAMA_GPU_LAYERS=999`, `ngl_strategy="full_only"`), `parallel_slots=4`, `threads_base=10`, `thread_cap=0`.
   - **Primary Serving Lane**: `llama-cuda-qwen4-35b-a3b-chat.service` on port `18091` (`LLM_SERVICE_PORT=18091`, `TAC_HOST_PRIMARY_LANE`), protected embedding lane `llama-cuda-qwen3embedding-embed.service` on port `18080`. (`llama-cuda-qwen3coder-30b-chat.service` at `18087` is the lane this replaced — see `config/hosts.d/asus-n1n-rtx-spark.conf`, the source of both facts.)
   - **WSL2 Unified Memory Quirks**: `nvidia-smi --query-compute-apps=pid` returns empty on unified memory; process discovery (`scripts/oc-restart-check.py`, `tools/box/prober.py`) must fall back to scanning `/proc/[0-9]*/exe` and `/proc/[0-9]*/cmdline` for `llama-server` (excluding `build-opencl`), and treat `/proc/1/comm` values `("systemd", "exe", "init")` as valid PID 1 supervisors.

2. **Dell XPS15-9520 (`intel-xe-cuda`)**:
   - **Architecture**: `x86_64` (`Intel Core i9-12900HK`, 14 cores — 6 P + 8 E — 20 logical), NVIDIA RTX 3050 Ti (`sm_86`) + Intel Iris Xe iGPU (`TAC_HOST_PROFILE_XE=1`).
   - **Memory**: **64 GB system RAM** (63.7 GiB seen by the Windows host) plus the card's own 4 GiB.
   - **Serving model**: 4 GB discrete CUDA VRAM, never shared with system RAM (`TAC_HOST_PROFILE_SHARED_MEMORY=0`, `4096 MiB`). Uses `LLAMA_GPU_LAYERS=24`, `parallel_slots=1`, `threads_base=6`, and hybrid P-core ceiling `LLAMA_THREAD_CAP=6` so decode threads never spill onto E-cores.
   - **Primary Serving Lane**: `llama-cuda-llama32-3b-chat.service` on port `18081` (`LLM_SERVICE_PORT=18081`, `TAC_HOST_PRIMARY_LANE` in `config/hosts.d/intel-xe-cuda.conf`); the Xe MiniCPM lane is `llama-xe-minicpm5-1b-chat.service` on `18083`.

3. **Single Source of Truth**:
   - Python tools resolve hardware profiles, VRAM headroom, and serving parameters through `tools.box` (`tools/box/models.py`, `tools/box/profiles.py`, `tools/box/prober.py`, `tools/box/cli.py`).
   - Shell scripts resolve host profiles through `tools/host-profile.sh` and `config/hosts.d/*.conf` (or `.venv/bin/python3 -m tools.box`).
   - **A checkout that cannot push carries no box content.** The `llama.cpp` checkout's `origin` is `ggml-org/llama.cpp`, which refuses this fleet's push, so its box content (editor test adapter, rules pointer, a root `pytest.ini`) is versioned **here** in `tools/llama-box/` and placed by `llama-box`. That checkout stays an upstream mirror: `git status` empty, its history and reflog holding none of it, and no tracked file ever edited locally. See `docs/box-sensitive-code.md` §5.

4. **Dependencies install the host's own build** (Wayne, 2026-12-10):
   - Whatever mechanism the repo declares dependencies through is the only one — `pyproject.toml` here — and every one of them must resolve the **x86_64 build on the Dell** and the **aarch64 build on this box**, never a single architecture baked in.
   - Bins and tools are pinned per architecture already: `tools/arch.sh` is the one host reading, and each installer maps its own upstream spelling (`linux.x86_64`/`linux.aarch64`, `linux_x64`/`linux_arm64`). A new installer resolves the asset from `tac_host_arch` and pins both checksums; an unsupported host is refused by name, never mapped onto a neighbouring asset.
   - No `requirements.txt` beside `pyproject.toml` unless one is removed: two lists drift, and the second is the one that goes stale.
   - The `.venv` stays gitignored and is built per box. After a rebuild, prove the interpreter and a wheel-backed import on that box rather than assuming; "it installed" on one box is not evidence for the other.

5. **Each box tends only its own registrations and state**:
   - The runner/CI registration for **x86_64 belongs to the Dell XPS15-9520** and for **aarch64 to the ASUS ProArt P16**; this repo's two boxes are `intel-xe-cuda` (x86_64) and `asus-n1n-rtx-spark` (aarch64).
   - A session diagnoses, reports and acts on the registrations of the box it is running on — the one whose `ARCHITECTURE` it just read — and not on the other box's. A job queued for the other box's labels is that box's to serve.
   - Before installing, registering, restarting or re-pointing a runner, establish which box this is (`tools/arch.sh`) and which repo the registration serves.
   - The same confinement applies to state: this box's services, timers and lanes are yours to inspect; the other box's are not.

6. **State which box a change was verified on**:
   - A hand-back that says "verified" names the box; a change verified on one box and not the other is reported exactly that way, never as "works".

---

## 2. Strict `.venv` Python Execution & Import Hygiene

- **Always Use `.venv/bin/python3`**: Every Python execution in shell scripts, hooks, linters, and test runners must resolve `.venv/bin/python3` via `tools/python-runtime.sh` (`_tac_python_path "$REPO_ROOT"`) or `TAC_PYTHON` in `scripts/01-constants.sh`. Never invoke bare system `/usr/bin/python3` when `.venv` is expected.
- **No `sys.path.insert` Hacks**: Do not add `sys.path.insert(0, ...)` to scripts or tests. `pytest.ini` configures `pythonpath = . scripts tools nas/butler/scripts`.
- **CLI Entrypoint Discipline**: Executable scripts in `bin/` and `scripts/` must handle `--help` / `-h` cleanly (exit `0`) before performing hardware probes or side effects.

---

## 3. Strict Pydantic v2 Validation & Zero Legacy Debt

- **Enforce Pydantic v2 at All Boundaries**:
  - Use `BaseModel` with `ConfigDict(extra="forbid")` (or explicit boundary policies) across `tools/box/`, `scripts/kgraph/` (`GraphNode`, `GraphEdge`, `Graph`, `ProjectedGraph`, `LifeIndexRecord`, `JsonRpcRequest`, `JsonRpcError`, `JsonRpcResponse`), and `tools/llm_client.py` (`ChatMessage`, `ChatCompletionRequest`, `UsageInfo`, `ChatChoice`, `ChatCompletionResponse`).
  - Enforce `min_length=1` and non-whitespace identifiers on graph nodes/edges, validate graph referential integrity (`Graph.validate_referential_integrity()`), and reject `bool` values where `int` is expected.
- **No Backwards-Compatibility Shims or Silent Fallbacks**: Do not keep deprecated aliases (`egrep`, `fgrep`), dead code, or silent catch-all fallbacks that mask upstream failures.
- **Atomic File Persistence**: Always use `tools.fsutil.atomic_write_text` or `tools.fsutil.atomic_write_bytes` (`os.fsync` + `os.replace`) for state and artifact writes.

---

## 4. Hermetic Testing & Resource Cleanup

- **Zero Production Data Contamination**: Never call `.mkdir()` or write to production paths (`/mnt/HD/HD_a2/...`, `~/.openclaw/...`, `~/models/...`) at module import time or during unit/E2E tests.
- **Warning-Free Execution (`-W error`)**: All tests must pass under `.venv/bin/python3 -m pytest -W error` with zero `ResourceWarning` socket leaks. Always close `urllib.error.HTTPError` streams (`exc.close()`) and shut down ephemeral HTTP test servers cleanly.

---

## 5. Mandatory Version Headers & Quality Gates

Before completing any task that modifies repository files:

1. **Increment File Version Headers**: Every file carrying `# Module Version: N` or `# Version: X.Y.Z` must have its version incremented with a dated changelog entry when modified (`tools/check-module-versions.sh`).
2. **Comment Every Shell Function**: Place a descriptive `# comment` directly above every shell function definition (`§18.3` item `9.5` in `tools/count-ratchet.sh`).
3. **Classify Every Error Suppression**: Never add an unexplained `2>/dev/null` or `|| true` in shell scripts. Either handle the error or document why suppression is safe on the line immediately above with `# swallow-ok: <reason>` (`tools/check-contracts.sh swallows`).
4. **Run Verification Gates**:
   - `.venv/bin/python3 -m ruff check tools/ scripts/ bin/ tests/`
   - `.venv/bin/python3 -m mypy tools/box scripts/kgraph tools/fsutil.py tools/llm_client.py`
   - `tools/check-repo-boundaries.sh && tools/check-contracts.sh && tools/count-ratchet.sh && tools/check-module-versions.sh`
   - `.venv/bin/python3 -m pytest -W error -m "not bats" --ignore=tests/e2e -q`
   - `.venv/bin/python3 tests/e2e/runner.py -q`

---

## 6. Standing Engineering Rules

- **Never Silence a Warning**: Do not use blanket `filterwarnings`, `-W ignore`, `# noqa`, or unannotated `# type: ignore`. When `# type: ignore` is unavoidable due to third-party typing limitations, document the exact reason inline.
- **Omitted Arguments are Unmade Decisions**: Explicitly pass critical parameters (`timeout`, `shell=False`, `encoding="utf-8"`, `errors="strict"`) rather than relying on silent defaults.
- **Verify Effects, Not Returns**: Use read-back witnesses and verify persistent state changes rather than relying solely on function return codes.
- **Operational Issues Solved in Code**: Fix root causes in code rather than recording manual operational workarounds.
- **Timezone Discipline**: Human-facing timestamps and diagnostic logs must be formatted in ISO 8601 UTC or `Europe/London` (GMT/BST).
