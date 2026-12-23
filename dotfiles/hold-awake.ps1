# hold-awake.ps1 — hold system+display power requests for as long as a measurement needs the card.
#
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 2
#   v2 (2026-12-23): hold ES_DISPLAY_REQUIRED as well as ES_SYSTEM_REQUIRED.  Measured
#     2026-12-22/23 during the Nemotron autotune: the keeper held SYSTEM_REQUIRED for the
#     whole run (22:53-00:55, hold-check rc=0) and AlwaysOn-LLM was active with VIDEOIDLE /
#     STANDBYIDLE / HIBERNATEIDLE all 0 on AC, yet Kernel-Power 506 entered Modern Standby
#     (Reason: Idle Timeout) at 22:55, 23:00, 23:04, 23:17, 23:22, 23:41 and 23:59, exiting
#     on human-presence / touchpad / power button; Sleep Study names the entry Video Idle
#     Timeout and the box was on AC throughout.  `powercfg /requests` during a live hold
#     showed SYSTEM held and DISPLAY: None.  On this S0-only box the display-off transition
#     is the Modern Standby entry, and a SYSTEM request alone does not stop it; the SM clock
#     clamped to 721/3003 MHz and the row collapsed 17.45 -> 6.77 tps and was refused.
#     With the DISPLAY flag added, `powercfg /requests` shows the holder under both DISPLAY
#     and SYSTEM (measured 2026-12-23).
#   v1 (2026-12-16): first cut, replacing the synthetic F15 tap as the keeper's defence.  The
#   flags are built as [uint32] because `0x80000000` parses as a NEGATIVE Int32 in PowerShell 5.1
#   and the first attempt threw on the cast while still printing that it was holding.
#
# WHY THIS EXISTS.  The dGPU clamps to 663-942 of 3003 MHz / ~3 W while Windows sits in
# Modern Standby (S0ix), and the guest cannot lift it (the driver refuses --lock-gpu-clocks).
# Measured 2026-12-14 and 2026-12-15: an autotune row read 36.55 / 37.30 tps, then 18.43, then
# 13-14 for every later phase, at SM 669-754 MHz drawing 3-4 W with utilization.gpu 85-96% —
# and Kernel-Power 506 dated the onset to the idle timeout (22:09:36, held until 22:47:30).
#
# WHY NOT THE SYNTHETIC F15 TAP ANY MORE (measured 2026-12-15).  dotfiles/nudge.ps1 sends a
# keybd_event F15 tap to reset the host's idle timer.  From an INTERACTIVE terminal that works;
# from the contexts this box actually runs the defender in it does not — measured from an agent
# shell AND from `systemd-run --user --scope`, the idle counter went 135969 -> 136281 ms and
# 137391 -> 137703 ms, i.e. RESULT=NOT DELIVERED, because those processes are not on the
# Windows input desktop.  The keeper logged `nudge rc=0` every 30 s for 24 minutes while the
# box entered Modern Standby and stayed there.  Synthetic input needs a desktop it does not have;
# a system power request does not.
#
# WHY A REQUEST AND NOT A POWER SETTING.  powercfg /a offers S0 Low Power Idle ONLY (no S3), so
# there is no classic sleep to fall back on, and an elevated `powercfg /requests` on this box has
# already shown a USB audio stream's SYSTEM request inhibiting Modern Standby outright
# (measured 2026-12-08) — the same class of request this script holds.
#
# THE FLAGS ARE UNSIGNED AND POWERSHELL IS NOT (2026-12-16).  `0x80000000` parses as a NEGATIVE
# Int32 here, so the first version passed -2147483647 to a UInt32 parameter, threw
# MethodArgumentConversionInvalidCastArgument, and — because PowerShell continues after a method
# exception by default — still printed "holding SYSTEM_REQUIRED" and slept.  A request that was
# never taken reporting success is the exact class of defect this file exists to remove, so the
# flags are built as [uint32], the preference is Stop, and the call is inside try/catch that
# exits non-zero.
#
# CALLED BY bin/standby-keeper.sh for the lifetime of a measurement (STANDBY_KEEPER_HOLD_PS
# overrides; the default is resolved through %LOCALAPPDATA%\qwen by both install.sh and the
# keeper, so no Windows username or drive letter is baked in).
#   -Seconds N : hold for N seconds, then release (0 = hold until the process is killed).
#   -Check      : take the request, report whether the host ACCEPTED it, release, and exit.
#                 Exit 0 = held, 1 = the host refused the request.
param(
    [int]$Seconds = 0,
    [switch]$Check
)

$ErrorActionPreference = 'Stop'

Add-Type @'
using System;
using System.Runtime.InteropServices;
public class TacAwake {
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern uint SetThreadExecutionState(uint esFlags);
}
'@

# 0x80000000 does not fit an Int32 literal, so build the mask in its own unsigned type.
[uint32]$ES_CONTINUOUS = 2147483648
[uint32]$ES_SYSTEM_REQUIRED = 1
[uint32]$ES_DISPLAY_REQUIRED = 2
[uint32]$HOLD = $ES_CONTINUOUS -bor $ES_SYSTEM_REQUIRED -bor $ES_DISPLAY_REQUIRED
[uint32]$RELEASE = $ES_CONTINUOUS

# The return value is the PREVIOUS thread execution state; 0 means the call failed.
$prev = [uint32]0
try {
    $prev = [TacAwake]::SetThreadExecutionState($HOLD)
}
catch {
    Write-Output ("hold-awake: the execution-state request THREW: " + $_.Exception.Message)
    exit 1
}
if ($prev -eq 0) {
    Write-Output "hold-awake: the host REFUSED the execution-state request (returned 0)"
    exit 1
}
Write-Output ("hold-awake: holding SYSTEM_REQUIRED|DISPLAY_REQUIRED (previous state 0x{0:X})" -f $prev)

if ($Check) {
    $null = [TacAwake]::SetThreadExecutionState($RELEASE)
    Write-Output "result=held"
    exit 0
}

try {
    if ($Seconds -gt 0) {
        Start-Sleep -Seconds $Seconds
    }
    else {
        while ($true) { Start-Sleep -Seconds 5 }
    }
}
finally {
    $null = [TacAwake]::SetThreadExecutionState($RELEASE)
    Write-Output "hold-awake: released"
}
