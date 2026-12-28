#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 16
#   v16 (2026-12-28): document exit 2 (unknown arg) and exit 3 (server failed) (§18.3 9.7).
#   v15 (2026-12-19): heavy-job entry is class-aware — pass through only
#     inside a measure session (legacy HEAVY_JOB_HELD=1 reads as measure);
#     inside batch/serve it re-execs through `heavy-job --class measure`,
#     which takes the missing lock or refuses measure-inside-serve (exit 4).
#   v14 (2026-11-18): classify all remaining swallow sites so spec-decode-bench.sh has zero
#   unclassified swallows in tools/contracts-swallows-baseline.tsv.
#   v13 (2026-10-02): the profile modules are loaded through the shared sub-module loader,
#   which reports a missing/failing module instead of swallowing it (card f5bf87bc).
#   v12 (2026-10-01): routes through bin/heavy-job so at most one saturating job runs on
#   the box at a time — see the serialisation prologue after `set -uo pipefail`.
#===============================================================================
# spec-decode-bench.sh — Per-prompt speculative-decoding acceptance bench.
#
# SPEC-DEC-003/006: measures ACCEPTANCE LENGTH (accepted draft tokens per
# round + 1), acceptance rate, and block size PER PROMPT over the real
# workload distribution — legal-RAG and agentic-tool-call prompts — instead
# of physics/chat burn prompts, so block-size tuning (SPEC-DEC-004 autotune)
# is driven by acceptance-length data from the actual workload.
#
# The active model server (started via `model`/`__model_use`, or already
# running on $LLM_PORT) must be launched with speculative decoding enabled
# (ngram or draft flags).  Each completed request appends one
# "draft acceptance = ..." stats line to $LLM_LOG_FILE; this script sends
# the prompts sequentially and attributes the new stats lines by request
# order.  TPS is de-inflated: usage.completion_tokens counts accepted
# final-block tokens discarded at max_tokens, so the reported tokens are
# capped at the requested budget (counter-inflation guard, SPEC-DEC-003).
#
# Usage:  spec-decode-bench.sh [--max-tokens N] [--set all|physics|legal|agentic]
#                           [--max-consecutive-errors N]
#   --set      prompt set (default all)
#   --max-tokens  output budget per prompt (default 256)
#   --max-consecutive-errors  stop after N consecutive case ERRORS (default 2;
#                             0 disables).  A case that errors is not data — a
#                             timeout, a dead server or an empty generation would
#                             otherwise be recorded as a zero and the bench would
#                             grind through every remaining prompt scoring zeros.
#                             A merely WRONG verdict is still data; this counts
#                             errors only.
#
# Exit: 0 ok; 1 general or pre-flight failure; 2 usage error; 3 aborted after
#       consecutive case errors.
#
# REF: "Speculative Decoding on CPUs — Nearly 4x Faster Token Generation
# with DFlash" (Intel, TDS 2026)
# https://towardsdatascience.com/speculative-decoding-on-cpus-nearly-4x-faster-token-generation-with-dflash/
#===============================================================================

set -uo pipefail

# ── Box-wide heavy-job serialisation (bin/heavy-job) ─────────────────────────
# At most ONE heavy job runs on this box at a time: two of them oversubscribe all
# 16 cores and starve every interactive turn (bin/heavy-job records the
# measurement).  Class-aware re-entrancy: only a measure session passes through; a
# batch/serve ancestor re-execs through heavy-job --class measure (below).  The path is resolved from this
# script's own location so the guard does not depend on ~/.local/bin being on PATH
# (a CI runner's PATH is not the box's).
if [[ "${HEAVY_JOB_HELD:-}" != "measure" && "${HEAVY_JOB_HELD:-}" != "1" ]]; then
    exec "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/heavy-job" --class measure \
        "${BASH:-bash}" "${BASH_SOURCE[0]}" "$@"
fi

_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$_SELF_DIR/.." || exit 1

# swallow-ok: env.sh failure is handled by the explicit error message and exit 1
source env.sh 2>/dev/null || { echo "Failed to source env.sh"; exit 1; }
# These are (re)loaded through the shared helper, which REPORTS a missing or failing
# file instead of swallowing it (card f5bf87bc): `source ... 2>/dev/null || true` used to
# discard both the error and the status.  01-constants and 11-llm-manager are also in the
# interactive module list (env.sh loads them); prompt-sets is a standalone library that
# is NOT in that list, so this is its primary load here.
# SPEC-DEC-006 prompt sets (AUTOTUNE-001: single source shared with
# autotune-model.sh's scoring payload — do not redefine prompts here).
__tac_source_submodules "$PWD/scripts" "spec-decode-bench" 01-constants 11-llm-manager prompt-sets

MAX_TOKENS=256
PROMPT_SET="all"
MAX_CONSECUTIVE_ERRORS=2
while [[ $# -gt 0 ]]; do
    case "$1" in
        --max-tokens) MAX_TOKENS="$2"; shift 2 ;;
        --set) PROMPT_SET="$2"; shift 2 ;;
        --max-consecutive-errors) MAX_CONSECUTIVE_ERRORS="$2"; shift 2 ;;
        # 2 = unknown CLI argument
        *) echo "Unknown arg: $1" >&2; exit 2 ;;
    esac
done
[[ "$MAX_TOKENS" =~ ^[0-9]+$ ]] && [[ $MAX_TOKENS -gt 0 ]] || MAX_TOKENS=256
[[ "$MAX_CONSECUTIVE_ERRORS" =~ ^[0-9]+$ ]] || MAX_CONSECUTIVE_ERRORS=2

# ── Prompt sets (SPEC-DEC-006) ───────────────────────────────────────────────
# Acceptance varies by content domain and collapses when the drafter's domain
# does not match the prompt; these are the investigator's real workloads.
# The arrays live in scripts/prompt-sets.sh (shared with autotune-model.sh).
# REF: DFlash TDS article, pitfall #7 (domain mismatch).

__resolve_prompt_set "$PROMPT_SET" || {
    echo "Unknown --set '$PROMPT_SET' (all|physics|legal|agentic)" >&2
    exit 1
}

# ── Pre-flight ───────────────────────────────────────────────────────────────
if ! __llm_is_healthy
then
    echo "No healthy llama-server on port ${LLM_PORT:-8081} — start a model first (model N) or launch with spec-decode flags." >&2
    exit 1
fi

local_url="http://127.0.0.1:${LLM_PORT:-8081}/v1/chat/completions"

# Snapshot the count of stats lines already in the log so per-prompt
# attribution only sees this run's requests.  grep -c prints "0" AND exits
# non-zero on no match, and prints nothing when the log is unreadable — both
# must collapse to a single integer or the later arithmetic fails.
# swallow-ok: an absent or empty log file yields 0 prior acceptance lines
before_count=$(grep -c 'draft acceptance = ' "$LLM_LOG_FILE" 2>/dev/null) || before_count=0

block_size=$(__spec_block_size)
printf 'spec-decode bench: %s prompts, max_tokens=%s, block size=%s\n' \
    "${#PROMPTS[@]}" "$MAX_TOKENS" "$block_size"

results_delivered=()
results_usage=()
results_tps=()
# Consecutive-error guard (Wayne's bench rule, 2026-09-10): after N consecutive
# case ERRORS, stop and diagnose rather than grind through the rest scoring
# zeros — the calme probe run burned hours producing a row that was an artifact.
consecutive_errors=0
last_error=""
for (( i = 0; i < ${#PROMPTS[@]}; i++ )); do
    name="${PROMPT_NAMES[$i]}"
    prompt="${PROMPTS[$i]}"
    payload=$(jq -n \
        --arg p "$prompt" \
        --argjson mt "$MAX_TOKENS" \
        '{messages: [{role: "system", content: "You are a legal analyst. Respond concisely."}, {role: "user", content: $p}], max_tokens: $mt, temperature: 0}')

    start_ns=$(date +%s%N)
    curl_rc=0
    # swallow-ok: curl exit code is captured in curl_rc and classified immediately below
    resp=$(curl -sS --max-time 300 "$local_url" -H "Content-Type: application/json" -d "$payload" 2>/dev/null) || curl_rc=$?
    end_ns=$(date +%s%N)
    elapsed_ms=$(( (end_ns - start_ns) / 1000000 ))

    # Classify BEFORE recording anything: an errored case must never be scored.
    tokens_usage=""
    _err=""
    if (( curl_rc != 0 )); then
        _err="request failed (curl exit ${curl_rc} — 300s max-time elapsed, or the server is down)"
    elif [[ -z "$resp" ]]; then
        _err="empty response body"
    else
        # swallow-ok: malformed JSON yields empty tokens_usage, which the numeric check below flags as an error
        tokens_usage=$(printf '%s' "$resp" | jq -r '.usage.completion_tokens // empty' 2>/dev/null)
        if ! [[ "$tokens_usage" =~ ^[0-9]+$ ]]; then
            _err="no numeric usage.completion_tokens in the response (not a completion?)"
        elif (( tokens_usage == 0 )); then
            _err="empty generation (completion_tokens = 0)"
        fi
    fi

    if [[ -n "$_err" ]]; then
        consecutive_errors=$((consecutive_errors + 1))
        last_error="prompt '${name}': ${_err}"
        printf '  case %s/%s ERROR (%s consecutive): %s\n' \
            "$((i + 1))" "${#PROMPTS[@]}" "$consecutive_errors" "$_err" >&2
        results_delivered[i]="-"
        results_usage[i]="-"
        results_tps[i]="-"
        if (( MAX_CONSECUTIVE_ERRORS > 0 && consecutive_errors >= MAX_CONSECUTIVE_ERRORS )); then
            printf '\nABORTED after %s consecutive case errors (threshold %s); %s prompt(s) not run.\n' \
                "$consecutive_errors" "$MAX_CONSECUTIVE_ERRORS" \
                "$(( ${#PROMPTS[@]} - i - 1 ))" >&2
            printf 'Last error: %s\n' "$last_error" >&2
            printf 'Nothing is recorded, rather than a row of zeros. Diagnose first:\n' >&2
            printf '  model status --plain          # is the server up and healthy?\n' >&2
            printf '  grep -c "draft acceptance" %s   # is speculative decoding enabled?\n' \
                "${LLM_LOG_FILE:-/dev/shm/llama-server.log}" >&2
            # 3 = ephemeral llama-server failed to start
            exit 3
        fi
        continue
    fi
    consecutive_errors=0

    delivered=$tokens_usage
    (( delivered > MAX_TOKENS )) && delivered=$MAX_TOKENS
    tps=0
    if (( elapsed_ms > 0 && delivered > 0 )); then
        tps=$(awk -v t="$delivered" -v ms="$elapsed_ms" 'BEGIN { printf "%.1f", t * 1000 / ms }')
    fi
    results_delivered[i]="$delivered"
    results_usage[i]="$tokens_usage"
    results_tps[i]="$tps"
done

# ── Acceptance stats: pair new stats lines with prompts by request order ─────
# swallow-ok: an absent or unmatched log yields 0 lines, which triggers the mismatch note below
after_count=$(grep -c 'draft acceptance = ' "$LLM_LOG_FILE" 2>/dev/null) || after_count=0
new_count=$(( after_count - before_count ))
if (( new_count != ${#PROMPTS[@]} )); then
    # With the counts unequal a missing stats line would silently re-label
    # every later prompt, so no per-prompt table is rendered at all.
    printf '\nnote: %s/%s requests have acceptance stats — per-prompt acceptance table skipped (cannot attribute by order; is spec-decode enabled?)\n' \
        "$new_count" "${#PROMPTS[@]}"
fi

# Re-run the table with acceptance data — only when every prompt has a line.
if (( new_count > 0 )) && (( new_count == ${#PROMPTS[@]} )); then
    # swallow-ok: new_count > 0 already verified that the log exists and contains matching lines
    mapfile -t stat_lines < <(grep 'draft acceptance = ' "$LLM_LOG_FILE" 2>/dev/null | tail -n "$new_count")
    printf '\n%-44s %10s %8s %6s %8s %8s\n' "prompt" "accept_len" "rate" "block" "tps" "tok(del/use)"
    for (( i = 0; i < ${#PROMPTS[@]}; i++ )); do
        name="${PROMPT_NAMES[$i]}"
        if (( i < ${#stat_lines[@]} )); then
            _line="${stat_lines[$i]}"
            # draft acceptance = RATE (  N accepted /  M generated), mean len =  LEN
            _rate=$(sed -E 's/draft acceptance = ([0-9.]+).*/\1/' <<< "$_line")
            _len=$(sed -E 's/.*mean len = *([0-9.]+).*/\1/' <<< "$_line")
            printf '%-44s %10s %8s %6s %8s %8s\n' \
                "$name" "$_len" "$_rate" "$block_size" \
                "${results_tps[$i]}" "${results_delivered[$i]}/${results_usage[$i]}"
        else
            printf '%-44s %10s %8s %6s %8s %8s\n' \
                "$name" "-" "-" "$block_size" \
                "${results_tps[$i]}" "${results_delivered[$i]}/${results_usage[$i]}"
        fi
    done
fi

# end of file
