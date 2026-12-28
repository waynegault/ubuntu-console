# shellcheck shell=bash
# ─── Module: 12-dashboard-help ───────────────────────────────────────────────────────
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# TACTICAL_PROFILE_VERSION auto-computes from the sum of all module versions.
# Module Version: 42
#   v42 (2026-12-28): rename 11 mixedCase locals to snake_case (§18.3 4.3.6).
#   v41 (2026-12-22): classified 13 silent swallows.
#   v40 (2026-12-12): the help lists llama-box, which places this box's llama.cpp setup into its
#     checkout from tools/llama-box/ - the checkout is a pure upstream mirror this box cannot push.
#   v39 (2026-12-04): the active row's tps is field 18 (was 17) - gguf_ctx (8) now sits
#     left of ctx, shifting every measurement column by one.
#   v38 (2026-12-01): the `oc purge` row stops claiming it empties `hal`.  It has reset EVERY
#   agent's main by default since v35 (2026-10-24) and skips the lane the shell is driving
#   since v54, so the row named a default that no longer exists.  It now says what the command
#   does: resets sessions, names its driving lane, and skips it.
#   v37 (2026-11-22): the GPU row labels a shared-memory host's figure "Mb carved".
#   nvidia-smi's memory.total is a per-boot CARVE of one pool there, not the model
#   budget (measured: 5495 / 8192 MiB beside a 102401 MiB pool), so the unlabelled
#   figure read as a nearly full card.  gpu-check and gpu-status already word it that
#   way; a discrete card keeps the plain "Mb".
#   v36 (2026-11-01): `oc ms` lists provider endpoints and keys (it no longer runs the
#   OpenRouter scan), and `oc sync-models` refreshes the hosted model catalog.
#   v35 (2026-11-01): oc-plugin-update's help line says the path-installed plugins
#   (Gigabrain/Lossless-Claw/OpenStinger) are retired rather than that it updates them.
#   v34 (2026-11-01): the help index now names every user-facing command the profile
#   exports — added contextual-help, status, ocui, occhat, triage, oc restart-check,
#   oc export-keys-nas, oc-plugin-update, wacli, model lanes, model ctx-check,
#   model register-trained, model-recommend, inv and unittest.
#   v33 (2026-10-30): the GPU row prefers TAC_HOST_GPU_LABEL so a long vendor name
#   (this box's nvidia-smi reports "NVIDIA RTX Spark N1X (6144-core Blackwell RTX
#   GPU)") does not push the load/temperature off the truncated row.
#   v32 (2026-10-30): render CPU / GPU, MEMORY and STORAGE in __dashboard_system_metrics,
#   where their values are computed.  The dashboard split had moved the rows into
#   __dashboard_gpu_llm, which read cpu/gpu0/gpu1/mem/mem_pct/disk as globals while they
#   are local to the metrics function — so the rows rendered with empty values.
#   v31 (2026-10-29): the CPU / GPU row names only the accelerators this HOST has.
#   The iGPU and NVIDIA columns were always printed, so a box with no Intel iGPU
#   showed a zero from a probe that found nothing.  Which ones exist is a host
#   profile fact (TAC_HOST_PROFILE_XE, TAC_HOST_CUDA).
#   v30 (2026-10-27): the GPU ENGINES row no longer prints "Idle" while the GPU
#   row above it shows load.  The two numbers come from separate probes
#   (nvidia-smi vs. the Windows GPU Engine counters), so the row names the
#   missing sample instead of asserting an idle card.
#   v28 (2026-10-23): the `oc purge` help row names the settled scope — agent mains and
#   cron sessions are KEPT, the configured main (hal) is emptied, and the gateway is
#   restarted — instead of "delete all sessions".
#   v27 (2026-10-18): the `oc purge` help row names the new scope — reset every agent,
#   delete all sessions (main included) and restart — rather than "stop and clear".
#   v26 (2026-10-09): __dashboard_oc_active_agents reads its cache path from
#   OC_AGENT_USE_FILE (default /dev/shm/oc_agent_use.txt, i.e. current behaviour
#   unchanged).  The hard-coded path made the two-sided staleness guard — a
#   FUTURE mtime must not read as current — impossible to drive from a sandboxed
#   fixture, so no case covered it; tests/unit/56-two-sided-freshness.bats now does.
# ==============================================================================
# 12. DASHBOARD & HELP
# ==============================================================================
# @modular-section: dashboard-help
# @depends: constants, design-tokens, ui-engine, telemetry, hooks, openclaw, llm-manager
# @exports: tactical_dashboard, tactical_help

# Globals assigned by sibling modules at source time, named here instead of
# relying on a file-wide `disable=SC2154` (removed 2026-09-15): shellcheck lints
# each module in isolation and cannot see an assignment made elsewhere, so the
# module declares what it consumes.
#   colours      — 03-design-tokens.sh (as `readonly`)
#   UIWidth      — 01-constants.sh
#   _telemetry_out — 07-telemetry.sh (set by its `local -n` out-params)
# `:=` assigns ONLY when the variable is unset, so this is a runtime no-op and is
# safe against the `readonly` in 03 (a plain C_Dim="$C_Dim" would abort).
: "${C_Text:=}"
: "${C_Reset:=}"
: "${C_Dim:=}"
: "${C_Warning:=}"
: "${C_Error:=}"
: "${C_Success:=}"
: "${C_Highlight:=}"
: "${C_BoxBg:=}"
: "${UIWidth:=}"
: "${_telemetry_out:=}"
: "${__DASHBOARD_OC_ACTIVE:=}"

# __dashboard_system_metrics — the SYSTEM TIME/UPTIME/BATTERY/CPU-GPU/MEMORY/STORAGE rows.
function __dashboard_system_metrics() {
    local line="$1"
    # --- System metrics block ---
    local systime
    systime=$(date +"%H:%M %A %d/%m/%Y")
    local uptime
    _telemetry __get_uptime
    uptime=$_telemetry_out
    local batt
    _telemetry __get_battery
    batt=$_telemetry_out
    local host_raw
    _telemetry __get_host_metrics
    host_raw=$_telemetry_out
    local cpu gpu0 gpu1
    IFS='|' read -r cpu gpu0 gpu1 <<< "$host_raw"
    # Ensure numeric values for arithmetic (guard against stale/malformed cache)
    [[ "$cpu"  =~ ^[0-9]+$ ]] || cpu=0
    [[ "$gpu0" =~ ^[0-9]+$ ]] || gpu0=0
    [[ "$gpu1" =~ ^[0-9]+$ ]] || gpu1=0
    local disk
    _telemetry __get_disk
    disk=$_telemetry_out
    local _mem_raw
    _mem_raw=$(free -m | awk 'NR==2{printf "%.2f / %.2f Gb|%d", $3/1024, $2/1024, $3*100/$2}')
    local mem="${_mem_raw%|*}"
    local mem_pct="${_mem_raw##*|}"

    __fRow "SYSTEM TIME" "$systime" "$C_Text"
    __fRow "UPTIME" "$uptime" "$C_Text"

    # Enhanced battery status with time remaining (if discharging)
    local batt_detail="$batt"
    if [[ "$batt" != "A/C POWERED" && "$batt" != "N/A" ]]
    then
        local time_remaining=0
        local bat_file
        for bat_file in /sys/class/power_supply/BAT*/time_remaining
        do
            if [[ -f "$bat_file" ]]
            then
                # swallow-ok: an unreadable time_remaining yields empty, which the numeric test below skips — the plain percentage still shows
                time_remaining=$(head -1 < "$bat_file" 2>/dev/null)
                break
            fi
        done
        if [[ -n "$time_remaining" && "$time_remaining" =~ ^[0-9]+$ ]] && (( time_remaining > 0 ))
        then
            local hours=$((time_remaining / 3600))
            local mins=$(( (time_remaining % 3600) / 60 ))
            batt_detail="$batt (~${hours}h ${mins}m)"
        fi
    fi

    # Battery colour: >50% green, 20-50% yellow, <20% red, A/C=green
    local batt_color=$C_Success
    if [[ "$batt" != "A/C POWERED" && "$batt" != "N/A" && "$batt" =~ ^([0-9]+)% ]]
    then
        local batt_pct=${BASH_REMATCH[1]}
        if (( batt_pct < 20 ))
        then
            batt_color=$C_Error
        elif (( batt_pct < 50 ))
        then
            batt_color=$C_Warning
        fi
    fi
    __fRow "BATTERY" "$batt_detail" "$batt_color"

    # CPU/GPU colour: >90% red, >75% yellow, else green
    local cpu_gpu_color
    local max_gpu=$(( gpu0 > gpu1 ? gpu0 : gpu1 ))
    cpu_gpu_color=$(__threshold_color $(( cpu > max_gpu ? cpu : max_gpu )))
    # Which accelerators are named is a HOST fact: a box with no Intel iGPU must not
    # print an iGPU reading (it is a zero from a probe that found nothing), and a
    # box with no CUDA card must not print NVIDIA.
    local cpu_gpu_row="CPU ${cpu}%"
    if [[ "${TAC_HOST_PROFILE_XE:-0}" == "1" ]]
    then
        cpu_gpu_row+=" | iGPU ${gpu0}%"
    fi
    if [[ "${TAC_HOST_CUDA:-0}" == "1" ]]
    then
        cpu_gpu_row+=" | NVIDIA ${gpu1}%"
    fi
    __fRow "CPU / GPU" "$cpu_gpu_row" "$cpu_gpu_color"

    # Memory colour: <75% used=green, 75-90%=yellow, >90%=red
    local mem_color
    mem_color=$(__threshold_color "$mem_pct")
    __fRow "MEMORY" "$mem" "$mem_color"
    __fRow "STORAGE" "$disk" "$C_Text"

}


# __dashboard_gpu_rows — the GPU and GPU ENGINES rows.
# Split out of __dashboard_gpu_llm to keep that function inside the §18.3 10.4
# bound of 100 counted lines (blank lines count; comments do not).
function __dashboard_gpu_rows() {
    local gpu_raw gpu_engines
    _telemetry __get_gpu
    gpu_raw=$_telemetry_out
    _telemetry __get_gpu_engines
    gpu_engines=$_telemetry_out

    local gpu_display="$gpu_raw"
    local g_name="" g_temp="" g_util="" g_mem_u="" g_mem_t=""
    if [[ "$gpu_raw" != "N/A" && "$gpu_raw" != "Querying..." && "$gpu_raw" != *"OFFLINE"* ]]
    then
        IFS=',' read -r g_name g_temp g_util g_mem_u g_mem_t <<< "$gpu_raw"
        g_name="${g_name/ Laptop GPU/}"; g_name="${g_name# }"; g_name="${g_name% }"
        # Prefer the host profile's short label so a long vendor string does not push
        # the load/temperature off the truncated row (this box's nvidia-smi name is
        # "NVIDIA RTX Spark N1X (6144-core Blackwell RTX GPU)").  A generic box with
        # no profile falls back to the trimmed nvidia-smi name.
        if [[ -n "${TAC_HOST_GPU_LABEL:-}" ]]
        then
            g_name="$TAC_HOST_GPU_LABEL"
        fi
        # On a SHARED-MEMORY host memory.total is a CARVE of one pool, not the budget a
        # model is sized against: "5495 / 8192 Mb" beside an 88 GiB budget reads as a
        # nearly full card.  gpu-check (11d v56) and gpu-status (v59) already word it
        # that way; the row now does too, in the one word that fits.
        local g_mem_label="Mb"
        [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]] && g_mem_label="Mb carved"
        gpu_display="${g_name} | ${g_util// /}% Load | ${g_temp// /}°C | ${g_mem_u// /} / ${g_mem_t// /} ${g_mem_label}"
    fi
    # GPU colour: <75% load=green, 75-90%=yellow, >90%=red
    local gpu_color=$C_Highlight
    local gpu_load_pct=0
    if [[ "$gpu_raw" != "N/A" && "$gpu_raw" != "Querying..." && "$gpu_raw" != *"OFFLINE"* ]]
    then
        local g_util_n=${g_util// /}
        g_util_n=${g_util_n%\%}  # Strip trailing % for numeric comparison
        g_util_n=${g_util_n:-0}   # Default to 0 if empty (prevents __threshold_color error)
        gpu_color=$(__threshold_color "$g_util_n")
        [[ "$g_util_n" =~ ^[0-9]+$ ]] && gpu_load_pct=$g_util_n
    fi
    __fRow "GPU" "$gpu_display" "$gpu_color"

    # The engines row is Windows GPU Engine telemetry from a different probe than
    # the nvidia-smi value in the row above, so a WSL CUDA burst between two
    # typeperf samples leaves them disagreeing.  "Idle" beside a loaded card is a
    # claim about the card that the measurement does not support: name the
    # missing sample instead of asserting idleness.
    local engines_color=$gpu_color
    if [[ "$gpu_engines" == "Idle" && "$gpu_load_pct" -gt 0 ]]
    then
        gpu_engines="n/a (no Windows engine time)"
        engines_color=$C_Dim
    fi
    __fRow "GPU ENGINES" "$gpu_engines" "$engines_color"
}

# __dashboard_gpu_llm — the GPU, LOCAL LLM and LLM CONTEXT rows for the GPU/LLM block.
function __dashboard_gpu_llm() {
    local line="$1"

    # --- GPU & LLM block ---
    printf '%s\n' "${C_BoxBg}╠${line}╣${C_Reset}"
    __dashboard_gpu_rows

    if __test_port "$LLM_PORT"
    then
        local act_mod="ONLINE"
        local _afile
        # swallow-ok: no active-model pointer yields empty, which the registry lookup below skips — ONLINE still shows
        _afile=$(cat "$ACTIVE_LLM_FILE" 2>/dev/null)
        if [[ -n "$_afile" && -f "$LLM_REGISTRY" ]]
        then
            local _entry _anum
            # The pointer holds the model FILE name; the row is resolved by file and the
            # NUMBER comes from the row, so the banner cannot print a number that now
            # belongs to a different model.
            # swallow-ok: an unregistered pointer file yields no entry, and the banner falls back to the plain ONLINE label
            _entry=$(__llm_registry_entry_by_file "$_afile" 2>/dev/null || true)
            _anum=$(printf '%s' "$_entry" | cut -d'|' -f1)
            IFS='|' read -r _ _aname _ <<< "$_entry"
            [[ -n "$_aname" ]] && act_mod="#${_anum} ${_aname}"
        fi
        local tps
        # swallow-ok: a missing TPS cache yields empty, which falls through to the registry tps below
        tps=$(cat "$LLM_TPS_CACHE" 2>/dev/null)
        local tps_age=""
        if [[ -n "$tps" ]]
        then
            # The cached rate is only as current as the file it came from (card
            # CLAIMED-SUCCESS-WITNESS-001, item 2).  Display bound 3600s: a rate
            # measured within the last hour is plausibly what this lane is serving
            # now; past that the row says how old it is instead of implying a live
            # measurement.
            tps_age=$(__cache_age_suffix "$LLM_TPS_CACHE" 3600)
        fi
        if [[ -z "$tps" && -n "$_entry" ]]; then
            # Field 18 is tps; field 16 is mmap_mode (see the registry header
            # in 11e-llm-model.sh). Reading $15 printed "auto tps" whenever the
            # TPS cache was cold.
            tps=$(awk -F'|' '{print $18}' <<< "$_entry")
            [[ -n "$tps" && "$tps" != "0" ]] && tps="${tps} tps"
        fi
        __fRow "LOCAL LLM" "ACTIVE $act_mod | ${tps:-$LAST_TPS}" "$C_Success"
        # Its own row rather than a suffix on the one above: that value already
        # carries the active model's name, and a long name is truncated by __fRow
        # at UIWidth - 20 — appending the age there would push the RATE out of the
        # row and leave the marker visible instead of the number it qualifies.
        # Rendered only when the rate is actually stale, so a fresh render is
        # unchanged.
        if [[ -n "$tps_age" ]]
        then
            __fRow "TPS AGE" "${tps_age# }" "$C_Warning"
        fi

        # LLM context utilisation via async-cached /slots query
        local slots_json
        _telemetry __get_llm_slots
        slots_json=$_telemetry_out
        if [[ -n "$slots_json" ]]
        then
            local ctx_used ctx_total
            # swallow-ok: non-JSON slots output reads as 0 via // 0, and ctx_total 0 skips the context row below
            ctx_used=$(printf '%s' "$slots_json" | jq -r '.[0].n_past // 0' 2>/dev/null)
            # swallow-ok: same non-JSON fallback as ctx_used — 0 keeps the row hidden
            ctx_total=$(printf '%s' "$slots_json" | jq -r '.[0].n_ctx // 0' 2>/dev/null)
            if (( ctx_total > 0 ))
            then
                local ctx_pct=$(( ctx_used * 100 / ctx_total ))
                local ctx_color=$C_Success
                (( ctx_pct >= 90 )) && ctx_color=$C_Error
                (( ctx_pct >= 75 && ctx_pct < 90 )) && ctx_color=$C_Warning
                __fRow "LLM CONTEXT" "${ctx_pct}% (${ctx_used}/${ctx_total} tokens)" "$ctx_color"
            fi
        fi
    else
        __fRow "LOCAL LLM" "OFFLINE" "$C_Dim"
    fi

    __fRow "WSL" "ACTIVE  ${WSL_DISTRO_NAME:-UNKNOWN}  ($(uname -r))" "$C_Success"
}


# __dashboard_oc_active_agents — render the ACTIVE AGENT list from the oc agent-use cache.
function __dashboard_oc_active_agents() {
    local line="$1"
    # Path is overridable so the staleness guard below can be driven from a
    # sandboxed fixture; the default is the live path, unchanged.
    local cache="${OC_AGENT_USE_FILE:-/dev/shm/oc_agent_use.txt}"
    local agent_use_out=""
    local cache_ttl=5
    local agent_use_age=""
    if [[ -f "$cache" ]]; then
        # If the cache exists but is stale, kick a background refresh
        # so subsequent renders get fresh data, but still read the
        # current cache for this render to avoid blocking the UI.
        local mtime
        # swallow-ok: a failed stat reads as mtime 0 — epoch — which the staleness check below treats as stale, kicking a refresh
        mtime=$(stat -c %Y "$cache" 2>/dev/null || echo 0)
        if (( $(date +%s) - mtime < 0 || $(date +%s) - mtime > cache_ttl )); then
            # `oc` is a shell function: it must run in a subshell, not via
            # `setsid`/an external command (which cannot see functions).
            # Tracked through __tac_track_bg_job so bash does not print a
            # "[n] Done <whole command>" notice over the next render.
            # swallow-ok: the trailing redirect only silences bash's async-spawn job notice; the inner &>/dev/null already discards the refresh output
            { ( oc agent-use >/dev/null 2>&1 ) &>/dev/null & } 2>/dev/null
            __tac_track_bg_job "$!"
        fi
        # swallow-ok: a vanished cache between the -f check and this read yields empty, which renders as "No data" below
        agent_use_out=$(cat "$cache" 2>/dev/null || true)
        # Sanitize output: remove control characters (except newlines) to prevent
        # terminal manipulation via ANSI escape sequences or other control codes.
        agent_use_out=$(printf '%s' "$agent_use_out" | tr -d '\000-\010\013-\037\177')
        # The 5s TTL above is enforced only as "kick a refresh"; the render
        # below happens either way, so a cache the refresh cannot keep up with
        # (or one nothing has refreshed for a day) used to read as live data.
        # Counted age from the same mtime, with a display bound well past the
        # TTL: `oc agent-use` walks the OpenClaw state and takes seconds, so a
        # few seconds past the TTL is a normal render, not staleness.
        agent_use_age=$(__cache_age_suffix "$cache" 60)
    else
        # Kick off a background refresh so the cache is populated for
        # subsequent renders, but do not block the dashboard render now.
        # `oc` is a shell function, so it must run in a subshell.
        # Tracked via __tac_track_bg_job so bash prints no job-control
        # notice for it (see §7).
        # swallow-ok: the trailing redirect only silences bash's async-spawn job notice; the inner &>/dev/null already discards the refresh output
        { ( oc agent-use >/dev/null 2>&1 ) &>/dev/null & } 2>/dev/null
        __tac_track_bg_job "$!"
    fi
    if [[ -z "$agent_use_out" ]]
    then
        __fRow "ACTIVE AGENT" "No data" "$C_Dim"
    else
        # Use __fRow to render the first agent on the same row as the
        # "ACTIVE AGENTS" label so the "::" alignment, colours and
        # right-border padding match other dashboard rows. Subsequent
        # agents are rendered with an empty label so their text lines up
        # under the value column.
        local first=1
        while IFS= read -r _l; do
            l=${_l%$'\r'}
            # Trim leading/trailing spaces and skip blank/header lines
            l=$(sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' <<< "$l")
            [[ -z "$l" ]] && continue
            [[ "$l" =~ ^ACTIVE[[:space:]]+AGENT ]] && continue
            [[ "$l" =~ ^ACTIVE[[:space:]]+AGENTS ]] && continue
            if (( first == 1 )); then
                # Normalise the row to "name: <stats>": split on the first
                # ": " the writer emits and re-join, so the agent name and
                # its stats render on the ACTIVE AGENT row.
                if [[ "$l" == *": "* ]]; then
                    # Split on the FIRST ": ". The writer emits
                    # "name: 42% (…) ⬆ … ⬇ …"; the old greedy ERE
                    # `^(.+?)[[:space:]]+([0-9].*)$` split at the last
                    # whitespace-digit and mangled every row.
                    name_part="${l%%: *}"
                    rest_part="${l#*: }"
                    name_part="${name_part%:}"
                    formatted="${name_part}: ${rest_part}"
                else
                    # No numeric suffix; just ensure trailing colon on name
                    formatted="$l"
                    [[ "$formatted" != *: ]] && formatted="${formatted}:"
                fi
                __fRow "ACTIVE AGENT" "$formatted" ""
                first=0
            else
                # Render subsequent agent lines without the " :: " label
                # but reserve the same label width so values align.
                # Use the same measurements as __fRow to preserve alignment.
                local val_width=$(( UIWidth - 20 ))
                # Split using the original line (preserve ANSI sequences in the
                # remainder so percent colouring is retained). Use __strip_ansi
                # only for width calculation below.
                if [[ "$l" == *": "* ]]; then
                    name_part="${l%%: *}"
                    rest_part="${l#*: }"
                    name_part="${name_part%:}"
                    # Apply colouring to the leading percent token in rest_part
                    if [[ "$rest_part" =~ ^([0-9]{1,3})% ]]; then
                        local pct_val="${BASH_REMATCH[1]}"
                        local pct_tok="${BASH_REMATCH[1]}%"
                        local pct_color
                        pct_color=$(__threshold_color "$pct_val")
                        rest_part="${rest_part/"$pct_tok"/"${pct_color}${pct_tok}${C_Reset}"}"
                    fi
                    formatted="${name_part}: ${rest_part}"
                else
                    formatted="$l"
                    [[ "$formatted" != *: ]] && formatted="${formatted}:"
                fi
                local clean_formatted
                __strip_ansi "$formatted" clean_formatted
                local val_pad=$(( val_width - ${#clean_formatted} ))
                (( val_pad < 0 )) && val_pad=0
                local v_pad_str=""; (( val_pad > 0 )) && printf -v v_pad_str '%*s' "$val_pad" ""
                local label_pad=""; printf -v label_pad '%*s' 12 ""
                printf '%s' "${C_BoxBg}║${C_Reset}"
                printf "  ${C_Dim}%s${C_Reset}" "$label_pad"
                # Reserve the same 4-character separator width as __fRow (" :: ")
                printf "    %s%s${C_BoxBg}║${C_Reset}\n" "$formatted" "$v_pad_str"
            fi
        done <<< "$agent_use_out"
        if (( first == 1 )); then
            __fRow "ACTIVE AGENT" "No data" "$C_Dim"
        fi
        # The block's freshness, as its own row (card CLAIMED-SUCCESS-WITNESS-001,
        # item 2).  Rendered only when the cache is past its display bound, so a
        # normal render is unchanged; when it appears, the agent list above is
        # an old snapshot and now says so instead of reading as current.
        if [[ -n "$agent_use_age" ]]
        then
            __fRow "AGENT AGE" "${agent_use_age# }" "$C_Warning"
        fi
    fi
}


# __dashboard_openclaw — the OpenClaw status block, dispatching to the active-agent list.
function __dashboard_openclaw() {
    local line="$1"
    printf '%s\n' "${C_BoxBg}╠${line}╣${C_Reset}"
    if [[ "$__TAC_OPENCLAW_OK" != "1" ]]; then
        # OpenClaw CLI not installed — show single status line
        __fRow "OPENCLAW" "[NOT INSTALLED]" "$C_Dim"
        __DASHBOARD_OC_ACTIVE=0
        return 0
    fi
    local oc_stat="OFFLINE"
    local oc_active=0
    __test_port "$OC_PORT" && { oc_stat="ONLINE"; oc_active=1; }

    local metrics
    _telemetry __get_oc_metrics
    metrics=$_telemetry_out
    local m_sess m_age m_ver
    IFS='|' read -r m_sess m_age m_ver <<< "$metrics"
    m_sess=${m_sess%$'\r'}; m_age=${m_age%$'\r'}; m_ver=${m_ver%$'\r'}

    local oc_color=$C_Error
    if [[ $oc_active == 1 ]]
    then
        oc_color=$C_Success
    fi
    __fRow "OPENCLAW" "[$oc_stat]  ${m_ver}" "$oc_color"

    local sess_color=$C_Dim
    local age_label=""
    if [[ "$m_sess" != "Querying..." && "$m_sess" =~ ^[0-9]+$ ]]
    then
        (( m_sess > 0 )) && sess_color=$C_Warning
        if [[ "$m_age" =~ ^[0-9]+$ ]] && (( m_age > 0 ))
        then
            age_label=" (cached ${m_age}s ago)"
        else
            age_label=" (live)"
        fi
    fi
    __fRow "SESSIONS" "${m_sess} Active${age_label}" "$sess_color"
    __DASHBOARD_OC_ACTIVE=$oc_active
    if [[ $oc_active == 1 ]]
    then
        __dashboard_oc_active_agents "$line"
    else
        __fRow "ACTIVE AGENT" "OFFLINE" "$C_Dim"
    fi
}


# __dashboard_cloaking — the CLOAKING row when a Python virtualenv is active.
function __dashboard_cloaking() {
    # "Cloaking" = active Python virtual environment isolation.
    # `${VIRTUAL_ENV:-}` and not `$VIRTUAL_ENV`: an unset VIRTUAL_ENV is the normal
    # state for a shell started outside a venv, and under `set -u` the bare form
    # aborts the whole render (measured 2026-09-23 while rendering this dashboard
    # from a test harness: "line 399: VIRTUAL_ENV: unbound variable" and no
    # dashboard at all).  Interactive shells do not set -u, which is why it went
    # unnoticed; `bin/tac-exec` deliberately does not either.
    if [[ -n "${VIRTUAL_ENV:-}" ]]
    then
        __fRow "CLOAKING" "ACTIVE ($(basename "$VIRTUAL_ENV"))" "$C_Success"
    fi
}


# __dashboard_git — the TARGET REPO / SEC STATUS rows.
function __dashboard_git() {
    local line="$1"
    local git_stat
    _telemetry __get_git
    git_stat=$_telemetry_out
    if [[ -n "$git_stat" ]]
    then
        printf '%s\n' "${C_BoxBg}╠${line}╣${C_Reset}"
        local g_branch g_sec
        IFS='|' read -r g_branch g_sec <<< "$git_stat"
        __fRow "TARGET REPO" "$g_branch" "$C_Warning"
        local sec_color=$C_Success
        if [[ "$g_sec" == "BREACHED" ]]
        then
            sec_color=$C_Error
        fi
        __fRow "SEC STATUS" "$g_sec" "$sec_color"
    fi
}


# __dashboard_footer — the command bar and the closing box border.
function __dashboard_footer() {
    local oc_active="$1" line="$2"
    local cmds_toggle
    if [[ $oc_active == 1 ]]
    then
        cmds_toggle="xo"
    else
        cmds_toggle="so"
    fi
    local cmds="up | ${cmds_toggle} | serve <n> | halt | chat: | commit | g | h | pwsh"
    local total_pad=$(( UIWidth - 2 - ${#cmds} ))
    local left_pad=$(( total_pad / 2 ))
    local right_pad=$(( total_pad - left_pad ))

    local l_cmd_pad=""; (( left_pad  > 0 )) && printf -v l_cmd_pad '%*s' "$left_pad"  ""
    local r_cmd_pad=""; (( right_pad > 0 )) && printf -v r_cmd_pad '%*s' "$right_pad" ""

    printf "${C_BoxBg}║%s${C_Dim}%s${C_Reset}%s${C_BoxBg}║${C_Reset}\n" "$l_cmd_pad" "$cmds" "$r_cmd_pad"

    printf '%s\n' "${C_BoxBg}╚${line}╝${C_Reset}"
}


# ---------------------------------------------------------------------------
# tactical_dashboard — Full-screen system status panel.
# ---------------------------------------------------------------------------
function tactical_dashboard() {
    command clear
    # Reset the background PID tracker. The getters run through `_telemetry`,
    # which runs them in this shell, so each background cache refresh's `$!` IS
    # appended to __TAC_BG_PIDS; clearing here drops the previous render's
    # (usually already-exited) PIDs before the new ones accumulate.
    __TAC_BG_PIDS=()
    local line; printf -v line '%*s' "$((UIWidth - 2))" ''; line="${line// /═}"

    __tac_header "TACTICAL DASHBOARD" "open" "$TACTICAL_PROFILE_VERSION"

    __DASHBOARD_OC_ACTIVE=0
    __dashboard_system_metrics "$line"
    __dashboard_gpu_llm "$line"
    __dashboard_openclaw "$line"
    __dashboard_cloaking
    __dashboard_git "$line"
    __dashboard_footer "$__DASHBOARD_OC_ACTIVE" "$line"
}

# ---------------------------------------------------------------------------
# bashrc_diagnose — Quick health check of the shell environment.
# Reports: bash version, profile version, shell options, key paths, loaded
# functions count, and basic sanity checks.
# ---------------------------------------------------------------------------
function bashrc_diagnose() {
    echo "=== Tactical Console Diagnostics ==="
    echo "Profile version : ${TACTICAL_PROFILE_VERSION:-unknown}"
    echo "Bash version    : ${BASH_VERSION}"
    echo "Shell           : $SHELL"
    echo "Term            : ${TERM:-unset}"
    echo "Interactive     : $(case $- in (*i*) echo yes;; (*) echo no;; esac)"
    local _login_shell
    if shopt -q login_shell
    then
        _login_shell="yes"
    else
        _login_shell="no"
    fi
    echo "Login shell     : $_login_shell"
    echo ""
    echo "=== Key Paths ==="
    echo "AI_STORAGE_ROOT : ${AI_STORAGE_ROOT:-unset}"
    if [[ "$__TAC_OPENCLAW_OK" == "1" ]]; then
        echo "OC_ROOT         : ${OC_ROOT:-unset}"
    else
        echo "OC_ROOT         : (OpenClaw not installed)"
    fi
    echo "LLAMA_ROOT      : ${LLAMA_ROOT:-unset}"
    echo "LLM_REGISTRY    : ${LLM_REGISTRY:-unset}"
    echo "TAC_CACHE_DIR   : ${TAC_CACHE_DIR:-unset}"
    echo ""
    echo "=== Tool Availability ==="
    local tools=(git jq curl nvidia-smi openclaw gog python3 node npm)
    for t in "${tools[@]}"
    do
        if command -v "$t" >/dev/null 2>&1
        then
            local tool_path
            tool_path=$(command -v "$t")
            # Special handling for openclaw — check if functional, not just in PATH
            if [[ "$t" == "openclaw" ]]; then
                if [[ "$__TAC_OPENCLAW_OK" == "1" ]]; then
                    echo "  $t : $tool_path"
                else
                    echo "  $t : $tool_path (NOT FUNCTIONAL)"
                fi
            elif [[ "$t" == "gog" ]]; then
                if [[ "$__TAC_GOG_OK" == "1" ]]; then
                    echo "  $t : $tool_path"
                else
                    echo "  $t : $tool_path (NOT FUNCTIONAL)"
                fi
            else
                echo "  $t : $tool_path"
            fi
        else
            echo "  $t : NOT FOUND"
        fi
    done
    echo ""
    echo "=== Function Count ==="
    echo "  Public  : $(declare -F | grep -cv ' __')"
    echo "  Private : $(declare -F | grep -c ' __')"
    echo ""
    echo "=== ShellCheck ==="
    if command -v shellcheck >/dev/null 2>&1
    then
        local src="$TACTICAL_REPO_ROOT/tactical-console.bashrc"
        local sc_count
        # swallow-ok: shellcheck absent mid-pipe or a clean file yields 0 findings — grep -c prints 0 either way
        sc_count=$(shellcheck -s bash "$src" 2>&1 | grep -c '^In ' || true)
        echo "  Findings: $sc_count"
    else
        echo "  shellcheck not installed"
    fi
}

# ---------------------------------------------------------------------------
# bashrc_dryrun — Source the profile in a subshell to check for errors
# without affecting the current session.
# ---------------------------------------------------------------------------
function bashrc_dryrun() {
    local src="$TACTICAL_REPO_ROOT/tactical-console.bashrc"
    echo "Dry-run: sourcing $src in a subshell..."
    if bash -n "$src" 2>&1
    then
        echo "${C_Success}PASS${C_Reset} — No syntax errors."
    else
        echo "${C_Error}FAIL${C_Reset} — Syntax errors detected above."
        return 1
    fi
}

# ---------------------------------------------------------------------------
# tactical_help — Full-screen help index with all commands documented.
# ---------------------------------------------------------------------------
function tactical_help() {
    command clear
    __tac_header "HELP INDEX" "open" "$TACTICAL_PROFILE_VERSION"

    # First section: rendered without leading divider (header already drew one).
    # Uses a manual centred title instead of __hSection to avoid the ╠═══╣ divider.
    local __iw=$((UIWidth - 2))
    local __title="SYSTEM"
    local __pl=$(( (__iw - ${#__title}) / 2 ))
    local __pr=$(( __iw - ${#__title} - __pl ))
    local __ls=""; (( __pl > 0 )) && printf -v __ls '%*s' "$__pl" ""
    local __rs=""; (( __pr > 0 )) && printf -v __rs '%*s' "$__pr" ""
    printf "${C_BoxBg}║${C_Reset}${C_Warning}%s%s%s${C_Reset}${C_BoxBg}║${C_Reset}\n" "$__ls" "$__title" "$__rs"
    __hRow "m" "Open Tactical Dashboard with live system stats"
    __hRow "h" "Display this command reference"
    __hRow "contextual-help" "Show commands for the current context (auto)"
    __hRow "up" "Run 20-step system maintenance"
    __hRow "sysinfo" "One-line summary: CPU, RAM, disk, GPU"
    __hRow "get-ip" "Show WSL and WAN IP addresses"
    __hRow "cls" "Clear screen"
    __hRow "reload" "Full profile reload"
    __hRow "cpwd" "Copy working directory to Windows clipboard"
    __hRow "cl" "Deep cleanup (apt, brew, journal, docker, npm)"
    __hRow "cl --light" "Light cleanup (python cache only)"
    __hRow "cl --report" "Show cleanup report (no deletion)"
    __hRow "logtrim" "Trim logs over 1MB to last 1000 lines"
    __hRow "oedit" "Open tactical-console.bashrc in VS Code"
    __hRow "code <path>" "Open any file or directory in VS Code"
    __hRow "pwsh" "PowerShell 7 (Linux native; shared profile via OneDrive symlink)"
    __hRow "wsl-up" "Update WSL kernel and Microsoft distribution"

    # OpenClaw sections — only shown if openclaw CLI is installed AND functional
    if [[ "$__TAC_OPENCLAW_OK" == "1" ]]; then
        __hSection "OPENCLAW — GATEWAY"
        __hRow "so" "Start the OpenClaw gateway"
        __hRow "xo" "Stop the OpenClaw gateway"
        __hRow "oc restart" "Full gateway restart"
        __hRow "oc restart-check" "Can WSL restart now? (0 safe, 1 not safe, 2 unknown)"
        __hRow "oc gs" "Gateway deep health probe"
        __hRow "status" "Quick OpenClaw status"
        __hRow "oc status" "Full gateway status --all"
        __hRow "oc health" "Gateway health probe"
        __hRow "oc tail" "Live-tail gateway logs (Ctrl-C)"
        __hRow "oc v" "Print OpenClaw CLI version"
        __hRow "oc update" "Update OpenClaw CLI"
        __hRow "oc tui" "Launch OpenClaw TUI"
        __hRow "ocui" "Open OpenClaw Control UI in browser"
        __hRow "triage" "OpenClaw diagnostics handoff (Qwen Code agent)"

        __hSection "OPENCLAW — AGENTS & SESSIONS"
        __hRow "os" "List active sessions"
        __hRow "oa" "Show registered agents"
        __hRow "oc start" "Dispatch agent turn (--message)"
        __hRow "oc stop" "Delete agent by ID"
        __hRow "oc mem-index" "Rebuild vector memory index"
        __hRow "oc memory-search" "Semantic memory search"
        __hRow "oc purge" "Reset sessions; names its driving lane, skips it"
        __hRow "occhat [sessionKey]" "Open chat page for a session in browser"

        __hSection "OPENCLAW — CONFIG & LOGS"
        __hRow "oc conf" "Open openclaw.json in VS Code"
        __hRow "oc config" "Read/write config keys (get|set)"
        __hRow "oc env" "Show OpenClaw environment vars"
        __hRow "oc keys" "List Windows API keys bridged"
        __hRow "oc ms" "List provider endpoints and keys"
        __hRow "oc doc-fix" "Run doctor --fix in a Gateway window"
        __hRow "oc logs" "Open runtime log in VS Code"
        __hRow "le" "40-line log tail"
        __hRow "lo" "120-line full log"
        __hRow "lc" "Clear all logs"
        __hRow "oc log-dir" "Change to logs folder"
        __hRow "oc sec" "Deep security audit"
        __hRow "oc docs" "Search documentation"
        __hRow "oc cache-clear" "Clear /dev/shm telemetry caches"
        __hRow "oc diag" "5-point health check"
        __hRow "oc doctor-local" "Validate gateway + llama.cpp"
        __hRow "oc failover" "Cloud LLM fallback (on|off)"
        __hRow "oc refresh-keys" "Re-import keys; sync SecretRefs"
        __hRow "oc rotate-secrets" "Rotate exposed secrets"
        __hRow "oc export-keys-nas" "Export bridged API keys to the NAS"

        __hSection "OPENCLAW — DATA & EXTENSIONS"
        __hRow "oc wk" "Change to workspace"
        __hRow "oc root" "Change to root config"
        __hRow "oc backup" "Snapshot workspace + agents"
        __hRow "oc restore" "Restore from backup ZIP"
        __hRow "oc cron" "Manage scheduled tasks"
        __hRow "oc skills" "Show skill modules"
        __hRow "oc plugins" "Manage plugins"
        __hRow "oc-plugin-update [id|--all]" "Report path-installed plugin status (all retired)"
        __hRow "oc usage" "Token/cost stats (7d)"
        __hRow "oc channels" "Messaging channels"
        __hRow "oc browser" "Headless browser"
        __hRow "oc nodes" "Compute nodes"
        __hRow "oc sandbox" "Code sandboxes"
        __hRow "wacli" "WhatsApp CLI wrapper (auto-injects --store)"

        __hSection "OPENCLAW — LLM INTEGRATION"
        __hRow "oc local-llm" "Register local llama.cpp"
        __hRow "oc sync-models" "Refresh the hosted model catalog"

        __hSection "OPENCLAW — TOOLS"
        __hRow "oc g" "Launch operational graph browser (overview/topics/files/semantic/raw)"
        __hRow "oc unittest" "Run OpenClaw structural + protocol tests"
    fi

    # gog section — only shown if gog CLI is installed AND functional
    if [[ "$__TAC_GOG_OK" == "1" ]]; then
        __hSection "GOG — GOOGLE CLI"
        __hRow "gog-status" "Show auth/config status and accounts"
        __hRow "gog-login <email>" "Authorize and store refresh token"
        __hRow "gog-logout <email>" "Remove stored credentials"
        __hRow "gog-version" "Print gog version"
        __hRow "gog-help" "Show full gog help reference"
        __hRow "gog <command>" "Run gog commands directly"
    fi

    __hSection "LLM — MODEL MANAGEMENT"
    __hRow "wake" "Lock GPU persistence mode"
    __hRow "llm-build [--quick] [--no-pull]" "Build/rebuild llama-server with CUDA from source (see docs/llm.md)"
    __hRow "llama-box [--check]" "Place this box's llama.cpp setup into its checkout (tools/llama-box)"
    __hRow "gpu-status" "NVIDIA GPU: util, VRAM, temp"
    __hRow "gpu-check" "Quick CUDA verification"
    __hRow "llmconf" "Open models.conf in VS Code"
    __hRow "model scan" "Scan and register models"
    __hRow "model list" "Show model registry"
    __hRow "model default [N]" "Show/set default model"
    __hRow "model use N" "Start model #N"
    __hRow "model stop" "Stop llama-server"
    __hRow "model status" "Show running models"
    __hRow "model lanes" "Per-lane prompt-cache hit rate"
    __hRow "model doctor" "Validate setup"
    __hRow "model ctx-check" "Check the observed context profile"
    __hRow "model recommend" "Rank models for VRAM"
    __hRow "model-recommend [use-case]" "Recommend models by use case"
    __hRow "model info N" "Show model #N details"
    __hRow "model autotune N" "Tune no-oom/max-ctx/max-tps profile"
    __hRow "model bench [MODEL...]" "Benchmark all or selected models"
    __hRow "model bench-diff" "Compare benchmark runs"
    __hRow "model bench-compare" "Alias for bench-diff"
    __hRow "model bench-latest" "Show the newest saved benchmark"
    __hRow "model bench-trend" "Compare latest TPS vs baseline"
    __hRow "model bench-history" "Summarise benchmarks"
    __hRow "model delete N" "Delete model #N"
    __hRow "model archive N" "Archive model #N"
    __hRow "model download" "Download from HuggingFace"
    __hRow "model register-trained" "Register a trained model with eval provenance"
    __hRow "serve N" "Alias for model use N"
    __hRow "halt" "Stop llama-server"
    __hRow "mlogs" "Open llama-server log"
    __hRow "model tp-quota" "Check Token Plan quota & reset time"
    __hRow "tpq" "Alias for model tp-quota"
    __hRow "burn" "Token stress test (~1300)"
    __hRow "docs-sync" "Check README drift"

    __hSection "LLM — CHAT & EXPLAIN"
    __hRow "chat: [msg]" "Interactive chat session"
    __hRow "chat-context" "Load file as context"
    __hRow "chat-pipe" "Pipe stdout as context"
    __hRow "explain" "Explain last command"
    __hRow "wtf [topic]" "Interactive explainer"

    __hSection "GIT & PROJECTS"
    __hRow "mkproj <n>" "Scaffold Python project"
    __hRow "inv" "Enter investigator project and run its CLI"
    __hRow "commit: <msg>" "Commit with message"
    __hRow "commit" "Auto-commit + push"
    __hRow "cop" "Copilot CLI session"
    __hRow "?? <prompt>" "One-shot Copilot prompt"
    __hRow "cop-ask <msg>" "Non-interactive prompt"
    __hRow "cop-init" "Generate instructions.md"

    __hSection "DIAGNOSTICS"
    __hRow "bashrc_diagnose" "Health check"
    __hRow "bashrc_dryrun" "Syntax-check profile"
    __hRow "unittest" "Run repo unit/integration tests (BATS + pytest)"

    __tac_footer
}

# ---------------------------------------------------------------------------
# contextual-help — Show relevant commands based on current context.
# Usage: contextual-help [auto|llm-active|python-dev|git-active|general]
# Auto-detects context if no argument provided.
# ---------------------------------------------------------------------------
function contextual-help() {
    local context="${1:-auto}"

    # Auto-detect context
    if [[ "$context" == "auto" ]]
    then
        if __llm_server_running
        then
            context="llm-active"
        elif [[ -n "${VIRTUAL_ENV:-}" ]]
        then
            context="python-dev"
        elif git rev-parse --is-inside-work-tree >/dev/null 2>&1
        then
            context="git-active"
        else
            context="general"
        fi
    fi

    command clear
    __tac_header "CONTEXTUAL HELP: ${context}" "open"

    case "$context" in
        llm-active)
            __hRow "burn" "Send ~1300 token stress test, measure live TPS"
            __hRow "model stop" "Stop the currently active llama-server"
            __hRow "gpu-status" "Check GPU utilization, VRAM, temperature"
            __hRow "mlogs" "View llama-server runtime logs in VS Code"
            __hRow "chat:" "Start interactive chat with active model"
            __hRow "model bench [MODEL...]" "Benchmark selected models"
            __tac_info "Tip" "Use 'model status' to see active model details" "$C_Dim"
            ;;
        python-dev)
            __hRow "deactivate" "Exit the current virtual environment"
            __hRow "pytest" "Run Python tests in current directory"
            __hRow "pip list" "Show installed packages in venv"
            __hRow "cl" "Clean python cache files (.pyc, __pycache__)"
            __hRow "mkproj <n>" "Scaffold new Python project with tests"
            __tac_info "Tip" "Virtual env auto-activates on cd into project" "$C_Dim"
            ;;
        git-active)
            __hRow "commit_auto" "AI-generated commit message from diff"
            __hRow "commit_deploy" "Commit with your message and push"
            __hRow "git status" "Show working tree and staging status"
            __hRow "git diff" "Show unstaged and staged changes"
            __hRow "cop" "Launch GitHub Copilot CLI session"
            __tac_info "Tip" "Use 'commit' for LLM-generated commit messages" "$C_Dim"
            ;;
        general|*)
            __hRow "m" "Open tactical dashboard with live system stats"
            __hRow "h" "Show full command reference (this is extended help)"
            __hRow "so" "Start OpenClaw gateway and local LLM"
            __hRow "model use N" "Start model #N with optimal settings"
            __hRow "up" "Run 20-step maintenance and health checks"
            __tac_info "Tip" "Run 'h' for full command index" "$C_Dim"
            ;;
    esac

    __tac_footer
}

# end of file

# end of file marker
