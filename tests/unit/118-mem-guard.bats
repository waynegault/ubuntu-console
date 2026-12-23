#!/usr/bin/env bats
# =============================================================================
# Mem guard (2026-12-23): bin/_tac-mem-guard.sh — the gb10-guard
# principle adapted (RTX Spark shortlist item 1): pre-flight fit check
# before load, cross-process allocation lock, MemFree-aware telemetry.
#
# The stub meminfo carries the shape captured live on the ASUS
# 2026-12-23 (MemTotal 98,676,208 kB, MemFree 9,427,504 kB,
# MemAvailable 71,919,496 kB, Cached 64,674,996 kB): MemAvailable is
# mostly page cache, which is exactly the divergence the guard exists
# to name.  Hermetic: stub meminfo + temp lock, no GPU, no model load.
# =============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    TMP="$(mktemp -d)"
    export HOME="$TMP/home"; mkdir -p "$HOME"
    cat > "$TMP/meminfo" <<'MEMINFO'
MemTotal:       98676208 kB
MemFree:         9427504 kB
MemAvailable:   71919496 kB
Buffers:         1051408 kB
Cached:         64674996 kB
SwapTotal:      25165824 kB
SwapFree:       24930884 kB
MEMINFO
    export TAC_MEM_GUARD_MEMINFO="$TMP/meminfo"
    export TAC_MEM_GUARD_LOCK="$TMP/alloc.lock"
    unset TAC_MEM_GUARD TAC_MEM_GUARD_HELD
}

teardown() { rm -rf "$TMP"; }

_guard() {
    run bash -c 'source "$1/bin/_tac-mem-guard.sh"; shift; "$@"' _ "$REPO_ROOT" "$@"
}

@test "telemetry reports MemFree beside MemAvailable and the cache gap" {
    _guard _tac_mem_guard_telemetry 20000
    [ "$status" -eq 0 ]
    [[ "$output" == *"total_mb=96363"* ]]
    [[ "$output" == *"free_mb=9206"* ]]
    [[ "$output" == *"avail_mb=70233"* ]]
    [[ "$output" == *"cache_gap_mb=61027"* ]]
    [[ "$output" == *"need_mb=20000"* ]]
}

@test "a load that fits MemFree outright is ok" {
    _guard _tac_mem_guard_check 4096 12288 1
    [ "$status" -eq 0 ]
    [ "$output" = "ok" ]
}

@test "a load that only fits by reclaiming cache warns, naming both figures" {
    _guard _tac_mem_guard_check 40000 12288 1
    [ "$status" -eq 0 ]
    [[ "$output" == warn:*"MemFree 9206 MiB"* ]]
    [[ "$output" == *"MemAvailable 70233 MiB"* ]]
}

@test "need plus reserve past MemAvailable refuses before any load" {
    _guard _tac_mem_guard_check 60000 12288 1
    [ "$status" -eq 1 ]
    [[ "$output" == refuse:*"exceeds MemAvailable 70233 MiB"* ]]
}

@test "MemFree below the floor refuses on a shared host despite high MemAvailable" {
    sed -i 's/^MemFree:.*/MemFree:          512000 kB/' "$TMP/meminfo"
    _guard _tac_mem_guard_check 4096 0 1
    [ "$status" -eq 1 ]
    [[ "$output" == refuse:*"below the 1024 MiB floor"* ]]
}

@test "the MemFree floor does not gate a non-shared host" {
    sed -i 's/^MemFree:.*/MemFree:          512000 kB/' "$TMP/meminfo"
    _guard _tac_mem_guard_check 4096 0 0
    [ "$status" -eq 0 ]
    [ "$output" = "ok" ]
}

@test "unreadable meminfo is unknown (rc 2), never a silent ok" {
    export TAC_MEM_GUARD_MEMINFO="$TMP/absent"
    _guard _tac_mem_guard_check 4096 0 1
    [ "$status" -eq 2 ]
    [[ "$output" == unknown:* ]]
}

@test "opt-out by name passes the check and takes no lock" {
    export TAC_MEM_GUARD=off
    _guard _tac_mem_guard_check 999999 0 1
    [ "$status" -eq 0 ]
    [ "$output" = "ok" ]
    run bash -c 'source "$1/bin/_tac-mem-guard.sh"
        _tac_mem_guard_alloc_acquire test; echo "rc=$? held=${TAC_MEM_GUARD_HELD:-unset}"' \
        _ "$REPO_ROOT"
    [[ "$output" == *"rc=0 held=unset"* ]]
}

@test "allocation lock excludes a second process, then frees on release" {
    bash -c 'source "$1/bin/_tac-mem-guard.sh"
        _tac_mem_guard_alloc_acquire holder || exit 9
        touch "$2/held"; sleep 3; _tac_mem_guard_alloc_release' \
        _ "$REPO_ROOT" "$TMP" &
    holder_pid=$!
    for _ in $(seq 1 50); do [ -e "$TMP/held" ] && break; sleep 0.1; done
    [ -e "$TMP/held" ]
    export TAC_MEM_GUARD_LOCK_WAIT_S=0
    _guard _tac_mem_guard_alloc_acquire contender
    [ "$status" -eq 3 ]
    [[ "$output" == *"allocation lock busy"* ]]
    [[ "$output" == *"label=holder"* ]]
    wait "$holder_pid"
    _guard _tac_mem_guard_alloc_acquire contender
    [ "$status" -eq 0 ]
}

@test "lock is re-entrant in-process and pass-through for a holder's child" {
    run bash -c 'source "$1/bin/_tac-mem-guard.sh"
        _tac_mem_guard_alloc_acquire outer || exit 9
        _tac_mem_guard_alloc_acquire inner || exit 10
        bash -c '\''source "$1/bin/_tac-mem-guard.sh"
            _tac_mem_guard_alloc_acquire child || exit 11
            _tac_mem_guard_alloc_release'\'' _ "$1" || exit 12
        _tac_mem_guard_alloc_release
        TAC_MEM_GUARD_LOCK_WAIT_S=0 env -u TAC_MEM_GUARD_HELD bash -c '\''source "$1/bin/_tac-mem-guard.sh"
            _tac_mem_guard_alloc_acquire rival'\'' _ "$1"
        echo "rival_rc=$? (3 expected: outer still holds)"
        _tac_mem_guard_alloc_release
        _tac_mem_guard_alloc_release
        echo released' _ "$REPO_ROOT"
    [ "$status" -eq 0 ]
    [[ "$output" == *"rival_rc=3"* ]]
    [[ "$output" == *"released"* ]]
}

@test "CLI check mirrors the verdict rc; --help is clean" {
    run bash "$REPO_ROOT/bin/_tac-mem-guard.sh" check 60000 12288 1
    [ "$status" -eq 1 ]
    [[ "$output" == refuse:* ]]
    run bash "$REPO_ROOT/bin/_tac-mem-guard.sh" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"usage:"* ]]
}

@test "11e wires the guard: sourced, fit preflight checks, model use holds the lock" {
    grep -q '_tac-mem-guard.sh' "$REPO_ROOT/scripts/11e-llm-model.sh"
    grep -q '_tac_mem_guard_check' "$REPO_ROOT/scripts/11e-llm-model.sh"
    grep -q '_tac_mem_guard_alloc_acquire' "$REPO_ROOT/scripts/11e-llm-model.sh"
    grep -q '_tac_mem_guard_alloc_release' "$REPO_ROOT/scripts/11e-llm-model.sh"
    grep -q '_tac_mem_guard_telemetry' "$REPO_ROOT/scripts/11e-llm-model.sh"
}
