#!/usr/bin/env bats
# ==============================================================================
# Unit — local vendor patches are visible where a human actually looks
# ==============================================================================
# ~/.local/bin/qwen-guard-patch.sh relaxes the daemon's read-only-git allowlist in
# the bundled guard chunks, and every IDE-companion update reverts it — so a cron
# watchdog re-applies it. On 2026-09-27 the watchdog detected the 0.24.6 reversion
# for fifteen hours (30 consecutive runs, 04:47:01 → 19:17:02) and could not repair
# it: the new chunk spelling defeated the patcher's exact-match anchor. Every one of
# those runs ended with exit 0, and this box has no mail transport at all, so the
# report went to a log nobody reads and reached nobody. Detection that cannot be
# delivered is not detection, so `oc health` now shows the state too.
#
# The SECOND patch in this file (2026-09-30) is the same class of thing: the VS Code
# Python extension's pytest wrapper is patched to record every Testing run, and an
# extension update replaces the wrapper and reverts that too. It shares this suite
# deliberately — same failure shape, same row contract, and a NEW tests/unit file
# would not run in CI at all without being named by literal path in a workflow.
#
# What each group is for:
#   * the three states of the helper — the expected values come from the criterion
#     "a reader can tell an unpatched box from a patched one", not from this
#     implementation: applied → APPLIED, cannot-patch → NOT APPLIED plus the way
#     back, no local patch at all → not an error on a box that never had one;
#   * the WIRING, in BOTH branches — the enhanced-checker branch returns before the
#     fallback rows, so a call wired only below it is dead code on a box that has the
#     checker (the same trap the gh-keyring row's own note records);
#   * --json stays clear of the row, as it does for the other forensic row.
#
# Hermetic: the patcher is a stub in the sandbox HOME. No chunk is read or patched,
# and the real ~/.local/bin/qwen-guard-patch.sh is never executed.
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export HOME="$BATS_TEST_TMPDIR/home"
    mkdir -p "$HOME"

    # shellcheck source=scripts/01-constants.sh
    source "$REPO_ROOT/scripts/01-constants.sh"
    # shellcheck source=scripts/02-error-handling.sh
    source "$REPO_ROOT/scripts/02-error-handling.sh"
    # shellcheck source=scripts/03-design-tokens.sh
    source "$REPO_ROOT/scripts/03-design-tokens.sh"
    # shellcheck source=scripts/05-ui-engine.sh
    source "$REPO_ROOT/scripts/05-ui-engine.sh"
    # shellcheck source=scripts/09e-oc-health.sh
    source "$REPO_ROOT/scripts/09e-oc-health.sh"

    # oc-health's "Token-less gh" forensic row scans the REAL user journal
    # (`journalctl --user --since '7 days ago'`).  Measured 2026-10-19 on this box that read is
    # 323,118 lines / 87 s on its own, and it put this suite's two wiring cases at 233 s — inside
    # the 300 s bridge bound alone, and OVER it under suite load (two timeouts in a Testing run).
    # Nothing here asserts that row, and a unit suite reading the machine's journal is not the
    # hermetic harness its header claims, so the scan is stubbed.  Defined AFTER the sources, so
    # the module's `journalctl …` calls resolve to this function rather than to the binary.
    journalctl() { return 0; }
}

# A patcher stub that reports like the real one and exits with the code under test.
stub_patcher() {
    mkdir -p "$HOME/.local/bin"
    cat > "$HOME/.local/bin/qwen-guard-patch.sh" <<MOCK
#!/usr/bin/env bash
echo "  ok       daemon-git-worktree-guard-STUB.js (patch already applied)"
exit $1
MOCK
    chmod +x "$HOME/.local/bin/qwen-guard-patch.sh"
}

@test "guard patch: a patched box reports APPLIED" {
    stub_patcher 0

    run __oc_guard_patch_state
    [ "$status" -eq 0 ]
    [[ "$output" == *"Daemon guard patch"* ]]
    [[ "$output" == *"[APPLIED]"* ]]
    [[ "$output" != *"NOT APPLIED"* ]]
}

@test "guard patch: an unpatched box says so, and names the way back" {
    stub_patcher 1

    run __oc_guard_patch_state
    [ "$status" -eq 0 ]
    [[ "$output" == *"[NOT APPLIED]"* ]]
    # The three things a reader needs to act: what was refused (the patcher's own
    # first line), how to re-apply it, and where the self-heal recorded its attempts.
    [[ "$output" == *"daemon-git-worktree-guard-STUB.js"* ]]
    [[ "$output" == *"qwen-guard-patch.sh re-applies it"* ]]
    [[ "$output" == *"selfheal.log"* ]]
}

@test "guard patch: a box without the local patch is reported, not treated as broken" {
    # No stub: the patcher is absent, which is a legitimate state (the patch is a
    # local choice, not upstream behaviour) — so the row must not read as a fault.
    [ ! -e "$HOME/.local/bin/qwen-guard-patch.sh" ]

    run __oc_guard_patch_state
    [ "$status" -eq 0 ]
    [[ "$output" == *"[not installed]"* ]]
    [[ "$output" != *"NOT APPLIED"* ]]
}

@test "guard patch: the row prints on the fallback path too" {
    # No checker in the sandbox HOME, so oc-health takes its fallback path. That is NOT
    # the path this box takes — install.sh links the checker into place, so the enhanced
    # branch pinned above is the live one here. __test_port comes from 06-hooks, which
    # this harness does not carry, so it is stubbed; the assertion is about OUR row.
    __test_port() { return 0; }
    # `oc-health` reads this flag before it prints any row, and the harness does not
    # carry the module that sets it; without it the fallback reports "NOT INSTALLED"
    # and returns, which is a different test.
    export __TAC_OPENCLAW_OK=1

    run oc-health
    [[ "$output" == *"Gateway Port"* ]]
    [[ "$output" == *"Daemon guard patch"* ]]
}

@test "guard patch: the row is wired into the enhanced-checker branch as well" {
    # That branch RETURNS before the fallback rows, so a call wired only below it is
    # dead code on every box where the checker exists. Running the real function
    # against a stub checker is what pins the wiring; the helper's own cases cannot
    # see it.
    mkdir -p "$HOME/.openclaw/workspace/scripts"
    cat > "$HOME/.openclaw/workspace/scripts/oc-health-check.py" <<'PYSTUB'
print("STUB-ENHANCED-CHECKER")
PYSTUB
    export TAC_PYTHON="${TAC_PYTHON:-python3}"
    stub_patcher 1

    run oc-health
    [[ "$output" == *"STUB-ENHANCED-CHECKER"* ]]
    [[ "$output" == *"Daemon guard patch"* ]]
    [[ "$output" == *"[NOT APPLIED]"* ]]
}

@test "guard patch: --json stays clear of the row" {
    mkdir -p "$HOME/.openclaw/workspace/scripts"
    cat > "$HOME/.openclaw/workspace/scripts/oc-health-check.py" <<'PYSTUB'
print('{"checks": []}')
PYSTUB
    export TAC_PYTHON="${TAC_PYTHON:-python3}"

    run oc-health --json
    [[ "$output" != *"Daemon guard patch"* ]]
}

# ==============================================================================
# Gateway health: the lifecycle verdict is FORWARDED, not re-derived
# ==============================================================================
# `oc health` and `so` disagreed about one moment (2026-10-06): the checker probed
# /health without the lifecycle verdict `so` acts on, so a bound-but-not-serving
# Gateway during its cold start read FAIL while `so` read STARTING. The fix lives in
# the WIRING — `oc-health` must hand the checker `__so_gateway_phase`'s answer, or
# the checker silently falls back to its weaker unit+port+age evidence and the two
# commands re-diverge. A stub checker that echoes the variable is what pins it.
#
# The SECOND string (2026-10-07) is the post-bind evidence: `__so_gateway_bound_age`'s
# answer, which is what tells a listener that JUST bound from one bound and dark for
# minutes (the checker's STALLED row). It travels the same way, and a harness without
# 09a forwards empty — which the checker reads as "no post-bind evidence" rather than
# inventing an age. Both are echoed and pinned here.
gateway_phase_echo_checker() {
    mkdir -p "$HOME/.openclaw/workspace/scripts"
    cat > "$HOME/.openclaw/workspace/scripts/oc-health-check.py" <<'PYSTUB'
import os
print("PHASE=" + os.environ.get("OC_HEALTH_GATEWAY_PHASE", "<unset>"))
print("BINDAGE=" + os.environ.get("OC_HEALTH_GATEWAY_BOUND_AGE_S", "<unset>"))
PYSTUB
    export TAC_PYTHON="${TAC_PYTHON:-python3}"
}

@test "gateway health: so's lifecycle verdict reaches the enhanced checker" {
    gateway_phase_echo_checker
    # 09a-oc-gateway.sh is not sourced in this harness, so stand the classifier in.
    __so_gateway_phase() { printf 'starting\n'; }
    __so_gateway_bound_age() { printf '258\n'; }

    # --json skips the human-only watch rows (the journal-scanning ones are slow on
    # a box with a large journal); the phase wiring is identical in every mode.
    run oc-health --json
    [[ "$output" == *"PHASE=starting"* ]]
    [[ "$output" == *"BINDAGE=258"* ]]
}

@test "gateway health: a harness without the classifier forwards empty verdicts" {
    # __so_gateway_phase is absent here; the checker's own fallback must take over
    # rather than the variable being invented or the row disappearing.
    gateway_phase_echo_checker
    run declare -F __so_gateway_phase
    [ "$status" -ne 0 ]

    run oc-health --json
    [[ "$output" == *"PHASE="* ]]
    [[ "$output" != *"PHASE=starting"* ]]
    # The post-bind string is forwarded the same way: empty, never invented.
    [[ "$output" == *"BINDAGE="* ]]
    [[ "$output" != *"BINDAGE=258"* ]]
}

# ------------------------------------------------------------------------------
# `oc doctor-local` is the checker's OTHER consumer, and it reads the exit code.
#
# WHY THIS EXISTS: the first version branched on `!= 0`, so a stalled gateway (rc 5 —
# exit-code contract, scripts/oc-health-check.py::EXIT_BY_SUMMARY) took the FAILURE
# branch: it discarded the whole JSON and reported gateway health as "unknown", which
# is the wrong outcome these cases are named for.  The three codes now mean the same
# thing in both commands — 0 clean, 5 stalled (alert, do not restart), 1 any other
# issue (repair or restart is legitimate) — so a consumer of either can tell the two
# apart, which is the whole point of giving `stalled` its own code.
#
# The harness: 33's setup already sources 01/02/03/05/09e with a sandboxed HOME, and
# 11a is sourced HERE for `__llm_json_escape` (the json field must be readable, since
# that is the only channel in --json mode — `__oc_note` is silent there).  Every probe
# is stubbed AFTER the sources, module-locally, so no live gateway, port or config is
# touched.  `oc-health` is a shell FUNCTION here: the consumer calls it as one.
doctor_local_prelude() {
    # shellcheck source=scripts/11a-llm-registry.sh
    source "$REPO_ROOT/scripts/11a-llm-registry.sh"
    export __TAC_OPENCLAW_OK=1 LLM_SERVICE_PORT=18081 OC_PORT=18789
    export TAC_CACHE_DIR="$BATS_TEST_TMPDIR/tac-cache" OC_ROOT="$BATS_TEST_TMPDIR/oc"
    mkdir -p "$TAC_CACHE_DIR" "$OC_ROOT"
    : > "$TAC_CACHE_DIR/tac_win_api_keys"
    printf '%s\n' '{}' > "$OC_ROOT/openclaw.json"
    __test_port() { return 0; }
    __llm_is_healthy() { return 0; }
    __llm_active_entry() { printf '%s\n' '1|Model One|model-one.gguf'; }
    openclaw() { printf '{"local":{"baseUrl":"http://127.0.0.1:%s/v1"}}\n' "$LLM_SERVICE_PORT"; }
}

# A checker stub that answers like the real one for a given status/code pair.  The two
# values are GLOBALS, not locals of this helper: bash closes over variables dynamically,
# so a `local` here would be gone by the time `oc-doctor-local` actually calls the stub
# (and naming one `status` would collide with bats' own `$status`).
STUB_OC_HEALTH_STATUS=""
STUB_OC_HEALTH_RC=0
stub_oc_health() {
    STUB_OC_HEALTH_STATUS="$1"
    STUB_OC_HEALTH_RC="$2"
    oc-health() {
        printf '{"checks":[{"name":"gateway_health","status":"%s","message":"gateway health: %s"}]}\n' \
            "$STUB_OC_HEALTH_STATUS" "$STUB_OC_HEALTH_STATUS"
        return "$STUB_OC_HEALTH_RC"
    }
}

@test "oc doctor-local: a stalled gateway reads STALLED from the code, not 'unknown', and exits 5" {
    doctor_local_prelude
    stub_oc_health stalled 5

    run oc-doctor-local --json

    [ "$status" -eq 5 ] || { echo "a stall exited $status, not 5 (alert, do not restart)"; return 1; }
    # The wrong outcome this catches: the report being thrown away and the state flattened.
    [[ "$output" == *'"gateway_health":"stalled"'* ]] \
        || { echo "the json field does not carry the stall: $output"; return 1; }
    [[ "$output" != *'"gateway_health":"unknown"'* ]] \
        || { echo "the stall was flattened to 'unknown'"; return 1; }
    # A stall is not healthy, so it is still counted as an issue.
    [[ "$output" == *'"issues":1'* ]] \
        || { echo "the stall was not counted as an issue: $output"; return 1; }
}

@test "oc doctor-local: a stall is NAMED in human mode with the action it needs" {
    doctor_local_prelude
    stub_oc_health stalled 5

    run oc-doctor-local

    [ "$status" -eq 5 ]
    [[ "$output" == *"gateway stalled — alert, do not restart"* ]] \
        || { echo "human mode does not name the stall and its action: $output"; return 1; }
    [[ "$output" == *"Gateway Health"*"[STALLED]"* ]] \
        || { echo "the row does not read STALLED: $output"; return 1; }
}

@test "oc doctor-local: 0 clean and 1 for a genuine failure keep their meaning" {
    doctor_local_prelude

    # Clean: every probe healthy and the checker's own verdict is ok.
    stub_oc_health ok 0
    run oc-doctor-local --json
    [ "$status" -eq 0 ] || { echo "a clean run exited $status, not 0"; return 1; }
    [[ "$output" == *'"gateway_health":"ok"'* ]]
    [[ "$output" == *'"issues":0'* ]]

    # A genuine failure: the checker failed, so its report is unusable — "repair or
    # restart is legitimate" — and that must NOT be reported as a stall.
    stub_oc_health fail 1
    run oc-doctor-local --json
    [ "$status" -eq 1 ] || { echo "a genuine failure exited $status, not 1"; return 1; }
    [[ "$output" == *'"gateway_health":"unknown"'* ]]
}

# ==============================================================================
# The second patch: the VS Code Testing results logger
# ==============================================================================
# Same contract, read from the patch tool's --check exit code: 0 patched, 1 a reverted
# copy, 2 no Python extension at all (not a fault), 3 the recorder file is missing.
# The stub is a FILE, not a function: the row runs the tool behind `timeout`, which
# EXECs its argument, so a shell function would never be reached.
stub_test_log_tool() {
    mkdir -p "$HOME/.local/bin"
    cat > "$HOME/.local/bin/vscode-pytest-log-patch.py" <<MOCK
#!/usr/bin/env bash
echo "  UNPATCHED  run_pytest_script.py"
exit $1
MOCK
    chmod +x "$HOME/.local/bin/vscode-pytest-log-patch.py"
}

@test "test log patch: a patched box reports APPLIED" {
    stub_test_log_tool 0

    run __oc_vscode_pytest_log_state
    [ "$status" -eq 0 ]
    [[ "$output" == *"Test log patch"* ]]
    [[ "$output" == *"[APPLIED]"* ]]
    [[ "$output" != *"NOT APPLIED"* ]]
}

@test "test log patch: a reverted patch blames the extension update, and names the way back" {
    stub_test_log_tool 1

    run __oc_vscode_pytest_log_state
    [ "$status" -eq 0 ]
    [[ "$output" == *"[NOT APPLIED - an extension update reverts this]"* ]]
    # The reader needs the check's own words and the command that re-applies it —
    # naming an update without a remedy is the 2026-09-27 failure this file records.
    [[ "$output" == *"UNPATCHED"* ]]
    [[ "$output" == *"vscode-pytest-log-patch.py --apply re-applies it"* ]]
}

@test "test log patch: a box with no Python extension is reported, not treated as broken" {
    stub_test_log_tool 2

    run __oc_vscode_pytest_log_state
    [ "$status" -eq 0 ]
    [[ "$output" == *"[no Python extension installed]"* ]]
    [[ "$output" != *"NOT APPLIED"* ]]
}

@test "test log patch: a missing recorder is named as itself, not as an update reversion" {
    # Exit 3 is a different fault with a different remedy (restore the file), so the
    # row must not send the reader to re-apply a patch that is already applied.
    stub_test_log_tool 3

    run __oc_vscode_pytest_log_state
    [ "$status" -eq 0 ]
    [[ "$output" == *"[NOT APPLIED - the recorder is missing]"* ]]
    [[ "$output" != *"extension update"* ]]
}

@test "test log patch: a box without the tool at all is reported, not treated as broken" {
    [ ! -e "$HOME/.local/bin/vscode-pytest-log-patch.py" ]

    run __oc_vscode_pytest_log_state
    [ "$status" -eq 0 ]
    [[ "$output" == *"[not installed]"* ]]
    [[ "$output" != *"NOT APPLIED"* ]]
}

@test "test log patch: the row is wired into the enhanced-checker branch as well" {
    mkdir -p "$HOME/.openclaw/workspace/scripts"
    cat > "$HOME/.openclaw/workspace/scripts/oc-health-check.py" <<'PYSTUB'
print("STUB-ENHANCED-CHECKER")
PYSTUB
    export TAC_PYTHON="${TAC_PYTHON:-python3}"
    stub_test_log_tool 1

    run oc-health
    [[ "$output" == *"STUB-ENHANCED-CHECKER"* ]]
    [[ "$output" == *"Test log patch"* ]]
    [[ "$output" == *"[NOT APPLIED"* ]]
}

@test "test log patch: --json stays clear of the row" {
    mkdir -p "$HOME/.openclaw/workspace/scripts"
    cat > "$HOME/.openclaw/workspace/scripts/oc-health-check.py" <<'PYSTUB'
print('{"checks": []}')
PYSTUB
    export TAC_PYTHON="${TAC_PYTHON:-python3}"

    run oc-health --json
    [[ "$output" != *"Test log patch"* ]]
}
# ==============================================================================
# The markdownlint shim: a full-config --fix must fail closed
# ==============================================================================
# The criterion is the shim's own CONTRACT block (bin/markdownlint): a full-config
# --fix is refused before anything else happens, the fixable config passes through,
# reporting is never restricted, and MARKDOWNLINT_ALLOW_FULL_FIX=1 is the stated
# escape.  Measured 2026-09-30, a full-config fix rewrote a quoted "+ …" to "- …"
# (MD004), and turned a wrapped "#144627/…" into a heading (MD018) — then linted
# clean, so a green exit code was no evidence the text survived.
#
# MARKDOWNLINT_REAL exists so a pass-through case can point at a stub: CI has no
# linuxbrew linter, and an assertion about pass-through must not depend on one
# being installed.  The refusal case deliberately does NOT set it — refusing must
# need no linter at all.
stub_linter() {
    cat > "$BATS_TEST_TMPDIR/linter-stub" <<'MOCK'
#!/usr/bin/env bash
printf 'STUB-LINTER %s\n' "$*"
exit 0
MOCK
    chmod +x "$BATS_TEST_TMPDIR/linter-stub"
    printf '%s' "$BATS_TEST_TMPDIR/linter-stub"
}

@test "markdownlint shim: a full-config --fix is refused, and nothing is written" {
    printf '%s\n' 'a note with trailing spaces   ' > "$BATS_TEST_TMPDIR/note.md"
    local before
    before="$(cat "$BATS_TEST_TMPDIR/note.md")"

    run "$REPO_ROOT/bin/markdownlint" --config "$REPO_ROOT/.markdownlint.json" --fix "$BATS_TEST_TMPDIR/note.md"

    [ "$status" -eq 2 ]
    [[ "$output" == *"not proved whitespace-only (FULL)"* ]]
    [[ "$output" == *"markdownlint-fixable.jsonc"* ]]
    [ "$(cat "$BATS_TEST_TMPDIR/note.md")" = "$before" ]
}

@test "markdownlint shim: a config that never says default:false is FULL and refused" {
    # THE POINT OF THE CONTENT CHECK, and its inverse is the bug it replaces: a config listing
    # only per-rule overrides leaves every other rule ON, so treating a missing "default" as
    # restricted would admit a fix under MD004/MD018 — the very rewriters this gate exists to
    # stop.  Measured 2026-12-10: the first content-based draft let this config through.
    printf '%s\n' '{ "MD013": false }' > "$BATS_TEST_TMPDIR/no-default.json"
    printf '%s\n' 'a note with trailing spaces   ' > "$BATS_TEST_TMPDIR/note.md"
    local before
    before="$(cat "$BATS_TEST_TMPDIR/note.md")"

    run env -u MARKDOWNLINT_ALLOW_FULL_FIX "$REPO_ROOT/bin/markdownlint" \
        --config "$BATS_TEST_TMPDIR/no-default.json" --fix "$BATS_TEST_TMPDIR/note.md"

    [ "$status" -eq 2 ]
    [[ "$output" == *"not proved whitespace-only (FULL)"* ]]
    [ "$(cat "$BATS_TEST_TMPDIR/note.md")" = "$before" ]
}

@test "markdownlint shim: a whitespace-only config passes the gate" {
    # A config may now name only the whitespace rules and be allowed under a path that is not
    # the blessed one — the restriction the old path-only rule imposed and this change lifts.
    printf '%s\n' '{ "default": false, "MD012": true }' > "$BATS_TEST_TMPDIR/ws.json"
    local stub
    stub="$(stub_linter)"

    run env MARKDOWNLINT_REAL="$stub" "$REPO_ROOT/bin/markdownlint" \
        --config "$BATS_TEST_TMPDIR/ws.json" --fix "$BATS_TEST_TMPDIR/note.md"

    [ "$status" -eq 0 ]
    [[ "$output" == *"STUB-LINTER"* ]]
}

@test "markdownlint shim: a whitespace-only config plus a text rewriter is refused" {
    printf '%s\n' '{ "default": false, "MD012": true, "MD004": true }' > "$BATS_TEST_TMPDIR/ws-md004.json"
    local stub
    stub="$(stub_linter)"

    run env MARKDOWNLINT_REAL="$stub" "$REPO_ROOT/bin/markdownlint" \
        --config "$BATS_TEST_TMPDIR/ws-md004.json" --fix "$BATS_TEST_TMPDIR/note.md"

    [ "$status" -eq 2 ]
    [[ "$output" == *"not proved whitespace-only (FULL)"* ]]
}

@test "markdownlint shim: the fixable config passes through to the linter" {
    mkdir -p "$HOME/.qwen"
    : > "$HOME/.qwen/.markdownlint-fixable.jsonc"
    local stub
    stub="$(stub_linter)"

    run env MARKDOWNLINT_REAL="$stub" "$REPO_ROOT/bin/markdownlint" \
        --config "$HOME/.qwen/.markdownlint-fixable.jsonc" --fix "$BATS_TEST_TMPDIR/note.md"

    [ "$status" -eq 0 ]
    [[ "$output" == *"STUB-LINTER"* ]]
}

@test "markdownlint shim: reporting is never restricted - no --fix passes through" {
    local stub
    stub="$(stub_linter)"

    run env MARKDOWNLINT_REAL="$stub" "$REPO_ROOT/bin/markdownlint" \
        --config /any/other/config.json "$BATS_TEST_TMPDIR/note.md"

    [ "$status" -eq 0 ]
    [[ "$output" == *"STUB-LINTER"* ]]
}

@test "markdownlint shim: the stated override passes a full fix through" {
    local stub
    stub="$(stub_linter)"

    run env MARKDOWNLINT_ALLOW_FULL_FIX=1 MARKDOWNLINT_REAL="$stub" \
        "$REPO_ROOT/bin/markdownlint" --config /any/other/config.json --fix "$BATS_TEST_TMPDIR/note.md"

    [ "$status" -eq 0 ]
    [[ "$output" == *"STUB-LINTER"* ]]
}

# ==============================================================================
# The self-heal tick's SIXTH tool: the plugin-skill hardlink (2026-10-10)
# ==============================================================================
# Wayne 2026-10-10: "do A".  OpenClaw's plugin-admission capture hardlinks the installed
# plugin into tmp/plugin-captures/…, so the plugin's SKILL.md carries nlink>1 and the
# skills loader refuses any file with nlink>1 (rejectHardlinks) — the skill is silently
# absent and every catalog logs "path must not be hardlinked" (openclaw/openclaw#167991).
# The tick must PROBE ~/.openclaw/scripts/skill-denlink.sh by its own boolean --check and
# re-apply it with --apply, on the four older patchers' pattern.
#
# What this case is for, and what it is NOT.  It is a REGRESSION NET for the wiring — it
# fails if a future edit drops the sixth tool from the tick, the role 38-heavy-job's case 7
# plays for its entry-point list.  Being a static assertion, it cannot see a mutation the
# tool's own battery misses: the TOOL's behaviour lives where the tool lives, in
# ~/.openclaw/workspace/unit-test/test_skill_denlink.py, and this split keeps the case
# hermetic (it reads the tick's own text; no cross-repo path, no live tree).
@test "self-heal: the tick probes the plugin-skill denlink tool" {
    local sh="$REPO_ROOT/bin/qwen-guard-selfheal.sh"
    grep -q '^DENLINK="/home/wayne/.openclaw/scripts/skill-denlink.sh"' "$sh"
    grep -q 'needed+=(denlink)' "$sh"
    grep -q 'denlink) patch="\$DENLINK"; label="plugin-skill hardlink"; apply_args=(--apply)' "$sh"
}

# Wayne 2026-10-13: "wire the re-apply into the self-heal tick".  Every plugin
# install/update rewrites the installed agentmail extension's own dist/, reverting the
# local patch that trims the SDK export `markdownToText` out of
# dist/channel/src/inbound.js — measured three times on 2026-10-13, the last by
# `openclaw plugins update agentmail` at 23:30 BST, which is why a hand re-apply was not
# durable.  The tick must PROBE ~/.openclaw/scripts/agentmail-dist-patch.sh by its own
# rc-aware --check and re-apply it with --apply.
#
# Its --check is NOT boolean: rc 2 (the extension is not installed, or is a build the tool
# does not know) is a legitimate state — the upstream ladder's own third step REMOVES the
# plugin — so only rc 1 is auto-repairable and it is probed separately, on the test-log
# tool's pattern.
#
# What this case is for, and what it is NOT.  It is a REGRESSION NET for the wiring — it
# fails if a future edit drops the seventh tool from the tick, the role the denlink case
# above plays for the sixth.  Being a static assertion, it cannot see a mutation the
# tool's own battery misses: the TOOL's behaviour lives where the tool lives, in
# ~/.openclaw/workspace/unit-test/test_agentmail_dist_patch.py, and this split keeps the
# case hermetic (it reads the tick's own text; no cross-repo path, no live tree).
@test "self-heal: the tick probes the agentmail dist-patch tool" {
    local sh="$REPO_ROOT/bin/qwen-guard-selfheal.sh"
    grep -q '^AGENTMAIL="/home/wayne/.openclaw/scripts/agentmail-dist-patch.sh"' "$sh"
    grep -q 'needed+=(agentmail)' "$sh"
    grep -q 'agentmail) patch="\$AGENTMAIL"; label="agentmail dist patch"; apply_args=(--apply)' "$sh"
}

# The VS Code BATS panel's spawn carries `timeout: 1e4`, so NODE kills every run at 10 s;
# bats's EXIT trap then deletes its run dir under live children, and the remaining cases
# fail at `source` with "bats.<pid>.src: No such file or directory".  Measured 2026-11-04
# 22:16 GMT: 70 cases reported as errors in one sweep, and a killed suite still running two
# hours after its run ended.  The patcher exists (tools/vscode-bats-timeout/, its own
# battery is 76-vscode-bats-timeout-patch.bats) but had been applied BY HAND at 17:13
# against a host activated at 16:30, so nothing repaired it and nothing told the operator
# that a reload was owed.  The tick must probe the installed copy and re-apply it.
#
# Its --check is NOT boolean either: rc 2 (no extension installed) is a legitimate state,
# and rc 3 (a bundle shape the tool does not recognise) cannot be repaired by --apply at
# all, so only rc 1 is queued for repair and rc 3 is reported.
#
# What this case is for, and what it is NOT.  It is a REGRESSION NET for the wiring — it
# fails if a future edit drops the eighth tool from the tick, the role the agentmail case
# above plays for the seventh.  Being a static assertion, it cannot see a mutation the
# tool's own battery misses: the TOOL's behaviour lives in
# tests/unit/76-vscode-bats-timeout-patch.bats, and this split keeps the case hermetic (it
# reads the tick's own text and install.sh's link line; no live bundle, no real ~/.local).
@test "self-heal: the tick probes the VS Code bats-timeout patcher" {
    local sh="$REPO_ROOT/bin/qwen-guard-selfheal.sh"
    local link='link "tools/vscode-bats-timeout/vscode-bats-timeout-patch.py"'
    grep -q '^BATSTIMEOUT="/home/wayne/.local/bin/vscode-bats-timeout-patch.py"' "$sh"
    grep -q 'needed+=(bats-timeout)' "$sh"
    grep -q 'bats-timeout) patch="\$BATSTIMEOUT"' "$sh"
    grep -q 'label="VS Code bats-timeout patch"; apply_args=(--apply)' "$sh"
    grep -q 'BATSTIMEOUT="\$QSH_TOOL_ROOT/vscode-bats-timeout-patch.py"' "$sh"
    grep -q "$link" "$REPO_ROOT/install.sh"
    grep -q "$link.*HOME/.local/bin/vscode-bats-timeout-patch.py" "$REPO_ROOT/install.sh"
}

# The bats-runner STUB answers $1 to --check until --apply is called, after which it answers
# 0 — it models a repair, so the tick's own `--check after` proves something.  Every argv is
# recorded, so "was it re-applied?" is read from the CALL, not from the log's wording.
batstimeout_exits() {
    cat >"$TOOLS/vscode-bats-timeout-patch.py" <<EOF
#!/usr/bin/env bash
printf 'called:%s\n' "\$*" >>"$BATS_TEST_TMPDIR/bats-calls"
case "\$*" in
  *--apply*) touch "$BATS_TEST_TMPDIR/bats-patched"; exit 0 ;;
esac
[[ -e "$BATS_TEST_TMPDIR/bats-patched" ]] && exit 0
exit $1
EOF
    chmod +x "$TOOLS/vscode-bats-timeout-patch.py"
}

@test "self-heal: a reverted bats-timeout patch is re-applied with --apply, and the reload is named" {
    # Catches: a tick that queues the tool but invokes it bare (the sibling tools with no
    # default action logged their usage text instead — measured 2026-10-07), and a repair
    # reported as done without the one step a cron tick cannot take: the extension host
    # keeps the old bundle in memory until the window is reloaded.
    witness_tools
    batstimeout_exits 1
    run_tick
    [ "$status" -eq 0 ]
    grep -q 'called:--apply' "$BATS_TEST_TMPDIR/bats-calls"
    grep -q 'VS Code bats-timeout patch was missing; re-applying' "$LOGS/selfheal.log"
    grep -q 'RELOAD REQUIRED' "$LOGS/selfheal.log"
}

@test "self-heal: no bats extension (rc 2) is quiet, not a repair queued every tick" {
    # Catches: treating "no extension installed" as a reversion.  That fires on every tick,
    # writes a log line each time and never clears — the shape this file refuses.
    witness_tools
    batstimeout_exits 2
    run_tick
    [ "$status" -eq 0 ]
    run grep -q -- '--apply' "$BATS_TEST_TMPDIR/bats-calls"
    [ "$status" -ne 0 ]
    [ ! -s "$LOGS/selfheal.log" ]
}

@test "self-heal: an unrecognised bats bundle (rc 3) is reported, never re-applied" {
    # Catches: retrying a repair --apply refuses (an upstream shape change must be read by
    # a human, not patched blind), and silence on that state.
    witness_tools
    batstimeout_exits 3
    run_tick
    [ "$status" -eq 1 ]
    run grep -q -- '--apply' "$BATS_TEST_TMPDIR/bats-calls"
    [ "$status" -ne 0 ]
    grep -q 'bundle is not a shape this tool' "$LOGS/selfheal.log"
    grep -q 'RELOAD the VS Code window' "$LOGS/selfheal.log"
}

# ==============================================================================
# The self-heal tick's WITNESS CLASSES (2026-10-25, T-JARVIS-094)
# ==============================================================================
# Measured 2026-10-25T09:23Z: the store witness read rc=3 (13 over-cap index lines across
# two stores, bad=0, every link resolving) and the tick exited 1 — the same code, and the
# same "tick exited 1" marker downstream, as a foreign bundle whose patch could not be
# re-applied.  One is an edit to a store line; the other is the fault the watchdog exists
# for, and while any store carries a long title a genuine revert is indistinguishable.
#
# These cases are BEHAVIOURAL, unlike the static wiring nets above: they run the REAL script
# with every probed tool relocated into a scratch directory (QSH_TOOL_ROOT) and the log
# redirected (QSH_LOG_DIR), so the class table is exercised end to end without touching a
# live bundle or the real ~/.local/share/qwen-guard/selfheal.log.  The tool paths are the
# tick's own test seam, added for this card; cron never sets it.
#
# What each case catches — the wrong outcome it exists to detect:
#   * rc=3 → exit 3 and a WITNESS-STORE-EDIT marker naming the edit remedy.  THE regression
#     this card was written for: an over-cap line borrowing the emergency's exit code.
#   * rc=1 → exit 1 and WITNESS-EMERGENCY.  Catches the opposite flattening — a "fix" that
#     lets a chopped link go out under the cosmetic class, or unreported.
#   * rc=2 → exit 1 and WITNESS-NO-STORE, naming the store path.  Catches both a fold-back
#     into the emergency class and the opposite error — silencing a witness that could not run.
#   * rc=0 → exit 0 and silence.  A CONTROL, not a regression case: it passes pre-fix too,
#     and exists so a table that starts reporting clean stores is caught.
#   * an unclassified rc → WITNESS-UNKNOWN-<n>, carrying the number.  Catches a catch-all
#     arm that drops the code the reader needs to look up.
#   * rc=3 is never queued for repair, and the marker stops on the next green tick.  Catches
#     "make rc=3 repairable" (an --apply cannot shorten an index line) and a marker that
#     outlives the condition it describes.
#   * a patch failure beside rc=3 → exit 1, not 3.  Catches a plain max() over the exit codes,
#     which would rank the cosmetic finding above the fault (3 > 1 numerically).
# ==============================================================================

# Every probed tool in one scratch directory, each reporting "already applied", so no
# re-apply is queued and each run below is decided by the witness alone.
witness_tools() {
    export TOOLS="$BATS_TEST_TMPDIR/tools" LOGS="$BATS_TEST_TMPDIR/logs"
    mkdir -p "$TOOLS" "$LOGS"
    local t
    for t in qwen-guard-patch.sh qwen-memory-index-patch.sh qwen-memory-style-patch.sh \
             workboard-commentcap-patch.sh workboard-proofcap-patch.sh \
             vscode-pytest-log-patch.py vscode-bats-timeout-patch.py skill-denlink.sh \
             agentmail-dist-patch.sh; do
        printf '#!/usr/bin/env bash\nexit 0\n' >"$TOOLS/$t"
        chmod +x "$TOOLS/$t"
    done
}

# The witness answers $1, and records the argv it was called with: a re-apply would appear
# as a second invocation (with --apply), which is how "not repairable" is proved rather than
# assumed.
witness_exits() {
    printf '#!/usr/bin/env bash\nprintf "called:%%s\\n" "$*" >>"%s/witness-calls"\nexit %s\n' \
        "$BATS_TEST_TMPDIR" "$1" >"$TOOLS/qwen-memory-index-check.py"
    chmod +x "$TOOLS/qwen-memory-index-check.py"
}

run_tick() {
    run env QSH_TOOL_ROOT="$TOOLS" QSH_LOG_DIR="$LOGS" bash "$REPO_ROOT/bin/qwen-guard-selfheal.sh"
}

@test "self-heal witness: rc=3 is its own STORE-EDIT class, not the emergency" {
    witness_tools
    witness_exits 3
    run_tick
    [ "$status" -eq 3 ]
    grep -q 'WITNESS-STORE-EDIT' "$LOGS/selfheal.log"
    grep -q 'edit that store line' "$LOGS/selfheal.log"
    ! grep -q 'WITNESS-EMERGENCY' "$LOGS/selfheal.log"
}

@test "self-heal witness: rc=1 keeps the EMERGENCY class and exit 1" {
    witness_tools
    witness_exits 1
    run_tick
    [ "$status" -eq 1 ]
    grep -q 'WITNESS-EMERGENCY' "$LOGS/selfheal.log"
    grep -q 'retiring pre-patch daemons' "$LOGS/selfheal.log"
    ! grep -q 'STORE-EDIT' "$LOGS/selfheal.log"
}

@test "self-heal witness: rc=2 keeps exit 1 under its own NO-STORE class" {
    witness_tools
    witness_exits 2
    run_tick
    # Same severity as before v11: a witness that could not run is not a clean tree and must
    # still page.  What changed is the class and the remedy, not the silence.
    [ "$status" -eq 1 ]
    grep -q 'WITNESS-NO-STORE' "$LOGS/selfheal.log"
    grep -q 'check the STORE PATH' "$LOGS/selfheal.log"
    ! grep -q 'WITNESS-EMERGENCY' "$LOGS/selfheal.log"
    ! grep -qi 'reboot' "$LOGS/selfheal.log"
}

@test "self-heal witness: rc=0 stays silent (control)" {
    witness_tools
    witness_exits 0
    run_tick
    [ "$status" -eq 0 ]
    [ ! -f "$LOGS/selfheal.log" ]
}

@test "self-heal witness: an unclassified rc carries its number into the marker" {
    witness_tools
    witness_exits 7
    run_tick
    [ "$status" -eq 1 ]
    grep -q 'WITNESS-UNKNOWN-7' "$LOGS/selfheal.log"
}

@test "self-heal witness: rc=3 is never queued for repair, and its marker stops on a green tick" {
    witness_tools
    witness_exits 3
    run_tick
    [ "$status" -eq 3 ]
    # Exactly one probe, with no arguments: the witness is never re-invoked with --apply.
    [ "$(wc -l <"$BATS_TEST_TMPDIR/witness-calls")" -eq 1 ]
    grep -qx 'called:' "$BATS_TEST_TMPDIR/witness-calls"
    # The clearing condition the marker names: the witness answers 0, and nothing more is
    # written.  A marker that outlived its condition would add a line here.
    local before
    before="$(wc -l <"$LOGS/selfheal.log")"
    witness_exits 0
    run_tick
    [ "$status" -eq 0 ]
    [ "$(wc -l <"$LOGS/selfheal.log")" -eq "$before" ]
}

@test "self-heal witness: a patch failure outranks a store edit (exit 1, not 3)" {
    witness_tools
    witness_exits 3
    # The guard patch never heals: its --check fails before and after the re-apply.
    printf '#!/usr/bin/env bash\nexit 1\n' >"$TOOLS/qwen-guard-patch.sh"
    chmod +x "$TOOLS/qwen-guard-patch.sh"
    run_tick
    [ "$status" -eq 1 ]
    grep -q 'STILL-NEEDS-ATTENTION' "$LOGS/selfheal.log"
    grep -q 'WITNESS-STORE-EDIT' "$LOGS/selfheal.log"
}

# ─────────────────────────────────────────────────────────────────────────────
# The tick is ARMED, not merely present
# ─────────────────────────────────────────────────────────────────────────────
# Measured 2026-11-05: the tick existed (v14) and install.sh linked it, but NOTHING
# ran it — the crontab it was designed around is absent on this box, and the installer
# armed no timers.  A companion update reverted the daemon guard and it stayed
# reverted until a human ran the patcher by hand.  These assertions are STATIC by
# design: a case that actually scheduled a unit would arm it on the test box.
@test "self-heal is armed: a shipped timer exists, and install.sh enables it" {
    local svc="$REPO_ROOT/systemd/qwen-guard-selfheal.service"
    local tmr="$REPO_ROOT/systemd/qwen-guard-selfheal.timer"
    [ -f "$svc" ]
    [ -f "$tmr" ]
    grep -qx 'ExecStart=%h/.local/bin/qwen-guard-selfheal.sh' "$svc"
    grep -qF 'OnCalendar=*:17,47' "$tmr"
    grep -qx 'Unit=qwen-guard-selfheal.service' "$tmr"
    grep -q 'enable --now qwen-guard-selfheal.timer' "$REPO_ROOT/install.sh"
}
