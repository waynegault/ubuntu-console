#!/usr/bin/env bats
# =============================================================================
# Bare-PATH entry points (2026-12-22). jq and shellcheck live only in
# ~/.local/bin on the ASUS box, so any entry point reached from cron, a
# systemd unit, or an agent shell with PATH=/usr/bin:/bin is one ambient
# assumption away from "[jq missing]" or a lint that cannot find its pin —
# the same defect class three times. This suite pins the systemic rule:
# key entry points answer --help cleanly (rc 0, usage, no side effects)
# under env -i PATH=/usr/bin:/bin, and the constants loader puts
# ~/.local/bin back on PATH so user-installed tools resolve.
# =============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    TMP="$(mktemp -d)"
    export HOME="$TMP/home"
    mkdir -p "$HOME"
}

teardown() {
    rm -rf "$TMP"
}

@test "bare PATH: key entry points answer --help with rc 0 and usage" {
    local entry
    for entry in \
        bin/tac-exec \
        bin/basalt-lane.sh \
        bin/bench-rows.sh \
        bin/heavy-job \
        bin/llama-lane-arbiter.sh \
        bin/fleet-model.sh \
        bin/gpu-busy.sh \
        bin/llama-watchdog.sh \
        scripts/check-ctx-profile.sh \
        tools/lint.sh \
        tools/check-contracts.sh \
        tools/count-ratchet.sh \
        tools/docs-sync-check.sh
    do
        run env -i HOME="$HOME" PATH=/usr/bin:/bin \
            timeout 15 bash "$REPO_ROOT/$entry" --help
        [ "$status" -eq 0 ] \
            || { echo "$entry --help rc=$status under bare PATH: $output"; return 1; }
        grep -qi 'usage' <<< "$output" \
            || { echo "$entry --help printed no usage: $output"; return 1; }
    done
}

@test "bare PATH: constants loader restores ~/.local/bin tool resolution" {
    # jq/shellcheck shape: installed only under ~/.local/bin. Sourcing the
    # constants module (what tac-exec/env.sh do first) must make them
    # resolvable from a bare PATH, or every chat/lint path reports them
    # missing on a box where they are installed.
    mkdir -p "$HOME/.local/bin"
    printf '#!/bin/sh\necho stub-jq\n' > "$HOME/.local/bin/jq"
    printf '#!/bin/sh\necho stub-shellcheck\n' > "$HOME/.local/bin/shellcheck"
    chmod +x "$HOME/.local/bin/jq" "$HOME/.local/bin/shellcheck"
    run env -i HOME="$HOME" PATH=/usr/bin:/bin bash -c '
        source "$1/scripts/01-constants.sh" >/dev/null 2>&1
        command -v jq
        command -v shellcheck
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ] || { echo "bare-PATH resolution failed: $output"; return 1; }
    [[ "$output" == *"$HOME/.local/bin/jq"* ]] \
        || { echo "jq did not resolve from ~/.local/bin: $output"; return 1; }
    [[ "$output" == *"$HOME/.local/bin/shellcheck"* ]] \
        || { echo "shellcheck did not resolve from ~/.local/bin: $output"; return 1; }
}
