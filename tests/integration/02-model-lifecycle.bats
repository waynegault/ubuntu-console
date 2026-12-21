#!/usr/bin/env bats
# ==============================================================================
# Integration Tests — Model Lifecycle
# ==============================================================================
# Tests model function structure (static analysis - fast and reliable)
# Run: bats tests/integration/02-model-lifecycle.bats
# ==============================================================================

setup_file() {
    export REPO_ROOT
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export PROFILE_PATH="$REPO_ROOT/tactical-console.bashrc"
    export TAC_TEST_TMPDIR
    TAC_TEST_TMPDIR="$(mktemp -d)"
    export HOME="$TAC_TEST_TMPDIR"
    export TAC_CACHE_DIR="$TAC_TEST_TMPDIR/cache"
    export LLAMA_MODEL_DIR="$TAC_TEST_TMPDIR/models"
    mkdir -p "$TAC_CACHE_DIR" "$LLAMA_MODEL_DIR"
}

teardown_file() {
    rm -rf "${TAC_TEST_TMPDIR:-/tmp/bats-noop}"
}

setup() {
    # Load all profile functions via env.sh (the non-interactive library loader)
    source "$REPO_ROOT/env.sh"

    # Override AFTER sourcing — 01-constants.sh sets the model registry path.
    export LLM_REGISTRY="$TAC_TEST_TMPDIR/models.conf"
    export LLAMA_MODEL_DIR="$TAC_TEST_TMPDIR/models"
    # `model scan` backs the registry up under $LLM_STATE_DIR/backups, and 01-constants
    # derives that from an INHERITED export, so pinning HOME and the registry was not
    # enough: this suite's "Curated Name"/"Newly-Added" fixtures reached
    # ~/models/.llm/backups on 11-20 and 11-22 (measured 2026-11-23).  The constants file
    # now refuses an inherited state dir under BATS; this pin means the suite also holds
    # when it is sourced by something that does not go through 01-constants.
    export LLM_STATE_DIR="$TAC_TEST_TMPDIR/state"
    # Hermetic box-wide heavy-job lock: a case must never queue behind (or hold off) a
    # real heavy job — see tests/unit/38-heavy-job.bats for why this is a test's own file.
    export HEAVY_JOB_LOCK="$TAC_TEST_TMPDIR/heavy-job.lock"
}

# ─────────────────────────────────────────────────────────────────────────────
# Tests — Static analysis of function structure (fast, reliable)
# ─────────────────────────────────────────────────────────────────────────────

@test "integration: model function exists" {
    declare -f model >/dev/null 2>&1
}

@test "integration: model has list subcommand" {
    local fn_src
    fn_src=$(declare -f model 2>/dev/null)

    [[ "$fn_src" == *"list"* ]] || [[ "$fn_src" == *"List"* ]]
}

@test "integration: __model_list exposes quant rating AND the provenance columns" {
    local fn_src
    fn_src=$(declare -f __model_list 2>/dev/null)

    [[ "$fn_src" == *"__llm_quant_rating"* ]]
    [[ "$fn_src" == *'"quant_rating"'* ]]

    # v64: the registry's provenance columns (40-44) must reach the consumer.  v165 slimmed
    # the table for terminal width, then v172 folded the drift into the verdict itself
    # ("indicative (drift 59.2%)") because a bare DRIFT column left the reader to infer
    # both what had disagreed and what it cost.  The contract is now: every read-list
    # still binds meas_state/meas_drift (cols 44-45), the human table renders a verdict
    # from them, and --json/--plain/`model info N` carry them.  Let a read-list stop at
    # the old column 26, or let the verdict stop reading meas_state, and this fails.
    [[ "$fn_src" == *"_verdict_disp"* ]]
    [[ "$fn_src" == *"meas_state"* ]]
    [[ "$fn_src" == *"meas_drift"* ]]
    [[ "$fn_src" == *'"meas_state"'* ]]
    echo "$fn_src" | grep -q '_p2_prefill _spec_type'
}

@test "integration: the serve path resolves a row's sampler from its file column" {
    # Catches: `model use` launching with llama.cpp's defaults while the row advertises
    # 1.1/256.  The lookup keyed on a basename but __llm_registry_field matches the
    # `file` column exactly, and every live file carries sub-directories — so no row
    # matched and no flag was emitted (measured 2026-12-08, autotune-model.sh v191 in
    # the other half of the pair).
    cat > "$LLM_REGISTRY" <<'EOF'
#|name|file|repeat_penalty|repeat_last_n
1|Nested|sub/dir/nested.gguf|1.1|256
2|Plain|plain.gguf||
EOF
    run __model_launch_sampler_flags sub/dir/nested.gguf
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"--repeat-penalty"* ]] && [[ "$output" == *"1.1"* ]]
    [[ "$output" == *"--repeat-last-n"* ]] && [[ "$output" == *"256"* ]]
    run __model_launch_sampler_flags plain.gguf
    [[ -z "$output" ]]
    # ...and the builder hands it the row's file column, not a basename.
    local fn_src
    fn_src=$(declare -f __model_use_build_command 2>/dev/null)
    [[ "$fn_src" == *'(__model_launch_sampler_flags "$file")'* ]]
    [[ "$fn_src" != *'_model_file="${model_path##*/}"'* ]]
}

@test "integration: model has scan subcommand" {
    local fn_src
    fn_src=$(declare -f model 2>/dev/null)

    [[ "$fn_src" == *"scan"* ]] || [[ "$fn_src" == *"Scan"* ]] || [[ "$fn_src" == *"registry"* ]]
}

@test "integration: model has status subcommand" {
    local fn_src
    fn_src=$(declare -f model 2>/dev/null)

    [[ "$fn_src" == *"status"* ]] || [[ "$fn_src" == *"Status"* ]] || [[ "$fn_src" == *"OFFLINE"* ]]
}

@test "integration: model has doctor subcommand" {
    local fn_src
    fn_src=$(declare -f model 2>/dev/null)

    [[ "$fn_src" == *"doctor"* ]] || [[ "$fn_src" == *"Doctor"* ]] || [[ "$fn_src" == *"validate"* ]]
}

@test "integration: model-recommend exists, and its TPS bonus needs a CERTIFIED reading" {
    local fn_src
    fn_src=$(declare -f model-recommend 2>/dev/null)
    [[ -n "$fn_src" ]]

    # v6: this scorer read the registry only to column 26, so `meas_state` never bound, and its +1
    # went to ANY row with tps > 30 - including INDICATIVE rows (drifted past the 25 % position
    # bound) and rows with no provenance at all.  Wayne, 2026-10-16: "drop the tps bonus for
    # non-certified rows".  Remove the guard, or let a read-list stop at column 26 again, and this
    # case fails.
    [[ "$fn_src" == *'meas_state'* ]]
    [[ "$fn_src" == *'"certified"'* ]]
    # The read-list must run past column 26, or `meas_state` never binds.  This module names that
    # field `p2_prefill` (11e prefixes it `_p2_prefill`; copying 11e's spelling here was MY error,
    # and this case caught it before the commit was made).
    echo "$fn_src" | grep -q 'p2_prefill _spec_type'
}

@test "integration: model has info subcommand" {
    local fn_src
    fn_src=$(declare -f model 2>/dev/null)

    [[ "$fn_src" == *"info"* ]] || [[ "$fn_src" == *"Info"* ]]
}

@test "integration: __model_info exposes quant rating" {
    local fn_src
    fn_src=$(declare -f __model_info 2>/dev/null)

    [[ "$fn_src" == *"quant_rating"* ]]
    [[ "$fn_src" == *"__llm_quant_rating"* ]]
}

@test "integration: model has autotune subcommand" {
    local fn_src
    fn_src=$(declare -f model 2>/dev/null)

    [[ "$fn_src" == *"autotune"* ]]
}

@test "integration: autotune-model.sh exposes objective priority" {
    local fn_src
    fn_src=$(< "$REPO_ROOT/scripts/autotune-model.sh")

    # Selection logic: highest ctx above TPS floor wins.
    [[ "$fn_src" == *"higher ctx"* || "$fn_src" == *"BEST_CTX"* ]]
    [[ "$fn_src" == *"BEST_CTX"* ]]
    [[ "$fn_src" == *"BEST_TPS"* ]]
}

@test "integration: autotune-model.sh supports binary strategy" {
    local fn_src
    fn_src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$fn_src" == *"START_CTX"* ]]
    [[ "$fn_src" == *"binary probe"* ]]
    [[ "$fn_src" == *"c / 2"* || "$fn_src" == *"c/2"* ]]
}

@test "integration: autotune-model.sh includes stability and pruning knobs" {
    local fn_src
    fn_src=$(< "$REPO_ROOT/scripts/autotune-model.sh")

    # The stability KNOB, not the prose that once explained it.  This asserted the
    # comment text "TPS stable", which a comment-consolidation commit deleted
    # (6e419544, 2026-11-13: 1423 comment lines removed, 6 added, no code touched) —
    # so a documentation tidy-up reddened a suite about behaviour.  `nsamples` is the
    # mechanism: a probe samples more than once so jitter is measured rather than
    # inferred, and the median is what the winner is chosen on.
    [[ "$fn_src" == *"nsamples"* ]]
    [[ "$fn_src" == *"median"* ]]
}

@test "integration: autotune-model.sh honors a minimum TPS floor" {
    local fn_src
    fn_src=$(< "$REPO_ROOT/scripts/autotune-model.sh")

    [[ "$fn_src" == *"LLM_MIN_TPS"* ]]
    [[ "$fn_src" == *"MIN_TPS"* ]]
    [[ "$fn_src" == *"below floor"* ]]
}

@test "integration: autotune-model.sh checks quant awareness" {
    local fn_src
    fn_src=$(< "$REPO_ROOT/scripts/autotune-model.sh")

    # Checks GGUF metadata for architecture and layer count
    [[ "$fn_src" == *"__gguf_metadata"* ]]
    [[ "$fn_src" == *"n_layers"* ]]
}

@test "integration: autotune-model.sh sizes model by registry file path" {
    local fn_src
    fn_src=$(< "$REPO_ROOT/scripts/autotune-model.sh")

    [[ "$fn_src" == *'LLAMA_MODEL_DIR/$file'* ]]
    [[ "$fn_src" != *'LLAMA_MODEL_DIR/$name'* ]]
}

# __llm_median_from_list and __llm_stddev_from_list were asserted here too, but
# nothing in the module tree ever called them and neither appears in 11b's
# @exports — this assertion was the only thing keeping them alive. Removed with
# the functions on 2026-09-16 (docs/inspection.md 4.3.4).
@test "integration: autotune profile save helper exists" {
    declare -f __llm_autotune_profile_save >/dev/null 2>&1
}

test_integration_model_bench_autoruns_autotune_when_row_autotuned_no() {
    local fn_src
    fn_src=$(declare -f __model_bench 2>/dev/null)

    [[ "$fn_src" == *"__llm_autotune_done_for_model"* ]]
    [[ "$fn_src" == *"No prior autotune flag"* ]]
    [[ "$fn_src" == *"__model_autotune"* ]]
    [[ "$fn_src" == *"FAIL_AUTOTUNE"* ]]
}

@test "integration: __model_bench can skip discouraged quant autotune unless overridden" {
    local fn_src
    fn_src=$(declare -f __model_bench 2>/dev/null)

    [[ "$fn_src" == *"LLM_ALLOW_AUTOTUNE_DISCOURAGED"* ]]
    [[ "$fn_src" == *"Skipping autotune for discouraged quant"* ]]
}

@test "integration: __model_bench disables autotune restore side-effect" {
    local fn_src
    fn_src=$(declare -f __model_bench 2>/dev/null)

    [[ "$fn_src" == *"LLM_AUTOTUNE_RESTORE_PREV=0"* ]]
}

@test "integration: __model_bench halts the queue on consecutive autotune failures" {
    # WIRING, not behaviour: the decision itself is tested against the pure predicate in
    # tests/unit/23 (`_tac_streak_reached`).  What this pins is that the bench's failure
    # path counts a consecutive failure, honours the bound, breaks the queue and returns
    # NON-ZERO — the shape that was missing on 2026-12-10, when rows 2-18 of an 18-row
    # bench each re-failed the same VRAM-baseline refusal for 15 minutes because a
    # refusal is rc 1 and only rc 3 halted.
    local fn_src
    fn_src=$(declare -f __model_bench 2>/dev/null)

    # Single-quoted patterns: `$(( ))` inside a double-quoted pattern is ARITHMETIC
    # EXPANSION, so the first cut asserted the literal "=1" and failed.
    [[ "$fn_src" == *'_bench_fail_streak=$(( _bench_fail_streak + 1 ))'* ]]
    [[ "$fn_src" == *'_tac_streak_reached "$_bench_fail_streak" "$_bench_max_streak"'* ]]
    [[ "$fn_src" == *"LLM_BENCH_MAX_CONSECUTIVE_FAILURES"* ]]
    [[ "$fn_src" == *"_bench_halted=1"* ]]
    # The condition was SPLIT when the bench moved to scripts/11g-llm-bench.sh (v1): the
    # clamp arm returns 1 and the halt arm returns its own rc, in two branches.  Both must
    # still be present — a halt that fell through to the save rc would return 0, which is
    # the success-message-without-a-write shape this case exists for.  Since 11g v18 the
    # halt arm returns the AGGREGATED rc (first row failure wins over the halt rc), so the
    # pin follows that shape: the halt rc still feeds the return, through the aggregator.
    [[ "$fn_src" == *"if (( _bench_clamped ))"* ]]
    [[ "$fn_src" == *'__bench_aggregate_rc "$_bench_row_rc" "${_bench_halt_rc:-1}"'* ]]
    [[ "$fn_src" == *'return "$_bench_final_rc"'* ]]
    # The success path must clear the streak, or a console bench of 18 rows halts at the
    # second failure no matter how many rows in between were measured.
    [[ "$fn_src" == *"_bench_fail_streak=0"* ]]
}

@test "integration: __model_bench cleanup captures original exit status" {
    local fn_src
    fn_src=$(declare -f __model_bench 2>/dev/null)

    [[ "$fn_src" == *'local _exit_code=$?'* ]]
}

@test "integration: __model_bench cleanup does not delete autotune lock" {
    local fn_src
    fn_src=$(declare -f __model_bench 2>/dev/null)

    [[ "$fn_src" != *'rm -f "${LLM_AUTOTUNE_LOCK_FILE:-/tmp/llm-autotune.lock}"'* ]]
}

@test "integration: __model_bench restores INT TERM EXIT traps" {
    local fn_src
    fn_src=$(declare -f __model_bench 2>/dev/null)

    [[ "$fn_src" == *"__bench_restore_traps"* ]]
    [[ "$fn_src" == *"__bench_prev_int_trap"* ]]
    [[ "$fn_src" == *"__bench_prev_term_trap"* ]]
    [[ "$fn_src" == *"__bench_prev_exit_trap"* ]]
}

@test "integration: autotune-model.sh accepts a row number OR a model file name" {
    local fn_src
    fn_src=$(< "$REPO_ROOT/scripts/autotune-model.sh")

    # The model reference is a row number OR a GGUF file name; the FILE name is the row's
    # identity and is what is carried to the save, so a rescan cannot re-point a run
    # (2026-09-16).  This used to assert "MODEL_NUM must be a number".
    [[ "$fn_src" == *"Usage: autotune-model.sh MODEL_NUM|MODEL_FILE"* ]]
    [[ "$fn_src" == *"is not a model file in the registry"* ]]
    [[ "$fn_src" == *'__llm_registry_file_for_row'* ]]
}

@test "integration: autotune-model.sh preserves lock file on early exit" {
    local fn_src
    fn_src=$(< "$REPO_ROOT/scripts/autotune-model.sh")

    # Script should not delete lock files it didn't create
    [[ "$fn_src" != *"rm -f /tmp/llm-bench.lock"* ]]
}

# THE BOUND IS 15s, NOT 3s, AND A TIMEOUT IS NAMED (2026-11-16, card CI-RED-001).
#
# Measured: the valid-path cost of each of these three refusals is ~0.18s on an idle box
# (3/3 runs, `timeout 20`), so 3s was a 17x margin at idle and an UNKNOWN margin on a loaded
# runner. On 2026-11-15T17:40Z `not ok 40` failed here with `[[ "$status" -ne 124 ]]` — a
# TIMEOUT, not a wrong output — and the same tip passed the same case seven hours later with
# no commit between. That is a flake at the bound, and the bound was the only thing wrong.
#
# Two changes, and the second is the one that matters. A wider bound makes the flake rarer;
# an assertion that NAMES a timeout makes the next occurrence legible. Before this, a 124
# printed as a bare `[[ 124 -ne 124 ]]` failure, which reads exactly like a wrong-output
# failure and sent the reader looking for a defect in the script that was not there.
#
# The behaviour under test is unchanged: the script must REFUSE these inputs rather than
# queue a heavy job. `e2e-bench-autotune.bats` [D6] guards the production half (refused
# BEFORE the heavy-job lock, never queued); these cases guard the exit path and its speed.

@test "integration: autotune missing model number exits quickly" {
    run timeout 15 bash "$REPO_ROOT/scripts/autotune-model.sh"
    if [[ "$status" -eq 124 ]]; then
        echo "TIMEOUT: the script did not refuse within 15s — this is a HANG, not a wrong output" >&2
        echo "output so far: $output" >&2
        return 1
    fi
    [[ "$output" == *"Usage"* || "$output" == *"MODEL_NUM"* ]]
}

@test "integration: autotune invalid model reference exits quickly" {
    run timeout 15 bash "$REPO_ROOT/scripts/autotune-model.sh" notanumber
    if [[ "$status" -eq 124 ]]; then
        echo "TIMEOUT: the script did not refuse within 15s — this is a HANG, not a wrong output" >&2
        echo "output so far: $output" >&2
        return 1
    fi
    [[ "$output" == *"not a model file in the registry"* ]]
}

@test "integration: autotune nonexistent model exits quickly" {
    run timeout 15 bash "$REPO_ROOT/scripts/autotune-model.sh" 99999
    if [[ "$status" -eq 124 ]]; then
        echo "TIMEOUT: the script did not refuse within 15s — this is a HANG, not a wrong output" >&2
        echo "output so far: $output" >&2
        return 1
    fi
    [[ "$output" == *"not found"* || "$output" == *"Error"* ]]
}

@test "integration: autotune-model.sh loads the shared helpers" {
    local fn_src
    fn_src=$(< "$REPO_ROOT/scripts/autotune-model.sh")

    [[ "$fn_src" == *"source env.sh"* ]]
    # Card f5bf87bc: the profile modules load through the shared sub-module loader (it
    # REPORTS a missing or failing module) instead of `source scripts/<mod>.sh 2>/dev/null
    # || true`, so pin the loader call and the module name, not the removed literal.
    [[ "$fn_src" == *"__tac_source_submodules"* ]]
    [[ "$fn_src" == *"11-llm-manager"* ]]
}

@test "integration: autotune-model.sh has an mmap fallback via --load-mode" {
    local fn_src
    fn_src=$(< "$REPO_ROOT/scripts/autotune-model.sh")

    [[ "$fn_src" == *"mmap"* ]]
    # 2026-09-14: llama.cpp build 10955 REMOVED --mmap/--no-mmap/--mlock.  A
    # launch carrying them dies with "error: invalid argument" and the server
    # never starts, so pin the replacement AND the absence of the old spelling
    # as an *assignment* (the prose above deliberately names the removed flags,
    # so only the assignment form is checked).  The regression is fatal.
    [[ "$fn_src" == *'mmap_flag=(--load-mode none)'* ]]
    if echo "$fn_src" | grep -qE 'mmap_flag=\(?"?(--no-mmap|--mmap|--mlock)"?\)?'; then
        echo "FAIL: mmap_flag assigns a flag that build 10955 rejects (fatal at launch)"
        return 1
    fi
}

@test "integration: autotune-model.sh handles LLM_AUTOTUNE_SKIP_LOCK" {
    local fn_src
    fn_src=$(< "$REPO_ROOT/scripts/autotune-model.sh")

    # Script should respect the skip-lock convention (doesn't acquire bench lock)
    [[ "$fn_src" != *"flock /tmp/llm-bench.lock"* ]]
}

@test "integration: bench does not leak shell traps after return" {
    local pre_int pre_term pre_exit post_int post_term post_exit
    pre_int=$(trap -p INT || true)
    pre_term=$(trap -p TERM || true)
    pre_exit=$(trap -p EXIT || true)

    local bench_root="$TAC_TEST_TMPDIR/bench-trap-clean"
    mkdir -p "$bench_root/models" "$bench_root/.llm"
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' > "$bench_root/.llm/models.conf"

    LLM_REGISTRY="$bench_root/.llm/models.conf"
    LLAMA_MODEL_DIR="$bench_root/models"
    __model_bench >/dev/null 2>&1 || true

    post_int=$(trap -p INT || true)
    post_term=$(trap -p TERM || true)
    post_exit=$(trap -p EXIT || true)

    [[ "$post_int" == "$pre_int" ]]
    [[ "$post_term" == "$pre_term" ]]
    [[ "$post_exit" == "$pre_exit" ]]
}

@test "integration: model has use subcommand" {
    local fn_src
    fn_src=$(declare -f model 2>/dev/null)

    [[ "$fn_src" == *"use"* ]] || [[ "$fn_src" == *"Use"* ]] || [[ "$fn_src" == *"start"* ]]
}

@test "integration: model has stop subcommand" {
    local fn_src
    fn_src=$(declare -f model 2>/dev/null)

    [[ "$fn_src" == *"stop"* ]] || [[ "$fn_src" == *"Stop"* ]] || [[ "$fn_src" == *"kill"* ]]
}

@test "integration: wake function exists" {
    declare -f wake >/dev/null 2>&1
}

@test "integration: gpu-status function exists" {
    declare -f gpu-status >/dev/null 2>&1
}

@test "integration: gpu-check function exists" {
    declare -f gpu-check >/dev/null 2>&1
}

@test "integration: halt function exists" {
    declare -f halt >/dev/null 2>&1
}

@test "integration: serve is defined" {
    declare -f serve >/dev/null 2>&1
}

@test "integration: llmconf function exists" {
    declare -f llmconf >/dev/null 2>&1
}

@test "integration: mlogs function exists" {
    declare -f mlogs >/dev/null 2>&1
}

@test "integration: burn function exists" {
    declare -f burn >/dev/null 2>&1
}

@test "integration: docs-sync function exists" {
    declare -f docs-sync >/dev/null 2>&1
}

# ─────────────────────────────────────────────────────────────────────────────
# A rescan must not discard curated/measured registry fields
# ─────────────────────────────────────────────────────────────────────────────
# `model scan` recomposes EVERY row from the GGUF, so any field it does not
# deliberately carry forward is silently lost.  Two were measured on 2026-09-17:
#   * the display name — the operator curates it because Unsloth/HF merges write
#     junk into `general.name` (rows displayed as "Unsloth_Gguf_Swgaw2A2",
#     "Hf Model", "Merged"); the scan re-derived that junk over the curation.
#   * the KV cache types (field 5's /k/v) — decided by the autotune's KV-quant
#     sweep and NOT derivable from the GGUF; the scan reset three rows from
#     q4_0/q4_0 to the q8_0/q8_0 env default, ~doubling KV bytes per token and
#     invalidating the ctx each row was certified at (row 26: 139,264).
# Both now carry forward from the previous row for the same FILE name.

@test "integration: a rescan keeps the curated name and the measured KV quant" {
    local sb="$TAC_TEST_TMPDIR/scan"
    mkdir -p "$sb/models"
    "$TAC_PYTHON" "$REPO_ROOT/tests/helpers/make-gguf-fixture.py" \
        junk-name "$sb/models/Curated-Test.Q4_K_M.gguf" >/dev/null
    # The scan skips files under 300 MB.  Pad sparsely: only the GGUF header is read, so
    # the tail costs no real disk, and the quant label comes from the FILE name.
    truncate -s 400M "$sb/models/Curated-Test.Q4_K_M.gguf"

    export LLAMA_MODEL_DIR="$sb/models"
    export LLM_REGISTRY="$sb/models.conf"
    {
        printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram'
        printf '%s\n' '1|Curated Name|Curated-Test.Q4_K_M.gguf|0.4G|Q4_K_M/q4_0/q4_0|qwen2|999|32768|6|1024|256|1|256|native|auto|on|22.5|yes|no|no'
    } > "$LLM_REGISTRY"

    # `model scan` refuses unless the drive root is a MOUNTPOINT, and 01-constants decided
    # that at SOURCE time from the inherited LLAMA_DRIVE_ROOT — so it cannot be fixed by
    # exporting a different root here.  The e2e suite points LLAMA_DRIVE_ROOT at a temp dir,
    # which made this test pass standalone and fail when G3 ran the suite nested.  The gate
    # exists to stop model downloads filling the WSL rootfs; this sandbox contains none, so
    # satisfy the precondition directly instead of inheriting the ambient answer.
    __LLAMA_DRIVE_MOUNTED=1

    run __model_scan
    [[ "$status" -eq 0 ]]
    # The operator's name survives the fixture's junk general.name
    # ("Unsloth_Gguf_JunkFixture") instead of being overwritten by it ...
    grep -q '^[0-9]*|Curated Name|Curated-Test.Q4_K_M.gguf|' "$LLM_REGISTRY"
    # ... and the junk name does NOT appear in the row at all ...
    ! grep -q 'Unsloth_Gguf_JunkFixture' "$LLM_REGISTRY"
    # ... and the measured K/V cache types carry across (pre-fix: q8_0/q8_0).
    grep -q '/q4_0/q4_0' "$LLM_REGISTRY"
}

# The sampler columns (38 = repeat_penalty, 39 = repeat_last_n) are the fleet's decode
# policy.  An empty pair is not a policy: the serve builder emits --repeat-penalty and
# --repeat-last-n only when the column is non-empty, so a blank pair silently serves with
# llama.cpp's own default (no repetition penalty), and the autotune builds its argv from
# these same columns and re-saves what it read, so nothing fills them in afterwards.
@test "integration: a newly scanned model is born with the fleet sampler, and a rescan keeps a row's own" {
    local sb="$TAC_TEST_TMPDIR/scan-sampler"
    mkdir -p "$sb/models"
    "$TAC_PYTHON" "$REPO_ROOT/tests/helpers/make-gguf-fixture.py" \
        junk-name "$sb/models/Newly-Added.Q4_K_M.gguf" >/dev/null
    # The scan skips files under 300 MB; only the GGUF header is read, so the tail costs
    # no real disk.
    truncate -s 400M "$sb/models/Newly-Added.Q4_K_M.gguf"

    export LLAMA_MODEL_DIR="$sb/models"
    export LLM_REGISTRY="$sb/models.conf"
    # The real header, so columns 38/39 exist and survive the post-scan pad.
    printf '%s\n' "$LLM_REGISTRY_HEADER" > "$LLM_REGISTRY"
    __LLAMA_DRIVE_MOUNTED=1

    run __model_scan
    [[ "$status" -eq 0 ]]
    # A model with NO previous row takes the fleet default (1.1/256).  Catches the
    # defect this case exists for: a new row written with both columns blank.
    [ "$(awk -F'|' -v f='Newly-Added.Q4_K_M.gguf' '$3==f {print $39"|"$40}' "$LLM_REGISTRY")" = "1.1|256" ]

    # Control: the operator (or the autotune) sets a different sampler, then a rescan must
    # keep it.  Catches a seeding that overwrites an existing row's own policy.
    sed -i 's/|1\.1|256|/|1.3|64|/' "$LLM_REGISTRY"
    run __model_scan
    [[ "$status" -eq 0 ]]
    [ "$(awk -F'|' -v f='Newly-Added.Q4_K_M.gguf' '$3==f {print $39"|"$40}' "$LLM_REGISTRY")" = "1.3|64" ]
    # ... and the rescan did not duplicate the row.
    [ "$(awk -F'|' -v f='Newly-Added.Q4_K_M.gguf' '$3==f' "$LLM_REGISTRY" | wc -l)" -eq 1 ]
}

# ─────────────────────────────────────────────────────────────────────────────
# A row with NO previous row must not inherit the PREVIOUS ROW's name
# ─────────────────────────────────────────────────────────────────────────────
# `model scan` composes each row from that file's GGUF, then overlays the previous
# row's name when the FILE has one (the carry-forward above).  The previous-row
# identity fields were read into names that were not declared `local`, so they
# survived from one loop iteration to the next: once ANY file matched a previous
# row, every later file with no previous row inherited that file's name.  Measured
# 2026-11-02 on the real store: seven rows — gpt-oss-120b, Llama-3.3-70B,
# Llama-3-70B, Nemotron-120B, qwen2.5-3b, Qwen3.8 — were all registered as
# "Embeddinggemma 300m", and because a rescan prefers the previous name the wrong
# name was on its way to becoming permanent.
@test "integration: a newly scanned model takes its own name, not the previous row's" {
    local sb="$TAC_TEST_TMPDIR/scan-name-leak"
    mkdir -p "$sb/models"
    # Sorted first, so it is scanned first and is the row that has a previous row.
    "$TAC_PYTHON" "$REPO_ROOT/tests/helpers/make-gguf-fixture.py" \
        junk-name "$sb/models/Curated-Test.Q4_K_M.gguf" >/dev/null
    # Sorted second, and NOT present in the registry: this is the row that must be born
    # with its own GGUF name.
    "$TAC_PYTHON" "$REPO_ROOT/tests/helpers/make-gguf-fixture.py" \
        junk-name "$sb/models/ZZ-Newly-Added.Q4_K_M.gguf" >/dev/null
    truncate -s 400M "$sb/models/Curated-Test.Q4_K_M.gguf"
    truncate -s 400M "$sb/models/ZZ-Newly-Added.Q4_K_M.gguf"

    export LLAMA_MODEL_DIR="$sb/models"
    export LLM_REGISTRY="$sb/models.conf"
    {
        printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram'
        printf '%s\n' '1|Curated Name|Curated-Test.Q4_K_M.gguf|0.4G|Q4_K_M/q4_0/q4_0|qwen2|999|32768|6|1024|256|1|256|native|auto|on|22.5|yes|no|no'
    } > "$LLM_REGISTRY"
    __LLAMA_DRIVE_MOUNTED=1

    run __model_scan
    [[ "$status" -eq 0 ]]
    # The new row owns its own name ...
    [ "$(awk -F'|' -v f='ZZ-Newly-Added.Q4_K_M.gguf' '$3==f {print $2}' "$LLM_REGISTRY")" \
        = "Unsloth_Gguf_JunkFixture" ]
    # ... it did not clone the curated row's name (pre-fix: "Curated Name") ...
    ! awk -F'|' -v f='ZZ-Newly-Added.Q4_K_M.gguf' '$3==f {exit ($2=="Curated Name")}' "$LLM_REGISTRY"
    # ... and the curated row still keeps the name the operator set.
    [ "$(awk -F'|' -v f='Curated-Test.Q4_K_M.gguf' '$3==f {print $2}' "$LLM_REGISTRY")" = "Curated Name" ]
}

# end of file

# ─────────────────────────────────────────────────────────────────────────────
# model-recommend v7 — the use case is a MEASURED workload, never the model's name
# ─────────────────────────────────────────────────────────────────────────────
# v6 scored a use case with a substring test on the model's NAME, so a coder-named
# model certified on `chat` won a `coding` request with no reading behind it, and an
# INDICATIVE row still collected the use-case points.  v7 requires a certified
# reading of a workload in the use case's affinity set, keeps the name only as a
# visible conflict note, and lists what it cannot rank instead of hiding it.
# REF: "Jev Your Engines: Seven Open Decision Models vs. a Generative LLM"
#      (Lambert Leong, TDS, 2026-10-15) —
#      https://towardsdatascience.com/jev-your-engines-seven-open-decision-models-vs-a-generative-llm/

# _mk_row <num> <name> <file> <size> <tps> <workload> <meas_state>
_mk_row() {
    local -a f=()
    f[0]="$1"; f[1]="$2"; f[2]="$3"; f[3]="$4"
    f[4]='Q4_K_M'; f[5]='phi3'; f[6]='999'; f[7]=''
    # 8 = gguf_ctx (blank here); 9 = ctx onward, one place right of the pre-v9 layout.
    f[8]='8192'; f[9]='6'; f[10]='512'
    f[11]='128'; f[12]='1'; f[13]='256'; f[14]='native'; f[15]='auto'; f[16]='on'
    f[17]="$5"; f[18]='yes'; f[19]='no'; f[20]='no'
    f[21]='100.0'; f[22]='8192'; f[23]='512'; f[24]='128'; f[25]="$5"; f[26]='100.0'
    f[27]='ngram'; f[28]=''; f[29]='4'; f[30]=''; f[31]=''; f[32]='0'
    f[33]="$6"; f[34]='1000'; f[35]='8192'; f[36]='4'; f[37]='700'
    f[38]='1.1'; f[39]='256'; f[40]='1.0'; f[41]='3'; f[42]='0.1'; f[43]='0.0'
    f[44]="$7"; f[45]=''
    # 47-48: build identity.  Empty here — this fixture is about ranking, not provenance.
    f[46]=''; f[47]=''
    # 49-50: gpu_carve, moe_placement — unread by the ranking path.
    f[48]=''; f[49]=''
    local IFS='|'
    printf '%s\n' "${f[*]}"
}

@test "integration: model-recommend ranks the MEASURED workload and refuses the name" {
    local reg="$LLM_REGISTRY"
    {
        # The header row is the schema itself: every column the CODE's header names, read
        # positionally by model-recommend.  Taken from the ONE declaration, so this fixture
        # cannot describe a schema the code does not (card e0579318).
        printf '%s\n' "$LLM_REGISTRY_HEADER"
        _mk_row 1 "Qwen Coder Small" "coder.gguf" "2.0G" "50.0" "chat" "certified"
        _mk_row 2 "Plain Model" "plain.gguf" "2.0G" "12.0" "agentic" "certified"
        _mk_row 3 "Indicative Model" "ind.gguf" "2.0G" "25.0" "agentic" "indicative"
        _mk_row 4 "Too Large" "huge.gguf" "9.0G" "40.0" "agentic" "certified"
    } > "$reg"

    # Pin the recommender's VRAM ceiling.  VRAM_TOTAL_BYTES was the old lever, but
    # __tac_vram_total_bytes now asks the card first and clamps to RAM on a
    # unified-memory host (TAC_HOST_PROFILE_SHARED_MEMORY=1) — so on the ASUS box the
    # exported constant was ignored and a 9 GB row read as fitting.  Stub the helper
    # so the 80 % rule is tested against a known 4 GiB on every host.
    __tac_vram_total_bytes() { printf '%d\n' $(( 4 * 1024 * 1024 * 1024 )); }
    run model-recommend coding
    [ "$status" -eq 0 ]

    # The certified agentic reading is the ONLY thing that may rank for `coding`.
    [[ "$output" == *"#2 Plain Model"*"measured-agentic"* ]]

    # A name is not a reading: the coder-named model certified on `chat` must not rank,
    # and the disagreement must be visible rather than silent.
    [[ "$output" != *"#1 Qwen Coder Small"*"measured-"* ]]
    [[ "$output" == *"#1 Qwen Coder Small"*"the name suggests coding"* ]]

    # An indicative reading buys no rank either, and says why.
    [[ "$output" == *"#3 Indicative Model"*"not certified"* ]]

    # The 80 % VRAM rule is untouched: a row that does not fit is not mentioned at all.
    [[ "$output" != *"Too Large"* ]]
}

@test "integration: model-recommend prints the affinity policy it scored with" {
    local reg="$LLM_REGISTRY"
    _mk_row 1 "Plain Model" "plain.gguf" "2.0G" "12.0" "agentic" "certified" > "$reg"
    # Pin the recommender's VRAM ceiling.  VRAM_TOTAL_BYTES was the old lever, but
    # __tac_vram_total_bytes now asks the card first and clamps to RAM on a
    # unified-memory host (TAC_HOST_PROFILE_SHARED_MEMORY=1) — so on the ASUS box the
    # exported constant was ignored and a 9 GB row read as fitting.  Stub the helper
    # so the 80 % rule is tested against a known 4 GiB on every host.
    __tac_vram_total_bytes() { printf '%d\n' $(( 4 * 1024 * 1024 * 1024 )); }

    run model-recommend coding
    [ "$status" -eq 0 ]
    # The mapping is a POLICY, so it is stated where a reader can argue with it.
    [[ "$output" == *"certified reading of: agentic mix"* ]]
}

@test "integration: model ctx-check dispatches the observed-profile checker" {
    local reg="$TAC_TEST_TMPDIR/ctx-profile.conf"
    cat > "$reg" <<'EOF'
#|name|file|ctx|bench_avg_prompt_tokens
1|fit.gguf|fit.gguf|5120|1000
EOF
    run model ctx-check --registry "$reg"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Summary: 1 row(s): 1 fits"* ]]
    [[ "$output" == *"profile-fits:5120"* ]]
}

# ─────────────────────────────────────────────────────────────────────────────
# A split GGUF missing a shard must not be registered as a model
# ─────────────────────────────────────────────────────────────────────────────
# __model_scan_row_bytes sums the shards it FINDS, so a half-downloaded model
# registered with shard 1's bytes and looked loadable.  Measured 2026-11-02:
# Llama-3.3-70B-Instruct-NVFP4 was registered as 8.3G from 00001-of-00005 beside a
# genuine 73.3G model — selectable, unloadable, and indistinguishable in every listing
# from a complete one.  A model that cannot load must not enter the registry.
@test "integration: a split model with a missing shard is skipped, a complete one is summed" {
    local sb="$TAC_TEST_TMPDIR/split-scan"
    mkdir -p "$sb/models"
    # 1-of-2: part 2 is absent -> no row.
    "$TAC_PYTHON" "$REPO_ROOT/tests/helpers/make-gguf-fixture.py" \
        junk-name "$sb/models/Half-Downloaded-Q4_K_M-00001-of-00002.gguf" >/dev/null
    truncate -s 400M "$sb/models/Half-Downloaded-Q4_K_M-00001-of-00002.gguf"
    # 2-of-2: both present -> ONE row, sized as the sum.
    "$TAC_PYTHON" "$REPO_ROOT/tests/helpers/make-gguf-fixture.py" \
        junk-name "$sb/models/Whole-Model-Q4_K_M-00001-of-00002.gguf" >/dev/null
    "$TAC_PYTHON" "$REPO_ROOT/tests/helpers/make-gguf-fixture.py" \
        junk-name "$sb/models/Whole-Model-Q4_K_M-00002-of-00002.gguf" >/dev/null
    truncate -s 400M "$sb/models/Whole-Model-Q4_K_M-00001-of-00002.gguf"
    truncate -s 300M "$sb/models/Whole-Model-Q4_K_M-00002-of-00002.gguf"

    export LLAMA_MODEL_DIR="$sb/models"
    export LLM_REGISTRY="$sb/models.conf"
    printf '%s\n' "$LLM_REGISTRY_HEADER" > "$LLM_REGISTRY"
    __LLAMA_DRIVE_MOUNTED=1

    run __model_scan
    [[ "$status" -eq 0 ]] || { echo "status=$status out=$output"; return 1; }
    # The incomplete set left no row at all ...
    ! grep -q 'Half-Downloaded' "$LLM_REGISTRY"
    # ... the operator was told, by name ...
    [[ "$output" == *"incomplete split model"* ]] || { echo "out: $output"; return 1; }
    [[ "$output" == *"Half-Downloaded-Q4_K_M-00002-of-00002.gguf"* ]] || { echo "out: $output"; return 1; }
    # ... the complete set produced exactly one row, with the sum of both shards (0.7G).
    [ "$(grep -c 'Whole-Model-Q4_K_M' "$LLM_REGISTRY")" -eq 1 ] || { cat "$LLM_REGISTRY"; return 1; }
    [ "$(awk -F'|' -v f='Whole-Model-Q4_K_M-00001-of-00002.gguf' '$3==f {print $4}' "$LLM_REGISTRY")" = "0.7G" ]
}

@test "integration: a split family split across directories is reunited before pairing" {
    local sb="$TAC_TEST_TMPDIR/split-reunite"
    mkdir -p "$sb/models/Q4_K_M"
    # What an hf download with --local-dir leaves: part 1 at the root, part 2 nested.  Both
    # halves are complete, but pairing looks in the file's own directory, so before the
    # reunion BOTH read as "missing its sibling" and no row was written (measured 2026-11-05
    # on two GSQ-RCO sets, 14 models where 15 were present).
    "$TAC_PYTHON" "$REPO_ROOT/tests/helpers/make-gguf-fixture.py" \
        junk-name "$sb/models/Split-Across-Dirs-Q4_K_M-00001-of-00002.gguf" >/dev/null
    "$TAC_PYTHON" "$REPO_ROOT/tests/helpers/make-gguf-fixture.py" \
        junk-name "$sb/models/Q4_K_M/Split-Across-Dirs-Q4_K_M-00002-of-00002.gguf" >/dev/null
    truncate -s 400M "$sb/models/Split-Across-Dirs-Q4_K_M-00001-of-00002.gguf"
    truncate -s 300M "$sb/models/Q4_K_M/Split-Across-Dirs-Q4_K_M-00002-of-00002.gguf"

    export LLAMA_MODEL_DIR="$sb/models"
    export LLM_REGISTRY="$sb/models.conf"
    printf '%s\n' "$LLM_REGISTRY_HEADER" > "$LLM_REGISTRY"
    __LLAMA_DRIVE_MOUNTED=1

    run __model_scan
    [[ "$status" -eq 0 ]] || { echo "status=$status out=$output"; return 1; }

    # The stray shard now sits beside shard 1, which is where llama.cpp resolves it ...
    [ -f "$sb/models/Split-Across-Dirs-Q4_K_M-00002-of-00002.gguf" ] || { find "$sb/models" -name '*.gguf'; return 1; }
    # ... the operator was told what moved ...
    [[ "$output" == *"Reunited"* ]] || { echo "out: $output"; return 1; }
    # ... and the set registered ONCE, sized as the sum of both shards.
    [ "$(grep -c 'Split-Across-Dirs-Q4_K_M' "$LLM_REGISTRY")" -eq 1 ] || { cat "$LLM_REGISTRY"; return 1; }
    [ "$(awk -F'|' -v f='Split-Across-Dirs-Q4_K_M-00001-of-00002.gguf' '$3==f {print $4}' "$LLM_REGISTRY")" = "0.7G" ]
}
