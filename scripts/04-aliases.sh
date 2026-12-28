# shellcheck shell=bash
# ─── Module: 04-aliases ───────────────────────────────────────────────────────
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# TACTICAL_PROFILE_VERSION auto-computes from the sum of all module versions.
# Module Version: 43
#   v43 (2026-12-28): document OpenClaw-not-installed return 127 code (§18.3 9.7).
#   v42 (2026-12-28): expand single-line for loop in cost underline (§18.3 4.2.6).
#   v41 (2026-12-22): classified 8 silent swallows.
#   v40 (2026-12-11): `hf download` lands at the store's `<model>/<QUANT>/` convention
#     (Wayne's rule), derived ONCE by tools/hf_local.py and used by this wrapper,
#     `model download` and llm-pull.  A target that cannot be named (a bare repo, two
#     --include globs, mixed quants, a name with no quant token) is REFUSED with the
#     reason instead of writing the hub-cache layout; an explicit --local-dir is still
#     honoured untouched.  Gated repos are pointed at `hf auth login`.
#   v39 (2026-11-11): one canonical version line; the historical entries below
#     are changelog only, so the loader sums this file once (inspection 13.4.3).
#   v38 (2026-11-10): removed deprecated fgrep/egrep aliases (use grep -F / grep -E).
#   v37 (2026-11-05): a repo-relative GGUF path (`Q2_0/x.gguf`) is routed through
#   llm-pull too.  `--local-dir` recreates the repo's directory, so the file landed
#   nested and `model scan` could not see it — measured completing a 2-part set where
#   only part 1 was visible at the store root.
#   v36 (2026-11-05): `hf download` is wrapped so a GGUF lands flat in the model store.
#   An --include glob is routed through llm-pull, and a bare repo download warns before
#   hf writes the nested hub-cache layout.
#   v34 (2026-11-01): the ocms ownership note no longer says it aliases oc-sync-models.
# ==============================================================================
# 4. ALIAS DEFINITIONS & SHORTCUTS
# ==============================================================================
# @modular-section: aliases
# @depends: constants
# @exports: code, oedit, llmconf, oclogs, le, lo, ocui, occhat, occonf, os, oa, ocstat,
#   ocgs, ocv, status, cop, cop-ask, cop-init, m, h, hf (plus standard shell aliases)
#   Note: owk → 'oc wk', ologs → 'oc log-dir'
#   m and h are the dashboard/help shorthands (tactical_dashboard, tactical_help).
#   They were missing from this list until 2026-09-23, while
#   docs/contracts/command-contracts.yaml already had a contract for each — the
#   derived command surface could not see them, so the contract named a command
#   nothing declared. See .agents/decisions/m-h-scope-interactive.md: they are
#   aliases, so they resolve in the interactive shell only (tac-exec m does not).

# __os_fetch_cached — Fetch JSON with TTL cache.
# Reads cache if fresh (<cache_ttl seconds); otherwise runs the supplied command
# (passed as separate tokens after the first two arguments), validates JSON,
# writes cache, and returns the result. No eval — command tokens are passed
# directly to the shell via "$@".
function __os_fetch_cached() {
    local cache_file="$1" cache_ttl="$2"
    shift 2
    if [[ -f "$cache_file" ]]; then
        local _now _mtime
        _now=$(date +%s)
        # swallow-ok: the file was just seen to exist; a failed stat reads as mtime 0, i.e. stale — a cache miss, not an error
        _mtime=$(stat -c %Y "$cache_file" 2>/dev/null || echo 0)
        if (( _now - _mtime >= 0 && _now - _mtime < cache_ttl )); then
            cat "$cache_file"; return 0
        fi
    fi
    local _result
    # The wrapped command is a JSON probe; empty output is its "no data yet" result,
    # which the caller tests for on the next line.
    # swallow-ok: a probe's empty output is the documented result, not a failure.
    _result=$("$@" 2>/dev/null) || true
    # swallow-ok: jq rejecting non-JSON output IS the validation working — the result is still returned, just not cached
    if [[ -n "$_result" ]] && jq empty <<< "$_result" 2>/dev/null; then
        # Atomic write: readers must never observe a truncated cache file.
        printf '%s' "$_result" > "${cache_file}.$$" && mv -f "${cache_file}.$$" "$cache_file"
    fi
    printf '%s' "$_result"
}

# ---- Core OS Aliases ----
alias ls='ls --color=auto'
alias grep='grep --color=auto'
alias ll='ls -alF'
alias la='ls -A'
alias l='ls -CF'

# ---- Tactical UI & Navigation ----
alias h='tactical_help'
alias cls='clear_tactical'
alias c='clear_tactical'
alias reload='command clear; exec bash'
alias m='tactical_dashboard'
alias cpwd='copy_path'

# unittest — Run all unit tests via pytest/BATS bridge.
# Passes through to the ubuntu-console runner; detects repo-specific entrypoints.
function unittest() {
    local repo_root
    # git is absent, or PWD is outside a repository, in normal use — the empty
    # result is branched on below rather than reported as an error.
    # swallow-ok: "not in a git repo" is an expected state, not a swallowed failure.
    repo_root=$(git -C "${PWD:-.}" rev-parse --show-toplevel 2>/dev/null || true)

    if [[ -n "$repo_root" && "$repo_root" != "$TACTICAL_REPO_ROOT" ]]; then
        # Running in a different repo — check for repo-specific runner
        if [[ -x "$repo_root/unittest" ]]; then
            command "$repo_root/unittest" "$@"; return $?
        fi
        if [[ -x "$repo_root/.venv/bin/investigator" ]]; then
            command "$repo_root/.venv/bin/investigator" unittest "$@"; return $?
        fi
    fi

    command "$TACTICAL_REPO_ROOT/tools/run-tests.sh" "$@"
}

# g — Shortcut for 'oc g' (launch knowledge graph server).
alias g='oc g'

# triage — OpenClaw diagnostics handoff, defaulting to the Qwen Code agent.
# Qwen Code is already DeepSeek-backed (see ~/.qwen/settings.json), so this is the
# cheap, supervised repair path. Escalate a hard install repair to the native
# Codex CLI on OpenAI by bypassing the alias entirely:
#   openclaw triage --agent codex
# (Unattended/automatic repair ignores this: it uses the embedded agent, then
#  Codex/Claude only, and cannot be pointed at Qwen.)
alias triage='openclaw triage --agent qwen'

# ---- Dev Tools & VS Code Wrappers (lazy-resolved — no pwsh hit at shell start) ----
# Path resolution is centralised in __resolve_vscode_bin (§1).
# Single-file wrappers (oedit, llmconf, etc.) use __vsc_open (§5).
# code() passes raw args and skips __vsc_open to support multi-arg/folder usage.
function code() {
    __resolve_vscode_bin
    if [[ -z "${VSCODE_BIN:-}" || ! -x "$VSCODE_BIN" ]]
    then
        __tac_info "VS Code" "[NOT FOUND]" "$C_Error"
        return 1
    fi
    "$VSCODE_BIN" "$@"
}
# oedit — Open tactical-console.bashrc in VS Code for editing.
function oedit() {
    __vsc_open "$TACTICAL_REPO_ROOT/tactical-console.bashrc" "VS Code opened... (run 'reload' to apply changes)"
}
# llmconf — Open the LLM model registry config in VS Code.
function llmconf() {
    __vsc_open "$LLM_REGISTRY"
}
# oclogs — Open the OpenClaw temporary log file in VS Code.
function oclogs() {
    __vsc_open "$OC_TMP_LOG"
}
# __oc_journal_tail — Shared helper for le/lo.
# Usage: __oc_journal_tail <lines> <invert:0|1>
function __oc_journal_tail() {
    local _lines="$1" _invert="$2"
    local _pat
    local _marker_file="${OC_ROOT:-$HOME/.openclaw}/state/console-log-clear.epoch"
    local _since_arg=()
    _pat='\berror\b|\bfailed\b|\bfailovererror\b|\btimeout\b|\btimed out\b|\bunauthorized\b|\bsecurity warning\b|\bexception\b|\btraceback\b|\bconnection error\b|\bpassword_missing\b|\bcode=1008\b|\b404 No models\b|\b503 Loading model\b|\bmodel_not_found\b|\bcontext overflow\b|\brequires target <E\.164\|group JID>\b|\bMCP server connection timed out\b'
    if [[ -r "$_marker_file" ]]; then
        local _epoch
        _epoch=$(tr -dc '0-9' < "$_marker_file")
        if [[ -n "$_epoch" ]]; then
            _since_arg=(--since "@$_epoch")
        fi
    fi
    local _grep_flag="-Ei"
    [[ "$_invert" == "1" ]] && _grep_flag="-Eiv"
    journalctl --user -u openclaw-gateway.service --no-pager "${_since_arg[@]}" -n 300 --output=cat 2>&1 \
        | grep "$_grep_flag" "$_pat" \
        | tail -n "$_lines"
    return "${PIPESTATUS[0]}"
}
# le — Show the last 40 lines of the OpenClaw gateway journal (errors only).
function le() { __oc_journal_tail 40 0; }
# lo — Show the last 120 lines of the OpenClaw gateway journal (non-errors).
function lo() { __oc_journal_tail 120 1; }
# __oc_open_local_url — Open a local OpenClaw URL in the default browser.
# Uses 127.0.0.1 to avoid browser HTTPS-first upgrades on localhost.
function __oc_open_local_url() {
    local url="$1"

    if [[ -z "$url" || "$url" != http://127.0.0.1:* ]]; then
        __tac_info "OpenClaw" "[REFUSING NON-LOCAL URL]" "$C_Error"
        return 1
    fi

    if command -v wslview >/dev/null 2>&1; then
        wslview "$url" >/dev/null 2>&1 && return 0
    fi
    if command -v xdg-open >/dev/null 2>&1; then
        xdg-open "$url" >/dev/null 2>&1 && return 0
    fi

    printf '%s\n' "$url"
    return 0
}

# ocui — Open OpenClaw Control UI on the loopback IPv4 URL.
function ocui() {
    local _port="${OC_PORT:-18789}"
    __oc_open_local_url "http://127.0.0.1:${_port}/?gatewayUrl=ws%3A%2F%2F127.0.0.1%3A${_port}"
}

# occhat — Open the chat page with a target session.
# Usage: occhat [sessionKey]
# Example: occhat agent:hal:main
function occhat() {
    local _port="${OC_PORT:-18789}"
    local _session="${1:-agent:hal:main}"
    local _encoded_session

    _encoded_session="${_session//:/%3A}"
    __oc_open_local_url "http://127.0.0.1:${_port}/chat?gatewayUrl=ws%3A%2F%2F127.0.0.1%3A${_port}&session=${_encoded_session}"
}
# occonf — Open the OpenClaw config (openclaw.json) in VS Code.
# In read mode (TAC_READ_MODE=1): outputs config content instead.
function occonf() {
    if [[ "${TAC_READ_MODE:-}" == "1" ]]
    then
        if [[ -f "$OC_ROOT/openclaw.json" ]]
        then
            printf '%s\n' "=== $OC_ROOT/openclaw.json ==="
            cat "$OC_ROOT/openclaw.json"
        else
            __tac_info "Config" "[NOT FOUND: $OC_ROOT/openclaw.json]" "$C_Warning"
        fi
        return 0
    fi
    if [[ -f "$OC_ROOT/openclaw.json" ]]; then
        __vsc_open "$OC_ROOT/openclaw.json"
    else
        __tac_info "Config" "[NOT FOUND - $OC_ROOT/openclaw.json]" "$C_Warning"
    fi
}

# ---- Git Shortcuts ----
# commit: <msg> — git add + commit with YOUR message + push
# commit        — git add + commit with LLM-generated message + push
alias 'commit:'='commit_deploy'
alias commit='commit_auto'

# ---- OpenClaw Shortcuts (functions defined in §9) ----
# Wrapper: strip the leading blank line that openclaw always prints.
# Skip filtering for interactive/redirected commands to avoid breaking TTY.
# Does a live check for openclaw CLI availability.
function openclaw() {
    # Use cached install check (set at profile load time) — avoids forking openclaw --version
    if [[ "$__TAC_OPENCLAW_OK" != "1" ]]; then
        __tac_info "OpenClaw" "[NOT INSTALLED]" "$C_Warning"
        return 127  # 127 = openclaw CLI not installed
    fi
    if [[ -t 1 ]] && [[ "$1" != "tui" && "$1" != "logs" ]]
    then
        command openclaw "$@" | sed '1{/^$/d}'
        # Propagate the CLI's status, not sed's (no pipefail is set in the profile).
        return "${PIPESTATUS[0]}"
    else
        command openclaw "$@"
    fi
}

# os — List OpenClaw sessions (all agents) with missing agents highlighted.
# Shows session names/labels and highlights agents without active sessions.
# Optimized: Uses cached data with TTL, combines jq calls, minimizes API calls.
function os() {
    export OPENCLAW_TOKEN="${OPENCLAW_TOKEN:-}"

    if [[ "$__TAC_OPENCLAW_OK" != "1" ]]; then
        __tac_info "OpenClaw" "[NOT INSTALLED]" "$C_Error"
        return 1
    fi

    local agent_cache="$TAC_CACHE_DIR/oc_agents.json"
    local session_cache="$TAC_CACHE_DIR/oc_sessions.json"
    local cache_ttl=5  # seconds

    # Fetch cached or live JSON (single helper eliminates duplication)
    local sessions_json agents_json
    sessions_json=$(__os_fetch_cached "$session_cache" "$cache_ttl" openclaw sessions --all-agents --json)
    [[ -z "$sessions_json" ]] && sessions_json=$(__os_fetch_cached "$session_cache" "$cache_ttl" openclaw sessions --json)
    agents_json=$(__os_fetch_cached "$agent_cache" "$cache_ttl" openclaw agents list --json)
    [[ -z "$agents_json" ]] && agents_json=$(__os_fetch_cached "$agent_cache" "$cache_ttl" openclaw agents --json)

    # Single jq call to extract all session data at once, sorted by agent name then age (youngest first)
    # Tokens column: input/output right-aligned to 11 chars, then percentage in parens
    local session_data
    # swallow-ok: malformed CLI JSON yields no rows; the header and counts below render the empty case
    session_data=$(printf '%s' "$sessions_json" | jq -r 2>/dev/null '
        (if type=="array" then . elif (.sessions?) then .sessions elif (.items?) then .items else . end)
        | .[]? | [
            (.agentId // .agent_id // .agent // "unknown"),
            (.sessionId // .id // "unknown"),
            (.key // .sessionId // .id // "unknown"),
            (.ageMs // .age // 0 | tostring),
            (.model // .modelName // "unknown"),
            ((.inputTokens // 0 | tostring) + "/" + (.outputTokens // 0 | tostring)) as $nums |
            (((.inputTokens // 0) + (.outputTokens // 0)) * 100 / (.contextTokens // 131072 | if . == 0 then 1 else . end) | floor | tostring) as $pct |
            (($nums | " " * (11 - length)) + $nums) + " (" + $pct + "%)"
          ] | @tsv' | sort -t$'\t' -k1,1f -k4,4n)

    # Count sessions and get agent list from session_data
    local session_count=0 store_count=0 agents_list=""
    if [[ -n "$session_data" ]]; then
        session_count=$(wc -l <<< "$session_data")
        store_count=$(awk -F'\t' '{print $1}' <<< "$session_data" | sort -u | wc -l)
        agents_list=$(awk -F'\t' '{print $1}' <<< "$session_data" | sort -u | paste -sd',' | sed 's/,/, /g')
    fi

    # Build agent id -> name mapping (single jq call)
    local -A agent_names
    while IFS=$'\t' read -r _id _name; do
        [[ -n "$_id" ]] && agent_names["$_id"]="$_name"
    # swallow-ok: malformed agents JSON yields an empty name map; sessions still print with raw ids
    done < <(printf '%s' "$agents_json" | jq -r 2>/dev/null '
        (if type=="array" then . elif (.agents? or .items?) then (.agents // .items) else . end)
        | map({ id: (.id // .agent_id // .slug // .key // .name),
                name: (.identityName // .identity_name // .name // .display_name // .id) })
        | unique_by(.id)
        | .[]? | "\(.id)\t\(.name)"')

    # Build session key -> label, cost, status mapping from sessions.json files
    # in a single `jq -s` pass (not one jq per file — the N+1 pattern the
    # telemetry module already replaced).
    local -A session_labels session_costs session_statuses
    while IFS='|' read -r _skey _label _cost _status; do
        [[ -n "$_skey" ]] || continue
        session_labels["$_skey"]="$_label"
        session_costs["$_skey"]="$_cost"
        session_statuses["$_skey"]="$_status"
    # swallow-ok: agents with no sessions.json (or no agents at all) leave the glob unmatched; the empty map just means no labels
    done < <(jq -sr 2>/dev/null '.[] | to_entries[]
        | [.key, (.value.label // "N/A"), (.value.estimatedCostUsd // 0), (.value.status // "unknown")]
        | join("|")' "$OC_AGENTS"/*/sessions/sessions.json)

    # Build set of agents with sessions
    local -A agents_with_sessions
    while IFS=$'\t' read -r _agent_id _rest; do
        [[ -n "$_agent_id" ]] && agents_with_sessions["$_agent_id"]=1
    done < <(printf '%s\n' "$session_data" | cut -f1)

    # Header
    if [[ -n "$agents_list" && "$store_count" != "0" ]]; then
        printf '%s\n' "${C_Highlight}${store_count} Agent session stores: ${agents_list}${C_Reset}"
    else
        printf '%s\n' "${C_Dim}0 Agent session stores: (none)${C_Reset}"
    fi
    printf '\n%s\n' "${C_Highlight}${session_count} Sessions:${C_Reset}"

    # Print sessions table header with underline
    if (( session_count > 0 )); then
        # Column widths, kept in one place: used by the row format below and by
        # the total-cost footer offset, which must line up with the Cost column.
        local w_agent=12 w_label=40 w_key=25 w_age=9 w_model=14 w_tokens=22
        local cost_col=$(( w_agent + w_label + w_key + w_age + w_model + w_tokens + 6 * 3 ))
        printf '\n%s\n' "${C_Dim}Agent          Label                                      Key                         Age         Model            Tokens      (ctx %)      Cost    Status  ${C_Reset}"
        printf '%s\n' "${C_Dim}────────────   ────────────────────────────────────────   ─────────────────────────   ─────────   ──────────────   ─────────────────────   ──────   ────────${C_Reset}"

        # Parse and display sessions
        local total_cost=0
        while IFS=$'\t' read -r agent session_id key age_ms model tokens; do
            local agent_name="${agent_names[$agent]:-$agent}"
            local session_label="${session_labels[$key]:-}"
            local session_cost="${session_costs[$key]:-0}"
            local session_status="${session_statuses[$key]:-unknown}"
            # Convert ageMs to human-readable format
            local age_str
            if [[ "$age_ms" =~ ^[0-9]+$ ]]; then
                local age_sec=$((age_ms / 1000))
                if (( age_sec < 60 )); then
                    age_str="${age_sec}s ago"
                elif (( age_sec < 3600 )); then
                    age_str="$((age_sec / 60))m ago"
                elif (( age_sec < 86400 )); then
                    age_str="$((age_sec / 3600))h ago"
                else
                    age_str="$((age_sec / 86400))d ago"
                fi
            else
                age_str="$age_ms"
            fi
            # Use label if set, otherwise show session ID
            local display_label="${session_label:-${session_id:0:10}}"
            # Format cost (round to 2 decimal places)
            local cost_str
            if [[ "$session_cost" =~ ^[0-9]*\.[0-9]+$ ]]; then
                cost_str=$(printf '$%.2f' "$session_cost")
            else
                cost_str="\$0.00"
            fi
            # Truncate/pad fields for display (widths shared with the footer).
            printf '%-*s   %-*s   %-*s   %-*s   %-*s   %-*s   %-6s   %s\n' \
                "$w_agent" "${agent_name:0:$w_agent}" \
                "$w_label" "${display_label:0:$w_label}" \
                "$w_key" "${key:0:$w_key}" \
                "$w_age" "${age_str:0:$w_age}" \
                "$w_model" "${model:0:$w_model}" \
                "$w_tokens" "$tokens" "$cost_str" "$session_status"
            # Accumulate total cost. Costs are decimal dollars, which bash
            # integer arithmetic cannot sum, so awk performs the addition.
            if [[ "$session_cost" =~ ^[0-9]*\.[0-9]+$ ]]; then
                total_cost=$(awk "BEGIN {printf \"%.6f\", $total_cost + $session_cost}")
            fi
        done <<< "$session_data"

        # Print total cost with underline (aligned with Cost column)
        local total_cost_display
        total_cost_display=$(printf '$%.2f' "$total_cost")
        local total_label="Total cost: ${total_cost_display}"
        local total_len=${#total_label}
        local total_underline=""
        for ((i=0; i<total_len; i++)); do
            total_underline+="─"
        done
        printf '\n'
        printf '%*s%s\n' "$cost_col" "" "${total_label}"
        printf '%*s%s\n' "$cost_col" "" "${total_underline}"
    else
        printf '%s\n' "${C_Dim}No sessions found.${C_Reset}"
    fi

    # Show agents without sessions (highlighted)
    local missing_count=0
    local missing_list=""
    while IFS=$'\t' read -r _id _name; do
        if [[ -n "$_id" && -z "${agents_with_sessions[$_id]:-}" ]]; then
            missing_count=$(( missing_count + 1 ))
            missing_list="${missing_list:+$missing_list, }${_name:-$_id}"
        fi
    # swallow-ok: malformed agents JSON yields an empty list; the "agents without sessions" note is simply skipped
    done < <(printf '%s' "$agents_json" | jq -r 2>/dev/null '
        (if type=="array" then . elif (.agents? or .items?) then (.agents // .items) else . end)
        | map({ id: (.id // .agent_id // .slug // .key // .name),
                name: (.identityName // .identity_name // .name // .display_name // .id) })
        | unique_by(.id)
        | .[]? | "\(.id)\t\(.name)"')

    if (( missing_count > 0 )); then
        printf '\n%s\n' "${C_Warning}Agents without sessions: $missing_count ($missing_list)${C_Reset}"
    fi
}
# oa — List OpenClaw agents.
function oa() {
    openclaw agents list
}
# oc-status — Show detailed OpenClaw status (--all).
function oc-status() {
    # Export token for gateway auth
    export OPENCLAW_TOKEN="${OPENCLAW_TOKEN:-}"
    openclaw status --all
}
# ocstat — Legacy alias for oc-status (deprecated).
function ocstat() {
    oc-status "$@"
}
# ocgs — Show OpenClaw gateway status with deep probe.
function ocgs() {
    # Export token for gateway auth
    export OPENCLAW_TOKEN="${OPENCLAW_TOKEN:-}"
    openclaw gateway status --deep
}
# ocv — Print the OpenClaw version.
function ocv() {
    openclaw --version
}
# status — Show basic OpenClaw status.
function status() {
    # Export token for gateway auth
    export OPENCLAW_TOKEN="${OPENCLAW_TOKEN:-}"
    openclaw status
}
# ocms lives in 09e-oc-health.sh. It was previously defined here too; that second
# definition shadowed nothing but confused ownership, so it was removed in favour of
# the single canonical one.

# ---- GitHub Copilot CLI ----
alias '??'='copilot -p'
alias cop='copilot'
# cop-init — Initialize GitHub Copilot CLI.
function cop-init() {
    copilot init
}
# cop-ask — Ask GitHub Copilot CLI a question.
function cop-ask() {
    copilot -p "$*"
}

# ---- LLM & Inference ----
# chat:      — interactive multi-turn chat with local LLM (end-chat to exit)
# wtf <topic>— ask the local LLM to explain a tool or concept (REPL mode)
alias chat:='local_chat'
alias wtf='wtf_repl'

# ---- llama.cpp binaries (the box's single LLM stack — single-quoted on purpose) ----
# SINGLE quotes so the path expands when the alias is USED, not when it is defined:
# 01-constants.sh is the exporter (LLAMA_SERVER_BIN -> build-cuda/, overridden by the
# host profile's LLAMA_CUDA_SERVER_BIN), so a double-quoted alias would freeze whatever
# this shell happened to hold at load and reproduce the stale-build/ literal the repo
# swept out on 2026-11-01.  llama-cli has no exported variable of its own, so it derives
# from the same bin/ directory the server resolves to.
# Measured 2026-11-03: both binaries exist in ~/llama.cpp/build-cuda/bin/.
alias llama-server='${LLAMA_CUDA_SERVER_BIN:?llama-server binary not configured (source the console)}'
alias llama-cli='${LLAMA_CUDA_CLI_BIN:-${LLAMA_CUDA_SERVER_BIN%/*}/llama-cli}'

# ---- Project Shortcuts ----
# inv — Enter investigator project and run its CLI.
alias inv='cd "$HOME/investigator" && .venv/bin/python3 -m pipeline.cli'

# __hf_warn — one-line notice on stderr, prefixed so hf's own output stays clean.
function __hf_warn() {
    printf 'hf: %s\n' "$*" >&2
}

# __hf_download_include <repo> <include> <n_includes> <revision> <force> <n_files> <n_other>
# ONE glob can name one quant; several globs (or positional files beside a glob) cannot
# be placed into one directory without guessing.  Returns 0 when the download was
# placed through llm-pull, 1 (having said why) when it is refused.
function __hf_download_include() {
    local _repo="$1" _include="$2" _n_includes="$3" _revision="$4" _force="$5"
    local _n_files="$6" _n_other="$7" _target=""
    if [[ "$_n_files" -eq 0 && "$_n_other" -eq 0 && "$_n_includes" -eq 1 ]]
    then
        if ! _target="$(__hf_target "$_repo" "$_include")"
        then
            __hf_warn "refusing this --include download: the target cannot be named (see above)"
            return 1
        fi
        if __hf_download_target "$_repo" "$_include" "$_revision" "$_force" "$_target"
        then
            return 0
        fi
    fi
    __hf_warn "refusing: more than one --include cannot name ONE <model>/<QUANT>;"
    __hf_warn "pass a single --include, or an explicit --local-dir."
    return 1
}

# __hf_download_target — route `<repo> --include <glob>` through llm-pull into
# $LLAMA_MODEL_DIR/<target> (the <model>/<QUANT> tools/hf_local.py derived).
# Returns 0 when llm-pull took the download, 1 when it could not and said why, so
# hf() refuses instead of dropping the flag silently.
function __hf_download_target() {
    local _repo="$1" _include="$2" _revision="${3:-}" _force="${4:-0}" _target="${5:-}"
    local _pull=""
    # "not on PATH" IS the branch: it warns by name below and returns 1 so hf() refuses
    # instead of dropping --include silently.
    # swallow-ok: absence is the handled branch — warned by name, never silently dropped
    if ! _pull="$(command -v llm-pull 2>/dev/null)"
    then
        _pull=""
    fi
    if [[ -z "$_pull" ]]
    then
        __hf_warn "llm-pull is not on PATH, so this --include download cannot be placed"
        return 1
    fi
    local -a _pull_args=("$_repo" "$_include")
    if [[ -n "$_revision" ]]
    then
        _pull_args+=(--revision "$_revision")
    fi
    if [[ "$_force" -eq 1 ]]
    then
        _pull_args+=(--force)
    fi
    __hf_warn "routing the --include download through llm-pull into $_target"
    LLM_MODELS_DIR="$LLAMA_MODEL_DIR" LLM_PULL_TARGET="$_target" "$_pull" "${_pull_args[@]}"
}

# __hf_download_paths — send each repo-relative GGUF path through llm-pull, into
# $LLAMA_MODEL_DIR/<target>.  `--local-dir` would recreate the repo's own tree; the
# staged move is what puts the file where the lane expects it.
function __hf_download_paths() {
    local _repo="$1" _revision="$2" _force="$3" _target="$4"
    shift 4
    local _path
    for _path in "$@"
    do
        if ! __hf_download_target "$_repo" "$_path" "$_revision" "$_force" "$_target"
        then
            return 1
        fi
    done
}

# __hf_file_mode — classify positional names: `flat` for root-level GGUFs (one
# --local-dir), `path` when any name is repo-relative (llm-pull per file), and an
# empty string when a name is not a GGUF, which leaves the call to hf untouched.
function __hf_file_mode() {
    local _all_gguf=1 _repo_path=0 _file
    for _file in "$@"
    do
        if [[ "${_file,,}" != *.gguf ]]
        then
            _all_gguf=0
        fi
        if [[ "$_file" == */* ]]
        then
            _repo_path=1
        fi
    done
    if (( ! _all_gguf ))
    then
        return
    fi
    if (( _repo_path ))
    then
        printf 'path'
    else
        printf 'flat'
    fi
}

# hf — the Hugging Face CLI, steered into <model>/<QUANT>/ in the active model store.
#
# A download that names no destination lands in the hub cache under HF_HUB_CACHE: a
# models--<org>--<repo>/ tree of blobs and symlinked snapshots.  llama.cpp and
# `model scan` do not want that layout, and Wayne's 2026-12-11 rule is the store's own
# convention: `$LLAMA_MODEL_DIR/<model>/<QUANT>/` via --local-dir.
#
# The model/quant derivation lives ONCE in tools/hf_local.py (strict: it refuses
# rather than guesses) and is called here, from `model download`, and from llm-pull.
#
#   hf download <repo> <file.gguf>...    --local-dir "$LLAMA_MODEL_DIR/<model>/<QUANT>"
#   hf download <repo> <dir>/<file.gguf> routed through llm-pull into the same target
#   hf download <repo> --include <glob>  routed through llm-pull (ONE glob, stage + move)
#   hf download <repo>                   REFUSED: a whole repo can hold several quants
#   gated/private repos: run `hf auth login` once before the download.
#
# Other subcommands, non-GGUF names, non-model repo types, and any call that already
# names --local-dir (llm-pull's own staged download, or an explicit operator choice)
# are untouched.
function hf() {
    if [[ "${1:-}" != "download" ]]
    then
        command hf "$@"
        return
    fi

    local -a _args=("${@:2}")
    local _repo="" _include="" _revision="" _repo_type="model" _target=""
    local _explicit_local_dir=0 _force=0 _i=0 _n_includes=0
    local -a _files=() _other_flags=()

    while (( _i < ${#_args[@]} ))
    do
        case "${_args[_i]}" in
            --local-dir) _explicit_local_dir=1; _i=$((_i + 1)) ;;
            --local-dir=*) _explicit_local_dir=1 ;;
            --repo-type) _repo_type="${_args[_i+1]:-}"; _i=$((_i + 1)) ;;
            --repo-type=*) _repo_type="${_args[_i]#*=}" ;;
            --include)
                _include="${_args[_i+1]:-}"; _n_includes=$((_n_includes + 1)); _i=$((_i + 1)) ;;
            --include=*)
                _include="${_args[_i]#*=}"; _n_includes=$((_n_includes + 1)) ;;
            --revision|-r) _revision="${_args[_i+1]:-}"; _i=$((_i + 1)) ;;
            --revision=*) _revision="${_args[_i]#*=}" ;;
            --force-download) _force=1 ;;
            --token|--exclude|--max-workers|--cache-dir)
                _other_flags+=("${_args[_i]}"); _i=$((_i + 1)) ;;
            -*) _other_flags+=("${_args[_i]}") ;;
            *)
                if [[ -z "$_repo" ]]
                then
                    _repo="${_args[_i]}"
                else
                    _files+=("${_args[_i]}")
                fi
                ;;
        esac
        _i=$((_i + 1))
    done

    # No repo (--help, a malformed call) or an explicit destination: hf's own contract.
    if [[ -z "$_repo" || $_explicit_local_dir -eq 1 ]]
    then
        command hf download "${_args[@]}"
        return
    fi

    if [[ "$_repo_type" != "model" ]]
    then
        __hf_warn "--repo-type $_repo_type is not an LLM download; leaving it to hf"
        command hf download "${_args[@]}"
        return
    fi

    if [[ -n "$_include" ]]
    then
        __hf_download_include "$_repo" "$_include" "$_n_includes" "$_revision" "$_force" \
            "${#_files[@]}" "${#_other_flags[@]}"
        return
    fi

    if [[ ${#_files[@]} -gt 0 ]]
    then
        local _mode
        _mode="$(__hf_file_mode "${_files[@]}")"
        if [[ -z "$_mode" ]]
        then
            # A non-GGUF name (config.json, a README) is not a model: leave it to hf.
            command hf download "${_args[@]}"
            return
        fi
        if ! _target="$(__hf_target "$_repo" "" "${_files[@]}")"
        then
            __hf_warn "refusing: this download cannot be placed under <model>/<QUANT> (see above)"
            return 1
        fi
        if [[ "$_mode" == "path" ]]
        then
            if __hf_download_paths "$_repo" "$_revision" "$_force" "$_target" "${_files[@]}"
            then
                return
            fi
            __hf_warn "refusing: a repo-relative download could not be moved into $_target"
            return 1
        fi
        if ! mkdir -p "$LLAMA_MODEL_DIR/$_target"
        then
            __hf_warn "cannot create $LLAMA_MODEL_DIR/$_target"
            return 1
        fi
        __hf_warn "downloading into $LLAMA_MODEL_DIR/$_target (--local-dir)"
        command hf download "${_args[@]}" --local-dir "$LLAMA_MODEL_DIR/$_target"
        return
    fi

    __hf_warn "refusing: a bare repo download can hold several quants, so <model>/<QUANT> cannot be named."
    __hf_warn "name the GGUF files (all shards), or pass ONE --include, or an explicit --local-dir."
    __hf_warn "gated/private repos: run 'hf auth login' once before downloading."
    return 1
}

# __hf_target <repo> [<include>] [<name>...] — <model>/<QUANT>, or a named refusal.
# Delegates to the ONE adapter in 11e, which calls tools/hf_local.py.
function __hf_target() {
    if ! declare -F __tac_hf_target >/dev/null 2>&1
    then
        __hf_warn "the model module is not loaded, so <model>/<QUANT> cannot be derived"
        return 1
    fi
    __tac_hf_target "$@"
}

# ---- System Maintenance ----
# wsl-up — Update WSL kernel and Microsoft distribution (requires Windows).
# This is a host-level operation, separate from WSL-internal 'up' maintenance.
# For WSL-internal updates (APT, NPM, etc.), use 'up' instead.
function wsl-up() {
    # swallow-ok: the wrapper performs no follow-up work — a failed or timed-out `wsl --update` leaves nothing to clean up, and the 30s timeout bounds a hung PowerShell call
    timeout 30 powershell.exe -NoProfile -NonInteractive -Command "wsl --update" 2>/dev/null || true
}

# token-plan-quota — Quick alias for `model tp-quota`.
function token-plan-quota() { model tp-quota "$@"; }
alias tpq='token-plan-quota'

# end of file

# end of file marker
