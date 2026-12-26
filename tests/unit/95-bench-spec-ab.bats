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
    # CAPTURE THROUGH A FILE, not bats' `run` (measured 2026-12-24).  `run` reads the
    # command's stdout through a pipe, so any grandchild that outlives the bounded child
    # and inherited stdout keeps that pipe open and `run` blocks until it exits — proven
    # on a two-case probe: `run bash -c '( sleep 6 ) & echo hi'` took 6 s, the same
    # command with file capture took 0 s.  This file hit run-bats-bounded's 900 s bound
    # at THIS case (cases 1-2 logged at 14:56:48, silence until 15:11:47), and the bound
    # below turns any remaining hang into a failing case rather than a wedged file.
    local out="$BATS_TEST_TMPDIR/c3.out" rc=0
    env -u HEAVY_JOB_HELD HEAVY_JOB_LOCK="$lock" timeout 30 bash "$SCRIPT" --set agentic --reps 1 \
        >"$out" 2>&1 || rc=$?
    kill "$holder" 2>/dev/null || true
    wait "$holder" 2>/dev/null || true
    rm -f "$LLAMA_WATCHDOG_CUDA_SUSPEND_FILE"
    printf '%s\n' "$(cat "$out")" >&2
    [ "$rc" -eq 1 ]
    grep -q 'REFUSING' "$out"
}

@test "--help and --print-plan succeed immediately even when heavy-job lock is held (F11)" {
    local lock="$BATS_TEST_TMPDIR/heavy.lock"
    (
        flock -x 9
        sleep 10
    ) 9>"$lock" &
    local holder=$!
    sleep 0.2

    # Same file capture, for the same pipe reason as the case above.
    local help_out="$BATS_TEST_TMPDIR/help.out" plan_out="$BATS_TEST_TMPDIR/plan.out"
    local rc_help=0 rc_plan=0
    env -u HEAVY_JOB_HELD TAC_HEAVY_JOB_LOCK="$lock" timeout 30 bash "$SCRIPT" --help \
        >"$help_out" 2>&1 || rc_help=$?
    env -u HEAVY_JOB_HELD TAC_HEAVY_JOB_LOCK="$lock" timeout 30 bash "$SCRIPT" --print-plan --set agentic \
        >"$plan_out" 2>&1 || rc_plan=$?
    kill "$holder" 2>/dev/null || true
    wait "$holder" 2>/dev/null || true

    printf '%s\n' "$(cat "$help_out")" >&2
    printf '%s\n' "$(cat "$plan_out")" >&2
    [ "$rc_help" -eq 0 ]
    [ "$rc_plan" -eq 0 ]
    grep -q 'baseline:' "$plan_out"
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
    # BOUNDED (2026-12-24).  This arm waits for health before the stub unit dies, so on
    # a loaded CI runner it can burn the script's own 300 s budget; the two refusal cases
    # above have always had a `timeout`, this one did not.  A hang is also NOT a pass:
    # status 124 is the timeout's own, and the run must fail on its own merits.
    run env HEAVY_JOB_HELD=1 TAC_HARNESS_ORIG_REPO="$sb" REPO="$sb" \
        BENCH_SPEC_AB_UNIT_TEXT="$sb/unit-fail.service" \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$sb/susp.marker" \
        timeout 120 bash "$sb/bin/bench-spec-ab.sh" --set agentic --reps 1
    [ "$status" -ne 0 ]
    [ "$status" -ne 124 ]
    [ ! -e "$sb/susp.marker" ]
    grep -q '^RESTORED$' "$restore_log"

    : > "$restore_log"
    cat > "$sb/unit-sleep.service" <<'UNIT'
[Service]
ExecStart=/bin/sleep 20 --port 18087
UNIT
    # BOUNDED, and this is the one that wedged CI: run-bats-bounded kills a FILE at
    # 900 s, and an unbounded background run plus an unbounded `wait` meant a stuck
    # restore took the whole suite down with 0 failed (measured 2026-12-24, run
    # 51605288978: "0 failed, 1 wedged").  SIGTERM at 1 s is the test's point; a hang
    # now ends in a visible failure of THIS case instead of a wedged file.
    HEAVY_JOB_HELD=1 TAC_HARNESS_ORIG_REPO="$sb" REPO="$sb" \
        BENCH_SPEC_AB_UNIT_TEXT="$sb/unit-sleep.service" \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$sb/susp.marker" \
        timeout 60 bash "$sb/bin/bench-spec-ab.sh" --set agentic --reps 1 >/dev/null 2>&1 &
    local pid=$!
    sleep 1
    kill -TERM "$pid" 2>/dev/null || true
    wait "$pid" || true
    [ ! -e "$sb/susp.marker" ]
    grep -q '^RESTORED$' "$restore_log"
}

@test "each arm launch charges the CUDA ledger once; ngl=0 and a missing helper do not silently pass" {
    # The arms spawn the lane argv directly, never through 11e, so before
    # v14 two CUDA contexts per run went uncharged.  Sandbox shape mirrors
    # the failed-arm case above; the stub server answers /health and chat
    # completions in the real response shape (timings.*), so BOTH arms run
    # and the ledger must read exactly 2 — one per spawn, no double.
    local sb="$BATS_TEST_TMPDIR/sb-ledger"
    mkdir -p "$sb/bin" "$sb/scripts" "$sb/state" "$sb/logs"
    cp "$REPO_ROOT/bin/bench-spec-ab.sh" "$sb/bin/bench-spec-ab.sh"
    cp "$REPO_ROOT/bin/_tac-bin-lib.sh" "$sb/bin/_tac-bin-lib.sh"
    cp "$REPO_ROOT/bin/_tac-lib-"*.sh "$sb/bin/"
    cp "$REPO_ROOT/bin/_tac-freeze.sh" "$sb/bin/_tac-freeze.sh"
    cp "$REPO_ROOT/scripts/prompt-sets.sh" "$sb/scripts/prompt-sets.sh"
    cat > "$sb/scripts/01-constants.sh" <<EOF
export LLM_STATE_DIR="$sb/state"
export LLAMA_CUDA_LANE_UNIT="fake-lane.service"
EOF
    cat >> "$sb/bin/_tac-bin-lib.sh" <<'EOF'
_tac_gpu_foreign_owner() { return 1; }
_tac_ci_gate() { return 0; }
_tac_cleanroom_enter() { return 0; }
_tac_cleanroom_restore() { return 0; }
_tac_gpu_wait_baseline() { printf 'reason=ok\n'; return 0; }
EOF
    cat > "$sb/stub-server.py" <<'EOF'
#!/usr/bin/env python3
import json, sys
from http.server import BaseHTTPRequestHandler, HTTPServer
port = int(sys.argv[sys.argv.index("--port") + 1])
class H(BaseHTTPRequestHandler):
    def log_message(self, *a): pass
    def do_GET(self):
        self.send_response(200); self.end_headers(); self.wfile.write(b"{}")
    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        body = json.dumps({"choices": [{"message": {"content": "ok"}}],
            "timings": {"predicted_per_second": 42.0, "draft_n": 0,
                        "draft_n_accepted": 0}}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.end_headers(); self.wfile.write(body)
HTTPServer(("127.0.0.1", port), H).serve_forever()
EOF
    chmod +x "$sb/stub-server.py"
    cat > "$sb/unit.service" <<EOF
[Service]
ExecStart=$sb/stub-server.py --port 18087 --n-gpu-layers 999
EOF
    run env HEAVY_JOB_HELD=1 TAC_HARNESS_ORIG_REPO="$sb" REPO="$sb" \
        BENCH_SPEC_AB_UNIT_TEXT="$sb/unit.service" \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$sb/susp.marker" \
        CUDA_CYCLE_FILE="$sb/cycles" \
        bash "$sb/bin/bench-spec-ab.sh" --set physics --reps 1 --port 18191
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
    [ "$(cat "$sb/cycles")" = "2" ]

    # Explicit CPU-only arm: no CUDA context, no charge.
    cat > "$sb/unit-cpu.service" <<'EOF'
[Service]
ExecStart=/bin/false --port 18087 --n-gpu-layers 0
EOF
    run env HEAVY_JOB_HELD=1 TAC_HARNESS_ORIG_REPO="$sb" REPO="$sb" \
        BENCH_SPEC_AB_UNIT_TEXT="$sb/unit-cpu.service" \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$sb/susp.marker" \
        CUDA_CYCLE_FILE="$sb/cycles-cpu" \
        bash "$sb/bin/bench-spec-ab.sh" --set physics --reps 1 --port 18192
    [ "$status" -ne 0 ]
    [ ! -e "$sb/cycles-cpu" ]

    # Helper missing on a GPU arm: warned by name, ledger untouched.
    printf 'unset -f _tac_cuda_cycle_bump\n' >> "$sb/bin/_tac-bin-lib.sh"
    cat > "$sb/unit-gpu.service" <<'EOF'
[Service]
ExecStart=/bin/false --port 18087 --n-gpu-layers 999
EOF
    run env HEAVY_JOB_HELD=1 TAC_HARNESS_ORIG_REPO="$sb" REPO="$sb" \
        BENCH_SPEC_AB_UNIT_TEXT="$sb/unit-gpu.service" \
        LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$sb/susp.marker" \
        CUDA_CYCLE_FILE="$sb/cycles-missing" \
        bash "$sb/bin/bench-spec-ab.sh" --set physics --reps 1 --port 18193
    [ "$status" -ne 0 ]
    [[ "$output" == *"CUDA cycle ledger NOT charged"* ]]
    [ ! -e "$sb/cycles-missing" ]
}
