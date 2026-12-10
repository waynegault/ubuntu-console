#!/usr/bin/env bash
# llama-lane-retry.sh [unit] — start this box's primary lane once the card is free.
#
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 1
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

case "${1:-}" in
    -h|--help)
        printf 'usage: llama-lane-retry.sh [unit]\n'
        printf '       with no unit, this box'"'"'s TAC_HOST_PRIMARY_LANE from the host profile\n'
        exit 0
        ;;
esac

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
    printf 'llama-lane-retry: REFUSED — no unit named, and this box declares no TAC_HOST_PRIMARY_LANE\n' >&2
    exit 2
fi

# Already serving: nothing is owed, and nothing is written.
if systemctl --user is-active --quiet "$_unit"
then
    printf 'llama-lane-retry: %s is ACTIVE — nothing to do\n' "$_unit"
    exit 0
fi

# A heavy job owns the card.  Deferred rather than refused, because the job will end:
# the timer asks again, and the clean-room's restore is what puts the lane back.
_heavy="${TAC_HEAVY_JOB_BIN:-$_ROOT/bin/heavy-job}"
if _status="$("$_heavy" --status 2>&1)" && [[ "$_status" == *BUSY* ]]
then
    printf 'llama-lane-retry: DEFERRED — a heavy job holds the card (%s)\n' "${_status#heavy-job: }"
    exit 2
fi

# THE one lane decision.  A refusal changes nothing: no systemd call is made at all.
_arb="$_ROOT/bin/llama-lane-arbiter.sh"
if ! _verdict="$("$_arb" check "$_unit" 2>&1)"
then
    printf 'llama-lane-retry: REFUSED by the arbiter — %s\n' "$_verdict"
    exit 2
fi

if systemctl --user start "$_unit"
then
    printf 'llama-lane-retry: STARTED %s — %s\n' "$_unit" "$_verdict"
    exit 0
fi

printf 'llama-lane-retry: FAILED to start %s\n' "$_unit" >&2
exit 1
# end of file
