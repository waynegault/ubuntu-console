#!/usr/bin/env bats
# ==============================================================================
# Unit — the console's `hf` wrapper (scripts/04-aliases.sh)
# ==============================================================================
# Requirement (Wayne, 2026-12-11): a model download lands at the store's own
# convention `$LLAMA_MODEL_DIR/<model>/<QUANT>/`, passed as --local-dir — never the
# hub-cache tree (blobs + symlinked snapshots), which llama.cpp does not follow.
# The target is derived by tools/hf_local.py and REFUSED when it cannot be named.
#
# Each case catches one concrete wrong outcome:
#   - a single-file download left in the hub cache or at the store root
#   - an --include download bypassing llm-pull's staged move
#   - a bare repo download writing several quants into one directory
#   - a caller's explicit --local-dir being rewritten (llm-pull's own staged pull)
#   - a non-GGUF or non-model download being dragged into the model store
#
# Hermetic: `hf` and `llm-pull` are stubs that only record their argv; nothing
# contacts Hugging Face and no real binary is executed.
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export HOME="$BATS_TEST_TMPDIR/home"
    export TAC_CACHE_DIR="$BATS_TEST_TMPDIR/cache"
    mkdir -p "$HOME" "$TAC_CACHE_DIR"

    # shellcheck source=env.sh
    source "$REPO_ROOT/env.sh"

    # The host profile names the real store; pin it into the sandbox so the case
    # asserts the path the wrapper actually uses, not this box's ~/models/active.
    MODEL_DIR="$BATS_TEST_TMPDIR/models-active"
    mkdir -p "$MODEL_DIR"
    export LLAMA_MODEL_DIR="$MODEL_DIR"
    export HF_HUB_CACHE="$MODEL_DIR"

    STUB_DIR="$BATS_TEST_TMPDIR/stubs"
    mkdir -p "$STUB_DIR"
    export HF_CALL_LOG="$BATS_TEST_TMPDIR/hf-calls"
    export PULL_CALL_LOG="$BATS_TEST_TMPDIR/pull-calls"
    : > "$HF_CALL_LOG"
    : > "$PULL_CALL_LOG"

    cat > "$STUB_DIR/hf" <<'STUB'
#!/usr/bin/env bash
{ printf 'hf:'; printf ' %s' "$@"; printf '\n'; } >> "$HF_CALL_LOG"
STUB
    cat > "$STUB_DIR/llm-pull" <<'STUB'
#!/usr/bin/env bash
{ printf 'dir=%s target=%s' "${LLM_MODELS_DIR:-}" "${LLM_PULL_TARGET:-}"; printf ' %s' "$@"; printf '\n'; } >> "$PULL_CALL_LOG"
STUB
    chmod +x "$STUB_DIR/hf" "$STUB_DIR/llm-pull"
    export PATH="$STUB_DIR:$PATH"
}

@test "hf download <repo> <file.gguf> lands in <model>/<QUANT>" {
    run hf download Qwen/Qwen3-8B-GGUF Qwen3-8B-Q4_K_M.gguf
    [ "$status" -eq 0 ]

    run grep -qF -- "--local-dir $MODEL_DIR/Qwen3-8B/Q4_K_M" "$HF_CALL_LOG"
    [ "$status" -eq 0 ]
}

@test "hf download --include is routed through llm-pull into <model>/<QUANT>" {
    run hf download unsloth/GLM-4.5-Air-GGUF \
        --include '*UD-Q4_K_XL-0000*-of-00002.gguf' --revision main
    [ "$status" -eq 0 ]

    run grep -qF -- "dir=$MODEL_DIR target=GLM-4.5-Air/UD-Q4_K_XL unsloth/GLM-4.5-Air-GGUF *UD-Q4_K_XL-0000*-of-00002.gguf --revision main" \
        "$PULL_CALL_LOG"
    [ "$status" -eq 0 ]

    # The real hf must not run for this shape, or the store gains a nested copy too.
    [ ! -s "$HF_CALL_LOG" ]
}

@test "a repo-relative GGUF path is moved into <model>/<QUANT>" {
    run hf download ISTA-DASLab/GSQ-RCO-GGUF Q2_0/model-00002-of-00002.gguf
    [ "$status" -eq 0 ]

    run grep -qF -- "dir=$MODEL_DIR target=GSQ-RCO/Q2_0 ISTA-DASLab/GSQ-RCO-GGUF Q2_0/model-00002-of-00002.gguf" \
        "$PULL_CALL_LOG"
    [ "$status" -eq 0 ]
    [ ! -s "$HF_CALL_LOG" ]
}

@test "two repo-relative GGUF paths each go through llm-pull, same target" {
    run hf download owner/repo Q2_0/a-00001-of-00002.gguf Q2_0/a-00002-of-00002.gguf
    [ "$status" -eq 0 ]

    run grep -c '^dir=.*target=repo/Q2_0' "$PULL_CALL_LOG"
    [ "$output" -eq 2 ]
    [ ! -s "$HF_CALL_LOG" ]
}

@test "a bare repo download is REFUSED: several quants cannot share one directory" {
    run hf download Qwen/Qwen3-8B-GGUF
    [ "$status" -ne 0 ]
    [[ "$output" == *"bare repo download"* ]]

    [ ! -s "$HF_CALL_LOG" ]
}

@test "two --include flags are refused, not flattened" {
    run hf download owner/repo --include '*.gguf' --include '*.json'
    [ "$status" -ne 0 ]

    # llm-pull takes one glob; delegating would silently drop the first.
    [ ! -s "$PULL_CALL_LOG" ]
    [ ! -s "$HF_CALL_LOG" ]
}

@test "a mixed-quant file list is refused" {
    run hf download owner/repo m-Q4_K_M.gguf m-Q8_0.gguf
    [ "$status" -ne 0 ]
    [[ "$output" == *"mixed quants"* ]]
    [ ! -s "$HF_CALL_LOG" ]
}

@test "a GGUF with no quant token is refused" {
    run hf download owner/repo model.gguf
    [ "$status" -ne 0 ]
    [[ "$output" == *"no quant token"* ]]
    [ ! -s "$HF_CALL_LOG" ]
}

@test "an explicit --local-dir is passed through untouched" {
    run hf download owner/repo model.gguf --local-dir /tmp/elsewhere
    [ "$status" -eq 0 ]

    run grep -qxF -- "hf: download owner/repo model.gguf --local-dir /tmp/elsewhere" \
        "$HF_CALL_LOG"
    [ "$status" -eq 0 ]
}

@test "a non-GGUF file is not dragged into the model store" {
    run hf download owner/repo config.json
    [ "$status" -eq 0 ]

    run grep -qF -- "--local-dir" "$HF_CALL_LOG"
    [ "$status" -ne 0 ]
}

@test "a dataset download is left to hf" {
    run hf download owner/data --repo-type dataset
    [ "$status" -eq 0 ]

    run grep -qF -- "--local-dir" "$HF_CALL_LOG"
    [ "$status" -ne 0 ]
}

@test "other hf subcommands are not parsed" {
    run hf auth whoami
    [ "$status" -eq 0 ]

    run grep -qxF -- "hf: auth whoami" "$HF_CALL_LOG"
    [ "$status" -eq 0 ]
}
