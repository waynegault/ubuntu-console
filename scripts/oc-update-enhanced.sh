#!/usr/bin/env bash
# ==============================================================================
# oc-update-enhanced — Enhanced OpenClaw updater helper
# ==============================================================================
# AI INSTRUCTION: Increment version on significant changes.
# Module Version: 3
#   v3 (2026-12-28): document 4 update helper functions directly above definitions (§18.3 9.5).
#
# v2 (2026-10-01): the update's output is STREAMED, not buffered. v1 captured it with
# `_out=$(openclaw update 2>&1)` and printed it only after the command returned, so a
# long run looked like a dead command: measured 2026-10-01, the 02:18 run held the
# state DB in offline maintenance for ~24 minutes (the gateway's starts were refused
# by design throughout) and printed nothing until it exited. It now streams via `tee`
# into a temp log, and `rc` is the UPDATE's status, not tee's. The log is still read
# back for the permission-error check below, so that path is unchanged.
#
# Behavior:
# - Runs `openclaw update` directly.
# - If update fails with a permissions error, attempts ownership repair on
#   common OpenClaw state/config/cache directories (via sudo when available),
#   then retries once.

set -euo pipefail

# Print a formatted status line for the OpenClaw update helper.
_print() {
    printf '%s\n' "$*"
}

_log_file="$(mktemp)"
trap 'rm -f "$_log_file"' EXIT

# Run the underlying OpenClaw update command and capture its output.
_run_update() {
    local _rc
    openclaw update 2>&1 | tee "$_log_file"
    _rc=${PIPESTATUS[0]}
    return "$_rc"
}

# Return 0 when update output indicates a filesystem permission error.
_looks_like_permission_error() {
    local _text="${1:-}"
    [[ "$_text" =~ [Pp]ermission[[:space:]]denied ]] \
        || [[ "$_text" =~ [Oo]peration[[:space:]]not[[:space:]]permitted ]] \
        || [[ "$_text" =~ [Nn]ot[[:space:]]permitted ]] \
        || [[ "$_text" =~ EACCES ]] \
        || [[ "$_text" =~ EPERM ]]
}

# Repair ownership on OpenClaw install paths before retrying an update.
_repair_ownership() {
    local _changed=0
    local _dir
    local _dirs=(
        "$HOME/.openclaw"
        "$HOME/.cache/openclaw"
        "$HOME/.config/openclaw"
    )

    if ! command -v sudo >/dev/null 2>&1
    then
        _print "[oc-update-enhanced] sudo not available; cannot auto-repair permissions."
        return 1
    fi

    for _dir in "${_dirs[@]}"
    do
        [[ -e "$_dir" ]] || continue

        if [[ ! -w "$_dir" ]]
        then
            _print "[oc-update-enhanced] repairing ownership: $_dir"
            if sudo chown -R "$USER:$USER" "$_dir" >/dev/null 2>&1
            then
                _changed=1
            fi
        fi
    done

    (( _changed == 1 ))
}

if ! command -v openclaw >/dev/null 2>&1
then
    _print "[oc-update-enhanced] openclaw CLI is not installed or not on PATH."
    exit 1
fi

_print "[oc-update-enhanced] checking for updates..."
update_rc=0
# `|| update_rc=$?` keeps `set -e` from aborting on a failed update, so the
# permission-repair-and-retry path below is actually reachable. The update's output
# already went to the terminal as it ran (see _run_update); this only reads it back
# for the permission-error classification.
_run_update || update_rc=$?
update_output="$(cat "$_log_file")"

if (( update_rc == 0 ))
then
    _print "[oc-update-enhanced] update completed."
    exit 0
fi

if ! _looks_like_permission_error "$update_output"
then
    _print "[oc-update-enhanced] update failed (non-permission error)."
    exit "$update_rc"
fi

_print "[oc-update-enhanced] permission issue detected; attempting automatic repair."
if ! _repair_ownership
then
    _print "[oc-update-enhanced] no permissions were changed; retry skipped."
    exit "$update_rc"
fi

_print "[oc-update-enhanced] retrying update after repair..."
retry_rc=0
_run_update || retry_rc=$?

if (( retry_rc == 0 ))
then
    _print "[oc-update-enhanced] update completed after repair."
    exit 0
fi

_print "[oc-update-enhanced] update still failed after repair."
exit "$retry_rc"

# end of file

# end of file marker
