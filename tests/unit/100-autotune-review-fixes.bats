#!/usr/bin/env bats
# ==============================================================================
# Unit Tests — 2026-11-23 Autotune Review Fixes (Cards 1-8)
# ==============================================================================
# Exercises every behavioral fix from the 8 workboard cards created 2026-11-23:
#   Card 1: Loaded clock sampling, spread gate, verdict reasons, slow+indicative
#   Card 2: Float accept_len, draft-dflash save/TTFT/n_max=5, shared-memory draft GPU placement
#   Card 3: GPU-only hard rule on shared-memory hosts
#   Card 4: Exit-3 halt classification, NGL=999 skip on shared memory, mid-loop guards
#   Card 5: NVFP4 __quant_label, non-*moe* MoE arch detection, batch draft-head filter
#   Card 6: __llm_llama_build_id stderr capture, gpu_carve=VRAM_TOTAL, mmap/fa persistence
#   Card 7: Pre-flight 12-char boot_id truncation, below-floor ngram skip
#   Card 8: TAC_TEST_TMPDIR guards on reaper and stand-down
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    SANDBOX="$(mktemp -d)"
    export SANDBOX
    export TAC_TEST_TMPDIR="$SANDBOX"
}

teardown() {
    rm -rf "$SANDBOX"
}

# Build a sandboxed scripts/ tree where run-autotune-batch.sh can run hermetically.
_setup_batch_sandbox() {
    local root="$1" reg="$2"
    mkdir -p "$root/scripts" "$root/bin" "$root/home/models/active" "$SANDBOX/.llm" "$SANDBOX/tac"
    cp "$REPO_ROOT/scripts/run-autotune-batch.sh" "$root/scripts/"
    cp "$REPO_ROOT/bin/_tac-bin-lib.sh" "$root/bin/"
    cp "$REPO_ROOT/bin/_tac-lib-"*.sh "$root/bin/"
    cat > "$root/scripts/01-constants.sh" <<EOF
export LLM_REGISTRY="$reg"
export LLM_DRAFT_ARCHS="dflash eagle3"
export LLM_STATE_DIR="$SANDBOX/.llm"
export TAC_STATE_DIR="$SANDBOX/tac"
EOF
    cat > "$root/env.sh" <<EOF
export TAC_LOAD_DEGRADED=0
export LLM_REGISTRY="$reg"
export LLM_DRAFT_ARCHS="dflash eagle3"
export LLM_STATE_DIR="$SANDBOX/.llm"
export TAC_STATE_DIR="$SANDBOX/tac"
# Bound the probe's own timeout too: without this each read is capped at 10s, so a stub
# that wedges costs more than the poll window it was meant to remove.
export TAC_SMI_TIMEOUT=2
__llm_gpu_foreign_owner() { return 1; }
__llm_kill_cuda_llama_servers() { :; }
_tac_dxg_health_check() { return 0; }
_tac_gpu_free_mib() { echo 80000; }
EOF
    # drain_vram breaks only on a STRICT drop, so a constant reading makes it burn all 15
    # one-second polls -- and it runs once before the loop AND once per row, which is why
    # cards 4/5 cost 30.7s/30.9s (two drains) and case 11 cost 107.4s (eight). Report a
    # lower figure on every call so the first poll breaks on iteration 1.
    cat > "$SANDBOX/nvidia-smi" <<EOF
#!/usr/bin/env bash
_n_file="$SANDBOX/smi-calls"
_n=\$(cat "\$_n_file" 2>/dev/null) || _n=0
# Decrement by ONE, never by a step: the reading must stay a positive integer for the
# batch's ^[0-9]+\$ test, and a negative figure would read as "no VRAM reading" and force
# the full drain window this stub exists to avoid. One is also still a strict drop.
printf '%s\n' "\$(( 20000 - _n ))"
printf '%s\n' "\$(( _n + 1 ))" > "\$_n_file"
EOF
    chmod +x "$SANDBOX/nvidia-smi"
    # Prove the stub wins the lookup the batch will make. A PATH stub has lost to a live
    # tool on this box before; if that happened here the suite would poll the real card
    # and pay the wait it exists to remove.
    if [[ "$(PATH="$SANDBOX:$PATH" command -v nvidia-smi)" != "$SANDBOX/nvidia-smi" ]]; then
        echo "STUB NOT RESOLVED: nvidia-smi resolves to $(PATH="$SANDBOX:$PATH" command -v nvidia-smi), not $SANDBOX/nvidia-smi" >&2
        return 1
    fi
}

@test "card1: __autotune_clock_state_from_samples evaluates loaded samples accurately" {
    local fn="$SANDBOX/clock.sh"
    {
        echo 'AUTOTUNE_PLATEAU_TOL_PCT=10'
        echo 'AUTOTUNE_CLOCK_FLOOR_PCT=60'
        sed -n '/^__autotune_clock_state_from_samples()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        sed -n '/^__autotune_clock_verdict()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
    } > "$fn"
    # shellcheck source=/dev/null
    source "$fn"

    printf '2400,3003,62\n2450,3003,63\n2420,3003,64\n2410,3003,64\n' > "$SANDBOX/ok.csv"
    run __autotune_clock_state_from_samples "$SANDBOX/ok.csv"
    [ "$status" -eq 0 ]
    [[ "$output" == 0,80,63,* ]]
    [ "$(__autotune_clock_verdict 0 80)" = "ok" ]

    printf '650,3003,45\n655,3003,45\n652,3003,46\n656,3003,46\n' > "$SANDBOX/floor.csv"
    run __autotune_clock_state_from_samples "$SANDBOX/floor.csv"
    [ "$status" -eq 0 ]
    [[ "$output" == 0,21,* ]]
    [ "$(__autotune_clock_verdict 0 21)" = "floor" ]

    printf '2700,3003,70\n2650,3003,72\n2250,3003,74\n2200,3003,75\n' > "$SANDBOX/trend.csv"
    run __autotune_clock_state_from_samples "$SANDBOX/trend.csv"
    [ "$status" -eq 0 ]
    local drift="${output%%,*}"
    (( drift > 10 ))
    [ "$(__autotune_clock_verdict "$drift" 81)" = "trend" ]
}

@test "card1: slow+indicative rows remain eligible in --all-but-done while slow+certified are skipped" {
    # Profile resets LLM_REGISTRY to $HOME/models/active/models.conf on this box.
    mkdir -p "$SANDBOX/home/models/active"
    local reg="$SANDBOX/home/models/active/models.conf"
    # Col 19 = slow, Col 45 = certified vs indicative (exact 50 columns).  The blank
    # between gpu_layers (7) and ctx (9) is gguf_ctx (8): the model file's own window.
    {
        printf '1|Slow Certified|slow-cert.gguf|27G|Q6_K/q8_0/q8_0|qwen2|999||8192|10|1024|256|1|1024|native|auto|on|8.4|slow|no|no'
        printf '||||||||||||||||||||||||certified|||||\n'
        printf '2|Slow Indicative|slow-ind.gguf|20G|Q4_K_M/q8_0/q8_0|qwen2|999||8192|10|1024|256|1|1024|native|auto|on|3.8|slow|no|no'
        printf '||||||||||||||||||||||||indicative|||||\n'
    } > "$reg"
    [ "$(awk -F'|' 'NR==1{print $19"|"$45}' "$reg")" = "slow|certified" ]
    [ "$(awk -F'|' 'NR==2{print $19"|"$45}' "$reg")" = "slow|indicative" ]

    local ledger="$SANDBOX/ledger"
    printf '60\n' > "$ledger"
    cat > "$SANDBOX/bin-noop" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
    chmod +x "$SANDBOX/bin-noop"
    run env HOME="$SANDBOX/home" HEAVY_JOB_HELD=1 \
        LLM_REGISTRY="$reg" \
        LLM_STATE_DIR="$SANDBOX/.llm" TAC_STATE_DIR="$SANDBOX/tac" \
        CUDA_CYCLE_FILE="$ledger" \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$SANDBOX/suspend" \
        TAC_RESUME_RESTART_TOOL="$SANDBOX/bin-noop" AUTOTUNE_AUTO_RESTART=0 \
        bash "$REPO_ROOT/bin/autotune-rows.sh" --force-live-fleet --all-but-done 2>&1
    [[ "$output" == *"slow-ind.gguf"* ]]
    [[ "$output" != *"slow-cert.gguf"* ]]
}

@test "card2: __spec_launch_flags keeps draft on GPU under shared memory and CPU on discrete card" {
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        TAC_HOST_PROFILE_SHARED_MEMORY=1 row_spec_type=draft-dflash \
            row_spec_draft_model=/models/d.gguf __spec_launch_flags
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"--spec-draft-ngl"* ]] && [[ "$output" == *"999"* ]]
    [[ "$output" != *"--spec-draft-device"* ]]

    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        TAC_HOST_PROFILE_SHARED_MEMORY=0 row_spec_type=draft-dflash \
            row_spec_draft_model=/models/d.gguf __spec_launch_flags
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"--spec-draft-device"* ]] && [[ "$output" == *"none"* ]]
}

@test "card2: autotune-model persists dflash fields, sweeps n_max=5, and probes dflash TTFT" {
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *'DFLASH_N_MAX_LIST=${LLM_AUTOTUNE_DFLASH_N_MAX_LIST:-"4 5 8 15 16"}'* ]]
    [[ "$src" == *'elif [[ ( "$_sb_type" == draft-dflash* || "$_sb_type" == "draft-lilicorr" )'* ]]
    [[ "$src" == *'elif [[ "$_sb_type" == draft-dflash* ]]; then
            _sb_list="$DFLASH_N_MAX_LIST"'* ]]
    [[ "$src" == *'elif [[ "$_sb_type" == draft-dflash* ]]; then
                        if [[ -n "${DFLASH_DRAFT_PATH:-}" ]]; then'* ]]
    [[ "$src" == *'elif [[ "${WIN_SPEC_TYPE:-}" == draft-dflash*'* ]]
}

@test "card3: __model_use_fit_verdict enforces GPU-only on shared=1 while keeping cpu-moe on shared=0" {
    awk '/^function __model_use_fit_verdict/,/^}/' "$REPO_ROOT/scripts/11e-llm-model.sh" > "$SANDBOX/v.sh"
    run bash -c 'source "$1"; __model_use_fit_verdict 75000 89 89 "nemotron_h_moe" 98304 60000 1' _ "$SANDBOX/v.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == refuse:* ]]
    [[ "$output" == *"GPU-only"* ]]

    run bash -c 'source "$1"; __model_use_fit_verdict 40000 36 36 "gpt-oss" 24576 60000 0' _ "$SANDBOX/v.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "cpu-moe" ]
}

@test "card4: batch classifies exit-3 halt reasons distinctly" {
    local root="$SANDBOX/tree"
    _setup_batch_sandbox "$root" "$SANDBOX/missing.conf"
    cat > "$root/scripts/autotune-model.sh" <<'EOF'
#!/usr/bin/env bash
printf 'exit3_reason=%s\ndetail=%s\n' "$FAKE_E3_REASON" "$FAKE_E3_DETAIL" > "$LLM_AUTOTUNE_RESULT_FILE"
exit 3
EOF
    chmod +x "$root/scripts/autotune-model.sh"
    printf '0\n' > "$SANDBOX/cycles"

    # Case A: readiness_stall must NOT set HALT_NEEDS_WSL_RESTART=1 / say "wsl --shutdown"
    run env PATH="$SANDBOX:$PATH" HEAVY_JOB_HELD=1 \
        FAKE_E3_REASON="readiness_stall" \
        FAKE_E3_DETAIL="2 consecutive launches stalled" \
        CUDA_CYCLE_FILE="$SANDBOX/cycles" CUDA_CYCLE_BUDGET=60 \
        LLM_REGISTRY="$SANDBOX/missing.conf" \
        TAC_HOST_PRIMARY_LANE="llama-cuda-test.service" \
        bash "$root/scripts/run-autotune-batch.sh" stub.gguf
    [ "$status" -eq 3 ]
    [[ "$output" == *"readiness stall"* ]]
    [[ "$output" != *"wsl --shutdown"* ]]

    # Case B: cycle_budget exits 4 with reboot guidance
    run env PATH="$SANDBOX:$PATH" HEAVY_JOB_HELD=1 \
        FAKE_E3_REASON="cycle_budget" \
        FAKE_E3_DETAIL="60 >= 60" \
        CUDA_CYCLE_FILE="$SANDBOX/cycles" CUDA_CYCLE_BUDGET=60 \
        LLM_REGISTRY="$SANDBOX/missing.conf" \
        TAC_HOST_PRIMARY_LANE="llama-cuda-test.service" \
        bash "$root/scripts/run-autotune-batch.sh" stub.gguf
    [ "$status" -eq 4 ]
    [[ "$output" == *"cycle budget spent"* ]]
}

@test "card4b: a row that cannot finish is refused before it spends the remainder" {
    # Measured 2026-12-16 14:03, `model autotune 4`: the batch started at ledger 56 of 60 —
    # four cycles against a row that costs 13-18 — spent them on preflight, two Phase-1 probes
    # and two beam combos, then halted with nothing certified.  Catches: the batch asking only
    # "is the budget spent" and never "can this row finish", which turns the last few cycles
    # into no data at all.
    local root="$SANDBOX/tree"
    _setup_batch_sandbox "$root" "$SANDBOX/missing.conf"
    # A stub that records being called: the refusal must happen BEFORE any row work.
    cat > "$root/scripts/autotune-model.sh" <<EOF
#!/usr/bin/env bash
: > "$SANDBOX/row_ran"
exit 0
EOF
    chmod +x "$root/scripts/autotune-model.sh"
    printf '56\n' > "$SANDBOX/cycles"

    run env PATH="$SANDBOX:$PATH" HEAVY_JOB_HELD=1 \
        CUDA_CYCLE_FILE="$SANDBOX/cycles" CUDA_CYCLE_BUDGET=60 \
        LLM_REGISTRY="$SANDBOX/missing.conf" \
        TAC_HOST_PRIMARY_LANE="llama-cuda-test.service" \
        bash "$root/scripts/run-autotune-batch.sh" stub.gguf
    [ "$status" -eq 4 ]
    [[ "$output" == *"only 4 cycle(s) left of 60"* ]]
    [[ "$output" == *"not starting model #"* ]]
    [ ! -e "$SANDBOX/row_ran" ] || { echo "the row ran despite a short budget"; return 1; }

    # The override: a zero disables the check, and then the same tree proceeds to spawn.
    run env PATH="$SANDBOX:$PATH" HEAVY_JOB_HELD=1 \
        CUDA_CYCLE_FILE="$SANDBOX/cycles" CUDA_CYCLE_BUDGET=60 \
        AUTOTUNE_ROW_CYCLES_MIN=0 \
        LLM_REGISTRY="$SANDBOX/missing.conf" \
        TAC_HOST_PRIMARY_LANE="llama-cuda-test.service" \
        bash "$root/scripts/run-autotune-batch.sh" stub.gguf
    [ -e "$SANDBOX/row_ran" ] || { echo "AUTOTUNE_ROW_CYCLES_MIN=0 must not refuse"; return 1; }
}

@test "card5: NVFP4 quant label, non-*moe* MoE detection, and batch draft filter" {
    # shellcheck source=/dev/null
    source "$REPO_ROOT/scripts/01-constants.sh"
    # shellcheck source=/dev/null
    source "$REPO_ROOT/scripts/11d-llm-gpu.sh"

    [ "$(__quant_label 39 "model.gguf")" = "NVFP4" ]
    [ "$(__quant_label 0 "Qwen3.5-NVFP4.gguf")" = "NVFP4" ]
    [ "$(__quant_label 38 "model.gguf")" = "MXFP4" ]

    __llm_arch_is_moe "gpt-oss"
    __llm_arch_is_moe "flint"
    __llm_arch_is_moe "inkling2"
    ! __llm_arch_is_moe "llama"
    ! __llm_arch_is_moe "qwen35"

    local reg="$SANDBOX/models.conf"
    cat > "$reg" <<'EOF'
1|Chat|chat.gguf|5G|Q4_K_M/q8_0/q8_0|qwen35|999|8192|10|1024|256|1|1024|native|auto|on|0|no|no|no
2|Draft|draft.gguf|1G|unknown/q8_0/q8_0|dflash|999|8192|10|1024|256|1|1024|native|auto|on|0|no|no|no
EOF
    local root="$SANDBOX/batch2"
    _setup_batch_sandbox "$root" "$reg"
    cat > "$root/scripts/autotune-model.sh" <<'EOF'
#!/usr/bin/env bash
echo "RAN:$1"
exit 0
EOF
    chmod +x "$root/scripts/autotune-model.sh"
    printf '0\n' > "$SANDBOX/cycles2"
    run env PATH="$SANDBOX:$PATH" HEAVY_JOB_HELD=1 \
        LLM_REGISTRY="$reg" CUDA_CYCLE_FILE="$SANDBOX/cycles2" \
        TAC_HOST_PRIMARY_LANE="llama-cuda-test.service" \
        bash "$root/scripts/run-autotune-batch.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"RAN:chat.gguf"* ]]
    [[ "$output" != *"RAN:draft.gguf"* ]]
}

@test "card6: __llm_llama_build_id reads stderr version and profile_save persists mmap and flash_attn" {
    # shellcheck source=/dev/null
    source "$REPO_ROOT/scripts/01-constants.sh"
    # shellcheck source=/dev/null
    source "$REPO_ROOT/scripts/11a-llm-registry.sh"
    # shellcheck source=/dev/null
    source "$REPO_ROOT/scripts/11b-llm-autotune.sh"

    local bin="$SANDBOX/llama-server"
    cat > "$bin" <<'EOF'
#!/usr/bin/env bash
echo "load_backend: CUDA0" >&2
echo "version: 1.0.0-dev (build 667, commit 239242322)" >&2
EOF
    chmod +x "$bin"
    [ "$(__llm_llama_build_id "$bin")" = "1.0.0-dev (build 667, commit 239242322)" ]

    export LLM_REGISTRY="$SANDBOX/reg.conf"
    {
        printf '%s\n' "$LLM_REGISTRY_HEADER"
        printf '%s\n' '1|M|m.gguf|1G|Q4_K_M/q8_0/q8_0|llama|999|4096|10|1024|256|1|256|native|auto|on|0|no|no|no'
    } > "$LLM_REGISTRY"
    __llm_autotune_profile_save "1" "native" "4096" "1024" "256" "1" "256" "20.5" \
        "" "" "" "" "" "" "" "Q4_K_M/q8_0/q8_0" "999" \
        "" "" "" "" "" "" "chat" "" "" "" "" "" "" "" "" "8192" "10" "off" "off"
    local row; row=$(grep '^1|' "$LLM_REGISTRY")
    [ "$(echo "$row" | cut -d'|' -f16)" = "off" ]
    [ "$(echo "$row" | cut -d'|' -f17)" = "off" ]
    [ "$(echo "$row" | cut -d'|' -f49)" = "8192" ]
}

@test "card7: autotune-rows pre-flight uses 12-char boot_id matching batch ledger name" {
    grep -q 'cut -c1-12' "$REPO_ROOT/bin/autotune-rows.sh"
}

@test "card8: __llm_kill_cuda_llama_servers and __llm_stand_down_cuda_lanes refuse under TAC_TEST_TMPDIR" {
    # shellcheck source=/dev/null
    source "$REPO_ROOT/scripts/01-constants.sh"
    # shellcheck source=/dev/null
    source "$REPO_ROOT/scripts/11d-llm-gpu.sh"

    # PIN the foreign-owner probe to "no because I own it", so this case asks a question
    # about the CODE.  It reads the live GPU lock, and with a lock held on the box the
    # stand-down correctly refuses for that reason first and never reaches the test-env
    # branch — measured 2026-11-27, the case then failed on a box whose only difference was
    # a live lock.  The lock path has its own cases in 12-gpu-exclusivity.bats; pinning here
    # is the same rule as pinning a keep-list in a census case.
    __llm_gpu_foreign_owner() { return 1; }

    AUTOTUNE_SELFTEST=0 TAC_TEST_TMPDIR="$SANDBOX" run __llm_kill_cuda_llama_servers
    [ "$status" -eq 0 ]
    [[ "$output" == *"test environment"* ]]

    AUTOTUNE_SELFTEST=0 TAC_TEST_TMPDIR="$SANDBOX" run __llm_stand_down_cuda_lanes
    [ "$status" -eq 0 ]
    [[ "$output" == *"test environment"* ]]
}

@test "batch: consecutive loader_vintage failures do not trip CONSECUTIVE_FAILURES halt" {
    local root="$SANDBOX/tree_lv"
    _setup_batch_sandbox "$root" "$SANDBOX/missing.conf"
    cat > "$root/scripts/autotune-model.sh" <<'EOF'
#!/usr/bin/env bash
case "$1" in
    lv1.gguf|lv2.gguf)
        printf 'classification=loader_vintage\n' > "$LLM_AUTOTUNE_RESULT_FILE"
        exit 1 ;;
    ok.gguf)
        echo "OK:$1"
        exit 0 ;;
    sys1.gguf|sys2.gguf)
        printf 'classification=unclassified\n' > "$LLM_AUTOTUNE_RESULT_FILE"
        exit 1 ;;
esac
EOF
    chmod +x "$root/scripts/autotune-model.sh"
    printf '0\n' > "$SANDBOX/cycles_lv"

    # Two consecutive loader_vintage rows must NOT halt; row 3 (ok.gguf) must run and batch exits 1 for FAILED_ROWS.
    run env PATH="$SANDBOX:$PATH" HEAVY_JOB_HELD=1 \
        CUDA_CYCLE_FILE="$SANDBOX/cycles_lv" CUDA_CYCLE_BUDGET=60 \
        LLM_REGISTRY="$SANDBOX/missing.conf" \
        TAC_HOST_PRIMARY_LANE="llama-cuda-test.service" \
        bash "$root/scripts/run-autotune-batch.sh" lv1.gguf lv2.gguf ok.gguf
    [ "$status" -eq 1 ]
    [[ "$output" == *"per-model, continuing"* ]]
    [[ "$output" == *"OK:ok.gguf"* ]]
    # v40 of the batch names the meas_state mix after the count (re-measured 2026-12-03):
    # "1/3 tuned (0 certified, 0 indicative, 1 unverified), 2 failed" — the stub writes no
    # registry row, so the tuned row is UNVERIFIED rather than assumed certified.
    [[ "$output" == *"finished: 1/3 tuned ("* ]]
    [[ "$output" == *", 2 failed"* ]]
    [[ "$output" != *"HALTED:"* ]]
    [[ "$output" == *"FAILED"* ]] && [[ "$output" == *"lv1.gguf"* ]] && [[ "$output" == *"lv2.gguf"* ]]

    # Two consecutive systemic failures still halt as designed.
    run env PATH="$SANDBOX:$PATH" HEAVY_JOB_HELD=1 \
        CUDA_CYCLE_FILE="$SANDBOX/cycles_lv" CUDA_CYCLE_BUDGET=60 \
        LLM_REGISTRY="$SANDBOX/missing.conf" \
        TAC_HOST_PRIMARY_LANE="llama-cuda-test.service" \
        bash "$root/scripts/run-autotune-batch.sh" sys1.gguf sys2.gguf ok.gguf
    [ "$status" -eq 1 ]
    [[ "$output" == *"2 consecutive row failures"* ]]
    [[ "$output" != *"OK:ok.gguf"* ]]
}

@test "autotune: unknown quant prefix refreshes via __quant_label and spread logs samples" {
    # shellcheck source=/dev/null
    source "$REPO_ROOT/scripts/01-constants.sh"
    # shellcheck source=/dev/null
    source "$REPO_ROOT/scripts/11d-llm-gpu.sh"

    local _qc="unknown/q8_0/q8_0" _gguf_ftype="39" MODEL_FILE="flint-nvfp4.gguf"
    local WIN_KVK="q8_0" WIN_KVV="q8_0" KV_QUANT_SAVE="" _quant_prefix="${_qc%%/*}"
    if [[ -z "$_quant_prefix" || "$_quant_prefix" == "unknown" ]] && declare -f __quant_label >/dev/null 2>&1; then
        local _q_derived
        _q_derived=$(__quant_label "${_gguf_ftype:-}" "$MODEL_FILE")
        [[ -n "$_q_derived" && "$_q_derived" != "unknown" ]] && _quant_prefix="$_q_derived"
    fi
    [[ -n "$_quant_prefix" ]] && KV_QUANT_SAVE="${_quant_prefix}/${WIN_KVK}/${WIN_KVV}"
    [ "$KV_QUANT_SAVE" = "NVFP4/q8_0/q8_0" ]

    grep -q '/tmp/at-spread-vals-\$\$' "$REPO_ROOT/scripts/autotune-model.sh"
    grep -q 'echo "    samples:' "$REPO_ROOT/scripts/autotune-model.sh"
}

@test "autotune: winning spec-decode promotes BEST_TPS and applies WIN_SPEC across post probes" {
    local fn="$SANDBOX/spec_helpers.sh"
    {
        sed -n '/^_apply_win_spec()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        sed -n '/^_clear_bench_spec()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
    } > "$fn"
    # shellcheck source=/dev/null
    source "$fn"

    WIN_SPEC_TYPE="draft-mtp"
    WIN_SPEC_N_MAX="4"
    WIN_SPEC_DRAFT_PATH="/models/mtp.gguf"
    WIN_SPEC_NGL="999"
    _apply_win_spec
    [ "$BENCH_SPEC_TYPE" = "draft-mtp" ]
    [ "$BENCH_SPEC_N_MAX" = "4" ]
    [ "$BENCH_SPEC_DRAFT_MODEL" = "/models/mtp.gguf" ]
    [ "$BENCH_SPEC_NGL" = "999" ]

    _clear_bench_spec
    [ "$BENCH_SPEC_TYPE" = "off" ]
    [ -z "$BENCH_SPEC_N_MAX" ]
    [ -z "$BENCH_SPEC_DRAFT_MODEL" ]
    [ -z "$BENCH_SPEC_NGL" ]

    # The contract is ORDERING, not adjacency text: WIN_SPEC must be applied before each
    # post-probe loop, and BEST_TPS must be promoted from the recheck arm that confirmed the
    # win.  These were string matches on exact indentation; v174 rewrote the promotion to
    # come from the in-window recheck, and the text form then failed on a change that kept
    # the contract (measured: CI case 1503, run 47208101008).  Compare line numbers instead,
    # so a re-indent or a renamed local cannot turn a true invariant into a false red.
    local src apply_line th_line p2_line
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    apply_line=$(grep -n '^[[:space:]]*_apply_win_spec$' <<< "$src" | head -1 | cut -d: -f1)
    th_line=$(grep -n 'for _th_cand in' <<< "$src" | head -1 | cut -d: -f1)
    p2_line=$(grep -n '^[[:space:]]*_apply_win_spec$' <<< "$src" | tail -1 | cut -d: -f1)
    [ -n "$apply_line" ] && [ -n "$th_line" ] || { echo "the win-spec apply or the thread loop is gone"; return 1; }
    (( apply_line < th_line )) || { echo "WIN_SPEC is not applied before the threads probe (apply=$apply_line th=$th_line)"; return 1; }
    (( p2_line > th_line )) || { echo "the p2 re-measure does not follow the threads probe (p2=$p2_line th=$th_line)"; return 1; }
    # BEST_TPS comes from the arm the in-window recheck measured, and the pass is named.
    [[ "$src" == *'BEST_TPS="$_rc_arm"'* ]] || { echo "BEST_TPS is not promoted from the recheck arm"; return 1; }
    [[ "$src" == *'spec-decode winner confirmed in-window'* ]] || { echo "the recheck's confirmation is not named"; return 1; }
    [[ "$src" == *'if [[ "${P2_CTX:-0}" == "${BEST_CTX:-0}" ]]; then'* ]]
    [[ "$src" == *'P2_TPS="$BEST_TPS"'* ]]
}

@test "p1-clock & warm-cold: P1 clamped refuses card_clamped; warm-cold >25% drift stamps indicative (F1)" {
    local fn="$SANDBOX/p1clock.sh"
    {
        echo 'AUTOTUNE_PLATEAU_TOL_PCT=10'
        echo 'AUTOTUNE_CLOCK_FLOOR_PCT=60'
        echo 'AUTOTUNE_CLAMP_WAIT_SECONDS=0'
        echo 'AUTOTUNE_CLAMP_POWER_W=0'
        echo '_P1_CLOCK_STATE="5,25,55,700"'
        echo '__AUTOTUNE_VERDICT_REASON=""'
        echo '_PREFLIGHT_STAGE=""'
        echo '_meas_state="certified"'
        # Evidence must come from the card: a SW power cap (0x4) on every sample.
        printf '700,2100,55,0x0000000000000004\n700,2100,55,0x0000000000000004\n' > "$SANDBOX/p1-clamped.csv"
        echo "AUTOTUNE_RAW_CLOCK_FILE='$SANDBOX/p1-clamped.csv'"
        sed -n '/^_append_verdict_reason()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        sed -n '/^__autotune_clock_verdict()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        sed -n '/^__autotune_clamp_evidence()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        sed -n '/^__autotune_judge_clock()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        sed -n '/^__autotune_eval_p1_clock()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        echo '_cuda_budget_has_headroom() { return 1; }'
        echo '_preflight_refuse() { printf "REFUSE %s %s %s\n" "$1" "$2" "$3"; return 99; }'
        echo '__autotune_eval_p1_clock'
    } > "$fn"

    run bash "$fn"
    [ "$status" -eq 99 ]
    [[ "$output" == *"VOID: P1 card clamped at 25%"* ]]
    [[ "$output" == *"REFUSE card_clamped 1 P1 card clamped at 25%"* ]]

    # Warm-cold expiry with >25% drift must no longer keep meas_state=certified.
    local drift_blk
    drift_blk=$(sed -n '/# 1a — the POSITION term/,/AUTOTUNE_SPREAD_WARN_PCT/p' "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$drift_blk" != *"so it does not demote"* ]]
    [[ "$drift_blk" == *"warm-up below clock floor"* ]]
    [[ "$drift_blk" == *'_meas_state="indicative"'* ]]
}

@test "the trend is judged on the window's low end (v226)" {
    # Measured 2026-12-14 03:57: a row cleared the floor at ctx 26,112 with 33.31 tps and was
    # demoted for "SM clock trend 15% > 10%", where the half medians were ~1,830 and ~2,100 MHz
    # — both boosted.  Catches: a window that never left the boosted band still demoting the
    # row, and a window that dipped into the cold regime being promoted.
    local fn="$SANDBOX/lowpct.sh"
    sed -n '/^__autotune_clock_low_pct()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh" > "$fn"
    # shellcheck source=/dev/null
    source "$fn"

    local boosted="$SANDBOX/boosted.csv" dipped="$SANDBOX/dipped.csv" coldstart="$SANDBOX/coldstart.csv"
    printf '1830,2100,70,0x0,20,60\n2050,2100,70,0x0,20,60\n2100,2100,70,0x0,20,60\n1900,2100,70,0x0,20,60\n' > "$boosted"
    # A DIP AFTER THE CARD IS WORKING (v231).  The fixture used to be a monotonic warm-up
    # (390, 1035, 1800, 1900) and expected 18%, which is v231's own defect: the samples before
    # the decode drives the clock up are startup, not a dip, and the low end read 35% on three
    # healthy rows of the 2026-12-15 sweep for exactly that reason.  The property this case
    # exists for — a window that really falls into the cold regime is not comparable — is kept,
    # and is now expressed where it bites: the dip comes AFTER the boosted samples.
    printf '1837,2100,70,0x0,20,60\n1800,2100,70,0x0,20,60\n390,2100,70,0x0,20,60\n1035,2100,70,0x0,20,60\n' > "$dipped"
    printf '210,2100,45,0x1\n735,2100,60,0x4\n1837,2100,72,0x1\n1837,2100,72,0x1\n' > "$coldstart"

    local lo
    lo=$(__autotune_clock_low_pct "$boosted")
    [ "$lo" = "87" ] || { echo "a boosted-only window's low end should be 87%, got '$lo'"; return 1; }
    lo=$(__autotune_clock_low_pct "$dipped")
    [ "$lo" = "18" ] || { echo "a window that dips after warm-up should read 18%, got '$lo'"; return 1; }
    lo=$(__autotune_clock_low_pct "$coldstart")
    [ "$lo" = "87" ] || { echo "a cold START is not a dip: should read 87%, got '$lo'"; return 1; }
    # An unreadable file is "cannot tell": no answer AND a non-zero status, which every caller
    # already tolerates (`|| _jc_low=""`).  Asserted rather than assumed, because a wrapper that
    # returned 0 with empty output would read as a readable window with no low end.
    if lo=$(__autotune_clock_low_pct "/nonexistent.csv"); then
        echo "an unreadable file must not answer (got status 0, output '$lo')"; return 1
    fi
    [ -z "$lo" ] || { echo "an unreadable file must yield no low end, got '$lo'"; return 1; }
}

@test "a below-floor line claims min ctx only when the walk reached it (v234)" {
    # Measured 2026-12-15 19:15-19:37, row 4: the walk took the row to ctx 46,080 and measured
    # 9.44 tps, then the summary printed "6.06 tps < 10 even at min ctx" — the figure from the
    # FAILED capacity ctx, and a claim that the search reached min ctx (4,096) which it never
    # did.  Catches: the sentence asserting a floor the walk did not reach, which makes a row
    # that ran out of windows indistinguishable from one that is simply slow.
    local fn="$SANDBOX/floor_miss.sh"
    sed -n '/^__autotune_floor_miss_note()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh" > "$fn"
    # shellcheck source=/dev/null
    source "$fn"
    fmt() { printf '%d' "${1:-0}"; }

    local note
    note=$(__autotune_floor_miss_note 46080 4096)
    case "$note" in
        *"even at min ctx"*)
            echo "a walk that stopped at 46,080 must not claim min ctx, got '$note'"; return 1 ;;
        *46080*)
            : ;;
        *)
            echo "the note must name the window it measured, got '$note'"; return 1 ;;
    esac

    note=$(__autotune_floor_miss_note 4096 4096)
    case "$note" in
        *"even at min ctx"*) : ;;
        *) echo "a walk that really reached min ctx should say so, got '$note'"; return 1 ;;
    esac
}

@test "a recorded thermal share stands thermal-limited with the share attached (v238/v281)" {
    # Wayne's ruling 2026-12-16: "a row measured at a recorded thermal share should certify with
    # that share attached, rather than being refused."  Row 4 read 34.65 tps — 2.9x the certified
    # 12.11 — with the card at 73% thermal / 74 C, and was discarded on that share alone.
    #
    # Catches three ways this can silently regress: the thermal branch stamping indicative again;
    # the trend refusal ignoring a share that explains the very slide it measures; and the share
    # never reaching the record, so the figure loses what it was taken under.
    local src="$REPO_ROOT/scripts/autotune-model.sh"

    # (i) the sustained-thermal branch must not stamp indicative.  The scan runs from the
    #     branch's own marker to the next arm, so it tests that arm and not the one beside it.
    local offender
    offender=$(awk '
        /_THERMAL_EXPLAINS=1/            { inside = 1; next }
        inside && /_P1_THROTTLE_SW:-0/   { inside = 0 }
        inside && /(elif |case )/        { inside = 0 }
        inside && /^}/                   { inside = 0 }
        inside && /_meas_state="indicative"/ { print "OFFENDER"; exit }
    ' "$src")
    [ -z "$offender" ] \
        || { echo "the recorded thermal share must not stamp the row INDICATIVE"; return 1; }
    grep -q 'certified WITH THAT SHARE ATTACHED' "$src" \
        || { echo "the thermal branch no longer stands thermal-limited with the share"; return 1; }

    # (ii) both trend sites must consult the share before refusing, and still refuse without it.
    [ "$(grep -c '_THERMAL_EXPLAINS:-0' "$src")" -ge 2 ] \
        || { echo "a trend site no longer consults the thermal share"; return 1; }
    [ "$(grep -c '_meas_state="indicative"' "$src")" -ge 1 ] \
        || { echo "an unexplained trend must still stamp INDICATIVE"; return 1; }

    # (iii) the share must reach the measurement record.
    grep -q -- '--thermal-pct "${_THERMAL_PCT:-}"' "$src" \
        || { echo "the thermal percentage is no longer passed to history-append"; return 1; }

    # (iv) the FLOOR arm must honour the same share (v239).  Measured 2026-12-16 14:49: the gate
    # certified "98/100 samples (98%) — certified WITH THAT SHARE ATTACHED" and three lines later
    # voided the same window as "P1 card clamped at 54%".  Catches: one of the two doors into the
    # verdict refusing a fact the other has already accepted, which wastes the row AND the wait.
    # v262 merged floor and trend into one lift/re-measure arm (floor|trend); the thermal
    # acceptance inside it remains floor-only, so extract that combined arm.
    awk '/^    case "\$_p1_verdict" in$/{inselect=1; next}
         inselect && /^        floor\|trend\)$/{inside=1; next}
         inside && /^            ;;$/{exit}
         inside' "$src" > "$SANDBOX/floor_arm.txt"
    [ -s "$SANDBOX/floor_arm.txt" ] \
        || { echo "the P1 floor|trend arm was not found"; return 1; }
    grep -q 're-measuring P1 and P2 after the lift wait' "$SANDBOX/floor_arm.txt" \
        || { echo "P1 trend no longer gets the lift/re-measure path"; return 1; }
    grep -q '_THERMAL_EXPLAINS:-0' "$SANDBOX/floor_arm.txt" \
        || { echo "the P1 floor arm still refuses a recorded thermal share"; return 1; }
    grep -q 'no clamp wait' "$SANDBOX/floor_arm.txt" \
        || { echo "a thermally-explained floor must not spend the clamp wait"; return 1; }
}

@test "one window states its clamp evidence once (v237)" {
    # Measured 2026-12-16 01:41: the clamp question and the clock verdict both judge the same
    # window, so the CLI's stderr line printed twice with identical numbers — "27 of 91 samples
    # below the floor, 27 of 27 carrying a cap bit" back to back — which reads as a second
    # measurement.  Catches: the same evidence asserted twice for one window.
    local win="$SANDBOX/ev.csv" py="$REPO_ROOT/.venv/bin/python3"
    [ -x "$py" ] || py=python3
    printf '1837,2100,72,0x1\n735,2100,76,0x4\n735,2100,76,0x4\n' > "$win"

    # The two streams are asserted SEPARATELY: stdout is block-buffered and stderr is not, so a
    # merged 2>&1 puts the evidence line before the verdict.  That ordering is the buffer, not
    # the code, and a case that merges them would pin the buffer rather than the contract.
    local errf="$SANDBOX/ev.err" out
    out=$(cd "$REPO_ROOT" && "$py" -m tools.autotune clamp-evidence --floor 60 -- "$win" 2>"$errf")
    [ "$out" = "1" ] \
        || { echo "silent by default must still answer 1 on stdout, got '$out'"; return 1; }
    [ ! -s "$errf" ] \
        || { echo "without --evidence stderr must be empty, got '$(cat "$errf")'"; return 1; }

    out=$(cd "$REPO_ROOT" && "$py" -m tools.autotune clamp-evidence --evidence --floor 60 -- "$win" 2>"$errf")
    [ "$out" = "1" ] || { echo "the verdict must stay a bare 0/1 on stdout, got '$out'"; return 1; }
    [ "$(wc -l < "$errf")" = "1" ] \
        || { echo "exactly one evidence line is expected, got '$(cat "$errf")'"; return 1; }
    case "$(cat "$errf")" in
        *"2 of 3 samples below the floor, 2 of 2 carrying a cap bit"*) : ;;
        *) echo "--evidence must print both shares, got '$(cat "$errf")'"; return 1 ;;
    esac

    # The caller owns the once-per-window state: the helper runs inside $( ), so a variable it
    # sets is discarded with the subshell and every judgement would ask again.
    grep -q '_AUTOTUNE_CLAMP_SHOWN="$_jc_ev_key"' "$REPO_ROOT/scripts/autotune-model.sh" \
        || { echo "the once-per-window state is no longer owned by the caller"; return 1; }
}

@test "the thermal share is quoted from the window it describes (v236)" {
    # Measured 2026-12-16 00:08, row 4: stamped INDICATIVE on "SW Thermal Slowdown crossed the
    # 50% bound … the sample share was not carried over", while the clamp line three rows later
    # read 73 samples from the same window.  Catches: an evidence string that exists in the
    # window but does not reach the sentence, which turns a quantified verdict into an apology
    # and leaves the reader unable to tell 51% from 95%.
    local fn="$SANDBOX/thshare.sh"
    sed -n '/^__autotune_throttle_share_text()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh" > "$fn"
    # shellcheck source=/dev/null
    source "$fn"
    # The real helper shells out to the package; pin its two answers so this case stays hermetic.
    __autotune_clock_throttle_from_samples() {
        case "${1##*/}" in
            window.csv) printf '42|73|57' ;;
            *) printf '' ;;
        esac
    }

    local win="$SANDBOX/window.csv"
    printf '%s\n' "1837,2100,74,0x20" > "$win"
    local got
    got=$(__autotune_throttle_share_text "$win")
    [ "$got" = "42/73 samples (57%)" ] \
        || { echo "the share must be quoted as N/M samples (P%), got '$got'"; return 1; }

    # An unreadable window must say nothing rather than invent a share.
    got=$(__autotune_throttle_share_text "$SANDBOX/absent.csv")
    [ -z "$got" ] || { echo "an unreadable window must yield no share, got '$got'"; return 1; }

    # And the verdict must consult it: the empty-share branch may not be the only path.
    grep -q '_th_share=$(__autotune_throttle_share_text' "$REPO_ROOT/scripts/autotune-model.sh" \
        || { echo "the thermal verdict no longer re-derives its share at the point of use"; return 1; }
}

@test "the ctx ceiling is bounded by what the KV cache can hold (v233)" {
    # Measured 2026-12-15 19:15-19:37, `model autotune 4` on intel-xe-cuda: the preflight
    # printed "kv budget 1840 MiB" and "59.36 MiB/1k", then climbed to ctx 61,440 — where the
    # q8_0 KV needs 3,562 MiB — and CERTIFIED 6.06 tps, while its own empty-cache probe at
    # 30,720 read 49.41.  Catches: the budget being computed and printed while the ceiling
    # keeps ignoring it, which is exactly the run this case records.
    local fn="$SANDBOX/kvclamp.sh"
    sed -n '/^__autotune_ctx_by_kv()/,/^}/p;/^__autotune_clamp_ctx_by_kv()/,/^}/p' \
        "$REPO_ROOT/scripts/autotune-model.sh" > "$fn"
    # shellcheck source=/dev/null
    source "$fn"
    fmt() { printf '%d' "${1:-0}"; }

    # Derivation (2026-12-23): 1840 MiB / 59.36 MiB-per-1k * 1024 = 31,741 tokens,
    # floored to the 512 quantum = 31,232 (61*512; 62*512=31,744 would need
    # 1,840.16 MiB, over budget).  Start 30,720 is already under the ceiling and
    # stays; only the 61,440 max drops.  The old 30,720 expectation priced the
    # budget at a 1,024 quantum the code does not use.
    local out
    out=$(__LLM_AUTOTUNE_KV_BUDGET_MB=1840 __LLM_AUTOTUNE_KV_MB_PER_1K=59.36 \
        __autotune_clamp_ctx_by_kv 30720 61440 4096 2>/dev/null)
    [ "$out" = "30720 31232 4096" ] \
        || { echo "a 61,440 ceiling on a 1,840 MiB budget must drop to 31,232, got '$out'"; return 1; }

    # Start and floor follow the ceiling down: a floor above the ceiling is not a floor.
    out=$(__LLM_AUTOTUNE_KV_BUDGET_MB=1840 __LLM_AUTOTUNE_KV_MB_PER_1K=59.36 \
        __autotune_clamp_ctx_by_kv 61440 61440 46080 2>/dev/null)
    [ "$out" = "31232 31232 31232" ] \
        || { echo "start and floor must follow the ceiling, got '$out'"; return 1; }

    # Unpriced stays unpriced: the caller keeps the bounds it was given, never a guess.
    out=$(__LLM_AUTOTUNE_KV_BUDGET_MB= __LLM_AUTOTUNE_KV_MB_PER_1K= \
        __autotune_clamp_ctx_by_kv 30720 61440 4096 2>/dev/null)
    [ "$out" = "30720 61440 4096" ] \
        || { echo "an unpriced pair must leave the bounds alone, got '$out'"; return 1; }

    # And the run must WIRE it: the ceiling is re-read through the clamp, not left raw.
    grep -q 'read -r START_CTX MAX_CTX MIN_CTX < <(__autotune_clamp_ctx_by_kv' \
        "$REPO_ROOT/scripts/autotune-model.sh" \
        || { echo "the preflight no longer clamps its ceiling with the KV budget"; return 1; }

    # ...AND FROM THE DERIVING SITE (v235).  Measured 2026-12-15 23:19: v233 exported the pair
    # from an 11b local that sits on a different code path, so the clamp received nothing,
    # returned 0, and the climb went to ctx 61,440 with no "ctx ceiling:" line in the log at
    # all.  Catches: the export drifting away from the BUDGET and geometry it must mirror.
    grep -q '__LLM_AUTOTUNE_KV_BUDGET_MB="${BUDGET:-}"' "$REPO_ROOT/scripts/autotune-model.sh" \
        || { echo "the KV budget export no longer mirrors BUDGET at its deriving site"; return 1; }
    grep -q '__LLM_AUTOTUNE_KV_MB_PER_1K="${_kv_mb:-}"' "$REPO_ROOT/scripts/autotune-model.sh" \
        || { echo "the MiB/1k export no longer mirrors the printed geometry"; return 1; }
    if grep -q '__LLM_AUTOTUNE_KV_BUDGET_MB=' "$REPO_ROOT/scripts/11b-llm-autotune.sh"; then
        echo "11b still exports the pair from a local; the deriving site owns it"; return 1
    fi
}

@test "the spread note is a diagnostic, not a value (v225)" {
    # SOURCE-SHAPE GUARD, named as one.  Catches: an `echo` on a stream the caller captures —
    # measured 2026-12-13 21:26 in row 2, where the note became the batch field
    # (`winner: ctx=27,648 batch=1,024/512 note: sample spread 22.05% …`) and then a float parse
    # (`ValueError: could not convert string to float: '  note: sample spread 22.05% …'`), so the
    # p1-alone gate never saw a number and every row fell through to "second position failed".
    local am="$REPO_ROOT/scripts/autotune-model.sh"
    # Anchored to a CODE line: the header quotes the old form verbatim when it records this
    # defect, and a whole-file grep then matches its own changelog (measured here, first run).
    run grep -nE '^[[:space:]]*echo "  note: sample spread' "$am"
    [ "$status" -ne 0 ] || { echo "the spread note is echoed onto the captured stdout stream"; return 1; }
    run grep -nE '^[[:space:]]*warn "  note: sample spread' "$am"
    [ "$status" -eq 0 ] || { echo "the spread note is not routed through warn (stderr)"; return 1; }
}

@test "an unreadable sample spread is warned about, not silently left empty (v298)" {
    # Catches the 2026-12-28 shape at the READER, executing the real lines with a helper that
    # prints nothing — the measured failure (a python that cannot import).
    #
    # The sweep ran
    #   `read -r _spread_full _spread < <(__autotune_sample_spread "${vals[@]}")`
    # against two variables it had NOT initialised.  When the helper printed nothing, `read`
    # still succeeded, both halves stayed empty, no warning was printed and nothing was written
    # to /tmp/at-spread — so `_p1_certifies_without_p2` refused the row at its `[[ "$_s" =~ ^[0-9]
    # ]]` guard on grounds it never measured.  Measured on rows 10 and 17: `_meas_drift_pct` was
    # EMPTY, exactly the case that path exists to admit, and both were stamped INDICATIVE.
    #
    # Wrong outcome detected: the reader silently accepts an empty spread (no warning at all).
    local src="$REPO_ROOT/scripts/autotune-model.sh"
    local block="$SANDBOX/read-spread.sh"
    # The block runs from the initialisation to the `fi` that closes the emptiness guard, so the
    # slice is a complete shell construct rather than a fragment the harness cannot run.
    awk '/^    _spread_full="" _spread=""$/{f=1} f{print} f&&/^    fi$/{exit}' "$src" > "$block"
    [ -s "$block" ] || { echo "the spread read block could not be sliced"; return 1; }

    # Harness: the helper prints NOTHING and succeeds — what a broken python looks like here.
    cat > "$SANDBOX/h-empty.sh" <<'HARNESS'
warn() { printf '%s\n' "$*" >&2; }
vals=(10.0 10.5 10.2)
__autotune_sample_spread() { return 0; }
HARNESS
    cat "$block" >> "$SANDBOX/h-empty.sh"
    run bash "$SANDBOX/h-empty.sh"
    [ "$status" -eq 0 ] || { echo "the sliced block failed to run: $output"; return 1; }
    [[ "$output" == *"WARNING: the sample spread could not be computed"* ]] \
        || { echo "an empty spread printed no warning; output was: $output"; return 1; }

    # The falsifier: a spread the helper DOES report must stay silent.  Without this the case
    # would pass on a warning printed unconditionally.
    cat > "$SANDBOX/h-ok.sh" <<'HARNESS'
warn() { printf '%s\n' "$*" >&2; }
vals=(10.0 10.5 10.2)
__autotune_sample_spread() { printf '%s\n' "4.75 3.10"; }
HARNESS
    cat "$block" >> "$SANDBOX/h-ok.sh"
    run bash "$SANDBOX/h-ok.sh"
    [ "$status" -eq 0 ]
    [[ "$output" != *"could not be computed"* ]] \
        || { echo "a computed spread was reported as missing; output was: $output"; return 1; }
}

@test "p2: a clean first position certifies without it, a marginal one does not (v217)" {
    local fn="$SANDBOX/p1only.sh"
    sed -n '/^_p1_certifies_without_p2()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh" > "$fn"
    # shellcheck source=/dev/null
    source "$fn"
    AUTOTUNE_P2_STRICT_SPREAD_PCT=10
    MIN_TPS=10

    # The failing shape measured 2026-12-13: p2 gave no figure 113 times out of 113 because the
    # card had wound down between the positions.  Criterion: a row whose OWN measurement is
    # clean must not be discarded for the instrument's inability to repeat it.
    _CERT_SPREAD_PCT=4.75; _P1_CLK_VERDICT=ok; _clk_verdict=trend; BEST_TPS=10.31
    _p1_certifies_without_p2 \
        || { echo "a clean p1 was refused because the SECOND position's window trended"; return 1; }

    # ...and every weaker shape keeps the p2 requirement, which is the case the check exists for.
    _CERT_SPREAD_PCT=15; _P1_CLK_VERDICT=ok; _clk_verdict=ok; BEST_TPS=40
    if _p1_certifies_without_p2; then echo "a 15% spread is not clean enough to stand without p2"; return 1; fi

    _CERT_SPREAD_PCT=4.75; _P1_CLK_VERDICT=trend; _clk_verdict=ok; BEST_TPS=40
    if _p1_certifies_without_p2; then echo "a trending p1 window must still require the second position"; return 1; fi

    _CERT_SPREAD_PCT=4.75; _P1_CLK_VERDICT=floor; _clk_verdict=ok; BEST_TPS=40
    if _p1_certifies_without_p2; then echo "a clamped p1 must still require the second position"; return 1; fi

    # An unmeasured p1 window is not a clean one: fail closed, never fall back to p2's window.
    _CERT_SPREAD_PCT=4.75; _P1_CLK_VERDICT=""; _clk_verdict=ok; BEST_TPS=40
    if _p1_certifies_without_p2; then echo "an unmeasured p1 clock was treated as clean"; return 1; fi

    _CERT_SPREAD_PCT=4.75; _P1_CLK_VERDICT=ok; _clk_verdict=ok; BEST_TPS=9.4
    if _p1_certifies_without_p2; then echo "a row below the tps floor must not certify at all"; return 1; fi

    # An unreadable spread is not a clean one.
    _CERT_SPREAD_PCT=""; _P1_CLK_VERDICT=ok; _clk_verdict=ok; BEST_TPS=40
    if _p1_certifies_without_p2; then echo "an unreadable spread was treated as clean"; return 1; fi
}

@test "ngram: a prompt with no repeated span cannot accept a draft, so it is not swept (v213)" {
    local fn="$SANDBOX/repeat.sh"
    sed -n '/^__prompt_has_repeat()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh" > "$fn"
    # shellcheck source=/dev/null
    source "$fn"

    # The chat prompt that produced `ngram block 4: accept len 0` and `block 8: accept len 0`
    # on 2026-12-13 — two launches to learn what the text says outright.  Criterion: ngram
    # drafts copy a span already in the context, so no repeated span means no possible hit.
    if __prompt_has_repeat "Explain special relativity: time dilation, length contraction, mass-energy equivalence."; then
        echo "the chat prompt was reported as carrying a repeat, so the sweep would run twice more"
        return 1
    fi

    # A prompt that DOES repeat a clause must keep the sweep — legal and agentic workloads are
    # where ngram pays, and this is the direction that would silently lose the win.
    __prompt_has_repeat "The seller shall indemnify the buyer; the seller shall indemnify the buyer again." \
        || { echo "a repeated clause was not detected, so a real ngram win would be skipped"; return 1; }

    # Too short to contain a 4-word span twice: no claim either way, and no crash.
    if __prompt_has_repeat "hello there"; then
        echo "a 2-word prompt cannot contain a repeated 4-gram"
        return 1
    fi
}

@test "clock-trend: an SM wander on a steady memory bus is not a trend (v212)" {
    local fn="$SANDBOX/verdict.sh"
    sed -n '/^__autotune_clock_verdict()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh" > "$fn"
    # shellcheck source=/dev/null
    source "$fn"
    AUTOTUNE_PLATEAU_TOL_PCT=10 AUTOTUNE_CLOCK_FLOOR_PCT=60

    # The row measured at 2026-12-13 05:43: SM half-medians 47% apart while the memory bus held
    # within a few percent (util.mem 62%, clocks.mem at 100% of max, throttle 0x0).  Criterion:
    # a demotion must be evidence that the WORK changed, and a steady bus says it did not.
    # v226: a steady bus alone no longer promotes — the window must also have STAYED in the
    # boosted regime, given here as its low end (87%).  This case keeps its v212 meaning: a
    # wander between two boosted levels is not a trend.
    [[ "$(__autotune_clock_verdict 47 82 0 5 87)" == "ok" ]] \
        || { echo "a steady bus must not demote on an SM wander"; return 1; }

    # ...and a window that dipped into the cold regime is a demotion even on a steady bus.
    [[ "$(__autotune_clock_verdict 47 82 0 5 18)" == "trend" ]] \
        || { echo "a dip below the clock floor must still demote"; return 1; }

    # An unreadable low end is not evidence of a steady regime either.
    [[ "$(__autotune_clock_verdict 47 82 0 5 "")" == "trend" ]] \
        || { echo "an absent low end must keep the strict refuse"; return 1; }

    # A bus that itself moved is the work changing, and that still demotes.
    [[ "$(__autotune_clock_verdict 47 82 0 40)" == "trend" ]] \
        || { echo "a trending bus must still demote the row"; return 1; }

    # No bus reading (an older log, an unreadable card) keeps the strict refuse, exactly as the
    # clamp argument does — an unreadable signal can never promote a row.
    [[ "$(__autotune_clock_verdict 47 82 0)" == "trend" ]] \
        || { echo "an absent bus reading must keep the strict refuse"; return 1; }

    # And the clamp arm is untouched: a low clock WITH clamp evidence is still a floor.
    [[ "$(__autotune_clock_verdict 5 30 1 3)" == "floor" ]] \
        || { echo "clamp evidence must still outrank the trend arm"; return 1; }
}

@test "sample-spread: one stray sample does not decide a row (v209)" {
    local fn="$SANDBOX/spread.sh"
    sed -n '/^__autotune_sample_spread()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh" > "$fn"
    # shellcheck source=/dev/null
    source "$fn"

    # The five samples a real row produced at 2026-12-13 00:17, where (max-min)/max read 34.70%
    # and stamped INDICATIVE a row whose median was 85.29 against a certified 82.76.
    # Criterion: a spread the median already ignores one extreme of must not be decided by it.
    read -r full trimmed <<< "$(__autotune_sample_spread 85.29 89.62 84.22 59.08 90.48)"
    [[ "$full" == "34.70" ]] || { echo "the full spread must still be reported (got '$full')"; return 1; }
    awk -v t="$trimmed" 'BEGIN{exit !(t < 25)}' \
        || { echo "four samples within 7% must clear the 25% tolerance (got '$trimmed')"; return 1; }

    # A GENUINE decline moves adjacent samples and must survive the trim, or this change would
    # turn every two-bad-sample collapse into a certificate.
    read -r full trimmed <<< "$(__autotune_sample_spread 85 89 40 42 84)"
    awk -v t="$trimmed" 'BEGIN{exit !(t > 25)}' \
        || { echo "a 2-of-5 collapse was trimmed away (got '$trimmed')"; return 1; }

    # Fewer than four samples have no pair to trim, so the figure is unchanged.
    read -r full trimmed <<< "$(__autotune_sample_spread 80 84)"
    [[ "$full" == "$trimmed" ]] || { echo "a 2-sample row must not be trimmed"; return 1; }
}

@test "collapse-baseline: an empty-cache probe is not compared with a filled certification (v207)" {
    local fn="$SANDBOX/collapse.sh"
    {
        sed -n '/^__autotune_collapse_verdict()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        sed -n '/^__autotune_row_quick_collapsed()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
    } > "$fn"
    # shellcheck source=/dev/null
    source "$fn"

    # Criterion (measured 2026-12-12 14:23 on row 3): 10.93 tps filled at SM 1837 MHz (87%),
    # against a 34.46 tps EMPTY-CACHE probe, is the row's best measurement — the guard threw
    # it away, so on this card's protocol the comparison must not be made at all.
    TAC_HOST_PROFILE_SHARED_MEMORY=0
    if __autotune_row_quick_collapsed 34.46 10.93; then
        echo "a discrete card compared an empty-cache probe with a filled certification"
        return 1
    fi

    # On a unified-memory host the ngl ladder is skipped, both probes are the same protocol
    # position, and the same ratio IS the dxgkrnl signature this arm exists to catch.
    TAC_HOST_PROFILE_SHARED_MEMORY=1
    if ! __autotune_row_quick_collapsed 34.46 10.93; then
        echo "a shared-memory host lost its within-row collapse detection"
        return 1
    fi

    # Like-for-like always fires, whichever card: two filled decodes, one at a third.
    TAC_HOST_PROFILE_SHARED_MEMORY=0
    if ! __autotune_collapse_verdict 10.93 3.00; then
        echo "a 3.6x filled-vs-filled drop was not read as a collapse"
        return 1
    fi
}

@test "clamp-discriminator: a low clock is refused only when the card reports a clamp (v202)" {
    local fn="$SANDBOX/clamp.sh"
    {
        echo 'AUTOTUNE_CLOCK_FLOOR_PCT=60'
        echo 'AUTOTUNE_PLATEAU_TOL_PCT=10'
        sed -n '/^__autotune_clock_verdict()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        sed -n '/^__autotune_clock_state_from_samples()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        sed -n '/^__autotune_clamp_evidence()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
    } > "$fn"
    # shellcheck source=/dev/null
    source "$fn"

    # Criterion (Wayne, 2026-12-11): refuse only what the card reports. A partially-offloaded
    # row at 37% of boost max with GpuIdle-only reasons is DVFS, not a clamp, and must certify.
    printf '780,2100,59.50,0x0000000000000001\n780,2100,60.40,0x0000000000000001\n' > "$SANDBOX/idle.csv"
    [ "$(__autotune_clamp_evidence "$SANDBOX/idle.csv")" = "0" ]
    [ "$(__autotune_clock_verdict 0 37 "$(__autotune_clamp_evidence "$SANDBOX/idle.csv")")" = "ok" ]

    # A reason bit the card sets IS a clamp: SW power cap 0x4.
    printf '780,2100,64,0x0000000000000004\n780,2100,64,0x0000000000000004\n' > "$SANDBOX/cap.csv"
    [ "$(__autotune_clamp_evidence "$SANDBOX/cap.csv")" = "1" ]
    [ "$(__autotune_clock_verdict 0 37 "$(__autotune_clamp_evidence "$SANDBOX/cap.csv")")" = "floor" ]

    # DisplayClock (0x100) is benign alongside Idle: still no clamp.
    printf '780,2100,60,0x0000000000000101\n780,2100,60,0x0000000000000101\n' > "$SANDBOX/display.csv"
    [ "$(__autotune_clamp_evidence "$SANDBOX/display.csv")" = "0" ]

    # A reason bit on a FAST sample describes a boost, not the low clock being judged.
    # Measured 2026-12-11: 0x400 sat on every 1830-1837 MHz / 29-31 W sample and on none of
    # the 780 MHz ones, so a window mixing both must not refuse the row.
    printf '780,2100,60,0x0000000000000001\n1830,2100,74,0x0000000000000400\n' > "$SANDBOX/boost.csv"
    [ "$(__autotune_clamp_evidence "$SANDBOX/boost.csv")" = "0" ]
    # ...but the SAME bit on a low-clock sample is the card naming a limit at that clock.
    printf '780,2100,60,0x0000000000000400\n' > "$SANDBOX/lowcap.csv"
    [ "$(__autotune_clamp_evidence "$SANDBOX/lowcap.csv")" = "1" ]

    # An UNKNOWN signal (no samples) must never promote a row: it keeps the strict refuse.
    [ "$(__autotune_clock_verdict 0 37 "$(__autotune_clamp_evidence "$SANDBOX/absent.csv")")" = "floor" ]

    # The decimal temperature this driver reports is a real reading, not "unreadable".
    [ "$(__autotune_clock_state_from_samples "$SANDBOX/idle.csv")" = "0,37,59,780" ]

    # The wattage arm is OFF unless a box supplies its own measured threshold.
    printf '780,2100,60,0x0000000000000001,4.2\n780,2100,60,0x0000000000000001,4.4\n' > "$SANDBOX/loww.csv"
    [ "$(__autotune_clamp_evidence "$SANDBOX/loww.csv")" = "0" ]
    AUTOTUNE_CLAMP_POWER_W=5
    [ "$(__autotune_clamp_evidence "$SANDBOX/loww.csv")" = "1" ]
    printf '780,2100,60,0x0000000000000001,12.0\n780,2100,60,0x0000000000000001,16.1\n' > "$SANDBOX/loadw.csv"
    [ "$(__autotune_clamp_evidence "$SANDBOX/loadw.csv")" = "0" ]
}

@test "clock-throttle: __autotune_clock_throttle_from_samples detects hex bit 0x20 (F9)" {
    local fn="$SANDBOX/throttle.sh"
    sed -n '/^__autotune_clock_throttle_from_samples()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh" > "$fn"
    # shellcheck source=/dev/null
    source "$fn"

    printf '2400,3003,70,0x0000000000000001\n2400,3003,72,0x0000000000000020\n' > "$SANDBOX/th_yes.csv"
    # The helper reports a SHARE (v224): "throttled|total|pct".  One flagged sample in two is
    # 50%, which is the boundary the row's verdict compares against.
    [ "$(__autotune_clock_throttle_from_samples "$SANDBOX/th_yes.csv")" = "1|2|50" ]

    printf '2400,3003,72,0x0000000000000060\n' > "$SANDBOX/th_comb.csv"
    [ "$(__autotune_clock_throttle_from_samples "$SANDBOX/th_comb.csv")" = "1|1|100" ]

    printf '2400,3003,65,0x0000000000000000\n2400,3003,66,0x0000000000000004\n' > "$SANDBOX/th_no.csv"
    [ "$(__autotune_clock_throttle_from_samples "$SANDBOX/th_no.csv")" = "0|2|0" ]
}

@test "profile-save: spec_type=__CLEAR__ wipes stale spec columns and verifies meas_state col 45 (F8)" {
    local reg="$SANDBOX/models.conf"
    cat > "$reg" <<'EOF'
#|name|file|size_gb|quant_cache|arch|gpu_layers|gguf_ctx|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram|prefill_tps|p2_ctx|p2_batch|p2_ubatch|p2_tps|p2_prefill|spec_type|spec_draft_model|spec_n_max|spec_ngl|spec_device|spec_accept_len|workload|ttft_ms|prompt_tok_p50|prompt_tok_p90|prompt_tok_avg|load_avg|sample_count|sample_spread_pct|pos_drift_pct|meas_state|ctx_policy|llama_build_id|gpu_carve|threads_tuned|mmap_tuned|fa_tuned|engram_offload
1|M1|m1.gguf|1.0G|Q4_K_M/q8_0/q8_0|qwen2|999||8192|10|1024|256|1|1024|native|auto|on|0|no|no|no|||||||||||||||||||||||||||||
EOF

    run bash -c '
        export HOME="$3" TAC_STATE_DIR="$3/tac" LLM_STATE_DIR="$3/.llm"
        mkdir -p "$TAC_STATE_DIR" "$LLM_STATE_DIR"
        source "$1/scripts/01-constants.sh"
        source "$1/scripts/11d-llm-gpu.sh"
        source "$1/scripts/11a-llm-registry.sh"
        source "$1/scripts/11b-llm-autotune.sh"
        export LLM_REGISTRY="$2"
        export AUTOTUNE_SAVE_STATE="yes"
        __llm_autotune_profile_save "m1.gguf" "native" "8192" "1024" "256" "1" "256" "45.0" \
            "" "200.0" "4096" "1024" "256" "48.0" "210.0" "Q4_K_M/q8_0/q8_0" "999" \
            "ngram" "draft.gguf" "4" "999" "gpu" "2.5" "chat" "120" \
            "0.5" "5" "1.2" "3.4" "certified" "profile-fits:8192" || exit 91
        awk -F"|" '\''$3=="m1.gguf"{print "SET=" $28 ":" $29 ":" $30 ":" $33 ":" $45}'\'' "$LLM_REGISTRY"
        __llm_autotune_profile_save "m1.gguf" "native" "8192" "1024" "256" "1" "256" "46.0" \
            "" "205.0" "4096" "1024" "256" "49.0" "215.0" "Q4_K_M/q8_0/q8_0" "999" \
            "__CLEAR__" "" "" "" "" "" "chat" "120" \
            "0.5" "5" "1.1" "2.9" "certified" "profile-fits:8192" || exit 92
        awk -F"|" '\''$3=="m1.gguf"{print "CLR=" $28 ":" $29 ":" $30 ":" $33 ":" $45}'\'' "$LLM_REGISTRY"

        mv() {
            command mv "$@"
            awk -F"|" -v OFS="|" '\''$3=="m1.gguf"{$45="tampered"}{print}'\'' "$LLM_REGISTRY" > "${LLM_REGISTRY}.t"
            command mv "${LLM_REGISTRY}.t" "$LLM_REGISTRY"
        }
        if __llm_autotune_profile_save "m1.gguf" "native" "8192" "1024" "256" "1" "256" "47.0" \
            "" "205.0" "4096" "1024" "256" "49.0" "215.0" "Q4_K_M/q8_0/q8_0" "999" \
            "__CLEAR__" "" "" "" "" "" "chat" "120" \
            "0.5" "5" "1.1" "2.9" "certified" "profile-fits:8192"; then
            exit 93
        fi
        printf "TAMPER_REFUSED\n"
    ' _ "$REPO_ROOT" "$reg" "$SANDBOX"

    [ "$status" -eq 0 ]
    grep -q '^SET=ngram:draft\.gguf:4:2\.5:certified$' <<< "$output"
    grep -q '^CLR=::::certified$' <<< "$output"
    grep -q '^TAMPER_REFUSED$' <<< "$output"
}

@test "probe-meta & write-result: arm metadata isolated across overwrite and kept_certified reported (F8, F9)" {
    local fn="$SANDBOX/meta.sh" res="$SANDBOX/result.kv"
    {
        sed -n '/^__autotune_read_probe_meta()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        sed -n '/^__autotune_write_result()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        echo '_n="" _sp="" _sv="" _clk="" _th=""'
        echo 'printf "3\n" > "/tmp/at-samples-$$"'
        echo 'printf "4.50\n" > "/tmp/at-spread-$$"'
        echo 'printf "50.1 51.2 49.0\n" > "/tmp/at-spread-vals-$$"'
        echo 'printf "2,92,65,2760\n" > "/tmp/at-clock-$$"'
        echo 'printf "1|1|100\n" > "/tmp/at-throttle-$$"'
        echo '__autotune_read_probe_meta _n _sp _sv _clk _th'
        echo 'printf "5\n" > "/tmp/at-samples-$$"'
        echo 'printf "9.99\n" > "/tmp/at-spread-$$"'
        echo 'printf "40.0 44.0\n" > "/tmp/at-spread-vals-$$"'
        echo 'printf "15,50,70,1500\n" > "/tmp/at-clock-$$"'
        echo 'printf "0|138|0\n" > "/tmp/at-throttle-$$"'
        echo 'printf "ARM1=%s|%s|%s|%s|%s\n" "$_n" "$_sp" "$_sv" "$_clk" "$_th"'
        echo 'rm -f "/tmp/at-samples-$$" "/tmp/at-spread-$$" "/tmp/at-spread-vals-$$" "/tmp/at-clock-$$" "/tmp/at-throttle-$$"'
        echo 'ANY_OK=true; BEST_COMBO="1024:256"; BEST_CTX=8192; BEST_B=1024; BEST_U=256; BEST_TPS=50.1'
        echo '_meas_state="indicative"; _ROW_KEPT_CERTIFIED=1; _BASELINE_MODE=""'
        echo "LLM_AUTOTUNE_RESULT_FILE='$res'"
        echo 'MODEL_FILE="m1.gguf"; MODEL="1"'
        echo '__autotune_write_result 0'
    } > "$fn"

    run bash "$fn"
    [ "$status" -eq 0 ]
    grep -q '^ARM1=3|4.50|50.1 51.2 49.0|2,92,65,2760|1$' <<< "$output"
    grep -q '^outcome=indicative$' "$res"
    grep -q '^classification=indicative$' "$res"
    grep -q '^registry_state=kept_certified$' "$res"
}

@test "clock signal kind survives to the judge (no subshell loss)" {
    # __autotune_clock_signal set _CLOCK_SIGNAL_KIND, but its only caller captured
    # it with $( ), so the kind died in the subshell and the judge printed the
    # "memory bus"/"unreadable" defaults even on the draw arm.  The pair must
    # travel in variables the caller reads after a direct call.  Both arms are
    # asserted: bus-readable and draw-fallback.
    local fn="$SANDBOX/signal.sh"
    {
        echo 'AUTOTUNE_PLATEAU_TOL_PCT=10'
        echo 'AUTOTUNE_CLOCK_FLOOR_PCT=60'
        echo '__autotune_bus_trend() { printf "%s\n" "${STUB_BUS:-}"; }'
        echo '__autotune_power_trend() { printf "%s\n" "${STUB_DRAW:-}"; }'
        echo '__autotune_clamp_evidence() { printf "0\n"; }'
        echo '__autotune_clock_low_pct() { printf "87\n"; }'
        echo '__autotune_clock_verdict() { printf "ok\n"; }'
        echo '__autotune_host_power_evidence() { printf "stub\n"; }'
        sed -n '/^__autotune_clock_signal()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        sed -n '/^__autotune_judge_clock()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        echo 'STUB_BUS=3 STUB_DRAW= __autotune_judge_clock raw.csv 47 82'
        echo 'STUB_BUS= STUB_DRAW=4 __autotune_judge_clock raw.csv 47 82'
    } > "$fn"

    run bash "$fn"
    [ "$status" -eq 0 ]
    [[ "$output" == *"but the bus held within"* ]]
    [[ "$output" == *"but the draw held within"* ]]
    [[ "$output" != *"memory bus"* ]]
}

@test "host power evidence strips the powershell CRLF carriage return" {
    # powershell.exe emits CRLF; read kept the CR at the end of LAST=, so
    # the terminal returned to column 0 and "; lowest draw 0.5W" overwrote
    # the line head, leaving "iting Modern Standby..." (ASUS 2026-12-22).
    local fn="$SANDBOX/hostpower.sh" ps="$SANDBOX/powershell.exe"
    {
        echo '#!/usr/bin/env bash'
        echo 'printf "S0=2\r\nLAST=Exiting Modern Standby Reason: Input Touchpad.\r\n"'
    } > "$ps"
    chmod +x "$ps"
    {
        echo 'warn() { printf "%s\n" "$*" >&2; }'
        sed -n '/^__autotune_host_power_evidence()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh"
        echo '__autotune_host_power_evidence'
    } > "$fn"
    run env TAC_POWERSHELL_BIN="$ps" STANDBY_KEEPER_LOG="$SANDBOX/absent.log" bash "$fn"
    [ "$status" -eq 0 ]
    [[ "$output" == "S0 entries (6h) 2; Exiting Modern Standby Reason: Input Touchpad.; lowest draw unreadable" ]]
    [[ "$output" != *$'\r'* ]]
}
