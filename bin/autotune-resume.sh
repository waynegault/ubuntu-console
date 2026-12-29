#!/usr/bin/env bash
# autotune-resume.sh - re-arm the autotune remainder after a WSL restart, and KEEP
# the campaign running until the rows are certified.
#
# WHY THIS EXISTS.  A restart ends everything in the distro.  Measured 2026-10-15:
# the running chunk is a child of the Qwen session's cli.js pair, which is itself a
# child of the VS Code window's extension host - so it dies with the CLIENT, never
# mind `wsl --shutdown`.  This is the re-arm, shipped as a systemd USER unit so that
# it is not a child of any window: systemd/autotune-resume.service.
#
# THE LOOP (v2, Wayne 2026-10-15).  v1 SURVIVED a restart but never caused one: it
# `exec`d the chunk, so the script died with it, and nothing re-derived the plan or
# armed a second restart.  Measured that night: a peer's ONE-SHOT restart fired at
# 07:30, the unit claimed its 13-row plan, the chunk ran to the cycle-budget halt at
# 08:41, and the campaign then STOPPED with 11 rows left - because the only product
# of a halt was a printed suggestion.  Now the chunk runs as a CHILD, its exit code
# is read, and a BUDGET halt that made progress re-derives the plan and arms the next
# restart, so the remainder is worked through unattended.
#
# THE PLAN IS THE GATE.  The scope is an owner decision (2026-10-13: the uncertified
# rows plus the flagged family, by MODEL FILE NAME), so `--plan` writes it to a plan
# file where it can be READ before it is trusted, rather than being re-derived
# silently at every boot.  With no plan this exits 0 and says so: a boot does
# nothing, loudly.
#
# THE PLAN IS CLAIMED ONCE, AND THE CLAIM IS THE RESUME MARKER.  Before the run the plan
# is copied to the log home and moved aside (not deleted), so a boot loop cannot re-tune
# rows it already has.  The claim is RETIRED (`<claim>.retired`) the moment the chunk's
# exit code has been read and acted on, so a claim still UNRETIRED means this boot never
# heard how its chunk ended - a restart in the middle, not a campaign that finished.
# Measured 2026-10-15 14:34:58 BST: the chunk was killed by a teardown SIGTERM, the plan
# had already been claimed and moved aside, and the next boot read "no plan ... nothing to
# resume" with 8 rows left UNMEASURED - the campaign died without saying so.  v3 closes
# that: a boot that finds an unretired claim re-derives the remainder and resumes it, and
# prints the claim it recovered from.
#
# FOUR STOPS KEEP THAT FROM BEING A REBOOT LOOP.  A boot that did not SHRINK the
# remainder; a remainder that is empty; a CI job executing on THIS box (a restart
# cancels it, and a cancelled run leaves main red here); and a cap on consecutive
# automatic restarts.  Each is a line in continue_after(), not an accident.
#
# THE ENTRY POINT IS bin/autotune-rows.sh, never scripts/run-autotune-batch.sh: only
# the wrapper takes the box lock (bin/heavy-job) and holds the CUDA lane down for the
# whole run.  This script inherits that serialisation rather than adding a second one.
#
# USAGE
#   autotune-resume.sh --plan      derive the remainder and write the plan
#   autotune-resume.sh             execute the plan, then continue the campaign
#   autotune-resume.sh --status    the plan, the ledger, the chunk, and the loop
#   autotune-resume.sh --ensure-armed  re-arm a restart whose fire never rebooted us
#   autotune-resume.sh --help | --version
#
# EXIT CODES
#   exit 0 = nothing to do, the campaign finished, or it continues (a restart armed);
#            for --ensure-armed, a busy instance lock is also 0 (campaign moving)
#   exit 1 = a plan exists but nothing in it is runnable, or the entry point is missing
#   exit 2 = a bad argument
#   exit 3 = the chunk stopped for the ADAPTER with the budget unspent (propagated)
#   exit 4 = the campaign PAUSED: it will not resume by itself (the auto-restart cap, a CI job
#            that will not drain, or a plan that cannot be written).  v7: a spent cycle budget is
#            NO LONGER a pause on its own - the loop keeps going while rows are owed.
#
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 45
#   v45 (2026-12-29): exclude Fermion (.weights, backend=fermion) rows in
#     derive_rows and scope_rows (mirroring basalt and comfyui).
#   v44 (2026-12-28): derive_rows and scope_rows now hold back COMFYUI IMAGE CREATORS.
#     Measured 2026-12-27: the plan owed Qwen-Image-2.1-Turbo-Q8_0 (backend comfyui, arch
#     qwen_image) on every derivation.  The chunk refuses that row by DESIGN (autotune-rows.sh
#     541: "llama autotune cannot load it; use 'model autotune'") and exits 2, which the loop
#     reads as EXIT_PAUSED -- so the unit failed, 1 row still owed, and the NEXT derivation
#     produced the same row.  A unit that fails its way through an unbounded loop is not
#     waiting for a human, it is asking an unanswerable question once per boot, and
#     failed-user-units counts it every time.  The predicate is the chunk's OWN (backend
#     comfyui, the image arch set, or 'qwen-image' in the name/question), mirrored here so
#     the plan cannot contain what the chunk will refuse.  A filter at derivation is the
#     only place that helps: the chunk's refusal is correct and must not be relaxed.
#   v43 (2026-12-27): collapse 2-line swallow-ok marker onto single line above pgrep -cf.
#   v42 (2026-12-26): --ensure-armed on a busy instance lock is rc 0:
#     the holder IS the campaign moving, so the keeper unit must not
#     read failed for expected state (audit batch A).  Run/--plan keep
#     the named EXIT_PAUSED refusal; flock missing/unopenable still
#     pauses every mode.  The keeper README's installed claim is
#     corrected in the same change (timer not enabled on the ASUS).
#   v41 (2026-12-23): P1 locking.  Mutating modes (--plan, run,
#     --ensure-armed) serialise on a non-blocking flock
#     ("$STATE_DIR/autotune-resume.lock") with a named refusal
#     (EXIT_PAUSED): two instances could both claim/re-derive/arm.
#     write_plan and the narrow rewrite are tmp+rename, so a restart
#     mid-write cannot leave a torn plan.  apply_indicative_cap takes
#     the shared registry flock ("<registry>.lock", the 11a protocol)
#     across its read->rewrite->mv, with its temp beside the registry.
#     Claim stamps carry the pid, so two claims in one second cannot
#     overwrite each other.
#   v39 (2026-12-20): Basalt packs excluded from derive/scope — a plan
#     naming row 6 made autotune-rows refuse the whole chunk (F5).
#   v38 (2026-12-16): a STORED PLAN is narrowed before it replays.
#     Measured: row 4 was in the plan as untuned when a run started at 15:23; it certified during
#     that run in 10 cycles; the stored plan still named it, so the replay at 15:50 re-ran the
#     same model by file name for 15 more cycles and failed.  `derive_rows` would never have
#     selected it (`autotuned=yes`, certified, p2_tps not above tps) — `run_plan` replayed the
#     plan as written (`if [[ ! -f "$PLAN" ]]` …) and never asked.
#     `narrow_plan_to_owed` now applies derive_rows' own terminal-state rule to the rows a plan
#     already carries: `unacceptable` is done, `indicative` is owed, `yes`/`slow` is done unless
#     p2 outranks tps.  A NUMBER resolves to its file name once, exactly as the row loop does.
#     A registry that cannot be read KEEPS the row — keeping it re-measures one row, dropping it
#     loses work silently.  A plan that empties is removed and said so, so the campaign reports
#     complete instead of handing an empty list to the entry point.
#   v37 (2026-12-10): pause cleanly on transient contention refusals (`rc=7` CI in flight and
#     `rc=5` foreign tenant) in `continue_after` BEFORE `apply_indicative_cap` so unmeasured
#     contention never burns the indicative retry cap (and `rc=7` schedules retry); export
#     `AUTOTUNE_AUTO_RESTART=0` alongside `AUTOTUNE_QUIET_GATE_PASSED=1` so `autotune-resume.sh`
#     keeps ownership of restart decisions.
#   v36 (2026-12-04): the row reads follow gguf_ctx (8) — ctx 9, tps 18, autotuned 19,
#     p2_tps 26, meas_state 45 — so a pre-gguf_ctx registry is not read one field off.
#     Carries a peer lane's plan-row resolution: a NUMERIC plan row resolves to its file
#     NAME once before the existence test, and an unresolvable number is a NAMED refusal
#     rather than a quiet drop.  That hunk is theirs; it is disclosed here, not folded.
#   v35 (2026-11-19): derive_rows() treats autotuned=slow (when meas_state != indicative) and
#   meas_state=unacceptable as terminal states, matching bin/autotune-rows.sh,
#   scripts/run-autotune-batch.sh, and scope_rows().  Fixes multi-boot re-tuning loops on
#   below-floor models that already certified meas_state=certified.
#   v33 (2026-11-06): PROGRESS IS A VERDICT, NOT A SHRINK.  The v32 guard compared the OWED
#   count before and after, which a CAP can shrink: measured at 13:45, the plan went 8 -> 7 when
#   apply_indicative_cap capped GLM-5.3 out, "progress" was declared, a restart was armed for
#   13:48 - and the box rebooted to re-run rows whose loader could not read the GGUF anyway.
#   The guard now compares certified_count() (registry field 44), the only exit that means a row
#   was MEASURED.  Also removes an orphaned line the v31 edit left in arm_restart, which the
#   journal caught at 13:45:34 as "line 856: 1: command not found".
#   v32 (2026-11-06, Wayne): a boot that measured NOTHING and did not halt on the budget
#   no longer arms a restart.  Measured that day: a pre-flight ABORT (rc=1, the census cap
#   was below the real tenant hold) armed a restart for 13:27 that would have re-run the
#   identical abort.  v7 retrying rows that were MEASURED and stayed indicative (rc=4) is
#   untouched: that path spent its budget, this one never started.
#   v31 (2026-11-06, Wayne): the arm cap is UNLIMITED by default.  The count was never
#   a stop (it reset itself and continued), but it read as one and printed a bogus
#   denominator.  The guard that matters is progress: a boot that does not shrink
#   the remainder stops the loop.  TAC_RESUME_ARM_MAX>0 re-imposes a ceiling.
#   v30 (2026-11-04): the tombstone's two stderr writes and two uncommented helpers reworked for the
#   count-ratchet at source: all_rows is split out, plan_rows is a silent filter, and plan_retired
#   prints the hold-out report on stdout (10.7 and 9.5), rather than re-baselining the counters.
#   v29 (2026-11-04): an EMPTY remainder now REMOVES a stale plan.  With both retired rows tombstoned
#   the derivation returned nothing while the previous plan still listed the archived 70B, so the
#   wrapper reported convergence and left a claimable plan naming a row it no longer owed.
#   v28 (2026-11-04): a durable TOMBSTONE, applied inside plan_rows.  A retired row was coming back
#   one boot after it was held out — a hand-written 3-row plan survived exactly one claim before the
#   re-plan re-added the 88 GiB Flash-Next row.  $STATE_DIR/autotune-retired.rows now names retired
#   model files with an optional reason, every derivation filters through it, and the log names what
#   was held out and why.  TAC_RESUME_INCLUDE_RETIRED=1 is the explicit override.
#   v27 (2026-11-03): the chunk is handed AUTOTUNE_QUIET_GATE_PASSED=1. The entry point now asks
#   the quiet-fleet gate itself, and this loop is the path that already asked it - one question,
#   one answer, instead of a second probe that could refuse a chunk the arm had just approved.
#   v26 (2026-11-01): resolve the host profile (source 01-constants.sh) so the
#   registry, model dir and autotune-log dir are THIS box's, not the generic ~/.llm /
#   /mnt/m defaults.  REGISTRY / MODEL_DIR / LOGDIR now fall back to the profile's
#   LLM_REGISTRY / LLAMA_MODEL_DIR / LLM_STATE_DIR.
#   v25 (2026-11-01): derive_rows skips embedding models (arch field 6 contains
#   "embedding") — they have no generation to measure, so the plan never owes them a run.
#   v23 (2026-10-20): v22 polish, from a self-review.  The empty-plan message said "every row is
#   certified and unflagged", which became FALSE once `unacceptable` existed as a terminal state;
#   it now says "certified or terminal".  And the streak-file write is checked: a failed write
#   names itself instead of silently freezing the count for a boot.
#   v22 (2026-10-20): A ROW THAT KEEPS FAILING THE DRIFT GATE IS TERMINAL AFTER A FEW BOOTS.
#   Measured 2026-10-20: row 24 was re-measured 17 times in seven hours - every attempt saved
#   ~25 tps at ctx 36,864 and every one was stamped indicative at 38-67 % drift against the
#   25 % bound, because the card sat at 85-89 C against its 75 C target and the driver held
#   735 MHz.  The 2026-10-16 retry rule was never meant to be a treadmill: apply_indicative_cap
#   counts consecutive owed measurements per row and, at INDICATIVE_CAP (3), rewrites
#   meas_state to `unacceptable` and says so.  derive_rows and scope_rows treat that as
#   TERMINAL (the row keeps its numbers; the campaign stops paying for a gate the box cannot
#   pass).  Only rows in the CURRENT PLAN are counted, so indicative rows outside the agreed
#   scope are never marked.
#   v21 (2026-10-19): THE SIX UNCERTIFIED ROWS ARE OWED WORK.  Wayne, verbatim: "i want thos 6
#   autotuned" - the five rows reading meas_state=indicative plus MemSFT, whose measurement is
#   EMPTY.  derive_rows now selects an `indicative` row by state; MemSFT is selected BY NAME via
#   NEW_QUANTS (an EMPTY state predates the provenance columns and is not owed on its own).  The
#   park added 2026-10-15 is LIFTED (PARKED_ROWS is empty, machinery kept), accepting the measured
#   cost: MemSFT may spend ~20 of a boot's 60 cycles inside its filled-cache descent and still not
#   clear its floor.  That is the deliberate trade - never measured was the worse outcome.
#   v19 (2026-10-18): the v18 pattern is WRAPPED so no line exceeds the §18.3 120-char bound.
#   v18 (2026-10-18): A CHUNK MUST BE AN INVOCATION, NOT A MENTION.  Measured 23:37: pid 435033
#   was `shellcheck -s bash -x … <files>` from the CI lint job; the file list names
#   `bin/autotune-rows.sh`, and `pgrep -f` matches anywhere in the command line, so the lint read
#   as a LIVE CHUNK.  A phantom chunk makes the loop believe a row is measuring (it can skip its
#   CI gate and its claim), and made the quiet-box supervisor hold for minutes on nothing.
#   CHUNK_PATTERN is now anchored to argv[0]: an interpreter followed by the script, or the
#   script itself.  Real invocations still match; a process that merely names the file does not.
#   v17 (2026-10-18): AN EXHAUSTED CI WAIT ARMS A BOUNDED RETRY INSTEAD OF STOPPING.
#   Wayne's ruling, option (b).  Measured the same evening: the chunk ended 20:19:24, the arm
#   waited its 900 s and at 20:34:26 PAUSED because a CI job was executing - while the run
#   that mattered had ended at 20:34:15, nine seconds before the deadline, and a second run
#   held the queue to 20:45:35.  A PAUSE is a dead end (the unit is oneshot and nothing
#   re-enters it), so the box sat idle until a hand re-arm at 21:38.  Both exhaustion sites -
#   the arm and the pre-claim chunk gate - now call schedule_retry, which arms a transient
#   systemd timer that starts this unit again after RETRY_DELAY_S, bounded by RETRY_MAX so a
#   permanently busy queue ends in a named stop.  The budget resets when a chunk starts.
#   v15 (2026-10-18): THE WARNING STOPPED BEING PART OF THE COUNT.  Measured after the 14:17
#   restart: the unit's PATH is the systemd default (no `~/.local/bin`), so `gh` is not found,
#   the queued probe fails, and `ci_workers` printed "WARN …\n0" — the caller's numeric test then
#   failed on EVERY poll and `wait_for_ci_clear` slept for 55 minutes with a clear queue, holding
#   the whole campaign.  The count is now the only thing on stdout, and the warning is printed by
#   `wait_for_ci_clear` once, where its stdout is not captured.  Also: `gh` genuinely is not on
#   that PATH, so the queued half is inert INSIDE the unit until the unit's PATH or the probe's
#   own resolution is fixed — the local-worker half still gates, which is the safe fallback v13
#   promised.
#   v14 (2026-10-18): two defects in v13's own queued probe, both found by running it.
#   (1) `gh run list` prints `[]` when nothing is queued, so `grep -o databaseId` exits 1 — and
#   under `pipefail` that turned a CLEAR answer into a reported failure ("probe unavailable")
#   while the count it printed was 0.  The count is now guarded on the key being present, so
#   "none queued" is a successful zero.  (2) The failure reason was assigned inside
#   `$(ci_queued_runs)` — a SUBSHELL — so it never reached the caller and the WARN read
#   "(no detail)"; the probe now PRINTS the reason and the caller captures it.  Neither defect
#   could make the gate unsafe (the local count still gated), but both made it lie about why.
#   v13 (2026-10-18): THE CI GATE SEES A RUN THAT IS QUEUED, AND REQUIRES THE BOX TO STAY CLEAR.
#   Measured the same day: the gate read 0 CI jobs at 12:03:37 and a job started at 12:03:38, one
#   second later, so the chunk claimed a contended box and measured two rows at 0.9 cycles/min
#   instead of 3.05.  Two changes, option A of Wayne's ruling: (1) `ci_queued_runs` asks GitHub
#   for QUEUED + IN PROGRESS runs, so a push is visible within seconds rather than only when the
#   runner picks the job up; it degrades to the local count and SAYS SO once per boot when the
#   probe cannot answer, because "unknown" must not read as busy or a network-less box would never
#   claim a plan; (2) `wait_for_ci_clear` needs CI_SETTLE_POLLS (2) CONSECUTIVE zeros — a single
#   zero is a sample, and the gap between two jobs is exactly what it looked like.  Both counts
#   have their own seams (`TAC_RESUME_CI_QUEUED_CMD`, `TAC_RESUME_CI_LOCAL_CMD`) so a test pins
#   them rather than letting a foreign Runner.Worker decide the answer.
#   v12 (2026-10-18): THE CAP NO LONGER PARKS A CAMPAIGN THAT STILL OWES ROWS.  Wayne's ruling,
#   option b: the 8-restart cap bounds restarts WITHIN a campaign; it is not a reason to leave
#   work and a GPU idle.  Measured the same night — the loop stopped at 06:16:29 with 2 rows owed
#   and 8/8 used, and the box sat idle for 4 h 41 m because that stop existed only in the journal.
#   At the cap with rows owed, arm_restart now RESETS THE COUNTER FILE (via reset_restart_count,
#   the same path `--plan` uses — never a re-plan, which would re-derive the scope from the
#   registry) and arms, logging the figure it replaced so a runaway arm loop stays visible.
#   v11 (2026-10-17): the ARM's refusal NAMES its bound ("arm bound 900s").  The proof that the
#   arm and the chunk consult different bounds could not distinguish them while both refusals
#   read identically; with the value in the message, a live run (chunk bound 0, arm bound 5, CI
#   busy only at the arm) printed "arm bound 5s" and settled which constant is used.  No
#   behaviour change — this is the probe's own hook made permanent.
#   v10 (2026-10-17): A SIGNAL MUST NOT LOSE THE ARM SILENTLY, AND THE ARM GETS ITS OWN BOUND.
#   Measured the same day: the unit was SIGTERMed (`code=killed, status=15/TERM`) at 14:07:50,
#   seventeen minutes into `arm_restart`'s CI wait, and the campaign then sat IDLE for three
#   hours — the plan was intact, nothing was armed, and nothing re-armed it.  Two changes.
#   (a) `ARM_CI_WAIT_S` (900 s) bounds the ARM's CI wait separately from the CHUNK's
#   `CI_WAIT_S` (18000 s, raised in v9 because a chunk gate must outlast a CI RUN): the arm is
#   the last step of a oneshot in the boot transaction, so a five-hour sleep there is exposure,
#   not patience — it now lands promptly or declines loudly.  (b) `run_plan` installs TERM/INT
#   traps that name the signal, state that the plan is left in place and NO restart was armed,
#   and print the exact `--restart --delay` command to re-arm by hand; the next boot resumes
#   either way.  The trap cannot identify the SENDER, so the next occurrence still needs a look —
#   it will no longer be a bare `status=15/TERM` found three hours later.
#   v9 (2026-10-17): THE CI-DRAIN BOUND MUST OUTLAST A CI RUN.  Wayne's ruling the same day, choosing
#   (a): raise the bound rather than add a watcher.  `CI_WAIT_S` was 900 s, so a single
#   `systemctl start` could never outlive a drain - the unit paused on the wait's expiry (measured
#   01:07 BST: a CI run outlasted it and the loop paused with the plan intact), which is what made
#   "resume when the runner drains" a manual step needing a hand-written watcher.  It is now
#   18000 s (5 h): it outlasts a CI run and still sits under the unit's `TimeoutStartSec=21600`,
#   so systemd cannot kill the wait.  A versioned watcher was considered and REJECTED for now
#   (he keeps it in reserve, verbatim: "if drains routinely outlast a 5-hour bound, a timer is the
#   tracked artifact I'd want, not a script") - a watcher is NOT self-starting, so closing the gap
#   with one would have needed a systemd timer to launch it, which is more machinery than the bound.
#   v8 (2026-10-17): THE MEASUREMENT OPENS THE CI GATE ITSELF.  `wait_for_ci_clear` guarded only
#   `arm_restart`, so the chunk ran regardless of a CI job and the rows it measured were taken under
#   load - the outcome Wayne's rule forbids ("do not re-arm any measurement while a CI worker is
#   alive"), and the reason a re-certification needs a quiet box.  Measured 2026-10-17: a resumed
#   chunk was measuring while `/home/wayne/actions-runner-console/bin/Runner.Worker spawnclient` was
#   live, AND `--status` reported `CI jobs on this box: 1` in the same minute - the gate's own probe
#   already knew, and only the ARMING path consulted it.  The chunk now waits on the same bounded
#   helper (same `CI_WAIT_S`, same seam) before CLAIMING the plan, and an exhausted wait PAUSES
#   (exit 4) with the plan left in place, so a later boot or start resumes it unchanged.
#   v7 (2026-10-16): THE LOOP KEEPS GOING WHILE ROWS ARE OWED - it no longer stalls on a boot that
#   did not shrink the remainder, and a stop no longer CONSUMES the plan.  Wayne, verbatim: "i want
#   autotune to be much smoother than this!"  Two defects, both measured.  (a) `continue_after`
#   advanced only on the exit-4 budget halt AND only when the re-derived remainder SHRANK - which
#   contradicted his own ruling that the INDICATIVE rows stay in the SCOPE and are RETRIED: a boot
#   that retried them and certified nothing shrank nothing, so the loop PAUSED (measured 18:45: a
#   full 64-cycle boot, then ActiveState=failed with nothing armed, plan none, 11 rows still owed).
#   The stop is now the EMPTY remainder; the remaining guards are the 8-restart cap and
#   arm_restart's bounded wait for a CI job to drain, both of which still bound the retries.  (b) The
#   non-continuing paths returned BEFORE `write_plan`, so a pause left `plan: none` - a later boot
#   then read "nothing to resume" and the campaign could not restart without a HAND re-plan.  Every
#   stop now writes the remainder back first.  The ADAPTER stall (exit 3) is still a stop - the
#   budget was not the reason, so a person looks - but it too leaves a resumable plan.
#   v6 (2026-10-16): a durable SCOPE, and a certified NEW QUANT stops being pinned.  Two measured
#   defects, one fix each.  (a) A hand-written plan lasted exactly ONE boot: every registry row reads
#   `autotuned=yes`, so `derive_rows` selects nothing and `continue_after` -> `write_plan` re-derived
#   the plan down to the two ruled NEW QUANTs, dropping the EMPTY `meas_state` rows one boot after they
#   were added by hand (measured 2026-10-16: the 09:08 and 10:31 boots each claimed a 15-row hand-written
#   plan; the 09:42 and 11:52 boots claimed 2).  `SCOPE` (autotune-resume.scope.rows) is an owner-written
#   list that `plan_rows()` unions into the remainder and that survives every re-derivation - a row the
#   registry now reports as `certified` drops out of it, so the plan still SHRINKS and the loop still arms.
#   (b) The NEW_QUANTS branch pinned `law-chat-Q2_K` and `Spark-X2.5-4B` into EVERY derivation by name, so
#   each boot re-measured two rows that were already certified (~40 of a boot's 60 cycles); the branch now
#   also requires the row's `meas_state` (field 44) to be other than `certified`.  VERSION 4.0.0 -> 4.1.0.
#   v5 (2026-10-15): CHUNK_PATTERN is overridable (TAC_RESUME_CHUNK_PATTERN).  The full unit
#   run caught the defect this closes: `pgrep -f` matches any process whose argv CONTAINS the
#   pattern, so a foreign waiter carrying the word `run-autotune-batch` made --status report a
#   live chunk and turned three cases' expectations into someone else's state.  The suite now
#   pins what counts as a chunk, so no foreign process can decide a case.
#   v4 (2026-10-15): a claim is "cut off" only when NO chunk is running.  Measured 23:37 on the
#   boot that certified law-chat: --status printed "UNREPORTED previous run ... its chunk was
#   cut off" on the SAME screen as "a chunk IS live", because a claim stays unretired for the
#   whole duration of its run.  Both the recovery and the report now consult the process table,
#   so a second run can no longer start beside a live one either.
#   v3 (2026-10-15): an UNRETIRED claim now RESUMES the campaign.  A restart that killed the
#   chunk (measured 14:34:58 BST, 8 rows left) used to leave no plan and no recovery, so the
#   next boot read "nothing to resume" and the campaign died without saying so.  The claim is
#   retired as soon as the entry point's exit code has been read, and a boot that finds one
#   still unretired re-derives the remainder and continues; --status surfaces it.
#   v2 (2026-10-15): the chunk runs as a CHILD so its exit code can be read; a budget halt
#   that shrank the remainder re-derives the plan and arms the restart (four stops, cap 8).
VERSION="4.3.0"

set -uo pipefail

EXIT_FAILED=1  # a plan exists but cannot be run, or its entry point is missing
EXIT_USAGE=2   # the caller asked for something this script cannot do
EXIT_ADAPTER=3 # the chunk stalled with the cycle budget UNSPENT: a person looks
# v7: EXIT_BUDGET is GONE.  The loop no longer branches on the chunk's exit 4 (the spent cycle
# budget) - it continues while rows are owed - so the constant had no reader and shellcheck said
# so (SC2034).  The VALUE still matters: it is what the chunk returns, and the Module Version note
# above records it.  EXIT_PAUSED keeps that value for the paths that genuinely stop.
EXIT_PAUSED=4  # the campaign PAUSED: the cap, a CI job that will not drain, or an unwritable plan
LOCK_BUSY=5    # INTERNAL only, never an exit code: acquire_resume_lock found a live holder;
               # main() translates it per mode (keeper 0, run/--plan EXIT_PAUSED)
# The CHUNK exit 4 is the cycle-budget halt (autotune-rows.sh owns that code): the one
# non-zero exit that means "this boot spent its measuring budget" rather than "this boot
# could not start".  See the no-progress guard in continue_after.
CHUNK_BUDGET=4

REPO="${REPO:-/home/wayne/github-wsl/ubuntu-console}"
# Resolve the host profile so the registry, store and lane are THIS box's (01-constants
# exports LLM_REGISTRY / LLM_STATE_DIR / LLAMA_MODEL_DIR from the profile).
# shellcheck source=01-constants.sh
source "$REPO/scripts/01-constants.sh"
REGISTRY="${TAC_RESUME_REGISTRY:-${LLM_REGISTRY:-$HOME/.llm/models.conf}}"
MODEL_DIR="${TAC_RESUME_MODEL_DIR:-${LLAMA_MODEL_DIR:-/mnt/m/active}}"
STATE_DIR="${TAC_RESUME_STATE_DIR:-${TAC_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tactical-console}}"
LOGDIR="${TAC_RESUME_LOGDIR:-${LLM_STATE_DIR:-$HOME/.llm}/autotune-logs}"
ENTRY="${TAC_RESUME_ENTRY:-$REPO/bin/autotune-rows.sh}"
PLAN="${TAC_RESUME_PLAN:-$STATE_DIR/autotune-resume.rows}"
# The owner-written SCOPE, if present (v6): rows that must be measured every boot REGARDLESS of what
# the derivation says, because the derivation answers "what is the REGISTRY owed?" and - with every
# registry row reading `autotuned=yes` - answers it with nothing.  One model file name per line, in
# the order it should be measured; PARKED_ROWS still wins, and a row the registry now reports as
# `certified` is dropped so the plan keeps shrinking.  This is what carries a hand-written plan past
# the first boot.
SCOPE="${TAC_RESUME_SCOPE:-$STATE_DIR/autotune-resume.scope.rows}"
# The owner-written TOMBSTONE (v28): rows RETIRED from the campaign — a wrong artefact, a model that
# cannot fit this box — which are NOT owed and must not be re-derived.  It lives beside the plan but
# outlives it on purpose: the plan is regenerated on every boot, so a hold-out that exists only in
# the plan is re-added by the next derivation (measured 2026-11-04: a hand-written 3-row plan lasted
# exactly one claim before the re-plan put the 88 GiB row back, and every claim since carried four).
# One model file per line, optional `|<reason>`; `#` starts a comment; blank lines ignored.
# Re-including a retired row takes TAC_RESUME_INCLUDE_RETIRED=1, and the log says so.
RETIRED="${TAC_RESUME_RETIRED:-$STATE_DIR/autotune-retired.rows}"
RESTART_TOOL="${TAC_RESUME_RESTART_TOOL:-$REPO/bin/wsl-restart.sh}"

# The loop's knobs, all overridable so a test drives them without touching Windows.
# 0 = UNLIMITED (Wayne, 2026-11-06: "do as many as required to autotune all llms in
# active").  The real guard is PROGRESS, not a count: continue_after() stops the loop
# when a boot does not SHRINK the remainder, and that check is what prevents a spin.
# A positive value re-imposes a hard ceiling for an operator who wants one.
ARM_MAX="${TAC_RESUME_ARM_MAX:-0}"             # consecutive automatic restarts allowed; 0 = unlimited
ARM_DELAY_MIN="${TAC_RESUME_ARM_DELAY:-3}"     # minutes after the halt to restart
# The retry rule is BOUNDED, not a treadmill: a row measured this many times while still
# indicative is recorded as `unacceptable` and leaves the plan (see apply_indicative_cap).
INDICATIVE_CAP="${TAC_RESUME_INDICATIVE_CAP:-3}"
# The bound must outlast a CI RUN, not a CI poll.  A single `systemctl start` can never outlive
# a drain if the wait expires first - and it did: measured 2026-10-17, a CI run outlasted the old
# 900 s, the loop PAUSED on the wait's expiry, and "resume when the runner drains" became a manual
# step.  It must also sit UNDER the unit's TimeoutStartSec (21600) or systemd kills the wait.
CI_WAIT_S="${TAC_RESUME_CI_WAIT_S:-18000}"      # 5 h: outlasts a CI run, under TimeoutStartSec 21600
CI_POLL_S="${TAC_RESUME_CI_POLL_S:-30}"
# How many CONSECUTIVE zero readings mean "clear".  One is a sample, not a clearance: it can
# be the gap between two jobs, which is what let a chunk claim the plan one second before a
# CI job started (measured 2026-10-18, 12:03:37 vs 12:03:38).  Two spans one poll of quiet.
CI_SETTLE_POLLS="${TAC_RESUME_CI_SETTLE_POLLS:-2}"
# The ARM's wait is a DIFFERENT question from the chunk's, and conflating them cost three idle
# hours on 2026-10-17.  The chunk needs a bound longer than a CI run (5 h); the arm is the LAST
# step of a oneshot that sits in the boot transaction, and it was SIGTERMed at 14:07:50 —
# seventeen minutes into a CI wait that could legally last five HOURS — after which nothing was
# armed and nothing re-armed it.  A short bound makes the arm either land promptly or decline
# loudly, so a signal has a narrow window instead of a whole afternoon.
ARM_CI_WAIT_S="${TAC_RESUME_ARM_CI_WAIT_S:-900}"   # 15 min: arm promptly, or say so
RESTARTS_FILE="$STATE_DIR/autotune-resume.auto-restarts"
# Consecutive owed measurements per row, used by apply_indicative_cap.  A row that certifies
# drops out of the plan and therefore out of this file on the next pass.
STREAK_FILE="$STATE_DIR/autotune-resume.indicative-streak"
# A PAUSE is otherwise a DEAD END: this unit is oneshot and nothing re-enters it, so an exhausted
# CI wait leaves the campaign idle until a boot or a hand start.  Measured 2026-10-18 20:34:26 —
# the arm's 900 s expired nine seconds after one CI run ended (20:34:15) while a second run held
# the queue to 20:45:35, and the box sat idle until a hand re-arm at 21:38.  Wayne's ruling,
# option (b): an exhausted wait ARMS A BOUNDED RETRY instead of stopping.
RETRY_DELAY_S="${TAC_RESUME_RETRY_DELAY_S:-900}"   # 15 min: a CI job's typical tail
RETRY_MAX="${TAC_RESUME_RETRY_MAX:-8}"             # consecutive retries, then a named stop
RETRIES_FILE="$STATE_DIR/autotune-resume.retries"
SELF_UNIT="${TAC_RESUME_SELF_UNIT:-autotune-resume.service}"
RETRY_UNIT="autotune-resume-retry"

# THE ARM RECORD (v4.2.0).  `--restart --delay N` is `schtasks /create` + `/run`: it returns 0
# when the task is REGISTERED, minutes before the wrapper makes its decision.  So the loop used
# to bump RESTARTS_FILE and exit believing a reboot was coming, while the wrapper could still
# SKIP the restart afterwards (the chunk gate, the fleet gate, a task the Task Scheduler
# dropped) - and nothing re-armed it, because the unit is boot-scoped and there was no boot.
# Measured cause: 2026-10-18, the fleet gate landed and could skip a fire; the counter then
# counted a restart that never happened and the campaign sat parked with rows owed, which is
# the stall Wayne ruled against on 06:16 and again on 10-17.
# This file records what the arm PROMISED: the fire time, the boot id it was armed from, and
# the rows owed.  The keeper timer reads it and re-arms only when that promise was broken.
ARMED_FILE="$STATE_DIR/autotune-resume.armed"
KEEPER_REARMS_FILE="$STATE_DIR/autotune-resume.keeper-rearms"
KEEPER_MAX_REARMS="${TAC_RESUME_KEEPER_MAX_REARMS:-4}"

# The scope Wayne ruled on 2026-10-13, by MODEL FILE NAME and never by row number (a
# row number is only a view of the registry, reassigned by every `model scan`): the
# uncertified rows, the flagged family (p2_tps above tps), and the two rows ruled NEW
# QUANTS.  Derived live from the registry, so it cannot go stale behind a hand list.
NEW_QUANTS='law-chat-Q2_K.gguf|Spark-X2.5-4B-Q4_K_M.gguf|MemSFT-Qwen3-Law-Memory-8B.Q2_K.gguf'

# PARKED rows - deliberately OUT of the plan (Wayne, 2026-10-15).  A row that cannot
# certify still spends a boot's remainder every time, and this one ends every boot at
# the same place.  Measured 2026-10-15: MemSFT entered the batch at cycle 43 and left
# the boot spent at 63 - 20 of the boot's 60 cycles - inside the filled-cache TPS
# floor descent, which re-spawns a server once per ctx step and never clears the
# floor.  So it stays flagged in the registry whatever it costs, and comes back in
# every derivation.  Parked is not deleted: the row and its columns are untouched.
#
# LIFTED 2026-10-19 (Wayne, verbatim: "i want thos 6 autotuned").  The six rows reading
# meas_state=indicative or EMPTY are owed work, MemSFT included, so the park is gone.  The
# cost measured above still stands and is accepted deliberately: the row may spend ~20 of a
# boot's 60 cycles inside that descent and still not clear its floor.  The alternative was a
# row that is never measured and never certified.  parked_reason/report_parked stay, naming
# nothing while the list is empty.
PARKED_ROWS=''

# The bracket class keeps a chunk probe from matching its OWN command line.  Overridable
# since v5: the pattern is a pgrep pattern, so ANY process whose argv merely CONTAINS one of
# these words reads as a live chunk - measured 2026-10-15 01:17, a harness waiter running
# `while pgrep -f 'run-autotune-batch'` made two cases take the "a chunk is already running"
# branch, i.e. a foreign process decided them.  The seam lets a suite PIN what counts as a
# chunk (the same override the restart wrapper carries as TAC_WSL_RESTART_CHUNK_PATTERN).
# A chunk is a process that INVOKES one of our runners: argv[0] is the interpreter (or the script
# itself) and the script name follows.  The pattern used to be a bare alternation over the script
# names, and `pgrep -f` matches ANYWHERE in the command line — measured 2026-10-18 23:37, pid 435033
# was `shellcheck -s bash -x --severity=warning --source-path=… <files>` from the CI lint job, and
# because that file list names `bin/autotune-rows.sh` it read as a LIVE CHUNK.  A lint therefore
# looked like a measurement: the loop can skip its CI gate on a phantom, and the supervisor held on
# one.  Anchoring `^` to argv[0] keeps every real invocation (`bash <path>/autotune-rows.sh`) and
# drops every process that merely mentions the file.
_CHUNK_NAMES='autotune[-]rows|run-autotune[-]batch|autotune[-]model|bench[-]rows'
CHUNK_PATTERN="${TAC_RESUME_CHUNK_PATTERN:-^(bash|sh|dash) [^ ]*($_CHUNK_NAMES)[.]sh|^[^ ]*($_CHUNK_NAMES)[.]sh}"

# Print the usage block out of this file's own header, so the two cannot drift.
usage() {
    sed -n '/^# USAGE$/,/^#$/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
}

# Why a row is parked, printed WITH the row so the operator never has to look it up.
parked_reason() {
    case "$1" in
        MemSFT-Qwen3-Law-Memory-8B.Q2_K.gguf)
            printf '%s' \
                "never clears the filled-cache TPS floor, so the ctx descent re-spawns " \
                "a server until the boot's budget is gone (measured 2026-10-15: 20 of " \
                "the boot's 60 cycles), and it stays flagged, returning every time" ;;
        *) printf '%s' "parked by this script's PARKED_ROWS list" ;;
    esac
}

# Name every parked row, so a row missing from a plan is accounted for rather than
# merely absent.
report_parked() {
    local _p
    for _p in $PARKED_ROWS; do
        printf 'parked (out of the plan): %s\n' "$_p"
        printf '  because: %s\n' "$(parked_reason "$_p")"
    done
}

# The ruled scope rule, as a pure derivation: prints the rows, writes nothing, so a
# caller can compare the remainder before and after a run.
derive_rows() {
    awk -F'|' -v nq="$NEW_QUANTS" -v parked="$PARKED_ROWS" '
        $1 ~ /^[0-9]+$/ && NF > 1 {
            if (tolower($6) ~ /embedding/) next
            if ($15 == "basalt" || $3 ~ /\.basalt$/) next
            if ($15 == "fermion" || $3 ~ /\.weights$/) next
            # v44: a comfyui IMAGE CREATOR is not a llama autotune row at all.  The chunk refuses
            # it (autotune-rows.sh 541) and exits 2, so deriving it plans work that can only be
            # refused -- the failure then repeats on the next boot, for ever.  Same predicate as
            # the chunk, so the plan cannot contain a row the load path will reject.
            if ($15 == "comfyui") next
            if (tolower($6) ~ /^(qwen_image|qwen-image|flux|sdxl|sd3|z_image)$/) next
            if (tolower($2 " " $3) ~ /qwen-image/) next
            if (parked != "" && $3 ~ ("^(" parked ")$")) next
            if ($45 == "unacceptable") next
            t = $18 + 0; p = $26 + 0
            # A ruled NEW QUANT stays in BY NAME - but only while it is not certified (v6).  Pinning it
            # unconditionally re-measured law-chat-Q2_K and Spark-X2.5-4B on EVERY boot after both had
            # certified, about 40 of the 60-cycle boot budget (measured 2026-10-16).
            #
            # v21 (2026-10-19): an UNCERTIFIED MEASUREMENT is owed work.  The 2026-10-16 ruling
            # keeps the INDICATIVE rows in scope and retries them, and on 2026-10-19 Wayne named
            # the six that read indicative or EMPTY ("i want thos 6 autotuned").  `autotuned`
            # alone could never select them: it records "was it ever tuned" and all 28 say yes.
            #
            # The state test is deliberately `== "indicative"`, NOT `!= "certified"`: a row whose
            # column is EMPTY predates the provenance columns and is not owed on its own.  The one
            # such row that IS owed is MemSFT, and it is owed BY NAME through NEW_QUANTS.
            # Both "yes" and "slow" are terminal (matching bin/autotune-rows.sh and
            # scripts/run-autotune-batch.sh) unless meas_state is "indicative" or p2_tps > tps.
            if (($19 != "yes" && $19 != "slow") || (p > t && t > 0) || $45 == "indicative") { print $3; next }
            # A ruled NEW QUANT is owed while its measurement is not certified, whatever its state.
            if ($3 ~ ("^(" nq ")$") && $45 != "certified") print $3
        }' "$REGISTRY" | sort -u
}

# The owner's SCOPE rows, in file order: PARKED still wins, and a row the registry now reports as
# `certified` drops out - that is what lets the plan SHRINK as rows land, so `continue_after` keeps
# arming.  A row measured but still `indicative` STAYS (it is owed a quiet-box re-measure).  With no
# scope file this prints nothing, so a box without one behaves exactly as it did before v6.
scope_rows() {
    [[ -r "$SCOPE" ]] || return 0
    awk -F'|' -v parked="$PARKED_ROWS" '
        NR == FNR {
            # `unacceptable` is TERMINAL too: a row capped by apply_indicative_cap is recorded,
            # not owed, so the scope cannot put it back into the plan.
            if ($1 ~ /^[0-9]+$/ && NF > 1 && ($45 == "certified" || $45 == "unacceptable" \
                || $15 == "basalt" || $3 ~ /\.basalt$/ \
                || $15 == "fermion" || $3 ~ /\.weights$/ \
                || $15 == "comfyui" \
                || tolower($6) ~ /^(qwen_image|qwen-image|flux|sdxl|sd3|z_image)$/ \
                || tolower($2 " " $3) ~ /qwen-image/)) done[$3] = 1
            next
        }
        $0 == "" { next }
        parked != "" && $0 ~ ("^(" parked ")$") { next }
        done[$0] { next }
        { print $0 }
    ' "$REGISTRY" "$SCOPE" | awk '!seen[$0]++'
}

# certified_count — how many registry rows carry meas_state 'certified' (field 44).
# This is the only progress that means anything to continue_after: a row that left the
# plan because it was CERTIFIED is progress, and a row that left because it was CAPPED
# is a park.  Counting OWED rows conflated the two, and on 2026-11-06 that conflation
# armed a restart for a boot that had certified nothing: the plan went 8 -> 7 when
# apply_indicative_cap capped GLM-5.3 out, the guard read the shrink as progress, and
# the armed 13:48 restart rebooted the box to re-run rows it could not load anyway.
certified_count() {
    [[ -r "$REGISTRY" ]] || { printf '0'; return 0; }
    awk -F'|' '$45 == "certified" { n++ } END { print n + 0 }' "$REGISTRY"
}

# retired_reason <model file> — the tombstone's own reason for a row, or exit 1 when it is not
# listed.  The reason travels with the row so a hold-out is never a silent disappearance.
retired_reason() {
    local _f="${1:-}"
    [[ -n "$_f" && -r "$RETIRED" ]] || return 1
    awk -F'|' -v f="$_f" '
        /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
        $1 == f { print ($2 == "" ? "no reason recorded" : $2); found = 1; exit }
        END { exit(found ? 0 : 1) }
    ' "$RETIRED"
}

# is_retired <model file> — the membership test alone, for a caller that does not want the text.
is_retired() {
    retired_reason "${1:-}" >/dev/null
}

# all_rows — every row this derivation says is owed, BEFORE the tombstone.  Split out so the
# hold-out report can name what it removed without a second, divergent derivation.
all_rows() {
    { scope_rows; derive_rows; } | awk '!seen[$0]++'
}

# plan_rows — what the loop should carry: all_rows with the TOMBSTONE applied.
#
# The tombstone is applied HERE, at the one place every derivation passes through (write_plan and
# continue_after both call plan_rows), because the bug it fixes is a re-plan bug: a row can be
# retired by hand and be back in the plan one boot later.  Filtering at the choke point means the
# exclusion cannot be forgotten by a future caller.
plan_rows() {
    local _row
    while IFS= read -r _row; do
        [[ -n "$_row" ]] || continue
        [[ "${TAC_RESUME_INCLUDE_RETIRED:-0}" == "1" ]] || ! is_retired "$_row" || continue
        printf '%s\n' "$_row"
    done < <(all_rows)
}

# plan_retired — name what the tombstone held out, and why, so convergence is visible rather than
# inferred.  Printed on stdout by write_plan: this file has no stderr helper, and the count-ratchet
# (10.7) charges a hand-written `>&2` per site, so the report is ordinary output.
plan_retired() {
    local _row _reason _drops=0
    [[ "${TAC_RESUME_INCLUDE_RETIRED:-0}" == "1" ]] && return 0
    while IFS= read -r _row; do
        [[ -n "$_row" ]] || continue
        is_retired "$_row" || continue
        _reason=$(retired_reason "$_row") || _reason="no reason recorded"
        printf '  retired (tombstone): %s — %s\n' "$_row" "$_reason"
        _drops=$(( _drops + 1 ))
    done < <(all_rows)
    (( _drops > 0 )) && printf '  %d row(s) held out by %s\n' "$_drops" "$RETIRED"
    return 0
}

# atomic_write_file <path> <content> — replace a state file by tmp+rename
# in its own directory, so a restart mid-write leaves the old file or the
# new one, never a torn half a later boot would trust as a plan.
atomic_write_file() {
    local _path="$1" _content="$2" _tmp
    mkdir -p "$(dirname "$_path")" || return 1
    _tmp=$(mktemp "${_path}.tmp.XXXXXX") || return 1
    if ! printf '%s\n' "$_content" > "$_tmp"; then
        rm -f "$_tmp"
        return 1
    fi
    mv -f "$_tmp" "$_path"
}

# Derive the remainder and write it as the plan, printing it so the scope that is
# about to run can be read in the same breath.
write_plan() {
    local _rows
    if [[ ! -r "$REGISTRY" ]]; then
        printf 'ERROR: registry not readable: %s\n' "$REGISTRY"
        return "$EXIT_FAILED"
    fi
    _rows=$(plan_rows)
    plan_retired
    if [[ -z "$_rows" ]]; then
        printf 'nothing to plan: every row is certified or terminal (%s)\n' "$REGISTRY"
        # An earlier derivation's plan still names rows this one does not owe, and the runner would
        # claim it.  Measured 2026-11-04: once both retired rows were tombstoned the remainder was
        # EMPTY while the previous plan still listed the archived 70B — so convergence was reported
        # and a stale claim was left armed in the same breath.
        if [[ -e "$PLAN" ]]; then
            printf '  removing the stale plan %s (it names rows this derivation no longer owes)\n' "$PLAN"
            rm -- "$PLAN"
        fi
        report_parked
        return 0
    fi
    if ! atomic_write_file "$PLAN" "$_rows"; then
        printf 'ERROR: cannot write the plan %s — pausing rather than arming on a torn plan\n' "$PLAN"
        return "$EXIT_PAUSED"
    fi
    printf 'wrote %s with %s row(s):\n' "$PLAN" "$(printf '%s\n' "$_rows" | wc -l)"
    printf '  %s\n' "$_rows"
    report_parked
    return 0
}

# A chunk executing on THIS box, as a yes/no.  The claim says "a run was owed"; the process
# table says "that run is still going" - and only the two TOGETHER mean "cut off".  A claim
# stays unretired for the WHOLE duration of its chunk, so without this test --status reported
# "UNREPORTED previous run ... its chunk was cut off" on the same screen as "a chunk IS live"
# (measured 2026-10-15 23:37), and a second boot-time run could have started beside the first.
chunk_is_live() {
    pgrep -f "$CHUNK_PATTERN" >/dev/null 2>&1
}

# The newest claim that was never RETIRED, or nothing.  A claim is written just before a
# chunk is handed the rows and retired once the entry point's exit code has been read, so a
# claim still unretired AND no chunk running means THIS boot never heard how its chunk ended
# - a restart in the middle (or a crash), never a campaign that finished.  Glob order is name
# order and every stamp is `date +%Y%m%d-%H%M%S`, so the last match is the newest.
latest_unretired_claim() {
    local _f _newest=""
    for _f in "$PLAN".claimed-*; do
        [[ -e "$_f" ]] || continue
        # A claim's own RETIREMENT MARKER matches the glob too, so it must be skipped by
        # NAME as well as by the sibling test below - otherwise the marker is mistaken for
        # an unretired claim and every reported-on run reads as cut off.
        [[ "$_f" == *.retired ]] && continue
        [[ -e "$_f.retired" ]] && continue
        _newest="$_f"
    done
    [[ -n "$_newest" ]] || return 1
    printf '%s\n' "$_newest"
}

# Mark a claim as REPORTED: the entry point's exit code has been read and acted on, so the
# next boot must not mistake this run for one that was cut off.  Retirement is what makes
# "unretired" mean "we never heard how it ended", which is the whole recovery signal.
retire_claim() {
    [[ -n "${1:-}" && -e "${1:-}" ]] || return 0
    : > "$1.retired"
}

# The boot-scoped CUDA cycle ledger, or a named absence on a fresh boot.  Reported,
# never a gate: the process table says whether a chunk is live.
ledger_value() {
    local _f _v="absent (fresh boot)"
    for _f in /dev/shm/autotune-cuda-cycles-*; do
        [[ -e "$_f" ]] || continue
        _v="$(< "$_f")"
    done
    printf '%s' "$_v"
}

# How many automatic restarts have been armed since the last `--plan`.
restart_count() {
    local _n=0
    if [[ -r "$RESTARTS_FILE" ]]; then
        _n=$(< "$RESTARTS_FILE")
    fi
    printf '%s' "${_n:-0}"
}

# `--plan` is the deliberate act that starts a campaign, so it clears the counter.
reset_restart_count() {
    mkdir -p "$STATE_DIR"
    printf '0\n' > "$RESTARTS_FILE"
}

# How many retries have been scheduled since the last successful claim.
retry_count() {
    local _n=0
    if [[ -r "$RETRIES_FILE" ]]; then
        _n=$(< "$RETRIES_FILE")
    fi
    printf '%s' "${_n:-0}"
}

# A successful claim clears the retry budget.
reset_retry_count() {
    mkdir -p "$STATE_DIR"
    printf '0\n' > "$RETRIES_FILE"
}

# Arm a transient systemd timer that starts this unit again after RETRY_DELAY_S, so an exhausted
# CI wait becomes a RETRY rather than a stop.  Bounded by RETRY_MAX: a permanently busy queue ends
# in a named stop instead of an endless wake-up loop.
schedule_retry() {
    local _n
    _n=$(retry_count)
    if (( _n >= RETRY_MAX )); then
        printf 'retry budget spent: %s/%s — a boot or a hand start is needed\n' "$_n" "$RETRY_MAX"
        return 1
    fi
    if [[ -n "${TAC_RESUME_RETRY_CMD:-}" ]]; then
        if ! "${TAC_RESUME_RETRY_CMD}" "$RETRY_DELAY_S" "$RETRY_UNIT" "$SELF_UNIT"; then
            printf 'retry NOT armed: %s failed\n' "$TAC_RESUME_RETRY_CMD"
            return 1
        fi
    else
        if systemctl --user is-active --quiet "${RETRY_UNIT}.timer"; then
            systemctl --user stop "${RETRY_UNIT}.timer" \
                || printf 'WARN: could not clear the previous retry timer\n'
        fi
        if ! systemd-run --user --on-active="${RETRY_DELAY_S}s" --unit="$RETRY_UNIT" --collect \
                systemctl --user start "$SELF_UNIT"; then
            printf 'retry NOT armed: systemd-run failed\n'
            return 1
        fi
    fi
    mkdir -p "$STATE_DIR"
    printf '%s\n' "$(( _n + 1 ))" > "$RETRIES_FILE"
    printf 'retry %s/%s armed: %s starts in %ss\n' \
        "$(( _n + 1 ))" "$RETRY_MAX" "$SELF_UNIT" "$RETRY_DELAY_S"
    return 0
}

# GitHub says a run is QUEUED or IN PROGRESS for this repo, as a count.  The local worker
# count is authoritative for "a job is EXECUTING", but it only becomes non-zero when the
# runner PICKS THE JOB UP — measured 2026-10-18: the gate read 0 at 12:03:37 and the job
# started at 12:03:38, one second later, so the chunk claimed a contended box.  A push is
# visible to `gh` within seconds, which is the warning the local probe cannot give.
# Returns non-zero when the probe cannot answer; the caller degrades to the local count.
ci_queued_runs() {
    local _slug _out
    if [[ -n "${TAC_RESUME_CI_QUEUED_CMD:-}" ]]; then
        "$TAC_RESUME_CI_QUEUED_CMD"
        return $?
    fi
    # swallow-ok: a PRESENCE probe — "no gh here" is the answer, and ci_workers names it in its WARN
    command -v gh >/dev/null 2>&1 || return 1
    _slug="${TAC_RESUME_CI_REPO:-}"
    if [[ -z "$_slug" ]]; then
        # Capture the reason rather than discarding it: a checkout with no remote is a real
        # case and its message is what the one-time WARN reports.
        local _remote
        if ! _remote=$(git -C "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" remote get-url origin 2>&1); then
            _ci_queued_err="no origin remote: $(printf '%s\n' "$_remote" | head -1)"
            return 1
        fi
        _slug=$(printf '%s\n' "$_remote" | sed -E 's#^.*github\.com[:/]##; s#\.git$##')
    fi
    if [[ -z "$_slug" ]]; then
        printf 'no GitHub repo slug could be resolved from this checkout\n'
        return 1
    fi
    # Merge stderr rather than discard it: the reason the probe failed is what the one-time
    # WARN reports, and a discarded diagnostic is the failure this repo has already paid for.
    _out=$(timeout 20 gh run list -R "$_slug" --status queued --status in_progress \
        --json databaseId --limit 20 2>&1)
    if [[ $? -ne 0 ]]; then
        printf '%s\n' "$(printf '%s\n' "$_out" | grep -m1 -E '.' || echo 'gh exited non-zero with no message')"
        return 1
    fi
    # `gh` prints `[]` when nothing is queued, and an empty array makes grep exit 1 — with
    # `pipefail` that turned a CLEAR answer into a reported failure (measured 2026-10-18: the
    # gate warned "probe unavailable" while `gh` had answered `[]` and rc 0).  Count only when
    # the key is present, so "none queued" is a successful zero rather than an error.
    case "$_out" in
        *databaseId*) printf '%s\n' "$_out" | grep -o 'databaseId' | wc -l ;;
        *) printf '0\n' ;;
    esac
}

# A CI job EXECUTING on this box, as a count, from the process table.  Its own seam because
# the count is host state: a test that cannot pin it is decided by whatever else this box is
# running (measured 2026-10-17, a foreign `[R]unner.Worker` chose the answer).
ci_local_workers() {
    local _n
    if [[ -n "${TAC_RESUME_CI_LOCAL_CMD:-}" ]]; then
        _n=$("$TAC_RESUME_CI_LOCAL_CMD") || _n=""
        printf '%s\n' "${_n:-0}"
        return 0
    fi
    # swallow-ok: pgrep -cf exits 1 when nothing matches, which is the clean 0 answer
    _n=$(pgrep -cf '[R]unner.Worker') || _n=0
    printf '%s\n' "${_n:-0}"
}

# A CI job executing on THIS box, as a count.  A restart cancels it, and a cancelled
# run leaves main red here, so this is a gate rather than a note.
ci_workers() {
    local _n _q
    if [[ -n "${TAC_RESUME_CI_WORKERS_CMD:-}" ]]; then
        _n=$("$TAC_RESUME_CI_WORKERS_CMD") || _n=""
        printf '%s\n' "${_n:-0}"
        return 0
    fi
    _n=$(ci_local_workers)
    # The COUNT is the only thing on stdout.  A warning printed here becomes PART of the value
    # the caller compares, and the gate then never sees a numeric zero — measured 2026-10-18:
    # `gh` is not on the unit's PATH, so every poll returned "WARN…\n0" and the loop slept for
    # 55 minutes with a clear queue.  wait_for_ci_clear prints the warning instead, where its
    # stdout is not captured.
    if _q=$(ci_queued_runs) && [[ "$_q" =~ ^[0-9]+$ ]]; then
        printf '%s\n' "$(( ${_n:-0} + _q ))"
        return 0
    fi
    printf '%s\n' "${_n:-0}"
}

# Wait, bounded, for the CI job to finish.  Returns 1 on EXHAUSTION - it aborts
# rather than falling through to the restart it guards (a bounded wait whose only
# failure path is the action it guards is the shape that has bitten this repo).
wait_for_ci_clear() {
    local _bound="${1:-$CI_WAIT_S}" _n _deadline _clear=0 _why
    # BREAK-GLASS (Wayne, 2026-11-07: "break the rule, just to test the tooling").  A test
    # run must be able to measure while CI is live, and must NEVER read afterwards as a
    # quiet-box certification.  So the bypass refuses to be silent: it names the workers it
    # is ignoring and exports TAC_CONTENDED=1, so every row is written meas_state=indicative
    # (run-autotune-batch.sh).  A bypass that leaves no mark is the same defect as a green
    # that was out of scope.
    if [[ "${TAC_RESUME_CI_BYPASS:-0}" == "1" ]]; then
        printf "CI GATE BYPASSED (TAC_RESUME_CI_BYPASS=1) - ignoring %s worker(s)\n" "$(ci_workers)"
        printf "  THIS RUN IS CONTENDED: every row it writes is stamped meas_state=indicative,\n"
        printf "  never certified.  Re-run on a quiet box before trusting a number.\n"
        export TAC_CONTENDED=1
        return 0
    fi
    # Say it HERE, once, where stdout is not captured.  A warning printed inside $(ci_workers)
    # becomes part of the count and the gate never sees a numeric zero — measured 2026-10-18:
    # the unit's PATH has no `gh`, so every poll returned "WARN…\n0" and the loop slept for 55
    # minutes with a clear queue.  The count itself is always a bare number.
    if ! _why=$(ci_queued_runs); then
        printf 'WARN: the queued-run probe is unavailable (%s) — counting LOCAL workers only\n' \
            "${_why:-no detail}"
        printf '  a push whose job has not started yet is invisible to this gate\n'
    fi
    _deadline=$(( SECONDS + _bound ))
    while :; do
        _n=$(ci_workers)
        if [[ "$_n" =~ ^[0-9]+$ ]] && (( _n == 0 )); then
            _clear=$(( _clear + 1 ))
            # A single zero is a SAMPLE, not a clearance: it can be the gap between two jobs,
            # which is what let a chunk claim the plan one second before a CI job (measured
            # 2026-10-18, gate 12:03:37 / job 12:03:38).  Require CONSECUTIVE quiet polls.
            if (( _clear >= CI_SETTLE_POLLS )); then
                return 0
            fi
        else
            _clear=0
        fi
        if (( SECONDS >= _deadline )); then
            return 1
        fi
        sleep "$CI_POLL_S"
    done
}

# An epoch as a readable stamp.  GNU `date` is what is installed here, but a bare
# `date -d @N` that fails would print an empty field into a log line that the reader then
# has to interpret, so the raw epoch is the fallback and the failure is deliberately not
# an error: the caller is always a human-readable message, never a decision.
fmt_epoch() {
    # swallow-ok: cosmetic stamp; the raw epoch is the fallback, and no decision reads this
    date -d "@${1:-0}" '+%F %T' 2>/dev/null || printf '%s' "${1:-?}"
}

# The id of the boot we are in, as an epoch, from /proc/stat's `btime`.  It is the only
# cheap fact that tells "the arm fired and rebooted us" from "the arm was dropped in THIS
# boot" - a wall-clock comparison could not, because a skipped fire leaves the clock moving.
boot_epoch() {
    awk '/^btime /{print $2; found=1} END{if (!found) exit 1}' /proc/stat
}

# Record what the arm PROMISED: fire epoch, the boot it was armed from, rows owed at arm
# time.  Written only after the Task Scheduler accepted the registration, so it describes
# an arm that exists rather than one that was merely attempted.
record_arm() {
    local _fire _rows
    _fire=$(( $(date +%s) + ARM_DELAY_MIN * 60 ))
    _rows=$(plan_rows | awk 'END{print NR}')
    mkdir -p "$STATE_DIR"
    printf '%s %s %s\n' "$_fire" "$(boot_epoch || echo 0)" "${_rows:-0}" > "$ARMED_FILE"
}

# Drop an arm record written by an EARLIER boot: that restart fired and rebooted us, so
# the promise is spent.  A record from THIS boot is kept either way - a fire time already
# behind us in the same boot is the broken promise the keeper exists to act on.
clear_fired_marker() {
    local _fire _boot _rows _cur
    [[ -f "$ARMED_FILE" ]] || return 0
    if ! read -r _fire _boot _rows < "$ARMED_FILE"; then
        rm -f "$ARMED_FILE"
        return 0
    fi
    _cur=$(boot_epoch || echo 0)
    if [[ "${_boot:-0}" != "$_cur" ]]; then
        rm -f "$ARMED_FILE"
        printf 'keeper: the arm from boot %s fired - record cleared\n' "${_boot:-?}"
    fi
    return 0
}

# Arm the next restart through the TRACKED tool, and read its registration back.
# Nothing here touches Windows itself: bin/wsl-restart.sh owns that, including the
# chunk gate that refuses to cut a row in half.
arm_restart() {
    local _n _rc=0
    _n=$(restart_count)
    if (( ARM_MAX > 0 && _n >= ARM_MAX )); then
        # Wayne's ruling 2026-10-18 (option b): the cap bounds restarts WITHIN a campaign; it
        # does not park one that still owes rows.  Measured the same night — the loop stopped at
        # 06:16:29 with 2 rows owed and 8/8 used, and the GPU sat idle for 4 h 41 m because that
        # stop existed only in the journal.  The reset is the documented one: the COUNTER FILE,
        # never `--plan` (which re-derives the scope from the registry).  It is logged with the
        # figure it replaced, so a runaway arm loop stays visible rather than silent.
        printf 'cap reached: %s/%s automatic restarts - RESETTING the counter and continuing\n' \
            "$_n" "$ARM_MAX"
        printf '  (Wayne, 2026-10-18: a cap must not park a campaign that still owes rows)\n'
        reset_restart_count
        _n=0
    fi
    if ! wait_for_ci_clear "$ARM_CI_WAIT_S"; then
        printf 'NOT arming a restart: a CI job is executing on this box (arm bound %ss)\n' "$ARM_CI_WAIT_S"
        printf '  a restart cancels it, and a cancelled run leaves main red here\n'
        printf '  re-arm by hand when the queue is empty: %s --restart --delay %s\n' \
            "$RESTART_TOOL" "$ARM_DELAY_MIN"
        # v16: a PAUSE used to be a dead end (nothing re-enters a oneshot).  Schedule the retry.
        schedule_retry
        return "$EXIT_PAUSED"
    fi
    if [[ ! -x "$RESTART_TOOL" ]]; then
        printf 'ERROR: the restart tool is not executable: %s\n' "$RESTART_TOOL"
        return "$EXIT_PAUSED"
    fi
    "$RESTART_TOOL" --restart --delay "$ARM_DELAY_MIN" || _rc=$?
    if (( _rc != 0 )); then
        printf 'ERROR: %s exited %s - NOT armed\n' "$RESTART_TOOL" "$_rc"
        return "$EXIT_PAUSED"
    fi
    mkdir -p "$STATE_DIR"
    printf '%s\n' "$(( _n + 1 ))" > "$RESTARTS_FILE"
    record_arm
    if (( ARM_MAX > 0 )); then
        printf 'armed restart %s/%s: the next boot resumes the remainder at %s\n' \
            "$(( _n + 1 ))" "$ARM_MAX" "$(date -Iseconds)"
    else
        printf 'armed restart %s (unlimited, progress-guarded): the next boot resumes the remainder at %s\n' \
            "$(( _n + 1 ))" "$(date -Iseconds)"
    fi
    return 0
}

# --ensure-armed: the keeper timer's ONE job - re-arm a promise that was broken.
#
# It deliberately cannot start a campaign.  It acts only when an arm was RECORDED and its
# fire time passed in the same boot with no task registered: that is the signature of a
# fire the wrapper skipped (the chunk gate, the fleet gate) or a registration the Task
# Scheduler dropped.  A campaign that is running normally has no record, because a boot
# clears it; a campaign a person stopped has no record either, so the keeper stays out of
# the way.  That narrowness is the point - a supervisor that can start work on its own
# guess is a second campaign engine, and this box already has one.
ensure_armed() {
    local _fire _boot _rows _now _rc=0 _n=0 _owed=0
    clear_fired_marker
    if [[ ! -f "$ARMED_FILE" ]]; then
        printf 'keeper: no arm outstanding - nothing to do\n'
        return 0
    fi
    if ! read -r _fire _boot _rows < "$ARMED_FILE"; then
        printf 'keeper: the arm record is unreadable - discarding it (it proves nothing)\n'
        rm -f "$ARMED_FILE"
        return 0
    fi
    _now=$(date +%s)
    if (( _fire > _now )); then
        printf 'keeper: the restart is still due (%s) - nothing to do\n' \
            "$(fmt_epoch "$_fire")"
        return 0
    fi
    # Past its fire time in the same boot.  Registered still means the wrapper has not run
    # yet (an operator prompt waiting, a slow chunk gate): overdue is not broken.
    "$RESTART_TOOL" --status >/dev/null 2>&1 || _rc=$?
    case "$_rc" in
        0) : ;;  # nothing armed: the promise WAS broken, fall through
        1) printf 'keeper: the restart is armed and overdue - the wrapper has not fired yet, nothing to do\n'
           return 0 ;;
        *) printf 'keeper: the Task Scheduler could not be read (status %s) - not re-arming blind\n' "$_rc"
           return "$EXIT_PAUSED" ;;
    esac
    # Nothing armed.  Was the work actually still owed, and is anything already happening?
    _owed=$(plan_rows | awk 'END{print NR}')
    if (( ${_owed:-0} == 0 )); then
        printf 'keeper: no rows owed (the arm was for %s) - the campaign is done, record cleared\n' "${_rows:-?}"
        rm -f "$ARMED_FILE"
        return 0
    fi
    if chunk_is_live; then
        printf 'keeper: a chunk IS running with %s row(s) owed - the campaign is already moving,\n' "$_owed"
        printf '  so the dropped restart costs nothing yet; not arming over a live chunk\n'
        return 0
    fi
    # Absent on the first re-arm of a boot, and absent means zero - the counter is only
    # ever written by this function.
    # swallow-ok: an absent counter IS zero; only this function ever writes it
    _n=$(cat "$KEEPER_REARMS_FILE" 2>/dev/null || echo 0)
    [[ "$_n" =~ ^[0-9]+$ ]] || _n=0
    if (( _n >= KEEPER_MAX_REARMS )); then
        printf 'keeper: the restart was dropped %s time(s) in this boot (cap %s) and %s row(s) are owed\n' \
            "$_n" "$KEEPER_MAX_REARMS" "$_owed"
        printf '  NOT re-arming again - a person decides. Re-arm by hand:\n'
        printf '    %s --restart --delay %s\n' "$RESTART_TOOL" "$ARM_DELAY_MIN"
        return "$EXIT_PAUSED"
    fi
    mkdir -p "$STATE_DIR"
    printf '%s\n' "$(( _n + 1 ))" > "$KEEPER_REARMS_FILE"
    printf 'keeper: the restart armed at %s never fired in this boot, %s row(s) are owed - RE-ARMING (%s/%s)\n' \
        "$(fmt_epoch "$_fire")" "$_owed" \
        "$(( _n + 1 ))" "$KEEPER_MAX_REARMS"
    if ! arm_restart; then
        printf 'keeper: the re-arm FAILED - the campaign needs a person now\n'
        return "$EXIT_PAUSED"
    fi
    return 0
}

# _cap_unlock <fd> — release the registry flock apply_indicative_cap took.
_cap_unlock() {
    local _fd="${1:-}"
    [[ "$_fd" =~ ^[0-9]+$ ]] || return 0
    # swallow-ok: releasing a lock this process holds; a second release is harmless
    flock -u "$_fd" 2>/dev/null || true
    # swallow-ok: closing the lock fd after unlock; closing twice is harmless
    { exec {_fd}>&-; } 2>/dev/null || true
    return 0
}

# A row that has failed the drift gate INDICATIVE_CAP times is RECORDED as unacceptable, not
# retried for ever.  Measured 2026-10-20: row 24 was measured 17 times in seven hours at 38-67 %
# drift against a 25 % bound, on a card held at 85-89 C (SW Thermal Slowdown, 735 MHz), and no
# retry could move the gate.  Only rows in the CURRENT PLAN are counted, so an indicative row
# outside the agreed scope is never marked, and a row that certifies simply drops out of the
# plan (and out of the streak file) on the next pass.
apply_indicative_cap() {
    local _plan _tmp _streak_tmp _reg_fd=""
    _plan=$(plan_rows) || return 0
    [[ -n "$_plan" ]] || return 0
    # The shared registry flock (11a protocol: "<registry>.lock", bounded
    # wait, named refusal).  This rewrite is a read-modify-write of the
    # registry exactly like the sourced writers; unlocked, a profile save
    # landing between the awk read and the mv was silently overwritten.
    # Skipping the cap for one boot is the safe refusal: the streak does
    # not advance and no row is stamped on stale data.
    if ! command -v flock >/dev/null 2>&1 || ! exec {_reg_fd}>>"${REGISTRY}.lock"; then
        printf 'cap: cannot open the registry lock %s.lock — skipping the cap this boot\n' "$REGISTRY"
        return 0
    fi
    if ! flock -x -w "${LLM_REGISTRY_LOCK_WAIT_SECONDS:-30}" "$_reg_fd"; then
        printf 'cap: registry lock %s.lock busy — skipping the cap this boot\n' "$REGISTRY"
        # swallow-ok: closing the fd of a lock we never took
        { exec {_reg_fd}>&-; } 2>/dev/null || true
        return 0
    fi
    _tmp=$(mktemp "${REGISTRY}.tmp.XXXXXX") || { _cap_unlock "$_reg_fd"; return 0; }
    _streak_tmp=$(mktemp) || { rm -f "$_tmp"; _cap_unlock "$_reg_fd"; return 0; }
    printf '%s\n' "$_plan" > "$_streak_tmp.plan"
    awk -F'|' -v OFS='|' -v cap="$INDICATIVE_CAP" -v streak="$STREAK_FILE" \
        -v newstreak="$_streak_tmp" -v planfile="$_streak_tmp.plan" '
        BEGIN {
            while ((getline l < streak) > 0) { split(l, a, " "); if (a[1] != "") old[a[1]] = a[2] + 0 }
            close(streak)
            while ((getline l < planfile) > 0) { if (l != "") owed[l] = 1 }
            close(planfile)
        }
        /^#/ { print; next }
        NF > 1 && $1 ~ /^[0-9]+$/ {
            if (owed[$3] && $45 == "indicative") {
                n = old[$3] + 1
                printf "%s %d\n", $3, n > newstreak
                if (n >= cap) {
                    $45 = "unacceptable"
                    # stderr, NOT stdout: stdout is the rewritten registry temp.
                    printf "cap: %s failed the drift gate %d times - meas_state=unacceptable\n", $3, n > "/dev/stderr"
                }
            }
            print
        }
    ' "$REGISTRY" > "$_tmp" || { rm -f "$_tmp" "$_streak_tmp" "$_streak_tmp.plan"; _cap_unlock "$_reg_fd"; return 0; }
    if ! cmp -s "$_tmp" "$REGISTRY"; then
        if ! chmod --reference="$REGISTRY" "$_tmp"; then
            printf 'cap: cannot match the registry mode - the file was NOT rewritten\n'
            rm -f "$_tmp" "$_streak_tmp" "$_streak_tmp.plan"
            _cap_unlock "$_reg_fd"
            return 0
        fi
        if ! mv "$_tmp" "$REGISTRY"; then
            rm -f "$_tmp" "$_streak_tmp" "$_streak_tmp.plan"
            _cap_unlock "$_reg_fd"
            return 0
        fi
    else
        rm -f "$_tmp"
    fi
    _cap_unlock "$_reg_fd"
    if ! mv "$_streak_tmp" "$STREAK_FILE"; then
        printf 'cap: cannot write %s - the retry count will not advance this boot\n' "$STREAK_FILE"
        rm -f "$_streak_tmp" "$_streak_tmp.plan"
        return 0
    fi
    rm -f "$_streak_tmp.plan"
    return 0
}

# THE LOOP.  Read the chunk's exit code and decide whether the campaign carries on.
# ONLY the budget halt is resumable, and only when this boot SHRANK the remainder -
# a restart that would re-run the same rows buys nothing but a reboot.
continue_after() {
    local _rc="$1" _before="$2" _cert_before="${3:-0}" _after=0 _cert_after=0
    if (( _rc == EXIT_ADAPTER )); then
        printf 'not continuing: the chunk stopped for the ADAPTER with the budget UNSPENT\n'
        printf '  the ledger is not the explanation, so a restart would not help - a person looks\n'
        # ...but the remainder is still OWED, so it is written back: a stop must never consume the
        # plan, or the campaign cannot resume without a hand re-plan (v7).
        write_plan || return "$EXIT_PAUSED"
        return "$EXIT_ADAPTER"
    fi
    if (( _rc == 7 )); then
        printf 'not arming restart: chunk refused because CI was in flight (rc=7) —'
        printf ' %s row(s) stay owed without charging the indicative cap\n' "$_before"
        write_plan || return "$EXIT_PAUSED"
        schedule_retry
        return "$EXIT_PAUSED"
    fi
    if (( _rc == 5 )); then
        printf 'not arming restart: chunk refused because a foreign tenant held the GPU (rc=5) —'
        printf ' %s row(s) stay owed without charging the indicative cap\n' "$_before"
        write_plan || return "$EXIT_PAUSED"
        return "$EXIT_PAUSED"
    fi
    # v7: KEEP GOING while rows are owed.  This used to advance only on the exit-4 budget halt, and
    # only when the remainder SHRANK - which contradicted Wayne's own ruling that the INDICATIVE rows
    # stay in the SCOPE and are RETRIED (2026-10-16): a boot that retried them and certified nothing
    # shrank nothing, so the loop PAUSED and the campaign stalled after ONE boot (measured 18:45 - a
    # full 64-cycle boot, then ActiveState=failed, nothing armed, plan none, 11 rows still owed).
    # Wayne, 2026-10-16: "i want autotune to be much smoother than this!"  The stop is now the EMPTY
    # remainder; the guards that bound the retries are the 8-restart cap and arm_restart's bounded
    # wait for a CI job to drain, and an adapter stall (handled above) still stops for a person.
    apply_indicative_cap
    _after=$(plan_rows | awk 'END { print NR }')
    if (( _after == 0 )); then
        printf 'the remainder is EMPTY - the campaign is complete; no restart armed\n'
        return 0
    fi
    # A boot that measured NOTHING, and did not stop on the budget, is a configuration
    # fault, not a retry: measured 2026-11-06, a pre-flight ABORT (rc=1, census cap too
    # low) armed a restart for 13:27 that would have re-run the identical abort.  v7
    # keeps retrying rows that were MEASURED and stayed indicative (rc=4, budget spent);
    # that path is untouched.  No progress + no budget halt = a person.
    _cert_after=$(certified_count)
    # Only a FAILED boot is held: exit 0 is the chunk saying it finished its own work, and the
    # batch's exit codes are the contract (1 = it could not, 4 = budget spent).  Holding a clean
    # exit would pause a campaign every time a stub or a skip-all run returned success.
    if (( _cert_after <= _cert_before )) && (( _rc != CHUNK_BUDGET )) && (( _rc != 0 )); then
        printf 'NOT arming: %s -> %s row(s) certified, and the chunk exited %s, not a budget halt\n' \
            "$_cert_before" "$_cert_after" "$_rc"
        printf '  %s row(s) still owed. A restart would repeat this boot; fix the cause and re-run.\n' "$_after"
        write_plan || return "$EXIT_PAUSED"
        return "$EXIT_PAUSED"
    fi
    printf 'still owed: %s row(s) (this boot was handed %s and exited %s): re-planning and arming\n' \
        "$_after" "$_before" "$_rc"
    write_plan || return "$EXIT_PAUSED"
    arm_restart
}

# A signal here used to be a SILENT loss.  Measured 2026-10-17: the unit was SIGTERMed
# (`code=killed, status=15/TERM`) at 14:07:50 inside the arm's CI wait, the journal carried only
# "Failed with result 'signal'", and the campaign then sat IDLE for three hours — the plan was
# intact, but nothing was armed and nothing re-armed it.  Naming the signal, saying the plan
# survives, and printing the re-arm command is what turns the next occurrence into one line.
_on_signal() {
    printf '\n=== signal %s at %s — plan left in place; NO restart armed\n' "$1" "$(date '+%F %T %Z')"
    printf '=== the next boot resumes it. To re-arm now:\n'
    printf '===   %s --restart --delay %s\n' "$RESTART_TOOL" "$ARM_DELAY_MIN"
    exit "$EXIT_PAUSED"
}

# narrow_plan_to_owed — drop plan rows the registry now reports as DONE, in place.
#
# Measured 2026-12-16: row 4 was in the plan as untuned when a run started at 15:23; it certified
# during that run (10 cycles); the stored plan still named it, so the replay at 15:50 re-ran the
# same model by name for 15 more cycles and failed.  derive_rows would never have selected it —
# the replay path never asked.  The terminal-state test here is derive_rows' own: `unacceptable`
# is done, `indicative` is owed, and `yes`/`slow` is done unless p2 outranks tps.
#
# A row is keyed the way the row loop keys it: a NUMBER resolves to its registry file name once.
# When the registry cannot be read the row is KEPT — keeping it re-measures one row, dropping it
# loses the work silently.  A plan that empties is REMOVED and said so, so the caller reports
# "nothing to resume" instead of handing an empty list to the entry point.
narrow_plan_to_owed() {
    [[ -r "$REGISTRY" && -s "$PLAN" ]] || return 0
    local _owed _narrowed="" _dropped=0 _p_row _p_file
    # THE CANONICAL SELECTION, NOT A SECOND COPY OF IT.  A hand-written copy of the owed/terminal
    # rule drifts from derive_rows the moment either changes, and on 2026-12-16 it dropped a row
    # derive_rows keeps — which is the same two-copies-one-patched failure this session kept
    # finding.  Ask the derivation itself which rows are owed.
    # swallow-ok: a failed derivation leaves _owed empty, and the test below keeps the plan
    _owed="$(derive_rows 2>/dev/null)" || _owed=""
    # Nothing derived means the question cannot be answered (unreadable registry, unparseable
    # fields).  Keep the plan: re-measuring one row costs cycles, silently dropping it costs the
    # work and reads as a completed campaign.
    [[ -n "$_owed" ]] || return 0
    while IFS= read -r _p_row; do
        [[ -n "$_p_row" ]] || continue
        _p_file="$_p_row"
        if [[ "$_p_row" =~ ^[0-9]+$ ]]; then
            # swallow-ok: an unresolvable number keeps its NUMBER; the row loop reports it by name
            _p_file="$(awk -F'|' -v n="$_p_row" '$1 == n {print $3; exit}' "$REGISTRY" 2>/dev/null)"
            [[ -n "$_p_file" ]] || { _narrowed+="$_p_row"$'\n'; continue; }
        fi
        if grep -qxF -- "$_p_file" <<< "$_owed"; then
            _narrowed+="$_p_row"$'\n'
        else
            printf 'plan row %s (%s) is already done — dropping it from the replay\n' \
                "$_p_row" "$_p_file"
            _dropped=$(( _dropped + 1 ))
        fi
    done < "$PLAN"
    (( _dropped > 0 )) || return 0
    if [[ -z "${_narrowed//[$'\n']/}" ]]; then
        printf 'the plan named only completed rows (%s dropped) — nothing to resume\n' "$_dropped"
        printf '  the plan is removed; re-derive with --plan when you want more measured\n'
        rm -f -- "$PLAN"
        return 0
    fi
    if ! atomic_write_file "$PLAN" "${_narrowed%$'\n'}"; then
        # The original plan is intact (tmp+rename): replaying it re-measures
        # a completed row, which is the safe side of this failure.
        printf 'narrow: cannot rewrite %s — keeping the unnarrowed plan\n' "$PLAN"
        return 0
    fi
    printf 'narrowed the plan to %s row(s) — %s completed row(s) dropped\n' \
        "$(wc -l < "$PLAN")" "$_dropped"
}

# Run the plan: drop a row whose model file is gone (an unloadable row still burns
# CUDA cycles walking ctx - see the load-failure note), claim the plan, hand over.
run_plan() {
    trap '_on_signal TERM' TERM
    trap '_on_signal INT' INT
    # This boot IS the restart an arm record was waiting for (or it is a fresh boot with
    # a stale record): clear it before anything else, so the keeper never re-arms on it.
    clear_fired_marker
    local _row _kept=() _missing=0 _rc=0 _recover=""
    if [[ ! -f "$PLAN" ]]; then
        # No plan, but a claim that was never retired means the last chunk was CUT OFF
        # rather than finished: its exit code was never read, so nothing re-derived the
        # remainder or armed a restart.  Re-derive from the registry and carry on.  The
        # never-armed case (no plan AND no unretired claim) still does nothing, loudly.
        if _recover="$(latest_unretired_claim)"; then
            if chunk_is_live; then
                # The claim is unretired simply because its chunk is STILL RUNNING.  Starting
                # a second run beside it would double the CUDA cycle spend and fight it for
                # the card, so this is a stop, not a recovery.
                printf 'a chunk is already running and holds the claim: %s\n' "$_recover"
                printf '  its claim is retired when its exit code is read - nothing to recover\n'
                return 0
            fi
            printf 'no plan at %s, but the previous run was never reported on: %s\n' \
                "$PLAN" "$_recover"
            printf '  a restart cut its chunk off, so this boot re-derives the remainder\n'
            write_plan || return "$EXIT_PAUSED"
            retire_claim "$_recover"
            if [[ ! -f "$PLAN" ]]; then
                printf 'the remainder is EMPTY - the campaign is complete\n'
                return 0
            fi
        else
            printf 'no plan at %s - nothing to resume (write one with --plan)\n' "$PLAN"
            return 0
        fi
    fi
    if [[ ! -x "$ENTRY" ]]; then
        printf 'ERROR: entry point not executable: %s\n' "$ENTRY"
        return "$EXIT_FAILED"
    fi
    # A STORED PLAN IS NARROWED BEFORE IT REPLAYS (v38) — see narrow_plan_to_owed, which owns the
    # terminal-state rule and the reasons it exists.  A plan that empties is removed there, so the
    # check below reports "nothing to resume" rather than handing an empty list onward.
    narrow_plan_to_owed
    if [[ ! -f "$PLAN" ]]; then
        printf 'the plan named only completed rows — the campaign is complete\n'
        return 0
    fi
    while IFS= read -r _row; do
        [[ -n "$_row" ]] || continue
        # A row is a FILE NAME or a ROW NUMBER.  The caller contract (autotune-model.sh)
        # accepts either, and the batch this loop resumes was launched with NUMBERS
        # (measured 2026-12-04: plan = `1 5 13 15 16 17`, all six present as .gguf, and
        # every one read "no such model file" because the test was `-f $MODEL_DIR/$_row`
        # on a number -- six drops, "nothing runnable", rc=1, while a live chunk ran row 1
        # at 3.49 tps).  Resolve a numeric row to its file NAME for the existence test;
        # a name is used as given.  Resolve ONCE so a rescan cannot move it mid-loop.
        local _rfile="$_row"
        if [[ "$_row" =~ ^[0-9]+$ ]]; then
            # swallow-ok: an unreadable registry leaves _rfile empty; the guard below refuses with a NAMED error
            _rfile="$(awk -F'|' -v n="$_row" '$1 == n {print $3; exit}' "$REGISTRY" 2>/dev/null)"
            if [[ -z "$_rfile" ]]; then
                # A number the registry cannot resolve is a refusal, never a quiet drop:
                # "could not ask" is not "the row is gone".
                printf 'ERROR: plan row %s is a NUMBER the registry %s cannot resolve\n' \
                    "$_row" "$REGISTRY"
                return "$EXIT_FAILED"
            fi
        fi
        if [[ -f "$MODEL_DIR/$_rfile" ]]; then
            # Hand the entry point the FILE NAME, not the number: the name is the row's
            # definitive identity and survives a `model scan` renumber, which is the rule
            # autotune-model.sh already states ("Numbers are still accepted ... resolves them
            # once and then works from the file name throughout").
            _kept+=("$_rfile")
        else
            printf 'dropping %s: no such model file under %s\n' "$_rfile" "$MODEL_DIR"
            _missing=$(( _missing + 1 ))
        fi
    done < "$PLAN"

    if [[ "${#_kept[@]}" -eq 0 ]]; then
        # Nothing runnable is a decision for a person: the plan is KEPT so it can be
        # fixed, and the missing count is named rather than implied.
        printf 'ERROR: nothing runnable in %s (%s row(s) dropped, model dir %s)\n' \
            "$PLAN" "$_missing" "$MODEL_DIR"
        return "$EXIT_FAILED"
    fi

    # v8: the MEASUREMENT opens the CI gate itself.  `wait_for_ci_clear` used to guard only
    # `arm_restart`, so the chunk ran regardless and a CI job executing on this box contaminated
    # the rows it measured - the outcome Wayne's rule forbids ("do not re-arm any measurement
    # while a CI worker is alive"), and the reason a re-certification needs a quiet box.  The wait
    # is the SAME helper with the SAME bound, and an exhausted wait PAUSES - and it pauses BEFORE
    # the claim below, so the plan stays in place and a later boot or start resumes it unchanged.
    if ! wait_for_ci_clear; then
        printf 'a CI job is executing on this box - PAUSING rather than measuring under load\n'
        printf '  waited %ss; nothing was claimed, and %s is left in place for a later run\n' \
            "$CI_WAIT_S" "$PLAN"
        # v16: a PAUSE used to be a dead end (nothing re-enters a oneshot).  Schedule the retry.
        schedule_retry
        return "$EXIT_PAUSED"
    fi
    # The gate cleared and a chunk is about to run: this attempt SUCCEEDED, so the retry budget
    # starts over.  Without this a long campaign would spend its budget one CI delay at a time.
    reset_retry_count

    # Claim it BEFORE the run: a boot loop must not re-tune rows it already has.  The claim
    # doubles as the resume marker (latest_unretired_claim): it is retired as soon as the
    # exit code below has been read, so an UNRETIRED one means exactly "cut off".
    mkdir -p "$LOGDIR"
    local _stamp _claim
    _stamp="$(date +%Y%m%d-%H%M%S)-$$"
    cp "$PLAN" "$LOGDIR/autotune-resume-$_stamp.rows"
    mv "$PLAN" "$PLAN.claimed-$_stamp"
    _claim="$PLAN.claimed-$_stamp"
    _cert_before=$(certified_count)
    printf 'resuming %s row(s) through %s (claimed as %s.claimed-%s)\n' \
        "${#_kept[@]}" "$ENTRY" "$PLAN" "$_stamp"
    # A CHILD, not `exec`: the exit code is the loop's input, and `exec` threw it
    # away by replacing this process with the chunk.
    # Already gated: autotune-resume.service execs the quiet-gate, which asks once. Tell the
    # entry point so it does not ask a second time and refuse a chunk this arm approved.
    AUTOTUNE_AUTO_RESTART=0 AUTOTUNE_QUIET_GATE_PASSED=1 "$ENTRY" "${_kept[@]}" || _rc=$?
    printf 'entry point exited %s after %s row(s) were handed to it\n' "$_rc" "${#_kept[@]}"
    # RETIRE before deciding: the exit code HAS been read, so this run is no longer an
    # interrupted one however continue_after resolves it.  A stall that stops for a person
    # must not look like a cut-off chunk on the next boot.
    retire_claim "$_claim"
    continue_after "$_rc" "${#_kept[@]}" "${_cert_before:-0}"
}

# One line per fact: the plan, the boot ledger, whether a chunk is live, and the
# state of the loop itself.
show_status() {
    local _live=0 _pids=""
    if [[ -f "$PLAN" ]]; then
        printf 'plan: %s (%s row(s))\n' "$PLAN" "$(grep -c . "$PLAN")"
        sed 's/^/  /' "$PLAN"
    else
        printf 'plan: none at %s\n' "$PLAN"
    fi
    printf 'boot CUDA cycle ledger: %s\n' "$(ledger_value)"
    _pids=$(pgrep -f "$CHUNK_PATTERN") || _live=1
    if [[ "$_live" -eq 0 ]]; then
        printf 'a chunk IS live: %s\n' "$_pids"
    else
        printf 'no chunk in flight\n'
    fi
    printf 'model dir: %s\n' "$MODEL_DIR"
    local _claim=""
    if _claim="$(latest_unretired_claim)"; then
        if chunk_is_live; then
            printf 'claim in flight: %s\n' "$_claim"
            printf '  its chunk IS running - the claim is retired when its exit code is read\n'
        else
            printf 'UNREPORTED previous run: %s\n' "$_claim"
            printf '  its chunk was cut off before its exit code was read - the next boot re-derives and resumes\n'
        fi
    fi
    if (( ARM_MAX > 0 )); then
        printf 'automatic restarts armed since --plan: %s (cap %s)\n' "$(restart_count)" "$ARM_MAX"
    else
        printf 'automatic restarts armed since --plan: %s (cap unlimited; progress-guarded)\n' "$(restart_count)"
    fi
    if [[ -f "$ARMED_FILE" ]]; then
        local _f _b _r
        read -r _f _b _r < "$ARMED_FILE" || _f=""
        printf 'arm record: fired due %s from boot %s with %s row(s) owed (boot %s)\n' \
            "$(fmt_epoch "${_f:-0}")" \
            "${_b:-?}" "${_r:-?}" "$(boot_epoch || echo 0)"
    else
        printf 'arm record: none outstanding\n'
    fi
    printf 'CI jobs on this box: %s (a restart waits for these to drain)\n' "$(ci_workers)"
    report_parked
    return 0
}

RESUME_LOCK_FD=""

# acquire_resume_lock — ONE mutating autotune-resume at a time.  The boot
# unit, the keeper's --ensure-armed and a hand --plan could otherwise
# interleave claim/re-derive/arm decisions on the same plan and arm
# record.  Non-blocking with a named refusal: the holder is doing the
# work, so queueing a second instance behind it would replay stale
# decisions.  Held to process exit; the chunk child inherits the fd, so
# the lock also covers an orphaned chunk until it exits.  --status stays
# unlocked: reading state must never queue behind a campaign.
acquire_resume_lock() {
    local _mode="${1:-}"
    mkdir -p "$STATE_DIR" || return "$EXIT_PAUSED"
    if ! command -v flock >/dev/null 2>&1; then
        printf 'REFUSING: flock is unavailable — not running autotune-resume unlocked\n'
        return "$EXIT_PAUSED"
    fi
    if ! exec {RESUME_LOCK_FD}>>"$STATE_DIR/autotune-resume.lock"; then
        printf 'REFUSING: cannot open %s/autotune-resume.lock\n' "$STATE_DIR"
        return "$EXIT_PAUSED"
    fi
    if ! flock -n "$RESUME_LOCK_FD"; then
        # The keeper gets no REFUSING line: for it a live holder is the
        # campaign already moving, and main() names that as a no-op.
        if [[ "$_mode" != "keeper" ]]; then
            printf 'REFUSING: another autotune-resume holds %s/autotune-resume.lock\n' "$STATE_DIR"
            printf '  it owns the plan/claim/arm decisions until it exits — nothing was touched\n'
        fi
        return "$LOCK_BUSY"
    fi
    return 0
}

# Argument parsing only; the default action is the unit's ExecStart.
main() {
    local _lock_rc=0
    case "${1:-}" in
        --plan)
            acquire_resume_lock || _lock_rc=$?
            if (( _lock_rc == LOCK_BUSY )); then return "$EXIT_PAUSED"; fi
            (( _lock_rc == 0 )) || return "$_lock_rc"
            reset_restart_count; write_plan ;;
        --status)  show_status ;;
        --ensure-armed)
            acquire_resume_lock keeper || _lock_rc=$?
            if (( _lock_rc == LOCK_BUSY )); then
                printf 'keeper: another autotune-resume holds the instance lock - '
                printf 'the campaign is already moving, nothing to do\n'
                return 0
            fi
            (( _lock_rc == 0 )) || return "$_lock_rc"
            ensure_armed ;;
        "")
            acquire_resume_lock || _lock_rc=$?
            if (( _lock_rc == LOCK_BUSY )); then return "$EXIT_PAUSED"; fi
            (( _lock_rc == 0 )) || return "$_lock_rc"
            run_plan ;;
        --help|-h) usage; return 0 ;;
        --version|-V) printf 'autotune-resume %s\n' "$VERSION"; return 0 ;;
        *) printf 'ERROR: unknown argument: %s\n' "$1"; usage; return "$EXIT_USAGE" ;;
    esac
}

main "$@"

# end of file
