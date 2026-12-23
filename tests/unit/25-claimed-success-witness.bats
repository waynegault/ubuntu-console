#!/usr/bin/env bats
# ==============================================================================
# Unit — CLAIMED-SUCCESS-WITNESS-001: the read-back witnesses, the stale-cache
#        marker at the surface, and the injected-failure cases that make both real.
# ==============================================================================
# Three things this file proves, none of which was previously provable:
#
#   1. `model use` cannot print "ONLINE" for an active-model state it did not
#      record, and `model stop` cannot print "[STOPPED]" for a server that is still
#      running or a port that is still bound (item 1 — the read-back witnesses).
#      The witnesses themselves are exercised for real; the end-to-end cases drive
#      the shipped functions with the effect INJECTED as failed (the state file
#      removed, the port held by a listener, the server never answering).
#   2. A cached value that the dashboard renders as current says so when it is not
#      (item 2): the age marker is produced by the real render, not just by the
#      helper.
#   3. tools/check-contracts.sh verifies the AUTHORED witnesses (item 1's contract
#      half) — a missing file, a symbol that is not a function there, or a witness
#      nothing calls all fail; an exemption must carry a reason.
#
# Hermetic: every case stubs the killers and the card probes and points the state
# files at $BATS_TEST_TMPDIR.  Two deliberate exceptions, both read-only: the real
# `ss` (so "is the port bound?" is a fact about the box, not a stub) and — in the
# render case — the real module code, with every getter that would query the live
# box replaced by a stub.  The one thing this file must never do is kill a
# process: `__llm_server_stop` would take the LIVE fleet lanes (:18081/:18083/
# :18084/:18085) with it, which is why it is stubbed in every case below.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
CHECKER="$REPO_ROOT/tools/check-contracts.sh"

setup_file() {
    export SANDBOX
    SANDBOX="$(mktemp -d)"

    # A real listener, so "the port is bound" needs no mock.  Bound only in the
    # cases that ask for it; killed in teardown.
    cat > "$SANDBOX/listen.py" <<'PY'
import socket, sys, time
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", int(sys.argv[1])))
s.listen(1)
time.sleep(60)
PY
}

teardown_file() {
    rm -rf "${SANDBOX:-/tmp/bats-noop}"
}

setup() {
    mkdir -p "$SANDBOX/state"
    export TAC_CACHE_DIR="$SANDBOX/state"
    export ACTIVE_LLM_FILE="$SANDBOX/state/active_llm"
    export LLM_TPS_CACHE="$SANDBOX/state/last_tps"
    export LLM_LOG_FILE="$SANDBOX/state/llama-server.log"
    export LLM_KEEPER_DIR="$SANDBOX/state/keepers"
    export LLM_BENCH_LOCK_FILE="$SANDBOX/state/llm-bench.lock"
    export LLM_AUTOTUNE_LOCK_FILE="$SANDBOX/state/llm-autotune.lock"
    # `model stop` reaps every PID file in this directory.  Sandbox it: otherwise
    # the cases had to SKIP whenever the operator had a live `model use` session.
    export LLM_MODELSHELL_PID_DIR="$SANDBOX/state/modelshell"
    mkdir -p "$LLM_MODELSHELL_PID_DIR"
    export LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$SANDBOX/state/cuda.suspend"
    export LLM_PORT="$(_free_port)"
    rm -f "$ACTIVE_LLM_FILE" "$LLM_TPS_CACHE" "$SANDBOX/state/gpu_check.json" 2>/dev/null || true
    LISTENER_PID=""
    FIXTURE_BACKEND_PID=""
}

teardown() {
    [[ -n "${LISTENER_PID:-}" ]] && kill "$LISTENER_PID" 2>/dev/null || true
    # Best-effort, and written as an `if` rather than `kill … || true` so a pid that
    # has already exited is a condition, not a swallowed failure.
    if [[ -n "${FIXTURE_BACKEND_PID:-}" ]]; then
        kill "$FIXTURE_BACKEND_PID" 2>/dev/null
    fi
    rm -f "$SANDBOX/state/active_llm" "$SANDBOX/state/last_tps" 2>/dev/null || true
}

# _free_port — an ephemeral port nothing is listening on right now.
_free_port() {
    python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()'
}

# _bind_port <port> — hold a real listening socket for the life of one case.
_bind_port() {
    python3 "$SANDBOX/listen.py" "$1" &
    LISTENER_PID=$!
    local _i
    for _i in $(seq 1 40); do
        ss -tln "sport = :$1" 2>/dev/null | grep -q LISTEN && return 0
        sleep 0.1
    done
    return 1
}

# _load_console — source the module set the functions under test come from.  The
# include guards make this idempotent, and nothing in these modules runs at source
# time (13-init, the one module with side effects, is deliberately not loaded).
_load_console() {
    source "$REPO_ROOT/scripts/01-constants.sh"
    source "$REPO_ROOT/scripts/03-design-tokens.sh"
    source "$REPO_ROOT/scripts/05-ui-engine.sh"
    source "$REPO_ROOT/scripts/06-hooks.sh"
    source "$REPO_ROOT/scripts/07-telemetry.sh"
    source "$REPO_ROOT/scripts/11a-llm-registry.sh"
    source "$REPO_ROOT/scripts/11b-llm-autotune.sh"
    source "$REPO_ROOT/scripts/11c-llm-server.sh"
    source "$REPO_ROOT/scripts/11d-llm-gpu.sh"
    source "$REPO_ROOT/scripts/11e-llm-model.sh"
    source "$REPO_ROOT/scripts/12-dashboard-help.sh"
}

# _real_bound — the log bound exactly as 01-constants declares it, read through a
# child shell.  It cannot be inherited: bats runs a file's free code (and every
# sourced module) inside a FUNCTION, so a `declare -ri` there is a local — measured,
# 01-constants' `export`s reach a test body while LOG_MAX_BYTES does not.  Assigning
# this result in a test body makes it the plain global the witness reads, and the
# value still comes from the constant rather than from a literal of this file's own.
_real_bound() {
    bash -c "source '$REPO_ROOT/scripts/01-constants.sh'; printf '%s' \"\$LOG_MAX_BYTES\""
}

# _stub_killers — remove every path in these functions that could touch the live
# box: the process killer, the GPU probe, the registry sync and `oc`.
_stub_killers() {
    __llm_server_stop() { :; }
    __resolve_smi() { return 1; }
    __llm_registry_sync_state() { :; }
    oc() { :; }
}

# _no_backends / _a_backend_alive — the "is a backend the stop OWNS alive?" half of
# the witness.  Both stub the SCAN (__llm_server_pids, the /proc/PID/exe walk) and
# leave the lane filter REAL, because the filter is what these cases are about: it
# is the thing that decides whether a running process counts against the stop.
#
# The scan is stubbed for a measured reason: the real one sees this box's LIVE
# lanes, so an unstubbed scan would make every case depend on whatever happens to be
# running.  _a_backend_alive spawns a real process and names it, so the lane answer
# earned by __llm_pid_is_lane is honest rather than forced.  The scan itself has its
# own suite (tests/unit/12-gpu-exclusivity.bats).
_no_backends() { __llm_server_pids() { :; }; }
_a_backend_alive() {
    sleep 300 &
    FIXTURE_BACKEND_PID=$!
    __llm_server_pids() { printf '%s\n' "$FIXTURE_BACKEND_PID"; }
}

# ── item 1: the witnesses themselves ───────────────────────────────────────
@test "read-back: __llm_active_state_recorded accepts only the model this launch recorded" {
    _load_console
    local _status

    # Nothing recorded (the write never landed / the file was removed).
    _status=0
    __llm_active_state_recorded "model-a.gguf" || _status=$?
    [[ "$_status" -ne 0 ]]

    # A STALE pointer from a previous model: "the file exists" is not the claim.
    _status=0
    printf 'model-b.gguf\n' > "$ACTIVE_LLM_FILE"
    __llm_active_state_recorded "model-a.gguf" || _status=$?
    [[ "$_status" -ne 0 ]]

    # An empty pointer is not a record either.
    _status=0
    : > "$ACTIVE_LLM_FILE"
    __llm_active_state_recorded "" && return 1
    __llm_active_state_recorded "model-a.gguf" || _status=$?
    [[ "$_status" -ne 0 ]]

    # ...and the recorded model is accepted.
    printf 'model-a.gguf\n' > "$ACTIVE_LLM_FILE"
    __llm_active_state_recorded "model-a.gguf"
}

@test "read-back: a write that cannot land leaves the witness failing" {
    _load_console
    # The injected failure item 3 asks for: the state write cannot land.  The
    # pointer's parent is a regular file, so the write fails ENOTDIR for every
    # uid — a chmod-500 directory does not stop root, and this case silently
    # inverted when the suite ran as root.
    local ro="$SANDBOX/readonly"
    mkdir -p "$ro"
    : > "$ro/blocker"
    export ACTIVE_LLM_FILE="$ro/blocker/active_llm"

    run bash -c 'echo "model-a.gguf" > "${ACTIVE_LLM_FILE}.tmp" 2>&1'
    [[ "$status" -ne 0 ]] || return 1

    __llm_active_state_recorded "model-a.gguf" && return 1
    return 0
}

@test "read-back: __llm_server_gone needs BOTH halves gone" {
    _load_console
    # _status is reset before EVERY sub-case: carrying a previous failure into the
    # next assertion is how a guard "passes" for the wrong reason (found by mutating
    # __llm_server_gone: the backend half could be deleted with this case still
    # green, because the port case had already left _status non-zero).
    local _status

    _no_backends
    _status=0
    __llm_server_gone || _status=$?
    [[ "$_status" -eq 0 ]] || { echo "no backend, port free: expected gone"; return 1; }

    _bind_port "$LLM_PORT" || skip "could not bind $LLM_PORT in this environment"
    _status=0
    __llm_server_gone || _status=$?
    [[ "$_status" -ne 0 ]] || { echo "port still bound: must not report gone"; return 1; }
    kill "$LISTENER_PID" 2>/dev/null || true
    LISTENER_PID=""

    _a_backend_alive
    _status=0
    __llm_server_gone || _status=$?
    [[ "$_status" -ne 0 ]] || { echo "backend alive with a free port: must not report gone"; return 1; }
}

@test "read-back: a fleet lane is not a backend 'model stop' owns" {
    _load_console
    # THE REGRESSION CASE for the 2026-09-28 fix (see the LANE PROTECTION note in
    # 11c).  The witness used to ask "does ANY llama backend run for this user?", and
    # this box's lanes always do — so the read-back was red on 22 of 22 rows of a
    # bench pass whatever the stop had actually done, and an alarm that can never go
    # green is one a reader learns to skip.  With a pid in the scan AND in the lane
    # set, the owned set is empty and the witness must report gone.
    __llm_server_pids() { printf '%s\n' "$$"; }
    __llm_lane_pids() { printf '%s\n' "$$"; }
    local _status=0
    __llm_server_gone || _status=$?
    [[ "$_status" -eq 0 ]] || { echo "a lane was counted as a backend the stop owns"; return 1; }

    # ...and the same pid with the lane half removed IS owned, so this case cannot
    # pass by ignoring the scan altogether — the mutation that would hide a filter
    # that had stopped filtering.  A witness that never fails is not a witness.
    __llm_lane_pids() { :; }
    _status=0
    __llm_server_gone || _status=$?
    [[ "$_status" -ne 0 ]] || { echo "an owned backend was reported gone"; return 1; }
}

@test "model stop: a lane in the scan is never sent a signal" {
    # The DAMAGING half of the same 2026-09-28 defect: the stop TERM/KILLed the
    # CPU-tier and Xe3B lanes because the protect list named only three unit names,
    # so their journals carry `code=killed, status=9/KILL` row after row and then
    # systemd's `Failed with result 'start-limit-hit'`.  The signal is intercepted
    # here rather than sent — this suite must never signal a live process.
    _load_console
    # Deliberately NOT _stub_killers: that stubs __llm_server_stop, which is the
    # function under test.
    __resolve_smi() { return 1; }
    __llm_server_pids() { printf '%s\n' "$$"; }
    __llm_lane_pids() { printf '%s\n' "$$"; }
    : > "$SANDBOX/state/signalled"
    kill() { printf '%s\n' "$1" >> "$SANDBOX/state/signalled"; return 0; }

    local _rc=0
    __llm_server_stop || _rc=$?
    unset -f kill

    [[ "$_rc" -eq 0 ]] || { echo "a stop with only lanes present exited $_rc"; return 1; }
    if [[ -s "$SANDBOX/state/signalled" ]]; then
        echo "a lane was signalled: $(tr '\n' ' ' < "$SANDBOX/state/signalled")"
        return 1
    fi
}

# ── item 3: the CLI reports FAILURE, not success ───────────────────────────
@test "model stop: a port still served after the teardown is FAILURE, not STOPPED" {
    # LLM_MODELSHELL_PID_DIR is sandboxed in setup, so this case can run even
    # when the operator has a live `model use` session on the real /tmp.
    _load_console
    _stub_killers
    _no_backends
    _bind_port "$LLM_PORT" || skip "could not bind $LLM_PORT in this environment"

    run __model_stop

    [[ "$status" -ne 0 ]] || { echo "a stop that did not stop exited 0"; return 1; }
    [[ "$output" == *"[FAILED: a llama backend is still running or port $LLM_PORT is still bound"* ]]
    [[ "$output" != *"[STOPPED]"* ]]
}

@test "model stop: a surviving backend is FAILURE even with the port free" {
    _load_console
    _stub_killers
    _a_backend_alive

    run __model_stop

    [[ "$status" -ne 0 ]]
    [[ "$output" == *"[FAILED: a llama backend is still running"* ]]
    [[ "$output" != *"[STOPPED]"* ]]
}

@test "model stop: a stop that really landed still reports STOPPED" {
    # The other half of the guard: a witness that always fails is not a witness.
    _load_console
    _stub_killers
    _no_backends

    run __model_stop

    [[ "$status" -eq 0 ]]
    [[ "$output" == *"[STOPPED]"* ]]
    [[ "$output" != *"[FAILED:"* ]]
}

@test "model use: a pointer lost during load is re-asserted; only an unlandable one fails" {
    # DELIBERATE BEHAVIOUR CHANGE (2026-12-19, Basalt restore): the pointer can be
    # cleared or overwritten during a multi-minute load, and the old witness then
    # stopped a healthy server for a bookkeeping loss this launch could simply
    # repair.  This launch owns the claim, so __model_use_wait_healthy now
    # re-asserts its pointer ONCE (__model_use_record_active: atomic write plus
    # read-back) before treating a mismatch as failure.  What ONLINE must still
    # never mean: success while the recorded state does not hold this model.  So
    # the assertions below are on the pointer's CONTENTS after the run, not just
    # the banner — a re-assert that silently did nothing would fail them — and
    # the failure half survives for the case the re-assert cannot land.
    _load_console
    _stub_killers
    # Record whether the teardown was invoked: a repaired pointer must not stop
    # the server, an unlandable one must.
    __llm_server_stop() { : > "$SANDBOX/state/stop-called"; }
    __llm_wait_for_health() { return 0; }
    local size="1.0G" gpu_layers=99 name="Fixture-1B" num=1 ctx=2048 file="fixture.gguf"

    # Pointer GONE at the success line: re-asserted, then ONLINE is honest.
    rm -f "$ACTIVE_LLM_FILE" "$SANDBOX/state/stop-called"
    run __model_use_wait_healthy
    [[ "$status" -eq 0 ]] || { echo "a lost pointer was not repaired: $output"; return 1; }
    [[ "$output" == *"ONLINE [Port $LLM_PORT]"* ]]
    [[ "$(< "$ACTIVE_LLM_FILE")" == "$file" ]] \
        || { echo "ONLINE but the pointer holds '$(< "$ACTIVE_LLM_FILE")', not $file"; return 1; }
    [[ ! -e "$SANDBOX/state/stop-called" ]] \
        || { echo "the server was stopped despite a repaired pointer"; return 1; }

    # Pointer OVERWRITTEN by another model during the load: this launch re-asserts
    # its own claim rather than reporting ONLINE for a state naming someone else.
    printf 'other-model.gguf\n' > "$ACTIVE_LLM_FILE"
    run __model_use_wait_healthy
    [[ "$status" -eq 0 ]] || { echo "an overwritten pointer was not repaired: $output"; return 1; }
    [[ "$output" == *"ONLINE [Port $LLM_PORT]"* ]]
    [[ "$(< "$ACTIVE_LLM_FILE")" == "$file" ]] \
        || { echo "ONLINE but the pointer still holds '$(< "$ACTIVE_LLM_FILE")'"; return 1; }

    # The re-assert CANNOT land (the pointer's parent is a regular file, so the
    # atomic write fails ENOTDIR even for root — chmod would not): now the witness
    # failure is real, and it is FAILURE, not ONLINE, with the server stopped.
    : > "$SANDBOX/state/blocker"
    export ACTIVE_LLM_FILE="$SANDBOX/state/blocker/active_llm"
    rm -f "$SANDBOX/state/stop-called"
    run __model_use_wait_healthy
    [[ "$status" -ne 0 ]] || { echo "ONLINE-shaped success with no recorded state"; return 1; }
    [[ "$output" == *"refusing to report ONLINE"* ]]
    [[ "$output" != *"ONLINE [Port"* ]]
    [[ -e "$SANDBOX/state/stop-called" ]] \
        || { echo "the unrecorded server was left running"; return 1; }
}

@test "model use: the recorded state makes ONLINE honest" {
    _load_console
    _stub_killers
    __llm_wait_for_health() { return 0; }
    local size="1.0G" gpu_layers=99 name="Fixture-1B" num=1 ctx=2048 file="fixture.gguf"
    printf '%s\n' "$file" > "$ACTIVE_LLM_FILE"

    run __model_use_wait_healthy

    [[ "$status" -eq 0 ]]
    [[ "$output" == *"ONLINE [Port $LLM_PORT]"* ]]
}

@test "model use: a server that EXITS while loading is named, not called a timeout" {
    # Measured 2026-11-07: a cudaMalloc failure killed the server at 25 s, and the
    # console polled for four minutes and then said "FAILED OR TIMEOUT" — a message
    # that names neither the cause nor the four minutes that were wasted.
    _load_console
    _stub_killers
    __llm_wait_for_health() { return 2; }
    local size="1.0G" gpu_layers=99 name="Fixture-1B" num=1 ctx=2048 file="fixture.gguf"
    run __model_use_wait_healthy

    [[ "$status" -ne 0 ]]
    [[ "$output" == *"exited while loading"* ]]
    [[ "$output" != *"FAILED OR TIMEOUT"* ]]
    [[ ! -f "$ACTIVE_LLM_FILE" ]]
}

@test "health wait: a dead server pid ends the wait at once, with its own verdict" {
    # Fails if: the loop treats "the process is gone" as "still loading" and polls for
    # the whole window.  999999 is not a live pid, so the branch fires on the first
    # iteration; the real health probe is stubbed to never answer.
    _load_console
    __llm_is_healthy() { return 1; }
    local el=0 rc=0 t0=$SECONDS
    # `|| rc=$?` keeps bats alive: a non-zero bare command would abort the case.
    __llm_wait_for_health 30 el silent "test" 999999 || rc=$?
    [[ "$rc" -eq 2 ]]
    (( SECONDS - t0 < 5 ))
}

@test "model use: a server that never answers is FAILURE (the killed-server case)" {
    _load_console
    _stub_killers
    __llm_wait_for_health() { return 1; }
    local size="1.0G" gpu_layers=99 name="Fixture-1B" num=1 ctx=2048 file="fixture.gguf"
    printf '%s\n' "$file" > "$ACTIVE_LLM_FILE"

    run __model_use_wait_healthy

    [[ "$status" -ne 0 ]]
    [[ "$output" == *"FAILED OR TIMEOUT"* ]]
    [[ "$output" != *"ONLINE [Port"* ]]
    # A failed launch must not leave the pointer behind for the next reader.
    [[ ! -f "$ACTIVE_LLM_FILE" ]]
}

@test "model use: the launcher consults the witness and returns non-zero on failure" {
    # Static, and deliberately so: running __model_use_launch_server spawns a
    # server subshell and writes /tmp/llm-modelshell.<pid>.pid, which is a live path
    # this suite does not own.  The functional half of the launcher's witness is the
    # two cases above (the state that is missing at the success line), and the
    # witness's own semantics are covered by the first three cases.
    awk '/^function __model_use_launch_server/,/^}/' "$REPO_ROOT/scripts/11e-llm-model.sh" \
        > "$SANDBOX/launcher.sh"
    grep -q '__llm_active_state_recorded "$file"' "$SANDBOX/launcher.sh" \
        || { echo "the launcher does not read its own write back"; return 1; }
    grep -q 'return 1' "$SANDBOX/launcher.sh" \
        || { echo "the launcher's read-back does not fail the launch"; return 1; }
    # ...and the caller propagates it, or a non-zero launch would be ignored and the
    # command would carry on to the health wait.  The caller contract is the
    # `if ! ...` form (it releases the mem-guard allocation before returning),
    # not the older `|| return 1` one-liner this case used to grep for.
    awk '/^function __model_use\(\)/,/^}/' "$REPO_ROOT/scripts/11e-llm-model.sh" \
        > "$SANDBOX/caller.sh"
    grep -q 'if ! __model_use_launch_server' "$SANDBOX/caller.sh" \
        || { echo "the caller does not test the launch result"; return 1; }
    local launch_line wait_line
    launch_line=$(grep -n 'if ! __model_use_launch_server' "$SANDBOX/caller.sh" | head -1 | cut -d: -f1)
    # Anchored to the call site: a comment above the launch also names the wait.
    wait_line=$(grep -nE '^[[:space:]]*__model_use_wait_healthy ' "$SANDBOX/caller.sh" | head -1 | cut -d: -f1)
    [[ -n "$launch_line" && -n "$wait_line" ]] && (( launch_line < wait_line )) \
        || { echo "launch is not tested before the health wait"; return 1; }
    # A return 1 must sit between the launch test and the health wait, or the
    # failure branch falls through into the wait it exists to prevent.
    awk -v a="$launch_line" -v b="$wait_line" \
        'NR > a && NR < b && /return 1/ { found = 1 } END { exit !found }' \
        "$SANDBOX/caller.sh" \
        || { echo "launch failure does not return before the health wait"; return 1; }
}

# ── item 2: the surface says when a cached value is stale ──────────────────
@test "stale: __cache_age_suffix is silent while fresh and names the age past the bound" {
    _load_console
    local out

    printf '42\n' > "$LLM_TPS_CACHE"
    out=$(__cache_age_suffix "$LLM_TPS_CACHE" 3600)
    [[ -z "$out" ]] || { echo "a fresh value was marked: '$out'"; return 1; }

    touch -d '2 hours ago' "$LLM_TPS_CACHE"
    out=$(__cache_age_suffix "$LLM_TPS_CACHE" 3600)
    [[ "$out" == *"STALE"* ]]
    # A WINDOW, not the exact figure: `touch` stamps the mtime 7200 s before ITS clock
    # read, and the helper reads the clock again a moment later, so the printed age is
    # 7200 or 7201 depending on which side of a second boundary the two reads land.
    # Pinning "7200" made this case fail in CI (run 36068774956, case 184) with
    # "(cached 7201s ago — STALE)" — a flake, not a defect.  The window is wide enough
    # for that drift and still catches a wrong unit or a missing figure.
    [[ "$out" =~ cached\ 720[0-3]s\ ago ]] || { echo "the age is missing or wrong in '$out'"; return 1; }

    # A missing cache renders as missing, not as a stale value.
    out=$(__cache_age_suffix "$SANDBOX/state/nothing-here" 60)
    [[ -z "$out" ]]

    # A bad bound must not produce a marker with no meaning.
    out=$(__cache_age_suffix "$LLM_TPS_CACHE" "soon")
    [[ -z "$out" ]]
}

# _render — run the real tactical_dashboard with every live getter stubbed, against
# a sandboxed cache directory.  `oc` is stubbed for the same reason as above (it
# would query the live gateway).
_render() {
    export __TAC_OPENCLAW_OK=1
    __TAC_BG_PIDS=()
    oc() { :; }
    __test_port() { return 0; }
    __get_host_metrics() { printf '10|5|3\n'; }
    __get_gpu_engines() { printf 'Idle\n'; }
    __get_gpu() { printf 'RTX 3050 Ti,55,12,1000,4096\n'; }
    __get_battery() { printf 'A/C POWERED\n'; }
    __get_git() { printf 'main|SECURE\n'; }
    __get_oc_version() { printf 'v2026.9.5\n'; }
    __get_oc_metrics() { printf '4|12|v2026.9.5\n'; }
    __get_llm_slots() { printf '[]\n'; }
    __llm_registry_entry_by_file() { printf '16|Qwen2.5-3B|fixture.gguf|1.9G\n'; }
    ( tactical_dashboard )
}

@test "stale: the render marks an ancient TPS value and leaves a fresh one unmarked" {
    _load_console
    printf 'fixture.gguf\n' > "$ACTIVE_LLM_FILE"
    printf '42.5\n' > "$LLM_TPS_CACHE"

    run _render
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"LOCAL LLM"*"42.5"* ]] || { echo "the rate should still render"; return 1; }
    [[ "$output" != *"TPS AGE"* ]] || { echo "a fresh rate was marked stale"; return 1; }

    # The injected failure: the cached rate is a day old, and the row must say so
    # rather than presenting it as the live measurement.
    touch -d '1 day ago' "$LLM_TPS_CACHE"
    run _render
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"TPS AGE"* ]] || { echo "a day-old rate rendered as current"; return 1; }
    [[ "$output" == *"STALE"* ]]
    # Same window as the case above, for the same reason: the age is the difference of
    # two clock reads, so a day-old stamp can render as 86400 or 86401 s.
    [[ "$output" =~ 8640[0-3]s ]] || { echo "the age is missing or wrong in '$output'"; return 1; }
}

@test "stale: the agent block's marker is wired to the same helper" {
    # Static for a stated reason: that block's cache path is the literal
    # /dev/shm/oc_agent_use.txt, so driving it end-to-end from a test would mean
    # writing the LIVE cache (and a fabricated agent list at that).  What is
    # checked here is the wiring of the same helper the TPS row uses for real
    # above; the helper's own behaviour is the case before this one.
    grep -q 'agent_use_age=$(__cache_age_suffix "$cache" 60)' "$REPO_ROOT/scripts/12-dashboard-help.sh" \
        || { echo "the agent block does not compute an age"; return 1; }
    grep -q '__fRow "AGENT AGE"' "$REPO_ROOT/scripts/12-dashboard-help.sh" \
        || { echo "the agent block computes an age and never renders it"; return 1; }
}

# ── item 1's contract half: the checker verifies the witnesses ─────────────
# Fixtures in the 22/24 style: a throwaway tree with a load list, one module that
# exports the command, one contract entry and one decision record.
_write_fixture() {
    rm -rf "$SANDBOX/fixture"
    local fx="$SANDBOX/fixture"
    mkdir -p "$fx/scripts" "$fx/docs/contracts" "$fx/skills/tactical-console" \
             "$fx/.agents/decisions"
    cat > "$fx/scripts/_module-list.sh" <<'SH'
#!/usr/bin/env bash
# Fixture load list.
__tac_module_list() {
    printf '%s\n' \
        01-alpha \
}
SH
    cat > "$fx/scripts/01-alpha.sh" <<'SH'
# shellcheck shell=bash
# Module Version: 1
# @modular-section: alpha
# @depends: none
# @exports: alpha-cmd

alpha-cmd() { printf '%s\n' alpha; }
ALPHA_STATE="ready"
SH
    cat > "$fx/skills/tactical-console/SKILL.md" <<'MD'
---
name: tactical-console
---

# Fixture skill

| Command | Description | Example |
|---------|-------------|---------|
| `tac-exec alpha-cmd` | Run alpha | Check alpha |
MD
    cat > "$fx/.agents/decisions/fixture-decision.md" <<'MD'
---
name: fixture-decision
date: 2026-09-23
status: active
scope: both
commands: [alpha-cmd]
---

**Decision:** fixture decision.
MD
    cat > "$fx/docs/contracts/state-contracts.yaml" <<'YAML'
version: 2
variables:
  - name: ALPHA_STATE
    producer: scripts/01-alpha.sh
    consumers:
      - unenforced: true
        reader: a human reading the fixture
        why: fixture only — this file asserts the witness check, not state edges
    type: string
    semantics: fixture state
YAML
}

# _write_entry <extra yaml lines> — the contract entry, optionally extended.
_write_entry() {
    cat > "$SANDBOX/fixture/docs/contracts/command-contracts.yaml" <<YAML
version: 2
updated: 2026-09-23
commands:
  - name: alpha-cmd
    family: fixture
    summary: Run the fixture alpha command
    version: 1
    updated: 2026-09-23
    status: active
    scope: both
    effect: mutate
$1
    contract:
      side_effects:
        - writes the fixture state
      output_shape:
        - one line
      exit_code: 0
YAML
}

# _add_witness <symbol> — define the witness in the module and call it.
_add_witness() {
    cat >> "$SANDBOX/fixture/scripts/01-alpha.sh" <<SH

# $1 — fixture read-back witness.
$1() { [[ -f "\${ALPHA_STATE_FILE:-/nonexistent}" ]]; }
SH
}

@test "witness-check: a mutating entry with no witness is a finding" {
    _write_fixture
    _write_entry "    read_back_exempt: \"\""
    run "$CHECKER" state --repo "$SANDBOX/fixture"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"read_back_exempt:\` needs a reason"* ]]

    _write_entry ""
    run "$CHECKER" state --repo "$SANDBOX/fixture"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"FAIL  alpha-cmd: declares 1 side effect(s) but neither a \`read_back:\`"* ]]
}

@test "witness-check: a declared witness must exist, be a function, and be called" {
    _write_fixture
    _write_entry $'    read_back:\n      - witness: alpha_witness\n        file: scripts/01-alpha.sh\n        asserts: the fixture state was written by the command'

    # Defined but never called in the exporting module: the decorative witness.
    _add_witness alpha_witness
    run "$CHECKER" state --repo "$SANDBOX/fixture"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"never called in"* ]]

    # Called, but not defined where the entry says it is.
    sed -i 's/^alpha_witness() .*$/alpha_witness() { :; }/' "$SANDBOX/fixture/scripts/01-alpha.sh"
    sed -i 's/^alpha-cmd() .*$/alpha-cmd() { alpha_witness; }/' "$SANDBOX/fixture/scripts/01-alpha.sh"
    sed -i 's|file: scripts/01-alpha.sh|file: scripts/09-other.sh|' \
        "$SANDBOX/fixture/docs/contracts/command-contracts.yaml"
    run "$CHECKER" state --repo "$SANDBOX/fixture"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"names missing file 'scripts/09-other.sh'"* ]]

    # A file that exists but does not define the symbol (a variable, not a
    # function) is the same finding.
    sed -i 's|file: scripts/09-other.sh|file: scripts/01-alpha.sh|' \
        "$SANDBOX/fixture/docs/contracts/command-contracts.yaml"
    sed -i 's|^      - witness: alpha_witness|      - witness: ALPHA_STATE|' \
        "$SANDBOX/fixture/docs/contracts/command-contracts.yaml"
    printf 'ALPHA_STATE=""\n' >> "$SANDBOX/fixture/scripts/01-alpha.sh"
    run "$CHECKER" state --repo "$SANDBOX/fixture"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"'ALPHA_STATE' is not a function defined in scripts/01-alpha.sh"* ]]
}

@test "witness-check: a valid witness is verified and counted" {
    _write_fixture
    _write_entry $'    read_back:\n      - witness: alpha_witness\n        file: scripts/01-alpha.sh\n        asserts: the fixture state was written by the command'
    _add_witness alpha_witness
    sed -i 's/^alpha-cmd() .*$/alpha-cmd() { alpha_witness; }/' "$SANDBOX/fixture/scripts/01-alpha.sh"

    run "$CHECKER" state --repo "$SANDBOX/fixture"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"read-back witnesses: 1 verified, 0 not witnessed"* ]]
}

@test "witness-check: an asserted claim shorter than a sentence is not a claim" {
    _write_fixture
    _write_entry $'    read_back:\n      - witness: alpha_witness\n        file: scripts/01-alpha.sh\n        asserts: ok'
    _add_witness alpha_witness
    sed -i 's/^alpha-cmd() .*$/alpha-cmd() { alpha_witness; }/' "$SANDBOX/fixture/scripts/01-alpha.sh"

    run "$CHECKER" state --repo "$SANDBOX/fixture"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"\`asserts:\` must say what the witness reads back"* ]]
}

@test "witness-check: a read-only entry must not declare a witness" {
    _write_fixture
    _write_entry $'    read_back:\n      - witness: alpha_witness\n        file: scripts/01-alpha.sh\n        asserts: nothing at all is written here, so nothing can be read back'
    _add_witness alpha_witness
    sed -i 's/^alpha-cmd() .*$/alpha-cmd() { alpha_witness; }/' "$SANDBOX/fixture/scripts/01-alpha.sh"
    # The entry now declares NO side effects, so there is nothing to read back.
    sed -i 's/^      side_effects:$/      side_effects: []/' \
        "$SANDBOX/fixture/docs/contracts/command-contracts.yaml"
    sed -i '/^        - writes the fixture state$/d' \
        "$SANDBOX/fixture/docs/contracts/command-contracts.yaml"

    run "$CHECKER" state --repo "$SANDBOX/fixture"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"declares a \`read_back:\` witness but its contract lists no side_effects"* ]]
}

@test "witness-check: the real repo's witnesses are verified, and its gaps are declared" {
    # The one case that runs against the real tree (the 16-docs-sync precedent):
    # it pins that the mechanism is live here, not only on fixtures.  The count is
    # not pinned to a number — a new witness should not fail this — but a run that
    # verified NOTHING is a failure, because that is the state where the check
    # asserts nothing.
    run "$CHECKER" state
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"check-contracts[state]: OK"* ]]
    [[ "$output" != *"read-back witnesses: 0 verified"* ]]
    [[ "$output" == *"read-back witnesses: "*" not witnessed (printed above)"* ]]
}

@test "read-back: __log_trim_within_bound demands the rewritten file be inside the bound" {
    _load_console
    source "$REPO_ROOT/scripts/08-maintenance.sh"
    LOG_MAX_BYTES=$(_real_bound)
    local _f="$BATS_TEST_TMPDIR/log"
    local _status

    # Over the bound.  LOG_MAX_BYTES is 1 MiB and `declare -ri`, so the file is real
    # rather than the bound being lowered: 1.5 MiB.
    head -c 1572864 /dev/zero | tr '\0' 'x' > "$_f"
    _status=0
    __log_trim_within_bound "$_f" || _status=$?
    [[ "$_status" -ne 0 ]] || { echo "a file still over the bound must fail the read-back"; return 1; }

    head -c 1024 /dev/zero | tr '\0' 'x' > "$_f"
    _status=0
    __log_trim_within_bound "$_f" || _status=$?
    [[ "$_status" -eq 0 ]] || {
        echo "a bounded file must pass: size=$(stat -c%s "$_f") bound=${LOG_MAX_BYTES:-unset} status=$_status"
        return 1
    }

    # A file that no longer exists is not a verified trim.
    _status=0
    __log_trim_within_bound "$BATS_TEST_TMPDIR/gone" || _status=$?
    [[ "$_status" -ne 0 ]] || { echo "a vanished file must fail the read-back"; return 1; }
}

@test "logtrim: the 'Trimmed' line is gated on the read-back, and the count is not the claim" {
    # THE INJECTED-FAILURE CASE.  60 lines x 20 KiB = 1.2 MiB, and `tail -n 1000`
    # keeps every one of them, so the loop's own count says "trimmed" while the claim
    # the message makes is false.  The read-back must catch it: pre-fix this printed
    # "[Trimmed 1 file(s)]" and exited 0.
    _load_console
    source "$REPO_ROOT/scripts/08-maintenance.sh"
    LOG_MAX_BYTES=$(_real_bound)
    export OC_LOGS="$BATS_TEST_TMPDIR/logs"
    export ErrorLogPath="$BATS_TEST_TMPDIR/err.log"
    export LLM_LOG_FILE="$BATS_TEST_TMPDIR/llm.log"
    mkdir -p "$OC_LOGS"
    python3 - "$OC_LOGS/stuck.log" <<'PY'
import sys
with open(sys.argv[1], "w") as fh:
    for _ in range(60):
        fh.write("x" * 20480 + "\n")
PY

    run logtrim
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"read-back FAILED"* ]]
    [[ "$output" != *"[Trimmed"* ]]
}

@test "logtrim: a log brought inside the bound is reported trimmed, and the file really shrank" {
    _load_console
    source "$REPO_ROOT/scripts/08-maintenance.sh"
    LOG_MAX_BYTES=$(_real_bound)
    export OC_LOGS="$BATS_TEST_TMPDIR/logs2"
    export ErrorLogPath="$BATS_TEST_TMPDIR/err2.log"
    export LLM_LOG_FILE="$BATS_TEST_TMPDIR/llm2.log"
    mkdir -p "$OC_LOGS"
    python3 - "$OC_LOGS/ok.log" <<'PY'
import sys
with open(sys.argv[1], "w") as fh:
    for i in range(200000):
        fh.write("line %d\n" % i)
PY

    run logtrim
    [[ "$status" -eq 0 ]] || {
        echo "logtrim must report success; size=$(stat -c%s "$OC_LOGS/ok.log") bound=$LOG_MAX_BYTES"
        echo "output: $output"
        return 1
    }
    [[ "$output" == *"Trimmed"* ]]
    # The observable, not the message: the file itself is now inside the bound.
    local _size
    _size=$(stat -c%s "$OC_LOGS/ok.log")
    (( _size <= LOG_MAX_BYTES )) || { echo "still over the bound after a reported trim"; return 1; }
}

@test "read-back: __burn_tps_cache_holds accepts only the rate this run wrote" {
    # The witness for `burn`'s "updates TPS cache" claim.  Catches: a rate reported as
    # measured when the cache is absent, still holds another run's value, or never took
    # the write — the "feedback without persistence" shape.
    _load_console
    source "$REPO_ROOT/scripts/11f-llm-runtime.sh"
    LLM_TPS_CACHE="$BATS_TEST_TMPDIR/tps"
    rm -f "$LLM_TPS_CACHE"
    local _status

    _status=0
    __burn_tps_cache_holds "12.3 tps" || _status=$?
    [[ "$_status" -ne 0 ]] || { echo "an absent cache must fail the read-back"; return 1; }

    printf '%s\n' "9.9 tps" > "$LLM_TPS_CACHE"
    _status=0
    __burn_tps_cache_holds "12.3 tps" || _status=$?
    [[ "$_status" -ne 0 ]] || { echo "a cache holding another run's rate must fail"; return 1; }

    printf '%s\n' "12.3 tps" > "$LLM_TPS_CACHE"
    _status=0
    __burn_tps_cache_holds "12.3 tps" || _status=$?
    [[ "$_status" -eq 0 ]] || { echo "the rate this run wrote must pass"; return 1; }
}

@test "burn: the witness is consulted before burn returns success" {
    # A WIRING assertion, deliberately: driving `burn` end to end needs a live
    # llama-server (curl plus a 768-token completion), which a unit test must not start.
    # What it pins is that the shipped success path CALLS the witness before it finishes —
    # the helper-passes-but-nothing-calls-it shape the oc-health case was written for,
    # which no helper-level case can see.
    #
    # The gate lives in __burn_report_result, and burn's last act is to hand off to it
    # (extracted 2026-10-03, card 15da0400).  So the wiring spans two functions now: burn
    # must CALL the reporting helper, and the helper must gate on the witness before its
    # own success return.  Checking only the helper would miss a burn that dropped the call.
    local src _call_line _end_line
    src=$(< "$REPO_ROOT/scripts/11f-llm-runtime.sh")
    [[ "$src" == *'if ! __burn_tps_cache_holds "$_burn_tps"'* ]] || {
        echo "burn must gate on the witness"
        return 1
    }
    grep -qF '__burn_report_result "$response" "$curl_rc"' <<< "$src" || {
        echo "burn must call __burn_report_result on its success path"
        return 1
    }
    _call_line=$(grep -nF '__burn_tps_cache_holds "$_burn_tps"' "$REPO_ROOT/scripts/11f-llm-runtime.sh" | tail -1 | cut -d: -f1)
    _end_line=$(awk '/^function __burn_report_result\(\)/{f=1; next} f && /^}/{print NR; exit}' "$REPO_ROOT/scripts/11f-llm-runtime.sh")
    [[ -n "$_call_line" && -n "$_end_line" ]] || { echo "could not locate the call or the end of __burn_report_result"; return 1; }
    (( _call_line < _end_line )) || { echo "the call must be inside __burn_report_result, before it ends"; return 1; }
}

@test "burn recovery: the caller's attempt counter increments (the nameref is not self-referential)" {
    # The function's own header states the contract — "The caller's counter is
    # incremented here."  Catches the 2026-10-20 defect where the nameref local was
    # named after the caller's variable it referred to, so `local -n x=x` was circular:
    # bash warned and left it unbound, the first increment died, and one transport
    # failure in a bench became a FAILED row instead of a recovery.
    _load_console
    source "$REPO_ROOT/scripts/11f-llm-runtime.sh"
    __model_use() { return 0; }
    __llm_is_healthy() { return 0; }
    sudo() { return 0; }

    local _burn_recovery_attempt=0
    __burn_recover_model 7 4096 1 _burn_recovery_attempt
    (( _burn_recovery_attempt == 1 )) || {
        echo "the first recovery must increment the caller's counter to 1, got ${_burn_recovery_attempt}"
        return 1
    }

    # The second call takes the step-down branch, which reads the same nameref.
    __burn_recover_model 7 4096 1 _burn_recovery_attempt
    (( _burn_recovery_attempt == 2 )) || {
        echo "the second recovery must increment the caller's counter to 2, got ${_burn_recovery_attempt}"
        return 1
    }
}

@test "read-back: __cl_paths_cleared needs the cleared paths to be empty" {
    # The witness for `cl`'s home-directory deletions.  Catches: a path reported
    # [CLEARED] from rm's exit status while entries remain — the "feedback without
    # persistence" shape — and a missing path wrongly counted as a failure.
    _load_console
    source "$REPO_ROOT/scripts/08-maintenance.sh"
    local _d="$BATS_TEST_TMPDIR/thumbnails"
    local _status

    _status=0
    __cl_paths_cleared "$_d" || _status=$?
    [[ "$_status" -eq 0 ]] || { echo "a missing path must count as cleared"; return 1; }

    mkdir -p "$_d"
    _status=0
    __cl_paths_cleared "$_d" || _status=$?
    [[ "$_status" -eq 0 ]] || { echo "an empty directory must pass"; return 1; }

    : > "$_d/left-behind.png"
    _status=0
    __cl_paths_cleared "$_d" || _status=$?
    [[ "$_status" -ne 0 ]] || { echo "a path still holding entries must fail the read-back"; return 1; }

    rm -f "$_d/left-behind.png"
    _status=0
    __cl_paths_cleared "$_d" "$_d" || _status=$?
    [[ "$_status" -eq 0 ]] || { echo "several cleared paths must pass"; return 1; }
}

@test "cl: the deletions are read back before cl reports its summary" {
    # A WIRING assertion, deliberately: driving `cl` runs apt/brew/journal/docker/npm,
    # which a unit test must not do.  Catches the helper-defined-but-never-called shape.
    local src _call_line _end_line
    src=$(< "$REPO_ROOT/scripts/08-maintenance.sh")
    [[ "$src" == *'if ! __cl_paths_cleared ~/.cache/thumbnails'* ]] || {
        echo "cl must gate its home-directory deletions on the witness"
        return 1
    }
    _call_line=$(grep -nF '__cl_paths_cleared ~/.cache/thumbnails' "$REPO_ROOT/scripts/08-maintenance.sh" | tail -1 | cut -d: -f1)
    _end_line=$(awk '/^function cl\(\)/{f=1; next} f && /^}/{print NR; exit}' "$REPO_ROOT/scripts/08-maintenance.sh")
    [[ -n "$_call_line" && -n "$_end_line" ]] || { echo "could not locate the call or the end of cl"; return 1; }
    (( _call_line < _end_line )) || { echo "the call must be inside cl, before it ends"; return 1; }
}

@test "read-back: __up_run_recorded needs this run's own row to have landed" {
    # The witness for `up`'s run record.  Catches: a run reporting a completed summary
    # with no row on disk behind it, and a concurrent run's interleaved append being
    # mistaken for this run's own record.
    _load_console
    source "$REPO_ROOT/scripts/08-maintenance.sh"
    local _f="$BATS_TEST_TMPDIR/maintenance-history.csv"
    local _stamp="2026-09-28T12:00:00+00:00"
    local _status

    _status=0
    __up_run_recorded "$_f" 0 "$_stamp" || _status=$?
    [[ "$_status" -ne 0 ]] || { echo "a missing metrics file must fail the read-back"; return 1; }

    printf '%s\n' "2026-09-27T12:00:00+00:00,9,0" > "$_f"
    printf '%s\n' "${_stamp},12,0" >> "$_f"
    _status=0
    __up_run_recorded "$_f" 1 "$_stamp" || _status=$?
    [[ "$_status" -eq 0 ]] || { echo "a file grown by one, ending in this run's row, must pass"; return 1; }

    # The append did not take: the count did not move.
    _status=0
    __up_run_recorded "$_f" 2 "$_stamp" || _status=$?
    [[ "$_status" -ne 0 ]] || { echo "a file that did not grow must fail the read-back"; return 1; }

    # A concurrent run appended after ours: the count grew by two.
    printf '%s\n' "2026-09-28T12:00:01+00:00,3,0" >> "$_f"
    _status=0
    __up_run_recorded "$_f" 1 "$_stamp" || _status=$?
    [[ "$_status" -ne 0 ]] || { echo "a concurrent interleaved append must fail the read-back"; return 1; }
}

@test "up: the run's row is read back before up reports its record" {
    # A WIRING assertion, deliberately: driving `up` runs twenty maintenance phases
    # (apt, brew, docker, systemd units), which a unit test must not do.  Catches the
    # helper-defined-but-never-called shape.
    local src _call_line _end_line
    src=$(< "$REPO_ROOT/scripts/08-maintenance.sh")
    [[ "$src" == *'__up_run_recorded "$metrics_file" "$_up_before" "$_up_stamp"'* ]] || {
        echo "up must read its metrics row back"
        return 1
    }
    _call_line=$(grep -nF '__up_run_recorded "$metrics_file"' "$REPO_ROOT/scripts/08-maintenance.sh" | tail -1 | cut -d: -f1)
    _end_line=$(awk '/^function up\(\)/{f=1; next} f && /^}/{print NR; exit}' "$REPO_ROOT/scripts/08-maintenance.sh")
    [[ -n "$_call_line" && -n "$_end_line" ]] || { echo "could not locate the call or the end of up"; return 1; }
    (( _call_line < _end_line )) || { echo "the call must be inside up, before it ends"; return 1; }
}

# end of file

@test "model use: healthy but serving a different model is not ONLINE" {
    _load_console
    _stub_killers
    __llm_server_stop() { : > "$SANDBOX/state/stop-called"; }
    __llm_wait_for_health() { return 0; }
    __llm_serving_identity() { printf '/models/other.gguf\n'; return 1; }
    local size="1.0G" gpu_layers=99 name="Fixture-1B" num=1 ctx=2048 file="fixture.gguf"
    printf '%s\n' "$file" > "$ACTIVE_LLM_FILE"
    rm -f "$SANDBOX/state/stop-called"
    run __model_use_wait_healthy
    [[ "$status" -ne 0 ]] || { echo "ONLINE-shaped success for the wrong model: $output"; return 1; }
    [[ "$output" == *"serving '/models/other.gguf', not fixture.gguf"* ]]
    [[ "$output" != *"ONLINE [Port"* ]]
    [[ -e "$SANDBOX/state/stop-called" ]] \
        || { echo "the wrong-model server was left running"; return 1; }
    [[ ! -f "$ACTIVE_LLM_FILE" ]]
}
