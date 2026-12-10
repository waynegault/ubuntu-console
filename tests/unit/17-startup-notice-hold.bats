#!/usr/bin/env bats
# ==============================================================================
# Unit — the loader's startup-notice hold (tactical-console.bashrc)
# ==============================================================================
# Why: the banner is drawn LAST, so it can carry the final
# TACTICAL_PROFILE_VERSION, but `clear` emits ESC[3J — which erases the
# SCROLLBACK as well as the screen.  A notice printed while the modules load was
# therefore destroyed milliseconds after it was written and could not be
# scrolled back to either: measured 2026-09-22, 13-init's loopback0 warning
# flashed before the header and was unrecoverable.
#
# These cases pin the fix.  The assertion is ORDER, not presence: the notice
# must be written after the clear, or the clear will erase it again.
#
# Hermetic: the REAL loader from the repo is exercised, against a throwaway
# module set under $BATS_TEST_TMPDIR, so nothing here reads or mutates this
# machine's console state.  The stub `clear_tactical` prints the marker CLEAR
# instead of clearing the screen — that is what makes the order observable.
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    LOADER="$REPO_ROOT/tactical-console.bashrc"
    FAKE_REPO="$BATS_TEST_TMPDIR/repo"
    FAKE_HOME="$BATS_TEST_TMPDIR/home"
    mkdir -p "$FAKE_REPO/scripts" "$FAKE_HOME"

    # Module 13's stand-in: print the notice, then ask for the banner.  That is
    # the real order — 13-init notices at source time, unconditionally, while the
    # banner is guarded by __TAC_INITIALIZED and deferred to the loader so the
    # header shows the version computed from every module.
    # Both streams are exercised: the hold is at the fd level and must catch both.
    cat > "$FAKE_REPO/scripts/13-init.sh" <<'MOD'
# Module Version: 1
printf '%s\n' "notice-on-stdout"
printf '%s\n' "notice-on-stderr" >&2
if [[ -z "${__TAC_INITIALIZED:-}" ]]
then
    __TAC_DISPLAY_BANNER=1
    __TAC_INITIALIZED=1
fi
MOD

    # Module 5's stand-in: the banner, without a screen clear.
    cat > "$FAKE_REPO/scripts/05-ui-engine.sh" <<'MOD'
# Module Version: 1
clear_tactical() {
    printf '%s\n' "CLEAR"
    __show_header
}
__show_header() {
    printf '%s\n' "HEADER"
}
MOD

    cat > "$FAKE_REPO/scripts/01-constants.sh" <<'MOD'
# Module Version: 1
C_Warning=$'\e[33m'
C_Reset=$'\e[0m'
MOD

    _set_module_list 01-constants 05-ui-engine 13-init
}

# _set_module_list <name...> — write the list the loader reads with mapfile.
_set_module_list() {
    {
        printf 'function __tac_module_list() {\n'
        printf '    printf "%%s\\n"'
        printf ' %s' "$@"
        printf '\n}\n'
    } > "$FAKE_REPO/scripts/_module-list.sh"
}

# _run_loader [NAME=VALUE...] — run the REAL loader in a child interactive shell.
# Extra assignments are added to the child's environment.  Both streams are
# merged: bash writes each printf directly, so the captured order is the real
# write order.
#
# HERMETIC: every knob the loader under test reads is scrubbed from the inherited
# environment first, then the caller's own NAME=VALUE pairs are applied.  Without
# this the suite asserts about whatever shell happens to launch it.
#
# Measured 2026-11-09: ~/.profile exports TAC_STARTUP_NO_CLEAR=1 (a temporary
# debug switch put there on 2026-11-05 so a pre-bash line stays on screen).  The
# loader honours it by drawing neither the clear nor the header, so cases 1, 2, 4
# and 5 went red with `[: : integer expected` while cases 3, 6, 7, 8 and 9 passed
# — and the same file was 9/9 in a shell that had not sourced ~/.profile.  The
# loader was correct; the fixture was reporting the parent environment.
#
# Keep this list equal to the environment the loader actually reads
# (tactical-console.bashrc: __TAC_INITIALIZED, __TAC_DISPLAY_BANNER,
# TAC_STARTUP_NO_CLEAR, TAC_STARTUP_LOG, DEBUG_TAC_STARTUP).
# `env -u` is applied before the assignments, so a case that sets one of these
# itself still wins.
_run_loader() {
    env -u __TAC_INITIALIZED -u __TAC_DISPLAY_BANNER \
        -u TAC_STARTUP_NO_CLEAR -u TAC_STARTUP_LOG -u DEBUG_TAC_STARTUP \
        HOME="$FAKE_HOME" PS1= TERM=dumb \
        TACTICAL_REPO_ROOT="$FAKE_REPO" "$@" \
        bash --noprofile --norc -i -c "source '$LOADER'" 2>&1
}

# _line_of <line> — 1-based number of the first exact match, or empty.
_line_of() {
    grep -n "^$1\$" | head -1 | cut -d: -f1
}

@test "startup notice: a stdout notice lands BELOW the banner, not before the clear" {
    run _run_loader
    [ "$status" -eq 0 ]

    local clear_line header_line notice_line
    clear_line=$(printf '%s\n' "$output" | _line_of "CLEAR")
    header_line=$(printf '%s\n' "$output" | _line_of "HEADER")
    notice_line=$(printf '%s\n' "$output" | _line_of "notice-on-stdout")

    [ -n "$clear_line" ]
    [ -n "$header_line" ]
    [ -n "$notice_line" ]
    # This is the whole fix: after the clear, so the ESC[3J cannot reach it.
    [ "$notice_line" -gt "$clear_line" ]
    [ "$notice_line" -gt "$header_line" ]
}

@test "startup notice: a stderr notice is held too" {
    run _run_loader
    [ "$status" -eq 0 ]

    local header_line notice_line
    header_line=$(printf '%s\n' "$output" | _line_of "HEADER")
    notice_line=$(printf '%s\n' "$output" | _line_of "notice-on-stderr")

    [ -n "$notice_line" ]
    [ "$notice_line" -gt "$header_line" ]
}

@test "startup notice: no banner (already initialized) still reports the notice" {
    run _run_loader __TAC_INITIALIZED=1
    [ "$status" -eq 0 ]

    # Without a banner there is no clear to hide behind, but the notices must
    # still reach the terminal — the hold must not swallow them.
    [[ "$output" == *"notice-on-stdout"* ]]
    [[ "$output" != *"HEADER"* ]]
}

@test "startup notice: the loader's own short-module-count report is held too" {
    # 15-model-recommender is listed but has no file, so the loader prints
    # "Expected N modules, found M" — its own warning, emitted after the module
    # loop and therefore before the banner.
    _set_module_list 01-constants 05-ui-engine 13-init 15-model-recommender

    run _run_loader
    [ "$status" -eq 0 ]

    local header_line warn_line
    header_line=$(printf '%s\n' "$output" | _line_of "HEADER")
    warn_line=$(printf '%s\n' "$output" | grep -n 'Expected 4 modules' | head -1 | cut -d: -f1)

    [ -n "$warn_line" ]
    [ "$warn_line" -gt "$header_line" ]
}

@test "startup notice: an unwritable TMPDIR degrades loudly, after the banner" {
    run _run_loader "TMPDIR=$BATS_TEST_TMPDIR/does-not-exist"
    [ "$status" -eq 0 ]

    local header_line fail_line
    header_line=$(printf '%s\n' "$output" | _line_of "HEADER")
    fail_line=$(printf '%s\n' "$output" | grep -n 'no writable temp file' | head -1 | cut -d: -f1)

    # The degradation must be visible: reported from the place where it can be
    # read (after the banner), never silently — and the notices still get out.
    [ -n "$fail_line" ]
    [ "$fail_line" -gt "$header_line" ]
    [[ "$output" == *"notice-on-stdout"* ]]
}

@test "startup notice: TAC_STARTUP_NO_CLEAR draws NOTHING — no clear and no header" {
    # Debug mode for a startup failure.  Two separate erasers have to be gone:
    #   * `command clear`, whose ESC[3J erases the scrollback as well as the
    #     screen, so an error printed before the hold window opened is lost;
    #   * the header, which is four lines drawn at the cursor and pushes the load
    #     output off the top on a terminal that has already scrolled.
    # Measured 2026-11-02: with the header still drawn, the error text the mode
    # exists to show was gone.  So BOTH are skipped, and the notices are the last
    # thing on screen.
    # Fails if: the clear returns unconditionally, the knob is ignored, or the
    # header comes back into this branch.
    run _run_loader TAC_STARTUP_NO_CLEAR=1
    [ "$status" -eq 0 ]

    [[ "$output" != *"CLEAR"* ]]
    [[ "$output" != *"HEADER"* ]]
    [[ "$output" == *"notice-on-stdout"* ]]
    [[ "$output" == *"notice-on-stderr"* ]]
}

@test "startup notice: TAC_STARTUP_LOG keeps a copy the terminal cannot lose" {
    # A terminal is a lossy place to read a startup failure: a clear, a scroll or
    # a short window all lose it.  The log is the durable copy.
    # Fails if: the file is not written, or it is written AFTER the hold file is
    # removed (then it is empty), or the path is not named for the reader.
    local log="$BATS_TEST_TMPDIR/startup.log"

    run _run_loader "TAC_STARTUP_LOG=$log"
    [ "$status" -eq 0 ]

    [ -f "$log" ]
    grep -q 'notice-on-stdout' "$log"
    grep -q 'notice-on-stderr' "$log"
    [[ "$output" == *"startup log: $log"* ]]
}

@test "startup notice: TAC_STARTUP_LOG is written even when the load was silent" {
    # An empty log is an ANSWER — it proves the load printed nothing — so the file
    # must exist even with no notices to hold.  Fails if the write is inside the
    # `[[ -s ... ]]` guard, where a silent load would produce no file at all.
    local log="$BATS_TEST_TMPDIR/silent.log"

    # Only the constants module: nothing prints, and no 13-init to ask for a banner.
    _set_module_list 01-constants

    run _run_loader "TAC_STARTUP_LOG=$log"
    [ "$status" -eq 0 ]

    [ -f "$log" ]
    [ ! -s "$log" ]
    [[ "$output" == *"startup log: $log (0 bytes)"* ]]
}

@test "preexec: the guard records a command without printing a blank line" {
    # 06-hooks installs a DEBUG trap that records "a command ran" for the exit badge.
    # It must NOT print (v15, 2026-12-08): it used to `echo` a blank line as breathing
    # room, but PS1 already begins with \n, so a command with no output (source,
    # export, cd) left TWO blank lines between its prompt line and the next prompt.
    # This case pins both halves: the guard arms, and no newline is emitted — a
    # regression to `echo` would put a blank line between the two markers again.
    #
    # Run in a child shell so the real trap cannot interfere with BATS's own
    # traps.  PS1 is set so 06-hooks installs the trap at all; HISTFILE is
    # emptied so custom_prompt_command's `history -a` has nothing to append.
    run bash --noprofile --norc -c '
        PS1="$ "
        HISTFILE=
        source "$1"
        echo "STARTUP_GUARD=${__tac_preexec_fired}"
        custom_prompt_command
        echo "AFTER_RESET"
    ' _ "$REPO_ROOT/scripts/06-hooks.sh"
    [ "$status" -eq 0 ]

    # Armed at install time, so the startup sourcing that follows stays silent.
    [ "${lines[0]}" = "STARTUP_GUARD=1" ]
    # Reset by the first prompt, then the next command records the guard again — and
    # emits nothing, so the two markers are adjacent lines.
    # (BATS collapses empty lines out of `lines`, so assert on raw $output.)
    [[ "$output" == $'STARTUP_GUARD=1\nAFTER_RESET' ]]
}

# __drive_prompt — run <feed> through an interactive bash that sources the real
# 06-hooks under a pty, and echo the terminal transcript.
# The badge is built by PROMPT_COMMAND and the DEBUG trap, so neither exists in
# a non-interactive shell: a pty (script(1)) is the only way to observe it.
__drive_prompt() {
    local feed="$1"
    local rc="$BATS_TEST_TMPDIR/prompt-badge.rc"
    cat > "$rc" <<EOF
PS1='TACPROMPT\$ '
export HISTCONTROL=ignoreboth
export HISTFILE="$BATS_TEST_TMPDIR/prompt-badge.hist"
fail_twice() { return 1; }
source "$REPO_ROOT/scripts/06-hooks.sh"
EOF
    script -qec "bash --rcfile '$rc' -i" /dev/null < "$feed"
}

@test "prompt badge: a REPEATED failing command still shows the cross" {
    # The badge must not read ✓ for a failure. 06-hooks used the history number
    # alone to tell "no command ran" from "a command ran", and HISTCONTROL=
    # ignoreboth (01-constants) suppresses a duplicate: the number did not move,
    # so the badge was cleared to ✓. Measured 2026-12-01 — `oc purge` refused
    # with rc=1 twice in a row and the second prompt said ✓.
    local feed="$BATS_TEST_TMPDIR/dup.feed"
    cat > "$feed" <<'FEED'
fail_twice
fail_twice
printf 'BADGE=%s\n' "$([[ "$PS1" == *"$CROSS_MARK"* ]] && echo CROSS || echo CHECK)"
FEED

    run __drive_prompt "$feed"

    [ "$status" -eq 0 ]
    [[ "$output" == *"BADGE=CROSS"* ]]
}

@test "prompt badge: a failing subshell still shows the cross" {
    # `( … )` forks before the DEBUG trap runs, so the trap's guard stays clear
    # for it. The history number is the signal that survives there; without it
    # this failure would read ✓ while the bad command really ran.
    local feed="$BATS_TEST_TMPDIR/subshell.feed"
    cat > "$feed" <<'FEED'
( exit 1 )
printf 'BADGE=%s\n' "$([[ "$PS1" == *"$CROSS_MARK"* ]] && echo CROSS || echo CHECK)"
FEED

    run __drive_prompt "$feed"

    [ "$status" -eq 0 ]
    [[ "$output" == *"BADGE=CROSS"* ]]
}

@test "prompt badge: an empty Enter clears the cross" {
    # The other direction: Enter with no command must not keep ✗ on screen.
    # If "a command ran" is over-detected, the stale cross follows every prompt.
    local feed="$BATS_TEST_TMPDIR/empty.feed"
    cat > "$feed" <<'FEED'
fail_twice

printf 'BADGE=%s\n' "$([[ "$PS1" == *"$CROSS_MARK"* ]] && echo CROSS || echo CHECK)"
FEED

    run __drive_prompt "$feed"

    [ "$status" -eq 0 ]
    [[ "$output" == *"BADGE=CHECK"* ]]
}

# ── the (.venv) badge: the tree, when no venv is active (06-hooks v16) ────────
# The badge used to require $VIRTUAL_ENV, which only VS Code's python-envs extension set.
# Its echo-free mode edits the shell rc and failed EACCES against the read-only ~/.bashrc,
# so activation is off and a repo carrying a .venv showed nothing.  Wayne, 2026-12-08: keep
# the badge in a repo with a venv.  These three cases pin both halves of the rule:
# derived from the TREE when nothing is active, and still overridden by an ACTIVE venv.
# Assertions read the badge via a printed sentinel, because the typed command itself
# contains the literal "(.venv)" and would satisfy a naive substring test.

@test "prompt badge: a repo that ships a .venv shows it from a subdirectory" {
    local proj="$BATS_TEST_TMPDIR/proj" feed="$BATS_TEST_TMPDIR/venv-badge.feed"
    mkdir -p "$proj/.venv/bin" "$proj/src/deep"
    printf '#!/bin/sh\nexit 0\n' > "$proj/.venv/bin/python"
    chmod +x "$proj/.venv/bin/python"
    # From a SUBDIRECTORY, so the upward walk is what is being tested.
    cat > "$feed" <<FEED
cd "$proj/src/deep"
printf 'VENVBADGE=%s\n' "\$([[ "\$PS1" == *"(.venv)"* ]] && echo BADGE || echo NONE)"
FEED

    run __drive_prompt "$feed"

    [ "$status" -eq 0 ]
    [[ "$output" == *"VENVBADGE=BADGE"* ]] \
        || { printf '%s\n' "$output" | tail -5; return 1; }
}

@test "prompt badge: a tree without a .venv shows no venv badge (the control)" {
    # The tree must be a path with no ancestor .venv, and $BATS_TEST_TMPDIR is NOT one on this
    # box: __tac_project_venv_label walks up to 8 ancestors, and ~/.venv exists, so a tree under
    # ~/.cache/bats-test-runner found it on the fourth hop and the control read BADGE (measured
    # 2026-12-10, reproducible in a clean worktree).  /tmp is not an ancestor of anything we
    # create, so this root sees no .venv above it.
    local plain="/tmp/tac-venv-control-$$/plain" feed="$BATS_TEST_TMPDIR/no-venv.feed"
    rm -rf "/tmp/tac-venv-control-$$"
    mkdir -p "$plain/deep"
    cat > "$feed" <<FEED
cd "$plain/deep"
printf 'VENVBADGE=%s\n' "\$([[ "\$PS1" == *"(.venv)"* ]] && echo BADGE || echo NONE)"
FEED

    run __drive_prompt "$feed"
    rm -rf "/tmp/tac-venv-control-$$"

    [ "$status" -eq 0 ]
    [[ "$output" == *"VENVBADGE=NONE"* ]] \
        || { printf '%s\n' "$output" | tail -5; return 1; }
}

@test "prompt badge: an ACTIVE venv still wins over the tree's .venv" {
    local proj="$BATS_TEST_TMPDIR/proj2" feed="$BATS_TEST_TMPDIR/active-venv.feed"
    mkdir -p "$proj/.venv/bin" "$BATS_TEST_TMPDIR/other-venv/bin"
    printf '#!/bin/sh\nexit 0\n' > "$proj/.venv/bin/python"
    chmod +x "$proj/.venv/bin/python"
    export VIRTUAL_ENV="$BATS_TEST_TMPDIR/other-venv"
    # The label must be the ACTIVE venv's, not the tree's.
    cat > "$feed" <<FEED
cd "$proj"
printf 'VENVBADGE=%s\n' "\$([[ "\$PS1" == *"(other-venv)"* ]] && echo ACTIVE || echo WRONG)"
FEED

    run __drive_prompt "$feed"

    [ "$status" -eq 0 ]
    [[ "$output" == *"VENVBADGE=ACTIVE"* ]] \
        || { printf '%s\n' "$output" | tail -5; return 1; }
}

# end of file
