#!/usr/bin/env bash
# shellcheck shell=bash
# ==============================================================================
# _tac-lib-gpu.sh — GPU VRAM census, baseline verdict, and adapter health helpers.
# ==============================================================================
# Sourced by bin/_tac-bin-lib.sh; sets no shell options of its own.
#
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 4
#   v4 (2026-12-28): document _tac_cuda_cycle_check() directly above definition (§18.3 9.5).
#   v3 (2026-12-26): _tac_cuda_cycle_bump refuses by name when the
#     ledger lock cannot be taken, instead of charging unlocked —
#     an unlocked read->rename can overwrite a locked charger's
#     increment, losing more than the one cycle a named refusal
#     loses (audit batch C).
#   v2 (2026-12-23): _tac_cuda_cycle_file/_tac_cuda_cycles/
#     _tac_cuda_cycle_bump — the ONE ledger writer.  The bump is flock +
#     tmp-rename, so concurrent spawns cannot lose a charge or leave a
#     torn count; bench/eval launches charge through it (11e v241) and
#     autotune-model.sh delegates its _bump_cuda_cycle to it.
#   v1 (2026-12-10): extracted GPU VRAM probing, census/baseline verdicts, and
#     dxgkrnl/CUDA cycle/stall health checks from bin/_tac-bin-lib.sh v57.
# ==============================================================================

# _tac_gpu_used_mib — the MOST-used card's used VRAM in MiB, or EMPTY when the card
# cannot be read.  MULTI-GPU SAFE (the query prints one line per card, and a bare
# numeric test on the multi-line value never matches) and deliberately NOT silenced:
# an unreadable card is not evidence of a free one, so every caller reads empty as
# "not free" and fails closed.
#
# TAC_SMI_BIN is the seam.  `timeout` execs a BINARY, so a caller's shell FUNCTION
# named nvidia-smi is invisible to it — measured 2026-11-06: tests/unit/57's
# `nvidia-smi() { printf '100\n'; }` doubles were bypassed by the timeout wrapper
# (added with the wedged-card fix), every "gate opens" control read the real card and
# failed, and the fail-closed cases passed vacuously.  A path in TAC_SMI_BIN is exec'd
# exactly as the resolved name was; unset keeps normal PATH resolution.
_tac_gpu_used_mib() {
    local _smi="${TAC_SMI_BIN:-nvidia-smi}"
    # swallow-ok: the READING is the output, not the status — an nvidia-smi that fails leaves it EMPTY, and every caller treats empty as "not free" and fails closed, so its stderr adds nothing.
    timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "$_smi" --query-gpu=memory.used --format=csv,noheader,nounits 2>/dev/null \
        | tr -d ' ' \
        | awk 'BEGIN{m=-1} /^[0-9]+$/{if ($1+0>m) m=$1+0} END{if (m<0) print ""; else print m}'
}

# _tac_gpu_free_mib — the MOST-constrained card's free VRAM in MiB, or EMPTY when unreadable.
# Multi-GPU safe (minimum free across devices) and honours TAC_SMI_BIN for hermetic tests.
_tac_gpu_free_mib() {
    local _smi="${TAC_SMI_BIN:-nvidia-smi}"
    # swallow-ok: an unreadable card leaves stdout empty, and callers treat empty as unknown/fail-closed
    timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "$_smi" --query-gpu=memory.free --format=csv,noheader,nounits 2>/dev/null \
        | tr -d ' ' \
        | awk 'BEGIN{m=-1} /^[0-9]+$/{if (m<0 || $1+0<m) m=$1+0} END{if (m<0) print ""; else print m}'
}

# _tac_gpu_wait_foreign_clear [timeout_s] [poll_s] — 0 when NO FOREIGN holder has the
# card, 1 when the bound expires (or the detector cannot run: fail CLOSED).
#
# The detector is bin/gpu-busy.sh, the one that already exists.  ITS INVOCATION, read
# from the tool rather than guessed: `--json` prints {"busy":…,"reasons":[…]} and the
# EXIT CODE is the contract (0 = no foreign holder, 1 = held); a BARE invocation prints
# nothing and gives only the exit code, which is why a bare call told us nothing.  It
# excludes our own fleet's servers (LLAMA_CUDA_SERVER_BIN / LLAMA_XE_SERVER_BIN,
# matched on /proc/PID/exe), so OUR lane holding ~3.4 GiB reads FREE — the distinction
# a VRAM threshold cannot make.  Override the path for a sandbox with TAC_GPU_BUSY_SH.
_tac_gpu_wait_foreign_clear() {
    local _timeout="${1:-${TAC_GPU_WAIT_TIMEOUT:-600}}" _poll="${2:-${TAC_GPU_WAIT_POLL:-5}}"
    local _sh="${TAC_GPU_BUSY_SH:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/gpu-busy.sh}"
    local _waited=0 _json _rc
    while :; do
        if [[ ! -x "$_sh" ]]
        then
            log "gpu-wait: cannot run $_sh — failing CLOSED (cannot tell = not free)"
            return 1
        fi
        # swallow-ok: the EXIT CODE is the contract and is checked immediately below; stderr is not part of it, and the JSON is only the message.
        _json="$("$_sh" --json 2>/dev/null)"
        _rc=$?
        if (( _rc == 0 ))
        then
            log "gpu-wait: no foreign holder after ${_waited}s"
            return 0
        fi
        log "gpu-wait: waiting (${_waited}s): ${_json:-<no reading>}"
        if (( _waited >= _timeout ))
        then
            log "gpu-wait: EXHAUSTED after ${_waited}s — still held: ${_json:-<no reading>}; NOT proceeding"
            return 1
        fi
        sleep "$_poll"
        _waited=$(( _waited + _poll ))
    done
}

# _tac_gpu_wait_used_below <max_mib> <timeout_s> [poll_s] — 0 when the MOST-used card
# is strictly under <max_mib> MiB used, 1 otherwise.
#
# Call this ONLY AFTER our lane is suspended: the bound is chosen so it is satisfiable
# once our own ~3.4 GiB is gone (e.g. 800), and it is unsatisfiable while our lane still
# holds the card — which is exactly how the 5.6 h poll happened.
#
# An UNREADABLE card fails CLOSED immediately: the caller has already taken the hold and
# needs PROOF the card freed, so "cannot tell" must never read as "free".  Exhaustion
# returns non-zero with the LAST READING in the message — it never falls through,
# because a wait that ends by proceeding is how a run lands on an occupied card.
_tac_gpu_wait_used_below() {
    local _max="$1" _timeout="$2" _poll="${3:-2}" _used _waited=0
    while :; do
        _used="$(_tac_gpu_used_mib)"
        if [[ ! "$_used" =~ ^[0-9]+$ ]]
        then
            log "gpu-wait: cannot read used VRAM (last: '${_used:-<empty>}') after ${_waited}s — failing CLOSED"
            return 1
        fi
        if (( _used < _max ))
        then
            log "gpu-wait: card free — ${_used} MiB used < ${_max} MiB (after ${_waited}s)"
            return 0
        fi
        if (( _waited >= _timeout ))
        then
            log "gpu-wait: card did NOT free within ${_timeout}s" \
                "(last: ${_used} MiB used, need < ${_max}) — NOT proceeding"
            return 1
        fi
        sleep "$_poll"
        _waited=$(( _waited + _poll ))
    done
}

# ── The VRAM BASELINE — who may be resident while we measure? ────────────────
#
# WHY IT LIVES HERE (2026-11-05).  The row script and BOTH batch wrappers need the
# same answer, and only this file is sourced by all three.  `scripts/11d-llm-gpu.sh`
# is a profile module the wrappers do not load.
#
# THE QUESTION IT ANSWERS.  A byte bound ("is the card empty?") cannot express a box
# with a permanent tenant: this box keeps its embedding lane (LLAMA_LANE_KEEP_UNITS),
# and driver + lane measured 4094 MiB against a 3500 MiB bound, so every autotune and
# bench aborted before its first row (2026-11-05 15:10:18; again 2026-11-04 13:23).
# Raising the bound is not the fix — it silently admits a real serving lane.  The
# census asks the actual question: WHICH processes are resident, and are they allowed?
#
# IDENTITY IS THE PROCESS TABLE, NOT nvidia-smi.  On WSL2 dxgkrnl, `nvidia-smi
# --query-compute-apps` answers "No running processes found" even at 36 GiB used
# (measured 2026-11-05), so a census built on it has no holders to check.  Every
# llama-server process is enumerated by /proc/PID/exe (a command line can be forged,
# an exe cannot), and its unit is the LEAF .service of /proc/PID/cgroup.
#
# TWO MODES:
#   exclusive (no census) — free must sit within LLM_AUTOTUNE_BASELINE_GAP_MAX of the
#     card total.  Right for a box with no resident tenant.
#   census (LLM_AUTOTUNE_CENSUS set) — every derived holder must be named, and the
#     whole-card gap must sit within LLM_AUTOTUNE_CENSUS_MAX_MIB.  A pass is
#     CONTENDED: it prints and records baseline=census, so no summary can present its
#     TPS beside a clean-room row.

# _tac_cgroup_unit <cgroup-path> — the LEAF .service in a cgroup path, or empty.
#
# The FIRST match is the wrong one: a user unit's path is
# /user.slice/user-1000.slice/user@1000.service/app.slice/llama-....service, and
# `head -1` answers user@1000.service.  Measured 2026-11-05 in a real refusal:
# "pid 242004 user@1000.service".  Pure: a string in, a unit out.
_tac_cgroup_unit() {
    local _cg="${1:-}" _u=""
    [[ -n "$_cg" ]] || return 0
    # swallow-ok: no .service segment means a non-systemd process; the census reads an empty unit as unlisted
    _u="$(printf '%s' "$_cg" | grep -o '[^/]*\.service' | tail -n 1 || true)"
    printf '%s\n' "$_u"
}

# _tac_cuda_server_pids — pids whose /proc/PID/exe names a CUDA llama-server.
#
# ONE definition (scripts/11d's __llm_cuda_server_pids is now a delegate), because
# the two copies disagreed: this one matched ANY llama-server, including the Xe
# embed lane built under build-opencl, while 11d's excluded it — so the same Xe
# process was a card holder for one consumer and not for the other.
#
# _tac_cuda_lane_unit — THIS box's CUDA lane, from its host profile; empty when unresolved.
#
# One question, one definition, because the same answer had been hardcoded as the DELL
# XPS's lane in five shared call sites (bin/autotune-rows.sh, bin/bench-rows.sh,
# scripts/run-autotune-batch.sh, scripts/retune-band-chunk.sh, scripts/cache-ram-probe.sh):
# `${LLAMA_CUDA_LANE_UNIT:-llama-cuda-llama32-3b-chat.service}`.  The profile always won, so
# none of them had fired on this box — but on any shell where the profile did not load they
# would have stopped, restored, or reported the WRONG machine's unit and called it success.
#
# Order: the profile's own lane, then the profile's PRIMARY lane (every profile declares
# one — asus: the coder lane, intel: the Xe lane), then EMPTY.  Empty is a real answer: a
# caller must refuse rather than guess, because acting on an unjustified unit name is worse
# than acting on none.
# @stdout the unit name, or nothing.
_tac_cuda_lane_unit() {
    local _u="${LLAMA_CUDA_LANE_UNIT:-${TAC_HOST_PRIMARY_LANE:-}}"
    printf '%s\n' "$_u"
}

# _tac_cuda_lane_units — every lane THIS box declares that a consumer may act on, one per line.
#
# From the profile's LLAMA_LANE_SPECS (`<unit>|<port>` per line), filtered to the CUDA tier,
# with the primary lane first and de-duplicated.  Empty when the profile is absent: a caller
# that needs a list must then say so, not fall back to another box's names.
#
# THE PRIMARY IS LISTED WHATEVER TIER IT IS, and that is deliberate rather than a leak of the
# CUDA filter: intel-xe-cuda declares an Xe lane as its PRIMARY (config/hosts.d/
# intel-xe-cuda.conf), because on the XPS that is the one lane that serves.  A list that
# dropped it would leave every caller with nothing to stop, measure or restore there.  So the
# contract is "the primary lane, plus the CUDA-tier lanes" — filtered on the SPECS tail only.
# Measured 2026-12-02: a case asserting a CUDA-only list passed on the ASUS and failed on the
# XPS for exactly this reason, and the case was box-blind, not the function.
# @stdout one unit per line.
_tac_cuda_lane_units() {
    local _primary _lane _port
    _primary="$(_tac_cuda_lane_unit)"
    [[ -n "$_primary" ]] && printf '%s\n' "$_primary"
    while IFS='|' read -r _lane _port
    do
        [[ -n "$_lane" ]] || continue
        [[ "$_lane" == llama-cuda-* ]] || continue
        [[ "$_lane" == "$_primary" ]] && continue
        printf '%s\n' "$_lane"
    done <<< "${LLAMA_LANE_SPECS:-}"
}

# The Xe fleet is excluded BY BUILD PATH: a server built under build-opencl belongs
# to the Intel iGPU.  A foreign server from another tree is still seen and can be
# refused.  Identity is the exe, never argv: `exec -a` can forge a command line and
# cannot forge /proc/PID/exe.
_tac_cuda_server_pids() {
    local _d _exe
    for _d in /proc/[0-9]*
    do
        # swallow-ok: a process that exits mid-scan has no exe link; it cannot be named as a holder
        _exe="$(readlink -f "$_d/exe" 2>/dev/null)" || continue
        _exe="${_exe% (deleted)}"
        [[ "${_exe##*/}" == "llama-server" ]] || continue
        [[ "$_exe" == */llama.cpp/build-opencl* || "$_exe" == *build-cpu* ]] && continue
        printf '%s\n' "${_d#/proc/}"
    done
}

# _tac_vram_holder_identities — the resident CUDA servers as `pid|unit|exe`.
#
# INJECTION SEAM (LLM_AUTOTUNE_VRAM_HOLDERS_FILE): a gate whose input cannot be
# injected cannot be tested, and a test that mocks the gate tests the mock.  When the
# file is named and readable it IS the holder list; tests drive every arm through it.
_tac_vram_holder_identities() {
    local _f="${LLM_AUTOTUNE_VRAM_HOLDERS_FILE:-}"
    if [[ -n "$_f" && -r "$_f" ]]
    then
        sed -e 's/[[:space:]]*$//' -e '/^$/d' "$_f"
        return 0
    fi
    local _p _cg _unit _exe
    while IFS= read -r _p
    do
        [[ -n "$_p" ]] || continue
        # swallow-ok: a process that exits mid-scan leaves no cgroup; the empty unit reads as unlisted
        _cg="$(ps -o cgroup= -p "$_p" 2>/dev/null)" || _cg=""
        _unit="$(_tac_cgroup_unit "$_cg")"
        # swallow-ok: the same exit leaves no exe; the empty basename is reported as unknown
        _exe="$(readlink -f "/proc/$_p/exe" 2>/dev/null)" || _exe=""
        _exe="${_exe% (deleted)}"
        printf '%s|%s|%s\n' "$_p" "$_unit" "${_exe##*/}"
    done < <(_tac_cuda_server_pids)
}

# _tac_unsupervised_cuda_pids — pids of resident CUDA servers that NO systemd unit owns.
#
# Built on _tac_vram_holder_identities, so the same injection seam drives it in tests
# and the same identity rules apply (exe, never argv; Xe and CPU builds excluded).  A
# unit-owned server is excluded: its unit is the thing to stop, and stopping it by pid
# would let systemd restart it.  These are exactly the census's `no-unit` holders.
_tac_unsupervised_cuda_pids() {
    local _pid _unit _exe
    while IFS='|' read -r _pid _unit _exe
    do
        [[ "${_pid:-}" =~ ^[0-9]+$ ]] || continue
        [[ -z "$_unit" ]] || continue
        printf '%s\n' "$_pid"
    done < <(_tac_vram_holder_identities)
}

# _tac_cuda_contenders — every process that may hold the CUDA card, as `pid|unit|exe`.
#
# INJECTION SEAM: the same LLM_AUTOTUNE_VRAM_HOLDERS_FILE as _tac_vram_holder_identities,
# and when it is set it is the WHOLE answer — a case must not have to ask the box whether a
# real lane happens to be serving.
#
# _tac_vram_holder_identities names CUDA llama.cpp servers BY EXE.  That is the right
# identity for the census, but a non-llama CUDA process (a node embedding worker) holds the
# card without matching that name, so compute-apps is unioned in.  It is a UNION, never a
# replacement: on this box the list answers rc=0 with NO rows while 32,351 MiB is in use
# (measured 2026-11-08), so the exe scan is the primary source and not a fallback.
# @stdout one `pid|unit|exe` per line; empty when nothing is resident.
_tac_cuda_contenders() {
    local _f="${LLM_AUTOTUNE_VRAM_HOLDERS_FILE:-}"
    if [[ -n "$_f" && -r "$_f" ]]
    then
        _tac_vram_holder_identities
        return 0
    fi
    local _pid _cg _unit _exe _capps=""

    # A lost compute-apps list removes nothing: the exe scan above already names every CUDA
    # llama build, and this list answers rc=0 with NO rows on this box (measured 2026-11-08).
    # swallow-ok: unreadable compute-apps loses nothing the exe scan did not already name
    if ! _capps="$(timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "${TAC_SMI_BIN:-nvidia-smi}" 2>/dev/null \
            --query-compute-apps=pid --format=csv,noheader,nounits)"
    then
        _capps=""
    fi
    # THE UNION IS DEDUPED AS A WHOLE: one resident llama-server appears in BOTH sources,
    # and a holder list that names one pid twice reads as a defect to the next operator.
    {
        _tac_vram_holder_identities
        while IFS= read -r _pid
        do
            _pid="${_pid//[[:space:]]/}"
            [[ "$_pid" =~ ^[0-9]+$ ]] || continue
            # swallow-ok: a pid that exits mid-scan leaves no cgroup; the empty unit reads as unlisted
            _cg="$(ps -o cgroup= -p "$_pid" 2>/dev/null)" || _cg=""
            _unit="$(_tac_cgroup_unit "$_cg")"
            # swallow-ok: the same exit leaves no exe; the empty basename is reported as unknown
            _exe="$(readlink -f "/proc/$_pid/exe" 2>/dev/null)" || _exe=""
            _exe="${_exe% (deleted)}"
            printf '%s|%s|%s\n' "$_pid" "$_unit" "${_exe##*/}"
        done <<< "$_capps"
    } | awk '!seen[$0]++'
}

# _tac_vram_baseline_verdict <free_mib> <total_mib> — may a measurement start?
#
# @stdout key=value: mode=, verdict=pass|refuse, reason=, held_mib=, held_cap_mib=,
#         tenants=, tenant_count=, unlisted=[, drift_mib=]
# @returns 0 pass, 1 refusal, 2 census misconfigured (a census with no bound is not a gate)
_tac_vram_baseline_verdict() {
    local _free="${1:-}" _total="${2:-}"
    local _gap_max="${LLM_AUTOTUNE_BASELINE_GAP_MAX:-800}"
    local _census="${LLM_AUTOTUNE_CENSUS:-}"
    local _cap="${LLM_AUTOTUNE_CENSUS_MAX_MIB:-}"
    local _gap _pid _unit _exe _t _matched _count _unlisted _holders _listed _keeplist
    if ! [[ "$_free" =~ ^[0-9]+$ && "$_total" =~ ^[0-9]+$ ]]
    then
        printf 'mode=unknown\nverdict=refuse\nreason=unreadable-vram\n'
        return 1
    fi
    # A free reading ABOVE the total is not a clean card; it is a card we cannot read.
    if (( _free > _total ))
    then
        printf 'mode=unknown\nverdict=refuse\nreason=free-exceeds-total\n'
        return 1
    fi
    _gap=$(( _total - _free ))
    if [[ -z "$_census" ]]
    then
        printf 'mode=exclusive\nheld_mib=%s\nheld_cap_mib=%s\n' "$_gap" "$_gap_max"
        if (( _gap <= _gap_max ))
        then
            printf 'verdict=pass\n'
            return 0
        fi
        # BYTES ALONE CANNOT TELL A CONTENDER FROM A DEGRADED ADAPTER (2026-12-10).
        #
        # Measured 12:33-12:47 on the XPS15-9520: an 18-row `model bench` measured row 1,
        # then refused rows 2-18 for 15 minutes with `gap 1431 > 800`, printing "Held by:"
        # over an EMPTY list — no CUDA llama-server existed.  The card's own lane pre-flight
        # read 1292 MiB used at 13:08 with "no stale CUDA llama-server processes", and the
        # boot had started at 3965 MiB free: this is post-boot dxgkrnl drift (the leak
        # CUDA_CYCLE_BUDGET and `wsl --shutdown` exist for), accumulated by the run's OWN
        # 27 CUDA cycles.  Filing it as another process's contention cost every remaining
        # row, and it starved the designed exit-3 halt (the drift arm below 1536 MiB keeps
        # such a boot measurable; past it, autotune-model.sh already refuses adapter_degraded).
        #
        # So the gap is charged to a process only when a process can be NAMED.  With one
        # resident the verdict is unchanged.  With none, the reading is drift: pass, and say
        # so, so the caller sizes against the free figure it actually has.
        #
        # A SHARED-memory box keeps the byte bound: there the "total" is one boot's carve of
        # the system pool, so an unattributed gap is not evidence of a driver leak and must
        # not be waved through (the ASUS declares a census, which never reaches this arm).
        if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" != "1" ]]
        then
            _holders="$(_tac_cuda_contenders)"
            if [[ -z "$_holders" ]]
            then
                printf 'verdict=pass\nreason=post-boot-drift\ndrift_mib=%s\n' "$_gap"
                return 0
            fi
        fi
        printf 'verdict=refuse\nreason=gap-exceeds-bound\n'
        return 1
    fi
    if ! [[ "$_cap" =~ ^[0-9]+$ ]] || (( _cap <= 0 ))
    then
        printf 'mode=census\nheld_mib=%s\nverdict=refuse\nreason=census-unbounded\n' "$_gap"
        return 2  # 2 = a census with no bound is not a gate
    fi
    _holders="$(_tac_vram_holder_identities)"
    _count=0
    _unlisted=""
    # A KEPT LANE IS LISTED, THOUGH IT IS NOT A CENSUS TENANT (2026-11-15T11:06Z).
    #
    # The match below originally tested the holder against $_census alone.  That is correct
    # only while LLAMA_LANE_KEEP_UNITS and LLM_AUTOTUNE_CENSUS are disjoint -- which they
    # were NOT: the census named the kept embedding lane, so the lane was 'listed' by
    # accident, while the lane the census omitted (chat) was the one reported as unlisted.
    #
    # Correcting the census to SPECS-KEEP made the kept lane resident-and-omitted by
    # DESIGN, so the match started refusing the clean-room's own intended end state:
    # measured 2026-11-15T11:06Z, census={chat,measure}, embed resident ->
    #   unlisted=4029568:llama-cuda-qwen3embedding-embed.service:llama-server
    #   verdict=refuse reason=unlisted-holder
    # That is a permanent refusal: the embedding lane backs memory search and is always on.
    #
    # So the matched set is the census UNION the keep list.  Keep units are excluded from
    # `tenant_count` -- that number is read at autotune-model.sh:509 to decide whether a
    # reading is CONTENDED, and a keep lane is by definition not a contender -- but they
    # must never be reported as unlisted holders.  `unlisted` keeps its exact meaning:
    # a holder we did not ask for.  `tenants` in the stdout stays the census, unchanged.
    _listed="$_census ${LLAMA_LANE_KEEP_UNITS:-}"
    _keeplist=" ${LLAMA_LANE_KEEP_UNITS:-} "
    while IFS='|' read -r _pid _unit _exe
    do
        [[ -n "${_pid:-}" ]] || continue
        _matched=0
        for _t in $_listed
        do
            if [[ -n "$_unit" && "$_unit" == "$_t" ]] || [[ -n "$_exe" && "$_exe" == "$_t" ]]
            then
                _matched=1
                break
            fi
        done
        (( _matched )) || { _unlisted+="${_pid}:${_unit:-no-unit}:${_exe:-unknown} "; continue; }
        # Listed.  Count it as a tenant only if it is a CENSUS member, not merely kept.
        if [[ "$_keeplist" == *" ${_unit:-} "* ]]
        then
            continue
        fi
        _count=$(( _count + 1 ))
    done <<< "$_holders"
    printf 'mode=census\ntenants=%s\ntenant_count=%s\nheld_mib=%s\nheld_cap_mib=%s\n' \
        "$_census" "$_count" "$_gap" "$_cap"
    if [[ -n "$_unlisted" ]]
    then
        printf 'verdict=refuse\nreason=unlisted-holder\nunlisted=%s\n' "${_unlisted% }"
        return 1
    fi
    if (( _gap > _cap ))
    then
        printf 'verdict=refuse\nreason=held-exceeds-census-cap\n'
        return 1
    fi
    printf 'verdict=pass\n'
    return 0
}

# _tac_gpu_wait_baseline [timeout_s] [poll_s] — bounded wait for a PASSING verdict.
#
# 0 = the baseline cleared; 1 = it did not (an unreadable card fails CLOSED); 2 = the
# census is misconfigured.  Prints the last verdict on stdout so the caller can log WHY
# instead of only "the card did not free".
_tac_gpu_wait_baseline() {
    local _timeout="${1:-90}" _poll="${2:-2}" _waited=0 _free _total _verdict _rc
    while :; do
        # ONE LINE PER CARD, and `head -1` used to pick the FIRST — which is the wrong
        # card on any box whose contended device is not index 0.  The reading is instead
        # the most-constrained card: least free headroom, and its OWN total.  On a
        # one-device box (the ASUS) this is the same number it always was; on the XPS it
        # means "would a measurement fit anywhere", not "does card 0 have room".
        #
        # NOTE what this does NOT see: the Dell's Iris Xe is served through oneAPI and
        # never appears in an NVML table, so no nvidia-smi reading describes it.  That is
        # why the Xe lanes are keep-units in that box's conf rather than census tenants —
        # the gate can only speak about devices the driver reports.
        # swallow-ok: an unreadable card yields empty, and the verdict refuses on a non-numeric reading
        _pairs="$(timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "${TAC_SMI_BIN:-nvidia-smi}" 2>/dev/null \
            --query-gpu=memory.free,memory.total --format=csv,noheader,nounits \
            | tr -d ' ' | tr ',' ' ' | awk '$1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ {print $1, $2}')"
        _free=""
        _total=""
        while read -r _f _t; do
            [[ -n "$_f" && -n "$_t" ]] || continue
            if [[ -z "$_free" ]] || (( _f < _free )); then
                _free="$_f"
                _total="$_t"
            fi
        done <<< "$_pairs"
        _verdict="$(_tac_vram_baseline_verdict "$_free" "$_total")"
        _rc=$?
        case "$_rc" in
            0)
                printf '%s\n' "$_verdict"
                # A PASS IS NOT ALWAYS A CLEARED CARD, and saying so would be the
                # success-message-without-the-fact: on a discrete box an unattributed
                # gap passes as post-boot drift (see _tac_vram_baseline_verdict).
                if [[ "$_verdict" == *"reason=post-boot-drift"* ]]; then
                    log "gpu-wait: no CUDA holder after ${_waited}s — ${_free} MiB free" \
                        "is the card MINUS post-boot drift"
                else
                    log "gpu-wait: baseline cleared after ${_waited}s"
                fi
                return 0
                ;;
            2)
                printf '%s\n' "$_verdict"
                log "gpu-wait: the census is MISCONFIGURED — not proceeding"
                return 2  # 2 = a census with no bound is not a gate
                ;;
            *)
                # 1 (a refusal) is not terminal: the holder may exit, so keep waiting
                # until the bound.  Every other code is treated the same way, and the
                # exhaustion below prints the last verdict.
                ;;
        esac
        if (( _waited >= _timeout ))
        then
            printf '%s\n' "$_verdict"
            log "gpu-wait: baseline NOT cleared after ${_waited}s — NOT proceeding"
            return 1
        fi
        sleep "$_poll"
        _waited=$(( _waited + _poll ))
    done
}

# _tac_monotonic_now — boot-relative seconds from /proc/uptime (or TAC_UPTIME_FILE).
_tac_monotonic_now() {
    local _up="${TAC_UPTIME_FILE:-/proc/uptime}" _ts=""
    [[ -r "$_up" ]] || return 1
    read -r _ts _ < "$_up" || _ts=""
    [[ "$_ts" =~ ^[0-9]+(\.[0-9]+)?$ ]] || return 1
    printf '%s\n' "$_ts"
}

# _tac_dxg_stamp_path <load|oom> — boot-scoped dxg watermark file, or rc 1 under synthetic test seams.
_tac_dxg_stamp_path() {
    local _kind="${1:-}" _explicit="" _prefix="" _boot_id=""
    case "$_kind" in
        load)  _explicit="${TAC_DXG_LOAD_STAMP_FILE:-}";  _prefix="autotune-dxg-load-ts" ;;
        oom)   _explicit="${TAC_DXG_OOM_STAMP_FILE:-}";   _prefix="autotune-dxg-oom-ts" ;;
        serve) _explicit="${TAC_DXG_SERVE_STAMP_FILE:-}"; _prefix="autotune-dxg-serve-ts" ;;
        *)     return 1 ;;
    esac
    if [[ -n "$_explicit" ]]; then
        printf '%s\n' "$_explicit"
        return 0
    fi
    if [[ -n "${TAC_TEST_TMPDIR:-}" || "${AUTOTUNE_SELFTEST:-0}" == "1" ]] \
        || [[ -n "${TAC_DMESG_BIN:-}" && "${TAC_DMESG_BIN}" != "dmesg" ]]; then
        return 1
    fi
    # swallow-ok: unreadable boot_id falls back to unknown
    _boot_id="$(tr -d '-' < /proc/sys/kernel/random/boot_id 2>/dev/null | cut -c1-12)"
    printf '/dev/shm/%s-%s\n' "$_prefix" "${_boot_id:-unknown}"
}

# _tac_dxg_record_model_load — stamp boot-monotonic seconds after an ephemeral llama-server loads.
_tac_dxg_record_model_load() {
    local _p="" _ts=""
    _p=$(_tac_dxg_stamp_path load) || return 0
    _ts=$(_tac_monotonic_now) || return 0
    # swallow-ok: watermark persistence is best-effort; absence falls back to journalctl
    printf '%s\n' "$_ts" > "$_p" 2>/dev/null || true
}

# _tac_dxg_record_oom_refusal — stamp boot-monotonic seconds after a witnessed allocation OOM.
_tac_dxg_record_oom_refusal() {
    local _p="" _ts=""
    _p=$(_tac_dxg_stamp_path oom) || return 0
    _ts=$(_tac_monotonic_now) || return 0
    # swallow-ok: watermark persistence is best-effort; absence leaves -12 un-superseded
    printf '%s\n' "$_ts" > "$_p" 2>/dev/null || true
}

# _tac_dxg_record_model_served — stamp boot-monotonic seconds after a launch returned a
# measured generation.  Weights resident (the load stamp) is the weaker proof; a completed
# decode proves the compute buffers were allocated AND the page tables resolved under it,
# which is exactly what a `-12` from `dxgkio_make_resident` says failed.
_tac_dxg_record_model_served() {
    local _p="" _ts=""
    _p=$(_tac_dxg_stamp_path serve) || return 0
    _ts=$(_tac_monotonic_now) || return 0
    # swallow-ok: watermark persistence is best-effort; absence leaves -12 un-superseded
    printf '%s\n' "$_ts" > "$_p" 2>/dev/null || true
}

# _tac_last_model_load_monotonic — boot-relative seconds of the newest successful
# model load in this boot's journal or ephemeral autotune stamp, or empty when none is known.
#
# dmesg stamps a line with seconds since boot and `journalctl -o short-monotonic`
# (plus /proc/uptime for ephemeral autotune spawns) stamps it the same way, so they
# are directly comparable.  A model that reached `model loaded` / `/health` ok proves
# the adapter allocated and served AFTER that instant.
_tac_last_model_load_monotonic() {
    local jb="${TAC_JOURNALCTL_BIN:-journalctl}" j_ts="" f_path="" f_ts="" line=""
    if command -v "$jb" >/dev/null 2>&1; then
        # swallow-ok: an unreadable journal reads as "no load known"; the caller keeps the error and refuses.
        line=$("$jb" --user -q -b -o short-monotonic --no-pager 2>/dev/null \
            | grep -F 'model loaded' | tail -1) || line=""
        if [[ -n "$line" ]]; then
            j_ts=$(printf '%s\n' "$line" | sed -n 's/^\[ *\([0-9][0-9]*\.[0-9][0-9]*\)\].*/\1/p')
        fi
    fi
    if f_path=$(_tac_dxg_stamp_path load) && [[ -r "$f_path" ]]; then
        read -r f_ts _ < "$f_path" || f_ts=""
        [[ "$f_ts" =~ ^[0-9]+(\.[0-9]+)?$ ]] || f_ts=""
    fi
    if [[ -n "$j_ts" && -n "$f_ts" ]]; then
        awk -v a="$j_ts" -v b="$f_ts" 'BEGIN { print (a + 0 >= b + 0) ? a : b }'
    elif [[ -n "$j_ts" ]]; then
        printf '%s\n' "$j_ts"
    elif [[ -n "$f_ts" ]]; then
        printf '%s\n' "$f_ts"
    fi
}

# _tac_dxg_alloc_watermark — newest boot-monotonic instant that proves the adapter
# ALLOCATED and SERVED, i.e. the newer of the witnessed-OOM and served stamps.
#
# A `-12` (-ENOMEM) line is WDDM refusing ONE residency ioctl.  On a card sized near its
# ceiling that is a candidate buffer, not corruption, and two stamps say so: llama.cpp's
# own allocation-failure witness, and a launch that then returned a measured generation.
# The LOAD stamp cannot cover the second, and that is the shape that fired: measured
# 2026-12-10 on XPS15-9520, one `dxgkio_make_resident: Ioctl failed: -12` landed 0.7 s
# AFTER the ctx-20480 load stamp (503589.847 vs 503589.14) and that same launch reported
# 28.76 tps, so `model bench` refused a card serving at rate and discarded three
# measured contexts.  `-75` and wait timeouts are never excused here (see the caller).
_tac_dxg_alloc_watermark() {
    local _kind _p _ts _best=""
    for _kind in oom serve; do
        _p="" _ts=""
        _p=$(_tac_dxg_stamp_path "$_kind") || continue
        # swallow-ok: an absent stamp is no watermark; the caller keeps the error and refuses
        [[ -r "$_p" ]] || continue
        read -r _ts _ < "$_p" || _ts=""
        [[ "$_ts" =~ ^[0-9]+(\.[0-9]+)?$ ]] || continue
        if [[ -z "$_best" ]] \
            || awk -v a="$_ts" -v b="$_best" 'BEGIN { exit !(a + 0 > b + 0) }'; then
            _best="$_ts"
        fi
    done
    [[ -n "$_best" ]] && printf '%s\n' "$_best"
}

# _tac_dxg_health_check — inspect dmesg for critical WSL2 dxgkrnl bridge failures.
#
# Flags critical errors (-12 ENOMEM, -75 EOVERFLOW, wait_for_completion timeouts).
# Deliberately ignores -22 (EINVAL), which is common and benign telemetry queries rejected by WDDM.
#
# Two monotonic watermarks prevent false adapter-corruption halts:
#   1. `loaded_at`: any critical line OLDER than the newest successful model load (from
#      systemd journalctl or ephemeral autotune /health readiness) is superseded because
#      the adapter allocated and served cleanly after it.
#   2. `alloc_at` (`_tac_dxg_alloc_watermark`): a `failed: -12` (-ENOMEM) line at or before
#      either an allocation-failure witness in the launch's own log (`cudaMalloc failed`,
#      `failed to allocate`, …) or a launch that returned a measured generation is WDDM
#      refusing an oversized candidate buffer — NOT adapter corruption.  `-75`
#      (EOVERFLOW), `wait_for_completion` timeouts, unparsable timestamps, and any
#      `-12` newer than `alloc_at` remain fatal.
#
# @returns 0 when healthy, 1 when critical kernel GPU errors are present (and prints reason on stdout).
_tac_dxg_health_check() {
    local dmesg_bin="${TAC_DMESG_BIN:-dmesg}"
    command -v "$dmesg_bin" >/dev/null 2>&1 || return 0
    local errs pat='dxg.*(failed: -(12|75)|wait_for_completion.*timeout)'
    # swallow-ok: restricted dmesg read permissions read as clean rather than failing the check
    errs=$("$dmesg_bin" 2>/dev/null | grep -iE "$pat") || errs=""
    [[ -n "$errs" ]] || return 0
    local loaded_at
    loaded_at=$(_tac_last_model_load_monotonic)
    if [[ -n "$loaded_at" ]]; then
        # Keep a line NEWER than the load, and any line whose stamp cannot be read:
        # an unparsable stamp must not be silently promoted to "stale".
        # The stamp is read from the BRACKETED field, not from $1: printk pads the
        # seconds to five characters, so a short-uptime line is `[  152.418664]` and
        # $1 is a bare `[` — every such line read as unparsable and was kept, which is
        # the opposite of what this filter exists for (measured 2026-12-04 on
        # XPS15-9520: six -75 lines at boot+152..164 s refused `model bench` 25 minutes
        # after a 3B model had loaded cleanly; the fixtures used five-digit
        # `[13909.570765]` stamps, which are unpadded, so nothing caught it).
        errs=$(printf '%s\n' "$errs" | awk -v t="$loaded_at" '
            { ts = ""
              if (match($0, /^[[:space:]]*\[[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*\]/)) {
                  ts = substr($0, RSTART, RLENGTH); gsub(/[^0-9.]/, "", ts) }
            }
            ts + 0 <= 0 || ts + 0 > t + 0 { print }
        ')
    fi
    [[ -n "$errs" ]] || return 0
    local alloc_at=""
    alloc_at=$(_tac_dxg_alloc_watermark)
    if [[ -n "$alloc_at" ]]; then
        errs=$(printf '%s\n' "$errs" | awk -v alloc="$alloc_at" '
            {
                ts = ""
                if (match($0, /^[[:space:]]*\[[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*\]/)) {
                    ts = substr($0, RSTART, RLENGTH); gsub(/[^0-9.]/, "", ts) }
                low = tolower($0)
                is_12 = (index(low, "failed: -12") > 0)
                is_severe = (index(low, "failed: -75") > 0 || low ~ /wait_for_completion.*timeout/)
                if (ts + 0 > 0 && is_12 && !is_severe && ts + 0 <= alloc + 0) next
                print
            }
        ')
    fi
    [[ -n "$errs" ]] || return 0
    printf '%s\n' "$errs" | tail -5
    return 1
}

# _tac_cuda_cycle_check [budget] — is the WSL2 CUDA context cycle ledger past its budget?
# @returns 0 when within budget, 1 when spent (and prints reason on stdout).
#
# RETAINED AS A READING, NOT A GATE (2026-11-17).  bin/autotune-rows.sh now READS the
# ledger at the start and arms bin/wsl-restart.sh when it is spent, so the response to a
# spent ledger is a reboot rather than a refusal from here.  Keeping this copy as a gate
# meant THREE independent thresholds (this one, scripts/autotune-model.sh and
# scripts/run-autotune-batch.sh) and a green suite over two of them said nothing about
# the third — measured: `model autotune 8 9 11` still refused at 63/60 after the other
# two were changed.  The function and its answer stay, because callers and tests read
# them; _tac_adapter_health_check no longer treats a spent count as a failure.
# _tac_cuda_cycle_file — the boot-scoped CUDA cycle ledger path.  ONE
# derivation: autotune-model.sh, run-autotune-batch.sh and this reader each
# spelled it out, and a drift in any copy would split the count.
_tac_cuda_cycle_file() {
    local _boot_id
    # swallow-ok: unreadable boot_id falls back to unknown
    _boot_id="$(tr -d '-' < /proc/sys/kernel/random/boot_id 2>/dev/null | cut -c1-12)"
    printf '%s\n' "${CUDA_CYCLE_FILE:-/dev/shm/autotune-cuda-cycles-${_boot_id:-unknown}}"
}

# _tac_cuda_cycles — the ledger count, 0 when absent or unparseable.
_tac_cuda_cycles() {
    local _f _n=0
    _f="$(_tac_cuda_cycle_file)"
    if [[ -f "$_f" ]]; then
        # swallow-ok: unreadable cycle file falls back to 0
        _n=$(cat "$_f" 2>/dev/null || echo 0)
    fi
    [[ "$_n" =~ ^[0-9]+$ ]] || _n=0
    printf '%s\n' "$_n"
}

# _tac_cuda_cycle_bump — charge ONE CUDA context cycle to the ledger.
# flock on "<ledger>.lock" (never unlinked) across read->increment->rename,
# so two spawns racing cannot both read N and both write N+1, and the
# rename means a reader never sees a torn or empty count.  Best-effort by
# contract: the launch has already happened when this is called, so a
# failed charge is LOGGED by name and returns 0 rather than failing a
# measurement that already spent the cycle.  A lock that cannot be
# taken REFUSES the charge by name (audit batch C): charging unlocked
# read the count outside the mutex, so its rename could overwrite a
# locked charger's increment — losing other spawns' charges, not just
# this one.  One named lost cycle is the honest bound.
_tac_cuda_cycle_bump() {
    local _f _fd="" _n _tmp
    _f="$(_tac_cuda_cycle_file)"
    if ! command -v flock >/dev/null 2>&1; then
        log "cuda-ledger: NOT charged — flock unavailable, refusing an unlocked charge to $_f"
        return 0
    fi
    if ! exec {_fd}>>"${_f}.lock"; then
        log "cuda-ledger: NOT charged — cannot open ${_f}.lock, refusing an unlocked charge"
        return 0
    fi
    if ! flock -x -w "${TAC_CUDA_LEDGER_LOCK_WAIT_S:-10}" "$_fd"; then
        log "cuda-ledger: NOT charged — lock ${_f}.lock busy over" \
            "${TAC_CUDA_LEDGER_LOCK_WAIT_S:-10}s, refusing an unlocked charge"
        # swallow-ok: closing the fd of a lock we never took
        { exec {_fd}>&-; } 2>/dev/null || true
        return 0
    fi
    _n="$(_tac_cuda_cycles)"
    _tmp=$(mktemp "${_f}.tmp.XXXXXX") || _tmp=""
    if [[ -n "$_tmp" ]] && printf '%s\n' "$(( _n + 1 ))" > "$_tmp" && mv -f "$_tmp" "$_f"; then
        :
    else
        log "cuda-ledger: FAILED to charge a cycle to $_f (count stays $_n)"
        [[ -n "$_tmp" ]] && rm -f "$_tmp"
    fi
    if [[ "$_fd" =~ ^[0-9]+$ ]]; then
        # swallow-ok: releasing a lock this shell holds; a second release is harmless
        flock -u "$_fd" 2>/dev/null || true
        # swallow-ok: closing the lock fd after unlock; closing twice is harmless
        { exec {_fd}>&-; } 2>/dev/null || true
    fi
    return 0
}

# Check whether the boot CUDA cycle count has reached the safety budget.
_tac_cuda_cycle_check() {
    local _cycles _budget="${1:-${CUDA_CYCLE_BUDGET:-60}}"
    _cycles="$(_tac_cuda_cycles)"
    [[ "$_budget" =~ ^[0-9]+$ ]] || _budget=60
    if (( _cycles >= _budget )); then
        printf 'CUDA context-cycle budget reached (%d >= %d) — restart WSL\n' "$_cycles" "$_budget"
        return 1
    fi
    return 0
}

# _tac_cuda_stall_check [stall_cap] — check if consecutive autotune stalls reached ceiling.
# @returns 0 when healthy, 1 when stalls reached ceiling (and prints reason on stdout).
_tac_cuda_stall_check() {
    local _boot_id _stall_file _stalls=0 _cap="${1:-${CUDA_DEGRADE_CONSECUTIVE_STALLS:-2}}"
    # swallow-ok: unreadable boot_id falls back to unknown
    _boot_id="$(tr -d '-' < /proc/sys/kernel/random/boot_id 2>/dev/null | cut -c1-12)"
    _stall_file="${CUDA_STALL_FILE:-/dev/shm/autotune-degrade-stalls-${_boot_id:-unknown}}"
    if [[ -f "$_stall_file" ]]; then
        # swallow-ok: unreadable stall file falls back to 0
        _stalls=$(cat "$_stall_file" 2>/dev/null || echo 0)
    fi
    [[ "$_stalls" =~ ^[0-9]+$ ]] || _stalls=0
    [[ "$_cap" =~ ^[0-9]+$ ]] || _cap=2
    if (( _cap > 0 && _stalls >= _cap )); then
        printf '%d consecutive launches stalled (dxgkrnl degradation) — restart WSL\n' "$_stalls"
        return 1
    fi
    return 0
}

# _tac_adapter_health_check — unified pre-check for WSL2 GPU adapter health.
# @returns 0 when healthy, 1 when the adapter is degraded (reason on stdout).
#
# THE CYCLE COUNT IS NOT PART OF THIS VERDICT (2026-11-17).  It used to refuse here on
# a spent ledger, which made `model autotune` exit before probing anything even after
# the batch and the row guard were changed — a third copy of one threshold.  A spent
# ledger is a boot-budget question with a boot-budget answer, and bin/autotune-rows.sh
# now arms bin/wsl-restart.sh for it at the START of a run.  What remains HERE is the
# evidence that the adapter itself is degraded: consecutive launch stalls, and dxgkrnl
# errors in the kernel log.  The count is still readable via _tac_cuda_cycle_check.
_tac_adapter_health_check() {
    local _msg=""
    # swallow-ok: a spent count prints a note; its rc is the REPORT here, never a refusal
    _msg=$(_tac_cuda_cycle_check 2>/dev/null) || true
    if [[ -n "$_msg" ]]; then
        # NOT a failure: the rc this line explains is 0.  Block form keeps one >&2 in this file.
        {
            printf 'note: %s (informational; the ledger is reset by a restart, not a refusal)\n' "$_msg"
        } >&2
    fi
    if ! _msg=$(_tac_cuda_stall_check); then
        printf '%s\n' "$_msg"
        return 1
    fi
    if ! _msg=$(_tac_dxg_health_check); then
        printf 'critical dxgkrnl GPU errors in dmesg (-12/-75/wait timeout) — restart WSL\n'
        return 1
    fi
    return 0
}

# end of file
