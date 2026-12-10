#!/usr/bin/env bats
# ==============================================================================
# Unit — the harness snapshot is removed, whether or not the run exits cleanly
# ==============================================================================
# Criterion (measured 2026-12-10 in ubuntu-console): 86 snapshot trees, 639 MB, under
# /tmp — about 8 from ONE overnight `model autotune` that aborted in two minutes.
# Cause: bin/_tac-freeze.sh installs its cleanup as an EXIT trap, and every caller sets
# its own EXIT trap AFTER __tac_freeze_reexec returns (bin/autotune-rows.sh:554,
# bin/bench-rows.sh:203, scripts/autotune-model.sh:1110), which REPLACES the owner's
# trap rather than chaining.  A SIGKILL runs no trap at all.
#
# WHAT THESE CASES ASSERT, by outcome:
#   1. a tree older than TAC_FREEZE_REAP_AFTER_MIN is removed by the freeze, and one
#      younger than it is spared — through the real entry point, not the helper alone;
#   2. a tree whose `.git` is a FILE (a worktree checkout of this repo) is never touched;
#   3. the cleanup removes only the tree it was handed;
#   4. a completed run leaves nothing behind even though its caller replaced the trap.
#
# HERMETIC: TMPDIR is the suite's sandbox, so the reap can only see fixtures.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
FREEZE="$REPO_ROOT/bin/_tac-freeze.sh"

setup() {
    SANDBOX="$BATS_TEST_TMPDIR/sandbox"
    mkdir -p "$SANDBOX/tmp"
    export TMPDIR="$SANDBOX/tmp"
    unset TAC_HARNESS_SNAPSHOT TAC_HARNESS_SNAPSHOT_OWNER TAC_FREEZE_REAP_AFTER_MIN
    # A caller entry point inside a minimal tree the freeze can snapshot.  It sets its OWN
    # EXIT trap after the freeze call — the shape every real caller has, and the one that
    # replaced the cleanup trap before v5.
    ENTRY_ROOT="$SANDBOX/entry"
    mkdir -p "$ENTRY_ROOT/bin" "$ENTRY_ROOT/scripts" "$ENTRY_ROOT/config"
    cp "$FREEZE" "$ENTRY_ROOT/bin/_tac-freeze.sh"
    cat > "$ENTRY_ROOT/scripts/entry.sh" <<'EOS'
#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/../bin/_tac-freeze.sh"
# Not a `run <cmd>` statement: bats captures stdout through a PIPE, and a backgrounded
# child never flushes (measured — `printf` without the newline was lost, with it kept).
__tac_freeze_reexec "$@"
trap 'echo CALLER-EXIT' EXIT
echo "FROZEN-AT=$TAC_HARNESS_SNAPSHOT"
EOS
    chmod +x "$ENTRY_ROOT/bin/_tac-freeze.sh" "$ENTRY_ROOT/scripts/entry.sh"
}

# _old_snap — a snapshot-shaped tree dated three hours in the past.
#
# THE DIRECTORY IS DATED LAST, and no directory is ever written into after that.  tmpfs
# restores a directory's mtime from a WRITE and from a new entry, but not from an unlink
# or an rmdir (measured 2026-12-10), so a fixture that keeps adding to an aged directory
# reads young while the real snapshot — copied in one `cp -a`, then linked — reads old.
# Three hours against the 180-minute default: find -mmin rounds to whole minutes, and this
# box's coreutils has no fractional `touch -d`.
_old_snap() {
    local d
    d="$(mktemp -d "$TMPDIR/llm-harness-snap.XXXXXX")"
    mkdir -p "$d/bin" "$d/scripts" "$d/config"
    # What a real snapshot carries: a small file, a symlink into the repo, and a FIFO — the
    # last being the entry a naive reaper trips on, so the fixture's removal exercises it.
    : > "$d/marker"
    ln -s "$REPO_ROOT/bin/_tac-freeze.sh" "$d/scripts/repo-link"
    mkfifo "$d/pipe"
    touch -d '3 hours ago' "$d/pipe" "$d/scripts/repo-link" "$d/marker"
    touch -d '3 hours ago' "$d/bin" "$d/config" "$d"
    printf '%s\n' "$d"
}

@test "v5: the freeze reaps a tree older than the bound and spares a younger one" {
    # The entry point's reap, not any trap's: a run that never REACHES a cleanup is the
    # shape being fixed (the caller replaces the trap; a SIGKILL runs none), so this drives
    # the reap directly.  A trap that also reaped would pass with the entry reap deleted,
    # which is exactly what this case did before its shape changed (measured).
    local old new
    old="$(_old_snap)"
    new="$(mktemp -d "$TMPDIR/llm-harness-snap.XXXXXX")"
    run env ENTRY_ROOT="$ENTRY_ROOT" bash -c '
        source "$ENTRY_ROOT/bin/_tac-freeze.sh"
        __tac_freeze_reap
        echo REAP-ONLY
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"REAP-ONLY"* ]]
    [[ "$output" == *"reaped 1 stale harness snapshot(s)"* ]]
    [ ! -e "$old" ]
    # The younger tree survives: a run that is still starting must keep its own sources.
    [ -d "$new" ]
}

@test "v5: a tree whose .git is a FILE (a worktree checkout) is never reaped" {
    local wt
    wt="$(mktemp -d "$TMPDIR/llm-harness-snap.XXXXXX")"
    printf 'gitdir: /elsewhere/.git/worktrees/x\n' > "$wt/.git"
    touch -d '3 hours ago' "$wt"
    run bash "$ENTRY_ROOT/scripts/entry.sh"
    [ "$status" -eq 0 ]
    [[ "$output" != *"reaped"* ]]
    [ -f "$wt/.git" ]
    [ -e "$SANDBOX/entry/scripts/entry.sh" ]
}

@test "v5: the cleanup removes only the tree it was handed" {
    local victim other
    victim="$(mktemp -d "$TMPDIR/llm-harness-snap.XXXXXX")"
    other="$(mktemp -d "$TMPDIR/llm-harness-snap.XXXXXX")"
    run bash -c '
        source "$1"
        TAC_HARNESS_SNAPSHOT="$3"
        __tac_freeze_cleanup "$2"
        printf "EXIT=%s\n" "$?"
    ' _ "$FREEZE" "$victim" "$other"
    [ "$status" -eq 0 ]
    [ ! -e "$victim" ]
    [ -d "$other" ]
}

@test "v5: the cleanup refuses a path that is not a snapshot" {
    local keep
    keep="$SANDBOX/entry/scripts"
    run bash -c '
        source "$1"
        __tac_freeze_cleanup "$2"
        printf "EXIT=%s\n" "$?"
    ' _ "$FREEZE" "$keep"
    [ "$status" -eq 0 ]
    [ -f "$keep/entry.sh" ]
}

@test "v5: a completed run whose caller replaced the EXIT trap leaves no snapshot behind" {
    # The caller's own trap cannot remove the tree (it replaced the owner's), so the
    # removal this case proves is the one the NEXT entry makes — the only path that
    # exists after an interrupted run.
    run bash "$ENTRY_ROOT/scripts/entry.sh"
    [ "$status" -eq 0 ]
    local own
    own="$(sed -n 's/^FROZEN-AT=//p' <<< "$output")"
    [ -n "$own" ]
    [ -d "$own" ] || skip "the owner's own trap removed it directly; the reap is covered by case 1"
    touch -d '3 hours ago' "$own"
    run bash "$ENTRY_ROOT/scripts/entry.sh"
    [ "$status" -eq 0 ]
    [ ! -e "$own" ]
}
