#!/usr/bin/env bats
# ==============================================================================
# Unit Tests — fermion-lane.sh & Fermion registry wiring (FERMION-LANE-001)
# ==============================================================================
# Hermetic tests verifying bin/fermion-lane.sh refusals, stale-server clearing,
# model scan registration (engine=fermion), non-registry notice suppression once
# registered, and exclusion from llama.cpp-only autotune/bench paths.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
SCRIPT="$REPO_ROOT/bin/fermion-lane.sh"

setup() {
    STUB_DIR="$(mktemp -d)"
    printf '#!/bin/sh\nexit 0\n' > "$STUB_DIR/fermion"
    chmod +x "$STUB_DIR/fermion"
    export HEAVY_JOB_HELD=1
}

teardown() {
    if [[ -f "$STUB_DIR/fake.pid" ]]
    then
        # swallow-ok: the fake process may already have exited
        kill "$(cat "$STUB_DIR/fake.pid")" 2>/dev/null || true
    fi
    rm -rf "$STUB_DIR"
}

@test "fermion-lane answers --help before touching the card" {
    run env HEAVY_JOB_HELD=1 "$SCRIPT" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"--smoke"* ]]
    [[ "$output" == *"--serve"* ]]
    [[ "$output" == *"restore"* ]]
}

@test "fermion-lane refuses FERMION_ENABLE=0 before standing down any lane" {
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=intel-xe-cuda \
        TAC_HOST_FACTS_OVERRIDE="x86_64 1 1" FERMION_BIN="$STUB_DIR/fermion" \
        FERMION_MODEL_DIR="$STUB_DIR" "$SCRIPT" --smoke
    [ "$status" -eq 1 ]
    [[ "$output" == *"FERMION_ENABLE"* ]]
    [[ "$output" != *"suspend:"* ]]
}

@test "fermion-lane refuses unknown argument with exit 2" {
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 1" "$SCRIPT" --bogus-flag
    [ "$status" -eq 2 ]
}

@test "fermion-lane refuses missing binary naming FERMION_BIN" {
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 1" FERMION_BIN="$STUB_DIR/missing" \
        FERMION_MODEL_DIR="$STUB_DIR" "$SCRIPT" --smoke
    [ "$status" -eq 1 ]
    [[ "$output" == *"FERMION_BIN"* ]]
    [[ "$output" != *"suspend:"* ]]
}

@test "fermion-lane refuses missing .weights file before entering window" {
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 1" FERMION_BIN="$STUB_DIR/fermion" \
        FERMION_MODEL_DIR="$STUB_DIR" "$SCRIPT" --smoke
    [ "$status" -eq 1 ]
    [[ "$output" == *".weights"* ]]
    [[ "$output" != *"suspend:"* ]]
}

@test "fermion-lane --clear-stale kills a verified orphan Fermion server" {
    bash -c 'exec -a "fermion serve neutrino-2 --port 18196" sleep 60' &
    echo $! > "$STUB_DIR/fake.pid"
    sleep 0.2
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 1" "$SCRIPT" --clear-stale --port 18196
    [ "$status" -eq 0 ]
    [[ "$output" == *"clearing stale Fermion server"* ]]
}

@test "model scan registers Neutrino-2 .weights as engine=fermion on FERMION_ENABLE=1" {
    local store="$STUB_DIR/active"
    local reg="$STUB_DIR/models.conf"
    mkdir -p "$store/Neutrino-2" "$STUB_DIR/state" "$STUB_DIR/home"
    printf 'weights-bytes' > "$store/Neutrino-2/neutrino-2-server.weights"
    printf 'draft-bytes' > "$store/Neutrino-2/neutrino-2-draft-server.weights"
    cat > "$store/Neutrino-2/config.json" <<'JSON'
{"model_type":"neutrino2","max_position_embeddings":131072,"library_name":"fermion"}
JSON
    run bash -c '
        export HOME="'"$STUB_DIR/home"'"
        export LLM_HOST_PROFILE=asus-n1n-rtx-spark
        export TAC_HOST_FACTS_OVERRIDE="aarch64 1 1"
        export FERMION_ENABLE=1
        source "'"$REPO_ROOT"'/scripts/01-constants.sh" >/dev/null 2>&1
        source "'"$REPO_ROOT"'/scripts/11a-llm-registry.sh" >/dev/null 2>&1
        source "'"$REPO_ROOT"'/scripts/03-design-tokens.sh" >/dev/null 2>&1
        source "'"$REPO_ROOT"'/scripts/05-ui-engine.sh" >/dev/null 2>&1
        source "'"$REPO_ROOT"'/scripts/_startup-env.sh" >/dev/null 2>&1
        source "'"$REPO_ROOT"'/scripts/prompt-sets.sh" >/dev/null 2>&1
        source "'"$REPO_ROOT"'/scripts/11c-llm-server.sh" >/dev/null 2>&1
        source "'"$REPO_ROOT"'/scripts/11d-llm-gpu.sh" >/dev/null 2>&1
        source "'"$REPO_ROOT"'/scripts/11e-llm-model.sh" >/dev/null 2>&1
        LLM_REGISTRY="'"$reg"'"
        LLAMA_MODEL_DIR="'"$store"'"
        LLAMA_DRIVE_ROOT="'"$STUB_DIR"'"
        LLM_STATE_DIR="'"$STUB_DIR/state"'"
        ACTIVE_LLM_FILE="'"$STUB_DIR/active_llm"'"
        LLM_DEFAULT_FILE="'"$STUB_DIR/default.conf"'"
        QUANT_GUIDE="'"$STUB_DIR/no-guide"'"
        __LLAMA_DRIVE_MOUNTED=1
        LLM_SCAN_WRITE_GUARD_SEC=0
        __llm_server_running() { return 1; }
        __test_port() { return 1; }
        __model_scan
        echo "---REG---"
        cat "$LLM_REGISTRY"
        echo "---NOTICES---"
        __model_nonregistry_notices
    '
    [ "$status" -eq 0 ]
    [[ "$output" == *"Neutrino-2/neutrino-2-server.weights"* ]]
    [[ "$output" == *"|fermion|"* ]]
    [[ "$output" == *"|neutrino2|999|131072|32768|"* ]]
    [[ "$output" == *"1 draft-skipped"* ]]
    [[ "$output" != *"Unsupported"*"neutrino-2-draft-server.weights"* ]]
    local reg_section="${output#*---REG---}"; reg_section="${reg_section%%---NOTICES---*}"
    [[ "$reg_section" != *"neutrino-2-draft-server.weights"* ]]
    # Once registered, Neutrino-2 must not appear in nonregistry notices.
    local notices="${output##*---NOTICES---}"
    [[ "$notices" != *"neutrino-2-server.weights"* ]]
    [[ "$notices" != *"neutrino-2-draft-server.weights"* ]]
}

@test "autotune-rows refuses an explicitly named Fermion .weights row" {
    local reg="$STUB_DIR/models.conf"
    printf '#|name|file|size|quant_cache|arch|gpu_layers|gguf_ctx|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend\n' > "$reg"
    printf '1|Neutrino-2|Neutrino-2/neutrino-2-server.weights|4.8G|fermion/auto/auto|neutrino2|999|131072|32768|0|0|0|1|0|fermion\n' >> "$reg"
    run env HEAVY_JOB_HELD=1 LLM_REGISTRY="$reg" \
        "$REPO_ROOT/bin/autotune-rows.sh" 1
    [ "$status" -eq 1 ]
    [[ "$output" == *"Fermion .weights"* ]]
}

@test "fermion-lane --dry-run validates and prints without loading or binding" {
    mkdir -p "$STUB_DIR/Neutrino-2"
    printf 'weights-bytes' > "$STUB_DIR/Neutrino-2/neutrino-2-server.weights"
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 1" FERMION_BIN="$STUB_DIR/fermion" \
        FERMION_MODEL_DIR="$STUB_DIR/Neutrino-2" \
        "$SCRIPT" --dry-run --smoke --port 18197
    [ "$status" -eq 0 ] || { echo "dry-run failed: $output"; return 1; }
    [[ "$output" == *"nothing loaded, bound, locked, or stood down"* ]]
    [[ "$output" == *"serve neutrino-2 --host 127.0.0.1 --port 18197 --ctx 32768 --kv auto"* ]] \
        || { echo "serve command not printed exactly: $output"; return 1; }
    [[ "$output" == *"port   : 18197 free"* ]]
    [[ "$output" != *"suspend:"* ]]
}

@test "fermion-lane refuses invalid --kv/--port/--ctx/--hold before the window" {
    local flag
    for flag in "--kv bogus" "--port 70000" "--port abc" "--ctx 0" "--hold -1"; do
        local -a flag_parts=()
        read -r -a flag_parts <<< "$flag"
        run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=asus-n1n-rtx-spark \
            TAC_HOST_FACTS_OVERRIDE="aarch64 1 1" FERMION_BIN="$STUB_DIR/fermion" \
            FERMION_MODEL_DIR="$STUB_DIR" "$SCRIPT" --smoke "${flag_parts[@]}"
        [ "$status" -eq 2 ] || { echo "$flag: rc=$status: $output"; return 1; }
        [[ "$output" != *"suspend:"* ]] || { echo "$flag reached the window"; return 1; }
    done
}

@test "fermion-lane refuses draft and non-canonical --weights by name" {
    mkdir -p "$STUB_DIR/Neutrino-2"
    printf 'draft-bytes' > "$STUB_DIR/Neutrino-2/neutrino-2-draft-server.weights"
    printf 'weights-bytes' > "$STUB_DIR/Neutrino-2/neutrino-2-server.weights"
    printf 'renamed-bytes' > "$STUB_DIR/Neutrino-2/my-pack.weights"
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 1" FERMION_BIN="$STUB_DIR/fermion" \
        "$SCRIPT" --dry-run --weights "$STUB_DIR/Neutrino-2/neutrino-2-draft-server.weights"
    [ "$status" -eq 1 ] || { echo "draft: rc=$status: $output"; return 1; }
    [[ "$output" == *"draft companion"* ]]
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 1" FERMION_BIN="$STUB_DIR/fermion" \
        "$SCRIPT" --dry-run --weights "$STUB_DIR/Neutrino-2/my-pack.weights"
    [ "$status" -eq 1 ] || { echo "renamed: rc=$status: $output"; return 1; }
    [[ "$output" == *"neutrino-2-server.weights"* ]]
    [[ "$output" != *"suspend:"* ]]
}
