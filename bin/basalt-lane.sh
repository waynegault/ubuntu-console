#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# basalt-lane.sh — serve a .basalt pack through the Basalt engine on this box, then put the lane back.
# Module Version: 23
#   v23 (2026-12-28): document __basalt_usage() and __basalt_warn() (§18.3 9.5).
#   v22 (2026-12-28): add explicit *) default arm to top-level help case (§18.3 4.2.4).
#   v21 (2026-12-27): fix swallow-ok marker quality (1 see/orphan/short, 1 short) in basalt lane helpers.
#   v20 (2026-12-26): the clock sampler captures the canonical 7-column
#     shape (sm,max,temp,throttle,power,util.memory,utilization.gpu).
#     With sm/max/temp alone, clocks.py judged the idle gaps BETWEEN
#     probe requests — utilisation ~0, clock parked — as a clamp;
#     utilization.gpu as column 7 lets it judge loaded samples only.
#     Columns 4-6 keep their canonical meanings (throttle mask, power,
#     bus) so no reader misreads utilisation as a throttle mask.
#   v19 (2026-12-22): lane restart semantics — a Basalt python server that
#     outlived its lane wrapper (own session, PPID 1) held the port
#     unloaded, the replacement died 'port in use', and wait-loaded polled
#     the ORPHAN's health for the full 240 s.  Now: a verified stale
#     Basalt server on the port is cleared before the window stands
#     production down (foreign holder refused by name), stop kills the
#     actual server pids as well as the launcher group so no orphan is
#     created, wait-loaded fails fast when the started server died, and
#     --clear-stale does the verified clear on its own.
#   v18 (2026-12-21): restore executable bit stripped by snapshot push.
#   v17 (2026-12-21): cheap refusals (unknown argument, missing binary,
#     missing pack, unmatched profile) precede lane resolution, so they
#     refuse by name on any box — previously a box with no resolved lane
#     masked them behind "no CUDA lane resolved", and the refusal cases
#     were only hermetic on the ASUS.
#   v16 (2026-12-21): restore executable bit stripped by snapshot push.
#   v15 (2026-12-20): BASALT_ENABLE is read — a profile declaring 0 (the
#     Dell) refuses direct invocation before any lane is resolved or stood
#     down; it was declared by both confs and read by nothing.
#   v12 (2026-12-19): heavy-job exit codes split — 3 lock busy (retryable),
#     4 measure-inside-serve policy refusal; comment only, guard unchanged.
#   v11 (2026-12-19): lock classes — --serve/plain hold takes heavy-job
#     --class serve (never blocked by CI batch, never blocks it), while
#     --smoke/--autotune take --class measure (excludes batch and serve).
#   v9 (2026-12-18): sampler subshell redirected >/dev/null 2>&1 — under
#     command substitution it inherited the pipe and $(...) never returned,
#     hanging autotune 40+ min with the engine loaded. Probe/confirm output
#     teed to terminal as well as log (progress, no silent waits).
#   v4 (2026-12-18): --serve is not a measurement: model use passes it, the
#     window skips the CI contention gate/runner hold (still suspend, lane
#     stand-down, drain), and stdin is /dev/null so no /dev/tty prompt can
#     wedge a background lane. --smoke remains a measurement and keeps the gate.
#   v3 (2026-12-18): bounded heavy-job wait (BASALT_LOCK_WAIT_S, default
#     120 s, exit 3 naming the holder) instead of queueing forever behind
#     an unrelated holder while model use burns its load timeout.
#   v2 (2026-12-18): every literal exit code is classified in place (2 usage, 5 another tenant's
#     card, 130/143 signal) so the §18.3 code-count ratchet reads them rather than re-baselining
#     them; no behaviour change.
#   v1 (2026-12-18): first cut, from the measured trial on asus-n1n-rtx-spark.  Basalt v0.8.0
#     loads 30.3 GiB in 24.5 s and decoded at 97.0 tok/s, but it REFUSED to start beside the
#     production lane: the carve is 24,576 MiB, the Qwen4 lane holds 20,616 of it, and Basalt
#     needs 529 MiB for its expert cache after reserving its own ~3.8 GiB of non-expert weights
#     — it found ~160 MiB free.  So this is a card-taking switch, not a second server: it uses
#     the SAME hardened window as bench-rows.sh (suspend hold, CI gate, clean-room stand-down,
#     clear-VRAM baseline, and a restore trap), because a hand-rolled stop/start is exactly how
#     the lane gets left down.
#
# WHY THE FLAGS ARE NOT DEFAULTS OF OURS.
#   --ple-io ram is required HERE, not optional: the store is on /dev/sdd, which reports
#   ROTA=1, and `direct` reads the n-gram table at random — Basalt itself warns it "can stall a
#   prompt for minutes".  It costs 10.73 GiB of RAM, which this box has.
#   --vram-reserve-mib does NOT exist in v0.8.0 (docs/arm64.md describes a newer revision), so
#   the reservation cannot be tuned here.
#
# STOPPING IT NEEDS THE PROCESS GROUP.  `bin/basalt serve` spawns a python `serve.server` and a
# child `bin/basalt --serve`; killing the launcher alone left the engine holding 19 GiB and made
# the returning lane sit at 503 "Loading model" for five minutes.  This script starts the pair in
# its own session and signals the GROUP.
#
# usage: basalt-lane.sh [--smoke] [--serve] [--autotune] [--hold SECONDS] [--clear-stale]
#   --clear-stale    clear a verified stale Basalt server on --port and exit
#        [--pack PATH] [--port N] [--ctx N] [--kv TYPE] [--out RECORD.json]
#   --serve          serving, not measuring: no CI contention gate/prompt
#   --smoke          load, run ONE generation, print its timings, and restore
#   --autotune       sweep KV types in ONE window, endpoint-probe each at
#                    depth 0/8192, write the depth-confirm record to --out
#   --hold SECONDS   serve for SECONDS (default 0 = until interrupted), then restore
#   Any failure still runs the restore trap: the lane is put back before this script exits.
set -uo pipefail

# Print CLI usage summary for basalt-lane.sh.
__basalt_usage() {
    sed -n '/^# usage:/,/^#   Any failure/p' "$0" | sed 's/^# \{0,1\}//'
}

case "${1:-}" in
    -h|--help) __basalt_usage; exit 0 ;;
    *) : ;;
esac

# Emit a warning message to stderr.
__basalt_warn() { printf '%s\n' "$*" >&2; }

# __basalt_port_pids — pids listening on $PORT plus any serve.server naming
# it; the union catches a server that is up but not yet listening.
__basalt_port_pids() {
    local _pids=""
    # swallow-ok: absent ss just means the pgrep term alone names the server
    if command -v ss >/dev/null 2>&1
    then
        # swallow-ok: ss without process permission prints no pid= fields
        _pids=$(ss -ltnpH "sport = :$PORT" 2>/dev/null \
            | sed -n 's/.*pid=\([0-9][0-9]*\).*/\1/p')
    fi
    # swallow-ok: pgrep rc 1 means no serve.server names this port
    _pids="$_pids $(pgrep -f "serve\.server.*--port $PORT( |$)" 2>/dev/null || true)"
    # swallow-ok: grep rc 1 on an empty list is the free-port answer
    printf '%s\n' "$_pids" | tr ' ' '\n' | sort -un | grep -vx "$$" || true
}

# __basalt_pid_is_basalt <pid> — true only when the cmdline proves this pid
# is a Basalt server for $PORT; a recycled or foreign pid is never signalled.
__basalt_pid_is_basalt() {
    local _cmd=""
    [[ -r "/proc/$1/cmdline" ]] || return 1
    _cmd=$(tr '\0' ' ' < "/proc/$1/cmdline")
    [[ "$_cmd" == *serve.server* && "$_cmd" == *"--port $PORT"* ]] && return 0
    [[ "$_cmd" == *basalt* && "$_cmd" == *"--model "* ]]
}

# __basalt_clear_stale_server [reason] — clear a verified Basalt server
# holding $PORT whose lane wrapper is gone, or refuse a foreign holder by
# name.  The engine python runs in its own session and outlives the
# launcher group, so group signalling alone strands it (2026-12-22).
__basalt_clear_stale_server() {
    local _reason="${1:-stale}" _pids _pid _i _health _pgid
    _pids=$(__basalt_port_pids)
    [[ -n "$_pids" ]] || return 0
    for _pid in $_pids
    do
        if ! __basalt_pid_is_basalt "$_pid"
        then
            __basalt_warn "basalt-lane: REFUSING — port $PORT is held by foreign pid $_pid" \
                "(not a Basalt server); nothing was stood down"
            return 1
        fi
    done
    # swallow-ok: unreachable health is reported as such in the clear line
    _health=$(curl -s --max-time 2 "http://127.0.0.1:$PORT/health" 2>/dev/null || true)
    __basalt_warn "basalt-lane: clearing $_reason Basalt server on port $PORT (health: ${_health:-unreachable})"
    for _pid in $_pids
    do
        # swallow-ok: a pid that already exited is the state sought
        _pgid=$(ps -o pgid= -p "$_pid" 2>/dev/null | tr -d ' ' || true)
        if [[ "$_pgid" == "$_pid" ]]
        then
            # swallow-ok: group already gone is the desired end state
            kill -TERM -- "-$_pid" 2>/dev/null || true
        else
            # swallow-ok: pid already gone is the desired end state
            kill -TERM "$_pid" 2>/dev/null || true
        fi
    done
    for (( _i = 1; _i <= 15; _i++ ))
    do
        [[ -z "$(__basalt_port_pids)" ]] && return 0
        sleep 1
    done
    __basalt_warn "basalt-lane: stale server outlived SIGTERM — sending SIGKILL"
    for _pid in $(__basalt_port_pids)
    do
        __basalt_pid_is_basalt "$_pid" || continue
        # swallow-ok: pid already gone is the desired end state
        kill -KILL "$_pid" 2>/dev/null || true
    done
    for (( _i = 1; _i <= 5; _i++ ))
    do
        [[ -z "$(__basalt_port_pids)" ]] && return 0
        sleep 1
    done
    __basalt_warn "basalt-lane: REFUSING — port $PORT still held after SIGKILL; nothing was stood down"
    return 1
}


# TAC_HARNESS_SNAPSHOT support, then shared helpers — the same preamble as bench-rows.sh, by
# realpath so the ~/.local/bin symlink, worktrees and secondary clones all resolve.
# shellcheck source=_tac-freeze.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/_tac-freeze.sh"
__tac_freeze_reexec "$@"

_SCRIPT_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
_SCRIPT_REPO="$(cd "$_SCRIPT_DIR/.." && pwd)"

# Lock class by mode, scanned before the lock is taken: serving is not
# measurement, so --serve (and a plain hold) takes the serve lock and runs
# beside a CI batch holder; --smoke quotes timings and --autotune measures,
# so both take the measure lock, which excludes batch and serve alike.
# Re-entrant through HEAVY_JOB_HELD (heavy-job decides pass-through).
_BASALT_CLASS=serve
_BASALT_CLEAR_STALE=0
for _arg in "$@"; do
    case "$_arg" in
        --smoke|--autotune) _BASALT_CLASS=measure ;;
        --clear-stale) _BASALT_CLEAR_STALE=1 ;;
        *) ;;  # every other flag leaves the serve class standing
    esac
done
# Pass through only when the enclosing session already holds enough:
# measure holds both locks, batch/serve hold their own class.  Anything
# else re-execs through heavy-job, which takes the missing lock (or
# refuses measure-inside-serve by name rather than deadlocking).
_BASALT_HELD="${HEAVY_JOB_HELD:-}"
[[ "$_BASALT_HELD" == "1" ]] && _BASALT_HELD=measure
if (( _BASALT_CLEAR_STALE == 0 )) && [[ "$_BASALT_HELD" != "measure" && "$_BASALT_HELD" != "$_BASALT_CLASS" ]]
then
    exec "$_SCRIPT_REPO/bin/heavy-job" --class "$_BASALT_CLASS" \
        --timeout "${BASALT_LOCK_WAIT_S:-120}" \
        "${BASH:-bash}" "${BASH_SOURCE[0]}" "$@"   # exit 3 = lock busy, 4 = measure-in-serve refusal
fi

REPO="${REPO:-$_SCRIPT_REPO}"
# The host profile supplies this box's store and lane, so neither is pasted here.
# shellcheck source=01-constants.sh
source "$REPO/scripts/01-constants.sh"
# shellcheck source=_tac-bin-lib.sh
source "$_SCRIPT_DIR/_tac-bin-lib.sh"
if [[ "${BASALT_ENABLE:-}" == "0" ]]
then
    __basalt_warn "basalt-lane: REFUSING — BASALT_ENABLE=0 on this box's host profile (Basalt is Spark-only)"
    exit 1
fi
# ---- arguments ------------------------------------------------------------
# Parsed, and the binary/pack refusals taken, BEFORE the lane is resolved
# (v17): every refusal knowable without the card must name itself, never be
# masked by lane resolution on a box whose profile did not load.
SMOKE=0
CLEAR_STALE=0
SERVE=0
AUTOTUNE=0
OUT=""
HOLD_S=0
PACK="${BASALT_PACK:-${LLAMA_MODEL_DIR:-}/qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt}"
PORT="${BASALT_PORT:-18095}"
CTX="${BASALT_MAX_CONTEXT:-32768}"
KV="${BASALT_KV:-int8}"
PLE_IO="${BASALT_PLE_IO:-ram}"
while (( $# ))
do
    case "$1" in
        --smoke) SMOKE=1; shift ;;
        --clear-stale) CLEAR_STALE=1; shift ;;
        --autotune) AUTOTUNE=1; shift ;;
        --kv) KV="${2:?--kv needs a type}"; shift 2 ;;
        --out) OUT="${2:?--out needs a path}"; shift 2 ;;
        --serve) SERVE=1; shift ;;
        --hold) HOLD_S="${2:?--hold needs seconds}"; shift 2 ;;
        --pack) PACK="${2:?--pack needs a path}"; shift 2 ;;
        --port) PORT="${2:?--port needs a number}"; shift 2 ;;
        --ctx) CTX="${2:?--ctx needs a number}"; shift 2 ;;
        *) __basalt_warn "basalt-lane: unknown argument: $1"; exit 2 ;;   # 2 = usage error
    esac
done

if (( CLEAR_STALE == 1 ))
then
    __basalt_clear_stale_server "stale"
    exit $?
fi

BASALT_BIN="${BASALT_BIN:-$HOME/basalt/current/bin/basalt}"
if [[ ! -x "$BASALT_BIN" ]]
then
    __basalt_warn "basalt-lane: REFUSING — no Basalt binary at $BASALT_BIN (set BASALT_BIN)"
    exit 1
fi
if [[ ! -f "$PACK" ]]
then
    __basalt_warn "basalt-lane: REFUSING — no .basalt pack at $PACK (set BASALT_PACK or --pack)"
    exit 1
fi
if [[ -n "${TAC_HOST_PROFILE_MATCHED:-}" && "$TAC_HOST_PROFILE_MATCHED" != "1" ]]
then
    __basalt_warn "basalt-lane: REFUSING — the host profile did not match; nothing was stood down"
    exit 1
fi

SUSPEND="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
LANE="$(_tac_cuda_lane_unit)"
if [[ -z "$LANE" ]]
then
    __basalt_warn "basalt-lane: REFUSING — no CUDA lane resolved (host profile not loaded)"
    exit 1
fi

LOGDIR="${LLM_STATE_DIR:-$HOME/.llm}/autotune-logs"
mkdir -p "$LOGDIR"
LOG="$LOGDIR/basalt-lane-$(date -u +%Y%m%d-%H%M%S).log"
SERVER_LOG="$LOGDIR/basalt-lane-server-$(date -u +%Y%m%d-%H%M%S).log"

# ---- state this script owns, so the trap can undo exactly it --------------
_BASALT_PGID=""
_KEEPER_STARTED=0

# __basalt_serve_pids — the server's pids, read from the wheel/engine command lines; used only
# for the report, because the stop signals the process GROUP.
__basalt_serve_pids() {
    pgrep -f "basalt.*--model $PACK" | tr '\n' ' '
}

# __basalt_stop — signal the session this script started, then PROVE it is gone.
# A group kill is the only reliable stop: the wrapper and the engine are two processes, and
# leaving the engine alive keeps 19 GiB of the carve and strands the returning lane at 503.
__basalt_stop() {
    local _i
    if [[ -z "$_BASALT_PGID" ]]
    then
        # No launcher group, but the engine python may still hold the port.
        __basalt_clear_stale_server "leftover" || __basalt_warn "basalt-lane: WARNING — leftover server not cleared"
        return 0
    fi
    # swallow-ok: the group may already be gone; that IS the state this function seeks
    kill -- "-$_BASALT_PGID" 2>/dev/null
    for (( _i = 1; _i <= 30; _i++ ))
    do
        # swallow-ok: rc 1 from this probe means the group is gone, which ends the wait
        kill -0 -- "-$_BASALT_PGID" 2>/dev/null || break
        sleep 1
    done
    # swallow-ok: this probe decides only whether a SIGKILL is needed; its stderr says nothing
    if kill -0 -- "-$_BASALT_PGID" 2>/dev/null
    then
        __basalt_warn "basalt-lane: the server group $_BASALT_PGID outlived SIGTERM — sending SIGKILL"
        # swallow-ok: an already-dead group is the desired end state; nothing is reported twice
        kill -9 -- "-$_BASALT_PGID" 2>/dev/null
    fi
    _BASALT_PGID=""
    # The engine python runs in its own session and survives the launcher
    # group; clearing the verified server pids is what actually frees the
    # port and the card for the returning production lane.
    __basalt_clear_stale_server "leftover" || __basalt_warn "basalt-lane: WARNING — leftover server not cleared"
}

# __basalt_release — undo everything in reverse order: server, keeper, window (which restores
# the production lane).  Idempotent, so the EXIT trap can run it after a signal trap.
__basalt_release() {
    __basalt_stop
    if (( _KEEPER_STARTED == 1 ))
    then
        # swallow-ok: a keeper that already stopped is the state sought; the window still restores
        systemctl --user stop standby-keeper.service >/dev/null 2>&1
        _KEEPER_STARTED=0
    fi
    _tac_measurement_window_exit
}

# __basalt_health — echo the /health body; rc 0 when it reports loaded.
__basalt_health() {
    local _h
    # swallow-ok: "connection refused" while the engine boots is the not-yet-loaded answer
    _h="$(curl -s --max-time 4 "http://127.0.0.1:$PORT/health" 2>/dev/null)"
    printf '%s' "$_h"
    # Basalt serialises /health with json.dumps defaults: '"loaded": true'
    # (space after the colon).  The compact form never occurs; match either,
    # and never while it still reports loading.
    [[ "$_h" =~ \"loaded\"[[:space:]]*:[[:space:]]*true ]] \
        && ! [[ "$_h" =~ \"loading\"[[:space:]]*:[[:space:]]*true ]]
}

# __basalt_wait_loaded <seconds> — poll until the engine reports loaded.
__basalt_wait_loaded() {
    local _bound="${1:-180}" _i
    for (( _i = 1; _i <= _bound; _i++ ))
    do
        __basalt_health >/dev/null && return 0
        # Fail fast, not at the bound: the started group is gone AND no
        # server pid names the port, so nothing can still load (the
        # port-in-use death, 2026-12-22).  The grace covers a launcher
        # that forks the python server into its own session.
        local _group_dead=0
        if [[ -n "$_BASALT_PGID" ]]
        then
            # swallow-ok: kill rc 1 means the started group is gone
            kill -0 -- "-$_BASALT_PGID" 2>/dev/null || _group_dead=1
        fi
        if (( _i > 10 && _group_dead == 1 )) && [[ -z "$(__basalt_port_pids)" ]]
        then
            __basalt_warn "basalt-lane: the started server died before loading — see $SERVER_LOG"
            return 1
        fi
        sleep 1
    done
    return 1
}

# __basalt_smoke — one generation through the OpenAI surface, printing its own timings.
# The JSON the engine returns carries `timings` with prompt_per_second / predicted_per_second,
# which is what a figure has to be quoted from — not a wall clock around the curl.
__basalt_smoke() {
    local _out
    _out="$(mktemp)"
    if ! curl -sS --max-time 180 "http://127.0.0.1:$PORT/v1/chat/completions" \
        -H 'Content-Type: application/json' \
        -d '{"messages":[{"role":"user","content":"In two sentences, what is a GPU memory carve?"}],"max_tokens":96,"temperature":0.2,"stream":false}' \
        -o "$_out" 2>>"$LOG"
    then
        rm -f "$_out"
        return 1
    fi
    # The repo's own interpreter (AGENTS §2): TAC_PYTHON from the profile layer, never a bare
    # python3 that may resolve to a different 3.x than the one this repo is provisioned against.
    "${TAC_PYTHON:-$REPO/.venv/bin/python3}" - "$_out" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
t = d.get("timings") or {}
print("prompt  %d tok @ %.1f tok/s" % (t.get("prompt_n", 0), t.get("prompt_per_second", 0.0)))
print("decode  %d tok in %.0f ms -> %.1f tok/s"
      % (t.get("predicted_n", 0), t.get("predicted_ms", 0.0), t.get("predicted_per_second", 0.0)))
print("drafts  %d accepted of %d" % (t.get("draft_n_accepted", 0), t.get("draft_n", 0)))
PY
    local _rc=$?
    rm -f "$_out"
    return "$_rc"
}

# A stale server from a dead wrapper is cleared (foreign holder refused)
# BEFORE the window stands production down — never poll its health.
if ! __basalt_clear_stale_server "stale"
then
    exit 1
fi

trap '__basalt_release' EXIT
trap 'exit 143' TERM   # 143 = 128 + SIGTERM: run the EXIT restore trap, then die
trap 'exit 130' INT    # 130 = 128 + SIGINT: the same, for Ctrl-C

{
    echo "=== basalt-lane started $(date -Iseconds)"
    echo "=== pack   : $PACK"
    echo "=== binary : $BASALT_BIN"
    echo "=== lane held down: $LANE   suspend: $SUSPEND   port: $PORT"
    echo "=== kv=$KV ctx=$CTX ple-io=$PLE_IO"
    echo "=== log    : $LOG"
    echo "=== server log: $SERVER_LOG"
} | tee -a "$LOG"

# Another tenant's GPU lock is not ours to stand down for — same rule and exit code as
# bench-rows.sh (5 = the card belongs to someone else).
if _tac_gpu_foreign_owner
then
    __basalt_warn "basalt-lane: REFUSING — the GPU belongs to another agent's run; nothing was stood down"
    exit 5   # 5 = another tenant owns the card: not ours to take, and not a restart's to fix
fi

# Serving is not a measurement row: CI contention cannot contaminate a
# number that is never taken, so --serve (and plain hold) skips the CI gate
# and runner hold; --smoke quotes timings, so it keeps them. Either way the
# lane never prompts: stdin is detached before the window opens.
if (( SMOKE == 0 && AUTOTUNE == 0 )); then SERVE=1; fi
if (( SERVE == 1 && SMOKE == 0 && AUTOTUNE == 0 )); then export TAC_WINDOW_PURPOSE=serve; fi
exec </dev/null
# The hardened window: suspend hold, CI gate (rc 7, measurement only),
# clean-room stand-down, clear-VRAM baseline.
_win_rc=0
_tac_measurement_window_enter "basalt-lane" "$SUSPEND" "$REPO" "$LANE" "$LOG" 90 2 || _win_rc=$?
if (( _win_rc != 0 ))
then
    echo "=== basalt-lane refusing (window rc=$_win_rc)" >> "$LOG"
    exit "$_win_rc"
fi
echo "=== card at start: $(_tac_gpu_used_mib) MiB used" | tee -a "$LOG"

# The card must not clamp mid-serve: Basalt holds a wake request only on Windows, so under WSL
# the keeper is the only thing standing between a load and a 3 W card (measured 2026-12-15/16).
# swallow-ok: a keeper that will not start is reported on the next line and the run continues
if systemctl --user start standby-keeper.service >/dev/null 2>&1
then
    _KEEPER_STARTED=1
else
    __basalt_warn "basalt-lane: WARNING — standby-keeper did not start; the card may clamp"
fi

# __basalt_start <kv> — own session, so wrapper AND engine go down together.
__basalt_start() {
    setsid "$BASALT_BIN" serve "$PACK" --kv "$1" --max-context "$CTX" \
        --ple-io "$PLE_IO" --port "$PORT" >"$SERVER_LOG" 2>&1 &
    _BASALT_PGID=$!
}

# __basalt_sample_clocks <csv> — background SM clock sampler for the
# thermal clamp gate; echoes its pid.  Absent nvidia-smi = no samples,
# which telemetry reads as unknown, never fabricated.  The query is the
# canonical clocks.py shape with utilization.gpu LAST (column 7): the
# judge keeps loaded samples only, so the idle gaps between probe
# requests (util ~0, clock parked) are not read as a clamp.
__basalt_sample_clocks() {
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
    # One window, every KV candidate: restoring production between
    # candidates would cost a multi-minute reload each.  basalt-bench
    # format is undocumented, so candidates are endpoint-probed
    # (tools/autotune/basalt_bench.py) at depth 0 and 8192.
    _py="${TAC_PYTHON:-$REPO/.venv/bin/python3}"
    _work="$(mktemp -d)"
    _confirm_args=()
    for _kv in ${BASALT_KV_LIST:-int8 fp16 nvfp4 k8v4}
    do
        echo "=== autotune candidate kv=$_kv ctx=$CTX" | tee -a "$LOG"
        __basalt_start "$_kv"
        if ! __basalt_wait_loaded 240
        then
            __basalt_warn "basalt-lane: kv=$_kv did not load; candidate unmeasured"
            __basalt_stop
            continue
        fi
        _sampler="$(__basalt_sample_clocks "$_work/$_kv.csv")"
        if PYTHONPATH="$REPO" "$_py" -m tools.autotune basalt-probe \
            --port "$PORT" --depths 0,8192 --reps "${BASALT_REPS:-3}" \
            --out "$_work/$_kv.json" 2>&1 | tee -a "$LOG"
        then
            _confirm_args+=(--candidate "$_kv=$_work/$_kv.json,$_work/$_kv.csv")
        else
            __basalt_warn "basalt-lane: kv=$_kv probe failed; candidate unmeasured"
        fi
        # swallow-ok: sampler may already be gone; its csv is what matters
        kill "$_sampler" 2>/dev/null # swallow-ok: sampler may already be gone
        __basalt_stop
    done
    if (( ${#_confirm_args[@]} == 0 ))
    then
        __basalt_warn "basalt-lane: no KV candidate measured; nothing recorded"
        rm -rf "$_work"
        exit 1
    fi
    _rc=0
    PYTHONPATH="$REPO" "$_py" -m tools.autotune basalt-confirm \
        "${_confirm_args[@]}" --ctx "$CTX" --out "${OUT:-$LOGDIR/basalt-autotune.json}" \
        2>&1 | tee -a "$LOG" || _rc=$?
    rm -rf "$_work"
    # 0 certified, 3 provisional: both are records; only failure is 1.
    if (( _rc == 0 || _rc == 3 )); then exit 0; fi
    exit "$_rc"
fi

__basalt_start "$KV"
echo "=== server group $_BASALT_PGID; pids: $(__basalt_serve_pids)" | tee -a "$LOG"

if ! __basalt_wait_loaded 240
then
    __basalt_warn "basalt-lane: the engine did not report loaded within 240 s — see $SERVER_LOG"
    tail -20 "$SERVER_LOG" >> "$LOG"
    exit 1
fi
echo "=== loaded: $(__basalt_health)" | tee -a "$LOG"

if (( SMOKE == 1 ))
then
    if __basalt_smoke
    then
        echo "=== smoke: ok" | tee -a "$LOG"
    else
        __basalt_warn "basalt-lane: the smoke generation failed — see $LOG"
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

# The EXIT trap stops the server, the keeper, and restores the lane.  Nothing to do here.
exit 0

# end of file
