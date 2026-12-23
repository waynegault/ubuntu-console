#!/usr/bin/env bats
# ==============================================================================
# Unit — honest clock policy: thermal-limited vs standby VOID, quality != perf
# ==============================================================================
# Pre-registered criteria (11g v27 / autotune v281, 2026-12-23).  The 60%
# clock floor is NOT lowered.  Below it:
#   * sustained SW thermal 0x20 (>=50% of loaded samples) + temp plateau
#     (median >=75 C) + NO Kernel-Power 506/507 in the last 6 h
#     => thermal-limited: perf recorded with median clock / throttle /
#        plateau, labelled not comparable to unclamped, quality stands
#        on its own evidence, no VOID and no clamp-wait retry.
#   * Kernel-Power 506/507 present + low clock + no sustained 0x20
#     => VOID (standby clamp), perf void, quality still separate.
#   * both present, standby unreadable, or no thermal evidence => VOID.
#   * a corrupted/invalid eval is a quality FAIL whatever the clock did.
# Captured Dell falsifier: median 735/2100 MHz (35%), sustained 0x20,
# plateau ~82.5 C, no 506/507.  Autotune cert under the same evidence is
# meas_state=thermal-limited — not certified-unclamped, not VOID.
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    CLK_LOG="$BATS_TEST_TMPDIR/clock.log"
    export TAC_TEST_HERMETIC=1
}

# Write <n> loaded samples: sm,max,util,temp,throttle.
_samples() {
    local _n="$1" _sm="$2" _temp="$3" _mask="$4" _i
    : > "$CLK_LOG"
    for _i in $(seq 1 "$_n"); do
        printf '%s,2100,95,%s,%s\n' "$_sm" "$_temp" "$_mask" >> "$CLK_LOG"
    done
}

# Extract one nested __bench_* function from 11g (they are defined inside
# __model_bench, so sourcing the module alone does not define them).
_fn11g() {
    awk -v n="function $1() {" '
        index($0, n) != 1 { if (!on) next }
        { on = 1; print }
        on && /^}/ { exit }
    ' "$REPO_ROOT/scripts/11g-llm-bench.sh"
}

# Drive the real clock-note functions in a clean shell for $CLK_LOG.
# __tac_info/__bench_unclamp are stubbed: the note is the verdict, and a
# unit case must never attempt a real clock lock.
_clock_note() {
    local _defs="$BATS_TEST_TMPDIR/clock-defs.sh" _f
    : > "$_defs"
    for _f in __bench_clock_level __bench_clock_stats __bench_standby_evidence \
        __bench_verdicts __bench_clock_note; do
        _fn11g "$_f" >> "$_defs"
    done
    run env LLM_BENCH_STANDBY_EVIDENCE="$1" CLK_LOG="$CLK_LOG" bash -c '
        __tac_info() { printf "%s %s\n" "$1" "$2" >&2; }
        C_Error="" C_Warning=""
        source "$1"
        __bench_unclamp() { return 1; }
        __bench_clock_note "$CLK_LOG"
        printf "NOTE=%s\n" "$__BENCH_CLK_NOTE"
        __bench_verdicts "$__BENCH_CLK_NOTE" "${2:-pass}"
    ' _ "$_defs" "${2:-pass}"
}

@test "policy: captured Dell telemetry (735/2100=35%, sustained 0x20, 82.5C, no 506/507) is thermal-limited, quality stands" {
    # Alternating 82/83 C gives the captured 82.5 plateau median.
    : > "$CLK_LOG"
    local _i
    for _i in $(seq 1 20); do
        if (( _i % 2 )); then
            printf '735,2100,95,82,0x20\n' >> "$CLK_LOG"
        else
            printf '735,2100,95,83,0x20\n' >> "$CLK_LOG"
        fi
    done
    _clock_note absent pass
    [ "$status" -eq 0 ]
    [[ "$output" == *"NOTE=thermal-limited: median clock 735/2100MHz (35%, floor 60%)"* ]]
    [[ "$output" == *"SW thermal 0x20 in 100% of loaded samples"* ]]
    [[ "$output" == *"temp plateau 82.5C"* ]]
    [[ "$output" == *"no Kernel-Power 506/507 in last 6h"* ]]
    [[ "$output" == *"perf not comparable to unclamped, quality verdict stands separately"* ]]
    [[ "$output" == *"quality=stands perf=thermal-limited"* ]]
    [[ "$output" != *"VOID"* ]]
}

@test "policy: standby case (506/507 present, low clock, no sustained 0x20) is VOID" {
    _samples 20 735 55 0x1
    _clock_note present pass
    [ "$status" -eq 0 ]
    [[ "$output" == *"NOTE=VOID: card clamped at 35% of max clock"* ]]
    [[ "$output" == *"Kernel-Power 506/507 present in last 6h, no sustained SW thermal"* ]]
    [[ "$output" == *"standby clamp"* ]]
    [[ "$output" == *"quality=stands perf=VOID"* ]]
}

@test "policy: both standby and sustained thermal present stays VOID (ambiguous)" {
    _samples 20 735 82 0x20
    _clock_note present pass
    [[ "$output" == *"NOTE=VOID:"* ]]
    [[ "$output" == *"ambiguous, not solely thermal"* ]]
}

@test "policy: sustained thermal with unreadable standby log stays VOID (absence unproven)" {
    _samples 20 735 82 0x20
    _clock_note unknown pass
    [[ "$output" == *"NOTE=VOID:"* ]]
    [[ "$output" == *"absence unproven"* ]]
}

@test "policy: low clock without thermal evidence stays VOID even with no standby (floor not lowered)" {
    _samples 20 735 55 0x0
    _clock_note absent pass
    [[ "$output" == *"NOTE=VOID: card clamped at 35%"* ]]
    [[ "$output" == *"unexplained clamp"* ]]
}

@test "policy: a thermal blip below the 50% share bound does not explain a low clock" {
    : > "$CLK_LOG"
    local _i
    for _i in $(seq 1 20); do
        if (( _i == 1 )); then
            printf '735,2100,95,82,0x20\n' >> "$CLK_LOG"
        else
            printf '735,2100,95,82,0x0\n' >> "$CLK_LOG"
        fi
    done
    _clock_note absent pass
    [[ "$output" == *"NOTE=VOID:"* ]]
}

@test "policy: corrupted/invalid eval is a quality fail under any clock verdict" {
    _samples 20 735 82 0x20
    _clock_note absent corrupt
    [[ "$output" == *"quality=fail perf=thermal-limited"* ]]
    _clock_note absent invalid
    [[ "$output" == *"quality=fail perf=thermal-limited"* ]]
    # And a healthy clock cannot rescue it either.
    _samples 20 2000 60 0x0
    _clock_note absent corrupt
    [[ "$output" == *"NOTE="* ]]
    [[ "$output" == *"quality=fail perf=ok"* ]]
}

@test "policy: autotune thermal cert is thermal-limited in state, writer, history and display" {
    grep -q '_meas_state="thermal-limited"' "$REPO_ROOT/scripts/autotune-model.sh"
    grep -q 'thermal-limited WITH THAT SHARE ATTACHED (not certified-unclamped, not VOID)' \
        "$REPO_ROOT/scripts/autotune-model.sh"
    grep -q '"thermal-limited"' "$REPO_ROOT/scripts/11b-llm-autotune.sh"
    grep -q 'thermal-limited' "$REPO_ROOT/tools/autotune/history.py"
    grep -q 'certified|indicative|thermal-limited|unacceptable' \
        "$REPO_ROOT/scripts/11e-llm-model.sh"
    grep -q 'thermal-limited' "$REPO_ROOT/tools/autotune/telemetry.py"
    # The floor itself did not move.
    grep -q 'LLM_BENCH_CLOCK_FLOOR_PCT:-60' "$REPO_ROOT/scripts/11g-llm-bench.sh"
}
