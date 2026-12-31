#!/usr/bin/env bats
# ==============================================================================
# Unit — bin/autotune-rows.sh: a spent CUDA ledger arms a WSL restart
# ==============================================================================
# WHY THIS EXISTS.  Measured 2026-11-17: three runs (`model autotune 8 9 11` twice and
# one `autotune-rows.sh 11 8 9`) each stood the whole clean-room down, found the ledger
# at 63 against a budget of 60, printed "batch exited 4", and put the box back —
# measuring nothing.  The ledger is boot-scoped, so the only remedy is the next boot,
# and the restart that performs it lived in autotune-resume.service alone, which a
# direct `model autotune` never tells.
#
# The expected behaviour, from Wayne's ruling of the same day ("we should have ledger
# checks at the beginning of autotune ... and fix the wiring"):
#   * the ledger is read BEFORE the clean-room, so a doomed run costs nothing;
#   * a spent ledger arms bin/wsl-restart.sh, it does not merely refuse;
#   * a CI job executing on this box DELAYS the arm, it does not cancel the reset: the
#     wrapper waits for the queue and arms on a timer when it is still busy (v59, after
#     Wayne 2026-12-22 "we should be resetting wsl" — the earlier refusal left a spent
#     boot with a resume plan and nothing that would ever produce the next boot);
#   * AUTOTUNE_AUTO_RESTART=0 opts out;
#   * a HEALTHY ledger never arms anything.
#
# FALSIFICATION.  The arm case fails against the pre-change wrapper (which exits 4 and
# arms nothing); the CI case fails against an arm that does not check for workers; the
# healthy case fails against one that arms unconditionally, which would reboot the box
# after every successful sweep.
#
# No env.sh: the wrapper is driven as a subprocess with a recorder standing in for
# bin/wsl-restart.sh, through the seam it already exposes (TAC_RESUME_RESTART_TOOL).
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    SANDBOX="$(mktemp -d)"
    export SANDBOX
    # THE CLEAN-ROOM SEAM.  Without this the wrapper's _tac_cleanroom_enter runs against
    # the LIVE box: it stops the declared census tenants and holds the CI runners, and
    # the batch's own keep_lane_down stops the chat lane.  Measured 2026-11-17: the
    # suite was green while autotune-20261117-100057 left llama-cuda-qwen3coder-30b-chat
    # down for 41 minutes (journal 10:00:58 -> 10:42:32).  TAC_TEST_TMPDIR is the
    # predicate _tac_cleanroom_stops_allowed already reads, so setting it here arms the
    # guard that exists for exactly this and needs no new seam.
    export TAC_TEST_TMPDIR="$SANDBOX"
    # The recorder: every call is a line, so "armed" and "not armed" are countable.
    RECORDER="$SANDBOX/restart-recorder"
    CALLS="$SANDBOX/calls"
    : > "$CALLS"
    # EXPORTED, not merely set: the recorder is a child process, so an unexported
    # RESTART_CALLS reaches it empty and it appends to "/calls" — measured here as
    # "Permission denied" on line 2 of the recorder rather than a failing assertion.
    export RESTART_CALLS="$CALLS"
    cat > "$RECORDER" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$RESTART_CALLS"
EOS
    chmod +x "$RECORDER"
    # A pgrep that answers "no CI worker" unless the case says otherwise.  The worker
    # probe is LIVE state on this box, so without this a real job would decide the case.
    mkdir -p "$SANDBOX/bin"
    cat > "$SANDBOX/bin/pgrep" <<'EOS'
#!/usr/bin/env bash
_c="${STUB_CI_WORKERS:-0}"
printf '%s\n' "$_c"
(( _c > 0 )) || exit 1
exit 0
EOS
    chmod +x "$SANDBOX/bin/pgrep"
    # THE PREDICATE'S OWN SEAM, not the pgrep stub.  _tac_cleanroom_runners_in_flight
    # short-circuits on STUB_CI_WORKERS, so an unset value surveyed THIS box — where the
    # runner is live — and v59's bounded wait then sat through its whole 900 s bound
    # (measured after the arm learned to wait, 2026-12-22).  Exported, so a case that wants
    # "in flight" still says so with `env STUB_CI_WORKERS=1`, which wins over this default.
    export STUB_CI_WORKERS="${STUB_CI_WORKERS:-0}"
    # A systemctl that RECORDS every call and changes nothing.  The clean-room guard
    # refuses the stops under TAC_TEST_TMPDIR, but a guard is a claim until something
    # counts the calls: this stub is what makes "no production unit was stopped" an
    # assertion instead of a hope.  It also keeps the suite from touching the real
    # user manager even if a future edit removes the guard.
    SYSTEMCTL_LOG="$SANDBOX/systemctl.log"
    export SYSTEMCTL_LOG
    : > "$SYSTEMCTL_LOG"
    cat > "$SANDBOX/bin/systemctl" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SYSTEMCTL_LOG"
case "$*" in *is-active*) exit 0 ;; esac
exit 0
EOS
    chmod +x "$SANDBOX/bin/systemctl"
    # A systemd-run that RECORDS its argv and schedules nothing: the deferred arm must be
    # counted, and a case must never create a real transient timer on this box.
    SYSTEMD_RUN_LOG="$SANDBOX/systemd-run.log"
    export SYSTEMD_RUN_LOG
    : > "$SYSTEMD_RUN_LOG"
    cat > "$SANDBOX/bin/systemd-run" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SYSTEMD_RUN_LOG"
exit 0
EOS
    chmod +x "$SANDBOX/bin/systemd-run"
    # Fixture registry: row 999 absent, so a healthy ledger fails fast in the
    # batch instead of reading the operator registry (clone has none).
    printf '1|Chat|chat.gguf|1.0G|Q4/q8_0/q8_0|qwen2|999|8192|8192\n' > "$SANDBOX/models.conf"
}

teardown() {
    rm -rf "$SANDBOX"
}

# run_wrapper <ledger value> — run autotune-rows.sh with the ledger seeded and the
# restart tool recorded.  The row list is deliberately one that would otherwise run, so
# a refusal can only come from the ledger.
run_wrapper() {
    local ledger="$1"; shift
    local ledger_file="$SANDBOX/ledger"
    printf '%s\n' "$ledger" > "$ledger_file"
    # The assignments BELOW the "$@" (a bare `$@` is not a command word, so the
    # assignments stay on the bash invocation).  Putting them before "$@" applied the
    # env to whatever the case prepended — which is how the first three cases ran the
    # wrapper with no HEAVY_JOB_HELD, no ledger override and no recorder.
    #
    # HEAVY_JOB_HELD is the wrapper's own re-entrancy seam: without it the script
    # exec's bin/heavy-job and the case QUEUES on the box-wide lock (measured: it hung
    # to the 300 s timeout rather than failing).  --force-live-fleet bypasses the
    # quiet-fleet gate, which would otherwise refuse because this agent session runs.
    #
    # LLAMA_WATCHDOG_CUDA_SUSPEND_FILE is the TENANCY seam, and it was missing: without
    # it every case acquired the PRODUCTION marker at /dev/shm/llama-watchdog-cuda.suspend,
    # so a real autotune or watchdog holding it made the wrapper refuse at
    # _tac_suspend_acquire and exit 1 before the arm — the case then failed with an empty
    # recorder, intermittently, depending on what the box was doing.  Measured
    # 2026-11-17: the same file passed 4/4 and failed 3/4 on consecutive runs.
    # The wrapper writes its run log under $LLM_STATE_DIR/autotune-logs, so without
    # this pin every arm left a rows-999 log in the LIVE store (286 measured
    # 2026-11-19).  Same class as the tenancy seam documented above.
    #
    # INVESTIGATOR_GPU_LOCK is the FOREIGN-OWNER seam (2026-12-03): the wrapper now
    # refuses before the clean-room when another agent's run holds that lock, and an
    # unset path resolves to the production one — so the HEALTHY control judged the box
    # and printed PRE-FLIGHT while its own assertion was right.
    "$@" env PATH="$SANDBOX/bin:$PATH" \
        HEAVY_JOB_HELD=1 \
        TAC_BENCH_HERMETIC=1 \
        LLM_STATE_DIR="$SANDBOX/.llm" \
        TAC_STATE_DIR="$SANDBOX/tac-state" \
        AUTOTUNE_DRIFT_CACHE="$SANDBOX/tac-state/autotune-vram-drift.cache" \
        LLM_REGISTRY="$SANDBOX/models.conf" \
        RESTART_CALLS="$CALLS" \
        TAC_RESUME_RESTART_TOOL="$RECORDER" \
        CUDA_CYCLE_FILE="$ledger_file" \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$SANDBOX/suspend" \
        INVESTIGATOR_GPU_LOCK="$SANDBOX/nonexistent-gpu.lock" \
        AUTOTUNE_RESTART_DELAY=3 \
        LLAMA_CUDA_LANE_UNIT=llama-cuda-test.service \
        TAC_HOST_PRIMARY_LANE=llama-cuda-test.service \
        bash "$REPO_ROOT/bin/autotune-rows.sh" --force-live-fleet 999 2>&1
}

# run_scope <ledger> <registry> — drive the wrapper with a DERIVED scope (--all-but-done)
# against a fixture registry.  A spent ledger stops the run at the pre-flight, AFTER the row
# list has been printed, so what the scope SELECTED is observable without launching a row.
# LLM_REGISTRY is exported because 01-constants derives it as ${LLM_REGISTRY:-…}.
run_scope() {
    local ledger="$1" reg="$2"
    local ledger_file="$SANDBOX/ledger"
    printf '%s\n' "$ledger" > "$ledger_file"
    env PATH="$SANDBOX/bin:$PATH" \
        HEAVY_JOB_HELD=1 \
        TAC_BENCH_HERMETIC=1 \
        LLM_STATE_DIR="$SANDBOX/.llm" \
        TAC_STATE_DIR="$SANDBOX/tac-state" \
        AUTOTUNE_DRIFT_CACHE="$SANDBOX/tac-state/autotune-vram-drift.cache" \
        LLM_REGISTRY="$reg" \
        RESTART_CALLS="$CALLS" \
        TAC_RESUME_RESTART_TOOL="$RECORDER" \
        CUDA_CYCLE_FILE="$ledger_file" \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$SANDBOX/suspend" \
        INVESTIGATOR_GPU_LOCK="$SANDBOX/nonexistent-gpu.lock" \
        AUTOTUNE_RESTART_DELAY=3 \
        LLAMA_CUDA_LANE_UNIT=llama-cuda-test.service \
        TAC_HOST_PRIMARY_LANE=llama-cuda-test.service \
        bash "$REPO_ROOT/bin/autotune-rows.sh" --force-live-fleet --all-but-done 2>&1
}

@test "ledger: a spent count ARMS the restart instead of only refusing" {
    # The measured fault: three runs refused and armed nothing, so the box stayed on a
    # boot that could not measure.  The arm is the whole point.
    # STUB_CI_WORKERS=0 declares the idle answer: without it this case asked the machine,
    # and on the runner its own job made the wrapper DEFER the arm (run 48887091342).
    run run_wrapper 63 env STUB_CI_WORKERS=0
    [ -e "$CALLS" ]
    grep -q -- '--restart' "$CALLS" \
        || { echo "a spent ledger must ARM the restart; calls: $(cat "$CALLS")"; return 1; }
    [[ "$output" == *"PRE-FLIGHT"* ]]
}


@test "ledger: 50 of 60 arms before clean-room (below one row minimum)" {
    # 2026-12-20: 10 cycles left, a row needs ~13, yet the wrapper entered
    # clean-room, stopped tenants/runners, then halted measuring nothing.
    run run_wrapper 50 env STUB_CI_WORKERS=0
    [[ "$output" == *"PRE-FLIGHT"* ]]
    [[ "$output" == *"10 cycle(s) left"* ]]
    grep -q -- '--restart' "$CALLS"
}

@test "ledger: a CI job in flight DEFERS the arm to a timer, never cancels the reset" {
    # Wayne, 2026-12-22: "we should be resetting wsl".  A restart kills the job, and a
    # killed run is not a cancelled one, so the arm WAITS — bounded — and then arms on a
    # systemd-run timer, instead of refusing and handing back a command (measured 15:20
    # GMT: ledger 57/60, every row deferred to a boot nothing would produce).  AUTOTUNE_
    # CI_WAIT_S=0 skips the wait; the TIMER is what this case counts.
    : > "$SYSTEMD_RUN_LOG"
    run run_wrapper 63 env STUB_CI_WORKERS=1 AUTOTUNE_CI_WAIT_S=0 AUTOTUNE_RESTART_RETRY_S=120
    [[ "$output" == *"restart DEFERRED"* ]] \
        || { echo "deferral not named: $output"; return 1; }
    [[ "$output" == *"restart ARMED (deferred 120s"* ]] \
        || { echo "deferred arm not reported as ARMED: $output"; return 1; }
    grep -q -- '--on-active=120s' "$SYSTEMD_RUN_LOG" \
        || { echo "no deferred arm scheduled: $(cat "$SYSTEMD_RUN_LOG")"; return 1; }
    grep -q -- '--deferred-restart-arm' "$SYSTEMD_RUN_LOG" \
        || { echo "the timer does not re-run the CI wait at fire time: $(cat "$SYSTEMD_RUN_LOG")"; return 1; }
    ! grep -q -- "$RECORDER --restart" "$SYSTEMD_RUN_LOG" \
        || { echo "the timer calls the restart tool blind: $(cat "$SYSTEMD_RUN_LOG")"; return 1; }
    ! grep -q -- '--restart' "$CALLS" \
        || { echo "the restart ran NOW beside a CI job: $(cat "$CALLS")"; return 1; }
}

@test "ledger: a queue that clears DURING the wait still arms immediately" {
    # The other half of v59: waiting must end in an arm the moment the queue empties, not in
    # a timer.  Catches: a wait that can only ever defer, and a probe that cannot see the
    # queue clear.  STUB_CI_WORKERS_FILE is REREAD on every probe, so this case can change
    # the answer mid-wait; a fixed STUB_CI_WORKERS cannot.
    local _workers="$SANDBOX/ci-workers"
    printf '1\n' > "$_workers"
    ( sleep 1; printf '0\n' > "$_workers" ) &
    local _flip=$!
    run run_wrapper 63 env STUB_CI_WORKERS_FILE="$_workers" \
        AUTOTUNE_CI_WAIT_S=60 AUTOTUNE_CI_POLL_S=1
    wait "$_flip" 2>/dev/null || true
    grep -q -- '--restart' "$CALLS" \
        || { echo "a cleared queue must arm now; output: $output"; return 1; }
    [[ "$output" == *"restart ARMED via"* ]] \
        || { echo "immediate arm not reported: $output"; return 1; }
    ! grep -q -- '--on-active' "$SYSTEMD_RUN_LOG" \
        || { echo "a cleared queue must not arm a timer: $(cat "$SYSTEMD_RUN_LOG")"; return 1; }
}

@test "ledger: deferred arm at fire time RE-ARMS while CI is still busy" {
    # v60: a job that started during the deferral must not be cut by the timer.
    : > "$SYSTEMD_RUN_LOG"
    run env PATH="$SANDBOX/bin:$PATH" STUB_CI_WORKERS=1 AUTOTUNE_CI_WAIT_S=0 \
        AUTOTUNE_RESTART_RETRY_S=120 TAC_RESUME_RESTART_TOOL="$RECORDER" \
        RESTART_CALLS="$CALLS" bash "$REPO_ROOT/bin/autotune-rows.sh" --deferred-restart-arm
    [ "$status" -eq 0 ] || { echo "status=$status output=$output"; return 1; }
    grep -q -- '--on-active=120s' "$SYSTEMD_RUN_LOG" \
        || { echo "busy queue did not re-arm: $(cat "$SYSTEMD_RUN_LOG")"; return 1; }
    # v61 falsifier: the stale fired unit must be cleared before systemd-run
    # reuses the name, or the re-arm refuses "already loaded" (2026-12-22).
    grep -q -- '--user stop autotune-restart-arm.timer' "$SYSTEMCTL_LOG" \
        || { echo "stale timer not stopped before re-arm: $(cat "$SYSTEMCTL_LOG")"; return 1; }
    grep -q -- '--user reset-failed autotune-restart-arm.timer autotune-restart-arm.service' "$SYSTEMCTL_LOG" \
        || { echo "stale unit not reset-failed before re-arm: $(cat "$SYSTEMCTL_LOG")"; return 1; }
    ! grep -q -- '--restart' "$CALLS" \
        || { echo "restart ran beside a CI job: $(cat "$CALLS")"; return 1; }
}

@test "ledger: deferred arm at fire time restarts once CI is clear (control)" {
    run env PATH="$SANDBOX/bin:$PATH" STUB_CI_WORKERS=0 AUTOTUNE_CI_WAIT_S=0 \
        TAC_RESUME_RESTART_TOOL="$RECORDER" RESTART_CALLS="$CALLS" \
        bash "$REPO_ROOT/bin/autotune-rows.sh" --deferred-restart-arm
    [ "$status" -eq 0 ] || { echo "status=$status output=$output"; return 1; }
    grep -q -- '--restart' "$CALLS" \
        || { echo "clear queue did not restart; output: $output"; return 1; }
}

@test "ledger: AUTOTUNE_AUTO_RESTART=0 opts out" {
    run run_wrapper 63 env AUTOTUNE_AUTO_RESTART=0
    [[ "$output" == *"restart NOT armed"* ]]
    ! grep -q -- '--restart' "$CALLS"
}

@test "ledger: a HEALTHY count never arms a restart" {
    # The control.  Without it, an arm wired above the ledger test would reboot the box
    # after every successful sweep — worse than the fault it fixes.
    run run_wrapper 3
    ! grep -q -- '--restart' "$CALLS"
    [[ "$output" != *"PRE-FLIGHT"* ]]
}

@test "clean-room: NO production unit is stopped, on any path" {
    # THE CASE THAT WAS MISSING.  Every other case here asserts the arm; none asserted
    # that the run left the box alone, so the suite passed while
    # autotune-20261117-100057 stopped the chat lane and never restored it (journal
    # 10:00:58 -> 10:42:32, 41 minutes).  A test that tears down production and checks
    # only its own subject will pass while doing damage.
    #
    # This covers the WRAPPER's path.  The batch's own keep_lane_down is covered by the
    # case below, because a held suspend marker is what that function keys on and this
    # path never reaches it (the baseline gate refuses first).
    #
    # ONLY the spent-ledger path is driven here.  A healthy ledger launches the real
    # batch, which drains the card and runs a row — measured: it hung this case to the
    # 400 s timeout.  The batch's stop is asserted directly by the next case instead.
    run run_wrapper 63
    local stops
    stops="$(grep -c ' stop ' "$SYSTEMCTL_LOG" || true)"
    [ "$stops" -eq 0 ] \
        || { echo "a test stopped $stops production unit(s):"; grep ' stop ' "$SYSTEMCTL_LOG"; return 1; }
    # The spent-ledger path must not even REACH the clean-room: the pre-flight refuses
    # first, which is the point of the v26 pre-flight.  Asserting the TAC_TEST_TMPDIR
    # refusal here would be wrong — it is the guard of last resort, and this path is
    # supposed to stop earlier than that.
    [[ "$output" == *"PRE-FLIGHT"* ]]
    [[ "$output" != *"clean-room: stopped tenant"* ]] \
        || { echo "the pre-flight did not prevent the clean-room from standing tenants down"; return 1; }
}

@test "clean-room: the batch's keep_lane_down is refused under TAC_TEST_TMPDIR" {
    # THE SECOND, UNGUARDED STOP.  The wrapper's clean-room refuses under TAC_TEST_TMPDIR,
    # but scripts/run-autotune-batch.sh had its OWN stop of the lane (now guarded) with no
    # test predicate at all — which is why the lane went down even though the wrapper's
    # guard fired.  This case drives that function directly: a held suspend marker is the
    # tenancy test it keys on, so without one it returns before the stop and proves
    # nothing.
    printf '%s\n' "$$" > "$SANDBOX/suspend"
    cat > "$SANDBOX/probe.sh" <<'EOS'
set -uo pipefail
source "$1/bin/_tac-bin-lib.sh"
_lane_suspend="$SANDBOX/suspend"
_lane_unit="llama-cuda-test-lane.service"
keep_lane_down() {
    declare -f _tac_suspend_held &>/dev/null || return 0
    _tac_suspend_held "$_lane_suspend" || return 0
    if declare -f _tac_cleanroom_stops_allowed &>/dev/null \
        && ! _tac_cleanroom_stops_allowed; then
        return 0
    fi
    systemctl --user stop "$_lane_unit" >/dev/null
}
keep_lane_down
echo "reached-the-stop"
EOS
    run env PATH="$SANDBOX/bin:$PATH" SANDBOX="$SANDBOX" \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$SANDBOX/suspend" \
        bash "$SANDBOX/probe.sh" "$REPO_ROOT"
    [ "$status" -eq 0 ]
    local stops
    stops="$(grep -c ' stop ' "$SYSTEMCTL_LOG" || true)"
    [ "$stops" -eq 0 ] \
        || { echo "keep_lane_down stopped a unit under TAC_TEST_TMPDIR:"; grep ' stop ' "$SYSTEMCTL_LOG"; return 1; }

    # THE ALLOW ARM.  Unset the test predicate and the same call MUST reach the stop, or
    # the guard is refusing everything and the case above proves nothing.
    : > "$SYSTEMCTL_LOG"
    run env -u TAC_TEST_TMPDIR PATH="$SANDBOX/bin:$PATH" SANDBOX="$SANDBOX" \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$SANDBOX/suspend" \
        bash "$SANDBOX/probe.sh" "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"reached-the-stop"* ]]
    grep -q ' stop ' "$SYSTEMCTL_LOG" \
        || { echo "the ALLOW arm did not reach the stop - the guard refuses everything"; return 1; }
}

@test "scope: --all-but-done does not offer a draft head for a sweep" {
    # Measured 2026-11-23: row 7 of the live registry is
    # NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-NVFP4-LiLiCorr.gguf — a 1.26 GiB `dflash` DRAFT
    # — and `--all-but-done` selected it as a chat model, because the scope skipped only
    # `embedding`.  A draft is passed beside its target as --spec-draft-model, so a sweep for
    # it can only fail.  Its basename carries neither `mtp-` nor `dflash`, so the ARCH is the
    # only signal; LLM_DRAFT_ARCHS is where it is declared.
    local reg="$SANDBOX/models.conf"
    cat > "$reg" <<'EOF'
1|Chat Model|chat.gguf|10G|Q4_K_M/q8_0/q8_0|qwen35|999|8192|6|1024|256|1|256|native|auto|on|0|no|no|no||||||||||||||||||1.1|256|||||||||
2|Draft Head|draft-LiLiCorr.gguf|1.3G|unknown/q8_0/q8_0|dflash|999|262144|10|1024|256|1|1024|llama_server|auto|on|0|no|no|no||||||||||||||||||1.1|256|||||||||
EOF
    run run_scope 63 "$reg"
    # The list is printed before the pre-flight refuses, so the selection is observable.
    [[ "$output" == *"=== autotune 1 row(s): chat.gguf"* ]] \
        || { echo "expected only the chat row; output:"; printf '%s\n' "$output"; return 1; }
    [[ "$output" != *"draft-LiLiCorr.gguf"* ]] \
        || { echo "the draft head was offered for a sweep"; return 1; }
}

@test "ledger: an INTERACTIVE terminal still arms a spent ledger (v33)" {
    # Measured 2026-12-12: `model autotune 3 … 18` was launched by hand in a terminal and left
    # unattended. It spent its 60 cycles on row 6 at 05:23, printed
    #   "=== restart NOT armed: interactive terminal"
    # wrote a 13-row resume plan, and the box sat idle all night with rows 6-18 undone. v32 had
    # deliberately defaulted AUTOTUNE_AUTO_RESTART=0 when stdin and stdout were TTYs, to protect a
    # watcher - but a TTY cannot know whether anyone is still sitting at it, and the wrapper
    # already offers a 10 s cancel popup as the human stop.
    #
    # script(1) gives the wrapper a REAL tty, which is the condition the old default keyed on.
    # It must go through run_wrapper's seams: the first version called the wrapper directly, so it
    # had no HEAVY_JOB_HELD and queued on the box-wide GPU lock until the suite timed out.
    command -v script >/dev/null || skip "script(1) not available"
    export -f run_wrapper 2>/dev/null || true
    local ledger_file="$SANDBOX/ledger"
    printf '63\n' > "$ledger_file"
    run script -qec "env STUB_CI_WORKERS=0 PATH='$SANDBOX/bin:$PATH' HEAVY_JOB_HELD=1 \
        TAC_BENCH_HERMETIC=1 LLM_STATE_DIR='$SANDBOX/.llm' TAC_STATE_DIR='$SANDBOX/tac-state' \
        RESTART_CALLS='$CALLS' TAC_RESUME_RESTART_TOOL='$RECORDER' CUDA_CYCLE_FILE='$ledger_file' \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE='$SANDBOX/suspend' \
        INVESTIGATOR_GPU_LOCK='$SANDBOX/nonexistent-gpu.lock' AUTOTUNE_RESTART_DELAY=3 \
        bash '$REPO_ROOT/bin/autotune-rows.sh' --force-live-fleet 999 < /dev/null" /dev/null
    [[ "$output" != *"interactive terminal"* ]] \
        || { echo "a spent ledger must not stand down on a TTY"; return 1; }
    # If the wrapper never reached the ledger, $CALLS is empty and a bare grep would "pass" by
    # absence - so require the recorder to exist before judging the arm.
    [ -e "$CALLS" ] || { echo "the wrapper never armed anything under a TTY (no recorder)"; return 1; }
    grep -q -- '--restart' "$CALLS" \
        || { echo "an interactive spent ledger must ARM; calls: $(cat "$CALLS")"; return 1; }
}

@test "chunk: five GGUF rows plan 3 this boot, 2 deferred, plan written before the batch" {
    # Pure arithmetic first: 60 left, est 20, min 13, five rows.
    run bash -c "source '$REPO_ROOT/bin/_tac-bin-lib.sh'; \
        _tac_autotune_chunk_rows 60 20 13 5; _tac_autotune_chunk_rows 50 20 13 5; \
        _tac_autotune_chunk_rows 10 20 13 5; _tac_autotune_chunk_rows 60 0 13 5; \
        _tac_autotune_boots_needed 60 60 20 5"
    [[ "$output" == $'3\n2\n0\n5\n2' ]] || { echo "chunk arithmetic: $output"; return 1; }

    # Wrapper integration: a held foreign GPU lock stops the run at the
    # pre-flight AFTER the chunk plan, so the plan is observable without
    # launching a row or standing anything down.
    printf '0\n' > "$SANDBOX/ledger"
    : > "$SANDBOX/gpu.lock"
    exec 9>"$SANDBOX/gpu.lock"
    flock -n 9
    run env PATH="$SANDBOX/bin:$PATH" HEAVY_JOB_HELD=1 TAC_BENCH_HERMETIC=1 \
        LLM_STATE_DIR="$SANDBOX/.llm" TAC_STATE_DIR="$SANDBOX/tac-state" \
        LLM_REGISTRY="$SANDBOX/models.conf" RESTART_CALLS="$CALLS" \
        TAC_RESUME_RESTART_TOOL="$RECORDER" CUDA_CYCLE_FILE="$SANDBOX/ledger" \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$SANDBOX/suspend" \
        INVESTIGATOR_GPU_LOCK="$SANDBOX/gpu.lock" AUTOTUNE_RESTART_DELAY=3 \
        TAC_SUSPEND_RELEASE_WAIT_S=0 \
        LLAMA_CUDA_LANE_UNIT=llama-cuda-test.service \
        TAC_HOST_PRIMARY_LANE=llama-cuda-test.service \
        bash "$REPO_ROOT/bin/autotune-rows.sh" --force-live-fleet \
        a.gguf b.gguf c.gguf d.gguf e.gguf 2>&1
    flock -u 9; exec 9>&-
    [ "$status" -eq 5 ]
    [[ "$output" == *"CHUNK PLAN: 5 row(s) at ~20 cycles/row"* ]]
    [[ "$output" == *"this boot (3): a.gguf b.gguf c.gguf"* ]]
    [[ "$output" == *"deferred to the next boot (2): d.gguf e.gguf"* ]]
    [[ "$output" == *"estimated 2 boot(s)"* ]]
    # The upfront plan carries every requested row, so this early refusal
    # still leaves the whole campaign claimable on the next boot.
    [ "$(cat "$SANDBOX/tac-state/autotune-resume.rows")" = \
        $'a.gguf\nb.gguf\nc.gguf\nd.gguf\ne.gguf' ]
}

@test "chunk: a pre-flight refusal writes the resume plan it arms the restart for" {
    run run_wrapper 63 env STUB_CI_WORKERS=0
    [[ "$output" == *"deferred to the next boot"* ]]
    [ "$(cat "$SANDBOX/tac-state/autotune-resume.rows")" = "999" ]
    grep -q -- '--restart' "$CALLS"
}

# ---------------------------------------------------------------------------
# P1 locking (2026-12-23): the shared ledger writer charges atomically, and
# bench/eval launches charge through it.
# ---------------------------------------------------------------------------

@test "ledger: _tac_cuda_cycle_bump increments and survives concurrent chargers" {
    local ledger="$SANDBOX/cycles"
    printf '41\n' > "$ledger"
    run env CUDA_CYCLE_FILE="$ledger" bash -c \
        "source '$REPO_ROOT/bin/_tac-bin-lib.sh' 2>/dev/null; _tac_cuda_cycle_bump"
    [ "$status" -eq 0 ]
    [ "$(cat "$ledger")" = "42" ]
    # Ten chargers racing: flock serialises read->increment->rename, so
    # the count is exactly +10 — a lost update reads as less.
    local i
    for i in $(seq 1 10); do
        env CUDA_CYCLE_FILE="$ledger" bash -c \
            "source '$REPO_ROOT/bin/_tac-bin-lib.sh' 2>/dev/null; _tac_cuda_cycle_bump" &
    done
    wait
    [ "$(cat "$ledger")" = "52" ]
}

@test "ledger: a torn or absent ledger charges from zero, never garbage" {
    local ledger="$SANDBOX/cycles-torn"
    printf 'not-a-number' > "$ledger"
    run env CUDA_CYCLE_FILE="$ledger" bash -c \
        "source '$REPO_ROOT/bin/_tac-bin-lib.sh' 2>/dev/null; _tac_cuda_cycle_bump; _tac_cuda_cycles"
    [ "$status" -eq 0 ]
    [ "$output" = "1" ]
    [ "$(cat "$ledger")" = "1" ]
}

@test "ledger: bench/eval launch charges, autotune delegates to the same writer" {
    # Structural wiring pins (the launch itself needs a GPU): the charge
    # sits in the shared launch path gated on the bench marker, and
    # autotune's bump delegates rather than writing the file itself.
    local model_src autotune_src
    model_src=$(< "$REPO_ROOT/scripts/11e-llm-model.sh")
    [[ "$model_src" == *'__BENCH_MODE'*'_tac_cuda_cycle_bump'* ]] || {
        echo "11e launch must charge the ledger in bench mode"
        return 1
    }
    autotune_src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$autotune_src" == *'declare -F _tac_cuda_cycle_bump'* ]] || {
        echo "autotune _bump_cuda_cycle must delegate to the shared writer"
        return 1
    }
}

@test "ledger: a busy ledger lock REFUSES the charge by name, count untouched" {
    # Charging unlocked could overwrite a locked charger's increment;
    # the refusal loses exactly this one cycle and says so.
    local ledger="$SANDBOX/cycles-busy"
    printf '41\n' > "$ledger"
    local ready="$SANDBOX/ledger-ready"
    setsid flock -x "$ledger.lock" -c "touch '$ready'; sleep 30" &
    local holder=$!
    local i
    for i in $(seq 1 100); do [[ -e "$ready" ]] && break; sleep 0.05; done
    run env CUDA_CYCLE_FILE="$ledger" TAC_CUDA_LEDGER_LOCK_WAIT_S=0 bash -c \
        "source '$REPO_ROOT/bin/_tac-bin-lib.sh' 2>/dev/null; _tac_cuda_cycle_bump"
    local rc="$status" out="$output"
    kill -- "-$holder" 2>/dev/null
    [ "$rc" -eq 0 ] || { echo "a refused charge must not fail the launch, rc=$rc: $out"; return 1; }
    [[ "$out" == *"NOT charged"* && "$out" == *"refusing an unlocked charge"* ]] \
        || { echo "refusal not named: $out"; return 1; }
    [ "$(cat "$ledger")" = "41" ] \
        || { echo "ledger moved under a held lock: $(cat "$ledger")"; return 1; }
    for i in $(seq 1 700); do
        flock -n "$ledger.lock" -c true 2>/dev/null && break
        sleep 0.05
    done
    run env CUDA_CYCLE_FILE="$ledger" bash -c \
        "source '$REPO_ROOT/bin/_tac-bin-lib.sh' 2>/dev/null; _tac_cuda_cycle_bump"
    [ "$status" -eq 0 ]
    [ "$(cat "$ledger")" = "42" ]
}

@test "ledger: autotune's missing-helper fallback refuses, never truncates the ledger" {
    local body
    body="$(awk '/^_bump_cuda_cycle\(\)/,/^}/' "$REPO_ROOT/scripts/autotune-model.sh")"
    [[ -n "$body" ]] || { echo "_bump_cuda_cycle not found"; return 1; }
    [[ "$body" != *'> "$_CUDA_CYCLE_FILE"'* ]] \
        || { echo "autotune still truncates the ledger unlocked: $body"; return 1; }
    [[ "$body" == *"NOT charged"* ]] \
        || { echo "autotune fallback refusal is not named: $body"; return 1; }
}

@test "drift: a boot that already refused is refused BEFORE anything is stood down" {
    # Card 4e221942: the drift guard runs per ROW, after the clean-room has stopped the
    # 24 GB lane, so a repeat attempt on the same boot cycled the lane for a run that could
    # not measure.  Catches: a reader placed after the clean-room, and a cache that ignores
    # the boot id.
    local cache="$SANDBOX/tac-state/autotune-vram-drift.cache"
    mkdir -p "${cache%/*}"
    printf '%s 4096\n' "$(cat /proc/sys/kernel/random/boot_id)" > "$cache"
    run run_wrapper 3
    [ "$status" -eq 3 ] || { echo "expected rc 3 (adapter degraded), got $status: $output"; return 1; }
    [[ "$output" == *"already refused for VRAM drift"* ]] \
        || { echo "the cached refusal was not named: $output"; return 1; }
    [[ "$output" == *"4096 MiB"* ]] \
        || { echo "the cached drift figure was not quoted: $output"; return 1; }
    [[ "$output" == *"NOT stood down"* ]] \
        || { echo "the refusal did not promise the lane stayed up: $output"; return 1; }
}

@test "drift: a cache recorded against ANOTHER boot does not refuse" {
    # The cache must not outlive the boot it was measured on: a WSL restart is the remedy
    # the refusal itself names, so a stale entry would block the very action that fixes it.
    local cache="$SANDBOX/tac-state/autotune-vram-drift.cache"
    mkdir -p "${cache%/*}"
    printf '%s 4096\n' "00000000-0000-0000-0000-000000000000" > "$cache"
    run run_wrapper 3
    [[ "$output" != *"already refused for VRAM drift"* ]] \
        || { echo "a cache from another boot refused the run: $output"; return 1; }
}
