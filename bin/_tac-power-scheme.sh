# shellcheck shell=bash
# --- Fragment: _tac-power-scheme ---
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 2
#   v2 (2026-12-23): every powercfg.exe call is timeout-wrapped
#     (TAC_POWERCFG_TIMEOUT, default 10 s) — a wedged interop call used to
#     hang acquire/release, and with it the job, unbounded.  An unknown AC
#     state now warns by name before proceeding fail-open; the Dell
#     no-scheme path still returns earlier and is unchanged.
#   v1 (2026-12-22): first cut.  Wayne: switch into the AlwaysOn-LLM power
#     scheme for investigator / autotune / bench runs and back out afterwards,
#     after Windows Modern Standby clamped the GPU during a Glimmer autotune
#     (the standby-keeper incident class: S0ix, SM clock a fraction of max,
#     no error anywhere — a damped measurement that looks like a bad config).
#
# WHAT THIS IS.  A sourced, refcounted acquire/release pair around the
# Windows power scheme, for the finite saturating jobs that already route
# through bin/heavy-job (measure/batch) and the one hand-rolled measure lock
# in scripts/11g-llm-bench.sh.  Those are the seams: autotune and bench
# entries take --class measure, investigator entries take heavy-job through
# ~/.local/bin/heavy-job (a symlink to this repo's bin/heavy-job, so the
# investigator repo needs no wiring of its own), and the 11g bench mirrors
# the measure lock in the caller's shell.  Wiring the helper at those two
# seams covers every named flow; wiring each entry point separately would
# be N copies of the restore logic to keep in agreement.
#
# SERVE DOES NOT ACQUIRE, deliberately.  A serving lane is long-lived: if it
# held a power reference, AlwaysOn-LLM would stay pinned for the lane's whole
# lifetime and a finite job overlapping it could never restore the previous
# scheme — the refcount's last-out would be the lane, possibly days later.
# Serving already has its own defence (bin/standby-keeper.sh holds a SYSTEM
# power request while a run is in progress).  A batch/measure job nested
# INSIDE a serve session still acquires: it is finite, and its ancestor did
# not.  A nested measure inside a batch ancestor acquires a second reference
# and releases it on its own exit; the ancestor's reference keeps the scheme
# until the ancestor exits.  Pure pass-through nesting (the ancestor already
# holds both locks and the power reference) does not re-acquire.
#
# REFCOUNT, NOT A FLAG.  Concurrent batch+serve-adjacent jobs, nested jobs
# and the 11g bench can all hold the scheme at once; only the LAST holder
# out restores.  Holders are recorded in a state file (default
# /tmp/tac-power-scheme.state) as pid + /proc starttime, mutated under an
# flock on the sibling .lock file.  The starttime is what makes stale-holder
# cleanup honest: a dead pid is pruned, and a REUSED pid whose starttime
# differs from the record is pruned too, instead of a stranger's process
# keeping AlwaysOn-LLM pinned.  A holder killed with SIGKILL runs no
# release; the next acquire prunes it, and if the scheme is still the target
# the dead holder's recorded PREVIOUS scheme is kept as the restore target
# (it, not the target scheme, is what Wayne had before the leaked switch),
# so the leak self-heals on the next job instead of becoming permanent.
#
# RESTORE IS TO THE RECORDED PREVIOUS SCHEME, never a hardcoded Performance
# GUID, and only while the active scheme is still the target.  If Wayne
# changed the scheme by hand mid-job, the active scheme no longer equals the
# target and release leaves his choice alone, saying so.  The same rule
# covers a job that started with AlwaysOn-LLM already active: previous ==
# target, release is a no-op, and the box is left exactly as found.
#
# FAIL-OPEN, ALWAYS.  No powercfg.exe (a Linux box, a WSL distro without
# interop), no scheme by that name (the Dell, until/unless one is created
# there), an unreadable active scheme, a failed switch, an unusable state
# file: every path warns on stderr and returns 0, and the job runs.  A power
# scheme is a measurement-quality defence; it must never become a reason a
# bench or an investigator run does not happen.  The one deliberate silence
# is the hermetic umbrella (TAC_TEST_HERMETIC / TAC_BENCH_HERMETIC): a stubbed
# run measures nothing and must not flip the real box's scheme, the same
# declaration bin/_tac-freeze.sh and the CI gate honour.
#
# AC ONLY.  AlwaysOn-LLM never sleeps; holding it on battery would drain the
# box for a measurement.  The AC state is read from the host
# (root/wmi BatteryStatus.PowerOnline via powershell.exe, ~0.5 s measured on
# the ASUS 2026-12-22).  On battery: warn and skip, the job still runs.  If
# the AC state cannot be read (no powershell.exe, no battery class — a
# desktop), the switch proceeds: uncheckable is not battery, and refusing
# would silently re-open the Modern Standby clamp on exactly the boxes
# where the check does not exist.
#
# THE GUID IS DISCOVERED BY NAME.  The target is found by parsing
# `powercfg /list` for the scheme named $TAC_POWER_SCHEME_NAME (default
# AlwaysOn-LLM), so recreating the scheme (new GUID) needs no code change.
# TAC_POWER_SCHEME_GUID overrides discovery outright.  powercfg.exe is
# resolved through $TAC_POWERCFG, then PATH, then the WSL interop path
# /mnt/c/Windows/System32/powercfg.exe — measured 2026-12-22: a
# non-interactive SSH shell on the ASUS has no Windows directories on PATH,
# so PATH alone would report powercfg missing on the very box this is for.
# powershell.exe resolves the same way through $TAC_POWERSHELL.
#
# ENV
#   TAC_POWER_SCHEME=off        opt out entirely (also 0/no/false)
#   TAC_POWER_SCHEME_NAME       scheme name to switch to (AlwaysOn-LLM)
#   TAC_POWER_SCHEME_GUID       target GUID, skipping name discovery
#   TAC_POWER_SCHEME_STATE      state file (/tmp/tac-power-scheme.state)
#   TAC_POWERCFG                powercfg.exe path override
#   TAC_POWERCFG_TIMEOUT        per-call powercfg timeout seconds (10)
#   TAC_POWERSHELL              powershell.exe path override (AC check)
#
# CALLING CONTRACT.  Source this file, call _tac_power_scheme_acquire from
# the holder process itself (not a command substitution — $$ must name the
# process that will still be alive for the job's duration), and
# _tac_power_scheme_release on every exit path.  Both are idempotent per
# process and always return 0.  Release after the job's child has exited;
# signal forwarding stays the caller's job (bin/heavy-job forwards
# INT/TERM/HUP to its child, waits, then releases, so a SIGTERM to the
# wrapper still restores).

# _tac_power_warn <message> — the one stderr writer, so call sites carry no
# hand-written redirect.
_tac_power_warn() {
    printf 'power-scheme: %s\n' "$*" >&2
}

# _tac_power_run <argv...> — one powercfg.exe call under a hard timeout.
# Interop calls can wedge (host busy, Modern Standby transition); unbounded,
# that hang sat inside acquire/release and therefore inside the job's start
# and exit.  A timeout reads exactly like a failed call to every caller,
# which is already the fail-open answer each one handles.
_tac_power_run() {
    local _t="${TAC_POWERCFG_TIMEOUT:-10}"
    [[ "$_t" =~ ^[0-9]+$ ]] && (( _t >= 1 )) || _t=10
    timeout -k 2 "$_t" "$@"
}

# _tac_power_state_path — the state file path, env-overridable for tests.
_tac_power_state_path() {
    printf '%s\n' "${TAC_POWER_SCHEME_STATE:-/tmp/tac-power-scheme.state}"
}

# _tac_power_resolve <override> <name> <interop-path> — print the resolved
# executable path, or return 1 when none of the three routes finds one.
# The override wins even when it names a missing file: an operator (or a
# test) pointing at /nonexistent/powercfg.exe means "unavailable", and
# silently falling through to the real binary would defeat that.
_tac_power_resolve() {
    local override="$1" name="$2" interop="$3" found=""
    if [[ -n "$override" ]]; then
        if [[ -x "$override" ]]; then
            printf '%s\n' "$override"
            return 0
        fi
        return 1
    fi
    # swallow-ok: command -v failing is the answer — not on PATH, try interop
    found="$(command -v "$name" 2>/dev/null)" || found=""
    if [[ -n "$found" ]]; then
        printf '%s\n' "$found"
        return 0
    fi
    if [[ -x "$interop" ]]; then
        printf '%s\n' "$interop"
        return 0
    fi
    return 1
}

# _tac_power_powercfg — print the powercfg.exe path, or return 1.
_tac_power_powercfg() {
    _tac_power_resolve "${TAC_POWERCFG:-}" "powercfg.exe" \
        "/mnt/c/Windows/System32/powercfg.exe"
}

# _tac_power_powershell — print the powershell.exe path, or return 1.
_tac_power_powershell() {
    _tac_power_resolve "${TAC_POWERSHELL:-}" "powershell.exe" \
        "/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe"
}

# _tac_power_ac_state — print ac, battery or unknown.  BatteryStatus in
# root/wmi carries PowerOnline as a plain boolean, which is unambiguous in a
# way Win32_Battery's numeric BatteryStatus (whose values differ from the
# CIM enumeration they shadow) is not.  Anything unreadable is unknown, and
# unknown proceeds — see AC ONLY in the header.
_tac_power_ac_state() {
    local ps="" out=""
    # swallow-ok: no powershell.exe is the unknown answer, handled by the caller
    ps="$(_tac_power_powershell)" || ps=""
    if [[ -z "$ps" ]]; then
        printf 'unknown\n'
        return 0
    fi
    local cmd='$b=@(Get-CimInstance -Namespace root/wmi -ClassName BatteryStatus'
    cmd+=' -ErrorAction SilentlyContinue); if($b.Count -eq 0){"unknown"}'
    cmd+='elseif($b[0].PowerOnline){"ac"}else{"battery"}'
    # swallow-ok: a failed probe is the unknown answer, classified just below
    out="$(timeout 10 "$ps" -NoProfile -NonInteractive -Command "$cmd" 2>/dev/null)" || out=""
    out="${out//[$'\r\n\t ']/}"
    case "${out,,}" in
        ac | battery) printf '%s\n' "${out,,}" ;;
        *) printf 'unknown\n' ;;
    esac
}

# _tac_power_parse_guid <text> — print the first GUID in the text, lowered,
# or return 1 when there is none.  powercfg prints GUIDs in both cases
# across versions; every comparison in this file is on the lowered form.
_tac_power_parse_guid() {
    local text="${1,,}"
    if [[ "$text" =~ [0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12} ]]; then
        printf '%s\n' "${BASH_REMATCH[0]}"
        return 0
    fi
    return 1
}

# _tac_power_valid_guid <text> — is this exactly one GUID (either case)?
_tac_power_valid_guid() {
    [[ "${1,,}" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]
}

# _tac_power_active_guid <powercfg> — print the active scheme GUID.
_tac_power_active_guid() {
    local out=""
    # swallow-ok: a failed read is reported by the caller as fail-open
    out="$(_tac_power_run "$1" /getactivescheme 2>/dev/null)" || return 1
    _tac_power_parse_guid "$out"
}

# _tac_power_target_guid <powercfg> — print the target scheme GUID: the env
# override when given, else discovered by name from `powercfg /list` so a
# recreated scheme needs no code change.  The name must match the whole
# parenthesised name on the line, not a substring of a longer scheme name.
_tac_power_target_guid() {
    local name="${TAC_POWER_SCHEME_NAME:-AlwaysOn-LLM}" line="" out=""
    if [[ -n "${TAC_POWER_SCHEME_GUID:-}" ]]; then
        if _tac_power_valid_guid "$TAC_POWER_SCHEME_GUID"; then
            printf '%s\n' "${TAC_POWER_SCHEME_GUID,,}"
            return 0
        fi
        return 1
    fi
    # swallow-ok: a failed list is reported by the caller as fail-open
    out="$(_tac_power_run "$1" /list 2>/dev/null)" || return 1
    while IFS= read -r line; do
        case "$line" in
            *"($name)"* | *"($name) "*)
                _tac_power_parse_guid "$line"
                return $?
                ;;
            *) ;;  # not the named scheme; keep scanning the list
        esac
    done <<< "$out"
    return 1
}

# _tac_power_starttime <pid> — print the process starttime (field 22 of
# /proc/<pid>/stat), or return 1 when the process is gone.  The comm field
# is parenthesised and may contain spaces, so strip through the LAST ") "
# before splitting; field 22 is then index 19 of the remainder.
_tac_power_starttime() {
    local stat="" rest=""
    [[ -r "/proc/$1/stat" ]] || return 1
    stat="$(< "/proc/$1/stat")"
    rest="${stat##*) }"
    local -a fields=()
    read -r -a fields <<< "$rest"
    [[ -n "${fields[19]:-}" ]] || return 1
    printf '%s\n' "${fields[19]}"
}

# _tac_power_holder_alive <pid> <starttime> — is this recorded holder still
# the same live process?  A missing starttime (a hand-written record) falls
# back to pid liveness alone; a mismatched one is a reused pid, i.e. dead.
_tac_power_holder_alive() {
    local pid="$1" recorded="$2" now=""
    [[ "$pid" =~ ^[0-9]+$ ]] || return 1
    # swallow-ok: an unreadable /proc entry is the dead answer this returns
    now="$(_tac_power_starttime "$pid")" || return 1
    [[ -z "$recorded" || "$recorded" == "$now" ]]
}

# _tac_power_read_state <path> — load the state file into the _TAC_POWER_ST_*
# globals.  A missing or malformed file reads as empty: the flock, not the
# body, is what serialises holders, and a torn record must not wedge every
# later job.  Junk lines are ignored for the same reason.
_tac_power_read_state() {
    _TAC_POWER_ST_PREVIOUS=""
    _TAC_POWER_ST_TARGET=""
    _TAC_POWER_ST_HOLDERS=()
    [[ -r "$1" ]] || return 0
    local line=""
    while IFS= read -r line || [[ -n "$line" ]]; do
        case "$line" in
            previous=*) _TAC_POWER_ST_PREVIOUS="${line#previous=}" ;;
            target=*) _TAC_POWER_ST_TARGET="${line#target=}" ;;
            holder=*) _TAC_POWER_ST_HOLDERS+=("${line#holder=}") ;;
            *) ;;  # junk line: ignored, see the header note above
        esac
    done < "$1"
}

# _tac_power_write_state <path> — persist the _TAC_POWER_ST_* globals, or
# remove the file when no holders remain (no holders, no restore owed, and
# a leftover file would make the next acquire invent a stale recovery).
# Written to a pid-scoped temp then renamed, under the state flock, so a
# reader never sees a half-written record.
_tac_power_write_state() {
    local path="$1" tmp="$1.tmp.$$" holder=""
    if (( ${#_TAC_POWER_ST_HOLDERS[@]} == 0 )); then
        rm -f "$path"
        return 0
    fi
    {
        printf 'previous=%s\n' "$_TAC_POWER_ST_PREVIOUS"
        printf 'target=%s\n' "$_TAC_POWER_ST_TARGET"
        for holder in "${_TAC_POWER_ST_HOLDERS[@]}"; do
            printf 'holder=%s\n' "$holder"
        done
    } > "$tmp" || return 1
    mv -f "$tmp" "$path"
}

# _tac_power_prune_holders — drop recorded holders that are no longer the
# live process they name (SIGKILL leaks, pid reuse).  Sets
# _TAC_POWER_ST_PRUNED to how many were dropped.
_tac_power_prune_holders() {
    local -a kept=()
    local holder="" pid="" start=""
    _TAC_POWER_ST_PRUNED=0
    for holder in "${_TAC_POWER_ST_HOLDERS[@]}"; do
        pid="${holder%% *}"
        start="${holder#* }"
        [[ "$start" == "$holder" ]] && start=""
        if _tac_power_holder_alive "$pid" "$start"; then
            kept+=("$holder")
        else
            _TAC_POWER_ST_PRUNED=$(( _TAC_POWER_ST_PRUNED + 1 ))
        fi
    done
    _TAC_POWER_ST_HOLDERS=("${kept[@]}")
}

# _tac_power_lock_state <path> — take the state flock (bounded, so a wedged
# holder degrades to fail-open instead of hanging the job).  The fd is kept
# in a global for _tac_power_unlock_state; it is closed before acquire
# returns, so no job child ever inherits it.
_tac_power_lock_state() {
    _TAC_POWER_LOCK_FD=""
    # The group braces are load-bearing: a bare `exec {fd}>>file 2>/dev/null`
    # applies BOTH redirections to the calling shell for good, sending its
    # stderr (and every job child's) to /dev/null from then on — measured
    # 2026-12-22, when this file's own warnings vanished.  Inside a group
    # the stderr redirect is restored afterwards and only the fd persists.
    # swallow-ok: an unopenable lock file is the fail-open answer, warned by caller
    { exec {_TAC_POWER_LOCK_FD}>>"$1.lock"; } 2>/dev/null || return 1
    if ! flock -x -w 10 "$_TAC_POWER_LOCK_FD"; then
        exec {_TAC_POWER_LOCK_FD}>&-
        _TAC_POWER_LOCK_FD=""
        return 1
    fi
}

# _tac_power_unlock_state — release the state flock taken above.
_tac_power_unlock_state() {
    [[ -n "${_TAC_POWER_LOCK_FD:-}" ]] || return 0
    # swallow-ok: releasing twice is harmless; closing the fd is the release
    flock -u "$_TAC_POWER_LOCK_FD" 2>/dev/null || true
    exec {_TAC_POWER_LOCK_FD}>&-
    _TAC_POWER_LOCK_FD=""
}

# _tac_power_scheme_acquire — register this process as a holder and switch
# to the target scheme.  Always returns 0 (fail-open, see the header); the
# observable difference between switched and skipped is the stderr line.
_tac_power_scheme_acquire() {
    [[ "${_TAC_POWER_HELD_PID:-}" == "$$" ]] && return 0
    case "${TAC_POWER_SCHEME:-}" in
        [Oo][Ff][Ff] | 0 | [Nn][Oo] | [Ff][Aa][Ll][Ss][Ee]) return 0 ;;
        *) ;;  # unset or anything else: switching is on
    esac
    if [[ "${TAC_TEST_HERMETIC:-0}" == "1" || "${TAC_BENCH_HERMETIC:-0}" == "1" ]]; then
        return 0
    fi
    local name="${TAC_POWER_SCHEME_NAME:-AlwaysOn-LLM}"
    local bin="" target="" ac="" state="" current="" previous="" note=""
    # swallow-ok: absence is the fail-open case warned about on the next line
    bin="$(_tac_power_powercfg)" || bin=""
    if [[ -z "$bin" ]]; then
        _tac_power_warn "powercfg.exe unavailable — running without the $name scheme"
        return 0
    fi
    # swallow-ok: an undiscoverable scheme is the fail-open case warned below
    target="$(_tac_power_target_guid "$bin")" || target=""
    if [[ -z "$target" ]]; then
        _tac_power_warn "no power scheme named $name (powercfg /list) — running without it"
        return 0
    fi
    ac="$(_tac_power_ac_state)"
    if [[ "$ac" == "battery" ]]; then
        _tac_power_warn "on battery — not switching to $name (it never sleeps)"
        return 0
    fi
    if [[ "$ac" != "ac" ]]; then
        # Loud, not silent (v2): unknown proceeds fail-open (see AC ONLY),
        # but the operator must be able to see that the battery guard did
        # not actually check anything on this run.
        _tac_power_warn "AC state unknown — switching to $name anyway (fail-open);"
        _tac_power_warn "if this box is on battery, $name never sleeps"
    fi
    state="$(_tac_power_state_path)"
    if ! _tac_power_lock_state "$state"; then
        _tac_power_warn "cannot lock $state.lock — running without the $name scheme"
        return 0
    fi
    _tac_power_read_state "$state"
    _tac_power_prune_holders
    # swallow-ok: an unreadable active scheme is the fail-open case warned below
    current="$(_tac_power_active_guid "$bin")" || current=""
    if [[ -z "$current" ]]; then
        _tac_power_unlock_state
        _tac_power_warn "cannot read the active power scheme — running without $name"
        return 0
    fi
    if (( ${#_TAC_POWER_ST_HOLDERS[@]} > 0 )); then
        previous="$_TAC_POWER_ST_PREVIOUS"
        _tac_power_valid_guid "$previous" || previous="$current"
        note="joining ${#_TAC_POWER_ST_HOLDERS[@]} holder(s)"
    elif [[ "$current" == "$target" ]] \
        && _tac_power_valid_guid "$_TAC_POWER_ST_PREVIOUS" \
        && [[ "$_TAC_POWER_ST_TARGET" == "$target" ]]; then
        # Every recorded holder is dead yet the target is still active: a
        # leaked switch (SIGKILL).  Keep the dead holder's previous scheme
        # as the restore target so this job's exit heals the leak.
        previous="$_TAC_POWER_ST_PREVIOUS"
        note="recovering a leaked switch (previous holder never released)"
    else
        previous="$current"
        note="was $current"
    fi
    local self_start=""
    # swallow-ok: our own starttime unreadable only weakens pid-reuse checks
    self_start="$(_tac_power_starttime "$$")" || self_start=""
    _TAC_POWER_ST_PREVIOUS="$previous"
    _TAC_POWER_ST_TARGET="$target"
    _TAC_POWER_ST_HOLDERS+=("$$ $self_start")
    if ! _tac_power_write_state "$state"; then
        _tac_power_unlock_state
        _tac_power_warn "cannot write $state — running without the $name scheme"
        return 0
    fi
    if [[ "$current" != "$target" ]]; then
        # swallow-ok: a failed switch is classified by the read-back below
        _tac_power_run "$bin" /setactive "$target" >/dev/null 2>&1 || true
        # swallow-ok: an unreadable read-back is a failed switch, handled below
        current="$(_tac_power_active_guid "$bin")" || current=""
        if [[ "$current" != "$target" ]]; then
            # Undo our own registration: claiming a hold we never took
            # would make a later release restore a scheme we never set.
            local -a kept=()
            local holder=""
            for holder in "${_TAC_POWER_ST_HOLDERS[@]}"; do
                [[ "${holder%% *}" == "$$" ]] || kept+=("$holder")
            done
            _TAC_POWER_ST_HOLDERS=("${kept[@]}")
            # swallow-ok: best-effort undo; the warning below is the report
            _tac_power_write_state "$state" || true
            _tac_power_unlock_state
            _tac_power_warn "switch to $name did not take — running without it"
            return 0
        fi
    fi
    _TAC_POWER_HELD_PID="$$"
    _TAC_POWER_HELD_TARGET="$target"
    _TAC_POWER_HELD_PREVIOUS="$previous"
    _TAC_POWER_HELD_NAME="$name"
    local holders="${#_TAC_POWER_ST_HOLDERS[@]}"
    _tac_power_unlock_state
    _tac_power_warn "$name active for this job ($note; $holders holder(s), restored on last exit)"
    return 0
}

# _tac_power_scheme_release — drop this process's hold; the last holder out
# restores the recorded previous scheme, provided the target is still the
# active one (a manual mid-job change is Wayne's and is left alone).
# Always returns 0: a restore problem must not rewrite the job's exit code.
_tac_power_scheme_release() {
    [[ "${_TAC_POWER_HELD_PID:-}" == "$$" ]] || return 0
    _TAC_POWER_HELD_PID=""
    local name="${_TAC_POWER_HELD_NAME:-${TAC_POWER_SCHEME_NAME:-AlwaysOn-LLM}}"
    local state="" bin="" current="" previous="" target=""
    state="$(_tac_power_state_path)"
    if ! _tac_power_lock_state "$state"; then
        _tac_power_warn "cannot lock $state.lock — $name hold not released"
        return 0
    fi
    _tac_power_read_state "$state"
    previous="$_TAC_POWER_ST_PREVIOUS"
    target="$_TAC_POWER_ST_TARGET"
    _tac_power_valid_guid "$previous" || previous="${_TAC_POWER_HELD_PREVIOUS:-}"
    _tac_power_valid_guid "$target" || target="${_TAC_POWER_HELD_TARGET:-}"
    local -a kept=()
    local holder=""
    for holder in "${_TAC_POWER_ST_HOLDERS[@]}"; do
        [[ "${holder%% *}" == "$$" ]] || kept+=("$holder")
    done
    _TAC_POWER_ST_HOLDERS=("${kept[@]}")
    _tac_power_prune_holders
    if (( ${#_TAC_POWER_ST_HOLDERS[@]} > 0 )); then
        # swallow-ok: a failed rewrite is warned about by the still-held line
        _tac_power_write_state "$state" || true
        local holders="${#_TAC_POWER_ST_HOLDERS[@]}"
        _tac_power_unlock_state
        _tac_power_warn "$name still held by $holders other job(s) — not restoring yet"
        return 0
    fi
    # swallow-ok: powercfg gone by release time is warned about just below
    bin="$(_tac_power_powercfg)" || bin=""
    if [[ -z "$bin" ]]; then
        rm -f "$state"
        _tac_power_unlock_state
        _tac_power_warn "powercfg.exe unavailable — cannot restore scheme $previous by hand"
        return 0
    fi
    # swallow-ok: an unreadable active scheme is warned about just below
    current="$(_tac_power_active_guid "$bin")" || current=""
    if [[ -z "$current" ]]; then
        rm -f "$state"
        _tac_power_unlock_state
        _tac_power_warn "cannot read the active scheme — restore $previous by hand if needed"
        return 0
    fi
    if [[ "$current" != "$target" ]]; then
        rm -f "$state"
        _tac_power_unlock_state
        _tac_power_warn "active scheme changed mid-job ($current) — leaving it, not restoring $previous"
        return 0
    fi
    if [[ "$previous" == "$target" ]] || ! _tac_power_valid_guid "$previous"; then
        rm -f "$state"
        _tac_power_unlock_state
        _tac_power_warn "$name was already active before this job — leaving it active"
        return 0
    fi
    # swallow-ok: a failed restore is classified by the read-back below
    _tac_power_run "$bin" /setactive "$previous" >/dev/null 2>&1 || true
    # swallow-ok: an unreadable read-back is a failed restore, handled below
    current="$(_tac_power_active_guid "$bin")" || current=""
    if [[ "$current" != "$previous" ]]; then
        # Keep the state file with no holders: the next acquire reads it as
        # a leaked switch and retries this restore on its own exit.
        _TAC_POWER_ST_PREVIOUS="$previous"
        _TAC_POWER_ST_TARGET="$target"
        _TAC_POWER_ST_HOLDERS=()
        {
            printf 'previous=%s\n' "$previous"
            printf 'target=%s\n' "$target"
        } > "$state"
        _tac_power_unlock_state
        _tac_power_warn "restore to $previous did not take — next job will retry it"
        return 0
    fi
    rm -f "$state"
    _tac_power_unlock_state
    _tac_power_warn "restored previous power scheme $previous"
    return 0
}

# end of file
