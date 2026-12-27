#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 15
#   v15 (2026-12-27): remove orphan swallow-ok prefix above ExecStart sed extraction.
#   v14 (2026-12-26): each arm launch charges the CUDA cycle ledger
#     (audit batch B).  The arms spawn the lane argv directly, never
#     through 11e's __model_use_launch_server, so two CUDA contexts
#     per run leaked dxgkrnl VA the ledger never counted — the same
#     undercount bench/eval charging closed in 11e.  One charge per
#     arm spawn (the autotune contract: charge at spawn, even if the
#     arm then fails to load); an explicit --n-gpu-layers 0 arm is
#     CPU-only and charges nothing; a missing charge helper warns by
#     name instead of skipping silently.  No double charge: nothing
#     else in this script launches a server, and the window's lane
#     restore is serving, outside the ledger's campaign scope.
#   v13 (2026-12-24): a held suspend marker refuses BEFORE the heavy-job lock.
#     A measure job waiting on CI holds that lock; this refusal queued behind
#     it and wedged CI suite 95 for the full 900s per-file bound (twice).
#   v10 (2026-12-22): `set -euo pipefail`.  Every command that can legitimately
#       fail was already guarded — probes answer through `|| return`, `if !`,
#       `|| _win_rc=$?`, or the PIPESTATUS capture on the measurement pipeline —
#       and the measurement helpers only ever run in -e-exempt contexts.
#   v9 (2026-12-19): heavy-job entry is class-aware — pass through only
#     inside a measure session (legacy HEAVY_JOB_HELD=1 reads as measure);
#     inside batch/serve it re-execs through `heavy-job --class measure`,
#     which takes the missing lock or refuses measure-inside-serve (exit 4).
#   v8 (2026-12-10): delegate suspend hold, CI gate, clean-room entry/restore, and
#     VRAM baseline wait to shared _tac_measurement_window_enter / _exit helpers.
# Module Version: 7
#   v7 (2026-12-10): parse args before `heavy-job` and `_tac-freeze.sh` so `--help` and
#     `--print-plan` acquire no lock or snapshot; derive `REPO` from script realpath;
#     freeze harness, check `_tac_gpu_foreign_owner` (exit 5) and `_tac_ci_gate` (exit 7)
#     before clean-room; track `_AB_ACTIVE_PID` with TERM/INT/EXIT cleanup traps; capture
#     `${PIPESTATUS[0]}` after `| tee` so measurement failure exits non-zero.
# Module Version: 6
#   v6 (2026-12-10): pass the clean-room's rc 7 (a CI job IN FLIGHT, _tac-bin-lib.sh v49)
#     through as this wrapper's exit status instead of mapping it onto 5.
# Module Version: 5
#   v5 (2026-12-03): honour the clean-room's refusal (rc=5, another tenant owns the GPU) and
#     exit 5 before the baseline instead of measuring beside it.  Same contract as
#     bin/autotune-rows.sh v33 and bin/bench-rows.sh v15.
# Module Version: 4
#   v4 (2026-11-18): add the trailing `# end of file` marker required by the hygiene gate.
#   v3 (2026-11-18): the cross-arm verdict the header promised is now produced —
#   per prompt and repetition, both arms' generation rate and whether the two arms
#   emitted the SAME text.  Rows are collected in one TSV so the comparison is a
#   read of the data, not a second copy of the measurement.
# Module Version: 2
#   v2 (2026-11-18): one stderr helper (_ab_warn) instead of fourteen hand-written
#   `>&2` sites, and each usage `exit 2` says so — the §18.3 ratchet's 10.7 and 9.7.
# Module Version: 1
#   v1 (2026-11-18): first tracked version.  Replaces a throwaway harness that measured
#   --spec-type ngram-mod on this box's chat lane by hand (2026-11-18 11:07-11:13 GMT);
#   the numbers in the commit are that run's, re-measured here on the same argv.
#===============================================================================
# bench-spec-ab.sh — A/B one CUDA lane's OWN argv with one extra speculative-decoding flag.
#
# WHY THIS IS NOT A MODE OF THE OTHER TWO BENCHES
#   bench-rows.sh re-measures registry rows through llama-bench.  spec-decode-bench.sh
#   measures acceptance against a server someone else launched.  Speculative decoding
#   cannot be measured by llama-bench at all (`llama-bench --help | grep -c spec-type`
#   reads 0 — measured 2026-11-18), and its two arms need the lane's real command line,
#   so this wrapper owns the window and launches the argv twice.  It MEASURES; it does
#   not certify and it changes no unit.
#
# THE PROPERTY THAT MATTERS: the argv is READ FROM THE UNIT (`systemctl --user cat`), so
#   the bench measures what the lane actually runs, including whichever drop-ins are
#   installed.  A copy of the command line in this file would drift the first time a
#   drop-in moved the window, and the bench would keep certifying the old one.
#
# WHAT IT REPORTS: generation tok/s per prompt per arm, the server's own draft counts,
#   and the emitted TEXT.  With greedy sampling both arms must agree; a difference is
#   REPORTED, never hidden — speculation can flip an argmax tie (measured 2026-11-18:
#   identical on a cold pool, different once drafts were accepted).
#
# Usage:  bench-spec-ab.sh [--unit UNIT] [--set all|physics|legal|agentic]
#                          [--reps N] [--max-tokens N] [--port N]
#                          [--spec-type TYPE] [--print-plan]
#   --set        shared prompt set (scripts/prompt-sets.sh, default agentic)
#   --reps       repetitions per prompt per arm (default 2)
#   --print-plan resolve and print both arms, touch no hardware, exit 0
#
# Exit: 0 both arms measured; 1 pre-flight, refusal or measurement failure; 2 usage.
#===============================================================================

set -euo pipefail

_AB_SCRIPT_PATH="$(readlink -f "${BASH_SOURCE[0]}")"
_AB_SCRIPT_DIR="$(dirname "$_AB_SCRIPT_PATH")"
REPO="${TAC_HARNESS_ORIG_REPO:-${REPO:-$(cd "$_AB_SCRIPT_DIR/.." && pwd)}}"
# shellcheck source=../scripts/01-constants.sh
source "$REPO/scripts/01-constants.sh"
# The lane resolver lives in the shared library; 01-constants does NOT provide it.
# shellcheck source=_tac-bin-lib.sh
source "$_AB_SCRIPT_DIR/_tac-bin-lib.sh"
# shellcheck source=../scripts/prompt-sets.sh
source "$REPO/scripts/prompt-sets.sh"

SUSPEND="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
LOGDIR="${LLM_STATE_DIR:-$HOME/.llm}/autotune-logs"

# _ab_warn — the one place this script writes to stderr, so a message is never
# hand-written per site (the opposite of the 12 scattered `>&2` this replaced).
_ab_warn() { printf '%s\n' "$*" >&2; }

AB_PORT=18090
UNIT=""
SPEC_FLAG="--spec-type ngram-mod"
REPS=2
MAX_TOKENS=256
PROMPT_SET="agentic"
PRINT_PLAN=0
_AB_ORIG_ARGS=("$@")

# _ab_usage — the usage block, so an argument error names it instead of guessing.
_ab_usage() {
    sed -n 's/^# Usage:  bench-spec-ab.sh/usage: bench-spec-ab.sh/p' "${BASH_SOURCE[0]}" >&2
    sed -n '/^#   --set /,/^#$/p' "${BASH_SOURCE[0]}" | sed 's/^#   /        /;s/^#$//' >&2
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --unit)       UNIT="$2"; shift 2 ;;
        --set)        PROMPT_SET="$2"; shift 2 ;;
        --reps)       REPS="$2"; shift 2 ;;
        --max-tokens) MAX_TOKENS="$2"; shift 2 ;;
        --port)       AB_PORT="$2"; shift 2 ;;
        --spec-type)  SPEC_FLAG="--spec-type $2"; shift 2 ;;
        --print-plan) PRINT_PLAN=1; shift ;;
        -h|--help)    _ab_usage; exit 0 ;;
        # 2 = usage error
        *)            _ab_warn "bench-spec-ab: unknown argument '$1'"; _ab_usage; exit 2 ;;
    esac
done

if ! [[ "$REPS" =~ ^[0-9]+$ ]] || (( REPS <= 0 )); then
    _ab_warn "bench-spec-ab: --reps must be a positive integer"
    exit 2  # 2 = usage error
fi
if ! [[ "$MAX_TOKENS" =~ ^[0-9]+$ ]] || (( MAX_TOKENS <= 0 )); then
    _ab_warn "bench-spec-ab: --max-tokens must be a positive integer"
    exit 2  # 2 = usage error
fi
# 2 = usage error, kept beside the check it belongs to
[[ "$AB_PORT" =~ ^[0-9]+$ ]] || { _ab_warn "bench-spec-ab: --port must be numeric"; exit 2; }

[[ -n "$UNIT" ]] || UNIT="$(_tac_cuda_lane_unit)"
if [[ -z "$UNIT" ]]; then
    _ab_warn "bench-spec-ab: REFUSING — no CUDA lane resolved (host profile not loaded)"
    exit 1
fi

# _lane_argv — the EFFECTIVE ExecStart of the unit, %h expanded, as one line.
# BENCH_SPEC_AB_UNIT_TEXT names a file to read instead of systemctl: that is the test
# seam, so the argv logic can be exercised with no systemd and no card.
_lane_argv() {
    local _text
    if [[ -n "${BENCH_SPEC_AB_UNIT_TEXT:-}" ]]; then
        _text="$(cat "$BENCH_SPEC_AB_UNIT_TEXT")"
    else
        _text="$(systemctl --user cat "$UNIT")" || return 1
    fi
    # The LAST ExecStart= wins: drop-ins apply in name order, so the tail is effective.
    # An absent ExecStart prints empty, and the caller refuses on empty.
    _text="$(sed -n 's/^ExecStart=//p' <<< "$_text" | tail -1)"
    _text="${_text//%h/$HOME}"
    printf '%s' "$_text"
}

# _arm_argv <baseline|spec> — the lane's argv on the bench port, with the flag added
# for `spec` and STRIPPED from both arms first.  The strip is not tidiness: once a
# drop-in enables speculation on the lane, the argv read from the unit already carries
# it, and a baseline that carried it too would be the same experiment twice — measured
# 2026-11-18 by --print-plan on this very lane, which printed --spec-type on both arms.
# Fails closed if --port is not in the two-token form it can rewrite: binding the lane's
# own port would collide with the unit the trap restarts.
_arm_argv() {
    local _arm="$1" _src _out="" _tok
    local -a _toks
    _src="$(_lane_argv)" || return 1
    [[ -n "$_src" ]] || return 1
    read -r -a _toks <<< "$_src"
    local _i=0 _port_seen=0 _stripped=""
    while (( _i < ${#_toks[@]} )); do
        _tok="${_toks[_i]}"
        case "$_tok" in
            --port)      _out+="--port $AB_PORT "; _port_seen=1; _i=$((_i + 2)); continue ;;
            --alias)     _out+="--alias bench-spec-ab "; _i=$((_i + 2)); continue ;;
            --spec-type) _stripped="$_tok ${_toks[_i + 1]:-}"; _i=$((_i + 2)); continue ;;
            *)           ;;
        esac
        _out+="$_tok "
        _i=$((_i + 1))
    done
    (( _port_seen == 1 )) || { _ab_warn "bench-spec-ab: REFUSING — no '--port N' in $UNIT"; return 1; }
    if [[ -n "$_stripped" ]]; then
        _ab_warn "bench-spec-ab: stripped the unit's own '$_stripped' from the $_arm arm"
    fi
    if [[ "$_arm" == "spec" ]]; then
        _out+="$SPEC_FLAG "
    fi
    printf '%s--log-file %s/spec-ab-%s.log' "$_out" "$LOGDIR" "$_arm"
}

# _ab_healthy — 1 while nothing answers /health on the bench port.
_ab_healthy() {
    [[ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 5 \
        "http://127.0.0.1:$AB_PORT/health")" == "200" ]]
}

# _ab_wait_up <server-pid> <seconds> — wait for /health 200, or fail on an early exit.
_ab_wait_up() {
    local _pid="$1" _seconds="$2" _waited=0
    while (( _waited < _seconds )); do
        # swallow-ok: a dead pid is the condition this loop tests, not a failure
        if ! kill -0 "$_pid" 2>/dev/null; then
            _ab_warn "bench-spec-ab: server exited during load (pid $_pid)"
            return 1
        fi
        if _ab_healthy; then
            return 0
        fi
        sleep 2
        _waited=$((_waited + 2))
    done
    _ab_warn "bench-spec-ab: server did not become healthy within ${_seconds}s"
    return 1
}

# _ab_stop <pid> — terminate a bench server and wait for the port to free.
_ab_stop() {
    local _pid="$1" _waited=0
    # swallow-ok: an already-stopped server is the goal; kill rc is the race with its exit
    kill -0 "$_pid" 2>/dev/null || return 0
    # swallow-ok: liveness is re-read below; a signal racing the exit must not abort the stop
    kill -TERM "$_pid" 2>/dev/null
    while (( _waited < 30 )); do
        # swallow-ok: same loop condition — absence ends the wait
        kill -0 "$_pid" 2>/dev/null || return 0
        sleep 1
        _waited=$((_waited + 1))
    done
    # swallow-ok: last resort; a process that died between the check and now is stopped
    kill -KILL "$_pid" 2>/dev/null
    return 0
}

# _ab_ask <prompt> — one greedy completion; prints "tg draft accepted sha" on one line.
# A 2-consecutive-error guard is the caller's (Wayne's bench rule): an errored case is
# not data, and this returns non-zero so the caller can count it.
_ab_ask() {
    local _prompt="$1" _payload _resp _code
    _payload="$(jq -n --arg p "$_prompt" --argjson mt "$MAX_TOKENS" \
        '{messages: [{role: "user", content: $p}], max_tokens: $mt, temperature: 0}')"
    _resp="$(curl -sS --max-time 600 "http://127.0.0.1:$AB_PORT/v1/chat/completions" \
        -H 'Content-Type: application/json' -d "$_payload")" || return 1
    [[ -n "$_resp" ]] || return 1
    _code="$(printf '%s' "$_resp" | jq -r '
        [ (.timings.predicted_per_second // 0),
          (.timings.draft_n // 0),
          (.timings.draft_n_accepted // 0),
          ((.choices[0].message.content // "") | @base64) ] | @tsv')" || return 1
    printf '%s\n' "$_code"
}

# _ab_charge_ledger <argv...> — charge ONE CUDA cycle for an arm spawn.
# Called immediately after the spawn, mirroring autotune's _bump_cuda_cycle
# placement: the context exists whether or not the arm becomes healthy.
_ab_charge_ledger() {
    local _prev=""
    local _tok
    for _tok in "$@"; do
        case "$_prev" in
            --n-gpu-layers|--gpu-layers|-ngl)
                # An explicit CPU-only arm creates no CUDA context.
                [[ "$_tok" == "0" ]] && return 0
                ;;
            *) ;;
        esac
        case "$_tok" in
            --n-gpu-layers=0|--gpu-layers=0|-ngl=0) return 0 ;;
            *) ;;
        esac
        _prev="$_tok"
    done
    if declare -F _tac_cuda_cycle_bump >/dev/null 2>&1; then
        _tac_cuda_cycle_bump
    else
        _ab_warn "bench-spec-ab: WARNING — CUDA cycle ledger NOT charged:" \
            "_tac_cuda_cycle_bump is not loaded"
    fi
}

# _ab_measure <arm> — start the arm, send the prompt set REPS times, print rows.
# Rows: <arm>\t<prompt>\t<rep>\t<tg>\t<draft>\t<accepted>\t<sha>
_ab_measure() {
    local _arm="$1" _argv _pid _i _rep _row _tg _draft _acc _b64 _sha _errors=0
    _argv="$(_arm_argv "$_arm")" || return 1
    echo "=== arm $_arm: ${_argv%% --log-file*}"
    local -a _args
    read -r -a _args <<< "$_argv"
    "${_args[@]}" >/dev/null 2>&1 &
    _pid=$!
    _AB_ACTIVE_PID="$_pid"
    _ab_charge_ledger "${_args[@]}"
    _ab_wait_up "$_pid" 300 || { _ab_stop "$_pid"; _AB_ACTIVE_PID=""; return 1; }
    # One discard request so CUDA graph capture is not counted as a measurement.  A
    # failure here aborts: /health answered but the server cannot complete a request,
    # and every number after it would be an artifact of that condition.
    if ! _ab_ask "Say ok." >/dev/null; then
        _ab_warn "bench-spec-ab: warm-up request failed on arm $_arm — aborting (a server" \
                  "that answers /health but not a request is not measurable)"
        _ab_stop "$_pid"
        _AB_ACTIVE_PID=""
        return 1
    fi
    for (( _i = 0; _i < ${#PROMPTS[@]}; _i++ )); do
        for (( _rep = 1; _rep <= REPS; _rep++ )); do
            if ! _row="$(_ab_ask "${PROMPTS[_i]}")"; then
                _errors=$((_errors + 1))
                _ab_warn "  ${PROMPT_NAMES[_i]} rep $_rep ERROR (${_errors} consecutive)"
                if (( _errors >= 2 )); then
                    _ab_stop "$_pid"
                    _AB_ACTIVE_PID=""
                    _ab_warn "bench-spec-ab: ABORT after 2 consecutive errors (bench fail-fast)"
                    return 1
                fi
                continue
            fi
            _errors=0
            _tg="$(cut -f1 <<< "$_row")"
            _draft="$(cut -f2 <<< "$_row")"
            _acc="$(cut -f3 <<< "$_row")"
            _b64="$(cut -f4 <<< "$_row")"
            _sha="$(printf '%s' "$_b64" | base64 -d | sha256sum | cut -c1-16)"
            printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
                "$_arm" "${PROMPT_NAMES[_i]}" "$_rep" "$_tg" "$_draft" "$_acc" "$_sha" \
                | tee -a "$ROWS"
            printf '  %-12s rep %s  tg=%8.2f  draft=%s accepted=%s\n' \
                "${PROMPT_NAMES[_i]}" "$_rep" "$_tg" "$_draft" "$_acc"
        done
    done
    _ab_stop "$_pid"
    _AB_ACTIVE_PID=""
    return 0
}

# _ab_summary — the cross-arm table: both arms' tg per prompt, and whether the two
# arms emitted the same words.  The text column is the honesty check, not a detail:
# speculation that changes the output did not save time on the same answer, and the
# caller must see that rather than a speed ratio on its own.
_ab_summary() {
    printf '\n%-12s %-3s %9s %9s %8s  %s\n' prompt rep base_tg spec_tg change text
    awk -F'\t' '
        { k = $2 "|" $3; seen[k] = 1 }
        $1 == "baseline" { btg[k] = $4; bsha[k] = $7; bt += $4; bn++ }
        $1 == "spec"     { stg[k] = $4; ssha[k] = $7; st += $4; sn++ }
        END {
            for (k in seen) {
                split(k, p, "|")
                if (!(k in btg) || !(k in stg)) {
                    printf "%-12s %-3s %9s %9s %8s  %s\n", p[1], p[2], "n/a", "n/a", "-", "missing arm"
                    continue
                }
                ch = (btg[k] > 0) ? (stg[k] - btg[k]) / btg[k] * 100 : 0
                txt = (bsha[k] == ssha[k]) ? "same" : "DIFFERS"
                printf "%-12s %-3s %9.2f %9.2f %+7.1f%%  %s\n", p[1], p[2], btg[k], stg[k], ch, txt
            }
            if (bn > 0 && sn > 0) {
                printf "%-12s %-3s %9.2f %9.2f %+7.1f%%  %s\n", "MEAN", "", bt / bn, st / sn,
                       (bt / bn > 0) ? (st / sn - bt / bn) / (bt / bn) * 100 : 0, ""
            }
        }' "$ROWS" | sort -k1,1 -k2,2n
}

__resolve_prompt_set "$PROMPT_SET" || {
    _ab_warn "bench-spec-ab: unknown --set '$PROMPT_SET' (all|physics|legal|agentic)"
    exit 1
}

if (( PRINT_PLAN == 1 )); then
    echo "unit:   $UNIT"
    echo "prompts: $PROMPT_SET (${#PROMPTS[@]})  reps: $REPS  max_tokens: $MAX_TOKENS"
    echo "baseline: $( _arm_argv baseline )" || exit 1
    echo "spec:     $( _arm_argv spec )" || exit 1
    exit 0
fi

# A held suspend marker refuses immediately, before any lock: queueing for
# the heavy-job lock behind the very job that holds the marker (e.g. an
# autotune waiting on CI) deadlocks against CI itself.
if [[ "${HEAVY_JOB_HELD:-}" != "measure" && "${HEAVY_JOB_HELD:-}" != "1" && -e "$SUSPEND" ]]; then
    _ab_warn "bench-spec-ab: REFUSING — suspend marker held ($SUSPEND)"
    exit 1
fi

# ── Harness freeze & box-wide heavy-job serialisation ────────────────────────
# shellcheck source=_tac-freeze.sh
source "$_AB_SCRIPT_DIR/_tac-freeze.sh"
__tac_freeze_reexec "${_AB_ORIG_ARGS[@]}"

if [[ "${HEAVY_JOB_HELD:-}" != "measure" && "${HEAVY_JOB_HELD:-}" != "1" ]]; then
    exec "$REPO/bin/heavy-job" --class measure "${BASH:-bash}" "$_AB_SCRIPT_PATH" "${_AB_ORIG_ARGS[@]}"
fi

mkdir -p "$LOGDIR"

if _tac_gpu_foreign_owner; then
    _foreign_holder=""
    # swallow-ok: diagnostic holder pid only; refusal stands without it
    _foreign_holder="$(_tac_gpu_lock_holder 2>/dev/null || true)"
    _ab_warn "bench-spec-ab: REFUSING — the GPU belongs to another agent's run" \
        "(investigator GPU lock, pid ${_foreign_holder:-unknown}) — nothing was stood down"
    exit 5   # 5 = another tenant owns the card
fi

# ── The window: shared clean-room / suspend / CI / baseline helpers ─────────
_AB_ACTIVE_PID=""

# _ab_exit_cleanup — stop any active bench server and release only what this run acquired.
_ab_exit_cleanup() {
    if [[ -n "${_AB_ACTIVE_PID:-}" ]]; then
        _ab_stop "$_AB_ACTIVE_PID"
        _AB_ACTIVE_PID=""
    fi
    _tac_measurement_window_exit
}

STAMP="$(date +%Y%m%d-%H%M%S)"
LOG="$LOGDIR/spec-ab-$STAMP-$PROMPT_SET.log"
ROWS="$LOGDIR/spec-ab-$STAMP-$PROMPT_SET.rows.tsv"
: > "$ROWS"
trap '_ab_exit_cleanup' EXIT
trap 'exit 143' TERM  # 143 = 128 + SIGTERM: run _ab_exit_cleanup before dying
trap 'exit 130' INT   # 130 = 128 + SIGINT: run _ab_exit_cleanup before dying

{
    echo "=== bench-spec-ab $UNIT  set=$PROMPT_SET reps=$REPS max_tokens=$MAX_TOKENS"
    echo "=== started $(date -Iseconds)  port=$AB_PORT  flag=$SPEC_FLAG"
    echo "=== suspend: $SUSPEND  lane: $UNIT"
} | tee -a "$LOG"

_win_rc=0
_tac_measurement_window_enter "bench-spec-ab" "$SUSPEND" "$REPO" "$UNIT" "$LOG" 90 2 || _win_rc=$?
(( _win_rc == 0 )) || exit "$_win_rc"

_ab_rc=0
{
    _ab_measure baseline || exit 1
    _ab_measure spec || exit 1
    _ab_summary
} 2>&1 | tee -a "$LOG"
_ab_rc=${PIPESTATUS[0]}
if (( _ab_rc != 0 )); then
    echo "bench-spec-ab: FAILED (rc=${_ab_rc}) — see $LOG" | tee -a "$LOG"
    exit "$_ab_rc"
fi

echo "=== done $(date -Iseconds) — the lane is restored by the EXIT trap" | tee -a "$LOG"
exit 0

# end of file
