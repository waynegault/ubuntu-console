# shellcheck shell=bash
# ─── Module: 01-constants ───────────────────────────────────────────────────────
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# TACTICAL_PROFILE_VERSION auto-computes from the sum of all module versions.
# Module Version: 80
#   v79 (2026-12-23): meas_state vocabulary gains thermal-limited
#     (certified|indicative|thermal-limited|unacceptable): measured
#     under a sustained SW thermal clamp, saved with its share,
#     not comparable to a certified-unclamped figure.
#   v79 (2026-12-23): an unmeasurable model drive no longer kills a set -e
#     caller.  The df assignment below was unguarded, so under pipefail a
#     missing LLAMA_DRIVE_ROOT (the intel profile's /mnt/m read on the arm64
#     box / CI runner) made the assignment fail and set -e exited the sampler
#     silently, before the fallback the comment promises could run.  Guarded
#     with the same `|| var=""` idiom the nproc read uses.
#   v78 (2026-12-22): classified 7 silent swallows.
#   v77 (2026-12-20): merged parallel branches; both entries below.
#   v76 (2026-12-20): undeclared-tree fallback tries build/ before build-cuda/,
#     so a stale build-cuda tree cannot win over the Dell's declared-shape
#     build/ when no profile spoke; a declared LLAMA_BUILD_DIR still wins.
#   v76 (2026-12-20): the registry header gains spec_draft_sampling (53) —
#     the draft-sampling mode the spec sweep certified (greedy |
#     probabilistic; empty = never swept / ngram / no spec).  Appended at
#     the end so every existing column keeps its index; a 52-field row
#     pads at the end in every writer.  Only probabilistic emits a launch
#     flag (--spec-draft-sampling probabilistic); greedy is the binary's
#     default and emits nothing, so a greedy row launches unchanged on a
#     build without the flag.
#   v75 (2026-12-18): the registry header gains pack_sha256 (52) — the recorded
#     SHA-256 of a non-GGUF pack (today a .basalt container, backend=basalt in
#     col 15), empty for GGUF rows and for a pack whose hash was never taken.
#     Appended at the end so every existing column keeps its index; a 51-field
#     row pads at the end in every writer.  The hash is NOT taken on every scan
#     (33 GiB of I/O): scan records the known pack's known hash, carries a
#     previous row's hash, or computes one only under `model scan --hash-basalt`.
#   v74 (2026-12-16): LLM_SERVICE_PORT has NO literal default, because the production lane is a
#     fact of the BOX (asus 18091, dell 18081) and this line carried the Dell's.  Measured: with
#     the profile unmatched, `so` reported "Local LLM offline" against 18081 on this box, and that
#     false offline is what made the CPU-mask flip look like a missing model store.
#   v73 (2026-12-12): the build-version badge resolves LLAMA_SRC as `${LLAMA_SRC:-$LLAMA_ROOT}`
#     through a local, never exported.  v72's header said "it defaults to LLAMA_ROOT" but the
#     code read `$LLAMA_SRC` unguarded, and the intel-xe-cuda profile declares no LLAMA_SRC
#     (the checkout IS $HOME/llama.cpp there) — so under `set -u` EVERY script that sourced
#     this module died on `LLAMA_SRC: unbound variable`.  Measured 19:02: the autotune
#     wrapper refused before its first row, and the whole console shell path was dead.
#   v72 (2026-12-12): LLAMA_SRC names the CHECKOUT that `llm-build` pulls and compiles,
#     separately from LLAMA_ROOT (the tree's parent).  It defaults to LLAMA_ROOT, so a box
#     with the checkout in the tree's parent is unchanged; the arm64 box declares it in its
#     host profile because its checkout is ~/github-wsl/llama.cpp and its tree
#     ~/llama.cpp/build-cuda.  The build-version badge reads the same source.
#   v71 (2026-12-11): HF_HOME/HF_HUB_CACHE default to the model store, not ~/hf_cache,
#     so a bare hub call still lands inside it; the per-box profile keeps ownership of
#     the value.  Pairs with the <model>/<QUANT>/ download rule in tools/hf_local.py.
#   v70 (2026-12-09): the v68 history line loses its own `# Module Version:` marker, so
#     the module carries ONE anchored header.  The loader sums every anchored match, so
#     two headers read this module as 137 rather than 69 — a miscount, not formatting —
#     and tests/unit/11-module-versions.bats refuses the tree for it.
#   v69 (2026-12-08): under BATS, LLM_SCAN_WRITE_GUARD_SEC is forced to 0 beside the
#     LLM_STATE_DIR chokepoint — fixture *.gguf files are born with a fresh mtime, so
#     the host profile's in-flight window would skip the whole fixture store.  A suite
#     exercising the guard assigns the var after sourcing and still wins.
#   v68 (2026-12-08): __resolve_vscode_bin prefers the CLI of the editor that launched the
#     shell.  Positron is a VS Code fork with its own remote CLI named `positron`, but it
#     reports TERM_PROGRAM=vscode, so the old resolver — a hardcoded
#     `Microsoft VS Code/bin/code` then `type -P code` — sent `so` and every other editor
#     alias to VS Code from a Positron window.  Each server injects its own remote-cli
#     directory into PATH (this box's PATH `code` resolves into .vscode-server/…/remote-cli),
#     so `type -P positron` identifies a Positron window without hardcoding a build hash that
#     changes on every update.  The branch runs BEFORE the cache on purpose: the cache holds
#     one absolute path, so a value written in one editor would redirect the other's edits.
#   v67 (2026-12-07): the registry header gains engram (51) — the certified engram
#     (per-layer token-embedding) offload choice: "" = never swept (auto-detect at
#     launch), "on"/"off" = the sweep's verdict.  Before it, serve and autotune could
#     only agree by re-running detection, so a row whose certified tps was measured
#     with -ot per_layer_token_embd=CPU had no way to record that the OFF arm lost —
#     or won.  Appended at the end so every existing column keeps its index.
#   v66 (2026-12-04): the registry header gains gguf_ctx (8) — the window the model file
#     itself declares (<arch>.context_length), placed immediately left of ctx.  Before it,
#     a row sitting at 32768 because its GGUF declares 32768 was indistinguishable from one
#     the autotune stopped short of, so "low ctx" could not be read as the model's own limit.
#     Every field from ctx onward shifts by one (ctx 8 -> 9 … moe_placement 49 -> 50).
#   v65 (2026-11-25): the registry header gains moe_placement (49) — where a MoE row of
#     experts lives (empty = GPU-only, cpu-moe, cpu-moe:N, tensor, moe-cache:MiB[,share]).
#     Before it a host-offloaded row and a GPU-only row were stored identically, so a box
#     whose policy forbids offload could not tell "measured off-box" from "measured here".
#     RECORDED ONLY: nothing launches from it on this box, and moe-cache alone never means
#     experts are in host RAM.  The column is 49 because the header has 48 before it.
#   v64 (2026-11-24): v63's own documentation did not match its code, and CI caught it.
#     The v63 entry above says LLAMA_BUILD_DIR "is exported from
#     `${LLAMA_BUILD_DIR:-$LLAMA_ROOT/build}`", but the file only ever READ it
#     (`for _llama_tree in "$LLAMA_BUILD_DIR" …`).  On a box whose host profile exports
#     the variable that is invisible — which is every interactive shell here — and under
#     `set -u` with it unset it is a hard error: CI run 45437439560 failed two cases in
#     tests/unit/68-llm-lane-cache-sample.bats with
#     "line 351: LLAMA_BUILD_DIR: unbound variable" (8 passed, 2 failed; reproduced
#     locally with `env -u LLAMA_BUILD_DIR`, 10/10 after this change).  The documented
#     default is now applied and exported, so the declaration and the code agree, and the
#     `<tree>.prev-*` glob can no longer expand against the CURRENT DIRECTORY when the
#     variable is empty.
#   v63 (2026-11-24): the build paths derive from the tree `llm-build` WRITES, not from a
#     literal probe.  LLAMA_ROOT becomes overridable like every other path here (it was
#     assigned unconditionally, so an inherited LLAMA_ROOT was discarded on source);
#     LLAMA_BUILD_DIR is exported from `${LLAMA_BUILD_DIR:-$LLAMA_ROOT/build}` — the same
#     default 11e applies at its build site; LLAMA_SERVER_BIN prefers that tree; and
#     LLAMA_XE_SERVER_BIN derives from the profile's LLAMA_OPENCL_DIR.  Then the one window
#     that made a literal probe wrong: llm-build and bin/llm-rebuild-monthly.sh rename the
#     tree to <tree>.prev-<commit> for the 40-60 min compile, so a shell started then found
#     no build-cuda/, fell back to build/ (absent here) and computed "Native llama-server
#     binary not found" from an otherwise healthy box.  The moved-aside tree IS the serving
#     build, so it is named instead.  `<tree>.failed-*` is deliberately NOT: that is a tree
#     that did not build.  The "# Build:" line now names `llm-build`.
#   v62 (2026-11-23): LLM_DRAFT_ARCHS declares the architectures that are speculative
#     DRAFT HEADS rather than standalone chat models.  `__model_is_draft_head` matched the
#     BASENAME only, so NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-NVFP4-LiLiCorr.gguf (arch
#     `dflash`, 1.26 GiB) registered as a row and `--all-but-done` would have autotuned it
#     as a model that can never serve.  The ARCH is the reliable signal; declared once here
#     for the scan predicate, the sweep's row selection and the autotuner's refusal.
#   v61 (2026-11-23): under BATS, LLM_STATE_DIR no longer accepts the operator's inherited
#     value.  ${LLM_STATE_DIR:-…} TAKEs what the shell exports, so a suite that pinned
#     HOME/LLM_REGISTRY/LLAMA_MODEL_DIR still wrote the live store through the scan backup
#     (11e follows LLM_STATE_DIR): 28 fixture registries reached ~/models/.llm/backups on
#     11-20 and 11-22, from tests/integration/02-model-lifecycle.bats.  16 suites source
#     env.sh, so the fix is here at the derivation, not per suite.
#   v60 (2026-11-21): normalise __tac_model_store_ready to `function __tac_model_store_ready()`
#     so the module uses one function declaration style throughout (inspection 8.2.1).
#   v59 (2026-11-11): one canonical version line; the historical entries below
#     are changelog only, so the loader sums this file once (inspection 13.4.3).
#   v58 (2026-11-10): TACTICAL_REPO_ROOT verifies that the directory exists before keeping
#     an inherited environment variable; falls back to resolving relative to BASH_SOURCE.
#   v57 (2026-11-10): TAC_PYTHON resolves .venv/bin/python3 first before .venv/bin/python.
#   v56 (2026-11-10): LLM_MODELSHELL_PID_DIR — one declaration for the directory the
#     `model use` wrapper writes its PID file into.  11e (writer) and 11d (stale-lock
#     reaper) each carried the `/tmp/llm-modelshell…` literal, so a test could not
#     sandbox it and had to SKIP whenever the operator had a live model session.
#   v55 (2026-11-09): the registry header gains gpu_carve (48) — the GPU carve the row was
#     MEASURED under, in MiB as `nvidia-smi --query-gpu=memory.total` reports it.  Wayne,
#     2026-11-08: "A tps figure must name its GPU carve."  Rows certified at 24 GiB and rows
#     certified at 32 GiB sat side by side with nothing in either saying which pool the number
#     came from, and the same model re-tuned at a smaller carve had replaced a better figure
#     invisibly.  Written only by the autotune's profile_save (like meas_* and llama_build);
#     scan/sync emit it empty.  It is REPLACED with each save, not kept as history: a tps is
#     replaced by the re-measurement, so a carve describing the old measurement would lie
#     about the new one (llama_build_prev exists because a build is an identity, a carve is
#     the condition of the measurement beside it).
#   v54 (2026-11-09): LLM_IDLE_PID_FILE names the idle-release monitor's pid file,
#     beside ACTIVE_LLM_FILE.  `model use N --idle-timeout S` starts that monitor and
#     `model stop` stops it, so the path is shared state and lives with the other
#     /dev/shm lane state rather than inside one module.
#   v53 (2026-11-07): the registry header gains llama_build (46) and llama_build_prev (47) —
#     the BUILD IDENTITY card 8d144104 requires (Wayne, 2026-11-04: "Bench rows should carry
#     build identity").  Col 46 is the string the MEASURING binary reports; col 47 keeps the
#     build a re-bench under a different one replaced.  Width is derived from this header
#     everywhere, so rows pad to it on their next write.
#   v52 (2026-11-05): LLM_PORT, ACTIVE_LLM_FILE, LLM_LOG_FILE and LLM_TPS_CACHE become
#   overridable (`${VAR:-default}`), like their neighbours.  Assigned unconditionally, they
#   discarded every caller's value on source: tests/unit/25 exports a free LLM_PORT, then
#   _load_console re-sourced this file, so the witness probed the REAL 8081 - where this
#   box's CPU lane listens - and __llm_server_stop added that live lane to its kill set.
#   Four cases went red on the box and in CI; the same trap awaited suites 07/31/56.
#   v50 (2026-11-02): LLAMA_LANE_KEEP_UNITS is declared and exported beside
#   LLAMA_LANE_SPECS.  The always-on embedding lane must survive a VRAM drain; without a
#   named keep-list every declared lane is a candidate, and the alternative was a unit-name
#   substring test — the name heuristic this module exists to remove.
#   v49 (2026-11-01): LLAMA_SERVER_BIN names the CUDA tree that EXISTS.  It was pinned
#   to $LLAMA_ROOT/build, which this box no longer has (measured 2026-11-01: build/
#   absent, build-cuda/ serving), so every consumer without LLAMA_CUDA_SERVER_BIN set
#   — bin/llama-cuda-server's own fallback, autotune, the spec-dec crossover,
#   cache-ram-probe — resolved to a path with no binary and only environments loading
#   the host profile could serve the card.
#   v48 (2026-11-01): the registry and tool state are decoupled.  LLM_STATE_DIR
#   (default ~/.llm) is the tool-state home — default-model pointer, bench TSVs,
#   autotune logs, backups — and LLM_REGISTRY / LLM_DEFAULT_FILE now derive from it.
#   A host profile may move the tool state beside the model store (asus:
#   ~/models/.llm) and point the registry at the active models themselves (asus:
#   ~/models/active/models.conf).  Both stay overridable knobs, so a fixture still
#   pins its own registry.
#   v46 (2026-10-30): the model store's SHAPE is a host-profile fact.  The dirs may be
#   declared by the profile (a flat store, not <root>/active), and readiness is tested
#   the way the store exists: `mountpoint` for a bind mount, existence for a plain
#   directory — the old unconditional mountpoint test refused a legitimate store.
#   v45 (2026-10-29): per-box values move to a HOST PROFILE.  This file now reads
#   its lane table, model-drive default, GPU/CPU/fit tuning, per-lane cache budget,
#   VRAM fallback, quant guide, production-lane port and hardware labels from
#   tools/host-profile.sh + config/hosts.d/<id>.conf instead of declaring this
#   box's values as universal.  On `intel-xe-cuda` every value is unchanged; on a
#   host with no matching profile the generic defaults apply and a one-line notice
#   says so.  The HOSTTYPE narrowings of v43/v44 are subsumed: lane membership and
#   the Xe environment are profile facts now, not architecture guesses.
#   v44 (2026-10-28): the lane table is narrowed by architecture.  The five-lane
#   table stays canonical for this x86_64 box (tests/unit/23 pins it), but the Xe
#   and CUDA units now carry ConditionArchitecture=x86-64, so on any other host
#   systemd skips them — and the reporters (`model lanes`, the cache sampler) must
#   not present those ports as broken lanes.
#   v43 (2026-10-28): two defaults stop assuming this box's hardware.
#   LLAMA_CPU_THREADS is 6 capped by nproc (a 4-core arm64 WSL VM was told to run
#   six threads), and it now honours an explicit override instead of overwriting
#   it; PYOPENCL_CTX is exported only where an Intel render node exists (the Xe
#   env on a host with no Xe described a platform that was not there).
#   v42 (2026-10-26): LLAMA_LANE_SPECS follows the second Xe lane's rename to
#   llama-xe-llama32-3b-chat.service.  The old name still claimed Qwen2.5-3B after
#   the 2026-10-02 bake-off put Llama-3.2-3B on the lane, so `model lanes` was
#   reporting a model it does not serve; the table and tests/unit/23 pin the name
#   to the unit file, and both moved together.
#   v41 (2026-10-23): OC_AGENTS no longer clobbers a caller's isolation override.  It was an
#   unconditional `export OC_AGENTS="$OC_ROOT/agents"`, so `OC_AGENTS=/tmp/fixture; source env.sh`
#   silently re-pointed the variable at the LIVE tree — and a probe's own cleanup line then ran
#   `rm -rf "$OC_AGENTS"` against it: 579 deletes across all 14 lanes on 2026-10-23 (~/.openclaw
#   agents tree, 303 tracked files, restored from git — T-JARVIS-018).  A sandbox set before a
#   `source` was not a sandbox.  A pre-set value is now honoured and flagged in OC_AGENTS_SANDBOXED;
#   OC_AGENTS_CANONICAL always holds the real root so no caller has to guess which one it is holding.
#   Trade-off, deliberate: the library no longer guarantees OC_AGENTS is canonical — read
#   OC_AGENTS_CANONICAL where that matters.  Pinned by tests/unit/70-agents-root-override.bats.
#   v40 (2026-10-22): __tac_probe_ok's atomic cache replace no longer ends in a bare
#   swallow.  A failed rename only costs a RE-PROBE (the caller still gets `rc`), so the
#   failure stays non-fatal — but the temp file is now removed instead of being left in
#   /dev/shm to accumulate once per shell start, and the replace is an explicit `if` so an
#   unchecked non-zero status cannot abort a BATS case under errexit.
#   v35 (2026-10-21): WSL GPU library resolution moves here from ~/.bashrc.  The two
#   exports added there on 2026-10-19 (after the Windows driver reinstall) turned the
#   loader gate red: ~/.bashrc must stay a thin loader.  PATH and LD_LIBRARY_PATH now
#   prepend /usr/lib/wsl/lib only when that directory exists, deduplicated on re-source.
#   v34 (2026-10-20): __tac_ppid_is_init() recognises the system init by IDENTITY, not by
#   pid 1.  On this WSL box the reparenting target is the relayed /init at pid 18459 (argv
#   "/init", comm "Relay(18460)"), so the keeper reaper's bare `ppid == 1` test missed every
#   keeper orphaned after a bench — 27 `sleep 3600` processes survived a 27-row sweep.
#   v33 (2026-10-20): meas_state documents its THIRD value, `unacceptable` - the terminal state
#   bin/autotune-resume.sh writes when a row fails the drift gate INDICATIVE_CAP times.  The
#   header comment named only certified|indicative, so the contract every writer pads from
#   described two of the three states the registry can carry.
#   v32 (2026-10-18): LLM_REGISTRY_HEADER gains ctx_policy (45) — the recorded verdict of the
#   observed-input-profile check (scripts/check-ctx-profile.sh, CTXBUDGET-003).  Certification
#   stays MAX-CTX (the highest window that holds LLM_MIN_TPS; v6 semantics, D1(a)/D2(b)); the
#   column records only whether that window over/under/fits the investigator's observed prompt
#   profile, and profile-missing means no profile was measured — never a silent pass.
#   v31 (2026-10-15): LLAMA_REPEAT_PENALTY / LLAMA_REPEAT_LAST_N declare the anti-repetition
#   sampler a NEW registry row is seeded with (`model scan`, columns 38/39); as with
#   LLAMA_BATCH_SIZE and its neighbours, the fallback value lives at the use site.
#   v30 (2026-10-15): TAC_CACHE_DIR accepts an explicit override while retaining /dev/shm
#   as its default. This lets isolated tests and callers direct source-time capability
#   probes into a private cache instead of writing to the host-wide tmpfs.
#   v29 (2026-10-12): LLM_REGISTRY_HEADER gains five MEASUREMENT columns (40-44) so a
#   certified tps carries HOW it was measured: meas_load, meas_n, meas_spread_pct,
#   meas_drift_pct, meas_state (certified|indicative|unacceptable).  Header-first: every writer pads
#   to ncols from THIS line, so scan/sync emit them empty and only the autotune's
#   __llm_autotune_profile_save writes them.  (Autotune/bench revision, item 2b.)
#   v28 (2026-10-09): TAC_STATE_DIR — a PERSISTENT home for the small state markers that
#   must outlive a reboot. The NAS mirror marker (tac_win_api_keys.nas_hash) lived under
#   TAC_CACHE_DIR, i.e. /dev/shm — a tmpfs — so every restart wiped it and `oc status` then
#   reported the mirror "behind" until the next export (and a timer re-uploaded an unchanged
#   set once per boot). A marker is state, not cache; the two notions now have two variables.
#   v25 (2026-10-02): LLM_REGISTRY_HEADER — the ONE definition of the registry
#   column set, consumed by every writer (11a sync_state + __renumber_registry,
#   11b profile_save + remap, 11e scan).  Card e0579318: the remap kept emitting a
#   32-column header after the schema reached 39 columns.
# =======================================================================
# ==============================================================================
# 0. USER-CONFIGURABLE PATHS (Customize these for your environment)
# ==============================================================================
# These paths can be overridden by setting environment variables in ~/.bashrc
# BEFORE sourcing tactical-console.bashrc, or by editing the defaults below.
#
# WSL Windows Drive Mounts (WSL2 default is /mnt/<drive_letter>)
#   - LLAMA_DRIVE_ROOT: Mount point for model storage drive (default: /mnt/m)
#   - WINDOWS_USER_ROOT: Windows user home directory (default: /mnt/c/Users/$USER)
#
# To override, add to ~/.bashrc before sourcing tactical-console.bashrc:
#   export LLAMA_DRIVE_ROOT="/mnt/n"  # Use different drive
#   export WINDOWS_USER_ROOT="/mnt/c/Users/yourname"
# =======================================================================
# ---- Host profile (WHICH box this is) ----
# The per-machine half of the console: model drive, GPU/CPU tuning, quant policy,
# resident lanes and labels.  Resolved once, here, because every module below reads
# these values.  A host with no profile keeps the generic defaults and is told so
# once (tools/host-profile.sh); nothing here aborts a shell over it.
if [[ -z "${TACTICAL_REPO_ROOT:-}" || ! -d "$TACTICAL_REPO_ROOT" ]]; then
    # Assigned, then exported: `export X="$(…)"` masks the substitution's status (SC2155),
    # so a failed cd would export an empty root as if it had worked.
    TACTICAL_REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    export TACTICAL_REPO_ROOT
fi
# shellcheck source=/dev/null
source "$TACTICAL_REPO_ROOT/tools/host-profile.sh"
# Never aborts: no matching profile is announced once inside the applier and leaves
# TAC_HOST_PROFILE=generic, so the generic defaults below still define the shell.
tac_host_profile_apply
export TAC_HOST_PROFILE TAC_HOST_PROFILE_MATCHED TAC_HOST_ARCH TAC_HOST_CUDA \
       TAC_HOST_RENDER_NODE TAC_HOST_GPU_LABEL TAC_HOST_IGPU_LABEL

# ---- WSL Windows Drive Configuration ----
# Model storage drive (change if your models are on a different drive)
export LLAMA_DRIVE_ROOT="${LLAMA_DRIVE_ROOT:-/mnt/m}"
# Windows user directory (for cross-path lookups like VS Code, API keys)
export WINDOWS_USER_ROOT="${WINDOWS_USER_ROOT:-/mnt/c/Users}"

# ==============================================================================
# 1. GLOBAL CONSTANTS (ALL PATHS / PORTS DEFINED HERE)
# ==============================================================================
# @modular-section: constants
# @depends: none
# @depended-on-by: aliases (§3), design-tokens (§4), ui-engine (§5), hooks (§6),
#   telemetry (§7), maintenance (§8), openclaw (§9), deployment (§10),
#   llm-manager (§11), dashboard (§12), init (§13)
# @exports: AI_STORAGE_ROOT, TACTICAL_REPO_ROOT,
#   OC_ROOT, OPENCLAW_ROOT, OC_WORKSPACE, OC_AGENTS, OC_LOGS, OC_BACKUPS,
#   CooldownDB, ErrorLogPath, OC_TMP_LOG, LLAMA_ROOT,
#   LLAMA_MODEL_DIR, LLAMA_DRIVE_ROOT, LLAMA_ARCHIVE_DIR, LLAMA_SERVER_BIN,
#   LLM_REGISTRY, ACTIVE_LLM_FILE, QUANT_GUIDE,
#   LLM_LOG_FILE, LLM_TPS_CACHE, TAC_CACHE_DIR, VENV_DIR, UIWidth, LAST_TPS,
#   LLM_PORT, OC_PORT, LOCAL_LLM_URL, __TAC_HAS_BATTERY, __resolve_vscode_bin,
#   VSCODE_BIN, WSL_NVIDIA_SMI, PATH, HISTCONTROL, WINDOWS_USER_ROOT,
#   PYOPENCL_CTX (OCL_ICD_VENDORS deliberately unset - see below)

# ---- Storage Roots ----
export AI_STORAGE_ROOT="$HOME"
# TACTICAL_REPO_ROOT is resolved above, before the host profile is sourced.

# ---- OpenClaw ----
export OC_ROOT="$AI_STORAGE_ROOT/.openclaw"
# DEPRECATION: OPENCLAW_ROOT is the old name. OC_ROOT is canonical.
# If no external scripts reference OPENCLAW_ROOT, this line can be removed.
# Used by: oc-env display (§9).
export OPENCLAW_ROOT="$OC_ROOT"
export OC_WORKSPACE="$OC_ROOT/workspace"
# A caller may PIN the agent root for isolation (a probe, a fixture, a test).  This line used to be an
# unconditional export, so a sandbox set before `source env.sh` was silently re-pointed at the live
# tree — see the v41 note above.  Honour the pin, and keep the canonical path in its own variable.
export OC_AGENTS_CANONICAL="$OC_ROOT/agents"
if [[ -n "${OC_AGENTS:-}" && "${OC_AGENTS%/}" != "$OC_AGENTS_CANONICAL" ]]; then
    export OC_AGENTS_SANDBOXED=1
else
    export OC_AGENTS="$OC_AGENTS_CANONICAL"
    unset OC_AGENTS_SANDBOXED
fi
export OC_LOGS="$OC_ROOT/logs"
export OC_BACKUPS="$OC_ROOT/backups"
export CooldownDB="$OC_ROOT/maintenance_cooldowns.txt"
export ErrorLogPath="$OC_LOGS/bash-errors.log"
export OC_TMP_LOG="/tmp/openclaw/openclaw.log"

# ---- LLM / llama.cpp ----
# Upstream: https://github.com/ggml-org/llama.cpp
# Build:    llm-build            (scripts/11e-llm-model.sh) — checkout, CUDA cmake, tree
#           The recipe this comment used to carry (`cmake -B build -DGGML_CUDA=ON`) named
#           a tree no launcher reads on either box; the live path is llm-build, which reads
#           the arch from the driver, takes LLAMA_BUILD_DIR from the host profile, and
#           builds llama-server plus llama-tokenize/llama-cli/llama-bench.
export LLAMA_ROOT="${LLAMA_ROOT:-$AI_STORAGE_ROOT/llama.cpp}"
# The CHECKOUT to pull and build from.  A box may keep it away from the tree's parent:
# the arm64 box clones under ~/github-wsl/llama.cpp while its served tree is
# ~/llama.cpp/build-cuda, with no checkout under ~/llama.cpp at all.  That box declares
# LLAMA_SRC in its host profile.  It is NOT defaulted here: a value exported at source time
# freezes the LLAMA_ROOT of that moment, so a caller that points LLAMA_ROOT elsewhere would
# silently keep building the old checkout.  `llm-build` resolves LLAMA_SRC live, which makes
# "unset" mean "the same tree as LLAMA_ROOT".
# LLAMA_DRIVE_ROOT is user-configurable at the top of this file.
# A HOST PROFILE may name the store's directories directly, because a store is not
# necessarily <root>/active on every box (measured 2026-10-30: the arm64 box keeps a
# flat ~/models).  Set here only when the profile did not declare them.
export LLAMA_MODEL_DIR="${LLAMA_MODEL_DIR:-$LLAMA_DRIVE_ROOT/active}"
export LLAMA_ARCHIVE_DIR="${LLAMA_ARCHIVE_DIR:-$LLAMA_DRIVE_ROOT/archive}"
export LLM_SERVER_PYTHON_BIN="${LLM_SERVER_PYTHON_BIN:-python3}"
# TAC_PYTHON: project .venv Python when available, else system python3.
# All inline Python calls in scripts/ and bin/ should use this.
if [[ -x "$TACTICAL_REPO_ROOT/.venv/bin/python3" ]]; then
    export TAC_PYTHON="$TACTICAL_REPO_ROOT/.venv/bin/python3"
elif [[ -x "$TACTICAL_REPO_ROOT/.venv/bin/python" ]]; then
    export TAC_PYTHON="$TACTICAL_REPO_ROOT/.venv/bin/python"
else
    export TAC_PYTHON="python3"
fi
# Llama backends are identified by ARTEFACT (/proc/PID/exe), not by a command-line
# pattern — see __llm_proc_is_server in scripts/11c-llm-server.sh.  The old
# LLM_SERVER_PROC_PATTERN knob was removed on 2026-09-15 with that move: a cmdline
# pattern matches any process that merely MENTIONS it (one such match stopped a
# healthy CUDA lane), and the card launchers `exec` the build binary, so the
# command line no longer names the lane or the card at all.
# LLM_SERVER_MODULE is still the module the python backend runs under, and the exe
# check consults it for an interpreter exe only.
export LLM_SERVER_MODULE="${LLM_SERVER_MODULE:-llama_cpp.server}"
export LLAMA_CPP_PYTHON_VERSION="${LLAMA_CPP_PYTHON_VERSION:-0.3.23}"
# Quantization priority guide — a HOST PROFILE fact.  The ratings describe one
# card's VRAM, so another box must not inherit them and auto-archive quants that
# fit it.  An EMPTY value means "this host has no guide" (the readers test -f, so
# nothing is rated); only a host with no profile at all gets this box's file as a
# generic default.
if [[ -z "${QUANT_GUIDE:-}" && "${TAC_HOST_PROFILE_MATCHED:-0}" != "1" ]]
then
    QUANT_GUIDE="$TACTICAL_REPO_ROOT/config/quant-guide.conf"
fi
export QUANT_GUIDE
# Detect drive size at startup; falls back to 200 GB if df unavailable.
# WARNING: If the drive is not mounted, all capacity calculations will use
# the 200GB fallback, which may over- or under-estimate available space.
# Readiness is a PROFILE fact: this box's store is a bind mount, so an absent mount
# is the failure to catch; another box's is a plain directory, where `mountpoint` is
# the wrong question and "does it exist" is the right one.  The test exists to stop
# model writes landing on the WSL rootfs when the data drive did not come up.
#
# __tac_model_store_ready <path> <is_mount 0|1> — is the store usable?
# Returns only 0 (ready) or 1 (not ready): `mountpoint` exits 32 for "not a
# mountpoint", and leaking that as a third code makes every arithmetic caller wrong.
function __tac_model_store_ready() {
    local _path="${1:-}" _is_mount="${2:-1}"
    [[ -n "$_path" ]] || return 1
    if [[ "$_is_mount" == "1" ]]
    then
        # swallow-ok: mountpoint's own message is noise here; its status is the answer
        mountpoint -q "$_path" 2>/dev/null || return 1
    else
        [[ -d "$_path" ]] || return 1
    fi
    return 0
}
_tac_store_is_mount="${TAC_HOST_PROFILE_MODEL_STORE_IS_MOUNT:-1}"
if [[ "$_tac_store_is_mount" == "1" ]]
then
    _tac_store_check="$LLAMA_DRIVE_ROOT"    # the MOUNT is the root itself
else
    _tac_store_check="$LLAMA_MODEL_DIR"     # a plain dir is ready when it exists
fi
__LLAMA_DRIVE_MOUNTED=0
if __tac_model_store_ready "$_tac_store_check" "$_tac_store_is_mount"
then
    __LLAMA_DRIVE_MOUNTED=1
fi
unset _tac_store_is_mount _tac_store_check
# 200 GB assumed-size fallback, declared here (before first use) so the magic
# number lives in exactly one place; re-source-guarded like the block below.
if [[ -z "${LLAMA_DRIVE_FALLBACK_BYTES+x}" ]]; then
    declare -ri LLAMA_DRIVE_FALLBACK_BYTES=$((200 * 1024 * 1024 * 1024))
fi
# swallow-ok: an unmeasurable df leaves LLAMA_DRIVE_SIZE empty, and the fallback block below supplies LLAMA_DRIVE_FALLBACK_BYTES
LLAMA_DRIVE_SIZE=$(df -B1 --output=size "$LLAMA_DRIVE_ROOT" 2>/dev/null | awk 'NR==2{print $1+0}') \
    || LLAMA_DRIVE_SIZE=""
if [[ -z "$LLAMA_DRIVE_SIZE" || "$LLAMA_DRIVE_SIZE" == "0" ]]
then
    LLAMA_DRIVE_SIZE=$LLAMA_DRIVE_FALLBACK_BYTES
fi
export LLAMA_DRIVE_SIZE
# The CUDA tree has been named both build/ (the unified tree the 2026-09 runtime
# audit measured) and build-cuda/ (how this box builds it now).  Name the tree
# that EXISTS: measured 2026-11-01, build/ held nothing while build-cuda/ served
# the card, so every consumer without LLAMA_CUDA_SERVER_BIN set — autotune, the
# spec-dec crossover, cache-ram-probe — pointed at a path with no binary in it.
#
# The FIRST candidate is the tree llm-build writes, not a literal: the host profile
# declares LLAMA_BUILD_DIR (build-cuda/ here, unset => build/ on the x86 box), and a
# build path that disagrees with the builder is how a 40-60 min rebuild landed in a tree
# no launcher reads.  Exported under the same default 11e applies at its build site, so
# a child shell and the builder name the same tree.
# A profile that declares no build tree leaves this UNSET, and `set -u` then turns every
# reference below into a hard error — measured 2026-11-24 in CI, where two cases in
# tests/unit/68-llm-lane-cache-sample.bats died on `line 351: LLAMA_BUILD_DIR: unbound
# variable`, while every interactive shell on this box had it exported by the profile.
# The default v63 documents above is applied here so the declaration and the code agree:
# unset => $LLAMA_ROOT/build, which is also the last literal candidate below.
LLAMA_BUILD_DIR="${LLAMA_BUILD_DIR:-$LLAMA_ROOT/build}"
export LLAMA_BUILD_DIR
_LLAMA_CUDA_TREE=""
for _llama_tree in "$LLAMA_BUILD_DIR" "$LLAMA_ROOT/build" "$LLAMA_ROOT/build-cuda"; do
    [[ -x "$_llama_tree/bin/llama-server" ]] && { _LLAMA_CUDA_TREE="$_llama_tree"; break; }
done
if [[ -z "$_LLAMA_CUDA_TREE" ]]; then
    # A glob that matches nothing yields its own pattern, which `-x` then rejects — so
    # asking "is any .prev tree here?" needs no `ls` and swallows no error.  The list is
    # sorted, so the highest commit suffix wins: the newest tree that was serving.
    for _llama_prev in "$LLAMA_BUILD_DIR".prev-* "$LLAMA_ROOT/build".prev-* "$LLAMA_ROOT/build-cuda".prev-*; do
        [[ -x "$_llama_prev/bin/llama-server" ]] && _LLAMA_CUDA_TREE="$_llama_prev"
    done
fi
# No command substitution in this export: a `$(...)` there masks the exit status, and the
# value is built in a plain variable first so shellcheck's SC2155 stays clear.
_llama_tree_bin=""
if [[ -n "$_LLAMA_CUDA_TREE" ]]
then
    _llama_tree_bin="$_LLAMA_CUDA_TREE/bin/llama-server"
else
    # Nothing built anywhere: name the checkout's default tree anyway, so the consumer's
    # "binary not found" (11e:1781 refuses a launch on this value) names a tree under
    # LLAMA_ROOT rather than an empty string.
    _llama_tree_bin="$LLAMA_ROOT/build/bin/llama-server"
fi
export LLAMA_SERVER_BIN="$_llama_tree_bin"
unset _LLAMA_CUDA_TREE _llama_tree _llama_prev _llama_tree_bin
# The launcher builds.  This is the single place that answers "which build serves
# which card": bin/llama-cuda-server, bin/llama-xe-server and bin/llama-cpu-server
# read these, and their own fallbacks name this file.  CUDA derives from
# LLAMA_SERVER_BIN so there is one source for it; the Xe tree derives from the
# profile's LLAMA_OPENCL_DIR, which is the tree llm-build configures and the launcher
# resolves (it agreed with the old literal only because both spell build-opencl).
# The CPU tree is CPU-only and is kept OUTSIDE build/ and build-cuda*/ deliberately —
# bin/llama-gpu-clear.sh reaps GPU servers by executable path, so a CPU tier built
# there would be killed by the next bench or autotune drain.  Nothing builds it
# automatically: docs/llm.md "Building the CPU tier" is the recipe.
export LLAMA_CUDA_SERVER_BIN="${LLAMA_CUDA_SERVER_BIN:-$LLAMA_SERVER_BIN}"
export LLAMA_XE_SERVER_BIN="${LLAMA_XE_SERVER_BIN:-${LLAMA_OPENCL_DIR:-$LLAMA_ROOT/build-opencl}/bin/llama-server}"
export LLAMA_CPU_SERVER_BIN="${LLAMA_CPU_SERVER_BIN:-$LLAMA_ROOT/build-cpu/bin/llama-server}"
export LLAMA_BUILD_VERSION
# The badge reads the CHECKOUT, and an unset LLAMA_SRC means "the same tree as
# LLAMA_ROOT" (the v72 contract, and `llm-build` resolves it the same way).  Reading
# `$LLAMA_SRC` directly made that contract a crash instead: the intel-xe-cuda profile
# deliberately declares no LLAMA_SRC because the checkout IS $HOME/llama.cpp here, so
# under `set -u` every script that sources this module died at line 459 with
# `LLAMA_SRC: unbound variable` — measured 2026-12-12 19:02, the autotune wrapper
# refusing before its first row.  The effective path is resolved locally and never
# exported, so nothing freezes a caller's LLAMA_ROOT.
_llama_src_eff="${LLAMA_SRC:-$LLAMA_ROOT}"
if [[ -d "$_llama_src_eff" ]]; then
    # swallow-ok: a checkout git cannot read reports the documented "unknown" badge value
    LLAMA_BUILD_VERSION=$(git -C "$_llama_src_eff" rev-parse --short HEAD 2>/dev/null || echo "unknown")
else
    LLAMA_BUILD_VERSION="unknown"
fi
unset _llama_src_eff

# ---- LLM Registry (models.conf) Schema ----
# Format: pipe-delimited fields, one model per line
#   #|name|file|size_gb|quant_cache|arch|gpu_layers|gguf_ctx|ctx|threads|batch|ubatch|
#   parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram
#
# Field descriptions:
#   #            - Unique model number (used for 'model use <num>')
#   name         - Human-readable model name
#   file         - GGUF filename
#   size_gb      - File size with suffix (e.g., "2.5G")
#   quant_cache  - Quantization + cache type-k (e.g., "Q4_K_M/q8_0")
#   arch         - Model architecture (e.g., qwen2, llama, phi3)
#   gpu_layers   - Layers to offload to GPU (999=max, 0=CPU-only)
#   gguf_ctx     - The window the model FILE declares (<arch>.context_length in its GGUF
#                  header) — the autotune probe's MAX ceiling.  A row whose ctx equals this
#                  is at the model's own limit; a lower ctx is an autotune result with
#                  headroom left.  Empty means the header did not yield one.
#   ctx          - Context window size
#   threads      - CPU threads for inference
#   batch        - Batch size
#   ubatch       - Micro-batch size
#   parallel     - Parallel slots
#   fit_target_mb- Native server fit target margin in MiB
#   backend      - Runtime backend (native / python)
#   mmap_mode    - Per-model mmap policy (auto|on|off)
#   flash_attn   - Flash attention (on|off)
#   tps          - Last measured tokens/sec
#   autotuned    - yes/no autotune completed flag
#   is_default   - yes/no default model selector
#   in_vram      - yes/no currently active-in-VRAM selector
#
# Example:
#   1|Phi-4-mini|phi-4-mini.Q4_K_M.gguf|2.5G|Q4_K_M/q8_0|phi3|999|4096|12|1024|256|1|1024|native|auto|on|45.2|yes|no|no
#
# Used by: model scan/use/stop/bench, llama-watchdog.sh, dashboard
# Registry on local ext4 to avoid 9P atomic-mv corruption on Windows drive.
# Bench logs remain on drive M: for persistence across WSL rebuilds.
#
# LLM_REGISTRY_HEADER is the ONE definition of the column set.  Every writer emits
# THIS line (11a __llm_registry_sync_state and __renumber_registry, 11b
# __llm_autotune_profile_save and __llm_autotune_profiles_remap_by_registry, 11e
# model scan), and the remap derives its column count from it instead of hardcoding
# widths.  Add a column HERE and every writer picks it up; a header copied into one
# writer drifts the first time a column is added — which is exactly what happened
# when the remap kept emitting its 32-column copy after the schema reached 39
# (card e0579318).  The field descriptions below cover the first 20 columns.
# ctx_policy (46) records the MAX-CTX certification against the observed input profile
# (bench_avg_prompt_tokens, col 38); profile-missing means col 38 was never measured — it is
# a missing measurement, not a pass.
#
# llama_build (47) and llama_build_prev (48) are the BUILD IDENTITY (card 8d144104, Wayne
# 2026-11-04 "Bench rows should carry build identity").  Col 47 is the string the MEASURING
# binary reports (`version: 0.9.0-dev (build 166, commit 3ed7284f2)` -> `0.9.0-dev (build 166,
# commit 3ed7284f2)`), never a hand-typed number: the recipe pin counts in one scheme and the
# local build in another, so only the reported string is comparable.  Col 48 holds the build
# the row was MEASURED under before a re-bench under a DIFFERENT build replaced col 47, so the
# two measurements stay distinguishable instead of the older one vanishing.
#
# gpu_carve (49) is the carve the row was MEASURED under, in MiB, as
# `nvidia-smi --query-gpu=memory.total` reports it — the card's total on THIS boot.  It is
# written only by the autotune's profile_save and REPLACED with each save rather than kept
# beside the old value: a re-measurement replaces col 17, so a carve describing the previous
# measurement would assert a pool the new number was not taken in.  Empty means the row was
# never measured by an autotune run, not that the carve was zero.
#
# moe_placement (50) is where a MoE row's EXPERT weights live, which governs nothing about
# the dense tensors.  Before it, a row that needed host experts and a row that fits entirely
# in VRAM were stored identically (`gpu_layers` describes every layer, not the experts), so an
# offloaded row could not be told from a GPU-only one — and on a box whose policy forbids
# offload (asus, TAC_HOST_PROFILE_SHARED_MEMORY=1) the two have very different readings.
#   ""          - GPU-only: no expert placement; every expert is a device tensor.  This is
#                 also what a row that predates the column reads as, and it is correct there:
#                 until now the launch path decided placement from pool arithmetic at LAUNCH
#                 time, never from a stored value.
#   cpu-moe     - `--cpu-moe` / `-cmoe`: ALL expert weights in host RAM.
#   cpu-moe:N   - `--n-cpu-moe N` / `-ncmoe N`: experts of the first N layers in host RAM.
#   tensor      - `-ot` / `--override-tensor`: per-tensor placement, not expressible as N.
#   moe-cache:MiB[,share]
#               - the GPU-side cache for host experts (`--moe-cache-mib`, optional
#                 `--moe-cache-cpu-share`).  RECORDED ONLY: it is inert without one of the
#                 placements above, because llama.cpp caches a layer only when all of its
#                 experts are host weights (src/llama-moe-cache.cpp), so the tag alone never
#                 means experts are in RAM.
# A value outside those forms is REJECTED by the writer rather than stored as a label, so a
# consumer can trust any non-empty value it reads.
#
# spec_draft_sampling (53) is the certified draft-sampling mode for a
# model-based draft type: "" = not swept, "greedy" = the default arm won,
# "probabilistic" = --spec-draft-sampling probabilistic won the same-window
# recheck.  Writers reject any other value.
#
# pack_sha256 (52) is the recorded SHA-256 of a non-GGUF pack file (backend=basalt);
# empty means never taken, not verified.  See v75 above for when it is computed.
#
# engram (51) is the autotune's certified verdict on per-layer token-embedding offload
# (-ot per_layer_token_embd=CPU + --lazy-mode): "" = the sweep never ran and launch
# auto-detects (11d __llm_engram_detect); "on"/"off" = measured.  "off" suppresses the
# flags AND the mmap exemption, reproducing the pre-offload argv exactly.
export LLM_REGISTRY_HEADER='#|name|file|size_gb|quant_cache|arch|gpu_layers|gguf_ctx|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram|prefill_tps|p2_ctx|p2_batch|p2_ubatch|p2_tps|p2_prefill|spec_type|spec_draft_model|spec_draft_n_max|spec_draft_ngl|spec_draft_device|spec_accept_len|workload|ttft_ms|bench_ctx|bench_max_chunks|bench_avg_prompt_tokens|repeat_penalty|repeat_last_n|meas_load|meas_n|meas_spread_pct|meas_drift_pct|meas_state|ctx_policy|llama_build|llama_build_prev|gpu_carve|moe_placement|engram|pack_sha256|spec_draft_sampling'
# A DRAFT HEAD is a GGUF architecture in its own right, passed beside its target as
# --spec-draft-model (docs/speculative.md: `--spec-type draft-dflash` / `draft-eagle3`).
# It is not a standalone chat model, so a registry row or an autotune sweep for one can
# only fail.  Measured 2026-11-23: NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-NVFP4-LiLiCorr
# .gguf (arch `dflash`, 1.26 GiB) was registered as row 7, because the scan's
# `__model_is_draft_head` matched the BASENAME (`mtp-*` / `*dflash*`) and this draft's
# name carries neither.  The ARCH is the reliable signal; one declaration, read by the
# scan predicate, the sweep's row selection and the autotuner's refusal.
export LLM_DRAFT_ARCHS="${LLM_DRAFT_ARCHS:-dflash eagle3}"
# Overridable, like everything else in this file: a test, or a box whose models live
# somewhere other than the home directory, has to be able to point at its own registry.
# Measured 2026-10-30: the assignment ignored a pre-set LLM_REGISTRY, so a fixture
# registry became "$HOME/.llm/models.conf" and every caller reported NOT FOUND — the
# unified-memory recommendation case had been failing on both boxes for that reason.
# LLM_STATE_DIR is the tool-state home (registry sidecars, default pointer, bench
# TSVs, autotune logs, backups).  Defaults to ~/.llm; a HOST PROFILE may move it
# beside the model store.  LLM_REGISTRY and LLM_DEFAULT_FILE derive from it, except
# where a profile names the registry explicitly — a registry that lists the ACTIVE
# models may sit beside them rather than in the state dir (asus does exactly that).
#
# A BATS run NEVER inherits the operator's state dir (measured 2026-11-23).  The
# operator's shell exports LLM_STATE_DIR=~/models/.llm, and ${LLM_STATE_DIR:-…}
# TAKES the inherited value — so a suite that pins HOME, LLM_REGISTRY and
# LLAMA_MODEL_DIR still wrote the live store, because the scan backup follows
# LLM_STATE_DIR (scripts/11e-llm-model.sh).  That is how 28 fixture registries
# ("Curated Name", "Model One") landed in ~/models/.llm/backups on 11-20 and 11-22:
# tests/integration/02-model-lifecycle.bats pins the other three and not this one.
# 16 suites source env.sh, so pinning each is the treadmill tools/test-state-sandbox.sh
# warns about; the chokepoint is HERE, where the value is derived.  Under BATS the
# state dir is per-run temp, and a suite that genuinely needs a state dir sets it
# to its own temp path after sourcing, which still wins.
if [[ -n "${BATS_RUN_TMPDIR:-}" ]]; then
    export LLM_STATE_DIR="$BATS_RUN_TMPDIR/test-state/.llm"
    # No mkdir here: every consumer creates its own subdirectory before writing (11e
    # does for backups), so this file creates nothing and takes no error to suppress.
else
    export LLM_STATE_DIR="${LLM_STATE_DIR:-$HOME/.llm}"
fi
# The scan's in-flight-download guard is OFF under BATS for the same reason: every
# fixture *.gguf is born with a fresh mtime, so the host profile's window would skip
# the whole fixture store (measured 2026-12-08 — 14-registry-identity and
# 02-model-lifecycle went red the moment the conf declared the knob).  A suite that
# exercises the guard assigns LLM_SCAN_WRITE_GUARD_SEC after sourcing, which still
# wins — the same contract as LLM_STATE_DIR above.
if [[ -n "${BATS_RUN_TMPDIR:-}" ]]; then
    export LLM_SCAN_WRITE_GUARD_SEC=0
fi
export LLM_REGISTRY="${LLM_REGISTRY:-$LLM_STATE_DIR/models.conf}"
export LLM_DEFAULT_FILE="${LLM_DEFAULT_FILE:-$LLM_STATE_DIR/default_model.conf}"
export ACTIVE_LLM_FILE="${ACTIVE_LLM_FILE:-/dev/shm/active_llm}"
export LLM_LOG_FILE="${LLM_LOG_FILE:-/dev/shm/llama-server.log}"
export LLM_TPS_CACHE="${LLM_TPS_CACHE:-/dev/shm/last_tps}"
# The idle-release monitor (`model use N --idle-timeout S`) publishes its pid here so
# `model stop` can end it with the lane it watches.  /dev/shm for the same reason as
# ACTIVE_LLM_FILE: a pid is boot-scoped runtime state, not a durable record.
export LLM_IDLE_PID_FILE="${LLM_IDLE_PID_FILE:-/dev/shm/llm-idle-release.pid}"
# Sidecar for the window-invariant check (11e-llm-model.sh): a non-destructive
# per-run note, never written back into LLM_REGISTRY — a bench-time mismatch
# reflects whatever else shared the GPU during that run, not a re-certified
# capability, so it must never overwrite the registry's autotune-certified ctx.
export LLM_WINDOW_MISMATCH_CACHE="/dev/shm/last_window_mismatch"
# Directory holding stdin-keeper PID files. The keeper also runs with this as
# its cwd, so orphan keepers can be attributed to it (/proc/PID/cwd) — never
# reap a `sleep 3600` that belongs to a different directory.
export LLM_KEEPER_DIR="${LLM_KEEPER_DIR:-/tmp}"

# ---- (Python SSE helper removed — all streaming is now pure bash + curl + jq) ----

# ---- Telemetry & System Paths ----
export TAC_CACHE_DIR="${TAC_CACHE_DIR:-/dev/shm}"
# Persistent STATE (NOT cache): a marker recording "what I last did" must survive a restart,
# while TAC_CACHE_DIR (/dev/shm) is cleared with it. Keep the two notions apart.
export TAC_STATE_DIR="${TAC_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tactical-console}"
# VENV_DIR is shell-local only (not exported). Used by the cd() override
# in §6 to auto-activate Python virtual environments on directory change.
VENV_DIR=".venv"
export BASH_COMPLETION_SCRIPT="/usr/share/bash-completion/bash_completion"

# ---- VS Code Path (Lazy-initialized on first use to avoid slow pwsh call at startup) ----
VSCODE_BIN=""
# Cache TTL: 7 days (604800 seconds) — VS Code path rarely changes but may
# need refresh after Windows user rename or VS Code reinstallation.
# Guarded so re-sourcing env.sh in an already-initialised shell does not error
# on the readonly reassignment (same pattern as the BOX_* constants below).
if [[ -z "${__VSCODE_CACHE_TTL:-}" ]]; then readonly __VSCODE_CACHE_TTL=604800; fi
# __tac_ppid_is_init <ppid> — true when <ppid> is gone or is this box's system init,
# whatever PID that init holds.  Reparenting on WSL goes to the relayed /init, NOT to
# pid 1 (measured 2026-10-20: pid 18459, argv "/init", comm "Relay(18460)"), so a bare
# `ppid == 1` test misses every process orphaned here.  Empty output from ps is the
# "parent already gone" case and counts as orphaned.
function __tac_ppid_is_init() {
    local _ppid="${1:-}"
    [[ -n "$_ppid" ]] || return 0
    [[ "$_ppid" =~ ^[0-9]+$ ]] || return 1
    (( _ppid == 1 )) && return 0
    # argv[0] only: the cmdline is NUL-delimited, and stripping the separators
    # concatenates the arguments (`/init 30` becomes `/init30`).
    local -a _argv=()
    # swallow-ok: an unreadable cmdline means the pid is gone, which is not an init identity
    mapfile -d '' -t _argv < "/proc/${_ppid}/cmdline" 2>/dev/null || return 1
    [[ "${_argv[0]:-}" == "/init" ]] && return 0
    # swallow-ok: an unreadable comm is the same gone-pid case, already answered by the argv check
    [[ "$(cat "/proc/${_ppid}/comm" 2>/dev/null)" == "init" ]]
}

# Resolve the VS Code binary path, caching the result for subsequent calls.
# Uses a timestamp file to implement TTL-based cache expiry.
function __resolve_vscode_bin() {
    [[ -n "$VSCODE_BIN" ]] && return
    # THE EDITOR THAT LAUNCHED THIS SHELL COMES FIRST (v68, 2026-12-08).  Positron is a
    # VS Code fork and reports the same TERM_PROGRAM=vscode, so the program name cannot
    # tell them apart.  What does: each IDE's server injects its own remote-cli directory
    # into the terminal's PATH, and the binaries carry different names — VS Code ships
    # `code`, Positron ships `positron` (measured 2026-12-08: Positron's WSL CLI is
    # ~/.positron-server/bin/<sha>/bin/remote-cli/positron, and that directory holds no
    # `code`, while this box's PATH `code` resolves into .vscode-server/.../remote-cli).
    # So a Positron window resolves `positron`, a VS Code window resolves `code`, and no
    # build hash has to be kept current — the hash changes on every update.
    #
    # THIS RUNS BEFORE THE CACHE, deliberately.  The cache holds ONE absolute path, so a
    # value written in a VS Code window would send a Positron window's edits to the other
    # editor for the life of the TTL (and afterwards still, if that path exists).  The
    # lookup is a PATH search, so returning early costs nothing to cache.
    local _launcher_cli=""
    # swallow-ok: `type -P` exiting 1 IS the answer — no `positron` means not a Positron shell
    _launcher_cli=$(type -P positron 2>/dev/null || echo "")
    if [[ -n "$_launcher_cli" ]]
    then
        VSCODE_BIN="$_launcher_cli"
        return
    fi
    local cache_file="$TAC_CACHE_DIR/vscode_path"
    local timestamp_file="$TAC_CACHE_DIR/vscode_path.ts"
    # Check if cache is fresh (within TTL)
    if [[ -f "$cache_file" && -f "$timestamp_file" ]]
    then
        local now ts
        now=$(date +%s)
        ts=$(< "$timestamp_file")
        if (( now - ts >= 0 && now - ts < __VSCODE_CACHE_TTL ))
        then
            local cached
            cached=$(< "$cache_file")
            # Re-validate: a stale value such as a bare command name ("code"
            # from a prior command -v resolution that matched the shell
            # function) is not an executable path and must be re-resolved.
            if [[ -n "$cached" && -x "$cached" ]]
            then
                VSCODE_BIN="$cached"
                return
            fi
        fi
    fi
    # Cache miss or expired — resolve path
    # Skip expensive pwsh.exe call in CI/test environments (TAC_SKIP_PWSH=1)
    local win_user=""
    if [[ "${TAC_SKIP_PWSH:-0}" != "1" ]]
    then
        # Timeout after 2 seconds to avoid hanging WSL startup if PowerShell is unresponsive
        # swallow-ok: pwsh.exe absent or timed out leaves win_user empty, and the PATH `code` resolution below is the documented fallback
        win_user=$(timeout 2 pwsh.exe -NoProfile -Command '[Environment]::UserName' 2>/dev/null | tr -d '\r')
    fi
    if [[ -n "$win_user" ]]
    then
        VSCODE_BIN="$WINDOWS_USER_ROOT/${win_user}/AppData/Local/Programs/Microsoft VS Code/bin/code"
        # Validate the Windows-side path still resolves; fall back to PATH
        # `code` (the WSL VS Code Server remote-cli) if it is missing.
        [[ -x "$VSCODE_BIN" ]] || VSCODE_BIN=""
    fi
    if [[ -z "$VSCODE_BIN" ]]
    then
        # type -P resolves the PATH executable while ignoring the `code` shell
        # function defined in §4 (command -v would return the bare function
        # name "code" instead of the binary path).
        # swallow-ok: `type -P` finding nothing IS the answer — VSCODE_BIN stays empty and the caller reports the editor as not found
        VSCODE_BIN=$(type -P code 2>/dev/null || echo "")
    fi
    if [[ -n "$VSCODE_BIN" ]]
    then
        echo "$VSCODE_BIN" > "${cache_file}.tmp" \
            && mv "${cache_file}.tmp" "$cache_file"
        date +%s > "$timestamp_file"
    fi
}

# __tac_probe_ok — Cached functional probe: returns 0 if <cmd...> succeeds.
# The result is cached in /dev/shm for <ttl> seconds so slow CLI version
# checks (openclaw, gog) don't fork a subprocess on every shell start.
# Runs via `command` so shell wrapper functions (e.g. the openclaw() shim
# in §4) are bypassed — those wrappers may depend on the very flag being
# computed here.
# Usage: __tac_probe_ok <cache_name> <ttl_seconds> <cmd...>
function __tac_probe_ok() {
    local cache_name="$1" ttl="$2"
    shift 2
    local cache_file="$TAC_CACHE_DIR/$cache_name"
    if [[ -f "$cache_file" ]]
    then
        local now mtime
        now=$(date +%s)
        # swallow-ok: a missing cache file stats as mtime 0 — epoch — which the freshness arithmetic below treats as stale, the documented cache-miss path
        mtime=$(stat -c %Y "$cache_file" 2>/dev/null || echo 0)
        if (( now - mtime >= 0 && now - mtime < ttl ))
        then
            [[ "$(< "$cache_file")" == "1" ]]
            return
        fi
    fi
    local rc=1
    if command -v "$1" >/dev/null 2>&1 && command "$@" >/dev/null 2>&1
    then
        rc=0
    fi
    # Atomic write: a reader must never observe a truncated (empty) cache and
    # then latch "CLI unavailable" for the rest of the session.
    # swallow-ok: a failed temp-file write only skips the cache write; the probe's rc is still returned below
    if printf '%d' "$(( rc == 0 ))" > "${cache_file}.$$" 2>/dev/null
    then
        # A failed rename only costs a RE-PROBE next time — the caller still gets `rc` —
        # but the temp file must not be left behind, or one accumulates per shell start in
        # /dev/shm.  An `if` rather than a bare `mv`: this module also runs under BATS with
        # errexit, where an unchecked non-zero status aborts the case.
        # swallow-ok: a failed rename only costs a re-probe next call, and the temp file is removed on the next line
        if ! mv -f "${cache_file}.$$" "$cache_file" 2>/dev/null
        then
            rm -f "${cache_file}.$$"
        fi
    fi
    return "$rc"
}

export WSL_NVIDIA_SMI="/usr/lib/wsl/lib/nvidia-smi"

# ---- WSL GPU library resolution ----
# The driver libraries are mounted from Windows at /usr/lib/wsl/lib. Prepending that
# directory to PATH and LD_LIBRARY_PATH is what makes nvidia-smi/NVML resolve after a
# Windows driver reinstall (measured 2026-10-19: nvidia-smi answered "GPU access blocked
# by the operating system" until both were prepended). Guarded on the directory's
# existence so a non-WSL host never prepends a path that is not there, and deduplicated
# so a re-source cannot grow either variable.
if [[ -d /usr/lib/wsl/lib ]]
then
    if [[ ":$PATH:" != *":/usr/lib/wsl/lib:"* ]]
    then
        export PATH="/usr/lib/wsl/lib:$PATH"
    fi
    if [[ ":${LD_LIBRARY_PATH:-}:" != *":/usr/lib/wsl/lib:"* ]]
    then
        export LD_LIBRARY_PATH="/usr/lib/wsl/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    fi
fi

# ---- CUDA toolkit (build side) ----
# The RUNTIME does not need this on WSL: libcuda resolves through the driver mount above,
# and the toolkit's own libraries are already in ldconfig's cache
# (/etc/ld.so.conf.d/000_cuda.conf).  What it is for is BUILDING a CUDA backend and for
# CMake/tools that read $CUDA_HOME.  Measured 2026-11-02: /usr/local/cuda ->
# /etc/alternatives/cuda -> /usr/local/cuda-13.4, with lib64 -> targets/sbsa-linux/lib.
#
# ORDER IS LOAD-BEARING: the toolkit path is APPENDED to LD_LIBRARY_PATH, never
# prepended, so /usr/lib/wsl/lib keeps priority.  Measured the same day — an
# `apt install nvidia-cuda-toolkit` placed a 12.4 libcuda.so.1 in
# /usr/lib/aarch64-linux-gnu, ldconfig began resolving libcuda.so.1 to it ahead of the
# WSL driver, and `nvidia-smi` hung until LD_LIBRARY_PATH=/usr/lib/wsl/lib was forced.
# A prepended toolkit directory is the same class of mistake.
if [[ -d /usr/local/cuda ]]
then
    : "${CUDA_HOME:=/usr/local/cuda}"
    export CUDA_HOME
    if [[ ":$PATH:" != *":$CUDA_HOME/bin:"* ]]
    then
        export PATH="$CUDA_HOME/bin:$PATH"
    fi
    if [[ -d "$CUDA_HOME/lib64" && ":${LD_LIBRARY_PATH:-}:" != *":$CUDA_HOME/lib64:"* ]]
    then
        export LD_LIBRARY_PATH="${LD_LIBRARY_PATH:+$LD_LIBRARY_PATH:}$CUDA_HOME/lib64"
    fi
fi

# ---- GitHub Copilot CLI ----
export COPILOT_CLI_DIR="$HOME/.vscode-server/data/User/globalStorage/github.copilot-chat/copilotCli"

# ---- Hugging Face ----
# The cache root defaults to the MODEL STORE, not ~/hf_cache (Wayne, 2026-12-11): a
# bare `huggingface_hub.snapshot_download()` / `hf download` then lands inside the
# store even when nothing passed --local-dir.  The per-box profile still owns the
# value; this is the fallback when no profile fact was applied.
export HF_HOME="${HF_HOME:-${LLAMA_MODEL_DIR:-$HOME/models/active}}"
export HF_HUB_CACHE="${HF_HUB_CACHE:-$HF_HOME}"

# ---- Network & API ----
# Overridable like its neighbours: sourcing this file must not discard a caller's
# port.  Unconditional until 2026-11-05, which defeated every BATS sandbox that
# exports a free LLM_PORT before loading the console - tests/unit/25 then probed
# the REAL port, found this box's CPU lane on 8081, and both the witness and
# __llm_server_stop treated that live lane as a backend the stop owned.
export LLM_PORT="${LLM_PORT:-8081}"
# Where `model use` records its wrapper PID. One declaration, because the writer
# (11e) and the stale-lock reaper (11d) must agree, and a test must be able to
# sandbox it instead of skipping whenever the operator has a live model session.
export LLM_MODELSHELL_PID_DIR="${LLM_MODELSHELL_PID_DIR:-/tmp}"
# The lane `so` treats as the production server (gateway baseUrl target).  WHICH lane that is
# belongs to the HOST, and every profile declares it — asus-n1n-rtx-spark 18091,
# intel-xe-cuda 18081.  There is deliberately NO literal default here (2026-12-16, AGENTS.md §1):
# a shared default naming one box's lane is silently right on that box and wrong on the other.
# Measured: with the profile unmatched this line left the Dell's 18081 in place on the ASUS, so
# `so` reported "Local LLM offline" against a port nothing served — and that misdirection is what
# made the CPU-mask flip look like a missing model store.  Unset is the honest answer; the
# consumers refuse rather than probe a guessed port (tools/check-box-literals.sh keeps them so).
export LLM_SERVICE_PORT="${LLM_SERVICE_PORT:-}"
# The resident lanes, as unit|port — from the HOST PROFILE.  `model lanes` reads
# each one's Prometheus counters (SWITCH-CONSOLE-METRICS-001); tests/unit/23-*.bats
# pins this list and every port against the units' own ExecStart lines, so a lane
# rename or port move that forgets this table fails the suite rather than
# silently dropping a lane from the report.
#
# A lane unit names a specific GGUF file and port, so a lane is a property of the
# BOX, never of the architecture: the x86 box's five lanes and the arm64 box's
# (none, until its own are named) cannot be inferred from `uname -m`.  install.sh
# links only the units marked `# install-profile: <this profile>`, so the table
# and what systemd can actually start stay in step.
# Lanes a VRAM drain must never stand down (always-on services).  Declared by the host
# profile, exported here so a child script and a sourced shell agree.
export LLAMA_LANE_KEEP_UNITS="${LLAMA_LANE_KEEP_UNITS:-}"
export LLAMA_LANE_SPECS="${LLAMA_LANE_SPECS:-}"
export OC_PORT=18789
export LOCAL_LLM_URL="http://127.0.0.1:${LLM_PORT}/v1/chat/completions"

# ---- Hardware Tuning (per host profile) ----
# These are DEFAULTS, used when the model registry does not specify per-model
# values. The registry format (models.conf) supports per-model overrides:
#   profile|name|size|proc|file|gpu_layers|ctx_size|threads
# If the last three fields are missing or empty, these defaults are used.
#
# The values come from config/hosts.d/<id>.conf.  A generic host (no profile)
# keeps the conservative 24 / 6 / 1024 below — deliberately the smallest-VRAM
# settings in the repo, because a wrong guess upward is an OOM and a wrong guess
# downward is only slower.
export LLAMA_GPU_LAYERS="${LLAMA_GPU_LAYERS:-24}"
# Base thread count from the profile.  An EMPTY base means "derive from this
# machine" (half of nproc), for a box whose core count is not the i9's.  Either
# way the result is capped by nproc, and an explicit LLAMA_CPU_THREADS wins.
# swallow-ok: an unreadable nproc leaves the count underived, so the safe 1 / profile base stands rather than a guessed core count
_tac_total_cpus="$(nproc 2>/dev/null)" || _tac_total_cpus=""
_tac_cpu_threads="${LLAMA_CPU_THREADS_BASE:-}"
if ! [[ "$_tac_cpu_threads" =~ ^[0-9]+$ ]] || (( _tac_cpu_threads == 0 ))
then
    if [[ "$_tac_total_cpus" =~ ^[0-9]+$ ]] && (( _tac_total_cpus > 0 ))
    then
        _tac_cpu_threads=$(( _tac_total_cpus / 2 ))
    else
        _tac_cpu_threads=1
    fi
    (( _tac_cpu_threads > 0 )) || _tac_cpu_threads=1
fi
if [[ "$_tac_total_cpus" =~ ^[0-9]+$ ]] && (( _tac_total_cpus > 0 && _tac_total_cpus < _tac_cpu_threads ))
then
    _tac_cpu_threads="$_tac_total_cpus"
fi
export LLAMA_CPU_THREADS="${LLAMA_CPU_THREADS:-$_tac_cpu_threads}"
unset _tac_cpu_threads _tac_total_cpus
# AUTOTUNE-002: ctx is registry-driven — the per-model ctx comes from
# $LLM_REGISTRY (autotuned rows); there is deliberately NO
# LLAMA_CTX_SIZE / LLM_CONTEXT_SIZE default here.  The launch resolves
# registry-ctx > --ctx-size override > loud error (no hardwired value).
export LLAMA_FLASH_ATTN="${LLAMA_FLASH_ATTN:-true}"
export LLAMA_OFFLOAD_KQV="${LLAMA_OFFLOAD_KQV:-true}"
export LLAMA_CACHE_TYPE_K="${LLAMA_CACHE_TYPE_K:-q8_0}"
# Optional launch overrides for VRAM tuning.
# Leave unset to use adaptive defaults from model metadata + free VRAM.
export LLAMA_BATCH_SIZE="${LLAMA_BATCH_SIZE:-}"
export LLAMA_UBATCH_SIZE="${LLAMA_UBATCH_SIZE:-}"
export LLAMA_PARALLEL_SLOTS="${LLAMA_PARALLEL_SLOTS:-}"
# Anti-repetition sampler a model row is BORN with.  `model scan` seeds the registry's
# repeat_penalty/repeat_last_n columns (38, 39) from these, exactly as it seeds
# batch/ubatch/parallel from the three knobs above; the fallback value lives at that use
# site (scripts/11e-llm-model.sh, default 1.1 / 256).  After creation the row's own
# columns are authoritative — the autotune reads THEM to build its argv.
export LLAMA_REPEAT_PENALTY="${LLAMA_REPEAT_PENALTY:-}"
export LLAMA_REPEAT_LAST_N="${LLAMA_REPEAT_LAST_N:-}"
# Native llama-server --fit-target margin (MiB). Lower values recover VRAM.
export LLAMA_FIT_TARGET_MB="${LLAMA_FIT_TARGET_MB:-1024}"
# Native llama-server --cache-ram (MiB) — the HOST-RAM tier of the prompt cache
# (llama.cpp's cache_ram_mib; `llama-server --help`: "set the maximum cache size
# in MiB (default: 8192, -1 - no limit, 0 - disable)").
#
# 0 = explicit-disable, and 0 is still the value for every lane that has NOT been
# measured.  The problem this records is the DEFAULT, not a behaviour we chose:
# 8192 MiB is 8 GiB of host RAM advertised per server, and nothing in this repo
# budgets it.  The box it runs on has 28 GiB (MemTotal 28,740,164 kB) with 7 GiB of
# swap, and the CUDA lane's own cgroup is MemoryMax=7G
# (systemd/llama-cuda-llama32-3b-chat.service) — the default alone is larger than
# the lane's memory cap, so the number has to be one this box can pay for.
#
# THE Xe 3B LANE IS NOW MEASURED (2026-10-22, investigator card
# KVCACHE-PROMPT-CACHE-BUDGET-001 item 1).  With that lane's own argv and
# 4,000-token prompts: 640 MiB re-prefilled the returning conversation (R3
# 50,915 ms, processed +2,842) and 768 MiB served it from cache at BOTH probe
# positions (825 / 1,764 ms, cached +2,872).  So 768 MiB is the measured minimum
# for a 4,000-token conversation on :18085 — see docs/llm.md for the table.
#
# The budget is therefore PER LANE, keyed by PORT (the stable identity: docs/llm.md
# "the lane is identified by port 18085").  LLAMA_CACHE_RAM_MB stays the default
# for a lane that is not in the table, which is 0 — the other four are unmeasured,
# and a figure invented for them would be a second guess stacked on the unbudgeted
# default.  A lane's entry must be repeated as the literal `--cache-ram` argument
# in its unit (a lane start cannot assume a sourced shell), and
# tests/unit/23-prompt-cache-and-gpu-classify.bats pins each unit's literal to THIS
# table, so a one-sided change fails there.
#
# WHAT 0 COSTS (stated, not implied, and MEASURED 2026-09-23 on the CPU build —
# ctx 2048, --parallel 1, two ~315-token prompts with disjoint prefixes):
#   * back-to-back identical prompts are UNAFFECTED — 1 prompt token either way,
#     because that reuse comes from the slot's own KV state, not the prompt cache;
#   * when a DIFFERENT conversation takes the slot and the first one returns, the
#     prefix is re-processed: 292 prompt tokens / 7.2 s at --cache-ram 0 against
#     1 token / 0.1 s at 8192.  That is the user-visible cost — several agents
#     alternating their own system prompts through one lane is exactly this case.
#   * --cache-idle-slots (default enabled) requires cache-ram, so idle-slot state is
#     not parked either.
# So the trade is real and it is paid on prefix switching, not on every request.
#
# THE BENCHES DELIBERATELY DO NOT SET IT.  scripts/autotune-model.sh and
# scripts/spec_dec_crossover.sh launch servers to MEASURE, and their figures are
# what the registry certifies; changing what a bench server caches would change
# what the certified number means, which is a measurement decision (a card), not
# this one.
#
# --slot-save-path (persist slot KV state to disk) is deliberately NOT set
# anywhere, and that absence is a recorded decision — see the launch site,
# scripts/11e-llm-model.sh::__model_use_build_command.
#
# REF: "The KV Cache Tax: Why Inference Servers Run Out of Memory Before Compute"
#      (Ibrahim, TDS, 2026-09-16) — https://towardsdatascience.com/the-kv-cache-tax-why-inference-servers-run-out-of-memory-before-compute/
export LLAMA_CACHE_RAM_MB="${LLAMA_CACHE_RAM_MB:-0}"
# MEASURED per-lane budgets, MiB, keyed by the lane's port — a HOST PROFILE value,
# because it was measured on one lane on one card.  Only lanes with a measurement
# appear; everything else uses LLAMA_CACHE_RAM_MB above.  The comment block above
# carries the measurement, the bracket and why the others stay 0.
# `${arr+x}` tests element 0, which this sparse map does not have — `declare -p` is
# the only reliable "is it already declared" test for an associative array.
if ! declare -p LLAMA_CACHE_RAM_MB_BY_PORT >/dev/null 2>&1
then
    declare -gA LLAMA_CACHE_RAM_MB_BY_PORT=()
fi
# --cache-reuse is NOT set on any lane (SWITCH-CONSOLE-REUSE-001, MEASURED 2026-10-21).
# The engine ACCEPTS 256 on the CPU tier and the three q8_0 chat lanes — the refusal is
# per-CONTEXT, not per-quant: llama_kv_cache::get_can_shift() tests LLM_ARCH_STEP35 and
# n_pos_per_embd() > 1 only (src/llama-kv-cache.cpp:1188-1197).  But an interleaved
# BABA A/B on Llama-3.2-3B (:18083, row 7) found the cached-token delta IDENTICAL with
# and without it (667 cached / 657 processed at the mid-prefix realign step, 31 at a
# clean switch) and prompt_ms WORSE with it (realign mean 2766 vs 2263 ms; clean-switch
# mean 4349 vs 4229 ms).  It is accepted-but-INERT on this build, so no lane passes it.
# embeddinggemma refuses it outright: "cache_reuse is not supported by this context,
# it will be disabled".  Evidence: logs/cache-reuse-probe/result-20261021T155345Z.json.
# REF: "The Hidden Cost of LLM Routing: Why Switching Models Costs More"
#      (Nhu Hoang, TDS 2026-10-20) — https://towardsdatascience.com/the-hidden-cost-of-llm-routing-why-switching-models-costs-more/
# CARD: SWITCH-CONSOLE-REUSE-001
# The per-lane --cache-ram budget is an OPEN decision, not a closed trade-off
# (SWITCH-CONSOLE-AFFINITY-001 item 3, successor to KVCACHE-PROMPT-CACHE-BUDGET-001).
# 0 stays the current value: five resident lanes at the 8192 MiB default would reserve
# ~40 GiB of this ~47 GiB box.  The measured cost is the 2026-10-10 order-controlled
# BABA A/B (scripts/cache-ram-probe.sh): at 0 a clean switch re-prefills — TTFT
# 5608 ms vs 251 ms at 8192, prompt_ms 5593 vs 96.  Sizing a per-lane number needs
# that lane's own probe; no number is sized here and nothing is re-baselined.
# REF: "The Hidden Cost of LLM Routing: Why Switching Models Costs More"
#      (Nhu Hoang, TDS 2026-10-20) — https://towardsdatascience.com/the-hidden-cost-of-llm-routing-why-switching-models-costs-more/
# CARD: SWITCH-CONSOLE-AFFINITY-001
# Memory-map mode for llama-server launch:
#   auto (default): enable --no-mmap for MoE / low-VRAM pressure / WSL
#   on            : always enable --no-mmap
#   off           : never enable --no-mmap
export LLAMA_NO_MMAP_MODE="${LLAMA_NO_MMAP_MODE:-auto}"

# ---- Intel Xe iGPU Compute Environment ----
# PYOPENCL_CTX selects the pyopencl platform non-interactively. pyopencl ships
# its own bundled ICD loader, so it finds the Xe iGPU with or without the
# variables below (verified 2026-09-14, all four combinations enumerated the
# same 30 GiB Intel(R) Graphics [0x46a6] device).
# Do NOT export OCL_ICD_VENDORS. clinfo and llama.cpp's OpenCL backend link the
# CUDA stub /usr/local/cuda/targets/x86_64-linux/lib/libOpenCL.so.1; explicitly
# pointing that loader at the vendor dir makes it enumerate ZERO platforms and
# the Xe iGPU disappears (reproduced 2026-09-14 with any value of the variable).
# The loader's default search path already includes /etc/OpenCL/vendors, so
# leaving it unset is both correct and sufficient.
#   removed 2026-09-14: export OCL_ICD_VENDORS=/etc/OpenCL/vendors
# Only exported where a device can answer: the PROFILE must declare an Intel iGPU
# (TAC_HOST_PROFILE_XE=1) AND a render node must be present.  Intel Xe/oneAPI is an
# x86_64 part, and /dev/dri is the node pyopencl enumerates; on a box with neither,
# exporting a platform index would be state with no platform behind it.
if [[ "${TAC_HOST_PROFILE_XE:-0}" == "1" && "${TAC_HOST_RENDER_NODE:-0}" == "1" ]]
then
    export PYOPENCL_CTX='0'
fi

# ---- Named Constants (avoid magic numbers scattered through functions) ----
# The VRAM fallback is the HOST PROFILE's, not this card's: it is only consulted
# when the driver cannot be read, and 0 means "this host has no honest constant" —
# callers treat that as no reading rather than sizing against a neighbour's card.
if [[ -z "${VRAM_TOTAL_BYTES+x}" ]]; then
declare -ri VRAM_TOTAL_BYTES="${VRAM_TOTAL_BYTES_FALLBACK:-0}"
fi
if [[ -z "${VRAM_USABLE_PCT+x}" ]]; then
declare -ri VRAM_USABLE_PCT=95       # Percentage usable after driver overhead
fi
if [[ -z "${VRAM_THRESHOLD_PCT+x}" ]]; then
declare -ri VRAM_THRESHOLD_PCT=85    # Threshold for "fits in VRAM" decisions
fi
if [[ -z "${COOLDOWN_DAILY+x}" ]]; then
declare -ri COOLDOWN_DAILY=86400     # 24 hours in seconds
fi
if [[ -z "${COOLDOWN_WEEKLY+x}" ]]; then
declare -ri COOLDOWN_WEEKLY=604800   # 7 days in seconds
fi
if [[ -z "${LOG_MAX_BYTES+x}" ]]; then
declare -ri LOG_MAX_BYTES=1048576    # 1 MB - logtrim threshold
fi
if [[ -z "${MOE_DEFAULT_CTX+x}" ]]; then
declare -ri MOE_DEFAULT_CTX=8192     # Default context size for MoE models
fi

# ---- Battery detection (cached once at startup to skip pwsh fallback on desktops) ----
if [[ -d /sys/class/power_supply/BAT0 ]]
then
    __TAC_HAS_BATTERY=1
else
    __TAC_HAS_BATTERY=0
fi

# ---- OpenClaw installation check (placeholder — set by 09-openclaw.sh) ----
# __TAC_OPENCLAW_OK is set to 1 if openclaw CLI is installed AND functional.
# This is evaluated once at profile load time by 09-openclaw.sh.
# All code should check this variable instead of running `command -v openclaw`.
__TAC_OPENCLAW_OK=0

# ---- gog installation check (placeholder — set by 09b-gog.sh) ----
# __TAC_GOG_OK is set to 1 if gog CLI is installed AND functional.
# This is evaluated once at profile load time by 09b-gog.sh.
# All code should check this variable instead of running `command -v gog`.
__TAC_GOG_OK=0

# ---- UI Context & Core Environment ----
export UIWidth="${UIWidth:-80}"
# LAST_TPS holds the most recent inference speed measurement (tokens/sec).
# Initialised to "Untested" so the dashboard displays a meaningful label
# before any LLM inference has run in this session.
# Shell-local only (not exported) — intentional. The dashboard reads it in
# the same shell. LLM_TPS_CACHE is the file-backed persistent version in
# /dev/shm. Precedence: LLM_TPS_CACHE is read on dashboard render; LAST_TPS
# is the fallback when the cache file does not yet exist.
LAST_TPS="Untested"

# Unicode-safe UI tokens (use \u escapes so source file remains ASCII)
# Box drawing tokens

# Box drawing tokens (guarded so re-sourcing is idempotent)
if [[ -z "${BOX_TL:-}" ]]; then readonly BOX_TL=$'\u2554'; fi
if [[ -z "${BOX_TR:-}" ]]; then readonly BOX_TR=$'\u2557'; fi
if [[ -z "${BOX_BL:-}" ]]; then readonly BOX_BL=$'\u255A'; fi
if [[ -z "${BOX_BR:-}" ]]; then readonly BOX_BR=$'\u255D'; fi
if [[ -z "${BOX_LM:-}" ]]; then readonly BOX_LM=$'\u2560'; fi
if [[ -z "${BOX_RM:-}" ]]; then readonly BOX_RM=$'\u2563'; fi
if [[ -z "${BOX_H:-}" ]]; then readonly BOX_H=$'\u2550'; fi
if [[ -z "${BOX_V:-}" ]]; then readonly BOX_V=$'\u2551'; fi
if [[ -z "${BOX_SL:-}" ]]; then readonly BOX_SL=$'\u2500'; fi
if [[ -z "${BOX_SLC:-}" ]]; then readonly BOX_SLC=$'\u255F'; fi
if [[ -z "${BOX_SRC:-}" ]]; then readonly BOX_SRC=$'\u2562'; fi

# General glyphs

# General glyphs (guarded so re-sourcing is idempotent)
if [[ -z "${DEGREE:-}" ]]; then readonly DEGREE=$'\u00B0'; fi
if [[ -z "${CHECK_MARK:-}" ]]; then readonly CHECK_MARK=$'\u2713'; fi
if [[ -z "${CROSS_MARK:-}" ]]; then readonly CROSS_MARK=$'\u2717'; fi
if [[ -z "${BULLET:-}" ]]; then readonly BULLET=$'\u25CF'; fi
if [[ -z "${ARROW_R:-}" ]]; then readonly ARROW_R=$'\u2192'; fi
if [[ -z "${WARN_SIGN:-}" ]]; then readonly WARN_SIGN=$'\u26A0'; fi

# Spinner (ASCII fallback to avoid glyph proliferation in many files)
if [[ -z "${SPINNER_ASCII:-}" ]]; then readonly SPINNER_ASCII='/-\\|'; fi
if [[ -z "${PLAY_MARK:-}" ]]; then readonly PLAY_MARK=$'\u25B6'; fi
if [[ -z "${TRI_DOWN:-}" ]]; then readonly TRI_DOWN=$'\u25BC'; fi

# Guard against PATH duplication on re-source (e.g., source ~/.bashrc).
# Each block checks whether the directory is already in PATH before prepending.

# ~/.local/bin — pip-installed CLI tools (hf, openclaw, etc.)
if [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]
then
    export PATH="$HOME/.local/bin:$PATH"
fi

# ~/.npm-global/bin — globally installed npm packages
if [[ ":$PATH:" != *":$HOME/.npm-global/bin:"* ]]
then
    export PATH="$HOME/.npm-global/bin:$PATH"
fi

# pnpm — globally installed pnpm packages
export PNPM_HOME="$HOME/.local/share/pnpm"
if [[ ":$PATH:" != *":$PNPM_HOME:"* ]]
then
    export PATH="$PNPM_HOME:$PATH"
fi

# Homebrew (Linuxbrew) — Go binaries, wacli, etc.
if [[ -d "/home/linuxbrew/.linuxbrew/bin" && ":$PATH:" != *":/home/linuxbrew/.linuxbrew/bin:"* ]]
then
    export PATH="/home/linuxbrew/.linuxbrew/bin:$PATH"
fi

# GitHub Copilot CLI (only if directory exists)
if [[ -d "$COPILOT_CLI_DIR" && ":$PATH:" != *":$COPILOT_CLI_DIR:"* ]]
then
    export PATH="$COPILOT_CLI_DIR:$PATH"
fi

# HISTCONTROL=ignoreboth combines 'ignorespace' (commands starting with a
# space are not recorded) and 'ignoredups' (consecutive duplicate commands
# are not recorded). This keeps history clean while preserving unique entries.
export HISTCONTROL=ignoreboth
export HISTTIMEFORMAT="%Y-%m-%d %H:%M:%S  "

# histappend: append (not overwrite) on shell exit
shopt -s histappend

# checkwinsize: update LINES/COLUMNS after each command
shopt -s checkwinsize

export HISTSIZE=100000
export HISTFILESIZE=200000
# HISTIGNORE: commands too short or frequently typed to be worth recording.
# These are navigation commands that would dominate history otherwise.
export HISTIGNORE="ls:ll:la:l:h:m:cls"

# PS0 intentionally unset — PS1's leading \n handles all inter-prompt spacing.
# Setting PS0="\n" would double-space prompts when commands produce no output.


# end of file

# end of file marker
