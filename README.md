# Tactical Console Profile

> **Repo:** [`waynegault/ubuntu-console`](https://github.com/waynegault/ubuntu-console)
> **Environment:** WSL2 Ubuntu 24.04 on Windows 11 Pro — x86_64 or arm64
> **Hardware:** two machines, one repo. **Dell XPS15-9520** (x86_64): Intel Core i9-12900HK, **64 GB system RAM**, Intel Iris Xe iGPU plus an RTX 3050 Ti with 4 GB discrete CUDA VRAM. **ASUS ProArt P16** (arm64, 20 cores): **128 GB unified LPDDR5X** — the GPU's memory *is* the system pool — reporting as **NVIDIA RTX Spark N1X** (Blackwell, compute 12.1, 81920 MiB). Each machine's GPU, model store, tuning and lane set live in a **host profile** (`config/hosts.d/`), so no accelerator and no model is assumed.
> **Shell:** Bash 5.2+

[![Ask DeepWiki](https://deepwiki.com/badge.svg)](https://deepwiki.com/waynegault/ubuntu-console)

The **Tactical Console Profile** is a modular Bash environment that turns a
WSL2 Ubuntu shell into a unified command-and-control console. A thin loader
(`tactical-console.bashrc`) sources its 16 profile modules from `scripts/` in
dependency order, driven by the shared list in `scripts/_module-list.sh`.

**Non-interactive access:** `env.sh` is a library loader that sources all
modules except `13-init.sh`, making ~100+ shell functions available to MCP
tools, AI agents, cron jobs, and automation scripts via `tac-exec`.

---

## Contents

- [Features](#features)
- [PowerShell Translation Prep](#powershell-translation-prep)
- [Design Principles](#design-principles)
- [Installation](#installation)
- [Command Reference](#command-reference)
- [Dashboard & Shell Interface](#dashboard--shell-interface)
- [Local LLM System](#local-llm-system)
- [OpenClaw Integration](#openclaw-integration)
- [Maintenance Pipeline](#maintenance-pipeline)
- [Testing](#testing)
- [Architecture & Developer Guide](#architecture--developer-guide)
- [Repository Layout](#repository-layout)
- [Dependencies](#dependencies)
- [AI Agent Access (tac-exec)](#ai-agent-access-tac-exec)
- [Troubleshooting](#troubleshooting)
- [CI Status](#ci-status)

---

## Features

- **System telemetry** — CPU, dual GPU (iGPU + CUDA), memory, disk, battery in a 78-column dashboard
- **Local LLM inference** — Full lifecycle management of `llama-cpp-python==0.3.23` server with OpenAI-compatible API
- **OpenClaw agent framework** — Gateway lifecycle, agent orchestration, backup/restore, knowledge graph
- **Maintenance** — 20-step `up` pipeline with per-step cooldowns and race condition protection
- **Deployment** — Git commit/push with optional LLM-generated commit messages (PID-verified, secret detection)
- **Knowledge graph** — Interactive Cytoscape.js visualisation via `oc g`
- **Virtual environment auto-activation** — `cd` override activates/deactivates `.venv` automatically

## PowerShell Translation Prep

This repository now includes non-invasive prep artifacts to make AI-assisted
translation to PowerShell deterministic and easier to validate:

- `.agents/pwsh-build-prompt.md` — Translation strategy, workflow, and AI build prompt
- `docs/contracts/command-contracts.yaml` — Starter command behavior contract
- `docs/contracts/state-contracts.yaml` — Cross-module state contracts
- `tools/capture-golden-fixtures.sh` — Snapshot selected command outputs for parity checks
- `tests/fixtures/golden/README.md` — Fixture format and extension guidance

Use these to drive a behavior-first port (PowerShell should match contracts and
fixtures, not Bash implementation details).

## Design Principles

| Principle | Implementation |
|---|---|
| **Determinism** | Every maintenance step is idempotent with 24h cooldowns using `flock` |
| **Zero Dependencies Beyond Coreutils** | All LLM streaming is pure `bash + curl + jq` — no Python |
| **Instant UI** | Telemetry uses `/dev/shm` caching with atomic background refresh |
| **Security First** | LLM binds to `127.0.0.1`; API key cache is `chmod 600` on tmpfs |
| **Hardware Awareness** | `-ngl 999` auto-offload, dynamic CPU thread scaling by GPU workload |

---

## Installation

### Prerequisites

- WSL2 with Ubuntu 24.04
- NVIDIA GPU with CUDA passthrough (for local LLM)
- PowerShell 7.4+ (`pwsh.exe` in WSL interop PATH)
- 20 GB free disk space

### Setup

```bash
cd ~
git clone https://github.com/waynegault/ubuntu-console.git
cd ubuntu-console
./install.sh     # Creates thin ~/.bashrc loader + symlinks to ~/.local/bin/
exec bash
```

### Host profiles — one repo, two machines

The same clone runs on both boxes, and they share no per-machine value. Everything
that is true of one GPU, one model store or one resident lane set lives in a
**host profile**: `config/hosts.d/<id>.conf`, sourced once by `scripts/01-constants.sh`
and read by `install.sh` before it links a single systemd unit.

| Profile | Machine | Accelerators | Resident lanes |
|---|---|---|---|
| `intel-xe-cuda` | Dell XPS15-9520, Intel i9-12900HK, 64 GB RAM, WSL2 x86_64 | Intel Iris Xe iGPU + RTX 3050 Ti 4 GB (CUDA) | five: 3 Xe, 1 CUDA, 1 CPU |
| `asus-n1n-rtx-spark` | ASUS ProArt P16, 128 GB unified RAM, WSL2 aarch64 | RTX Spark N1X (Blackwell, compute 12.1), no Intel iGPU | none declared — that box's models are its own |

The arm64 profile's measured facts (2026-10-30, over SSH from this box) are recorded in the
profile's header: 20 CPUs, **128 GiB unified LPDDR5X installed** (measured 2026-12-10:
`Win32_PhysicalMemory` reports one 128 GiB module; Windows sees 102.5 GiB usable and the WSL guest
94 GiB, the rest reserved), the GPU pool at 81920 MiB *of that one pool*, `/dev/dri` and `/dev/dxg`
present, one model under `~/models`, and no CUDA build of llama.cpp yet. The "39 GiB RAM" this
paragraph used to carry was `free -g`'s **free** column, not the box's total.

Two **shape** facts joined the profile with them, because a store and a memory model are not the
same on every box:

- **`TAC_HOST_PROFILE_MODEL_STORE_IS_MOUNT`** — this box's store is a bind mount, so `mountpoint`
  is the readiness test; the arm64 box's `~/models` is a plain directory, so readiness is "it
  exists" and the profile names `LLAMA_MODEL_DIR` directly (flat store, not `<root>/active`).
  The old unconditional `mountpoint` test refused a legitimate store.
- **`TAC_HOST_PROFILE_SHARED_MEMORY`** — the arm64 box's GPU memory *is* the system pool: the card
  reports 81920 MiB out of one unified pool, so `__tac_vram_total_bytes` clamps to the RAM the guest
  actually has (read from `/proc/meminfo` — measured, not a constant) and falls back to RAM when the
  card cannot be read. Sizing against the card's figure there would mark models "fits GPU" that can
  only OOM.
  The recommender uses the same helper, so the two cannot disagree.

What a profile carries: the model-store root, `gpu_layers` / thread / fit-target
tuning, the measured per-lane `--cache-ram` budgets, the resident lane table
(`unit|port`), the VRAM fallback (0 = "no honest constant; ask the card"), the
quantisation guide, the production-lane port and the labels the dashboard prints.

**Which profile runs** — first match wins, and none is a refusal rather than a
guess:

1. `LLM_HOST_PROFILE=<id>` in the environment;
2. the id on a line of `~/.llm/host-profile` (machine-local, never committed);
3. detection: architecture + CUDA presence + render node against each profile's
   declared `TAC_HOST_PROFILE_*` metadata.

`./install.sh` refuses with exit 2 when no profile resolves, because linking this
box's lane units on another machine is how a service starts against a model that
is not there. Lane units carry `# install-profile: <id>`; unmarked units
(watchdogs, timers, samplers) are shared and install everywhere.

**Model registries are per box.** `~/.llm/models.conf` and the GGUF store behind
`$LLAMA_DRIVE_ROOT` belong to the machine, so nothing about one box's models
reaches the other. A profile with no lane table (the arm64 box today) reports no
resident lanes instead of ports nothing there can bind.

**So is state, and state is not in the remote.** What the repository carries is code
and the *declarations* the code reads — `config/hosts.d/*.conf`, `systemd/*`, the quant
guide. Anything true of ONE machine only stays out and is ignored: that box's
`.wslconfig`, the KV-quant certification rows measured on its card, and run output
under `logs/`. Each box regenerates its own (`model scan`, the KV probe), and a box
without the KV rows refuses the sweep rather than assuming another card's verdict.

### First Commands

```bash
h              # Show help index (all commands)
m              # Open tactical dashboard (system stats)
up             # Run 20-step system maintenance
```

---

## Command Reference

> Quick overview of the most common commands. The complete reference is this section — `docs/reference.md` was consolidated into it on 2026-09-15.

| Command | Category | Description |
|---|---|---|
| `m` | Dashboard | Render full tactical dashboard |
| `h` | Help | Show command help index |
| `up` | Maintenance | 20-step system maintenance pipeline |
| `cls` / `c` | Shell | Clear screen + banner |
| `reload` | Shell | Full profile reload (`exec bash`) |
| `sysinfo` | System | One-line hardware summary |
| `get-ip` | Network | WSL + WAN IP addresses |
| `cpwd` | Utility | Copy path to Windows clipboard |
| `cl` | Utility | Quick temp cleanup (`--report` shows a dry run) |
| `logtrim` | Utility | Trim logs > 1 MB to last 1000 lines |
| `oedit` | Editor | Open `tactical-console.bashrc` in VS Code |
| `code` | Editor | Open anything in VS Code |
| `so` | OpenClaw | Start gateway and auto-start Local LLM if needed |
| `xo` | OpenClaw | Stop gateway |
| `oc-restart` | OpenClaw | Restart gateway |
| `oc-health` | OpenClaw | Deep health probe (`--json` / `--plain`). **Exit code is a contract**: `0` = `ok`/`info`/`warn`/`starting` (healthy, degraded, or a normal cold start), `5` = `stalled` — listener bound and dark past the post-bind grace: **alert, never restart**, `1` = `fail` (inactive unit, or a start that stopped producing evidence) and the default for an unrecognised summary. **Key on the value: never write `!= 0 -> restart`** — a stall recovers by itself, and a restart re-enters the drain window (`scripts/oc-health-check.py::EXIT_BY_SUMMARY`). |
| `os` | OpenClaw | List sessions |
| `oa` | OpenClaw | List agents |
| `ocstart` | OpenClaw | Send agent turn |
| `ocstop` | OpenClaw | Stop agent |
| `status` | OpenClaw | Quick status |
| `ocstat` | OpenClaw | Full status |
| `ocgs` | OpenClaw | Deep gateway status |
| `ockeys` | OpenClaw | Show API key visibility |
| `oc-refresh-keys` | OpenClaw | Re-import Windows API keys; sync OC SecretRefs; report the `gh` credential surface |
| `oc-backup` | OpenClaw | Snapshot config + scripts + systemd units to ZIP |
| `oc-restore` | OpenClaw | Restore from ZIP (`--dry-run` supported) |
| `oc-diag` | OpenClaw | 5-point diagnostic |
| `oc-doctor-local` | OpenClaw | End-to-end local gateway + llama.cpp validation |
| `oc restart-check` | Console | Can WSL restart now? Names what would be interrupted (exit 0 safe / 1 not safe / 2 could not measure) |
| `oc-failover` | OpenClaw | Cloud fallback toggle (`on`/`off`/`status`) |
| `oc g` | OpenClaw | Launch knowledge graph server + open in browser |
| `oc-local-llm` | OpenClaw | Bind OpenClaw to local llama.cpp |
| `oc-sync-models` | OpenClaw | Refresh OpenClaw's hosted model catalog |
| `oc-trust-sync` | OpenClaw | Record current `oc-llm-sync.sh` SHA256 as trusted |
| `wacli` | OpenClaw | WhatsApp CLI wrapper (auto-injects `--store` flag) |
| `le` / `lo` / `lc` | Logs | Gateway stderr / stdout / rotate |
| `model list` | LLM | Show numbered model registry (▶ = active) |
| `model use N` | LLM | Start model #N with optimal settings |
| `model stop` | LLM | Stop inference server |
| `model status` | LLM | Show running model details (`--json` / `--plain`) |
| `model doctor` | LLM | Validate registry/default/GPU/watchdog/ports |
| `model recommend` | LLM | Rank models for a 4 GB VRAM system |
| `model info N` | LLM | Full details for model #N |
| `model scan` | LLM | Scan GGUF files (and `.basalt` packs on the Spark profile), read metadata, rebuild registry |
| `model download` | LLM | Fetch from HuggingFace (warns on discouraged quants) |
| `model delete N` | LLM | Delete model #N from disk (`--dry-run`) |
| `model archive N` | LLM | Move model #N to archive (`--dry-run`) |
| `model bench [MODEL...]` | LLM | Benchmark all or selected on-disk models (auto-runs autotune first when profile is missing), persist TSV |
| `model autotune N` | LLM | Optimize for no OOM, max context, max TPS; save per-model profile |
| `model bench-diff` | LLM | Compare two benchmark TSV runs |
| `model bench-history` | LLM | Summarise recent benchmark runs |
| `serve N` / `halt` | LLM | Aliases for `model use N` / `model stop` |
| `wake` | GPU | Lock GPU persistence mode |
| `burn` | LLM | Stress test + TPS benchmark |
| `chat:` | LLM | Multi-turn chat REPL |
| `chat-context` | LLM | File context → LLM |
| `chat-pipe` | LLM | Stdin context → LLM |
| `explain` | LLM | Explain last command |
| `wtf` | LLM | Topic explanation REPL |
| `mkproj` | Dev | Scaffold Python project |
| `commit:` | Git | Commit with message and push |
| `commit_deploy` | Git | Function behind `commit:` alias |
| `commit_auto` | Git | LLM-generated commit message (PID-verified) + push |

---

| `cls` | Shell | Clear screen + banner |
| `docs-sync` | Utility | Check the docs for drift against current repo facts |
| `oc-env` | OpenClaw | Dump env vars |
| `oc-config` | OpenClaw | Get/set config |
| `model bench` | LLM | Benchmark all on-disk models, persist TSV; auto-runs autotune when missing and skips discouraged quant auto-autotune unless `LLM_ALLOW_AUTOTUNE_DISCOURAGED=1` |
| `model bench-diff` / `model bench-compare` | LLM | Compare two benchmark runs |
| `commit:` / `commit_deploy` | Git | Stage all + commit with YOUR message + push |
| `commit` | Git | Alias for `commit_auto` — LLM-generated message (PID-verified, secret detection) + push |

## Dashboard & Shell Interface

### The Dashboard (`m`)

```text
+------------------------------------------------------------------------------+
|                      TACTICAL DASHBOARD                      (ver.: 5.177)  |
|------------------------------------------------------------------------------|
|  SYSTEM TIME  :: Wednesday 09:14 22/04/2026                                 |
|  UPTIME       :: 0d 2h 41m                                                  |
|  BATTERY      :: A/C POWERED                                                |
|  CPU / GPU    :: CPU 3% | iGPU 2% | NVIDIA 0%                               |
|  MEMORY       :: 2.77 / 47.04 Gb                                            |
|  STORAGE      :: C: 995 Gb free | WSL: 877 Gb free                          |
|------------------------------------------------------------------------------|
|  GPU          :: RTX 3050 Ti | 0% Load | 62°C | 3897 / 4096 Mb             |
|  GPU ENGINES  :: 3D 0% | VDec 0%                                           |
|  LOCAL LLM    :: ACTIVE Phi-4-mini-Q6_K | 14.2 t/s                         |
|  WSL          :: ACTIVE  Ubuntu-24.04  (6.6.87.2-microsoft-standard-WSL2)   |
|------------------------------------------------------------------------------|
|  OPENCLAW     :: [ONLINE]  v2026.3.2                                        |
|  SESSIONS     :: 8 Active (cached 34s ago)                                  |
|  ACTIVE AGENT :: 14% (18k of 128k)                                          |
|------------------------------------------------------------------------------|
|  TARGET REPO  :: main                                                       |
|  SEC STATUS   :: SECURE                                                     |
|------------------------------------------------------------------------------|
|        up | xo | serve <n> | halt | chat: | commit | g | h | pwsh          |
+------------------------------------------------------------------------------+
```

Colour thresholds: green < 75%, yellow 75–90%, red > 90% utilisation.
OpenClaw rows are hidden when OpenClaw is not installed.

### Shell Prompt

```text
username ▼ ✓ ~/projects/myapp (myenv) >
```

- **▼** — Admin badge (sudo group member)
- **✓ / ×** — Green tick or red cross for last exit status
- **(myenv)** — Active Python virtual environment
- **Blank line spacing** — PS1 starts with `\n`. PS0 is intentionally unset to prevent double spacing.

### Virtual Environment Auto-Activation

The `cd` override automatically sources `.venv/bin/activate` when entering a project directory, and calls `deactivate` when leaving.

### Convenience Commands

| Command | What It Does |
|---|---|
| `c` / `cls` | Clear screen + redraw startup banner |
| `reload` | `exec bash` — full profile reload |
| `cpwd` | Copy current directory path to Windows clipboard |
| `cl` | Remove `python-*.exe` / `.pytest_cache` from `$PWD` |
| `sysinfo` | One-line: CPU / RAM / Disk, then each GPU present (profile-labelled) |
| `get-ip` | WSL IP + external WAN IP |
| `logtrim` | Trim any log file > 1 MB to its last 1000 lines |
| `oedit` | Open `tactical-console.bashrc` in VS Code |

---

<!-- merged from docs/reference.md on 2026-09-15 -->

#### The Dashboard (`m`)

Type `m` at any prompt to render the full-screen Tactical Dashboard:

```text
(sample output — values vary with machine state)
|                      TACTICAL DASHBOARD                      (ver.: 2.12) |
|  SYSTEM TIME  :: Saturday 03:04 07/03/2026                                |
|  UPTIME       :: 0d 0h 24m                                                |
|  BATTERY      :: A/C POWERED                                              |
|  CPU / GPU    :: CPU 3% | iGPU 2% | NVIDIA 0%                              |
|  MEMORY       :: 2.77 / 47.04 Gb                                          |
|  STORAGE      :: C: 995 Gb free | WSL: 877 Gb free                        |
|  GPU          :: RTX 3050 Ti | 0% Load | 62°C | 3897 / 4096 Mb            |
|  GPU ENGINES  :: 3D 0% | VDec 0%                                          |
|  LOCAL LLM    :: ACTIVE Llama-3.2-3B-Q4_K_M | 12.6 t/s                    |
|  WSL          :: ACTIVE  Ubuntu-24.04  (6.6.87.2-microsoft-standard-WSL2) |
|  OPENCLAW     :: [ONLINE]  v2026.3.2    (or [NOT INSTALLED] if missing)   |
|  SESSIONS     :: 8 Active (cached 34s ago)  (hidden if not installed)     |
|  ACTIVE AGENT :: 14% (18k of 128k)        (hidden if not installed)       |
|  TARGET REPO  :: main                                                     |
|  SEC STATUS   :: SECURE                                                   |
|            up | xo | serve <n> | halt | chat: | commit | g | h | pwsh      |
```

Colour thresholds: **Green** < 75% · **Yellow** 75–90% · **Red** > 90%.

#### Help (`h`)

Type `h` to render the full command reference inside a box-drawn panel.
**OpenClaw-aware:** when OpenClaw is not installed, all OpenClaw-related
sections are hidden to reduce clutter.

#### Navigation & Convenience

|---|---|
| `c` or `cls` | Clear screen and redraw the startup banner |
| `cl` | Quick cleanup of `python-*.exe` and `.pytest_cache` in `$PWD` |
| `sysinfo` | One-line, e.g. `CPU: 12% RAM: 5.2/15.4 Gb Disk: 142 Gb Intel Xe: 3% RTX 3050 Ti: 12%/47°C` (the ASUS box omits the iGPU segment: `… RTX Spark N1X: 90%/69°C`) |
| `get-ip` | Show WSL IP and external WAN IP |
| `code <path>` | Open anything in VS Code (lazy-resolved path) |

The `cd` command is overridden. When you enter a directory containing
`.venv/bin/activate`, it is automatically sourced; when you leave the project
tree, `deactivate` is called automatically. The dashboard shows active venvs
under the "CLOAKING" row.

If venv activation fails, a warning is printed and `VIRTUAL_ENV` is cleared
to prevent confusion.

#### Shell Prompt

```text
```

- **▼** — Present if user is in the `sudo` group (admin badge).
- **✓ / ×** — Green checkmark or red cross for last command exit status.
- **(myenv)** — Active Python virtual environment name.
- Empty-enter detection: pressing Enter with no command clears the error badge.

**Inter-prompt spacing:** A single blank line separates consecutive prompts via
PS1's leading `\n`. PS0 is intentionally unset — using both PS0 and PS1
newlines produces a double blank line after silent commands like `cd`.

## Local LLM System

Built on [llama-cpp-python](https://github.com/abetlen/llama-cpp-python) (pinned to `0.3.23`). Models are GGUF files managed via a pipe-delimited registry, served on port 8081 with an OpenAI-compatible API. Runtime defaults are tuned for RTX 3050 Ti 4GB + i9-12900HK (`n_gpu_layers=24`, `n_threads=6`, `n_ctx=4096`, `flash_attn=true`, `offload_kqv=true`, `cache_type_k=q8_0`).

### Model Registry

Located at `$LLM_REGISTRY` — per box (default `~/.llm/models.conf`; a profile may place it
beside the store, e.g. `~/models/active/models.conf`) — 44-column pipe-delimited (schema v6 + measurement columns 40-44; the first 20 columns are shown below), auto-generated by `model scan`:

```text
#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram
1|Phi-4-mini|microsoft_Phi-4-mini-instruct-Q6_K.gguf|3.0G|Q6_K/q8_0|phi3|32|8192|8|1024|256|1|256|llama_server|auto|on|58.2|yes|no|no
2|Qwen3-8B|Qwen_Qwen3-8B-Q4_K_M.gguf|4.7G|Q4_K_M/q8_0|qwen2|28|4096|8|1024|256|1|256|llama_server|auto|on|35.1|yes|no|no
```

### Hardware Tuning

| Parameter | Value | Rationale |
|---|---|---|
| `-ngl 999` | max offload | llama.cpp offloads the maximum layers that fit in VRAM at runtime |
| `-t` (threads) | dynamic | CPU-only: 80%, partial offload: 70%, full GPU: 50% of `nproc` |
| `--batch-size` | 4096 (GPU) / 512 (CPU) | Larger batches improve prompt eval speed on GPU |
| `--flash-attn on` | GPU only | Reduces VRAM bandwidth — critical for 4 GB GPUs |
| `--load-mode none` | adaptive (`LLAMA_NO_MMAP_MODE`) | Improves stability under low VRAM / WSL / MoE workloads by reducing mmap paging stalls. `--no-mmap` was **removed** upstream (build 10955 rejects it as a fatal `invalid argument`) — see `docs/llama-cpp-runtime-audit.md` §1 |
| `--jinja` | always | Enables Jinja2 chat templates from GGUF metadata |
| Bind address | `127.0.0.1` | Loopback only — no LAN exposure |

### Quantization Guide

`config/quant-guide.conf` rates quants for the RTX 3050 Ti:

| Rating | Quants |
|---|---|
| **recommended** | Q4_K_M, Q4_K_S |
| **acceptable** | Q3_K_M/L/S, Q5_K_M/S, Q2_K, IQ variants, Q8_0, F16 |
| **discouraged** | Q6_K, F32, BF16 — too large for 4 GB VRAM |

`model scan` auto-archives discouraged quants. `model download` warns (does not block) when downloading a discouraged quant. The rating is matched against the filename, so it is not size-aware: `Q8_0`/`F16` are *acceptable* because they fit small (1–3B) models, even though a 7–8B `Q8_0`/`F16` is CPU-only on this GPU.

### Chat & Inference

| Command | What It Does |
|---|---|
| `chat:` | Multi-turn REPL — full JSON history, SSE streaming, `end-chat` to exit |
| `chat-context <file> "question"` | Feed a file as context (capped at 16,000 chars) |
| `chat-pipe` | Pipe stdin: `cat error.log \| chat-pipe "What's wrong?"` |
| `explain` | Explain the last command run (uses `fc -ln -2 -2`) |
| `wtf [topic]` | Topic explanation REPL |
| `burn` | ~1,300 token physics prompt, nanosecond-precision TPS benchmark |

### Key Paths

| Path | Purpose |
|---|---|
| `/mnt/m/active/` | Active GGUF model files (`$LLAMA_MODEL_DIR`) — `$LLAMA_DRIVE_ROOT` is this box's profile value; another box has its own |
| `/mnt/m/archive/` | Archived models (`$LLAMA_ARCHIVE_DIR`) |
| `$LLM_REGISTRY` | Model registry — per box, never shared (default `~/.llm/models.conf`; a profile may point it beside the store) |
| `~/.llm/host-profile` | This box's host-profile id (optional; machine-local) |
| `$LLM_STATE_DIR/bench_*.tsv` | Benchmark history (`$LLM_STATE_DIR` default `~/.llm`) |
| `config/hosts.d/<id>.conf` | Host profile: this machine's cards, lanes, tuning, model store |
| `~/github-wsl/ubuntu-console/config/quant-guide.conf` | Quantization ratings (`$QUANT_GUIDE`) — the `intel-xe-cuda` profile's guide; a profile may declare none |
| `/dev/shm/active_llm` | Active model FILE name (the row's identity; not a row number) |
| `/dev/shm/llama-server.log` | Server stdout/stderr |
| `/dev/shm/last_tps` | Last measured tokens/sec |

---

## OpenClaw Integration

OpenClaw is a Node.js AI agent framework running as a systemd user service on port 18789. The profile wraps the full OpenClaw CLI with ergonomic shell commands.

### Architecture

```text
Windows 11 Pro
└── PowerShell 7 (pwsh.exe) — API keys in Windows User env
    │  pwsh.exe bridge (20s timeout)
    ▼
WSL2 Ubuntu 24.04
└── ~/.bashrc → tactical-console.bashrc → 09-openclaw.sh
    ├── __bridge_windows_api_keys() → /dev/shm/tac_win_api_keys (chmod 600)
    │   └── systemctl --user set-environment KEY=VALUE (for gateway)
    ├── openclaw-gateway.service (port 18789)
    └── cuda-llama-server (CUDA card, port 18083)
```

### API Key Bridge

On shell start, `__bridge_windows_api_keys --async` sources the cache it already has and **forks** the refresh, so a shell never waits on `pwsh.exe`. The blocking form — used by the once-per-boot unit and `oc-refresh-keys` — calls `pwsh.exe` (20s timeout, retried up to 3 times: a cold PowerShell start plus the User-env enumeration measures 3-10s, and the earlier 5s cap silently returned a truncated variable set instead of failing) to read Windows **User** environment variables whose names are credential-shaped: `TOKEN`, `API_KEY`/`API-KEY`, `PASSWORD`, a `*_KEY`/`*_SECRET` suffix, `*_CLIENT_ID`, or a bare `*_API` (case-insensitive). Results are written to `/dev/shm/tac_win_api_keys` (`chmod 600`, tmpfs — never hits disk). Cache TTL: 3600s, so a value rotated on the Windows side reaches the **next** shell. Force refresh with `oc-refresh-keys`.

For the OpenClaw gateway (systemd, not a shell child), `so()` reads the cache and injects keys via `systemctl --user set-environment` before starting the service — narrowed (2026-09-13) to only the vars the gateway resolves as SecretRefs (config + agent auth profiles), not the whole bridged set.

#### GitHub CLI credentials

`gh` prefers `GH_TOKEN`/`GITHUB_TOKEN` over any stored credential — "Setting this avoids being prompted to authenticate and takes precedence over previously stored credentials" (`gh help environment`). Measured 2026-09-23: with the token in the environment, `gh auth token --hostname github.com` returns it **without ever contacting `org.freedesktop.secrets`**; with the token absent, the same call activates the Secret Service, and where no default keyring exists that creates one **behind a password prompt**.

The bridged token already reaches bridged shells (`13-init.sh`) and the systemd user manager (`environment.d` at boot, `set-environment` at runtime). What it did not reach is a caller that inherits neither — an editor or agent that spawns `gh` with a controlled environment. That is how the 2026-09-23 10:52:57 prompt happened: the ChatGPT/Codex VS Code extension's GitHub-media path runs `gh auth token --hostname github.com`. Two things cover it now:

- **`~/.local/bin/gh`** — `bin/gh` in this repo, installed by `install.sh` like every other `bin/` file, and it precedes linuxbrew's `gh` on PATH. It resolves the real `gh` past itself, injects the bridged token **only** when the caller has neither variable (an explicit token is never overridden), and reports on stderr a bridge cache that is not mode 600 or carries no token. With no cache at all it runs `gh` unchanged and silently — the un-bridged case, where no decision was taken. The token is never printed and never written.
- **`oc-refresh-keys` states the surface it produced**: which of the three surfaces carry `GH_TOKEN`, and — only when the shim is *not* covering callers — whether `gh`'s `hosts.yml` holds a user with no plaintext `oauth_token`, because that is when the credential store matters. It reads files and the manager environment and never runs `gh`, so it cannot prompt.

  **Report lines must fit `UIWidth` (80).** `__tac_info` pads the label out to the full width and drops to a single space once `label + status` overflows, which silently unaligns the *whole* report — measured 2026-09-23, when two statuses of 150 and 122 characters did exactly that in Wayne's own output. Every status here therefore keeps the pair inside 79 columns, and the shadow line names only as many keys as fit before reporting a count; long detail lives in this section and `docs/openclaw.md`. That budget is **derived from the message actually built** (`__oc_fit_list`), never a hardcoded fixed cost: measured 2026-10-01, a longer status silently invalidated the constant and pushed the line to 108 characters while both budget tests still asserted the old number.

  Measured 2026-09-23 while answering "is the keyring still used?": the default collection (`Default keyring`) holds **zero items** and is unlocked, so `gh` has no stored credential to find — a token-less call activates `org.freedesktop.secrets` and then fails with `no oauth token found for github.com`. `gnome-keyring-daemon` (pid 52927) is still up because it owns `org.freedesktop.secrets` for anything else on the box that uses libsecret; the `gogcli` collection from April is separate.
- **`~/.local/bin/markdownlint`** — `bin/markdownlint` in this repo, installed by `install.sh` like every other `bin/` file, and it precedes linuxbrew's `markdownlint` on PATH. It **refuses a `--fix` under any config other than `~/.qwen/.markdownlint-fixable.jsonc`** (whitespace rules only) before anything is written, because markdownlint's fixers cannot tell prose that wrapped onto a marker from real structure: measured 2026-09-30, a full-config fix rewrote a quoted "+ …" to "- …" (MD004) and turned a wrapped "#144627/…" into a heading (MD018) — and the note still linted clean, so a green exit code was no evidence the text survived. Reporting is never restricted: without `--fix` everything passes through. `MARKDOWNLINT_ALLOW_FULL_FIX=1` is the stated escape. The **absolute path is covered too**: `~/.local/bin/markdownlint-guard-repair.sh` re-points `/home/linuxbrew/.linuxbrew/bin/markdownlint` at this shim (the real linter stays where it is, in `lib/node_modules/markdownlint-cli/`), so every caller gets the refusal — and an `npm update -g` restoring that symlink is exactly what the repair script's `--check` detects. A caller naming the `.js` file itself is the one remaining route, named rather than claimed closed.
- **It checks the shim every run** — that `~/.local/bin/gh` exists *and* that `command -v gh` still resolves to it. The protection is a symlink, so it can vanish (a fresh clone without `install.sh`, a tidy-up of `~/.local/bin`) and restore the fall-through silently; the refresh now says `MISSING` or `present but NOT first on PATH` in `$C_Warning` when that happens.
- **It names a shadowed key**: the Windows user environment is the **canonical source**, the bridge cache is this box's copy of it, and every other surface is **derived** — so the `environment.d` drop-in and the systemd **user-manager environment** (the one the Gateway itself inherits) are compared against that canonical value, and a disagreeing name is reported together with the surface it diverged on (`Key shadowing`). Which value a process gets depends on what it inherits, and nothing else compares them. Names are printed; values are compared and dropped, never printed. A surface that exists but cannot be **read** is named (`NOT COMPARED: …`) rather than treated as agreeing, because that is exactly where a divergence would hide. Nobody hand-edits a derived copy — the fix is always to re-derive it from the bridge.
- **`oc health` watches for the fall-through coming back** (`Token-less gh`): a journal scan for a `gh`-requested `org.freedesktop.secrets` activation — the one signature a caller that bypasses PATH leaves behind. The window is the **journal's**, not the query's: the scan asks for 7 days, but this box's user journal held only ~2.5 h on 2026-09-23 (5,221 entries, 54 MB) and the very 10:52:57 line had already rotated out by 13:30 — so the row says `in the retained journal` and never claims a window it cannot see. Reported, never counted as an issue, and deliberately absent from `--json`/`--plain`.

**Still not closable:** a caller invoking linuxbrew's `gh` by *absolute path* bypasses the shim, and nothing in this repo can prevent that — the only alternatives are a plaintext token in gh's own config, or making the real binary unreachable. That is exactly why the `oc health` row exists: a recurrence becomes visible even though it cannot be prevented.

#### Re-bridging after a boot

`/dev/shm` is tmpfs, so a reboot wipes the bridged credentials, and the user manager rebuilds its environment from the **static** `environment.d` drop-in alone — so every bridged name that drop-in does not carry is absent for anything the manager starts, the gateway included, until a human runs `oc refresh-keys`. `systemd/openclaw-refresh-keys.service` runs that same command once per boot (`ExecStart=%h/.local/bin/tac-exec oc refresh-keys`). It is **not enabled by `install.sh`** (nothing in this repo enables units), so it needs one explicit `systemctl --user enable openclaw-refresh-keys.service`; expect one gateway restart at boot when the manager environment changed, which is the refresh's own designed outcome.

### Gateway Lifecycle

| Command | What It Does |
|---|---|
| `so` | Start gateway — injects API keys into systemd, starts service, polls port 18789 |
| `xo` | Stop gateway only (use `oc restart` to restart from an AI agent context) |
| `oc-restart` | Native restart: `openclaw gateway restart` |
| `oc-health` | Deep probe: checks port 18789, calls `openclaw health --json` |
| `oc-refresh-keys` | Re-bridge Windows API keys + sync OC SecretRefs, then report the `gh` credential surface |

### Backup & Restore

`oc-backup` creates a ZIP of: `openclaw.json`, `auth.json`, `workspace/`, `agents/`, `models.conf`, `~/.bashrc` loader, `tactical-console.bashrc`, `~/.local/bin/oc-*`, systemd units. Saved to `~/.openclaw/backups/snapshot_YYYYMMDD_HHMMSS.zip`.

`oc-restore` prompts for confirmation, validates ZIP contents, supports `--dry-run`.

### Knowledge Graph (`oc g` / `kgraph`)

`oc g` launches the interactive graph viewer (Cytoscape.js, persisted to `~/.openclaw/kgraph.sqlite`).
The `kgraph` CLI exposes the full toolchain — install it globally:

```bash
uv tool install ./scripts          # from repo root
uv tool install openclaw-kgraph   # future: from PyPI
```

**CLI commands:** `--ast`, `--update`, `--watch`, `--report`, `--communities`,
`--god-nodes`, `--call-flow`, `--mcp`, `--confidence`, `--query`, `--path`,
`--explain`, `--pr-dashboard`, `--benchmark`, `--audit`, `--install-hook`.
See `docs/openclaw.md` for full reference.

Graph views: `overview` (default), `topics`, `files`, `semantic`, `raw`.
A React + AntV G6 dev frontend lives in `frontend-g6/` (Vite port 5173).

**Architecture:** All graph data flows through Pydantic models (`GraphNode`,
`GraphEdge`, `Graph`, `GraphBuilder`) defined in `scripts/kgraph/models.py`.
Edge endpoints are canonicalised to `source`/`target` (legacy `from`/`to`
auto-mapped). Concept aliases and classification data are externalised to
`config/concept-aliases.json`. The HTML viewer template lives in
`scripts/kgraph/templates/kgraph.html`.

### Key Paths

| Path | Purpose |
|---|---|
| `~/.openclaw/` | OpenClaw root (`$OC_ROOT`) |
| `~/.openclaw/workspace/` | Active workspace |
| `~/.openclaw/agents/` | Agent definitions |
| `~/.openclaw/backups/` | ZIP snapshots |
| `~/.openclaw/openclaw.json` | Global configuration |
| `~/.openclaw/logs/bash-errors.log` | ERR trap log |
| `/dev/shm/tac_win_api_keys` | Bridged API keys cache (chmod 600, tmpfs) |

---

## Maintenance Pipeline

Run `up` for the 20-step pipeline:

| Step | What It Does |
|---|---|
| 1. Internet Connectivity | Pings `github.com` |
| 2. Linux Update | `apt-get update` (24h cooldown), dry-run validation, then upgrade (7d cooldown) |
| 3. NPM Packages | `npm update -g` when global packages exist |
| 4. Cargo Crates | `cargo install-update -a` when `cargo-install-update` is available |
| 5. R Packages | Updates CRAN and Bioconductor packages |
| 6. OpenClaw Framework | Runs `openclaw doctor` (skipped if not installed) |
| 7-10. OpenClaw Plugins | Reports no path-installed plugins (Gigabrain/Lossless-Claw/OpenStinger retired) |
| 11. Python Venv | Updates outdated packages in the active venv |
| 12. Python Fleet | Scans installed `/usr/bin/python3.*` versions |
| 13. GPU Status | Queries `nvidia-smi` readiness (with cache race guard) |
| 14. Temp File Sanitation | Cleans known temp artifacts under `/tmp/openclaw` |
| 15. Disk Space Audit | Warns if any mount exceeds 90% |
| 16. Systemd Units | Verifies OpenClaw gateway user unit presence |
| 17. Stale Processes | Kills orphaned `llama-server` instances |
| 18. Docs Sync | Checks tracked repo facts for documentation drift (README, pytest.ini) |
| 19. Docker Prune | Runs `docker system prune` when Docker is installed |
| 20. NPM Cache Clean | Verifies/cleans npm cache (24h cooldown) |

### Cooldown System

Each network/package step has a cooldown in `~/.openclaw/maintenance_cooldowns.txt` (Unix timestamps). APT index: 24h; APT upgrade: 7d; most other network steps: 24h. `flock -x` prevents race conditions when `up` runs in parallel.

## Testing

The project uses two test frameworks: **BATS** (bash automated testing) for shell functions, and **pytest** for Python code. A bridge module (`tests/test_bats_bridge.py`) exposes each individual BATS `@test` block as a separate pytest test, giving a **unified test view** in VS Code's Python Test Explorer 4226 total tests: 2867 BATS + 1359 Python. A second bridge (`tests/test_bats_unittest.py`) runs the same suites under the standard library's `unittest` — one case per suite file — for an interpreter that has `bats` but no `pytest`. Both read the suite list from `tests/bats-suites.tsv`.

### Running Tests

| Command | What it runs | Est. time |
|---------|-------------|-----------|
| `unittest` | All BATS suites + Python tests (via `tools/run-tests.sh`) | 20-40 min |
| `unittest --fast` | Fast static-analysis BATS only (`tactical-console-fast.bats`) | ~2 min |
| `.venv/bin/python3 -m unittest discover -s tests -p 'test_bats_unittest.py'` | All BATS suites via the stdlib bridge — one case per suite file; 04 and 12 skipped | 20-40 min |
| `pytest tests/` | Python tests + the BATS bridge (add `--ignore=tests/test_bats_bridge.py` for Python only) | varies |
| `pytest tests/test_bats_bridge.py -k "test_tactical_console_fast"` | Single BATS file via bridge | ~2 min |
| `bats tests/tactical-console-fast.bats --timing` | Single BATS file directly | ~2 min |
| `.venv/bin/python3 -m mypy` | Type checks (mypy; config in `pyproject.toml`) | ~30s |
| `.venv/bin/pyright` | Type checks (pyright; config in `pyproject.toml`) | ~30s |
| VS Code Testing panel (flask icon) | pytest tree alone — click ► on any test | Varies |
| `tools/test-count.sh` | The accurate test count, with the BATS/Python split | ~1 s |

**Counting tests: use `tools/test-count.sh`, not the Testing view's headline number.** The view sums
every registered provider, and it used to sum two here: pytest plus `kherring.bats-test-runner`,
which listed each `.bats` file and each `@test` a *second* time beside the pytest bridge (measured
2026-11-05: the view read 4,3xx against a pytest collection of 2,577, and moved whenever either half
changed). That extension also finds `@test` with a regex, so it invents cases from `@test` text in
comments and `printf` strings. **It was removed from both boxes and from
`.vscode/extensions.json` on 2026-12-12**, so the view now lists pytest alone — and
`tools/test-count.sh` prints the panel's figure with the providers it sums, so neither headline is
mistaken for a count. pytest counts each test once, because the bridge makes every BATS case a
pytest item.

**Measured on the ASUS ProArt P16 at `d3c96b23` (2026-12-12)** — the same repo, the same tree, two
numbers, both correct for what they count:

```bash
.venv/bin/python3 -m pytest tests --collect-only -q   # 4011 collected
#   = 1470 non-bridge items + 2541 bridge items (the BATS population)
tools/test-count.sh                                   # 3600 = 2526 BATS + 1074 Python
```

The panel figure is **pytest's collection plus the BATS extension's own tree**, so 4011 is neither
pytest's count nor the repo's; `tools/test-count.sh` is the figure the docs gate and CI count. The two
must not be compared, and a panel total that moves by ~2,500 has gained or lost the extension, not tests.

**The testing stack differs per repo, deliberately — not per box.** Both boxes read the same
`.vscode/settings.json` (all three files are tracked), so anything that must differ between machines
belongs in the *machine* scope (`~/.vscode-server/data/Machine/settings.json`), never here:

| Repo | Interpreter manager | Testing providers |
|---|---|---|
| `ubuntu-console` | `python-envs.defaultEnvManager: ms-python.python:venv` | pytest (`python.testing.pytestEnabled`) — the BATS tree comes from `tests/test_bats_bridge.py`, one item per case |
| `investigator` | `python.useEnvironmentsExtension: false`, `python.venvPath` | pytest only |

So a contributor moving between the two sees different interpreter resolution and a different panel
total — by design. When changing this file, remember `python-envs.globalSearchPaths` is **`scope:
machine`** and its default already covers `.venv`: a `${workspaceFolder}` value placed there cannot
resolve, and was removed from this box's machine settings on 2026-12-12 (`# CE-VSCODE-SCOPE`).

**Per-box bootstrap — the venv is not tracked, so a NEW box has none.** Every command above
named `.venv/bin/python3`, and nothing in this repo created that venv: measured 2026-10-30 on
the arm64 box, which had no `.venv` at all, so `pytest` was absent, `tools/lint.sh`'s contract
guard refused to run without PyYAML, and the 13 kgraph AST cases failed because `tree-sitter`
was missing — all three are a missing venv, not a code defect. One line, once per box:

```bash
python3 -m venv .venv && .venv/bin/pip install -e 'scripts[all,dev]' pytest-subtests pyyaml
```

The dependency set is declared, not listed here: `scripts/pyproject.toml` carries `ast`
(tree-sitter + both grammars) and `dev` (pytest, pytest-timeout) as extras, and `pydantic`,
`networkx`, `numpy`, `scipy` as base dependencies. All of them have arm64 wheels, so the same
line works on either box — measured: 865 Python tests passed on aarch64 after it, where 13 had
failed before it.

### Test Bridge (`test_bats_bridge.py`)

Each `.bats` file is parsed at collection time to discover all `@test` blocks. One pytest test function is generated per block with a sanitized name (alphanumeric only). Results are cached per file, so one BATS invocation serves every case in that file.

Which invocation depends on what the session selected:

- **Whole file selected** (the normal full run, or `-m bats_full`): one `bats` process runs every case in the file. Each invocation pays a fixed cost — bats startup plus the file's `setup_file` — measured at ~8.8 s per spawn for `tactical-console.bats`, against ~1 s of real work per case. One process per case therefore spent nearly all of its time re-paying that cost: eight of its cases cost 69 s as eight filtered invocations versus 7.5 s as one whole-file invocation, and the full 389-case file takes ~11 min versus ~55 min bridged. `BATS_TEST_TIMEOUT` still bounds each case individually, so a hung case is reported as that case failing (`not ok N name in Xms # timeout after Ns`) and the rest of the file still reports.
- **Part of the file selected** (a single VS Code click, `-k`, `--deselect`): `bats --filter` runs only that case — running 389 cases because two were asked for would be slower, not faster, and an individual VS Code launch never falls back to the full suite.

The parser records each case's own runtime from bats' `--timing` output, which is what the duration tracker in `tests/conftest.py` reports for bridged tests (a cache hit has no meaningful wall clock of its own).

### Standard-library Bridge (`test_bats_unittest.py`)

The same suites also run with no pytest in the picture: `.venv/bin/python3 -m unittest discover -s tests -p 'test_bats_unittest.py'` (the row in the table above). One case is generated per suite FILE from `tests/bats-suites.tsv`, and each case runs its whole file in a single `bats` process — so a failure reports the file, its exit status, the failing cases from TAP and the run's last lines. Per-case granularity is deliberately left to the pytest bridge: a `bats` spawn per case costs ~8.8 s of fixed setup (measured above), and the alternative — reusing the bridge's whole-file cache — is the one piece of it that should not exist in two places.

`04-llama-cpp-inventory.bats` (live downloads; mutates the host) and `12-gpu-exclusivity.bats` (takes the CUDA card lock this box shares with the investigator) are skipped by default, each skip stating its reason; `TAC_UNITTEST_ALL=1` runs them. CI excludes the same two files for the same reasons. `pytest` does **not** collect that module (`collect_ignore` in `tests/conftest.py`): it would otherwise run every suite a second time, since the pytest bridge already covers each case individually.

### Key Infrastructure Files

- `tests/conftest.py` — BATS suite serialization lock (prevents parallel runs), VS Code discovery guard (`_is_vscode_discovery()`), stale lock cleanup, `collect_ignore` for the stdlib bridge
- `tests/bats-suites.tsv` — the canonical suite table (glob, pytest marker, per-case and whole-file timeout), read by both bridges
- `tests/_bats_suites.py` — the parser for that table; rejects a malformed row, a suite whose glob matches nothing, and one file matched by two rows
- `tests/test_bats_bridge.py` — Dynamic test generation, TAP output parser with diagnostic line capture, marker-based filtering (`-m bats_unit`, `bats_fast`, `bats_full`, `bats_integration`)
- `tests/test_bats_unittest.py` — stdlib `unittest` bridge: one generated case per suite file, each run whole
- `tests/test_bats_lock_fixture.py` — Tests for the lock fixture itself
- `tools/run-tests.sh` — CLI test runner invoked by `unittest` command

### Test Counts

Counts are enforced by `tools/docs-sync-check.sh`; the suite list and its per-case and whole-file timeouts come from `tests/bats-suites.tsv`, parsed by `tests/_bats_suites.py` and read by both bridges.

| Suite | File | Count | Per-case timeout | Whole-file timeout |
|-------|------|-------|------------------|--------------------|
| Full behavioural | `tactical-console.bats` | 402 | 900s | 2700s |
| Fast static analysis | `tactical-console-fast.bats` | 70 | 300s | 900s |
| Function availability | `tactical-console-function-availability.bats` | 2 | 60s | 300s |
| Unit | `tests/unit/*.bats` | 2220 | 300s | 1200s |
| Integration | `tests/integration/*.bats` | 173 | 300s | 1200s |
| Python | `tests/test_*.py` | 1359 | 1000s (`pytest.ini`) | — |
| **Total** | | **4226** | | |

**Run pytest from the virtualenv:** `.venv/bin/python3 -m pytest …`. Every pytest on this box is **9.1.1** (checked 2026-09-23, `pytest-timeout` 2.4.0 throughout) and CI pins those two versions. A bare `pytest` is safe here too: `~/.local/bin/pytest` is a **wrapper** that execs the *enclosing project's* `.venv/bin/pytest` (nearest ancestor wins, falling back to the investigator venv outside any project). It used to always exec the investigator venv, so a bare run in this directory used python 3.12.3 with the investigator's site-packages instead of this venv's python 3.14.3 — fixed 2026-09-23, though naming the interpreter remains the unambiguous form. The apt `python3-pytest` (7.4.4) was removed the same day, so the **system python3.12 has no pytest** (and PEP 668 blocks a pip replacement) — nothing here needs it, since CI, VS Code (`python.testing.pytestPath`) and these docs all resolve a virtualenv. `pytest.ini` carries `--strict-markers --strict-config` so a misspelled marker or ini key fails loudly instead of silently filtering nothing, and every marker the BATS bridge applies dynamically (`bats`, `bats_unit`, `bats_fast`, `bats_full`, `bats_integration`, `slow`) is registered there. There is deliberately no `bats_default`: each suite's marker now comes by name from `tests/bats-suites.tsv`, so a name the table gets wrong fails collection instead of quietly filing the suite under a marker no `-m` selection asks for. **Do not add `-n`/`pytest-xdist`**: `tests/conftest.py` serialises each BATS file with an `flock` so two suites never run one file at once, and parallelism fights that. A run that selects BATS suites also takes the box's `bin/heavy-job` lock at collection, so it never competes with an autotune or bench: `bin/heavy-job --status` names the holder, and the wait is bounded — `TAC_HEAVY_JOB_WAIT_S` (default 3600) before the session exits 3 without running anything. A **VS Code Testing panel** run queues for the same hour (Wayne, 2026-12-21, overruling the two-minute panel leash of 2026-12-07): a selection that exits without running any case is a skip, and the queue line names the runner, the holder and the bound on the first busy read, so the wait is visible in the panel's own log. `TAC_HEAVY_JOB_WAIT_S_PANEL` still tunes the panel bound alone, for an operator who deliberately wants a shorter leash. Wait for the lock rather than killing the run — the earlier behaviour, starting beside a heavy job, made suites 8-15x slower and reported failures that pass in isolation (measured 2026-11-04 at load average 181). Note also that the full run bridges all **2,536** BATS cases — the figure the counts table carries, not the 397 this line claimed until 2026-12-12 — so it takes tens of minutes, and one of them restarts the **live gateway**: prefer targeted files.

---

## Architecture & Developer Guide

### Module Architecture

The profile is a thin loader that sources 16 profile modules from `scripts/`. The order lives in one shared list (`scripts/_module-list.sh`, via `__tac_module_list`) that **both** `tactical-console.bashrc` and `env.sh` read, so the interactive and library loaders can never drift:

```bash
source "$_tac_module_dir/_module-list.sh"
mapfile -t _tac_expected_modules < <(__tac_module_list)
```

`09-openclaw.sh` and `11-llm-manager.sh` are thin loaders listed in that shared
list: each sources its `09a/c-f` / `11a-f` sub-modules in dependency order and
also carries load-time logic (the OpenClaw availability probe, the
`__LLAMA_DRIVE_MOUNTED` fallback). Listing the thin loaders (rather than their
sub-modules) means nothing is sourced twice. Module counts and line counts are
verified by `tools/docs-sync-check.sh` in CI — this table intentionally omits
line counts because they drift.

| Module | Purpose |
|---|---|
| `01-constants.sh` | All paths, ports, env vars. Single source of truth. `__TAC_OPENCLAW_OK` functional check. |
| `02-error-handling.sh` | ERR trap → `bash-errors.log` (exit codes ≥ 2; exit 1 filtered) |
| `03-design-tokens.sh` | ANSI colour constants (`readonly`, re-source safe) |
| `04-aliases.sh` | Short commands, VS Code wrappers, tactical shortcuts |
| `05-ui-engine.sh` | Box-drawing: `__tac_header`, `__fRow`, `__hRow`, `__strip_ansi`, `__threshold_color` |
| `06-hooks.sh` | `cd` override (venv auto-activate), prompt (PS1), `__test_port`, admin badge |
| `07-telemetry.sh` | CPU + dual GPU, NVIDIA detail, battery, git, disk, tokens, OC version, LLM slots |
| `08-maintenance.sh` | `up` (20 steps), `cl`, `get-ip`, `sysinfo`, `logtrim`, cooldown system with flock |
| `09-openclaw.sh` | Thin loader → sources `09a-f` sub-modules |
| `09a-oc-gateway.sh` | OpenClaw gateway: `so`, `xo`, `oc`, `oc-restart`, `ocstart`, `ocstop`, `oc-purge`, `ockeys`, `oc-refresh-keys` |
| `09b-gog.sh` | Google CLI (gog) detection and helpers |
| `09c-oc-core.sh` | Core `oc` wrappers: backup/restore, `oc-agent-use`, `oc-diag`, `oc-doctor-local`, `oc-failover`, `wacli` |
| `09d-oc-agents.sh` | Agent helpers: `oc-kgraph`, `owk`, `ologs`, `ocroot`, `lc`, `oc-update`, `oc-cron`, `oc-skills` |
| `09e-oc-health.sh` | Health suite: `oc-health`, `oc-plugins`, `oc-plugin-update`, `oc-tail`, `oc-channels`, `oc-sec` |
| `09f-oc-misc.sh` | Misc: `oc-stinger`, `oc-tui`, `oc-config`, `oc-docs`, `oc-usage`, `oc-local-llm`, `oc-sync-models`, `ocms`, `oc-browser`, `oc-nodes`, `oc-sandbox`, `oc-env`, `oc-cache-clear`, `oc-trust-sync`, `mem-index`, `oc-memory-search` |
| `10-deployment.sh` | `mkproj` (disk space check), `commit_deploy`, `commit_auto` |
| `11-llm-manager.sh` | Thin loader → sources `11a-f` sub-modules |
| `11a-llm-registry.sh` | Registry CRUD, sync, renumber |
| `11b-llm-autotune.sh` | Autotune infrastructure for optimal model parameters |
| `11c-llm-server.sh` | LLM server lifecycle, health, Python resolution |
| `11d-llm-gpu.sh` | GPU status, GGUF metadata, calculations |
| `11e-llm-model.sh` | Model management, streaming chat, burn, bench, explain |
| `11f-llm-runtime.sh` | Runtime helpers: `wake`, `model`, `serve`, `halt`, `mlogs`, `local_chat`, `chat-context` |
| `12-dashboard-help.sh` | `tactical_dashboard` (OpenClaw-aware), `tactical_help`, `bashrc_diagnose` |
| `13-init.sh` | `mkdir -p`, completions, WSL loopback check, bridge call, EXIT trap (chained) |
| `14-wsl-extras.sh` | WSL/X11 startup helpers, OpenClaw completions sourcing (guarded), vault env loading |
| `15-model-recommender.sh` | AI model recommendations by use case (`bc` fallback for integer math) |

**Utility scripts** (in `tools/`, not sourced as profile modules):

| Script | Purpose |
|---|---|
| `tools/capture-golden-fixtures.sh` | Snapshot selected command output for PowerShell parity checks |
| `tools/check-agent-use.sh` | Agent-usage regression check (CI via fixtures; live `/dev/shm` on demand) |
| `tools/check-contracts.sh` | Contract-drift guard: five subcommands — `state`, `modules`, `derived`, `continuity`, `swallows` (a bare run executes all of them) |
| `tools/check-repo-boundaries.sh` | Repo ownership boundary guard (CI) |
| `tools/clean-orphans.sh` | Kill orphaned bench/llama-server keeper processes (refuses while a bench/autotune is live) |
| `tools/count-ratchet.sh` | §18.3 count ratchet: fails when a migration-backlog count RISES (CI) |
| `tools/docs-sync-check.sh` | Docs drift guard: module count, loader version, test totals, per-directory breakdowns — in README and `pytest.ini` (CI) |
| `tools/import-windows-env.sh` | Import Windows user environment variables |
| `tools/lint.sh` | Static analysis: `bash -n` + shellcheck + Unicode safety, then the whole-repo guards above — including the CI verdict gate (`scripts/check_ci_status.py --fail`) |
| `tools/llm_outcome_cases.py` | Held-out correctness cases: scores a model `correct`/`incorrect`/`abstain`/`invalid` on right answers (the axis throughput and the format gate both lack) |
| `tools/llm_selection_report.py` | One comparison artefact: throughput + format codes + correctness TOGETHER, with the recommendation's own agreement score and an explicit quality-blind warning when nothing was measured |
| `tools/mirror-vault.sh` | Sync Obsidian vault to Windows |
| `tools/normalize-fixture.sh` | Normalise captured golden fixtures |
| `tools/run-tests.sh` | Pretty-printed BATS test runner |
| `tools/sync-openclaw-completion.sh` | Refresh OpenClaw bash completion word lists |

### Dependency Graph

```text
01-constants ──────────────────────────────────────────────────┐
02-error-handling    ← 01                                      │
03-design-tokens       (standalone)                            │
04-aliases           ← 01                                      │
05-ui-engine         ← 01, 03                                  │
06-hooks             ← 01, 03                                  │
07-telemetry         ← 01, 03, 05                              │
08-maintenance       ← 01, 03, 05, 07                          │
09-openclaw          ← 01, 03, 05, 06   (thin loader → 09a-f)  │
09b-gog              ← 01                                      │
10-deployment        ← 01, 03, 05, 06                          │
11-llm-manager       ← 01, 03, 05, 06   (thin loader → 11a-f)  │
12-dashboard-help    ← 01, 03, 05, 06, 07, 09, 11             │
13-init              ← all above                               │
14-wsl-extras        ← 01 (optional startup helpers) ──────────┘
15-model-recommender ← 01, 11
```

### Naming Conventions

| Pattern | Meaning | Examples |
|---|---|---|
| `__double_underscore` | Internal/private helper | `__test_port`, `__get_host_metrics`, `__strip_ansi` |
| `kebab-case` | User-facing command | `oc-health`, `get-ip`, `oc-backup` |
| Lowercase abbreviation | Tactical shortcut | `so`, `xo`, `cl`, `m`, `h` |

Never use PascalCase or camelCase for function names.

### Version System

`TACTICAL_PROFILE_VERSION` is auto-computed: `_TAC_LOADER_VERSION . sum(all module versions)`. Each module has a `# Module Version: N` comment that is incremented on any change. The loader is currently v13.

The banner is drawn *after* every module has loaded, so the header can carry that
final version. That ordering has a consequence: `clear` emits `ESC[3J`, which
erases the **scrollback** as well as the screen — so a notice printed during the
load could not be read even by scrolling up. Startup notices (13-init's
`loopback0`, `jq` and `oc-llm-sync` warnings, the loader's own short-module-count
report) are therefore held in a temp file and replayed **below** the banner. The
hold is at the fd level, so a notice added by any future module is held too; a
notice that cannot be held is reported after the banner rather than silently lost.

When the load itself is what failed, two variables turn the startup into a
readable one:

| variable | effect |
|---|---|
| `TAC_STARTUP_NO_CLEAR=1` | draws **nothing** — no `clear` (whose `ESC[3J` would erase the scrollback) and no header (four lines at the cursor, which push the load output off the top). The notices become the last thing on screen. |
| `TAC_STARTUP_LOG=<path>` | also writes the held output to that file and names it on the last line. Written even when the load printed nothing: an empty log is the evidence that the load was silent. |

Both are opt-in, so the default first-load appearance is unchanged. They matter
because anything printed by `wsl.exe` **before** bash starts lands on the same
screen, and a `clear` from the loader erases it — no bash-side change can bring
that text back, only decline to cover it.

### Telemetry Caching

All telemetry functions follow the same pattern to avoid blocking the UI:

```bash
function __get_METRIC() {
    local cache="$TAC_CACHE_DIR/tac_METRIC"
    __cache_fresh "$cache" TTL && { cat "$cache"; return; }
    # Launch background refresh (atomic write: .tmp → mv)
    ( compute_value > "${cache}.tmp" && mv "${cache}.tmp" "$cache" ) &>/dev/null &
    # Return stale data immediately
    [[ -f "$cache" ]] && cat "$cache" || echo "Querying..."
}
```

| Metric | TTL | Notes |
|---|---|---|
| Host metrics (CPU + iGPU + NVIDIA) | 10s | `typeperf.exe` (iGPU + dGPU engines) + `nvidia-smi` (compute fallback) |
| NVIDIA GPU detail | 10s | `nvidia-smi` takes ~1.2s cold |
| Battery | 120s | Changes slowly |
| Context used | 30s | Scans `agents/*/sessions/sessions.json` via `jq` |
| OC sessions | 60s | `openclaw sessions --all-agents --json` |
| OC version | 86400s | CLI version rarely changes |
| LLM slots | 5s | Async query to llama.cpp `/slots` |

### Security Measures

1. **LLM loopback binding** — `llama-server` binds to `127.0.0.1` only
2. **API key cache** — `chmod 600`, tmpfs (`/dev/shm`), never written to disk
3. **Commit guard** — `commit_auto` blocks non-localhost LLM URLs; verifies `llama-server` PID before sending diffs
4. **`oc-llm-sync.sh` integrity** — SHA256 verified before sourcing; run `oc-trust-sync` to record new hash
5. **ERR trap** — All failed commands (exit ≥ 2) logged with timestamps to `bash-errors.log`
6. **Bridge timeout** — `pwsh.exe` calls wrapped in `timeout 5`
7. **Variable name validation** — Bridge skips vars with non-`[A-Z0-9_]` characters

### Non-Interactive Access

`env.sh` sources the modules named in the shared list `scripts/_module-list.sh` (the same list the interactive loader reads, so the two can never drift), skipping `13-init.sh` (interactive side-effects); standalone executables like `18-lint.sh` are not listed, and utility scripts in `tools/` are never sourced. It is idempotent (`__TAC_ENV_LOADED` guard) and sets `TAC_LIBRARY_MODE=1`.

`bin/tac-exec` sources `env.sh` then runs `"$@"`, symlinked to `~/.local/bin/tac-exec`.

---

<!-- merged from docs/architecture.md on 2026-09-15 -->

#### Modular Architecture

The profile is split into a thin loader (`tactical-console.bashrc`, ~253 lines)
and 16 numbered profile modules under `scripts/`. Each module has a metadata block
documenting its dependencies and exports:

```bash
```

Both loaders read one **shared list** of module names (not a glob), guaranteeing
load order and keeping the interactive and library paths identical:

```bash

for _tac_mod in "${_tac_expected_modules[@]}"; do
    _tac_f="$_tac_module_dir/${_tac_mod}.sh"
    [[ -f "$_tac_f" ]] && source "$_tac_f"
done
unset _tac_mod _tac_expected_modules
```

`env.sh` iterates the same list and skips `13-init.sh`, whose side-effects are
interactive-only.

Numeric prefixes enforce the dependency chain — `01-constants.sh` loads first,
`15-model-recommender.sh` loads last. Utility scripts live in `tools/` and
`scripts/` (see tables below), are not profile modules, and are never sourced
by either loader.

> **Monolith backup:** The pre-modularisation single-file version
> (`tactical-console.bashrc.monolith`, 5,184 lines) has been removed from the
> repository. It is preserved in git history if needed for reference or
> rollback.

**Profile modules** (sourced in order by the loader — approximate `wc -l` line counts):

| Module | File | Lines | Purpose |
| --- | --- | --- | --- |
| §0 | `tactical-console.bashrc` | ~253 | Version, AI editor rules, architecture map, array-based module loader, missing module warning |
| §1 | `scripts/01-constants.sh` | ~459 | All paths, ports, env vars. Single source of truth. `__TAC_OPENCLAW_OK` functional check. |
| §2 | `scripts/02-error-handling.sh` | ~265 | ERR trap → `bash-errors.log` (exit codes ≥ 2, whitelisted commands excluded) |
| §3 | `scripts/03-design-tokens.sh` | ~38 | ANSI colour constants (`readonly`, re-source safe) |
| §4 | `scripts/04-aliases.sh` | ~462 | Short commands, VS Code wrappers, tactical shortcuts (`c`, `cls`, `le`, `lo` with PIPESTATUS) |
| §5 | `scripts/05-ui-engine.sh` | ~560 | Box-drawing primitives: `__tac_header`, `__fRow`, `__hRow`, `__strip_ansi`, `__threshold_color` |
| §6 | `scripts/06-hooks.sh` | ~177 | `cd` override (venv auto-activate), prompt (`PS1`), `__test_port`, admin badge |
| §7 | `scripts/07-telemetry.sh` | ~396 | Host metrics (CPU + dual GPU), NVIDIA detail, battery, git, disk, tokens, OC version, LLM slots — all background-cached via `__cache_fresh` with trap cleanup |
| §8 | `scripts/08-maintenance.sh` | ~1775 | `up` (20 steps), `cl`, `get-ip`, `sysinfo`, `logtrim`, `docs-sync`, cooldown system with `flock` |
| §9 | `scripts/09-openclaw.sh` (thin loader) | ~54 | Sources 09a–09f sub-modules in order |
| §9a | `scripts/09a-oc-gateway.sh` | ~724 | Gateway lifecycle: `so()`, start/stop/health, Tailscale cycling, API key bridge |
| §9b | `scripts/09b-gog.sh` | ~175 | Google CLI (`gog`) detection, setup helpers, and integration shims |
| §9c | `scripts/09c-oc-core.sh` | ~345 | Core dispatcher: `oc()`, `xo()`, shortcut commands |
| §9d | `scripts/09d-oc-agents.sh` | ~1159 | Agent management, API keys, secrets rotation |
| §9e | `scripts/09e-oc-health.sh` | ~1093 | Health checks, diagnostics, failover, utilities |
| §9f | `scripts/09f-oc-misc.sh` | ~608 | KGraph, stinger, backup/restore, mem-index |
| §10 | `scripts/10-deployment.sh` | ~479 | `mkproj` (disk space check), `deploy_sync`, `commit_deploy`, `commit_auto` (PID-verified, secret detection) |
| §11 | `scripts/11-llm-manager.sh` (thin loader) | ~42 | Sources 11a–11f sub-modules in order |
| §11a | `scripts/11a-llm-registry.sh` | ~267 | Registry CRUD: `__llm_registry_sync_state`, `__renumber_registry`, entry helpers |
| §11b | `scripts/11b-llm-autotune.sh` | ~723 | Autotune infrastructure: profile save, ctx estimation, blob upsert |
| §11c | `scripts/11c-llm-server.sh` | ~537 | Server lifecycle: start/stop, health checks, Python binary resolution |
| §11d | `scripts/11d-llm-gpu.sh` | ~1081 | GPU status, GGUF metadata parsing, calculations (`__calc_gpu_layers`, `__calc_ctx_size`) |
| §11e | `scripts/11e-llm-model.sh` | ~3277 | Model commands: scan, list, use (7 helpers), bench, download, archive, delete, doctor |
| §11f | `scripts/11f-llm-runtime.sh` | ~712 | Runtime: `serve`, `burn`, `local_chat`, SSE streaming, explain, `wtf_repl` |
| §12 | `scripts/12-dashboard-help.sh` | ~707 | `tactical_dashboard` (OpenClaw-aware), `tactical_help`, `bashrc_diagnose` (OpenClaw status) |
| §13 | `scripts/13-init.sh` | ~204 | `mkdir -p` (OpenClaw-aware), completions, loopback check, bridge call, exit trap (chained) |
| §14 | `scripts/14-wsl-extras.sh` | ~157 | WSL/X11 startup helpers, vault env loading |
| §15 | `scripts/15-model-recommender.sh` | ~198 | AI model recommendations by use case (`bc` fallback for integer math) |

**Utility scripts** (not profile modules — never sourced by the loader):

| File | Purpose |
| --- | --- |
| `scripts/autotune-model.sh` | Model autotune runner (standalone). |
| `scripts/run-autotune-batch.sh` | Batch autotune across multiple models. |
| `scripts/retune-band-chunk.sh` | Run one chunk of the threshold-band re-tune (suspends the CUDA lane, derives the row set from the registry). |
| `scripts/load-vault-env.sh` | Load vault environment variables (standalone). |
| `scripts/oc-update-enhanced.sh` | Enhanced OpenClaw update helper. |
| `scripts/spec-decode-bench.sh` | SPEC-DEC-003/006 per-prompt acceptance bench (standalone). |
| `scripts/spec_dec_crossover.sh` | SPEC-DEC-005 concurrency crossover measurement (standalone). |
| `scripts/prompt-sets.sh` | Shared SPEC-DEC-006 workload prompt sets (sourced by the benches). |
| `scripts/18-lint.sh` | Repo static-analysis wrapper — delegates to `tools/lint.sh`. |
| `tools/capture-golden-fixtures.sh` | Capture baseline command outputs for PowerShell parity checks. |
| `tools/check-agent-use.sh` | Agent-usage regression check (`$TAC_CACHE_DIR`; CI runs it via fixtures). |
| `tools/check-contracts.sh` | Enforce five declaration families: the cross-handler state contract, the `@depends`/load-order module graph, the derived command surface, command-contract continuity, and silent-swallow drift. CI guard. |
| `tools/check-repo-boundaries.sh` | Enforce the repo ownership boundary contract. CI guard. |
| `tools/clean-orphans.sh` | Kill orphaned bench/llama-server keeper processes. |
| `tools/count-ratchet.sh` | Fail when a docs/inspection.md §18.3 count rises. CI guard. |
| `tools/docs-sync-check.sh` | Verify README matches current repo facts (counts/version). CI guard. |
| `tools/import-windows-env.sh` | Standalone script to import Windows user environment variables. |
| `tools/lint.sh` | Static analysis: `bash -n` + shellcheck + Unicode safety, then the whole-repo guards (boundary, contracts, §18.3 ratchet, CI verdict). CI linter. |
| `tools/mirror-vault.sh` | Sync Obsidian vault from WSL to Windows. |
| `tools/normalize-fixture.sh` | Normalise captured golden fixtures (strip dynamic fields). |
| `tools/run-tests.sh` | Pretty-printed BATS test runner. |
| `tools/sync-openclaw-completion.sh` | Refresh the OpenClaw bash completion word lists. |

#### Repository Boundaries

This repository intentionally excludes investigator/pipeline implementation code.
If feedback references symbols like `pipeline/model_benchmark.py`,
`BenchmarkCase`, `BenchmarkResult`, or `_normalize_confidence_label`, treat that
as out-of-scope for this repo unless those files are explicitly introduced.

Use `tools/check-repo-boundaries.sh` to enforce this contract. The check scans
`scripts/`, `tools/`, `bin/`, and `tests/` for forbidden cross-repo symbols and
fails fast when boundaries are violated.

#### Dependency Graph

```text
01-constants.sh ────────────────────────────────────────────┐
02-error-handling.sh       ← 01                             │
03-design-tokens.sh        (standalone)                     │
04-aliases.sh              ← 01                             │
05-ui-engine.sh            ← 01, 03                         │
06-hooks.sh                ← 01, 03                         │
07-telemetry.sh            ← 01, 03, 05                     │
08-maintenance.sh          ← 01, 03, 05, 07                 │
09-openclaw.sh (thin)     ─┐                                │
  09a-oc-gateway.sh       ← 01, 03, 05, 06                 │
  09b-gog.sh              ← 01                             │
  09c-oc-core.sh          ← 09a                             │
  09d-oc-agents.sh        ← 09c                             │
  09e-oc-health.sh        ← 09c                             │
  09f-oc-misc.sh          ← 09c                             │
10-deployment.sh           ← 01, 03, 05                     │
11-llm-manager.sh (thin) ─┐                                │
  11a-llm-registry.sh     ← 01                              │
  11b-llm-autotune.sh     ← 11a                             │
  11c-llm-server.sh       ← 01, 11a                         │
  11d-llm-gpu.sh          ← 01, 03                          │
  11e-llm-model.sh        ← 11a, 11b, 11c, 11d             │
  11f-llm-runtime.sh      ← 11e                             │
12-dashboard-help.sh       ← 01, 03, 05, 07, 06, 09, 11    │
13-init.sh                 ← all above                      │
14-wsl-extras.sh           ← 01 (optional startup helpers) ─┘
15-model-recommender.sh    ← 01, 11
```

#### Naming Conventions

| --- | --- | --- |

**Never** use PascalCase or camelCase for function names.

#### Non-Interactive Access (`env.sh` + `tac-exec`)

The interactive guard in `tactical-console.bashrc` (`case $-`) prevents
non-interactive shells (exec environments, cron, AI agents) from loading the
profile. This is intentional — `sftp` and `rsync` must not trigger UI
side-effects. But AI agents and automation scripts need access to the ~100+
functions defined in the profile.

**`env.sh`** is a library loader that sources all 16 profile modules (01–15
plus `09b-gog`), bypassing the interactive guard and skipping `13-init.sh`
(which runs the banner, completions, the WSL loopback check, and EXIT traps)
and utility scripts in `tools/`. It reads the canonical load order from
`scripts/_module-list.sh` — the same list the interactive loader uses — so the
two module sets can never drift. It is idempotent (guarded by
`__TAC_ENV_LOADED`) and sets `TAC_LIBRARY_MODE=1` so functions can detect
non-interactive sourcing if needed.

**`bin/tac-exec`** sources `env.sh` then runs `"$@"`. It is symlinked to
`~/.local/bin/tac-exec` for PATH access.

```bash
tac-exec oc health
tac-exec model list
tac-exec so
tac-exec serve 4

```

Thin wrappers in `~/.local/bin/` (`so`, `xo`, `serve`, `oc-backup`, etc.)
delegate to `tac-exec` rather than re-implementing function logic. This
ensures all callers use the canonical function definitions with full error
handling, pre-flight checks, and UI formatting.

**Rule:** Never extract bash functions as standalone scripts. Always
delegate through `tac-exec`.

#### Cross-Cutting State

These variables are written in one section and read by another. They are the
coupling points that must be preserved during modularisation:

| Variable | Written By | Read By | Medium |
| --- | --- | --- | --- |
| `LAST_TPS` | `burn`, `__llm_stream` (§11) | `tactical_dashboard` (§12) | `/dev/shm/last_tps` |
| `__LAST_LLM_RESPONSE` | `__llm_chat_send` (§11) | `local_chat` (§11) | Shell variable |
| `ACTIVE_LLM_FILE` | `model use` (§11) | `oc-local-llm` (§9), dashboard (§12) | `/dev/shm/active_llm` |
| Host metrics cache | `tac_hostmetrics.sh` (external) | `__get_host_metrics` (§7), dashboard (§12) | `/dev/shm/tac_hostmetrics` |
| LLM slots cache | `__get_llm_slots` (§7) | `tactical_dashboard` (§12) | `/dev/shm/tac_llm_slots` |
| OC version cache | `__get_oc_version` (§7) | `tactical_dashboard` (§12) | `/dev/shm/tac_ocversion` |
| `VSCODE_BIN` | `__resolve_vscode_bin` (§1) | aliases (§4) | Shell variable + `/dev/shm/vscode_path` |
| `_TAC_ADMIN_BADGE` | hooks (§6) | `custom_prompt_command` (§6) | Shell variable |
| `CooldownDB` | constants (§1) | maintenance (§8) | `~/.openclaw/maintenance_cooldowns.txt` |
| `__TAC_HAS_BATTERY` | constants (§1) | `__get_battery` (§7) | Shell variable |
| `__TAC_INITIALIZED` | init (§13) | init (§13) | Shell variable |
| `__TAC_BG_PIDS` | `tactical_dashboard` (§12) | EXIT trap (§13) | Shell array (reset per render) |
| `_TAC_LOADER_VERSION` | `tactical-console.bashrc` (§0) | version computation (§0) | Shell variable |
| `TACTICAL_PROFILE_VERSION` | computed: `loader_ver.sum(module_versions)` | dashboard (§12), env info (§9) | Shell export |

This table is guarded, not just documented: `docs/contracts/state-contracts.yaml`
is the machine-checkable form of it (every producer, consumer and invalidator
edge, including the `/dev/shm` caches in this table), and `tools/check-contracts.sh`
enforces it from `tools/lint.sh` and CI. A producer that stops writing a symbol,
or a consumer that stops reading one, fails the gate instead of degrading silently.

#### Telemetry Caching Strategy

All telemetry functions follow the same pattern to avoid blocking the UI.
The shared helper `__cache_fresh <path> <ttl>` centralises the freshness
check:

```bash
__cache_fresh() {
    [[ -f "$1" ]] && (( $(date +%s) - $(stat -c %Y "$1") < $2 ))
}

    # 1. Return cached data if fresh
    if __cache_fresh "$cache" TTL; then
        cat "$cache"; return
    fi
    # 2. Launch background subshell to refresh
    (
        # ... compute new value ...
        echo "$value" > "${cache}.tmp" && mv "${cache}.tmp" "$cache"
    ) &>/dev/null &
    # 3. Return stale data (or placeholder) immediately
}
```

Cache TTLs per metric:

| Metric | TTL | Rationale |
| --- | --- | --- |
| Host Metrics (CPU + iGPU + NVIDIA) | 10s | iGPU from `typeperf.exe` 3D engine, NVIDIA dGPU from Windows engine counters with `nvidia-smi` compute fallback |
| GPU (NVIDIA detail) | 10s | nvidia-smi is slow (~1.2s) |
| OC Sessions | 60s | Uses `openclaw sessions --all-agents --json`; displays cache age |
| OC Version | 86400s (24h) | CLI version barely changes |
| LLM Slots | 5s | Async query to llama.cpp `/slots` endpoint |

All caches use **atomic writes** (`write .tmp` → `mv .tmp final`) to prevent
partial reads by concurrent dashboard renders.

#### Port Checking

`__test_port` uses `ss -tln "sport = :PORT"` to query the kernel socket
table. This returns in ~20ms and never hangs, unlike the previous
`/dev/tcp` approach which would block indefinitely on closed ports in WSL2
(no TCP RST sent for refused connections).

#### UI Engine

All box-drawing functions use `printf -v` for padding generation (zero
subshells). The `__strip_ansi` function is pure bash regex — no `sed`, no
forks — critical because it is called 20+ times per dashboard render.

Layout constants are derived from `UIWidth` (default 80):

- `__fRow` value column: `UIWidth - 20` characters
- `__hRow` description column: `UIWidth - 22` characters
- Values exceeding their column width are truncated with `...`

#### Error Handling

The ERR trap logs to `~/.openclaw/logs/bash-errors.log` with timestamps:

```text
2026-03-07 14:32:01 [EXIT 127] some_missing_command --flag
```

Exit code 1 is **filtered out** because `grep`, `test`, and `[[ ]]` return 1
for normal "not found" / "false" conditions. Only exit codes ≥ 2 are logged.

#### Security Measures

1. **LLM loopback binding** — `llama-server` binds to `127.0.0.1`, not `0.0.0.0`.
2. **API key cache** — `chmod 600` on tmpfs (`/dev/shm`). Never written to disk.
3. **Commit auto guard** — `commit_auto` blocks sending git diffs to non-localhost LLM URLs and verifies `llama-server` PID is actually running before sending.
4. **oc-llm-sync.sh integrity** — SHA256 hash is verified before sourcing. Mismatches skip the source and warn. Use `oc-trust-sync` to record a new trusted hash.
5. **ERR trap** — All failed commands (exit ≥ 2) are logged with timestamps.
6. **Bridge timeout** — `pwsh.exe` calls have a 5-second `timeout` to prevent hangs.
7. **Sudo guard** — WSL loopback repair uses `sudo -n` (non-interactive only).
8. **Variable name validation** — Bridge skips vars with non-`[a-zA-Z0-9_]` characters.

---

The profile was modularised in v3.0 (splitting a ~5,184-line monolith). The
pre-modularisation file was preserved as `tactical-console.bashrc.monolith`
but has since been removed from the repository (it remains in git history).

**Ordering rules:** `01-constants.sh` must load first (everything depends on
it). `13-init.sh` runs the interactive startup side-effects (banner request,
completions, WSL loopback check, EXIT traps); the canonical order in
`scripts/_module-list.sh` places it near the end, followed only by
`14-wsl-extras.sh` and `15-model-recommender.sh`. All other modules can be
reordered as long as their `@depends` are satisfied.

Each module's header declares its edges, and `tools/check-contracts.sh modules`
enforces both fields:

- `# @depends:` — **load order only**: these modules must be sourced first. Every
  target must resolve to a real loaded module (or the literal `none`), and a
  dependency that loads *after* the dependent, or that closes a cycle, fails the gate.
- `# @uses:` — **run-time collaborators**: functions this module *calls* rather than
  needs at source time. Optional (a module with none omits it); order-free, so a
  `@uses` cycle is legitimate — the §11 group is mutually recursive by design. A
  target must still resolve to a loaded module, may not be the module itself, and may
  not also appear in `@depends` (the two fields partition the edges).

The split exists because one field was carrying both relationships: twelve
`@depends` edges used to name a module that loads *later*, and the load-order claim
could not be checked honestly while that was true (see `.agents/decisions/` and
`docs/inspection.md` §9.4.1).

#### Benefits Realised

| Benefit | Detail |
| --- | --- |
| **Faster iteration** | Edit `11e-llm-model.sh` without scrolling past 500 lines of unrelated server or GPU code. |
| **Targeted testing** | `bash -n scripts/09a-oc-gateway.sh` checks only gateway functions. |
| **Selective loading** | On a server with no GPU, skip `11d-llm-gpu.sh`. On a headless box, skip `12-dashboard-help.sh`. |
| **Reduced merge conflicts** | Edits to OpenClaw and LLM code never touch the same file. |
| **Git blame clarity** | `git log scripts/09c-oc-core.sh` shows only core dispatcher changes. |
| **Easier onboarding** | A new developer reads one 200-line module instead of a 5,184-line monolith. |

#### Monolith Backup

The file `tactical-console.bashrc.monolith` was the last pre-split version of
the profile. It has been removed from the working tree but remains in git
history. To restore it for reference or emergency rollback:

```bash
git show HEAD~N:tactical-console.bashrc.monolith > tactical-console.bashrc.monolith
```

(Replace `N` with the number of commits since removal, or use the commit hash
where it was last present.)

#### Risks & Mitigations

| Risk | Mitigation |
| --- | --- |
| Source order bugs | Numeric prefixes enforce deterministic ordering. `bash -n` runs on every module in CI. |
| `readonly` collisions on re-source | Already guarded with `[[ -z "${C_Reset:-}" ]]`. |
| Missing module breaks shell | The loader warns if expected module count doesn't match; each `[[ -f ]]` guards gracefully. |
| Performance regression (many `source` calls) | 16 `source` calls add < 10ms total. Measured on this hardware. |
| Utility scripts accidentally sourced | Array-based loader (not glob) — only the 16 named profile modules are sourced. |

---

## Repository Layout

```text
~/github-wsl/ubuntu-console/
├── tactical-console.bashrc            # Thin loader + module sourcing loop
├── env.sh                             # Non-interactive library loader (all modules except 13-init.sh)
├── install.sh                         # Idempotent installer
├── dotfiles/
│   └── bashrc                         # Template for ~/.bashrc — tracked, rendered by install.sh
├── config/
│   ├── quant-guide.conf               # Quantization priority ratings (editable)
│   └── concept-aliases.json           # kgraph concept classification data
├── bin/
│   ├── _tac-bin-lib.sh                # Shared standalone-script helpers (log, _free_mib, _inv_gpu_lock_path)
│   ├── _tac-power-scheme.sh           # AlwaysOn-LLM power-scheme hold for measure/batch jobs (refcounted, restores previous)
│   ├── tac-exec                       # Bootstrap: source env.sh + exec "$@"
│   ├── tac_hostmetrics.sh             # Host CPU + iGPU + NVIDIA dGPU load/engines
│   ├── gh                             # GitHub CLI shim: bridged GH_TOKEN, no keyring fall-through
│   ├── llama-watchdog.sh              # Watchdog: auto-restart with -ngl 999, --prio 2
│   ├── llama-watchdog-guard.sh        # Supervision of the supervisor (GPU-flock holder)
│   ├── llama-gpu-clear.sh             # ExecStartPre: clear VRAM + kill crash orphans
│   ├── gpu-busy.sh                    # Proves the CUDA card is executing work, not just named
│   ├── gpu-passthrough-check.sh       # WSL2 CUDA passthrough verdict (context mint, two arms); resolves its probe through a symlink
│   ├── llama-cuda-server              # CUDA lane launcher (which build serves the card)
│   ├── llama-xe-server                # Xe lane launcher (fleet + embed)
│   ├── llama-cpu-server               # CPU tier launcher
│   ├── bench-timeout-runner.sh        # Bench subprocess runner with PID tracking + cleanup
│   ├── train-timeout-runner.sh        # Supervised, card-claiming training runner (UBC-GRPO-002)
│   ├── interview-benchmark.sh         # Rook interview: decode/prefill throughput per model
│   ├── oc-gpu-status                  # Thin wrapper → tac-exec gpu-status
│   ├── oc-model-status                # Thin wrapper → tac-exec ocms
│   ├── oc-model-switch                # Thin wrapper → tac-exec serve
│   ├── oc-quick-diag                  # Thin wrapper → tac-exec oc diag
│   ├── oc-wake                        # Thin wrapper → tac-exec wake
│   ├── qwen-guard-patch.sh            # Re-apply the daemon guard's read-only-git patch after an update
│   ├── qwen-guard-selfheal.sh         # Cron 17,47: re-apply those patches when an update reverts them
│   ├── qwen-memory-index-patch.sh     # Re-apply the local memory-index fix after a CLI/companion update
│   └── qwen-memory-style-patch.sh     # State the store's Markdown style in the CLI's auto-memory extractor
├── scripts/                           # Profile modules (01-15, 09a-f, 11a-f) + kgraph package
│   ├── 01-constants.sh                #   All paths, ports, env vars
│   ├── 02-error-handling.sh           #   ERR trap
│   ├── 03-design-tokens.sh            #   ANSI colour constants
│   ├── 04-aliases.sh                  #   Short commands, VS Code wrappers
│   ├── 05-ui-engine.sh                #   Box-drawing primitives
│   ├── 06-hooks.sh                    #   cd override, prompt, port test
│   ├── 07-telemetry.sh                #   CPU, GPU, battery, git, disk, tokens
│   ├── 08-maintenance.sh              #   up (20 steps), cl, get-ip, sysinfo
│   ├── 09-openclaw.sh                 #   Thin loader → 09a-f sub-modules
│   ├── 09a-oc-gateway.sh              #     Gateway: so, xo, oc, ockeys, oc-refresh-keys
│   ├── 09b-gog.sh                     #   Google CLI (gog) detection and helpers
│   ├── 09c-oc-core.sh                 #     Core: backup/restore, oc-agent-use, oc-failover
│   ├── 09d-oc-agents.sh               #     Agents: oc-kgraph, owk, oc-update, oc-cron
│   ├── 09e-oc-health.sh               #     Health: oc-health, oc-plugins, oc-sec
│   ├── 09f-oc-misc.sh                 #     Misc: oc-stinger, oc-env, oc-cache-clear, mem-index
│   ├── 10-deployment.sh               #   mkproj, git commit+push, deploy
│   ├── 11-llm-manager.sh              #   Thin loader → 11a-f sub-modules
│   ├── 11a-llm-registry.sh            #     Registry CRUD, sync, renumber
│   ├── 11b-llm-autotune.sh            #     Autotune infrastructure
│   ├── 11c-llm-server.sh              #     Server lifecycle, health
│   ├── 11d-llm-gpu.sh                 #     GPU status, GGUF metadata, calc
│   ├── 11e-llm-model.sh               #     Model mgmt, chat, burn, bench
│   ├── 11f-llm-runtime.sh             #     Runtime: wake, serve, halt, mlogs
│   ├── 12-dashboard-help.sh           #   Dashboard ('m') and Help ('h')
│   ├── 13-init.sh                     #   mkdir, completions, WSL loopback, exit trap
│   ├── 14-wsl-extras.sh               #   WSL/X11 helpers, completions, vault env
│   ├── 15-model-recommender.sh        #   AI model recommendations by use case
│   ├── _module-list.sh                #   Canonical module load order (shared by both loaders)
│   ├── _startup-env.sh                #   Shared startup env fragment (sourced by loader + env.sh)
│   ├── check_ci_status.py             #   CI verdict gate (card CI-WATCH-CONSOLE-001; run by tools/lint.sh)
│   ├── oc-restart-check.py            #   "Can WSL restart now?" — names what a restart would interrupt (`oc restart-check`)
│   ├── grpo-vram-probe.py             #   Measures the GRPO/QLoRA training VRAM budget (card UBC-GRPO-003)
│   ├── qwen-memory-index-check.py     #   Re-runnable witness: every ~/.qwen memory index, entries + broken links
│   ├── qwen-transcript-retention.sh   #   Age out unregistered chat + subagent transcripts (dry run by default)
│   └── kgraph/                        #   Knowledge graph Python package (27 modules)
│       ├── models.py                  #     GraphNode, GraphEdge, Graph, GraphBuilder
│       └── templates/kgraph.html      #     Cytoscape.js viewer template
├── tools/                             # Standalone utility scripts (not sourced)
│   ├── capture-golden-fixtures.sh     #   Snapshot command output for PowerShell parity checks
│   ├── check-agent-use.sh             #   Agent-usage regression check (CI via fixtures)
│   ├── check-contracts.sh             #   Contract-drift guard (5 subcommands)
│   ├── check-repo-boundaries.sh       #   Repo ownership boundary guard
│   ├── clean-orphans.sh               #   Kill orphaned bench/llama-server processes
│   ├── docs-sync-check.sh             #   Docs drift guard (counts in README and pytest.ini)
│   ├── import-windows-env.sh          #   Import Windows user environment variables
│   ├── lint.sh                        #   bash -n + shellcheck + Unicode safety
│   ├── mirror-vault.sh                #   Sync Obsidian vault to Windows
│   ├── normalize-fixture.sh           #   Normalise captured fixtures
│   ├── run-tests.sh                   #   BATS test runner
│   └── sync-openclaw-completion.sh    #   Refresh OpenClaw bash completions
├── docs/                              # Reference documentation
│   ├── AGENT-GUIDELINES.md            #   AI agent operating manual
│   ├── box-sensitive-code.md          #   The two-box standard: box table, dependency builds, per-box state, verification
│   ├── grpo-serving-path.md           #   Serving a trained artifact: the path, provenance, prompt contract (UBC-GRPO-004)
│   ├── grpo-supervision.md            #   Supervising a long training run, and how the console shows it (UBC-GRPO-002)
│   ├── grpo-training-env.md           #   Isolated training/rollout environments (UBC-GRPO-005) + their pins
│   ├── grpo-vram-budget.md            #   Measured GRPO training VRAM budget on the 4 GB card (UBC-GRPO-003)
│   ├── inspection.md                  #   Audit checklist
│   ├── llm.md                         #   Local LLM stack: registry, tuning, autotune, build
│   ├── llama-cpp-runtime-audit.md     #   Measured findings + evidence appendix
│   ├── openclaw.md                    #   OpenClaw integration guide
│   └── contracts/                     #   PowerShell translation contracts (YAML)
├── .agents/
│   └── pwsh-build-prompt.md           #   PowerShell translation strategy + AI build prompt
├── frontend-g6/                       # React + AntV G6 dev frontend (untracked; optional)
│   └── src/                           #   App.jsx, G6App.jsx, CytoscapeApp.jsx
├── tests/
│   ├── conftest.py                    # Pytest config — BATS lock serialization, VS Code discovery guard
│   ├── _paths.py                      # Shared sys.path bootstrap for kgraph imports
│   ├── _probe_paths.py                # Shared by-path loader for the hyphenated scripts/*.py probes
│   ├── _bats_suites.py                # Parser for the suite table below (rejects a malformed row)
│   ├── _kgraph_fixtures.py            # Shared kgraph test fixtures + scripts/ sys.path bootstrap
│   ├── bats-suites.tsv                # Canonical BATS suite table: glob, marker, per-case + whole-file timeouts
│   ├── tactical-console.bats          # BATS full suite (402 tests, ~5-15 min)
│   ├── tactical-console-fast.bats     # Fast subset (70 tests, ~2 min)
│   ├── tactical-console-function-availability.bats  # Function availability checks (2 tests)
│   ├── test_bats_bridge.py            # BATS→pytest bridge: exposes each @test as an individual pytest test
│   ├── test_bats_unittest.py          # BATS→unittest bridge: one generated case per suite file (pytest ignores it)
│   ├── test_bats_lock_fixture.py      # Tests for conftest lock fixture
│   ├── test_check_ci_status.py        # CI verdict gate tests (card CI-WATCH-CONSOLE-001)
│   ├── test_grpo_vram_probe.py        # VRAM-budget arithmetic tests (card UBC-GRPO-003)
│   ├── test_kgraph.py                 # Python tests for kgraph package (164 tests)
│   ├── test_kgraph_wiring.py          # kgraph wiring/orphan detection tests (13 tests)
│   ├── test_models.py                 # Pydantic model tests (55 tests)
│   ├── test_nas_bt_bridge.py          # NAS BLE bridge exception-narrowing tests (card 887c1d65)
│   ├── test_nas_collector_failures.py # NAS collector failure visibility (card b296c75c)
│   ├── test_llm_task_quality.py       # Deterministic legal/agentic autotune response-contract checks
│   ├── test_llm_outcome_cases.py      # Correctness-axis outcomes: correct / incorrect / abstain / invalid
│   ├── test_llm_selection_report.py   # Joined selection artefact: absent evidence never wins
│   ├── test_shell_command_scan.py     # shell-command-scan hook classifier tests (card 07a1516a)
│   ├── test_ast_extractor.py          # Tests for kgraph.ast_extractor
│   ├── test_benchmark.py              # Tests for kgraph.benchmark
│   ├── test_call_flow.py              # Tests for kgraph.call_flow
│   ├── test_cli.py                    # Tests for kgraph.cli
│   ├── test_graph_server.py           # Tests for kgraph.server
│   ├── test_kgraph_package.py         # kgraph entry point + library-must-not-print invariant
│   ├── test_life_index.py             # Tests for kgraph.life_index
│   ├── test_mcp_server.py             # Tests for kgraph.mcp_server
│   ├── test_memory_import.py          # Tests for kgraph.memory_import
│   ├── test_pr_dashboard.py           # Tests for kgraph.pr_dashboard
│   ├── test_projection.py             # Tests for kgraph.projection
│   ├── test_report.py                 # Tests for kgraph.report
│   ├── test_update.py                 # Tests for kgraph.update
│   ├── test_validate.py               # Tests for kgraph.validate
│   ├── unit/                          # BATS unit tests (2220 tests: 47+50+14+7+5+13+87+6+4+109+10+33+6+15+35+17+7+5+5+5+6+8+8+42+16+15+2+27+10+8+12+17+57+79+56+6+1+15+13+2+3+3+20+32+46+41+15+34+6+11+11+8+3+4+6+17+39+30+16+9+17+46+8+4+4+6+3+34+4+5+4+13+8+2+12+38+1+8+6+17+28+36+26+7+2+14+38+41+2+11+11+8+8+10+6+4+13+27+9+11+12+4+8+3+13+41+1+4+15+17+8+12+6+7+15+23+9+24+6+9+25+13+15+14+5+12+19+13+13+21+9+6+12+4+4+12))
│   └── integration/                   # BATS integration tests (173 tests: 14+52+10+64+3+30)
├── systemd/
    ├── system/                        #   SYSTEM scope: copied to /etc/systemd/system (root)
    │   └── tac-loopback0.service      #     127.0.0.2/8 on lo, at boot
    ├── openclaw-refresh-keys.service  #   Re-bridge credentials into the manager env, once per boot
    ├── llama-watchdog.service         #   Llama Server Health Watchdog
    ├── llama-watchdog.timer
    ├── llama-watchdog-guard.service   #   Re-arms the watchdog when nothing claims the GPU
    ├── llama-watchdog-guard.timer     #   Runs that guard every 5 minutes
    ├── llama-watchdog-guard.README.md #   Why the guard exists (not a unit)
    ├── llama-xe-minicpm5-1b-chat.service        # Xe, MiniCPM5-1B, chat (18081)
    ├── llama-xe-llama32-3b-chat.service         # Xe, Llama-3.2-3B, chat (18085)
    ├── llama-xe-embeddinggemma-embed.service    # Xe, embeddinggemma-300m, embed (18080)
    ├── llama-cuda-llama32-3b-chat.service       # CUDA, Llama-3.2-3B, chat (18083)
    └── llama-cuda-qwen35-4b-pipeline.service    # CUDA, Qwen3.5-4B, investigator pipeline (8081)
└── nas/
    └── butler/                        #   Versioned mirror of the NAS (butler) tooling (see below)
```

The Xe and CUDA lane units carry `ConditionArchitecture=x86-64`, so on an arm64
host systemd **skips** them rather than failing at `ExecStart`, and
`LLAMA_LANE_SPECS` narrows to the CPU lane so `model lanes` and the cache
sampler report only ports this host can serve.

### Symlink Map

| System Path | Source |
|---|---|
| `~/.bashrc` | Thin loader (not in repo — sources `tactical-console.bashrc`) |
| `~/.local/bin/<name>` | Every file in `bin/` — `tac-exec`, `tac_hostmetrics.sh`, `llama-watchdog.sh`, `bench-timeout-runner.sh`, `oc-*` wrappers — **symlinked**, except the four the card launchers and their helpers occupy (`llama-cuda-server`, `llama-xe-server`, `llama-gpu-clear.sh`, `gpu-busy.sh`), which are installed as one-line `exec` shims so the stable path stays real. `gh` is the one entry here that **shadows a third-party binary**: it precedes linuxbrew's `gh` on PATH and hands it the bridged token (see API Key Bridge) |
| `~/.local/bin/load-vault-env.sh` | `scripts/load-vault-env.sh` |
| `~/.local/bin/oc-update-enhanced.sh` | `scripts/oc-update-enhanced.sh` |
| `~/.local/bin/import-windows-env.sh` | `tools/import-windows-env.sh` — the Windows env bridge `load-vault-env.sh` execs, probed by absolute path from that installed copy |
| `~/.openclaw/workspace/scripts/oc-health-check.py` | `scripts/oc-health-check.py` — the "enhanced" checker `oc health` prefers; the probe reads that path specifically, so the file is linked there rather than left in the repo |
| `~/.config/systemd/user/<unit>` | Every file in `systemd/`, plus **relative** legacy-name symlinks (`llama-server.service` → `llama-xe-minicpm5-1b-chat.service`, …). Relative on purpose: an absolute alias makes systemd load a second unit for the same service. `install.sh` links and `daemon-reload`s but **never enables** — enabling any unit stays an explicit act, and `openclaw-refresh-keys.service` needs one `systemctl --user enable` |
| `/etc/systemd/system/<unit>` | Every file in `systemd/system/` — **copied**, not symlinked, then enabled by `install.sh` (its only `sudo` step). Copied because a root-owned unit pointing into a user's home is a boot-time dependency on that home being mounted and readable. Currently `tac-loopback0.service`, which adds `127.0.0.2/8` to `lo` at boot |

---

<!-- merged from docs/architecture.md §10 on 2026-09-15: its Directory Structure and Symlink Map duplicated this section and were dropped -->

### Setup on a New Machine

```bash
git clone https://github.com/waynegault/ubuntu-console.git ~/github-wsl/ubuntu-console
cd ~/github-wsl/ubuntu-console
./install.sh     # creates thin ~/.bashrc loader + symlinks
exec bash        # reload profile
```

`install.sh` also installs the system-scope units from `systemd/system/` into
`/etc/systemd/system` and enables them — its only privileged step. It uses
`sudo -n` (it never prompts), and with no passwordless sudo it skips that step
with the commands to run by hand, so an unprivileged install still completes.
`tac-loopback0.service` is what keeps `127.0.0.2/8` on `lo` after a restart (never an
interface named `loopback0` — WSL mirrored networking owns that name, and a dummy of it
breaks Windows↔WSL localhost forwarding); without it that repair is
on-demand only (`up`, `tac-exec __tac_fix_loopback`).

### Workflow

Use `oedit` to open the profile in VS Code. After saving changes, run
`reload` to apply. All edits go in `~/github-wsl/ubuntu-console/scripts/*.sh`
(or `tactical-console.bashrc` for version/loader changes) — never edit
`~/.bashrc` directly.

Commit and push:

```bash
cd ~/github-wsl/ubuntu-console
git add -A && git commit -m "description" && git push
```

end of file

## NAS (butler) mirror

`nas/butler/` is a **versioned mirror** of the shell / Python / conf / php tooling that runs on
the NAS — a WD **MyCloudEX2Ultra** at `192.168.33.20` (`ssh nas`, user `sshd`, key
`~/.ssh/jarvis_sshd_key`). It was copied from `/mnt/HD/HD_a2/butler/` on 2026-10-02 and verified
md5-identical for all 41 files, so the tooling has history and diffs instead of being
machine-local only. Credentials and state are deliberately **not** mirrored (`*.env`, `*token*`,
`secrets.json`, `myair-email-otp.txt`).

**Deploy model: nothing here is deployed automatically.** Changes are made on the NAS by hand and
the mirror is refreshed from it afterwards, so a file that differs between here and the NAS is
drift — and the crontab names the `scripts/` copy, so a fix applied to the `mi-scale/` copy alone
changes nothing. `nas/butler/README.md` carries the scope list, the not-copied list and the
measured drift.

**Gate coverage is partial, measured.** The §18.3 count ratchet reads the tracked `*.sh` (mirroring
them moved four counters and needed a deliberate re-baseline), and the swallow check scans
`nas/**/*.sh` — it is the one group walked recursively. `tools/lint.sh`'s whole-tree pass does
**not** reach `nas/` (it enumerates `scripts/`, `tools/`, `tools/qwen-hooks/` and `bin/`), so these
files are shellchecked only when staged. Extending that whole-tree scope is the follow-up. The
mirror's shell files also carry **no `# Module Version:` marker and no `AI INSTRUCTION` header by
design** (card `05509ef9`): `tools/check-module-versions.sh` checks only files that already carry
the marker, and the `AI INSTRUCTION` cross-script case covers `bin/*.sh` and `scripts/*.sh` — a
marker on a copy of NAS content would be a version nothing bumps, so the omission is the documented
convention, not drift.

## Dependencies

### System Requirements

| Component | Requirement |
|---|---|
| OS | Windows 11 Pro with WSL2 |
| WSL Distribution | Ubuntu 24.04 |
| Architecture | `x86_64` (AMD64) or `aarch64` (ARM64) — resolved by `tools/arch.sh`; anything else is refused by name |
| Shell | Bash 5.2+ |
| GPU | Optional. NVIDIA CUDA enables the CUDA lane (x86_64, or an arm64 box with a CUDA-capable GPU); Intel Xe/oneAPI is x86_64-only. Without either, the CPU lane serves |
| PowerShell | 7.4+ (`pwsh.exe` in WSL interop PATH) |

### Required Packages

| Package | Used By |
|---|---|
| `jq` | All LLM/SSE functions, token scanning |
| `curl` | LLM API calls, health checks, WAN IP |
| `ss` (iproute2) | `__test_port` port checking |
| `typeperf.exe` | Host CPU + iGPU telemetry (Windows built-in, via WSL interop) |
| `nvidia-smi` | CUDA GPU telemetry (WSL NVIDIA driver) — optional; the CPU lane does not need it |
| `git` | Deployment, commit, sec status |
| `rsync` | Deploy sync |
| `zip` / `unzip` | `oc-backup` / `oc-restore` |

### Optional Packages

| Package | Used By |
|---|---|
| `huggingface-cli` | `model download` |
| `cargo` + `install-update` | `up` step 3 |
| `npm` | `up` step 3 |
| `openclaw` CLI | All `oc-*` commands |

**Not required for LLM streaming:** Python (streaming is pure bash + curl + jq), Ruby, Docker.
**Required for `oc g` / kgraph tooling:** Python 3.12+, `pydantic>=2.0`, `networkx>=3.0` (declared in `scripts/pyproject.toml`).

---

<!-- merged from docs/architecture.md §9 -->

### What Is NOT Required

- **Python** — All LLM streaming is pure bash + curl + jq.
- **Ruby** — Never used.
- **Docker** — The gateway runs as a native systemd service.

---

## AI Agent Access (tac-exec)

All shell functions are accessible to AI agents and automation without an interactive shell:

```bash
# Any tac function via tac-exec
tac-exec model status
tac-exec model status --json
tac-exec so
tac-exec oc health
tac-exec gpu-status

# Or source directly
source ~/github-wsl/ubuntu-console/env.sh && oc backup
```

### JSON Output

```bash
tac-exec model status --json
# {"online":true,"port":8081,"active_num":"1",...}

tac-exec model list --json | jq '.models[] | select(.active==true) | .name'
```

### File Reading Mode

Commands that open VS Code for humans output content instead when `TAC_READ_MODE=1` or `--read` is used:

```bash
tac-exec --read llmconf    # Read models.conf
tac-exec --read mlogs      # Read last 100 lines of LLM log
tac-exec --read occonf     # Read openclaw.json
```

### Setup for AI Agents

```bash
# Ensure tac-exec is in the exec allowlist
echo '{"tac-exec": true}' >> ~/.openclaw/exec-approvals.json

# Optional: install the tactical-console OpenClaw skill
cp -r ~/github-wsl/ubuntu-console/skills/tactical-console ~/.openclaw/skills/
openclaw skills enable tactical-console
```

Full AI agent operating manual: [docs/AGENT-GUIDELINES.md](docs/AGENT-GUIDELINES.md)

---

## Troubleshooting

**Dashboard shows stale or missing data**
Run `oc-cache-clear` to wipe all `/dev/shm/tac_*` caches, then `m` again.

**`so` shows "CRASHED - CHECK LOGS"**
Run `le` for gateway errors. Most common cause: missing API keys — run `oc-refresh-keys` then `so` again.

**`ockeys` shows WSL ✗ for keys**
Run `oc-refresh-keys`. If still failing, verify `pwsh.exe` is accessible: `command -v pwsh.exe`.

**LLM shows OFFLINE**
Check `model status`. Start one with `model use 1`. If it fails to boot, check `cat /dev/shm/llama-server.log`. Run `wake` first to prevent GPU WDDM sleep.

**Dashboard takes > 1 second to render**
All telemetry refreshes run as `( ... ) &>/dev/null &`. If blocking, check that every background subshell includes `&>/dev/null` before `&`. The `typeperf.exe` call takes ~4s cold — it must use this pattern.

**`commit_auto` fails with "LLM URL is not localhost"**
`commit_auto` blocks non-local LLM endpoints as a security measure. Ensure `LOCAL_LLM_URL` is `http://127.0.0.1:8081/v1/chat/completions`.

**`oc-llm-sync.sh hash mismatch — skipped`**
File has been modified. Run `oc-trust-sync` to record the new hash as trusted.

**`up` shows everything as CACHED**
Delete `~/.openclaw/maintenance_cooldowns.txt` to force all steps to re-run.

**Shell starts slowly**
The shell start no longer waits on the Windows bridge: `__bridge_windows_api_keys --async` forks the refresh (09d v68, 2026-11-05), so the only cost is sourcing `/dev/shm/tac_win_api_keys`. Before that, the blocking call could hold a shell for up to 64 s (3 attempts x 20 s plus sleeps) — and because the cache is tmpfs, the first shell after a boot always paid it. The blocking path is still what the once-per-boot unit and `oc-refresh-keys` run, so a genuinely dead interop is reported there.

---

<!-- merged from docs/troubleshooting.md on 2026-09-15 -->

## Troubleshooting

Common issues and solutions — stale dashboard data, gateway crashes, API key
bridging, LLM offline, slow rendering, commit failures, sync hash mismatches,
cooldown issues, and slow shell startup.

### Dashboard shows stale or missing data

First render after clearing will show "Querying..." for some metrics while
background refreshes run.

### `so` shows "CRASHED - CHECK LOGS"

1. Run `le` to see gateway startup errors from journalctl.
2. Common cause: missing API keys. Run `oc-refresh-keys` then `so` again.
3. Check the systemd service: `systemctl --user status openclaw-gateway.service`

### `ockeys` shows WSL ✗ for keys

API keys are bridged from Windows but haven't been exported in this shell.
Run `oc-refresh-keys`. If still failing, check `pwsh.exe` is accessible:
`command -v pwsh.exe` should return a path.

### LLM shows OFFLINE

1. Check if a model is running: `model status`
2. Start one: `model use 1` (or any model number from `model list`)
3. If it fails to boot, check `cat /dev/shm/llama-server.log`
4. Run `wake` first to prevent GPU WDDM sleep issues.

### Dashboard takes > 1 second to render

All telemetry functions use background subshells with `&>/dev/null &` to
detach from the calling command substitution. If the dashboard blocks, check
that every `( ... ) &` background refresh includes `&>/dev/null` before `&`
— without it, the `$()` capture waits for the child's inherited pipe FD.
The `typeperf.exe` call in `tac_hostmetrics.sh` takes ~4s cold, so it relies
on this pattern to return stale data instantly while refreshing in the
background.

### `commit` fails with "LLM URL is not localhost"

The `commit_auto` function blocks sending git diffs to non-local LLM
endpoints as a security measure. Ensure `LOCAL_LLM_URL` points to
`http://127.0.0.1:8081/v1/chat/completions`. It also verifies the
`llama-server` process is actually running (PID check) before sending.

### `oc-llm-sync.sh hash mismatch — skipped`

The startup sequence verifies the SHA256 hash of `oc-llm-sync.sh` before
sourcing it. If the file has been modified, sourcing is skipped for safety.
Run `oc-trust-sync` to record the current file's hash as trusted.

### `up` shows everything as CACHED

Each maintenance step has a cooldown (APT index: 24h, APT upgrade and others:
7d). Wait for the cooldown to expire, or delete
`~/.openclaw/maintenance_cooldowns.txt` to force all steps to run.

### Shell starts slowly

The only operation at startup that could block on Windows is
`__bridge_windows_api_keys`, and since 09d v68 the shell calls it with `--async`:
it sources the cached keys and forks the refresh, so a shell never waits on
`pwsh.exe`. The blocking form (3 attempts, 20 s each) is what the once-per-boot
unit and `oc-refresh-keys` run, and the cache lasts 1 hour.

## CI Status

[![CI](.github/workflows/ci.yml)](.github/workflows/ci.yml)

- **Fast tests:** `bats tests/tactical-console-fast.bats` (70 tests)
- **Full tests:** `bats tests/tactical-console.bats` (402 BATS unit tests)
- **Unit suites (2045 tests in CI):** the exact set is the literal path list under "Run unit tests" in `.github/workflows/ci.yml`; nightly adds `05`–`08` and `12`. `04-llama-cpp-inventory` is excluded from both — it performs live downloads and mutates the host — and `12-gpu-exclusivity` is excluded from the CI job because it takes the CUDA card lock this box also lends to investigator's GPU pipelines. `38-heavy-job` moved from nightly to the CI list on 2026-11-21: while it was nightly-only, a push could break it without any CI red (37f6bee06 went CI-green while the nightly was red on the same commit).
- **Integration suites (173 tests overall):** both run `tests/integration/01`–`05` plus `e2e-bench-autotune` (the e2e suite re-runs its own regression subset, so it is the slow part of the gate).
- **Lint:** `tools/lint.sh` (bash -n + shellcheck + Unicode safety) with three modes — whole repo (default), `--staged` (staged `.sh`, used by the pre-commit hook) and `--files F...` (an explicit list, used by the BATS suites) — so the shellcheck flags live in exactly one place, and shellcheck runs `-x --source-path`, which lets the module-graph pass follow the modules by name so the SC1090/SC1091 class needs no suppression *there* — the loaders' own computed paths, the optional files they source, and the tests' run-time generated copies still carry one narrow directive each (item 17.1 of `docs/inspection.md` counts 20 such lines across 13 files as of 2026-09-18, down from 68; re-measure with that item's own command, and note a looser grep over-counts, because several module headers *document* a removed file-wide disable without carrying one). shellcheck itself is pinned to 0.11.0 via `tools/install-shellcheck.sh`, which CI runs so local and CI diagnostics cannot drift (0.9.0 reported SC2317 where 0.11.0 reports SC2329 for the same code). bats is pinned the same way: `tools/install-bats.sh` installs bats-core 1.11.1, and `tools/lint.sh` resolves it by version — because the `.bats` branch asks `bats --count` whether a suite parses, and apt's 1.10.0 accepts a malformed suite that 1.11.1 rejects, so without the pin the same tree lints clean or blocks on PATH order alone. The Python side is pinned the same way: CI installs `ruff==0.15.20`, because an unpinned `ruff` took a newer release whose rule set flagged code the venv's 0.15.20 passes — pinning the version, rather than disabling a rule, is what makes local and CI agree. `pyproject.toml` carries a `[tool.ruff]` config (`line-length = 120`, `target-version = "py314"`, plus `[tool.ruff.format]`) but keeps ruff's default rule set (`E4`/`E7`/`E9`/`F`), so `ruff check` still reports what it always did; a whole-repo `ruff format --check` is deliberately not a gate — formatting converges incrementally (format-on-save, pre-commit's `ruff-format` on the staged set, and the agent's post-edit hook).
- **Git hooks:** tracked in `tools/hooks/` (`pre-commit`, `post-commit`, `post-merge`) and activated by `git config core.hooksPath <repo>/tools/hooks`, which `install.sh` sets. They are tracked because `.git/hooks/` is not version-controlled — an inlined copy of the shellcheck loop there drifted from `tools/lint.sh` on 2026-09-15, when only one of the two copies of the flags was updated. The `pre-commit` hook additionally runs the `pre-commit` framework (`.pre-commit-config.yaml` — ruff lint/format plus file hygiene) over the staged set when `.venv/bin/pre-commit` is present, so Python quality fires at commit time alongside the shell/secret gates.
- **Docs sync:** `tools/docs-sync-check.sh` (docs drift guard — fails CI on stale module counts, versions, or test totals, wherever they are stated)
- **Nightly:** full suite runs nightly via `.github/workflows/nightly.yml` (scheduled + manual dispatch)

Run locally:

```bash
bats tests/tactical-console-fast.bats   # Quick feedback
bats tests/tactical-console.bats        # Full suite
bats tests/unit/*.bats                  # Unit tests
bats tests/integration/*.bats           # Integration tests
tools/lint.sh                           # Static analysis
```

<!-- end of file -->
