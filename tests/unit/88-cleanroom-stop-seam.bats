#!/usr/bin/env bats
# ==============================================================================
# Unit — the clean-room stop seam opens for a STUB, and only for a stub
# ==============================================================================
# WHY THIS EXISTS (2026-11-14).  v27 of bin/_tac-bin-lib.sh refused every clean-room
# stop when TAC_TEST_TMPDIR was set, because a test had taken the CUDA tier down three
# times (18:08, 18:42, 18:50).  That refusal is correct and it cost the only coverage of
# the stop ORDER: every suite sets TAC_TEST_TMPDIR, so case 85's stop assertions could
# never see a stop (red on 75b5d3ad, CI 43630174823).
#
# v28 adds TAC_CLEANROOM_ALLOW_STOPS=1, and the safety argument is NOT "the caller
# promises to stub".  It is `declare -F systemctl`: the seam opens only when systemctl is
# a shell FUNCTION, which is a property of the call site rather than a claim by the
# caller.  Every stop in _tac_cleanroom_enter invokes bare `systemctl` (no sudo, no
# bash -c, no "$SYSTEMCTL"), and a function is inherited by command substitution, so a
# stub covers all of them; an unstubbed systemctl is a binary on PATH and fails the test.
#
# WHAT THESE CASES ASSERT: the three states of that predicate, each by its OUTCOME (a
# recorded stop, or none) rather than by a printed line.
#
# FALSIFICATION: case 3 is the one that matters.  Replace `declare -F systemctl` with
# `true` and case 3 goes red — the seam would then open for a real binary on PATH, which
# is exactly the production outage v27 exists to prevent.  Verified against that edit.
#
# HERMETIC: OPENCLAW_CONFIG points at a path that does not exist, so the fleet-model
# sweep is skipped; nvidia-smi is absent so the drain returns immediately; the only
# systemctl that can run is the one each case installs.
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export REPO_ROOT
    SANDBOX="$BATS_TEST_TMPDIR/sandbox"
    mkdir -p "$SANDBOX"
    export SANDBOX
    export TAC_TEST_TMPDIR="$SANDBOX/tac"
    mkdir -p "$TAC_TEST_TMPDIR"
    # No config file -> the fleet-model sweep block is skipped entirely.
    export OPENCLAW_CONFIG="$SANDBOX/absent-openclaw.json"
    # THE LOCK PATH IS THE SANDBOX'S (2026-12-03).  The clean-room now refuses BEFORE any
    # stop when a foreign run holds the investigator GPU lock, and an unset path resolves
    # to the production one — so this suite judged the BOX: with a live ingest holding
    # gpu.lock, every case here exited 5 while its own assertions were right.  The
    # nonexistent path is the same hermeticity 82/58 already use: absence is "free".
    export INVESTIGATOR_GPU_LOCK="$SANDBOX/nonexistent-gpu.lock"
    export SYS_LOG="$SANDBOX/systemctl.log"
    : > "$SYS_LOG"
    unset TAC_CLEANROOM_ALLOW_STOPS
}

# _enter — source the library and call the clean-room with a lane and a census tenant.
_enter() {
    bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        LLM_AUTOTUNE_CENSUS="llama-cuda-qwen3embedding-embed.service"
        _tac_cleanroom_enter "$1" "llama-cuda-qwen3coder-30b-chat.service" "" --quiet
    ' _ "$REPO_ROOT"
}

@test "seam closed: TAC_TEST_TMPDIR alone refuses every stop" {
    run _enter
    [ "$status" -eq 0 ]
    [ ! -s "$SYS_LOG" ]
}

@test "seam open: a systemctl FUNCTION stub records the stops in order" {
    export TAC_CLEANROOM_ALLOW_STOPS=1
    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        systemctl() {
            if [[ "$1" == "--user" && "$2" == "list-unit-files" ]]; then
                printf "actions.runner.test.service enabled\n"; return 0
            fi
            if [[ "$1" == "--user" && "$2" == "is-active" ]]; then return 0; fi
            printf "%s\n" "$*" >> "$SYS_LOG"
            return 0
        }
        # The runner census is the SANDBOX: v51 asks "is CI busy" before any stop, and the
        # live CI state on this machine must not decide the case (a job in flight would
        # refuse it), so the answer comes from the stubs below.
        pgrep() { return 1; }
        _tac_cleanroom_runner_units() { :; }
        _tac_cleanroom_runner_pids()  { :; }
        LLM_AUTOTUNE_CENSUS="llama-cuda-qwen3embedding-embed.service"
        _tac_cleanroom_enter "$1" "llama-cuda-qwen3coder-30b-chat.service" "" --quiet
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    grep -q "stop llama-cuda-qwen3embedding-embed.service" "$SYS_LOG"
    grep -q "stop llama-cuda-qwen3coder-30b-chat.service" "$SYS_LOG"
}

@test "seam open but systemctl is a BINARY on PATH: still refuses (the safety property)" {
    # This is the case that makes the seam a check rather than a promise.  A real
    # systemctl is a file on PATH, so `declare -F systemctl` fails and the guard refuses
    # even though the variable is set.  A production shell cannot reach the stops by
    # exporting TAC_CLEANROOM_ALLOW_STOPS.
    export TAC_CLEANROOM_ALLOW_STOPS=1
    local bin="$SANDBOX/bin"
    mkdir -p "$bin"
    cat > "$bin/systemctl" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SYS_LOG"
exit 0
EOS
    chmod +x "$bin/systemctl"
    run env PATH="$bin:$PATH" bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        LLM_AUTOTUNE_CENSUS="llama-cuda-qwen3embedding-embed.service"
        _tac_cleanroom_enter "$1" "llama-cuda-qwen3coder-30b-chat.service" "" --quiet
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [ ! -s "$SYS_LOG" ]
}

@test "the reap stays refused under TAC_TEST_TMPDIR even with the seam open" {
    # A stop is restorable and recorded in the stopped-list; a kill is neither, and no
    # systemctl stub can cover a `kill`.  So the seam must not reach the reap.
    export TAC_CLEANROOM_ALLOW_STOPS=1
    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        systemctl() { return 0; }
        _tac_cleanroom_reap_unsupervised() { printf "REAPED\n"; }
        # v51 asks "is CI busy" before any stop — answered from the SANDBOX, never the box.
        pgrep() { return 1; }
        _tac_cleanroom_runner_units() { :; }
        _tac_cleanroom_runner_pids()  { :; }
        LLM_AUTOTUNE_CENSUS=""
        _tac_cleanroom_enter "$1" "" "" --quiet
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [[ "$output" != *"REAPED"* ]]
}

# ── v49: a runner that is NOT a systemd unit ─────────────────────────────────
# Criterion (measured 2026-12-10): `model bench` printed "Clean-Room Isolated (0 runner)"
# at 00:57 while a 105-file unit suite and a 2 h integration job ran on this box, because
# the hold enumerated actions.runner.* units and this box's runners are bare
# `Runner.Listener run` processes.  What these cases catch: a mid-job runner being called
# quiet (a row measured beside CI), and a hold that cannot be released.

# _runners — one clean-room entry whose ONLY runner is the census's; ctl and busy stubbed.
# `systemctl()` MUST be declared here: _tac_cleanroom_runner_pids refuses to census the
# real /proc under a stub, and without one the suite's TAC_TEST_TMPDIR alone would let the
# entry reach the fleet switch and the real fleet model (measured: it did, and was restored).
_enter_with_runners() {
    bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        systemctl() { return 0; }
        _tac_cleanroom_runner_units() { :; }
        _tac_cleanroom_runner_pids()   { printf "%s\n" "${STUB_RUNNERS:-}"; }
        _tac_cleanroom_runner_busy_dir() { return "${STUB_BUSY_RC:-1}"; }
        _tac_cleanroom_runner_ctl() { return 0; }
        # THE UMBRELLA (2026-12-12).  _tac_cleanroom_enter asks
        # _tac_cleanroom_runners_in_flight BEFORE it ever reaches the hold, and on a CI
        # runner the job itself makes that answer "in flight" — so enter refused (rc 7) and
        # the case never exercised the hold.  TAC_TEST_HERMETIC=1 is the ONE declaration for
        # "this run measures nothing": the gate passes, the survey answers idle, the census
        # reports nothing and the freeze declines.  The cases that WANT the refusal (a busy
        # runner, rc 7) still get it from STUB_BUSY_RC below.
        export TAC_TEST_HERMETIC=1
        AUTOTUNE_CLEAN_ROOM_REAP_UNSUPERVISED=0
        _tac_cleanroom_enter "$1" "" "$SYS_LOG" ""
        printf "EXIT=%s HELD=%s\n" "$?" "${_TAC_CLEANROOM_RUNNERS_HELD[*]-}"
    ' _ "$REPO_ROOT"
}

@test "v49: a runner with a job IN FLIGHT refuses the sweep (rc 7) and is left running" {
    # The refusal direction, not the hold: a row taken beside CI is contaminated, and the
    # running JOB must not be killed (the 2026-11-30 rule) — so nothing is signalled.
    # FALSIFICATION: make the busy arm set _busy=0 and this reads EXIT=0.
    # `env` cannot run a shell FUNCTION (rc 127): the values go through exported variables.
    export STUB_RUNNERS="424242|$SANDBOX/idle-runner" STUB_BUSY_RC=0
    run _enter_with_runners
    [ "$status" -eq 0 ]
    [[ "$output" == *"EXIT=7 HELD="* ]]
    [[ "$output" == *"has a job IN FLIGHT - leaving CI alone"* ]]
    [[ "$output" == *"REFUSING"* ]]
}

@test "v51: a busy CI runner refuses BEFORE the fleet switch and before any stop" {
    # Measured 2026-12-10 05:40:25, `model autotune 1`: the entry switched the fleet primary
    # and stopped the serving lane, and only THEN did the runner hold name a busy runner and
    # return 7 — a chat-lane outage for a sweep that measured nothing, recovered only because
    # the EXIT trap happened to run.  The refusal must be the FIRST decision the entry makes.
    # The witness is the stop log, not the exit code: an entry that refuses after the tear-down
    # also exits 7.
    # FALSIFICATION: delete the early `_tac_cleanroom_runners_in_flight` arm in
    # _tac_cleanroom_enter and $SYS_LOG gains the watchdog/tenant/lane stops before the refusal.
    export TAC_CLEANROOM_ALLOW_STOPS=1
    export STUB_RUNNERS="424242|$SANDBOX/idle-runner"
    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        pgrep() { return 1; }
        systemctl() {
            if [[ "${1:-}" == "--user" && "$2" == "is-active" ]]; then return 0; fi
            printf "%s\n" "$*" >> "$SYS_LOG"
            return 0
        }
        _tac_cleanroom_runner_units() { :; }
        _tac_cleanroom_runner_pids()  { printf "%s\n" "$STUB_RUNNERS"; }
        _tac_cleanroom_runner_busy_dir() { return 0; }
        _tac_cleanroom_runner_ctl() { return 0; }
        LLM_AUTOTUNE_CENSUS="llama-cuda-qwen3embedding-embed.service"
        _tac_cleanroom_enter "$1" "llama-cuda-qwen3coder-30b-chat.service" "" --quiet
        printf "EXIT=%s\n" "$?"
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"EXIT=7"* ]]
    [ ! -s "$SYS_LOG" ]
    [[ "$output" == *"Nothing was stood down"* ]]
}

@test "v49: an idle unit-less runner is held at SIGSTOP and resumed at restore" {
    # A hold, not a stop: SIGSTOP is restorable where a kill is not.  The witness is the
    # PROCESS's own state (/proc/<pid>/stat field 3), never the message.
    sleep 60 &
    local _rp=$!
    export STUB_RUNNERS="$_rp|$SANDBOX/idle-runner"
    unset STUB_BUSY_RC
    run _enter_with_runners
    # DIAGNOSE FIRST (2026-12-12).  This case reds on the runner with the hold's
    # "runners: none running" while passing locally under the same CI=1 and a real
    # Runner.Worker, so the next red must say WHICH premise failed: the enter status,
    # the stub the child saw, or the hold's own output — not one `!` after a compound test.
    echo "enter status=$status"
    echo "stub line: $(printf "%s\n" "${STUB_RUNNERS:-<unset>}")"
    echo "hold output: $output"
    [ "$status" -eq 0 ]
    [[ "$output" == *"EXIT=0 HELD=$_rp|"* ]]
    # The hold landed on the real process: its state is T (stopped by a signal).  Read
    # WHILE the entry is still running is impossible here (the entry restores on its way
    # out), so the hold is re-made directly and its effect read — the same `kill -STOP` the
    # hold uses, on the pid the entry accepted.
    kill -STOP "$_rp"
    run awk '{print $3}' "/proc/$_rp/stat"
    [ "$output" = "T" ]
    # A second restore is a no-op, and a held pid must come back RUNNING from it.
    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _TAC_CLEANROOM_ENTERED=1
        _TAC_CLEANROOM_RUNNERS_HELD=("'"$_rp"'|/nonexistent")
        _tac_cleanroom_restore
        printf "RELEASED=%s\n" "${#_TAC_CLEANROOM_RUNNERS_HELD[@]}"
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"RELEASED=0"* ]]
    [[ "$output" == *"released runner pid $_rp (SIGCONT"* ]]
    run awk '{print $3}' "/proc/$_rp/stat"
    [ "$output" = "S" ]
    kill "$_rp" 2>/dev/null || true
}

@test "v50: _tac_cleanroom_runners_in_flight reads the Worker-log window the hold refuses on" {
    # The ONE predicate autotune's pre-flight waits on (v50).  Measured 2026-12-10 05:47:51:
    # the pre-flight counted `Runner.Worker` only, read 0 when the job ended, announced
    # "CI runner idle", and the clean-room refused on the log window one line later.
    # FALSIFICATION: drop the log arm from the predicate and IN_FLIGHT reads 1.
    local dir="$SANDBOX/inflight-runner"
    mkdir -p "$dir/_diag"
    : > "$dir/_diag/Worker_20261210-055000-utc.log"
    # pgrep answers "no worker" (exit 1) so the log arm is the ONLY signal in play.
    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _run_dir="$2"
        pgrep() { return 1; }
        _tac_cleanroom_runner_units() { :; }
        _tac_cleanroom_runner_pids()  { printf "424242|%s\n" "$_run_dir"; }
        _tac_cleanroom_runners_in_flight; printf "IN_FLIGHT=%s\n" "$?"
        touch -d "5 minutes ago" "$_run_dir"/_diag/Worker_*-utc.log
        _tac_cleanroom_runners_in_flight; printf "AFTER_WINDOW=%s\n" "$?"
    ' _ "$REPO_ROOT" "$dir"
    [ "$status" -eq 0 ]
    [[ "$output" == *"IN_FLIGHT=0"* ]]
    [[ "$output" == *"AFTER_WINDOW=1"* ]]
}

@test "v50: a live Runner.Worker is in flight even with no readable runner _diag" {
    # The other arm, and the one the old pre-flight counted alone: the process signal must
    # still answer "busy" when no runner directory can be read, or a job that has not yet
    # flushed its Worker log would read idle.
    # FALSIFICATION: drop the pgrep arm and RC reads 1.
    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        pgrep() { return 0; }
        _tac_cleanroom_runner_units() { :; }
        _tac_cleanroom_runner_pids()  { :; }
        _tac_cleanroom_runners_in_flight; printf "RC=%s\n" "$?"
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"RC=0"* ]]
}

@test "seam open: a SYSTEM-scope runner is named and refused, never stopped through sudo" {    # v48 enumerates both scopes, because the drop-ins this repo declares are for SYSTEM units.
    # A system unit's stop needs root, which no `systemctl` function can stand in for — so the
    # seam must refuse the system half rather than reach the real root manager.  The sudo stub
    # would leave a marker if it were ever called; it must not be.
    export TAC_CLEANROOM_ALLOW_STOPS=1
    local bin="$SANDBOX/bin"
    mkdir -p "$bin"
    cat > "$bin/sudo" <<'EOS'
#!/usr/bin/env bash
printf "SUDO CALLED: %s\n" "$*" >> "$SYS_LOG"
exit 0
EOS
    chmod +x "$bin/sudo"
    run env PATH="$bin:$PATH" bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        systemctl() {
            if [[ "${1:-}" == "--user" && "$2" == "list-unit-files" ]]; then
                printf "actions.runner.user.service enabled\n"; return 0
            fi
            if [[ "${1:-}" == "list-unit-files" ]]; then
                printf "actions.runner.sys.service enabled\n"; return 0
            fi
            if [[ "${1:-}" == "is-active" || "${2:-}" == "is-active" ]]; then return 0; fi
            printf "%s\n" "$*" >> "$SYS_LOG"
            return 0
        }
        LLM_AUTOTUNE_CENSUS=""
        # The UNIT census stays real (the stub above declares the two units); the PROCESS
        # census is the sandbox, so the live runners on this box cannot decide the case.
        pgrep() { return 1; }
        _tac_cleanroom_runner_pids() { :; }
        _tac_cleanroom_enter "$1" "" ""
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    grep -q "stop actions.runner.user.service" "$SYS_LOG"
    ! grep -q "actions.runner.sys.service" "$SYS_LOG"
    ! grep -q "SUDO CALLED" "$SYS_LOG"
    [[ "$output" == *"NOT holding system runner actions.runner.sys.service"* ]]
}

# ── the fleet switch's RETURN ────────────────────────────────────────────────
# The clean-room switches the fleet off the lane it denies and restores it on exit, and until
# now NO case exercised either half: this suite points OPENCLAW_CONFIG at an absent file so the
# sweep is skipped, and nothing else names _TAC_CLEANROOM_FLEET_SWITCHED.  Measured 2026-12-10:
# a finished `autotune-rows.sh 3` left the fleet on the sweep model with its slot intact and no
# line anywhere saying why — the restore ran from the run's FROZEN snapshot, and a snapshot can
# be reaped by another run's cleanup before a long run ends.

@test "fleet restore: a run whose snapshot lost fleet-model.sh still restores, through the real checkout" {
    # What this case would catch: the silent skip.  The old code was `if [[ -f snap/tool ]]`
    # with no else, so a vanished snapshot left the fleet on the paid lane and said nothing.
    # The slot is an absolute path and restore is idempotent, so the real checkout must answer.
    export TAC_STATE_DIR="$BATS_TEST_TMPDIR/state"
    mkdir -p "$TAC_STATE_DIR"
    printf '%s\n' "cuda-qwen4-35b-a3b/qwen4-35b-a3b" > "$TAC_STATE_DIR/fleet-model.saved"
    export OPENCLAW_CONFIG="$SANDBOX/openclaw.json"
    printf '%s\n' '{"agents":{"defaults":{"model":{"primary":"cheaperinference-deepseek-flash/deepseek-v4.1-flash-1017"}}}}' \
        > "$OPENCLAW_CONFIG"
    mkdir -p "$SANDBOX/stub"
    cat > "$SANDBOX/stub/openclaw" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "models" && "${2:-}" == "set" ]]; then
    python3 -c '
import json, sys
path, model = sys.argv[1], sys.argv[2]
doc = json.load(open(path, encoding="utf-8"))
doc["agents"]["defaults"]["model"]["primary"] = model
open(path, "w", encoding="utf-8").write(json.dumps(doc))
' "$OPENCLAW_CONFIG" "$3"
fi
exit 0
STUB
    chmod +x "$SANDBOX/stub/openclaw"
    export PATH="$SANDBOX/stub:/usr/bin:/bin"

    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _TAC_CLEANROOM_ENTERED=1
        _TAC_CLEANROOM_FLEET_SWITCHED=1
        _TAC_CLEANROOM_REPO="$2/gone-snapshot"
        _tac_cleanroom_restore
    ' _ "$REPO_ROOT" "$SANDBOX"

    [ "$status" -eq 0 ]
    # The observable is the CONFIG, not the warning: the fleet is back on the local lane...
    [ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["agents"]["defaults"]["model"]["primary"])' "$OPENCLAW_CONFIG")" = "cuda-qwen4-35b-a3b/qwen4-35b-a3b" ]
    # ...and the slot is consumed, so a later run cannot restore a stale primary.
    [ ! -e "$TAC_STATE_DIR/fleet-model.saved" ]
}

@test "restore: it puts back what was STOPPED even when the entry flag has been cleared" {
    # Measured 2026-12-10 18:18-18:24, `model autotune 3`: the entry switched the fleet to the
    # hosted model and stopped the chat lane, the runner hold then found runner 454 mid-job,
    # and the refusal did `_TAC_CLEANROOM_ENTERED=0` immediately BEFORE calling restore — whose
    # only guard was that flag.  So the restore was a no-op, the box kept the switch and the
    # stopped lane, and its own comment claimed "runners held so far released".
    # What this case would catch: a restore that trusts one flag over the record of what it did.
    export TAC_CLEANROOM_TEST_STOPS=1
    export SYSTEMCTL_LOG="$BATS_TEST_TMPDIR/systemctl.log"
    mkdir -p "$SANDBOX/stub"
    cat > "$SANDBOX/stub/systemctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SYSTEMCTL_LOG"
exit 0
STUB
    chmod +x "$SANDBOX/stub/systemctl"
    export PATH="$SANDBOX/stub:/usr/bin:/bin"
    : > "$SYSTEMCTL_LOG"

    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _TAC_CLEANROOM_ENTERED=0                      # what the refusal did
        _TAC_CLEANROOM_FLEET_SWITCHED=0
        _TAC_CLEANROOM_TENANTS_STOPPED=("llama-cuda-qwen4-35b-a3b-chat.service")
        _tac_cleanroom_restore
    ' _ "$REPO_ROOT"

    [ "$status" -eq 0 ]
    grep -q -- "--user start llama-cuda-qwen4-35b-a3b-chat.service" "$SYSTEMCTL_LOG"
}

@test "restore: nothing done means systemd is never called" {
    # The other half of the same contract: widening the guard must not make an untouched box
    # start lanes it never stopped.
    export TAC_CLEANROOM_TEST_STOPS=1
    export SYSTEMCTL_LOG="$BATS_TEST_TMPDIR/systemctl.log"
    mkdir -p "$SANDBOX/stub"
    cat > "$SANDBOX/stub/systemctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SYSTEMCTL_LOG"
exit 0
STUB
    chmod +x "$SANDBOX/stub/systemctl"
    export PATH="$SANDBOX/stub:/usr/bin:/bin"
    : > "$SYSTEMCTL_LOG"

    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _TAC_CLEANROOM_ENTERED=0
        _TAC_CLEANROOM_FLEET_SWITCHED=0
        _tac_cleanroom_restore
    ' _ "$REPO_ROOT"

    [ "$status" -eq 0 ]
    [ ! -s "$SYSTEMCTL_LOG" ]
}

@test "restore: falls back to TAC_HARNESS_ORIG_REPO when snapshot dir was reaped (F4)" {
    local snap="$BATS_TEST_TMPDIR/snap"
    mkdir -p "$snap/bin"
    cp "$REPO_ROOT/bin/_tac-bin-lib.sh" "$snap/bin/_tac-bin-lib.sh"
    cp "$REPO_ROOT/bin/_tac-lib-"*.sh "$snap/bin/"
    export TAC_STATE_DIR="$BATS_TEST_TMPDIR/state-f4"
    mkdir -p "$TAC_STATE_DIR"
    printf '%s\n' "cuda-qwen4-35b-a3b/qwen4-35b-a3b" > "$TAC_STATE_DIR/fleet-model.saved"
    export OPENCLAW_CONFIG="$SANDBOX/openclaw-f4.json"
    printf '%s\n' '{"agents":{"defaults":{"model":{"primary":"cheaperinference-deepseek-flash/deepseek-v4.1-flash-1017"}}}}' \
        > "$OPENCLAW_CONFIG"
    mkdir -p "$SANDBOX/stub-f4"
    cat > "$SANDBOX/stub-f4/openclaw" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "models" && "${2:-}" == "set" ]]; then
    python3 -c '
import json, sys
path, model = sys.argv[1], sys.argv[2]
doc = json.load(open(path, encoding="utf-8"))
doc["agents"]["defaults"]["model"]["primary"] = model
open(path, "w", encoding="utf-8").write(json.dumps(doc))
' "$OPENCLAW_CONFIG" "$3"
fi
exit 0
STUB
    chmod +x "$SANDBOX/stub-f4/openclaw"
    export PATH="$SANDBOX/stub-f4:/usr/bin:/bin"

    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        export TAC_HARNESS_ORIG_REPO="$2"
        _TAC_CLEANROOM_ENTERED=1
        _TAC_CLEANROOM_FLEET_SWITCHED=1
        _TAC_CLEANROOM_REPO="$1"
        rm -rf "$1"
        _tac_cleanroom_restore
    ' _ "$snap" "$REPO_ROOT"

    [ "$status" -eq 0 ]
    [ "$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["agents"]["defaults"]["model"]["primary"])' "$OPENCLAW_CONFIG")" = "cuda-qwen4-35b-a3b/qwen4-35b-a3b" ]
    [ ! -e "$TAC_STATE_DIR/fleet-model.saved" ]
}

@test "runner-refusal: releases suspend marker BEFORE restarting lane so arbiter allows start (F7)" {
    export TAC_CLEANROOM_TEST_STOPS=1
    export LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$BATS_TEST_TMPDIR/cuda.suspend"
    export SYSTEMCTL_LOG="$BATS_TEST_TMPDIR/arbiter-start.log"
    : > "$SYSTEMCTL_LOG"
    mkdir -p "$SANDBOX/stub-arb"
    cat > "$SANDBOX/stub-arb/systemctl" <<'STUB'
#!/usr/bin/env bash
if [[ "$1" == "--user" && "$2" == "start" ]]; then
    "$ARB_BIN" check --lane "${3:-}"
    rc=$?
    printf 'start %s rc=%s\n' "${3:-}" "$rc" >> "$SYSTEMCTL_LOG"
    exit "$rc"
fi
exit 0
STUB
    chmod +x "$SANDBOX/stub-arb/systemctl"
    export ARB_BIN="$REPO_ROOT/bin/llama-lane-arbiter.sh"
    export PATH="$SANDBOX/stub-arb:/usr/bin:/bin"

    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_suspend_acquire "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE" || exit 90
        _TAC_CLEANROOM_ENTERED=1
        _TAC_CLEANROOM_TENANTS_STOPPED=("llama-cuda-qwen4-35b-a3b-chat.service")
        _tac_cleanroom_hold_runners() { return 7; }
        _tac_cleanroom_runner_report() { :; }
        _tac_cleanroom_runner_refusal
    ' _ "$REPO_ROOT"

    [ "$status" -eq 7 ]
    [ ! -e "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE" ]
    grep -qx 'start llama-cuda-qwen4-35b-a3b-chat.service rc=0' "$SYSTEMCTL_LOG"
}

@test "window exit: suspend marker cleared BEFORE tenant restart, arbiter allows it" {
    # Measured 2026-12-22 12:50 GMT: model stop after Basalt, the lane trap
    # restored tenants while its own suspend marker was still up, the arbiter
    # refused (exec-condition skip, rc 0), and production stayed down until
    # the 5-minute retry timer. Catches: _tac_measurement_window_exit
    # restoring before releasing the marker (the F7 ordering, on the window
    # path every Basalt/bench exit actually takes).
    export TAC_CLEANROOM_TEST_STOPS=1
    export LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$BATS_TEST_TMPDIR/cuda.suspend"
    export SYSTEMCTL_LOG="$BATS_TEST_TMPDIR/window-arbiter.log"
    export TAC_SUSPEND_RELEASE_WAIT_S=0
    : > "$SYSTEMCTL_LOG"
    mkdir -p "$SANDBOX/stub-win-arb"
    cat > "$SANDBOX/stub-win-arb/systemctl" <<'STUB'
#!/usr/bin/env bash
if [[ "$1" == "--user" && "$2" == "start" ]]; then
    "$ARB_BIN" check --lane "${3:-}"
    rc=$?
    printf 'start %s rc=%s\n' "${3:-}" "$rc" >> "$SYSTEMCTL_LOG"
    exit "$rc"
fi
exit 0
STUB
    chmod +x "$SANDBOX/stub-win-arb/systemctl"
    export ARB_BIN="$REPO_ROOT/bin/llama-lane-arbiter.sh"
    export PATH="$SANDBOX/stub-win-arb:/usr/bin:/bin"

    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_suspend_acquire "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE" || exit 90
        _TAC_WINDOW_SUSPEND="$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE"
        _TAC_WINDOW_SUSPEND_HELD=1
        _TAC_WINDOW_CLEANROOM_ENTERED=1
        _TAC_CLEANROOM_ENTERED=1
        _TAC_CLEANROOM_TENANTS_STOPPED=("llama-cuda-qwen4-35b-a3b-chat.service")
        _tac_measurement_window_exit
    ' _ "$REPO_ROOT"

    [ "$status" -eq 0 ] || { echo "window exit rc=$status: $output"; return 1; }
    [ ! -e "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE" ]
    grep -qx 'start llama-cuda-qwen4-35b-a3b-chat.service rc=0' "$SYSTEMCTL_LOG" \
        || { echo "tenant start was refused: $(cat "$SYSTEMCTL_LOG")"; return 1; }
}

@test "restore: a start refused once is retried, and the warning is not printed (2026-12-14)" {
    # Measured 2026-12-14 23:28 GMT: model bench's teardown printed
    #   clean-room: FAILED to restore llama-cuda-llama32-3b-chat.service - start it by hand
    # while systemd's own retry brought the same unit up a minute later (NRestarts=1,
    # Result=success, /health 200).  The lane had been SIGKILLed mid-request, so it was left
    # `Result=exit-code` and a plain start on a failed unit is refused.
    #
    # Criterion: a restore whose FIRST start fails must retry once and report success, and it
    # must clear the failed state before either attempt.  What this case would catch: a restore
    # that gives up on the first refusal — the message then describes the call, not the box.
    export TAC_CLEANROOM_TEST_STOPS=1
    export SYSTEMCTL_LOG="$BATS_TEST_TMPDIR/restore-retry.log"
    : > "$SYSTEMCTL_LOG"
    export START_MARK="$BATS_TEST_TMPDIR/started-once"
    rm -f "$START_MARK"
    mkdir -p "$SANDBOX/stub-retry"
    cat > "$SANDBOX/stub-retry/systemctl" <<'STUB'
#!/usr/bin/env bash
printf '%s
' "$*" >> "$SYSTEMCTL_LOG"
case "$1" in
    --user)
        shift
        case "$1" in
            # The FIRST start is refused (a failed unit / a socket still held); the second works.
            start)
                if [[ -e "$START_MARK" ]]; then exit 0; fi
                : > "$START_MARK"
                exit 1
                ;;
        esac
        ;;
esac
exit 0
STUB
    chmod +x "$SANDBOX/stub-retry/systemctl"
    export PATH="$SANDBOX/stub-retry:/usr/bin:/bin"

    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _TAC_CLEANROOM_ENTERED=1
        _TAC_CLEANROOM_TENANTS_STOPPED=("llama-cuda-llama32-3b-chat.service")
        _tac_cleanroom_restore
    ' _ "$REPO_ROOT"

    [ "$status" -eq 0 ]
    # The failure must NOT be reported: the retry succeeded.
    [[ "$output" != *"FAILED to restore"* ]] \
        || { echo "the restore gave up on the first refusal:"; printf '%s\n' "$output"; return 1; }
    [[ "$output" == *"restored tenant llama-cuda-llama32-3b-chat.service (on retry)"* ]] \
        || { echo "the retry's success was not reported:"; printf '%s\n' "$output"; return 1; }
    # A failed state is cleared before the attempts — a plain start on a failed unit is refused.
    # Line-anchored: the stub logs "$*", so each line is the argument string in full.
    [ "$(grep -c '^--user reset-failed llama-cuda-llama32-3b-chat.service$' "$SYSTEMCTL_LOG")" -ge 1 ] \
        || { echo "the failed state was never cleared:"; cat "$SYSTEMCTL_LOG"; return 1; }
    [ "$(grep -c '^--user start llama-cuda-llama32-3b-chat.service$' "$SYSTEMCTL_LOG")" -eq 2 ] \
        || { echo "expected exactly two start attempts:"; cat "$SYSTEMCTL_LOG"; return 1; }
}

@test "stop-lane: non-census lane stopped by clean-room is recorded and restarted on restore (F7)" {
    export TAC_CLEANROOM_TEST_STOPS=1
    export SYSTEMCTL_LOG="$BATS_TEST_TMPDIR/lane-restore.log"
    : > "$SYSTEMCTL_LOG"
    mkdir -p "$SANDBOX/stub-lane"
    cat > "$SANDBOX/stub-lane/systemctl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SYSTEMCTL_LOG"
exit 0
STUB
    chmod +x "$SANDBOX/stub-lane/systemctl"
    export PATH="$SANDBOX/stub-lane:/usr/bin:/bin"

    run bash -c '
        export LLM_AUTOTUNE_CENSUS=""
        source "$1/bin/_tac-bin-lib.sh"
        _TAC_CLEANROOM_TENANTS_STOPPED=()
        _tac_cleanroom_stop_lane "llama-xe-minicpm5-1b-chat.service"
        _TAC_CLEANROOM_ENTERED=1
        _tac_cleanroom_restore
    ' _ "$REPO_ROOT"

    [ "$status" -eq 0 ]
    grep -qx -- '--user stop llama-xe-minicpm5-1b-chat.service' "$SYSTEMCTL_LOG"
    grep -qx -- '--user start llama-xe-minicpm5-1b-chat.service' "$SYSTEMCTL_LOG"
}

@test "runner-units: discovers github-actions-runner*.service alongside actions.runner.* (F12)" {
    mkdir -p "$SANDBOX/stub-units"
    cat > "$SANDBOX/stub-units/systemctl" <<'STUB'
#!/usr/bin/env bash
if [[ "$1" == "--user" && "$2" == "list-unit-files" ]]; then
    case "${3:-}" in
        actions.runner.*) printf 'actions.runner.a.service enabled\n' ;;
        github-actions-runner*.service)
            printf 'github-actions-runner-box.service enabled\n'
            printf 'github-actions-runner-box.service enabled\n'
            ;;
        *) ;;
    esac
fi
exit 0
STUB
    chmod +x "$SANDBOX/stub-units/systemctl"
    export PATH="$SANDBOX/stub-units:/usr/bin:/bin"

    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runner_units
    ' _ "$REPO_ROOT"

    [ "$status" -eq 0 ]
    grep -qx 'user|actions.runner.a.service' <<< "$output"
    [ "$(grep -cx 'user|github-actions-runner-box.service' <<< "$output")" -eq 1 ]
}

@test "measurement window: normal exit restores clean-room and releases suspend; rc 7 releases only" {
    local _susp="$SANDBOX/win.suspend" _log="$SANDBOX/win.log" _trace="$SANDBOX/win.trace"
    : > "$_trace"

    run env _TRACE="$_trace" bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_ci_gate() { return 0; }
        _tac_cleanroom_enter() { printf "ENTER\n" >> "$_TRACE"; return 0; }
        _tac_cleanroom_restore() { printf "RESTORE\n" >> "$_TRACE"; return 0; }
        _tac_gpu_wait_baseline() { printf "verdict=pass\n"; return 0; }
        trap "_tac_measurement_window_exit" EXIT
        _tac_measurement_window_enter "test-win" "'"$_susp"'" "$1" "fake.service" "'"$_log"'" 5 1
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [ ! -e "$_susp" ]
    grep -qx 'ENTER' "$_trace"
    grep -qx 'RESTORE' "$_trace"

    : > "$_trace"
    run env _TRACE="$_trace" bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_ci_gate() { printf "CI_REFUSE\n" >> "$_TRACE"; return 7; }
        _tac_cleanroom_enter() { printf "MUST_NOT_ENTER\n" >> "$_TRACE"; return 0; }
        _tac_cleanroom_restore() { printf "MUST_NOT_RESTORE\n" >> "$_TRACE"; return 0; }
        trap "_tac_measurement_window_exit" EXIT
        _tac_measurement_window_enter "test-win" "'"$_susp"'" "$1" "fake.service" "'"$_log"'" 5 1
    ' _ "$REPO_ROOT"
    [ "$status" -eq 7 ]
    [ ! -e "$_susp" ]
    grep -qx 'CI_REFUSE' "$_trace"
    ! grep -q 'MUST_NOT_ENTER' "$_trace"
    ! grep -q 'MUST_NOT_RESTORE' "$_trace"
}

# ==============================================================================
# THE SURVEY ITSELF (2026-12-11) — an idle listener with NO unit must be seen.
# ==============================================================================
# WHY: _tac_cleanroom_runner_pids reads /proc for an exe named Runner.Listener, and this
# box runs its runners as BARE processes — /home/wayne/actions-runner-ubuntu-console/bin/
# Runner.Listener with no actions.runner.* unit (its unit is
# github-actions-runner-ubuntu-console.service, which the actions.runner.* glob never
# matches).  A runner WITH a job is still caught by the [R]unner.Worker grep, but an IDLE
# one was invisible, so a sweep could measure beside it.  Measured 2026-12-11: the case
# below is the first to drive the real survey — the older v49 case stubs the survey away,
# so nothing asserted what it actually reports.
#
# FALSIFICATION: drop the `Runner.Listener` exe test from _tac_cleanroom_runner_pids and
# case "the survey sees" goes red; return a pid unconditionally and the control goes red.
@test "survey: an idle Runner.Listener with no unit is REPORTED, and a control is not" {
    local _fake="$SANDBOX/fake-runner/bin"
    mkdir -p "$_fake"
    # A real ELF whose NAME is Runner.Listener.  `cp sleep Runner.Listener` CANNOT be used:
    # this box's binary policy refuses it ("Requested utility Runner does not match
    # executable name", measured 2026-12-11), so the fixture is compiled.  The survey reads
    # /proc/<pid>/exe and compares the basename of the link target.
    printf '#include <unistd.h>\nint main(void){ sleep(60); return 0; }\n' > "$SANDBOX/runner.c"
    (cc "$SANDBOX/runner.c" -o "$_fake/Runner.Listener" 2>/dev/null \
        || gcc "$SANDBOX/runner.c" -o "$_fake/Runner.Listener" 2>/dev/null) \
        || skip "no C compiler to build the Runner.Listener fixture"
    "$_fake/Runner.Listener" &
    local _rp=$!
    # No Runner.Worker child: this is an IDLE listener, the case the Worker grep misses.
    sleep 0.2

    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runner_pids
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"$_rp|"* ]] || {
        echo "the survey did not report idle listener pid $_rp:"
        echo "output=${output:-<none>}"
        kill "$_rp" 2>/dev/null || true
        return 1
    }

    kill "$_rp" 2>/dev/null || true
    wait "$_rp" 2>/dev/null || true
    sleep 0.2
    # The CONTROL: with that listener gone, the same survey must not report its pid.
    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runner_pids
    ' _ "$REPO_ROOT"
    [[ "$output" != *"$_rp|"* ]]
}

@test "survey: a Runner.Worker is NOT reported as a runner (one runner, counted once)" {
    # The exe test separates a listener from the worker a job spawns; without it the hold
    # would count one runner twice and SIGSTOP a worker instead of the listener.
    local _fake="$SANDBOX/fake-worker/bin"
    mkdir -p "$_fake"
    printf '#include <unistd.h>\nint main(void){ sleep(60); return 0; }\n' > "$SANDBOX/worker.c"
    (cc "$SANDBOX/worker.c" -o "$_fake/Runner.Worker" 2>/dev/null \
        || gcc "$SANDBOX/worker.c" -o "$_fake/Runner.Worker" 2>/dev/null) \
        || skip "no C compiler to build the Runner.Worker fixture"
    "$_fake/Runner.Worker" &
    local _wp=$!
    sleep 0.2
    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runner_pids
    ' _ "$REPO_ROOT"
    kill "$_wp" 2>/dev/null || true
    wait "$_wp" 2>/dev/null || true
    [[ "$output" != *"$_wp|"* ]]
}

# ── v10: restore holds watchdogs until the tenant is healthy ────────────────
# Measured 2026-12-23 12:56:35 GMT, Dell, model bench --no-eval 1 smoke:
# restore released llama-watchdog.timer FIRST, the timer fired at once with
# the suspend marker already gone, llama-watchdog.sh probed GPU util 17%
# (the CUDA tenant itself loading), logged "GPU busy — stopping
# llama-cuda-llama32-3b-chat", and stopped it 1s after restore. Only the
# lane-retry timer recovered production minutes later.
# FALSIFICATION: move _tac_cleanroom_release_watchdogs back to the top of
# _tac_cleanroom_restore and the first case goes red — the watchdog stub
# sees itself released during the health wait and records the stop.
@test "restore: watchdog firing during tenant restore cannot stop the tenant (2026-12-23)" {
    export TRACE_LOG="$BATS_TEST_TMPDIR/restore-race.log"
    : > "$TRACE_LOG"
    export HEALTH_MARK="$BATS_TEST_TMPDIR/health-once"
    rm -f "$HEALTH_MARK"
    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        systemctl() {
            printf "systemctl %s\n" "$*" >> "$TRACE_LOG"
            if [[ "$2" == "cat" ]]; then
                printf "ExecStart=/bin/llama-server --port 18081\n"
            fi
            return 0
        }
        # The watchdog tick, replayed from the captured journal sequence:
        # it fires DURING the health wait (first probe = still loading).
        # If the watchdog units have already been released, it stops the
        # tenant, exactly as 12:56:35; held, it can only observe.
        curl() {
            if grep -q "start llama-watchdog.timer" "$TRACE_LOG"; then
                printf "WATCHDOG_STOPPED_TENANT util=17%%\n" >> "$TRACE_LOG"
            else
                printf "watchdog-held-during-restore\n" >> "$TRACE_LOG"
            fi
            if [[ -e "$HEALTH_MARK" ]]; then return 0; fi
            : > "$HEALTH_MARK"
            return 1
        }
        _TAC_CLEANROOM_ENTERED=1
        _TAC_CLEANROOM_WATCHDOGS_STOPPED=("llama-watchdog.timer" "llama-watchdog-guard.timer")
        _TAC_CLEANROOM_TENANTS_STOPPED=("llama-cuda-llama32-3b-chat.service")
        _tac_cleanroom_restore
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ] || { echo "restore rc=$status: $output"; cat "$TRACE_LOG"; return 1; }
    ! grep -q "WATCHDOG_STOPPED_TENANT" "$TRACE_LOG" \
        || { echo "watchdog stopped the restoring tenant:"; cat "$TRACE_LOG"; return 1; }
    grep -q "watchdog-held-during-restore" "$TRACE_LOG"
    # Order: tenant start, then health, then watchdog release — last.
    local _tenant_line _watchdog_line
    _tenant_line="$(grep -n "start llama-cuda-llama32-3b-chat.service" "$TRACE_LOG" | head -1 | cut -d: -f1)"
    _watchdog_line="$(grep -n "start llama-watchdog.timer" "$TRACE_LOG" | head -1 | cut -d: -f1)"
    [ -n "$_tenant_line" ] && [ -n "$_watchdog_line" ] && [ "$_tenant_line" -lt "$_watchdog_line" ] \
        || { echo "watchdogs not released last:"; cat "$TRACE_LOG"; return 1; }
    [[ "$output" == *"tenant llama-cuda-llama32-3b-chat.service healthy"* ]]
}

@test "restore: tenant never healthy still releases watchdogs, bounded (2026-12-23)" {
    # The failure half of the invariant: the hold must not become permanent.
    # A tenant whose health never passes (bounded wait) and a tenant whose
    # start is refused both still end with the watchdogs released.
    export TRACE_LOG="$BATS_TEST_TMPDIR/restore-fail.log"
    : > "$TRACE_LOG"
    run env TAC_CLEANROOM_RESTORE_HEALTH_TIMEOUT_S=2 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        systemctl() {
            printf "systemctl %s\n" "$*" >> "$TRACE_LOG"
            if [[ "$2" == "cat" ]]; then
                printf "ExecStart=/bin/llama-server --port 18081\n"
            fi
            return 0
        }
        curl() { return 1; }
        _TAC_CLEANROOM_ENTERED=1
        _TAC_CLEANROOM_WATCHDOGS_STOPPED=("llama-watchdog.timer")
        _TAC_CLEANROOM_TENANTS_STOPPED=("llama-cuda-llama32-3b-chat.service")
        _tac_cleanroom_restore
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ] || { echo "restore rc=$status: $output"; cat "$TRACE_LOG"; return 1; }
    [[ "$output" == *"did not pass health"* ]] \
        || { echo "unhealthy tenant not reported: $output"; return 1; }
    grep -q "start llama-watchdog.timer" "$TRACE_LOG" \
        || { echo "watchdogs never released after failed health:"; cat "$TRACE_LOG"; return 1; }
}


@test "restore: an invalid health timeout falls back to 240s and the report agrees" {
    # v11 raised the default 90 -> 240 but left the invalid-value fallback
    # at 90, while the failure message echoed the raw invalid value: the
    # wait and its own report disagreed.  sleep is stubbed to advance
    # SECONDS by 100 per call, so the bound actually waited is countable
    # in curl probes without waiting it out: a 90s fallback stops after
    # 2 probes, the 240s fallback needs at least 3.
    export PROBE_LOG="$BATS_TEST_TMPDIR/health-probes.log"
    : > "$PROBE_LOG"
    run env TAC_CLEANROOM_RESTORE_HEALTH_TIMEOUT_S=banana bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        systemctl() {
            if [[ "$2" == "cat" ]]; then
                printf "ExecStart=/bin/llama-server --port 18081\n"
            fi
            return 0
        }
        curl() { printf "probe\n" >> "$PROBE_LOG"; return 1; }
        sleep() { SECONDS=$(( SECONDS + 100 )); }
        printf "resolved=%s\n" "$(_tac_cleanroom_restore_health_timeout)"
        _tac_cleanroom_tenant_health_report llama-cuda-llama32-3b-chat.service
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ] || { echo "report rc=$status: $output"; return 1; }
    [[ "$output" == *"resolved=240"* ]] \
        || { echo "invalid timeout did not resolve to 240: $output"; return 1; }
    [[ "$output" == *"did not pass health within 240s"* ]] \
        || { echo "report does not name the waited bound: $output"; return 1; }
    [[ "$output" != *"banana"* ]] \
        || { echo "report echoes the invalid value: $output"; return 1; }
    local probes
    probes=$(wc -l < "$PROBE_LOG")
    [ "$probes" -ge 3 ] \
        || { echo "only $probes probes: the wait fell back short of 240s"; return 1; }
    # Valid values still tune the bound; unset is the same 240 default.
    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        TAC_CLEANROOM_RESTORE_HEALTH_TIMEOUT_S=7 _tac_cleanroom_restore_health_timeout
        TAC_CLEANROOM_RESTORE_HEALTH_TIMEOUT_S=-5 _tac_cleanroom_restore_health_timeout
        TAC_CLEANROOM_RESTORE_HEALTH_TIMEOUT_S=1.5 _tac_cleanroom_restore_health_timeout
        unset TAC_CLEANROOM_RESTORE_HEALTH_TIMEOUT_S
        _tac_cleanroom_restore_health_timeout
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [ "$output" = $'7\n240\n240\n240' ] || { echo "resolver matrix wrong: $output"; return 1; }
}

@test "clean-room: stops active llama-basalt-*.service and restores it; skips inactive primary lane" {
    # Regression (2027-01-01): model bench left llama-basalt-abliterated-chat.service
    # resident during row 1 while warning 'could not stop' for an inactive primary lane.
    local slog="$BATS_TEST_TMPDIR/systemctl.log"
    : > "$slog"
    run env SYSTEMCTL_LOG="$slog" bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        systemctl() {
            printf "%s\n" "$*" >> "$SYSTEMCTL_LOG"
            case "$2" in
                list-units)
                    printf "llama-basalt-abliterated-chat.service loaded active running Basalt\n"
                    return 0 ;;
                is-active)
                    [[ "${4:-}" == "llama-basalt-abliterated-chat.service" ]] && return 0
                    return 3 ;;
                *) return 0 ;;
            esac
        }
        _TAC_CLEANROOM_TENANTS_STOPPED=()
        _tac_cleanroom_stop_alt_tenants
        _tac_cleanroom_stop_lane "llama-cuda-qwen4-35b-a3b-chat.service"
        _TAC_CLEANROOM_ENTERED=1
        _tac_cleanroom_restore
    ' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [[ "$output" != *"could not stop"* ]]
    grep -qx -- '--user stop llama-basalt-abliterated-chat.service' "$slog"
    grep -qx -- '--user start llama-basalt-abliterated-chat.service' "$slog"
    ! grep -qx -- '--user stop llama-cuda-qwen4-35b-a3b-chat.service' "$slog"
}

@test "model stop: __BENCH_MODE=1 stops llama-server, never hijacks active *.basalt" {
    # Regression (2027-01-01): at end of GGUF bench row 1, __model_stop saw
    # ACTIVE_LLM_FILE=*.basalt, tore down Basalt mid-bench, and returned 0
    # before calling __llm_server_stop.
    local act="$BATS_TEST_TMPDIR/active_llm"
    printf 'Qwen4-35B-A3B-Abliterated-NVFP4.basalt\n' > "$act"
    local defs="$BATS_TEST_TMPDIR/stop.sh"
    awk '/^function __model_stop\(\) \{/{on=1} on{print} on&&/^\}/{exit}' \
        "$REPO_ROOT/scripts/11e-llm-model.sh" > "$defs"
    [ -s "$defs" ]
    run env ACTIVE_LLM_FILE="$act" __BENCH_MODE=1 LLM_PORT=18081 \
        LLM_BENCH_LOCK_FILE="$BATS_TEST_TMPDIR/bench.lock" bash -c '
        touch "$LLM_BENCH_LOCK_FILE"
        source "$1"
        __model_idle_release_stop() { :; }
        __model_stop_basalt_if_active() { echo HIJACKED_BASALT; return 0; }
        __model_stop_fermion_if_active() { echo HIJACKED_FERMION; return 0; }
        __llm_server_stop() { echo STOPPED_LLAMA; }
        __llm_server_gone() { return 0; }
        _tac_suspend_clear_own() { return 1; }
        _tac_suspend_held() { return 1; }
        __tac_info() { :; }
        __model_stop
    ' _ "$defs"
    [ "$status" -eq 0 ]
    [[ "$output" == *"STOPPED_LLAMA"* ]]
    [[ "$output" != *"HIJACKED_BASALT"* ]]
    [[ "$output" != *"HIJACKED_FERMION"* ]]
}
