#!/usr/bin/env bash
# shellcheck shell=bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 7
#   v7 (2026-12-28): document return 3 lock-unavailable codes (§18.3 9.7).
#   v6 (2026-12-23): profile-source comment is plain prose, not a swallow marker.
#   v5 (2026-12-23): shellcheck source directive (lint gate).
#   v4 (2026-12-23): P1 locking.  --plan/--run/--clear serialise on a
#     non-blocking flock ("<plan>.lock") with a named refusal (rc 3), the
#     plan is CLAIMED BY RENAME before the bench runs, and success removes
#     only the claimed file — a plan written during the sweep is no longer
#     deleted by the sweep's success.  A claimed file orphaned by a restart
#     mid-sweep is adopted by the next --run instead of losing the rows.
#     Plans store model FILE NAMES (the row identity): --plan resolves row
#     numbers through the registry at plan time, and --run resolves a legacy
#     numeric plan the same way, refusing by name when a number cannot be
#     resolved rather than benching whatever row now carries it.  Plan
#     writes are tmp+rename.  The bench child is told BENCH_RESUME_CLAIMED=1
#     so bench-rows.sh does not rewrite/clear a plan this script owns.
# bench-resume.sh — make a bench sweep survive a restart.
#
# The autotune campaign has a plan + a boot timer + the box's restart wrapper. The
# bench had none: `bench-rows.sh 1 2 ... 27` held a shell, and a WSL restart (routine
# on this box, because the CUDA cycle ledger is boot-scoped) simply lost the sweep.
#
# Usage:
#   bench-resume.sh --plan <row|file> [<row|file> ...]   write the plan (the gate)
#   bench-resume.sh --run                      claim the plan and run bench-rows.sh
#   bench-resume.sh --status                   show the plan
#   bench-resume.sh --clear                    drop the plan
#
# `--run` is what the boot unit calls. It runs the tracked bench wrapper, which takes
# the box lock and holds the CUDA lane down. The plan is cleared only on success, so a
# failed or interrupted sweep is retried on the next boot rather than silently lost.
#
# Exit codes: 0 ok / nothing to do, 1 refusal or bench failure propagated,
# 2 usage, 3 another bench-resume holds the plan lock (named refusal).
#
# Env seams (pinned by tests/unit/67-bench-resume.bats):
#   TAC_STATE_DIR        state directory (default XDG state/tactical-console)
#   BENCH_RESUME_PLAN    plan path (default $TAC_STATE_DIR/bench-resume.rows)
#   BENCH_RESUME_CMD     the bench command (default this script's own bench-rows.sh)
#   BENCH_RESUME_ARGS    extra args passed before the rows (default none)
#   BENCH_RESUME_REGISTRY registry for row-number resolution
#                         (default $LLM_REGISTRY, else the host profile's)
#
set -uo pipefail

SELF_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
STATE_DIR="${TAC_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tactical-console}"
PLAN="${BENCH_RESUME_PLAN:-$STATE_DIR/bench-resume.rows}"
BENCH="${BENCH_RESUME_CMD:-$SELF_DIR/bench-rows.sh}"
PLAN_LOCK_FD=""

# Print the usage block to stderr, for a usage error.
usage() {
    printf '%s\n' \
        'usage: bench-resume.sh --plan <row|file> [<row|file> ...]' \
        '       bench-resume.sh --run | --status | --clear' >&2
}

# acquire_plan_lock — non-blocking flock on "<plan>.lock", held to process
# exit.  A second bench-resume (boot unit racing a hand run, two --plan
# writers) is refused by name instead of interleaving plan writes or
# claiming the same sweep twice.  The lock file is never unlinked.
acquire_plan_lock() {
    mkdir -p "$(dirname "$PLAN")" || return 1
    if ! command -v flock >/dev/null 2>&1; then
        printf 'ERROR: flock is unavailable — refusing to touch the bench plan unlocked\n' >&2
        return 3  # 3 = flock unavailable
    fi
    if ! exec {PLAN_LOCK_FD}>>"${PLAN}.lock"; then
        printf 'ERROR: cannot open plan lock %s.lock\n' "$PLAN" >&2
        return 1
    fi
    if ! flock -n "$PLAN_LOCK_FD"; then
        printf 'ERROR: another bench-resume holds %s.lock — refusing (a sweep or plan write is in flight)\n' \
            "$PLAN" >&2
        return 3  # 3 = plan lock busy/held by another bench-resume
    fi
    return 0
}

# registry_path — the registry row numbers resolve through: the seam, then
# the environment, then the host profile (01-constants, in a subshell so
# its exports do not leak into this script).  The boot unit carries no
# LLM_REGISTRY, so the profile arm is what makes a legacy numeric plan
# resolvable at boot.
registry_path() {
    if [[ -n "${BENCH_RESUME_REGISTRY:-}" ]]; then
        printf '%s\n' "$BENCH_RESUME_REGISTRY"
        return 0
    fi
    if [[ -n "${LLM_REGISTRY:-}" ]]; then
        printf '%s\n' "$LLM_REGISTRY"
        return 0
    fi
    local _const="$SELF_DIR/../scripts/01-constants.sh"
    [[ -r "$_const" ]] || return 1
    # An unresolvable profile leaves the path empty; the caller refuses by name.
    # shellcheck source=/dev/null
    ( source "$_const" >/dev/null 2>&1; printf '%s\n' "${LLM_REGISTRY:-}" )
}

# resolve_row_number <n> — print the model FILE name row <n> names today,
# or fail.  A file name is the row identity that survives `model scan`
# renumbering; a stored number does not.
resolve_row_number() {
    local _reg _file
    _reg="$(registry_path)"
    [[ -n "$_reg" && -r "$_reg" ]] || return 1
    _file="$(awk -F'|' -v n="$1" '$1 == n {print $3; exit}' "$_reg")"
    [[ -n "$_file" ]] || return 1
    printf '%s\n' "$_file"
}

# write_plan_atomic <line>... — replace the plan by tmp+rename in its own
# directory, so a reader (or a restart) sees the old plan or the new one,
# never a torn half.  Caller holds the plan lock.
write_plan_atomic() {
    local _tmp
    _tmp=$(mktemp "${PLAN}.tmp.XXXXXX") || return 1
    if ! printf '%s\n' "$@" > "$_tmp"; then
        rm -f "$_tmp"
        return 1
    fi
    mv -f "$_tmp" "$PLAN"
}

case "${1:-}" in
    --plan)
        shift
        if (( $# == 0 )); then
            printf 'ERROR: --plan needs at least one row\n' >&2
            # 2 = usage error
            exit 2
        fi
        acquire_plan_lock || exit $?
        resolved=()
        for arg in "$@"; do
            if [[ "$arg" =~ ^[0-9]+$ ]]; then
                if ! file="$(resolve_row_number "$arg")"; then
                    printf 'ERROR: row %s cannot be resolved to a model file (registry: %s) — plan NOT written\n' \
                        "$arg" "$(registry_path)" >&2
                    printf '       plan by model file name instead; numbers do not survive a rescan\n' >&2
                    exit 1
                fi
                resolved+=("$file")
            else
                # File names and bench flags (--eval-only/--no-eval) pass
                # through: both are already renumber-proof.
                resolved+=("$arg")
            fi
        done
        write_plan_atomic "${resolved[@]}" || exit 1
        printf 'bench plan: %s (%s row(s))\n' "$PLAN" "${#resolved[@]}"
        printf '  %s\n' "${resolved[@]}"
        ;;
    --run)
        acquire_plan_lock || exit $?
        # Adopt an orphaned claim: a restart mid-sweep left the claimed
        # plan beside an absent plan, and those rows are still owed.
        if [[ ! -e "$PLAN" ]]; then
            for orphan in "$PLAN".claimed-*; do
                [[ -e "$orphan" ]] || continue
                printf 'adopting orphaned claimed bench plan: %s\n' "$orphan"
                mv "$orphan" "$PLAN"
                break
            done
        fi
        if [[ ! -r "$PLAN" ]]; then
            printf 'no bench plan at %s — nothing to resume\n' "$PLAN"
            exit 0
        fi
        # Claim by rename BEFORE running: from here the plan path is free
        # for a new plan, and this sweep's success removes only its claim.
        claimed="${PLAN}.claimed-$$"
        [[ -e "$claimed" ]] && claimed="${PLAN}.claimed-$$-$(date +%Y%m%d-%H%M%S)"
        if ! mv "$PLAN" "$claimed"; then
            printf 'ERROR: cannot claim bench plan %s\n' "$PLAN" >&2
            exit 1
        fi
        mapfile -t rows < "$claimed"
        # Drop blank lines a hand-edited plan may carry.
        kept=()
        for row in "${rows[@]}"; do
            [[ -n "$row" ]] && kept+=("$row")
        done
        rows=("${kept[@]}")
        if (( ${#rows[@]} == 0 )); then
            rm -f "$claimed"
            printf 'empty bench plan removed\n'
            exit 0
        fi
        # Legacy numeric plan: resolve each number to its file NOW.  An
        # unresolvable number refuses by name and restores the plan —
        # benching whatever row carries the number today is the failure
        # file-name plans exist to prevent.
        resolved=()
        for row in "${rows[@]}"; do
            if [[ "$row" =~ ^[0-9]+$ ]]; then
                if ! file="$(resolve_row_number "$row")"; then
                    printf 'ERROR: plan row %s is a NUMBER the registry (%s) cannot resolve — refusing\n' \
                        "$row" "$(registry_path)" >&2
                    mv "$claimed" "$PLAN"
                    printf 'bench plan KEPT: %s\n' "$PLAN" >&2
                    exit 1
                fi
                printf 'plan row %s resolved to %s\n' "$row" "$file"
                resolved+=("$file")
            else
                resolved+=("$row")
            fi
        done
        printf 'resuming bench: %s\n' "${resolved[*]}"
        # BENCH_RESUME_CLAIMED tells bench-rows.sh this script owns the
        # plan lifecycle, so it must not rewrite or clear the plan path.
        # shellcheck disable=SC2086  # BENCH_RESUME_ARGS is deliberately word-split
        BENCH_RESUME_CLAIMED=1 "$BENCH" ${BENCH_RESUME_ARGS:-} "${resolved[@]}"
        rc=$?
        if (( rc == 0 )); then
            rm -f "$claimed"
            printf 'bench plan cleared: %s\n' "$claimed"
            if [[ -e "$PLAN" ]]; then
                printf 'a newer bench plan was written during the sweep and is KEPT: %s\n' "$PLAN"
            fi
        elif [[ ! -e "$PLAN" ]]; then
            mv "$claimed" "$PLAN"
            printf 'bench plan KEPT (rc=%s): %s\n' "$rc" "$PLAN" >&2
        else
            # A new plan arrived during the failed sweep: never overwrite
            # it, and never lose the failed rows — the claim stays for the
            # next --run to adopt once the new plan has run.
            printf 'bench plan KEPT (rc=%s) as %s — a newer plan exists at %s\n' \
                "$rc" "$claimed" "$PLAN" >&2
        fi
        exit "$rc"
        ;;
    --status)
        if [[ -r "$PLAN" ]]; then
            printf 'plan: %s (%s row(s))\n' "$PLAN" "$(grep -c . "$PLAN")"
            sed 's/^/  /' "$PLAN"
        else
            printf 'plan: none at %s\n' "$PLAN"
        fi
        for orphan in "$PLAN".claimed-*; do
            [[ -e "$orphan" ]] || continue
            printf 'claimed plan in flight or orphaned: %s (%s row(s))\n' \
                "$orphan" "$(grep -c . "$orphan")"
        done
        ;;
    --clear)
        acquire_plan_lock || exit $?
        cleared=0
        if [[ -e "$PLAN" ]]; then
            rm -f "$PLAN"
            cleared=1
        fi
        for orphan in "$PLAN".claimed-*; do
            [[ -e "$orphan" ]] || continue
            rm -f "$orphan"
            cleared=1
        done
        if (( cleared )); then
            printf 'bench plan cleared: %s\n' "$PLAN"
        else
            printf 'no bench plan at %s\n' "$PLAN"
        fi
        ;;
    *)
        usage
        # 2 = usage error
        exit 2
        ;;
esac

# end of file
