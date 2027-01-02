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
    for _f in __bench_clock_level __bench_clock_level_unambiguous __bench_clock_stats \
        __bench_clock_intermittent_boost __bench_standby_evidence __bench_verdicts \
        __bench_clock_note; do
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
    grep -q '"thermal-limited"' "$REPO_ROOT/tools/autotune/cli.py"
    grep -q '"thermal-limited"' "$REPO_ROOT/tools/autotune_record.py"
    # The floor itself did not move.
    grep -q 'LLM_BENCH_CLOCK_FLOOR_PCT:-60' "$REPO_ROOT/scripts/11g-llm-bench.sh"
}

@test "policy: autotune P2 thermal door needs sustained share and proven S0 absence" {
    # Captured Dell row 12, 2026-12-28: P2 window 80/82 SW-thermal samples
    # at 735 MHz, P1 capture one sample, S0 entries 0 once the host query
    # asked Id=507 in the filter. The helper is extracted and its two
    # evidence readers stubbed with those captured shapes.
    local _defs="$BATS_TEST_TMPDIR/p2-door.sh"
    awk '/^__autotune_p2_thermal_share\(\) \{/,/^}/' \
        "$REPO_ROOT/scripts/autotune-model.sh" > "$_defs"
    [ -s "$_defs" ]
    run env DEFS="$_defs" SHARE='80/82 samples (97%)' \
        HP='S0 entries (6h) 0; none in last 6h; lowest draw 3.5W' bash -c '
        __autotune_throttle_share_text() { printf "%s\n" "$SHARE"; }
        __autotune_host_power_evidence() { printf "%s\n" "$HP"; }
        source "$DEFS"
        __autotune_p2_thermal_share /dev/null
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"80/82 samples (97%)"* ]]
    # Standby present: ambiguous, no explanation, VOID stands.
    run env DEFS="$_defs" SHARE='80/82 samples (97%)' \
        HP='S0 entries (6h) 2; LAST=x; lowest draw 3.5W' bash -c '
        __autotune_throttle_share_text() { printf "%s\n" "$SHARE"; }
        __autotune_host_power_evidence() { printf "%s\n" "$HP"; }
        source "$DEFS"
        __autotune_p2_thermal_share /dev/null
    '
    [ -z "$output" ]
    # Unreadable standby log: absence unproven, VOID stands.
    run env DEFS="$_defs" SHARE='80/82 samples (97%)' \
        HP='S0 entries (6h) unreadable; unreadable; lowest draw 3.5W' bash -c '
        __autotune_throttle_share_text() { printf "%s\n" "$SHARE"; }
        __autotune_host_power_evidence() { printf "%s\n" "$HP"; }
        source "$DEFS"
        __autotune_p2_thermal_share /dev/null
    '
    [ -z "$output" ]
    # Thermal blip below the bound explains nothing.
    run env DEFS="$_defs" SHARE='4/82 samples (4%)' \
        HP='S0 entries (6h) 0; none in last 6h; lowest draw 3.5W' bash -c '
        __autotune_throttle_share_text() { printf "%s\n" "$SHARE"; }
        __autotune_host_power_evidence() { printf "%s\n" "$HP"; }
        source "$DEFS"
        __autotune_p2_thermal_share /dev/null
    '
    [ -z "$output" ]
    # The sampler bounds each smi call and the host query filters Id=507.
    grep -q 'timeout -k 2 "${TAC_SMI_TIMEOUT:-5}" "$_smi"' \
        "$REPO_ROOT/scripts/autotune-model.sh"
    grep -q "Id=507;" "$REPO_ROOT/scripts/autotune-model.sh"
}

@test "policy: bench clock sampler reads the NVML stream first, smi is the fallback" {
    # Captured Dell, 2026-12-28: under a sustained decode every nvidia-smi
    # form hangs past its timeout (~1 idle sample per window, row 12
    # INDICATIVE on an unreadable P1 clock), while NVML answers loaded.
    # The sampler supervises the stream with no probe (v295: the probe
    # died at 15 s inside filled windows); an exit-2 stream (NVML
    # absent) falls back to the bounded smi loop.
    local _defs="$BATS_TEST_TMPDIR/sampler.sh"
    awk '/^_bench_clock_sampler\(\) \{/,/^}/' \
        "$REPO_ROOT/scripts/autotune-model.sh" > "$_defs"
    [ -s "$_defs" ]
    local _stub="$BATS_TEST_TMPDIR/stubbin"
    mkdir -p "$_stub"
    cat > "$_stub/python3" <<'EOS'
#!/usr/bin/env bash
case "$*" in
    *clock-sample-stream*)
        if [ "${STUB_STREAM_RC:-0}" = "2" ]; then exit 2; fi
        printf '735,2100,75,0x0000000000000020,30.77,67,95\n'; sleep 5 ;;
    *) exit 2 ;;
esac
EOS
    cat > "$_stub/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
printf '1837,2100,70,0x0000000000000000,28.00,66,94\n'
EOS
    chmod +x "$_stub/python3" "$_stub/nvidia-smi"
    # NVML present: the stream row lands in the sample file.
    run env REPO_ROOT="$REPO_ROOT" TAC_PYTHON="$_stub/python3" STUB_STREAM_RC=0 \
        OUT="$BATS_TEST_TMPDIR/nvml.csv" bash -c '
        source "$1"
        _bench_clock_sampler nvidia-smi "$OUT" &
        _pid=$!
        sleep 1
        kill "$_pid" 2>/dev/null
        wait "$_pid" 2>/dev/null
        cat "$OUT"
    ' _ "$_defs"
    [[ "$output" == *"735,2100,75,0x0000000000000020,30.77,67,95"* ]]
    # NVML absent: the bounded smi loop is the fallback, same schema.
    run env REPO_ROOT="$REPO_ROOT" TAC_PYTHON="$_stub/python3" STUB_STREAM_RC=2 \
        OUT="$BATS_TEST_TMPDIR/smi.csv" SMI="$_stub/nvidia-smi" bash -c '
        source "$1"
        _bench_clock_sampler "$SMI" "$OUT" &
        _pid=$!
        sleep 1
        kill "$_pid" 2>/dev/null
        wait "$_pid" 2>/dev/null
        cat "$OUT"
    ' _ "$_defs"
    [[ "$output" == *"1837,2100,70,0x0000000000000000,28.00,66,94"* ]]
    # No probe under load, and the sampler starts before the warm card.
    ! grep -q 'clock-sample >' "$REPO_ROOT/scripts/autotune-model.sh"
    local _sampler_line _warm_line
    _sampler_line=$(grep -n '_bench_clock_sampler "${TAC_SMI_BIN' \
        "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    _warm_line=$(awk -v s="$_sampler_line" 'NR > s && /_bench_multi_warm_card/ {print NR; exit}' \
        "$REPO_ROOT/scripts/autotune-model.sh")
    [ -n "$_warm_line" ]
}

@test "policy: p2 contention load excludes the row own decode threads" {
    # Captured Dell row 5, 2026-12-28: ngl 24, threads 6, p2 load 6.70/12
    # stamped indicative for measuring itself. Foreign load is 0.70;
    # saturation above the core count stays unadjusted.
    local _defs="$BATS_TEST_TMPDIR/foreign-load.sh"
    awk '/^__autotune_foreign_load\(\) \{/,/^}/' \
        "$REPO_ROOT/scripts/autotune-model.sh" > "$_defs"
    [ -s "$_defs" ]
    run bash -c 'source "$1"; __autotune_foreign_load 6.70 12 6' _ "$_defs"
    [ "$output" = "0.70" ]
    run bash -c 'source "$1"; __autotune_foreign_load 13.50 12 6' _ "$_defs"
    [ "$output" = "13.50" ]
    run bash -c 'source "$1"; __autotune_foreign_load 2.28 12 6' _ "$_defs"
    [ "$output" = "0.00" ]
    grep -q '__autotune_foreign_load "$_p2_load"' \
        "$REPO_ROOT/scripts/autotune-model.sh"
    grep -q 'at-clock-raw-p1' "$REPO_ROOT/scripts/autotune-model.sh"
}

# ── Audit batch B: clock-lock teardown, bench env restore, gpu-clock-lock ──
# Stubs use the captured shapes: nvidia-smi max-clock query answers a bare
# "3003"; the helper answers its exact locked/cleared lines.  Only rc and
# the recorded argument order are judged — never a real clock.

# _clock_stubs — sudo/helper/smi stubs in $BATS_TEST_TMPDIR/stubbin.
# Helper rc is driven by $HELPER_RESET_RC / $HELPER_LOCK_RC (default 0);
# every helper call is logged to $HELPER_LOG.
_clock_stubs() {
    STUBBIN="$BATS_TEST_TMPDIR/stubbin"
    mkdir -p "$STUBBIN"
    HELPER_LOG="$BATS_TEST_TMPDIR/helper.log"
    : > "$HELPER_LOG"
    cat > "$STUBBIN/sudo" <<'EOS'
#!/bin/sh
[ "$1" = "-n" ] && shift
exec "$@"
EOS
    cat > "$STUBBIN/gpu-clock-lock.sh" <<'EOS'
#!/bin/sh
printf '%s\n' "$*" >> "$HELPER_LOG"
if [ "$1" = "--reset" ]; then
    printf 'gpu-clock-lock: clock lock cleared — the driver manages the clock again\n'
    exit "${HELPER_RESET_RC:-0}"
fi
printf 'gpu-clock-lock: locked at %s MHz (max 3003 MHz)\n' "$1"
exit "${HELPER_LOCK_RC:-0}"
EOS
    cat > "$STUBBIN/nvidia-smi" <<'EOS'
#!/bin/sh
printf '%s\n' "$*" >> "$SMI_LOG"
case "$*" in
    *clocks.max.sm*) printf '3003\n' ;;
    *--reset-gpu-clocks*) exit "${SMI_RESET_RC:-0}" ;;
    *--lock-gpu-clocks=*) exit "${SMI_LOCK_RC:-0}" ;;
esac
exit 0
EOS
    chmod +x "$STUBBIN/sudo" "$STUBBIN/gpu-clock-lock.sh" "$STUBBIN/nvidia-smi"
    SMI_LOG="$BATS_TEST_TMPDIR/smi.log"
    : > "$SMI_LOG"
    export HELPER_LOG SMI_LOG
}

# _unclamp_defs — the real __bench_unclamp extracted from 11g.
_unclamp_defs() {
    _fn11g __bench_unclamp > "$BATS_TEST_TMPDIR/unclamp.sh"
    printf '%s\n' "$BATS_TEST_TMPDIR/unclamp.sh"
}

@test "unclamp: reset-first success records NO lock of ours" {
    _clock_stubs
    local defs; defs="$(_unclamp_defs)"
    run env PATH="$STUBBIN:$PATH" LLM_NVIDIA_SMI="$STUBBIN/nvidia-smi" \
        LLM_GPU_CLOCK_LOCK="$STUBBIN/gpu-clock-lock.sh" HELPER_RESET_RC=0 \
        bash -c '
            __tac_info() { printf "%s %s\n" "$1" "$2"; }
            C_Dim="" __bench_clock_lock_applied=0
            source "$1"
            __bench_unclamp; echo "rc=$? applied=$__bench_clock_lock_applied"
        ' _ "$defs"
    [ "$status" -eq 0 ]
    [[ "$output" == *"rc=0 applied=0"* ]]
    # Reset was the only helper call: no forced lock was attempted.
    [ "$(cat "$HELPER_LOG")" = "--reset" ]
}

@test "unclamp: forced lock after a refused reset is recorded; both refused records nothing" {
    _clock_stubs
    local defs; defs="$(_unclamp_defs)"
    run env PATH="$STUBBIN:$PATH" LLM_NVIDIA_SMI="$STUBBIN/nvidia-smi" \
        LLM_GPU_CLOCK_LOCK="$STUBBIN/gpu-clock-lock.sh" \
        HELPER_RESET_RC=1 HELPER_LOCK_RC=0 \
        bash -c '
            __tac_info() { printf "%s %s\n" "$1" "$2"; }
            C_Dim="" __bench_clock_lock_applied=0
            source "$1"
            __bench_unclamp; echo "rc=$? applied=$__bench_clock_lock_applied"
        ' _ "$defs"
    [ "$status" -eq 0 ]
    [[ "$output" == *"rc=0 applied=1"* ]]
    # 3003 max - 200 = the forced value, after the refused reset.
    [ "$(cat "$HELPER_LOG")" = "--reset
2803" ]

    : > "$HELPER_LOG"
    run env PATH="$STUBBIN:$PATH" LLM_NVIDIA_SMI="$STUBBIN/nvidia-smi" \
        LLM_GPU_CLOCK_LOCK="$STUBBIN/gpu-clock-lock.sh" \
        HELPER_RESET_RC=1 HELPER_LOCK_RC=1 \
        bash -c '
            __tac_info() { printf "%s %s\n" "$1" "$2"; }
            C_Dim="" __bench_clock_lock_applied=0
            source "$1"
            __bench_unclamp; echo "rc=$? applied=$__bench_clock_lock_applied"
        ' _ "$defs"
    [[ "$output" == *"rc=1 applied=0"* ]]
}

# _cleanup_defs — env snapshot helpers + the real nested __bench_cleanup.
_cleanup_defs() {
    local defs="$BATS_TEST_TMPDIR/cleanup-defs.sh"
    awk '/^__BENCH_ENV_VARS=\(/{on=1} on{print} on&&/^__BENCH_ENV_SNAPSHOT_TAKEN=0/{exit}' \
        "$REPO_ROOT/scripts/11g-llm-bench.sh" > "$defs"
    _fn11g __bench_env_snapshot >> "$defs"
    _fn11g __bench_env_restore >> "$defs"
    awk '/^    __bench_clock_lock_reset_if_applied\(\) \{/{on=1} on{print} on&&/^    \}$/{exit}' \
        "$REPO_ROOT/scripts/11g-llm-bench.sh" >> "$defs"
    awk '/^    __bench_cleanup\(\) \{/{on=1} on{print} on&&/^    \}$/{exit}' \
        "$REPO_ROOT/scripts/11g-llm-bench.sh" >> "$defs"
    printf '%s\n' "$defs"
}

# _run_cleanup <applied> — drive __bench_cleanup as the INT trap does,
# with the operator env snapshotted and then mutated as a row mutates it.
_run_cleanup() {
    local defs; defs="$(_cleanup_defs)"
    run env PATH="$STUBBIN:$PATH" \
        LLM_GPU_CLOCK_LOCK="$STUBBIN/gpu-clock-lock.sh" APPLIED="$1" \
        bash -c '
            __tac_info() { printf "%s %s\n" "$1" "$2"; }
            __bench_heavy_lock_release() { :; }
            __bench_restore_traps() { :; }
            C_Dim="" C_Warning=""
            bench_cleanup_spawned_pids=()
            __bench_signal_rc=130 __bench_cleaned=0
            __bench_clock_lock_applied="$APPLIED"
            _bench_acquired_suspend=0 _bench_cleanroom_entered=0
            _bench_watchdog_was_active=0 bench_lock_fd=""
            bench_pid_file="$BATS_TEST_TMPDIR/bench.pid"
            bench_lock_file="$BATS_TEST_TMPDIR/bench.lock"
            source "$1"
            # ESTABLISH the pre-state instead of inheriting it (the same
            # premise bug test 15 fixed 2026-12-27): a shell that sourced
            # the modules, or a bench/autotune environment, already carries
            # __BENCH_MODE / LLM_AUTOTUNE_SKIP_LOCK / the LLAMA_* defaults,
            # so the snapshot faithfully recorded them set and the
            # BENCH_MODE-unset assertion reddened on its own premise
            # (reproduced 2026-12-28 with those vars exported).
            unset LLAMA_GPU_LAYERS TAC_CTX_SIZE LLAMA_BATCH_SIZE \
                  LLAMA_UBATCH_SIZE LLAMA_PARALLEL_SLOTS __BENCH_MODE \
                  LLM_AUTOTUNE_RESTORE_PREV LLM_AUTOTUNE_SKIP_LOCK
            # Operator state: one exported, one set-unexported, rest unset.
            export LLAMA_GPU_LAYERS=999
            TAC_CTX_SIZE=8192
            __bench_env_snapshot
            # Row mutations: safe overrides + autotune hand-off + marker.
            export LLAMA_GPU_LAYERS=0 TAC_CTX_SIZE=4096 LLAMA_BATCH_SIZE=512
            export LLAMA_UBATCH_SIZE=128 LLAMA_PARALLEL_SLOTS=1 __BENCH_MODE=1
            export LLM_AUTOTUNE_RESTORE_PREV=0 LLM_AUTOTUNE_SKIP_LOCK=1
            trap "__bench_cleanup; declare -p LLAMA_GPU_LAYERS TAC_CTX_SIZE; \
                [[ -v __BENCH_MODE ]] && echo BENCH_MODE-SET || echo BENCH_MODE-unset; \
                [[ -v LLM_AUTOTUNE_SKIP_LOCK ]] && echo SKIP_LOCK-SET || echo SKIP_LOCK-unset; \
                exit 130" TERM
            kill -TERM $$
        ' _ "$defs"
}

@test "cleanup (signal path): resets only a lock this bench applied, restores env exactly" {
    _clock_stubs
    _run_cleanup 1
    [ "$status" -eq 130 ]
    [[ "$output" == *"clock lock this bench applied cleared"* ]]
    [ "$(cat "$HELPER_LOG")" = "--reset" ]
    # Env restored on the signal path: exported stays exported, the
    # unexported var loses the bench export, bench-only vars are unset.
    [[ "$output" == *'declare -x LLAMA_GPU_LAYERS="999"'* ]]
    [[ "$output" == *'declare -- TAC_CTX_SIZE="8192"'* ]]
    [[ "$output" == *"BENCH_MODE-unset"* ]]
    [[ "$output" == *"SKIP_LOCK-unset"* ]]

    : > "$HELPER_LOG"
    _run_cleanup 0
    [ "$status" -eq 130 ]
    # No lock of ours: cleanup must not reset someone elses.
    [ ! -s "$HELPER_LOG" ]
    # The normal end duplicates teardown without __bench_cleanup, so it
    # must call the reset itself: two call sites plus the definition.
    [ "$(grep -c '__bench_clock_lock_reset_if_applied' \
        "$REPO_ROOT/scripts/11g-llm-bench.sh")" -ge 3 ]
}

@test "bench env snapshot/restore: value, unset state and export attribute all round-trip" {
    local defs; defs="$(_cleanup_defs)"
    run bash -c '
        source "$1"
        # ESTABLISH the pre-state instead of inheriting it: 01-constants.sh EXPORTS
        # LLAMA_BATCH_SIZE/LLAMA_UBATCH_SIZE/LLAMA_PARALLEL_SLOTS as empty defaults
        # (scripts/01-constants.sh:985-987), so "unset stays unset" and "set-but-empty is
        # unexported" were never true on a shell that sourced the modules — the snapshot
        # faithfully recorded -x and set, and the case reddened on its own premise
        # (measured 2026-12-27).
        unset LLAMA_GPU_LAYERS TAC_CTX_SIZE LLAMA_BATCH_SIZE LLM_AUTOTUNE_SKIP_LOCK \
              LLAMA_UBATCH_SIZE LLAMA_PARALLEL_SLOTS __BENCH_MODE LLM_AUTOTUNE_RESTORE_PREV
        export LLAMA_GPU_LAYERS=999          # exported
        TAC_CTX_SIZE="8192 ctx"              # set, unexported, with a space
        LLAMA_BATCH_SIZE=""                  # set but empty, unexported
        export LLM_AUTOTUNE_SKIP_LOCK=7      # exported hand-off var
        # LLAMA_UBATCH_SIZE, LLAMA_PARALLEL_SLOTS, __BENCH_MODE,
        # LLM_AUTOTUNE_RESTORE_PREV stay unset.
        __bench_env_snapshot
        export LLAMA_GPU_LAYERS=0 TAC_CTX_SIZE=4096 LLAMA_BATCH_SIZE=512
        export LLAMA_UBATCH_SIZE=128 LLAMA_PARALLEL_SLOTS=1 __BENCH_MODE=1
        export LLM_AUTOTUNE_RESTORE_PREV=0 LLM_AUTOTUNE_SKIP_LOCK=1
        __bench_env_restore
        declare -p LLAMA_GPU_LAYERS TAC_CTX_SIZE LLAMA_BATCH_SIZE LLM_AUTOTUNE_SKIP_LOCK
        for v in LLAMA_UBATCH_SIZE LLAMA_PARALLEL_SLOTS __BENCH_MODE LLM_AUTOTUNE_RESTORE_PREV; do
            [[ -v $v ]] && echo "$v STILL SET" || echo "$v unset"
        done
        # Idempotent: a second restore (cleanup after normal end) is a no-op.
        export LLAMA_GPU_LAYERS=5
        __bench_env_restore
        echo "after-second=$LLAMA_GPU_LAYERS"
    ' _ "$defs"
    [ "$status" -eq 0 ]
    [[ "$output" == *'declare -x LLAMA_GPU_LAYERS="999"'* ]]
    [[ "$output" == *'declare -- TAC_CTX_SIZE="8192 ctx"'* ]]
    [[ "$output" == *'declare -- LLAMA_BATCH_SIZE=""'* ]]
    [[ "$output" == *'declare -x LLM_AUTOTUNE_SKIP_LOCK="7"'* ]]
    [[ "$output" == *"LLAMA_UBATCH_SIZE unset"* ]]
    [[ "$output" == *"__BENCH_MODE unset"* ]]
    [[ "$output" == *"LLM_AUTOTUNE_RESTORE_PREV unset"* ]]
    [[ "$output" == *"after-second=5"* ]]
}

@test "gpu-clock-lock: bounds, reset and refusal against a stub smi (captured shapes)" {
    [ "$(id -u)" -ne 0 ] || skip "the stub seam is non-root only, by design"
    _clock_stubs
    local lock="$REPO_ROOT/bin/gpu-clock-lock.sh"
    run env GPU_CLOCK_LOCK_SMI="$STUBBIN/nvidia-smi" bash "$lock" --reset
    [ "$status" -eq 0 ]
    [[ "$output" == *"clock lock cleared"* ]]
    grep -q -- '--reset-gpu-clocks' "$SMI_LOG"

    run env GPU_CLOCK_LOCK_SMI="$STUBBIN/nvidia-smi" bash "$lock" 2803
    [ "$status" -eq 0 ]
    [[ "$output" == *"locked at 2803 MHz (max 3003 MHz)"* ]]
    grep -q -- '--lock-gpu-clocks=2803' "$SMI_LOG"

    # Above the device max and below the floor are refused BEFORE any lock.
    : > "$SMI_LOG"
    run env GPU_CLOCK_LOCK_SMI="$STUBBIN/nvidia-smi" bash "$lock" 3004
    [ "$status" -eq 1 ]
    [[ "$output" == *"outside the device range 1000-3003"* ]]
    run env GPU_CLOCK_LOCK_SMI="$STUBBIN/nvidia-smi" bash "$lock" 999
    [ "$status" -eq 1 ]
    ! grep -q -- '--lock-gpu-clocks' "$SMI_LOG"

    # A driver refusal is named, rc 1 (the measured WSL shape).
    run env GPU_CLOCK_LOCK_SMI="$STUBBIN/nvidia-smi" SMI_LOCK_RC=1 bash "$lock" 2803
    [ "$status" -eq 1 ]
    [[ "$output" == *"refused to lock the clock at 2803 MHz"* ]]
    run env GPU_CLOCK_LOCK_SMI="$STUBBIN/nvidia-smi" bash "$lock" banana
    [ "$status" -eq 1 ]
    [[ "$output" == *"whole number of MHz"* ]]
}

@test "11e ledger charge: bench GPU launch charges, missing helper warns, others silent" {
    local defs="$BATS_TEST_TMPDIR/charge.sh"
    awk '/^function __model_use_charge_ledger\(\) \{/{on=1} on{print} on&&/^\}/{exit}' \
        "$REPO_ROOT/scripts/11e-llm-model.sh" > "$defs"
    [ -s "$defs" ]
    run bash -c '
        __tac_info() { printf "%s %s\n" "$1" "$2"; }
        C_Warning=""
        source "$1"
        # Helper present: one charge for a bench GPU launch.
        _tac_cuda_cycle_bump() { echo CHARGED; }
        __BENCH_MODE=1 __model_use_charge_ledger 999
        # Interactive and CPU-only launches charge nothing, say nothing.
        __BENCH_MODE= __model_use_charge_ledger 999
        __BENCH_MODE=1 __model_use_charge_ledger 0
        # Helper missing on a bench GPU launch: named, not silent.
        unset -f _tac_cuda_cycle_bump
        __BENCH_MODE=1 __model_use_charge_ledger 24
        echo done
    ' _ "$defs"
    [ "$status" -eq 0 ]
    [ "$(grep -c CHARGED <<< "$output")" -eq 1 ]
    [[ "$output" == *"CUDA cycle ledger NOT charged: _tac_cuda_cycle_bump is not loaded"* ]]
}

@test "bench eval notes: unclamped row (LLM_BENCH_SKIP_PERF=0) never appends clamped skip text" {
    # Regression (2026-12-30): bare `[[ ... ]] &&` followed by 3 lines ran lines
    # 2-3 unconditionally on every unclamped row, printing `(profile skipped,
    # not comparable to unclamped)` on rows 1-3.
    local blk="$BATS_TEST_TMPDIR/eval_notes_blk.sh"
    # Anchor on the guard's full if-line, not the bare variable: an earlier
    # LLM_BENCH_SKIP_PERF:-0 mention (comment, another branch) must not
    # shift the extraction onto the wrong block.
    awk 'index($0, "if [[ \"${LLM_BENCH_SKIP_PERF:-0}\" == \"1\" ]]") {on=1}
         on{print}
         on&&/^    fi$/{exit}' \
        "$REPO_ROOT/scripts/11g-llm-bench.sh" > "$blk"
    [ -s "$blk" ]
    [[ "$(head -1 "$blk")" == *'if [['* ]]
    [[ "$(tail -1 "$blk")" == "    fi" ]]
    run bash -c '
        _eval_notes=""
        LLM_BENCH_SKIP_PERF=0
        source "$1"
        printf "UNCLAMPED=[%s]\n" "$_eval_notes"
        _eval_notes=""
        LLM_BENCH_SKIP_PERF=1
        source "$1"
        printf "CLAMPED=[%s]\n" "$_eval_notes"
    ' _ "$blk"
    [ "$status" -eq 0 ]
    [[ "$output" == *"UNCLAMPED=[]"* ]]
    [[ "$output" == *"CLAMPED=[perf verdict: clamped/thermal-limited (profile skipped, not comparable to unclamped); quality verdict: outcomes/contract judged separately]"* ]]
}

@test "bench clock verdict: intermittent CPU-bound boost is unjudged; real clamp stays VOID" {
    # Measured 2026-12-30 row 4 (Nemotron 120B ngl 88): 19/1029 (1.8%) loaded
    # samples, 3 samples >= 60% floor, peak loaded 2190/3003 (72%).
    : > "$CLK_LOG"
    local _i
    for (( _i = 0; _i < 200; _i++ )); do
        printf '208, 3003, 0, 50.0, 0x0000000000000400\n' >> "$CLK_LOG"
    done
    for (( _i = 0; _i < 10; _i++ )); do
        printf '643, 3003, 70, 55.0, 0x0000000000000400\n' >> "$CLK_LOG"
    done
    printf '2190, 3003, 71, 60.0, 0x0000000000000400\n' >> "$CLK_LOG"
    printf '2100, 3003, 72, 60.0, 0x0000000000000400\n' >> "$CLK_LOG"
    _clock_note absent
    [ "$status" -eq 0 ]
    [[ "$output" == *"NOTE=clock unjudged (intermittent GPU load:"* ]]
    # A SINGLE boosted sample is a spike, not demonstrated capability:
    # same shape minus one boost must NOT read as intermittent.
    : > "$CLK_LOG"
    for (( _i = 0; _i < 200; _i++ )); do
        printf '208, 3003, 0, 50.0, 0x0000000000000400\n' >> "$CLK_LOG"
    done
    for (( _i = 0; _i < 10; _i++ )); do
        printf '643, 3003, 70, 55.0, 0x0000000000000400\n' >> "$CLK_LOG"
    done
    printf '2190, 3003, 71, 60.0, 0x0000000000000400\n' >> "$CLK_LOG"
    _clock_note absent
    [ "$status" -eq 0 ]
    [[ "$output" != *"intermittent GPU load"* ]]
    # Real clamp (sustained load, never boosts >= 60%): stays VOID.
    : > "$CLK_LOG"
    for (( _i = 0; _i < 12; _i++ )); do
        printf '643, 3003, 90, 55.0, 0x0000000000000400\n' >> "$CLK_LOG"
    done
    _clock_note absent
    [ "$status" -eq 0 ]
    [[ "$output" == *"NOTE=VOID: card clamped"* ]]
}

@test "bench clock start: interactive shell emits no job-control pid banner" {
    local defs="$BATS_TEST_TMPDIR/clk_start.sh"
    { _fn11g __bench_clock_start; _fn11g __bench_clock_stop; } > "$defs"
    [ -s "$defs" ]
    run bash -ic '
        source "$1"
        nvidia-smi() { echo "2400, 3003, 90, 60.0, 0x0"; }
        __bench_clock_start "$2"
        __bench_clock_stop
    ' _ "$defs" "$CLK_LOG"
    [ "$status" -eq 0 ]
    [[ "$output" != *"[1]"* ]]
}

@test "bench eval: server death after perf skips outcomes/contract instead of recording 13 no-response" {
    # Regression (2027-01-01 row 2): llama-server died mid-eval, and eval then
    # ran 13 outcome cases + 6 contract probes against Connection refused.
    local defs="$BATS_TEST_TMPDIR/eval_row.sh"
    { _fn11g __bench_eval_row; _fn11g __bench_eval_server_alive; } > "$defs"
    [ -s "$defs" ]
    run env REPO_ROOT="$REPO_ROOT" TMP="$BATS_TEST_TMPDIR" bash -c '
        source "$1"
        b_num=(2); b_name=(Glimmer); b_file=(Glimmer.gguf)
        LLM_PORT=18081 LLM_STATE_DIR="$TMP/state" TACTICAL_REPO_ROOT="$REPO_ROOT"
        bench_run_id=test bench_log_dir="$TMP" _bench_eval_tsv="$TMP/eval.tsv"
        C_Warning=""
        __bench_eval_enabled() { return 0; }
        __bench_eval_python() { printf "%s\n" "$REPO_ROOT/.venv/bin/python3"; }
        __tac_info() { printf "%s %s\n" "$1" "$2"; }
        curl() { printf "{\"data\":[{\"id\":\"Glimmer.gguf\"}]}\n"; }
        __bench_eval_perf() { echo RAN_PERF; }
        __bench_eval_server_alive() { return 1; }
        __bench_eval_outcomes() { echo SHOULD_NOT_RUN_OUTCOMES; }
        __bench_eval_contract() { echo SHOULD_NOT_RUN_CONTRACT; }
        __bench_eval_summary() { echo RAN_SUMMARY; }
        __bench_eval_row 0
    ' _ "$defs"
    [ "$status" -eq 0 ]
    [[ "$output" == *"RAN_PERF"* ]]
    [[ "$output" == *"server died mid-eval (outcomes/contract skipped)"* ]]
    [[ "$output" == *"RAN_SUMMARY"* ]]
    [[ "$output" != *"SHOULD_NOT_RUN_OUTCOMES"* ]]
    [[ "$output" != *"SHOULD_NOT_RUN_CONTRACT"* ]]
}

@test "a short row on the 4 GB card proves its clock instead of reading unjudged" {
    # Measured 2027-01-02 on XPS15-9520: rows 1 and 5 published 103.3 and 17.6 tps with
    # "clock unjudged (n=0)" and "(n=9)".  The sampler is 1 Hz and `utilization.gpu` is a
    # one-second average, so a 7-13 s burn yields too few samples at util>=50 for the loaded
    # window — and the tps went out with NO clamp verdict attached, which is exactly the
    # unlabelled speed the verdict exists to prevent.
    #
    # Wrong outcome detected: a row whose every readable sample sits at or above the floor is
    # still reported unjudged (i.e. the fix silently stops working), or worse, is reported as
    # clamped when it is not.
    : > "$CLK_LOG"
    local _i
    for (( _i = 0; _i < 6; _i++ )); do
        printf '1900, 2100, 0, 58.0, 0x0\n' >> "$CLK_LOG"   # util 0: 1 Hz sampler missed the load
    done
    _clock_note absent
    [ "$status" -eq 0 ]
    [[ "$output" == *"NOTE="* ]]
    [[ "$output" != *"unjudged"* ]] || { echo "a short row at 90% clock still reads unjudged: $output"; return 1; }
    [[ "$output" != *"VOID"* ]] || { echo "an unclamped short row was voided: $output"; return 1; }
}

@test "a short row below the floor is VOID, not an unjudged speed" {
    # The other half: when every readable sample is under the floor, the row must NOT publish a
    # speed with no verdict.  No loaded samples means no thermal share, so the label is the
    # honest VOID (unexplained clamp) rather than thermal-limited.
    #
    # Wrong outcome detected: a clamped short row keeps its tps and reads "clock unjudged".
    : > "$CLK_LOG"
    local _i
    for (( _i = 0; _i < 6; _i++ )); do
        printf '735, 2100, 0, 70.0, 0x0\n' >> "$CLK_LOG"
    done
    _clock_note absent
    [ "$status" -eq 0 ]
    [[ "$output" == *"VOID: card clamped at 35%"* ]] || { echo "a fully clamped short row was not VOID: $output"; return 1; }
}

@test "a short row straddling the floor stays unjudged" {
    # A window that moves from 30% to 90% proves nothing either way: it is a load ramp, and the
    # old refusal to judge it stands.
    : > "$CLK_LOG"
    local _i
    for (( _i = 0; _i < 3; _i++ )); do printf '600, 2100, 0, 60.0, 0x0\n' >> "$CLK_LOG"; done
    for (( _i = 0; _i < 3; _i++ )); do printf '1900, 2100, 0, 60.0, 0x0\n' >> "$CLK_LOG"; done
    _clock_note absent
    [ "$status" -eq 0 ]
    [[ "$output" == *"clock unjudged"* ]] || { echo "a straddling window was judged: $output"; return 1; }
}
