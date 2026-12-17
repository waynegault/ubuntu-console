#!/usr/bin/env bats
# ==============================================================================
# Unit — the ERR trap must never write a `net use` password to bash-errors.log
# ==============================================================================
# WHY THIS EXISTS (Finn, 2026-12-17): two live NAS credentials were sitting in
# ~/.openclaw/logs/bash-errors.log at lines 3525-3526 while every secret gate in the
# fleet reported green. Both the trap's __tac_redact_command and the gate's pattern
# set keyed on a known FLAG (--authkey=, SSHPASS=, OPENCLAW_GATEWAY_PASSWORD=,
# Bearer, -a). A `net use` password has no flag — it is a bare positional argument
# between the share and `/user:`:
#
#   net use W: \\192.168.33.20\wayne <password> /user:wayne /persistent:yes
#
# That shape is emitted by workspace/Jarvis/scripts/nas-windows-drive-map.py:352,375,
# whose _run_cmd does NOT log the command; the trap captures BASH_COMMAND and wrote it
# anyway. So the fix belongs here, not in that script.
#
# FALSIFICATION: against the pre-fix module, the two "IS redacted" cases fail — the
# password reaches the log verbatim. The three "credential-free" cases pin the other
# half: a redactor that masked any third argument would corrupt `net use W: /delete /y`
# and `net use W: \\host\share /persistent:yes`, which carry no secret, and would make
# the log lie about what was run.
#
# The trap is exercised in a CHILD bash (`bash -c`) so sourcing the module — which sets
# `set -E` and its own ERR trap — never clobbers BATS's traps. See 48-error-handling-
# noise.bats for the same harness rationale.
# ==============================================================================

# `run -127` is the idiomatic way to say "this command is EXPECTED to fail with 127";
# declared here so the version requirement is explicit rather than warned about per test.
bats_require_minimum_version 1.5.0

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export REPO_ROOT
    export MODULE="$REPO_ROOT/scripts/02-error-handling.sh"
    export ErrorLogPath
    ErrorLogPath="$(mktemp)"
    # Unique token per case: the trap's dedup gate holds state in /dev/shm and
    # suppresses a repeated signature within 15s.
    export PROBE_UNIQ="${BATS_TEST_NUMBER}-$$"
    # A stand-in for `net use`: WSL has no such binary, so the failing command would be
    # `command not found` (rc 127) rather than the rc we want to exercise.
    export SHIMDIR
    SHIMDIR="$(mktemp -d)"
    mkdir -p "$SHIMDIR/bin"
    cat > "$SHIMDIR/bin/net" <<'SHIM'
#!/bin/sh
exit "${NET_RC:-255}"
SHIM
    chmod +x "$SHIMDIR/bin/net"
}

teardown() {
    rm -rf "$SHIMDIR"
    rm -f "$ErrorLogPath"
}

_run_net_use_under_trap() {
    local command="$1"
    : > "$ErrorLogPath"
    run env "NET_RC=255" "PATH=$SHIMDIR/bin:$PATH" \
        bash -c "source '$MODULE'; $command"
}

@test "redaction: a net use password is masked before it reaches the log" {
    _run_net_use_under_trap "net use W: '\\\\host\\share' ProbeSecret$PROBE_UNIQ /user:probe /persistent:yes"
    grep -q "net use" "$ErrorLogPath"
    ! grep -q "ProbeSecret$PROBE_UNIQ" "$ErrorLogPath"
    grep -q "<redacted>" "$ErrorLogPath"
}

@test "redaction: the /user: argument survives, so the log still says who mapped what" {
    _run_net_use_under_trap "net use P: '\\\\host\\public' ProbeSecret$PROBE_UNIQ /user:wayne /persistent:yes"
    grep -q "/user:wayne" "$ErrorLogPath"
    grep -q "/persistent:yes" "$ErrorLogPath"
}

@test "redaction: a credential-free net use sharing the tail is NOT masked" {
    _run_net_use_under_trap "net use W: '\\\\host\\share' /persistent:yes"
    grep -q "/persistent:yes" "$ErrorLogPath"
    ! grep -q "<redacted>" "$ErrorLogPath"
}

@test "redaction: net use /delete carries no secret and is left verbatim" {
    _run_net_use_under_trap "net use W: /delete /y"
    grep -q "net use W: /delete /y" "$ErrorLogPath"
    ! grep -q "<redacted>" "$ErrorLogPath"
}

@test "redaction: an already-redacted value stays readable and is not double-masked" {
    run bash -c "source '$MODULE'; __tac_redact_command 'net use W: \\\\host\\share <redacted> /user:wayne /persistent:yes'"
    [ "$status" -eq 0 ]
    [ "$output" = 'net use W: \\host\share <redacted> /user:wayne /persistent:yes' ]
}

@test "redaction: the existing flag-keyed masks still work alongside the new one" {
    run bash -c "source '$MODULE'; __tac_redact_command 'SSHPASS=hunter2 ssh host'"
    [ "$status" -eq 0 ]
    [ "$output" = 'SSHPASS=<redacted> ssh host' ]
}

# --- the MISSING-TOOL writer -------------------------------------------------------------
# The trap has TWO writers to the log: the `[EXIT n] <cmd>` line (masked) and the
# `[MISSING-TOOL] Command not found: <token>` line. The second derived its token from
# $_raw_cmd, so a credential in an env prefix reached the log through the path the mask
# never covered. Measured 2026-12-17: `SSHPASS=hunter2 nosuchcmd --flag` at rc 127 logged
# the mask on one line and the secret on the next, in the same block.

# NOTE (2026-12-17): a separate test asserting only that the secret is ABSENT from the log was
# written and then deleted. It reported ok against the PRE-FIX module -- under the bats harness the
# `VAR=value` prefix does not reach $BASH_COMMAND, so the leaking path could not be reproduced here
# and the test passed for a reason unrelated to the fix. An unfalsifiable guard is worse than none:
# it reads as coverage. The two tests below ARE falsifiable (both fail against the pre-fix module,
# measured) and they cover the leak as well as the mis-naming, because the pre-fix line was
# `Command not found: SSHPASS=ProbeSecret...` -- the credential and the wrong token in one string.
@test "redaction: MISSING-TOOL names the missing tool, not the env assignment" {
    local log; log="$(mktemp)"
    run -127 env "ErrorLogPath=$log" bash -c \
        "source '$MODULE'; SSHPASS=ProbeSecret$PROBE_UNIQ nosuchcmd-named$PROBE_UNIQ --flag"
    grep -q "Command not found: nosuchcmd-named$PROBE_UNIQ" "$log"
    ! grep -q "Command not found: SSHPASS" "$log"
    rm -f "$log"
}

@test "redaction: a plain env prefix no longer makes MISSING-TOOL name the assignment" {
    # Pre-existing bug, fixed by the same change: `FOO=1 mycmd` reported "FOO=1" as the
    # missing command, which is never the tool the reader needs named.
    local log; log="$(mktemp)"
    run -127 env "ErrorLogPath=$log" bash -c \
        "source '$MODULE'; FOO=1 nosuchcmd-env$PROBE_UNIQ --flag"
    grep -q "Command not found: nosuchcmd-env$PROBE_UNIQ" "$log"
    ! grep -q "Command not found: FOO=1" "$log"
    rm -f "$log"
}
