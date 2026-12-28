# shellcheck shell=bash
# ─── Module: 13-init ───────────────────────────────────────────────────────
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# TACTICAL_PROFILE_VERSION auto-computes from the sum of all module versions.
# Module Version: 32
#   v32 (2026-12-28): document __tac_exit_cleanup() directly above definition (§18.3 9.5).
#   v31 (2026-12-27): expand two short swallow-ok reasons on error-log appends to >=25 chars.
#   v30 (2026-12-22): classified 7 silent swallows.
#   v29 (2026-12-20): llama-cli/llama-server aliases are single-quoted over the
#   persisted _llama_alias_tree, expanding at use — the two SC2139 suppressions
#   v28 added took the shell-suppression count to 18 against the fast suite's
#   baseline of 16 (test 17 red on main and PR #30 alike).  No suppression, and
#   the baseline stays 16.
#   v27 (2026-12-07): the 127.0.0.2 check accepts the 127.0.0.0/8 supernet.  `lo`
#   carries 127.0.0.1/8 by DEFAULT, and a /8 makes every address in the block local,
#   so 127.0.0.2 is reachable at ECONNREFUSED (not EADDRNOTAVAIL) while the literal
#   string "127.0.0.2/" never appears.  Every shell warned "missing" on a healthy box
#   and pointed at a repair this box cannot run (no passwordless sudo).  Same pattern
#   as __tac_lo_has_127_0_0_2 in scripts/08-maintenance.sh (this module is excluded from
#   the library loader, so it carries its own copy rather than calling that one).
#   The pre-existing `# swallow-ok:` marker moved onto the line directly above the read.
#   v26 (2026-12-03): the 127.0.0.2 check reads `lo`, not a `loopback0` dummy.  A dummy named
#   loopback0 collides with the loopback0 WSL mirrored networking creates for itself, which
#   left the host<->WSL 127.0.0.1 forwarding without its routing rules (measured 2026-12-03:
#   Windows could not reach any WSL localhost port; the Qwen Code extension showed "Failed to
#   load workspace").  127.0.0.2/8 is a local address on `lo` and needs no extra interface.
#   v25 (2026-12-01): carries the qwen lane PATH marker a machine-local installer appended
#   (bin/install-qwen-lane-marker.sh, which is not in this repo), moved ABOVE the end marker
#   so the file still ends on "# end of file marker" — the installer had appended it after
#   that line, which the nightly hygiene case reads as the last line of every script here.
#   The block is inert where ~/.openclaw/agents/qwen/bin does not exist.
#   v24 (2026-11-05): the Windows credential bridge is called with `--async` (09d v68), so the
#   shell start sources the cached values and forks the refresh instead of waiting for pwsh.exe.
#   The blocking call is what made the FIRST shell after a boot slow — the /dev/shm cache is
#   tmpfs, so that shell always refreshed — and it cost up to 64 s when interop stopped
#   answering (measured; two shells aborted mid-start at 22:49 and 22:53 GMT with nothing in
#   the log but the bridge's own give-up line). The once-per-boot unit keeps the blocking path.
#   v22 (2026-11-04): the CUDA llama.cpp toolchain (CUDA_HOME, PATH,
#   LD_LIBRARY_PATH, llama-cli/llama-server aliases) moves here from ~/.bashrc.
#   It had been appended below the loader's interactive guard, which made
#   ~/.bashrc 1752 bytes against a canonical 1468 and mode 0664 against 0444,
#   so test_shell_loader_gates.py went red on two tests (read-only + canonical
#   form) for a shell env that was only ever reaching interactive shells.
#   v23 (2026-11-04): v22's entry quoted the canonical ~/.bashrc as 1484 bytes. It is
#   1468, measured three ways (live file, EXPECTED_BASHRC.encode(), the 1752-byte pre-fix
#   backup). 1484 would make a correct file read 16 bytes short. Comment only, no behaviour.
#   v21 (2026-11-01): init creates $LLM_STATE_DIR at profile load.
#   v19 (2026-10-24): the loopback0 check no longer reports an UNREADABLE boot
#   state as "loopback0 missing".  Measured 2026-10-24: boot 19:02:56, the unit
#   ran 19:03:43, "Startup finished in 53.181s" at 19:03:49, and the shell started
#   19:03:06 — so the manager could only have been starting, yet the banner
#   claimed "missing": the probe had returned nothing usable and the else branch
#   turned "could not ask" into a measurement.  The probe is now capped at 2 s and
#   its answer validated; an unknown is classified by PID 1 — systemd present is
#   the race, WSL's own init (no systemd) keeps the alarm — and the probe's own
#   words, rc, state and PID 1 are written to the error log.
#   v18 (2026-10-22): the loopback0 check now tells "not created yet" apart from
#   "missing".  A shell can start before systemd finishes booting — measured
#   2026-10-22: boot 22:51:58, tac-loopback0.service finished 22:52:23, and the
#   interactive shells started 22:52:10 / 22:52:12 — so the old wording raised
#   an alarm during a race that resolves itself within seconds.
#   v17 (2026-10-11): the OpenClaw completion is now LAZY — a tiny
#   __tac_oc_completion_stub is registered for `openclaw` and sources the real
#   ~229 KB file on the first TAB, so its parse cost moves off every interactive
#   shell start.  Also removed a redundant failure-swallow on the .venv
#   activation (the redirect already silenced it) and made a real activation
#   failure visible.
#   v16 (2026-10-11): openclaw completions load ONCE.  This module sourced the
#   repo-versioned scripts/completions/openclaw.bash while ~/.bashrc sourced the
#   CLI-generated ~/.openclaw/completions/openclaw.bash — two builds of the same
#   single `_openclaw_completion` function (~380 KB of bash) parsed per interactive
#   shell, the second silently replacing the first.  The CLI-generated copy wins
#   (newer, larger, matches the installed CLI, and already the live definition);
#   the repo copy is the fallback; ~/.bashrc's duplicate line is removed.
# ==============================================================================
# 13. INITIALIZATION
# ==============================================================================
# @modular-section: init
# @depends: constants, design-tokens, openclaw
# @exports: (none — runs startup side-effects only)

# Create required directories
# Only create OpenClaw directories if openclaw CLI is installed AND functional
if [[ "$__TAC_OPENCLAW_OK" == "1" ]]; then
    mkdir -p "$OC_ROOT" "$OC_LOGS" "$OC_BACKUPS"
fi
# Always create the LLM tool-state directory (independent of OpenClaw).
# LLM_STATE_DIR is the profile-aware tool-state home (01-constants), not a literal
# ~/.llm — a box whose store moved to ~/models keeps its state in ~/models/.llm.
mkdir -p "$LLM_STATE_DIR"

# Check for required dependencies
if ! command -v jq >/dev/null 2>&1
then
    printf '%s\n' "${C_Warning}[Tactical Profile]${C_Reset} Missing: jq (required). Run: sudo apt install -y jq"
fi

# Initialize UI (guard prevents screen-clear on re-source)
# NOTE: Banner display is deferred to tactical-console.bashrc after version
# calculation to ensure the correct TACTICAL_PROFILE_VERSION is shown.
if [[ -z "${__TAC_INITIALIZED:-}" ]]
then
    __TAC_DISPLAY_BANNER=1
    __TAC_INITIALIZED=1
fi

# Load completions safely (only once — guarded with -f check).
# $BASH_COMPLETION_SCRIPT is system/user state, not a file in this repo.
# shellcheck source=/dev/null
[[ -f "$BASH_COMPLETION_SCRIPT" ]] && . "$BASH_COMPLETION_SCRIPT"
# OpenClaw completions — LAZY (2026-10-11).  The real definition is ~229 KB of bash
# (the CLI-generated ~/.openclaw/completions/openclaw.bash), and v16 removed the
# DUPLICATE of it — but that copy was still PARSED in every interactive shell for a
# completion set most shells never touch.  Define a tiny stand-in and register it for
# `openclaw`; the first TAB sources the real file (which defines the real
# `_openclaw_completion` AND re-registers `complete -F _openclaw_completion openclaw`,
# overwriting this registration) and then delegates to it.  So the parse cost moves
# from every shell start to the first completion use, and the completion behaviour is
# unchanged.  The stub has a UNIQUE name, so a failed source can never recurse — a
# shell with no completion file simply leaves TAB inert.
#
# Precedence is the same as v16: TAC_OC_COMPLETION_FILE, the CLI-generated copy, then
# the repo-versioned fallback (regenerated by tools/sync-openclaw-completion.sh).
__tac_oc_completion_stub() {
    local _oc_comp
    for _oc_comp in "${TAC_OC_COMPLETION_FILE:-}" \
                    "$HOME/.openclaw/completions/openclaw.bash" \
                    "$TACTICAL_REPO_ROOT/scripts/completions/openclaw.bash"
    do
        [[ -n "$_oc_comp" && -r "$_oc_comp" ]] || continue
        # shellcheck source=/dev/null
        source "$_oc_comp"
        break
    done
    # After the source the real function exists (and `complete` now points at it, so
    # this stub is not called again); delegate the TAB that triggered the load.  If no
    # file was readable, do nothing rather than error.
    if [[ "$(type -t _openclaw_completion)" == "function" ]]
    then
        _openclaw_completion "$@"
    fi
}
complete -F __tac_oc_completion_stub openclaw

# Grok CLI — PATH + completions (moved here from ~/.bashrc to keep the
# loader thin; guarded the same way the installer generated it).
if [[ -d "$HOME/.grok/bin" && ":$PATH:" != *":$HOME/.grok/bin:"* ]]
then
    export PATH="$HOME/.grok/bin:$PATH"
fi
[[ -r "$HOME/.grok/completions/bash/grok.bash" ]] && source "$HOME/.grok/completions/bash/grok.bash"

# CUDA llama.cpp toolchain — moved here from ~/.bashrc to keep the loader thin
# (the loader is asserted byte-exact AND read-only by test_shell_loader_gates.py,
# so an export block appended to it is a red gate, not a local tweak). Guarded
# like the Grok block: only export when the tree exists, and never prepend a
# PATH or LD_LIBRARY_PATH entry that is already there.
if [[ -d /usr/local/cuda-13.4 ]]
then
    export CUDA_HOME=/usr/local/cuda-13.4
    [[ ":$PATH:" == *":$CUDA_HOME/bin:"* ]] || export PATH="$CUDA_HOME/bin:$PATH"
    [[ ":$LD_LIBRARY_PATH:" == *":$CUDA_HOME/lib64:"* ]] \
        || export LD_LIBRARY_PATH="$CUDA_HOME/lib64:$LD_LIBRARY_PATH"
fi
# Tree name is a host fact (ASUS build-cuda/, Dell build/): alias whichever
# tree this box actually has, preferring the profile's LLAMA_BUILD_DIR.
_llama_alias_tree="${LLAMA_BUILD_DIR:-}"
[[ -x "$_llama_alias_tree/bin/llama-cli" ]] || _llama_alias_tree="$HOME/llama.cpp/build-cuda"
[[ -x "$_llama_alias_tree/bin/llama-cli" ]] || _llama_alias_tree="$HOME/llama.cpp/build"
if [[ -x "$_llama_alias_tree/bin/llama-cli" ]]
then
    # Single-quoted on purpose: the alias bodies expand $_llama_alias_tree when
    # USED, so the variable persists (re-sourcing this module re-resolves it)
    # and no SC2139 suppression is needed — v28's two took the shell-suppression
    # count past the fast suite's baseline of 16.
    alias llama-cli='$_llama_alias_tree/bin/llama-cli'
    alias llama-server='$_llama_alias_tree/bin/llama-server'
fi

# Homebrew Node@24 — specific Node version (before general Homebrew PATH)
if [[ -d "/home/linuxbrew/.linuxbrew/opt/node@24/bin" ]] \
    && [[ ":$PATH:" != *":/home/linuxbrew/.linuxbrew/opt/node@24/bin:"* ]]
then
    export PATH="/home/linuxbrew/.linuxbrew/opt/node@24/bin:$PATH"
fi

# direnv — auto-load .envrc on directory change (silent: no loading/export messages)
export DIRENV_LOG_FORMAT=""
if command -v direnv >/dev/null 2>&1
then
    eval "$(direnv hook bash)"
    # Belt and suspenders: wrap _direnv_hook to suppress all stderr.
    # DIRENV_LOG_FORMAT="" should work but some direnv versions still leak
    # "direnv: loading …" / "direnv: export …" to stderr.
    if declare -f _direnv_hook >/dev/null 2>&1; then
        eval "_tac_orig_direnv_hook$(declare -f _direnv_hook | sed '1s/^_direnv_hook//')"
        # swallow-ok: the wrapper exists to suppress direnv's stderr chatter (see comment above); the hook's own failure is not actionable here
        _direnv_hook() { _tac_orig_direnv_hook "$@" 2>/dev/null; }
    fi
fi

# 127.0.0.2 for OpenClaw node-to-node traffic — CHECKED here, REPAIRED on demand.
# The address lives on `lo`.  Never create an interface named loopback0: WSL mirrored
# networking owns that name, and a dummy of the same name breaks host<->WSL localhost.
#
# This runs at source time in every interactive shell, so it no longer REPAIRS:
# privileged work does not belong in the startup path (item 2.3.1 of
# docs/inspection.md, re-derived 2026-09-18 — five `sudo` calls used to live here,
# guarded by `sudo -n` so they could never prompt, but still privileged commands in
# a path that every shell executes).  The repair is __tac_fix_loopback below; here
# we only read state and say what is missing.
# Uses 'command ip' to call /usr/bin/ip directly, avoiding any function shadow.
# Accept 127.0.0.2 itself at any mask, OR a 127.0.0.0/8 assignment anywhere
# (127.0.0.1/8 is the default on lo and makes the whole block local — see
# __tac_lo_has_127_0_0_2 in scripts/08-maintenance.sh for the measurement).
# swallow-ok: an unreadable `ip` is the "address absent" branch, which reports below
if ! command ip addr show lo 2>/dev/null \
    | grep -Eq 'inet 127\.0\.0\.(0|1|2)/8( |$)|inet 127\.0\.0\.2/[0-9]+( |$)'
then
    # A shell can start BEFORE systemd finishes booting, and this box's
    # tac-loopback0.service only runs once sysinit has been reached — measured
    # 2026-10-22: boot 22:51:58, the unit finished 22:52:23, and a shell started
    # at 22:52:10.  In that window the interface is not MISSING, it is not created
    # YET, and saying which is the difference between a fault and a race that
    # clears itself (WSL interop can spawn a shell ahead of sysinit, so unit
    # ordering cannot close the window).
    # `show -p SystemState` prints the same state `is-system-running` does but
    # exits 0, so a non-zero status never reaches errexit (which bats enables).
    #
    # The probe is BOUNDED and its answer VALIDATED, and "no answer" is never
    # reported as a measurement.  Measured 2026-10-24: boot 19:02:56, the unit ran
    # 19:03:43, systemd logged "Startup finished in 53.181s" at 19:03:49, and the
    # shell started 19:03:06 — so the manager could only be starting/initializing,
    # i.e. the info line, yet the banner claimed "loopback0 missing".  The only
    # branch that prints that claim is an unreadable state, so the probe had
    # returned nothing usable: turning "could not ask" into "it is not there" is a
    # claim this check never measured.  A manager busy with sysinit can leave the
    # call unanswered, so it is capped, and any answer that is not a known systemd
    # state is carried as unknown — the probe's own words are kept for the log.
    _tac_system_state=""
    _tac_system_probe=""
    _tac_system_rc=0
    _tac_system_probe="$(timeout 2 systemctl show -p SystemState --value 2>&1)" \
        || _tac_system_rc=$?
    case "$_tac_system_probe" in
        initializing|starting|running|degraded|maintenance|stopping)
            _tac_system_state="$_tac_system_probe" ;;
        # Anything else (an error message, a timeout, a state systemd stops
        # printing) is carried as unknown, never coerced into a known state.
        *) ;; esac
    # An unknown is classified by PID 1 — the one boot fact readable without the
    # bus.  systemd as PID 1 means the enabled unit still owes us the interface,
    # so this is the race; WSL's own init (the truncated-/etc/wsl.conf boot) means
    # nothing will ever run that unit, so that keeps the alarm.
    # swallow-ok: ps's own "no such process" stderr; an unreadable PID 1 keeps the alarm
    _tac_pid1="$(command ps -p 1 -o comm= 2>/dev/null)"
    if [[ "$_tac_system_state" == starting || "$_tac_system_state" == initializing ]]
    then
        printf '%s\n' "${C_Info}[Tactical Profile]${C_Reset}" \
            "127.0.0.2 not configured yet — systemd is still booting; it should appear within a few seconds"
    elif [[ -z "$_tac_system_state" && "$_tac_pid1" == systemd ]]
    then
        printf '%s\n' "${C_Info}[Tactical Profile]${C_Reset}" \
            "127.0.0.2 not configured yet — systemd has not answered yet; run 'up' if it does not appear"
    else
        printf '%s\n' "${C_Warning}[Tactical Profile]${C_Reset}" \
            "127.0.0.2 missing — OpenClaw node-to-node traffic may fail; run 'up' or 'tac-exec __tac_fix_loopback' to add it"
    fi
    # Keep the probe's own words: the 2026-10-24 occurrence could not be explained
    # afterwards because stderr was discarded and no rc/state/PID 1 was recorded.
    # No `2>/dev/null` here: the write is guarded instead, so it cannot fail for a
    # missing log directory and nothing is being silenced.
    if [[ -d "${OC_LOGS:-}" ]]
    then
        printf '%s [LOOPBACK] absent state=%s rc=%s pid1=%s probe=%s\n' \
            "$(date +"%Y-%m-%d %H:%M:%S")" "${_tac_system_state:-unreadable}" \
            "$_tac_system_rc" "${_tac_pid1:-unknown}" "${_tac_system_probe:-empty}" \
            >>"${ErrorLogPath:-/dev/null}"
    fi
    unset _tac_system_state _tac_system_probe _tac_system_rc _tac_pid1
fi
# The repair itself (__tac_fix_loopback) lives in scripts/08-maintenance.sh: this
# module is excluded from the library loader, so a definition here would be
# unreachable from `tac-exec`, and privileged work belongs on the maintenance path.
if [[ -f "$OC_WORKSPACE/oc-llm-sync.sh" ]]
then
    # swallow-ok: an unreadable sync script yields empty hash, which the ${_sync_hash:-unknown} fallback and the mismatch check below handle
    _sync_hash=$(sha256sum "$OC_WORKSPACE/oc-llm-sync.sh" 2>/dev/null | cut -d' ' -f1)
    echo "$(date +"%Y-%m-%d %H:%M:%S") [SOURCE] oc-llm-sync.sh" \
        "SHA256=${_sync_hash:-unknown}" >> "$ErrorLogPath" 2>/dev/null # swallow-ok: error log append is best-effort
    if [[ -f "$OC_ROOT/oc-llm-sync.sha256" ]]
    then
        _trusted_hash=$(< "$OC_ROOT/oc-llm-sync.sha256")
        if [[ "$_sync_hash" != "$_trusted_hash" ]]
        then
            printf '%s\n' \
                "${C_Warning}[Tactical Profile]${C_Reset}" \
                    "oc-llm-sync.sh hash mismatch — skipped (run 'oc-trust-sync' if update is expected)"
        else
            # stderr suppressed because oc-llm-sync.sh may emit harmless
            # warnings (e.g., unbound variables from older versions), but a
            # failed source is logged and surfaced — the SHA256 entry above
            # records no outcome on its own.
            _sync_src_rc=0
            # swallow-ok: the script's own warnings are noise (see comment above), and a real failure is caught by _sync_src_rc and reported below
            source "$OC_WORKSPACE/oc-llm-sync.sh" 2>/dev/null || _sync_src_rc=$?
            if (( _sync_src_rc != 0 ))
            then
                printf '%s\n' \
                    "${C_Warning}[Tactical Profile]${C_Reset}" \
                    "oc-llm-sync.sh failed to load (rc=$_sync_src_rc) — continuing"
                echo "$(date +"%Y-%m-%d %H:%M:%S") [SOURCE-FAILED] oc-llm-sync.sh rc=$_sync_src_rc" \
                    >> "$ErrorLogPath" 2>/dev/null # swallow-ok: error log append is best-effort
            fi
        fi
    else
        # No trusted hash — refuse to source. Run 'oc-trust-sync' first.
        printf '%s\n' \
            "${C_Warning}[Tactical Profile]${C_Reset}" \
            "oc-llm-sync.sh has no trusted hash — skipped (run 'oc-trust-sync' to establish trust)"
    fi
    # Always clean up hash variables regardless of code path
    unset _sync_hash _trusted_hash _sync_src_rc
fi

# Bridge Windows User API keys into WSL so OpenClaw fallback providers work.
# Cached in /dev/shm for 1 hour; run 'oc-refresh-keys' to force refresh.
# --async (09d v68): the shell start sources the cached values and forks the refresh, so it
# never waits on pwsh.exe. Blocking here cost up to 64 s on the FIRST shell after a boot
# (the cache is tmpfs, so that shell always refreshes) whenever interop did not answer.
# Call the bridge function only if it's defined to avoid noisy errors during
# partial or failed module loads (e.g., during reload).
if type __bridge_windows_api_keys >/dev/null 2>&1; then
    __bridge_windows_api_keys --async
fi

# Fallback: source the gateway's systemd environment file (on-disk, survives
# reboots) so API keys are available even if the bridge hasn't populated the
# cache yet.
if [[ -f "$HOME/.openclaw/gateway.systemd.env" ]]; then
    # swallow-ok: the env file is a best-effort key fallback — a malformed one must not fail shell startup
    set -a; source "$HOME/.openclaw/gateway.systemd.env" 2>/dev/null; set +a
fi

# Auto-activate .venv in the current directory (if present).  The cd()
# override handles activation on directory change, but the initial shell
# open lands in PWD without an implicit cd call.  Source silently so no
# "source .venv/bin/activate" echoes to the terminal — but if the source itself
# FAILS (a corrupt venv), say so rather than swallow it.
if [[ -f ".venv/bin/activate" && -z "${VIRTUAL_ENV:-}" ]]
then
    # shellcheck source=/dev/null
    if ! source .venv/bin/activate >/dev/null 2>&1
    then
        __tac_info ".venv" "could not activate $PWD/.venv (source returned non-zero)" "$C_Warning"
    fi
fi

# Load Hugging Face token from secure file if not already set by bridge
if [[ -z "${HF_TOKEN:-}" && -f "$HOME/.config/huggingface/token" ]]
then
    HF_TOKEN=$(< "$HOME/.config/huggingface/token")
    export HF_TOKEN
fi

# Clean up background telemetry subshells on shell exit.
# Chains with any pre-existing EXIT trap to avoid silently overwriting it.
#
# The dashboard calls the getters through `_telemetry` (07-telemetry.sh), which
# runs them in THIS shell specifically so the `$!` of each background cache
# refresh reaches __TAC_BG_PIDS (a plain `$(...)` would swallow it). The refresh
# jobs are short-lived (1-5s), so by exit the array usually holds PIDs that have
# already finished — harmless, since kill on a dead PID is a no-op. PIDs are
# validated as numeric before signalling (matching env.sh's trap).
__TAC_BG_PIDS=()
# Terminate tracked background helper PIDs on shell exit.
__tac_exit_cleanup() {
    local pid
    for pid in "${__TAC_BG_PIDS[@]:-}"
    do
        [[ "$pid" =~ ^[0-9]+$ ]] || continue
        # swallow-ok: the tracked pid may have exited before the EXIT trap ran; kill on a dead pid is a no-op
        kill "$pid" 2>/dev/null
    done
}
_tac_prev_exit_trap=$(trap -p EXIT | sed "s/trap -- '//;s/' EXIT//")
trap '__tac_exit_cleanup; '"${_tac_prev_exit_trap:-}" EXIT
unset _tac_prev_exit_trap


# end of file

# >>> qwen lane marker (bin/install-qwen-lane-marker.sh) >>>
# Written by a machine-local installer.  Kept ABOVE the end marker: this file, like every
# script here, must end on "# end of file marker" (the nightly hygiene case reads the last
# line), and the installer appended the block after that line.
if [[ -d "/home/wayne/.openclaw/agents/qwen/bin" && ":$PATH:" != *":/home/wayne/.openclaw/agents/qwen/bin:"* ]]; then
  export PATH="/home/wayne/.openclaw/agents/qwen/bin:$PATH"
fi
# <<< qwen lane marker <<<

# end of file

# end of file marker
