# shellcheck shell=bash
# No file-level disables any more.  This module is analysed as part of the module
# graph (tools/lint.sh), which resolves the cross-file cases that used to need
# them:
#   SC2153 / SC2154  variables assigned in an earlier-loaded module (LLM_PORT
#                    comes from 01-constants.sh); the graph sees both sides
#   SC2119 / SC2120  used to fire on `ocms` forwarding "$@" to oc-sync-models; since
#                    v36 ocms takes no arguments, so the case is gone
# SC2015 and SC1091 were listed but fire nowhere in this file and have been dropped.
# --- Module: 09e-oc-health ---
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 42
#   v42 (2026-12-29): ocms routes also name defaults/subagents, every agent
#     that inherits defaults (Hal has no model of his own, so he was absent
#     from the table his fallback would fire in), and per-agent subagent
#     routes; a local primary's endpoint is printed beside its UP/DOWN
#     verdict.  Measured that day: defaults.subagents primary was the
#     cuda-qwen4 lane on :18091, down, silently rerouting subagents to the
#     cloud fallback — and ocms showed neither the route nor the port.
#   v41 (2026-12-28): ocms names each agent's primary -> fallbacks and probes
#     local primaries, so a silent reroute to cloud is visible BEFORE it
#     happens (local Tilly fell back to DeepSeek unnoticed when her lane
#     was down; Hal is cloud-primary by Wayne's choice, shown as such).
#   v40 (2026-12-27): remove stale orphan swallow-ok marker above systemctl show.
#   v39 (2026-12-13): classify all 25 swallow sites and flatten multiline cache-refresh
#     continuations into explicit conditional branches.
#   v37 (2026-11-11): one canonical version line; the historical entries below
#     are changelog only, so the loader sums this file once (inspection 13.4.3).
#   v36 (2026-11-01): `oc ms` (ocms) now LISTS the configured model providers and their
#   endpoints, read from openclaw.json. It used to alias oc-sync-models, which ran
#   `openclaw models scan --no-probe --yes | grep -v openrouter/` — an OpenRouter-FREE
#   scan whose every row begins `openrouter/`, so the grep removed all of them and the
#   command printed a header, no rows, and "[SYNCED WITH OPENCLAW]" for a sync that
#   --no-probe explicitly does not write. DeepSeek could never appear: it is a provider
#   (baseUrl https://api.deepseek.com), not an OpenRouter model. The scan is dropped;
#   oc-sync-models now refreshes the hosted catalog (`openclaw models refresh`) and
#   reports its real exit status. oc-diag's [3/5] step shows the provider table instead
#   of the old scan output, and its now-dead probe-session cleanup is gone.
#   v35 (2026-11-01): oc-plugin-update checks no plugin now — Gigabrain and
#   Lossless-Claw are retired like OpenStinger was, so the command reports that
#   nothing is path-installed.
#   v34 (2026-10-31): remove the `oc-stinger` command entirely — OpenStinger is no
#   longer used, so its start/stop/status management is gone too.
#   v33 (2026-10-31): oc-plugin-update no longer checks OpenStinger (it is no longer
#   used), so the updater covers gigabrain and lossless-claw only.
#   v32 (2026-10-30): new `__oc_timer_arming` row, in BOTH human branches, reporting whether
#   this repo's systemd user timers are armed. ProArt read 0 of 10 for days with every automation
#   that watches for a missing layer silent, because none of them looked at arming: install.sh
#   links units and deliberately does not enable them, so arming is a manual step nothing
#   observed. The population comes from TACTICAL_REPO_ROOT rather than the host — iterating what
#   systemd knows censuses the derived set and misses a never-linked unit, and resolving a unit's
#   FragmentPath to find the repo is circular, since `show -p FragmentPath --value` returns rc=0
#   with an EMPTY value for an absent unit and an unreadable one alike. Reported, never gated.
#   v31 (2026-10-29): the local provider's model label takes the card's name from
#   the HOST PROFILE (TAC_HOST_GPU_LABEL) instead of hardcoding this box's GPU.
#   v30 (2026-10-23): the v29 entry below was labelled `v28`, so the marker and its note
#   disagreed; corrected, no behaviour change.
#   v29 (2026-10-23): `oc-env` names a PINNED agent root instead of showing it as if it were the
#   live one.  `scripts/01-constants.sh` v41 honours a caller's pre-set OC_AGENTS, so a non-canonical
#   root is now possible in a shell that used to be impossible to divert; an invisible diversion is
#   the same failure one layer up, so the pin is displayed with `OC_AGENTS_CANONICAL` beside it.
#   (T-JARVIS-018: a probe's OC_AGENTS was silently re-pointed at the live tree and its cleanup line
#   then ran `rm -rf "$OC_AGENTS"` over 303 tracked files.)  The value is kept SHORT deliberately —
#   __tac_line truncates the LABEL, not the value, when the pair exceeds the box.
#   v27 (2026-10-07): `oc-doctor-local` stops flattening a stall into a generic issue —
#   it now returns the SAME three values as `oc health` (0 clean, 5 stalled: alert, do
#   NOT restart, 1 any other issue: repair or restart is legitimate).  Before this the
#   same gateway read 5 from `oc health` and 1 from `oc doctor-local`, which is the
#   ambiguity the exit-code contract exists to remove.  The value is computed once, above
#   the three output branches, and every return uses it.
#   The v26 residual ("no behavioural test surface for oc-doctor-local") is CLOSED: three
#   `oc doctor-local:` cases in tests/unit/33-daemon-guard-patch.bats drive the function
#   with `oc-health` stubbed to print a stalled JSON and return 5 (and to return 0/1 for
#   the other arms), asserting the json field, the human note and the exit code.
#   v26 (2026-10-07): `oc-health` documents its EXIT CODE as a contract.  Wayne's
#   decision that day: the checker gives `stalled` its own code (5) instead of 0, so the
#   bound-but-dark state stops being invisible to a consumer that reads only the status,
#   while `!= 0 -> restart` is explicitly ruled out (a stall recovers by itself; a restart
#   re-enters the drain window).  `oc-health` already returned the checker's code
#   unchanged — this note is the shell side of the contract, and the mapping itself lives
#   in scripts/oc-health-check.py as EXIT_BY_SUMMARY (pinned by tests/test_oc_health_check.py).
#   The SAME change-set fixes the consumer that keyed on `!= 0`: oc-doctor-local now
#   captures the code separately, so 0 AND 5 both render their report (5 also names the
#   stall: "alert, do not restart"), and only 1/unrecognised takes the failure branch —
#   previously a stall discarded the whole JSON and reported gateway health as "unknown".
#   gateway_health also carries the checker's own word (`stalled`) through to the json/plain
#   surfaces instead of flattening it.  (v26 left oc-doctor-local's EXIT contract and its
#   behavioural coverage open; both land in v27.)
#   v25 (2026-10-07): `oc health` also forwards `__so_gateway_bound_age` as
#   OC_HEALTH_GATEWAY_BOUND_AGE_S, the checker's POST-BIND evidence.  Wayne's decision
#   (2026-10-07): keep GATEWAY_COLD_START_BOUND_S = 420 and do not raise it; instead
#   give the measured state — unit active, listener bound, /health still dark past a
#   short post-bind grace — its own signal (STALLED), distinct from a slow-but-normal
#   cold start and from an inactive unit or an unbound port.  Measured on a boot:
#   listener bound 212 s after unit start, first /health 200 at 542 s — a 330 s
#   post-bind dark interval, where an ordinary start serves as it binds.  The number
#   comes from 09a so the journal parsing stays in one module.
#   v24 (2026-10-06): reflow the `plain)` case's enhanced-checker pipeline across a `\`
#   continuation so the file carries no line over 120 characters (§18.3 8.1.8) —
#   behaviour identical.  The marker moves because it IS the change-detection contract:
#   any edit, including this reflow, must move it.
#   v23 (2026-10-06): `oc health` forwards `so`'s gateway lifecycle verdict
#   (__so_gateway_phase) to the enhanced checker as OC_HEALTH_GATEWAY_PHASE, so a
#   bound-but-not-serving gateway during its cold start reads STARTING, not FAIL.
#   The checker's `gateway_health` probe used to return FAIL for a healthy Gateway
#   inside that window (cold starts measured 58-347 s here), so `oc health` and `so`
#   disagreed about one moment and `so` was right. They now read one source of truth
#   for "is the Gateway up", and the STARTING row names the elapsed seconds and the
#   bound so a reader can tell "wait" from "broken" without consulting `so`.
#   v22 (2026-10-02): `oc health` also reports the CUDA card's TRAINING lane
#   (card UBC-GRPO-002): a supervised training run claims the card through
#   bin/train-timeout-runner.sh, and the console must be able to show it and tell it
#   apart from a stuck lane. The row is human-mode only, like the other watches, and
#   every oc-health branch calls it so a box WITH the enhanced checker reports it too.
#   v21 (2026-10-02): consolidates the v20 swallow diagnostics onto ONE helper,
#   __oc_note (message, optional mode), instead of the ad-hoc `printf … >&2` each site
#   carried — §18.3 item 10.7's ask.  oc-doctor-local's notes stay human-mode-only, so
#   its `{`-prefixed --json output is not corrupted by a stderr line.  §18.3 re-baselined
#   deliberately (10.7 181 -> 182: the counter counts the helper's own single write and
#   cannot express "a helper rather than ad-hoc").
#   v20 (2026-10-02): __oc_guard_patch_state gains a `--quiet-when-ok` mode, so `so`
#   can carry the row only when the patch needs acting on. `oc health` keeps calling it
#   with no argument and always shows the state; `so` passes the flag because an
#   always-on row on every start would be noise, while the silent reversion it exists to
#   catch is exactly a "quiet unless stale" case (tests/unit/02-so-startup.bats pins it).
#   Also fixes this file's eight pre-existing blanket-swallow sites: each failure (a
#   PWD restore in oc-stinger, the oc-usage session-cache refresh and direct fetch, the
#   registry read in oc-local-llm, and the health-JSON / models.providers reads in
#   oc-doctor-local) now reports on stderr instead of being discarded, and a failed
#   cache refresh removes its partial .tmp.
#   v19 (2026-09-30): ratchet hygiene only, no behaviour change — the `provider_json`
#   condition is wrapped across two lines so it sits inside §18.3's 120-character bound.
#   v17 (2026-09-30): `oc health` also reports whether the VS Code Testing results
#   logger is still wired — the Python extension's pytest wrapper is patched to record
#   every run, and an extension update replaces it and reverts the patch silently
#   (__oc_vscode_pytest_log_state, both human branches).
#   v16 (2026-09-27): corrected two comments that claimed this box runs the FALLBACK
#   health path because "nothing installs scripts/oc-health-check.py". False:
#   install.sh:298-304 links that checker into ~/.openclaw/workspace/scripts/, the link
#   is present here, and `oc health` prints the checker's own summary — so the enhanced
#   branch is the live one and a row wired only into the fallback is invisible here.
#   v15 (2026-09-27): oc-health reports whether the local daemon guard patch is still
#   applied (__oc_guard_patch_state, wired into both the enhanced-checker branch and
#   the fallback). The cron self-heal detected the 0.24.6 reversion for 15 hours into
#   a log nobody reads, on a box with no mail transport: detection that cannot be
#   delivered is not detection, so the state also goes on a surface a human reads
#   (tests/unit/33-daemon-guard-patch.bats pins the helper, both wirings and --json).
#   v14 (2026-09-24): oc-plugin-update counts every failure it PRINTS, not only the
#   shared helper's rc 2 — a fresh clone that failed and a directory that is not a
#   git checkout both exited 0 (tests/unit/30-plugin-update.bats pins both).
# ==============================================================================
# 09e-oc-health
# ==============================================================================
# @modular-section: openclaw
# @depends: constants, design-tokens, ui-engine, hooks
# @uses: llm-registry, llm-server, maintenance
# @exports: oc-health, oc-diag, oc-doctor-local, oc-failover, oc-sec,
#   oc-cron, oc-skills, oc-plugins, oc-plugin-update, oc-tail, oc-channels,
#   oc-tui, oc-config, oc-docs, oc-usage, oc-local-llm,
#   oc-sync-models, ocms, oc-browser, oc-nodes, oc-sandbox, oc-env,
#   oc-cache-clear

# Idempotent include guard: sub-modules are sourced both by their thin
# loader and directly by the profile/env loaders, so run the body once.
[[ -n "${__TAC_MOD_09E_OC_HEALTH_LOADED:-}" ]] && return 0
__TAC_MOD_09E_OC_HEALTH_LOADED=1

# ---------------------------------------------------------------------------
# __oc_gh_keyring_recurrence — name a token-less `gh` that reached the system
# credential store, per the session journal.
#
# A `gh` invocation carrying no GH_TOKEN falls through to org.freedesktop.secrets,
# and THAT request is what activates gnome-keyring — creating the default keyring
# behind a password prompt when none exists (2026-09-23; `bin/gh` on PATH is the
# fix). The signature is unambiguous, and nothing else on the box watches for it,
# so a recurrence should be named rather than left invisible.
#
# THE WINDOW IS THE JOURNAL'S, NOT THE QUERY'S. The scan asks for 7 days, which is
# only an upper bound: measured on this box 2026-09-23, the user journal retained
# from 11:04 that morning (5,221 entries, 54 MB) — about two and a half hours — and
# the very 10:52:57 line this check exists to find had already rotated out by
# 13:30. The row therefore says "in the retained journal" and never claims 7 days.
#
# It stays out of `oc-health --json` / `--plain` deliberately: those are machine
# surfaces, and a forensic note is not a status.
#
# REPORTED, NOT ENFORCED — a past event is not a current fault, so the caller does
# not count it as an issue.
# ---------------------------------------------------------------------------
function __oc_gh_keyring_recurrence() {
    if ! command -v journalctl >/dev/null 2>&1
    then
        __tac_info "Token-less gh" "[journalctl unavailable — recurrence check skipped]" "$C_Dim"
        return 0
    fi
    local _raw _n _last
    # `sed -n p` keeps the pipeline's status 0 when nothing matches, so an empty
    # result is a result here rather than an error.
    # swallow-ok: journalctl is absent in CI and agent shells; the guard above reports that case
    _raw=$(journalctl --user --since "-7 days" --no-pager 2>/dev/null \
        -g "Activating service name='org\.freedesktop\.secrets'" \
        | grep 'comm="gh' | sed -n 'p')
    if [[ -n "$_raw" ]]
    then
        _n=$(printf '%s\n' "$_raw" | wc -l)
        _last=$(printf '%s\n' "$_raw" | tail -1 | cut -c1-15)
        __tac_info "Token-less gh" \
            "[$_n keyring activation(s) in the retained journal, last $_last]" "$C_Warning"
    else
        __tac_info "Token-less gh" "[none in the retained journal]" "$C_Success"
    fi
}

# ---------------------------------------------------------------------------
# __oc_guard_patch_state — is the local daemon guard patch still applied?
# ---------------------------------------------------------------------------
# WHY: every IDE-companion update replaces `daemon-git-worktree-guard-*.js` and so
# silently reverts the local read-only relaxation — after which a relocated
# `git -C <other-repo> log|status|diff` is refused again as "mutating". A cron
# watchdog (~/.local/bin/qwen-guard-selfheal.sh, :17/:47) re-applies it, but when a
# chunk's spelling changes it can only REPORT that it could not: on 2026-09-27 thirty
# consecutive runs wrote STILL-NEEDS-ATTENTION into a log nobody reads, on a box with
# no mail transport at all, and the reversion stood for hours until a human noticed.
# Detection that cannot be delivered is not detection, so the state belongs on a
# surface a human actually looks at.
#
# Read-only by construction: `--check` reports and never patches, so a health command
# cannot change the guard. Reported, never counted as an issue, and absent from
# --json/--plain — the same contract as __oc_gh_keyring_recurrence above.
#
# Usage: __oc_guard_patch_state [--quiet-when-ok]
#   --quiet-when-ok: print NOTHING when the patch is applied, or when no local patch
#     exists at all.  A status command (see `so`, 09a) shows the row only when there is
#     something to act on, because the state it exists to catch is a reversion — a
#     [APPLIED] row on every healthy start is noise, and a reverted one must not be.
#     `oc health` calls with no argument and always shows the state.
function __oc_guard_patch_state() {
    local _mode="${1:-}"
    local patch="$HOME/.local/bin/qwen-guard-patch.sh"
    if [[ ! -x "$patch" ]]
    then
        if [[ "$_mode" == "--quiet-when-ok" ]]
        then
            return 0
        fi
        __tac_info "Daemon guard patch" "[not installed]" "$C_Dim"
        return 0
    fi
    local check_out="" rc=0
    if command -v timeout >/dev/null
    then
        check_out=$(timeout 10 "$patch" --check 2>&1) || rc=$?
    else
        check_out=$("$patch" --check 2>&1) || rc=$?
    fi
    if (( rc == 0 ))
    then
        if [[ "$_mode" == "--quiet-when-ok" ]]
        then
            return 0
        fi
        __tac_info "Daemon guard patch" "[APPLIED]" "$C_Success"
        return 0
    fi
    __tac_info "Daemon guard patch" "[NOT APPLIED]" "$C_Warning"
    # Name what the check said, so the reader does not have to run it again.
    local first_line
    first_line=$(head -n 1 <<< "$check_out")
    if [[ -n "$first_line" ]]
    then
        printf '  %s\n' "${C_Dim}${first_line}${C_Reset}"
    fi
    local log_file="$HOME/.local/share/qwen-guard/selfheal.log"
    __tac_info "  … fix" \
        "[${patch/#$HOME/~} re-applies it; the self-heal log is ${log_file/#$HOME/~}]" "$C_Dim"
    return 0
}

# ---------------------------------------------------------------------------
# __oc_vscode_pytest_log_state — is the VS Code Testing results logger still wired?
# ---------------------------------------------------------------------------
# WHY: every VS Code Testing run, in every repo and window, is recorded to
# ~/.cache/vscode-pytest/<repo>-<hash>/ because the Python extension's pytest wrapper
# (…/extensions/ms-python.python-*/python_files/vscode_pytest/run_pytest_script.py) is
# patched to load a recorder (2026-09-30).  An EXTENSION UPDATE replaces that wrapper
# and silently reverts the patch — the same shape as the daemon guard patch below and
# the 0.24.6 companion update — after which runs are simply not logged and nothing says
# so.  The results are what a later reader (human or agent) uses to see what a run
# raised, so a silent reversion costs the evidence, not just a convenience.
#
# Read-only by construction: `--check` reports and never patches, so a health command
# cannot change the extension.  Reported, never counted as an issue, and absent from
# --json/--plain — the same contract as __oc_gh_keyring_recurrence and
# __oc_guard_patch_state above.  The exit codes it reads are documented in the tool.
# ---------------------------------------------------------------------------
function __oc_vscode_pytest_log_state() {
    local tool="$HOME/.local/bin/vscode-pytest-log-patch.py"
    if [[ ! -x "$tool" ]]
    then
        __tac_info "Test log patch" "[not installed]" "$C_Dim"
        return 0
    fi
    local check_out="" rc=0
    if command -v timeout >/dev/null
    then
        check_out=$(timeout 10 "$tool" --check 2>&1) || rc=$?
    else
        check_out=$("$tool" --check 2>&1) || rc=$?
    fi
    if (( rc == 0 ))
    then
        __tac_info "Test log patch" "[APPLIED]" "$C_Success"
        return 0
    fi
    if (( rc == 2 ))
    then
        # No Python extension on this box — a legitimate state, not a fault.
        __tac_info "Test log patch" "[no Python extension installed]" "$C_Dim"
        return 0
    fi
    if (( rc == 3 ))
    then
        __tac_info "Test log patch" "[NOT APPLIED - the recorder is missing]" "$C_Warning"
    else
        __tac_info "Test log patch" "[NOT APPLIED - an extension update reverts this]" "$C_Warning"
    fi
    # Name what the check said, so the reader does not have to run it again.
    local first_line
    first_line=$(head -n 1 <<< "$check_out")
    if [[ -n "$first_line" ]]
    then
        printf '  %s\n' "${C_Dim}${first_line}${C_Reset}"
    fi
    __tac_info "  … fix" \
        "[${tool/#$HOME/~} --apply re-applies it, then the next run is logged again]" "$C_Dim"
    return 0
}

# ---------------------------------------------------------------------------
# __oc_timer_arming — are this repo's systemd user timers ARMED, for `oc health`?
#
# Human-mode only, like the other watches: a status row, not a machine field.
# Reported, NEVER gated — `install.sh` links units and deliberately does not
# enable them, because arming is a documented manual step. So a fresh box is
# SUPPOSED to read "armed 0 of N", and a census that escalated that would cry
# wolf on every new host. What is not supposed to happen is this box reading
# 0 of 10 for days while every automation watching for a missing layer stayed
# silent — which is the state ProArt was in on 2026-10-30.
#
# THE POPULATION DOES NOT COME FROM THE HOST. Iterating what systemd knows
# (`list-unit-files --state=linked`) censuses the DERIVED set and is silent
# about a unit that was never linked at all; and resolving a unit's FragmentPath
# to find the repo is circular, because on a box where install.sh never ran
# there is no unit to resolve from — measured, `show -p FragmentPath --value`
# returns rc=0 with an EMPTY value for both an absent unit and an unreadable
# one, so absent and unreadable are the same reading. The manifest therefore
# comes from TACTICAL_REPO_ROOT, which 01-constants.sh derives from this file's
# own location: known by construction, unambiguous, and not derived from the
# thing whose absence is the question.
#
# Four states, and the third is not a number:
#   armed        - is-enabled would run it (enabled / enabled-runtime)
#   linked       - placed, never armed: an incomplete install, not a resting state
#   enabled but inactive - armed and stopped
#   manifest-unknown     - TACTICAL_REPO_ROOT absent or has no systemd/*.timer.
#                          Printed as its own state; NEVER rendered as "0 of 0".
#
# The standalone prober with the throwaway-timer self-test lives at
# workspace-jarvis/scripts/timer-arming-census.sh; this row is the one that
# reaches `oc health` without editing another lane.
# ---------------------------------------------------------------------------
function __oc_timer_arming() {
    local _root="${TACTICAL_REPO_ROOT:-}"
    local _dir="$_root/systemd"
    local _u _state
    local _total=0 _armed=0 _linked=0 _stalled=0
    local _armed_list="" _linked_list="" _stalled_list=""

    if [[ -z "$_root" || ! -d "$_dir" ]]
    then
        __tac_info "Timer arming" \
            "[MANIFEST UNKNOWN — no repo root, so nothing censused; this is not '0 armed']" "$C_Warning"
        return 0
    fi

    for _u in "$_dir"/*.timer
    do
        [[ -e "$_u" ]] || continue
        _total=$(( _total + 1 ))
        local _n
        _n=$(basename "$_u")
        # Historical note: is-enabled exits non-zero for disabled/static/not-found;
        # `show -p ... --value` rather than is-enabled/is-active: it exits 0 and writes
        # nothing to stderr for a unit systemd has never heard of, so this reads the state
        # with NO swallow at all. is-enabled would need `2>/dev/null || true` (two counted
        # swallow sites) to say the same thing, and an unexplained swallow is the reason
        # the swallow baseline exists.
        _state=$(systemctl --user show -p UnitFileState --value "$_n")
        case "$_state" in
            enabled|enabled-runtime)
                _armed=$(( _armed + 1 )); _armed_list+=" $_n"
                if [[ "$(systemctl --user show -p ActiveState --value "$_n")" != "active" ]]
                then
                    _stalled=$(( _stalled + 1 )); _stalled_list+=" $_n"
                fi
                ;;
            linked|linked-runtime)
                _linked=$(( _linked + 1 )); _linked_list+=" $_n"
                ;;
            *)
                # disabled / static / not-found / empty: the unit exists in the repo
                # but systemd will not run it. Counted with the linked ones because
                # from the operator's side the fault and the fix are the same.
                _linked=$(( _linked + 1 )); _linked_list+=" $_n"
                ;;
        esac
    done

    if [[ $_total -eq 0 ]]
    then
        __tac_info "Timer arming" \
            "[MANIFEST UNKNOWN — $_dir has no *.timer; this is not '0 armed']" "$C_Warning"
        return 0
    fi

    if [[ $_armed -eq $_total ]]
    then
        __tac_info "Timer arming" \
            "[armed $_armed of $_total]" "$C_Success"
    else
        __tac_info "Timer arming" \
            "[armed $_armed of $_total — $_linked placed but not running]" "$C_Warning"
    fi
    if [[ -n "$_linked_list" ]]
    then
        printf '      not running:%s\n' "$_linked_list"
    fi
    if [[ $_stalled -gt 0 ]]
    then
        printf '      enabled but inactive:%s\n' "$_stalled_list"
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __oc_train_lane — the CUDA card's TRAINING lane, for `oc health`.
#
# Card UBC-GRPO-002 asks the console to show a long GPU training run in its health
# view and to tell it apart from a stuck lane.  A training run claims the card
# through bin/train-timeout-runner.sh, which holds the bench lock
# ($LLM_BENCH_LOCK_FILE) for the whole run; the lock file alone cannot say which
# lane holds it, so the identity comes from __llm_train_lane_holder — the EXECUTING
# runner artefact, the same rule bin/gpu-busy.sh uses (the two are pinned together
# by a drift test in tests/unit/12-gpu-exclusivity.bats).
#
# Three states, and the difference between the last two is the whole point:
#   RUNNING — a training tenant is executing: name its pid and how long it has run.
#   HELD    — the bench lock exists but no training tenant runs: another lane (a
#             bench/autotune) holds it, OR a SIGKILL left a stale file behind — the
#             "stuck lane" a reader must not mistake for a live training run.
#   IDLE    — no training run and no bench lock.
#
# Human-mode only, like the other watches: this is a status row, not a machine field.
# ---------------------------------------------------------------------------
function __oc_train_lane() {
    local _lock="${LLM_BENCH_LOCK_FILE:-/tmp/llm-bench.lock}"
    local _holder=""
    if declare -f __llm_train_lane_holder &>/dev/null
    then
        # swallow-ok: the helper's non-zero exit IS the "no training tenant" answer read below
        _holder=$(__llm_train_lane_holder 2>/dev/null || true)
    fi
    if [[ -n "$_holder" ]]
    then
        local _elapsed="" _age=""
        # swallow-ok: a holder gone between the lookup and here yields no ps row; state stays RUNNING
        _elapsed=$(ps -o etimes= -p "$_holder" 2>/dev/null | tr -d ' ')
        if [[ "$_elapsed" =~ ^[0-9]+$ ]]
        then
            _age=" elapsed=$(( _elapsed / 3600 ))h$(( (_elapsed % 3600) / 60 ))m"
        fi
        __tac_info "Training lane" "[RUNNING pid=$_holder$_age]" "$C_Highlight"
    elif [[ -e "$_lock" ]]
    then
        __tac_info "Training lane" \
            "[HELD by another lane (lock: $_lock) — no training tenant]" "$C_Warning"
    else
        __tac_info "Training lane" "[IDLE]" "$C_Dim"
    fi
    return 0
}

# oc-health — the health report.  Its EXIT CODE IS A CONTRACT (Wayne, 2026-10-07; the
# mapping lives in scripts/oc-health-check.py as EXIT_BY_SUMMARY, and this function
# returns the checker's code unchanged):
#   0  ok | info | warn | starting — healthy, merely degraded, or a NORMAL cold start
#   5  stalled — the listener is bound and dark past the post-bind grace: ALERT, NEVER
#      RESTART (the state that recovers by itself; a restart re-enters the drain window
#      that turned one restart into a 15.5-minute outage)
#   1  fail — an inactive unit, or a start that stopped producing evidence: repair or
#      restart IS legitimate; also the conservative default for an unrecognised summary
# CONSUMERS MUST KEY ON THE VALUE.  `!= 0 -> restart` must not be written anywhere: it
# reads a stall as a reason to restart.  (The fallback path below — a box without the
# enhanced checker — has no stall state and keeps returning 0/1.)
function oc-health() {
    local output_mode="human"
    case "${1:-}" in
        --json) output_mode="json" ;;
        --plain) output_mode="plain" ;;
        --verbose|-v) output_mode="verbose" ;;
        *) ;;
    esac

    # Check if enhanced health check script exists
    local enhanced_script="$HOME/.openclaw/workspace/scripts/oc-health-check.py"

    if [[ -f "$enhanced_script" ]]
    then
        # Hand the checker the SAME lifecycle verdict `so` acts on, so the two can no
        # longer disagree about one moment: a gateway whose port is bound but whose
        # HTTP server is not serving yet is STARTING through its cold start, not
        # FAIL. `__so_gateway_phase` lives in 09a-oc-gateway.sh, which a harness may
        # not load; when it is absent the checker falls back to its own
        # unit+port+start-age evidence rather than inventing a second journal
        # classifier, so the absence is handled rather than assumed away.
        local _gw_phase="" _gw_bound_age=""
        if declare -F __so_gateway_phase >/dev/null 2>&1
        then
            _gw_phase=$(__so_gateway_phase "openclaw-gateway.service")
        fi
        # The POST-BIND evidence, forwarded the same way: the checker needs it to tell a
        # listener that has just bound from one bound and dark for minutes (its STALLED
        # row).  Empty when 09a is absent or the bind line has aged out, which the
        # checker reads as "no post-bind evidence" and handles with the elapsed bound.
        if declare -F __so_gateway_bound_age >/dev/null 2>&1
        then
            _gw_bound_age=$(__so_gateway_bound_age "openclaw-gateway.service")
        fi
        # Use comprehensive health check
        local _enhanced_rc=0
        case "$output_mode" in
            json)
                OC_HEALTH_GATEWAY_PHASE="$_gw_phase" \
                OC_HEALTH_GATEWAY_BOUND_AGE_S="$_gw_bound_age" \
                    "$TAC_PYTHON" "$enhanced_script" --json
                ;;
            plain)
                OC_HEALTH_GATEWAY_PHASE="$_gw_phase" \
                OC_HEALTH_GATEWAY_BOUND_AGE_S="$_gw_bound_age" \
                    "$TAC_PYTHON" "$enhanced_script" --json \
                    | jq -r '.checks[] | "\(.name): \(.status) - \(.message)"'
                ;;
            verbose)
                OC_HEALTH_GATEWAY_PHASE="$_gw_phase" \
                OC_HEALTH_GATEWAY_BOUND_AGE_S="$_gw_bound_age" \
                    "$TAC_PYTHON" "$enhanced_script" --verbose
                ;;
            *)
                OC_HEALTH_GATEWAY_PHASE="$_gw_phase" \
                OC_HEALTH_GATEWAY_BOUND_AGE_S="$_gw_bound_age" \
                    "$TAC_PYTHON" "$enhanced_script"
                ;;
        esac
        _enhanced_rc=$?
        # The recurrence watch is OUR check, not the enhanced checker's: this branch
        # returns before the fallback rows, so it must call the watch itself, or the
        # row would be dead code on a box that HAS the checker installed.
        # CORRECTED 2026-09-24: this note used to end "— which is every box here", and
        # that contradicted the fallback's own note (see the end of this function).
        # CORRECTED 2026-09-27: it then claimed "nothing installs
        # scripts/oc-health-check.py … so this box runs the FALLBACK and this branch is
        # the dormant one here", which is false — install.sh:298-304 links that file
        # into ~/.openclaw/workspace/scripts/, and the link is in place here
        # (created 2026-09-24 14:27). `oc health` on this box prints the checker's own
        # summary ("OpenClaw Health Summary: …", scripts/oc-health-check.py:247), so
        # THIS is the live branch and the fallback is the dormant one. A row wired only
        # into the fallback is therefore invisible here — wire both.
        if [[ "$output_mode" == "human" ]]
        then
            __oc_gh_keyring_recurrence
            __oc_guard_patch_state
            __oc_vscode_pytest_log_state
            __oc_train_lane
            __oc_timer_arming
        fi
        return "$_enhanced_rc"
    fi

    # Fallback to basic health check if enhanced script not found
    local cli_installed=1
    local port_listening=0
    local health_status="unknown"

    if [[ "$__TAC_OPENCLAW_OK" != "1" ]]
    then
        cli_installed=0
        if [[ "$output_mode" == "json" ]]
        then
            printf '{"cli_installed":false,"port":%s,"port_listening":false,"health_status":"missing_cli"}\n' \
                "$OC_PORT"
            return 1
        fi
        if [[ "$output_mode" == "plain" ]]
        then
            printf '%s\n' "cli_installed=0"
            printf '%s\n' "port=$OC_PORT"
            printf '%s\n' "port_listening=0"
            printf '%s\n' "health_status=missing_cli"
            return 1
        fi
        __tac_info "OpenClaw CLI" "[NOT INSTALLED]" "$C_Error"
        return 1
    fi
    if __test_port "$OC_PORT"
    then
        port_listening=1
    else
        if [[ "$output_mode" == "json" ]]
        then
            printf '{"cli_installed":true,"port":%s,"port_listening":false,"health_status":"port_closed"}\n' \
                "$OC_PORT"
            return 1
        fi
        if [[ "$output_mode" == "plain" ]]
        then
            printf '%s\n' "cli_installed=1"
            printf '%s\n' "port=$OC_PORT"
            printf '%s\n' "port_listening=0"
            printf '%s\n' "health_status=port_closed"
            return 1
        fi
        __tac_info "Gateway Port $OC_PORT" "[NOT LISTENING]" "$C_Error"
        return 1
    fi
    # Use direct curl to /health endpoint (doesn't require auth)
    local health_out
    # swallow-ok: curl failure or non-2xx status leaves health_out empty and reports no_response
    health_out=$(curl -sf --max-time 3 "http://127.0.0.1:${OC_PORT}/health" 2>/dev/null)
    if [[ -n "$health_out" ]]
    then
        local ok_val
        # swallow-ok: non-JSON health body leaves ok_val empty and falls back to status check
        ok_val=$(jq -r '.ok // false' <<< "$health_out" 2>/dev/null)
        if [[ "$ok_val" == "true" ]]
        then
            health_status="ok"
        else
            local status_val
            # swallow-ok: non-JSON health body yields empty status_val and maps to unknown
            status_val=$(jq -r '.status // "unknown"' <<< "$health_out" 2>/dev/null)
            [[ -z "$status_val" || "$status_val" == "null" ]] && status_val="unknown"
            health_status="$status_val"
        fi
    else
        health_status="no_response"
    fi

    if [[ "$output_mode" == "json" ]]
    then
        printf '{'
        printf '"cli_installed":%s,' "$([[ $cli_installed -eq 1 ]] && echo true || echo false)"
        printf '"port":%s,' "$OC_PORT"
        printf '"port_listening":%s,' "$([[ $port_listening -eq 1 ]] && echo true || echo false)"
        printf '"health_status":"%s"' "$(__llm_json_escape "$health_status")"
        printf '}\n'
        [[ "$health_status" == "ok" || "$health_status" == "healthy" ]]
        return
    fi

    if [[ "$output_mode" == "plain" ]]
    then
        printf '%s\n' "cli_installed=$cli_installed"
        printf '%s\n' "port=$OC_PORT"
        printf '%s\n' "port_listening=$port_listening"
        printf '%s\n' "health_status=$health_status"
        [[ "$health_status" == "ok" || "$health_status" == "healthy" ]]
        return
    fi

    __tac_info "Gateway Port $OC_PORT" "[LISTENING]" "$C_Success"
    local health_color=$C_Warning
    if [[ $health_status == "ok" || $health_status == "healthy" ]]
    then
        health_color=$C_Success
    fi
    if [[ "$health_status" == "no_response" ]]
    then
        __tac_info "Health Probe" "[NO RESPONSE]" "$C_Warning"
    else
        __tac_info "Health Status" "[${health_status^^}]" "$health_color"
    fi

    # Watches for the gh keyring fall-through coming back (see the helper for why:
    # reported, never counted as an issue, and absent from --json/--plain). This is
    # the path `oc health` takes on a box WITHOUT the enhanced checker — NOT this one,
    # which has it linked in place (see the branch note above). A row added only here
    # is invisible on this box, so both branches carry these calls.
    __oc_gh_keyring_recurrence
    # Same contract for the daemon guard patch: the cron self-heal can detect a
    # reversion and still not repair it, and its failure currently reaches no one, so
    # the state is shown here too (see __oc_guard_patch_state for the incident).
    __oc_guard_patch_state
    # …and for the VS Code Testing results logger, whose patch an extension update
    # reverts silently (see __oc_vscode_pytest_log_state), and the CUDA card's
    # training lane (see __oc_train_lane).
    __oc_vscode_pytest_log_state
    __oc_train_lane
    __oc_timer_arming
}

# ---------------------------------------------------------------------------
# oc-cron — OpenClaw scheduler management (list / add / runs).
# ---------------------------------------------------------------------------
function oc-cron() {
    local action="${1:-list}"
    (( $# > 0 )) && shift
    case "$action" in
        list) openclaw cron list ;;
        add)  openclaw cron add "$@" ;;
        runs) openclaw cron runs "$@" ;;
        *)    echo "Usage: oc-cron {list|add|runs} [args...]" ;;
    esac
}

# ---------------------------------------------------------------------------
# oc-skills — List installed and eligible OpenClaw skills.
# ---------------------------------------------------------------------------
function oc-skills() {
    if command -v clawhub >/dev/null 2>&1
    then
        clawhub list
    else
        openclaw skills list --eligible
    fi
}

# ---------------------------------------------------------------------------
# oc-plugins — OpenClaw plugin management.
# ---------------------------------------------------------------------------
function oc-plugins() {
    local action="${1:-list}"
    case "$action" in
        list)    openclaw plugins list ;;
        doctor)  openclaw plugins doctor ;;
        enable)  openclaw plugins enable "$2" ;;
        disable) openclaw plugins disable "$2" ;;
        update)  oc-plugin-update "$2" ;;
        *)       echo "Usage: oc-plugins {list|doctor|enable|disable|update} [id]" ;;
    esac
}

# ---------------------------------------------------------------------------
# oc-plugin-update — Update OpenClaw plugins from upstream git repos.
# Usage: oc-plugin-update [plugin-id|--all]
# Every path-installed plugin (OpenStinger, Gigabrain, Lossless-Claw) was retired,
# so there is nothing to update here; the command reports that and stays.
# ---------------------------------------------------------------------------
function oc-plugin-update() {
    __tac_header "OPENCLAW PLUGIN UPDATE" "open"
    __tac_line "Update Status" "[NO PATH-INSTALLED PLUGINS - all retired]" "$C_Dim"
    __tac_footer
}

# ---------------------------------------------------------------------------
# oc-tail — Live-tail the OpenClaw gateway logs in the terminal.
# ---------------------------------------------------------------------------
function oc-tail() {
    openclaw logs --follow
}

# ---------------------------------------------------------------------------
# oc-channels — Channel management wrapper (list/status/logs/add/remove).
# ---------------------------------------------------------------------------
function oc-channels() {
    local action="${1:-list}"
    (( $# > 0 )) && shift
    case "$action" in
        list)   openclaw channels list ;;
        status) openclaw channels status --probe ;;
        logs)   openclaw channels logs "$@" ;;
        add)    openclaw channels add "$@" ;;
        remove) openclaw channels remove "$@" ;;
        *)      echo "Usage: oc-channels {list|status|logs|add|remove} [args...]" ;;
    esac
}

# ---------------------------------------------------------------------------
# oc-sec — Run a deep security audit on the OpenClaw installation.
# ---------------------------------------------------------------------------
function oc-sec() {
    openclaw security audit --deep
}

# ---------------------------------------------------------------------------
# oc-tui — Launch the OpenClaw built-in terminal user interface.
# ---------------------------------------------------------------------------
function oc-tui() {
    openclaw tui
}

# ---------------------------------------------------------------------------
# oc-config — Get or set OpenClaw configuration values.
# Usage: oc-config get <key> | set <key> <value> | unset <key>
# ---------------------------------------------------------------------------
function oc-config() {
    if [[ -z "$*" ]]
    then
        printf '%s\n' "${C_Dim}Usage:${C_Reset} oc-config get <key> | set <key> <value> | unset <key>"
        return 1
    fi
    openclaw config "$@"
}

# ---------------------------------------------------------------------------
# oc-docs — Search the OpenClaw documentation from the terminal.
# ---------------------------------------------------------------------------
function oc-docs() {
    if [[ -z "$*" ]]
    then
        printf '%s\n' "${C_Dim}Usage:${C_Reset} oc-docs <search query>"
        return 1
    fi
    openclaw docs "$*"
}

# ---------------------------------------------------------------------------
# oc-usage — Show recent token/cost usage statistics.
# Usage: oc-usage [period] (default: 7d)
# Note: The period argument is accepted for compatibility but currently
#       shows all-time stats since the openclaw CLI doesn't support date filtering.
# ---------------------------------------------------------------------------
function oc-usage() {
    local session_cache="$TAC_CACHE_DIR/oc_sessions.json"

    # Refresh sessions cache if stale or missing (5s TTL)
    local now mtime
    now=$(date +%s)
    if [[ -f "$session_cache" ]]; then
        # swallow-ok: unreadable stat forces mtime 0 so cache refresh runs
        mtime=$(stat -c %Y "$session_cache" 2>/dev/null || echo 0)
    else
        mtime=0
    fi

    if (( now - mtime < 0 || now - mtime > 5 )); then
        if [[ "$__TAC_OPENCLAW_OK" == "1" ]]; then
            # A failed fetch or move is reported and the partial .tmp removed, never
            # silently ignored: the reader below falls back to a visible
            # "[No session data available]" row while the cache stays empty.
            local _cache_ok=1
            # swallow-ok: openclaw versions without --all-agents fall back to --json below
            if ! openclaw sessions --all-agents --json > "${session_cache}.tmp" 2>/dev/null; then
                # swallow-ok: fetch error is recorded via _cache_ok=0 and reported by __oc_note
                if ! openclaw sessions --json > "${session_cache}.tmp" 2>/dev/null; then
                    _cache_ok=0
                fi
            fi
            # swallow-ok: cache move error is recorded via _cache_ok=0 and reported by __oc_note
            if (( _cache_ok )) && ! mv "${session_cache}.tmp" "$session_cache" 2>/dev/null; then
                _cache_ok=0
            fi
            if (( ! _cache_ok )); then
                rm -f "${session_cache}.tmp"
                __oc_note "[oc-usage] session cache refresh failed — using the previous cache"
            fi
        fi
    fi

    # Read cached JSON or fetch directly
    local sessions_json
    if [[ -f "$session_cache" ]]; then
        sessions_json=$(cat "$session_cache")
    elif [[ "$__TAC_OPENCLAW_OK" == "1" ]]; then
        # swallow-ok: openclaw versions without --all-agents fall back to --json below
        if ! sessions_json=$(openclaw sessions --all-agents --json 2>/dev/null); then
            # swallow-ok: fetch error is reported explicitly via __oc_note and empty payload
            if ! sessions_json=$(openclaw sessions --json 2>/dev/null); then
                sessions_json=""
                __oc_note "[oc-usage] both session fetches failed — reporting no session data"
            fi
        fi
    fi

    if [[ -z "$sessions_json" || "$sessions_json" == "null" ]]; then
        __tac_info "Usage" "[No session data available]" "$C_Warning"
        return 0
    fi

    # Aggregate token stats from all sessions
    local _usage_jq='
        # Normalize input: handle array, object with .sessions, or object with .items
        (if type=="array" then .
         elif (.sessions?) then .sessions
         elif (.items?) then .items
         else . end)
        | map(. // {})
        | {
            total_input: (map(.inputTokens // 0) | add // 0),
            total_output: (map(.outputTokens // 0) | add // 0),
            total_tokens: (map(.totalTokens // 0) | add // 0),
            total_context: (map(.contextTokens // 0) | add // 0),
            session_count: length,
            total_cost: (map(.costUSD // .totalCost // 0) | add // 0)
          }
        | "Input: \(.total_input)\nOutput: \(.total_output)\nTotal: \(.total_tokens)\n"
        + "Context: \(.total_context)\nSessions: \(.session_count)\nCost: $\(.total_cost)"
    '
    local stats
    # swallow-ok: malformed session JSON leaves stats empty and prints No token data warning
    stats=$(printf '%s' "$sessions_json" | jq -r "$_usage_jq" 2>/dev/null)

    if [[ -z "$stats" ]]; then
        __tac_info "Usage" "[No token data found in sessions]" "$C_Warning"
        return 0
    fi

    # Display formatted usage stats
    printf '%s\n' "${C_Highlight}OpenClaw Usage Statistics${C_Reset}"
    printf '%s\n' ""
    printf '%s\n' "$stats" | while IFS= read -r line; do
        printf '%s\n' "  $line"
    done
}

# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# oc-local-llm — Configure OpenClaw to use the local llama.cpp server.
# Binds OpenClaw's model provider to the local inference endpoint so agents
# use your RTX 3050 Ti instead of paying for cloud API calls.
# ---------------------------------------------------------------------------
function oc-local-llm() {
    if ! __test_port "$LLM_PORT"
    then
        __tac_info "Local LLM" "[OFFLINE - Start a model first]" "$C_Error"
        return 1
    fi
    # Read the active model's name and GGUF filename from the registry
    local model_name="local" model_file=""
    local _entry=""
    # swallow-ok: failure to read active registry entry is surfaced via __oc_note and falls back
    if ! _entry=$(__llm_active_entry 2>/dev/null)
    then
        _entry=""
        __oc_note "[oc-local-llm] could not read the active model from the registry — using the 'local' fallback name"
    fi
    if [[ -n "$_entry" ]]
    then
        IFS='|' read -r _ _name _file _ <<< "$_entry"
        [[ -n "$_name" ]] && model_name="$_name"
        [[ -n "$_file" ]] && model_file="$_file"
    fi

    # Update the local-llama provider in models.providers (the correct config path).
    # Build the provider JSON with jq and write it in a single config set call.
    local provider_json
    provider_json=$(jq -n \
        --arg url "http://127.0.0.1:${LLM_PORT}/v1" \
        --arg id "${model_file:-local}" \
        --arg name "${model_name} (Local ${TAC_HOST_GPU_LABEL:-GPU})" \
        '{
            baseUrl: $url,
            api: "openai-completions",
            models: [{
                id: $id,
                name: $name,
                api: "openai-completions",
                reasoning: false,
                input: ["text"],
                cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0 }
            }]
        }')
    # swallow-ok: openclaw config set noise suppressed; gateway restart and port probe verify outcome
    openclaw config set models.providers.local-llama "$provider_json" 2>/dev/null

    # swallow-ok: restart stderr suppressed before explicit /health port probe check below
    openclaw gateway restart 2>/dev/null
    # Verify the gateway actually came back up after reconfiguration
    sleep 2
    if __test_port "$OC_PORT"
    then
        __tac_info "OpenClaw → Local LLM" "[LINKED: $model_name on port $LLM_PORT]" "$C_Success"
    else
        __tac_info "OpenClaw → Local LLM" "[LINKED but gateway not responding]" "$C_Warning"
    fi
}

# ---------------------------------------------------------------------------
# oc-sync-models — Refresh OpenClaw's hosted model catalog.
# ---------------------------------------------------------------------------
# Until v36 this ran `openclaw models scan --no-probe --yes | grep -v openrouter/`.
# That command scans OpenRouter's FREE models and nothing else (its own --help:
# "Scan OpenRouter free models for tools + images"), and every row it emits begins
# `openrouter/` — so the grep deleted all of them and the command printed a column
# header, zero rows, and a "[SYNCED WITH OPENCLAW]" line for a sync that --no-probe
# explicitly does not write. It never read or wrote models.conf either.
function oc-sync-models() {
    local out
    if out=$(openclaw models refresh --json 2>&1)
    then
        __tac_info "Model Catalog" "[REFRESHED FROM OPENCLAW]" "$C_Success"
        return 0
    fi
    __oc_note "$out"
    __tac_info "Model Catalog" "[REFRESH FAILED]" "$C_Error"
    return 1
}

# ---------------------------------------------------------------------------
# ocms — List every model provider OpenClaw is configured with, and the endpoint
# each one posts to (`oc ms`).
# ---------------------------------------------------------------------------
# Read from openclaw.json rather than through `openclaw config get`: that call takes
# the state DB's read admission, so it answers "state/openclaw.sqlite is undergoing
# offline maintenance" during exactly the windows this is consulted in (measured
# 2026-11-01 while another session ran `openclaw doctor --fix`).
#
# Only the credential's SHAPE is printed — an env ref's VARIABLE NAME, or the name of
# a declared auth profile — never a key value. A string apiKey is printed as a profile
# name only when auth.profiles declares it; anything else is withheld.
function ocms() {
    local cfg="${OPENCLAW_CONFIG_PATH:-$OC_ROOT/openclaw.json}"
    local shown="${cfg/#$HOME/~}"
    if [[ ! -f "$cfg" ]]
    then
        __tac_info "Model Providers" "[NO CONFIG: $shown]" "$C_Warning"
        return 1
    fi

    local rows
    if ! rows=$(jq -r '
        . as $root
        | ($root.models.providers // {}) | to_entries[]
        | [
            .key,
            (if (.value.baseUrl // "") == "" then "(provider default)" else .value.baseUrl end),
            (.value.apiKey
             | if type == "object" then ((.source // "?") + ":" + (.id // "?"))
               elif type == "string" then
                   (if ($root.auth.profiles // {})[.] != null then "profile:" + .
                    else "(withheld)" end)
               else "none" end),
            ((.value.models // []) | length),
            ((.value.models // [])
             | map(.id + ((.contextWindow // 0) as $c
                          | if ($c | type) == "number" and $c > 0
                            then " (\($c / 1000 | floor))k" else "" end))
             | join(", "))
          ] | @tsv' "$cfg" 2>&1)
    then
        __oc_note "[ocms] could not read models.providers from $shown: $rows"
        __tac_info "Model Providers" "[UNREADABLE: $shown]" "$C_Error"
        return 1
    fi

    if [[ -z "$rows" ]]
    then
        __tac_info "Model Providers" "[NONE CONFIGURED: $shown]" "$C_Warning"
        return 1
    fi

    printf '%-20s %-6s %-28s %s\n' "PROVIDER" "MODELS" "KEY" "ENDPOINT"
    local provider endpoint key count models
    while IFS=$'\t' read -r provider endpoint key count models
    do
        printf '%-20s %-6s %-28s %s\n' "$provider" "$count" "$key" "$endpoint"
        [[ -n "$models" ]] && printf '  %s\n' "$models"
    done <<< "$rows"
    printf '%s\n' "${C_Dim}  source: $shown — \"(provider default)\" means baseUrl is unset and"
    printf '%s\n' "  the bundled provider catalog supplies the endpoint.${C_Reset}"
    # Fallback visibility: primary -> fallbacks for defaults, the
    # defaults/subagents route, EVERY agent (one with no model of its own
    # inherits defaults and is labelled so — Hal is that shape, and omitting
    # him hid the route his turns actually take), and any per-agent
    # subagents route; plus a live probe of LOCAL primaries. A local
    # primary whose endpoint does not answer means the next turn silently
    # reroutes to the fallback -- say so here, where Wayne looks.
    local routes _routes_jq
    _routes_jq='
        . as $root
        | def route($name; $m):
            [$name, ($m.primary // "(none)"),
             (($m.fallbacks // []) | join(", "))] | @tsv;
          route("defaults"; $root.agents.defaults.model // {}),
          (if $root.agents.defaults.subagents.model.primary != null
           then route("defaults/subagents";
                      $root.agents.defaults.subagents.model)
           else empty end),
          (($root.agents.entries // {}) | to_entries[]
           | route(.key + (if .value.model.primary == null
                           then " (inherits defaults)" else "" end);
                   (.value.model // $root.agents.defaults.model // {}))),
          (($root.agents.entries // {}) | to_entries[]
           | select(.value.subagents.model.primary != null)
           | route(.key + "/subagents"; .value.subagents.model))'
    # swallow-ok: unreadable routes leave the provider table above standing alone
    routes=$(jq -r "$_routes_jq" "$cfg" 2>/dev/null) || routes=""
    if [[ -n "$routes" ]]
    then
        printf '%s\n' "AGENT ROUTES (primary -> fallbacks; a down local primary reroutes silently)"
        local agent primary fallbacks provider base health
        while IFS=$'\t' read -r agent primary fallbacks
        do
            provider="${primary%%/*}"
            # swallow-ok: a missing provider baseUrl reads as cloud below, never as a down local lane
            base=$(jq -r --arg p "$provider" '.models.providers[$p].baseUrl // ""' "$cfg" 2>/dev/null) || base=""
            if [[ "$base" == http://127.0.0.1:* || "$base" == http://localhost:* ]]
            then
                # swallow-ok: a failed probe IS the finding — empty health prints FALLBACK WOULD FIRE below
                health=$(curl -s -m 3 "${base%/v1}/health" 2>/dev/null) || health=""
                if [[ "$health" == *'"loaded": true'* || "$health" == *'"loaded":true'* \
                   || "$health" == *'"status":"ok"'* || "$health" == *'"status": "ok"'* ]]
                then
                    printf '  %-28s %s [local UP %s] -> %s\n' \
                        "$agent" "$primary" "$base" "${fallbacks:-(no fallback)}"
                else
                    printf '  %-28s %s [local DOWN %s — FALLBACK WOULD FIRE] -> %s\n' \
                        "$agent" "$primary" "$base" "${fallbacks:-(no fallback)}"
                fi
            else
                printf '  %-28s %s [cloud] -> %s\n' "$agent" "$primary" "${fallbacks:-(no fallback)}"
            fi
        done <<< "$routes"
    fi
    return 0
}

# ---------------------------------------------------------------------------
# oc-browser — OpenClaw browser automation lifecycle.
# ---------------------------------------------------------------------------
function oc-browser() {
    local action="${1:-status}"
    (( $# > 0 )) && shift
    case "$action" in
        status) openclaw browser status ;;
        start)  openclaw browser start ;;
        stop)   openclaw browser stop ;;
        open)   openclaw browser open "$@" ;;
        *)      echo "Usage: oc-browser {status|start|stop|open} [args...]" ;;
    esac
}

# ---------------------------------------------------------------------------
# oc-nodes — List and inspect connected OpenClaw nodes.
# ---------------------------------------------------------------------------
function oc-nodes() {
    local action="${1:-status}"
    (( $# > 0 )) && shift
    case "$action" in
        status)   openclaw nodes status ;;
        list)     openclaw nodes list ;;
        describe) openclaw nodes describe "$@" ;;
        *)        echo "Usage: oc-nodes {status|list|describe} [args...]" ;;
    esac
}

# ---------------------------------------------------------------------------
# oc-sandbox — Manage OpenClaw agent sandboxes.
# ---------------------------------------------------------------------------
function oc-sandbox() {
    local action="${1:-list}"
    (( $# > 0 )) && shift
    case "$action" in
        list)     openclaw sandbox list ;;
        recreate) openclaw sandbox recreate ;;
        explain)  openclaw sandbox explain ;;
        *)        echo "Usage: oc-sandbox {list|recreate|explain}" ;;
    esac
}

# ---------------------------------------------------------------------------
# oc-env — Dump all OpenClaw and LLM related environment variables.
# ---------------------------------------------------------------------------
function oc-env() {
    __tac_header "ENVIRONMENT VARIABLES" "open"
    __tac_line "OC_ROOT" "[$OC_ROOT]" "$C_Highlight"
    __tac_line "OPENCLAW_ROOT" "[$OPENCLAW_ROOT] (deprecated → OC_ROOT)" "$C_Dim"
    __tac_line "OC_WORKSPACE" "[$OC_WORKSPACE]" "$C_Dim"
    # A pinned, non-canonical agents root is never silent: it is how a probe that meant to run in a
    # fixture ends up deleting the real tree (T-JARVIS-018, 2026-10-23). Keep this short — __tac_line
    # truncates the LABEL when label+value exceed the box, so a long value here renders as "O...".
    if [[ -n "${OC_AGENTS_SANDBOXED:-}" ]]; then
        __tac_line "OC_AGENTS" "[$OC_AGENTS] (pinned)" "$C_Warning"
        __tac_line "OC_AGENTS_CANONICAL" "[$OC_AGENTS_CANONICAL]" "$C_Dim"
    else
        __tac_line "OC_AGENTS" "[$OC_AGENTS]" "$C_Dim"
    fi
    __tac_line "OC_LOGS" "[$OC_LOGS]" "$C_Dim"
    __tac_line "OC_PORT" "[$OC_PORT]" "$C_Highlight"
    __tac_divider
    __tac_line "LLAMA_ROOT" "[$LLAMA_ROOT]" "$C_Highlight"
    __tac_line "LLAMA_MODEL_DIR" "[$LLAMA_MODEL_DIR]" "$C_Dim"
    __tac_line "LLM_PORT" "[$LLM_PORT]" "$C_Highlight"
    __tac_line "LOCAL_LLM_URL" "[$LOCAL_LLM_URL]" "$C_Dim"
    __tac_line "LLAMA_GPU_LAYERS" "[$LLAMA_GPU_LAYERS]" "$C_Dim"
    __tac_line "LLAMA_CPU_THREADS" "[$LLAMA_CPU_THREADS]" "$C_Dim"
    __tac_divider
    __tac_line "AI_STORAGE_ROOT" "[$AI_STORAGE_ROOT]" "$C_Dim"
    __tac_line "UIWidth" "[$UIWidth]" "$C_Dim"
    __tac_line "PROFILE VERSION" "[$TACTICAL_PROFILE_VERSION]" "$C_Success"
    __tac_footer
}

# ---------------------------------------------------------------------------
# oc-cache-clear — Wipe all /dev/shm telemetry caches to force a refresh.
# ---------------------------------------------------------------------------
function oc-cache-clear() {
    local dry_run=0
    case "${1:-}" in
        --dry-run|-n) dry_run=1 ;;
        *) ;;
    esac

    local count=0
    local _had_nullglob=0; shopt -q nullglob && _had_nullglob=1
    shopt -s nullglob
    for f in "$TAC_CACHE_DIR"/tac_*
    do
        if [[ -f "$f" ]]
        then
            if (( dry_run ))
            then
                count=$(( count + 1 ))
            elif rm -f "$f"
            then
                count=$(( count + 1 ))
            fi
        fi
    done
    (( _had_nullglob )) || shopt -u nullglob
    if (( dry_run ))
    then
        __tac_info "Telemetry Cache" "[$count file(s) would be cleared]" "$C_Warning"
    else
        __tac_info "Telemetry Cache" "[$count file(s) cleared]" "$C_Success"
    fi
}


# ---------------------------------------------------------------------------
# oc-trust-sync — Record current oc-llm-sync.sh hash as trusted.
# ---------------------------------------------------------------------------
function oc-trust-sync() {
    local src="$OC_WORKSPACE/oc-llm-sync.sh"
    if [[ ! -f "$src" ]]
    then
        __tac_info "oc-llm-sync.sh" "[NOT FOUND]" "$C_Error"
        return 1
    fi
    # swallow-ok: source existence was verified above; hash stderr suppressed for clean pipe
    sha256sum "$src" 2>/dev/null | cut -d' ' -f1 > "$OC_ROOT/oc-llm-sync.sha256"
    __tac_info "Trusted Hash" "[UPDATED]" "$C_Success"
}

# ---------------------------------------------------------------------------
# oc-diag — Combined diagnostic dump: OpenClaw doctor + gateway status +
#            model status + environment variables + recent log tail.
# ---------------------------------------------------------------------------
function oc-diag() {
    __tac_header "OpenClaw Diagnostic Report" "open"
    echo ""

    # Note: Probe session files from ocms are now cleaned up automatically in [3/5]
    # This section archives truly orphaned session files (deleted from sessions.json)

    printf '%s\n' "${C_Highlight}[1/5] openclaw doctor${C_Reset}"
    # Use --fix to avoid interactive prompts, capture output
    # Suppress startup optimization warnings (we set them in env.sh)
    openclaw doctor --fix 2>&1 | grep -v "NODE_COMPILE_CACHE\|OPENCLAW_NO_RESPAWN\|Suggested env" | head -n 35
    echo ""

    printf '%s\n' "${C_Highlight}[2/5] Gateway Status${C_Reset}"
    # Check both /health and /api/health endpoints
    local gw_healthy=0
    # swallow-ok: curl probe failure falls through to /api/health fallback and NOT reachable message
    if curl -sf --max-time 3 "http://127.0.0.1:${OC_PORT:-18789}/health" -o /dev/null 2>/dev/null
    then
        gw_healthy=1
    # swallow-ok: curl probe failure leaves gw_healthy=0 so NOT reachable warning is printed
    elif curl -sf --max-time 3 "http://127.0.0.1:${OC_PORT:-18789}/api/health" -o /dev/null 2>/dev/null
    then
        gw_healthy=1
    fi

    if (( gw_healthy ))
    then
        printf '%s\n' "  ${C_Success}● Gateway reachable on port ${OC_PORT:-18789}${C_Reset}"
        # Show quick health status
        local hresp
        # swallow-ok: optional health body detail check may fail cleanly when /api/health responded
        hresp=$(curl -sf --max-time 2 "http://127.0.0.1:${OC_PORT:-18789}/health" 2>/dev/null)
        if [[ -n "$hresp" ]]
        then
            local hstatus
            # swallow-ok: non-JSON health response defaults status text to unknown
            hstatus=$(jq -r '.status // .ok // "unknown"' <<< "$hresp" 2>/dev/null)
            [[ "$hstatus" == "true" ]] && hstatus="ok"
            printf '  %s\n' "${C_Info}  Status: ${hstatus^^}${C_Reset}"
        fi
    else
        printf '%s\n' "  ${C_Error}● Gateway NOT reachable on port ${OC_PORT:-18789}${C_Reset}"
        printf '  %s\n' "${C_Warning}  Start with: oc start${C_Reset}"
    fi
    echo ""

    printf '%s\n' "${C_Highlight}[3/5] Model Provider Status${C_Reset}"
    # Since v36 the provider table is a plain read of openclaw.json, so this step needs
    # neither the Gateway nor the state DB and also works during a maintenance window.
    ocms 2>&1 || __oc_note "[oc-diag] provider table unavailable — continuing to the env dump"
    echo ""

    printf '%s\n' "${C_Highlight}[4/5] Environment Variables${C_Reset}"
    oc-env 2>&1
    # Show optimization status
    echo ""
    printf '  %s\n' "${C_Highlight}Startup Optimizations:${C_Reset}"
    if [[ -n "$NODE_COMPILE_CACHE" ]]
    then
        printf '  %s\n' "${C_Success}  ● NODE_COMPILE_CACHE=$NODE_COMPILE_CACHE${C_Reset}"
    else
        printf '  %s\n' "${C_Warning}  ○ NODE_COMPILE_CACHE not set (slower CLI startup)${C_Reset}"
    fi
    if [[ "${OPENCLAW_NO_RESPAWN:-0}" == "1" ]]
    then
        printf '  %s\n' "${C_Success}  ● OPENCLAW_NO_RESPAWN=1${C_Reset}"
    else
        printf '  %s\n' "${C_Warning}  ○ OPENCLAW_NO_RESPAWN not set (extra startup overhead)${C_Reset}"
    fi
    echo ""

    printf '%s\n' "${C_Highlight}[5/5] Recent Logs (last 15 lines)${C_Reset}"
    # Check multiple log locations
    local log_found=0
    for logf in "$OC_TMP_LOG" "$OC_LOGS/openclaw.log" "$OC_ROOT/logs/openclaw.log" "/tmp/openclaw/openclaw.log"
    do
        if [[ -f "$logf" ]]
        then
            tail -n 15 "$logf"
            log_found=1
            break
        fi
    done
    if (( ! log_found ))
    then
        echo "  ${C_Info}(no log file found)${C_Reset}"
        echo "  Logs location: $OC_LOGS"
    fi
    echo ""
    __tac_footer
    __tac_info "Diagnostics" "[Complete]" "$C_Success"
}

# ---------------------------------------------------------------------------
# __oc_note — report a non-fatal read failure on stderr, never on stdout.
#
# These are diagnostics, not command output: they belong on stderr so they cannot mix
# into the formatted rows (or, for oc-doctor-local, the `{`-prefixed --json contract —
# bats' `run` merges the two, so stdout would corrupt it). <mode> gates the note to
# human mode for the caller that has machine modes (oc-doctor-local); callers without
# one omit it and always report. One helper rather than an ad-hoc redirect per site,
# which is the §18.3 house-style rule (item 10.7).
# ---------------------------------------------------------------------------
function __oc_note() {
    local _msg="$1" _mode="${2:-human}"
    if [[ "$_mode" == "human" ]]
    then
        printf '%s\n' "$_msg" >&2
    fi
}

# ---------------------------------------------------------------------------
# oc-doctor-local — Validate the full local OpenClaw + llama.cpp path.
# Usage: oc doctor-local [--json|--plain]
# ---------------------------------------------------------------------------
function oc-doctor-local() {
    local output_mode="human"
    case "${1:-}" in
        --json) output_mode="json" ;;
        --plain) output_mode="plain" ;;
        *) ;;
    esac

    local openclaw_installed=1
    local gateway_port=0
    local gateway_health="unknown"
    local llm_port=0
    local llm_health=0
    local model_sync=0
    local key_cache=0
    local oc_config=0
    local active_model=""
    local issues=0

    [[ "$__TAC_OPENCLAW_OK" == "1" ]] || openclaw_installed=0
    __test_port "$OC_PORT" && gateway_port=1
    # The PRODUCTION lane is LLM_SERVICE_PORT (llama-xe-minicpm5-1b-chat on 18081).
    # LLM_PORT (8081) is the SCRATCH port that `so` loads a duplicate on, so it is
    # closed whenever the production lane is doing the work — checking it here reported
    # a perfectly healthy local stack as two failures (measured 2026-09-30).
    __test_port "$LLM_SERVICE_PORT" && llm_port=1
    __llm_is_healthy "$LLM_SERVICE_PORT" && llm_health=1
    [[ -f "$TAC_CACHE_DIR/tac_win_api_keys" ]] && key_cache=1
    [[ -f "$OC_ROOT/openclaw.json" ]] && oc_config=1

    local active_entry=""
    # swallow-ok: registry read failure is explicitly reported via __oc_note below
    if ! active_entry=$(__llm_active_entry 2>/dev/null)
    then
        active_entry=""
        __oc_note "[oc-doctor-local] could not read the active model from the registry" "$output_mode"
    fi
    if [[ -n "$active_entry" ]]
    then
        IFS='|' read -r _ active_model _ <<< "$active_entry"
    fi

    if (( openclaw_installed ))
    then
        # `oc-health`'s exit code is a CONTRACT (scripts/oc-health-check.py::
        # EXIT_BY_SUMMARY): 0 AND 5 both carry a usable report.  Branching on `!= 0`
        # therefore threw the whole JSON away on a stall — the one state this run must
        # surface rather than blank — and reported it as "unknown".  Only a genuine
        # failure (1, or any unrecognised code) takes the failure branch; a stall is named
        # with the action it needs, and its report is still rendered below.
        local _oc_health_json="" _oc_health_rc=0
        # swallow-ok: exit code is captured into _oc_health_rc and branched explicitly below
        _oc_health_json=$(oc-health --json 2>/dev/null) || _oc_health_rc=$?
        if (( _oc_health_rc == 5 ))
        then
            __oc_note "[oc-doctor-local] gateway stalled — alert, do not restart" "$output_mode"
        elif (( _oc_health_rc != 0 ))
        then
            # An empty value still leaves gateway_health "unknown" below, but the
            # reason must not hide behind that verdict.
            _oc_health_json=""
            local _oc_note_msg="[oc-doctor-local] 'oc-health --json' failed (rc=$_oc_health_rc)"
            _oc_note_msg+=" — gateway health reported as unknown"
            __oc_note "$_oc_note_msg" "$output_mode"
        fi
        # Accept both oc-health --json shapes: the enhanced Python checker
        # emits {"checks":[{"name":...,"status":...}]}, but the built-in
        # fallback emits a flat {"health_status":...} object. Reading only
        # .checks[] forced gateway_health to "unknown" (a spurious issue) on
        # hosts without the enhanced checker.
        local api_health_status=""
        # The emitter names this check `gateway_health`; `API Health` is the OLD name and
        # no longer matches, so a live gateway fell through to "unknown" and counted as an
        # issue (measured 2026-09-30: oc-health --json reports gateway_health=ok,
        # "gateway health: live"). Accept both names.
        local _hc_jq='((.checks[]? | select(.name == "gateway_health"'
        _hc_jq+=' or .name == "API Health") | .status) // .health_status) // empty'
        # swallow-ok: JSON parse failure is surfaced explicitly via __oc_note below
        if ! api_health_status=$(jq -r "$_hc_jq" <<< "$_oc_health_json" 2>/dev/null)
        then
            api_health_status=""
            __oc_note "[oc-doctor-local] could not parse the health JSON — gateway health reads unknown" \
                "$output_mode"
        fi
        if [[ "$api_health_status" == "OK" || "$api_health_status" == "ok" ]]
        then
            gateway_health="ok"
        elif [[ "$api_health_status" == "stalled" ]]
        then
            # Carry the checker's own word through instead of flattening it to "unknown":
            # the state is known and actionable (alert, never restart), and the json/plain
            # surfaces are the machine-readable ones.  It still counts as an issue below —
            # a stall is not healthy.
            gateway_health="stalled"
        else
            gateway_health="unknown"
        fi
        local provider_json=""
        # ANY configured provider may serve the production lane: this fleet's is
        # xe-minicpm5-1b (18081), while `local-llama` — the old single-lane id, pointed at
        # the SCRATCH port — is not configured at all, so the old check could never pass
        # (measured 2026-09-30). Ask whether SOME provider points at the production port
        # rather than requiring one fixed id.
        # swallow-ok: config read failure is surfaced explicitly via __oc_note below
        if ! provider_json=$(openclaw config get models.providers 2>/dev/null)
        then
            provider_json=""
            __oc_note "[oc-doctor-local] could not read models.providers — model-sync reads not configured" \
                "$output_mode"
        fi
        if [[ -n "$provider_json" && "$provider_json" != "null" \
              && "$provider_json" == *"127.0.0.1:${LLM_SERVICE_PORT}"* ]]
        then
            model_sync=1
        fi
    else
        gateway_health="missing_cli"
    fi

    (( openclaw_installed )) || issues=$(( issues + 1 ))
    (( gateway_port )) || issues=$(( issues + 1 ))
    [[ "$gateway_health" == "ok" || "$gateway_health" == "healthy" ]] || issues=$(( issues + 1 ))
    (( llm_port )) || issues=$(( issues + 1 ))
    (( llm_health )) || issues=$(( issues + 1 ))
    (( model_sync )) || issues=$(( issues + 1 ))
    (( key_cache )) || issues=$(( issues + 1 ))
    (( oc_config )) || issues=$(( issues + 1 ))

    # EXIT CODE CONTRACT (Wayne, 2026-10-07) — the SAME three values `oc health` uses
    # (scripts/oc-health-check.py::EXIT_BY_SUMMARY), so a consumer of either command can
    # tell "alert, do not restart" from "repair or restart" about the same state:
    #   0  clean — every probe passed
    #   5  a STALLED gateway (listener bound and dark past the post-bind grace): alert, do
    #      NOT restart.  It outranks the generic tally because the state is known and the
    #      action is not a repair; without this the same gateway read 5 from `oc health`
    #      and 1 here — exactly the ambiguity the exit-code contract exists to remove.
    #   1  any other issue — a genuine failure, where repair or restart IS legitimate.
    # An inactive or unrecognised state keeps the conservative default of 1.
    #
    # TWO INDEPENDENT SURFACES, deliberately.  `issues` above is a HEALTH TALLY: a stalled
    # gateway is not healthy, so it still counts (see the `stalled` branch's own note).  THIS
    # value is an ACTION CONTRACT: what a consumer should DO.  Neither is derived from the
    # other — `issues:1` together with rc 5 means "one unhealthy probe, and the action is
    # alert", not "one issue, therefore repair".  A consumer that keyed on the tally, or on
    # `!= 0`, would restart a state that measurement shows recovers by itself.
    local doctor_rc=0
    if (( issues > 0 ))
    then
        doctor_rc=1
    fi
    if [[ "$gateway_health" == "stalled" ]]
    then
        doctor_rc=5
    fi

    if [[ "$output_mode" == "json" ]]
    then
        printf '{'
        printf '"openclaw_installed":%s,' "$([[ $openclaw_installed -eq 1 ]] && echo true || echo false)"
        printf '"gateway_port":%s,' "$([[ $gateway_port -eq 1 ]] && echo true || echo false)"
        printf '"gateway_health":"%s",' "$(__llm_json_escape "$gateway_health")"
        printf '"llm_port":%s,' "$([[ $llm_port -eq 1 ]] && echo true || echo false)"
        printf '"llm_health":%s,' "$([[ $llm_health -eq 1 ]] && echo true || echo false)"
        printf '"model_sync":%s,' "$([[ $model_sync -eq 1 ]] && echo true || echo false)"
        printf '"key_cache":%s,' "$([[ $key_cache -eq 1 ]] && echo true || echo false)"
        printf '"oc_config":%s,' "$([[ $oc_config -eq 1 ]] && echo true || echo false)"
        printf '"active_model":"%s",' "$(__llm_json_escape "$active_model")"
        printf '"issues":%s' "$issues"
        printf '}\n'
        return "$doctor_rc"
    fi

    if [[ "$output_mode" == "plain" ]]
    then
        printf '%s\n' "openclaw_installed=$openclaw_installed"
        printf '%s\n' "gateway_port=$gateway_port"
        printf '%s\n' "gateway_health=$gateway_health"
        printf '%s\n' "llm_port=$llm_port"
        printf '%s\n' "llm_health=$llm_health"
        printf '%s\n' "model_sync=$model_sync"
        printf '%s\n' "key_cache=$key_cache"
        printf '%s\n' "oc_config=$oc_config"
        printf '%s\n' "active_model=$active_model"
        printf '%s\n' "issues=$issues"
        return "$doctor_rc"
    fi

    __tac_header "LOCAL AI DOCTOR" "open"
    __tac_info "OpenClaw CLI" "[$([[ $openclaw_installed -eq 1 ]] && echo INSTALLED || echo MISSING)]" \
        "$([[ $openclaw_installed -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Error")"
    __tac_info "Gateway Port" "[$([[ $gateway_port -eq 1 ]] && echo LISTENING || echo CLOSED)]" \
        "$([[ $gateway_port -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Error")"
    local gateway_health_color="$C_Warning"
    [[ "$gateway_health" == "ok" || "$gateway_health" == "healthy" ]] && gateway_health_color="$C_Success"
    __tac_info "Gateway Health" "[${gateway_health^^}]" "$gateway_health_color"
    __tac_info "LLM Port" "[$([[ $llm_port -eq 1 ]] && echo LISTENING || echo CLOSED) :${LLM_SERVICE_PORT}]" \
        "$([[ $llm_port -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Error")"
    __tac_info "LLM Health" "[$([[ $llm_health -eq 1 ]] && echo OK || echo OFFLINE_OR_LOADING)]" \
        "$([[ $llm_health -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Warning")"
    __tac_info "Provider Sync" "[$([[ $model_sync -eq 1 ]] && echo OK || echo DRIFT)]" \
        "$([[ $model_sync -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Warning")"
    __tac_info "Key Cache" "[$([[ $key_cache -eq 1 ]] && echo PRESENT || echo MISSING)]" \
        "$([[ $key_cache -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Warning")"
    __tac_info "Config File" "[$([[ $oc_config -eq 1 ]] && echo PRESENT || echo MISSING)]" \
        "$([[ $oc_config -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Warning")"
    [[ -n "$active_model" ]] && __tac_info "Active Model" "[$active_model]" "$C_Dim"
    __tac_info "Summary" "[$issues issue(s)]" \
        "$([[ $issues -eq 0 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Warning")"
    __tac_footer
    return "$doctor_rc"
}

# ---------------------------------------------------------------------------
# oc-failover — Configure cloud model fallback for when local LLM is down.
#   Usage: oc-failover [on|off|status]
# ---------------------------------------------------------------------------
function oc-failover() {
    local action="${1:-status}"
    case "$action" in
        on)
            if [[ -z "${OPENAI_API_KEY:-}" && -z "${ANTHROPIC_API_KEY:-}" ]]
            then
                __tac_info "Failover" "[No cloud API key found — set OPENAI_API_KEY or ANTHROPIC_API_KEY]" "$C_Error"
                return 1
            fi
            # Fallback is a PER-AGENT list in this OpenClaw schema: the chain lives at
            # agents.defaults.model.fallbacks and an empty list IS "disabled". There is
            # no top-level `llm.fallback.*` (that path is unknown to the schema, so the
            # old reads returned "Unknown config path" and the old writes were no-ops).
            local fb_models
            # swallow-ok: missing fallbacks key returns empty and triggers explicit warning below
            fb_models=$(openclaw config get agents.defaults.model.fallbacks 2>/dev/null)
            if [[ -z "$fb_models" || "$fb_models" == "null" ]]
            then
                __tac_info "Failover" "[No fallback models configured — set agents.defaults.model.fallbacks first]" "$C_Warning"
                return 1
            fi
            __tac_info "Failover" "[Cloud fallback ENABLED — chain is live]" "$C_Success"
            __tac_info "Chain" "$fb_models" "$C_Dim"
            ;;
        off)
            # Disabling means EMPTYING the chain: the schema has no boolean switch.
            # swallow-ok: best-effort clearing of openclaw fallback chain array
            openclaw config set agents.defaults.model.fallbacks '[]' 2>/dev/null
            __tac_info "Failover" "[Cloud fallback DISABLED — chain cleared]" "$C_Warning"
            ;;
        status)
            # Show the actual fallback chain so the user knows what will activate
            local chain
            # swallow-ok: missing fallbacks config key reports DISABLED status below
            chain=$(openclaw config get agents.defaults.model.fallbacks 2>/dev/null)
            if [[ -n "$chain" && "$chain" != "null" && "$chain" != "[]" ]]
            then
                __tac_info "Failover" "[ENABLED]" "$C_Success"
                __tac_info "Chain" "$chain" "$C_Dim"
            else
                __tac_info "Failover" "[DISABLED]" "$C_Warning"
                __tac_info "Chain" "[No fallback models configured]" "$C_Warning"
            fi
            ;;
        *)
            printf '%s\n' "${C_Dim}Usage:${C_Reset} oc-failover [on|off|status]"
            ;;
    esac
}

# ---------------------------------------------------------------------------
# wacli — Wrapper that defaults --store to the OpenClaw store location.
#   Passes all arguments through; only appends --store if not already given.
# ---------------------------------------------------------------------------
function wacli() {
    local has_store=false
    local arg
    for arg in "$@"; do
        if [[ "$arg" == "--store" ]]; then
            has_store=true
            break
        fi
    done
    if $has_store; then
        command wacli "$@"
    else
        command wacli --store "$HOME/.openclaw/store/wacli" "$@"
    fi
}
export -f wacli

# end of file
