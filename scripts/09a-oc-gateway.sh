# shellcheck shell=bash
# --- Module: 09a-oc-gateway ---
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 49
#   v49 (2026-12-28): document __so_show_errors() and __oc_safe_gateway_shutdown() (§18.3 9.5).
#   v48 (2026-12-16): no literal LLM_SERVICE_PORT fallback.  The production lane's port is a fact
#     of the BOX, and the literal here was the XPS's 18081; with the profile unmatched, `so`
#     reported "Local LLM offline" against a port nothing served on the ASUS.  Both probes now
#     refuse with "[unknown — no box profile matched]" instead of asking the wrong port.
#   v47 (2026-12-14): the lane line names the DEVICE, and lists only this box's lanes.
#     Wayne asked: "update Llama lanes to say which gpu or cpu is used".  The two lanes that
#     read `Llama-3.2-3B chat` on 18081 and 18085 were indistinguishable — one the CUDA card,
#     one the Intel Xe — so `__llm_lane_device` maps the unit name (`-cuda-` → CUDA,
#     `-xe-` → Xe iGPU, `-cpu-` → CPU, else `?`) and the device is printed beside the port.
#     `__llm_lane_rows` now also filters to LLAMA_LANE_SPECS: it walked every active
#     `llama-*.service`, so :18085 kept appearing after the primary moved and read as a
#     duplicate.  Measured: `so` went from 4 lanes to the 3 this box serves.
#   v46 (2026-12-14): the status view names WHAT is resident, in one readable line.
#     Wayne asked to see the local LLMs "(eg chat, embedding, etc.) … if we have too many
#     running at once", and then that the line read plainly ("qwen4 chat and qwen3 embedding"):
#     the all-green path returned after one port row, and a unit-name list needed decoding.
#     __llm_lane_spec reads each unit's authored Description ("… CUDA tier, Qwen4-35B-A3B, chat
#     (port 18091)") for model, role and port, falling back to the unit name and the host conf's
#     LLAMA_LANE_SPECS port; __so_llm_lane_inventory prints one line for every resident lane with
#     the total — "2 running — harrier-oss-v1-0.6b embeddings (:18080), Qwen4-35B-A3B chat
#     (:18091)".  One line means the primary is not listed beside its own row.
#     __llm_lane_rows keeps its two-field contract: 09c's stop view reads it as a pair.
#   v45 (2026-12-14): the status view no longer prints the primary lane twice.  The "Local LLM"
#     row names the unit that owns the gateway's port, and the lane loop then listed every
#     active llama-*.service including that same unit — measured on the ProArt box as
#     "Local LLM … llama-cuda-qwen4-35b-a3b-chat" followed by "Llama lane … the same unit",
#     which reads as two chat lanes.  The loop now skips the primary; every OTHER lane still
#     gets its row, which is what the list is for.
#   v44 (2026-12-13): classify all 36 startup/probe error suppressions with explicit
#     `# swallow-ok:` annotations and factor multiline PowerShell/jq snippets into locals
#     so markers sit directly above single-line commands.
#   v43 (2026-12-03): the Tailscale Serve cycle no longer swallows a refused privilege
#     step.  Measured on the mirrored box: `sudo -n tailscale serve off` fails whenever
#     no credential is cached, and `>/dev/null 2>&1` discarded the one line that says
#     so; the restore was then skipped because `sudo -n … && __tac_info` short-circuits,
#     so the operator read a silent CYCLING with no RESTORED.  The claim is now read
#     from `tailscale serve status --json` (measured 2026-12-03: the text form printed
#     "No serve config" while --json showed the live :443 handler), a failed off/restore
#     reports its own stderr, and the restore trap is armed only for a cycle that
#     actually happened.  BATS: "the tailscale cycle reports a refused sudo instead of
#     cycling silently".
#   v42 (2026-11-11): one canonical version line; the historical entries below
#     are changelog only, so the loader sums this file once (inspection 13.4.3).
#   v41 (2026-10-29): the rows that name the production lane take its unit name from
#   the HOST PROFILE (TAC_HOST_PRIMARY_LANE) instead of hardcoding this box's Xe lane,
#   so on a box with a different primary lane the message does not name a stranger.
#   v40 (2026-10-25): the CPU-DEGRADED row ATTRIBUTES instead of sending the operator to
#   hunt for a process.  The warning it quotes already carries `work=[agent:…(…,age=…)…]`,
#   so the row names the turns filling the event loop and says the row expires with them.
#   The old text also asserted "its log shows completed client requests", which is only
#   one of the two serving witnesses the classifier accepts ('ready'/'http server
#   listening' is the other), and it prescribed `ps -eo pcpu`, a LIFETIME average that
#   sorts the `ps` invocation itself to the top (measured here at 1300 %).
#   v39 (2026-10-24): `__oc_wait_gateway_gone` replaces the single-sample read-back.  Live,
#   `xo` read the unit as `activating` while its own stop sat queued behind an auto-restart,
#   printed "the stop did not take" and exited 1, and the unit was `inactive` 30 s later.
#   The bound is the unit's own TimeoutStopUSec + 30 s, the wait prints its state and the
#   time left every OC_XO_PROGRESS_S seconds, and a caller with nothing to drain passes a
#   short settle instead.
#   v38 (2026-10-23): `so` prints one row per active fleet lane (`__llm_lane_rows`) instead
#   of one hardcoded lane standing for "Local LLM"; `xo` names the lanes it deliberately
#   leaves running.  Reporting only — no lane is stopped here.
#   v37 (2026-10-23): the shutdown queues a non-blocking stop and then signals the WHOLE
#   cgroup.  KillMode=mixed signals only the main process, so a `MainThread` child survived
#   and the main's shutdown waited on it for ~5 minutes (then SIGKILL, then the state DB's
#   offline-maintenance marker).  Wayne's 2026-09-27 `KillMode=process` request stays intact:
#   this signals the group only on a deliberate stop, never on a crash.
#   v36 (2026-10-23): the CLI-stop FALLBACK is skipped when a stop job is already queued
#   or running — the unit reads `active` during a long drain, so the fallback fired and
#   spent its whole 30 s budget for nothing (measured live).
#   v35 (2026-10-23): the shutdown stops through SYSTEMD FIRST and only falls back to the
#   CLI for a unit that still reads `active`.  Measured: CLI-first killed the process
#   outside a stop job, so `Restart=always` started it again ("Stopped"/"Started" in the
#   same second, then "Scheduled restart job"), undoing the purge's own stop.  A restart
#   that still slips in is REPLACED with `--job-mode=replace` instead of waited behind.
#   v34 (2026-10-23): `__oc_gateway_gone` reads ActiveState instead of `is-active`'s exit
#   status (which is 3 while `deactivating`), and treats only a start/restart job as a
#   return — a `stop` job is the stop we asked for.  Measured live: `oc purge` refused
#   with Job=52372 'stop running' during a normal 330 s drain.
#   v33 (2026-10-18): every `timeout … openclaw` call carries `-k 5` (or `-k 10/15` in
#   09c).  Measured: `openclaw gateway stop` IGNORES SIGTERM, so `timeout 30` sent TERM,
#   was ignored, and waited forever — the live purge hung inside it until I killed the
#   child by hand.  The stop's budget is now also a seam (OC_GATEWAY_STOP_BUDGET_S) so
#   the escalation is testable in seconds.  BATS: "a gateway stop that ignores TERM is
#   KILLED, not waited out".
#   v32 (2026-10-18): the start wait's five-secondly checks move into `__so_start_stall`.
#   Adding the refusal watch pushed `__so_start_gateway` past the §18.3 10.4 bound (a
#   function over 100 lines), so the block is extracted rather than the count
#   re-baselined. Behaviour is identical — same rows, same order, same exit.
#   v31 (2026-10-18): a start the state-DB guard REFUSES is reported at once, by name.
#   Measured 2026-10-18 (20:52-22:13 BST): a WSL shutdown cut the gateway's drain, which
#   left openclaw.sqlite sealed in "offline maintenance", and seven starts were refused
#   over 31 minutes.  `so` discarded the CLI's own stderr (> /dev/null 2>&1) — the one
#   place the reason is named — then spun its full 300 s budget and printed a bare FAILED.
#   The CLI refusal is now read, the unit's refusal is watched in the journal from this
#   attempt's own start, and the row names the guard instead of inviting a re-run.
#   v30 (2026-10-14): `__so_health_gate` asserts that the MANAGED UNIT serves the port.
#   A Gateway started as `openclaw gateway run` binds 18789 from a console while
#   openclaw-gateway.service reads inactive, and every probe `so` ran still passed, so
#   `so` printed "[RUNNING on PORT 18789]" and returned 0 (measured 2026-10-14).  A
#   non-active unit now reports "[UP but NOT the managed service]" and returns 1; a
#   stopped openclaw-gateway-guard.timer is REPORTED without changing the verdict,
#   because a maintenance window stops that timer on purpose.
#   v28 (2026-10-07): `__so_gateway_bound_age` no longer silences a failing journalctl —
#   the `2>/dev/null` is REMOVED (and its `swallow-ok` marker with it) rather than kept.
#   An unreadable journal has a defined outcome (no bind line, so no post-bind evidence,
#   and the checker falls back to its elapsed bound), while a read that fails should say
#   so on the caller's stderr — the silence the swallow gate exists to keep visible.  The
#   pipeline's status is `cut`'s (0), so a failing read cannot abort a caller under `set -e`.
#   v27 (2026-10-07): `__so_gateway_bound_age` — how many seconds ago the gateway's
#   HTTP listener bound, read from the newest "[gateway] http server listening" line.
#   09e forwards it to the enhanced checker as OC_HEALTH_GATEWAY_BOUND_AGE_S, because
#   the checker needs a POST-BIND measurement to tell a listener that has just bound
#   from one that has been bound and dark for minutes (measured 2026-10-07: bound at
#   212 s, first /health 200 at 542 s — a 330 s post-bind dark interval, where an
#   ordinary start serves as it binds).  The journal parsing stays in ONE module: the
#   checker receives a number, never a second lifecycle classifier.
#   v26 (2026-10-02): `so` also shows the daemon guard patch when it needs acting on
#   (__oc_guard_patch_state --quiet-when-ok, from 09e). The patch silently reverts on
#   every IDE-companion update and its cron self-heal can fail without reaching anyone
#   (this box has no mail transport), so the reverted state belongs on the status output
#   the operator actually reads. Quiet when the patch is applied — a row on every healthy
#   start would be noise (tests/unit/02-so-startup.bats pins both halves).
# ==============================================================================
# 09a-oc-gateway
# ==============================================================================
# @modular-section: openclaw
# @depends: constants, design-tokens, ui-engine, hooks
# @uses: llm-registry, llm-server, llm-gpu, llm-runtime, oc-health
# @exports: so, __oc_safe_gateway_shutdown

# Globals assigned by sibling modules at source time, named here instead of
# relying on a file-wide `disable=SC2154` (removed 2026-09-15): shellcheck lints
# each module in isolation and cannot see an assignment made elsewhere, so the
# module declares what it consumes.
#   colours — 03-design-tokens.sh (as `readonly`)
# `:=` assigns ONLY when the variable is unset, so this is a runtime no-op and is
# safe against the `readonly` in 03 (a plain C_Dim="$C_Dim" would abort).
: "${C_Text:=}"
: "${C_Reset:=}"
: "${C_Dim:=}"
: "${C_Warning:=}"
: "${C_Error:=}"
: "${C_Success:=}"
: "${C_Highlight:=}"

# __so_show_errors — Extract and display the most recent gateway errors.
# Pulls the last 30 log lines and shows up to 5 matching error patterns.
# ---------------------------------------------------------------------------
# Idempotent include guard: sub-modules are sourced both by their thin
# loader and directly by the profile/env loaders, so run the body once.
[[ -n "${__TAC_MOD_09A_OC_GATEWAY_LOADED:-}" ]] && return 0
__TAC_MOD_09A_OC_GATEWAY_LOADED=1

# Print recent OpenClaw gateway startup errors from the user journal.
function __so_show_errors() {
    local _svc="$1" _errors
    _errors=$(journalctl --user -u "$_svc" --no-pager -n 30 --output=cat 2>&1 \
        | grep -iE 'fail|error|port.*in use|already listening|exited|refused' | tail -5)
    if [[ -n "$_errors" ]]
    then
        printf '%s\n' "  ${C_Dim}Recent errors:${C_Reset}"
        while IFS= read -r _line
        do
            printf '%s\n' "    ${C_Dim}${_line}${C_Reset}"
        done <<< "$_errors"
    fi
}

# ---------------------------------------------------------------------------
# __so_check_stale_hold — Clear a hold file left behind by a dead maintenance run.
# Returns 0 if a stale hold was cleared, 1 if there is nothing to clear.
#
# A hold (`$OC_ROOT/.gateway-hold`) disables gateway-guard.sh's recovery, so one
# left behind by a run that died leaves the gateway down with nothing to bring it
# back — no crash and no log line, which is why it is worth surfacing from `so`,
# the command you reach for when things are down.
#
# The AGE is the safety property: a hold younger than the guard's own limit is a
# maintenance/compaction script mid-flight, and the guard is honouring it
# deliberately, so it must not be touched.  Only a hold past that limit can be one
# nothing owns.  The limit is read from the guard's own variable, so there is ONE
# threshold shared with the guard rather than two that can disagree.
# ---------------------------------------------------------------------------
function __so_check_stale_hold() {
    local _hold="${OC_ROOT:-$HOME/.openclaw}/.gateway-hold"
    [[ -e "$_hold" ]] || return 1
    local _limit="${OPENCLAW_GUARD_HOLD_MAX_AGE:-600}"
    local _now _mtime _age
    _now=$(date +%s)
    # swallow-ok: vanished or unreadable hold file falls back to 0 epoch age cleanly
    _mtime=$(stat -c %Y "$_hold" 2>/dev/null || echo 0)
    _age=$(( _now - _mtime ))
    if (( _age >= 0 && _age <= _limit )); then
        __tac_info "Gateway" "[hold present ${_age}s — recovery guard deliberately paused]" "$C_Dim"
        return 1
    fi
    __tac_info "Gateway" "[STALE HOLD ${_age}s — recovery guard disabled, clearing]" "$C_Warning"
    rm -f "$_hold"
    return 0
}

# ---------------------------------------------------------------------------
# __so_clear_stale_state — Clear stale systemd service state.
# Returns 0 if state was cleared, 1 if no stale state found.
# ---------------------------------------------------------------------------
function __so_clear_stale_state() {
    local _svc="$1"
    local _pre_state
    # swallow-ok: unreadable SubState returns empty string cleanly (non-stale)
    _pre_state=$(systemctl --user show -p SubState --value "$_svc" 2>/dev/null)
    if [[ "$_pre_state" == "auto-restart" || "$_pre_state" == "failed" ]]
    then
        __tac_info "Gateway" "[STALE — clearing ${_pre_state} state]" "$C_Warning"
        # swallow-ok: best-effort stop before resetting failed unit state
        systemctl --user stop "$_svc" 2>/dev/null
        # swallow-ok: reset-failed cleanup before start
        systemctl --user reset-failed "$_svc" 2>/dev/null
        sleep 1
        return 0
    fi
    return 1
}

# ---------------------------------------------------------------------------
# __so_free_port — Free port held by orphan process.
# Returns 0 if port freed or not held, 1 if still blocked.
# ---------------------------------------------------------------------------
function __so_free_port() {
    local _port="$1"
    local _svc="openclaw-gateway.service"
    if __test_port "$_port"
    then
        __tac_info "Gateway" "[PORT $_port HELD — freeing]" "$C_Warning"
        openclaw gateway stop >/dev/null 2>&1
        # swallow-ok: unit may already be inactive while an orphan process still binds the port
        systemctl --user stop "$_svc" 2>/dev/null
        sleep 1
        if __test_port "$_port"
        then
            # Try auto-killing a Windows holder
            if __so_check_win_port "$_port"
            then
                return 1
            fi
            # Re-check after auto-kill
            if __test_port "$_port"
            then
                __tac_info "Gateway" "[PORT $_port BLOCKED]" "$C_Error"
                return 1
            fi
        fi
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __so_cycle_tailscale_serve — Cycle Tailscale Serve if conflicting.
# Sets _ts_serve_active=1 if cycled (caller must restore).
# Uses global _ts_serve_active variable.
# ---------------------------------------------------------------------------
function __so_cycle_tailscale_serve() {
    local _port="$1" _serve_err="" _serve_json=""
    _ts_serve_active=0
    # Set when the cycle was NEEDED but `sudo -n` could not act on it.  Measured
    # 2026-12-03 on the mirrored box: `sudo -n` fails whenever no credential is
    # cached, and the old `>/dev/null 2>&1` discarded the one line that says so.
    _ts_serve_denied=0
    if command -v tailscale &>/dev/null
    then
        # Read the CLAIM from --json, never the text form: measured 2026-12-03, the
        # text output printed "No serve config" while --json showed a live handler.
        # Match ":" and the port as a literal substring — a quote inside a grep pattern
        # is read as a null field separator here (measured), and a trailing-boundary
        # regex re-posed the question the quote was already the bug in.
        # swallow-ok: tailscale serve unavailable yields empty JSON cleanly
        _serve_json=$(tailscale serve status --json 2>/dev/null)
        if [[ "$_serve_json" == *":$_port"* ]]
        then
            _ts_serve_active=1
            __tac_info "Tailscale Serve" "[CYCLING — port $_port proxy]" "$C_Dim"
            if ! _serve_err=$(sudo -n tailscale serve off 2>&1); then
                _ts_serve_denied=1
                __tac_info "Tailscale Serve" "[NOT CYCLED — no sudo credential: ${_serve_err%%$'\n'*}]" "$C_Error"
            fi
            # swallow-ok: stale gateway lock files may already be gone
            rm -f /tmp/openclaw-1000/gateway.*.lock 2>/dev/null
            sleep 1
        fi
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __so_clear_wslrelay — Proactively clear wslrelay port conflicts.
# WSL2's networking relay process (wslrelay.exe) can transiently hold ports
# from previous sessions. This function detects and kills wslrelay if it's
# blocking the gateway port, before other startup checks run.
# Returns 0 always (non-blocking — informational only).
# ---------------------------------------------------------------------------
function __so_clear_wslrelay() {
    local _port="$1"
    command -v powershell.exe &>/dev/null || return 0

    local _win_holder _win_proc_name _pid_only _ps_cmd
    _ps_cmd="\$c = Get-NetTCPConnection -LocalPort $_port -State Listen -ErrorAction SilentlyContinue"
    _ps_cmd+=" | Select-Object -First 1; "
    _ps_cmd+="if (\$c) { \$p = Get-Process -Id \$c.OwningProcess -ErrorAction SilentlyContinue; "
    _ps_cmd+="'{0}|{1}' -f \$p.ProcessName, \$c.OwningProcess }"
    # swallow-ok: PowerShell interop timeout/failure yields empty holder cleanly
    _win_holder=$(timeout 3 powershell.exe -NoProfile -NonInteractive -Command "$_ps_cmd" 2>/dev/null | tr -d '\r')

    [[ -z "$_win_holder" ]] && return 0

    _win_proc_name="${_win_holder%%|*}"
    _pid_only="${_win_holder##*|}"

    # Only act on wslrelay — let other conflicts be handled by __so_check_win_port
    if [[ "${_win_proc_name,,}" != "wslrelay" ]]
    then
        return 0
    fi

    __tac_info "Gateway" "[WSLRELAY HOLDING PORT $_port — clearing]" "$C_Warning"

    if command -v taskkill.exe &>/dev/null
    then
        # Wrapped like the probes either side of it: a Windows interop call can
        # hang indefinitely after sleep/hibernate.
        timeout 5 taskkill.exe /PID "$_pid_only" /F &>/dev/null
        sleep 1

        # Verify the port is now free
        local _still_held _ps_chk
        _ps_chk="Get-NetTCPConnection -LocalPort $_port -State Listen -ErrorAction SilentlyContinue"
        # swallow-ok: PowerShell probe failure treats check as non-blocking advisory
        _still_held=$(timeout 2 powershell.exe -NoProfile -NonInteractive -Command "$_ps_chk" 2>/dev/null | tr -d '\r')

        if [[ -z "$_still_held" ]]
        then
            __tac_info "Gateway" "[WSLRELAY CLEARED — port $_port free]" "$C_Success"
        else
            __tac_info "Gateway" "[WSLRELAY PERSISTENT — manual intervention may be needed]" "$C_Warning"
        fi
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __so_push_api_keys — Push API keys into systemd user environment.
# SECURITY: Validates key names before using indirect expansion to prevent
# command injection. Only allows uppercase letters, digits, and underscores.
# ---------------------------------------------------------------------------
function __so_push_api_keys() {
    if [[ -f "$TAC_CACHE_DIR/tac_win_api_keys" ]]; then
        # Validate file permissions (must be 600, owned by user)
        local _file_perms
        # swallow-ok: unreadable key cache falls back to unsafe 666 and skips loading keys
        _file_perms=$(stat -c '%a' "$TAC_CACHE_DIR/tac_win_api_keys" 2>/dev/null || echo "666")
        if [[ "$_file_perms" != "600" ]]
        then
            __tac_info "Security" "[SKIP api keys - unsafe permissions $_file_perms]" "$C_Warning"
            return 1
        fi
        # Runtime-generated cache file: it does not exist at lint time and cannot,
        # so shellcheck is told not to read it rather than the whole file being
        # exempted from SC1091.
        # shellcheck source=/dev/null
        # swallow-ok: source failure is reported immediately in the block below
        source "$TAC_CACHE_DIR/tac_win_api_keys" 2>/dev/null || {
            __tac_info "Security" "[SKIP api keys - source failed]" "$C_Warning"
            return 1
        }
    fi
    # 2026-09-13: push ONLY the vars the gateway actually resolves (env-backed
    # SecretRefs in openclaw.json + agent auth profiles). Pushing the whole
    # bridged set put ~45 secrets into the systemd user manager environment, so
    # every user unit (dbus, pipewire, the llama servers, ...) inherited them and
    # any same-user process could read them via /proc/<pid>/environ.
    local _resolved
    _resolved="$(__oc_gateway_resolved_env_names)"
    if [[ -z "$_resolved" ]]; then
        __tac_info "Security" "[WARN: gateway SecretRefs unresolved — pushing the full bridged set (manager env broader than intended)]" "$C_Warning"
        # swallow-ok: unreadable key cache file yields empty list cleanly
        _resolved="$(grep '^export ' "$TAC_CACHE_DIR/tac_win_api_keys" 2>/dev/null | sed -E 's/^export ([A-Z_][A-Z0-9_]*)=.*/\1/')"
    fi
    local _key
    while IFS= read -r _key
    do
        [[ -n "$_key" ]] || continue
        # SECURITY: Validate key name matches safe pattern before indirect expansion
        if [[ ! "$_key" =~ ^[A-Z_][A-Z0-9_]*$ ]]
        then
            __tac_info "Security" "[SKIP invalid key name: $_key]" "$C_Warning"
            continue
        fi
        # swallow-ok: systemd user manager may be absent in non-systemd test environments
        [[ -n "${!_key:-}" ]] && systemctl --user set-environment "${_key}=${!_key}" 2>/dev/null
    done <<< "$_resolved"
}

# ---------------------------------------------------------------------------
# __llm_lane_spec <unit> — @stdout "<model>|<role>|<port>" read from the unit's own
# Description, e.g. "llama.cpp server — CUDA tier, Qwen4-35B-A3B, chat (port 18091)".  The lane
# authors write that line by hand and it is the only place the served model is named in words,
# so the status view reads it rather than guessing from the unit name.  Fields are empty when
# it does not parse, and the caller then falls back to the name and the host conf's port.
function __llm_lane_spec() {
    local _unit="$1" _desc="" _model="" _role="" _port=""
    # swallow-ok: a unit with no readable Description falls back to its name and spec port
    _desc=$(systemctl --user show -p Description --value "$_unit" 2>/dev/null)
    if [[ "$_desc" == *", "*", "* ]]; then
        _model="${_desc#*, }"
        _model="${_model%%,*}"
        _role="${_desc##*, }"
        _role="${_role%% (*}"
        _port="${_desc##*port }"
        _port="${_port%%)*}"
    fi
    printf '%s|%s|%s\n' "$_model" "$_role" "$_port"
}

# __llm_lane_port <unit> — the port the host conf declares for this lane, or nothing.
function __llm_lane_port() {
    local _want="$1" _unit _port
    while IFS='|' read -r _unit _port
    do
        [[ -n "$_unit" ]] || continue
        if [[ "$_unit" == "$_want" ]]; then
            printf '%s\n' "$_port"
            return 0
        fi
    done <<< "${LLAMA_LANE_SPECS:-}"
    return 0
}

# __llm_lane_rows — one "<unit> <substate>" line per active fleet lane.
# Reporting only: `model stop` PROTECTS these lanes by design (the watchdog owns them), so a
# stop that names one server must say which lanes are still serving rather than imply all
# stopped.  Two fields on purpose: 09c's stop view reads them as a pair.
function __llm_lane_rows() {
    local _units _unit _state _in_table
    local -a _u_args=(--user list-units --type=service --state=active --no-legend --plain 'llama-*.service')
    # swallow-ok: an unreadable unit list is reported as no rows rather than failing the status row it decorates
    _units=$(systemctl "${_u_args[@]}" 2>/dev/null | awk '{print $1}')
    while IFS= read -r _unit
    do
        [[ -n "$_unit" ]] || continue
        # ONLY THE LANES THIS BOX SERVES (measured 2026-12-14).  The unit pattern above lists
        # every active llama-*.service, so a lane RETIRED from this box's table but still
        # enabled on the box kept appearing — :18085 did exactly that after the primary moved,
        # and read as a duplicate of the CUDA lane.  LLAMA_LANE_SPECS is the authority; a unit
        # outside it is not a lane of this box, whatever systemd thinks.
        if [[ -n "${LLAMA_LANE_SPECS:-}" ]]; then
            _in_table=0
            while IFS='|' read -r _t_unit _t_port; do
                [[ -n "$_t_unit" ]] || continue
                [[ "${_t_unit%.service}.service" == "$_unit" ]] && { _in_table=1; break; }
            done <<< "$LLAMA_LANE_SPECS"
            (( _in_table == 1 )) || continue
        fi
        # swallow-ok: an unreadable substate prints as unknown; the unit itself is still named
        _state=$(systemctl --user show -p SubState --value "$_unit" 2>/dev/null | tr -d ' \n')
        printf '%s %s\n' "$_unit" "${_state:-unknown}"
    done <<< "$_units"
}

# __llm_lane_device <unit> — the DEVICE a lane runs on, derived from its unit name.
#
# Wayne asked (2026-12-14): "update Llama lanes to say which gpu or cpu is used".  The name is
# the only reliable source — `llama-cuda-*` units bind the NVIDIA card, `llama-xe-*` units bind
# the Intel iGPU, and a `*-cpu-*` unit is host-only — so this maps the name rather than probing,
# and says so when a name carries no device rather than guessing one.
#
# The two lanes that read `Llama-3.2-3B chat` on 18081 and 18085 were indistinguishable in that
# line: one was the CUDA card and one the Intel Xe.  A device beside the port is what tells them
# apart, and what a reader needs before deciding which lane to retire.
function __llm_lane_device() {
    case "${1:-}" in
        *-cuda-*) printf 'CUDA' ;;
        *-xe-*)   printf 'Xe iGPU' ;;
        *-cpu-*)  printf 'CPU' ;;
        *)        printf '?' ;;
    esac
}

# __so_llm_lane_inventory — one readable line naming every resident lane and how many there are.
# Wayne asked (2026-12-14) to see the local LLMs "(eg chat, embedding, etc.) … if we have too
# many running at once", and then that the line read plainly ("qwen4 chat and qwen3 embedding").
# So: the model and role come from each unit's Description, the port from the Description or the
# host conf, and one summary carries the total — no per-unit rows to collate by eye, and no
# duplicate of the gateway's own lane.
function __so_llm_lane_inventory() {
    local _lane _state _spec _model _role _port _dev _total=0 _summary=""
    while read -r _lane _state
    do
        [[ -n "$_lane" ]] || continue
        _spec=$(__llm_lane_spec "$_lane")
        _model="${_spec%%|*}"
        _role="${_spec#*|}"
        _role="${_role%%|*}"
        _port="${_spec##*|}"
        [[ -n "$_model" ]] || _model="${_lane%.service}"
        [[ -n "$_role" ]] || _role="lane"
        [[ -n "$_port" ]] || _port=$(__llm_lane_port "$_lane")
        # The device sits BESIDE the port, not in place of it: a lane's identity is
        # model + role + device + port, and two of those were the same on 18081/18085.
        _dev=$(__llm_lane_device "$_lane")
        _total=$(( _total + 1 ))
        if [[ -n "$_port" ]]; then
            _summary+="${_summary:+, }${_model} ${_role} [${_dev}] (:${_port})"
        else
            _summary+="${_summary:+, }${_model} ${_role} [${_dev}]"
        fi
    done < <(__llm_lane_rows)

    if (( _total == 0 )); then
        __tac_info "Llama lanes" "[none running]" "$C_Dim"
        return 0
    fi
    __tac_info "Llama lanes" "[$_total running — $_summary]" "$C_Dim"
}

# __so_ensure_llm_running — Ensure local LLM is running.
# Starts default model if needed, shows spinner during startup.
# Returns 0 if LLM is running and healthy, 1 on failure.
# ---------------------------------------------------------------------------
function __so_ensure_llm_running() {
    # Production LLM runs as systemd llama-xe-minicpm5-1b-chat.service on LLM_SERVICE_PORT
    # (the port the gateway's llama-cpp provider is wired to). If it is
    # healthy, treat as running — avoids loading a duplicate model on LLM_PORT
    # that nothing consumes. The port probe is authoritative: in environments
    # where systemctl --user cannot see the unit (nested/agent shells, IDE
    # companions such as the VSCode qwen-cli), a live LISTEN socket on
    # LLM_SERVICE_PORT still means the production server is up and must NOT be
    # stopped by the fallback start path below.
    # No literal fallback (2026-12-16, AGENTS.md §1): the production lane's port belongs to the
    # box profile, so an unresolved profile probes nothing rather than the other box's lane.
    if [[ -n "${LLM_SERVICE_PORT:-}" ]] && __test_port "$LLM_SERVICE_PORT"
    then
        if [[ -n "${TAC_HOST_PRIMARY_LANE:-}" ]]; then
            # swallow-ok: inactive or absent unit falls back to generic serving banner
            if systemctl --user is-active --quiet "$TAC_HOST_PRIMARY_LANE" 2>/dev/null; then
                __tac_info "Local LLM" "[RUNNING on PORT $LLM_SERVICE_PORT — $TAC_HOST_PRIMARY_LANE]" "$C_Success"
            else
                __tac_info "Local LLM" "[RUNNING on PORT $LLM_SERVICE_PORT — production server detected]" "$C_Success"
            fi
        else
            __tac_info "Local LLM" "[RUNNING on PORT $LLM_SERVICE_PORT — production server detected]" "$C_Success"
        fi
        # One row per lane: the single row above names only the lane that owns the
        # gateway's port, which read as "the local LLM" while four other lanes ran.
        __so_llm_lane_inventory
        return 0
    fi

    # Production port is down. If the systemd unit exists, start the service —
    # it is the single source of truth for the model the gateway consumes.
    # This replaces the legacy pkill-and-serve-on-LLM_PORT path, which loaded
    # a duplicate model and killed every llama-server (including this very
    # service), driving the repeated restart cycles that made 'so' slow.
    # TAC_SKIP_SERVICE_LLM=1 (CI/unit tests) bypasses systemd management so
    # the legacy registry-based fallback below stays unit-testable.  The lane's UNIT
    # NAME is a host fact (TAC_HOST_PRIMARY_LANE): a box that declares none skips
    # straight to the fallback instead of asking systemd about a stranger's lane.
    if [[ -n "${TAC_HOST_PRIMARY_LANE:-}" && -z "${TAC_SKIP_SERVICE_LLM:-}" ]] \
        && systemctl --user list-unit-files "$TAC_HOST_PRIMARY_LANE" >/dev/null 2>&1
    then
        # Stop any legacy profile-managed instance and stale keepers so VRAM
        # is free for the service (the service itself is down here, so this
        # cannot kill it).  A failure here does not abort the start, but it is
        # reported rather than swallowed: it means the old instance may still
        # be holding the VRAM the service is about to ask for.
        if ! __model_stop >/dev/null 2>&1
        then
            __tac_info "Local LLM" "[legacy instance stop failed — it may still hold the VRAM]" "$C_Warning"
        fi
        # swallow-ok: service start failure falls through cleanly to port LLM_PORT fallback below
        if systemctl --user start "$TAC_HOST_PRIMARY_LANE" 2>/dev/null
        then
            local _so_svc_wait=0
            while (( _so_svc_wait < 180 ))
            do
                if __test_port "$LLM_SERVICE_PORT" \
                    && curl -sf --max-time 2 "http://127.0.0.1:$LLM_SERVICE_PORT/health" >/dev/null 2>&1
                then
                    __tac_info "Local LLM" "[ONLINE on PORT $LLM_SERVICE_PORT — $TAC_HOST_PRIMARY_LANE] (${_so_svc_wait}s)" "$C_Success"
                    return 0
                fi
                sleep 1
                _so_svc_wait=$(( _so_svc_wait + 1 ))
            done
            __tac_info "Local LLM" "[SERVICE START TIMEOUT — check: journalctl --user -u $TAC_HOST_PRIMARY_LANE]" "$C_Error"
            return 1
        fi
        __tac_info "Local LLM" "[SERVICE START FAILED — falling back to port $LLM_PORT]" "$C_Warning"
    fi

    if __llm_server_running && __test_port "$LLM_PORT"
    then
        # LLM already running — show which model
        local _so_active_file=""
        [[ -f "$ACTIVE_LLM_FILE" ]] && _so_active_file=$(< "$ACTIVE_LLM_FILE")
        local _so_entry=""
        if [[ -n "$_so_active_file" ]]; then
            # swallow-ok: active-entry lookup failure is logged immediately below
            if ! _so_entry=$(__llm_active_entry 2>/dev/null); then
                _so_entry=""
                __tac_info "Local LLM" "[registry lookup failed for ${_so_active_file} — model name not shown]" "$C_Dim"
            fi
        fi
        if [[ -n "$_so_active_file" && -n "$_so_entry" ]]
        then
            local _so_mname _so_active_num
            IFS='|' read -r _so_active_num _so_mname _ <<< "$_so_entry"
            __tac_info "Local LLM" "[RUNNING on PORT $LLM_PORT] #${_so_active_num} ${_so_mname}" "$C_Success"
        else
            __tac_info "Local LLM" "[RUNNING on PORT $LLM_PORT]" "$C_Success"
        fi
        return 0
    fi

    # LLM not running — resolve default and start it
    local _so_def_file=""
    # swallow-ok: default-model lookup failure is reported and falls back to registry below
    if ! _so_def_file=$(__llm_default_file 2>/dev/null)
    then
        _so_def_file=""
        __tac_info "Local LLM" "[default-model lookup failed — falling back to the first registry row]" "$C_Dim"
    fi

    # If no default is set, auto-select the first model from the registry
    if [[ -z "$_so_def_file" && -f "$LLM_REGISTRY" ]]
    then
        # swallow-ok: unreadable registry file leaves _so_def_file empty and triggers clear error below
        _so_def_file=$(awk -F'|' 'NR>1 && $1 ~ /^[0-9]+$/ && $3!="" {print $3; exit}' "$LLM_REGISTRY" 2>/dev/null)
    fi

    if [[ -z "$_so_def_file" ]]
    then
        __tac_info "Error" \
            "[Local LLM offline and no models available. Run 'model scan' to discover models.]" \
            "$C_Error"
        return 1
    fi

    # Look up human-readable model name and model number from registry
    local _so_model_num=""
    local _so_model_name
    local _so_def_entry=""
    # swallow-ok: entry lookup failure is logged and falls back to first row below
    if ! _so_def_entry=$(__llm_registry_entry_by_file "$_so_def_file" 2>/dev/null)
    then
        _so_def_entry=""
        __tac_info "Local LLM" "[registry entry lookup failed for ${_so_def_file} — falling back to the first row]" "$C_Dim"
    fi
    if [[ -n "$_so_def_entry" ]]
    then
        IFS='|' read -r _so_model_num _so_model_name _ <<< "$_so_def_entry"
    fi

    # Fallback for no-default setups: pick the first valid registry row.
    if [[ -z "$_so_model_num" && -f "$LLM_REGISTRY" ]]
    then
        local _so_first_entry=""
        # swallow-ok: unreadable registry leaves _so_model_num empty for clear error below
        _so_first_entry=$(awk -F'|' 'NR>1 && $1 ~ /^[0-9]+$/ {print; exit}' "$LLM_REGISTRY" 2>/dev/null)
        if [[ -n "$_so_first_entry" ]]
        then
            IFS='|' read -r _so_model_num _so_model_name _so_def_file _ <<< "$_so_first_entry"
        fi
    fi

    : "${_so_model_name:=$_so_def_file}"

    if [[ -z "$_so_model_num" || ! "$_so_model_num" =~ ^[0-9]+$ ]]
    then
        __tac_info "Local LLM" "[FAILED TO RESOLVE MODEL NUMBER - run 'model scan' then 'model default <N>']" "$C_Error"
        return 1
    fi

    # Enable GPU persistence mode before starting the model.  Best-effort: a
    # failure costs load time, not correctness, but it is reported.
    # swallow-ok: persistence-mode hint failure is reported immediately below
    if ! wake 2>/dev/null
    then
        __tac_info "Local LLM" "[GPU persistence mode not set — starting anyway]" "$C_Dim"
    fi

    # Start resolved model number in non-interactive mode.
    # Running serve in the foreground avoids shell job-control noise ([N] PID).
    local _so_start_ts _so_elapsed
    _so_start_ts=$(date +%s)
    if ! TAC_NONINTERACTIVE=1 serve "$_so_model_num" >/dev/null 2>&1
    then
        __tac_info "Local LLM" "[FAILED TO START — check: tail $LLM_LOG_FILE]" "$C_Error"
        return 1
    fi

    _so_elapsed=$(( $(date +%s) - _so_start_ts ))
    __tac_info "Local LLM" "[ONLINE on PORT $LLM_PORT] ${_so_model_name} (${_so_elapsed}s)" "$C_Success"

    # Live VRAM after model load
    local _so_vram
    # swallow-ok: optional VRAM summary is omitted cleanly if nvidia-smi is unavailable
    _so_vram=$(nvidia-smi --query-gpu=memory.used,memory.total --format=csv,noheader,nounits 2>/dev/null | head -1 | tr -d ' ')
    if [[ -n "$_so_vram" ]]; then
        local _so_vused _so_vtotal
        IFS=',' read -r _so_vused _so_vtotal <<< "$_so_vram"
        __tac_info "LLM VRAM" "${_so_vused} MiB / ${_so_vtotal} MiB" "$C_Text"
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __so_report_refusal — name OpenClaw's state-DB guard instead of a bare failure.
#
# Measured 2026-10-18 (20:52-22:13 BST): a WSL shutdown cut the gateway's drain, which
# left openclaw.sqlite sealed in "offline maintenance", and seven starts were refused
# over 31 minutes.  `so` spent its full 300 s budget and then printed FAILED with no
# cause.  The refusal is not a fault to fix and not a start to retry by hand: systemd
# is already retrying, and a second start stacked on a boot is what writes the marker.
# ---------------------------------------------------------------------------
function __so_report_refusal() {
    __tac_info "Gateway" "[REFUSED — state DB held in offline maintenance]" "$C_Warning"
    printf '%s\n' "  ${C_Dim}OpenClaw's own guard owns openclaw.sqlite;" \
        "systemd retries by itself.${C_Reset}"
    printf '%s\n' "  ${C_Dim}Do not re-run 'so' now — that stacks a start on the retry.${C_Reset}"
}

# ---------------------------------------------------------------------------
# __so_start_stall — the five-secondly checks inside a start wait.
# Returns 0 to keep waiting, 1 when the wait must end (the caller returns 1).
#
# A function rather than an inline block because the checks together ran past the
# §18.3 10.4 bound (a function over 100 lines).  Behaviour is identical: the same
# rows in the same order, and the caller's return follows this one's.
# ---------------------------------------------------------------------------
function __so_start_stall() {
    local _svc="$1" _since="$2" _restarts_before="$3"
    local _restarts_now _sub_state

    # The unit refuses after the CLI has returned, so watch THIS attempt's own window
    # rather than the classifier's 15 minutes: a marker from an earlier boot must never
    # decide a healthy start.
    if journalctl --user -u "$_svc" --since "@${_since}" --no-pager --output=cat \
        | grep -qF 'is undergoing offline maintenance'
    then
        printf '\r%s\n' "$(printf '%*s' 40 '')"
        __so_report_refusal
        return 1
    fi

    # swallow-ok: unavailable NRestarts counter falls back to 0 cleanly
    _restarts_now=$(systemctl --user show -p NRestarts --value "$_svc" 2>/dev/null || echo 0)
    # swallow-ok: unavailable SubState reads empty cleanly
    _sub_state=$(systemctl --user show -p SubState --value "$_svc" 2>/dev/null)

    if (( _restarts_now > _restarts_before + 1 ))
    then
        printf '\r%s\n' "$(printf '%*s' 40 '')"
        __tac_info "Gateway" "[CRASH LOOP]" "$C_Error"
        __so_show_errors "$_svc"
        __so_check_win_port "$OC_PORT"
        printf '%s\n' "  ${C_Dim}Run 'xo' then 'so' to retry.${C_Reset}"
        return 1
    fi
    if [[ "$_sub_state" == "failed" ]]
    then
        printf '\r%s\n' "$(printf '%*s' 40 '')"
        __tac_info "Gateway" "[FAILED]" "$C_Error"
        __so_show_errors "$_svc"
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __so_start_gateway — Start gateway and wait for ready state.
# Returns 0 if gateway is ready, 1 on failure.
# ---------------------------------------------------------------------------
function __so_start_gateway() {
    local _svc="$1" _start_out="" _since
    _since=$(date +%s)
    # The guard names the state DB only in the CLI's own refusal text, and this call
    # used to discard it (`>/dev/null 2>&1`) — then wait out the whole budget.
    if ! _start_out=$(openclaw gateway start 2>&1)
    then
        if [[ "$_start_out" == *"is undergoing offline maintenance"* ]]
        then
            __so_report_refusal
            return 1
        fi
    fi

    # 2026-09-15 (Hal): 20s was far too short. Measured cold start on this host is
    # 3.5-4 min (12:03:42 unit start -> 12:06:16 config load -> 12:07:52 ready),
    # so 'so' always printed a false '[STARTING - finalizing]' and users retried
    # a healthy-but-slow gateway. Budget now covers a real cold start.
    local ready=0 elapsed=0 max_wait=300
    local _restarts_before _spin_chars='⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏'
    # swallow-ok: unavailable initial NRestarts defaults to 0 cleanly
    _restarts_before=$(systemctl --user show -p NRestarts --value "$_svc" 2>/dev/null || echo 0)

    while (( elapsed < max_wait ))
    do
        if __test_port "$OC_PORT"
        then
            ready=1
            break
        fi

        printf '\r%s' "  ${C_Dim}${_spin_chars:elapsed%10:1} Starting gateway (${elapsed}s)${C_Reset}  "

        if (( elapsed > 0 && elapsed % 5 == 0 ))
        then
            if ! __so_start_stall "$_svc" "$_since" "$_restarts_before"
            then
                return 1
            fi
        fi

        sleep 1
        elapsed=$(( elapsed + 1 ))

        # Only shorten the budget if the unit has genuinely gone away; a healthy
        # gateway that is merely slow to bind must keep the full budget.
        if (( elapsed == 15 && !ready )); then
            # swallow-ok: inactive unit shortens wait budget from 300s to 30s
            if ! systemctl --user is-active --quiet "$_svc" 2>/dev/null; then
                max_wait=30
            fi
        fi
    done
    printf '\r%s\r' "$(printf '%*s' 40 '')"

    # Report result
    if (( ready ))
    then
        __tac_info "Gateway" "[ONLINE] (port $OC_PORT, ${elapsed}s)" "$C_Success"
        return 0
    fi
    # swallow-ok: inactive or unreadable unit falls directly to FAILED diagnostics below
    if systemctl --user is-active --quiet "$_svc" 2>/dev/null
    then
        # Final grace check to avoid false negatives on slow bind/port probe races.
        local _grace_s=0 _grace_max=45
        while (( _grace_s < _grace_max ))
        do
            if __test_port "$OC_PORT"
            then
                __tac_info "Gateway" "[ONLINE] (port $OC_PORT, $((elapsed + _grace_s))s)" "$C_Success"
                return 0
            fi
            # swallow-ok: journal unavailable leaves grace poll waiting for port or timeout
            if journalctl --user -u "$_svc" --no-pager -n 30 --output=cat 2>/dev/null | grep -q 'ready ('
            then
                __tac_info "Gateway" "[ONLINE — READY SIGNAL]" "$C_Success"
                printf '%s\n' "  ${C_Dim}Service reported ready; port probe lagged briefly.${C_Reset}"
                return 0
            fi
            sleep 1
            _grace_s=$(( _grace_s + 1 ))
        done

        __tac_info "Gateway" "[STARTING — finalizing]" "$C_Warning"
        printf '%s\n' "  ${C_Dim}Service active after $((elapsed + _grace_max))s; startup still settling.${C_Reset}"
        printf '%s\n' "  ${C_Dim}Run 'le' for logs if this does not clear in a few seconds.${C_Reset}"
        return 0
    else
        __tac_info "Gateway" "[FAILED]" "$C_Error"
        __so_show_errors "$_svc"
        printf '%s\n' "  ${C_Dim}Run 'xo' then 'so' to retry, or 'le' for logs.${C_Reset}"
        return 1
    fi
}

# ---------------------------------------------------------------------------
# __so_ensure_shell_env — Ensure env.shellEnv.enabled=true in the OpenClaw config.
# Auth-profile SecretRefs are resolved in worker processes that do NOT inherit
# the gateway's environment; the shellEnv fallback is what lets them resolve
# env-backed refs. It is lost on reinstall, which silently breaks model auth
# with SECRETS_OWNER_UNAVAILABLE ("secret reference was not found"), so
# re-assert it on gateway start. Cheap: reads the config with jq and only
# invokes the CLI when it is not already enabled.
# ---------------------------------------------------------------------------
function __so_ensure_shell_env() {
    local _cfg="$OC_ROOT/openclaw.json"
    [[ -f "$_cfg" ]] || return 0
    if command -v jq >/dev/null 2>&1; then
        # swallow-ok: missing or malformed config falls through to openclaw config set
        if [[ "$(jq -r '.env.shellEnv.enabled // false' "$_cfg" 2>/dev/null)" == "true" ]]; then
            return 0
        fi
    fi
    if openclaw config set env.shellEnv.enabled true >/dev/null 2>&1; then
        __tac_info "Gateway" "[enabled env.shellEnv fallback (worker secret resolution)]" "$C_Success"
    else
        __tac_info "Gateway" "[could not enable env.shellEnv — env-backed secret refs may fail]" "$C_Warning"
    fi
}

# ---------------------------------------------------------------------------
# __so_gateway_phase — Classify a bound-but-not-serving gateway from its log.
# Prints one of: draining | starting | running | unknown
#
# Why this exists (2026-09-22): a graceful drain keeps the listening socket and
# answers every request 503 'Gateway websocket admission closed'.  A failed
# health probe therefore looked identical to a wedged gateway, so 'so' told the
# operator to run 'openclaw gateway restart' — while a restart was already in
# flight.  Measured that day: three restarts inside 8 minutes turned one restart
# into a 15.5-minute outage (17:35:53 -> 17:51:20), and each was issued because
# 'so' had reported UNHEALTHY.  The reporting is not what is wrong — a drain
# really is an outage — the ACTION is: a restart re-enters the same window.
#
# Discriminators are the gateway's own lifecycle lines, matched most-recent
# first, so a 'ready' from an earlier boot cannot mask a drain that started
# after it.  Verified against 3 days of real journal output:
#   draining — 'received SIGTERM; …', 'draining active work before …',
#              'still draining active work before …', 'active-work drain …',
#              'shutdown deadline reached …', 'shutdown budget at shutdown: …'
#              ('draining active work' already matches the 'still draining
#              active work before …' continuation, so ONE pattern covers both;
#              listing the longer phrase as well made the shorter one shadow it,
#              which shellcheck reports as SC2221/SC2222)
#   starting — 'loading configuration…' through 'starting channels and sidecars…'
#   running  — 'http server listening …', and the bare 'ready' line
#   degraded — a '[diagnostic] liveness warning' logged while the gateway is
#              PROVEN to be serving: either its newest lifecycle line is
#              'ready'/'http server listening', or its log carries a completed
#              client request ('[ws] … res').  Its event loop is behind
#              (reasons=…, degradedFor=…).  The probe cannot report this as
#              anything but "unhealthy" — measured 2026-09-30, the gateway's own
#              health RPC completed at 32764ms, so the gateway was answering and
#              slow, and the row told the operator to restart a working gateway
#              over CPU contention.
# ---------------------------------------------------------------------------
function __so_gateway_phase() {
    local _svc="$1" _line="" _phase="unknown" _degraded="" _serving=0
    # A 15-minute window covers the worst case this exists to distinguish: the
    # full 315s drain plus a 2-4 min cold start.  The scan runs BEFORE the health
    # probe: it costs ~65 ms against the probe's 14+ s, and it is the only signal
    # that can name a drain, a cold start or a degraded-but-serving gateway — the
    # probe answers all three with the same "did the handshake complete".
    local _pat='\[gateway\] (received SIGTERM|draining active work|active-work drain'
    _pat+='|shutdown deadline reached|shutdown budget at|loading configuration'
    _pat+='|resolving authentication|starting\.\.\.|spawn broker ready|starting HTTP server'
    _pat+='|starting channels and sidecars|http server listening|ready$)'
    _pat+='|\[diagnostic\] liveness warning|\[ws\] . res'
    while IFS= read -r _line
    do
        case "$_line" in
            *"received SIGTERM"*|*"draining active work"*|*"active-work drain"*|*"shutdown deadline reached"*|*"shutdown budget at shutdown"*)
                _phase="draining"; _degraded=""; _serving=0 ;;
            *"loading configuration"*|*"resolving authentication"*|*"starting..."*|*"shutdown budget at startup"*|*"spawn broker ready"*|*"starting HTTP server"*|*"starting channels and sidecars"*)
                _phase="starting"; _degraded=""; _serving=0 ;;
            *"http server listening"*|*"[gateway] ready"*)
                _phase="running"; _degraded=""; _serving=1 ;;
            *" res "*)
                # '[ws] ⇄ res ✓ <method> <ms>' — a COMPLETED client request, matched on
                # its ASCII shape ('[ws] . res').  It is the only in-log proof that the
                # protocol layer ANSWERS, and it is load-bearing twice: it keeps the
                # degraded verdict working on a gateway that booted more than a window
                # ago (its 'ready' line is long gone), and it keeps that verdict OFF a
                # wedged gateway, where nothing completes.
                _serving=1 ;;
            *"[diagnostic] liveness warning"*)
                # Only meaningful while the gateway is SERVING: a warning logged during
                # a cold start is that start being slow, not a serving gateway degraded.
                [[ "$_serving" == "1" ]] && _degraded="$_line" ;;
        esac
    # swallow-ok: unavailable journal yields 'unknown' phase cleanly
    done < <(journalctl --user -u "$_svc" --since '-15 min' --no-pager --output=cat 2>/dev/null | grep -E "$_pat")

    # A drain or a cold start OUTRANKS a concurrent warning.  A draining gateway still
    # COMPLETES the requests admitted before the SIGTERM (so a '[ws] … res' line
    # restores "serving"), and a loaded box keeps emitting liveness warnings while it
    # drains — measured shape, so the newest warning can post-date the SIGTERM.
    # Without this guard that drain is reported as CPU-DEGRADED: advice that happens to
    # be right for the state, under the wrong cause, in the one state this classifier
    # exists to name.
    if [[ -n "$_degraded" && "$_phase" != "draining" && "$_phase" != "starting" ]]
    then
        printf 'degraded\n'
        return 0
    fi
    printf '%s\n' "$_phase"
}

# ---------------------------------------------------------------------------
# __so_gateway_bound_age — seconds since the gateway's HTTP listener bound.
#
# Prints the age in whole seconds of the NEWEST "[gateway] http server listening"
# line inside the classifier's window, or nothing when there is no such line (a
# pre-bind start, or a journal that has aged it out).  This is what lets the health
# checker tell a listener that has JUST bound from one bound and dark for minutes:
# measured 2026-10-07 on a boot (unit start 05:48:08 BST) the listener bound at
# 05:51:40 — 212 s in — and the first /health 200 came at 05:57:10, 542 s in: a
# 330 s post-bind dark interval, where an ordinary start serves as it binds.
#
# `--output=short-unix` is what makes the timestamp readable: its first field is
# the journald receipt time as `<epoch>.<micros>`.  The classifier's own
# --output=cat scan cannot supply this, which is why the two reads are separate.
#
# The pipeline carries NO stderr redirect, deliberately.  A `journalctl` that fails
# here has a defined outcome — no bind line, therefore no post-bind evidence — and
# the checker then falls back to its elapsed bound; a read that fails says so on the
# caller's stderr instead of being silenced, which is the class of silence the swallow
# gate exists to keep visible.  The pipeline's status is `cut`'s (0), so a failing
# read also cannot abort a caller running under `set -e`.
# ---------------------------------------------------------------------------
function __so_gateway_bound_age() {
    local _svc="$1" _stamp="" _secs=""
    _stamp=$(journalctl --user -u "$_svc" --since '-15 min' --no-pager --output=short-unix \
        | grep -F '[gateway] http server listening' | tail -n 1 | cut -d' ' -f1)
    [[ -n "$_stamp" ]] || return 0
    _secs="${_stamp%%.*}"
    [[ "$_secs" =~ ^[0-9]+$ ]] || return 0
    printf '%s\n' "$(( $(date +%s) - _secs ))"
}

# ---------------------------------------------------------------------------
# __so_degraded_row — print the CPU-DEGRADED row from ONE warning line.
#
# Returns 0 when it printed a row and 1 when the recency window holds no warning, so the
# caller falls through to the health probe.  SO_DEGRADED_MIN is a LOOKBACK, not a
# tolerance: widening it makes this row fire MORE often, not less.
#
# The row ATTRIBUTES instead of instructing.  The warning carries its own work=[…] list
# and, measured 2026-10-25, those entries were the fleet's own turns (three agents
# streaming at once) — so the old "find the consumer" sent the operator hunting for a
# process the gateway had already named, with `ps -eo pcpu`, a LIFETIME average that
# sorts the `ps` invocation itself to the top (1300 % measured here).  When the line
# names no turns the row says that instead of guessing, and points at a live rate.
#
# Its age, its numbers and its turns all come from that ONE line: a second read could
# answer about a different one.
# ---------------------------------------------------------------------------
function __so_degraded_row() {
    local _svc="$1" _win="${SO_DEGRADED_MIN:-3}" _warn="" _deg="" _turns="" _counts="" _epoch="" _when=""
    # swallow-ok: an unreadable journal is not evidence of health — an empty read falls through to the probe below, which answers the serving question itself
    _warn=$(journalctl --user -u "$_svc" --since "-${_win} min" --no-pager --output=short-unix 2>/dev/null \
        | grep '\[diagnostic\] liveness warning' | tail -n 1)
    _deg=$(printf '%s\n' "$_warn" \
        | grep -oE 'reasons=[a-z_,]+|degradedFor=[0-9]+s|eventLoopDelayP99Ms=[0-9.]+|cpuCoreRatio=[0-9.]+' \
        | tr '\n' ' ')
    _deg="${_deg% }"
    [[ -n "$_deg" ]] || return 1
    # The header trio is matched as a unit: work entries carry their own 'q=' and 'age=',
    # so a bare 'active=' would also hit 'work=[active=agent:…'.
    _counts=$(printf '%s\n' "$_warn" | grep -oE 'active=[0-9]+ waiting=[0-9]+ queued=[0-9]+' | head -n 1)
    _turns=$(printf '%s\n' "$_warn" | grep -oE 'agent:[^()]+\([^)]*\)' \
        | sed -E 's/^agent:([^:]+):[^(]+\([a-z]+\/([^,]+),[^)]*age=([0-9]+s)[^)]*\)/\1 \2 \3/' \
        | awk 'NR<=3{s=s (s?", ":"") $0; next} {n++}
               END{printf "%s%s", s, (n?" +" n " more":"")}')
    _epoch="${_warn%% *}"
    _epoch="${_epoch%%.*}"
    if [[ "$_epoch" =~ ^[0-9]+$ ]]
    then
        _when=", $(( ($(date +%s) - _epoch) / 60 ))m ago,"
    fi
    __tac_info "Gateway" "[RUNNING but CPU-DEGRADED — do NOT restart]" "$C_Warning"
    if [[ -n "$_turns" ]]
    then
        printf '%s\n' "  ${C_Dim}Its last warning${_when} named ${_counts:-no turn counts}:${C_Reset}"
        printf '%s\n' "  ${C_Dim}its own turns, not a foreign consumer. Node's event loop${C_Reset}"
        printf '%s\n' "  ${C_Dim}is single-threaded, so those turns ARE the delay:${C_Reset}"
        printf '%s\n' "  ${C_Dim}  ${_turns}${C_Reset}"
        printf '%s\n' "  ${C_Dim}${_deg}${C_Reset}"
        printf '%s\n' "  ${C_Dim}It clears once they finish and the warning ages out of${C_Reset}"
        printf '%s\n' "  ${C_Dim}the ${_win} min lookback — no restart, nothing to kill.${C_Reset}"
    else
        printf '%s\n' "  ${C_Dim}Its last warning${_when} reports a behind-schedule event loop${C_Reset}"
        printf '%s\n' "  ${C_Dim}but names no turns in flight, so the delay comes from${C_Reset}"
        printf '%s\n' "  ${C_Dim}outside the gateway.${C_Reset}"
        printf '%s\n' "  ${C_Dim}${_deg}${C_Reset}"
        printf '%s\n' "  ${C_Dim}Read a LIVE rate: the second sample of 'top -b -n2 -d1'.${C_Reset}"
        printf '%s\n' "  ${C_Dim}'ps -eo pcpu' is a lifetime average and sorts itself top.${C_Reset}"
        printf '%s\n' "  ${C_Dim}This row clears when the ${_win} min lookback passes.${C_Reset}"
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __so_health_gate — is the bound gateway actually SERVING?  0 yes, 1 no.
#
# Extracted from so() so these rules live in one place and so() keeps its size.  A
# bound port is not a serving gateway (a gateway bound but unhealthy printed
# all-green and exited 0), and the CLI's own latency is the budget's problem, not
# the gateway's — measured 2026-09-30 against a HEALTHY gateway: `openclaw gateway
# health` 3.0-4.6 s, `openclaw gateway status` 15.2 s.  The old `timeout 5` therefore
# expired on a working gateway, and `so` then named `openclaw gateway restart` — the
# action that re-enters the drain window (2026-09-22: three restarts inside 8 minutes
# became a 15.5-minute outage).  SO_HEALTH_TIMEOUT is the hard net around the whole
# probe (20 s).  The CLI additionally gets --timeout, because it retries 3 times and
# its own default (10000 ms) therefore costs 34.6 s measured — past the net, so a
# silent gateway was killed at 20 s with rc 124: `so` paid the whole budget and
# reported NO verdict.  A per-attempt 3 s lets all three attempts finish inside the
# net (measured 14.5 s; 12.5 s at 1 s), so the same wait yields a real answer.
#
# The order is the other half.  The gateway's own journal costs ~65 ms and names the
# three states a probe cannot — drain, cold start, degraded-but-serving — so it is
# read FIRST.  Only 'running' (the log claims to serve) or 'unknown' (the log says
# nothing) still needs the handshake, and only those two pay the probe's seconds.
#
# The probe KEEPS its full strength.  A cheaper proof of health was offered — treat a
# client request that completed within the last N seconds as "serving" — and the owner
# declined it (Wayne, 2026-09-30), because it can report a gateway healthy moments after
# it wedged.  Its cost when it does run (seconds against a loaded gateway) is the
# accepted price of a verdict that can be trusted, not a defect to be tuned away.
#
# `timeout` exits 124 when IT killed the probe: that says "too slow to answer", which
# is NOT "unhealthy" — and the two used to be reported identically, restart included.
# ---------------------------------------------------------------------------
function __so_health_gate() {
    local _svc="$1"
    local _probe_timeout="${SO_HEALTH_TIMEOUT:-20}" _rpc_ms="${SO_HEALTH_RPC_MS:-3000}" _rc=0
    local _phase
    _phase=$(__so_gateway_phase "$_svc")

    if [[ "$_phase" == "draining" ]]
    then
        __tac_info "Gateway" "[RESTARTING — drain in progress, do NOT restart]" "$C_Warning"
        printf '%s\n' "  ${C_Dim}The gateway holds the port while draining in-flight work and${C_Reset}"
        printf '%s\n' "  ${C_Dim}answers every request 503 until it goes. Budget is 315s,${C_Reset}"
        printf '%s\n' "  ${C_Dim}then a 2-4 min cold start. Restarting again re-enters the${C_Reset}"
        printf '%s\n' "  ${C_Dim}same window — watch it with 'le' instead.${C_Reset}"
        return 1
    fi
    if [[ "$_phase" == "starting" ]]
    then
        __tac_info "Gateway" "[STARTING — port bound, not serving yet]" "$C_Warning"
        printf '%s\n' "  ${C_Dim}Cold start is 2-4 min (per-agent SQLite validation runs${C_Reset}"
        printf '%s\n' "  ${C_Dim}before the HTTP server serves). Wait — do not restart.${C_Reset}"
        return 1
    fi
    if [[ "$_phase" == "degraded" ]]
    then
        # exit 1 here is DELIBERATE and owner-ratified (Wayne, 2026-09-30): every
        # non-green row of this command returns 1, so `so && …` does not proceed on a
        # degraded gateway.  Exiting 0 was offered — the gateway IS up — and declined.
        if __so_degraded_row "$_svc"
        then
            return 1
        fi
    fi

    # A bound port is NOT a managed gateway.  Measured 2026-10-14: a Gateway started as
    # `openclaw gateway run` binds 18789 from a console and leaves
    # openclaw-gateway.service inactive, while the probe below still answers — `so`
    # printed "[RUNNING on PORT 18789]" and returned 0.  The UNIT's state is what the
    # guard's recovery path and the next update window depend on, so assert it here
    # rather than trusting the port.  draining/starting/degraded returned above, so a
    # restart in progress is never reported as a foreign gateway.
    local _unit_state=""
    # swallow-ok: a unit that cannot be queried is not "active", which is the answer this check wants; a real query failure still leaves the health probe below to fail the claim
    _unit_state=$(systemctl --user is-active "$_svc" 2>/dev/null)
    if [[ "$_unit_state" != "active" ]]
    then
        __tac_info "Gateway" "[UP but NOT the managed service — run: systemctl --user start $_svc]" "$C_Warning"
        printf '%s\n' "  ${C_Dim}The port is bound by a process outside ${_svc} (unit reads${C_Reset}"
        printf '%s\n' "  ${C_Dim}'${_unit_state}'), so the guard cannot recover it and the next${C_Reset}"
        printf '%s\n' "  ${C_Dim}update window will not treat it as the managed Gateway.${C_Reset}"
        return 1
    fi

    # The guard timer is a SEPARATE supervisor — its tick re-applies the patched-bundle
    # tools, so a stopped timer is reported even while the Gateway serves.  Reported,
    # not fatal: a maintenance window stops it on purpose.
    # swallow-ok: a guard timer that cannot be queried is not assumed active, which is the answer this report wants; the unit check above and the probe below still have to pass for the green row
    if [[ "$(systemctl --user is-active openclaw-gateway-guard.timer 2>/dev/null)" != "active" ]]
    then
        __tac_info "Gateway guard" "[TIMER STOPPED — the self-heal tick will not run]" "$C_Warning"
    fi

    # 'running' or 'unknown': the log claims to serve, or says nothing, so only the
    # handshake answers it.  A drain or a cold start never reaches here — which is
    # what keeps the restart advice off the two states that a restart would deepen.
    timeout "$_probe_timeout" openclaw gateway health --timeout "$_rpc_ms" >/dev/null 2>&1 || _rc=$?
    (( _rc == 0 )) && return 0

    if (( _rc == 124 ))
    then
        __tac_info "Gateway" "[HEALTH PROBE TIMED OUT after ${_probe_timeout}s]" "$C_Warning"
        printf '%s\n' "  ${C_Dim}That is NOT a health verdict — the probe did not answer in${C_Reset}"
        printf '%s\n' "  ${C_Dim}budget (measured 3.0-4.6 s when healthy, so a loaded box${C_Reset}"
        printf '%s\n' "  ${C_Dim}can exceed it). Re-run 'openclaw gateway health', or watch${C_Reset}"
        printf '%s\n' "  ${C_Dim}it with 'le' — do NOT restart on this alone.${C_Reset}"
        return 1
    fi
    __tac_info "Gateway" "[RUNNING but UNHEALTHY — run: openclaw gateway restart]" "$C_Warning"
    return 1
}

# ---------------------------------------------------------------------------
# so — Start the OpenClaw gateway (systemd-managed service).
# Injects bridged API keys into the systemd user session before starting.
# If gateway is already running, only starts the LLM without restarting gateway.
# ---------------------------------------------------------------------------
function so() {
    if [[ "$__TAC_OPENCLAW_OK" != "1" ]]; then
        __tac_info "OpenClaw" "[NOT INSTALLED - cannot start gateway]" "$C_Error"
        return 1
    fi
    __so_ensure_shell_env
    local _svc="openclaw-gateway.service"
    local _ts_serve_active=0
    local _ts_serve_denied=0
    local _gateway_already_running=0

    # Check if gateway is already running
    if __test_port "$OC_PORT"
    then
        _gateway_already_running=1
        # A gateway bound but not serving is invisible here: the port answers, so
        # this printed all-green and exited 0.  Probe it — but stay
        # non-destructive, because 'so' answers "is it up?" while
        # 'openclaw gateway restart' is what kicks it.
        # The probe's rules, and the two things `timeout` conflates, live in
        # __so_health_gate; this is the wiring, and its row is what the operator acts on.
        __so_health_gate "$_svc" || return 1
        # Check if LLM is also running.  The LLM the gateway consumes is the
        # production lane on LLM_SERVICE_PORT.
        # No literal fallback (2026-12-16, AGENTS.md §1): the production lane's port belongs to
        # the box profile (asus 18091, dell 18081).  Unresolved means this box has not been
        # identified, so the row says so and `so` refuses — probing the other box's lane reported
        # a false "offline" on 2026-12-16 and sent the diagnosis to a missing model store.
        local _so_llm_port="${LLM_SERVICE_PORT:-}"
        if [[ -z "$_so_llm_port" ]]
        then
            __tac_info "Local LLM" "[unknown — no box profile matched; set LLM_SERVICE_PORT]" "$C_Warning"
            return 1
        fi
        if __llm_server_running && __test_port "$_so_llm_port"
        then
            __tac_info "Local LLM" "[RUNNING on PORT $_so_llm_port]" "$C_Success"
            __tac_info "Gateway" "[RUNNING on PORT $OC_PORT]" "$C_Success"
            # This path returns at once, so without this call an all-green box showed one
            # port and no idea what else was resident (measured 2026-12-14: two lanes up,
            # one row).  Same inventory as the start path: other lanes by role and port,
            # then the count.
            __so_llm_lane_inventory
            # A reverted guard patch is a silent-reversion surface, so it is reported on
            # this all-green path too — exactly where the operator sees nothing wrong.
            # Both calls are needed: this early return is reached before the one at the
            # end of the function on the common "already up" path.
            __oc_guard_patch_state --quiet-when-ok
            return 0
        fi
        # Gateway running but LLM offline — only start LLM
        __tac_info "Gateway" "[RUNNING on PORT $OC_PORT]" "$C_Success"
    else
        # Gateway is offline — full startup sequence
        # Pre-flight: clear wslrelay port conflicts (WSL2 networking issue)
        __so_clear_wslrelay "$OC_PORT"

        # Pre-flight: clear an orphaned recovery hold (the guard cannot recover
        # while one is present), then stale systemd state.
        __so_check_stale_hold
        __so_clear_stale_state "$_svc"

        # Pre-flight: free port if held
        if ! __so_free_port "$OC_PORT"
        then
            return 1
        fi

        # Pre-flight: cycle Tailscale Serve if conflicting
        __so_cycle_tailscale_serve "$OC_PORT"

        # Set trap to restore Tailscale Serve on early exit.  Restore only what we
        # actually turned off: with no sudo credential the value is still tailscale's.
        if (( _ts_serve_active && ! _ts_serve_denied ))
        then
            trap 'sudo -n tailscale serve --bg "http://127.0.0.1:$OC_PORT" >/dev/null 2>&1; trap - EXIT' EXIT
        fi

        # Push API keys to systemd environment
        __so_push_api_keys
    fi

    # Ensure LLM is running (common path for both scenarios)
    if ! __so_ensure_llm_running
    then
        return 1
    fi

    # Start gateway only if it wasn't already running
    if (( _gateway_already_running == 0 ))
    then
        if ! __so_start_gateway "$_svc"
        then
            return 1
        fi

        # Restore Tailscale Serve if we cycled it
        if (( _ts_serve_active && ! _ts_serve_denied ))
        then
            local _restore_err=""
            if _restore_err=$(sudo -n tailscale serve --bg "http://127.0.0.1:$OC_PORT" 2>&1)
            then
                __tac_info "Tailscale Serve" "[RESTORED]" "$C_Success"
            else
                # Report, never swallow: the route we turned off stays off, and the
                # one line that says why was previously discarded.
                __tac_info "Tailscale Serve" "[NOT RESTORED — ${_restore_err%%$'\n'*}]" "$C_Error"
            fi
            # Clear the EXIT trap now that we've restored manually
            trap - EXIT
        fi

        # Auto-create session for default agent (hal) if no sessions exist.
        # Runs silently in background — no UI noise for the user.
        __so_ensure_default_agent_session

        # The start is claimed only after it is read back: the unit is active AND the
        # port answers.  `__so_start_gateway` returning 0 is a claim about the request,
        # not about the service, and a unit that exits immediately returns 0.
        if ! __oc_gateway_started; then
            __tac_info "Gateway" "[STARTED but not serving — check: journalctl --user -u $_svc]" "$C_Error"
            return 1
        fi
    fi

    # Show configured default ACP agent (always, regardless of whether gateway
    # was already running or just started)
    local _so_default_agent
    # swallow-ok: optional default agent display omitted if openclaw.json cannot be parsed
    _so_default_agent=$(jq -r '.acp.defaultAgent // empty' "$OC_ROOT/openclaw.json" 2>/dev/null)
    if [[ -n "$_so_default_agent" ]]; then
        __tac_info "Default Agent" "${_so_default_agent}" "$C_Highlight"
    fi

    # The guard-patch row for the started path. It reports only when the patch needs
    # acting on (the cron self-heal's failure reaches nobody here), so a healthy box
    # stays quiet. Wired here AND on the already-running early return above, because
    # that return is taken before this line on the common path.
    __oc_guard_patch_state --quiet-when-ok
}

# ---------------------------------------------------------------------------
# __so_ensure_default_agent_session — Create a session for the default agent
# (hal) if no sessions exist.
# ---------------------------------------------------------------------------
function __so_ensure_default_agent_session() {
    # Run session check and creation in background to avoid blocking so startup.
    # The session is a convenience feature — it should not delay the user.
    # NOTE: Spawns a detached bash -c subshell with & inside, so the interactive
    # shell never tracks a background job (no [N] PID noise).
    (bash -c '
        # Check if any sessions exist (with timeout to prevent hanging)
        _jq_len="(if type==\"array\" then . elif (.sessions?) then .sessions "
        _jq_len+="elif (.items?) then .items else . end) | length"
        # swallow-ok: openclaw CLI error or timeout defaults session count to 0 cleanly
        _sessions_raw=$(timeout -k 5 10 openclaw sessions --all-agents --json 2>/dev/null)
        # swallow-ok: invalid JSON defaults _session_count to 0 below
        _session_count=$(printf "%s" "$_sessions_raw" | jq -r "$_jq_len" 2>/dev/null)

        # Validate numeric output — guard against jq failure or partial output
        if ! [[ "$_session_count" =~ ^[0-9]+$ ]]; then
            _session_count=0
        fi

        if [[ "$_session_count" == "0" ]]; then
            # Synthetic bootstrap pings are disabled by operator preference.
            # No message is sent to create a session implicitly.
            :
        fi
    ' & )
}

# ---------------------------------------------------------------------------
# __so_check_win_port — Detect a Windows-side process holding a port (WSL).
# WSL shares the host network stack, so a Windows process binding a port is
# invisible to ss/lsof inside WSL but blocks bind().
# Usage: __so_check_win_port <port> [--block]
#   --block: if a Windows holder is found, print error and return 0 (= caller
#            should abort).  Without --block, just prints an advisory hint.
# Returns 0 if a Windows holder was found (and reported), 1 otherwise.
# ---------------------------------------------------------------------------
function __so_check_win_port() {
    local _port="$1" _block="${2:-}"
    # Only meaningful under WSL with access to PowerShell
    command -v powershell.exe &>/dev/null || return 1

    local _win_holder _win_proc_name _ps_cmd
    _ps_cmd="\$c = Get-NetTCPConnection -LocalPort $_port -State Listen -ErrorAction SilentlyContinue"
    _ps_cmd+=" | Select-Object -First 1; "
    _ps_cmd+="if (\$c) { \$p = Get-Process -Id \$c.OwningProcess -ErrorAction SilentlyContinue; "
    _ps_cmd+="'{0}|{1}' -f \$p.ProcessName, \$c.OwningProcess }"
    # swallow-ok: PowerShell interop timeout/failure yields empty holder cleanly
    _win_holder=$(timeout 5 powershell.exe -NoProfile -NonInteractive -Command "$_ps_cmd" 2>/dev/null | tr -d '\r')

    [[ -z "$_win_holder" ]] && return 1

    # Parse process name and PID separately for validation
    _win_proc_name="${_win_holder%%|*}"
    local _pid_only="${_win_holder##*|}"

    __tac_info "Gateway" "[PORT ${_port} BLOCKED — Windows: ${_win_proc_name} (PID ${_pid_only})]" "$C_Warning"

    # Validate process name before killing — only auto-kill known/safe processes
    # Safe targets: node, python, llama-server, openclaw, code (VS Code), pwsh, powershell,
    #   wslrelay (WSL2 networking component — known to hold ports transiently)
    local _safe_proc=0
    case "${_win_proc_name,,}" in
        node|python|python3|llama-server|openclaw|code|pwsh|powershell|docker*|wslrelay)
            _safe_proc=1
            ;;
        *) ;;
    esac

    # Auto-kill the Windows process via taskkill.exe (only if safe or user requested)
    if command -v taskkill.exe &>/dev/null
    then
        if (( _safe_proc == 0 ))
        then
            # Unknown process — warn user and require manual intervention
            __tac_info "Gateway" "[SKIP KILL — unknown process '${_win_proc_name}']" "$C_Warning"
            printf '%s\n' "  ${C_Dim}Manual kill (if safe): taskkill /PID ${_pid_only} /F${C_Reset}"
            return 0
        fi
        __tac_info "Gateway" "[KILLING Windows PID ${_pid_only}]" "$C_Warning"
        # Wrapped like the probes either side of it: a Windows interop call can
        # hang indefinitely after sleep/hibernate.
        timeout 5 taskkill.exe /PID "$_pid_only" /F &>/dev/null
        sleep 1
        # Verify the port is now free
        local _still_held _ps_chk
        _ps_chk="\$c = Get-NetTCPConnection -LocalPort $_port -State Listen "
        _ps_chk+="-ErrorAction SilentlyContinue; if (\$c) { 'yes' }"
        # swallow-ok: PowerShell verification probe failure reads as unknown and clears block safely
        _still_held=$(timeout 3 powershell.exe -NoProfile -NonInteractive -Command "$_ps_chk" 2>/dev/null | tr -d '\r')
        if [[ "$_still_held" == "yes" ]]
        then
            __tac_info "Gateway" "[PORT ${_port} STILL BLOCKED]" "$C_Error"
            printf '%s\n' "  ${C_Dim}Manual fix: taskkill /PID ${_pid_only} /F (from Windows)${C_Reset}"
            return 0
        fi
        __tac_info "Gateway" "[PORT ${_port} FREED]" "$C_Success"
        return 1  # port cleared — caller should NOT abort
    fi

    # No taskkill.exe — fall back to manual instructions
    if [[ "$_block" == "--block" ]]
    then
        __tac_info "Gateway" "[PORT $OC_PORT BLOCKED — Windows]" "$C_Error"
    fi
    printf '%s\n' "  ${C_Dim}Kill it from Windows: taskkill /PID ${_pid_only} /F${C_Reset}"
    return 0
}

# ---------------------------------------------------------------------------
# xo — Stop the OpenClaw gateway.
# Uses 'openclaw gateway stop' then systemctl for clean shutdown.
# NOTE FOR AI AGENTS: xo only STOPS the gateway — it will NOT restart it.
#   To restart, use:  openclaw gateway restart   (or the alias: oc restart)
# ---------------------------------------------------------------------------
function __oc_gateway_databases_closed() {
    local _deadline=$((SECONDS + 15))
    local _db_root="${OC_ROOT:-$HOME/.openclaw}/state"
    local _targets=()

    [[ -f "$_db_root/memory/lcm.db" ]] && _targets+=("$_db_root/memory/lcm.db")
    [[ -f "$_db_root/store.db" ]] && _targets+=("$_db_root/store.db")

    while (( SECONDS < _deadline )); do
        if (( ${#_targets[@]} == 0 )) || ! lsof "${_targets[@]}" >/dev/null 2>&1; then
            return 0
        fi
        sleep 0.2
    done
    return 1
}

# Safely stop the OpenClaw gateway after verifying no active run is disrupted.
function __oc_safe_gateway_shutdown() {
    local _svc="openclaw-gateway.service"

    # Both stops are time-bounded and best-effort — the DB-handle check below is
    # what decides whether the shutdown actually took — and a client budget that
    # expires is reported rather than swallowed, so the cause is visible instead
    # of having to be inferred from a later symptom.
    # Budgets, measured 2026-09-30: the CLI is slow on this box ('openclaw gateway
    # status' alone takes 15.2 s) and the unit's OWN stop budget is 330 s
    # (TimeoutStopUSec=5min30s, drain ~314 s), so the old 10 s/8 s windows expired as
    # a matter of course — and reported a normal, slow stop as "failed".  A client
    # budget expiring does not cancel the request it already sent, so the wording now
    # says what happened, and the DB-handle check below still decides the outcome.
    # `-k` is load-bearing: measured 2026-10-18, `openclaw gateway stop` IGNORES SIGTERM,
    # so a plain `timeout 30` sent TERM, was ignored, and waited forever — the purge hung
    # inside it until the child was killed by hand.  TERM at the budget, KILL 5 s later.
    local _stop_budget="${OC_GATEWAY_STOP_BUDGET_S:-30}"
    local _state="" _job_type="" _deadline
    # STOP THROUGH SYSTEMD FIRST (2026-10-23).  An explicitly requested systemd stop is
    # what suppresses Restart=always (the unit's own drop-in says so); the CLI stop kills
    # the process OUTSIDE a stop job, which is how a restart gets queued.  Measured: the
    # old CLI-first order printed "Stopped" and "Started" in the same second, then
    # "Scheduled restart job", so the stop was undone by the restart itself.
    # The stop is requested WITHOUT blocking, then the WHOLE cgroup is signalled.  This is
    # the WSL lesson applied to the gateway: the thing that hangs cannot be asked nicely on
    # its own, so an outside actor signals every process and a bound decides.  KillMode is
    # `mixed` (and `process` was chosen by Wayne on 2026-09-27 so a CRASH does not kill cron
    # jobs / MCP siblings), so systemd's stop signals only the main process; measured, a
    # `MainThread` child then survived until SIGKILL five minutes later and the main's
    # shutdown waited on it.  `kill --kill-whom=all` signals the children too, for THIS
    # deliberate stop only — the unit's crash policy is untouched.
    # swallow-ok: a refused stop request is reported on the next line; this hides only systemd's own noise
    if ! timeout 10 systemctl --user stop --no-block "$_svc" 2>/dev/null
    then
        __tac_info "Gateway" "[stop request refused — reported]" "$C_Warning"
    fi
    # swallow-ok: a refused cgroup signal is reported on the next line; this hides only systemd's own noise
    if ! timeout 10 systemctl --user kill --kill-whom=all -s SIGTERM "$_svc" 2>/dev/null
    then
        __tac_info "Gateway" "[cgroup SIGTERM refused — reported]" "$C_Warning"
    fi
    # A restart that still slipped in (auto-restart-queued, or a queued start) is
    # REPLACED, not waited behind: --job-mode=replace cancels the pending start.
    _deadline=$(( SECONDS + 30 ))
    while (( SECONDS < _deadline ))
    do
        # swallow-ok: an unreadable state cannot prove a restart; the loop breaks and the DB-handle check decides
        _state=$(systemctl --user show -p ActiveState --value "$_svc" 2>/dev/null | tr -d ' \n')
        # swallow-ok: an unreadable job list cannot prove a queued start; the state and DB-handle checks decide
        _job_type=$(systemctl --user list-jobs --no-legend --plain "$_svc" 2>/dev/null \
            | awk 'NR==1 {print $3}')
        [[ "$_state" == "activating" || "$_job_type" == "start" || "$_job_type" == "restart" ]] || break
        if ! timeout 30 systemctl --user stop --job-mode=replace "$_svc" >/dev/null 2>&1
        then
            __tac_info "Gateway" "[stop --job-mode=replace refused — a restart may still be queued]" "$C_Warning"
        fi
        sleep 1
    done
    # The CLI stop is now only a FALLBACK, for a unit that still reads active or whose
    # state could not be read — and NOT when a stop job is already queued/running, which
    # is the stop underway (measured 2026-10-23: the unit read `active` during a long
    # drain, so the fallback fired and cost its full 30 s budget for nothing).  `-k` is
    # load-bearing: the CLI IGNORES SIGTERM.
    if [[ "$_job_type" != "stop" ]] && [[ "$_state" == "active" || -z "$_state" ]]
    then
        if ! timeout -k 5 "$_stop_budget" openclaw gateway stop >/dev/null 2>&1
        then
            __tac_info "Gateway" "['gateway stop' past its ${_stop_budget}s budget — request stands]" "$C_Dim"
        fi
    fi

    if ! __oc_gateway_databases_closed; then
        __tac_info "Gateway" "[DB HANDLE CHECK TIMED OUT — continuing safely]" "$C_Warning"
    fi
    rm -f "$OC_ROOT/supervisor.lock"
}

# ---------------------------------------------------------------------------
# __oc_gateway_gone — read-back witness for xo's "stops gateway service/processes"
# claim (docs/contracts/command-contracts.yaml, entry `xo`).
#
# The same shape `model stop` uses (__llm_server_gone): the stop is not taken on
# faith.  The gateway is gone when its systemd unit is no longer active AND the port
# it serves on has been released — an "active" read can be stale for minutes here
# (see the 2026-09-23 restart race), so the port is the second, independent witness.
# ---------------------------------------------------------------------------
function __oc_gateway_gone() {
    local _state _job_type
    # Read the STATE, not `is-active`'s exit status: measured 2026-10-23, `is-active`
    # printed 'deactivating' and exited 3, so the old gate passed while the unit was
    # still draining.  An empty/unreadable state is NOT proof of absence.
    # swallow-ok: a unit that cannot be queried reads empty and the case below treats it as NOT gone, so a query failure fails closed
    _state=$(systemctl --user show -p ActiveState --value "openclaw-gateway.service" 2>/dev/null | tr -d ' \n')
    case "$_state" in
        inactive|failed) ;;
        *) return 1 ;;
    esac
    # A DOWN unit carrying a START/RESTART job is on its way back.  A STOP job is not a
    # return: measured 2026-10-23, Job=52372 'stop running' made `oc purge` refuse the
    # very stop it had requested.  Only a starting job blocks the claim.
    # swallow-ok: an unreadable job list is not assumed to hold a start; the state and port checks still have to pass
    _job_type=$(systemctl --user list-jobs --no-legend --plain "openclaw-gateway.service" 2>/dev/null | awk 'NR==1 {print $3}')
    if [[ "$_job_type" == "start" || "$_job_type" == "restart" ]]; then
        return 1
    fi
    __test_port "$OC_PORT" && return 1
    return 0
}

# ---------------------------------------------------------------------------
# __oc_wait_gateway_gone — 0 once `__oc_gateway_gone` holds, 1 at the bound.
#
# ONE SAMPLE IS NOT A READ-BACK (measured 2026-10-24, 19:05 BST): `xo` read the unit while
# it was `activating` — its own stop was queued behind an auto-restart job — printed "the
# stop did not take" and exited 1, and the unit reached `inactive` 30 s later (the journal's
# `Stopping`/`Stopped` pair).  The stop is queued with `--no-block`, so the only instant at
# which a single read is honest is "nothing was holding it in the first place".
# The bound is the unit's OWN TimeoutStopUSec (5min 30s here) plus 30 s of slack, so a drain
# doing real work is not called a wedge, and every OC_XO_PROGRESS_S seconds the wait prints
# the state and the time left — a silent wait reads as a hang.
# [$1] overrides the bound; a caller with nothing to drain asks for a short settle instead.
# ---------------------------------------------------------------------------
function __oc_wait_gateway_gone() {
    local _unit="openclaw-gateway.service"
    local _bound="${1:-${OC_XO_GONE_S:-}}" _step="${OC_XO_GONE_STEP_S:-2}"
    local _progress="${OC_XO_PROGRESS_S:-15}"
    local _waited=0 _budget="" _state=""
    if [[ -z "$_bound" ]]
    then
        _bound=360   # measured default: 330 s budget + 30 s slack
        _budget=$(systemctl --user show -p TimeoutStopUSec --value "$_unit" | tr -d ' \n')
        if [[ "$_budget" =~ ^([0-9]+)min([0-9]+)s$ ]]
        then
            _bound=$(( BASH_REMATCH[1] * 60 + BASH_REMATCH[2] + 30 ))
        elif [[ "$_budget" =~ ^([0-9]+)s$ ]]
        then
            _bound=$(( BASH_REMATCH[1] + 30 ))
        fi
    fi
    (( _step > 0 )) || _step=1
    while :
    do
        __oc_gateway_gone && return 0
        (( _waited < _bound )) || return 1
        sleep "$_step"
        _waited=$(( _waited + _step ))
        if (( _progress > 0 && _waited % _progress == 0 && _waited < _bound ))
        then
            # An unreadable state is named unknown and does not decide the verdict.
            _state=$(systemctl --user show -p ActiveState --value "$_unit" | tr -d ' \n')
            __tac_info "Gateway" "[stopping — ${_state:-unknown}, $(( _bound - _waited ))s left]" "$C_Dim"
        fi
    done
}

# ---------------------------------------------------------------------------
# __oc_gateway_started — read-back witness for so's "starts gateway" claim
# (docs/contracts/command-contracts.yaml, entry `so`).
#
# The inverse of __oc_gateway_gone, and it asks for BOTH halves: the unit is active
# AND the port answers.  `systemctl start` returning 0 is a claim about the request,
# not about the service — a unit that starts and immediately exits reports success —
# so the start is not taken on faith.
# ---------------------------------------------------------------------------
function __oc_gateway_started() {
    # swallow-ok: a unit that cannot be queried is not "active", which is the answer this witness wants; the port check below still has to pass for the claim
    systemctl --user is-active --quiet "openclaw-gateway.service" 2>/dev/null || return 1
    __test_port "$OC_PORT" || return 1
    return 0
}

# end of file
