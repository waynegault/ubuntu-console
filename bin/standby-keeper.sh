#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# standby-keeper.sh — keep this box OUT of Windows Modern Standby (S0ix) while a run is in progress.
# Module Version: 8
#   v8 (2026-12-23): holder restart backoff.  A holder that dies instantly
#     (host refusing the request mid-run) was restarted every INTERVAL
#     forever, spawning powershell.exe twice a minute with no cap and a
#     log line each time.  Failed restarts now back off exponentially
#     (INTERVAL, 2x, 4x, ... capped at STANDBY_KEEPER_RESTART_MAX_S,
#     default 300 s); a successful restart resets the backoff.  Clock
#     sampling continues on the normal interval throughout.
# Module Version: 7
#   v7 (2026-12-23): the holder now also holds ES_DISPLAY_REQUIRED (hold-awake.ps1 v2).
#     v6 held SYSTEM_REQUIRED alone for the whole Nemotron autotune and the box still
#     entered Modern Standby on Video Idle Timeout seven times, clamping SM to 721 MHz;
#     on this S0-only box display-off IS the standby entry, so the display request is
#     load-bearing, not cosmetic.  Evidence in dotfiles/hold-awake.ps1 v2 header.
#   v6 (2026-12-16): a requested stop exits 0.  v5's TERM trap exited 128+SIGTERM, and systemd
#     recorded `Failed with result 'exit-code'` on every stop the lifecycle asks for, leaving
#     standby-keeper.service `failed` in `is-active`.  Measured immediately after v5 landed.
#   v5 (2026-12-16): the keeper HOLDS A SYSTEM POWER REQUEST for its lifetime instead of
#     injecting a synthetic F15 tap every interval, and it refuses to run when the host will not
#     accept that request.  Measured 2026-12-15: the tap is not delivered from the contexts this
#     keeper actually runs in — from an agent shell AND from `systemd-run --user --scope` the host
#     idle counter went 135969 -> 136281 ms and 137391 -> 137703 ms (RESULT=NOT DELIVERED),
#     because neither process is on the Windows input desktop.  The keeper meanwhile logged
#     `nudge rc=0` every 30 s for 24 minutes while the box sat in Modern Standby from 22:09:36 to
#     22:47:30 and an autotune row decayed 37.30 -> 18.43 -> ~13.5 tps at SM 669-754 MHz, 3-4 W,
#     utilization.gpu 85-96%.  `nudge rc=0` only ever meant "PowerShell ran": dotfiles/nudge.ps1
#     exits 0 without testing delivery, and PowerShell returns 0 even for a -File that does not
#     exist.  A power request needs no desktop; synthetic input does.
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
# WHY A POWER REQUEST AND NOT INJECTED INPUT (v5).  Injecting a synthetic input event and holding
# an execution-state request both work by keeping the host's idle timer from expiring, but only the
# request is available to a process with no Windows desktop.  The keeper is started by a systemd
# user timer, so it has none, and the tap it used to send was measured not to arrive — while
# reporting success.  dotfiles/hold-awake.ps1 holds ES_CONTINUOUS|ES_SYSTEM_REQUIRED|ES_DISPLAY_REQUIRED and is
# installed beside the nudge by install.sh; an elevated `powercfg /requests` on this box has
# already shown a SYSTEM request inhibiting Modern Standby outright (measured 2026-12-08).
#
# THE TIMEOUTS ARE NO LONGER 0 (measured 2026-12-08).  powercfg now reads STANDBYIDLE at 0x12c
# (300 s) on AC and 0xb4 (180 s) on DC, and `powercfg /a` reports this box offers S0 Low Power Idle
# ONLY — S1/S2/S3 are unavailable, so there is no classic sleep to fall back on.  That is exactly
# the 10:36 onset of the autotune-1 clamp: Kernel-Power 506 "entering Modern Standby, Reason: Idle
# Timeout" once per minute, woken only by a mouse move at 10:41:53.
#
# THE KEEPER ALSO SAMPLES the pstate / SM clock / power / temperature / throttle reasons every
# interval, so no benchmark row can be quoted without knowing the card was awake.
#
# LIFECYCLE (Wayne, 2026-11-04: "standby-keeper.service should only operate during runs"). This unit
# has NO [Install] section and is deliberately STATIC: `systemctl --user enable` fails, so it cannot
# silently go back to waking the box 24/7. standby-awake.timer starts it when a run is in progress
# and stops it when none is; see bin/standby-awake.sh for the signals.
set -u
export PATH="${PATH:-/usr/local/bin:/usr/bin:/bin}:/home/wayne/.local/bin:/usr/lib/wsl/lib"
LOG=${STANDBY_KEEPER_LOG:-/home/wayne/logs/campaign/clocks.log}
STATE_LOG=${STANDBY_KEEPER_STATE_LOG:-/home/wayne/logs/campaign/standby-keeper.log}
PS=${STANDBY_KEEPER_POWERSHELL:-/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe}
# %LOCALAPPDATA%\qwen\hold-awake.ps1 — the user-scoped folder install.sh provisions.  Resolved
# through the host so neither the Windows username nor the drive letter is baked in;
# STANDBY_KEEPER_HOLD_PS still overrides it wholesale.
HOLD_PS=${STANDBY_KEEPER_HOLD_PS:-}
if [[ -z "$HOLD_PS" ]]
then
    _hold_getla='[Environment]::GetFolderPath("LocalApplicationData")'
    # swallow-ok: an unresolvable host path is handled on the next lines by a journal record and a refusal
    _hold_base=$("$PS" -NoProfile -NonInteractive -Command "$_hold_getla" 2>/dev/null | tr -d '\r\n')
    unset _hold_getla
    if [[ -n "$_hold_base" ]]
    then
        HOLD_PS="${_hold_base}\\qwen\\hold-awake.ps1"
    else
        # A keeper with no holder is not a keeper: record it where the unit's failures are read and
        # refuse, instead of looping on an empty path forever.
        logger -t standby-keeper "cannot resolve %LOCALAPPDATA%; set STANDBY_KEEPER_HOLD_PS"
        exit 1
    fi
    unset _hold_base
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
# __keeper_state <message> — append one timestamped line to the keeper's own log.
function __keeper_state() {
    printf '%s %s\n' "$(date -u +%FT%TZ)" "$1" >> "$STATE_LOG"
}
# __keeper_hold_check — prove the host ACCEPTS an execution-state request, and record the answer.
# The request is taken and released again by hold-awake.ps1 -Check; a refusal exits 1 and the
# keeper refuses with it, because a keeper that cannot hold is a keeper that only looks alive.
function __keeper_hold_check() {
    local out rc
    # swallow-ok: the refusal is classified on the next line and both outcomes are logged
    out=$("$PS" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$HOLD_PS" -Check 2>&1)
    rc=$?
    __keeper_state "hold-check rc=${rc}: $(printf '%s' "$out" | tr '\n' ' ')"
    (( rc == 0 ))
}
# __keeper_hold_start — start the long-lived holder and echo its pid.
function __keeper_hold_start() {
    "$PS" -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$HOLD_PS" >/dev/null 2>&1 &
    printf '%s\n' "$!"
}
# __keeper_hold_alive <pid> — rc 0 while the holder process is running.
function __keeper_hold_alive() {
    local pid="${1:-}"
    # swallow-ok: a pid that is already gone is the NO answer this predicate exists to return
    [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null
}
# __keeper_release — drop the request by ending the holder; a power request is per-thread and is
# released when its thread exits, so killing the process IS the release.
function __keeper_release() {
    local pid="${_KEEPER_HOLD_PID:-}"
    if [[ -n "$pid" ]]
    then
        # swallow-ok: an already-dead holder IS the released state, and the log line below records it
        kill "$pid" 2>/dev/null
        # swallow-ok: reaping a holder that has already been reaped has nothing to report
        wait "$pid" 2>/dev/null
        __keeper_state "holder stopped (pid $pid) — request released"
    fi
}
# Creating the log directories is best-effort by design — on failure the appends below fail loudly
# in the journal, where a keeper that cannot record is worth reading about.
# swallow-ok: a directory that cannot be created must not stop the defender before its first sample.
mkdir -p "$(dirname "$LOG")" "$(dirname "$STATE_LOG")" 2>/dev/null || true

_KEEPER_HOLD_PID=""
_KEEPER_RESTART_DELAY=0
_KEEPER_RESTART_AT=0
# A SIGNAL MUST END THE LOOP (measured 2026-12-16).  The first cut trapped TERM straight to
# __keeper_release, which released the request and then RETURNED to the while loop — so `systemctl
# stop` and `timeout` could not stop the keeper at all, and only SIGKILL worked.  Trapping to a
# plain `exit` runs the EXIT trap, which is where the release belongs.
#
# AND A REQUESTED STOP IS SUCCESS, NOT STATUS 143 (measured 2026-12-16, immediately after the
# first cut landed).  Exiting 128+SIGTERM made systemd record `Failed with result 'exit-code'` on
# every unit stop: standby-keeper.service sat `failed` in `systemctl --user is-active` for a stop
# that was exactly the lifecycle standby-awake.timer asks for.  This keeper runs until it is told
# to stop, so a stop is its success.
trap __keeper_release EXIT
trap 'exit 0' INT TERM
if ! __keeper_hold_check
then
    logger -t standby-keeper "the host refused the execution-state request — not holding; see $STATE_LOG"
    exit 1
fi
_KEEPER_HOLD_PID="$(__keeper_hold_start)"
sleep 2
if ! __keeper_hold_alive "$_KEEPER_HOLD_PID"
then
    logger -t standby-keeper "holder exited immediately (pid $_KEEPER_HOLD_PID) — not holding"
    __keeper_state "holder died at startup (pid $_KEEPER_HOLD_PID)"
    _KEEPER_HOLD_PID=""
    exit 1
fi
__keeper_state "holder started (pid $_KEEPER_HOLD_PID) — SYSTEM_REQUIRED|DISPLAY_REQUIRED held"
while true; do
  # The holder is the defence, so its death is an EVENT, not a retry to hide: restart it, and
  # record both the death and the restart with the pids.  Backoff (v8) gates
  # only the RESTART ATTEMPT; sampling below never waits on it.
  if ! __keeper_hold_alive "$_KEEPER_HOLD_PID" && (( SECONDS >= _KEEPER_RESTART_AT ))
  then
    __keeper_state "holder DIED (pid $_KEEPER_HOLD_PID) — restarting"
    logger -t standby-keeper "holder pid $_KEEPER_HOLD_PID died; restarting"
    _KEEPER_HOLD_PID="$(__keeper_hold_start)"
    sleep 2
    if __keeper_hold_alive "$_KEEPER_HOLD_PID"
    then
      __keeper_state "holder restarted (pid $_KEEPER_HOLD_PID)"
      _KEEPER_RESTART_DELAY=0
      _KEEPER_RESTART_AT=0
    else
      _KEEPER_RESTART_MAX="${STANDBY_KEEPER_RESTART_MAX_S:-300}"
      [[ "$_KEEPER_RESTART_MAX" =~ ^[0-9]+$ ]] || _KEEPER_RESTART_MAX=300
      if (( _KEEPER_RESTART_DELAY == 0 )); then
        _KEEPER_RESTART_DELAY="$INTERVAL"
      else
        _KEEPER_RESTART_DELAY=$(( _KEEPER_RESTART_DELAY * 2 ))
      fi
      (( _KEEPER_RESTART_DELAY > _KEEPER_RESTART_MAX )) && \
        _KEEPER_RESTART_DELAY="$_KEEPER_RESTART_MAX"
      _KEEPER_RESTART_AT=$(( SECONDS + _KEEPER_RESTART_DELAY ))
      __keeper_state "holder could not be restarted — the card may clamp;" \
        "next attempt in ${_KEEPER_RESTART_DELAY}s"
      logger -t standby-keeper "holder could not be restarted; the card may clamp"
    fi
  fi
  __keeper_sample "$SMI" >> "$LOG"
  sleep "$INTERVAL"
done

# end of file
