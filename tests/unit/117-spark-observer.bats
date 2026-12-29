#!/usr/bin/env bats
# =============================================================================
# SparkHelper observer capture (2026-12-23): bin/_tac-spark-observer.sh
# wired into bench (11g v25) and autotune (v277).
#
# Wayne approved observer-only CSV capture beside autotune/bench results
# after the read-only ASUS trial.  These falsifiers pin the contract:
# gated asus-n1n-rtx-spark + spark.exe present, silent elsewhere,
# fail-open, nested capture rides the parent, CSV filed beside results
# on stop (including via EXIT trap after TERM).
#
# The stub spark.exe emits the header and rows captured from the real
# trial.csv on the ASUS 2026-12-23, then idles until TERM — the shape
# measured live (rows flushed per sample, TERM leaves a complete CSV).
# Hermetic: stub only, no SparkHelper, no GPU.
# =============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    TMP="$(mktemp -d)"
    export HOME="$TMP/home"; mkdir -p "$HOME"
    mkdir -p "$TMP/results" "$TMP/bin"
    cat > "$TMP/bin/spark.exe" <<'STUB'
#!/usr/bin/env bash
# Stub of SparkHelper monitor: --duration N --csv WINPATH
csv=""
while (( $# > 0 )); do
    case "$1" in
        --csv) csv="$2"; shift 2 ;;
        *) shift ;;
    esac
done
# Windows/UNC path back to a POSIX path for the stub's filesystem.
csv="${csv//\\//}"
csv="/${csv#//wsl.localhost/*/}"
printf '%s\n' 'time,cpu_util,p_util,e_util,cpu_mhz,gpu_w,gpu_c,gpu_mhz,gpu_util,npu_w,gpu_reasons,battery_rate_w,system_draw_w,thermal_max_c,power_meter_w,cpu_w,cpu_power_scope,cpu_power_source' > "$csv"
printf '%s\n' '2026-12-23T15:59:35.5164401+00:00,18.2,33.1,3.3,2869,32.879,66,2203,77,0.000,Reliability,0.000,-0.000,76.1,-,,,' >> "$csv"
printf '%s\n' '2026-12-23T15:59:38.8008979+00:00,19.8,35.1,4.4,3022,33.434,66,2236,79,0.000,Reliability,0.000,-0.000,76.1,-,21.990,CPU cores,NVIDIA FrameView' >> "$csv"
trap 'exit 0' TERM INT
while true; do sleep 0.2; done
STUB
    chmod +x "$TMP/bin/spark.exe"
}

teardown() { rm -rf "$TMP"; }

_run_observer() {
    run env TAC_HOST_PROFILE="$1" TAC_SPARK_EXE="$TMP/bin/spark.exe" \
        TAC_TEST_HERMETIC=1 bash -c '
        source "$1/bin/_tac-spark-observer.sh"
        _tac_spark_observer_start bench "$2"
        echo "pid=${_TAC_SPARK_OBSERVER_PID:-none}"
        echo "held=${TAC_SPARK_OBSERVER_HELD:-unset}"
        sleep 0.5
        _tac_spark_observer_stop
        echo "csv=${_TAC_SPARK_OBSERVER_CSV:-none}"
        echo "held_after=${TAC_SPARK_OBSERVER_HELD:-unset}"
        _tac_spark_observer_stop
        echo "stop2_rc=$?"
    ' _ "$REPO_ROOT" "$TMP/results"
}

@test "spark observer: non-ASUS profile is a silent no-op" {
    _run_observer intel-xe-cuda
    [ "$status" -eq 0 ]
    [[ "$output" == *"pid=none"* ]]
    [[ "$output" != *"spark-observer:"* ]]
    [ -z "$(ls -A "$TMP/results")" ]
}

@test "spark observer: opt-out env is a silent no-op on ASUS" {
    run env TAC_HOST_PROFILE=asus-n1n-rtx-spark TAC_SPARK_OBSERVER=off \
        TAC_SPARK_EXE="$TMP/bin/spark.exe" bash -c '
        source "$1/bin/_tac-spark-observer.sh"
        _tac_spark_observer_start bench "$2"
        echo "pid=${_TAC_SPARK_OBSERVER_PID:-none}"
    ' _ "$REPO_ROOT" "$TMP/results"
    [ "$status" -eq 0 ]
    [[ "$output" == *"pid=none"* ]]
    [[ "$output" != *"spark-observer:"* ]]
}

@test "spark observer: ASUS capture files CSV beside results on stop" {
    _run_observer asus-n1n-rtx-spark
    [ "$status" -eq 0 ]
    [[ "$output" == *"held=1"* ]]
    [[ "$output" == *"held_after=unset"* ]]
    [[ "$output" == *"stop2_rc=0"* ]]
    [[ "$output" == *"telemetry filed:"*"(2 samples)"* ]]
    local csv
    csv="$(ls "$TMP/results"/spark-bench-*.csv)"
    [ "$(head -1 "$csv")" = 'time,cpu_util,p_util,e_util,cpu_mhz,gpu_w,gpu_c,gpu_mhz,gpu_util,npu_w,gpu_reasons,battery_rate_w,system_draw_w,thermal_max_c,power_meter_w,cpu_w,cpu_power_scope,cpu_power_source' ]
    [ "$(wc -l < "$csv")" -eq 3 ]
    grep -q 'Reliability' "$csv"
}

@test "spark observer: the monitor inherits no caller fds" {
    # The wedge shape: a caller fd (BATS TAP pipe, heavy-job lock) held by
    # the 86400 s monitor after the caller finished.  Open fd 9 in the
    # holder, start the stub, and read the monitor's own fd table.
    run env TAC_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_SPARK_EXE="$TMP/bin/spark.exe" TAC_TEST_HERMETIC=1 bash -c '
        source "$1/bin/_tac-spark-observer.sh"
        exec 9>"$2/held-fd"
        _tac_spark_observer_start bench "$2/results"
        sleep 0.5
        ls -l "/proc/$_TAC_SPARK_OBSERVER_PID/fd"
        _tac_spark_observer_stop
    ' _ "$REPO_ROOT" "$TMP"
    [ "$status" -eq 0 ] || { echo "rc=$status: $output"; return 1; }
    [[ "$output" != *"held-fd"* ]] \
        || { echo "monitor inherited the caller fd: $output"; return 1; }
}

@test "spark observer: nested start rides the parent capture" {
    run env TAC_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_SPARK_EXE="$TMP/bin/spark.exe" TAC_SPARK_OBSERVER_HELD=1 bash -c '
        source "$1/bin/_tac-spark-observer.sh"
        _tac_spark_observer_start autotune-row3 "$2"
        echo "pid=${_TAC_SPARK_OBSERVER_PID:-none}"
    ' _ "$REPO_ROOT" "$TMP/results"
    [ "$status" -eq 0 ]
    [[ "$output" == *"pid=none"* ]]
    [ -z "$(ls -A "$TMP/results")" ]
}

@test "spark observer: missing spark.exe on ASUS warns and proceeds" {
    run env TAC_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_SPARK_EXE="$TMP/bin/absent.exe" bash -c '
        source "$1/bin/_tac-spark-observer.sh"
        _tac_spark_observer_start bench "$2"
        echo "start_rc=$?"
        echo "pid=${_TAC_SPARK_OBSERVER_PID:-none}"
    ' _ "$REPO_ROOT" "$TMP/results"
    [ "$status" -eq 0 ]
    [[ "$output" == *"spark.exe not found"* ]]
    [[ "$output" == *"start_rc=0"* ]]
    [[ "$output" == *"pid=none"* ]]
}

@test "spark observer: hermetic without explicit exe spawns nothing" {
    run env -u TAC_SPARK_EXE TAC_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_TEST_HERMETIC=1 bash -c '
        source "$1/bin/_tac-spark-observer.sh"
        _tac_spark_observer_start bench "$2"
        echo "pid=${_TAC_SPARK_OBSERVER_PID:-none}"
    ' _ "$REPO_ROOT" "$TMP/results"
    [ "$status" -eq 0 ]
    [[ "$output" == *"pid=none"* ]]
    [[ "$output" != *"spark-observer:"* ]]
}

@test "spark observer: dead monitor warns on stop, never fails the run" {
    printf '#!/usr/bin/env bash\nexit 3\n' > "$TMP/bin/spark.exe"
    chmod +x "$TMP/bin/spark.exe"
    _run_observer asus-n1n-rtx-spark
    [ "$status" -eq 0 ]
    [[ "$output" == *"capture produced no CSV"* ]]
    [[ "$output" == *"csv=none"* ]]
}

@test "spark observer: TERM through EXIT trap still files the CSV" {
    cat > "$TMP/holder.sh" <<EOF
#!/usr/bin/env bash
source "$REPO_ROOT/bin/_tac-spark-observer.sh"
_tac_spark_observer_start bench "$TMP/results"
trap '_tac_spark_observer_stop' EXIT
trap 'exit 143' TERM
while true; do sleep 0.2; done
EOF
    env TAC_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_SPARK_EXE="$TMP/bin/spark.exe" bash "$TMP/holder.sh" \
        >"$TMP/holder.log" 2>&1 &
    local holder=$!
    sleep 1
    kill -TERM "$holder"
    wait "$holder" || [ "$?" -eq 143 ]
    local csv
    csv="$(ls "$TMP/results"/spark-bench-*.csv)"
    [ "$(wc -l < "$csv")" -eq 3 ]
    grep -q 'telemetry filed' "$TMP/holder.log"
}
