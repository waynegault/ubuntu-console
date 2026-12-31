#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 67
#   v67 (2026-12-31): refuse BEFORE the clean-room when this boot already recorded a VRAM
#     drift refusal (card 4e221942).  The guard lives per row, after the lane stop, so a
#     repeat attempt cycled the 24 GB lane for a run that could not measure; the refusal is
#     now keyed by boot_id (autotune-model.sh v297 writes it) and cannot outlive the boot.
#     AUTOTUNE_IGNORE_DRIFT_CACHE=1 overrides; falsifier in suite 92.
#   v66 (2026-12-29): exclude Fermion (.weights, backend=fermion) rows from
#     derived scopes and refuse them when named explicitly (mirroring basalt).
#   v65 (2026-12-28): document trap exit 130 code (§18.3 9.7).
#   v64 (2026-12-27): fix swallow-ok marker quality (2 orphan, 2 short) in restart/ledger helpers.
#   v63 (2026-12-27): replace non-ASCII glyphs on executable chunk-plan
#     echo line with plain ASCII so tools/lint.sh reports zero warnings.
#   v62 (2026-12-26): image-creator rows (backend=comfyui, arch
#     qwen_image/flux/sdxl...) excluded from derived scopes and refused
#     explicitly — llama autotune failed Qwen-Image row 4 with 'tensor
#     name too long' + a strike; 'model autotune N' routes to ComfyUI.
#   v61 (2026-12-22): re-arm clears the stale transient unit first. Measured
#     18:26 GMT: the fired timer/service was still loaded, so systemd-run
#     refused 'already loaded or has a fragment file', the service failed and
#     no restart ever landed. Stop/reset-failed before every arm.
#   v60 (2026-12-22): the deferred restart timer re-runs the CI wait at FIRE time
#     (--deferred-restart-arm) instead of calling wsl-restart.sh blind — a job that
#     started during the deferral would have been cut. Still busy re-arms the timer.
#     Also one quiet-gate producer: the gate prints its own verdict; rows no longer
#     repeats it (duplicate lines measured 2026-12-22).
#   v59 (2026-12-22): a busy CI queue DELAYS the spent-ledger reset, never cancels it
#     (Wayne: "we should be resetting wsl").  Measured 15:20 GMT: ledger 57/60, a CI
#     job in flight, every row deferred to a next boot that nothing was going to
#     produce — the arm refused outright and handed back a command to type, pointing
#     at the FROZEN SNAPSHOT (/tmp/llm-harness-snap.*).  Now: wait for the queue up to
#     AUTOTUNE_CI_WAIT_S (900 s), then arm; still busy at the bound arms the restart on
#     a systemd-run timer (AUTOTUNE_RESTART_RETRY_S, default 900 s) so the reset lands
#     when the queue drains and no running job is cut.  RESTART_TOOL resolves to
#     TAC_HARNESS_ORIG_REPO when frozen, so the arm and any hand-back name the repo.
#     Falsifiers in tests/unit/92-autotune-ledger-restart.bats.
#   v58 (2026-12-21): restore executable bit stripped by snapshot push.
#   v57 (2026-12-21): one log writer (Dell defect E). The log is opened
#     once on fd 3 (O_APPEND) and every line tees through that single
#     handle; previously several `tee -a "$LOG"` processes plus a
#     `>> "$LOG"` writer appended through separate buffered handles and
#     interleaved mid-word in the file.
#   v56 (2026-12-21): restore executable bit stripped by snapshot push.
#   v55 (2026-12-20): wrap the resume-plan path assignment (count ratchet).
#   v54 (2026-12-20): chunk planning by estimated cycles
#     (AUTOTUNE_ROW_CYCLES_EST, default 20): five GGUF rows cannot fit one
#     60-cycle boot, so the wrapper plans this boot's chunk, defers whole
#     rows, writes the resume plan BEFORE the batch (and on a pre-flight
#     refusal, which previously armed a restart with no plan to claim),
#     and passes the deferred rows to the batch footer.  A clean chunk
#     with rows deferred exits 4 so the restart arms for the next boot.
#   v52 (2026-12-20): cycle preflight refuses/arms when remaining cycles
#     are below one row minimum (AUTOTUNE_ROW_CYCLES_MIN, default 13), not
#     only at/over budget — ledger 50/60 entered clean-room then halted.
#   v49 (2026-12-19): heavy-job entry is class-aware — pass through only
#     inside a measure session (legacy HEAVY_JOB_HELD=1 reads as measure);
#     inside batch/serve it re-execs through `heavy-job --class measure`,
#     which takes the missing lock or refuses measure-inside-serve (exit 4).
#   v47 (2026-12-18): .basalt rows (backend=basalt, col 15) are excluded
#     from the derived scopes and refused when named explicitly — the sweep
#     drives llama-bench/llama.cpp, which cannot read a Basalt container.
#   v46 (2026-12-12): a spent ledger ALWAYS arms the restart, interactive TTY or not (Wayne's
#     option 2). v32's "default AUTOTUNE_AUTO_RESTART=0 on interactive TTYs" cost a whole night of
#     measurement: a hand-run `model autotune 3 … 18` halted at 60/60 on row 6 at 05:23, printed
#     "restart NOT armed: interactive terminal", wrote a 13-row resume plan, and rows 6-18 went
#     undone because nothing claimed it. The wrapper's 10 s operator popup is the human stop, so
#     the TTY default duplicated it badly. AUTOTUNE_AUTO_RESTART=0 still opts out, explicitly;
#     the CI-in-flight refusal is unchanged.
# Module Version: 45
#   v45 (2026-12-10): use `_tac_cleanroom_runners_in_flight` at the auto-restart CI guard
#     instead of bare `pgrep -cf '[R]unner.Worker'` so the restart gate shares the exact
#     same in-flight predicate (including quiet-window logs and runner units) as pre-flight.
#   v44 (2026-12-10): the pre-flight is the CI GATE, and it refuses by default.  It used to wait
#     300 s, WARN that rows would be "stamped INDICATIVE" and return 0 — while the clean-room
#     refused one line later for the same runner (measured 18:18-18:24, `model autotune 3`), so
#     the run promised what it never delivered.  Wayne, verbatim: "keep refuse-by-default ...
#     give the option to either cancel the ci and run the bench/autotune or wait for the ci to
#     finish first.  I never want bench or autotune to run whilst something like ci is running."
#     _autotune_wait_ci_idle now delegates to _tac_ci_gate (lib v56): CANCEL, WAIT, or REFUSE,
#     and a refusal aborts the batch with 7 at both call sites instead of proceeding.
# Module Version: 43
#   v43 (2026-12-10): a DUPLICATED tail is removed.  Commit fa14da2e appended the whole
#     updated pre-flight/clean-room section after `# end of file` instead of editing the
#     existing one, and the file's own `exit "$rc"` above it meant the appended copy never
#     ran: the box executed the pre-v40 logic, which mapped clean-room rc 7 onto exit 5.
#     `model autotune 1` at 05:47:51 printed "CI runner idle after 105s" and then "batch
#     exited 5 (the GPU belongs to another TENANT)" with nothing measured.
#     The pre-flight wait also asks the clean-room's OWN predicate now
#     (_tac_cleanroom_runners_in_flight, _tac-bin-lib.sh v50): counting `Runner.Worker`
#     reads 0 the second a job ends, while the refusal waits out a 2-minute log window —
#     so the two disagreed one line apart and the wait could never do its job.
# Module Version: 42
#   v42 (2026-12-10): the usage arm's `exit 2` carries its meaning, so §18.3 item 9.7 does not
#     rise.  A one-line `case` arm has no line above it to hold the explaining comment the item
#     asks for, so the comment goes on the arm itself.  No behaviour change.
#   v41 (2026-12-10): the version gate reads the FIRST header, which a misplaced v40 entry
#     had left at 39.  No behaviour change beyond v40.
#   v39 (2026-12-08): freeze the harness before the batch — see bin/_tac-freeze.sh.  A
#     peer lane's in-place edit mid-run shifts bash's byte offsets and the corruption
#     was filed against the MODEL (measured 2026-12-08); the snapshot makes the whole
#     batch immune for its duration.
#   v38 (2026-12-04): fix _heartbeat phase breadcrumb read by replacing
#     `$(< "$_pfile" 2>/dev/null)` (which bash evaluates empty when 2>/dev/null is attached)
#     with `IFS= read -r _phase < "$_pfile" 2>/dev/null || _phase=""`.
#   v37 (2026-12-04): wait briefly for in-flight CI workers before tearing down clean-room
#     (_autotune_wait_ci_idle, skipped under tests/contended/opt-out), and read the live
#     LLM_AUTOTUNE_PHASE_FILE breadcrumb inside the 60s _heartbeat line.
#   v36 (2026-12-04): the heartbeat is backgrounded with its stdout and stderr on /dev/null.
#     Its `sleep 60` child inherited fd 1, the EXIT kill reaped only the subshell, and the
#     orphan held the caller's pipe open — so a capturing caller read a 20 s TimeoutExpired
#     that named nothing (measured in tests/test_bench_autotune_safety.py::
#     test_worktree_wrappers_use_their_own_checkout), and ONLY on a box with a controlling
#     terminal, because a tty-less box never starts the loop.  fd 3, which carries the rows,
#     is opened by the function itself and is untouched.  (A v34-era repair of this line was
#     reverted on Wayne's order; this one carries the reason beside it.)
# Module Version: 40
#   v40 (2026-12-10): a CI job IN FLIGHT (clean-room rc 7, v49) is waited for once and the
#     clean-room re-entered; if CI is still busy the batch aborts with 7 rather than 5.
#     The pre-flight's Worker-log probe can read stale a second before a job starts — a job
#     that started at 00:48 was invisible to it while the bench measured beside it.
# Module Version: 35
#   v35 (2026-12-04): the --all-but-done selector reads autotuned at 19 and meas_state
#     at 45 (gguf_ctx 8 was inserted left of ctx).
#   v34 (2026-12-03): the pre-flight line says "card at start", not "card free before start".
#     It prints a USED figure, so the old label inverted its own direction — the same defect
#     as "VRAM cleared: 12796 MiB free" beneath an earlier, higher reading.  Behaviour
#     unchanged.  (The batch now also prints each row's own CUDA cycle spend, named there.)
#   v33 (2026-12-03): a FOREIGN GPU LOCK is refused BEFORE the clean-room stands anything
#     down.  Measured 10:48-10:50: `model autotune 10 11` read a 6016 MiB hold under a
#     6144 MiB census cap, so the baseline passed while an investigator ingest had held
#     gpu.lock since 00:13 (pid 4041945); both census tenants, three CI runners, the
#     watchdog timers and the chat lane were stopped, the fleet model was switched, and
#     the batch halted at its own per-row gate with exit 5 and nothing measured.  The
#     baseline judges bytes — a holder that has not allocated yet is invisible to it — so
#     the question is asked HERE, before the tear-down, and a clean-room refusal is now a
#     backstop for the same race.  Also: the header says "lane to hold down" rather than
#     "lane held down" (the marker is acquired after it, and the acquire's first line read
#     "suspend: NOT HELD"), and the summary names exit 5's meaning instead of only the
#     timestamp.
# Module Version: 32
#   v32 (2026-11-23): truncate pre-flight boot_id to 12 chars to match batch/row ledger files;
#     re-select indicative slow rows in --all-but-done; default AUTOTUNE_AUTO_RESTART=0 on
#     interactive TTYs; clarify unspent-budget exit-3 summary line.
#   v31 (2026-11-23): the derived scopes (--all / --all-but-done) drop DRAFT HEADS.  Row 7
#     is a 1.26 GiB `dflash` draft (arch `dflash`), not a chat model, and both scopes offered
#     it for a sweep that can only fail — it is passed beside its target as
#     --spec-draft-model.  The arch list is LLM_DRAFT_ARCHS (01-constants v62); the basename
#     is no signal here, because this draft's name carries neither `mtp-` nor `dflash`.
#   v30 (2026-11-19): derive REPO and bin/heavy-job from this script's realpath instead of
#     hardcoding /home/wayne/github-wsl/ubuntu-console, and invoke "$REPO/scripts/run-autotune-batch.sh"
#     explicitly so worktree and secondary-clone invocations never run another checkout's code.
#   v29 (2026-11-18): the lane is THIS box's, from its profile, and an empty answer REFUSES.
#     `${LLAMA_CUDA_LANE_UNIT:-llama-cuda-llama32-3b-chat.service}` named the Dell's unit in
#     code shared with the ASUS box; it never fired while the profile loaded, but a shell
#     without one would have held down a lane that does not exist here and then measured
#     beside the serving lane.  The fallback is TAC_HOST_PRIMARY_LANE and an empty lane stops
#     the run BEFORE the clean-room tears anything down.
#   v28 (2026-11-17): the heartbeat STOPPED DISPLACING THE HOLD RELEASE.  v27 gave it its own
#     `trap 'kill $_HEARTBEAT_PID' EXIT`, and a second EXIT trap REPLACES the first rather than
#     chaining: measured with `bash -c 'trap "echo A" EXIT; trap "echo B" EXIT'` -> prints only
#     B.  So v27 dropped `_tac_suspend_release` and `_tac_cleanroom_restore` on every exit path
#     inside that block — the CUDA card stayed marked held and every census tenant the
#     clean-room stopped stayed stopped (the embedding KEEP lane among them).  `bash -n` is
#     clean and no suite drove the caller, so nothing caught it.  There is now exactly ONE EXIT
#     handler, and it chains all three duties; the trailing `trap - EXIT` that cleared the
#     release for the rest of the run is gone with it.  Guarded by two cases in
#     tests/unit/68-autotune-rows-quiet-gate.bats.
#   v27 (2026-11-17): the batch's output reaches the TERMINAL, not only the log.  Line 374
#     was `>> "$LOG" 2>&1` where every other line in this wrapper tees, so after "baseline
#     cleared" the operator saw a frozen screen for 30-50 minutes across three rows and
#     reasonably asked whether it was stuck — measured this evening, twice.  It is now
#     `| _log_tee` (same log, live output) plus a once-a-minute heartbeat to /dev/tty
#     naming elapsed time, the ledger and the running row's pid, because the batch prints in
#     bursts and a gap between two of its lines is still silence.
#   v26 (2026-11-17): the ledger is READ AT THE START, and a spent one RESTARTS the box.
#     Three runs measured nothing tonight (20:46, 00:55, the 13:21 batch) because the
#     batch halts on exit 4 and NOTHING did the one thing that fixes it: the restart
#     lived only in autotune-resume.service, which a direct `model autotune` never
#     tells.  Two halves, both here:
#       (a) a PRE-FLIGHT refusal: before the clean-room stops a single lane, a spent
#           ledger arms the restart and exits 4 — so a doomed run no longer tears the
#           lanes down first.
#       (b) the same arm on the batch's own exit 4, for a ledger that filled mid-run.
#     Both reuse bin/wsl-restart.sh (a bare `wsl --shutdown` deadlocks in-guest), both
#     refuse when a CI job is executing, and AUTOTUNE_AUTO_RESTART=0 opts out.
#     The suspend hold and the clean-room are released BEFORE the arm: a restart ends
#     this process, so the box must be handed back first.
#   v25 (2026-11-12): delegate clean-room enter/restore to shared _tac_cleanroom_enter /
#       _tac_cleanroom_restore in bin/_tac-bin-lib.sh so autotune-rows, bench-rows, and
#       `model bench` share one implementation.
#   v24 (2026-11-11): clean-room stops unsupervised CUDA llama-servers (no systemd unit) so
#       the census no longer refuses on a `model use` or hand-started server; opt out with
#       AUTOTUNE_CLEAN_ROOM_REAP_UNSUPERVISED=0.  `model autotune` now routes through here.
#   v23 (2026-11-11): clean-room holds actions.runner.* services so CI jobs do not spawn mid-sweep and contend the box.
# Module Version: 22
#   v22 (2026-11-10): handle --help / -h cleanly with exit 0 before taking the heavy-job lock.
# Module Version: 21
#   v21 (2026-11-10): an EXPLICIT row's tombstone override is now LOUD.  Naming a row stays a
#       deliberate override (the documented contract), but it used to say nothing about the
#       retirement: measured 00:53 today, `autotune-rows.sh 5` ran
#       Qwen3.8-Flash-Next-Coder-cut240 — retired as "qwen4exp.expert_count is an array, the
#       loader reads u32 — re-convert" — because the registry had been RENUMBERED at 00:11 and
#       row 5 now names a different model.  The run cost its staging time and said nothing.
#       The reason now prints before the quiet gate, and a row NUMBER is resolved to its FILE
#       through the registry, so the warning names the artefact the tombstone lists.
# Module Version: 20
#   v20 (2026-11-07): §18.3 10.7 — one `warn` helper replaces all ten hand-written `>&2`
#       sites, so every refusal and warning has the same shape.  And the clean-room's
#       `systemctl --user stop "$LANE" ... || true` no longer swallows a FAILED stop: a
#       stop returns 0 for an inactive unit, so a non-zero status means the lane may still
#       hold the card, and it now says so instead of reading as success.
#   v19 (2026-11-07): §18.3 — the log-name assignment v17 added was 132 chars, so it is
#       split into the base and the `_to_<last>` suffix.  The value is byte-identical
#       (the suffix is appended, not rebuilt), and the name still cannot escape LOGDIR.
#   v17 (2026-11-06, Jarvis): THE LOG NAME IS A NAME, NOT A PATH. The line below built it from
#   ${ROWS[0]} .. ${ROWS[-1]}, and an HF-cache row path carries two or three slashes
#   (`models--org--name/snapshots/<sha>/file.gguf`). Those slashes are DIRECTORY SEPARATORS, so
#   the redirect targeted subdirectories nobody had created: "No such file or directory (os error 2)"
#   (journal 2026-11-06T22:50:35Z, reproduced 23:22Z). The batch died on row one, certified stayed
#   8 -> 8, and autotune-resume CORRECTLY refused to arm on exit 1 - the campaign paused for a
#   filename, not for a model. Sanitising alone is not enough: that name was 313 chars, and
#   sanitised alone the basename was 245, i.e. ENAMETOOLONG at 255. So sanitise AND cap, 100 each.
#   Measured after the fix: 190-byte basename, no slash, opens.
#   v14 (2026-11-06, Wayne): CLEAN-ROOM. The declared census tenants (the embed
#   lane) are stopped for the sweep and restored on EXIT, so the baseline is a
#   clean card and the TPS are not contended by construction.
#   AUTOTUNE_CLEAN_ROOM=0 opts out and says so in the log.
#   v13 (2026-11-05): the pre-flight asks the SHARED baseline verdict, not a byte
#   threshold.  The 3500 MiB wait was unsatisfiable on this box: the kept embedding
#   lane's 4094 MiB gap exceeds it, so every batch aborted before row one (measured
#   15:10:18 and 2026-11-04 13:23).  Census mode names the tenants that may be
#   resident and caps the hold; no census = the exclusive bound unchanged.  The
#   derived scopes also apply the autotune TOMBSTONE now, so --all-but-done can no
#   longer re-select the archived 70B or the 88 GiB artefact (explicit files still
#   pass; TAC_RESUME_INCLUDE_RETIRED=1 is the override).
#   v11 (2026-11-03): a DIRECT run asks the quiet-fleet gate too. The gate only ever guarded
#   the boot/resume path, so a hand-started sweep reached the card ungated (measured 22:07 that
#   day, launched from a live shell). --force-live-fleet is the named override; the resume loop
#   marks its own pass with AUTOTUNE_QUIET_GATE_PASSED=1 so the question is asked once.
#   v10 (2026-11-01): resolve the host profile (source 01-constants.sh) so the
#   registry, store and CUDA lane are THIS box's, not the generic ~/.llm / old-box
#   lane.  REGISTRY and LOGDIR now derive from the profile's LLM_REGISTRY / LLM_STATE_DIR.
#   v9 (2026-11-01): the --all-but-done / --all scope skips embedding models (arch field 6
#   contains "embedding", e.g. gemma-embedding) — they have no generation to measure.
#   v8 (2026-11-01): the post-stop free-VRAM wait bound is ${LLAMA_GPU_FREE_THRESHOLD_MIB:-800}
#   instead of a hardcoded 800, so a box whose driver reserves more than 800 MiB names its own bound.
#   v6 (2026-10-15): the halt classes are distinguished.  A spent cycle budget is
#   exit 4 (the designed end of one boot's measuring, and the only halt a restart
#   resumes); exit 3 is the OTHER adapter stop — a stall with the budget unspent,
#   which needs a person rather than a reboot.  The log line names which fired, so
#   a reader no longer has to infer it from the ledger.
#   v5 (2026-10-12): the post-stop free-VRAM wait is the shared `_tac_gpu_wait_used_below`
#   (bin/_tac-bin-lib.sh).  The inline loop it replaced broke out on an UNREADABLE reading
#   and fell through on exhaustion, so the batch could launch against an occupied or
#   unknown card; it now ABORTS (exit 1, hold released by the EXIT trap) instead.
#   v4 (2026-10-11): the suspend-owner helper was renamed _tac_suspend_pid
#   (bin/_tac-bin-lib.sh v5 — the pid now lives in the marker itself).
# TRACKED HERE since 2026-10-01: this script lived only as a loose ~/.local/bin copy, so a
# change to it was unversioned and unreviewable.  Code that is exclusively supportive of
# ubuntu-console belongs in this repo; install.sh links every file in bin/ into
# ~/.local/bin, so the stable path keeps resolving while the body is reviewable here.
#
# autotune-rows.sh — autotune the given registry rows with the CUDA lane held down.
#
# Usage: autotune-rows.sh <row> [<row> ...]
#        autotune-rows.sh --all-but-done      (every row with field 18 != yes)
#        autotune-rows.sh --all               (every row — a re-validation sweep)
#
# Why a wrapper: run-autotune-batch.sh needs the CUDA lane down for the WHOLE run, but
# between benches the GPU is briefly free and the watchdog's policy is to start the lane
# whenever it is — which would steal VRAM mid-sweep and make the next bench refuse its
# VRAM baseline.  The suspend file holds it down; the trap releases it, because one left
# behind keeps the lane down for as long as nobody notices.
#
# Durable on purpose (2026-09-16): the previous launcher lived in /tmp and a WSL restart
# deleted it along with the log.  This one logs to ~/.llm/autotune-logs/, which survives.
#
# The CUDA cycle ledger is boot-scoped and the batch HALTS (exit 4) at CUDA_CYCLE_BUDGET
# (60) — that is by design, not a failure: a full 27-row sweep is several sessions, each
# needing a WSL restart to reset the ledger.  Exit 3 is the OTHER adapter stop, a stall
# with the budget UNSPENT, and it is NOT a budget halt: it wants a person, not a reboot.
# On halt the batch prints how to resume, and autotune-resume.service re-derives the
# remainder and arms the next restart by itself after a budget halt that made progress.
set -uo pipefail

# Freeze the harness BEFORE the long run: bash reads this script (and the per-row
# autotune-model.sh it spawns) lazily, so a peer lane's in-place edit mid-run corrupts
# the byte offsets — measured 2026-12-08, filed against the model as "unclassified".
# Re-execs into a ~7 MB snapshot; nested scripts see TAC_HARNESS_SNAPSHOT and return.
# shellcheck source=_tac-freeze.sh
source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/_tac-freeze.sh"
__tac_freeze_reexec "$@"

# Shared helpers (_tac_suspend_*, _tac_gpu_wait_used_below) — see bin/_tac-bin-lib.sh.
# Sourced by realpath so the ~/.local/bin symlink, worktrees, and secondary clones all resolve.
_SCRIPT_DIR="$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")"
_SCRIPT_REPO="$(cd "$_SCRIPT_DIR/.." && pwd)"
# shellcheck source=_tac-bin-lib.sh
source "$_SCRIPT_DIR/_tac-bin-lib.sh"

# --help / -h answers and exits 0 BEFORE the heavy-job lock is taken or any probe runs
# (AGENTS.md §2, CLI entrypoint discipline).  Placed above warn() deliberately: §18.3 10.4
# measures a function as "up to the next definition", so a top-level block inserted after
# warn() would lengthen warn's own span past 100 lines and rise the ratchet.
if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    echo "Usage: $(basename "$0") [--force-live-fleet] <row|file>... | --all-but-done | --all"
    echo "  --all-but-done     autotune all rows where autotuned is not yes/slow (skipping embeddings)"
    echo "  --all              autotune all rows (skipping embeddings)"
    echo "  --force-live-fleet bypass the quiet-fleet check"
    echo "  row|file...        specific row numbers or model file names to tune"
    exit 0
fi

# --deferred-restart-arm: the systemd-run timer's target (v60). Re-asks the CI
# predicate at fire time and waits the same bound; still busy re-arms the timer
# rather than cutting a job that started during the deferral. Before heavy-job:
# arming a restart is not a measurement and must not queue behind one.
# Clear any stale transient arm unit before systemd-run reuses the name: a fired
# timer (and its failed service) stays loaded, and systemd-run then refuses
# "already loaded or has a fragment file" (measured 2026-12-22 18:26 GMT).
_clear_restart_arm_unit() {
    # swallow-ok: absent restart-arm timer is normal before arming
    systemctl --user stop autotune-restart-arm.timer 2>/dev/null || true
    systemctl --user reset-failed autotune-restart-arm.timer \
        autotune-restart-arm.service 2>/dev/null || true # swallow-ok: nothing failed on unit is normal
}

if [[ "${1:-}" == "--deferred-restart-arm" ]]; then
    _d_tool="${TAC_RESUME_RESTART_TOOL:-${TAC_HARNESS_ORIG_REPO:-$_SCRIPT_REPO}/bin/wsl-restart.sh}"
    _d_self="${TAC_HARNESS_ORIG_REPO:-$_SCRIPT_REPO}/bin/autotune-rows.sh"
    _d_bound="${AUTOTUNE_CI_WAIT_S:-900}"; [[ "$_d_bound" =~ ^[0-9]+$ ]] || _d_bound=900
    _d_poll="${AUTOTUNE_CI_POLL_S:-15}"; [[ "$_d_poll" =~ ^[0-9]+$ ]] && (( _d_poll > 0 )) || _d_poll=15
    _d_waited=0
    while (( _d_waited < _d_bound )) && _tac_cleanroom_runners_in_flight; do
        sleep "$_d_poll" # intentional-sleep: the queue tail; _d_bound is the gate
        _d_waited=$(( _d_waited + _d_poll ))
        echo "=== deferred restart: CI job still in flight (${_d_waited}s of ${_d_bound}s waited)"
    done
    if _tac_cleanroom_runners_in_flight; then
        _d_retry="${AUTOTUNE_RESTART_RETRY_S:-900}"; [[ "$_d_retry" =~ ^[0-9]+$ ]] || _d_retry=900
        echo "=== deferred restart: queue still busy — re-arming on a ${_d_retry}s timer"
        _clear_restart_arm_unit
        systemd-run --user --on-active="${_d_retry}s" --unit=autotune-restart-arm --collect \
            --setenv="AUTOTUNE_CI_WAIT_S=$_d_bound" --setenv="AUTOTUNE_CI_POLL_S=$_d_poll" \
            --setenv="AUTOTUNE_RESTART_RETRY_S=$_d_retry" \
            --setenv="AUTOTUNE_RESTART_DELAY=${AUTOTUNE_RESTART_DELAY:-3}" \
            ${TAC_RESUME_RESTART_TOOL:+--setenv="TAC_RESUME_RESTART_TOOL=$TAC_RESUME_RESTART_TOOL"} \
            ${TAC_HARNESS_ORIG_REPO:+--setenv="TAC_HARNESS_ORIG_REPO=$TAC_HARNESS_ORIG_REPO"} \
            "$_d_self" --deferred-restart-arm
        exit $?
    fi
    echo "=== deferred restart: queue clear — arming the WSL restart"
    exec "$_d_tool" --restart --delay "${AUTOTUNE_RESTART_DELAY:-3}"
fi

# warn - the script's ONE stderr path, so every refusal and warning has the same shape
# and a caller can grep it (10.7).  Nothing below writes to stderr by hand.
warn() { printf '%s\n' "$*" >&2; }

# ── Box-wide heavy-job serialisation (bin/heavy-job) ─────────────────────────
# At most ONE heavy job runs on this box at a time: two of them oversubscribe all
# 16 cores and starve every interactive turn (bin/heavy-job records the
# measurement).  Class-aware re-entrancy: only a measure session passes through; a
# batch/serve ancestor re-execs through heavy-job --class measure (below).  Resolved from this script's own location so the guard does not
# depend on ~/.local/bin being on PATH.
if [[ "${HEAVY_JOB_HELD:-}" != "measure" && "${HEAVY_JOB_HELD:-}" != "1" ]]; then
    exec "$_SCRIPT_REPO/bin/heavy-job" --class measure \
        "${BASH:-bash}" "${BASH_SOURCE[0]}" "$@"
fi

REPO="${REPO:-$_SCRIPT_REPO}"
# The restart method this repo owns (bin/wsl-restart.sh), overridable so a test can
# substitute a recorder — the same seam autotune-resume.sh uses for its own arming.
# TAC_HARNESS_ORIG_REPO is the REPO, not the frozen copy: under tac-freeze $REPO is
# /tmp/llm-harness-snap.*, and an arm (or a hand-back) that named that path is a
# command Wayne cannot type once the snapshot is gone (measured 2026-12-22).
RESTART_TOOL="${TAC_RESUME_RESTART_TOOL:-${TAC_HARNESS_ORIG_REPO:-$REPO}/bin/wsl-restart.sh}"
# Resolve the host profile so the registry, store and lane are THIS box's (a box
# whose store moved off ~/.llm, or whose CUDA lane is not the old box's, names its
# own).  01-constants exports LLM_REGISTRY / LLM_STATE_DIR / LLAMA_MODEL_DIR /
# LLAMA_CUDA_LANE_UNIT from the profile, so the children inherit the same paths.
_lane_preset="${LLAMA_CUDA_LANE_UNIT:-${TAC_HOST_PRIMARY_LANE:-}}"
# shellcheck source=01-constants.sh
source "$REPO/scripts/01-constants.sh"
# A lane named by the operator/test outranks an empty profile answer:
# 01-constants overwrites the variable even when no profile matched, which
# refused every hermetic run on a profile-less box despite the explicit lane.
[[ -n "$_lane_preset" && -z "${LLAMA_CUDA_LANE_UNIT:-}" ]] && LLAMA_CUDA_LANE_UNIT="$_lane_preset"
REGISTRY="${LLM_REGISTRY:-$HOME/.llm/models.conf}"
SUSPEND="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
# A .basalt pack named explicitly is refused, not honoured: unlike a retired
# GGUF (a judgement the operator may override), the sweep's llama-bench simply
# cannot open the container, so honouring it would burn the card on a load
# that can only fail.  Checked before the lane resolution below, because the
# refusal is about the pack, not about which lane would be held down.
for _r in "$@"
do
    case "$_r" in --all|--all-but-done|--force-live-fleet) continue ;; esac
    _rfile="$_r"
    if [[ "$_r" =~ ^[0-9]+$ && -f "$REGISTRY" ]]
    then
        _rfile="$(awk -F'|' -v n="$_r" '$1 == n {print $3; exit}' "$REGISTRY")"
    fi
    if [[ "${_rfile,,}" == *.basalt ]]
    then
        warn "autotune-rows: REFUSING — '$_rfile' is a .basalt pack; autotune drives"
        warn "  llama.cpp/llama-bench, which cannot read it (serve it with: model use $_r)"
        exit 1
    fi
    if [[ "${_rfile,,}" == *.weights ]]
    then
        warn "autotune-rows: REFUSING — '$_rfile' is a Fermion .weights pack; autotune drives"
        warn "  llama.cpp/llama-bench, which cannot read it (serve it with: model use $_r)"
        exit 1
    fi
done
# THE LANE IS THE PROFILE'S, never a hardcoded unit name (v28).  This read
# `${LLAMA_CUDA_LANE_UNIT:-llama-cuda-llama32-3b-chat.service}`, and that fallback is the
# DELL XPS's lane (intel-xe-cuda.conf:80) sitting in code shared with the ASUS box.  It
# never fired while the profile loaded — but it names the wrong machine's lane on any shell
# where it did not (env.sh failing, a bare `bash bin/autotune-rows.sh`, a CI runner with no
# profile), which is the per-box leak the profile layer exists to prevent.
# The fallback is now TAC_HOST_PRIMARY_LANE, which EVERY profile declares (asus: the coder
# lane, intel: the Xe lane), and an empty answer REFUSES rather than guesses: stopping the
# wrong unit is worse than stopping none, because the sweep would then run beside a serving
# lane and the next row would fail its VRAM baseline for a reason nobody can read.
LANE="${LLAMA_CUDA_LANE_UNIT:-${TAC_HOST_PRIMARY_LANE:-}}"
if [[ -z "$LANE" ]]; then
    warn "autotune-rows: REFUSING — no CUDA lane resolved (LLAMA_CUDA_LANE_UNIT and"
    warn "  TAC_HOST_PRIMARY_LANE are both empty)."
    warn "  The host profile did not load, so this shell cannot say which lane to hold down."
    warn "  Source env.sh (or tools/host-profile.sh) and re-run; guessing a lane is not an option."
    exit 1
fi
LOGDIR="${LLM_STATE_DIR:-$HOME/.llm}/autotune-logs"
mkdir -p "$LOGDIR"

# ── --force-live-fleet (2026-11-03) ──────────────────────────────────────────
# Stripped BEFORE the row arguments are read, so the flag can never be mistaken for a
# model file. It is the deliberate override of the quiet-fleet gate below, nothing else.
FORCE_LIVE_FLEET=0
_args=()
for _arg in "$@"; do
    case "$_arg" in
        --force-live-fleet) FORCE_LIVE_FLEET=1 ;;
        *)                  _args+=("$_arg") ;;
    esac
done
set -- ${_args[@]+"${_args[@]}"}

# 1 = ROWS came from a derived scope (--all / --all-but-done), so the tombstone
# applies.  An explicit file argument is a deliberate override and is not filtered.
DERIVED=0

case "${1:-}" in
    # Embedding models (arch field 6, e.g. gemma-embedding) have no generation to
    # measure, so the sweep skips them instead of burning a row on a probe that can
    # only fail.
    #
    # "slow" is a TERMINAL state beside "yes" (2026-11-03).  A row that measured below
    # LLM_MIN_TPS at every ctx has been profiled — the answer is "too slow" — so
    # re-selecting it every sweep re-spends a full descent for a verdict that cannot
    # change (measured: 5.5-6.2 tps across 4096..131072, 13 probes, then "too slow").
    # --all still re-measures everything, which is the deliberate re-validation sweep.
    # A DRAFT HEAD (arch in LLM_DRAFT_ARCHS, e.g. `dflash`) is not a standalone model: it is
    # passed beside its target as --spec-draft-model, so a sweep for one can only fail.
    # Measured 2026-11-23: row 7 is NVIDIA-...-LiLiCorr.gguf, a 1.26 GiB `dflash` draft, and
    # --all-but-done selected it as a chat model.  The basename says nothing, so the ARCH is
    # what both scopes test, from the one declaration in 01-constants.sh.
    --all-but-done)
        shift
        mapfile -t ROWS < <(awk -F'|' -v draft_archs="${LLM_DRAFT_ARCHS:-}" '
            $1 ~ /^[0-9]+$/ && $19 != "yes" && !($19 == "slow" && $45 != "indicative") \
                && $15 != "basalt" && $15 != "fermion" && $15 != "comfyui" \
                && tolower($3) !~ /\.(basalt|weights)$/ \
                && tolower($6) !~ /^(qwen_image|qwen-image|flux|sdxl|sd3|z_image)$/ \
                && tolower($2 " " $3) !~ /(qwen-image|stable-diffusion|sdxl|text-to-image|image-gen)/ \
                && tolower($6) !~ /embedding/ \
                && index(" " draft_archs " ", " " tolower($6) " ") == 0 {print $3}
        ' "$REGISTRY" | sort)
        DERIVED=1
        ;;
    --all)
        shift
        mapfile -t ROWS < <(awk -F'|' -v draft_archs="${LLM_DRAFT_ARCHS:-}" '
            $1 ~ /^[0-9]+$/ && $15 != "basalt" && $15 != "fermion" && $15 != "comfyui" \
                && tolower($3) !~ /\.(basalt|weights)$/ \
                && tolower($6) !~ /^(qwen_image|qwen-image|flux|sdxl|sd3|z_image)$/ \
                && tolower($2 " " $3) !~ /(qwen-image|stable-diffusion|sdxl|text-to-image|image-gen)/ \
                && tolower($6) !~ /embedding/ \
                && index(" " draft_archs " ", " " tolower($6) " ") == 0 {print $3}
        ' "$REGISTRY" | sort)
        DERIVED=1
        ;;
    '')             warn "usage: $(basename "$0") <row|file>... | --all-but-done | --all"; exit 2 ;;  # 2 = usage
    *)              ROWS=("$@") ;;
esac
# The TOMBSTONE (shared with the resume loop): a retired row is NOT owed, and a
# derived scope must not re-add it.  Measured 2026-11-05: --all-but-done still
# selected the archived 70B and the 88 GiB artefact, one of which OOM-killed at
# staging.  An explicit file argument is deliberate and is honoured; the documented
# override for a derived scope is TAC_RESUME_INCLUDE_RETIRED=1.
if [[ "$DERIVED" == 1 && "${TAC_RESUME_INCLUDE_RETIRED:-0}" != "1" ]]
then
    _kept=()
    for _r in "${ROWS[@]}"
    do
        _tac_is_retired "$_r" || _kept+=("$_r")
    done
    ROWS=("${_kept[@]}")
fi
# AN EXPLICIT ROW IS HONOURED (the documented override) BUT NEVER SILENTLY.  A retirement is a
# decision with a reason — a GGUF the loader cannot read, weights at 4 tps — and the operator
# naming a row deserves that reason before the card is taken.  Measured 2026-11-10 00:53: the
# registry was renumbered at 00:11, `autotune-rows.sh 5` therefore named a DIFFERENT model than
# the plan meant, and the run staged a retired artefact while saying nothing about it.
if [[ "$DERIVED" != 1 ]]
then
    for _r in "${ROWS[@]}"
    do
        _rfile="$_r"
        if [[ "$_r" =~ ^[0-9]+$ ]]
        then
            _rfile="$(awk -F'|' -v n="$_r" '$1 == n {print $3; exit}' "$REGISTRY")"
        fi
        if _rwhy="$(_tac_retired_reason "$_rfile")"
        then
            warn "row '$_r' is RETIRED: ${_rwhy:-no reason recorded}"
            warn "  running it because you named it explicitly; a derived scope needs"
            warn "  TAC_RESUME_INCLUDE_RETIRED=1 to re-add a retired row instead"
        fi
    done
fi
# Image creators named explicitly: refuse before any clean-room/ledger
# spend — this wrapper drives llama.cpp, which cannot load them.
if [[ "$DERIVED" != 1 ]]
then
    for _r in "${ROWS[@]}"
    do
        _rrow=""
        if [[ "$_r" =~ ^[0-9]+$ ]]
        then
            _rrow="$(awk -F'|' -v n="$_r" '$1 == n {print; exit}' "$REGISTRY")"
        else
            _rrow="$(awk -F'|' -v f="$_r" '$3 == f {print; exit}' "$REGISTRY")"
        fi
        [[ -n "$_rrow" ]] || continue
        _rbe="$(cut -d'|' -f15 <<< "$_rrow")"
        _rarch="$(cut -d'|' -f6 <<< "$_rrow")"
        _rname="$(cut -d'|' -f2 <<< "$_rrow")"
        _rfile2="$(cut -d'|' -f3 <<< "$_rrow")"
        if [[ "$_rbe" == "comfyui" ]] \
            || [[ "${_rarch,,}" =~ ^(qwen_image|qwen-image|flux|sdxl|sd3|z_image)$ ]] \
            || [[ "${_rname,,} ${_rfile2,,}" == *qwen-image* ]]
        then
            warn "autotune-rows: row '$_r' (${_rname}) is an image creator"
            warn "  llama autotune cannot load it; use 'model autotune ${_r}'"
            warn "  (ComfyUI image lane). Nothing run, no ledger spent."
            exit 2  # 2 = wrong lane for this row
        fi
    done
fi
if (( ${#ROWS[@]} == 0 )); then
    warn "autotune-rows: no rows selected — nothing to do"
    exit 0
fi

# ── Quiet-fleet gate (2026-11-03) ────────────────────────────────────────────
# A live agent turn and a measurement contend for the same CPU, so a row measured
# alongside one describes the contention rather than the model. autotune-resume.service
# asks this question before it claims a plan; every other caller - a hand-started sweep
# above all - now asks it here. Fail closed: a gate that cannot answer (exit 2) refuses too.
GATE="${AUTOTUNE_QUIET_GATE:-$REPO/bin/autotune-resume-quiet-gate.py}"
if (( FORCE_LIVE_FLEET )); then
    warn "quiet-fleet gate: BYPASSED by --force-live-fleet — the fleet may be live, so the reading may be contended"
elif [[ -n "${AUTOTUNE_QUIET_GATE_PASSED:-}" ]]; then
    warn "quiet-fleet gate: already passed by the resume loop (AUTOTUNE_QUIET_GATE_PASSED=1)"
elif [[ -f "$GATE" ]]; then
    # The gate prints its own verdict (the quiet verdict); rows does not
    # repeat it — two producers printed the same fact twice (2026-12-22).
    if "$GATE" --check; then
        :
    else
        _gate_rc=$?
        {
            echo "autotune-rows: REFUSING — the quiet-fleet gate did not clear (rc=$_gate_rc)."
            echo "  A live agent turn contends for the CPU, so a tps measured beside one"
            echo "  describes the contention, not the model."
            echo "  Re-run when the fleet is idle, or pass --force-live-fleet to override on purpose."
        } >&2
        exit 1
    fi
else
    warn "WARN: quiet-fleet gate not found at $GATE — proceeding UNGATED"
fi

# v17: a log NAME, never a path. `/` in a row would become a separator (ENOENT) and the
# uncapped name is 313 chars (ENAMETOOLONG), so sanitise first and cap each side at 100.
_log_name_part() {
    local s="${1//\//_}"
    printf '%s' "${s:0:100}"
}
LOG="$LOGDIR/autotune-$(date +%Y%m%d-%H%M%S)-rows-$(_log_name_part "${ROWS[0]}")"
LOG+="${ROWS[*]:+_to_$(_log_name_part "${ROWS[-1]}")}.log"
cd "$REPO" || exit 1

# ONE LOG WRITER (v57, defect E): open the log once, append-mode, on fd 3.
# Every log line below pipes through _log_tee onto that single handle, so
# no second buffered writer can interleave mid-word in the file.
exec 3>>"$LOG"
# _log_tee — copy stdin to the terminal and to the one log handle (fd 3).
_log_tee() { tee -a /dev/fd/3; }

{
    echo "=== autotune ${#ROWS[@]} row(s): ${ROWS[*]}"
    echo "=== started $(date -Iseconds)"
    # swallow-ok: the ledger is boot-scoped and absent before the first autotune of a boot; absent means zero cycles, and this only reports it
    echo "=== ledger before: $(cat /dev/shm/autotune-cuda-cycles-* 2>/dev/null || echo 0)"
    # Intended, not asserted: the suspend marker is acquired BELOW this block, and the
    # acquire's own first act logs "suspend: NOT HELD — no marker".  A line that said
    # "held down" here read as a contradiction of that very next line (measured
    # 2026-12-03 10:48:13).
    echo "=== lane to hold down: $LANE   suspend: $SUSPEND"
    echo "=== log: $LOG"
} | _log_tee

if ! _tac_suspend_acquire "$SUSPEND"; then
    _owner_pid="$(_tac_suspend_pid "$SUSPEND")"
    warn "autotune-rows: REFUSING — $SUSPEND is held by a live run (owner pid ${_owner_pid:-unknown})"
    exit 1
fi

# ── PRE-FLIGHT: a spent ledger is not somebody else's problem (v26) ────────
# The batch refuses on exit 4 anyway, but it does so AFTER the clean-room has stood
# down every tenant, watchdog and CI runner — so three runs tonight each tore the box
# down, discovered the same spent ledger, and put it back, measuring nothing.  Reading
# it here means a doomed run costs nothing and the restart it needs is armed at once.
# `CUDA_CYCLE_BUDGET` must match scripts/run-autotune-batch.sh's default (60); the
# ledger file is boot-scoped, named the same way by both.
# swallow-ok: an unreadable boot_id names an "unknown" ledger, which reads 0 and only reports
_boot_id="$(tr -d '-' < /proc/sys/kernel/random/boot_id 2>/dev/null | cut -c1-12)"
# The override is HONOURED: scripts/autotune-model.sh and run-autotune-batch.sh both read
# CUDA_CYCLE_FILE, so a wrapper that computed its own path would report a different ledger
# from the one the batch it launches halts on — and no test could seed one.
_ledger_file="${CUDA_CYCLE_FILE:-/dev/shm/autotune-cuda-cycles-${_boot_id:-unknown}}"
_ledger_now=0
# An absent ledger means zero cycles, its true value before the first run.
if [[ -r "$_ledger_file" ]]; then
    _ledger_now=$(< "$_ledger_file")
fi
[[ "$_ledger_now" =~ ^[0-9]+$ ]] || _ledger_now=0
_cycle_budget="${CUDA_CYCLE_BUDGET:-60}"
[[ "$_cycle_budget" =~ ^[0-9]+$ ]] || _cycle_budget=60
_row_cycles_min="${AUTOTUNE_ROW_CYCLES_MIN:-13}"
[[ "$_row_cycles_min" =~ ^[0-9]+$ ]] || _row_cycles_min=13
# The ESTIMATE a chunk is planned by, distinct from the minimum a row may
# start with: measured rows cost 13-21 cycles (Glimmer 21, before the
# spec-sampling probes), so 20 plans whole rows per boot instead of
# starting a row on the 13-cycle minimum and losing it mid-measure.
# AUTOTUNE_ROW_CYCLES_EST=0 disables chunking (every row starts).
_row_cycles_est="${AUTOTUNE_ROW_CYCLES_EST:-20}"
[[ "$_row_cycles_est" =~ ^[0-9]+$ ]] || _row_cycles_est=20
_cycles_left=$(( _cycle_budget - _ledger_now ))
# _autotune_write_resume_plan <row>... — write the rows the next boot owes,
# one per line, to the plan autotune-resume.service claims.  Same path
# formula as the batch footer, so the two writers cannot disagree.
_autotune_write_resume_plan() {
    (( $# > 0 )) || return 0
    local _plan="${TAC_RESUME_PLAN:-}"
    if [[ -z "$_plan" ]]; then
        _plan="${TAC_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tactical-console}"
        _plan+="/autotune-resume.rows"
    fi
    # swallow-ok: an unwritable state dir is reported by the WARN below, not hidden
    if mkdir -p "$(dirname "$_plan")" 2>/dev/null && printf '%s\n' "$@" > "$_plan"; then
        echo "=== resume plan: ${_plan} ($# row(s) for the next boot)" | _log_tee
        return 0
    fi
    echo "=== WARN: could not write the resume plan ${_plan} — the next boot has nothing to claim" | _log_tee
    return 1
}
if (( _cycles_left < _row_cycles_min )); then
    {
        echo "=== PRE-FLIGHT: the CUDA cycle ledger reads ${_ledger_now} (budget ${_cycle_budget}) —"
        echo "    ${_cycles_left} cycle(s) left, below the ${_row_cycles_min} a row needs minimum."
        echo "    Nothing was stood down and nothing was measured."
        echo "    All ${#ROWS[@]} requested row(s) are deferred to the next boot: ${ROWS[*]}"
    } | _log_tee
    # The plan is written HERE, not only by a batch footer this refusal never
    # reaches: arming the restart without it woke autotune-resume with
    # nothing to claim and the requested rows dropped out of the campaign.
    _autotune_write_resume_plan "${ROWS[@]}"
    _tac_suspend_release "$SUSPEND"
    # NOT `exit 4` here: the arm at the foot of this file is the one place that decides
    # whether a restart is safe (CI workers, the tool's presence, the opt-out), and a
    # second copy of that decision is how the two would drift apart.
    rc=4
else
    _autotune_preflight_ok=1
    # ── CHUNK PLAN: plan whole rows against this boot's remaining cycles ──
    # The batch's per-row gate only asks "can a row start" (the 13-cycle
    # minimum); it cannot ask "does this LIST fit", so a five-row sweep
    # discovered the answer by dying on row four.  Plan here, where the
    # ledger and the whole list are both known: start the rows the
    # estimate fits, defer the rest whole, and say so before anything is
    # stood down.  The deferred rows travel to the batch footer
    # (AUTOTUNE_DEFERRED_ROWS, newline-separated — file names may carry
    # spaces) so its remaining/plan arithmetic includes them; the plan
    # written now carries EVERY requested row, so an early refusal or a
    # kill before the footer still leaves the campaign claimable (the
    # resume loop filters rows already certified).
    _chunk_n="$(_tac_autotune_chunk_rows "$_cycles_left" "$_row_cycles_est" \
        "$_row_cycles_min" "${#ROWS[@]}")"
    [[ "$_chunk_n" =~ ^[0-9]+$ ]] || _chunk_n="${#ROWS[@]}"
    if (( _chunk_n < ${#ROWS[@]} )); then
        _deferred_rows=("${ROWS[@]:_chunk_n}")
        _chunk_rows=("${ROWS[@]:0:_chunk_n}")
        _est_total=$(( ${#ROWS[@]} * _row_cycles_est ))
        _boots="$(_tac_autotune_boots_needed "$_cycles_left" "$_cycle_budget" \
            "$_row_cycles_est" "${#ROWS[@]}")"
        {
            echo "=== CHUNK PLAN: ${#ROWS[@]} row(s) at ~${_row_cycles_est} cycles/row"
            echo "    ~${_est_total} cycles; ${_cycles_left} of ${_cycle_budget} left this boot --"
            echo "    they do not fit one boot (estimated ${_boots} boot(s) for the whole list)."
            echo "    this boot (${#_chunk_rows[@]}): ${_chunk_rows[*]}"
            echo "    deferred to the next boot (${#_deferred_rows[@]}): ${_deferred_rows[*]}"
            echo "    When this chunk ends, the restart arms and autotune-resume claims"
            echo "    the resume plan on the next boot (AUTOTUNE_AUTO_RESTART=0 opts out;"
            echo "    the plan is still written for a hand restart)."
        } | _log_tee
        _autotune_write_resume_plan "${ROWS[@]}"
        AUTOTUNE_DEFERRED_ROWS="$(printf '%s\n' "${_deferred_rows[@]}")"
        export AUTOTUNE_DEFERRED_ROWS
        ROWS=("${_chunk_rows[@]}")
    elif (( _row_cycles_est > _cycles_left && ${#ROWS[@]} == 1 )); then
        echo "=== CHUNK PLAN: one row at ~${_row_cycles_est} cycles estimated," \
             "${_cycles_left} left — it may not finish this boot; if the budget" \
             "halts it, the resume plan carries it to the next boot." | _log_tee
    fi
fi

# ── PRE-FLIGHT: another tenant's lock is not ours to stand down for (v33) ───
# Measured 2026-12-03 10:48-10:50: `model autotune 10 11` read a 6016 MiB hold under a
# 6144 cap, so the census baseline below PASSED while an investigator ingest held
# gpu.lock since 00:13 (pid 4041945).  The clean-room then stopped both census tenants,
# three CI runners, the watchdog timers and the chat lane, switched the fleet model, and
# the batch halted at its own per-row tenancy gate (exit 5) having measured nothing.  The
# baseline judges BYTES; a lock holder that has not allocated yet is invisible to it, so
# the question is asked here, BEFORE anything is stopped.  Same exit as the batch's own
# gate (5): a restart does not remove another tenant, so this is not a re-arm.
if [[ "${_autotune_preflight_ok:-0}" == "1" ]] && _tac_gpu_foreign_owner; then
    _gpu_foreign_holder=""
    # swallow-ok: the recorded pid is diagnostic detail; the refusal below does not depend on it
    _gpu_foreign_holder="$(_tac_gpu_lock_holder 2>/dev/null || true)"
    {
        echo "=== PRE-FLIGHT: GPU owned by another agent's run" \
             "(investigator GPU lock, pid ${_gpu_foreign_holder:-unknown}) —"
        echo "    nothing was stood down and nothing was measured.  This is not a halt a restart fixes;"
        echo "    re-run when the holder exits."
    } | _log_tee
    _tac_suspend_release "$SUSPEND"
    rc=5
    _autotune_preflight_ok=0
fi

# _autotune_wait_ci_idle — wait briefly for CI to clear before the clean-room asks the
# same question and refuses (rc 7) for nothing.
#
# THE PREDICATE IS THE CLEAN-ROOM'S OWN (_tac-bin-lib.sh v50).  This used to count
# `Runner.Worker` processes, which reads 0 the second a job ends, while the clean-room
# treats a Worker_*-utc.log written in the last two minutes as in flight — so the pre-flight
# printed "CI runner idle" and the clean-room refused one line later.  Measured 2026-12-10
# 05:47:51, `model autotune 1`: 105s of waiting, then rc 7 mapped onto exit 5 and no row
# measured.  One predicate, two callers: what this waits for is what the clean-room refuses on.
_autotune_wait_ci_idle() {
    local _rc=0
    _tac_ci_gate || _rc=$?
    if (( _rc == 0 ))
    then
        echo "=== CI gate: idle — proceeding with the clean-room" | _log_tee
    fi
    return "$_rc"
}

if [[ "${_autotune_preflight_ok:-0}" == "1" ]]; then

# ── Clean-room tenants (shared in bin/_tac-bin-lib.sh) ─────────────────────
# Every declared tenant, watchdog, CI runner, and unsupervised CUDA server is stopped
# for the sweep and restored on exit, however it ends.  AUTOTUNE_CLEAN_ROOM=0 opts out.
AUTOTUNE_CLEAN_ROOM="${AUTOTUNE_CLEAN_ROOM:-1}"
export LLM_AUTOTUNE_PHASE_FILE="${LLM_AUTOTUNE_PHASE_FILE:-/tmp/at-phase-$$}"
# The ONE EXIT handler in this file.  Everything that must happen however the script ends goes
# here, chained through _autotune_exit_prologue — never as a second `trap ... EXIT` further
# down, which would replace this one (see the heartbeat below, measured 2026-11-17).
_autotune_exit_prologue() {
    _tac_suspend_release "$SUSPEND"
    _tac_cleanroom_restore
    rm -f "${LLM_AUTOTUNE_PHASE_FILE:-}"
    # swallow-ok: no heartbeat yet on the exits above its start, and one already gone is the state sought
    [[ -z "${_HEARTBEAT_PID:-}" ]] || kill "$_HEARTBEAT_PID" 2>/dev/null
}
trap '_autotune_exit_prologue' EXIT
# ...and when the WRAPPER is the thing signalled, the case block below never runs at all
# (measured 2026-11-03: `pkill -TERM` on this script left the log ending on a probe result,
# with no verdict).  Say it, then exit through the EXIT trap so the hold is still released.
trap '{ echo "=== WRAPPER KILLED by a signal — the rows were NOT measured to a verdict" \
            | _log_tee
        exit 130; }' TERM INT  # 130 = interrupted by TERM/INT
if ! _autotune_wait_ci_idle
then
    echo "=== ABORT: CI is in flight on this box (rc=7) — NOT launching the batch; a row taken" \
         "beside a CI job is CONTENDED and cannot certify.  Nothing was measured." | _log_tee
    exit 7   # 7 = CI in flight; nothing was measured and nothing stood down
fi
# A REFUSAL ALREADY MEASURED ON THIS BOOT COSTS NO LANE CYCLE (card 4e221942).  The drift
# guard runs per ROW, inside autotune-model.sh, i.e. AFTER this clean-room has stood the
# 24 GB lane down — so a repeat attempt on a boot whose drift was already refused cycled the
# lane again for a run that could not measure.  autotune-model records that refusal keyed by
# boot_id; the reader refuses here, before anything is stood down.  A WSL restart changes the
# id, so the entry cannot outlive the condition.  AUTOTUNE_IGNORE_DRIFT_CACHE=1 overrides.
_autotune_cached_drift() {
    local _state="${TAC_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tactical-console}"
    local _cache="${AUTOTUNE_DRIFT_CACHE:-$_state/autotune-vram-drift.cache}"
    local _cached_boot="" _mib="" _boot=""
    [[ "${AUTOTUNE_IGNORE_DRIFT_CACHE:-0}" == "1" ]] && return 0
    [[ -r "$_cache" ]] || return 0
    read -r _cached_boot _mib < "$_cache" || return 0
    # swallow-ok: an unreadable boot id leaves the cache unverifiable, i.e. no cached refusal
    read -r _boot < /proc/sys/kernel/random/boot_id 2>/dev/null || return 0
    [[ -n "$_boot" && "$_cached_boot" == "$_boot" ]] || return 0
    printf '%s %s\n' "$_cached_boot" "$_mib"
}

_drift_state="${TAC_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tactical-console}"
_drift_cache_path="${AUTOTUNE_DRIFT_CACHE:-$_drift_state/autotune-vram-drift.cache}"
_cached_drift="$(_autotune_cached_drift)"
if [[ -n "$_cached_drift" ]]; then
    echo "=== ABORT: this BOOT already refused for VRAM drift (${_cached_drift#* } MiB, card" \
         "4e221942) — the lane was NOT stood down.  Drift does not recover within a boot:" \
         "restart WSL ('wsl --shutdown'), or delete" \
         "$_drift_cache_path" \
         "to measure anyway." | _log_tee
    exit 3   # 3 = adapter degraded (the code the drift guard itself uses)
fi

_cleanroom_rc=0
_tac_cleanroom_enter "$REPO" "$LANE" "$LOG" || _cleanroom_rc=$?
# v49: rc 7 = a CI runner has a job IN FLIGHT.  The enter left it running and released what
# it had held, which is the same standing this batch was in before it started — so the state
# is restored, and the batch waits once for CI to drain and RE-ENTERS, the thing the
# pre-flight above would have done had the job's Worker log not been stale at that moment.
if (( _cleanroom_rc == 7 )) && [[ -z "${_autotune_barred_ci:-}" ]]; then
    _autotune_barred_ci=1
    if ! _autotune_wait_ci_idle
    then
        echo "=== ABORT: CI is STILL in flight after the clean-room refused (rc=7) — nothing was" \
             "measured, and nothing was stood down" | _log_tee
        exit 7   # 7 = CI still in flight after the clean-room's own refusal
    fi
    _cleanroom_rc=0
    _tac_cleanroom_enter "$REPO" "$LANE" "$LOG" || _cleanroom_rc=$?
fi
if (( _cleanroom_rc != 0 )); then
    # The clean-room refused (5 = the GPU is another tenant's, 7 = CI still in flight): it
    # records NO stop and does not switch the fleet on a refusal, so the EXIT trap's restore
    # is a no-op.  The lock can also be taken between the pre-flight above and here, which is
    # why this backstop exists.  rc 7 has its own sentence: "wait for CI" is not "someone
    # else owns the card", and the exit status carries which one it was.
    if (( _cleanroom_rc == 7 )); then
        echo "=== ABORT: a CI job is IN FLIGHT on this box (rc=7) — NOT launching the batch;" \
             "a row beside it would be CONTENDED" | _log_tee
    else
        echo "=== ABORT: the clean-room refused (rc=${_cleanroom_rc}) — NOT launching the batch" \
            | _log_tee
        _cleanroom_rc=5
    fi
    _tac_suspend_release "$SUSPEND"
    rc="$_cleanroom_rc"
fi

# Skipped when the clean-room refused above: the baseline would judge a card another tenant
# owns, and the batch would halt at its own per-row gate after the same tear-down this
# pre-flight exists to prevent.
if (( _cleanroom_rc == 0 )); then

# Require a TRUSTWORTHY baseline before launching the batch — through the SHARED
# verdict (bin/_tac-bin-lib.sh), never a hand-rolled free-VRAM threshold.  The byte
# bound this replaces could not express this box: the guard deliberately spares the
# embedding lane, whose 4094 MiB (driver included) exceeds the 3500 MiB threshold, so
# every batch aborted before its first row (measured 2026-11-05 15:10:18 and again
# 2026-11-04 13:23).  The census mode names the tenants that may be resident and
# caps the whole-card hold; with no census configured it is the exclusive bound it
# always was.  An unreadable card still fails CLOSED.
_baseline_rc=0
_baseline_out="$(_tac_gpu_wait_baseline 90 2)" || _baseline_rc=$?
printf '%s\n' "$_baseline_out" | _log_tee
if (( _baseline_rc != 0 )); then
    _baseline_reason=$(sed -n 's/^reason=//p' <<< "$_baseline_out" | head -1)
    if (( _baseline_rc == 2 )); then
        echo "=== ABORT: LLM_AUTOTUNE_CENSUS is set but LLM_AUTOTUNE_CENSUS_MAX_MIB is not" \
             "a positive integer — a census with no bound is not a gate" | _log_tee
    else
        echo "=== ABORT: the VRAM baseline is not clear (${_baseline_reason:-unknown})" \
             "— NOT launching the batch" | _log_tee
    fi
    exit 1
fi
echo "=== card at start: $(_tac_gpu_used_mib) MiB used" | _log_tee

# LIVE OUTPUT, not log-only (v27).  This line used `>> "$LOG" 2>&1`, so the terminal showed
# nothing at all from here until the batch ended — measured 2026-11-17: after "baseline
# cleared" the operator saw a frozen screen for 30-50 minutes across three rows and
# reasonably asked whether it was stuck.  Every other line in this wrapper tees; this one
# did not.  `tee -a` keeps the log identical (the append-across-runs behaviour the log NAME
# is built for) while showing the row headers, probes and winners as they happen.
#
# _heartbeat — one line a minute on the CONTROLLING TERMINAL while the batch runs.
# It is the answer to a measured complaint: after "baseline cleared" the screen was frozen
# for 30-50 minutes across three rows, and the run looked stuck.  It writes to fd 3, never
# to stdout, so the log keeps its verdict and gains no noise.
# A run with no controlling terminal must simply have no heartbeat: `exec 3<>/dev/tty`
# FAILS without one, and a `2>/dev/null` on `done` cannot swallow that because the redirect
# is evaluated before the command runs (measured 2026-11-17: the loop died with
# "/dev/tty: No such device or address" and rc=1 under a no-tty run).  The guard is here,
# INSIDE the function, so the definition stays top-level and the comment-above rule holds.
_heartbeat() {
    # swallow-ok: no controlling terminal (cron, CI) is the "no heartbeat" answer, not a failure
    exec 3<>/dev/tty 2>/dev/null || return 0
    local _start _now _ledger _pid _phase _pfile
    _pfile="${LLM_AUTOTUNE_PHASE_FILE:-/tmp/at-phase-$$}"
    _start=$(date +%s)
    while :; do
        sleep 60
        _now=$(date +%s)
        # No row in flight yet is an empty pid, which the message simply omits.
        _pid=$(pgrep -f 'scripts/autotune-model\.sh' | head -1)
        # swallow-ok: an absent ledger before the first probe reads as 0, its true value
        _ledger=$(cat /dev/shm/autotune-cuda-cycles-* 2>/dev/null || echo 0)
        _phase=""
        # swallow-ok: an absent phase breadcrumb simply omits the phase label from the heartbeat
        [[ -r "$_pfile" ]] && { IFS= read -r _phase < "$_pfile" 2>/dev/null || _phase=""; }
        printf '    … still running: %dm%02ds elapsed, ledger %s%s%s\n' \
            "$(( (${_now} - ${_start}) / 60 ))" "$(( (${_now} - ${_start}) % 60 ))" \
            "${_ledger}" "${_phase:+, $_phase}" "${_pid:+ (autotune-model pid $_pid)}" >&3
    done
}
# The heartbeat's own streams go to /dev/null; its rows still reach the terminal through
# fd 3, which it opens itself.  Without this the `sleep 60` child inherits fd 1, the EXIT
# handler's `kill` reaps only the subshell, and the orphan holds the CALLER's pipe open —
# measured 2026-12-04: a capturing caller (`subprocess.run(capture_output=True)` in
# tests/test_bench_autotune_safety.py) read a 20 s TimeoutExpired that named nothing, and
# only on a box WITH a controlling terminal, because a tty-less box runs no loop at all.
_heartbeat >/dev/null 2>&1 &
_HEARTBEAT_PID=$!
# The heartbeat must never outlive the batch, however the batch ends.  It CANNOT have its own
# `trap ... EXIT`: that REPLACES the release trap installed above rather than chaining to it,
# so the suspend hold and the clean-room restore would both be silently dropped and the CUDA
# card would stay marked held with every census tenant stopped (measured 2026-11-17; `bash -n`
# is clean and no case saw it).  There is exactly ONE EXIT handler in this file and it owns
# both — see `tests/unit/68-autotune-rows-quiet-gate.bats`, which asserts the count AND that
# the release functions actually run.

bash "$REPO/scripts/run-autotune-batch.sh" "${ROWS[@]}" 2>&1 | _log_tee
rc=${PIPESTATUS[0]}
# swallow-ok: a heartbeat already gone is the state sought, and the EXIT trap stops it again
kill "$_HEARTBEAT_PID" 2>/dev/null || :
fi   # end: the clean-room was entered (a refusal skips the baseline and the batch)
fi   # end: _autotune_preflight_ok (a pre-flight refusal skips the batch, not the arm)

{
    case "$rc" in
        4) echo "=== batch exited 4 (cycle budget spent — one boot's measuring is done)" ;;
        5) echo "=== batch exited 5 (the GPU belongs to another TENANT — not ours to take," \
                "and a restart will not fix it; re-run when the holder exits)" ;;
        3) echo "=== batch exited 3 (row halted with cycle budget UNSPENT —" \
                "inspect halt reason above before rebooting)" ;;
        129|130|137|143)
            # A KILLED run says so.  Without this, a run stopped by an operator (or by the
            # OOM killer) ended on a bare "batch exited N" or, when the WRAPPER itself was
            # signalled, left no verdict line at all — measured 2026-11-03, when `pkill -TERM`
            # ended a row and the log's last line was a probe result.  The distinction that
            # matters: killed is neither "measured" (exit 0) nor "budget spent" (4).
            echo "=== batch KILLED by signal $((rc - 128)) — not a verdict on the rows" ;;
        *) echo "=== batch exited $rc at $(date -Iseconds)" ;;
    esac
    # swallow-ok: the boot-scoped ledger again — an absent file reports zero cycles, which is its true value
    echo "=== ledger after: $(cat /dev/shm/autotune-cuda-cycles-* 2>/dev/null || echo 0)"
    echo "=== log: $LOG"
} | _log_tee

# ── A SPENT LEDGER RESTARTS THE BOX (v26, 2026-11-17) ─────────────────────
# The ledger is boot-scoped, so "this boot's measuring is done" has exactly one
# remedy: the next boot.  Until now nothing did it.  The restart lived only in
# autotune-resume.service, which arms after a halt it can SEE — and a direct
# `model autotune 8 9 11` never tells it, so the box sat at 63/60 and refused three
# runs tonight (20:46, 00:55, and the 13:21 batch) having measured nothing.
#
# It reuses the method this repo already owns rather than a bare `wsl --shutdown`,
# which deadlocks when run inside the distro (bin/wsl-restart.sh's own header).
# THREE gates, and each refuses rather than guesses:
#   * AUTOTUNE_AUTO_RESTART=0 opts out (an operator watching a row run);
#   * a CI job on this box refuses — the restart would kill it, and a killed run is
#     not a cancelled one (the same bound autotune-resume's arm_restart uses);
#   * the tool must be executable.
# The EXIT trap releases the suspend hold and restores the clean-room BEFORE the arm,
# because a restart is a reboot: it ends this process, so the box must be handed back
# first or the lanes would come up under a stale hold.
if (( rc == 4 )); then
    _auto_restart_def=1
    # A SPENT LEDGER ALWAYS ARMS (v33, Wayne 2026-12-12). Until v32 an interactive TTY defaulted
    # this to 0, so a hand-run sweep that was left unattended halted at the budget and NOTHING
    # rebooted: measured 2026-12-12, `model autotune 3 … 18` spent 60/60 at row 6 at 05:23, printed
    # "restart NOT armed: interactive terminal", wrote a 13-row resume plan, and the box sat idle
    # until morning with rows 6-18 undone.  The guard was right about the risk and wrong about the
    # remedy: the wrapper already offers a 10 s cancel popup, so the human has a stop, and a TTY
    # default cannot know whether anyone is still sitting at it.  Opting OUT stays available and
    # explicit (AUTOTUNE_AUTO_RESTART=0).
    #
    # A BUSY QUEUE DELAYS THE RESET, NEVER CANCELS IT (v59, Wayne 2026-12-22: "we should be
    # resetting wsl").  Until v58 a CI job in flight refused the arm outright and handed back a
    # command to type — measured 2026-12-22 15:20 GMT: ledger 57/60, three cycles short of a row,
    # every row deferred to the next boot, and nothing was going to produce that boot.  The
    # sibling autotune-resume.sh already solved this shape (arm_restart: wait, then retry), so
    # this waits for the queue and, if it is still busy at the bound, ARMS ON A TIMER: the reset
    # lands when the queue drains, and no running job is cut in half.
    _arm_now=1
    if [[ "${AUTOTUNE_AUTO_RESTART:-$_auto_restart_def}" != "1" ]]; then
        _arm_now=0
        echo "=== restart NOT armed: AUTOTUNE_AUTO_RESTART=0 (spent ledger; restart by hand)" | _log_tee
    # -x is the right test for an absolute path; `command -v` only finds things on PATH,
    # and this is a full path by default — requiring BOTH failed the arm even when the
    # tool was present (measured 2026-11-17: "restart FAILED to arm" with wsl-restart.sh
    # executable at the default path).
    elif [[ ! -x "$RESTART_TOOL" ]]; then
        _arm_now=0
        echo "=== restart NOT armed: $RESTART_TOOL is not executable — restart WSL by hand" | _log_tee
    elif _tac_cleanroom_runners_in_flight; then
        _ci_bound="${AUTOTUNE_CI_WAIT_S:-900}"
        [[ "$_ci_bound" =~ ^[0-9]+$ ]] || _ci_bound=900
        _msg="=== spent ledger: a CI job is in flight — waiting up to ${_ci_bound}s"
        _msg+=" for the queue to clear, then arming"
        echo "$_msg" | _log_tee
        _ci_poll="${AUTOTUNE_CI_POLL_S:-15}"
        [[ "$_ci_poll" =~ ^[0-9]+$ ]] && (( _ci_poll > 0 )) || _ci_poll=15
        _waited=0
        while (( _waited < _ci_bound )) && _tac_cleanroom_runners_in_flight
        do
            sleep "$_ci_poll" # intentional-sleep: the queue's own tail; _ci_bound is the gate, not this step
            _waited=$(( _waited + _ci_poll ))
            # a silent 15-minute wait is indistinguishable from a hang; say the clock is moving
            echo "=== spent ledger: CI job still in flight (${_waited}s of ${_ci_bound}s waited)" | _log_tee
        done
        if _tac_cleanroom_runners_in_flight
        then
            _arm_now=0
            _retry_s="${AUTOTUNE_RESTART_RETRY_S:-900}"
            [[ "$_retry_s" =~ ^[0-9]+$ ]] || _retry_s=900
            _msg="=== restart DEFERRED: the queue is still busy after ${_waited}s"
            _msg+=" — arming it on a ${_retry_s}s timer"
            echo "$_msg" | _log_tee
            _clear_restart_arm_unit
            systemd-run --user --on-active="${_retry_s}s" --unit=autotune-restart-arm --collect \
                --setenv="AUTOTUNE_CI_WAIT_S=$_ci_bound" --setenv="AUTOTUNE_CI_POLL_S=$_ci_poll" \
                --setenv="AUTOTUNE_RESTART_RETRY_S=$_retry_s" \
                --setenv="AUTOTUNE_RESTART_DELAY=${AUTOTUNE_RESTART_DELAY:-3}" \
                ${TAC_RESUME_RESTART_TOOL:+--setenv="TAC_RESUME_RESTART_TOOL=$TAC_RESUME_RESTART_TOOL"} \
                ${TAC_HARNESS_ORIG_REPO:+--setenv="TAC_HARNESS_ORIG_REPO=$TAC_HARNESS_ORIG_REPO"} \
                "${TAC_HARNESS_ORIG_REPO:-$REPO}/bin/autotune-rows.sh" --deferred-restart-arm 2>&1 | _log_tee
            if (( PIPESTATUS[0] == 0 )); then
                _msg="=== restart ARMED (deferred ${_retry_s}s as autotune-restart-arm)"
                _msg+=" — the next boot resumes the remainder"
                echo "$_msg" | _log_tee
            else
                echo "=== restart FAILED to schedule — restart WSL by hand: $RESTART_TOOL --restart" | _log_tee
            fi
        fi
    fi
    if (( _arm_now )); then
        # swallow-ok: a failed release must not block the reboot; the EXIT trap releases again
        _tac_suspend_release "$SUSPEND" 2>/dev/null || true
        _tac_cleanroom_restore
        echo "=== spent ledger: arming a WSL restart (the next boot resumes the remainder)" | _log_tee
        "$RESTART_TOOL" --restart --delay "${AUTOTUNE_RESTART_DELAY:-3}" 2>&1 | _log_tee
        if (( PIPESTATUS[0] == 0 )); then
            echo "=== restart ARMED via $RESTART_TOOL" | _log_tee
        else
            echo "=== restart FAILED to arm (see log) — restart WSL by hand" | _log_tee
        fi
    fi
fi
exit "$rc"

# end of file
