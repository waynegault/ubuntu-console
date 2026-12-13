#!/usr/bin/env bats
# ==============================================================================
# Unit — the [17/20]-family report rows: a FAILED probe is not a clean answer
# ==============================================================================
# WHY THIS EXISTS (2026-09-24): five report/probe fixes landed in 08-maintenance.sh
# (commit b064adcc) and two of the functions involved — check-graph-integrity and
# copy_path — had NO test at all, which is how they came to report a failure as a
# success in the first place:
#
#   * check-graph-integrity read three failed sqlite3 queries as 0 orphans, 0 duplicates
#     and 0 isolated nodes: a BROKEN registry reported as a CLEAN graph;
#   * copy_path printed "[Clipboard] <path>" in the SUCCESS colour whether or not
#     clip.exe existed, so a copy that never happened read as one that did;
#   * __set_cooldown rewrote the cooldown DB from a source it could not read, which
#     drops every OTHER step's cooldown;
#   * and `up` swallows a failed loopback repair, so its own "[COMPLETED WITH N
#     ISSUE(S)]" line could say 0 while 127.0.0.2 was missing.
#
# Each case asserts the ROW and the return code, because "it printed something" is not
# the property: the property is that the reader can tell the two apart.
#
# HERMETIC: HOME, OC_ROOT and the cooldown DB are sandboxed; no case touches a real
# registry, a real log or the Windows clipboard.
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export REPO_ROOT
    SANDBOX="$(mktemp -d)"
    export SANDBOX
    export HOME="$SANDBOX/home"
    export TAC_TEST_TMPDIR="$SANDBOX/tac"
    export TAC_CACHE_DIR="$SANDBOX/cache"
    mkdir -p "$HOME" "$TAC_TEST_TMPDIR" "$TAC_CACHE_DIR"

    # shellcheck source=env.sh
    source "$REPO_ROOT/env.sh"

    # Stubs AFTER the source: a loader re-defines the real functions on top of anything
    # stubbed earlier.  __tac_line/__tac_info are flattened so the assertions can match
    # the status words without colour codes.
    __tac_line() { printf 'LINE %s\n' "$*"; }
    __tac_info() { printf 'INFO %s\n' "$*"; }
    __tac_header() { printf 'HEADER %s\n' "$*"; }

    # The registry the graph check reads, AFTER the source so 01-constants.sh cannot
    # win: OC_ROOT is exported by that module, and the check builds
    # "$OC_ROOT/memory/registry.sqlite" from it.
    export OC_ROOT="$SANDBOX/oc"
    mkdir -p "$OC_ROOT/memory"
    export CooldownDB="$SANDBOX/cooldowns.txt"
    touch "$CooldownDB"
}

teardown() {
    cd /
    rm -rf "$SANDBOX"
}

@test "graph-integrity: an unreadable registry is CHECK FAILED, never a clean graph" {
    # A real file at the real path, but not a database: sqlite3 refuses it, which is the
    # shape the old code read as "0 orphans / 0 duplicates / nothing to report".
    printf 'this is not a sqlite database\n' > "$OC_ROOT/memory/registry.sqlite"

    run check-graph-integrity
    [ "$status" -eq 2 ]
    [[ "$output" == *"[CHECK FAILED - the registry could not be queried]"* ]]
    [[ "$output" != *"clean"* ]]
}

@test "graph-integrity: a broken registry with --quiet still fails the check" {
    # --quiet silences the ROW, not the verdict: a caller that asked for no output must
    # still be able to see, from the exit code, that the check could not run.
    printf 'not a database either\n' > "$OC_ROOT/memory/registry.sqlite"

    run check-graph-integrity --quiet
    [ "$status" -eq 2 ]
    [[ -z "$output" ]]
}

@test "disk audit: an empty df listing is a SKIP, not a clean audit" {
    # The row [ALL MOUNTS < 90%] claimed a clean audit whenever the loop produced no
    # warnings — including when df listed NOTHING, which is what a df that could not run
    # prints.  The step ran on a box where the audit was therefore vacuous.
    mkdir -p "$SANDBOX/bin"
    cat > "$SANDBOX/bin/df" <<'SH'
#!/usr/bin/env bash
exit 1
SH
    chmod +x "$SANDBOX/bin/df"

    local err=0
    PATH="$SANDBOX/bin:$PATH" __up_disk_audit "$(date +%s)" 1 err > "$SANDBOX/out.txt" 2>&1

    run cat "$SANDBOX/out.txt"
    [[ "$output" == *"[SKIP - df listed no mounts]"* ]]
    [[ "$output" != *"ALL MOUNTS < 90%"* ]]
    [ "$err" = "0" ]
}

@test "disk audit: a normal listing still reports that the mounts are fine" {
    # The other direction: an answered df must keep the clean row, or the guard would have
    # turned a working audit into a permanent skip.
    mkdir -p "$SANDBOX/bin"
    # df --output=pcent,target prints a header, then two columns: percentage, mount point.
    cat > "$SANDBOX/bin/df" <<'SH'
#!/usr/bin/env bash
printf 'Use%% Mounted on\n 42%% /\n'
SH
    # findmnt is stubbed too: the case must not read the box's own mount flags, or "/" on a
    # read-only host root would turn this into the skip path.
    cat > "$SANDBOX/bin/findmnt" <<'SH'
#!/usr/bin/env bash
printf '/ rw,relatime\n'
SH
    chmod +x "$SANDBOX/bin/df" "$SANDBOX/bin/findmnt"

    local err=0
    PATH="$SANDBOX/bin:$PATH" __up_disk_audit "$(date +%s)" 1 err > "$SANDBOX/out.txt" 2>&1

    run cat "$SANDBOX/out.txt"
    [[ "$output" == *"ALL MOUNTS < 90%"* ]]
    [[ "$output" != *"SKIP"* ]]
    [ "$err" = "0" ]
}

@test "disk audit: a read-only mount at 100% is not LOW SPACE" {
    # Measured 2026-12-13: WSL mounts its kernel-headers image (/usr/src/linux-headers-*,
    # a fixed-size ext4 on /dev/sdb) READ-ONLY and fully allocated, so `up` reported
    # [100% USED - LOW SPACE] for a mount nothing can be freed on — the same false issue
    # v78 removed for the linux-tools VHD.  The row is keyed on the mount FLAG, so any
    # read-only image is covered rather than the one path being allow-listed.
    mkdir -p "$SANDBOX/bin"
    cat > "$SANDBOX/bin/df" <<'SH'
#!/usr/bin/env bash
printf 'Use%% Mounted on\n100%% /usr/src/linux-headers-9.9-test\n'
SH
    cat > "$SANDBOX/bin/findmnt" <<'SH'
#!/usr/bin/env bash
printf '/usr/src/linux-headers-9.9-test ro,relatime\n'
SH
    chmod +x "$SANDBOX/bin/df" "$SANDBOX/bin/findmnt"

    local err=0
    PATH="$SANDBOX/bin:$PATH" __up_disk_audit "$(date +%s)" 1 err > "$SANDBOX/out.txt" 2>&1

    run cat "$SANDBOX/out.txt"
    [[ "$output" != *"LOW SPACE"* ]]
    [ "$err" = "0" ]
}

@test "disk audit: the same full mount is LOW SPACE when it is writable" {
    # The falsifier for the case above: same percentage, same path, only the mount flag
    # differs.  Without it the skip could be passing because the row was never reached.
    mkdir -p "$SANDBOX/bin"
    cat > "$SANDBOX/bin/df" <<'SH'
#!/usr/bin/env bash
printf 'Use%% Mounted on\n100%% /usr/src/linux-headers-9.9-test\n'
SH
    cat > "$SANDBOX/bin/findmnt" <<'SH'
#!/usr/bin/env bash
printf '/usr/src/linux-headers-9.9-test rw,relatime\n'
SH
    chmod +x "$SANDBOX/bin/df" "$SANDBOX/bin/findmnt"

    local err=0
    PATH="$SANDBOX/bin:$PATH" __up_disk_audit "$(date +%s)" 1 err > "$SANDBOX/out.txt" 2>&1

    run cat "$SANDBOX/out.txt"
    [[ "$output" == *"LOW SPACE"* ]]
    [ "$err" = "1" ]
}

@test "openclaw doctor: the timeout budget exceeds the measured warm run" {
    # Measured 2026-12-13, OpenClaw 2026.12.10 on this box: `doctor --non-interactive`
    # completes in 115 s, so v75's 30 s cap made [TIMED OUT] the only row the step could
    # ever print.  The floor below is that measurement; a budget at or under it is the
    # defect, whatever number is written.
    #
    # The match is anchored to the CODE line: the changelog above quotes v75's old
    # `timeout -k 5 30 openclaw doctor …`, and an unanchored grep read that first — the
    # history entry becoming the "budget" is exactly the false pass this case must not have.
    local measured=115
    run grep -oE '^[[:space:]]*timeout -k 5 [0-9]+ openclaw doctor' "$REPO_ROOT/scripts/08-maintenance.sh"
    [ "$status" -eq 0 ]
    [ "${#lines[@]}" -eq 1 ]

    local budget
    budget=$(printf '%s\n' "$output" | awk 'NR == 1 { print $4 }')
    [[ "$budget" =~ ^[0-9]+$ ]]
    [ "$budget" -gt "$measured" ]
}

@test "docs sync: a drift report replays the checker's DRIFT lines and nothing else" {
    # The row said "update the file the check named" while __docs_sync_check sent the
    # checker's output to /dev/null — measured 2026-12-13, a peer's five uncommitted cases
    # produced three DRIFT lines that the reader could not see, so the warning named no file.
    mkdir -p "$SANDBOX/repo/tools"
    cat > "$SANDBOX/repo/tools/docs-sync-check.sh" <<'SH'
#!/usr/bin/env bash
echo "  OK: module count (16)"
echo "  DRIFT: README unit count — expected 'BATS unit tests (1234 tests' in README.md"
echo "DOCS DRIFT DETECTED — update the file named above to match the repo."
exit 1
SH
    chmod +x "$SANDBOX/repo/tools/docs-sync-check.sh"
    export TACTICAL_REPO_ROOT="$SANDBOX/repo"

    run __docs_sync_check report
    [ "$status" -eq 1 ]
    [[ "$output" == *"DRIFT: README unit count"* ]]
    [[ "$output" == *"DOCS DRIFT DETECTED"* ]]
    [[ "$output" != *"OK: module count"* ]]
}

@test "npm snapshot: a failed read is reported, never an empty global root" {
    # The snapshot is the net that makes a broken `npm update -g` reify recoverable, and an
    # unreadable one used to be indistinguishable from "nothing is installed".
    mkdir -p "$SANDBOX/bin"
    cat > "$SANDBOX/bin/npm" <<'SH'
#!/usr/bin/env bash
exit 7
SH
    chmod +x "$SANDBOX/bin/npm"

    PATH="$SANDBOX/bin:$PATH" run __npm_global_snapshot
    [ "$status" -eq 1 ]
    # The failure travels by EXIT STATUS: stdout is the snapshot data, and the caller turns
    # the status into a row.  A stderr note here would also have been a new hand-written >&2.
    [[ -z "$output" ]]
}

@test "cl report: a systemctl that cannot list is CHECK FAILED, not \"no ghost units\"" {
    mkdir -p "$SANDBOX/bin"
    cat > "$SANDBOX/bin/systemctl" <<'SH'
#!/usr/bin/env bash
exit 1
SH
    chmod +x "$SANDBOX/bin/systemctl"
    __CL_WIN_GHOSTS=()

    PATH="$SANDBOX/bin:$PATH" __cl_report_system > "$SANDBOX/out.txt" 2>&1

    run cat "$SANDBOX/out.txt"
    [[ "$output" == *"[CHECK FAILED - systemctl could not list]"* ]]
    [[ "$output" != *"Systemd ghost units [NONE]"* ]]
}

@test "cl report: the broken-symlink count is only claimed when the walk succeeded" {
    # Static, for the same reason as the loopback wiring: the caller lives inside the report
    # body, and driving that end to end is its own change.  What matters is that the COUNT is
    # gated on find's status rather than piped into wc, which discards it.
    grep -q 'if ! _broken_out=$(__find_broken_links)' "$REPO_ROOT/scripts/08-maintenance.sh" \
        || { echo "the broken-symlink count is not gated on find's exit status"; return 1; }
    run grep -c '__find_broken_links | wc -l' "$REPO_ROOT/scripts/08-maintenance.sh"
    [ "$output" = "0" ]
}

@test "copy_path: a missing clip.exe is a reported failure, not a quiet success" {
    # An empty PATH directory as the only source of clip.exe: `command -v` finds nothing,
    # which is the state the old row mis-reported in the SUCCESS colour.
    _stub_dir="$SANDBOX/empty-bin"
    mkdir -p "$_stub_dir"
    PATH="$_stub_dir:/usr/bin:/bin" run copy_path
    [ "$status" -eq 1 ]
    [[ "$output" == *"[COPY FAILED - clip.exe unavailable or refused]"* ]]
    [[ "$output" != *"[$(pwd)]"* ]]
}

@test "copy_path: a working clip.exe still reports the copy" {
    mkdir -p "$SANDBOX/bin"
    cat > "$SANDBOX/bin/clip.exe" <<'SH'
#!/usr/bin/env bash
cat > /dev/null
SH
    chmod +x "$SANDBOX/bin/clip.exe"

    PATH="$SANDBOX/bin:/usr/bin:/bin" run copy_path
    [ "$status" -eq 0 ]
    [[ "$output" == *"[$(pwd)]"* ]]
    [[ "$output" != *"COPY FAILED"* ]]
}

@test "cooldown: a DB that cannot be read is left alone, and says so" {
    # The rewrite is a read-modify-write, so a failed READ must not become a write: doing
    # so drops every other step's cooldown and makes apt/npm re-fire early.  chmod 000 is
    # the cheapest unreadable DB (the tests run as the owning user, not root).
    printf 'apt_index=1000\nnpm_global=2000\n' > "$CooldownDB"
    chmod 000 "$CooldownDB"

    run __set_cooldown "new_key" 3000
    [ "$status" -eq 1 ]
    [[ "$output" == *"[REWRITE SKIPPED - cannot read cooldowns.txt]"* ]]

    chmod 644 "$CooldownDB"
    run cat "$CooldownDB"
    # ...and nothing was lost.
    [[ "$output" == *"apt_index=1000"* ]]
    [[ "$output" == *"npm_global=2000"* ]]
}

@test "cooldown: the ordinary no-match read still rewrites the DB" {
    # grep exits 1 when the key is absent, which is EVERY first write — the fix must not
    # turn the healthy path into a skip.
    printf 'apt_index=1000\n' > "$CooldownDB"

    run __set_cooldown "new_key" 3000
    [ "$status" -eq 0 ]

    run cat "$CooldownDB"
    [[ "$output" == *"apt_index=1000"* ]]
    [[ "$output" == *"new_key=3000"* ]]
}

@test "cooldown: an ABSENT DB is a first write, not a failed read" {
    # A missing DB reports grep rc 2, exactly like an unreadable one, so a guard that reads
    # only the rc refuses the FIRST cooldown a fresh HOME ever records and no step can ever
    # record one.  This case is what CI lacked: it lived in the full suite only, which the
    # nightly alone runs — so the regression sat in a red nightly, unread, until 2026-09-26.
    rm -f "$CooldownDB"

    run __set_cooldown "new_key" 3000
    [ "$status" -eq 0 ]
    [[ "$output" != *"REWRITE SKIPPED"* ]]

    run cat "$CooldownDB"
    [[ "$output" == *"new_key=3000"* ]]
}

@test "up: a failed loopback repair is counted, not just printed" {
    # Static by design: the call sits inside `up`, and driving that function end to end
    # means running all 20 steps against the real box.  What is assertable is the WIRING —
    # errCount must receive the failure, or the run's own summary cannot mention it.
    grep -q '__tac_fix_loopback || errCount=$(( errCount + 1 ))' "$REPO_ROOT/scripts/08-maintenance.sh" \
        || { echo "the loopback failure is not counted into errCount"; return 1; }
    # ...and the old bare swallow must be gone, not merely joined by a second call.
    run grep -c '__tac_fix_loopback || true' "$REPO_ROOT/scripts/08-maintenance.sh"
    [ "$output" = "0" ]
}
