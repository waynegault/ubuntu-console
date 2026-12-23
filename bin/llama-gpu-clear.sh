#!/usr/bin/env bash
# llama-gpu-clear.sh - Ensure the GPU is cleared before llama-server loads.
# Called as ExecStartPre by llama-cuda-llama32-3b-chat.service (the CUDA lane).
# Kills stale llama-server processes (crash orphans holding VRAM) and waits
# for VRAM to drain. Restart-aware: on a crash-recovery start (previous run
# failed) with no orphan to kill, the dead server's VRAM is already being
# released by the driver - use a short grace period instead of the full 30s
# drain wait so recovery isn't delayed.
# AI INSTRUCTION: Increment version on significant changes.
# Module Version: 12
#   v12 (2026-12-22): the remaining swallow sites are classified — every 2>/dev/null
#     and || true now carries a `# swallow-ok:` reason (check-contracts swallows).
#     No behaviour change.
#   v11 (2026-11-04): the recovery probe asks the CALLING unit (`ExecStartPre=... %n`) instead of naming the x86 box's lane; LLAMA_CUDA_LANE_UNIT is the fallback for a hand-run.
# Module Version: 10
#   v10 (2026-10-12): the VRAM drain wait uses the shared `_tac_gpu_wait_used_below`
#   (bin/_tac-bin-lib.sh) instead of an inline loop.  The inline form read the FIRST
#   card and treated an UNREADABLE card as clear, exiting 0 with no wait at all — the
#   same hand-rolled gate that was wrong three other ways on this box that day.  The
#   policy is unchanged: a card that will not drain logs and proceeds, because this is
#   ExecStartPre for the chat lane.
VERSION="1.4.4"   # 1.4.4: the VRAM drain wait moved to the shared bin library.

if [[ "${1:-}" == "--version" || "${1:-}" == "-V" ]]; then
    echo "llama-gpu-clear $VERSION"
    exit 0
fi

set -uo pipefail

# log and _inv_gpu_lock_path live in the shared bin library now (one definition,
# every bin/ caller).  Sourced by realpath so the ~/.local/bin shim that execs
# this file and the repo path both resolve to the same companion.
TAC_LOG_TAG="gpu-clear"
export TAC_LOG_TAG
# shellcheck source=_tac-bin-lib.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/_tac-bin-lib.sh"

# The investigator pipeline holds a cross-process GPU flock for the whole
# duration of a local-model run (pipeline/gpu/_lock.py).  Nothing on the
# console side honoured it, so this ExecStartPre — evictor #1 in the
# investigator's own list (BENCH-GPU-EXCLUSIVITY-001) — reaped a foreign
# bench's llama-server mid-run.  The lock PATH comes from bin/_tac-bin-lib.sh
# (shared with bin/train-timeout-runner.sh); scripts/11d-llm-gpu.sh carries the
# module-side copy of the same precedence, and tests/unit/12-gpu-exclusivity.bats
# asserts the two agree, so they cannot drift.  _inv_gpu_foreign_owner stays
# local: this script runs as an ExecStartPre and must not depend on the
# console's module tree, which is why it stands alone at all.
#
# The probe is existence-gated: `flock -n` also fails on a missing path, and
# reading that as "held" would stop the lane from ever starting on a box that
# never took it.
_inv_gpu_foreign_owner() {
    local _lock_path
    _lock_path=$(_inv_gpu_lock_path)
    [[ -e "$_lock_path" ]] || return 1
    # swallow-ok: flock -n fails both when the lock is held and on error; either way the card is not provably free, and its stderr is the probe's own noise
    flock -n "$_lock_path" -c true 2>/dev/null && return 1
    return 0
}

# 1. Detect recovery context: did the previous run of the calling unit end
#    in a failure (crash/signal/timeout/...) rather than a clean stop?
#    During ExecStartPre the unit's own process isn't running yet, so Result
#    still reflects the last completed run.
#
#    The CALLING unit supplies its own name (`ExecStartPre=... %n`), so this script
#    carries no box's lane name: on the x86 box the chat lane calls it, and any
#    future profile's lane that does needs no edit here.  The environment override
#    is the fallback for a hand-run, where %n does not exist.
_unit="${1:-${LLAMA_CUDA_LANE_UNIT:-}}"
if [[ -z "$_unit" ]]; then
    RECOVERY=0
    log "no calling unit and no LLAMA_CUDA_LANE_UNIT — skipping the recovery probe"
else
    # swallow-ok: the probe's failure IS an answer here — an unknown unit reports empty, which the case below treats as "not a recovery start"
    _unit_result=$(systemctl --user show "$_unit" -p Result --value 2>/dev/null | tr -d ' \n' || true)
    case "$_unit_result" in
        exit-code|signal|core-dump|timeout|watchdog|resources|oom-kill|start-limit-hit)
            RECOVERY=1
            log "recovery start (previous run: $_unit_result)"
            ;;
        *)
            RECOVERY=0
            ;;
    esac
fi

# 2. Kill stale CUDA-card llama-server processes.
#
#    CARD DISCIPLINE: match the CUDA build trees and CUDA launchers, and never
#    touch the Xe fleet.  The two cards are independent — clearing this one must
#    leave the other serving.
#
#      CUDA card: llama.cpp/build/         (LLAMA_SERVER_BIN; cuda-llama-server,
#                                           cuda-llama-bench)
#                 llama.cpp/build-cuda*/   (LLAMA_CUDA_SERVER_BIN)
#      Xe card:   llama.cpp/build-opencl*/ (xe-llama-server, xe-llama-embed)
#                 — matched only to be explicitly skipped below.
#
#    Matched on the executable, not the command line: a shell can mention one of
#    these paths in its arguments, but its executable is still bash.
#
#    Deliberately NOT matched: ~/.local/opt/llama.cpp/*/bin/llama-server (the
#    plain `llama-server` on PATH).  Nothing records which card that older build
#    serves, so reaping it would be guessing about the card.  See the card map in
#    docs/llm.md.
_cuda_stale_pids() {
    local pid exe
    for pid in /proc/[0-9]*; do
        # swallow-ok: a pid that exited mid-scan has no exe link; it is skipped, not an error
        exe=$(readlink -f "/proc/${pid#/proc/}/exe" 2>/dev/null) || continue
        case "$exe" in
            # The Xe card — never touched, whichever CUDA lane is being cleared.
            */llama.cpp/build-opencl*/bin/llama-server|*/.local/bin/xe-llama-server|*/.local/bin/xe-llama-embed)
                continue ;;
            # The CUDA card.
            */llama.cpp/build/bin/llama-server|*/llama.cpp/build-cuda*/bin/llama-server)
                printf '%s\n' "${pid#/proc/}" ;;
            */.local/bin/cuda-llama-server|*/.local/bin/cuda-llama-bench)
                printf '%s\n' "${pid#/proc/}" ;;
        esac
    done
}

if _inv_gpu_foreign_owner; then
    # REFUSE. Only ever one LLM on the CUDA card: if another agent's run owns it,
    # this unit must not start at all.  Starting anyway would put a second
    # llama-server on a 4 GB card, and skipping only the reap (the earlier
    # behaviour) was not enough — the card would be doubly loaded.
    #
    # Exiting non-zero fails the ExecStartPre, so systemd does not start the
    # unit.  The watchdog will not fight it either: it treats a foreign owner as
    # "card busy" (bin/gpu-busy.sh), so it stands down instead of restarting, and
    # the lane returns by itself once the lock is released.
    log "CUDA card is owned by another run (investigator GPU lock) - NOT starting this lane"
    log "  remedy: wait for the holder to finish, or stop it deliberately; do not force-start"
    exit 1
else
    # swallow-ok: the scan's stdout is the answer even when its last readlink raced an exit; || true keeps a mid-scan failure from aborting the clear
    STALE=$(_cuda_stale_pids || true)
    if [[ -n "$STALE" ]]; then
        log "stale CUDA llama-server processes found: $STALE - sending SIGTERM"
        read -r -a stale_pids <<< "$STALE"
        # swallow-ok: a pid that exited between the scan and the signal is the expected race; survivors are re-scanned and SIGKILLed below
        kill -TERM "${stale_pids[@]}" 2>/dev/null || true
        sleep 3
        # swallow-ok: same as the first scan — partial truth beats aborting the drain wait
        STALE2=$(_cuda_stale_pids || true)
        if [[ -n "$STALE2" ]]; then
            log "still alive after SIGTERM: $STALE2 - sending SIGKILL"
            read -r -a stale_pids <<< "$STALE2"
            # swallow-ok: same race as SIGTERM — a pid gone before KILL needs no second look
            kill -KILL "${stale_pids[@]}" 2>/dev/null || true
            sleep 1
        fi
    else
        log "no stale CUDA llama-server processes"
    fi
fi

# 3. Wait for VRAM to drain (nvidia-smi memory.used < 100 MiB). Full 30s wait
#    on clean starts. On a crash-recovery start with no orphan process, the
#    previous server is already gone, so give the driver a short grace period.
#
# The WAIT is the shared one (bin/_tac-bin-lib.sh, `_tac_gpu_wait_used_below`), which
# is multi-GPU safe (the most-used card, not the first) and — unlike the inline loop
# this replaced — never reads an UNREADABLE card as clear: the old
# `[[ -z "$USED" || "$USED" -lt 100 ]]` exited 0 IMMEDIATELY when the query failed, so
# a broken nvidia-smi skipped the drain wait entirely.  The POLICY is unchanged and is
# this caller's own: a card that will not drain must not keep the chat lane down, so
# exhaustion still logs and proceeds.  Do not "fix" that here without an owner call on
# whether a stuck card may hold the lane down.
if command -v nvidia-smi >/dev/null 2>&1; then
    MAX_ITER=15
    if [[ "$RECOVERY" -eq 1 && -z "${STALE:-}" ]]; then
        MAX_ITER=3
        log "recovery start with no stale process - short VRAM grace (${MAX_ITER} iters)"
    fi
    if _tac_gpu_wait_used_below 100 $(( MAX_ITER * 2 )) 2; then
        log "VRAM clear: $(_tac_gpu_used_mib) MiB used"
        exit 0
    fi
    # The helper logged the last reading (or that it was unreadable) and did NOT
    # proceed on its own.  Proceeding is this caller's documented policy.
    VRAM_LAST="$(_tac_gpu_used_mib)"
    log "WARN: VRAM still at ${VRAM_LAST:-unreadable} MiB after $(( MAX_ITER * 2 ))s - proceeding anyway"
else
    log "nvidia-smi not available - skipping VRAM wait"
fi

exit 0

# end of file
