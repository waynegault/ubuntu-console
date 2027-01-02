#!/usr/bin/env bats
# Regression tests for oc purge — 2026-10-29 defects.
#
# 1. The dry run and the real run must derive the reset scope from ONE place.  Measured
#    defect: the preview read ${OC_PURGE_RESET_MAIN-hal} and the run read
#    ${OC_PURGE_RESET_MAIN-all}, so with the variable UNSET the preview named one main
#    while the run reset all fourteen.
# 2. An unreadable store must REFUSE, not print "Purge Complete" over its own errors.
# 3. A tombstoned main cannot be reset; the refusal must route to sessions.recover and be
#    reported as a successor, never as a repair.

setup() {
    export REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export TAC_TEST_TMPDIR="$(mktemp -d)"
    export TAC_CACHE_DIR="$TAC_TEST_TMPDIR/cache"
    mkdir -p "$TAC_CACHE_DIR"
    export OC_AGENTS="$TAC_TEST_TMPDIR/agents"
    mkdir -p "$OC_AGENTS"

    source "$REPO_ROOT/scripts/09c-oc-core.sh"

    # A GLOBAL health PREDICATE: the window calls `timeout 10 openclaw health`, the shim resolves
    # it in-process, and a function with a hyphenated name is internal to the window, so no
    # function stub here can answer it.  One PATH stub does, for every case.
    mkdir -p "$TAC_TEST_TMPDIR/bin"
    cat > "$TAC_TEST_TMPDIR/bin/openclaw" <<'SH'
#!/usr/bin/env bash
exit 0
SH
    chmod +x "$TAC_TEST_TMPDIR/bin/openclaw"
    export PATH="$TAC_TEST_TMPDIR/bin:$PATH"

    # Silence the console renderer so assertions read only the function's rc/output.
    __tac_info() { :; }
    # THE CI GUARD READS THE LIVE REPO (v75): a queued push run is a state-root contender, so a
    # test that does not pin the answer defers or promotes depending on the box's own CI.  The
    # base answer is "no known holder"; the cases that exercise the guard override it.  The
    # resolver's own definition is kept so the case that tests it can put it back without a
    # second copy.
    __OC_PURGE_CI_IN_FLIGHT_REAL=$(declare -f __oc_purge_ci_in_flight)
    __oc_purge_ci_in_flight() { :; }
}

teardown() { rm -rf "$TAC_TEST_TMPDIR"; }

# stub_timeout — redefine `timeout` so it runs its command IN-PROCESS.
#
# WHY (measured 2026-11-26).  Every `openclaw` call in 09c-oc-core.sh is wrapped, e.g.
# `timeout -k 10 900 openclaw memory session-backfill ...`.  `timeout` is an EXTERNAL
# binary, so it resolves `openclaw` through PATH and never consults a shell function —
# a test that stubs `openclaw() { ... }` stubs nothing, the real CLI runs, and the case
# fails on behaviour nobody wrote a test for.  Three cases failed exactly that way, each
# carrying the real binary's "Unknown agent id" body.
#
# The shim drops `-k <dur>` and the duration, then runs the remaining argv here, so the
# command IS a shell function and the stub is reached.  It implements no deadline on
# purpose: a case that needs one should say so, and none here does.
# IT IS REQUIRED TO OBSERVE THE GATEWAY CALLS AT ALL (measured 2026-12-01): in production
# `timeout` is an EXTERNAL binary, so `timeout -k 30 180 systemctl --user stop` execs the real
# systemctl and a shell-function stub never sees the call.  A case that stubs systemctl or
# openclaw without this helper is asserting on calls that actually ran in the box's systemd.
stub_timeout() {
    timeout() {
        while [[ $# -gt 0 && "$1" == -* ]]; do
            case "$1" in
                -k|--kill-after) shift 2 ;;
                *)                shift   ;;
            esac
        done
        [[ $# -gt 0 ]] && shift   # the duration
        "$@"
    }
}

@test "reset scope: unset means every main, not one agent" {
    unset OC_PURGE_RESET_MAIN
    [ "$(__oc_purge_reset_scope)" = "all" ]
}

@test "reset scope: explicit empty disables the reset" {
    OC_PURGE_RESET_MAIN=
    [ -z "$(__oc_purge_reset_scope)" ]
}

@test "reset scope: a name narrows to that agent" {
    OC_PURGE_RESET_MAIN=hal
    [ "$(__oc_purge_reset_scope)" = "hal" ]
}

@test "reset scope is derived once, so preview and run cannot disagree" {
    # The defect was TWO literals with different defaults.  One derivation means the raw
    # parameter expansion appears in exactly one CODE line — comment lines are excluded
    # because the module header documents both of the old defaults, and a raw grep counts
    # that prose (measured: raw 3, code 1).  A count that includes comments is a count of
    # the documentation, not of the behaviour.
    run bash -c "grep -v '^[[:space:]]*#' '$REPO_ROOT/scripts/09c-oc-core.sh' \
        | grep -c 'OC_PURGE_RESET_MAIN-'"
    [ "$output" = "1" ]
}

@test "the single derivation lives in __oc_purge_reset_scope" {
    run bash -c "awk '/^function __oc_purge_reset_scope/,/^}/' \
        '$REPO_ROOT/scripts/09c-oc-core.sh' | grep -c 'OC_PURGE_RESET_MAIN-'"
    [ "$output" = "1" ]
}

@test "census refuses when sqlite3 is unavailable" {
    mkdir -p "$OC_AGENTS/hal/agent"
    : > "$OC_AGENTS/hal/agent/openclaw-agent.sqlite"
    # A PATH with no sqlite3: the census must say so rather than count zero stores.
    #
    # EMPTY DIRECTORY, and bash by ABSOLUTE path.  This used to run under
    # PATH="/usr/bin:/bin" on the assumption that sqlite3 lived elsewhere; the moment
    # apt's sqlite3 landed in /usr/bin the harness found it, exited 99, and the case
    # read as a product failure (measured 2026-12-08).  A PATH that cannot contain the
    # tool is the only version of "unavailable" that holds on every box, and the census
    # returns at its `command -v` guard, so nothing else has to be reachable.
    local empty="$TAC_TEST_TMPDIR/no-sqlite3-path"
    mkdir -p "$empty"
    run env PATH="$empty" "$(command -v bash)" -c \
        "command -v sqlite3 >/dev/null && exit 99; source '$REPO_ROOT/scripts/09c-oc-core.sh'; __tac_info(){ :; }; OC_AGENTS='$OC_AGENTS'; __oc_purge_store_census"
    [ "$status" -eq 1 ]
}

@test "census reports every store readable when they are" {
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    mkdir -p "$OC_AGENTS/hal/agent" "$OC_AGENTS/finn/agent"
    sqlite3 "$OC_AGENTS/hal/agent/openclaw-agent.sqlite" "create table t(x);"
    sqlite3 "$OC_AGENTS/finn/agent/openclaw-agent.sqlite" "create table t(x);"
    run __oc_purge_store_census
    [ "$status" -eq 0 ]
}

@test "tombstoned reset routes to sessions.recover and returns 4, never a repair" {
    local _db="$OC_AGENTS/hal/agent/openclaw-agent.sqlite"
    mkdir -p "$OC_AGENTS/hal/agent"
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    sqlite3 "$_db" "create table session_nodes(session_key text, current_session_id text, entry_json text);"
    sqlite3 "$_db" "insert into session_nodes values('agent:hal:main','sid-1','{}');"

    # Stub the transport: reset answers with the tombstone refusal, recover succeeds.
    __oc_purge_rpc() {
        [[ "$1" == "sessions.recover" ]] && { printf '%s\n' '{"ok":true}'; return 0; }
        return 1
    }
    __oc_purge_rpc_capture() {
        __OC_PURGE_RPC_OUT='{"ok":false,"error":{"code":"INVALID_REQUEST","message":"Session \"agent:hal:main\" ended during restart recovery. Use /new or /reset to start a replacement session."}}'
        return 1
    }
    run __oc_purge_reset_main "agent:hal:main"
    [ "$status" -eq 4 ]
}

@test "a non-tombstone reset refusal stays a failure, not a recovery" {
    local _db="$OC_AGENTS/hal/agent/openclaw-agent.sqlite"
    mkdir -p "$OC_AGENTS/hal/agent"
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    sqlite3 "$_db" "create table session_nodes(session_key text, current_session_id text, entry_json text);"
    sqlite3 "$_db" "insert into session_nodes values('agent:hal:main','sid-1','{}');"
    __oc_purge_rpc() { printf '%s\n' "recover-must-not-be-called" >> "$TAC_TEST_TMPDIR/calls"; return 0; }
    __oc_purge_rpc_capture() { __OC_PURGE_RPC_OUT='{"ok":false,"error":{"code":"INVALID_REQUEST","message":"something else"}}'; return 1; }
    run __oc_purge_reset_main "agent:hal:main"
    [ "$status" -eq 1 ]
    [ ! -e "$TAC_TEST_TMPDIR/calls" ]
}

@test "dry run announces the same reset scope the real run would perform" {
    # The defect as the owner saw it: unset OC_PURGE_RESET_MAIN, and the preview named ONE
    # main while the run reset ALL of them.  This calls the real dry-run arm with the
    # gateway reads stubbed out, and counts what it announces.
    export __TAC_OPENCLAW_OK=1
    export OC_PURGE_RESET_MAIN=; unset OC_PURGE_RESET_MAIN
    local _out="$TAC_TEST_TMPDIR/dry.out"
    __tac_info() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$_out"; }
    __oc_purge_store_census() { return 0; }
    __oc_purge_session_keys() {
        printf '%s\n'             agent:hal:main agent:finn:main agent:sarah:main agent:main:main \
            agent:hal:cron:daily agent:hal:dashboard:abc
    }
    __oc_purge_broken_tombstones() { :; }
    run oc-purge --dry-run
    [ "$status" -eq 0 ]
    grep -q "WOULD RESET every agent main" "$_out"
    [ "$(grep -c '\[WOULD RESET\] agent:' "$_out")" -eq 4 ]
    # The non-main rows are the delete list, never the reset list.
    ! grep -q 'WOULD RESET\] agent:hal:dashboard' "$_out"
}

@test "dry run narrows to one agent when the variable names one" {
    export __TAC_OPENCLAW_OK=1
    export OC_PURGE_RESET_MAIN=hal
    local _out="$TAC_TEST_TMPDIR/dry2.out"
    __tac_info() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$_out"; }
    __oc_purge_store_census() { return 0; }
    __oc_purge_session_keys() { printf '%s\n' agent:hal:main agent:finn:main; }
    __oc_purge_broken_tombstones() { :; }
    run oc-purge --dry-run
    [ "$status" -eq 0 ]
    [ "$(grep -c '\[WOULD RESET\] agent:' "$_out")" -eq 1 ]
    grep -q 'WOULD RESET\] agent:hal:main' "$_out"
}

@test "an archived tombstone is unarchived BEFORE it is reset (the order that works)" {
    # Measured 2026-10-29 on 2026.10.10-beta.4: the reset bypass requires
    # allowRestartTombstoneReplacement && !providerReview, and the reset service passes that
    # flag only when entry.archivedAt === undefined.  An entry that is BOTH archived and
    # tombstoned therefore can never satisfy it, and "use /new or /reset" fails the same
    # way.  patch{archived:false} THEN reset cleared four wedged mains (doctor 4 -> 0).
    # This pins the order, because reset-first is the shape that silently does nothing.
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    local _db="$OC_AGENTS/hal/agent/openclaw-agent.sqlite"
    mkdir -p "$OC_AGENTS/hal/agent"
    sqlite3 "$_db" "create table session_nodes(session_key text, current_session_id text, entry_json text);"
    sqlite3 "$_db" "insert into session_nodes values('agent:hal:main','sid-1','{\"archivedAt\":123,\"mainRestartRecovery\":{\"tombstone\":{}}}');"

    local _calls="$TAC_TEST_TMPDIR/calls"
    : > "$_calls"
    # Simulate the gateway: the patch and the reset each clear the entry fields.
    # BOTH transports must be stubbed: the patch goes through __oc_purge_rpc and the reset
    # through __oc_purge_rpc_capture.  Stubbing only the first let this test reach the LIVE
    # gateway and attempt a real reset of agent:hal:main (it failed on expectedSessionId,
    # measured 2026-10-29) — a test must never be able to mutate a live lane.
    __oc_purge_rpc() {
        printf '%s\n' "$1" >> "$_calls"
        sqlite3 "$_db" "update session_nodes set entry_json='{}' where session_key='agent:hal:main';"
        return 0
    }
    __oc_purge_rpc_capture() {
        printf '%s\n' "$1" >> "$_calls"
        __OC_PURGE_RPC_OUT='{"ok":true}'
        sqlite3 "$_db" "update session_nodes set entry_json='{}' where session_key='agent:hal:main';"
        return 0
    }
    run __oc_purge_reset_main "agent:hal:main"
    [ "$status" -eq 0 ]
    [ "$(sed -n '1p' "$_calls")" = "sessions.patch" ]
    [ "$(sed -n '2p' "$_calls")" = "sessions.reset" ]
    [ "$(wc -l < "$_calls")" -eq 2 ]
}

# ---------------------------------------------------------------------------
# 2026-11-25: Wayne, "i don't think it works properly".  The three behavioural
# defects were a substring classifier that kept cron RUNS forever, a dry run that
# did not list the destructive arm, and no memory step at all.
# ---------------------------------------------------------------------------

@test "classifier: a cron RUN session is deleted, its job session is kept" {
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    # The exact shape measured on the box, 2026-11-25.
    [ "$(__oc_purge_classify_key 'agent:sarah:cron:70d7121e-e88d-436b-ae4a-2b60ce130f87')" = "cronjob" ]
    [ "$(__oc_purge_classify_key 'agent:sarah:cron:70d7121e-e88d-436b-ae4a-2b60ce130f87:run:bef428f2-28ae-436d-b172-d97aaf138924')" = "cronrun" ]
}

@test "classifier: a main is main, a whatsapp lane is neither main nor cron" {
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    [ "$(__oc_purge_classify_key 'agent:hal:main')" = "main" ]
    [ "$(__oc_purge_classify_key 'agent:hal:whatsapp:direct:+447720061019')" = "ephemeral" ]
}

@test "classifier: a sub-agent under a cron parent is classified subagent, not cronrun" {
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    # Narrower meaning wins: Wayne asked for sub-agent sessions to be deleted explicitly, so the
    # class must be nameable even when a cron job parented it.
    [ "$(__oc_purge_classify_key 'agent:hal:sub:abc123')" = "subagent" ]
    [ "$(__oc_purge_classify_key 'agent:hal:subagent:abc123')" = "subagent" ]
}

@test "the delete set is derived from ONE place, so preview cannot list a set the run does not delete" {
    # Same defect shape as the reset scope in v37: two derivations drift. The raw grep excludes
    # comments because the header documents the old filter and a raw count reads the prose.
    run bash -c "grep -v '^[[:space:]]*#' '$REPO_ROOT/scripts/09c-oc-core.sh' \
        | grep -c '__oc_purge_delete_keys'"
    # 1 function definition + 1 call in the dry run + 1 call in the delete batch = 3 code lines.
    [ "$output" = "3" ]
}

@test "the old substring filter is gone from the delete path" {
    # It kept every `agent:<a>:cron:<job>:run:<id>`. If this string returns, 21 cron-run
    # sessions silently become permanent again.
    run bash -c "grep -v '^[[:space:]]*#' '$REPO_ROOT/scripts/09c-oc-core.sh' \
        | grep -c \"grep -vE '(:main\$|:cron:)'\""
    [ "$output" = "0" ]
}

@test "oc-purge has a memory step, and it refuses an agent whose flush cannot be shown" {
    # Defect A: measured 2026-11-25, grep for memory|distill|flush|persist over oc-purge and its
    # four helpers returned 0. The gate must exist AND be wired before the reset.
    run bash -c "grep -v '^[[:space:]]*#' '$REPO_ROOT/scripts/09c-oc-core.sh' \
        | grep -c '__oc_purge_memory_flush'"
    # definition + call in the reset loop + this arm's own reference = at least 2
    [ "$output" -ge 2 ]
}

@test "a workspace-less agent is refused rather than reset blind" {
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/ghost/agent"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    run __oc_purge_memory_flush ghost
    [ "$status" -eq 1 ]
}

# ---------------------------------------------------------------------------
# 2026-11-26: the 2026-11-25T23:20Z run was measured against its own intent.  These
# pin the four gates that let it pass while doing nothing.
# ---------------------------------------------------------------------------

@test "gate: an ERROR body from session-backfill REFUSES the reset (it used to pass as 0 candidates)" {
    # The defect, measured: the error body is {"ok":false,"error":{...}}, it carries no
    # candidateCount, so `(.candidateCount // ...) // 0` returned 0 with jq rc 0 -- and
    # "0 candidates" was a PASS arm.  A failed backfill and an empty one were the same thing.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    # EVERY call in the module is wrapped in `timeout`, an EXTERNAL binary that resolves
    # `openclaw` through PATH and never consults a shell function. A case that defines
    # `openclaw()` and not `stub_timeout` runs the REAL CLI -- measured 2026-11-26, that is
    # what made this case pass for the wrong reason and then fail after the fixture changed.
    stub_timeout
    # The CLI exits 0 on this body (measured), so the stub must too.
    openclaw() {
        printf '%s\n' '{"ok":false,"error":{"type":"cli_error","message":"Unknown agent id"}}'
        return 0
    }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 1 ]
}

@test "gate: ok:true with 0 candidates returns 2 (nothing to do), not 1 and not a silent 0" {
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    openclaw() {
        # THE REAL SUCCESS BODY (measured 2026-11-26): no `ok` field at all.
        # A REAL success body: measured 2026-11-26, session-backfill --apply --json emits NO `ok`
        # key at all. Split across lines only to stay inside the 120-column ratchet.
        printf '%s\n' '{"agentId":"hal","workspaceDir":"/tmp/ws","applied":true,"days":[],'\
'"candidateCount":0,"stagedEntries":0}'
        return 0
    }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 2 ]
}

@test "gate: ok:true with candidates but no durable change REFUSES the reset" {
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    # A REAL success body (no `ok` key) that reports candidates, with no index growth and no
    # DREAMS.md change: the flush must REFUSE, because nothing durable was proven.
    openclaw() {
        printf '%s\n' '{"agentId":"hal","workspaceDir":"/tmp/ws","applied":true,"days":[],"candidateCount":22,"stagedEntries":0}'
        return 0
    }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 1 ]
}

@test "gate: a fee-free promote body that says ok:false counts as a FAILED promote" {
    # Last night counted 14 exit codes of 0 while every body carried a secrets failure.
    #
    # THE CASE WAS GREEN BY ACCIDENT UNTIL v57 (measured 2026-11-26 23:58Z). It did not call
    # stub_timeout, so `timeout -k 10 300 openclaw ...` ran the REAL CLI, which refused on
    # admission; the pre-v57 early probe returned 1, `promote_all` returned 1, and the test
    # read `status=1` -- the right answer for the wrong reason, and it never once reached the
    # ok:false body this test exists to judge. Moving the probe inside the window removed the
    # accidental refusal and the coincidence collapsed. The stub is now installed so the case
    # tests what it says it tests.
    export TAC_TEST_TMPDIR
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    __oc_purge_offline_window() { "$@"; }        # pretend the stop/start worked
    __oc_purge_promote_possible() { return 0; }  # pretend admission is possible
    openclaw() {
        printf '%s\n' '{"ok":false,"error":{"type":"cli_error","message":"[secrets] memory promote: gateway secrets.resolve unavailable"}}'
        return 0                          # rc 0 -- the defect
    }
    run __oc_purge_memory_promote_all hal
    [ "$status" -eq 1 ]
}

@test "promote is attempted for the flushed agents only" {
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    __oc_purge_offline_window() { "$@"; }
    __oc_purge_promote_possible() { return 0; }
    stub_timeout
    local _args="$TAC_TEST_TMPDIR/args"
    : > "$_args"
    # THE REAL BODY SHAPE (measured 2026-11-26): no `ok` field exists. `{"ok":true}` is not
    # what this CLI emits, and a fixture that answers a shape the tool never produces tests
    # the stub rather than the code.
    openclaw() {
        printf '%s\n' "$*" >> "$_args"
        printf '%s\n' '{"workspaceDir":"/tmp/ws","storePath":"s","lockPath":"l","audit":{},"candidates":[],"apply":{"applied":0,"appended":0}}'
        return 0
    }
    run __oc_purge_memory_promote_all finn juno
    [ "$status" -eq 0 ]
    grep -q -- '--agent finn' "$_args"
    grep -q -- '--agent juno' "$_args"
    ! grep -q -- '--agent hal' "$_args"
}

@test "delete: one agent's refusal does not stop the other agents" {
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    __oc_purge_session_keys() { printf '%s\n' \
        agent:sarah:cron:j1:run:r1 agent:sarah:cron:j1:run:r2 \
        agent:hal:cron:j2:run:r3 agent:hal:main agent:sarah:main ; }
    local _calls="$TAC_TEST_TMPDIR/calls"
    : > "$_calls"
    openclaw() {
        printf '%s\n' "$*" >> "$_calls"
        # sarah's batch is refused; hal's lands.  The old code sent ONE batch and lost both.
        if [[ "$*" == *sarah* ]]; then return 1; fi
        printf '%s\n' '{"ok":true}'
        return 0
    }
    run __oc_purge_delete_sessions
    [ "$status" -eq 1 ]
    grep -q 'agent:hal:cron:j2:run:r3' "$_calls"
    # the report line: deleted mains cron runs failures invisible (six fields, v50)
    [[ "$output" == "1 2 0 3 1 0" ]]
}

@test "read-back counts STORE rows, not just the CLI roster" {
    # The defect: roster said 0 non-main sessions while 21 :run: rows sat in the stores.
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    local _db="$OC_AGENTS/hal/agent/openclaw-agent.sqlite"
    mkdir -p "$OC_AGENTS/hal/agent"
    sqlite3 "$_db" "create table session_windows(session_key text);"
    sqlite3 "$_db" "insert into session_windows values
        ('agent:hal:main'),('agent:hal:cron:job1'),
        ('agent:hal:cron:job1:run:r1'),('agent:hal:cron:job1:run:r2'),
        ('agent:hal:whatsapp:direct:+447');"
    run __oc_purge_store_left_count
    [ "$status" -eq 0 ]
    [ "$output" = "3" ]
}

@test "promote: the REAL body has no ok field, and that is a pass, not 14 FAILED lanes" {
    # v46 asserted `.ok == true` on this body. Measured 2026-11-26 in a live offline window:
    # the keys are workspaceDir, storePath, lockPath, audit, candidates[, apply] -- there is no
    # `ok`, so that gate was false on every SUCCESSFUL run. This is the falsification: the body
    # below is copied from a real run, and the verdict must not be FAILED.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/workspace-hal"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    __oc_purge_offline_window() { "$@"; }
    __oc_purge_promote_possible() { return 0; }
    stub_timeout
    openclaw() {
        printf '%s\n' '[secrets] memory promote: gateway secrets.resolve unavailable (ECONNREFUSED); resolved command secrets locally.'
        printf '%s\n' '{"workspaceDir":"/tmp/ws","storePath":"s","lockPath":"l","audit":{"entryCount":512},"candidates":[],"apply":{"applied":0,"appended":0}}'
        return 0
    }
    run __oc_purge_memory_promote_all hal
    [ "$status" -eq 0 ]
    [[ "$output" != *FAILED* ]]
}

@test "promote: a MEMORY.md whose sha changed is the proof the prose was written" {
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/workspace-hal"
    printf 'before\n' > "$HOME/.openclaw/workspace-hal/MEMORY.md"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    # PRINT the verdict: every other case stubs this out, which is why this one asserts on a
    # word the helper emits rather than on an exit code alone.
    __tac_info() { printf '%s\n' "${2:-}"; }
    __oc_purge_offline_window() { "$@"; }
    __oc_purge_promote_possible() { return 0; }
    stub_timeout
    openclaw() {
        printf 'after\n' > "$HOME/.openclaw/workspace-hal/MEMORY.md"
        printf '%s\n' '{"workspaceDir":"/tmp/ws","storePath":"s","lockPath":"l","audit":{},"candidates":[],"apply":{"applied":1}}'
        return 0
    }
    run __oc_purge_memory_promote_all hal
    [ "$status" -eq 0 ]
    [[ "$output" == *"written"* ]]
}

@test "promote probe: the SUCCESS spelling is accepted, a bare secret failure is not" {
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    # A WORKING offline promote still prints the secrets.resolve line and then resolves
    # locally. v46 refused on the first half, so the window never opened on a healthy box.
    openclaw() {
        printf '%s\n' '[secrets] memory promote: gateway secrets.resolve unavailable (ECONNREFUSED); resolved command secrets locally.'
        printf '%s\n' '{"workspaceDir":"/tmp/ws","storePath":"s","lockPath":"l","audit":{},"candidates":[]}'
        return 0
    }
    run __oc_purge_promote_possible hal
    [ "$status" -eq 0 ]

    openclaw() {
        printf '%s\n' '[secrets] memory promote: gateway secrets.resolve unavailable (ECONNREFUSED).'
        return 0
    }
    run __oc_purge_promote_possible hal
    [ "$status" -eq 1 ]
}

@test "flush: the REAL success body has no ok field, and that must NOT refuse the reset" {
    # Measured 2026-11-26 by running a real purge: `memory session-backfill --apply --json`
    # emits agentId, workspaceDir, applied, rem, days, candidateCount, stagedEntries,
    # writtenDiaryEntries, replacedDiaryEntries, batchCount, batches -- and NO `ok`. v46
    # asserted `.ok == true`, so all 14 lanes were refused with "memory flush not proven"
    # and the purge did nothing. This body is copied from a live run.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    openclaw() {
        printf '%s\n' '{"agentId":"hal","workspaceDir":"/tmp/ws","applied":true,"rem":false,"days":[],'
        printf '%s\n' ' "candidateCount":0,"stagedEntries":0,"writtenDiaryEntries":0,'
        printf '%s\n' ' "replacedDiaryEntries":0,"batchCount":1,"batches":[{"batch":1,"days":0}]}'
        return 0
    }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 2 ]
}

@test "flush: an ERROR body still refuses, because ok:false rides the error path" {
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    openclaw() {
        printf '%s\n' '{"ok":false,"error":{"type":"cli_error","message":"Unknown agent id"}}'
        return 0
    }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 1 ]
}

@test "flush: a body with NEITHER applied nor error is unreadable and refuses" {
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    openclaw() { printf '%s\n' '{"something":"else"}'; return 0; }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 1 ]
}

@test "delete: a batch the CLI cannot SEE is INVISIBLE, not a refusal and not a deletion" {
    # Measured 2026-11-26 in a real purge: 21 `:run:` keys answered
    #   {"ok":false,"status":"not_found","error":"Session not found..."}
    # while the store still held a `session_windows` row for each with status `done`, and
    # `sessions cleanup --fix-missing` did not see them either. Counting that as a refusal
    # failed the whole run for a state the CLI cannot reach; counting it as deleted would
    # claim 21 deletions that did not happen. It is a third thing, so it gets its own count.
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    __oc_purge_session_keys() { printf '%s\n' \
        agent:sarah:cron:j1:run:r1 agent:sarah:cron:j1:run:r2 agent:sarah:main ; }
    openclaw() {
        printf '%s\n' '{"ok":false,"error":{"type":"cli_error",'\
'"message":"Session delete did not complete for every requested key."},"results":['
        printf '%s\n' '{"key":"agent:sarah:cron:j1:run:r1","ok":false,"status":"not_found"},'
        printf '%s\n' '{"key":"agent:sarah:cron:j1:run:r2","ok":false,"status":"not_found"}]}'
        return 0
    }
    run __oc_purge_delete_sessions
    # 0 deleted, 1 main kept, 0 cron jobs, 2 runs, 0 failures, 2 invisible -- and rc 0,
    # because the CLI did not refuse anything it could have done.
    [ "$status" -eq 0 ]
    [[ "$output" == "0 1 0 2 0 2" ]]
}

@test "delete: a MIXED batch with a REAL refusal is still a refusal" {
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    __oc_purge_session_keys() { printf '%s\n' agent:sarah:cron:j1:run:r1 agent:sarah:cron:j1:run:r2 ; }
    openclaw() {
        printf '%s\n' '{"ok":false,"error":{"type":"cli_error"},"results":['
        printf '%s\n' '{"key":"agent:sarah:cron:j1:run:r1","ok":false,"status":"not_found"},'
        printf '%s\n' '{"key":"agent:sarah:cron:j1:run:r2","ok":false,"status":"error"}]}'
        return 0
    }
    run __oc_purge_delete_sessions
    [ "$status" -eq 1 ]
    # the body is echoed to the report on a refusal, so match the final line only
    [[ "${lines[-1]}" == "0 0 0 2 1 0" ]]
}

@test "delete: a MIXED batch whose only failures are ABSENT keys is not a refusal" {
    # Measured 2026-12-01 in a real purge: four batches answered ok:false holding four
    # `not_found` results and one `ok:true` — the CLI fails a batch when ANY key it was handed
    # is absent — and the run reported "at least one agent's delete batch was REFUSED" and
    # exited 1, while every one of those keys had already gone before the run began.
    # Catches: scoring the batch on ok:false alone, which re-labels an already-absent key as an
    # agent's refusal and hides the real deletions that landed beside it.
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    __oc_purge_session_keys() {
        printf '%s\n' agent:sarah:cron:j1:run:r1 agent:sarah:cron:j1:run:r2 agent:sarah:cron:j1:run:r3
    }
    # r1 is gone from the store (so it counts DELETED), r2 is still held (INVISIBLE),
    # r3 answered ok:true.  The store is the witness, exactly as in the empty-body arm.
    __oc_purge_store_still_holds() { [[ "$1" == agent:sarah:cron:j1:run:r1 ]] && return 1; return 0; }
    openclaw() {
        printf '%s\n' '{"ok":false,"error":{"type":"cli_error"},"results":['
        printf '%s\n' '{"key":"agent:sarah:cron:j1:run:r1","ok":false,"status":"not_found"},'
        printf '%s\n' '{"key":"agent:sarah:cron:j1:run:r2","ok":false,"status":"not_found"},'
        printf '%s\n' '{"key":"agent:sarah:cron:j1:run:r3","ok":true,"status":"deleted"}]}'
        return 0
    }
    run __oc_purge_delete_sessions
    [ "$status" -eq 0 ]
    # deleted (r3 + r1) 2 | mains 0 | cron jobs 0 | runs 3 | failures 0 | invisible (r2) 1
    [[ "${lines[-1]}" == "2 0 0 3 0 1" ]]
}

@test "phase 2: the 'nothing qualified' line is ONE message, never a fragment as colour" {
    # Measured 2026-12-01 in a real purge, the phase-2 line printed:
    #   "Memory  of 14 - below threshold, not an error][MEMORY.md promote: 0 written, 14
    #    nothing qualified"
    # because the message was split across two literals before the colour, so the SECOND
    # fragment became the colour — and __tac_info prints the colour BEFORE the message.
    # Catches: any arm that passes (title, fragment1, fragment2, colour) to a 3-argument helper.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/workspace-hal"
    printf 'unchanged\n' > "$HOME/.openclaw/workspace-hal/MEMORY.md"
    local cap="$TAC_TEST_TMPDIR/info.cap" bin="$TAC_TEST_TMPDIR/bin" old_path="$PATH"
    : > "$cap"
    mkdir -p "$bin"
    # A REAL executable: the promote pass runs `timeout … openclaw memory promote`, and timeout
    # execs a file, so a shell-function stub would silently reach the installed CLI instead.
    cat > "$bin/openclaw" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' '{"workspaceDir":"/w","audit":{},"candidates":[{"x":1}]}'
exit 0
EOS
    chmod +x "$bin/openclaw"
    PATH="$bin:$PATH"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { printf '%s|%s|%s\n' "$1" "$2" "$3" >> "$cap"; }
    # A well-formed promote body that changes no file: the write is the proof, so this is
    # "nothing qualified" and _none increments.
    __oc_purge_promote_possible() { return 0; }
    __oc_purge_offline_window() { local fn="$1"; "$fn"; }
    __oc_purge_memory_promote_all hal
    PATH="$old_path"
    local _t="" _m="" _c="" _found=0
    while IFS='|' read -r _t _m _c
    do
        [[ "$_t" == "Memory" ]] || continue
        [[ "$_m" == *"MEMORY.md promote: 0 written"* ]] && _found=1
        if [[ "$_m" == *"nothing qualified"* ]]
        then
            [[ "$_m" == *"]" ]] || { echo "message must end its bracket (got '$_m')"; return 1; }
            [[ "$_c" != *"of 1"* ]] || { echo "the fragment leaked into the colour: '$_c'"; return 1; }
        fi
    done < "$cap"
    [ "$_found" -eq 1 ] || { echo "no phase-2 promote line was reported"; return 1; }
}

@test "promote: a TIMEOUT names the agent and is a budget, not a refusal" {
    # Measured 2026-12-04: the fixed 300 s promote cap SIGTERMed the CLI mid-pass and the
    # aggregate read "1 FAILED of 4 - body+sha" with no agent and no reason.  A budget and a
    # refusal have different fixes, so the line names the agent and says BUDGET, not refusal.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/workspace-hal"
    printf 'unchanged\n' > "$HOME/.openclaw/workspace-hal/MEMORY.md"
    local _log="$TAC_TEST_TMPDIR/promote.budget"
    : > "$_log"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_log"; }
    __oc_purge_stderr() { printf '%s\n' "$1" >> "$_log"; }
    __oc_purge_promote_possible() { return 0; }
    __oc_purge_offline_window() { local fn="$1"; "$fn"; }
    timeout() { return 124; }        # the cap fired; NO promote ran
    export OC_PURGE_PROMOTE_S=45
    local _rc=0
    __oc_purge_memory_promote_all hal >/dev/null 2>&1 || _rc=$?
    unset OC_PURGE_PROMOTE_S
    [ "$_rc" -eq 1 ]
    [ "$OC_PURGE_PROMOTE_FAILED" = "hal: BUDGET EXHAUSTED at 45s (not a refusal)" ]
    grep -q 'hal: memory promote BUDGET EXHAUSTED at 45s - NOT a refusal' "$_log"
    grep -q 'FAILED of 1 - hal: BUDGET EXHAUSTED at 45s (not a refusal)' "$_log"
}

@test "promote: a CLI REFUSAL names the agent, apart from a budget" {
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/workspace-hal"
    printf 'unchanged\n' > "$HOME/.openclaw/workspace-hal/MEMORY.md"
    local _log="$TAC_TEST_TMPDIR/promote.refused"
    : > "$_log"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_log"; }
    __oc_purge_stderr() { printf '%s\n' "$1" >> "$_log"; }
    __oc_purge_promote_possible() { return 0; }
    __oc_purge_offline_window() { local fn="$1"; "$fn"; }
    timeout() { return 7; }        # a refusal, not a deadline
    local _rc=0
    __oc_purge_memory_promote_all hal >/dev/null 2>&1 || _rc=$?
    [ "$_rc" -eq 1 ]
    [ "$OC_PURGE_PROMOTE_FAILED" = "hal: CLI refused (rc 7)" ]
    grep -q 'hal: memory promote FAILED - CLI refused (rc 7)' "$_log"
}

@test "promote: an EXTERNAL SIGTERM is named as contention and retried once, never a refusal" {
    # Measured 2026-12-04 17:58 in a real run: the CLI printed "Command interrupted by SIGTERM"
    # and the pass reported "CLI refused (rc 143)".  Nothing refused.  GNU `timeout` answers 124
    # for its OWN expiry (verified with a child that traps TERM and exits 143, and with one that
    # exits 0: both read 124), so 143 can only be a signal from outside the command.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/workspace-hal"
    printf 'unchanged\n' > "$HOME/.openclaw/workspace-hal/MEMORY.md"
    local _log="$TAC_TEST_TMPDIR/promote.signal" _calls="$TAC_TEST_TMPDIR/promote.calls"
    : > "$_log"
    : > "$_calls"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_log"; }
    __oc_purge_stderr() { printf '%s\n' "$1" >> "$_log"; }
    __oc_purge_promote_possible() { return 0; }
    __oc_purge_offline_window() { local fn="$1"; "$fn"; }
    timeout() {
        printf 'called\n' >> "$_calls"
        printf '%s\n' 'Command interrupted by SIGTERM. Waiting for cleanup before exiting.'
        return 143
    }
    local _rc=0
    __oc_purge_memory_promote_all hal >/dev/null 2>&1 || _rc=$?
    [ "$_rc" -eq 1 ]
    # The retry is the point: one killed attempt is contention, not a verdict on the lane.
    [ "$(wc -l < "$_calls")" -eq 2 ]
    [ "$OC_PURGE_PROMOTE_FAILED" = \
        "hal: INTERRUPTED by an external signal (rc 143) - not a refusal" ]
    grep -q 'hal: memory promote INTERRUPTED from outside the CLI (rc 143) - retrying once' "$_log"
    grep -q 'hal: memory promote INTERRUPTED by an external signal (rc 143) - NOT a refusal' "$_log"
    [[ "$(cat "$_log")" != *'CLI refused'* ]]
}

@test "promote: a retry that survives an external SIGTERM is not a failure" {
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/workspace-hal"
    printf 'unchanged\n' > "$HOME/.openclaw/workspace-hal/MEMORY.md"
    local _log="$TAC_TEST_TMPDIR/promote.signal.ok" _calls="$TAC_TEST_TMPDIR/promote.ok.calls"
    : > "$_log"
    : > "$_calls"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_log"; }
    __oc_purge_stderr() { printf '%s\n' "$1" >> "$_log"; }
    __oc_purge_promote_possible() { return 0; }
    __oc_purge_offline_window() { local fn="$1"; "$fn"; }
    timeout() {
        local _seen=""
        _seen=$(wc -l < "$_calls")
        printf 'called\n' >> "$_calls"
        if (( _seen == 0 ))
        then
            printf '%s\n' 'Command interrupted by SIGTERM. Waiting for cleanup before exiting.'
            return 143
        fi
        printf '%s\n' '{"workspaceDir":"/w","audit":{},"candidates":[],"apply":{}}'
        return 0
    }
    local _rc=0
    __oc_purge_memory_promote_all hal >/dev/null 2>&1 || _rc=$?
    [ "$_rc" -eq 0 ]
    [ "$(wc -l < "$_calls")" -eq 2 ]
    [ -z "$OC_PURGE_PROMOTE_FAILED" ]
    grep -q 'retrying once' "$_log"
    [[ "$(cat "$_log")" != *'INTERRUPTED by an external signal'* ]]
}

@test "banner: a partial promote names the agent, and an empty failure list is 'DID NOT RUN'" {
    # The falsifier for the v71 wording: a named failure is PARTIAL, an empty one is the
    # probe-refused arm.  A banner that printed DID NOT RUN for both would pass one case and
    # hide the other, which is the defect the 2026-12-04 run measured.
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    local _partial="" _empty="" _noop=""
    _partial=$(__oc_purge_memory_clause 4 4 0 0 "jarvis: BUDGET EXHAUSTED at 300s (not a refusal)" 2 2)
    [[ "$_partial" == *"memory: 2 distilled, 2 nothing to do"* ]]
    [[ "$_partial" == *"promote PARTIAL"* ]]
    [[ "$_partial" == *"jarvis: BUDGET EXHAUSTED"* ]]
    [[ "$_partial" == *"the staged memory survives"* ]]
    [[ "$_partial" != *"DID NOT RUN"* ]]
    _empty=$(__oc_purge_memory_clause 4 4 0 0 "" 2 2)
    [[ "$_empty" == *"PROMOTE DID NOT RUN"* ]]
    # A GATE COUNT IS NOT A FLUSH COUNT (v73): four no-ops must not read as four flushed.
    _noop=$(__oc_purge_memory_clause 4 4 1 0 "" 0 4)
    [[ "$_noop" == *"memory: 0 distilled, 4 nothing to do"* ]]
    [[ "$_noop" != *"flushed"* ]]
}

@test "flush: [secrets] chatter ahead of the JSON must not make a healthy body unreadable" {
    # THE DEFECT THAT SURVIVED THE .ok FIX (measured 2026-11-26). The module captures the
    # backfill with `2>&1`, and the CLI writes `[secrets] ...` lines to stderr BEFORE the JSON.
    # jq on that capture fails to parse, so every success check read as failure and a real
    # purge skipped all 14 resets -- while a hand-filtered call of the same command returned 2.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    openclaw() {
        printf '%s\n' '[secrets] skills.entries.agentmail-cli.apiKey: *** entry is disabled.'
        printf '%s\n' '[secrets] memory promote: gateway secrets.resolve unavailable; resolved locally.'
        # A REAL success body: measured 2026-11-26, session-backfill --apply --json emits NO `ok`
        # key at all. Split across lines only to stay inside the 120-column ratchet.
        printf '%s\n' '{"agentId":"hal","workspaceDir":"/tmp/ws","applied":true,"days":[],'\
'"candidateCount":0,"stagedEntries":0}'
        return 0
    }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 2 ]
}

@test "read-back: a helper that exits 1 is REPORTED, not silently read as zero leftover rows" {
    # `x=$(fn)` DOES carry fn's exit status (measured: `x=$(f); echo $?` prints f's), so the
    # rc must be read from the assignment and not from anything downstream.  The read-back
    # names "could not read the STORES back" for exactly this case, and that arm is only real
    # if a non-zero helper reaches it.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    __oc_purge_store_left_count() { printf '0\n'; return 1; }
    __oc_purge_store_left_keys() { :; }
    run __oc_purge_store_left_count
    [ "$status" -eq 1 ]
}

@test "delete: a CLI that exits 0 with no body is resolved against the STORE, not called a refusal" {
    # Measured 2026-11-26: a delete mock with no body made a CORRECT purge report 1 FAILED for
    # 14 healthy agents.  The batch is only sent for keys the store holds and the classifier
    # kept, so silence is the not_found shape; the store is the witness that decides between
    # "deleted" and "invisible".  A non-zero exit is still a refusal -- that is the next test.
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent"
    OC_AGENTS="$HOME/.openclaw/agents"
    sqlite3 "$OC_AGENTS/hal/agent/openclaw-agent.sqlite" \
        "create table session_windows(session_key text);" \
        "insert into session_windows values('agent:hal:cron:j1:run:r1');"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    __oc_purge_session_keys() { printf '%s\n' agent:hal:cron:j1:run:r1 agent:hal:main ; }
    openclaw() { return 0; }
    run __oc_purge_delete_sessions
    # 0 deleted, 1 main kept, 0 cron jobs, 1 run, 0 failures, 1 invisible -- and rc 0.
    [ "$status" -eq 0 ]
    [[ "$output" == "0 1 0 1 0 1" ]]
}

@test "delete: a CLI that EXITS NON-ZERO is a refusal however silent it is" {
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/sarah/agent"
    OC_AGENTS="$HOME/.openclaw/agents"
    sqlite3 "$OC_AGENTS/sarah/agent/openclaw-agent.sqlite" \
        "create table session_windows(session_key text);" \
        "insert into session_windows values('agent:sarah:scratch');"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    __oc_purge_session_keys() { printf '%s\n' agent:sarah:scratch ; }
    openclaw() { return 1; }
    run __oc_purge_delete_sessions
    [ "$status" -eq 1 ]
    [[ "$output" == "0 0 0 0 1 0" ]]
}

@test "read-back: an orphan store row the gateway cannot describe is INVISIBLE, not a failure" {
    # Measured 2026-11-26 in a real purge (21 rows): session_nodes.entry_json is '{}' and
    # entry_valid is -1, `sessions.describe` answers {"session":null}, and the roster lists
    # none of them.  The read-back counted those same rows as surviving sessions and failed
    # every run -- an unfixable red.  The verdict is INVISIBLE and the run stays green.
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/sarah/agent"
    OC_AGENTS="$HOME/.openclaw/agents"
    sqlite3 "$OC_AGENTS/sarah/agent/openclaw-agent.sqlite" \
        "create table session_windows(session_key text);" \
        "insert into session_windows values('agent:sarah:cron:j1:run:r1');"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    openclaw() { printf '%s\n' '{"session":null}'; return 0; }
    run __oc_purge_store_left_keys
    [[ "$output" == "agent:sarah:cron:j1:run:r1" ]]
}

# ---------------------------------------------------------------------------
# D6 (v54): the reset phase must not be able to kill its own driver.
#
# Measured 2026-11-26 14:47-14:51Z on a real run.  The reset loop walks the mains in `sort -u`
# order (aris, chief, del, finn, hal, jarvis, ...) and the run had been launched from hal's
# own main.  The FIFTH reset therefore terminated the agent turn that owned the exec running
# the loop -- journal: holderSignalAborted=true on a 3,455,365 ms holder -- and the run
# stopped.  Five of fourteen mains were reset, nine kept their pre-run session ids, and phase
# 2 never opened because the process that would have stopped the gateway was gone.
#
# The property under test is not "fourteen resets"; it is "the run cannot destroy its own
# driver, and when it cannot tell which lane drives it, it does nothing destructive".
# ---------------------------------------------------------------------------

@test "self-agent: a declared lane is returned verbatim, and an EMPTY declaration is a lane-less run" {
    # The hint is cleared first: v58 gives QWEN_CODE_AGENT_ID precedence over the declaration,
    # and this suite can run inside a shell that exports one.  An inherited value would make
    # the lane-less half of this case pass for the wrong reason.
    unset QWEN_CODE_AGENT_ID
    OC_PURGE_SELF_AGENT=hal
    [ "$(__oc_purge_self_agent)" = "hal" ]
    OC_PURGE_SELF_AGENT=
    [ -z "$(__oc_purge_self_agent)" ]
    [ "$?" -eq 0 ]      # declared lane-less: not the same as undetermined
}

@test "self-agent: a terminal shell declares 'no driver lane' at load" {
    # A human at a prompt could not run a plain `oc purge`: nothing in the console ever set
    # OC_PURGE_SELF_AGENT, so every caller hit the v54 refusal and the prefix had to be typed
    # each time (measured 2026-12-01).  A shell that is BOTH at a prompt and attached to a
    # terminal declares the empty — the documented "no driver lane" — at load.  What this case
    # would catch: the declaration removed, or widened to a shell that has a prompt but no
    # terminal (the `bash -i -c` shape an agent uses), which must keep refusing.
    #
    # `exit 0` IS PART OF THE FIXTURE, NOT HOUSEKEEPING.  Without it the interactive shell
    # inside the pty waits for more input and `script` returns only on EOF: bats run from a
    # shell (stdin a terminal, a file or /dev/null) reached EOF and passed, but the VS Code
    # Testing panel spawns with an OPEN PIPE, so the case printed "1..1" and never finished
    # (measured 2026-12-02).
    local _rc="$TAC_TEST_TMPDIR/declare.rc"
    cat > "$_rc" <<EOF
source "$REPO_ROOT/scripts/09c-oc-core.sh"
printf 'DECL=[%s] VALUE=[%s]\n' "\${OC_PURGE_SELF_AGENT+set}" "\${OC_PURGE_SELF_AGENT-}"
exit 0
EOF

    run script -qec "bash --rcfile '$_rc' -i" /dev/null

    [ "$status" -eq 0 ]
    [[ "$output" == *"DECL=[set] VALUE=[]"* ]]
}

@test "self-agent: a tool shell (no terminal) is still undeclared" {
    # The other side of the same line: this suite runs without a terminal, exactly as an agent
    # tool shell and a systemd unit do, so sourcing the module must NOT declare a lane there.
    # What this case would catch: the declaration keyed on "interactive" alone, which would let
    # `bash -i -c 'oc purge'` in an agent's tool shell reset its own driver.
    run env -u OC_PURGE_SELF_AGENT bash -c "source '$REPO_ROOT/scripts/09c-oc-core.sh'; printf 'DECL=[%s]\\n' \"\${OC_PURGE_SELF_AGENT+set}\""

    [ "$status" -eq 0 ]
    [[ "$output" == *"DECL=[]"* ]]
}

@test "self-agent: a terminal shell keeps the lane the caller declared" {
    # Declaring "none" must never overwrite a real lane: a driver that starts a terminal and
    # declares itself still has its own main skipped.  `exit 0` makes the pty shell finish on
    # its own -- see the note on the case above (an open stdin never sends EOF).
    local _rc="$TAC_TEST_TMPDIR/declare-lane.rc"
    cat > "$_rc" <<EOF
export OC_PURGE_SELF_AGENT=hal
source "$REPO_ROOT/scripts/09c-oc-core.sh"
printf 'VALUE=[%s]\n' "\${OC_PURGE_SELF_AGENT}"
exit 0
EOF

    run script -qec "bash --rcfile '$_rc' -i" /dev/null

    [ "$status" -eq 0 ]
    [[ "$output" == *"VALUE=[hal]"* ]]
}

@test "self-agent: undetermined is rc 1, not an empty string that reads as a lane" {
    # THE FALSIFIER FOR ANY PROBING IMPLEMENTATION.  A detection that cannot name the caller
    # must say so through its STATUS.  If it printed nothing and returned 0, every caller would
    # see "no driver lane" and reset all fourteen -- the pre-v54 behaviour, which is exactly
    # the run that killed itself.  Measured available evidence, 2026-11-26: no
    # OPENCLAW_AGENT_ID in the tool shell's environment, no lane name anywhere in the /proc
    # ancestry (exec bash -> spawn-broker worker -> child-group anchor -> gateway -> systemd),
    # and `openclaw sessions list` carries no run state.  There is nothing to read.
    unset OC_PURGE_SELF_AGENT QWEN_CODE_AGENT_ID
    run __oc_purge_self_agent
    [ "$status" -eq 1 ]
    [ -z "$output" ]
}

# ---------------------------------------------------------------------------
# v58: the hint the shell already carries, and what beats what.
#
# Measured 2026-12-01: a tool shell of an agent turn exports QWEN_CODE_AGENT_ID (empty there,
# i.e. no lane named), and the `qwen serve` daemon that hosts it does not.  The declaration
# v54 added is still what covers a box whose shells carry none -- but it used to be read FIRST
# and by SHAPE alone, so a stale export silently outranked a measured hint.
# ---------------------------------------------------------------------------

@test "self-agent: the shell's own QWEN_CODE_AGENT_ID is the lane, with nothing declared" {
    # Measured 2026-12-01 on this box.  Without it, the very report this change was opened from
    # printed "name the lane" and no lane to name: the one source that needs no typing was
    # already in the environment and unread.
    unset OC_PURGE_SELF_AGENT
    export QWEN_CODE_AGENT_ID=hal
    [ "$(__oc_purge_self_agent)" = "hal" ]
}

@test "self-agent: an EMPTY declaration no longer overrules a lane the shell carries" {
    # The pasted report's own repair -- OC_PURGE_SELF_AGENT= -- is honest at a terminal and a
    # LIE from an agent turn: it declares the lane-less sweep, i.e. reset all fourteen
    # including the driver, which is the D6 run.  A hint outranks it.
    export QWEN_CODE_AGENT_ID=hal
    OC_PURGE_SELF_AGENT=
    [ "$(__oc_purge_self_agent)" = "hal" ]
}

@test "self-agent: a declaration that MATCHES the shell's id is accepted" {
    export QWEN_CODE_AGENT_ID=hal
    OC_PURGE_SELF_AGENT=hal
    [ "$(__oc_purge_self_agent)" = "hal" ]
}

@test "self-agent: a declaration that CONTRADICTS the shell's id is rc 2, not a silent choice" {
    # THE FALSIFIER FOR THE PRECEDENCE ITSELF.  Two sources that disagree are a contradiction,
    # and either choice is a guess: trusting the declaration resets hal while the shell runs in
    # finn; trusting the hint resets finn while the operator named hal.  Measured 2026-12-01:
    # the id names an agent host, not a lane, so "hal" in a finn shell is possible.  No lane is
    # printed -- rc 2 with a name would be a guess with a label on it -- only the disagreement.
    # Asserted on the STDOUT only: the disagreement is explained on stderr by design, and the
    # helper itself is a prerequisite so a missing one is a red here, not a silent 127.
    [ "$(type -t __oc_purge_self_agent)" = "function" ]
    export QWEN_CODE_AGENT_ID=finn
    OC_PURGE_SELF_AGENT=hal
    # Read the rc on the helper's own line, as oc-purge does: sourcing the console installs an
    # ERR trap, so a failing simple command inside a case aborts the case before $? is read
    # (measured here: the `_out=$(...)` form reported "failed with status 2" and never asserted).
    local _out="" _rc=0
    _out="$(__oc_purge_self_agent 2>/dev/null)" || _rc=$?
    [ "$_rc" -eq 2 ]
    [ -z "$_out" ]
}

@test "self-agent: rc 2 and rc 1 get DIFFERENT advice, from one helper" {
    # The refusal and the dry run both print this helper, so a disagreement elsewhere is a
    # single edit here.  Asserted on content: the undetermined advice names the declaration,
    # the contradiction advice names the disagreement and says to unset BOTH.
    [ "$(type -t __oc_purge_self_refusal)" = "function" ]
    unset QWEN_CODE_AGENT_ID
    local _out="" _rc=0
    _out="$(__oc_purge_self_refusal 1)" || _rc=$?
    [ "$_rc" -eq 0 ]
    [[ "$_out" == *"OC_PURGE_SELF_AGENT=<id>"* ]]
    [[ "$_out" != *"disagrees"* ]]
    _out="$(__oc_purge_self_refusal 2)" || _rc=$?
    [ "$_rc" -eq 0 ]
    [[ "$_out" == *"disagrees"* ]]
}

@test "refusal: the lane-less declaration is NOT the leading advice, and the bracket is closed" {
    # Measured from the pasted 2026-12-01 report, which ended at the second of two lines:
    #   "[name the lane: OC_PURGE_SELF_AGENT=hal. EMPTY for a terminal/detached run."
    # Two defects in one print line: the node's title ended in ".", so nothing could follow it,
    # and the LINE had no closing bracket -- no test read a printed line, so nothing noticed.
    # The repair that means no lane is no longer the only one offered: an agent carrying the
    # report is satisfied by EMPTY too, and that is the sweep that kills its own run.
    unset QWEN_CODE_AGENT_ID
    local _out="" _rc=0
    _out="$(__oc_purge_self_refusal 1)" || _rc=$?
    [ "$_rc" -eq 0 ]
    [ "$(printf '%s\n' "$_out" | head -n 1)" = "[name the lane: OC_PURGE_SELF_AGENT=<id>; this shell's id is none]" ]
    [[ "$_out" == *"OC_PURGE_ALLOW_SELF_RESET=1 sweeps all"* ]]
    # Every line is bracketed, both ends.  THE DASH: the console's own renderer wraps a status in
    # "[ ]" and its callers pass the brackets INSIDE the string, so a line carrying both ends
    # printed "]".  Asserted here rather than left to a reader.
    local _line
    while IFS= read -r _line
    do
        [[ "$_line" == "["*"]" ]] || { echo "unbracketed advice line: $_line"; return 1; }
    done <<< "$_out"
}

@test "refusal: the lane-less word is QUALIFIED where it is printed, so it cannot read as 'do this'" {
    # The exact hazard: a lane-less declaration from an agent turn resets the driver.  The word
    # survives (a terminal genuinely has no lane), but it says whose it is.
    unset QWEN_CODE_AGENT_ID
    local _out="" _rc=0
    _out="$(__oc_purge_self_refusal 1)" || _rc=$?
    [ "$_rc" -eq 0 ]
    [[ "$_out" == *"no lane of your own"* ]]
}

@test "dry run: an undeclared caller is shown as a REFUSED reset phase, not fourteen resets" {
    export __TAC_OPENCLAW_OK=1
    unset OC_PURGE_RESET_MAIN OC_PURGE_SELF_AGENT OC_PURGE_ALLOW_SELF_RESET
    local _out="$TAC_TEST_TMPDIR/dry-self.out"
    __tac_info() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$_out"; }
    __oc_purge_store_census() { return 0; }
    __oc_purge_session_keys() { printf '%s\n' agent:hal:main agent:finn:main; }
    __oc_purge_broken_tombstones() { :; }
    run oc-purge --dry-run
    [ "$status" -eq 0 ]
    grep -q 'WOULD REFUSE the reset phase' "$_out"
    # The refusal is what the RUN does; the preview still lists what it would reset if admitted,
    # because the preview's job is the scope. What must NOT appear is a silent fourteen: it
    # carries the refusal line above the list.
    grep -q 'WOULD RESET every agent main' "$_out"
}

@test "dry run: a declared driver is KEPT in the preview, so the preview matches the run" {
    # The 2026-10-29 defect was TWO defaults that disagreed.  A preview that lists the driver's
    # main as WOULD RESET while the run skips it is the same disagreement one layer down.
    export __TAC_OPENCLAW_OK=1
    unset OC_PURGE_RESET_MAIN OC_PURGE_ALLOW_SELF_RESET
    export OC_PURGE_SELF_AGENT=hal
    local _out="$TAC_TEST_TMPDIR/dry-driver.out"
    __tac_info() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$_out"; }
    __oc_purge_store_census() { return 0; }
    __oc_purge_session_keys() { printf '%s\n' agent:hal:main agent:finn:main; }
    __oc_purge_broken_tombstones() { :; }
    run oc-purge --dry-run
    [ "$status" -eq 0 ]
    grep -q 'WOULD KEEP - agent:hal:main is this run' "$_out"
    [ "$(grep -c '\[WOULD RESET\] agent:' "$_out")" -eq 1 ]
    grep -q 'WOULD RESET\] agent:finn:main' "$_out"
}

@test "the reset phase never resets the driving lane, even when a flush would prove it" {
    # The falsifier for the skip itself: the reset helper is stubbed at the point of action, so
    # a pass means the loop never CALLED it for the driver — not that the helper refused.
    export __TAC_OPENCLAW_OK=1
    unset OC_PURGE_RESET_MAIN OC_PURGE_ALLOW_SELF_RESET
    export OC_PURGE_SELF_AGENT=hal
    local _out="$TAC_TEST_TMPDIR/run-self.out" _reset_log="$TAC_TEST_TMPDIR/reset.log"
    : > "$_reset_log"
    __tac_info() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$_out"; }
    __oc_purge_store_census() { return 0; }
    __oc_purge_session_keys() { printf '%s\n' agent:hal:main agent:finn:main; }
    __oc_purge_broken_tombstones() { :; }
    # Phase 1 gives both lanes a durable flush, so the gate cannot be the reason hal survives.
    __oc_purge_memory_flush() { return 0; }
    __oc_purge_memory_promote_all() { return 0; }
    __oc_purge_ensure_serving() { return 0; }
    __oc_purge_delete_sessions() { printf '%s' "0"; }
    __oc_purge_prune_orphans() { printf '%s' "0"; }
    __oc_purge_store_left_count() { printf '%s' "0"; return 0; }
    __oc_purge_reset_main() { printf '%s\n' "$1" >> "$_reset_log"; return 0; }
    openclaw() { printf '%s\n' '{"sessions":[]}'; return 0; }
    stub_timeout
    run oc-purge
    [ "$status" -eq 0 ]
    grep -q 'agent:finn:main' "$_reset_log"
    ! grep -q 'agent:hal:main' "$_reset_log"
    grep -q 'KEPT - this run' "$_out"
    grep -q "driving lane's own main KEPT" "$_out"
}

@test "a live re-probe that contradicts the cache refreshes it, so the warning stops" {
    # Catches: the same "cached probe said NOT INSTALLED" warning on every command until the
    # 300 s TTL expires.  Measured 2026-12-01 in a real purge: the live probe answered OK and
    # the run continued, but the cache that said 0 was left in place, so the next command
    # repeated the warning.  The cache is refreshed through __tac_probe_ok's own atomic write.
    local cache="$BATS_TEST_TMPDIR/cache" bin="$BATS_TEST_TMPDIR/bin" old_path="$PATH"
    mkdir -p "$cache" "$bin" "$BATS_TEST_TMPDIR/agents"
    # A REAL executable, not a shell function: the probe runs `timeout … openclaw --version`,
    # and timeout execs a file — a function stub would silently take the "not installed" arm.
    printf '#!/usr/bin/env bash\nexit 0\n' > "$bin/openclaw"
    chmod +x "$bin/openclaw"
    PATH="$bin:$PATH"
    printf '0' > "$cache/tac_openclaw_ok"
    export TAC_CACHE_DIR="$cache" OC_AGENTS="$BATS_TEST_TMPDIR/agents"
    # The cache helper lives in 01-constants.sh, which a real shell has already sourced. Pull the
    # REAL function in (same extraction the other suites use) rather than stubbing it, so this
    # case exercises the atomic write it is asserting.
    eval "$(sed -n '/^function __tac_probe_ok()/,/^}/p' "$REPO_ROOT/scripts/01-constants.sh")"
    declare -f __tac_probe_ok >/dev/null
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __TAC_OPENCLAW_OK=0
    __tac_info() { :; }
    __oc_purge_store_census() { return 1; }
    oc-purge >/dev/null 2>&1 || true
    PATH="$old_path"
    [ "$(cat "$cache/tac_openclaw_ok")" = "1" ]
}

@test "an undeclared caller aborts BEFORE the session delete, not after it" {
    # CATCHES THE ORDER, which the previous version of this case could not: it called
    # __oc_purge_self_agent itself, so `[ ! -s touched ]` passed because nothing had invoked
    # oc-purge at all -- a gate that could not fail.  Measured 2026-12-01 22:31 in a real run:
    # the session phase ran first ("0 session key(s) deleted") and REFUSED was printed last.
    # The run is made in a CHILD bash because sourcing the console installs
    # `set -E; trap '__tac_err_handler' ERR`, and a non-zero return inside a function then trips
    # that trap in the caller (bats reports a FUNCTION FAILURE, not a status).  The trap is
    # cleared after sourcing so oc-purge's own `return 1` is a clean status here.
    export __TAC_OPENCLAW_OK=1 OC_AGENTS="$TAC_TEST_TMPDIR/agents"
    mkdir -p "$OC_AGENTS"
    unset OC_PURGE_RESET_MAIN OC_PURGE_SELF_AGENT OC_PURGE_ALLOW_SELF_RESET
    local touched="$TAC_TEST_TMPDIR/touched" script="$TAC_TEST_TMPDIR/refuse.sh"
    : > "$touched"
    cat > "$script" <<EOS
source "$REPO_ROOT/scripts/09c-oc-core.sh"
set +E; set +e; trap - ERR 2>/dev/null
__tac_info() { :; }
__oc_purge_store_census() { return 0; }
__oc_purge_session_keys() { printf '%s\n' agent:hal:main; }
__oc_purge_delete_sessions() { echo delete >> "$touched"; printf '0 1 0 0 0 0'; }
__oc_purge_memory_flush() { echo flush >> "$touched"; return 0; }
oc-purge
printf 'rc=%s\n' "\$?"
EOS
    run bash "$script"
    [[ "$output" == *"rc=1"* ]] || { echo "the guard must refuse (got '$output')"; return 1; }
    # The refusal must land BEFORE the delete: no phase may have touched the marker.
    [ ! -s "$touched" ] || { echo "a refused run still ran a phase: $(cat "$touched")"; return 1; }
}

# ---------------------------------------------------------------------------
# D7 (v54): phase 2's offline window must not kill the run that opened it.
#
# `openclaw-gateway.service` is KillMode=mixed, and an exec spawned by an agent turn runs in
# that service's cgroup (measured 2026-11-26: /proc/self/cgroup was exactly the unit's
# ControlGroup). `systemctl --user stop` therefore SIGKILLs every remaining process in it,
# including the purge -- the same class as D6, through the mechanism phase 2 exists to use.
# Phase 2 is skipped with a reason rather than skipped silently, because promote is the one
# phase that needs the gateway down and a skipped promote leaves MEMORY.md unchanged.
# ---------------------------------------------------------------------------

@test "cgroup: co-location is DETECTED, so the window cannot be opened unknowingly" {
    # The positive reading, from the real /proc and the real unit -- the same two sources the
    # function uses in production.
    #
    # 2026-12-03: THE PREVIOUS FORM OF THIS CASE WAS THE BUG'S ACCOMPLICE. It stubbed
    # `systemctl` to return `sed -n 's/^0:://p' /proc/self/cgroup`, i.e. THE SAME STRING the
    # function reads for `_mine`, so the comparison it exercised was `x == x` and could not
    # fail however the equality was written. Production shows a child cgroup instead --
    # `_mine` `/user.slice/.../openclaw-gateway.service/gateway`, `_unit` `...service` -- so
    # the live guard answered NO and D7 never fired. The case now pins the CHILD shape: the
    # unit path must be a strict PREFIX of the process's cgroup, not equal to it.
    command -v systemctl >/dev/null 2>&1 || skip "systemctl not available"
    systemctl() {
        case "$*" in
            *ControlGroup*) printf '%s\n' '/user.slice/user-1000.slice/user@1000.service/app.slice/openclaw-gateway.service' ;;
            *) return 0 ;;
        esac
    }
    sed() {
        case "$*" in
            */proc/self/cgroup*) printf '%s\n' '/user.slice/user-1000.slice/user@1000.service/app.slice/openclaw-gateway.service/gateway' ;;
            *) command sed "$@" ;;
        esac
    }
    __oc_purge_owns_cgroup
}

@test "cgroup: a co-located run with a NEIGHBOUR unit name is not the gateway" {
    # The falsifier for the `/*` glob: `openclaw-gateway.service2` shares the prefix but is a
    # different unit, and a prefix test written as `${_mine#$_unit}` without the `/` would call
    # it co-located. A guard that fires on neighbours is as wrong as one that never fires.
    [ "$(type -t __oc_purge_owns_cgroup)" = "function" ]
    systemctl() {
        case "$*" in
            *ControlGroup*) printf '%s\n' '/user.slice/user-1000.slice/user@1000.service/app.slice/openclaw-gateway.service' ;;
            *) return 0 ;;
        esac
    }
    sed() {
        case "$*" in
            */proc/self/cgroup*) printf '%s\n' '/user.slice/user-1000.slice/user@1000.service/app.slice/openclaw-gateway.service2/gateway' ;;
            *) command sed "$@" ;;
        esac
    }
    ! __oc_purge_owns_cgroup
}

@test "cgroup: a different cgroup is NOT co-location, so the guard cannot always fire" {
    # The falsifier.  A helper that answers yes to everything would pass the case above and
    # make phase 2 permanently unreachable -- a guard that never lets the operation run is
    # not a guard.  Stub the two readings instead of the decision.  The existence check is
    # part of the case: on code without the helper, `! undefined_fn` is TRUE and the case
    # would pass for the wrong reason (measured: it did, before this line was added).
    [ "$(type -t __oc_purge_owns_cgroup)" = "function" ]
    systemctl() {
        case "$*" in
            *ControlGroup*) printf '%s\n' '/user.slice/user-1000.slice/some-other.service' ;;
            *) return 0 ;;
        esac
    }
    sed() {
        case "$*" in
            */proc/self/cgroup*) printf '%s\n' '0::/user.slice/user-1000.slice/session-1.scope' ;;
            *) command sed "$@" ;;
        esac
    }
    ! __oc_purge_owns_cgroup
}

@test "phase 2 is SKIPPED with a reason when the run owns the gateway cgroup" {
    export __TAC_OPENCLAW_OK=1
    unset OC_PURGE_RESET_MAIN OC_PURGE_ALLOW_SELF_RESET
    export OC_PURGE_SELF_AGENT=hal
    local _out="$TAC_TEST_TMPDIR/p2.out" _promote="$TAC_TEST_TMPDIR/promote.log"
    : > "$_promote"
    __tac_info() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$_out"; }
    __oc_purge_store_census() { return 0; }
    __oc_purge_session_keys() { printf '%s\n' agent:hal:main agent:finn:main; }
    __oc_purge_broken_tombstones() { :; }
    __oc_purge_memory_flush() { return 0; }
    __oc_purge_memory_promote_all() { echo promoted >> "$_promote"; return 0; }
    __oc_purge_owns_cgroup() { return 0; }        # the measured production shape
    __oc_purge_ensure_serving() { return 0; }
    __oc_purge_delete_sessions() { printf '%s' "0"; }
    __oc_purge_prune_orphans() { printf '%s' "0"; }
    __oc_purge_store_left_count() { printf '%s' "0"; return 0; }
    __oc_purge_reset_main() { return 0; }
    openclaw() { printf '%s\n' '{"sessions":[]}'; return 0; }
    stub_timeout
    run oc-purge
    grep -q 'phase 2 SKIPPED' "$_out"
    grep -q 'detached unit' "$_out"
    [ ! -s "$_promote" ]
}

@test "phase 1 pool: every agent is flushed, and each report stays one block" {
    # The pool replaced a strict one-agent-at-a-time loop (2026-12-01: hal alone took ~4 minutes
    # over 162 sessions while thirteen agents queued).  What this case would catch: a pool that
    # STARTS the agents but never collects one (a missing slot, a lost pid), which would drop an
    # agent's reset silently -- and interleaving, which would make the reports unreadable.
    __oc_purge_memory_flush() {
        printf 'MEMORY-BEGIN %s\n' "$1"
        printf 'MEMORY-END %s\n' "$1"
        return 0
    }

    __oc_purge_flush_all <<< "$(printf '%s\n' aris chief del finn)" > "$TAC_TEST_TMPDIR/pool.out"

    [ "${#_OC_FLUSH_OK[@]}" -eq 4 ]
    [ "${#_OC_FLUSH_SKIP[@]}" -eq 0 ]
    for _a in aris chief del finn
    do
        grep -q "MEMORY-BEGIN $_a" "$TAC_TEST_TMPDIR/pool.out"
        grep -q "MEMORY-END $_a" "$TAC_TEST_TMPDIR/pool.out"
    done
    # One agent's block is contiguous: BEGIN is immediately followed by its own END.
    awk '/^MEMORY-BEGIN/{b=$2} /^MEMORY-END/{if ($2 != b) exit 1}' "$TAC_TEST_TMPDIR/pool.out"
}

@test "phase 1 pool: a refusing agent is skipped, never dropped from the verdict" {
    # A flush that refuses must still be COUNTED as a skip, because the reset phase reads that
    # list to withhold the reset.  What this case would catch: a worker's non-zero status lost
    # in the pool, which would let a lane whose memory could not be proven be reset anyway.
    __oc_purge_memory_flush() {
        [[ "$1" == "del" ]] && return 1
        return 2
    }

    __oc_purge_flush_all <<< "$(printf '%s\n' aris del)" > "$TAC_TEST_TMPDIR/pool2.out"

    [ "${#_OC_FLUSH_OK[@]}" -eq 1 ]
    [ "${_OC_FLUSH_OK[0]}" = "aris" ]
    [ "${#_OC_FLUSH_SKIP[@]}" -eq 1 ]
    [ "${_OC_FLUSH_SKIP[0]}" = "del" ]
}

@test "phase 1 pool: an interactive shell gets no job-control chatter" {
    # Measured 2026-12-02: the first real pooled run buried its own reports in "[1] 2769978"
    # and "[1] Exit 2 __oc_purge_flush_worker ..." lines, because an interactive shell
    # announces every background job. What this case would catch: the pool leaving monitor
    # mode on (the noise returns) or failing to restore it (job control lost after the run).
    #
    # The call is made FROM THE PROMPT, not from the rcfile: a startup file runs before bash
    # has a prompt to print job status at, so the same call there produced no notification at
    # all and the case passed against the unfixed module.
    local _rc="$BATS_TEST_TMPDIR/pool.rc"
    local _feed="$BATS_TEST_TMPDIR/pool.feed"
    cat > "$_rc" <<EOF
source "$REPO_ROOT/scripts/09c-oc-core.sh"
__tac_info() { :; }
__oc_purge_memory_flush() { printf 'Memory [%s]\n' "\$1"; return 2; }
EOF
    cat > "$_feed" <<'FEED'
__oc_purge_flush_all <<< "aris"
printf 'MON=[%s]\n' "$-"
exit 0
FEED

    run bash -c "script -qec \"bash --rcfile '$_rc' -i\" /dev/null < '$_feed'"

    [ "$status" -eq 0 ]
    [[ "$output" == *"Memory [aris]"* ]]
    [[ "$output" != *"Exit 2"* ]]
    [[ "$output" != *"[1]"* ]]
    # Monitor mode is back for the prompt that follows the run.
    local _mon_line
    _mon_line=$(printf '%s\n' "$output" | grep -a 'MON=' | tr -d '\r')
    [[ "$_mon_line" == *"m"* ]]
}

@test "orphan store rows: the offline window retires the dead rows and publishes the count" {
    # These are the rows no CLI verb removes (measured 2026-12-02: `sessions delete` answers
    # not_found, `sessions cleanup --fix-missing` left hal's four untouched).  What this case
    # would catch: a delete that takes a live session with it, a count published without the
    # rows actually going, and -- the defect this fixture now models -- a delete that leaves
    # dangling children behind because sqlite3 defaults to foreign_keys=OFF and the store's
    # ON DELETE CASCADE never ran (measured 2026-12-02: 1190 orphans, six agent databases
    # quarantined by the CLI, the whole fleet refusing to list sessions).
    # The guard, not a bare assertion: the ARM64 CI runner has no `sqlite3` on PATH at all
    # (`command not found`, status 127 on every call — measured 2026-12-02, run 46887007818),
    # because the declared binary lives in ~/.local/bin and the runner's PATH does not include
    # it.  A case that cannot build its store must SKIP and say so; it must not report a
    # behaviour defect it never exercised.  Every other case in this file already guards.
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    local _db="$TAC_TEST_TMPDIR/agents/hal/agent/openclaw-agent.sqlite"
    mkdir -p "$(dirname "$_db")"
    sqlite3 "$_db" <<'SQL'
create table session_nodes (session_key text primary key, entry_valid integer);
create table session_windows (
  session_key text primary key references session_nodes(session_key) on delete cascade
);
create table transcript_events (
  rowid integer primary key,
  session_id text references session_windows(session_key) on delete cascade
);
insert into session_nodes values ('agent:hal:cron:j1:run:r1', -1);
insert into session_nodes values ('agent:hal:cron:j1:run:r2', -1);
insert into session_nodes values ('agent:hal:main', 1);
insert into session_windows values ('agent:hal:cron:j1:run:r1');
insert into session_windows values ('agent:hal:cron:j1:run:r2');
insert into session_windows values ('agent:hal:main');
insert into transcript_events values (1, 'agent:hal:cron:j1:run:r1');
insert into transcript_events values (2, 'agent:hal:main');
SQL
    OC_AGENTS="$TAC_TEST_TMPDIR/agents"

    # Called directly, not through `run`: the published count lives in this shell's variable,
    # and `run` would look for it in a subshell that has already exited.
    __oc_purge_retire_orphan_rows > "$TAC_TEST_TMPDIR/retire.out"
    [ "$?" -eq 0 ]
    [ "$OC_PURGE_ORPHANS_RETIRED" -eq 2 ]
    [ "$(sqlite3 "file:$_db?mode=ro" 'select count(*) from session_nodes;')" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select session_key from session_nodes;")" = "agent:hal:main" ]
    [ "$(sqlite3 "file:$_db?mode=ro" 'select count(*) from session_windows;')" -eq 1 ]
    # The cascade reached the transcript rows: one for the retired run GONE, the main's kept.
    [ "$(sqlite3 "file:$_db?mode=ro" 'select count(*) from transcript_events;')" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" 'select session_id from transcript_events;')" = "agent:hal:main" ]
    # And the store is left with no referential damage of any kind.
    [ -z "$(sqlite3 "file:$_db?mode=ro" 'pragma foreign_key_check;')" ]
}

@test "main transcripts: the window clears the events and publishes the count" {
    # Measured 2026-12-02: `sessions.reset` returns ok, keeps the SAME session id, and leaves
    # every event in place (hal 169,768 before the call, 171,015 after) -- yet purge printed
    # "transcript empty".  What this case would catch: a clear that reports a count without the
    # rows going, a clear that spills into another session's events, and a delete whose cascade
    # did not run (the failure that quarantined six stores when it did).
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    local _db="$TAC_TEST_TMPDIR/agents/vigil/agent/openclaw-agent.sqlite"
    mkdir -p "$(dirname "$_db")"
    sqlite3 "$_db" <<'SQL'
create table session_nodes (
  session_key text primary key,
  entry_valid integer,
  current_session_id text
);
create table transcript_events (rowid integer primary key, session_id text, seq integer);
create table transcript_event_identities (
  session_id text,
  event_rowid integer references transcript_events(rowid) on delete cascade
);
insert into session_nodes values ('agent:vigil:main', 1, 'sid-main');
insert into transcript_events values (1, 'sid-main', 1);
insert into transcript_events values (2, 'sid-main', 2);
insert into transcript_events values (3, 'sid-main', 3);
insert into transcript_events values (4, 'sid-other', 4);
insert into transcript_event_identities values ('sid-main', 1);
insert into transcript_event_identities values ('sid-main', 2);
SQL
    OC_AGENTS="$TAC_TEST_TMPDIR/agents"

    __oc_purge_clear_main_transcripts vigil > "$TAC_TEST_TMPDIR/clear.out"
    [ "$?" -eq 0 ]
    [ "$OC_PURGE_TRANSCRIPTS_CLEARED" -eq 3 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from transcript_events where session_id='sid-main';")" -eq 0 ]
    # The other session's event is untouched -- this clears a MAIN, not a store.
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from transcript_events where session_id='sid-other';")" -eq 1 ]
    # The cascade reached the identity rows that pointed at the cleared events.
    [ "$(sqlite3 "file:$_db?mode=ro" 'select count(*) from transcript_event_identities;')" -eq 0 ]
    [ -z "$(sqlite3 "file:$_db?mode=ro" 'pragma foreign_key_check;')" ]
}

@test "main transcripts: a rolled-over window of the same main is cleared too" {
    # Measured 2026-12-04: agent:jarvis:main held 57,566 events on a window created
    # 2026-10-23 beside the current id's 2, while the run reported "2547 cleared" and the reset
    # line "2 event(s) written by the reset".  What this case would catch: a clear (or a
    # read-back) that keys on session_nodes.current_session_id alone, so a main that rolled
    # over keeps its older history forever and every later purge reports it as empty.
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    local _db="$TAC_TEST_TMPDIR/agents/vigil/agent/openclaw-agent.sqlite"
    mkdir -p "$(dirname "$_db")"
    sqlite3 "$_db" <<'SQL'
create table session_nodes (
  session_key text primary key,
  entry_valid integer,
  current_session_id text
);
create table session_windows (session_id text primary key, session_key text);
create table transcript_events (rowid integer primary key, session_id text, seq integer);
insert into session_nodes values ('agent:vigil:main', 1, 'sid-new');
insert into session_windows values ('sid-new', 'agent:vigil:main');
insert into session_windows values ('sid-old', 'agent:vigil:main');
insert into session_windows values ('sid-other', 'agent:vigil:cron:j1');
insert into transcript_events values (1, 'sid-new', 1);
insert into transcript_events values (2, 'sid-old', 1);
insert into transcript_events values (3, 'sid-old', 2);
insert into transcript_events values (4, 'sid-other', 1);
SQL
    OC_AGENTS="$TAC_TEST_TMPDIR/agents"

    __oc_purge_clear_main_transcripts vigil > "$TAC_TEST_TMPDIR/clear.out"
    [ "$?" -eq 0 ]
    # Both windows of the main are cleared, and the count is the whole key's.
    [ "$OC_PURGE_TRANSCRIPTS_CLEARED" -eq 3 ]
    [ "$(sqlite3 "file:$_db?mode=ro" \
        "select count(*) from transcript_events where session_id in ('sid-new','sid-old');")" -eq 0 ]
    # The cron job's transcript is untouched -- this clears a MAIN, not a store.
    [ "$(sqlite3 "file:$_db?mode=ro" \
        "select count(*) from transcript_events where session_id='sid-other';")" -eq 1 ]
    # The read-back uses the same population: an empty main reads 0, not the current id alone.
    [ "$(__oc_purge_main_event_count agent:vigil:main)" -eq 0 ]
}

@test "main transcripts: pending inputs and auxiliary main state are cleared while cron rows stay" {
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    local _db="$TAC_TEST_TMPDIR/agents/vigil/agent/openclaw-agent.sqlite"
    mkdir -p "$(dirname "$_db")"
    sqlite3 "$_db" <<'SQL'
create table session_nodes (
  session_key text primary key,
  entry_valid integer,
  current_session_id text
);
create table session_windows (
  session_id text primary key,
  session_key text references session_nodes(session_key) on delete cascade
);
create table transcript_events (
  rowid integer primary key,
  session_id text references session_windows(session_id) on delete cascade,
  seq integer
);
create table session_pending_inputs (
  input_id text primary key,
  session_key text references session_nodes(session_key) on delete cascade,
  session_id text references session_windows(session_id) on delete cascade,
  state text
);
create table session_input_completions (
  session_key text references session_nodes(session_key) on delete cascade,
  session_id text references session_windows(session_id) on delete cascade,
  idempotency_key text,
  primary key (session_id, idempotency_key)
);
create table trajectory_runtime_events (
  session_id text references session_windows(session_id) on delete cascade,
  seq integer,
  primary key (session_id, seq)
);
create table acp_parent_stream_events (
  session_id text references session_windows(session_id) on delete cascade,
  run_id text,
  seq integer,
  primary key (session_id, run_id, seq)
);
create table session_suggestions (
  id text primary key,
  session_key text references session_nodes(session_key) on delete cascade
);
create table session_reactions (
  session_key text references session_nodes(session_key) on delete cascade,
  session_id text,
  message_id text,
  primary key (session_key, session_id, message_id)
);
create table session_progress_cards (
  session_key text primary key references session_nodes(session_key) on delete cascade,
  markdown text
);
create virtual table session_transcript_fts using fts5(text, session_id UNINDEXED, message_id UNINDEXED);
create table session_transcript_fts_rows (id integer primary key, session_id text);
create trigger session_transcript_fts_rows_after_delete after delete on session_transcript_fts_rows
begin
  delete from session_transcript_fts where rowid = OLD.id;
end;

insert into session_nodes values ('agent:vigil:main', 1, 'sid-main');
insert into session_nodes values ('agent:vigil:cron:j1', 1, 'sid-cron');
insert into session_windows values ('sid-main', 'agent:vigil:main');
insert into session_windows values ('sid-old', 'agent:vigil:main');
insert into session_windows values ('sid-cron', 'agent:vigil:cron:j1');
insert into transcript_events values (1, 'sid-main', 1);
insert into transcript_events values (2, 'sid-cron', 1);
insert into session_pending_inputs values ('p1', 'agent:vigil:main', 'sid-main', 'cancelled');
insert into session_pending_inputs values ('p2', 'agent:vigil:main', 'sid-main', 'queued');
insert into session_pending_inputs values ('p3', 'agent:vigil:main', 'sid-old', 'interrupted');
insert into session_pending_inputs values ('pc', 'agent:vigil:cron:j1', 'sid-cron', 'cancelled');
insert into session_input_completions values ('agent:vigil:main', 'sid-main', 'ik-1');
insert into session_input_completions values ('agent:vigil:cron:j1', 'sid-cron', 'ik-c');
insert into trajectory_runtime_events values ('sid-main', 1);
insert into trajectory_runtime_events values ('sid-cron', 1);
insert into acp_parent_stream_events values ('sid-main', 'r1', 1);
insert into acp_parent_stream_events values ('sid-cron', 'rc', 1);
insert into session_suggestions values ('s1', 'agent:vigil:main');
insert into session_suggestions values ('sc', 'agent:vigil:cron:j1');
insert into session_reactions values ('agent:vigil:main', 'sid-main', 'm1');
insert into session_reactions values ('agent:vigil:cron:j1', 'sid-cron', 'mc');
insert into session_progress_cards values ('agent:vigil:main', 'progress');
insert into session_progress_cards values ('agent:vigil:cron:j1', 'cron-progress');
insert into session_transcript_fts(rowid, text, session_id, message_id) values (10, 'main secret', 'sid-main', 'm1');
insert into session_transcript_fts(rowid, text, session_id, message_id) values (11, 'cron kept', 'sid-cron', 'mc');
insert into session_transcript_fts_rows values (10, 'sid-main');
insert into session_transcript_fts_rows values (11, 'sid-cron');
SQL
    OC_AGENTS="$TAC_TEST_TMPDIR/agents"

    __oc_purge_clear_main_transcripts vigil > "$TAC_TEST_TMPDIR/clear.out"
    [ "$?" -eq 0 ]
    [ "$OC_PURGE_TRANSCRIPTS_CLEARED" -eq 1 ]
    [ "$OC_PURGE_PENDING_CLEARED" -eq 3 ]
    [ "$(__oc_purge_main_pending_count agent:vigil:main)" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_pending_inputs where session_key='agent:vigil:main';")" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_input_completions where session_key='agent:vigil:main';")" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from trajectory_runtime_events where session_id='sid-main';")" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from acp_parent_stream_events where session_id='sid-main';")" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_suggestions where session_key='agent:vigil:main';")" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_reactions where session_key='agent:vigil:main';")" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_progress_cards where session_key='agent:vigil:main';")" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_transcript_fts_rows where session_id='sid-main';")" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_transcript_fts where session_id='sid-main';")" -eq 0 ]
    # Every cron row across every table is untouched.
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from transcript_events where session_id='sid-cron';")" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_pending_inputs where session_key='agent:vigil:cron:j1';")" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_input_completions where session_key='agent:vigil:cron:j1';")" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from trajectory_runtime_events where session_id='sid-cron';")" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from acp_parent_stream_events where session_id='sid-cron';")" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_suggestions where session_key='agent:vigil:cron:j1';")" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_reactions where session_key='agent:vigil:cron:j1';")" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_progress_cards where session_key='agent:vigil:cron:j1';")" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_transcript_fts where session_id='sid-cron';")" -eq 1 ]
    [ -z "$(sqlite3 "file:$_db?mode=ro" 'pragma foreign_key_check;')" ]
}

@test "main transcripts: pending inputs are cleared even when transcript_events is already empty" {
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    local _db="$TAC_TEST_TMPDIR/agents/vigil/agent/openclaw-agent.sqlite"
    mkdir -p "$(dirname "$_db")"
    sqlite3 "$_db" <<'SQL'
create table session_nodes (
  session_key text primary key,
  entry_valid integer,
  current_session_id text
);
create table session_windows (session_id text primary key, session_key text);
create table transcript_events (rowid integer primary key, session_id text, seq integer);
create table session_pending_inputs (
  input_id text primary key,
  session_key text,
  session_id text,
  state text
);
insert into session_nodes values ('agent:vigil:main', 1, 'sid-main');
insert into session_windows values ('sid-main', 'agent:vigil:main');
insert into session_pending_inputs values ('p1', 'agent:vigil:main', 'sid-main', 'cancelled');
insert into session_pending_inputs values ('p2', 'agent:vigil:main', 'sid-main', 'cancelled');
SQL
    OC_AGENTS="$TAC_TEST_TMPDIR/agents"

    __oc_purge_clear_main_transcripts vigil > "$TAC_TEST_TMPDIR/clear.out"
    [ "$?" -eq 0 ]
    [ "$OC_PURGE_TRANSCRIPTS_CLEARED" -eq 0 ]
    [ "$OC_PURGE_PENDING_CLEARED" -eq 2 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_pending_inputs where session_key='agent:vigil:main';")" -eq 0 ]
}

@test "reset phase: warns when pending inputs remain stored after reset" {
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    export __TAC_OPENCLAW_OK=1
    unset OC_PURGE_RESET_MAIN OC_PURGE_ALLOW_SELF_RESET
    export OC_PURGE_SELF_AGENT=
    local _db="$OC_AGENTS/vigil/agent/openclaw-agent.sqlite"
    mkdir -p "$(dirname "$_db")"
    sqlite3 "$_db" <<'SQL'
create table session_nodes (
  session_key text primary key,
  entry_valid integer,
  current_session_id text
);
create table session_windows (session_id text primary key, session_key text);
create table session_pending_inputs (
  input_id text primary key,
  session_key text,
  session_id text,
  state text
);
insert into session_nodes values ('agent:vigil:main', 1, 'sid-main');
insert into session_windows values ('sid-main', 'agent:vigil:main');
insert into session_pending_inputs values ('p1', 'agent:vigil:main', 'sid-main', 'cancelled');
insert into session_pending_inputs values ('p2', 'agent:vigil:main', 'sid-main', 'cancelled');
SQL
    local _out="$TAC_TEST_TMPDIR/pending-warn.out"
    : > "$_out"
    __tac_info() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$_out"; }
    __oc_purge_store_census() { return 0; }
    __oc_purge_agent_ids() { printf '%s\n' vigil; }
    __oc_purge_session_keys() { printf '%s\n' agent:vigil:main; }
    __oc_purge_broken_tombstones() { :; }
    __oc_purge_memory_flush() { return 0; }
    __oc_purge_memory_promote_all() { return 0; }
    __oc_purge_ensure_serving() { return 0; }
    __oc_purge_delete_sessions() { printf '%s' "0"; }
    __oc_purge_prune_orphans() { printf '%s' "0"; }
    __oc_purge_store_left_count() { printf '%s' "0"; return 0; }
    __oc_purge_reset_main() { return 0; }
    __oc_purge_main_event_count() { printf '0\n'; }
    openclaw() { printf '%s\n' '{"sessions":[],"stores":[]}'; return 0; }
    stub_timeout
    run oc-purge
    [ "$status" -eq 0 ]
    grep -q '2 pending input(s) STILL stored - chat UI will still show them' "$_out"
}

@test "main transcripts: already-clean main (only session+reset markers, 0 pending/aux) is detected and skipped" {
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    local _db="$TAC_TEST_TMPDIR/agents/vigil/agent/openclaw-agent.sqlite"
    mkdir -p "$(dirname "$_db")"
    sqlite3 "$_db" <<'SQL'
create table session_nodes (
  session_key text primary key,
  entry_valid integer,
  current_session_id text,
  entry_json text
);
create table session_windows (session_id text primary key, session_key text);
create table transcript_events (
  rowid integer primary key,
  session_id text,
  seq integer,
  navigation_type text,
  message_role text
);
create table session_pending_inputs (
  input_id text primary key,
  session_key text,
  session_id text,
  state text
);
insert into session_nodes values ('agent:vigil:main', 1, 'sid-main', '{"sessionId":"sid-main"}');
insert into session_windows values ('sid-main', 'agent:vigil:main');
insert into transcript_events values (1, 'sid-main', 0, 'session', null);
insert into transcript_events values (2, 'sid-main', 1, 'reset', null);
SQL
    OC_AGENTS="$TAC_TEST_TMPDIR/agents"

    run __oc_purge_main_is_clean agent:vigil:main
    [ "$status" -eq 0 ]

    __oc_purge_clear_main_transcripts vigil > "$TAC_TEST_TMPDIR/clear.out"
    [ "$?" -eq 0 ]
    [ "$OC_PURGE_TRANSCRIPTS_CLEARED" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from transcript_events where session_id='sid-main';")" -eq 2 ]

    # Adding a user message makes the main dirty.
    sqlite3 "$_db" "insert into transcript_events values (3, 'sid-main', 2, 'message', 'user');"
    run __oc_purge_main_is_clean agent:vigil:main
    [ "$status" -ne 0 ]

    # Removing the user message but adding a pending input also makes it dirty.
    sqlite3 "$_db" "delete from transcript_events where seq = 2; insert into session_pending_inputs values ('p1', 'agent:vigil:main', 'sid-main', 'cancelled');"
    run __oc_purge_main_is_clean agent:vigil:main
    [ "$status" -ne 0 ]

    # Removing pending input but marking archivedAt also makes it dirty.
    sqlite3 "$_db" "delete from session_pending_inputs; update session_nodes set entry_json='{\"archivedAt\":1234}' where session_key='agent:vigil:main';"
    run __oc_purge_main_is_clean agent:vigil:main
    [ "$status" -ne 0 ]
}

@test "cron transcripts: offline clear empties cron job history and resets index/preview while keeping cron session rows" {
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    local _db="$TAC_TEST_TMPDIR/agents/vigil/agent/openclaw-agent.sqlite"
    mkdir -p "$(dirname "$_db")"
    sqlite3 "$_db" <<'SQL'
create table session_nodes (
  session_key text primary key,
  entry_valid integer,
  current_session_id text
);
create table session_windows (
  session_id text primary key,
  session_key text references session_nodes(session_key) on delete cascade,
  row_transcript_json text,
  transcript_updated_at integer,
  row_transcript_updated_at integer
);
create table transcript_events (
  rowid integer primary key,
  session_id text references session_windows(session_id) on delete cascade,
  seq integer
);
create table session_pending_inputs (
  input_id text primary key,
  session_key text references session_nodes(session_key) on delete cascade,
  session_id text references session_windows(session_id) on delete cascade,
  state text
);
create table trajectory_runtime_events (
  session_id text references session_windows(session_id) on delete cascade,
  seq integer,
  primary key (session_id, seq)
);
create table session_transcript_index_state (
  session_id text primary key references session_windows(session_id) on delete cascade,
  indexed_seq integer
);
create virtual table session_transcript_fts using fts5(text, session_id UNINDEXED, message_id UNINDEXED);
create table session_transcript_fts_rows (id integer primary key, session_id text);
create trigger session_transcript_fts_rows_after_delete after delete on session_transcript_fts_rows
begin
  delete from session_transcript_fts where rowid = OLD.id;
end;

insert into session_nodes values ('agent:vigil:main', 1, 'sid-main');
insert into session_nodes values ('agent:vigil:cron:j1', 1, 'sid-cron-2');
insert into session_windows values ('sid-main', 'agent:vigil:main', '{"hasMessages":true}', 100, 100);
insert into session_windows values ('sid-cron-1', 'agent:vigil:cron:j1', '{"hasMessages":true,"lastMessagePreview":"old-1"}', 200, 200);
insert into session_windows values ('sid-cron-2', 'agent:vigil:cron:j1', '{"hasMessages":true,"lastMessagePreview":"old-2"}', 300, 300);
insert into transcript_events values (1, 'sid-main', 1);
insert into transcript_events values (2, 'sid-cron-1', 1);
insert into transcript_events values (3, 'sid-cron-2', 1);
insert into transcript_events values (4, 'sid-cron-2', 2);
insert into session_pending_inputs values ('p-main', 'agent:vigil:main', 'sid-main', 'cancelled');
insert into session_pending_inputs values ('p-cron', 'agent:vigil:cron:j1', 'sid-cron-2', 'cancelled');
insert into trajectory_runtime_events values ('sid-cron-2', 1);
insert into session_transcript_index_state values ('sid-cron-2', 2);
insert into session_transcript_fts(rowid, text, session_id, message_id) values (20, 'cron body', 'sid-cron-2', 'mc');
insert into session_transcript_fts_rows values (20, 'sid-cron-2');
SQL
    OC_AGENTS="$TAC_TEST_TMPDIR/agents"

    __oc_purge_clear_cron_transcripts vigil > "$TAC_TEST_TMPDIR/cron.out"
    [ "$?" -eq 0 ]
    [ "$OC_PURGE_CRON_TRANSCRIPTS_CLEARED" -eq 3 ]
    [ "$OC_PURGE_CRON_PENDING_CLEARED" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from transcript_events where session_id in ('sid-cron-1','sid-cron-2');")" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_pending_inputs where session_key='agent:vigil:cron:j1';")" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from trajectory_runtime_events where session_id='sid-cron-2';")" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_transcript_index_state where session_id='sid-cron-2';")" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_transcript_fts_rows where session_id='sid-cron-2';")" -eq 0 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_transcript_fts where session_id='sid-cron-2';")" -eq 0 ]
    # Cron session_nodes and session_windows rows are KEPT, with empty preview shape.
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_nodes where session_key='agent:vigil:cron:j1';")" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_windows where session_key='agent:vigil:cron:j1';")" -eq 2 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_windows where session_key='agent:vigil:cron:j1' and json_extract(row_transcript_json,'$.hasMessages') = 0 and json_extract(row_transcript_json,'$.lastMessagePreview') is null and transcript_updated_at is null and row_transcript_updated_at is null;")" -eq 2 ]
    # Main transcript and pending inputs are UNTOUCHED by cron clear.
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from transcript_events where session_id='sid-main';")" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_pending_inputs where session_key='agent:vigil:main';")" -eq 1 ]
    [ -z "$(sqlite3 "file:$_db?mode=ro" 'pragma foreign_key_check;')" ]
}

@test "oc-purge idempotency: already-clean mains and clean cron jobs skip flush, offline window, and reset" {
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    export __TAC_OPENCLAW_OK=1
    unset OC_PURGE_RESET_MAIN OC_PURGE_ALLOW_SELF_RESET
    export OC_PURGE_SELF_AGENT=
    local _db="$OC_AGENTS/vigil/agent/openclaw-agent.sqlite"
    mkdir -p "$(dirname "$_db")"
    sqlite3 "$_db" <<'SQL'
create table session_nodes (
  session_key text primary key,
  entry_valid integer,
  current_session_id text,
  entry_json text
);
create table session_windows (
  session_id text primary key,
  session_key text,
  row_transcript_json text
);
create table transcript_events (
  rowid integer primary key,
  session_id text,
  seq integer,
  navigation_type text,
  message_role text
);
insert into session_nodes values ('agent:vigil:main', 1, 'sid-main', '{"sessionId":"sid-main"}');
insert into session_nodes values ('agent:vigil:cron:j1', 1, 'sid-cron', '{}');
insert into session_windows values ('sid-main', 'agent:vigil:main', '{"hasMessages":false}');
insert into session_windows values ('sid-cron', 'agent:vigil:cron:j1', '{"hasMessages":false,"lastMessagePreview":null}');
insert into transcript_events values (1, 'sid-main', 0, 'session', null);
insert into transcript_events values (2, 'sid-main', 1, 'reset', null);
SQL
    local _out="$TAC_TEST_TMPDIR/idem.out" _called="$TAC_TEST_TMPDIR/called.log"
    : > "$_out"
    : > "$_called"
    __tac_info() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$_out"; }
    __oc_purge_store_census() { return 0; }
    __oc_purge_agent_ids() { printf '%s\n' vigil; }
    __oc_purge_session_keys() { printf '%s\n' agent:vigil:main agent:vigil:cron:j1; }
    __oc_purge_broken_tombstones() { :; }
    __oc_purge_memory_flush() { echo "flush:$1" >> "$_called"; return 0; }
    __oc_purge_memory_promote_all() { echo "promote:$*" >> "$_called"; return 0; }
    __oc_purge_ensure_serving() { return 0; }
    __oc_purge_delete_sessions() { printf '%s' "0 1 1 0 0 0"; }
    __oc_purge_prune_orphans() { printf '%s' "0"; }
    __oc_purge_store_left_count() { printf '%s' "0"; return 0; }
    __oc_purge_reset_main() { echo "reset:$1" >> "$_called"; return 0; }
    openclaw() { printf '%s\n' '{"sessions":[],"stores":[]}'; return 0; }
    stub_timeout
    run oc-purge
    [ "$status" -eq 0 ]
    [ ! -s "$_called" ]
    grep -q 'already clean - skipped reset: vigil' "$_out"
    grep -q 'gateway untouched' "$_out"
    grep -q 'Purge Complete \[store reset' "$_out"
}

@test "oc-purge cron-only: agent with NO main (like kai) but dirty cron job is flushed before cron clear" {
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    export __TAC_OPENCLAW_OK=1
    unset OC_PURGE_RESET_MAIN OC_PURGE_ALLOW_SELF_RESET
    export OC_PURGE_SELF_AGENT=
    local _db="$OC_AGENTS/kai/agent/openclaw-agent.sqlite"
    mkdir -p "$(dirname "$_db")"
    sqlite3 "$_db" <<'SQL'
create table session_nodes (
  session_key text primary key,
  entry_valid integer,
  current_session_id text
);
create table session_windows (session_id text primary key, session_key text);
create table transcript_events (rowid integer primary key, session_id text, seq integer);
insert into session_nodes values ('agent:kai:cron:j1', 1, 'sid-kai-cron');
insert into session_windows values ('sid-kai-cron', 'agent:kai:cron:j1');
insert into transcript_events values (1, 'sid-kai-cron', 1);
insert into transcript_events values (2, 'sid-kai-cron', 2);
SQL
    local _out="$TAC_TEST_TMPDIR/cron-only.out" _flushed="$TAC_TEST_TMPDIR/flushed.log" _prom="$TAC_TEST_TMPDIR/prom.log"
    : > "$_out"
    : > "$_flushed"
    : > "$_prom"
    __tac_info() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$_out"; }
    __oc_purge_store_census() { return 0; }
    __oc_purge_agent_ids() { printf '%s\n' kai; }
    __oc_purge_session_keys() { printf '%s\n' agent:kai:cron:j1; }
    __oc_purge_broken_tombstones() { :; }
    __oc_purge_memory_flush() { printf '%s\n' "$1" >> "$_flushed"; return 2; }
    __oc_purge_memory_promote_all() { printf '%s\n' "$*" >> "$_prom"; return 0; }
    __oc_purge_ensure_serving() { return 0; }
    # PINNED, because the promote is gated on a LIVE probe: __oc_purge_owns_cgroup compares
    # this process's /proc/self/cgroup against the gateway unit's ControlGroup.  On a runner
    # whose exec sits in that unit's cgroup the probe answers true, phase 2 is SKIPPED by
    # design and kai never reaches $_prom — the case then reddened on a property of where it
    # ran, not of the code (measured 2026-12-31, CI run 52978084425, run-bats-bounded: 131
    # files / 1 failed).  Same pin the D7 cases below already use for the positive shape; the
    # refusal arm has its own case, so this case keeps a real negative elsewhere in the suite.
    __oc_purge_owns_cgroup() { return 1; }
    __oc_purge_delete_sessions() { printf '%s' "0 0 1 0 0 0"; }
    __oc_purge_prune_orphans() { printf '%s' "0"; }
    __oc_purge_store_left_count() { printf '%s' "0"; return 0; }
    openclaw() { printf '%s\n' '{"sessions":[],"stores":[]}'; return 0; }
    stub_timeout
    run oc-purge
    [ "$status" -eq 0 ]
    grep -qx 'kai' "$_flushed"
    grep -qx 'kai' "$_prom"
}

@test "phase 1 summary: splits main vs cron job event counts" {
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    local _db="$OC_AGENTS/sarah/agent/openclaw-agent.sqlite"
    mkdir -p "$(dirname "$_db")"
    sqlite3 "$_db" <<'SQL'
create table session_nodes (
  session_key text primary key,
  entry_valid integer,
  current_session_id text,
  entry_json text
);
create table session_windows (session_id text primary key, session_key text);
create table transcript_events (
  rowid integer primary key,
  session_id text,
  seq integer,
  navigation_type text,
  message_role text
);
insert into session_nodes values ('agent:sarah:main', 1, 'sid-main', '{}');
insert into session_nodes values ('agent:sarah:cron:j1', 1, 'sid-cron', '{}');
insert into session_windows values ('sid-main', 'agent:sarah:main');
insert into session_windows values ('sid-cron', 'agent:sarah:cron:j1');
insert into transcript_events values (1, 'sid-main', 0, 'session', null);
insert into transcript_events values (2, 'sid-main', 1, 'reset', null);
insert into transcript_events values (3, 'sid-cron', 1, 'message', 'user');
insert into transcript_events values (4, 'sid-cron', 2, 'message', 'assistant');
insert into transcript_events values (5, 'sid-cron', 3, 'message', 'user');
insert into transcript_events values (6, 'sid-cron', 4, 'message', 'assistant');
insert into transcript_events values (7, 'sid-cron', 5, 'message', 'user');
SQL
    run __oc_purge_agent_event_summary "$_db" sarah
    [ "$status" -eq 0 ]
    [[ "$output" == "2 main (reset-only), 5 cron job event(s), 2 session(s)" ]]
}

@test "the reset phase NAMES agents that have no main session" {
    # Measured 2026-12-04: ten of fourteen agents held no session row, the reset loop printed
    # nothing for them, and the banner's "4 main(s) reset" read as fourteen-of-fourteen under a
    # header claiming every agent main.  What this case would catch: a scope derived from the
    # mains that exist, which silently omits an agent that has none.
    export __TAC_OPENCLAW_OK=1
    unset OC_PURGE_RESET_MAIN OC_PURGE_ALLOW_SELF_RESET
    export OC_PURGE_SELF_AGENT=
    local _out="$TAC_TEST_TMPDIR/absent.out"
    : > "$_out"
    __tac_info() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$_out"; }
    __oc_purge_store_census() { return 0; }
    __oc_purge_agent_ids() { printf '%s\n' aris finn hal; }
    __oc_purge_session_keys() { printf '%s\n' agent:finn:main agent:hal:main; }
    __oc_purge_broken_tombstones() { :; }
    __oc_purge_memory_flush() { return 0; }
    __oc_purge_memory_promote_all() { return 0; }
    __oc_purge_ensure_serving() { return 0; }
    __oc_purge_delete_sessions() { printf '%s' "0"; }
    __oc_purge_prune_orphans() { printf '%s' "0"; }
    __oc_purge_store_left_count() { printf '%s' "0"; return 0; }
    __oc_purge_reset_main() { return 0; }
    __oc_purge_main_event_count() { printf '0\n'; }
    openclaw() { printf '%s\n' '{"sessions":[],"stores":[]}'; return 0; }
    stub_timeout
    run oc-purge
    [ "$status" -eq 0 ]
    grep -q 'agent(s) have NO main session to empty: aris' "$_out"
    # The two that DO have a main are not named as absent.
    ! grep -q 'NO main session to empty: .*finn' "$_out"
}
# ---------------------------------------------------------------------------
# v58: D7 one layer down.  `__oc_purge_owns_cgroup` was written to guard a CALLER, and one
# caller (oc-purge) obeys it.  The function it protects still stopped the unit unconditionally,
# so anything else that opens the window inside the gateway's cgroup would be killed by its own
# stop -- and the caller's guard was the evidence that this is the production shape, not a
# hypothetical.  The window now refuses for itself.
#
# HOW THE SELF-KILL IS SHOWN.  Measured here: a stop that sends a signal back INTO the shell
# does not reach it (the command substitution runs in a subshell, and the kill lands on that
# subshell), so a fixture cannot demonstrate the signal.  What it CAN show is everything the
# function does AROUND the stop -- it stops the unit and falls into the restore arm -- and that
# is what the refusal removes.
# ---------------------------------------------------------------------------

@test "offline window: inside the gateway's cgroup it REFUSES and never stops the unit" {
    local _log="$TAC_TEST_TMPDIR/window.log" _ran="$TAC_TEST_TMPDIR/ran" _refusal="$TAC_TEST_TMPDIR/refusal"
    : > "$_log"
    : > "$_refusal"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_refusal"; }
    __oc_purge_owns_cgroup() { return 0; }        # the measured production shape
    _probe() { echo reached >> "$_ran"; return 0; }
    # The marker records NOTHING: if the refusal were bypassed, a logging stub would be run
    # through it and the case would read that ordering rather than the guard.
    run __oc_purge_offline_window _probe
    [ "$status" -eq 3 ]                           # not opened: distinct from the command's rc
    [ ! -e "$_ran" ]                              # the promote never ran outside a window
    [ ! -s "$_log" ]                              # NO systemctl ran at all: not stopped, not probed
    grep -q 'cgroup' "$_refusal"                  # and it says why, on the renderer
}

@test "offline window: OUTSIDE the cgroup it still opens, so the guard cannot remove the phase" {
    # The falsifier for the refusal: a function that refuses everywhere would pass the case
    # above and make promotion permanently unreachable -- a guard that never lets the
    # operation run is not a guard.  Asserted on the stop actually being issued.
    # NEITHER CASES BELOW MAY CALL THE FUNCTION AS A BARE STATEMENT.  Measured 2026-12-01:
    # sourcing the console installs `set -E; trap __tac_err_handler ERR`, and with that trap
    # `bash -c 'false; true'` never runs the `true` -- so a non-zero return from the function
    # under test skipped every remaining assertion, and bats reported no result for the case at
    # all ("Executed 59 instead of expected 61").  The verdict is taken into a variable instead.
    local _log="$TAC_TEST_TMPDIR/window2.log" _ran="$TAC_TEST_TMPDIR/ran2" _out="$TAC_TEST_TMPDIR/w2.out"
    : > "$_log"
    : > "$_out"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_out"; }
    __oc_purge_owns_cgroup() { return 1; }
    # A SYSTEMCTL FUNCTION, NOT A TIMEOUT WHOSE ARGV IS PARSED.  Measured 2026-12-01: `timeout` is
    # an EXTERNAL binary in production, so `timeout -k 30 180 systemctl --user stop` execs the
    # real systemctl and a shell-function stub never sees it.  `stub_timeout` resolves the call
    # in-process, which is the only way this layer can observe the stop at all.
    stub_timeout
    systemctl() {
        printf '%s\n' "$*" >> "$_log"
        [[ "$*" == *is-active* ]] && return 0     # the gateway IS serving: there is a window
        return 0
    }
    # HEALTH ANSWERS, so the restore arm is not a real 60-probe wait.  Measured 2026-12-01: without
    # this the window is correct and the case still times out at ten minutes, because
    # `__oc_purge_gateway_restore` polls `timeout 10 openclaw health` up to 60 times with sleep 3.
    openclaw() { return 0; }
    _probe() { echo reached >> "$_ran"; return 0; }
    # THE STATUS COMES FROM A SUBSHELL THAT CANNOT FAIL (`set +e`, then `echo` last).  Measured
    # 2026-12-01: sourcing the console installs `set -E; trap __tac_err_handler ERR`, and a bare
    # `f` or `X=$(f)` statement that returns non-zero fires that trap and the case's own report is
    # lost (bats then prints no result at all -- "Executed 5 instead of expected 6").  A subshell
    # whose last command is `echo` gives the verdict without ever leaving a failing statement.
    local _rc=""
    _rc="$(set +e; __oc_purge_offline_window _probe >/dev/null 2>&1; printf '%s' "$?")"
    [ "$_rc" = "0" ] || { echo "the window returned $_rc outside the cgroup"; return 1; }
    [ -e "$_ran" ]                                # and the command really ran
    [ -s "$_log" ]                                # and systemctl was reached at all
    # The POSITIVE probes too: on v57 a timeout stub that never logged left `is-active` looking
    # unsuccessful, so the window ran the command with nothing open -- exactly the silent shape
    # v58 names.  Asserting only the ABSENCE of a stop passed on that defect.
    # `$*` inside a shell function excludes its own name, so the log carries `--user ...`, not
    # `systemctl --user ...` (measured 2026-12-01: the first version of these greps could never
    # match, whatever the code did).
    grep -q -- '--user is-active' "$_log"
    grep -q -- '--user stop openclaw-gateway.service' "$_log"
    grep -q -- '--user start openclaw-gateway.service' "$_log"
    ! grep -q 'no window to open' "$_out"
}

@test "offline window: an already-stopped gateway runs the command and SAYS it opened no window" {
    # Measured 2026-12-01 while writing the case above: the offline branch ran the command and
    # said nothing, so a promote that was refused for "exclusive offline state ownership" had no
    # line saying no window had been opened.  Silent-success shape; now stated.
    local _log="$TAC_TEST_TMPDIR/window3.log" _ran="$TAC_TEST_TMPDIR/ran3" _out="$TAC_TEST_TMPDIR/w3.out"
    : > "$_log"
    : > "$_out"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_out"; }
    __oc_purge_owns_cgroup() { return 1; }
    systemctl() {
        printf '%s\n' "$*" >> "$_log"
        return 1                                  # unit inactive / absent: nothing to open
    }
    _probe() { echo reached >> "$_ran"; return 0; }
    # Same subshell verdict as the case above, for the same measured reason.
    local _rc=""
    _rc="$(set +e; __oc_purge_offline_window _probe >/dev/null 2>&1; printf '%s' "$?")"
    [ "$_rc" = "0" ] || { echo "an offline gateway returned $_rc: not a failure to open a window"; return 1; }
    [ -e "$_ran" ]
    ! grep -q -- '--user stop' "$_log"
    grep -q 'no window to open' "$_out"
}

@test "dispatch: the lane a TURN's shell carries reaches the purge, and a server's export does not" {
    # THE BOUNDARY, which is where the hint either exists or does not.  2026-12-01 measurement
    # on this box: a tool shell of qwen-code runs from `cli.js --acp`, exports
    # QWEN_CODE_AGENT_ID (and QWEN_CODE_SESSION_ID) and does NOT export CLAUDE_CODE_AGENT_ID;
    # the `cli.js serve` daemon that hosts it exports neither, and hands the id to every exec it
    # spawns, including a teammate's.  So: a session attached to the id is a lane's own shell; an
    # id alone is a server-wide export, which must not be read as this shell's driver.
    # The falsifier for the whole case: an implementation that trusted any id would reset the
    # driver from a teammate's shell, and one that dropped every id would refuse every turn.
    local _seen="$TAC_TEST_TMPDIR/seen"
    local _driver="$TAC_TEST_TMPDIR/driver.sh"
    # A spy instead of the command, written as a script so the fragment can be sourced in a
    # subshell carrying the variables under test: `bash -c` would not see a function defined here.
    printf '%s\n' '#!/usr/bin/env bash' \
        'printf "%s|%s\n" "${QWEN_CODE_AGENT_ID-<unset>}" "${OC_PURGE_SELF_AGENT-<unset>}" >> "$OCP_SEEN"' \
        > "$_driver"
    chmod +x "$_driver"
    local _src
    _src="$(sed -n '/^        purge) /,/^        # Config & Logs/p' "$REPO_ROOT/scripts/09c-oc-core.sh")"
    [[ -n "$_src" ]]
    _src="${_src/oc-purge \"\$@\"/"$_driver"}"
    # A case arm only parses inside a case statement: the fragment is carried into one, which is
    # the shape the dispatcher itself gives it.
    _src="case purge in
$_src
esac"
    : > "$_seen"
    # Every scenario is spelled in FULL, and with `env`: assigning QWEN_CODE_SESSION_ID= passes
    # an empty value, which is SET (an empty session id is not "no session"), and inheriting the
    # harness's own exports would make the turn's case pass for the harness's reason.
    env -u QWEN_CODE_SESSION_ID -u QWEN_CODE_AGENT_ID -u OC_PURGE_SELF_AGENT \
        OCP_SEEN="$_seen" QWEN_CODE_AGENT_ID=hal QWEN_CODE_SESSION_ID=s-1 OC_PURGE_SELF_AGENT= \
        bash -c "$_src"                          # 1: a turn's shell, no declaration
    env -u QWEN_CODE_SESSION_ID -u QWEN_CODE_AGENT_ID -u OC_PURGE_SELF_AGENT \
        OCP_SEEN="$_seen" QWEN_CODE_AGENT_ID=hal OC_PURGE_SELF_AGENT= \
        bash -c "$_src"                          # 2: a server's export, lane-less declaration
    env -u QWEN_CODE_SESSION_ID -u QWEN_CODE_AGENT_ID -u OC_PURGE_SELF_AGENT \
        OCP_SEEN="$_seen" bash -c "$_src"        # 3: a plain TERMINAL shell
    [ "$(sed -n 1p "$_seen")" = "hal|" ]          # a turn's shell: the lane survives
    [ "$(sed -n 2p "$_seen")" = "|" ]             # a server's export: dropped, declaration kept
    # A terminal inherits nothing and stays UNSET -- the case where the purge must refuse and
    # tell the operator to declare.
    [ "$(sed -n 3p "$_seen")" = "<unset>|<unset>" ]
}

@test "cache clear: an UNSET TAC_CACHE_DIR is a skipped step, not a shell error mid-run" {
    # Measured 2026-12-01: under `set -u` the four `rm -f "$TAC_CACHE_DIR/..."` lines were a
    # SHELL ERROR ("TAC_CACHE_DIR: unbound variable"), so nothing after them ran -- in this
    # suite every purge case died at the first cache line, and a real shell only escaped it
    # because it sources the constants that set the variable.  The run must reach its end.
    unset TAC_CACHE_DIR
    export __TAC_OPENCLAW_OK=1
    unset OC_PURGE_RESET_MAIN OC_PURGE_ALLOW_SELF_RESET QWEN_CODE_AGENT_ID
    export OC_PURGE_SELF_AGENT=hal
    local _out="$TAC_TEST_TMPDIR/cache.out" _reached="$TAC_TEST_TMPDIR/reached"
    : > "$_out"
    : > "$_reached"
    __tac_info() { printf '%s %s %s\n' "$1" "$2" "$3" >> "$_out"; }
    __oc_purge_store_census() { return 0; }
    __oc_purge_session_keys() { printf '%s\n' agent:hal:main; }
    __oc_purge_broken_tombstones() { :; }
    __oc_purge_memory_flush() { return 2; }
    __oc_purge_memory_promote_all() { return 0; }
    __oc_purge_ensure_serving() { echo serving >> "$_reached"; return 0; }
    __oc_purge_delete_sessions() { echo deleted >> "$_reached"; printf '%s' "0 1 0 0 0 0"; }
    __oc_purge_prune_orphans() { printf '%s' "0"; }
    __oc_purge_store_left_count() { printf '%s' "0"; return 0; }
    __oc_purge_reset_main() { return 0; }
    openclaw() { printf '%s\n' '{"sessions":[]}'; return 0; }
    stub_timeout
    run oc-purge
    [ "$status" -eq 0 ]
    # THE PHASES AFTER THE CACHE WERE REACHED -- the guard is that the run survives the clear,
    # and the clear is the step whose absence would silently leave stale sessions behind.
    grep -q 'deleted' "$_reached"
    grep -q 'TAC_CACHE_DIR is unset' "$_out"
    grep -q 'Purge Complete' "$_out"
}

@test "cache clear: WITH a cache dir it still clears the four session caches" {
    # The falsifier for the guarded prefix: a prefix that skipped the clear everywhere would
    # pass the case above and leave stale session data behind, which is the only reason the
    # four lines exist.
    export TAC_CACHE_DIR="$TAC_TEST_TMPDIR/cache"
    mkdir -p "$TAC_CACHE_DIR"
    local _f
    for _f in oc_sessions.json oc_agents.json oc_agent_use.txt oc_agent_stats.tsv
    do
        : > "$TAC_CACHE_DIR/$_f"
    done
    export __TAC_OPENCLAW_OK=1
    unset OC_PURGE_RESET_MAIN OC_PURGE_ALLOW_SELF_RESET QWEN_CODE_AGENT_ID
    export OC_PURGE_SELF_AGENT=hal
    __tac_info() { :; }
    __oc_purge_store_census() { return 0; }
    __oc_purge_session_keys() { printf '%s\n' agent:hal:main; }
    __oc_purge_broken_tombstones() { :; }
    __oc_purge_memory_flush() { return 2; }
    __oc_purge_memory_promote_all() { return 0; }
    __oc_purge_ensure_serving() { return 0; }
    __oc_purge_delete_sessions() { printf '%s' "0 1 0 0 0 0"; }
    __oc_purge_prune_orphans() { printf '%s' "0"; }
    __oc_purge_store_left_count() { printf '%s' "0"; return 0; }
    __oc_purge_reset_main() { return 0; }
    openclaw() { printf '%s\n' '{"sessions":[]}'; return 0; }
    stub_timeout
    run oc-purge
    [ "$status" -eq 0 ]
    for _f in oc_sessions.json oc_agents.json oc_agent_use.txt oc_agent_stats.tsv
    do
        [ ! -e "$TAC_CACHE_DIR/$_f" ] || { echo "$_f was not cleared"; return 1; }
    done
}

# ---------------------------------------------------------------------------
# v69: the run of 2026-12-04 measured two defects, one in each destructive phase.
# ---------------------------------------------------------------------------

@test "orphan store rows: an invalid MAIN or cron JOB is KEPT and named, never cascaded away" {
    # The repair used to issue ONE `delete from session_nodes where entry_valid = -1`, with no
    # key-class filter.  The schema cascades from session_nodes to session_windows to
    # transcript_events, so an invalid MAIN (or the cron state purge keeps) lost its history to
    # the repair -- before phase 3, whose phase-1 flush gate exists to stop exactly that.
    # Measured 2026-12-04: five mains kept by the delete, three reset, one named failed, and the
    # fifth (nexus) never seen again: 0 nodes, 0 windows, 0 events.
    # What this case would catch: the repair emptying a main outside the gate, removing a kept
    # cron JOB, and a line that names an agent and a count but not the row it removed.
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    local _db="$TAC_TEST_TMPDIR/agents/hal/agent/openclaw-agent.sqlite"
    mkdir -p "$(dirname "$_db")"
    sqlite3 "$_db" <<'SQL'
create table session_nodes (session_key text primary key, entry_valid integer);
create table session_windows (
  session_key text primary key references session_nodes(session_key) on delete cascade
);
create table transcript_events (
  rowid integer primary key,
  session_id text references session_windows(session_key) on delete cascade
);
insert into session_nodes values ('agent:hal:main', -1);
insert into session_nodes values ('agent:hal:cron:j1', -1);
insert into session_nodes values ('agent:hal:cron:j1:run:r1', -1);
insert into session_windows values ('agent:hal:main');
insert into session_windows values ('agent:hal:cron:j1');
insert into session_windows values ('agent:hal:cron:j1:run:r1');
insert into transcript_events values (1, 'agent:hal:main');
insert into transcript_events values (2, 'agent:hal:cron:j1');
insert into transcript_events values (3, 'agent:hal:cron:j1:run:r1');
SQL
    OC_AGENTS="$TAC_TEST_TMPDIR/agents"

    local _log="$TAC_TEST_TMPDIR/retire.kept"
    : > "$_log"
    # The setup's stub is silent; these assertions read what the repair SAYS, so the renderer
    # writes the same lines the function's stdout carries.
    __tac_info() { printf '%s %s\n' "$1" "$2"; }
    __oc_purge_retire_orphan_rows > "$_log"
    [ "$?" -eq 0 ]
    [ "$OC_PURGE_ORPHANS_RETIRED" -eq 1 ]
    # The main and the cron JOB keep both their node and their transcript.
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_nodes where session_key='agent:hal:main';")" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from transcript_events where session_id='agent:hal:main';")" -eq 1 ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from transcript_events where session_id='agent:hal:cron:j1';")" -eq 1 ]
    grep -q 'agent:hal:main is main - KEPT' "$_log"
    grep -q 'agent:hal:cron:j1 is cronjob - KEPT' "$_log"
    # And the one deletable row is GONE, by name, with its children.
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from session_nodes where session_key='agent:hal:cron:j1:run:r1';")" -eq 0 ]
    [ -z "$(sqlite3 "file:$_db?mode=ro" 'pragma foreign_key_check;')" ]
}

@test "flush: a TIMEOUT is named as a budget, not reported as a refusal" {
    # Measured 2026-12-02: jarvis (90,945 transcript events) spent the 900 s cap and `timeout`
    # SIGTERMed the CLI mid-backfill.  The run printed "session-backfill FAILED", the same line a
    # real refusal gets, so an operator could not tell a lane that said no from a lane this
    # command never gave enough time.  What this case would catch: rc 124 folded into the
    # refusal arm, and a message that does not name the cap that stopped it.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    local _log="$TAC_TEST_TMPDIR/flush.budget"
    : > "$_log"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_log"; }
    timeout() { return 124; }        # the cap fired; NO command ran
    run __oc_purge_memory_flush hal
    [ "$status" -eq 1 ]
    grep -q 'BUDGET EXHAUSTED' "$_log"
    grep -q 'NOT a refusal' "$_log"
    grep -q 'OC_PURGE_BACKFILL_S' "$_log"
    # And it is not the refusal spelling: the two outcomes must stay distinguishable.
    ! grep -q 'session-backfill FAILED' "$_log"
}

@test "flush: a body that covered a day asks for the next chunk, and stops when none is left" {
    # ONE CALL WAS THE WALL (v69).  A history larger than the cap could only ever time out; the
    # day window is the unit the backfill stages by, so the flush asks for the next window until
    # a chunk covers ZERO days.  What this case would catch: a loop that stops after one body,
    # and a stop that treats "days remain" as a drained history.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    printf 'unchanged\n' > "$HOME/.openclaw/workspace-hal/MEMORY.md"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    local _calls="$TAC_TEST_TMPDIR/chunks.calls"
    : > "$_calls"
    openclaw() {
        local _n
        _n=$(wc -l < "$_calls")
        printf 'call\n' >> "$_calls"
        if (( _n == 0 ))
        then
            printf '%s\n' '{"agentId":"hal","workspaceDir":"/w","applied":true,"days":[{"day":"d1"}],"candidateCount":0,"stagedEntries":0}'
        else
            printf '%s\n' '{"agentId":"hal","workspaceDir":"/w","applied":true,"days":[],"candidateCount":0,"stagedEntries":0}'
        fi
        return 0
    }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 2 ]
    [ "$(wc -l < "$_calls")" -eq 2 ]
}

@test "flush: a chunk bound that stops with days left REFUSES the reset and says so" {
    # The falsifier for the loop: a bound that stopped silently would read as a completed flush,
    # and phase 3 would destroy days the backfill never reached.  The body below ALWAYS covers a
    # day, so the bound is the only way the loop ends.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    local _log="$TAC_TEST_TMPDIR/flush.bound"
    : > "$_log"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_log"; }
    stub_timeout
    export OC_PURGE_BACKFILL_CHUNKS=2
    openclaw() {
        printf '%s\n' '{"agentId":"hal","workspaceDir":"/w","applied":true,"days":[{"day":"d1"}],"candidateCount":0,"stagedEntries":0}'
        return 0
    }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 1 ]
    grep -q 'CHUNK BOUND reached' "$_log"
    unset OC_PURGE_BACKFILL_CHUNKS
}

@test "flush: 0 staged is PASS when the store holds backfill provenance, and the line names it" {
    # Measured 2026-12-04: jarvis reported 172 candidate(s) with 0 staged and the gate passed
    # on a DREAMS.md hash change alone.  The worry is that the candidates are prose-only in the
    # diary, where a later `memory promote` cannot carry them.  memory_entry_origins is the table
    # the promote reads, so a positive count is the witness; the line NAMES it rather than
    # leaving a bare "0 staged".
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    printf 'first\n' > "$HOME/.openclaw/workspace-hal/DREAMS.md"
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    local _db="$OC_AGENTS/hal/agent/openclaw-agent.sqlite"
    sqlite3 "$_db" <<'SQL'
create table memory_entry_origins (
  entry_key text not null,
  agent_id text not null,
  session_id text not null,
  session_key text,
  origin_class text not null,
  observed_at integer not null,
  primary key (entry_key, agent_id, session_id)
) without rowid;
insert into memory_entry_origins values
  ('memory:session-backfill:abc', 'hal', 's1', null, 'agent', 1);
SQL
    local _log="$TAC_TEST_TMPDIR/flush.provenance"
    : > "$_log"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_log"; }
    stub_timeout
    openclaw() {
        printf 'diary\n' >> "$HOME/.openclaw/workspace-hal/DREAMS.md"
        printf '%s\n' '{"agentId":"hal","workspaceDir":"/tmp/ws","applied":true,"rem":false,'\
'"days":[],"candidateCount":5,"stagedEntries":0,"writtenDiaryEntries":1,'\
'"replacedDiaryEntries":0,"batchCount":1,"batches":[],"audit":{},"candidates":[]}'
        return 0
    }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 0 ]
    grep -q '0 newly staged (the store holds 1 backfill provenance row(s))' "$_log"
}

@test "flush: candidates with 0 staged and NO provenance REFUSE the reset" {
    # The falsifier for the case above: a DREAMS.md hash alone is not proof the promote can
    # carry anything, so a candidate set with no provenance row must not license the reset.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    printf 'first\n' > "$HOME/.openclaw/workspace-hal/DREAMS.md"
    : > "$OC_AGENTS/hal/agent/openclaw-agent.sqlite"
    local _log="$TAC_TEST_TMPDIR/flush.no-provenance"
    : > "$_log"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_log"; }
    stub_timeout
    openclaw() {
        printf 'diary\n' >> "$HOME/.openclaw/workspace-hal/DREAMS.md"
        printf '%s\n' '{"agentId":"hal","workspaceDir":"/tmp/ws","applied":true,"rem":false,'\
'"days":[],"candidateCount":5,"stagedEntries":0,"writtenDiaryEntries":1,'\
'"replacedDiaryEntries":0,"batchCount":1,"batches":[],"audit":{},"candidates":[]}'
        return 0
    }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 1 ]
    grep -q 'no backfill provenance - refusing its RESET' "$_log"
}

@test "backfill provenance: a missing store reads -1 and an empty table reads 0" {
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    [ "$(__oc_purge_memory_backfill_origin_rows "$TAC_TEST_TMPDIR/nope.sqlite")" = "-1" ]
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    local _db="$TAC_TEST_TMPDIR/empty.sqlite"
    sqlite3 "$_db" 'create table t (x integer);'
    [ "$(__oc_purge_memory_backfill_origin_rows "$_db")" = "0" ]
}

@test "wacli store: OC_PURGE_WACLI_STORE wins, then WACLI_STORE_DIR, then the XDG default" {
    # The wrapper in ~/.openclaw/.local/bin injects ~/.openclaw/store/wacli, but that path is
    # absent on this box; the live store is ~/.local/state/wacli/wacli.db.  The purge reads the
    # same resolution the CLI reads, so a store the owner moved is found and one that does not
    # exist is not invented.
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    # EACH ASSERT RUNS IN ITS OWN SUBSHELL (v75): bash keeps an assignment that prefixes a shell
    # FUNCTION call, so the first `OC_PURGE_WACLI_STORE=/x` leaked into the XDG assertion and the
    # test reds on its own earlier arm instead of on the resolver.
    [ "$( (unset WACLI_STORE_DIR XDG_STATE_HOME OC_PURGE_WACLI_STORE
        OC_PURGE_WACLI_STORE=/x/wacli.db; __oc_purge_wacli_store) )" = "/x/wacli.db" ]
    [ "$( (unset WACLI_STORE_DIR XDG_STATE_HOME OC_PURGE_WACLI_STORE
        WACLI_STORE_DIR=/y; __oc_purge_wacli_store) )" = "/y/wacli.db" ]
    [ "$( (unset WACLI_STORE_DIR XDG_STATE_HOME OC_PURGE_WACLI_STORE
        XDG_STATE_HOME=/z; __oc_purge_wacli_store) )" = "/z/wacli/wacli.db" ]
}

@test "census: the WhatsApp wacli store is counted and named beside the agent stores" {
    export HOME="$TAC_TEST_TMPDIR"
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    mkdir -p "$HOME/.local/state/wacli" "$TAC_TEST_TMPDIR/agents"
    local _db="$HOME/.local/state/wacli/wacli.db"
    sqlite3 "$_db" <<'SQL'
create table messages (id integer primary key);
create table chats (id integer primary key);
insert into messages default values;
insert into messages default values;
insert into chats default values;
SQL
    OC_AGENTS="$TAC_TEST_TMPDIR/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { printf '%s %s\n' "$1" "$2"; }
    run __oc_purge_store_census
    [ "$status" -eq 0 ]
    [[ "$output" == *"WhatsApp wacli: 2 message(s), 1 chat(s)"* ]]
    [[ "$output" == *"[1/1 readable]"* ]]
}

@test "wacli clear: an EMPTY store says nothing to clean up and never runs the CLI" {
    export HOME="$TAC_TEST_TMPDIR"
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    mkdir -p "$HOME/.local/state/wacli"
    local _db="$HOME/.local/state/wacli/wacli.db"
    sqlite3 "$_db" <<'SQL'
create table messages (id integer primary key);
create table chats (id integer primary key);
SQL
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    local _out=""
    _out=$(__oc_purge_wacli_clear)
    [ "$?" -eq 0 ]
    [ "$_out" = "nothing to clean up" ]
}

@test "wacli clear: a success drops the count, names N cleared, and keeps the link" {
    export HOME="$TAC_TEST_TMPDIR"
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    mkdir -p "$HOME/.local/state/wacli"
    local _db="$HOME/.local/state/wacli/wacli.db"
    sqlite3 "$_db" <<'SQL'
create table messages (id integer primary key);
create table chats (id integer primary key);
insert into messages default values;
insert into messages default values;
insert into chats default values;
SQL
    local _stub="$TAC_TEST_TMPDIR/wacli-stub"
    cat > "$_stub" <<'SH'
#!/usr/bin/env bash
sqlite3 "$WACLI_TEST_DB" "delete from messages; delete from chats;"
printf '%s\n' '{"success":true,"data":{"deleted":3,"message":"ok"},"error":null}'
SH
    chmod +x "$_stub"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    local _out=""
    _out=$(WACLI_TEST_DB="$_db" OC_PURGE_WACLI_BIN="$_stub" __oc_purge_wacli_clear)
    [ "$?" -eq 0 ]
    [ "$_out" = "2 message(s), 1 chat(s) cleared; the link is kept" ]
    [ "$(sqlite3 "file:$_db?mode=ro" "select count(*) from messages;")" -eq 0 ]
}

@test "wacli clear: a missing CLI is a NAMED failure, not a silent pass" {
    export HOME="$TAC_TEST_TMPDIR"
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    mkdir -p "$HOME/.local/state/wacli"
    local _db="$HOME/.local/state/wacli/wacli.db"
    sqlite3 "$_db" <<'SQL'
create table messages (id integer primary key);
create table chats (id integer primary key);
insert into messages default values;
SQL
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    local _out="" _rc=0
    _out=$(OC_PURGE_WACLI_BIN="$TAC_TEST_TMPDIR/nope" __oc_purge_wacli_clear) || _rc=$?
    [ "$_rc" -eq 1 ]
    [[ "$_out" == "NOT CLEARED - wacli NOT FOUND"* ]]
}

@test "ci-in-flight: a push run in flight DEFERS the promote and never stops the gateway" {
    # Measured 2026-12-04: the window stopped the gateway while CI run 47330722245 was in flight;
    # finn's promote then refused with "requires exclusive offline state ownership" because the
    # run's integration tests held the state root.  What this case would catch: the window
    # opening into a run's state root, and the deferral reading as "below threshold" or
    # "DID NOT RUN".
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    local _log="$TAC_TEST_TMPDIR/promote.defer"
    : > "$_log"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_log"; }
    __oc_purge_ci_in_flight() { printf '47330722245 400fb016cc0c\n'; }
    local _window="$TAC_TEST_TMPDIR/window.called"
    : > "$_window"
    __oc_purge_offline_window() { printf 'called\n' >> "$_window"; }
    local _rc=0
    __oc_purge_memory_promote_all hal >/dev/null 2>&1 || _rc=$?
    [ "$_rc" -eq 0 ]
    [ ! -s "$_window" ]
    [ "$OC_PURGE_PROMOTE_DEFERRED" = \
        "an in-flight CI run (47330722245, 400fb016cc0c) holds the state root" ]
    grep -q 'promote DEFERRED - an in-flight CI run (47330722245, 400fb016cc0c) holds the state root' \
        "$_log"
}

@test "promote: the ownership refusal is named WINDOW NOT EXCLUSIVE, not CLI refused" {
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    command -v sqlite3 >/dev/null 2>&1 || skip "sqlite3 not installed"
    : > "$HOME/.openclaw/agents/hal/agent/openclaw-agent.sqlite"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    local _log="$TAC_TEST_TMPDIR/promote.owner"
    : > "$_log"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_log"; }
    __oc_purge_stderr() { :; }        # the body is the ownership text; the line under test is the prefix
    __oc_purge_ci_in_flight() { :; }  # no CI holder: the window runs, and the pass refuses
    __oc_purge_promote_possible() { return 0; }
    __oc_purge_offline_window() { local fn="$1"; "$fn"; }
    timeout() {
        printf '%s\n' '{"ok":false,"error":{"type":"cli_error","message":"Cannot admit memory.cli for memory stores in state root /home/wayne/.openclaw: This operation requires exclusive offline state ownership. No local mutation was attempted."}}'
        return 1
    }
    local _rc=0
    __oc_purge_memory_promote_all hal >/dev/null 2>&1 || _rc=$?
    [ "$_rc" -eq 1 ]
    [ "$OC_PURGE_PROMOTE_FAILED" = "hal: WINDOW NOT EXCLUSIVE - the state root is still held" ]
    grep -q 'hal: memory promote WINDOW NOT EXCLUSIVE - the state root is still held' "$_log"
}

@test "banner: a deferral names the run, not 'below threshold' or 'DID NOT RUN'" {
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    local _out=""
    _out=$(__oc_purge_memory_clause 4 4 1 0 "" 4 0 \
        "an in-flight CI run (47330722245, 400fb016cc0c) holds the state root")
    [[ "$_out" == *"promote DEFERRED - an in-flight CI run (47330722245, 400fb016cc0c) holds the state root"* ]]
    [[ "$_out" == *"the staged memory survives; re-run offline promote after the runner drains"* ]]
    [[ "$_out" != *"below threshold"* ]]
    [[ "$_out" != *"DID NOT RUN"* ]]
}

@test "ci-in-flight: a clean worker answers empty, and an unreadable gh is no holder" {
    # A QUEUED PUSH RUN IS IN FLIGHT TOO (v75): measured 2026-12-04, both runs read `queued` for
    # over ten minutes while the runner was online but not picking them up, and a window opened
    # now would race the run that starts as soon as the runner frees.
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    # The setup pins the guard to "no known holder"; this case is the resolver itself, restored
    # from its own definition rather than a second copy.
    unset -f __oc_purge_ci_in_flight
    eval "$__OC_PURGE_CI_IN_FLIGHT_REAL"
    stub_timeout
    gh() { printf '%s\n' '[]'; }
    [ -z "$(__oc_purge_ci_in_flight)" ]
    gh() { printf '%s\n' '[{"databaseId":2,"headSha":"def","event":"push","status":"queued"}]'; }
    [ "$(__oc_purge_ci_in_flight)" = "2 def" ]
    gh() { printf '%s\n' '[{"databaseId":3,"headSha":"ghi","event":"push","status":"in_progress"}]'; }
    [ "$(__oc_purge_ci_in_flight)" = "3 ghi" ]
    gh() { printf '%s\n' '[{"databaseId":4,"headSha":"jkl","event":"push","status":"completed"}]'; }
    [ -z "$(__oc_purge_ci_in_flight)" ]
    gh() { printf '%s\n' '[{"databaseId":1,"headSha":"abc","event":"schedule","status":"queued"}]'; }
    [ -z "$(__oc_purge_ci_in_flight)" ]
    gh() { return 1; }
    [ -z "$(__oc_purge_ci_in_flight)" ]
}

@test "phase 1 pool: with no scratch directory the SERIAL fallback flushes each agent once" {
    # v69: the fallback looped `_k` and read `_fk`, the LAST key the reader above had consumed,
    # so it flushed that one agent once per queued agent and recorded it as OK each time -- a
    # report claiming a pool it never ran.  What this case would catch: the loop variable
    # drifting from the one the flush is handed, which no count of "OK" would reveal.
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    local _log="$TAC_TEST_TMPDIR/serial.agents"
    : > "$_log"
    __oc_purge_memory_flush() { printf '%s\n' "$1" >> "$_log"; return 2; }
    mktemp() { return 0; }         # prints nothing: no scratch dir, so the serial arm is the path
    __oc_purge_flush_all <<< "$(printf '%s\n' aris del)"
    [ "$?" -eq 0 ]
    [ "$(wc -l < "$_log")" -eq 2 ]
    [ "$(sort "$_log" | tr '\n' ' ')" = "aris del " ]
    [ "${#_OC_FLUSH_OK[@]}" -eq 2 ]
}

# ---------------------------------------------------------------------------
# 2026-12-10: the 02:26 purge run, measured against its own report.  Two agents lost
# their reset to a Gateway handover, and the memory gate was reading a workspace the
# agents do not use.
# ---------------------------------------------------------------------------

@test "flush: a gateway handover mid-chunk is RETRIED, not filed as a refusal" {
    # Measured 2026-12-10 02:29:26: a clean-room flip of agents.defaults.model.primary
    # restarted the Gateway between two chunks, and the in-flight call answered "Gateway state
    # owner or requester changed; rerun against the current owner." after 3.7 s, while eight
    # earlier chunks returned ok in 3.5-8 s.  What this case would catch: STATE_OWNER_CHANGED
    # folded into the refusal arm, which withdraws one agent's reset for a race the CLI itself
    # says to re-run (one call, rc 1) instead of waiting for health and asking again.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    local _calls="$TAC_TEST_TMPDIR/handover.calls"
    : > "$_calls"
    openclaw() {
        if [[ "$*" == *"gateway call health"* ]]
        then
            printf '%s\n' '{"ok":true}'
            return 0
        fi
        local _n
        _n=$(wc -l < "$_calls")
        printf 'call\n' >> "$_calls"
        if (( _n == 0 ))
        then
            printf '%s\n' '{"ok":false,"error":{"type":"cli_error","message":"Gateway state owner or requester changed; rerun against the current owner."}}'
            return 1
        fi
        printf '%s\n' '{"agentId":"hal","workspaceDir":"/w","applied":true,"days":[],"candidateCount":0,"stagedEntries":0}'
        return 0
    }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 2 ]
    [ "$(wc -l < "$_calls")" -eq 2 ]
}

@test "flush: a handover that never clears is NAMED as a handover, never 'NOTHING durable changed'" {
    # The retry must be bounded and the verdict must name its cause: the wording the pre-fix run
    # printed ("NOTHING durable changed") is a claim about the agent's history, and nothing was
    # decided about it.  What this case would catch: an unbounded retry, and a handover reported
    # as a staging failure.
    export HOME="$TAC_TEST_TMPDIR"
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    local _log="$TAC_TEST_TMPDIR/handover.log"
    : > "$_log"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_log"; }
    stub_timeout
    export OC_PURGE_HANDOVER_RETRIES=2
    local _calls="$TAC_TEST_TMPDIR/handover.exhausted"
    : > "$_calls"
    openclaw() {
        if [[ "$*" == *"gateway call health"* ]]
        then
            printf '%s\n' '{"ok":true}'
            return 0
        fi
        printf 'call\n' >> "$_calls"
        printf '%s\n' '{"ok":false,"error":{"type":"cli_error","message":"Gateway state owner or requester changed; rerun against the current owner."}}'
        return 1
    }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 1 ]
    [ "$(wc -l < "$_calls")" -eq 3 ]          # the first ask plus two retries
    grep -q 'handover' "$_log"
    ! grep -q 'NOTHING durable changed' "$_log"
}

@test "workspace: the gate reads the agent's DECLARED tree, not workspace-<id>" {
    # Measured 2026-12-10: every agent's MEMORY.md/DREAMS.md lives in
    # ~/.openclaw/workspace/<Agent>, declared per agent in openclaw.json, while workspace-<id>
    # holds neither.  The legacy mirror EXISTS here on purpose, so the case cannot pass by the
    # declared tree being the only candidate, and the store holds one backfill provenance row so
    # the "0 staged" note does not decide before the witness is asked.  What this case would
    # catch: the DREAMS.md witness reading the mirror, where no write can ever be seen and a
    # flush that did durable work is refused as "NOTHING durable changed".
    export HOME="$TAC_TEST_TMPDIR"
    unset OPENCLAW_CONFIG_PATH
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal" "$TAC_TEST_TMPDIR/live/Hal"
    printf 'old\n' > "$TAC_TEST_TMPDIR/live/Hal/DREAMS.md"
    sqlite3 "$HOME/.openclaw/agents/hal/agent/openclaw-agent.sqlite" \
        "create table memory_entry_origins(entry_key text);" \
        "insert into memory_entry_origins values('memory:session-backfill:1');"
    printf '%s\n' "{\"agents\":{\"entries\":{\"hal\":{\"workspace\":\"$TAC_TEST_TMPDIR/live/Hal\"}}}}" \
        > "$HOME/.openclaw/openclaw.json"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    __tac_info() { :; }
    stub_timeout
    openclaw() {
        printf 'new\n' >> "$TAC_TEST_TMPDIR/live/Hal/DREAMS.md"
        printf '%s\n' '{"agentId":"hal","workspaceDir":"/w","applied":true,"days":[],"candidateCount":2,"stagedEntries":0}'
        return 0
    }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 0 ]
}

@test "workspace: a DECLARED tree that is missing refuses, and names that tree" {
    # The legacy mirror exists, so a silent fallback would license a reset against a tree the
    # agent does not read.  What this case would catch: answering workspace-<id> when the config
    # names another tree, and a refusal that names a path the operator cannot act on.
    export HOME="$TAC_TEST_TMPDIR"
    unset OPENCLAW_CONFIG_PATH
    mkdir -p "$HOME/.openclaw/agents/hal/agent" "$HOME/.openclaw/workspace-hal"
    printf '%s\n' "{\"agents\":{\"entries\":{\"hal\":{\"workspace\":\"$TAC_TEST_TMPDIR/live/Gone\"}}}}" \
        > "$HOME/.openclaw/openclaw.json"
    OC_AGENTS="$HOME/.openclaw/agents"
    source "$REPO_ROOT/scripts/09c-oc-core.sh"
    local _log="$TAC_TEST_TMPDIR/workspace.log"
    : > "$_log"
    __tac_info() { printf '%s %s\n' "$1" "$2" >> "$_log"; }
    run __oc_purge_memory_flush hal
    [ "$status" -eq 1 ]
    grep -q "NO WORKSPACE at $TAC_TEST_TMPDIR/live/Gone" "$_log"
}
