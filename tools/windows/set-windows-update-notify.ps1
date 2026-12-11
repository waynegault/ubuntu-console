# set-windows-update-notify.ps1 — make Windows Update notify, never install/restart on its own.
#
# WHY (2026-12-11): MoUsoCoreWorker.exe restarted this box at 02:36:51 for a planned
# service-pack update, with no human present. The host came back at 02:38 but WSL did not,
# so nothing ran between then and 10:13. Active hours alone do not cover an overnight bench;
# this policy removes the automatic install and the automatic restart.
#
# What it sets (HKLM, so it needs elevation):
#   AUOptions                       = 2  notify before download and before install
#   NoAutoRebootWithLoggedOnUsers   = 1  never restart under a logged-on user
#   NoAutoUpdate                    = 0  updates are still OFFERED (not disabled)
#
# Undo: set AUOptions back to 4 (auto download and schedule), or delete the AU key.
#
# Module Version: 1
#   2026-12-11: first cut, paired with the WSL autostart task.

$ErrorActionPreference = 'Stop'
$key = 'HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU'

if (-not (Test-Path $key)) {
    New-Item -Path $key -Force | Out-Null
}

New-ItemProperty -Path $key -Name AUOptions -Value 2 -PropertyType DWord -Force | Out-Null
New-ItemProperty -Path $key -Name NoAutoRebootWithLoggedOnUsers -Value 1 -PropertyType DWord -Force | Out-Null
New-ItemProperty -Path $key -Name NoAutoUpdate -Value 0 -PropertyType DWord -Force | Out-Null

$now = Get-ItemProperty -Path $key
Write-Host ('AUOptions={0} NoAutoRebootWithLoggedOnUsers={1} NoAutoUpdate={2}' -f `
    $now.AUOptions, $now.NoAutoRebootWithLoggedOnUsers, $now.NoAutoUpdate)
