#!/usr/bin/env bats
# ==============================================================================
# E2E Bench + Autotune — Full User-Journey Test
# ==============================================================================
# Covers: model bench, model autotune, bench-triggered autotune,
#         lock/trap/cleanup, timeout handling, result persistence,
#         lock ownership safety, malformed args, post-run state restoration.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

# NAME THE POPULATION THIS FILE CAN SEE, or refuse. REPO_ROOT is derived from where THIS file
# lies, so a copy in a directory without the tree reports each case's absence as a failure of
# its own: measured 2026-12-09, a session's attachment copy at
# `tmp/<hash>/attachments/session-<uuid>/e2e-bench-autotune.bats` returned 29 reds at 12-16 ms
# each — env.sh, scripts/autotune-model.sh and bin/heavy-job all absent there — while the same
# bytes run from `tests/integration/` were 29/29 green. A run like that is indistinguishable
# from a broken checkout. A failing setup_file reports ONE `setup_file failed` naming the cause
# instead of one red per case, so nobody debugs 29 code defects that do not exist.
setup_file() {
    export REPO_ROOT
    local missing=()
    local member
    for member in env.sh scripts/autotune-model.sh bin/heavy-job
    do
        [[ -e "$REPO_ROOT/$member" ]] || missing+=("$member")
    done
    if (( ${#missing[@]} > 0 ))
    then
        echo "cannot verify: this suite is running outside its repo" >&2
        echo "  REPO_ROOT=$REPO_ROOT" >&2
        echo "  absent: ${missing[*]}" >&2
        echo "  run it from the checkout: bats tests/integration/e2e-bench-autotune.bats" >&2
        return 1
    fi
}

setup() {
    export TAC_TEST_TMPDIR="$(mktemp -d)/tac_bench_e2e"
    export HOME="$TAC_TEST_TMPDIR"
    export TAC_CACHE_DIR="$TAC_TEST_TMPDIR/cache"
    mkdir -p "$TAC_CACHE_DIR" "$TAC_TEST_TMPDIR/models" "$TAC_TEST_TMPDIR/.llm"
    echo "stub" > "$TAC_TEST_TMPDIR/models/tuned.gguf"
    echo "stub" > "$TAC_TEST_TMPDIR/models/untuned.gguf"

    cat > "$TAC_TEST_TMPDIR/.llm/models.conf" <<'REGISTRY'
#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram
1|Tuned Model|tuned.gguf|0.5G|Q4_K_M/q8_0|llama|24|8192|4|1024|256|1|256|native|auto|on|88.5|yes|yes|no
2|Untuned Model|untuned.gguf|0.5G|Q4_K_M/q8_0|llama|24|4096|4|1024|256|1|256|native|auto|on|0|no|no|no
3|Missing File|missing.gguf|0.5G|Q4_K_M/q8_0|llama|24|4096|4|1024|256|1|256|native|auto|on|0|no|no|no
REGISTRY

    source "$REPO_ROOT/env.sh"

    # Override paths AFTER sourcing so we don't touch the real registry.
    # 01-constants.sh sets LLM_REGISTRY to the real path; we must override.
    export LLM_REGISTRY="$TAC_TEST_TMPDIR/.llm/models.conf"
    export LLAMA_MODEL_DIR="$TAC_TEST_TMPDIR/models"
    export ACTIVE_LLM_FILE="$TAC_TEST_TMPDIR/.llm/active_llm"
    export LLM_TPS_CACHE="$TAC_TEST_TMPDIR/.llm/last_tps"
    export LLM_AUTOTUNE_LOCK_FILE="$TAC_TEST_TMPDIR/.llm/autotune.lock"
    export LLM_BENCH_LOCK_FILE="$TAC_TEST_TMPDIR/.llm/bench.lock"
    export LLM_BENCH_PID_FILE="$TAC_TEST_TMPDIR/.llm/bench.pid"
    # The bench suspends llama-watchdog.timer for its duration and restores it on exit.
    # Pointing that at a name that cannot exist keeps a TEST from stopping and starting
    # the real user service: measured 2026-09-18 14:17:53, journalctl -u llama-watchdog.timer
    # showed Stopped+Started around one [F1] run, and a test that can start the scheduler
    # mid-run can disturb someone else's GPU run (the investigator's 18th briefing).
    export LLM_BENCH_WATCHDOG_TIMER="$TAC_TEST_TMPDIR/fake-watchdog.timer"
    # The CUDA-suspend MARKER is the other half of that same rule, and it was missed.
    # bin/llama-watchdog.sh:362 defaults it to /dev/shm/llama-watchdog-cuda.suspend, so
    # `__model_bench` below (line ~203) wrote a REAL production suspend marker: the
    # watchdog then saw a live owner, suspended the real coder/embedding/measure lanes,
    # and the owner died with the test -- 53 acquires to 12 releases on 2026-11-14, and
    # 121 "NOT HELD" events before anyone noticed. 04-watchdog.bats:32 has had this line
    # since it was written; the e2e suite calls the same function without it.
    # Pointing the marker at the sandbox is what makes the take hermetic.
    export LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="$TAC_TEST_TMPDIR/fake-watchdog-cuda.suspend"
    # THE STOPS, and this is the part the marker does NOT cover -- measured 2026-11-14.
    # LLAMA_WATCHDOG_CUDA_SUSPEND_FILE decides where the hold is RECORDED; it does not
    # decide what gets STOPPED.  bin/_tac-bin-lib.sh:1176 stops three LITERAL watchdog
    # unit names and :1224 stops "$_lane" -- and neither reads the marker.  So a
    # perfectly sandboxed claim still took the CUDA tier down: journalctl shows
    # llama-watchdog.timer/-guard.timer at 18:08:10 and 18:42:12, the embedding lane at
    # 18:08:11/18:42:12 and the coder lane at 18:08:15/18:42:17, during runs whose
    # marker was already in the sandbox.
    #
    # Exporting LLAMA_CUDA_LANE_UNIT / LLM_AUTOTUNE_CENSUS here does NOT work, and the
    # attempt is recorded because it is the trap: tools/host-profile.sh:442 UNSETS both
    # before applying the profile, so a caller's value is discarded by design.  Measured
    # with both exported: `source env.sh` still yields the real coder/embedding units.
    # The fix is the TAC_TEST_TMPDIR predicate in _tac_cleanroom_enter, which refuses
    # the stops outright; TAC_TEST_TMPDIR is set by every sandboxing suite and by
    # nothing in production.
    # THE ADAPTER BUDGET IS HOST STATE, AND THIS SUITE READ IT (measured 2026-11-17).
    # `__model_bench`'s first act is `_tac_adapter_health_check`, which reads
    # /dev/shm/autotune-cuda-cycles-<boot> and /dev/shm/autotune-degrade-stalls-<boot>.
    # On a runner whose budget is spent the gate returns before the code under test:
    # [E1] then failed on "already active" (the lock was never consulted) and [F3] on
    # "the bench never addressed LLM_BENCH_WATCHDOG_TIMER" (the stubbed systemctl was
    # never called). Both are the gate pre-empting the test, not the behaviour being
    # wrong — the suite passed on a fresh boot and failed on a spent one. Point both
    # counters at the sandbox so the case measures the bench, not this box's boot.
    export CUDA_CYCLE_FILE="$TAC_TEST_TMPDIR/cuda-cycles"
    export CUDA_STALL_FILE="$TAC_TEST_TMPDIR/cuda-stalls"
    # ...and the third gate inside the same check reads dmesg, which is why the X64 runner
    # reddened for a DIFFERENT reason than ARM64 with the identical symptom (measured on run
    # 43991753373: ARM64 said "CUDA context-cycle budget reached (63 >= 60)", X64 said
    # "critical dxgkrnl GPU errors in dmesg (-12/-75/wait timeout)").  Both are that box's
    # boot, not this bench.  _tac_dxg_health_check (bin/_tac-bin-lib.sh:1062) takes its
    # command from TAC_DMESG_BIN, so a stub that prints nothing and exits 0 is a clean log.
    printf '#!/usr/bin/env bash\nexit 0\n' > "$TAC_TEST_TMPDIR/stub-dmesg"
    chmod +x "$TAC_TEST_TMPDIR/stub-dmesg"
    export TAC_DMESG_BIN="$TAC_TEST_TMPDIR/stub-dmesg"
    export LLM_KEEPER_DIR="$TAC_TEST_TMPDIR"
    export LLAMA_DRIVE_ROOT="$TAC_TEST_TMPDIR"
    export LLM_BENCH_MODEL_TIMEOUT=10
    export LLM_BENCH_LOCK_WAIT_SECONDS=1
    # The box-wide heavy-job lock is SERIALISATION, not something a test should ever contend
    # for: point it under the test tmpdir so a case can never queue behind — or hold off — a
    # real heavy job on this box (and so a case that deliberately holds it is hermetic).
    export HEAVY_JOB_LOCK="$TAC_TEST_TMPDIR/heavy-job.lock"
    # The pointer holds the model FILE name (the row's identity), not a row number.
    echo "tuned.gguf" > "$ACTIVE_LLM_FILE"
}

teardown() {
    # Everything lives under $TAC_TEST_TMPDIR (the setup overrides
    # LLM_BENCH_LOCK_FILE / LLM_AUTOTUNE_LOCK_FILE / LLM_BENCH_PID_FILE);
    # do NOT touch the real /tmp/llm-* host locks here.
    rm -rf "$TAC_TEST_TMPDIR" 2>/dev/null || true
}

_s() { source "$REPO_ROOT/env.sh"; }

# ===== A) PREFLIGHT ==========================================================

@test "[A1] Preflight: no bench/autotune traps in initial state" {
    local e; e=$(trap -p EXIT || true)
    [[ "$e" != *"__bench_cleanup"* ]]
    [[ "$e" != *"__autotune_unlock"* ]]
}

@test "[A2] Preflight: no stale lock files" {
    rm -f "$LLM_AUTOTUNE_LOCK_FILE" "$LLM_BENCH_LOCK_FILE" "$LLM_BENCH_PID_FILE"
    [[ ! -f "$LLM_AUTOTUNE_LOCK_FILE" ]]
    [[ ! -f "$LLM_BENCH_LOCK_FILE" ]]
    [[ ! -f "$LLM_BENCH_PID_FILE" ]]
}

# ===== B) FUNCTION DEFINITION TESTS (from source in setup) ===================

@test "[B1] Bench: __model_bench has singleton guard and cleanup" {
    local src; src=$(declare -f __model_bench 2>/dev/null)
    # The singleton guard was lifted into __bench_acquire_singleton on
    # 2027-01-01 (100-line ratchet); pin the seam, not the old inline shape:
    # __model_bench must call the helper, and the helper must clean stale
    # locks before acquiring.
    [[ "$src" == *"__bench_acquire_singleton"* ]]
    local helper; helper=$(declare -f __bench_acquire_singleton 2>/dev/null)
    [[ "$helper" == *"__tac_cleanup_stale_locks"* ]]
    [[ "$src" == *"bench_lock_fd"* ]]
    [[ "$src" == *"__bench_cleanup"* ]]
    [[ "$src" == *"__bench_restore_traps"* ]]
    [[ "$src" == *'rm -f "$bench_lock_file"'* ]]
    [[ "$src" != *'rm -f "${LLM_AUTOTUNE_LOCK_FILE'* ]]
    # The guard-file removals must take the PID file with them.  Both explicit exit paths
    # used to remove only the lock and then call __bench_restore_traps — which discards
    # __bench_cleanup, the ONLY place the PID file was removed.  Measured 2026-09-18: a
    # completed bench left /tmp/llm-bench.pid holding dead PID 1217528, with no lock file
    # beside it, which is what made 10-clean-orphans state-dependent.  The success path
    # cannot be exercised without a real model load, so it is pinned structurally here;
    # the early-exit path is covered behaviourally by [F2].
    [[ "$src" == *'rm -f "$bench_lock_file" "$bench_pid_file"'* ]]
}

@test "[B2] Autotune: autotune-model.sh validates the model reference (number or file)" {
    local src; src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *"Usage: autotune-model.sh MODEL_NUM|MODEL_FILE"* ]]
    [[ "$src" == *"is not a model file in the registry"* ]]
}

@test "[B3] Autotune: autotune-model.sh loads the shared helpers" {
    local src; src=$(< "$REPO_ROOT/scripts/autotune-model.sh")
    [[ "$src" == *"source env.sh"* ]]
    # v73 (card f5bf87bc): the profile modules load through the shared sub-module loader,
    # which REPORTS a missing or failing module, instead of the old
    # `source scripts/<mod>.sh 2>/dev/null || true` that discarded both.  The pin is the
    # loader call plus the modules it loads, not the removed literal.
    [[ "$src" == *"__tac_source_submodules"* ]]
    [[ "$src" == *"11-llm-manager"* ]]
    [[ "$src" == *"01-constants"* ]]
}

@test "[B4] Bench: __model_bench restores INT, TERM, EXIT traps" {
    local src; src=$(declare -f __model_bench 2>/dev/null)
    [[ "$src" == *"__bench_prev_int_trap"* ]]
    [[ "$src" == *"__bench_prev_term_trap"* ]]
    [[ "$src" == *"__bench_prev_exit_trap"* ]]
    [[ "$src" == *"__bench_restore_traps"* ]]
}

@test "[B5] Autotune: autotune-model.sh exists and is executable" {
    [[ -f "$REPO_ROOT/scripts/autotune-model.sh" ]]
    [[ -x "$REPO_ROOT/scripts/autotune-model.sh" ]]
}

# ===== C) AUTOTUNE PERSISTENCE ===============================================

@test "[C4] Autotune: profile_save exists and is callable" {
    declare -f __llm_autotune_profile_save >/dev/null 2>&1
}

# ===== D) FAILURE PATH =======================================================

@test "[D1] Failure: autotune non-existent model fails fast" {
    run timeout 3 bash "$REPO_ROOT/scripts/autotune-model.sh" 99999
    [[ "$status" -ne 124 ]]
    [[ "$output" == *"not found"* || "$output" == *"Error"* ]]
}

@test "[D2] Failure: autotune missing model number" {
    run timeout 3 bash "$REPO_ROOT/scripts/autotune-model.sh"
    [[ "$status" -ne 124 ]]
    [[ "$output" == *"Usage"* || "$output" == *"MODEL_NUM"* ]]
}

@test "[D3] Failure: autotune invalid model reference" {
    run timeout 3 bash "$REPO_ROOT/scripts/autotune-model.sh" notanumber
    [[ "$status" -ne 124 ]]
    [[ "$output" == *"not a model file in the registry"* ]]
}

@test "[D4] Failure: autotune exits on missing registry" {
    local fake_registry="$TAC_TEST_TMPDIR/no-such-registry.conf"
    run timeout 3 bash -c "LLM_REGISTRY='$fake_registry' bash '$REPO_ROOT/scripts/autotune-model.sh' 1 2>/dev/null || true"
    [[ "$status" -ne 124 ]]
}

@test "[D5] Failure: autotune exits on missing model file" {
    # Create a fake registry entry pointing to non-existent file
    local fake_registry="$TAC_TEST_TMPDIR/fake-registry.conf"
    echo "999|FakeModel|nonexistent.gguf|1.0G|Q4_K_M/q8_0|llama|999|4096|4|1024|256|1|256|native|auto|on|0|no|no|no" > "$fake_registry"
    # Capture stderr: the refusal under test is an ERROR, so it belongs on stderr (style
    # checklist 5.4, Wayne's ruling 2026-09-17).  This test asserts the refusal is REPORTED,
    # and `2>/dev/null` here discarded exactly the output it was checking for.
    run timeout 5 bash -c "LLM_REGISTRY='$fake_registry' LLAMA_MODEL_DIR='$TAC_TEST_TMPDIR' bash '$REPO_ROOT/scripts/autotune-model.sh' 999 2>&1 || true"
    [[ "$status" -ne 124 ]]
    [[ "$output" == *"not found"* || "$output" == *"Error"* ]]
}

@test "[D6] Failure: an invalid model is refused BEFORE the heavy-job lock (never queues)" {
    # The regression the red CI exposed: the heavy-job lock was taken at the very top of
    # the script, so an invalid invocation QUEUED behind a running heavy job and only
    # failed when that job finished — the caller's own timeout then reported 124 ("a
    # hang") rather than the refusal the script owes.  Hold the lock for real and assert
    # the refusal is still immediate.
    "$REPO_ROOT/bin/heavy-job" sleep 10 &
    local _hj=$!
    local _i
    for _i in $(seq 1 50); do
        "$REPO_ROOT/bin/heavy-job" --status | grep -q BUSY && break
        sleep 0.1
    done
    run timeout 3 bash "$REPO_ROOT/scripts/autotune-model.sh" 99999
    kill "$_hj" 2>/dev/null || true
    wait "$_hj" 2>/dev/null || true
    [[ "$status" -ne 124 ]]
    [[ "$output" == *"not found"* || "$output" == *"Error"* ]]
}

# ===== E) CONCURRENCY / LOCKING SAFETY =======================================

@test "[E1] Lock: bench singleton prevents concurrent run" {
    # The flock lives on the never-unlinked .mutex; $LLM_BENCH_LOCK_FILE is the
    # PID marker.  Locking the marker would no longer exclude a bench.
    exec {fd}>"$LLM_BENCH_LOCK_FILE.mutex"
    flock -x "$fd"
    echo "$$" > "$LLM_BENCH_LOCK_FILE"
    run __model_bench
    [[ "$output" == *"already active"* ]]
    [[ "$status" -ne 0 ]]
    flock -u "$fd"; exec {fd}>&-; rm -f "$LLM_BENCH_LOCK_FILE"
}

@test "[E2] Lock: autotune-model.sh respects bench singleton lock" {
    # The flock lives on the never-unlinked .mutex; $LLM_BENCH_LOCK_FILE is the
    # PID marker.  Locking the marker would no longer exclude a bench.
    exec {fd}>"$LLM_BENCH_LOCK_FILE.mutex"
    flock -x "$fd"
    echo "$$" > "$LLM_BENCH_LOCK_FILE"
    run timeout 10 bash -c "source '$REPO_ROOT/env.sh' >/dev/null || exit 125; \
        LLM_BENCH_LOCK_FILE='$LLM_BENCH_LOCK_FILE' bash '$REPO_ROOT/scripts/autotune-model.sh' 1 2>/dev/null || true"
    # Should not block indefinitely — the lock exists but autotune-model.sh
    # doesn't acquire the bench lock itself (skip-lock mode).
    [[ "$status" -ne 124 ]]
    [[ "$status" -ne 125 ]]
    flock -u "$fd"; exec {fd}>&-; rm -f "$LLM_BENCH_LOCK_FILE"
}

@test "[E3] Lock: autotune failure preserves pre-existing lock" {
    echo "424242" > "$LLM_AUTOTUNE_LOCK_FILE"
    run timeout 3 bash -c "LLM_AUTOTUNE_LOCK_FILE='$LLM_AUTOTUNE_LOCK_FILE' bash '$REPO_ROOT/scripts/autotune-model.sh' 99999 2>/dev/null || true"
    [[ -f "$LLM_AUTOTUNE_LOCK_FILE" ]]
    rm -f "$LLM_AUTOTUNE_LOCK_FILE"
}

@test "[E4] Lock: skip-lock mode preserves existing lock file" {
    echo "424242" > "$LLM_BENCH_LOCK_FILE"
    run timeout 5 bash -c "source '$REPO_ROOT/env.sh' >/dev/null || exit 125; \
        LLM_BENCH_LOCK_FILE='$LLM_BENCH_LOCK_FILE' LLM_AUTOTUNE_SKIP_LOCK=1 \
        bash '$REPO_ROOT/scripts/autotune-model.sh' 99999 2>/dev/null || true"
    [[ "$status" -ne 125 ]]
    [[ -f "$LLM_BENCH_LOCK_FILE" ]]
    rm -f "$LLM_BENCH_LOCK_FILE"
}

@test "[E5] Lock: skip-lock does not clobber PID in lock file" {
    local other_pid=424242
    echo "$other_pid" > "$LLM_BENCH_LOCK_FILE"
    run timeout 5 bash -c "source '$REPO_ROOT/env.sh' >/dev/null || exit 125; \
        LLM_BENCH_LOCK_FILE='$LLM_BENCH_LOCK_FILE' LLM_AUTOTUNE_SKIP_LOCK=1 \
        bash '$REPO_ROOT/scripts/autotune-model.sh' 99999 2>/dev/null || true"
    [[ "$status" -ne 125 ]]
    [[ -f "$LLM_BENCH_LOCK_FILE" ]]
    local stored; stored=$(cat "$LLM_BENCH_LOCK_FILE")
    [[ "$stored" == "$other_pid" ]]
    rm -f "$LLM_BENCH_LOCK_FILE"
}

@test "[E6] Lock: __tac_cleanup_stale_locks removes orphaned files" {
    local dead_pid=99999
    echo "$dead_pid" > "$LLM_BENCH_LOCK_FILE"
    echo "$dead_pid" > "$LLM_BENCH_PID_FILE"
    echo "$dead_pid" > "$LLM_AUTOTUNE_LOCK_FILE"
    __tac_cleanup_stale_locks
    [[ ! -f "$LLM_BENCH_LOCK_FILE" ]]
    [[ ! -f "$LLM_BENCH_PID_FILE" ]]
    [[ ! -f "$LLM_AUTOTUNE_LOCK_FILE" ]]
}

@test "[E7] Lock: __tac_cleanup_stale_locks preserves lock held by our PID" {
    # Must use exec flock to hold an fd, not just echo PID — lsof check
    # requires an actual open file descriptor.
    # The flock lives on the never-unlinked .mutex; $LLM_BENCH_LOCK_FILE is the
    # PID marker.  Locking the marker would no longer exclude a bench.
    exec {fd}>"$LLM_BENCH_LOCK_FILE.mutex"
    flock -x "$fd"
    # A real bench writes the marker after taking the mutex; the reaper probes
    # the mutex, so this is the complete held state.
    echo "$$" > "$LLM_BENCH_LOCK_FILE"
    __tac_cleanup_stale_locks
    [[ -f "$LLM_BENCH_LOCK_FILE" ]]
    flock -u "$fd"
    exec {fd}>&-
    rm -f "$LLM_BENCH_LOCK_FILE"
}

@test "[E8] Lock: __tac_cleanup_stale_locks reaps keeper sleeps outside live model shells" {
    # A keeper for THIS directory: cwd = LLM_KEEPER_DIR, and NO PID file, so it
    # can only be reaped by the cwd-scoped fallback.
    ( cd "$LLM_KEEPER_DIR" && exec sleep 3600 ) &
    local keeper_pid=$!
    # An unrelated sleep in a different directory must NOT be reaped.
    ( cd / && exec sleep 3600 ) &
    local stranger_pid=$!

    __tac_cleanup_stale_locks

    ! kill -0 "$keeper_pid" 2>/dev/null
    kill -0 "$stranger_pid" 2>/dev/null
    kill "$stranger_pid" 2>/dev/null || true

    # A keeper that BELONGS to a live model shell must be SPARED even though its
    # cwd is the keeper dir. Topology: model shell -> keeper subshell -> sleep.
    # The live registry holds only the model-shell PID, so an ownership check
    # against the sleep's PARENT (the keeper subshell) wrongly reaps a live
    # keeper and closes the FIFO that keeps llama-server's stdin open.
    cat > "$TAC_TEST_TMPDIR/live-keeper.sh" <<EOS
cd "$LLM_KEEPER_DIR" || exit 1
sleep 3600
EOS
    ( bash "$TAC_TEST_TMPDIR/live-keeper.sh" & wait ) &
    local ms_pid=$!
    echo "$ms_pid" > "/tmp/llm-modelshell.e2e-test-$$.pid"
    local keeper_sub="" live_sleep="" _i
    for _i in $(seq 1 40); do
        keeper_sub=$(pgrep -P "$ms_pid" -f 'live-keeper' 2>/dev/null | head -1)
        if [[ -n "$keeper_sub" ]]; then
            live_sleep=$(pgrep -P "$keeper_sub" -f 'sleep 3600' 2>/dev/null | head -1)
        fi
        [[ -n "$live_sleep" ]] && break
        sleep 0.2
    done
    [[ -n "$live_sleep" ]]

    __tac_cleanup_stale_locks

    # Live keeper spared.
    kill -0 "$live_sleep" 2>/dev/null

    kill "$live_sleep" 2>/dev/null || true
    kill "$keeper_sub" 2>/dev/null || true
    kill "$ms_pid" 2>/dev/null || true
    rm -f "/tmp/llm-modelshell.e2e-test-$$.pid"
}

# ===== F) STATE RESTORATION ==================================================

@test "[F1] Restoration: bench does not leak traps into parent shell" {
    local pre_i pre_t
    pre_i=$(trap -p INT || true)
    pre_t=$(trap -p TERM || true)

    # Copy vars for subshell
    local vars="LLM_REGISTRY=$LLM_REGISTRY LLM_BENCH_LOCK_FILE=$LLM_BENCH_LOCK_FILE \
LLM_BENCH_PID_FILE=$LLM_BENCH_PID_FILE LLAMA_MODEL_DIR=$LLAMA_MODEL_DIR \
ACTIVE_LLM_FILE=$ACTIVE_LLM_FILE LLM_TPS_CACHE=$LLM_TPS_CACHE \
LLAMA_DRIVE_ROOT=$LLAMA_DRIVE_ROOT LLM_BENCH_MODEL_TIMEOUT=10 \
LLM_BENCH_LOCK_WAIT_SECONDS=1"
    # Use empty registry to prevent real model loading
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' > "$TAC_TEST_TMPDIR/.bench_trap_registry"
    local e_reg="$TAC_TEST_TMPDIR/.bench_trap_registry"

    run bash -c "source '$REPO_ROOT/env.sh' >/dev/null || exit 125; \
        $vars LLM_REGISTRY=$e_reg \
        pi=\$(trap -p INT || true); pt=\$(trap -p TERM || true); \
        __model_bench >/dev/null 2>&1 || true; \
        po=\$(trap -p INT || true); pt2=\$(trap -p TERM || true); \
        [[ \"\$po\" == \"\$pi\" ]] || { echo 'INT LEAK'; exit 1; }; \
        [[ \"\$pt2\" == \"\$pt\" ]] || { echo 'TERM LEAK'; exit 1; }; \
        echo 'TRAPS_OK'"
    [[ "$output" == "TRAPS_OK" ]]
}

@test "[F2] Restoration: a bench leaves no lock or PID guard file behind" {
    # An empty registry takes the bench's early-exit path ("[No on-disk models]"), which
    # removed the lock file and then called __bench_restore_traps — discarding
    # __bench_cleanup, the only thing that removed the PID file.  The normal exit path had
    # the same omission.  Measured 2026-09-18: a completed bench left /tmp/llm-bench.pid
    # holding dead PID 1217528 with no lock beside it, which is what made 10-clean-orphans
    # state-dependent.
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' > "$TAC_TEST_TMPDIR/.empty_registry"

    run bash -c "source '$REPO_ROOT/env.sh' >/dev/null || exit 125; \
        LLM_REGISTRY='$TAC_TEST_TMPDIR/.empty_registry' \
        LLM_BENCH_LOCK_FILE='$LLM_BENCH_LOCK_FILE' \
        LLM_BENCH_PID_FILE='$LLM_BENCH_PID_FILE' \
        LLM_BENCH_WATCHDOG_TIMER='$LLM_BENCH_WATCHDOG_TIMER' \
        __model_bench >/dev/null 2>&1 || true"

    [[ "$status" -ne 125 ]]
    [[ ! -f "$LLM_BENCH_PID_FILE" ]]
    [[ ! -f "$LLM_BENCH_LOCK_FILE" ]]
}

@test "[F3] Bench addresses the watchdog timer only through LLM_BENCH_WATCHDOG_TIMER" {
    # The suite used to stop and restart the REAL llama-watchdog.timer: measured
    # 2026-09-18 14:17:53, journalctl -u llama-watchdog.timer showed Stopped+Started around
    # a single [F1] run.  A test that can start the scheduler mid-run can disturb someone
    # else's GPU run, so the unit name is an override and the stub below records every
    # systemctl argument this bench makes.
    #
    # THE RULE NARROWED IN v128 (2026-11-12), deliberately: __model_bench now enters the
    # shared clean-room when it owns the card, and _tac_cleanroom_enter holds the REAL
    # watchdog units (llama-watchdog.timer, llama-watchdog-guard.timer, the service) so a
    # measurement is uncontended.  That is the feature, and this case asserted its absence
    # — it went red the moment the bench stopped being "only through the override".
    # What still holds, and is what the 2026-09-18 incident was about, is that the bench
    # does not RESTART a watchdog it did not hold: a start/restart of the real timer would
    # revive a tenant mid-run.  Clean-room only ever stops, and restores what it stopped.
    local bin="$TAC_TEST_TMPDIR/stubbin"
    mkdir -p "$bin"
    cat > "$bin/systemctl" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$SYSTEMCTL_LOG"
exit 0
EOS
    chmod +x "$bin/systemctl"
    local calls="$TAC_TEST_TMPDIR/systemctl.calls"
    : > "$calls"
    printf '%s\n' '#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram' > "$TAC_TEST_TMPDIR/.empty_registry"

    # DRIVE THE SHIPPED FUNCTION, not the whole bench.  The 2026-12-11 library split
    # (0dd7ef3b) put the "No on-disk models" exit AHEAD of the timer block, so an
    # empty-registry __model_bench now returns before it ever asks systemctl (verified:
    # zero calls), and this case's premise became unreachable.  The contract is the
    # FUNCTION's: it takes the caller's resolved override and STOPs only.  A stub
    # systemctl makes that observable with no registry, model or GPU.
    run env PATH="$bin:$PATH" SYSTEMCTL_LOG="$calls" bash -c "source '$REPO_ROOT/env.sh' >/dev/null || exit 125; \
        LLM_BENCH_WATCHDOG_TIMER='$LLM_BENCH_WATCHDOG_TIMER' \
        was_active=0; __bench_watchdog_hold was_active \"\$LLM_BENCH_WATCHDOG_TIMER\"; \
        printf 'active=%s\n' \"\$was_active\""

    [[ "$status" -ne 125 ]]
    [[ "$output" == *"active=1"* ]] || {
        printf 'output:\n%s\n' "$output"
        echo "FAIL: an ACTIVE stub timer was not recorded by the hold"
        return 1
    }
    # A stub that answered nothing would prove nothing about which name is used.
    local seen; seen=$(cat "$calls" 2>/dev/null || true)
    # 1. The timer handling goes through the override.
    [[ "$seen" == *fake-watchdog.timer* ]] || {
        printf 'systemctl calls the hold made:\n%s\n' "${seen:-<none>}"
        echo "FAIL: the bench never addressed LLM_BENCH_WATCHDOG_TIMER"
        return 1
    }
    # 2. It never names the REAL timer literally.
    [[ "$seen" != *"llama-watchdog.timer"* ]] || {
        printf 'systemctl calls the hold made:\n%s\n' "$seen"
        echo "FAIL: the hold addressed the literal llama-watchdog.timer"
        return 1
    }
    # 3. It never STARTS or RESTARTS a watchdog — the 2026-09-18 hazard.  A stop is
    #    clean-room holding the unit, which v128 made deliberate; a start would revive
    #    a tenant mid-measurement, which is the thing that must not happen.
    if grep -E -- '--user (start|restart|try-restart|reload-or-restart) ' <<< "$seen" >/dev/null
    then
        printf 'systemctl calls the hold made:\n%s\n' "$seen"
        echo "FAIL: the bench STARTS a watchdog unit — that revives a tenant mid-run"
        return 1
    fi

    # 4. And the property the reorder gives us: with nothing to measure, the bench
    #    touches NO timer at all.  A stopped timer is a change to the box; an empty
    #    registry should make none.
    : > "$calls"
    run env PATH="$bin:$PATH" SYSTEMCTL_LOG="$calls" TAC_BENCH_HERMETIC=1 \
        bash -c "source '$REPO_ROOT/env.sh' >/dev/null || exit 125; \
            LLM_REGISTRY='$TAC_TEST_TMPDIR/.empty_registry' \
            LLM_BENCH_LOCK_FILE='$LLM_BENCH_LOCK_FILE' \
            LLM_BENCH_PID_FILE='$LLM_BENCH_PID_FILE' \
            LLM_BENCH_WATCHDOG_TIMER='$LLM_BENCH_WATCHDOG_TIMER' \
            __model_bench >/dev/null 2>&1 || true"

    [[ "$status" -ne 125 ]]
    [[ ! -s "$calls" ]] || {
        printf 'systemctl calls an empty-registry bench made:\n%s\n' "$(cat "$calls")"
        echo "FAIL: a bench with nothing to measure changed a timer"
        return 1
    }
}

# ===== G) REGRESSION: EXISTING SUITE ALIGNMENT ===============================

@test "[G1] Regression: existing autotune unit tests pass" {
    run bats --tap "$REPO_ROOT/tests/tactical-console.bats" --filter "autotune" 2>&1
    [[ "$status" -eq 0 ]] && [[ "$output" != *"not ok"* ]]
}

@test "[G2] Regression: existing bench unit tests pass" {
    run bats --tap "$REPO_ROOT/tests/tactical-console.bats" --filter "bench|Bench" 2>&1
    # A filter that matches nothing would exit 0 with no tests — require a real
    # selection so the test cannot pass vacuously.
    [[ "$output" == *"ok "* ]]
    [[ "$status" -eq 0 ]] && [[ "$output" != *"not ok"* ]]
}

@test "[G3] Regression: existing model-lifecycle integration tests pass" {
    run bash -c "cd $REPO_ROOT && bats --tap $REPO_ROOT/tests/integration/02-model-lifecycle.bats 2>&1 | grep -c 'not ok'"
    [[ "$output" == "0" ]]
}

@test "[G4] Regression: __tac_cleanup_stale_locks function exists" {
    declare -f __tac_cleanup_stale_locks >/dev/null
}

# ===== H) SUITE SELF-CHECK ===================================================

@test "[H1] Guard: a copy outside its repo reports ONE cause, not one red per case" {
    # The precondition in setup_file is only worth having if it fires, so build the 2026-12-09
    # shape here: this file alone, in a directory with no tree beside it.  The failure this
    # catches is a guard that is present but never reached — a copy that still reports one red
    # per case, which is what made 29 absences read as 29 defects.
    #
    # The marker stops this case recursing into itself: with the guard REMOVED the copy gets
    # past setup_file and would copy itself again for ever.
    if [[ -n "${QWEN_SUITE_GUARD_PROBE:-}" ]]; then
        skip "inside the guard probe"
    fi

    local isolated="$BATS_TEST_TMPDIR/isolated"
    mkdir -p "$isolated/tests/integration"
    cp "$BATS_TEST_FILENAME" "$isolated/tests/integration/"

    run timeout 60 env QWEN_SUITE_GUARD_PROBE=1 \
        bats "$isolated/tests/integration/e2e-bench-autotune.bats"
    [ "$status" -ne 0 ]
    grep -q 'cannot verify: this suite is running outside its repo' <<<"$output"
    # ONE failing line: the setup_file, not one per case.
    [ "$(grep -c '^not ok' <<<"$output")" -eq 1 ]
}
