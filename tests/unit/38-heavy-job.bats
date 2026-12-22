#!/usr/bin/env bats
# ==============================================================================
# Unit — bin/heavy-job: one saturating job at a time, and the WIRING that makes it bite
# ==============================================================================
# WHY (2026-10-01).  Measured 2026-09-29 23:43: load 24.82/22.61/19.61 on a 16-core box,
# the top consumers an investigator `mypy pipeline`, three investigator REPLs, an
# `ubuntu-console kgraph update` and llama-server; agent turns took ~11.5 minutes to
# reach model_call_started.  The Gateway's cgroup weight protects the CONTROL PLANE — it
# does not reduce the load.  bin/heavy-job is the missing coordination: ONE exclusive
# flock, held for the whole run, self-releasing on death (SIGKILL included).
#
# WHAT THIS SUITE IS FOR.  A wrapper nobody routes through blocks nothing, and a case
# that calls the wrapper DIRECTLY proves only that the wrapper works — it cannot see
# whether a saturating job was actually wired up.  That failure already happened in this
# repo: five passing cases called a helper directly while the row was wired into the
# WRONG command, so nothing real ever called it.  The acceptance case below therefore
# runs the REAL wired script, with the lock held by a second heavy-job, and asserts the
# observable Wayne specified:
#
#     "with a second `heavy-job` job running, the wired command prints
#      `heavy-job: waiting for the heavy-job lock...` and does not run concurrently;
#      `heavy-job --status` afterwards reads free."
#
# The expected values come from that criterion, not from this implementation: the wait is
# observed as ELAPSED WALL TIME, which a pass-through cannot fake, and the "did not run
# concurrently" claim is that measurement rather than a log line.
#
# Hermetic: HEAVY_JOB_LOCK points under $BATS_TEST_TMPDIR, so no case touches the real
# /tmp/heavy-job.lock and no case can queue behind — or hold off — a heavy job on this
# box.  HEAVY_JOB_HELD is cleared for every invocation on purpose: this suite may itself
# be run by tools/run-tests.sh, which now HOLDS the box-wide lock and exports that mark,
# and a pass-through would otherwise silently skip the very path under test.
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    HJ="$REPO_ROOT/bin/heavy-job"
    HLOCK="$BATS_TEST_TMPDIR/heavy-job.lock"
    # Power-scheme switching is OFF for the lock cases: they clear
    # HEAVY_JOB_HELD and would otherwise flip the real box's scheme (and
    # pay a powershell.exe AC probe) on every invocation.  The power cases
    # below opt back in explicitly against a stubbed powercfg.
    export TAC_POWER_SCHEME=off
}

# Hold the lock with a real second heavy-job until it is demonstrably held.  Polling
# rather than sleeping a fixed amount: the point of the acceptance case is that the
# wired command meets a HELD lock, so the test must not race the holder's own startup.
_hold_lock() {
    env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" "$HJ" sleep "${1:-3}" &
    _HOLDER_PID=$!
    local _i
    for _i in $(seq 1 60); do
        env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" "$HJ" --status | grep -q BUSY && return 0
        sleep 0.1
    done
    echo "the holder never took the lock — cannot test serialisation" >&2
    return 1
}

# ── 1. The wrapper itself ────────────────────────────────────────────────────

@test "heavy-job: --status reads free when nothing holds the lock" {
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" "$HJ" --status
    [ "$status" -eq 0 ]
    [[ "$output" == "heavy-job: free"* ]]
}

@test "heavy-job: a held lock reads BUSY and names the holder" {
    _hold_lock 3
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" "$HJ" --status
    [[ "$output" == "heavy-job: BUSY"* ]]
    [[ "$output" == *"sleep 3"* ]]
    wait "$_HOLDER_PID"
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" "$HJ" --status
    [[ "$output" == "heavy-job: free"* ]]
}

# The masking bug 1.0.0 shipped: `touch "$LOCK" 2>/dev/null || true` followed by
# `flock -n "$LOCK" -c true` read an UNUSABLE lock path as "somebody holds it", so a real
# failure was reported as contention.  The criterion is that an unusable lock path is an
# ERROR — never a fabricated BUSY, and never a fabricated free.
@test "heavy-job: an unusable lock path is an ERROR, not a false BUSY or free" {
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$BATS_TEST_TMPDIR/no/such/dir/hj.lock" \
        "$HJ" --status
    [ "$status" -eq 5 ]
    [[ "$output" == *"cannot create or read the lock file"* ]]
}

@test "heavy-job: an unusable lock path fails the JOB rather than running it unlocked" {
    # Same failure, the other entry point: a job that cannot take the lock must NOT run
    # as if it had.  The wrapped command here would create a file, so the file's absence
    # is the observable — not the exit status alone.
    local sentinel="$BATS_TEST_TMPDIR/sentinel"
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$BATS_TEST_TMPDIR/no/such/dir/hj.lock" \
        "$HJ" touch "$sentinel"
    [ "$status" -ne 0 ]
    [ ! -e "$sentinel" ]
}

# ── 2. Re-entrancy: the nesting the wired flows actually do ──────────────────
# The autotune batch calls the per-model autotuner; the band re-tune calls the batch.  A
# second flock on a lock our OWN ancestor holds does not re-enter — flock is per open file
# description — it blocks, and the flow deadlocks against itself.  The discriminator is
# the exit status: 2 is the script's own usage exit, whereas a deadlock is killed by the
# timeout (124) instead.

@test "heavy-job: a wired script nested in a heavy session passes through (no self-deadlock)" {
    run timeout 10 env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" bash "$REPO_ROOT/scripts/retune-band-chunk.sh"
    [ "$status" -eq 2 ]
    [[ "$output" == *"usage: "* ]]
}

@test "heavy-job: a second nested heavy-job invocation is a pass-through, not a deadlock" {
    run timeout 10 env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" "$HJ" true
    [ "$status" -eq 0 ]
}

# ── 3. The wiring: every saturating entry point reaches the wrapper ──────────
# The criterion is "at most ONE heavy job runs box-wide", so each saturating entry point
# must route through bin/heavy-job.  This is the deterministic check that the wiring
# EXISTS; the acceptance case below then runs one of these scripts for real, so the suite
# is not limited to grepping source.

@test "heavy-job: every saturating entry point in this repo routes through bin/heavy-job" {
    local f
    for f in scripts/run-autotune-batch.sh \
             scripts/autotune-model.sh \
             scripts/retune-band-chunk.sh \
             scripts/spec-decode-bench.sh \
             tools/run-tests.sh; do
        grep -q 'bin/heavy-job' "$REPO_ROOT/$f" || {
            echo "not serialised through bin/heavy-job: $f"
            return 1
        }
    done
    # The explicit kgraph update — the named ubuntu-console offender in the 2026-09-29
    # measurement — reached from `oc g --reindex` / `oc kgraph`.
    grep -q 'TACTICAL_REPO_ROOT/bin/heavy-job' "$REPO_ROOT/scripts/09f-oc-misc.sh" || {
        echo "oc-kgraph's --reindex is not serialised"
        return 1
    }
}

@test "heavy-job: the kgraph COMMIT path is deliberately NOT wired (nesting would deadlock)" {
    # tools/hooks/post-commit rebuilds the graph on EVERY commit while the commit lock is
    # held.  Taking the box-wide heavy lock there would nest one box-wide lock inside
    # another and deadlock against any lane holding it and waiting to commit — so those
    # hook files must stay clear of it.  This case fails if anyone "completes" the wiring
    # by adding it to the commit path.
    local h
    for h in pre-commit post-commit pre-push post-merge; do
        ! grep -q 'heavy-job' "$REPO_ROOT/tools/hooks/$h" || {
            echo "tools/hooks/$h takes the box-wide heavy lock — that deadlocks commits"
            return 1
        }
    done
}

# ── 4. Acceptance: a REAL wired command waits, and the lock is free after ────

@test "heavy-job: a wired command waits for a running heavy job, then --status reads free" {
    # The wired command is the REAL scripts/retune-band-chunk.sh, not a helper.  A
    # no-argument call reaches its usage exit (2) before it touches the GPU, so the case
    # is cheap and side-effect free while still exercising the shipped prologue.
    _hold_lock 3

    local started ended
    started=$(date +%s)
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        bash "$REPO_ROOT/scripts/retune-band-chunk.sh"
    ended=$(date +%s)

    # (a) it announced the wait ...
    [[ "$output" == *"heavy-job: waiting for the heavy-job lock"* ]]
    # (b) ... and did NOT run concurrently.  A pass-through prints no wait line and
    #     finishes in well under a second, so elapsed wall time is the observable that
    #     separates serialised from not — an assertion nothing but a real wait satisfies.
    [ "$(( ended - started ))" -ge 1 ]
    # (c) the script still ran, once the lock was free: 2 is its own usage exit.
    [ "$status" -eq 2 ]
    [[ "$output" == *"usage: "* ]]

    wait "$_HOLDER_PID"

    # (d) and afterwards the lock is free again — no leaked holder.
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" "$HJ" --status
    [ "$status" -eq 0 ]
    [[ "$output" == "heavy-job: free"* ]]
}

# ── LLAMA-LANE-CONTENTION-001: telling a DEFERRAL from a failure ─────────────

@test "heavy-job: --status exits 0 while BUSY too, so the answer is the TEXT" {
    # Measured 2026-11-08, and the reason the watchdog helper parses the line: a caller that
    # tests only the exit status reads "free" ALWAYS.  Catches a later change that makes the
    # two answers differ in status without telling any caller.
    _hold_lock 3
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" "$HJ" --status
    [ "$status" -eq 0 ]
    [[ "$output" == *"BUSY"* ]]
}

@test "heavy-job: _tac_heavy_job_busy_from reads the status text (pure, no lock)" {
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    run _tac_heavy_job_busy_from "heavy-job: BUSY — pid=1 started=2026-11-04T04:25:51Z cmd=autotune-rows.sh"
    [ "$status" -eq 0 ]
    run _tac_heavy_job_busy_from "heavy-job: free (last holder: pid=9)"
    [ "$status" -eq 1 ]
    # An unreadable answer is NOT busy: a broken helper must not strand a dead lane.
    run _tac_heavy_job_busy_from ""
    [ "$status" -eq 1 ]
}

@test "heavy-job: _tac_heavy_job_busy asks the real lock, and HEAVY_JOB_BIN is the seam" {
    source "$REPO_ROOT/bin/_tac-bin-lib.sh"
    _hold_lock 3
    run env -u HEAVY_JOB_HELD HEAVY_JOB_BIN="$HJ" HEAVY_JOB_LOCK="$HLOCK" \
        bash -c 'source "$1"; _tac_heavy_job_busy' _ "$REPO_ROOT/bin/_tac-bin-lib.sh"
    [ "$status" -eq 0 ]

    local stub="$BATS_TEST_TMPDIR/free-hj"
    printf '#!/usr/bin/env bash\necho "heavy-job: free"\nexit 0\n' > "$stub"
    chmod +x "$stub"
    run env HEAVY_JOB_BIN="$stub" bash -c 'source "$1"; _tac_heavy_job_busy' _ "$REPO_ROOT/bin/_tac-bin-lib.sh"
    [ "$status" -eq 1 ]
}

@test "LLAMA-LANE-CONTENTION-001: recover() defers to a heavy job BEFORE it touches the unit" {
    # The card's fix direction: "the restart policy must defer to a live campaign".  Measured
    # 2026-11-04: two starts and two stops in six minutes under autotune-rows.sh, unit left
    # failed.  This pins the WIRING — a pure predicate nothing calls proves nothing — and the
    # ORDER: the guard must precede the first systemctl call, or it defers after the damage.
    local body flat
    body=$(sed -n '/^recover() {/,/^}/p' "$REPO_ROOT/bin/llama-watchdog.sh")
    flat=$(printf '%s' "$body" | tr '\n' ' ')
    [[ "$body" == *"_tac_heavy_job_busy"* ]]
    # The deferred branch is an explanation, not a failure: it returns 0 and says why.
    [[ "$flat" == *"recover DEFERRED"*"return 0"* ]]
    local guard_line restart_line
    guard_line=$(printf '%s\n' "$body" | grep -n '_tac_heavy_job_busy' | head -1 | cut -d: -f1)
    restart_line=$(printf '%s\n' "$body" | grep -n 'systemctl --user' | head -1 | cut -d: -f1)
    [ -n "$guard_line" ] && [ -n "$restart_line" ]
    [ "$guard_line" -lt "$restart_line" ]
}

# ─────────────────────────────────────────────────────────────────────────────
# LLAMA-LANE-PARK-001 — the two guards that decide "someone else owns the card"
# must share ONE definition, and a held lane must SAY it is held.
# ─────────────────────────────────────────────────────────────────────────────
# Measured 2026-11-15T18:52Z: `heavy-job --status` answered "free (last holder pid=7682
# 16:40:54Z)" while `fuser gpu.lock` showed a LIVE sweep.  recover() tested only
# _tac_heavy_job_busy, so it proceeded to start; the start gate at the `else` arm refused
# on gpu_claim_held; the lane landed inactive with each guard assuming the other owned it.
# The card's own direction was to derive the population from the LOCK rather than from who
# remembers to register, so both guards now ask the same two questions.

@test "LLAMA-LANE-PARK-001: recover() defers on a gpu.lock holder, not only a registered heavy job" {
    # Would catch: the exact 2026-11-15 shape — a lock holder that never registered as a
    # heavy job.  A test that only asserted _tac_heavy_job_busy would pass on the broken
    # code, which is why this asserts the SECOND predicate by name.
    local body
    body=$(sed -n '/^recover() {/,/^}/p' "$REPO_ROOT/bin/llama-watchdog.sh")
    [[ "$body" == *"_tac_heavy_job_busy || gpu_claim_held"* ]]
}

@test "LLAMA-LANE-PARK-001: the deferral predicate is the SAME one the start gate uses" {
    # The defect was two guards disagreeing, so pinning either one alone is not enough:
    # the deferral must name the same predicate the start gate refuses on.  If someone
    # later narrows one side, this fails rather than silently re-opening the gap.
    local recover_body gate_body
    recover_body=$(sed -n '/^recover() {/,/^}/p' "$REPO_ROOT/bin/llama-watchdog.sh")
    # NOTE: the `else` this range used to stop at is the INNER one three lines into the
    # branch, so gate_body could never contain the start-gate predicates it is asserted
    # about and those assertions passed vacuously.  Anchored on the last line of the arm.
    local _s _e
    _s=$(grep -n "GPU free but CUDA unit not active" "$REPO_ROOT/bin/llama-watchdog.sh" | head -1 | cut -d: -f1)
    _e=$(grep -n 'log "GPU free and \$CUDA_UNIT not active' "$REPO_ROOT/bin/llama-watchdog.sh" | head -1 | cut -d: -f1)
    gate_body=$(sed -n "${_s},${_e}p" "$REPO_ROOT/bin/llama-watchdog.sh")
    [[ -n "$gate_body" ]]
    [[ "$recover_body" == *"gpu_claim_held"* ]]
    [[ "$gate_body" == *"gpu_claim_held"* ]]
}

@test "LLAMA-LANE-PARK-001: a held lane ANNOUNCES the hold once per state change" {
    # Would catch: the silence that made the 2026-11-15 park take 26 minutes to find.  The
    # timer was healthy and ticking every five minutes and logged NOTHING on those ticks.
    # parked_announce is the fix; this pins that the held branch calls it, and that the
    # helper is state-change-gated rather than logging every tick.
    local gate_body helper
    # NOTE: the `else` this range used to stop at is the INNER one three lines into the
    # branch, so gate_body could never contain the start-gate predicates it is asserted
    # about and those assertions passed vacuously.  Anchored on the last line of the arm.
    local _s _e
    _s=$(grep -n "GPU free but CUDA unit not active" "$REPO_ROOT/bin/llama-watchdog.sh" | head -1 | cut -d: -f1)
    _e=$(grep -n 'log "GPU free and \$CUDA_UNIT not active' "$REPO_ROOT/bin/llama-watchdog.sh" | head -1 | cut -d: -f1)
    gate_body=$(sed -n "${_s},${_e}p" "$REPO_ROOT/bin/llama-watchdog.sh")
    [[ -n "$gate_body" ]]
    [[ "$gate_body" == *"parked_announce"* ]]
    helper=$(sed -n '/^parked_announce() {/,/^}/p' "$REPO_ROOT/bin/llama-watchdog.sh")
    # The gate: an unchanged reason returns early, so a long hold does not spam the log.
    [[ "$helper" == *'[[ "$prev" == "$reason" ]]'* ]]
    [[ "$helper" == *"return 0"* ]]
}

@test "LLAMA-LANE-PARK-001: parked_announce logs once, then stays quiet, then re-announces a NEW reason" {
    # Behavioural, not textual: run the REAL helper against a sandboxed marker file.
    # Would catch: a helper that logs every tick (noise) or never logs (the original bug).
    #
    # The helpers are EXTRACTED rather than sourced: llama-watchdog.sh runs its dispatch at
    # the bottom of the file, so sourcing it would start supervising lanes from a test.
    local marker helpers out1 out2 out3
    marker="$BATS_TEST_TMPDIR/parked"
    helpers="$BATS_TEST_TMPDIR/parked-helpers.sh"
    {
        # `log` comes from bin/_tac-bin-lib.sh in production; a stub keeps this case about
        # the announce GATE rather than about the logger's formatting.
        echo 'log() { printf "%s\n" "$*"; }'
        sed -n '/^parked_announce() {/,/^}/p' "$REPO_ROOT/bin/llama-watchdog.sh"
        sed -n '/^parked_clear() {/,/^}/p' "$REPO_ROOT/bin/llama-watchdog.sh"
    } > "$helpers"
    # The extraction must have found both functions, or every assertion below is vacuous.
    grep -q '^parked_announce() {' "$helpers"
    grep -q '^parked_clear() {' "$helpers"

    _run_announce() {
        bash -c '
            source "$1"
            TAC_LOG_TO_FILE=0
            CUDA_PARKED_FILE="$2"
            parked_announce "unit-a" "$3"
        ' _ "$helpers" "$marker" "$1"
    }
    out1=$(_run_announce "held by a bench")
    [[ "$out1" == *"PARKED unit-a: held by a bench"* ]]
    out2=$(_run_announce "held by a bench")
    [[ -z "$out2" ]]
    out3=$(_run_announce "held by a gpu.lock holder")
    [[ "$out3" == *"PARKED unit-a: held by a gpu.lock holder"* ]]
}

@test "LLAMA-LANE-PARK-001: parked_clear is silent when nothing was recorded" {
    # An always-on lane calls this every tick; a clear that logged would be the noise the
    # announce gate exists to avoid.
    local marker helpers out
    marker="$BATS_TEST_TMPDIR/parked-clear"
    helpers="$BATS_TEST_TMPDIR/parked-helpers-clear.sh"
    {
        echo 'log() { printf "%s\n" "$*"; }'
        sed -n '/^parked_announce() {/,/^}/p' "$REPO_ROOT/bin/llama-watchdog.sh"
        sed -n '/^parked_clear() {/,/^}/p' "$REPO_ROOT/bin/llama-watchdog.sh"
    } > "$helpers"
    out=$(bash -c '
        source "$1"
        TAC_LOG_TO_FILE=0
        CUDA_PARKED_FILE="$2"
        parked_clear
    ' _ "$helpers" "$marker")
    [[ -z "$out" ]]
    [[ ! -e "$marker" ]]
}

@test "LLAMA-LANE-PARK-001 item 3: an EXPIRED gpustop marker is not the same fact as NO marker" {
    # v34.  gpustop_active answers "no" for two different worlds — we never stopped this lane,
    # and we stopped it but the 1800s window ran out.  Collapsing them charged a stop WE
    # designed to the flap counter, and three of those in an hour hold the tier down.
    # Would catch: the helper being folded back into gpustop_active.
    local helpers out
    helpers="$BATS_TEST_TMPDIR/gpustop-helpers.sh"
    {
        echo 'log() { printf "%s\n" "$*"; }'
        sed -n '/^gpustop_active() {/,/^}/p' "$REPO_ROOT/bin/llama-watchdog.sh"
        sed -n '/^gpustop_stale() {/,/^}/p' "$REPO_ROOT/bin/llama-watchdog.sh"
    } > "$helpers"
    grep -q '^gpustop_stale() {' "$helpers"

    _probe() { # _probe <marker-file> -> "active stale"
        bash -c '
            source "$1"
            CUDA_GPUSTOP_FILE="$2"
            a=0; s=0
            gpustop_active && a=1
            gpustop_stale  && s=1
            printf "%s %s\n" "$a" "$s"
        ' _ "$helpers" "$1"
    }
    local now; now=$(date +%s)

    # absent: neither — we never stopped this lane
    out=$(_probe "$BATS_TEST_TMPDIR/absent")
    [[ "$out" == "0 0" ]]

    # live: active, not stale
    printf '%s\n' "$(( now + 600 ))" > "$BATS_TEST_TMPDIR/live"
    out=$(_probe "$BATS_TEST_TMPDIR/live")
    [[ "$out" == "1 0" ]]

    # expired: STALE but NOT active — the case that used to be indistinguishable from absent
    printf '%s\n' "$(( now - 600 ))" > "$BATS_TEST_TMPDIR/expired"
    out=$(_probe "$BATS_TEST_TMPDIR/expired")
    [[ "$out" == "0 1" ]]

    # garbage: neither.  An unparseable marker is not evidence of anything, so it must not
    # reach the recovery arm (and must not be treated as live either).
    printf 'not-a-number\n' > "$BATS_TEST_TMPDIR/garbage"
    out=$(_probe "$BATS_TEST_TMPDIR/garbage")
    [[ "$out" == "0 0" ]]
}

@test "LLAMA-LANE-PARK-001 item 3: provably_idle requires all four readings, and fails CLOSED on an unknown" {
    # The card's open question.  "No gpu.lock holder" is NOT idle: measured 2026-11-15T18:52Z,
    # no actionable holder, the compute table EMPTY, and 6998 MiB still in use with 1181 MiB
    # free.  Would catch: the arm degrading to "the lock is gone", which is the same
    # substitution that caused the original park with the sign flipped.
    local helpers
    helpers="$BATS_TEST_TMPDIR/idle-helpers.sh"
    {
        echo 'log() { printf "%s\n" "$*"; }'
        echo '_tac_heavy_job_busy() { return "${STUB_BUSY:-1}"; }'
        echo 'gpu_claim_held() { return "${STUB_LOCK:-1}"; }'
        echo 'gpu_busy() { return "${STUB_PROBE_BUSY:-1}"; }'
        echo 'nvidia-smi() { printf "%s\n" "${STUB_POWER:-2.14}"; }'
        sed -n '/^provably_idle() {/,/^}/p' "$REPO_ROOT/bin/llama-watchdog.sh"
    } > "$helpers"
    grep -q '^provably_idle() {' "$helpers"

    _idle() { # _idle -> 0 idle, 1 not idle
        bash -c 'source "$1"; GPU_BUSY_PROBE_ERROR=${STUB_PROBE_ERR:-0}; IDLE_POWER_W=10; provably_idle' _ "$helpers"
    }

    # all four agree -> idle
    out=$(STUB_POWER=2.14 _idle && echo idle || echo held)
    [[ "$out" == "idle" ]]

    # a heavy job -> held
    out=$(STUB_BUSY=0 STUB_POWER=2.14 _idle && echo idle || echo held)
    [[ "$out" == "held" ]]

    # a live gpu.lock holder -> held (this is the 2026-11-15 holder that was never a CUDA user)
    out=$(STUB_LOCK=0 STUB_POWER=2.14 _idle && echo idle || echo held)
    [[ "$out" == "held" ]]

    # the probe says BUSY -> held
    out=$(STUB_PROBE_BUSY=0 STUB_POWER=2.14 _idle && echo idle || echo held)
    [[ "$out" == "held" ]]

    # the probe ERRORED: free verdict, but "unknown" is not "idle" -> held (FAIL CLOSED)
    out=$(STUB_PROBE_ERR=1 STUB_POWER=2.14 _idle && echo idle || echo held)
    [[ "$out" == "held" ]]

    # the card is drawing power -> held
    out=$(STUB_POWER=48.0 _idle && echo idle || echo held)
    [[ "$out" == "held" ]]

    # no power reading at all -> held (an unreadable figure proves nothing)
    out=$(STUB_POWER="[N/A]" _idle && echo idle || echo held)
    [[ "$out" == "held" ]]
}

@test "LLAMA-LANE-PARK-001 item 3: the free-tick gate consults the expired marker BEFORE the death arm" {
    # Order matters and is the whole fix: if the unexpected-death arm is reached first, the
    # stop is charged as a flap and provably_idle is never asked.  This pins the branch order
    # in the source, because no unit-level stub can observe the ordering safely.
    local gate_body start_line end_line
    start_line=$(grep -n "GPU free but CUDA unit not active" "$REPO_ROOT/bin/llama-watchdog.sh" | head -1 | cut -d: -f1)
    end_line=$(grep -n 'log "GPU free and \$CUDA_UNIT not active' "$REPO_ROOT/bin/llama-watchdog.sh" | head -1 | cut -d: -f1)
    [[ -n "$start_line" && -n "$end_line" ]]
    (( start_line < end_line ))
    gate_body=$(sed -n "${start_line},${end_line}p" "$REPO_ROOT/bin/llama-watchdog.sh")
    # The range must actually CONTAIN the arm, or every assertion below is vacuous — the
    # failure mode this suite exists to catch, found in this very test on first run: the
    # original sed range stopped at the first inner `else`, three lines in.
    [[ "$gate_body" == *"elif gpustop_stale && provably_idle; then"* ]]
    # the recovery arm must sit above the hold arms and the flap charge
    local stale_line hold_line count_line
    stale_line=$(printf '%s\n' "$gate_body" | grep -n "gpustop_stale && provably_idle" | head -1 | cut -d: -f1)
    hold_line=$(printf '%s\n' "$gate_body" | grep -n "flap_hold_active" | head -1 | cut -d: -f1)
    count_line=$(printf '%s\n' "$gate_body" | grep -n 'flap_record "\$FLAP_CUDA"' | head -1 | cut -d: -f1)
    [[ -n "$stale_line" && -n "$hold_line" && -n "$count_line" ]]
    (( stale_line < hold_line ))
    (( stale_line < count_line ))
}

# ── Lock classes: serving is not measurement (2026-12-19) ───────────────────
# `model use 5` was refused 25+ min behind a CI pytest (batch) holder, and a
# serving lane held the one lock for its lifetime, starving measurements.
# Classes: batch = main lock only, serve = serve lock only, measure = both.

# Hold one class lock with a real heavy-job until demonstrably held.
_hold_class() {
    env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" "$HJ" --class "$1" sleep 5 &
    _HOLDER_PID=$!
    local _i
    for _i in $(seq 1 60); do
        env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" "$HJ" --class "$1" --status \
            | grep -q BUSY && return 0
        sleep 0.1
    done
    echo "the $1 holder never took its lock" >&2
    return 1
}

@test "heavy-job classes: serve runs beside a batch holder (CI does not starve model use)" {
    _hold_class batch
    run timeout 5 env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class serve --timeout 2 echo served
    [ "$status" -eq 0 ]
    [[ "$output" == *"served"* ]]
    kill "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: holder may have exited; cleanup only
    wait "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: reaping a killed holder
}

@test "heavy-job classes: measure is refused beside a serve holder, holder named" {
    _hold_class serve
    run timeout 5 env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class measure --timeout 1 echo measured
    [ "$status" -eq 3 ]
    [[ "$output" == *"class=serve"* ]]
    [[ "$output" != *"measured"* ]]
    kill "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: holder may have exited; cleanup only
    wait "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: reaping a killed holder
}

@test "heavy-job classes: batch runs beside serve, and measure excludes batch" {
    _hold_class serve
    run timeout 5 env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class batch --timeout 2 echo batched
    [ "$status" -eq 0 ]
    [[ "$output" == *"batched"* ]]
    kill "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: holder may have exited; cleanup only
    wait "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: reaping a killed holder
    _hold_class batch
    run timeout 5 env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class measure --timeout 1 echo measured
    [ "$status" -eq 3 ]
    [[ "$output" == *"class=batch"* ]]
    kill "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: holder may have exited; cleanup only
    wait "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: reaping a killed holder
}

@test "heavy-job classes: an unknown class is a usage error, never a silent default" {
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" "$HJ" --class bogus true
    [ "$status" -eq 2 ]
    [[ "$output" == *"unknown class bogus"* ]]
}

@test "heavy-job classes: measure inside serve is a policy refusal (exit 4), not busy (3)" {
    # Busy is retryable; measure-inside-serve can never succeed inside that
    # session, so callers must be able to tell them apart by status alone.
    run env HEAVY_JOB_HELD=serve HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class measure echo measured
    [ "$status" -eq 4 ]
    [[ "$output" == *"refusing measure inside a serve session"* ]]
    [[ "$output" != *"measured"* ]]
}

@test "heavy-job classes: --status semantics — plain is main-only, explicit measure aggregates" {
    _hold_class serve
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" "$HJ" --status
    [ "$status" -eq 0 ]
    [[ "$output" == "heavy-job: free"* ]]
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" "$HJ" --class serve --status
    [[ "$output" == "heavy-job: BUSY"* ]]
    [[ "$output" == *"class=serve"* ]]
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" "$HJ" --class measure --status
    [[ "$output" == "heavy-job: BUSY"* ]]
    [[ "$output" == *"main free"* ]]
    [[ "$output" == *"serve busy"* ]]
    kill "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: holder may have exited; cleanup only
    wait "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: reaping a killed holder
}

@test "heavy-job classes: measure queued behind serve does not starve batch (serve-first)" {
    # Serve-first order: the queued measure holds nothing batch needs, so a
    # batch job runs beside the queue instead of waiting out the serve hold.
    _hold_class serve
    env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class measure sleep 1 &
    local _measure_pid=$!
    sleep 0.5
    run timeout 5 env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class batch --timeout 2 echo batched
    [ "$status" -eq 0 ]
    [[ "$output" == *"batched"* ]]
    kill "$_measure_pid" 2>/dev/null || true # swallow-ok: queued measure may have run; cleanup only
    wait "$_measure_pid" 2>/dev/null || true # swallow-ok: reaping the queued measure
    kill "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: holder may have exited; cleanup only
    wait "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: reaping a killed holder
}

@test "heavy-job classes: completing the pair exports HEAVY_JOB_HELD=measure" {
    # Batch ancestor + serve here (or the reverse) holds both locks between
    # them, which IS measure; the mark must say so or a descendant measure
    # queues on — or is refused by — a lock its own family holds.
    run timeout 5 env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class batch "$HJ" --class serve printenv HEAVY_JOB_HELD
    [ "$status" -eq 0 ]
    [ "$output" = "measure" ]
    run timeout 5 env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class serve "$HJ" --class batch printenv HEAVY_JOB_HELD
    [ "$status" -eq 0 ]
    [ "$output" = "measure" ]
}

@test "heavy-job classes: measurement entries route through --class measure, not a legacy pass-through" {
    # The legacy `[[ -z HEAVY_JOB_HELD ]]` guard passed a measurement through
    # inside ANY session — inside batch it measured beside serving, inside
    # serve beside the lane.  Every measurement entry must instead let
    # heavy-job decide (take the missing lock, or refuse exit 4).
    local f
    for f in scripts/autotune-model.sh \
             bin/autotune-rows.sh \
             bin/bench-rows.sh \
             bin/bench-spec-ab.sh \
             scripts/spec-decode-bench.sh \
             scripts/run-autotune-batch.sh \
             scripts/retune-band-chunk.sh; do
        grep -q 'bin/heavy-job" --class measure' "$REPO_ROOT/$f" || {
            echo "measurement entry not routed through --class measure: $f"
            return 1
        }
        ! grep -qF 'if [[ -z "${HEAVY_JOB_HELD:-}" ]]; then' "$REPO_ROOT/$f" || {
            echo "legacy any-session pass-through still present: $f"
            return 1
        }
    done
}

@test "heavy-job: --timeout 0 tries once on a free lock (llm-build default), never refuses by arithmetic" {
    # llm-build's lock_wait defaults to 0.  The deadline code computed
    # remaining=0 and exited busy BEFORE flock, so configure refused on a
    # free box with empty lock files while --status read free (2026-12-20).
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --timeout 0 echo ran
    [ "$status" -eq 0 ]
    [[ "$output" == *"ran"* ]]
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class measure --status
    [[ "$output" == "heavy-job: free"* ]]
}

@test "heavy-job: --timeout 0 beside a live holder still refuses exit 3 and names it" {
    _hold_class serve
    run timeout 5 env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --timeout 0 echo ran
    [ "$status" -eq 3 ]
    [[ "$output" == *"holder was class=serve"* ]]
    [[ "$output" != *"ran"* ]]
    kill "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: holder may have exited; cleanup only
    wait "$_HOLDER_PID" 2>/dev/null || true # swallow-ok: reaping a killed holder
}

@test "heavy-job: a dead holder record is stale, never the current holder" {
    local dead_pid
    dead_pid="$(bash -c 'echo $$')"
    printf 'class=measure pid=%s started=2026-12-19T23:48:31+00:00 cmd=bench-spec-ab.sh\n' \
        "$dead_pid" > "$HLOCK"
    printf 'class=measure pid=%s started=2026-12-19T23:48:31+00:00 cmd=bench-spec-ab.sh\n' \
        "$dead_pid" > "$HLOCK.serve"
    # Free locks with a dead record: status free, and the job runs.
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class measure --status
    [[ "$output" == "heavy-job: free"* ]]
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --timeout 0 echo ran
    [ "$status" -eq 0 ]
    [[ "$output" == *"ran"* ]]
    # Busy lock whose record names a dead pid: named stale, not holder.
    printf 'class=measure pid=%s started=2026-12-19T23:48:31+00:00 cmd=bench-spec-ab.sh\n' \
        "$dead_pid" > "$HLOCK.serve"
    flock "$HLOCK.serve" sleep 5 &
    local flock_pid=$!
    # Poll until the flock is demonstrably held, as _hold_lock does, so the
    # probe never races the holder's startup.  The status 0 seen here was a
    # BUSY lock read as acquired: remaining was -1 when the clock rolled
    # between DEADLINE and now (bin/heavy-job 1.3.2; fixed in 1.3.3) —
    # measured on main CI 2026-12-21 runs 50872990849 and 50907168936.
    local _i
    for _i in $(seq 1 60); do
        flock -n "$HLOCK.serve" true 2>/dev/null || break
        sleep 0.1
    done
    flock -n "$HLOCK.serve" true 2>/dev/null && return 1
    run timeout 5 env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --timeout 0 echo ran
    [ "$status" -eq 3 ]
    [[ "$output" == *"stale holder record (pid $dead_pid not running)"* ]]
    [[ "$output" != *"holder was class=measure"* ]]
    # Wait the holder out rather than killing flock: its sleep child
    # inherits the lock fd and would hold it past a kill.
    wait "$flock_pid" 2>/dev/null || true # swallow-ok: reaping the flock holder
}

@test "heavy-job: a background grandchild cannot hold the locks past the wrapper" {
    # Measured ASUS 2026-12-22: exec "$@" handed the lock fds to the
    # command; a background child inherited them and held both locks
    # after the wrapper exited, so the Basalt lane refused on a BUSY
    # serve lock naming dead pid 932228.  The wrapper now holds the
    # locks itself and the command child closes them.
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class measure bash -c 'sleep 5 & echo started'
    [ "$status" -eq 0 ]
    [[ "$output" == *"started"* ]]
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class measure --status
    [[ "$output" == "heavy-job: free"* ]]
    run timeout 5 env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        "$HJ" --class serve --timeout 0 echo serve-ran
    [ "$status" -eq 0 ]
    [[ "$output" == *"serve-ran"* ]]
}

# ── Power scheme: AlwaysOn-LLM for finite jobs, previous restored ───────────
# Wayne, 2026-12-22: switch into AlwaysOn-LLM for investigator / autotune /
# bench runs and back out afterwards, after Modern Standby clamped the GPU
# during a Glimmer autotune.  The seam is this wrapper (measure/batch) plus
# the hand-rolled measure lock in scripts/11g-llm-bench.sh; serve does not
# switch, because a long-lived lane would pin the scheme and block every
# overlapping finite job's restore.  The stub powercfg below carries FAKE
# GUIDs and a decoy AlwaysOn-LLM-Extra scheme listed first, so a pass proves
# name discovery from `powercfg /list` — a hardcoded real GUID, or a
# substring name match, would switch to the wrong scheme and fail here.

_POWER_PREV="bbbbbbbb-1111-2222-3333-444444444444"
_POWER_TARGET="aaaaaaaa-1111-2222-3333-444444444444"
_POWER_DECOY="cccccccc-1111-2222-3333-444444444444"

# Build stub powercfg.exe/powershell.exe and export the seams the helper
# reads.  The active scheme lives in $ACTIVE_FILE so a wrapped command can
# observe it mid-job; every /setactive is logged to $ACTIVE_FILE.log.
_make_power_stub() {
    ACTIVE_FILE="$BATS_TEST_TMPDIR/power-active"
    POWER_STATE="$BATS_TEST_TMPDIR/power-state"
    printf '%s\n' "$_POWER_PREV" > "$ACTIVE_FILE"
    cat > "$BATS_TEST_TMPDIR/powercfg.exe" <<'STUB'
#!/usr/bin/env bash
case "$1" in
    /list)
        printf 'Existing Power Schemes (* Active)\n'
        printf 'Power Scheme GUID: cccccccc-1111-2222-3333-444444444444  (AlwaysOn-LLM-Extra)\n'
        printf 'Power Scheme GUID: bbbbbbbb-1111-2222-3333-444444444444  (Performance)\n'
        printf 'Power Scheme GUID: aaaaaaaa-1111-2222-3333-444444444444  (AlwaysOn-LLM)\n'
        ;;
    /getactivescheme)
        printf 'Power Scheme GUID: %s  (Stub)\n' "$(cat "$ACTIVE_FILE")"
        ;;
    /setactive)
        printf '%s\n' "$2" > "$ACTIVE_FILE"
        printf 'setactive %s\n' "$2" >> "$ACTIVE_FILE.log"
        ;;
    *) echo "stub powercfg: unknown $*" >&2; exit 1 ;;
esac
STUB
    cat > "$BATS_TEST_TMPDIR/powershell.exe" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "${STUB_AC:-ac}"
STUB
    chmod +x "$BATS_TEST_TMPDIR/powercfg.exe" "$BATS_TEST_TMPDIR/powershell.exe"
    export ACTIVE_FILE
}

# Run heavy-job with the stubbed power seams opted back in.
_power_run() {
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        TAC_POWER_SCHEME=on \
        TAC_POWERCFG="$BATS_TEST_TMPDIR/powercfg.exe" \
        TAC_POWERSHELL="$BATS_TEST_TMPDIR/powershell.exe" \
        TAC_POWER_SCHEME_STATE="$POWER_STATE" \
        "$@"
}

@test "power-scheme: measure switches to AlwaysOn-LLM by name and restores the previous scheme" {
    _make_power_stub
    _power_run "$HJ" --class measure bash -c 'echo child-stderr >&2; cat "$ACTIVE_FILE"'
    [ "$status" -eq 0 ]
    # The child's stderr survives: an early cut opened the state lock with
    # `exec {fd}>>file 2>/dev/null`, which redirects the WRAPPER's stderr
    # to /dev/null for good and silenced every wrapped command.
    [[ "$output" == *"child-stderr"* ]]
    [[ "$output" == *"AlwaysOn-LLM active for this job"* ]]
    # During the job the target was active (discovered by name: the stub's
    # GUIDs are fake and the decoy scheme is listed first).
    [[ "$output" == *"$_POWER_TARGET"* ]]
    [[ "$output" != *"$_POWER_DECOY"* ]]
    # After it, the RECORDED previous scheme is back — never a hardcoded one.
    [ "$(cat "$ACTIVE_FILE")" = "$_POWER_PREV" ]
    [ ! -e "$POWER_STATE" ]
    grep -q "setactive $_POWER_TARGET" "$ACTIVE_FILE.log"
    grep -q "setactive $_POWER_PREV" "$ACTIVE_FILE.log"
}

@test "power-scheme: nested measure inside batch does not restore early (refcount)" {
    _make_power_stub
    # Inner measure takes the serve lock and a second power reference; its
    # exit must not restore while the batch ancestor still holds.  Both
    # observations (inside inner, inside outer after inner) read target.
    _power_run "$HJ" --class batch bash -c \
        '"$1" --class measure cat "$ACTIVE_FILE"; cat "$ACTIVE_FILE"' _ "$HJ"
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | grep -c "^$_POWER_TARGET\$")" -eq 2 ]
    [ "$(cat "$ACTIVE_FILE")" = "$_POWER_PREV" ]
    [ ! -e "$POWER_STATE" ]
}

@test "power-scheme: concurrent holders — first release does not restore, last does" {
    _make_power_stub
    export TAC_POWER_SCHEME=on
    export TAC_POWERCFG="$BATS_TEST_TMPDIR/powercfg.exe"
    export TAC_POWERSHELL="$BATS_TEST_TMPDIR/powershell.exe"
    export TAC_POWER_SCHEME_STATE="$POWER_STATE"
    bash -c 'source "$1"; _tac_power_scheme_acquire; sleep 3; _tac_power_scheme_release' \
        _ "$REPO_ROOT/bin/_tac-power-scheme.sh" &
    local _bg=$!
    local _i
    for _i in $(seq 1 60); do
        [[ "$(cat "$ACTIVE_FILE")" == "$_POWER_TARGET" ]] && break
        sleep 0.1
    done
    [ "$(cat "$ACTIVE_FILE")" = "$_POWER_TARGET" ]
    # A second holder acquires and releases while the first still holds.
    run bash -c 'source "$1"; _tac_power_scheme_acquire; _tac_power_scheme_release' \
        _ "$REPO_ROOT/bin/_tac-power-scheme.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"still held by 1 other"* ]]
    [ "$(cat "$ACTIVE_FILE")" = "$_POWER_TARGET" ]
    wait "$_bg"
    [ "$(cat "$ACTIVE_FILE")" = "$_POWER_PREV" ]
    [ ! -e "$POWER_STATE" ]
}

@test "power-scheme: absent powercfg fails open with a warning, job still runs" {
    _make_power_stub
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        TAC_POWER_SCHEME=on TAC_POWERCFG=/nonexistent/powercfg.exe \
        TAC_POWER_SCHEME_STATE="$POWER_STATE" \
        "$HJ" --class measure echo ran-anyway
    [ "$status" -eq 0 ]
    [[ "$output" == *"ran-anyway"* ]]
    [[ "$output" == *"powercfg.exe unavailable"* ]]
    [ "$(cat "$ACTIVE_FILE")" = "$_POWER_PREV" ]
}

@test "power-scheme: on battery the switch is skipped with a warning, job still runs" {
    _make_power_stub
    export STUB_AC=battery
    _power_run "$HJ" --class measure cat "$ACTIVE_FILE"
    [ "$status" -eq 0 ]
    [[ "$output" == *"on battery"* ]]
    [[ "$output" == *"$_POWER_PREV"* ]]
    [ "$(cat "$ACTIVE_FILE")" = "$_POWER_PREV" ]
    [ ! -e "$POWER_STATE" ]
}

@test "power-scheme: SIGTERM to the wrapper still restores the previous scheme" {
    _make_power_stub
    env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        TAC_POWER_SCHEME=on \
        TAC_POWERCFG="$BATS_TEST_TMPDIR/powercfg.exe" \
        TAC_POWERSHELL="$BATS_TEST_TMPDIR/powershell.exe" \
        TAC_POWER_SCHEME_STATE="$POWER_STATE" \
        "$HJ" --class measure sleep 30 &
    local _wrapper=$!
    local _i
    for _i in $(seq 1 60); do
        [[ "$(cat "$ACTIVE_FILE")" == "$_POWER_TARGET" ]] && break
        sleep 0.1
    done
    [ "$(cat "$ACTIVE_FILE")" = "$_POWER_TARGET" ]
    kill -TERM "$_wrapper"
    local _rc=0
    wait "$_wrapper" || _rc=$?
    # The forwarded TERM kills the sleep (143); the wrapper reports it and
    # the restore has still run.
    [ "$_rc" -eq 143 ]
    [ "$(cat "$ACTIVE_FILE")" = "$_POWER_PREV" ]
    [ ! -e "$POWER_STATE" ]
}

@test "power-scheme: serve does not switch (a lane must not pin the scheme)" {
    _make_power_stub
    _power_run "$HJ" --class serve cat "$ACTIVE_FILE"
    [ "$status" -eq 0 ]
    [[ "$output" == *"$_POWER_PREV"* ]]
    [[ "$output" != *"$_POWER_TARGET"* ]]
    [ ! -e "$POWER_STATE" ]
}

@test "power-scheme: TAC_POWER_SCHEME=off opts out even with powercfg present" {
    _make_power_stub
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        TAC_POWER_SCHEME=off \
        TAC_POWERCFG="$BATS_TEST_TMPDIR/powercfg.exe" \
        TAC_POWERSHELL="$BATS_TEST_TMPDIR/powershell.exe" \
        TAC_POWER_SCHEME_STATE="$POWER_STATE" \
        "$HJ" --class measure cat "$ACTIVE_FILE"
    [ "$status" -eq 0 ]
    [[ "$output" == *"$_POWER_PREV"* ]]
    [ "$(cat "$ACTIVE_FILE")" = "$_POWER_PREV" ]
    [ ! -e "$POWER_STATE" ]
}

@test "power-scheme: already on AlwaysOn-LLM is left exactly as found" {
    _make_power_stub
    printf '%s\n' "$_POWER_TARGET" > "$ACTIVE_FILE"
    _power_run "$HJ" --class batch cat "$ACTIVE_FILE"
    [ "$status" -eq 0 ]
    [[ "$output" == *"$_POWER_TARGET"* ]]
    [ "$(cat "$ACTIVE_FILE")" = "$_POWER_TARGET" ]
    [ ! -e "$POWER_STATE" ]
}

@test "power-scheme: a leaked switch from a dead holder is healed on the next job" {
    _make_power_stub
    # The SIGKILL shape: target still active, state names a dead holder and
    # the scheme Wayne had before the leak.  The next job must restore THAT
    # scheme on exit, not record the target as its own previous and leave
    # the box on AlwaysOn-LLM for ever.
    printf '%s\n' "$_POWER_TARGET" > "$ACTIVE_FILE"
    local _dead
    _dead="$(bash -c 'echo $$')"
    {
        printf 'previous=%s\n' "$_POWER_PREV"
        printf 'target=%s\n' "$_POWER_TARGET"
        printf 'holder=%s 1\n' "$_dead"
    } > "$POWER_STATE"
    _power_run "$HJ" --class measure cat "$ACTIVE_FILE"
    [ "$status" -eq 0 ]
    [[ "$output" == *"recovering a leaked switch"* ]]
    [ "$(cat "$ACTIVE_FILE")" = "$_POWER_PREV" ]
    [ ! -e "$POWER_STATE" ]
}

@test "power-scheme: TAC_POWER_SCHEME_GUID overrides name discovery" {
    _make_power_stub
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$HLOCK" \
        TAC_POWER_SCHEME=on TAC_POWER_SCHEME_GUID="$_POWER_DECOY" \
        TAC_POWERCFG="$BATS_TEST_TMPDIR/powercfg.exe" \
        TAC_POWERSHELL="$BATS_TEST_TMPDIR/powershell.exe" \
        TAC_POWER_SCHEME_STATE="$POWER_STATE" \
        "$HJ" --class measure cat "$ACTIVE_FILE"
    [ "$status" -eq 0 ]
    [[ "$output" == *"$_POWER_DECOY"* ]]
    [ "$(cat "$ACTIVE_FILE")" = "$_POWER_PREV" ]
}

@test "power-scheme: the 11g bench lock takes and releases the same hold" {
    # 11g is the one measure entry that does not exec bin/heavy-job; if its
    # hand-rolled lock stops taking the power hold, `model bench` becomes
    # the one bench Modern Standby can still clamp.  Behaviour of the hold
    # itself is proven above; this pins the wiring at both ends.
    grep -q '__bench_power_acquire' "$REPO_ROOT/scripts/11g-llm-bench.sh"
    grep -q '_tac_power_scheme_acquire' "$REPO_ROOT/scripts/11g-llm-bench.sh"
    grep -q '_tac_power_scheme_release' "$REPO_ROOT/scripts/11g-llm-bench.sh"
    grep -q '_tac-power-scheme.sh' "$REPO_ROOT/bin/heavy-job"
}
