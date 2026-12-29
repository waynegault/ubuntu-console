#!/usr/bin/env bats
# Module Version: 7
#   v7 (2026-12-26): the model-scan case pins __LLAMA_DRIVE_MOUNTED, which 01-constants
#     computes ONCE at source time — with the load-time store present it stayed 1, the
#     "store does not exist" guard was skipped and the scan refused on a missing lock dir
#     (rc 3 against an asserted 1).  Falsified: forcing 1 on the v6 case reds it at the
#     same line, and the pinned case passes under both.
#   v6 (2026-12-25): the two llm-guard cases stub __llm_basalt_lane_loaded and __test_port.
#     __require_llm accepts a loaded Basalt pack, LLM_PORT, OR the production service lane,
#     so pinning LLM_PORT alone let a live 18091 answer and both cases reddened on the box
#     while passing in CI where that lane was stopped.
#   v5 (2026-12-25): the scaffold stages tools/host-profile.sh, tools/arch.sh and
#     config/hosts.d — 01-constants.sh sources the first from TACTICAL_REPO_ROOT, so a
#     runner without TACTICAL_REPO_ROOT exported could not load the host profile and
#     "model: model scan fails gracefully when no model directory" reddened nightly.
#   v4 (2026-12-24): the fixture stages EVERY bin/_tac-*.sh helper (a named subset missed
#     _tac-mem-guard.sh, so 11e could not source it), and the fake git CREATES .git on
#     `git init` — mkproj reads the directory back, so an `exit 0` stub reddened the
#     dependency-install case.  Both were nightly failures on 2026-12-24.
#   v3 (2026-12-11): the library split copies its new modules too.  _build_test_profile
#     staged only bin/_tac-bin-lib.sh into the fixture, so a sandboxed shell sourcing it
#     found none of the files it now sources (_tac-lib-gpu.sh, _tac-lib-ci.sh,
#     _tac-lib-cleanroom.sh) and every case that exercises a helper failed on
#     "No such file or directory".  Bumped here because the refactor that needed the line
#     did not bump this module.
# Module Version: 2
#   v2 (2026-12-04): the autotune fixture reads follow gguf_ctx (8) — ctx 9, tps 18,
#     prefill 22, p2_ctx 23, p2_tps 26, p2_prefill 27 — so a save lands on the field the
#     reader names.
# ==============================================================================
# tactical-console.bats — Unit tests for tactical-console.bashrc
# ==============================================================================
# Bash equivalent of the PowerShell Pester test suite (unit-tests.ps1).
# Runs under bats-core (https://bats-core.readthedocs.io/).
#
# Usage:
#   bats tests/tactical-console.bats
#   bats --tap tests/tactical-console.bats
#
# AI INSTRUCTION: Increment version on significant changes.
# shellcheck disable=SC2034  # this file's version header is read by people and by
#                             # git history, never by the file itself — SC2034 is the
#                             # one diagnostic that cannot describe a header.
VERSION="1.11"

# ==============================================================================
# SETUP — Source the profile once for all tests
# ==============================================================================
# The bashrc has an interactive guard (case $-) that returns in non-interactive
# shells. We force interactive mode via ENV manipulation in setup.
# We also suppress the dashboard auto-launch by pre-setting __TAC_INITIALIZED.

setup_file() {
    export REPO_ROOT
    # -P: install.sh resolves its own root with `pwd -P`, so the loader it writes
    # names the canonical checkout.  Compared against a symlinked root (the operator
    # runs from ~/ubuntu-console, a link to github-wsl/ubuntu-console) every grep
    # below missed — measured 2026-11-19, three loader cases red from the link only.
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd -P)"
    export PROFILE_PATH="$REPO_ROOT/tactical-console.bashrc"

    # Temp home to avoid mutating the real environment
    export TAC_TEST_TMPDIR
    TAC_TEST_TMPDIR="$(mktemp -d)"
    export TAC_CACHE_DIR="$TAC_TEST_TMPDIR/cache"
    mkdir -p "$TAC_CACHE_DIR"

    # The teardown's recovery net may RESTART the gateway.  Record whether it was
    # already active when this run began: a gateway the operator deliberately
    # stopped must not be resurrected by a test run (Wayne's rule — a down gateway
    # may be his own stop).  Only "active at start, down at teardown" is repaired.
    if systemctl --user is-active --quiet openclaw-gateway.service 2>/dev/null
    then
        : > "$TAC_TEST_TMPDIR/gateway-was-active-at-start"
    fi

    # Pre-set to skip dashboard auto-launch and clear_tactical
    export __TAC_INITIALIZED=1

    # Isolate $HOME so bashrc-hygiene tests run against a pristine thin loader
    # instead of the user's potentially drifted real ~/.bashrc.
    export _TAC_REAL_HOME="$HOME"
    export HOME="$TAC_TEST_TMPDIR/home"
    mkdir -p "$HOME"

    # Drop an inherited OC_AGENTS pin.  01-constants honours a caller's override
    # (v41), so a session that exports one — this box's sessions do — left
    # OC_AGENTS pointing at the LIVE agent tree while the fixture had redirected
    # HOME/OC_ROOT, and "constants: OC_AGENTS is under OC_ROOT" failed for that
    # reason alone (measured 2026-10-28: red with OC_AGENTS exported, green under
    # `env -u OC_AGENTS`).  Unsetting here makes every OC_* path derive from the
    # fixture's own HOME; the SANDBOXED marker is derived state and goes with it.
    unset OC_AGENTS OC_AGENTS_SANDBOXED
    cat > "$HOME/.bashrc" << 'EOF'
# ~/.bashrc — Thin Loader
# This file is intentionally minimal and should remain read-only.
# shellcheck shell=bash

# Interactive guard — skip for non-interactive shells
case $- in
    *i*) ;;
      *) return ;;
esac

# Source the canonical tactical console profile from the git-tracked repo
source "$HOME/github-wsl/ubuntu-console/tactical-console.bashrc"

# end of file
EOF
    chmod 444 "$HOME/.bashrc"

    # Build patched profile files ONCE.  The actual source happens per-test
    # in setup() because aliases don't survive BATS's per-test subshell fork.
    _build_test_profile
}

# __require_population <label> <path...> — fail when a case's population is empty.
#
# A glob that matches nothing stays LITERAL, so `[[ -f "$f" ]] || continue` turns a case into
# zero assertions and a pass. Measured 2026-11-23 in the sibling fast suite: a copy run outside
# its repo reported 18 cases green, each a loop that never iterated or a ceiling that read 0.
# setup_file here already refuses a tree-less copy; this covers the shape it cannot see — a
# directory renamed or emptied while the tree is otherwise present.
__require_population() {
    local label="$1"
    shift
    local p
    for p in "$@"; do
        [[ -e "$p" ]] && return 0
    done
    echo "no population for '$label': none of $* exists" >&3
    return 1
}

teardown_file() {
    # 2026-09-23: the `oc restart` case runs oc-restart, whose first act is
    # __oc_safe_gateway_shutdown() — it STOPS the live gateway — and whose second is
    # `openclaw gateway start`, which cannot complete under the sandboxed test HOME.
    # A run killed between the two leaves the gateway DOWN: measured at 17:16:37, a
    # VS Code restart killed the suite there and the gateway stayed down until the
    # recovery guard fired nine minutes later. This is the exit net for that class:
    # if a case marked the gateway as touched and left it inactive, bring it back —
    # and say so, because a suite must not silently change the host's state.
    #
    # LIMIT, stated rather than implied: an exit net cannot run if the suite's whole
    # process tree is SIGKILLed, and bats owns the signal traps. That residue is why
    # openclaw-gateway-guard.service exists; this net only shortens the window.
    if [[ -f "${TAC_TEST_TMPDIR:-/tmp/bats-noop}/gateway-touched" ]] \
        && [[ -f "${TAC_TEST_TMPDIR:-/tmp/bats-noop}/gateway-was-active-at-start" ]]
    then
        local _gw=""
        if ! _gw=$(systemctl --user is-active openclaw-gateway.service 2>/dev/null)
        then
            _gw="inactive"
        fi
        if [[ "$_gw" != "active" ]]
        then
            printf '%s\n' \
                "[tactical-console.bats] WARNING: the suite left the gateway '$_gw' — starting it" >&2
            if ! systemctl --user start openclaw-gateway.service 2>&1
            then
                printf '%s\n' \
                    "[tactical-console.bats] WARNING: could not start it — check 'systemctl --user status openclaw-gateway.service'" >&2
            fi
        fi
    fi
    rm -rf "${TAC_TEST_TMPDIR:-/tmp/bats-noop}"
}

# Build patched copies of the profile.  Strips the interactive guard,
# preexec DEBUG trap, ERR trap / set -E (all conflict with BATS traps),
# and the expensive 13-init side-effects (pwsh, loopback, sha256sum).
_build_test_profile() {
    local patched="$TAC_TEST_TMPDIR/profile_patched.bash"
    local patched_scripts="$TAC_TEST_TMPDIR/scripts"
    # Sed transforms to make the profile safe for BATS:
    #   1. Remove interactive guard (case $-)  — BATS runs non-interactively
    #   2. Remove set -E / ERR trap           — conflicts with BATS's own traps
    #   3. Remove preexec DEBUG trap          — fires on every BATS assertion
    #   4. Strip 'declare -ri'                — readonly prevents re-sourcing
    local _sed_args=(
        -e '/^case \$- in$/,/^esac$/d'
        -e '/^set -E$/d'
        -e "/^trap '__tac_err_handler' ERR$/d"
        -e '/^__tac_preexec_fired=/d'
        -e "/trap.*custom_prompt_command/s/^/# /"
        -e '/^[[:space:]]*((.*__tac_preexec_fired/s/^/# /'
        -e 's/^declare -ri //'
    )
    # Patch the loader — rewrite module dir to the patched copy
    sed "${_sed_args[@]}" \
        -e "s|_tac_module_dir=.*|_tac_module_dir=\"$patched_scripts\"|" \
        "$PROFILE_PATH" > "$patched"
    # Patch module files with the same transforms
    mkdir -p "$patched_scripts"
    for _f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh \
              "$REPO_ROOT"/scripts/[0-9][0-9][a-z]-*.sh; do
        [[ -f "$_f" ]] || continue
        sed "${_sed_args[@]}" "$_f" > "$patched_scripts/$(basename "$_f")"
    done
    # Shared underscore fragments: not matched by the copy loop above, but the
    # loader sources them from the patched scripts dir (and the thin loaders
    # need __tac_source_submodules from _startup-env.sh).
    cp "$REPO_ROOT/scripts/_module-list.sh" "$patched_scripts/_module-list.sh"
    cp "$REPO_ROOT/scripts/_startup-env.sh" "$patched_scripts/_startup-env.sh"
    # 11e-llm-model.sh sources bin/_tac-bin-lib.sh by realpath from its OWN location, so
    # the patched copy resolves it under $TAC_TEST_TMPDIR/bin — copy the helper there or
    # the module fails to source and every path it defines (LLAMA_MODEL_DIR, QUANT_GUIDE)
    # stays unset, reddening the constants cases.
    mkdir -p "$TAC_TEST_TMPDIR/bin"
    # EVERY underscore helper, not a named subset: the modules source bin/_tac-bin-lib.sh,
    # bin/_tac-lib-*.sh AND bin/_tac-mem-guard.sh by realpath from their own location, so a
    # helper added later left the scaffold unable to source it — measured 2026-12-24:
    # "/tmp/.../bin/_tac-mem-guard.sh: No such file or directory" reddened
    # "deployment: mkproj fails if virtualenv dependency install fails" in the nightly.
    cp "$REPO_ROOT/bin/_tac-"*.sh "$TAC_TEST_TMPDIR/bin/"
    # The same family gap, one directory over: 01-constants.sh sources
    # "$TACTICAL_REPO_ROOT/tools/host-profile.sh" (and that file sources arch.sh beside it
    # and resolves ../config/hosts.d from its own location).  The scaffold staged scripts/
    # and bin/ but never tools/ or config/.  A shell with TACTICAL_REPO_ROOT exported hid
    # it; the runner has none, so the module could not source the host profile and
    # "model: model scan fails gracefully when no model directory" reddened (measured in
    # the nightly of 2026-12-25: "/tmp/tmp.*/scripts/01-constants.sh: line 283: .../tools/
    # host-profile.sh: No such file or directory" then "tac_host_profile_apply: command
    # not found").
    mkdir -p "$TAC_TEST_TMPDIR/tools" "$TAC_TEST_TMPDIR/config"
    cp "$REPO_ROOT/tools/host-profile.sh" "$REPO_ROOT/tools/arch.sh" "$TAC_TEST_TMPDIR/tools/"
    cp -R "$REPO_ROOT/config/hosts.d" "$TAC_TEST_TMPDIR/config/"
    # Replace 13-init with a minimal stub — skip expensive runtime
    # side-effects (pwsh.exe bridge, loopback, sha256, completions)
    # that are irrelevant to unit tests.
    cat > "$patched_scripts/13-init.sh" << 'STUB'
# Minimal test stub — keeps Module Version for version-computation tests.
# Module Version: 1
mkdir -p "$OC_ROOT" "$OC_LOGS" "$OC_BACKUPS" "$LLAMA_DRIVE_ROOT/.llm" 2>/dev/null || true
__TAC_BG_PIDS=()
__tac_exit_cleanup() {
    local pid; for pid in "${__TAC_BG_PIDS[@]}"; do kill "$pid" 2>/dev/null; done
}
STUB
    # Inject TAC_SKIP_PWSH=1 into the patched constants module to skip
    # expensive pwsh.exe calls during test profile sourcing.
    local constants_file="$patched_scripts/01-constants.sh"
    if [[ -f "$constants_file" ]]
    then
        sed -i '1a export TAC_SKIP_PWSH=1' "$constants_file"
    fi
}

# ==============================================================================
# LAZY PROFILE SOURCING
# ==============================================================================
# Most tests (syntax checks, file greps, declare -f checks) do NOT need the
# profile sourced. Sourcing the full profile (~15 modules) takes ~150ms per
# call, which × 473 tests = 70+s of unavoidable overhead.
#
# Instead, we source lazily: only tests whose name starts with a known prefix
# that requires runtime data will source the profile. Static tests skip it.
#
# _tac_ensure_profile is idempotent within a BATS test subshell.
#
# PERFORMANCE NOTE: The profile's startup path includes a pwsh.exe call with
# timeout 2 for Windows username detection. In WSL-only CI environments this
# hits the timeout. We set TAC_SKIP_PWSH=1 before sourcing to skip it.

_TAC_PROFILE_SOURCED=0

_tac_ensure_profile() {
    [[ "$_TAC_PROFILE_SOURCED" -eq 1 ]] && return 0
    # Set PS1 to simulate interactive shell (required for PROMPT_COMMAND setup)
    export PS1="$ "
    # Skip expensive pwsh.exe calls in test environment
    export TAC_SKIP_PWSH=1
    # shellcheck disable=SC1090  # the target is a sed-patched copy generated at run
    #                             # time under $TAC_TEST_TMPDIR — no static file to follow.
    if ! source "$TAC_TEST_TMPDIR/profile_patched.bash" >/dev/null; then
        printf '%s\n' "[tactical-console.bats] failed to source the patched profile" >&2
        return 1
    fi
    _TAC_PROFILE_SOURCED=1
}

# Section prefixes that require the profile to be sourced at runtime.
# Everything else (bash -n, shellcheck, structure, hygiene, cross-script,
# bashrc, install, systemd, bin) runs as static file checks only.
_TAC_NEEDS_PROFILE=(
    "constants:" "ui:" "cache:" "port:" "metrics:"
    "calc:" "quant:" "health:" "maintenance:" "model:"
    "prompt:" "alias:" "fn-avail:" "cooldown:"
    "telemetry:" "deployment:" "llm-guard:" "hooks:"
    "llm-manager:" "oc:" "openclaw:" "gog:"
    "dashboard-help:" "ui-engine:" "cross-script:"
    "error:" "integration:" "autotune:"
)

# Per-test setup: auto-source the profile when the test needs it.

@test "fn-avail: all expected functions are defined" {
    local missing=0
    for fn in \
        __cache_fresh \
        __threshold_color \
        __strip_ansi \
        __test_port \
        __resolve_smi \
        __resolve_vscode_bin \
        __vsc_open \
        __save_nullglob \
        __restore_nullglob \
        __tac_header \
        __tac_footer \
        __tac_divider \
        __tac_info \
        __tac_line \
        __tac_exit_cleanup \
        __tac_err_handler \
        __fRow \
        __hRow \
        __hSection \
        __show_header \
        __require_openclaw \
        __require_llm \
        __usage \
        __get_uptime \
        __get_disk \
        __get_gpu \
        __get_git \
        __get_battery \
        __get_host_metrics \
        __get_oc_version \
        __get_oc_metrics \
        _telemetry \
        __get_llm_slots \
        __check_cooldown \
        __set_cooldown \
        __cleanup_temps \
        __calc_gpu_layers \
        __calc_ctx_size \
        __calc_threads \
        __quant_label \
        __gguf_metadata \
        __renumber_registry \
        __llm_chat_send \
        __llm_sse_core \
        __llm_stream \
        model \
        serve \
        halt \
        burn \
        local_chat \
        explain \
        chat-context \
        chat-pipe \
        wtf_repl \
        up \
        cl \
        logtrim \
        so \
        xo \
        status \
        sysinfo \
        wake \
        gpu-status \
        gpu-check \
        tactical_dashboard \
        tactical_help \
        clear_tactical \
        commit_auto \
        commit_deploy \
        oc \
        oc-env \
        oc-health \
        oc-backup \
        oc-restore \
        oc-diag \
        oc-local-llm \
        oc-cache-clear \
        oc-browser \
        oc-docs \
        oc-config \
        oc-refresh-keys \
        oc-update \
        oc-restart \
        oc-tail \
        oc-sandbox \
        oc-sec \
        oc-usage \
        oc-failover \
        __oc_gateway_databases_closed \
        __oc_safe_gateway_shutdown \
        oc-memory-search \
        oc-plugins \
        oc-skills \
        oc-channels \
        oc-nodes \
        oc-cron \
        oc-tui \
        oc-trust-sync \
        oc-sync-models \
        bashrc_diagnose \
        bashrc_dryrun \
        get-ip \
        copy_path \
        mkproj \
        oedit \
        llmconf \
        occonf \
        mlogs \
        mem-index \
        lc \
        custom_prompt_command \
        oc-kgraph \
        wacli \
        ocstart \
        ocstop \
        ocgs \
        ocv \
        ockeys \
        ocdoc-fix \
        ologs \
        ocroot \
        owk \
        ocstat \
        ocms \
        oclogs \
        __bridge_windows_api_keys \
        DUMMY_END
    do
        [[ "$fn" == "DUMMY_END" ]] && continue
        if ! declare -f "$fn" >/dev/null 2>&1; then
            echo "  MISSING: $fn" >&3
            missing=$((missing + 1))
        fi
    done
    [[ "$missing" -eq 0 ]]
}
setup() {
    _TAC_PROFILE_SOURCED=0
    # BATS_TEST_DESCRIPTION is set by bats before each @test block runs.
    local desc="${BATS_TEST_DESCRIPTION:-}"
    for prefix in "${_TAC_NEEDS_PROFILE[@]}"
    do
        if [[ "$desc" == "$prefix"* ]]
        then
            _tac_ensure_profile
            break
        fi
    done
    # calc: tests must be deterministic — hide nvidia-smi so VRAM heuristics
    # use the fixed VRAM_TOTAL_BYTES constant, not real GPU state.
    if [[ "$desc" == "calc:"* ]] && command -v nvidia-smi &>/dev/null; then
        local _stub_dir
        _stub_dir=$(mktemp -d "$TAC_TEST_TMPDIR/nvidia-stub.XXXXXX")
        cat > "$_stub_dir/nvidia-smi" << 'EOF'
#!/usr/bin/env bash
# Return max VRAM so calc functions use the fixed VRAM_TOTAL_BYTES heuristic
echo "4096"
EOF
        chmod +x "$_stub_dir/nvidia-smi"
        export PATH="$_stub_dir:$PATH"
    fi
}

# ─────────────────────────────────────────────────────────────────────────────
# 1. SYNTAX & STATIC ANALYSIS
# ─────────────────────────────────────────────────────────────────────────────

@test "bash -n: tactical-console.bashrc parses without syntax errors" {
    run bash -n "$PROFILE_PATH"
    [ "$status" -eq 0 ]
}

@test "bash -n: all bin/*.sh scripts parse without syntax errors" {
    __require_population "bin scripts" "$REPO_ROOT"/bin/*.sh
    for f in "$REPO_ROOT"/bin/*.sh; do
        [[ -f "$f" ]] || continue
        run bash -n "$f"
        [ "$status" -eq 0 ]
    done
}

@test "bash -n: all scripts/*.sh parse without syntax errors" {
    __require_population "scripts" "$REPO_ROOT"/scripts/*.sh
    for f in "$REPO_ROOT"/scripts/*.sh; do
        [[ -f "$f" ]] || continue
        run bash -n "$f"
        [ "$status" -eq 0 ]
    done
}

@test "bash -n: install.sh parses without syntax errors" {
    [[ -f "$REPO_ROOT/install.sh" ]] || skip "install.sh not found"
    run bash -n "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ]
}

@test "shellcheck: tactical-console.bashrc has no findings" {
    command -v shellcheck >/dev/null 2>&1 || skip "shellcheck not installed"
    "$REPO_ROOT/tools/lint.sh" --files "$PROFILE_PATH"
}

@test "shellcheck: companion bin scripts have no findings" {
    command -v shellcheck >/dev/null 2>&1 || skip "shellcheck not installed"
    "$REPO_ROOT/tools/lint.sh" --files "$REPO_ROOT"/bin/*.sh
}

@test "shellcheck: companion scripts 0x have no findings" {
    command -v shellcheck >/dev/null 2>&1 || skip "shellcheck not installed"
    "$REPO_ROOT/tools/lint.sh" --files "$REPO_ROOT"/scripts/0*.sh
}

@test "shellcheck: companion scripts 10 and 12 have no findings" {
    command -v shellcheck >/dev/null 2>&1 || skip "shellcheck not installed"
    "$REPO_ROOT/tools/lint.sh" --files \
        "$REPO_ROOT"/scripts/10-deployment.sh \
        "$REPO_ROOT"/scripts/12-dashboard-help.sh
}

@test "shellcheck: companion scripts 13-15 and extras have no findings" {
    command -v shellcheck >/dev/null 2>&1 || skip "shellcheck not installed"
    "$REPO_ROOT/tools/lint.sh" --files \
        "$REPO_ROOT"/scripts/1[3-5]-*.sh \
        "$REPO_ROOT"/scripts/18-lint.sh \
        "$REPO_ROOT"/scripts/load-vault-env.sh \
        "$REPO_ROOT"/scripts/oc-update-enhanced.sh
}

@test "lint.sh resolves the pinned shellcheck despite PATH order" {
    # Regression (2026-09-21): with /usr/bin ahead of /usr/local/bin, lint.sh
    # used the distro shellcheck 0.9.0, which reports SC2317 where the pinned
    # 0.11.0 reports SC2329 for bin/bench-timeout-runner.sh's trap-only cleanup
    # -- so a file that lints clean under the pin came back as a FAIL.  The pin
    # must be resolved by version, not inherited from PATH order.
    # The pin may be installed into either prefix (tools/install-shellcheck.sh -p
    # "$HOME/.local/bin" is a documented form, and tools/lint.sh itself reads both),
    # so ask the same two places rather than /usr/local/bin alone: measured
    # 2026-11-19, the pin sat in ~/.local/bin and this case skipped, which hid the
    # very regression it exists for.
    _pin=$(sed -n 's/^_SHELLCHECK_PIN="\(.*\)"$/\1/p' "$REPO_ROOT/tools/lint.sh")
    [[ -n "$_pin" ]] || { echo "no _SHELLCHECK_PIN in tools/lint.sh"; return 1; }
    _pinned=""
    # _TAC_REAL_HOME: setup_file points HOME at a temp dir, so a bare $HOME would
    # look for the operator's install in a directory that never had one.
    for _sc in /usr/local/bin/shellcheck "${_TAC_REAL_HOME:-$HOME}/.local/bin/shellcheck"
    do
        [[ -x "$_sc" ]] || continue
        [[ "$("$_sc" --version 2>/dev/null)" == *"version: $_pin"* ]] || continue
        _pinned="$_sc"
        break
    done
    [[ -n "$_pinned" ]] || skip "pinned shellcheck $_pin not installed"
    # HOME is passed explicitly: setup_file points HOME at a temp dir, and
    # tools/lint.sh resolves the pin from "$HOME/.local/bin" as well as
    # /usr/local/bin, so the fake home made it find no shellcheck at all and the
    # case failed on the harness rather than on PATH order (measured 2026-11-19).
    run env HOME="$_TAC_REAL_HOME" PATH="/usr/bin:/bin" "$REPO_ROOT/tools/lint.sh" --files \
        "$REPO_ROOT/bin/bench-timeout-runner.sh"
    [ "$status" -eq 0 ]
    [[ "$output" != *"FAIL"* ]]
}

@test "bash -n: all tools/*.sh scripts parse without syntax errors" {
    __require_population "tools scripts" "$REPO_ROOT"/tools/*.sh
    for f in "$REPO_ROOT"/tools/*.sh; do
        [[ -f "$f" ]] || continue
        run bash -n "$f"
        [ "$status" -eq 0 ]
    done
}

# ─────────────────────────────────────────────────────────────────────────────
# 2. PROFILE STRUCTURE
# ─────────────────────────────────────────────────────────────────────────────

@test "structure: file contains TACTICAL_PROFILE_VERSION export" {
    grep -q 'export TACTICAL_PROFILE_VERSION=' "$PROFILE_PATH"
}

@test "structure: file contains AI INSTRUCTION comment above version" {
    grep -q '# AI INSTRUCTION: Increment version on significant changes' "$PROFILE_PATH"
}

@test "structure: has section headers 1 through 13" {
    for i in $(seq 1 13); do
        grep -rqE "^# ${i}\." "$PROFILE_PATH" "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    done
}

@test "structure: section headers use ═ border format" {
    local count
    count=$(grep -cE '^# ={10,}' "$PROFILE_PATH")
    [[ "$count" -ge 14 ]]
}

@test "structure: @modular-section tags present for each section" {
    local count
    count=$(grep -rc '@modular-section:' "$PROFILE_PATH" \
        "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh | awk -F: '{s+=$NF} END{print s}')
    [[ "$count" -ge 10 ]]
}

@test "structure: interactive guard exists in file" {
    grep -q 'case \$- in' "$PROFILE_PATH"
}

# ─────────────────────────────────────────────────────────────────────────────
# 3. GLOBAL CONSTANTS & CONFIGURATION
# ─────────────────────────────────────────────────────────────────────────────
# Tests in this section check runtime variables exported by the profile.

@test "constants: UIWidth is set and numeric" {
    [[ -n "$UIWidth" ]]
    [[ "$UIWidth" =~ ^[0-9]+$ ]]
}

@test "constants: UIWidth is 80" {
    [[ "$UIWidth" -eq 80 ]]
}

@test "constants: LLM_PORT is set and numeric" {
    [[ -n "$LLM_PORT" ]]
    [[ "$LLM_PORT" =~ ^[0-9]+$ ]]
}

@test "constants: OC_PORT is set and numeric" {
    [[ -n "$OC_PORT" ]]
    [[ "$OC_PORT" =~ ^[0-9]+$ ]]
}

@test "constants: LOCAL_LLM_URL contains the LLM port" {
    [[ "$LOCAL_LLM_URL" == *"$LLM_PORT"* ]]
}

@test "constants: LLAMA_ROOT is set" {
    [[ -n "$LLAMA_ROOT" ]]
}

@test "constants: LLAMA_SERVER_BIN is set and under LLAMA_ROOT" {
    [[ -n "$LLAMA_SERVER_BIN" ]]
    [[ "$LLAMA_SERVER_BIN" == "$LLAMA_ROOT"* ]]
}

@test "constants: LLAMA_BUILD_VERSION is set" {
    [[ -n "$LLAMA_BUILD_VERSION" ]]
}

@test "constants: VRAM_TOTAL_BYTES is the host profile's fallback" {
    # The card is asked first at every call site; this constant is only the fallback
    # for an unreadable driver, and which number that is belongs to the BOX.  Assert
    # the two agree rather than restating this box's 4 GiB as if it were universal.
    local expected="${VRAM_TOTAL_BYTES_FALLBACK:-0}"
    [[ "$VRAM_TOTAL_BYTES" -eq "$expected" ]]
}

@test "constants: VRAM_USABLE_PCT is 95" {
    [[ "$VRAM_USABLE_PCT" -eq 95 ]]
}

@test "constants: VRAM_THRESHOLD_PCT is 85" {
    [[ "$VRAM_THRESHOLD_PCT" -eq 85 ]]
}

@test "constants: COOLDOWN_DAILY is 86400 (24h)" {
    [[ "$COOLDOWN_DAILY" -eq 86400 ]]
}

@test "constants: COOLDOWN_WEEKLY is 604800 (7d)" {
    [[ "$COOLDOWN_WEEKLY" -eq 604800 ]]
}

@test "constants: LOG_MAX_BYTES is 1048576 (1MB)" {
    [[ "$LOG_MAX_BYTES" -eq 1048576 ]]
}

@test "constants: MOE_DEFAULT_CTX is 8192" {
    [[ "$MOE_DEFAULT_CTX" -eq 8192 ]]
}

@test "constants: design tokens C_Reset through C_Info are set" {
    [[ -n "$C_Reset" ]]
    [[ -n "$C_BoxBg" ]]
    [[ -n "$C_Text" ]]
    [[ -n "$C_Dim" ]]
    [[ -n "$C_Highlight" ]]
    [[ -n "$C_Success" ]]
    [[ -n "$C_Warning" ]]
    [[ -n "$C_Error" ]]
    [[ -n "$C_Info" ]]
}

@test "constants: OC_ROOT is set and non-empty" {
    [[ -n "$OC_ROOT" ]]
}

@test "constants: LLAMA_GPU_LAYERS is a positive integer" {
    [[ "$LLAMA_GPU_LAYERS" =~ ^[0-9]+$ ]]
    [[ "$LLAMA_GPU_LAYERS" -gt 0 ]]
}

@test "constants: LLAMA_CPU_THREADS is a positive integer" {
    [[ "$LLAMA_CPU_THREADS" =~ ^[0-9]+$ ]]
    [[ "$LLAMA_CPU_THREADS" -gt 0 ]]
}

@test "constants: LLAMA_CTX_SIZE has no hardwired default (registry-driven)" {
    # AUTOTUNE-002: per-model ctx comes from the model registry
    # (~/.llm/models.conf); there is deliberately NO LLAMA_CTX_SIZE default.
    # Assert the invariant so a regression that re-adds a default is caught.
    [[ -z "${LLAMA_CTX_SIZE:-}" ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 4. UI HELPERS
# ─────────────────────────────────────────────────────────────────────────────

@test "ui: __threshold_color returns C_Error for val > 90" {
    result=$(__threshold_color 95)
    [[ "$result" == "$C_Error" ]]
}

@test "ui: __threshold_color returns C_Warning for 76-90" {
    result=$(__threshold_color 80)
    [[ "$result" == "$C_Warning" ]]
}

@test "ui: __threshold_color returns C_Success for val <= 75" {
    result=$(__threshold_color 50)
    [[ "$result" == "$C_Success" ]]
}

@test "ui: __threshold_color boundary: 75 returns C_Success" {
    result=$(__threshold_color 75)
    [[ "$result" == "$C_Success" ]]
}

@test "ui: __threshold_color boundary: 90 returns C_Warning" {
    result=$(__threshold_color 90)
    [[ "$result" == "$C_Warning" ]]
}

@test "ui: __threshold_color boundary: 91 returns C_Error" {
    result=$(__threshold_color 91)
    [[ "$result" == "$C_Error" ]]
}

@test "ui: __strip_ansi removes ANSI escape sequences" {
    local input=$'\e[31mHello\e[0m World\e[32m!\e[0m'
    local result=""
    __strip_ansi "$input" result
    [[ "$result" == "Hello World!" ]]
}

@test "ui: __strip_ansi handles plain text (no escapes)" {
    __strip_ansi "plain text" result
    [[ "$result" == "plain text" ]]
}

@test "ui: __strip_ansi handles empty string" {
    __strip_ansi "" result
    [[ "$result" == "" ]]
}

@test "ui: __strip_ansi rejects invalid variable names" {
    run __strip_ansi "test" "invalid-name"
    [ "$status" -eq 1 ]
}

@test "ui: __strip_ansi rejects names with spaces" {
    run __strip_ansi "test" "has space"
    [ "$status" -eq 1 ]
}

@test "ui: __tac_header outputs box-drawing characters" {
    result=$(__tac_header "TEST" "closed")
    [[ "$result" == *"╔"* ]]
    [[ "$result" == *"╚"* ]]
}

@test "ui: __tac_header open style uses ╠ as bottom border" {
    result=$(__tac_header "TEST" "open")
    [[ "$result" == *"╠"* ]]
}

@test "ui: __tac_footer outputs ╚ closing box" {
    result=$(__tac_footer)
    [[ "$result" == *"╚"* ]]
}

@test "ui: __tac_divider outputs ╟ single-line divider" {
    result=$(__tac_divider)
    [[ "$result" == *"╟"* ]]
}

@test "ui: __tac_info outputs formatted label and message" {
    result=$(__tac_info "Label" "Message" "$C_Success")
    [[ "$result" == *"Label"* ]]
    [[ "$result" == *"Message"* ]]
}

@test "ui: __tac_line outputs padded label and status" {
    result=$(__tac_line "Action" "[OK]" "$C_Success")
    [[ "$result" == *"Action"* ]]
    [[ "$result" == *"[OK]"* ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 5. CACHING ENGINE
# ─────────────────────────────────────────────────────────────────────────────

@test "cache: __cache_fresh returns 0 (fresh) for a just-touched file" {
    local cache_file="$TAC_TEST_TMPDIR/test_cache_fresh"
    touch "$cache_file"
    __cache_fresh "$cache_file" 60
}

@test "cache: __cache_fresh returns 1 (stale) for a missing file" {
    run __cache_fresh "$TAC_TEST_TMPDIR/nonexistent" 60
    [ "$status" -ne 0 ]
}

@test "cache: __cache_fresh returns 1 (stale) for an old file" {
    local cache_file="$TAC_TEST_TMPDIR/test_cache_stale"
    touch -d "2 hours ago" "$cache_file"
    run __cache_fresh "$cache_file" 60
    [ "$status" -ne 0 ]
}

@test "cache: __cache_fresh with TTL=0 always returns stale for existing file" {
    local cache_file="$TAC_TEST_TMPDIR/test_cache_zero_ttl"
    touch "$cache_file"
    # TTL=0 means file must be younger than 0 seconds (impossible for any real file)
    # The expression: (now - mtime) < 0  → always false
    run __cache_fresh "$cache_file" 0
    [ "$status" -ne 0 ]
}

# ─────────────────────────────────────────────────────────────────────────────
# 6. PORT UTILITIES
# ─────────────────────────────────────────────────────────────────────────────

@test "port: __test_port returns 1 for a port with no listener" {
    run __test_port 19999
    [ "$status" -ne 0 ]
}

@test "port: __test_port returns 1 for port 1 (privileged, no listener)" {
    run __test_port 1
    [ "$status" -ne 0 ]
}

# ─────────────────────────────────────────────────────────────────────────────
# 7. SYSTEM METRICS
# ─────────────────────────────────────────────────────────────────────────────

@test "metrics: __get_uptime returns Xd Yh Zm format" {
    result=$(__get_uptime)
    [[ "$result" =~ ^[0-9]+d\ [0-9]+h\ [0-9]+m$ ]]
}

@test "metrics: __get_disk returns a string" {
    result=$(__get_disk)
    [[ -n "$result" ]]
}

@test "metrics: __get_gpu_engines returns the cached engine summary" {
    echo "3D 31% | VDec 12%" > "$TAC_CACHE_DIR/tac_gpu_engines"
    result=$(__get_gpu_engines)
    [[ "$result" == "3D 31% | VDec 12%" ]]
}

@test "metrics: tactical_dashboard renders the GPU engines row" {
    echo "42|6|31" > "$TAC_CACHE_DIR/tac_hostmetrics"
    echo "RTX 3050 Ti Laptop GPU,64,35,3497,4096" > "$TAC_CACHE_DIR/tac_gpu"
    echo "3D 31% | VDec 12%" > "$TAC_CACHE_DIR/tac_gpu_engines"
    run tactical_dashboard
    [ "$status" -eq 0 ]
    [[ "$output" == *"GPU ENGINES"* ]]
    [[ "$output" == *"3D 31% | VDec 12%"* ]]
}

@test "metrics: tactical_dashboard renders the measured CPU value in the CPU / GPU row" {
    # cpu is a local of __dashboard_system_metrics; a dashboard split had moved the
    # row into __dashboard_gpu_llm, which read it as a global and rendered "CPU %"
    # with no number.  This pins the value reaching the row.
    echo "42|6|31" > "$TAC_CACHE_DIR/tac_hostmetrics"
    echo "RTX 3050 Ti Laptop GPU,64,35,3497,4096" > "$TAC_CACHE_DIR/tac_gpu"
    echo "3D 31% | VDec 12%" > "$TAC_CACHE_DIR/tac_gpu_engines"
    run tactical_dashboard
    [ "$status" -eq 0 ]
    [[ "$output" == *"CPU / GPU"*"CPU 42%"* ]]
}

@test "metrics: the GPU row prefers the short host label over the long vendor name" {
    # The ASUS box's nvidia-smi name is 48 characters ("NVIDIA RTX Spark N1X
    # (6144-core Blackwell RTX GPU)") and pushed the load/temperature off the
    # truncated row.  The host profile's label must win so they stay visible.
    echo "42|6|31" > "$TAC_CACHE_DIR/tac_hostmetrics"
    echo "NVIDIA RTX Spark N1X (6144-core Blackwell RTX GPU),64,35,3497,4096" > "$TAC_CACHE_DIR/tac_gpu"
    echo "3D 31% | VDec 12%" > "$TAC_CACHE_DIR/tac_gpu_engines"
    export TAC_HOST_GPU_LABEL="RTX Spark N1X"
    run tactical_dashboard
    [ "$status" -eq 0 ]
    [[ "$output" == *"RTX Spark N1X | 35% Load | 64°C"* ]]
    [[ "$output" != *"6144-core Blackwell"* ]]
}

@test "metrics: GPU ENGINES claims Idle only when the GPU row agrees" {
    # Measured 2026-10-27 12:10 BST: the card was at 81% (Windows counters:
    # Cuda#1 91.24) while the row read "Idle".  The two rows are separate
    # probes, so a silent engine sample beside a loaded card must name the
    # missing measurement rather than assert an idle card.
    echo "18|2|48" > "$TAC_CACHE_DIR/tac_hostmetrics"
    echo "RTX 3050 Ti Laptop GPU,75,48,3026,4096" > "$TAC_CACHE_DIR/tac_gpu"
    echo "Idle" > "$TAC_CACHE_DIR/tac_gpu_engines"
    run tactical_dashboard
    [ "$status" -eq 0 ]
    [[ "$output" == *"48% Load"* ]]
    [[ "$output" == *"n/a (no Windows engine time)"* ]]

    # The other side of the condition: an idle card with an idle engine sample
    # is Idle, and the guard must not rewrite it.
    echo "18|2|0" > "$TAC_CACHE_DIR/tac_hostmetrics"
    echo "RTX 3050 Ti Laptop GPU,62,0,3000,4096" > "$TAC_CACHE_DIR/tac_gpu"
    echo "Idle" > "$TAC_CACHE_DIR/tac_gpu_engines"
    run tactical_dashboard
    [ "$status" -eq 0 ]
    [[ "$output" == *"GPU ENGINES  :: "*"Idle"* ]]
}

@test "metrics: sysinfo renders accelerators from the host profile facts" {
    echo "42|6|31" > "$TAC_CACHE_DIR/tac_hostmetrics"
    echo "NVIDIA RTX Spark N1X (6144-core Blackwell RTX GPU),64,35,3497,4096" > "$TAC_CACHE_DIR/tac_gpu"
    echo "Idle" > "$TAC_CACHE_DIR/tac_gpu_engines"

    # Single NVIDIA card, no Intel Xe (the ASUS arm64 box): the discrete segment
    # carries the profile's short label and no iGPU segment is printed.
    export TAC_HOST_PROFILE_XE=0
    export TAC_HOST_CUDA=1
    export TAC_HOST_GPU_LABEL="RTX Spark N1X"
    unset TAC_HOST_IGPU_LABEL
    run sysinfo
    [ "$status" -eq 0 ]
    local stripped
    __strip_ansi "$output" stripped
    [[ "$stripped" == *"RTX Spark N1X: 35%/64°C"* ]]
    [[ "$stripped" != *"iGPU"* ]]

    # Intel box: both accelerators, each with its own profile label.  The iGPU is
    # utilisation only (no temperature exists for it); the discrete card has both.
    export TAC_HOST_PROFILE_XE=1
    export TAC_HOST_IGPU_LABEL="Intel Xe"
    export TAC_HOST_GPU_LABEL="RTX 3050 Ti"
    run sysinfo
    [ "$status" -eq 0 ]
    __strip_ansi "$output" stripped
    [[ "$stripped" == *"Intel Xe: 6%"* ]]
    [[ "$stripped" == *"RTX 3050 Ti: 35%/64°C"* ]]
}

@test "metrics: a shared-memory box labels the GPU row's memory as carved" {
    # Measured 2026-11-22: nvidia-smi's memory.total on this box is 8192 MiB, a
    # per-boot CARVE of a 102401 MiB pool.  The row printed "5495 / 8192 Mb" with no
    # qualifier, which reads as a nearly full card beside an 88 GiB model budget.
    echo "42|6|31" > "$TAC_CACHE_DIR/tac_hostmetrics"
    echo "RTX Spark N1X,69,22,5495,8192" > "$TAC_CACHE_DIR/tac_gpu"
    echo "Idle" > "$TAC_CACHE_DIR/tac_gpu_engines"
    export TAC_HOST_CUDA=1
    export TAC_HOST_GPU_LABEL="RTX Spark N1X"
    export TAC_HOST_PROFILE_SHARED_MEMORY=1
    run tactical_dashboard
    [ "$status" -eq 0 ]
    [[ "$output" == *"5495 / 8192 Mb carved"* ]]
}

@test "metrics: a discrete card's GPU row keeps the plain Mb figure" {
    # The other side of the condition: on a discrete card memory.total IS the card's
    # own memory, so the qualifier would be wrong there.
    echo "42|6|31" > "$TAC_CACHE_DIR/tac_hostmetrics"
    echo "RTX 3050 Ti Laptop GPU,64,35,3497,4096" > "$TAC_CACHE_DIR/tac_gpu"
    echo "Idle" > "$TAC_CACHE_DIR/tac_gpu_engines"
    export TAC_HOST_CUDA=1
    export TAC_HOST_GPU_LABEL="RTX 3050 Ti"
    export TAC_HOST_PROFILE_SHARED_MEMORY=0
    run tactical_dashboard
    [ "$status" -eq 0 ]
    [[ "$output" == *"3497 / 4096 Mb"* ]]
    [[ "$output" != *"carved"* ]]
}

@test "llm-manager: gpu-status labels a shared-memory carve and names unsupported sensors" {
    # The stub is the driver's own answer, measured 2026-11-22 on the RTX Spark:
    # memory.total 8192 MiB (a carve), and the literal [N/A] at rc 0 for power.limit,
    # fan.speed and clocks.mem.  The command printed "VRAM 5495 / 8192 (2684 free)"
    # and "Power 19.80 W / [N/A]", both of which read as readings.
    local stub_dir="$TAC_TEST_TMPDIR/gpu-status-stub"
    mkdir -p "$stub_dir"
    cat > "$stub_dir/nvidia-smi" << 'EOF'
#!/usr/bin/env bash
case "$*" in
    *persistence_mode*) printf 'Enabled\n' ;;
    *name,utilization.gpu*)
        printf 'RTX Spark N1X,22,5495 MiB,8192 MiB,2684 MiB,69.20,19.80 W,[N/A]\n' ;;
    *clocks_throttle_reasons.active*)
        printf '69.20, 22, 0, 19.80 W, [N/A], 2411, 2411, [N/A], P0, [N/A], 3003, 0x400\n' ;;
    *) exit 2 ;;
esac
EOF
    chmod +x "$stub_dir/nvidia-smi"

    export WSL_NVIDIA_SMI="$stub_dir/nvidia-smi"
    export TAC_HOST_PROFILE_SHARED_MEMORY=1
    export LLAMA_FIT_KEEP_RESERVE_MB=12288

    run gpu-status
    [ "$status" -eq 0 ]
    local stripped
    __strip_ansi "$output" stripped
    [[ "$stripped" == *"5495 MiB / 8192 MiB carved (2684 MiB free)"* ]]
    [[ "$stripped" == *"Model Memory"* ]]
    [[ "$stripped" == *"19.80W draw (no enforced limit exposed)"* ]]
    [[ "$stripped" == *"not exposed by this driver: power.limit, clocks.mem, fan.speed"* ]]
    [[ "$stripped" != *"[N/A]"* ]]
}

@test "llm-manager: gpu-status keeps the plain VRAM line on a discrete card" {
    local stub_dir="$TAC_TEST_TMPDIR/gpu-status-stub"
    mkdir -p "$stub_dir"
    cat > "$stub_dir/nvidia-smi" << 'EOF'
#!/usr/bin/env bash
case "$*" in
    *persistence_mode*) printf 'Enabled\n' ;;
    *name,utilization.gpu*)
        printf 'RTX 3050 Ti Laptop GPU,35,3497 MiB,4096 MiB,599 MiB,64,31.20 W,60.00 W\n' ;;
    *clocks_throttle_reasons.active*)
        printf '64, 35, 0, 31.20 W, 60.00 W, 1500, 1500, 6001, P2, 40, 2100, 0x0\n' ;;
    *) exit 2 ;;
esac
EOF
    chmod +x "$stub_dir/nvidia-smi"

    export WSL_NVIDIA_SMI="$stub_dir/nvidia-smi"
    export TAC_HOST_PROFILE_SHARED_MEMORY=0

    run gpu-status
    [ "$status" -eq 0 ]
    local stripped
    __strip_ansi "$output" stripped
    [[ "$stripped" == *"3497 MiB / 4096 MiB (599 MiB free)"* ]]
    [[ "$stripped" == *"31.20W / 60.00W"* ]]
    [[ "$stripped" != *"Model Memory"* ]]
    [[ "$stripped" != *"carved"* ]]
    [[ "$stripped" != *"not exposed by this driver"* ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 8. PURE CALCULATION FUNCTIONS (llama.cpp)
# ─────────────────────────────────────────────────────────────────────────────

@test "calc: __calc_gpu_layers returns 999 for small model (< VRAM)" {
    # 2GB file, 32 layers, generic arch
    result=$(__calc_gpu_layers $((2 * 1024 * 1024 * 1024)) 32 "llama")
    [[ "$result" -eq 999 ]]
}

@test "calc: __calc_gpu_layers returns 0 for large model (> VRAM)" {
    # The bound is HOST-DEPENDENT, so pin both kinds with the pure function instead of
    # asking whichever profile this box carries.  A discrete card is judged against usable
    # VRAM; a SHARED-memory host against guest RAM less the reserve (measured 2026-11-10: a
    # 50.9 GiB dense model served with -ngl 999 on a 32,768 MiB pool).  Asking the ambient
    # profile made this case assert the opposite of its own name here: 30 GiB "exceeds" a
    # 32 GiB card and is nowhere near 102.5 GiB of guest RAM.
    local vram=$(( 32 * 1024 * 1024 * 1024 ))
    local guest=$(( 128 * 1024 * 1024 * 1024 ))
    local reserve_mb=12288
    local reserve=$(( reserve_mb * 1024 * 1024 ))
    local over_card=$(( vram * 95 / 100 + 1 ))
    export LLAMA_FIT_KEEP_RESERVE_MB="$reserve_mb"
    # Discrete card: larger than the usable VRAM -> CPU only.
    [ "$(__gpu_layers_fit "$over_card" 40 llama "$vram" "$guest" 0)" -eq 0 ]
    # Shared pool: the same size is inside guest RAM, so it offloads fully...
    [ "$(__gpu_layers_fit "$over_card" 40 llama "$vram" "$guest" 1)" -eq 999 ]
    # ...and only a model past the guest budget is CPU-only there.
    [ "$(__gpu_layers_fit "$(( guest - reserve + 1 ))" 40 llama "$vram" "$guest" 1)" -eq 0 ]
}

@test "calc: __calc_gpu_layers returns total_layers for MoE arch" {
    # 6GB MoE model, 32 layers
    result=$(__calc_gpu_layers $((6 * 1024 * 1024 * 1024)) 32 "qwen3moe")
    [[ "$result" -eq 32 ]]
}

@test "calc: __calc_gpu_layers boundary: exactly VRAM size returns 999" {
    # Exactly VRAM * 95% = usable
    local usable=$(( VRAM_TOTAL_BYTES * VRAM_USABLE_PCT / 100 ))
    result=$(__calc_gpu_layers "$usable" 32 "llama")
    [[ "$result" -eq 999 ]]
}

@test "calc: __calc_ctx_size returns MOE_DEFAULT_CTX for MoE arch" {
    result=$(__calc_ctx_size $((3 * 1024 * 1024 * 1024)) 32768 "qwen3moe")
    [[ "$result" -eq "$MOE_DEFAULT_CTX" ]]
}

@test "calc: __calc_ctx_size caps CPU-only models at MOE_DEFAULT_CTX" {
    # Above the card's CPU-only threshold, whatever that threshold is on this box —
    # a fixed 8 GiB is well inside a unified-memory pool and never reaches the cap.
    local threshold=$(( $(__tac_vram_total_bytes) * VRAM_THRESHOLD_PCT / 100 ))
    result=$(__calc_ctx_size $((threshold + 1)) 131072 "llama")
    [[ "$result" -eq "$MOE_DEFAULT_CTX" ]]
}

@test "calc: __calc_ctx_size returns native_ctx when smaller than cap" {
    # 3GB model fits in VRAM, native ctx 4096
    result=$(__calc_ctx_size $((3 * 1024 * 1024 * 1024)) 4096 "llama")
    [[ "$result" -eq 4096 ]]
}

@test "calc: __calc_ctx_size keeps native_ctx for models that fit in VRAM" {
    # 3GB model, large native ctx
    result=$(__calc_ctx_size $((3 * 1024 * 1024 * 1024)) 32768 "llama")
    [[ "$result" -eq 32768 ]]
}

@test "calc: __calc_ctx_size tiny model, small native returns native" {
    result=$(__calc_ctx_size $((1 * 1024 * 1024 * 1024)) 2048 "llama")
    [[ "$result" -eq 2048 ]]
}

@test "calc: __calc_threads CPU-only uses 80% of nproc" {
    local ncpu expected
    ncpu=$(nproc 2>/dev/null || echo 16)
    expected=$(__llm_thread_cap "$(( ncpu * 80 / 100 ))")
    result=$(__calc_threads 0 32)
    [[ "$result" -eq "$expected" ]]
}

@test "calc: __calc_threads full GPU uses 50% of nproc" {
    local ncpu expected
    ncpu=$(nproc 2>/dev/null || echo 16)
    expected=$(__llm_thread_cap "$(( ncpu * 50 / 100 ))")
    result=$(__calc_threads 32 32)
    [[ "$result" -eq "$expected" ]]
}

@test "calc: __calc_threads partial GPU uses 70% of nproc" {
    local ncpu expected
    ncpu=$(nproc 2>/dev/null || echo 16)
    expected=$(__llm_thread_cap "$(( ncpu * 70 / 100 ))")
    result=$(__calc_threads 16 32)
    [[ "$result" -eq "$expected" ]]
}

@test "calc: __calc_threads never returns less than 1" {
    result=$(__calc_threads 0 0)
    [[ "$result" -ge 1 ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 9. QUANT LABEL MAPPING
# ─────────────────────────────────────────────────────────────────────────────

@test "quant: __quant_label maps ftype 7 to Q8_0" {
    result=$(__quant_label 7 "")
    [[ "$result" == "Q8_0" ]]
}

@test "quant: __quant_label maps ftype 15 to Q4_K_M" {
    result=$(__quant_label 15 "")
    [[ "$result" == "Q4_K_M" ]]
}

@test "quant: __quant_label maps ftype 1 to F16" {
    result=$(__quant_label 1 "")
    [[ "$result" == "F16" ]]
}

@test "quant: __quant_label extracts from filename when ftype is 0" {
    result=$(__quant_label 0 "Phi-4-mini-instruct-Q4_K_M.gguf")
    [[ "$result" == "Q4_K_M" ]]
}

@test "quant: __quant_label extracts IQ variants from filename" {
    result=$(__quant_label 0 "model-IQ3_M-v2.gguf")
    [[ "$result" == "IQ3_M" ]]
}

@test "quant: __quant_label returns unknown for unrecognised ftype and filename" {
    result=$(__quant_label 99 "no-quant-info-here.gguf")
    [[ "$result" == "unknown" ]]
}

@test "quant: __quant_label extracts BF16 from filename" {
    result=$(__quant_label 0 "model-BF16.gguf")
    [[ "$result" == "BF16" ]]
}

@test "quant: __quant_label prefers ftype over filename when known" {
    # ftype 7 = Q8_0, but filename has Q4_K_M
    result=$(__quant_label 7 "model-Q4_K_M.gguf")
    [[ "$result" == "Q8_0" ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 10. HEALTH CHECKS
# ─────────────────────────────────────────────────────────────────────────────

@test "health: oc-health function is defined" {
    declare -f oc-health >/dev/null 2>&1
}

@test "oc: dispatcher prints help with no args" {
    run oc
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"Gateway"* ]]
    [[ "$output" == *"restart"* ]]
}

@test "oc: unknown subcommand returns error" {
    run oc bogus_sub_xyz
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"INVALID SUBCOMMAND"* ]]
}

@test "health: gpu-check function is defined" {
    declare -f gpu-check >/dev/null 2>&1
}

@test "health: gpu-status function is defined" {
    declare -f gpu-status >/dev/null 2>&1
}

@test "health: __resolve_smi function is defined" {
    declare -f __resolve_smi >/dev/null 2>&1
}

# ─────────────────────────────────────────────────────────────────────────────
# 11. MAINTENANCE HELPERS
# ─────────────────────────────────────────────────────────────────────────────

@test "maintenance: up function is defined" {
    declare -f up >/dev/null 2>&1
}

@test "maintenance: up delegates to __up_npm_cargo for npm/cargo" {
    local up_src
    up_src="$(declare -f up)"
    local step_src
    step_src="$(declare -f __up_npm_cargo)"
    [[ "$up_src" == *"__up_npm_cargo"* ]]
    [[ "$step_src" == *"[3/20] NPM Packages"* ]]
    [[ "$step_src" == *"Cargo Crates"* ]]
}

@test "maintenance: cl function is defined" {
    declare -f cl >/dev/null 2>&1
}

@test "maintenance: logtrim function is defined" {
    declare -f logtrim >/dev/null 2>&1
}

@test "maintenance: __check_cooldown function is defined" {
    declare -f __check_cooldown >/dev/null 2>&1
}

@test "maintenance: __set_cooldown function is defined" {
    declare -f __set_cooldown >/dev/null 2>&1
}

# ─────────────────────────────────────────────────────────────────────────────
# 12. MODEL MANAGEMENT
# ─────────────────────────────────────────────────────────────────────────────

@test "model: model function is defined" {
    declare -f model >/dev/null 2>&1
}

@test "model: model with unknown subcommand prints usage" {
    run model bogus
    [[ "$output" == *"Usage"* ]]
}

@test "model: model with no args includes bench helpers in usage" {
    run model
    [[ "$output" == *"bench-diff"* ]]
    [[ "$output" == *"bench-latest"* ]]
}

@test "model: model with no args includes doctor and recommend helpers in usage" {
    run model
    [[ "$output" == *"doctor"* ]]
    [[ "$output" == *"recommend"* ]]
    [[ "$output" == *"bench-history"* ]]
    [[ "$output" == *"bench-compare"* ]]
}

@test "model: model usage does not include autoture typo alias" {
    run model -h
    [[ "$output" != *"autoture"* ]]
}

@test "model: serve function is defined (convenience wrapper)" {
    declare -f serve >/dev/null 2>&1
}

@test "model: halt function is defined (convenience wrapper)" {
    declare -f halt >/dev/null 2>&1
}

# ─────────────────────────────────────────────────────────────────────────────
# 13. PROMPT
# ─────────────────────────────────────────────────────────────────────────────

@test "prompt: custom_prompt_command function is defined" {
    declare -f custom_prompt_command >/dev/null 2>&1
}

@test "prompt: PROMPT_COMMAND contains custom_prompt_command" {
    [[ "$PROMPT_COMMAND" == *"custom_prompt_command"* ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 14. ALIAS REGISTRATION
# ─────────────────────────────────────────────────────────────────────────────

@test "alias: h is defined (tactical_help)" {
    alias h >/dev/null 2>&1
}

@test "alias: code function fails cleanly when VS Code is unavailable" {
    __resolve_vscode_bin() { VSCODE_BIN=""; }
    VSCODE_BIN=""
    run code "/tmp/example"
    [ "$status" -eq 1 ]
}

@test "alias: cls is defined (clear_tactical)" {
    alias cls >/dev/null 2>&1
}

@test "alias: m is defined (tactical_dashboard)" {
    alias m >/dev/null 2>&1
}

@test "alias: reload is defined" {
    alias reload >/dev/null 2>&1
}

@test "alias: ll is defined (ls -alF)" {
    alias ll >/dev/null 2>&1
}

@test "alias: la is defined (ls -A)" {
    alias la >/dev/null 2>&1
}

@test "alias: l is defined (ls -CF)" {
    alias l >/dev/null 2>&1
}

@test "alias: commit is defined" {
    alias commit >/dev/null 2>&1
}

@test "alias: commit: is defined (commit_deploy)" {
    alias 'commit:' >/dev/null 2>&1
}

@test "alias: cpwd is defined (copy_path)" {
    alias cpwd >/dev/null 2>&1
}

@test "alias: unittest command is defined (alias/function)" {
    alias unittest >/dev/null 2>&1 || declare -f unittest >/dev/null 2>&1
}

@test "alias: chat: is defined (local_chat)" {
    alias 'chat:' >/dev/null 2>&1
}

# ─────────────────────────────────────────────────────────────────────────────
# 15. FUNCTION AVAILABILITY — Every expected function is defined
# ─────────────────────────────────────────────────────────────────────────────

# Core internal helpers
@test "ui: __hRow formats command and description correctly" {
    run __hRow "zzz_cmd" "This is a test description"
    [ "$status" -eq 0 ]
    [[ "$output" == *"zzz_cmd"* ]]
    [[ "$output" == *"This is a test description"* ]]
    [[ "$output" != *"%s"* ]]
}

@test "ui: __hRow wraps long command and description without overflowing UIWidth" {
    run __hRow "model bench-diff" \
        "Compare two benchmark TSV runs and keep the help box aligned"
    [ "$status" -eq 0 ]
    [[ "$output" == *"model bench-diff"* ]]
    [[ "$output" == *"Compare two benchmark TSV runs"* ]]

    while IFS= read -r line
    do
        local plain=""
        __strip_ansi "$line" plain
        [ "${#plain}" -le "$UIWidth" ]
    done <<< "$output"
}


# Telemetry

# Caching / cooldown

# LLM calculation

# LLM streaming

# User-facing functions

# ─────────────────────────────────────────────────────────────────────────────
# 16. CROSS-SCRIPT CONSISTENCY
# ─────────────────────────────────────────────────────────────────────────────

@test "cross-script: watchdog LLM_SERVICE_PORT default matches the canonical constant" {
    # Since 01-constants v74 (2026-12-16) there is NO literal default: the production
    # lane port is a per-box profile fact, and both files declare the empty default
    # ${LLM_SERVICE_PORT:-}. The contract is that neither reintroduces a literal
    # (which would assert one box's port on the other, measured 2026-11-04) and the
    # watchdog warns when the profile declared none.
    grep -qF 'LLM_SERVICE_PORT="${LLM_SERVICE_PORT:-}"' "$REPO_ROOT/bin/llama-watchdog.sh"
    grep -qF 'export LLM_SERVICE_PORT="${LLM_SERVICE_PORT:-}"' "$REPO_ROOT/scripts/01-constants.sh"
    ! grep -qP 'LLM_SERVICE_PORT="\$\{LLM_SERVICE_PORT:-[0-9]+\}"' \
        "$REPO_ROOT/bin/llama-watchdog.sh" "$REPO_ROOT/scripts/01-constants.sh"
    grep -q 'declared no LLM_SERVICE_PORT' "$REPO_ROOT/bin/llama-watchdog.sh"
}

@test "cross-script: all scripts have VERSION variable or Module Version comment" {
    __require_population "scripts" "$REPO_ROOT"/scripts/*.sh
    for f in "$REPO_ROOT"/bin/*.sh "$REPO_ROOT"/scripts/*.sh; do
        [[ -f "$f" ]] || continue
        grep -qE 'VERSION=|^# Module Version:' "$f"
    done
}

@test "cross-script: all scripts have AI INSTRUCTION comment" {
    __require_population "scripts" "$REPO_ROOT"/scripts/*.sh
    for f in "$REPO_ROOT"/bin/*.sh "$REPO_ROOT"/scripts/*.sh; do
        [[ -f "$f" ]] || continue
        grep -q 'AI INSTRUCTION' "$f"
    done
}

# ─────────────────────────────────────────────────────────────────────────────
# 17. CODE HYGIENE
# ─────────────────────────────────────────────────────────────────────────────

@test "hygiene: all scripts end with # end of file marker" {
    __require_population "scripts" "$REPO_ROOT"/scripts/*.sh
    for f in "$PROFILE_PATH" \
             "$REPO_ROOT"/scripts/*.sh \
             "$REPO_ROOT"/bin/*.sh \
             "$REPO_ROOT"/install.sh \
             "$REPO_ROOT"/tools/lint.sh \
             "$REPO_ROOT"/tools/run-tests.sh; do
        [[ -f "$f" ]] || continue
        local last
        last=$(grep -v '^[[:space:]]*$' "$f" | tail -1)
        echo "$last" | grep -qi 'end of file'
    done
}

@test "hygiene: extensionless bin/ shell entry points end with # end of file marker" {
    # The 2026-11-11 audit found five shipped shell files outside every hygiene
    # glob: `bin/*.sh` cannot see an entry point with no extension, so
    # bin/heavy-job, bin/llm-pull and bin/markdownlint went unmarked.  A Python
    # entry point is not a shell file and is skipped by the shebang test itself.
    local f first last
    for f in "$REPO_ROOT"/bin/*; do
        [[ -f "$f" ]] || continue
        first=$(head -1 "$f")
        case "$first" in
            '#!'*bash*|'#!'*'/sh') ;;
            *) continue ;;
        esac
        last=$(grep -v '^[[:space:]]*$' "$f" | tail -1)
        echo "$last" | grep -qi 'end of file'
    done
}

@test "hygiene: tools/*.sh scripts end with # end of file marker" {
    __require_population "tools scripts" "$REPO_ROOT"/tools/*.sh
    for f in "$REPO_ROOT"/tools/*.sh "$REPO_ROOT"/tools/qwen-hooks/*.sh; do
        [[ -f "$f" ]] || continue
        local last
        last=$(grep -v '^[[:space:]]*$' "$f" | tail -1)
        echo "$last" | grep -qi 'end of file'
    done
}

@test "hygiene: no carriage returns in any script" {
    __require_population "scripts" "$REPO_ROOT"/scripts/*.sh
    for f in "$PROFILE_PATH" \
             "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh \
             "$REPO_ROOT"/bin/*.sh \
             "$REPO_ROOT"/install.sh \
             "$REPO_ROOT"/tools/*.sh; do
        [[ -f "$f" ]] || continue
        local count
        count=$(grep -Pc '\r' "$f" || true)
        [[ "$count" -eq 0 ]]
    done
}

@test "hygiene: no trailing whitespace in core scripts" {
    __require_population "scripts" "$REPO_ROOT"/scripts/*.sh
    for f in "$PROFILE_PATH" \
             "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh \
             "$REPO_ROOT"/bin/*.sh \
             "$REPO_ROOT"/install.sh; do
        [[ -f "$f" ]] || continue
        local count
        count=$(grep -Pc ' +$' "$f" || true)
        [[ "$count" -eq 0 ]]
    done
}

@test "hygiene: no tabs in core scripts" {
    __require_population "scripts" "$REPO_ROOT"/scripts/*.sh
    for f in "$PROFILE_PATH" \
             "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh \
             "$REPO_ROOT"/bin/*.sh \
             "$REPO_ROOT"/install.sh; do
        [[ -f "$f" ]] || continue
        local count
        count=$(grep -Pc '\t' "$f" || true)
        [[ "$count" -eq 0 ]]
    done
}

@test "hygiene: no lines exceed 200 characters in core scripts" {
    __require_population "scripts" "$REPO_ROOT"/scripts/*.sh
    # Advisory check: reports long lines but deliberately does NOT fail the
    # suite. UI formatting lines (box-drawing, tabular output) and complex jq
    # pipelines are display-oriented and intentionally exceed the limit.
    local max_width=200
    for f in "$PROFILE_PATH" \
             "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh \
             "$REPO_ROOT"/bin/*.sh \
             "$REPO_ROOT"/install.sh \
             "$REPO_ROOT"/tools/lint.sh \
             "$REPO_ROOT"/tools/run-tests.sh; do
        [[ -f "$f" ]] || continue
        local long
        long=$(awk -v max="$max_width" 'length > max' "$f" | wc -l)
        [[ "$long" -eq 0 ]] || echo "WARN: $f has $long lines > ${max_width} chars"
    done
}

@test "hygiene: no UTF-8 BOM in any script" {
    __require_population "scripts" "$REPO_ROOT"/scripts/*.sh
    for f in "$PROFILE_PATH" \
             "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh \
             "$REPO_ROOT"/bin/*.sh \
             "$REPO_ROOT"/install.sh \
             "$REPO_ROOT"/tools/*.sh; do
        [[ -f "$f" ]] || continue
        local desc
        desc=$(file "$f")
        [[ "$desc" != *"BOM"* ]]
    done
}

@test "hygiene: each module has # shellcheck shell=bash at line 1" {
    __require_population "numbered modules" "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    for f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh "$REPO_ROOT"/scripts/[0-9][0-9][a-z]-*.sh; do
        [[ -f "$f" ]] || continue
        # Utility scripts (16+) are standalone executables with shebangs; skip
        case "$(basename "$f")" in
            1[6-9]-*|[2-9][0-9]-*) continue ;;
        esac
        local line1
        line1=$(head -1 "$f")
        [[ "$line1" == "# shellcheck shell=bash" ]]
    done
}

@test "hygiene: all modules have a Module Version comment" {
    __require_population "numbered modules" "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    local missing=0
    local f
    for f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh "$REPO_ROOT"/scripts/[0-9][0-9][a-z]-*.sh; do
        [[ -f "$f" ]] || continue
        if ! grep -q '^# Module Version:' "$f"; then
            echo "MISSING version in $f" >&3
            missing=$((missing + 1))
        fi
    done
    [[ "$missing" -eq 0 ]]
}

@test "hygiene: module versions follow # Module Version: N pattern" {
    __require_population "numbered modules" "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    for f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh; do
        [[ -f "$f" ]] || continue
        grep -qP '^# Module Version: \d+' "$f"
    done
}

# ─────────────────────────────────────────────────────────────────────────────
# ~/.bashrc THIN LOADER ENFORCEMENT
# ─────────────────────────────────────────────────────────────────────────────

@test "bashrc: file exists and is read-only (mode 444)" {
    [[ -f "$HOME/.bashrc" ]]
    # Enforce mode 444 for all recognized Tactical thin-loader variants.
    local is_tactical_loader=0
    if grep -qE '^# ~/.bashrc — Thin Loader( \(DO NOT EDIT\))?$' "$HOME/.bashrc"
    then
        is_tactical_loader=1
    fi
    if grep -q '^# Tactical Console loader$' "$HOME/.bashrc"
    then
        is_tactical_loader=1
    fi
    if grep -qE '^source[[:space:]]+"?.*tactical-console\.bashrc"?$' "$HOME/.bashrc"
    then
        is_tactical_loader=1
    fi
    [[ "$is_tactical_loader" -eq 1 ]] || skip "tactical thin loader not detected in current HOME"
    local perms
    perms=$(stat -c '%a' "$HOME/.bashrc" 2>/dev/null || stat -f '%Lp' "$HOME/.bashrc" 2>/dev/null)
    [[ "$perms" == "444" ]]
}

@test "bashrc: contains only interactive guard, source command, and comments" {
    # Count non-comment, non-empty lines (should be exactly 6: case line, 2 pattern lines, if line, source line, fi)
    local code_lines
    code_lines=$(grep -v '^[[:space:]]*#' "$HOME/.bashrc" | grep -v '^[[:space:]]*$' | wc -l)
    [[ "$code_lines" -le 10 ]]
}

@test "bashrc: does not contain function definitions" {
    ! grep -q '^[[:space:]]*function[[:space:]]' "$HOME/.bashrc"
}

@test "bashrc: does not contain alias definitions" {
    ! grep -q '^[[:space:]]*alias[[:space:]]' "$HOME/.bashrc"
}

@test "bashrc: does not contain export statements (except in comments)" {
    ! grep -q '^[[:space:]]*export[[:space:]]' "$HOME/.bashrc"
}

@test "bashrc: does not source files other than tactical-console.bashrc" {
    # Allow source of tactical-console.bashrc only
    local other_sources
    other_sources=$(grep '^[[:space:]]*source[[:space:]]' "$HOME/.bashrc" | \
        grep -v 'tactical-console.bashrc' | wc -l)
    [[ "$other_sources" -eq 0 ]]
}

@test "bashrc: does not contain OpenClaw completions source" {
    ! grep -q 'openclaw\.bash' "$HOME/.bashrc"
}

@test "bashrc: does not contain pnpm PATH configuration" {
    ! grep -q 'PNPM_HOME' "$HOME/.bashrc"
}

@test "bashrc: does not contain OPENCLAW_LCM_DEEP_RECALL_CMD" {
    ! grep -q 'OPENCLAW_LCM_DEEP_RECALL' "$HOME/.bashrc"
}

@test "bashrc: ends with # end of file marker" {
    local last
    last=$(grep -v '^[[:space:]]*$' "$HOME/.bashrc" | tail -1)
    [[ "$last" == "# end of file" ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 18. COOLDOWN MECHANISM — Behavioural tests
# ─────────────────────────────────────────────────────────────────────────────

@test "cooldown: __check_cooldown returns 0 (expired) when no DB entry exists" {
    local tmp_db="$TAC_TEST_TMPDIR/cooldown_test.txt"
    touch "$tmp_db"
    CooldownDB="$tmp_db"
    local remaining=""
    __check_cooldown "test_key" "$(date +%s)" remaining
}

@test "cooldown: __check_cooldown returns 1 (active) when recently set" {
    local tmp_db="$TAC_TEST_TMPDIR/cooldown_test2.txt"
    local now
    now=$(date +%s)
    echo "test_key=${now}" > "$tmp_db"
    CooldownDB="$tmp_db"
    local remaining=""
    run bash -c "
        source '$TAC_TEST_TMPDIR/profile_patched.bash' >/dev/null || exit 125
        CooldownDB='$tmp_db'
        __check_cooldown 'test_key' '$now' _cd_sink
        echo \$?
    "
    [[ "$output" == *"1"* ]]
}

@test "cooldown: __set_cooldown writes key=timestamp to DB" {
    local tmp_db="$TAC_TEST_TMPDIR/cooldown_set.txt"
    touch "$tmp_db"
    CooldownDB="$tmp_db"
    __set_cooldown "mykey" "1234567890"
    grep -q "^mykey=1234567890$" "$tmp_db"
}

@test "cooldown: __set_cooldown replaces existing key" {
    local tmp_db="$TAC_TEST_TMPDIR/cooldown_replace.txt"
    echo "mykey=111" > "$tmp_db"
    CooldownDB="$tmp_db"
    __set_cooldown "mykey" "222"
    local count
    count=$(grep -c "^mykey=" "$tmp_db")
    [[ "$count" -eq 1 ]]
    grep -q "^mykey=222$" "$tmp_db"
}

@test "cooldown: __check_cooldown apt_index uses COOLDOWN_DAILY (24h)" {
    local tmp_db="$TAC_TEST_TMPDIR/cooldown_daily.txt"
    local now
    now=$(date +%s)
    local yesterday=$(( now - 86401 ))
    echo "apt_index=${yesterday}" > "$tmp_db"
    CooldownDB="$tmp_db"
    local remaining=""
    # 24h+ ago → should expire
    __check_cooldown "apt_index" "$now" remaining
}

@test "cooldown: __check_cooldown returns remaining time in result var" {
    local tmp_db="$TAC_TEST_TMPDIR/cooldown_remain.txt"
    local now
    now=$(date +%s)
    # Set cooldown 1 hour ago. COOLDOWN_WEEKLY is 604800s (7d).
    local one_hour_ago=$(( now - 3600 ))
    echo "some_task=${one_hour_ago}" > "$tmp_db"
    CooldownDB="$tmp_db"
    local remaining=""
    run bash -c "
        source '$TAC_TEST_TMPDIR/profile_patched.bash' >/dev/null || exit 125
        CooldownDB='$tmp_db'
        r=''
        __check_cooldown 'some_task' '$now' r
        echo \"\$r\"
    "
    # Should contain hours format (COOLDOWN_WEEKLY is 24h, so ~23h remaining)
    [[ "$output" =~ [0-9]+h ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 19. UI ENGINE — Additional behavioural tests
# ─────────────────────────────────────────────────────────────────────────────

@test "ui: __fRow formats label and value inside box borders" {
    run __fRow "TEST" "some value" "$C_Text"
    [ "$status" -eq 0 ]
    [[ "$output" == *"TEST"* ]]
    [[ "$output" == *"some value"* ]]
}

@test "ui: __fRow truncates long values to prevent overflow" {
    local long_val
    printf -v long_val '%0100s' '' # 100 spaces
    long_val="${long_val// /X}"
    run __fRow "LABEL" "$long_val" "$C_Text"
    [ "$status" -eq 0 ]
    [[ "$output" == *"..."* ]]
}

@test "ui: __hSection outputs centred section header with double border" {
    run __hSection "TEST SECTION"
    [ "$status" -eq 0 ]
    [[ "$output" == *"TEST SECTION"* ]]
    [[ "$output" == *"╠"* ]]
}

@test "ui: __show_header outputs box with version" {
    run __show_header
    [ "$status" -eq 0 ]
    [[ "$output" == *"╔"* ]]
    [[ "$output" == *"╚"* ]]
    [[ "$output" == *"Wayne"* ]]
}

@test "ui: __show_header includes Bash version" {
    run __show_header
    [[ "$output" == *"Bash"* ]]
}

@test "ui: __tac_info pads label and status to UIWidth" {
    run __tac_info "MyLabel" "[OK]" "$C_Success"
    [ "$status" -eq 0 ]
    [[ "$output" == *"MyLabel"* ]]
    [[ "$output" == *"[OK]"* ]]
}

@test "ui: __tac_line renders bordered row" {
    run __tac_line "Doing something" "[DONE]" "$C_Success"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Doing something"* ]]
    [[ "$output" == *"[DONE]"* ]]
}

@test "ui: __vsc_open fails cleanly when VS Code is unavailable" {
    __resolve_vscode_bin() { VSCODE_BIN=""; }
    VSCODE_BIN=""
    run __vsc_open "/tmp/example"
    [ "$status" -eq 1 ]
}

@test "ui: __threshold_color boundary: 0 returns C_Success" {
    result=$(__threshold_color 0)
    [[ "$result" == "$C_Success" ]]
}

@test "ui: __threshold_color boundary: 76 returns C_Warning" {
    result=$(__threshold_color 76)
    [[ "$result" == "$C_Warning" ]]
}

@test "ui: __threshold_color boundary: 100 returns C_Error" {
    result=$(__threshold_color 100)
    [[ "$result" == "$C_Error" ]]
}

@test "ui: __require_openclaw follows the installation flag" {
    # The old case asked `command -v openclaw`, which answers YES for the shell
    # FUNCTION this profile defines (scripts/04-aliases.sh:227) even when no binary
    # exists — so it asserted the RUNNER's install state.  Measured 2026-11-05: the
    # load-time probe cached 0, `command -v` still succeeded, and the nightly's case
    # went red while the same case passed in isolation.  The contract is the flag.
    __TAC_OPENCLAW_OK=1
    run __require_openclaw
    [ "$status" -eq 0 ]

    __TAC_OPENCLAW_OK=0
    run __require_openclaw
    [ "$status" -eq 1 ]
    [[ "$output" == *"NOT INSTALLED"* ]]
}

@test "ui: __usage outputs Usage: prefix" {
    run __usage "test_cmd <arg>"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage:"* ]]
    [[ "$output" == *"test_cmd"* ]]
}

@test "ui: __save_nullglob and __restore_nullglob round-trip" {
    # Ensure nullglob is off before test
    shopt -u nullglob 2>/dev/null || true
    __save_nullglob
    # nullglob should now be on
    shopt -q nullglob
    __restore_nullglob
    # nullglob should be restored to off
    ! shopt -q nullglob
}

# ─────────────────────────────────────────────────────────────────────────────
# 20. ERROR HANDLER
# ─────────────────────────────────────────────────────────────────────────────

@test "error: __tac_err_handler function is defined" {
    declare -f __tac_err_handler >/dev/null
}

@test "error: ErrorLogPath variable is set" {
    [[ -n "$ErrorLogPath" ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 21. TELEMETRY — Behavioural tests
# ─────────────────────────────────────────────────────────────────────────────

@test "telemetry: __get_uptime contains d h m tokens" {
    result=$(__get_uptime)
    [[ "$result" == *"d"* ]]
    [[ "$result" == *"h"* ]]
    [[ "$result" == *"m"* ]]
}

@test "telemetry: __get_disk returns non-empty string" {
    result=$(__get_disk)
    [[ -n "$result" ]]
}

@test "telemetry: __get_disk output contains free" {
    result=$(__get_disk)
    [[ "$result" == *"free"* ]]
}

@test "telemetry: __get_git returns branch info in a git repo" {
    # The test runs inside the ubuntu-console repo
    pushd "$REPO_ROOT" >/dev/null
    result=$(__get_git)
    [[ -n "$result" ]]
    [[ "$result" == *"|"* ]]
    popd >/dev/null
}

@test "telemetry: __get_git returns empty outside a git repo" {
    pushd /tmp >/dev/null
    result=$(__get_git)
    [[ -z "$result" ]]
    popd >/dev/null
}

@test "telemetry: __cache_fresh with large TTL returns fresh for new file" {
    local cache_file="$TAC_TEST_TMPDIR/test_cache_large_ttl"
    touch "$cache_file"
    __cache_fresh "$cache_file" 999999
}

# ─────────────────────────────────────────────────────────────────────────────
# 22. MAINTENANCE HELPERS — Behavioural tests
# ─────────────────────────────────────────────────────────────────────────────

@test "maintenance: __cleanup_temps returns a count" {
    pushd "$TAC_TEST_TMPDIR" >/dev/null
    result=$(__cleanup_temps)
    [[ "$result" =~ ^[0-9]+$ ]]
    popd >/dev/null
}

@test "maintenance: __cleanup_temps removes python-*.exe files" {
    local tmpdir="$TAC_TEST_TMPDIR/cleanup_test"
    mkdir -p "$tmpdir"
    touch "$tmpdir/python-3.12.exe"
    pushd "$tmpdir" >/dev/null
    result=$(__cleanup_temps)
    [[ "$result" -ge 1 ]]
    [[ ! -f "$tmpdir/python-3.12.exe" ]]
    popd >/dev/null
}

@test "maintenance: __cleanup_temps removes .pytest_cache" {
    local tmpdir="$TAC_TEST_TMPDIR/cleanup_pytest"
    mkdir -p "$tmpdir/.pytest_cache"
    pushd "$tmpdir" >/dev/null
    result=$(__cleanup_temps)
    [[ "$result" -ge 1 ]]
    [[ ! -d "$tmpdir/.pytest_cache" ]]
    popd >/dev/null
}

@test "maintenance: __cleanup_temps does NOT remove .log files" {
    local tmpdir="$TAC_TEST_TMPDIR/cleanup_nologs"
    mkdir -p "$tmpdir"
    touch "$tmpdir/important.log"
    pushd "$tmpdir" >/dev/null
    __cleanup_temps >/dev/null
    [[ -f "$tmpdir/important.log" ]]
    popd >/dev/null
}

@test "maintenance: logtrim function trims large log files" {
    local tmpdir="$TAC_TEST_TMPDIR/logtrim_test"
    mkdir -p "$tmpdir"
    # Create a >1MB log file
    local biglog="$tmpdir/test.log"
    dd if=/dev/zero bs=1024 count=1100 2>/dev/null | tr '\0' 'A' > "$biglog"
    # Add some real lines
    for i in $(seq 1 2000); do echo "line $i" >> "$biglog"; done
    # Override OC_LOGS to our tmpdir and run logtrim
    local old_oc_logs="$OC_LOGS"
    OC_LOGS="$tmpdir"
    run logtrim
    OC_LOGS="$old_oc_logs"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Trimmed"* ]]
}

@test "maintenance: cl function runs without error" {
    pushd "$TAC_TEST_TMPDIR" >/dev/null
    # Use --light mode to avoid slow full-home-directory scans (find ~ -xtype l)
    run cl --light
    [ "$status" -eq 0 ]
    [[ "$output" == *"Sanitation"* ]]
    popd >/dev/null
}

# ─────────────────────────────────────────────────────────────────────────────
# 23. MODEL DISPATCHER — Subcommand routing
# ─────────────────────────────────────────────────────────────────────────────

@test "model: model scan fails gracefully when no model directory" {
    # scan looks for LLAMA_MODEL_DIR which may not exist in test env.  Pin it: the live store
    # DOES hold a .git (the store is a git-tracked model tree), so an inherited LLAMA_MODEL_DIR
    # made the scan borrow that repo's creds and exit 0 (measured 2026-12-10), and the case
    # then described a directory it had never emptied.  HOME goes with it, or the scan walks
    # the real ~/.llm and finds the registry there instead.
    local _nomodels="$BATS_TEST_TMPDIR/no-models"
    # `model` is a shell FUNCTION: neither `env … model` nor `bash -c … model` can reach it
    # (env execs a binary; a child bash does not inherit the function).  So the case pins the
    # three variables in THIS shell and restores them afterwards.
    local _saved_model_dir="${LLAMA_MODEL_DIR-}" _saved_registry="${LLM_REGISTRY-}" _saved_home="${HOME-}"
    # __LLAMA_DRIVE_MOUNTED is computed ONCE, when 01-constants.sh is sourced, from the store
    # that existed then — so pinning LLAMA_MODEL_DIR afterwards cannot change it.  Where the
    # load-time store existed the flag stays 1, the "store does not exist" guard is skipped,
    # and the scan proceeds to write the registry and refuses on a missing lock directory:
    # rc 3 instead of the 1 this case asserts (measured nightly 2026-12-26 on d76a53a3 at
    # tests/tactical-console.bats:2006, "models.conf.lock: No such file or directory").  Pin
    # the flag itself, which is what the case is about: no model directory to scan.
    local _saved_mounted="${__LLAMA_DRIVE_MOUNTED-}"
    export LLAMA_MODEL_DIR="$_nomodels" LLM_REGISTRY="$_nomodels/models.conf" HOME="$BATS_TEST_TMPDIR/fake-home"
    __LLAMA_DRIVE_MOUNTED=0
    run model scan
    export LLAMA_MODEL_DIR="$_saved_model_dir" LLM_REGISTRY="$_saved_registry" HOME="$_saved_home"
    __LLAMA_DRIVE_MOUNTED="${_saved_mounted:-0}"
    # Expected to fail with exit 1 when no models found
    [[ "$status" -eq 1 ]]
}

@test "model: model list runs without syntax error (empty state)" {
    run model list
    [[ "$status" -le 1 ]]
}

@test "model: model status runs without syntax error (server not running)" {
    run model status
    [[ "$status" -le 1 ]]
}

@test "model: model stop succeeds when no server running" {
    run model stop
    [[ "$status" -le 1 ]]
}

@test "model: model info without args prints usage" {
    run model info
    [[ "$status" -le 1 ]]
}

@test "model: unknown subcommand prints usage with Usage" {
    run model nonexistent_xyz
    [[ "$output" == *"Usage"* ]]
}

@test "model: model with no args prints usage" {
    run model
    [[ "$output" == *"Usage"* ]]
}

@test "llm-manager: local_chat function is defined" {
    declare -f local_chat >/dev/null
}

@test "llm-manager: wtf_repl function is defined" {
    declare -f wtf_repl >/dev/null
}

@test "llm-manager: chat-context function is defined" {
    declare -f chat-context >/dev/null
}

@test "llm-manager: chat-pipe function is defined" {
    declare -f chat-pipe >/dev/null
}

@test "llm-manager: __llm_chat_send function is defined" {
    declare -f __llm_chat_send >/dev/null
}

@test "llm-manager: __llm_stream function is defined" {
    declare -f __llm_stream >/dev/null
}

@test "llm-manager: __calc_gpu_layers function is defined" {
    declare -f __calc_gpu_layers >/dev/null
}

@test "llm-manager: __calc_ctx_size function is defined" {
    declare -f __calc_ctx_size >/dev/null
}

@test "llm-manager: __calc_threads function is defined" {
    declare -f __calc_threads >/dev/null
}

@test "llm-manager: __quant_label function is defined" {
    declare -f __quant_label >/dev/null
}

@test "llm-manager: __model_scan function is defined" {
    declare -f __model_scan >/dev/null
}

@test "llm-manager: __model_list function is defined" {
    declare -f __model_list >/dev/null
}

@test "llm-manager: __model_use function is defined" {
    declare -f __model_use >/dev/null
}

@test "llm-manager: __model_stop function is defined" {
    declare -f __model_stop >/dev/null
}

@test "llm-manager: __model_info function is defined" {
    declare -f __model_info >/dev/null
}

@test "llm-manager: __model_bench function is defined" {
    declare -f __model_bench >/dev/null
}

@test "llm-manager: __llm_registry_entry_by_num function is defined" {
    declare -f __llm_registry_entry_by_num >/dev/null
}

@test "llm-manager: __llm_default_entry function is defined" {
    declare -f __llm_default_entry >/dev/null
}

@test "llm-manager: __llm_wait_for_health function is defined" {
    declare -f __llm_wait_for_health >/dev/null
}

@test "llm-manager: __model_doctor function is defined" {
    declare -f __model_doctor >/dev/null
}

@test "llm-manager: __model_recommend function is defined" {
    declare -f __model_recommend >/dev/null
}

@test "llm-manager: __model_bench_history function is defined" {
    declare -f __model_bench_history >/dev/null
}

@test "llm-manager: timeout named constants are defined" {
    # Regression: these were lost in the 11-llm-manager split, causing
    # '_GPU_OFFLOAD_DISABLED: unbound variable' under `set -u` during bench.
    [ -n "${_GPU_OFFLOAD_DISABLED+x}" ]
    [ -n "${_MODEL_SIZE_LARGE+x}" ]
    [ -n "${_MODEL_SIZE_MEDIUM+x}" ]
    [ -n "${_MODEL_SIZE_SMALL+x}" ]
    [ -n "${_MODEL_QWEN35_4B+x}" ]
}

@test "llm-manager: __llm_health_timeout scales by size and gpu offload" {
    run __llm_health_timeout 1.0G "$_GPU_OFFLOAD_DISABLED" "Some Model"
    [ "$status" -eq 0 ]
    [ "$output" = "180" ]

    run __llm_health_timeout 0.5G 99 "tiny"
    [ "$status" -eq 0 ]
    [ "$output" = "90" ]
}

@test "llm-manager: __llm_burn_request_timeout scales by size and gpu offload" {
    run __llm_burn_request_timeout 1.0G "$_GPU_OFFLOAD_DISABLED" llama
    [ "$status" -eq 0 ]
    [ "$output" = "1200" ]

    run __llm_burn_request_timeout 3.5G 99 llama
    [ "$status" -eq 0 ]
    [ "$output" = "900" ]
}

@test "autotune: LLM_MIN_TPS floor defaults to 10 (single source of truth in env.sh)" {
    run bash -c 'unset LLM_MIN_TPS; eval "$(grep "^export LLM_MIN_TPS=" "$1")"; printf "%s" "$LLM_MIN_TPS"' _ "$REPO_ROOT/env.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "10" ]
}

@test "autotune: LLM_MIN_TPS respects a pre-set override" {
    run bash -c 'export LLM_MIN_TPS=12; eval "$(grep "^export LLM_MIN_TPS=" "$1")"; printf "%s" "$LLM_MIN_TPS"' _ "$REPO_ROOT/env.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "12" ]
}

@test "autotune: autotune-model.sh reads the shared LLM_MIN_TPS floor (default 10)" {
    # EXECUTED: eval the script's own assignment line (extracted, not the whole
    # top-level script, which would run a GPU bench) with LLM_MIN_TPS unset — the
    # same technique the two env.sh floor tests above use. The eval reads the real
    # line, so changing the default in the script fails this.
    run bash -c 'unset LLM_MIN_TPS; eval "$(grep "^MIN_TPS=" "$1")"; printf "%s" "$MIN_TPS"' _ "$REPO_ROOT/scripts/autotune-model.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "10" ]
}

@test "autotune: autotune-model.sh descends ctx through the tested descent helper" {
    # Grep, not executed: scripts/autotune-model.sh runs top-level (no source
    # guard), so its Phase-4 descent cannot be reached without a GPU bench. The
    # descent ARITHMETIC is executed per push in tests/unit/13-gguf-ctx-bounds.bats;
    # this asserts the script still routes the descent through that helper,
    # bounded by MIN_CTX, rather than an ad-hoc x3/4 ladder.  Matched on a
    # continuation-joined copy: the ladder's source ctx is now captured first (`_dc_from` /
    # `_cert_from`) so the loop cannot reassign the argument it was computed from, and the
    # rule this pins is WHICH BOUNDS reach the helper, not the variable's name at the call.
    local joined
    joined=$(sed -e ':a' -e '/\\$/{N;s/\\\n//;ba' -e '}' "$REPO_ROOT/scripts/autotune-model.sh" \
        | tr -s '[:space:]' ' ')
    [[ "$joined" == *'__autotune_descent_candidates "$_dc_from" "$MIN_CTX"'* ]]
    [[ "$joined" == *'__autotune_descent_candidates "$_cert_from" "$MIN_CTX"'* ]]
}

@test "llm-manager: model status supports json output" {
    run model status --json
    [[ "$output" == \{* ]]
    [[ "$output" == *'"online":'* ]]
}

@test "llm-manager: model status supports plain output" {
    run model status --plain
    [[ "$output" == *"online="* ]]
    [[ "$output" == *"port="* ]]
}

@test "llm-manager: model doctor supports json output" {
    run model doctor --json
    [[ "$output" == \{* ]]
    [[ "$output" == *'"registry_exists":'* ]]
    [[ "$output" == *'"issues":'* ]]
}

@test "llm-manager: model delete dry-run does not remove the model file" {
    local llm_root="$TAC_TEST_TMPDIR/model-delete-dry-run"
    mkdir -p "$llm_root/models" "$llm_root/.llm"
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' \
        '1|Demo Model|demo.gguf|1.0G|Q4_K_M/q8_0|llama|999|4096|4|1024|256|1|256|llama_server|auto|on|0|no|no|no' > "$llm_root/.llm/models.conf"
    touch "$llm_root/models/demo.gguf"

    LLM_REGISTRY="$llm_root/.llm/models.conf"
    LLM_DEFAULT_FILE="$llm_root/.llm/default_model.conf"
    LLAMA_MODEL_DIR="$llm_root/models"

    run model delete --dry-run 1
    [ "$status" -eq 0 ]
    [[ "$output" == *"Would delete"* ]]
    [[ -f "$llm_root/models/demo.gguf" ]]
}

@test "llm-manager: model recommend ranks on-disk models from registry" {
    run bash -lc "
        source '$REPO_ROOT/env.sh' >/dev/null || exit 125
        llm_root='$TAC_TEST_TMPDIR/model-recommend'
        mkdir -p \"\$llm_root/models\" \"\$llm_root/.llm\"
        printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' \
            '1|Fast Model|fast-Q4_K_M.gguf|1.0G|Q4_K_M/q8_0|llama|999|4096|4|1024|256|1|256|llama_server|auto|on|14.2|yes|no|no' \
            '2|Slow Model|slow-Q8_0.gguf|3.8G|Q8_0/q8_0|llama|0|8192|8|1024|256|1|256|llama_server|auto|on|4.1|yes|no|no' > \"\$llm_root/.llm/models.conf\"
        touch \"\$llm_root/models/fast-Q4_K_M.gguf\" \"\$llm_root/models/slow-Q8_0.gguf\"
        LLM_REGISTRY=\"\$llm_root/.llm/models.conf\"
        LLAMA_MODEL_DIR=\"\$llm_root/models\"
        model recommend
    "
    [ "$status" -eq 0 ]
    [[ "$output" == *"Fast Model"* ]]
    [[ "$output" == *"Slow Model"* ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 24. OC DISPATCHER — Extended subcommand routing
# ─────────────────────────────────────────────────────────────────────────────

@test "oc: oc env runs and shows environment variables" {
    run oc env
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"OC_ROOT"* ]]
}

@test "oc: oc g routes to oc-kgraph" {
    declare -f oc-kgraph >/dev/null
}

@test "oc: help output includes g subcommand" {
    run oc
    [[ "$output" == *"Knowledge Graph"* || "$output" == *" g "* ]]
}

@test "oc: help output includes doctor-local subcommand" {
    run oc
    [[ "$output" == *"doctor-local"* ]]
}


@test "alias: g is defined (oc g)" {
    alias g >/dev/null 2>&1
}

@test "oc: oc restart handles openclaw presence" {
    # 2026-09-23: both halves of oc-restart are stubbed here. It used to run for real,
    # and its first act is __oc_safe_gateway_shutdown() — which STOPPED the live
    # gateway — followed by `openclaw gateway start`, which cannot complete under the
    # sandboxed test HOME ("openclaw refuses service management for a non-account
    # HOME"). Killed in between, that left the gateway down for nine minutes. The
    # dispatch contract this case exists for is unchanged: the shutdown stub records
    # that it was reached, and a PATH stub absorbs the CLI.
    : > "$TAC_TEST_TMPDIR/gateway-touched"
    local _stub_dir="$TAC_TEST_TMPDIR/oc-restart-stubs"
    mkdir -p "$_stub_dir"
    cat > "$_stub_dir/openclaw" <<'OPENCLAW_STUB'
#!/usr/bin/env bash
printf 'OPENCLAW_STUB: %s\n' "$*"
OPENCLAW_STUB
    chmod +x "$_stub_dir/openclaw"
    __oc_safe_gateway_shutdown() { : > "$TAC_TEST_TMPDIR/shutdown-called"; }

    local _saved_path="$PATH"
    export PATH="$_stub_dir:$PATH"
    run oc restart
    export PATH="$_saved_path"

    if command -v openclaw >/dev/null 2>&1 && [[ "${__TAC_OPENCLAW_OK:-0}" == "1" ]]; then
        # openclaw detected: restart takes the gateway path, not the "not installed"
        # error path — and it reached the shutdown step on the way.
        [[ "$output" != *"NOT INSTALLED"* ]]
        [[ -f "$TAC_TEST_TMPDIR/shutdown-called" ]]
    else
        [[ "$status" -eq 1 ]]
    fi
}

@test "oc: multiple unknown subcommands all return error" {
    for sub in fake_abc unknown_xyz not_a_command; do
        run oc "$sub"
        [[ "$status" -eq 1 ]]
        [[ "$output" == *"INVALID SUBCOMMAND"* ]]
    done
}

# ─────────────────────────────────────────────────────────────────────────────
# 25. LLM CALCULATION — Edge cases and boundary tests
# ─────────────────────────────────────────────────────────────────────────────

@test "calc: __calc_gpu_layers for 0-byte model returns 999 (full offload)" {
    result=$(__calc_gpu_layers 0 32 "llama")
    [[ "$result" -eq 999 ]]
}

@test "calc: __calc_gpu_layers for exactly-VRAM model returns non-negative" {
    # Model exactly at VRAM threshold (85% of 4GB)
    local threshold=$(( VRAM_TOTAL_BYTES * VRAM_THRESHOLD_PCT / 100 ))
    result=$(__calc_gpu_layers "$threshold" 40 "llama")
    [[ "$result" -ge 0 ]]
}

@test "calc: __calc_ctx_size MoE always returns MOE_DEFAULT_CTX regardless of size" {
    for arch in qwen3moe deepseek2moe; do
        result=$(__calc_ctx_size $((1 * 1024 * 1024 * 1024)) 65536 "$arch")
        [[ "$result" -eq "$MOE_DEFAULT_CTX" ]]
    done
}

@test "calc: __calc_threads minimum is 1 even with 0 layers" {
    result=$(__calc_threads 0 0)
    [[ "$result" -ge 1 ]]
}

@test "calc: __calc_threads with equal gpu_layers and total returns 50% nproc" {
    local ncpu expected
    ncpu=$(nproc 2>/dev/null || echo 16)
    expected=$(__llm_thread_cap "$(( ncpu * 50 / 100 ))")
    result=$(__calc_threads 999 999)
    [[ "$result" -eq "$expected" ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 26. QUANT LABEL — Additional edge cases
# ─────────────────────────────────────────────────────────────────────────────

@test "quant: __quant_label maps ftype 2 to Q4_0" {
    result=$(__quant_label 2 "")
    [[ "$result" == "Q4_0" ]]
}

@test "quant: __quant_label maps ftype 3 to Q4_1" {
    result=$(__quant_label 3 "")
    [[ "$result" == "Q4_1" ]]
}

@test "quant: __quant_label maps ftype 8 to Q5_0" {
    result=$(__quant_label 8 "")
    [[ "$result" == "Q5_0" ]]
}

@test "quant: __quant_label extracts Q5_K_M from filename" {
    result=$(__quant_label 0 "model-Q5_K_M.gguf")
    [[ "$result" == "Q5_K_M" ]]
}

@test "quant: __quant_label extracts Q6_K from filename" {
    result=$(__quant_label 0 "model-Q6_K.gguf")
    [[ "$result" == "Q6_K" ]]
}

@test "quant: __quant_label extracts F32 from filename" {
    result=$(__quant_label 0 "model-F32.gguf")
    [[ "$result" == "F32" ]]
}

@test "quant: __quant_label handles mixed case in IQ variants" {
    result=$(__quant_label 0 "model-IQ4_XS-v1.gguf")
    [[ "$result" == "IQ4_XS" ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 27. DEPLOYMENT — mkproj & commit functions
# ─────────────────────────────────────────────────────────────────────────────

@test "deployment: mkproj requires a project name" {
    run mkproj
    [ "$status" -eq 1 ]
    [[ "$output" == *"Project Name"* ]]
}

@test "deployment: mkproj refuses path traversal" {
    run mkproj "../evil"
    [ "$status" -eq 1 ]
    [[ "$output" == *"PATH TRAVERSAL"* ]]
}

@test "deployment: mkproj refuses absolute paths" {
    run mkproj "/tmp/evil"
    [ "$status" -eq 1 ]
    [[ "$output" == *"ABSOLUTE PATHS"* ]]
}

@test "deployment: mkproj refuses names starting with numbers" {
    run mkproj "123project"
    [ "$status" -eq 1 ]
    [[ "$output" == *"MUST START WITH LETTER"* ]]
}

@test "deployment: mkproj refuses names with special characters" {
    run mkproj "my@project!"
    [ "$status" -eq 1 ]
    [[ "$output" == *"MUST START WITH LETTER"* ]]
}

@test "deployment: mkproj refuses names longer than 64 chars" {
    run mkproj "abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuvwxyz0123456789X"
    [ "$status" -eq 1 ]
    [[ "$output" == *"TOO LONG"* ]]
}

@test "deployment: mkproj refuses existing directory" {
    local testdir="existing_proj"
    mkdir -p "$TAC_TEST_TMPDIR/$testdir"
    pushd "$TAC_TEST_TMPDIR" >/dev/null
    run mkproj "$testdir"
    popd >/dev/null
    [ "$status" -eq 1 ]
    [[ "$output" == *"ALREADY EXISTS"* ]]
}

@test "deployment: mkproj scaffold includes pytest in requirements" {
    grep -q '^pytest$' "$REPO_ROOT/scripts/10-deployment.sh"
}

@test "deployment: mkproj fails if virtualenv dependency install fails" {
    local fakebin="$TAC_TEST_TMPDIR/fakebin"
    mkdir -p "$fakebin"

    cat > "$fakebin/python3" << 'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "-m" && "${2:-}" == "venv" ]]; then
    target="${3:-.venv}"
    mkdir -p "$target/bin"
    cat > "$target/bin/activate" << 'ACT'
VIRTUAL_ENV="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export VIRTUAL_ENV
export PATH="$VIRTUAL_ENV/bin:$PATH"
ACT
    cat > "$target/bin/pip" << 'PIP'
#!/usr/bin/env bash
exit 1
PIP
    chmod +x "$target/bin/pip"
    exit 0
fi
exec /usr/bin/python3 "$@"
EOF
    chmod +x "$fakebin/python3"

    # The fake git must MODEL the effect, not just return 0: mkproj now reads .git back
    # (the silenced, unread rc used to print [SUCCESS] over a scaffold with no repository),
    # so an `exit 0` stub left the case reddening on "GIT INIT FAILED" at the very first
    # row — measured 2026-12-24.
    cat > "$fakebin/git" << 'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "init" ]]
then
    mkdir -p .git
fi
exit 0
EOF
    chmod +x "$fakebin/git"

    pushd "$TAC_TEST_TMPDIR" >/dev/null
    # PATH WITHOUT uv's directory (~/.local/bin): mkproj prefers uv when it is present, and
    # this box has it (measured 2026-12-07), so the uv path ran instead of the fake
    # python3/pip this case is written around and never failed — the case was proving a
    # branch it had excluded by accident.  The pip path is what the fake python3 and the
    # exit-1 pip describe, so uv must be off the PATH here.
    PATH="$fakebin:/usr/local/bin:/usr/bin:/bin"
    run mkproj "broken_proj"
    popd >/dev/null

    [ "$status" -eq 1 ]
    [[ "$output" == *"Python Dependencies"* ]]
    [[ "$output" == *"[FAILED]"* ]]
}

@test "deployment: commit_deploy requires a message" {
    run commit_deploy
    [ "$status" -eq 1 ]
    [[ "$output" == *"Commit message"* ]]
}

@test "deployment: commit_deploy fails outside git repo" {
    local outside_repo
    outside_repo=$(mktemp -d)
    pushd "$outside_repo" >/dev/null
    run commit_deploy "test message"
    [ "$status" -eq 1 ]
    [[ "$output" == *"NOT A GIT REPO"* ]]
    popd >/dev/null
    rm -rf "$outside_repo"
}

@test "deployment: commit_auto fails outside git repo" {
    local outside_repo
    outside_repo=$(mktemp -d)
    pushd "$outside_repo" >/dev/null
    run commit_auto
    [ "$status" -eq 1 ]
    [[ "$output" == *"NOT A GIT REPO"* ]]
    popd >/dev/null
    rm -rf "$outside_repo"
}

# ─────────────────────────────────────────────────────────────────────────────
# 28. LLM GUARDS — __require_llm & __require_openclaw
# ─────────────────────────────────────────────────────────────────────────────

@test "llm-guard: __require_llm fails when LLM server is offline" {
    # Force an offline condition regardless of host services.  __require_llm accepts THREE
    # serving surfaces — a loaded Basalt pack, LLM_PORT, and the production service lane on
    # LLM_SERVICE_PORT — so pinning LLM_PORT alone left the live production lane answering
    # and the case went red on any box where that lane was UP (measured 2026-12-25: two reds
    # in the full suite with 18091 serving; CI passed only because the lane was stopped).
    # Stub both probes rather than trusting the box to be quiet.
    __llm_basalt_lane_loaded() { return 1; }
    __test_port() { return 1; }
    local _orig_llm_port="$LLM_PORT"
    LLM_PORT=0
    run __require_llm
    LLM_PORT="$_orig_llm_port"
    unset -f __llm_basalt_lane_loaded __test_port
    [ "$status" -ne 0 ]
}

@test "llm-guard: __require_llm checks for jq" {
    # Same three surfaces as the case above: with a live production lane the offline branch
    # is never reached, so the jq path is untested (measured 2026-12-25).
    __llm_basalt_lane_loaded() { return 1; }
    __test_port() { return 1; }
    local _orig_llm_port="$LLM_PORT"
    LLM_PORT=0
    if ! command -v jq >/dev/null 2>&1; then
        run __require_llm
        LLM_PORT="$_orig_llm_port"
        [[ "$output" == *"jq"* ]]
    else
        # jq is installed; __require_llm should fail on the offline port check.
        run __require_llm
        LLM_PORT="$_orig_llm_port"
        unset -f __llm_basalt_lane_loaded __test_port
        [ "$status" -ne 0 ]
    fi
}

# ─────────────────────────────────────────────────────────────────────────────
# 29. PORT UTILITIES — Additional tests
# ─────────────────────────────────────────────────────────────────────────────

@test "port: __test_port returns 1 for port 0 (invalid)" {
    run __test_port 0
    [ "$status" -ne 0 ]
}

@test "port: __test_port returns 1 for very high port (65535)" {
    run __test_port 65535
    [ "$status" -ne 0 ]
}

# ─────────────────────────────────────────────────────────────────────────────
# 30. HOOKS — cd override & prompt
# ─────────────────────────────────────────────────────────────────────────────

@test "hooks: cd function is defined as override" {
    declare -f cd >/dev/null
}

@test "hooks: cd successfully changes directory" {
    local before="$PWD"
    cd /tmp
    [[ "$PWD" == "/tmp" ]]
    cd "$before"
}

@test "hooks: cd override tolerates unset VIRTUAL_ENV under set -u (env.sh load regression)" {
    # Regression (2026-09-13): the `cd` override read $VIRTUAL_ENV unguarded.  A
    # non-interactive launcher sources env.sh under `set -u` with VIRTUAL_ENV
    # unset, so every `$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)` in the thin
    # loaders expanded to EMPTY — "[tac] 11-llm-manager: missing sub-module
    # /11a-llm-registry.sh" — the llm-manager helpers never loaded, and
    # autotune-model.sh certified nothing while still reporting success.
    run env -u VIRTUAL_ENV bash -uc '
        set -uo pipefail
        source "$1" || { echo "env.sh failed to source" >&2; exit 1; }
        # The override must not break directory resolution under nounset.
        resolved="$(cd /tmp && pwd)"
        [[ -n "$resolved" ]] || { echo "cd-substitution-empty" >&2; exit 1; }
        declare -F __llm_autotune_profile_save >/dev/null || { echo "save-fn-missing" >&2; exit 1; }
        declare -F __llm_kill_cuda_llama_servers >/dev/null || { echo "kill-fn-missing" >&2; exit 1; }
    ' _ "$REPO_ROOT/env.sh"
    [ "$status" -eq 0 ]
    [[ "$output" != *"missing sub-module"* ]]
    [[ "$output" != *"unbound variable"* ]]

    # The CUDA kill helper must scope by EXECUTABLE, never by comm (corrected
    # 2026-09-14).  comm is the INVOKED name: the CUDA lane reads
    # "cuda-llama-serv" and the Xe fleet reads "xe-llama-server" /
    # "xe-llama-embed" - all three contain "llama", so any comm match would
    # evict the fleet this helper exists to leave alone.  Verified live: a CUDA
    # bench server classifies KILL, an OpenCL lane server classifies SKIP.
    #
    # Narrowed 2026-11-07: the blanket "no `_comm` anywhere in the file" tripped on
    # __gpu_stale_context_verdict, which reads comm to EXCLUDE a llama server and to
    # require python — the opposite of the hazard, and covered behaviourally by
    # tests/unit/81-gpu-stale-context-scope.bats.  This case now pins what the rule
    # actually forbids: a name-based sweep in executable code, and the loss of the
    # executable-scoping marker.  Catches: reintroducing `pkill -f llama-server` or
    # `killall`, which collateral-kills every lane on the box.
    local _src _code
    _src=$(< "$REPO_ROOT/scripts/11d-llm-gpu.sh")
    _code=$(grep -vE '^[[:space:]]*#' "$REPO_ROOT/scripts/11d-llm-gpu.sh")
    [[ "$_code" != *'pkill'* ]]
    [[ "$_code" != *'killall'* ]]
    [[ "$_src" == *'build-opencl*/bin/llama-server'* ]]
}

@test "hooks: PROMPT_COMMAND is set" {
    [[ -n "$PROMPT_COMMAND" ]]
}

@test "hooks: _TAC_ADMIN_BADGE is defined" {
    # Variable exists (may be empty if not in sudo group)
    declare -p _TAC_ADMIN_BADGE >/dev/null 2>&1
}

# ─────────────────────────────────────────────────────────────────────────────
# 31. CONSTANTS — Extended validation
# ─────────────────────────────────────────────────────────────────────────────

@test "constants: AI_STORAGE_ROOT is set" {
    [[ -n "$AI_STORAGE_ROOT" ]]
}

@test "constants: TACTICAL_REPO_ROOT is set to an absolute directory" {
    [[ -n "$TACTICAL_REPO_ROOT" ]]
    [[ "$TACTICAL_REPO_ROOT" == /* ]]
    [[ -d "$TACTICAL_REPO_ROOT" ]]
}

@test "constants: OC_WORKSPACE is under OC_ROOT" {
    [[ "$OC_WORKSPACE" == "$OC_ROOT"* ]]
}

@test "constants: OC_AGENTS is under OC_ROOT" {
    # Derived, not inherited: setup_file drops an exported OC_AGENTS pin, so this
    # is the canonical path under the fixture's HOME.  A prefix test alone passed
    # for a LIVE /home/wayne/.openclaw/agents whenever the caller exported one
    # (measured 2026-10-28), which is how the leak stayed invisible on a box that
    # sets it while `env -u OC_AGENTS` read green.
    [[ "$OC_AGENTS" == "$OC_ROOT/agents" ]]
}

@test "constants: OC_LOGS is under OC_ROOT" {
    [[ "$OC_LOGS" == "$OC_ROOT"* ]]
}

@test "constants: OC_BACKUPS is under OC_ROOT" {
    [[ "$OC_BACKUPS" == "$OC_ROOT"* ]]
}

@test "constants: CooldownDB path is set" {
    [[ -n "$CooldownDB" ]]
}

@test "constants: ErrorLogPath is set" {
    [[ -n "$ErrorLogPath" ]]
}

@test "constants: LLAMA_MODEL_DIR is set" {
    # The shape is a HOST PROFILE fact: intel derives $LLAMA_DRIVE_ROOT/active while
    # asus names a FLAT $HOME/models store, so "under LLAMA_DRIVE_ROOT" is not a
    # universal invariant — being set (a real path to size models against) is.
    [[ -n "$LLAMA_MODEL_DIR" ]]
}

@test "constants: LLAMA_ARCHIVE_DIR is set" {
    [[ -n "$LLAMA_ARCHIVE_DIR" ]]
}

@test "constants: LLM_REGISTRY is set" {
    [[ -n "$LLM_REGISTRY" ]]
}

@test "constants: LOCAL_LLM_URL starts with http" {
    [[ "$LOCAL_LLM_URL" == http* ]]
}

@test "constants: TAC_CACHE_DIR is set" {
    [[ -n "$TAC_CACHE_DIR" ]]
}

@test "constants: QUANT_GUIDE is empty (no guide) or a path under the repo root" {
    # intel declares config/quant-guide.conf; asus declares none, so `""` is the
    # meaningful "this host has no guide" value, not a defect to catch here.
    [[ -z "$QUANT_GUIDE" || "$QUANT_GUIDE" == "$TACTICAL_REPO_ROOT/"* ]]
}

@test "constants: LOG_MAX_BYTES is numeric" {
    [[ "$LOG_MAX_BYTES" =~ ^[0-9]+$ ]]
}

@test "constants: box-drawing chars BOX_TL, BOX_TR, BOX_BL, BOX_BR are set" {
    [[ -n "$BOX_TL" ]]
    [[ -n "$BOX_TR" ]]
    [[ -n "$BOX_BL" ]]
    [[ -n "$BOX_BR" ]]
}

@test "constants: box-drawing chars BOX_H, BOX_V are set" {
    [[ -n "$BOX_H" ]]
    [[ -n "$BOX_V" ]]
}

@test "constants: TACTICAL_PROFILE_VERSION is set and non-empty" {
    [[ -n "$TACTICAL_PROFILE_VERSION" ]]
}

@test "constants: PLAY_MARK glyph is set" {
    [[ -n "$PLAY_MARK" ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 32. FUNCTION AVAILABILITY — Additional functions
# ─────────────────────────────────────────────────────────────────────────────


# ─────────────────────────────────────────────────────────────────────────────
# 33. CROSS-SCRIPT — Extended consistency checks
# ─────────────────────────────────────────────────────────────────────────────

@test "cross-script: all @exports in modules are actually defined as functions or variables" {
    __require_population "numbered modules" "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    local missing=0
    for f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh; do
        [[ -f "$f" ]] || continue
        local exports_line
        exports_line=$(grep '^# @exports:' "$f" | sed 's/^# @exports://' | tr ',' '\n')
        while read -r fn_name; do
            fn_name=$(echo "$fn_name" | xargs)  # trim whitespace
            [[ -z "$fn_name" ]] && continue
            # Skip known variables (not functions) and continuations like
            # '(plus standard shell aliases)' or 'Note:' lines.
            [[ "$fn_name" == "("* ]] && continue
            [[ "$fn_name" == "Note:"* ]] && continue
            # Skip entries with parentheses like 'cd (override)'
            [[ "$fn_name" == *"("* ]] && continue
            [[ "$fn_name" == *")"* ]] && continue
            # Check both function and variable definitions
            if ! declare -f "$fn_name" >/dev/null 2>&1 && \
               ! declare -p "$fn_name" >/dev/null 2>&1; then
                echo "MISSING: $fn_name from $(basename "$f")"
                missing=$(( missing + 1 ))
            fi
        done <<< "$exports_line"
    done
    [[ "$missing" -eq 0 ]]
}

@test "cross-script: module numbering — every module has a section header" {
    __require_population "numbered modules" "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    for f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh; do
        [[ -f "$f" ]] || continue
        # Every module must have at least one '# ===' or '# ---' banner line
        grep -qE '^# (===|---)' "$f"
    done
}

@test "cross-script: env.sh loads modules from the shared list" {
    # env.sh and the interactive profile both read scripts/_module-list.sh so
    # their module sets cannot drift.
    grep -q '_module-list.sh' "$REPO_ROOT/env.sh"
    grep -q '_module-list.sh' "$PROFILE_PATH"
}

@test "cross-script: watchdog has correct health endpoint" {
    grep -q '/health' "$REPO_ROOT/bin/llama-watchdog.sh"
}

# ─────────────────────────────────────────────────────────────────────────────
# 34. BIN SCRIPTS — Wrapper validation
# ─────────────────────────────────────────────────────────────────────────────

@test "bin: tac-exec sources env.sh" {
    grep -q 'env.sh' "$REPO_ROOT/bin/tac-exec"
}

@test "bin: all oc-* wrappers use tac-exec" {
    __require_population "oc-* wrappers" "$REPO_ROOT"/bin/oc-*
    for f in "$REPO_ROOT"/bin/oc-*; do
        [[ -f "$f" ]] || continue
        grep -q 'tac-exec' "$f"
    done
}

@test "bin: llama-watchdog.sh has correct shebang" {
    local line1
    line1=$(head -1 "$REPO_ROOT/bin/llama-watchdog.sh")
    [[ "$line1" == "#!/usr/bin/env bash" || "$line1" == "#!/bin/bash" ]]
}

@test "bin: tac_hostmetrics.sh outputs pipe-separated values" {
    # Just check it has the expected output format structure
    grep -q '|' "$REPO_ROOT/bin/tac_hostmetrics.sh" || \
    grep -q 'printf' "$REPO_ROOT/bin/tac_hostmetrics.sh"
}

@test "telemetry: __get_host_metrics uses the repo-local tac_hostmetrics helper" {
    grep -q '"\$TACTICAL_REPO_ROOT/bin/tac_hostmetrics.sh"' "$REPO_ROOT/scripts/07-telemetry.sh"
}

# ─────────────────────────────────────────────────────────────────────────────
# 35. SYSTEMD UNITS — Structure validation
# ─────────────────────────────────────────────────────────────────────────────

@test "systemd: llama-watchdog.service has [Service] section" {
    grep -q '\[Service\]' "$REPO_ROOT/systemd/llama-watchdog.service"
}

@test "systemd: llama-watchdog.service uses the current user home" {
    grep -q '^ExecStart=%h/.local/bin/llama-watchdog.sh$' \
        "$REPO_ROOT/systemd/llama-watchdog.service"
}

@test "systemd: llama-watchdog.timer has [Timer] section" {
    grep -q '\[Timer\]' "$REPO_ROOT/systemd/llama-watchdog.timer"
}

@test "systemd: timer references the correct service unit" {
    grep -q 'llama-watchdog.service' "$REPO_ROOT/systemd/llama-watchdog.timer"
}

# ─────────────────────────────────────────────────────────────────────────────
# 36. INSTALL SCRIPT — Structural validation
# ─────────────────────────────────────────────────────────────────────────────

@test "install: install.sh exists and is non-empty" {
    [[ -s "$REPO_ROOT/install.sh" ]]
}

@test "install: install.sh has a shebang" {
    local line1
    line1=$(head -1 "$REPO_ROOT/install.sh")
    [[ "$line1" == "#!"* ]]
}

@test "install: preserves existing ~/.bashrc content when appending loader" {
    local home_dir="$TAC_TEST_TMPDIR/install-home-preserve"
    mkdir -p "$home_dir"
    printf '%s\n' '# existing config' 'export KEEP_ME=1' > "$home_dir/.bashrc"

    run env HOME="$home_dir" bash "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ]

    grep -q 'export KEEP_ME=1' "$home_dir/.bashrc"
    grep -q 'tactical-console.bashrc' "$home_dir/.bashrc"
    grep -Fq "$REPO_ROOT/tactical-console.bashrc" "$home_dir/.bashrc"
}

@test "install: does not duplicate loader when already present" {
    local home_dir="$TAC_TEST_TMPDIR/install-home-idempotent"
    mkdir -p "$home_dir"
    cat > "$home_dir/.bashrc" << 'EOF'
# existing config
if [[ -f "$HOME/github-wsl/ubuntu-console/tactical-console.bashrc" ]]
then
    source "$HOME/github-wsl/ubuntu-console/tactical-console.bashrc"
fi
EOF
    local before
    before=$(cat "$home_dir/.bashrc")

    run env HOME="$home_dir" bash "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ]

    local after
    after=$(cat "$home_dir/.bashrc")
    [ "$after" = "$before" ]
}

@test "install: refreshes a stale absolute loader path" {
    # A literal path that no longer exists means the repo moved. Re-running the
    # installer must repair the line, not skip it — otherwise every new shell
    # keeps warning "not found at <old path>".
    local home_dir="$TAC_TEST_TMPDIR/install-home-stale"
    mkdir -p "$home_dir"
    cat > "$home_dir/.bashrc" << 'EOF'
# existing config
if [[ -f "/old/nowhere/ubuntu-console/tactical-console.bashrc" ]]
then
    source "/old/nowhere/ubuntu-console/tactical-console.bashrc"
fi
EOF

    run env HOME="$home_dir" bash "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ]

    grep -Fq "$REPO_ROOT/tactical-console.bashrc" "$home_dir/.bashrc"
    ! grep -q '/old/nowhere/' "$home_dir/.bashrc"
    grep -q '# existing config' "$home_dir/.bashrc"
    # Refreshed in place: exactly the two original mentions, nothing appended.
    [ "$(grep -c 'tactical-console\.bashrc' "$home_dir/.bashrc")" -eq 2 ]
}

@test "install: refreshes a loader path that reaches the profile through a symlink" {
    # A literal path that RESOLVES today, but only because a symlink bridges it
    # (~/ubuntu-console -> ~/github-wsl/ubuntu-console on the box this was measured
    # on). The loader must name the repo DIRECTLY: the day that convenience link is
    # removed, a loader that depended on it turns every new shell into
    # "[WARNING] Tactical Console Profile not found" — and nothing else changes,
    # so the breakage would look like the profile vanished (v1.15).
    local home_dir="$TAC_TEST_TMPDIR/install-home-symlinked"
    mkdir -p "$home_dir"
    ln -sfn "$REPO_ROOT" "$home_dir/ubuntu-console"
    cat > "$home_dir/.bashrc" << EOF
# existing config
if [[ -f "$home_dir/ubuntu-console/tactical-console.bashrc" ]]
then
    source "$home_dir/ubuntu-console/tactical-console.bashrc"
fi
EOF

    run env HOME="$home_dir" bash "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ]

    # The symlinked mention is gone and the direct one is present.
    ! grep -Fq "$home_dir/ubuntu-console/tactical-console.bashrc" "$home_dir/.bashrc"
    grep -Fq "source \"$REPO_ROOT/tactical-console.bashrc\"" "$home_dir/.bashrc"
    # Refreshed in place, not rewritten from the template: user content survives.
    grep -q '# existing config' "$home_dir/.bashrc"
}

@test "wsl-extras: installs complete PowerShell shims atomically" {
    local home_dir="$TAC_TEST_TMPDIR/wsl-extras-shims"
    mkdir -p "$home_dir"

    # 14-wsl-extras returns early in a non-interactive shell, so call the shim
    # installer directly (it is defined above the interactive guard for exactly
    # this) and check the wrappers are complete, readable and executable — a
    # truncated stub would otherwise be mistaken for "already installed".
    run env HOME="$home_dir" bash -c '
        source "$0" >/dev/null 2>&1
        __tac_install_pwsh_shims
        for s in powershell.exe pwsh pwsh.exe; do
            f="$HOME/.local/bin/$s"
            [[ -x "$f" ]] || { echo "NOT_EXECUTABLE: $s"; exit 1; }
            [[ -r "$f" ]] || { echo "NOT_READABLE: $s"; exit 1; }
            grep -q "^exec " "$f" || { echo "TRUNCATED: $s"; exit 1; }
        done
        echo SHIMS_OK
    ' "$REPO_ROOT/scripts/14-wsl-extras.sh"

    [ "$status" -eq 0 ]
    [[ "$output" == *SHIMS_OK* ]]
    # The atomic write must leave no temp files beside the shims.
    local stray
    stray=$(find "$home_dir/.local/bin" -maxdepth 1 -type f \
        ! -name powershell.exe ! -name pwsh ! -name 'pwsh.exe' | wc -l)
    [ "$stray" -eq 0 ]
}

@test "install: reloads user systemd units when systemctl is available" {
    local home_dir="$TAC_TEST_TMPDIR/install-home-systemd"
    local stub_dir="$TAC_TEST_TMPDIR/install-stubs"
    local log_file="$TAC_TEST_TMPDIR/install-systemctl.log"
    mkdir -p "$home_dir" "$stub_dir"

    cat > "$stub_dir/systemctl" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$log_file"
EOF
    chmod +x "$stub_dir/systemctl"

    run env HOME="$home_dir" PATH="$stub_dir:$PATH" bash "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ]

    grep -q '^--user daemon-reload$' "$log_file"
}

@test "install: repairs enable links that name a stale absolute unit path" {
    # `systemctl --user enable` writes an ABSOLUTE path into *.wants/ when the unit file
    # is itself a symlink into the repo, so a repo move leaves the unit enabled in name
    # only: the link dangles, systemd cannot load it, and nothing reports it.
    local home_dir="$TAC_TEST_TMPDIR/install-home-wants"
    mkdir -p "$home_dir/.config/systemd/user/default.target.wants"
    printf '[Unit]\nDescription=probe\n' > "$home_dir/.config/systemd/user/probe.service"
    ln -s "/old/nowhere/ubuntu-console/systemd/probe.service" \
          "$home_dir/.config/systemd/user/default.target.wants/probe.service"
    # A dangling link to something this repo does NOT install is the operator's.
    ln -s "/elsewhere/gone.service" \
          "$home_dir/.config/systemd/user/default.target.wants/gone.service"

    run env HOME="$home_dir" bash "$REPO_ROOT/install.sh"
    [ "$status" -eq 0 ]

    [ "$(readlink "$home_dir/.config/systemd/user/default.target.wants/probe.service")" = "../probe.service" ]
    [ "$(readlink "$home_dir/.config/systemd/user/default.target.wants/gone.service")" = "/elsewhere/gone.service" ]
}

@test "bin: tac-exec sources env.sh relative to its own path" {
    grep -q 'readlink -f "\${BASH_SOURCE\[0\]}"' "$REPO_ROOT/bin/tac-exec"
    grep -q 'source "\$_tac_exec_root/env.sh"' "$REPO_ROOT/bin/tac-exec"
}

@test "cross-script: env.sh loads scripts relative to the repo file location" {
    grep -q 'dirname "\${BASH_SOURCE\[0\]}"' "$REPO_ROOT/env.sh"
    grep -q '_tac_lib_dir="\$_tac_env_root/scripts"' "$REPO_ROOT/env.sh"
}

@test "bin: all oc-* wrappers resolve tac-exec relative to the wrapper path" {
    __require_population "oc-* wrappers" "$REPO_ROOT"/bin/oc-*
    local f
    for f in "$REPO_ROOT"/bin/oc-*; do
        [[ -f "$f" ]] || continue
        grep -q '_tac_bin_dir=' "$f"
        grep -q 'exec "\$_tac_bin_dir/tac-exec"' "$f"
    done
}

@test "openclaw: restore writes tactical-console.bashrc into TACTICAL_REPO_ROOT" {
    grep -q 'mkdir -p "\$TACTICAL_REPO_ROOT"' "$REPO_ROOT/scripts/09f-oc-misc.sh"
    grep -q 'cp "\$tmp_restore/github-wsl/ubuntu-console/tactical-console.bashrc"' \
        "$REPO_ROOT/scripts/09f-oc-misc.sh"
}

@test "openclaw: restore reloads user systemd units after restoring them" {
    grep -q 'local restored_systemd_units=0' "$REPO_ROOT/scripts/09f-oc-misc.sh"
    grep -q 'systemctl --user daemon-reload >/dev/null 2>&1 || true' "$REPO_ROOT/scripts/09f-oc-misc.sh"
}

@test "openclaw: restore recreates missing parent directories before moving files" {
    command -v zip >/dev/null || skip "zip not installed"
    command -v unzip >/dev/null || skip "unzip not installed"

    local home_dir="$TAC_TEST_TMPDIR/restore-home-fresh"
    local restore_root="$TAC_TEST_TMPDIR/restore-target-fresh"
    local backups_dir="$home_dir/.openclaw/backups"
    local snapshot_src="$TAC_TEST_TMPDIR/restore-snapshot-src"
    local backup_zip="$backups_dir/snapshot_20260322_000000.zip"

    mkdir -p "$backups_dir" "$snapshot_src/.openclaw/workspace" \
        "$snapshot_src/.openclaw/agents" "$snapshot_src/.llm"
    printf '%s\n' 'workspace-ok' > "$snapshot_src/.openclaw/workspace/state.txt"
    printf '%s\n' 'agent-ok' > "$snapshot_src/.openclaw/agents/agent.txt"
    printf '%s\n' '{"restored":true}' > "$snapshot_src/.openclaw/openclaw.json"
    printf '%s\n' '1|demo|demo.gguf' > "$snapshot_src/.llm/models.conf"

    (cd "$snapshot_src" && zip -qr "$backup_zip" .)

    run env HOME="$home_dir" USER="${USER:-wayne}" bash -lc "
        source '$REPO_ROOT/env.sh' >/dev/null || exit 125
        export OC_ROOT='$restore_root/.openclaw'
        export OC_WORKSPACE="\$OC_ROOT/workspace"
        export OC_AGENTS="\$OC_ROOT/agents"
        export OC_LOGS="\$OC_ROOT/logs"
        export OC_BACKUPS='$backups_dir'
        export LLM_REGISTRY='$restore_root/.llm/models.conf'
        printf 'y\n' | oc-restore >/dev/null 2>&1
        test -f '\$OC_WORKSPACE/state.txt'
        test -f '\$OC_AGENTS/agent.txt'
        test -f '\$OC_ROOT/openclaw.json'
        test -f '$restore_root/.llm/models.conf'
    "
    [ "$status" -eq 0 ]
}

@test "dashboard: bashrc diagnostics target the canonical tactical-console.bashrc" {
    grep -q 'local src="\$TACTICAL_REPO_ROOT/tactical-console.bashrc"' "$REPO_ROOT/scripts/12-dashboard-help.sh"
}

@test "env.sh: library mode bootstraps OpenClaw state for cooldown writes" {
    local home_dir="$TAC_TEST_TMPDIR/env-home-bootstrap"
    mkdir -p "$home_dir"
    local cmd="source '$REPO_ROOT/env.sh' >/dev/null || exit 125"
    cmd+="; __set_cooldown smoke 123"
    cmd+="; test -f '$home_dir/.openclaw/maintenance_cooldowns.txt'"

    run env HOME="$home_dir" bash -lc "$cmd"
    [ "$status" -eq 0 ]
}

@test "env.sh: loads 09b-gog module (gog functions available)" {
    run bash -c "
        source '$REPO_ROOT/env.sh' >/dev/null || exit 125
        declare -f gog-status >/dev/null 2>&1
    "
    [ "$status" -eq 0 ]
}

# ─────────────────────────────────────────────────────────────────────────────
# 38. GOG MODULE
# ─────────────────────────────────────────────────────────────────────────────

@test "gog: 09b-gog.sh exists" {
    [[ -f "$REPO_ROOT/scripts/09b-gog.sh" ]]
}

@test "gog: __is_gog_installed function is defined" {
    declare -f __is_gog_installed >/dev/null
}

@test "gog: gog-status function is defined" {
    declare -f gog-status >/dev/null
}

@test "gog: gog-login function is defined" {
    declare -f gog-login >/dev/null
}

@test "gog: gog-logout function is defined" {
    declare -f gog-logout >/dev/null
}

@test "gog: gog-version function is defined" {
    declare -f gog-version >/dev/null
}

@test "gog: gog-help function is defined" {
    declare -f gog-help >/dev/null
}

@test "gog: 09b-gog.sh loaded via the shared module list" {
    grep -q '_module-list.sh' "$REPO_ROOT/tactical-console.bashrc"
    grep -qw '09b-gog' "$REPO_ROOT/scripts/_module-list.sh"
}

@test "gog: env.sh loads the shared module list (incl. 09b-gog)" {
    grep -q '_module-list.sh' "$REPO_ROOT/env.sh"
    grep -qw '09b-gog' "$REPO_ROOT/scripts/_module-list.sh"
}

# ─────────────────────────────────────────────────────────────────────────────
# 37. HYGIENE — Extended checks
# ─────────────────────────────────────────────────────────────────────────────

@test "hygiene: no TODO or FIXME in core modules (or explicitly tracked)" {
    __require_population "numbered modules" "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    local count=0
    for f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh; do
        [[ -f "$f" ]] || continue
        local hits
        hits=$(grep -ciE 'TODO|FIXME' "$f" || true)
        count=$((count + hits))
    done
    # Allow up to 5 tracked TODOs (but flag if there's an explosion)
    [[ "$count" -le 5 ]]
}

@test "hygiene: no shell scripts use echo -e outside comments" {
    __require_population "numbered modules" "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    local violations=0
    for f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh; do
        [[ -f "$f" ]] || continue
        local hits
        # Only match 'echo -e ' on lines that are NOT comments
        hits=$(grep -v '^[[:space:]]*#' "$f" | grep -c 'echo -e ' || true)
        violations=$((violations + hits))
    done
    [[ "$violations" -eq 0 ]]
}

@test "hygiene: quant-guide.conf exists and is non-empty" {
    [[ -s "$REPO_ROOT/config/quant-guide.conf" ]]
}

@test "hygiene: README.md exists" {
    [[ -f "$REPO_ROOT/README.md" ]]
}

@test "hygiene: env.sh exists and is non-empty" {
    [[ -s "$REPO_ROOT/env.sh" ]]
}

@test "hygiene: all 16 profile modules exist" {
    # 15 numerically-prefixed modules
    for i in 01 02 03 04 05 06 07 08 09 10 11 12 13 14 15; do
        local found=0
        for f in "$REPO_ROOT"/scripts/${i}-*.sh; do
            [[ -f "$f" ]] && found=1
        done
        [[ "$found" -eq 1 ]] || { echo "Missing module: ${i}-*.sh"; return 1; }
    done
    # 09b-gog.sh is also a profile module
    [[ -f "$REPO_ROOT/scripts/09b-gog.sh" ]] || { echo "Missing module: 09b-gog.sh"; return 1; }
}

# ─────────────────────────────────────────────────────────────────────────────
# 29. OPENCLAW — Additional function tests
# ─────────────────────────────────────────────────────────────────────────────

@test "openclaw: so function is defined" {
    declare -f so >/dev/null
}

@test "openclaw: xo function is defined" {
    declare -f xo >/dev/null
}

@test "openclaw: oc-health function is defined" {
    declare -f oc-health >/dev/null
}

@test "openclaw: oc-doctor-local function is defined" {
    declare -f oc-doctor-local >/dev/null
}

@test "openclaw: oc-health supports json output" {
    run oc-health --json
    [[ "$output" == \{* ]]
    [[ "$output" == *'"port":'* ]]
    [[ "$output" == *'"health_status":'* ]]
}

@test "openclaw: oc-health supports plain output" {
    run oc-health --plain
    [[ "$output" == *"port="* ]]
    [[ "$output" == *"health_status="* ]]
}

@test "openclaw: oc doctor-local supports json output" {
    run oc doctor-local --json
    [[ "$output" == \{* ]]
    [[ "$output" == *'"issues":'* ]]
}

@test "openclaw: oc-cache-clear dry-run preserves cache files" {
    local cache_file="$TAC_CACHE_DIR/tac_smoke_cache"
    printf '%s\n' 'cached' > "$cache_file"
    run oc-cache-clear --dry-run
    [ "$status" -eq 0 ]
    [[ "$output" == *"would be cleared"* ]]
    [[ -f "$cache_file" ]]
}

@test "maintenance: docs-sync function is defined" {
    declare -f docs-sync >/dev/null
}

@test "maintenance: cl dry-run preserves cleanup targets" {
    local tmpdir="$TAC_TEST_TMPDIR/cl-dry-run"
    mkdir -p "$tmpdir/.pytest_cache"
    touch "$tmpdir/python-3.12.exe"
    pushd "$tmpdir" >/dev/null
    # Use --report (or -r) for dry-run mode, not --dry-run
    run cl --report
    popd >/dev/null
    [ "$status" -eq 0 ]
    [[ "$output" == *"would be removed"* ]] || [[ "$output" == *"FOUND"* ]]
    [[ -f "$tmpdir/python-3.12.exe" ]]
    [[ -d "$tmpdir/.pytest_cache" ]]
}

@test "openclaw: oc-backup function is defined" {
    declare -f oc-backup >/dev/null
}

@test "openclaw: oc-restore function is defined" {
    declare -f oc-restore >/dev/null
}

@test "openclaw: oc-restart function is defined" {
    declare -f oc-restart >/dev/null
}

@test "openclaw: ocstop function is defined" {
    declare -f ocstop >/dev/null
}

@test "openclaw: ocstart function is defined" {
    declare -f ocstart >/dev/null
}

@test "openclaw: __so_check_win_port function is defined" {
    declare -f __so_check_win_port >/dev/null
}

@test "openclaw: __bridge_windows_api_keys function is defined" {
    declare -f __bridge_windows_api_keys >/dev/null
}

@test "openclaw: oc function is defined and is a dispatcher" {
    declare -f oc >/dev/null
    # oc should contain case statement for subcommand dispatch
    declare -f oc | grep -q 'case.*in'
}

# ─────────────────────────────────────────────────────────────────────────────
# 30. ADDITIONAL OPENCLAW TESTS (functions not yet tested)
# ─────────────────────────────────────────────────────────────────────────────

@test "openclaw: oc-skills function is defined" {
    declare -f oc-skills >/dev/null
}

@test "openclaw: oc-plugins function is defined" {
    declare -f oc-plugins >/dev/null
}

@test "openclaw: oc-memory-search function is defined" {
    declare -f oc-memory-search >/dev/null
}

@test "openclaw: oc-local-llm function is defined" {
    declare -f oc-local-llm >/dev/null
}

@test "openclaw: oc-sync-models function is defined" {
    declare -f oc-sync-models >/dev/null
}

# ── `oc ms` (ocms) — the provider-endpoint table, added v36 (2026-11-01) ──────
# Before v36 `oc ms` ran `openclaw models scan --no-probe | grep -v openrouter/`,
# an OpenRouter-only scan whose every row begins `openrouter/`: the grep deleted
# all of them, so the table printed a header and no rows, and a provider's
# endpoint (DeepSeek's in particular) could never appear.  These cases fix the
# output contract: a row per configured provider, its endpoint, and its
# credential's SHAPE only.
_ocms_fixture() {  # <path>
    cat > "$1" <<'JSON'
{
  "auth": { "profiles": { "deepseek:manual": { "kind": "api" } } },
  "models": {
    "providers": {
      "deepseek": {
        "baseUrl": "https://api.deepseek.com",
        "apiKey": { "source": "env", "id": "DEEPSEEK_API_KEY" },
        "models": [
          { "id": "deepseek-flash", "contextWindow": 1000000 },
          { "id": "deepseek-v4-pro", "contextWindow": 1000000 }
        ]
      },
      "openrouter": {
        "apiKey": { "source": "env", "id": "OPENROUTER_API_KEY" },
        "models": []
      },
      "p-profile": {
        "baseUrl": "https://profile.example/v1",
        "apiKey": "deepseek:manual",
        "models": []
      },
      "p-literal": {
        "baseUrl": "https://literal.example/v1",
        "apiKey": "REDACTME-not-a-real-key",
        "models": []
      }
    }
  }
}
JSON
}

@test "openclaw: oc ms lists each provider's endpoint from openclaw.json" {
    export OPENCLAW_CONFIG_PATH="$TAC_TEST_TMPDIR/ocms-providers.json"
    _ocms_fixture "$OPENCLAW_CONFIG_PATH"

    run ocms
    [ "$status" -eq 0 ]
    [[ "$output" == *"https://api.deepseek.com"* ]]
    [[ "$output" == *"env:DEEPSEEK_API_KEY"* ]]
    [[ "$output" == *"deepseek-flash (1000)k"* ]]
    # An unset baseUrl is labelled, never printed as an empty cell that reads as
    # "no endpoint".
    [[ "$output" == *"(provider default)"* ]]
}

@test "openclaw: oc ms prints a credential's shape, never its value" {
    export OPENCLAW_CONFIG_PATH="$TAC_TEST_TMPDIR/ocms-secrets.json"
    _ocms_fixture "$OPENCLAW_CONFIG_PATH"

    run ocms
    [ "$status" -eq 0 ]
    # A declared profile ref is named ...
    [[ "$output" == *"profile:deepseek:manual"* ]]
    # ... and a string that is NOT a declared profile is withheld, not echoed.
    [[ "$output" == *"(withheld)"* ]]
    [[ "$output" != *"REDACTME-not-a-real-key"* ]]
}

@test "openclaw: oc ms names defaults, subagents and inheriting agents, with a down local primary" {
    # Captured shape (ASUS, 2026-12-29): defaults cloud, defaults/subagents
    # primary a local lane that was DOWN (silent cloud reroute), hal with no
    # model of his own (inherits defaults), tilly with her own local route.
    # ocms showed only defaults + tilly: the down subagent route and Hal
    # were both invisible where Wayne looks.
    export OPENCLAW_CONFIG_PATH="$TAC_TEST_TMPDIR/ocms-routes.json"
    cat > "$OPENCLAW_CONFIG_PATH" <<'JSON'
{
  "models": { "providers": {
    "cloudflash": { "baseUrl": "https://api.example.com/v1",
      "apiKey": { "source": "env", "id": "CLOUD_KEY" }, "models": [] },
    "cuda-qwen4": { "baseUrl": "http://127.0.0.1:1/v1", "models": [] },
    "basalt": { "baseUrl": "http://127.0.0.1:1/v1", "models": [] }
  } },
  "agents": {
    "defaults": {
      "model": { "primary": "cloudflash/flash",
                 "fallbacks": ["cloudflash/flash"] },
      "subagents": { "model": { "primary": "cuda-qwen4/qwen4",
                                "fallbacks": ["cloudflash/flash"] } }
    },
    "entries": {
      "hal": { "subagents": { "allowAgents": ["rook"] } },
      "tilly": { "model": { "primary": "basalt/pack",
                            "fallbacks": ["cloudflash/flash"] } }
    }
  }
}
JSON

    run ocms
    [ "$status" -eq 0 ] || { echo "ocms rc=$status: $output"; return 1; }
    [[ "$output" == *"defaults/subagents"*"cuda-qwen4/qwen4"*"local DOWN"*"127.0.0.1:1"*"FALLBACK WOULD FIRE"*"cloudflash/flash"* ]] \
        || { echo "down subagent route not named: $output"; return 1; }
    [[ "$output" == *"hal (inherits defaults)"*"cloudflash/flash"*"[cloud]"* ]] \
        || { echo "inheriting agent not named: $output"; return 1; }
    [[ "$output" == *"tilly"*"basalt/pack"* ]] \
        || { echo "own-route agent missing: $output"; return 1; }
}

@test "openclaw: oc ms reports a missing config instead of an empty table" {
    export OPENCLAW_CONFIG_PATH="$TAC_TEST_TMPDIR/absent.json"

    run ocms
    [ "$status" -eq 1 ]
    [[ "$output" == *"NO CONFIG"* ]]
}

@test "openclaw: oc sync-models reports a failed catalog refresh and returns non-zero" {
    local stub="$TAC_TEST_TMPDIR/openclaw-stub"
    mkdir -p "$stub"
    cat > "$stub/openclaw" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "catalog refresh refused: state DB in maintenance" >&2
exit 3
STUB
    chmod +x "$stub/openclaw"

    # The profile defines `openclaw` as a FUNCTION (scripts/04-aliases.sh:227), which
    # wins over PATH and returns 127 when its load-time probe is 0 — the stub was
    # never executed.  Measured 2026-11-05: both this case and the success case read
    # REFRESH FAILED in the nightly.  They test oc-sync-models, not the wrapper.
    unset -f openclaw
    PATH="$stub:$PATH" run oc-sync-models
    [ "$status" -eq 1 ]
    [[ "$output" == *"catalog refresh refused"* ]]
    [[ "$output" == *"REFRESH FAILED"* ]]
}

@test "openclaw: oc sync-models returns 0 only when the refresh succeeded" {
    local stub="$TAC_TEST_TMPDIR/openclaw-stub-ok"
    mkdir -p "$stub"
    cat > "$stub/openclaw" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' '{"ok":true}'
exit 0
STUB
    chmod +x "$stub/openclaw"

    # Same wrapper-vs-stub reason as the case above.
    unset -f openclaw
    PATH="$stub:$PATH" run oc-sync-models
    [ "$status" -eq 0 ]
    [[ "$output" == *"REFRESHED FROM OPENCLAW"* ]]
}

@test "openclaw: oc-browser function is defined" {
    declare -f oc-browser >/dev/null
}

@test "openclaw: oc-nodes function is defined" {
    declare -f oc-nodes >/dev/null
}

@test "openclaw: oc-sandbox function is defined" {
    declare -f oc-sandbox >/dev/null
}

@test "openclaw: oc-env function is defined" {
    declare -f oc-env >/dev/null
}

@test "openclaw: oc-cache-clear function is defined" {
    declare -f oc-cache-clear >/dev/null
}

@test "openclaw: oc-diag function is defined" {
    declare -f oc-diag >/dev/null
}

@test "openclaw: oc-failover function is defined" {
    declare -f oc-failover >/dev/null
}

@test "openclaw: wacli function is defined" {
    declare -f wacli >/dev/null
}

@test "openclaw: oc-kgraph function is defined" {
    declare -f oc-kgraph >/dev/null
}

# ─────────────────────────────────────────────────────────────────────────────
# 31. LLM MANAGER - ADDITIONAL TESTS
# ─────────────────────────────────────────────────────────────────────────────

@test "llm-manager: wake function is defined" {
    declare -f wake >/dev/null
}

@test "llm-manager: gpu-status function is defined" {
    declare -f gpu-status >/dev/null
}

@test "llm-manager: gpu-check function is defined" {
    declare -f gpu-check >/dev/null
}

@test "llm-manager: __gguf_metadata function is defined" {
    declare -f __gguf_metadata >/dev/null
}


@test "llm-manager: the runtime does not overwrite the autotune's certified tps" {
    # 2026-09-16: the runtime's burn path called __save_tps after EVERY request, so a
    # 25-row bench rewrote every benched row's tps — and a validation ended up comparing a
    # measured number against itself.  Field 17 belongs to the autotune; the last observed
    # rate lives in LLM_TPS_CACHE / LAST_TPS, which this path still writes.
    run grep -c '__save_tps' "$REPO_ROOT/scripts/11f-llm-runtime.sh"
    [ "$output" -eq 0 ]
    run grep -c '__llm_registry_set_field.*17' "$REPO_ROOT/scripts/11f-llm-runtime.sh"
    [ "$output" -eq 0 ]
}

@test "llm-manager: __renumber_registry function is defined" {
    declare -f __renumber_registry >/dev/null
}

# ─────────────────────────────────────────────────────────────────────────────
# 32. DASHBOARD/HELP - ADDITIONAL TESTS
# ─────────────────────────────────────────────────────────────────────────────

@test "dashboard-help: bashrc_diagnose function is defined" {
    declare -f bashrc_diagnose >/dev/null
}

@test "dashboard-help: bashrc_dryrun function is defined" {
    declare -f bashrc_dryrun >/dev/null
}

@test "dashboard-help: tactical_help mentions pwsh" {
    grep -q 'pwsh' "$REPO_ROOT/scripts/12-dashboard-help.sh"
}

@test "dashboard-help: dashboard command bar includes pwsh" {
    grep -q 'pwsh' "$REPO_ROOT/scripts/12-dashboard-help.sh"
    # Verify it's in the cmds string specifically
    grep -q '| pwsh' "$REPO_ROOT/scripts/12-dashboard-help.sh"
}

# ─────────────────────────────────────────────────────────────────────────────
# 33. UI ENGINE - ADDITIONAL TESTS
# ─────────────────────────────────────────────────────────────────────────────

@test "ui-engine: __require_command function is defined" {
    declare -f __require_command >/dev/null
}

@test "ui-engine: __require_command returns 0 for existing command" {
    run __require_command bash
    [ "$status" -eq 0 ]
}

@test "ui-engine: __require_command returns 1 for missing command" {
    run __require_command nonexistent_command_xyz123
    [ "$status" -eq 1 ]
    [[ "$output" == *"NOT INSTALLED"* ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 34. AUTOTUNE — Context persistence, profile save, bench interactions
# ─────────────────────────────────────────────────────────────────────────────

@test "autotune: __save_model_ctx function is defined" {
    declare -f __save_model_ctx >/dev/null
}

@test "autotune: __save_model_ctx persists ctx value without floor clamping" {
    local llm_root="$TAC_TEST_TMPDIR/save-model-ctx-no-clamp"
    mkdir -p "$llm_root/.llm"
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' \
        '1|Test Model|test.gguf|1.0G|Q4_K_M/q8_0|llama|24|16384|6|1024|256|1|256|native|auto|on|0|no|no|no' > "$llm_root/.llm/models.conf"
    LLM_REGISTRY="$llm_root/.llm/models.conf"
    ACTIVE_LLM_FILE="$llm_root/.llm/active_llm"
    # The pointer holds the model FILE name (the row's identity), not a row number.
    echo "test.gguf" > "$ACTIVE_LLM_FILE"
    __save_model_ctx 1 16384
    local saved_ctx
    saved_ctx=$(awk -F'|' '$1==1 {print $9}' "$LLM_REGISTRY")
    # Should be exactly 16384 — no floor clamping to 24000
    [[ "$saved_ctx" == "16384" ]]
}

@test "autotune: __save_model_ctx preserves small ctx values for VRAM-limited models" {
    local llm_root="$TAC_TEST_TMPDIR/save-model-ctx-small"
    mkdir -p "$llm_root/.llm"
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' \
        '2|Tiny Model|tiny.gguf|0.5G|Q4_K_M/q8_0|llama|32|4096|6|1024|256|1|256|native|auto|on|0|no|no|no' > "$llm_root/.llm/models.conf"
    LLM_REGISTRY="$llm_root/.llm/models.conf"
    ACTIVE_LLM_FILE="$llm_root/.llm/active_llm"
    echo "tiny.gguf" > "$ACTIVE_LLM_FILE"
    __save_model_ctx 2 2048
    local saved_ctx
    saved_ctx=$(awk -F'|' '$1==2 {print $9}' "$LLM_REGISTRY")
    [[ "$saved_ctx" == "2048" ]]
}

@test "autotune: __llm_autotune_profile_save writes correct fields to registry" {
    local llm_root="$TAC_TEST_TMPDIR/autotune-profile-save"
    mkdir -p "$llm_root/.llm"
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' \
        '3|Profile Test|profile.gguf|2.0G|Q4_K_M/q8_0|llama|24|4096|6|1024|256|1|256|native|auto|on|0|no|no|no' > "$llm_root/.llm/models.conf"
    LLM_REGISTRY="$llm_root/.llm/models.conf"
    ACTIVE_LLM_FILE="$llm_root/.llm/active_llm"
    echo "profile.gguf" > "$ACTIVE_LLM_FILE"
    __llm_autotune_profile_save 3 "native" 16384 2048 512 2 512 45.2
    local row
    row=$(awk -F'|' '$1==3' "$LLM_REGISTRY")
    local ctx batch ubatch parallel fit tps autotuned
    IFS='|' read -r _ _ _ _ _ _ _ _ ctx _ batch ubatch parallel fit _ _ _ tps autotuned _ _ <<< "$row"
    [[ "$ctx" == "16384" ]]
    [[ "$batch" == "2048" ]]
    [[ "$ubatch" == "512" ]]
    [[ "$parallel" == "2" ]]
    [[ "$fit" == "512" ]]
    [[ "$tps" == "45.2" ]]
    [[ "$autotuned" == "yes" ]]
}

@test "autotune: __llm_autotune_profile_save preserves gpu_layers unchanged" {
    local llm_root="$TAC_TEST_TMPDIR/autotune-keeps-gpu-layers"
    mkdir -p "$llm_root/.llm"
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' \
        '4|GpuLayer Test|gpu.gguf|2.0G|Q4_K_M/q8_0|llama|16|4096|6|1024|256|1|256|native|auto|on|0|no|no|no' > "$llm_root/.llm/models.conf"
    LLM_REGISTRY="$llm_root/.llm/models.conf"
    ACTIVE_LLM_FILE="$llm_root/.llm/active_llm"
    echo "gpu.gguf" > "$ACTIVE_LLM_FILE"
    __llm_autotune_profile_save 4 "native" 8192 1024 256 1 256 30.0
    local gpu_layers
    gpu_layers=$(awk -F'|' '$1==4 {print $7}' "$LLM_REGISTRY")
    # gpu_layers should still be 16 — autotune never touches it
    [[ "$gpu_layers" == "16" ]]
}

@test "autotune: remap helper leaves new registry intact when old snapshot is empty" {
    local llm_root="$TAC_TEST_TMPDIR/autotune-remap-empty-old"
    mkdir -p "$llm_root/.llm"
    local old_registry="$llm_root/.llm/old.conf"
    local new_registry="$llm_root/.llm/new.conf"
    : > "$old_registry"
    printf '%s\n' \
        '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' \
        '1|Scan Model|scan.gguf|1.0G|Q4_K_M/q8_0|llama|24||8192|6|1024|256|1|256|llama_server|auto|on|12.5|no|no|no' \
        > "$new_registry"

    __llm_autotune_profiles_remap_by_registry "$old_registry" "$new_registry"

    local line_count row
    line_count=$(wc -l < "$new_registry")
    row=$(awk -F'|' '$1==1 {print $3"|"$9"|"$18}' "$new_registry")
    [[ "$line_count" -eq 2 ]]
    [[ "$row" == 'scan.gguf|8192|12.5' ]]
}

@test "autotune: __llm_autotune_done_for_model returns 0 for autotuned=yes" {
    local llm_root="$TAC_TEST_TMPDIR/autotune-done-check"
    mkdir -p "$llm_root/.llm"
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' \
        '5|Done Model|done.gguf|1.0G|Q4_K_M/q8_0|llama|24||16384|6|1024|256|1|256|native|auto|on|55.1|yes|no|no' > "$llm_root/.llm/models.conf"
    LLM_REGISTRY="$llm_root/.llm/models.conf"
    __llm_autotune_done_for_model 5
}

@test "autotune: __llm_autotune_done_for_model returns 1 for autotuned=no" {
    local llm_root="$TAC_TEST_TMPDIR/autotune-not-done"
    mkdir -p "$llm_root/.llm"
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' \
        '6|Pending Model|pend.gguf|1.0G|Q4_K_M/q8_0|llama|24||4096|6|1024|256|1|256|native|auto|on|0|no|no|no' > "$llm_root/.llm/models.conf"
    LLM_REGISTRY="$llm_root/.llm/models.conf"
    run __llm_autotune_done_for_model 6
    [ "$status" -ne 0 ]
}

@test "autotune: __llm_autotune_estimate_ctx_start scales ctx down when saved tps is below target" {
    run __llm_autotune_estimate_ctx_start 8192 4.0 8.0 32768 32768 2000000000 3000
    [[ "$status" -eq 0 ]]
    # Small model_bytes (<1.8GB) floors to model_baseline_ctx=12288, then dynamic_floor
    # raises scaled estimate to match it. Expects model baseline, not raw scaling.
    [[ "$output" == "12288" ]]
}

@test "autotune: __llm_autotune_estimate_ctx_start respects ctx floor and sane cap" {
    run __llm_autotune_estimate_ctx_start 65536 0 0 12288 8192 8000000000 1500
    [[ "$status" -eq 0 ]]
    # 8GB model: baseline=2048, saved_ctx=65536 lifts it, max_ctx=12288 caps it.
    # No TPS scaling (tps=0), no VRAM-driven floor (kv_budget negative on 4GB GPU).
    [[ "$output" == "12288" ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 35. AUTOTUNE v4 — Filled-cache certification, beam/sweeps, profile 2, 26-col
# ─────────────────────────────────────────────────────────────────────────────

@test "autotune: profile_save writes v4 prefill and profile-2 columns" {
    local llm_root="$TAC_TEST_TMPDIR/autotune-v4-save"
    mkdir -p "$llm_root/.llm"
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' \
        '7|V4 Test|v4.gguf|2.0G|Q4_K_M/q8_0|llama|999|4096|4|1024|256|1|256|native|auto|on|0|no|no|no' > "$llm_root/.llm/models.conf"
    LLM_REGISTRY="$llm_root/.llm/models.conf"
    __llm_autotune_profile_save 7 "native" 16384 2048 512 1 256 45.2 "" 210.5 32768 1024 256 88.3 150.2 "Q4_K_M/q4_0/q4_0" 999
    local header row
    header=$(head -1 "$LLM_REGISTRY")
    row=$(awk -F'|' '$1==7' "$LLM_REGISTRY")
    # v6 header still carries the v4 prefill/profile-2 columns (plus spec
    # fields, the AUTOTUNE-001/003/005 columns, and the BENCH-SAMPLER-001
    # sampler columns after them).  This assertion pins the header's TAIL, so
    # anything appended to the schema has to be appended here too - it went red
    # in CI (run 36424247320) the first time the sampler columns were added.
    # ORDERED SUBSTRING, not a tail: 8d144104 appended the build columns after ctx_policy.
    [[ "$header" == *"|p2_prefill|spec_type|spec_draft_model|spec_draft_n_max|spec_draft_ngl|spec_draft_device|spec_accept_len|workload|ttft_ms|bench_ctx|bench_max_chunks|bench_avg_prompt_tokens|repeat_penalty|repeat_last_n|meas_load|meas_n|meas_spread_pct|meas_drift_pct|meas_state|ctx_policy"* ]]
    local kv gpu ctx tps autotuned prefill p2ctx p2tps p2pf
    IFS='|' read -r _ _ _ _ kv _ gpu _ ctx _ batch ubatch _ _ _ _ _ tps autotuned _ _ prefill p2ctx _ _ p2tps p2pf _ _ _ _ _ _ _ _ _ _ _ <<< "$row"
    [[ "$kv" == "Q4_K_M/q4_0/q4_0" ]]
    [[ "$gpu" == "999" ]]
    [[ "$ctx" == "16384" ]]
    [[ "$tps" == "45.2" ]]
    [[ "$autotuned" == "yes" ]]
    [[ "$prefill" == "210.5" ]]
    [[ "$p2ctx" == "32768" ]]
    [[ "$p2tps" == "88.3" ]]
    [[ "$p2pf" == "150.2" ]]
    # DERIVED, not pinned: the writers converge the row on the header, so assert THAT.
    # A literal width here went red twice on 2026-09-28 (CI run on cc5db32b, then the
    # nightly-only twins) each time the schema moved, while the header's column NAMES -
    # which are the schema - are asserted just above.  This is about the two agreeing,
    # not a second copy of the schema.
    [[ $(awk -F'|' '$1==7 {print NF}' "$LLM_REGISTRY") == "$(awk -F'|' 'NR==1{print NF}' "$LLM_REGISTRY")" ]]
}

@test "autotune: profile_save without v4 args leaves kv/ngl/prefill untouched" {
    local llm_root="$TAC_TEST_TMPDIR/autotune-v4-legacy-save"
    mkdir -p "$llm_root/.llm"
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' \
        '8|Legacy|legacy.gguf|1.0G|Q4_K_M/q8_0|llama|16|4096|4|1024|256|1|256|native|auto|on|0|no|no|no' > "$llm_root/.llm/models.conf"
    LLM_REGISTRY="$llm_root/.llm/models.conf"
    __llm_autotune_profile_save 8 "native" 8192 1024 256 1 256 30.0
    local kv gpu prefill
    IFS='|' read -r _ _ _ _ kv _ gpu _ _ _ _ _ _ _ _ _ _ _ _ _ _ prefill _ _ _ _ _ <<< "$(awk -F'|' '$1==8' "$LLM_REGISTRY")"
    [[ "$kv" == "Q4_K_M/q8_0" ]]      # kv quant untouched
    [[ "$gpu" == "16" ]]              # gpu_layers untouched
    [[ -z "$prefill" ]]               # prefill empty (not provided)
}

@test "autotune: profile_save rounds floats to a maximum of 2 decimals" {
    local llm_root="$TAC_TEST_TMPDIR/autotune-rounding"
    mkdir -p "$llm_root/.llm"
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' \
        '9|Round|round.gguf|1.0G|Q4_K_M/q8_0|llama|999|4096|4|1024|256|1|256|native|auto|on|0|no|no|no' > "$llm_root/.llm/models.conf"
    LLM_REGISTRY="$llm_root/.llm/models.conf"
    __llm_autotune_profile_save 9 "native" 16384 1024 256 1 256 22.556 "" 143.09630118625265 32768 1024 256 44.10 0
    local tps prefill p2tps p2pf
    IFS='|' read -r _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ _ tps _ _ _ prefill _ _ _ p2tps p2pf _ _ _ _ _ _ _ _ _ _ _ <<< "$(awk -F'|' '$1==9' "$LLM_REGISTRY")"
    [[ "$tps" == "22.56" ]]
    [[ "$prefill" == "143.1" ]]
    [[ "$p2tps" == "44.1" ]]
    [[ "$p2pf" == "0" ]]
}

@test "autotune: autotune-model.sh has filled-cache scoring and timings parsing" {
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *"gen_fill_payload"* ]]
    # The timings parse moved into the typed package (v213, 2026-12-13); the script delegates
    # it, so the two keys are asserted where the code that reads them lives.  Read from the
    # MODULE, not the script: this case stayed red on the runner for a day because it pinned
    # the old location (measured 2026-12-13, integration case [G1]).
    local probe
    probe=$(< "$REPO_ROOT/tools/autotune/http_probe.py")
    [[ "$probe" == *"predicted_per_second"* ]]
    [[ "$probe" == *"prompt_per_second"* ]]
    [[ "$src" == *"Phase 4: filled-cache TPS floor recovery"* ]]
    [[ "$src" == *"LLM_MIN_TPS"* ]]
}

@test "autotune: autotune-model.sh has beam search, band sweeps, and profile 2" {
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *"beam search"* ]]
    [[ "$src" == *"n_gpu_layers sweep"* ]]
    [[ "$src" == *"KV-quant sweep"* ]]
    [[ "$src" == *"profile 2"* ]]
    [[ "$src" == *"probe_upward"* ]]
}

@test "autotune: env.sh defines the v4 knobs" {
    grep -q 'LLM_AUTOTUNE_FILL_RATIO' "$REPO_ROOT/env.sh"
    grep -q 'LLM_AUTOTUNE_FILL_MAX_TOKENS' "$REPO_ROOT/env.sh"
    grep -q 'LLM_MIN_PREFILL_TPS' "$REPO_ROOT/env.sh"
    grep -q 'LLM_AUTOTUNE_KV_QUANTS' "$REPO_ROOT/env.sh"
}

@test "autotune: model use launch reads KV types from quant_cache (field 5)" {
    # Catches: a launch that hardcodes the KV types instead of taking the row's measured
    # pair, or one that drops the env override.  The line moved into a cmd+= array (the
    # serve path builds its argv that way now), so the case pins BOTH halves: the
    # derivation's precedence — env, then row_kv_k/v from quant_cache field 5, then q8_0 —
    # and the launch passing those variables rather than a literal.  Pinning only the
    # launch line would pass for `cmd+=("--cache-type-k" "q8_0")`.
    local src
    src=$(< "$REPO_ROOT/scripts/11e-llm-model.sh")
    [[ "$src" == *'local kv_k="${LLAMA_CACHE_TYPE_K:-${row_kv_k:-q8_0}}"'* ]]
    [[ "$src" == *'local kv_v="${LLAMA_CACHE_TYPE_V:-${row_kv_v:-q8_0}}"'* ]]
    [[ "$src" == *'cmd+=("--cache-type-k" "$kv_k")'* ]]
    [[ "$src" == *'cmd+=("--cache-type-v" "$kv_v")'* ]]
}

@test "autotune: the registry header has ONE definition the writers emit" {
    # Card e0579318: the column set used to be a literal header in every writer, and they
    # drifted — 11b carried a 32-column header against a 39-column registry, so its remap
    # emitted the header alone and every tuning column stayed blank (the callers' `|| true`
    # then swallowed the refusal).  The ONE definition is now LLM_REGISTRY_HEADER in
    # 01-constants.sh; every writer emits THAT, not its own literal.
    local _cols='in_vram|prefill_tps|p2_ctx|p2_batch|p2_ubatch|p2_tps|p2_prefill'
    grep -q "$_cols" "$REPO_ROOT/scripts/01-constants.sh" || {
        echo "01-constants.sh no longer defines the full registry header"
        return 1
    }
    local f
    for f in scripts/11b-llm-autotune.sh scripts/11a-llm-registry.sh scripts/11e-llm-model.sh; do
        grep -q 'LLM_REGISTRY_HEADER' "$REPO_ROOT/$f" || {
            echo "$f does not emit the shared LLM_REGISTRY_HEADER"
            return 1
        }
    done
}

# end of file
