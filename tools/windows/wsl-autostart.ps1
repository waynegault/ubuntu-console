# wsl-autostart.ps1 — start the WSL distro shortly after logon, unless a human cancels.
#
# WHY (2026-12-11): WSL does not start with Windows. After the 02:36 Windows Update
# restart the host was up at 02:38 but the guest did not boot until 10:13, when the
# first console use launched it — so nothing ran overnight. A logon task that warms the
# distro closes that gap. It is a LOGON task, not a boot task: `wsl.exe` starts a
# distro inside a user session, and a SYSTEM boot task would start it as the wrong user.
#
# The countdown is the escape hatch the owner asked for: 10 seconds, then start. Press
# Cancel and nothing starts. When there is no interactive desktop (a service context,
# or an autologon with no shell yet) the dialog is skipped and the distro is started.
#
# Module Version: 1
#   2026-12-11: first cut — 10 s cancellable countdown, explicit distro, append-only log.

[CmdletBinding()]
param(
    # Registered WSL distribution name, exactly as `wsl -l -v` prints it.
    [string]$Distro = 'Ubuntu-26.04',
    [int]$Seconds = 10,
    # Start without showing the countdown (tests and headless sessions).
    [switch]$NoPrompt,
    [string]$LogPath = (Join-Path $env:LOCALAPPDATA 'wsl-autostart.log')
)

$ErrorActionPreference = 'Stop'

function Write-Log([string]$Message) {
    try {
        $line = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $Message
        Add-Content -LiteralPath $LogPath -Value $line -Encoding utf8
    } catch {
        # A log that cannot be written must not stop the start it was describing.
    }
}

function Start-Distro {
    try {
        # `--exec /bin/true` starts the distro and returns; it does not open a shell.
        & wsl.exe -d $Distro --exec /bin/true 2>&1 | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Write-Log "started $Distro (rc=0)"
            return 0
        }
        Write-Log "wsl.exe -d $Distro failed rc=$LASTEXITCODE"
        return $LASTEXITCODE
    } catch {
        Write-Log "wsl.exe -d $Distro threw: $($_.Exception.Message)"
        return 1
    }
}

if ($NoPrompt -or -not [Environment]::UserInteractive) {
    Write-Log 'starting without a prompt (no interactive session or -NoPrompt)'
    exit (Start-Distro)
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

$form = New-Object System.Windows.Forms.Form
$form.Text = 'WSL autostart'
$form.Size = New-Object System.Drawing.Size(360, 140)
$form.StartPosition = 'CenterScreen'
$form.TopMost = $true
$form.FormBorderStyle = 'FixedDialog'
$form.MaximizeBox = $false
$form.MinimizeBox = $false

$label = New-Object System.Windows.Forms.Label
$label.AutoSize = $false
$label.Dock = 'Fill'
$label.TextAlign = 'MiddleCenter'
$label.Font = New-Object System.Drawing.Font('Segoe UI', 10)
$form.Controls.Add($label)

$cancel = New-Object System.Windows.Forms.Button
$cancel.Text = 'Cancel'
$cancel.Dock = 'Bottom'
$cancel.Height = 32
$form.Controls.Add($cancel)

$state = @{ remaining = $Seconds; cancelled = $false }

$cancel.Add_Click({
    $state.cancelled = $true
    $form.Close()
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 1000
$timer.Add_Tick({
    $state.remaining--
    if ($state.remaining -le 0) {
        $timer.Stop()
        $form.Close()
        return
    }
    $label.Text = "Starting WSL ($($state.remaining)s) - Cancel to skip"
})
$label.Text = "Starting WSL ($($state.remaining)s) - Cancel to skip"
$timer.Start()

[void]$form.ShowDialog()

if ($state.cancelled) {
    Write-Log 'cancelled by the operator; nothing started'
    exit 0
}

exit (Start-Distro)
