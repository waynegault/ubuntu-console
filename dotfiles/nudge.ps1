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
# the tap was delivered; 1 = it was not; 2 = the host saw other input under a second before the
# tap, so the reset cannot be attributed to it.  The keeper no longer calls this at all: it holds
# a SYSTEM power request (dotfiles/hold-awake.ps1), because the tap was measured not to arrive
# from a process with no Windows input desktop.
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

# AN ALREADY-RECENT INPUT IS NOT EVIDENCE OF THE TAP (measured 2026-12-16).  The verdict below is
# `after < 1000 ms`, which is equally true when the OPERATOR typed a moment earlier — running this
# plain on a busy box returned 0 without the tap being tested at all.  A verdict that cannot be
# attributed is reported as such (exit 2, this fleet's cannot-verify), never as delivered.
if ($before -lt 1000) {
    Write-Output ("nudge: cannot attribute - the host saw other input " + $before +
                  " ms ago, so a reset after the tap proves nothing")
    exit 2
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

# THE SAME VERDICT WITHOUT -Check (measured 2026-12-15).  This exited 0 unconditionally, so the
# keeper's `nudge rc=0` meant only "PowerShell ran" — and PowerShell returns 0 even for a -File
# that does not exist.  The tap is measured NOT to arrive from a process with no Windows input
# desktop (an agent shell, and `systemd-run --user --scope`: the idle counter went 135969 ->
# 136281 ms and 137391 -> 137703 ms), which is every context bin/standby-keeper.sh runs in, so
# the keeper now holds a SYSTEM power request instead (dotfiles/hold-awake.ps1).  This script
# stays for an interactive check, and says plainly whether the tap arrived.
if ($after -lt 1000) { exit 0 }
Write-Output ("nudge: NOT delivered - the idle counter did not reset (" + $after + " ms)")
exit 1
