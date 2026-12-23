#!/usr/bin/env bash
# qwen-session-nudge.sh - make the Qwen panel attach after a restart's relaunch.
#
# WHY STEP 4 IS NOT ENOUGH. Measured 2026-12-11 in this repo, on the 22:45 fire with the fresh
# instance working: the wrapper closed the client (`client closed after 0 check(s)`), restarted
# the VM, and opened ONE new window at 22:46:46 on the console folder - and no Qwen daemon
# appeared until 23:18:34, when Wayne opened the panel by hand. The workspace's saved layout
# was already right (`workbench.sidebar.activeviewletid = workbench.view.extension.qwen-code-sidebar`)
# and the conversation to resume was already persisted
# (`qwenCode.webShellSessionId:<ws>` = c41c633f), so neither was missing: the FIRST view resolve
# attaches over ACP and never spawns the `serve` daemon (the same shape measured on 2026-12-08 -
# a first view renders nothing, a second connect spawns the daemon and paints ~3 s later).
#
# So after the relaunch the wrapper calls this: wait a bounded time for a daemon, and if none
# appears, ask the palette for the chat view - which is that second connect. It never gates the
# restart: it always exits 0 and only reports.
#
# Exit: always 0. A nudge that cannot run is a WARN in the wrapper's log, never a failed fire.
#
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 2
#   v2 (2026-12-22): set -euo pipefail.  The set -e audit found every fallible path
#     already guarded (|| / if / &&) and the always-exit-0 contract intact.
# Module Version: 1
#   v1 (2026-12-11): first header.  b855a537 landed this script without an AI INSTRUCTION,
#     a Module Version, or the trailing `# end of file` sentinel, so the Module Integrity
#     job and three fast-test cases went red on every tip carrying it (measured run
#     48904199543).  Content is otherwise unchanged.
set -euo pipefail

WORKSPACE="${1:-/home/wayne/github-wsl/ubuntu-console}"
WAIT_SECONDS="${QWEN_NUDGE_WAIT_S:-60}"
PALETTE='Qwen Code: Focus Chat View'
PALETTE_FALLBACK='Qwen Code: Open'
POWERSHELL=/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe

# _say — one timestamped line, in the same shape the wrapper's log uses.
_say() { printf '[%s] qwen-session-nudge: %s\n' "$(date '+%F %T %Z')" "$*"; }

# _daemon_up - is a qwen serve daemon running for this workspace?
# Matches the extension's own spawn: cli.js serve ... --workspace <ws>. Any qwen serve counts,
# because the question is "will the panel find a daemon", not "which one".
_daemon_up() {
    pgrep -f 'qwen.*serve.*--workspace' >/dev/null 2>&1 && return 0
    pgrep -f 'qwen.*serve' >/dev/null 2>&1
}

# _palette <title> - send a command-palette command to the running VS Code window.
# The script is written on the distro side and run by path, so nothing has to survive bash ->
# PowerShell quoting. ASCII only: a non-ASCII byte in a Windows script is read as garbage.
_palette() {
    local title="$1" ps1
    ps1="$(mktemp /tmp/qwen-nudge-XXXXXX.ps1)" || { _say "WARN: mktemp failed"; return 1; }
    cat >"$ps1" <<'PS1'
param([string]$Command)
$ErrorActionPreference = 'Stop'
# Select on the WINDOW HANDLE, not MainWindowTitle: measured 2026-12-11 23:20, the console
# window was alive (pid 25008, handle 6556410) while its MainWindowTitle read EMPTY, so a
# title-based filter found nothing and the nudge reported "no VS Code window to drive".
$p = Get-Process -Name Code -ErrorAction SilentlyContinue |
     Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
if (-not $p) {
    $p = Get-Process -Name Code -ErrorAction SilentlyContinue |
         Where-Object { $_.MainWindowTitle } | Select-Object -First 1
}
if (-not $p) { Write-Output 'no VS Code window to drive'; exit 1 }
$w = New-Object -ComObject wscript.shell
$null = $w.AppActivate($p.Id)
Start-Sleep -Milliseconds 800
$w.SendKeys('^+p')
Start-Sleep -Milliseconds 800
$w.SendKeys($Command)
Start-Sleep -Milliseconds 900
$w.SendKeys('{ENTER}')
Start-Sleep -Milliseconds 1200
Write-Output ("sent '{0}' to pid {1} handle {2}" -f $Command, $p.Id, $p.MainWindowHandle)
PS1
    local rc=0
    timeout 60 "$POWERSHELL" -NoProfile -ExecutionPolicy Bypass -File "$(wslpath -w "$ps1")" \
        -Command "$title" 2>&1 | sed 's/^/    /'
    rc=${PIPESTATUS[0]}
    rm -f "$ps1"
    return "$rc"
}

# wait_for_daemon <seconds> — poll for a daemon in 5 s steps; false if the bound passes.
wait_for_daemon() {
    local seconds="$1" waited=0
    while (( waited < seconds )); do
        _daemon_up && { _say "daemon up after ${waited}s"; return 0; }
        sleep 5; waited=$((waited + 5))
    done
    return 1
}

# _ext_host_ready — has the relaunched window's WSL extension host answered yet?
# A palette command sent before it answers is silently dropped. Measured 2026-12-11 23:27:22:
# the window had opened ONE SECOND earlier, both palette commands were "sent" to a live window
# handle, and neither reached the editor - no daemon appeared until the panel was opened by hand
# 17 minutes later. So the nudge waits for the host before it starts asking.
_ext_host_ready() {
    pgrep -f 'vscode-server.*(server-main|extensionHost|remoteExtensionHost|bootstrap-fork)' \
        >/dev/null 2>&1
}

HOST_WAIT_S="${QWEN_NUDGE_HOST_WAIT_S:-90}"
ATTEMPTS="${QWEN_NUDGE_ATTEMPTS:-5}"
PER_TRY_WAIT="${QWEN_NUDGE_PER_TRY_S:-20}"

_say "waiting up to ${WAIT_SECONDS}s for a daemon in $WORKSPACE (the view may spawn one alone)"
if wait_for_daemon "$WAIT_SECONDS"; then
    exit 0
fi

_say "no daemon yet — waiting up to ${HOST_WAIT_S}s for the extension host to answer"
host_waited=0
while (( host_waited < HOST_WAIT_S )) && ! _ext_host_ready; do
    sleep 5; host_waited=$((host_waited + 5))
done
if _ext_host_ready; then
    _say "extension host is up after ${host_waited}s"
else
    _say "WARN: the extension host has not appeared after ${host_waited}s — nudging anyway"
fi

attempt=1
while (( attempt <= ATTEMPTS )); do
    title="$PALETTE"
    (( attempt > 1 )) && title="$PALETTE_FALLBACK"
    _say "nudge attempt ${attempt}/${ATTEMPTS}: asking for '$title'"
    _palette "$title" || _say "WARN: the palette call returned non-zero"
    if wait_for_daemon "$PER_TRY_WAIT"; then
        _say "daemon started on attempt ${attempt} — the panel is attaching"
        exit 0
    fi
    attempt=$((attempt + 1))
done

_say "WARN: no qwen daemon after ${ATTEMPTS} attempts; the panel needs a hand open"
exit 0

# end of file
