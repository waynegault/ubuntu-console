#!/usr/bin/env bats
# ==============================================================================
# Unit — ci-runner-guard restarts only what nothing is holding
# ==============================================================================
# WHY (CI-RUNNER-OFFLINE-001, measured 2026-11-25):
#   `_tac_cleanroom_enter` stops every actions.runner.* unit for a sweep and relies on
#   `_tac_cleanroom_restore` in the SAME process to bring them back.  Two sweeps were
#   hard-killed that night (00:13, 00:47) and all three units stayed `inactive (dead)`
#   for 30+ minutes: `gh api .../actions/runners` reported `wsl-console-arm64: offline`,
#   every push to waynegault/ubuntu-console produced NO run, and that is indistinguishable
#   from a quiet branch.
#
# WHAT THESE CASES ASSERT — each by OUTCOME (a recorded `start`/none), never by a
# printed line:
#   1. active unit                                 -> never touched
#   2. down + hold request whose pid is ALIVE       -> NOT started (a live sweep owns it)
#   3. down + dead pid, record YOUNGER than the TTL -> NOT started (grace)
#   4. down + dead pid, record OLDER than the TTL   -> STARTED
#   5. down + no record at all, under the strikes   -> NOT started yet
#   6. down + no record at all, at the strikes      -> STARTED
#   7. pause marker                                 -> nothing touched
#   8. a start that FAILS                           -> exit 1 (reported, not swallowed)
#   9. a SYSTEM-scope runner that is down           -> STARTED, through sudo (v4)
#  10. an ACTIVE system runner                      -> never touched (status read in its scope)
#  11. a SYSTEM start refused by sudo               -> exit 1, and the command is named
#  12. a USER runner under this box's own name      -> STARTED (v5)
#
# FALSIFICATION: case 2 is the one that matters.  Replace `_alive` with `false` and
# case 2 goes red: the guard would fight a sweep that is correctly holding the box.
# Verified against that edit.
#
# HERMETIC: a stub systemctl is a FUNCTION in the child shell (the guard's own seam is
# CI_RUNNER_GUARD_SYSTEMCTL, a command name, which the stub satisfies on PATH), and the
# log fixture is a real file whose mtime is irrelevant — the record's own ts= is what is
# read.  No production unit and no /dev/shm state is touched.
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export REPO_ROOT
    GUARD="$REPO_ROOT/bin/ci-runner-guard.sh"
    export GUARD
    SANDBOX="$BATS_TEST_TMPDIR/sandbox"
    mkdir -p "$SANDBOX/bin" "$SANDBOX/logs" "$SANDBOX/state"
    export SANDBOX
    export SYS_LOG="$SANDBOX/systemctl.log"
    : > "$SYS_LOG"
    # The stub: list-unit-files reports one enabled runner unit; is-active answers from
    # The stub: list-unit-files reports one enabled runner unit per scope (the system scope
    # only when SYS_UNIT is set), is-active answers from $ACTIVE (user) or $ACTIVE_SYS
    # (system), and READS are never logged — a logged read would red every "nothing was
    # touched" case.  Writes are logged with their scope.
    cat > "$SANDBOX/bin/systemctl" <<'EOS'
#!/usr/bin/env bash
scope=system
if [[ "${1:-}" == "--user" ]]; then scope=user; shift; fi
case "${1:-}" in
  list-unit-files)
      if [[ "$scope" == user ]]; then
          printf "actions.runner.test.unit.service enabled\n"
          [[ -n "${GH_UNIT:-}" ]] && printf "%s enabled\n" "$GH_UNIT"
      elif [[ -n "${SYS_UNIT:-}" ]]; then
          printf "%s enabled\n" "$SYS_UNIT"
      fi
      exit 0 ;;
  is-active)
      if [[ "$scope" == user ]]; then
          [[ "${ACTIVE:-}" == "active" ]] && { echo active; exit 0; }
      else
          [[ "${ACTIVE_SYS:-}" == "active" ]] && { echo active; exit 0; }
      fi
      echo inactive; exit 3 ;;
  start)
      printf "%s start %s\n" "$scope" "${2:-}" >> "$SYS_LOG"
      if [[ "$scope" == user ]]; then
          [[ "${START_FAILS:-0}" == "1" ]] && exit 1
      else
          [[ "${START_FAILS_SYS:-0}" == "1" ]] && exit 1
      fi
      exit 0 ;;
esac
printf "%s %s\n" "$scope" "$*" >> "$SYS_LOG"
exit 0
EOS
    chmod +x "$SANDBOX/bin/systemctl"
    # sudo stub: a SYSTEM start goes through it, and a real sudo must never be reachable from
    # a test.  It records that root was asked, then runs the command.
    cat > "$SANDBOX/bin/sudo" <<'EOS'
#!/usr/bin/env bash
[[ "${1:-}" == "-n" ]] && shift
printf "sudo %s\n" "$*" >> "$SYS_LOG"
exec "$@"
EOS
    chmod +x "$SANDBOX/bin/sudo"
    export PATH="$SANDBOX/bin:$PATH"
    export CI_RUNNER_GUARD_SYSTEMCTL="$SANDBOX/bin/systemctl"
    export CI_RUNNER_GUARD_SUDO="$SANDBOX/bin/sudo"
    export CI_RUNNER_GUARD_STATE="$SANDBOX/state"
    export CI_RUNNER_GUARD_LOG_GLOBS="$SANDBOX/logs"
    export CI_RUNNER_GUARD_PAUSE="$SANDBOX/absent.pause"
    export CI_RUNNER_GUARD_STRIKES=1
    unset ACTIVE ACTIVE_SYS START_FAILS START_FAILS_SYS SYS_UNIT GH_UNIT
}

# _record <pid> <ts> — write a hold-request line the way the clean-room journals it.
_record() {
    printf '2026-11-25 00:47:08 [autotune] clean-room: runner-hold-request actions.runner.test.unit.service pid=%s ts=%s\n' "$1" "$2" > "$SANDBOX/logs/autotune-1.log"
}

@test "active unit is never touched" {
    export ACTIVE=active
    run bash "$GUARD"
    [ "$status" -eq 0 ]
    [ ! -s "$SYS_LOG" ]
}

@test "down with a LIVE requester: not started (a sweep owns it)" {
    _record $$ "$(date +%s)"      # $$ of the test shell is alive
    run bash "$GUARD"
    [ "$status" -eq 0 ]
    [ ! -s "$SYS_LOG" ]
}

@test "down with a dead requester but a YOUNG record: grace, not started" {
    _record 999999 "$(date +%s)"
    run bash "$GUARD"
    [ "$status" -eq 0 ]
    [ ! -s "$SYS_LOG" ]
}

@test "down with a dead requester and an OLD record: STARTED" {
    _record 999999 "$(( $(date +%s) - 25200 ))"   # 7h, past the 6h default
    run bash "$GUARD"
    [ "$status" -eq 0 ]
    grep -q "start actions.runner.test.unit.service" "$SYS_LOG"
}

@test "down with NO record under the strike threshold: waits one tick" {
    export CI_RUNNER_GUARD_STRIKES=2
    run bash "$GUARD"
    [ "$status" -eq 0 ]
    [ ! -s "$SYS_LOG" ]
}

@test "down with NO record at the strike threshold: STARTED" {
    run bash "$GUARD"
    [ "$status" -eq 0 ]
    grep -q "start actions.runner.test.unit.service" "$SYS_LOG"
}

@test "pause marker stands the guard down" {
    touch "$SANDBOX/paused"
    export CI_RUNNER_GUARD_PAUSE="$SANDBOX/paused"
    _record 999999 "$(( $(date +%s) - 25200 ))"
    run bash "$GUARD"
    [ "$status" -eq 0 ]
    [ ! -s "$SYS_LOG" ]
}

@test "a SYSTEM-scope runner that is down is restarted, through sudo" {
    # v4.  A runner installed as a system unit was invisible to this guard: it enumerated
    # `--user` only and reported "nothing to supervise" while that runner stayed down after a
    # killed sweep.  The status must be read in its OWN scope too, or a live system unit reads
    # as "down" and gets started again on every tick.
    export SYS_UNIT="actions.runner.agent.box.service"
    run bash "$GUARD"
    [ "$status" -eq 0 ]
    grep -q "system start actions.runner.agent.box.service" "$SYS_LOG"
    grep -q "sudo .*systemctl start actions.runner.agent.box.service" "$SYS_LOG"
}

@test "an ACTIVE system runner is not touched" {
    # Both scopes active: the system unit must not be re-started on every tick, which is what
    # a status read in the WRONG scope would produce (a system unit answers nothing to --user).
    export SYS_UNIT="actions.runner.agent.box.service"
    export ACTIVE=active
    export ACTIVE_SYS=active
    run bash "$GUARD"
    [ "$status" -eq 0 ]
    [ ! -s "$SYS_LOG" ]
}

@test "a SYSTEM start refused by sudo exits 1 and names the command" {
    export SYS_UNIT="actions.runner.agent.box.service"
    export START_FAILS_SYS=1
    run bash "$GUARD"
    [ "$status" -eq 1 ]
    [[ "$output" == *"sudo -n systemctl start actions.runner.agent.box.service"* ]]
}

@test "a down USER runner named github-actions-runner* is restarted" {
    # This box installs its runner BY HAND as github-actions-runner-ubuntu-console.service,
    # not GitHub's actions.runner.* shape.  Enumerating only the latter left that runner
    # down, and the ARM64 CI arm queued forever (measured 2026-12-09).
    export GH_UNIT="github-actions-runner-ubuntu-console.service"
    run bash "$GUARD"
    [ "$status" -eq 0 ]
    grep -q "user start github-actions-runner-ubuntu-console.service" "$SYS_LOG"
}

@test "a start that FAILS exits 1" {
    export START_FAILS=1
    _record 999999 "$(( $(date +%s) - 25200 ))"
    run bash "$GUARD"
    [ "$status" -eq 1 ]
}

@test "recovers SIGSTOPped T-state Runner.Listener only when heavy-job is free (F12)" {
    local proc="$SANDBOX/proc" hj="$SANDBOX/bin/heavy-job" kill_stub="$SANDBOX/bin/kill"
    local kill_log="$SANDBOX/kill.log"
    mkdir -p "$proc/4455"
    printf 'Runner.Listener\n' > "$proc/4455/comm"
    printf '4455 (Runner.Listener) T 1 4455 4455 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 100 0 0\n' \
        > "$proc/4455/stat"
    cat > "$kill_stub" <<EOF
#!/usr/bin/env bash
printf '%s\n' "\$*" >> "$kill_log"
exit 0
EOF
    chmod +x "$kill_stub"
    export ACTIVE=active CI_RUNNER_GUARD_PROC_ROOT="$proc" CI_RUNNER_GUARD_TEST_PROC=1
    export CI_RUNNER_GUARD_KILL="$kill_stub" CI_RUNNER_GUARD_HEAVY_JOB="$hj"

    printf '#!/usr/bin/env bash\necho "heavy-job: BUSY (pid=99)"\n' > "$hj"
    chmod +x "$hj"
    : > "$kill_log"
    run bash "$GUARD"
    [ "$status" -eq 0 ]
    [ ! -s "$kill_log" ]
    [[ "$output" == *"deferred"* ]]

    printf '#!/usr/bin/env bash\necho "heavy-job: FREE"\n' > "$hj"
    chmod +x "$hj"
    : > "$kill_log"
    run bash "$GUARD"
    [ "$status" -eq 0 ]
    grep -qx -- '-CONT 4455' "$kill_log"
    [[ "$output" == *"RESUMED frozen Runner.Listener pid=4455"* ]]
}

# end of file
