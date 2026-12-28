#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 15
#   v15 (2026-12-28): document 2 usage exit 2 codes (§18.3 9.7).
#   v14 (2026-12-22): set -e added to the strict options — the sweep's fallible
#     calls are guarded (aggregate_throughput via ||, launches inside its own
#     error-handled body), so an unexpected failure now stops the run.
#   v12 (2026-12-04): the row read binds gguf_ctx (8) so ctx and the spec columns it
#     reads shift one place right.
#   v11 (2026-11-18): respect the host profile's thread ceiling via __llm_thread_cap
#   instead of hardcoding the i9-12900HK 6-thread cap on homogeneous arm64 hosts.
#   v10 (2026-11-18): the default port is THIS box's (LLM_SERVICE_PORT from the profile),
#   not 18083 — the XPS's CUDA 3B lane, which names nothing on the ASUS.  8081 is
#   llama.cpp's own default and is box-neutral when no profile is loaded.
#   v9 (2026-11-01): the LLAMA_SERVER_BIN fallback names build-cuda/, not build/ — this
#   box has no build/ tree, so an unset environment pointed the measurement at a
#   nonexistent binary.  Same defect as bin/llama-cuda-server.
#   v8 (2026-10-02): prompt-sets is loaded through the shared sub-module loader, which
#   reports a missing/failing module instead of swallowing it (card f5bf87bc).
#===============================================================================
# spec_dec_crossover.sh — SPEC-DEC-005 concurrency crossover measurement.
#
# Measures the parallel level at which speculative decoding flips from a net
# gain to a net loss (the "crossover"): for each parallel slot count, launch
# llama-server with spec-decode ON (ngram block B) and OFF, fire N concurrent
# completions of the legal-RAG prompt set, and compare aggregate
# delivered-token throughput (SPEC-DEC-003 de-inflation: min(usage.completion
# _tokens, max_tokens) per request).  The crossover is the smallest parallel
# where spec-OFF aggregate TPS >= spec-ON aggregate TPS.
#
# Procedure documented in investigator docs/spec-dec-policy.md
# ("Crossover measurement").  The (ctx, parallel) envelope from AUTOTUNE-004
# is the ceiling: launching --parallel P above the model's recorded envelope
# over-subscribes the 4 GB card, so the sweep stops at the envelope.
#
# Usage:
#   spec_dec_crossover.sh --model NUM [--block-size N] [--ctx N]
#       [--parallel-list "1 2 4"] [--requests N] [--max-tokens N]
#       [--port N] [--out PATH]
#
# REF: "Speculative Decoding on CPUs — Nearly 4x Faster Token Generation
# with DFlash" (Intel, TDS 2026)
# https://towardsdatascience.com/speculative-decoding-on-cpus-nearly-4x-faster-token-generation-with-dflash/
#===============================================================================

set -euo pipefail

_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$_SELF_DIR/.." || exit 1

MODEL=""
BLOCK_SIZE=16
CTX=""
PARALLEL_LIST="1 2 4"
REQUESTS=8
MAX_TOKENS=256
# THIS box's serving port, from the profile (LLM_SERVICE_PORT is exported by
# tools/host-profile.sh).  The old default was 18083 — the XPS's CUDA 3B lane — which
# names nothing on the ASUS.  8081 is llama.cpp's own default, box-neutral.
PORT="${LLM_SERVICE_PORT:-8081}"
OUT=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --model) MODEL="${2:-}"; shift 2 ;;
        --block-size) BLOCK_SIZE="${2:-16}"; shift 2 ;;
        --ctx) CTX="${2:-}"; shift 2 ;;
        --parallel-list) PARALLEL_LIST="${2:-}"; shift 2 ;;
        --requests) REQUESTS="${2:-8}"; shift 2 ;;
        --max-tokens) MAX_TOKENS="${2:-256}"; shift 2 ;;
        --port) PORT="${2:-18083}"; shift 2 ;;
        --out) OUT="${2:-}"; shift 2 ;;
        # 2 = unknown CLI argument
        *) echo "Unknown arg: $1" >&2; exit 2 ;;
    esac
done

# 2 = required --model argument missing
[[ -n "$MODEL" ]] || { echo "Error: --model NUM required" >&2; exit 2; }

# swallow-ok: env.sh failure is handled by the explicit error message and exit 1
source env.sh 2>/dev/null || { echo "Failed to source env.sh" >&2; exit 1; }
# Load the prompt sets through the shared helper, which REPORTS a missing or failing
# file instead of swallowing it (card f5bf87bc): `source ... 2>/dev/null || true` used
# to discard both the error and the status.  A failure here leaves PROMPTS_LEGAL empty,
# which the named warning below turns into the built-in fallback — the helper's report
# is what makes that fallback visible rather than silent.
__tac_source_submodules "$PWD/scripts" "spec_dec_crossover" 11d-llm-gpu prompt-sets

# swallow-ok: missing registry or unmatched row is handled by the explicit error and exit 1
ENTRY=$(grep "^${MODEL}|" "$LLM_REGISTRY" 2>/dev/null) || {
    echo "Error: Model #${MODEL} not found in registry" >&2; exit 1; }

IFS='|' read -r _num name file size _qc _arch gpu_layers _gguf_ctx _ctx _thr _ba _ub _pa _fi _be _mm _fa _tps _autotuned _isdef _vram _prefill _p2ctx _p2b _p2u _p2tps _p2pf _stype _sdmodel _snmax _sngl _sdevice _sacceptlen _workload _ttft _bctx _bmaxch _bavgpt <<< "$ENTRY"

MODEL_PATH="$LLAMA_MODEL_DIR/$file"
[[ -f "$MODEL_PATH" ]] || { echo "Error: File not found: $MODEL_PATH" >&2; exit 1; }

# Registry params (clamped to the host profile's LLAMA_THREAD_CAP via __llm_thread_cap).
TUNE_THREADS=$_thr
[[ "$TUNE_THREADS" =~ ^[0-9]+$ ]] || TUNE_THREADS=4
if declare -f __llm_thread_cap >/dev/null 2>&1; then
    TUNE_THREADS=$(__llm_thread_cap "$TUNE_THREADS")
else
    (( TUNE_THREADS > 6 )) && TUNE_THREADS=6
fi
BATCH=$_ba; U_BATCH=$_ub
[[ "$BATCH" =~ ^[0-9]+$ ]] || BATCH=1024
[[ "$U_BATCH" =~ ^[0-9]+$ ]] || U_BATCH=512
[[ -z "$CTX" ]] && CTX=$_ctx
[[ "$CTX" =~ ^[0-9]+$ ]] || { echo "Error: cannot resolve ctx for model $MODEL" >&2; exit 1; }
[[ "$BLOCK_SIZE" =~ ^[0-9]+$ ]] || BLOCK_SIZE=16
[[ "$REQUESTS" =~ ^[0-9]+$ ]] || REQUESTS=8
[[ "$MAX_TOKENS" =~ ^[0-9]+$ ]] || MAX_TOKENS=256

echo "spec-dec crossover — ${name} (${file}, ${size})"
echo "  ctx=${CTX} batch=${BATCH}/${U_BATCH} threads=${TUNE_THREADS} block=${BLOCK_SIZE}"
echo "  parallel list: ${PARALLEL_LIST}  requests/level: ${REQUESTS}  max_tokens: ${MAX_TOKENS}"

LLAMA_BIN="${LLAMA_SERVER_BIN:-$HOME/llama.cpp/build-cuda/bin/llama-server}"
# Dell tree is build/, ASUS build-cuda/: a fallback naming only one box's tree
# points at nothing on the other.  Prefer whichever actually exists.
if [[ ! -x "$LLAMA_BIN" && -x "$HOME/llama.cpp/build/bin/llama-server" ]]
then
    LLAMA_BIN="$HOME/llama.cpp/build/bin/llama-server"
fi
WORKDIR="/tmp/spec-crossover-$$"
mkdir -p "$WORKDIR"

# Prompt pool: the legal-RAG set (SPEC-DEC-006) — the investigator's real
# workload distribution for this measurement.
declare -a PROMPT_POOL=("${PROMPTS_LEGAL[@]:-}")
if [[ ${#PROMPT_POOL[@]} -eq 0 ]]; then
    echo "warning: scripts/prompt-sets.sh did not load — falling back to built-in legal prompts" >&2
    PROMPT_POOL=(
        "Analyse whether the employer engaged with the mediation process in good faith, citing the passages that support your verdict."
        "Does the respondent have a prima facie case for constructive dismissal? Assess each element against the evidence."
        "Weigh the causation evidence against the contributory-conduct evidence and determine the appropriate reduction."
        "Assess whether the PCP put the claimant at a particular disadvantage and whether the justification meets the proportionality test."
        "Interpret 'such other period as the tribunal considers reasonable' in the context of the ACAS early-conciliation extension."
    )
fi

# aggregate_throughput <parallel> <spec_flag> — fire REQUESTS concurrent
# completions, print "delivered|usage|elapsed_ms".
aggregate_throughput() {
    local _parallel="$1" _spec_on="$2"
    local _port="$PORT"
    local _log="$WORKDIR/server-p${_parallel}-spec${_spec_on}.log"
    local _pid=""

    # ── launch server ────────────────────────────────────────────────────────
    local -a spec_args=()
    if [[ "$_spec_on" == "1" ]]; then
        spec_args=(--spec-type ngram-mod \
            --spec-ngram-mod-n-max "$BLOCK_SIZE" \
            --spec-ngram-mod-n-min "$BLOCK_SIZE")
    fi
    local _ngl=999
    [[ "$gpu_layers" =~ ^[0-9]+$ ]] && _ngl="$gpu_layers"
    "$LLAMA_BIN" --model "$MODEL_PATH" --port "$_port" --host 127.0.0.1 \
        --ctx-size "$CTX" --batch-size "$BATCH" --ubatch-size "$U_BATCH" \
        --threads "$TUNE_THREADS" --n-gpu-layers "$_ngl" \
        --parallel "$_parallel" --fit off --flash-attn on --kv-offload \
        --cache-type-k q8_0 --cache-type-v q8_0 \
        "${spec_args[@]}" \
        > "$_log" 2>&1 &
    _pid=$!
    local _hw=0
    while [[ $_hw -lt 90 ]]; do
        sleep 1; _hw=$((_hw + 1))
        # swallow-ok: kill -0 tests process liveness; death is reported and returns 1
        kill -0 "$_pid" 2>/dev/null || { echo "server died at launch" >&2; return 1; }
        # swallow-ok: transient connection errors during startup polling are expected until healthy
        curl -sS --max-time 2 "http://127.0.0.1:$_port/health" 2>/dev/null | grep -q '"status":"ok"' && break
    done
    if [[ $_hw -ge 90 ]]; then
        echo "server failed to become healthy (parallel=$_parallel spec=$_spec_on)" >&2
        # swallow-ok: best-effort cleanup of timed-out child process
        kill -9 "$_pid" 2>/dev/null
        return 1
    fi
    # Pre-flight: one real completion (load may outlast /health).
    local _pf=0 _w=0 _pf_raw="" _pf_url="http://127.0.0.1:$_port/v1/chat/completions"
    local _pf_body='{"messages":[{"role":"user","content":"hi"}],"max_tokens":1,"temperature":0}'
    local _pf_py='import sys,json;print(json.load(sys.stdin).get("usage",{}).get("completion_tokens",0))'
    local -a _pf_hdr=(-H "Content-Type: application/json")
    while [[ $_w -lt 60 ]]; do
        # swallow-ok: transient curl errors while slot initializes are retried up to 60s
        _pf_raw=$(curl -sS --max-time 5 "$_pf_url" "${_pf_hdr[@]}" -d "$_pf_body" 2>/dev/null || true)
        # swallow-ok: malformed or empty response during warm-up is retried until completion_tokens >= 1
        if printf '%s' "$_pf_raw" | "$TAC_PYTHON" -c "$_pf_py" 2>/dev/null | grep -q '[1-9]'; then
            _pf=1; break
        fi
        # swallow-ok: kill -0 checks liveness; if server died, break to the failure handler below
        kill -0 "$_pid" 2>/dev/null || break
        sleep 1; _w=$((_w + 1))
    done
    if [[ $_pf -ne 1 ]]; then
        echo "server pre-flight failed (parallel=$_parallel spec=$_spec_on)" >&2
        # swallow-ok: best-effort cleanup of failed pre-flight server process
        kill -9 "$_pid" 2>/dev/null
        return 1
    fi

    # ── fire REQUESTS concurrent completions ────────────────────────────────
    local _start_ns _end_ns
    _start_ns=$(date +%s%N)
    local _i _pi
    local -a _curl_pids=()
    for (( _i = 0; _i < REQUESTS; _i++ )); do
        _pi=$(( _i % ${#PROMPT_POOL[@]} ))
        # The prompt text is passed as argv (not re-embedded here) so
        # scripts/prompt-sets.sh stays the single source of truth for the pool.
        ( "$TAC_PYTHON" - "$_port" "${PROMPT_POOL[$_pi]}" "$MAX_TOKENS" "$WORKDIR/resp-p${_parallel}-spec${_spec_on}-${_i}.json" << 'PYEOF'
import json, sys, urllib.request
port, prompt, max_tokens, out = sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4]
payload = json.dumps({
    "messages": [
        {"role": "system", "content": "You are a legal analyst. Respond concisely."},
        {"role": "user", "content": prompt},
    ],
    "max_tokens": max_tokens,
    "temperature": 0,
}).encode()
req = urllib.request.Request(
    f"http://127.0.0.1:{port}/v1/chat/completions",
    data=payload,
    headers={"Content-Type": "application/json"},
)
try:
    with urllib.request.urlopen(req, timeout=600) as resp:
        data = json.loads(resp.read())
    with open(out, "w") as f:
        json.dump({"ok": True, "data": data}, f)
except Exception as exc:
    with open(out, "w") as f:
        json.dump({"ok": False, "error": str(exc)}, f)
PYEOF
        ) &
        _curl_pids+=("$!")
    done
    # Wait for the CONCURRENT REQUESTS only — a bare `wait` would also wait
    # on the never-exiting llama-server job and deadlock.
    local _cp
    for _cp in "${_curl_pids[@]}"; do
        wait "$_cp"
    done
    _end_ns=$(date +%s%N)

    # swallow-ok: best-effort teardown of the benchmark server after all requests completed
    kill "$_pid" 2>/dev/null; sleep 1; kill -9 "$_pid" 2>/dev/null

    # ── aggregate ────────────────────────────────────────────────────────────
    "$TAC_PYTHON" - "$WORKDIR" "$_spec_on" "$MAX_TOKENS" "$_start_ns" "$_end_ns" << 'PYEOF'
import glob, json, os, sys
workdir, spec_on, max_tokens, start_ns, end_ns = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4]), int(sys.argv[5])
delivered = 0
usage = 0
ok = 0
errors = 0
for path in glob.glob(os.path.join(workdir, f"resp-p*spec{spec_on}-*.json")):
    try:
        with open(path) as f:
            rec = json.load(f)
    except Exception:
        errors += 1
        continue
    if not rec.get("ok"):
        errors += 1
        continue
    data = rec["data"]
    u = data.get("usage", {}) or {}
    u_tokens = int(u.get("completion_tokens", 0) or 0)
    usage += u_tokens
    delivered += min(u_tokens, max_tokens)
    ok += 1
elapsed_ms = (int(end_ns) - int(start_ns)) / 1_000_000.0
tps = (delivered * 1000.0 / elapsed_ms) if elapsed_ms > 0 else 0.0
print(f"{delivered}|{usage}|{elapsed_ms:.0f}|{tps:.2f}|{ok}|{errors}")
PYEOF
}

echo ""
echo "  measuring crossover (spec block ${BLOCK_SIZE}, ${REQUESTS} concurrent requests)"
echo "  ============================================================================="
RESULTS_FILE="$WORKDIR/results.tsv"
: > "$RESULTS_FILE"

for _p in $PARALLEL_LIST; do
    [[ "$_p" =~ ^[0-9]+$ ]] || continue
    _on=$(aggregate_throughput "$_p" "1") || { echo "  parallel ${_p}: spec-ON launch failed — stopping sweep" >&2; break; }
    _off=$(aggregate_throughput "$_p" "0") || { echo "  parallel ${_p}: spec-OFF launch failed — stopping sweep" >&2; break; }
    IFS='|' read -r _on_d _on_u _on_ms _on_tps _on_ok _on_err <<< "$_on"
    IFS='|' read -r _off_d _off_u _off_ms _off_tps _off_ok _off_err <<< "$_off"
    _ratio=$(awk -v on="$_on_tps" -v off="$_off_tps" 'BEGIN { if (off > 0) printf "%.2f", on/off; else print "inf" }')
    echo "  parallel ${_p}: spec-ON ${_on_tps} t/s (${_on_d}/${_on_u} tok, ${_on_ms} ms)  spec-OFF ${_off_tps} t/s (${_off_d}/${_off_u} tok, ${_off_ms} ms)  ratio ${_ratio}"
    if (( _on_err > 0 || _off_err > 0 )); then
        echo "  parallel ${_p}: WARNING — ${_on_err} spec-ON / ${_off_err} spec-OFF request error(s); throughput may be unreliable" >&2
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$_p" "$_on_tps" "$_off_tps" "$_ratio" "$_on_d" "$_off_d" "$_on_ok" "$_on_err" "$_off_ok" "$_off_err" >> "$RESULTS_FILE"
done

echo ""
# ── verdict: smallest parallel where spec-OFF >= spec-ON ─────────────────────
CROSSOVER=""
while IFS=$'\t' read -r _p _on _off _ratio _on_d _off_d _on_ok _on_err _off_ok _off_err; do
    # A level with request errors has unreliable throughput — never let it set
    # the crossover verdict.
    if (( _on_err > 0 || _off_err > 0 )); then
        echo "  crossover: skipping parallel=${_p} (request errors: on=${_on_err} off=${_off_err})" >&2
        continue
    fi
    if [[ -z "$CROSSOVER" ]] && awk -v on="$_on" -v off="$_off" 'BEGIN { exit !(off >= on) }'; then
        CROSSOVER="$_p"
    fi
done < "$RESULTS_FILE"
if [[ -z "$CROSSOVER" ]]; then
    echo "  crossover: none in [$PARALLEL_LIST] — spec-decode stays a net GAIN at every tested parallel level"
    CROSSOVER=">$(echo "$PARALLEL_LIST" | tr ' ' '\n' | tail -1)"
else
    echo "  crossover: parallel=${CROSSOVER} — spec-decode flips to a net LOSS at parallel >= ${CROSSOVER}"
fi
echo "  (model ${MODEL} ${name}, block ${BLOCK_SIZE}, ctx ${CTX})"

# ── persist ──────────────────────────────────────────────────────────────────
if [[ -n "$OUT" ]]; then
    {
        echo "{"
        echo "  \"model\": \"${name}\","
        echo "  \"model_num\": \"${MODEL}\","
        echo "  \"block_size\": ${BLOCK_SIZE},"
        echo "  \"ctx\": ${CTX},"
        echo "  \"requests_per_level\": ${REQUESTS},"
        echo "  \"crossover_parallel\": \"${CROSSOVER}\","
        echo "  \"levels\": ["
        _first=1
        while IFS=$'\t' read -r _p _on _off _ratio _on_d _off_d _on_ok _on_err _off_ok _off_err; do
            [[ $_first -eq 1 ]] || echo ","
            # "inf" is not valid JSON; emit null instead.
            _ratio_json="$_ratio"
            [[ "$_ratio" == "inf" ]] && _ratio_json="null"
            printf '    {"parallel": %s, "spec_on_tps": %s, "spec_off_tps": %s, "ratio": %s, "spec_on_delivered": %s, "spec_off_delivered": %s, "spec_on_ok": %s, "spec_on_errors": %s, "spec_off_ok": %s, "spec_off_errors": %s}' \
                "$_p" "$_on" "$_off" "$_ratio_json" "$_on_d" "$_off_d" "$_on_ok" "$_on_err" "$_off_ok" "$_off_err"
            _first=0
        done < "$RESULTS_FILE"
        echo ""
        echo "  ]"
        echo "}"
    } > "$OUT"
    echo "wrote $OUT"
fi

rm -rf "$WORKDIR"

# end of file
