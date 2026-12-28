#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 28
#   v28 (2026-12-28): document usage exit 2 code (§18.3 9.7).
#   v27 (2026-12-26): a busy/unopenable resume-plan flock SKIPS the
#     plan write/clear by name instead of proceeding unlocked.  v26
#     waited 5s, swallowed the timeout, and wrote/cleared anyway —
#     the exact interleaving the plan flock exists to prevent, so a
#     concurrent resume could have its plan overwritten or cleared.
#     The plan stays advisory (the sweep still runs); only the
#     restart safety net is dropped, and now it says so.  The wait is
#     BENCH_PLAN_LOCK_WAIT_S (default 5) so tests need not wait it out
#     (audit batch A).
#   v26 (2026-12-23): P1 locking.  The resume plan stores model FILE
#     NAMES (row numbers resolved at write time), is written tmp+rename
#     under a brief plan flock, and success clears it only when its
#     content is still the plan this sweep wrote — a newer plan written
#     during the sweep survives.  Under BENCH_RESUME_CLAIMED=1 the plan
#     lifecycle belongs to bench-resume.sh and this script neither writes
#     nor clears it.  Bench launches now charge the CUDA cycle ledger
#     (11e v241), so the header line no longer claims otherwise.
#   v23 (2026-12-19): heavy-job entry is class-aware — pass through only
#     inside a measure session (legacy HEAVY_JOB_HELD=1 reads as measure);
#     inside batch/serve it re-execs through `heavy-job --class measure`,
#     which takes the missing lock or refuses measure-inside-serve (exit 4).
#   v22 (2026-12-10): delegate suspend hold, CI gate, clean-room entry/restore, and
#     VRAM baseline wait to shared _tac_measurement_window_enter / _exit helpers in
#     bin/_tac-lib-cleanroom.sh.
# Module Version: 21
#   v21 (2026-12-10): handle `--help`/`-h` before acquiring `heavy-job` or snapshotting,
#     sanitise `/` and length-cap `_bench_first`/`_bench_last` before constructing LOG path,
#     and add TERM/INT traps so signal exits run the EXIT restore trap.
#   v20 (2026-12-10): the CI gate runs BEFORE the clean-room and can CANCEL or WAIT
#     on request (Wayne: "I never want bench or autotune to run whilst something like
#     ci is running").  A refusal is still the default and still exits 7.
#   v19 (2026-12-10): NOTE, no code change — `model bench` now runs the
#     capability-eval stage BY DEFAULT (11e v187), so a validation sweep through
#     this wrapper pays the eval cost per row unless the caller exports
#     LLM_BENCH_EVAL=0 (or passes --no-eval where the callee accepts it).  The
#     env knob passes through tac-exec unchanged.
#   v18 (2026-12-10): the clean-room's new rc 7 (a CI job IN FLIGHT) passes through as the
#     wrapper's own exit status.  It was mapped onto 5 — "another tenant owns the card" — which
#     would have told the operator the wrong thing about why nothing was measured.
#   v17 (2026-12-08): freeze the harness before the sweep — see bin/_tac-freeze.sh.  A
#     peer lane's in-place edit mid-run shifts bash's byte offsets (measured
#     2026-12-08); the snapshot makes the whole run immune for its duration.
#   v16 (2026-12-03): the pre-flight line says "card at start", not "card free before start" —
#     it prints a USED figure, so the old label inverted its own direction.
#   v15 (2026-12-03): refuse BEFORE the clean-room when another agent holds the investigator
#     GPU lock, and honour the clean-room's own refusal (rc=5) as a backstop.  A holder that
#     has not allocated yet is invisible to the census baseline, so the old order stopped the
#     fleet, the watchdog timers, the census tenants and the CI runners for a bench that would
#     then abort on VRAM.  Same shared predicate (bin/_tac-bin-lib.sh::_tac_gpu_foreign_owner)
#     and same exit 5 as the autotune batch's tenancy gate.
# Module Version: 14
#   v14 (2026-11-19): derive REPO, bin/heavy-job, and bin/tac-exec from this script's realpath
#   instead of hardcoding /home/wayne/github-wsl/ubuntu-console or ~/.local/bin/tac-exec, so
#   worktree and secondary-clone invocations execute their own checkout.
#   v13 (2026-11-18): the CUDA lane is THIS box's, from its profile, and an empty answer
#   REFUSES rather than falling back to the Dell's unit name.  01-constants does NOT provide
#   _tac_cuda_lane_unit (measured), so the shared library is sourced here explicitly — one
#   definition of "this box's lane" instead of a second copy in this file.
#   v12 (2026-11-12): enter shared clean-room (_tac_cleanroom_enter / _tac_cleanroom_restore)
#   before the baseline wait so declared tenants, watchdogs, CI runners, and unsupervised
#   CUDA servers do not contend validation benches.
#   v11 (2026-11-05): the pre-flight asks the SHARED baseline verdict, not a byte
#   threshold.  The kept embedding lane's 4094 MiB gap exceeds the 3500 MiB bound, so
#   every bench aborted before its first row (measured 15:10:18).  Census mode names
#   the tenants that may be resident and caps the hold; no census = the exclusive
#   bound unchanged.  An unreadable card still fails closed.
#   v10 (2026-11-01): resolve the host profile (source 01-constants.sh) so the store
#   and CUDA lane are THIS box's, not the generic ~/.llm / old-box lane.  LOGDIR now
#   derives from the profile's LLM_STATE_DIR.
#   v9 (2026-11-01): the post-stop free-VRAM wait bound is ${LLAMA_GPU_FREE_THRESHOLD_MIB:-800}
#   instead of a hardcoded 800, so a box whose driver reserves more than 800 MiB names its own bound.
#   v6 (2026-10-20): the planned rows are written to a resume plan before measuring and
#   cleared only on success, so a restart mid-sweep is resumed by bench-resume.sh after
#   boot instead of losing the run.  The plan is advisory: an unwritable plan never stops
#   the bench, it only drops the restart safety net.
#   v5 (2026-10-12): the post-stop free-VRAM wait is the shared `_tac_gpu_wait_used_below`
#   (bin/_tac-bin-lib.sh).  The inline loop it replaced broke out on an UNREADABLE reading
#   and fell through on exhaustion, so the bench could launch against an occupied or
#   unknown card; it now ABORTS (exit 1, hold released by the EXIT trap) instead.
#   v4 (2026-10-11): the suspend-owner helper was renamed _tac_suspend_pid
#   (bin/_tac-bin-lib.sh v5 — the pid now lives in the marker itself).
# TRACKED HERE since 2026-10-01: this script lived only as a loose ~/.local/bin copy, so a
# change to it was unversioned and unreviewable.  Code that is exclusively supportive of
# ubuntu-console belongs in this repo; install.sh links every file in bin/ into
# ~/.local/bin, so the stable path keeps resolving while the body is reviewable here.
#
# bench-rows.sh — re-measure registry rows at their RECORDED settings (validation).
#
# Usage: bench-rows.sh [--eval-only|--no-eval] <row> [<row> ...]
#        e.g. bench-rows.sh 4 6 8 | bench-rows.sh --eval-only 4 6 8
#
# WHAT THIS PROVES, AND WHAT IT DOES NOT
#   It proves the recorded ctx/batch still LOADS and still performs comparably — the
#   reality test for a row whose certification predates today's code changes.  It does
#   NOT re-prove that the recorded settings are optimal: that needs the full search
#   (~16 cycles/row), and is what autotune-rows.sh is for.  Treat a material tps drop
#   here as the trigger for a full re-autotune of that row, not as a new certification.
#
# WHY A WRAPPER AT ALL
#   `model bench` spawns its own CUDA server on the interactive lane port, so the CUDA
#   chat lane must be down and the watchdog must not start it mid-run (its policy is to
#   start the lane whenever the GPU is free — which is exactly the window between
#   benchmark cases).  Same hold pattern as autotune-rows.sh: suspend file held, lane
#   stopped, trap releases.  Kept as a SEPARATE script rather than a mode of that one so
#   a validation pass can never be routed through the autotune cycle budget by accident
#   — and, since v26/11e v241, bench launches charge the same CUDA cycle
#   ledger autotune spawns do, so a validation sweep spends the boot budget
#   it physically consumes instead of leaving the next autotune to halt on it.
set -uo pipefail

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    printf 'usage: %s [--eval-only|--no-eval] <row> [<row> ...]\n' "$(basename "$0")"
    exit 0
fi

# Freeze the harness BEFORE the sweep: bash reads this script (and the model bench it
# drives) lazily, so a peer lane's in-place edit mid-run corrupts the byte offsets —
# measured 2026-12-08.  Re-execs into a ~7 MB snapshot; nested scripts see
# TAC_HARNESS_SNAPSHOT and return.
# shellcheck source=_tac-freeze.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/_tac-freeze.sh"
__tac_freeze_reexec "$@"

# Shared helpers (_tac_suspend_*, _tac_gpu_wait_used_below) — see bin/_tac-bin-lib.sh.
# Sourced by realpath so the ~/.local/bin symlink, worktrees, and secondary clones all resolve.
_SCRIPT_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
_SCRIPT_REPO="$(cd "$_SCRIPT_DIR/.." && pwd)"
# shellcheck source=_tac-bin-lib.sh
source "$_SCRIPT_DIR/_tac-bin-lib.sh"

# ── Box-wide heavy-job serialisation (bin/heavy-job) ─────────────────────────
# At most ONE heavy job runs on this box at a time: two of them oversubscribe all
# 16 cores and starve every interactive turn (bin/heavy-job records the
# measurement).  Class-aware re-entrancy: only a measure session passes through; a
# batch/serve ancestor re-execs through heavy-job --class measure (below).  Resolved from this script's own
# location so the guard does not depend on ~/.local/bin being on PATH.
if [[ "${HEAVY_JOB_HELD:-}" != "measure" && "${HEAVY_JOB_HELD:-}" != "1" ]]; then
    exec "$_SCRIPT_REPO/bin/heavy-job" --class measure \
        "${BASH:-bash}" "${BASH_SOURCE[0]}" "$@"
fi

REPO="${REPO:-$_SCRIPT_REPO}"
# Resolve the host profile so the store and lane are THIS box's, not the old box's
# hardcoded lane/model-dir (01-constants exports LLM_STATE_DIR / LLAMA_MODEL_DIR /
# LLAMA_CUDA_LANE_UNIT from the profile).
# shellcheck source=01-constants.sh
source "$REPO/scripts/01-constants.sh"
# The lane resolver lives in the shared library, which 01-constants does NOT pull in —
# measured: `declare -f _tac_cuda_lane_unit` after sourcing 01-constants alone answers
# "not found".  Loading it here keeps ONE definition of "this box's lane" rather than a
# second copy in this file.
# shellcheck source=_tac-bin-lib.sh
source "$_SCRIPT_DIR/_tac-bin-lib.sh"
SUSPEND="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
# THIS box's lane, from its profile — never the Dell's unit name (2026-11-18).  The
# fallback was llama-cuda-llama32-3b-chat.service (the XPS box's lane, intel-xe-cuda.conf:80);
# the profile always wins, so it never fired here, but a shell without the profile would have
# held down the wrong machine's lane for the duration of a sweep.
LANE="$(_tac_cuda_lane_unit)"
if [[ -z "$LANE" ]]; then
    warn "bench-rows: REFUSING — no CUDA lane resolved (profile not loaded); nothing was measured"
    exit 1
fi
LOGDIR="${LLM_STATE_DIR:-$HOME/.llm}/autotune-logs"
mkdir -p "$LOGDIR"

if (( $# == 0 )); then
    echo "usage: $(basename "$0") [--eval-only|--no-eval] <row> [<row> ...]" >&2
    exit 2  # 2 = invalid CLI usage
fi

# Survive a restart: the plan is the gate bench-resume.sh --run claims after a boot.
_state_dir="${TAC_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tactical-console}"
BENCH_RESUME_PLAN="${BENCH_RESUME_PLAN:-$_state_dir/bench-resume.rows}"
_bench_plan_lock_wait="${BENCH_PLAN_LOCK_WAIT_S:-5}"
[[ "$_bench_plan_lock_wait" =~ ^[0-9]+$ ]] || _bench_plan_lock_wait=5
_bench_plan_content=""

# _bench_plan_write <arg>... — record the sweep as a resume plan of model
# FILE NAMES, atomically, under a brief plan flock.  Advisory by contract:
# an unwritable plan never stops the measurement, it only drops the
# restart safety net — but it now says so instead of failing silently.
# Under BENCH_RESUME_CLAIMED=1 bench-resume.sh owns the plan (it claimed
# it by rename), so writing here would resurrect a plan it is about to
# clear and clearing here could delete a newer one.
_bench_plan_write() {
    [[ "${BENCH_RESUME_CLAIMED:-0}" == "1" ]] && return 0
    local -a _resolved=()
    local _arg _file
    for _arg in "$@"; do
        if [[ "$_arg" =~ ^[0-9]+$ && -r "${LLM_REGISTRY:-}" ]]; then
            _file="$(awk -F'|' -v n="$_arg" '$1 == n {print $3; exit}' "$LLM_REGISTRY")"
            if [[ -n "$_file" ]]; then
                _resolved+=("$_file")
                continue
            fi
            echo "bench-rows: plan row $_arg does not resolve in $LLM_REGISTRY — storing the number" >&2
        fi
        _resolved+=("$_arg")
    done
    _bench_plan_content="$(printf '%s\n' "${_resolved[@]}")"
    # swallow-ok: an unwritable plan dir drops the restart safety net; the bench still runs
    mkdir -p "$(dirname "$BENCH_RESUME_PLAN")" 2>/dev/null || {
        echo "bench-rows: cannot create $(dirname "$BENCH_RESUME_PLAN") — sweep is not resumable" >&2
        return 0
    }
    local _fd="" _tmp
    if command -v flock >/dev/null 2>&1 && exec {_fd}>>"${BENCH_RESUME_PLAN}.lock"; then
        if ! flock -x -w "$_bench_plan_lock_wait" "$_fd"; then
            echo "bench-rows: resume plan lock busy after ${_bench_plan_lock_wait}s" \
                "— skipping plan write (not writing unlocked); sweep is not resumable" >&2
            # swallow-ok: closing the fd of a lock we never took
            { exec {_fd}>&-; } 2>/dev/null || true
            _bench_plan_content=""
            return 0
        fi
    else
        echo "bench-rows: cannot open resume plan lock ${BENCH_RESUME_PLAN}.lock" \
            "— skipping plan write (not writing unlocked); sweep is not resumable" >&2
        _bench_plan_content=""
        return 0
    fi
    _tmp=$(mktemp "${BENCH_RESUME_PLAN}.tmp.XXXXXX") || _tmp=""
    if [[ -n "$_tmp" ]] && printf '%s\n' "${_resolved[@]}" > "$_tmp" \
        && mv -f "$_tmp" "$BENCH_RESUME_PLAN"; then
        :
    else
        echo "bench-rows: cannot write resume plan $BENCH_RESUME_PLAN — sweep is not resumable" >&2
        [[ -n "$_tmp" ]] && rm -f "$_tmp"
        _bench_plan_content=""
    fi
    if [[ "$_fd" =~ ^[0-9]+$ ]]; then
        # swallow-ok: releasing the brief plan lock; a second release is harmless
        flock -u "$_fd" 2>/dev/null || true
        # swallow-ok: closing the plan lock fd; closing twice is harmless
        { exec {_fd}>&-; } 2>/dev/null || true
    fi
    return 0
}

# _bench_plan_clear — on success, remove the plan ONLY if it still holds
# exactly what this sweep wrote, under the plan flock.  A plan written
# during the sweep is a newer sweep's gate and must survive this success.
_bench_plan_clear() {
    [[ "${BENCH_RESUME_CLAIMED:-0}" == "1" ]] && return 0
    [[ -n "$_bench_plan_content" ]] || return 0
    local _fd=""
    if command -v flock >/dev/null 2>&1 && exec {_fd}>>"${BENCH_RESUME_PLAN}.lock"; then
        if ! flock -x -w "$_bench_plan_lock_wait" "$_fd"; then
            echo "bench-rows: resume plan lock busy after ${_bench_plan_lock_wait}s" \
                "— skipping plan clear (not clearing unlocked); the plan is kept" >&2
            # swallow-ok: closing the fd of a lock we never took
            { exec {_fd}>&-; } 2>/dev/null || true
            return 0
        fi
    else
        echo "bench-rows: cannot open resume plan lock ${BENCH_RESUME_PLAN}.lock" \
            "— skipping plan clear (not clearing unlocked); the plan is kept" >&2
        return 0
    fi
    if [[ -f "$BENCH_RESUME_PLAN" && "$(cat "$BENCH_RESUME_PLAN")" == "$_bench_plan_content" ]]; then
        # swallow-ok: clearing an absent plan is the outcome sought; the bench already succeeded
        rm -f "$BENCH_RESUME_PLAN" 2>/dev/null || true
    elif [[ -f "$BENCH_RESUME_PLAN" ]]; then
        echo "bench-rows: a newer resume plan exists at $BENCH_RESUME_PLAN — keeping it" >&2
    fi
    if [[ "$_fd" =~ ^[0-9]+$ ]]; then
        # swallow-ok: releasing the brief plan lock; a second release is harmless
        flock -u "$_fd" 2>/dev/null || true
        # swallow-ok: closing the plan lock fd; closing twice is harmless
        { exec {_fd}>&-; } 2>/dev/null || true
    fi
    return 0
}

_bench_plan_write "$@"

# Name the log after the FIRST and LAST row, and keep the name bounded.  `$*` joined EVERY
# argument, and rows are addressed by .gguf FILE NAME (the durable identity), so a 6-row
# validation overflowed NAME_MAX and `tee` refused the path before a single bench ran —
# measured 2026-09-17: bench exited 1 with "File name too long" at line 68.  Row NUMBERS hid
# this, because ~20 of them fit comfortably.  Same convention as autotune-rows.sh.
_bench_first="${1#"${1%%[!-]*}"}"
_bench_last="${!#}"
_bench_last="${_bench_last#"${_bench_last%%[!-]*}"}"
_bench_first="${_bench_first//\//_}"
_bench_last="${_bench_last//\//_}"
_bench_first="${_bench_first:0:100}"
_bench_last="${_bench_last:0:100}"
[[ -n "$_bench_first" ]] || _bench_first="all"
[[ -n "$_bench_last" ]] || _bench_last="all"
if (( $# == 1 )); then
    LOG="$LOGDIR/bench-$(date +%Y%m%d-%H%M%S)-rows-${_bench_first}.log"
else
    LOG="$LOGDIR/bench-$(date +%Y%m%d-%H%M%S)-rows-${_bench_first}_to_${_bench_last}.log"
fi
(( ${#LOG} > 240 )) && LOG="${LOG:0:200}-trunc.log"
cd "$REPO" || exit 1

{
    echo "=== bench-validate ${#} row(s): $*"
    echo "=== started $(date -Iseconds)"
    # swallow-ok: the ledger is boot-scoped and absent before the first charge of a boot; absent means zero
    _bench_ledger="$(cat /dev/shm/autotune-cuda-cycles-* 2>/dev/null || echo 0)"
    echo "=== ledger (CUDA cycles; bench launches charge it): $_bench_ledger"
    echo "=== lane held down: $LANE   suspend: $SUSPEND"
    echo "=== TAC_BENCH_FIT=${TAC_BENCH_FIT:-off} (off = measure the CERTIFIED configuration)"
    echo "=== log: $LOG"
} | tee -a "$LOG"

# ── PRE-FLIGHT: another tenant's lock is not ours to stand down for (v15) ───
# Same rule and same measured shape as bin/autotune-rows.sh v33: a foreign holder of the
# investigator GPU lock makes every row refuse its VRAM baseline, so a clean-room entered
# for that run only stops the fleet, the watchdogs and CI runners for nothing.  The
# predicate is the shared bin-side reader (bin/_tac-bin-lib.sh), never a second copy.
if _tac_gpu_foreign_owner; then
    _foreign_holder=""
    # swallow-ok: the recorded pid is diagnostic detail; the refusal below does not depend on it
    _foreign_holder="$(_tac_gpu_lock_holder 2>/dev/null || true)"
    echo "bench-rows: REFUSING — the GPU belongs to another agent's run" \
        "(investigator GPU lock, pid ${_foreign_holder:-unknown}) — nothing was stood down" >&2
    exit 5   # 5 = another tenant owns the card: not ours to take, and not a restart's to fix
fi

# Measure the configuration the row was CERTIFIED with.  Bench mode otherwise fits by
# default (--fit on), which shrinks the served window on the 4 GB card — measured
# 2026-09-16: advertised 8192, served 2048, tps 9.9 against the autotune's 29.13.  With
# --fit off a row whose certified ctx genuinely cannot fit will fail loudly instead of
# being silently measured at a different size, which is the behaviour a validation wants.
export TAC_BENCH_FIT="${TAC_BENCH_FIT:-off}"

trap '_tac_measurement_window_exit' EXIT
trap 'exit 143' TERM  # 143 = 128 + SIGTERM: run EXIT restore trap before dying
trap 'exit 130' INT   # 130 = 128 + SIGINT: run EXIT restore trap before dying
_win_rc=0
_tac_measurement_window_enter "bench-rows" "$SUSPEND" "$REPO" "$LANE" "$LOG" 90 2 || _win_rc=$?
(( _win_rc == 0 )) || exit "$_win_rc"
echo "=== card at start: $(_tac_gpu_used_mib) MiB used" >> "$LOG"

# The repo's own non-interactive function runner; `model bench` accepts several rows.
"$REPO/bin/tac-exec" model bench "$@" >> "$LOG" 2>&1
rc=$?
if (( rc == 0 )); then
    _bench_plan_clear
fi
{
    echo "=== bench exited $rc at $(date -Iseconds)"
    echo "=== log: $LOG"
} | tee -a "$LOG"
exit "$rc"

# end of file
