# shellcheck shell=bash
# --- Module: 11f-llm-runtime ---
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 24
#   v24 (2026-12-30): no-arg serve refuses to silently swap a loaded model
#     for a different default (loaded row 13 abliterated Basalt vs default
#     row 14 stock Basalt on the ASUS, deliberate divergence): it names both
#     rows and the explicit routes, rc 1, nothing stopped or started.
#     TAC_SERVE_ALLOW_DEFAULT_SWAP=1 is the stated opt-in to the old swap.
#   v23 (2026-12-28): document 2 invalid-usage return 2 codes (§18.3 9.7).
#   v22 (2026-12-28): document serve() directly above definition (§18.3 9.5).
#   v21 (2026-12-23): serve guards a missing flag value — `serve --ctx-size`
#     with nothing after it used to fail the shift 2 and loop forever; it now
#     names the flag and returns 2. --help/-h prints usage at rc 0, and an
#     unknown option returns 2 like the other dispatcher guards.
#     Falsifiers in tests/unit/115-p1-ux-guards.bats.
#   v20 (2026-12-22): classified 20 silent swallows.
#   v19 (2026-12-22): chat/burn post to __llm_chat_url so a loaded
#     Basalt pack is reached on BASALT_PORT, not the stood-down llama lane.
#   v18 (2026-12-04): the burn-row read binds gguf_ctx (8) beside gpu_layers so ctx
#     (now 9), threads (10), batch (11) and ubatch (12) keep their positions.
#   v17 (2026-11-09): `serve --idle-timeout S` passes the release window through to
#     `model use` (11e v104).  A lane started by `serve` holds the card exactly like
#     one started by `model use`, so it needs the same opt-in release rather than a
#     second, differently-spelled option.
# ==============================================================================
# 11f-llm-runtime
# ==============================================================================
# @modular-section: llm-manager
# @depends: constants, design-tokens, ui-engine, llm-registry, llm-server,
#   llm-model
# @exports: serve, halt, mlogs, burn, explain, wtf_repl, __llm_sse_core,
#   __llm_stream, __llm_chat_send, local_chat, chat-context, chat-pipe

# Idempotent include guard: sub-modules are sourced both by their thin
# loader and directly by the profile/env loaders, so run the body once.
[[ -n "${__TAC_MOD_11F_LLM_RUNTIME_LOADED:-}" ]] && return 0
__TAC_MOD_11F_LLM_RUNTIME_LOADED=1

# __serve_default_swap_refused <default-num> — true (and prints why) when a
# loaded model differs from the default and no-arg serve must not swap it
# silently.  Loaded != default can be deliberate (a standby default beside
# the model actually serving); the explicit routes are serve N,
# model default N, or TAC_SERVE_ALLOW_DEFAULT_SWAP=1.
function __serve_default_swap_refused() {
    local _def_num="$1" _def_file="" _active_file=""
    # swallow-ok: empty default file skips the guard; caller resolved the number
    _def_file=$(__llm_default_file 2>/dev/null || true)
    if [[ -f "${ACTIVE_LLM_FILE:-/dev/shm/active_llm}" ]]
    then
        _active_file=$(< "${ACTIVE_LLM_FILE:-/dev/shm/active_llm}")
    fi
    if [[ -z "$_active_file" || -z "$_def_file" \
        || "$_active_file" == "$_def_file" \
        || "${TAC_SERVE_ALLOW_DEFAULT_SWAP:-}" == "1" ]]
    then
        return 1
    fi
    local _active_entry="" _active_num="" _active_name=""
    # swallow-ok: an unregistered active file is named by file below
    _active_entry=$(__llm_registry_entry_by_file "$_active_file" 2>/dev/null || true)
    if [[ -n "$_active_entry" ]]
    then
        IFS='|' read -r _active_num _active_name _ <<< "$_active_entry"
    fi
    local _msg="[loaded ${_active_num:+#$_active_num }"
    _msg+="${_active_name:-$_active_file} != default #$_def_num;"
    _msg+=" no-arg serve will not swap silently]"
    __tac_info "Local LLM" "$_msg" "$C_Error"
    printf '%s\n' \
        "  ${C_Dim}Run 'serve $_def_num' to swap explicitly," \
        "  'model default ${_active_num:-N}' to align the default," \
        "  or TAC_SERVE_ALLOW_DEFAULT_SWAP=1 serve.${C_Reset}"
    return 0
}

# Launch or manage a foreground llama-server session (`serve`).
function serve() {
    # Parse optional overrides before passing to model use
    local ctx_override=""
    local idle_override=""
    local model_arg=""
    while [[ $# -gt 0 ]]
    do
        case "$1" in
            --ctx-size|--ctx|--idle-timeout|--idle)
                # A trailing flag with no value must not reach the shift 2:
                # with one argument left the shift fails, $# never drops,
                # and this loop spins forever (P1 UX guard).
                if [[ $# -lt 2 ]]
                then
                    printf '%s\n' "${C_Error}[Missing value: '$1' needs an argument]${C_Reset}"
                    printf '%s\n' \
                        "  ${C_Dim}Usage: serve [MODEL_NUM] [--ctx-size N] [--idle-timeout S]${C_Reset}"
                    # 2 = invalid serve CLI option or argument
                return 2
                fi
                if [[ "$1" == --ctx-size || "$1" == --ctx ]]
                then
                    ctx_override="$2"
                else
                    idle_override="$2"
                fi
                shift 2
                ;;
            --help|-h|help)
                printf '%s\n' "Usage: serve [MODEL_NUM] [--ctx-size N] [--idle-timeout S]"
                printf '%s\n' "  Start model MODEL_NUM (or the default) via 'model use'."
                printf '%s\n' "  No-arg serve will not silently swap a loaded model for a"
                printf '%s\n' "  different default; name the row (serve N) to swap."
                return 0
                ;;
            -*)
                printf '%s\n' "${C_Error}[Unknown option: '$1']${C_Reset}"
                printf '%s\n' "  ${C_Dim}Usage: serve [MODEL_NUM] [--ctx-size N] [--idle-timeout S]${C_Reset}"
                # 2 = invalid serve CLI option or argument
                return 2
                ;;
            *)
                model_arg="$1"
                shift
                ;;
        esac
    done

    # Export the overrides so __model_use can pick them up
    if [[ -n "$ctx_override" ]]
    then
        if [[ ! "$ctx_override" =~ ^[0-9]+$ ]]
        then
            printf '%s\n' "${C_Error}[Not a number: '--ctx-size' = '$ctx_override']${C_Reset}"
            return 1
        fi
        export TAC_CTX_SIZE="$ctx_override"
    fi
    if [[ -n "$idle_override" ]]
    then
        if [[ ! "$idle_override" =~ ^[0-9]+$ ]]
        then
            printf '%s\n' "${C_Error}[Not a number: '--idle-timeout' = '$idle_override']${C_Reset}"
            return 1
        fi
        export TAC_IDLE_TIMEOUT="$idle_override"
    fi

    if [[ -n "$model_arg" ]]
    then
        model use "$model_arg"
    else
        # Start the default LLM
        local def_num
        # swallow-ok: no default number set means the file-based fallback below runs — empty is the documented answer
        def_num=$(__llm_default_number 2>/dev/null || true)
        if [[ -n "$def_num" ]]
        then
            if __serve_default_swap_refused "$def_num"
            then
                return 1
            fi
            model use "$def_num"
        else
            local def_file=""
            # swallow-ok: no default file set yields empty, which the NO DEFAULT branch below reports
            def_file=$(__llm_default_file 2>/dev/null || true)
            if [[ -n "$def_file" ]]
            then
                __tac_info "Local LLM" "[Default file not found in registry: $def_file]" "$C_Error"
            else
                __tac_info "Local LLM" "[NO DEFAULT SET]" "$C_Error"
                printf '%s\n' "  ${C_Dim}Run 'model default <N>' to configure one.${C_Reset}"
            fi
            return 1
        fi
    fi
}
# halt — Stop the currently running LLM model.
function halt() {
    model stop
}

# mlogs — Open the llama-server log file in VS Code.
# In read mode (TAC_READ_MODE=1): outputs log content instead.
function mlogs() {
    if [[ "${TAC_READ_MODE:-}" == "1" ]]
    then
        if [[ -f "$LLM_LOG_FILE" ]]
        then
            printf '%s\n' "=== $LLM_LOG_FILE ==="
            tail -100 "$LLM_LOG_FILE"
        else
            __tac_info "LLM Log" "[NOT FOUND: $LLM_LOG_FILE]" "$C_Warning"
            printf '%s\n' "  ${C_Dim}LLM may not have started yet.${C_Reset}"
        fi
        return 0
    fi
    __resolve_vscode_bin
    "$VSCODE_BIN" "$LLM_LOG_FILE"
    echo "VS Code opened..."
}

# ---------------------------------------------------------------------------
# __burn_tps_cache_holds — read-back witness for burn's "updates TPS cache" claim
# (docs/contracts/command-contracts.yaml, entry `burn`).
#
# The run computes a rate and prints it; the effect is that the value is in the cache
# the dashboard reads.  This asserts the cache holds EXACTLY what this run wrote, so a
# write whose `mv` returned 0 while the file holds something else — a concurrent run, a
# tmp race — is reported as a failed measurement rather than as a rate.
# ---------------------------------------------------------------------------
function __burn_tps_cache_holds() {
    local _expected="$1"
    [[ -n "$_expected" ]] || return 1
    [[ -f "$LLM_TPS_CACHE" ]] || return 1
    [[ "$(< "$LLM_TPS_CACHE")" == "$_expected" ]] || return 1
    return 0
}

# ---------------------------------------------------------------------------
# __burn_wait_ready — block until the model can serve completions, or give up.
# A 503 "Loading model" window follows __require_llm (the GGUF mmap can take up
# to 90s for CPU), so burn waits here rather than failing the first request.
# ---------------------------------------------------------------------------
function __burn_wait_ready() {
    __llm_is_healthy && return 0
    local burn_ready_timeout="${LLM_BURN_READY_TIMEOUT:-180}"
    printf '%s' "${C_Dim}Waiting for model to finish loading"
    local _bw
    for (( _bw=0; _bw < burn_ready_timeout; _bw++ ))
    do
        __llm_is_healthy && break
        printf '.'
        sleep 1
    done
    printf '%s\n' "$C_Reset"
    if ! __llm_is_healthy
    then
        __tac_info "Status" "Model failed to become healthy - check: tail $LLM_LOG_FILE" "$C_Error"
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __burn_build_payload <tokens> <prompt> — echo the request body.  Bench mode
# pins deterministic sampling (temperature from LLM_BENCH_TEMPERATURE) so
# cross-run TPS compares like with like; normal mode uses the interactive 0.7.
# ---------------------------------------------------------------------------
function __burn_build_payload() {
    local _tokens="$1" _prompt="$2"
    if [[ -n "${__BENCH_MODE:-}" ]]
    then
        jq -n --arg p "$_prompt" \
            --argjson bench_tokens "$_tokens" \
            --argjson bench_temp "${LLM_BENCH_TEMPERATURE:-0}" \
            '{messages: [{role: "user", content: $p}], max_tokens: $bench_tokens, temperature: $bench_temp, top_p: 1.0}'
    else
        jq -n --arg p "$_prompt" \
            '{messages: [{role: "user", content: $p}], max_tokens: 1500, temperature: 0.7}'
    fi
}

# ---------------------------------------------------------------------------
# __burn_preflight_slot — in bench mode, confirm the slot actually serves a
# completion (WSL2: /health can report OK before the slot can), polling up to
# 60s.  A no-op outside bench mode.
# ---------------------------------------------------------------------------
function __burn_preflight_slot() {
    [[ -n "${__BENCH_MODE:-}" ]] || return 0
    local _pf_body='{"messages":[{"role":"user","content":"hi"}],"max_tokens":1,"temperature":0}'
    local _pf_rc
    _pf_rc=$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 \
        -H 'Content-Type: application/json' \
        -d "$_pf_body" "http://127.0.0.1:$LLM_PORT/v1/chat/completions" \
        2>/dev/null || echo 0) # swallow-ok: transport error reads as 0
    if [[ "$_pf_rc" != "200" ]]
    then
        # Slot not ready — poll until it responds.
        local _pfr
        for (( _pfr=0; _pfr < 60; _pfr++ ))
        do
            sleep 1
            _pf_rc=$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 \
                -H 'Content-Type: application/json' \
                -d "$_pf_body" "http://127.0.0.1:$LLM_PORT/v1/chat/completions" \
                2>/dev/null || echo 0) # swallow-ok: transport error reads non-200, loop retries
            [[ "$_pf_rc" == "200" ]] && break
        done
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __burn_recover_model <num> <ctx> <health_wait> <recovery_attempt nameref> —
# clear VRAM and restart the active model after a transport failure, stepping
# the ctx down on each successive attempt so a broken autotuned ctx does not
# cause repeated identical crashes.  The caller's counter is incremented here.
# ---------------------------------------------------------------------------
function __burn_recover_model() {
    local _burn_num="$1" _ctx="$2" _retry_health_wait="$3"
    # The nameref local must NOT be named after the caller's variable it refers to:
    # `local -n x=x` is a circular nameref, which bash warns about and then leaves
    # unbound — the recovery path died here on 2026-10-20, turning one transport
    # failure into a FAILED bench row.
    local -n _br_attempt_ref="$4"
    printf '%s\n' "${C_Dim}[API Recover]${C_Reset} Restarting active model #${_burn_num} after transport failure..."
    # Clear VRAM before reload to remove ghost allocations from the
    # failed server instance (WSL2 CUDA often holds stale memory).
    # swallow-ok: a missing script or refused sudo -n leaves the restart to proceed — VRAM clearing is best-effort before __model_use
    sudo -n /usr/local/bin/clear_vram.sh >/dev/null 2>&1 || true
    _br_attempt_ref=$(( _br_attempt_ref + 1 ))
    local _burn_saved_ctx="${LLAMA_N_CTX:-${_ctx:-4096}}"
    if (( _br_attempt_ref > 1 )) && [[ -n "${_ctx:-}" ]]
    then
        local _burn_reduced_ctx=$(( _ctx / (2 ** (_br_attempt_ref - 1)) ))
        [[ "$_burn_reduced_ctx" -lt 4096 ]] && _burn_reduced_ctx=4096
        export LLAMA_N_CTX="$_burn_reduced_ctx"
        printf '%s\n' "${C_Dim}[API Recover]${C_Reset} Step-down ctx: ${_ctx} \xe2\x86\x92 ${_burn_reduced_ctx} (attempt ${_br_attempt_ref})"
    fi
    if __model_use "$_burn_num" >/tmp/burn_transport_recover_use.log 2>&1
    then
        local _rw
        for (( _rw=0; _rw < _retry_health_wait; _rw++ ))
        do
            if __llm_is_healthy
            then
                printf '%s\n' "${C_Dim}[API Recover]${C_Reset} Model recovered; retrying request."
                break
            fi
            sleep 1
        done
    fi
    # Restore original ctx after the recovery attempt so subsequent
    # health checks and retries use the configured value.
    export LLAMA_N_CTX="$_burn_saved_ctx"
    return 0
}

# ---------------------------------------------------------------------------
# __burn_report_result <response> <curl_rc> <timeout> <attempt> <max_attempts>
#                      <transport_history> <start_ns> <end_ns> <bench_tokens>
# The post-request half of burn: classify the transport outcome, compute TPS over
# DELIVERED tokens (counter-inflation guard), print the result and spec-decode
# line, then persist the rate and read it back.  Returns non-zero on any failure.
# ---------------------------------------------------------------------------
function __burn_report_result() {
    local response="$1" curl_rc="$2" request_timeout="$3" attempt="$4" max_attempts="$5"
    local transport_history="$6" start_ns="$7" end_ns="$8" bench_tokens="$9"
    if (( curl_rc == 28 ))
    then
        printf '%s\n' \
            "${C_Warning}[API Timeout]${C_Reset} No response within ${request_timeout}s "\
    "(model likely still computing, not necessarily crashed)."
        return 1
    fi
    if (( curl_rc != 0 ))
    then
        [[ -n "$transport_history" ]] && transport_history+=","
        [[ -n "${curl_rc:-}" ]] && transport_history+="$curl_rc"
        printf '%s\n' "${C_Error}[API Transport Error]${C_Reset} curl exit ${curl_rc} while calling local server (attempts: ${attempt}/${max_attempts}; rc history: ${transport_history:-$curl_rc})."
        return 1
    fi

    if [[ -z "$response" ]]
    then
        printf '%s\n' "${C_Error}[API Error]${C_Reset} Empty response from local server."
        return 1
    fi

    # Check for HTTP-level error in response body
    local err_msg
    # swallow-ok: non-JSON or error-less response yields empty err_msg, which the test below treats as "no API error"
    err_msg=$(printf '%s' "$response" | jq -r '.error.message // empty' 2>/dev/null)
    if [[ -n "$err_msg" ]]
    then
        printf '%s\n' "${C_Warning}[API Status]${C_Reset} $err_msg"
        return 1
    fi

    local elapsed_ms=$(( (end_ns - start_ns) / 1000000 ))
    local elapsed_s=$(( elapsed_ms / 1000 ))
    local elapsed_dec=$(( (elapsed_ms % 1000) / 100 ))

    # Prefer server-reported completion_tokens; fall back to word count
    local tokens
    # swallow-ok: non-JSON response yields 0 via // 0, which triggers the word-count fallback below
    tokens=$(printf '%s' "$response" | jq -r '.usage.completion_tokens // 0' 2>/dev/null)
    if (( tokens == 0 ))
    then
        # swallow-ok: same non-JSON fallback — wc -w on empty input yields 0 tokens
        tokens=$(printf '%s' "$response" | jq -r '.choices[0].message.content // ""' 2>/dev/null | wc -w)
    fi

    # SPEC-DEC-003: counter-inflation guard.  With speculative decoding,
    # usage.completion_tokens counts accepted final-block tokens discarded at
    # the max_tokens limit, inflating TPS.  Report TPS over DELIVERED tokens
    # (capped at the requested output budget).
    local requested_max=1500
    [[ "$bench_tokens" =~ ^[0-9]+$ ]] && requested_max="$bench_tokens"
    local delivered_tokens="$tokens"
    (( delivered_tokens > requested_max )) && delivered_tokens="$requested_max"

    local tps_int=0 tps_dec=0
    if (( elapsed_ms > 0 && delivered_tokens > 0 ))
    then
        local tps_x10=$(( delivered_tokens * 10000 / elapsed_ms ))
        tps_int=$(( tps_x10 / 10 ))
        tps_dec=$(( tps_x10 % 10 ))
    fi

    if [[ -z "${__BENCH_MODE:-}" ]]
    then
        printf '%s\n' "${C_Dim}Hint: If inference was slow, first run \"wake\" to lock WDDM state.${C_Reset}"
    fi
    printf '%s\n' \
        "${C_Success}Burn complete: ${tps_int}.${tps_dec} tps" \
        "(${delivered_tokens} tokens delivered in ${elapsed_s}.${elapsed_dec}s)${C_Reset}"

    # SPEC-DEC-003: report acceptance length + block size when the server ran
    # with speculative decoding enabled (the log carries one stats line per
    # completed request).
    local _sd_rate _sd_acc _sd_gen _sd_len _sd_present
    IFS='|' read -r _sd_rate _sd_acc _sd_gen _sd_len _sd_present \
        <<< "$(__spec_decode_stats "$LLM_LOG_FILE")"
    if [[ "$_sd_present" == "yes" ]]
    then
        local _sd_block
        _sd_block=$(__spec_block_size)
        printf '%s\n' \
            "${C_Dim}spec-decode: acceptance len ${_sd_len} (rate ${_sd_rate}, ${_sd_acc}/${_sd_gen} accepted/drafted, block ${_sd_block})${C_Reset}"
    fi

    # The measured rate belongs to the RUNTIME, not the registry.  Field 17 is the
    # autotune's CERTIFICATION, and this path used to overwrite it after every request:
    # measured 2026-09-16, a 25-row bench rewrote every benched row's tps, so a
    # validation that compared the bench against "the recorded value" was comparing a
    # number with itself.  LLM_TPS_CACHE / LAST_TPS is where the last observed rate
    # lives — the registry keeps what the autotune certified.
    local _burn_tps="${tps_int}.${tps_dec} tps"
    echo "$_burn_tps" > "${LLM_TPS_CACHE}.tmp" && mv "${LLM_TPS_CACHE}.tmp" "$LLM_TPS_CACHE"

    # The rate is claimed as measured only if the cache actually holds it.  The write
    # above can return 0 while the file holds something else (a concurrent run, a tmp
    # race), and a measurement nobody persisted is not a measurement.
    if ! __burn_tps_cache_holds "$_burn_tps"; then
        __tac_info "TPS cache" "[read-back FAILED — the measured rate is not in $LLM_TPS_CACHE]" "$C_Error"
        return 1
    fi

    [[ -f "$LLM_TPS_CACHE" ]] && LAST_TPS=$(< "$LLM_TPS_CACHE")
    return 0
}

# ---------------------------------------------------------------------------
# __burn_resolve_timeout — echo "<request_timeout>|<num>|<ctx>" for the active
# model.  The pointer holds the model FILE name, so the row is resolved by file
# (the number form would pick up another model's size/gpu-layers — and so a
# wrong request timeout — after a rescan).
# ---------------------------------------------------------------------------
function __burn_resolve_timeout() {
    local request_timeout=360
    if [[ -f "$ACTIVE_LLM_FILE" && -f "$LLM_REGISTRY" ]]
    then
        local _burn_file _burn_entry _burn_gpu _burn_size _burn_num="" _ctx=""
        _burn_file=$(< "$ACTIVE_LLM_FILE")
        # swallow-ok: an unregistered active file yields no entry, and the timeout helper keeps its default below
        _burn_entry=$(__llm_registry_entry_by_file "$_burn_file" 2>/dev/null || true)
        if [[ -n "$_burn_entry" ]]
        then
            # Field POSITIONS matter: 1=#, 2=name, 3=file, 4=size_gb, 5=quant_cache,
            # 6=arch, 7=gpu_layers, 8=gguf_ctx, 9=ctx, 10=threads.  This read used to name
            # 11 variables for fields 4-11, so from the fifth onward every one was off by
            # one: the timeout helper was handed ctx as gpu_layers and quant_cache as arch,
            # which silently disabled its CPU-only and qwen35 branches (fixed 2026-09-17).
            local _name _file _qc _arch _threads _batch _ubatch
            IFS='|' read -r _burn_num _name _file _burn_size _qc _arch _burn_gpu _gguf_ctx _ctx _threads _batch _ubatch <<< "$_burn_entry"
            request_timeout=$(__llm_burn_request_timeout "${_burn_size:-0G}" "${_burn_gpu:-0}" "${_arch:-}" "${__BENCH_MODE:-}")
        fi
    fi
    printf '%s|%s|%s\n' "$request_timeout" "${_burn_num:-}" "${_ctx:-}"
}

# ---------------------------------------------------------------------------
# __burn_retry_settings — echo "<max_attempts> <health_wait> <settle_sec>",
# validated.  Bench mode gets more attempts than the interactive default.
# ---------------------------------------------------------------------------
function __burn_retry_settings() {
    local max_attempts="${LLM_BURN_MAX_ATTEMPTS:-}"
    local retry_health_wait="${LLM_BURN_RETRY_HEALTH_WAIT:-30}"
    local retry_settle_sec="${LLM_BURN_RETRY_SETTLE_SEC:-2}"
    if [[ ! "$max_attempts" =~ ^[0-9]+$ ]]
    then
        if [[ -n "${__BENCH_MODE:-}" ]]
        then
            max_attempts=4
        else
            max_attempts=3
        fi
    fi
    (( max_attempts < 1 )) && max_attempts=1
    [[ "$retry_health_wait" =~ ^[0-9]+$ ]] || retry_health_wait=30
    (( retry_health_wait < 1 )) && retry_health_wait=1
    [[ "$retry_settle_sec" =~ ^[0-9]+$ ]] || retry_settle_sec=2
    (( retry_settle_sec < 0 )) && retry_settle_sec=0
    printf '%s %s %s\n' "$max_attempts" "$retry_health_wait" "$retry_settle_sec"
}

# ---------------------------------------------------------------------------
# burn — Stress test the local LLM with a ~1300 token physics prompt.
# Uses non-streaming request with accurate server-reported completion_tokens.
# Pure bash + curl + jq with nanosecond timing.
# ---------------------------------------------------------------------------
function burn() {
    __require_llm || return 1
    if [[ -z "${__BENCH_MODE:-}" ]]
    then
        __tac_header "HARDWARE BURN-IN STRESS TEST"
    fi

    # Wait for the model to finish loading before sending the completion request.
    # The port may be open (passes __require_llm) but the server returns 503
    # "Loading model" while the GGUF memory-map completes (up to 90s for CPU).
    __burn_wait_ready || return 1

    local bench_tokens="${LLM_BENCH_BURN_TOKENS:-768}"
    [[ "$bench_tokens" =~ ^[0-9]+$ ]] || bench_tokens=768
    (( bench_tokens < 128 )) && bench_tokens=128
    printf '%s\n' "${C_Dim}Testing: ~${bench_tokens} token synthetic physics response...${C_Reset}"
    printf '%s\n' "${C_Highlight}Processing ....${C_Reset}"

    local prompt="Explain the complete theory of special relativity"
    prompt+=" in extreme detail, including the mathematical"
    prompt+=" derivations for time dilation."

    # Non-streaming request — curl + jq, with bash nanosecond timing.
    # Bench mode uses deterministic sampling to make cross-run TPS comparisons
    # less sensitive to random token path variation.
    local payload
    payload=$(__burn_build_payload "$bench_tokens" "$prompt")

    local request_timeout _burn_num _ctx
    IFS='|' read -r request_timeout _burn_num _ctx <<< "$(__burn_resolve_timeout)"

    local start_ns end_ns response curl_rc
    local transport_history=""
    local attempt=1
    local max_attempts="" retry_health_wait="" retry_settle_sec=""
    IFS=' ' read -r max_attempts retry_health_wait retry_settle_sec <<< "$(__burn_retry_settings)"
    local _burn_recovery_attempt=0
    while true
    do
        start_ns=$(date +%s%N)
        response=$(curl -sS --max-time "$request_timeout" "$(__llm_chat_url)" \
            -H "Content-Type: application/json" \
            -d "$payload" 2>/dev/null) # swallow-ok: curl stderr is transport error; curl_rc carries it
        curl_rc=$?
        end_ns=$(date +%s%N)

        # Retry transient transport issues (e.g. brief server restart/socket
        # reset) to improve benchmark fairness and reduce false negatives.
        if (( curl_rc != 0 && curl_rc != 28 && attempt < max_attempts ))
        then
            [[ -n "$transport_history" ]] && transport_history+=","
            transport_history+="$curl_rc"
            local _retry_msg
            local _next_attempt=$(( attempt + 1 ))
            _retry_msg="${C_Dim}[API Retry]${C_Reset} Transport error (curl ${curl_rc}); "
            _retry_msg+="request ${attempt}/${max_attempts}; waiting up to ${retry_health_wait}s before retry ${_next_attempt}/${max_attempts}..."
            printf '%s\n' \
                "$_retry_msg"
            if [[ -n "${__BENCH_MODE:-}" ]] && [[ "$bench_tokens" =~ ^[0-9]+$ ]] && (( bench_tokens > 128 ))
            then
                local _retry_tokens=$(( bench_tokens / 2 ))
                (( _retry_tokens < 128 )) && _retry_tokens=128
                if (( _retry_tokens < bench_tokens ))
                then
                    bench_tokens=$_retry_tokens
                    payload=$(__burn_build_payload "$bench_tokens" "$prompt")
                    printf '%s\n' "${C_Dim}[API Retry]${C_Reset} Retrying with ${bench_tokens} tokens after transient failure."
                fi
            fi
            local _rh
            local _healthy=0
            for (( _rh=0; _rh < retry_health_wait; _rh++ ))
            do
                if __llm_is_healthy
                then
                    _healthy=1
                    # Pre-flight a tiny completion to confirm the slot is actually
                    # ready (WSL2: /health can return OK before the model slot can
                    # serve completions).  No-op outside bench mode.
                    __burn_preflight_slot
                    if (( retry_settle_sec > 0 ))
                    then
                        sleep "$retry_settle_sec"
                    fi
                    break
                fi
                sleep 1
            done

            # If readiness never recovered during wait, attempt one active-model
            # restart as auto-recovery before consuming remaining retries.
            if (( _healthy == 0 ))
            then
                printf '%s\n' "${C_Dim}[API Retry]${C_Reset} Server still unhealthy after ${retry_health_wait}s."

                if [[ "${LLM_BURN_AUTO_RECOVER:-1}" == "1" ]] \
                    && [[ -n "${_burn_num:-}" && "${_burn_num:-}" =~ ^[0-9]+$ ]]
                then
                    __burn_recover_model "$_burn_num" "${_ctx:-}" "$retry_health_wait" _burn_recovery_attempt
                fi
            fi

            attempt=$(( attempt + 1 ))
            continue
        fi

        # Retry once if server returned 503 "Loading model" (readiness race:
        # /health reports ok before the model slot is fully ready to serve).
        if (( curl_rc == 0 && attempt < max_attempts ))
        then
            local _loading_msg
            # swallow-ok: non-JSON response yields empty, which simply does not match the Loading pattern below
            _loading_msg=$(printf '%s' "$response" | jq -r '.error.message // empty' 2>/dev/null)
            if [[ "$_loading_msg" == *[Ll]oading* ]]
            then
                local _loading_retry_msg
                _loading_retry_msg="${C_Dim}[API Retry]${C_Reset} Server still loading "
                _loading_retry_msg+="(\"${_loading_msg}\"); waiting up to 30s..."
                printf '%s\n' \
                    "$_loading_retry_msg"
                local _lw
                for (( _lw=0; _lw < 30; _lw++ ))
                do
                    if __llm_is_healthy; then
                        sleep 3
                        break
                    fi
                    sleep 1
                done
                attempt=$(( attempt + 1 ))
                continue
            fi
        fi

        break
    done

    __burn_report_result "$response" "$curl_rc" "$request_timeout" "$attempt" \
        "$max_attempts" "$transport_history" "$start_ns" "$end_ns" "$bench_tokens"
}

# ---------------------------------------------------------------------------
# explain — Ask the local LLM to explain the last command run in the terminal.
# Uses `fc -ln -2 -2` instead of history parsing for reliability with HISTCONTROL.
# ---------------------------------------------------------------------------
function explain() {
    local last_cmd
    # swallow-ok: fc failing (no history in this shell) yields empty, which the NO PREVIOUS COMMAND branch below reports
    last_cmd=$(fc -ln -2 -2 2>/dev/null | sed 's/^\s*//')
    if [[ -z "$last_cmd" ]]
    then
        __tac_line "Explain" "[NO PREVIOUS COMMAND FOUND]" "$C_Warning"
        return 1
    fi
    __llm_stream "Explain this bash command and diagnose any potential errors:\n$last_cmd"
}

# ---------------------------------------------------------------------------
# wtf_repl — Ask the local LLM to explain a tool or concept (toggle mode).
# Type a topic, get an explanation, then type another. 'end-chat' or Ctrl-C to exit.
# Aliased as 'wtf:' in section 3.
# ---------------------------------------------------------------------------
function wtf_repl() {
    local initial="$*"
    __require_llm || return 1

    # Trap Ctrl-C so it breaks the loop cleanly (exit 0, no error badge)
    trap 'echo; trap - INT; return 0' INT

    # If called with args, handle the first query then enter the loop
    if [[ -n "$initial" ]]
    then
        __llm_stream "Explain how to use the following tool or concept:\n$initial"
    fi
    printf '%s\n' "${C_Dim}wtf: mode - type a topic (or 'end-chat' / Ctrl-C to exit)${C_Reset}"
    while true
    do
        local topic
        read -r -e -p "${C_Highlight}wtf: ${C_Reset}" topic || break
        [[ -z "$topic" ]] && continue
        [[ "$topic" == "end-chat" ]] && break
        __llm_stream "Explain how to use the following tool or concept:\n$topic"
    done

    trap - INT
}

# ---------------------------------------------------------------------------
# __llm_sse_core — Shared SSE streaming engine for all LLM functions.
# Called by __llm_stream (one-shot prompts) and __llm_chat_send (multi-turn).
# Pure bash + curl + jq. Posts payload to llama.cpp OpenAI-compatible API,
# streams SSE delta chunks, computes TPS, caches metrics.
# Sets __LAST_LLM_RESPONSE with the full response text.
# Usage: __llm_sse_core "$json_payload"
# ---------------------------------------------------------------------------
function __llm_sse_core() {
    local payload="$1"
    __LAST_LLM_RESPONSE=""

    local start_ns
    start_ns=$(date +%s%N)
    local chunk_count=0
    local server_tokens=0
    local response_text=""

    while IFS= read -r line
    do
        [[ "$line" != data:* ]] && continue
        local payload_data="${line#data: }"
        [[ "$payload_data" == "[DONE]" ]] && break

        local content
        # swallow-ok: a non-data or non-JSON SSE line yields empty content, which the -n test below skips
        content=$(printf '%s' "$payload_data" | jq -r '.choices[0].delta.content // empty' 2>/dev/null)
        if [[ -n "$content" ]]
        then
            printf '%s' "$content"
            response_text+="$content"
            ((++chunk_count))
        fi

        local srv_tok
        # swallow-ok: a chunk without usage yields empty, which the -n test below skips — server_tokens keeps its prior value
        srv_tok=$(printf '%s' "$payload_data" | jq -r '.usage.completion_tokens // empty' 2>/dev/null)
        [[ -n "$srv_tok" && "$srv_tok" != "null" ]] && server_tokens=$srv_tok
    done < <(curl -s --no-buffer --max-time 300 -X POST "$(__llm_chat_url)" \
        -H "Content-Type: application/json" \
        -d "$payload" 2>/dev/null | tr -d '\r') # swallow-ok: stream ends early; chunk_count covers tokens

    local end_ns
    end_ns=$(date +%s%N)
    local elapsed_ms=$(( (end_ns - start_ns) / 1000000 ))
    local tokens=$server_tokens
    if (( tokens == 0 ))
    then
        tokens=$chunk_count
    fi

    if (( tokens > 0 && elapsed_ms > 0 ))
    then
        local tps_x10=$(( tokens * 10000 / elapsed_ms ))
        local tps_int=$(( tps_x10 / 10 ))
        local tps_dec=$(( tps_x10 % 10 ))
        local elapsed_s=$(( elapsed_ms / 1000 ))
        printf '\n%s(%s.%s tps)%s\n' "$C_Dim" "$tps_int" "$tps_dec" "$C_Reset"
        # Runtime only — see the note on the other burn site: the certification in
        # registry field 17 is the autotune's, and this path must not overwrite it.
        echo "${tps_int}.${tps_dec} tps" > "${LLM_TPS_CACHE}.tmp" && mv "${LLM_TPS_CACHE}.tmp" "$LLM_TPS_CACHE"
    else
        echo
    fi

    [[ -f "$LLM_TPS_CACHE" ]] && LAST_TPS=$(< "$LLM_TPS_CACHE")
    __LAST_LLM_RESPONSE="$response_text"
}

# ---------------------------------------------------------------------------
# __llm_stream — SSE streaming helper for explain / wtf / chat.
# Usage: __llm_stream "prompt text" [show_header: 1|0] [messages_json]
#   If messages_json is provided (a valid JSON array), it is sent directly
#   instead of wrapping prompt in a single user message. This enables
#   multi-turn conversation history for local_chat.
# MODULARISATION NOTE: writes LLM_TPS_CACHE, read by tactical_dashboard.
# ---------------------------------------------------------------------------
function __llm_stream() {
    local prompt="$1"
    local show_header="${2:-1}"
    local messages_json="${3:-}"
    __require_llm || return 1

    local payload
    if [[ -n "$messages_json" ]]
    then
        payload=$(jq -n --argjson msgs "$messages_json" '{messages: $msgs, stream: true}')
    else
        payload=$(jq -n --arg p "$prompt" '{messages: [{role: "user", content: $p}], stream: true}')
    fi

    (( show_header == 1 )) && printf '\n%s\n\n' "${C_Highlight}AI Analysis:${C_Reset}"

    __llm_sse_core "$payload"
}

# ---------------------------------------------------------------------------
# __llm_chat_send — Send a message with conversation history to the local LLM.
# Usage: __llm_chat_send "user message" "messages_json_array"
#   Returns: the assistant's response text is captured via __LAST_LLM_RESPONSE.
# ---------------------------------------------------------------------------
function __llm_chat_send() {
    local user_msg="$1"
    local messages_json="$2"
    __require_llm || return 1

    local payload
    payload=$(jq -n --argjson msgs "$messages_json" '{messages: $msgs, stream: true}')

    __llm_sse_core "$payload"
}

# ---------------------------------------------------------------------------
# local_chat — Interactive chat REPL with multi-turn conversation history.
# Accumulates user and assistant messages so the LLM has context of the full
# conversation. First argument (if any) becomes the opening message.
# Type 'end-chat' or press Ctrl-C to return to the shell.
# Aliased as 'chat:' in scripts/04-aliases.sh.  (This comment said 'chatl'; there
# has been no such alias for some time, and the README's command table repeated the
# stale name as if it were the command.)
# ---------------------------------------------------------------------------
function local_chat() {
    __require_llm || return 1

    # Trap Ctrl-C: clean up nested function, restore trap, exit cleanly
    # swallow-ok: the function may already be unset on a second Ctrl-C; unset's failure inside the trap must not mask the clean exit
    trap 'echo; unset -f __send_chat_msg 2>/dev/null; trap - INT; return 0' INT

    # Conversation history as a JSON array string
    local history='[]'

    # __send_chat_msg is a nested (dynamic-scoped) function that captures
    # the 'history' local variable from local_chat's scope. This works because
    # bash uses dynamic scoping — nested functions inherit the caller's locals.
    # It will break if extracted to file scope without passing history by reference.
    function __send_chat_msg() {
        local user_msg="$1"
        # Append user message to history
        history=$(printf '%s' "$history" \
            | jq --arg m "$user_msg" '. + [{role: "user", content: $m}]')
        echo
        __llm_chat_send "$user_msg" "$history"
        # Append assistant response to history
        if [[ -n "$__LAST_LLM_RESPONSE" ]]
        then
            history=$(printf '%s' "$history" \
                | jq --arg m "$__LAST_LLM_RESPONSE" \
                '. + [{role: "assistant", content: $m}]')
        fi
    }

    local initial="$*"
    # If called with an initial prompt, send it first
    if [[ -n "$initial" ]]
    then
        __send_chat_msg "$initial"
    fi
    printf '%s\n' "${C_Dim}chat: mode - type a message (or 'end-chat' / 'save' / Ctrl-C to exit)${C_Reset}"
    while true
    do
        local msg
        echo
        read -r -e -p "${C_Highlight}chat: ${C_Reset}" msg || break
        [[ -z "$msg" ]] && continue
        [[ "$msg" == "end-chat" ]] && break
        if [[ "$msg" == "save" ]]
        then
            local save_file
            save_file="$HOME/chat_$(date +%Y%m%d_%H%M%S).json"
            # swallow-ok: a failed jq/write yields the Failed to save branch on the next line — the status is the answer
            printf '%s' "$history" | jq '.' > "$save_file" 2>/dev/null \
                && printf '%s\n' "${C_Success}Saved to $save_file${C_Reset}" \
                || printf '%s\n' "${C_Error}Failed to save${C_Reset}"
            continue
        fi
        __send_chat_msg "$msg"
    done

    unset -f __send_chat_msg
    trap - INT
}

# ---------------------------------------------------------------------------
# chat-context — Feed a file as context then ask the local LLM about it.
# Usage: chat-context <file> "question about this file"
# The file content is prepended as context to the user's question.
# ---------------------------------------------------------------------------
function chat-context() {
    if [[ -z "$1" ]]
    then
        printf '%s\n' "${C_Dim}Usage:${C_Reset} chat-context <file> \"question about this file\""
        return 1
    fi
    local file="$1"; shift
    local question="$*"
    if [[ ! -f "$file" ]]
    then
        __tac_info "File" "[NOT FOUND: $file]" "$C_Error"
        return 1
    fi
    __require_llm || return 1
    # Cap file content to stay within context window (configurable via env)
    local max_chars="${CHAT_CONTEXT_MAX:-16000}"
    local content
    content=$(head -c "$max_chars" "$file")
    local prompt="Here is the content of '$file':\n\n\`\`\`\n${content}\n\`\`\`\n\n${question:-Explain this file.}"
    __llm_stream "$prompt"
}

# ---------------------------------------------------------------------------
# chat-pipe — Pipe stdin as context and ask the local LLM about it.
# Usage: cat error.log | chat-pipe "What's wrong here?"
# ---------------------------------------------------------------------------
function chat-pipe() {
    __require_llm || return 1
    local ctx
    ctx=$(cat)
    if [[ -z "$ctx" ]]
    then
        __tac_info "stdin" "[EMPTY - pipe some content]" "$C_Error"
        return 1
    fi
    local question="${*:-Explain this.}"
    __llm_stream "${ctx}\n\n${question}"
}
# end of file






# end of file

# end of file
