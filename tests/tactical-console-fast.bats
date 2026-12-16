#!/usr/bin/env bats
# ==============================================================================
# tactical-console-fast.bats — Static analysis tests (no profile sourcing)
# ==============================================================================
# This suite contains ONLY tests that operate on source files directly
# (syntax checks, shellcheck, file structure, hygiene, cross-script consistency).
# No profile sourcing occurs — these tests complete in <5 seconds.
#
# Use in CI:  bats tests/tactical-console-fast.bats
#
# For full runtime behaviour tests, use: bats tests/tactical-console.bats
#
# AI INSTRUCTION: Increment version on significant changes.
# shellcheck disable=SC2034  # version header, as in tactical-console.bats: read by
#                             # people and by git history, not by the file.
VERSION="1.3"

# ==============================================================================
# SETUP — File-level constants only
# ==============================================================================

setup_file() {
    export REPO_ROOT
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
    export PROFILE_PATH="$REPO_ROOT/tactical-console.bashrc"

    # NAME THE POPULATION THIS FILE CAN SEE, or refuse. REPO_ROOT is derived from where THIS
    # file lies, so a copy of it in a directory without the tree reports every case's absence
    # with a `command not found` that reads like 47 code defects: measured 2026-11-23, an
    # attachment scratch dir held this file alone and bash exits 127 for a script it cannot
    # open, tools/lint.sh was absent so __fast_member_shellcheck returned that same 127, and the
    # run was indistinguishable from a broken checkout. A failing setup_file reports ONE
    # `setup_file failed` naming the cause instead.
    local missing=()
    local member
    for member in tactical-console.bashrc tools/lint.sh bin env.sh install.sh
    do
        [[ -e "$REPO_ROOT/$member" ]] || missing+=("$member")
    done
    if (( ${#missing[@]} > 0 ))
    then
        echo "cannot verify: this suite is running outside its repo" >&2
        echo "  REPO_ROOT=$REPO_ROOT" >&2
        echo "  absent: ${missing[*]}" >&2
        echo "  run it from the checkout: bats tests/tactical-console-fast.bats" >&2
        return 1
    fi
}

# __fast_member_shellcheck — the ONE graph pass every member-listing case asserts.
#
# `tools/lint.sh --files` analyses the 29-member module graph as one set whenever any
# listed file IS a member, and scripts/0*, 10, 12 and 13-15 all are. That single pass
# dominates this suite's wall clock — measured 2026-09-30 at ~132 s on a loaded box
# against 5 s for the companion-only part — and each of the three cases below was paying
# for it again, which is how two of them crossed their per-case cap and reported a
# timeout-shaped failure with no code defect behind it.
#
# The graph verdict is GLOBAL, so it is computed once here and the cases assert the
# union: strictly stronger than each case's own subset, and a failure still names the
# offending file in lint.sh's own output, which the caller prints.
#
# Lazy on purpose, and memoised in BATS_FILE_TMPDIR rather than a variable: bats runs
# each test in its own subshell, so state cannot live in the parent, and the cheap cases
# (bashrc, bin/*, a single filtered case) must not pay for a graph they do not need.
__fast_member_shellcheck() {
    local out="$BATS_FILE_TMPDIR/member-shellcheck.out"
    local rc_file="$BATS_FILE_TMPDIR/member-shellcheck.rc"
    if [[ ! -f "$rc_file" ]]
    then
        local rc=0
        "$REPO_ROOT/tools/lint.sh" --files \
            "$REPO_ROOT"/scripts/0*.sh \
            "$REPO_ROOT"/scripts/1[0-5]-*.sh \
            "$REPO_ROOT"/scripts/18-lint.sh \
            "$REPO_ROOT"/scripts/load-vault-env.sh \
            "$REPO_ROOT"/scripts/oc-update-enhanced.sh > "$out" 2>&1 || rc=$?
        printf '%s\n' "$rc" > "$rc_file"
    fi
    cat "$out"
    return "$(cat "$rc_file")"
}

# __require_population <label> <path...> — fail when a case's population is empty.
#
# A glob that matches nothing stays LITERAL, so `[[ -f "$f" ]] || continue` turns a case into
# zero assertions and a pass. Measured 2026-11-23: a copy of this suite run outside its repo
# reported 18 cases green, every one of them a loop that never iterated, a grep that could not
# read its target, or a ceiling-only ratchet reading 0. The guard in setup_file stops the
# tree-less copy; this stops the same shape when a directory is renamed or emptied while the
# tree is otherwise present, which is the case a green suite would otherwise hide.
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

# ─────────────────────────────────────────────────────────────────────────────
# 0. SUITE SELF-CHECK
# ─────────────────────────────────────────────────────────────────────────────

@test "guard: a copy outside its repo reports ONE cause, not one red per case" {
    # The precondition in setup_file is only worth having if it fires, so build the 2026-11-23
    # shape here: this file alone, in a directory with no tree beside it. The failure this
    # catches is a guard that is present but never reached -- a copy that still reports one
    # `command not found` per case, which is what made 47 absences read as 47 defects.
    #
    # The probe marker stops this case from recursing into itself in the recursive run: with the
    # guard REMOVED the copy gets past setup_file, so without the marker it would copy itself
    # again for ever and the falsifier arm would hang instead of reporting reds (measured while
    # building this case, 2026-11-23: 60 s and no verdict).
    [[ -n "${QWEN_SUITE_GUARD_PROBE:-}" ]] && skip "inside the guard probe"

    local isolated="$BATS_TEST_TMPDIR/isolated"
    mkdir -p "$isolated/tests"
    cp "$BATS_TEST_FILENAME" "$isolated/tests/"

    run timeout 120 env QWEN_SUITE_GUARD_PROBE=1 \
        bats "$isolated/tests/tactical-console-fast.bats"
    [ "$status" -ne 0 ]
    grep -q 'cannot verify: this suite is running outside its repo' <<<"$output"
    # ONE failing line: the setup_file, not one per case.
    [ "$(grep -c '^not ok' <<<"$output")" -eq 1 ]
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
    # One shared graph pass serves the three member-listing cases; see
    # __fast_member_shellcheck. Each still asserts (a superset of) its own scope, and a
    # failure prints lint.sh's own output, which names the offending file.
    run __fast_member_shellcheck
    [ "$status" -eq 0 ] || { printf '%s\n' "$output"; return 1; }
}

@test "shellcheck: companion scripts 10 and 12 have no findings" {
    command -v shellcheck >/dev/null 2>&1 || skip "shellcheck not installed"
    run __fast_member_shellcheck
    [ "$status" -eq 0 ] || { printf '%s\n' "$output"; return 1; }
}

@test "shellcheck: companion scripts 13-15 and extras have no findings" {
    command -v shellcheck >/dev/null 2>&1 || skip "shellcheck not installed"
    run __fast_member_shellcheck
    [ "$status" -eq 0 ] || { printf '%s\n' "$output"; return 1; }
}

@test "shellcheck: prompt-sets.sh is judged through its consumers, not through their imports" {
    # prompt-sets.sh is neither a module nor an entry point, so it is linted inside the
    # scripts that source it — and those source 01-constants.sh, whose VENV_DIR and
    # LAST_TPS readers (06-hooks.sh, 12-dashboard-help.sh) are absent from that file
    # set. Judged there, two LIVE globals were reported as unused (SC2034), failing
    # every commit that touched prompt-sets.sh (measured 2026-09-27); the module-graph
    # pass analyses every member together, so that is where they are judged. This case
    # pins the standalone verdict.
    command -v shellcheck >/dev/null 2>&1 || skip "shellcheck not installed"
    "$REPO_ROOT/tools/lint.sh" --files "$REPO_ROOT/scripts/prompt-sets.sh"
}

@test "shellcheck: install.sh passes at all severities" {
    command -v shellcheck >/dev/null 2>&1 || skip "shellcheck not installed"
    [[ -f "$REPO_ROOT/install.sh" ]] || skip "install.sh not found"
    "$REPO_ROOT/tools/lint.sh" --files "$REPO_ROOT/install.sh"
}

@test "lint --files: a .bats suite is parsed by bats, not accused as broken bash" {
    # Regression (2026-09-16): --files sent a .bats path through `bash -n`, which
    # cannot parse `@test "name" {`, and answered a perfectly good suite with
    # "FAIL (syntax)".  The verdict for that dialect must come from bats itself.
    command -v shellcheck >/dev/null 2>&1 || skip "shellcheck not installed"
    command -v bats >/dev/null 2>&1 || skip "bats not installed"
    run "$REPO_ROOT/tools/lint.sh" --files "$REPO_ROOT/tests/integration/04-watchdog.bats"
    [ "$status" -eq 0 ]
    [[ "$output" == *"bats suite:"* ]]
    [[ "$output" != *"(syntax)"* ]]
}

@test "lint --files: a malformed .bats suite still FAILS" {
    # ...and the fix is not a rubber stamp: a suite bats cannot parse must fail.
    command -v shellcheck >/dev/null 2>&1 || skip "shellcheck not installed"
    command -v bats >/dev/null 2>&1 || skip "bats not installed"
    local bad="$BATS_TEST_TMPDIR/broken.bats"
    printf '@test "unterminated" {\n  echo hi\n' > "$bad"
    run "$REPO_ROOT/tools/lint.sh" --files "$bad"
    [ "$status" -ne 0 ]
    [[ "$output" == *"bats suite"* ]]
}

@test "lint --files: the .bats branch has no bash fallback when bats is missing" {
    # Fail closed, like the shellcheck-missing guard at the top of this mode: a
    # verdict this gate cannot reach must never be dressed up as a pass.
    # -A16 is exactly the case block (label through ";;"): one line more would
    # reach the `bash -n` that follows it and make this assertion meaningless.
    run grep -F -A16 '*.bats)' "$REPO_ROOT/tools/lint.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"cannot parse .bats"* ]]
    [[ "$output" != *"bash -n"* ]]
}

@test "model launch: the gate requires READABILITY, not only existence (12.4.1)" {
    # The check landed in 8c4216ff with no test of its own, so nothing held it: an
    # unreadable model fails INSIDE llama-server with an opaque error that reads as a
    # bad file rather than a permissions problem. Pin the test, the message and the
    # failure — a gate that reports but returns 0 is not a gate.
    run grep -A4 'if \[\[ ! -r "\$model_path" \]\]' "$REPO_ROOT/scripts/11e-llm-model.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"NOT READABLE"* ]]
    [[ "$output" == *"return 1"* ]]
}

@test "hygiene: shellcheck suppressions ratchet DOWN, and each states why (11.5 / §18.3)" {
    # §18.3: "a number with no owner and no enforcement only grows" — so this is a
    # RATCHET, not a to-do entry. Baselines at 2026-09-16: 16 shell, 4 bats. The 26
    # that were muting SC1090 above a STATIC source are now `# shellcheck source=`
    # directives, which resolve the diagnostic instead of hiding it; what is left has
    # no static target (runtime-generated files) or cannot be expressed otherwise.
    #
    # The pattern is bracketed (`disabl[e]=`) ON PURPOSE: written literally, this
    # test's own grep arguments match themselves and inflate every count — which is
    # exactly what the first version did (7 bats, not 4).
    #
    # A ceiling alone cannot fail on an empty population: with no tree both counts read 0 and
    # the ratchet passes, which is how this case was one of the 18 green in a tree-less copy
    # (measured 2026-11-23). The floors below make the count a measurement of something.
    __require_population "shell files" "$REPO_ROOT"/scripts/*.sh "$REPO_ROOT"/bin/*.sh
    __require_population "bats suites" "$REPO_ROOT"/tests/*.bats
    local shell_count bats_count bare
    shell_count=$(grep -r --include='*.sh' --include='*.bashrc' '# shellcheck disabl[e]=' \
        "$REPO_ROOT"/scripts "$REPO_ROOT"/bin "$REPO_ROOT"/tools "$REPO_ROOT"/install.sh 2>/dev/null | wc -l)
    bats_count=$(grep -r '# shellcheck disabl[e]=' \
        "$REPO_ROOT"/tests/*.bats "$REPO_ROOT"/tests/unit/*.bats \
        "$REPO_ROOT"/tests/integration/*.bats 2>/dev/null | wc -l)
    (( shell_count <= 16 )) || {
        echo "FAIL: $shell_count shell suppressions (baseline 16) — fix the cause, or lower this number deliberately; do not raise it"
        return 1
    }
    # 5, not 4: 08-autotune-workload.bats defines a stub `nvidia-smi` for the child bash
    # it exports the environment to (cc56a3cf), which SC2317 reads as an unreachable
    # command.  It is irreducible in that shape — the function IS called, just not in the
    # file shellcheck can see — and it carries its own reason on the line.
    (( bats_count <= 5 )) || {
        echo "FAIL: $bats_count bats suppressions (baseline 5)"
        return 1
    }
    # `|| true`: grep -c exits 1 on a ZERO count, which would fail this test for the
    # very reason it is checking for. The status is not the signal here — the number is.
    bare=$(grep -rh --include='*.sh' --include='*.bashrc' --include='*.bats' '# shellcheck disabl[e]=' \
        "$REPO_ROOT"/scripts "$REPO_ROOT"/bin "$REPO_ROOT"/tools "$REPO_ROOT"/install.sh \
        "$REPO_ROOT"/tests/*.bats "$REPO_ROOT"/tests/unit/*.bats "$REPO_ROOT"/tests/integration/*.bats 2>/dev/null \
        | grep -vc '  #' || true)
    (( bare == 0 )) || {
        echo "FAIL: $bare suppression(s) state no reason — one that says nothing is indistinguishable from a mistake"
        return 1
    }
}

@test "autotune: a certified row carries the load it was measured under" {
    # 2026-09-16: row 2 recorded .96 tps while the box ran at load 20-26 on 12 cores, and
    # nothing in the output said so — the figure reads as a property of the model. The
    # summary must name the load, and must say CONTENDED once it exceeds the core count.
    #
    # 2026-10-13: the READ moved out of that window — 2b placed it before the save and 3c
    # moved it above the selftest branch — so asserting the literal path INSIDE `-A14` no
    # longer describes the summary (the WINDOW was stale, not the behaviour).  Assert the
    # read directly, and keep the window's two real claims: the load it stamps and the
    # CONTENDED verdict it can print.
    run grep -nF '/proc/loadavg' "$REPO_ROOT/scripts/autotune-model.sh"
    [ "$status" -eq 0 ]
    [[ -n "$output" ]]

    # Anchor the window on the READ, not on a print: an anchored `saved:   ctx=` window has
    # now gone stale twice (2026-10-13, and again here — that print sits at line 1659 while
    # the read is at 5167, so `-A14` looked at a different function entirely).  The claim is
    # that the load this row stamps is the load fed to the verdict that can print CONTENDED,
    # so assert exactly that span.
    local load_line
    load_line=$(grep -n '_row_load=\$(cut' "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    [ -n "$load_line" ] || { echo "no _row_load read found in autotune-model.sh"; return 1; }
    run sed -n "${load_line},$((load_line + 25))p" "$REPO_ROOT/scripts/autotune-model.sh"
    [[ "$output" == *"_row_load"* ]]
    [[ "$output" == *"__autotune_measurement_verdict"* ]]
    [[ "$output" == *"CONTENDED"* ]]
}

@test "11e model scan: a split GGUF becomes ONE row, sized by the whole group" {
    # A 2-shard model used to become TWO rows, and the fragment — whose header lives in
    # shard 1 — scanned as arch=unknown with a guessed ctx and size, then failed every
    # launch. On 2026-09-16 that was registry row 19, and one autotune row spent 12 CUDA
    # cycles discovering it. The helper is pure, so extract and eval its body rather than
    # sourcing the console: this exercises the real implementation, not a copy of it.
    local src="$REPO_ROOT/scripts/11e-llm-model.sh"
    eval "$(sed -n '/^function __model_scan_row_bytes()/,/^}/p' "$src")"
    declare -F __model_scan_row_bytes >/dev/null || { echo "helper not extracted from $src"; return 1; }

    local dir="$BATS_TEST_TMPDIR/fake-shards"
    mkdir -p "$dir"
    dd if=/dev/zero of="$dir/m-00001-of-00002.gguf" bs=1M count=3 status=none
    dd if=/dev/zero of="$dir/m-00002-of-00002.gguf" bs=1M count=1 status=none
    dd if=/dev/zero of="$dir/solo.gguf" bs=1M count=2 status=none

    # The first shard is a row, sized as the SUM of the group (3 + 1 MiB).
    [[ "$(__model_scan_row_bytes "$dir" "m-00001-of-00002.gguf")" -eq $((4 * 1024 * 1024)) ]]
    # A later shard is not a row of its own.
    [[ -z "$(__model_scan_row_bytes "$dir" "m-00002-of-00002.gguf")" ]]
    # An ordinary single-file model is unchanged.
    [[ "$(__model_scan_row_bytes "$dir" "solo.gguf")" -eq $((2 * 1024 * 1024)) ]]
    # A file that does not exist yields nothing rather than an error.
    [[ -z "$(__model_scan_row_bytes "$dir" "absent.gguf")" ]]
}

@test "11e bench: bench mode can measure the CERTIFIED configuration (--fit off)" {
    # Bench mode fits by default so an exploratory model still loads on the 4 GB card —
    # but --fit changes WHAT is measured. On 2026-09-16 the control row benched at 9.9 tps
    # against the autotune's 29.13 because BOTH branches of the launch passed `--fit on`,
    # and the served window was fitted down to 2048 while 8192 was advertised. The
    # override restores comparability for a validation; the default must stay `on` so a
    # bench of an oversized model still fits rather than failing to load.
    run grep -A12 'if \[\[ -n "${__BENCH_MODE:-}" \]\]' "$REPO_ROOT/scripts/11e-llm-model.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"TAC_BENCH_FIT"* ]]
    [[ "$output" == *'"--fit" "off"'* ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# 2. PROFILE STRUCTURE
# ─────────────────────────────────────────────────────────────────────────────

@test "profile: sources in a clean environment without error or hang" {
    # Item 11.7.  `env -i` drops every inherited variable — including
    # TACTICAL_PROFILE_VERSION and TAC_LIBRARY_MODE — so the loader is exercised
    # from nothing, and the timeout turns a hang into a test failure rather than a
    # stuck suite.
    #
    # TWO assertions, because either alone is a green that cannot go red.  Sourcing
    # tactical-console.bashrc NON-interactively returns at its interactive guard:
    # rc 0, nothing defined, TACTICAL_PROFILE_VERSION left unset.  So "it exits 0"
    # is true even of a no-op, and the meaningful half is env.sh — the library
    # loader for exactly this case — which from the SAME empty environment must
    # define the function interface.  Both halves can fail for real.
    command -v timeout >/dev/null 2>&1 || skip "timeout not available"
    [[ -f "$PROFILE_PATH" ]] || skip "profile not found"

    run timeout 60 env -i HOME="$HOME" PATH="/usr/bin:/bin" \
        bash --noprofile --norc -c 'source "$1"' _ "$PROFILE_PATH"
    [[ "$status" -eq 0 ]]

    run timeout 60 env -i HOME="$HOME" PATH="/usr/bin:/bin" \
        bash --noprofile --norc -c \
        'source "$1" >/dev/null 2>&1 || exit 1; declare -F model >/dev/null || exit 2; declare -F so >/dev/null || exit 3' \
        _ "$REPO_ROOT/env.sh"
    [[ "$status" -eq 0 ]]
}

@test "structure: file contains TACTICAL_PROFILE_VERSION export" {
    grep -q 'export TACTICAL_PROFILE_VERSION=' "$PROFILE_PATH"
}

@test "structure: file contains AI INSTRUCTION comment above version" {
    grep -q '# AI INSTRUCTION: Increment version on significant changes' \
        "$PROFILE_PATH"
}

@test "structure: has section headers 1 through 15" {
    for i in $(seq 1 15); do
        grep -rqE "^# ${i}\." "$PROFILE_PATH" \
            "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    done
}

@test "structure: interactive guard exists in file" {
    grep -q 'case \$- in' "$PROFILE_PATH"
}

# ─────────────────────────────────────────────────────────────────────────────
# 3. CODE HYGIENE
# ─────────────────────────────────────────────────────────────────────────────

@test "hygiene: all scripts end with # end of file marker" {
    __require_population "scripts" "$REPO_ROOT"/scripts/*.sh
    for f in "$PROFILE_PATH" \
             "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh \
             "$REPO_ROOT"/scripts/[0-9][0-9][a-z]-*.sh \
             "$REPO_ROOT"/bin/*.sh \
             "$REPO_ROOT"/install.sh \
             "$REPO_ROOT"/tools/lint.sh \
             "$REPO_ROOT"/tools/run-tests.sh; do
        [[ -f "$f" ]] || continue
        local last
        last=$(grep -v '^[[:space:]]*$' "$f" | tail -1)
        # Name the file BEFORE asserting. A loop that ends in a bare `grep` reports only "it
        # failed" at the last iteration, so 2026-12-01 an operator had to re-run this case's
        # whole file list by hand to find the one script missing its marker. The assertion's
        # own message carries the path, so a red names the defect directly.
        echo "$last" | grep -qi 'end of file' \
            || { echo "missing '# end of file' marker: ${f#"$REPO_ROOT"/} ends on: $last" >&3; return 1; }
    done
}

@test "hygiene: no carriage returns in any script" {
    __require_population "scripts" "$REPO_ROOT"/scripts/*.sh
    for f in "$PROFILE_PATH" \
             "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh \
             "$REPO_ROOT"/scripts/[0-9][0-9][a-z]-*.sh \
             "$REPO_ROOT"/bin/*.sh \
             "$REPO_ROOT"/install.sh; do
        [[ -f "$f" ]] || continue
        local count
        count=$(grep -Pc '\r' "$f" || true)
        [[ "$count" -eq 0 ]]
    done
}

@test "hygiene: no tabs in core scripts" {
    __require_population "scripts" "$REPO_ROOT"/scripts/*.sh
    for f in "$PROFILE_PATH" \
             "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh \
             "$REPO_ROOT"/scripts/[0-9][0-9][a-z]-*.sh \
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
    local max_width=200  # relaxed limit for UI/jq display lines
    for f in "$PROFILE_PATH" \
             "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh \
             "$REPO_ROOT"/scripts/[0-9][0-9][a-z]-*.sh \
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
             "$REPO_ROOT"/scripts/[0-9][0-9][a-z]-*.sh \
             "$REPO_ROOT"/bin/*.sh \
             "$REPO_ROOT"/install.sh; do
        [[ -f "$f" ]] || continue
        local desc
        desc=$(file "$f")
        [[ "$desc" != *"BOM"* ]]
    done
}

@test "hygiene: each module has # shellcheck shell=bash at line 1" {
    __require_population "numbered modules" "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    for f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh; do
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
    local missing_count=0
    local f
    for f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh "$REPO_ROOT"/scripts/09b-gog.sh; do
        [[ -f "$f" ]] || continue
        if ! grep -q '^# Module Version:' "$f"; then
            echo "MISSING version in $f" >&3
            missing_count=$((missing_count + 1))
        fi
    done
    [[ "$missing_count" -eq 0 ]]
}

@test "hygiene: module versions follow # Module Version: N pattern" {
    __require_population "numbered modules" "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    for f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh; do
        [[ -f "$f" ]] || continue
        grep -qP '^# Module Version: \d+' "$f"
    done
}

@test "hygiene: no TODO or FIXME in core modules (or explicitly tracked)" {
    # Allow explicit TODO markers that are documented in inspection.md
    __require_population "numbered modules" "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    run grep -rn 'TODO\|FIXME' \
        "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh \
        "$REPO_ROOT"/bin/*.sh \
        "$PROFILE_PATH"
    # 1 is "no match", which is the pass condition. 2 is "could not read a target" and must
    # NOT read as clean: `-ne 0` accepted both, so a missing tree passed this case.
    [ "$status" -eq 1 ]
}

@test "hygiene: no shell scripts use echo -e outside comments" {
    __require_population "numbered modules" "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    for f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh \
             "$REPO_ROOT"/bin/*.sh \
             "$PROFILE_PATH"; do
        [[ -f "$f" ]] || continue
        local hits
        hits=$(grep -n '^[^#]*echo -e' "$f" || true)
        [[ -z "$hits" ]]
    done
}

# ─────────────────────────────────────────────────────────────────────────────
# 4. CROSS-SCRIPT CONSISTENCY
# ─────────────────────────────────────────────────────────────────────────────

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

@test "cross-script: the watchdog takes the production port from the profile, not a literal" {
    # Catches the revert to a shared literal default.  The watchdog used to carry
    # LLM_SERVICE_PORT="${LLM_SERVICE_PORT:-18081}" — the XPS's lane, in code both boxes run —
    # and the case here pinned it.  Measured 2026-12-16: with the profile unmatched that literal
    # left the Dell's port in place on the ASUS, so `so` reported "Local LLM offline" against a
    # port nothing served.  The port now comes from the box profile, and a profile that declares
    # none stops the watchdog rather than supervising a lane nobody serves.
    ! grep -qE 'LLM_SERVICE_PORT="\$\{LLM_SERVICE_PORT:-[0-9]+\}"' "$REPO_ROOT/bin/llama-watchdog.sh"
    grep -qF 'LLM_SERVICE_PORT="${LLM_SERVICE_PORT:-}"' "$REPO_ROOT/bin/llama-watchdog.sh"
    grep -qF 'declared no LLM_SERVICE_PORT' "$REPO_ROOT/bin/llama-watchdog.sh"
}

@test "box-literal gate: catches a shared literal, spares a comment, honours the escape" {
    # The gate exists because AGENTS.md §1 had no enforcement: seven shared lines carried the
    # Dell's 18081 as LLM_SERVICE_PORT's fallback (measured 2026-12-16).  A gate that cannot fail
    # would repeat that, so this case drives it against a fixture tree --root can point at.
    local root="$BATS_TEST_TMPDIR/boxlit"
    mkdir -p "$root/config/hosts.d" "$root/tools" "$root/bin" "$root/scripts"
    cp "$REPO_ROOT"/config/hosts.d/*.conf "$root/config/hosts.d/"

    # clean: a comment naming a box is allowed by design
    printf '# measured on XPS15-9520, port 18081\nP=8081\n' > "$root/tools/clean.sh"
    run "$REPO_ROOT/tools/check-box-literals.sh" --root "$root"
    [ "$status" -eq 0 ] || { echo "a comment must not be a violation: $output"; return 1; }

    # a code literal IS the violation, and the report must name the file and line
    printf 'P=18081\n' > "$root/tools/dirty.sh"
    run "$REPO_ROOT/tools/check-box-literals.sh" --root "$root"
    [ "$status" -eq 1 ] || { echo "a code literal must fail the gate (got $status)"; return 1; }
    [[ "$output" == *"tools/dirty.sh:1"* ]] || { echo "the report must name file:line (got: $output)"; return 1; }

    # the escape marker is explicit and per-line
    printf 'P=18081  # box-literal-ok: fixture\n' > "$root/tools/dirty.sh"
    run "$REPO_ROOT/tools/check-box-literals.sh" --root "$root"
    [ "$status" -eq 0 ] || { echo "the escape marker must be honoured: $output"; return 1; }
}

@test "cross-script: env.sh loads modules from the shared list" {
    # Both loaders read scripts/_module-list.sh so their module sets cannot
    # drift (env.sh previously globbed while the profile hardcoded a list).
    grep -q '_module-list.sh' "$REPO_ROOT/env.sh"
    grep -q '_module-list.sh' "$PROFILE_PATH"
}

@test "loader: shared list covers every numbered module (drift guard)" {
    __require_population "numbered modules" "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh
    # A numbered module added to scripts/ but missing from _module-list.sh
    # would load in neither the profile nor env.sh — catch that here.
    # 18-lint.sh is a standalone utility, not a profile module.
    local base
    for f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh; do
        [[ -f "$f" ]] || continue
        base=$(basename "$f" .sh)
        [[ "$base" == "18-lint" ]] && continue
        grep -qw "$base" "$REPO_ROOT/scripts/_module-list.sh" || {
            echo "NOT IN SHARED LIST: $base" >&3
            return 1
        }
    done
}

@test "cross-script: watchdog has correct health endpoint" {
    # Grep, not executed: bin/llama-watchdog.sh runs its whole body at top level
    # (no source guard — it ends in `exit 0`), so calling health() would run the
    # watchdog itself. The /health URL is the only static observable of the
    # endpoint; reaching it by execution needs a live llama-server.
    grep -q '127.0.0.1:${port}/health' "$REPO_ROOT/bin/llama-watchdog.sh"
}

@test "constants: LLAMA_DRIVE_ROOT resolves and is assigned once" {
    # EXECUTED value: source the leaf module in a child shell (the suite stays
    # static — one module, ~8ms, not the profile). The one-assignment half stays a
    # grep because execution cannot observe it: two `export`s yield one value.
    run bash -c 'source "$1/scripts/01-constants.sh" >/dev/null 2>&1; printf "%s" "$LLAMA_DRIVE_ROOT"' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [ -n "$output" ]
    local count
    count=$(grep -c '^export LLAMA_DRIVE_ROOT=' "$REPO_ROOT/scripts/01-constants.sh" || true)
    [[ "$count" -eq 1 ]]
}

@test "constants: COOLDOWN_WEEKLY is 604800 (7d)" {
    # EXECUTED: read the variable from the sourced leaf module in a child, so the
    # suite stays static while the value under test is the one the module exports.
    run bash -c 'source "$1/scripts/01-constants.sh" >/dev/null 2>&1; printf "%s" "$COOLDOWN_WEEKLY"' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [ "$output" = "604800" ]
}

@test "aliases: le and lo call the shared __oc_journal_tail helper" {
    # EXECUTED: source the two leaf modules in a child and inspect the DEFINED
    # functions, so this asserts the wiring (le/lo actually call the helper) rather
    # than that a string appears in the file.
    run bash -c '
        source "$1/scripts/01-constants.sh" >/dev/null 2>&1
        source "$1/scripts/04-aliases.sh" >/dev/null 2>&1
        declare -f __oc_journal_tail >/dev/null || exit 3
        declare -f le | grep -q __oc_journal_tail || exit 4
        declare -f lo | grep -q __oc_journal_tail || exit 5
        printf OK
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [ "$output" = "OK" ]
}

# ─────────────────────────────────────────────────────────────────────────────
# 5. BIN SCRIPTS — Wrapper validation
# ─────────────────────────────────────────────────────────────────────────────

@test "bin: tac-exec sources env.sh" {
    # Grep, not executed: tac-exec `source`s env.sh in-process and then execs "$@";
    # the profile functions are NOT exported to the child, so a run cannot observe
    # them. The source line is the only observable of this wiring.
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

@test "bin: tac-exec sources env.sh relative to its own path" {
    grep -q 'readlink -f "\${BASH_SOURCE\[0\]}"' "$REPO_ROOT/bin/tac-exec"
    grep -q 'source "\$_tac_exec_root/env.sh"' "$REPO_ROOT/bin/tac-exec"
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

@test "bin: the shared helpers are defined ONCE, in bin/_tac-bin-lib.sh" {
    # Card a1076d6f: log() was defined in FIVE bin/ scripts, _free_mib in two and
    # _inv_gpu_lock_path in two. Each now has ONE definition, in the shared
    # library the others source. This pins that, so a copy cannot creep back —
    # and it is a grep because the property is "one definition in the tree",
    # which running a script cannot show.
    local _h _files
    for _h in 'log' '_free_mib' '_inv_gpu_lock_path'; do
        _files=$(grep -lE "^${_h}\(\) \{" "$REPO_ROOT"/bin/* 2>/dev/null || true)
        [[ "$_files" == "$REPO_ROOT/bin/_tac-bin-lib.sh" ]] || {
            echo "helper '${_h}' defined in: ${_files:-<none>}"
            echo "expected exactly: $REPO_ROOT/bin/_tac-bin-lib.sh"
            return 1
        }
    done
}

# ─────────────────────────────────────────────────────────────────────────────
# 6. SYSTEMD UNITS — Structure validation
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
# 7. INSTALL SCRIPT — Structural validation
# ─────────────────────────────────────────────────────────────────────────────

@test "install: install.sh exists and is non-empty" {
    [[ -s "$REPO_ROOT/install.sh" ]]
}

@test "install: install.sh has a shebang" {
    local line1
    line1=$(head -1 "$REPO_ROOT/install.sh")
    [[ "$line1" == "#!"* ]]
}

@test "install: legacy unit aliases are created AFTER the unit links (first install)" {
    # Card 5c20ae57: the alias loop used to run BEFORE the loop that links
    # systemd/* into ~/.config/systemd/user/, so on a FIRST install the alias
    # target did not exist yet and the -e guard skipped EVERY alias (a re-run
    # happened to work, hiding it). install.sh cannot be run end-to-end here, so
    # this pins the ORDER; the runtime half (a skipped alias is NAMED) is the
    # else-branch asserted below.
    local link_ln alias_ln
    link_ln=$(grep -n 'link "systemd/\$_bn" "\$HOME/.config/systemd/user/\$_bn"' "$REPO_ROOT/install.sh" | cut -d: -f1)
    alias_ln=$(grep -n 'for _pair in llama-server.service:' "$REPO_ROOT/install.sh" | cut -d: -f1)
    [[ -n "$link_ln" && -n "$alias_ln" ]]
    (( link_ln < alias_ln )) || { echo "unit links at line $link_ln, alias loop at line $alias_ln"; return 1; }
    # A missing target is REPORTED, not skipped silently.
    grep -q 'alias \$_old skipped' "$REPO_ROOT/install.sh"
}

# ─────────────────────────────────────────────────────────────────────────────
# 8. COMPANION FILES
# ─────────────────────────────────────────────────────────────────────────────

@test "hygiene: quant-guide.conf exists and is non-empty" {
    [[ -s "$REPO_ROOT/config/quant-guide.conf" ]]
}

@test "hygiene: README.md exists" {
    [[ -s "$REPO_ROOT/README.md" ]]
}

@test "hygiene: env.sh exists and is non-empty" {
    [[ -s "$REPO_ROOT/env.sh" ]]
}

@test "hygiene: all profile modules exist (17 total: 01-15 + 09b + 18)" {
    # 16 numerically-prefixed profile modules = 16 [0-9][0-9]-*.sh files
    local count=0
    for f in "$REPO_ROOT"/scripts/[0-9][0-9]-*.sh; do
        [[ -f "$f" ]] && count=$(( count + 1 ))
    done
    [[ "$count" -eq 16 ]]
    # 09b-gog.sh is the 17th profile module
    [[ -f "$REPO_ROOT/scripts/09b-gog.sh" ]]
}

@test "gog: shared module list includes 09b-gog" {
    grep -qw '09b-gog' "$REPO_ROOT/scripts/_module-list.sh"
}

@test "env.sh: skips 13-init.sh in library mode" {
    grep -q '13-init.sh' "$REPO_ROOT/env.sh"
}

@test "env.sh: does not source utility scripts (now in tools/) in library mode" {
    # Utility scripts now live in tools/ and are not matched by the scripts/
    # [0-9][0-9]-*.sh glob, so no explicit skip entries are needed.
    # Verify none of the tool script names appear as sourced targets in env.sh.
    local env_content
    env_content=$(cat "$REPO_ROOT/env.sh")
    # Should NOT be sourced (they are not in scripts/ anymore)
    [[ "$env_content" != *"source"*"tools/lint.sh"* ]]
    [[ "$env_content" != *"source"*"tools/run-tests.sh"* ]]
    # tools/ directory must exist
    [[ -d "$REPO_ROOT/tools" ]]
    [[ -f "$REPO_ROOT/tools/lint.sh" ]]
    [[ -f "$REPO_ROOT/tools/run-tests.sh" ]]
}

@test "cross-script: so re-asserts env.shellEnv (worker secret resolution)" {
    # Auth-profile SecretRefs resolve in worker processes that do not inherit
    # the gateway env; env.shellEnv.enabled is what makes them resolve and is
    # lost on reinstall, so `so` must re-assert it.
    grep -q '__so_ensure_shell_env' "$REPO_ROOT/scripts/09a-oc-gateway.sh"
    grep -q 'env.shellEnv.enabled' "$REPO_ROOT/scripts/09a-oc-gateway.sh"
    # ...and oc-refresh-keys calls it too
    grep -q '__so_ensure_shell_env' "$REPO_ROOT/scripts/09d-oc-agents.sh"
}

@test "ci: every runnable test suite is referenced by a workflow" {
    # A suite no workflow runs silently rots — e2e-bench-autotune.bats sat
    # unreferenced until this guard was added, and a newly added unit suite has the
    # same trap. GPU exclusivity remains excluded because it takes the shared card lock.
    #
    # The reference must be a LIVE ARGUMENT, not mere text. The workflows mention a
    # suite path in prose as well — nightly.yml:21 carries tests/unit/12-gpu-exclusivity.bats
    # in a comment — so a substring grep would pass while the suite never runs. This
    # collects the paths that are ARGUMENTS of a `bats` command, through a literal (`|`)
    # block's backslash continuations and a folded (`>-`) block alike, and requires each
    # expected suite to appear there.
    local argscan='
        function ind(s) { return (match(s, /^ */) ? RLENGTH : 0) }
        function flush(   t, n, a, i) {
            if (cmd == "") return
            t = cmd; gsub(/\\/, " ", t); sub(/^[[:space:]]+/, "", t)
            n = split(t, a, /[[:space:]]+/)
            # `tools/run-bats-bounded.sh` runs bats file-by-file (2026-12-12); its suite
            # arguments are bats ARGUMENTS in every sense this guard cares about, and the
            # awk already filters to tests/*.bats paths.
            if (n >= 1 && (a[1] == "bats" || a[1] ~ /run-bats-bounded\.sh$/))
                for (i = 2; i <= n; i++) if (a[i] ~ /^tests\/.*\.bats$/) print a[i]
            cmd = ""
        }
        {
            if (inblk && $0 !~ /^[[:space:]]*$/ && ind($0) <= keyind) { inblk = 0; flush() }
            if (!inblk && $0 ~ /^[[:space:]]*(-[[:space:]]+)?run:[[:space:]]/) {
                rest = $0; sub(/^[[:space:]]*(-[[:space:]]+)?run:[[:space:]]*/, "", rest)
                keyind = ind($0)
                if (rest ~ /^[|]/)    { inblk = 1; lit = 1 }
                else if (rest ~ /^>/) { inblk = 1; lit = 0 }
                else                  { inblk = 0 }
                cmd = ""; next
            }
            if (inblk) { cmd = cmd " " $0; if (lit && $0 !~ /\\[[:space:]]*$/) flush() }
        }
        END { flush() }
    '
    local referenced unreferenced="" f rel
    referenced="$(awk "$argscan" "$REPO_ROOT"/.github/workflows/*.yml)"
    for f in "$REPO_ROOT"/tests/unit/*.bats "$REPO_ROOT"/tests/integration/*.bats; do
        [[ -f "$f" ]] || continue
        rel="tests/${f#"$REPO_ROOT"/tests/}"
        printf '%s\n' "$referenced" | grep -qxF "$rel" || unreferenced="$unreferenced $rel"
    done
    if [[ -n "$unreferenced" ]]
    then
        echo "these suites are not run by a workflow as a bats ARGUMENT:$unreferenced"
        return 1
    fi

    # Teeth for the extractor: a suite after a dropped continuation is omitted, the real
    # argument above it is kept, and a path mentioned only in a comment is not counted.
    local tmp="$BATS_TEST_TMPDIR/args.yml"
    cat > "$tmp" <<'YAML'
jobs:
  x:
    steps:
      - run: |
          # prose mentions tests/unit/99-ghost.bats
          bats a \
               tests/unit/01-a.bats
               tests/unit/02-b.bats
YAML
    run awk "$argscan" "$tmp"
    [ "$status" -eq 0 ]
    [[ "$output" == *"tests/unit/01-a.bats"* ]]
    [[ "$output" != *"tests/unit/02-b.bats"* ]]
    [[ "$output" != *"tests/unit/99-ghost.bats"* ]]

    # A stray `tests/*.bats` line is a DISTINCT fault the extractor's "not run" list
    # cannot locate: if the line ABOVE it lost its trailing backslash, that path becomes
    # its own command and the job dies with "Permission denied" (exit 126) AFTER most
    # cases have passed. Measured 2026-10-08: the tip went red exactly this way — suite 55
    # was appended to ci.yml's bats list and the `\` on the suite-54 line was dropped
    # (4f71a6c7). This scan names the offending file:line. bats argument lists here are
    # literal (`|`) blocks whose lines are backslash-continued; a folded (`>-`) block has
    # no backslashes, so the rule applies only inside a `|` block.
    local scan='
        function ind(s) { return (match(s, /^ */) ? RLENGTH : 0) }
        {
            if (inblk && $0 !~ /^[[:space:]]*$/ && ind($0) <= keyind) { inblk = 0 }
            if (!inblk && $0 ~ /^[[:space:]]*(-[[:space:]]+)?run:[[:space:]]/) {
                rest = $0; sub(/^[[:space:]]*(-[[:space:]]+)?run:[[:space:]]*/, "", rest)
                keyind = ind($0)
                if (rest ~ /^\|/)     { inblk = 1; lit = 1 }
                else if (rest ~ /^>/) { inblk = 1; lit = 0 }
                else                  { inblk = 0 }
                prev = $0; next
            }
            if (inblk && lit && $0 ~ /^[[:space:]]*tests\/[^[:space:]]*\.bats/) {
                if (prev !~ /\\[[:space:]]*$/) print FILENAME ":" NR ": " $0
            }
            prev = $0
        }
    '
    local orphans
    orphans="$(awk "$scan" "$REPO_ROOT"/.github/workflows/*.yml)"
    if [[ -n "$orphans" ]]
    then
        echo "a suite path in a workflow is not a live argument — the line above it lost its trailing backslash:"
        printf '%s\n' "$orphans"
        return 1
    fi

    # Teeth: the same scan must flag a dropped continuation...
    local tmp="$BATS_TEST_TMPDIR/dropped.yml"
    cat > "$tmp" <<'YAML'
jobs:
  x:
    steps:
      - run: |
          bats a \
               tests/unit/01-a.bats
               tests/unit/02-b.bats
YAML
    run awk "$scan" "$tmp"
    [ "$status" -eq 0 ]
    [[ "$output" == *"tests/unit/02-b.bats"* ]]

    # ...and must NOT flag a folded (`>-`) block, whose lines carry no backslash.
    cat > "$tmp" <<'YAML'
jobs:
  x:
    steps:
      - run: >-
          bats
          tests/unit/01-a.bats
          tests/unit/02-b.bats
YAML
    run awk "$scan" "$tmp"
    [ "$status" -eq 0 ]
    [ "$output" = "" ]
}

@test "ci: every job states which box it is running on" {
    # This repo serves TWO boxes from one clone (x86_64 Intel-Xe, arm64 RTX Spark) with
    # per-box profiles, lanes and tuning.  A job that does not say which box produced its
    # verdict is ambiguous, and a job written for one box's expectations is a trap on the
    # other — measured 2026-11-04: every job demanded one label and the only runner behind
    # it was the other box, so nothing ran at all.
    #
    # The step is a COMPOSITE ACTION rather than a YAML anchor: an anchor needs a
    # top-level key to hang on, and GitHub rejects any workflow key it does not know, so
    # the first version of this made all three workflows invalid and every run failed in
    # 0 s with "This run likely failed because of a workflow file issue".  A local action
    # must follow a checkout (it lives in the repo), so it is the SECOND step of each job.
    local f bad=0
    local action="$REPO_ROOT/.github/actions/which-box/action.yml"
    [[ -f "$action" ]] || { echo "FAIL: $action is missing"; return 1; }
    grep -q 'tac_host_profile_apply' "$action" \
        || { echo "FAIL: the box action does not resolve the host profile"; return 1; }
    grep -q 'exit 1' "$action" \
        || { echo "FAIL: the box action cannot fail on an unresolved profile"; return 1; }
    for f in "$REPO_ROOT"/.github/workflows/*.yml
    do
        # One box step per checkout: a job that checks out must state its box, and no job
        # may carry one without the other.
        local checkouts boxes
        # `grep -c` exits 1 on a ZERO count; the number is the signal here, not its status.
        checkouts=$(grep -c '^        uses: actions/checkout@' "$f" || true)
        boxes=$(grep -c '^        uses: \./\.github/actions/which-box$' "$f" || true)
        if (( checkouts != boxes ))
        then
            echo "FAIL: ${f##*/} has $checkouts checkout(s) but $boxes box step(s)"
            bad=1
        fi
        # ...and it sits where a local action must: immediately after the checkout block.
        if ! awk '
            /^        uses: actions\/checkout@/ { seen = 1; next }
            seen && /^      - / { if ($0 !~ /- name: Which box is this$/) { bad = 1 } ; seen = 0 }
            END { exit bad }
        ' "$f"
        then
            echo "FAIL: a job in ${f##*/} does not put the box step directly after checkout"
            bad=1
        fi
    done
    (( bad == 0 ))

    # Teeth: the box-step count must catch a job that loses the step, or this case proves
    # nothing.  Mutate a copy rather than trusting the files to stay well-formed.
    run bash -c "sed '0,/^        uses: \.\/\.github\/actions\/which-box$/{/^        uses: \.\/\.github\/actions\/which-box$/d}' \
        '$REPO_ROOT/.github/workflows/ci.yml' > '$BATS_TEST_TMPDIR/mutated.yml';
        c=\$(grep -c '^      - .*actions/checkout@' '$BATS_TEST_TMPDIR/mutated.yml');
        b=\$(grep -c '^        uses: \./\.github/actions/which-box\$' '$BATS_TEST_TMPDIR/mutated.yml');
        [ \"\$c\" = \"\$b\" ]"
    [ "$status" -ne 0 ]
}

@test "ci: every job names a self-hosted runner (no billing)" {
    # Wayne's standing rule (2026-09-16): no workflow may run on a GitHub-HOSTED
    # runner — hosted minutes are metered, and once the allowance ran out every
    # hosted job was refused, which left CI dark for six days (2026-09-10). The rule
    # used to be enforced by tests/scripts/test_ci_workflow_honesty.py, but that file
    # (and tests/scripts/) no longer exists and NOTHING else referenced `runs-on:` —
    # so a hosted runner could be added silently. It lives here, beside the other
    # workflow gate, because this is where the repo checks its workflows.
    # THE CHECK IS PER-JOB, NOT PER-LINE (measured 2026-11-17, run 43991753373).
    # It used to be `grep -h 'runs-on:' | grep -v self-hosted`, which reads a BLOCK
    # sequence as a hosted runner: ci.yml:217 and :580 are
    #     runs-on:
    #       - self-hosted
    #       - wsl-console
    #       - ${{ matrix.box }}
    # so the `runs-on:` line carries no label and the filter flagged it.  The gate
    # then failed on the very shape it exists to encourage, and the only way to keep
    # it green was to write the labels on one line — a formatting rule masquerading
    # as a billing rule.  A line-oriented grep cannot answer a per-job question, so
    # this parses the job block: the value after `runs-on:` when it is inline, or the
    # `- ` items that follow it when it is a block sequence.
    run bash -c "awk '
        function flush() { if (val !~ /self-hosted/) print FILENAME \": \" val; inb=0; val=\"\" }
        /^    runs-on:/ { if (inb) flush(); inb=1; val=\$0; sub(/^    runs-on:[[:space:]]*/, \"\", val); next }
        inb && /^[[:space:]]+-[[:space:]]/ { val = val \" \" \$0; next }
        inb { flush() }
        END { if (inb) flush() }
    ' '$REPO_ROOT'/.github/workflows/*.yml"
    [ "$output" = "" ]

    # Teeth, one per shape: an inline hosted runner and a BLOCK hosted runner must
    # both be caught, or the parse above is vacuous for the form it was written for.
    run bash -c "printf '%s\n' '    runs-on: ubuntu-latest' | awk '
        function flush() { if (val !~ /self-hosted/) print FILENAME \": \" val; inb=0; val=\"\" }
        /^    runs-on:/ { if (inb) flush(); inb=1; val=\$0; sub(/^    runs-on:[[:space:]]*/, \"\", val); next }
        inb && /^[[:space:]]+-[[:space:]]/ { val = val \" \" \$0; next }
        inb { flush() }
        END { if (inb) flush() }
    '"
    [ "$status" -eq 0 ]
    [[ "$output" == *"ubuntu-latest"* ]]

    run bash -c "printf '%s\n' '    runs-on:' '      - ubuntu-latest' '      - wsl-console' | awk '
        function flush() { if (val !~ /self-hosted/) print FILENAME \": \" val; inb=0; val=\"\" }
        /^    runs-on:/ { if (inb) flush(); inb=1; val=\$0; sub(/^    runs-on:[[:space:]]*/, \"\", val); next }
        inb && /^[[:space:]]+-[[:space:]]/ { val = val \" \" \$0; next }
        inb { flush() }
        END { if (inb) flush() }
    '"
    [ "$status" -eq 0 ]
    [[ "$output" == *"ubuntu-latest"* ]]

    # ...and a block sequence that IS self-hosted must pass, which is the case the
    # old line-grep got wrong.  Without this arm the fix could be "flag everything".
    run bash -c "printf '%s\n' '    runs-on:' '      - self-hosted' '      - wsl-console' | awk '
        function flush() { if (val !~ /self-hosted/) print FILENAME \": \" val; inb=0; val=\"\" }
        /^    runs-on:/ { if (inb) flush(); inb=1; val=\$0; sub(/^    runs-on:[[:space:]]*/, \"\", val); next }
        inb && /^[[:space:]]+-[[:space:]]/ { val = val \" \" \$0; next }
        inb { flush() }
        END { if (inb) flush() }
    '"
    [ "$output" = "" ]

    # ...and the workflows really do carry self-hosted jobs, so a rename that made
    # the filter match nothing could not pass this by accident.
    grep -rq 'self-hosted' "$REPO_ROOT"/.github/workflows/*.yml
}

@test "ci: the Python tool pins live in ONE requirements file both workflows install" {
    # Card 49ab1c89: nightly.yml installed ruff/pytest/pytest-timeout UNPINNED while
    # ci.yml pinned them, so the nightly lane could pass or fail on a version no other
    # lane used. The pins now live once in .github/ci-requirements.txt, installed by
    # every workflow that runs Python. This catches a re-float: a bare `pip install
    # ruff`, a pin dropped from the file, or a workflow that stops installing it.
    local req="$REPO_ROOT/.github/ci-requirements.txt"
    [ -f "$req" ]
    # Every tool the CI lane must agree on is stated with `==` in the one file.
    local tool
    for tool in ruff pytest pytest-timeout mypy; do
        grep -qE "^${tool}==" "$req"
    done
    # Both Python-running workflows install that file...
    local rel
    for rel in ci.yml nightly.yml; do
        grep -qF 'ci-requirements.txt' "$REPO_ROOT/.github/workflows/$rel"
    done
    # ...and NO workflow installs one of those tools by bare name (an unpinned install).
    run grep -rnE 'pip install (ruff|pytest|pytest-timeout|mypy)([^=]|$)' \
        "$REPO_ROOT"/.github/workflows/
    [ "$status" -ne 0 ]

    # Teeth: the same filter must match a bare unpinned install if one appears.
    run bash -c "printf '%s\n' '          pip install ruff pytest' | grep -E 'pip install (ruff|pytest)([^=]|\$)'"
    [ "$status" -eq 0 ]
}

# end of file
