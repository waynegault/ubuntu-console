#!/usr/bin/env bash
# shellcheck shell=bash
# ==============================================================================
# _tac-lib-cleanroom.sh — Exclusive measurement clean-room and window helpers.
# ==============================================================================
# Sourced by bin/_tac-bin-lib.sh; sets no shell options of its own.
#
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 15
#   v15 (2027-01-01): stand down active llama-basalt-*.service and
#     llama-fermion-*.service units in _tac_cleanroom_stop_alt_tenants and
#     record them in _TAC_CLEANROOM_TENANTS_STOPPED for restore; skip stopping
#     an inactive/absent primary lane in _tac_cleanroom_stop_lane instead of
#     warning 'could not stop'.  Measured 2027-01-01 15:26: model bench left
#     llama-basalt-abliterated-chat.service (31 GiB) resident during row 1.
#   v14 (2026-12-28): document non-0/1 cleanroom refusal return codes 5 and 7 (§18.3 9.7).
#   v13 (2026-12-27): remove 2 orphan swallow-ok prefixes above non-swallow statements.
#   v12 (2026-12-26): an invalid TAC_CLEANROOM_RESTORE_HEALTH_TIMEOUT_S
#     falls back to 240, not the pre-v11 90, and the failure message
#     prints the validated bound actually waited — v11 raised the
#     default but left the invalid-value fallback at 90 while the
#     report echoed the raw (invalid) value, so the wait and its
#     own report disagreed.  One resolver now feeds both
#     (audit batch A).
#   v11 (2026-12-23): restore health wait defaults to 240s (was 90s).
#     Measured 2026-12-23: the Qwen4-35B chat tenant needed ~110s to load
#     after a bench stop, so the 90s bound released watchdogs against a
#     still-loading tenant and logged a health failure that was only a
#     slow load.  240s covers large-tenant loads; the wait is still
#     bounded and TAC_CLEANROOM_RESTORE_HEALTH_TIMEOUT_S still tunes it.
#   v10 (2026-12-23): restore holds the watchdogs until tenants are back
#     AND healthy, releasing them last. Measured 12:56:35 GMT on the Dell
#     (model bench --no-eval 1 smoke): restore released llama-watchdog.timer
#     first, the timer fired at once with the suspend marker already gone,
#     the watchdog probed GPU util 17% — the CUDA tenant itself loading —
#     and stopped llama-cuda-llama32-3b-chat 1s after restore; only the
#     lane-retry timer recovered it minutes later. The suspend marker
#     itself cannot be the hold across tenant start (v8: the lane arbiter
#     refuses the start while it is up), so the hold is the stopped
#     watchdog units: tenants first, bounded health wait, runners and
#     fleet, watchdogs last — on the failure path too, so the watchdog is
#     never left permanently suspended.
#   v9 (2026-12-22): enter preserves runner stops already owed (the CI
#     gate's local cancel stops a busy runner before clean-room entry;
#     resetting the record here would strand it stopped), and restore
#     relaunches unit-less runners the local cancel stopped.
#   v8 (2026-12-22): measurement-window exit releases the suspend marker
#     BEFORE clean-room restore restarts tenants. Restore-first was refused
#     by the lane arbiter (exec-condition skip, systemctl rc 0) and only
#     the 5-minute retry timer recovered production (measured 12:50 GMT,
#     model stop after Basalt). Same ordering the runner refusal (F7) and
#     autotune-rows/bench teardowns already used; the window was the one
#     path that had it backwards.
#   v6 (2026-12-20): ownership token exported on enter; a child row must
#     not release the parent clean-room runner hold mid-batch (F1).
#   v4 (2026-12-18): TAC_WINDOW_PURPOSE=serve (model use) is serving, not a
#     measurement row: skip CI gate and runner hold/refusal, keep suspend,
#     tenant/lane stand-down and drain. Smoke/bench keep every gate.
#   v3 (2026-12-14): the tenant restore clears a failed state and retries once.  model bench's
#     teardown printed `FAILED to restore llama-cuda-llama32-3b-chat.service - start it by hand`
#     while systemd's own retry brought the same unit up a minute later (NRestarts=1,
#     Result=success, /health 200).  A lane SIGKILLed mid-request is left `Result=exit-code`, and
#     a plain start on a failed unit is refused, so the restore now runs reset-failed before
#     starting, retries once after a short pause (a socket still winding down is the ordinary
#     case right after a row), and says "restored tenant ... (on retry)" rather than warning.
# Module Version: 2
#   v2 (2026-12-11): the card drain's guard honours TAC_SMI_BIN.  It asked the ambient
#     PATH (`command -v nvidia-smi`), which has no WSL nvidia-smi on the CI runner, so
#     the drain returned before reading its stub and both suite cases failed there while
#     passing on a shell carrying /usr/lib/wsl/lib.
#   v1 (2026-12-10): extracted _tac_cleanroom_enter/_restore and companion
#     isolators from bin/_tac-bin-lib.sh v57, and added shared lifecycle helpers
#     _tac_measurement_window_enter and _tac_measurement_window_exit.
# ==============================================================================

# _tac_cleanroom_runner_refusal — run the runner hold (and its census report) once an entry
# has passed the foreign-tenant and fleet steps, and refuse with 7 when CI is in flight.
# ONE function, two call sites (v49): a box whose stops are refused by the test seam still
# needs the CENSUS, while a measuring box needs both the census and the held pids.  Sharing
# this keeps the enter function inside the §18.3 10.4 length bound and the refusal
# identical on both paths.
_tac_cleanroom_runner_refusal() {
    local _runner_rc=0
    _tac_cleanroom_hold_runners || _runner_rc=$?
    _tac_cleanroom_runner_report
    (( _runner_rc == 7 )) || return 0
    # A BUSY RUNNER REFUSES THE SWEEP (v49).  Its job is left running (never killed, the
    # 2026-11-30 rule) and nothing is measured: a row taken beside CI is contaminated, so
    # "leave it" is the wrong direction for a measurement.
    _tac_cleanroom_warn \
        "=== clean-room: REFUSING — a CI runner has a job IN FLIGHT; a row taken beside it" \
        "is CONTENDED (measured 8-15x).  Nothing will be measured; re-run when CI is idle."
    # DO NOT CLEAR THE FLAG BEFORE ASKING FOR THE RESTORE (v55).  `_tac_cleanroom_restore`
    # gates on `_TAC_CLEANROOM_ENTERED == 1`, so zeroing it here first turned this restore into
    # a NO-OP while the comment claimed "runners held so far released": measured 2026-12-10
    # 18:18-18:24 in `model autotune 3` (autotune-20261210-181818-rows-3_to_3.log), the entry
    # had already switched the fleet to the hosted model and stopped the chat lane, then the
    # hold found a busy runner, refused with 7, and the box kept BOTH — the fleet stayed on the
    # paid lane with its slot intact and the lane stayed down until it was cleared by hand.
    # Release our own suspend marker BEFORE _tac_cleanroom_restore restarts any lane,
    # otherwise llama-lane-arbiter.sh sees live $$ in $SUSPEND and systemd skips the start (rc 78 -> 0).
    local _susp="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
    # swallow-ok: release is owner-checked and idempotent; failing to clear must not skip restore
    _tac_suspend_release "$_susp" >/dev/null 2>&1 || true
    _tac_cleanroom_restore   # restores what this entry stood down, and consumes the flag itself
    return 7   # 7 = CI in flight; whatever this entry stood down has now been put back
}

# _tac_cleanroom_reap_unsupervised — TERM/KILL CUDA llama-server processes with no unit.
_tac_cleanroom_reap_unsupervised() {
    local _p _cmd _w8
    while IFS= read -r _p; do
        [[ -n "$_p" ]] || continue
        # swallow-ok: a process that exited mid-scan has no cmdline
        _cmd="$(tr '\0' ' ' < "/proc/$_p/cmdline" 2>/dev/null)" || _cmd=""
        _tac_cleanroom_msg \
            "clean-room: stopping unsupervised CUDA server pid $_p: ${_cmd:-unknown}"
        # swallow-ok: a pid that already exited is the outcome wanted
        kill -TERM "$_p" 2>/dev/null || true
        _w8=0
        # swallow-ok: probe loop checking whether the process exited under TERM
        while kill -0 "$_p" 2>/dev/null && (( _w8 < 15 )); do
            sleep 1
            _w8=$(( _w8 + 1 ))
        done
        # swallow-ok: checking whether the process survived TERM to escalate to KILL
        if kill -0 "$_p" 2>/dev/null; then
            # swallow-ok: the read-back below reports a survivor
            kill -KILL "$_p" 2>/dev/null || true
            sleep 1
        fi
        # swallow-ok: read-back check verifying whether the process is gone
        if kill -0 "$_p" 2>/dev/null; then
            _tac_cleanroom_msg "clean-room: could NOT stop pid $_p - census may refuse"
        else
            _tac_cleanroom_msg \
                "clean-room: stopped pid $_p (no unit to restore - relaunch by hand)"
        fi
    done < <(_tac_unsupervised_cuda_pids)
}

# _tac_cleanroom_drain_card — wait (bounded) for VRAM usage to settle after stops.
#
# SETTLED IS A BAND, NOT AN EQUALITY (v47, 2026-12-08).  This gate used to require three
# BIT-EXACT consecutive readings, which no unified-memory box can produce: the WSL2
# compositor holds 1.6-2.4 GiB and drifts by tens of MiB between samples, so memory.used
# never repeats (measured at idle on the RTX Spark N1X, 2026-12-08: 1639 1619 1608 1591
# 1612 1606 1604 1607 1608 1606 1605 1626).  It returned 1 on EVERY run, exported
# AUTOTUNE_DRAIN_UNSETTLED=1, and stamped every row on this box INDICATIVE — the autotune-1
# run of 2026-12-08 printed "still moving (2347 MiB) after 30s" and then, in the same
# breath, a census that PROVED single tenancy (tenant_count=0, held 2361 MiB of 6144).
# A tenant that is still unloading releases hundreds of MiB per sample; a desktop releases
# none.  Settling on a tolerance band keeps the teeth against a draining tenant and stops
# refusing a card that is merely breathing.  TAC_CLEANROOM_DRAIN_TOL_MIB overrides the band.
_tac_cleanroom_drain_card() {
    # The GUARD must honour the same seam as the reading below: `command -v nvidia-smi`
    # asks the ambient PATH, and the CI runner's PATH has no WSL nvidia-smi, so the drain
    # returned before reading its stub and both suite cases failed there while passing on a
    # shell whose PATH carries /usr/lib/wsl/lib (measured 2026-12-11).
    local _cr_smi="${TAC_SMI_BIN:-nvidia-smi}"
    command -v "$_cr_smi" >/dev/null 2>&1 || return 0
    local _cr_used="" _cr_waited=0 _cr_n=0 _cr_tries=15
    local _cr_band="${TAC_CLEANROOM_DRAIN_TOL_MIB:-64}"
    local _cr_gap="${TAC_CLEANROOM_DRAIN_INTERVAL_S:-2}"
    local _cr_i _cr_lo _cr_hi
    local -a _cr_hist=()
    [[ "$_cr_band" =~ ^[0-9]+$ ]] || _cr_band=64
    [[ "$_cr_gap" =~ ^[0-9]+$ ]] || _cr_gap=2
    # A SAMPLE COUNT, not a seconds counter: the window stays the 15 readings the gate has
    # always taken, and the poll interval is a seam the suite can set to 0.
    while (( _cr_n < _cr_tries )); do
        _cr_used="$(_tac_gpu_used_mib)"
        [[ -n "$_cr_used" ]] || break
        if [[ "$_cr_used" =~ ^[0-9]+$ ]]; then
            _cr_hist+=("$_cr_used")
            # Only the last three readings decide: a tenant's release is visible there,
            # and an older floor says nothing about what the card is doing now.
            if (( ${#_cr_hist[@]} > 3 )); then _cr_hist=("${_cr_hist[@]:1}"); fi
            if (( ${#_cr_hist[@]} == 3 )); then
                _cr_lo="${_cr_hist[0]}"
                _cr_hi="${_cr_hist[0]}"
                for _cr_i in "${_cr_hist[@]}"; do
                    # `if`, not `(( )) && x=`: a false test would make the loop body fail
                    # under the `set -e` some suites run this helper under.
                    if (( _cr_i < _cr_lo )); then _cr_lo="$_cr_i"; fi
                    if (( _cr_i > _cr_hi )); then _cr_hi="$_cr_i"; fi
                done
                if (( _cr_hi - _cr_lo <= _cr_band )); then
                    _tac_cleanroom_msg \
                        "clean-room: card drained - ${_cr_used} MiB held within a ${_cr_band} MiB band after ${_cr_waited}s"
                    return 0
                fi
            fi
        fi
        _cr_n=$(( _cr_n + 1 ))
        if (( _cr_n < _cr_tries )); then
            sleep "$_cr_gap"
            _cr_waited=$(( _cr_waited + _cr_gap ))
        fi
    done
    if [[ -n "$_cr_used" ]]; then
        _tac_cleanroom_msg \
            "clean-room: WARNING still moving (${_cr_used} MiB, above a ${_cr_band} MiB band) after ${_cr_waited}s"
        # 1 = the baseline below would judge a card another process still owns.  The caller
        # exports the flag so every row this hold measures is stamped INDICATIVE.
        return 1
    fi
    return 0
}

# _tac_cleanroom_note_unsettled_drain — record that the drain closed with VRAM moving, so
# every row this hold measures is stamped INDICATIVE.  Extracted from the enter function to
# keep it under the function-length ratchet's bound.
_tac_cleanroom_note_unsettled_drain() {
    AUTOTUNE_DRAIN_UNSETTLED=1
    export AUTOTUNE_DRAIN_UNSETTLED
    _tac_cleanroom_warn \
        "clean-room: the card was still MOVING when the drain window closed —" \
        "rows measured under this hold are stamped INDICATIVE (single-tenancy was not proved)"
}

# _tac_cleanroom_switch_fleet [lane] -- point the fleet model away from the lane under test.
# Sets _TAC_CLEANROOM_FLEET_SWITCHED on success so the restore path knows to switch it back.
_tac_cleanroom_switch_fleet() {
    local _lane="${1:-}"
    local _fleet_script="$_TAC_CLEANROOM_REPO/bin/fleet-model.sh"
    local _openclaw_cfg="${OPENCLAW_CONFIG:-$HOME/.openclaw/openclaw.json}"
    [[ -f "$_openclaw_cfg" && -f "$_fleet_script" ]] || return 0
    local _fleet_out=""
    if _fleet_out=$(bash "$_fleet_script" sweep 2>&1); then
        _TAC_CLEANROOM_FLEET_SWITCHED=1
        [[ -n "$_fleet_out" ]] && _tac_cleanroom_msg "$_fleet_out"
    else
        [[ -n "$_fleet_out" ]] && _tac_cleanroom_msg "$_fleet_out"
        _tac_cleanroom_msg \
            "=== WARNING: fleet model NOT switched - agents will be denied ${_lane:-lane}"
    fi
}

# _tac_cleanroom_foreign_tenant — 0 when the GPU belongs to another agent's run, after
# SAYING so; 1 when the card is free.
#
# A FOREIGN TENANT IS NOT OURS TO STAND DOWN FOR (measured 2026-12-03 10:48-10:50 in
# ubuntu-console).  The VRAM baseline every caller asks AFTER the clean-room judges BYTES,
# and a lock holder that has not allocated yet is invisible to it: an investigator ingest
# held gpu.lock (pid 4041945) while the card read 6016 MiB, under the 6144 MiB census cap,
# so the census PASSED and the clean-room stopped two tenants, three CI runners, the
# watchdog timers and the chat lane, switched the fleet model — and the batch then halted
# at its own per-row tenancy gate (exit 5) without measuring a single row.
_tac_cleanroom_foreign_tenant() {
    local _holder=""
    _tac_gpu_foreign_owner || return 1
    # swallow-ok: the recorded pid is diagnostic detail; the refusal below does not depend on it
    _holder="$(_tac_gpu_lock_holder 2>/dev/null || true)"
    _tac_cleanroom_warn \
        "=== clean-room: REFUSING — the GPU belongs to another agent's run"
    _tac_cleanroom_warn \
        "    (investigator GPU lock, pid ${_holder:-unknown}); nothing was stood down and"
    _tac_cleanroom_warn \
        "    nothing was measured.  A restart will not fix it; re-run when the holder exits."
    return 0
}

# _tac_cleanroom_stop_alt_tenants — stop active Basalt/Fermion serving units
# not listed in LLM_AUTOTUNE_CENSUS and record them for _tac_cleanroom_restore.
_tac_cleanroom_stop_alt_tenants() {
    local _alt_units="" _alt_u
    local -a _alt_q=(
        systemctl --user list-units --type=service "--state=active,activating"
        --no-legend --no-pager 'llama-basalt-*.service' 'llama-fermion-*.service'
    )
    # swallow-ok: absent systemd user manager or no alt units yields empty list
    _alt_units="$("${_alt_q[@]}" 2>/dev/null | awk '{print $1}')"
    for _alt_u in $_alt_units; do
        [[ -n "$_alt_u" ]] || continue
        [[ " ${LLAMA_LANE_KEEP_UNITS:-} " == *" $_alt_u "* ]] && continue
        [[ " ${_TAC_CLEANROOM_TENANTS_STOPPED[*]-} " == *" $_alt_u "* ]] && continue
        # swallow-ok: a failed stop is reported explicitly by the else branch below
        if systemctl --user stop "$_alt_u" >/dev/null 2>&1; then
            _TAC_CLEANROOM_TENANTS_STOPPED+=("$_alt_u")
            _tac_cleanroom_msg "clean-room: stopped tenant $_alt_u"
        else
            _tac_cleanroom_msg "clean-room: could NOT stop $_alt_u - readings will be CONTENDED"
        fi
    done
}

# _tac_cleanroom_stop_lane <lane_unit> — stop the primary lane and record it for restore.
# Recording non-census lanes ensures discrete-card profiles (empty census) and AUTOTUNE_CLEAN_ROOM=0
# still restore the primary lane on exit.
_tac_cleanroom_stop_lane() {
    local _lane="${1:-}"
    [[ -n "$_lane" ]] || return 0
    # swallow-ok: inactive or absent primary lane has nothing to stop or restore
    systemctl --user is-active --quiet "$_lane" 2>/dev/null || return 0
    # swallow-ok: failure to stop the lane is warned explicitly below
    if systemctl --user stop "$_lane" >/dev/null 2>&1; then
        if [[ " ${_TAC_CLEANROOM_TENANTS_STOPPED[*]-} " != *" $_lane "* ]]; then
            _TAC_CLEANROOM_TENANTS_STOPPED+=("$_lane")
        fi
    else
        _tac_cleanroom_warn "clean-room: could not stop $_lane — baseline below decides"
    fi
}

# _tac_cleanroom_enter [lane] — take the box exclusive for a measurement sweep.  Stops the
# clean-room set (watchdogs, census tenants, CI runner holds — units AND unit-less processes,
# v49 — unsupervised CUDA servers, the lane), records every stop for restore(), and journals
# each hold so a killed sweep is recoverable by bin/ci-runner-guard.sh.  Returns 0 on entry, 1
# when the box could not be cleared, 5 when the GPU belongs to another tenant — in which case
# NOTHING is stopped or switched, because a run that cannot measure must not stand the fleet
# down for nothing — and 7 when a CI runner has a job IN FLIGHT (v49): refused before anything
# is touched (v51), or, if the job appeared in the gap, leaving the job running and releasing
# what had been held by then.  Nothing is measured either way.
_tac_cleanroom_enter() {
    local _default_repo
    _default_repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    _TAC_CLEANROOM_REPO="${1:-${REPO:-$_default_repo}}"
    local _lane="${2:-${LLAMA_CUDA_LANE_UNIT:-}}"
    _TAC_CLEANROOM_LOG="${3:-}"
    local _quiet="${4:-}"
    if [[ "$_quiet" == "--quiet" || "$_quiet" == "quiet" ]] \
        || [[ "$_quiet" == "1" || "${TAC_CLEANROOM_QUIET:-0}" == "1" ]]; then
        _TAC_CLEANROOM_QUIET=1
    else
        _TAC_CLEANROOM_QUIET=0
    fi
    _TAC_CLEANROOM_WATCHDOGS_STOPPED=()
    _TAC_CLEANROOM_TENANTS_STOPPED=()
    # Runner stops already recorded are OWED a restart (the CI gate's
    # local cancel, before entry): preserve them, never reset the debt.
    _TAC_CLEANROOM_RUNNERS_HELD=()
    _TAC_CLEANROOM_RUNNERS_BUSY=()
    _TAC_CLEANROOM_FLEET_SWITCHED=0

    # THE CARD MUST BE OURS BEFORE ANYTHING IS STOOD DOWN (v42): the baseline judges bytes,
    # so a holder that has not allocated yet is invisible to it.  See the helper's header.
    if _tac_cleanroom_foreign_tenant; then
        _TAC_CLEANROOM_ENTERED=0
        return 5   # 5 = another tenant owns the card; nothing stood down, nothing measured
    fi

    # A test must never stop a production unit (measured 2026-11-14, three times).
    # Predicate and safety argument: _tac_cleanroom_stops_allowed above.
    local _stops_allowed=0
    _tac_cleanroom_stops_allowed && _stops_allowed=1

    # A CI JOB IN FLIGHT IS ASKED BEFORE THE FLEET IS SWITCHED OR ANYTHING IS STOPPED (v51).
    # This is the same question the runner hold asks below, so a race is still refused there;
    # here it is asked as a PURE READ, because the refusal costs the caller the whole run and
    # it must not cost the box its serving lane as well.  Measured 2026-12-10 05:40:25,
    # `model autotune 1`: the fleet primary was switched to the hosted API and the chat lane
    # stopped, the runner hold then named a busy runner, and the entry refused with 7 —
    # a serving outage for a sweep that measured nothing.  An EXIT trap loses the restore on
    # SIGKILL/OOM, so the exposure is not always recovered.
    if [[ "${TAC_WINDOW_PURPOSE:-measure}" != serve ]] && (( _stops_allowed == 1 )) \
        && [[ "${AUTOTUNE_CLEAN_ROOM:-1}" == "1" ]] && _tac_cleanroom_runners_in_flight; then
        _tac_cleanroom_warn \
            "=== clean-room: REFUSING — a CI runner has a job IN FLIGHT; a row taken beside it" \
            "is CONTENDED (measured 8-15x).  Nothing was stood down and nothing will be" \
            "measured; re-run when CI is idle."
        _TAC_CLEANROOM_ENTERED=0
        return 7   # 7 = CI in flight; no stop, no fleet switch, nothing measured
    fi

    _TAC_CLEANROOM_ENTERED=1
    export TAC_CLEANROOM_OWNER_PID="$$"

    _tac_cleanroom_switch_fleet "$_lane"

    # A RUNNER CENSUS NEEDS NO STOP (v49).  The runner hold sits inside the stops_allowed gate
    # below only because every stop does; reading /proc and REPORTING is not a stop, and
    # leaving it out there would make a box with a job in flight read "not surveyed" — the
    # same false all-clear, one reason over.  A busy runner returns 7 like any other entry.
    if [[ "${TAC_WINDOW_PURPOSE:-measure}" != serve ]] && (( _stops_allowed == 0 )) \
        && declare -F systemctl >/dev/null && [[ "${AUTOTUNE_CLEAN_ROOM:-1}" == "1" ]]; then
        # propagates 0 (proceed) or 7 (CI in flight), the same codes the measuring path returns
        _tac_cleanroom_runner_refusal || return $?
    fi

    if (( _stops_allowed == 0 )); then
        _tac_cleanroom_msg \
            "=== clean-room: REFUSING to stop real units under TAC_TEST_TMPDIR=${TAC_TEST_TMPDIR}" \
            "- a test must not take the production tier down; the baseline gate will refuse"
    elif [[ "${AUTOTUNE_CLEAN_ROOM:-1}" == "1" ]]; then
        _tac_cleanroom_msg "=== clean-room: isolating GPU and CPU for measurement"
        local _w _t _r _runner_units=""
        for _w in llama-watchdog.timer llama-watchdog-guard.timer llama-watchdog.service; do
            # swallow-ok: inactive watchdog units have nothing to hold
            systemctl --user is-active --quiet "$_w" 2>/dev/null || continue
            # swallow-ok: a failed hold is reported by the else branch below, never hidden
            if systemctl --user stop "$_w" >/dev/null 2>&1; then
                _TAC_CLEANROOM_WATCHDOGS_STOPPED+=("$_w")
                _tac_cleanroom_msg "clean-room: held $_w (would otherwise revive stopped tenants)"
            else
                _tac_cleanroom_msg "clean-room: could NOT hold $_w - a tenant may revive mid-run"
            fi
        done
        for _t in ${LLM_AUTOTUNE_CENSUS:-}; do
            # swallow-ok: inactive tenant units have nothing to stop
            if systemctl --user is-active --quiet "$_t" 2>/dev/null; then
                # swallow-ok: a failed stop is reported by the else branch below
                if systemctl --user stop "$_t" >/dev/null 2>&1; then
                    _TAC_CLEANROOM_TENANTS_STOPPED+=("$_t")
                    _tac_cleanroom_msg "clean-room: stopped tenant $_t"
                else
                    _tac_cleanroom_msg "clean-room: could NOT stop $_t - readings will be CONTENDED"
                fi
            fi
        done
        _tac_cleanroom_stop_alt_tenants
        # Codes, not words (v38): the file-state column is OFFSET from `first` and
        # 7 = CI in flight, propagated exactly as the census-only path above returns it
        [[ "${TAC_WINDOW_PURPOSE:-measure}" == serve ]] \
            || _tac_cleanroom_runner_refusal || return $?
        # The reap is NOT covered by the seam: a stop is restorable and recorded in the
        # stopped-list, a kill is neither, and no systemctl stub can cover a `kill`.
        if [[ "${AUTOTUNE_CLEAN_ROOM_REAP_UNSUPERVISED:-1}" == "1" ]]; then
            if [[ -n "${TAC_TEST_TMPDIR:-}" ]]; then
                _tac_cleanroom_msg \
                    "=== clean-room: REFUSING to reap unsupervised pids under TAC_TEST_TMPDIR"
            else
                _tac_cleanroom_reap_unsupervised
            fi
        fi
    else
        _tac_cleanroom_msg \
            "=== clean-room: DISABLED (AUTOTUNE_CLEAN_ROOM=${AUTOTUNE_CLEAN_ROOM:-})"
    fi

    # OUTSIDE the AUTOTUNE_CLEAN_ROOM block: =0 skips the revivers and tenants, still reaches
    # here, and prints "DISABLED" while doing it. Same predicate: a test must not stop a lane.
    if [[ -n "$_lane" ]] && (( _stops_allowed == 1 )); then
        _tac_cleanroom_stop_lane "$_lane"
    fi

    if [[ "${AUTOTUNE_CLEAN_ROOM:-1}" == "1" ]]; then
        # An unsettled card is reported here AND stamped on the rows below, not hidden.
        if ! _tac_cleanroom_drain_card; then
            _tac_cleanroom_note_unsettled_drain
        fi
    fi
}


# _tac_cleanroom_tenant_port <unit> — print the --port from the unit's ExecStart, or nothing.
# Box-aware by construction: the port is read from the unit this box actually runs
# (Dell CUDA lane 18081, ASUS lanes differ), never hardcoded here.
_tac_cleanroom_tenant_port() {
    local _cat
    # swallow-ok: unreadable unit means no port; caller falls back to is-active
    _cat="$(systemctl --user cat "$1" 2>/dev/null)" || return 0
    if [[ "$_cat" =~ --port[=[:space:]]([0-9]+) ]]; then
        printf '%s\n' "${BASH_REMATCH[1]}"
    fi
}

# _tac_cleanroom_restore_health_timeout — print the validated health-wait bound.
# Unset or invalid (non-numeric, negative, fractional) means the 240s default:
# a typo in the knob must not silently shorten the wait to a bound the report
# then misstates.  The report reads this same resolver, so the seconds it
# names are the seconds actually waited.
_tac_cleanroom_restore_health_timeout() {
    local _timeout="${TAC_CLEANROOM_RESTORE_HEALTH_TIMEOUT_S:-240}"
    [[ "$_timeout" =~ ^[0-9]+$ ]] || _timeout=240
    printf '%s\n' "$_timeout"
}

# _tac_cleanroom_tenant_healthy <unit> — bounded wait for a restored tenant to serve.
# A started unit is not a restored lane: llama-server reports active while still
# loading, and that loading is exactly the GPU activity the watchdog mistook for a
# foreign workload (2026-12-23 12:56:35). Probe /health on the unit's own port when
# it declares one, else fall back to is-active. Bounded by
# TAC_CLEANROOM_RESTORE_HEALTH_TIMEOUT_S (default 240) so a tenant that never comes
# up cannot hold the watchdogs down forever; the caller releases them either way.
_tac_cleanroom_tenant_healthy() {
    local _unit="$1" _port _timeout
    _timeout="$(_tac_cleanroom_restore_health_timeout)"
    _port="$(_tac_cleanroom_tenant_port "$_unit")"
    local _deadline=$(( SECONDS + _timeout ))
    while :; do
        if [[ -n "$_port" ]]; then
            # swallow-ok: a refused probe is the not-yet-healthy answer waited out
            if curl -fsS -m 2 "http://127.0.0.1:${_port}/health" >/dev/null 2>&1; then
                return 0
            fi
        # swallow-ok: is-active answering non-zero is the not-yet-up state being waited out
        elif systemctl --user is-active --quiet "$_unit" 2>/dev/null; then
            return 0
        fi
        (( SECONDS < _deadline )) || return 1
        sleep 1
    done
}


# _tac_cleanroom_tenant_health_report <unit> — wait for health, report either way.
# The verdict is reported, never fatal: a tenant that does not come up within the
# bounded wait still lets the restore finish and release the watchdogs, because a
# permanently suspended watchdog is a worse outage than a lane the retry timer
# and the watchdog itself can then work on.
_tac_cleanroom_tenant_health_report() {
    local _timeout
    _timeout="$(_tac_cleanroom_restore_health_timeout)"
    if _tac_cleanroom_tenant_healthy "$1"; then
        _tac_cleanroom_msg "clean-room: tenant $1 healthy"
    else
        _tac_cleanroom_warn \
            "clean-room: tenant $1 did not pass health within" \
            "${_timeout}s - releasing watchdogs anyway"
    fi
}

# _tac_cleanroom_release_watchdogs — restart the watchdog units clean-room held.
# Called LAST by _tac_cleanroom_restore, after tenants are restored and healthy:
# a watchdog released earlier probes a still-loading tenant, reads its GPU load as
# a foreign workload, and stops the lane clean-room just restored (measured
# 2026-12-23 12:56:35, Dell). Every restore path reaches this, failure included,
# so the hold is bounded by the restore itself, never permanent.
_tac_cleanroom_release_watchdogs() {
    local _w
    for _w in "${_TAC_CLEANROOM_WATCHDOGS_STOPPED[@]:-}"; do
        [[ -n "$_w" ]] || continue
        # swallow-ok: a failed release is reported by the else branch below, never hidden
        if systemctl --user start "$_w" >/dev/null 2>&1; then
            _tac_cleanroom_msg "clean-room: released watchdog $_w"
        else
            _tac_cleanroom_warn "clean-room: FAILED to release $_w - start it by hand"
        fi
    done
    _TAC_CLEANROOM_WATCHDOGS_STOPPED=()
}

# _tac_cleanroom_restore — idempotently restore tenants, runners, fleet, and watchdogs LAST.
_tac_cleanroom_restore() {
    # RESTORE WHAT WAS DONE, NOT WHAT ONE FLAG SAYS SHOULD HAVE BEEN (v55).  The flag alone
    # was the whole guard, so any path that cleared it first made this function a no-op while
    # everything it owed was still owed — which is exactly what the runner refusal did (see
    # its header).  A recorded stop, a held runner, or a fleet switch each owe a restore on
    # their own, so the question is asked of the RECORD.
    local _owed=0
    if (( ${_TAC_CLEANROOM_ENTERED:-0} == 1 )); then _owed=1; fi
    if (( ${_TAC_CLEANROOM_FLEET_SWITCHED:-0} == 1 )); then _owed=1; fi
    if (( ${#_TAC_CLEANROOM_WATCHDOGS_STOPPED[@]} > 0 )); then _owed=1; fi
    if (( ${#_TAC_CLEANROOM_TENANTS_STOPPED[@]} > 0 )); then _owed=1; fi
    if (( ${#_TAC_CLEANROOM_RUNNERS_STOPPED[@]} > 0 )); then _owed=1; fi
    if (( ${#_TAC_CLEANROOM_RUNNERS_HELD[@]} > 0 )); then _owed=1; fi
    if (( ${#_TAC_CI_RUNNER_DIRS_STOPPED[@]} > 0 )); then _owed=1; fi
    (( _owed == 1 )) || return 0
    # Inherited clean-room: the ancestor owns every hold; releasing here
    # would let queued CI start beside the next row.
    if [[ "${_TAC_CLEANROOM_INHERITED:-0}" == "1" ]]; then return 0; fi
    _TAC_CLEANROOM_ENTERED=0
    unset TAC_CLEANROOM_OWNER_PID
    local _t _r _rscope _runit
    # WATCHDOGS LAST (v10). The stopped watchdog units are the hold that keeps the
    # watchdog from probe-and-stopping a tenant this restore is bringing back:
    # released first, llama-watchdog.timer fired immediately on the Dell
    # (2026-12-23 12:56:35), read the loading tenant's own 17% GPU util as a
    # foreign workload, and stopped it 1s after restore. The suspend marker
    # cannot carry this hold — v8: the lane arbiter refuses the tenant start
    # while it is up — so tenants restore and health-check under the stopped
    # watchdogs, and _tac_cleanroom_release_watchdogs runs at the very end.
    # No return path below skips it: a failed tenant restore still releases
    # the watchdogs, so the hold is bounded, never permanent.
    for _t in "${_TAC_CLEANROOM_TENANTS_STOPPED[@]:-}"; do
        [[ -n "$_t" ]] || continue
        # CLEAR A FAILED STATE FIRST, THEN START (measured 2026-12-14 23:28 GMT).  A lane the
        # bench SIGKILLed mid-request is left `Result=exit-code`, and a plain start on a failed
        # unit is refused — so the clean-room printed
        #   clean-room: FAILED to restore llama-cuda-llama32-3b-chat.service - start it by hand
        # while systemd's OWN retry brought the same unit up a minute later (NRestarts=1,
        # Result=success, /health 200).  The warning was true of the call and false of the box,
        # which is the worst shape a teardown message can take: it sends someone to do work
        # that is not needed.  Same repair the lane restorer already carries (c8badd54).
        # swallow-ok: reset-failed on a healthy unit is a no-op; the start below is the verdict
        systemctl --user reset-failed "$_t" >/dev/null 2>&1 || true
        # swallow-ok: a failed restore is reported by the else branch below, never hidden
        if systemctl --user start "$_t" >/dev/null 2>&1; then
            _tac_cleanroom_msg "clean-room: restored tenant $_t"
            _tac_cleanroom_tenant_health_report "$_t"
        else
            # One retry, because a start refused for a reason that has since cleared (a port
            # still in TIME_WAIT, a stop still winding down) is the ordinary case right after a
            # row, not a fault.  The verdict is still the second call's own exit status.
            sleep 5 # intentional-sleep: let the stopped server release its listening socket
            # swallow-ok: reset-failed on a healthy unit is a no-op; the retry below is the verdict
            systemctl --user reset-failed "$_t" >/dev/null 2>&1 || true
            # swallow-ok: a failed retry is reported by the else branch immediately below
            if systemctl --user start "$_t" >/dev/null 2>&1; then
                _tac_cleanroom_msg "clean-room: restored tenant $_t (on retry)"
                _tac_cleanroom_tenant_health_report "$_t"
            else
                _tac_cleanroom_warn "clean-room: FAILED to restore $_t - start it by hand"
            fi
        fi
    done
    _TAC_CLEANROOM_TENANTS_STOPPED=()
    for _r in "${_TAC_CLEANROOM_RUNNERS_STOPPED[@]:-}"; do
        [[ -n "$_r" ]] || continue
        # "<scope>|<unit>": a system unit goes back through sudo, a user unit through --user.
        _rscope="${_r%%|*}"
        _runit="${_r#*|}"
        # swallow-ok: a failed release is reported by the else branch below, never hidden
        if _tac_cleanroom_runner_ctl "$_rscope" start "$_runit" >/dev/null 2>&1; then
            _tac_cleanroom_msg "clean-room: released runner $_runit"
        else
            _tac_cleanroom_warn "clean-room: FAILED to release $_runit - start it by hand"
        fi
    done
    _TAC_CLEANROOM_RUNNERS_STOPPED=()
    # The SIGSTOP holds (v49) go back FIRST: a frozen listener is not in any stopped-list
    # systemd can restart, and SIGCONT on a pid that has since exited is harmless.
    local _hp _hdir
    for _hp in "${_TAC_CLEANROOM_RUNNERS_HELD[@]:-}"; do
        [[ -n "$_hp" ]] || continue
        _hdir="${_hp#*|}"
        # swallow-ok: a pid that exited while held is already not competing; the warning below reports a live one
        if kill -CONT "${_hp%%|*}" 2>/dev/null; then
            _tac_cleanroom_msg "clean-room: released runner pid ${_hp%%|*} (SIGCONT, $_hdir)"
        else
            _tac_cleanroom_warn \
                "clean-room: runner pid ${_hp%%|*} ($_hdir) is gone - nothing to resume"
        fi
    done
    _TAC_CLEANROOM_RUNNERS_HELD=()
    _TAC_CLEANROOM_RUNNERS_BUSY=()
    _tac_ci_relaunch_stopped_dirs
    if (( ${_TAC_CLEANROOM_FLEET_SWITCHED:-0} == 1 )); then
        _TAC_CLEANROOM_FLEET_SWITCHED=0
        local _fleet_script="${_TAC_CLEANROOM_REPO:-}/bin/fleet-model.sh"
        # A FROZEN SNAPSHOT CAN BE GONE BY THE TIME THE RUN ENDS (v53), and this used to skip
        # the restore in SILENCE.  Measured 2026-12-10: a finished `autotune-rows.sh 3` left
        # the fleet on the sweep model with its slot intact, and nothing on disk said why.  A
        # long run executes from /tmp/llm-harness-snap.* and another run's cleanup reaps those
        # trees BY AGE, so a run can outlive its own copy of this tool.  The slot is an
        # absolute path and `restore` is idempotent, so the real checkout answers instead;
        # only when NEITHER exists does this refuse, by name, with the command a human needs.
        if [[ ! -f "$_fleet_script" && -n "${TAC_HARNESS_ORIG_REPO:-}" ]] \
            && [[ -f "${TAC_HARNESS_ORIG_REPO}/bin/fleet-model.sh" ]]
        then
            _fleet_script="${TAC_HARNESS_ORIG_REPO}/bin/fleet-model.sh"
            _tac_cleanroom_warn \
                "clean-room: the run's snapshot has no fleet-model.sh - restoring through $_fleet_script"
        elif [[ ! -f "$_fleet_script" ]] && [[ -d "$(dirname "${BASH_SOURCE[0]}")" ]]
        then
            _fleet_script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/fleet-model.sh"
            _tac_cleanroom_warn \
                "clean-room: the run's snapshot has no fleet-model.sh - restoring through $_fleet_script"
        fi
        if [[ ! -f "$_fleet_script" ]]
        then
            _tac_cleanroom_warn \
                "clean-room: FAILED to restore fleet model - no fleet-model.sh to run; run bin/fleet-model.sh restore"
        elif ! bash "$_fleet_script" restore
        then
            _tac_cleanroom_warn \
                "clean-room: FAILED to restore fleet model - run bin/fleet-model.sh restore"
        fi
    fi
    # LAST, on every path (v10): tenants are back and health-checked, runners
    # and fleet restored; only now may the watchdog probe the card again.
    _tac_cleanroom_release_watchdogs
}

_TAC_WINDOW_SUSPEND=""
_TAC_WINDOW_SUSPEND_HELD=0
_TAC_WINDOW_CLEANROOM_ENTERED=0

# _tac_measurement_window_enter <caller> <suspend> <repo> <lane> <log> [wait_s] [poll_s]
# Acquire the watchdog suspend hold, gate on idle CI, enter clean-room isolation, and wait for
# a clean GPU baseline.  Returns 0 on entry; 1 on suspend/baseline error; 7 on CI; 5 on tenant.
_tac_measurement_window_enter() {
    local _caller="$1" _suspend="$2" _repo="$3" _lane="$4" _log="$5"
    local _wait_s="${6:-90}" _poll_s="${7:-2}" _owner _cleanroom_rc=0
    local _baseline_rc=0 _baseline_out _baseline_reason
    _TAC_WINDOW_SUSPEND="$_suspend"
    _TAC_WINDOW_SUSPEND_HELD=0
    _TAC_WINDOW_CLEANROOM_ENTERED=0
    _TAC_CLEANROOM_LOG="$_log"
    if ! _tac_suspend_acquire "$_suspend"; then
        _owner="$(_tac_suspend_pid "$_suspend")"
        _tac_cleanroom_warn \
            "${_caller}: REFUSING — $_suspend is held by a live run (owner pid ${_owner:-unknown})"
        return 1
    fi
    _TAC_WINDOW_SUSPEND_HELD=1
    if [[ "${TAC_WINDOW_PURPOSE:-measure}" == "serve" ]]; then
        _tac_cleanroom_msg "${_caller}: serving, not measuring — CI contention gate skipped"
    elif ! _tac_ci_gate; then
        _tac_cleanroom_warn \
            "${_caller}: REFUSING — CI is in flight on this box (rc=7); a row beside it" \
            "would be CONTENDED.  Nothing was measured; re-run when CI is idle."
        return 7  # 7 = CI job in flight
    fi
    _tac_cleanroom_enter "$_repo" "$_lane" "$_log" || _cleanroom_rc=$?
    if (( _cleanroom_rc != 0 )); then
        if (( _cleanroom_rc == 7 )); then
            _tac_cleanroom_warn \
                "${_caller}: REFUSING — a CI job is IN FLIGHT on this box (rc=7); a row beside it" \
                "would be CONTENDED.  Nothing was measured; re-run when CI is idle."
            return 7  # 7 = CI job in flight
        fi
        _tac_cleanroom_warn \
            "${_caller}: REFUSING — the clean-room refused (rc=${_cleanroom_rc}); nothing was measured"
        return 5  # 5 = foreign tenant or cleanroom refusal
    fi
    _TAC_WINDOW_CLEANROOM_ENTERED=1
    _baseline_out="$(_tac_gpu_wait_baseline "$_wait_s" "$_poll_s")" || _baseline_rc=$?
    if [[ -n "$_baseline_out" ]]; then
        _tac_cleanroom_msg "$_baseline_out"
    fi
    if (( _baseline_rc != 0 )); then
        # reason= is diagnostic detail only; refusal stands without it.
        _baseline_reason=$(sed -n 's/^reason=//p' <<< "$_baseline_out" | head -1)
        if (( _baseline_rc == 2 )); then
            _tac_cleanroom_warn \
                "=== ABORT: LLM_AUTOTUNE_CENSUS is set but LLM_AUTOTUNE_CENSUS_MAX_MIB is not" \
                "a positive integer — a census with no bound is not a gate"
        else
            _tac_cleanroom_warn \
                "=== ABORT: the VRAM baseline is not clear (${_baseline_reason:-unknown})" \
                "— NOT measuring"
        fi
        return 1
    fi
    return 0
}

# _tac_measurement_window_exit — idempotently release the suspend hold, then
# restore the clean-room. ORDER IS THE FIX (v8): the arbiter refuses a tenant
# start while our own suspend marker is up, and systemd reports that refusal
# as an exec-condition skip with rc 0, so restore-first left production down
# until the retry timer. Releasing first is safe here because the measured /
# served server is already stopped by the caller (basalt-lane __basalt_stop,
# bench teardown) and _tac_suspend_release itself waits (bounded) for the
# card to clear before dropping the marker.
_tac_measurement_window_exit() {
    if (( ${_TAC_WINDOW_SUSPEND_HELD:-0} == 1 )) && [[ -n "${_TAC_WINDOW_SUSPEND:-}" ]]; then
        _tac_suspend_release "$_TAC_WINDOW_SUSPEND"
        _TAC_WINDOW_SUSPEND_HELD=0
    fi
    if (( ${_TAC_WINDOW_CLEANROOM_ENTERED:-0} == 1 )); then
        _tac_cleanroom_restore
        _TAC_WINDOW_CLEANROOM_ENTERED=0
    fi
}

# end of file
