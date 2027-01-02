#!/usr/bin/env bash
# shellcheck shell=bash
# ==============================================================================
# _tac-lib-ci.sh — GitHub Actions CI runner discovery, hold, and refusal gate.
# ==============================================================================
# Sourced by bin/_tac-bin-lib.sh; sets no shell options of its own.
#
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 30
#   v30 (2027-01-02): _tac_ci_relaunch_stopped_dirs skips directories whose
#     Runner.Listener is already alive (e.g. restarted by its systemd unit), and
#     relaunches genuinely unit-less runners with SIGINT/SIGQUIT reset to SIG_DFL
#     and OC_PURGE_SELF_AGENT unset so backgrounding (&) never poisons CI child
#     shells with SIG_IGN on SIGINT or inherited operator shell env.
#   v29 (2027-01-01): _tac_ci_gh falls back to _TAC_CLEANROOM_REPO/REPO when
#     invoked outside a git worktree (e.g. from ~), so `gh run list`/`cancel`
#     can name and cancel remote runs instead of always falling back to local.
#   v28 (2026-12-29): _tac_ci_wait_idle names the busy runner/run id at wait
#     entry and on 60s heartbeats so the operator can see what is blocking.
#   v27 (2026-12-28): every gh call the gate makes is BOUNDED (_tac_ci_gh,
#     TAC_CI_GH_TIMEOUT_S, default 30s).  The run-list/view/api/cancel calls
#     were unbounded: a hung gh (network stall, keyring prompt in a bare
#     session) wedged the gate itself, so a measurement could neither
#     proceed nor refuse by name.  A timed-out gh now reads exactly like
#     the unauthenticated/offline gh the callers already handle: empty
#     answer, refusal by name, never a silent proceed.  Same bound shape
#     as scripts/09c-oc-core.sh (`timeout -k 10 30 gh run list`).
#   v26 (2026-12-27): collapse 2-line swallow-ok marker onto single line above queue probe.
#   v25 (2026-12-23): the [w] wait is BOUNDED SHORT by default (600s, was
#     3600s) and heartbeats.  Measured 2026-12-23: bench waited the full
#     3600s, refused rc=7 having measured nothing, was relaunched by hand,
#     then waited a further 3060s — 111 minutes of gate, zero rows.  An
#     hour-long silent wait that ends in refusal is the worst arm: it burns
#     the operator's window AND the heavy-job/power holds, then still needs
#     a relaunch.  600s covers a finishing job; a longer deliberate wait is
#     still available by naming TAC_CI_WAIT_SECONDS explicitly.  The banner
#     also quoted a 300s poll the code never used (actual 30s) — fixed.
#   v24 (2026-12-22): STUB_CI_WORKERS_FILE — the STUB_CI_WORKERS seam, but REREAD on
#     every call, so a case can prove that a bounded wait ends the moment the queue
#     clears.  A fixed variable cannot change mid-run, and the wait's early-exit arm
#     (autotune-rows v59: a busy queue delays the spent-ledger reset, then arms) was
#     otherwise unfalsifiable without live runner state.  Falsifier in suite 92.
#   v23 (2026-12-22): [c] cancels locally when gh cannot. gh is not
#     authenticated on the ASUS, so the prompt offered cancel and then
#     REFUSED with 'gh named no run' — an offered arm that cannot work.
#     _tac_ci_cancel_local stops the busy runner unit (journalled and
#     recorded for clean-room restore, like a hold) or TERMs a unit-less
#     listener/worker (dir recorded for relaunch at restore), so [c]
#     clears this box and the settle/wait-idle path proceeds. gh stays
#     first choice when it can name and cancel the run.
#   v21 (2026-12-20): cancelled-job runner lag drains instead of refusing.
#     GitHub showed no running/queued run while the local runner still
#     executed the cancelled job; autotune aborted rc=7 twice. When gh
#     proves nothing is queued/in_progress, wait TAC_CI_DRAIN_WAIT_S
#     (default 120) for the local census to clear before prompting.
#   v18 (2026-12-18): a setsid background lane inherits a tty stdin but has
#     no controlling terminal; /dev/tty must actually open or the gate refuses
#     immediately instead of prompting into the void and defaulting to WAIT.
#   v17 (2026-12-13): v14's record corrected at the owner's instruction (Wayne, 2026-12-13).
#     v14 claimed "v13's queue work rewrote the refusal and dropped `gh run cancel <run-id>`",
#     and that the case "ci gate: CI in flight REFUSES by default and measures nothing" was red
#     against v13.  Neither is true, and the record must not say otherwise: the `*)` arm is
#     byte-identical at v10 (ebb9f47b), v11 (1fb3f420) and v13 (7e046ad3) — checked out and
#     compared — and that case never reads it, because with no terminal it is served by the
#     no-terminal refusal, which has always printed `stop it: gh run view <run-id> --json jobs ;
#     gh run cancel <run-id>`.  The case passed 27/27 locally and 1721 ok / 0 red on the runner
#     at 1fb3f420.  v14's CODE change stands and is an improvement: the DEFAULT REFUSE arm — the
#     one an unusable answer reaches — now names how to identify and stop the job, which it had
#     never done.  Only the premise is corrected; the added lines are untouched.
#   v16 (2026-12-12): ONE box-tag derivation.  v15 added `_tac_ci_this_box_tag` and left the
#     same arch→tag `case` in `_tac_ci_runs_running_jobs` and `_tac_ci_run_on_other_box`, so the
#     library carried three copies of the fact that aarch64 is ARM64 and x86_64 is X64 — the
#     shape where a correction to one silently misses the other two.  Both now call the one
#     helper, which also drops an unused `_arch` local.  v15's queue filter still works: it is
#     the same function, reached the same way.
#   v15 (2026-12-12): the queue count is BOX-AWARE.  `_tac_ci_run_named_other_box` skips a run
#     whose every box-tagged job name is the other box's, because a queued run carries no
#     labels and no runner (measured 23:59 GMT: labels=null, runnerName=none for all six jobs
#     of run 49042252785, every name ending "(ARM64)").  ci.yml names each job
#     "... (${{ matrix.box }})" from config/hosts.d, so the suffix is the box.  Without this a
#     push's ARM64 backlog refused every sweep on the X64 box: measured 23:49 with ZERO
#     Runner.Worker processes here.  Our own queued run is still counted (the converse case).
#   v14 (2026-12-12): the default REFUSE arm names how to stop the CI.  The arm an unusable
#     answer reaches used to say only "Nothing was measured and nothing was changed", so an
#     operator was refused without being told how to identify or stop the job holding the box;
#     it now prints `gh run list` and `gh run cancel <run-id>`.  The commit that landed this
#     attributed it to a regression from v13 and cited the repo's own "REFUSES by default" case —
#     see v17: nothing had been dropped, and that case was green.
#   v13 (2026-12-12): the refused-cancel hint stops naming THIS box's runner unit.  It said
#     `systemctl --user stop github-actions-runner-ubuntu-console.service`, and the Dell serves
#     CI with no unit at all — a single-box literal in shared code, which is the thing
#     docs/box-sensitive-code.md §1 item 3 forbids.  The instruction is now what actually
#     clears a queued box on either box: cancel the QUEUED runs first, then the running one.
#   v12 (2026-12-12): `_tac_ci_queue_behind` counts FOUR waiting statuses, not one.  Measured
#     at 21:49 GMT, minutes after v11 landed: this box's own CI run for that push read
#     `pending`, and the `queued`-only filter named only the Secret Scan run beside it — the
#     count that decides `[c]` was short by the run that mattered.  `gh run list --json
#     status` reports queued, pending, requested and waiting for runs no runner has started;
#     all four now count, and the refusal prints which spelling each run carries.
#   v11 (2026-12-12): the gate counts the QUEUE behind the running job.  Measured that day at
#     21:16-21:19 GMT in Wayne's `model autotune 1`: `[c]` cancelled run 49019242359, and at
#     21:19:43 the freed runner picked up run 49027286739 — a run created at 21:16:23, BEFORE
#     the cancel.  The 180 s drain then watched a different job execute and refused rc=7
#     having measured nothing, without ever naming that run.  Three changes, his instruction
#     ("Do c + a, and d as the default"): (1) `_tac_ci_queue_behind` counts the runs WAITING
#     for a runner, and `[c]` is REFUSED while any is waiting, because a cancel would be
#     undone by the next one; (2) the post-cancel wait stopped being a blind drain —
#     `_tac_ci_cancel_settle` names the run that took the runner and returns at once, and
#     otherwise says it is waiting out the two-minute Worker-log window rather than refusing
#     blind; (3) `[w]` is the DEFAULT when runs are queued (it stays `[r]` when none are, and
#     the no-terminal path still refuses).
#   v10 (2026-12-12): the hold's cgroup check honours the hermetic umbrella.  v9 CHANGED this
#     block in a worktree that was never committed — the edit did not reach the tree, so the
#     runner kept skipping fixture pids as "systemd owns it" and printed "runners: none
#     running" while every local run passed.  Reproduced by stubbing `ps` with the runner's
#     own cgroup line (EXIT=0 HELD=), fixed, and pinned by case 6 of suite 109.
#   v9 (2026-12-12): the hold's pid loop does not defer to a cgroup under the hermetic
#     umbrella.  Every CI job child inherits .../github-actions-runner*.service, so the
#     fixtures suite 88 spawns were skipped as "systemd owns it" and the hold reported
#     "runners: none running" ONLY on the runner.  The reason four earlier hypotheses
#     (order-dependence, the in-flight refusal, the survey, the umbrella) were wrong.
#   v8 (2026-12-12): the CI gate's `w` arm waits up to ONE HOUR, polling every 5 minutes
#     (was 300 s / 15 s).  A GitHub run on this box routinely outlives five minutes, so the
#     old bound expired mid-run and the gate refused a sweep that only had to wait.  The
#     cancel path keeps its own shorter drain (180 s / 10 s) because a cancelled run settles
#     far faster.  Wayne's instruction, 2026-12-12.
#   v7 (2026-12-12): TAC_TEST_HERMETIC is the UMBRELLA.  One declaration now covers the gate,
#     the runner survey and the /proc census, instead of a suite learning each probe's own
#     variable after a red.  TAC_BENCH_HERMETIC and STUB_CI_WORKERS keep working unchanged.
#   v6 (2026-12-11): `_tac_cleanroom_runners_in_flight` honours STUB_CI_WORKERS (1 = in
#     flight, 0 = idle).  tests/unit/92's deferral case already set it, but no code read
#     it, so that case was green only while the box was busy and its ARM case went red on
#     the runner (run 48887091342) — a test asking the machine it runs on.
#   v5 (2026-12-11): the "no terminal" test alone decides the prompt.  v4's extra provider
#     variable arm refused a caller that HAD supplied TAC_CI_PROMPT_FD — exactly what
#     tests/unit/103's prompt case does — so the case only passed by unsetting that
#     variable.  A workflow's stdin is not a tty, which the first clause already sees; the
#     arm added nothing but a hidden dependency on one CI provider.  Measured in run
#     48883789747 (case 1653).
#   v4 (2026-12-11): `_tac_ci_gate` honours TAC_BENCH_HERMETIC=1.  The suite declared the
#     seam, 11g honoured it, and this gate did not — so tests/test_bench_autotune_safety.py
#     read the machine and refused rc=7 on the CI runner, where the answer can only be
#     "in flight".  A hermetic run is not a measurement, so it has nothing to contend with.
#   v3 (2026-12-11): the gate's answer is read after stripping terminal control
#     sequences.  Measured the same day: the prompt captured "^[[28~c" for a typed 'c'
#     (a keypad/Page-Down escape), the byte-for-byte case missed it, and the run refused
#     while the operator had asked to cancel.  CSI sequences, whitespace and control
#     characters are removed; anything left that is not exactly c/w/r still refuses.
#   v2 (2026-12-11): the gate names the CI it refuses for, and can cancel it again.
#     (1) `gh run list --status in_progress` missed run 48687042773, which read `queued`
#     at run level while its job "Behavioral BATS (unit + integration) (ARM64)" was
#     in_progress here — the job endpoint is now the candidate set, filtered to this box's
#     runner; (2) the old `--template` call also exited 1 on gh 2.106 because --template
#     now requires --json, and its stderr went to /dev/null — the same silent "no run";
#     (3) a refusal that cannot name a run prints the busy local runner, its Worker log,
#     the run id that log carries, and the exact `gh run list`/`gh run cancel` commands;
#     (4) the no-tty refusal message names the manual identify/stop commands too.
#   v1 (2026-12-10): extracted CI runner discovery, hold/sigstop, cancel/wait,
#     and _tac_ci_gate from bin/_tac-bin-lib.sh v57; added TAC_CI_PROMPT_TIMEOUT
#     (default 60s) and TAC_CI_PROMPT_FD test seam so interactive prompts time
#     out cleanly to REFUSE (rc=7).
# ==============================================================================

# _tac_cleanroom_runner_ctl <scope> <action> <unit> [flags...] — one runner unit driven in its
# OWN systemd scope.  A user unit needs `--user`; a SYSTEM unit needs root, so its action goes
# through `sudo -n` (never a prompt: a sweep must not hang waiting for a password) and its
# failure is the caller's to report.
_tac_cleanroom_runner_ctl() {
    local _scope="$1" _action="$2" _unit="$3"
    shift 3
    if [[ "$_scope" == system ]]; then
        "${_TAC_CLEANROOM_SUDO:-sudo}" -n systemctl "$_action" "$@" "$_unit"
    else
        systemctl --user "$_action" "$@" "$_unit"
    fi
}

# _tac_cleanroom_runner_units — every actions.runner.* unit on this box as "<scope>|<unit>".
#
# BOTH SCOPES (v48, measured 2026-12-08).  This box's own registrations are user units, but
# systemd/runner-cpu-isolation.conf declares its destinations as `system/<unit>` — its drop-ins
# land in /etc/systemd/system/ and describe SYSTEM units.  So a runner installed the way that
# file prepares for was invisible to this hold AND to bin/ci-runner-guard.sh, and would have
# competed for CPU through every measured row while both reported a clean box.  Listing needs no
# privilege in either scope; only acting on a system unit does.
_tac_cleanroom_runner_units() {
    local _scope _u
    for _scope in user system; do
        while IFS= read -r _u; do
            [[ -n "$_u" ]] && printf '%s|%s\n' "$_scope" "$_u"
        done < <(if [[ "$_scope" == user ]]; then
                     {
                         # swallow-ok: an unreadable USER manager yields no units, an answer (none)
                         systemctl --user list-unit-files 'actions.runner.*' --no-legend 2>/dev/null
                         # swallow-ok: same as above, for hand-installed user runner units
                         systemctl --user list-unit-files 'github-actions-runner*.service' --no-legend 2>/dev/null
                     } | awk '{print $1}' | sort -u
                 else
                     # swallow-ok: as above, for the SYSTEM manager
                     systemctl list-unit-files 'actions.runner.*' --no-legend 2>/dev/null \
                         | awk '{print $1}' | sort -u
                 fi)
    done
}

# _tac_cleanroom_runner_pids — CI runner listeners on the box as "<pid>|<dir>", unit or not.
#
# WHY A PROCESS CENSUS (v49).  _tac_cleanroom_runner_units enumerates systemd units, and
# this box runs neither of its runners that way: `Runner.Listener run` under a supervisor,
# with no actions.runner.* unit in either scope.  So the hold saw nothing and the bench
# printed "0 runner" over a box running a 105-file unit suite and a 2 h integration job.
#
# EXE ONLY — the same rule as _tac_cuda_server_pids: a process can rename its argv, it
# cannot rename what it exec'd.  The EXE separates the listener from a job's worker, which
# execs .../bin/Runner.Worker, so one runner is never counted twice (busy and idle).  An
# argv test on $3 == run was tried first and is WRONG here: this box's cmdline carries only
# `Runner.Listener run` (measured 2026-12-10), so $3 is empty and the filter matched nothing.
# <dir> is the runner's own root (the parent of bin/), which is where its _diag/Worker_*.log
# lives.
#
# A systemctl FUNCTION is a test's stub (tests/unit/88-cleanroom-stop-seam.bats): the
# census yields nothing rather than reading the real /proc under a stub.
_tac_cleanroom_runner_pids() {
    # A stub, or the UMBRELLA, means the caller supplies the census: reading /proc here would
    # report this box's runners into a test that declared itself hermetic (2026-12-12).
    [[ "${TAC_TEST_HERMETIC:-0}" == "1" ]] && return 0
    declare -F systemctl >/dev/null && return 0
    local _d _exe
    for _d in /proc/[0-9]*
    do
        # swallow-ok: a process that exits mid-scan has no exe link; it cannot be a live runner
        _exe="$(readlink -f "$_d/exe" 2>/dev/null)" || continue
        [[ "${_exe##*/}" == "Runner.Listener" ]] || continue
        printf '%s|%s\n' "${_d#/proc/}" "$(
            # swallow-ok: an unreadable cwd reports the runner's exe path instead of its root
            cd "$(dirname "$_exe")/.." 2>/dev/null && pwd || printf '%s' "$_exe"
        )"
    done
}

# _tac_cleanroom_runner_busy_dir <runner-dir> — is a GitHub Actions job running there now?
# The unit-scoped _tac_cleanroom_runner_busy reads its answer from `systemctl show`; a
# runner with no unit has only its own working directory, and the evidence is the same:
# a Worker_<ts>-utc.log written inside the last two minutes (the reasoning and the bias are
# in _tac_cleanroom_runner_busy's header — a contended reading is a cost, a killed CI run
# is a false red on main).
_tac_cleanroom_runner_busy_dir() {
    local _dir="$1" _work
    [[ -n "$_dir" && -d "$_dir/_diag" ]] || return 1
    # swallow-ok: an unreadable _diag yields nothing, so the runner is NOT reported busy
    if ! _work="$(find "$_dir/_diag" -name 'Worker_*-utc.log' -mmin -2 2>/dev/null | head -1)"; then
        _work=""
    fi
    [[ -n "$_work" ]]
}

# _tac_cleanroom_hold_runners [restart] — stand every CI runner down for the sweep, journaling
# the request that brings it back.  Its own function since v48: the two-scope version pushed
# _tac_cleanroom_enter past the 100-line counter (§18.3 10.4).
#
# THREE OUTCOMES FOR ONE RUNNER, AND ONLY ONE OF THEM IS A HOLD:
#   * a unit that is up -> stopped (restartable through systemd) and journalled;
#   * an idle runner with NO unit (v49) -> held at SIGSTOP, released at restore by SIGCONT;
#   * a runner with a job IN FLIGHT (v49) -> named busy, left alone, and the sweep REFUSES
#     (rc 7).  A stop's safe direction is "leave it"; a measurement's is the opposite, and
#     this box's bench at 00:57-01:23 measured beside a CI job that then started a second
#     llama-server on the shared card.  There is no override: the job ends, the box frees.
# Returns 0 to proceed and 7 when a busy runner makes the box unusable for measurement.
_tac_cleanroom_hold_runners() {
    local _runner_units="" _rscope="" _r="" _pid _dir _busy=0
    _runner_units=$(_tac_cleanroom_runner_units)
    while IFS='|' read -r _rscope _r; do
        [[ -n "$_r" ]] || continue
        # The stop seam opens only for a `systemctl` FUNCTION (see the header of
        # tests/unit/88-cleanroom-stop-seam.bats), and a SYSTEM unit's stop goes through
        # sudo, which no such function can cover — so under a stub the system half is
        # refused rather than run against the real root manager.
        if [[ "$_rscope" == system ]] && declare -F systemctl >/dev/null; then
            _tac_cleanroom_msg \
                "clean-room: NOT holding system runner $_r - systemctl is a stub (test)"
            continue
        fi
        # swallow-ok: inactive runner units have nothing to hold
        _tac_cleanroom_runner_ctl "$_rscope" is-active --quiet "$_r" 2>/dev/null || continue
        # A job in flight is not a free unit -- see _tac_cleanroom_runner_busy above, which
        # owns the whole finding (v40).
        if _tac_cleanroom_runner_busy "$_r" "$_rscope"; then
            _TAC_CLEANROOM_RUNNERS_BUSY+=("unit|$_r")
            _tac_cleanroom_msg \
                "clean-room: runner $_r has a job IN FLIGHT - leaving CI alone"
            _busy=1
            continue
        fi
        # Journal the REQUEST to start it back before taking it down (v38).  A hard
        # kill of the sweep (SIGKILL, OOM, `wsl --shutdown`) skips restore() entirely,
        # and the stop above is lost with the stopped-list that held it — measured
        # 2026-11-25: two autotune sweeps were killed at 00:13 and 00:47 and all three
        # actions.runner.* units stayed stopped for 30+ min, so ubuntu-console CI
        # received nothing (CI-RUNNER-OFFLINE-001).  bin/ci-runner-guard.sh reads these
        # lines and holds the request for a bounded TTL, which keeps a LIVE sweep's
        # hold intact; here it is only the fallback for the process that dies.
        _tac_cleanroom_msg "clean-room: runner-hold-request $_r pid=$$ ts=$(date +%s)"
        # swallow-ok: a failed hold is reported by the else branch below, never hidden
        if _tac_cleanroom_runner_ctl "$_rscope" stop "$_r" >/dev/null 2>&1; then
            _TAC_CLEANROOM_RUNNERS_STOPPED+=("$_rscope|$_r")
            _tac_cleanroom_msg "clean-room: held runner $_r (prevents CI contention)"
        elif [[ "$_rscope" == system ]]; then
            _tac_cleanroom_msg \
                "clean-room: could NOT hold system runner $_r - needs passwordless sudo" \
                "(sudo -n systemctl stop $_r); CI may contend"
        else
            _tac_cleanroom_msg "clean-room: could NOT hold runner $_r - CI may contend"
        fi
    done <<< "$_runner_units"

    # The runners that are NOT units (v49).  A SYSTEMD unit's process is left to the loop
    # above: systemd owns its lifecycle, so SIGSTOP on it would fight the manager.
    local _pcg _punit
    while IFS='|' read -r _pid _dir
    do
        [[ "${_pid:-}" =~ ^[0-9]+$ ]] || continue
        # THE CGROUP TEST IS THE CI TRAP (2026-12-12).  Every process a CI job spawns inherits
        # the job's cgroup — measured on this box: the listener sits in
        # user@1000.service/app.slice/github-actions-runner.service, and a child of it keeps
        # that path — so a fixture pid is classified "systemd owns it, leave it alone" and the
        # hold reports "runners: none running" ONLY on the runner, where the shell's own
        # cgroup is non-systemd (locally 0::/non-systemd, which is why it passed here every
        # time).  A hermetic run's pids are fixtures with no service lifecycle, so the
        # umbrella skips the lookup.  MEASURED 2026-12-12: with `ps` stubbed to report the
        # runner's cgroup, the hold printed "runners: none running" and EXIT=0 HELD= — the
        # exact CI output — and this branch is why.
        if [[ "${TAC_TEST_HERMETIC:-0}" == "1" ]]; then
            _punit=""
        else
            # swallow-ok: an exited pid has no cgroup; treat as unit-less
            _pcg="$(ps -o cgroup= -p "$_pid" 2>/dev/null)" || _pcg=""
            _punit="$(_tac_cgroup_unit "$_pcg")"
        fi
        if [[ "$_punit" == actions.runner.* || "$_punit" == github-actions-runner*.service ]]; then
            continue
        fi
        if _tac_cleanroom_runner_busy_dir "$_dir"; then
            _TAC_CLEANROOM_RUNNERS_BUSY+=("process|$_pid|$_dir")
            _tac_cleanroom_msg \
                "clean-room: runner pid $_pid ($_dir) has a job IN FLIGHT - leaving CI alone"
            _busy=1
            continue
        fi
        # THE SEAM IS THE `systemctl` STUB, not TAC_TEST_TMPDIR (v49).  Every BATS case sets
        # TAC_TEST_TMPDIR, so gating the hold on it would leave the hold itself untestable —
        # the same hole v28 closed for the stops.  Under a stub the census already yields
        # nothing (see _tac_cleanroom_runner_pids), so nothing can be signalled by accident;
        # the test's own overridden census is the only way a pid reaches here, which is the
        # property wanted: a pid is held only when BOTH the census and the hold agree on it.
        # Journal the SIGSTOP hold so ci-runner-guard.sh can unfreeze a listener if SIGKILLed.
        _tac_cleanroom_msg \
            "clean-room: runner-sigstop-request pid=$_pid owner=$$ ts=$(date +%s) dir=$_dir"
        # swallow-ok: a pid that exited between the census and here is already not competing
        if kill -STOP "$_pid" 2>/dev/null; then
            _TAC_CLEANROOM_RUNNERS_HELD+=("$_pid|$_dir")
            _tac_cleanroom_msg \
                "clean-room: held runner pid $_pid (SIGSTOP, no unit; resumes at restore)"
        else
            _tac_cleanroom_msg \
                "clean-room: could NOT hold runner pid $_pid - CI may contend"
        fi
    done < <(_tac_cleanroom_runner_pids)

    (( _busy == 0 )) || return 7   # 7 = a busy runner makes the box unusable for measurement
    return 0
}

# _tac_cleanroom_runner_report — one line naming EVERY runner the census found and what
# happened to it.  "0 runner" over a running job was the false all-clear (v49); a count
# whose terms are never printed cannot be checked by the operator reading it.
_tac_cleanroom_runner_report() {
    local _n_stopped=${#_TAC_CLEANROOM_RUNNERS_STOPPED[@]}
    local _n_held=${#_TAC_CLEANROOM_RUNNERS_HELD[@]}
    local _n_busy=${#_TAC_CLEANROOM_RUNNERS_BUSY[@]} _b
    if (( _n_stopped + _n_held + _n_busy == 0 )); then
        _tac_cleanroom_msg "clean-room: runners: none running (units and processes both surveyed)"
        return 0
    fi
    _tac_cleanroom_msg \
        "clean-room: runners: ${_n_stopped} stopped, ${_n_held} held (SIGSTOP), ${_n_busy} busy"
    for _b in "${_TAC_CLEANROOM_RUNNERS_BUSY[@]:-}"
    do
        [[ -n "$_b" ]] || continue
        _tac_cleanroom_msg "clean-room:   BUSY ${_b#*|}"
    done
}

# _tac_cleanroom_runner_busy <unit> — is a GitHub Actions job running in this runner right now?
#
# A RUNNING JOB IS NOT A FREE UNIT.  `is-active` is true whenever the listener is up, including
# while it is executing a job, so the clean-room hold that tested only that killed CI mid-run:
# measured 2026-11-30, the sweep at 11:22:51 took wsl-console-arm64 down 1s into its job and
# GitHub recorded the run as `failure` (exit 143, "The runner has received a shutdown signal")
# with 514 BATS cases passed and none failed -- a killed job is indistinguishable from a broken
# commit to every reader of the run icon.  The same sweep at 10:36:34 stopped all three runners
# mid-flight.
#
# The runner's own diagnostics answer the only question that matters.  Each job writes
# `_diag/Worker_<YYYYMMDD-HHMMSS>-utc.log` (measured 2026-11-30; the name carries no agent), the
# file is appended to while the job runs, and it stops being written when the job ends.  An mtime
# inside the last two minutes therefore means a job is in flight or has only just finished --
# both are reasons not to stop the unit, and the bias is deliberately toward leaving CI alone:
# a contended reading is a cost, a killed CI run is a false red on main.
#
# Returns 0 when a job is in flight (caller must NOT stop), 1 otherwise.  The SCOPE is
# required for the `show` query (v48): a system-scope unit answers nothing to `--user show`,
# which read as "no job in flight" and would have stopped a system runner mid-job.
_tac_cleanroom_runner_busy() {
    local _unit="$1" _scope="${2:-user}" _dir="" _dg="" _work=""
    [[ -n "$_unit" ]] || return 1
    # `if !` rather than `|| _dir=""`: the assignment's status is the substitution's, so this
    # reads a failed probe without a swallow operator and stays safe under `set -e` in any caller.
    # swallow-ok: a unit with no WorkingDirectory yields empty, handled by the -d test below
    if ! _dir="$(_tac_cleanroom_runner_ctl "$_scope" show "$_unit" -p WorkingDirectory --value 2>/dev/null)"; then
        _dir=""
    fi
    [[ -n "$_dir" && -d "$_dir/_diag" ]] || return 1
    _dg="$_dir/_diag"
    # swallow-ok: an unreadable _diag yields nothing, so the runner is NOT reported busy
    if ! _work="$(find "$_dg" -name 'Worker_*-utc.log' -mmin -2 2>/dev/null | head -1)"; then
        _work=""
    fi
    [[ -n "$_work" ]]
}

# _tac_cleanroom_runners_in_flight — 0 when ANY CI runner on this box has a job in flight
# (or one that ended inside the busy window), 1 when every runner is idle.
#
# ONE PREDICATE, TWO CALLERS (v50).  _tac_cleanroom_hold_runners decides "busy" per runner
# and refuses with 7; autotune-rows' pre-flight wait must ask the SAME question before it
# announces the box idle, or the two disagree one line apart.  Measured 2026-12-10 05:47:51
# (`model autotune 1`): the pre-flight counted `Runner.Worker` processes, read 0 the second
# the job ended, printed "CI runner idle after 105s", and the clean-room then refused for the
# two minutes its Worker-log window stays hot — the batch exited 5 having measured nothing.
_tac_cleanroom_runners_in_flight() {
    local _scope _r _pid _dir _stub_now=""
    # STUB_CI_WORKERS — the TEST seam, "1" = in flight, "0" = idle, unset = ask the box.
    # tests/unit/92 already passed STUB_CI_WORKERS=1 to its deferral case, but nothing
    # honoured it: that case passed only because this box happened to be busy, and its
    # ARM case failed on CI because the runner's own job made the answer "in flight"
    # (measured 2026-12-11, run 48887091342).  Both arms now read the declaration, not the
    # machine, and an unset value keeps the real survey.
    # STUB_CI_WORKERS_FILE — the same seam, REREAD on every call, so a case can prove that a
    # bounded wait ends the moment the queue clears; a fixed variable cannot change mid-run.
    if [[ -n "${STUB_CI_WORKERS_FILE:-}" ]]; then
        # swallow-ok: an unreadable file yields the empty value, i.e. the idle answer
        read -r _stub_now < "${STUB_CI_WORKERS_FILE}" 2>/dev/null || _stub_now=""
        [[ "$_stub_now" == "1" ]]
        return
    fi
    if [[ -n "${STUB_CI_WORKERS:-}" ]]; then
        [[ "$STUB_CI_WORKERS" == "1" ]]
        return
    fi
    # The UMBRELLA (2026-12-12): a run that declares itself hermetic has nothing to contend
    # with, so the survey answers IDLE rather than reading this box's runner.
    if [[ "${TAC_TEST_HERMETIC:-0}" == "1" ]]; then
        return 1
    fi
    # A live Worker process is a job running, whatever the logs say.  This is the arm the
    # pre-flight used to ask on its own; it stays as one SIGNAL, never the whole answer.
    # swallow-ok: pgrep exit 1 means no worker runs, which is the idle answer
    pgrep -fc '[R]unner\.Worker' >/dev/null 2>&1 && return 0
    while IFS='|' read -r _scope _r; do
        [[ -n "$_r" ]] || continue
        # swallow-ok: an inactive unit has no job to be in flight
        _tac_cleanroom_runner_ctl "$_scope" is-active --quiet "$_r" 2>/dev/null || continue
        _tac_cleanroom_runner_busy "$_r" "$_scope" && return 0
    done < <(_tac_cleanroom_runner_units)
    while IFS='|' read -r _pid _dir; do
        [[ -n "$_pid" ]] || continue
        _tac_cleanroom_runner_busy_dir "$_dir" && return 0
    done < <(_tac_cleanroom_runner_pids)
    return 1
}

# _tac_ci_gh <gh_bin> <args...> — one gh call, bounded by TAC_CI_GH_TIMEOUT_S
# (default 30s, kill-after 5s).  The gate must never wedge on the tool it
# asks about contention: a hung gh is the same fact as an offline one, and
# every caller already treats an empty/failed answer as "cannot name it"
# and refuses by name.  An unusable bound falls back to the default rather
# than to no bound at all.
_tac_ci_gh() {
    local _gh="$1"
    shift
    local _t="${TAC_CI_GH_TIMEOUT_S:-30}"
    [[ "$_t" =~ ^[0-9]+$ ]] && (( _t > 0 )) || _t=30
    local _cwd=""
    # swallow-ok: outside a git worktree (e.g. invoked from ~) we fall back to repo root
    if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1
    then
        local _cand="${_TAC_CLEANROOM_REPO:-${REPO:-${TAC_REPO_ROOT:-}}}"
        [[ -n "$_cand" && -d "$_cand/.git" ]] && _cwd="$_cand"
    fi
    if [[ -n "$_cwd" ]]
    then
        (
            cd "$_cwd" || exit 1
            if command -v timeout >/dev/null 2>&1
            then
                timeout -k 5 "$_t" "$_gh" "$@"
            else
                "$_gh" "$@"
            fi
        )
    elif command -v timeout >/dev/null 2>&1
    then
        timeout -k 5 "$_t" "$_gh" "$@"
    else
        # No coreutils timeout on this box: run gh directly rather than
        # refusing every gate question; the bound is a guard, not a gate.
        "$_gh" "$@"
    fi
}

# _tac_ci_run_on_other_box <gh_bin> <run_id> — 0 when a run's in-progress jobs belong ONLY
# to another host's runner label (e.g. X64 vs ARM64), 1 when this box's or unknown.
_tac_ci_run_on_other_box() {
    local _gh="$1" _id="$2" _box _jobs _py
    [[ "${TAC_CI_CANCEL_ALL_BOXES:-0}" == "1" ]] && return 1
    # One box-tag derivation for the whole library (v16): this function and
    # _tac_ci_runs_running_jobs each carried their own copy of the arch→tag case.
    _box="$(_tac_ci_this_box_tag)"
    [[ -n "$_box" ]] || return 1
    # swallow-ok: gh view may fail or be unstubbed in tests; empty returns 1 (allow cancel)
    _jobs="$(_tac_ci_gh "$_gh" run view "$_id" --json jobs 2>/dev/null)" || return 1
    [[ -n "$_jobs" ]] || return 1
    local _repo_lib
    _repo_lib="${_TAC_CLEANROOM_REPO:-$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd)}"
    if [[ -n "${TAC_PYTHON:-}" && -x "${TAC_PYTHON}" ]]; then
        _py="$TAC_PYTHON"
    elif [[ -x "$_repo_lib/.venv/bin/python3" ]]; then
        _py="$_repo_lib/.venv/bin/python3"
    else
        # swallow-ok: missing python3 simply skips cross-box check and falls through to cancel
        _py="$(command -v python3 2>/dev/null || true)"
    fi
    [[ -n "$_py" && -x "$_py" ]] || return 1
    TAC_GH_JOBS="$_jobs" "$_py" - "$_box" <<'PY'
import json, os, sys
box = sys.argv[1].lower()
try:
    data = json.loads(os.environ.get("TAC_GH_JOBS", ""))
except Exception:
    raise SystemExit(1)
jobs = [j for j in (data.get("jobs") or []) if j.get("status") == "in_progress"]
if not jobs:
    jobs = data.get("jobs") or []
tagged = []
for j in jobs:
    labels = [str(x).lower() for x in (j.get("labels") or []) if x]
    rname = str(j.get("runnerName") or "").lower()
    if labels or rname:
        tagged.append((labels, rname))
if not tagged:
    raise SystemExit(1)
for labels, rname in tagged:
    if any(box in lbl for lbl in labels) or (box in rname):
        raise SystemExit(1)
raise SystemExit(0)
PY
}

# _tac_ci_runs_running_jobs [gh] — "<run_id>|<workflow>|<job>|<runner>" per run with a job
# IN PROGRESS on THIS box.  Returns 1 when no run can be named.
#
# THE RUN'S OWN STATUS IS NOT THE SIGNAL (measured 2026-12-11 01:09 UTC = 01:09 GMT).  Run
# 48687042773 read `queued` in `gh run list` while its job "Behavioral BATS (unit +
# integration) (ARM64)" was in_progress on wsl-console-arm64, so `--status in_progress`
# listed nothing and the gate answered "gh listed no in_progress run — REFUSING; cancel it
# by hand" without naming the run or a command.  The JOB endpoint carries the truth.
#
# `--template` also requires `--json` on gh 2.106: the old list call exited 1 into
# /dev/null, which read exactly like "no run in flight" — the same silent failure twice.
_tac_ci_runs_running_jobs() {
    local _gh="${1:-${TAC_GH_BIN:-gh}}"
    # ONE box-tag derivation for the whole library (v16).  This function,
    # _tac_ci_run_on_other_box and _tac_ci_this_box_tag each carried their own copy of the
    # arch→tag case, so a correction to one could silently miss the other two.
    local _box _sel_all _sel_job
    local _rows="" _jobs="" _status="" _id="" _name="" _job="" _runner="" _found=0
    _box="$(_tac_ci_this_box_tag)"
    _sel_all='.[] | select(.status=="queued" or .status=="in_progress") | "\(.status)|\(.databaseId)|\(.workflowName)"'
    _sel_job='.jobs[] | select(.status=="in_progress") | "\(.name)|\(.runner_name)"'
    _rows="$(_tac_ci_gh "$_gh" run list --limit 20 --json databaseId,workflowName,status \
        --jq "$_sel_all" 2>/dev/null)" || _rows="" # swallow-ok: gh offline reads empty; refusal names it
    [[ -n "$_rows" ]] || return 1
    while IFS='|' read -r _status _id _name
    do
        [[ -n "$_id" ]] || continue
        _jobs="$(_tac_ci_gh "$_gh" api "repos/{owner}/{repo}/actions/runs/$_id/jobs" \
            --jq "$_sel_job" 2>/dev/null)" || _jobs="" # swallow-ok: unreadable run names no job and is skipped
        while IFS='|' read -r _job _runner
        do
            [[ -n "$_job" ]] || continue
            # A job on the OTHER box is not ours to cancel.  An unknown runner is kept: the
            # local census already proved a job is in flight here, and a queued run whose
            # job is running is the only explanation this box can offer.
            if [[ -n "$_box" && -n "$_runner" && "${_runner,,}" != *"${_box,,}"* ]]; then
                continue
            fi
            printf '%s|%s|%s|%s\n' "$_id" "$_name" "$_job" "${_runner:-unknown runner}"
            _found=1
        done <<< "$_jobs"
    done <<< "$_rows"
    (( _found == 0 )) && return 1
    return 0
}

# _tac_ci_queue_behind [gh] — "<run_id>|<workflow>|<status>" per run WAITING for a runner,
# excluding the job this box is already executing.  Returns 1 when nothing is waiting.
#
# MEASURED 2026-12-12 21:16-21:19 GMT (Wayne's `model autotune 1`): `[c]` cancelled run
# 49019242359 and, 3 min later, the freed runner picked up run 49027286739 — created at
# 21:16:23, i.e. BEFORE the cancel.  Cancelling one run does not clear the box while another
# is queued; it hands the runner straight to the next one.  This count is what lets the gate
# say that BEFORE the cancel instead of discovering it after a 180 s drain.
#
# A run whose JOB is in_progress here is not waiting behind, even when GitHub calls the RUN
# `queued` (measured 2026-12-11 01:09 GMT): it is the one executing, so it is excluded.

# _tac_ci_this_box_tag — "X64" or "ARM64": the tag ci.yml's matrix puts in every job name,
# derived from config/hosts.d by tools/ci-boxes.sh.
_tac_ci_this_box_tag() {
    local _box="${TAC_HOST_CI_BOX:-}" _arch=""
    if [[ -z "$_box" ]]; then
        # swallow-ok: the uname fallback maps only known arches; an unknown one leaves it empty
        _arch="$(uname -m 2>/dev/null)" || _arch=""
        case "$_arch" in
            aarch64|arm64) _box="ARM64" ;;
            x86_64|amd64)  _box="X64" ;;
            *) ;;
        esac
    fi
    printf '%s' "$_box"
}

# _tac_ci_run_named_other_box <gh_bin> <run_id> — 0 when EVERY box-tagged job name names the
# OTHER box, 1 when this box's or when nothing is tagged.
#
# A QUEUED RUN HAS NO RUNNER AND NO LABELS (measured 2026-12-12 23:59 GMT): `gh run view
# --json jobs` answered `labels=null, runnerName=none` for every job of run 49042252785 while
# all six names ended "(ARM64)".  So labels cannot classify the queue, and the count that
# decides the gate counted a run that can never execute here: at 23:49 this box refused to
# measure with ZERO Runner.Worker processes on it, because a push's ARM64 jobs sat queued for
# the ASUS.  ci.yml names every job "... (${{ matrix.box }})" from config/hosts.d, so that
# suffix is the box — the same signal the operator reads.
_tac_ci_run_named_other_box() {
    local _gh="$1" _id="$2" _box _names _n _tagged=0 _mine=0
    _box="$(_tac_ci_this_box_tag)"
    [[ -n "$_box" ]] || return 1
    # swallow-ok: a failed or empty view is "unknown", which returns 1 and counts the run
    _names="$(_tac_ci_gh "$_gh" run view "$_id" --json jobs --jq '.jobs[].name' 2>/dev/null)" || return 1
    [[ -n "$_names" ]] || return 1
    while IFS= read -r _n; do
        [[ -n "$_n" ]] || continue
        case "$_n" in
            *"(X64)"*|*"(ARM64)"*)
                _tagged=$(( _tagged + 1 ))
                [[ "$_n" == *"($_box)"* ]] && _mine=$(( _mine + 1 ))
                ;;
            *)
                # an untagged job name says nothing about which box runs it, so it is not used
                # to classify the run either way
                ;;
        esac
    done <<< "$_names"
    (( _tagged > 0 && _mine == 0 ))
}

# _tac_ci_queue_behind [gh] — the runs this box would be waiting behind (the block above).
_tac_ci_queue_behind() {
    local _gh="${1:-${TAC_GH_BIN:-gh}}"
    local _sel _rows="" _running="" _skip=" " _status _id _name _found=0
    # FOUR SPELLINGS OF "WAITING", not one (measured 2026-12-12 21:49 GMT, minutes after
    # v11 landed): this box's own CI run for the push read `pending`, and a `queued`-only
    # filter named only the Secret Scan run beside it — so the count that decides `[c]` was
    # short by the run that mattered.  `gh run list --json status` reports queued, pending,
    # requested and waiting for runs no runner has started; all four are counted, and a
    # status this box has not seen is left out (the settle's takeover arm is the backstop).
    _sel='.[] | select(.status=="queued" or .status=="pending" or .status=="requested" or .status=="waiting")'
    _sel="$_sel"' | "\(.status)|\(.databaseId)|\(.workflowName)"'
    if _running="$(_tac_ci_runs_running_jobs "$_gh")"
    then
        _skip="$(printf '%s\n' "$_running" | cut -d'|' -f1 | tr '\n' ' ')"
        _skip=" $_skip "
    fi
    _rows="$(_tac_ci_gh "$_gh" run list --limit 20 --json databaseId,workflowName,status \
        --jq "$_sel" 2>/dev/null)" || _rows="" # swallow-ok: gh offline reads as none known
    [[ -n "$_rows" ]] || return 1
    while IFS='|' read -r _status _id _name
    do
        [[ -n "$_id" ]] || continue
        [[ "$_skip" == *" $_id "* ]] && continue
        # A run queued for the OTHER box holds no runner here and cannot contend with a row.
        if _tac_ci_run_named_other_box "$_gh" "$_id"; then
            continue
        fi
        printf '%s|%s|%s\n' "$_id" "${_name:-unknown workflow}" "$_status"
        _found=1
    done <<< "$_rows"
    (( _found == 0 )) && return 1
    return 0
}

# _tac_ci_busy_runner_detail — the LOCAL evidence for an in-flight CI job, one line each:
# the busy runner unit, or the unit-less listener pid with its _diag directory, the Worker
# log, and the run id that log carries.  Printed only when gh named no run, so a refusal
# still ends with something the operator can act on.
_tac_ci_busy_runner_detail() {
    local _scope _r _pid _dir _log _rid _wk="" _found=0
    while IFS='|' read -r _scope _r
    do
        [[ -n "$_r" ]] || continue
        # swallow-ok: an inactive unit has no job to be in flight
        _tac_cleanroom_runner_ctl "$_scope" is-active --quiet "$_r" 2>/dev/null || continue
        _tac_cleanroom_runner_busy "$_r" "$_scope" || continue
        printf 'runner unit %s (%s scope) is executing a job\n' "$_r" "$_scope"
        _found=1
    done < <(_tac_cleanroom_runner_units)
    while IFS='|' read -r _pid _dir
    do
        [[ -n "$_pid" ]] || continue
        _tac_cleanroom_runner_busy_dir "$_dir" || continue
        printf 'runner pid %s (%s) is executing a job\n' "$_pid" "$_dir"
        # swallow-ok: a missing log only shortens this diagnostic line
        _log="$(ls -t "$_dir"/_diag/Worker_*-utc.log 2>/dev/null | head -1)" || _log=""
        if [[ -n "$_log" ]]; then printf '    worker log: %s\n' "$_log"; fi
        # The log's "Job message" carries {"k": "run_id", "v": "<id>"} — the run id gh
        # failed to list, read from the runner's own record.
        # swallow-ok: an unparsable log simply leaves the run id out of this line
        _rid="$(awk '/"k": "run_id"/{getline; gsub(/[^0-9]/, "", $0); print; exit}' "$_log" 2>/dev/null)" || _rid=""
        if [[ -n "$_rid" ]]; then printf '    run id: %s  (stop: gh run cancel %s)\n' "$_rid" "$_rid"; fi
        _found=1
    done < <(_tac_cleanroom_runner_pids)
    if (( _found == 0 ))
    then
        # The predicate's pgrep arm can see a worker whose _diag write has just stopped.
        # swallow-ok: pgrep exit 1 means no worker runs, which the fallback line then says
        _wk="$(pgrep -af '[R]unner\.Worker' 2>/dev/null)" || _wk=""
        if [[ -n "$_wk" ]]
        then
            printf 'live worker: %s\n' "$_wk"
        else
            printf 'no runner process right now — the two-minute Worker-log window may only just have closed\n'
        fi
    fi
}

# The run ids _tac_ci_cancel_in_flight cancelled on this call (v11).  Declared at the top
# level so a sourcing caller under `set -u` reads an empty array before the first cancel.
_TAC_CI_CANCELLED_RUNS=()

_TAC_CI_RUNNER_DIRS_STOPPED=()

# _tac_ci_cancel_local — cancel this box's in-flight CI job without gh:
# stop the busy runner unit, or TERM a unit-less listener and its worker.
# Every stop is journalled (ci-runner-guard recovery) and recorded for
# clean-room restore, so the runner comes back after the measurement.
# Returns 0 when at least one busy runner was stopped.
_tac_ci_cancel_local() {
    if ! _tac_cleanroom_stops_allowed; then
        _tac_cleanroom_warn \
            "=== local CI cancel refused: stops are not allowed in this context"
        return 1
    fi
    local _scope _r _pid _dir _child _stopped=0
    while IFS='|' read -r _scope _r; do
        [[ -n "$_r" ]] || continue
        # swallow-ok: an inactive unit has no job to cancel
        _tac_cleanroom_runner_ctl "$_scope" is-active --quiet "$_r" 2>/dev/null || continue
        _tac_cleanroom_runner_busy "$_r" "$_scope" || continue
        _tac_cleanroom_msg "clean-room: runner-hold-request $_r pid=$$ ts=$(date +%s)"
        # swallow-ok: a failed stop is warned on the else branch below
        if _tac_cleanroom_runner_ctl "$_scope" stop "$_r" >/dev/null 2>&1; then
            _TAC_CLEANROOM_RUNNERS_STOPPED+=("$_scope|$_r")
            _stopped=$(( _stopped + 1 ))
            _tac_cleanroom_msg \
                "=== CI cancelled locally on your choice: stopped runner unit $_r" \
                "($_scope scope; it restarts at clean-room restore)"
        else
            _tac_cleanroom_warn "=== FAILED to stop busy runner unit $_r locally"
        fi
    done < <(_tac_cleanroom_runner_units)
    while IFS='|' read -r _pid _dir; do
        [[ "${_pid:-}" =~ ^[0-9]+$ ]] || continue
        _tac_cleanroom_runner_busy_dir "$_dir" || continue
        # Unit-less runner: TERM the worker(s) first, then the listener,
        # so the job dies with its supervisor rather than orphaning.
        # swallow-ok: pgrep exit 1 means no worker children; listener TERM still applies
        for _child in $(pgrep -P "$_pid" 2>/dev/null); do
            # swallow-ok: a worker that already exited is the state sought
            kill -TERM "$_child" 2>/dev/null || true
        done
        # swallow-ok: a listener that already exited is the state sought
        if kill -TERM "$_pid" 2>/dev/null; then
            _TAC_CI_RUNNER_DIRS_STOPPED+=("$_dir")
            _stopped=$(( _stopped + 1 ))
            _tac_cleanroom_msg \
                "=== CI cancelled locally on your choice: stopped runner pid $_pid" \
                "($_dir; it relaunches at clean-room restore)"
        fi
    done < <(_tac_cleanroom_runner_pids)
    (( _stopped > 0 ))
}

# _tac_ci_relaunch_stopped_dirs — bring back unit-less runners the local
# cancel stopped. Called from clean-room restore; clears the record.
_tac_ci_relaunch_stopped_dirs() {
    local _rdir _py=""
    _py="${TAC_PYTHON:-}"
    # swallow-ok: fall back to setsid when python3 is absent from PATH
    [[ -n "$_py" && -x "$_py" ]] || _py="$(command -v python3 2>/dev/null || true)"
    for _rdir in "${_TAC_CI_RUNNER_DIRS_STOPPED[@]:-}"; do
        [[ -n "$_rdir" ]] || continue
        # swallow-ok: pgrep rc 1 means no listener is running yet for this dir
        if pgrep -f "^${_rdir}/bin/Runner\\.Listener" >/dev/null 2>&1; then
            _tac_cleanroom_msg "clean-room: runner already active for $_rdir — skipping duplicate relaunch"
            continue
        fi
        if [[ -x "$_rdir/run.sh" ]]; then
            if [[ -n "$_py" ]]; then
                env -u OC_PURGE_SELF_AGENT "$_py" -c '
import os, signal, subprocess, sys
def _reset():
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    signal.signal(signal.SIGQUIT, signal.SIG_DFL)
with open(os.devnull, "r+b") as dn:
    subprocess.Popen(
        [sys.argv[1]],
        stdin=dn, stdout=dn, stderr=dn,
        start_new_session=True,
        preexec_fn=_reset,
    )
' "$_rdir/run.sh"
            else
                ( env -u OC_PURGE_SELF_AGENT setsid "$_rdir/run.sh" >/dev/null 2>&1 </dev/null & )
            fi
            _tac_cleanroom_msg "clean-room: relaunched unit-less runner $_rdir"
        else
            _tac_cleanroom_warn \
                "clean-room: FAILED to relaunch runner $_rdir - start $_rdir/run.sh by hand"
        fi
    done
    _TAC_CI_RUNNER_DIRS_STOPPED=()
}

# _tac_ci_cancel_in_flight — cancel the CI runs in flight on this repo/box, and say which.
#
# Only ever reached from _tac_ci_gate's explicit "c" choice: cancelling a peer's job is a
# visible act and is never taken automatically.  The CANDIDATE SET is every recent run with
# a job in_progress — not `--status in_progress`, which misses a run GitHub still calls
# `queued` while its job executes here (see _tac_ci_runs_running_jobs).
_tac_ci_cancel_in_flight() {
    local _gh="${TAC_GH_BIN:-gh}"
    local _ids="" _id="" _name="" _job="" _runner="" _cancelled=0
    # The ids that WERE cancelled, so the settle below can tell "the job we just cancelled is
    # still winding down" from "a different run took the runner" (v11).
    _TAC_CI_CANCELLED_RUNS=()
    if ! command -v "$_gh" >/dev/null 2>&1
    then
        _tac_cleanroom_warn \
            "=== $_gh is not on PATH — cancelling this box's CI job locally instead"
        _tac_ci_cancel_local && return 0
        _tac_cleanroom_warn \
            "=== local cancel stopped no busy runner — REFUSING rather than measuring beside it"
        return 1
    fi
    _ids="$(_tac_ci_runs_running_jobs "$_gh")" || _ids=""
    if [[ -z "$_ids" ]]
    then
        # gh unauthenticated/offline names no run (measured 2026-12-22 on
        # the ASUS: 'You are not logged into any GitHub hosts'). The [c]
        # arm was offered, so it must work: cancel locally, and only
        # refuse when no busy runner could be stopped either.
        _tac_cleanroom_warn \
            "=== gh named no run (unauthenticated or offline?) — cancelling locally"
        _tac_ci_cancel_local && return 0
        _tac_cleanroom_warn \
            "=== CI reads in flight on this box but gh named no run — REFUSING; cancel it by hand."
        local _detail=""
        while IFS= read -r _detail
        do
            [[ -n "$_detail" ]] && _tac_cleanroom_warn "    $_detail"
        done < <(_tac_ci_busy_runner_detail)
        _tac_cleanroom_warn \
            "    list it:   gh run list --limit 20 --json databaseId,workflowName,status" \
            "    stop it:   gh run view <run-id> --json jobs ; gh run cancel <run-id>"
        return 1
    fi
    while IFS='|' read -r _id _name _job _runner
    do
        [[ -n "$_id" ]] || continue
        if _tac_ci_run_on_other_box "$_gh" "$_id"; then
            _tac_cleanroom_msg "=== CI run $_id ($_name) belongs to another box — skipping cancel"
            continue
        fi
        # swallow-ok: a failed cancel is warned on the else branch below
        if _tac_ci_gh "$_gh" run cancel "$_id" >/dev/null 2>&1
        then
            _tac_cleanroom_msg \
                "=== CI cancelled on your choice: run $_id ($_name) — job '${_job}' was in_progress on ${_runner}"
            _TAC_CI_CANCELLED_RUNS+=("$_id")
            _cancelled=$(( _cancelled + 1 ))
        else
            _tac_cleanroom_warn \
                "=== FAILED to cancel CI run $_id ($_name) — cancel it by hand: gh run cancel $_id"
        fi
    done <<< "$_ids"
    (( _cancelled > 0 )) && return 0
    _tac_cleanroom_warn \
        "=== gh cancelled nothing on this box — cancelling locally instead"
    _tac_ci_cancel_local && return 0
    _tac_cleanroom_warn \
        "=== CI reads in flight on this box but no matching run was cancelled — REFUSING;" \
        "the run(s) holding it were named above; stop one with: gh run cancel <run-id>"
    return 1
}

# _tac_ci_queue_lines <backlog> — one "queued: run <id> (<workflow>, <status>)" warning per
# waiting run.  Split out so the gate can name the queue in three places (the no-terminal
# refusal, the prompt, and the refused cancel) without repeating the read loop.
_tac_ci_queue_lines() {
    local _qid="" _qwf="" _qst=""
    while IFS='|' read -r _qid _qwf _qst
    do
        [[ -n "$_qid" ]] || continue
        _tac_cleanroom_warn "      queued: run $_qid ($_qwf, ${_qst:-queued})"
    done <<< "$1"
}

# _tac_ci_cancel_settle — after a cancel landed, wait out the runner's OWN busy window, but
# stop the moment ANOTHER run takes the runner and name it.
#
# WHY THIS REPLACES A BLIND 180 s DRAIN (v11, 2026-12-12).  Wayne's `model autotune 1` spent
# 180 s here and ended with "CI is STILL in flight after the cancel — REFUSING", never
# saying that run 49027286739 had taken the runner at 21:19:43.  Two different situations
# were collapsed into one timeout:
#   * a DIFFERENT run is executing here — no waiting can help, so this returns 2 at once and
#     names the run, its job and its runner;
#   * the job WE cancelled has finished but its Worker log is younger than two minutes
#     (_tac_cleanroom_runner_busy_dir), which is the window the clean-room hold reads one
#     line later.  Refusing blind here would be dishonest, so it is waited out and SAID.
# The bound is the window plus slack: TAC_CI_CANCEL_WAIT_SECONDS (150 s default).
#
# Returns 0 clear, 1 still busy when the bound ran out, 2 a different run took the runner.
_tac_ci_cancel_settle() {
    local _gh="${TAC_GH_BIN:-gh}"
    local _max="${TAC_CI_CANCEL_WAIT_SECONDS:-240}" _poll="${TAC_CI_CANCEL_POLL_SECONDS:-10}"
    local _waited=0 _step=0 _ids="" _id="" _name="" _job="" _runner=""
    local _ours=" ${_TAC_CI_CANCELLED_RUNS[*]:-} "
    [[ "$_max" =~ ^[0-9]+$ ]] || _max=150
    [[ "$_poll" =~ ^[0-9]+$ ]] || _poll=10
    (( _poll > 0 )) || _poll=10
    _tac_cleanroom_msg \
        "=== cancel landed; waiting up to ${_max}s (poll ${_poll}s) for the runner to fall idle" \
        "— a cancelled job's Worker log keeps the local census busy for 2 min, and that window" \
        "is waited out rather than refused blind"
    while _tac_cleanroom_runners_in_flight
    do
        if _ids="$(_tac_ci_runs_running_jobs "$_gh")"
        then
            while IFS='|' read -r _id _name _job _runner
            do
                [[ -n "$_id" ]] || continue
                [[ "$_ours" == *" $_id "* ]] && continue
                _tac_cleanroom_warn \
                    "=== a DIFFERENT run took the runner: run $_id ($_name) — job '${_job}' is" \
                    "in_progress on ${_runner}.  The cancel freed the runner for THAT run, not for" \
                    "you; nothing was measured."
                return 2   # 2 = a different run took the runner; nothing was measured
            done <<< "$_ids"
        fi
        if (( _waited >= _max ))
        then
            _tac_cleanroom_warn \
                "=== CI is STILL in flight ${_waited}s after the cancel — REFUSING; nothing was measured"
            return 1
        fi
        _step=$_poll
        (( _step > _max - _waited )) && _step=$(( _max - _waited ))
        sleep "$_step"
        _waited=$(( _waited + _step ))
    done
    _tac_cleanroom_msg "=== CI runner idle ${_waited}s after the cancel — proceeding"
    return 0
}

# _tac_ci_wait_idle — poll the ONE in-flight predicate until CI clears, or give up.
# Returns 0 cleared, 1 still busy when the budget ran out (nothing was measured).
_tac_ci_wait_idle() {
    local _max="${TAC_CI_WAIT_SECONDS:-600}" _poll="${TAC_CI_POLL_SECONDS:-30}"
    local _waited=0 _step=0
    [[ "$_max" =~ ^[0-9]+$ ]] || _max=300
    [[ "$_poll" =~ ^[0-9]+$ ]] || _poll=15
    (( _poll > 0 )) || _poll=15
    _tac_cleanroom_msg "=== waiting up to ${_max}s for CI to finish (poll ${_poll}s)"
    local _detail="" _wait_run_id=""
    while IFS= read -r _detail
    do
        [[ -n "$_detail" ]] || continue
        _tac_cleanroom_msg "    $_detail"
        if [[ -z "$_wait_run_id" && "$_detail" =~ run[[:space:]]id:[[:space:]]*([0-9]+) ]]
        then
            _wait_run_id="${BASH_REMATCH[1]}"
        fi
    done < <(_tac_ci_busy_runner_detail)
    while _tac_cleanroom_runners_in_flight
    do
        if (( _waited >= _max ))
        then
            _tac_cleanroom_warn \
                "=== CI is STILL in flight after ${_waited}s — REFUSING; nothing was measured." \
                "Re-run when CI is idle, or set TAC_CI_WAIT_SECONDS=<seconds> for a" \
                "deliberately longer wait (the default bound is 600s)."
            return 1
        fi
        _step=$_poll
        (( _step > _max - _waited )) && _step=$(( _max - _waited ))
        sleep "$_step"
        _waited=$(( _waited + _step ))
        # Heartbeat: a wait with no output reads as a hang (2026-12-23: the
        # operator could not tell gate-wait from measurement for 111 min).
        if (( _waited > 0 && _waited % 60 == 0 && _waited < _max ))
        then
            local _run_note="${_wait_run_id:+ (run ${_wait_run_id})}"
            _tac_cleanroom_msg \
                "=== still waiting for CI: ${_waited}s elapsed, $(( _max - _waited ))s of bound left${_run_note}"
        fi
    done
    _tac_cleanroom_msg "=== CI runner idle after ${_waited}s — proceeding"
    return 0
}

# _tac_ci_gate_ask <backlog> <queued-count> — ask the operator which arm to take.
#
# Prints the answer (c/w/r, possibly empty) on STDOUT and nothing else, so the caller captures
# it; every message goes to stderr or /dev/tty.  Returns 7 when there is no terminal to ask on.
# Split out of _tac_ci_gate in v11: the queue banner and the WAIT default pushed the gate past
# the 100-code-line counter (§18.3 10.4), and the prompt is the part with no decision in it.
_tac_ci_gate_ask() {
    local _backlog="$1" _qcount="$2"
    local _prompt_tty="${TAC_CI_PROMPT_FD:-/dev/tty}"
    local _prompt_timeout="${TAC_CI_PROMPT_TIMEOUT:-60}"
    local _choice="" _read_rc=0
    # setsid background lanes inherit a tty stdin but lose the controlling
    # terminal: -t lies, opening /dev/tty tells the truth (2026-12-18).
    if [[ -z "${TAC_CI_PROMPT_FD:-}" ]] \
        && { [[ ! -t 0 && ! -t 2 ]] || ! ( exec 9<>/dev/tty ) 2>/dev/null; } # swallow-ok: no controlling terminal is the refusal answer
    then
        _tac_cleanroom_warn \
            "=== CI is IN FLIGHT on this box — REFUSING.  A bench or a sweep beside a CI" \
            "job is CONTENDED (measured 8-15x) and its rows cannot certify; nothing was" \
            "measured.  Re-run when CI is idle, or answer with TAC_CI_GATE_CHOICE=c|w."
        if (( _qcount > 0 ))
        then
            _tac_cleanroom_warn \
                "    ${_qcount} run(s) are QUEUED behind it: cancelling the running job does" \
                "not clear the box — GitHub starts the next one on the freed runner."
            _tac_ci_queue_lines "$_backlog"
        fi
        _tac_cleanroom_warn \
            "    name it:  gh run list --limit 20 --json databaseId,workflowName,status" \
            "    stop it:  gh run view <run-id> --json jobs ; gh run cancel <run-id>"
        return 7   # 7 = no terminal to ask on; nothing was measured
    fi
    [[ "$_prompt_timeout" =~ ^[0-9]+$ ]] || _prompt_timeout=60
    _tac_cleanroom_warn "=== CI is IN FLIGHT on this box.  A row taken beside it is CONTENDED (8-15x)."
    if (( _qcount > 0 ))
    then
        _tac_cleanroom_warn \
            "    ${_qcount} more run(s) are QUEUED: cancelling the running job does NOT clear" \
            "the box — GitHub hands the freed runner to the next queued run."
        _tac_ci_queue_lines "$_backlog"
        _tac_cleanroom_warn \
            "    [c] REFUSED while runs are queued — a cancel would be undone by the next one"
        _tac_cleanroom_warn \
            "    [w] wait up to ${TAC_CI_WAIT_SECONDS:-600}s for CI to fall idle," \
            "polling every ${TAC_CI_POLL_SECONDS:-30}s (DEFAULT)"
        _tac_cleanroom_warn "    [r] refuse — nothing measured, nothing changed"
    else
        _tac_cleanroom_warn "    [c] cancel the running CI job(s) and continue"
        _tac_cleanroom_warn \
            "    [w] wait up to ${TAC_CI_WAIT_SECONDS:-600}s for CI to finish," \
            "polling every ${TAC_CI_POLL_SECONDS:-30}s"
        _tac_cleanroom_warn "    [r] refuse — nothing measured, nothing changed (DEFAULT)"
    fi
    if [[ "$_prompt_tty" == "/dev/tty" ]]; then
        printf '    choice: ' > /dev/tty
    else
        printf '    choice: ' >&2
    fi
    if [[ -r "$_prompt_tty" ]]; then
        IFS= read -t "$_prompt_timeout" -r _choice < "$_prompt_tty" || _read_rc=$?
    else
        _read_rc=1
        _choice=""
    fi
    if (( _read_rc != 0 )) && [[ -z "$_choice" ]]; then
        if (( _qcount > 0 ))
        then
            # (d) Wayne, 2026-12-12: "w as the default".  A timeout with runs queued asks for
            # the wait, because a cancel could not clear the box — and a wait never measures
            # beside CI, so the default is safe as well as wanted.
            _tac_cleanroom_warn \
                "=== CI gate prompt timed out after ${_prompt_timeout}s — defaulting to WAIT" \
                "(runs are queued, so cancelling could not clear the box)"
            _choice="w"
        else
            _tac_cleanroom_warn \
                "=== CI gate prompt timed out after ${_prompt_timeout}s — defaulting to REFUSE (rc=7)"
        fi
    fi
    printf '%s' "$_choice"
}


# _tac_ci_drain_cancelled — 0 when the local census cleared during the drain,
# 1 when GitHub still has work (or cannot say) or the bound ran out.
_tac_ci_drain_cancelled() {
    local _gh="${TAC_GH_BIN:-gh}" _max="${TAC_CI_DRAIN_WAIT_S:-120}"
    local _poll="${TAC_CI_DRAIN_POLL_S:-5}" _waited=0 _active=""
    [[ "$_max" =~ ^[0-9]+$ ]] || _max=120
    [[ "$_poll" =~ ^[0-9]+$ ]] && (( _poll > 0 )) || _poll=5
    command -v "$_gh" >/dev/null 2>&1 || return 1
    _active="$(_tac_ci_gh "$_gh" run list --limit 20 --json status \
        --jq '[.[] | select(.status=="queued" or .status=="in_progress")] | length' \
        2>/dev/null)" || _active="" # swallow-ok: gh failure reads empty; drain does not apply
    [[ "$_active" == "0" ]] || return 1
    _tac_cleanroom_msg \
        "=== GitHub shows no queued/running run but the local runner is still busy" \
        "— a cancelled job draining; waiting up to ${_max}s for it to clear"
    while _tac_cleanroom_runners_in_flight
    do
        (( _waited >= _max )) && return 1
        sleep "$_poll"
        _waited=$(( _waited + _poll ))
    done
    _tac_cleanroom_msg "=== CI runner idle after ${_waited}s drain — proceeding"
    return 0
}

# _tac_ci_gate — the card must be OURS before a bench or a sweep: refuse, cancel, or wait.
#
# Wayne, 2026-12-10: "keep refuse-by-default ... give the option to either cancel the ci and
# run the bench/autotune or wait for the ci to finish first.  I never want bench or autotune
# to run whilst something like ci is running."  So there is NO arm that measures anyway.
# The pre-flight this replaces waited 300 s, then WARNED that rows would be "stamped
# INDICATIVE" and returned 0, while the clean-room refused one line later for the same
# runner (measured 18:18-18:24, `model autotune 3`) — a promise the run never kept.
#
# Returns 0 when the card is ours (CI idle, cancelled on request, or a wait that cleared);
# 7 to refuse: no controlling terminal, the answer "r", a spent wait, a cancel that could not
# clear the box, or — with runs QUEUED behind the running job — the answer "c", because the
# next queued run takes the runner (v11).
# The [w] bound defaults to 600s (v25); TAC_CI_WAIT_SECONDS names a longer one.
# The choice is ASKED, never taken — cancelling someone's job is theirs to say.  The DEFAULT
# when the prompt times out is "r", and "w" when runs are queued (v11), which never measures
# beside CI either way.  TAC_CI_GATE_CHOICE=c|w|r answers without a terminal (scripted use
# and the suite).
_tac_ci_gate() {
    # A HERMETIC RUN IS NOT A MEASUREMENT (2026-12-11).  `scripts/11g-llm-bench.sh` v5
    # already honours TAC_BENCH_HERMETIC=1, but this gate did not, so the suite's declared
    # seam was inert on the wrapper path: tests/test_bench_autotune_safety.py sets it,
    # autotune-rows.sh still asked the machine, and on the CI runner the answer can only
    # be "in flight" (the job itself is the CI) — the run refused rc=7 and the case failed
    # on the runner alone.  A hermetic run touches no card, so there is nothing to contend
    # with; skipping the gate here cannot let a real measurement through, because a
    # hermetic invocation never produces one.
    # TAC_TEST_HERMETIC is the UMBRELLA (2026-12-12): one declaration a suite can make
    # instead of learning each probe's own variable.  TAC_BENCH_HERMETIC stays for the
    # bench/autotune callers that predate it.
    if [[ "${TAC_TEST_HERMETIC:-0}" == "1" || "${TAC_BENCH_HERMETIC:-0}" == "1" ]]
    then
        return 0
    fi
    _tac_cleanroom_runners_in_flight || return 0
    _tac_ci_drain_cancelled && return 0
    # THE QUEUE BEHIND THE RUNNING JOB (v11, 2026-12-12).  Asked once, before the prompt, so
    # the banner can make `[w]` the default and `[c]` the arm that is refused.  Measured that
    # day: cancelling the one running job handed the runner to a run queued three minutes
    # earlier, and the 180 s drain that followed watched the WRONG job while reporting only
    # a timeout.  A count of 0 leaves every existing behaviour exactly as it was.
    local _gh="${TAC_GH_BIN:-gh}" _backlog="" _qcount=0
    if command -v "$_gh" >/dev/null 2>&1
    then
        # swallow-ok: gh offline leaves queue unknown (0), withholding [w]/[c] but never base refusal
        _backlog="$(_tac_ci_queue_behind "$_gh")" || _backlog=""
    fi
    if [[ -n "$_backlog" ]]
    then
        _qcount="$(printf '%s\n' "$_backlog" | wc -l)"
        _qcount="${_qcount//[[:space:]]/}"
    fi
    local _choice="${TAC_CI_GATE_CHOICE:-}"
    if [[ -z "$_choice" ]]
    then
        # 7 = the prompt refused: no terminal to ask on (it printed the reason)
        _choice="$(_tac_ci_gate_ask "$_backlog" "$_qcount")" || return 7
    fi
    # A TERMINAL CAN DELIVER CONTROL SEQUENCES AROUND THE KEYSTROKE (measured 2026-12-11:
    # the prompt read "^[[28~c" and the intended 'c' fell through to REFUSE).  Strip CSI
    # sequences, whitespace and control characters; anything that is not then exactly one
    # of c/w/r still refuses, so a stripped standby default never becomes an answer.
    local _csi=$'\e\[[0-9;?]*[a-zA-Z~]'
    while [[ "$_choice" =~ $_csi ]]
    do
        _choice="${_choice/"${BASH_REMATCH[0]}"/}"
    done
    _choice="${_choice//[[:space:]]/}"
    _choice="${_choice//[[:cntrl:]]/}"
    case "$_choice" in
        c|C)
            # (c) A QUEUED RUN UNDOES THE CANCEL (v11, 2026-12-12).  Refused here rather than
            # discovered after a drain: the measurement would have to wait for the whole queue
            # anyway, which is what `[w]` is for, and it says nothing was measured.
            if (( _qcount > 0 ))
            then
                _tac_cleanroom_warn \
                    "=== REFUSING the cancel: ${_qcount} run(s) are QUEUED for this repo, so" \
                    "cancelling the running job only hands the runner to the next one."
                _tac_ci_queue_lines "$_backlog"
                _tac_cleanroom_warn \
                    "    (measured 2026-12-12 21:16-21:19 GMT: run 49019242359 was cancelled and" \
                    "run 49027286739 — created at 21:16:23, before the cancel — took the runner)"
                _tac_cleanroom_warn \
                    "    [w] waits for CI to fall idle.  To clear a queued box by hand, cancel" \
                    "the QUEUED runs first (gh run cancel <id>), then the running one."
                return 7   # 7 = a cancel cannot clear the box; nothing was measured
            fi
            _tac_ci_cancel_in_flight || return 7   # 7 = the cancel failed; refuse
            _tac_cleanroom_runners_in_flight || return 0
            # (a) The settle NAMES a run that took the runner and returns at once; it does not
            # drain blind, and it says why it is waiting when the cancelled job's own Worker
            # log keeps the local census busy.  `|| _rc=` rather than a bare call: a caller
            # under `set -e` must reach the refusal below, not die inside it.
            local _settle_rc=0
            _tac_ci_cancel_settle || _settle_rc=$?
            (( _settle_rc == 0 )) && return 0
            # The settle named the reason (a takeover run, or the bound spent) and said nothing
            # was measured; one verdict line here would only repeat it.
            return 7   # 7 = CI still in flight after the cancel; nothing was measured
            ;;
        w|W)
            _tac_ci_wait_idle || return 7   # 7 = the wait ran out; refuse
            return 0
            ;;
        *)
            _tac_cleanroom_warn \
                "=== REFUSING — CI is in flight and the choice was '${_choice:-no answer}'." \
                "Nothing was measured and nothing was changed." \
                "  name it:  gh run list --limit 5 ; gh run view <run-id> --json jobs" \
                "  stop it:  gh run cancel <run-id>"
            return 7   # 7 = the operator refused, or gave no answer
            ;;
    esac
}

# end of file
