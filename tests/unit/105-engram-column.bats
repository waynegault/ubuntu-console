#!/usr/bin/env bats
# ==============================================================================
# Engram offload verdict in the registry (col 51, schema v67).
#
# The autotune's engram sweep (autotune-model.sh v185) measures two arms — the
# lazy CPU-table argv vs the pre-offload --load-mode none argv — and records the
# winner here.  The column exists so serve (11e v168) can suppress the offload
# flags for a row whose measured verdict was "off", instead of re-deriving a
# choice the certification never made.  "" means the sweep never ran and launch
# auto-detects, which is the ordinary state.
#
# These pin the round trip through the writer, derived from the ONE header
# definition rather than a column number — same contract as 08b-moe-placement.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
TMPDIR_BATS="$(mktemp -d)"

setup() {
    source "$REPO_ROOT/scripts/01-constants.sh"
    source "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    source "$REPO_ROOT/scripts/11a-llm-registry.sh"
    source "$REPO_ROOT/scripts/11b-llm-autotune.sh"
    export LLM_REGISTRY="$TMPDIR_BATS/models.conf"
    export LLAMA_MODEL_DIR="$TMPDIR_BATS/active"
    mkdir -p "$LLAMA_MODEL_DIR"
    : > "$LLAMA_MODEL_DIR/table-one.gguf"
    # A deliberately LEGACY 20-column row: the writer is expected to expand it to
    # the current schema on the first save, which is its documented behaviour.
    cat > "$LLM_REGISTRY" <<'ROWS'
#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram
1|Table One|table-one.gguf|60.0G|Q8_K_XL/q8_0|qwen4exp|999|8192|6|1024|256|1|1024|llama_server|auto|on|0|no|no|no
ROWS
}

teardown() {
    rm -rf "$TMPDIR_BATS"
}

# The column index the ONE header definition gives this name.
engram_col() {
    printf '%s\n' "$LLM_REGISTRY_HEADER" \
        | awk -F'|' '{ for (i = 1; i <= NF; i++) if ($i == "engram") { print i; exit } }'
}

# A save with the verdict in slot 38 (slot 37, moe_placement, stays empty).
# Padded in a loop rather than by counting empty strings: a miscount silently
# shifts the value into another column.
save_with_engram() {
    local value="${1:-}"
    local -a args=("1" "native" "8192" "1024" "256" "1" "1024" "20.0")
    while (( ${#args[@]} < 37 )); do args+=(""); done
    args+=("$value")
    __llm_autotune_profile_save "${args[@]}"
}

@test "engram-column: the header names it, at the position the v67 note claims" {
    local col
    col=$(engram_col)
    [ -n "$col" ] || { echo "engram is not in LLM_REGISTRY_HEADER"; return 1; }
    [ "$col" = "51" ] || { echo "header position is $col, not 51 — update the v67 note"; return 1; }
}

@test "engram-column: a recorded verdict round-trips while the row is expanded to the schema" {
    local col
    col=$(engram_col)
    save_with_engram "off"
    local row
    row=$(grep "^1|" "$LLM_REGISTRY")
    [ "$(echo "$row" | awk -F'|' '{print NF}')" = "$(awk -F'|' 'NR == 1 {print NF}' "$LLM_REGISTRY")" ] \
        || { echo "row width $(echo "$row" | awk -F'|' '{print NF}') disagrees with the header"; return 1; }
    [ "$(echo "$row" | cut -d'|' -f"$col")" = "off" ] \
        || { echo "recorded '$(echo "$row" | cut -d'|' -f"$col")' instead of off"; return 1; }
}

@test "engram-column: the emitted header is the ONE definition, not a copy" {
    save_with_engram "on"
    [ "$(head -1 "$LLM_REGISTRY")" = "$LLM_REGISTRY_HEADER" ] \
        || { echo "the writer emitted a header that differs from LLM_REGISTRY_HEADER"; return 1; }
}

@test "engram-column: a caller with no verdict leaves a recorded one alone" {
    # An ordinary re-tune that never reached the sweep carries "".  If it cleared
    # the column, a certified "off" would silently read as auto-detect — the
    # launch would then emit flags the measurement rejected.
    local col
    col=$(engram_col)
    save_with_engram "off"
    __llm_autotune_profile_save "1" "native" "8192" "1024" "256" "1" "1024" "21.0"
    [ "$(grep "^1|" "$LLM_REGISTRY" | cut -d'|' -f"$col")" = "off" ] \
        || { echo "a verdict-free save cleared the recorded verdict"; return 1; }
}

@test "engram-column: an unrecognised value is refused, not stored as a label" {
    # Only on/off are recorded verdicts.  "lazy" or "auto" stored here would be
    # read by serve as a decision the sweep never certified.
    local col
    col=$(engram_col)
    save_with_engram "lazy"
    [ -z "$(grep "^1|" "$LLM_REGISTRY" | cut -d'|' -f"$col")" ] \
        || { echo "an unrecognised verdict was stored, so serve could trust it"; return 1; }
}

@test "engram-column: a 50-field row keeps gguf_ctx through every writer (the NF<=49 pin)" {
    # The insert-at-8 landmine: every writer that shifts fields at position 8 must
    # gate on NF <= 49 — the PRE-gguf_ctx schema's maximum width, fixed history.
    # Keyed on NF < ncols instead, the day the engram column made the header 51
    # wide every live 50-field row got fields 8+ shifted right and gguf_ctx
    # blanked.  49 is not derived from the header; do not "fix" it into ncols-1.
    # This row is exactly that case: a post-gguf_ctx schema missing only trailing
    # columns (engram and everything added since).  The width it must converge TO
    # is derived from the ONE header definition, never a literal: pinning 52 here
    # broke the day spec_draft_sampling made the header 53 wide, although every
    # writer had converged the row correctly.
    local header50 header_nf row
    header50=$(printf '%s\n' "$LLM_REGISTRY_HEADER" | cut -d'|' -f1-50)
    header_nf=$(printf '%s\n' "$LLM_REGISTRY_HEADER" | awk -F'|' '{print NF}')
    row=$(printf '%s\n' "$header50" | awk -F'|' 'BEGIN{OFS="|"}
        { $1="1"; $2="Fifty Field"; $3="fifty-field.gguf"; $8="777777"; print }')
    {
        printf '%s\n' "$LLM_REGISTRY_HEADER"
        printf '%s\n' "$row"
    } > "$LLM_REGISTRY"
    : > "$LLAMA_MODEL_DIR/fifty-field.gguf"

    # sync_state first: its width list once named only ncols-1/ncols among the
    # post-gguf_ctx widths, so a row more than one schema behind was passed
    # through verbatim — gguf_ctx intact, but never padded and never
    # is_default/in_vram-synced.  Point the default/active files at the sandbox
    # and stub the serving probes so the flags prove the row was processed.
    export LLM_DEFAULT_FILE="$TMPDIR_BATS/default-model"
    export ACTIVE_LLM_FILE="$TMPDIR_BATS/active-llm"
    printf 'fifty-field.gguf\n' > "$LLM_DEFAULT_FILE"
    printf 'fifty-field.gguf\n' > "$ACTIVE_LLM_FILE"
    __llm_server_running() { return 0; }
    __test_port() { return 0; }
    __llm_registry_sync_state
    row=$(grep "^1|" "$LLM_REGISTRY")
    [ "$(echo "$row" | awk -F'|' '{print NF}')" = "$header_nf" ] \
        || { echo "sync_state did not converge the row to the $header_nf-field header (got $(echo "$row" | awk -F'|' '{print NF}'))"; return 1; }
    [ "$(echo "$row" | cut -d'|' -f8)" = "777777" ] \
        || { echo "sync_state shifted gguf_ctx: field 8 is '$(echo "$row" | cut -d'|' -f8)'"; return 1; }
    [ "$(echo "$row" | cut -d'|' -f20)" = "yes" ] \
        || { echo "sync_state did not write is_default on the 50-field row"; return 1; }
    [ "$(echo "$row" | cut -d'|' -f21)" = "yes" ] \
        || { echo "sync_state did not write in_vram on the 50-field row"; return 1; }

    # set_field normalises then writes — field 8 must survive both.
    __llm_registry_set_field "1" "9" "12345"
    row=$(grep "^1|" "$LLM_REGISTRY")
    [ "$(echo "$row" | awk -F'|' '{print NF}')" = "$header_nf" ] \
        || { echo "row did not converge to the $header_nf-field header (got $(echo "$row" | awk -F'|' '{print NF}'))"; return 1; }
    [ "$(echo "$row" | cut -d'|' -f8)" = "777777" ] \
        || { echo "gguf_ctx was shifted/blanked: field 8 is '$(echo "$row" | cut -d'|' -f8)'"; return 1; }
    [ "$(echo "$row" | cut -d'|' -f9)" = "12345" ] \
        || { echo "the field-9 write did not land on ctx"; return 1; }

    # profile_save is the other writer that carried the same gate.
    save_with_engram "on"
    row=$(grep "^1|" "$LLM_REGISTRY")
    [ "$(echo "$row" | awk -F'|' '{print NF}')" = "$header_nf" ] \
        || { echo "profile_save did not converge the row to $header_nf fields"; return 1; }
    [ "$(echo "$row" | cut -d'|' -f8)" = "777777" ] \
        || { echo "profile_save shifted gguf_ctx: field 8 is '$(echo "$row" | cut -d'|' -f8)'"; return 1; }
    [ "$(echo "$row" | cut -d'|' -f51)" = "on" ] \
        || { echo "the engram verdict did not land on col 51"; return 1; }
}

@test "engram-column: model info surfaces a stated verdict and stays quiet otherwise" {
    source "$REPO_ROOT/scripts/05-ui-engine.sh"
    source "$REPO_ROOT/scripts/11c-llm-server.sh"
    source "$REPO_ROOT/scripts/11e-llm-model.sh"
    run __model_info 1
    [ "$status" -eq 0 ]
    [[ "$output" != *"engram"* ]] \
        || { echo "an un-swept row printed an engram verdict it does not have"; return 1; }
    save_with_engram "off"
    run __model_info 1
    [ "$status" -eq 0 ]
    [[ "$output" == *"engram"* && "$output" == *"off"* ]] \
        || { echo "model info did not surface the recorded verdict"; return 1; }
}
