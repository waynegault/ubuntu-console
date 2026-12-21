#!/usr/bin/env bash
# shellcheck shell=bash
# ==============================================================================
# host-profile.sh — WHICH BOX this repo is running on, resolved once.
# ==============================================================================
# This repo serves more than one machine.  Architecture alone is not enough to
# decide how to behave: an x86_64 box with an Intel Xe iGPU and a 4 GB CUDA card
# and an arm64 box with one large CUDA card share a repo but not a single tuning
# default, lane set, model store or label.  Those differences live in
# `config/hosts.d/<id>.conf`, and this file is the one place that picks one.
#
# Resolution order (first wins):
#   1. LLM_HOST_PROFILE           — an explicit environment override
#   2. ~/.llm/host-profile        — the box's own recorded choice (one id per line,
#                                   `#` comments allowed).  Machine-local state, so
#                                   it is never committed and never shared between
#                                   boxes.
#   3. detection                  — arch + CUDA + render node matched against the
#                                   profiles' declared TAC_HOST_PROFILE_* metadata.
#
# No guess is ever made: no match, two matches, or an unknown override is REFUSED
# with the machine's own facts and the list of profiles, because a silently
# chosen neighbour profile is how a 4 GB box gets a 128 GB box's defaults (or the
# reverse) and nothing fails until a model does not fit.
#
# Source it; it defines functions only (no side effects, no forks at source time):
#   source tools/host-profile.sh
#   tac_host_profile_apply
# ==============================================================================
# AI INSTRUCTION: Increment version on significant changes.
# Module Version: 26
#   v26 (2026-12-21): BASALT_BIN/BASALT_PACK are caller PATH overrides (the
#   confs declare them `:=`; refusals say "set BASALT_BIN"), not machine
#   facts: v25 clearing them silently replaced an explicit value with the
#   profile's real engine/pack, so a refusal test on the ASUS proceeded
#   toward the window.  They are now stashed across the clear and restored
#   unless the selected profile declares BASALT_ENABLE=0 (the Dell), where
#   stale ASUS paths are still dropped.  BASALT_ENABLE itself stays cleared.
#   v25 (2026-12-20): BASALT_ENABLE/BASALT_BIN/BASALT_PACK, TAC_HOST_BASELINE_MODEL
#   and LLAMA_CUDA_ARCH/LLAMA_CUDA_FA_QUANTS join the cleared set (Basalt also
#   exported), so a parent shell's ASUS facts cannot survive the Dell profile.
#   v24 (2026-12-20): LLAMA_MAX_PROBE_CTX leaves the cleared set (v15 precedent):
#   clearing it made a caller's explicit probe ceiling unexpressible, so selftest
#   fixtures could not pin the ceiling and broke when the ASUS profile raised it
#   to 1,048,576. The confs declare it with `:=`, so explicit env wins, profile
#   default otherwise.
# Module Version: 23
#   v23 (2026-12-15): TAC_HOST_PROFILE_CPU accepts an `A|B` list, and matching tries each.
#   A single-name pin is not stable on a box whose SoC is masked as one core name or the
#   other.  Measured: a WSL restart moved this box's reported part from 0xd85 (lscpu
#   "Cortex-X925") to 0xd87 ("Cortex-A725", all 20 vCPUs), the X925-only pin matched
#   nothing, and the box silently fell back to generic defaults — LLM_REGISTRY resolved
#   to a non-existent ~/.llm/models.conf, `so` reported "no models available", and the
#   gateway's default-model lookup failed.  asus-n1n-rtx-spark now names both.
# Module Version: 22
#   v22 (2026-12-08): TAC_SWEEP_PRIMARY joins the cleared and exported set.  The hosted lane a
#   sweep moves the fleet to is a per-box fact (this box's openclaw config declares the provider
#   `cheaperinference-deepseek-flash`, the Dell's does not), so a repo default alone makes every
#   sweep on one box fail with "Unknown model provider" while warning that agents will be denied
#   a lane they already are not using.  Measured 2026-12-08 in the autotune-20261208-174402 log.
# Module Version: 21
#   v21 (2026-11-30): LLAMA_CTX_WINDOW and LLAMA_MAX_CTX_SIZE join the cleared and exported
#   profile-owned set, so context_window / max_context_window reach tools/box/profiles.py
#   and the scan/autotune first-guess from each box's own conf (131072/262144 on
#   asus-n1n-rtx-spark, 20480/65536 on intel-xe-cuda).
# Module Version: 20
#   v20 (2026-11-25): LLAMA_MAX_PROBE_CTX joins the cleared and exported profile-owned set
#   so each box's autotune context probe ceiling (262144 on asus-n1n-rtx-spark, 65536 on
#   intel-xe-cuda) reaches child autotune shells without leaking across profile switches.
# Module Version: 19
#   v19 (2026-11-24): LLAMA_BUILD_DIR joins the CLEARED set.  v12 exported it but never
#   cleared it, so a parent shell's tree won the profile's `:=` and this file cleared the
#   very knobs it documents as profile facts.  The tree is the path that goes MISSING on
#   purpose: llm-build (and the monthly rebuild) rename build-cuda/ to
#   build-cuda.prev-<commit> for the 40-60 min compile, so a child shell started in that
#   window inherited a tree that was not there and could serve a build nobody is maintaining.
# Module Version: 18
#   v18 (2026-11-18): the OpenCL (Xe) build lane joins the cleared+exported set —
#   LLAMA_OPENCL_ENABLE / _DIR / _ADRENO / _TARGET.  llm-build now builds that tree after
#   the CUDA one, and the switch is what keeps a CUDA-only box from growing the step.
# Module Version: 17
#   v17 (2026-11-18): the GPU INVENTORY is declared, and the pool probe stops guessing.
#   TAC_HOST_GPU_COUNT / TAC_HOST_CUDA_GPU_INDEX join the cleared+exported set; the XPS
#   states 2 (Intel Xe + RTX 3050 Ti) and the ASUS 1 (RTX Spark N1X).  tac_host_gpu_pool_bytes
#   read ONE column and took `head -1`, so a box with two NVIDIA devices would silently size
#   against whichever came first; it now reads every device line and REFUSES an ambiguous
#   answer unless the profile names the index.  The probe also moved after the conf is
#   sourced — the index it may need lives there, and no conf reads the pool during source.
# Module Version: 16
#   v16 (2026-11-18): LLAMA_CUDA_LANE_PORT joins the cleared and exported set.  It was
#   consumed by bin/gpu-busy.sh with THIS box's 18087 as a hardcoded default and declared
#   by no conf, so the probe asked the ASUS's chat port on the XPS as well — the same
#   class 124476a0 swept out of five other shared paths.  Each conf now names its own.
# Module Version: 15
#   v15 (2026-11-18): LLM_REGISTRY / LLM_DEFAULT_FILE / LLM_STATE_DIR leave the CLEARED set.
#   Clearing them made a caller's explicit value unexpressible: 01-constants:407-409 derive
#   all three with `:-` precisely so a fixture or operator can point them elsewhere
#   (measured 2026-10-30, "the assignment ignored a pre-set LLM_REGISTRY"), and the unset
#   at line 167 threw that value away BEFORE those lines ran.  So no test could
#   sandbox the registry by exporting LLM_REGISTRY: every case that tried wrote the live
#   store instead, which is why Alpha/Beta/Gamma fixture backups were accumulating in
#   ~/models/.llm/backups (measured 2026-11-18), and a one-row probe of mine overwrote
#   ~/models/active/models.conf.  These three are PATHS, not machine identity: the profile
#   confs already declare them with `:=` (asus-n1n-rtx-spark.conf:106-107), so an inherited
#   value is honoured by the conf itself — a shell cannot outlive its box.
# Module Version: 14
#   v14 (2026-11-16): TAC_HOST_BASELINE_MODEL joins the cleared and exported profile-owned
#   set — the model the fleet must RETURN to, which bin/fleet-model.sh prints when a sweep's
#   restore slot cannot answer.  It was one hardcoded literal (the arm64 box's CUDA row), so
#   on the x64 box the recovery message named a provider that does not exist there.
# Module Version: 13
#   v13 (2026-11-10): tac_host_profile_ids skips `*-quant-guide.conf` files in config/hosts.d
#   so host-specific quantization guides can reside alongside host profiles without being
#   enumerated as machine identities.
# Module Version: 12
#   v12 (2026-11-10): LLAMA_BUILD_DIR, LLAMA_CUDA_ARCH and LLAMA_CUDA_FA_QUANTS join the
#   exported profile-owned set so `llm-build` receives the host profile's build tree,
#   Blackwell `121a-real` target suffix and `all` FlashAttention quant list in every child shell.
# Module Version: 12
#   v12 (2026-11-10): TAC_HOST_RAM_AVAIL_BYTES — the HOST side of the same per-boot picture
#   (card bf92711c).  v8 exported the GPU pool; autotune sized every row from that alone and
#   the guest went to the kernel OOM killer with no log line naming it.  Both figures are now
#   taken in the SAME apply pass, so a run compares two readings of one moment instead of a
#   card figure from one source and a host figure from a shell that may be minutes older.
#   Deliberately NOT boot-cached: MemAvailable is load-dependent, and a cached copy would
#   hand every later shell the figure from boot, which is the opposite of what it measures.
# Module Version: 11
#   v11 (2026-11-05): LLAMA_LANE_KEEP_UNITS joins the clear/export set — it was omitted when
#   the always-on lane was introduced (01-constants v50), so a parent shell's copy survived the
#   `:=` and the lane table refreshed AROUND a stale guard.  Measured 17:20: a shell still held
#   llama-cuda-embeddinggemma-embed.service after the lane was renamed, `model use 1` matched no
#   keep entry and stopped the embedding lane, and the only report of it was the post-load
#   confirmation.  A guard that cannot match is worse than none: the operator believes memory
#   search is protected.
# Module Version: 10
#   v10 (2026-11-05): three profile facts join the clear/export set.  LLAMA_THREAD_CAP is
#   the per-host compute-thread ceiling (6 on the i9's six P-cores, 0 = no ceiling on a
#   homogeneous box); without it in the export set a child shell kept the default 6.  The
#   two census knobs (LLM_AUTOTUNE_CENSUS / ..._MAX_MIB) are the declared VRAM tenants a
#   measurement may share the card with; clearing them stops a parent shell's census from
#   describing a different box.
# Module Version: 9
#   v9 (2026-11-04): detection no longer NEEDS the GPU.  A profile may declare
#   TAC_HOST_PROFILE_CPU and is then matched on the CPU model (readable via lscpu with
#   no device access), outranking the arch/CUDA/render facts.  Measured on the arm64
#   runner, which reads cuda=0 in a bare environment and so matched no profile at all —
#   three BATS cases failed because install.sh refused.  An unreadable CPU refuses
#   rather than falling back to a device fact that may describe another box.
# Module Version: 8
#   v8 (2026-11-03): TAC_HOST_GPU_POOL_BYTES — the GPU-addressable pool, MEASURED once
#   per boot and exported. 11d used to clamp the card's figure to MemTotal on a
#   unified host; two boots hours apart showed why that is wrong (card 81920 MiB with
#   Windows at 46.5 GB, then 98304 MiB with Windows at 30.5 GB — the split MOVES), and
#   torch reported 110.5 GiB on the second, above the card, so the card is the
#   conservative bound. The value is cached per boot_id so only the first shell of a
#   boot pays for the probe; an unreadable card returns 1 and 11d keeps its own
#   fallback rather than inventing a number.
# Module Version: 7
#   v7 (2026-11-02): HF_HUB_CACHE joins HF_HOME in the cleared and exported profile-owned
#   facts. Pinning only HF_HOME would leave a second cache path in play, because the hub
#   cache follows HF_HUB_CACHE whenever it is set; both now name the box's model store, so
#   a download and the GGUF it becomes share one directory.
# Module Version: 6
#   v6 (2026-11-02): HF_HOME joins the cleared profile-owned facts and the exported set.
#   The arm64 box's profile now puts HuggingFace's cache inside its model store
#   ($HOME/models/active, Wayne), which makes HF_HOME a fact about the machine like
#   LLAMA_MODEL_DIR — but the global default in 01-constants.sh:526 uses `:-`, so a
#   parent console's exported ~/hf_cache would win forever in every child and the
#   per-box value would never apply. Measured before the clear: `HF_HOME=<parent value>`
#   survived `source env.sh`; after it, the profile's path wins and a box whose profile
#   declares none still falls through to ~/hf_cache unchanged.
# Module Version: 5
#   v5 (2026-11-01): LLM_REGISTRY / LLM_DEFAULT_FILE / LLM_STATE_DIR join the
#   cleared profile-owned facts.  The registry and tool-state home are per-box, so a
#   console-started window that exported the OLD box's ~/.llm values must not leak
#   them into a shell whose profile now points beside the store (measured 2026-11-01:
#   the agent's shell carried LLM_REGISTRY=~/.llm/models.conf after the move).
#   v4 (2026-11-01): four more profile-owned facts join the clear/export set —
#   LLAMA_CUDA_LANE_UNIT, LLAMA_GPU_FREE_THRESHOLD_MIB, LLM_AUTOTUNE_BASELINE_GAP_MAX and
#   LLAMA_CUDA_SERVER_BIN — so the heavy-job re-exec no longer drops them.
#   v3 (2026-10-30): the model store's shape and the memory model are profile facts —
#   TAC_HOST_PROFILE_MODEL_STORE_IS_MOUNT (a bind mount vs a plain directory) and
#   TAC_HOST_PROFILE_SHARED_MEMORY (the card's memory is the system pool).  Both are
#   cleared with the other profile-owned facts and exported with them.
#   v2 (2026-10-30): PROFILE-OWNED FACTS are cleared before the profile is sourced.
#   A console-started window exports its profile into every child, so the arm64
#   profile could not take effect in a shell that inherited the intel five-lane
#   table, sizing fallback and labels.  The documented operator knobs still win.
#   v1 (2026-10-29): first cut — host profile selection so one repo serves the
#   Intel x86_64 box and the ASUS arm64 box without sharing tuning, lanes,
#   model-store paths or labels between them.
# ==============================================================================

# Parameter expansion, not `dirname`: this file is sourced on EVERY shell start, and
# a subshell here would be a fork per shell.  arch.sh defines tac_host_arch.
# shellcheck source=/dev/null
source "${BASH_SOURCE[0]%/*}/arch.sh"

# tac_host_profile_root — the profile directory (overridable for tests and for a
# checkout kept outside REPO).  The absolute path is resolved once and cached: the
# resolver asks for it several times per shell.
tac_host_profile_root() {
    if [[ -n "${TAC_HOST_PROFILE_DIR:-}" ]]
    then
        printf '%s\n' "$TAC_HOST_PROFILE_DIR"
        return 0
    fi
    if [[ -z "${__TAC_HOST_PROFILE_ROOT_CACHE:-}" ]]
    then
        __TAC_HOST_PROFILE_ROOT_CACHE="$(cd "${BASH_SOURCE[0]%/*}/../config/hosts.d" && pwd)"
    fi
    printf '%s\n' "$__TAC_HOST_PROFILE_ROOT_CACHE"
}

# tac_host_profile_ids — every declared profile id, sorted, one per line.
tac_host_profile_ids() {
    local _root _f
    _root="$(tac_host_profile_root)" || return 2   # 2 = profile directory unreadable
    for _f in "$_root"/*.conf
    do
        [[ -f "$_f" ]] || continue
        _f="${_f##*/}"
        [[ "$_f" == *-quant-guide.conf ]] && continue
        printf '%s\n' "${_f%.conf}"
    done | sort
}

# tac_host_profile_file <id> — print the profile's path, or rc 1.
tac_host_profile_file() {
    local _id="${1:-}" _root _f
    _root="$(tac_host_profile_root)" || return 2   # 2 = profile directory unreadable
    [[ "$_id" =~ ^[a-z0-9][a-z0-9-]*$ ]] || return 1
    _f="$_root/$_id.conf"
    [[ -f "$_f" ]] || return 1
    printf '%s\n' "$_f"
}

# tac_host_profile_meta <file> <KEY> — one declared metadata value, quotes stripped.
# A read loop rather than sed/grep: this runs at shell start on every new shell.
tac_host_profile_meta() {
    local _file="${1:-}" _key="${2:-}" _line _value
    [[ -f "$_file" && -n "$_key" ]] || return 2   # 2 = no such profile file / no key
    while IFS= read -r _line || [[ -n "$_line" ]]
    do
        case "$_line" in
            "$_key"=*)
                _value="${_line#*=}"
                _value="${_value%\"}"
                _value="${_value#\"}"
                printf '%s\n' "$_value"
                return 0
                ;;
            *) ;;   # every other line (comment, blank, another key) is not this key
        esac
    done < "$_file"
    return 1
}

# tac_host_cpu — this machine's CPU model, a DEVICE-INDEPENDENT identity.
#
# `arch + cuda + render` reads the GPU, and a CI runner in a bare environment cannot
# always see the card.  Measured 2026-11-04 on the arm64 runner: detection read
# `arch=aarch64 cuda=0 render=1`, matched no profile, and install.sh refused — three
# BATS cases failed — while the SAME box in an interactive shell read cuda=1 and matched.
# A box's CPU model is readable through /proc and lscpu with no device access, so a
# profile that declares TAC_HOST_PROFILE_CPU is matched on that identity and the GPU
# facts are not consulted at all.
#
# TAC_HOST_CPU_OVERRIDE states it directly — the suite's seam, and the escape for a box
# whose CPU string cannot be read.
tac_host_cpu() {
    if [[ -n "${TAC_HOST_CPU_OVERRIDE:-}" ]]
    then
        printf '%s\n' "$TAC_HOST_CPU_OVERRIDE"
        return 0
    fi
    local _cpu=""
    if command -v lscpu >/dev/null 2>&1
    then
        # swallow-ok: a best-effort probe guarded by `command -v`; an unreadable lscpu leaves _cpu empty, and every caller treats an empty id as "cannot identify this box" and refuses
        _cpu="$(lscpu 2>/dev/null | sed -n 's/^Model name: *//p' | head -n 1)"
    fi
    if [[ -z "$_cpu" && -r /proc/cpuinfo ]]
    then
        _cpu="$(sed -n 's/^model name[[:space:]]*: //p' /proc/cpuinfo | head -n 1)"
        [[ -n "$_cpu" ]] || _cpu="$(sed -n 's/^Hardware[[:space:]]*: //p' /proc/cpuinfo | head -n 1)"
    fi
    printf '%s\n' "$_cpu"
}

# tac_host_facts — this machine as `arch cuda render` (each 0/1 except arch).
# CUDA is a driver/tool test, not a model list: nvidia-smi on PATH or a device
# node.  A render node is the directory pyopencl/Xe enumerate from.
# TAC_HOST_FACTS_OVERRIDE ("arch cuda render") states the facts directly — the seam
# the suite uses, and the escape for a box whose detection is wrong.
tac_host_facts() {
    local _arch="" _cuda=0 _render=0
    if [[ -n "${TAC_HOST_FACTS_OVERRIDE:-}" ]]
    then
        printf '%s\n' "$TAC_HOST_FACTS_OVERRIDE"
        return 0
    fi
    case "${HOSTTYPE:-}" in
        x86_64|amd64|x64) _arch="x86_64" ;;
        aarch64|arm64)    _arch="aarch64" ;;
        *) ;;   # empty or exotic HOSTTYPE: fall back to uname below
    esac
    if [[ -z "$_arch" ]]
    then
        _arch="$(tac_host_arch)" || return 2   # 2 = unsupported architecture
    fi
    if command -v nvidia-smi >/dev/null 2>&1 \
       || [[ -e /dev/nvidiactl || -e /dev/nvidia0 ]]
    then
        _cuda=1
    fi
    if [[ -d /dev/dri ]]
    then
        _render=1
    fi
    printf '%s %s %s\n' "$_arch" "$_cuda" "$_render"
}

# tac_host_profile_match <id> <arch> <cuda> <render> — rc 0 when the profile
# describes this machine.  An unset CUDA/RENDER line means "this profile does not
# care", which is how a profile stays matchable on a box whose iGPU presence is
# not known yet.
tac_host_profile_match() {
    local _id="${1:-}" _arch="${2:-}" _cuda="${3:-}" _render="${4:-}"
    local _file _parch _pcuda _prender
    _file="$(tac_host_profile_file "$_id")" || return 2   # 2 = no such profile
    _parch="$(tac_host_profile_meta "$_file" TAC_HOST_PROFILE_ARCH)" || return 2   # 2 = profile declares no arch
    # A DECLARED CPU IDENTITY outranks the GPU facts, because the GPU is exactly what a
    # runner may not be able to see (measured 2026-11-04: cuda=0 on the arm64 runner, so
    # no profile matched and install.sh refused).  A profile without this key keeps the
    # arch/CUDA/render match unchanged.
    local _pcpu _cpu_lc _pcpu_lc _alt _hit=0
    if _pcpu="$(tac_host_profile_meta "$_file" TAC_HOST_PROFILE_CPU)"
    then
        [[ "$_parch" == "$_arch" ]] || return 1
        _cpu_lc="$(tac_host_cpu | tr '[:upper:]' '[:lower:]')"
        # An unreadable CPU refuses rather than falling back to the device facts: a
        # wrong profile silently applies another box's lanes and tuning.
        [[ -n "$_cpu_lc" ]] || return 1
        # `A|B` names the core names this box's SoC may be masked as, ANY of which
        # identifies it.  A single-name pin is not stable here: the GB10 superchip
        # holds 10x Cortex-X925 + 10x Cortex-A725, and the hypervisor masks all 20
        # vCPUs as one of them — measured 2026-12-15, when a WSL restart moved the
        # reported part from 0xd85 (X925) to 0xd87 (A725) and the X925-only pin made
        # the whole box fall back to generic defaults (no model store, no lane).
        while IFS= read -r _alt
        do
            _alt="$(printf '%s' "$_alt" | tr '[:upper:]' '[:lower:]')"
            [[ -n "$_alt" ]] || continue
            if [[ "$_cpu_lc" == *"$_alt"* ]]
            then
                _hit=1
                break
            fi
        done < <(printf '%s\n' "$_pcpu" | tr '|' '\n')
        (( _hit == 1 )) || return 1
        return 0
    fi
    _pcuda="$(tac_host_profile_meta "$_file" TAC_HOST_PROFILE_CUDA)" || _pcuda="any"
    _prender="$(tac_host_profile_meta "$_file" TAC_HOST_PROFILE_RENDER)" || _prender="any"
    [[ "$_parch" == "$_arch" ]] || return 1
    [[ "$_pcuda" == "any" || "$_pcuda" == "$_cuda" ]] || return 1
    [[ "$_prender" == "any" || "$_prender" == "$_render" ]] || return 1
    return 0
}

# tac_host_profile_detect — the profile this machine's facts select.
# rc 2 = none (the facts are printed on stderr), rc 3 = more than one (every
# candidate is named).  Both refuse rather than pick.
tac_host_profile_detect() {
    local _facts _arch _cuda _render _id _matches=()
    _facts="$(tac_host_facts)" || return 2   # 2 = this machine's facts are unreadable
    read -r _arch _cuda _render <<< "$_facts"
    while IFS= read -r _id
    do
        [[ -n "$_id" ]] || continue
        if tac_host_profile_match "$_id" "$_arch" "$_cuda" "$_render"
        then
            _matches+=("$_id")
        fi
    done < <(tac_host_profile_ids)

    case "${#_matches[@]}" in
        0)
            printf 'host-profile: no profile matches this host (arch=%s cuda=%s render=%s)\n' \
                "$_arch" "$_cuda" "$_render" >&2
            printf 'host-profile: add config/hosts.d/<id>.conf, or record the id in ~/.llm/host-profile\n' >&2
            return 2   # 2 = no profile matches this machine
            ;;
        1)
            printf '%s\n' "${_matches[0]}"
            return 0
            ;;
        *)
            printf 'host-profile: %s profiles match this host: %s\n' \
                "${#_matches[@]}" "${_matches[*]}" >&2
            printf 'host-profile: refusing to guess — set LLM_HOST_PROFILE or ~/.llm/host-profile\n' >&2
            return 3   # 3 = ambiguous: more than one profile matches
            ;;
    esac
}

# tac_host_profile_override — the id an operator recorded for this box, if any.
tac_host_profile_override() {
    local _file="${TAC_HOST_PROFILE_FILE:-$HOME/.llm/host-profile}" _line
    if [[ -n "${LLM_HOST_PROFILE:-}" ]]
    then
        printf '%s\n' "$LLM_HOST_PROFILE"
        return 0
    fi
    [[ -f "$_file" ]] || return 1
    while IFS= read -r _line || [[ -n "$_line" ]]
    do
        _line="${_line%%#*}"
        _line="${_line//[[:space:]]/}"
        [[ -n "$_line" ]] || continue
        printf '%s\n' "$_line"
        return 0
    done < "$_file"
    return 1
}

# tac_host_profile_selected — override first, detection second.  An override that
# names no profile is REFUSED here: a typo must not silently fall back to
# detection and run the wrong box's tuning.
tac_host_profile_selected() {
    local _id
    if _id="$(tac_host_profile_override)"
    then
        if ! tac_host_profile_file "$_id" >/dev/null
        then
            printf 'host-profile: unknown profile "%s" (available: %s)\n' \
                "$_id" "$(tac_host_profile_ids | tr '\n' ' ')" >&2
            return 2   # 2 = unknown profile id (a typo never falls back to detection)
        fi
        printf '%s\n' "$_id"
        return 0
    fi
    tac_host_profile_detect
}

# tac_host_profile_apply — source the selected profile and export what the rest of
# the console reads.  When no profile applies it says so ONCE, sets
# TAC_HOST_PROFILE=generic and TAC_HOST_PROFILE_MATCHED=0, and returns 0: a shell
# must not fail to open because a box is unrecognised (its generic defaults below
# still work), and callers that need strictness — the installer — ask
# tac_host_profile_selected instead.  TAC_HOST_PROFILE_MATCHED is the signal.
#
# Profile files use `: "${VAR:=value}"` so an explicit environment value still
# wins, and the applier marks each export as set by the profile only when the
# profile actually declared it.
#
# PROFILE-OWNED FACTS are cleared before the profile is sourced.  They are not
# user knobs: they describe a machine.  An exported value inherited from a parent
# shell is a SNAPSHOT of whichever profile that shell resolved, so letting it win
# hands this process a foreign box's lanes, labels or sizing fallback — measured
# 2026-10-30, when a console-started window exported the intel profile's five-lane
# table into every child and the arm64 profile could no longer take effect.  The
# documented knobs (LLAMA_DRIVE_ROOT, LLAMA_GPU_LAYERS, LLAMA_CPU_THREADS,
# LLAMA_FIT_TARGET_MB, LLAMA_CACHE_RAM_MB) are deliberately NOT cleared: those are
# the values an operator is told to export.
# tac_host_gpu_pool_bytes — the GPU-addressable pool for THIS boot, in bytes; 1 when
# the card cannot be read.  Measured, never assumed: the OS/GPU split is made at boot
# and it moves (81920 MiB with Windows at 46.5 GB on the 2026-11-02 boot; 98304 MiB
# with Windows at 30.5 GB on 2026-11-03), so a constant would be stale after one
# restart.  Cached per boot_id, so only the first shell of a boot pays for the
# nvidia-smi call; an unwritable cache costs one re-probe per shell and nothing else,
# which is why that write is not fatal — but an unreadable CARD is reported as a
# failure so the caller keeps its own fallback instead of sizing against a guess.
tac_host_gpu_pool_bytes() {
    local _cache _boot _mb _cb _cv
    _cache="${TAC_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tactical-console}/gpu-pool"
    # No boot_id only costs the cache: the probe below still answers and the write is
    # skipped, so the worst case is one nvidia-smi call per shell.
    # swallow-ok: boot_id is optional — the probe is the answer, the file is only speed
    _boot="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)" || _boot=""
    if [[ -n "$_boot" && -r "$_cache" ]]
    then
        # A short or unreadable cache line is a MISS, decided by the two checks below;
        # this file is not under `set -e`, so a non-zero read needs no `|| true`.
        read -r _cb _cv < "$_cache"
        if [[ "$_cb" == "$_boot" && "${_cv:-}" =~ ^[0-9]+$ ]]
        then
            printf '%s\n' "$_cv"
            return 0
        fi
    fi
    # EVERY device line, not `head -1`: a box with two NVIDIA cards must not silently size
    # against whichever nvidia-smi listed first.  One line is unambiguous and needs no
    # index; several are refused unless the profile names the device.
    local -a _lines=()
    # swallow-ok: an nvidia-smi failure is reported by the `return 1` below
    mapfile -t _lines < <(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits 2>/dev/null)
    local _want=""
    if (( ${#_lines[@]} == 0 ))
    then
        return 1
    elif (( ${#_lines[@]} == 1 ))
    then
        _mb="${_lines[0]// /}"
    else
        _want="${TAC_HOST_CUDA_GPU_INDEX:-}"
        if [[ ! "$_want" =~ ^[0-9]+$ ]] || (( _want >= ${#_lines[@]} ))
        then
            # Refusing is the point: several cards and no declaration is exactly the guess
            # this function used to make.  The caller keeps its own fallback.
            printf '[tac] gpu pool: %d NVIDIA devices and no usable TAC_HOST_CUDA_GPU_INDEX in this profile\n' \
                   "${#_lines[@]}" >&2
            return 1
        fi
        _mb="${_lines[_want]// /}"
    fi
    [[ "$_mb" =~ ^[0-9]+$ ]] || return 1
    if [[ -n "$_boot" ]]
    then
        # Failures here are NOT suppressed: an unwritable state dir costs a re-probe per
        # shell and nothing else, but it usually means something larger is broken (the
        # same directory holds LLM_STATE_DIR), so bash's own message is worth seeing.
        mkdir -p "${_cache%/*}"
        printf '%s %s\n' "$_boot" "$(( _mb * 1048576 ))" > "$_cache"
    fi
    printf '%s\n' "$(( _mb * 1048576 ))"
}

# tac_host_ram_avail_bytes — guest MemAvailable, in bytes, read NOW.
# Unlike tac_host_gpu_pool_bytes this is NOT cached: a card's total is fixed for the boot,
# while available RAM changes with every process that starts.  The cache there exists to
# save an nvidia-smi fork; here a cached value would be a stale number that can REFUSE or
# ADMIT a run on evidence from hours ago.  Returns 1 when /proc/meminfo cannot be read, so
# the caller keeps its own fallback instead of sizing against a guess.
tac_host_ram_avail_bytes() {
    local _line _key _val _kb=""
    if [[ -r /proc/meminfo ]]
    then
        while IFS= read -r _line
        do
            _key="${_line%%:*}" _val="${_line#*:}"
            if [[ "$_key" == "MemAvailable" ]]
            then
                _val="${_val//[[:space:]]/}"
                _kb="${_val%kB}"
                break
            fi
        done < /proc/meminfo
    fi
    [[ "$_kb" =~ ^[0-9]+$ ]] || return 1
    printf '%s\n' "$(( _kb * 1024 ))"
}

# tac_host_profile_apply — clear the profile-owned facts, select a profile, source it and
# export what the rest of the console reads.  Called once per shell.
tac_host_profile_apply() {
    local _id _file _facts _arch _cuda _render _pool _ram
    # Caller PATH overrides, stashed across the clear below (v26): restored
    # after the conf unless it declares BASALT_ENABLE=0.
    local _basalt_bin="${BASALT_BIN:-}" _basalt_pack="${BASALT_PACK:-}"
    unset LLAMA_LANE_SPECS LLAMA_LANE_KEEP_UNITS LLAMA_CUDA_LANE_UNIT LLAMA_CUDA_LANE_PORT \
          TAC_HOST_GPU_COUNT TAC_HOST_CUDA_GPU_INDEX \
          LLAMA_OPENCL_ENABLE LLAMA_OPENCL_DIR LLAMA_OPENCL_ADRENO LLAMA_OPENCL_TARGET \
          LLAMA_GPU_FREE_THRESHOLD_MIB \
          LLAMA_CTX_WINDOW LLAMA_MAX_CTX_SIZE \
          LLM_AUTOTUNE_BASELINE_GAP_MAX LLM_AUTOTUNE_CENSUS LLM_AUTOTUNE_CENSUS_MAX_MIB \
          LLAMA_THREAD_CAP LLAMA_BUILD_DIR LLAMA_CUDA_SERVER_BIN LLM_SERVICE_PORT \
          TAC_HOST_PRIMARY_LANE \
          VRAM_TOTAL_BYTES_FALLBACK TAC_HOST_GPU_LABEL TAC_HOST_IGPU_LABEL \
          TAC_HOST_PROFILE_XE TAC_HOST_PROFILE_DESCRIPTION \
          TAC_HOST_PROFILE_SHARED_MEMORY TAC_HOST_PROFILE_MODEL_STORE_IS_MOUNT \
          LLAMA_MODEL_DIR LLAMA_ARCHIVE_DIR \
          HF_HOME HF_HUB_CACHE \
          TAC_SWEEP_PRIMARY BASALT_ENABLE BASALT_BIN BASALT_PACK \
          TAC_HOST_BASELINE_MODEL LLAMA_CUDA_ARCH LLAMA_CUDA_FA_QUANTS \
          LLAMA_QUANT_GUIDE_REL QUANT_GUIDE
    # LLAMA_MAX_PROBE_CTX likewise NOT cleared (v24): explicit caller ceiling wins.
    # LLM_REGISTRY / LLM_DEFAULT_FILE / LLM_STATE_DIR are deliberately NOT cleared here
    # (v15): they are PATHS, not machine facts, and the confs declare them with `:=`.
    # Clearing them discarded a caller's explicit value before 01-constants:407-409 could
    # honour it, so no test could sandbox the registry — see the v15 changelog above.
    # Measured per boot.  DELIBERATELY NOT in the clear list above: those clear because a
    # profile constant describes a machine identity, so a parent's value is a foreign
    # box's fact.  This is a per-boot MEASUREMENT, and no shell can outlive the boot it
    # was started in, so inheritance within a boot is the same number — while clearing it
    # would discard a caller's explicit value (a fallback path, a test, an operator).
    # MOVED BELOW the conf (v17): the probe may need TAC_HOST_CUDA_GPU_INDEX, which the
    # profile declares, and no conf reads the pool while it is being sourced.
    # The HOST figure, taken in the same pass as the pool above.  Overwritten rather than
    # `:=`: this is a live measurement, so an inherited copy describes an earlier moment in
    # this shell's ancestry, and the whole point of pairing the two is that they are read
    # together.  A caller that needs to state the figure (a test, an operator) still wins by
    # exporting TAC_HOST_RAM_AVAIL_BYTES before the profile loads, exactly as with the pool.
    if [[ ! "${TAC_HOST_RAM_AVAIL_BYTES:-}" =~ ^[0-9]+$ ]] && _ram="$(tac_host_ram_avail_bytes)"
    then
        TAC_HOST_RAM_AVAIL_BYTES="$_ram"
    fi
    [[ "${TAC_HOST_RAM_AVAIL_BYTES:-}" =~ ^[0-9]+$ ]] && export TAC_HOST_RAM_AVAIL_BYTES
    _facts="$(tac_host_facts)" || _facts=""
    if [[ -n "$_facts" ]]
    then
        read -r _arch _cuda _render <<< "$_facts"
        TAC_HOST_ARCH="$_arch"; export TAC_HOST_ARCH
        TAC_HOST_CUDA="$_cuda"; export TAC_HOST_CUDA
        TAC_HOST_RENDER_NODE="$_render"; export TAC_HOST_RENDER_NODE
    fi

    if ! _id="$(tac_host_profile_selected)"
    then
        TAC_HOST_PROFILE="generic"
        TAC_HOST_PROFILE_MATCHED=0
        export TAC_HOST_PROFILE TAC_HOST_PROFILE_MATCHED
        if [[ -z "${__TAC_HOST_PROFILE_WARNED:-}" ]]
        then
            printf '[tac] host profile: none selected — generic defaults in use (see tools/host-profile.sh)\n' >&2
            __TAC_HOST_PROFILE_WARNED=1
        fi
        # No profile declared Basalt off, so a caller's explicit paths stand.
        [[ -n "$_basalt_bin" ]] && { BASALT_BIN="$_basalt_bin"; export BASALT_BIN; }
        [[ -n "$_basalt_pack" ]] && { BASALT_PACK="$_basalt_pack"; export BASALT_PACK; }
        # No profile to name a device, so this is the old single-line read: it answers on a
        # one-card box and refuses on a multi-card one instead of guessing there either.
        if _pool="$(tac_host_gpu_pool_bytes)"
        then
            : "${TAC_HOST_GPU_POOL_BYTES:=$_pool}"
            export TAC_HOST_GPU_POOL_BYTES
        fi
        return 0
    fi

    _file="$(tac_host_profile_file "$_id")" || return 1
    # shellcheck source=/dev/null
    source "$_file"

    # v26: an explicit caller path beats the conf's `:=` default — except on
    # a BASALT_ENABLE=0 profile, where a parent shell's ASUS paths are stale
    # facts about another box and stay cleared (the Dell audit's point).
    if [[ "${BASALT_ENABLE:-}" == "0" ]]
    then
        unset BASALT_BIN BASALT_PACK
    else
        [[ -n "$_basalt_bin" ]] && BASALT_BIN="$_basalt_bin"
        [[ -n "$_basalt_pack" ]] && BASALT_PACK="$_basalt_pack"
    fi

    TAC_HOST_PROFILE="$_id"
    TAC_HOST_PROFILE_MATCHED=1
    export TAC_HOST_PROFILE TAC_HOST_PROFILE_MATCHED
    # The per-boot pool, now that the profile can name the device it should read.
    if _pool="$(tac_host_gpu_pool_bytes)"
    then
        : "${TAC_HOST_GPU_POOL_BYTES:=$_pool}"
        export TAC_HOST_GPU_POOL_BYTES
    fi
    export LLAMA_DRIVE_ROOT LLAMA_GPU_LAYERS LLAMA_FIT_TARGET_MB \
           LLAMA_CACHE_RAM_MB LLAMA_LANE_SPECS LLAMA_LANE_KEEP_UNITS LLAMA_CUDA_LANE_UNIT \
           LLAMA_CUDA_LANE_PORT \
           TAC_HOST_GPU_COUNT TAC_HOST_CUDA_GPU_INDEX \
           LLAMA_OPENCL_ENABLE LLAMA_OPENCL_DIR LLAMA_OPENCL_ADRENO LLAMA_OPENCL_TARGET \
           LLAMA_GPU_FREE_THRESHOLD_MIB LLAMA_MAX_PROBE_CTX \
           LLAMA_CTX_WINDOW LLAMA_MAX_CTX_SIZE LLM_AUTOTUNE_BASELINE_GAP_MAX \
           LLM_AUTOTUNE_CENSUS LLM_AUTOTUNE_CENSUS_MAX_MIB LLAMA_THREAD_CAP \
           LLAMA_CUDA_SERVER_BIN LLM_SERVICE_PORT \
           LLAMA_MODEL_DIR LLAMA_ARCHIVE_DIR \
           LLAMA_BUILD_DIR LLAMA_CUDA_ARCH LLAMA_CUDA_FA_QUANTS \
           LLM_REGISTRY LLM_STATE_DIR \
           HF_HOME HF_HUB_CACHE \
           TAC_HOST_PRIMARY_LANE VRAM_TOTAL_BYTES_FALLBACK TAC_HOST_GPU_LABEL \
           TAC_HOST_BASELINE_MODEL TAC_SWEEP_PRIMARY \
           TAC_HOST_IGPU_LABEL TAC_HOST_PROFILE_XE TAC_HOST_PROFILE_DESCRIPTION \
           TAC_HOST_PROFILE_SHARED_MEMORY TAC_HOST_PROFILE_MODEL_STORE_IS_MOUNT \
           BASALT_ENABLE BASALT_BIN BASALT_PACK
    # The quant guide is a PATH, and `""` is meaningful (this host has no guide),
    # so an empty value is exported as empty rather than skipped.
    QUANT_GUIDE=""
    if [[ -n "${LLAMA_QUANT_GUIDE_REL:-}" ]]
    then
        QUANT_GUIDE="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/${LLAMA_QUANT_GUIDE_REL}"
    fi
    export QUANT_GUIDE
    return 0
}

# tac_host_unit_profile <unit-file> — the profile a systemd unit belongs to, from
# its `# install-profile: <id>` line.  No line means `any` (shared infrastructure:
# watchdogs, timers, samplers).  install.sh uses this so a box never links a lane
# it cannot serve.
tac_host_unit_profile() {
    local _file="${1:-}" _line
    [[ -f "$_file" ]] || return 2   # 2 = no such unit file
    while IFS= read -r _line || [[ -n "$_line" ]]
    do
        case "$_line" in
            '# install-profile:'*)
                _line="${_line#*:}"
                _line="${_line//[[:space:]]/}"
                printf '%s\n' "${_line:-any}"
                return 0
                ;;
            *) ;;   # not the marker line: keep reading
        esac
    done < "$_file"
    printf 'any\n'
}

# end of file
