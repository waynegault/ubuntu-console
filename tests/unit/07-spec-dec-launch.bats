#!/usr/bin/env bats
# ==============================================================================
# SPEC-DEC-004: speculative-decoding launch flags + registry schema v5.
#
# `model use` must accept draft/ngram settings and pass only VERIFIED
# llama.cpp flags (--spec-draft-model, --spec-type ngram-mod,
# --spec-ngram-mod-n-max/-n-min, --spec-draft-n-max, --spec-draft-device).
# The registry gains 6 spec columns (27-32); profile-save records the
# autotune block-size winner per model.  On the 4 GB card the draft default
# is CPU placement (--spec-draft-device none).
#
# REF: "Speculative Decoding on CPUs — Nearly 4x Faster Token Generation with
# DFlash" (Intel, TDS 2026)
# https://towardsdatascience.com/speculative-decoding-on-cpus-nearly-4x-faster-token-generation-with-dflash/
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
TMPDIR_BATS="$(mktemp -d)"

setup() {
    # shellcheck source=scripts/01-constants.sh
    source "$REPO_ROOT/scripts/01-constants.sh"
    # shellcheck source=scripts/11d-llm-gpu.sh
    source "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    # shellcheck source=scripts/11a-llm-registry.sh
    source "$REPO_ROOT/scripts/11a-llm-registry.sh"
    # shellcheck source=scripts/11b-llm-autotune.sh
    source "$REPO_ROOT/scripts/11b-llm-autotune.sh"
    export LLM_REGISTRY="$TMPDIR_BATS/models.conf"
}

teardown() {
    rm -rf "$TMPDIR_BATS"
}

@test "spec-dec-004: __spec_launch_flags emits only verified flags (ngram)" {
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        LLM_SPEC_TYPE=ngram LLM_SPEC_DRAFT_N_MAX=8 __spec_launch_flags
    ' _ "$REPO_ROOT"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"--spec-type"* ]] && [[ "$output" == *"ngram-mod"* ]]
    [[ "$output" == *"--spec-ngram-mod-n-max"* ]] && [[ "$output" == *"8"* ]]
    [[ "$output" == *"--spec-ngram-mod-n-min"* ]]
    # No removed flags anywhere.
    [[ "$output" != *"--speculative-ngram"* ]]
    [[ "$output" != *"--draft-model"* ]]
}

@test "spec-dec-004: the row's columns can be passed positionally, and env still wins" {
    # Catches: SPEC-DEC-004 going quiet again.  `model use` handed the row to this
    # builder through caller-locals that nothing read in its own body, so a change to
    # that handoff was invisible — shellcheck called the five locals unused and was
    # right to.  Passing them positionally makes the handoff textual; the flags must
    # appear with NO row_spec_*/LLM_SPEC_* in the environment.
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        unset LLM_SPEC_TYPE LLM_SPEC_DRAFT_MODEL LLM_SPEC_DRAFT_N_MAX LLM_SPEC_DRAFT_NGL LLM_SPEC_DRAFT_DEVICE
        __spec_launch_flags draft-mtp "" 2 "" ""
    ' _ "$REPO_ROOT"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"--spec-type"* ]] && [[ "$output" == *"draft-mtp"* ]]
    [[ "$output" == *"--spec-draft-n-max"* ]]

    # An operator override outranks the row: env > positional > defaults.
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        LLM_SPEC_TYPE=ngram LLM_SPEC_DRAFT_N_MAX=8 __spec_launch_flags draft-mtp "" 2 "" ""
    ' _ "$REPO_ROOT"
    [[ "$output" == *"ngram-mod"* ]]
    [[ "$output" != *"draft-mtp"* ]]
}

@test "spec-dec-004: __spec_launch_flags CPU-places a draft model by default" {
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        TAC_HOST_PROFILE_SHARED_MEMORY=0 LLM_SPEC_DRAFT_MODEL=/models/draft.gguf __spec_launch_flags
    ' _ "$REPO_ROOT"
    [[ "$output" == *"--spec-draft-model"* ]]
    [[ "$output" == *"--spec-draft-device"* ]]
    [[ "$output" == *"none"* ]]
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        TAC_HOST_PROFILE_SHARED_MEMORY=1 LLM_SPEC_DRAFT_MODEL=/models/draft.gguf __spec_launch_flags
    ' _ "$REPO_ROOT"
    [[ "$output" == *"--spec-draft-ngl"* ]]
    [[ "$output" != *"--spec-draft-device"* ]]
}

@test "spec-dec-004: __spec_launch_flags honours ngl and disabled knobs" {
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        LLM_SPEC_DRAFT_MODEL=/models/draft.gguf LLM_SPEC_DRAFT_NGL=20 __spec_launch_flags
    ' _ "$REPO_ROOT"
    [[ "$output" == *"--spec-draft-ngl"* ]] && [[ "$output" == *"20"* ]]
    [[ "$output" != *"--spec-draft-device"* ]]
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        LLM_SPEC_DRAFT_MODEL=/models/draft.gguf LLM_SPEC_DRAFT_ENABLED=0 __spec_launch_flags
    ' _ "$REPO_ROOT"
    [[ -z "$output" ]]
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        __spec_launch_flags
    ' _ "$REPO_ROOT"
    [[ -z "$output" ]]
}

@test "spec-dec-004: profile-save writes the spec fields into a v5 registry" {
    cat > "$LLM_REGISTRY" <<'EOF'
#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram|prefill_tps|p2_ctx|p2_batch|p2_ubatch|p2_tps|p2_prefill
1|Model One|model-one.gguf|1.0G|Q4_K_M/q8_0|qwen2|24|4096|6|1024|256|1|1024|llama_server|auto|on|0|no|no|no
EOF
    __llm_autotune_profile_save "1" "native" "4096" "1024" "256" "1" "256" "12.3" \
        "" "" "" "" "" "" "" "Q4_K_M/q8_0/q8_0" "24" \
        "ngram" "" "16" "" "" "6.67"
    local row
    row=$(grep "^1|" "$LLM_REGISTRY")
    # DERIVED: the writers converge the row on the header, so assert the two AGREE rather
    # than pinning a width that every schema change moves.  The specific columns are
    # pinned below, so nothing about the ordering is lost.
    [[ "$(echo "$row" | awk -F'|' '{print NF}')" == "$(awk -F'|' 'NR==1{print NF}' "$LLM_REGISTRY")" ]]
    # spec_type(27), spec_draft_n_max(29), spec_accept_len(32).
    [[ "$(echo "$row" | cut -d'|' -f28)" == "ngram" ]]
    [[ "$(echo "$row" | cut -d'|' -f30)" == "16" ]]
    [[ "$(echo "$row" | cut -d'|' -f33)" == "6.67" ]]
    # The header is the schema, so pin its TAIL BY NAME rather than by field count - names
    # are the spec, the count is arithmetic that a schema change moves.
    local header
    header=$(head -1 "$LLM_REGISTRY")
    # The provenance block is matched as an ORDERED SUBSTRING, not a tail: 8d144104 appended
    # llama_build/llama_build_prev after ctx_policy, and a tail match reds on a schema that grew.
    [[ "$header" == *"|bench_avg_prompt_tokens|repeat_penalty|repeat_last_n|meas_load|meas_n|meas_spread_pct|meas_drift_pct|meas_state|ctx_policy"* ]]
}

@test "spec-dec-004: remap carries the spec fields across a renumber" {
    cat > "$TMPDIR_BATS/old.conf" <<'EOF'
#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram|prefill_tps|p2_ctx|p2_batch|p2_ubatch|p2_tps|p2_prefill|spec_type|spec_draft_model|spec_draft_n_max|spec_draft_ngl|spec_draft_device|spec_accept_len
1|Model One|model-one.gguf|1.0G|Q4_K_M/q8_0|qwen2|24|4096|6|1024|256|1|1024|llama_server|auto|on|0|yes|no|no|||||||ngram||16|||6.67
EOF
    cp "$TMPDIR_BATS/old.conf" "$TMPDIR_BATS/new.conf"
    __llm_autotune_profiles_remap_by_registry "$TMPDIR_BATS/old.conf" "$TMPDIR_BATS/new.conf"
    local row
    row=$(grep "^1|" "$TMPDIR_BATS/new.conf")
    [[ "$(echo "$row" | cut -d'|' -f28)" == "ngram" ]]
    [[ "$(echo "$row" | cut -d'|' -f30)" == "16" ]]
    [[ "$(echo "$row" | cut -d'|' -f33)" == "6.67" ]]
}

@test "spec-dec-004: __spec_launch_flags reads the registry winner" {
    cat > "$LLM_REGISTRY" <<'EOF'
#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram|prefill_tps|p2_ctx|p2_batch|p2_ubatch|p2_tps|p2_prefill|spec_type|spec_draft_model|spec_draft_n_max|spec_draft_ngl|spec_draft_device|spec_accept_len
1|Model One|model-one.gguf|1.0G|Q4_K_M/q8_0|qwen2|24|4096|6|1024|256|1|1024|llama_server|auto|on|0|yes|no|no|||||||ngram||16|||6.67
EOF
    echo "model-one.gguf" > "$TMPDIR_BATS/active_llm"
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        export LLM_REGISTRY="$2/models.conf"
        export ACTIVE_LLM_FILE="$2/active_llm"
        __spec_block_size
    ' _ "$REPO_ROOT" "$TMPDIR_BATS"
    [[ "$output" == "16" ]]
}

# v42/v105: a MODEL-BASED draft type must be NAMED on the argv, and a row's spec
# columns must actually reach the launch.  Before these, __spec_launch_flags emitted
# --spec-type only for `ngram` (a row with draft-dflash launched the file with no type
# and llama-server used its own default) and __model_use never assigned row_spec_* at
# all (the fields were parsed as `_row_spec_*` and dropped).  Criterion: the adopted
# Qwen3.8-27B DFlash configuration — measured 2026-11-09 at ~1.5x — ran with
# --spec-type draft-dflash, --spec-draft-n-max 7, --spec-draft-ngl and draft backend
# sampling, so that exact argv is what a row must produce.
@test "spec-dec-004: __spec_launch_flags NAMES a model-based draft type" {
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        row_spec_type=draft-dflash row_spec_draft_model=/models/d.gguf \
            row_spec_n_max=7 row_spec_ngl=999 __spec_launch_flags
    ' _ "$REPO_ROOT"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"--spec-type"* ]] && [[ "$output" == *"draft-dflash"* ]]
    [[ "$output" == *"--spec-draft-n-max"* ]]
    [[ "$output" == *"--spec-draft-ngl"* ]]
    [[ "$output" == *"--spec-draft-backend-sampling"* ]]

    # The sampler ships with the type, and 0 turns it off without dropping the type.
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        row_spec_type=draft-dflash row_spec_draft_model=/models/d.gguf \
            LLM_SPEC_DRAFT_BACKEND_SAMPLING=0 __spec_launch_flags
    ' _ "$REPO_ROOT"
    [[ "$output" == *"--spec-type"* ]]
    [[ "$output" != *"--spec-draft-backend-sampling"* ]]

    # An unrecognised type is SAID on stderr; it never silently becomes the default.
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        row_spec_type=draft-bogus row_spec_draft_model=/models/d.gguf __spec_launch_flags
    ' _ "$REPO_ROOT"
    [[ "$output" != *"--spec-type"* ]]
    [[ "$output" == *"unknown spec_type draft-bogus"* ]]
}

@test "spec-dec-004: model use hands a row's spec columns to the launch" {
    cat > "$TMPDIR_BATS/wired.conf" <<'EOF'
#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram|prefill_tps|p2_ctx|p2_batch|p2_ubatch|p2_tps|p2_prefill|spec_type|spec_draft_model|spec_draft_n_max|spec_draft_ngl|spec_draft_device|spec_accept_len
1|Model One|model-one.gguf|1.0G|Q4_K_M/q8_0|qwen2|999|4096|6|1024|256|1|1024|llama_server|auto|on|0|yes|no|no|||||||draft-dflash|d.gguf|7|999||
EOF
    run bash -c '
        source "$1/scripts/01-constants.sh"
        source "$1/scripts/11a-llm-registry.sh"
        source "$1/scripts/11d-llm-gpu.sh"
        source "$1/scripts/11e-llm-model.sh"
        export LLM_REGISTRY="$2/wired.conf"
        __model_use_resolve_model 1 >/dev/null 2>&1
        __spec_launch_flags
    ' _ "$REPO_ROOT" "$TMPDIR_BATS"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"--spec-type"* ]] && [[ "$output" == *"draft-dflash"* ]]
    [[ "$output" == *"d.gguf"* ]]
    [[ "$output" == *"--spec-draft-n-max"* ]]
}

# ------------------------------------------------------------------------------
# Two defects measured 2026-11-10 while setting up Qwen3.8-27B BF16 + its MTP draft.
# Both are "the row was read and then silently not honoured", the class SPEC-DEC-004
# exists to prevent.
# ------------------------------------------------------------------------------

@test "spec-dec-004: a row's draft model resolves against the store, not the cwd" {
    # Fails if: the column is passed through verbatim.  The server's cwd is the repo, so
    # `--spec-draft-model mtp-....gguf` names a file that is not there and the draft never
    # loads.  The row's own file column already follows this convention.
    mkdir -p "$TMPDIR_BATS/store"
    : > "$TMPDIR_BATS/store/draft-mtp.gguf"
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        LLAMA_MODEL_DIR="$2/store"
        row_spec_type=draft-mtp row_spec_draft_model=draft-mtp.gguf __spec_launch_flags
    ' _ "$REPO_ROOT" "$TMPDIR_BATS"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"$TMPDIR_BATS/store/draft-mtp.gguf"* ]] \
        || { echo "the draft path was not resolved against the store: $output"; return 1; }
    # Control: an ABSOLUTE path is left exactly as given.
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        LLAMA_MODEL_DIR="$2/store"
        row_spec_type=draft-mtp row_spec_draft_model=/elsewhere/d.gguf __spec_launch_flags
    ' _ "$REPO_ROOT" "$TMPDIR_BATS"
    [[ "$output" == *"/elsewhere/d.gguf"* ]]
    # Control: a relative path that is NOT in the store is not invented into one.
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        LLAMA_MODEL_DIR="$2/store"
        row_spec_type=draft-mtp row_spec_draft_model=nowhere.gguf __spec_launch_flags
    ' _ "$REPO_ROOT" "$TMPDIR_BATS"
    [[ "$output" == *"nowhere.gguf"* ]]
    [[ "$output" != *"$TMPDIR_BATS/store/nowhere.gguf"* ]]
}

@test "spec-dec-004: a row's draft ngl is not overridden by the exported default" {
    # Fails if: env.sh's default is a non-empty "0".  `${LLM_SPEC_DRAFT_NGL:-...}` only
    # falls through on EMPTY, so a "0" default outranked every row and CPU-pinned every
    # draft — measured: the row carried 999 and the argv still said `--spec-draft-device none`.
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        unset LLM_SPEC_DRAFT_NGL
        row_spec_type=draft-mtp row_spec_draft_model=/models/d.gguf row_spec_ngl=999 __spec_launch_flags
    ' _ "$REPO_ROOT"
    [[ "$output" == *"--spec-draft-ngl"* ]] && [[ "$output" == *"999"* ]] \
        || { echo "the row's ngl did not reach the launch: $output"; return 1; }
    [[ "$output" != *"--spec-draft-device"* ]]
}

@test "env.sh: LLM_SPEC_DRAFT_NGL is EMPTY by default so a row can set it" {
    # The default lives in env.sh, which is the non-interactive library loader; sourcing it
    # in a clean environment must leave the knob unset (empty), not "0".
    run env -u LLM_SPEC_DRAFT_NGL bash -c '
        set -u
        source "$1/env.sh" >/dev/null 2>&1
        printf "[%s]" "${LLM_SPEC_DRAFT_NGL:-}"
    ' _ "$REPO_ROOT"
    [[ "$status" -eq 0 ]]
    [[ "$output" == "[]" ]] || { echo "the default is not empty: $output"; return 1; }
    # Control: an explicit value still survives the default.
    run env LLM_SPEC_DRAFT_NGL=24 bash -c '
        source "$1/env.sh" >/dev/null 2>&1
        printf "[%s]" "${LLM_SPEC_DRAFT_NGL:-}"
    ' _ "$REPO_ROOT"
    [[ "$output" == "[24]" ]]

    # In-file draft-mtp (no spec_draft_model) still emits --spec-type draft-mtp and --spec-draft-n-max.
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        row_spec_type=draft-mtp row_spec_n_max=3 __spec_launch_flags
    ' _ "$REPO_ROOT"
    [[ "$output" == *"--spec-type"* ]] && [[ "$output" == *"draft-mtp"* ]]
    [[ "$output" == *"--spec-draft-n-max"* ]] && [[ "$output" == *"3"* ]]
    [[ "$output" != *"--spec-draft-model"* ]]
}

@test "spec sampling: probabilistic emits the flag, greedy and ngram do not" {
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        unset LLM_SPEC_TYPE LLM_SPEC_DRAFT_MODEL LLM_SPEC_DRAFT_SAMPLING
        __spec_launch_flags draft-dflash2 /models/d.gguf 5 999 "" probabilistic
    ' _ "$REPO_ROOT"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"--spec-draft-sampling"* ]]
    [[ "$output" == *"probabilistic"* ]]

    # Greedy is the binary default the sweep measured: no flag, so the row
    # still launches on a build without --spec-draft-sampling.
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        unset LLM_SPEC_TYPE LLM_SPEC_DRAFT_MODEL LLM_SPEC_DRAFT_SAMPLING
        __spec_launch_flags draft-dflash2 /models/d.gguf 5 999 "" greedy
    ' _ "$REPO_ROOT"
    [[ "$output" != *"--spec-draft-sampling"* ]]

    # ngram has no draft sampler; the mode must not leak onto its argv.
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        unset LLM_SPEC_TYPE LLM_SPEC_DRAFT_MODEL LLM_SPEC_DRAFT_SAMPLING
        __spec_launch_flags ngram "" 8 "" "" probabilistic
    ' _ "$REPO_ROOT"
    [[ "$output" != *"--spec-draft-sampling"* ]]

    # An unrecognised mode warns and launches greedy, never a guessed flag.
    run bash -c '
        source "$1/scripts/11d-llm-gpu.sh"
        unset LLM_SPEC_TYPE LLM_SPEC_DRAFT_MODEL LLM_SPEC_DRAFT_SAMPLING
        __spec_launch_flags draft-dflash2 /models/d.gguf 5 999 "" bogus
    ' _ "$REPO_ROOT"
    [[ "$output" == *"unknown spec_draft_sampling bogus"* ]]
    [[ "$output" != *"--spec-draft-sampling"* ]]
}
