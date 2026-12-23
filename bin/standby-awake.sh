#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 5
#   v5 (2026-12-23): export the log-silence vars the library reads (SC2034).
#   v4 (2026-12-23): the marker signal now asks _tac_suspend_held (owner
#     pid + start-time liveness, bin/_tac-bin-lib.sh) instead of testing
#     existence.  A marker left by a SIGKILLed holder kept the keeper —
#     and the box — awake forever; every other reader already applied the
#     liveness rule.  A stale/empty marker falls through to the GPU probe.
#     If the library cannot be sourced, existence remains the fail-safe.
# Module Version: 3
# standby-awake.sh — the only thing that decides whether standby-keeper runs.
#   v3 (2026-12-08). Exit 1 from gpu-busy.sh is named as BUSY, not as a failed probe. 1 is
#                    that script's ordinary busy verdict (busy() returns 0 for busy, the
#                    dispatcher exits 1) and plain mode prints nothing, so the previous
#                    "exited 1 with no output" wording described a correct answer as a
#                    broken probe.  Other non-zero codes keep that wording, since those
#                    really are unreadable reads and the fail-safe still holds the box up.
#   v2 (2026-11-05). A silent GPU verdict is logged with its exit code instead of a bare "gpu:";
#                    the timer-tick latency below is stated. No signal or decision changes.
#   v1 (2026-11-04). INSTALLED and LIVE; reached through this repo's bin/ symlink.
#
# WHY A SUPERVISOR AND NOT A FLAG. The keeper must be on for EVERY measurement, whoever started it:
# my campaign cells, the autotune engine (a separate systemd unit), or a one-off bench. A wrapper only
# protects the runners that use the wrapper, so the protector would be dark for the rows that matter
# most. This keys on EVIDENCE that a run is in progress instead of on who started it:
#   1. the exclusive-card marker every llama/bench runner holds while it owns the card
#      (/dev/shm/llama-watchdog-cuda.suspend — already read by llama-watchdog.sh,
#      lane-restore-watch.sh, autotune-rows.sh and bench-rows.sh, so this is a fourth reader of the
#      box's existing "card is owned" flag, not a new concept)
#   2. autotune-resume.service active (the engine holds the card for a whole chunk)
#   3. gpu-busy.sh reports a real, unsanctioned workload (covers a foreign or vLLM server)
#
# COST. Signals 1 and 2 are a stat() and a systemctl call, so the steady state is almost free. The GPU
# probe is several nvidia-smi calls, so it runs ONLY when the cheap signals are silent — which is
# exactly when the keeper state is about to change, so it is paid at transitions, not every tick.
#
# FAIL-SAFE DIRECTION. An unreadable probe keeps the keeper running: awake costs power, damped clocks
# cost a whole campaign of wrong numbers (see bin/standby-keeper.sh for the 3.3x measurement).
#
# LATENCY, MEASURED. The keeper starts on the next timer tick, so a run that begins just after one
# waits up to 30 s for protection. Measured 2026-11-05: marker created ~00:19:49Z, "START keeper
# because marker" logged 00:19:51Z (~2 s); removal stopped it 00:20:26Z, also one tick. The tick
# itself survives Modern Standby — 45 of 46 expected fires landed inside the 22:43:56-23:06:44Z
# standby window — so the wait is a scheduler delay, never a frozen clock.
#
# Known gap, stated rather than hidden: a measurement started with NONE of those three signals present
# will run on a damped card. Add a signal here rather than a flag at the call site.
set -u
export PATH="${PATH:-/usr/local/bin:/usr/bin:/bin}:/home/wayne/.local/bin:/usr/lib/wsl/lib"
MARKER=${STANDBY_AWAKE_MARKER:-/dev/shm/llama-watchdog-cuda.suspend}
LOG=${STANDBY_AWAKE_LOG:-/home/wayne/logs/campaign/standby-awake.log}
KEEPER=${STANDBY_AWAKE_KEEPER:-standby-keeper.service}
ENGINE=${STANDBY_AWAKE_ENGINE:-autotune-resume.service}
# One line per state CHANGE, appended; a per-tick log would be 2,880 lines a day of "nothing happened".
# Named awake_log, not log: _tac-bin-lib.sh defines log() and its suspend
# reader logs through it; that channel is silenced below (per-tick), while
# this script's own state-change lines keep their exact format.
awake_log(){ printf "%s %s\n" "$(date -u +%FT%TZ)" "$*" >> "$LOG"; }
why=""
# The marker is a signal only while its OWNER is alive (v4).  Reuse the one
# reviewed rule rather than a second liveness implementation here.
_lib="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/_tac-bin-lib.sh"
if [[ -r "$_lib" ]]; then
  # shellcheck source=/dev/null
  source "$_lib"
  # Silence the library's log(): _tac_suspend_held logs its verdict, and a
  # per-tick verdict line is exactly the spam the header forbids.  This
  # script logs state CHANGES through awake_log instead.
  TAC_LOG_TO_FILE=1; TAC_LOG_FILE=""
  export TAC_LOG_TO_FILE TAC_LOG_FILE
fi
if declare -F _tac_suspend_held >/dev/null; then
  _tac_suspend_held "$MARKER" && why="marker"
elif [[ -e "$MARKER" ]]; then
  # Library unavailable: existence is the fail-safe direction (awake costs
  # power, a clamped card costs the measurement).
  why="marker"
fi
# is-active prints the state on stdout and exits non-zero for an inactive unit, so stderr carries
# only "unit not found" — and an unknown unit must read as "not running a chunk".
# swallow-ok: the only text suppressed is systemd's "unit not found", not a failure of this script.
case "$(systemctl --user is-active "$ENGINE" 2>/dev/null)" in
  # Only a transitioning or active engine means a chunk is running. `failed`/`inactive` are the
  # ordinary between-chunk states, and `deactivating` has already released the card, so neither is
  # allowed to keep the keeper awake — no catch-all arm on purpose.
  active|activating|reloading) why="${why:+$why,}autotune" ;;
esac
# Same probe against the keeper itself; "absent" reads as not-active, which is the answer that makes
# this script start it rather than assume it is up.
# swallow-ok: suppresses systemd's "unit not found" only; the verdict itself comes from stdout.
now=$(systemctl --user is-active "$KEEPER" 2>/dev/null)
if [[ -z "$why" ]]; then
  out=$(gpu-busy.sh 2>&1); rc=$?
  if [[ "$rc" -ne 0 ]]; then
    if [[ -n "$out" ]]; then
      why="gpu:$(printf %s "$out" | tr "\n" " " | cut -c1-120)"
    elif [[ "$rc" -eq 1 ]]; then
      # 1 IS THE PROBE'S BUSY VERDICT, NOT A FAILURE (v3, 2026-12-08).  gpu-busy.sh's
      # busy() returns 0 for busy and the dispatcher then exits 1, while emit() prints
      # only on the --json path — so a plain-mode BUSY answer is exit 1 with no text.
      # Reading that as "exited 1 with no output" described a correct verdict as a broken
      # probe: measured 2026-12-08, an idle card answers 0 and the two START lines this
      # box logged ("exited 1 with no output") were real GPU-busy moments.
      why="gpu:card is BUSY (gpu-busy.sh exited 1)"
    else
      # Any OTHER non-zero is an unreadable probe; the fail-safe direction still holds the
      # box awake, and the code is named because the entry used to read as a bare "gpu:"
      # (standby-awake.log, 2026-11-04T23:59:13Z).
      why="gpu:gpu-busy.sh exited $rc with no output"
    fi
  fi
fi
if [[ -n "$why" ]]; then
  if [[ "$now" != "active" ]]; then
    if systemctl --user start "$KEEPER"; then
    awake_log "START keeper because $why"
  else
    awake_log "FAILED to start keeper ($why)"
  fi
  fi
else
  if [[ "$now" = "active" ]]; then
    if systemctl --user stop "$KEEPER"; then
    awake_log "STOP keeper: no run in progress"
  else
    awake_log "FAILED to stop keeper"
  fi
  fi
fi
exit 0

# end of file
