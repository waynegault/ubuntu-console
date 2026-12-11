#!/usr/bin/env bats
# ==============================================================================
# Unit — bin/wsl-restart.sh: restart this distro from inside it, WITH the VS Code
# client, so the client comes back on a fresh remote relay.
# ==============================================================================
# WHY THIS EXISTS.  Two measured failures, both of which "worked":
#
#   1. The recipe it replaces (create, /run, /delete) could NEVER delete: /run ran
#      `wsl.exe --shutdown`, which killed the distro hosting the shell that was going
#      to run /delete, so the task was always left registered with its one-time trigger
#      still armed - measured 2026-10-15 on `tac-wsl-restart`: Last Run 01:44:48,
#      Ready, Next Run 23:59:00, i.e. a SECOND unplanned restart ~22 h later.
#   2. A VM restart under a live VS Code client leaves that client re-resolving the
#      SAME dead relay port for EVERY window of that app instance, each connect dying
#      `WebSocket close with status code 1006`; measured, three windows of one app
#      instance all resolved 127.0.0.1:10417 while a fresh app start resolved
#      127.0.0.1:10987 and connected.  A window reload and a new window both reuse the
#      dead port, so only a fresh app process recovers.
#
# The expected values below come from that requirement - close the client, restart,
# wait bounded, relaunch, delete the task on the WINDOWS side - and not from the
# script's current output.
#
# WHAT THE STUB DOES NOT PROVE.  `schtasks` is stubbed, so these cases prove the ARGV
# this script builds and the read-back it performs, NOT what Windows does with them.
# The wrapper's own run (does the client actually come back on a fresh relay?) needs a
# real restart and is therefore verified by hand at the next deliberate one; a unit
# test cannot reach it.
#
# FALSIFICATION.  Case 3 fails against a wrapper that slept with `timeout` (that
# command needs a console and fails in a non-interactive scheduled task, the only
# context this wrapper ever runs in) or that waited unbounded.  Case 6 fails against a
# `--restart` that never reads its registration back and so reports a silent no-op as
# success.  Case 7 fails against one that arms a restart with no client to relaunch.
#
# No env.sh: bin/wsl-restart.sh is a standalone script driven here as a subprocess
# through its documented TAC_WSL_RESTART_* seams, so nothing from the module tree is
# sourced - the same shape as 59-check-swallows-staged.bats.
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export REPO_ROOT
    SCRIPT="$REPO_ROOT/bin/wsl-restart.sh"
    export SCRIPT

    SANDBOX="$(mktemp -d)"
    export SANDBOX
    ARGV_LOG="$SANDBOX/schtasks.argv"
    export ARGV_LOG

    # A stub schtasks: records every argv, and answers /query in one of four modes.
    #   registered -> a registration exists   absent -> "cannot find the file"
    #   broken     -> a failure that is NOT absence (must never read as "absent")
    #   spent      -> registered, Ready, and NO trigger left (a one-shot that already fired)
    # A /delete is REMEMBERED, so the read-back guard can be tested: a stub that keeps
    # answering "registered" after a delete can only make the product look broken.
    DELETED_MARKER="$SANDBOX/deleted"
    export DELETED_MARKER
    STUB="$SANDBOX/schtasks"
    cat > "$STUB" <<'STUB_EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$ARGV_LOG"
case "$*" in
    # A /create REGISTERS.  The arm now clears a leftover before creating (v15), so the stub
    # must model the REAL tool here: without this branch, delete-then-create left it answering
    # "cannot find the file" to the read-back and made a working arm look broken.
    *"/create"*)
        rm -f "$DELETED_MARKER"
        exit 0
        ;;
    *"/delete"*)
        : > "$DELETED_MARKER"
        exit 0
        ;;
    *"/query"*)
        if [[ -f "$DELETED_MARKER" ]]; then
            printf 'ERROR: The system cannot find the file specified.\n' >&2
            exit 1
        fi
        case "${QUERY_MODE:-absent}" in
            registered)
                printf 'TaskName:                             \\tac-wsl-restart\n'
                printf 'Next Run Time:                        15/10/2026 23:59:00\n'
                exit 0
                ;;
            # A ONE-SHOT whose trigger has already FIRED: registered and Ready, but with NO
            # trigger left.  Measured 2026-10-16 after the wrapper failed to reach its own
            # self-delete - `--status` called this spent token ARMED and a watcher stood down.
            spent)
                printf 'TaskName:                             \\tac-wsl-restart\n'
                printf 'Next Run Time:                        N/A\n'
                printf 'Status:                               Ready\n'
                exit 0
                ;;
            broken)
                printf 'ERROR: Access is denied.\n' >&2
                exit 1
                ;;
            *)
                printf 'ERROR: The system cannot find the file specified.\n' >&2
                exit 1
                ;;
        esac
        ;;
esac
exit 0
STUB_EOF
    chmod +x "$STUB"
    export QUERY_MODE=absent

    # The CLI the wrapper relaunches, stubbed so --restart's fail-closed check passes
    # without reaching Wayne's real Windows install.
    CODE_CMD="$SANDBOX/code.cmd"
    : > "$CODE_CMD"
    chmod +x "$CODE_CMD"

    export TAC_WSL_RESTART_SCHTASKS="$STUB"
    export TAC_WSL_RESTART_WRAPPER_UNIX="$SANDBOX/wsl-restart-action.cmd"
    export TAC_WSL_RESTART_WRAPPER_WIN='C:\Users\wayne\wsl-restart-action.cmd'
    export TAC_WSL_RESTART_PROMPT_UNIX="$SANDBOX/wsl-restart-prompt.ps1"
    export TAC_WSL_RESTART_PROMPT_WIN='C:\Users\wayne\wsl-restart-prompt.ps1'
    export TAC_WSL_RESTART_LOG_UNIX="$SANDBOX/wsl-restart-action.log"
    export TAC_WSL_RESTART_CODE_CMD_UNIX="$CODE_CMD"

    # The DISTRO is a per-box fact (v1.5.0): it comes from TAC_WSL_RESTART_DISTRO,
    # then $WSL_DISTRO_NAME, then a literal.  These cases assert the ARGV this script
    # BUILDS, so it is pinned here — an assertion on the distro of whichever box is
    # running the suite is a test that passes on one box and fails on the other. The
    # derivation and the seam have their own case below.
    export TAC_WSL_RESTART_DISTRO=Ubuntu-24.04
}

teardown() {
    [[ -n "${SANDBOX:-}" ]] && rm -rf "$SANDBOX"
}

# Falsification: fails before v9, which captured nothing and relaunched ONLY the configured
# folder - so every other window the restart had closed stayed closed (Wayne, 2026-10-15).
@test "wsl-restart: the capture records every open window, and step 4 loops them" {
    local _storage="$SANDBOX/storage.json" _out="$SANDBOX/windows.txt"
    # The spacing is the REAL file's (`"folder": "…"`, a space after the colon).  My first
    # fixture omitted it, so this case validated a pattern that captured NOTHING in production -
    # measured 2026-10-16 05:39: "capture: 0 open window(s)" then the fallback to one folder.
    cat > "$_storage" <<'JSON'
{"windowsState":{"openedWindows":[
 {"folder": "vscode-remote://wsl%2Bubuntu-24.04/home/wayne/github-wsl/ubuntu-console"},
 {"folder": "vscode-remote://wsl%2Bubuntu-24.04/home/wayne/investigator"},
 {"folder": "vscode-remote://wslbubuntu-24.04/home/wayne/investigator"},
 {"folder": "vscode-remote://wsl%2Bubuntu-24.04/c%3A/Users/wayne/GitHub/Python/Projects/quicken_prices"},
 {"folder": "vscode-remote://wsl%2Bubuntu-24.04/home/wayne/github-wsl/ubuntu-console"}]}}
JSON

    run env TAC_WSL_RESTART_STORAGE_UNIX="$_storage" \
            TAC_WSL_RESTART_WINDOWS_TXT_UNIX="$_out" \
            "$SCRIPT" --capture-windows
    [ "$status" -eq 0 ]
    # FIVE entries, THREE distinct URIs: a window listed twice is reopened once, not twice; the
    # third entry is an authority a PREVIOUS corrupt fire wrote back, which must REPAIR to the same
    # URI as the second rather than add a line; and the fourth is a WINDOWS folder the client
    # serialised as a WSL remote, which must come back as a LOCAL window.
    [ "$(wc -l < "$_out")" -eq 3 ]
    grep -q 'investigator' "$_out"

    # v13: the list step 4 hands to the client through `call` must carry the DECODED authority.
    # `call` adds a second percent pass that turns `%2B` into `B` (measured 2026-10-17 in a scratch
    # .cmd: the fixture's own `wsl%2Bubuntu-24.04` reached the callee as `wslBubuntu-24.04`, which is
    # the client's refusal verbatim - "Invalid remote authority: wslBubuntu-24.04" - and every
    # resurrected window came up disconnected).  A bare `%` surviving into this file is the defect,
    # so this asserts the decoded form AND the absence of any `%` at all; the pre-v13 code emitted
    # `%2B` and the old assertions here (a line count and `grep investigator`) PASSED on it, which is
    # exactly why they could not disagree.  The stored `wslbubuntu` entry must be repaired too.
    grep -q '^folder-uri|vscode-remote://wsl+ubuntu-24.04/home/wayne/github-wsl/ubuntu-console$' "$_out"
    grep -q '^folder-uri|vscode-remote://wsl+ubuntu-24.04/home/wayne/investigator$' "$_out"
    ! grep -q '%' "$_out"
    ! grep -q 'wslbubuntu' "$_out"

    # v14: ONLY a WSL folder is reopened as a WSL REMOTE window.  Wayne's ruling, 2026-10-17,
    # verbatim: "ensure that only wsl repos are opened in wsl remote in vs code. eg quicken prices
    # should not be opened in wsl mode."  The client serialises a Windows folder opened from the
    # distro side as `vscode-remote://wsl+<distro>/<drive>:/...` - a WSL authority wrapping a Windows
    # drive path - and step 4 then relaunched it as a WSL remote window pointing at a path that
    # cannot exist in the distro.  Pre-v14 the fixture's `c%3A` line came back as a WSL remote URI,
    # which is what this pair now rejects.
    grep -q '^folder-uri|file:///c:/Users/wayne/GitHub/Python/Projects/quicken_prices$' "$_out"
    ! grep -qE '^folder-uri\|vscode-remote://[^/]*/c:/' "$_out"

    # Step 4 loops that list, and the configured folder stays as the FALLBACK.
    run "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *'--folder-uri'* ]]
    [[ "$output" == *'for /f'* ]]
    [[ "$output" == *'--remote wsl+Ubuntu-24.04'* ]]

    # v12: BOTH relaunch invocations go through `call`.  A .cmd invoked from a .cmd WITHOUT
    # `call` does not return to its caller, so the wrapper would never reach its tail - and the
    # tail is where the one-shot's self-delete lives.  Measured 2026-10-16: ZERO `done` lines
    # across 16 fires, the log ending at the relaunch echoes.  A unit case cannot prove cmd.exe
    # behaviour, so this pins the MECHANISM, as the operator gate's stdout case does.
    [ "$(printf '%s\n' "$output" | grep -c 'call "%CODE_CMD%"')" -eq 2 ]
    ! printf '%s\n' "$output" | grep -qE '^[[:space:]]*"%CODE_CMD%"'
}

# Falsification: both halves fail against v1.4.x, where DISTRO was the bare literal
# "Ubuntu-24.04".  Measured 2026-10-30: this repo runs on an x86 box (Ubuntu-24.04) and
# an arm64 box (Ubuntu-26.04) sharing one remote, so on the arm64 box every generated
# `wsl.exe -d Ubuntu-24.04` line named a distro that does not exist — the wrapper armed,
# reported success, and the restart could not happen.
@test "wsl-restart: the distro is resolved per box, not baked in" {
    # (a) the seam wins over everything
    run env TAC_WSL_RESTART_DISTRO=Ubuntu-99.04 WSL_DISTRO_NAME=Ubuntu-88.04 \
        "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *'--remote wsl+Ubuntu-99.04'* ]]
    [[ "$output" != *'Ubuntu-88.04'* ]]

    # (b) with no seam, WSL's own answer is the distro it must restart
    run env -u TAC_WSL_RESTART_DISTRO WSL_DISTRO_NAME=Ubuntu-88.04 "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *'--remote wsl+Ubuntu-88.04'* ]]
    [[ "$output" != *'Ubuntu-24.04'* ]]
}

# The line number of the FIRST line matching a pattern, or 0 when there is none.
# awk rather than grep: it always exits 0, so a miss cannot abort the case under
# bats' errexit and be misread as a pass.
_line_of() {
    printf '%s\n' "$1" | awk -v pat="$2" 'index($0, pat) { print NR; exit }'
}

@test "wsl-restart: the wrapper runs its steps in order" {
    run "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]

    close_n=$(_line_of "$output" 'taskkill /im Code.exe')
    # v16: the gateway is QUIESCED between closing the client and tearing the VM down.  A
    # gateway killed by --shutdown is killed MID-DRAIN, and the next start is then REFUSED
    # ("state … is undergoing offline maintenance") — measured 2026-10-17 at 12:41, where the
    # retry cost ~8 minutes, and at 10:48, where it cost three attempts and ~13.  Removing
    # the step, or moving it after the shutdown, fails here.
    quiesce_n=$(_line_of "$output" 'gateway-quiesce.sh')
    shutdown_n=$(_line_of "$output" 'wsl.exe --shutdown')
    wait_n=$(_line_of "$output" ':wait_distro')
    # v17: and it is STARTED again once the VM answers.  Stopping alone leaves a gateway that
    # was already down (failed start, update window, hand stop) down — `enabled` is not
    # `running`.  Before the relaunch, so the client comes back to a serving gateway; after
    # the shutdown, because a start aimed at a torn-down distro starts nothing.
    gw_start_n=$(_line_of "$output" 'gateway-quiesce.sh --ensure-running')
    relaunch_n=$(_line_of "$output" '--remote wsl+Ubuntu-24.04')
    delete_n=$(_line_of "$output" 'schtasks.exe /delete /f /tn tac-wsl-restart')

    # Every step present, so a later comparison cannot pass on a missing step.
    [ "$close_n" -gt 0 ]
    [ "$quiesce_n" -gt 0 ]
    [ "$shutdown_n" -gt 0 ]
    [ "$wait_n" -gt 0 ]
    [ "$gw_start_n" -gt 0 ]
    [ "$relaunch_n" -gt 0 ]
    [ "$delete_n" -gt 0 ]

    [ "$close_n" -lt "$quiesce_n" ]
    [ "$quiesce_n" -lt "$shutdown_n" ]
    [ "$shutdown_n" -lt "$wait_n" ]
    [ "$wait_n" -lt "$gw_start_n" ]
    [ "$gw_start_n" -lt "$relaunch_n" ]
    [ "$relaunch_n" -lt "$delete_n" ]
}

@test "gateway-quiesce --ensure-running STARTS a gateway that was down, and no-ops when it is up" {
    # Catches the helper the restart shipped with before v2: it could only STOP, so a gateway
    # that was already down before the restart (failed start, update window, hand stop) stayed
    # down, because nothing but the boot ever started it.  Also catches `restart` used instead
    # of `start` (it would stack a second stop on a unit still cold-starting) and a single
    # attempt that gives up before the user manager answers.
    local stub="$BATS_TEST_TMPDIR/bin" helper="$REPO_ROOT/bin/gateway-quiesce.sh"
    # The helper's settle window (5s) and retry pacing (3s) are knobs since v5. This case
    # asserts the VERDICT — that `start` is issued and verified, and that a second call is a
    # no-op — so the waits carry no information; measured 2026-11-05 at 9.0s wall against
    # 0.5s of CPU. The loop is still bounded by TAC_QUIESCE_BOUND_S and exits on the first
    # verified start, so zeroing these does not spin.
    export TAC_QUIESCE_SETTLE_S=0 TAC_QUIESCE_RETRY_S=0
    mkdir -p "$stub"
    cat > "$stub/systemctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
case "$*" in
    *is-active*)
        # A successful start makes the unit ACTIVE: `--ensure-running` verifies after a
        # settle window (v4), because `systemctl start` reports the JOB, not the unit.
        # Without this the stub models a start that never brings anything up - which is
        # the failure that verification exists to catch, not a passing case.
        if [ "${STUB_ACTIVE:-0}" = "1" ] || [ -f "${STUB_LOG}.started" ]; then exit 0; fi
        exit 3 ;;
    *start*)
        if [ "${STUB_START_FAIL:-0}" = "1" ]; then exit 1; fi
        : > "${STUB_LOG}.started"
        exit 0 ;;
esac
exit 0
STUB
    chmod +x "$stub/systemctl"
    export PATH="$stub:$PATH"
    export STUB_LOG="$BATS_TEST_TMPDIR/systemctl.log"
    export TAC_QUIESCE_BOUND_S=2

    # (1) DOWN before the restart: it must be STARTED — never restarted, never stopped.
    export STUB_ACTIVE=0
    rm -f "$STUB_LOG.started"
    : > "$STUB_LOG"
    run bash "$helper" --ensure-running
    [ "$status" -eq 0 ]
    [[ "$output" == *"is NOT running"* ]] || { echo "a stopped gateway must be reported as started (got '$output')"; return 1; }
    grep -q '^--user start openclaw-gateway.service$' "$STUB_LOG" \
        || { echo "the helper must call systemctl start (log: $(tr '\n' ';' < "$STUB_LOG"))"; return 1; }
    ! grep -q 'restart' "$STUB_LOG" || { echo "start, never restart — a restart stacks a second stop"; return 1; }
    ! grep -q 'stop' "$STUB_LOG" || { echo "the up half must never stop the unit"; return 1; }

    # (2) UP already: a no-op, so it cannot bounce a healthy or still-starting gateway.
    export STUB_ACTIVE=1
    rm -f "$STUB_LOG.started"
    : > "$STUB_LOG"
    run bash "$helper" --ensure-running
    [ "$status" -eq 0 ]
    [[ "$output" == *"already running"* ]] || { echo "a running gateway must be a no-op (got '$output')"; return 1; }
    ! grep -qE '^--user (start|restart|stop)' "$STUB_LOG" || { echo "no start/stop against a running gateway"; return 1; }

    # (3) The start is REFUSED: bounded, and reported rather than claimed as success.
    export STUB_ACTIVE=0 STUB_START_FAIL=1
    : > "$STUB_LOG"
    run bash "$helper" --ensure-running
    [ "$status" -eq 1 ]
    [[ "$output" == *"could not start"* ]] || { echo "a refused start must be reported (got '$output')"; return 1; }
}

@test "wsl-restart: the wrapper is CRLF throughout (cmd.exe parses LF-only .cmd badly)" {
    run "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]

    # Every non-empty line must END with CR: a LF-only goto/label file is the failure
    # mode this pins.
    local lines crlf
    lines=$(printf '%s\n' "$output" | awk 'length($0) > 0 { n++ } END { print n+0 }')
    crlf=$(printf '%s\n' "$output" | awk 'length($0) > 0 && substr($0, length($0)) == "\r" { n++ } END { print n+0 }')
    [ "$lines" -gt 0 ]
    [ "$lines" -eq "$crlf" ]
}

@test "wsl-restart: the wrapper's waits are ping-based and the distro wait is bounded" {
    run "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]

    # `timeout` needs a console and fails inside a scheduled task; ping does not.
    ! printf '%s\n' "$output" | grep -q 'timeout /t'
    printf '%s\n' "$output" | grep -q 'ping -n'
    # Bounded: the retry counter is compared against a limit, so exhaustion aborts
    # rather than looping forever.
    printf '%s\n' "$output" | grep -qE 'if %TRIES% GEQ [0-9]+ goto'
}

@test "wsl-restart: --dry-run arms nothing" {
    run "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]

    [ ! -e "$ARGV_LOG" ]
    [ ! -e "$TAC_WSL_RESTART_WRAPPER_UNIX" ]
}

@test "wsl-restart: --force without --reason is refused, and arms nothing" {
    # A forced restart cuts the automatic gates, so it must never be anonymous.  Fails
    # against a version that treats --force as a bare boolean.
    run "$SCRIPT" --restart --delay 2 --force 2>&1
    [ "$status" -eq 2 ]
    printf '%s\n' "$output" | grep -q -- '--force requires --reason'
    [ ! -e "$ARGV_LOG" ]
    [ ! -e "$TAC_WSL_RESTART_WRAPPER_UNIX" ]
}

@test "wsl-restart: --reason without --force is refused (a reason alone changes nothing)" {
    # The pair is the switch: a reason on a normal restart would be recorded but the
    # gates would still run, which is a silent misunderstanding of the flag.
    run "$SCRIPT" --restart --delay 2 --reason "probe" 2>&1
    [ "$status" -eq 2 ]
    [ ! -e "$ARGV_LOG" ]
}

@test "wsl-restart: --force --reason bypasses the two automatic gates and logs the reason" {
    # Fails against a wrapper that renders the FORCE comment but still runs --precheck
    # or the fleet drain, and against one that drops the operator gate or the teardown.
    run "$SCRIPT" --dry-run --force --reason "wedged GPU probe" 2>&1
    [ "$status" -eq 0 ]

    printf '%s\n' "$output" | grep -qF 'FORCE restart - gates BYPASSED - reason: wedged GPU probe'
    printf '%s\n' "$output" | grep -q 'set FORCE=1'
    ! printf '%s\n' "$output" | grep -q -- '--precheck'
    ! printf '%s\n' "$output" | grep -q -- '--drain'
    # The human-facing and destructive halves are unchanged.
    printf '%s\n' "$output" | grep -q '^:operator_cancel'
    printf '%s\n' "$output" | grep -q 'wsl.exe --shutdown'
}

@test "wsl-restart: a normal --dry-run keeps both automatic gates and no FORCE flag" {
    run "$SCRIPT" --dry-run 2>&1
    [ "$status" -eq 0 ]

    printf '%s\n' "$output" | grep -q -- '--precheck'
    printf '%s\n' "$output" | grep -q -- '--drain'
    ! printf '%s\n' "$output" | grep -q 'set FORCE=1'
}

@test "wsl-restart: --force is refused on a scheduled mode (the reason would be forgotten)" {
    run "$SCRIPT" --schedule 23:59 --force --reason "probe" 2>&1
    [ "$status" -eq 2 ]
    printf '%s\n' "$output" | grep -q -- 'apply to --restart'
    [ ! -e "$ARGV_LOG" ]
}

@test "wsl-restart: --restart builds one /create with the task, a one-shot near-future trigger and the Windows wrapper" {
    export QUERY_MODE=registered
    run "$SCRIPT" --restart --delay 2 2>&1
    [ "$status" -eq 0 ]

    # Exactly one /create: a duplicated flag in a generated argv is its own failure mode.
    [ "$(awk '/\/create/ { n++ } END { print n+0 }' "$ARGV_LOG")" -eq 1 ]
    grep -q '/tn tac-wsl-restart' "$ARGV_LOG"
    grep -q '/sc once' "$ARGV_LOG"
    grep -qF '/tr C:\Users\wayne\wsl-restart-action.cmd' "$ARGV_LOG"
    grep -qE '/sd [0-3][0-9]/[0-1][0-9]/20[0-9][0-9]' "$ARGV_LOG"

    # /st must match the script's own clock arithmetic, allowing for a minute boundary
    # between its run and this check - not a fixed literal, which would be a
    # change-detector.
    local st expected
    st=$(awk '{ for (i = 1; i < NF; i++) if ($i == "/st") print $(i+1) }' "$ARGV_LOG")
    expected=$(for d in 1 2 3; do date -d "+$d minutes" +%H:%M; done)
    [[ "$expected" == *"$st"* ]]

    # And the wrapper must actually have reached disk.
    [ -f "$TAC_WSL_RESTART_WRAPPER_UNIX" ]
}

@test "wsl-restart: --restart FAILS when the registration cannot be read back" {
    # The read-back is the guard against reporting a silent no-op as success: /create
    # "succeeds" (the stub exits 0) but no registration can then be read.
    export QUERY_MODE=absent
    run "$SCRIPT" --restart --delay 2 2>&1
    [ "$status" -ne 0 ]
    [[ "$output" == *"no registration can be read back"* ]]
}

@test "wsl-restart: --restart fails closed with no client to relaunch, and arms nothing" {
    export QUERY_MODE=registered
    export TAC_WSL_RESTART_CODE_CMD_UNIX="$SANDBOX/absent-code.cmd"
    run "$SCRIPT" --restart --delay 2 2>&1
    [ "$status" -ne 0 ]
    [[ "$output" == *"VS Code CLI not found"* ]]
    # The restart must NOT have been armed: arming without a relaunch leaves the box
    # restarted and the client dead.
    [ "$(awk '/\/create/ { n++ } END { print n+0 }' "$ARGV_LOG" 2>/dev/null || echo 0)" -eq 0 ]
    [ ! -e "$TAC_WSL_RESTART_WRAPPER_UNIX" ]
}

@test "wsl-restart: --delay 0 is refused (a past trigger is not a restart)" {
    run "$SCRIPT" --restart --delay 0 2>&1
    [ "$status" -eq 2 ]
    [[ "$output" == *"--delay must be"* ]]
    [ ! -e "$ARGV_LOG" ]
}

@test "wsl-restart: --status exit contract - 0 nothing armed, 1 armed, 2 unreadable" {
    export QUERY_MODE=absent
    run "$SCRIPT" --status 2>&1
    [ "$status" -eq 0 ]
    [[ "$output" == *"not registered"* ]]

    export QUERY_MODE=registered
    run "$SCRIPT" --status 2>&1
    [ "$status" -eq 1 ]
    [[ "$output" == *"ARMED"* ]]

    # v12: REGISTERED is not the same as ARMED.  A one-shot whose trigger has already FIRED keeps
    # its registration - `Next Run Time: N/A`, `Status: Ready` - but can never fire again.  Measured
    # 2026-10-16: the wrapper failed to reach its self-delete, the token sat there, and this command
    # called it ARMED, which stood a watcher down mid-task.  It must read as NOT armed.
    export QUERY_MODE=spent
    run "$SCRIPT" --status 2>&1
    [ "$status" -eq 0 ]
    [[ "$output" == *"SPENT"* ]]
    [[ "$output" != *"ARMED - a restart is pending"* ]]

    # Unreadable is NOT absence: it must not read as the safe state.
    export QUERY_MODE=broken
    run "$SCRIPT" --status 2>&1
    [ "$status" -eq 2 ]
    [[ "$output" == *"state unknown"* ]]
}

@test "wsl-restart: the chunk gate runs BEFORE anything destructive" {
    # A restart must not cut a running row in half, so the gate has to come first -
    # and a skipped restart must leave the distro AND the client untouched.
    run "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]

    gate_n=$(_line_of "$output" '--precheck')
    skip_n=$(_line_of "$output" 'restart SKIPPED')
    close_n=$(_line_of "$output" 'taskkill /im Code.exe')
    shutdown_n=$(_line_of "$output" 'wsl.exe --shutdown')

    [ "$gate_n" -gt 0 ]
    [ "$skip_n" -gt 0 ]
    [ "$gate_n" -lt "$close_n" ]
    [ "$skip_n" -lt "$close_n" ]
    [ "$gate_n" -lt "$shutdown_n" ]
    # The gate must not fall through to a shutdown on its own: the skip jumps past
    # every destructive step.
    [ "$skip_n" -lt "$shutdown_n" ]
}

@test "wsl-restart: --precheck is 0 clear, 1 when a chunk matches, 2 when the check fails" {
    # Clear: a pattern that matches nothing is the safe answer.
    run env TAC_WSL_RESTART_CHUNK_PATTERN='zzz[-]no-such-process' "$SCRIPT" --precheck 2>&1
    [ "$status" -eq 0 ]
    [[ "$output" == *"CLEAR"* ]]

    # Busy: a real process this harness owns, matched by the same pgrep the product uses.
    sleep 30 &
    local _sleeper=$!
    run env TAC_WSL_RESTART_CHUNK_PATTERN='slee[p] 30' "$SCRIPT" --precheck 2>&1
    kill "$_sleeper" 2>/dev/null
    [ "$status" -eq 1 ]
    [[ "$output" == *"BUSY"* ]]
    [[ "$output" == *"$_sleeper"* ]]

    # Unreadable: pgrep fails on a malformed pattern, and an unreadable process
    # table must NEVER read as "clear".
    run env TAC_WSL_RESTART_CHUNK_PATTERN='[unclosed' "$SCRIPT" --precheck 2>&1
    [ "$status" -eq 2 ]
    [[ "$output" == *"UNKNOWN"* ]]
}

@test "wsl-restart: --schedule daily registers a DAILY task whose wrapper keeps its own registration" {
    export QUERY_MODE=registered
    export TAC_WSL_RESTART_DAILY_WRAPPER_UNIX="$SANDBOX/daily.cmd"
    run "$SCRIPT" --schedule daily 03:30 2>&1
    [ "$status" -eq 0 ]

    [ "$(awk '/\/create/ { n++ } END { print n+0 }' "$ARGV_LOG")" -eq 1 ]
    grep -q '/sc daily' "$ARGV_LOG"
    grep -q '/st 03:30' "$ARGV_LOG"
    grep -qF '/tr C:\Users\wayne\wsl-restart-daily.cmd' "$ARGV_LOG"

    # The whole point of a schedule: it must not delete itself on the first run.
    [ -f "$TAC_WSL_RESTART_DAILY_WRAPPER_UNIX" ]
    ! grep -q 'schtasks.exe /delete' "$TAC_WSL_RESTART_DAILY_WRAPPER_UNIX"
    grep -q 'registration KEPT' "$TAC_WSL_RESTART_DAILY_WRAPPER_UNIX"

    # ...while the one-shot wrapper still does delete itself.
    run "$SCRIPT" --dry-run
    [[ "$output" == *'schtasks.exe /delete /f /tn tac-wsl-restart'* ]]
}

@test "wsl-restart: a bare --schedule HH:MM arms a ONE-SHOT at that clock time" {
    export QUERY_MODE=registered
    run "$SCRIPT" --schedule 23:45 2>&1
    [ "$status" -eq 0 ]

    [ "$(awk '/\/create/ { n++ } END { print n+0 }' "$ARGV_LOG")" -eq 1 ]
    grep -q '/sc once' "$ARGV_LOG"
    grep -q '/st 23:45' "$ARGV_LOG"
    # A bare time must NOT take the daily form: substituting a DAILY task for the
    # one-shot is the production miss this case exists to catch (2026-10-16 - the
    # evening campaign never fired because `--schedule 22:57` armed `/sc daily`).
    ! grep -q '/sc daily' "$ARGV_LOG"
    grep -qF '/tr C:\Users\wayne\wsl-restart-action.cmd' "$ARGV_LOG"

    # /sd is TODAY when the clock time is still ahead, else TOMORROW - computed here from
    # the requirement, not read off the script's own output.
    local sd want
    sd=$(awk '{ for (i = 1; i < NF; i++) if ($i == "/sd") print $(i+1) }' "$ARGV_LOG")
    if [[ "$(date +%H:%M)" < "23:45" ]]; then want=$(date +%d/%m/%Y); else want=$(date -d '+1 day' +%d/%m/%Y); fi
    [ "$sd" = "$want" ]

    # The ONE-SHOT wrapper is written and deletes its own registration; the recurring
    # form keeps it.  Both halves, so the two modes cannot be confused for each other.
    [ -f "$TAC_WSL_RESTART_WRAPPER_UNIX" ]
    grep -q 'schtasks.exe /delete /f /tn tac-wsl-restart' "$TAC_WSL_RESTART_WRAPPER_UNIX"
    ! grep -q 'registration KEPT' "$TAC_WSL_RESTART_WRAPPER_UNIX"
}

@test "wsl-restart: --schedule refuses a time that is not 24h HH:MM, and arms nothing" {
    run "$SCRIPT" --schedule 25:00 2>&1
    [ "$status" -eq 2 ]
    [[ "$output" == *"--schedule needs a 24h HH:MM"* ]]
    [ ! -e "$ARGV_LOG" ]

    run "$SCRIPT" --schedule lunchtime 2>&1
    [ "$status" -eq 2 ]

    # Daily is only a MODE: with no time it is still an error, not a silent no-op.
    run "$SCRIPT" --schedule daily 2>&1
    [ "$status" -eq 2 ]
    [[ "$output" == *"--schedule needs a 24h HH:MM"* ]]
}

@test "wsl-restart: --unschedule removes the registration, and says so when there is none" {
    export QUERY_MODE=registered
    run "$SCRIPT" --unschedule 2>&1
    [ "$status" -eq 0 ]
    grep -q '/delete' "$ARGV_LOG"
    [[ "$output" == *"removed"* ]]

    # And with nothing registered it is a no-op, not an error.
    export QUERY_MODE=absent
    run "$SCRIPT" --unschedule 2>&1
    [ "$status" -eq 0 ]
    [[ "$output" == *"nothing to remove"* ]]
}

@test "wsl-restart: the OPERATOR GATE asks BEFORE anything is closed, and ships with the wrapper" {
    run "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]

    prompt_n=$(_line_of "$output" 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%PROMPT%"')
    close_n=$(_line_of "$output" 'taskkill /im Code.exe')
    [ "$prompt_n" -gt 0 ]
    # ITS WHOLE POINT: the ask happens while the session is still open.  A prompt
    # after the close would be asking about a window it had already taken away.
    [ "$prompt_n" -lt "$close_n" ]
    # Exit 3 is the ONLY cancel.  A missing prompt, a crash, an OK and the popup's own
    # expiry all fall through to the restart - that is what keeps the schedule the
    # default and the cancel the exception.
    printf '%s\n' "$output" | grep -q 'if errorlevel 3 goto operator_cancel'
    printf '%s\n' "$output" | grep -q 'if not exist "%PROMPT%"'

    # ...and the gate's script must reach disk, or the wrapper calls nothing.
    export QUERY_MODE=registered
    run "$SCRIPT" --restart --delay 2 2>&1
    [ "$status" -eq 0 ]
    [ -f "$TAC_WSL_RESTART_PROMPT_UNIX" ]
    grep -q 'Popup(' "$TAC_WSL_RESTART_PROMPT_UNIX"
    # The cancel code is NAMED, never a bare literal - the wrapper tests it with
    # `if errorlevel 3`, so the value and the test have to agree.
    grep -q 'CancelCode = 3' "$TAC_WSL_RESTART_PROMPT_UNIX"
    grep -q 'exit \$CancelCode' "$TAC_WSL_RESTART_PROMPT_UNIX"

    # ...and its own lines go to STDOUT, never into the wrapper's log.  MEASURED on the
    # first live fire (12:25 BST): the gate RAN - the wrapper logged "operator gate
    # clear - proceeding" - but every line the gate itself wrote was LOST, because the
    # wrapper holds its log open for the whole run and Add-Content raised
    # GetContentWriterIOError.  The wrapper already appends the gate's stdout to that
    # same log, so stdout is both lock-free and where a reader looks.  A unit case
    # cannot observe a runtime file lock; it can pin the mechanism that avoids it.
    ! grep -q 'Add-Content' "$TAC_WSL_RESTART_PROMPT_UNIX"
    grep -q 'Write-Output "\[\$stamp\] operator gate: \$m"' "$TAC_WSL_RESTART_PROMPT_UNIX"
    run "$SCRIPT" --dry-run
    [[ "$output" == *'-File "%PROMPT%" >> "%LOG%" 2>&1'* ]]
}

@test "wsl-restart: a CANCELLED restart SKIPS the self-delete and re-arms instead" {
    run "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]

    cancel_n=$(_line_of "$output" ':operator_cancel')
    final_n=$(_line_of "$output" ':final')
    delete_n=$(_line_of "$output" 'schtasks.exe /delete /f /tn tac-wsl-restart')
    finished_n=$(_line_of "$output" ':finished')
    [ "$cancel_n" -gt 0 ]
    [ "$final_n" -gt "$cancel_n" ]
    # The cancel branch jumps PAST the delete: the gate has just re-armed the very
    # registration that delete would remove, so deleting here would cancel the retry.
    [ "$finished_n" -gt "$delete_n" ]
    printf '%s\n' "$output" | awk -v a="$cancel_n" -v b="$finished_n" 'NR>a && NR<b' \
        | grep -q 'goto finished'

    # The re-arm itself is the prompt's job, with a real future minute and the SAME
    # task name - otherwise the retry would never fire.
    export QUERY_MODE=registered
    run "$SCRIPT" --restart --delay 2 2>&1
    grep -q 'AddMinutes($RetryMinutes)' "$TAC_WSL_RESTART_PROMPT_UNIX"
    grep -q '/create /f /tn $TaskName' "$TAC_WSL_RESTART_PROMPT_UNIX"
    grep -q '/sc once' "$TAC_WSL_RESTART_PROMPT_UNIX"
}

@test "wsl-restart: the gate's shipped defaults - a 10s ask, 120s idle, 20min retry" {
    export QUERY_MODE=registered
    run "$SCRIPT" --restart --delay 2 2>&1
    [ "$status" -eq 0 ]
    grep -q '\$TimeoutSeconds = 10' "$TAC_WSL_RESTART_PROMPT_UNIX"
    grep -q '\$IdleSeconds = 120' "$TAC_WSL_RESTART_PROMPT_UNIX"
    grep -q '\$RetryMinutes = 20' "$TAC_WSL_RESTART_PROMPT_UNIX"
    # The expiry resolves to the RESTART: only an explicit Cancel (2) stops it.
    grep -q 'if ($answer -ne 2)' "$TAC_WSL_RESTART_PROMPT_UNIX"
    # "Obviously in use" needs BOTH a client and recent input, and the input probe
    # failing must still ASK rather than skip the ask.
    grep -q 'Get-Process -Name Code' "$TAC_WSL_RESTART_PROMPT_UNIX"
    grep -q 'GetLastInputInfo' "$TAC_WSL_RESTART_PROMPT_UNIX"
    grep -q 'asking anyway' "$TAC_WSL_RESTART_PROMPT_UNIX"
}

@test "wsl-restart: the vacuum runs in the CLOSED window, and never gates the restart" {
    run "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]

    up_n=$(_line_of "$output" ':distro_up')
    vac_n=$(_line_of "$output" 'vscode-state-compact.sh')
    relaunch_n=$(_line_of "$output" '--remote wsl+Ubuntu-24.04')
    close_n=$(_line_of "$output" 'taskkill /im Code.exe')
    [ "$close_n" -gt 0 ]
    [ "$up_n" -gt 0 ]
    [ "$vac_n" -gt 0 ]
    [ "$relaunch_n" -gt 0 ]

    # THE WHOLE POINT: the client is killed in step 1 and relaunched in step 4, so the
    # compaction has to sit between the distro answering and that relaunch - the only
    # window in which nothing holds those state DBs open.  A line either side of it is
    # a VACUUM against a live DB, which SQLite refuses.
    [ "$vac_n" -gt "$close_n" ]
    [ "$vac_n" -gt "$up_n" ]
    [ "$vac_n" -lt "$relaunch_n" ]

    # ...and it must NOT be branched on: an `if errorlevel`/`goto` on its result would let
    # a refusal (locked DB, missing helper) stop the restart, the opposite of the contract.
    ! printf '%s\n' "$output" | grep -qE 'if errorlevel [0-9]+ goto[^\r]*compact'
}

@test "wsl-restart: the compaction helper runs the tool's vacuum mode, and is fail-soft" {
    # The helper owns the flags, so the wrapper's line stays one call.  Drive its own seam
    # with a stub interpreter that records the argv it was handed.
    local stub="$SANDBOX/stub-py" argv="$SANDBOX/stub.argv"
    cat > "$stub" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" > "$ARGV_OUT"
EOS
    chmod +x "$stub"
    # The helper refuses BEFORE the interpreter when the tool is absent (its own
    # fail-soft path), so the tool must exist for this arm to reach the argv.
    printf '#!/usr/bin/env bash\nexit 0\n' > "$SANDBOX/tool.py"
    run env ARGV_OUT="$argv" TAC_COMPACT_TOOL="$SANDBOX/tool.py" TAC_PYTHON="$stub" \
        bash "$REPO_ROOT/bin/vscode-state-compact.sh"
    [ "$status" -eq 0 ]
    grep -q -- '/tool.py --vacuum --apply' "$argv"

    # A MISSING tool is reported and still exits 0: the restart is the job, so a broken
    # compaction can never fail the wrapper that called it.
    run env TAC_COMPACT_TOOL="$SANDBOX/absent-tool.py" bash "$REPO_ROOT/bin/vscode-state-compact.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"nothing compacted"* ]]
}

# end of file

@test "wsl-restart: the FLEET gate runs after the chunk gate and BEFORE anything destructive" {
    # Wayne, 2026-10-18: a restart must not cut a live agent turn without giving it
    # the chance to reach a safe place.  The fleet gate asks the gateway (its own
    # activeWork accounting) and drains for a bounded window; still busy at the
    # bound means SKIP.  Order is load-bearing: the chunk gate first (a live row is
    # unrecoverable), then the fleet, then everything that closes or kills.
    run "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]

    chunk_n=$(_line_of "$output" '--precheck')
    fleet_n=$(_line_of "$output" 'fleet-quiesce.sh --drain')
    fleet_skip_n=$(_line_of "$output" 'fleet gate BUSY - restart SKIPPED')
    close_n=$(_line_of "$output" 'taskkill /im Code.exe')
    shutdown_n=$(_line_of "$output" 'wsl.exe --shutdown')

    [ "$chunk_n" -gt 0 ]
    [ "$fleet_n" -gt 0 ]
    [ "$fleet_skip_n" -gt 0 ]
    [ "$chunk_n" -lt "$fleet_n" ]
    [ "$fleet_n" -lt "$close_n" ]
    [ "$fleet_n" -lt "$shutdown_n" ]
    # Skipping must jump PAST every destructive step, not fall through to them.
    [ "$fleet_skip_n" -lt "$close_n" ]
    [ "$fleet_skip_n" -lt "$shutdown_n" ]
}

@test "wsl-restart: the fleet gate fails CLOSED - an unanswerable gate skips the restart" {
    # exit 2 from the gate is "could not tell", and a fleet that cannot be read must
    # never license a reset.  The wrapper routes 2 to its own skip label before 1.
    run "$SCRIPT" --dry-run
    [ "$status" -eq 0 ]

    unknown_n=$(_line_of "$output" 'fleet gate could not answer - restart SKIPPED')
    close_n=$(_line_of "$output" 'taskkill /im Code.exe')
    [ "$unknown_n" -gt 0 ]
    [ "$unknown_n" -lt "$close_n" ]
    # And the route is wired: errorlevel 2 is tested before errorlevel 1.
    two_n=$(_line_of "$output" 'if errorlevel 2 goto fleet_unknown')
    one_n=$(_line_of "$output" 'if errorlevel 1 goto fleet_busy')
    [ "$two_n" -gt 0 ]
    [ "$one_n" -gt 0 ]
    [ "$two_n" -lt "$one_n" ]
}

@test "wsl-restart: the fleet gate is a precondition, so it cannot silently skip every fire" {
    # A missing gate would read as UNKNOWN forever and the restart would never happen;
    # v1.3.0 requires it beside the chunk gate.
    run bash -c "grep -c 'the fleet gate is not executable' '$SCRIPT'"
    [ "$status" -eq 0 ]
    [ "$output" -ge 1 ]
}

@test "wsl-restart: an arm records WHO asked, with the ancestor chain (v1.4.0)" {
    # WHY.  Measured 2026-10-18: a task was registered at 14:14:57 and fired at 14:17:00, and
    # nothing could say which process asked - the Task Scheduler log (id=106) names the USER,
    # and 4688 has CommandLine empty because the include-command-line policy is off on this box.
    # The tool being asked can always answer, so it does.
    export TAC_WSL_RESTART_ARM_LOG="$SANDBOX/arms.log"
    export QUERY_MODE=registered     # the read-back must succeed, or the arm fails for that reason
    run bash -c "cd '$SANDBOX' && '$SCRIPT' --restart --delay 5"
    [ "$status" -eq 0 ]
    [ -f "$TAC_WSL_RESTART_ARM_LOG" ]
    # The depth marker names the MODE, so an arm and a schedule are distinguishable later.
    grep -q 'restart --delay 5' "$TAC_WSL_RESTART_ARM_LOG"
    # Depth 0 is this script's own process; its argv must be the arm we just asked for.
    grep -q '\[0\] pid=' "$TAC_WSL_RESTART_ARM_LOG"
    grep -q "wsl-restart.sh --restart --delay 5" "$TAC_WSL_RESTART_ARM_LOG"
    # ...and at least one ancestor, which is the whole point: the caller is not this script.
    grep -q '\[1\] pid=' "$TAC_WSL_RESTART_ARM_LOG"
}

@test "wsl-restart: the arm log is written even when the arm then FAILS" {
    # The question the log answers is "who asked", not "did it land": a failed arm is exactly
    # when someone will want the caller named.
    export TAC_WSL_RESTART_ARM_LOG="$SANDBOX/arms-fail.log"
    export QUERY_MODE=broken         # a failure that is NOT absence: the arm stops there
    run bash -c "cd '$SANDBOX' && '$SCRIPT' --restart --delay 5"
    [ -f "$TAC_WSL_RESTART_ARM_LOG" ]
    grep -q 'restart --delay 5' "$TAC_WSL_RESTART_ARM_LOG"
}

@test "wsl-restart: the arm log is CAPPED, so it cannot grow without bound" {
    # ~14 KB per arm (six ancestors with argv), and the campaign arms several times a day.
    # An unbounded log is the growth defect this repo has already paid for twice; the cap is
    # asserted by SIZE here, not by reading the code, because a broken cap looks like a cap.
    export TAC_WSL_RESTART_ARM_LOG="$SANDBOX/arms-big.log"
    # Pre-fill past the 1 MB bound with distinguishable lines, then arm once.
    python3 - "$TAC_WSL_RESTART_ARM_LOG" <<'PYGEN'
import sys
with open(sys.argv[1], 'w') as fh:
    for i in range(30000):
        fh.write("filler line %06d aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\n" % i)
PYGEN
    [ "$(stat -c %s "$TAC_WSL_RESTART_ARM_LOG")" -gt 1048576 ]
    export QUERY_MODE=registered
    run bash -c "cd '$SANDBOX' && '$SCRIPT' --restart --delay 5"
    [ "$status" -eq 0 ]
    local after
    after=$(stat -c %s "$TAC_WSL_RESTART_ARM_LOG")
    [ "$after" -lt 1048576 ] || { echo "the log was not rotated (size $after)"; return 1; }
    # The newest arm survives the rotation: rotation keeps the tail, which includes it.
    grep -q 'restart --delay 5' "$TAC_WSL_RESTART_ARM_LOG"
}

# Falsification: fails before v1.4.1, where TASK_NAME was a bare literal.  A smoke test
# exported this seam expecting isolation and armed the PRODUCTION task instead - measured
# 2026-10-18 19:49, disarmed within a minute, but the point is that the seam only LOOKED
# like one.  The override must reach the argv Windows actually receives.
@test "wsl-restart: the task-name override reaches schtasks, so a probe cannot arm production" {
    # registered: the arm's read-back must succeed, or this case would fail for the read-back
    # rather than for the name it is testing (the stub has no state of its own).
    export QUERY_MODE=registered
    export TAC_WSL_RESTART_ARM_LOG="$SANDBOX/arms-seam.log"
    run bash -c "cd '$SANDBOX' && TAC_WSL_RESTART_TASK_NAME=zz-probe-nope '$SCRIPT' --restart --delay 5"
    [ "$status" -eq 0 ]
    # Every /create and /query names the OVERRIDE, and no call names the production task.
    grep -q '/create.*/tn zz-probe-nope' "$ARGV_LOG" || { echo "create argv did not use the override:"; cat "$ARGV_LOG"; return 1; }
    grep -q '/query /tn zz-probe-nope' "$ARGV_LOG"
    ! grep -q '/tn tac-wsl-restart' "$ARGV_LOG" || { echo "production name reached schtasks:"; cat "$ARGV_LOG"; return 1; }
    # And the arm log records the effective name, which is what makes a past arm explain itself.
    grep -q 'task=zz-probe-nope' "$TAC_WSL_RESTART_ARM_LOG"
}

# A name the wrapper cannot quote is refused BEFORE any Windows call: the cmd.exe line embeds
# it unquoted and the PowerShell prompt embeds it in single quotes, so a space or a quote would
# produce a half-created registration that the read-back reports as a create failure.
@test "wsl-restart: a task name the wrapper cannot quote is refused untouched" {
    export QUERY_MODE=absent
    local _bad
    # Exported rather than interpolated: a quote inside an inline assignment would be a
    # quoting error in THIS test, which says nothing about the script.
    for _bad in 'zz bad' "zz'bad" 'zz;bad' 'zz&bad' 'zz|bad' ''; do
        export TAC_WSL_RESTART_TASK_NAME="$_bad"
        run bash -c "cd '$SANDBOX' && '$SCRIPT' --restart --delay 5"
        [ "$status" -eq 2 ] || { echo "name '$_bad' was not refused (rc=$status)"; return 1; }
        [[ "$output" == *"refusing"* || "$output" == *"cannot quote"* ]] || { echo "no refusal message for '$_bad': $output"; return 1; }
    done
    # NOTHING reached Windows: not a query, not a create, not a delete.
    [ ! -s "$ARGV_LOG" ] || { echo "a refused name still called schtasks:"; cat "$ARGV_LOG"; return 1; }
}

@test "wsl-restart: the relaunch closes the client and starts a FRESH instance (v31)" {
    # Criterion (measured 2026-12-11, the 22:36 fire): calling code.cmd into a client that was
    # already running opens a window inside it, and that instance still holds the relay port of
    # the window the VM took down — so the window comes up on a dead authority and the session is
    # unreachable until a human restarts VS Code. Step 4 must therefore close the client, wait for
    # it to exit, and start ONE fresh process (-n) rather than joining the dead instance.
    # This case fails if the relaunch ever goes back to a bare `call CODE_CMD --folder-uri`.
    local rendered
    rendered=$(cd "$REPO_ROOT" && bin/wsl-restart.sh --dry-run 2>&1 | tr -d '\r')
    [[ -n "$rendered" ]] || { echo "dry-run rendered nothing"; return 1; }

    grep -qF 'taskkill /IM Code.exe /T /F' <<<"$rendered" \
        || { echo "the client is not closed before the relaunch"; return 1; }
    grep -qF ':wait_client_closed' <<<"$rendered" \
        || { echo "the wrapper does not wait for the client to exit"; return 1; }
    grep -qE 'if %CLOSE_TRIES% GEQ [0-9]+ goto client_closed' <<<"$rendered" \
        || { echo "the client-exit wait is not bounded"; return 1; }
    # the fallback starts a NEW instance
    grep -qF -- '-n --remote wsl+' <<<"$rendered" \
        || { echo "the configured-folder fallback does not start a fresh instance"; return 1; }
    # the first captured window starts the instance, later ones join it
    grep -qF 'set FLAG=--reuse-window' <<<"$rendered" \
        || { echo "later windows do not reuse the fresh instance"; return 1; }
    grep -qF 'if "%RELAUNCHED%"=="0" set FLAG=--new-window' <<<"$rendered" \
        || { echo "the first captured window does not start the fresh instance"; return 1; }
}

@test "wsl-restart: step 4b nudges the panel AFTER the relaunch, and never gates it (v32)" {
    # Criterion (measured 2026-12-11, the 22:45 fire): the v31 fresh instance opened the window
    # at 22:46:46 with the right saved layout and the right persisted session, yet NO qwen daemon
    # existed until 23:18:34 — the first view resolve attaches over ACP and never spawns `serve`;
    # a second connect does. So the wrapper must run the nudge after the relaunch, and the nudge
    # must be non-gating (it exits 0 whatever happens).
    local rendered nudge
    rendered=$(cd "$REPO_ROOT" && bin/wsl-restart.sh --dry-run 2>&1 | tr -d '\r')
    grep -qF 'REM 4b. NUDGE THE PANEL INTO STARTER' <<<"$rendered" \
        || { echo "there is no step 4b"; return 1; }
    grep -qF 'qwen-session-nudge.sh' <<<"$rendered" \
        || { echo "step 4b does not call the nudge helper"; return 1; }
    # 4b must come AFTER the relaunch calls, or it would nudge a window that does not exist yet
    local line_relaunch line_nudge
    line_relaunch=$(grep -n 'call "%CODE_CMD%"' <<<"$rendered" | tail -1 | cut -d: -f1)
    line_nudge=$(grep -n 'qwen-session-nudge.sh' <<<"$rendered" | head -1 | cut -d: -f1)
    [ -n "$line_relaunch" ] && [ -n "$line_nudge" ] && [ "$line_nudge" -gt "$line_relaunch" ] \
        || { echo "step 4b runs before the relaunch (relaunch=$line_relaunch nudge=$line_nudge)"; return 1; }

    nudge="$REPO_ROOT/bin/qwen-session-nudge.sh"
    [ -x "$nudge" ] || { echo "the nudge helper is not executable"; return 1; }
    # non-gating: every terminal path exits 0
    ! grep -qE '^\s*exit [1-9]' "$nudge" || { echo "the nudge has a non-zero exit path"; return 1; }
    # it must select the window by HANDLE: an empty MainWindowTitle was measured on a live window
    grep -q 'MainWindowHandle -ne 0' "$nudge" \
        || { echo "the nudge selects windows by title, which reads empty on this box"; return 1; }
    # The PowerShell heredoc must be ASCII only: Windows parses those bytes, and a non-ASCII
    # byte in a .cmd/.ps1 arrived as garbage on 2026-12-11 ("'M' is not recognized"). The shell
    # comments above it are free to use the repo's em dashes, so this checks the heredoc body.
    awk "/<<'PS1'/{f=1;next} /^PS1$/{f=0} f" "$nudge" > "$BATS_TEST_TMPDIR/nudge.ps1"
    [ -s "$BATS_TEST_TMPDIR/nudge.ps1" ] || { echo "the nudge carries no PowerShell heredoc"; return 1; }
    LC_ALL=C grep -qP '[^\x00-\x7F]' "$BATS_TEST_TMPDIR/nudge.ps1" \
        && { echo "the nudge's PowerShell heredoc carries non-ASCII bytes"; return 1; }
    return 0
}
