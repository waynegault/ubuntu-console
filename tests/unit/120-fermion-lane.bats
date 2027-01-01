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

@test "model autotune dispatches Fermion rows to __model_fermion_autotune and respects GGUF stop" {
    export HOME="$STUB_DIR/home"; mkdir -p "$HOME"
    source "$REPO_ROOT/scripts/01-constants.sh"
    source "$REPO_ROOT/scripts/11a-llm-registry.sh"
    source "$REPO_ROOT/scripts/03-design-tokens.sh"
    source "$REPO_ROOT/scripts/05-ui-engine.sh"
    source "$REPO_ROOT/scripts/_startup-env.sh"
    source "$REPO_ROOT/scripts/prompt-sets.sh"
    source "$REPO_ROOT/scripts/11c-llm-server.sh"
    source "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    source "$REPO_ROOT/scripts/11b-llm-autotune.sh"
    source "$REPO_ROOT/scripts/11e-llm-model.sh"
    export LLM_REGISTRY="$STUB_DIR/models.conf"
    export LLAMA_MODEL_DIR="$STUB_DIR/active"; mkdir -p "$LLAMA_MODEL_DIR"
    export LLM_STATE_DIR="$STUB_DIR/state"; mkdir -p "$LLM_STATE_DIR"
    export ACTIVE_LLM_FILE="$STUB_DIR/active_llm"
    export FERMION_PORT=18096
    export CALLS="$STUB_DIR/calls"; : > "$CALLS"
    python3 - "$LLM_REGISTRY" <<'PY'
import sys
rows = [
    (1, "Qwen GGUF", "qwen.gguf", "4.0G", "Q4/q8_0/q8_0", "qwen2",
     "32768", "32768", "native", "yes"),
    (15, "Neutrino-2", "Neutrino-2/neutrino-2-server.weights", "4.5G",
     "fermion/auto/auto", "neutrino2", "131072", "32768", "fermion", "no"),
]
with open(sys.argv[1], "w") as fh:
    for num, name, f, size, quant, arch, gguf_ctx, ctx, backend, tuned in rows:
        fields = [""] * 53
        fields[0] = str(num); fields[1] = name; fields[2] = f
        fields[3] = size; fields[4] = quant; fields[5] = arch
        fields[6] = "999"; fields[7] = gguf_ctx; fields[8] = ctx
        fields[12] = "1"; fields[14] = backend; fields[15] = "auto"
        fields[16] = "on"; fields[17] = "0"; fields[18] = tuned
        fields[19] = "no"; fields[20] = "no"
        fh.write("|".join(fields) + "\n")
PY
    __model_autotune_clean_room() { printf 'gguf-autotune %s\n' "$*" >> "$CALLS"; return "${STUB_GGUF_RC:-0}"; }
    __model_fermion_autotune() { printf 'fermion-autotune %s\n' "$*" >> "$CALLS"; return 0; }
    __model_fermion_eval() { printf 'fermion-eval %s\n' "$*" >> "$CALLS"; return 0; }
    _tac_retired_reason() { return 1; }
    # Fermion row alone dispatches __model_fermion_autotune.
    run model autotune 15
    [ "$status" -eq 0 ] || { echo "rc=$status: $output"; return 1; }
    grep -qx 'fermion-autotune 15' "$CALLS"
    # Mixed list runs both GGUF and Fermion rows.
    : > "$CALLS"
    run model autotune 1 15
    [ "$status" -eq 0 ] || { echo "mixed rc=$status: $output"; return 1; }
    grep -qx 'gguf-autotune 1' "$CALLS"
    grep -qx 'fermion-autotune 15' "$CALLS"
    # A GGUF stop code (3) defers Fermion row until after restart.
    : > "$CALLS"
    STUB_GGUF_RC=3 run model autotune 1 15
    [ "$status" -eq 3 ] || { echo "stop rc=$status: $output"; return 1; }
    ! grep -qx 'fermion-autotune 15' "$CALLS"
    # model eval 15 dispatches __model_fermion_eval.
    : > "$CALLS"
    run model eval 15
    [ "$status" -eq 0 ] || { echo "eval rc=$status: $output"; return 1; }
    grep -qx 'fermion-eval 15' "$CALLS"
}

@test "model bench auto-autotunes untuned Fermion and indicative Basalt rows and evals missing evals" {
    export HOME="$STUB_DIR/home"; mkdir -p "$HOME"
    source "$REPO_ROOT/scripts/01-constants.sh"
    source "$REPO_ROOT/scripts/11a-llm-registry.sh"
    source "$REPO_ROOT/scripts/03-design-tokens.sh"
    source "$REPO_ROOT/scripts/05-ui-engine.sh"
    source "$REPO_ROOT/scripts/_startup-env.sh"
    source "$REPO_ROOT/scripts/prompt-sets.sh"
    source "$REPO_ROOT/scripts/11c-llm-server.sh"
    source "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    source "$REPO_ROOT/scripts/11b-llm-autotune.sh"
    source "$REPO_ROOT/scripts/11e-llm-model.sh"
    export LLM_REGISTRY="$STUB_DIR/models.conf"
    export LLAMA_MODEL_DIR="$STUB_DIR/active"; mkdir -p "$LLAMA_MODEL_DIR"
    export LLM_STATE_DIR="$STUB_DIR/state"; mkdir -p "$LLM_STATE_DIR/evals/latest"
    export ACTIVE_LLM_FILE="$STUB_DIR/active_llm"
    export CALLS="$STUB_DIR/calls"; : > "$CALLS"
    # Row 14: indicative Basalt (already has eval artefact -> re-autotune only).
    # Row 15: untuned Fermion (no eval artefact -> autotune + eval).
    touch "$LLM_STATE_DIR/evals/latest/pack.basalt.outcomes.json"
    printf '%s\n' "$LLM_REGISTRY_HEADER" > "$LLM_REGISTRY"
    python3 - "$LLM_REGISTRY" <<'PY'
import sys
rows = [
    (14, "Qwen4-Basalt", "pack.basalt", "32.0G", "basalt/k8v4/k8v4", "basalt",
     "32768", "32768", "basalt", "yes", "indicative"),
    (15, "Neutrino-2", "Neutrino-2/neutrino-2-server.weights", "4.5G",
     "fermion/auto/auto", "neutrino2", "131072", "32768", "fermion", "no", ""),
]
with open(sys.argv[1], "a") as fh:
    for num, name, f, size, quant, arch, gguf_ctx, ctx, backend, tuned, ms in rows:
        fields = [""] * 53
        fields[0] = str(num); fields[1] = name; fields[2] = f
        fields[3] = size; fields[4] = quant; fields[5] = arch
        fields[6] = "999"; fields[7] = gguf_ctx; fields[8] = ctx
        fields[12] = "1"; fields[14] = backend; fields[15] = "auto"
        fields[16] = "on"; fields[17] = "0"; fields[18] = tuned
        fields[19] = "no"; fields[20] = "no"; fields[44] = ms
        fh.write("|".join(fields) + "\n")
PY
    __model_bench() { printf 'gguf-bench %s\n' "$*" >> "$CALLS"; return 0; }
    __model_basalt_autotune() { printf 'basalt-autotune %s kv=%s\n' "$1" "${2:-}" >> "$CALLS"; return 0; }
    __model_basalt_eval() { printf 'basalt-eval %s\n' "$1" >> "$CALLS"; return 0; }
    __model_fermion_autotune() { printf 'fermion-autotune %s kv=%s\n' "$1" "${2:-}" >> "$CALLS"; return 0; }
    __model_fermion_eval() { printf 'fermion-eval %s\n' "$1" >> "$CALLS"; return 0; }
    # Bare `model bench`: runs GGUF, re-autotunes indicative Basalt #14 (skips eval),
    # autotunes + evals untuned Fermion #15.
    run model bench
    [ "$status" -eq 0 ] || { echo "bare bench rc=$status: $output"; return 1; }
    grep -qx 'gguf-bench ' "$CALLS"
    grep -qx 'basalt-autotune 14 kv=k8v4' "$CALLS"
    ! grep -qx 'basalt-eval 14' "$CALLS"
    grep -qx 'fermion-autotune 15 kv=' "$CALLS"
    grep -qx 'fermion-eval 15' "$CALLS"
    # Explicit `model bench 15`: dispatches __model_fermion_autotune 15.
    : > "$CALLS"
    run model bench 15
    [ "$status" -eq 0 ] || { echo "bench 15 rc=$status: $output"; return 1; }
    grep -qx 'fermion-autotune 15 kv=auto' "$CALLS"
}
