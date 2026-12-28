#!/usr/bin/env bash
# llama-lane-retry.sh [unit] — start this box's primary lane once the card is free.
#
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 3
#   v3 (2026-12-28): pointer watchdog. /dev/shm/active_llm was deleted once
#     while the Basalt unit served healthy (external tool; renumber/stale-reap
#     unconditional rms were the in-repo suspects, renumber now guarded).
#     ExecStartPost writes it only at start, so a mid-run deletion left
#     `model list` showing the resident row unmarked until restart. This
#     timer already asks every 5 minutes: when the Basalt lane is ACTIVE
#     and /health says loaded, a missing/wrong pointer is rewritten
#     atomically and named in the log. Expected pointer/port are parsed
#     from the unit file in this repo, never literals here.
#   v2 (2026-12-10): the §18.3 debt the whole-tree lint found on the first commit's push.
#     The one-arm `case` for -h/--help became an `if` (4.2.4: nothing to default), each
#     refusal's `exit 2` carries its reason (9.7), and the hand-written `printf >&2` sites
#     route through one `warn()` helper (10.7 — its own definition is the +1 re-baselined
#     by hand in tools/ratchet-baseline.tsv).  No behaviour changed; 92-lane-arbiter 12/12.
#   v1 (2026-12-10): first cut.  The primary lane is ENABLED at boot, but a start whose
#     ExecCondition (the arbiter) refuses is SKIPPED, and systemd never retries a skipped
#     start — so a boot that lost the card left the lane down all day while the fleet
#     default pointed at it.  This is that retry: the caller's unit, else
#     TAC_HOST_PRIMARY_LANE from the host profile; defer while a heavy job holds the card;
#     then the SAME arbiter as the unit's own start transaction, so it cannot pre-empt a
#     tenant.  Driven by systemd/llama-lane-retry.timer every 5 minutes.
#
# WHY THIS EXISTS (measured 2026-12-10, asus-n1n-rtx-spark).  The primary lane is
# ENABLED at boot, so systemd tries it — but the unit's start transaction carries
# `ExecCondition=llama-lane-arbiter.sh check %n`, and when the condition is non-zero
# systemd SKIPS the start.  A skipped start is not a failed one, so `Restart=` never
# fires: a boot where another CUDA lane held the card left the primary lane down for
# the rest of the day, while the fleet's default model pointed straight at it.  That
# is the one recovery systemd cannot express, and this is it — asking the SAME arbiter,
# so a retry can never pre-empt a live tenant.
#
# THE CARD IS ASKED TWICE, in the order that fails safe: a heavy job (a bench or a
# clean-room) defers the retry outright, because starting a lane beside a measurement
# is the contention the clean-room exists to prevent, and the clean-room's own restore
# returns the fleet to the lane anyway.
#
# Exit: 0 the lane is active or was just started; 1 the start failed;
#       2 refused or deferred (no unit declared, a heavy job holds the card, or the
#       arbiter refused) — nothing was changed.  2 is not a failure, and the unit's
#       SuccessExitStatus names it.
set -uo pipefail

# warn <message> — the ONE stderr path, so a refusal is visible even when the caller
# redirects stdout (`llama-lane-retry.sh > /dev/null`), and §18.3 10.7 counts the redirect
# here instead of at every call site.
warn() { printf 'llama-lane-retry: %s\n' "$*" >&2; }

# Only --help is an option; every other argv is a unit.  An `if` rather than a `case`: a
# one-arm case with no `*)` default reads as an unhandled invitation (§18.3 4.2.4), and
# there is nothing to default.
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]
then
    printf 'usage: llama-lane-retry.sh [unit]\n'
    printf '       with no unit, this box'"'"'s TAC_HOST_PRIMARY_LANE from the host profile\n'
    exit 0
fi

_ROOT="$(cd "$(dirname "$(readlink -f -- "${BASH_SOURCE[0]}")")/.." && pwd)"

_unit="${1:-${TAC_HOST_PRIMARY_LANE:-}}"
if [[ -z "$_unit" ]]
then
    # The lane is a HOST fact, never a literal here: the Dell serves a different unit.
    # Read the CALLER's value first (above) — tac_host_profile_apply exports the profile's
    # own answer unconditionally, so re-applying it over a caller's choice would start this
    # box's lane when another was named.  Measured by the suite below, case "a free card".
    # shellcheck source=tools/host-profile.sh
    if source "$_ROOT/tools/host-profile.sh" >/dev/null 2>&1
    then
        tac_host_profile_apply >/dev/null 2>&1
    fi
    _unit="${TAC_HOST_PRIMARY_LANE:-}"
fi
if [[ -z "$_unit" ]]
then
    warn "REFUSED — no unit named, and this box declares no TAC_HOST_PRIMARY_LANE"
    exit 2   # 2 = refused; nothing was changed
fi

# Already serving: the lane is owed nothing, but its loaded marker may be.
if systemctl --user is-active --quiet "$_unit"
then
    if [[ "$_unit" == "llama-basalt-abliterated-chat.service" ]]
    then
        _unit_file="$_ROOT/systemd/$_unit"
        _pointer_file="${TAC_ACTIVE_LLM_FILE:-/dev/shm/active_llm}"
        # swallow-ok: an unreadable unit file leaves _expected empty and the watchdog skips, named by the ACTIVE line below
        _expected=$(sed -n 's/.*printf.*> \/dev\/shm\/active_llm.*/&/p' "$_unit_file" 2>/dev/null \
            | sed -n 's/.*"\([^"]*\.basalt\)".*/\1/p' | head -n 1)
        # swallow-ok: an unreadable unit file leaves _port empty and the watchdog skips rather than guessing a port
        _port=$(sed -n 's/^ExecStart=.*--port \([0-9]*\).*/\1/p' "$_unit_file" 2>/dev/null | head -n 1)
        if [[ -n "$_expected" && -n "$_port" ]]
        then
            # swallow-ok: a failed health probe reads as not-loaded below and the pointer is left alone, with a warning
            _health=$(curl -s -m 5 "http://127.0.0.1:${_port}/health" 2>/dev/null || true)
            if [[ "$_health" == *'"loaded": true'* || "$_health" == *'"loaded":true'* ]]
            then
                _actual=""
                [[ -f "$_pointer_file" ]] && _actual=$(< "$_pointer_file")
                if [[ "$_actual" != "$_expected" ]]
                then
                    _tmp="${_pointer_file}.tmp.$$"
                    if printf '%s\n' "$_expected" > "$_tmp" && mv "$_tmp" "$_pointer_file"
                    then
                        printf 'llama-lane-retry: %s is ACTIVE — POINTER RESTORED %s (was: %s)\n' \
                            "$_unit" "$_pointer_file" "${_actual:-missing}"
                        exit 0
                    fi
                    warn "pointer restore FAILED for $_pointer_file"
                fi
            else
                warn "$_unit is ACTIVE but /health does not report loaded — pointer left alone"
            fi
        fi
    fi
    printf 'llama-lane-retry: %s is ACTIVE — nothing to do\n' "$_unit"
    exit 0
fi

# A heavy job owns the card.  Deferred rather than refused, because the job will end:
# the timer asks again, and the clean-room's restore is what puts the lane back.
_heavy="${TAC_HEAVY_JOB_BIN:-$_ROOT/bin/heavy-job}"
if _status="$("$_heavy" --status 2>&1)" && [[ "$_status" == *BUSY* ]]
then
    printf 'llama-lane-retry: DEFERRED — a heavy job holds the card (%s)\n' "${_status#heavy-job: }"
    exit 2   # 2 = deferred; nothing was changed, and the next tick asks again
fi

# THE one lane decision.  A refusal changes nothing: no systemd call is made at all.
_arb="$_ROOT/bin/llama-lane-arbiter.sh"
if ! _verdict="$("$_arb" check "$_unit" 2>&1)"
then
    printf 'llama-lane-retry: REFUSED by the arbiter — %s\n' "$_verdict"
    exit 2   # 2 = refused by the lane arbiter; nothing was changed
fi

if systemctl --user start "$_unit"
then
    printf 'llama-lane-retry: STARTED %s — %s\n' "$_unit" "$_verdict"
    exit 0
fi

warn "FAILED to start $_unit"
exit 1
# end of file
