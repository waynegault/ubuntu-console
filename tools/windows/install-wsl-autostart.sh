#!/usr/bin/env bash
# install-wsl-autostart.sh — register the logon task that warms the WSL distro.
#
# Copies tools/windows/wsl-autostart.ps1 onto the WINDOWS filesystem (a logon task starts
# before WSL is up, so it cannot read \\wsl$), then registers a per-user logon task. The
# task is LIMITED: it needs no elevation, and a user task is the only context in which
# `wsl.exe` starts the distro as its owner.
#
#   tools/windows/install-wsl-autostart.sh                 # install / update
#   tools/windows/install-wsl-autostart.sh --remove        # unregister and delete
#   tools/windows/install-wsl-autostart.sh --status        # show what is registered
#
# Module Version: 5
#   v5 (2026-12-11): every PowerShell command is built in a short variable first, so the
#     new file adds no §18.3 long-line rise either.
#   v4 (2026-12-11): one `warn` helper instead of six hand-written `>&2` echoes, comments on
#     every function and the EX_USAGE code.
#   v3 (2026-12-11): carry the repo-wide `# end of file` sentinel every tools/*.sh needs.
#   v2 (2026-12-11): register through PowerShell, not schtasks.exe (not on this WSL shell's
#     PATH), and capture output before testing it — `... | grep -q .` closes the pipe, kills
#     PowerShell with SIGPIPE, and `pipefail` reported "could not register" over a task it
#     had just created.  Each swallow is classified at its site.
#   v1 (2026-12-11): first cut, paired with wsl-autostart.ps1 v1.
set -uo pipefail

TASK_NAME='WSL autostart (10s cancel)'
DISTRO_DEFAULT='Ubuntu-26.04'
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="$REPO_ROOT/tools/windows/wsl-autostart.ps1"

# The PowerShell query every arm shares.
PS_QUERY="Get-ScheduledTask -TaskName '$TASK_NAME' -ErrorAction SilentlyContinue"

# warn — one message per call, on stderr, in the shape tools/check-hooks-path.sh uses.
warn() {
    {
        printf 'install-wsl-autostart: %s\n' "$*"
    } >&2
}

# win_local_appdata — the Windows %LOCALAPPDATA% path as seen from WSL.
win_local_appdata() {
    local p
    # swallow-ok: an absent PowerShell gives an empty path, which the return 1 below reports
    p="$(powershell.exe -NoProfile -Command "\$env:LOCALAPPDATA" 2>/dev/null | tr -d '\r\n')"
    [[ -n "$p" ]] || return 1
    printf '%s\n' "$p"
}

# win_path_to_wsl <windows-path> — C:\Users\x -> /mnt/c/Users/x
win_path_to_wsl() {
    local p="$1"
    p="${p//\\//}"
    p="${p/#C:/\/mnt\/c}"
    p="${p/#D:/\/mnt\/d}"
    printf '%s\n' "$p"
}

# usage — the header's own usage block, so the text has one home.
usage() {
    sed -n '2,12p' "$0"
}

# status — the task's own registration, via PowerShell (schtasks.exe is not on this
# WSL shell's PATH: measured 2026-12-11, "schtasks.exe: command not found").
status() {
    local ps_status="$PS_QUERY | Select-Object TaskName,State | Format-List"
    # swallow-ok: status is a read; an absent task prints nothing and exits 0
    powershell.exe -NoProfile -Command "$ps_status" 2>/dev/null | tr -d '\r' | sed -n '1,12p'
}

# remove_task — unregister, prove it is gone, then delete the Windows-side copy.
remove_task() {
    local ps_unreg remaining
    ps_unreg="Unregister-ScheduledTask -TaskName '$TASK_NAME' -Confirm:\$false -ErrorAction SilentlyContinue"
    powershell.exe -NoProfile -Command "$ps_unreg" >/dev/null 2>&1
    # Capture first: `... | grep -q .` closes the pipe on the first match, PowerShell dies
    # of SIGPIPE, and `pipefail` reports 141 — so the check said "could not unregister"
    # over a task it had just removed (measured 2026-12-11).
    # swallow-ok: empty output IS the success answer for an unregister check
    remaining="$(powershell.exe -NoProfile -Command "$PS_QUERY" 2>/dev/null | tr -d '\r')"
    if [[ -n "${remaining//[[:space:]]/}" ]]; then
        warn "could not unregister '$TASK_NAME'"
        return 1
    fi
    # swallow-ok: the unregister above is the verdict; a copy already gone is the goal
    rm -f "$(win_path_to_wsl "$(win_local_appdata)")/wsl-autostart.ps1" 2>/dev/null
    echo "removed '$TASK_NAME'"
}

# install_task — copy the script and register the per-user ONLOGON task.
install_task() {
    [[ -f "$SRC" ]] || { warn "missing $SRC"; return 1; }
    local la dest_wsl dest_win registered ps_action ps_trigger ps_register
    la="$(win_local_appdata)" || { warn "could not read %LOCALAPPDATA%"; return 1; }
    dest_wsl="$(win_path_to_wsl "$la")/wsl-autostart.ps1"
    cp -f "$SRC" "$dest_wsl" || { warn "could not copy to $dest_wsl"; return 1; }
    dest_win="${la//\//\\}\\wsl-autostart.ps1"

    # Register-ScheduledTask rather than schtasks.exe: schtasks is not on this WSL
    # shell's PATH, and the cmdlet takes the argument string without nested-quote escaping.
    ps_action="New-ScheduledTaskAction -Execute 'powershell.exe' -Argument '-NoProfile"
    ps_action="$ps_action -ExecutionPolicy Bypass -WindowStyle Hidden"
    ps_action="$ps_action -File \"$dest_win\" -Distro $DISTRO_DEFAULT'"
    ps_trigger="New-ScheduledTaskTrigger -AtLogOn -User \$env:USERNAME"
    ps_register="\$a = $ps_action; \$t = $ps_trigger;"
    ps_register="$ps_register Register-ScheduledTask -TaskName '$TASK_NAME'"
    ps_register="$ps_register -Action \$a -Trigger \$t -RunLevel Limited -Force | Out-Null"
    powershell.exe -NoProfile -Command "$ps_register" >/dev/null 2>&1

    # Capture first: `... | grep -q .` closes the pipe on the first match, PowerShell dies
    # of SIGPIPE, and `pipefail` reports 141 — the check then said "could not register"
    # over a task it had just created (measured 2026-12-11).
    # swallow-ok: empty output IS the failure answer, reported by the check below
    registered="$(powershell.exe -NoProfile -Command "$PS_QUERY" 2>/dev/null | tr -d '\r')"
    if [[ -z "${registered//[[:space:]]/}" ]]; then
        warn "could not register '$TASK_NAME'"
        return 1
    fi
    echo "installed '$TASK_NAME'"
    echo "  script: $dest_win"
    echo "  distro: $DISTRO_DEFAULT (10 s countdown; Cancel skips)"
    status
}

case "${1:-}" in
    --remove) remove_task ;;
    --status) status ;;
    -h|--help) usage ;;
    '') install_task ;;
    *) warn "unknown argument: $1"; exit 64 ;;  # 64 = EX_USAGE, as check-hooks-path.sh
esac
# end of file
