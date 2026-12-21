#!/usr/bin/env bats
# ==============================================================================
# AUTOTUNE-001: workload-selectable scoring payload for the autotune TPS floor.
#
# autotune-model.sh certifies the ctx/batch/TPS winner against a
# workload-selectable scoring payload: --workload chat|legal|agentic|mix
# (env LLM_AUTOTUNE_WORKLOAD), reusing the SPEC-DEC-006 legal/agentic prompt
# sets from scripts/prompt-sets.sh (the single shared source with
# spec-decode-bench.sh), and records the workload used in the registry row
# (schema v6, column 33).
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
TMPDIR_BATS="$(mktemp -d)"

setup() {
    source "$REPO_ROOT/scripts/01-constants.sh"
    source "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    # 11b resolves the model reference to a FILE name through the registry helpers in 11a
    # (the row identity is the file, not the number), so 11a must be loaded first.
    source "$REPO_ROOT/scripts/11a-llm-registry.sh"
    source "$REPO_ROOT/scripts/11b-llm-autotune.sh"
    source "$REPO_ROOT/scripts/prompt-sets.sh"
    export LLM_REGISTRY="$TMPDIR_BATS/models.conf"
    export LLAMA_MODEL_DIR="$TMPDIR_BATS/active"
}

teardown() {
    rm -rf "$TMPDIR_BATS"
}

@test "autotune-127: the run puts back the lane it stood down, clearing a SIGKILLed 'failed'" {
    # Measured 2026-11-10 09:16 — `model autotune 5` stopped the chat lane to clear the VRAM
    # baseline; the server was mid-request, the stop outran its budget and systemd SIGKILLed
    # it, so the unit read `failed` rather than inactive.  The watchdog could not help: its
    # recover() DEFERS while a heavy job holds the box, and this run IS that job — its 09:19
    # tick logged `suspend: NOT HELD` and finished without touching the lane, which stayed
    # down (no /health) until a hand start.  Catches: a run that stops a lane and leaves the
    # restart to a watchdog that is, by design, standing down.
    local stub="$TMPDIR_BATS/bin" log="$TMPDIR_BATS/systemctl.log"
    mkdir -p "$stub"
    cat > "$stub/systemctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
case "$*" in
    *reset-failed*) exit 0 ;;
    *" start "*)    exit 0 ;;
esac
exit 0
STUB
    chmod +x "$stub/systemctl"
    : > "$log"
    # The recorder and the restorer, driven directly: the stand-down needs a live card, the
    # restore must not.
    run env PATH="$stub:$PATH" STUB_LOG="$log" bash -c '
        source "$1/scripts/01-constants.sh" >/dev/null 2>&1
        source "$1/scripts/11d-llm-gpu.sh" >/dev/null 2>&1
        warn() { printf "%s\n" "$*" >&2; }
        __LLM_LANES_STOPPED=("llama-cuda-chat.service")
        __llm_restore_stopped_lanes' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    # reset-failed BEFORE start, or the rate-limited/failed unit refuses the start.
    local reset_line start_line
    reset_line=$(grep -n 'reset-failed llama-cuda-chat.service' "$log" | cut -d: -f1 | head -1)
    start_line=$(grep -n ' start llama-cuda-chat.service' "$log" | cut -d: -f1 | head -1)
    [ -n "$reset_line" ] && [ -n "$start_line" ] && [ "$reset_line" -lt "$start_line" ] \
        || { echo "reset-failed must precede start (log: $(tr '\n' ';' < "$log"))"; return 1; }
    [[ "$output" == *"restored llama-cuda-chat.service"* ]]
    # An empty record is a no-op: a run that stood nothing down must not start anything.
    : > "$log"
    run env PATH="$stub:$PATH" STUB_LOG="$log" bash -c '
        source "$1/scripts/01-constants.sh" >/dev/null 2>&1
        source "$1/scripts/11d-llm-gpu.sh" >/dev/null 2>&1
        warn() { printf "%s\n" "$*" >&2; }
        __LLM_LANES_STOPPED=()
        __llm_restore_stopped_lanes' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [ ! -s "$log" ]
}

@test "autotune-127b: the restorer survives a shell that never held the record (v67)" {
    # Measured 2026-12-12 14:23 on row 3: the engine's EXIT trap died on
    # `environment: line 1: __LLM_LANES_STOPPED: unbound variable` under `set -u`, before the
    # result file and the clean-room restore, so a row that had measured a figure was filed
    # "failed (exit 3)".  Catches: any consumer that reaches the restorer in a shell where
    # this file's file-scope array was never read.
    local stub="$TMPDIR_BATS/bin2" log="$TMPDIR_BATS/systemctl2.log"
    mkdir -p "$stub"
    cat > "$stub/systemctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
exit 0
STUB
    chmod +x "$stub/systemctl"
    : > "$log"
    run env PATH="$stub:$PATH" STUB_LOG="$log" bash -c '
        source "$1/scripts/01-constants.sh" >/dev/null 2>&1
        source "$1/scripts/11d-llm-gpu.sh" >/dev/null 2>&1
        set -u
        unset __LLM_LANES_STOPPED
        warn() { printf "%s\n" "$*" >&2; }
        __llm_restore_stopped_lanes
        printf "rc=%s\n" "$?"' _ "$REPO_ROOT"
    [[ "$output" == *"unbound variable"* ]] \
        && { echo "the restorer expanded an absent record: $output"; return 1; }
    [[ "$output" == *"rc=0"* ]]
    # Nothing was recorded, so nothing may be started.
    [ ! -s "$log" ]
}

@test "autotune-001: prompt sets resolve per workload (shared with spec-decode-bench)" {
    __resolve_prompt_set legal
    [[ "${#PROMPTS[@]}" -eq 5 ]]
    [[ "${PROMPTS[0]}" == *"mediation"* ]]
    __resolve_prompt_set agentic
    [[ "${#PROMPTS[@]}" -eq 5 ]]
    [[ "${PROMPTS[0]}" == *"search_corpus"* ]]
    __resolve_prompt_set mix
    [[ "${#PROMPTS[@]}" -eq 11 ]]
    __resolve_prompt_set chat
    [[ "${#PROMPTS[@]}" -eq 1 ]]
    __resolve_prompt_set physics
    [[ "${#PROMPTS[@]}" -eq 1 ]]
    # Unknown sets are rejected without clobbering the globals.
    local before_names=("${PROMPT_NAMES[@]}")
    if __resolve_prompt_set bogus; then
        echo "bogus set must fail" >&2
        return 1
    fi
    [[ "${PROMPT_NAMES[*]}" == "${before_names[*]}" ]]
}

@test "autotune-001: profile-save records the workload (col 33, v6 schema)" {
    cat > "$LLM_REGISTRY" <<'EOF'
#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram|prefill_tps|p2_ctx|p2_batch|p2_ubatch|p2_tps|p2_prefill
1|Model One|model-one.gguf|1.0G|Q4_K_M/q8_0|qwen2|24|4096|6|1024|256|1|1024|llama_server|auto|on|0|no|no|no
EOF
    __llm_autotune_profile_save "1" "native" "4608" "1024" "256" "1" "256" "12.3" \
        "" "" "" "" "" "" "" "Q4_K_M/q8_0/q8_0" "24" \
        "" "" "" "" "" "" "legal"
    local row
    row=$(grep "^1|" "$LLM_REGISTRY")
    # DERIVED: the row must agree with the header the same writer emitted, not with a
    # number that goes stale the next time the schema grows.  The col-33 check below
    # pins the content.
    [[ "$(echo "$row" | awk -F'|' '{print NF}')" == "$(awk -F'|' 'NR==1{print NF}' "$LLM_REGISTRY")" ]]
    [[ "$(echo "$row" | cut -d'|' -f34)" == "legal" ]]
    local header
    header=$(head -1 "$LLM_REGISTRY")
    # The header is the schema: pin its provenance block BY NAME, in order, and the current
    # TAIL.  The block is matched without requiring a trailing column — it was the tail once
    # and 8d144104 appended to it — so a growing schema does not red this, while a reordered
    # or missing provenance column still does.
    [[ "$header" == *"|bench_avg_prompt_tokens|repeat_penalty|repeat_last_n|meas_load|meas_n|meas_spread_pct|meas_drift_pct|meas_state|ctx_policy"* ]]
    # Build identity (card 8d144104) and the GPU carve (col 48) follow it.  Matched as an
    # ORDERED SUBSTRING, not a tail: 8d144104 appended to this block once already, and a tail
    # match reds on a schema that grew rather than on a column that went missing.
    [[ "$header" == *"|llama_build|llama_build_prev|gpu_carve"* ]]
}

@test "registry-001: profile-save records the GPU carve, and replaces it on a re-tune" {
    # Wayne, 2026-11-08: "a tps figure must name its GPU carve."  Rows certified at 24 GiB and
    # rows certified at 32 GiB were indistinguishable in the registry, and a re-tune at a
    # smaller carve replaced a better figure with nothing recording which pool either came
    # from (schema v8, col 48).
    cat > "$LLM_REGISTRY" <<'EOF'
#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram|prefill_tps|p2_ctx|p2_batch|p2_ubatch|p2_tps|p2_prefill
1|Model One|model-one.gguf|1.0G|Q4_K_M/q8_0|qwen2|24|4096|6|1024|256|1|1024|llama_server|auto|on|0|no|no|no
EOF
    # The carve is the 33rd argument; everything between tps and it is the optional block.
    __llm_autotune_profile_save "1" "native" "4608" "1024" "256" "1" "256" "12.3" \
        "" "" "" "" "" "" "" "" "" "" "" "" "" "" "" \
        "" "" "" "" "" "" "" "" "" "24576"
    [[ "$(awk -F'|' '$3=="model-one.gguf"{print $49}' "$LLM_REGISTRY")" == "24576" ]]
    # A re-tune at a DIFFERENT carve REPLACES it: col 17 is replaced by the same save, so a
    # carve kept from the previous run would name a pool this tps was not measured in.
    __llm_autotune_profile_save "1" "native" "4608" "1024" "256" "1" "256" "11.9" \
        "" "" "" "" "" "" "" "" "" "" "" "" "" "" "" \
        "" "" "" "" "" "" "" "" "" "32768"
    [[ "$(awk -F'|' '$3=="model-one.gguf"{print $49}' "$LLM_REGISTRY")" == "32768" ]]
    # A caller that cannot read the card passes nothing and must NOT erase what was recorded.
    __llm_autotune_profile_save "1" "native" "4608" "1024" "256" "1" "256" "11.9" \
        "" "" "" "" "" "" "" "" "" "" "" "" "" "" "" \
        "" "" "" "" "" "" "" "" "" ""
    [[ "$(awk -F'|' '$3=="model-one.gguf"{print $49}' "$LLM_REGISTRY")" == "32768" ]]
    # A non-numeric carve is dropped, not written as a label.
    __llm_autotune_profile_save "1" "native" "4608" "1024" "256" "1" "256" "11.9" \
        "" "" "" "" "" "" "" "" "" "" "" "" "" "" "" \
        "" "" "" "" "" "" "" "" "" "auto"
    [[ "$(awk -F'|' '$3=="model-one.gguf"{print $49}' "$LLM_REGISTRY")" == "32768" ]]
    # The row still agrees with the header the same writer emitted.
    local _ncols
    _ncols=$(awk -F'|' 'NR==1{print NF}' "$LLM_REGISTRY")
    [[ "$(awk -F'|' '$3=="model-one.gguf"{print NF}' "$LLM_REGISTRY")" == "$_ncols" ]]
}

@test "ctxbudget-003: window policy classifies the observed profile (pure, no GPU)" {
    # 1000 observed + the default 4096 reserve = 5096 -> 5120 (rounded UP).
    [[ "$(__autotune_window_policy 4096 "")" == "profile-missing" ]]
    [[ "$(__autotune_window_policy 4096 0)" == "profile-missing" ]]
    [[ "$(__autotune_window_policy 4096 "n/a")" == "profile-missing" ]]
    [[ "$(__autotune_window_policy 4096 1000)" == "profile-under:5120" ]]
    [[ "$(__autotune_window_policy 5120 1000)" == "profile-fits:5120" ]]
    [[ "$(__autotune_window_policy 8192 1000)" == "profile-over:5120" ]]
    # The reserve is an argument, so an explicit value must be honoured — and a
    # 1024-token observed prompt fits exactly in a 1024 window with reserve 0.
    [[ "$(__autotune_window_policy 2048 1000 1024)" == "profile-fits:2048" ]]
    [[ "$(__autotune_window_policy 1024 1000 0)" == "profile-fits:1024" ]]
}

@test "ctxbudget-003: profile-save records and verifies ctx_policy (col 45)" {
    mkdir -p "$(dirname "$LLM_REGISTRY")"
    {
        printf '%s\n' "$LLM_REGISTRY_HEADER"
        printf '%s\n' "1|Model One|model-one.gguf|1.0G|Q4_K_M/q8_0|qwen2|24|4096|6|1024|256|1|1024|llama_server|auto|on|0|no|no|no"
    } > "$LLM_REGISTRY"
    __llm_autotune_profile_save "1" "native" "4608" "1024" "256" "1" "256" "12.3" \
        "" "" "" "" "" "" "" "Q4_K_M/q8_0/q8_0" "24" \
        "" "" "" "" "" "" "legal" "" "" "" "" "" "" "profile-over:5120"
    [[ "$(grep "^1|" "$LLM_REGISTRY" | cut -d'|' -f46)" == "profile-over:5120" ]]
    # A verdict outside the helper's grammar is dropped, never written unchecked:
    # the column keeps its previous value rather than taking the bad label.
    __llm_autotune_profile_save "1" "native" "4608" "1024" "256" "1" "256" "12.3" \
        "" "" "" "" "" "" "" "Q4_K_M/q8_0/q8_0" "24" \
        "" "" "" "" "" "" "legal" "" "" "" "" "" "" "not-a-verdict"
    [[ "$(grep "^1|" "$LLM_REGISTRY" | cut -d'|' -f46)" == "profile-over:5120" ]]
    # The read-back must FAIL when col 45 is not what was requested.  Tamper with
    # the row between the writer's mv and its verification: a save that reports
    # success here has no ctx_policy verification at all.
    mv() {
        command mv "$@"
        awk -F'|' -v OFS='|' '$1 == "1" { $46 = "tampered" } { print }' \
            "$LLM_REGISTRY" > "${LLM_REGISTRY}.tamper"
        command mv "${LLM_REGISTRY}.tamper" "$LLM_REGISTRY"
    }
    if __llm_autotune_profile_save "1" "native" "4608" "1024" "256" "1" "256" "12.3" \
        "" "" "" "" "" "" "" "Q4_K_M/q8_0/q8_0" "24" \
        "" "" "" "" "" "" "legal" "" "" "" "" "" "" "profile-over:5120"; then
        echo "a tampered ctx_policy must fail the write verification" >&2
        return 1
    fi
}

@test "autotune-draft: a draft head is refused before the lock, naming why" {
    # Measured 2026-11-23: row 7 of the live registry is
    # NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-NVFP4-LiLiCorr.gguf — a 1.26 GiB `dflash` DRAFT.
    # A draft is passed beside its target as --spec-draft-model, so measuring it alone can
    # only fail.  Catches: a sweep that launches a draft and certifies a row for a model that
    # can never serve; and a refusal placed AFTER bin/heavy-job, which would queue behind the
    # box-wide lock to deliver a message that needed no lock at all.
    local sandbox="$BATS_TEST_TMPDIR/draft"
    # The box profile re-derives LLAMA_MODEL_DIR as $HOME/models/active (config/hosts.d/
    # asus-n1n-rtx-spark.conf:95), so an exported LLAMA_MODEL_DIR is discarded and the
    # fixture has to live where the profile looks.
    mkdir -p "$sandbox/home/models/active" "$sandbox/bin"
    truncate -s 400M "$sandbox/home/models/active/draft-LiLiCorr.gguf"
    # A systemctl that records and changes nothing, and AUTOTUNE_SELFTEST=1 so 11d's
    # process reaper refuses to run.  This case asserts a refusal that comes BEFORE the lane
    # stand-down, but the guard is a claim until something proves it: 11d's
    # `__llm_stand_down_cuda_lanes` now guards on TAC_TEST_TMPDIR as well, and the reaper kills
    # by PROCESS, so a systemctl stub alone is not enough — measured under this case's own
    # mutation, 2026-11-23, which stopped the live chat and measure lanes.  The stub plus the
    # selftest guard make "no production unit was touched" an assertion.
    local syslog="$sandbox/systemctl.log"
    : > "$syslog"
    cat > "$sandbox/bin/systemctl" <<EOS
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$syslog"
case "\$*" in *is-active*) exit 1 ;; esac
exit 0
EOS
    chmod +x "$sandbox/bin/systemctl"
    {
        printf '%s\n' "$LLM_REGISTRY_HEADER"
        printf '%s\n' '1|Draft Head|draft-LiLiCorr.gguf|0.4G|unknown/q8_0/q8_0|dflash|999|4096|6|1024|256|1|256|native|auto|on|0|no|no|no'
    } > "$sandbox/models.conf"

    run env -u VIRTUAL_ENV -u HEAVY_JOB_HELD HOME="$sandbox/home" \
        PATH="$sandbox/bin:$PATH" TAC_TEST_TMPDIR="$sandbox" \
        AUTOTUNE_SELFTEST=1 \
        LLAMA_DRIVE_ROOT="$sandbox/home/models" \
        LLM_REGISTRY="$sandbox/models.conf" \
        LLM_STATE_DIR="$sandbox/.llm" TAC_STATE_DIR="$sandbox/tac-state" \
        HEAVY_JOB_LOCK="$sandbox/heavy-job.lock" \
        bash "$REPO_ROOT/scripts/autotune-model.sh" draft-LiLiCorr.gguf 2>&1

    [ "$status" -eq 1 ] || { echo "expected a refusal, got rc=$status:"; printf '%s\n' "$output"; return 1; }
    [[ "$output" == *"speculative draft head"* ]] \
        || { echo "the refusal did not name the reason:"; printf '%s\n' "$output"; return 1; }
    [[ "$output" == *"--spec-draft-model"* ]] \
        || { echo "the refusal did not say what to do instead"; return 1; }
    # The lock file is created by bin/heavy-job.  Its absence is what makes "before the
    # lock" an observation rather than a claim.
    [ ! -e "$sandbox/heavy-job.lock" ] \
        || { echo "the refusal ran AFTER the heavy-job lock was taken"; return 1; }
    # And the lane stand-down was never reached.
    ! grep -q ' stop ' "$syslog" \
        || { echo "a refused draft still stood a lane down:"; grep ' stop ' "$syslog"; return 1; }
}

@test "autotune-001: autotune-model.sh accepts --workload and env default chat" {
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *"--workload"* ]]
    [[ "$src" == *"LLM_AUTOTUNE_WORKLOAD"* ]]
    [[ "$src" == *"WORKLOAD=\"\${LLM_AUTOTUNE_WORKLOAD:-chat}\""* ]]
    # Scoring payload + fill payload are workload-driven (prompt sets shared).
    [[ "$src" == *"__workload_payload_json"* ]]
    [[ "$src" == *"PROMPTS_LEGAL[0]"* ]]
    [[ "$src" == *"PROMPTS_AGENTIC[0]"* ]]
    # Workload is recorded in the registry row on save.
    [[ "$src" == *'"$WORKLOAD"'* ]]
    [[ "$src" == *"workload=%s"* ]]
}

@test "autotune task-contract checks run once before profile persistence" {
    local src prompts gate_line save_line
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    prompts=$(< "$REPO_ROOT/scripts/prompt-sets.sh")
    [[ "$src" == *"__autotune_task_quality_check"* ]]
    [[ "$src" == *"tools/llm_task_quality.py"* ]]
    [[ "$src" == *"probe_workloads=(legal agentic)"* ]]
    [[ "$src" == *"chat) return 0"* ]]
    [[ "$prompts" == *"each item has exactly the shape"* ]]
    gate_line=$(grep -n '^        if ! __autotune_task_quality_check' "$REPO_ROOT/scripts/autotune-model.sh" | cut -d: -f1)
    save_line=$(grep -n '^[[:space:]]*__llm_autotune_profile_save ' "$REPO_ROOT/scripts/autotune-model.sh" | cut -d: -f1)
    [[ -n "$gate_line" && -n "$save_line" && "$gate_line" -lt "$save_line" ]]
}

@test "autotune-003: profile-save records ttft_ms (col 34, v6 schema)" {
    cat > "$LLM_REGISTRY" <<'EOF'
#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram
1|Model One|model-one.gguf|1.0G|Q4_K_M/q8_0|qwen2|24|4096|6|1024|256|1|1024|llama_server|auto|on|0|no|no|no
EOF
    __llm_autotune_profile_save "1" "native" "4608" "1024" "256" "1" "256" "12.3" \
        "" "" "" "" "" "" "" "Q4_K_M/q8_0/q8_0" "24" \
        "" "" "" "" "" "" "legal" "145.5"
    local row
    row=$(grep "^1|" "$LLM_REGISTRY")
    [[ "$(echo "$row" | cut -d'|' -f35)" == "145.5" ]]
    # DERIVED, as above: agreement with the header, not a frozen width.
    [[ "$(echo "$row" | awk -F'|' '{print NF}')" == "$(awk -F'|' 'NR==1{print NF}' "$LLM_REGISTRY")" ]]
}

@test "autotune-003: autotune-model.sh measures TTFT via a streaming probe" {
    local src py_probe
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    py_probe=$(< "$REPO_ROOT/tools/autotune/http_probe.py")
    [[ "$src" == *"ttft_probe"* ]]
    [[ "$src" == *"tools.autotune ttft-stream"* ]]
    [[ "$py_probe" == *'"stream": True'* ]]
    [[ "$py_probe" == *'delta.get("content")'* ]]
    [[ "$src" == *"TTFT_MS"* ]]
    [[ "$src" == *"ttft_ms=%s"* ]]
}

@test "autotune-004: profile-save records the parallel envelope (field 12)" {
    cat > "$LLM_REGISTRY" <<'EOF'
#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram
1|Model One|model-one.gguf|1.0G|Q4_K_M/q8_0|qwen2|24|4096|6|1024|256|1|1024|llama_server|auto|on|0|no|no|no
EOF
    __llm_autotune_profile_save "1" "native" "4608" "1024" "256" "2" "256" "12.3" \
        "" "" "" "" "" "" "" "Q4_K_M/q8_0/q8_0" "24" \
        "" "" "" "" "" "" "legal"
    local row
    row=$(grep "^1|" "$LLM_REGISTRY")
    # parallel column (field 12 incl. model number) = the measured envelope.
    [[ "$(echo "$row" | cut -d'|' -f13)" == "2" ]]
}

@test "autotune-004: --parallel is pinned to 1 and the window invariant is asserted" {
    # Retired 2026-09-14.  The old sweep recorded the largest N that "served",
    # but kv_unified defaults to false, so --parallel N DIVIDES the served
    # window by N — which is why it recorded the MAXIMUM (16) in 34 of 35 rows:
    # under the premise it assumed, 16 x ~1.2 GB of KV cannot fit a 4 GB card,
    # so its own result falsified its premise.
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *"WIN_PARALLEL=1"* ]]
    [[ "$src" != *"for _pp in 2 4 8 16"* ]]

    local e11
    e11=$(< "$REPO_ROOT/scripts/11e-llm-model.sh")
    [[ "$e11" == *"AUTOTUNE-004"* ]]
    [[ "$e11" == *"parallel_slots=1"* ]]
    [[ "$e11" != *"row_parallel_envelope"* ]]
    # ...and the invariant that actually protects the window:
    # advertised ctx == n_ctx_slot from /props.
    [[ "$e11" == *"/props"* ]]
    [[ "$e11" == *".default_generation_settings.n_ctx"* ]]
    [[ "$e11" == *"window mismatch"* ]]
}

@test "autotune-samples: certified numbers are medians of >=3 samples, never one" {
    # 2026-09-14: the same binary, prompt and n_predict spans ~45-67 tps on this
    # box (+/-15%), so a single sample is not evidence.  bench_once_multi spawns
    # ONE server and issues N requests against it, so extra samples cost no
    # extra CUDA contexts - the spawn-churn reasoning that justified samples=1
    # for profile 2 did not apply.  Pin the floors: lowering either is a
    # deliberate edit, not a tidy-up.
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    # winner certification: 5 samples, filled cache
    [[ "$src" == *'"$BEST_U" 5 "$EFFECTIVE_MMAP"'* ]]
    # profile 2: 3 samples, filled cache
    [[ "$src" == *'"$P2_U" 3 "$EFFECTIVE_MMAP"'* ]]
    # and the two PERSISTED numbers must not come from a single sample.
    # Deliberately scoped: Phase 4's descent probes (autotune-model.sh:1556,
    # :1573) and the spec-decode block sweep (:1733) still run one sample each
    # because they SELECT a candidate and do not persist a number — raising
    # those multiplies the descend loop and is a separate decision.
    if echo "$src" | grep -E '^[[:space:]]*_(cert|p2t)=\$\(' | grep -q '" 1 '; then
        echo "FAIL: a persisted TPS is certified from a single sample"
        return 1
    fi
}

@test "autotune: a missing profile-save helper fails loudly, never as a no-op" {
    # Regression (2026-09-13): the completion block ran the save only inside
    # `elif declare -f __llm_autotune_profile_save` with NO else.  When the
    # console's llm-manager sub-modules failed to load, neither branch ran and
    # the unchanged `saved:` line was still printed from the registry — a whole
    # sweep "completed" while certifying nothing.  The else must exist and must
    # exit non-zero so the caller marks the row failed.
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *"the winner was NOT saved"* ]]

    run grep -A2 'the winner was NOT saved' "$REPO_ROOT/scripts/autotune-model.sh"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"exit 1"* ]]
}

@test "autotune: refuses to run against a degraded console (load sentinel)" {
    # Regression (2026-09-13): a console whose sub-modules failed to load still
    # reached the certification phase.  The guard is three-part and all three
    # must stay wired together: the loader counts the failures, env.sh exports a
    # sentinel, and autotune refuses before touching the GPU.  (autotune's own
    # `source env.sh 2>/dev/null` discards the human-readable report, so the
    # sentinel is the only signal that survives.)
    local loader envsrc auto
    loader=$(< "$REPO_ROOT/scripts/_startup-env.sh")
    envsrc=$(< "$REPO_ROOT/env.sh")
    auto=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$loader" == *"__TAC_SUBMODULE_FAILURES"* ]]
    [[ "$envsrc" == *"TAC_LOAD_DEGRADED"* ]]
    [[ "$auto" == *"TAC_LOAD_DEGRADED"* ]]
    [[ "$auto" == *"refusing to autotune"* ]]
}

# ── AUTOTUNE decision-logic regression harness ───────────────────────────────
# AUTOTUNE_SELFTEST replaces bench_ctx/ttft_probe/cleanup_gpu with canned curves
# and skips persistence, so the probe -> descent -> certification path runs
# server-free in seconds.  Isolation notes:
#   * LLAMA_MODEL_DIR is PROFILE-OWNED and its shape differs per box: intel-xe-cuda
#     (and a generic box) derive it as $LLAMA_DRIVE_ROOT/active, while asus-n1n-rtx-spark
#     names a FLAT $HOME/models store.  LLAMA_DRIVE_ROOT is therefore NOT the lever it
#     used to be, so the fixture is planted at BOTH candidate paths (see _selftest_run).
#     LLM_REGISTRY is now overridable (2026-10-30), so it is set EXPLICITLY below:
#     without that, the value exported at the top of this file would follow the run
#     into the sandbox and quietly be the registry under test.
#   * the documented LLM_AUTOTUNE_BASELINE_GAP_MAX knob tolerates the CUDA lane
#     holding the card, which would otherwise refuse the run before any logic.
# _selftest_run() — the shared harness.  Two facts about it were measured on THIS box
# (ProArt, asus-n1n-rtx-spark profile) on 2026-11-02, and both made cases 14-20/22-25 red
# BEFORE this file's DEF-024 work:
#   * tools/host-profile.sh CLEARS LLM_REGISTRY before sourcing the profile (it treats it
#     as a profile-owned fact), so `LLM_REGISTRY=<sandbox>` in the env does not survive on
#     a box whose profile names the registry itself (asus: $HOME/models/active/models.conf).
#     The fixture is therefore written where the console RESOLVES the registry, which is
#     the same path through the same profile the script under test uses — so the harness is
#     box-independent rather than pinned to the intel layout.
#   * the MODEL STORE's shape is a profile fact too (asus names $HOME/models/active; the
#     intel profile derives $LLAMA_DRIVE_ROOT/active).  The fixture is planted at every
#     candidate the console itself reports, so the case measures the code and not the
#     profile.
_selftest_paths() {
    local sandbox="$1" out=""
    # swallow-ok: the probe's stderr is the profile's one-line announce; its STDOUT is the answer
    out=$(env -u VIRTUAL_ENV HOME="$sandbox/home" LLAMA_DRIVE_ROOT="$sandbox/drive" \
        bash -c 'source "$1/scripts/01-constants.sh" >/dev/null 2>&1; printf "%s|%s" "${LLM_REGISTRY:-}" "${LLAMA_MODEL_DIR:-}"' _ "$REPO_ROOT" 2>/dev/null)
    [[ -n "$out" ]] || out="$sandbox/home/.llm/models.conf|"
    printf '%s\n' "$out"
}

_selftest_registry_path() {
    _selftest_paths "$1" | cut -d'|' -f1
}

# The CARD is an input to this decision logic, so the harness STATES it instead of reading
# whatever the box happens to be running.  Measured 2026-11-02: a serving lane holding its
# VRAM made the baseline gate refuse, so these cases passed or failed depending on whether
# that lane was up at that instant — and every run also killed real processes and could
# stand a REAL systemd lane down.  The stubs below answer for the sandbox: a fully free
# card and no units, so a case measures the autotune's decisions and nothing else.
_selftest_isolate() {
    # shellcheck disable=SC2317  # invoked by the child bash through the exported environment
    nvidia-smi() {
        case "$*" in
            *memory.free*|*memory.total*) printf '81920\n' ;;
            *memory.used*) printf '0\n' ;;
            *pstate*) printf 'P0\n' ;;
            *clocks_throttle_reasons.active*) printf '0x0\n' ;;
            *temperature.gpu*) printf '45, 1500\n' ;;
            *) printf '0\n' ;;
        esac
    }
    pkill() { return 0; }
    pgrep() { return 1; }
    systemctl() { return 1; }
    export -f nvidia-smi pkill pgrep systemctl
}

_selftest_run() {
    local sandbox="$1"; shift
    # AUTOTUNE_SELFTEST=1 replaces the engine with canned curves, but the script still PACES its
    # polls with `sleep 1`, so a case measured 35.9s wall against 1.8s of CPU — it was waiting,
    # not testing, and the retry COUNTS (not the elapsed time) are what the cases assert.
    # Exported, because the script runs in a child bash: a plain function would not reach it.
    sleep() { :; }
    export -f sleep
    mkdir -p "$sandbox/home/.llm" "$sandbox/drive/active" "$sandbox/home/models"
    _selftest_isolate
    # The autotune paces its VRAM read through `timeout ... nvidia-smi`, which EXECS a PATH
    # binary and never sees the exported bash FUNCTION above — so the function stub left the
    # read on the REAL card.  Measured 2026-12-04 on a dxgkrnl wedge: `nvidia-smi --query-gpu=
    # memory.total` segfaulted (rc 139) and these cases read total='' free='', refusing to
    # autotune for a reason that was the box's, not the code's.  An executable stub FIRST on
    # PATH makes the fixture hermetic on a wedged card, which is what a selftest must be.
    mkdir -p "$sandbox/bin"
    cat > "$sandbox/bin/nvidia-smi" <<'STUB'
#!/usr/bin/env bash
case "$*" in
    *memory.free*|*memory.total*) printf '81920\n' ;;
    *memory.used*) printf '0\n' ;;
    *pstate*) printf 'P0\n' ;;
    *clocks_throttle_reasons.active*) printf '0x0\n' ;;
    *temperature.gpu*) printf '45, 1500\n' ;;
    *) printf '0\n' ;;
esac
STUB
    chmod +x "$sandbox/bin/nvidia-smi"
    # _SELFTEST_FIXTURE=<case> plants a REAL metadata fixture (make-gguf-fixture.py) instead
    # of the unparseable stub.  The capacity ctx comes from the GGUF's <arch>.context_length,
    # so a test that needs a ceiling ABOVE MIN_CTX must use one: 'plain-ctx' declares
    # qwen2/32768 with 28 blocks, which the ctx bounds clamp to 32768.
    local _fixture=""
    local _a
    for _a in "$@"; do
        [[ "$_a" == _SELFTEST_FIXTURE=* ]] && _fixture="${_a#*=}"
    done
    if [[ -n "$_fixture" ]]; then
        "$TAC_PYTHON" "$REPO_ROOT/tests/helpers/make-gguf-fixture.py" \
            "$_fixture" "$sandbox/drive/active/stub.gguf" >/dev/null
    else
        printf 'not-a-real-gguf' > "$sandbox/drive/active/stub.gguf"
    fi
    # The registry row names `stub.gguf` RELATIVE to LLAMA_MODEL_DIR, and that dir is
    # profile-owned (see the isolation note above): copy the planted fixture to the flat
    # $HOME/models path too, so the relative name resolves on a box whose profile names a
    # flat store rather than deriving $LLAMA_DRIVE_ROOT/active.
    cp "$sandbox/drive/active/stub.gguf" "$sandbox/home/models/stub.gguf"
    local _reg _mdir _paths
    _paths=$(_selftest_paths "$sandbox")
    _reg="${_paths%%|*}"
    _mdir="${_paths#*|}"
    if [[ -n "$_mdir" ]]; then
        mkdir -p "$_mdir"
        cp "$sandbox/drive/active/stub.gguf" "$_mdir/stub.gguf"
    fi
    mkdir -p "$(dirname "$_reg")"
    {
        printf '%s\n' "$LLM_REGISTRY_HEADER"
        printf '%s\n' '1|Stub Model|stub.gguf|0.1G|Q4_K_M/q8_0|llama|0|4096|4|1024|256|1|256|native|auto|on|0|no|no|no'
    } > "$_reg"
    # LLM_AUTOTUNE_VRAM_CAP_MULT is pinned so the probe ceiling is the fixture's
    # DECLARED ctx and not host-dependent.  The real ceiling is min(native, start x mult),
    # and `start` comes from live free-VRAM heuristics; on a box with less free VRAM the
    # cap lands BELOW the fixture's window (observed: 12,288 vs the 32,768 this file's
    # _SELFTEST_CERT_GAP_* case is written against), so the canned curve never fires and
    # the case silently asserts nothing.  Lifting the multiplier off the native window
    # makes the ceiling the model's own context_length on every host.
    # HEAVY_JOB_LOCK is sandboxed to this case: autotune-model.sh re-execs through
    # bin/heavy-job, which takes an exclusive flock on ${HEAVY_JOB_LOCK:-/tmp/heavy-job.lock}.
    # With the default lock a unit test blocks indefinitely while ANY other heavy job on the
    # box (another repo's pytest, an autotune batch) holds it — measured 2026-10-02, a
    # 45+ min investigator pytest held it and this filtered case hung with no output. A
    # test-private lock makes the suite independent of the shared box-wide lock while still
    # exercising the real heavy-job serialisation path (card 34c28be3).
    # LLM_STATE_DIR is pinned for the same reason as the registry: the engine writes
    # its run log under $LLM_STATE_DIR/autotune-logs, so a direct run of this suite
    # put fixture logs beside the live ones (286 rows-999 logs measured 2026-11-19).
    env -u VIRTUAL_ENV HOME="$sandbox/home" LLAMA_DRIVE_ROOT="$sandbox/drive" \
        PATH="$sandbox/bin:$PATH" \
        LLM_REGISTRY="$_reg" LLM_STATE_DIR="$sandbox/.llm" \
        TAC_STATE_DIR="$sandbox/tac-state" \
        HEAVY_JOB_LOCK="$sandbox/heavy-job.lock" \
        CUDA_CYCLE_FILE="$sandbox/cycles" CUDA_STALL_FILE="$sandbox/stalls" \
        LLM_AUTOTUNE_BASELINE_GAP_MAX=999999 AUTOTUNE_SELFTEST=1 \
        LLM_AUTOTUNE_VRAM_CAP_MULT=4194304 LLAMA_MAX_PROBE_CTX=32768 \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$sandbox/watchdog-cuda.suspend" \
        LLM_AUTOTUNE_RESULT_FILE="$sandbox/autotune.result" "$@" \
        bash "$REPO_ROOT/scripts/autotune-model.sh" 1 --workload chat 2>&1
}

@test "autotune-selftest: a below-floor model descends and records best-effort" {
    # TPS-first policy (2026-08-29): below the floor at capacity -> descend to
    # MIN_CTX, then record the best-effort config.  This is the case the stale
    # 2026-08-27 note insisted had to certify capacity instead.
    run _selftest_run "$BATS_TEST_TMPDIR/below"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"recording best-effort config"* ]]
    [[ "$output" == *"8.5 tps"* ]]
}

@test "autotune-selftest: a capacity that meets the floor is certified at capacity" {
    run _selftest_run "$BATS_TEST_TMPDIR/floor" _SELFTEST_FLOOR_ABOVE=32768
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"12.0 tps"* ]]
    [[ "$output" != *"recording best-effort config"* ]]
}

@test "autotune-selftest: a selftest run never touches the REAL watchdog suspend hold" {
    # The harness stubs nvidia-smi/pkill/pgrep/systemctl, which covers every COMMAND the autotune
    # uses -- but the suspend hold is a file WRITE, so a selftest run took the real
    # /dev/shm/llama-watchdog-cuda.suspend, the watchdog honoured it, and the production CUDA lane
    # was stood down so that a unit test could assert a decision.  Measured 2026-11-04: VS Code's
    # pytest run stopped llama-cuda-qwen3coder-30b-chat twice in four minutes this way.
    # Assert on the FILE, not on the code that is supposed to avoid it: a stub cannot cover a path.
    local hold="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
    local before after
    before="absent"; [[ -e "$hold" ]] && before="$(cat "$hold")"
    run _selftest_run "$BATS_TEST_TMPDIR/hold"
    [[ "$status" -eq 0 ]]
    after="absent"; [[ -e "$hold" ]] && after="$(cat "$hold")"
    [[ "$after" == "$before" ]]
}

@test "autotune-selftest: with no hold path named, the selftest still refuses the real one" {
    # The harness above passes its own hold path, so it would keep a leaky script green: the test
    # would be asserting the harness's care, not the script's.  This case names NO path (an empty
    # assignment arrives last in the env list and wins), which is the caller a future harness is,
    # and requires the script itself to redirect.
    local hold="/dev/shm/llama-watchdog-cuda.suspend"
    local before after
    before="absent"; [[ -e "$hold" ]] && before="$(cat "$hold")"
    run _selftest_run "$BATS_TEST_TMPDIR/noredirect" LLAMA_WATCHDOG_CUDA_SUSPEND_FILE=
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"suspend hold redirected"* ]]
    after="absent"; [[ -e "$hold" ]] && after="$(cat "$hold")"
    [[ "$after" == "$before" ]]
}

@test "autotune-selftest: a certification below the floor descends at the certification's sample count" {
    # The 2026-09-17 defect: Phase 4's floor gate judges each rung from ONE sample, so a
    # config can PASS it and then certify far below the floor with the 5-sample median —
    # and pre-fix the run recorded that ctx anyway (rows 13/14 advertised 131,072 at ~3 tps
    # while their own Phase-4 rungs read ~14, reproduced across a cold boot, with the ttft
    # probe agreeing with the certification).  Here the capacity ctx is 32768: one sample
    # reads 12.0 (gate passes) and five read 3.0 (= 12 / FACTOR 4, gate would fail), so the
    # run must descend and adopt a smaller window that holds the floor under the SAME
    # measurement — and must NOT be written off as too slow.
    run _selftest_run "$BATS_TEST_TMPDIR/certgap" \
        _SELFTEST_FIXTURE=plain-ctx \
        _SELFTEST_FLOOR_ABOVE=32768 \
        _SELFTEST_CERT_GAP_ABOVE=32768 \
        _SELFTEST_CERT_GAP_FACTOR=4
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"descending at the certification's sample count"* ]]
    [[ "$output" == *"floor met at ctx"* ]]
    [[ "$output" != *"recording best-effort config"* ]]
}

@test "autotune-selftest: a flat below-floor row is NOT re-walked at the certification's sample count" {
    # Catches the 2026-11-19 budget burn (row 9, Qwen3.8 27B, 27.7G dense on unified memory):
    # Phase 4 read ~8.2 tps at every rung, declared "flat across ctx — too slow (walk stopped
    # early)", and then the post-certification descent re-walked the SAME ladder from 147,456
    # down to 4,096 at 5 samples a rung — 13 more llama-server spawns, all ~8.0 tps.  The
    # ledger went 49 -> 62, the guard fired after the walk, and the row exited 3 with nothing
    # saved: two hours of measurement discarded and the row left owed for the next boot.
    # The post-cert descent exists for the OPPOSITE case (Phase 4 passed the floor on one
    # sample, the 5-sample median failed it); a row Phase 4 already judged too slow has no
    # window left to find.  The default canned curve is exactly that row: 8.5 tps at every ctx;
    # the plain-ctx fixture (native 32,768) gives the ladder enough rungs for the flat stop to
    # fire ABOVE min ctx, which is the precondition for the post-cert descent to run at all.
    run _selftest_run "$BATS_TEST_TMPDIR/flatcert" _SELFTEST_FIXTURE=plain-ctx
    [[ "$status" -eq 0 ]] || { echo "$output"; return 1; }
    [[ "$output" == *"recording best-effort config"* ]]
    [[ "$output" != *"descending at the certification's sample count"* ]] || {
        echo "a row Phase 4 already judged too slow was re-walked at 5 samples a rung:"
        echo "$output"
        return 1
    }
}

@test "autotune-selftest: flat beam anchors skip neighbor expansion rounds" {
    run _selftest_run "$BATS_TEST_TMPDIR/beamflat" _SELFTEST_FIXTURE=plain-ctx
    [[ "$status" -eq 0 ]] || { echo "$output"; return 1; }
    [[ "$output" == *"anchors flat"* ]]
    [[ "$output" == *"skipping neighbor rounds"* ]]
    [[ "$output" != *"combo 512/512"* ]]
    [[ "$output" != *"combo 1024/128"* ]]
}

@test "autotune-selftest: re-climbing ctx is skipped when already at MAX_CTX" {
    run _selftest_run "$BATS_TEST_TMPDIR/reclimbmax" _SELFTEST_FIXTURE=plain-ctx
    [[ "$status" -eq 0 ]] || { echo "$output"; return 1; }
    [[ "$output" == *"re-climbing ctx: skipped — already at max ctx"* ]]
    [[ "$output" != *"re-climbing ctx for combo"* ]]
}

@test "autotune-selftest: a ceiling above the probed capacity forces the filled-load descent" {
    run _selftest_run "$BATS_TEST_TMPDIR/oom" _SELFTEST_OOM_ABOVE=8192
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"descending to the highest ctx that sustains"* ]]
    [[ "$output" == *"recording best-effort config"* ]]
}

@test "autotune-selftest: a model that runs out of memory at every ctx exits non-zero" {
    # The fixture is an OOM at every rung, so the class is resource exhaustion — the
    # "cannot be loaded / unsupported" wording belongs to the load_fail case below,
    # which pins it against the fixture that actually produces a load failure.  Asserting
    # it here was stale: it survived while the classifier gained resource_exhausted
    # (fe933be6) and the run started naming the shape "model cannot run at any ctx".
    run _selftest_run "$BATS_TEST_TMPDIR/unloadable" _SELFTEST_OOM_ABOVE=2048
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"model cannot run at any ctx"* ]]
}

# ── load_fail aborts the ctx walk; an OOM still walks (2026-10-14) ───────────
# A hard LOAD failure (unsupported/corrupt GGUF, arch needs a context it has not
# got) is not an OOM: shrinking ctx cannot make an unloadable file load, so the
# halving walk was one wasted llama-server spawn and CUDA cycle per step — rows 2
# and 3 on 2026-10-14 walked 40,960 -> 2,560 (and the mmap fallback repeated it)
# until the boot's 60-cycle ledger was spent.  These two cases pin BOTH halves of
# the policy, because a "stop on everything" change would pass the first alone.

@test "autotune-selftest: a load_fail STOPS the ctx walk after one attempt (no halving)" {
    # Catches: the pre-change behaviour where a load_fail was walked down ctx by
    # ctx.  With the walk stopped, only ONE Test rung is reported and no
    # ": dropping to" halving line is printed (the real code prints "Test N: ctx
    # X - unsupported model - model cannot run at any ctx" and then skips the rest).
    run _selftest_run "$BATS_TEST_TMPDIR/loadfail" _SELFTEST_LOAD_FAIL=1
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"Test 1:"* ]]
    [[ "$output" != *"dropping to"* ]]
    [[ "$output" == *"unsupported"* || "$output" == *"cannot be loaded"* ]]
}

@test "autotune-selftest: an OOM still walks the ctx down (the load-fail stop must not regress it)" {
    # The control: shrinking ctx IS the fix for a memory failure, so the halving
    # walk must remain.  Without this case a stop-on-everything change would pass
    # the load-fail case above while silently breaking OOM recovery.
    run _selftest_run "$BATS_TEST_TMPDIR/walkdown" _SELFTEST_OOM_ABOVE=2048
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"dropping to"* ]]
}

@test "autotune: a load failure is classified from the log, so a FAILURE that is not flash-attn is not called one" {
    # Catches the misattribution that hid this defect for hours: the launch retry
    # used to print "flash-attn load failure" for EVERY launch failure, so an
    # unloadable GGUF ("load_model: failed to load model") read as an FA fault.
    # The retry stays; the message must name the failure the log shows.  Source-level
    # because it is the CALL SITE's wording that lied, not a pure function's verdict.
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *'flash-attn load failure — retrying'* ]] && {
        echo "the retry must not assert flash-attn for a failure the log did not name"; return 1; }
    [[ "$src" == *'_fa_cause=$(_startup_fail_type quiet)'* ]]
    [[ "$src" == *'model load failure'* ]]
    [[ "$src" == *'launch failed (no load-failure signature)'* ]]
    # ...the ONE legitimate load-failure retry (FA off) is still attempted...
    [[ "$src" == *'_launch_server || true'* ]]
    # ...and the ctx walk consults the classification before halving.
    [[ "$src" == *'_lft=$(last_fail_type)'* ]]
    # The spelling moved to the one predicate when incomplete_download was added
    # (AUTOTUNE-SHARD-001): the call sites each wrote `== "load_fail"` by hand, so a new
    # unloadable class would have been honoured only at the sites someone remembered.
    # The property is unchanged.
    [[ "$src" == *'if _gguf_unrunnable; then'* ]]
}

# ── WSL2 dxgkrnl leak ledger (2026-09-14) ────────────────────────────────────
# Every bench spawns a llama-server, which is one CUDA context create/destroy;
# dxgkrnl leaks GPU VA per cycle until the VM hangs.  The ledger is a FILE, so
# the guard is testable without a GPU — which is the point: the bug was that the
# counter was written and never read.

@test "autotune-dxg: an exhausted cycle ledger refuses before any spawn" {
    local sb="$BATS_TEST_TMPDIR/exhausted"
    mkdir -p "$sb"
    printf '60\n' > "$sb/cycles"
    : > "$sb/stalls"
    run _selftest_run "$sb" CUDA_CYCLE_FILE="$sb/cycles" CUDA_STALL_FILE="$sb/stalls"
    [[ "$status" -eq 3 ]]
    [[ "$output" == *"CUDA context-cycle budget reached"* ]]
    [[ "$output" == *"wsl --shutdown"* ]]
}

@test "autotune-dxg: consecutive launch stalls halt as the degradation signature" {
    local sb="$BATS_TEST_TMPDIR/stalled"
    mkdir -p "$sb"
    # v160 resets a prior row's stall file at row start; verify the clean start first...
    printf '12\n' > "$sb/cycles"
    printf '2\n' > "$sb/stalls"
    run _selftest_run "$sb" CUDA_CYCLE_FILE="$sb/cycles" CUDA_STALL_FILE="$sb/stalls"
    [[ "$status" -eq 0 ]]
    # ...and verify _cuda_guard_or_exit still halts with exit 3 when stalls hit the bound mid-row.
    printf '12\n' > "$sb/cycles"
    printf '2\n' > "$sb/stalls"
    run bash -c '
        _cuda_cycles() { cat "'"$sb"'/cycles"; }
        _cuda_stalls() { cat "'"$sb"'/stalls"; }
        _preflight_refuse() { echo "REFUSE:$1:$2:$3"; exit "$2"; }
        warn() { printf "%s\n" "$*" >&2; }
        CUDA_CYCLE_BUDGET=60
        CUDA_DEGRADE_CONSECUTIVE_STALLS=2
        AUTOTUNE_SELFTEST=1
        _VRAM_BOOT_BASELINE_FILE="'"$sb"'/none"
        eval "$(awk "/^_cuda_guard_or_exit\(\) \{/,/^\}/" "'"$REPO_ROOT"'/scripts/autotune-model.sh")"
        _cuda_guard_or_exit
    '
    [[ "$status" -eq 3 ]]
    [[ "$output" == *"consecutive launches stalled"* ]]
}

@test "autotune-dxg: a clean ledger still certifies (the guard is not a blanket halt)" {
    local sb="$BATS_TEST_TMPDIR/clean"
    mkdir -p "$sb"
    printf '3\n' > "$sb/cycles"
    : > "$sb/stalls"
    run _selftest_run "$sb" CUDA_CYCLE_FILE="$sb/cycles" CUDA_STALL_FILE="$sb/stalls"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"winner:"* ]]
}

@test "autotune-dxg: AUTOTUNE_SPEC_SWEEP=0 skips the 4-launch sweep without losing the cert" {
    run _selftest_run "$BATS_TEST_TMPDIR/nospec" AUTOTUNE_SPEC_SWEEP=0
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"skipping the sweep to conserve CUDA cycles"* ]]
    [[ "$output" == *"winner:"* ]]
}

@test "autotune-dxg: tight budget after Phase 4 skips optional post-cert sweeps and still certifies" {
    local sb="$BATS_TEST_TMPDIR/tightbudget"
    mkdir -p "$sb"
    printf '57\n' > "$sb/cycles"
    : > "$sb/stalls"
    run _selftest_run "$sb" CUDA_CYCLE_FILE="$sb/cycles" CUDA_STALL_FILE="$sb/stalls"
    [[ "$status" -eq 0 ]] || { echo "$output"; return 1; }
    [[ "$output" == *"skipping spec-decode sweep to preserve certification save"* ]]
    [[ "$output" == *"winner:"* ]]
}

@test "autotune-dxg: a certification that takes the last cycle is SAVED, not discarded" {
    # Measured 2026-12-03 18:13-18:20 GMT (`model autotune 1 5 13 15 16 17`): the run
    # started at ledger 53/60 with seven cycles left.  Row 1's ctx walk, four beam anchors
    # and the filled bench took six, and the median-of-5 certification took the seventh —
    # so the guard AFTER the certification read 60 >= 60 and discarded a healthy 28.73 tps
    # row with "nothing was certified this run"; the batch then halted having certified
    # nothing (exit 4).  Catches: a spent budget refusing a measurement already taken.
    # The canned curve spends no cycles by itself, so the certification seam is stated.
    local sb="$BATS_TEST_TMPDIR/cert-at-ceiling"
    mkdir -p "$sb"
    printf '53\n' > "$sb/cycles"
    : > "$sb/stalls"
    run _selftest_run "$sb" CUDA_CYCLE_FILE="$sb/cycles" CUDA_STALL_FILE="$sb/stalls" \
        _SELFTEST_CERT_TAKES_LAST_CYCLE=1
    [[ "$status" -eq 0 ]] || { echo "$output"; return 1; }
    [[ "$output" == *"SAVING this row"* ]]
    [[ "$output" == *"winner:"* ]]
    [[ "$output" != *"nothing was certified this run"* ]]
}

# The (p2_ctx, p2_tps) pair written to the registry must describe ONE real
# measurement. Applying the ctx clamp after the certification rewrote P2_CTX
# while leaving P2_TPS measured at the un-clamped ctx, so a row could carry a
# p2_tps several times below a tps taken at the very same config (7.7x,
# 2026-09-15) and no consumer could tell that from a genuine regression.
# Clamp first, then certify — this pins the order.
@test "autotune-p2: the ctx clamp runs BEFORE the profile-2 certification" {
    local clamp_line cert_line
    clamp_line=$(grep -nF 'P2_CTX=$BEST_CTX' "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    cert_line=$(grep -nF '_p2t=$(bench_ctx' "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    # Both constructs must exist, or this test is silently asserting nothing.
    [[ -n "$clamp_line" ]]
    [[ -n "$cert_line" ]]
    (( clamp_line < cert_line ))
}

# ── SAMPLER-ARGS: the audit path that did not exist on 2026-09-29 ───────────
# _sampler_args is the only way to answer "what decode policy did this row run
# under?" — the question that could not be answered when row 26's certification was
# audited.  It used to read a CALLER-scope MODEL_PATH, so a direct call printed
# NOTHING and looked like dead wiring; three probes concluded wrongly.  The model is
# an argument now, and the run records its own policy.

@test "thread-candidates: the profile's own base is offered even below the recorded count" {
    # Catches: an overshoot that can never be corrected.  Row 1 recorded 16 of 20
    # threads on a box whose profile names 10 (the 10 X925 cores); the old candidate
    # rule offered only values ABOVE the recorded one, so 10 was never launched and
    # could not win (measured 2026-12-08).
    eval "$(sed -n '/^__autotune_thread_candidates()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"

    run __autotune_thread_candidates 16 10 20
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"10"* ]]
    [[ "$output" == *"20"* ]]

    # A count equal to the recorded one costs a launch and settles nothing.
    run __autotune_thread_candidates 10 10 20
    [[ "$output" == "20" ]]
    run __autotune_thread_candidates 20 10 20
    [[ "$output" == "10" ]]
    # Nothing to probe when the profile and the recorded count agree.
    run __autotune_thread_candidates 20 20 20
    [[ -z "$output" ]]
}

@test "thread-candidates: a non-numeric profile fact probes nothing" {
    eval "$(sed -n '/^__autotune_thread_candidates()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    run __autotune_thread_candidates 16 "" 20
    [[ "$status" -eq 0 ]]
    [[ -z "$output" ]]
}

@test "sampler-args: the model is an argument, and a bare call refuses loudly" {
    # Catches: the hidden-global shape answering "no flags" for a model that HAS them —
    # a false negative that reads as "the autotune does not apply the sampler".
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" != *'local _f="${MODEL_PATH##*/}"'* ]] || {
        echo "the model must not come from a caller-scope MODEL_PATH"
        return 1
    }
    # The registry key is the row's `file` value, NOT a basename: 11a matches that column
    # with `==`, and every `file` in the live registry carries sub-directories, so the
    # basename shape resolved no row at all and the probe launched without the row's
    # sampler (measured 2026-12-08, autotune-model.sh:2333's note).
    [[ "$src" == *'local _f _rp="" _rln=""'* ]]
    [[ "$src" != *'local _f="${1##*/}"'* ]]
    [[ "$src" == *'_f=$(_sampler_registry_key "$1")'* ]]
    # ...and both spawn sites pass it explicitly, so neither can silently emit nothing.
    local _sites
    _sites=$(grep -c 'mapfile -t sampler_args < <(_sampler_args "$MODEL_PATH")' \
        "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$_sites" -eq 2 ]]

    eval "$(sed -n '/^_sampler_registry_key()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^_sampler_args()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    # The refusal goes through the UI helper (ratchet 10.7 forbids a hand-written >&2),
    # so the helper has to be loaded here — the shipped script sources it.
    source "$REPO_ROOT/scripts/05-ui-engine.sh"
    run _sampler_args
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"needs the model path"* ]]
}

@test "sampler-args: flags come from the registry columns, and a blank column emits nothing" {
    # Catches: the spawn flags drifting from the registry column (the drift the function
    # exists to prevent), and a blank column emitting a flag with NO value — which would
    # hand llama-server a bare `--repeat-penalty`.
    eval "$(sed -n '/^_sampler_registry_key()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^_sampler_args()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"

    cat > "$LLM_REGISTRY" <<'EOF'
#|name|file|repeat_penalty|repeat_last_n
1|Spark|spark.gguf|1.1|256
2|Plain|plain.gguf||
EOF

    run _sampler_args spark.gguf
    [[ "$status" -eq 0 ]]
    # One argv word per line (the __spec_launch_flags idiom), so the flag and its value
    # are separate lines — asserting "--repeat-penalty 1.1" would never match.
    [[ "$output" == *"--repeat-penalty"* ]]
    [[ "$output" == *"1.1"* ]]
    [[ "$output" == *"--repeat-last-n"* ]]
    [[ "$output" == *"256"* ]]

    run _sampler_args plain.gguf
    [[ "$status" -eq 0 ]]
    [[ -z "$output" ]]
}

@test "sampler-args: a model in a sub-directory still gets its row's policy" {
    # Catches: the shape every live row has — `file` = "qwen4-35b-a3b/UD-Q8_K_XL/…gguf",
    # reached through MODEL_PATH="$LLAMA_MODEL_DIR/$file".  Keyed on the basename, this
    # resolved no row, emitted no flags, and reported the columns as blank, so the run
    # certified a tps under llama.cpp's defaults while the served lane applied 1.1/256.
    eval "$(sed -n '/^_sampler_registry_key()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^_sampler_args()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"

    cat > "$LLM_REGISTRY" <<'EOF'
#|name|file|repeat_penalty|repeat_last_n
1|Nested|sub/dir/nested.gguf|1.1|256
EOF

    run _sampler_args "$LLAMA_MODEL_DIR/sub/dir/nested.gguf"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"--repeat-penalty"* ]]
    [[ "$output" == *"1.1"* ]]
}

@test "cuda-suspend: live owner refuses, stale is taken over, release is owner-checked" {
    # Card 7d3e7b95: /dev/shm/llama-watchdog-cuda.suspend used to be touch/rm with
    # NO ownership, so a run could release another run's hold (lane back up
    # mid-sweep) and an abort left the hold behind (lane down until someone
    # noticed).  bin/_tac-bin-lib.sh now records the setter's pid; this exercises
    # all three branches against a temp path (never the real /dev/shm file).
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    local f; f="$TMPDIR_BATS/thread.suspend"

    # (1) fresh: this shell owns it, and release removes it.
    _tac_suspend_acquire "$f"
    [[ "$(_tac_suspend_pid "$f")" == "$$" ]]
    _tac_suspend_release "$f"
    [[ ! -e "$f" ]]

    # (2) a LIVE owner: acquire refuses, and a non-owner release leaves it.
    sleep 30 &
    local _live=$!
    printf '%s\n' "$_live" > "$f"
    local rc=0; _tac_suspend_acquire "$f" || rc=$?
    [[ "$rc" -eq 1 ]]
    [[ -e "$f" ]]
    rc=0; _tac_suspend_release "$f" || rc=$?
    [[ "$rc" -eq 1 ]]
    [[ -e "$f" ]]

    # (3) STALE owner (killed and reaped): taken over by this shell, then released.
    kill "$_live" 2>/dev/null || true
    wait "$_live" 2>/dev/null || true
    _tac_suspend_acquire "$f"
    [[ "$(_tac_suspend_pid "$f")" == "$$" ]]
    _tac_suspend_release "$f"
    [[ ! -e "$f" ]]
}

# ── _tac_suspend_held: the ONE rule readers and acquirers share (v5) ──────────
#
# The defect these pin (measured 2026-10-11): the marker's holder was recorded in a
# companion file, and every reader tested only that the MARKER EXISTED — so a holder
# killed with SIGKILL, whose `trap … EXIT` never ran, kept the CUDA lane down.  The
# marker now carries the pid and liveness decides.  Each case below is a shape that
# must NOT be read as held, except the live-owner one.

@test "suspend held: a MISSING marker is NOT held" {
    # Catches: treating "no marker" as held (which would wedge the lane down with
    # nothing on disk to explain it).
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    local f="$TMPDIR_BATS/held-missing.suspend"
    rm -f "$f"
    ! _tac_suspend_held "$f"
}

@test "suspend held: an EMPTY marker is NOT held (the legacy shape)" {
    # Catches: the LIVE defect — the file on disk today is 0 bytes, and the old
    # existence test read it as held.  An empty marker must let the lane come back.
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    local f="$TMPDIR_BATS/held-empty.suspend"
    : > "$f"
    ! _tac_suspend_held "$f"
}

@test "suspend held: a DEAD owner pid is NOT held" {
    # Catches: the SIGKILL asymmetry — a holder that never ran its EXIT trap.  Its
    # pid is recorded but gone, so the hold must be treated as released.
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    local f="$TMPDIR_BATS/held-dead.suspend"
    local dead
    # A child that exits at once and is reaped: its pid is dead, which is what "a
    # holder that never ran its EXIT trap" leaves behind.  This used to be
    # `sleep 30 & kill $!`, and that is a RACE — measured 2026-11-19, 3 of 6 runs
    # blocked the full 30 s because the child inherited an ignored SIGTERM, so the
    # case cost 30 s whenever the signal was not enough.  No signal, no 30 s.
    ( exit 0 ) &
    dead=$!
    wait "$dead" 2>/dev/null || true
    printf '%s\n' "$dead" > "$f"
    ! _tac_suspend_held "$f"
}

@test "suspend held: a LIVE owner pid IS held" {
    # The control: without it, a predicate that always answered "not held" would
    # pass every case above — and would let the watchdog restart a lane a bench is
    # holding down.
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    local f="$TMPDIR_BATS/held-live.suspend"
    printf '%s\n' "$$" > "$f"
    _tac_suspend_held "$f"
    # ...and it stops being held once that owner is gone (the transition, in place).
    printf '%s\n' "999999" > "$f"
    ! _tac_suspend_held "$f"
}

# ── the SHARED GPU-availability gate (bin/_tac-bin-lib.sh v6) ────────────────
#
# The same GPU gate was hand-rolled inline THREE times in one day and each copy was
# wrong differently (a fall-through on exhaustion; an unsatisfiable "<1500 MiB BEFORE
# suspending our own lane" precondition that polled 5.6 h; a multi-line reading that
# never matched on a multi-GPU box).  These cases drive the ONE reviewed mechanism.
# Each states the wrong outcome it catches; the A/B for cases (a) and (c) runs the
# hand-rolled predecessors against the same assertions.

# _gpu_stubs <busy-rc> [used-mib...] — sandbox BOTH inputs: a stub bin/gpu-busy.sh
# whose EXIT CODE is the foreign-holder contract, and a stub nvidia-smi whose readings
# come from a queue (one per call, the last repeating), so "a foreign holder is here,
# then our lane is suspended" is expressible in one case.
_gpu_stubs() {
    local busy_rc="$1"; shift
    local busy_bool="true"
    (( busy_rc == 0 )) && busy_bool="false"
    GPUBIN="$TMPDIR_BATS/gpubin"
    mkdir -p "$GPUBIN"
    cat > "$GPUBIN/gpu-busy.sh" <<STUB
#!/usr/bin/env bash
printf '{"busy":${busy_bool},"reasons":["stub"]}\n'
exit ${busy_rc}
STUB
    chmod +x "$GPUBIN/gpu-busy.sh"
    local v seq=""
    for v in "$@"; do seq+="$v"$'\n'; done
    export GPU_SEQ_FILE="$TMPDIR_BATS/gpu-seq"
    printf '%s' "$seq" > "$GPU_SEQ_FILE"
    cat > "$GPUBIN/nvidia-smi" <<'STUB'
#!/usr/bin/env bash
# While OUR OWN lane is up (the suspend marker is absent) the card reads the held
# value; the queue is consulted only once the lane has been suspended.  That is what
# makes the deadlock expressible: a gate that demands a free card BEFORE suspending
# can never see the drop.  Unset GPU_SUSPEND_MARKER = always read the queue.
if [[ -n "${GPU_SUSPEND_MARKER:-}" && ! -e "$GPU_SUSPEND_MARKER" ]]; then
    printf '%s\n' "${GPU_HELD_MIB:-3376}"
    exit 0
fi
# One reading per call from the queue; the LAST value repeats once it is exhausted.
_n=$(wc -l < "$GPU_SEQ_FILE")
if (( _n > 1 )); then
    head -1 "$GPU_SEQ_FILE"
    sed -i '1d' "$GPU_SEQ_FILE"
else
    cat "$GPU_SEQ_FILE"
fi
STUB
    chmod +x "$GPUBIN/nvidia-smi"
    export TAC_GPU_BUSY_SH="$GPUBIN/gpu-busy.sh"
    export PATH="$GPUBIN:$PATH"
}

@test "gpu gate: our OWN lane holding the card is NOT a foreign holder (the 5.6h deadlock)" {
    # Catches the UNSATISFIABLE precondition: gpu-busy.sh excludes our own fleet's
    # servers, so a card pinned at our lane's ~3376 MiB must read FREE — the foreign
    # test must PASS and the run must proceed to the suspend, where 3376 -> 120 is
    # satisfiable.  The hand-rolled predecessor waited for <1500 MiB BEFORE suspending
    # and polled 5.6 h having launched nothing.
    #
    # The fixture models the ORDER: the card reads 3376 while our lane is up and 120
    # only once the suspend marker is held, so a threshold-before-suspend gate can
    # never see the drop.
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    _gpu_stubs 0 120
    export GPU_SUSPEND_MARKER="$TMPDIR_BATS/lane.suspend"
    rm -f "$GPU_SUSPEND_MARKER"
    run _tac_gpu_wait_foreign_clear 10 0
    [[ "$status" -eq 0 ]] || { echo "a card held only by OUR lane was treated as foreign"; return 1; }
    _tac_suspend_acquire "$GPU_SUSPEND_MARKER" || { echo "the suspend could not be taken"; return 1; }
    run _tac_gpu_wait_used_below 800 10 1
    [[ "$status" -eq 0 ]] || { echo "the card never freed after our own lane was suspended"; return 1; }
    _tac_suspend_release "$GPU_SUSPEND_MARKER"
}

@test "gpu gate: a FOREIGN holder makes it WAIT, and our lane's VRAM does not satisfy it" {
    # Catches: reading "something is using 3376 MiB" as permission to launch.  With a
    # foreign holder the wait must TIME OUT (non-zero) even though the VRAM reading on
    # its own would have looked like a busy-but-usable card.
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    _gpu_stubs 1 3376 120
    run _tac_gpu_wait_foreign_clear 0 0
    [[ "$status" -ne 0 ]] || { echo "a FOREIGN holder was accepted as free"; return 1; }
}

@test "gpu gate: exhaustion ABORTS non-zero and never falls through" {
    # Catches the fall-through that launched a run onto an occupied card: a card that
    # never frees must return NON-ZERO, so the caller launches nothing.
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    _gpu_stubs 0 3376 3376 3376
    run _tac_gpu_wait_used_below 800 0 0
    [[ "$status" -ne 0 ]] || { echo "an exhausted wait returned success (fall-through)"; return 1; }
}

@test "gpu gate: an unreadable nvidia-smi FAILS CLOSED" {
    # Catches: "cannot tell" reading as "free".  An empty reading must never satisfy
    # the used-below test, because the caller has already suspended our lane.
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    _gpu_stubs 0 ""
    run _tac_gpu_wait_used_below 800 10 1
    [[ "$status" -ne 0 ]] || { echo "an unreadable card was accepted as free"; return 1; }
}

@test "gpu gate: a MULTI-GPU multi-line reading still OPENS (the v4 property)" {
    # Catches the regression that closed the gate forever on a multi-GPU box: the query
    # prints ONE LINE PER CARD, so a bare numeric test never matches.  Two lines under
    # the bound must yield the MOST-used card and open.
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    mkdir -p "$TMPDIR_BATS/multigpu"
    cat > "$TMPDIR_BATS/multigpu/nvidia-smi" <<'STUB'
#!/usr/bin/env bash
printf '100\n50\n'
STUB
    chmod +x "$TMPDIR_BATS/multigpu/nvidia-smi"
    export PATH="$TMPDIR_BATS/multigpu:$PATH"
    run _tac_gpu_used_mib
    [[ "$output" == "100" ]] || { echo "the most-used card was not taken (got '$output')"; return 1; }
    run _tac_gpu_wait_used_below 800 10 1
    [[ "$status" -eq 0 ]] || { echo "a multi-GPU reading never opened the gate"; return 1; }
}

@test "verify-write: a save whose awk matches NO row is REFUSED, not reported as success" {
    # Item 5 (2026-10-12).  A row whose file name carries a BACKSLASH is not matched by the
    # save's `awk -v f=...` (awk expands the escape in a -v assignment), so the rewrite
    # emits the row unchanged and the mv still succeeds.  BEFORE the write-verification
    # this returned 0 — a save that persisted NOTHING and read as success.  It must now
    # fail closed.  The mangling premise, proved once here so the case cannot pass
    # vacuously: printf 'a\b\n' | awk -F'|' -v f='a\b' '{print ($1==f)?"M":"N"}' -> N.
    printf '%s\n' "$LLM_REGISTRY_HEADER" \
        '1|Weird|weird\name.gguf|1.0G|Q4_K_M/q8_0|qwen2|24|4096|6|1024|256|1|1024|llama_server|auto|on|0|no|no|no' \
        > "$LLM_REGISTRY"
    run __llm_autotune_profile_save "1" "native" "4608" "1024" "256" "1" "256" "12.3"
    [[ "$status" -ne 0 ]] || { echo "a save that wrote NOTHING was reported as success"; return 1; }
    # Control: prove the write really did no-op (the case is not green by accident).
    [[ "$(grep '^1|' "$LLM_REGISTRY" | cut -d'|' -f18)" != "12.3" ]] \
        || { echo "premise failed: the write DID land, so this case tested nothing"; return 1; }
}

# ── 3c: the quiet-box write gate (2026-10-13) ────────────────────────────────
# The certification stores a bare tps that reads as certified.  A tps measured on a
# CONTENDED box is indicative, not certified, so 3c makes the run REFUSE to persist
# one by default and permits it only under an explicit --allow-contended, stamped
# meas_state=indicative.  The verdict is a pure function (extracted here, like
# _sampler_args) so the policy matrix is testable without a GPU.

@test "3c: a CONTENDED box refuses to write; --allow-contended stamps indicative" {
    # Catches: the pre-3c behaviour, where a contended box wrote the row anyway and the
    # number read as certified; and a gate that ignores the flag, or refuses a quiet box.
    eval "$(sed -n '/^__autotune_measurement_verdict()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    # Both constructs must exist or this case asserts nothing.
    declare -f __autotune_measurement_verdict >/dev/null
    run __autotune_measurement_verdict "1.77" "16" "0"
    [[ "$output" == "certified" ]] || { echo "a QUIET box (load 1.77/16) must certify (got '$output')"; return 1; }

    run __autotune_measurement_verdict "20.0" "16" "0"
    [[ "$output" == "refuse" ]] || { echo "a CONTENDED box (load 20/16) must REFUSE without the flag (got '$output')"; return 1; }

    run __autotune_measurement_verdict "20.0" "16" "1"
    [[ "$output" == "indicative" ]] || { echo "--allow-contended must record INDICATIVE (got '$output')"; return 1; }

    # An UNREADABLE load is not proven quiet: it fails closed, like the GPU gate.
    run __autotune_measurement_verdict "?" "16" "0"
    [[ "$output" == "refuse" ]] || { echo "an unreadable load must fail closed (got '$output')"; return 1; }

    # ...and --allow-contended still permits the unreadable case, stamped indicative.
    run __autotune_measurement_verdict "?" "16" "1"
    [[ "$output" == "indicative" ]] || { echo "an unreadable load + --allow-contended must be indicative (got '$output')"; return 1; }
}

@test "3c: a >=2x tps collapse is a third way a reading is untrustworthy" {
    # Catches: the pre-v83 behaviour, where the collapse guard only WARNED and the row was
    # written `certified` anyway — which retires it from the plan on a figure the run itself
    # had just called untrustworthy.  Measured 2026-10-17 22:34: grounded-ai re-certified
    # 15.08 -> 3.59 tps, saved certified, and left the plan.
    eval "$(sed -n '/^__autotune_collapse_verdict()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    declare -f __autotune_collapse_verdict >/dev/null

    run __autotune_collapse_verdict "15.08" "3.59"
    [[ "$status" -eq 0 ]] || { echo "a 4.2x drop (15.08 -> 3.59) must count as a collapse"; return 1; }

    # The bound is inclusive: exactly 2x is the criterion's own boundary.
    run __autotune_collapse_verdict "20" "10"
    [[ "$status" -eq 0 ]] || { echo "exactly 2x must count as a collapse (the bound is inclusive)"; return 1; }

    # A normal re-measure drifts a few percent and must NOT demote the row.
    run __autotune_collapse_verdict "15.08" "15.02"
    [[ "$status" -ne 0 ]] || { echo "a 0.4% re-measure must not count as a collapse"; return 1; }

    run __autotune_collapse_verdict "10" "5.01"
    [[ "$status" -ne 0 ]] || { echo "just under 2x must not count as a collapse"; return 1; }

    # The gateway's 1000000 sentinel is not a measurement, so it cannot fabricate one.
    run __autotune_collapse_verdict "1000000" "3.59"
    [[ "$status" -ne 0 ]] || { echo "the 1000000 sentinel must not be compared"; return 1; }

    # No recorded figure (a fresh row) is not a collapse either.
    run __autotune_collapse_verdict "" "3.59"
    [[ "$status" -ne 0 ]] || { echo "an absent recorded tps must not fabricate a collapse"; return 1; }
}


@test "3c: recorded spec-decode tps does not collapse-halt the pre-spec baseline" {
    # Glimmer 2026-12-21: recorded 33.68 was draft-dflash2/5, pre-spec
    # baseline certified 16.27 (previous no-spec 16.50) and the guard halted
    # before the spec sweep. Like-for-like only after a spec winner stands.
    eval "$(sed -n '/^__autotune_collapse_verdict()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^__autotune_recorded_spec_active()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^__autotune_recorded_collapse_applies()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    declare -f __autotune_recorded_collapse_applies >/dev/null

    # Pre-spec: deferred, must not halt.
    run __autotune_recorded_collapse_applies "33.68" "16.27" "draft-dflash2" "5" ""
    [[ "$status" -ne 0 ]] || { echo "spec-recorded vs pre-spec baseline must defer"; return 1; }
    # Spec winner healthy: no collapse.
    run __autotune_recorded_collapse_applies "33.68" "33.10" "draft-dflash2" "5" "5"
    [[ "$status" -ne 0 ]] || { echo "healthy spec winner must not collapse"; return 1; }
    # Genuine spec collapse: still halts.
    run __autotune_recorded_collapse_applies "33.68" "10.00" "draft-dflash2" "5" "5"
    [[ "$status" -eq 0 ]] || { echo "spec winner >=2x below recorded spec must collapse"; return 1; }
    # No spec winner: not like-for-like, certified-outranks keeps the row.
    run __autotune_recorded_collapse_applies "33.68" "16.27" "draft-dflash2" "5" ""
    [[ "$status" -ne 0 ]] || { echo "no spec winner must not halt"; return 1; }
    # Recorded no-spec collapse unchanged.
    run __autotune_recorded_collapse_applies "33.68" "16.27" "" "" ""
    [[ "$status" -eq 0 ]] || { echo "recorded no-spec >=2x drop must still collapse"; return 1; }
    run __autotune_recorded_collapse_applies "33.68" "16.27" "off" "" ""
    [[ "$status" -eq 0 ]] || { echo "recorded off spec must still collapse"; return 1; }
    # Source pins: guard defers and post-sweep verdict exists.
    local src; src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *'recorded-collapse verdict deferred until after'* ]]
    [[ "$src" == *'_RECORDED_COLLAPSE_DEFERRED:-0'* ]]
}

@test "3c: a within-row >=2x drop collapses a FRESH row (registry tps=0)" {
    # Catches the 2026-11-16 incident: the registry baseline is empty for a first-time
    # model, so the collapse guard had nothing to compare and recorded a degraded
    # adapter as a slow model (7.84 -> 2.19 tps mid-row, saved autotuned=slow).
    eval "$(sed -n '/^__autotune_collapse_verdict()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^record_best()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    # record_best snapshots the cert spread (v176), so the helper it calls must be present
    # in the fixture too — extracting only the caller made the case red with 127.
    eval "$(sed -n '/^__autotune_capture_cert_spread()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    declare -f __autotune_collapse_verdict >/dev/null
    declare -f __autotune_capture_cert_spread >/dev/null
    declare -f record_best >/dev/null

    # v228: record_best reads the finished probe's regime.  The helpers are STUBBED here because
    # this case is about the arm (two same-regime probes that halve must collapse); the regime
    # decisions themselves are pinned in tests/test_autotune_pkg.py.  Without them the fixture
    # calls functions it does not have and fails 127 — the stale-fixture trap.
    __autotune_clock_low_pct() { printf '86\n'; }
    __autotune_probe_regime() { printf 'boosted\n'; }

    MIN_TPS=10
    BEST_TPS=0; BEST_COMBO=""; BEST_CTX=0; ANY_OK=false
    P2_TPS=0; P2_CTX=0; P2_B=""; P2_U=""
    _ROW_BEST_QUICK_TPS=0; _meas_collapse=0
    TAC_HOST_PROFILE_SHARED_MEMORY=1

    record_best 4096 7.84 1024 256
    [[ "$_meas_collapse" -eq 0 ]] || { echo "the first probe is the baseline, not a collapse"; return 1; }

    record_best 4096 2.19 1024 256
    [[ "$_meas_collapse" -eq 1 ]] || { echo "7.84 -> 2.19 is a 3.6x within-row drop and must collapse"; return 1; }

    # CONTROL: on a discrete card the ngl ladder probes partial offload on purpose, so
    # the same drop is not evidence of degradation and must not collapse.
    BEST_TPS=0; BEST_COMBO=""; BEST_CTX=0
    _ROW_BEST_QUICK_TPS=0; _meas_collapse=0
    TAC_HOST_PROFILE_SHARED_MEMORY=0
    record_best 4096 7.84 1024 256
    record_best 4096 2.19 1024 256
    [[ "$_meas_collapse" -eq 0 ]] || { echo "a discrete-card ngl drop must not be read as a collapse"; return 1; }
}

@test "3c: a transient mid-sweep dip that recovers by certification does not abort the row" {
    # Catches the 2026-11-21 row 8 false-positive exit 3: a mid-sweep thermal dip (8.10 -> 3.94)
    # set _meas_collapse=1 and never cleared it when certification recovered to 8.05 vs 8.38 peak.
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *'transient mid-sweep tps dip recovered by certification'* ]]

    eval "$(sed -n '/^__autotune_collapse_verdict()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^__autotune_row_quick_collapsed()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    declare -f __autotune_collapse_verdict >/dev/null
    declare -f __autotune_row_quick_collapsed >/dev/null

    # THE SIMULATION MIRRORS THE GUARD'S OWN TERMS (f74b4d15, 2026-12-12).  It used to call
    # `__autotune_collapse_verdict` for the ROW comparison, which is the term that fix
    # replaced: on a discrete card a cold quick probe against a filled certification is
    # expected, so the comparison is asked through `__autotune_row_quick_collapsed`, which
    # declines it there.  The flag is set explicitly, so this case reads the same on the
    # shared-memory ASUS and the discrete Dell.
    #
    # Simulate row 8: transient dip set _meas_collapse=1, peak was 8.38, certified recovered to 8.05.
    TAC_HOST_PROFILE_SHARED_MEMORY=1
    _meas_collapse=1
    _ROW_BEST_QUICK_TPS="8.38"
    _tps="7.82"
    BEST_TPS="8.05"
    if [[ "${_meas_collapse:-0}" == "1" ]] \
        && ! __autotune_row_quick_collapsed "${_ROW_BEST_QUICK_TPS:-0}" "${BEST_TPS:-0}" \
        && ! __autotune_collapse_verdict "${_tps:-}" "${BEST_TPS:-0}"; then
        _meas_collapse=0
    fi
    [[ "$_meas_collapse" -eq 0 ]] || { echo "recovered certification (8.05 vs 8.38) must clear _meas_collapse"; return 1; }

    # CONTROL: if certification itself is collapsed (2.19 vs 8.38), _meas_collapse must stay 1.
    _meas_collapse=1
    BEST_TPS="2.19"
    if [[ "${_meas_collapse:-0}" == "1" ]] \
        && ! __autotune_row_quick_collapsed "${_ROW_BEST_QUICK_TPS:-0}" "${BEST_TPS:-0}" \
        && ! __autotune_collapse_verdict "${_tps:-}" "${BEST_TPS:-0}"; then
        _meas_collapse=0
    fi
    [[ "$_meas_collapse" -eq 1 ]] || { echo "truly collapsed certification (2.19 vs 8.38) must keep _meas_collapse=1"; return 1; }

    # DISCRETE CARD (the reason f74b4d15 exists): a cold 34.46 tps probe against a 10.93 tps
    # certification is NOT a collapse there — the ngl ladder probes partial offload, which is
    # legitimately slower — so the row comparison is declined and the flag is cleared.  This
    # measurement (2026-12-12 14:23, row 3, SM 1837 MHz) was discarded by the old term.
    TAC_HOST_PROFILE_SHARED_MEMORY=0
    _meas_collapse=1
    _ROW_BEST_QUICK_TPS="34.46"
    _tps="10.93"
    BEST_TPS="10.93"
    if [[ "${_meas_collapse:-0}" == "1" ]] \
        && ! __autotune_row_quick_collapsed "${_ROW_BEST_QUICK_TPS:-0}" "${BEST_TPS:-0}" \
        && ! __autotune_collapse_verdict "${_tps:-}" "${BEST_TPS:-0}"; then
        _meas_collapse=0
    fi
    [[ "$_meas_collapse" -eq 0 ]] \
        || { echo "on a discrete card the cold-probe comparison is declined, not a collapse"; return 1; }
}

@test "3c: thread baseline lifts legacy rows below LLAMA_CPU_THREADS_BASE" {
    # Catches legacy rows (threads=6) staying stuck at 6 on the 10-P-core RTX Spark profile.
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *'LLAMA_CPU_THREADS_BASE'* ]]
    [[ "$src" == *'_thr_init="$LLAMA_CPU_THREADS_BASE"'* ]]
}

@test "3c: the clock terms pass a steady loaded card and demote a trending or clamped one" {
    # v151.  Row 8's mid-sweep 8.10 -> 3.94 dip was an honest reading of a MOVING clock, and
    # neither the position term nor the SW-thermal bit saw it (the bit was clear at 8.05).  A
    # second term reads the LEVEL, because the Modern Standby clamp is perfectly steady and
    # would pass a trend-only gate at a third of the throughput (2026-11-04 rows A3 vs A3R).
    # Drift compares half-window MEDIANS: oscillation under a power limit is normal and a
    # max-min spread would demote every healthy laptop run.
    eval "$(sed -n '/^__autotune_clock_state()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^__autotune_clock_verdict()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    declare -f __autotune_clock_state >/dev/null
    declare -f __autotune_clock_verdict >/dev/null

    AUTOTUNE_PLATEAU_SAMPLES=6
    AUTOTUNE_PLATEAU_INTERVAL_S=0
    AUTOTUNE_PLATEAU_TOL_PCT=10
    AUTOTUNE_CLOCK_FLOOR_PCT=60

    local stub="$BATS_TEST_TMPDIR/smi"
    cat > "$stub" <<'EOF'
#!/usr/bin/env bash
printf '2400, 3003\n'
EOF
    chmod +x "$stub"
    run __autotune_clock_state "$stub"
    [[ "$status" -eq 0 ]] || { echo "a steady loaded card must be readable (rc=$status out=$output)"; return 1; }
    [[ "$output" == "0,79" ]] || { echo "steady 2400 of 3003 must read drift 0 / level 79, got $output"; return 1; }
    [[ "$(__autotune_clock_verdict 0 79)" == "ok" ]] || { echo "0/79 must certify"; return 1; }

    # THE OBSERVED CLAMP, as it actually reads on this box: steady at 656 of 3003 (level 21).
    # A trend-only term passes this; the level term is what stops it.
    cat > "$stub" <<'EOF'
#!/usr/bin/env bash
printf '656, 3003\n'
EOF
    chmod +x "$stub"
    run __autotune_clock_state "$stub"
    [[ "$output" == "0,21" ]] || { echo "a clamped 656 of 3003 must read 0,21, got $output"; return 1; }
    [[ "$(__autotune_clock_verdict 0 21)" == "floor" ]] || { echo "level 21 must be demoted as floor"; return 1; }

    # A monotonic ramp from the clamp upward: halves 900 vs 1500 MHz = 40% drift, level median
    # 1200/3003 = 39%.  BOTH terms fire, and `floor` outranks `trend` — the clamp is the better
    # explanation of a row at a third of its clock than "the clock moved".
    cat > "$stub" <<'EOF'
#!/usr/bin/env bash
n=$(cat "$SEQ_N" 2>/dev/null || echo 0); n=$((n+1)); echo "$n" > "$SEQ_N"
clk=$(sed -n "${n}p" "$SEQ_FILE")
printf '%s, 3003\n' "$clk"
EOF
    chmod +x "$stub"
    export SEQ_N="$BATS_TEST_TMPDIR/n" SEQ_FILE="$BATS_TEST_TMPDIR/seq"
    printf '700\n900\n1100\n1300\n1500\n1700\n' > "$SEQ_FILE"
    run __autotune_clock_state "$stub"
    [[ "$status" -eq 0 ]] || { echo "a readable ramp must return 0 (rc=$status out=$output)"; return 1; }
    [[ "$output" == "40,39" ]] || { echo "the ramp must read drift 40 / level 39, got $output"; return 1; }
    [[ "$(__autotune_clock_verdict 40 39)" == "floor" ]] || { echo "level 39 must outrank the trend as floor"; return 1; }

    # The row-8 shape: a card LOSING clock to heat while still well above the floor
    # (2700 -> 2200, halves 2650 vs 2300 = 13%, level 2500/3003 = 83%).
    printf '2700\n2650\n2600\n2400\n2300\n2200\n' > "$SEQ_FILE"
    : > "$SEQ_N"
    run __autotune_clock_state "$stub"
    [[ "$output" == "13,83" ]] || { echo "a 2700->2200 ramp must read 13,83, got $output"; return 1; }
    [[ "$(__autotune_clock_verdict 13 83)" == "trend" ]] || { echo "drift 13 at level 83 must be a trend"; return 1; }

    # Oscillation around a plateau is NOT a trend (2300/2500/2400 in both halves).
    printf '2300\n2500\n2400\n2400\n2500\n2300\n' > "$SEQ_FILE"
    : > "$SEQ_N"
    run __autotune_clock_state "$stub"
    [[ "$output" == "0,79" ]] || { echo "oscillation around a plateau must read 0,79, got $output"; return 1; }

    # The bounds are INCLUSIVE: exactly 10% drift and exactly 60% level both certify, so a
    # boundary value cannot demote a row on rounding.
    [[ "$(__autotune_clock_verdict 10 60)" == "ok" ]] || { echo "the bounds must be inclusive"; return 1; }
    [[ "$(__autotune_clock_verdict 11 60)" == "trend" ]]
    [[ "$(__autotune_clock_verdict 0 59)" == "floor" ]]
    [[ "$(__autotune_clock_verdict '' 79)" == "unknown" ]]

    # A driver that does not expose the clocks is a DIFFERENT fact from a moving or clamped one.
    cat > "$stub" <<'EOF'
#!/usr/bin/env bash
printf '[N/A], [N/A]\n'
EOF
    chmod +x "$stub"
    run __autotune_clock_state "$stub"
    [[ "$status" -eq 2 ]] || { echo "an unreadable clock must return 2, not demote (rc=$status)"; return 1; }

    # WIRING: both terms run at certification.  A TRENDING clock demotes the row to
    # indicative; a CLAMPED one refuses it outright (v187, see the case below).
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    # The SMI path is RESOLVED (TAC_SMI_BIN, the suite's own stub seam), so the literal
    # `… nvidia-smi` the v151 case asserted no longer exists; the wiring is the same call.
    [[ "$src" == *'__autotune_clock_state "${TAC_SMI_BIN:-nvidia-smi}"'* ]]
    [[ "$src" == *'was not at a steady clock'* ]]
    [[ "$src" == *'VOID: card clamped at'* ]]
}

@test "3d: a CLAMPED card is refused as VOID, not stamped indicative and saved" {
    # Criterion: Wayne's 2026-12-02 ruling ("there is absolutely no point running bench when
    # the pc is clamped") as implemented for `model bench` in 11e (__bench_clock_note writes
    # VOID).  Autotune only stamped meas_state=indicative and SAVED the figure, which is how
    # the autotune-1 run of 2026-12-08 persisted 20.54 tps at 27% of max clock beside the real
    # 50.32 — a clamp measures the HOST's power state, so any tps derived from it is a lie.
    #
    # WHAT THIS CASE CATCHES: the floor arm regressing to a demotion, the refusal losing its
    # classification, and the refusal being placed AFTER the profile save (a gate that fires
    # too late to stop the write).  The floor arm is inline top-level code, so this is a
    # SOURCE assertion — it pins the form of the fix, not a run; the label is exercised for
    # real below, because that one is a function.
    local src floor_line save_line
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *'_PREFLIGHT_STAGE="clock"'* ]] \
        || { echo "the clamp refusal must not be filed as a preflight refusal"; return 1; }
    [[ "$src" == *'_preflight_refuse card_clamped 1'* ]] \
        || { echo "a clamped row must be refused with the card_clamped classification"; return 1; }
    if grep -qF 'floor — stamping this row INDICATIVE' "$REPO_ROOT/scripts/autotune-model.sh"; then
        echo "the floor arm must not demote-and-save any more"; return 1
    fi

    # ORDER: the refusal must precede the save, or the row is written anyway.
    floor_line=$(grep -nF '_preflight_refuse card_clamped 1' "$REPO_ROOT/scripts/autotune-model.sh" \
        | head -1 | cut -d: -f1)
    save_line=$(grep -nF '__llm_autotune_profile_save "$MODEL_FILE"' \
        "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    [[ -n "$floor_line" && -n "$save_line" && "$floor_line" -lt "$save_line" ]] \
        || { echo "the clamp refusal must run before the profile save (clamp=$floor_line save=$save_line)"; return 1; }

    # BEHAVIOURAL: the classification renders the reason an operator reads, naming the lift.
    run bash -c '
        set -u
        '"$(sed -n '/^__autotune_failure_label() {/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"'
        __autotune_failure_label card_clamped'
    [ "$status" -eq 0 ]
    [[ "$output" == *"CLAMPED"* ]]
    [[ "$output" == *"60% clock floor"* ]]
    [[ "$output" == *"standby-keeper"* ]]
    [[ "$output" != *"unclassified"* ]]
}

@test "3e: a clamped row WAITS and re-measures once before refusing (v188)" {
    # Criterion: `model bench` waits a bounded budget for the host to lift a clamp and retries
    # the row (11e __bench_clock_note).  v187 brought the refusal to autotune but not the wait;
    # Wayne ordered parity.  Three things must hold: the wait is bounded and disableable, the
    # cycle budget is consulted, and a lift RE-MEASURES rather than merely waiting.
    #
    # ORDER is the part that makes it sound.  The position verdict must sit BELOW the clamp
    # gate: judged earlier it describes the measurement the wait just discarded — the same
    # shape that let a clamped p2 read as model instability and stamped a good row indicative.
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *'AUTOTUNE_CLAMP_WAIT_SECONDS="${AUTOTUNE_CLAMP_WAIT_SECONDS:-300}"'* ]] \
        || { echo "the wait must default to 300 s and be overridable"; return 1; }
    [[ "$src" == *'(( _clamp_wait > 0 ))'* ]] \
        || { echo "AUTOTUNE_CLAMP_WAIT_SECONDS=0 must disable the wait"; return 1; }
    [[ "$src" == *'sleep "$_clamp_wait"'* ]]
    [[ "$src" == *'_BENCH_WARM_LABEL="drift-p2-lift"'* ]] \
        || { echo "the lift must RE-MEASURE the position, not only wait"; return 1; }
    [[ "$src" == *'__autotune_window_clock_state'* ]] \
        || { echo "the retry must re-read the loaded window, not a bare clock"; return 1; }

    # v189: the re-measure must RECOMPUTE _meas_drift_pct from the new p2 — v188 reassigned
    # _meas_pos2 but left drift holding the clamped measurement's figure, so the reordered
    # verdict still scored the discarded measurement.  Pin the assignment between the
    # re-measure and the clock re-read.
    local lift_seg
    lift_seg=$(sed -n '/_BENCH_WARM_LABEL="drift-p2-lift"/,/__autotune_window_clock_state/p' \
        "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$lift_seg" == *'_meas_drift_pct=$(__autotune_position_drift'* ]] \
        || { echo "the lift re-measure must recompute _meas_drift_pct, not reuse the clamped one"; return 1; }

    local gate_line drift_line
    gate_line=$(grep -nF 'VOID: card clamped at' "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    drift_line=$(grep -nF 'if (( _pos2_skipped == 1 )); then' "$REPO_ROOT/scripts/autotune-model.sh" \
        | head -1 | cut -d: -f1)
    [[ -n "$gate_line" && -n "$drift_line" && "$gate_line" -lt "$drift_line" ]] \
        || { echo "the drift verdict must follow the clamp gate (gate=$gate_line drift=$drift_line)"; return 1; }
}

@test "3c: a collapsed row exits 3 BEFORE the profile save" {
    # Catches the shape that let the 2026-11-16 rows be written: the guard warned and
    # the row was saved anyway.  The exit must sit between the guard and the save, and
    # it must be 3 — the adapter backstop the bench turns into a wsl-restart.sh call.
    local src joined guard_line save_line
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    # The condition is wrapped across lines, so match a copy whose continuations are
    # joined: that pins the RULE (which signals reach the guard), not the line's shape.
    joined=$(sed -e ':a' -e '/\\$/{N;s/\\\n//;ba' -e '}' "$REPO_ROOT/scripts/autotune-model.sh" \
        | tr -s '[:space:]' ' ')
    # THREE SIGNALS REACH THE GUARD (f74b4d15, 2026-12-12): the sticky flag, the row's OWN
    # quick-vs-certified comparison, and the registry comparison.  The middle term replaced
    # a bare `__autotune_collapse_verdict "${_ROW_BEST_QUICK_TPS:-0}" "${BEST_TPS:-0}"`
    # because pitting a cold quick probe against a filled certification is EXPECTED on a
    # discrete card, not a collapse — it discarded row 3's best certifying figure (10.93
    # tps at SM 1837 MHz, against a 34.46 tps cold probe).  Suite 08 is nightly-only, so
    # this case went red when the guard changed and no push CI saw it: pin the three.
    [[ "$joined" == *'[[ "${_meas_collapse:-0}" == "1" ]] || __autotune_row_quick_collapsed'* ]] \
        || { echo "the sticky collapse flag must still reach the guard"; return 1; }
    # v263: registry term goes through recorded-collapse-applies so a
    # spec-recorded figure defers until after the sweep (like-for-like).
    [[ "$joined" == *'|| __autotune_recorded_collapse_applies "${_tps:-}" "${BEST_TPS:-0}"'* ]] \
        || { echo "the REGISTRY comparison must still reach the guard"; return 1; }
    [[ "$src" == *'NOT SAVING this row'* ]]
    # THE GUARD IS THE ECHO, NOT THE FIRST MENTION OF IT (2026-12-12): the phrase also
    # appears in `__autotune_row_quick_collapsed`'s docstring, so `head -1` anchored the
    # line number to a COMMENT ~3000 lines above the branch and the window below it held no
    # `exit 3`.  The emitted text names the rule; the comment only describes it.
    guard_line=$(grep -nF 'NOT SAVING this row: a collapsed measurement' \
        "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    save_line=$(grep -nF '__llm_autotune_profile_save "$MODEL_FILE"' "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    [[ -n "$guard_line" && -n "$save_line" && "$guard_line" -lt "$save_line" ]] \
        || { echo "the collapse guard must run before the profile save (guard=$guard_line save=$save_line)"; return 1; }
    # The guard's own block is echo, the baseline choice, the _COLLAPSE_DETAIL assignment, a
    # comment, `exit 3`.  The headroom is ELEVEN because v229 made the detail name the baseline
    # that fired (an if/else, so the printed pair can be checked against the rule it cites);
    # it still stops well short of the next branch.
    sed -n "${guard_line},$((guard_line + 11))p" "$REPO_ROOT/scripts/autotune-model.sh" | grep -qF 'exit 3' \
        || { echo "the collapse guard must exit 3, the adapter backstop"; return 1; }
}

@test "3c: the certification parses --allow-contended and refuses BEFORE the save" {
    # Catches the helper-only blind spot: the verdict function existing while the CALL
    # SITE ignores it.  The gate must sit between the load/cores read and the profile
    # save, and the flag must be parsed — a green unit test on the helper proves neither.
    local src joined
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    # The call site is WRAPPED across lines and has since grown a fourth argument, so match a
    # copy whose continuations are joined and whose whitespace is squeezed: that pins the RULE
    # (which variables reach the verdict), not the line's shape.  It still fails if the call is
    # removed, if the load/cores arguments change, or if the flag stops being passed.
    joined=$(sed -e ':a' -e '/\\$/{N;s/\\\n//;ba' -e '}' "$REPO_ROOT/scripts/autotune-model.sh" \
        | tr -s '[:space:]' ' ')
    [[ "$src" == *'--allow-contended) ALLOW_CONTENDED=1'* ]]
    [[ "$joined" == *'__autotune_measurement_verdict "$_row_load" "$_row_cores" "${ALLOW_CONTENDED:-0}"'* ]]

    local refuse_line save_line
    refuse_line=$(grep -nF 'REFUSING to write' "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    save_line=$(grep -nF '__llm_autotune_profile_save "$MODEL_FILE"' "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    # Both must exist, or this ordering assert is vacuous.
    [[ -n "$refuse_line" ]]
    [[ -n "$save_line" ]]
    (( refuse_line < save_line )) || { echo "the refusal must precede the save (refuse=$refuse_line save=$save_line)"; return 1; }
}

# ── 1a: the position term (2026-10-13) ───────────────────────────────────────
# The winner is a median of 5 samples taken at ONE point in the run, and this box
# drifts with POSITION (45-65% cold-decode drift across the cache-ram probe's own
# positions against ~13% run-to-run spread).  1a re-measures the SAME config at a
# second position and records the drift, stamped indicative above the probe's own
# 25% DRIFT_WARN_PCT bound.

@test "1a: the position-drift formula is the probe's own (max-min)/max" {
    # Catches: a drift DEFINED differently from the probe's, so a figure here and a
    # figure there would not mean the same thing.  The probe computes (max-min)/max*100
    # (scripts/cache-ram-probe.sh:512) against its 25% bound.
    eval "$(sed -n '/^__autotune_position_drift()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    declare -f __autotune_position_drift >/dev/null

    run __autotune_position_drift 22.66 23.77
    [[ "$output" == "4.67" ]] || { echo "22.66 vs 23.77 must drift 4.67% (got '$output')"; return 1; }
    # Order-independent: the same pair read the other way must give the same figure.
    run __autotune_position_drift 23.77 22.66
    [[ "$output" == "4.67" ]] || { echo "the drift must not depend on position ORDER (got '$output')"; return 1; }
    # (max-min)/max: 10 vs 20 over the max 20 = 50%.
    run __autotune_position_drift 10 20
    [[ "$output" == "50.00" ]] || { echo "10 vs 20 must drift 50.00% (got '$output')"; return 1; }
    # A non-positive or unreadable figure yields NO drift, never a fabricated one.
    run __autotune_position_drift 0 20
    [[ -z "$output" ]] || { echo "a zero first position must yield no drift (got '$output')"; return 1; }
    run __autotune_position_drift "" 20
    [[ -z "$output" ]] || { echo "an absent first position must yield no drift (got '$output')"; return 1; }
    run __autotune_position_drift "?" 23
    [[ -z "$output" ]] || { echo "a non-numeric figure must yield no drift (got '$output')"; return 1; }
}

@test "1a: each drift position waits for the decode to reach the card (bus, not SM)" {
    # Catches: a position taken before the decode is actually running on the card.  Measured
    # 2026-12-01 — Calme p1 26.30 against p2 44.48 (40.87% drift) — and 2026-12-13, where a
    # 60% SM floor expired on 9 of 13 rows while memory read 5501/5501 (100%), util.gpu 94%,
    # util.mem 62%: the workload is bandwidth-bound, so the SM never boosts and the SM floor
    # was measuring the wrong axis.  Readiness is now utilization.memory.
    local dir="$BATS_TEST_TMPDIR/warm" bin="$BATS_TEST_TMPDIR/warm/bin"
    mkdir -p "$bin"
    cat > "$bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
n=0; [[ -f "$WARM_COUNT" ]] && n=$(cat "$WARM_COUNT")
n=$((n + 1)); printf '%s\n' "$n" > "$WARM_COUNT"
if [[ "${WARM_UNREADABLE:-0}" == 1 ]]; then echo "N/A, N/A"; exit 0; fi
# SM, SM-max, gpu util, MEMORY util.  The SM stays at 21% on purpose — that is the measured
# shape on this card — while the first read is idle (bus 5%) and every later read shows the
# bus carrying the work (70%).
if (( n == 1 )); then echo "650, 3003, 0, 5"; else echo "650, 3003, 30, 70"; fi
EOS
    cat > "$bin/curl" <<'EOS'
#!/usr/bin/env bash
printf 'warm\n' >> "$WARM_CURL"
exit 0
EOS
    chmod +x "$bin/nvidia-smi" "$bin/curl"
    # The warm-up is four functions since v212 (sampler, fold, expiry reporter, card), so the
    # case extracts all four — a single-function extraction would leave the subshell calling an
    # undefined helper and the red would look like a behaviour change.
    eval "$(for _f in __autotune_warm_sampler __autotune_warm_fold __autotune_warm_expired \
                       __autotune_warm_expired_clock __autotune_warm_signal \
                       __autotune_warm_card; do
                sed -n "/^${_f}()/,/^}/p" "$REPO_ROOT/scripts/autotune-model.sh"
            done)"
    declare -f __autotune_warm_card >/dev/null

    # An idle first read must be followed by a warm-up request and a second read whose BUS
    # shows the decode running — with the SM still far below any clock floor.
    run env PATH="$bin:$PATH" WARM_COUNT="$dir/count" WARM_CURL="$dir/curl" \
        LLM_AUTOTUNE_WARM_FLOOR_PCT=80 LLM_AUTOTUNE_WARM_MEM_UTIL_PCT=50 \
        LLM_AUTOTUNE_WARM_MAX_SECONDS=10 \
        bash -c "$(declare -f __autotune_warm_sampler __autotune_warm_fold __autotune_warm_expired __autotune_warm_expired_clock __autotune_warm_signal __autotune_warm_card); __autotune_warm_card p1"
    [ "$status" -eq 0 ]
    [[ "$output" == *"memory bus 70% busy"* ]] || { echo "must report the bus level it reached (got '$output')"; return 1; }
    [[ "$output" == *"SM under the floor: bandwidth-bound, so the bus is the signal"* ]] \
        || { echo "must say the SM was below the clock floor while the bus was busy (got '$output')"; return 1; }
    [ "$(wc -l < "$dir/curl")" -eq 1 ] || { echo "must send one warm-up request before the second read"; return 1; }

    # A decode that never reaches the bus is reported as such, and the helper answers 1.  The
    # sentence is a WARM-UP note, not a verdict on the position: v172 stopped claiming the
    # position "was measured below the clock floor" before it was measured.
    rm -f "$dir/count" "$dir/curl"
    cat > "$bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
echo "650, 3003, 2, 5"
EOS
    chmod +x "$bin/nvidia-smi"
    run env PATH="$bin:$PATH" WARM_COUNT="$dir/count" WARM_CURL="$dir/curl" \
        LLM_AUTOTUNE_WARM_FLOOR_PCT=80 LLM_AUTOTUNE_WARM_MEM_UTIL_PCT=50 \
        LLM_AUTOTUNE_WARM_MAX_SECONDS=0 \
        bash -c "$(declare -f __autotune_warm_sampler __autotune_warm_fold __autotune_warm_expired __autotune_warm_expired_clock __autotune_warm_signal __autotune_warm_card); __autotune_warm_card p2"
    [ "$status" -eq 1 ]
    [[ "$output" == *"warm-up p2: decoder never reached"* || "$output" == *"the decode did not reach 50% memory-bus utilisation"* ]] \
        || { echo "a bus that is never reached must be named (got '$output')"; return 1; }
    [[ "$output" != *"was measured below the clock floor"* ]] || { echo "the warm-up must not pre-empt the in-window verdict (got '$output')"; return 1; }

    # An unreadable clock must not block the measurement (a box that cannot report clocks is not
    # made worse), and must say so rather than silently sampling a cold card.
    rm -f "$dir/count"
    cat > "$bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
n=0; [[ -f "$WARM_COUNT" ]] && n=$(cat "$WARM_COUNT")
n=$((n + 1)); printf '%s\n' "$n" > "$WARM_COUNT"
if [[ "${WARM_UNREADABLE:-0}" == 1 ]]; then echo "N/A, N/A"; exit 0; fi
if (( n == 1 )); then echo "650, 3003, 0, 5"; else echo "650, 3003, 30, 70"; fi
EOS
    chmod +x "$bin/nvidia-smi"
    run env PATH="$bin:$PATH" WARM_COUNT="$dir/count" WARM_CURL="$dir/curl" WARM_UNREADABLE=1 \
        bash -c "$(declare -f __autotune_warm_sampler __autotune_warm_fold __autotune_warm_expired __autotune_warm_expired_clock __autotune_warm_signal __autotune_warm_card); __autotune_warm_card p1"
    [ "$status" -eq 0 ]
    [[ "$output" == *"clocks unreadable"* ]] || { echo "an unreadable clock must be named (got '$output')"; return 1; }

    # A card that is BUSY ONLY WHILE THE DECODE RUNS.  This is the shape measured on
    # 2026-12-12: the decode runs, the response returns, and a dedicated card is back at idle
    # by the time a post-hoc sample is taken.  The stub reports the busy level only while the
    # request is in flight, so a single post-request read answers 780/2100 with bus 5% and
    # returns 1; the concurrent sampler sees the peak.
    rm -f "$dir/count" "$dir/curl" "$dir/inflight"
    cat > "$bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
if [[ -f "$WARM_INFLIGHT" ]]; then echo "1900, 2100, 97, 80"; else echo "780, 2100, 0, 5"; fi
EOS
    cat > "$bin/curl" <<'EOS'
#!/usr/bin/env bash
touch "$WARM_INFLIGHT"
sleep 1
rm -f "$WARM_INFLIGHT"
printf 'warm\n' >> "$WARM_CURL"
exit 0
EOS
    chmod +x "$bin/nvidia-smi" "$bin/curl"
    run env PATH="$bin:$PATH" WARM_CURL="$dir/curl" WARM_INFLIGHT="$dir/inflight" \
        LLM_AUTOTUNE_WARM_FLOOR_PCT=60 LLM_AUTOTUNE_WARM_MEM_UTIL_PCT=50 \
        LLM_AUTOTUNE_WARM_MAX_SECONDS=10 \
        bash -c "$(declare -f __autotune_warm_sampler __autotune_warm_fold __autotune_warm_expired __autotune_warm_expired_clock __autotune_warm_signal __autotune_warm_card); __autotune_warm_card p1"
    [ "$status" -eq 0 ] || { echo "a decode that reaches the bus must pass (got '$output')"; return 1; }
    [[ "$output" == *"memory bus 80% busy"* ]] || { echo "the bus peak found during the decode must be reported (got '$output')"; return 1; }
    [ "$(wc -l < "$dir/curl")" -eq 1 ] || { echo "one request is enough once the bus clears the floor"; return 1; }
}

@test "1a: the certification measures a SECOND position and stamps indicative above 25%" {
    # Catches the helper-only blind spot plus both halves of the policy: the verdict that
    # the write branch really RE-MEASURES the winner config (a second bench_ctx, AFTER the
    # refusal gate), that the drift reaches meas_drift_pct (save arg 29), and that exceeding
    # the bound stamps meas_state=indicative.  A test on the helper alone proves none of it.
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *'AUTOTUNE_DRIFT_WARN_PCT=25'* ]]
    [[ "$src" == *'_meas_pos2=$(bench_ctx "$BEST_CTX" "$BEST_B" "$BEST_U" 5'* ]]
    [[ "$src" == *'_meas_drift_pct=$(__autotune_position_drift "${BEST_TPS:-0}" "$_meas_pos2")'* ]]
    # the figure reaches the save as meas_drift_pct — the FOURTH optional (arg 29), and
    # meas_n/meas_spread_pct are the REAL survivor count and spread, read from the side file
    # bench_once_multi writes (a global would die inside the caller's $( ) subshell).
    [[ "$src" == *'"$_row_load" "$_meas_n" "$_meas_spread" "$_meas_drift_pct" "$_meas_state"'* ]]
    grep -qF '> "/tmp/at-samples-$$"' "$REPO_ROOT/scripts/autotune-model.sh"
    # ...and exceeding the bound stamps the row indicative, as contention does
    [[ "$src" == *'awk -v d="$_meas_drift_pct" -v w="$AUTOTUNE_DRIFT_WARN_PCT"'* ]]
    [[ "$src" == *'_meas_state="indicative"'* ]]
    # A REFUSED row must not spend the second bench: the refusal precedes it.
    local refuse_line pos2_line
    refuse_line=$(grep -nF 'REFUSING to write' "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    pos2_line=$(grep -nF '_meas_pos2=$(bench_ctx' "$REPO_ROOT/scripts/autotune-model.sh" | head -1 | cut -d: -f1)
    [[ -n "$refuse_line" ]]
    [[ -n "$pos2_line" ]]
    (( refuse_line < pos2_line )) || { echo "the second bench must follow the refusal (refuse=$refuse_line pos2=$pos2_line)"; return 1; }

    # v85: the VRAM baseline is READ, not defaulted.  It used to fall back to 4096/3965, so an
    # unreadable card produced a 131 MiB "gap", passed the 800 MiB bound and every later number
    # derived from a figure the card never reported.  The gate must refuse a non-numeric read.
    grep -qF 'cannot read VRAM' "$REPO_ROOT/scripts/autotune-model.sh"
    grep -qF '"$VRAM_TOTAL" =~ ^[0-9]+$' "$REPO_ROOT/scripts/autotune-model.sh"
    ! grep -qF 'VRAM_TOTAL:-4096' "$REPO_ROOT/scripts/autotune-model.sh"
    ! grep -qF 'FREE_VRAM:-3965' "$REPO_ROOT/scripts/autotune-model.sh"
    # v85: an unmeasurable second position DEMOTES the row instead of warning and certifying.
    local p2_block
    p2_block=$(sed -n '/produced no figure/,/elif awk -v d=/p' "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$p2_block" == *'_meas_state="indicative"'* ]] || { echo "an absent p2 must stamp indicative (block: $p2_block)"; return 1; }
    # v85: a thermally throttled card (SW Thermal Slowdown bit 0x20) is demoted, not saved as a
    # comparable number; the check is skipped under selftest so cases stay independent of the GPU.
    grep -qF 'SW Thermal Slowdown is ACTIVE at certification' "$REPO_ROOT/scripts/autotune-model.sh"
    grep -qF '_throttle & 0x20' "$REPO_ROOT/scripts/autotune-model.sh"
    # v85 batch: a degraded load halts, and the row runs the engine from THIS tree.
    grep -qF 'TAC_LOAD_DEGRADED' "$REPO_ROOT/scripts/run-autotune-batch.sh"
    grep -qF '$_SELF_DIR/autotune-model.sh' "$REPO_ROOT/scripts/run-autotune-batch.sh"
    # v85 runner: a missing profile/command is a usage error, not an executed path.
    grep -qF 'missing <profile_path> <command...>' "$REPO_ROOT/bin/bench-timeout-runner.sh"
}

# ═══════════════════════════════════════════════════════════════════════════════
# DEF-024 — a failed autotune must SAY WHY, and must not call every failure
# "unsupported" or every non-zero return "no working config".
#
# Measured 2026-11-02 (UAT run 2026-11-02_v6): `model bench` reported
#
#   Autotune failed for model #2 (no working config) — skipping benchmark
#
# for a run that had actually REFUSED before launching anything ("VRAM baseline
# not cleared — 27626 MiB still held"), and the autotuner's own final line said
# "failed: unsupported model" whatever the launch had said, with the server log
# already deleted.  Four things are pinned below:
#   1. the classifier reads the LOG and distinguishes OOM / unsupported / launch;
#   2. the failing launch's stderr tail reaches the operator;
#   3. only a DURABLE (unsupported-architecture) verdict marks the registry row;
#   4. the CONTROL arm: a succeeding configuration still certifies, prints no
#      failure block, and marks nothing — a guard that classifies everything as
#      failed would pass 1-3 and fail here.
# ═══════════════════════════════════════════════════════════════════════════════

@test "def-024: the classifier reads the launch's own words (pure, no GPU)" {
    eval "$(sed -n '/^__autotune_classify_failure()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^__autotune_failure_label()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^_bench_log_tail()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    local log="$BATS_TEST_TMPDIR/log"

    printf 'ggml_backend_cuda_buffer_type_alloc_buffer: allocating 61440.00 MiB: cudaMalloc failed: out of memory\n' > "$log"
    [[ "$(__autotune_classify_failure "$log")" == "resource_exhausted" ]]

    printf "llama_model_load: error loading model: unknown model architecture: 'gpt-oss'\n" > "$log"
    [[ "$(__autotune_classify_failure "$log")" == "unsupported_arch" ]]

    printf 'error while handling argument "--nonsense": invalid argument\n' > "$log"
    [[ "$(__autotune_classify_failure "$log")" == "launch_error" ]]

    # Nothing recognisable says SO — it does not fall back to a cause.
    printf 'terminate called after throwing an instance of std::runtime_error\n' > "$log"
    [[ "$(__autotune_classify_failure "$log")" == "unclassified" ]]
    # An unreadable/absent log is not evidence of a cause either.
    [[ "$(__autotune_classify_failure "$BATS_TEST_TMPDIR/nope")" == "unclassified" ]]

    # The tail is BOUNDED, and it keeps the LAST lines (the witness is at the end).
    local i
    for i in $(seq 1 40); do printf 'line %s\n' "$i"; done > "$log"
    printf '\n\n' >> "$log"
    [[ "$(_bench_log_tail "$log" 20 | wc -l)" -eq 20 ]]
    [[ "$(_bench_log_tail "$log" 20 | tail -1)" == "line 40" ]]

    # Labels never claim a cause the classifier did not establish.
    [[ "$(__autotune_failure_label unclassified)" == unclassified* ]]
    [[ "$(__autotune_failure_label resource_exhausted)" == *"resource exhaustion"* ]]
}

@test "def-024: a CUDA OOM is resource exhaustion, WITH the stderr tail, and the row is NOT poisoned" {
    local sb="$BATS_TEST_TMPDIR/oom"
    run _selftest_run "$sb" _SELFTEST_LAUNCH_FAIL=oom
    [[ "$status" -eq 1 ]]
    # 1. the classification, in the operator's message...
    [[ "$output" == *"reason:  resource exhaustion"* ]]
    # 2. ...and the launch's own witness, not a paraphrase of it
    [[ "$output" == *"server stderr (last"* ]]
    [[ "$output" == *"cudaMalloc failed: out of memory"* ]]
    [[ "$output" == *"last launch attempted: ctx="* ]]
    # 3. the result file carries the same verdict machine-readably
    grep -qx 'stage=launch' "$sb/autotune.result"
    grep -qx 'classification=resource_exhausted' "$sb/autotune.result"
    grep -qx 'outcome=not_certified' "$sb/autotune.result"
    grep -q '^tail=.*out of memory' "$sb/autotune.result"
    # 4. an OOM is a property of THIS RUN (a smaller ctx may load): the row is left alone,
    #    and the message says so rather than implying a verdict on the model.
    [[ "$output" == *"row left unchanged"* ]]
    local reg; reg=$(_selftest_registry_path "$sb")
    [[ -z "$(awk -F'|' '$1=="1"{print $45}' "$reg")" ]]
}

@test "def-024: an unsupported architecture is classified as such and the row is marked not-certified" {
    local sb="$BATS_TEST_TMPDIR/unsup"
    run _selftest_run "$sb" _SELFTEST_LAUNCH_FAIL=unsupported
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"reason:  unsupported architecture / non-generative model"* ]]
    [[ "$output" == *"unknown model architecture: 'gpt-oss'"* ]]
    grep -qx 'classification=unsupported_arch' "$sb/autotune.result"
    # A durable verdict: the row would be marked in the registry's OWN terminal vocabulary.
    # (Under AUTOTUNE_SELFTEST nothing is persisted — the canned failure is not a measurement
    # of this row — so the DECISION is printed and the registry is proven untouched.)
    [[ "$output" == *"would mark meas_state=unacceptable"* ]]
    local reg; reg=$(_selftest_registry_path "$sb")
    [[ -z "$(awk -F'|' '$1=="1"{print $45}' "$reg")" ]]
    # ...and the REAL (non-selftest) path calls that writer — the wiring, not just the pieces.
    grep -qF '__llm_autotune_mark_state "$MODEL_FILE" "unacceptable"' "$REPO_ROOT/scripts/autotune-model.sh"
}

@test "def-024: a PRE-FLIGHT refusal (the measured case) is reported as a refusal, not a failed sweep" {
    # The UAT run never launched a server: the autotuner refused at the VRAM baseline gate
    # ("VRAM baseline not cleared — 27626 MiB still held"), and bench still printed
    # "(no working config)".  This pins BOTH ends without touching the card or a GPU:
    # the result writer's preflight branch, and the consumer that turns it into a sentence.
    eval "$(sed -n '/^__autotune_failure_label()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^__autotune_write_result()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^function __bench_autotune_failure_why()/,/^}/p' "$REPO_ROOT/scripts/11g-llm-bench.sh")"
    local out="$BATS_TEST_TMPDIR/preflight.result"
    (
        _PREFLIGHT_CLASS=resource_exhausted
        MODEL_FILE=stub.gguf
        MODEL=1
        LLM_AUTOTUNE_RESULT_FILE="$out"
        __autotune_write_result 3
    )
    grep -qx 'stage=preflight' "$out"
    grep -qx 'classification=resource_exhausted' "$out"
    grep -qx 'exit_rc=3' "$out"
    # There is no tail because there was no launch — and the result does not invent one.
    ! grep -q '^tail=' "$out"
    local why
    why=$(__bench_autotune_failure_why "$out" 3)
    [[ "$why" == "refused BEFORE any launch: resource exhaustion (OOM / failed allocation)" ]]
    # A detail rides along — the byte count a caller would otherwise have to scroll up for.
    printf 'detail=VRAM baseline not cleared — 27626 MiB still held by another process\n' >> "$out"
    why=$(__bench_autotune_failure_why "$out" 3)
    [[ "$why" == *"27626 MiB still held"* ]]
    # A missing result file is NAMED as missing, never replaced by a cause.
    why=$(__bench_autotune_failure_why "$BATS_TEST_TMPDIR/absent.result" 3) || true
    [[ "$why" == *"no result recorded"* ]]
    # The baseline gate is what actually routes to that class on the measured path.
    local gate
    gate=$(sed -n '/VRAM baseline not cleared/,/^fi$/p' "$REPO_ROOT/scripts/autotune-model.sh")
    # The two facts, not their layout: the call names the class and the cause. The literal
    # used to span one line, and a §18.3 wrap split it across a continuation (2026-11-02).
    [[ "$gate" == *'_preflight_refuse resource_exhausted 1'* ]]
    [[ "$gate" == *'"VRAM baseline not cleared'* ]]
}

@test "def-024: a mid-row tps collapse is reported as a collapse, not a preflight refusal" {
    # The 2026-11-16 rows exited 3 after the adapter collapsed mid-row.  Without this
    # arm the bench printed the generic "unclassified failure", so a degraded adapter
    # read the same as a model that would not load.
    eval "$(sed -n '/^__autotune_failure_label()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^__autotune_write_result()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^function __bench_autotune_failure_why()/,/^}/p' "$REPO_ROOT/scripts/11g-llm-bench.sh")"
    local out="$BATS_TEST_TMPDIR/collapse.result"
    (
        _COLLAPSE_DETAIL="certified 2.19 tps vs 7.84 tps earlier (>=2x drop)"
        MODEL_FILE=stub.gguf
        MODEL=1
        LLM_AUTOTUNE_RESULT_FILE="$out"
        __autotune_write_result 3
    )
    grep -qx 'stage=collapse' "$out"
    grep -qx 'classification=adapter_degraded' "$out"
    grep -qx 'exit_rc=3' "$out"
    grep -qF 'detail=certified 2.19 tps vs 7.84 tps earlier' "$out"
    local why
    why=$(__bench_autotune_failure_why "$out" 3)
    [[ "$why" == *"tps collapsed mid-row"* ]]
    [[ "$why" == *"7.84 tps"* ]]
}

@test "def-024: an unrecognised failure is 'unclassified' and does not pretend to know why" {
    local sb="$BATS_TEST_TMPDIR/odd"
    run _selftest_run "$sb" _SELFTEST_LAUNCH_FAIL=unknown
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"reason:  unclassified"* ]]
    [[ "$output" == *"unexpected internal state"* ]]
    # The whole point: no invented cause, and no durable mark either.
    [[ "$output" != *"out of memory"* ]]
    [[ "$output" != *"unsupported architecture"* ]]
    [[ "$output" != *"would mark"* ]]
    grep -qx 'classification=unclassified' "$sb/autotune.result"
    [[ "$(awk -F'|' '$1=="1"{print $45}' "$(_selftest_registry_path "$sb")")" == "" ]]
}

@test "def-024 CONTROL: a configuration that succeeds certifies and prints NO failure block" {
    # A guard that classified everything as failed would pass the three cases above.
    # This is the arm that proves it does not.
    local sb="$BATS_TEST_TMPDIR/control"
    run _selftest_run "$sb"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"winner:"* ]]
    [[ "$output" != *"reason:"* ]]
    [[ "$output" != *"server stderr"* ]]
    [[ "$output" != *"NOT CERTIFIED"* ]]
    [[ "$output" != *"would mark"* ]]
    grep -qx 'outcome=certified' "$sb/autotune.result"
    grep -qx 'stage=certified' "$sb/autotune.result"
    [[ "$(awk -F'|' '$1=="1"{print $45}' "$(_selftest_registry_path "$sb")")" == "" ]]
}

@test "def-024: __llm_autotune_mark_state writes meas_state=unacceptable and verifies the read-back" {
    mkdir -p "$(dirname "$LLM_REGISTRY")"
    {
        printf '%s\n' "$LLM_REGISTRY_HEADER"
        printf '%s\n' '1|Alpha|alpha.gguf|1.0G|Q4_K_M/q8_0|qwen2|24|4096|6|1024|256|1|256|llama_server|auto|on|11.0|yes|no|no'
        printf '%s\n' '2|Beta|beta.gguf|1.5G|Q4_K_M/q8_0|gpt-oss|0|8192|6|1024|256|1|1024|llama_server|auto|on|0|no|no|no'
    } > "$LLM_REGISTRY"
    __llm_autotune_mark_state "beta.gguf" "unacceptable"
    [[ "$(awk -F'|' '$3=="beta.gguf"{print $45}' "$LLM_REGISTRY")" == "unacceptable" ]]
    # ...and it lands on THAT row only, matched by FILE (a rescan may renumber).
    [[ "$(awk -F'|' '$3=="alpha.gguf"{print $45}' "$LLM_REGISTRY")" == "" ]]
    [[ "$(awk -F'|' 'NR>1{print NF}' "$LLM_REGISTRY" | sort -u)" == "$(awk -F'|' 'NR==1{print NF}' "$LLM_REGISTRY")" ]]
    # The file name is accepted even when the row NUMBER is what the caller holds.
    __llm_autotune_mark_state "2" "unacceptable"
    [[ "$(awk -F'|' '$3=="beta.gguf"{print $45}' "$LLM_REGISTRY")" == "unacceptable" ]]
    # Refusals: a state outside the terminal vocabulary, an unknown model, a missing registry.
    ! __llm_autotune_mark_state "beta.gguf" "certified"
    ! __llm_autotune_mark_state "nosuch.gguf" "unacceptable"
    ! LLM_REGISTRY="$BATS_TEST_TMPDIR/absent.conf" __llm_autotune_mark_state "beta.gguf" "unacceptable"
}

@test "def-024: model info and the model scan listing SHOW the unsupported state" {
    source "$REPO_ROOT/scripts/03-design-tokens.sh"
    source "$REPO_ROOT/scripts/05-ui-engine.sh"
    source "$REPO_ROOT/scripts/_startup-env.sh"
    source "$REPO_ROOT/scripts/11e-llm-model.sh"
    export LLM_REGISTRY="$BATS_TEST_TMPDIR/models.conf"
    export LLAMA_MODEL_DIR="$BATS_TEST_TMPDIR/active"
    mkdir -p "$LLAMA_MODEL_DIR"
    : > "$LLAMA_MODEL_DIR/beta.gguf"
    {
        printf '%s\n' "$LLM_REGISTRY_HEADER"
        printf '%s\n' '1|Beta|beta.gguf|60.9G|F16/q8_0|gpt-oss|0|8192|6|1024|256|1|1024|llama_server|auto|on|0|no|no|no'
    } > "$LLM_REGISTRY"
    __llm_autotune_mark_state "beta.gguf" "unacceptable"

    run __model_info 1
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"meas_state"* ]]
    [[ "$output" == *"unacceptable"* ]]
    [[ "$output" == *"NOT CERTIFIED"* ]]

    # v165 dropped the STATE column from the human table for width; the state still
    # reaches consumers through --json/--plain and `model info N`.
    run __model_list --json
    [[ "$status" -eq 0 ]]
    [[ "$output" == *'"meas_state":"unacceptable"'* ]]
}

# ==============================================================================
# AUTOTUNE-003, 2026-12-04: a TTFT probe that produced no token is NOT a measurement.
# Measured in the row-2 log (autotune-20261204-124829-rows-2_to_2.log): llama-server
# aborted mid-prefill with `CUDA error: unknown error`, /tmp/at-ttft-body-557409 stayed
# 0 bytes, and the run printed `sample 1: ttft 0 ms (per-step decode 0 ms/token)` — then
# SAVED ttft_ms=0.  0 ms/step is impossible beside a 36.30 tps row (27.5 ms/step), and 0
# is the probe's unmeasured sentinel, so a crash read as the best possible latency.
# ==============================================================================

# _ttft_server <portfile> — a local completions endpoint with two arms:
#   /silent  a cleanly framed 200 text/event-stream with a zero-byte body (the crash)
#   /token   one content delta then [DONE] (the control)
# Binds port 0 and writes the chosen port to <portfile>, so no free-port race.
_ttft_server() {
    "$TAC_PYTHON" - "$1" <<'PY' &
import http.server, socketserver, sys

class Handler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        length = int(self.headers.get("Content-Length") or 0)
        if length:
            self.rfile.read(length)
        if self.path == "/silent":
            body = b""
        else:
            body = (b'data: {"choices":[{"delta":{"content":"x"}}]}\n\n'
                    b"data: [DONE]\n\n")
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass

socketserver.TCPServer.allow_reuse_address = True
with socketserver.TCPServer(("127.0.0.1", 0), Handler) as server:
    with open(sys.argv[1], "w") as handle:
        handle.write(str(server.server_address[1]))
    server.serve_forever()
PY
}

# _ttft_port <portfile> — the bound port, or empty when the server never announced one.
_ttft_port() {
    local file="$1" i=0
    while (( i < 200 )); do
        if [[ -s "$file" ]]; then
            head -1 "$file"
            return 0
        fi
        sleep 0.05
        i=$(( i + 1 ))
    done
    return 1
}

@test "autotune-003: a TTFT stream with NO content token is a failed probe, never 0 ms" {
    # CATCHES exactly the row-2 defect: a framed 200 whose body is empty.  The old probe
    # printed `0|0` and exited 0, so the caller stored ttft_ms=0.
    local am payload="$TMPDIR_BATS/payload.json" portfile="$TMPDIR_BATS/port" body="$TMPDIR_BATS/body"
    am=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$am" == *"tools.autotune ttft-stream"* ]]
    printf '%s\n' '{"messages":[{"role":"user","content":"hi"}],"max_tokens":1,"stream":true}' \
        > "$payload"
    _ttft_server "$portfile"
    local srv=$!
    local port; port=$(_ttft_port "$portfile")
    run env PYTHONPATH="$REPO_ROOT" "$TAC_PYTHON" -m tools.autotune ttft-stream \
        --url "http://127.0.0.1:${port:-1}/silent" \
        --payload "$payload" \
        --start-ns "$(date +%s%N)" \
        --body "$body"
    kill "$srv" 2>/dev/null
    wait "$srv" 2>/dev/null || true
    [[ -n "$port" ]]
    [ "$status" -eq 1 ]
    # The refusal names what it saw, where the evidence is: bytes read and tokens.
    [[ "$output" == *"without a content token"* ]]
    [[ "$output" != *"0|0"* ]]
}

@test "autotune-003 CONTROL: a stream WITH a content token still yields a figure" {
    # CATCHES a guard so blunt it refuses a healthy probe (the failure mode would be a
    # blank ttft column on every row).
    local payload="$TMPDIR_BATS/payload.json" portfile="$TMPDIR_BATS/port" body="$TMPDIR_BATS/body"
    printf '%s\n' '{"messages":[{"role":"user","content":"hi"}],"max_tokens":1,"stream":true}' \
        > "$payload"
    _ttft_server "$portfile"
    local srv=$!
    local port; port=$(_ttft_port "$portfile")
    run env PYTHONPATH="$REPO_ROOT" "$TAC_PYTHON" -m tools.autotune ttft-stream \
        --url "http://127.0.0.1:${port:-1}/token" \
        --payload "$payload" \
        --start-ns "$(date +%s%N)" \
        --body "$body"
    kill "$srv" 2>/dev/null
    wait "$srv" 2>/dev/null || true
    [[ -n "$port" ]]
    [ "$status" -eq 0 ]
    [[ "$output" =~ ^[0-9]+\|1$ ]]
}

@test "autotune-003: an UNMEASURED ttft saves a blank column, not 0" {
    # The writer treats "" as unmeasured and 0 as a real number (col 35, v6 schema), so
    # the caller's default is what decides whether a skipped or failed probe can be read
    # afterwards as the best possible latency.
    local src
    src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *'TTFT_MS=""; TTFT_PER_STEP=""'* ]]

    cat > "$LLM_REGISTRY" <<'EOF'
#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram
1|Model One|model-one.gguf|1.0G|Q4_K_M/q8_0|qwen2|24|4096|6|1024|256|1|1024|llama_server|auto|on|0|no|no|no
EOF
    __llm_autotune_profile_save "1" "native" "4608" "1024" "256" "1" "256" "12.3" \
        "" "" "" "" "" "" "" "Q4_K_M/q8_0/q8_0" "24" \
        "" "" "" "" "" "" "legal" ""
    local row
    row=$(grep "^1|" "$LLM_REGISTRY")
    [[ -z "$(echo "$row" | cut -d'|' -f35)" ]]
    # The zero above is what the row-2 log proved wrong; make sure it stays gone.
    [[ "$(echo "$row" | cut -d'|' -f35)" != "0" ]]
}

# _am_nested_fn <name> — extract an INDENTED function from autotune-model.sh.  ttft_probe's
# helpers live at four spaces; a top-level extractor anchored on `name() {` at column 0
# finds nothing, and an empty extraction then reads as the subject doing nothing.
_am_nested_fn() {
    awk -v n="$1" '
        $0 == "    " n "() {" { on = 1 }
        on { print }
        on && /^    }$/ { exit }
    ' "$REPO_ROOT/scripts/autotune-model.sh"
}

@test "autotune-003: a failed TTFT probe names its class and its log, never a bare 'failed'" {
    # CATCHES the row-2 run of 2026-12-04: the crash's only evidence (`CUDA error:
    # unknown error`, prompt progress 0.71) was inside /tmp/at-ttft-<model>-c<ctx>.log,
    # and `sample 1: failed` pointed at nothing.  Behavioural: the helper is CALLED.
    local fn="$BATS_TEST_TMPDIR/witness.sh"
    _am_nested_fn _ttft_witness > "$fn"
    [ -s "$fn" ]

    run bash -c '
        c=4096 MODEL=test-model
        warn() { printf "%s\n" "$*"; }
        fmt() { printf "%s" "$1"; }
        source "$1"
        : > "/tmp/at-ttft-metrics-$$"
        _ttft_witness "failed"
        printf "0|0|window_timeout\n" > "/tmp/at-ttft-metrics-$$"
        _ttft_witness "timed out"
        rm -f "/tmp/at-ttft-metrics-$$"
    ' _ "$fn"
    [ "$status" -eq 0 ]
    # The ordinary arm names the log and does NOT guess a class.
    [[ "${lines[0]}" == *"ttft probe failed at ctx=4096"* ]]
    [[ "${lines[0]}" == *"/tmp/at-ttft-test-model-c4096.log"* ]]
    [[ "${lines[0]}" != *"class"* ]]
    # The readiness-expiry arm names the class it wrote, proving the file is READ.
    [[ "${lines[1]}" == *"class window_timeout"* ]]
    [[ "${lines[1]}" == *"/tmp/at-ttft-test-model-c4096.log"* ]]
}

@test "autotune-003: the timeout class is written BEFORE the line that reads it" {
    # CATCHES the dead-artifact shape: the class file was written by the timeout arm and
    # read by nothing.  A reader placed above its writer would report the PREVIOUS rung's
    # class, so the ordering is the property, not the presence of either line.
    local am="$REPO_ROOT/scripts/autotune-model.sh" w_line r_line f_line
    w_line=$(grep -nF 'echo "0|0|window_timeout" > "/tmp/at-ttft-metrics-$$"' "$am" | cut -d: -f1)
    r_line=$(grep -nF '_ttft_witness "timed out"' "$am" | cut -d: -f1)
    f_line=$(grep -nF '_ttft_witness "failed"' "$am" | cut -d: -f1)
    [ -n "$w_line" ] && [ -n "$r_line" ] && [ -n "$f_line" ]
    (( r_line > w_line ))

    # The per-PID class file must also be cleared per probe: the name outlives a rung.
    run grep -cF ': > "/tmp/at-ttft-metrics-$$"' "$am"
    [ "$output" -ge 1 ]
}

# ==============================================================================
# v180, 2026-12-04: a CERTIFIED row is not replaced by a slower re-tune.
# Measured on row 5 (73.3 GiB): certified 13.57 tps at ctx 40960, batch 4096/4096; this
# run measured 10.21 at ctx 146432, batch 1024/256 — above the floor, so the
# all-weights-ceiling stop never fired — and was heading for a save that would have
# replaced the certified config with a slower INDICATIVE one at another window AND batch.
# ==============================================================================

@test "autotune-v180: a certified recorded figure outranks a slower measurement" {
    # CATCHES exactly the row-5 trajectory, and each arm that must NOT hold the row.
    local fn="$BATS_TEST_TMPDIR/outranks.sh"
    awk 'index($0, "__autotune_certified_outranks() {") == 1 { on = 1 } on { print } on && /^}/ { exit }' \
        "$REPO_ROOT/scripts/autotune-model.sh" > "$fn"
    [ -s "$fn" ]
    run bash -c '
        source "$1"
        if __autotune_certified_outranks certified 13.57 10.21; then echo "slower=keep"; else echo "slower=save"; fi
        if __autotune_certified_outranks certified 13.57 13.80; then echo "faster=keep"; else echo "faster=save"; fi
        if __autotune_certified_outranks certified 13.57 13.57; then echo "equal=keep"; else echo "equal=save"; fi
        if __autotune_certified_outranks indicative 13.57 10.21; then echo "indicative=keep"; else echo "indicative=save"; fi
        if __autotune_certified_outranks certified "" 10.21; then echo "norecorded=keep"; else echo "norecorded=save"; fi
        if __autotune_certified_outranks certified 13.57 ""; then echo "nomeasured=keep"; else echo "nomeasured=save"; fi
        if __autotune_certified_outranks certified 13.57 0; then echo "zero=keep"; else echo "zero=save"; fi
    ' _ "$fn"
    [ "$status" -eq 0 ]
    [[ "$output" == *"slower=keep"* ]]
    [[ "$output" == *"faster=save"* ]]
    # Equal is not slower: a re-measure at the same figure may still update the row.
    [[ "$output" == *"equal=save"* ]]
    # An indicative recorded figure is not evidence to hold a row against.
    [[ "$output" == *"indicative=save"* ]]
    [[ "$output" == *"norecorded=save"* ]]
    [[ "$output" == *"nomeasured=save"* ]]
    [[ "$output" == *"zero=save"* ]]
}

@test "autotune-v180: the climb stops on the certified bar, and the save is guarded by it" {
    # CATCHES a guard placed after the climb (a wasted 16-minute load) and one placed
    # after the save (the row already overwritten).
    local am="$REPO_ROOT/scripts/autotune-model.sh" stop_line climb_line guard_line save_line
    stop_line=$(grep -nF '__autotune_certified_outranks "$_row_meas_state" "$_tps" "$tps"' "$am" | cut -d: -f1 | head -1)
    climb_line=$(grep -nF '# Always climb past the first success' "$am" | cut -d: -f1 | head -1)
    guard_line=$(grep -nF '__autotune_certified_outranks "$_row_meas_state" "$_tps" "$BEST_TPS"' "$am" | cut -d: -f1 | head -1)
    save_line=$(grep -nF '__llm_autotune_profile_save "$MODEL_FILE"' "$am" | cut -d: -f1 | head -1)
    [ -n "$stop_line" ] && [ -n "$climb_line" ] && [ -n "$guard_line" ] && [ -n "$save_line" ]
    (( stop_line < climb_line ))
    (( guard_line < save_line ))
    # The row's OWN state must be read (col 45) or the guard can never see "certified".
    grep -qF '$3 == f {print $45; exit}' "$am"
}

# ── v228 (2026-12-15): a ratio is not a cause ────────────────────────────────
# Measured 2026-12-14 22:06 on row 4: the probes split 37.30 / 13.20 tps while the card moved
# between P0 (2587 MHz, 48 W) and P8 (663-780 MHz, 3.3 W).  The guard called it "GPU may be
# degraded (WSL2 dxgkrnl leak)" and told the operator to restart WSL, which cannot lift an idle
# clock.  These cases pin the three answers the arm must be able to give.

@test "v228: a clock-regime change is not a tps collapse, and a real collapse still is" {
    # Catches: a >=2x ratio setting the sticky collapse flag no matter what the clock did —
    # the shape that threw away the only row of the 22:06 run.
    eval "$(sed -n '/^__autotune_collapse_verdict()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^record_best()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    eval "$(sed -n '/^__autotune_capture_cert_spread()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    declare -f record_best >/dev/null

    # The DECISIONS are pinned in tests/test_autotune_pkg.py (collapse_cause).  Here the point
    # is the WIRING: which cause reaches the sticky flag and the log.
    __autotune_clock_low_pct() { printf '%s\n' "${STUB_LOW:-86}"; }
    __autotune_probe_regime() { printf '%s\n' "${STUB_REGIME:-boosted}"; }
    __autotune_collapse_cause() { printf '%s\n' "${STUB_CAUSE:-degraded}"; }
    # `run` executes in a subshell, so the globals record_best sets would be lost; capture the
    # warning through a file and call the function in THIS shell (as the v144 case does).
    WARN_LOG="$BATS_TEST_TMPDIR/warn.log"
    warn() { printf 'WARN: %s\n' "$*" >> "$WARN_LOG"; }

    MIN_TPS=10
    TAC_HOST_PROFILE_SHARED_MEMORY=1
    reset_row() {
        BEST_TPS=0; BEST_COMBO=""; BEST_CTX=0; ANY_OK=false
        P2_TPS=0; P2_CTX=0; P2_B=""; P2_U=""
        _ROW_BEST_QUICK_TPS=0; _meas_collapse=0; _COLLAPSE_CAUSE=""
        _ROW_BEST_REGIME="unknown"; _ROW_BEST_REGIME_LOW=""
    }

    # (1) The incident: 37.30 then 13.20 on a card that changed regime.  The row must NOT be
    # discarded as a collapse — the figures are simply not comparable.
    reset_row
    record_best 4096 37.30 2048 512
    STUB_CAUSE=clock STUB_REGIME=clamped
    : > "$WARN_LOG"
    record_best 4096 13.20 1024 256
    local _warned; _warned=$(cat "$WARN_LOG")
    [[ "$_COLLAPSE_CAUSE" == "clock" ]] || { echo "cause=$_COLLAPSE_CAUSE"; return 1; }
    [[ "$_warned" == *"not a collapse"* ]] || { echo "warn=$_warned"; return 1; }
    [[ "$_warned" != *"WSL2 dxgkrnl leak"* ]] || { echo "a clock cause must not name dxgkrnl: $_warned"; return 1; }
    # The baseline is still the BOOSTED 37.30 probe (it outranks 13.20), so the recorded regime
    # must keep describing that probe — not the trough that just failed to beat it.  A regime
    # stamp taken from the losing probe would mislabel every later comparison.
    [[ "$_ROW_BEST_REGIME" == "boosted" ]] || { echo "regime=$_ROW_BEST_REGIME"; return 1; }
    [[ "$_ROW_BEST_QUICK_TPS" == "37.30" ]] || { echo "baseline=$_ROW_BEST_QUICK_TPS"; return 1; }

    # A probe that DOES beat the baseline takes over its regime stamp, so the next ratio is
    # compared against the probe it is measured against.
    STUB_CAUSE=degraded STUB_REGIME=boosted STUB_LOW=86
    record_best 4096 41.00 2048 512
    [[ "$_ROW_BEST_QUICK_TPS" == "41.00" && "$_ROW_BEST_REGIME" == "boosted" ]] \
        || { echo "baseline/regime not updated: $_ROW_BEST_QUICK_TPS/$_ROW_BEST_REGIME"; return 1; }

    # (2) Two boosted probes that halve: a real degradation, and the flag must be set.
    reset_row
    record_best 4096 37.30 2048 512
    STUB_CAUSE=degraded STUB_REGIME=boosted STUB_LOW=86
    : > "$WARN_LOG"
    record_best 4096 13.20 1024 256
    _warned=$(cat "$WARN_LOG")
    [[ "$_meas_collapse" -eq 1 ]] || { echo "both-boosted halving must collapse"; return 1; }
    [[ "$_warned" == *"degradation, not a regime change"* ]] || { echo "warn=$_warned"; return 1; }

    # (3) CONTROL, the pre-v228 behaviour that must survive: a normal few-percent re-measure is
    # not a collapse at all.
    reset_row
    record_best 4096 37.30 2048 512
    record_best 4096 36.90 2048 512
    [[ "$_meas_collapse" -eq 0 ]] || { echo "a 1% re-measure must not collapse"; return 1; }
}

@test "v228: the warm-up falls back to the clock where the bus cannot report" {
    # Catches the 2026-12-14 22:20-22:24 expiries: both attempts stopped at "bus util 0%" on a
    # card doing 13.6 tps of real work, because utilization.memory reads 0 in every sample on
    # this box's unified memory (measured 2026-12-15) and never reaches the 50% floor.
    eval "$(sed -n '/^__autotune_warm_signal()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    declare -f __autotune_warm_signal >/dev/null

    # A silent bus and a boosted clock: the clock is the readiness signal.
    [[ "$(__autotune_warm_signal 0 85 60 50)" == "clock" ]] \
        || { echo "a silent bus with a boosted clock must read clock"; return 1; }
    # A silent bus and a clamped clock: nothing has answered yet, so keep sampling.
    [[ "$(__autotune_warm_signal 0 22 60 50)" == "wait" ]] \
        || { echo "a silent bus under the clock floor must wait"; return 1; }
    # A readable bus at the floor still wins, even with the clock low (v212's bandwidth-bound
    # case must not regress).
    [[ "$(__autotune_warm_signal 62 22 60 50)" == "bus" ]] \
        || { echo "a bus at its floor must still be the signal"; return 1; }
    # An unreadable bus value is not a reading.
    [[ "$(__autotune_warm_signal "" 85 60 50)" == "clock" ]] \
        || { echo "an absent bus value must fall through to the clock"; return 1; }

    # The loop must actually consult it, and the expiry must say which signal was missing.
    local am="$REPO_ROOT/scripts/autotune-model.sh"
    grep -qF '_sig=$(__autotune_warm_signal' "$am" \
        || { echo "the warm-up loop must use the helper"; return 1; }
    grep -qF 'utilization.memory never reported above 0% on this card' "$am" \
        || { echo "a silent-bus expiry must say the bus never reported"; return 1; }
}

@test "v228: only a degraded cause advises a WSL restart" {
    # Catches the halt text that told the operator to reboot for a clock-regime change.
    eval "$(sed -n '/^__rab_collapse_policy()/,/^}/p' "$REPO_ROOT/scripts/run-autotune-batch.sh")"
    declare -f __rab_collapse_policy >/dev/null

    [[ "$(__rab_collapse_policy 'certified 13.60 tps vs 37.30 tps earlier (>=2x drop; cause: clock)')" == "0" ]] \
        || { echo "a clock cause must not ask for a restart"; return 1; }
    [[ "$(__rab_collapse_policy 'certified 13.60 tps vs 37.30 tps earlier (>=2x drop; cause: degraded)')" == "1" ]] \
        || { echo "a degraded cause must ask for a restart"; return 1; }
    [[ "$(__rab_collapse_policy 'certified 13.60 tps vs 37.30 tps earlier (>=2x drop; cause: unattributable)')" == "1" ]] \
        || { echo "an unread cause keeps the conservative reading"; return 1; }
    # A detail from an older row (no cause field) must not silently lose the restart advice.
    [[ "$(__rab_collapse_policy 'certified 9 tps vs 30 tps earlier (>=2x drop)')" == "1" ]] \
        || { echo "an absent cause must keep the restart advice"; return 1; }
}

@test "v229: a steady window at 22% of the clock is refused without a clamp bit" {
    # CATCHES the 2026-12-15 07:57 certification: row 4 held SM 669-692 MHz (22-23% of 3003) for
    # its whole length, the card reported NO clamp evidence, and a perfectly STEADY window passed
    # the clock terms — so a 14.37 tps figure taken at the idle clock was certified, and the
    # collapse guard then refused it with a pair that was not a 2x drop.  A level under the floor
    # is the finding when nothing else can speak; the bus is what may defend the level, and on
    # this box it never answers.
    eval "$(sed -n '/^__autotune_clock_verdict()/,/^}/p' "$REPO_ROOT/scripts/autotune-model.sh")"
    declare -f __autotune_clock_verdict >/dev/null
    AUTOTUNE_CLOCK_FLOOR_PCT=60
    AUTOTUNE_PLATEAU_TOL_PCT=10

    # drift 4 (steady), level 23%, clamp READABLE AND ABSENT ("0"), bus unreadable, low end 22.
    [[ "$(__autotune_clock_verdict 4 23 0 "" 22)" == "floor" ]] \
        || { echo "a steady 23% window with no clamp bit must be refused as floor"; return 1; }

    # THE v212 CONTRACT SURVIVES: a READABLE bus at the same level is a bandwidth-bound row,
    # not a clamp, so the figure stands.
    [[ "$(__autotune_clock_verdict 4 23 0 4 22)" == "ok" ]] \
        || { echo "a readable bus at 23% must still certify (v212)"; return 1; }

    # And a boosted window is untouched by the new arm.
    [[ "$(__autotune_clock_verdict 4 82 0 "" 80)" == "ok" ]] \
        || { echo "a steady 82% window must certify"; return 1; }
}
