#!/usr/bin/env bats
# Unit test for oc-refresh-keys using mocks

__mock_command_local() {
    local cmd="$1"
    local behavior="$2"
    cat > "$MOCK_BIN_DIR/$cmd" << MOCK_EOF
#!/usr/bin/env bash
$behavior
MOCK_EOF
    chmod +x "$MOCK_BIN_DIR/$cmd"
}

setup() {
    export REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export TAC_TEST_TMPDIR="$(mktemp -d)"
    export HOME="$TAC_TEST_TMPDIR"
    export TAC_CACHE_DIR="$TAC_TEST_TMPDIR/cache"
    # The NAS mirror marker is STATE, not cache: 71516c30 moved it off tmpfs onto
    # TAC_STATE_DIR.  Sandbox it too, or the assertions below read the real state dir.
    export TAC_STATE_DIR="$TAC_TEST_TMPDIR/state"
    # OPENCLAW_STATE_DIR / _DB point the shared auth store at the REAL host store when
    # exported by a caller.  A Gateway-run shell exports both, so without this the suite
    # reads (and, via __oc_converge_shared_auth_profiles, can WRITE) the live
    # state/openclaw.sqlite from inside the sandbox — measured 2026-11-19: the suite went
    # 46/46 -> 36/46 purely from a caller that had those vars set.  Same convention as
    # tests/unit/50-python-interpreter-resolution.bats: export a sandboxed value rather
    # than unset, so the path is defined as well as isolated.
    export OPENCLAW_STATE_DIR="$TAC_TEST_TMPDIR/oc-state"
    unset OPENCLAW_STATE_DB
    mkdir -p "$OPENCLAW_STATE_DIR"
    export MOCK_BIN_DIR="$TAC_TEST_TMPDIR/mocks"
    mkdir -p "$TAC_CACHE_DIR"
    mkdir -p "$TAC_STATE_DIR"
    mkdir -p "$MOCK_BIN_DIR"
    export PATH="$MOCK_BIN_DIR:$PATH"

    # Clear any stale pwsh bridge warning so the mock is actually tried
    # (sandboxed under TAC_CACHE_DIR — never the real /dev/shm flag).
    rm -f "$TAC_CACHE_DIR/tac_pwsh_bridge_warned"

    # Mock openclaw so SecretRef sync & gateway restart never touch the real config.
    # Capture the `config patch --stdin` payload so tests can assert SecretRefs
    # without invoking the real CLI (refs are batched into one patch call).
    export OC_MOCK_LOG="$TAC_TEST_TMPDIR/openclaw_calls.log"
    export OC_MOCK_PATCH_FILE="$TAC_TEST_TMPDIR/openclaw_patch_stdin.json"
    __mock_command_local openclaw "if [ \"\$*\" = 'config patch --stdin' ]; then cat > \"$OC_MOCK_PATCH_FILE\"; fi; echo \"OPENCLAW_CALL: \$*\" >> \"$OC_MOCK_LOG\"; exit 0"

    # Mock systemctl so we don't touch the real systemd.
    export SYSTEMCTL_LOG="$TAC_TEST_TMPDIR/systemctl_calls.log"
    __mock_command_local systemctl "echo \"SYSTEMCTL_CALL: \$*\" >> \"$SYSTEMCTL_LOG\"; case \"\$*\" in *is-active*) echo active;; esac; exit 0"

    # Mock systemd-run so the deferred gateway restart (step 7) actually runs its
    # payload here.  The real command needs a LIVE user systemd session: without
    # XDG_RUNTIME_DIR + DBUS_SESSION_BUS_ADDRESS it fails with "Failed to connect to
    # bus: No medium found", the restart body never runs, and the mocked openclaw is
    # never invoked — so this file's restart assertions passed only on a machine with
    # a session bus and failed on the CI runner, whose .env sets only LANG.  Same mock
    # as tests/integration/05-refresh-keys.bats.
    __mock_command_local systemd-run 'while [[ "${1:-}" == --* ]]; do shift; done; exec "$@"'

    # Source only required modules for oc-refresh-keys to keep the harness stable.
    # shellcheck source=scripts/01-constants.sh
    source "$REPO_ROOT/scripts/01-constants.sh"
    # shellcheck source=scripts/02-error-handling.sh
    source "$REPO_ROOT/scripts/02-error-handling.sh"
    # shellcheck source=scripts/03-design-tokens.sh
    source "$REPO_ROOT/scripts/03-design-tokens.sh"
    # shellcheck source=scripts/05-ui-engine.sh
    source "$REPO_ROOT/scripts/05-ui-engine.sh"
    # shellcheck source=scripts/_startup-env.sh
    source "$REPO_ROOT/scripts/_startup-env.sh"   # provides __tac_source_submodules
    # shellcheck source=scripts/09-openclaw.sh
    source "$REPO_ROOT/scripts/09-openclaw.sh"

    # 2026-09-23: the restart step now asks the gateway's own log whether it is
    # SERVING (__so_gateway_phase, from 09a) instead of trusting `is-active`, which
    # reports "active" the moment the process is spawned. That stub MUST come after
    # the `source` above — 09-openclaw.sh loads 09a, whose real definition reads the
    # HOST journal and silently overwrote an earlier stub (measured: the case then
    # reported "gateway phase unknown" instead of "running").
    __so_gateway_phase() { printf 'running\n'; }

    # 01-constants.sh / _startup-env.sh prepend linuxbrew, pnpm and npm-global to PATH
    # unless already present, which shadows every mock above with the REAL openclaw.
    # Re-assert the mock dir so no command reaches a real binary.
    export PATH="$MOCK_BIN_DIR:$PATH"

    # Isolate OC_ROOT so tests never touch the real ~/.openclaw.
    export OC_ROOT="$TAC_TEST_TMPDIR/.openclaw"
    mkdir -p "$OC_ROOT"

    # Re-assert sandboxed OpenClaw paths after sourcing; HOME was already isolated,
    # and TAC_CACHE_DIR's explicit override is honored during source-time probes.
    export TAC_STATE_DIR="$TAC_TEST_TMPDIR/state"
    export OC_AGENTS="$OC_ROOT/agents"
    export OC_LOGS="$OC_ROOT/logs"
    export ErrorLogPath="$OC_LOGS/bash-errors.log"
    mkdir -p "$TAC_STATE_DIR"

    # Keep the harness hermetic: drop anything inherited from the real shell
    # that oc-refresh-keys would act on (NAS mirror preflight, Linux-side merge
    # vars) so the tests never reach the network or depend on host env.
    unset OC_NAS_KEY_PATH OC_NAS_USER OC_NAS_HOST SSH_PASSWORD
    unset CONTEXT7_API_KEY DEVIN_API_KEY OPENCLAW_GATEWAY_TOKEN
    unset QWEN_TOKEN_PLAN_API_KEY

    # OpenClaw-as-authored unit fixture. The refresh must never rewrite it:
    # OpenClaw fingerprints its own unit before a repair and aborts
    # maintenance if the bytes changed.
    mkdir -p "$TAC_TEST_TMPDIR/.config/systemd/user"
    cat > "$TAC_TEST_TMPDIR/.config/systemd/user/openclaw-gateway.service" << 'UNIT'
[Service]
Environment=OPENCLAW_SERVICE_MANAGED_ENV_KEYS=GEMINI_API_KEY
UNIT
    # HOME was sandboxed before sourcing modules so their derived paths stay isolated.
}

teardown() {
    rm -rf "$TAC_TEST_TMPDIR"
}

@test "oc-refresh-keys caches matching Windows vars and reports a BEHIND NAS mirror" {
    local pwsh_log="$TAC_TEST_TMPDIR/pwsh_calls.log"
    __mock_command_local pwsh.exe "echo \"PWSH_CALL: \$*\" >> \"$pwsh_log\"; printf '%s\\n' 'WIN_API_KEY=winsecret' 'WIN_TOKEN=tok123'"

    local nas_key="$TAC_TEST_TMPDIR/nas_key"
    mkdir -p "$(dirname "$nas_key")"
    touch "$nas_key" && chmod 600 "$nas_key"
    export OC_NAS_KEY_PATH="$nas_key"
    export OC_NAS_USER="testuser"
    export OC_NAS_HOST="nas.example"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    local refresh_out="$output"   # later `run`s clobber $output

    # The NAS mirror is its own command now (`oc export-keys-nas`), so this
    # command only says when the mirror is BEHIND — which a missing marker is.
    [[ "$output" == *"NAS mirror"* ]]
    [[ "$output" == *"behind"* ]]
}

@test "oc-refresh-keys syncs OpenClaw SecretRefs and gateway env only for present credentials" {
    # Bridge returns WIN_API_KEY + GEMINI_API_KEY (simulating Windows env).
    # GEMINI_API_KEY is also exported as a shell var to match reality where
    # __bridge_windows_api_keys sources the cache into the shell.
    __mock_command_local pwsh.exe "printf '%s\\n' 'WIN_API_KEY=winsecret' 'GEMINI_API_KEY=test-gemini-key'"
    rm -f "$OC_MOCK_LOG"

    export GEMINI_API_KEY="test-gemini-key"
    unset QWEN_TOKEN_PLAN_API_KEY

    # 2026-10-23: a provider PINNED to a declared auth profile keeps that ref. The
    # refresh used to overwrite models.providers.deepseek.apiKey with the env ref even
    # though the config declares auth.profiles."deepseek:manual"; on this gateway the
    # env ref did not resolve ("secret reference was not found"), deepseek-flash
    # stopped serving and every agent turn fell over to the local lanes. The patch
    # payload must not carry the deepseek path while "deepseek:manual" stands.
    cat > "$HOME/.openclaw/openclaw.json" << 'CFG'
{
  "auth": {
    "profiles": {
      "deepseek:manual": {"provider": "deepseek", "mode": "api_key"}
    }
  },
  "models": {
    "providers": {
      "deepseek": {"apiKey": "deepseek:manual"}
    }
  }
}
CFG
    export DEEPSEEK_API_KEY="test-deepseek-key"

    run oc-refresh-keys
    [ "$status" -eq 0 ]

    # Present mapped credential -> one batched `openclaw config patch --stdin`
    # carries the env-backed SecretRef (payload is nested JSON, not dotted paths).
    run grep -F "OPENCLAW_CALL: config patch --stdin" "$OC_MOCK_LOG"
    [ "$status" -eq 0 ]
    run grep -F '"google": {"config": {"webSearch": {"apiKey": {"source": "env", "provider": "default", "id": "GEMINI_API_KEY"' "$OC_MOCK_PATCH_FILE"
    [ "$status" -eq 0 ]

    # The declared auth-profile ref is left alone, even though DEEPSEEK_API_KEY is
    # exported: the patch must not carry the deepseek path at all.
    run grep -F 'deepseek' "$OC_MOCK_PATCH_FILE"
    [ "$status" -ne 0 ]

    # Absent (no longer mapped) credential -> no ref written for that path.
    run grep -F 'qwen-token-plan' "$OC_MOCK_LOG" "$OC_MOCK_PATCH_FILE"
    [ "$status" -ne 0 ]

    # Bridged vars were pushed to the systemd user manager env.
    run grep -F "set-environment WIN_API_KEY=winsecret" "$SYSTEMCTL_LOG"
    [ "$status" -eq 0 ]
    run grep -F "set-environment GEMINI_API_KEY=test-gemini-key" "$SYSTEMCTL_LOG"
    [ "$status" -eq 0 ]

    # The unit is never rewritten, so its managed-key list keeps OpenClaw's
    # own value and gains neither the bridged nor the unset var.
    local unit="$HOME/.config/systemd/user/openclaw-gateway.service"
    run grep 'OPENCLAW_SERVICE_MANAGED_ENV_KEYS=' "$unit"
    [ "$status" -eq 0 ]
    [[ "$output" != *WIN_API_KEY* ]]
    [[ "$output" == *GEMINI_API_KEY* ]]
    [[ "$output" != *QWEN_TOKEN_PLAN_API_KEY* ]]
}

@test "oc-refresh-keys does not re-import a retired OPENCLAW_GATEWAY_TOKEN from the caller (2026-11-01)" {
    # Criterion: gateway.auth.token is a STORE-backed SecretRef since 2026-11-01 12:12, and
    # the unit's OPENCLAW_SERVICE_MANAGED_ENV_KEYS no longer carries the name, so the token is
    # NOT an env credential. What this catches: the step-2a Linux-side merge re-importing the
    # name from a terminal opened before the migration, and __oc_apply_secret_refs (whose
    # embedded Python reads THIS process's environment, not only the cache) then rewriting the
    # store ref as an env ref — the one channel the Gateway's startup sweep deletes.
    mkdir -p "$HOME/.openclaw"
    cat > "$HOME/.openclaw/openclaw.json" << 'CFG'
{
  "gateway": {
    "auth": {
      "mode": "token",
      "token": {"source": "store", "provider": "default", "id": "OPENCLAW_GATEWAY_TOKEN"}
    }
  }
}
CFG
    # A patch must happen, or the payload assertion below proves nothing. GEMINI_API_KEY is
    # the positive control and is unrelated to the token.
    __mock_command_local pwsh.exe "printf '%s\\n' 'GEMINI_API_KEY=test-gemini-key'"
    export GEMINI_API_KEY="test-gemini-key"
    export OPENCLAW_GATEWAY_TOKEN="stale-shell-value"

    run oc-refresh-keys
    [ "$status" -eq 0 ]

    # The stale export reaches neither the bridge cache nor its canonical name list...
    run grep -c '^export OPENCLAW_GATEWAY_TOKEN=' "$TAC_CACHE_DIR/tac_win_api_keys"
    [ "$output" -eq 0 ]
    run grep -c '^OPENCLAW_GATEWAY_TOKEN$' "$TAC_CACHE_DIR/tac_win_api_key_names"
    [ "$output" -eq 0 ]

    # ...and no SecretRef write names the field, so the store-backed ref stands.
    [ -f "$OC_MOCK_PATCH_FILE" ]
    run grep -F '"GEMINI_API_KEY"' "$OC_MOCK_PATCH_FILE"
    [ "$status" -eq 0 ]
    run grep -F 'OPENCLAW_GATEWAY_TOKEN' "$OC_MOCK_PATCH_FILE"
    [ "$status" -ne 0 ]
}

@test "oc-refresh-keys skips gateway restart and NAS export when nothing changed" {
    __mock_command_local pwsh.exe "printf '%s\\n' 'WIN_API_KEY=winsecret' 'GEMINI_API_KEY=test-gemini-key'"
    export GEMINI_API_KEY="test-gemini-key"

    local nas_key="$TAC_TEST_TMPDIR/nas_key"
    touch "$nas_key" && chmod 600 "$nas_key"
    export OC_NAS_KEY_PATH="$nas_key"
    export OC_NAS_USER="testuser"
    export OC_NAS_HOST="nas.example"

    local ssh_log="$TAC_TEST_TMPDIR/ssh_calls.log"
    __mock_command_local ssh "echo \"SSH_CALL: \$*\" >> \"$ssh_log\"; exit 0"

    # First refresh: env push + gateway restart + NAS upload + nas hash marker.
    run oc-refresh-keys
    [ "$status" -eq 0 ]
    run grep -F "restart --no-block openclaw-gateway.service" "$SYSTEMCTL_LOG"
    # (the NAS upload is `oc export-keys-nas` now, so no ssh call happens here)
    # push, no restart, no NAS upload.
    : > "$OC_MOCK_LOG"
    : > "$SYSTEMCTL_LOG"
    : > "$ssh_log"
    run oc-refresh-keys
    [ "$status" -eq 0 ]
    run grep -F "restart --no-block" "$SYSTEMCTL_LOG"
    [ "$status" -ne 0 ]
    run grep -F "set-environment" "$SYSTEMCTL_LOG"
    [ "$status" -ne 0 ]
    [ ! -s "$ssh_log" ]
}

@test "oc-export-keys-nas mirrors the cache, and a failed upload is retried" {
    __mock_command_local pwsh.exe "printf '%s\\n' 'WIN_API_KEY=winsecret' 'GEMINI_API_KEY=test-gemini-key'"
    export GEMINI_API_KEY="test-gemini-key"

    local nas_key="$TAC_TEST_TMPDIR/nas_key"
    touch "$nas_key" && chmod 600 "$nas_key"
    export OC_NAS_KEY_PATH="$nas_key"
    export OC_NAS_USER="testuser"
    export OC_NAS_HOST="nas.example"

    local ssh_log="$TAC_TEST_TMPDIR/ssh_calls.log"
    __mock_command_local ssh "echo \"SSH_CALL: \$*\" >> \"$ssh_log\"; exit 1"

    # NAS unreachable: no marker persisted, refresh still exits 0.
    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [ ! -f "$TAC_STATE_DIR/tac_win_api_keys.nas_hash" ]

    # NAS back: the failed upload is retried and the marker is persisted. The
    # remote command must also report the mode it left behind (600) — the mode is
    # a read-back, so a mock that answers nothing is a failed upload.
    __mock_command_local ssh "echo \"SSH_CALL: \$*\" >> \"$ssh_log\"; case \"\$*\" in *stat*) echo 600;; esac; exit 0"
    run oc-export-keys-nas
    [ "$status" -eq 0 ]
    [ -f "$TAC_STATE_DIR/tac_win_api_keys.nas_hash" ]
    run grep -c '^SSH_CALL:' "$ssh_log"
    [ "$status" -eq 0 ]
    [ "$output" -ge 1 ]
}

@test "oc-export-keys-nas uploads ONLY the names the NAS reads, at mode 600" {
    # WHAT THIS CATCHES: the export shipping the whole bridge (48 names, measured
    # 2026-10-02) to a world-readable file on a host whose code reads two of them.
    # The criterion is the consuming side: any name no NAS script reads must not be
    # in the file, and the remote command must set the mode explicitly.
    __mock_command_local pwsh.exe "printf '%s\\n' 'GLOWMARKT_PASSWORD=glow-value' 'RESMED_PASSWORD=resmed-value' 'UNREAD_API_KEY=unread-value'"

    local nas_key="$TAC_TEST_TMPDIR/nas_key"
    touch "$nas_key" && chmod 600 "$nas_key"
    export OC_NAS_KEY_PATH="$nas_key"
    export OC_NAS_USER="testuser"
    export OC_NAS_HOST="nas.example"

    local cap="$TAC_TEST_TMPDIR/nas_upload.txt" remote="$TAC_TEST_TMPDIR/nas_remote_cmd.txt"
    __mock_command_local ssh "printf '%s\n' \"\$*\" > \"$remote\"; cat > \"$cap\"; echo 600; exit 0"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    run oc-export-keys-nas
    [ "$status" -eq 0 ]
    [ -f "$cap" ]

    # The two consumed names are there...
    run grep -c '^export GLOWMARKT_PASSWORD=' "$cap"
    [ "$output" -eq 1 ]
    run grep -c '^export RESMED_PASSWORD=' "$cap"
    [ "$output" -eq 1 ]
    # ...and nothing else is. A name on no NAS consumer is the defect.
    run grep -c 'UNREAD_API_KEY' "$cap"
    [ "$output" -eq 0 ]
    run grep -c '^export ' "$cap"
    [ "$output" -eq 2 ]
    # The mode is enforced in the same remote command that moves the file into place.
    run grep -q 'umask 077' "$remote"
    [ "$status" -eq 0 ]
    run grep -q 'chmod 600' "$remote"
    [ "$status" -eq 0 ]
    run grep -q 'stat -c %a' "$remote"
    [ "$status" -eq 0 ]
}

@test "oc-refresh-keys does not call the NAS mirror behind for a change it would not export" {
    # WHAT THIS CATCHES: the status line hashing the WHOLE cache while the marker
    # holds the hash of the RENDERED SELECTION (what the export actually uploads).
    # Once the bridge carries any name outside the selection the two hashes can
    # never agree, so `oc refresh-keys` said "behind" on every run while
    # `oc export-keys-nas` correctly reported nothing to send.
    local src="$TAC_TEST_TMPDIR/win_env.txt"
    printf '%s\n' 'GLOWMARKT_PASSWORD=glow-value' 'UNREAD_API_KEY=unread-value' > "$src"
    __mock_command_local pwsh.exe "cat \"$src\""

    local nas_key="$TAC_TEST_TMPDIR/nas_key"
    touch "$nas_key" && chmod 600 "$nas_key"
    export OC_NAS_KEY_PATH="$nas_key"
    export OC_NAS_USER="testuser"
    export OC_NAS_HOST="nas.example"

    __mock_command_local ssh "cat > /dev/null; echo 600; exit 0"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    run oc-export-keys-nas
    [ "$status" -eq 0 ]
    [ -f "$TAC_STATE_DIR/tac_win_api_keys.nas_hash" ]

    # An UNSELECTED key changing is not a stale mirror.
    printf '%s\n' 'GLOWMARKT_PASSWORD=glow-value' 'UNREAD_API_KEY=a-different-value' > "$src"
    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" != *"NAS mirror"* ]]

    # ...and a SELECTED key changing must still be reported, or the assertion
    # above would also pass with the check disabled entirely.
    printf '%s\n' 'GLOWMARKT_PASSWORD=a-different-glow-value' 'UNREAD_API_KEY=a-different-value' > "$src"
    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"NAS mirror"* ]]
    [[ "$output" == *"behind"* ]]
}

@test "oc-export-keys-nas reports an upload whose mode is NOT 600, and does not mark it synced" {
    # WHAT THIS CATCHES: the silent-success shape — the old code moved the file and
    # recorded the marker without ever looking at the mode, which is how 48
    # credentials sat world-readable (644, measured on the NAS 2026-10-02).
    __mock_command_local pwsh.exe "printf '%s\\n' 'GLOWMARKT_PASSWORD=glow-value'"

    local nas_key="$TAC_TEST_TMPDIR/nas_key"
    touch "$nas_key" && chmod 600 "$nas_key"
    export OC_NAS_KEY_PATH="$nas_key"
    export OC_NAS_USER="testuser"
    export OC_NAS_HOST="nas.example"

    __mock_command_local ssh "cat > /dev/null; echo 644; exit 0"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    run oc-export-keys-nas
    [ "$status" -eq 0 ]
    [[ "$output" == *"not 600"* ]]
    # Nothing is recorded as synced: the next run must try again.
    [ ! -f "$TAC_STATE_DIR/tac_win_api_keys.nas_hash" ]
}

@test "oc-export-keys-nas reads the mode from stdout only, so an ssh stderr warning cannot fail it" {
    # WHAT THIS CATCHES: the mode read-back capturing `2>&1`, which folded ssh's
    # stderr into the mode value — measured 2026-11-01, OpenSSH 10.2 against the
    # NAS's sshd: "[uploaded but mode ** WARNING: connection is not using a
    # post-quantum key exchange algorithm. …, not 600]" on a file that WAS 600,
    # reported on every run and leaving the mirror permanently unmarked.
    # The criterion is ssh's own documented behaviour: the warning goes to stderr,
    # the remote command's mode goes to stdout.
    __mock_command_local pwsh.exe "printf '%s\\n' 'GLOWMARKT_PASSWORD=glow-value'"

    local nas_key="$TAC_TEST_TMPDIR/nas_key"
    touch "$nas_key" && chmod 600 "$nas_key"
    export OC_NAS_KEY_PATH="$nas_key"
    export OC_NAS_USER="testuser"
    export OC_NAS_HOST="nas.example"

    __mock_command_local ssh "cat > /dev/null; printf '%s\\n' '** WARNING: connection is not using a post-quantum key exchange algorithm.' '** This session may be vulnerable to \"store now, decrypt later\" attacks.' >&2; echo 600; exit 0"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    run oc-export-keys-nas
    [ "$status" -eq 0 ]
    [[ "$output" == *"name(s) ->"* ]]
    [[ "$output" != *"not 600"* ]]
    [ -f "$TAC_STATE_DIR/tac_win_api_keys.nas_hash" ]
}

@test "oc-export-keys-nas --dry-run names, and uploads nothing" {
    # The review step: the imported set is inspectable before it reaches the NAS.
    __mock_command_local pwsh.exe "printf '%s\\n' 'GLOWMARKT_PASSWORD=glow-value' 'UNREAD_API_KEY=unread-value'"

    local nas_key="$TAC_TEST_TMPDIR/nas_key"
    touch "$nas_key" && chmod 600 "$nas_key"
    export OC_NAS_KEY_PATH="$nas_key"
    export OC_NAS_USER="testuser"
    export OC_NAS_HOST="nas.example"

    local ssh_log="$TAC_TEST_TMPDIR/dry_ssh.log"
    __mock_command_local ssh "echo \"SSH_CALL: \$*\" >> \"$ssh_log\"; exit 0"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    run oc-export-keys-nas --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"GLOWMARKT_PASSWORD"* ]]
    [[ "$output" == *"dry run"* ]]
    # The value never appears; the fingerprint does.
    [[ "$output" != *"glow-value"* ]]
    [[ "$output" == *"len=10"* ]]
    # Nothing was uploaded and nothing was marked synced.
    [ ! -f "$ssh_log" ]
    [ ! -f "$TAC_STATE_DIR/tac_win_api_keys.nas_hash" ]
}

@test "oc-refresh-keys reports a restart FAILURE rather than a plausible outcome" {
    # 2026-09-22 (simplification): the restart is now a plain `systemctl --user
    # restart --no-block`, so the failure that matters is that call. The old block
    # wrapped `openclaw gateway restart` and had five ways to describe one fact.
    __mock_command_local pwsh.exe "printf '%s\\n' 'WIN_API_KEY=winsecret'"
    __mock_command_local systemctl "echo \"SYSTEMCTL_CALL: \$*\" >> \"$SYSTEMCTL_LOG\"; case \"\$*\" in *restart*) exit 1;; *is-active*) echo active;; esac; exit 0"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"restart NOT issued"* ]]
    [[ "$output" == *"env is applied"* ]]
}

@test "oc-export-keys-nas escapes values with %q only (no double-quote wrap)" {
    # A value containing '!' must round-trip: %q alone yields win\!secret, which
    # sources back to win!secret. Wrapping it in double quotes (the old bug)
    # produced "win\!secret" -> a literal backslash, breaking the NAS collector.
    # GLOWMARKT_PASSWORD is used because it is one of the names the export carries
    # (the set is the NAS's read set, not the whole bridge — see __oc_nas_export_names).
    __mock_command_local pwsh.exe "printf '%s\\n' 'GLOWMARKT_PASSWORD=win!secret'"

    local nas_key="$TAC_TEST_TMPDIR/nas_key"
    touch "$nas_key" && chmod 600 "$nas_key"
    export OC_NAS_KEY_PATH="$nas_key"
    export OC_NAS_USER="testuser"
    export OC_NAS_HOST="nas.example"

    # Capture the upload call's stdin (the generated env file).
    local cap="$TAC_TEST_TMPDIR/nas_stdin.txt"
    __mock_command_local ssh "if [ -f \"$cap\" ]; then exit 0; fi; cat > \"$cap\"; echo 600; exit 0"

    run oc-refresh-keys        # creates and sources the bridge cache
    [ "$status" -eq 0 ]
    run oc-export-keys-nas     # builds the file this test inspects
    [ "$status" -eq 0 ]
    [ -f "$cap" ]

    run grep -F 'export GLOWMARKT_PASSWORD=win\!secret' "$cap"
    [ "$status" -eq 0 ]

    run grep -F '"win\!secret"' "$cap"
    [ "$status" -ne 0 ]
}

@test "oc-refresh-keys pushes ONLY gateway-resolved vars into the manager env (2026-09-13 narrowing)" {
    # Regression test for the narrowing: the manager env used to receive every
    # bridged Windows var, so every user unit inherited ~45 secrets it never
    # reads (readable by any same-user process via /proc/<pid>/environ). It must
    # now receive only the vars the gateway resolves as secret refs.
    mkdir -p "$HOME/.openclaw"
    cat > "$HOME/.openclaw/openclaw.json" << 'CFG'
{
  "plugins": {
    "entries": {
      "google": {
        "config": {
          "webSearch": {
            "apiKey": { "source": "env", "provider": "default", "id": "GEMINI_API_KEY" }
          }
        }
      }
    }
  }
}
CFG

    # Bridge offers one resolved var (GEMINI_API_KEY) and one that nothing
    # resolves (WIN_API_KEY).
    __mock_command_local pwsh.exe "printf '%s\\n' 'WIN_API_KEY=winsecret' 'GEMINI_API_KEY=test-gemini-key'"
    export GEMINI_API_KEY="test-gemini-key"
    rm -f "$SYSTEMCTL_LOG"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    local refresh_out="$output"   # every later `run` clobbers $output

    # The resolved var is pushed...
    run grep -F "set-environment GEMINI_API_KEY=test-gemini-key" "$SYSTEMCTL_LOG"
    [ "$status" -eq 0 ]

    # ...and the unresolved one is NOT.
    run grep -F "set-environment WIN_API_KEY=" "$SYSTEMCTL_LOG"
    [ "$status" -ne 0 ]

    # Nothing else leaked into the manager env either.
    run grep -cE 'set-environment (WIN_TOKEN|SSH_PASSWORD|TAILSCALE_API_KEY)=' "$SYSTEMCTL_LOG"
    [ "$status" -ne 0 ]

    # ...and the unresolved var is NAMED in the report, not silently dropped: an
    # import that exposes nothing must not look like a failed refresh
    # (2026-09-21: TYPESAFE_API_KEY was imported and then read as "refresh-keys
    # did not pick it up"). Assert against the saved run output — by this point
    # $output holds the last grep's result, not the refresh's.
    #
    # 2026-10-01 (Wayne): the ruling that a bridged credential placed on no
    # surface is NAMED on every refresh is what makes this true literally — this
    # key is on no config ref, no EnvironmentFile and no drop-in, so it is now
    # expected in the unplaced list. The push assertions above are unchanged:
    # named is not pushed.
    [[ "$refresh_out" == *"waiting for a consumer"* ]]
    [[ "$refresh_out" == *"ON NO SURFACE"* ]]
    [[ "$refresh_out" == *"WIN_API_KEY"* ]]
}

@test "oc-refresh-keys does not record a manager-env push it could not make" {
    # The hash/set markers are the only thing that stops the next refresh from
    # pushing, so writing them after a failed push ended the injection for good: the
    # next run — an interactive one included — compared equal, decided "no change"
    # and skipped the push with nothing reported. A refresh also runs where there is
    # no user bus (agent and CI shells), where `systemctl --user set-environment`
    # fails rc=1 "Failed to connect to bus: No medium found" (measured 2026-09-27).
    # This mock is that shell.
    __mock_command_local pwsh.exe "printf '%s\\n' 'WIN_API_KEY=winsecret'"
    __mock_command_local systemctl "echo \"SYSTEMCTL_CALL: \$*\" >> \"$SYSTEMCTL_LOG\"; case \"\$*\" in *set-environment*) exit 1;; *is-active*) echo active;; esac; exit 0"
    rm -f "$TAC_CACHE_DIR/tac_win_api_keys.hash" "$TAC_CACHE_DIR/tac_win_api_keys.resolved"
    rm -f "$SYSTEMCTL_LOG"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    local refresh_out="$output"
    # The failed push is NAMED rather than swallowed.
    [[ "$refresh_out" == *"NOT pushed to the manager env"* ]]
    # Nothing was recorded as pushed.
    [ ! -f "$TAC_CACHE_DIR/tac_win_api_keys.hash" ]

    # The point of the fix: the second refresh still tries. On the pre-fix code it
    # reads its own unverified marker, sees no change, and pushes nothing at all.
    : > "$SYSTEMCTL_LOG"
    run oc-refresh-keys
    [ "$status" -eq 0 ]
    run grep -c "set-environment WIN_API_KEY=" "$SYSTEMCTL_LOG"
    [ "$output" -ge 1 ]
}

@test "oc-refresh-keys injects a newly-consumed SecretRef when no key VALUE changed (2026-09-22 name-set trigger)" {
    # Regression test for the hash-only trigger: the manager-env push used to
    # fire only when the bridged VALUES changed. Consuming a key as an env-backed
    # SecretRef changes WHICH names are injected without changing any value, so a
    # freshly-declared key stayed out of the manager env for good and read as
    # "refresh-keys did not pick it up" (TYPESAFE_API_KEY, 2026-09-22: bridged and
    # declared, never injected). On the pre-fix code the second refresh below
    # pushes nothing and this test fails.
    mkdir -p "$HOME/.openclaw"
    cat > "$HOME/.openclaw/openclaw.json" << 'CFG'
{
  "plugins": {
    "entries": {
      "google": {
        "config": {
          "webSearch": {
            "apiKey": { "source": "env", "provider": "default", "id": "GEMINI_API_KEY" }
          }
        }
      }
    }
  }
}
CFG

    # Both keys are bridged from the start; only the CONFIG changes below.
    __mock_command_local pwsh.exe "printf '%s\\n' 'GEMINI_API_KEY=test-gemini-key' 'TYPESAFE_API_KEY=test-typesafe-key'"
    export GEMINI_API_KEY="test-gemini-key"
    export TYPESAFE_API_KEY="test-typesafe-key"

    # Refresh 1 — one name is consumed, so one name is injected.
    rm -f "$SYSTEMCTL_LOG"
    run oc-refresh-keys
    [ "$status" -eq 0 ]

    run grep -F "set-environment GEMINI_API_KEY=test-gemini-key" "$SYSTEMCTL_LOG"
    [ "$status" -eq 0 ]

    run grep -F "set-environment TYPESAFE_API_KEY=" "$SYSTEMCTL_LOG"
    [ "$status" -ne 0 ]

    local hash_before
    hash_before=$(cat "$TAC_CACHE_DIR/tac_win_api_keys.hash")

    # Refresh 2 — the config now consumes the second key, at the field an installed
    # skill really has (skills.entries.<name>.apiKey). The bridged values are
    # byte-identical, so only the injected NAME SET moved.
    cat > "$HOME/.openclaw/openclaw.json" << 'CFG'
{
  "plugins": {
    "entries": {
      "google": {
        "config": {
          "webSearch": {
            "apiKey": {"source": "env", "provider": "default", "id": "GEMINI_API_KEY"}
          }
        }
      }
    }
  },
  "skills": {
    "entries": {
      "typesafe-ai": {
        "apiKey": {"source": "env", "provider": "default", "id": "TYPESAFE_API_KEY"}
      }
    }
  }
}
CFG

    rm -f "$SYSTEMCTL_LOG"
    run oc-refresh-keys
    [ "$status" -eq 0 ]

    run grep -F "set-environment TYPESAFE_API_KEY=test-typesafe-key" "$SYSTEMCTL_LOG"
    [ "$status" -eq 0 ]

    # The premise, asserted rather than assumed: the VALUE hash did not move, so
    # the trigger above really was the name set and not a value change.
    [ "$(cat "$TAC_CACHE_DIR/tac_win_api_keys.hash")" = "$hash_before" ]

    # The name set that was pushed is the set that was recorded.
    [ -f "$TAC_CACHE_DIR/tac_win_api_keys.resolved" ]
    run grep -c '^TYPESAFE_API_KEY$' "$TAC_CACHE_DIR/tac_win_api_keys.resolved"
    [ "$status" -eq 0 ]
}

@test "oc-refresh-keys puts a skill credential from the Windows env onto the env surface (2026-09-22)" {
    # TYPESAFE_API_KEY was bridged from Windows and declared in openclaw.json, yet
    # reached the gateway through neither channel: the mapping row named a path that
    # does not exist (plugins.entries.typesafe-ai.apiKey — a plugin entry has no
    # apiKey of its own; the real field is skills.entries.typesafe-ai.apiKey, which
    # tests/unit/15-secret-ref-paths.bats now pins against the schema), so
    # refresh-keys could not put it on the credential surface. This pins the row,
    # and the preflight property with it.
    __mock_command_local pwsh.exe "printf '%s\\n' 'TYPESAFE_API_KEY=test-typesafe-key' 'AGENTMAIL_API_KEY=test-agentmail-key'"
    export TYPESAFE_API_KEY="test-typesafe-key"
    export AGENTMAIL_API_KEY="test-agentmail-key"
    rm -f "$OC_MOCK_LOG" "$OC_MOCK_PATCH_FILE"

    run oc-refresh-keys
    [ "$status" -eq 0 ]

    # Present in the bridged env -> the env-backed ref is written for the skill path.
    run grep -F '"typesafe-ai": {"apiKey": {"source": "env", "provider": "default", "id": "TYPESAFE_API_KEY"' "$OC_MOCK_PATCH_FILE"
    [ "$status" -eq 0 ]

    # The store-backed credential that became env-backed on 2026-09-22: bridged from
    # Windows and declared, yet unreachable by name until the env became its channel.
    run grep -F '"agentmail-cli": {"apiKey": {"source": "env", "provider": "default", "id": "AGENTMAIL_API_KEY"' "$OC_MOCK_PATCH_FILE"
    [ "$status" -eq 0 ]

    # Absent -> the ref is never created, so an unresolved ref cannot appear.
    unset TYPESAFE_API_KEY
    __mock_command_local pwsh.exe "printf '%s\\n' 'WIN_API_KEY=winsecret'"
    rm -f "$OC_MOCK_LOG" "$OC_MOCK_PATCH_FILE"

    run oc-refresh-keys
    [ "$status" -eq 0 ]

    run grep -F 'typesafe-ai' "$OC_MOCK_PATCH_FILE" 2>/dev/null
    [ "$status" -ne 0 ]
}

@test "oc-refresh-keys NAMES a config credential it cannot put on the env surface (2026-09-22)" {
    # A ref the config declares but the table does not map (here source "store")
    # never receives an env var, so refresh-keys cannot inject it — and the key then
    # reads as "imported from Windows but missing", which is exactly how this was
    # misdiagnosed for TYPESAFE_API_KEY. It must say so, naming the path and the env
    # var, and must NOT rewrite a ref that may be deliberate.
    mkdir -p "$HOME/.openclaw"
    cat > "$HOME/.openclaw/openclaw.json" << 'CFG'
{
  "skills": {
    "entries": {
      "sample-tool": {
        "apiKey": {"source": "store", "provider": "default", "id": "WIN_SAMPLE_KEY"}
      },
      "already-env": {
        "apiKey": {"source": "env", "provider": "default", "id": "WIN_ALREADY_ENV_KEY"}
      }
    }
  }
}
CFG
    __mock_command_local pwsh.exe "printf '%s\\n' 'WIN_SAMPLE_KEY=test-store-key' 'WIN_ALREADY_ENV_KEY=test-env-key'"
    export WIN_SAMPLE_KEY="test-store-key"
    export WIN_ALREADY_ENV_KEY="test-env-key"
    rm -f "$OC_MOCK_LOG" "$OC_MOCK_PATCH_FILE"

    run oc-refresh-keys
    [ "$status" -eq 0 ]

    # Named, with the path and the var, in the run's own output.
    [[ "$output" == *"NOT injectable"* ]]
    [[ "$output" == *"WIN_SAMPLE_KEY"* ]]
    [[ "$output" == *"skills.entries.sample-tool.apiKey"* ]]

    # An unmapped ref that is ALREADY env-backed is NOT a gap: the resolver injects
    # it regardless of this table, so reporting it would send a reader to add a
    # needless row — the first version of this report did exactly that, claiming 5
    # gaps of which 3 were already env-backed. Its var is present in this test, so
    # absence cannot be the reason it is unnamed.
    [[ "$output" != *"WIN_ALREADY_ENV_KEY"* ]]

    # The store-backed ref was left exactly as it was.
    run grep -F 'WIN_SAMPLE_KEY' "$OC_MOCK_PATCH_FILE" 2>/dev/null
    [ "$status" -ne 0 ]
}

@test "oc-refresh-keys reports a CONFIRMED restart when the unit comes back active" {
    # Replaces the old "UNCONFIRMED restart" test, which existed because the
    # restart body ran under `systemd-run --user` and needed a live user bus
    # (2026-09-21: the runner has none, so the body never ran). The plain
    # systemctl call has no such dependency, so what is worth pinning now is that
    # the healthy path is reported as confirmed rather than hedged.
    __mock_command_local pwsh.exe "printf '%s\\n' 'WIN_API_KEY=winsecret'"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"restarted and serving"* ]]
    # The wait announces itself before taking it (2026-09-27): the bound is a measured
    # ~79-86s cold start on this box, so a silent pause after "the env is applied"
    # reads as a hang. The message is what tells the operator the pause is expected.
    [[ "$output" == *"waiting up to"* ]]
}

@test "oc-refresh-keys does not stack a restart on a unit systemd is already moving" {
    # 2026-09-23: the collision that produced "another OpenClaw process owns
    # state-lifecycle" costs minutes per cycle, and it starts with a second restart
    # landing on a unit that is still draining. The mock reports deactivating, so no
    # restart may be issued at all.
    __mock_command_local pwsh.exe "printf '%s\\n' 'WIN_API_KEY=winsecret'"
    __mock_command_local systemctl "echo \"SYSTEMCTL_CALL: \$*\" >> \"$SYSTEMCTL_LOG\"; case \"\$*\" in *is-active*) echo deactivating;; esac; exit 0"
    : > "$SYSTEMCTL_LOG"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"not stacking a restart"* ]]
    # The assertion that matters: no restart was issued.
    run grep -c 'restart' "$SYSTEMCTL_LOG"
    [ "$output" -eq 0 ]
}

@test "oc-refresh-keys says a restarted gateway is STILL STARTING, not quietly fine" {
    # The honest half of the same fix: `is-active` says active while the gateway is
    # still opening every agent database, so the report must not imply it is serving.
    __mock_command_local pwsh.exe "printf '%s\\n' 'WIN_API_KEY=winsecret'"
    __so_gateway_phase() { printf 'starting\n'; }
    # The real code polls once a second up to its bound when the phase is not yet
    # `running`; stubbing `sleep` (a function shadows the binary) keeps the case at
    # the two lines it is about instead of costing the bound in wall time.
    sleep() { :; }

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"still starting"* ]]
    [[ "$output" != *"restarted and serving"* ]]
}

@test "oc-refresh-keys does NOT restart a gateway that is ACTIVE but still starting" {
    # v55 criterion (Wayne's order, 2026-10-17): `is-active` reports active the instant a
    # Type=simple process spawns, so a gateway five seconds into a 2-8 minute cold start looked
    # SETTLED and was restarted.  Measured after the 10:48:51 WSL restart: the stacked stop left
    # two MainThread processes holding openclaw.sqlite in "offline maintenance", and the next two
    # starts were REFUSED — three attempts and ~13 minutes to serve.
    __mock_command_local pwsh.exe "printf '%s\\n' 'WIN_API_KEY=winsecret'"
    # The phase never reaches `running`, and `is-active` answers ACTIVE for the whole call, which
    # is exactly the state that fooled the old guard.
    __so_gateway_phase() { printf 'starting\n'; }
    sleep() { :; }
    __mock_command_local systemctl "echo \"SYSTEMCTL_CALL: \$*\" >> \"$SYSTEMCTL_LOG\"; case \"\$*\" in *is-active*) echo active;; esac; exit 0"
    : > "$SYSTEMCTL_LOG"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"still starting"* ]]
    [[ "$output" == *"not stacking a restart"* ]]
    # The assertion that matters: no restart was issued on top of a start that has not finished.
    run grep -c 'restart' "$SYSTEMCTL_LOG"
    [ "$output" -eq 0 ]
}

@test "oc-refresh-keys names a REFUSED SecretRef patch instead of reporting a bare count (2026-11-01)" {
    # Criterion (v64): the CLI's own sentence reaches the operator and "N injected" counts only
    # refs that exist. What this catches: the pre-v64 shape — `... >/dev/null 2>&1` plus
    # `_failed=$_applied` — which printed "1 failed" beside "1 injected" for a row that was
    # never written, and left no record of WHICH ref the patch refused.
    __mock_command_local pwsh.exe "printf '%s\\n' 'GEMINI_API_KEY=test-gemini-key'"
    __mock_command_local openclaw "if [ \"\$*\" = 'config patch --stdin' ]; then cat > \"$OC_MOCK_PATCH_FILE\"; printf '%s\\n' 'Dry run failed: 1 SecretRef assignment(s) could not be resolved.' '- env:default:GEMINI_API_KEY -> Environment variable \"GEMINI_API_KEY\" is missing or empty.' >&2; exit 1; fi; echo \"OPENCLAW_CALL: \$*\" >> \"$OC_MOCK_LOG\"; exit 0"

    run oc-refresh-keys
    [ "$status" -eq 0 ]

    # Still a failure, and now the CLI's own words are under the count it explains. The count
    # itself follows the caller's exported keys (the harness inherits them), so the shape is what
    # is pinned here — "0 applied" beside a failure can never read as a success.
    [[ "$output" == *"failed | auth profiles"* ]]
    [[ "$output" == *"0 applied"* ]]
    [[ "$output" == *"SecretRef write"* ]]
    [[ "$output" == *"env:default:GEMINI_API_KEY"* ]]
    [[ "$output" == *"missing or empty"* ]]
    # The write did not land, so the row must NOT be counted as injected — and it is on no
    # surface, which the failed variant says by name.
    [[ "$output" == *"0 injected"* ]]
    [[ "$output" != *"1 injected"* ]]
    [[ "$output" == *"NOT applied"* ]]
    [[ "$output" == *"ON NO SURFACE"* ]]
    [[ "$output" == *": GEMINI_API_KEY"* ]]
}

@test "oc-refresh-keys reports a PERSISTED-but-deferred SecretRef patch as applied, not lost (2026-12-08)" {
    # Criterion (v73): the report describes the config FILE, not the CLI's exit code.
    # Measured 2026-12-08 15:00 GMT on this box: the Gateway answered "config.patch saved but
    # deferred: Plugin google, xai reload is waiting for retained work, calls, or
    # previous-generation cleanup … after a Gateway restart" — a non-zero exit whose error
    # details carry the persisted config — and the refresh printed "10 config ref write(s)
    # NOT applied" / "0 injected" while every row was already in openclaw.json. What this
    # catches: inferring "nothing was written" from a return code. The mock persists the
    # patch exactly as the CLI does and THEN fails, so only a read-back can settle it.
    export OPENCLAW_CONFIG_PATH="$HOME/.openclaw/openclaw.json"
    printf '{}\n' > "$OPENCLAW_CONFIG_PATH"
    __mock_command_local pwsh.exe "printf '%s\\n' 'GEMINI_API_KEY=test-gemini-key'"
    __mock_command_local openclaw "if [ \"\$*\" = 'config patch --stdin' ]; then
        cat > \"$OC_MOCK_PATCH_FILE\"
        \"\${TAC_PYTHON:-python3}\" - \"$OC_MOCK_PATCH_FILE\" \"$OPENCLAW_CONFIG_PATH\" <<'PERSIST'
import json, sys
patch = json.load(open(sys.argv[1]))
cfg = {}
try:
    cfg = json.load(open(sys.argv[2]))
except OSError:
    pass
def merge(dst, src):
    for key, value in src.items():
        if isinstance(value, dict) and isinstance(dst.get(key), dict):
            merge(dst[key], value)
        else:
            dst[key] = value
merge(cfg, patch)
json.dump(cfg, open(sys.argv[2], 'w'))
PERSIST
        printf '%s\\n' 'Error: config.patch saved but deferred: Plugin google reload is waiting for retained work; it applies after a Gateway restart. | UNAVAILABLE' >&2
        exit 1
    fi; echo \"OPENCLAW_CALL: \$*\" >> \"$OC_MOCK_LOG\"; exit 0"

    run oc-refresh-keys
    [ "$status" -eq 0 ]

    # The write landed, so it is neither counted as failed nor called unapplied.
    [[ "$output" == *"persisted; the Gateway deferred the live reload"* ]]
    [[ "$output" != *"NOT applied"* ]]
    [[ "$output" != *"failed | auth profiles"* ]]
    # ...and the env line describes the post-write config: GEMINI_API_KEY is named by a ref.
    [[ "$output" != *"0 injected"* ]]
}

@test "oc-refresh-keys restarts a SERVING gateway whose phase aged out of the window (2026-11-01)" {
    # Criterion (v64): an UNKNOWN phase on a unit older than __so_gateway_phase's 15-minute
    # window is absence of evidence, not a start in flight. What this catches: the pre-v64
    # shape, which spent the whole 120 s bound and then declined to restart a gateway that had
    # been serving for 34 minutes — so the env it had just pushed never reached the process.
    __mock_command_local pwsh.exe "printf '%s\\n' 'GEMINI_API_KEY=test-gemini-key'"
    __so_gateway_phase() { printf 'unknown\n'; }
    sleep() { :; }
    # The gateway entered 1 s after boot, so the AGE is what the 900 s window is compared
    # against — and the age is a difference of two BOX facts, not a timestamp. This case used
    # to mock only the entry stamp and read the real /proc/uptime for "now", which made the
    # assertion depend on how long the HOST had been up: measured red on ubuntu-console main
    # (run 43721715309, 2026-11-15) at uptime 860 s, where age = 859 s is NOT older than the
    # window, so the gateway was correctly held and the case failed; it passed locally at
    # uptime 1416 s. Both clocks are now pinned: entry at 1 s, now at 3601 s -> age 3600 s.
    __mock_command_local systemctl "echo \"SYSTEMCTL_CALL: \$*\" >> \"$SYSTEMCTL_LOG\"; case \"\$*\" in *ActiveEnterTimestampMonotonic*) echo 1000000;; *is-active*) echo active;; esac; exit 0"
    export TAC_UPTIME_FILE="$TAC_TEST_TMPDIR/uptime"
    printf '%s %s\n' "3601.00" "99999.00" > "$TAC_UPTIME_FILE"
    : > "$SYSTEMCTL_LOG"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"restart issued"* ]]
    [[ "$output" != *"not stacking a restart"* ]]
    run grep -c 'restart --no-block' "$SYSTEMCTL_LOG"
    [ "$output" -ge 1 ]
}

@test "oc-refresh-keys still HOLDS an unknown-phase gateway whose start age is UNKNOWN" {
    # Control for the v64 exemption (it must not widen to "no evidence = safe to restart"):
    # with no monotonic start stamp — no user bus, an older systemd, a silent mock — the age is
    # unknown and the conservative hold has to survive. This catches the exemption firing on an
    # unreadable clock, which would restart a gateway mid-cold-start, exactly what v55 prevents.
    __mock_command_local pwsh.exe "printf '%s\\n' 'GEMINI_API_KEY=test-gemini-key'"
    __so_gateway_phase() { printf 'unknown\n'; }
    sleep() { :; }
    __mock_command_local systemctl "echo \"SYSTEMCTL_CALL: \$*\" >> \"$SYSTEMCTL_LOG\"; case \"\$*\" in *is-active*) echo active;; esac; exit 0"
    : > "$SYSTEMCTL_LOG"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"not stacking a restart"* ]]
    run grep -c 'restart --no-block' "$SYSTEMCTL_LOG"
    [ "$output" -eq 0 ]
}

@test "oc-refresh-keys does NOT restart a DRAINING gateway just because it is old" {
    # The safety half of the same exemption: a NAMED phase is evidence at ANY age. A gateway up
    # for days that began draining a minute ago must not be restarted on top of its drain — the
    # collision that left openclaw.sqlite in "offline maintenance" (2026-10-17).
    __mock_command_local pwsh.exe "printf '%s\\n' 'GEMINI_API_KEY=test-gemini-key'"
    __so_gateway_phase() { printf 'draining\n'; }
    sleep() { :; }
    __mock_command_local systemctl "echo \"SYSTEMCTL_CALL: \$*\" >> \"$SYSTEMCTL_LOG\"; case \"\$*\" in *ActiveEnterTimestampMonotonic*) echo 1000000;; *is-active*) echo active;; esac; exit 0"
    : > "$SYSTEMCTL_LOG"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"not stacking a restart"* ]]
    run grep -c 'restart --no-block' "$SYSTEMCTL_LOG"
    [ "$output" -eq 0 ]
}

@test "oc-refresh-keys maps a provider that exists and does NOT resurrect one the config dropped (2026-11-01)" {
    # Criterion (v65): a models.providers.<id> apiKey ref is written only where the provider block
    # EXISTS — the table maps providers "a model is selected from", and a missing block selects
    # nothing. What this catches: the measured churn. At 13:54 GMT the config dropped
    # {openai,openrouter,fireworks} (each `models: []`), the next refresh would have written all
    # three env refs back (3 rows, every path NULL), and since v64 the re-grown env-name set is
    # what justifies a Gateway restart — so the dropped providers would cost a restart each time.
    mkdir -p "$HOME/.openclaw"
    cat > "$HOME/.openclaw/openclaw.json" <<'CFG'
{"models": {"providers": {"deepseek": {"models": [{"id": "deepseek-chat"}]}}}}
CFG
    export OPENAI_API_KEY="test-openai-key"
    export DEEPSEEK_API_KEY="test-deepseek-key"

    run oc-refresh-keys
    [ "$status" -eq 0 ]

    # Positive control: the provider that exists is still mapped.
    run grep -F '"deepseek": {"apiKey": {"source": "env", "provider": "default", "id": "DEEPSEEK_API_KEY"' "$OC_MOCK_PATCH_FILE"
    [ "$status" -eq 0 ]
    # The dropped provider is not re-created by the table.
    run grep -F 'openai' "$OC_MOCK_PATCH_FILE"
    [ "$status" -ne 0 ]
}

@test "oc-refresh-keys finds pwsh.exe when PATH is the boot unit's, with no ~/.local/bin (2026-11-01)" {
    # Criterion (v66): the bridge resolves pwsh.exe by its KNOWN location, not only by PATH.
    # What this catches: the measured boot. The once-per-boot unit inherits the systemd USER
    # MANAGER's PATH — distro dirs only, no ~/.local/bin — while pwsh.exe is the app-execution-alias
    # shim at ~/.local/bin/pwsh.exe, so `command -v pwsh.exe` failed 1 s after boot on every boot:
    # "pwsh.exe unavailable — using last-good env (3 vars)", and the Gateway started with no bridged
    # credentials while a login shell imported 47.
    mkdir -p "$HOME/.local/bin"
    cat > "$HOME/.local/bin/pwsh.exe" <<'PWSH'
#!/usr/bin/env bash
printf '%s\n' 'UNIT_PATH_KEY=from-the-shim'
PWSH
    chmod +x "$HOME/.local/bin/pwsh.exe"

    # The mocks stay first (so nothing real is touched), then exactly the distro dirs a user unit
    # gets: no ~/.local/bin, and no pwsh.exe anywhere on PATH.
    local _saved_path="$PATH"
    export PATH="$MOCK_BIN_DIR:/usr/local/bin:/usr/bin:/bin"
    run command -v pwsh.exe
    [ "$status" -ne 0 ]
    run oc-refresh-keys
    export PATH="$_saved_path"

    [ "$status" -eq 0 ]
    [[ "$output" == *"variable(s) imported"* ]]
    [[ "$output" == *"1 variable(s) imported"* ]]
    [[ "$output" != *"pwsh.exe unavailable"* ]]
    [[ "$output" != *"pwsh.exe not found"* ]]
}

@test "oc-refresh-keys says WHICH pwsh failure fired, not just 'unavailable' (2026-11-01)" {
    # Criterion (v66): the fallback names its cause. What this catches: the message that made two
    # real boots undiagnosable — "pwsh.exe unavailable" was printed for three different states
    # (not found / found but interop returned nothing / no cache yet), so the journal could not say
    # whether to fix a PATH or the interop. Here pwsh.exe EXISTS and exits 0 with no output.
    __mock_command_local pwsh.exe "exit 0"

    run oc-refresh-keys
    # The exit code is DELIBERATELY not asserted: on a bare box (the CI runner) the refresh exits 1
    # with "no vars found", and that is correct — this case is about which cause the line names, and
    # asserting a status made it pass only on a box that exports credential-shaped vars (measured:
    # green locally, `[ "$status" -eq 0 ]` failed in CI, 2026-11-01).
    [[ "$output" == *"but returned no data"* ]]
    [[ "$output" == *"pwsh.exe found at"* ]]
    [[ "$output" != *"NOT FOUND"* ]]
}

@test "oc-refresh-keys retries a pwsh.exe that answers nothing yet — the boot race (2026-11-01)" {
    # Criterion (v67): a pwsh.exe that EXISTS but returns nothing is retried, because the
    # once-per-boot unit runs one second after boot and interop may not answer yet. What this
    # catches: both of that day's boot runs bridged 0 keys with no way to tell a missing shim from an
    # interop that was not ready — a single attempt makes a slow-starting interop permanent for the
    # whole session (the cache is then empty until an interactive refresh).
    local _counter="$TAC_TEST_TMPDIR/pwsh_calls"
    __mock_command_local pwsh.exe "n=\$(cat '$_counter' 2>/dev/null || echo 0); n=\$((n+1)); echo \$n > '$_counter'; if (( n >= 2 )); then printf '%s\\n' 'RETRY_KEY=from-the-second-call'; fi; exit 0"
    # The retry sleeps between attempts; stub it so the case is about the READ, not the wall clock.
    sleep() { :; }
    export OC_PWSH_ATTEMPTS=3

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"1 variable(s) imported"* ]]
    [ "$(cat "$_counter")" -ge 2 ]
}

# --- the GitHub CLI credential surface (2026-09-23) -------------------------
# gh prefers GH_TOKEN/GITHUB_TOKEN over any stored credential; with no token in
# its environment it asks the system credential store, and that ask is what
# activates gnome-keyring (creating the default keyring behind a prompt when
# there is none). These cases pin the report that now says so at refresh time.

@test "oc-refresh-keys names the gh credential surface and the store it would fall through to" {
    __mock_command_local pwsh.exe "printf '%s\\n' 'GH_TOKEN=bridged-gh-token'"
    mkdir -p "$HOME/.config/gh"
    # A user with NO plaintext oauth_token: gh keeps the credential in the system
    # credential store, which is the fall-through that prompts. HOME is the sandbox,
    # so the shim is MISSING and its own line appears above this one — the pairing is
    # deliberate: the store line only decides something when the shim is not covering
    # callers.
    cat > "$HOME/.config/gh/hosts.yml" <<'HOSTS'
github.com:
    user: someone
HOSTS

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"GitHub CLI"* ]]
    [[ "$output" == *"bridge cache"* ]]
    [[ "$output" == *"GitHub CLI shim"* ]]
    [[ "$output" == *"MISSING"* ]]
    [[ "$output" == *"GitHub CLI store"* ]]
    [[ "$output" == *"activates gnome-keyring"* ]]
}

@test "oc-refresh-keys does not invoke the credential store when gh holds a plaintext token" {
    __mock_command_local pwsh.exe "printf '%s\\n' 'GH_TOKEN=bridged-gh-token'"
    mkdir -p "$HOME/.config/gh"
    printf 'github.com:\n    user: someone\n    oauth_token: plaintext-token\n' \
        > "$HOME/.config/gh/hosts.yml"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"GitHub CLI"* ]]
    [[ "$output" != *"GitHub CLI store"* ]]
    [[ "$output" != *"activates gnome-keyring"* ]]
}

@test "oc-refresh-keys warns when GH_TOKEN is on no env surface at all" {
    # The bridge returns no GH_TOKEN, the (mocked) manager env is empty and HOME
    # is the sandbox, so every surface the report checks is absent.
    __mock_command_local pwsh.exe "printf '%s\\n' 'OTHER_API_KEY=not-a-gh-token'"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"on no env surface"* ]]
}

@test "oc-refresh-keys keeps its gh lines inside UIWidth, so the report stays aligned" {
    # THE DEFECT THIS PINS (2026-09-23): a status longer than the padding budget makes
    # __tac_info drop to a single space and the whole report loses its column — measured
    # in Wayne's own output with a 150-character status and a 122-character one. Force
    # the long cases: no shim (MISSING + the store line) and a drop-in that disagrees on
    # five names, so the names must be truncated to the budget.
    __mock_command_local pwsh.exe "printf '%s\\n' 'GH_TOKEN=c0' 'GH_A_API_KEY=c1' 'GH_B_API_KEY=c2' 'GH_C_API_KEY=c3' 'GH_D_API_KEY=c4'"
    mkdir -p "$HOME/.config/gh" "$HOME/.config/environment.d"
    printf 'github.com:\n    user: someone\n' > "$HOME/.config/gh/hosts.yml"
    # The SAME five names, with different values: a name on only one surface is not a
    # disagreement, so this must be five and not ten.
    cat > "$HOME/.config/environment.d/90-openclaw.conf" <<'ENVD'
GH_TOKEN=e0
GH_A_API_KEY=e1
GH_B_API_KEY=e2
GH_C_API_KEY=e3
GH_D_API_KEY=e4
ENVD

    run oc-refresh-keys
    [ "$status" -eq 0 ]

    local stripped line longest=0
    stripped=$(printf '%s\n' "$output" | sed -E 's/\x1b\[[0-9;]*m//g')
    while IFS= read -r line
    do
        case "$line" in
            "GitHub CLI"*|"Key shadowing"*)
                # An `if`, not `(( )) && ...`: this suite runs under errexit, and a
                # bare arithmetic command returns 1 when the comparison is false.
                if (( ${#line} > longest )); then
                    longest=${#line}
                fi
                ;;
        esac
    done <<< "$stripped"
    # 80 is UIWidth; the label+status pair must stay inside it, not merely be present.
    [ "$longest" -gt 0 ]
    [ "$longest" -le 80 ]
    # ...and disagreements are named as far as the budget allows, then counted. A name is
    # never printed without the surface it diverged on, so naming costs 14 more characters
    # per name than it used to — the budget is a real constraint, not a formality.
    [[ "$stripped" == *"5 differ from the bridge: environment.d:"* ]]
    [[ "$stripped" == *"+4]"* ]]
}

@test "oc-refresh-keys drops names that cannot fit and reports the count alone" {
    # The other side of the same budget: when even ONE name cannot fit, the line must
    # fall back to the bare count rather than unalign the report.
    __mock_command_local pwsh.exe "printf '%s\\n' 'A_VERY_LONG_CREDENTIAL_NAME_API_KEY=c0' 'B_VERY_LONG_CREDENTIAL_NAME_API_KEY=c1'"
    mkdir -p "$HOME/.config/environment.d"
    cat > "$HOME/.config/environment.d/90-openclaw.conf" <<'ENVD'
A_VERY_LONG_CREDENTIAL_NAME_API_KEY=e0
B_VERY_LONG_CREDENTIAL_NAME_API_KEY=e1
ENVD

    run oc-refresh-keys
    [ "$status" -eq 0 ]

    local stripped
    stripped=$(printf '%s\n' "$output" | sed -E 's/\x1b\[[0-9;]*m//g')
    [[ "$stripped" == *"[2 differ from the bridge]"* ]]
    [[ "$stripped" != *"CREDENTIAL_NAME"* ]]
}

# --- the PATH shim, and cache-vs-environment.d shadowing (2026-09-23) --------
# The shim is the only thing covering a caller that inherits none of the surfaces,
# and it is a symlink — so the refresh says whether it is installed AND still wins.
# A name carried by both the bridge cache and the static drop-in with DIFFERENT
# values is a silent-shadowing machine; only the NAMES are ever reported.

@test "oc-refresh-keys reports a MISSING PATH shim (HOME is the sandbox)" {
    __mock_command_local pwsh.exe "printf '%s\\n' 'GH_TOKEN=bridged-gh-token'"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"GitHub CLI shim"* ]]
    [[ "$output" == *"MISSING"* ]]
}

@test "oc-refresh-keys reports the PATH shim as first on PATH when it wins" {
    __mock_command_local pwsh.exe "printf '%s\\n' 'GH_TOKEN=bridged-gh-token'"
    mkdir -p "$HOME/.local/bin"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$HOME/.local/bin/gh"
    chmod +x "$HOME/.local/bin/gh"

    # Order is the whole point: prepending the sandbox bin dir is what makes
    # `command -v gh` resolve to the shim rather than to linuxbrew's gh.
    local _saved_path="$PATH"
    export PATH="$HOME/.local/bin:$PATH"
    run oc-refresh-keys
    export PATH="$_saved_path"

    [ "$status" -eq 0 ]
    [[ "$output" == *"installed and first on PATH"* ]]
}

@test "oc-refresh-keys names a variable the cache and environment.d disagree on" {
    __mock_command_local pwsh.exe \
        "printf '%s\\n' 'GH_TOKEN=cache-value' 'OTHER_API_KEY=cache-only'"
    mkdir -p "$HOME/.config/environment.d"
    cat > "$HOME/.config/environment.d/90-openclaw.conf" <<'ENVD'
GH_TOKEN=different-value
SHARED_ONLY_API_KEY=envd-only
ENVD

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"Key shadowing"* ]]
    [[ "$output" == *"GH_TOKEN"* ]]
    # A name on only ONE surface is not a disagreement — the cache-only and
    # drop-in-only keys must both stay out of it.
    #
    # 2026-10-01: THE SHADOWING REPORT is what this asserts, so it is read from its own
    # line rather than from the whole output. The cache-only key now also appears in the
    # unplaced report (it is on no surface at all, which is that report's subject, not a
    # shadowing disagreement) — reading the whole output would conflate the two.
    local shadowing_line
    shadowing_line="$(printf '%s\n' "$output" | grep -F 'Key shadowing' | head -1)"
    [[ "$shadowing_line" != *"SHARED_ONLY_API_KEY"* ]]
    [[ "$shadowing_line" != *"OTHER_API_KEY"* ]]
    # Names are reported; values never leave the function.
    [[ "$output" != *"cache-value"* ]]
    [[ "$output" != *"different-value"* ]]
}

@test "oc-refresh-keys repairs a shadowed drop-in value and keeps a backup" {
    # WHAT THIS CATCHES: a report that never acts. Measured 2026-10-22 — a rotated
    # TAILSCALE_API_KEY authenticated from the bridge cache while the drop-in held the
    # 60-char predecessor, so every consumer read the dead token and the API answered
    # "API token invalid"; the report named the divergence and nothing repaired it.
    __mock_command_local pwsh.exe "printf '%s\\n' 'GH_TOKEN=cache-value'"
    mkdir -p "$HOME/.config/environment.d"
    local envd="$HOME/.config/environment.d/90-openclaw.conf"
    printf 'GH_TOKEN=different-value\nUNBRIDGED_KEY=untouched\n' > "$envd"
    chmod 600 "$envd"

    run oc-refresh-keys
    [ "$status" -eq 0 ]

    # The bridged name takes the canonical value; an unbridged line survives verbatim.
    grep -qx 'GH_TOKEN=cache-value' "$envd"
    grep -qx 'UNBRIDGED_KEY=untouched' "$envd"
    # A bridged key the drop-in did not name is never ADDED (consumer-gated placement).
    ! grep -q '^OTHER_API_KEY=' "$envd"
    # The pre-repair bytes survive in a timestamped sibling backup, still mode 600.
    local bak
    bak="$(find "$HOME/.config/environment.d" -name '90-openclaw.conf.bak-*' | head -1)"
    [ -n "$bak" ]
    grep -qx 'GH_TOKEN=different-value' "$bak"
    [ "$(stat -c '%a' "$bak")" = "600" ]
    [ "$(stat -c '%a' "$envd")" = "600" ]
    # The line says it repaired; values never appear in the output.
    [[ "$output" == *"Key shadowing"* ]]
    [[ "$output" == *"repaired"* ]]
    [[ "$output" != *"cache-value"* ]]
    [[ "$output" != *"different-value"* ]]
}

@test "oc-refresh-keys refreshes a shadowed user-manager value by name, never by value" {
    # WHAT THIS CATCHES: a repair that fixes the static drop-in and leaves the surface the
    # Gateway inherits stale — measured 2026-10-22, where HF_TOKEN stayed divergent in the
    # user-manager env across two refreshes. Asserting the import also pins the no-leak
    # property: only NAMES may reach the command line, never a value.
    __mock_command_local pwsh.exe "printf '%s\\n' 'GH_TOKEN=cache-value'"
    __mock_command_local systemctl "echo \"SYSTEMCTL_CALL: \$*\" >> \"$SYSTEMCTL_LOG\"; if [[ \"\$*\" == *show-environment* ]]; then printf 'GH_TOKEN=stale-value\\n'; elif [[ \"\$*\" == *is-active* ]]; then echo active; fi; exit 0"
    mkdir -p "$HOME/.config/environment.d"
    printf 'GH_TOKEN=cache-value\n' > "$HOME/.config/environment.d/90-openclaw.conf"

    run oc-refresh-keys
    [ "$status" -eq 0 ]

    grep -q 'import-environment GH_TOKEN' "$SYSTEMCTL_LOG"
    [[ "$output" == *"refreshed in user-manager env"* ]]
    [[ "$output" != *"stale-value"* ]]
    [[ "$output" != *"cache-value"* ]]
    # The drop-in already agreed, so this case must not rewrite it.
    grep -qx 'GH_TOKEN=cache-value' "$HOME/.config/environment.d/90-openclaw.conf"
}

@test "oc-refresh-keys names a surface it could NOT read instead of treating it as agreeing" {
    # WHAT THIS CATCHES: a comparison that silently skips what it cannot read. With no
    # drop-in there is nothing to compare, and a report that only counts differences would
    # print nothing at all — the absent copy is exactly where a divergence hides, and this
    # is the shape the earlier version had (it could not see the user-manager env either).
    __mock_command_local pwsh.exe "printf '%s\\n' 'GH_TOKEN=bridged-gh-token'"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"Key shadowing"* ]]
    [[ "$output" == *"NOT COMPARED"* ]]
    [[ "$output" == *"environment.d (absent)"* ]]
    # The surface is named; its values still never are.
    [[ "$output" != *"bridged-gh-token"* ]]
}

@test "oc-refresh-keys decodes the user-manager rendering before comparing it" {
    # WHAT THIS CATCHES: a comparison between a decoded value and a raw one. `systemctl
    # --user show-environment` renders a value it had to escape in ANSI-C form ($'…'), so
    # reading that rendering literally turns every password containing a quote, backslash
    # or space into a phantom divergence — measured 2026-10-01, five correct passwords
    # (DECO/GLOWMARKT/MICROSOFT/PRINTER/SSH) were reported as differing from the bridge.
    # The same value decodes to the bridge value, so the report must stay SILENT.
    __mock_command_local pwsh.exe "printf '%s\\n' 'GH_TOKEN=cache-value'"
    __mock_command_local systemctl \
        "printf '%s\\n' \"GH_TOKEN=\\\$'cache-value'\""
    # The push ends in a restart, and the code then polls once a second — up to the
    # 120-iteration convergence bound — for a gateway phase this fixture never serves.
    # Without this the case spends the whole bound in wall time: measured 2m08.6 with
    # 2.3s of CPU, i.e. it was sleeping, not testing. Stubbing `sleep` (a function
    # shadows the binary, as in the six sibling cases) leaves the decode it is about.
    sleep() { :; }
    mkdir -p "$HOME/.config/environment.d"
    printf 'GH_TOKEN=cache-value\n' > "$HOME/.config/environment.d/90-openclaw.conf"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" != *"Key shadowing"* ]]
}

@test "oc-refresh-keys is silent about shadowing when the two surfaces agree" {
    __mock_command_local pwsh.exe "printf '%s\\n' 'GH_TOKEN=same-value'"
    mkdir -p "$HOME/.config/environment.d"
    printf 'GH_TOKEN=same-value\n' > "$HOME/.config/environment.d/90-openclaw.conf"

    run oc-refresh-keys
    [ "$status" -eq 0 ]
    [[ "$output" == *"GitHub CLI"* ]]
    [[ "$output" != *"Key shadowing"* ]]
}

@test "bridge: an install that cannot happen is logged, not leaked at shell start" {
    # The user-visible bug (2026-09-24): a bare `mv: cannot stat
    # '.../tac_win_api_keys.tmp'` printed under the banner.  Two shells refreshing at once
    # with a SHARED temp name is the common cause (the loser moves a file the winner
    # already took), so the temp name is now per-process; this case pins the other half —
    # that a failed write or install is REPORTED in the error log and never leaks under the
    # banner, because a shell start must not print an error the user cannot act on.
    export ErrorLogPath="$TAC_TEST_TMPDIR/err.log"
    __mock_command_local pwsh.exe 'printf "OPENAI_API_KEY=sk-test\r\n"'
    # A cache dir that cannot accept the temp file at all.
    chmod 500 "$TAC_CACHE_DIR"

    run __bridge_windows_api_keys
    [ "$status" -eq 0 ]
    [[ "$output" != *"cannot stat"* ]]
    [[ "$output" != *"Permission denied"* ]]

    chmod 700 "$TAC_CACHE_DIR"
    run grep -c 'cannot write' "$ErrorLogPath"
    [ "$output" -ge 1 ]
}

@test "shell start: --async returns before pwsh.exe answers, and the refresh lands behind it (v68)" {
    # Criterion (09d v68): a SHELL START must not wait for pwsh.exe. What this catches: the
    # blocking call returned only after 3 x `timeout 20` plus 2 x 2 s sleeps — 64.2 s measured —
    # and because /dev/shm is tmpfs that cost lands on the FIRST shell after a boot. Two shells
    # died in exactly that state on 2026-11-05 (22:49:17 and 22:53:43 GMT, both leaving
    # `[EXIT 141] command clear`), which is what "slow on first opening only" looked like.
    #
    # The mock waits for a RELEASE file this test creates later, so "the call returned while
    # pwsh had not answered" is a fact rather than a race. The wait is bounded, so a failure
    # leaves no process behind.
    __mock_command_local pwsh.exe "for _i in \$(seq 1 50); do [ -f '$TAC_TEST_TMPDIR/release' ] && break; sleep 0.1; done; printf '%s\\n' 'ASYNC_KEY=fresh'"

    # A STALE cache: outside the TTL, so the refresh is due.
    printf 'export ASYNC_KEY=stale\n' > "$TAC_CACHE_DIR/tac_win_api_keys"
    chmod 600 "$TAC_CACHE_DIR/tac_win_api_keys"
    touch -d '2 hours ago' "$TAC_CACHE_DIR/tac_win_api_keys"
    unset ASYNC_KEY

    local rc=0
    __bridge_windows_api_keys --async || rc=$?
    [ "$rc" -eq 0 ]
    # The shell that triggered the refresh keeps the values it already had — not an empty env.
    [ "${ASYNC_KEY:-}" = "stale" ]
    # And pwsh has not answered yet: the gate is still closed, so the cache is untouched.
    grep -q 'ASYNC_KEY=stale' "$TAC_CACHE_DIR/tac_win_api_keys"

    # Release the child; the refresh must land behind the shell.
    : > "$TAC_TEST_TMPDIR/release"
    local _i=0
    while (( _i < 50 )) && ! grep -q 'ASYNC_KEY=fresh' "$TAC_CACHE_DIR/tac_win_api_keys" 2>/dev/null
    do
        sleep 0.1
        _i=$(( _i + 1 ))
    done
    grep -q 'ASYNC_KEY=fresh' "$TAC_CACHE_DIR/tac_win_api_keys"
}

@test "shell start: --async leaves a FRESH cache alone and starts no pwsh (v68)" {
    # The control for the case above: the fork is for a DUE refresh, not for every shell.
    # What this catches: an --async branch placed before the freshness test, which would
    # launch pwsh.exe on every shell start — the 1-2 s-per-shell cost v7/v8 of the vault
    # loader removed, and a stampede of interop starts on a box opening several tabs.
    local _log="$TAC_TEST_TMPDIR/pwsh_calls.log"
    __mock_command_local pwsh.exe "echo called >> '$_log'; printf '%s\\n' 'ASYNC_KEY=fresh'"
    printf 'export ASYNC_KEY=fresh\n' > "$TAC_CACHE_DIR/tac_win_api_keys"
    chmod 600 "$TAC_CACHE_DIR/tac_win_api_keys"
    unset ASYNC_KEY

    local rc=0
    __bridge_windows_api_keys --async || rc=$?
    [ "$rc" -eq 0 ]
    [ "${ASYNC_KEY:-}" = "fresh" ]
    [ ! -e "$_log" ]
}

@test "import-windows-env resolves PowerShell through PATH, not a hardcoded per-machine path" {
    # What this catches: tools/import-windows-env.sh searched /mnt/c/Program Files/PowerShell/7/
    # pwsh.exe FIRST. Measured 2026-11-07 on this box: that path does not exist, so every run
    # silently fell through to Windows PowerShell 5.1 and the pwsh.exe the repo actually maintains
    # (the ~/.local/bin shim, reached through PATH) was never consulted. Before the fix this test
    # is red twice over: the mock never runs, and on a box with no /mnt/c the run fails outright.
    local _log="$TAC_TEST_TMPDIR/import_pwsh_calls.log"
    __mock_command_local pwsh.exe "echo \"IMPORT_CALL: \$*\" >> \"$_log\"; printf '%s' '{\"WIN_API_KEY\":\"from-path\"}'"

    local _out="$TAC_TEST_TMPDIR/imported.env"
    run "$REPO_ROOT/tools/import-windows-env.sh" "$_out" WIN_API_KEY
    [ "$status" -eq 0 ]

    # The PATH mock answered at all — the hardcoded candidate list never touched PATH.
    [ -s "$_log" ]
    # Its JSON reached the output, so the interpreter that ran is the PATH one.
    grep -qx 'WIN_API_KEY=from-path' "$_out"
    # The output file holds credentials.
    [ "$(stat -c '%a' "$_out")" = "600" ]
}
