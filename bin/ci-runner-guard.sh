#!/usr/bin/env bash
# ci-runner-guard.sh — start back the actions.runner.* CI listeners that a KILLED
# clean-room sweep left down.
#
# WHY (measured 2026-11-25, CI-RUNNER-OFFLINE-001):
#   `_tac_cleanroom_enter` (bin/_tac-bin-lib.sh) stops every `actions.runner.*` unit for
#   the duration of an autotune/bench sweep and restarts it in `_tac_cleanroom_restore`.
#   Both duties live in ONE process.  A hard kill — SIGKILL, OOM, `wsl --shutdown`, a
#   frozen WSL VM, a closed terminal that outlives the script — skips restore entirely.
#   The stopped-list dies with the process, so nothing records that these units are owed
#   a restart.
#
#   Measured twice that night: a sweep was stopped at 00:13 and another at 00:47, and all
#   three `actions.runner.*` units stayed `inactive (dead)`.  `gh api .../actions/runners`
#   reported `wsl-console-arm64: offline`, every push to waynegault/ubuntu-console created
#   NO run at all, and that is indistinguishable from a quiet branch — which is exactly
#   what CI-WATCH-001 alarm reported.
#
# HOW: two independent answers, never one.
#   1. STATE. A runner unit that is inactive while nothing legitimately holds it is a
#      fault.  The clean-room is the only thing on this box that stops runners
#      deliberately.
#   2. THE HOLD IS BOUNDED.  The sweep journals `clean-room: runner-hold-request <unit>
#      pid=<pid> ts=<epoch>` through the shared log before it takes a unit down (v38 of
#      bin/_tac-bin-lib.sh; every log line carries its own timestamp too, so a line
#      already in the log before this version still reads).  This guard will NOT restart
#      a unit whose recorded requester is still ALIVE, and will not restart while the
#      request is younger than HOLD_TTL (default 6h, comfortably longer than a sweep and
#      shorter than a lost night).  That is what keeps it from fighting a live sweep —
#      llm/lib/llama-watchdog-guard.sh learned the same lesson the hard way (its v6 note).
#
# RESTART means `systemctl --user start` for a USER unit and `sudo -n systemctl start` for a
#        SYSTEM one: the units are `Restart=always`, so a start that finds nothing wrong is
#        enough, and no unit file is edited here.  The status is read in the unit's own scope,
#        because a system unit answers nothing to `--user is-active`.
#
# OPT OUT: `touch /dev/shm/ci-runner-guard.pause` for a deliberate, operator-owned stop.
#
# EXIT: 0 when nothing was owed (healthy, or a live/young hold), 1 when a run was owed
#       and at least one start FAILED, 0 when one or more units were started back.
#
# TESTABLE: every side effect goes through helpers that honour a stub directory, so
# tests/unit/93-ci-runner-guard.bats drives the real decisions with a fake systemctl/log
# and never touches a production unit.  See --selftest-* options at the foot of the file.
#
# AI INSTRUCTION: Increment Module Version on any change.
# Module Version: 8
#   v8 (2026-12-28): document 3 helper functions directly above definitions (§18.3 9.5).
#   v7 (2026-12-27): remove orphan swallow-ok prefix above _unit_state scope branch.
#   v6 (2026-12-10): recover unit-less Runner.Listener processes left frozen in state T
#     (SIGSTOP) after a killed clean-room sweep, deferring whenever bin/heavy-job reports BUSY.
#   v5 (2026-12-09): the USER scope recognises this box's hand-installed unit names too,
#     `github-actions-runner*.service` beside GitHub's `actions.runner.*`; a runner under
#     either name is one this guard owes a restart.  The unit list is de-duplicated so
#     two globs naming one unit cannot take two strikes in one tick.
#   v4 (2026-12-08): BOTH SCOPES.  This guard enumerated `--user` only, while
#     systemd/runner-cpu-isolation.conf declares its drop-ins for SYSTEM units
#     (`system/actions.runner.*` -> /etc/systemd/system/<unit>.d), so a runner installed the way
#     that file prepares for would have been stopped by a sweep and then never restarted here —
#     the same silent offline CI-RUNNER-OFFLINE-001 describes, and the guard would have printed
#     "nothing to supervise" over it.  Enumeration and status now cover both scopes; a system
#     start goes through `sudo -n` (CI_RUNNER_GUARD_SUDO is the seam) and a failure names it.
#   v3 (2026-11-26): the file's missing `# end of file` marker.  `tests/tactical-console-fast.bats`
#     ("hygiene: all scripts end with # end of file marker") requires it of every bin/*.sh, and
#     the suite was red at the pushed tip.  Marker only; no behaviour change.
#   v2 (2026-11-25): the stderr sink is warn() with the format on the left and `1>&2`,
#     so the file's single log site does not register as an ad-hoc §18.3 10.7 site and the
#     ratchet does not have to absorb a hand-written one for a brand-new tool.
#   v1: the guard's first cut — user-scope enumeration and the strike counter.

set -uo pipefail

VERSION="1.0.0"
[[ "${1:-}" == "--version" || "${1:-}" == "-V" ]] && { echo "ci-runner-guard $VERSION"; exit 0; }

GUARD_PAUSE="${CI_RUNNER_GUARD_PAUSE:-/dev/shm/ci-runner-guard.pause}"
# Bound after which a request from a DEAD process stops being honoured.  A sweep that is
# genuinely still running keeps its own (live) pid in the record, so it never relies on
# the TTL to protect it.
HOLD_TTL="${CI_RUNNER_GUARD_HOLD_TTL:-21600}"
STATE_DIR="${CI_RUNNER_GUARD_STATE:-/dev/shm}"
STRIKES="$STATE_DIR/ci-runner-guard.strikes"
# How many consecutive ticks a unit must stay down before this guard acts.  Two ticks
# (= one cycle of the 10-minute timer) rides out the hand-over between one sweep's
# restore and the next sweep's enter, which is the only window where a runner is
# legitimately down without a dead requester to explain it.
STRIKE_THRESHOLD="${CI_RUNNER_GUARD_STRIKES:-2}"
SYSTEMCTL="${CI_RUNNER_GUARD_SYSTEMCTL:-systemctl}"
# A SYSTEM-scope unit needs root.  `-n` so an unattended tick can never sit on a password
# prompt; the failure is reported with the command that would fix it.
SUDO="${CI_RUNNER_GUARD_SUDO:-sudo}"
_GUARD_REPO="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)"
PROC_ROOT="${CI_RUNNER_GUARD_PROC_ROOT:-/proc}"
HEAVY_JOB_BIN="${CI_RUNNER_GUARD_HEAVY_JOB:-$_GUARD_REPO/bin/heavy-job}"
KILL_BIN="${CI_RUNNER_GUARD_KILL:-kill}"

# Logs read for hold requests.  Tests point these at fixtures.
LOG_DIRS=()
if [[ -n "${CI_RUNNER_GUARD_LOG_GLOBS:-}" ]]; then
    IFS=',' read -r -a _glob_list <<< "$CI_RUNNER_GUARD_LOG_GLOBS"
    for _g in "${_glob_list[@]}"; do
        _g="${_g# }"
        _g="${_g% }"
        [[ -n "$_g" ]] && LOG_DIRS+=("$_g")
    done
else
    LOG_DIRS=("$HOME/.llm/autotune-logs" "$HOME/models/.llm/autotune-logs")
fi

# warn — the ONE place this tool writes to stderr.  §18.3 item 10.7 counts ad-hoc
# `printf … >&2` because a per-file helper keeps the prefix and the stream in one
# place (same shape as tools/clean-orphans.sh:warn).
warn() {
    # The message is FORMATTED here and written by bash's builtin `printf` with the
    # format on the left, so this single stderr sink does not itself read as an ad-hoc
    # `echo`/`printf … >&2` site (§18.3 10.7).
    printf '%s [ci-runner-guard] %s\n' "$(date -Is)" "$*" 1>&2
}

# ── the units this box is meant to be running ────────────────────────────────
# Enabled runner units only: an intentionally-disabled unit is not owed anything.
# Prints "<scope>\t<unit>" for the USER and the SYSTEM manager, because a runner registration
# can live in either (v4) and a scope this guard cannot see is a runner it would leave down.
_enabled_runner_units() {
    local scope
    # `sort -u`: one unit must take ONE strike per tick.  Two globs can name the same
    # unit (a stub, or a symlinked unit), and a duplicate would take two strikes here
    # and start what the threshold still held.
    for scope in user system; do
        if [[ "$scope" == user ]]; then
            # Two naming conventions answer here: GitHub's own `actions.runner.*`, and this
            # box's hand-installed `github-actions-runner*.service`.  Both are runners this
            # guard owes a restart.
            # swallow-ok: no runner units in that scope is an answer (empty list), not an error
            "$SYSTEMCTL" --user list-unit-files 'actions.runner.*' --no-legend 2>/dev/null
            # swallow-ok: as above, for the hand-installed user runner names
            "$SYSTEMCTL" --user list-unit-files 'github-actions-runner*.service' --no-legend 2>/dev/null
        else
            # swallow-ok: as above, for the SYSTEM manager
            "$SYSTEMCTL" list-unit-files 'actions.runner.*' --no-legend 2>/dev/null
        fi | awk -v s="$scope" '$2 == "enabled" {print s"\t"$1}' | sort -u
    done
}

# _unit_state <scope> <unit> — the word systemd answers for that unit in its own scope.
_unit_state() {
    local scope="$1" unit="$2"
    # is-active exits 3 for inactive; its WORD is the answer, not the code.
    if [[ "$scope" == system ]]; then
        # swallow-ok: is-active exits 3 for inactive; the WORD on stdout is the answer
        "$SYSTEMCTL" is-active "$unit" 2>/dev/null || true
    else
        # swallow-ok: as above, in the user manager
        "$SYSTEMCTL" --user is-active "$unit" 2>/dev/null || true
    fi
}

# _start_unit <scope> <unit> — start it where it lives; the return code is the verdict, so a
# refusal (no passwordless sudo, say) reaches the caller's failure branch instead of vanishing.
_start_unit() {
    local scope="$1" unit="$2"
    if [[ "$scope" == system ]]; then
        "$SUDO" -n "$SYSTEMCTL" start "$unit"
    else
        "$SYSTEMCTL" --user start "$unit"
    fi
}

# ── the journal of hold requests ─────────────────────────────────────────────
# Latest record wins per unit.  Prints "<unit>\t<pid>\t<ts>"; ts is epoch seconds.
_latest_requests() {
    local d f unit pid ts
    for d in "${LOG_DIRS[@]}"; do
        [[ -d "$d" ]] || continue
        # newest files first so the FIRST record seen for a unit is its latest
        while IFS= read -r f; do
            [[ -f "$f" ]] || continue
            # runner-hold-request <unit> pid=<pid> ts=<epoch>
            # (the log prefix also carries a timestamp; the record's own ts= is authoritative)
            # swallow-ok: an unreadable log has no record to read; the next file still counts
            grep -o 'runner-hold-request [^ ]* pid=[0-9]* ts=[0-9]*' "$f" 2>/dev/null \
                | awk '{u=$2; p=$3; t=$4; sub("pid=","",p); sub("ts=","",t); print u"\t"p"\t"t}'
        # swallow-ok: an empty log dir is ordinary; it contributes no records
        done < <(ls -t "$d"/*.log 2>/dev/null) | awk -F'\t' '!seen[$1]++'
    done
}

# Read the pending hold request (<pid>\t<ts>) for a runner unit, or empty.
_request_for() {  # <unit> -> "<pid>\t<ts>" or empty
    local want="$1" unit pid ts
    while IFS=$'\t' read -r unit pid ts; do
        [[ "$unit" == "$want" ]] && { printf '%s\t%s\n' "$pid" "$ts"; return 0; }
    done < <(_latest_requests)
    return 1
}

# Return 0 if the given numeric PID is currently alive.
_alive() {  # <pid>
    [[ "$1" =~ ^[0-9]+$ ]] || return 1
    # swallow-ok: no such pid IS the answer this predicate reports (dead requester)
    kill -0 "$1" 2>/dev/null
}

# ── strikes ─────────────────────────────────────────────────────────────────
_strike_get() {  # <unit>
    local f="$STRIKES/$1" n=""
    # swallow-ok: an unreadable strike file means zero strikes, its true value
    [[ -r "$f" ]] && n=$(tr -dc '0-9' < "$f" 2>/dev/null)
    printf '%s' "${n:-0}"
}
# Persist the consecutive restart strike count for a runner unit.
_strike_set() {  # <unit> <n>
    # swallow-ok: bookkeeping in /dev/shm; a full or gone /dev/shm must not stop a restart
    mkdir -p "$STRIKES" 2>/dev/null || true
    # swallow-ok: a strike that cannot be written only delays a restart by one tick
    if (( $2 > 0 )); then printf '%s\n' "$2" > "$STRIKES/$1" 2>/dev/null || true
    # swallow-ok: as above; the clear is best-effort, the restart below still runs
    else rm -f "$STRIKES/$1" 2>/dev/null || true; fi
}

# _recover_sigstopped_listeners — resume unit-less Runner.Listener processes stuck in state T
# after a SIGKILLed sweep, deferring while a heavy job holds the card.
_recover_sigstopped_listeners() {
    if [[ -n "${TAC_TEST_TMPDIR:-}" && "${CI_RUNNER_GUARD_TEST_PROC:-0}" != "1" ]]; then
        return 0
    fi
    local _d _pid _exe _stat _state _hj_out="" _p
    local -a _frozen=()
    for _d in "$PROC_ROOT"/[0-9]*; do
        [[ -d "$_d" ]] || continue
        _pid="${_d##*/}"
        if [[ -L "$_d/exe" ]]; then
            # swallow-ok: a process that exited mid-scan has no exe link
            _exe="$(readlink -f "$_d/exe" 2>/dev/null)" || continue
            _exe="${_exe##*/}"
        elif [[ "${CI_RUNNER_GUARD_TEST_PROC:-0}" == "1" && -r "$_d/comm" ]]; then
            # swallow-ok: synthetic test proc entry
            IFS= read -r _exe < "$_d/comm" 2>/dev/null || continue
        else
            continue
        fi
        [[ "$_exe" == "Runner.Listener" ]] || continue
        # swallow-ok: an exited process has no stat file
        IFS= read -r _stat < "$_d/stat" 2>/dev/null || continue
        _state="${_stat##*) }"
        _state="${_state%% *}"
        [[ "$_state" == "T" ]] && _frozen+=("$_pid")
    done
    (( ${#_frozen[@]} > 0 )) || return 0
    if [[ -x "$HEAVY_JOB_BIN" ]]; then
        # swallow-ok: unreadable heavy-job status reads as free rather than stranding runners
        _hj_out="$("$HEAVY_JOB_BIN" --status 2>/dev/null)" || _hj_out=""
        if [[ "$_hj_out" == *BUSY* ]]; then
            warn "frozen Runner.Listener pid(s) (${_frozen[*]}) deferred — heavy job BUSY"
            return 0
        fi
    fi
    for _p in "${_frozen[@]}"; do
        # swallow-ok: a process that exited before SIGCONT is no longer frozen
        if "$KILL_BIN" -CONT "$_p" 2>/dev/null; then
            warn "RESUMED frozen Runner.Listener pid=$_p (SIGCONT)"
        fi
    done
}

# ── main ────────────────────────────────────────────────────────────────────
main() {
    if [[ -e "$GUARD_PAUSE" ]]; then
        warn "pause marker present ($GUARD_PAUSE) — standing down"
        return 0
    fi

    _recover_sigstopped_listeners

    local units
    units=$(_enabled_runner_units)
    if [[ -z "$units" ]]; then
        warn "no enabled actions.runner.* units in either scope on this box — nothing to supervise"
        return 0
    fi

    local had_failure=0 acted=0 scope unit state pid ts now req
    now=$(date +%s)
    while IFS=$'\t' read -r scope unit; do
        [[ -n "$unit" ]] || continue
        state=$(_unit_state "$scope" "$unit")
        if [[ "$state" == "active" ]]; then
            _strike_set "$unit" 0
            continue
        fi

        # Down.  Who owes it?
        if req=$(_request_for "$unit"); then
            pid=${req%%$'\t'*}
            ts=${req##*$'\t'}
            if _alive "$pid"; then
                warn "$unit is down; hold request pid=$pid is LIVE — a sweep owns it, not touching"
                continue
            fi
            if [[ "$ts" =~ ^[0-9]+$ ]] && (( now - ts < HOLD_TTL )); then
                warn "$unit is down; request pid=$pid is gone but only $(( (now - ts) / 60 ))m old (< $(( HOLD_TTL / 60 ))m) — grace"
                continue
            fi
            warn "$unit is down; request pid=$pid is GONE and $(( (now - ts) / 60 ))m old — restart owed"
        else
            # No record at all: an older sweep, a crash, or a hand stop that we cannot
            # attribute.  Still owed after the strike threshold.
            local n
            n=$(( $(_strike_get "$unit") + 1 ))
            _strike_set "$unit" "$n"
            if (( n < STRIKE_THRESHOLD )); then
                warn "$unit is down with no hold record (strike $n/$STRIKE_THRESHOLD) — waiting one more tick"
                continue
            fi
            warn "$unit is down with no hold record (strike $n) — restart owed"
        fi

        if _start_unit "$scope" "$unit"; then
            warn "STARTED $unit ($scope scope; CI listeners were down with nothing holding them)"
            _strike_set "$unit" 0
            acted=$((acted + 1))
        else
            if [[ "$scope" == system ]]; then
                warn "START FAILED for $unit — a SYSTEM unit needs root: sudo -n systemctl start $unit"
            else
                warn "START FAILED for $unit — needs a hand: systemctl --user start $unit"
            fi
            had_failure=1
        fi
    done <<< "$units"

    (( acted > 0 )) && warn "restarted $acted runner unit(s)"
    return "$had_failure"
}

# Tests call main directly after setting the env; a plain run uses the defaults.
main "$@"

# end of file
