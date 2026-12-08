# shellcheck shell=bash
# ─── Module: 06-hooks ───────────────────────────────────────────────────────
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# TACTICAL_PROFILE_VERSION auto-computes from the sum of all module versions.
# Module Version: 15
#   v15 (2026-12-08): the preexec trap no longer PRINTS a blank line, only records that a
#   command ran.  It used to `echo` for "visual breathing room" before every command's
#   output, but PS1 already begins with \n, so a command producing no output (source,
#   export, cd) left TWO blank lines between its prompt line and the next prompt — read as
#   the console emitting an empty line.  Wayne removed it on sight: one blank before each
#   prompt, none after the command.  The __tac_preexec_fired guard stays because it is one
#   of custom_prompt_command's two "a command actually ran" signals, and the only one that
#   survives HISTCONTROL=ignoreboth suppressing a repeated command (v14, measured
#   2026-12-01).
#   v14 (2026-12-01): the error badge decides "no command ran" from the DEBUG
#   trap's guard instead of the history number.  HISTORY duplication suppression
#   left the number unchanged for a command that DID run, so a repeated failing
#   command (`oc purge` refused twice) showed ✓.
#   v13 (2026-10-30): start __tac_preexec_fired at 1 so the preexec blank line does
#   not fire during startup module sourcing — it was held and replayed after the
#   banner, leaving a double blank line between the header and the first prompt.
#   v12 (2026-10-11): the prompt's venv segment uses a parameter expansion instead of
#   a `basename` subshell — one fewer fork on EVERY prompt of a (large) interactive
#   shell.  Behaviour is unchanged.
# ==============================================================================
# 6. SYSTEM HOOKS & OVERRIDES
# ==============================================================================
# @modular-section: hooks
# @depends: constants, design-tokens, ui-engine
# @exports: cd (override), custom_prompt_command, __test_port,
#   _TAC_ADMIN_BADGE, PROMPT_COMMAND

# ---------------------------------------------------------------------------
# cd — Override to auto-activate/deactivate Python virtual environments.
# Activates .venv/bin/activate when entering a directory that contains one.
# Deactivates when leaving the project root (trailing-slash check prevents
# false positives like /home/wayne/project2 matching /home/wayne/project).
# ---------------------------------------------------------------------------
function cd() {
    # Validate arguments before passing to builtin
    if [[ $# -eq 0 ]]
    then
        builtin cd || return $?
    else
        builtin cd "$@" || return $?
    fi

    # Auto-activate .venv if present in new directory
    if [[ -f "$VENV_DIR/bin/activate" ]]
    then
        # Activate AFTER the cd has completed (builtin cd above already changed PWD).
        # If activation fails, warn but do not abort (the cd itself succeeded).
        if ! source "$VENV_DIR/bin/activate" 2>/dev/null
        then
            printf '%sWarning: .venv/bin/activate failed to source%s\n' "$C_Warning" "$C_Reset" >&2
            # Clear VIRTUAL_ENV to avoid confusion (activation didn't happen).
            # PS1 is left alone: custom_prompt_command rebuilds it on the next
            # prompt, and clearing it here makes the prompt fall back to the
            # bash default until then.
            unset VIRTUAL_ENV
        fi
        return
    fi

    # Auto-deactivate if we left the project root
    # `${VIRTUAL_ENV:-}` — env.sh is sourced under `set -u` by non-interactive
    # launchers, where VIRTUAL_ENV is unset; an unguarded read there makes every
    # `$(cd ... && pwd)` in a thin loader expand to EMPTY.
    if [[ -n "${VIRTUAL_ENV:-}" ]]
    then
        local venv_root
        venv_root=$(dirname "$VIRTUAL_ENV")
        local current_wd
        current_wd=$(pwd -P)
        if [[ "$current_wd" != "$venv_root" && "$current_wd" != "$venv_root/"* ]]
        then
            if type deactivate >/dev/null 2>&1
            then
                # No failure-swallow needed: the `type` guard above already covers
                # "no deactivate", and the trailing `return 0` covers a non-zero from
                # deactivate itself, so a real failure is not artificially hidden.
                deactivate >/dev/null 2>&1
            fi
        fi
    fi

    return 0
}

# Ensure design tokens and glyphs exist so PS1 builds reliably.
# Some environments or partial sources can leave C_* or glyph vars empty;
# provide conservative fallbacks here to avoid producing an empty prompt.
if [[ -z "${C_Reset:-}" ]]
then
    C_Reset=$'\e[0m'
    C_BoxBg=$'\e[38;5;30m'
    C_Text=$'\e[37m'
    C_Dim=$'\e[90m'
    C_Highlight=$'\e[96m'
    C_Success=$'\e[32m'
    C_Warning=$'\e[33m'
    C_Error=$'\e[31m'
    C_Info=$'\e[34m'
fi

# Glyph fallbacks (printable characters; do NOT wrap these in \[ \])
: "${CHECK_MARK:=$'\u2713'}"
: "${CROSS_MARK:=$'\u2717'}"
: "${TRI_DOWN:=$'\u25BC'}"

# Build the admin badge AFTER the C_*/glyph fallbacks above so a partial source
# does not produce a badge with empty colour/glyph codes.
if [[ " $(id -nG 2>/dev/null) " == *" sudo "* ]]
then
    _TAC_ADMIN_BADGE=" \[${C_Warning}\]${TRI_DOWN}\[${C_Reset}\]"
else
    _TAC_ADMIN_BADGE=""
fi

# custom_prompt_command — PROMPT_COMMAND handler: updates PS1, history, error badge.
function custom_prompt_command() {
    local lastExit=$?
    # Did a command actually run since the last prompt? Two signals, because
    # neither is enough alone:
    #   * the DEBUG trap at the end of this module sets the guard for a simple
    #     command in THIS shell, but a compound run in a subshell (`( … )`)
    #     forks before the trap, so the guard stays clear;
    #   * the history number advances even for that subshell, but HISTCONTROL=
    #     ignoreboth (set in 01-constants) and HISTIGNORE drop a command that
    #     DID run. Measured 2026-12-01: `oc purge` refused with rc=1, the
    #     identical second run was suppressed as a duplicate, and the prompt
    #     showed ✓ for the failure.
    # Only when NEITHER signal moves did the user press Enter on an empty line.
    local _cmd_ran=${__tac_preexec_fired:-0}
    __tac_preexec_fired=0
    # Guard HISTFILE: when it is unset there is no file to append to, and
    # `history -a` fails with "HISTFILE: parameter null or not set" on every
    # prompt.
    [[ -n "${HISTFILE:-}" ]] && history -a
    local -a _hist_arr=()
    read -ra _hist_arr <<< "$(history 1 2>/dev/null)"
    if [[ "${_hist_arr[0]:-}" != "${__tac_last_hist_num:-}" ]]
    then
        _cmd_ran=1
    fi
    __tac_last_hist_num="${_hist_arr[0]:-}"

    # An empty Enter runs no command — clear the badge so ✗ doesn't persist
    # across empty prompts. Any command that ran keeps its real status.
    (( _cmd_ran )) || lastExit=0

    local ps1_user="\[${C_Highlight}\]\u\[${C_Reset}\]"
    local exit_badge=" \[${C_Error}\]${CROSS_MARK}\[${C_Reset}\] "
    (( lastExit == 0 )) && exit_badge=" \[${C_Success}\]${CHECK_MARK}\[${C_Reset}\] "
    local ps1_path="\[${C_Info}\]\w\[${C_Reset}\]"
    local ps1_venv=""
    # Fork-free basename: the prompt runs on every command, and a $(basename …)
    # subshell is a fork of this (large) shell's address space on each one.
    [[ -n "${VIRTUAL_ENV:-}" ]] && ps1_venv=" \[${C_Success}\](${VIRTUAL_ENV##*/})\[${C_Reset}\]"

    PS1="\n${ps1_user}${_TAC_ADMIN_BADGE}${exit_badge}${ps1_path}${ps1_venv} \[${C_Dim}\]> \[${C_Reset}\]"
}

# Prepend custom_prompt_command to PROMPT_COMMAND if not already present.
# Uses the ${var:+;$var} idiom to avoid a leading semicolon when PROMPT_COMMAND
# is empty. This chains with any pre-existing PROMPT_COMMAND entries.
# Guard: Only set up interactive prompt features in interactive shells.
if [[ -n "${PS1:-}" ]]
then
    if [[ "${PROMPT_COMMAND:-}" != *"custom_prompt_command"* ]]
    then
        PROMPT_COMMAND="custom_prompt_command${PROMPT_COMMAND:+;$PROMPT_COMMAND}"
    fi

    # Record that a command RAN, for the exit badge in custom_prompt_command.  Nothing is
    # printed (v15): this trap used to `echo` a blank line before every command's output,
    # but PS1 already begins with \n, so a command with no output left two blank lines
    # between its prompt line and the next one.
    #
    # Initialised to 1 so the guard reads "already fired" through the module sourcing that
    # follows this trap's installation: the first prompt's badge must not claim the status
    # of a module-sourcing command.  custom_prompt_command resets it to 0 on each prompt.
    __tac_preexec_fired=1
    trap '[[ "$BASH_COMMAND" == "$PROMPT_COMMAND" || "$BASH_COMMAND" == custom_prompt_command ]] || \
          (( __tac_preexec_fired )) || __tac_preexec_fired=1' DEBUG
fi

# ---------------------------------------------------------------------------
# __test_port — Instant port check via kernel socket table (returns 0 if listening).
# Usage: __test_port <port_number>
# ---------------------------------------------------------------------------
function __test_port() {
    ss -tln "sport = :$1" 2>/dev/null | grep -q LISTEN
}

# (Removed 2026-09-20: __wait_for_port — unreferenced repo-wide; callers poll with
# the __test_port primitive or a supervisor instead.)


# end of file

# end of file marker
