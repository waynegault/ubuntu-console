#!/usr/bin/env bats
# ==============================================================================
# Unit Tests — bench-spec-ab.sh argument resolution (BENCH-SPEC-AB-001)
# ==============================================================================
# bench-spec-ab.sh measures a lane's OWN argv twice, once with a speculative flag and
# once without.  Two properties decide whether that measurement means anything, and
# both are testable with no card and no systemd:
#
#   1. The argv comes from the UNIT (so the bench measures what the lane runs).  The
#      seam is BENCH_SPEC_AB_UNIT_TEXT, a file read instead of `systemctl --user cat`.
#   2. The BASELINE ARM CARRIES NO SPEC FLAG.  This is not hypothetical: the first
#      --print-plan run on 2026-11-18 printed --spec-type on BOTH arms, because the
#      lane's own drop-in had just enabled it.  Both arms would have been the same
#      experiment, and the run would have "measured" a zero difference.  A planner
#      that cannot separate its arms is the whole defect class this suite exists for.
#
# The refusal case points LLAMA_WATCHDOG_CUDA_SUSPEND_FILE at a temp file so a held
# marker cannot suspend the box's real CUDA lane for the length of a test run.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
SCRIPT="$REPO_ROOT/bin/bench-spec-ab.sh"
TMPDIR_BATS="$(mktemp -d)"

# A unit whose ExecStart already carries the flag, exactly as 61-ngram-mod.conf made
# this box's lane look — plus a %h that must be expanded and a port that must move.
FAKE_UNIT="$TMPDIR_BATS/fake.service"
cat > "$FAKE_UNIT" <<'UNIT'
[Service]
ExecStart=%h/.local/bin/llama-cuda-server -m /models/x.gguf --port 18087 --host 127.0.0.1 --ctx-size 131072 --batch-size 2048 --parallel 4 --spec-type ngram-mod
UNIT

setup() {
    export BENCH_SPEC_AB_UNIT_TEXT="$FAKE_UNIT"
    export LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$TMPDIR_BATS/suspend.marker"
}

teardown() {
    rm -rf "$TMPDIR_BATS"
}

# plan <arm> — the printed arm's argv, with the log path dropped so the assertion is
# about flags and the window, not about a timestamped filename.
plan() {
    local _line
    _line="$(bash "$SCRIPT" --print-plan --set agentic 2>/dev/null | grep "^$1:" | sed 's/^[a-z]*: *//')"
    printf '%s\n' "${_line%% --log-file*}"
}

@test "the argv is read from the unit, with %h expanded and the port moved" {
    run plan baseline
    [ "$status" -eq 0 ]
    # The window the lane actually serves comes through unchanged...
    [[ "$output" == *"--ctx-size 131072"* ]]
    [[ "$output" == *"--batch-size 2048"* ]]
    [[ "$output" == *"--parallel 4"* ]]
    # ...%h is expanded, and the bench port is NOT the lane's own (a bind on 18087
    # would collide with the unit the EXIT trap restarts).
    [[ "$output" == *"$HOME/.local/bin/llama-cuda-server"* ]]
    [[ "$output" == *"--port 18090"* ]]
    [[ "$output" != *"--port 18087"* ]]
}

@test "the baseline arm strips the unit's own spec flag; the spec arm carries exactly one" {
    run plan baseline
    [ "$status" -eq 0 ]
    [[ "$output" != *"--spec-type"* ]]

    run plan spec
    [ "$status" -eq 0 ]
    [[ "$output" == *"--spec-type ngram-mod"* ]]
    # Exactly one: a second copy would mean the strip missed the unit's token.
    local _count
    _count="$(grep -o -- '--spec-type' <<< "$output" | wc -l | tr -d ' ')"
    [ "$_count" -eq 1 ]
}

@test "a held suspend marker refuses the run instead of measuring" {
    printf '%s\n' "$$" > "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE"
    # The refusal must not queue behind the heavy-job lock: the job holding
    # the marker may itself be waiting on CI, and this suite wedged CI for
    # the full 900s bound twice (2026-12-24) doing exactly that.
    local lock="$BATS_TEST_TMPDIR/heavy.lock"
    ( flock -x 9; sleep 10 ) 9>"$lock" &
    local holder=$!
    sleep 0.2
    run env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$lock" timeout 5 bash "$SCRIPT" --set agentic --reps 1
    kill "$holder" 2>/dev/null || true
    wait "$holder" 2>/dev/null || true
    rm -f "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE"
    [ "$status" -eq 1 ]
    [[ "$output" == *"REFUSING"* ]]
}

@test "--help and --print-plan succeed immediately even when heavy-job lock is held (F11)" {
    local lock="$BATS_TEST_TMPDIR/heavy.lock"
    (
        flock -x 9
        sleep 10
    ) 9>"$lock" &
    local holder=$!
    sleep 0.2

    run env -u HEAVY_JOB_HELD TAC_HEAVY_JOB_LOCK="$lock" timeout 3 bash "$SCRIPT" --help
    [ "$status" -eq 0 ]

    run env -u HEAVY_JOB_HELD TAC_HEAVY_JOB_LOCK="$lock" timeout 3 bash "$SCRIPT" --print-plan --set agentic
    local rc=$status
    kill "$holder" 2>/dev/null || true
    wait "$holder" 2>/dev/null || true

    [ "$rc" -eq 0 ]
    [[ "$output" == *"baseline:"* ]]
}

@test "failed measurement arm exits non-zero (not masked by tee) and SIGTERM runs restore (F11)" {
    local sb="$BATS_TEST_TMPDIR/sb-ab"
    mkdir -p "$sb/bin" "$sb/scripts" "$sb/state" "$sb/logs"
    cp "$REPO_ROOT/bin/bench-spec-ab.sh" "$sb/bin/bench-spec-ab.sh"
    cp "$REPO_ROOT/bin/_tac-bin-lib.sh" "$sb/bin/_tac-bin-lib.sh"
    cp "$REPO_ROOT/bin/_tac-lib-"*.sh "$sb/bin/"
    cp "$REPO_ROOT/bin/_tac-freeze.sh" "$sb/bin/_tac-freeze.sh"
    cp "$REPO_ROOT/scripts/prompt-sets.sh" "$sb/scripts/prompt-sets.sh"
    local restore_log="$sb/restore.log"
    : > "$restore_log"
    cat > "$sb/scripts/01-constants.sh" <<EOF
export LLM_STATE_DIR="$sb/state"
export LLAMA_CUDA_LANE_UNIT="fake-lane.service"
EOF
    cat >> "$sb/bin/_tac-bin-lib.sh" <<EOF
_tac_gpu_foreign_owner() { return 1; }
_tac_ci_gate() { return 0; }
_tac_cleanroom_enter() { return 0; }
_tac_cleanroom_restore() { printf 'RESTORED\n' >> "$restore_log"; return 0; }
_tac_gpu_wait_baseline() { printf 'reason=ok\n'; return 0; }
EOF

    cat > "$sb/unit-fail.service" <<'UNIT'
[Service]
ExecStart=/bin/false --port 18087
UNIT
    run env HEAVY_JOB_HELD=1 TAC_HARNESS_ORIG_REPO="$sb" REPO="$sb" \
        BENCH_SPEC_AB_UNIT_TEXT="$sb/unit-fail.service" \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$sb/susp.marker" \
        bash "$sb/bin/bench-spec-ab.sh" --set agentic --reps 1
    [ "$status" -ne 0 ]
    [ ! -e "$sb/susp.marker" ]
    grep -q '^RESTORED$' "$restore_log"

    : > "$restore_log"
    cat > "$sb/unit-sleep.service" <<'UNIT'
[Service]
ExecStart=/bin/sleep 20 --port 18087
UNIT
    HEAVY_JOB_HELD=1 TAC_HARNESS_ORIG_REPO="$sb" REPO="$sb" \
        BENCH_SPEC_AB_UNIT_TEXT="$sb/unit-sleep.service" \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$sb/susp.marker" \
        bash "$sb/bin/bench-spec-ab.sh" --set agentic --reps 1 >/dev/null 2>&1 &
    local pid=$!
    sleep 1
    kill -TERM "$pid" 2>/dev/null || true
    wait "$pid" || true
    [ ! -e "$sb/susp.marker" ]
    grep -q '^RESTORED$' "$restore_log"
}
