# shellcheck shell=bash
# --- Fragment: _tac-spark-observer ---
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 6
#   v6 (2026-12-29): the monitor spawn closes inherited fds >= 3 and takes
#     stdin from /dev/null.  It inherited the caller's fds, so a bench run
#     under BATS left spark.exe (duration 86400) holding the suite's TAP
#     pipe open after the last case: every case passed and the file still
#     hit CI's 900 s bound (run 52530899257; reproduced locally, the
#     orphaned monitor was the pipe's only remaining writer).  A lock fd
#     inherited the same way would hold the heavy-job lock for a day.
#   v5 (2026-12-29): suppress interactive bash job-control noise ([1] PID /
#     [1]+ Terminated) when spawning spark.exe from a sourced shell function.
#   v4 (2026-12-28): document 3 observer functions directly above definitions (§18.3 9.5).
#   v3 (2026-12-28): add explicit *) default arm to observer opt-out case (§18.3 4.2.4).
#   v2 (2026-12-23): wrap the move-aside swallow so its marker stays inside 120
#     characters (§18.3 8.1.8) — the new file became TRACKED in 54a07b3c and the
#     whole-tree ratchet then counted the line it had not counted while untracked.
#   v1 (2026-12-23): first cut.  Wayne approved wiring SparkHelper
#     observer-only CSV capture into autotune/bench after the read-only
#     trial on the ASUS ProArt P16 (RTX Spark) showed sane 1 Hz telemetry:
#     GPU watts/temp/clock, throttle reasons, thermal zones, CPU watts.
#
# WHAT THIS IS.  A sourced start/stop pair that runs SparkHelper's
# `spark.exe monitor --duration N --csv FILE` beside a measurement window
# (autotune row, bench sweep) and files the CSV beside the run results,
# so a certification carries timestamped thermal/power evidence next to
# it — the evidence that distinguishes a thermal clamp from a standby
# clamp from power policy, instead of arguing from the tps figure alone.
#
# OBSERVER ONLY, by construction.  The only SparkHelper verb invoked is
# `monitor`.  No profiles, no elevated helper, no power-setting writes,
# no clock caps: those would contaminate the measurement or fight the
# AlwaysOn-LLM scheme management (bin/_tac-power-scheme.sh).  If a future
# change wants control, it is a different helper with its own review.
#
# GATED, SILENT ELSEWHERE.  Capture starts only when the host profile is
# asus-n1n-rtx-spark AND spark.exe is present.  Every other box (the
# Dell, generic, CI) is a silent no-op: no warning, no file, no process.
# On the ASUS profile with spark.exe missing, one named warning says
# capture is off, because there it was expected.
#
# FAIL-OPEN, ALWAYS.  A capture failure warns by name and returns 0; the
# measurement proceeds.  Telemetry is evidence about a run, never a
# reason a run does not happen.  The hermetic umbrella
# (TAC_TEST_HERMETIC / TAC_BENCH_HERMETIC) is silent, like the power
# helper: a stubbed run measures nothing and must not spawn the real
# monitor — unless TAC_SPARK_EXE is set explicitly, which is how the
# falsifier suite points the helper at a stub.
#
# NESTING.  A bench that auto-autotunes an untuned row runs autotune as a
# child; the parent's capture already covers the child window, so start
# exports TAC_SPARK_OBSERVER_HELD=1 and a nested start is a no-op.  The
# holder stops its own capture; a nested stop with no pid is a no-op.
#
# CSV PLACEMENT.  spark.exe writes to a Windows-side temp file beside
# itself (measured 2026-12-23: rows flush per sample there, and SIGTERM
# leaves a complete CSV; a WSL UNC path created the file but flushed
# late).  Stop moves it beside the run results under a timestamped name.
# A SIGKILLed holder leaves the temp CSV in place, still timestamped and
# recoverable, rather than losing the window.
#
# ENV
#   TAC_SPARK_OBSERVER=off   opt out entirely (also 0/no/false)
#   TAC_SPARK_EXE            spark.exe path override (WSL path)
#   TAC_SPARK_OBSERVER_DURATION  monitor duration seconds (86400)
#   TAC_SPARK_OBSERVER_DIR   results dir override (caller arg wins)
#
# CALLING CONTRACT.  Source this file, call
# _tac_spark_observer_start <label> [results-dir] from the holder
# process, and _tac_spark_observer_stop on every exit path (EXIT trap /
# cleanup).  Both idempotent per process, always return 0.  After stop,
# _TAC_SPARK_OBSERVER_CSV names the filed CSV (empty if none), for the
# caller to record in result metadata.

_TAC_SPARK_OBSERVER_PID=""
_TAC_SPARK_OBSERVER_CSV=""
_TAC_SPARK_OBSERVER_TMP_CSV=""
_TAC_SPARK_OBSERVER_LOG=""

# Emit a warning from the spark observer helper to stderr.
_tac_spark_warn() {
    printf 'spark-observer: %s\n' "$*" >&2
}

# _tac_spark_observer_exe — resolve spark.exe (WSL path), empty if absent.
_tac_spark_observer_exe() {
    if [[ -n "${TAC_SPARK_EXE:-}" ]]; then
        [[ -x "$TAC_SPARK_EXE" ]] && printf '%s\n' "$TAC_SPARK_EXE"
        return 0
    fi
    local _candidate="${WINDOWS_USER_ROOT:-/mnt/c/Users}/${USER:-wayne}/SparkHelper/spark.exe"
    [[ -x "$_candidate" ]] && printf '%s\n' "$_candidate"
    return 0
}

# _tac_spark_observer_winpath <wsl-path> — Windows path for spark.exe argv.
# wslpath is the honest converter; the /mnt/<drive> sed covers its absence
# for the one shape this helper constructs (a drive-letter path).
_tac_spark_observer_winpath() {
    local _p="$1"
    if command -v wslpath >/dev/null 2>&1; then
        wslpath -w "$_p" 2>/dev/null && return 0 # swallow-ok: conversion failure falls to the drive-letter shape below
    fi
    if [[ "$_p" =~ ^/mnt/([a-zA-Z])/(.*)$ ]]; then
        local _rest="${BASH_REMATCH[2]//\//\\}"
        printf '%s:\\%s\n' "${BASH_REMATCH[1]^^}" "$_rest"
        return 0
    fi
    printf '%s\n' "$_p"
}

# Start the background spark telemetry observer for a measurement window.
_tac_spark_observer_start() {
    local _label="${1:-run}" _dir="${2:-${TAC_SPARK_OBSERVER_DIR:-}}"
    # Already capturing in this process, or an ancestor holds it: covered.
    [[ -n "$_TAC_SPARK_OBSERVER_PID" ]] && return 0
    [[ "${TAC_SPARK_OBSERVER_HELD:-}" == "1" ]] && return 0
    case "${TAC_SPARK_OBSERVER:-on}" in
        0|false|no|off) return 0 ;;
        *) : ;;
    esac
    # Hermetic runs spawn nothing real, unless a stub exe was named.
    if [[ -z "${TAC_SPARK_EXE:-}" ]] && \
       { [[ "${TAC_TEST_HERMETIC:-}" == "1" ]] || [[ "${TAC_BENCH_HERMETIC:-}" == "1" ]]; }; then
        return 0
    fi
    local _profile="${TAC_HOST_PROFILE:-${TAC_HOST_PROFILE_ID:-}}"
    [[ "$_profile" == "asus-n1n-rtx-spark" ]] || return 0 # box-literal-ok: Spark-only tool; the gate is the point
    local _exe=""
    _exe="$(_tac_spark_observer_exe)"
    if [[ -z "$_exe" ]]; then
        _tac_spark_warn "spark.exe not found — capturing no telemetry for this run (TAC_SPARK_EXE overrides the path)"
        return 0
    fi
    [[ -n "$_dir" ]] || _dir="${LLM_STATE_DIR:-$HOME/.llm}"
    # swallow-ok: an uncreatable results dir is reported by name just below
    if ! mkdir -p "$_dir" 2>/dev/null; then
        _tac_spark_warn "results dir $_dir uncreatable — capturing no telemetry for this run"
        return 0
    fi
    local _safe_label="${_label//[^A-Za-z0-9_-]/-}"
    local _stamp=""
    _stamp="$(date +%Y%m%d_%H%M%S)"
    _TAC_SPARK_OBSERVER_CSV="$_dir/spark-${_safe_label}-${_stamp}-$$.csv"
    local _tmp_dir=""
    _tmp_dir="$(dirname "$_exe")/observer-tmp"
    # swallow-ok: an uncreatable temp dir falls back to the results dir below
    mkdir -p "$_tmp_dir" 2>/dev/null || _tmp_dir="$_dir"
    _TAC_SPARK_OBSERVER_TMP_CSV="$_tmp_dir/spark-${_safe_label}-${_stamp}-$$.csv"
    _TAC_SPARK_OBSERVER_LOG="${_TAC_SPARK_OBSERVER_TMP_CSV%.csv}.log"
    local _duration="${TAC_SPARK_OBSERVER_DURATION:-86400}"
    [[ "$_duration" =~ ^[0-9]+$ ]] && (( _duration >= 1 )) || _duration=86400
    local _win_csv=""
    _win_csv="$(_tac_spark_observer_winpath "$_TAC_SPARK_OBSERVER_TMP_CSV")"
    local -a _args=(monitor --duration "$_duration" --csv "$_win_csv")
    local _had_monitor=0
    [[ "$-" == *m* ]] && { _had_monitor=1; set +m; }
    # The monitor must not inherit the caller's fds: it outlives the spawn
    # by design (duration 86400), so an inherited BATS TAP pipe wedges the
    # suite at EOF and an inherited lock fd holds the lock.  Close >= 3 in
    # the spawn subshell, then exec so the pid recorded is the monitor's.
    { ( for _fd_path in /proc/"$BASHPID"/fd/*; do
            _fd_num="${_fd_path##*/}"
            if [[ "$_fd_num" =~ ^[0-9]+$ ]] && (( _fd_num >= 3 )); then
                # swallow-ok: closing an inherited fd that may already be closed
                eval "exec ${_fd_num}>&-" 2>/dev/null || true
            fi
        done
        exec "$_exe" "${_args[@]}" >"$_TAC_SPARK_OBSERVER_LOG" 2>&1 </dev/null
      ) & _TAC_SPARK_OBSERVER_PID=$!; } 2>/dev/null # swallow-ok: silences bash [job] notice; stderr to log
    # swallow-ok: disown prevents interactive [1]+ Terminated notice; stop kills by PID directly
    disown "$_TAC_SPARK_OBSERVER_PID" 2>/dev/null || true
    (( _had_monitor )) && set -m
    export TAC_SPARK_OBSERVER_HELD=1
    printf 'spark-observer: capturing telemetry -> %s\n' "$_TAC_SPARK_OBSERVER_CSV" >&2
    return 0
}

# Stop the background spark telemetry observer and clean up its PID file.
_tac_spark_observer_stop() {
    [[ -n "$_TAC_SPARK_OBSERVER_PID" ]] || return 0
    local _pid="$_TAC_SPARK_OBSERVER_PID"
    _TAC_SPARK_OBSERVER_PID=""
    unset TAC_SPARK_OBSERVER_HELD
    if kill -0 "$_pid" 2>/dev/null; then # swallow-ok: liveness probe; dead monitor skips TERM
        # swallow-ok: TERM to a just-exited monitor is harmless; wait below reaps it
        kill -TERM "$_pid" 2>/dev/null || true
        local _waited=0
        while kill -0 "$_pid" 2>/dev/null && (( _waited < 50 )); do # swallow-ok: liveness probe in TERM grace loop
            sleep 0.1
            _waited=$(( _waited + 1 ))
        done
        if kill -0 "$_pid" 2>/dev/null; then # swallow-ok: liveness probe; dead monitor skips KILL
            # swallow-ok: KILL after a 5s TERM grace; a wedged observer must not hang exit
            kill -KILL "$_pid" 2>/dev/null || true
        fi
    fi
    # swallow-ok: reaping the monitor; its exit status is not the run's verdict
    wait "$_pid" 2>/dev/null || true
    if [[ -s "$_TAC_SPARK_OBSERVER_TMP_CSV" ]]; then
        if [[ "$_TAC_SPARK_OBSERVER_TMP_CSV" != "$_TAC_SPARK_OBSERVER_CSV" ]]; then
            # The Windows monitor can hold the CSV briefly after the WSL
            # interop pid exits (measured live 2026-12-23: first mv
            # refused, manual mv seconds later fine), so retry the move
            # for a few seconds before giving up on filing it.
            local _moved=0 _try=0
            while (( _try < 10 )); do
                if mv -f "$_TAC_SPARK_OBSERVER_TMP_CSV" \
                        "$_TAC_SPARK_OBSERVER_CSV" 2>/dev/null; then # swallow-ok: failed move retries, then warns
                    _moved=1
                    break
                fi
                sleep 0.5
                _try=$(( _try + 1 ))
            done
            if (( _moved == 0 )); then
                _tac_spark_warn "could not file CSV beside results; left at $_TAC_SPARK_OBSERVER_TMP_CSV"
                _TAC_SPARK_OBSERVER_CSV="$_TAC_SPARK_OBSERVER_TMP_CSV"
            fi
        fi
        local _rows=0
        # swallow-ok: an unreadable CSV counts as zero rows and warns below
        _rows="$(wc -l < "$_TAC_SPARK_OBSERVER_CSV" 2>/dev/null || echo 0)"
        if (( _rows > 1 )); then
            printf 'spark-observer: telemetry filed: %s (%s samples)\n' \
                "$_TAC_SPARK_OBSERVER_CSV" "$(( _rows - 1 ))" >&2
        else
            _tac_spark_warn "capture produced no samples: $_TAC_SPARK_OBSERVER_CSV"
            _tac_spark_warn "monitor log: $_TAC_SPARK_OBSERVER_LOG"
        fi
    else
        _tac_spark_warn "capture produced no CSV (monitor log: $_TAC_SPARK_OBSERVER_LOG)"
        _TAC_SPARK_OBSERVER_CSV=""
    fi
    return 0
}

# end of file
