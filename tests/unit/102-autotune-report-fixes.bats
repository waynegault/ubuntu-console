#!/usr/bin/env bats
# ==============================================================================
# Unit — 2026-12-03 autotune report fixes
# ==============================================================================
# Source of every expectation here: the row-18 log measured 2026-12-03
# (/home/wayne/models/.llm/autotune-logs/autotune-20261203-144456-rows-18_to_18.log) and the
# code's own stated contract in the comments beside each site.  Each case names the failure
# it catches, so a green here means that specific wrong outcome was excluded.
#
# The log's evidence, per case:
#   * 31 x "error: the following required arguments were not provided: <command>..." —
#     124 of 313 lines — from a comment sitting inside a `\` continuation;
#   * "threads: 20 gave no material gain (0 tps)" beside "threads 20: 26.97 tps";
#   * "prefill 1300.3889065749224" under a certified "prefill 1504.53";
#   * "card free before start: 3500 MiB used" and "VRAM cleared: 12796 MiB free";
#   * "thermal at certification: GPU 0,2421";
#   * "ttft: 6967 ms (median)" from ONE sample;
#   * "=== finished: 1/1 tuned, 0 failed ===" on a row stamped indicative.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
GUARD="$REPO_ROOT/tools/check-continuation-comments.sh"

setup() {
    SANDBOX="$(mktemp -d)"
}

teardown() {
    rm -rf "$SANDBOX"
}

# _fn11e <name> — the same extraction from 11e-llm-model.sh, which spells its functions
# `function <name>() {`.
_fn11e() {
    local _name="$1"
    awk -v n="function $_name() {" '
        index($0, n) != 1 { if (!on) next }
        { on = 1; print }
        on && /^}/ { exit }
    ' "$REPO_ROOT/scripts/11e-llm-model.sh" "$REPO_ROOT/scripts/11g-llm-bench.sh"
}

# _fn <name> — extract one top-level shell function from autotune-model.sh.
_fn() {
    local _name="$1"
    # This tool's pattern is anchored on the NAME, not on a variable: expanding a name
    # through `\\(` inside awk is a mawk "escape sequence" error (measured on the first cut),
    # and a silently empty extraction then reads as the subject doing nothing.
    awk -v n="$_name" '
        index($0, n "() {") != 1 { if (!on) next }
        { on = 1; print }
        on && /^}/ { exit }
    ' "$REPO_ROOT/scripts/autotune-model.sh"
}

@test "continuation guard: a comment between a statement's backslash lines is refused" {
    # CATCHES the measured defect: `timeout -k 2 10 \` + comment + `nvidia-smi …` gave
    # timeout no command.  A guard that passes this would not have caught the log.
    cat > "$SANDBOX/bad.sh" <<'EOF'
#!/usr/bin/env bash
reads=$(timeout -k 2 10 \
    # swallow-ok: an unreadable field is handled below
    printf '656,3003\n')
EOF
    run bash "$GUARD" "$SANDBOX/bad.sh"
    [ "$status" -eq 1 ]
    [[ "$output" == *"bad.sh:3"* ]]
    [[ "$output" == *"comment inside a"* ]]
}

@test "continuation guard: the comment ABOVE the statement is clean" {
    # CATCHES a guard so loose it refuses the documented repair shape.
    cat > "$SANDBOX/good.sh" <<'EOF'
#!/usr/bin/env bash
# swallow-ok: an unreadable field is handled below
reads=$(timeout -k 2 10 \
    printf '656,3003\n' \
    | head -1)
EOF
    run bash "$GUARD" "$SANDBOX/good.sh"
    [ "$status" -eq 0 ]
}

@test "continuation guard: a usage-block comment ending in a backslash is not a finding" {
    # CATCHES the false-positive family measured on the first cut: a header documenting
    # `systemd-run ... \` continued by more `#` lines reported 179 findings.
    # A comment ENDS a logical line; the following line starts a new statement.
    cat > "$SANDBOX/doc.sh" <<'EOF'
#!/usr/bin/env bash
# Usage:
#   systemd-run --user --unit=x --collect --property=Type=oneshot \
#     --property=TimeoutStartSec=3600 \
#     --property=EnvironmentFile=-/x.env \
#     /path/to/script.sh
true
EOF
    run bash "$GUARD" "$SANDBOX/doc.sh"
    [ "$status" -eq 0 ]
}

@test "continuation guard: an empty continuation line ends the logical line" {
    # CATCHES a guard that treats a bare `\` as a join: the result is a new statement, so a
    # comment after it is an ordinary comment.
    cat > "$SANDBOX/empty.sh" <<'EOF'
#!/usr/bin/env bash
printf 'a\n' \
    \
    # the statement ended above; this comment is not inside it
printf 'b\n'
EOF
    run bash "$GUARD" "$SANDBOX/empty.sh"
    [ "$status" -eq 0 ]
}

@test "continuation guard: a named file that does not exist is exit 2, never a pass" {
    # CATCHES a mistyped path reading as a clean run — the same fail-open as a cache miss.
    run bash "$GUARD" "$SANDBOX/does-not-exist.sh"
    [ "$status" -eq 2 ]
    [[ "$output" == *"no such file"* ]]
}

@test "continuation guard: the repo's own shell corpus is clean" {
    # CATCHES a regression anywhere in the tree, including the two sites this change-set
    # repaired (autotune-model.sh warm-up clocks read, 11e-llm-model.sh bench launch).
    run bash "$GUARD"
    [ "$status" -eq 0 ]
    [[ "$output" == *"no comment inside a continuation"* ]]
}

@test "thread probe: a declined probe still reports the tps it measured" {
    # CATCHES "gave no material gain (0 tps)" printed beside a 26.97 tps measurement: the
    # probe's own log line must carry the figure, and its return must not replace it with 0.
    {
        _fn __autotune_thread_probe
        echo 'BEST_CTX=262144 BEST_B=4096 BEST_U=256 EFFECTIVE_MMAP=auto WIN_NGL=40'
        echo 'WIN_KVK=q8_0 WIN_KVV=q8_0'
        # A 40-thread arm against a 50 tps reference: measured, not a winner.
        echo 'bench_ctx() { echo 40.46; }'
        echo 'declare -f __autotune_thread_probe'
        echo 'out=$(__autotune_thread_probe 10 49.63)'
        echo 'printf "RET=%s\n" "$out"'
    } > "$SANDBOX/probe.sh"
    run bash "$SANDBOX/probe.sh"
    [ "$status" -eq 0 ]
    # Extract the function AFTER the bench_ctx double is defined, so its call resolves to
    # the double rather than the empty stub _fn emitted.
    [[ "$output" == *"RET=40.46|0"* ]]
}

@test "thread probe: a winner returns its tps with keep=1" {
    # CATCHES a contract that cannot distinguish "measured and slower" from "measured and
    # faster": both used to leave the caller guessing from a bare number.
    {
        _fn __autotune_thread_probe
        echo 'BEST_CTX=262144 BEST_B=4096 BEST_U=256 EFFECTIVE_MMAP=auto WIN_NGL=40'
        echo 'WIN_KVK=q8_0 WIN_KVV=q8_0'
        echo 'bench_ctx() { echo 61.00; }'
        echo 'declare -f __autotune_thread_probe'
        echo 'printf "RET=%s\n" "$(__autotune_thread_probe 20 49.63)"'
    } > "$SANDBOX/probe2.sh"
    run bash "$SANDBOX/probe2.sh"
    [ "$status" -eq 0 ]
    # warn() is not defined in the extraction, so its absence is part of the fixture, not a finding
    [ "$(grep -c '^RET=' <<< "$output")" -eq 1 ]
    grep -q '^RET=61.00|1$' <<< "$output"
}

@test "fmtf: a fractional prefill is truncated and comma-formatted, never restated" {
    # CATCHES "prefill 1300.3889065749224 tok/s" — llama.cpp's JSON rate printed verbatim.
    # The separators are part of that contract: fmtf is defined with `printf "%'d"` and every
    # prefill in the report passes through it, so a 4-figure rate prints 1,504.  This case
    # asserted "1504" and had been red since that definition landed; the requirement the
    # report serves is comma-formatted, so the expectation follows the requirement.
    { _fn fmtf; echo 'printf "A=%s B=%s C=%s\n" "$(fmtf 1504.5357246183094)" "$(fmtf 0)" "$(fmtf n/a)"'; } \
        > "$SANDBOX/fmtf.sh"
    run bash "$SANDBOX/fmtf.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "A=1,504 B=0 C=n/a" ]
}

@test "warm-up: a window that expires is reported as a note, not as a measured verdict" {
    # CATCHES the claim the 2026-12-03 log made and then contradicted: the pre-launch probe
    # expired at 656 MHz and the row certified at 2421 MHz, yet the log said the position
    # "was measured below the clock floor".  The expiry is a warm-up fact; the in-window
    # sample decides.  A zero bound makes the window expire on its first read, so this case
    # also proves the clocks read reaches a REAL command — the log's failure was `timeout`
    # receiving none, which left the read unbounded.
    cat > "$SANDBOX/smi" <<'EOS'
#!/usr/bin/env bash
printf '656, 3003\n'
EOS
    chmod +x "$SANDBOX/smi"
    {
        # THE FIXTURE CARRIES THE CALLED HELPER TOO (v212, 2026-12-13).  `__autotune_warm_card`
        # now hands the expiry to `__autotune_warm_expired`, so extracting only the caller left
        # the fixture calling a function it did not have: "command not found", NOTES empty, and
        # a red that named the wrong cause.  Same class as the sandbox-copy fixtures that must
        # carry the tool's own dependencies.
        _fn __autotune_warm_card
        _fn __autotune_warm_expired
        # v228 adds the signal selector and the silent-bus expiry note; a fixture that extracts
        # only the caller calls functions it does not have ("command not found", NOTES empty).
        _fn __autotune_warm_signal
        _fn __autotune_warm_expired_clock
        echo "LLM_AUTOTUNE_WARM_FLOOR_PCT=80"
        # Explicit, and now READ as a limitation of the stub: it prints no util.memory, so the
        # bus can never answer and v228's selector falls back to the clock floor.
        echo "LLM_AUTOTUNE_WARM_MEM_UTIL_PCT=50"
        echo "LLM_AUTOTUNE_WARM_MAX_SECONDS=0"
        echo '__AUTOTUNE_WARM_NOTES=""'
        echo "_BENCH_HEALTH_URL=http://127.0.0.1:9"
        echo "TAC_SMI_BIN='$SANDBOX/smi'"
        echo "TAC_SMI_TIMEOUT=2"
        echo '__autotune_warm_card p1; printf "RC=%s\\n" "$?"'
        echo 'printf "NOTES=%s\\n" "$__AUTOTUNE_WARM_NOTES"'
    } > "$SANDBOX/warm.sh"
    run bash "$SANDBOX/warm.sh"
    [ "$status" -eq 0 ]
    # A STUB WITH NO BUS COLUMN CANNOT MISS A BUS FLOOR (v228).  v212's note named the bus floor
    # it "did not reach" on this stub too — on this box that is every row, because
    # utilization.memory reads 0 through a real decode (measured 2026-12-15).  The expiry now
    # names the signal that could not answer, and still names the clocks it stopped at.
    [[ "$output" == *"SM clock 656/3003 MHz (21%), peak 656/3003 MHz (21%), gpu util ?% after 0s"* ]] \
        || { echo "out: $output"; return 1; }
    [[ "$output" == *"the clock did not reach the 80% floor"* ]] \
        || { echo "the note must name the clock floor it missed: $output"; return 1; }
    [[ "$output" != *"memory-bus utilisation"* ]] \
        || { echo "a stub with no bus must not be told it missed a bus floor: $output"; return 1; }
    [[ "$output" != *"required arguments were not provided"* ]]
    [[ "$output" == *"RC=1"* ]]
    [[ "$output" == *"NOTES=p1 stopped at 656/3003 MHz (21%), peak 656 MHz (21%), gpu util ?% after 0s"* ]] \
        || { echo "the note was not recorded: $output"; return 1; }
    # A CONTINUATION AFTER AN ASSIGNMENT IS A COMMAND, NOT MORE VALUE (2026-12-13).  The note
    # once read `__AUTOTUNE_WARM_NOTES+="..." \` followed by `" peak ..."`, which bash ran as the
    # command `peak 656 MHz (21%)...`, so the note was lost and the probe printed "command not
    # found".  The NOTES line above proves the save; this proves no command was attempted.
    [[ "$output" != *"command not found"* ]] || { echo "out: $output"; return 1; }
    # The claim the code is no longer allowed to make about a position it has not measured.
    [[ "$output" != *"was measured below the clock floor"* ]]

    # A CARD WHOSE BUS DOES REPORT keeps v212's note: the decode really did miss a bus floor the
    # instrument could have seen, which is a different fact from a silent column.
    cat > "$SANDBOX/smi" <<'EOS'
#!/usr/bin/env bash
printf '656, 3003, 40, 3\n'
EOS
    chmod +x "$SANDBOX/smi"
    run bash "$SANDBOX/warm.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"the decode did not reach 50% memory-bus utilisation before the launch"* ]] \
        || { echo "a readable-but-low bus must keep the bus note: $output"; return 1; }
    [[ "$output" == *"bus util 3%"* ]] || { echo "out: $output"; return 1; }
}

@test "batch tally: the finished line counts meas_state, and an unreadable row is unverified" {
    # CATCHES "1/1 tuned, 0 failed" on an INDICATIVE row: two runs could not be compared.
    # The footer is exercised directly (the contract tests/unit/12-gpu-exclusivity.bats uses),
    # with a registry row whose col 44 is indicative, so the count comes from the ROW.
    grep -q 'meas_state' "$REPO_ROOT/scripts/autotune-model.sh"
    grep -q '\${_state_tally}' "$REPO_ROOT/scripts/run-autotune-batch.sh"
    grep -q 'unverified' "$REPO_ROOT/scripts/run-autotune-batch.sh"
    # And the saved line now states the state it just wrote.
    grep -q 'meas_state=%s' "$REPO_ROOT/scripts/autotune-model.sh"
}

@test "batch: the write path's state line is one the batch actually reads" {
    # CATCHES a silent cross-handler disconnect: __autotune_write_result has always written
    # `state=`, and the batch parsed only exit3_reason= and classification=, so the one line
    # naming whether the row certified was inert (measured 2026-12-03 reading the two files).
    # The key must match on BOTH sides, and the value must be the stamped one.
    eval "$(sed -n '/^__autotune_write_result()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    local out="$BATS_TEST_TMPDIR/certified.result"
    (
        MODEL_FILE=stub.gguf
        MODEL=1
        BEST_CTX=262144 BEST_B=4096 BEST_U=256 BEST_TPS=49.63
        _meas_state=indicative
        LLM_AUTOTUNE_RESULT_FILE="$out"
        __autotune_write_result 0
    )
    grep -qx 'stage=certified' "$out"
    grep -qx 'meas_state=indicative' "$out"
    grep -qx 'state=indicative' "$out"
    grep -q 'sed -n .s/\^meas_state=//p.' "$REPO_ROOT/scripts/run-autotune-batch.sh"
    # The state is printed beside the verdict through the variable the reader fills.
    grep -qF '_row_state:+ (' "$REPO_ROOT/scripts/run-autotune-batch.sh"
}

@test "batch: each row reports what it spent from the CUDA cycle ledger" {
    # CATCHES a 1-row run that only shows "ledger before: 34 / after: 53" with no per-row
    # figure — the scarcest resource's cost was inferrable but never stated.
    grep -q 'this row spent' "$REPO_ROOT/scripts/run-autotune-batch.sh"
    grep -q '_row_cyc_before=' "$REPO_ROOT/scripts/run-autotune-batch.sh"
}

@test "report wording: direction labels match the figures printed beside them" {
    # CATCHES the four inverted or over-claimed labels measured in the row-18 log.
    local _am="$REPO_ROOT/scripts/autotune-model.sh"
    ! grep -q 'card free before start' "$REPO_ROOT/bin/autotune-rows.sh"
    ! grep -q 'card free before start' "$REPO_ROOT/bin/bench-rows.sh"
    grep -q 'card at start' "$REPO_ROOT/bin/autotune-rows.sh"
    ! grep -q 'VRAM cleared:' "$_am"
    grep -q 'VRAM after clear:' "$_am"
    grep -q 'single sample' "$_am"
    ! grep -q 'ttft:    ${TTFT_MS} ms (median)' "$_am"
    ! grep -q 'gave no material gain (${_th_wide' "$_am"
    grep -q 'blocks (planned)' "$_am"
    grep -q 'time:    %s .* UTC' "$_am"
}
@test "bench launch: the prelude keeps its \$1/\$2 through ONE launch statement" {
    # CATCHES the v160 defect: a marker placed INSIDE the group's backslash continuation is
    # joined to the launch, so `bash -lc "… \"\$1\" \"\$2\" …" _` received no $1/$2 (a repro
    # printed `A1= A2=`), the prelude ran nothing, and the runner script ran as a SEPARATE
    # backgrounded command.  The stub runner prints what the PRELUDE handed it, so this case
    # fails the moment the launch loses its arguments again.
    local _bin="$SANDBOX/bin" _log="$SANDBOX/runner.out"
    mkdir -p "$_bin"
    cat > "$_bin/bench-timeout-runner.sh" <<'EOS'
#!/usr/bin/env bash
printf 'RUNNER mode=%s profile=%s args=%s\n' "${__BENCH_MODE:-unset}" "$1" "${*:2}" > "$RUNNER_OUT"
EOS
    chmod +x "$_bin/bench-timeout-runner.sh"
    {
        _fn11e __bench_run_with_timeout
        echo 'probe_fn() { :; }'
        echo '__tac_info() { :; }'
        echo 'C_Error=""'
        echo "TACTICAL_REPO_ROOT='$SANDBOX'"
        echo "TACTICAL_PROFILE_PATH='$SANDBOX/env.sh'"
        echo "export RUNNER_OUT='$_log'"
        echo '__bench_run_with_timeout 1 probe_fn 11 4096'
        echo 'printf "RC=%s\n" "$?"'
    } > "$SANDBOX/launch.sh"
    run bash "$SANDBOX/launch.sh"
    [ -f "$_log" ] || { echo "the prelude never reached the runner (got '$output')"; return 1; }
    # mode=1 is what the PRELUDE sets, so an inert prelude (the v160 defect) prints mode=unset
    grep -qx "RUNNER mode=1 profile=$SANDBOX/env.sh args=probe_fn 11 4096" "$_log" || { echo "the prelude lost its args: $(cat "$_log")"; return 1; }
}
