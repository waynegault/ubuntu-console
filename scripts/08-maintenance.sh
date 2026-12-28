# shellcheck shell=bash
# ─── Module: 08-maintenance ───────────────────────────────────────────────────────
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# TACTICAL_PROFILE_VERSION auto-computes from the sum of all module versions.
# Module Version: 91
#   v91 (2026-12-28): rename mixedCase locals wslIp/extIp -> wsl_ip/ext_ip (§18.3 4.3.6).
#   v90 (2026-12-28): document 5 maintenance/cleanup functions directly above definitions (§18.3 9.5).
#   v89 (2026-12-27): fix swallow-ok marker quality (4 orphan, 4 short) so all
#     markers carry self-contained >=25-char reasons on or directly above their site.
#   v88 (2026-12-26): cl counts the thumbnail/trash steps only
#     when their rm succeeds — deep_count incremented outside the
#     rc branch, so a refused rm still counted as a cleaned
#     subsystem in the summary (audit batch C).
#   v87 (2026-12-23): claimed-success mutations now check their rc (P1 fix 5):
#     plugin hard-reset fetch/reset are checked separately with a HEAD ==
#     origin/HEAD read-back before [OVERWRITTEN]; a failed apt autoremove
#     counts as an error and leaves the cooldown unset so the next run
#     retries the cleanup; cl's systemctl reset-failed and npm cache verify
#     report [RESET FAILED]/[VERIFY FAILED] instead of unconditional success.
#     Falsifiers in tests/unit/115-p1-ux-guards.bats.
#   v86 (2026-12-13): three `up` rows that fired on a healthy box — measured with one
#     maintenance run at 13:29 GMT and each warning reproduced by hand.
#     * [15/20] the disk audit skips READ-ONLY mounts.  WSL mounts its kernel-headers
#       image (/usr/src/linux-headers-*, a fixed-size ext4 on /dev/sdb) ro and fully
#       allocated, so the row reported LOW SPACE for a mount on which nothing can be
#       freed — the same false issue v78 removed for the linux-tools VHD.  findmnt's
#       flags are the authority and the ro set is read once per audit.
#     * [6/20] `openclaw doctor` gets a measured 240 s budget.  v75's 30 s predates the
#       checks that now run: OpenClaw 2026.12.10 completes in 115 s here (advisory
#       `--json` 42 s), so the row could only ever print TIMED OUT, and the SIGKILL at
#       35 s could land inside doctor's own config/state migrations.
#     * [18/20] and `docs-sync` replay the checker's own DRIFT lines instead of
#       discarding them.  The row said "the file the check named" while the name went to
#       /dev/null, so a peer's uncommitted test (measured: five cases written at 13:22,
#       committed with the README sync at 13:37) read as unattributable drift.
#   v85 (2026-12-07): __tac_fix_loopback asks __tac_lo_has_127_0_0_2 (new) whether
#     127.0.0.2 is reachable on `lo` — literally, or via a 127.0.0.0/8 supernet, which
#     is what a default `lo` holds as 127.0.0.1/8.  The old grep for the literal
#     "127.0.0.2/" could never match that default, so the idempotent path was skipped and
#     the repair demanded sudo for an address that was already fine (measured 2026-12-07:
#     no passwordless sudo, ECONNREFUSED to 127.0.0.2:1 proving it was addressable).
#     The helper's `ip` read carries a one-line `# swallow-ok:` marker directly above it,
#     which the contracts-swallows gate requires.
#   v84 (2026-12-03): __tac_fix_loopback refuses a DUMMY `loopback0` BEFORE its idempotent
#     return — on a mirrored box `lo` can already carry 127.0.0.2/8 while a leftover dummy
#     still owns the name, so the repair reported success over broken host<->WSL forwarding.
#     Inert on a `nat` box (no loopback0) and on a mirrored box's own vmbus device; the link
#     is never deleted, another actor's interface is not this repair's to remove.
#   v83 (2026-12-03): __tac_fix_loopback adds 127.0.0.2/8 to `lo` instead of creating a dummy
#     `loopback0`, which collided with WSL mirrored networking's own loopback0 and broke
#     host<->WSL localhost forwarding (Qwen Code could not reach its daemon).
#   v82 (2026-11-10): removed __plugin_drift_check — it outlived its only caller
#     when path-installed plugins were retired; __up_oc_plugins no longer calls it.
#   v81 (2026-11-01): the R step feeds Rscript via stdin (`-`) instead of a multi-line
#   `-e` argument (WSL interop drops a multi-line arg to a Windows .exe — Rscript exits
#   5, no output — so the step read [FAILED] every run); and the plugin updater drops its
#   last two plugins, Gigabrain and Lossless-Claw (retired like OpenStinger was), so
#   [10/20] reads "[NONE - path-installed plugins retired]" instead of flagging them.
#   v80 (2026-11-01): sysinfo no longer hardcodes the "iGPU"/"CUDA" labels or a
#   two-GPU layout.  It renders an accelerator segment only when that accelerator is
#   actually present — the host profile's TAC_HOST_PROFILE_XE for the Intel Xe iGPU,
#   the runtime-detected TAC_HOST_CUDA for the discrete NVIDIA card — and labels each
#   with the profile's short name (TAC_HOST_IGPU_LABEL / TAC_HOST_GPU_LABEL).  The data
#   mapping is corrected too: the iGPU shows utilisation alone (no temperature exists
#   for it), the discrete card shows util+temp from nvidia-smi.  On the single-GPU ASUS
#   arm64 box this printed the RTX Spark card as a phantom "iGPU" and a "CUDA: 0%"
#   beside it.
#   v79 (2026-10-31): the R check also looks under "Program Files (x86)" (this box's R
#   is 32-bit), and OpenStinger is removed from the plugin updater (no longer used).
#   v78 (2026-10-31): two false issues from `up`:
#   * the disk audit no longer flags the WSL linux-tools mount (/usr/lib/linux-tools/*),
#     a fixed-size tools VHD that is 100% full by design;
#   * __tac_fix_loopback checks 127.0.0.2/8 FIRST and returns 0 when it is already up,
#     instead of demanding passwordless sudo and reporting a failure on a box whose
#     systemd unit already installed the loopback.
#   v77 (2026-10-29): the stale-process reaper protects every lane the HOST PROFILE
#   declares (LLAMA_LANE_SPECS) instead of three unit names written here — a list
#   that protected nothing on another box and stopped protecting a newly added lane
#   on this one.
#   v76 (version step; see the entries below)
#   v75 (2026-10-18): `timeout -k 5 30 openclaw doctor …` — the CLI ignores SIGTERM
#   (measured on `gateway stop`), so a plain timeout never fired.
#   v74 (version step; no changelog entry was recorded when it landed)
#   v73 (2026-10-03, card 15da0400): __update_plugin (241 lines) split into named
#   helpers — __update_plugin_npm_deps (the four duplicated dep-install blocks),
#   __update_plugin_prompt_changes (the interactive keep/discard/skip prompt) and
#   __update_plugin_pull (the no-local-changes fetch/compare/pull half).  Behaviour
#   and row text unchanged; tests/unit/30-plugin-update.bats is the oracle.
#   v72 (2026-10-02): __up_npm_cache reads npm's OWN exit status, so a failed
#   `npm cache verify` is reported as [FAILED] and counted, and the cooldown is NOT
#   recorded — the old grep pipeline reported grep's status, so a failure fell through
#   to [VERIFIED] in the success colour and was never retried (card f7d203cc).
#   v71 (2026-09-28): up reads its own metrics row back (__up_run_recorded).
#   v70 (2026-09-28): cl reads its home-directory deletions back (__cl_paths_cleared).
#   v69 (2026-09-28): logtrim reads its trim back before reporting it (__log_trim_within_bound).
#   v68 (2026-09-26): the cooldown rewrite separates a MISSING DB from an unreadable one.
#   grep reports both as rc 2, so v58's guard refused the first-ever write: on a fresh HOME
#   nothing could record a cooldown at all.  The case that catches it lives in the full
#   suite, which only the nightly runs — so the nightly sat red and unread for a day.
#   v67 (2026-09-24): the last four sites recorded — every remaining swallow in
#   this file now either carries a reason or is gone.  Row 4 -> 0.
#   v66 (2026-09-24): the last five false-clean probes report their failure — the
#   pre-update npm snapshot (the recovery net for a broken reify), cargo's outdated list,
#   BOTH callers of the broken-symlink scan (piping it into wc -l discarded find's
#   status), the systemd ghost listing, and the apt cache size ('unknown', not '0').
#   Row: 10 -> 4.
#   v65 (2026-09-24): the two INLINE markers had to be shortened to fit the 8.1.8
#   budget — an inline reason leaves a code line, so it shares the 120-character limit
#   with the code it annotates (126 -> 121 -> 115).  Inline is the only placement for a
#   continued statement's tail: a marker above it splits the statement (SC2188).
#   v64 (2026-09-24): four more sites recorded — two of them INLINE, because they
#   are the tails of continued statements where a marker above would split the statement.
#   v63 (2026-09-24): two markers re-anchored to the line DIRECTLY above their
#   site (the guard reads no further); four sites that are the TAIL of a continuation
#   are left alone — a marker there splits the statement (SC2188), measured twice.
#   v62 (2026-09-24): the four npm dependency-install sites CAPTURE npm's output
#   and print it beside the existing [DEP INSTALL FAILED] row — the failure was always
#   reported; the cause was what got discarded, which is what the git path stopped
#   doing when it grew _git_out.
#   v61 (2026-09-24): `cl`'s two rows branch on rm's status instead of claiming
#   CLEARED/EMPTIED regardless, the disk audit reports an empty df listing as a SKIP
#   rather than a clean audit, and four more probe sites carry a recorded reason.
#   v60 (2026-09-24): the post-update drift check moved out of __up_oc_plugins into
#   __plugin_drift_check — that step falls from 92 to 71 code lines (measured), and the
#   drift outcome becomes a unit with its own tests.  Correction: it was NOT over the
#   100-line mark; excluding comments had already taken it under, and the claim made when
#   the extraction was planned was stale.
#   v59 (2026-09-24): the [3/20] npm list and outdated probes and the [11/20] pip
#   probe now report a failed READ instead of a plausible success — and the pip one was
#   not merely silent: `pip list --outdated --format=freeze` is INVALID (pip exits 1), the
#   error was swallowed, so the step reported ALREADY UP TO DATE on every run and never
#   upgraded anything.  It reads --format=json now.  A plugin that is not installed also
#   counts into errCount (Wayne's call).
#   v58 (2026-09-24): five of the accepted report/probe fixes — the cooldown
#   rewrite refuses to rebuild from an unreadable DB (grep rc over 1), the three
#   sqlite3 probes in check-graph-integrity report [CHECK FAILED] and return 2
#   instead of reading a broken DB as a clean graph, copy_path reports a failed copy,
#   a failed metrics write says [NOT WRITTEN], and a failed loopback repair reaches
#   errCount.  The npm/pip probe fixes are the next change-set.
#   v57 (2026-09-24): the third fail-closed input — the protect list.  A unit whose
#   MainPID could not be read was silently treated as "not protected", which is the
#   restart-storm hazard the list exists to prevent; a stopped unit and an absent one
#   both answer rc 0 with an empty pid (measured), so a non-zero rc is a failure and now
#   stops the reap.  Case 5 of tests/unit/31-stale-reap-safety.bats pins it.
#   v56 (2026-09-24): the stale-process reap now fails CLOSED on both of its inputs —
#   the boot-guard mtime and the LLM_PORT listener.  Each was a swallow whose empty
#   result was read as a fact: an unreadable mtime read as "very old" (so the guard did
#   not skip) and an unresolvable port read as "nobody is listening" (which removes the
#   `pid == _port_owner` protection from EVERY candidate).  Neither the `ss` nor the
#   /proc/net/tcp probe can now answer "nothing is listening" unless it actually
#   answered, and a listener nobody can name is not "no listener".  Pinned by
#   tests/unit/31-stale-reap-safety.bats, the step's first test net.
#   v55 (2026-09-24): 21 of this file's 65 unclassified swallow sites now carry a
#   `# swallow-ok:` reason, and its baseline row falls 65 -> 44.  The 44 left are
#   either sites whose failure degrades into a plausible success — brought to Wayne as
#   candidates, deliberately not decided here — or sites whose consumer has not been
#   read yet.  NOT a behaviour change: comments only.
#   v54 (2026-09-24): the plugin step's summary stopped calling a missing-or-failed
#   plugin "ALREADY UP TO DATE".  __update_plugin now returns 3 for "not updated, and
#   not current" (its rc 1 means CURRENT, which is all a caller may report as up to
#   date), the step counts those separately, and a rc-2 failure reaches errCount.
# ==============================================================================
# 8. MAINTENANCE & UTILS
# ==============================================================================
# @modular-section: maintenance
# @depends: constants, design-tokens, ui-engine, telemetry
# @exports: __cleanup_temps, __check_cooldown, __set_cooldown, get-ip, up, cl,
#   copy_path, sysinfo, logtrim, docs-sync

# Globals assigned by sibling modules at source time, named here instead of
# relying on a file-wide `disable=SC2154` (removed 2026-09-15): shellcheck lints
# each module in isolation and cannot see an assignment made elsewhere, so the
# module declares what it consumes.
#   colours      — 03-design-tokens.sh (as `readonly`)
#   CooldownDB   — 07-telemetry.sh
#   ErrorLogPath — 01-constants.sh
# `:=` assigns ONLY when the variable is unset, so this is a runtime no-op and is
# safe against the `readonly` in 03 (a plain C_Dim="$C_Dim" would abort).
: "${C_Text:=}"
: "${C_Reset:=}"
: "${C_Dim:=}"
: "${C_Warning:=}"
: "${C_Error:=}"
: "${C_Success:=}"
: "${C_Highlight:=}"
: "${C_Info:=}"
: "${CooldownDB:=}"
: "${ErrorLogPath:=}"

# ---------------------------------------------------------------------------
# __cleanup_temps — Remove temp files from known safe locations only.
# Only cleans python-*.exe and .pytest_cache from $PWD. Does NOT remove
# *.log files (too dangerous in arbitrary directories). Used by cl().
# ---------------------------------------------------------------------------
function __cleanup_temps() {
    local count=0
    local f
    local _had_nullglob=0; shopt -q nullglob && _had_nullglob=1
    shopt -s nullglob
    for f in python-*.exe .pytest_cache
    do
        if [[ -e "$f" ]]
        then
            rm -rf "$f" && count=$(( count + 1 ))
        fi
    done
    (( _had_nullglob )) || shopt -u nullglob
    echo "$count"
}

# ---------------------------------------------------------------------------
# __check_cooldown — Check if a maintenance task's 7-day cooldown has expired.
# Usage: __check_cooldown <key> <now_timestamp> <result_var> [force_mode]
# Returns 0 if cooldown has expired (task should run), 1 if still active.
# On return 1, sets result_var to remaining time (e.g. "6d 12h").
# Uses nameref to avoid subshell overhead (called 5+ times per `up` run).
# Dependencies: $CooldownDB must be set and touchable.
# If force_mode=1, always returns 0 (skip cooldown for testing).
#
# RACE CONDITION FIX: Uses flock for exclusive access to CooldownDB during
# check+set to prevent two parallel `up` runs from both passing the check.
# ---------------------------------------------------------------------------
# Module-level sink variable for nameref when caller doesn't provide one.
# This ensures __check_cooldown works even if caller doesn't declare _cd_sink.
# Uses a highly unique name to avoid accidental shadowing by caller code.
_TAC_MAINT_CD_SINK=""
# Check whether a maintenance action is still inside its cooldown window.
function __check_cooldown() {
    local key="$1" now="$2" force_mode="${4:-0}"
    local -n __cd_result="${3:-_TAC_MAINT_CD_SINK}"

    # Force mode: always run (for testing)
    if (( force_mode == 1 ))
    then
        __cd_result=""
        return 0
    fi

    # Per-key cooldown periods (default 7 days)
    local cooldown
    case "$key" in
        apt_index)  cooldown=$COOLDOWN_DAILY  ;;  # 24 hours - security index
        apt)        cooldown=$COOLDOWN_WEEKLY ;;  # 7 days  - package upgrades
        *)          cooldown=$COOLDOWN_WEEKLY ;;  # 7 days  - everything else
    esac

    # Use flock for exclusive access to prevent race conditions
    # Ensure the cooldown DB directory exists before opening the lock FD —
    # a first-ever check may run before any __set_cooldown created it.
    # swallow-ok: best-effort mkdir; the flock redirect on the line after the block fails loudly (and errexit returns non-zero) if the directory could not be made
    mkdir -p "$(dirname "$CooldownDB")" 2>/dev/null || true
    local last_run diff
    {
        flock -x 200 || return 1
        # swallow-ok: an absent or unreadable DB means "never run", which the ${last_run:-0} directly below is the expected default for
        last_run=$(grep "^${key}=" "$CooldownDB" 2>/dev/null | tail -n 1 | cut -d= -f2)
        last_run=${last_run:-0}
        diff=$(( now - last_run ))
        if (( diff < cooldown ))
        then
            local remaining=$(( cooldown - diff ))
            local days=$(( remaining / 86400 ))
            local hours=$(( (remaining % 86400) / 3600 ))
            if (( days > 0 ))
            then
                __cd_result="${days}d ${hours}h"
            else
                __cd_result="${hours}h"
            fi
            return 1
        fi
        __cd_result=""
        return 0
    } 200>"$CooldownDB.lock"
}

# ---------------------------------------------------------------------------
# __set_cooldown — Record that a maintenance task was just completed.
# Usage: __set_cooldown <key> <now_timestamp>
# RACE CONDITION FIX: Uses flock for exclusive access during update.
# ---------------------------------------------------------------------------
function __set_cooldown() {
    local key="$1" now="$2"
    # swallow-ok: same best-effort mkdir as __check_cooldown; the rewrite below fails loudly if the directory is not there
    mkdir -p "$(dirname "$CooldownDB")" 2>/dev/null || true
    # Rewrite the cooldown database: remove old entry, append new timestamp.
    # Use flock for exclusive access to prevent race conditions with __check_cooldown
    {
        flock -x 200 || return 1
        # grep exits 1 when nothing matched, which is the ordinary "this is the first
        # key" case; anything ABOVE that means the DB could not be read, and rewriting
        # from an unreadable source would drop every OTHER step's cooldown — so say so
        # and leave the file alone.
        #
        # An ABSENT DB reports rc 2 as well, because grep cannot open it — but that is the
        # first-ever write, not a failed read.  The file's own existence separates the two;
        # without that test the first cooldown refuses on a fresh HOME and no step can ever
        # record one (full-suite case 308, which only the nightly runs).
        local _others="" _grep_rc=0
        # swallow-ok: grep's exit status is checked on the next line: 1 is the ordinary no-match, over 1 skips only an existing file
        _others=$(grep -v "^${key}=" "$CooldownDB" 2>/dev/null) || _grep_rc=$?
        if (( _grep_rc > 1 )) && [[ -e "$CooldownDB" ]]
        then
            __tac_line "Cooldown DB" "[REWRITE SKIPPED - cannot read ${CooldownDB##*/}]" "$C_Warning"
            return 1
        fi
        {
            [[ -n "$_others" ]] && printf '%s\n' "$_others"
            printf '%s=%s\n' "$key" "$now"
        } > "${CooldownDB}.tmp" && mv "${CooldownDB}.tmp" "$CooldownDB"
    } 200>"$CooldownDB.lock"
}

# ---------------------------------------------------------------------------
# __docs_sync_check — Compare a few generated repo facts against README.md.
# Lightweight guardrail only: warns on obvious drift, does not rewrite docs.
# Delegates to tools/docs-sync-check.sh — the single source of truth for the
# README drift check, also run by CI (which fails the build on drift).
# Usage: __docs_sync_check [report]
#   report — on drift, replay the checker's own DRIFT/ERROR lines.  Without it the row
#            said "the file the check named" while the name went to /dev/null, so the
#            reader could not tell a stale README from a peer's uncommitted test file.
# @returns 0 if the tracked facts match, 1 if README drift is detected.
# ---------------------------------------------------------------------------
function __docs_sync_check() {
    local mode="${1:-quiet}"
    local check_script="${TACTICAL_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/tools/docs-sync-check.sh"
    if [[ -x "$check_script" ]]
    then
        local out rc=0 _line
        # The assignment itself carries the checker's status; `|| rc=$?` keeps that
        # status without letting a non-zero read as "nothing was said".
        out=$("$check_script" 2>&1) || rc=$?
        if (( rc != 0 )) && [[ "$mode" == "report" ]]
        then
            while IFS= read -r _line
            do
                case "$_line" in
                    "  DRIFT:"*|"  ERROR:"*|"DOCS DRIFT"*) printf '%s\n' "$_line" ;;
                    # The checker's OK lines stay out of the row: only a failure needs naming.
                    *) ;;
                esac
            done <<< "$out"
        fi
        return "$rc"
    fi
    return 1
}

# ---------------------------------------------------------------------------
# docs-sync — Run a lightweight README drift check against current repo facts.
# @returns 0 if docs are in sync, 1 if drift is detected.
# ---------------------------------------------------------------------------
function docs-sync() {
    if __docs_sync_check report
    then
        __tac_info "Docs Sync" "[OK]" "$C_Success"
        return 0
    fi
    __tac_info "Docs Sync" "[DRIFT DETECTED - update the file named above]" "$C_Warning"
    return 1
}

# ---------------------------------------------------------------------------
# get-ip — Show WSL Ubuntu IP and external WAN IP.
# Renamed from ip() to avoid shadowing /usr/bin/ip (used by WSL loopback fix).
# ---------------------------------------------------------------------------
function get-ip() {
    local wsl_ip
    wsl_ip=$(hostname -I | awk '{print $1}')
    [[ -z "$wsl_ip" ]] && wsl_ip="UNKNOWN"
    __tac_info "WSL Ubuntu IP" "[$wsl_ip]" "$C_Success"

    local ext_ip
    ext_ip=$(curl -s --connect-timeout 2 https://api.ipify.org)
    [[ -z "$ext_ip" ]] && ext_ip="TIMEOUT / UNAVAILABLE"
    local wan_color=$C_Warning
    if [[ $ext_ip == TIMEOUT* ]]
    then
        wan_color=$C_Error
    fi
    __tac_info "External WAN IP" "[$ext_ip]" "$wan_color"
}

# ---------------------------------------------------------------------------
# __up_connectivity — [1/20] Check internet connectivity via ping.
# Part of the 20-step maintenance pipeline. No cooldown — always runs.
# ---------------------------------------------------------------------------
function __up_connectivity() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"

    # [1/20] Connectivity
    if ping -c 1 -W 2 github.com >/dev/null 2>&1
    then
        __tac_line "[1/20] Internet Connectivity" "[ESTABLISHED]" "$C_Success"
    else
        __tac_line "[1/20] Internet Connectivity" "[LOST]" "$C_Error"
        _up_err=$(( _up_err + 1 ))
    fi
}

# ---------------------------------------------------------------------------
# __up_apt_update — [2/20] APT index refresh (24h cooldown) + upgrade (7d).
# Dual cooldown: updates index on apt_index expiry, upgrades on apt expiry.
# ---------------------------------------------------------------------------
function __up_apt_update() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"
    local hours_left=""

    # [2/20] Linux Update — APT index (24h cooldown) + upgrade (7d cooldown).
    # Logic:
    #   1. If apt_index cooldown (24h) expired → update index only
    #   2. If apt cooldown (7d) expired → upgrade packages (updates index if not already done)
    #   3. If only index was refreshed → show that
    #   4. If both cached → show "CACHED"
    local apt_did_update=0
    if __check_cooldown "apt_index" "$now" hours_left "$force_mode"
    then
        if sudo apt update >/dev/null 2>&1
        then
            apt_did_update=1
            __set_cooldown "apt_index" "$now"
        else
            __tac_line "[2/20] Linux Update" "[INDEX UPDATE FAILED]" "$C_Warning"
            _up_err=$(( _up_err + 1 ))
        fi
    fi
    if __check_cooldown "apt" "$now" hours_left "$force_mode"
    then
        if (( apt_did_update == 0 ))
        then
            if sudo apt update >/dev/null 2>&1
            then
                apt_did_update=1
                __set_cooldown "apt_index" "$now"
            else
                __tac_line "[2/20] Linux Update" "[INDEX UPDATE FAILED]" "$C_Warning"
                _up_err=$(( _up_err + 1 ))
            fi
        fi
        # Check for upgradable packages first
        local upgradable
        # swallow-ok: this count only picks the row's WORDING below; apt's own exit status is what decides whether an upgrade happened, and it is checked
        upgradable=$(apt list --upgradable 2>/dev/null | grep -cv "^Listing")

        # Dry-run first to detect dependency issues before actual upgrade
        if ! sudo apt upgrade --dry-run -y --no-install-recommends >/dev/null 2>&1
        then
            __tac_line "[2/20] Linux Update" "[DRY-RUN FAILED]" "$C_Warning"
            _up_err=$(( _up_err + 1 ))
        else
            sudo apt upgrade -y --no-install-recommends >/dev/null 2>&1
            local apt_rc=$?
            if (( apt_rc == 0 ))
            then
                # The autoremove rc is part of the verdict: it used to be
                # silenced and unread, so a failed cleanup still printed
                # [PACKAGES UPDATED] and set the cooldown that suppressed
                # the retry (claimed success, P1 fix 5).
                local _autoremove_rc=0
                sudo apt autoremove -y >/dev/null 2>&1 || _autoremove_rc=$?
                if (( _autoremove_rc != 0 ))
                then
                    __tac_line "[2/20] Linux Update" \
                        "[AUTOREMOVE FAILED - upgrade done, cleanup owed]" "$C_Warning"
                    _up_err=$(( _up_err + 1 ))
                    # No cooldown: the next run must retry the cleanup
                    # rather than read this one as fully done.
                elif (( upgradable > 0 ))
                then
                    __tac_line "[2/20] Linux Update" "[PACKAGES UPDATED]" "$C_Success"
                    __set_cooldown "apt" "$now"
                    # apt upgrade does not refresh the package index — only mark
                    # the index fresh when this run actually refreshed it.
                    (( apt_did_update == 1 )) && __set_cooldown "apt_index" "$now"
                else
                    __tac_line "[2/20] Linux Update" "[ALREADY UP TO DATE]" "$C_Success"
                    __set_cooldown "apt" "$now"
                    (( apt_did_update == 1 )) && __set_cooldown "apt_index" "$now"
                fi
            else
                __tac_line "[2/20] Linux Update" "[FAILED]" "$C_Error"
                _up_err=$(( _up_err + 1 ))
            fi
        fi
    else
        if (( apt_did_update ))
        then
            __tac_line "[2/20] Linux Update" "[INDEX REFRESHED]" "$C_Success"
        else
            __tac_line "[2/20] Linux Update" "[CACHED - ${hours_left} LEFT]" "$C_Dim"
        fi
    fi
}

# ---------------------------------------------------------------------------
# __npm_global_snapshot — Print "name@version" for every globally installed
# package, one per line (empty when npm cannot report the set).
#
# Why this exists: `npm update -g` reifies the WHOLE global root, and a failure
# mid-reify leaves it EMPTY rather than unchanged.  Measured 2026-09-22: an
# ENOTEMPTY on npm's staging directory removed all ten installed packages —
# including the gateway's own install and the openclaw CLI — while the step
# reported [FAILED] and carried on.  The snapshot is what makes that recoverable.
# ---------------------------------------------------------------------------
function __npm_global_snapshot() {
    # A failed read must not look like an empty global root: the caller uses this to decide
    # what was LOST, so "nothing recorded" and "nothing installed" are different claims.
    local _out="" _rc=0
    _out=$(npm ls -g --depth=0 --json 2>&1) || _rc=$?
    if (( _rc != 0 ))
    then
        # No stderr note: stdout is the snapshot DATA, and this path returns none.  The
        # caller prints [CHECK FAILED - no pre-update snapshot] and counts it (10.7 of §18.3
        # counts hand-written >&2, and a row the run already prints is the better report).
        return 1
    fi
    # swallow-ok: a parse probe: the function's status is jq's, and the caller reports a non-zero status as CHECK FAILED
    printf '%s\n' "$_out" | jq -r '.dependencies // {} | to_entries[] | "\(.key)@\(.value.version)"' 2>/dev/null
}

# ---------------------------------------------------------------------------
# __npm_global_missing <snapshot> — Print the "name@version" specs from
# <snapshot> whose NAME is no longer installed.  Names, not versions: a package
# may legitimately move version during an update, and only disappearance is the
# damage being repaired here.
# ---------------------------------------------------------------------------
function __npm_global_missing() {
    local _snap="$1" _spec _name
    local -A _installed=()
    while IFS= read -r _spec
    do
        [[ -n "$_spec" ]] || continue
        _installed["${_spec%@*}"]=1
    done < <(__npm_global_snapshot)
    while IFS= read -r _spec
    do
        [[ -n "$_spec" ]] || continue
        _name="${_spec%@*}"
        [[ -n "${_installed[$_name]:-}" ]] || printf '%s\n' "$_spec"
    done <<< "$_snap"
    return 0
}

# ---------------------------------------------------------------------------
# __up_npm_cargo — [3-4/20] NPM global packages + Cargo crates.
# Both share a single "npm_cargo" cooldown. When cached, outputs both lines.
# ---------------------------------------------------------------------------
function __up_npm_cargo() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"
    local hours_left=""

    # [3/20] NPM / Cargo
    if __check_cooldown "npm_cargo" "$now" hours_left "$force_mode"
    then
        local npm_did_update=0 cargo_did_update=0 pkg_err=0 npm_deferred=0

        # NPM: Only run if npm is installed and has global packages
        if command -v npm >/dev/null 2>&1
        then
            # Check if there are any global packages to update (exclude npm itself)
            local global_pkgs update_output _npm_ls="" _npm_ls_rc=0
            _npm_ls=$(npm list -g --depth=0 2>&1) || _npm_ls_rc=$?
            global_pkgs=$(printf '%s\n' "$_npm_ls" | grep -v "^npm$" | grep -v "^$" | tail -n +2)

            if (( _npm_ls_rc != 0 ))
            then
                # Measured 2026-09-24: `npm list -g` exits 0 on this box, so a non-zero
                # status is a real failure — and an unread list would otherwise read as
                # "no global packages", silently skipping the whole npm half of the step.
                __tac_line "[3/20] NPM Packages" "[SKIP - cannot read the npm global list]" "$C_Warning"
            elif [[ -n "$global_pkgs" ]]
            then
                # Outdated global packages. --parseable emits
                #   <fullpath>:<name@wanted>:<name@installed>:<name@latest>:<dependedby>
                # so field 2 minus its trailing @version is the package name.
                local outdated_before
                local -a update_names=()
                local -a deferred_oc=()
                local _npm_out="" _npm_rc=0
                _npm_out=$(npm outdated -g --parseable 2>&1) || _npm_rc=$?
                outdated_before=$(printf '%s\n' "$_npm_out" | grep -v "^npm:" || echo "")
                if [[ -z "$outdated_before" && -n "$_npm_out" ]]
                then
                    # npm exits 1 BOTH when it finds outdated packages and when it fails
                    # (measured 2026-09-24), so the status cannot separate the two — what it
                    # PRINTED can, and an error must not read as "nothing outdated".
                    __tac_line "[3/20] NPM Packages" "[NOTE - npm outdated said: ${_npm_out%%$'\n'*}]" "$C_Dim"
                fi
                mapfile -t update_names < <(
                    printf '%s\n' "$outdated_before" | cut -d: -f2 | sed 's/@[^@]*$//' \
                        | grep . | grep -Ev '^(openclaw|@openclaw/)' | sort -u
                )
                mapfile -t deferred_oc < <(
                    printf '%s\n' "$outdated_before" | cut -d: -f2 | sed 's/@[^@]*$//' \
                        | grep -E '^(openclaw|@openclaw/)' | sort -u
                )
                if (( ${#deferred_oc[@]} > 0 ))
                then
                    __tac_line "[3/20] NPM OpenClaw" "[DEFERRED to the guarded window: ${deferred_oc[*]}]" "$C_Warning"
                fi

                # Snapshot the installed set BEFORE the update. `npm update -g`
                # reifies the whole root, so a failure can leave it empty rather
                # than unchanged — see __npm_global_snapshot.
                local npm_snapshot=""
                # The snapshot is the net that makes a broken reify recoverable, so a failure
                # to take it is REPORTED and counted — not silently treated as an empty root.
                if ! npm_snapshot=$(__npm_global_snapshot)
                then
                    __tac_line "[3/20] NPM Packages" "[CHECK FAILED - no pre-update snapshot]" "$C_Warning"
                    _up_err=$(( _up_err + 1 ))
                fi

                # A global npm install reifies the WHOLE global root, not just the
                # named packages, so it rewrites openclaw's install tree as well. Under
                # a running Gateway that breaks the Gateway's own module loading —
                # measured 2026-09-22 on this host: ENOENT on the hashed dist chunks,
                # `cron.list` returning UNAVAILABLE, and WhatsApp inbound messages
                # dropped; cleared only by a Gateway restart. The guard-held,
                # gateway-stopped window is the one place a global install may run on
                # this host, so defer the step while the Gateway is up (openclaw and
                # @openclaw/* are additionally never named below; `openclaw update`
                # manages them inside that window).
                local npm_rc=0 _gw_active=0
                if command -v systemctl >/dev/null 2>&1; then
                    # swallow-ok: systemctl exit code directly answers whether gateway is active
                    systemctl --user is-active -q openclaw-gateway.service 2>/dev/null && _gw_active=1
                fi
                if (( _gw_active ))
                then
                    update_output=""
                    npm_deferred=1
                elif (( ${#update_names[@]} > 0 ))
                then
                    update_output=$(npm update -g "${update_names[@]}" 2>&1)
                    npm_rc=$?
                else
                    update_output=""
                fi

                # Check for workspace/local package errors (not real failures)
                if (( npm_rc == 0 )) || [[ "$update_output" == *"Workspaces not supported for global packages"* ]]
                then
                    npm_did_update=1
                    # Check if any packages were actually updated
                    if (( npm_deferred == 1 ))
                    then
                        __tac_line "[3/20] NPM Packages" "[DEFERRED - Gateway is running]" "$C_Warning"
                    elif [[ -n "$outdated_before" ]]
                    then
                        __tac_line "[3/20] NPM Packages" "[PACKAGES UPDATED]" "$C_Success"
                    else
                        __tac_line "[3/20] NPM Packages" "[ALREADY UP TO DATE]" "$C_Success"
                    fi
                else
                    # The update failed. Check the root still holds what it held,
                    # and rebuild whatever the failure removed.
                    local -a npm_lost=()
                    if [[ -n "$npm_snapshot" ]]
                    then
                        mapfile -t npm_lost < <(__npm_global_missing "$npm_snapshot")
                    fi
                    if (( ${#npm_lost[@]} == 0 ))
                    then
                        __tac_line "[3/20] NPM Packages" "[FAILED - PACKAGES INTACT]" "$C_Warning"
                    elif npm install -g "${npm_lost[@]}" >/dev/null 2>&1
                    then
                        __tac_line "[3/20] NPM Packages" "[FAILED - RESTORED ${#npm_lost[@]} PKG]" "$C_Warning"
                    else
                        __tac_line "[3/20] NPM Packages" "[FAILED - LOST ${#npm_lost[@]} PKG]" "$C_Error"
                    fi
                    pkg_err=1
                fi
            else
                __tac_line "[3/20] NPM Packages" "[NO GLOBAL PACKAGES]" "$C_Dim"
                npm_did_update=1  # Nothing to update = success
            fi
        else
            __tac_line "[3/20] NPM Packages" "[NOT INSTALLED]" "$C_Dim"
        fi

        # Cargo: Requires cargo-install-update
        if command -v cargo >/dev/null 2>&1
        then
            # Check if cargo-update is installed (provides cargo-install-update)
            local _has_cargo_update=0
            if command -v cargo-install-update >/dev/null 2>&1
            then
                _has_cargo_update=1
            elif cargo install-update --version >/dev/null 2>&1
            then
                _has_cargo_update=1
            fi

            if (( _has_cargo_update == 1 ))
            then
                # Get list of outdated crates before update
                local outdated_crates="" _cargo_out="" _cargo_rc=0
                _cargo_out=$(cargo install-update -l 2>&1) || _cargo_rc=$?
                if (( _cargo_rc != 0 ))
                then
                    # The list only picks the row's WORDING; the update below reports itself.
                    # Parsing an error message as if it were the crate list is what this stops.
                    __tac_line "[4/20] Cargo Crates" "[NOTE - the outdated list could not be read]" "$C_Dim"
                else
                    outdated_crates=$(printf '%s\n' "$_cargo_out" | tail -n +4 | grep -v "^$" || echo "")
                fi

                if cargo install-update -a >/dev/null 2>&1
                then
                    cargo_did_update=1
                    # Check if any crates were actually updated
                    if [[ -n "$outdated_crates" ]]
                    then
                        __tac_line "[4/20] Cargo Crates" "[CRATES UPDATED]" "$C_Success"
                    else
                        __tac_line "[4/20] Cargo Crates" "[ALREADY UP TO DATE]" "$C_Success"
                    fi
                else
                    __tac_line "[4/20] Cargo Crates" "[FAILED]" "$C_Warning"
                    pkg_err=1
                fi
            else
                __tac_line "[4/20] Cargo Crates" "[SKIP - install cargo-update]" "$C_Dim"
                cargo_did_update=1  # Tool not installed = skip, not failure
            fi
        else
            __tac_line "[4/20] Cargo Crates" "[NOT INSTALLED]" "$C_Dim"
        fi

        # Set cooldown only if both succeeded (or had nothing to update)
        if (( pkg_err == 0 && npm_did_update == 1 && cargo_did_update == 1 ))
        then
            __set_cooldown "npm_cargo" "$now"
        elif (( pkg_err == 1 ))
        then
            _up_err=$(( _up_err + 1 ))
        fi
    else
        __tac_line "[3/20] NPM Packages" "[CACHED - ${hours_left} LEFT]" "$C_Dim"
        __tac_line "[4/20] Cargo Crates" "[CACHED - ${hours_left} LEFT]" "$C_Dim"
    fi
}

# ---------------------------------------------------------------------------
# __up_r_packages — [5/20] Update R packages (CRAN + Bioconductor).
# Updates both system and user R libraries with binary-only packages.
# ---------------------------------------------------------------------------
function __up_r_packages() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"
    local hours_left=""

    # [5/20] R Packages (CRAN + Bioconductor)
    # Updates R packages in both system and user libraries.
    if __check_cooldown "r_pkgs" "$now" hours_left "$force_mode"
    then
        # Find R installation (Windows or WSL)
        local _rscript=""
        if command -v Rscript >/dev/null 2>&1
        then
            _rscript="Rscript"
        else
            # WSL fallback: Windows R — the 64-bit "Program Files" and the 32-bit
            # "Program Files (x86)" install (this box's R lives in the latter).
            local _win_r
            for _win_r in \
                "/mnt/c/Program Files/R"/R-*/bin/x64/Rscript.exe \
                "/mnt/c/Program Files (x86)/R"/R-*/bin/x64/Rscript.exe \
                "/mnt/c/Program Files (x86)/R"/R-*/bin/Rscript.exe; do
                [[ -x "$_win_r" ]] && _rscript="$_win_r"
            done
        fi

        if [[ -n "$_rscript" ]]
        then
            # Run update - binary only (no compilation required)
            # This skips packages that need gcc/g++ (Rtools)
            local update_output
            # R is read from stdin (`-`), not a multi-line `-e`: WSL interop drops a
            # multi-line argument to a Windows Rscript.exe (it exits 5, no output), so
            # the old `-e "<multi-line>"` form read as [FAILED] on every run.
            update_output=$(timeout 180 "$_rscript" - 2>&1 <<'RSCRIPT'
options(repos = c(CRAN = 'https://cloud.r-project.org'))
pkgs <- old.packages()
if (is.null(pkgs)) {
    cat('NONE')
} else {
    cat('HAS_UPDATES')
    # Update binary packages only (no compilation)
    update.packages(ask = FALSE, checkBuilt = TRUE, quiet = FALSE, type = 'both')
}
RSCRIPT
            )

            if [[ "$update_output" == *"HAS_UPDATES"* ]]
            then
                __tac_line "[5/20] R Packages" "[PACKAGES UPDATED]" "$C_Success"
                # Check if any packages failed due to missing compilers
                if [[ "$update_output" == *"gcc"*"No such file"* ]] || [[ "$update_output" == *"g++"*"No such file"* ]] || [[ "$update_output" == *"compilation failed"* ]]
                then
                    printf '\n%s\n' "${C_Warning}Note: Some packages need Rtools (gcc/g++) to compile.${C_Reset}"
                    printf '%s\n' "      Install Rtools from: https://cran.r-project.org/bin/windows/Rtools/"
                    printf '%s\n' "      Or skip these packages (binary-only updates completed)."
                fi
            elif [[ "$update_output" == *"NONE"* ]]
            then
                __tac_line "[5/20] R Packages" "[ALREADY UP TO DATE]" "$C_Success"
            else
                __tac_line "[5/20] R Packages" "[FAILED]" "$C_Warning"
            fi
            __set_cooldown "r_pkgs" "$now"
        else
            __tac_line "[5/20] R Packages" "[NOT INSTALLED]" "$C_Dim"
        fi
    else
        __tac_line "[5/20] R Packages" "[CACHED - ${hours_left} LEFT]" "$C_Dim"
    fi
}

# ---------------------------------------------------------------------------
# __up_openclaw_doctor — [6/20] Run openclaw doctor for health check.
# Verifies OpenClaw framework is healthy using doctor command.
# ---------------------------------------------------------------------------
function __up_openclaw_doctor() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"
    local hours_left=""

    # [6/20] OpenClaw verification — runs 'openclaw doctor' for real health check.
    # --non-interactive: skip all prompts (safe for unattended maintenance).
    # --no-workspace-suggestions: suppress noisy "workspace not optimised" hints.
    if __check_cooldown "openclaw" "$now" hours_left "$force_mode"
    then
        if [[ "$__TAC_OPENCLAW_OK" == "1" ]]
        then
            local doc_rc
            # 240 s is the measured budget, not a guess.  Measured 2026-12-13 on this box
            # (OpenClaw 2026.12.10): `doctor --non-interactive` completes in 115 s and the
            # lighter advisory `doctor --json` takes 42 s, so v75's 30 s cap could only ever
            # report TIMED OUT — and its SIGKILL at 35 s can land inside doctor's own config
            # and state migrations.  The step runs once per 7-day cooldown, so the ceiling
            # costs a weekly worst case, never a hang in the common path.
            timeout -k 5 240 openclaw doctor --non-interactive --no-workspace-suggestions >/dev/null 2>&1
            doc_rc=$?
            if (( doc_rc == 0 ))
            then
                __tac_line "[6/20] OpenClaw Framework" "[VERIFIED HEALTHY]" "$C_Success"
            elif (( doc_rc == 124 ))
            then
                __tac_line "[6/20] OpenClaw Framework" "[TIMED OUT]" "$C_Warning"
                _up_err=$(( _up_err + 1 ))
            else
                __tac_line "[6/20] OpenClaw Framework" "[ISSUES FOUND - run oc doc-fix]" "$C_Warning"
                _up_err=$(( _up_err + 1 ))
            fi
            __set_cooldown "openclaw" "$now"
        else
            __tac_line "[6/20] OpenClaw Framework" "[NOT INSTALLED]" "$C_Dim"
        fi
    else
        __tac_line "[6/20] OpenClaw Framework" "[CACHED - ${hours_left} LEFT]" "$C_Dim"
    fi
}

# __update_plugin — Helper function to update a single plugin with change handling.
# Usage: __update_plugin <path> <remote_pattern> <label> [interactive]
# Returns: 0 = changed · 1 = benign no-op, ALREADY CURRENT · 2 = FAILED (fetch
#          failed, no upstream, diverged, deps did not install) · 3 = NOT UPDATED, and
#          not because it was current (not installed, not a git checkout, a foreign
#          remote, local changes left alone).
#          The four must stay distinct: both callers count updates from rc 0, only 2 is
#          an error to surface, and only 1 lets a caller say "up to date".  3 exists
#          because reporting it as 1 is exactly how a fleet with NOTHING installed — or
#          one whose update failed — came to read as "[ALREADY UP TO DATE]"; see the
#          summary in __up_oc_plugins.  `label` is the caller's whole row prefix, and
#          `interactive` gates the local-changes menu — 0 for a caller that must
#          never prompt; even at 1 it still needs a terminal, so a service-run `up`
#          degrades to the safe skip.
#
# MODULE SCOPE since 2026-09-24 — it used to be nested inside __up_oc_plugins, which
# made it unaddressable (nothing could call it from elsewhere, and nothing could
# test it), while 09e's `oc-plugin-update` had grown a second, diverging copy of the
# same git logic for the same three plugins.  Its policy: it never CREATES a
# checkout — a missing path is reported and returns 3, and the caller decides
# whether to clone.  The outcomes below are pinned by
# tests/unit/30-plugin-update.bats, the net the de-duplication lands behind.
# __update_plugin_npm_deps <path> <status_line> — install the plugin's node deps
# when it has a package.json.  Returns 1 (and names it) when the install failed, so
# the caller reports [DEP INSTALL FAILED] and still returns 2 after the update row.
function __update_plugin_npm_deps() {
    local _path="$1" _status_line="$2"
    local _npm_dep_out=""
    if [[ -f "$_path/package.json" ]] && command -v npm >/dev/null 2>&1
    then
        if ! _npm_dep_out=$(npm install --prefix "$_path" --silent 2>&1)
        then
            __tac_line "$_status_line" "[DEP INSTALL FAILED - plugin may not load]" "$C_Warning"
            if [[ -n "$_npm_dep_out" ]]
            then
                printf '%s\n' "  ${C_Dim}${_npm_dep_out}${C_Reset}"
            fi
            return 1
        fi
    fi
    return 0
}

# __update_plugin_prompt_changes <path> <name> <status_line> <local_changes> — the
# interactive keep/discard/skip prompt a checkout with local changes gets.  Returns
# the run's rc: 0 updated, 2 failed/diverged, 3 skipped.
function __update_plugin_prompt_changes() {
    local _path="$1" _name="$2" _status_line="$3" _local_changes="$4"
    local _choice _dep_failed=0
    # Format prompt within table border for continuity
    printf '\n%s\n' "║$(printf '─%.0s' {1..76})║"
    printf '║ %s %-70s ║\n' "${C_Warning}Warning:${C_Reset}" "$_name — local changes detected:"
    echo "$_local_changes" | head -5 | while read -r line; do
        printf '║   %-70s ║\n' "${line:0:70}"
    done
    [[ $(wc -l <<< "$_local_changes") -gt 5 ]] && printf '║   %-70s ║\n' "... and more"
    printf '%s\n' "║$(printf '─%.0s' {1..76})║"
    printf '║ %-70s ║\n' "Choose an option:"
    printf '║   %-70s ║\n' "[1] Keep local changes (stash → pull → reapply)"
    printf '║   %-70s ║\n' "[2] Discard local changes (hard reset to remote)"
    printf '║   %-70s ║\n' "[3] Skip update (keep as-is)"
    printf '║ %-70s ║\n' "Selection: "
    printf '\e[74C'  # Move cursor to column 74 (after "Selection: ")
    read -r _choice
    printf '\e[0m'  # Reset

    case "$_choice" in
        1)
            # Stash, pull, then pop
            if git -C "$_path" stash push -m "pre-update backup" >/dev/null 2>&1
            then
                # Had something to stash — pull then reapply
                if git -C "$_path" pull --ff-only >/dev/null 2>&1
                then
                    __update_plugin_npm_deps "$_path" "$_status_line" || _dep_failed=1
                    if git -C "$_path" stash pop >/dev/null 2>&1
                    then
                        __tac_line "$_status_line" "[UPDATED (changes preserved)]" "$C_Success"
                    else
                        # Pop failed (usually a conflict): the local
                        # changes are still in the stash, so do NOT
                        # report them as preserved.
                        __tac_line "$_status_line" \
                            "[UPDATED - LOCAL CHANGES STILL STASHED]" "$C_Warning"
                    fi
                    if (( _dep_failed == 1 ))
                    then
                        return 2  # 2 = FAILED: updated, but its deps did not install
                    fi
                    return 0
                else
                    # swallow-ok: the pop's own failure is what this branch reports — the row below says the changes are still stashed
                    git -C "$_path" stash pop >/dev/null 2>&1 || true
                    __tac_line "$_status_line" "[DIVERGED (manual merge needed)]" "$C_Warning"
                    return 2  # 2 = FAILED: the stash could not be reapplied
                fi
            else
                # Nothing to stash — changes are staged or untracked
                # Just try to pull
                if git -C "$_path" pull --ff-only >/dev/null 2>&1
                then
                    __update_plugin_npm_deps "$_path" "$_status_line" || _dep_failed=1
                    __tac_line "$_status_line" "[UPDATED]" "$C_Success"
                    if (( _dep_failed == 1 ))
                    then
                        return 2  # 2 = FAILED: updated, but its deps did not install
                    fi
                    return 0
                else
                    __tac_line "$_status_line" "[DIVERGED (manual merge needed)]" "$C_Warning"
                    return 2  # 2 = FAILED: the pull needs a manual merge
                fi
            fi
            ;;
        2)
            # Hard reset to remote. Fetch and reset are checked separately
            # and HEAD is read back: both commands used to be silenced with
            # their rc unread, so an offline fetch still printed
            # [OVERWRITTEN] over a checkout that never moved (P1 fix 5).
            if ! git -C "$_path" fetch origin >/dev/null 2>&1
            then
                __tac_line "$_status_line" \
                    "[OVERWRITE FAILED - fetch failed, local changes kept]" "$C_Error"
                return 2  # 2 = FAILED: nothing was overwritten
            fi
            if ! git -C "$_path" reset --hard origin/HEAD >/dev/null 2>&1
            then
                __tac_line "$_status_line" \
                    "[OVERWRITE FAILED - reset to origin/HEAD failed]" "$C_Error"
                return 2  # 2 = FAILED: the reset did not land
            fi
            local _head="" _remote_head=""
            # swallow-ok: unreadable HEAD reads empty, and empty fails the comparison below
            _head=$(git -C "$_path" rev-parse HEAD 2>/dev/null)
            # swallow-ok: same read-back — an unreadable origin/HEAD must fail the comparison, not pass it
            _remote_head=$(git -C "$_path" rev-parse origin/HEAD 2>/dev/null)
            if [[ -z "$_head" || "$_head" != "$_remote_head" ]]
            then
                __tac_line "$_status_line" \
                    "[OVERWRITE FAILED - HEAD is not origin/HEAD after reset]" "$C_Error"
                return 2  # 2 = FAILED: reset claimed success, read-back disagrees
            fi
            __update_plugin_npm_deps "$_path" "$_status_line" || _dep_failed=1
            __tac_line "$_status_line" "[OVERWRITTEN (local changes discarded)]" "$C_Warning"
            if (( _dep_failed == 1 ))
            then
                return 2  # 2 = FAILED: overwritten, but its deps did not install
            fi
            return 0
            ;;
        *)
            __tac_line "$_status_line" "[SKIPPED (has local changes)]" "$C_Dim"
            return 3  # 3 = NOT UPDATED: the local changes are the user's, not ours to discard
            ;;
    esac
}

# __update_plugin_pull <path> <status_line> — the no-local-changes half: fetch,
# compare ahead/behind, and pull --ff-only when behind.  Returns the run's rc.
function __update_plugin_pull() {
    local _path="$1" _status_line="$2"
    # A failed fetch (offline / no origin) must NOT read as "up to date":
    # empty operands compare equal to 0 in bash, so validate first.
    local _git_out _ahead_behind _ahead _behind
    if ! _git_out=$(git -C "$_path" fetch origin 2>&1)
    then
        __tac_line "$_status_line" "[CHECK FAILED - fetch]" "$C_Warning"
        if [[ -n "$_git_out" ]]
        then
            printf '%s\n' "  ${C_Dim}${_git_out}${C_Reset}"
        fi
        return 2  # 2 = FAILED: the remote could not be read at all
    fi
    # swallow-ok: a failed read yields empty operands, which the integer validation two lines down turns into [CHECK FAILED - no upstream] and rc 2
    _ahead_behind=$(git -C "$_path" rev-list --left-right --count HEAD...origin/HEAD 2>/dev/null)
    _ahead=$(cut -f1 <<< "$_ahead_behind")
    _behind=$(cut -f2 <<< "$_ahead_behind")
    if ! [[ "$_ahead" =~ ^[0-9]+$ && "$_behind" =~ ^[0-9]+$ ]]
    then
        __tac_line "$_status_line" "[CHECK FAILED - no upstream]" "$C_Warning"
        return 2  # 2 = FAILED: there is no upstream to compare against
    fi

    if [[ "$_behind" -eq 0 && "$_ahead" -eq 0 ]]
    then
        # Already at latest — nothing to pull
        __tac_line "$_status_line" "[ALREADY UP TO DATE]" "$C_Success"
        return 1
    elif [[ "$_behind" -gt 0 ]]
    then
        # Behind remote — pull
        local _dep_failed=0
        if _git_out=$(git -C "$_path" pull --ff-only 2>&1)
        then
            __update_plugin_npm_deps "$_path" "$_status_line" || _dep_failed=1
            __tac_line "$_status_line" "[UPDATED]" "$C_Success"
            if (( _dep_failed == 1 ))
            then
                return 2  # 2 = FAILED: updated, but its deps did not install
            fi
            return 0
        else
            __tac_line "$_status_line" "[DIVERGED (manual merge needed)]" "$C_Warning"
            if [[ -n "$_git_out" ]]
            then
                printf '%s\n' "  ${C_Dim}${_git_out}${C_Reset}"
            fi
            return 2  # 2 = FAILED: the pull needs a manual merge
        fi
    else
        # Ahead of remote (local commits) — don't overwrite
        __tac_line "$_status_line" "[AHEAD OF REMOTE ($_ahead commit(s))]" "$C_Dim"
        return 3  # 3 = NOT UPDATED: local commits ahead of the remote are not ours to drop
    fi
}

# __update_plugin <path> <remote_pattern> <name> [interactive] — update (or skip)
# one plugin checkout, returning the outcome code the [10/20] row reports:
# 0 updated, 1 already current, 2 failed, 3 not updated.  Delegates the two heavy
# halves to __update_plugin_prompt_changes and __update_plugin_pull.
function __update_plugin() {
    local _path="$1" _remote_pattern="$2" _name="$3" _interactive="${4:-0}"
    local _status_line="$_name"

    if [[ ! -d "$_path" ]]
    then
        __tac_line "$_status_line" "[NOT INSTALLED]" "$C_Dim"
        return 3  # 3 = NOT UPDATED: there is nothing at this path to update
    fi

    if [[ ! -d "$_path/.git" ]]
    then
        __tac_line "$_status_line" "[INSTALLED (local)]" "$C_Dim"
        return 3  # 3 = NOT UPDATED: not a checkout, so there is nothing to pull
    fi

    local _remote
    # swallow-ok: a probe whose failure IS the answer — an unreadable origin falls to the empty string, and the [SKIP - custom remote] branch below names it
    _remote=$(git -C "$_path" remote get-url origin 2>/dev/null || echo "")
    if [[ "$_remote" != *"$_remote_pattern"* ]]
    then
        __tac_line "$_status_line" "[SKIP - custom remote]" "$C_Dim"
        # The pair below used to print only in 09e's own copy of this logic; keeping
        # it here means the manual command loses no detail when it delegates instead.
        __tac_info "  Current" "$_remote" "$C_Dim"
        __tac_info "  Expected" "$_remote_pattern" "$C_Dim"
        return 3  # 3 = NOT UPDATED: a foreign remote is not ours to move
    fi

    # Check for local changes
    local _local_changes
    # swallow-ok: a failed status read falls to "no local changes", and the ff-only pull below REFUSES rather than overwrite them ("Your local changes would be overwritten"), which lands in the DIVERGED branch and returns 2
    _local_changes=$(git -C "$_path" status --porcelain 2>/dev/null)

    if [[ -n "$_local_changes" ]]
    then
        # Local changes detected — ask the user, but only when the caller opted in
        # AND there is a terminal to ask on.
        if [[ "$_interactive" == "1" ]] && [[ -t 0 ]]
        then
            __update_plugin_prompt_changes "$_path" "$_name" "$_status_line" "$_local_changes"
            return $?
        else
            # Non-interactive mode — skip safely
            __tac_line "$_status_line" "[SKIP - has local changes]" "$C_Dim"
            return 3  # 3 = NOT UPDATED: no terminal to ask on, so the changes are left alone
        fi
    fi

    __update_plugin_pull "$_path" "$_status_line"
    return $?
}

# ---------------------------------------------------------------------------
# __up_oc_plugins — [10/20] OpenClaw path-installed plugins.
# OpenStinger, Gigabrain and Lossless-Claw were all retired, so there is nothing
# left to pull.  The row stays (and keeps the [10/20] phase number) instead of
# renumbering every later step; the per-plugin [7/20] and [8/20] rows are gone
# with the plugins.
# ---------------------------------------------------------------------------
function __up_oc_plugins() {
    local now="$1" force_mode="$2"
    local hours_left=""

    if __check_cooldown "oc_plugins" "$now" hours_left "$force_mode"
    then
        __tac_line "[10/20] OpenClaw Plugins" "[NONE - path-installed plugins retired]" "$C_Dim"
        __set_cooldown "oc_plugins" "$now"
    else
        __tac_line "[10/20] OpenClaw Plugins" "[CACHED - ${hours_left} LEFT]" "$C_Dim"
    fi
}

# ---------------------------------------------------------------------------
# __up_python_venv — [11/20] Update packages in active Python virtual env.
# Detects active venv via VIRTUAL_ENV or path fallback.
# ---------------------------------------------------------------------------
function __up_python_venv() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"
    local hours_left=""

    # [11/20] Python Venv — update packages in active virtual environment.
    # "Cloaking" = active virtual environment isolation.
    # Primary source is VIRTUAL_ENV; fall back to interpreter/path detection so
    # non-standard activation still reports correctly.
    local active_venv="${VIRTUAL_ENV:-}"
    if [[ -z "$active_venv" ]]
    then
        local py_bin=""
        # swallow-ok: a probe chain whose empty result is the branch tested on the next line
        py_bin=$(command -v python 2>/dev/null || command -v python3 2>/dev/null || true)
        if [[ -n "$py_bin" ]]
        then
            local py_prefix="${py_bin%/bin/python}"
            py_prefix="${py_prefix%/bin/python3}"
            if [[ -f "$py_prefix/bin/activate" ]]
            then
                active_venv="$py_prefix"
            fi
        fi
    fi
    if [[ -z "$active_venv" && -f "$PWD/.venv/bin/activate" ]]
    then
        active_venv="$PWD/.venv"
    fi

    if [[ -n "$active_venv" ]]
    then
        local venv_name
        venv_name=$(basename "$active_venv")

        if __check_cooldown "pyvenv_pkgs" "$now" hours_left "$force_mode"
        then
            # Check for outdated packages
            local outdated_py _pip_out="" _pip_rc=0
            _pip_out=$("$active_venv/bin/pip" list --outdated --format=json 2>&1) || _pip_rc=$?
            # --format=freeze CANNOT be used with --outdated: pip exits 1 with "List format
            # 'freeze' cannot be used with the --outdated option" (measured 2026-09-24), and
            # the old line swallowed that error — so this step reported "ALREADY UP TO DATE"
            # on every run and never upgraded a single package.  JSON is a supported pairing;
            # only the package names are needed below.
            outdated_py=$(printf '%s' "$_pip_out" \
                | grep -oE '"name"[[:space:]]*:[[:space:]]*"[^"]+"' | cut -d'"' -f4 | tr '\n' ' ')

            if (( _pip_rc != 0 ))
            then
                # A failed read is reported, never rendered as "up to date".
                __tac_line "[11/20] Python Venv ($venv_name)" \
                    "[CHECK FAILED - pip could not list outdated packages]" "$C_Warning"
                _up_err=$(( _up_err + 1 ))
            elif [[ -n "$outdated_py" ]]
            then
                # Upgrade all outdated packages
                if printf '%s\n' $outdated_py | xargs "$active_venv/bin/pip" install --upgrade --quiet 2>&1
                then
                    __tac_line "[11/20] Python Venv ($venv_name)" "[UPDATED]" "$C_Success"
                else
                    __tac_line "[11/20] Python Venv ($venv_name)" "[UPGRADE FAILED]" "$C_Warning"
                    _up_err=$(( _up_err + 1 ))
                fi
            else
                __tac_line "[11/20] Python Venv ($venv_name)" "[ALREADY UP TO DATE]" "$C_Success"
            fi
            __set_cooldown "pyvenv_pkgs" "$now"
        else
            __tac_line "[11/20] Python Venv ($venv_name)" "[CACHED - ${hours_left} LEFT]" "$C_Dim"
        fi
    else
        __tac_line "[11/20] Python Venv Cloaking" "[INACTIVE]" "$C_Dim"
    fi
}

# ---------------------------------------------------------------------------
# __up_python_fleet — [12/20] Detect installed Python 3.x versions.
# Checks /usr/bin/python3.* for available interpreters.
# ---------------------------------------------------------------------------
function __up_python_fleet() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"
    local hours_left=""

    # [12/20] Python Fleet — check which Python 3.x versions are installed.
    # Note: Python is updated via apt (Linux Update step), not here.
    if __check_cooldown "pyfleet" "$now" hours_left "$force_mode"
    then
        local py_versions=()
        local _py
        for _py in /usr/bin/python3.[0-9]*
        do
            [[ -x "$_py" ]] && py_versions+=("$_py")
        done
        if [[ ${#py_versions[@]} -gt 0 ]]
        then
            local v_list=()
            for py in "${py_versions[@]}"
            do
                v_list+=("${py##*/}")
            done
            __tac_line "[12/20] Python Fleet" "[${v_list[*]} INSTALLED]" "$C_Success"
            __set_cooldown "pyfleet" "$now"
        else
            __tac_line "[12/20] Python Fleet" "[NO VERSIONS DETECTED]" "$C_Warning"
            _up_err=$(( _up_err + 1 ))
        fi
    else
        __tac_line "[12/20] Python Fleet" "[CACHED - ${hours_left} LEFT]" "$C_Dim"
    fi
}

# ---------------------------------------------------------------------------
# __up_gpu_status — [13/20] Check GPU readiness via __get_gpu.
# No cooldown. Includes 3-second wait for background cache refresh.
# ---------------------------------------------------------------------------
function __up_gpu_status() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"

    # [13/20] GPU Checks — __get_gpu returns CSV or a sentinel string.
    # Sentinels: "N/A" (no nvidia-smi), "Querying..." (first-boot cache miss),
    # or contains "OFFLINE" (driver crash / WSL GPU passthrough failure).
    #
    # Race condition fix: If cache is stale, __get_gpu spawns a background job
    # and returns "Querying..." immediately. We wait up to 3s for the cache
    # to be populated before declaring GPU offline.
    local gpu
    gpu=$(__get_gpu)

    # Wait for background cache refresh if needed (max 3s, 100ms intervals)
    if [[ "$gpu" == "Querying..." ]]
    then
        local _wait_count=0
        while [[ "$gpu" == "Querying..." && $_wait_count -lt 30 ]]
        do
            sleep 0.1
            gpu=$(__get_gpu)
            _wait_count=$(( _wait_count + 1 ))
        done
    fi

    if [[ "$gpu" != "N/A" && "$gpu" != "Querying..." && "$gpu" != *"OFFLINE"* ]]
    then
        __tac_line "[13/20] GPU Status" "[READY]" "$C_Success"
    else
        __tac_line "[13/20] GPU Status" "[OFFLINE OR ERROR]" "$C_Warning"
        _up_err=$(( _up_err + 1 ))
    fi
}

# ---------------------------------------------------------------------------
# __up_temp_sanitation — [14/20] Clean temp files from known safe locations.
# No cooldown. Only cleans /tmp/openclaw, not the user's $PWD.
# ---------------------------------------------------------------------------
function __up_temp_sanitation() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"

    # [14/20] Sanitation — clean known temp locations, NOT the user's $PWD.
    # Only removes temp artifacts from /tmp/openclaw and the OC_ROOT directory.
    local count=0
    if [[ -d /tmp/openclaw ]]
    then
        while IFS= read -r -d '' _tmpf
        do
            rm -f "$_tmpf" && count=$(( count + 1 ))
        # swallow-ok: a find that cannot descend yields fewer candidates, and the row reports the count it actually cleaned
        done < <(find /tmp/openclaw \( -name '*.tmp' -o -name 'python-*.exe' \) -print0 2>/dev/null)
    fi
    __tac_line "[14/20] Temp File Sanitation" "[$count CLEANED]" "$C_Success"
}

# ---------------------------------------------------------------------------
# __up_disk_audit — [15/20] Audit disk space and warn on writable mounts > 90%.
# No cooldown. Excludes /snap/, Docker Desktop, the WSL linux-tools mounts
# (a fixed-size tools VHD that is 100% full by design, not freeable space) and
# every READ-ONLY mount (nothing on one can be freed, so a LOW SPACE row there is
# an alarm with no possible action).  The WSL kernel-headers image
# (/usr/src/linux-headers-*, a fixed-size ext4 on /dev/sdb, mounted ro and fully
# allocated) is the case measured on 2026-12-13 — same false issue as the VHD.
# ---------------------------------------------------------------------------
function __up_disk_audit() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"

    # The mount flags live in findmnt, not df's output, so read them once into a set
    # and skip those targets below.  OPTIONS is the LAST field (targets may contain
    # spaces), so the split is from the right.
    local -A _ro_mounts=()
    local _ro_line _ro_target _ro_opts
    while IFS= read -r _ro_line
    do
        _ro_target="${_ro_line% *}"
        _ro_opts="${_ro_line##* }"
        if [[ -n "$_ro_target" && ",${_ro_opts}," == *,ro,* ]]
        then
            _ro_mounts["$_ro_target"]=1
        fi
    # swallow-ok: no mount table means no skip set; the audit still runs and ro mounts read as writable
    done < <(findmnt -rno TARGET,OPTIONS 2>/dev/null)

    # [15/20] Disk Space Audit — warn if any mount point exceeds 90%
    local disk_warn=0 _df_rows=0
    while read -r pct mount
    do
        local pct_num=${pct%\%}
        # Validate pct_num is numeric before comparison
        [[ ! "$pct_num" =~ ^[0-9]+$ ]] && continue
        if [[ -n "${_ro_mounts[$mount]:-}" ]]
        then
            continue
        fi
        if (( pct_num >= 90 ))
        then
            __tac_line "[15/20] Disk: $mount" "[${pct} USED - LOW SPACE]" "$C_Error"
            disk_warn=1
            _up_err=$(( _up_err + 1 ))
        fi
        _df_rows=$(( _df_rows + 1 ))
    # swallow-ok: df's own message is not the report — the ROW COUNT and the per-row percentages are, and an empty listing is reported as a SKIP
    done < <(df -h --output=pcent,target 2>/dev/null \
        | tail -n +2 | grep -v '/snap/' \
        | grep -v '/mnt/wsl/docker-desktop' \
        | grep -v '/usr/lib/linux-tools/')
    if (( _df_rows == 0 ))
    then
        # No rows is not "every mount is fine": a df that could not run lists nothing, and
        # the row below would then claim a clean audit.  (The scan carries 2>/dev/null
        # because df's message is not the report; the ROW COUNT is what decides here.)
        __tac_line "[15/20] Disk Space Audit" "[SKIP - df listed no mounts]" "$C_Warning"
    fi
    # An IF, not `(( ... )) && row`: as the step's last command, a false arithmetic
    # command becomes the step's return value (1), which aborts a caller running under
    # errexit.  The suite case for the empty-listing path caught exactly that.
    if (( disk_warn == 0 && _df_rows > 0 ))
    then
        __tac_line "[15/20] Disk Space Audit" "[ALL MOUNTS < 90%]" "$C_Success"
    fi
}

# ---------------------------------------------------------------------------
# __up_systemd_units — [16/20] Check OpenClaw gateway systemd service.
# No cooldown. Verifies user-level systemd unit is installed.
# ---------------------------------------------------------------------------
function __up_systemd_units() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"

    # [16/20] Systemd Unit Check — verify OpenClaw gateway service is configured.
    if systemctl --user list-unit-files | grep -q openclaw-gateway
    then
        __tac_line "[16/20] Systemd Units" "[GATEWAY SERVICE INSTALLED]" "$C_Success"
    else
        __tac_line "[16/20] Systemd Units" "[SKIP - no user units]" "$C_Dim"
    fi
}

# ---------------------------------------------------------------------------
# __up_stale_processes — [17/20] Clean up orphaned llama-server instances.
# No cooldown. Only kills processes without active socket on LLM_PORT.
# ---------------------------------------------------------------------------
function __up_stale_processes() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"

    # Boot guard: never reap while the active model was launched < 60s ago
    # (still booting). ACTIVE_LLM_FILE's mtime is the documented signal.
    if [[ -f "$ACTIVE_LLM_FILE" ]]
    then
        local _active_age _active_mtime
        if _active_mtime=$(stat -c %Y "$ACTIVE_LLM_FILE" 2>&1)
        then
            _active_age=$(( $(date +%s) - _active_mtime ))
            if (( _active_age >= 0 && _active_age < 60 ))
            then
                __tac_line "[17/20] Stale Processes" "[SKIP - MODEL BOOTING]" "$C_Dim"
                return 0
            fi
        else
            # Fail closed, like the port resolution below: an unreadable mtime cannot
            # tell a booting model from an old one, and this function's whole job is to
            # kill processes — so it does not run on a guess.
            __tac_line "[17/20] Stale Processes" "[SKIP - cannot read $(basename "$ACTIVE_LLM_FILE")]" "$C_Warning"
            return 0
        fi
    fi

    # [17/20] Stale Process Cleanup — kill orphaned llama-server instances.
    # Skip if the active model state file was touched < 60s ago (still booting).
    # Per-PID check: only kill processes with NO active socket listener on LLM_PORT.
    # Use /proc/PID/fd to check real socket bind, not connect-timeout (which
    # fails when llama-server is busy processing — not orphaned).
    #
    # Never reap systemd-managed llama units (fleet Xe :18081, embed :18080,
    # CUDA chat :18083) — they share the llama-server process name but are
    # gateway-managed and self-healing, and killing them here restarts the
    # restart-storm cycle.
    local stale_pids
    stale_pids=$(__llm_server_pids)
    local stale_count=0
    local _unit _port _protect_pid _pid _p _skip _has_port
    local _protect_probe_ok=1
    local -a _protect=()
    # Every lane the HOST PROFILE declares, not this box's three: a lane list
    # written here would protect nothing on a box whose lanes are named differently
    # and would stop protecting a new lane added to this one.
    while IFS='|' read -r _unit _port
    do
        [[ -n "$_unit" ]] || continue
        # swallow-ok: systemctl's own message is discarded because its rc carries the answer, and a failed probe stops the reap with the [SKIP] row below naming these units
        if ! _protect_pid=$(systemctl --user show -p MainPID --value "$_unit" 2>/dev/null)
        then
            # A unit that does not exist answers rc 0 with an empty pid (measured
            # 2026-09-24), so a non-zero rc is a FAILURE to read, not an absent unit —
            # and reading it as "not protected" is how a systemd-managed llama-server
            # gets killed here, which restarts the restart storm.
            _protect_probe_ok=0
            continue
        fi
        _protect_pid=$(printf '%s' "$_protect_pid" | tr -d ' \n')
        if [[ "$_protect_pid" =~ ^[0-9]+$ ]] && (( _protect_pid > 0 ))
        then
            _protect+=("$_protect_pid")
        fi
    done <<< "${LLAMA_LANE_SPECS:-}"
    if [[ -n "$stale_pids" ]]
    then
        # FAIL CLOSED on the protect list too, for the same reason as the port below: a
        # unit whose MainPID could not be read is indistinguishable from one that is not
        # running, and the difference is a killed systemd-managed llama-server — the
        # restart storm this filter exists to prevent.  Orphans left for one cycle are
        # recovered on the next; a killed managed unit is not.
        if (( _protect_probe_ok == 0 ))
        then
            __tac_line "[17/20] Stale Processes" "[SKIP - cannot read the protected llama units]" "$C_Warning"
            return 0
        fi

        # Resolve the PID that owns the LLM_PORT LISTEN socket, once. `ss` is
        # preferred; /proc/net/tcp inode matching is the fallback. A TCP fd's
        # readlink target is "socket:[inode]" with no port, so the port must be
        # resolved separately — the old per-fd `grep ":$LLM_PORT"` never matched
        # and reaped the live user-launched server.
        # _port_probe: "resolved" = the listener's owner is named · "none" = an ANSWERED
        # "nothing is listening" · anything else = cannot tell, and the reap fails
        # closed.  The old code had only the empty string, which is both of the last
        # two — and the reap's safety rests on the difference.
        local _port_owner="" _port_probe="unknown"
        local _ss_answered=0
        if command -v ss >/dev/null 2>&1
        then
            local _ss_out
            if _ss_out=$(ss -ltnpH "sport = :$LLM_PORT" 2>&1)
            then
                _ss_answered=1
                if [[ -z "$_ss_out" ]]
                then
                    _port_probe="none"
                else
                    _port_owner=$(printf '%s\n' "$_ss_out" | grep -oE 'pid=[0-9]+' | head -1 | cut -d= -f2)
                    [[ -n "$_port_owner" ]] && _port_probe="resolved"
                fi
            fi
        fi
        if (( _ss_answered == 0 ))
        then
            # ss could not answer, so ask the kernel directly.  A socket line ss DID
            # print without a readable pid is deliberately not re-checked here: the two
            # read the same table at different moments, and a listener that closed in
            # between belongs to a process that is still alive — the one thing this must
            # not kill.
            local _phex _inode _pdir _fd _tcp
            _phex=$(printf '%04X' "$LLM_PORT")
            if _tcp=$(< /proc/net/tcp) \
               && _inode=$(printf '%s\n' "$_tcp" | awk -v p="$_phex" '$4 == "0A" { n=split($2,a,":"); if (a[n] == p) { print $10; exit } }')
            then
                if [[ -z "$_inode" ]]
                then
                    # The kernel's table carries every LISTEN socket regardless of its
                    # owner, so this IS an answer: nothing is listening.
                    _port_probe="none"
                else
                    for _pdir in /proc/[0-9]*
                    do
                        [[ -d "$_pdir/fd" ]] || continue
                        for _fd in "$_pdir"/fd/*
                        do
                            # swallow-ok: a probe whose failure IS the answer — an unreadable fd link is simply not the socket being looked for
                            if [[ "$(readlink "$_fd" 2>/dev/null)" == "socket:[$_inode]" ]]
                            then
                                _port_owner="${_pdir#/proc/}"
                                _port_probe="resolved"
                                break 2
                            fi
                        done
                    done
                    # A listener whose owner is NOT named stays "unknown" — it may belong
                    # to a process this user cannot read, and that is not "no listener".
                fi
            fi
        fi

        # FAIL CLOSED.  `pid == _port_owner` in the filter below is the ONLY thing that
        # separates a live listener from an orphan, so an unresolvable port silently
        # removes that protection from EVERY candidate — and the header above records
        # what that cost last time (a per-fd grep that never matched, and the live
        # user-launched server it reaped).  Neither source answered, or one named a
        # listener it could not name the owner of, so the reap does not run: a stale
        # process left alone is recoverable, a killed live model is not.
        if [[ "$_port_probe" != "resolved" && "$_port_probe" != "none" ]]
        then
            __tac_line "[17/20] Stale Processes" "[SKIP - cannot resolve the LLM_PORT listener]" "$C_Warning"
            return 0
        fi

        # Filter out PIDs that still own the port socket (busy processing, not orphaned)
        local true_orphans=""
        while IFS= read -r pid; do
            _skip=0
            for _p in "${_protect[@]:-}"
            do
                [[ "$pid" == "$_p" ]] && { _skip=1; break; }
            done
            (( _skip == 1 )) && continue
            # Still the owner of the LLM_PORT listener → live, not orphaned.
            _has_port=0
            if [[ -n "$_port_owner" && "$pid" == "$_port_owner" ]]
            then
                _has_port=1
            fi
            (( _has_port == 0 )) && true_orphans="$true_orphans $pid"
        done <<< "$stale_pids"

        true_orphans=$(xargs <<< "$true_orphans")
        if [[ -n "$true_orphans" ]]
        then
            stale_count=$(wc -w <<< "$true_orphans")
            # Per-PID TERM/KILL — a name-based pkill would also evict the
            # systemd-managed llama units filtered out above.
            for _pid in $true_orphans
            do
                # swallow-ok: the first half of a TERM→check→KILL pair; a PID that has already gone makes TERM fail, which is the outcome being sought
                kill -TERM "$_pid" 2>/dev/null || true
            done
            sleep 1
            for _pid in $true_orphans
            do
                # swallow-ok: the probe's failure IS the answer — only a PID that SURVIVED the TERM gets the KILL below
                if kill -0 "$_pid" 2>/dev/null
                then
                    # swallow-ok: SIGKILL is uncatchable, so a failure here can only mean the process is already gone
                    kill -KILL "$_pid" 2>/dev/null || true
                fi
            done
            rm -f "$ACTIVE_LLM_FILE"
            __tac_line "[17/20] Stale Processes" "[$stale_count ORPHAN(S) KILLED]" "$C_Warning"
        else
            __tac_line "[17/20] Stale Processes" "[CLEAN]" "$C_Success"
        fi
    else
        __tac_line "[17/20] Stale Processes" "[CLEAN]" "$C_Success"
    fi
}

# ---------------------------------------------------------------------------
# __up_docs_sync — [18/20] Check README for drift against repo facts.
# Uses cooldown to avoid checking on every maintenance run.
# ---------------------------------------------------------------------------
function __up_docs_sync() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"
    local hours_left=""

    # [18/20] Documentation drift guard — lightweight README accuracy check.
    if __check_cooldown "docs_sync" "$now" hours_left "$force_mode"
    then
        if __docs_sync_check report
        then
            __tac_line "[18/20] Docs Sync" "[OK]" "$C_Success"
        else
            __tac_line "[18/20] Docs Sync" "[DRIFT DETECTED - update the file named above]" "$C_Warning"
            _up_err=$(( _up_err + 1 ))
        fi
        __set_cooldown "docs_sync" "$now"
    else
        __tac_line "[18/20] Docs Sync" "[CACHED - ${hours_left} LEFT]" "$C_Dim"
    fi
}

# ---------------------------------------------------------------------------
# __up_docker_prune — [19/20] Prune unused Docker resources.
# No cooldown. Cleans containers, images, volumes, and build cache.
#
# THREE OUTCOMES, reported apart, because one guard used to collapse them into a
# green "[CLEAN]": no client, client present but Docker unreachable, and a prune
# that actually ran.  Measured 2026-09-23: /usr/bin/docker is a symlink into
# /mnt/wsl/docker-desktop/cli-tools/…, so when that mount is stale EVERY invocation
# fails with `Input/output error` (rc 126) — while `command -v docker` still
# succeeds, which is how the old step printed a success colour for a prune that
# never ran.  A daemon that is merely not up produces the same empty output by a
# different route ("failed to connect to the docker API at unix:///var/run/docker.sock"),
# so the probe's own first line is reported rather than a guessed reason.
# ---------------------------------------------------------------------------
function __up_docker_prune() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"

    # [19/20] Docker Prune — clean unused containers, images, and build cache.
    if ! command -v docker >/dev/null 2>&1
    then
        __tac_line "[19/20] Docker Prune" "[SKIP - Docker not installed]" "$C_Dim"
        return 0
    fi

    # Reachability READ-BACK before acting: `command -v` proves only that a NAME
    # exists, and on this box that name is a symlink which cannot be executed.
    # An exec failure is announced by bash as "<script>: line N: <cmd>: <err>", so
    # the wrapper is stripped and the Docker part is what gets reported.
    local docker_probe
    if ! docker_probe=$(docker info --format '{{.ServerVersion}}' 2>&1)
    then
        # Not an error: pruning Docker Desktop's store is not this pipeline's job,
        # so a daemon that is down is a stated skip — but never a clean one.
        docker_probe=$(head -1 <<< "$docker_probe" | sed -E 's|^[^:]*: line [0-9]+: ||')
        __tac_line "[19/20] Docker Prune" \
            "[SKIP - Docker unreachable: $docker_probe]" "$C_Warning"
        return 0
    fi

    # The daemon answered, so a failing prune is a REAL failure — it must never be
    # reported as "[CLEAN]".  The call sits in an `if` condition on purpose: the
    # rc has to be readable without a bare non-zero assignment, which is fatal
    # under errexit (bats runs its cases with it, and the profile may too).
    local docker_out docker_rc=0
    if docker_out=$(docker system prune -f --volumes 2>&1)
    then
        docker_rc=0
    else
        docker_rc=$?
    fi
    if (( docker_rc != 0 ))
    then
        docker_out=$(head -1 <<< "$docker_out" | sed -E 's|^[^:]*: line [0-9]+: ||')
        __tac_line "[19/20] Docker Prune" \
            "[FAILED (rc=$docker_rc): $docker_out]" "$C_Error"
        _up_err=$(( _up_err + 1 ))
        return 0
    fi

    # The reclaim figure is parsed in pure bash: no grep pipeline to trip errexit
    # when a pattern does not match, and one external command fewer.
    local docker_freed=""
    if [[ "$docker_out" =~ Total\ reclaimed\ space:\ ([0-9.]+[MGK]B) ]]
    then
        docker_freed="${BASH_REMATCH[1]}"
    fi
    if [[ -n "$docker_freed" && "$docker_freed" != "0B" ]]
    then
        __tac_line "[19/20] Docker Prune" "[FREED $docker_freed]" "$C_Success"
    else
        # No reclaim line, or an explicit 0B: docker's own "nothing to reclaim".
        __tac_line "[19/20] Docker Prune" "[CLEAN]" "$C_Success"
    fi
}

# ---------------------------------------------------------------------------
# __up_npm_cache — [20/20] Verify and clean npm cache (24h cooldown).
# ---------------------------------------------------------------------------
function __up_npm_cache() {
    local now="$1" force_mode="$2"
    local -n _up_err="$3"
    local hours_left=""

    # [20/20] NPM Cache Clean — verify and clean npm cache (24h cooldown).
    if __check_cooldown "npm_cache" "$now" hours_left "$force_mode"
    then
        if command -v npm >/dev/null 2>&1
        then
            # npm's OWN exit status is the verdict; the output is parsed only after
            # that.  The old pipeline (`npm cache verify 2>&1 | grep ... || echo ""`)
            # reported grep's status, so a failed verify produced an empty result and
            # fell through to [VERIFIED] in the success colour — then recorded the
            # cooldown, so the failure was never retried (card f7d203cc).  The call
            # sits in an `if` condition on purpose: the rc must be readable without a
            # bare non-zero assignment, which is fatal under errexit.
            local npm_out npm_rc=0
            if npm_out=$(npm cache verify 2>&1)
            then
                npm_rc=0
            else
                npm_rc=$?
            fi
            if (( npm_rc != 0 ))
            then
                npm_out=$(head -1 <<< "$npm_out" | sed -E 's|^[^:]*: line [0-9]+: ||')
                __tac_line "[20/20] NPM Cache Clean" \
                    "[FAILED (rc=$npm_rc): $npm_out]" "$C_Error"
                _up_err=$(( _up_err + 1 ))
                return 0
            fi
            if [[ "$npm_out" == *"Cache cleaned"* ]]
            then
                local cleaned_size
                cleaned_size=$(grep -oP '[\d.]+[MGK]B' <<< "$npm_out" || echo "unknown")
                __tac_line "[20/20] NPM Cache Clean" "[FREED $cleaned_size]" "$C_Success"
            elif [[ "$npm_out" == *"Cache size"* ]]
            then
                __tac_line "[20/20] NPM Cache Clean" "[ALREADY UP TO DATE]" "$C_Success"
            else
                __tac_line "[20/20] NPM Cache Clean" "[VERIFIED]" "$C_Success"
            fi
            __set_cooldown "npm_cache" "$now"
        else
            __tac_line "[20/20] NPM Cache Clean" "[SKIP - NPM not installed]" "$C_Dim"
        fi
    else
        __tac_line "[20/20] NPM Cache Clean" "[CACHED - ${hours_left} LEFT]" "$C_Dim"
    fi
}

# ---------------------------------------------------------------------------
# __tac_lo_has_127_0_0_2 — does `lo` address 127.0.0.2 (literally, or via its /8)?
#
# 127.0.0.2 is a valid LOCAL address the moment `lo` carries ANY 127.0.0.0/8
# assignment: a whole /8 on one host address makes every other address in the
# block local, and connecting to 127.0.0.2:1 returns ECONNREFUSED rather than
# EADDRNOTAVAIL (measured 2026-12-07).  So the question is "is 127.0.0.2
# reachable on lo", not "is the literal string 127.0.0.2/ there" — the latter
# can never match on a box whose lo holds 127.0.0.1/8, which is the DEFAULT
# everywhere, and the warning it produced was a false positive that sent the
# operator to a repair that would have failed for want of sudo.
#
# Accepts `inet 127.0.0.2/<mask>` for any mask, and `inet 127.0.0.X/8` where X is
# 0..2 (a /8 rooted at 127.0.0.0, .1 or .2 all cover 127.0.0.2).  A /16 or /24
# does NOT cover it unless it is that address, and 127.0.0.20/8 must not match:
# the pattern anchors the third octet, so the 0 in `0.20` cannot be read as `2`.
# Prints nothing; exit 0 = present, 1 = absent.
# ---------------------------------------------------------------------------
function __tac_lo_has_127_0_0_2() {
    local _lo
    # swallow-ok: an unreadable `ip` means "absent" — the caller reports that state
    _lo="$(command ip addr show lo 2>/dev/null || true)"
    [[ -n "$_lo" ]] || return 1
    # 127.0.0.1/8, 127.0.0.0/8, 127.0.0.2/8 — a /8 anywhere in 127.0.0.0/8 covers
    # 127.0.0.2.  Any mask on the 127.0.0.2 address itself is also accepted.
    printf '%s\n' "$_lo" | grep -Eq 'inet 127\.0\.0\.(0|1|2)/8( |$)|inet 127\.0\.0\.2/[0-9]+( |$)'
}

# ---------------------------------------------------------------------------
# __tac_fix_loopback — add 127.0.0.2/8 to `lo` for OpenClaw node-to-node traffic (privileged).
#
# Moved here on 2026-09-18 out of scripts/13-init.sh, which runs at source time in
# every interactive shell: privileged work does not belong in the startup path
# (item 2.3.1 of docs/inspection.md).  13-init still CHECKS and warns; this is the
# repair, reachable from `up` and from `tac-exec __tac_fix_loopback`.
#
# The address goes on `lo`, never on an interface named loopback0: WSL mirrored
# networking creates its own loopback0, and a dummy of that name removes the routing
# rules that forward host<->WSL 127.0.0.1 (measured 2026-12-03).
#
# Idempotent and quiet.  Returns 0 when 127.0.0.2/8 is present afterwards, and 1
# when it cannot get there (no passwordless sudo, or the address is refused),
# logging the latter to ErrorLogPath.
# ---------------------------------------------------------------------------
function __tac_fix_loopback() {
    # A DUMMY NAMED loopback0 IS THE COLLISION ITSELF, so it is asked FIRST, before the
    # idempotent return below.  On a mirrored box `lo` can already carry 127.0.0.2/8
    # while a leftover dummy still owns the name, and the repair would then report
    # success over broken host<->WSL forwarding.  A `nat` box has no loopback0 at all
    # (WSL creates none), and a mirrored box's own is a vmbus device, so this is inert
    # on both.  The link is never deleted here: another actor's interface is not this
    # repair's to remove.
    local _lb_dev=""
    # swallow-ok: no loopback0 (nat) or an unreadable link line is the no-collision state
    _lb_dev="$(command ip -d link show loopback0 2>/dev/null || true)"
    if [[ -n "$_lb_dev" ]] && printf '%s\n' "$_lb_dev" | grep -qw dummy
    then
        printf '%s\n' \
            "[loopback] REFUSING — an interface named loopback0 is a DUMMY, not WSL's vmbus device." \
            "  A dummy of that name removes the rules that forward host<->WSL 127.0.0.1" \
            "  (microsoft/WSL#41102, #40343), so 127.0.0.2 on lo is not the whole repair." \
            "  Remove it and re-run: sudo ip link del loopback0" >&2
        # Durable copy of an alarm that already reached stderr; destination defaults to /dev/null.
        echo "$(date +"%Y-%m-%d %H:%M:%S") [LOOPBACK-FAILED] dummy loopback0 owns the name" \
            >> "${ErrorLogPath:-/dev/null}" 2>/dev/null  # swallow-ok: alarm already reached stderr
        return 1
    fi

    # Idempotent next: when 127.0.0.2 is already reachable on `lo` — literally, or
    # via the 127.0.0.0/8 supernet that a default lo already carries — there is
    # nothing to repair, and no sudo is needed to say so.  Only reach for sudo
    # when the address is actually absent.  Reaching for sudo on the /8 case is
    # the 2026-12-07 defect: this box has no passwordless sudo, so the repair
    # aborted here having asked for permission to fix something that was fine.
    if __tac_lo_has_127_0_0_2
    then
        return 0
    fi

    local _lb_sudo=0
    # swallow-ok: the probe's failure IS the answer — no passwordless sudo is the refused-and-explained case just below, on stderr
    sudo -n true 2>/dev/null && _lb_sudo=1
    if (( _lb_sudo == 0 ))
    then
        printf '%s\n' "[loopback] cannot repair without passwordless sudo (sudo -n failed)" >&2
        return 1
    fi
    # swallow-ok: the verification below judges this write and reports its failure on stderr, to the log, and as rc 1
    sudo ip addr add 127.0.0.2/8 dev lo 2>/dev/null
    # Verification the write above is judged by.
    if ! __tac_lo_has_127_0_0_2
    then
        printf '%s\n' "[loopback] 127.0.0.2 unavailable — OpenClaw node-to-node traffic may fail" >&2
        # Durable copy of an alarm that already reached stderr; destination defaults to /dev/null.
        echo "$(date +"%Y-%m-%d %H:%M:%S") [LOOPBACK-FAILED] could not add 127.0.0.2 to lo" \
            >> "${ErrorLogPath:-/dev/null}" 2>/dev/null  # swallow-ok: alarm already reached stderr
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# up — Run 20-step system maintenance with cooldowns per step.
# Usage: up [--force]
#   --force: Suspend all cooldowns for testing purposes
# ---------------------------------------------------------------------------
# __up_run_recorded — read-back witness for up's run record
# (docs/contracts/command-contracts.yaml, entry `up`).
#
# `up` maintains its own issue counter in-process and reports from it; the artefact that
# survives the run is the metrics row, so this asserts THAT: the file gained exactly one
# line during this run, and the line is this run's own (its timestamp is the one the run
# used).  Requiring the count to grow by exactly one also fails a concurrent run's
# interleaved append, which a "does the row appear anywhere" check would not see.
# ---------------------------------------------------------------------------
function __up_run_recorded() {
    local _file="$1" _before="$2" _stamp="$3"
    [[ -f "$_file" ]] || return 1
    local _now_count
    _now_count=$(wc -l < "$_file") || return 1
    (( _now_count == _before + 1 )) || return 1
    [[ "$(tail -n 1 "$_file")" == "$_stamp",* ]] || return 1
    return 0
}

# Cooldown functions (__check_cooldown / __set_cooldown) are defined above
# in this section to avoid leaking nested function definitions.
# ---------------------------------------------------------------------------
function up() {
    local force_mode=0
    case "${1:-}" in
        --force|-f) force_mode=1 ;;
        *) ;;
    esac

    # Validate: reject unexpected arguments
    if [[ $# -gt 1 ]]
    then
        __tac_info "Usage" "[up [--force|-f]]" "$C_Error"
        return 1
    fi

    # Save current working directory to restore after maintenance
    local original_dir="$PWD"

    command clear
    __tac_header "SYSTEM MAINTENANCE" "open"

    # Keep the WSL mirrored-networking loopback alive.  This used to happen at shell
    # start-up; it is privileged, so it belongs on the maintenance path (item 2.3.1),
    # and it is non-fatal: a missing loopback0 must not abort the other 20 steps.  The
    # call itself sits below errCount's declaration, because its failure is an issue for
    # the run and belongs in the final "[COMPLETED WITH N ISSUE(S)]" line.

    local errCount=0
    local now
    now=$(date +%s)

    # A failure here reaches stderr already; COUNTING it is what makes "0 ISSUE(S)"
    # honest when 127.0.0.2 could not be set up.
    __tac_fix_loopback || errCount=$(( errCount + 1 ))

    # Performance tracking: record start time for metrics
    local start_time=$now

    # swallow-ok: `up` guarantees the file before any step appends to it; a failure here would surface on the first append
    touch "$CooldownDB" 2>/dev/null

    # Call each step — each function receives (now, force_mode, errCount_nameref)
    __up_connectivity "$now" "$force_mode" errCount
    __up_apt_update "$now" "$force_mode" errCount
    __up_npm_cargo "$now" "$force_mode" errCount
    __up_r_packages "$now" "$force_mode" errCount
    __up_openclaw_doctor "$now" "$force_mode" errCount
    __up_oc_plugins "$now" "$force_mode" errCount
    __up_python_venv "$now" "$force_mode" errCount
    __up_python_fleet "$now" "$force_mode" errCount
    __up_gpu_status "$now" "$force_mode" errCount
    __up_temp_sanitation "$now" "$force_mode" errCount
    __up_disk_audit "$now" "$force_mode" errCount
    __up_systemd_units "$now" "$force_mode" errCount
    __up_stale_processes "$now" "$force_mode" errCount
    __up_docs_sync "$now" "$force_mode" errCount
    __up_docker_prune "$now" "$force_mode" errCount
    __up_npm_cache "$now" "$force_mode" errCount

    __tac_divider
    if (( errCount > 0 ))
    then
        __tac_line "Maintenance Status" "[COMPLETED WITH $errCount ISSUE(S)]" "$C_Warning"
    else
        __tac_line "Maintenance Status" "[SYSTEMS AT PEAK PARITY]" "$C_Success"
    fi

    # Performance summary: show total execution time
    local total_time=$(( $(date +%s) - start_time ))
    __tac_line "Execution Time" "[${total_time}s]" "$C_Dim"

    # Write metrics to file for trend analysis.  A failed write is REPORTED and not
    # counted: telemetry is not maintenance, but a trend file that silently stops
    # growing is the "success with nothing behind it" shape.
    local metrics_file="$OC_ROOT/maintenance-history.csv"
    local _up_stamp _up_before=0 _up_record_ok=1
    _up_stamp=$(date -Iseconds)
    if [[ -f "$metrics_file" ]]; then
        _up_before=$(wc -l < "$metrics_file")
    fi
    if ! mkdir -p "$(dirname "$metrics_file")" \
       || ! printf '%s,%s,%s\n' "$_up_stamp" "$total_time" "$errCount" >> "$metrics_file"
    then
        __tac_line "Maintenance Metrics" "[NOT WRITTEN - ${metrics_file}]" "$C_Warning"
        _up_record_ok=0
    elif ! __up_run_recorded "$metrics_file" "$_up_before" "$_up_stamp"
    then
        # The append returned 0 but this run's row is not the one that landed.
        __tac_line "Maintenance Record" "[read-back FAILED — this run's row is not in ${metrics_file}]" "$C_Error"
        _up_record_ok=0
    fi

    __tac_footer

    # Restore original working directory
    # swallow-ok: the directory may have been removed during the run; the shell keeps the last step's cwd rather than aborting the summary it just printed
    cd "$original_dir" || true

    # The run's record is part of its claim: without it the summary describes a run
    # nothing on disk can corroborate.
    (( _up_record_ok )) || return 1
}

# ---------------------------------------------------------------------------
# cl — Quick cleanup without the full maintenance run.
# Usage: cl [--light] [--report] [--yes]
#   --light:  Only clean python cache (old behavior)
#   --report: Show what could be cleaned (no deletion)
#   --yes:    Skip confirmation prompts
# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# __find_broken_links — Broken symlinks under ~, bounded by depth with
# known-large caches excluded. Shared by the `cl --report` preview and the
# deep clean so both agree on the count; an unbounded `find ~ -xtype l` is far
# too slow to run as a preview and would report a different set.
# ---------------------------------------------------------------------------
function __find_broken_links() {
    find ~ -maxdepth 4 -xtype l \
        -not -path '*/node_modules/*' \
        -not -path '*/.npm/*' \
        -not -path '*/.cache/*' \
        -not -path '*/.openclaw/*' \
        -not -path '*/__pycache__/*' \
        2>/dev/null  # swallow-ok: caller checks find exit status
}

# ---------------------------------------------------------------------------
# __cl_report* — the cl --report body, split into helpers under the
# 100-line guidance: local debris, system caches, and the Windows fix script.
# __CL_WIN_GHOSTS is declared by __cl_report, filled by __cl_report_system,
# and read by __cl_report_win_fix. It must live in the caller: a `local` in
# __cl_report_system is gone by the time its sibling helper runs.
# ---------------------------------------------------------------------------
function __cl_report() {
    local __CL_WIN_GHOSTS=()
    __tac_header "CLEANUP REPORT" "open"
    __cl_report_local
    __cl_report_system
    __tac_footer
    __cl_report_win_fix
}

# Report local user-space reclaimable caches and broken symlinks for `cl --report`.
function __cl_report_local() {

    # Current directory debris
    if [[ -d .pytest_cache ]] || compgen -G "python-*.exe" > /dev/null
    then
        __tac_line "Python cache in $PWD" "[FOUND]" "$C_Warning"
    else
        __tac_line "Python cache in $PWD" "[CLEAN]" "$C_Success"
    fi

    # Broken symlinks (limited depth, exclude known-large caches)
    local broken_links=0 _broken_out=""
    if ! _broken_out=$(__find_broken_links)
    then
        # "[NONE]" is what a find that could not walk the tree also prints; the count is only
        # claimable when the walk itself succeeded.
        __tac_line "Broken symlinks in ~" "[CHECK FAILED - find could not walk ~]" "$C_Warning"
    else
        # swallow-ok: grep -c exits 1 when the count is zero, which is a COUNT here, not a failure
        broken_links=$(printf '%s\n' "$_broken_out" | grep -c . || true)
        if (( broken_links > 0 ))
        then
            __tac_line "Broken symlinks in ~" "[$broken_links found]" "$C_Warning"
        else
            __tac_line "Broken symlinks in ~" "[NONE]" "$C_Success"
        fi
    fi

    # PATH ghosts (Linux side)
    local path_ghosts=0
    local IFS=':'
    local ghost_paths=()
    for p in $PATH
    do
        if [[ -n "$p" && ! -d "$p" ]]
        then
            path_ghosts=$(( path_ghosts + 1 ))
            ghost_paths+=("$p")
        fi
    done
    if (( path_ghosts > 0 ))
    then
        __tac_line "Non-existent PATH entries" "[$path_ghosts ghosts]" "$C_Warning"
        # Show first 3 ghost paths as examples
        local i
        for (( i=0; i<path_ghosts && i<3; i++ ))
        do
            __tac_info "  Ghost" "${ghost_paths[$i]}" "$C_Dim"
        done
        if (( path_ghosts > 3 ))
        then
            __tac_info "  ..." "+$((path_ghosts - 3)) more" "$C_Dim"
        fi
        # Find where PATH is set (check common locations)
        local path_source=""
        # swallow-ok: a probe whose failure IS the answer — PATH is simply not set in this file, and the ghost row above is already the honest claim
        if grep -q "export PATH=" "$HOME/.bashrc" 2>/dev/null
        then
            path_source="$HOME/.bashrc"
        # swallow-ok: as above — no match means PATH is not set there either
        elif grep -q "export PATH=" "$TACTICAL_REPO_ROOT/scripts/"*.sh 2>/dev/null
        then
            # swallow-ok: the same probe, only to NAME the file; an empty result just omits the diagnostic
            path_source=$(grep -l "export PATH=" "$TACTICAL_REPO_ROOT/scripts/"*.sh 2>/dev/null | head -1)
        fi
        if [[ -n "$path_source" ]]
        then
            __tac_info "  PATH set in" "$path_source" "$C_Dim"
            __tac_info "  Fix" "Edit $path_source manually" "$C_Dim"
        else
            __tac_info "  Fix" "Search for 'export PATH=' in profile files" "$C_Dim"
        fi
    else
        __tac_line "Non-existent PATH entries" "[NONE]" "$C_Success"
    fi

}

# Report system-level reclaimable logs, journals, and packages for `cl --report`.
function __cl_report_system() {
    # Windows System PATH ghosts (WSL-specific check) — fills the array
    # declared by __cl_report so __cl_report_win_fix can read it afterwards.
    local IFS=':'
    for p in $PATH
    do
        if [[ "$p" == "/mnt/c/"* ]] && [[ ! -d "$p" ]]
        then
            # Convert to Windows format
            local win_path
            win_path="${p/\/mnt\/c\//C:\\}"
            win_path="${win_path//\//\\}"
            __CL_WIN_GHOSTS+=("$win_path")
        fi
    done
    if (( ${#__CL_WIN_GHOSTS[@]} > 0 ))
    then
        __tac_line "Windows System PATH ghosts" "[${#__CL_WIN_GHOSTS[@]} found]" "$C_Warning"
        for wg in "${__CL_WIN_GHOSTS[@]}"
        do
            __tac_info "  Windows" "$wg" "$C_Dim"
        done
        __tac_info "  Fix" "Run PowerShell script below (admin)" "$C_Dim"
    fi

    # Systemd ghost units
    if command -v systemctl >/dev/null 2>&1
    then
        local systemd_ghosts
        # grep -c already prints 0 (and exits 1) when nothing matches; a
        # trailing `|| echo 0` would append a second "0", turning the value
        # into "0\n0" and the arithmetic test below into a syntax error.
        local _ghost_units="" _ghost_rc=0
        _ghost_units=$(systemctl --user list-units --all --state=not-found 2>&1) || _ghost_rc=$?
        if (( _ghost_rc != 0 ))
        then
            # A systemctl that could not answer lists nothing, and the row below would then
            # claim no ghost units at all.
            __tac_line "Systemd ghost units" "[CHECK FAILED - systemctl could not list]" "$C_Warning"
        else
        systemd_ghosts=$(printf '%s\n' "$_ghost_units" | grep -c "not-found")
        if (( systemd_ghosts > 0 ))
        then
            __tac_line "Systemd ghost units" "[$systemd_ghosts not-found]" "$C_Warning"
        else
            __tac_line "Systemd ghost units" "[NONE]" "$C_Success"
        fi
        fi
    fi

    # APT cache
    if command -v apt-get >/dev/null 2>&1
    then
        local apt_size
        # "0" claimed an empty cache read; "unknown" is what a du that could not run is worth.
    local apt_size="unknown" _du_out=""
    if _du_out=$(du -sh /var/cache/apt/archives 2>&1)
    then
        apt_size=$(printf '%s\n' "$_du_out" | cut -f1)
    fi
        __tac_line "APT cache size" "[$apt_size]" "$C_Text"
    fi

    # Brew cache
    if command -v brew >/dev/null 2>&1
    then
        local brew_size
        brew_size=$(brew cleanup --dry-run 2>&1 | grep -oP '[\d.]+[MGK]B' | head -1 || echo "0")
        __tac_line "Brew reclaimable" "[$brew_size]" "$C_Text"
    fi

    # Journal logs
    if command -v journalctl >/dev/null 2>&1
    then
        local journal_size
        journal_size=$(journalctl --disk-usage 2>&1 | grep -oP '[\d.]+[MGK]B' || echo "0")
        __tac_line "Journal logs" "[$journal_size]" "$C_Text"
    fi

    # Docker (if installed)
    if command -v docker >/dev/null 2>&1
    then
        local docker_size
        docker_size=$(docker system df 2>&1 | grep "Images" | awk '{print $4}' || echo "0")
        __tac_line "Docker images" "[$docker_size]" "$C_Text"
    fi


}

# Report Windows-side temp/WSL reclaimable artefacts for `cl --report`.
function __cl_report_win_fix() {
    # If Windows ghosts found, show PowerShell cleanup script
    if (( ${#__CL_WIN_GHOSTS[@]} > 0 ))
    then
        printf '\n%s\n' "${C_Highlight}--- PowerShell Cleanup (Run as ADMIN) ---${C_Reset}"
        printf '%s\n' "${C_Dim}Copy and paste this into Windows PowerShell (Admin):${C_Reset}"
        printf '\n%s\n' "\$GhostList = @("

        # Build ghost list for PowerShell
        local first=1
        for wg in "${__CL_WIN_GHOSTS[@]}"
        do
            if (( first ))
            then
                printf "'%s'" "$wg"
                first=0
            else
                printf ",'%s'" "$wg"
            fi
        done
        printf '%s\n\n' ");"

        printf '%s\n' "# Function to clean a specific registry path"
        printf '%s\n' "function Clean-RegistryPath (\$RegPath) {"
        printf '%s\n' "    \$Current = (Get-ItemProperty -Path \$RegPath -ErrorAction SilentlyContinue).Path"
        printf '%s\n' "    if (\$Current) {"
        printf '%s\n' "        \$New = (\$Current -split ';' | Where-Object { \
\$_ -and \$GhostList -notcontains \$_ }) -join ';'"
        printf '%s\n' "        Set-ItemProperty -Path \$RegPath -Name 'Path' -Value \$New"
        printf '%s\n' "        return \$true"
        printf '%s\n' "    }"
        printf '%s\n' "    return \$false"
        printf '%s\n' "}"
        printf '\n%s\n' "# Clean User PATH"
        printf '%s\n' "if (Clean-RegistryPath 'Registry::HKEY_CURRENT_USER\Environment') {"
        printf '%s\n' "    Write-Host \"✓ User PATH cleaned.\" -ForegroundColor Green"
        printf '%s\n' "}"
        printf '\n%s\n' "# Clean System PATH"
        printf '%s\n' "if (Clean-RegistryPath 'Registry::HKEY_LOCAL_MACHINE\System\CurrentControlSet\Control\
Session Manager\Environment') {"
        printf '%s\n' "    Write-Host \"✓ System PATH cleaned.\" -ForegroundColor Green"
        printf '%s\n' "}"
        printf '\n%s\n\n' "Write-Host \"DONE! Run 'wsl --shutdown' in Windows to see changes in WSL.\" \
            -ForegroundColor Cyan"
    fi
}


# ---------------------------------------------------------------------------
# __cl_step — Prompt-and-run helper for the cl() deep-clean steps.
# Prompts unless --yes was given; on decline it reports [SKIPPED] and returns 1.
# Run from cl() only: it reads yes_mode and bumps deep_count through the
# caller's dynamic scope.
# Usage: __cl_step <label> <prompt> <command...>
# ---------------------------------------------------------------------------
function __cl_step() {
    local label="$1" prompt="$2"
    shift 2
    if (( yes_mode == 0 ))
    then
        local confirm
        read -r -e -p "$prompt [y/N]: " confirm
        if [[ "${confirm,,}" != "y" && "${confirm,,}" != "yes" ]]
        then
            __tac_info "$label" "[SKIPPED]" "$C_Dim"
            return 1
        fi
    fi
    if ! "$@" >/dev/null 2>&1
    then
        # Report the real outcome: a failing apt/brew/docker prune previously
        # showed [COMPLETE].  (Command output — including a sudo password
        # prompt — stays suppressed, as before.)
        __tac_info "$label" "[FAILED]" "$C_Error"
        return 1
    fi
    __tac_info "$label" "[COMPLETE]" "$C_Success"
    deep_count=$(( deep_count + 1 ))
    return 0
}

# ---------------------------------------------------------------------------
# __cl_paths_cleared — read-back witness for cl's "file deletions unless --report"
# claim (docs/contracts/command-contracts.yaml, entry `cl`).
#
# cl's steps are two families.  The tooling prunes (apt/brew/journal/docker/npm)
# report the COMMAND's own rc and leave no console-visible artefact to re-read — that
# is their verification, and the entry's `asserts` says so.  The home-directory
# deletions (thumbnails, trash) leave a path this process can re-stat, so the claim
# "cleared" is not taken from rm's exit status alone: this asserts the directories are
# empty NOW.  A path that does not exist counts as cleared — nothing is left to delete.
# ---------------------------------------------------------------------------
function __cl_paths_cleared() {
    local _dir _had_nullglob _left
    for _dir in "$@"; do
        [[ -d "$_dir" ]] || continue
        # nullglob, so an empty directory yields no entries rather than the literal glob.
        _had_nullglob=0; shopt -q nullglob && _had_nullglob=1
        shopt -s nullglob
        _left=("$_dir"/*)
        (( _had_nullglob )) || shopt -u nullglob
        if (( ${#_left[@]} > 0 )); then
            return 1
        fi
    done
    return 0
}

# Interactive system/cache cleanup command (`cl`).
function cl() {
    local light_mode=0 report_mode=0 yes_mode=0

    # Parse arguments
    while [[ $# -gt 0 ]]
    do
        case "$1" in
            --light|-l) light_mode=1 ;;
            --report|-r) report_mode=1 ;;
            --yes|-y) yes_mode=1 ;;
            *) __tac_info "Usage" "[cl [--light] [--report] [--yes]]" "$C_Error"; return 1 ;;
        esac
        shift
    done

    # Report mode: show what could be cleaned without deleting
    if (( report_mode == 1 ))
    then
        __cl_report
        return 0
    fi

    # Light mode: only python cache (old behavior)
    if (( light_mode == 1 ))
    then
        local count
        count=$(__cleanup_temps)
        __tac_info "Sanitation..." "[$count artifacts removed]" "$C_Success"
        return 0
    fi

    # Default: Full deep cleanup
    local deep_count=0

    # APT cleanup (autoremove + autoclean run as one step)
    if command -v sudo >/dev/null 2>&1 && command -v apt-get >/dev/null 2>&1
    then
        __cl_step "APT cleanup" "Clean APT cache?" \
            bash -c 'sudo apt-get autoremove -y && sudo apt-get autoclean'
    fi

    # Brew cleanup
    if command -v brew >/dev/null 2>&1
    then
        __cl_step "Brew cleanup" "Run brew cleanup?" brew cleanup --prune=all
    fi

    # Journal vacuum
    if command -v journalctl >/dev/null 2>&1
    then
        __cl_step "Journal vacuum" "Vacuum journal logs (>3 days)?" \
            journalctl --vacuum-time=3d
    fi

    # Docker cleanup
    if command -v docker >/dev/null 2>&1
    then
        __cl_step "Docker prune" "Prune Docker system?" \
            docker system prune -f --volumes
    fi

    # Systemd ghost reset (safe - just clears failed state). The rc decides
    # the row: [RESET] used to print whether or not the reset ran (P1 fix 5).
    # No read-back of the failed list — a unit failing anew after the reset
    # is not this step failing.
    if command -v systemctl >/dev/null 2>&1
    then
        if systemctl --user reset-failed >/dev/null 2>&1
        then
            __tac_info "Systemd ghosts" "[RESET]" "$C_Success"
            deep_count=$(( deep_count + 1 ))
        else
            __tac_info "Systemd ghosts" "[RESET FAILED]" "$C_Error"
        fi
    fi

    # NPM cache cleanup (safe - regenerates on demand); same rc rule.
    if command -v npm >/dev/null 2>&1
    then
        if npm cache verify --silent >/dev/null 2>&1
        then
            __tac_info "NPM cache" "[VERIFIED]" "$C_Success"
            deep_count=$(( deep_count + 1 ))
        else
            __tac_info "NPM cache" "[VERIFY FAILED]" "$C_Error"
        fi
    fi

    # Thumbnail cache (safe - regenerates on demand)
    if [[ -d ~/.cache/thumbnails ]]
    then
        # swallow-ok: the rc decides the row below, so the suppression is of rm's message, not of its failure
        if rm -rf ~/.cache/thumbnails/* 2>/dev/null
        then
            __tac_info "Thumbnail cache" "[CLEARED]" "$C_Success"
            deep_count=$(( deep_count + 1 ))
        else
            __tac_info "Thumbnail cache" "[NOT CLEARED - rm refused]" "$C_Warning"
        fi
    fi

    # Trash (safe - user-initiated cleanup)
    if [[ -d ~/.local/share/Trash/files ]]
    then
        # swallow-ok: the rc decides the row below, so the suppression is of rm's message, not of its failure
        if rm -rf ~/.local/share/Trash/files/* ~/.local/share/Trash/info/* 2>/dev/null
        then
            __tac_info "Trash" "[EMPTIED]" "$C_Success"
            deep_count=$(( deep_count + 1 ))
        else
            __tac_info "Trash" "[NOT EMPTIED - rm refused]" "$C_Warning"
        fi
    fi

    # The two home-directory deletions above claim [CLEARED]/[EMPTIED] from rm's exit
    # status; re-stat the paths themselves before the run reports its summary.
    if ! __cl_paths_cleared ~/.cache/thumbnails ~/.local/share/Trash/files ~/.local/share/Trash/info
    then
        __tac_info "Deletions" "[read-back FAILED — a cleared path still holds entries]" "$C_Error"
        return 1
    fi

    # Broken symlinks (list only, don't auto-delete)
    local broken_links=0 _broken_ok=1
    _broken_out=$(__find_broken_links) || _broken_ok=0
    # swallow-ok: grep -c exits 1 when the count is zero, which is a COUNT here, not a failure
    broken_links=$(printf '%s\n' "$_broken_out" | grep -c . || true)
    if (( _broken_ok == 0 ))
    then
        # The second caller of the same scan (see __cl_report_local): piping it into `wc -l`
        # discards find's status, so a walk that failed counted as zero broken links.
        __tac_info "Broken symlinks" "[CHECK FAILED - find could not walk ~]" "$C_Warning"
    elif (( broken_links > 0 ))
    then
        __tac_info "Broken symlinks" "[$broken_links found]" "$C_Warning"
        # Show first 3 as examples
        local broken_sample
        broken_sample=$(__find_broken_links | head -3)
        while IFS= read -r link
        do
            __tac_info "  Example" "$link" "$C_Dim"
        done <<< "$broken_sample"
        if (( broken_links > 3 ))
        then
            __tac_info "  ..." "+$((broken_links - 3)) more" "$C_Dim"
        fi
        __tac_info "  Fix" "Run 'find ~ -xtype l -delete' manually" "$C_Dim"
    fi

    # Summary
    if (( deep_count > 0 ))
    then
        __tac_info "Deep cleanup" "[$deep_count subsystems cleaned]" "$C_Success"
    else
        __tac_info "Sanitation..." "[No cleanup performed]" "$C_Dim"
    fi
}

# ---------------------------------------------------------------------------
# copy_path — Copy the current working directory to the Windows clipboard.
# ---------------------------------------------------------------------------
function copy_path() {
    # The row is built from the RESULT, not from having tried: this used to print
    # "[Clipboard] <path>" in the success colour even when clip.exe was absent and
    # nothing was copied — the one shape a reader cannot detect.
    if pwd | tr -d '\r\n' | clip.exe
    then
        __tac_info "Clipboard" "[$(pwd)]" "$C_Success"
        return 0
    fi
    __tac_info "Clipboard" "[COPY FAILED - clip.exe unavailable or refused]" "$C_Error"
    return 1
}

# ---------------------------------------------------------------------------
# sysinfo — One-line hardware summary without the full dashboard.
# Usage: sysinfo
# ---------------------------------------------------------------------------
function sysinfo() {
    local host_raw
    host_raw=$(__get_host_metrics)
    local cpu gpu0
    IFS='|' read -r cpu gpu0 _ <<< "$host_raw"
    # Ensure numeric values for arithmetic (guard against stale/malformed cache)
    [[ "$cpu"  =~ ^[0-9]+$ ]] || cpu=0
    [[ "$gpu0" =~ ^[0-9]+$ ]] || gpu0=0
    local mem_used mem_total mem_pct
    read -r mem_used mem_total mem_pct \
        <<< "$(free -m | awk 'NR==2{printf "%.1f %.1f %d", $3/1024, $2/1024, $3*100/$2}')"
    local disk
    disk=$(df -h / | awk 'NR==2{print $4}' | sed 's/\([0-9.]\)G/\1 Gb/;s/\([0-9.]\)M/\1 Mb/')
    # CPU colour
    local cpu_color
    cpu_color=$(__threshold_color "$cpu")
    # Memory colour
    local mem_color
    mem_color=$(__threshold_color "$mem_pct")
    # Design tokens are already ANSI-C quoted ($'\e[…]'), so echo -e is
    # unnecessary. Using printf avoids any accidental backslash interpretation.
    # Build the sysinfo line in segments for readability.
    local _sysline=""
    _sysline+="${C_Dim}CPU:${C_Reset} ${cpu_color}${cpu}%${C_Reset} "
    _sysline+="${C_Dim}RAM:${C_Reset} ${mem_color}${mem_used} / ${mem_total} Gb${C_Reset} "
    _sysline+="${C_Dim}Disk:${C_Reset} ${disk} "

    # Integrated GPU (Intel Xe): rendered only when the host profile declares one
    # (TAC_HOST_PROFILE_XE).  Its load is gpu0 from the host-metrics probe; there is
    # no temperature reading for the iGPU (nvidia-smi covers the discrete card only),
    # so this segment is utilisation alone.
    if [[ "${TAC_HOST_PROFILE_XE:-0}" == "1" ]]
    then
        local igpu_color
        igpu_color=$(__threshold_color "$gpu0")
        _sysline+="${C_Dim}${TAC_HOST_IGPU_LABEL:-iGPU}:${C_Reset} ${igpu_color}${gpu0}%${C_Reset} "
    fi

    # Discrete GPU (NVIDIA/CUDA): rendered only when one is actually present
    # (TAC_HOST_CUDA is the runtime-detected fact, not a profile claim).  Its load
    # and temperature come from __get_gpu (nvidia-smi), the only probe with a temp.
    if [[ "${TAC_HOST_CUDA:-0}" == "1" ]]
    then
        local gpu_raw
        gpu_raw=$(__get_gpu)
        local gpu_info="N/A" gpu_color=$C_Dim
        if [[ "$gpu_raw" != "N/A" && "$gpu_raw" != "Querying..." ]]
        then
            local _g_name g_temp g_util _g_mu _g_mt
            IFS=',' read -r _g_name g_temp g_util _g_mu _g_mt <<< "$gpu_raw"
            # Strip whitespace from nvidia-smi CSV fields
            g_util=${g_util// /}
            # Strip trailing % sign for numeric comparison
            g_util=${g_util%%%}
            # Strip whitespace from temperature
            g_temp=${g_temp// /}
            gpu_info="${g_util}%/${g_temp}${DEGREE}C"
            gpu_color=$(__threshold_color "$g_util")
        fi
        _sysline+="${C_Dim}${TAC_HOST_GPU_LABEL:-GPU}:${C_Reset} ${gpu_color}${gpu_info}${C_Reset} "
    fi

    # Drop the one trailing space left by the last appended segment, so the line
    # ends cleanly whether or not any accelerator segment was appended.
    _sysline="${_sysline% }"
    printf '%s\n' "$_sysline"
}

# ---------------------------------------------------------------------------
# __log_trim_within_bound — read-back witness for logtrim's "rewrites target log
# files" claim (docs/contracts/command-contracts.yaml, entry `logtrim`).
#
# The loop counts the files it rewrote, and that count is not the claim.  The claim
# is that they are now BOUNDED, so this re-stats exactly the files this run rewrote
# and returns non-zero when one is still over the bound: a rewritten log that stayed
# oversized means the trim did not take, whatever the count says.
# ---------------------------------------------------------------------------
function __log_trim_within_bound() {
    local _f _size
    for _f in "$@"; do
        [[ -f "$_f" ]] || return 1
        _size=$(stat -c%s "$_f") || return 1
        (( _size <= LOG_MAX_BYTES )) || return 1
    done
    return 0
}

# ---------------------------------------------------------------------------
# logtrim — Trim logs larger than 1 MB to their last 1000 lines.
# ---------------------------------------------------------------------------
function logtrim() {
    local total=0
    local -a _trimmed=()
    local _had_nullglob=0; shopt -q nullglob && _had_nullglob=1
    shopt -s nullglob
    for logfile in "$OC_LOGS"/*.log "$ErrorLogPath" "$LLM_LOG_FILE"
    do
        # swallow-ok: an unreadable log reads as size 0 and is left untrimmed; the summary reports the files it really trimmed
        if [[ -f "$logfile" ]] && (( $(stat -c%s "$logfile" 2>/dev/null || echo 0) > LOG_MAX_BYTES ))
        then
            tail -n 1000 "$logfile" > "${logfile}.tmp" || continue
            [[ -s "${logfile}.tmp" ]] || { rm -f "${logfile}.tmp"; continue; }
            mv "${logfile}.tmp" "$logfile" || { rm -f "${logfile}.tmp"; continue; }
            _trimmed+=("$logfile")
            total=$(( total + 1 ))
        fi
    done
    (( _had_nullglob )) || shopt -u nullglob
    if (( total > 0 )); then
        if __log_trim_within_bound "${_trimmed[@]}"; then
            __tac_info "logtrim" "[Trimmed $total file(s)]" "$C_Success"
        else
            local _msg="[read-back FAILED: a trimmed log is still over the ${LOG_MAX_BYTES}-byte bound]"
            __tac_info "logtrim" "$_msg" "$C_Error"
            return 1
        fi
    else
        __tac_info "logtrim" "[No files trimmed]" "$C_Dim"
    fi
}

# ---------------------------------------------------------------------------
# check-graph-integrity — Validate knowledge graph integrity.
# Checks for orphan relationships and duplicate edges.
# Returns 0 if clean, 1 if issues found.
# Usage: check-graph-integrity [--quiet]
# ---------------------------------------------------------------------------
function check-graph-integrity() {
    local quiet=0
    [[ "${1:-}" == "--quiet" ]] && quiet=1

    local db="$OC_ROOT/memory/registry.sqlite"
    [[ -f "$db" ]] || { ((quiet)) || __tac_info "Graph Integrity" "[SKIPPED: No database]" "$C_Dim"; return 0; }

    local issues=0
    local output=""

    # Check for orphan relationships (target entity doesn't exist)
    local orphans
    _q_rc=0
    orphans=$(sqlite3 "$db" "
        SELECT COUNT(DISTINCT e.target_entity)
        FROM memory_entity_relationships e
        WHERE NOT EXISTS (
            SELECT 1 FROM memory_entity_aliases a
            WHERE a.entity_id = e.target_entity
        );
    " 2>/dev/null) || _q_rc=$?  # swallow-ok: the status is checked below; a failure returns 2
    if (( _q_rc != 0 ))
    then
        ((quiet)) || __tac_info "Graph Integrity" "[CHECK FAILED - the registry could not be queried]" "$C_Error"
        # 2 = the check could not run: a query that FAILED is not a clean graph, and
        # reading it as 0 reported "no issues" about a database nothing could read.
        return 2
    fi

    if (( orphans > 0 )); then
        output+="  ${C_Error}●${C_Reset} Found $orphans orphan relationship targets\n"
        issues=$(( issues + 1 ))
    fi

    # Check for duplicate relationships
    local duplicates
    _q_rc=0
    duplicates=$(sqlite3 "$db" "
        SELECT COUNT(*) - COUNT(DISTINCT entity_id_a || '-' || entity_id_b || '-' || relationship_type)
        FROM memory_entity_relationships;
    " 2>/dev/null) || _q_rc=$?  # swallow-ok: the status is checked below; a failure returns 2
    if (( _q_rc != 0 ))
    then
        ((quiet)) || __tac_info "Graph Integrity" "[CHECK FAILED - the registry could not be queried]" "$C_Error"
        # 2 = the check could not run: a query that FAILED is not a clean graph, and
        # reading it as 0 reported "no issues" about a database nothing could read.
        return 2
    fi

    if (( duplicates > 0 )); then
        output+="  ${C_Warning}●${C_Reset} Found $duplicates duplicate relationships\n"
        issues=$(( issues + 1 ))
    fi

    # Check for isolated entities (no relationships)
    local isolated
    _q_rc=0
    isolated=$(sqlite3 "$db" "
        SELECT COUNT(DISTINCT a.entity_id)
        FROM memory_entity_aliases a
        WHERE NOT EXISTS (
            SELECT 1 FROM memory_entity_relationships r
            WHERE r.entity_id_a = a.entity_id OR r.entity_id_b = a.entity_id
        );
    " 2>/dev/null) || _q_rc=$?  # swallow-ok: the status is checked below; a failure returns 2
    if (( _q_rc != 0 ))
    then
        ((quiet)) || __tac_info "Graph Integrity" "[CHECK FAILED - the registry could not be queried]" "$C_Error"
        # 2 = the check could not run: a query that FAILED is not a clean graph, and
        # reading it as 0 reported "no issues" about a database nothing could read.
        return 2
    fi

    if (( isolated > 5 )); then
        output+="  ${C_Info}○${C_Reset} Found $isolated isolated entities (may be normal)\n"
    fi

    # Report results
    if (( issues > 0 )); then
        ((quiet)) || {
            __tac_header "Graph Integrity Check" "warn"
            printf '%b' "$output"
            __tac_footer
            __tac_info "Graph Integrity" "[ISSUES FOUND: $issues]" "$C_Error"
        }
        return 1
    else
        ((quiet)) || __tac_info "Graph Integrity" "[CLEAN]" "$C_Success"
        return 0
    fi
}

# end of file

# end of file marker
