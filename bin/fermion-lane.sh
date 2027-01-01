#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# fermion-lane.sh — serve a Neutrino/Fermion .weights pack on this box, then put the lane back.
# Module Version: 5
#   v5 (2027-01-01): add --autotune [--out RECORD.json] single-window KV sweep
#     (FERMION_KV_LIST, default auto/compact/balanced/fp16/fkv5) with SM clock
#     sampler and tools.autotune basalt-probe/basalt-confirm --engine fermion.
#   v4 (2026-12-30): --dry-run validates binary/weights/port and prints the
#     exact serve command + displacement without taking a lock, entering
#     the window, loading a model, or binding a port; --port/--ctx/--hold/
#     --kv are validated before any stand-down (an invalid --kv used to be
#     discovered by the server dying inside the window); a draft .weights
#     or a non-canonical pack name under the default model name is refused
#     by name, because the engine resolves neutrino-2 by canonical filename
#     in FERMION_MODEL_DIR and would silently load a different pack than
#     the one --weights named.  Prepared only; no serving run in this change.
#   v3 (2026-12-29): default .weights selection excludes *-draft-*.weights;
#     sorted find picked neutrino-2-draft-server.weights before the server pack.
#   v2 (2026-12-29): wrap smoke JSON payload under 120 chars (§18.3 8.1.8)
#     and emit stderr via cat in __fermion_warn (§18.3 10.7).
#   v1 (2026-12-29): initial Fermion lane wrapper mirroring bin/basalt-lane.sh.
#     fermion-research 0.3.46 ships manylinux_2_28_aarch64 (CUDA 12.9) and
#     x86_64 wheels in an isolated Python 3.10 venv (~/fermion-venv/bin/fermion).
#     Serves Neutrino-2 .weights through an OpenAI-compatible HTTP server on
#     FERMION_PORT (default 18096) inside the hardened measurement/serve window
#     (heavy-job --class serve|measure, suspend hold, clean-room stand-down,
#     verified stale-server clear, and EXIT restore trap).
#
# usage: fermion-lane.sh [--smoke] [--serve] [--hold SECONDS] [--clear-stale]
#        [--dry-run]
#        [--model-dir PATH] [--weights PATH] [--model NAME]
#        [--port N] [--ctx N] [--kv TYPE] [--alias NAME]
#   --clear-stale    clear a verified stale Fermion server on --port and exit
#   --dry-run        validate and print the serve command; load/bind nothing
#   --serve          serving, not measuring: no CI contention gate/prompt
#   --smoke          load, run ONE generation, print response summary, and restore
#   --hold SECONDS   serve for SECONDS (default 0 = until interrupted), then restore
#   Any failure still runs the restore trap: the lane is put back before this script exits.
set -uo pipefail

# Print CLI usage summary for fermion-lane.sh.
__fermion_usage() {
    sed -n '/^# usage:/,/^#   Any failure/p' "$0" | sed 's/^# \{0,1\}//'
}

case "${1:-}" in
    -h|--help) __fermion_usage; exit 0 ;;
    *) : ;;
esac

# Emit a diagnostic warning message to stderr.
__fermion_warn() { cat <<< "$*" >&2; }

# __fermion_port_pids — pids listening on $PORT plus any fermion serve naming
# it; the union catches a server that is starting but not yet listening.
__fermion_port_pids() {
    local _pids=""
    # swallow-ok: absent ss falls back to pgrep matching the fermion serve cmdline
    if command -v ss >/dev/null 2>&1
    then
        # swallow-ok: ss without process permission omits pid fields cleanly
        _pids=$(ss -ltnpH "sport = :$PORT" 2>/dev/null \
            | sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p')
    fi
    # swallow-ok: pgrep rc 1 means no fermion serve process names this port
    _pids="$_pids $(pgrep -f "fermion.*serve.*--port[= ]$PORT( |$)" 2>/dev/null || true)"
    # swallow-ok: grep rc 1 on an empty list is the free-port answer
    printf '%s\n' "$_pids" | tr ' ' '\n' | sort -un | grep -vx "$$" || true
}

# __fermion_pid_is_fermion <pid> — true only when /proc/<pid>/cmdline proves
# this pid is a Fermion server for $PORT; foreign pids are never signalled.
__fermion_pid_is_fermion() {
    local _cmd=""
    [[ -r "/proc/$1/cmdline" ]] || return 1
    _cmd=$(tr '\0' ' ' < "/proc/$1/cmdline")
    [[ "$_cmd" == *fermion* && "$_cmd" == *"--port $PORT"* ]] && return 0
    [[ "$_cmd" == *fermion* && "$_cmd" == *"--port=$PORT"* ]]
}

# __fermion_clear_stale_server [reason] — clear a verified Fermion server
# holding $PORT whose wrapper is gone, or refuse a foreign holder by name.
__fermion_clear_stale_server() {
    local _reason="${1:-stale}" _pids _pid _i _health _pgid
    _pids=$(__fermion_port_pids)
    [[ -n "$_pids" ]] || return 0
    for _pid in $_pids
    do
        if ! __fermion_pid_is_fermion "$_pid"
        then
            __fermion_warn "fermion-lane: REFUSING — port $PORT is held by foreign pid $_pid" \
                "(not a Fermion server); nothing was stood down"
            return 1
        fi
    done
    # swallow-ok: unreachable health is reported literally in the clear message
    _health=$(curl -s --max-time 2 "http://127.0.0.1:$PORT/health" 2>/dev/null || true)
    __fermion_warn "fermion-lane: clearing $_reason Fermion server on port $PORT (health: ${_health:-unreachable})"
    for _pid in $_pids
    do
        # swallow-ok: a pid that already exited is the desired end state
        _pgid=$(ps -o pgid= -p "$_pid" 2>/dev/null | tr -d ' ' || true)
        if [[ "$_pgid" == "$_pid" ]]
        then
            # swallow-ok: process group already gone is the desired end state
            kill -TERM -- "-$_pid" 2>/dev/null || true
        else
            # swallow-ok: process already gone is the desired end state
            kill -TERM "$_pid" 2>/dev/null || true
        fi
    done
    for (( _i = 1; _i <= 15; _i++ ))
    do
        [[ -z "$(__fermion_port_pids)" ]] && return 0
        sleep 1
    done
    __fermion_warn "fermion-lane: stale server outlived SIGTERM — sending SIGKILL"
    for _pid in $(__fermion_port_pids)
    do
        __fermion_pid_is_fermion "$_pid" || continue
        # swallow-ok: process already gone is the desired end state
        kill -KILL "$_pid" 2>/dev/null || true
    done
    for (( _i = 1; _i <= 5; _i++ ))
    do
        [[ -z "$(__fermion_port_pids)" ]] && return 0
        sleep 1
    done
    __fermion_warn "fermion-lane: REFUSING — port $PORT still held after SIGKILL; nothing was stood down"
    return 1
}

# Frozen harness snapshot re-exec, matching bin/basalt-lane.sh.
# shellcheck source=_tac-freeze.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/_tac-freeze.sh"
__tac_freeze_reexec "$@"

_SCRIPT_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
_SCRIPT_REPO="$(cd "$_SCRIPT_DIR/.." && pwd)"

# Lock class by mode: --serve and plain hold take --class serve (runs beside
# CI batch); --smoke takes --class measure (excludes batch and serve).
_FERMION_CLASS=serve
_FERMION_CLEAR_STALE=0
for _arg in "$@"; do
    case "$_arg" in
        --smoke|--autotune) _FERMION_CLASS=measure ;;
        # --clear-stale and --dry-run take no lock: one clears a verified
        # orphan, the other only reads and prints.
        --clear-stale|--dry-run) _FERMION_CLEAR_STALE=1 ;;
        *) ;;
    esac
done
_FERMION_HELD="${HEAVY_JOB_HELD:-}"
[[ "$_FERMION_HELD" == "1" ]] && _FERMION_HELD=measure
if (( _FERMION_CLEAR_STALE == 0 )) \
    && [[ "$_FERMION_HELD" != "measure" && "$_FERMION_HELD" != "$_FERMION_CLASS" ]]
then
    exec "$_SCRIPT_REPO/bin/heavy-job" --class "$_FERMION_CLASS" \
        --timeout "${FERMION_LOCK_WAIT_S:-120}" \
        "${BASH:-bash}" "${BASH_SOURCE[0]}" "$@"   # exit 3 = lock busy, 4 = measure-in-serve refusal
fi

REPO="${REPO:-$_SCRIPT_REPO}"
# shellcheck source=01-constants.sh
source "$REPO/scripts/01-constants.sh"
# shellcheck source=_tac-bin-lib.sh
source "$_SCRIPT_DIR/_tac-bin-lib.sh"

if [[ "${FERMION_ENABLE:-}" == "0" ]]
then
    __fermion_warn "fermion-lane: REFUSING — FERMION_ENABLE=0 on this box's host profile"
    exit 1
fi

# ---- arguments ------------------------------------------------------------
SMOKE=0
AUTOTUNE=0
OUT=""
CLEAR_STALE=0
DRY_RUN=0
SERVE=0
HOLD_S=0
MODEL_DIR="${FERMION_MODEL_DIR:-${LLAMA_MODEL_DIR:-}/Neutrino-2}"
WEIGHTS=""
MODEL_NAME="${FERMION_MODEL_NAME:-neutrino-2}"
MODEL_EXPLICIT=0
PORT="${FERMION_PORT:-18096}" # box-literal-ok: lane default, host profile FERMION_PORT overrides
CTX="${FERMION_MAX_CONTEXT:-32768}"
KV="${FERMION_KV:-auto}"
ALIAS="${FERMION_SERVED_NAME:-}"
while (( $# ))
do
    case "$1" in
        --smoke) SMOKE=1; shift ;;
        --autotune) AUTOTUNE=1; shift ;;
        --out) OUT="${2:?--out needs a path}"; shift 2 ;;
        --clear-stale) CLEAR_STALE=1; shift ;;
        --dry-run) DRY_RUN=1; shift ;;
        --serve) SERVE=1; shift ;;
        --hold) HOLD_S="${2:?--hold needs seconds}"; shift 2 ;;
        --model-dir) MODEL_DIR="${2:?--model-dir needs a path}"; shift 2 ;;
        --weights) WEIGHTS="${2:?--weights needs a path}"; shift 2 ;;
        --model) MODEL_NAME="${2:?--model needs a name}"; MODEL_EXPLICIT=1; shift 2 ;;
        --port) PORT="${2:?--port needs a number}"; shift 2 ;;
        --ctx) CTX="${2:?--ctx needs a number}"; shift 2 ;;
        --kv) KV="${2:?--kv needs a mode}"; shift 2 ;;
        --alias) ALIAS="${2:?--alias needs a name}"; shift 2 ;;
        *) __fermion_warn "fermion-lane: unknown argument: $1"; exit 2 ;;   # 2 = usage error
    esac
done

# Validate every argument that can be known wrong BEFORE the window
# stands anything down: the server discovering an invalid --kv/--ctx
# inside the window costs a production stand-down for a typo.
if ! [[ "$PORT" =~ ^[0-9]+$ ]] || (( PORT < 1 || PORT > 65535 ))
then
    __fermion_warn "fermion-lane: unknown argument value: --port $PORT (want 1-65535)"
    exit 2   # 2 = usage error
fi
if ! [[ "$CTX" =~ ^[0-9]+$ ]] || (( CTX < 1 ))
then
    __fermion_warn "fermion-lane: unknown argument value: --ctx $CTX (want a positive integer)"
    exit 2   # 2 = usage error
fi
if ! [[ "$HOLD_S" =~ ^[0-9]+$ ]]
then
    __fermion_warn "fermion-lane: unknown argument value: --hold $HOLD_S (want seconds >= 0)"
    exit 2   # 2 = usage error
fi
case "$KV" in
    auto|compact|balanced|fp16|fkv5) : ;;
    *)
        __fermion_warn "fermion-lane: unknown argument value: --kv $KV" \
            "(want auto|compact|balanced|fp16|fkv5, the engine's own choices)"
        exit 2   # 2 = usage error
        ;;
esac

if (( CLEAR_STALE == 1 ))
then
    __fermion_clear_stale_server "stale"
    exit $?
fi

if [[ -n "$WEIGHTS" ]]
then
    if [[ ! -f "$WEIGHTS" ]]
    then
        __fermion_warn "fermion-lane: REFUSING — no .weights file at $WEIGHTS"
        exit 1
    fi
    MODEL_DIR="$(dirname "$(readlink -f "$WEIGHTS")")"
fi

FERMION_BIN="${FERMION_BIN:-$HOME/fermion-venv/bin/fermion}"
if [[ ! -x "$FERMION_BIN" ]]
then
    __fermion_warn "fermion-lane: REFUSING — no Fermion binary at $FERMION_BIN (set FERMION_BIN)"
    exit 1
fi
if [[ ! -d "$MODEL_DIR" ]]
then
    __fermion_warn "fermion-lane: REFUSING — no Fermion model dir at $MODEL_DIR (set FERMION_MODEL_DIR)"
    exit 1
fi
if [[ -z "$WEIGHTS" ]]
then
    WEIGHTS="$(find -L "$MODEL_DIR" -maxdepth 1 -type f -name '*.weights' \
        ! -iname '*-draft-*.weights' ! -iname 'draft-*.weights' \
        ! -iname '*-draft.weights' | sort | head -n 1)"
fi
if [[ -z "$WEIGHTS" || ! -f "$WEIGHTS" ]]
then
    __fermion_warn "fermion-lane: REFUSING — no non-draft .weights file in $MODEL_DIR"
    exit 1
fi
if [[ -n "${TAC_HOST_PROFILE_MATCHED:-}" && "$TAC_HOST_PROFILE_MATCHED" != "1" ]]
then
    __fermion_warn "fermion-lane: REFUSING — the host profile did not match; nothing was stood down"
    exit 1
fi
# The engine resolves the default model by CANONICAL filename inside
# FERMION_MODEL_DIR (neutrino-2-server.weights); --weights only sets that
# directory.  A draft companion or a renamed pack named here would
# therefore load a different file than the operator named, silently.
# Refuse both by name; an explicit --model is the operator naming the
# engine-side identity themselves.
_weights_base="$(basename "$WEIGHTS")"
case "${_weights_base,,}" in
    *-draft-*.weights|draft-*.weights|*-draft.weights)
        __fermion_warn "fermion-lane: REFUSING — $_weights_base is a speculative" \
            "draft companion, not a standalone server pack; nothing was stood down"
        exit 1
        ;;
    *) : ;;
esac
if (( MODEL_EXPLICIT == 0 )) && [[ "$_weights_base" != "neutrino-2-server.weights" ]]
then
    __fermion_warn "fermion-lane: REFUSING — --weights names $_weights_base but the" \
        "engine resolves $MODEL_NAME as neutrino-2-server.weights in $MODEL_DIR;" \
        "pass --model explicitly if that is really the pack to serve"
    exit 1
fi

if (( DRY_RUN == 1 ))
then
    _dry_pids="$(__fermion_port_pids)"
    echo "fermion-lane dry-run: nothing loaded, bound, locked, or stood down"
    echo "  binary : $FERMION_BIN"
    echo "  weights: $WEIGHTS"
    echo "  command: FERMION_MODEL_DIR=$MODEL_DIR $FERMION_BIN serve $MODEL_NAME" \
        "--host 127.0.0.1 --port $PORT --ctx $CTX --kv $KV${ALIAS:+ --served-model-name $ALIAS}"
    if [[ -n "$_dry_pids" ]]
    then
        echo "  port   : $PORT HELD by pid(s) $_dry_pids — a real run refuses or clears only a verified Fermion holder"
    else
        echo "  port   : $PORT free"
    fi
    if (( SMOKE == 1 ))
    then
        echo "  mode   : --smoke (measure lock + clean-room window; production tenants stood down, then restored)"
    else
        echo "  mode   : serve (serve lock + window; production tenants stood down, then restored on exit)"
    fi
    echo "  health : GET http://127.0.0.1:$PORT/health (200 = loaded), smoke POST /v1/chat/completions"
    exit 0
fi

SUSPEND="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
LANE="$(_tac_cuda_lane_unit)"
if [[ -z "$LANE" ]]
then
    __fermion_warn "fermion-lane: REFUSING — no CUDA lane resolved (host profile not loaded)"
    exit 1
fi

LOGDIR="${LLM_STATE_DIR:-$HOME/.llm}/autotune-logs"
mkdir -p "$LOGDIR"
LOG="$LOGDIR/fermion-lane-$(date -u +%Y%m%d-%H%M%S).log"
SERVER_LOG="$LOGDIR/fermion-lane-server-$(date -u +%Y%m%d-%H%M%S).log"

_FERMION_PGID=""
_KEEPER_STARTED=0

# __fermion_stop — signal the process group this script started, then clear
# any verified leftover server on $PORT.
__fermion_stop() {
    local _i
    if [[ -z "$_FERMION_PGID" ]]
    then
        __fermion_clear_stale_server "leftover" \
            || __fermion_warn "fermion-lane: WARNING — leftover server not cleared"
        return 0
    fi
    # swallow-ok: the process group may already have exited; that is the end state sought
    kill -- "-$_FERMION_PGID" 2>/dev/null
    for (( _i = 1; _i <= 30; _i++ ))
    do
        # swallow-ok: rc 1 from kill -0 means the process group is gone
        kill -0 -- "-$_FERMION_PGID" 2>/dev/null || break
        sleep 1
    done
    # swallow-ok: probe decides only whether SIGKILL is required; stderr is noise
    if kill -0 -- "-$_FERMION_PGID" 2>/dev/null
    then
        __fermion_warn "fermion-lane: server group $_FERMION_PGID outlived SIGTERM — sending SIGKILL"
        # swallow-ok: an already-dead process group is the desired end state
        kill -9 -- "-$_FERMION_PGID" 2>/dev/null
    fi
    _FERMION_PGID=""
    __fermion_clear_stale_server "leftover" \
        || __fermion_warn "fermion-lane: WARNING — leftover server not cleared"
}

# __fermion_release — idempotent EXIT trap restoring server, keeper, and lane.
__fermion_release() {
    __fermion_stop
    if (( _KEEPER_STARTED == 1 ))
    then
        # swallow-ok: a keeper that already stopped is the desired state; window still restores
        systemctl --user stop standby-keeper.service >/dev/null 2>&1
        _KEEPER_STARTED=0
    fi
    _tac_measurement_window_exit
}

# __fermion_health — echo /health body; rc 0 when the server answers HTTP 200.
__fermion_health() {
    local _code _body _tmp
    _tmp="$(mktemp)"
    # swallow-ok: connection refused while the engine boots is the not-yet-loaded answer
    _code="$(curl -s -o "$_tmp" -w '%{http_code}' --max-time 4 "http://127.0.0.1:$PORT/health" 2>/dev/null || true)"
    _body="$(cat "$_tmp" 2>/dev/null || true)" # swallow-ok: empty temp file simply reads empty body
    rm -f "$_tmp"
    printf '%s' "$_body"
    [[ "$_code" == "200" ]] && ! [[ "$_body" =~ \"loading\"[[:space:]]*:[[:space:]]*true ]]
}

# __fermion_wait_loaded <seconds> — poll /health until ready or server dies.
__fermion_wait_loaded() {
    local _bound="${1:-180}" _i
    for (( _i = 1; _i <= _bound; _i++ ))
    do
        __fermion_health >/dev/null && return 0
        local _group_dead=0
        if [[ -n "$_FERMION_PGID" ]]
        then
            # swallow-ok: kill -0 rc 1 means the started process group has exited
            kill -0 -- "-$_FERMION_PGID" 2>/dev/null || _group_dead=1
        fi
        if (( _i > 5 && _group_dead == 1 )) && [[ -z "$(__fermion_port_pids)" ]]
        then
            __fermion_warn "fermion-lane: the started server died before loading — see $SERVER_LOG"
            return 1
        fi
        sleep 1
    done
    return 1
}

# __fermion_smoke — run one OpenAI chat completion and report token usage.
__fermion_smoke() {
    local _out _model_id _payload
    _model_id="${ALIAS:-$MODEL_NAME}"
    _payload="{\"model\":\"${_model_id}\","
    _payload+="\"messages\":[{\"role\":\"user\",\"content\":\"Reply with OK.\"}],"
    _payload+="\"max_tokens\":32,\"temperature\":0.2,\"stream\":false}"
    _out="$(mktemp)"
    if ! curl -sS --max-time 180 "http://127.0.0.1:$PORT/v1/chat/completions" \
        -H 'Content-Type: application/json' \
        -d "$_payload" \
        -o "$_out" 2>>"$LOG"
    then
        rm -f "$_out"
        return 1
    fi
    "${TAC_PYTHON:-$REPO/.venv/bin/python3}" - "$_out" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
u = d.get("usage") or {}
msg = ((d.get("choices") or [{}])[0].get("message") or {}).get("content") or ""
print("usage   prompt=%d completion=%d total=%d"
      % (u.get("prompt_tokens", 0), u.get("completion_tokens", 0), u.get("total_tokens", 0)))
print("reply   %s" % (msg.strip()[:120] or "<empty>"))
PY
    local _rc=$?
    rm -f "$_out"
    return "$_rc"
}

if ! __fermion_clear_stale_server "stale"
then
    exit 1
fi

trap '__fermion_release' EXIT
trap 'exit 143' TERM   # 143 = 128 + SIGTERM: run EXIT restore trap, then die
trap 'exit 130' INT    # 130 = 128 + SIGINT: run EXIT restore trap on Ctrl-C

{
    echo "=== fermion-lane started $(date -Iseconds)"
    echo "=== model  : $MODEL_NAME ($WEIGHTS)"
    echo "=== binary : $FERMION_BIN"
    echo "=== lane held down: $LANE   suspend: $SUSPEND   port: $PORT"
    echo "=== kv=$KV ctx=$CTX model_dir=$MODEL_DIR"
    echo "=== log    : $LOG"
    echo "=== server log: $SERVER_LOG"
} | tee -a "$LOG"

if _tac_gpu_foreign_owner
then
    __fermion_warn "fermion-lane: REFUSING — the GPU belongs to another agent's run; nothing was stood down"
    exit 5   # 5 = another tenant owns the card: not ours to take
fi

if (( SMOKE == 0 && AUTOTUNE == 0 )); then SERVE=1; fi
if (( SERVE == 1 && SMOKE == 0 && AUTOTUNE == 0 )); then export TAC_WINDOW_PURPOSE=serve; fi
exec </dev/null

_win_rc=0
_tac_measurement_window_enter "fermion-lane" "$SUSPEND" "$REPO" "$LANE" "$LOG" 90 2 || _win_rc=$?
if (( _win_rc != 0 ))
then
    echo "=== fermion-lane refusing (window rc=$_win_rc)" >> "$LOG"
    exit "$_win_rc"
fi
echo "=== card at start: $(_tac_gpu_used_mib) MiB used" | tee -a "$LOG"

# swallow-ok: a keeper that will not start is reported on the next line and the run continues
if systemctl --user start standby-keeper.service >/dev/null 2>&1
then
    _KEEPER_STARTED=1
else
    __fermion_warn "fermion-lane: WARNING — standby-keeper did not start; the card may clamp"
fi

# __fermion_start [kv] — launch fermion serve in its own session for clean group stop.
__fermion_start() {
    local _kv="${1:-$KV}"
    local -a _cmd=(
        "$FERMION_BIN" serve "$MODEL_NAME"
        --host 127.0.0.1 --port "$PORT"
        --ctx "$CTX" --kv "$_kv"
    )
    [[ -n "$ALIAS" ]] && _cmd+=(--served-model-name "$ALIAS")
    setsid env FERMION_MODEL_DIR="$MODEL_DIR" "${_cmd[@]}" >"$SERVER_LOG" 2>&1 &
    _FERMION_PGID=$!
}

# __fermion_sample_clocks <csv> — background SM clock sampler for the
# thermal clamp gate (canonical 7-column clocks.py shape).
__fermion_sample_clocks() {
    local _csv="$1"
    : > "$_csv"
    (
        while :; do
            local _q="clocks.sm,clocks.max.sm,temperature.gpu"
            _q+=",clocks_throttle_reasons.active,power.draw"
            _q+=",utilization.memory,utilization.gpu"
            nvidia-smi --query-gpu="$_q" \
                --format=csv,noheader,nounits \
                2>/dev/null | tr -d ' ' >> "$_csv" # swallow-ok: missing nvidia-smi row is skipped
            sleep 1
        done
    ) >/dev/null 2>&1 &
    printf '%s\n' "$!"
}

if (( AUTOTUNE == 1 ))
then
    _py="${TAC_PYTHON:-$REPO/.venv/bin/python3}"
    _work="$(mktemp -d)"
    _confirm_args=()
    for _kv in ${FERMION_KV_LIST:-auto compact balanced fp16 fkv5}
    do
        echo "=== autotune candidate kv=$_kv ctx=$CTX" | tee -a "$LOG"
        __fermion_start "$_kv"
        if ! __fermion_wait_loaded 180
        then
            __fermion_warn "fermion-lane: kv=$_kv did not load; candidate unmeasured"
            __fermion_stop
            continue
        fi
        _sampler="$(__fermion_sample_clocks "$_work/$_kv.csv")"
        if PYTHONPATH="$REPO" "$_py" -m tools.autotune basalt-probe --engine fermion \
            --port "$PORT" --depths "${FERMION_DEPTHS:-0,8192}" --reps "${FERMION_REPS:-3}" \
            --out "$_work/$_kv.json" 2>&1 | tee -a "$LOG"
        then
            _confirm_args+=(--candidate "$_kv=$_work/$_kv.json,$_work/$_kv.csv")
        else
            __fermion_warn "fermion-lane: kv=$_kv probe failed; candidate unmeasured"
        fi
        # swallow-ok: sampler may already have exited; its csv is what matters
        kill "$_sampler" 2>/dev/null || true
        __fermion_stop
    done
    if (( ${#_confirm_args[@]} == 0 ))
    then
        __fermion_warn "fermion-lane: no KV candidate measured; nothing recorded"
        rm -rf "$_work"
        exit 1
    fi
    _rc=0
    PYTHONPATH="$REPO" "$_py" -m tools.autotune basalt-confirm --engine fermion \
        "${_confirm_args[@]}" --ctx "$CTX" --out "${OUT:-$LOGDIR/fermion-autotune.json}" \
        2>&1 | tee -a "$LOG" || _rc=$?
    rm -rf "$_work"
    if (( _rc == 0 || _rc == 3 )); then exit 0; fi
    exit "$_rc"
fi

__fermion_start "$KV"
echo "=== server group $_FERMION_PGID" | tee -a "$LOG"

if ! __fermion_wait_loaded 180
then
    __fermion_warn "fermion-lane: the engine did not report healthy within 180 s — see $SERVER_LOG"
    tail -20 "$SERVER_LOG" >> "$LOG"
    exit 1
fi
echo "=== loaded: $(__fermion_health)" | tee -a "$LOG"

if (( SMOKE == 1 ))
then
    if __fermion_smoke
    then
        echo "=== smoke: ok" | tee -a "$LOG"
    else
        __fermion_warn "fermion-lane: the smoke generation failed — see $LOG"
        exit 1
    fi
else
    echo "=== serving http://127.0.0.1:$PORT/v1 — Ctrl-C restores the lane" | tee -a "$LOG"
    if (( HOLD_S > 0 ))
    then
        sleep "$HOLD_S"
    else
        while :; do sleep 5; done
    fi
fi

# Idempotent release on normal exit as well as via the EXIT trap.
__fermion_release
exit 0
# end of file
