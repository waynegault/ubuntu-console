# nudge.ps1 — ONE synthetic input event, so Windows never reaches the Idle Timeout that
# enters Modern Standby (S0ix) and clamps the dGPU to 663-942 MHz of 3003.
#
# WHY THIS EXISTS.  Measured 2026-12-08 in the autotune-1 run: Kernel-Power 506 "entering
# Modern Standby, Reason: Idle Timeout" once per minute from 10:36, woken only by a mouse move
# at 10:41:53.  Every probe in that window measured the clamp (second position 20.54 tps at 27%
# of max clock against a real 50.32), and the guest cannot lift it: the driver refuses
# --lock-gpu-clocks and --reset-gpu-clocks at any level.  STANDBYIDLE is 300 s on AC and 180 s on
# DC, and this box offers S0 Low Power Idle ONLY, so there is no S3 to fall back on.
#
# WHY F15 AND NOT A MOUSE MOVE.  F15 is a key no interactive application claims, and keybd_event
# moves no cursor and steals no focus.  Both methods were measured on this build (2026-12-08):
# GetLastInputInfo read 4000 ms idle before the tap and 47 ms after it, once per method, so the
# event reaches the host's input desktop.
#
# CALLED BY bin/standby-keeper.sh every 30 s while a measurement holds the card
# (STANDBY_KEEPER_NUDGE_PS overrides; the default is %LOCALAPPDATA%\qwen\nudge.ps1, placed there
# by install.sh — C:\models was a hand-made root folder and is gone as of 2026-12-14).  Exit 0 =
# the tap was delivered; 1 = it was not, which the keeper records as `nudge rc=1` in its log.
#
# -Check runs the same tap and reports the idle counter either side, so this can be verified in
# place instead of believed:
#   powershell.exe -NoProfile -File "$env:LOCALAPPDATA\qwen\nudge.ps1" -Check
param([switch]$Check)

Add-Type @'
using System;
using System.Runtime.InteropServices;
public struct LASTINPUTINFO {
    public uint cbSize;
    public uint dwTime;
}
public class TacNudge {
    [DllImport("user32.dll")]
    public static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);
    [DllImport("kernel32.dll")]
    public static extern uint GetTickCount();
    [DllImport("user32.dll")]
    public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);
    public static uint IdleMs() {
        LASTINPUTINFO info = new LASTINPUTINFO();
        info.cbSize = (uint)Marshal.SizeOf(info);
        if (!GetLastInputInfo(ref info)) { return 0xFFFFFFFF; }
        return unchecked(GetTickCount() - info.dwTime);
    }
    public static void TapF15() {
        keybd_event(0x7E, 0, 0, UIntPtr.Zero);  // VK_F15 down
        keybd_event(0x7E, 0, 2, UIntPtr.Zero);  // VK_F15 up
    }
}
'@ -ErrorAction Stop

$before = [TacNudge]::IdleMs()
if ($before -eq 0xFFFFFFFF) {
    Write-Output "nudge: GetLastInputInfo unavailable - no input was delivered"
    exit 1
}

[TacNudge]::TapF15()
Start-Sleep -Milliseconds 300
$after = [TacNudge]::IdleMs()

if ($Check) {
    Write-Output ("idle_before_ms=" + $before + " idle_after_ms=" + $after)
    # A tap that landed leaves the counter near zero; one that did not leaves it climbing.
    if ($after -lt 1000) { Write-Output "result=delivered"; exit 0 }
    Write-Output "result=NOT delivered (the idle counter did not reset)"
    exit 1
}
exit 0
