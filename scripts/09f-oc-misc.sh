# shellcheck shell=bash
# --- Module: 09f-oc-misc ---
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 21
#   v21 (2026-12-28): rename mixedCase local zipPath -> zip_path (§18.3 4.3.6).
#   v20 (2026-12-28): document oc-kgraph() directly above definition (§18.3 9.5).
#   v19 (2026-12-26): oc-restore REFUSES the registry restore when the
#     11a lock helper is not loaded, exactly as the 11b writers refuse
#     (rc 3 there): v18 fell through to an unlocked mv in that shell,
#     which is the write the flock exists to prevent.  The refusal is
#     named, models.conf is left as it was, and the rest of the
#     restore proceeds (audit batch A).
#   v18 (2026-12-23): oc-restore's registry mv takes the shared registry
#     flock (11a) when the helper is loaded, so a restore cannot land in
#     the middle of another writer's read->rewrite->mv and be silently
#     overwritten by it (or overwrite it).  A lock refusal skips the
#     registry restore and names itself; the rest of the restore proceeds.
#   v17 (2026-12-22): classified 15 silent swallows
#   v16 (2026-11-01): oc-backup stages the model registry under a fixed .llm/models.conf
#   path so the restore path stays valid wherever $LLM_REGISTRY lives.
#   v15 (2026-10-31): drop the OpenStinger line from the graph-roles help (retired).
#   v13 (2026-10-02): oc-kgraph's viewer launch and its stale-viewer guard use the kgraph
#   SUBCOMMAND form (`kgraph serve`), not the removed flat `--serve` flag, so `oc g` keeps
#   working against cli.py's subcommand-only dispatch (card 75219978).
#   v12 (2026-10-02): oc-restore's workspace/agents swap now checks each move's status and
#   rolls the .bak back into place on failure, so a FAILED restore can no longer delete the
#   only pre-restore copy (AUDIT-2026-10-02, card cb501472).  The .bak is removed only after
#   the replacement has arrived and is non-empty; the unsafe-path check moved BEFORE the swap.
#   v11 (2026-10-01): oc-kgraph's --reindex runs through bin/heavy-job, so the explicit
#   kgraph update is serialised against the box's other heavy jobs.  The server launch is
#   deliberately NOT wrapped (a detached server would hold the lock forever).
# ==============================================================================
# 09f-oc-misc — Miscellaneous OC commands (kgraph, stinger, mem-index)
# ==============================================================================
# @modular-section: openclaw
# @depends: constants, design-tokens, ui-engine
# @exports: oc-kgraph, mem-index, oc-memory-search, owk, ologs, ocroot, lc,
#   oc-update, oc-backup, oc-restore

# Idempotent include guard: sub-modules are sourced both by their thin
# loader and directly by the profile/env loaders, so run the body once.
[[ -n "${__TAC_MOD_09F_OC_MISC_LOADED:-}" ]] && return 0
__TAC_MOD_09F_OC_MISC_LOADED=1

# CLI dispatcher for OpenClaw knowledge-graph operations (`oc kgraph`).
function oc-kgraph() {
    local KG_PKG="$TACTICAL_REPO_ROOT/scripts/kgraph"
    if [[ ! -d "$KG_PKG" ]]; then
        __tac_info "kgraph" "[NOT FOUND: $KG_PKG]" "$C_Error"
        return 1
    fi

    local do_reindex=false
    local arg
    for arg in "$@"; do
        case "$arg" in
            --reindex|--refresh) do_reindex=true ;;
            --restart) ;;
            -h|--help)
                printf '%s\n' "Usage: oc g [--reindex|--refresh] [--restart]"
                printf '%s\n' "  --reindex  Sync memory DB to graph DB (memory auto-indexed)"
                printf '%s\n' "  --restart  Force-restart kgraph server"
                printf '%s\n' ""
                printf '%s\n' "Graph roles:"
                printf '%s\n' "  Obsidian/Gigabrain = curated human memory browser"
                printf '%s\n' "  oc g               = operational / derived graph browser"
                printf '%s\n' ""
                printf '%s\n' "Views in oc g UI: overview, topics, files, semantic, raw"
                return 0
                ;;
            *) ;;
        esac
    done

    if $do_reindex; then
        __tac_info "kgraph" "[SYNCING MEMORY DB + AST — GRAPH DB]" "$C_Info"
        # Serialised box-wide through bin/heavy-job: this reindex is the explicit
        # `ubuntu-console kgraph update` the 2026-09-29 load-24.8 measurement
        # listed among the top consumers.  ONLY the reindex is wrapped, never the
        # server launch below — a detached server would inherit the lock's file
        # descriptor and hold the box-wide lock for as long as it ran.
        # swallow-ok: a failed reindex must not stop the viewer relaunch below; its own stderr already names the failure
        "$TACTICAL_REPO_ROOT/bin/heavy-job" "$TAC_PYTHON" - <<'PY' >/dev/null || true
import sys, os
repo_root = os.environ.get('TACTICAL_REPO_ROOT', '/home/wayne/github-wsl/ubuntu-console')
if repo_root:
    sys.path.insert(0, os.path.join(repo_root, 'scripts'))
from kgraph import (
    resolve_memory_db_path, load_from_memory_db, load_from_graph_db,
    save_to_graph_db, extract_repo_graph, tag_confidence
)
from kgraph.update import merge_graphs
from kgraph.confidence import confidence_stats

# Load existing graph DB (preserving user edits); drop stale AST nodes
# (old slug formats / other source dirs) — they are re-derived below.
graph_db = os.path.expanduser('~/.openclaw/kgraph.sqlite')
graph = load_from_graph_db(graph_db)
graph.prune_ast_nodes()

# Merge memory DB
memory_db = resolve_memory_db_path()
if memory_db:
    try:
        mem = load_from_memory_db(memory_db)
        graph = merge_graphs(graph, mem)
    except Exception as exc:
        print(f"[kgraph] warning: memory DB import failed: {exc}", file=sys.stderr)

# Run AST extraction on ubuntu-console repo
if repo_root:
    try:
        ast = extract_repo_graph(repo_root, max_files=100)
        graph = merge_graphs(graph, ast)
    except Exception as exc:
        print(f"[kgraph] warning: AST extraction failed: {exc}", file=sys.stderr)

graph = tag_confidence(graph)
save_to_graph_db(graph_db, graph)
PY
        local _rc=$?
        if [[ $_rc -eq 0 ]]; then
            __tac_info "kgraph" "[REINDEX COMPLETE]" "$C_Success"
        else
            __tac_info "kgraph" "[REINDEX FAILED: $_rc]" "$C_Error"
        fi
    fi

    # Always relaunch to avoid stale in-memory code/data across edits.
    # Kill whatever currently owns the port first (including legacy copies).
    local PORT=46139
    # swallow-ok: no listener on the port is the common case; fuser's nonzero exit is not an error
    fuser -k "${PORT}/tcp" >/dev/null 2>&1 || true
    if pgrep -u "$USER" -f "kgraph serve" >/dev/null 2>&1; then
        # -f required: target is python3 with a module invocation, -x would only match process name
        # swallow-ok: the pgrep guard above races the kill; a server that already exited is the intended outcome
        pkill -u "$USER" -f "kgraph serve" >/dev/null 2>&1 || true
    fi
    sleep 0.3
    set +m
    # kgraph is not installed in the project venv; resolve it from the repo's
    # scripts/ dir (same source the --reindex path uses) so the server launch
    # does not fail silently with ModuleNotFoundError.
    PYTHONPATH="$TACTICAL_REPO_ROOT/scripts${PYTHONPATH:+:$PYTHONPATH}" \
        setsid "$TAC_PYTHON" -m kgraph serve --embed --host 127.0.0.1 --port "$PORT" >/dev/null 2>&1 &
    disown
    set -m

    # Embedded mode serves a single HTML file plus /graph.json API.
    # Open the file path directly; opening / can yield a directory listing.
    local URL="http://127.0.0.1:${PORT}/kgraph.html"

    # Guard: only open URLs bound to localhost to prevent open-redirect.
    if [[ "$URL" != http://127.0.0.1:* && "$URL" != http://localhost:* ]]; then
        printf 'Refusing to open non-localhost URL: %s\n' "$URL"
        return 1
    fi

    __tac_info "Knowledge Graph" "[LAUNCHING — OVERVIEW VIEW]" "$C_Success"
    printf 'URL: %s\n' "$URL"
    printf '%s\n' 'Use the toolbar to switch views: overview, topics, files, semantic, raw.'

    # Wait up to ~5s for the server to respond, then give browsers a tiny
    # extra moment so we do not race a freshly-bound socket.
    local i
    local server_ready=1
    for i in 1 2 3 4 5 6 7 8 9 10; do
        if command -v curl >/dev/null 2>&1; then
            if curl -sSf --max-time 5 --connect-timeout 3 --head "$URL" >/dev/null 2>&1; then
                server_ready=0
                break
            fi
        else
            if (echo > /dev/tcp/127.0.0.1/${PORT}) >/dev/null 2>&1; then
                server_ready=0
                break
            fi
        fi
        sleep 0.5
    done
    sleep 0.3

    if [[ $server_ready -ne 0 ]]; then
        printf '\nWarning: kgraph server slow to bind.\n'
        printf 'URL may still come up: %s\n' "$URL"
    fi

    # Try launchers in a strict order and only claim success when the launcher
    # itself exits successfully.
    local opened=1
    local opener_used="manual"
    # swallow-ok: "not WSL" is the answer on a native Linux box; the browser/xdg-open chain below covers it
    if [[ -f /proc/version ]] && grep -qi microsoft /proc/version 2>/dev/null; then
        if command -v wslview >/dev/null 2>&1; then
            if wslview "$URL" >/dev/null 2>&1; then
                opened=0
                opener_used="wslview"
            fi
        fi

        if [[ $opened -ne 0 ]] && command -v powershell.exe >/dev/null 2>&1; then
            if timeout 10 powershell.exe -NoProfile -Command "Start-Process '$URL'" >/dev/null 2>&1; then
                opened=0
                opener_used="powershell.exe"
            fi
        fi
    fi

    if [[ $opened -ne 0 ]]; then
        local browsers=(
            msedge
            microsoft-edge
            microsoft-edge-stable
            microsoft-edge-dev
            chromium-browser
            chromium
            google-chrome
            google-chrome-stable
            brave-browser
            firefox
        )
        local b
        for b in "${browsers[@]}"; do
            if command -v "$b" >/dev/null 2>&1; then
                # No trailing `&`: backgrounding would make the if test the
                # fork's success, not the launcher's, so a browser that fails
                # to start would still be reported as the opener.
                if "$b" "$URL" >/dev/null 2>&1; then
                    opened=0
                    opener_used="$b"
                    break
                fi
            fi
        done
    fi

    if [[ $opened -ne 0 ]] && command -v xdg-open >/dev/null 2>&1; then
        if xdg-open "$URL" >/dev/null 2>&1; then
            opened=0
            opener_used="xdg-open"
        fi
    fi

    if [[ $opened -eq 0 ]]; then
        printf 'Launcher: %s\n' "$opener_used"
    else
        printf '\nCould not launch a browser automatically. Open this URL manually: %s\n' "$URL"
        printf 'Launchers tried: wslview, powershell.exe, browser fallbacks, xdg-open\n'
    fi
}

# ==============================================================================
# OPENCLAW ENVIRONMENT VARIABLES
# ==============================================================================
# These are exported here so they are available to OpenClaw and any child
# processes. This keeps ~/.bashrc clean and ensures all OC-related config
# lives in the version-controlled module.

# Deep Recall provider — Python script for life memory recall
export OPENCLAW_LCM_DEEP_RECALL_CMD="$TAC_PYTHON $OC_ROOT/life/deep-recall-provider-lcm.py"

# ---------------------------------------------------------------------------
# mem-index — Rebuild OpenClaw vector memory index.
# Thin wrapper: delegates to openclaw CLI with graceful fallback.
# ---------------------------------------------------------------------------
function mem-index() {
    if [[ "$__TAC_OPENCLAW_OK" == "1" ]]
    then
        command openclaw memory index "$@"
    else
        __tac_info "OpenClaw" "[NOT INSTALLED]" "$C_Warning"
        return 1
    fi
}

# ---------------------------------------------------------------------------
# oc-memory-search — Search vector memory index.
# Thin wrapper: delegates to openclaw CLI with graceful fallback.
# ---------------------------------------------------------------------------
function oc-memory-search() {
    if [[ "$__TAC_OPENCLAW_OK" == "1" ]]
    then
        command openclaw memory search "$@"
    else
        __tac_info "OpenClaw" "[NOT INSTALLED]" "$C_Warning"
        return 1
    fi
}

# end of file
function owk() {
    # swallow-ok: a missing workspace is named by the [NOT FOUND] report in the || branch
    cd "$OC_WORKSPACE" 2>/dev/null || { __tac_info "Workspace" "[NOT FOUND]" "$C_Error"; return 1; }
}

# ---------------------------------------------------------------------------
# ologs — cd to OpenClaw logs directory.
# ---------------------------------------------------------------------------
function ologs() {
    # swallow-ok: a missing logs dir is named by the [NOT FOUND] report in the || branch
    cd "$OC_LOGS" 2>/dev/null || { __tac_info "Logs" "[NOT FOUND]" "$C_Error"; return 1; }
}

# ---------------------------------------------------------------------------
# ocroot — cd to OpenClaw root directory.
# ---------------------------------------------------------------------------
function ocroot() {
    # swallow-ok: a missing root dir is named by the [NOT FOUND] report in the || branch
    cd "$OC_ROOT" 2>/dev/null || { __tac_info "Root" "[NOT FOUND]" "$C_Error"; return 1; }
}

# ---------------------------------------------------------------------------
# lc — Clear the console log view baseline for le/lo.
# Notes:
# - This does not delete journal entries.
# - le/lo read this marker and only show logs after this point.
# ---------------------------------------------------------------------------
function lc() {
    local _marker_dir="${OC_ROOT:-$HOME/.openclaw}/state"
    local _marker_file="${_marker_dir}/console-log-clear.epoch"

    # swallow-ok: marker dir creation is best-effort; an unwritable state dir fails loudly on the redirect below
    mkdir -p "$_marker_dir" 2>/dev/null || true
    date +%s > "$_marker_file"

    __tac_info "Logs" "[CLEARED]" "$C_Success"
}

# ---------------------------------------------------------------------------
# oc-update — Update the OpenClaw CLI to the latest version.
# Optional helper: uses enhanced update script (if present) to
# handle permission issues automatically.
# ---------------------------------------------------------------------------
function oc-update() {
    # install.sh links scripts/oc-update-enhanced.sh to ~/.local/bin (it is a repo
    # file).  This probe used to name ~/.openclaw/workspace/scripts/ — the VAULT-side
    # directory, which holds files this repo does not own (e.g.
    # post-update-drift-check.sh, which is why 08-maintenance's probe there works) —
    # and the updater was never placed there, so the enhanced path never ran
    # (measured 2026-09-24: the probed path did not exist).
    local enhanced_script="$HOME/.local/bin/oc-update-enhanced.sh"

    # Use enhanced update script if available
    if [[ -f "$enhanced_script" ]]
    then
        # Run it as a child process: oc-update is a shell function dispatched
        # from the interactive `oc`, so `exec` here would replace (and on exit
        # kill) the user's shell. A plain call returns control instead.
        "$enhanced_script"
        return $?
    fi

    # Fallback to original update method
    if [[ "$__TAC_OPENCLAW_OK" != "1" ]]; then
        __tac_info "OpenClaw CLI" "[NOT INSTALLED]" "$C_Error"
        return 1
    fi
    __tac_info "Checking for updates..." "[WORKING]" "$C_Dim"
    local out
    out=$(openclaw update 2>&1)
    local rc=$?
    if (( rc == 0 ))
    then
        __tac_info "Update" "[COMPLETE]" "$C_Success"
        [[ -n "$out" ]] && printf '%s\n' "${C_Dim}${out}${C_Reset}"
    else
        __tac_info "Update" "[FAILED - rc=$rc]" "$C_Error"
        [[ -n "$out" ]] && printf '%s\n' "${C_Dim}${out}${C_Reset}"
    fi
}

# ---------------------------------------------------------------------------
# oc-health — Comprehensive OpenClaw system health check.
# Optional helper: runs richer diagnostics via oc-health-check.py when present;
# otherwise falls back to built-in health checks.
# ---------------------------------------------------------------------------
function oc-backup() {
    if ! command -v zip >/dev/null
    then
        __tac_info "Dependency" "[zip not installed]" "$C_Error"
        printf '%s\n' "  ${C_Dim}Install: sudo apt install zip${C_Reset}"
        return 1
    fi

    local stamp
    stamp=$(date +"%Y%m%d_%H%M%S")
    mkdir -p "$OC_BACKUPS"
    local zip_path="$OC_BACKUPS/snapshot_$stamp.zip"

    __tac_info "Compressing Configuration & Agents..." "[WORKING]" "$C_Dim"

    (
        cd "$AI_STORAGE_ROOT" || exit 1
        local -a targets=()
        # Core OpenClaw state
        [[ -d ".openclaw/workspace" ]] && targets+=(".openclaw/workspace")
        [[ -d ".openclaw/agents" ]]    && targets+=(".openclaw/agents")
        [[ -f ".openclaw/openclaw.json" ]] && targets+=(".openclaw/openclaw.json")
        [[ -f ".openclaw/auth.json" ]]     && targets+=(".openclaw/auth.json")
        # Shell profile and standalone scripts
        # Canonical profile is in the ubuntu-console repo; back up both the
        # thin loader (~/.bashrc) and the full profile.
        [[ -f ".bashrc" ]]                && targets+=(".bashrc")
        [[ -f "github-wsl/ubuntu-console/tactical-console.bashrc" ]] \
            && targets+=("github-wsl/ubuntu-console/tactical-console.bashrc")
        local _script
        for _script in .local/bin/llama-watchdog.sh .local/bin/tac_hostmetrics.sh
        do
            [[ -f "$_script" ]] && targets+=("$_script")
        done
        # Systemd units
        for _script in .config/systemd/user/llama-watchdog.service \
                       .config/systemd/user/llama-watchdog.timer
        do
            [[ -f "$_script" ]] && targets+=("$_script")
        done

        if (( ${#targets[@]} > 0 ))
        then
            zip -r -q "$zip_path" "${targets[@]}"
        fi
    )

    # Model registry (backed up from canonical location).  Staged under the
    # archive's fixed internal path (.llm/models.conf) so the restore path stays
    # valid regardless of where $LLM_REGISTRY lives on this box.
    if [[ -f "$LLM_REGISTRY" ]]
    then
        local _reg_stage
        _reg_stage="$(mktemp -d)" || return 1
        mkdir -p "$_reg_stage/.llm"
        cp "$LLM_REGISTRY" "$_reg_stage/.llm/models.conf"
        (cd "$_reg_stage" && zip -q "$zip_path" ".llm/models.conf")
        rm -rf "$_reg_stage"
    fi

    if [[ -f "$zip_path" ]]
    then
        local sz
        # swallow-ok: an unreadable size reports as 0KB rather than aborting the backup report
        sz=$(stat -c%s "$zip_path" 2>/dev/null || echo "0")
        local human_sz=$(( sz / 1024 ))

        # Verify backup integrity
        __tac_info "Verifying backup..." "[CHECKSUM]" "$C_Dim"
        if unzip -tq "$zip_path" >/dev/null 2>&1
        then
            __tac_info "Backup Integrity" "[VERIFIED — ${human_sz}KB]" "$C_Success"
        else
            __tac_info "Backup Integrity" "[CORRUPTED — DELETE AND RETRY]" "$C_Error"
            rm -f "$zip_path"
            return 1
        fi

        # Test restore structure (dry-run listing)
        if unzip -l "$zip_path" | grep -q "workspace/"
        then
            __tac_info "Restore Test" "[STRUCTURE VALID]" "$C_Success"
        fi

        printf '%s\n' "  ${C_Dim}Path: $zip_path${C_Reset}"

        # Prune old snapshots — keep the 10 most recent
        local -a all_snaps=()
        local _s
        while IFS= read -r _s
        do
            all_snaps+=("$_s")
        # swallow-ok: no snapshots is the normal first-run case; ls's error is the empty answer
        done < <(ls -1t "$OC_BACKUPS"/snapshot_*.zip 2>/dev/null)
        local keep=10
        if (( ${#all_snaps[@]} > keep ))
        then
            local pruned=0
            local i
            for (( i=keep; i<${#all_snaps[@]}; i++ ))
            do
                rm -f "${all_snaps[$i]}"
                pruned=$(( pruned + 1 ))
            done
            __tac_info "Pruned Old Snapshots" "[$pruned removed, keeping $keep]" "$C_Dim"
        fi
    else
        __tac_info "Target Directories" "[NOT FOUND]" "$C_Error"
    fi
}

# ---------------------------------------------------------------------------
# __oc_restore_dir — swap a staged directory into place with no loss window.
#
# oc-restore renames the current directory aside to <target>.bak, moves the
# staged copy into place, then removes the aside copy.  Removal is only safe once
# the replacement has demonstrably ARRIVED: if the staging move fails and the
# aside copy is still deleted, the original state is gone and there is nothing to
# roll back to (AUDIT-2026-10-02, card cb501472).  Returns 0 only when the
# replacement is in place and non-empty; on any failure it puts the aside copy
# back and returns 1.
# ---------------------------------------------------------------------------
function __oc_restore_dir() {
    local target="$1" src="$2" label="$3"
    # Refuse an unsafe destination BEFORE touching anything: a path we would not
    # be willing to delete is also not one we should rename aside.
    if [[ -z "$target" || "$target" == "/" || ! "$target" =~ ^(/home|/tmp|/dev/shm) ]]
    then
        __tac_info "Backup Cleanup" "[REFUSED - unsafe ${label} path: ${target:-EMPTY}]" "$C_Error"
        return 1
    fi
    local bak="${target}.bak"
    if [[ -e "$bak" ]]
    then
        __tac_info "Backup Cleanup" "[REFUSED - ${label} backup already present: $bak]" "$C_Error"
        return 1
    fi

    local failure=""
    if [[ -d "$target" ]] && ! mv "$target" "$bak"
    then
        failure="could not set aside the current ${label}"
    fi
    if [[ -z "$failure" ]] && ! mv "$src" "$target"
    then
        failure="could not move the staged ${label} into place"
    fi
    if [[ -z "$failure" ]]
    then
        # The replacement must be a NON-EMPTY directory before the aside copy —
        # the only remaining original — is deleted.
        local entry found=0
        for entry in "$target"/* "$target"/.[!.]* "$target"/..?*
        do
            if [[ -e "$entry" || -L "$entry" ]]
            then
                found=1
                break
            fi
        done
        [[ "$found" -eq 1 ]] || failure="the restored ${label} is empty"
    fi

    if [[ -n "$failure" ]]
    then
        __tac_info "State Rollback" "[FAILED - ${failure}]" "$C_Error"
        if [[ -d "$bak" ]]
        then
            # The .bak is the only copy of the original state at this point.
            rm -rf "$target"
            mv "$bak" "$target" \
                || __tac_info "State Rollback" "[MANUAL RESTORE NEEDED - move ${bak} back to ${target}]" "$C_Error"
        fi
        return 1
    fi
    rm -rf "$bak"
    return 0
}

# ---------------------------------------------------------------------------
# oc-restore — Rollback OpenClaw state from the most recent snapshot.
# DESTRUCTIVE: Deletes current workspace and agents. Prompts for confirmation.
# ---------------------------------------------------------------------------
function oc-restore() {
    local dry_run=0
    case "${1:-}" in
        --dry-run|-n) dry_run=1 ;;
        *) ;;
    esac

    local latest=""
    local -a snaps=("$OC_BACKUPS"/snapshot_*.zip)
    if [[ -e "${snaps[0]}" ]]
    then
        local f newest="" newest_t=0
        for f in "${snaps[@]}"
        do
            local t
            # swallow-ok: a snapshot deleted between the glob and stat is skipped, not an error
            t=$(stat -c %Y "$f" 2>/dev/null) || continue
            (( t > newest_t )) && newest_t=$t && newest="$f"
        done
        latest="$newest"
    fi
    if [[ -z "$latest" ]]
    then
        __tac_info "Available Snapshots" "[NONE FOUND]" "$C_Error"
        return 1
    fi

    if (( ! dry_run ))
    then
        printf '%s\n' "${C_Warning}WARNING: This will DESTROY the current workspace and agents.${C_Reset}"
        printf '%s\n' "${C_Dim}Restoring from: $(basename "$latest")${C_Reset}"
        read -r -p "${C_Warning}Continue? [y/N]: ${C_Reset}" confirm
        if [[ "${confirm,,}" != "y" ]]
        then
            __tac_info "Restore" "[CANCELLED]" "$C_Dim"; return 0
        fi
    fi

    if (( ! dry_run ))
    then
        # Stop gateway inline (avoid calling xo which prints its own UI)
        openclaw gateway stop >/dev/null 2>&1
        # pkill -x matches only the exact process name (not substrings)
        # swallow-ok: no openclaw process left after `gateway stop` is the expected case; pkill's exit 1 means "none matched"
        pkill -u "$USER" -x openclaw 2>/dev/null

        __tac_info "Purging active configurations..." "[WORKING]" "$C_Dim"
    fi

    # Extract to a temp directory first, validate, then swap — protects
    # against corrupt ZIPs destroying current state with nothing to replace it.
    # Use mktemp -d with /tmp as the base (always supports XXXXXX template),
    # then move to OC_BACKUPS if needed. This avoids issues with network-mounted
    # or exotic filesystems that may not support mktemp's template expansion.
    local tmp_restore
    tmp_restore=$(mktemp -d "/tmp/oc-restore-XXXXXX")
    __tac_info "Extracting to staging area..." "[WORKING]" "$C_Dim"
    if ! unzip -q "$latest" -d "$tmp_restore"
    then
        __tac_info "State Rollback" "[FAILED — ZIP ERROR, current state preserved]" "$C_Error"
        rm -rf "$tmp_restore"
        return 1
    fi

    # Validate that the extracted archive has at least one known restorable asset
    if [[ ! -d "$tmp_restore/.openclaw/workspace" && ! -d "$tmp_restore/.openclaw/agents" \
       && ! -f "$tmp_restore/.openclaw/openclaw.json" && ! -f "$tmp_restore/.bashrc" \
       && ! -f "$tmp_restore/.llm/models.conf" ]]
    then
        __tac_info "State Rollback" "[FAILED — ZIP has no recognisable content]" "$C_Error"
        rm -rf "$tmp_restore"
        return 1
    fi

    # Security: reject extracted files with setuid/setgid/world-writable bits.
    # A crafted ZIP could plant executables with elevated permissions.
    # swallow-ok: find's traversal diagnostics are not the answer; grep's match on the printed unsafe paths is
    if find "$tmp_restore" \( -perm /4000 -o -perm /2000 -o -perm /0002 \) -print -quit 2>/dev/null | grep -q .
    then
        __tac_info "State Rollback" "[FAILED — ZIP contains unsafe file permissions]" "$C_Error"
        rm -rf "$tmp_restore"
        return 1
    fi

    if (( dry_run ))
    then
        __tac_info "Restore" "[DRY RUN]" "$C_Warning"
        __tac_info "Snapshot" "$(basename "$latest")" "$C_Dim"
        [[ -d "$tmp_restore/.openclaw/workspace" ]] && __tac_info "Would Restore" "$OC_WORKSPACE" "$C_Dim"
        [[ -d "$tmp_restore/.openclaw/agents" ]] && __tac_info "Would Restore" "$OC_AGENTS" "$C_Dim"
        [[ -f "$tmp_restore/.openclaw/openclaw.json" ]] && __tac_info "Would Restore" "$OC_ROOT/openclaw.json" "$C_Dim"
        [[ -f "$tmp_restore/.openclaw/auth.json" ]] && __tac_info "Would Restore" "$OC_ROOT/auth.json" "$C_Dim"
        [[ -f "$tmp_restore/.llm/models.conf" ]] && __tac_info "Would Restore" "$LLM_REGISTRY" "$C_Dim"
        [[ -f "$tmp_restore/.bashrc" ]] && __tac_info "Would Restore" "$HOME/.bashrc" "$C_Dim"
        rm -rf "$tmp_restore"
        return 0
    fi

    # Only destroy directories that the backup will replace — a config-only
    # restore must NOT wipe workspace/agents if it has no replacements.
    # Atomic swap: rename current → .bak, move new into place, then remove .bak
    # — but ONLY once the replacement has arrived, because the .bak is the only
    # copy of the original while the move is in flight (see __oc_restore_dir).
    mkdir -p "$OC_ROOT" "$(dirname "$LLM_REGISTRY")"
    local restore_failed=0
    if [[ -d "$tmp_restore/.openclaw/workspace" ]]
    then
        __oc_restore_dir "$OC_WORKSPACE" "$tmp_restore/.openclaw/workspace" "workspace" \
            || restore_failed=1
    fi
    if [[ "$restore_failed" -eq 0 && -d "$tmp_restore/.openclaw/agents" ]]
    then
        __oc_restore_dir "$OC_AGENTS" "$tmp_restore/.openclaw/agents" "agents" \
            || restore_failed=1
    fi
    if (( restore_failed ))
    then
        rm -rf "$tmp_restore"
        __tac_info "State Rollback" "[FAILED - RESTORE ABORTED; originals kept or rolled back]" "$C_Error"
        return 1
    fi
    # Restore config files if they were backed up
    [[ -f "$tmp_restore/.openclaw/openclaw.json" ]] \
        && mv "$tmp_restore/.openclaw/openclaw.json" "$OC_ROOT/openclaw.json"
    [[ -f "$tmp_restore/.openclaw/auth.json" ]] \
        && mv "$tmp_restore/.openclaw/auth.json" "$OC_ROOT/auth.json"
    if [[ -f "$tmp_restore/.llm/models.conf" ]]
    then
        if declare -F __llm_registry_with_lock >/dev/null 2>&1
        then
            if ! __llm_registry_with_lock "$LLM_REGISTRY" \
                mv "$tmp_restore/.llm/models.conf" "$LLM_REGISTRY"
            then
                __tac_info "State Rollback" \
                    "[registry restore REFUSED — registry lock not taken; models.conf left as it was]" "$C_Warning"
            fi
        else
            __tac_info "State Rollback" \
                "[registry restore REFUSED — registry lock helper (11a) is not loaded; " \
                "models.conf left as it was, not written unlocked]" "$C_Warning"
        fi
    fi
    # Restore shell profile and standalone scripts if present
    [[ -f "$tmp_restore/.bashrc" ]] && cp "$tmp_restore/.bashrc" "$HOME/.bashrc"
    if [[ -f "$tmp_restore/github-wsl/ubuntu-console/tactical-console.bashrc" ]]
    then
        mkdir -p "$TACTICAL_REPO_ROOT"
        cp "$tmp_restore/github-wsl/ubuntu-console/tactical-console.bashrc" \
           "$TACTICAL_REPO_ROOT/tactical-console.bashrc"
    fi
    local _rs
    for _rs in .local/bin/llama-watchdog.sh .local/bin/tac_hostmetrics.sh
    do
        if [[ -f "$tmp_restore/$_rs" ]]
        then
            mkdir -p "$(dirname "$HOME/$_rs")"
            cp "$tmp_restore/$_rs" "$HOME/$_rs"
            chmod +x "$HOME/$_rs"
        fi
    done
    # Restore systemd units if present
    local restored_systemd_units=0
    for _rs in .config/systemd/user/llama-watchdog.service \
               .config/systemd/user/llama-watchdog.timer
    do
        if [[ -f "$tmp_restore/$_rs" ]]
        then
            mkdir -p "$(dirname "$HOME/$_rs")"
            cp "$tmp_restore/$_rs" "$HOME/$_rs"
            restored_systemd_units=1
        fi
    done
    if (( restored_systemd_units )) && command -v systemctl >/dev/null 2>&1
    then
        # swallow-ok: daemon-reload is best-effort after a restore; a missing user bus must not fail it
        systemctl --user daemon-reload >/dev/null 2>&1 || true
    fi
    rm -rf "$tmp_restore"

    __tac_info "State Rollback" "[COMPLETE]" "$C_Success"
    printf '%s\n' "${C_Dim}Tip: run 'so' to restart the gateway.${C_Reset}"
}

# ---------------------------------------------------------------------------
# owk — cd to OpenClaw workspace directory.
# ---------------------------------------------------------------------------
# end of file

# end of file
