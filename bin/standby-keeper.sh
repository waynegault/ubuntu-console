#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# standby-keeper.sh — keep this box OUT of Windows Modern Standby (S0ix) while a run is in progress.
# Module Version: 4
#   v4 (2026-12-14): the nudge script's default path is no longer C:\models\nudge.ps1.  Wayne
#     asked what produced that file and said he does not want C:\models to exist: it was a
#     hand-made root directory holding this one artifact.  The default is now resolved through
#     the host as %LOCALAPPDATA%\qwen\nudge.ps1 (install.sh provisions it), so no Windows
#     username or drive letter is baked into this script; STANDBY_KEEPER_NUDGE_PS still
#     overrides it.  Behaviour is otherwise unchanged — one synthetic F15 tap per interval.
#   v3 (2026-12-08): records the measured present state of the thing this defends against.
#     powercfg now reads STANDBYIDLE 300 s on AC / 180 s on DC (the v1 header's "BOTH 0" is
#     stale) and this box offers S0 Low Power Idle only.  Measured in the autotune-1 run of
#     2026-12-08: Modern Standby entered once per minute from 10:36 and clamped the dGPU to
#     27% of max clock for the whole second position, which is what the autotune now refuses
#     as card_clamped (autotune-model v187).  No behaviour change here; the owed fix is the
#     install (enable standby-awake.timer, provision C:\models\nudge.ps1), which this script
#     cannot do to itself.
#   v2 (2026-11-22): one sample row now carries the three fields a thermal-soak plateau is judged
#     from — temperature.gpu, clocks.max.sm and the throttle-reason bitmask — so clocks.log can
#     explain a damped row (663 vs 2411 MHz) instead of only showing it.  Columns are APPENDED after
#     the original clocks.sm,power.draw,utilization.gpu,pstate prefix, which stays in place for any
#     ad-hoc reader of the first four fields.  The sample moved into __keeper_sample so a test can
#     drive ONE row; the loop itself cannot be run to completion.
#   v1 (2026-11-04). INSTALLED and LIVE; reached through this repo's bin/ symlink.
#
# WHY THIS EXISTS. S0ix clamps the dGPU to 663-942 MHz / ~4 W with no error anywhere. Measured
# 2026-11-04: identical binary, model and flags gave 3.3x at c=1 and 2.3x at c=16 depending only on
# the clock state (rows A3 vs A3R, same par16/ctx32768/b4096/ub1024 config). Two wrong explanations
# were written before the clocks were read, because a damped row looks exactly like a bad config.
#   A3  (standby) single 10.85  c=4 25.10  c=16 39.91
#   A3R (awake)   single 39.27  c=4 62.75  c=16 90.02
#
# WHY INJECTED INPUT AND NOT A POWER SETTING. When this was written, VIDEOIDLE and STANDBYIDLE were
# BOTH 0 on this machine (verified with powercfg /query SCHEME_CURRENT) and the box still entered
# Modern Standby 3m47s later with Reason: Idle Timeout. The display timer is not the governing timer,
# so the only intervention with a measurement behind it is a synthetic input event. The keeper also
# samples pstate / SM clock / power / utilisation every 30 s, so no benchmark row can be quoted
# without knowing the card was awake.
#
# THE TIMEOUTS ARE NO LONGER 0 (measured 2026-12-08).  powercfg now reads STANDBYIDLE at 0x12c
# (300 s) on AC and 0xb4 (180 s) on DC, and `powercfg /a` reports this box offers S0 Low Power Idle
# ONLY — S1/S2/S3 are unavailable, so there is no classic sleep to fall back on.  That is exactly the
# 10:36 onset of the autotune-1 clamp: Kernel-Power 506 "entering Modern Standby, Reason: Idle
# Timeout" once per minute, woken only by a mouse move at 10:41:53.  Two links were missing and both
# are still owed: this unit had never run (standby-awake.timer was linked but never enabled) and
# C:\models\nudge.ps1 does not exist, so even an armed keeper logs `nudge rc=1` and nothing wakes the
# box.  A comment cannot fix either; the install has to.
#
# LIFECYCLE (Wayne, 2026-11-04: "standby-keeper.service should only operate during runs"). This unit
# has NO [Install] section and is deliberately STATIC: `systemctl --user enable` fails, so it cannot
# silently go back to waking the box 24/7. standby-awake.timer starts it when a run is in progress
# and stops it when none is; see bin/standby-awake.sh for the signals.
set -u
export PATH="${PATH:-/usr/local/bin:/usr/bin:/bin}:/home/wayne/.local/bin:/usr/lib/wsl/lib"
LOG=${STANDBY_KEEPER_LOG:-/home/wayne/logs/campaign/clocks.log}
NUDGE=${STANDBY_KEEPER_NUDGE_LOG:-/home/wayne/logs/campaign/nudge.log}
PS=${STANDBY_KEEPER_POWERSHELL:-/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe}
# %LOCALAPPDATA%\qwen\nudge.ps1 — the user-scoped folder the installer provisions.  The old
# C:\models literal was a hand-made root directory that held this one file (Wayne, 2026-12-14:
# "I dont wish c:/models to exist").  Resolved through the host so neither the Windows username
# nor the drive letter is baked in; STANDBY_KEEPER_NUDGE_PS still overrides it wholesale.
NUDGE_PS=${STANDBY_KEEPER_NUDGE_PS:-}
if [[ -z "$NUDGE_PS" ]]
then
    _nudge_getla='[Environment]::GetFolderPath("LocalApplicationData")'
    # swallow-ok: an unresolvable host path is handled on the next lines by a journal record and a refusal
    _nudge_base=$("$PS" -NoProfile -NonInteractive -Command "$_nudge_getla" 2>/dev/null | tr -d '\r\n')
    unset _nudge_getla
    if [[ -n "$_nudge_base" ]]
    then
        NUDGE_PS="${_nudge_base}\\qwen\\nudge.ps1"
    else
        # A keeper with no script to run is not a keeper: record it where the unit's failures are
        # read and refuse, instead of looping on an empty path and logging `nudge rc=1` forever.
        logger -t standby-keeper "cannot resolve %LOCALAPPDATA%; set STANDBY_KEEPER_NUDGE_PS"
        exit 1
    fi
    unset _nudge_base
fi
INTERVAL=${STANDBY_KEEPER_INTERVAL:-30}
SMI=${STANDBY_KEEPER_SMI:-nvidia-smi}
# __keeper_sample <smi> — one clocks.log row: UTC timestamp, then the sampled fields.
# Field order is the log's schema, and it is append-only: clocks.sm,power.draw,utilization.gpu,
# pstate, then temperature.gpu,clocks.max.sm,clocks_throttle_reasons.active.
function __keeper_sample() {
  local smi="${1:-$SMI}" ts s fields
  fields="clocks.sm,power.draw,utilization.gpu,pstate"
  fields+=",temperature.gpu,clocks.max.sm,clocks_throttle_reasons.active"
  ts=$(date -u +%FT%TZ)
  # A failed probe writes an EMPTY sample rather than aborting, so a missing clock shows as a blank
  # tail in clocks.log — the absence stays legible instead of killing the defender.
  # swallow-ok: an unreadable GPU state must not kill the process that is keeping the GPU awake.
  s=$("$smi" --query-gpu="$fields" --format=csv,noheader 2>/dev/null | tr -d " ")
  printf '%s,%s\n' "$ts" "$s"
}
# Creating the log directory is best-effort by design — on failure the appends below fail loudly in
# the journal, where a keeper that cannot record is worth reading about.
# swallow-ok: a directory that cannot be created must not stop the defender before its first sample.
mkdir -p "$(dirname "$LOG")" "$(dirname "$NUDGE")" 2>/dev/null || true
while true; do
  # A PowerShell failure must not kill the keeper — the nudge log records the rc on the next line, so
  # the failure is visible there, and the loop's job is to keep trying.
  "$PS" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$NUDGE_PS" >/dev/null 2>&1
  echo "$(date -u +%FT%TZ) nudge rc=$?" >> "$NUDGE"
  __keeper_sample "$SMI" >> "$LOG"
  sleep "$INTERVAL"
done

# end of file
