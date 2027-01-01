#!/usr/bin/env bats
# Module Version: 1
#   v1 (2027-01-01): `model bench --status` and the bench's run record.  On 2026-12-31 a
#     live speed-only bench was SIGKILLed because /tmp/llm-bench.lock held a bare PID: the
#     holder could not be asked what it was doing, and a stale marker looked the same as a
#     live run.  These cases pin that a holder is now identified by mode and rows, that a
#     live run is distinguishable from a stale marker, and that the record dies with the
#     lock so it can never describe a run that has finished.

# setup — one sandbox per case.  LLM_BENCH_LOCK_FILE points into it, so no case can read
# or write the real /tmp/llm-bench.lock and none can see another's run record.
setup() {
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
    SANDBOX="$BATS_TEST_TMPDIR"
    LOCK="$SANDBOX/bench.lock"
}

# status — `model bench --status` in a subshell that has sourced env.sh.  Only the three
# helpers this subcommand calls are reduced (the console's printers), so the real
# dispatcher, the real --status body and 11g's real record readers all execute.
status() {
    run env HOME="$HOME" TAC_TEST_TMPDIR="$TAC_TEST_TMPDIR" TAC_CACHE_DIR="$TAC_CACHE_DIR" \
        LLM_BENCH_LOCK_FILE="$LOCK" bash -c '
        source "$1/env.sh" >/dev/null 2>&1
        C_Reset=""; C_Success=""; C_Warning=""; C_Error=""; C_Dim=""; C_Text=""
        __tac_info() { printf "%s %s\n" "$1" "$2"; }
        model bench --status
    ' _ "$REPO_ROOT"
}

# hold_lock [holder-pid] — hold LOCK's mutex in a background process and wait until it is
# really held.  Returns the holder's pid via HOLDER.  The mutex file, not the marker, is
# what flock is attached to (11g's comment explains why it is never unlinked).
hold_lock() {
    local _marker="$SANDBOX/held.marker"
    ( flock -n 9 || exit 1; : > "$_marker"; exec sleep 20 ) 9>"${LOCK}.mutex" &
    HOLDER=$!
    local _w=0
    while [[ ! -e "$_marker" ]] && (( _w < 100 )); do sleep 0.05; _w=$((_w + 1)); done
    [ -e "$_marker" ] || { kill "$HOLDER" 2>/dev/null || true; echo "the mutex was never held"; return 1; }
}

# release_lock — stop the holder started by hold_lock, if it is still running.
release_lock() {
    [[ -n "${HOLDER:-}" ]] || return 0
    kill "$HOLDER" 2>/dev/null || true
    wait "$HOLDER" 2>/dev/null || true
    HOLDER=""
}

# write_record <pid> <started> <mode> <rows> — a run record in the bench's own format.
write_record() {
    printf 'pid=%s\nstarted=%s\nmode=%s\nrows=%s\n' "$1" "$2" "$3" "$4" > "${LOCK}.run"
}

@test "status: a live run names its mode and rows, not just a PID" {
    # Catches the 2026-12-31 failure directly: a holder described only by its PID, which
    # is what made a live speed-only run look killable.
    hold_lock
    printf '4242\n' > "$LOCK"
    write_record 4242 "$(( $(date +%s) - 90 ))" "speed-only" "6 15"
    status
    release_lock
    [ "$status" -eq 3 ] || { echo "a live run did not exit 3: $output"; return 1; }
    [[ "$output" == *"RUNNING"* ]] || { echo "no RUNNING line: $output"; return 1; }
    [[ "$output" == *"PID 4242"* ]] || { echo "the owner was not named: $output"; return 1; }
    [[ "$output" == *"speed-only"* ]] || { echo "the mode was not reported: $output"; return 1; }
    [[ "$output" == *"6 15"* ]] || { echo "the selectors were not reported: $output"; return 1; }
}

@test "status: a stale marker is not reported as a live run" {
    # Catches the inverse error — treating a leftover marker as a holder — which would
    # make a finished run look unkillable and a fresh bench look refused.
    printf '4242\n' > "$LOCK"
    write_record 4242 "$(date +%s)" "speed+eval" "all rows"
    status
    [ "$status" -eq 0 ] || { echo "a stale marker did not exit 0: $output"; return 1; }
    [[ "$output" == *"STALE"* ]] || { echo "a stale marker was not named: $output"; return 1; }
    [[ "$output" != *"RUNNING"* ]] || { echo "a stale marker was reported live: $output"; return 1; }
}

@test "status: idle is stated when nothing holds the lock" {
    # Catches a status that always finds a run (or prints nothing at all).
    status
    [ "$status" -eq 0 ] || { echo "idle did not exit 0: $output"; return 1; }
    [[ "$output" == *"IDLE"* ]] || { echo "idle was not stated: $output"; return 1; }
}

@test "status: a live holder with no record is named, and its mode is not invented" {
    # Catches a status that prints a plausible default mode for a holder it cannot
    # describe — the silent-default shape: the operator reads "speed-only" and kills it.
    hold_lock
    printf '4242\n' > "$LOCK"
    status
    release_lock
    [ "$status" -eq 3 ] || { echo "a live run did not exit 3: $output"; return 1; }
    [[ "$output" == *"PID 4242"* ]] || { echo "the owner was not named: $output"; return 1; }
    [[ "$output" == *"No run record"* ]] || { echo "the missing record was not admitted: $output"; return 1; }
    [[ "$output" != *"speed-only"* && "$output" != *"speed+eval"* && "$output" != *"eval-only"* ]] \
        || { echo "a mode was invented for an unknown holder: $output"; return 1; }
}

@test "record: the bench writes its mode and selectors, and removes them on release" {
    # Catches a record that is written but never cleared (it would describe a finished run
    # to the next status) and one whose mode ignores the eval flags.
    run bash -c '
        repo="$1"; shift
        lock="$1"; shift
        C_Reset=""; C_Success=""; C_Warning=""; C_Error=""; C_Dim=""; C_Text=""
        __tac_info() { :; }
        __llm_atomic_replace_file() { mv -f "$1" "$2"; }
        for _fn in __bench_write_run_record __bench_run_record_field __bench_run_record_report
        do
            eval "$(sed -n "/^function ${_fn}()/,/^}$/p" "$repo/scripts/11g-llm-bench.sh")"
        done
        __bench_write_run_record "$lock.run" "speed-only" 6 15 || { echo "write failed"; exit 1; }
        printf "mode=%s rows=%s pid=%s\n" \
            "$(__bench_run_record_field "$lock.run" mode)" \
            "$(__bench_run_record_field "$lock.run" rows)" \
            "$(__bench_run_record_field "$lock.run" pid)"
        rm -f "$lock.run"
        if __bench_run_record_field "$lock.run" mode; then echo "a removed record still read"; exit 1; fi
        if __bench_run_record_report "$lock.run"; then echo "a removed record still reported"; exit 1; fi
        echo "gone"
    ' _ "$REPO_ROOT" "$LOCK"
    [ "$status" -eq 0 ] || { echo "record round-trip failed: $output"; return 1; }
    [[ "$output" =~ mode=speed-only\ rows=6\ 15\ pid=[0-9]+ ]] \
        || { echo "the record did not round-trip: $output"; return 1; }
    [[ "$output" == *"gone"* ]] || { echo "a removed record was still reported: $output"; return 1; }
}

@test "record: the report shows a human age and start time, never a raw epoch" {
    # Catches a report that leaks epoch seconds into the operator's view.
    run bash -c '
        repo="$1"; shift
        C_Reset=""; C_Success=""; C_Warning=""; C_Error=""; C_Dim=""; C_Text=""
        __tac_info() { printf "%s\n" "$2"; }
        for _fn in __bench_run_record_field __bench_run_record_report
        do
            eval "$(sed -n "/^function ${_fn}()/,/^}$/p" "$repo/scripts/11g-llm-bench.sh")"
        done
        printf "pid=7\nstarted=%s\nmode=eval-only\nrows=all rows\n" "$(( $(date +%s) - 150 ))" > "$1"
        __bench_run_record_report "$1"
    ' _ "$REPO_ROOT" "$SANDBOX/rec"
    [ "$status" -eq 0 ] || { echo "report failed: $output"; return 1; }
    [[ "$output" == *"owner PID 7"* ]] || { echo "the owner was not named: $output"; return 1; }
    [[ "$output" == *"2m30s ago"* ]] || { echo "no readable age: $output"; return 1; }
    [[ "$output" == *"mode eval-only"* ]] || { echo "the mode was not reported: $output"; return 1; }
    [[ "$output" != *"$(date +%s)"* ]] || { echo "a raw epoch leaked into the report: $output"; return 1; }
}
