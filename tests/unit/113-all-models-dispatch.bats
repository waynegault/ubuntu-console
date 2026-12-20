#!/usr/bin/env bats
# =============================================================================
# All-models hardening (2026-12-20): every registry row reaches its own
# engine exactly once. Mixed GGUF/Basalt lists dropped rows, autotune all
# never reached the Basalt pack, eval on a Basalt row autotuned it, and
# model use silently swallowed unknown flags. Engines are stubbed recorders;
# this proves dispatch, not hardware loading.
# =============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    TMP="$(mktemp -d)"
    export HOME="$TMP/home"; mkdir -p "$HOME"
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
    export LLM_REGISTRY="$TMP/models.conf"
    export LLAMA_MODEL_DIR="$TMP/active"; mkdir -p "$LLAMA_MODEL_DIR"
    export LLM_STATE_DIR="$TMP/state"; mkdir -p "$LLM_STATE_DIR"
    export ACTIVE_LLM_FILE="$TMP/active_llm"
    export LLM_PORT=18097
    export CALLS="$TMP/calls"; : > "$CALLS"
    # Six rows like Wayne's ASUS: 1-5 GGUF (4 Glimmer), 6 Basalt pack.
    python3 - "$LLM_REGISTRY" <<'PY'
import sys
rows = [
    (1, "Llama 1B", "llama.gguf", "llama_server"),
    (2, "Qwen 3B", "qwen3b.gguf", "llama_server"),
    (3, "Coder Next", "coder.gguf", "llama_server"),
    (4, "Glimmer", "muse-glimmer-1.5-30b/Muse-Glimmer.gguf", "llama_server"),
    (5, "Qwen4 GGUF", "qwen4.gguf", "llama_server"),
    (6, "Qwen4 Basalt", "qwen4/basalt-NVFP4/pack.basalt", "basalt"),
]
with open(sys.argv[1], "w") as fh:
    for num, name, f, backend in rows:
        fields = [""] * 51
        fields[0] = str(num); fields[1] = name; fields[2] = f
        fields[3] = "1.0G"; fields[4] = "Q4/q8_0/q8_0"; fields[5] = "qwen2"
        fields[6] = "999"; fields[7] = "32768"; fields[8] = "32768"
        fields[14] = backend
        fh.write("|".join(fields) + "\n")
PY
    __model_autotune_clean_room() { printf 'gguf-autotune %s\n' "$*" >> "$CALLS"; return "${STUB_GGUF_RC:-0}"; }
    __model_basalt_autotune() { printf 'basalt-autotune %s ctx=%s\n' "$1" "${TAC_CTX_SIZE:-}" >> "$CALLS"; return "${STUB_BASALT_RC:-0}"; }
    __model_bench() { printf 'gguf-bench %s\n' "$*" >> "$CALLS"; return "${STUB_GGUF_BENCH_RC:-0}"; }
    _tac_retired_reason() { return 1; }
}

teardown() { rm -rf "$TMP"; }

@test "dispatch: autotune mixed rows reach both engines exactly once" {
    run model autotune 4 6 5
    [[ "$status" -eq 0 ]]
    grep -qx 'gguf-autotune 4 5' "$CALLS"
    grep -q '^basalt-autotune 6' "$CALLS"
}

@test "dispatch: autotune basalt-first does not drop later GGUF rows" {
    run model autotune 6 4
    [[ "$status" -eq 0 ]]
    grep -qx 'gguf-autotune 4' "$CALLS"
    grep -q '^basalt-autotune 6' "$CALLS"
}

@test "dispatch: autotune all reaches the Basalt row" {
    run model autotune all
    [[ "$status" -eq 0 ]]
    grep -qx 'gguf-autotune --all-but-done' "$CALLS"
    grep -q '^basalt-autotune 6' "$CALLS"
}

@test "dispatch: autotune --ctx-size is honoured by the Basalt arm" {
    run model autotune 6 --ctx-size 131072
    [[ "$status" -eq 0 ]]
    grep -qx 'basalt-autotune 6 ctx=131072' "$CALLS"
}

@test "dispatch: adapter stop names Basalt rows not run" {
    STUB_GGUF_RC=3 run model autotune 4 6
    [[ "$status" -eq 3 ]]
    [[ "$output" == *"Basalt row(s) 6 not run"* ]]
    ! grep -q 'basalt-autotune' "$CALLS"
}

@test "dispatch: chunk stop (rc 4) defers Basalt instead of running it into the armed restart" {
    STUB_GGUF_RC=4 run model autotune 4 6
    [[ "$status" -eq 4 ]]
    [[ "$output" == *"Basalt row(s) 6 not run"* ]]
    ! grep -q 'basalt-autotune' "$CALLS"
    : > "$CALLS"
    STUB_GGUF_RC=4 run model autotune all
    [[ "$status" -eq 4 ]]
    [[ "$output" == *"CHUNK DONE for this boot"* ]]
    ! grep -q 'basalt-autotune' "$CALLS"
}

@test "dispatch: bench mixed rows partition; Basalt eval is fail-soft with a report" {
    run model bench 4 6
    [[ "$status" -eq 0 ]]
    grep -qx 'gguf-bench 4' "$CALLS"
    grep -q '^basalt-autotune 6' "$CALLS"
    : > "$CALLS"
    # Off-Spark, a Basalt eval is a structured skip (rc 0), never the old
    # loud refusal and never an autotune in eval's clothing.
    export TAC_HOST_PROFILE_ID="intel-xe-cuda"
    export TAC_HOST_PROFILE_ARCH="x86_64"
    export TAC_HOST_PROFILE_SHARED_MEMORY=0
    run model eval 6
    [[ "$status" -eq 0 ]] || { echo "eval rc=$status: $output"; return 1; }
    [[ "$output" == *"skipped_unsupported_host"* ]]
    [[ ! -s "$CALLS" ]]
    local report="$LLM_STATE_DIR/evals/latest/qwen4_basalt-NVFP4_pack.basalt.capability.json"
    [[ -f "$report" ]] || { echo "no capability report: $output"; return 1; }
    grep -q '"status": "skipped_unsupported_host"' "$report"
    grep -q '"host_supported": false' "$report"
    grep -q '"engine": "basalt"' "$report"
}

@test "dispatch: eval mixed rows aggregate exit codes, first failure wins" {
    __model_basalt_eval() { printf 'basalt-eval %s\n' "$1" >> "$CALLS"; return "${STUB_BASALT_EVAL_RC:-0}"; }
    # GGUF failure is preserved over a later Basalt success...
    STUB_GGUF_BENCH_RC=7 run model eval 4 6
    [[ "$status" -eq 7 ]] || { echo "rc=$status: $output"; return 1; }
    grep -qx 'gguf-bench 4' "$CALLS"
    grep -qx 'basalt-eval 6' "$CALLS"
    # ...a Basalt failure surfaces when GGUF passed...
    : > "$CALLS"
    STUB_BASALT_EVAL_RC=5 run model eval 4 6
    [[ "$status" -eq 5 ]]
    # ...and the first failure is not overwritten by the second.
    STUB_GGUF_BENCH_RC=7 STUB_BASALT_EVAL_RC=5 run model eval 4 6
    [[ "$status" -eq 7 ]]
    # bench --eval-only takes the same eval dispatch, never autotune.
    : > "$CALLS"
    run model bench --eval-only 6
    [[ "$status" -eq 0 ]]
    grep -qx 'basalt-eval 6' "$CALLS"
    ! grep -q 'basalt-autotune' "$CALLS"
}

@test "dispatch: eval with no selectors reaches GGUF sweep and Basalt rows" {
    __model_basalt_eval() { printf 'basalt-eval %s\n' "$1" >> "$CALLS"; return 0; }
    run model eval
    [[ "$status" -eq 0 ]]
    grep -qx 'gguf-bench ' "$CALLS"
    grep -qx 'basalt-eval 6' "$CALLS"
    : > "$CALLS"
    run model bench --eval-only
    [[ "$status" -eq 0 ]]
    grep -qx 'gguf-bench ' "$CALLS"
    grep -qx 'basalt-eval 6' "$CALLS"
}

@test "dispatch: bench/autotune mixed rows preserve the first failure code" {
    STUB_GGUF_BENCH_RC=7 run model bench 4 6
    [[ "$status" -eq 7 ]] || { echo "bench rc=$status"; return 1; }
    STUB_BASALT_RC=5 run model bench 4 6
    [[ "$status" -eq 5 ]]
    STUB_GGUF_BENCH_RC=7 STUB_BASALT_RC=5 run model bench 4 6
    [[ "$status" -eq 7 ]]
    STUB_GGUF_RC=7 STUB_BASALT_RC=5 run model autotune 4 6
    [[ "$status" -eq 7 ]]
    STUB_BASALT_RC=5 run model autotune 4 6
    [[ "$status" -eq 5 ]]
    # The aggregate helper itself: first failure wins, junk is a failure.
    [[ "$(__model_aggregate_rc 0 0)" == "0" ]]
    [[ "$(__model_aggregate_rc 0 5)" == "5" ]]
    [[ "$(__model_aggregate_rc 7 5)" == "7" ]]
    [[ "$(__model_aggregate_rc 7 0)" == "7" ]]
    [[ "$(__model_aggregate_rc '' '')" == "1" ]]
}

@test "identity: already-active no-op breaks on a positive serving mismatch" {
    printf 'qwen4.gguf\n' > "$ACTIVE_LLM_FILE"
    __test_port() { return 0; }
    __llm_is_healthy() { return 0; }
    __model_idle_release_stop() { return 0; }
    # Matching identity: the no-op stands.
    __llm_serving_identity() { printf '/models/qwen4.gguf\n'; return 0; }
    run model use 5
    [[ "$status" -eq 0 ]] || { echo "match rc=$status: $output"; return 1; }
    [[ "$output" == *"already active"* ]]
    # A different model serving the port: not a no-op — the launch path
    # is entered (ensure-downloaded is the first step past the check).
    __llm_serving_identity() { printf '/models/other.gguf\n'; return 1; }
    __model_use_ensure_downloaded() { printf 'ensure-downloaded\n' >> "$CALLS"; return 1; }
    run model use 5
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"serves '/models/other.gguf'"* ]]
    grep -qx 'ensure-downloaded' "$CALLS"
}

@test "dispatch: model use validates flags instead of swallowing them" {
    run model use 4 --ctx-size
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"--ctx-size needs"* ]]
    run model use 4 --bogus 1
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"unknown model use argument"* ]]
}

@test "spec: draft-dflash2 and draft-lilicorr are named, n_max defaults 15" {
    run __spec_launch_flags draft-dflash2 "dflash-x.gguf" "" "" ""
    printf '%s
' "$output" | grep -qx 'draft-dflash2'
    printf '%s
' "$output" | grep -A1 -x -- '--spec-draft-n-max' | grep -qx '15'
    run __spec_launch_flags draft-lilicorr "x-LiLiCorr.gguf" "" "" ""
    printf '%s
' "$output" | grep -qx 'draft-lilicorr'
    run __spec_launch_flags draft-dflash2 "" "" "" ""
    [[ "$output" == *"requires spec_draft_model"* ]]
    run __spec_launch_flags draft-bogus "d.gguf" "" "" ""
    [[ "$output" == *"unknown spec_type"* ]]
    [[ "$output" != *"--spec-draft-model"* ]]
}

@test "kv: sliding-window layers price fixed, not full-context" {
    # Glimmer: 52 layers, 39 SWA window 2048, 2 KV heads, head_dim 128.
    local marginal at128k full128k
    marginal="$(__kv_mb_per_1k 52 2 128 1.06 39)"
    at128k="$(__kv_mb_at_ctx 52 2 128 1.06 131072 39 2048)"
    full128k="$(__kv_mb_at_ctx 52 2 128 1.06 131072 0 0)"
    awk -v m="$marginal" 'BEGIN{exit !(m > 6 && m < 8)}'
    awk -v a="$at128k" -v f="$full128k" 'BEGIN{exit !(a < f / 3)}'
}

@test "list: unknown ctx displays as a dash, never 0 or 4k" {
    [[ "$(__model_list_ctx 0)" == "-" ]]
    [[ "$(__model_list_ctx 1048576)" == "1.0M" ]]
}
