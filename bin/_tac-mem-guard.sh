# shellcheck shell=bash
# --- Fragment: _tac-mem-guard ---
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 1
#   v1 (2026-12-23): first cut.  Wayne approved the RTX Spark shortlist;
#     item 1 adapts the gb10-guard principle (pre-flight fit check before
#     load, a cross-process allocation lock, MemFree-aware telemetry) to
#     ubuntu-console, and item 4's catalogue/checklist/methodology notes
#     live in docs/rtx-spark-memory.md.
#
# WHY MemFree, WHEN MemAvailable ALREADY GATES THE LOAD.  On the ASUS
# (128 GB unified, WSL2 guest MemTotal ~96 GiB) a live read on
# 2026-12-23 showed MemFree 9,206 MiB against MemAvailable 70,233 MiB:
# ~63 GiB of the "available" figure was page cache.  MemAvailable is
# the right budget for a process that can wait for reclaim; a CUDA
# allocation on the shared pool is backed by guest RAM and cannot
# assume 60 GiB of cache evaporates on demand — the 2026-11-07
# cudaMalloc failure (72,114 MiB refused while nvidia-smi reported
# 92,393 MiB free, guest holding 30,512 MiB) is that shape.  So the
# guard keeps MemAvailable as the hard budget, refuses when MemFree
# is below a floor (reclaim has nothing left to give), warns when the
# load only fits by reclaiming cache, and always reports both numbers
# so a refusal or a clamp can be argued from evidence, not vibes.
#
# THE ALLOCATION LOCK closes the check-then-load race: two `model use`
# processes could both pass fit preflight against the same
# MemAvailable and then load on top of each other (the co-load OOM
# class; side-port is not isolation on unified memory).  The flock is
# held from fit preflight until the lane is healthy or the launch has
# failed, then released — it serialises ALLOCATION, not serving, so
# co-resident lanes (embedding + chat) are unaffected once loaded.
# Re-entrant in-process (depth counter) and pass-through for children
# of a holder (TAC_MEM_GUARD_HELD), so bench/autotune nesting cannot
# deadlock against its own ancestor.  Bounded wait, then a named
# refusal with the holder record; the kernel drops the flock if the
# holder dies, so there is no stale lock to clean up.
#
# ENV
#   TAC_MEM_GUARD=off              opt out of check + lock (also 0/no/false)
#   TAC_MEM_GUARD_MEMINFO          meminfo path override (test seam)
#   TAC_MEM_GUARD_MEMFREE_FLOOR_MB MemFree floor on shared hosts (1024)
#   TAC_MEM_GUARD_LOCK             allocation lock path override
#   TAC_MEM_GUARD_LOCK_WAIT_S      bounded lock wait seconds (300)
#
# CALLING CONTRACT.  Source this file.  _tac_mem_guard_check prints a
# verdict (ok | warn:<why> | refuse:<why> | unknown:<why>) and returns
# 0/0/1/2.  _tac_mem_guard_telemetry prints one key=value line.
# _tac_mem_guard_alloc_acquire [label] returns 0 held, 3 busy past the
# bound, 5 lock unusable; _tac_mem_guard_alloc_release is idempotent.
# Executed directly: telemetry | check <need_mb> [reserve_mb] [shared].

_TAC_MEM_GUARD_TOTAL_MB=0
_TAC_MEM_GUARD_FREE_MB=0
_TAC_MEM_GUARD_AVAIL_MB=0
_TAC_MEM_GUARD_FD=""
_TAC_MEM_GUARD_DEPTH=0
_TAC_MEM_GUARD_NESTED=0

# _tac_mem_guard_warn — the one stderr helper for this fragment.
_tac_mem_guard_warn() {
    printf 'mem-guard: %s\n' "$*" >&2
}

# _tac_mem_guard_off — true when the operator opted out by name.
_tac_mem_guard_off() {
    case "${TAC_MEM_GUARD:-}" in
        off|0|no|false) return 0 ;;
        *) return 1 ;;
    esac
}

# _tac_mem_guard_read [path] — read MemTotal/MemFree/MemAvailable (MiB).
_tac_mem_guard_read() {
    local _path="${1:-${TAC_MEM_GUARD_MEMINFO:-/proc/meminfo}}"
    local _key _val _unit
    _TAC_MEM_GUARD_TOTAL_MB=0
    _TAC_MEM_GUARD_FREE_MB=0
    _TAC_MEM_GUARD_AVAIL_MB=0
    [[ -r "$_path" ]] || return 1
    while read -r _key _val _unit; do
        case "$_key" in
            MemTotal:) _TAC_MEM_GUARD_TOTAL_MB=$(( _val / 1024 )) ;;
            MemFree:) _TAC_MEM_GUARD_FREE_MB=$(( _val / 1024 )) ;;
            MemAvailable:) _TAC_MEM_GUARD_AVAIL_MB=$(( _val / 1024 )) ;;
            *) ;; # other meminfo fields are not this guard's business
        esac
    done < "$_path"
    (( _TAC_MEM_GUARD_TOTAL_MB > 0 && _TAC_MEM_GUARD_AVAIL_MB > 0 ))
}

# _tac_mem_guard_verdict <need> <reserve> <shared> <free> <avail> <floor>
# Pure decision, stdout only, so the arithmetic is testable with no host.
_tac_mem_guard_verdict() {
    local _need="${1:-0}" _reserve="${2:-0}" _shared="${3:-0}"
    local _free="${4:-0}" _avail="${5:-0}" _floor="${6:-1024}"
    [[ "$_need" =~ ^[0-9]+$ ]] && (( _need > 0 )) || {
        printf 'unknown:no positive need figure to judge\n'; return 0; }
    [[ "$_reserve" =~ ^[0-9]+$ ]] || _reserve=0
    [[ "$_free" =~ ^[0-9]+$ ]] || _free=0
    [[ "$_floor" =~ ^[0-9]+$ ]] || _floor=1024
    if ! [[ "$_avail" =~ ^[0-9]+$ ]] || (( _avail == 0 )); then
        printf 'unknown:MemAvailable unreadable — no arithmetic, no verdict\n'
        return 0
    fi
    if (( _need + _reserve > _avail )); then
        printf 'refuse:need %s MiB + %s MiB reserve exceeds MemAvailable %s MiB (MemFree %s MiB)\n' \
            "$_need" "$_reserve" "$_avail" "$_free"
        return 0
    fi
    if [[ "$_shared" == "1" ]] && (( _free < _floor )); then
        printf 'refuse:MemFree %s MiB is below the %s MiB floor on a shared-memory host' \
            "$_free" "$_floor"
        printf ' (MemAvailable %s MiB is mostly cache reclaim cannot be assumed)\n' "$_avail"
        return 0
    fi
    if [[ "$_shared" == "1" ]] && (( _need > _free )); then
        printf 'warn:need %s MiB exceeds MemFree %s MiB — the load depends on reclaiming' \
            "$_need" "$_free"
        printf ' %s MiB of cache inside MemAvailable %s MiB\n' \
            "$(( _need - _free ))" "$_avail"
        return 0
    fi
    printf 'ok\n'
}

# _tac_mem_guard_telemetry [need_mb] — one key=value evidence line.
_tac_mem_guard_telemetry() {
    local _need="${1:-0}"
    [[ "$_need" =~ ^[0-9]+$ ]] || _need=0
    if ! _tac_mem_guard_read; then
        printf 'mem_guard=unknown need_mb=%s\n' "$_need"
        return 0
    fi
    printf 'mem_guard total_mb=%s free_mb=%s avail_mb=%s cache_gap_mb=%s need_mb=%s\n' \
        "$_TAC_MEM_GUARD_TOTAL_MB" "$_TAC_MEM_GUARD_FREE_MB" \
        "$_TAC_MEM_GUARD_AVAIL_MB" \
        "$(( _TAC_MEM_GUARD_AVAIL_MB - _TAC_MEM_GUARD_FREE_MB ))" "$_need"
}

# _tac_mem_guard_check <need_mb> [reserve_mb] [shared] — verdict + rc.
_tac_mem_guard_check() {
    local _need="${1:-0}" _reserve="${2:-0}" _shared="${3:-0}" _verdict
    if _tac_mem_guard_off; then
        printf 'ok\n'
        return 0
    fi
    if ! _tac_mem_guard_read; then
        printf 'unknown:meminfo unreadable at %s\n' \
            "${TAC_MEM_GUARD_MEMINFO:-/proc/meminfo}"
        return 2 # unknown is its own rc: no verdict was reached
    fi
    _verdict=$(_tac_mem_guard_verdict "$_need" "$_reserve" "$_shared" \
        "$_TAC_MEM_GUARD_FREE_MB" "$_TAC_MEM_GUARD_AVAIL_MB" \
        "${TAC_MEM_GUARD_MEMFREE_FLOOR_MB:-1024}")
    printf '%s\n' "$_verdict"
    case "$_verdict" in
        ok|warn:*) return 0 ;;
        refuse:*) return 1 ;;
        *) return 2 ;; # unknown verdict: no decision was reached
    esac
}

# _tac_mem_guard_lock_path — the allocation lock file (never unlinked).
_tac_mem_guard_lock_path() {
    printf '%s\n' "${TAC_MEM_GUARD_LOCK:-${XDG_RUNTIME_DIR:-/tmp}/tac-mem-guard-alloc.lock}"
}

# _tac_mem_guard_alloc_acquire [label] — hold the allocation flock.
_tac_mem_guard_alloc_acquire() {
    local _label="${1:-model-load}" _path _wait
    if _tac_mem_guard_off; then
        return 0
    fi
    if (( _TAC_MEM_GUARD_DEPTH > 0 )); then
        _TAC_MEM_GUARD_DEPTH=$(( _TAC_MEM_GUARD_DEPTH + 1 ))
        return 0
    fi
    if [[ "${TAC_MEM_GUARD_HELD:-}" == "1" ]]; then
        # An ancestor holds it; flock is per open-file-description, so
        # re-acquiring here would deadlock against our own parent.
        _TAC_MEM_GUARD_NESTED=$(( _TAC_MEM_GUARD_NESTED + 1 ))
        return 0
    fi
    # rc 5 = lock unusable (no flock), distinct from busy (3)
    command -v flock >/dev/null 2>&1 || return 5
    _path=$(_tac_mem_guard_lock_path)
    _wait="${TAC_MEM_GUARD_LOCK_WAIT_S:-300}"
    [[ "$_wait" =~ ^[0-9]+$ ]] || _wait=300
    if ! exec {_TAC_MEM_GUARD_FD}>>"$_path"; then
        _TAC_MEM_GUARD_FD=""
        return 5 # lock unusable: the lock file cannot be opened
    fi
    if ! flock -x -w "$_wait" "$_TAC_MEM_GUARD_FD"; then
        local _holder=""
        # swallow-ok: the holder record is decorative; the busy verdict is the decision
        _holder=$(head -n 1 "$_path" 2>/dev/null || true)
        _tac_mem_guard_warn "allocation lock busy past ${_wait}s" \
            "(holder: ${_holder:-unknown}) — not loading beside it"
        exec {_TAC_MEM_GUARD_FD}>&-
        _TAC_MEM_GUARD_FD=""
        return 3 # busy past the bound: retryable, unlike unusable (5)
    fi
    _TAC_MEM_GUARD_DEPTH=1
    export TAC_MEM_GUARD_HELD=1
    # Advisory holder record for the busy message; ownership is the flock.
    printf 'pid=%s label=%s since=%s\n' "$$" "$_label" \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$_path" || true # swallow-ok: the holder record is advisory; ownership is the flock itself
    return 0
}

# _tac_mem_guard_alloc_release — drop one level; idempotent.
_tac_mem_guard_alloc_release() {
    if (( _TAC_MEM_GUARD_NESTED > 0 )); then
        _TAC_MEM_GUARD_NESTED=$(( _TAC_MEM_GUARD_NESTED - 1 ))
        return 0
    fi
    if (( _TAC_MEM_GUARD_DEPTH > 1 )); then
        _TAC_MEM_GUARD_DEPTH=$(( _TAC_MEM_GUARD_DEPTH - 1 ))
        return 0
    fi
    _TAC_MEM_GUARD_DEPTH=0
    if [[ -n "$_TAC_MEM_GUARD_FD" ]]; then
        flock -u "$_TAC_MEM_GUARD_FD" || true # swallow-ok: closing the fd drops the flock regardless
        exec {_TAC_MEM_GUARD_FD}>&-
        _TAC_MEM_GUARD_FD=""
        unset TAC_MEM_GUARD_HELD
    fi
    return 0
}

# Direct execution: a small read-only CLI for operators and falsifiers.
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    case "${1:-}" in
        telemetry)
            _tac_mem_guard_telemetry "${2:-0}"
            ;;
        check)
            _tac_mem_guard_check "${2:-0}" "${3:-0}" "${4:-0}"
            exit $?
            ;;
        -h|--help|"")
            printf 'usage: _tac-mem-guard.sh telemetry [need_mb]\n'
            printf '       _tac-mem-guard.sh check <need_mb> [reserve_mb] [shared]\n'
            ;;
        *)
            _tac_mem_guard_warn "unknown verb $1 (try --help)"
            exit 2 # usage error, distinct from a guard refusal (1)
            ;;
    esac
fi

# end of file
