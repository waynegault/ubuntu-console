# shellcheck shell=bash
# ─── Module: 06-hooks ───────────────────────────────────────────────────────
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# TACTICAL_PROFILE_VERSION auto-computes from the sum of all module versions.
# Module Version: 18
#   v18 (2026-12-28): rename mixedCase local lastExit -> last_exit (§18.3 4.3.6).
#   v17 (2026-12-22): classified 4 silent swallows.
#   v16 (2026-12-08): the (.venv) badge also reports a TREE that ships one.  The badge used
#   to require $VIRTUAL_ENV, which only VS Code's python-envs extension set — and both of its
#   modes cost more than the badge was worth here: `command` types `source …/activate` into
#   the scrollback (Wayne objected to the line), `shellStartup` edits the shell rc and failed
#   EACCES against the read-only ~/.bashrc.  Activation is off, so a repo with a .venv showed
#   no badge at all.  __tac_project_venv_label walks up to 8 ancestors with builtin tests only
#   (no fork per prompt) and requires an executable .venv/bin/python{,3}, so an empty .venv
#   directory earns nothing.  An ACTIVE venv still wins, keeping the two meanings separate:
#   set means this shell is in it, derived means this tree has one.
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
        # swallow-ok: a failed activate is warned about on the next lines; its stderr would only duplicate that warning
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
# swallow-ok: an unreadable group list means no sudo badge — the safe default for a cosmetic marker
if [[ " $(id -nG 2>/dev/null) " == *" sudo "* ]]
then
    _TAC_ADMIN_BADGE=" \[${C_Warning}\]${TRI_DOWN}\[${C_Reset}\]"
else
    _TAC_ADMIN_BADGE=""
fi

# __tac_project_venv_label — set _TAC_VENV_LABEL when the CWD is inside a tree that ships a
#   .venv.  Returns 0 when it found one.  Sets a variable instead of printing, because the
#   caller would otherwise need $(…) and fork on every prompt.
#
#   WHY.  The badge used to mean exactly one thing: $VIRTUAL_ENV is set, so this shell is in
#   that venv.  VS Code's python-envs extension is what set it, and its two modes both cost
#   more than the badge is worth here — `command` TYPES `source …/activate` into the
#   scrollback (measured 2026-12-08, the line Wayne objected to), and `shellStartup` edits
#   the shell's rc file, which failed EACCES against the read-only ~/.bashrc (0444, by
#   ruling).  Activation is therefore off, and the badge had to come from somewhere that
#   does not lie about the shell: it now reports the TREE.  An active venv still wins, so
#   the two meanings never conflict — set means active, derived means "this repo has one".
#
#   COST.  A builtin-only upward walk (at most _TAC_VENV_MAX_HOPS stat pairs, no forks) on
#   every prompt.  Bounded because a venv above the workspace root is not the project's.
function __tac_project_venv_label() {
    local _dir="$PWD" _hops=0 _max="${_TAC_VENV_MAX_HOPS:-8}"
    _TAC_VENV_LABEL=""
    while (( _hops < _max )); do
        if [[ -x "$_dir/.venv/bin/python" || -x "$_dir/.venv/bin/python3" ]]
        then
            _TAC_VENV_LABEL=".venv"
            return 0
        fi
        [[ -z "$_dir" || "$_dir" == "/" ]] && break
        _dir="${_dir%/*}"
        [[ -z "$_dir" ]] && _dir="/"
        _hops=$(( _hops + 1 ))
    done
    return 1
}

# custom_prompt_command — PROMPT_COMMAND handler: updates PS1, history, error badge.
function custom_prompt_command() {
    local last_exit=$?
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
    # swallow-ok: `history` is unavailable in non-interactive shells; the empty result is branched on below
    read -ra _hist_arr <<< "$(history 1 2>/dev/null)"
    if [[ "${_hist_arr[0]:-}" != "${__tac_last_hist_num:-}" ]]
    then
        _cmd_ran=1
    fi
    __tac_last_hist_num="${_hist_arr[0]:-}"

    # An empty Enter runs no command — clear the badge so ✗ doesn't persist
    # across empty prompts. Any command that ran keeps its real status.
    (( _cmd_ran )) || last_exit=0

    local ps1_user="\[${C_Highlight}\]\u\[${C_Reset}\]"
    local exit_badge=" \[${C_Error}\]${CROSS_MARK}\[${C_Reset}\] "
    (( last_exit == 0 )) && exit_badge=" \[${C_Success}\]${CHECK_MARK}\[${C_Reset}\] "
    local ps1_path="\[${C_Info}\]\w\[${C_Reset}\]"
    local ps1_venv="" _venv_label=""
    # An ACTIVE venv wins, and its name is taken without a fork ($(basename …) would fork
    # this large shell's address space on every prompt).  With no venv active, fall back to
    # the tree's own .venv — see __tac_project_venv_label for why that exists.
    if [[ -n "${VIRTUAL_ENV:-}" ]]; then
        _venv_label="${VIRTUAL_ENV##*/}"
    elif __tac_project_venv_label; then
        _venv_label="${_TAC_VENV_LABEL:-}"
    fi
    [[ -n "$_venv_label" ]] && ps1_venv=" \[${C_Success}\](${_venv_label})\[${C_Reset}\]"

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
    # swallow-ok: an ss failure reads as port-closed — the conservative answer for a port probe
    ss -tln "sport = :$1" 2>/dev/null | grep -q LISTEN
}

# (Removed 2026-09-20: __wait_for_port — unreferenced repo-wide; callers poll with
# the __test_port primitive or a supervisor instead.)


# end of file

# end of file marker
