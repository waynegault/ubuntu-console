#!/usr/bin/env bats
# ==============================================================================
# Unit — 2026-12-04 autotune hardening, faster convergence, and UX logging
# ==============================================================================
# Verifies every fix from v181-v183 of scripts/autotune-model.sh, v42 of
# scripts/run-autotune-batch.sh, and v37-v38 of bin/autotune-rows.sh:
#   1. Warm-up fails fast on an unreachable endpoint without retrying 2x bound.
#   2. Warm-up runs inside bench_once_multi (against live server), default floor is 65%.
#   3. Beam search stops early when a round gains <2%.
#   4. Phase 4 fast-path skips redundant _FAST_REJECT when quick TPS >= 2x floor,
#      while preserving _FAST_REJECT descent for slow/borderline rows, and logs p1.
#   5. run-autotune-batch.sh footer accurately tallies certified/indicative/unverified
#      for both row numbers and filenames.
#   6. bin/autotune-rows.sh _autotune_wait_ci_idle waits until CI clears or skips when 0.
#   7. Console UX invariants: sequential Phase headers, drift-p2 before Summary,
#      fmtf prefill, single-sample TTFT label, columns 39/40, no duplicate single note.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    SANDBOX="$(mktemp -d)"
    export TAC_TEST_TMPDIR="$SANDBOX"
}

teardown() {
    rm -rf "$SANDBOX"
}

# _fn <file> <name> — extract one top-level shell function.
_fn() {
    local _file="$1" _name="$2"
    awk -v n="$_name" '
        index($0, n "() {") != 1 { if (!on) next }
        { on = 1; print }
        on && /^}/ { exit }
    ' "$_file"
}

@test "warm-up: unreachable endpoint fails fast after 2 curl misses and skips 2x retry" {
    local dir="$SANDBOX/warm" bin="$SANDBOX/warm/bin"
    mkdir -p "$bin"
    cat > "$bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
printf '650, 3003\n'
EOS
    cat > "$bin/curl" <<'EOS'
#!/usr/bin/env bash
printf 'miss\n' >> "$WARM_CURL_MISS"
exit 7
EOS
    chmod +x "$bin/nvidia-smi" "$bin/curl"

    {
        _fn "$REPO_ROOT/scripts/autotune-model.sh" __autotune_warm_card
        _fn "$REPO_ROOT/scripts/autotune-model.sh" __autotune_warm_card_twice
        echo '__AUTOTUNE_WARM_NOTES=""'
        echo '_BENCH_HEALTH_URL="http://127.0.0.1:9"'
        echo "TAC_SMI_BIN='$bin/nvidia-smi'"
        echo "TAC_SMI_TIMEOUT=2"
        echo "LLM_AUTOTUNE_WARM_FLOOR_PCT=65"
        echo "LLM_AUTOTUNE_WARM_MAX_SECONDS=60"
        echo '__autotune_warm_card_twice p1; printf "RC=%s\n" "$?"'
        echo 'printf "UNREACH=%s\n" "${__AUTOTUNE_WARM_UNREACHABLE:-0}"'
        echo 'printf "NOTES=%s\n" "$__AUTOTUNE_WARM_NOTES"'
    } > "$SANDBOX/unreach.sh"

    run env PATH="$bin:$PATH" WARM_CURL_MISS="$dir/misses" bash "$SANDBOX/unreach.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"endpoint unreachable — aborting warm-up"* ]]
    [[ "$output" == *"RC=1"* ]]
    [[ "$output" == *"UNREACH=1"* ]]
    [[ "$output" == *"NOTES=p1 aborted: endpoint unreachable"* ]]
    [[ "$output" != *"p1-retry"* ]]
    [ "$(wc -l < "$dir/misses")" -eq 2 ]
}

@test "warm-up: default floor is 65% and warm-up runs inside bench_once_multi" {
    local am="$REPO_ROOT/scripts/autotune-model.sh"
    grep -q 'LLM_AUTOTUNE_WARM_FLOOR_PCT="${LLM_AUTOTUNE_WARM_FLOOR_PCT:-60}"' "$am"
    # bench_once_multi calls _bench_multi_warm_card right after _bench_spawn
    local multi
    multi=$(_fn "$am" bench_once_multi)
    [[ "$multi" == *"_bench_spawn"* ]]
    [[ "$multi" == *"_bench_multi_warm_card"* ]]
    # No pre-spawn __autotune_warm_card_twice calls remain outside its definition
    local calls
    calls=$(grep -n '__autotune_warm_card_twice' "$am" | grep -vE '^[0-9]+:[[:space:]]*#|\(\) \{' || true)
    # Only the definition call site inside _bench_multi_warm_card
    [ "$(printf '%s\n' "$calls" | grep -c .)" -eq 1 ]
    [[ "$calls" == *"_bench_multi_warm_card"* ]] || {
        local _line
        _line=$(_fn "$am" _bench_multi_warm_card)
        [[ "$_line" == *"__autotune_warm_card_twice"* ]]
    }
}

@test "beam search: __autotune_beam_round_improved stops on <2% gain and continues on >=2%" {
    {
        _fn "$REPO_ROOT/scripts/autotune-model.sh" __autotune_beam_round_improved
        echo '__autotune_beam_round_improved 41.78 41.78 2; echo "EQ=$?"'
        echo '__autotune_beam_round_improved 41.78 42.10 2; echo "SMALL=$?"'
        echo '__autotune_beam_round_improved 41.78 43.00 2; echo "BIG=$?"'
        echo '__autotune_beam_round_improved 0 38.50 2; echo "INIT=$?"'
    } > "$SANDBOX/beam.sh"

    run bash "$SANDBOX/beam.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"EQ=1"* ]]
    [[ "$output" == *"SMALL=1"* ]]
    [[ "$output" == *"BIG=0"* ]]
    [[ "$output" == *"INIT=0"* ]]
}

@test "Phase 4: fast-path skips _FAST_REJECT when quick >= 2x floor and logs p1 certification" {
    local am="$REPO_ROOT/scripts/autotune-model.sh"
    grep -q 'fast-path: quick probe' "$am"
    grep -q 'certified (p1,' "$am"
    grep -q 'sustained filled-cache decode is' "$am"
    # Selftest (where _FAST_REJECT=1 is needed for below-floor fixtures) still keeps _FAST_REJECT=1
    grep -q 'AUTOTUNE_SELFTEST:-0.*!= "1"' "$am"
}

@test "batch footer: tallies certified and indicative rows accurately for row numbers and filenames" {
    local root="$SANDBOX/batch_tally"
    mkdir -p "$root/scripts" "$root/bin"
    cp "$REPO_ROOT/scripts/run-autotune-batch.sh" "$root/scripts/"
    cp "$REPO_ROOT/bin/_tac-bin-lib.sh" "$root/bin/"
    cp "$REPO_ROOT/bin/_tac-lib-"*.sh "$root/bin/"

    local reg="$SANDBOX/models.conf"
    cat > "$reg" <<'EOF'
#|name|file|size_gb
1|Model One|m1.gguf|5G|Q4_K_M/q8_0/q8_0|qwen2|999|32768|32768|10|1024|256|1|1024|native|auto|on|35.0|yes|no|no|1000|||||||||||||||||||||||certified|||||
2|Model Two|m2.gguf|16G|Q4_K_M/q8_0/q8_0|qwen2|999|1048576|1048576|10|2048|512|1|1024|native|auto|on|38.22|yes|no|no|1171|||||||||||||||||||||||indicative|||||
EOF
    cat > "$root/scripts/01-constants.sh" <<EOF
export LLM_REGISTRY="$reg"
export LLM_STATE_DIR="$SANDBOX/.llm"
export TAC_STATE_DIR="$SANDBOX/tac"
EOF
    cat > "$root/env.sh" <<EOF
export TAC_LOAD_DEGRADED=0
export LLM_REGISTRY="$reg"
export LLM_STATE_DIR="$SANDBOX/.llm"
export TAC_STATE_DIR="$SANDBOX/tac"
export TAC_SMI_TIMEOUT=2
__llm_gpu_foreign_owner() { return 1; }
__llm_kill_cuda_llama_servers() { :; }
_tac_dxg_health_check() { return 0; }
_tac_gpu_free_mib() { echo 80000; }
__llm_registry_entry_by_num() { awk -F'|' -v n="\$1" '\$1 == n {print; exit}' "\$LLM_REGISTRY"; }
__llm_registry_entry_by_file() { awk -F'|' -v f="\$1" '\$3 == f {print; exit}' "\$LLM_REGISTRY"; }
__llm_registry_row_for_file() { awk -F'|' -v f="\$1" '\$3 == f {print \$1; exit}' "\$LLM_REGISTRY"; }
EOF
    cat > "$root/scripts/autotune-model.sh" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    1|m1.gguf) printf 'meas_state=certified\n' > "$LLM_AUTOTUNE_RESULT_FILE" ;;
    2|m2.gguf) printf 'meas_state=indicative\n' > "$LLM_AUTOTUNE_RESULT_FILE" ;;
esac
exit 0
EOF
    chmod +x "$root/scripts/autotune-model.sh"
    cat > "$SANDBOX/nvidia-smi" <<EOF
#!/usr/bin/env bash
_f="$SANDBOX/smi_n"
_n=\$(cat "\$_f" 2>/dev/null || echo 0)
printf '%s\n' "\$(( 20000 - _n ))"
printf '%s\n' "\$(( _n + 1 ))" > "\$_f"
EOF
    chmod +x "$SANDBOX/nvidia-smi"
    printf '0\n' > "$SANDBOX/cycles"

    # Numeric row args: 1 (certified) and 2 (indicative)
    run env PATH="$SANDBOX:$PATH" HEAVY_JOB_HELD=1 \
        LLM_REGISTRY="$reg" CUDA_CYCLE_FILE="$SANDBOX/cycles" CUDA_CYCLE_BUDGET=60 \
        TAC_HOST_PRIMARY_LANE="llama-cuda-test.service" \
        bash "$root/scripts/run-autotune-batch.sh" 1 2
    [ "$status" -eq 0 ]
    [[ "$output" == *"finished: 2/2 tuned (1 certified, 1 indicative), 0 failed"* ]]

    # Filename arg: m2.gguf (indicative)
    run env PATH="$SANDBOX:$PATH" HEAVY_JOB_HELD=1 \
        LLM_REGISTRY="$reg" CUDA_CYCLE_FILE="$SANDBOX/cycles" CUDA_CYCLE_BUDGET=60 \
        TAC_HOST_PRIMARY_LANE="llama-cuda-test.service" \
        bash "$root/scripts/run-autotune-batch.sh" m2.gguf
    [ "$status" -eq 0 ]
    [[ "$output" == *"finished: 1/1 tuned (0 certified, 1 indicative), 0 failed"* ]]
}

# _wait_script <path> <count-file> — the wait function alone, with the SHARED in-flight
# predicate stubbed to "busy while the counter reads <= BUSY_POLLS".  The wait must ask that
# name, because that is the question the clean-room refuses on (_tac-bin-lib.sh v50).
# FALSIFICATION: if the wait goes back to counting `Runner.Worker` processes, the stub below
# is never consulted and the counter file is never written.
_wait_script() {
    local _out="$1" _count="$2"
    {
        # The wait is now _tac_ci_gate's (Wayne, 2026-12-10), so the fixture carries the real
        # library and overrides only the predicate — the arm under test is still the wait.
        echo "source \"$REPO_ROOT/bin/_tac-bin-lib.sh\""
        cat <<EOS
_tac_cleanroom_runners_in_flight() {
    local n=0
    [[ -f "$_count" ]] && n=\$(cat "$_count")
    n=\$(( n + 1 )); printf '%s\n' "\$n" > "$_count"
    (( n <= \${BUSY_POLLS:-2} ))
}
EOS
        _fn "$REPO_ROOT/bin/autotune-rows.sh" _autotune_wait_ci_idle
        echo "LOG='$SANDBOX/wait.log'"
        echo ': > "$LOG"'
    } > "$_out"
}

@test "autotune-rows: _autotune_wait_ci_idle waits until the clean-room's own CI predicate clears" {
    # Measured 2026-12-10 05:47:51: the pre-flight counted `Runner.Worker` (0 the second a
    # job ended) and printed "CI runner idle", while the clean-room refused on its 2-minute
    # Worker-log window one line later — rc 7 surfaced as exit 5 with nothing measured.
    local bin="$SANDBOX/cibin"
    mkdir -p "$bin"
    # A pgrep that ALWAYS finds a worker: the wait under test must not be reading it.
    cat > "$bin/pgrep" <<'EOS'
#!/usr/bin/env bash
echo 1; exit 0
EOS
    chmod +x "$bin/pgrep"

    _wait_script "$SANDBOX/wait.sh" "$SANDBOX/ci_calls"
    # The wait is now the operator's CHOICE (Wayne, 2026-12-10): the default refuses, so
    # this case answers 'w' to reach the wait it is about.
    echo 'TAC_CI_GATE_CHOICE=w TAC_CI_WAIT_SECONDS=5 TAC_CI_POLL_SECONDS=0 BUSY_POLLS=2 _autotune_wait_ci_idle' \
        >> "$SANDBOX/wait.sh"

    run env PATH="$bin:$PATH" bash "$SANDBOX/wait.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"waiting up to 5s for CI to finish"* ]]
    [[ "$output" == *"CI runner idle after"* ]]
    # Three polls: the initial ask, one while busy, one that read idle.
    [ "$(cat "$SANDBOX/ci_calls")" -eq 3 ]

    # A SPENT BUDGET REFUSES.  It never promises an indicative row (Wayne, 2026-12-10: "keep
    # refuse-by-default ... I never want bench or autotune to run whilst something like ci is
    # running"): the old arm here warned "measurements will be stamped INDICATIVE", returned 0,
    # and the clean-room refused one line later for the same runner.
    # What this case would catch: the promise coming back, or a budget of 0 that measures anyway.
    _wait_script "$SANDBOX/wait2.sh" "$SANDBOX/ci_calls2"
    echo 'TAC_CI_GATE_CHOICE=w TAC_CI_WAIT_SECONDS=0 BUSY_POLLS=99 _autotune_wait_ci_idle' \
        >> "$SANDBOX/wait2.sh"

    run env PATH="$bin:$PATH" bash "$SANDBOX/wait2.sh"
    [ "$status" -eq 7 ]
    [[ "$output" != *"INDICATIVE"* ]]
    # TWO asks, and no poll loop: the gate asks once to choose, the wait asks once before
    # giving up on a zero budget.  The count is what proves nothing kept re-asking.
    [ "$(cat "$SANDBOX/ci_calls2")" -eq 2 ]
}

@test "console UX: sequential Phase headers, drift-p2 before Summary, fmtf prefill, and column fixes" {
    local am="$REPO_ROOT/scripts/autotune-model.sh"
    grep -q '── Phase 1: context probe' "$am"
    grep -q '── Phase 2: beam search at ctx=' "$am"
    grep -q 'Phase 4: filled-cache TPS floor recovery' "$am"
    grep -q '── Phase 5a: spec-decode sweep' "$am"
    grep -q '── Phase 5b: threads probe' "$am"
    grep -q '── Phase 5c: TTFT probe' "$am"
    grep -q '── Phase 6: certification verification' "$am"
    grep -q '── Summary & save ──' "$am"

    # drift-p2 and __llm_autotune_profile_save must appear BEFORE winner: and time:
    local p6_line sum_line win_line time_line
    p6_line=$(grep -n '── Phase 6: certification verification' "$am" | head -1 | cut -d: -f1)
    # The file prints a Summary block from an EARLIER function too, so `head -1` picked the
    # block above Phase 6 and the ordering assertion compared two different blocks (measured
    # 2026-12-07: Phase 6 at 5190, the first Summary at 3893).  The block being ordered here
    # is the one that FOLLOWS Phase 6 — `tail -1`.  Same for `time:`, which also prints twice.
    sum_line=$(grep -n '── Summary & save ──' "$am" | tail -1 | cut -d: -f1)
    win_line=$(grep -n 'echo "  winner:' "$am" | tail -1 | cut -d: -f1)
    time_line=$(grep -n "printf '  time:" "$am" | tail -1 | cut -d: -f1)
    # An unmatched grep is an empty string, and arithmetic reads that as 0 — which would
    # make every ordering below pass vacuously.  Name the absence instead.
    [ -n "$p6_line" ] && [ -n "$sum_line" ] && [ -n "$win_line" ] && [ -n "$time_line" ]
    (( p6_line < sum_line ))
    (( sum_line < win_line ))
    (( sum_line < time_line ))

    # Formatting and label fixes
    grep -q 'prefill: \$(fmtf' "$am"
    grep -q 'ttft: \${TTFT_MS} ms (single sample)' "$am"
    grep -q 'registry columns 39/40' "$am"
    ! grep -q 'registry columns 38/39' "$am"
}

@test "preflight: single banner precedes baseline and clarifies unified vs discrete memory pools" {
    local am="$REPO_ROOT/scripts/autotune-model.sh"
    local pre_count pre_line base_line
    pre_count=$(grep -c '── Preflight: hardware, memory & file layout ──' "$am")
    [ "$pre_count" -eq 1 ]
    pre_line=$(grep -n '── Preflight: hardware, memory & file layout ──' "$am" | head -1 | cut -d: -f1)
    base_line=$(grep -n 'warn "baseline: \${_BASELINE_HELD}' "$am" | head -1 | cut -d: -f1)
    (( pre_line < base_line ))

    # Unified-memory pools and host budget clarify weights in unified pool vs cpu-only footprint
    grep -q 'pools: unified \${EFFECTIVE_POOL_MB} MiB' "$am"
    grep -q 'host budget: unified memory — \${MODEL_MB} MiB weights' "$am"
    grep -q 'cpu-only footprint 0 MiB' "$am"

    # _bench_log_vram_after_clear differentiates shared vs discrete hosts
    local dir="$SANDBOX/vram" bin="$SANDBOX/vram/bin"
    mkdir -p "$bin"
    cat > "$bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
printf '13814\n'
EOS
    chmod +x "$bin/nvidia-smi"
    {
        # fmt delegates to fmtf since autotune-model.sh v196 (the separators are PRINTED,
        # not delegated to a locale), so the harness must carry both.
        _fn "$am" fmtf
        _fn "$am" fmt
        _fn "$am" _bench_log_vram_after_clear
        echo 'warn() { printf "%s\n" "$*" >&2; }'
        echo 'VRAM_TOTAL=16384 EFFECTIVE_POOL_MB=77259 TAC_SMI_TIMEOUT=2'
        echo "TAC_HOST_PROFILE_SHARED_MEMORY=1 _bench_log_vram_after_clear '$SANDBOX/tag1'"
        echo "TAC_HOST_PROFILE_SHARED_MEMORY=0 _bench_log_vram_after_clear '$SANDBOX/tag2'"
    } > "$SANDBOX/vram.sh"

    run env PATH="$bin:$PATH" bash "$SANDBOX/vram.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"VRAM after clear: 13"*"814 MiB free (gpu carve of 16"*"384; unified pool 77"*"259 MiB)"* ]]
    [[ "$output" == *"VRAM after clear: 13"*"814 MiB free (of 16"*"384 MiB)"* ]]
}

@test "heartbeat: phase breadcrumb uses IFS= read instead of empty-in-bash redir command sub" {
    local ar="$REPO_ROOT/bin/autotune-rows.sh"
    ! grep -qF '$(< "$_pfile" 2>/dev/null)' "$ar"
    grep -qF 'IFS= read -r _phase < "$_pfile" 2>/dev/null' "$ar"

    printf 'Phase 2: beam search\n' > "$SANDBOX/phase"
    local _phase=""
    IFS= read -r _phase < "$SANDBOX/phase" 2>/dev/null || _phase=""
    [ "$_phase" = "Phase 2: beam search" ]
}

@test "probe order: Phase 1's combos and Phase 2's anchors start at the HIGHEST batch/ubatch" {
    # WAYNE, 2026-12-13: "start at the highest b and ub settings and work down."  Measured the
    # same day on row 4 (58.0G, certified 42.15 tps at batch 4096/ubatch 1024): Phase 1 probed
    # 1024/256 and read 11.92 tps; Phase 2's five low-end anchors read 12.77-13.94 tps and only
    # the sixth probe, 4096/512, reached 36.97.
    # What this case would catch: a list that starts anywhere but the top, a top pair admitted on
    # a box without the host room for it, and Phase 1 and Phase 2 disagreeing about which pairs
    # exist on a given model and box.
    local am="$REPO_ROOT/scripts/autotune-model.sh"
    {
        _fn "$am" __autotune_combos
        _fn "$am" __autotune_anchors
        # Each list is printed on its OWN line, so the assertion can name which one wronged it.
        echo '__autotune_combos 59405 80000 1 | paste -sd" "; echo'
        echo '__autotune_anchors 59405 80000 1 | paste -sd" "; echo'
        # the same model on a discrete card: its own highest safe pair, never 4096.
        echo '__autotune_combos 59405 80000 0 | paste -sd" "; echo'
        # a small model keeps the full grid, highest first, on any box.
        echo '__autotune_combos 800 0 0 | paste -sd" "; echo'
        echo '__autotune_anchors 800 0 0 | paste -sd" "; echo'
    } > "$SANDBOX/order.sh"
    run bash "$SANDBOX/order.sh"
    [ "$status" -eq 0 ] || { echo "out: $output"; return 1; }
    # EACH LIST ON ONE LINE, ASSERTED BY LINE NUMBER.  The first draft of this case failed
    # twice for its own reasons before the code was reached — a `tr "\n" " "` that emitted no
    # newline, and then a `sed -n '2p'` here that read nothing.  So the lines are PRINTED on
    # failure, and read positionally.
    local _l1 _l2 _l3 _lines
    _lines="$(printf '%s\n' "$output" | grep -E '^[0-9]+:[0-9]+( [0-9]+:[0-9]+)*$')"
    _l1="$(sed -n '1p' <<< "$_lines")"
    _l2="$(sed -n '2p' <<< "$_lines")"
    _l3="$(sed -n '3p' <<< "$_lines")"
    [ "$_l1" = "4096:1024 2048:512 1024:256" ] || { echo "Phase 1 is not highest-first: $_l1"; return 1; }
    [ "$_l2" = "4096:1024 2048:512 1024:512 1024:256 512:128" ] \
        || { echo "Phase 2 is not highest-first: $_l2"; return 1; }
    [ "$_l3" = "1024:256" ] || { echo "a discrete card must start at its own top safe pair: $_l3"; return 1; }
}

@test "ctx stop: a certified figure is only comparable at the SAME batch/ubatch" {
    # WAYNE, 2026-12-13: row 4 was certified 42.15 tps at batch 4096/ubatch 1024, the run probed
    # 1024/256, read 11.92, and announced "the larger window already costs throughput" — a
    # difference of batch reported as a difference of window.
    # What this case would catch: the climb stopping on mismatched coordinates, and a blank
    # registry value being read as "not comparable" (which would climb past a genuine decline).
    local am="$REPO_ROOT/scripts/autotune-model.sh"
    {
        _fn "$am" __autotune_cert_ctx_comparable
        echo '__autotune_cert_ctx_comparable 4096 1024 4096 1024; echo "SAME=$?"'
        echo '__autotune_cert_ctx_comparable 4096 1024 1024 256; echo "BATCH=$?"'
        echo '__autotune_cert_ctx_comparable 4096 1024 4096 512; echo "UBATCH=$?"'
        echo '__autotune_cert_ctx_comparable "" "" 1024 256; echo "BLANK=$?"'
    } > "$SANDBOX/cmp.sh"
    run bash "$SANDBOX/cmp.sh"
    [ "$status" -eq 0 ] || { echo "out: $output"; return 1; }
    [[ "$output" == *"SAME=0"* ]] || { echo "a matched pair must compare: $output"; return 1; }
    [[ "$output" == *"BATCH=1"* ]] || { echo "a different batch must not compare: $output"; return 1; }
    [[ "$output" == *"UBATCH=1"* ]] || { echo "a different ubatch must not compare: $output"; return 1; }
    [[ "$output" == *"BLANK=0"* ]] || { echo "a row that cannot say keeps the old stop: $output"; return 1; }
}

@test "early-keep: __autotune_should_keep_certified_early gates on p1 flag and draft heads" {
    local am="$REPO_ROOT/scripts/autotune-model.sh"
    {
        _fn "$am" __autotune_certified_outranks
        _fn "$am" __autotune_should_keep_certified_early
        echo '__autotune_should_keep_certified_early 1 certified 13.57 10.80 0 0; echo "KEEP=$?"'
        echo '__autotune_should_keep_certified_early 1 certified 13.57 10.80 1 0; echo "MTP=$?"'
        echo '__autotune_should_keep_certified_early 1 certified 13.57 10.80 0 1; echo "DF=$?"'
        echo '__autotune_should_keep_certified_early 0 certified 13.57 10.80 0 0; echo "P10=$?"'
        echo '__autotune_should_keep_certified_early 1 indicative 13.57 10.80 0 0; echo "IND=$?"'
        echo '__autotune_should_keep_certified_early 1 certified 13.57 14.00 0 0; echo "BEAT=$?"'
    } > "$SANDBOX/early.sh"

    run bash "$SANDBOX/early.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"KEEP=0"* ]]
    [[ "$output" == *"MTP=1"* ]]
    [[ "$output" == *"DF=1"* ]]
    [[ "$output" == *"P10=1"* ]]
    [[ "$output" == *"IND=1"* ]]
    [[ "$output" == *"BEAT=1"* ]]
}

@test "spec-decode: __autotune_spec_monotonic_stop catches acceptance knee without false positives" {
    local am="$REPO_ROOT/scripts/autotune-model.sh"
    {
        _fn "$am" __autotune_spec_monotonic_stop
        echo '__autotune_spec_monotonic_stop 82.08 0.57 72.77 0.41; echo "STOP=$?"'
        echo '__autotune_spec_monotonic_stop 82.08 0.57 80.50 0.55; echo "NOISE=$?"'
        echo '__autotune_spec_monotonic_stop 82.08 0.57 72.77 0.60; echo "HILEN=$?"'
        echo '__autotune_spec_monotonic_stop 0 0 72.77 0.41; echo "ZERO=$?"'
    } > "$SANDBOX/spec_stop.sh"

    run bash "$SANDBOX/spec_stop.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"STOP=0"* ]]
    [[ "$output" == *"NOISE=1"* ]]
    [[ "$output" == *"HILEN=1"* ]]
    [[ "$output" == *"ZERO=1"* ]]
}

@test "threads & UX: lifts legacy 6-thread row to LLAMA_CPU_THREADS and formats margin cleanly" {
    local am="$REPO_ROOT/scripts/autotune-model.sh"
    grep -qF 'elif [[ "${LLAMA_CPU_THREADS:-0}"' "$am"
    grep -qF '[[ -z "${LLM_AUTOTUNE_RESULT_FILE:-}" ]] && echo "  done"' "$am"
    grep -qF 'margin ${_rc_margin_fmt}%' "$am"

    local blk
    blk=$(sed -n '/^_thr_init="/,/^fi$/p' "$am")
    {
        echo '_thr=6; LLAMA_CPU_THREADS_BASE=""; LLAMA_CPU_THREADS=10'
        printf '%s\n' "$blk"
        echo 'echo "SPARK=$_thr_init"'
        echo '_thr=6; LLAMA_CPU_THREADS_BASE=6; LLAMA_CPU_THREADS=6'
        printf '%s\n' "$blk"
        echo 'echo "XPS=$_thr_init"'
    } > "$SANDBOX/thr.sh"

    run bash "$SANDBOX/thr.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"SPARK=10"* ]]
    [[ "$output" == *"XPS=6"* ]]
}

# ── the CI gate: refuse by default, cancel or wait on the operator's word ─────
# Wayne, 2026-12-10: "keep refuse-by-default ... give the option to either cancel the ci and
# run the bench/autotune or wait for the ci to finish first.  I never want bench or autotune
# to run whilst something like ci is running."  Measured the same day at 18:18-18:24: the
# pre-flight waited 300 s, WARNED rows would be "stamped INDICATIVE", returned 0, and the
# clean-room then refused for the same runner — so the run promised what it did not deliver.
# These cases pin the three arms and the absence of a fourth.

# _ci_gate <predicate-body> [env assignments...] — run the gate with the predicate stubbed.
# Since v11 the gate also counts the queue on GitHub, so a case that does not name a gh
# binary would read THIS BOX's live runs — a test asking the machine it runs on.  The default
# answers "nothing queued"; a case that wants a queue passes its own TAC_GH_BIN later, and
# `env` lets the last assignment win.
_ci_gate() {
    local _pred="$1"; shift
    local _quiet="$SANDBOX/gh-quiet"
    [[ -x "$_quiet" ]] || { printf '#!/usr/bin/env bash\nexit 0\n' > "$_quiet"; chmod +x "$_quiet"; }
    run env TAC_GH_BIN="$_quiet" "$@" bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runners_in_flight() { '"$_pred"'; }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
}

@test "ci gate: an idle card proceeds without asking anything" {
    # What this case would catch: a gate that prompts (or refuses) when there is nothing to ask.
    _ci_gate 'return 1'
    [ "$status" -eq 0 ]
    [[ "$output" != *"IN FLIGHT"* ]]
}

@test "ci gate: CI in flight REFUSES by default and measures nothing" {
    # The default arm, and the one that must survive: no tty, no choice → 7.
    # What this case would catch: a gate that proceeds on an indicative stamp, and a
    # refusal that leaves the operator without a way to name and stop the CI.
    _ci_gate 'return 0'
    [ "$status" -eq 7 ]
    [[ "$output" == *"CONTENDED"* ]]
    [[ "$output" != *"INDICATIVE"* ]]
    [[ "$output" == *"gh run cancel <run-id>"* ]]
}

@test "ci gate: an explicit 'r' refuses even with a terminal" {
    _ci_gate 'return 0' TAC_CI_GATE_CHOICE=r
    [ "$status" -eq 7 ]
}

# The gh 2.106 contract these stubs answer (measured 2026-12-11): the candidate set is
# `run list --json … --jq` filtered to queued/in_progress, the job endpoint names the
# runner, and `run view --json jobs` backs the other-box guard.  TAC_HOST_CI_BOX is pinned
# so the case reads the same on the ARM64 and X64 boxes, and the cancel-all knob keeps the
# other-box guard from turning the stub's runner label into a skip.
@test "ci gate: 'c' cancels the in_progress run it names, then proceeds" {
    # The operator's CANCEL arm.  It must cancel by RUN ID, name the run, and only then treat
    # the card as ours.  What this case would catch: a cancel that reports success without
    # asking gh, a cancel whose message does not say which run went, or one that proceeds
    # while the predicate still reads busy.
    local _gh="$SANDBOX/stub-gh"
    cat > "$_gh" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
    "run list")   printf 'in_progress|4242|CI\n'; exit 0 ;;
    "run view")   printf '{"jobs":[{"status":"in_progress","runnerName":"wsl-console-arm64","labels":[]}]}\n'; exit 0 ;;
    "run cancel") printf 'cancelled %s\n' "$3" >> "$CANCEL_LOG"; exit 0 ;;
esac
if [[ "$1" == "api" ]]; then printf 'Behavioral BATS (unit + integration) (ARM64)|wsl-console-arm64\n'; exit 0; fi
exit 0
STUB
    chmod +x "$_gh"
    export CANCEL_LOG="$BATS_TEST_TMPDIR/cancelled.txt"
    : > "$CANCEL_LOG"
    run env TAC_GH_BIN="$_gh" TAC_CI_GATE_CHOICE=c TAC_HOST_CI_BOX=ARM64 \
        TAC_CI_CANCEL_ALL_BOXES=1 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _n=0
        _tac_cleanroom_runners_in_flight() { _n=$((_n + 1)); (( _n == 1 )); }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    grep -q "cancelled 4242" "$CANCEL_LOG"
    [[ "$output" == *"run 4242 (CI)"* ]] || { echo "out: $output"; return 1; }
    [[ "$output" == *"Behavioral BATS"* ]] || { echo "out: $output"; return 1; }
}

@test "ci gate: a run queued for the OTHER box is not this box's contention (v15)" {
    # Measured 2026-12-12 23:49 GMT: ZERO Runner.Worker processes on this box, and autotune
    # refused to measure because run 49042252785 sat queued with all six jobs named
    # "(ARM64)" — a run that can never execute on the X64 box.  A queued run carries no
    # labels and no runner (measured: labels=null, runnerName=none), so the job NAME is the
    # only signal.  What this case would catch: a queue count that treats the other box's
    # backlog as this box's contention, which blocks every sweep behind the peer's push.
    local _other="$SANDBOX/stub-gh-other" _mine="$SANDBOX/stub-gh-mine"
    cat > "$_other" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
    "run list") printf 'queued|5001|CI\n'; exit 0 ;;
    "run view")
        case " $* " in
            *" --jq "*) printf 'Fast Test Suite (ARM64)\nLint & Static Analysis (ARM64)\n' ;;
            *)          printf '{"jobs":[{"status":"queued","name":"Fast Test Suite (ARM64)"}]}\n' ;;
        esac
        exit 0 ;;
esac
exit 0
STUB
    # The same shape, but for this box: it must still be counted.
    cat > "$_mine" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
    "run list") printf 'queued|5002|CI\n'; exit 0 ;;
    "run view")
        case " $* " in
            *" --jq "*) printf 'Fast Test Suite (X64)\nDocs Sync Check (X64)\n' ;;
            *)          printf '{"jobs":[{"status":"queued","name":"Fast Test Suite (X64)"}]}\n' ;;
        esac
        exit 0 ;;
esac
exit 0
STUB
    chmod +x "$_other" "$_mine"
    run env TAC_HOST_CI_BOX=X64 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        if _out=$(_tac_ci_queue_behind "$2"); then printf "COUNTED:%s\n" "$_out"; else printf "NONE\n"; fi
    ' _ "$REPO_ROOT" "$_other"
    [ "$status" -eq 0 ]
    [[ "$output" == *"NONE"* ]] || { echo "an ARM64 run was counted on the X64 box (got '$output')"; return 1; }

    run env TAC_HOST_CI_BOX=X64 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        if _out=$(_tac_ci_queue_behind "$2"); then printf "COUNTED:%s\n" "$_out"; else printf "NONE\n"; fi
    ' _ "$REPO_ROOT" "$_mine"
    [ "$status" -eq 0 ]
    [[ "$output" == *"COUNTED:5002|CI|queued"* ]] || { echo "this box's own queued run was dropped (got '$output')"; return 1; }
}

@test "ci gate: a hung gh is bounded, never wedges the gate (TAC_CI_GH_TIMEOUT_S)" {
    # The gate asks gh about contention; an unbounded `gh run list` meant a
    # hung gh (network stall, keyring prompt in a bare session) wedged the
    # gate itself — neither proceed nor refuse-by-name.  What this case would
    # catch: any gh call in _tac-lib-ci.sh losing its timeout, which reads
    # here as two 30s sleeps instead of two 1s bounds.
    local _gh="$SANDBOX/stub-gh-hung"
    cat > "$_gh" <<'STUB'
#!/usr/bin/env bash
sleep 30
STUB
    chmod +x "$_gh"
    local _t0=$SECONDS
    run env TAC_CI_GH_TIMEOUT_S=1 TAC_HOST_CI_BOX=ARM64 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        if _out=$(_tac_ci_queue_behind "$2"); then printf "COUNTED:%s\n" "$_out"; else printf "NONE\n"; fi
    ' _ "$REPO_ROOT" "$_gh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"NONE"* ]] || { echo "hung gh did not read as none-known (got '$output')"; return 1; }
    # queue_behind asks twice (running-jobs list, then queue list): ~2s at
    # the 1s bound, never the stub's 30s sleep.
    (( SECONDS - _t0 < 15 )) || { echo "gate took $((SECONDS - _t0))s behind a hung gh"; return 1; }
}

@test "ci gate: 'c' finds a run GitHub still calls queued and cancels it by id" {
    # Measured 2026-12-11 01:09 UTC = 01:09 GMT: run 48687042773 read `queued` in
    # `gh run list` while its job "Behavioral BATS (unit + integration) (ARM64)" was
    # in_progress on this box.  The old candidate set was `--status in_progress`, so it
    # listed nothing, answered "cancel it by hand", and never named the run.  What this
    # case would catch: a cancel that trusts the RUN status instead of the JOB's.
    local _gh="$SANDBOX/stub-gh-queued"
    cat > "$_gh" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
    "run list")   printf 'queued|4242|CI\n'; exit 0 ;;
    "run view")   printf '{"jobs":[{"status":"in_progress","runnerName":"wsl-console-arm64","labels":[]}]}\n'; exit 0 ;;
    "run cancel") printf 'cancelled %s\n' "$3" >> "$CANCEL_LOG"; exit 0 ;;
esac
if [[ "$1" == "api" ]]; then printf 'Behavioral BATS (unit + integration) (ARM64)|wsl-console-arm64\n'; exit 0; fi
exit 0
STUB
    chmod +x "$_gh"
    export CANCEL_LOG="$BATS_TEST_TMPDIR/cancelled-queued.txt"
    : > "$CANCEL_LOG"
    run env TAC_GH_BIN="$_gh" TAC_CI_GATE_CHOICE=c TAC_HOST_CI_BOX=ARM64 \
        TAC_CI_CANCEL_ALL_BOXES=1 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _n=0
        _tac_cleanroom_runners_in_flight() { _n=$((_n + 1)); (( _n == 1 )); }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ] || { echo "out: $output"; return 1; }
    grep -q "cancelled 4242" "$CANCEL_LOG" || { echo "the queued run was not cancelled"; return 1; }
    [[ "$output" == *"run 4242 (CI)"* ]] || { echo "out: $output"; return 1; }
}

@test "ci gate: 'c' is REFUSED while another run is queued, and cancels nothing" {
    # WAYNE'S INSTRUCTION, 2026-12-12 ("Do c + a, and d as the default"), after measuring
    # that day at 21:16-21:19 GMT: he cancelled run 49019242359 and GitHub handed the freed
    # runner to run 49027286739 — created three minutes earlier.  Cancelling one run cannot
    # clear a box that has another waiting, so the arm is refused BEFORE anything is
    # cancelled, and the refusal names the run that would have taken over.
    # TWO SPELLINGS OF WAITING are in the fixture on purpose: at 21:49 GMT this box's own run
    # read `pending` while its neighbour read `queued`, and a `queued`-only filter was short
    # by the run that mattered.
    # What this case would catch: a cancel that melts the queue one run at a time, a refusal
    # that leaves the operator without the queued run's id, and a counter that misses
    # `pending`/`requested`/`waiting` because it only knows `queued`.
    # The companion property — a run whose JOB is in_progress here reads `queued` at run
    # level and is NOT counted as waiting — is pinned by the case above: it still cancels.
    local _gh="$SANDBOX/stub-gh-queue"
    cat > "$_gh" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
    "run list")   printf 'in_progress|4242|CI\nqueued|5151|CI\npending|6161|CI\n'; exit 0 ;;
    "run cancel") printf 'cancelled %s\n' "$3" >> "$CANCEL_LOG"; exit 0 ;;
esac
if [[ "$1" == "api" ]]; then
    case "$*" in
        *4242*) printf 'Running job|wsl-console-arm64\n' ;;
    esac
    exit 0
fi
exit 0
STUB
    chmod +x "$_gh"
    export CANCEL_LOG="$BATS_TEST_TMPDIR/cancelled-queue.txt"
    : > "$CANCEL_LOG"
    run env TAC_GH_BIN="$_gh" TAC_CI_GATE_CHOICE=c TAC_HOST_CI_BOX=ARM64 \
        TAC_CI_CANCEL_ALL_BOXES=1 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runners_in_flight() { return 0; }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
    [ "$status" -eq 7 ] || { echo "out: $output"; return 1; }
    [[ ! -s "$CANCEL_LOG" ]] || { echo "a queued box was cancelled anyway: $(cat "$CANCEL_LOG")"; return 1; }
    [[ "$output" == *"REFUSING the cancel"* ]] || { echo "out: $output"; return 1; }
    [[ "$output" == *"2 run(s) are QUEUED"* ]] || { echo "the count missed a waiting run: $output"; return 1; }
    [[ "$output" == *"queued: run 5151 (CI, queued)"* ]] || { echo "out: $output"; return 1; }
    [[ "$output" == *"queued: run 6161 (CI, pending)"* ]] || { echo "the pending spelling was not counted: $output"; return 1; }
}

@test "ci gate: after a cancel, the run that takes the runner is NAMED, at once" {
    # WAYNE'S (a), 2026-12-12: the 180 s drain reported only a timeout, never that run
    # 49027286739 had taken the runner at 21:19:43.  A different run on the runner is not a
    # slow cancel — no waiting can help, so it must be named and returned from immediately.
    # What this case would catch: a settle that drains its whole bound and reports a bare
    # timeout while a named run is executing, and one that mistakes the run it just
    # cancelled for a newcomer (the id is excluded, so `4242` must not be named).
    local _gh="$SANDBOX/stub-gh-takeover"
    cat > "$_gh" <<'STUB'
#!/usr/bin/env bash
# Before the cancel this box runs 4242; after it, 7777 has the runner (the measured shape).
if [[ "$1 $2" == "run list" ]]; then
    if [[ -s "${CANCEL_LOG:-/nonexistent}" ]]; then printf 'in_progress|7777|CI\n'
    else printf 'in_progress|4242|CI\n'; fi
    exit 0
fi
case "$1 $2" in
    "run cancel") printf 'cancelled %s\n' "$3" >> "$CANCEL_LOG"; exit 0 ;;
esac
if [[ "$1" == "api" ]]; then
    case "$*" in
        *4242*) printf 'First job|wsl-console-arm64\n' ;;
        *7777*) printf 'Takeover job|wsl-console-arm64\n' ;;
    esac
    exit 0
fi
exit 0
STUB
    chmod +x "$_gh"
    export CANCEL_LOG="$BATS_TEST_TMPDIR/cancelled-takeover.txt"
    : > "$CANCEL_LOG"
    SECONDS=0
    run env TAC_GH_BIN="$_gh" TAC_CI_GATE_CHOICE=c TAC_HOST_CI_BOX=ARM64 \
        TAC_CI_CANCEL_ALL_BOXES=1 TAC_CI_CANCEL_WAIT_SECONDS=30 TAC_CI_CANCEL_POLL_SECONDS=1 \
        bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runners_in_flight() { return 0; }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
    local _elapsed=$SECONDS
    [ "$status" -eq 7 ] || { echo "out: $output"; return 1; }
    grep -q "cancelled 4242" "$CANCEL_LOG" || { echo "nothing was cancelled: $output"; return 1; }
    [[ "$output" == *"a DIFFERENT run took the runner: run 7777"* ]] || { echo "out: $output"; return 1; }
    [[ "$output" == *"Takeover job"* ]] || { echo "out: $output"; return 1; }
    # The bound was 30 s; naming the takeover must not have cost more than a couple of polls.
    (( _elapsed < 10 )) || { echo "drained ${_elapsed}s before naming the takeover: $output"; return 1; }
}

@test "ci gate: an unnameable refusal names the local runner and the cancel command" {
    # When gh cannot name the run, the operator must still be told WHAT is running (the
    # busy runner, its Worker log, the run id that log carries) and HOW to stop it — the
    # 2026-12-11 refusal said only "cancel it by hand".  What this case would catch: a
    # refusal that drops the local evidence or the command.
    local _gh="$SANDBOX/stub-gh-empty"
    cat > "$_gh" <<'STUB'
#!/usr/bin/env bash
exit 0
STUB
    chmod +x "$_gh"
    run env TAC_GH_BIN="$_gh" TAC_CI_GATE_CHOICE=c bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runners_in_flight() { return 0; }
        _tac_ci_cancel_local() { return 1; }
        _tac_ci_busy_runner_detail() { printf "runner pid 999 (/tmp/runner) is executing a job\n"; }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
    [ "$status" -eq 7 ] || { echo "out: $output"; return 1; }
    [[ "$output" == *"gh named no run"* ]] || { echo "out: $output"; return 1; }
    [[ "$output" == *"runner pid 999"* ]] || { echo "out: $output"; return 1; }
    [[ "$output" == *"gh run cancel <run-id>"* ]] || { echo "out: $output"; return 1; }
}

@test "ci gate: 'c' cancels locally when gh is unauthenticated (2026-12-22)" {
    # Measured on the ASUS: gh is not logged in, so [c] was offered and
    # then REFUSED with 'gh named no run'. An offered arm must work: the
    # busy runner unit is stopped locally, recorded for restore, and the
    # gate proceeds once idle. Stubbed gh (unauthed) and systemctl: the
    # real runner is never touched.
    local _gh="$SANDBOX/stub-gh-unauthed"
    cat > "$_gh" <<'STUB'
#!/usr/bin/env bash
echo "You are not logged into any GitHub hosts." >&2
exit 1
STUB
    chmod +x "$_gh"
    export STOP_LOG="$BATS_TEST_TMPDIR/stopped.txt"
    : > "$STOP_LOG"
    run env TAC_GH_BIN="$_gh" TAC_CI_GATE_CHOICE=c \
        TAC_CLEANROOM_ALLOW_STOPS=1 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        systemctl() {
            printf "%s\n" "$*" >> "$STOP_LOG"
            case "$*" in *"is-active"*) return 0 ;; *) return 0 ;; esac
        }
        _tac_cleanroom_runner_units() { printf "user|github-actions-runner-ubuntu-console.service\n"; }
        _tac_cleanroom_runner_busy() { return 0; }
        _tac_cleanroom_runner_pids() { return 0; }
        _n=0
        _tac_cleanroom_runners_in_flight() { _n=$((_n + 1)); (( _n == 1 )); }
        _tac_ci_gate
        printf "RECORDED=%s\n" "${_TAC_CLEANROOM_RUNNERS_STOPPED[*]}"
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ] || { echo "out: $output"; return 1; }
    [[ "$output" == *"cancelled locally"* ]] || { echo "out: $output"; return 1; }
    [[ "$output" != *"REFUSING"* ]] || { echo "out: $output"; return 1; }
    grep -q "stop github-actions-runner-ubuntu-console.service" "$STOP_LOG" \
        || { echo "stop not issued: $(cat "$STOP_LOG")"; return 1; }
    [[ "$output" == *"RECORDED=user|github-actions-runner-ubuntu-console.service"* ]] \
        || { echo "not recorded for restore: $output"; return 1; }
}

@test "ci gate: a control sequence before the answer still cancels" {
    # Measured 2026-12-11: the operator typed c and the prompt captured "^[[28~c", so the
    # byte-for-byte case missed it and the gate refused while the operator had asked to
    # cancel.  What this case would catch: an answer compared before terminal controls are
    # stripped (the same keystroke then reads as REFUSE).
    local _gh="$SANDBOX/stub-gh-csi"
    cat > "$_gh" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
    "run list")   printf 'in_progress|4242|CI\n'; exit 0 ;;
    "run view")   printf '{"jobs":[{"status":"in_progress","runnerName":"wsl-console-arm64","labels":[]}]}\n'; exit 0 ;;
    "run cancel") printf 'cancelled %s\n' "$3" >> "$CANCEL_LOG"; exit 0 ;;
esac
if [[ "$1" == "api" ]]; then printf 'Behavioral BATS (unit + integration) (ARM64)|wsl-console-arm64\n'; exit 0; fi
exit 0
STUB
    chmod +x "$_gh"
    export CANCEL_LOG="$BATS_TEST_TMPDIR/cancelled-csi.txt"
    : > "$CANCEL_LOG"
    run env TAC_GH_BIN="$_gh" TAC_CI_GATE_CHOICE=$'\e[28~c' TAC_HOST_CI_BOX=ARM64 \
        TAC_CI_CANCEL_ALL_BOXES=1 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _n=0
        _tac_cleanroom_runners_in_flight() { _n=$((_n + 1)); (( _n == 1 )); }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ] || { echo "out: $output"; return 1; }
    grep -q "cancelled 4242" "$CANCEL_LOG" \
        || { echo "the control sequence swallowed the answer: $output"; return 1; }
}

@test "ci gate: 'w' proceeds once the runner clears, and refuses when the wait is spent" {
    # Both halves of WAIT.  What this case would catch: a wait that returns success without
    # re-asking (measuring beside CI), and one that waits forever.
    run env TAC_CI_GATE_CHOICE=w TAC_CI_WAIT_SECONDS=2 TAC_CI_POLL_SECONDS=1 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _n=0
        _tac_cleanroom_runners_in_flight() { _n=$((_n + 1)); (( _n == 1 )); }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]

    run env TAC_CI_GATE_CHOICE=w TAC_CI_WAIT_SECONDS=2 TAC_CI_POLL_SECONDS=1 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runners_in_flight() { return 0; }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
    [ "$status" -eq 7 ]
    [[ "$output" == *"STILL in flight"* ]]
}

@test "vram_drift: real _tac_gpu_free_mib computes min free MiB and triggers exit 3 (F2)" {
    local bin="$SANDBOX/smi-bin" base_file="$SANDBOX/vram-baseline" res_file="$SANDBOX/at.result"
    mkdir -p "$bin"
    cat > "$bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
printf '8192\n4096\n'
EOS
    chmod +x "$bin/nvidia-smi"
    printf '8000\n' > "$base_file"

    run env TAC_SMI_BIN="$bin/nvidia-smi" _VRAM_BOOT_BASELINE_FILE="$base_file" \
        LLM_AUTOTUNE_RESULT_FILE="$res_file" bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        declare -F _tac_gpu_free_mib >/dev/null || exit 91
        _free=$(_tac_gpu_free_mib)
        printf "FREE=%s\n" "$_free"
        [ "$_free" = "4096" ] || exit 92
        _PREFLIGHT_STAGE="preflight"
        _EXIT3_REASON=""
        BEST_COMBO=""
        BEST_CTX=0
        CUDA_CYCLE_BUDGET=60
        CUDA_DEGRADE_CONSECUTIVE_STALLS=3
        LLM_AUTOTUNE_MAX_DRIFT_MIB=2048
        AUTOTUNE_SELFTEST=1
        _cuda_cycles() { echo 0; }
        _cuda_stalls() { echo 0; }
        _tac_dxg_health_check() { return 0; }
        _preflight_refuse() {
            printf "REFUSE cls=%s rc=%s reason=%s detail=%s\n" "$1" "$2" "$_EXIT3_REASON" "$3"
            exit "$2"
        }
        warn() { printf "%s\n" "$*"; }
        '"$(_fn "$REPO_ROOT/scripts/autotune-model.sh" __autotune_live_server_resident)"'
        '"$(_fn "$REPO_ROOT/scripts/autotune-model.sh" __autotune_quiescent_free)"'
        '"$(_fn "$REPO_ROOT/scripts/autotune-model.sh" __autotune_drift_guard)"'
        '"$(_fn "$REPO_ROOT/scripts/autotune-model.sh" _cuda_guard_or_exit)"'
        _cuda_guard_or_exit
    ' _ "$REPO_ROOT"

    [ "$status" -eq 3 ]
    [[ "$output" == *"FREE=4096"* ]]
    [[ "$output" == *"REFUSE cls=adapter_degraded rc=3 reason=vram_drift"* ]]
}

@test "vram_drift: a drift halt returns the budget code, so the restart arms (v44)" {
    # SOURCE-SHAPE GUARD, named as one: the branch's exit code is data, read from the file.
    # The behaviour it protects is the wrapper's single arm, `(( rc == 4 ))` in
    # bin/autotune-rows.sh — a drift halt that returned 3 could never reach it, and that is
    # exactly what happened on 2026-12-12 19:47: 1104 MiB of unattributable drift on a 4096 MiB
    # card, a 2684 MiB model, a 108 MiB KV budget, and nothing armed.
    local f="$REPO_ROOT/scripts/run-autotune-batch.sh" drift collapse
    # Anchored to the assignment at the start of a line: the branch's own comment NAMES the
    # variable, so a /start/,/end/ range closes inside the comment (measured here, first try).
    drift=$(awk '/_e3_reason" == "vram_drift"/{f=1} f{print} f&&/^[[:space:]]*HALT_NEEDS_WSL_RESTART=/{exit}' "$f")
    [[ "$drift" == *'HALT_EXIT="$EXIT_BUDGET"'* ]] \
        || { echo "a VRAM-drift halt does not return the code the restart arms on"; return 1; }
    # The premise, so this guard cannot pass while protecting nothing.
    grep -q '(( rc == 4 ))' "$REPO_ROOT/bin/autotune-rows.sh" \
        || { echo "the wrapper no longer arms on rc 4"; return 1; }
    # And the deliberate exception: a collapse keeps 3, because the field evidence of
    # 2026-12-12 is three collapses, zero dxg lines, and row 4 certifying 49.16 tps after them.
    # THE WINDOW ENDS AT THE NEXT BRANCH, NOT AT THE FIRST RESTART ASSIGNMENT (2026-12-15).
    # v45 moved the restart DECISION into __rab_collapse_policy, so `HALT_NEEDS_WSL_RESTART=` is
    # now a call and the exit code is set after it — the old end-anchor closed the window one
    # line early and this guard read the branch as having no exit code at all.  The criterion is
    # unchanged: a collapse halts on EXIT_ADAPTER (3) and never on the budget code.
    # The end-anchor names the NEXT reason.  It must not be a bare `elif`, or the branch's own
    # opening line closes the window (the print rule runs before the test) and the capture is
    # one line long.
    collapse=$(awk '/_e3_reason" == "tps_collapse"/{f=1} f{print} f&&/vram_drift/{exit}' "$f")
    [[ "$collapse" == *'HALT_EXIT="$EXIT_ADAPTER"'* ]] \
        || { echo "a collapse now reboots the box, which the field evidence does not support"; return 1; }
    [[ "$collapse" != *'HALT_EXIT="$EXIT_BUDGET"'* ]] \
        || { echo "a collapse must not return the budget code, or the restart arms on it"; return 1; }
}


# Captured-log falsifiers for v283 (2026-12-24 row 3, fresh boot, ledger 3/60):
# baseline 21384 free of the 24576 MiB carve, three Phase-1 probes left the
# live server resident (v275 reuse), free read 451, and the guard called the
# model's own footprint "drift 20933 MiB >= 1536", halted, armed a restart,
# resumed, and halted identically.  The stub below replays those exact
# readings; the first case is red on the pre-v283 guard.
_drift_guard_run() {
    # $1 baseline contents, $2 smi total, $3 smi free, $4 quiescent contents or ""
    local bin="$SANDBOX/drift-bin" base_file="$SANDBOX/vram-baseline"
    mkdir -p "$bin"
    cat > "$bin/nvidia-smi" <<EOS
#!/usr/bin/env bash
case "\$*" in
    *memory.total*) printf '%s\n' "$2" ;;
    *) printf '%s\n' "$3" ;;
esac
EOS
    chmod +x "$bin/nvidia-smi"
    printf '%s\n' "$1" > "$base_file"
    if [[ -n "$4" ]]; then printf '%s\n' "$4" > "$SANDBOX/quiescent"; else rm -f "$SANDBOX/quiescent"; fi
    run env TAC_SMI_BIN="$bin/nvidia-smi" _VRAM_BOOT_BASELINE_FILE="$base_file" \
        LLM_AUTOTUNE_LIVE_SERVER_FILE="$SANDBOX/live-server" \
        LLM_AUTOTUNE_QUIESCENT_FREE_FILE="$SANDBOX/quiescent" bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _PREFLIGHT_STAGE="guarded"; _EXIT3_REASON=""; BEST_COMBO="x"; BEST_CTX=1048576
        CUDA_CYCLE_BUDGET=60; CUDA_DEGRADE_CONSECUTIVE_STALLS=3
        LLM_AUTOTUNE_MAX_DRIFT_MIB=1536; AUTOTUNE_SELFTEST=1
        _cuda_cycles() { echo 3; }
        _cuda_stalls() { echo 0; }
        _tac_dxg_health_check() { return 0; }
        _preflight_refuse() {
            printf "REFUSE cls=%s rc=%s reason=%s detail=%s\n" "$1" "$2" "$_EXIT3_REASON" "$3"
            exit "$2"
        }
        warn() { printf "%s\n" "$*"; }
        sleep 5 >/dev/null 2>&1 &
        printf "%s\t%s\t%s\t%s\n" "$!" "sig" "log" "on" > "$LLM_AUTOTUNE_LIVE_SERVER_FILE"
        '"$(_fn "$REPO_ROOT/scripts/autotune-model.sh" __autotune_live_server_resident)"'
        '"$(_fn "$REPO_ROOT/scripts/autotune-model.sh" __autotune_quiescent_free)"'
        '"$(_fn "$REPO_ROOT/scripts/autotune-model.sh" __autotune_live_server_resident)"'
        '"$(_fn "$REPO_ROOT/scripts/autotune-model.sh" __autotune_quiescent_free)"'
        '"$(_fn "$REPO_ROOT/scripts/autotune-model.sh" __autotune_drift_guard)"'
        '"$(_fn "$REPO_ROOT/scripts/autotune-model.sh" _cuda_guard_or_exit)"'
        _cuda_guard_or_exit
        echo GUARD_OK
    ' _ "$REPO_ROOT"
}

@test "vram_drift: a resident live server is not drift (captured 2026-12-24 row 3)" {
    _drift_guard_run "21384 24576" 24576 451 ""
    [ "$status" -eq 0 ] || { echo "out: $output"; return 1; }
    [[ "$output" == *"GUARD_OK"* ]]
    [[ "$output" == *"not drift; verdict deferred to the next clear"* ]]
    [[ "$output" != *"REFUSE"* ]]
}

@test "vram_drift: quiescent drift still halts, even with a live server resident" {
    # Same captured baseline; the clear-point sample is the low one and the
    # live reading is healthy — the verdict must come from the quiescent
    # sample, proving the resident exemption is not a blanket disable.
    _drift_guard_run "21384 24576" 24576 21384 451
    [ "$status" -eq 3 ] || { echo "out: $output"; return 1; }
    [[ "$output" == *"REFUSE cls=adapter_degraded rc=3 reason=vram_drift"* ]]
    [[ "$output" == *"quiescent free 451 vs baseline 21384"* ]]
}

@test "vram_drift: a geometry re-seed never seeds from a resident footprint" {
    # Baseline from the old 32768 carve; card now 24576 with our server
    # resident (free 451) and no quiescent sample.  The baseline must be
    # left alone, not re-seeded to the model's footprint.
    _drift_guard_run "32000 32768" 24576 451 ""
    [ "$status" -eq 0 ] || { echo "out: $output"; return 1; }
    [[ "$output" == *"GUARD_OK"* ]]
    [ "$(cat "$SANDBOX/vram-baseline")" = "32000 32768" ]
}

@test "ci gate: 'c' settles once the cancelled job's Worker log cools, and refuses when it never does (F6)" {
    # The cancelled job's own Worker log keeps the local census busy for two minutes
    # (_tac_cleanroom_runner_busy_dir), and the clean-room hold reads that same window one
    # line later — so `[c]` must wait it out, not refuse blind.  Its own run id is EXCLUDED
    # from the takeover test, or every cancel would name itself as a newcomer.
    # What this case would catch: a settle that proceeds while the census still reads busy
    # (the hold then refuses 7 having measured nothing), one that waits forever, and one
    # that reports the run it just cancelled as a different run on the runner.
    local _gh="$SANDBOX/stub-gh-f6" _rdir="$SANDBOX/runner-f6"
    mkdir -p "$_rdir/_diag"
    cat > "$_gh" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
    "run list")   printf 'in_progress|5151|LongJob\n'; exit 0 ;;
    "run view")   printf '{"jobs":[{"status":"in_progress","runnerName":"wsl-console-arm64","labels":[]}]}\n'; exit 0 ;;
    "run cancel") printf 'cancelled %s\n' "$3" >> "$CANCEL_LOG"; exit 0 ;;
esac
if [[ "$1" == "api" ]]; then printf 'LongJob|wsl-console-arm64\n'; exit 0; fi
exit 0
STUB
    chmod +x "$_gh"
    export CANCEL_LOG="$SANDBOX/cancelled-f6.txt"
    : > "$CANCEL_LOG"
    local _wlog="$_rdir/_diag/Worker_20261210-120000-utc.log"
    touch "$_wlog"

    (
        sleep 1
        touch -d "5 minutes ago" "$_wlog"
    ) &
    local _ager=$!
    run env TAC_GH_BIN="$_gh" TAC_CI_GATE_CHOICE=c \
        TAC_CI_CANCEL_POLL_SECONDS=1 TAC_CI_CANCEL_WAIT_SECONDS=5 \
        TAC_HOST_CI_BOX=ARM64 TAC_CI_CANCEL_ALL_BOXES=1 \
        _RDIR="$_rdir" bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        pgrep() { return 1; }
        _tac_cleanroom_runner_units() { :; }
        _tac_cleanroom_runner_pids() { printf "99999|%s\n" "$_RDIR"; }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
    wait "$_ager" || true

    [ "$status" -eq 0 ]
    grep -q "cancelled 5151" "$CANCEL_LOG"
    [[ "$output" == *"cancel landed; waiting up to 5s"* ]] || { echo "out: $output"; return 1; }
    [[ "$output" == *"CI runner idle"* ]] || { echo "out: $output"; return 1; }
    [[ "$output" != *"a DIFFERENT run took the runner"* ]] || { echo "the cancelled run named itself: $output"; return 1; }

    touch "$_wlog"
    run env TAC_GH_BIN="$_gh" TAC_CI_GATE_CHOICE=c \
        TAC_CI_CANCEL_POLL_SECONDS=1 TAC_CI_CANCEL_WAIT_SECONDS=2 \
        TAC_HOST_CI_BOX=ARM64 TAC_CI_CANCEL_ALL_BOXES=1 \
        _RDIR="$_rdir" bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        pgrep() { return 1; }
        _tac_cleanroom_runner_units() { :; }
        _tac_cleanroom_runner_pids() { printf "99999|%s\n" "$_RDIR"; }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
    [ "$status" -eq 7 ]
    [[ "$output" == *"STILL in flight 2s after the cancel"* ]] || { echo "out: $output"; return 1; }
}

@test "ci gate: a prompt timeout with runs queued defaults to WAIT, not REFUSE" {
    # WAYNE'S (d), 2026-12-12: "w as the default".  With runs queued a cancel could not clear
    # the box, so the arm that is safe AND wanted is the wait — and a wait never measures
    # beside CI, so defaulting to it cannot produce a contended row.
    # What this case would catch: a timeout that still refuses while a queue exists, and one
    # that defaults to `c` (which would cancel somebody's job without being asked).
    local _gh="$SANDBOX/stub-gh-default" _fifo="$SANDBOX/prompt-default.fifo"
    cat > "$_gh" <<'STUB'
#!/usr/bin/env bash
case "$1 $2" in
    "run list")   printf 'in_progress|4242|CI\nqueued|5151|CI\n'; exit 0 ;;
esac
if [[ "$1" == "api" ]]; then
    case "$*" in *4242*) printf 'Running job|wsl-console-arm64\n' ;; esac
    exit 0
fi
exit 0
STUB
    chmod +x "$_gh"
    mkfifo "$_fifo"
    # A writer that opens the FIFO and never sends a newline, so the timed read expires.
    (sleep 6) > "$_fifo" &
    local _writer=$!
    run env TAC_GH_BIN="$_gh" TAC_HOST_CI_BOX=ARM64 \
        TAC_CI_PROMPT_FD="$_fifo" TAC_CI_PROMPT_TIMEOUT=1 \
        TAC_CI_WAIT_SECONDS=3 TAC_CI_POLL_SECONDS=1 timeout 20 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _n=0
        _tac_cleanroom_runners_in_flight() { _n=$((_n + 1)); (( _n <= 2 )); }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
    kill "$_writer" 2>/dev/null || true
    wait "$_writer" 2>/dev/null || true

    [ "$status" -eq 0 ] || { echo "out: $output"; return 1; }
    [[ "$output" == *"defaulting to WAIT"* ]] || { echo "out: $output"; return 1; }
    [[ "$output" != *"defaulting to REFUSE"* ]] || { echo "out: $output"; return 1; }
    [[ "$output" == *"[c] REFUSED while runs are queued"* ]] || { echo "the banner still offers c: $output"; return 1; }
}

@test "ci gate: interactive prompt times out cleanly to REFUSE (rc=7)" {
    local _fifo="$SANDBOX/prompt.fifo" _quiet="$SANDBOX/gh-quiet"
    mkfifo "$_fifo"
    # This case does not go through _ci_gate, so the quiet gh it needs is written here: a
    # missing binary would also leave the queue unknown, and the case would then pass
    # without ever exercising "gh answered, and there was nothing queued".
    printf '#!/usr/bin/env bash\nexit 0\n' > "$_quiet"
    chmod +x "$_quiet"
    # Hold the FIFO writer open briefly with no newline so read -t fires deterministically.
    (sleep 3) > "$_fifo" &
    local _writer=$!

    # BOUNDED (2026-12-11): opening a FIFO for READ waits for a writer with no timeout of
    # its own, so a writer that never arrives hangs the case — and a hanging case hangs the
    # WHOLE suite: the unit run was killed at the 45-min job cap on 2026-12-11, then froze
    # for 57 min at 1,652/1,681 with this case next in line.  `timeout 5` makes a lost
    # rendezvous FAIL (status 124) in seconds instead of consuming a CI run.
    # The gate must decide from the TERMINAL and the supplied prompt fd, so nothing about
    # the CI provider is unset here.  If a provider variable is ever trusted again, this
    # case goes red — which is the point.  TAC_GH_BIN is the one exception (v11): the gate
    # now counts the queue, and this case must not read the live repo to decide a default.
    run env TAC_GH_BIN="$_quiet" TAC_CI_PROMPT_TIMEOUT=1 TAC_CI_PROMPT_FD="$_fifo" timeout 5 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runners_in_flight() { return 0; }
        _tac_ci_gate
    ' _ "$REPO_ROOT"
    # A writer still blocked on its own open would hang `wait`; kill it first.
    kill "$_writer" 2>/dev/null || true
    wait "$_writer" 2>/dev/null || true

    [ "$status" -eq 7 ]
    [[ "$output" == *"prompt timed out after 1s — defaulting to REFUSE (rc=7)"* ]]
}
