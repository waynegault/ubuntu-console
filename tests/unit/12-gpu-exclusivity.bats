#!/usr/bin/env bats
# ==============================================================================
# Unit Tests — GPU exclusivity bridge (BENCH-GPU-EXCLUSIVITY-001)
# ==============================================================================
# The investigator pipeline holds a cross-process GPU flock for the whole
# duration of a local-model run (investigator pipeline/gpu/_lock.py). Nothing on
# the console side honoured it, so its two CUDA-reap paths could destroy another
# agent's run:
#
#   1. scripts/11d-llm-gpu.sh::__llm_kill_cuda_llama_servers (the autotune/bench drain)
#   2. bin/llama-gpu-clear.sh (the CUDA lane's ExecStartPre — evictor #1 in the
#      investigator's own list)
#
# Both now probe the same lock. The path expression is duplicated on purpose:
# the clear script is an ExecStartPre and must not depend on the console's
# module tree, which is why it stands alone at all. The drift tests below pin
# the two copies together so they cannot diverge.
#
# The regression these tests exist for: `flock -n` ALSO fails on a MISSING path,
# so a probe without an existence gate reads "cannot open the file" as "held by
# another owner" — and then refuses every run on a box that never took the lock.
#
# NOTE: these tests probe the guard FUNCTIONS, extracted verbatim from each
# file. They deliberately never execute bin/llama-gpu-clear.sh itself: its reap
# path matches real host llama-server builds by /proc/PID/exe, so running it
# here would kill the very processes the guard exists to protect.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
MODULE="$REPO_ROOT/scripts/11d-llm-gpu.sh"
CLEAR="$REPO_ROOT/bin/llama-gpu-clear.sh"
# The bin-side lock-path helper lives in the shared bin library now (one
# definition for llama-gpu-clear.sh and train-timeout-runner.sh); this test
# extracts it from there and compares it with the module's copy.
BIN_LIB="$REPO_ROOT/bin/_tac-bin-lib.sh"

# Every stand-in "server" in this file is a COPY of python3 carrying the right binary
# name — the case a name-based match cannot separate from a real one.  A copy of
# CPython cannot find its stdlib from the copy's own path, so it dies "Failed to import
# encodings module" and the probe then reports whatever ELSE was resident.  The
# directory to pin is sys.base_prefix, NOT sys.prefix: tests run through the repo venv,
# whose python3 reports sys.prefix=<repo>/.venv — a prefix holding no stdlib at all, so
# pinning that made every copy AND the case's own `python3` (a shim inheriting the same
# PYTHONHOME) die at startup.  Measured 2026-11-05, the red the bridge reported for the
# two cases below.  base_prefix is the install that owns lib/pythonX.Y; it is the same
# value as prefix for a plain interpreter, so this is a no-op outside a venv.
_python_stand_in() {  # _python_stand_in <dest>
    cp "$(command -v python3)" "$1" || return 1
    PYTHONHOME="$("$(command -v python3)" -c 'import sys; print(sys.base_prefix)')"
    export PYTHONHOME
    # Prove the stand-in before any case trusts a probe that reads it: a copy that never
    # started reports NAMES/RUNS for the wrong reason, in either direction.
    "$1" -c 'import sys' >/dev/null 2>&1
}

setup() {
    TAC_TEST_TMPDIR="$(mktemp -d)"
    export TAC_TEST_TMPDIR
    export INVESTIGATOR_GPU_LOCK="$TAC_TEST_TMPDIR/gpu.lock"
    unset INVESTIGATOR_PRODUCTION_OUTPUT
    LOCK_HOLDER_PID=""
    : > "$TAC_TEST_TMPDIR/bg.pids"

    cat > "$TAC_TEST_TMPDIR/probe.sh" <<'EOS'
set -uo pipefail
source "$1"
_probe_fn="$2"
if "$_probe_fn"; then echo HELD; else echo FREE; fi
EOS

    # Value-returning guards (the holder pid) must not be funnelled through the
    # predicate harness, which would swallow their stdout.
    cat > "$TAC_TEST_TMPDIR/call.sh" <<'EOS'
set -uo pipefail
source "$1"
_call_fn="$2"
"$_call_fn"
EOS
}

teardown() {
    # No early `kill` of LOCK_HOLDER_PID here: it is recorded in bg.pids by _hold_lock and
    # reaped below WITH its process group.  A `kill -TERM` first killed the setsid leader,
    # so _bg_reap could no longer read its pgid, the `sleep 30` inside `flock -c` survived,
    # and it held the suite's TAP pipe for its full 30 s — measured 2026-11-05, a 30.5 s
    # wall for two cases that each report 48 ms.
    # Every carrier a case starts is recorded by _bg, and reaped HERE rather than after
    # the case's assertions.  A failing assertion aborts the test body in bats, so a
    # `kill` at the end of the body never runs; the survivor then holds the write end of
    # the suite's stdin pipe (an inherited fd), bats never sees EOF, and the whole run
    # hangs — measured 2026-11-04, 26 minutes inside this file with two red cases, while
    # the heavy-job lock stayed held.
    #
    # The `wait` below is TARGETED on purpose.  A bare `wait` waits for every child of
    # this shell, and bats starts its per-case countdown as one of them
    # (`bats_start_timeout_countdown "$BATS_TEST_TIMEOUT"` → `sleep 300`), aborting it
    # only in the EXIT trap, i.e. AFTER teardown.  Measured 2026-11-05: a bare `wait`
    # made every case pay its whole 300 s and die
    # "`wait 2>/dev/null || true' failed due to timeout", so this file blew its 600 s
    # whole-file budget and the bridge stamped the tail "BATS file timed out (600s)".
    # Waiting only on the pids _bg recorded still reaps them (and `_detach`'s reparented
    # carrier is not a child, so its `wait` returns at once), while leaving the
    # watchdog alone.
    local _p
    local -a _pids=()
    while IFS= read -r _p; do _pids+=("$_p"); _bg_reap "$_p"; done < "$TAC_TEST_TMPDIR/bg.pids"
    if [[ ${#_pids[@]} -gt 0 ]]; then
        wait "${_pids[@]}" 2>/dev/null || true
    fi
    rm -rf "$TAC_TEST_TMPDIR" 2>/dev/null || true
}

# The module's three guards, extracted verbatim and evaluated, so this exercises
# the real source text without pulling in the module's dependencies.
_module_guards() {
    sed -n '/^function __llm_gpu_lock_path/,/^}/p' "$MODULE" > "$TAC_TEST_TMPDIR/guards.sh"
    sed -n '/^function __llm_gpu_lock_holder/,/^}/p' "$MODULE" >> "$TAC_TEST_TMPDIR/guards.sh"
    sed -n '/^function __llm_gpu_foreign_owner/,/^}/p' "$MODULE" >> "$TAC_TEST_TMPDIR/guards.sh"
}

_clear_guards() {
    sed -n '/^_inv_gpu_lock_path/,/^}/p' "$BIN_LIB" > "$TAC_TEST_TMPDIR/guards.sh"
    sed -n '/^_inv_gpu_foreign_owner/,/^}/p' "$CLEAR" >> "$TAC_TEST_TMPDIR/guards.sh"
}

# _hold_lock — take the lock from another process until teardown.
_hold_lock() {
    # setsid: the holder becomes its own process-group leader, so _bg_reap's group kill
    # takes the `sleep 30` INSIDE flock too.  Killing only flock's pid orphans that sleep,
    # and the orphan then holds the suite's TAP pipe until it wakes — measured 2026-11-05,
    # a 30.5 s wall for two cases that each report 48 ms.
    setsid flock "$INVESTIGATOR_GPU_LOCK" -c "sleep 30" &
    LOCK_HOLDER_PID=$!
    _bg "$LOCK_HOLDER_PID"
    local _i
    for _i in $(seq 1 40); do
        flock -n "$INVESTIGATOR_GPU_LOCK" -c true 2>/dev/null || return 0
        sleep 0.1
    done
    return 1
}

# _bg <pid> — record a background pid for teardown to reap (see teardown's comment).
_bg() {
    printf '%s\n' "$1" >> "$TAC_TEST_TMPDIR/bg.pids"
}

# _bg_reap <pid> — SIGKILL the process, and its process GROUP when it leads one.
# A plain `kill` of a `bash -c 'sleep 60'` leaves the sleep alive as an orphan that
# still holds the suite's inherited fds, so the group is taken when it is ours.
_bg_reap() {
    local _p="$1" _pg=""
    [[ "$_p" =~ ^[0-9]+$ ]] || return 0
    _pg=$(ps -o pgid= -p "$_p" 2>/dev/null | tr -d ' ')
    if [[ -n "$_pg" && "$_pg" == "$_p" ]]; then
        kill -KILL -- "-$_p" 2>/dev/null || true
    fi
    kill -KILL "$_p" 2>/dev/null || true
}

# _detach <pidfile> <command...> — start a process that is NOT a child of the harness.
#
# bin/gpu-busy.sh suppresses a declared workload whose ancestry contains bats or pytest
# (a benchmark a test started is not a tenant — tests/unit/61-gpu-busy-test-harness-not-a-tenant.bats),
# so a case that must look like a REAL foreign carrier or a real training tenant has to
# reparent away from the harness.  The launcher backgrounds the command, writes its pid
# and exits at once, so the grandchild is adopted by init — exactly 61's control arm.
# The pid is recorded for teardown, so a detached process cannot outlive the suite.
_detach() {
    local _pf="$1" _q="" _i _pid
    shift
    printf -v _q '%q ' "$@"
    rm -f "$_pf"
    setsid bash -c "$_q >/dev/null 2>&1 & echo \$! > '$_pf'" </dev/null >/dev/null 2>&1
    for _i in $(seq 1 40); do
        [[ -s "$_pf" ]] && break
        sleep 0.1
    done
    _pid=$(cat "$_pf" 2>/dev/null || true)
    [[ "$_pid" =~ ^[0-9]+$ ]] || return 1
    _bg "$_pid"
}

@test "gpu-exclusivity: the module probe reports FREE when the lock file is absent" {
    _module_guards
    [[ ! -e "$INVESTIGATOR_GPU_LOCK" ]]
    run bash "$TAC_TEST_TMPDIR/probe.sh" "$TAC_TEST_TMPDIR/guards.sh" __llm_gpu_foreign_owner
    [[ "$output" == "FREE" ]]
}

@test "gpu-exclusivity: the module probe reports HELD when another process owns the lock" {
    command -v flock >/dev/null || skip "flock unavailable"
    _module_guards
    _hold_lock || skip "could not take the lock in this environment"
    [[ -e "$INVESTIGATOR_GPU_LOCK" ]]
    run bash "$TAC_TEST_TMPDIR/probe.sh" "$TAC_TEST_TMPDIR/guards.sh" __llm_gpu_foreign_owner
    [[ "$output" == "HELD" ]]
}

@test "gpu-exclusivity: the module probe reports FREE when the lock file exists but is unheld" {
    _module_guards
    : > "$INVESTIGATOR_GPU_LOCK"
    run bash "$TAC_TEST_TMPDIR/probe.sh" "$TAC_TEST_TMPDIR/guards.sh" __llm_gpu_foreign_owner
    [[ "$output" == "FREE" ]]
}

@test "gpu-exclusivity: the module reports the recorded holder pid" {
    _module_guards
    printf '4242\n' > "$INVESTIGATOR_GPU_LOCK"
    run bash "$TAC_TEST_TMPDIR/call.sh" "$TAC_TEST_TMPDIR/guards.sh" __llm_gpu_lock_holder
    [[ "$output" == "4242" ]]
}

# The false-positive regression: a missing path must NOT read as "held".
@test "gpu-exclusivity: the clear-script probe reports FREE when the lock file is absent" {
    _clear_guards
    [[ ! -e "$INVESTIGATOR_GPU_LOCK" ]]
    run bash "$TAC_TEST_TMPDIR/probe.sh" "$TAC_TEST_TMPDIR/guards.sh" _inv_gpu_foreign_owner
    [[ "$output" == "FREE" ]]
}

@test "gpu-exclusivity: the clear-script probe reports HELD when another process owns the lock" {
    command -v flock >/dev/null || skip "flock unavailable"
    _clear_guards
    _hold_lock || skip "could not take the lock in this environment"
    run bash "$TAC_TEST_TMPDIR/probe.sh" "$TAC_TEST_TMPDIR/guards.sh" _inv_gpu_foreign_owner
    [[ "$output" == "HELD" ]]
}

# ANOTHER TENANT'S LOCK IS NOT OURS TO STAND DOWN FOR (measured 2026-12-03
# 10:48-10:50 in ubuntu-console).  `model autotune 10 11` read a 6016 MiB hold under a
# 6144 MiB census cap, so the baseline gate PASSED while an investigator ingest had held
# gpu.lock since 00:13; the clean-room then stopped both census tenants, three CI
# runners, the watchdog timers and the chat lane, switched the fleet model, and the batch
# halted at its per-row gate (exit 5) having measured nothing.  The census judges BYTES —
# a holder that has not allocated yet is invisible to it — so the clean-room must ask the
# lock itself, BEFORE the fleet switch and BEFORE the first stop.
#
# The assertion is by OUTCOME: rc=5 and an EMPTY stop journal.  A clean-room that printed
# the refusal and stood the box down anyway would pass a message-only check.
@test "gpu-exclusivity: a foreign GPU lock refuses the clean-room before any stop" {
    command -v flock >/dev/null || skip "flock unavailable"
    local _journal="$TAC_TEST_TMPDIR/stops.log"
    : > "$_journal"
    export SYS_LOG="$_journal"
    _hold_lock || skip "could not take the lock in this environment"

    run bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        systemctl() { printf "%s\n" "$*" >> "$SYS_LOG"; return 0; }
        _tac_cleanroom_switch_fleet() { printf "SWITCHED\n" >> "$SYS_LOG"; }
        LLM_AUTOTUNE_CENSUS="llama-cuda-qwen3embedding-embed.service"
        _tac_cleanroom_enter "$1" "llama-cuda-qwen3coder-30b-chat.service" "" --quiet
    ' _ "$REPO_ROOT"

    [ "$status" -eq 5 ]
    [ ! -s "$_journal" ] || {
        echo "a refused clean-room stopped or switched something: $(cat "$_journal")"
        return 1
    }
    [[ "$output" == *"REFUSING"* ]] || {
        echo "the refusal was not said (--quiet must not silence it): $output"
        return 1
    }
    [[ "$output" == *"nothing was stood down"* ]] || {
        echo "the refusal did not say nothing was stood down: $output"
        return 1
    }
}

# --- drift guards: the two copies of the path rule must stay identical -------
@test "gpu-exclusivity: both copies resolve the lock path identically" {
    local _expr='${INVESTIGATOR_GPU_LOCK:-${INVESTIGATOR_PRODUCTION_OUTPUT:-$HOME/investigator/production}/runtime/gpu.lock}'
    grep -qF -- "$_expr" "$MODULE"
    # The bin-side copy moved into the shared library (966c718d); llama-gpu-clear.sh
    # now calls _inv_gpu_lock_path from there, so the drift guard compares the
    # module's copy against the library's, where that copy actually lives.
    grep -qF -- "$_expr" "$BIN_LIB"
}

@test "gpu-exclusivity: both copies existence-gate the probe and use flock -n" {
    local _gate='[[ -e "$_lock_path" ]] || return 1'
    grep -qF -- "$_gate" "$MODULE"
    grep -qF -- "$_gate" "$CLEAR"
    # Both must probe with the same primitive: a non-blocking flock.
    [[ "$(grep -cF 'flock -n "$_lock_path" -c true' "$MODULE")" -ge 1 ]]
    [[ "$(grep -cF 'flock -n "$_lock_path" -c true' "$CLEAR")" -ge 1 ]]
}

# A guard that is defined but never consulted protects nothing.
#
# KNOWN LIMIT (measured 2026-09-29, card KILL-PASS-TENANCY-001): this list is
# HAND-WRITTEN, so a CUDA kill path added in a NEW file is not caught here.  Do
# not "fix" that by deriving the list from the corpus — two candidate signatures
# were measured and neither is a clean proxy: `nvidia-smi` AND a kill matches 12
# files, 9 of them with no guard (`01-constants`, `07-telemetry`, `08-maintenance`,
# `09a`, `09c`, `11c`, `12-dashboard-help`, `autotune-model`, `llama-watchdog`), so
# requiring the guard would need a 9-entry allow-list; and `query-compute-apps`
# AND a kill matches only `11d-llm-gpu.sh`, which misses llama-gpu-clear.sh and
# run-autotune-batch.sh that this case must keep pinning.  A new kill path
# therefore has to be added to the assertions below by hand in the same commit.
@test "gpu-exclusivity: every CUDA reap path consults the guard before killing" {
    # Module: both killers short-circuit when a foreign owner holds the lock —
    # __llm_kill_cuda_llama_servers (llama servers by exe) and
    # __gpu_clear_stale_processes (python CUDA holders, which is what the
    # investigator's bench runs as).
    awk '/^function __llm_kill_cuda_llama_servers/,/^}/' "$MODULE" \
        | grep -q '__llm_gpu_foreign_owner'
    awk '/^function __gpu_clear_stale_processes/,/^}/' "$MODULE" \
        | grep -q '__llm_gpu_foreign_owner'
    # Clear script: the reap is inside the guard's else branch.
    grep -q 'if _inv_gpu_foreign_owner; then' "$CLEAR"
    # Batch: the drain and the per-row gate both consult it.
    grep -q '__llm_gpu_foreign_owner' "$REPO_ROOT/scripts/run-autotune-batch.sh"
}

# The 2026-10-14 hand-off regression.  investigator's GpuExclusivityClaim release
# RESTORES llama-cuda-llama32-3b-chat.service as well as releasing the bench flock, and
# that restore can land AFTER bin/autotune-rows.sh stopped the lane — so the lane came
# back mid-chunk and the next row refused its VRAM baseline ("590 MiB free of 4096,
# 3506 still held", 0 CUDA cycles, row left uncertified).  The batch must re-assert the
# lane's down state, but ONLY while OUR suspend hold is live: this batch is documented as
# runnable without the wrapper, and stopping the lane with no hold would evict a lane
# nobody ceded to us.
@test "gpu-exclusivity: the batch re-asserts the lane-down only under our own suspend hold" {
    # The guard is extracted VERBATIM, so the assertion is about the shipped text.
    awk '/^keep_lane_down\(\)/,/^}/' "$REPO_ROOT/scripts/run-autotune-batch.sh" \
        > "$TAC_TEST_TMPDIR/lane.sh"
    grep -q 'keep_lane_down' "$TAC_TEST_TMPDIR/lane.sh" || return 1

    cat > "$TAC_TEST_TMPDIR/lane-probe.sh" <<'EOS'
set -uo pipefail
_calls="$1"; _script="$2"; _held="$3"
systemctl() { printf '%s\n' "$*" >> "$_calls"; }
_lane_suspend="/dev/shm/llama-watchdog-cuda.suspend"
_lane_unit="llama-cuda-llama32-3b-chat.service"
if [[ "$_held" != "none" ]]; then _tac_suspend_held() { return "$_held"; }; fi
source "$_script"
keep_lane_down
EOS

    # OUR hold is live -> the lane is stopped, and by the right name.
    : > "$TAC_TEST_TMPDIR/calls"
    run bash "$TAC_TEST_TMPDIR/lane-probe.sh" "$TAC_TEST_TMPDIR/calls" "$TAC_TEST_TMPDIR/lane.sh" 0
    [[ "$(cat "$TAC_TEST_TMPDIR/calls")" == *"--user stop llama-cuda-llama32-3b-chat.service"* ]] \
        || { echo "a LIVE hold must stop the lane; got: '$(cat "$TAC_TEST_TMPDIR/calls")'"; return 1; }

    # No hold — another lane's run, or a stand-alone batch -> the lane is LEFT ALONE.
    : > "$TAC_TEST_TMPDIR/calls"
    run bash "$TAC_TEST_TMPDIR/lane-probe.sh" "$TAC_TEST_TMPDIR/calls" "$TAC_TEST_TMPDIR/lane.sh" 1
    [[ ! -s "$TAC_TEST_TMPDIR/calls" ]] \
        || { echo "no hold must stop nothing; got: '$(cat "$TAC_TEST_TMPDIR/calls")'"; return 1; }

    # The predicate not even loaded (the stand-alone shape) -> also left alone.
    : > "$TAC_TEST_TMPDIR/calls"
    run bash "$TAC_TEST_TMPDIR/lane-probe.sh" "$TAC_TEST_TMPDIR/calls" "$TAC_TEST_TMPDIR/lane.sh" none
    [[ ! -s "$TAC_TEST_TMPDIR/calls" ]] \
        || { echo "an unloaded predicate must stop nothing; got: '$(cat "$TAC_TEST_TMPDIR/calls")'"; return 1; }

    # ...and it is WIRED — once before the first row, once inside the row loop.  A
    # helper-only test cannot see that (helper-only-tests-cannot-see-wiring).
    local _sites
    _sites=$(grep -c '^keep_lane_down$\|^    keep_lane_down$' "$REPO_ROOT/scripts/run-autotune-batch.sh")
    [[ "$_sites" -eq 2 ]] \
        || { echo "expected 2 call sites (pre-loop + per-row), got $_sites"; return 1; }
}

# ONE LLM ON THE CUDA CARD, EVER.  When another run owns the card the lane must
# not start at all — a second llama-server on a 4 GB card is the failure mode, and
# skipping only the reap was not enough.  Only the REFUSAL path is exercised here:
# with the lock held the script exits before its reap, so this cannot reach a real
# server.  (The free path deliberately is not run — it kills CUDA servers.)
@test "gpu-exclusivity: llama-gpu-clear REFUSES to start the lane when the card is owned" {
    command -v flock >/dev/null || skip "flock unavailable"
    _hold_lock || skip "could not take the lock in this environment"

    run "$REPO_ROOT/bin/llama-gpu-clear.sh"

    [ "$status" -ne 0 ]
    [[ "$output" == *"CUDA card is owned by another run"* ]]
    [[ "$output" == *"NOT starting this lane"* ]]
}

# A claim that is never consulted protects nothing, and a mark that is never
# released leaves the CUDA lane down for good.
@test "gpu-exclusivity: model use claims the CUDA card and model stop releases it" {
    local _claim _use _stop
    _claim=$(awk '/^function __model_use_claim_cuda_card\(\)/,/^}/' "$REPO_ROOT/scripts/11e-llm-model.sh")
    _use=$(awk '/^function __model_use\(\)/,/^}/' "$REPO_ROOT/scripts/11e-llm-model.sh")
    _stop=$(awk '/^function __model_stop\(\)/,/^}/' "$REPO_ROOT/scripts/11e-llm-model.sh")

    # Wired in, and released.
    [[ "$_use" == *"__model_use_claim_cuda_card"* ]]
    [[ "$_stop" == *"card released"* ]]
    # It refuses a foreign owner and displaces our own profile-declared CUDA lanes...
    [[ "$_claim" == *"__llm_gpu_foreign_owner"* ]]
    [[ "$_claim" == *"LLAMA_CUDA_LANE_UNIT"* ]]
    [[ "$_claim" == *"LLAMA_LANE_SPECS"* ]]
    [[ "$_claim" == *"llama-cuda-*"* ]]
    # ...and never the Xe card's units.
    [[ "$_claim" != *"llama-xe-minicpm5-1b-chat.service"* ]]
    [[ "$_claim" != *"llama-xe-embeddinggemma-embed.service"* ]]
}

# The always-on rule has TWO consumers: the autotune/bench stand-down
# (__llm_stand_down_cuda_lanes) and `model use` claiming the card.  Only the first
# honoured LLAMA_LANE_KEEP_UNITS, so serving a chat model took memory search down
# with it — measured 2026-11-05 on the arm64 box, where `model use 1` printed
# "stopping llama-cuda-qwen3embedding-embed.service (one LLM per card; this lane
# takes it)" and nothing restarted the lane until the card was released.
# Criterion: the host profile declares the embedding lane always-on, and it backs
# memory search for every session, so no serve path may evict it.
@test "gpu-exclusivity: model use spares an always-on lane and still displaces the chat lane" {
    local sb="$TAC_TEST_TMPDIR/model-use-claim"
    mkdir -p "$sb/bin"
    awk '/^function __model_use_claim_cuda_card\(\)/,/^}/' "$REPO_ROOT/scripts/11e-llm-model.sh" > "$sb/claim.sh"
    grep -q '__model_use_claim_cuda_card' "$sb/claim.sh"

    cat > "$sb/bin/systemctl" <<'EOS'
#!/usr/bin/env bash
unit="${@: -1}"
case "$*" in
    *"is-active"*) exit 0 ;;
    *"stop"*) printf '%s\n' "$unit" >> "$STOP_LOG" ;;
esac
exit 0
EOS
    chmod +x "$sb/bin/systemctl"
    cat > "$sb/probe.sh" <<'EOS'
set -uo pipefail
C_Dim=""
C_Warning=""
__tac_info() { printf '%s %s\n' "$1" "$2"; }
__llm_gpu_foreign_owner() { return 1; }
_tac_suspend_acquire() { return 0; }
_tac_suspend_pid() { return 0; }
source "$1"
__model_use_claim_cuda_card
EOS
    local -r spec=$'llama-cuda-qwen3coder-30b-chat.service|18087\nllama-cuda-qwen3embedding-embed.service|18080'

    # Positive control: with no keep list BOTH lanes are displaced.  A harness that
    # cannot stop the chat lane would prove nothing about the kept one.
    : > "$sb/stopped"
    run env PATH="$sb/bin:$PATH" STOP_LOG="$sb/stopped" LLAMA_LANE_SPECS="$spec" \
        LLAMA_LANE_KEEP_UNITS='' bash "$sb/probe.sh" "$sb/claim.sh"
    [ "$status" -eq 0 ]
    grep -qx 'llama-cuda-qwen3coder-30b-chat.service' "$sb/stopped"
    grep -qx 'llama-cuda-qwen3embedding-embed.service' "$sb/stopped"

    # The kept lane survives; the chat lane is still displaced.
    : > "$sb/stopped"
    run env PATH="$sb/bin:$PATH" STOP_LOG="$sb/stopped" LLAMA_LANE_SPECS="$spec" \
        LLAMA_LANE_KEEP_UNITS='llama-cuda-qwen3embedding-embed.service' \
        bash "$sb/probe.sh" "$sb/claim.sh"
    [ "$status" -eq 0 ]
    grep -qx 'llama-cuda-qwen3coder-30b-chat.service' "$sb/stopped"
    ! grep -qx 'llama-cuda-qwen3embedding-embed.service' "$sb/stopped" \
        || { echo "evicted the always-on lane: $(cat "$sb/stopped")"; return 1; }
    [[ "$output" == *"keeping llama-cuda-qwen3embedding-embed.service"* ]] \
        || { echo "the spared lane was passed over in silence: $output"; return 1; }

    # 3. A keep entry the profile does not declare protects nothing — and must SAY so
    # before the stop, not after the load.  Measured 2026-11-05 17:20: a stale exported
    # name from before the lane rename matched no lane, `model use 1` stopped the
    # embedding lane, and the only report was the post-load confirmation.
    : > "$sb/stopped"
    run env PATH="$sb/bin:$PATH" STOP_LOG="$sb/stopped" LLAMA_LANE_SPECS="$spec" \
        LLAMA_LANE_KEEP_UNITS='llama-cuda-embeddinggemma-embed.service' \
        bash "$sb/probe.sh" "$sb/claim.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"always-on protection is INERT"* ]] \
        || { echo "an unmatched keep entry was not named: $output"; return 1; }
    grep -qx 'llama-cuda-qwen3embedding-embed.service' "$sb/stopped" \
        || { echo "the case no longer describes the stop it warns about: $(cat "$sb/stopped")"; return 1; }
}

# Wayne's requirement (2026-11-05): "provide confirmation in 'model use N' that the
# embedding model is unaffected and still operational".  The confirmation has to be
# MEASURED, so the failure this catches is the tempting shortcut — printing
# "unaffected" from the keep-list alone.  That would read identically on a box where
# the lane is stopped or answering nothing, which is exactly when the operator needs
# to be told memory search is down.
@test "gpu-exclusivity: model use's memory-search line is a measured report, not a reassurance" {
    local sb="$TAC_TEST_TMPDIR/kept-lane-report"
    mkdir -p "$sb/bin"
    awk '/^function __model_use_confirm_kept_lanes\(\)/,/^}/' "$REPO_ROOT/scripts/11e-llm-model.sh" > "$sb/confirm.sh"
    grep -q '__model_use_confirm_kept_lanes' "$sb/confirm.sh"

    cat > "$sb/bin/systemctl" <<'EOS'
#!/usr/bin/env bash
unit="${@: -1}"
case "$*" in
    *"is-active"*) [[ "$unit" == "${ACTIVE_UNIT:-}" ]] && exit 0; exit 3 ;;
esac
exit 0
EOS
    cat > "$sb/bin/curl" <<'EOS'
#!/usr/bin/env bash
[[ "${HEALTH_OK:-0}" == "1" ]] || exit 7
printf '{"status":"ok"}\n'
EOS
    chmod +x "$sb/bin/systemctl" "$sb/bin/curl"
    cat > "$sb/probe.sh" <<'EOS'
set -uo pipefail
C_Dim=""
C_Warning=""
__tac_info() { printf '%s %s\n' "$1" "$2"; }
source "$1"
__model_use_confirm_kept_lanes
EOS
    local -r lane=llama-cuda-qwen3embedding-embed.service
    local -r spec="$lane|18080"

    # 1. Serving: named, with the port and a health witness.
    run env PATH="$sb/bin:$PATH" LLAMA_LANE_SPECS="$spec" LLAMA_LANE_KEEP_UNITS="$lane" \
        ACTIVE_UNIT="$lane" HEALTH_OK=1 bash "$sb/probe.sh" "$sb/confirm.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"$lane untouched and still serving on :18080 (health ok)"* ]] \
        || { echo "no witness in the confirmation: $output"; return 1; }

    # 2. Active but not answering: must NOT claim it is unaffected.
    run env PATH="$sb/bin:$PATH" LLAMA_LANE_SPECS="$spec" LLAMA_LANE_KEEP_UNITS="$lane" \
        ACTIVE_UNIT="$lane" HEALTH_OK=0 bash "$sb/probe.sh" "$sb/confirm.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"NOT confirmed"* ]] || { echo "silent about a dead endpoint: $output"; return 1; }
    [[ "$output" != *"is unaffected"* ]] \
        || { echo "claimed 'unaffected' for a lane that did not answer: $output"; return 1; }

    # 3. Stopped: named as down, with the remedy, and never as operational.
    run env PATH="$sb/bin:$PATH" LLAMA_LANE_SPECS="$spec" LLAMA_LANE_KEEP_UNITS="$lane" \
        ACTIVE_UNIT="" HEALTH_OK=1 bash "$sb/probe.sh" "$sb/confirm.sh"
    [ "$status" -eq 0 ]
    [[ "$output" == *"is NOT running"* ]] || { echo "silent about a stopped lane: $output"; return 1; }
    [[ "$output" == *"systemctl --user start $lane"* ]] \
        || { echo "no remedy named: $output"; return 1; }
    [[ "$output" != *"still serving"* ]] \
        || { echo "reported a stopped lane as serving: $output"; return 1; }
}

# The watchdog can only stand down for another run if gpu-busy.sh knows about it,
# and its foreign-app signal CANNOT tell the two apart (same binary name).  The
# ownership signal is evaluated in isolation here — gpu-busy.sh itself runs its
# whole main flow at the bottom, so it cannot be sourced for this.
@test "gpu-exclusivity: gpu-busy's card-ownership signal fires only when the lock is held" {
    command -v flock >/dev/null || skip "flock unavailable"
    printf 'REASONS=()\n' > "$TAC_TEST_TMPDIR/owner.sh"
    awk '/^cuda_owner_busy\(\)/,/^}/' "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/owner.sh"
    grep -q 'cuda_owner_busy' "$TAC_TEST_TMPDIR/owner.sh"

    cat > "$TAC_TEST_TMPDIR/owner-probe.sh" <<'EOS'
set -uo pipefail
source "$1"
if cuda_owner_busy; then echo "BUSY ${REASONS[*]}"; else echo FREE; fi
EOS

    # No lock file at all: free (existence-gated — a missing path is not "held").
    run bash "$TAC_TEST_TMPDIR/owner-probe.sh" "$TAC_TEST_TMPDIR/owner.sh"
    [[ "$output" == "FREE" ]]

    # Lock held by another process: busy, and the reason names the LOCK rather than
    # asserting a CUDA consumer.  Changed 2026-11-16 (card LLAMA-LANE-PARK-001): the old
    # reason `cuda-owned-by-another-run` asserted a fact this arm never checked — measured
    # 2026-11-15T19:18Z the holder was an --api-only sweep with an EMPTY compute-apps
    # table and 2.43 W of draw, and the coder lane was killed twice for it.  The VERDICT
    # is unchanged (still BUSY, still fail-closed); only the claim is corrected.
    #
    # Which of the two new shapes appears depends on the BOX (whether nvidia-smi answers
    # and whether the holder is listed), so this asserts the shape both share: the lock,
    # the pid, and the consumer verdict — never the unqualified ownership claim.
    _hold_lock
    run bash "$TAC_TEST_TMPDIR/owner-probe.sh" "$TAC_TEST_TMPDIR/owner.sh"
    [[ "$output" == BUSY*pid=* ]]
    [[ "$output" == *"cuda-consumer="* || "$output" == *"cuda-owned-by-another-run"* ]]
    # The claim may only be the unqualified one when the holder IS in the compute table.
    if [[ "$output" == *"cuda-owned-by-another-run"* ]]; then
        [[ "$output" == *"pid=$LOCK_HOLDER_PID"* ]] \
            || { echo "claimed CUDA ownership for a pid it did not measure: $output"; return 1; }
    else
        [[ "$output" == *"cuda-consumer=no"* || "$output" == *"cuda-consumer=unknown"* ]] \
            || { echo "a lock-held answer must say what was measured: $output"; return 1; }
    fi

    # And the signal is actually part of the busy chain, not dead code.
    grep -q 'lock_busy || cuda_owner_busy' "$REPO_ROOT/bin/gpu-busy.sh"
}

# The launchers repeat the build path as a LITERAL (they are standalone — a lane
# start cannot assume a sourced shell), while 01-constants derives it from
# LLAMA_ROOT.  Nothing made the two agree until now, and a one-sided repoint is
# the BENCH-ENGINE-ID-001 hazard (docs/llama-cpp-runtime-audit.md) seen from this
# side: the lane and the bench would measure different builds and nothing would say
# so.
@test "gpu-exclusivity: each launcher's build default agrees with 01-constants' LLAMA_ROOT" {
    # 01-constants: AI_STORAGE_ROOT=$HOME, LLAMA_ROOT=$AI_STORAGE_ROOT/llama.cpp,
    # and the CUDA tree is whichever of build-cuda/ and build/ holds llama-server;
    # it resolves to build-cuda/ on a box built that way (this one — measured
    # 2026-11-01, build/ does not exist here).  The launcher's own fallback names
    # build-cuda/ for the same reason: before that, an environment without
    # LLAMA_CUDA_SERVER_BIN set pointed the CUDA lane at nothing.
    # LLAMA_XE_SERVER_BIN=$LLAMA_ROOT/build-opencl/bin/llama-server,
    # LLAMA_CPU_SERVER_BIN=$LLAMA_ROOT/build-cpu/bin/llama-server.
    local cuda_default xe_default cpu_default
    cuda_default=$(sed -nE 's/.*LLAMA_CUDA_SERVER_BIN:-([^}]*)\}.*/\1/p' "$REPO_ROOT/bin/llama-cuda-server")
    xe_default=$(sed -nE 's/.*LLAMA_XE_SERVER_BIN:-([^}]*)\}.*/\1/p' "$REPO_ROOT/bin/llama-xe-server")
    cpu_default=$(sed -nE 's/.*LLAMA_CPU_SERVER_BIN:-([^}]*)\}.*/\1/p' "$REPO_ROOT/bin/llama-cpu-server")

    [[ -n "$cuda_default" && -n "$xe_default" && -n "$cpu_default" ]] \
        || { echo "FAIL: could not read a build default from a launcher"; return 1; }
    [[ "$cuda_default" == "$HOME/llama.cpp/build-cuda/bin/llama-server" ]] \
        || { echo "CUDA launcher default '$cuda_default' != 01-constants' LLAMA_CUDA_SERVER_BIN"; return 1; }
    [[ "$xe_default" == "$HOME/llama.cpp/build-opencl/bin/llama-server" ]] \
        || { echo "Xe launcher default '$xe_default' != 01-constants' LLAMA_XE_SERVER_BIN"; return 1; }
    # The CPU tier's build lives outside build/ and build-opencl*/ on purpose: the
    # card reaps match llama-server by executable path, so a CPU tier built there
    # would die at the next bench or autotune drain (see bin/llama-cpu-server).
    [[ "$cpu_default" == "$HOME/llama.cpp/build-cpu/bin/llama-server" ]] \
        || { echo "CPU launcher default '$cpu_default' != 01-constants' LLAMA_CPU_SERVER_BIN"; return 1; }
}

# The test above compares two spellings of a path, so it agrees with itself: every
# literal can name a directory that does not exist and it still passes.  These two
# cases source the real constants against a throwaway HOME and assert which tree
# they name, which is the behaviour that broke (measured 2026-11-01).
@test "gpu-exclusivity: 01-constants names build-cuda when that is the tree present" {
    local root="$TAC_TEST_TMPDIR/home"
    mkdir -p "$root/llama.cpp/build-cuda/bin"
    : > "$root/llama.cpp/build-cuda/bin/llama-server"
    chmod +x "$root/llama.cpp/build-cuda/bin/llama-server"

    run env -i HOME="$root" PATH="$PATH" bash -c \
        'source "$1"; printf "%s" "$LLAMA_SERVER_BIN"' _ "$REPO_ROOT/scripts/01-constants.sh"

    [ "$status" -eq 0 ]
    [ "$output" = "$root/llama.cpp/build-cuda/bin/llama-server" ] \
        || { echo "FAIL: LLAMA_SERVER_BIN resolved to '$output', not the build-cuda tree that exists"; return 1; }
}

@test "gpu-exclusivity: 01-constants still names build when only that tree exists" {
    local root="$TAC_TEST_TMPDIR/home-legacy"
    mkdir -p "$root/llama.cpp/build/bin"
    : > "$root/llama.cpp/build/bin/llama-server"
    chmod +x "$root/llama.cpp/build/bin/llama-server"

    run env -i HOME="$root" PATH="$PATH" bash -c \
        'source "$1"; printf "%s" "$LLAMA_SERVER_BIN"' _ "$REPO_ROOT/scripts/01-constants.sh"

    [ "$status" -eq 0 ]
    [ "$output" = "$root/llama.cpp/build/bin/llama-server" ] \
        || { echo "FAIL: a box built at build/ must keep LLAMA_SERVER_BIN there, got '$output'"; return 1; }
}

# A rebuild RENAMES its tree to <tree>.prev-<commit> for the whole compile (measured
# 2026-11-14: build-cuda -> build-cuda.prev-2cbe0ec42 while both lanes kept executing from
# it), so for 40-60 minutes there is no build-cuda/ on disk.  A shell started in that
# window probed build-cuda/, then build/ (absent on this box), and computed
# "Native llama-server binary not found" — 11e:1781 refuses a launch on that value — from
# a box whose serving build was intact at the .prev path.  The moved-aside tree IS the
# serving build, so it is named.  Criterion: a mid-rebuild shell resolves to the build
# that was serving.
@test "gpu-exclusivity: 01-constants names the moved-aside tree while a rebuild runs" {
    local root="$TAC_TEST_TMPDIR/home-rebuild"
    mkdir -p "$root/llama.cpp/build-cuda.prev-2cbe0ec42/bin"
    : > "$root/llama.cpp/build-cuda.prev-2cbe0ec42/bin/llama-server"
    chmod +x "$root/llama.cpp/build-cuda.prev-2cbe0ec42/bin/llama-server"

    run env -i HOME="$root" PATH="$PATH" bash -c \
        'source "$1"; printf "%s" "$LLAMA_SERVER_BIN"' _ "$REPO_ROOT/scripts/01-constants.sh"

    [ "$status" -eq 0 ]
    [ "$output" = "$root/llama.cpp/build-cuda.prev-2cbe0ec42/bin/llama-server" ] \
        || { echo "FAIL: mid-rebuild LLAMA_SERVER_BIN is '$output', not the moved-aside tree"; return 1; }
}

# Control: `.failed-<ts>` is a tree whose build DID NOT succeed (11e's OpenCL restore keeps
# it), so it must never be named as the serving binary — a stale failed tree is not a build.
@test "gpu-exclusivity: 01-constants never names a .failed tree" {
    local root="$TAC_TEST_TMPDIR/home-failed"
    mkdir -p "$root/llama.cpp/build-cuda.failed-20261118T120000Z/bin"
    : > "$root/llama.cpp/build-cuda.failed-20261118T120000Z/bin/llama-server"
    chmod +x "$root/llama.cpp/build-cuda.failed-20261118T120000Z/bin/llama-server"

    run env -i HOME="$root" PATH="$PATH" bash -c \
        'source "$1"; printf "%s" "$LLAMA_SERVER_BIN"' _ "$REPO_ROOT/scripts/01-constants.sh"

    [ "$status" -eq 0 ]
    # What matters is the EXCLUSION: with no serving tree anywhere the name may be empty
    # or the checkout's own default, but it must never be a tree that did not build.
    [[ "$output" != *".failed"* ]] \
        || { echo "FAIL: a .failed tree was named as the serving build ('$output')"; return 1; }
}

# The tree the builder writes wins.  The profile declares LLAMA_BUILD_DIR to keep a
# rebuild out of a tree no launcher reads; the reverse leak is the same fault, so a shell
# that inherits a declared tree must not be redirected by a leftover build-cuda/.  An
# inherited LLAMA_BUILD_DIR here is standalone scripting state (external input), which the
# profile applier would clear and re-derive when the full env is loaded.
# The profile's declaration is the tree; an INHERITED LLAMA_BUILD_DIR cannot redirect it.
# Two facts make this the right contract: the profile applier clears LLAMA_BUILD_DIR before
# sourcing the conf (tools/host-profile.sh v19), and a build path that disagrees with the
# builder is how a rebuild landed in a tree no launcher reads.  Catches both a regression
# that lets a parent shell's path win and one that probes a leftover tree instead.
# LLAMA_ROOT is pinned for the same reason as the cases around it: this profile declares an
# absolute tree, so a fixture must supply its own root.
@test "gpu-exclusivity: 01-constants resolves the PROFILE's build tree, not an inherited one" {
    local root="$TAC_TEST_TMPDIR/home-declared"
    # WHICH tree the profile declares is a PER-BOX fact, so the expectation is read from
    # the profile rather than written here (measured 2026-12-01 on the XPS 15).  This case
    # used to assert `build-cuda` outright: the arm64 box's tree.  The XPS's CUDA build is
    # `build/`, so intel-xe-cuda leaves LLAMA_BUILD_DIR UNSET and the assertion failed on
    # that box while passing on the other — a red describing the box, not the code.  The
    # property under test is that an INHERITED tree never wins; the tree's name is the
    # profile's business.
    local declared
    declared=$(env -i HOME="$root" PATH="$PATH" LLAMA_ROOT="$root/llama.cpp" bash -c \
        'source "$1" >/dev/null 2>&1; tac_host_profile_apply >/dev/null 2>&1; printf "%s" "${LLAMA_BUILD_DIR:-}"' \
        _ "$REPO_ROOT/tools/host-profile.sh")
    local tree="${declared:-$root/llama.cpp/build}"
    local expected_dir="${tree/#\$HOME/$root}"

    mkdir -p "$(dirname "$expected_dir")/bin" "$root/tree-inherited/bin"
    mkdir -p "$expected_dir/bin"
    : > "$expected_dir/bin/llama-server"
    chmod +x "$expected_dir/bin/llama-server"
    : > "$root/tree-inherited/bin/llama-server"
    chmod +x "$root/tree-inherited/bin/llama-server"

    run env -i HOME="$root" PATH="$PATH" LLAMA_ROOT="$root/llama.cpp" \
        LLAMA_BUILD_DIR="$root/tree-inherited" bash -c \
        'source "$1"; printf "%s|%s" "$LLAMA_SERVER_BIN" "$LLAMA_BUILD_DIR"' \
        _ "$REPO_ROOT/scripts/01-constants.sh"

    [ "$status" -eq 0 ]
    [[ "$output" != *"tree-inherited"* ]] \
        || { echo "FAIL: an inherited LLAMA_BUILD_DIR redirected the serving binary ('$output')"; return 1; }
    [ "$output" = "$expected_dir/bin/llama-server|$expected_dir" ] \
        || { echo "FAIL: expected the profile's '${declared}' tree, got '$output'"; return 1; }
}

# A lane that named a historical forwarding shim (or the other card's launcher)
# would still start, and the card map would then describe something other than what
# runs — which is how "which build serves this card?" became unanswerable before.
@test "gpu-exclusivity: every lane unit runs its own card's canonical launcher" {
    local -a lanes=(
        llama-xe-minicpm5-1b-chat.service
        llama-xe-embeddinggemma-embed.service
        llama-xe-llama32-3b-chat.service
        llama-cuda-llama32-3b-chat.service
        llama-cuda-qwen25-3b-measure.service
        llama-cuda-qwen35-4b-pipeline.service
        llama-cuda-qwen4-35b-a3b-chat.service
        llama-cuda-qwen3coder-30b-chat.service
        llama-cuda-qwen3embedding-embed.service
        llama-cuda-glimmer-q8-chat.service
        llama-basalt-abliterated-chat.service
        llama-cpu-qwen3coder-30b-chat.service
        llama-cpu-heartbeat-qwen25-3b-chat.service
    )
    local u launcher

    for u in "${lanes[@]}"; do
        launcher=$(sed -nE 's/^ExecStart=([^ ]+).*/\1/p' "$REPO_ROOT/systemd/$u")
        case "$u" in
            llama-xe-*)     [[ "$launcher" == */llama-xe-server ]] \
                                || { echo "FAIL: $u runs '${launcher:-<none>}'"; return 1; } ;;
            llama-cuda-*)   [[ "$launcher" == */llama-cuda-server ]] \
                                || { echo "FAIL: $u runs '${launcher:-<none>}'"; return 1; } ;;
            llama-basalt-*) [[ "$launcher" == */basalt ]] \
                                || { echo "FAIL: $u runs '${launcher:-<none>}'"; return 1; } ;;
            # A CPU lane may name the CPU build directly.  bin/llama-cpu-server is the
            # convention, but the heartbeat tier documents why it does not use the
            # wrapper ("so the lane starts even if install.sh has not linked the wrapper
            # on a fresh host"), and the 30B tier names the same binary.  Both forms
            # still pin the CPU card — a llama-cpu-* unit running the CUDA or Xe build
            # fails here, which is what this case exists to catch.
            llama-cpu-*)  [[ "$launcher" == */llama-cpu-server || "$launcher" == */build-cpu/bin/llama-server ]] \
                              || { echo "FAIL: $u runs '${launcher:-<none>}'"; return 1; } ;;
        esac
    done

    # ...and no OTHER llama unit serves a port, so a new lane cannot be added
    # without landing in the list above.
    local listed
    for u in "$REPO_ROOT"/systemd/llama-*.service; do
        listed=""
        for launcher in "${lanes[@]}"; do
            [[ "${u##*/}" == "$launcher" ]] && listed=1
        done
        [[ -n "$listed" ]] && continue
        grep -q -- '--port' "$u" \
            && { echo "FAIL: ${u##*/} serves a port but is not in the lane list"; return 1; }
    done
    return 0
}

# The launchers are invoked by systemd as ExecStart and by the installed shims as a
# target, so a missing exec bit breaks a LANE START, far from here — the same
# failure the installer's fail-closed check exists to catch.  git records the bit,
# so this is cheap to hold.
@test "gpu-exclusivity: every bin/* entry is executable" {
    local f
    for f in "$REPO_ROOT"/bin/*
    do
        [[ -f "$f" ]] || continue
        [[ -x "$f" ]] || { echo "FAIL: bin/${f##*/} is not executable"; return 1; }
    done
}

# The 2026-09-15 regression: the declared-workload check ran
# `pgrep -f "llama-bench|autotune"`, which matched the CALLER's own command line,
# so the probe answered BUSY and the watchdog took a healthy, serving CUDA lane
# down on a free card.  A false BUSY is not the safe direction — it stops a lane —
# so the patterns must name a real artefact and the probe's own chain is excluded.
#
# Tested with a SYNTHETIC token rather than the real patterns: the first version
# of this test asserted `declared_workload_busy` returned FREE, which is simply
# false while a real re-tune runs — it failed during chunk 3 of the 2026-09-15
# sweep, reporting the truth about the box rather than the mechanism.  The
# mechanism is what needs pinning, and it must not depend on a quiet machine.
@test "gpu-exclusivity: the declared-workload check excludes the caller's own chain" {
    printf 'REASONS=()\n' > "$TAC_TEST_TMPDIR/decl.sh"
    awk '/^_self_chain\(\)/,/^}/'            "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/decl.sh"
    awk '/^_is_interpreter\(\)/,/^}/'        "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/decl.sh"
    awk '/^_process_executes\(\)/,/^}/'      "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/decl.sh"
    # _any_executing_process calls _attr_argv (1.11.0) to record the pid/argv of the
    # match, so the helper comes with it: without this the extraction raised
    # "command not found" into the probe's stderr and the verdict line was not the
    # only line compared — the same failure 1.10.0 hit with _under_test_harness.
    awk '/^_attr_argv\(\)/,/^}/'            "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/decl.sh"
    awk '/^_any_executing_process\(\)/,/^}/' "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/decl.sh"
    # _any_executing_process consults the harness predicate (1.10.0), so it must come
    # with it: without this the extraction raised "command not found" into the probe's
    # stderr and the verdict line was never the only line compared.
    awk '/^_under_test_harness\(\)/,/^}/'    "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/decl.sh"
    grep -q '_any_executing_process' "$TAC_TEST_TMPDIR/decl.sh" || return 1
    grep -q '_under_test_harness' "$TAC_TEST_TMPDIR/decl.sh" || return 1

    cat > "$TAC_TEST_TMPDIR/chain-probe.sh" <<'EOS'
set -uo pipefail
source "$1"
if _any_executing_process "$2" "$3"; then echo FOREIGN; else echo OWN; fi
EOS

    local tok="tac-chain-probe-$RANDOM$RANDOM"

    # A carrier that is genuinely foreign (spawned by this test, outside the
    # probe's ancestry) must be seen.  It carries the token as the SCRIPT the
    # interpreter was given, i.e. the element straight after `bash` — the real
    # shape of "a process executing the artefact".  It used to be
    # `bash -c 'while :; do sleep 1; done' "$tok"`, which puts the token at $0:
    # only the old any-argv-element scan could see that, and dropping that scan
    # (2026-10-16, after a CI lint job's file list was read as a training tenant)
    # is the point — a name merely NAMED inside a command line is not a run.
    #
    # It must ALSO not descend from the bats harness: gpu-busy.sh suppresses a
    # workload whose ancestry contains bats (a benchmark a test started is not a
    # declared workload — tests/unit/61-gpu-busy-test-harness-not-a-tenant.bats), so
    # a plain `bash … &` here is invisible by design.  Reparenting the carrier is
    # what makes it foreign, exactly as 61's control arm does.
    printf 'while :; do sleep 1; done\n' > "$TAC_TEST_TMPDIR/$tok"
    _detach "$TAC_TEST_TMPDIR/carrier.pid" bash "$TAC_TEST_TMPDIR/$tok" \
        || { echo "could not start a detached carrier"; return 1; }
    local _carrier
    _carrier=$(cat "$TAC_TEST_TMPDIR/carrier.pid")
    run bash "$TAC_TEST_TMPDIR/chain-probe.sh" "$TAC_TEST_TMPDIR/decl.sh" "$tok" "$tok"
    _bg_reap "$_carrier"
    [[ "$output" == "FOREIGN" ]] || { echo "a foreign carrier must be seen, got: $output"; return 1; }

    # ...and when the only carrier is the CALLER's own command line, it must not be.
    run bash -c "bash '$TAC_TEST_TMPDIR/chain-probe.sh' '$TAC_TEST_TMPDIR/decl.sh' '$tok' '$tok'  # $tok"
    [[ "$output" == "OWN" ]]
}

# The static half of the same contract: the patterns name an artefact.  This is
# what failed on 2026-09-15 — a bare word matches any shell that mentions it.
@test "gpu-exclusivity: the declared-workload patterns name a path, not a bare word" {
    ! grep -q 'pgrep -f "llama-bench|autotune"' "$REPO_ROOT/bin/gpu-busy.sh"
    grep -q "_any_executing_process '/(autotune-model|run-autotune-batch|retune-band-chunk)" "$REPO_ROOT/bin/gpu-busy.sh"
    grep -q 'pgrep -x llama-bench' "$REPO_ROOT/bin/gpu-busy.sh"
    # ...and the file NAME travels with every pattern.  A pattern only SELECTS
    # candidates by command line, so on its own it cannot tell a run from a mention
    # — which is how a `cat clear_vram.sh` stopped the lane on 2026-09-21.
    # (-F: the patterns carry a literal backslash before the dot, so a BRE `\.` —
    # which matches a dot with NO backslash — would not find them.)
    grep -qF "_any_executing_process 'model_selection_bench\.py' model_selection_bench.py" "$REPO_ROOT/bin/gpu-busy.sh"
    grep -qF "_any_executing_process '/cuda-llama-bench' cuda-llama-bench" "$REPO_ROOT/bin/gpu-busy.sh"
    grep -qF "_any_executing_process 'clear_vram\.sh' clear_vram.sh" "$REPO_ROOT/bin/gpu-busy.sh"
    ! grep -q '_any_foreign_process' "$REPO_ROOT/bin/gpu-busy.sh"
}

# The 2026-09-21 regression, third of its kind.  The declared-workload check
# selected candidates with `pgrep -f` and stopped there, so ANY process that merely
# NAMED an artefact counted as a declared workload: a `cat
# /usr/local/bin/clear_vram.sh` — the operator reading the file — was read as a
# VRAM-clearing run, and the watchdog stopped a serving CUDA lane on a free card.
# Being seen is not the claim; RUNNING the artefact is.  (A false BUSY is not the
# safe direction here, which is why 1.3.0 and 1.4.0 exist.)
#
# Driven through _process_executes with an EXPLICIT PID, so the verdict does not
# depend on what else the box is doing — the lesson from the synthetic-token test
# above.  Identity is /proc/PID/exe, which `exec -a` cannot forge.
@test "gpu-exclusivity: a process that merely NAMES an artefact is not executing it" {
    printf 'set -uo pipefail\n' > "$TAC_TEST_TMPDIR/proc.sh"
    awk '/^_is_interpreter\(\)/,/^}/'   "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/proc.sh"
    awk '/^_process_executes\(\)/,/^}/' "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/proc.sh"
    grep -q '_process_executes' "$TAC_TEST_TMPDIR/proc.sh" || return 1

    cat > "$TAC_TEST_TMPDIR/exec-probe.sh" <<'EOS'
set -uo pipefail
source "$1"
if _process_executes "$2" "$3"; then echo RUNS; else echo NAMES; fi
EOS

    local name="tac-decl-$RANDOM$RANDOM.sh"
    local artefact="$TAC_TEST_TMPDIR/$name"
    printf '#!/usr/bin/env bash\nsleep 30\n' > "$artefact"
    chmod +x "$artefact"

    # The incident shape: the artefact's name is argv[0], the executable is not it.
    bash -c 'exec -a "$0" sleep 30' "$name" &
    local _liar=$!
    _bg "$_liar"
    # A reader holding the file open.
    tail -f "$artefact" >/dev/null 2>&1 &
    local _reader=$!
    _bg "$_reader"
    # A shell whose -c body names the file: one argv element, with a space in it.
    bash -c 'while :; do sleep 1; done' "cat $artefact" &
    local _mentioner=$!
    _bg "$_mentioner"
    sleep 0.4

    run bash "$TAC_TEST_TMPDIR/exec-probe.sh" "$TAC_TEST_TMPDIR/proc.sh" "$_liar" "$name"
    [[ "$output" == "NAMES" ]] || { echo "argv[0] alone must not count, got: $output"; return 1; }
    run bash "$TAC_TEST_TMPDIR/exec-probe.sh" "$TAC_TEST_TMPDIR/proc.sh" "$_reader" "$name"
    [[ "$output" == "NAMES" ]] || { echo "a reader must not count, got: $output"; return 1; }
    run bash "$TAC_TEST_TMPDIR/exec-probe.sh" "$TAC_TEST_TMPDIR/proc.sh" "$_mentioner" "$name"
    [[ "$output" == "NAMES" ]] || { echo "a -c body naming the file must not count, got: $output"; return 1; }

    kill "$_liar" "$_reader" "$_mentioner" 2>/dev/null || true
    wait "$_liar" "$_reader" "$_mentioner" 2>/dev/null || true
}

# The other half of the contract.  A false NEGATIVE here puts two LLMs on the 4 GB
# card, so each shape a real run takes must still be seen: through its interpreter
# (`bash <path>`, how every console script is invoked), exec'd directly, and a
# compiled artefact whose own file name IS the executable.
@test "gpu-exclusivity: a process genuinely running the artefact is executing it" {
    printf 'set -uo pipefail\n' > "$TAC_TEST_TMPDIR/proc.sh"
    awk '/^_is_interpreter\(\)/,/^}/'   "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/proc.sh"
    awk '/^_process_executes\(\)/,/^}/' "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/proc.sh"

    cat > "$TAC_TEST_TMPDIR/exec-probe.sh" <<'EOS'
set -uo pipefail
source "$1"
if _process_executes "$2" "$3"; then echo RUNS; else echo NAMES; fi
EOS

    local name="tac-run-$RANDOM$RANDOM.sh"
    local artefact="$TAC_TEST_TMPDIR/$name"
    printf '#!/usr/bin/env bash\nwhile :; do sleep 1; done\n' > "$artefact"
    chmod +x "$artefact"

    bash "$artefact" &
    local _interpreted=$!
    _bg "$_interpreted"
    "$artefact" &
    local _direct=$!
    _bg "$_direct"
    local binname="tac-bin-$$-$RANDOM.sh"
    _python_stand_in "$TAC_TEST_TMPDIR/$binname" || skip "cannot build a runnable python3 stand-in here"
    "$TAC_TEST_TMPDIR/$binname" -c 'import time; time.sleep(30)' &
    local _compiled=$!
    _bg "$_compiled"
    sleep 0.4

    run bash "$TAC_TEST_TMPDIR/exec-probe.sh" "$TAC_TEST_TMPDIR/proc.sh" "$_interpreted" "$name"
    [[ "$output" == "RUNS" ]] || { echo "an interpreted run must be seen, got: $output"; return 1; }
    run bash "$TAC_TEST_TMPDIR/exec-probe.sh" "$TAC_TEST_TMPDIR/proc.sh" "$_direct" "$name"
    [[ "$output" == "RUNS" ]] || { echo "a direct run must be seen, got: $output"; return 1; }
    run bash "$TAC_TEST_TMPDIR/exec-probe.sh" "$TAC_TEST_TMPDIR/proc.sh" "$_compiled" "$binname"
    [[ "$output" == "RUNS" ]] || { echo "a compiled artefact must be seen, got: $output"; return 1; }

    kill "$_interpreted" "$_direct" "$_compiled" 2>/dev/null || true
    wait "$_interpreted" "$_direct" "$_compiled" 2>/dev/null || true
}

# __llm_proc_is_server replaced `pgrep -f "$LLM_SERVER_PROC_PATTERN"` for every
# "is a llama backend running / is this pid one of ours?" check in the console.
# Real processes, real /proc: the matcher must accept a backend whatever it was
# invoked as, accept the python backend whose exe is the INTERPRETER, and reject
# a process that merely mentions the names in its arguments (that last one is the
# shape that stopped a serving CUDA lane on 2026-09-15).
@test "gpu-exclusivity: a llama backend is identified by exe, not by its command line" {
    awk '/^function __llm_proc_exe/,/^}/'        "$REPO_ROOT/scripts/11c-llm-server.sh" >  "$TAC_TEST_TMPDIR/proc.sh"
    awk '/^function __llm_proc_is_server/,/^}/'  "$REPO_ROOT/scripts/11c-llm-server.sh" >> "$TAC_TEST_TMPDIR/proc.sh"
    grep -q '__llm_proc_is_server' "$TAC_TEST_TMPDIR/proc.sh" || return 1

    cat > "$TAC_TEST_TMPDIR/is-server.sh" <<'EOS'
set -uo pipefail
source "$1"
if __llm_proc_is_server "$2"; then echo LLAMA; else echo NOT; fi
EOS

    # A compiled llama.cpp binary, invoked under its own name.  python3 stands in
    # for the artefact: on Ubuntu 26.04 `sleep` is a Rust-coreutils multi-call that
    # refuses an unknown argv[0], while python3 is a standalone ELF that sleeps
    # in-process, so /proc/PID/exe resolves to this copy and the process stays alive.
    _python_stand_in "$TAC_TEST_TMPDIR/llama-server" || skip "cannot build a runnable python3 stand-in here"
    "$TAC_TEST_TMPDIR/llama-server" -c 'import time; time.sleep(60)' &
    local _backend=$!
    _bg "$_backend"
    # A backend started through a differently-named LAUNCHER (the legacy symlink
    # shape): exe resolves to the real artefact, so it is still identified.
    ln -s "$TAC_TEST_TMPDIR/llama-server" "$TAC_TEST_TMPDIR/cuda-llama-server"
    "$TAC_TEST_TMPDIR/cuda-llama-server" -c 'import time; time.sleep(60)' &
    local _launcher=$!
    _bg "$_launcher"
    python3 -c 'import time; time.sleep(60)' llama_cpp.server &
    local _pybackend=$!
    _bg "$_pybackend"
    # Neither of these is a backend: a plain process, and a shell whose ARGUMENTS
    # name the binaries the old command-line pattern matched on.
    sleep 60 &
    local _plain=$!
    _bg "$_plain"
    bash -c 'sleep 60' llama-server llama-bench cuda-llama-bench &
    local _mentioner=$!
    _bg "$_mentioner"

    run bash "$TAC_TEST_TMPDIR/is-server.sh" "$TAC_TEST_TMPDIR/proc.sh" "$_backend"
    [[ "$output" == "LLAMA" ]]
    run bash "$TAC_TEST_TMPDIR/is-server.sh" "$TAC_TEST_TMPDIR/proc.sh" "$_launcher"
    [[ "$output" == "LLAMA" ]]
    run bash "$TAC_TEST_TMPDIR/is-server.sh" "$TAC_TEST_TMPDIR/proc.sh" "$_pybackend"
    [[ "$output" == "LLAMA" ]]
    run bash "$TAC_TEST_TMPDIR/is-server.sh" "$TAC_TEST_TMPDIR/proc.sh" "$_plain"
    [[ "$output" == "NOT" ]]
    run bash "$TAC_TEST_TMPDIR/is-server.sh" "$TAC_TEST_TMPDIR/proc.sh" "$_mentioner"
    [[ "$output" == "NOT" ]]

    kill "$_backend" "$_launcher" "$_pybackend" "$_plain" "$_mentioner" 2>/dev/null || true
}

# retune-band-chunk.sh stops the CUDA lane itself before handing the card to the
# bench (the suspension file alone leaves it up until the watchdog's next 300s
# tick, and the batch's drain never evicts a systemd unit's server — chunk 2 of
# the 2026-09-15 re-tune burned two rows on exactly that).  It therefore names the
# lane a second time, and the two names must be the one unit.
@test "gpu-exclusivity: the re-tune wrapper and the watchdog name the same CUDA lane" {
    # Both resolve from the host profile's LLAMA_CUDA_LANE_UNIT rather than hardcoding
    # a single machine's unit name: retune-band-chunk.sh via _tac_cuda_lane_unit, and
    # llama-watchdog.sh directly from LLAMA_CUDA_LANE_UNIT.
    grep -q 'CUDA_LANE_UNIT="$(_tac_cuda_lane_unit)"' "$REPO_ROOT/scripts/retune-band-chunk.sh" \
        || { echo "FAIL: the re-tune wrapper no longer resolves its CUDA lane via _tac_cuda_lane_unit"; return 1; }
    grep -q 'LLAMA_CUDA_LANE_UNIT' "$REPO_ROOT/bin/_tac-bin-lib.sh" \
        || { echo "FAIL: _tac_cuda_lane_unit no longer reads LLAMA_CUDA_LANE_UNIT"; return 1; }

    grep -q 'CUDA_LANE_UNIT="${LLAMA_CUDA_LANE_UNIT' "$REPO_ROOT/bin/llama-watchdog.sh" \
        || { echo "FAIL: the watchdog no longer derives its lane from LLAMA_CUDA_LANE_UNIT"; return 1; }
    ! grep -qE '^CUDA_UNIT="[^"]+"' "$REPO_ROOT/bin/llama-watchdog.sh" \
        || { echo "FAIL: a hardcoded CUDA_UNIT literal is back in the watchdog"; return 1; }
}

# run-autotune-batch.sh's footer is where a failed row used to disappear: it sliced
# the remaining list from COUNT, so rows that FAILED were dropped from the resume
# line (chunk 2 of the 2026-09-15 re-tune printed "remaining models: 18 27" while 5
# and 7 had failed and still needed doing), and the batch exited 0 on a 2-of-2
# failure, which read as progress.  The footer reads global state, not arguments, so
# its contract can be exercised without a GPU.
@test "gpu-exclusivity: a failed row stays in the resume list, and certifying nothing is not exit 0" {
    awk '/^__rab_footer\(\)/,/^}/' "$REPO_ROOT/scripts/run-autotune-batch.sh" > "$TAC_TEST_TMPDIR/footer.sh"
    grep -q '__rab_footer' "$TAC_TEST_TMPDIR/footer.sh" || return 1

    cat > "$TAC_TEST_TMPDIR/footer-probe.sh" <<'EOS'
set -uo pipefail
source "$1"
export TAC_RESUME_PLAN="$4"
case "$2" in
    failures) MODEL_ARRAY=(5 7 18 27); COUNT=2; TOTAL=4; TUNED_COUNT=0; FAILED_ROWS=(5 7) ;;
    clean)    MODEL_ARRAY=(1 5);       COUNT=1; TOTAL=2; TUNED_COUNT=1; FAILED_ROWS=() ;;
    allfail)  MODEL_ARRAY=(5 7);       COUNT=2; TOTAL=2; TUNED_COUNT=0; FAILED_ROWS=(5 7) ;;
    budget)   MODEL_ARRAY=(5 7);       COUNT=1; TOTAL=2; TUNED_COUNT=0; FAILED_ROWS=(5); HALT_EXIT=4 ;;
    deferred) MODEL_ARRAY=(a b c);     COUNT=3; TOTAL=3; TUNED_COUNT=3; FAILED_ROWS=(); HALT_EXIT=4; _RAB_DEFERRED_ROWS=(d e) ;;
    stall)    MODEL_ARRAY=(5 7);       COUNT=1; TOTAL=2; TUNED_COUNT=0; FAILED_ROWS=(5); HALT_EXIT=3 ;;
esac
__rab_footer "halt" "${3:-0}"
echo "RC=$?"
echo "REMAINING=${REMAINING[*]:-}"
EOS

    # Both failed rows are owed a run, and they must come back in the resume list.
    run bash "$TAC_TEST_TMPDIR/footer-probe.sh" "$TAC_TEST_TMPDIR/footer.sh" failures 0 "$TAC_TEST_TMPDIR/resume.rows"
    [[ "$output" == *"REMAINING=5 7 18 27"* ]]
    [[ "$output" == *"RC=1"* ]]

    # A chunk-cap halt after one good row is a clean exit.
    run bash "$TAC_TEST_TMPDIR/footer-probe.sh" "$TAC_TEST_TMPDIR/footer.sh" clean 0 "$TAC_TEST_TMPDIR/resume.rows"
    [[ "$output" == *"REMAINING=5"* ]]
    [[ "$output" == *"RC=0"* ]]

    # Every row failed: non-zero, and nothing is dropped from the resume list.
    run bash "$TAC_TEST_TMPDIR/footer-probe.sh" "$TAC_TEST_TMPDIR/footer.sh" allfail 0 "$TAC_TEST_TMPDIR/resume.rows"
    [[ "$output" == *"REMAINING=5 7"* ]]
    [[ "$output" == *"RC=1"* ]]

    # The adapter stops carry DIFFERENT codes, because they want opposite handling: a
    # spent cycle budget is 4 (the designed end of one boot's measuring, and the only
    # halt a restart resumes), while a stall with the budget UNSPENT is 3.  docs/llm.md
    # states both as a contract shared with autotune-model.sh.  They were ONE code
    # until 2026-10-15, which is why the boot re-arm could not tell "carry on" from
    # "stop and look", and read the designed halt as a failure.
    run bash "$TAC_TEST_TMPDIR/footer-probe.sh" "$TAC_TEST_TMPDIR/footer.sh" budget 0 "$TAC_TEST_TMPDIR/resume.rows"
    [[ "$output" == *"RC=4"* ]]
    [[ "$output" == *"REMAINING=5 7"* ]]
    run bash "$TAC_TEST_TMPDIR/footer-probe.sh" "$TAC_TEST_TMPDIR/footer.sh" stall 0 "$TAC_TEST_TMPDIR/resume.rows"
    [[ "$output" == *"RC=3"* ]]
    [[ "$output" == *"REMAINING=5 7"* ]]

    # A halt that ARMS A RESTART must leave the boot something to claim.  Until v37 the footer
    # only printed the resume line, and the armed restart woke the resume service with no plan
    # ("nothing to resume"), so the halted row left the campaign silently (measured 2026-11-30).
    rm -f "$TAC_TEST_TMPDIR/resume.rows"
    run bash "$TAC_TEST_TMPDIR/footer-probe.sh" "$TAC_TEST_TMPDIR/footer.sh" budget 1 "$TAC_TEST_TMPDIR/resume.rows"
    [[ "$output" == *"resume plan: $TAC_TEST_TMPDIR/resume.rows"* ]]
    [ -f "$TAC_TEST_TMPDIR/resume.rows" ]
    [ "$(cat "$TAC_TEST_TMPDIR/resume.rows")" = $'5\n7' ]

    # A halt that does NOT restart leaves no plan: an adapter stall wants a person to look, and
    # a plan here would make the next boot replay a row nobody asked it to re-run.
    rm -f "$TAC_TEST_TMPDIR/resume.rows"
    run bash "$TAC_TEST_TMPDIR/footer-probe.sh" "$TAC_TEST_TMPDIR/footer.sh" stall 0 "$TAC_TEST_TMPDIR/resume.rows"
    [ ! -e "$TAC_TEST_TMPDIR/resume.rows" ]

    # Chunk-plan deferred rows join remaining and the plan, even when the
    # halt itself does not restart: they were promised to the next boot.
    rm -f "$TAC_TEST_TMPDIR/resume.rows"
    run bash "$TAC_TEST_TMPDIR/footer-probe.sh" "$TAC_TEST_TMPDIR/footer.sh" deferred 0 "$TAC_TEST_TMPDIR/resume.rows"
    [[ "$output" == *"REMAINING=d e"* ]]
    [[ "$output" == *"RC=4"* ]]
    [ "$(cat "$TAC_TEST_TMPDIR/resume.rows")" = $'d\ne' ]
}

# The two codes above only mean something if the batch ASSIGNS them where it can, so
# this pins the assignment and the discrimination statically — there is no GPU in CI
# and no way to spend a real budget in a unit case.  The row-exit-3 branch is the one
# that matters: a row that spent the budget and a row that stalled BOTH exit 3 from
# autotune-model.sh, so the branch has to ask the LEDGER which one it was.
@test "autotune: a spent budget and an adapter stall are distinct exit codes" {
    local f="$REPO_ROOT/scripts/run-autotune-batch.sh" r="$REPO_ROOT/bin/autotune-resume.sh"
    grep -q 'EXIT_ADAPTER=3' "$f"
    grep -q 'EXIT_BUDGET=4' "$f"
    grep -q 'HALT_EXIT="$EXIT_BUDGET"' "$f"
    grep -q 'HALT_EXIT="$EXIT_ADAPTER"' "$f"
    # The discrimination is the ledger read, never a guess from the row's message.
    grep -q '_cyc_now=$(cuda_cycles)' "$f"
    grep -q '_cyc_now >= CUDA_CYCLE_BUDGET' "$f"
    # CRITERION CHANGE (v7, 2026-10-16 — this is what went red at 2026-10-17 05:11 BST in the
    # pytest bridge, run 20261017T041120Z): the LOOP no longer keys its continuation on the batch's
    # budget code.  Wayne ruled the campaign keeps going while rows are OWED, so what decides is the
    # RE-DERIVED REMAINDER being non-empty, and exit 3 (the adapter stall) is the one code that still
    # stops for a person.  v7 therefore removed `EXIT_BUDGET` from the loop — the constant had no
    # reader left and shellcheck flagged it (SC2034) — keeping its VALUE on `EXIT_PAUSED=4` for the
    # paths that genuinely stop.  The line below used to assert `EXIT_BUDGET=4` against the LOOP,
    # i.e. a constant that is intentionally gone; the BATCH above still owns it, and that half is
    # unchanged.  A case that pins a removed constant cannot disagree with the code it describes —
    # it just goes stale, which is exactly what happened.
    grep -q 'EXIT_ADAPTER=3' "$r"
    grep -q 'EXIT_PAUSED=4' "$r"
    ! grep -q 'EXIT_BUDGET=' "$r"
    grep -q '_rc == EXIT_ADAPTER' "$r"
    grep -q '_after=$(plan_rows' "$r"
    grep -q 'still owed' "$r"
    # And the printed resume line names the WRAPPER: a bare batch launch refuses on
    # VRAM, because nothing suspended the lane (measured 2026-10-13).
    ! grep -q 'run-autotune-batch.sh ${REMAINING' "$f"
}

# The dxgkrnl EOVERFLOW count WARNS, it does not halt (Wayne, 2026-09-15).  It
# tracks host state rather than this batch's activity — 22 events at 18 cycles on
# one boot, 4 events at 20 cycles on the next — so gating on it halted a chunk
# while measuring nothing, at the cost of a WSL restart per row.  The batch's own
# corroboration is MAX_CONSECUTIVE_FAILURES.  Pinned statically because the
# behaviour is "do not halt", which no output assertion can capture directly.
@test "autotune: the dxg health count warns, it does not halt the batch" {
    ! grep -q 'check_wsl_gpu_health' "$REPO_ROOT/scripts/run-autotune-batch.sh"
    grep -q 'wsl_gpu_health_suspect' "$REPO_ROOT/scripts/run-autotune-batch.sh"
    # ...and it must not be a halt reason any more.
    ! grep -qE 'HALT_REASON=.*(degrad|paravirtuali)' "$REPO_ROOT/scripts/run-autotune-batch.sh"
    # The hard stops that remain:
    grep -q 'CONSECUTIVE_FAILURES >= MAX_CONSECUTIVE_FAILURES' "$REPO_ROOT/scripts/run-autotune-batch.sh"
    grep -q 'CUDA_CYCLE_BUDGET' "$REPO_ROOT/scripts/run-autotune-batch.sh"
}

# Signal 2 of gpu-busy.sh identified a resident by the NAME "llama-server" — via
# comm or cmdline — so a process that merely MENTIONED the string was treated as
# ours, and so was a real server from any other build path.  gpu-busy.sh is the
# CUDA lane's start gate, so reading a foreign resident as "ours" reads the card as
# FREE and the watchdog may then put a second server on it — the exact failure the
# card-discipline section exists to prevent.  It now keys on /proc/PID/exe resolved
# against the two sanctioned binaries, the same discriminator the repo settled on
# for the `so` probe.
#
# These drive the extracted foreign_apps_busy() with a stub nvidia-smi, so nothing
# touches the GPU and the "server" is a copy of python3 carrying the right name.
_foreign_apps_fixture() {
    mkdir -p "$TAC_TEST_TMPDIR/bin" "$TAC_TEST_TMPDIR/allowed" "$TAC_TEST_TMPDIR/other"
    # Stand-ins for the two builds: the same binary NAME at different paths — the
    # case a name-based match cannot separate.  python3 stands in for a real server
    # binary (see the note on the `cp` above: `sleep` is a Rust-coreutils multi-call
    # on Ubuntu 26.04 and refuses an unknown argv[0]).
    _python_stand_in "$TAC_TEST_TMPDIR/allowed/llama-server" || return 1
    _python_stand_in "$TAC_TEST_TMPDIR/other/llama-server" || return 1

    cat > "$TAC_TEST_TMPDIR/bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
case "$*" in
    *--query-compute-apps*) printf '%s\n' "${STUB_SMI_PIDS:-}" ;;
    *) printf '0\n' ;;
esac
EOS
    chmod +x "$TAC_TEST_TMPDIR/bin/nvidia-smi"

    printf 'REASONS=()\n' > "$TAC_TEST_TMPDIR/fab.sh"
    # foreign_apps_busy() resolves the two sanctioned binaries through _sanctioned_exes()
    # / _is_sanctioned_exe() — ONE definition shared with the utilisation gate, so the
    # two can never disagree about which residents are ours (2026-10-23). The extraction
    # therefore carries both helpers, in the order the real file defines them.
    awk '/^_sanctioned_exes\(\)/,/^}/'      "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/fab.sh"
    awk '/^_is_sanctioned_exe\(\)/,/^}/'    "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/fab.sh"
    # foreign_apps_busy() skips a resident with no device memory through this helper
    # (43c8c55c), so it has to travel with the extract; missing it made the extract
    # report every resident as foreign ("_is_non_gpu_resident: command not found").
    awk '/^_is_non_gpu_resident\(\)/,/^}/'  "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/fab.sh"
    # ...and the residency FACT that helper now consults (775caef9, 2026-11-16), which
    # made the "no device memory" answer a measured one: the extract died with
    # "_reports_no_device_memory: command not found" — the same defect this block
    # already records for _is_non_gpu_resident.  A helper the copied text CALLS has to
    # travel with it, so the extract is checked for completeness below.
    # _smi is the subject's ONLY route to nvidia-smi: leaving it out of the extract made
    # foreign_apps_busy call an undefined function, which returns 127 and reads as
    # "nvidia-smi-unavailable" — three cases then failed on the wrong reason
    # (measured 2026-12-31, nightly run 52894193322, and reproduced locally).
    awk '/^_smi\(\)/,/^}/'                   "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/fab.sh"
    awk '/^_reports_no_device_memory\(\)/,/^}/' "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/fab.sh"
    awk '/^foreign_apps_busy\(\)/,/^}/'     "$REPO_ROOT/bin/gpu-busy.sh" >> "$TAC_TEST_TMPDIR/fab.sh"
    grep -q 'foreign_apps_busy' "$TAC_TEST_TMPDIR/fab.sh"
    grep -q '_is_sanctioned_exe' "$TAC_TEST_TMPDIR/fab.sh"
    grep -q '_is_non_gpu_resident' "$TAC_TEST_TMPDIR/fab.sh"
    if grep -q '_reports_no_device_memory' "$TAC_TEST_TMPDIR/fab.sh"; then
        grep -q '^_reports_no_device_memory()' "$TAC_TEST_TMPDIR/fab.sh" \
            || { echo "the extract CALLS _reports_no_device_memory but does not define it"; return 1; }
    fi

    cat > "$TAC_TEST_TMPDIR/fab-probe.sh" <<'EOS'
set -uo pipefail
source "$1"
if foreign_apps_busy; then echo "BUSY ${REASONS[*]}"; else echo FREE; fi
EOS
}

@test "gpu-exclusivity: a same-named server from another build path is FOREIGN" {
    _foreign_apps_fixture
    "$TAC_TEST_TMPDIR/other/llama-server" -c 'import time; time.sleep(30)' &
    local spid=$!
    _bg "$spid"
    run env PATH="$TAC_TEST_TMPDIR/bin:$PATH" \
        LLAMA_CUDA_SERVER_BIN="$TAC_TEST_TMPDIR/allowed/llama-server" \
        LLAMA_XE_SERVER_BIN="$TAC_TEST_TMPDIR/absent/llama-server" \
        STUB_SMI_PIDS="$spid" \
        bash "$TAC_TEST_TMPDIR/fab-probe.sh" "$TAC_TEST_TMPDIR/fab.sh"
    kill "$spid" 2>/dev/null || true
    [[ "$output" == BUSY*"foreign-app pid=$spid"* ]] \
        || { echo "expected BUSY for $spid, got: $output"; return 1; }
    [[ "$output" == *"exe=$TAC_TEST_TMPDIR/other/llama-server"* ]] \
        || { echo "reason did not name the exe: $output"; return 1; }
}

@test "gpu-exclusivity: the sanctioned CUDA binary is skipped, not reported" {
    _foreign_apps_fixture
    "$TAC_TEST_TMPDIR/allowed/llama-server" -c 'import time; time.sleep(30)' &
    local spid=$!
    _bg "$spid"
    run env PATH="$TAC_TEST_TMPDIR/bin:$PATH" \
        LLAMA_CUDA_SERVER_BIN="$TAC_TEST_TMPDIR/allowed/llama-server" \
        LLAMA_XE_SERVER_BIN="$TAC_TEST_TMPDIR/absent/llama-server" \
        STUB_SMI_PIDS="$spid" \
        bash "$TAC_TEST_TMPDIR/fab-probe.sh" "$TAC_TEST_TMPDIR/fab.sh"
    kill "$spid" 2>/dev/null || true
    [[ "$output" == "FREE" ]] || { echo "expected FREE, got: $output"; return 1; }
}

@test "gpu-exclusivity: a mere mention of llama-server in argv is FOREIGN" {
    _foreign_apps_fixture
    # argv[0] is "llama-server" but the executable is python3 (a foreign binary). The
    # old comm/cmdline match skipped precisely this, which is how a mention hid a real
    # resident.  `sleep` cannot be the executable here: on Ubuntu 26.04 it is a
    # Rust-coreutils multi-call that refuses an unknown argv[0] and would die at once.
    bash -c 'exec -a llama-server python3 -c "import time; time.sleep(30)"' &
    local spid=$!
    _bg "$spid"
    run env PATH="$TAC_TEST_TMPDIR/bin:$PATH" \
        LLAMA_CUDA_SERVER_BIN="$TAC_TEST_TMPDIR/allowed/llama-server" \
        LLAMA_XE_SERVER_BIN="$TAC_TEST_TMPDIR/absent/llama-server" \
        STUB_SMI_PIDS="$spid" \
        bash "$TAC_TEST_TMPDIR/fab-probe.sh" "$TAC_TEST_TMPDIR/fab.sh"
    kill "$spid" 2>/dev/null || true
    [[ "$output" == BUSY*"foreign-app pid=$spid"* ]] \
        || { echo "a mention must not hide a resident, got: $output"; return 1; }
}

@test "gpu-exclusivity: signal 2 matches on exe, and keeps the embedding-worker exception" {
    ! grep -q '\*llama-server\*) continue' "$REPO_ROOT/bin/gpu-busy.sh"
    grep -q 'readlink -f "/proc/\$pid/exe"' "$REPO_ROOT/bin/gpu-busy.sh"
    grep -q 'LLAMA_CUDA_SERVER_BIN' "$REPO_ROOT/bin/gpu-busy.sh"
    grep -q 'LLAMA_XE_SERVER_BIN' "$REPO_ROOT/bin/gpu-busy.sh"
    grep -q 'memory-core-local-embedding-worker' "$REPO_ROOT/bin/gpu-busy.sh"
}

# A bench case that ERRORS is not data.  spec-decode-bench.sh coerced a curl
# failure, a dead server and an empty generation alike to delivered=0 / tps=0 and
# ground on through every remaining prompt — the calme probe's failure mode, and
# the opposite of Wayne's bench rule (stop after 2 consecutive failures, then
# fix).  Pinned statically because the point IS the guard's existence and its
# default, which no output assertion can capture without standing up a server;
# the abort itself was verified against a stub returning empty generations
# (exit 3 after two cases, and the full set with --max-consecutive-errors 0).
@test "bench: the spec-decode bench stops after 2 consecutive case errors" {
    local f="$REPO_ROOT/scripts/spec-decode-bench.sh"
    grep -q 'MAX_CONSECUTIVE_ERRORS=2' "$f"
    grep -q -- '--max-consecutive-errors' "$f"
    # Each error class is classified rather than coerced to zero.
    grep -q 'empty generation (completion_tokens = 0)' "$f"
    grep -q 'empty response body' "$f"
    grep -q 'request failed (curl exit' "$f"
    # The abort is loud and carries its own exit code.
    grep -q 'ABORTED after' "$f"
    grep -q 'exit 3' "$f"
    # ...and the silent coercion that hid all of it must be gone.
    ! grep -q 'completion_tokens // 0' "$f"
}

# The TRAINING runner (card UBC-GRPO-002) is the sibling of bench-timeout-runner.sh.
# It claims the card on the SAME lock the bench/autotune path uses, so a training run
# is a holder class of ONE authority rather than a second rule (Wayne's call,
# 2026-09-26, on UBC-GRPO-001; the audit doc's own words are "Training must register as
# a known tenant, exactly as a bench does").  These three cases pin the properties that
# make that safe.  None needs a GPU or a trainer: the command is `sleep` and the clear
# script is stubbed, so the VRAM-release path is exercised without probing the live card.
@test "train-runner: it claims the card, and removes the lock file on exit" {
    command -v flock >/dev/null || skip "flock unavailable"
    local lock="$TAC_TEST_TMPDIR/train.lock" log="$TAC_TEST_TMPDIR/train.log"
    run "$REPO_ROOT/bin/train-timeout-runner.sh" -l "$log" -L "$lock" sleep 1
    [ "$status" -eq 0 ]
    # bin/gpu-busy.sh's signal 4 reads the lock's EXISTENCE, so a leftover file would
    # read as "card busy" forever; tools/clean-orphans.sh covers only a SIGKILLed run.
    [ ! -e "$lock" ]
    grep -q "card claimed: lock=$lock" "$log"
    grep -q "card lock released" "$log"
}

@test "train-runner: a second tenant is refused, not queued behind" {
    command -v flock >/dev/null || skip "flock unavailable"
    local lock="$TAC_TEST_TMPDIR/train2.lock" log="$TAC_TEST_TMPDIR/train2.log"
    # The flock lives on <lock>.mutex; $lock is the PID marker the probes read.
    { flock -x 9; sleep 5; } 9>"$lock.mutex" &
    local holder=$!
    _bg "$holder"
    sleep 1
    run env LLM_BENCH_LOCK_WAIT_SECONDS=1 "$REPO_ROOT/bin/train-timeout-runner.sh" \
        -l "$log" -L "$lock" sleep 1
    [ "$status" -eq 3 ]
    grep -q "already claimed" "$log"
    kill "$holder" 2>/dev/null || true
    wait "$holder" 2>/dev/null || true
}

@test "train-runner: a timeout exits 124, and a trainer crash is propagated" {
    local log="$TAC_TEST_TMPDIR/train3.log"
    run "$REPO_ROOT/bin/train-timeout-runner.sh" -l "$log" \
        -L "$TAC_TEST_TMPDIR/train3.lock" -T 2 -k 2 -c /bin/true sleep 33
    [ "$status" -eq 124 ]
    grep -q "TIMED OUT" "$log"
    [ ! -e "$TAC_TEST_TMPDIR/train3.lock" ]

    # A crash runs the clear script ONCE, reports its REAL status, then propagates the
    # trainer's code.  /bin/false stands in so the live card is never probed.
    run "$REPO_ROOT/bin/train-timeout-runner.sh" -l "$log" \
        -L "$TAC_TEST_TMPDIR/train3b.lock" -c /bin/false sh -c "exit 3"
    [ "$status" -eq 3 ]
    grep -q "VRAM release FAILED (rc 1)" "$log"
}

# Signal 3's TRAINING class (card UBC-GRPO-001).  A registered training run holds the
# bench lock AND is a CUDA resident, so the class is probed FIRST - otherwise the
# foreign-app probe answers "an unknown app holds the card" about a declared tenant.
# The end-to-end case is the one that matters: the mechanism is a PROCESS IDENTITY, and
# only running it says whether the identity is read or merely the name.
@test "gpu-exclusivity: a running training tenant is named, not read as a foreign app" {
    local lock="$TAC_TEST_TMPDIR/tenant.lock" log="$TAC_TEST_TMPDIR/tenant.log"
    # A real tenant is never a child of the harness, and gpu-busy.sh suppresses a
    # workload whose ancestry contains bats (tests/unit/61) — a test-started benchmark
    # is not a tenant.  Reparent the runner so the probe has a genuinely foreign
    # tenant to name; a plain `… &` here would be suppressed and prove nothing.
    _detach "$TAC_TEST_TMPDIR/tenant.pid" "$REPO_ROOT/bin/train-timeout-runner.sh" \
        -l "$log" -L "$lock" sleep 6 \
        || { echo "could not start a detached training tenant"; return 1; }
    local runner
    runner=$(cat "$TAC_TEST_TMPDIR/tenant.pid")
    sleep 2
    run "$REPO_ROOT/bin/gpu-busy.sh" --json
    _bg_reap "$runner"
    [ "$status" -eq 1 ]
    [[ "$output" == *'"declared:training'* ]]
}

@test "gpu-exclusivity: the training class is probed first, and names an artefact" {
    local body
    body=$(awk '/^busy\(\)/,/^}/' "$REPO_ROOT/bin/gpu-busy.sh")
    # First in the chain, and continued by a backslash: a tenant is a CUDA resident too,
    # so anything ahead of it would name the tenant as something else.
    [[ "$body" == *"training_tenant_busy \\"* ]]
    # The class names the runner artefact the training path actually executes...
    grep -q 'train-timeout-runner' "$REPO_ROOT/bin/gpu-busy.sh"
    # ...and never a bare word like "grpo" or "unsloth": that is the 2026-09-15
    # false-BUSY shape this file's header records, and a false BUSY stops a lane.
    ! grep -qE "'(grpo|unsloth)" "$REPO_ROOT/bin/gpu-busy.sh"
}

# "Exactly as a bench does" includes refusing when ANOTHER agent's run owns the card:
# the bench (11e:960) and the autotune batch (run-autotune-batch.sh:184/210) both refuse
# on the investigator's GPU flock, and without this a training run would become a second
# consumer on a 4 GB card.  Simulated with INVESTIGATOR_GPU_LOCK at a held test path, so
# the live lock and the live card are untouched.
@test "train-runner: it refuses when another agent's run owns the card" {
    command -v flock >/dev/null || skip "flock unavailable"
    local inv="$TAC_TEST_TMPDIR/inv.lock" log="$TAC_TEST_TMPDIR/inv-runner.log"
    local own="$TAC_TEST_TMPDIR/inv-own.lock"
    { flock -x 9; sleep 5; } 9>"$inv" &
    local holder=$!
    _bg "$holder"
    sleep 1
    run env INVESTIGATOR_GPU_LOCK="$inv" "$REPO_ROOT/bin/train-timeout-runner.sh" \
        -l "$log" -L "$own" sleep 1
    [ "$status" -eq 4 ]
    grep -q "refusing to become a second consumer" "$log"
    # The console-side lock was never taken, so nothing is left behind and no cleanup
    # (which probes the card) can have run.
    [ ! -e "$own" ]
    kill "$holder" 2>/dev/null || true
    wait "$holder" 2>/dev/null || true
}

@test "train-runner: an UNHELD investigator lock file is not a refusal" {
    # Existence-gated on purpose: `flock -n` also fails on a MISSING path, so reading a
    # failed probe as "held" would refuse on a box that never took the lock.
    printf '12345\n' > "$TAC_TEST_TMPDIR/inv-idle.lock"
    run env INVESTIGATOR_GPU_LOCK="$TAC_TEST_TMPDIR/inv-idle.lock" \
        "$REPO_ROOT/bin/train-timeout-runner.sh" -l "$TAC_TEST_TMPDIR/idle.log" \
        -L "$TAC_TEST_TMPDIR/idle-own.lock" sleep 1
    [ "$status" -eq 0 ]
}

# Card UBC-GRPO-002's console-side acceptance: a long training run must be VISIBLE —
# `oc health` shows it, and the console can tell a live run from a stale lock ("a
# stuck lane").  The identity is __llm_train_lane_holder in 11d-llm-gpu.sh: the
# EXECUTING runner artefact, the same rule bin/gpu-busy.sh uses for the watchdog.
# End-to-end through the real runner, because the identity is a PROCESS property and
# only running it says whether the identity is read or merely the name.
@test "train-lane: the holder helper names an executing runner, and only while it runs" {
    local lock="$TAC_TEST_TMPDIR/lane.lock" log="$TAC_TEST_TMPDIR/lane.log"
    "$REPO_ROOT/bin/train-timeout-runner.sh" -l "$log" -L "$lock" sleep 8 &
    local runner=$!
    _bg "$runner"
    sleep 1
    run bash -c 'source "$1"; __llm_train_lane_holder' bash "$MODULE"
    [[ "$status" -eq 0 ]] || { echo "the running tenant must be named, got: $output"; return 1; }
    [[ "$output" == *"$runner"* ]] || { echo "want pid $runner, got: $output"; return 1; }

    kill "$runner" 2>/dev/null || true
    wait "$runner" 2>/dev/null || true
    # After it exits the lane is empty: a leftover lock file is NOT a tenant, which is
    # exactly the distinction the health row exists to make.
    run bash -c 'source "$1"; __llm_train_lane_holder' bash "$MODULE"
    [[ "$status" -ne 0 ]]
    [ -z "$output" ]
}

# The false-BUSY shape bin/gpu-busy.sh records three times: a READER (a `tail -f`, a
# `grep`) that merely names the artefact is not executing it.  Here a false positive
# would refuse a bench run on a free card, so only an INTERPRETER's argv counts.
@test "train-lane: a mere mention of the runner is not a tenant" {
    tail -f "$REPO_ROOT/bin/train-timeout-runner.sh" >/dev/null 2>&1 &
    local _reader=$!
    _bg "$_reader"
    # A shell whose -c body names the file: one argv element, with a space in it.
    bash -c 'while :; do sleep 1; done' "cat $REPO_ROOT/bin/train-timeout-runner.sh" &
    local _mentioner=$!
    _bg "$_mentioner"
    sleep 0.5
    run bash -c 'source "$1"; __llm_train_lane_holder' bash "$MODULE"
    kill "$_reader" "$_mentioner" 2>/dev/null || true
    wait "$_reader" "$_mentioner" 2>/dev/null || true
    [[ "$status" -ne 0 ]]
    [ -z "$output" ]
}

# The console read (11d) and the watchdog read (gpu-busy, standalone) must name the
# SAME tenant, or the health view and the exclusivity check disagree about the card.
# Two copies are deliberate — the module tree cannot source the standalone script — so
# this pins them together, exactly as the investigator-lock path is pinned.
@test "train-lane: the console and gpu-busy agree on the runner identity" {
    local m="$REPO_ROOT/scripts/11d-llm-gpu.sh" g="$REPO_ROOT/bin/gpu-busy.sh"
    grep -q 'train-timeout-runner\.sh' "$m"
    grep -q 'train-timeout-runner\.sh' "$g"
    # The interpreter gate: only an interpreter carries the script path in argv.
    local interp='bash|sh|dash|zsh|ksh|ash|busybox'
    grep -qF "$interp" "$m"
    grep -qF "$interp" "$g"
    # Exported, so the console module tree (and run-autotune-batch.sh) can call it.
    grep -q '__llm_train_lane_holder' "$m"
}

# The autotune batch is the console's other heavy job on the same 4 GB card.  It must
# consult the lane read (not a bare lock test — a stale file must not refuse) and halt
# with the lane NAMED, so the footer prints a real resume command.
@test "train-lane: the autotune batch halts on a training run, and names it" {
    local f="$REPO_ROOT/scripts/run-autotune-batch.sh"
    grep -q '__llm_train_lane_holder' "$f"
    grep -q 'GPU held by a TRAINING run (pid ' "$f"
    grep -q 'bin/train-timeout-runner.sh' "$f"
}

# `oc health`'s row: RUNNING names the tenant pid and its age, HELD reports a lock
# with no tenant (another lane, or a stale file — the "stuck lane"), IDLE is neither.
# Driven with a stub lookup so all three states are exercised without a GPU.
@test "train-lane: oc health reports the lane, and tells a stale lock from a live run" {
    local f="$REPO_ROOT/scripts/09e-oc-health.sh"
    awk '/^function __oc_train_lane\(\)/,/^}/' "$f" > "$TAC_TEST_TMPDIR/lane.sh"
    grep -q '__oc_train_lane' "$TAC_TEST_TMPDIR/lane.sh" || return 1
    # It must also be WIRED, in both oc-health branches (a row in only one is the
    # defect this file's own header records for the other watches).
    [ "$(grep -c '__oc_train_lane$' "$f")" -ge 2 ]

    cat > "$TAC_TEST_TMPDIR/lane-probe.sh" <<'EOS'
set -uo pipefail
C_Highlight=""; C_Warning=""; C_Dim=""
__tac_info() { printf '%s %s\n' "$1" "$2"; }
__llm_train_lane_holder() { [[ -n "${STUB_HOLDER:-}" ]] && printf '%s\n' "$STUB_HOLDER"; }
source "$1"
__oc_train_lane
EOS

    run env STUB_HOLDER="$$" LLM_BENCH_LOCK_FILE="$TAC_TEST_TMPDIR/run.lock" \
        bash "$TAC_TEST_TMPDIR/lane-probe.sh" "$TAC_TEST_TMPDIR/lane.sh"
    [[ "$output" == *"Training lane [RUNNING pid=$$"* ]] || { echo "got: $output"; return 1; }

    : > "$TAC_TEST_TMPDIR/held.lock"
    run env STUB_HOLDER="" LLM_BENCH_LOCK_FILE="$TAC_TEST_TMPDIR/held.lock" \
        bash "$TAC_TEST_TMPDIR/lane-probe.sh" "$TAC_TEST_TMPDIR/lane.sh"
    [[ "$output" == *"HELD by another lane"* ]] || { echo "got: $output"; return 1; }

    run env STUB_HOLDER="" LLM_BENCH_LOCK_FILE="$TAC_TEST_TMPDIR/none.lock" \
        bash "$TAC_TEST_TMPDIR/lane-probe.sh" "$TAC_TEST_TMPDIR/lane.sh"
    [[ "$output" == *"Training lane [IDLE]"* ]] || { echo "got: $output"; return 1; }
}

# ─────────────────────────────────────────────────────────────────────────────
# A declared lane that HOLDS the CUDA card must be stood down for a baseline
# ─────────────────────────────────────────────────────────────────────────────
# __llm_kill_cuda_llama_servers SPARES every unit in LLAMA_LANE_SPECS — correct for a
# sweep (a managed unit must never be reaped by a name sweep), and fatal for the
# autotune's VRAM baseline on a box whose declared lane IS a CUDA lane.  Measured
# 2026-11-02: `model autotune 2` refused with "28099 MiB still held" while
# llama-cuda-qwen3coder-30b-chat.service served :18087 at -ngl 99, and the message
# named no holder.  The deliberate stand-down is __llm_stand_down_cuda_lanes.
@test "lane stand-down: a lane holding CUDA memory is stopped; a non-CUDA lane is left alone" {
    local sb="$TAC_TEST_TMPDIR/lane-standdown"
    mkdir -p "$sb/bin"
    awk '/^function __llm_stand_down_cuda_lanes\(\)/,/^}/' "$MODULE" > "$sb/lane.sh"
    grep -q '__llm_stand_down_cuda_lanes' "$sb/lane.sh" || { echo "helper not found"; return 1; }

    # Stub nvidia-smi: the compute-apps list is EMPTY with rc 0 — the reading this box
    # actually returns (measured 2026-11-08: no rows at 32,331 MiB used).  Attribution
    # comes from __llm_cuda_server_pids, which falls back to /proc/PID/exe; a helper that
    # keyed on the compute-apps list alone stood nothing down and silently no-oped, which
    # is the defect these tests exist for.
    cat > "$sb/bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
case "$*" in
    *query-compute-apps*) exit 0 ;;
    *) exit 1 ;;
esac
EOS
    # Stub systemctl: --user is-active/show/stop, with stop recorded and honoured.
    cat > "$sb/bin/systemctl" <<'EOS'
#!/usr/bin/env bash
unit="${@: -1}"
case "$*" in
    *"is-active"*)
        grep -qx "$unit" "$STOP_LOG" 2>/dev/null && exit 3
        [[ "$unit" == "llama-cuda-qwen3coder-30b-chat.service" || "$unit" == "llama-xe-embeddinggemma-embed.service" ]] || exit 3
        exit 0 ;;
    *"show -p MainPID"*)
        case "$unit" in
            *qwen3coder*) printf '4242\n' ;;
            *) printf '7777\n' ;;
        esac ;;
    *"stop"*) printf '%s\n' "$unit" >> "$STOP_LOG" ;;
esac
exit 0
EOS
    chmod +x "$sb/bin/nvidia-smi" "$sb/bin/systemctl"
    : > "$sb/stopped"

    cat > "$sb/probe.sh" <<'EOS'
set -uo pipefail
C_Warning=""
__tac_info() { printf '%s %s\n' "$1" "$2"; }
__llm_gpu_foreign_owner() { return 1; }
# Only the CUDA lane's MainPID (4242) is resident; the Xe lane's (7777) is not in the set.
__llm_cuda_server_pids() { printf '4242\n'; }
source "$1"
__llm_stand_down_cuda_lanes
EOS

    run env PATH="$sb/bin:$PATH" STOP_LOG="$sb/stopped" \
        TAC_ALLOW_TEST_STANDDOWN=1 \
        LLAMA_LANE_SPECS=$'llama-cuda-qwen3coder-30b-chat.service|18087\nllama-xe-embeddinggemma-embed.service|18080' \
        bash "$sb/probe.sh" "$sb/lane.sh"
    [[ "$status" -eq 0 ]] || { echo "status=$status out=$output"; return 1; }
    # The CUDA lane was stopped ...
    grep -qx 'llama-cuda-qwen3coder-30b-chat.service' "$sb/stopped" || { echo "cuda lane not stopped: $output"; return 1; }
    # ... the Xe lane, which holds no CUDA memory, was NOT ...
    ! grep -qx 'llama-xe-embeddinggemma-embed.service' "$sb/stopped"
    # ... and the operator is told which unit and how much it released.
    [[ "$output" == *"stopped llama-cuda-qwen3coder-30b-chat.service"* ]] || { echo "out: $output"; return 1; }
}

# The embedding lane is always-on: it backs memory search, and its ~0.5 GB is inside the
# baseline tolerance.  Standing it down to chase the last few hundred MiB would break a
# different subsystem for no measurement gain.
@test "lane stand-down: an always-on lane in LLAMA_LANE_KEEP_UNITS is left serving" {
    local sb="$TAC_TEST_TMPDIR/lane-keep"
    mkdir -p "$sb/bin"
    awk '/^function __llm_stand_down_cuda_lanes\(\)/,/^}/' "$MODULE" > "$sb/lane.sh"
    cat > "$sb/bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
printf '4242, [N/A]\n'
EOS
    cat > "$sb/bin/systemctl" <<'EOS'
#!/usr/bin/env bash
unit="${@: -1}"
case "$*" in
    *"is-active"*) exit 0 ;;
    *"show -p MainPID"*) printf '4242\n' ;;
    *"stop"*) printf '%s\n' "$unit" >> "$STOP_LOG" ;;
esac
exit 0
EOS
    chmod +x "$sb/bin/nvidia-smi" "$sb/bin/systemctl"
    : > "$sb/stopped"
    cat > "$sb/probe.sh" <<'EOS'
set -uo pipefail
C_Warning=""
__tac_info() { printf '%s %s\n' "$1" "$2"; }
__llm_gpu_foreign_owner() { return 1; }
__llm_cuda_server_pids() { printf '4242\n'; }
source "$1"
__llm_stand_down_cuda_lanes
EOS
    run env PATH="$sb/bin:$PATH" STOP_LOG="$sb/stopped" \
        LLAMA_LANE_SPECS='llama-cuda-qwen3embedding-embed.service|18080' \
        LLAMA_LANE_KEEP_UNITS='llama-cuda-qwen3embedding-embed.service' \
        bash "$sb/probe.sh" "$sb/lane.sh"
    [[ "$status" -eq 0 ]]
    [ ! -s "$sb/stopped" ] || { echo "evicted an always-on lane: $(cat "$sb/stopped")"; return 1; }
}

# The whole point of the sweep's sparing is that a FOREIGN run's card is not ours.
# The stand-down must keep that rule, or it becomes the evictor the exclusivity
# bridge exists to prevent.
@test "lane stand-down: a foreign owner's card is never evicted" {
    local sb="$TAC_TEST_TMPDIR/lane-standdown-foreign"
    mkdir -p "$sb/bin"
    awk '/^function __llm_stand_down_cuda_lanes\(\)/,/^}/' "$MODULE" > "$sb/lane.sh"
    cat > "$sb/bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
printf '4242, 28099\n'
EOS
    cat > "$sb/bin/systemctl" <<'EOS'
#!/usr/bin/env bash
unit="${@: -1}"
case "$*" in
    *"is-active"*) exit 0 ;;
    *"show -p MainPID"*) printf '4242\n' ;;
    *"stop"*) printf '%s\n' "$unit" >> "$STOP_LOG" ;;
esac
exit 0
EOS
    chmod +x "$sb/bin/nvidia-smi" "$sb/bin/systemctl"
    : > "$sb/stopped"
    cat > "$sb/probe.sh" <<'EOS'
set -uo pipefail
C_Warning=""
__tac_info() { printf '%s %s\n' "$1" "$2"; }
# warn() is defined in the module at scripts/11d-llm-gpu.sh:617, but awk extracts ONLY
# __llm_stand_down_cuda_lanes, so the harness had no warn and the function's first
# statement died with "warn: command not found" - the refusal message never printed and
# the assertion below failed for want of a definition, not for want of the behaviour.
warn() { printf '%s\n' "$*" >&2; }
__llm_gpu_foreign_owner() { return 0; }
__llm_gpu_lock_holder() { printf '999\n'; }
source "$1"
__llm_stand_down_cuda_lanes
EOS
    run env PATH="$sb/bin:$PATH" STOP_LOG="$sb/stopped" \
        LLAMA_LANE_SPECS='llama-cuda-qwen3coder-30b-chat.service|18087' \
        bash "$sb/probe.sh" "$sb/lane.sh"
    [[ "$status" -eq 0 ]]
    [ ! -s "$sb/stopped" ] || { echo "STOPPED a foreign run's lane: $(cat "$sb/stopped")"; return 1; }
    [[ "$output" == *"card owned by another run"* ]] || { echo "out: $output"; return 1; }
}

# A declared lane whose server is NOT resident holds no memory to release, so the
# stand-down must leave it alone: stopping a unit nobody is serving is a state change
# with no measurement behind it.  Catches: an empty resident set read as "everything is
# CUDA" (which is what an empty case-pattern match would do).
@test "lane stand-down: a declared lane that is not resident is left serving" {
    local sb="$TAC_TEST_TMPDIR/lane-not-resident"
    mkdir -p "$sb/bin"
    awk '/^function __llm_stand_down_cuda_lanes\(\)/,/^}/' "$MODULE" > "$sb/lane.sh"
    cat > "$sb/bin/nvidia-smi" <<'EOS'
#!/usr/bin/env bash
case "$*" in
    *query-compute-apps*) exit 0 ;;
    *) exit 1 ;;
esac
EOS
    cat > "$sb/bin/systemctl" <<'EOS'
#!/usr/bin/env bash
unit="${@: -1}"
case "$*" in
    *"is-active"*) exit 0 ;;
    *"show -p MainPID"*) printf '4242\n' ;;
    *"stop"*) printf '%s\n' "$unit" >> "$STOP_LOG" ;;
esac
exit 0
EOS
    chmod +x "$sb/bin/nvidia-smi" "$sb/bin/systemctl"
    : > "$sb/stopped"
    cat > "$sb/probe.sh" <<'EOS'
set -uo pipefail
C_Warning=""
__tac_info() { printf '%s %s\n' "$1" "$2"; }
__llm_gpu_foreign_owner() { return 1; }
# No resident CUDA server at all.
__llm_cuda_server_pids() { return 0; }
source "$1"
__llm_stand_down_cuda_lanes
EOS
    run env PATH="$sb/bin:$PATH" STOP_LOG="$sb/stopped" \
        LLAMA_LANE_SPECS='llama-cuda-qwen3coder-30b-chat.service|18087' \
        bash "$sb/probe.sh" "$sb/lane.sh"
    [[ "$status" -eq 0 ]]
    [ ! -s "$sb/stopped" ] || { echo "stopped a lane that was not resident: $(cat "$sb/stopped")"; return 1; }
}

# Attribution now reaches the live lane through /proc/PID/exe, so a canned run that
# selected this path would stop the operator's serving lane — the incident v103 recorded
# for the suspend hold.  Catches: the guard being dropped from the stand-down.
@test "lane stand-down: a selftest never stands a live lane down" {
    local sb="$TAC_TEST_TMPDIR/lane-selftest"
    mkdir -p "$sb/bin"
    awk '/^function __llm_stand_down_cuda_lanes\(\)/,/^}/' "$MODULE" > "$sb/lane.sh"
    cat > "$sb/bin/systemctl" <<'EOS'
#!/usr/bin/env bash
case "$*" in
    *"stop"*) printf '%s\n' "${@: -1}" >> "$STOP_LOG" ;;
esac
exit 0
EOS
    chmod +x "$sb/bin/systemctl"
    : > "$sb/stopped"
    cat > "$sb/probe.sh" <<'EOS'
set -uo pipefail
C_Warning=""
__tac_info() { printf '%s %s\n' "$1" "$2"; }
warn() { printf '%s\n' "$*" >&2; }
__llm_gpu_foreign_owner() { return 1; }
__llm_cuda_server_pids() { printf '4242\n'; }
source "$1"
__llm_stand_down_cuda_lanes
EOS
    run env PATH="$sb/bin:$PATH" STOP_LOG="$sb/stopped" AUTOTUNE_SELFTEST=1 \
        LLAMA_LANE_SPECS='llama-cuda-qwen3coder-30b-chat.service|18087' \
        bash "$sb/probe.sh" "$sb/lane.sh"
    [[ "$status" -eq 0 ]]
    [ ! -s "$sb/stopped" ] || { echo "a selftest stopped a lane: $(cat "$sb/stopped")"; return 1; }
    [[ "$output" == *"selftest — not standing any lane down"* ]] || { echo "out: $output"; return 1; }
}

# ------------------------------------------------------------------------------
# v31: a marker whose owner is GONE must be CLEARED by the reader, not left
# behind to log forever. Measured 2026-11-15: pid 3495129 was long dead and the
# watchdog logged the same "NOT HELD" line 25 times in one night, because every
# caller only READS. The acquire path overwrote on takeover, so the file survived
# exactly where nothing took over — the case with no other cleaner.
# ------------------------------------------------------------------------------

@test "suspend: a marker whose owner is GONE is cleared, not left to log forever (v31)" {
    local f="$TAC_TEST_TMPDIR/suspend.stale"
    printf '%s\n' 999999 > "$f"        # a pid that cannot exist
    run bash "$TAC_TEST_TMPDIR/probe.sh" "$BATS_TEST_DIRNAME/../../bin/_tac-bin-lib.sh" \
        "_tac_suspend_held_at $f"
    # call it directly instead, since the helper takes an argument
    run bash -c "set -uo pipefail; source '$BATS_TEST_DIRNAME/../../bin/_tac-bin-lib.sh'; _tac_suspend_held '$f'"
    [ "$status" -eq 1 ]
    [[ "$output" == *"cleared the stale marker"* ]]
    [ ! -e "$f" ]                      # THE assertion: the file is gone
}

@test "suspend: a LIVE holder's marker is NEVER deleted (v31 falsification)" {
    # The dangerous direction: an unconditional rm would drop a live hold and the
    # watchdog would restart a lane somebody is still measuring on.
    local f="$TAC_TEST_TMPDIR/suspend.live"
    printf '%s\n' $$ > "$f"
    run bash -c "set -uo pipefail; source '$BATS_TEST_DIRNAME/../../bin/_tac-bin-lib.sh'; _tac_suspend_held '$f'"
    [ "$status" -eq 0 ]
    [ -e "$f" ]
    [ "$(cat "$f")" = "$$" ]
}
