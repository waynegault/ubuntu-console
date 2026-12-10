#!/usr/bin/env bash
# shellcheck shell=bash
# ==============================================================================
# _tac-bin-lib.sh — the ONE home for helpers the standalone bin/ scripts share.
# ==============================================================================
# Source by realpath so the helper resolves whether a script is reached through
# its ~/.local/bin symlink, the generated exec shim, or the repo path directly:
#
#     source "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/_tac-bin-lib.sh"
#
# install.sh links bin/* into ~/.local/bin, so this companion is installed
# alongside the scripts that source it (and the realpath form finds the repo
# copy either way).
#
# This file sets NO shell options: a sourced file must not change the caller's
# errexit/pipefail/nounset, so each script keeps its own `set` line.
#
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 56
#   v56 (2026-12-10): `_tac_ci_gate` — the card must be OURS before a bench or a sweep, and the
#     operator chooses how.  Wayne, verbatim: "keep refuse-by-default ... give the option to
#     either cancel the ci and run the bench/autotune or wait for the ci to finish first.  I
#     never want bench or autotune to run whilst something like ci is running."  So the arms are
#     CANCEL (gh run cancel on the in_progress runs, named as they go), WAIT (the one in-flight
#     predicate, bounded), or REFUSE — and REFUSE is the default, the answer to no question
#     asked, and what a spent wait returns.  There is no arm that measures anyway: the old
#     pre-flight waited 300 s, WARNED that rows would be "stamped INDICATIVE", and returned 0
#     while the clean-room refused one line later for the same runner (measured 18:18-18:24,
#     `model autotune 3`, log autotune-20261210-181818-rows-3_to_3.log) — a promise the run
#     never kept.  The choice is ASKED of the operator and never taken; a non-tty run refuses.
#   v55 (2026-12-10): the runner refusal no longer DISARMS the restore it then asks for.
#   v55 (2026-12-10): the runner refusal no longer DISARMS the restore it then asks for.  It
#     cleared `_TAC_CLEANROOM_ENTERED` and called `_tac_cleanroom_restore`, whose guard is
#     `ENTERED == 1`, so the restore was a no-op while its own comment said "runners held so
#     far released".  Measured 18:18-18:24 in `model autotune 3`
#     (autotune-20261210-181818-rows-3_to_3.log): the entry switched the fleet primary to the
#     hosted model and stopped the chat lane, the hold then found runner 454 mid-job and
#     refused with 7, and the box kept BOTH — fleet on the paid lane with its slot intact, the
#     chat lane down, and no restore line anywhere — until `fleet-model.sh reconcile` was run
#     by hand.  `restore` now decides from the RECORD (a switch, a stopped watchdog/tenant/
#     runner, a held runner) rather than from that one flag, and the refusal no longer clears
#     it first.
#   v54 (2026-12-10): the clean-room's fleet restore falls back to the REAL checkout when the
#     run's frozen snapshot no longer has a fleet-model.sh — and says so.  Measured the same
#     day: a finished `autotune-rows.sh 3` left the fleet on the sweep model with its slot
#     intact and nothing on disk explaining it.  A long run executes from
#     /tmp/llm-harness-snap.*, and another run's cleanup reaps those trees BY AGE, so a run
#     can outlive its own copy of the tool; the old `if [[ -f ]]` then skipped the restore in
#     SILENCE, which is the one outcome nobody can see.  The slot is an absolute path and
#     `restore` is idempotent, so the real checkout answers; only when neither copy exists
#     does it refuse by name with the command a human needs.  untested until now: no case
#     exercised the fleet switch-or-restore path at all.
#   v53 (2026-12-10): a `-12` (-ENOMEM) that lands AFTER the model load no longer refuses
#     a card that then served.  The gate superseded a critical line only when it was older
#     than the newest load, so a residency refusal raised mid-generation — the normal shape
#     on a card sized near its ceiling — had nothing to supersede it.  Measured 17:12:58 on
#     XPS15-9520: `dxgkio_make_resident: Ioctl failed: -12` at boot 503589.847, 0.7 s after
#     the ctx-20480 load stamp (503589.14), and that same launch reported 28.76 tps eight
#     seconds later; `model bench` refused model 2 of 18 and discarded a three-context quick
#     scan, labelled "refused BEFORE any launch".  A completed generation now stamps a
#     `serve` watermark (`_tac_dxg_record_model_served`, written by bench_once /
#     bench_once_multi) and `_tac_dxg_alloc_watermark` takes the newer of it and the
#     witnessed-OOM stamp for the `-12` arm.  `-75` and wait timeouts stay fatal, and a
#     `-12` newer than the newest proof still refuses, so nothing was widened blindly.
# Module Version: 52
#   v52 (2026-12-10): a CI job in flight refuses the sweep BEFORE the fleet switch and before
#     any stop, as a PURE READ.  On 05:40:25 the entry switched the fleet primary and stopped
#     the serving lane, and only then did the runner hold name a busy runner and return 7 —
#     a chat-lane outage for a sweep that measured nothing.  The later hold still asks the
#     same question (a job can start in the gap) and still releases what it held.
#   v51 (2026-12-10): the exclusive VRAM-baseline verdict charges a gap to a PROCESS only
#     when one can be NAMED (`_tac_cuda_contenders`: CUDA llama builds by exe, unioned with
#     compute-apps).  Measured 2026-12-10 12:33-12:47 on the XPS15-9520: `model bench`
#     measured row 1, then refused rows 2-18 for 15 minutes with a 1431 MiB gap and an
#     EMPTY "Held by:" list — that gap was the run's own post-boot dxgkrnl drift (row 1
#     spent 27 of 60 CUDA cycles), so no process held the card and the run should have
#     sized against the free figure it had.  An unattributed gap now passes as
#     reason=post-boot-drift (with drift_mib=); a named holder still refuses.  A
#     shared-memory box keeps the byte bound (its total is one boot's carve of the pool),
#     and the census arm is untouched.
# Module Version: 50
#   v50 (2026-12-10): `_tac_cleanroom_runners_in_flight` is the ONE reader of "is CI busy".
#     autotune-rows' pre-flight wait counted `Runner.Worker` processes while the clean-room
#     refused on a Worker log written in the last two minutes, so the pre-flight announced
#     "CI runner idle" one line before the clean-room refused with 7 (measured 2026-12-10
#     05:47:51, `model autotune 1`: exit 5, nothing measured).  The wait now asks the same
#     predicate the refusal does.
# Module Version: 49
#   v49 (2026-12-10): a CI runner that is NOT a systemd unit is counted, and when it is
#     mid-job the clean-room REFUSES rather than reporting "0 runner" over a busy box.
#     The hold enumerated actions.runner.* units only, and this box runs neither runner
#     that way: `Runner.Listener run` under a supervisor, no unit in either scope.  So
#     `model bench` printed "Clean-Room Isolated (0 tenant, 0 runner, 0 watchdog held)" at
#     00:57 while a 105-file unit suite (since 00:48) and a 2 h+ integration job were both
#     running, the bench's 45 G row loaded beside them, and at 01:19-01:23 a CI job on THIS
#     box started llama.cpp's own server tests and a second llama-server on the shared card
#     dropped the bench's load to ~1 MiB/s.  Two failures, two answers:
#       * a mid-job runner is a REFUSAL.  The 2026-11-30 rule (never kill CI) gives a stop
#         the safe direction of "leave it"; it gives a measurement the opposite one — a
#         row taken beside CI is contaminated (8-15x, measured 2026-11-04), so there is no
#         honest reading to take.  The running job is left to finish (bounded by its own
#         run) and nothing is measured.
#       * an IDLE runner is named and held at SIGSTOP — restorable (SIGCONT, idempotent,
#         journalled and listed in the restore) where a kill is not, so this needs no
#         busier type and no workflow-suspension API.
#     A runner process is identified by its EXE, never argv (argv is forgeable; the same
#     rule _tac_cuda_server_pids uses): the listener's own binary, .../bin/Runner.Listener.
#     A job's `Runner.Worker spawnclient <n> <n>` execs Runner.Worker, a different binary,
#     so one runner can never be counted twice (busy and idle).  A $3 == "run" argv test
#     was tried and is wrong here: this box's cmdline carries only `Runner.Listener run`
#     (measured 2026-12-10), so $3 is empty and the filter matched nothing.
#       * systemctl stub:        no census (a stub must not ask the real /proc), and a pid
#                                reaches the hold only through the test's own census
#   v48 (2026-12-08): the runner hold sees BOTH systemd scopes.  It enumerated
#     `systemctl --user` only, while systemd/runner-cpu-isolation.conf declares its drop-in
#     destinations as `system/actions.runner.*` — i.e. it prepares SYSTEM units, whose
#     <unit>.d lives in /etc/systemd/system.  A runner installed that way was invisible to
#     this hold and to bin/ci-runner-guard.sh, so it would have competed for CPU through
#     every measured row while both reported nothing to hold (unproven as a live failure:
#     no actions.runner.* unit exists on this box in either scope today, which is precisely
#     why the mismatch survived).  Listing needs no privilege in either scope; a system
#     unit's stop/start goes through `sudo -n` (seam: _TAC_CLEANROOM_SUDO) and a refusal is
#     NAMED, so a box without passwordless sudo reads as "could not hold", never as "clear".
#     Under a `systemctl` function stub the system half is refused outright, because no such
#     stub can cover the sudo path a test must never take.
# Module Version: 47
#   v47 (2026-12-08): _tac_cleanroom_drain_card settles on a TOLERANCE BAND (default
#     64 MiB, TAC_CLEANROOM_DRAIN_TOL_MIB) instead of three bit-exact consecutive
#     readings.  On the unified-memory box memory.used never repeats — the WSL2
#     compositor holds 1.6-2.4 GiB and drifts (idle samples 2026-12-08: 1639 1619 1608
#     1591 1612 1606 1604 1607 1608 1606 1605 1626) — so the equality form returned 1 on
#     every run and stamped EVERY row INDICATIVE via AUTOTUNE_DRAIN_UNSETTLED.  The
#     autotune-1 run of 2026-12-08 printed "still moving (2347 MiB) after 30s" beside a
#     census that proved single tenancy (tenant_count=0, held 2361 of 6144).  The teeth
#     that matter are kept: a tenant still unloading moves hundreds of MiB per sample.
#   v46 (2026-12-07): _tac_suspend_journal creates its log directory and can no longer
#     fail its caller.  It appended to `${TAC_SUSPEND_JOURNAL:-/home/wayne/logs/…}` without
#     creating the directory, and this box had no /home/wayne/logs at all, so the append's
#     redirection failed — and under the `set -e` a BATS test body runs under, that took the
#     HOLD down with it ("suspend: NOT HELD — no marker" followed by the failed append, two
#     reds in 08-autotune-workload).  The suite's own contract case missed it because it
#     invokes the acquire through `bash -c` without errexit.  Journalling is best-effort by
#     definition: the directory is now created, and a write that still cannot land loses
#     the audit line, never the hold.
# Module Version: 45
#   v45 (2026-12-04): _tac_dxg_health_check reads the kernel stamp from the BRACKETED
#     field, not from $1.  printk pads the seconds to five characters, so a line from the
#     first ~2.7 h of a boot reads `[  152.418664]` and $1 is a bare `[`: the stamp parsed
#     as 0, which the filter treats as unparsable and KEEPS, so the stale-after-load
#     filter and the OOM watermark were both inert for short uptimes.  Measured on
#     XPS15-9520: six `dxgkio_reserve_gpu_va: Ioctl failed: -75` lines at boot+152..164 s
#     refused `model bench` at 16:19, 25 minutes after a 3B model had loaded cleanly at
#     16:15 and while nvidia-smi read the card healthy — the remedy offered was a needless
#     WSL restart.  The fixtures used five-digit `[13909.570765]` stamps, which are
#     unpadded, so the suite could not disagree; padded cases are added beside them.
# Module Version: 44
#   v44 (2026-12-04): _tac_cleanroom_drain_card returns 1 when VRAM is still moving when
#     its bounded window closes, and _tac_cleanroom_enter exports AUTOTUNE_DRAIN_UNSETTLED=1
#     so the rows stamp INDICATIVE.  Measured 2026-12-03 (row-5 run): the drain printed
#     "still moving (4311 MiB) after 30s", the census baseline then read verdict=pass, and a
#     stale GPU process was killed later in row 5 — the term that is supposed to prove
#     single-tenancy passed without proving it.  A stable drain, an unreadable card, and a
#     host with no nvidia-smi still return 0: only a card seen MOVING is a refusal to certify.
#   v43 (2026-12-03): _tac_suspend_held logs a HELD pid ONCE per process, not once per
#     call.  The quiet gate, the pre-flight and the acquire all ask the same question, so a
#     1-row autotune printed "suspend: HELD by live pid 2711803" three times before its first
#     launch (measured 2026-12-03 14:45:30/33/34).  The first answer is the audit; a repeat
#     of the same pid+file names nothing new, and the not-held/stale branches are untouched.
#   v42 (2026-12-03): _tac_cleanroom_enter REFUSES to stand the box down for another
#     tenant's run, and _tac_gpu_foreign_owner / _tac_gpu_lock_holder are the bin-side
#     readers of the investigator's GPU lock.  Measured 2026-12-03 10:48-10:50 in
#     ubuntu-console: `model autotune 10 11` passed the census baseline (6016 MiB held,
#     cap 6144), stood down both census tenants, three CI runners, the watchdog timers,
#     and the chat lane, and THEN the batch halted on exit 5 — "GPU owned by another
#     agent's run (investigator GPU lock, pid 4041945)", an ingest that had been live
#     since 00:13.  The baseline judges VRAM; it cannot see a lock whose holder has not
#     allocated yet, so the tear-down was spent for a run that could never measure.
#     A refused enter returns 5 and records NOTHING as entered, so restore() is a no-op
#     and the fleet-model switch never happens.
# Module Version: 41
#   v41 (2026-12-02): _tac_cuda_lane_units' CONTRACT is now stated as what it does.  It lists
#     the primary lane WHATEVER TIER IT IS, then the CUDA-tier tail: intel-xe-cuda declares an
#     Xe lane as its primary, so on the XPS that lane is the only one a caller can act on, and
#     a "CUDA-only" list would empty itself there.  No behaviour change — a box-blind case in
#     tests/unit/101-uncovered-pure-helpers.bats asserted the CUDA-only reading and failed on
#     the XPS while passing on the ASUS, so the fix is the case plus this contract.
#   v40 (2026-11-30): the clean-room runner hold checks whether a JOB IS IN FLIGHT before
#     stopping a runner.  `is-active` is true whenever the listener is up, so the hold killed
#     CI mid-run: measured 11:22:51, the sweep took wsl-console-arm64 down 1s into its job and
#     GitHub recorded the run as `failure` (exit 143, "The runner has received a shutdown
#     signal") with 514 BATS cases passed and NONE failed -- a killed job is indistinguishable
#     from a broken commit to every reader of the run icon.  The same sweep at 10:36:34 stopped
#     all three runners mid-flight.  Each job writes `_diag/Worker_<ts>-utc.log`, so a Worker log
#     with an mtime inside two minutes means hold-off; a contended reading is a cost, a killed CI
#     run is a false red on main.
#   v39 (2026-11-25): _tac_dxg_health_check tracks ephemeral autotune model-load and
#   v39 (2026-11-25): _tac_dxg_health_check tracks ephemeral autotune model-load and
#     witnessed allocation-OOM monotonic watermarks (_tac_dxg_record_model_load /
#     _tac_dxg_record_oom_refusal).  An in-sweep candidate OOM (e.g. row 4 beam search
#     1024/512 asking cudaMalloc for 101,566 MiB) causes WSL2 dxgkrnl to log
#     `dxgkio_make_resident: Ioctl failed: -12` (-ENOMEM) into dmesg while ephemeral
#     spawns log to /tmp/at-*.log rather than journalctl --user; stamping the monotonic
#     clock on witnessed allocation refusals and healthy /health loads keeps candidate
#     OOMs from falsely halting rows or batches as adapter corruption while preserving
#     hard refusals on -75 (EOVERFLOW), wait timeouts, and unwitnessed -12 errors.
# Module Version: 38
#   v38 (2026-11-25): the runner hold leaves a JOURNAL, not only a stopped-list.  CI-RUNNER-OFFLINE-001:
#     two autotune sweeps were hard-killed (00:13, 00:47) and restore() never ran, so all three
#     actions.runner.* units stayed down and ubuntu-console CI received nothing.  Each hold now
#     logs `clean-room: runner-hold-request <unit> pid=<pid> ts=<epoch>`; bin/ci-runner-guard.sh
#     restarts a unit whose requester is gone and whose record is past the TTL.
# Module Version: 37
#   v37 (2026-11-23): _tac_dxg_health_check treats a critical dxg line OLDER than the
#     newest successful model load as superseded, not current.  One stale
#     `dxgkio_create_allocation: -12` from 16:47 refused the 17:39 sweep at preflight —
#     nothing was attempted — while two lanes loaded cleanly at 17:41, and the batch
#     reported "the adapter stalled" for a run that never launched.  A line still newer
#     than the last load, or any line whose stamp cannot be read, is refused as before.
#   v36 (2026-11-18): the VRAM baseline reads EVERY card, not the first one.  It used
#     `memory.free | head -1` and `memory.total | head -1`, so on a box with more than one
#     NVML device it judged card 0 and ignored the rest — the XPS's discrete RTX 3050 Ti is
#     such a device.  The reading is now the MOST-CONSTRAINED card (least free, with its own
#     total), which is identical on a one-device box.  It also honours TAC_SMI_BIN, the seam
#     _tac_gpu_used_mib already had: without it no suite could drive this reader at all.
#     What it still cannot see: the Dell's Iris Xe is served through oneAPI and never appears
#     in an NVML table, which is why the Xe lanes are keep-units there, not census tenants —
#     the gate can only speak about devices the driver reports.
# Module Version: 35
#   v35 (2026-11-18): _tac_cuda_lane_unit / _tac_cuda_lane_units — ONE definition of this
#     box's CUDA lane(s): LLAMA_CUDA_LANE_UNIT, else TAC_HOST_PRIMARY_LANE, then the
#     llama-cuda-* entries of LLAMA_LANE_SPECS.  Six callers each carried the XPS box's
#     unit name (llama-cuda-llama32-3b-chat.service) as a fallback in code shared with the
#     ASUS box; with the profile absent they would have held down another machine's lane
#     and reported success.  Every consumer now refuses an empty answer instead.
#   v34 (2026-11-17): the CUDA cycle COUNT is not part of the adapter-health verdict.
#     _tac_adapter_health_check refused on a spent ledger, which made `model autotune`
#     exit before probing anything even after scripts/autotune-model.sh and
#     scripts/run-autotune-batch.sh stopped halting — a THIRD copy of one threshold, and
#     a green suite over the other two said nothing about it.  The count is now printed
#     as a note and the verdict rests on the two signals that name an event: the
#     consecutive-stall ceiling and dxgkrnl errors in the kernel log.  A spent ledger is
#     answered where it belongs — bin/autotune-rows.sh reads it at the start and arms
#     bin/wsl-restart.sh, because it is a boot-scoped budget.
#   v33 (2026-11-15): _tac_vram_baseline_verdict matches holders against the census UNION
#     LLAMA_LANE_KEEP_UNITS, and excludes keep units from tenant_count.  The old match was
#     census-only, which read as correct only while the census wrongly NAMED the kept
#     embedding lane; once the census became SPECS-KEEP the kept lane was resident-and-omitted
#     by design and every run refused it as `unlisted-holder`.  `unlisted` still means a holder
#     nobody asked for, so a stranger is still refused.
#   v32 (2026-11-15): (no behavioural change) the swallow markers moved to their own comment
#     lines above each rm, because the inline form pushed both past 120 chars and tripped the
#     §18.3 count ratchet; the ratchet is right, the comment was too long.
#   v31 (2026-11-15): _tac_suspend_held CLEARS a marker whose owner is dead.  It always answered
#     liveness correctly and left the file in place, so every caller that only READS (the
#     watchdog's cuda_suspended, the arbiter's begin check) re-reported the same dead owner on
#     every tick — 25 times in one night on pid 3495129, which had been gone for hours.  The
#     acquire path already overwrote on takeover, so the file survived exactly where NOTHING took
#     over, which is the case with no other cleaner.  The /proc answer the reader just computed is
#     the justification: an acquirer writes its OWN live pid, so the rm cannot delete a live hold.
#     Both dead branches (gone pid, unreaped Z/X) clear.
#   v30 (2026-11-15): the EXPIRED refusal names the AGE in minutes, ceil'd, so a reader of the
#     watchdog log can tell "three minutes stale" from "twenty-five hours stale" without
#     arithmetic.  The 2026-11-14 16:56:48Z refusal printed ttl=1794585852 now=1794675408 and
#     the only way to learn it was 24.9h past a 6h TTL was to convert two epochs by hand — which
#     is why the record's age went unremarked for a day.  Presentation only: the predicate above
#     it (now > ttl) is untouched and still returns 1, so no behaviour changes.
#   v29 (2026-11-14): the v28 predicate and the fleet sweep move OUT of _tac_cleanroom_enter into
#     _tac_cleanroom_stops_allowed / _tac_cleanroom_switch_fleet.  Inlining v28 took the function
#     to 143 lines and tripped the §18.3 ratchet (41 -> 42 functions over 100 lines); the ratchet
#     was right that the rise was my new code rather than the corpus growing.  No behaviour change.
#   v28 (2026-11-14): the TAC_TEST_TMPDIR refusal has an OPT-IN SEAM, and the seam cannot
#     open outside a test.  v27 refused every clean-room stop under TAC_TEST_TMPDIR, which
#     is right for production safety and wrong for coverage: every bats suite sets that
#     variable, so no suite could observe the stop ORDER at all (case 85 went red on
#     75b5d3ad and stayed red -- the refusal fires upstream of the stub the case installs).
#     TAC_CLEANROOM_ALLOW_STOPS=1 re-enables the stops under TAC_TEST_TMPDIR, but ONLY
#     when `systemctl` is a shell function (`declare -F systemctl`).  That is the whole
#     safety argument, and it is a property of the CALL, not a promise by the caller:
#     every stop site below invokes bare `systemctl`, never `sudo`, `bash -c`, or a
#     "$SYSTEMCTL" indirection (verified by enumeration, not by reading the list), and a
#     shell function is inherited by command substitution -- so a stub covers all of them
#     and an unstubbed `systemctl` is a binary on PATH, which fails `declare -F`.  A
#     production shell can only satisfy the predicate by defining a fake systemctl first,
#     which is not a state any script in this repo reaches.  The unsupervised-PID REAP
#     stays refused under TAC_TEST_TMPDIR regardless of the seam: a stop is restorable and
#     recorded in the stopped-list, a kill is neither, and no stub can cover it.
#   v27 (2026-11-14): _tac_cleanroom_enter REFUSES every stop when TAC_TEST_TMPDIR is set.
#     The stops are keyed on literal unit names and the host profile's lane, not on
#     LLAMA_WATCHDOG_CUDA_SUSPEND_FILE, so sandboxing the marker left them live and a
#     test took the CUDA tier down three times (18:08, 18:42, 18:50).  The lane stop is
#     guarded separately: it sits outside the AUTOTUNE_CLEAN_ROOM block, so =0 skipped
#     the revivers and tenants, still stopped the lane, and printed "DISABLED".
#   v26 (2026-11-12): _tac_adapter_health_check / _tac_cuda_cycle_check / _tac_cuda_stall_check —
#     first-check guards for WSL2 GPU adapter degradation and CUDA cycle budget exhaustion.
#   v25 (2026-11-12): _tac_cleanroom_enter accepts optional quiet flag/mode; _tac_cleanroom_msg
#     honours _TAC_CLEANROOM_QUIET=1 so pre-banner clean-room chatter can be suppressed.
#   v24 (2026-11-12): _tac_cleanroom_enter / _tac_cleanroom_restore — shared clean-room
#     isolation (fleet-model sweep, watchdog hold, census tenant stop, CI runner hold,
#     unsupervised CUDA server reap, lane stop, card drain) for autotune-rows.sh,
#     bench-rows.sh, and __model_bench.
#   v23 (2026-11-12): the suspend journal collapses newlines out of argv and bounds the
#     recorded command. An argv element can contain a newline (a shell -c script does), so
#     one acquire became several physical lines and the log stopped being one record per
#     line — which is exactly the property a reader needs to pair acquire against release.
#   v22 (2026-11-12): _tac_suspend_held answers LIVENESS from /proc/<pid>/stat, not
#     from kill -0.  EPERM: a LIVE pid owned by another user returns rc=1, and the
#     reader printed "owner pid is dead" about a running holder.  ZOMBIE: an exited
#     but unreaped pid returns rc=0, so a SIGKILLed holder's marker read "HELD by
#     live pid" forever and wedged the watchdog permanently.  Adds
#     _tac_suspend_journal: acquire/release both logged, so the litter names its writer.
#   v21 (2026-11-11): _tac_dxg_health_check — inspect dmesg ring buffer for critical WSL2
#       dxgkrnl bridge errors (-12 ENOMEM, -75 EOVERFLOW, wait_for_completion timeouts)
#       while ignoring harmless -22 EINVAL private query telemetry.
#   v20 (2026-11-11): _tac_unsupervised_cuda_pids — the resident CUDA llama-servers that
#       no systemd unit owns (a `model use` nohup launch, or a hand-started server).  The
#       clean-room uses it to clear the card before autotune instead of refusing on them.
#   v19 (2026-11-11): the second SC2034 disable (REQSTOP_TS) carries its own rationale
#       line, so the shellcheck directive is documented where the scanner reads it
#       (inspection 11.5).
#   v18 (2026-11-10): _tac_cuda_server_pids excludes CPU heartbeat servers (build-cpu),
#     preventing llama-cpu-heartbeat from being flagged as an unlisted CUDA holder.
# Module Version: 17
#   v17 (2026-11-10): _tac_cuda_server_pids excludes the Xe fleet (build-opencl),
#     the rule scripts/11d already applied.  The two copies disagreed, so the same
#     Xe embed process was a card holder for one consumer and not for the other.
#   v16 (2026-11-10): _tac_retired_reason — the tombstone's recorded WHY, not just yes/no.
#     autotune-rows honours an explicitly named row on purpose (the documented override), and
#     that override used to print nothing: measured 00:53 today, a row named by NUMBER after
#     the registry was renumbered ran `Qwen3.8-Flash-Next-Coder-cut240 …` — retired as
#     "qwen4exp.expert_count is an array, the loader reads u32 — re-convert" — and the run's
#     only word about it was silence.  The reason is what the operator's decision needs.
#   v16 (2026-11-12): _tac_suspend_held answers LIVENESS from /proc/<pid>/stat, not from
#     kill -0.  kill -0 is wrong in both directions for this question.  EPERM: a LIVE
#     process owned by another user returns rc=1, and this reader reported "owner pid is
#     dead" (measured: kill -0 1 -> rc=1 "Operation not permitted", pid 1 alive).  ZOMBIE:
#     a process that has exited but not been reaped returns rc=0, so the marker of a
#     SIGKILLed holder read "HELD by live pid" forever and wedged the watchdog with a
#     marker that could never clear (measured by Hal 2026-11-12: state Z, kill -0 rc=0).
#     /proc/<pid>/stat is world-readable and states the lifecycle directly; the zombie test
#     must precede any kill -0 branch or it is unreachable.  Unclassifiable -> HELD.
#   v15 (2026-11-08): _tac_heavy_job_busy_from / _tac_heavy_job_busy — is a heavy job holding
#     the box?  LLAMA-LANE-CONTENTION-001 needs the watchdog to ask before it restarts a lane
#     (measured 2026-11-04: two starts and two stops in six minutes under a live campaign, the
#     lane left failed).  The TEXT is the signal, not the exit status: `heavy-job --status`
#     exits 0 either way (measured 2026-11-08), so an exit-status test reads "free" always.
#   v14 (2026-11-06): _tac_gpu_used_mib honours TAC_SMI_BIN.  `timeout` execs a binary, so
#     a shell-FUNCTION nvidia-smi double is invisible to it — tests/unit/57's six
#     "vram gate" cases read the real card, the open-gate controls failed and the
#     fail-closed cases passed vacuously.  The seam makes the double reachable and lets a
#     caller name the binary explicitly; unset is unchanged PATH resolution.
#   v13 (2026-11-06): the nvidia-smi timeout wrappers are split at the wrapper so no
#     call sits on a line over 120 characters (18.3 counter 8.1.8).  Behaviour unchanged: the
#     continuation is whitespace inside a command substitution, so the arguments are identical.
#   v11 (2026-11-05): the VRAM BASELINE lives here, because the row script and BOTH batch
#   wrappers need it and only this file is sourced by all three (11d is a profile module
#   the wrappers do not load).  Identity comes from the PROCESS TABLE, not nvidia-smi:
#   `--query-compute-apps` prints "No running processes found" on this WSL2 box even at
#   36 GiB used (measured 2026-11-05), so a census built on it had no holders to check
#   and its identity rule was vacuous.  Adds _tac_cgroup_unit (the LEAF unit — the first
#   `.service` segment is user@1000.service), _tac_cuda_server_pids, the holder list, the
#   exclusive/census verdict, and a bounded wait.  Also adds the autotune TOMBSTONE
#   readers, so every entry point — not only the resume loop — can honour a retired row.
#   v10 (2026-11-03): _tac_suspend_release waits (bounded) for gpu-busy.sh to report no
#   foreign holder BEFORE unlinking the marker.  Measured at 22:34:13: the marker was
#   released while gpu-busy still named the just-finished autotune, so the watchdog took
#   its designed "GPU busy -> stop the serving lane" path and killed the CUDA tier seconds
#   before the card freed; the lane then waited for the next 5-minute tick.  Releasing the
#   claim is not the same event as the card going idle.  Fail-OPEN at the deadline
#   (TAC_SUSPEND_RELEASE_WAIT_S, default 30s): a marker that outlives its owner is worse
#   than one early release, and an EXIT trap must not hang a run.
#   v9 (2026-11-03): _tac_suspend_owner_is_ancestor - the row runner no longer reports a hold
#   its OWN batch takes for the whole sweep as "another run" threatening the measurement.
#   v8 (2026-11-02): a follow-up edit folded into the same unpushed commit, so the marker
#   moves again — the guard compares against HEAD, and a folded edit is a new change.  The
#   edit itself: the token parse stripped `ttl=` from `$_ttl` instead of `$_tok`, so every
#   record read MALFORMED and a refusal looked like a decision.  Behaviourally that is the
#   one line below; the test that would have caught it now asserts the REASON for a refusal,
#   not the refusal (tests/integration/04-watchdog.bats).
#   v7 (2026-11-02): the requested-stop READER.  The investigator writes
#   "requested-stop pid= start= ttl= unit= ts=" before every lane stop it asks for
#   (pipeline/gpu/_lock.py:186, called from _exclusive.py:645), and its own reader
#   (read_requested_stops) has ZERO production callers — so the console's gated-lane
#   decision consulted only gpustop_active() (ours) and gpu_claim_held() (a probe of the
#   PRESENT: the kernel drops the flock on release, so a stop taken in the claim's last
#   seconds reads as "free").  This adds _inv_requested_stop_path, _inv_proc_start_epoch,
#   requested_stop_active and requested_stop_consume.  The start-time comparison converts
#   /proc/<pid>/stat field 22 from CLOCK TICKS to the epoch the writer stored — see
#   _inv_proc_start_epoch for why getting that backwards refuses every genuine request.
#   v6 (2026-10-12): the GPU-availability mechanism moved HERE, reviewed and tested —
#   `_tac_gpu_used_mib` (multi-GPU-safe most-used reading; empty = unreadable),
#   `_tac_gpu_wait_foreign_clear` (bin/gpu-busy.sh --json, exit-code contract; excludes
#   our own fleet, so our lane's ~3.4 GiB reads free) and `_tac_gpu_wait_used_below`
#   (bounded, fails CLOSED on unreadable, ABORTS non-zero with the last reading on
#   exhaustion).  The same gate had been hand-rolled inline three times in one day,
#   each copy wrong differently (fall-through; an unsatisfiable sub-1500-MiB-before-
#   suspend precondition that polled 5.6 h; a multi-line reading that never matched on
#   a multi-GPU box).  Callers use these instead of a hand-written VRAM threshold.
#   v5 (2026-10-11): the CUDA-suspend marker carries its holder's PID, and
#   _tac_suspend_held is the ONE rule acquirers and readers share — HELD only when
#   the marker exists, carries a numeric pid, and that pid is alive.  Before v5 the
#   pid sat in a companion file and readers tested only the marker's EXISTENCE, so a
#   holder killed with SIGKILL (its EXIT trap never runs) left the lane down for
#   hours.  The acquire write is now atomic (temp + rename in the same directory,
#   /dev/shm) because "empty" is NOT HELD and a torn write would restart the lane
#   mid-bench; release is idempotent and owner-checked.
# ==============================================================================

# log — one timestamped line, parameterised so every caller keeps its EXACT
# format.  The five copies this replaced differed only in tag, date format and
# sink; those are read from variables at CALL time:
#   TAC_LOG_TAG     tag rendered as [tag]; unset/empty = no tag
#   TAC_LOG_DATE    the date(1) argument string
#                   (default: the console's '+%Y-%m-%d %H:%M:%S')
#   TAC_LOG_TO_FILE 1 = append to TAC_LOG_FILE; unset/other = stdout
#   TAC_LOG_FILE    destination when TAC_LOG_TO_FILE=1; empty = emit nothing
log() {
    local _ts _line
    _ts=$(date "${TAC_LOG_DATE:-+%Y-%m-%d %H:%M:%S}") || return 0
    if [[ -n "${TAC_LOG_TAG:-}" ]]
    then
        _line="$_ts [${TAC_LOG_TAG}] $*"
    else
        _line="$_ts $*"
    fi
    if [[ "${TAC_LOG_TO_FILE:-0}" == "1" ]]
    then
        [[ -n "${TAC_LOG_FILE:-}" ]] || return 0
        printf '%s\n' "$_line" >> "$TAC_LOG_FILE"
    else
        printf '%s\n' "$_line"
    fi
}

# _free_mib — free VRAM on the CUDA card in MiB (empty when the probe fails).
_free_mib() {
    # swallow-ok: a failing nvidia-smi leaves _free empty, and the numeric guard in the wait loop is what decides — the probe's own error adds nothing
    timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" 2>/dev/null \
        nvidia-smi --query-gpu=memory.total,memory.used --format=csv,noheader,nounits \
        | awk -F', *' '{print $1 - $2; exit}'
}

# _inv_gpu_lock_path — the investigator's cross-process GPU lock path.
# Precedence mirrors config/paths.gpu_lock_path() exactly; the probe that uses
# it is existence-gated because `flock -n` also fails on a missing path.
_inv_gpu_lock_path() {
    printf '%s\n' "${INVESTIGATOR_GPU_LOCK:-${INVESTIGATOR_PRODUCTION_OUTPUT:-$HOME/investigator/production}/runtime/gpu.lock}"
}

# _tac_gpu_lock_holder — the pid the investigator recorded in its lock file, or empty.
# The body is ADVISORY: ownership is decided by the flock below, never by this record,
# because the file outlives the process that wrote it (measured 2026-11-22).
_tac_gpu_lock_holder() {
    local _lock_path
    _lock_path="$(_inv_gpu_lock_path)"
    [[ -r "$_lock_path" ]] || return 0
    # A lock file that vanished between the -r test and here yields no pid,
    # swallow-ok: and empty IS "unknown holder" for the caller — the flock decides
    tr -dc '0-9' < "$_lock_path" 2>/dev/null || true
}

# _tac_gpu_foreign_owner — 0 when a FOREIGN process holds the investigator's GPU lock.
# The module carries the same rule (scripts/11d-llm-gpu.sh::__llm_gpu_foreign_owner) for
# the console's function tree; this is the reader for bin/ scripts, which source this
# library and not that module.  Both are existence-gated — `flock -n` also fails on a
# missing path, so a failed probe with no file is NOT "held" — and both probe with the
# same non-blocking flock, pinned together by tests/unit/12-gpu-exclusivity.bats.
_tac_gpu_foreign_owner() {
    local _lock_path
    _lock_path="$(_inv_gpu_lock_path)"
    [[ -e "$_lock_path" ]] || return 1
    # swallow-ok: a failed flock IS the "held by another owner" answer this predicate reports
    if flock -n "$_lock_path" -c true 2>/dev/null; then
        return 1   # we took it, so nobody else holds it
    fi
    return 0
}

# ── requested-stop attribution — WHO asked for a lane to go down ─────────────
# The investigator records ONE line per lane stop it requests, BEFORE its own
# `systemctl stop` (pipeline/gpu/_exclusive.py:645 records, then _stop_lane stops):
#
#   requested-stop pid=547448 start=1793592880 ttl=1793614480 \
#                  unit=llama-cuda-qwen3coder-30b-chat.service ts=1793593809
#
# It is the only instrument that names a requester AFTER the claim is gone: the kernel
# drops a flock on release, so gpu_claim_held() answers "free" from then on, and a stop
# taken inside the claim's last seconds is invisible to every probe of the PRESENT.
# Measured 2026-11-02: the guard read the flock as held at 02:46:58, it was gone by
# 02:52:11, and the stop in between could not be attributed by any console-side probe.
#
# VALID means: unit matches, `now <= ttl`, the pid is ALIVE, and its start epoch equals
# the recorded `start=` (so a recycled pid cannot inherit the line).  Anything else is
# NOT "no request was made" — it is "no longer attributable" — so every rejecting reason
# is LOGGED and the caller proceeds exactly as it did before.

# _inv_requested_stop_path — the record's path.  SAME DIRECTORY as the lock, derived
# from it rather than repeated, so one production root moves both.  The override name is
# the WRITER's (pipeline/gpu/_lock.py:59), not a console invention: a sandbox that
# relocates the lock must relocate the record with it, or the reader reads an empty
# file and every stop looks unattributed.
_inv_requested_stop_path() {
    printf '%s\n' "${INVESTIGATOR_REQUESTED_STOP:-$(dirname "$(_inv_gpu_lock_path)")/requested-stop}"
}

# _inv_proc_start_epoch <pid> — the SAME epoch `record_requested_stop` stores in
# `start=`, or EMPTY when it cannot be computed.
#
# THE UNITS ARE THE TRAP.  The writer stores process_start_epoch(), which is
# btime + (/proc/<pid>/stat field 22 in CLOCK TICKS) — i.e. EPOCH SECONDS.  Field 22 on
# its own is a tick count since boot, so comparing `start=` with field 22 directly
# compares seconds with ticks and refuses EVERY genuine request, which then reads
# exactly like "no request was made" — the failure this reader exists to end.  Convert
# the way the writer converts, including its integer division.
_inv_proc_start_epoch() {
    local _pid="$1" _stat _btime _clk _rest _ticks _k _v _ignored
    local -a _fields
    [[ "$_pid" =~ ^[0-9]+$ ]] || return 0
    read -r _stat < "/proc/$_pid/stat" || return 0   # a dead pid has no stat line; empty IS the answer
    # comm (field 2) is parenthesised and may contain spaces or ')', so count from the
    # LAST ')': the field after it is state (field 3), which makes field 22 index 19.
    _rest="${_stat##*)}"
    read -r -a _fields <<<"$_rest"
    _ticks="${_fields[19]:-}"
    _btime=""
    while read -r _k _v _ignored; do
        [[ "$_k" == "btime" ]] || continue
        _btime="$_v"
        break
    done < /proc/stat
    # swallow-ok: an unreadable CLK_TCK leaves this empty and the numeric guard below refuses; a fallback value would be a guess about the running kernel's HZ presented as a measurement
    _clk="$(getconf CLK_TCK 2>/dev/null)"
    [[ "$_ticks" =~ ^[0-9]+$ ]] || return 0
    [[ "$_btime" =~ ^[0-9]+$ ]] || return 0
    [[ "$_clk" =~ ^[0-9]+$ ]] && (( _clk > 0 )) || return 0
    printf '%s\n' "$(( _btime + _ticks / _clk ))"
}

# _inv_requested_stop_seen_path — where spent records are remembered ("<ts> <unit>").
# Beside the watchdog's other state, env-overridable so a suite can sandbox it.
_inv_requested_stop_seen_path() {
    local _dir="${LLAMA_WATCHDOG_STRIKE_DIR:-/dev/shm}"
    printf '%s\n' "${LLAMA_WATCHDOG_REQSTOP_SEEN_FILE:-$_dir/llama-watchdog.requested-stop.seen}"
}

# _requested_stop_consumed <ts> <unit> — 0 when an earlier tick already used this record.
_requested_stop_consumed() {
    local _ts="$1" _unit="${2%.service}" _f
    _f="$(_inv_requested_stop_seen_path)"
    [[ -f "$_f" ]] || return 1
    # swallow-ok: "no match" IS the not-consumed answer this predicate reports, and the file's existence is checked above, so grep's stderr carries nothing the caller can act on
    grep -qxF -- "$_ts $_unit" "$_f" 2>/dev/null
}

# requested_stop_active <unit> — 0 when a LIVE requester asked for <unit> to stop.
#
# On success it sets REQSTOP_PID and REQSTOP_TS (only on success; the caller needs both
# to log and to consume).  It writes NOTHING: a reader that mutates on read could not be
# re-run, and the falsification this function exists for is "same record, live pid →
# stamps nothing; same record, dead pid → stamps as before".
requested_stop_active() {
    local _unit="${1%.service}" _path _line _tok _newest=""
    local _pid _start _ttl _u _ts _now _actual
    local -a _toks
    _path="$(_inv_requested_stop_path)"
    [[ -f "$_path" ]] || return 1
    # Append-only, newest LAST: the last matching line is the current request.  An older
    # line for the unit cannot be newer than it, and its ttl is older too.
    while IFS= read -r _line; do
        [[ -n "${_line//[[:space:]]/}" ]] || continue
        _pid=""; _start=""; _ttl=""; _u=""; _ts=""
        read -r -a _toks <<<"$_line"
        for _tok in "${_toks[@]}"; do
            case "$_tok" in
                pid=*)   _pid="${_tok#pid=}" ;;
                start=*) _start="${_tok#start=}" ;;
                ttl=*)   _ttl="${_tok#ttl=}" ;;
                unit=*)  _u="${_tok#unit=}" ;;
                ts=*)    _ts="${_tok#ts=}" ;;
                # Anything else is prose or a field a newer writer added: the five above
                # are the whole contract, and an unknown token must not be one of them.
                *) ;;
            esac
        done
        [[ "${_u%.service}" == "$_unit" ]] || continue
        _newest="$_pid $_start $_ttl $_ts"
    done < "$_path"
    [[ -n "$_newest" ]] || return 1
    read -r _pid _start _ttl _ts <<<"$_newest"
    if [[ ! "$_pid" =~ ^[0-9]+$ || ! "$_ttl" =~ ^[0-9]+$ || ! "$_ts" =~ ^[0-9]+$ ]]
    then
        log "requested-stop: the record for ${_unit}.service is MALFORMED" \
            "(pid=${_pid:-?} ttl=${_ttl:-?} ts=${_ts:-?}) — not attributable"
        return 1
    fi
    _now="$(date +%s)"
    if (( _now > _ttl ))
    then
        log "requested-stop: the record for ${_unit}.service EXPIRED" \
            "(ttl=$_ttl, now=$_now, age=$(( (_now - _ttl + 59) / 60 ))m, pid=$_pid) — not attributable"
        return 1
    fi
    if [[ -z "$_start" || "$_start" == "unknown" ]]
    then
        log "requested-stop: the record for ${_unit}.service (pid $_pid) carries NO start time" \
            "— a recycled pid could own it, so it is not attributable"
        return 1
    fi
    if ! kill -0 "$_pid" 2>/dev/null   # swallow-ok: a failed kill -0 IS the "not alive" answer this predicate reports
    then
        log "requested-stop: requester pid $_pid for ${_unit}.service is GONE — not attributable"
        return 1
    fi
    _actual="$(_inv_proc_start_epoch "$_pid")"
    if [[ "$_actual" != "$_start" ]]
    then
        log "requested-stop: pid $_pid now starts at ${_actual:-unreadable}," \
            "the record says $_start — a recycled pid, not attributable"
        return 1
    fi
    if _requested_stop_consumed "$_ts" "$_unit"
    then
        log "requested-stop: the record for ${_unit}.service (pid $_pid, ts=$_ts)" \
            "was ALREADY CONSUMED by an earlier tick — not attributed twice"
        return 1
    fi
    # Set for the CALLER, not for this file: the watchdog logs the requester and then
    # consumes the record, so the two values must survive the return.  Nothing in this
    # library reads them, which is why SC2034 has to be silenced rather than obeyed.
    # shellcheck disable=SC2034
    REQSTOP_PID="$_pid"
    # SC2034 for the same reason as the pid above: the consumer is the caller.
    # shellcheck disable=SC2034
    REQSTOP_TS="$_ts"
    return 0
}

# requested_stop_consume <ts> <unit> — mark one record spent, pruning entries older than
# a day so the file cannot grow without bound.  Consumption is what keeps the record's
# 6 h TTL from masking a GENUINE death: one request may explain exactly one restart.
requested_stop_consume() {
    local _ts="$1" _unit="${2%.service}" _f _now _kept="" _line _pts
    [[ "$_ts" =~ ^[0-9]+$ ]] || return 1
    _f="$(_inv_requested_stop_seen_path)"
    _now="$(date +%s)"
    if [[ -f "$_f" ]]; then
        while IFS= read -r _line; do
            _pts="${_line%% *}"
            [[ "$_pts" =~ ^[0-9]+$ ]] || continue
            if (( _now - _pts <= 86400 )); then _kept+="$_line"$'\n'; fi
        done < "$_f"
    fi
    _kept+="$_ts $_unit"$'\n'
    # swallow-ok: an unwritable consume file degrades to "this record may be attributed twice", which the message names; there is no action a caller could take
    printf '%s' "$_kept" > "$_f" 2>/dev/null \
        || log "WARNING: cannot write the requested-stop consume file $_f — a spent record may be attributed twice"
}

# ── CUDA-lane suspend ownership (card 7d3e7b95; owner-liveness 2026-10-11) ───
# /dev/shm/llama-watchdog-cuda.suspend holds the CUDA lane down while a bench or
# autotune needs the card.
#
# v5: THE HOLDER PID LIVES IN THE SUSPEND FILE ITSELF, and liveness is decided by
# the READER through _tac_suspend_held, so acquirers and readers share ONE rule.
# Until v5 the pid sat in a companion "<file>.owner" and every READER tested only
# that the suspend FILE EXISTED — so a holder killed with SIGKILL, whose `trap …
# EXIT` therefore never ran (unlike bin/heavy-job's flock, which the kernel
# releases on death), kept the lane down until a human noticed.  Measured
# 2026-10-11: the CUDA lane was down 4h22m on a 0-byte marker whose companion
# carried the dead pid 12148.
#
# HELD means: the file EXISTS and carries a NUMERIC PID and that pid is ALIVE.
# Anything else — missing, empty, unparseable, dead owner — is NOT held, and the
# case is LOGGED, so "cannot tell" never passes silently as either answer.
# Deliberately NOT age-based: a legitimate hold lasts HOURS (the 2026-10-11 screen
# ran 4h13m), so a TTL would break a real run.  The owner's liveness is the signal.

# _tac_suspend_pid <file> — the holder pid recorded in the suspend file, or empty.
_tac_suspend_pid() {
    [[ -f "$1" ]] || return 0
    # swallow-ok: an unreadable/empty file yields empty, which every caller reads as "no owner recorded"
    tr -dc '0-9' < "$1" 2>/dev/null
}

# _tac_suspend_owner_is_ancestor <file> — 0 = the recorded holder is an ANCESTOR of this
# process, 1 = no recorded holder, or a holder outside our own process tree.
#
# Why (2026-11-03): scripts/autotune-model.sh runs INSIDE bin/autotune-rows.sh, which takes
# the hold for the WHOLE sweep. The row script then fails to acquire (correctly) and used to
# report it as "held by another run ... the watchdog may restart the CUDA lane mid-run",
# naming the parent that is deliberately keeping the lane down as a foreign run that
# threatens the measurement. The hold is ours THROUGH the parent, so only a holder outside
# our own tree earns a warning. PPid is read from /proc/<pid>/status (comm can contain
# spaces, so /proc/stat field arithmetic is not safe) and the walk is bounded, so a recycled
# pid cannot loop it.
_tac_suspend_owner_is_ancestor() {
    local _f="$1" _pid _cur=$$ _hops=0
    _pid="$(_tac_suspend_pid "$_f")"
    [[ "$_pid" =~ ^[0-9]+$ ]] || return 1
    while [[ "$_cur" =~ ^[0-9]+$ ]] && (( _cur > 1 )) && (( _hops < 64 )); do
        if [[ "$_cur" == "$_pid" ]]; then return 0; fi
        # swallow-ok: an unreadable /proc entry ends the walk, which is the "not an ancestor" answer
        _cur="$(sed -n 's/^PPid:[[:space:]]*//p' "/proc/$_cur/status" 2>/dev/null)" || return 1
        _hops=$(( _hops + 1 ))
    done
    return 1
}

# _tac_suspend_journal <acquire|release> <file> — WHO took or dropped the hold, and from
# where.  Best-effort and never fatal: a hold must not fail because its audit line could
# not be written.
#
# WHY (2026-11-12): the marker in /dev/shm has been found naming a dead pid five days
# running (962592, 1064257, 1072977, 1830830, 1982230, 2004365) and NOTHING recorded who
# wrote it.  `ps` shows no live acquirer, journalctl has no trace for those pids (a
# short-lived process leaves no record, so "no journal entry" was never evidence), and a
# 90s watch at 0.15s over a quiet window saw no change.  Two agents spent a day reasoning
# about authorship from an artefact that carries no authorship.  This line makes the next
# litter name its own writer.
#
# BOTH events are journalled, not just acquire: an acquire with no matching release is
# ambiguous — it is either litter or a run that is still going — and that ambiguity is
# exactly what made the last five days unreadable.
_tac_suspend_journal() {
    local _ev="$1" _f="$2" _log _cmd _dir
    _log="${TAC_SUSPEND_JOURNAL:-/home/wayne/logs/llama-suspend-holds.log}"
    # swallow-ok: an unreadable cmdline yields empty, which the line records as unknown
    # Collapse NUL AND newline: an argv element can contain a newline (a shell -c script
    # does), and one event then becomes several physical lines, so the log stops being
    # one-record-per-line and a reader cannot pair acquire against release. Measured
    # 2026-11-12: a bench acquire whose -c script was multi-line wrote the whole script
    # into the journal as raw lines.
    _cmd=$(tr '\0\n' '  ' < "/proc/$$/cmdline" 2>/dev/null)   # swallow-ok: an unreadable cmdline is recorded as unknown; the audit line must not fail the hold
    # swallow-ok: journalling is best-effort by definition; the caller's rc is the result
    _cmd="${_cmd:0:200}"   # a full -c script is not an audit line; the head identifies the caller
    # The log's directory may not exist yet (measured 2026-12-07: no /home/wayne/logs at
    # all), and a failed append redirection is a failed command — under errexit that took
    # the hold down with it.  Create the directory, and keep the write unable to fail its
    # caller: journalling is best-effort by definition, the hold is the result.
    _dir="${_log%/*}"
    if [[ -n "$_dir" && ! -d "$_dir" ]]; then
        # swallow-ok: a directory that cannot be created loses the audit line, never the hold
        mkdir -p "$_dir" 2>/dev/null || true
    fi
    printf '%s %s pid=%s ppid=%s marker=%s cmd=%s\n' \
        "$(date -u +%FT%TZ)" "$_ev" "$$" "$PPID" "$_f" "${_cmd:-unknown}" \
        >> "$_log" 2>/dev/null || true   # swallow-ok: journalling is best-effort by definition; the caller's rc is the result
    return 0
}

# _tac_suspend_held <file> — 0 = HELD, 1 = not held.  THE rule, for readers too.
_tac_suspend_held() {
    local _f="$1" _pid
    if [[ ! -e "$_f" ]]
    then
        log "suspend: NOT HELD — no marker at $_f"
        return 1
    fi
    _pid="$(_tac_suspend_pid "$_f")"
    if [[ -z "$_pid" ]]
    then
        log "suspend: NOT HELD — $_f carries no numeric owner pid (legacy, empty or mid-write marker)"
        return 1
    fi
    # LIVENESS IS A /proc QUESTION, NOT A kill -0 QUESTION (2026-11-12).  kill -0 answers
    # "could I signal it, and did the signal call succeed", which is neither liveness nor
    # death in the two cases that actually wedge this lane:
    #   * EPERM — a LIVE process owned by another user returns rc=1, so this predicate
    #     reported "owner pid is dead" about a running holder.  Measured: kill -0 1 ->
    #     rc=1 "Operation not permitted" with pid 1 alive.
    #   * ZOMBIE — a process that has ALREADY EXITED but has not been reaped returns rc=0,
    #     because the pid still exists to be signalled.  Its EXIT trap has run, or it was
    #     SIGKILLed, so it cannot release its own hold: the marker never clears and the
    #     watchdog stays down for good.  Measured (Hal, 2026-11-12): zombie state=Z,
    #     kill -0 rc=0, and this reader printed "HELD by live pid" about a dead process.
    # /proc/<pid>/stat is world-readable, so the permission question never arises, and its
    # field 3 states the lifecycle directly.  The zombie check MUST precede any kill -0
    # branch or it is unreachable — kill -0 succeeds on a zombie.
    if [[ ! -e "/proc/$_pid" ]]
    then
        # v31: a marker whose owner is GONE is dead weight, not history.  Every
        # caller that only READS (the watchdog's cuda_suspended, the arbiter's
        # begin check) left the file behind forever, emitting this same line once
        # per tick — measured 25 times in one night on a marker whose pid 3495129
        # had been dead for hours.  Safe because the answer was already decided
        # from /proc, and an acquirer writes its own LIVE pid.
        # swallow-ok: best-effort clear; the NOT HELD answer is what callers act on
        rm -f "$_f" 2>/dev/null
        log "suspend: NOT HELD — owner pid $_pid is gone ($_f); cleared the stale marker"
        return 1
    fi
    local _state
    # swallow-ok: an unreadable stat yields empty, which the test below treats as HELD
    # (conservative: a holder we cannot classify is not evidence of a free lane).
    _state=$(awk '{print $3}' "/proc/$_pid/stat" 2>/dev/null)   # swallow-ok: an unreadable stat yields empty, which the test below treats as HELD (conservative)
    if [[ "$_state" == "Z" || "$_state" == "X" ]]
    then
        # v31: same reasoning as the gone-owner branch above — an unreaped dead
        # owner cannot release its own hold either, so nothing else will ever
        # clean this up.
        # swallow-ok: as above — no other cleaner exists for an unreaped owner
        rm -f "$_f" 2>/dev/null
        log "suspend: NOT HELD — owner pid $_pid has EXITED (state $_state, unreaped) ($_f);" \
            "cleared the stale marker"
        return 1
    fi
    # ONE LINE PER HOLDER, not one per poll: the quiet gate, the wrapper's pre-flight and
    # the acquire all ask this same question in the same process, so a 1-row run printed the
    # same pid three times before its first launch (measured 2026-12-03).
    if [[ "${_TAC_SUSPEND_LOGGED:-}" != "$_pid|$_f" ]]; then
        log "suspend: HELD by live pid $_pid (state ${_state:-unknown}) ($_f)"
        _TAC_SUSPEND_LOGGED="$_pid|$_f"
    fi
    return 0
}

# Acquire the hold: 0 = this run now owns it, 1 = a LIVE owner holds it, 2 = the
# marker could not be written.  A stale marker — absent, legacy/empty, unparseable,
# or a DEAD owner — is TAKEN OVER rather than refused, so a leftover cannot wedge
# the lane down.
_tac_suspend_acquire() {
    local _f="$1" _tmp
    if _tac_suspend_held "$_f"; then
        return 1
    fi
    # Written to a temp file in the SAME directory (/dev/shm — one filesystem, so the
    # rename is atomic) and moved into place: a reader sees the old marker or the new
    # one, never an EMPTY one mid-write.  That matters more now than before, because
    # "empty" is NOT HELD — a torn write would let the watchdog restart the lane in
    # the microseconds an acquirer spends stamping it.
    _tmp="${_f}.tmp.$$"
    if ! printf '%s\n' "$$" > "$_tmp" 2>/dev/null   # swallow-ok: the `if !` tests the failure and reports rc 2
    then
        rm -f "$_tmp" 2>/dev/null   # swallow-ok: best-effort drop of the temp; rc 2 reports the outcome
        return 2   # 2 = the marker could not be written; the caller refuses to start
    fi
    if ! mv -f "$_tmp" "$_f" 2>/dev/null   # swallow-ok: the `if !` tests the failure and reports rc 2
    then
        rm -f "$_tmp" 2>/dev/null   # swallow-ok: best-effort drop of the temp; rc 2 reports the outcome
        return 2   # 2 = the rename could not be made; the caller refuses to start
    fi
    _tac_suspend_journal acquire "$_f"
    return 0
}

# Release the hold ONLY when this run owns it: 0 = removed, 1 = not ours (left).
# IDEMPOTENT: a second call (or one after the marker is already gone) is a no-op
# returning 1, so an EXIT trap can fire more than once without error.
_tac_suspend_release() {
    local _f="$1"
    if [[ "$(_tac_suspend_pid "$_f")" != "$$" ]]; then
        return 1
    fi
    # HANDOVER (2026-11-03): releasing the CLAIM is not the same event as the card going
    # idle.  Measured: at 22:34:13 the watchdog logged "suspend: NOT HELD" and, because
    # gpu-busy.sh still reported the just-finished autotune as a foreign holder, it took
    # the designed "GPU busy -> stop the serving lane" path and killed the CUDA lane
    # seconds before the card freed; the lane then stayed down until the next 5-minute
    # tick.  The marker was released while the reason for holding it was still true.
    #
    # Wait (bounded) for no foreign holder, THEN drop the marker: the next tick then sees
    # NOT HELD + free and STARTS the lane instead of stopping it.  Same detector the
    # watchdog uses (gpu-busy.sh exit contract: 0 = nothing foreign holds the card), and
    # it excludes our own fleet servers, so our own residual VRAM reads free.
    #
    # Fail-OPEN on purpose: if the card is still held at the deadline we release anyway.
    # A marker that outlives its owner is worse than one early release (the watchdog is
    # the backstop for a held card), and an EXIT trap must not be able to hang a run.
    local _sh _wait _poll _waited=0 _stuck=1
    _sh="${TAC_GPU_BUSY_SH:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/gpu-busy.sh}"
    _wait="${TAC_SUSPEND_RELEASE_WAIT_S:-30}"
    _poll="${TAC_SUSPEND_RELEASE_POLL_S:-3}"
    if [[ -x "$_sh" ]]; then
        while (( _waited < _wait )); do
            if "$_sh" --json >/dev/null 2>&1; then
                _stuck=0
                break
            fi
            sleep "$_poll"
            _waited=$(( _waited + _poll ))
        done
        if (( _stuck == 1 )); then
            log "suspend-release: card still held after ${_waited}s - releasing the marker anyway (watchdog is the backstop)"
        elif (( _waited > 0 )); then
            log "suspend-release: card clear after ${_waited}s - releasing now so the watchdog can restart the lane"
        fi
    fi
    rm -f "$_f" 2>/dev/null   # swallow-ok: best-effort by definition; the return below is the result
    _tac_suspend_journal release "$_f"
    return 0
}

# ── GPU availability — the ONE reviewed place for "is the card free, and for us?" ─
#
# WHY THIS EXISTS (2026-10-12).  The same GPU gate was hand-rolled inline THREE times
# in one day and every copy was wrong differently:
#   1. an EXHAUSTED wait fell through and launched into an occupied card;
#   2. a copy required the card under 1500 MiB BEFORE suspending our own lane — which
#      is unsatisfiable, because our CUDA lane legitimately holds ~3376 MiB; it polled
#      5.6 h (its log: from wait 281 the lock read `free` while the card stayed pinned
#      at 3376) and would have run nothing;
#   3. a copy tested nvidia-smi's raw MULTI-LINE output, so on a multi-GPU box the value
#      never matched and the gate could never open.
# None of that is a knowledge gap — it is three unreviewed copies of ONE mechanism.
# Running them found the bugs; review and per-copy tests did not.  So the mechanism
# lives HERE, reviewed and tested, and no caller writes a VRAM threshold by hand again.
#
# THE ORDER IS THE POINT, and it is the bug we repeated: rule out a FOREIGN holder
# FIRST (_tac_gpu_wait_foreign_clear — a lock or a VRAM number cannot see a lane that
# takes the card outside our own bookkeeping), and only THEN suspend our own lane and
# require the card to be genuinely free (_tac_gpu_wait_used_below).  Suspending first
# inverts that and produces an unsatisfiable precondition.

# _tac_gpu_used_mib — the MOST-used card's used VRAM in MiB, or EMPTY when the card
# cannot be read.  MULTI-GPU SAFE (the query prints one line per card, and a bare
# numeric test on the multi-line value never matches) and deliberately NOT silenced:
# an unreadable card is not evidence of a free one, so every caller reads empty as
# "not free" and fails closed.
#
# TAC_SMI_BIN is the seam.  `timeout` execs a BINARY, so a caller's shell FUNCTION
# named nvidia-smi is invisible to it — measured 2026-11-06: tests/unit/57's
# `nvidia-smi() { printf '100\n'; }` doubles were bypassed by the timeout wrapper
# (added with the wedged-card fix), every "gate opens" control read the real card and
# failed, and the fail-closed cases passed vacuously.  A path in TAC_SMI_BIN is exec'd
# exactly as the resolved name was; unset keeps normal PATH resolution.
_tac_gpu_used_mib() {
    local _smi="${TAC_SMI_BIN:-nvidia-smi}"
    # swallow-ok: the READING is the output, not the status — an nvidia-smi that fails leaves it EMPTY, and every caller treats empty as "not free" and fails closed, so its stderr adds nothing.
    timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "$_smi" --query-gpu=memory.used --format=csv,noheader,nounits 2>/dev/null \
        | tr -d ' ' \
        | awk 'BEGIN{m=-1} /^[0-9]+$/{if ($1+0>m) m=$1+0} END{if (m<0) print ""; else print m}'
}

# _tac_gpu_wait_foreign_clear [timeout_s] [poll_s] — 0 when NO FOREIGN holder has the
# card, 1 when the bound expires (or the detector cannot run: fail CLOSED).
#
# The detector is bin/gpu-busy.sh, the one that already exists.  ITS INVOCATION, read
# from the tool rather than guessed: `--json` prints {"busy":…,"reasons":[…]} and the
# EXIT CODE is the contract (0 = no foreign holder, 1 = held); a BARE invocation prints
# nothing and gives only the exit code, which is why a bare call told us nothing.  It
# excludes our own fleet's servers (LLAMA_CUDA_SERVER_BIN / LLAMA_XE_SERVER_BIN,
# matched on /proc/PID/exe), so OUR lane holding ~3.4 GiB reads FREE — the distinction
# a VRAM threshold cannot make.  Override the path for a sandbox with TAC_GPU_BUSY_SH.
_tac_gpu_wait_foreign_clear() {
    local _timeout="${1:-${TAC_GPU_WAIT_TIMEOUT:-600}}" _poll="${2:-${TAC_GPU_WAIT_POLL:-5}}"
    local _sh="${TAC_GPU_BUSY_SH:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/gpu-busy.sh}"
    local _waited=0 _json _rc
    while :; do
        if [[ ! -x "$_sh" ]]
        then
            log "gpu-wait: cannot run $_sh — failing CLOSED (cannot tell = not free)"
            return 1
        fi
        # swallow-ok: the EXIT CODE is the contract and is checked immediately below; stderr is not part of it, and the JSON is only the message.
        _json="$("$_sh" --json 2>/dev/null)"
        _rc=$?
        if (( _rc == 0 ))
        then
            log "gpu-wait: no foreign holder after ${_waited}s"
            return 0
        fi
        log "gpu-wait: waiting (${_waited}s): ${_json:-<no reading>}"
        if (( _waited >= _timeout ))
        then
            log "gpu-wait: EXHAUSTED after ${_waited}s — still held: ${_json:-<no reading>}; NOT proceeding"
            return 1
        fi
        sleep "$_poll"
        _waited=$(( _waited + _poll ))
    done
}

# _tac_gpu_wait_used_below <max_mib> <timeout_s> [poll_s] — 0 when the MOST-used card
# is strictly under <max_mib> MiB used, 1 otherwise.
#
# Call this ONLY AFTER our lane is suspended: the bound is chosen so it is satisfiable
# once our own ~3.4 GiB is gone (e.g. 800), and it is unsatisfiable while our lane still
# holds the card — which is exactly how the 5.6 h poll happened.
#
# An UNREADABLE card fails CLOSED immediately: the caller has already taken the hold and
# needs PROOF the card freed, so "cannot tell" must never read as "free".  Exhaustion
# returns non-zero with the LAST READING in the message — it never falls through,
# because a wait that ends by proceeding is how a run lands on an occupied card.
_tac_gpu_wait_used_below() {
    local _max="$1" _timeout="$2" _poll="${3:-2}" _used _waited=0
    while :; do
        _used="$(_tac_gpu_used_mib)"
        if [[ ! "$_used" =~ ^[0-9]+$ ]]
        then
            log "gpu-wait: cannot read used VRAM (last: '${_used:-<empty>}') after ${_waited}s — failing CLOSED"
            return 1
        fi
        if (( _used < _max ))
        then
            log "gpu-wait: card free — ${_used} MiB used < ${_max} MiB (after ${_waited}s)"
            return 0
        fi
        if (( _waited >= _timeout ))
        then
            log "gpu-wait: card did NOT free within ${_timeout}s" \
                "(last: ${_used} MiB used, need < ${_max}) — NOT proceeding"
            return 1
        fi
        sleep "$_poll"
        _waited=$(( _waited + _poll ))
    done
}

# ── The VRAM BASELINE — who may be resident while we measure? ────────────────
#
# WHY IT LIVES HERE (2026-11-05).  The row script and BOTH batch wrappers need the
# same answer, and only this file is sourced by all three.  `scripts/11d-llm-gpu.sh`
# is a profile module the wrappers do not load.
#
# THE QUESTION IT ANSWERS.  A byte bound ("is the card empty?") cannot express a box
# with a permanent tenant: this box keeps its embedding lane (LLAMA_LANE_KEEP_UNITS),
# and driver + lane measured 4094 MiB against a 3500 MiB bound, so every autotune and
# bench aborted before its first row (2026-11-05 15:10:18; again 2026-11-04 13:23).
# Raising the bound is not the fix — it silently admits a real serving lane.  The
# census asks the actual question: WHICH processes are resident, and are they allowed?
#
# IDENTITY IS THE PROCESS TABLE, NOT nvidia-smi.  On WSL2 dxgkrnl, `nvidia-smi
# --query-compute-apps` answers "No running processes found" even at 36 GiB used
# (measured 2026-11-05), so a census built on it has no holders to check.  Every
# llama-server process is enumerated by /proc/PID/exe (a command line can be forged,
# an exe cannot), and its unit is the LEAF .service of /proc/PID/cgroup.
#
# TWO MODES:
#   exclusive (no census) — free must sit within LLM_AUTOTUNE_BASELINE_GAP_MAX of the
#     card total.  Right for a box with no resident tenant.
#   census (LLM_AUTOTUNE_CENSUS set) — every derived holder must be named, and the
#     whole-card gap must sit within LLM_AUTOTUNE_CENSUS_MAX_MIB.  A pass is
#     CONTENDED: it prints and records baseline=census, so no summary can present its
#     TPS beside a clean-room row.

# _tac_cgroup_unit <cgroup-path> — the LEAF .service in a cgroup path, or empty.
#
# The FIRST match is the wrong one: a user unit's path is
# /user.slice/user-1000.slice/user@1000.service/app.slice/llama-....service, and
# `head -1` answers user@1000.service.  Measured 2026-11-05 in a real refusal:
# "pid 242004 user@1000.service".  Pure: a string in, a unit out.
_tac_cgroup_unit() {
    local _cg="${1:-}" _u=""
    [[ -n "$_cg" ]] || return 0
    # swallow-ok: no .service segment means a non-systemd process; the census reads an empty unit as unlisted
    _u="$(printf '%s' "$_cg" | grep -o '[^/]*\.service' | tail -n 1 || true)"
    printf '%s\n' "$_u"
}

# _tac_cuda_server_pids — pids whose /proc/PID/exe names a CUDA llama-server.
#
# ONE definition (scripts/11d's __llm_cuda_server_pids is now a delegate), because
# the two copies disagreed: this one matched ANY llama-server, including the Xe
# embed lane built under build-opencl, while 11d's excluded it — so the same Xe
# process was a card holder for one consumer and not for the other.
#
# _tac_cuda_lane_unit — THIS box's CUDA lane, from its host profile; empty when unresolved.
#
# One question, one definition, because the same answer had been hardcoded as the DELL
# XPS's lane in five shared call sites (bin/autotune-rows.sh, bin/bench-rows.sh,
# scripts/run-autotune-batch.sh, scripts/retune-band-chunk.sh, scripts/cache-ram-probe.sh):
# `${LLAMA_CUDA_LANE_UNIT:-llama-cuda-llama32-3b-chat.service}`.  The profile always won, so
# none of them had fired on this box — but on any shell where the profile did not load they
# would have stopped, restored, or reported the WRONG machine's unit and called it success.
#
# Order: the profile's own lane, then the profile's PRIMARY lane (every profile declares
# one — asus: the coder lane, intel: the Xe lane), then EMPTY.  Empty is a real answer: a
# caller must refuse rather than guess, because acting on an unjustified unit name is worse
# than acting on none.
# @stdout the unit name, or nothing.
_tac_cuda_lane_unit() {
    local _u="${LLAMA_CUDA_LANE_UNIT:-${TAC_HOST_PRIMARY_LANE:-}}"
    printf '%s\n' "$_u"
}

# _tac_cuda_lane_units — every lane THIS box declares that a consumer may act on, one per line.
#
# From the profile's LLAMA_LANE_SPECS (`<unit>|<port>` per line), filtered to the CUDA tier,
# with the primary lane first and de-duplicated.  Empty when the profile is absent: a caller
# that needs a list must then say so, not fall back to another box's names.
#
# THE PRIMARY IS LISTED WHATEVER TIER IT IS, and that is deliberate rather than a leak of the
# CUDA filter: intel-xe-cuda declares an Xe lane as its PRIMARY (config/hosts.d/
# intel-xe-cuda.conf), because on the XPS that is the one lane that serves.  A list that
# dropped it would leave every caller with nothing to stop, measure or restore there.  So the
# contract is "the primary lane, plus the CUDA-tier lanes" — filtered on the SPECS tail only.
# Measured 2026-12-02: a case asserting a CUDA-only list passed on the ASUS and failed on the
# XPS for exactly this reason, and the case was box-blind, not the function.
# @stdout one unit per line.
_tac_cuda_lane_units() {
    local _primary _lane _port
    _primary="$(_tac_cuda_lane_unit)"
    [[ -n "$_primary" ]] && printf '%s\n' "$_primary"
    while IFS='|' read -r _lane _port
    do
        [[ -n "$_lane" ]] || continue
        [[ "$_lane" == llama-cuda-* ]] || continue
        [[ "$_lane" == "$_primary" ]] && continue
        printf '%s\n' "$_lane"
    done <<< "${LLAMA_LANE_SPECS:-}"
}

# The Xe fleet is excluded BY BUILD PATH: a server built under build-opencl belongs
# to the Intel iGPU.  A foreign server from another tree is still seen and can be
# refused.  Identity is the exe, never argv: `exec -a` can forge a command line and
# cannot forge /proc/PID/exe.
_tac_cuda_server_pids() {
    local _d _exe
    for _d in /proc/[0-9]*
    do
        # swallow-ok: a process that exits mid-scan has no exe link; it cannot be named as a holder
        _exe="$(readlink -f "$_d/exe" 2>/dev/null)" || continue
        _exe="${_exe% (deleted)}"
        [[ "${_exe##*/}" == "llama-server" ]] || continue
        [[ "$_exe" == */llama.cpp/build-opencl* || "$_exe" == *build-cpu* ]] && continue
        printf '%s\n' "${_d#/proc/}"
    done
}

# _tac_vram_holder_identities — the resident CUDA servers as `pid|unit|exe`.
#
# INJECTION SEAM (LLM_AUTOTUNE_VRAM_HOLDERS_FILE): a gate whose input cannot be
# injected cannot be tested, and a test that mocks the gate tests the mock.  When the
# file is named and readable it IS the holder list; tests drive every arm through it.
_tac_vram_holder_identities() {
    local _f="${LLM_AUTOTUNE_VRAM_HOLDERS_FILE:-}"
    if [[ -n "$_f" && -r "$_f" ]]
    then
        sed -e 's/[[:space:]]*$//' -e '/^$/d' "$_f"
        return 0
    fi
    local _p _cg _unit _exe
    while IFS= read -r _p
    do
        [[ -n "$_p" ]] || continue
        # swallow-ok: a process that exits mid-scan leaves no cgroup; the empty unit reads as unlisted
        _cg="$(ps -o cgroup= -p "$_p" 2>/dev/null)" || _cg=""
        _unit="$(_tac_cgroup_unit "$_cg")"
        # swallow-ok: the same exit leaves no exe; the empty basename is reported as unknown
        _exe="$(readlink -f "/proc/$_p/exe" 2>/dev/null)" || _exe=""
        _exe="${_exe% (deleted)}"
        printf '%s|%s|%s\n' "$_p" "$_unit" "${_exe##*/}"
    done < <(_tac_cuda_server_pids)
}

# _tac_unsupervised_cuda_pids — pids of resident CUDA servers that NO systemd unit owns.
#
# Built on _tac_vram_holder_identities, so the same injection seam drives it in tests
# and the same identity rules apply (exe, never argv; Xe and CPU builds excluded).  A
# unit-owned server is excluded: its unit is the thing to stop, and stopping it by pid
# would let systemd restart it.  These are exactly the census's `no-unit` holders.
_tac_unsupervised_cuda_pids() {
    local _pid _unit _exe
    while IFS='|' read -r _pid _unit _exe
    do
        [[ "${_pid:-}" =~ ^[0-9]+$ ]] || continue
        [[ -z "$_unit" ]] || continue
        printf '%s\n' "$_pid"
    done < <(_tac_vram_holder_identities)
}

# _tac_streak_reached <consecutive_failures> <max> — has a repeating failure earned a halt?
#
# PURE, so a test drives every answer without running a bench.  Wayne's rule (2026-09-10):
# after two consecutive failures, stop and fix the cause instead of grinding the remaining
# cases.  A max of 0 disables the guard, and a non-numeric streak never halts.
_tac_streak_reached() {
    local _n="${1:-0}" _max="${2:-2}"
    [[ "$_n" =~ ^[0-9]+$ ]] || return 1
    [[ "$_max" =~ ^[0-9]+$ ]] || _max=2
    (( _max > 0 && _n >= _max ))
}

# _tac_cuda_contenders — every process that may hold the CUDA card, as `pid|unit|exe`.
#
# INJECTION SEAM: the same LLM_AUTOTUNE_VRAM_HOLDERS_FILE as _tac_vram_holder_identities,
# and when it is set it is the WHOLE answer — a case must not have to ask the box whether a
# real lane happens to be serving.
#
# _tac_vram_holder_identities names CUDA llama.cpp servers BY EXE.  That is the right
# identity for the census, but a non-llama CUDA process (a node embedding worker) holds the
# card without matching that name, so compute-apps is unioned in.  It is a UNION, never a
# replacement: on this box the list answers rc=0 with NO rows while 32,351 MiB is in use
# (measured 2026-11-08), so the exe scan is the primary source and not a fallback.
# @stdout one `pid|unit|exe` per line; empty when nothing is resident.
_tac_cuda_contenders() {
    local _f="${LLM_AUTOTUNE_VRAM_HOLDERS_FILE:-}"
    if [[ -n "$_f" && -r "$_f" ]]
    then
        _tac_vram_holder_identities
        return 0
    fi
    local _pid _cg _unit _exe _capps=""

    # A lost compute-apps list removes nothing: the exe scan above already names every CUDA
    # llama build, and this list answers rc=0 with NO rows on this box (measured 2026-11-08).
    # swallow-ok: unreadable compute-apps loses nothing the exe scan did not already name
    if ! _capps="$(timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "${TAC_SMI_BIN:-nvidia-smi}" 2>/dev/null \
            --query-compute-apps=pid --format=csv,noheader,nounits)"
    then
        _capps=""
    fi
    # THE UNION IS DEDUPED AS A WHOLE: one resident llama-server appears in BOTH sources,
    # and a holder list that names one pid twice reads as a defect to the next operator.
    {
        _tac_vram_holder_identities
        while IFS= read -r _pid
        do
            _pid="${_pid//[[:space:]]/}"
            [[ "$_pid" =~ ^[0-9]+$ ]] || continue
            # swallow-ok: a pid that exits mid-scan leaves no cgroup; the empty unit reads as unlisted
            _cg="$(ps -o cgroup= -p "$_pid" 2>/dev/null)" || _cg=""
            _unit="$(_tac_cgroup_unit "$_cg")"
            # swallow-ok: the same exit leaves no exe; the empty basename is reported as unknown
            _exe="$(readlink -f "/proc/$_pid/exe" 2>/dev/null)" || _exe=""
            _exe="${_exe% (deleted)}"
            printf '%s|%s|%s\n' "$_pid" "$_unit" "${_exe##*/}"
        done <<< "$_capps"
    } | awk '!seen[$0]++'
}

# _tac_vram_baseline_verdict <free_mib> <total_mib> — may a measurement start?
#
# @stdout key=value: mode=, verdict=pass|refuse, reason=, held_mib=, held_cap_mib=,
#         tenants=, tenant_count=, unlisted=[, drift_mib=]
# @returns 0 pass, 1 refusal, 2 census misconfigured (a census with no bound is not a gate)
_tac_vram_baseline_verdict() {
    local _free="${1:-}" _total="${2:-}"
    local _gap_max="${LLM_AUTOTUNE_BASELINE_GAP_MAX:-800}"
    local _census="${LLM_AUTOTUNE_CENSUS:-}"
    local _cap="${LLM_AUTOTUNE_CENSUS_MAX_MIB:-}"
    local _gap _pid _unit _exe _t _matched _count _unlisted _holders _listed _keeplist
    if ! [[ "$_free" =~ ^[0-9]+$ && "$_total" =~ ^[0-9]+$ ]]
    then
        printf 'mode=unknown\nverdict=refuse\nreason=unreadable-vram\n'
        return 1
    fi
    # A free reading ABOVE the total is not a clean card; it is a card we cannot read.
    if (( _free > _total ))
    then
        printf 'mode=unknown\nverdict=refuse\nreason=free-exceeds-total\n'
        return 1
    fi
    _gap=$(( _total - _free ))
    if [[ -z "$_census" ]]
    then
        printf 'mode=exclusive\nheld_mib=%s\nheld_cap_mib=%s\n' "$_gap" "$_gap_max"
        if (( _gap <= _gap_max ))
        then
            printf 'verdict=pass\n'
            return 0
        fi
        # BYTES ALONE CANNOT TELL A CONTENDER FROM A DEGRADED ADAPTER (2026-12-10).
        #
        # Measured 12:33-12:47 on the XPS15-9520: an 18-row `model bench` measured row 1,
        # then refused rows 2-18 for 15 minutes with `gap 1431 > 800`, printing "Held by:"
        # over an EMPTY list — no CUDA llama-server existed.  The card's own lane pre-flight
        # read 1292 MiB used at 13:08 with "no stale CUDA llama-server processes", and the
        # boot had started at 3965 MiB free: this is post-boot dxgkrnl drift (the leak
        # CUDA_CYCLE_BUDGET and `wsl --shutdown` exist for), accumulated by the run's OWN
        # 27 CUDA cycles.  Filing it as another process's contention cost every remaining
        # row, and it starved the designed exit-3 halt (the drift arm below 1536 MiB keeps
        # such a boot measurable; past it, autotune-model.sh already refuses adapter_degraded).
        #
        # So the gap is charged to a process only when a process can be NAMED.  With one
        # resident the verdict is unchanged.  With none, the reading is drift: pass, and say
        # so, so the caller sizes against the free figure it actually has.
        #
        # A SHARED-memory box keeps the byte bound: there the "total" is one boot's carve of
        # the system pool, so an unattributed gap is not evidence of a driver leak and must
        # not be waved through (the ASUS declares a census, which never reaches this arm).
        if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" != "1" ]]
        then
            _holders="$(_tac_cuda_contenders)"
            if [[ -z "$_holders" ]]
            then
                printf 'verdict=pass\nreason=post-boot-drift\ndrift_mib=%s\n' "$_gap"
                return 0
            fi
        fi
        printf 'verdict=refuse\nreason=gap-exceeds-bound\n'
        return 1
    fi
    if ! [[ "$_cap" =~ ^[0-9]+$ ]] || (( _cap <= 0 ))
    then
        printf 'mode=census\nheld_mib=%s\nverdict=refuse\nreason=census-unbounded\n' "$_gap"
        return 2  # 2 = a census with no bound is not a gate
    fi
    _holders="$(_tac_vram_holder_identities)"
    _count=0
    _unlisted=""
    # A KEPT LANE IS LISTED, THOUGH IT IS NOT A CENSUS TENANT (2026-11-15T11:06Z).
    #
    # The match below originally tested the holder against $_census alone.  That is correct
    # only while LLAMA_LANE_KEEP_UNITS and LLM_AUTOTUNE_CENSUS are disjoint -- which they
    # were NOT: the census named the kept embedding lane, so the lane was 'listed' by
    # accident, while the lane the census omitted (chat) was the one reported as unlisted.
    #
    # Correcting the census to SPECS-KEEP made the kept lane resident-and-omitted by
    # DESIGN, so the match started refusing the clean-room's own intended end state:
    # measured 2026-11-15T11:06Z, census={chat,measure}, embed resident ->
    #   unlisted=4029568:llama-cuda-qwen3embedding-embed.service:llama-server
    #   verdict=refuse reason=unlisted-holder
    # That is a permanent refusal: the embedding lane backs memory search and is always on.
    #
    # So the matched set is the census UNION the keep list.  Keep units are excluded from
    # `tenant_count` -- that number is read at autotune-model.sh:509 to decide whether a
    # reading is CONTENDED, and a keep lane is by definition not a contender -- but they
    # must never be reported as unlisted holders.  `unlisted` keeps its exact meaning:
    # a holder we did not ask for.  `tenants` in the stdout stays the census, unchanged.
    _listed="$_census ${LLAMA_LANE_KEEP_UNITS:-}"
    _keeplist=" ${LLAMA_LANE_KEEP_UNITS:-} "
    while IFS='|' read -r _pid _unit _exe
    do
        [[ -n "${_pid:-}" ]] || continue
        _matched=0
        for _t in $_listed
        do
            if [[ -n "$_unit" && "$_unit" == "$_t" ]] || [[ -n "$_exe" && "$_exe" == "$_t" ]]
            then
                _matched=1
                break
            fi
        done
        (( _matched )) || { _unlisted+="${_pid}:${_unit:-no-unit}:${_exe:-unknown} "; continue; }
        # Listed.  Count it as a tenant only if it is a CENSUS member, not merely kept.
        if [[ "$_keeplist" == *" ${_unit:-} "* ]]
        then
            continue
        fi
        _count=$(( _count + 1 ))
    done <<< "$_holders"
    printf 'mode=census\ntenants=%s\ntenant_count=%s\nheld_mib=%s\nheld_cap_mib=%s\n' \
        "$_census" "$_count" "$_gap" "$_cap"
    if [[ -n "$_unlisted" ]]
    then
        printf 'verdict=refuse\nreason=unlisted-holder\nunlisted=%s\n' "${_unlisted% }"
        return 1
    fi
    if (( _gap > _cap ))
    then
        printf 'verdict=refuse\nreason=held-exceeds-census-cap\n'
        return 1
    fi
    printf 'verdict=pass\n'
    return 0
}

# _tac_gpu_wait_baseline [timeout_s] [poll_s] — bounded wait for a PASSING verdict.
#
# 0 = the baseline cleared; 1 = it did not (an unreadable card fails CLOSED); 2 = the
# census is misconfigured.  Prints the last verdict on stdout so the caller can log WHY
# instead of only "the card did not free".
_tac_gpu_wait_baseline() {
    local _timeout="${1:-90}" _poll="${2:-2}" _waited=0 _free _total _verdict _rc
    while :; do
        # ONE LINE PER CARD, and `head -1` used to pick the FIRST — which is the wrong
        # card on any box whose contended device is not index 0.  The reading is instead
        # the most-constrained card: least free headroom, and its OWN total.  On a
        # one-device box (the ASUS) this is the same number it always was; on the XPS it
        # means "would a measurement fit anywhere", not "does card 0 have room".
        #
        # NOTE what this does NOT see: the Dell's Iris Xe is served through oneAPI and
        # never appears in an NVML table, so no nvidia-smi reading describes it.  That is
        # why the Xe lanes are keep-units in that box's conf rather than census tenants —
        # the gate can only speak about devices the driver reports.
        # swallow-ok: an unreadable card yields empty, and the verdict refuses on a non-numeric reading
        _pairs="$(timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "${TAC_SMI_BIN:-nvidia-smi}" 2>/dev/null \
            --query-gpu=memory.free,memory.total --format=csv,noheader,nounits \
            | tr -d ' ' | tr ',' ' ' | awk '$1 ~ /^[0-9]+$/ && $2 ~ /^[0-9]+$/ {print $1, $2}')"
        _free=""
        _total=""
        while read -r _f _t; do
            [[ -n "$_f" && -n "$_t" ]] || continue
            if [[ -z "$_free" ]] || (( _f < _free )); then
                _free="$_f"
                _total="$_t"
            fi
        done <<< "$_pairs"
        _verdict="$(_tac_vram_baseline_verdict "$_free" "$_total")"
        _rc=$?
        case "$_rc" in
            0)
                printf '%s\n' "$_verdict"
                # A PASS IS NOT ALWAYS A CLEARED CARD, and saying so would be the
                # success-message-without-the-fact: on a discrete box an unattributed
                # gap passes as post-boot drift (see _tac_vram_baseline_verdict).
                if [[ "$_verdict" == *"reason=post-boot-drift"* ]]; then
                    log "gpu-wait: no CUDA holder after ${_waited}s — ${_free} MiB free" \
                        "is the card MINUS post-boot drift"
                else
                    log "gpu-wait: baseline cleared after ${_waited}s"
                fi
                return 0
                ;;
            2)
                printf '%s\n' "$_verdict"
                log "gpu-wait: the census is MISCONFIGURED — not proceeding"
                return 2  # 2 = a census with no bound is not a gate
                ;;
            *)
                # 1 (a refusal) is not terminal: the holder may exit, so keep waiting
                # until the bound.  Every other code is treated the same way, and the
                # exhaustion below prints the last verdict.
                ;;
        esac
        if (( _waited >= _timeout ))
        then
            printf '%s\n' "$_verdict"
            log "gpu-wait: baseline NOT cleared after ${_waited}s — NOT proceeding"
            return 1
        fi
        sleep "$_poll"
        _waited=$(( _waited + _poll ))
    done
}

# ── The autotune TOMBSTONE — a retired row is not owed, at EVERY entry point ──
#
# The resume loop applies this to its own derivation, but `run-autotune-batch.sh`
# (no args) and `autotune-rows.sh --all-but-done` re-selected the retired rows from
# the registry.  Measured 2026-11-04/05: one row's weights had moved to archived/ and
# the other is the 88 GiB artefact that OOM-killed at staging.
#
# _tac_autotune_retired_file — the tombstone path; TAC_RESUME_RETIRED wins.
_tac_autotune_retired_file() {
    local _state="${TAC_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tactical-console}"
    printf '%s\n' "${TAC_RESUME_RETIRED:-$_state/autotune-retired.rows}"
}

# _tac_is_retired <model-file> — 0 when the tombstone lists it (first field, before `|`).
_tac_is_retired() {
    local _f="${1:-}" _list
    [[ -n "$_f" ]] || return 1
    _list="$(_tac_autotune_retired_file)"
    [[ -r "$_list" ]] || return 1
    awk -F'|' -v f="$_f" '
        /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
        $1 == f { found = 1; exit }
        END { exit(found ? 0 : 1) }
    ' "$_list"
}

# _tac_retired_reason <model-file> — the tombstone's recorded reason, and 0, when it lists the
# file; non-zero with no output when it does not.  Separate from _tac_is_retired because the
# reason is what an EXPLICIT override has to show: autotune-rows honours a named row on purpose,
# and a deliberate override that prints nothing is the silent-bypass shape.
_tac_retired_reason() {
    local _f="${1:-}" _list
    [[ -n "$_f" ]] || return 1
    _list="$(_tac_autotune_retired_file)"
    [[ -r "$_list" ]] || return 1
    awk -F'|' -v f="$_f" '
        /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
        $1 == f { sub(/^[^|]*[|]/, ""); print; found = 1; exit }
        END { exit(found ? 0 : 1) }
    ' "$_list"
}

# _tac_heavy_job_busy_from <status text> — does this text say a heavy job holds the box?
#
# PURE, so a test drives every answer without taking the lock.  The TEXT is the signal:
# `bin/heavy-job --status` exits 0 whether the lock is held or not (measured 2026-11-08), so a
# caller that tests the EXIT STATUS reads "free" always — the shape that lets a restart policy
# fight a live campaign (LLAMA-LANE-CONTENTION-001).
_tac_heavy_job_busy_from() {
    [[ "${1:-}" == *"BUSY"* ]]
}

# _tac_heavy_job_busy — ask the box's own lock, so the answer cannot drift from the batch that
# takes it.  HEAVY_JOB_BIN is the test seam (the same idea as LLM_AUTOTUNE_VRAM_HOLDERS_FILE).
#
# An UNREADABLE answer is NOT busy: an absent or broken helper must never stop a caller acting,
# because the deferral exists to be a courtesy to a KNOWN holder, not a second failure mode.
_tac_heavy_job_busy() {
    local hj="${HEAVY_JOB_BIN:-$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/heavy-job}" out=""
    [[ -x "$hj" ]] || return 1
    # swallow-ok: an unreadable status reads FREE; failing closed would strand a dead lane
    out="$("$hj" --status 2>/dev/null)" || out=""  # swallow-ok: same site, the reason above
    _tac_heavy_job_busy_from "$out"
}

# _tac_monotonic_now — boot-relative seconds from /proc/uptime (or TAC_UPTIME_FILE).
_tac_monotonic_now() {
    local _up="${TAC_UPTIME_FILE:-/proc/uptime}" _ts=""
    [[ -r "$_up" ]] || return 1
    read -r _ts _ < "$_up" || _ts=""
    [[ "$_ts" =~ ^[0-9]+(\.[0-9]+)?$ ]] || return 1
    printf '%s\n' "$_ts"
}

# _tac_dxg_stamp_path <load|oom> — boot-scoped dxg watermark file, or rc 1 under synthetic test seams.
_tac_dxg_stamp_path() {
    local _kind="${1:-}" _explicit="" _prefix="" _boot_id=""
    case "$_kind" in
        load)  _explicit="${TAC_DXG_LOAD_STAMP_FILE:-}";  _prefix="autotune-dxg-load-ts" ;;
        oom)   _explicit="${TAC_DXG_OOM_STAMP_FILE:-}";   _prefix="autotune-dxg-oom-ts" ;;
        serve) _explicit="${TAC_DXG_SERVE_STAMP_FILE:-}"; _prefix="autotune-dxg-serve-ts" ;;
        *)     return 1 ;;
    esac
    if [[ -n "$_explicit" ]]; then
        printf '%s\n' "$_explicit"
        return 0
    fi
    if [[ -n "${TAC_TEST_TMPDIR:-}" || "${AUTOTUNE_SELFTEST:-0}" == "1" ]] \
        || [[ -n "${TAC_DMESG_BIN:-}" && "${TAC_DMESG_BIN}" != "dmesg" ]]; then
        return 1
    fi
    # swallow-ok: unreadable boot_id falls back to unknown
    _boot_id="$(tr -d '-' < /proc/sys/kernel/random/boot_id 2>/dev/null | cut -c1-12)"
    printf '/dev/shm/%s-%s\n' "$_prefix" "${_boot_id:-unknown}"
}

# _tac_dxg_record_model_load — stamp boot-monotonic seconds after an ephemeral llama-server loads.
_tac_dxg_record_model_load() {
    local _p="" _ts=""
    _p=$(_tac_dxg_stamp_path load) || return 0
    _ts=$(_tac_monotonic_now) || return 0
    # swallow-ok: watermark persistence is best-effort; absence falls back to journalctl
    printf '%s\n' "$_ts" > "$_p" 2>/dev/null || true
}

# _tac_dxg_record_oom_refusal — stamp boot-monotonic seconds after a witnessed allocation OOM.
_tac_dxg_record_oom_refusal() {
    local _p="" _ts=""
    _p=$(_tac_dxg_stamp_path oom) || return 0
    _ts=$(_tac_monotonic_now) || return 0
    # swallow-ok: watermark persistence is best-effort; absence leaves -12 un-superseded
    printf '%s\n' "$_ts" > "$_p" 2>/dev/null || true
}

# _tac_dxg_record_model_served — stamp boot-monotonic seconds after a launch returned a
# measured generation.  Weights resident (the load stamp) is the weaker proof; a completed
# decode proves the compute buffers were allocated AND the page tables resolved under it,
# which is exactly what a `-12` from `dxgkio_make_resident` says failed.
_tac_dxg_record_model_served() {
    local _p="" _ts=""
    _p=$(_tac_dxg_stamp_path serve) || return 0
    _ts=$(_tac_monotonic_now) || return 0
    # swallow-ok: watermark persistence is best-effort; absence leaves -12 un-superseded
    printf '%s\n' "$_ts" > "$_p" 2>/dev/null || true
}

# _tac_last_model_load_monotonic — boot-relative seconds of the newest successful
# model load in this boot's journal or ephemeral autotune stamp, or empty when none is known.
#
# dmesg stamps a line with seconds since boot and `journalctl -o short-monotonic`
# (plus /proc/uptime for ephemeral autotune spawns) stamps it the same way, so they
# are directly comparable.  A model that reached `model loaded` / `/health` ok proves
# the adapter allocated and served AFTER that instant.
_tac_last_model_load_monotonic() {
    local jb="${TAC_JOURNALCTL_BIN:-journalctl}" j_ts="" f_path="" f_ts="" line=""
    if command -v "$jb" >/dev/null 2>&1; then
        # swallow-ok: an unreadable journal reads as "no load known"; the caller keeps the error and refuses.
        line=$("$jb" --user -q -b -o short-monotonic --no-pager 2>/dev/null \
            | grep -F 'model loaded' | tail -1) || line=""
        if [[ -n "$line" ]]; then
            j_ts=$(printf '%s\n' "$line" | sed -n 's/^\[ *\([0-9][0-9]*\.[0-9][0-9]*\)\].*/\1/p')
        fi
    fi
    if f_path=$(_tac_dxg_stamp_path load) && [[ -r "$f_path" ]]; then
        read -r f_ts _ < "$f_path" || f_ts=""
        [[ "$f_ts" =~ ^[0-9]+(\.[0-9]+)?$ ]] || f_ts=""
    fi
    if [[ -n "$j_ts" && -n "$f_ts" ]]; then
        awk -v a="$j_ts" -v b="$f_ts" 'BEGIN { print (a + 0 >= b + 0) ? a : b }'
    elif [[ -n "$j_ts" ]]; then
        printf '%s\n' "$j_ts"
    elif [[ -n "$f_ts" ]]; then
        printf '%s\n' "$f_ts"
    fi
}

# _tac_dxg_alloc_watermark — newest boot-monotonic instant that proves the adapter
# ALLOCATED and SERVED, i.e. the newer of the witnessed-OOM and served stamps.
#
# A `-12` (-ENOMEM) line is WDDM refusing ONE residency ioctl.  On a card sized near its
# ceiling that is a candidate buffer, not corruption, and two stamps say so: llama.cpp's
# own allocation-failure witness, and a launch that then returned a measured generation.
# The LOAD stamp cannot cover the second, and that is the shape that fired: measured
# 2026-12-10 on XPS15-9520, one `dxgkio_make_resident: Ioctl failed: -12` landed 0.7 s
# AFTER the ctx-20480 load stamp (503589.847 vs 503589.14) and that same launch reported
# 28.76 tps, so `model bench` refused a card serving at rate and discarded three
# measured contexts.  `-75` and wait timeouts are never excused here (see the caller).
_tac_dxg_alloc_watermark() {
    local _kind _p _ts _best=""
    for _kind in oom serve; do
        _p="" _ts=""
        _p=$(_tac_dxg_stamp_path "$_kind") || continue
        # swallow-ok: an absent stamp is no watermark; the caller keeps the error and refuses
        [[ -r "$_p" ]] || continue
        read -r _ts _ < "$_p" || _ts=""
        [[ "$_ts" =~ ^[0-9]+(\.[0-9]+)?$ ]] || continue
        if [[ -z "$_best" ]] \
            || awk -v a="$_ts" -v b="$_best" 'BEGIN { exit !(a + 0 > b + 0) }'; then
            _best="$_ts"
        fi
    done
    [[ -n "$_best" ]] && printf '%s\n' "$_best"
}

# _tac_dxg_health_check — inspect dmesg for critical WSL2 dxgkrnl bridge failures.
#
# Flags critical errors (-12 ENOMEM, -75 EOVERFLOW, wait_for_completion timeouts).
# Deliberately ignores -22 (EINVAL), which is common and benign telemetry queries rejected by WDDM.
#
# Two monotonic watermarks prevent false adapter-corruption halts:
#   1. `loaded_at`: any critical line OLDER than the newest successful model load (from
#      systemd journalctl or ephemeral autotune /health readiness) is superseded because
#      the adapter allocated and served cleanly after it.
#   2. `alloc_at` (`_tac_dxg_alloc_watermark`): a `failed: -12` (-ENOMEM) line at or before
#      either an allocation-failure witness in the launch's own log (`cudaMalloc failed`,
#      `failed to allocate`, …) or a launch that returned a measured generation is WDDM
#      refusing an oversized candidate buffer — NOT adapter corruption.  `-75`
#      (EOVERFLOW), `wait_for_completion` timeouts, unparsable timestamps, and any
#      `-12` newer than `alloc_at` remain fatal.
#
# @returns 0 when healthy, 1 when critical kernel GPU errors are present (and prints reason on stdout).
_tac_dxg_health_check() {
    local dmesg_bin="${TAC_DMESG_BIN:-dmesg}"
    command -v "$dmesg_bin" >/dev/null 2>&1 || return 0
    local errs pat='dxg.*(failed: -(12|75)|wait_for_completion.*timeout)'
    # swallow-ok: restricted dmesg read permissions read as clean rather than failing the check
    errs=$("$dmesg_bin" 2>/dev/null | grep -iE "$pat") || errs=""
    [[ -n "$errs" ]] || return 0
    local loaded_at
    loaded_at=$(_tac_last_model_load_monotonic)
    if [[ -n "$loaded_at" ]]; then
        # Keep a line NEWER than the load, and any line whose stamp cannot be read:
        # an unparsable stamp must not be silently promoted to "stale".
        # The stamp is read from the BRACKETED field, not from $1: printk pads the
        # seconds to five characters, so a short-uptime line is `[  152.418664]` and
        # $1 is a bare `[` — every such line read as unparsable and was kept, which is
        # the opposite of what this filter exists for (measured 2026-12-04 on
        # XPS15-9520: six -75 lines at boot+152..164 s refused `model bench` 25 minutes
        # after a 3B model had loaded cleanly; the fixtures used five-digit
        # `[13909.570765]` stamps, which are unpadded, so nothing caught it).
        errs=$(printf '%s\n' "$errs" | awk -v t="$loaded_at" '
            { ts = ""
              if (match($0, /^[[:space:]]*\[[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*\]/)) {
                  ts = substr($0, RSTART, RLENGTH); gsub(/[^0-9.]/, "", ts) }
            }
            ts + 0 <= 0 || ts + 0 > t + 0 { print }
        ')
    fi
    [[ -n "$errs" ]] || return 0
    local alloc_at=""
    alloc_at=$(_tac_dxg_alloc_watermark)
    if [[ -n "$alloc_at" ]]; then
        errs=$(printf '%s\n' "$errs" | awk -v alloc="$alloc_at" '
            {
                ts = ""
                if (match($0, /^[[:space:]]*\[[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*\]/)) {
                    ts = substr($0, RSTART, RLENGTH); gsub(/[^0-9.]/, "", ts) }
                low = tolower($0)
                is_12 = (index(low, "failed: -12") > 0)
                is_severe = (index(low, "failed: -75") > 0 || low ~ /wait_for_completion.*timeout/)
                if (ts + 0 > 0 && is_12 && !is_severe && ts + 0 <= alloc + 0) next
                print
            }
        ')
    fi
    [[ -n "$errs" ]] || return 0
    printf '%s\n' "$errs" | tail -5
    return 1
}

# _tac_cuda_cycle_check [budget] — is the WSL2 CUDA context cycle ledger past its budget?
# @returns 0 when within budget, 1 when spent (and prints reason on stdout).
#
# RETAINED AS A READING, NOT A GATE (2026-11-17).  bin/autotune-rows.sh now READS the
# ledger at the start and arms bin/wsl-restart.sh when it is spent, so the response to a
# spent ledger is a reboot rather than a refusal from here.  Keeping this copy as a gate
# meant THREE independent thresholds (this one, scripts/autotune-model.sh and
# scripts/run-autotune-batch.sh) and a green suite over two of them said nothing about
# the third — measured: `model autotune 8 9 11` still refused at 63/60 after the other
# two were changed.  The function and its answer stay, because callers and tests read
# them; _tac_adapter_health_check no longer treats a spent count as a failure.
_tac_cuda_cycle_check() {
    local _boot_id _cycle_file _cycles=0 _budget="${1:-${CUDA_CYCLE_BUDGET:-60}}"
    # swallow-ok: unreadable boot_id falls back to unknown
    _boot_id="$(tr -d '-' < /proc/sys/kernel/random/boot_id 2>/dev/null | cut -c1-12)"
    _cycle_file="${CUDA_CYCLE_FILE:-/dev/shm/autotune-cuda-cycles-${_boot_id:-unknown}}"
    if [[ -f "$_cycle_file" ]]; then
        # swallow-ok: unreadable cycle file falls back to 0
        _cycles=$(cat "$_cycle_file" 2>/dev/null || echo 0)
    fi
    [[ "$_cycles" =~ ^[0-9]+$ ]] || _cycles=0
    [[ "$_budget" =~ ^[0-9]+$ ]] || _budget=60
    if (( _cycles >= _budget )); then
        printf 'CUDA context-cycle budget reached (%d >= %d) — restart WSL\n' "$_cycles" "$_budget"
        return 1
    fi
    return 0
}

# _tac_cuda_stall_check [stall_cap] — check if consecutive autotune stalls reached ceiling.
# @returns 0 when healthy, 1 when stalls reached ceiling (and prints reason on stdout).
_tac_cuda_stall_check() {
    local _boot_id _stall_file _stalls=0 _cap="${1:-${CUDA_DEGRADE_CONSECUTIVE_STALLS:-2}}"
    # swallow-ok: unreadable boot_id falls back to unknown
    _boot_id="$(tr -d '-' < /proc/sys/kernel/random/boot_id 2>/dev/null | cut -c1-12)"
    _stall_file="${CUDA_STALL_FILE:-/dev/shm/autotune-degrade-stalls-${_boot_id:-unknown}}"
    if [[ -f "$_stall_file" ]]; then
        # swallow-ok: unreadable stall file falls back to 0
        _stalls=$(cat "$_stall_file" 2>/dev/null || echo 0)
    fi
    [[ "$_stalls" =~ ^[0-9]+$ ]] || _stalls=0
    [[ "$_cap" =~ ^[0-9]+$ ]] || _cap=2
    if (( _cap > 0 && _stalls >= _cap )); then
        printf '%d consecutive launches stalled (dxgkrnl degradation) — restart WSL\n' "$_stalls"
        return 1
    fi
    return 0
}

# _tac_adapter_health_check — unified pre-check for WSL2 GPU adapter health.
# @returns 0 when healthy, 1 when the adapter is degraded (reason on stdout).
#
# THE CYCLE COUNT IS NOT PART OF THIS VERDICT (2026-11-17).  It used to refuse here on
# a spent ledger, which made `model autotune` exit before probing anything even after
# the batch and the row guard were changed — a third copy of one threshold.  A spent
# ledger is a boot-budget question with a boot-budget answer, and bin/autotune-rows.sh
# now arms bin/wsl-restart.sh for it at the START of a run.  What remains HERE is the
# evidence that the adapter itself is degraded: consecutive launch stalls, and dxgkrnl
# errors in the kernel log.  The count is still readable via _tac_cuda_cycle_check.
_tac_adapter_health_check() {
    local _msg=""
    # swallow-ok: a spent count prints a note; its rc is the REPORT here, never a refusal
    _msg=$(_tac_cuda_cycle_check 2>/dev/null) || true
    if [[ -n "$_msg" ]]; then
        # NOT a failure: the rc this line explains is 0.  Block form keeps one >&2 in this file.
        {
            printf 'note: %s (informational; the ledger is reset by a restart, not a refusal)\n' "$_msg"
        } >&2
    fi
    if ! _msg=$(_tac_cuda_stall_check); then
        printf '%s\n' "$_msg"
        return 1
    fi
    if ! _msg=$(_tac_dxg_health_check); then
        printf 'critical dxgkrnl GPU errors in dmesg (-12/-75/wait timeout) — restart WSL\n'
        return 1
    fi
    return 0
}

# ── Shared clean-room isolation (autotune-rows, bench-rows, model bench) ──────
_TAC_CLEANROOM_WATCHDOGS_STOPPED=()
_TAC_CLEANROOM_TENANTS_STOPPED=()
_TAC_CLEANROOM_RUNNERS_STOPPED=()
_TAC_CLEANROOM_RUNNERS_HELD=()
_TAC_CLEANROOM_RUNNERS_BUSY=()
_TAC_CLEANROOM_FLEET_SWITCHED=0
_TAC_CLEANROOM_ENTERED=0
_TAC_CLEANROOM_REPO=""
_TAC_CLEANROOM_LOG=""
_TAC_CLEANROOM_QUIET=0

# _tac_cleanroom_msg <message> — emit a clean-room status line and append to log if set.
_tac_cleanroom_msg() {
    if [[ "${_TAC_CLEANROOM_QUIET:-0}" != "1" ]]; then
        printf '%s\n' "$*"
    fi
    if [[ -n "${_TAC_CLEANROOM_LOG:-}" ]]; then
        printf '%s\n' "$*" >> "$_TAC_CLEANROOM_LOG"
    fi
}

# _tac_cleanroom_warn <message> — emit a clean-room warning to stderr (and log if set).
_tac_cleanroom_warn() {
    {
        printf '%s\n' "$*"
        if [[ -n "${_TAC_CLEANROOM_LOG:-}" ]]; then
            printf '%s\n' "$*" >> "$_TAC_CLEANROOM_LOG"
        fi
    } >&2
}

# _tac_cleanroom_runner_refusal — run the runner hold (and its census report) once an entry
# has passed the foreign-tenant and fleet steps, and refuse with 7 when CI is in flight.
# ONE function, two call sites (v49): a box whose stops are refused by the test seam still
# needs the CENSUS, while a measuring box needs both the census and the held pids.  Sharing
# this keeps the enter function inside the §18.3 10.4 length bound and the refusal
# identical on both paths.
_tac_cleanroom_runner_refusal() {
    local _runner_rc=0
    _tac_cleanroom_hold_runners || _runner_rc=$?
    _tac_cleanroom_runner_report
    (( _runner_rc == 7 )) || return 0
    # A BUSY RUNNER REFUSES THE SWEEP (v49).  Its job is left running (never killed, the
    # 2026-11-30 rule) and nothing is measured: a row taken beside CI is contaminated, so
    # "leave it" is the wrong direction for a measurement.
    _tac_cleanroom_warn \
        "=== clean-room: REFUSING — a CI runner has a job IN FLIGHT; a row taken beside it" \
        "is CONTENDED (measured 8-15x).  Nothing will be measured; re-run when CI is idle."
    # DO NOT CLEAR THE FLAG BEFORE ASKING FOR THE RESTORE (v55).  `_tac_cleanroom_restore`
    # gates on `_TAC_CLEANROOM_ENTERED == 1`, so zeroing it here first turned this restore into
    # a NO-OP while the comment claimed "runners held so far released": measured 2026-12-10
    # 18:18-18:24 in `model autotune 3` (autotune-20261210-181818-rows-3_to_3.log), the entry
    # had already switched the fleet to the hosted model and stopped the chat lane, then the
    # hold found a busy runner, refused with 7, and the box kept BOTH — the fleet stayed on the
    # paid lane with its slot intact and the lane stayed down until it was cleared by hand.
    _tac_cleanroom_restore   # restores what this entry stood down, and consumes the flag itself
    return 7   # 7 = CI in flight; whatever this entry stood down has now been put back
}

# _tac_cleanroom_reap_unsupervised — TERM/KILL CUDA llama-server processes with no unit.
_tac_cleanroom_reap_unsupervised() {
    local _p _cmd _w8
    while IFS= read -r _p; do
        [[ -n "$_p" ]] || continue
        # swallow-ok: a process that exited mid-scan has no cmdline
        _cmd="$(tr '\0' ' ' < "/proc/$_p/cmdline" 2>/dev/null)" || _cmd=""
        _tac_cleanroom_msg \
            "clean-room: stopping unsupervised CUDA server pid $_p: ${_cmd:-unknown}"
        # swallow-ok: a pid that already exited is the outcome wanted
        kill -TERM "$_p" 2>/dev/null || true
        _w8=0
        # swallow-ok: probe loop checking whether the process exited under TERM
        while kill -0 "$_p" 2>/dev/null && (( _w8 < 15 )); do
            sleep 1
            _w8=$(( _w8 + 1 ))
        done
        # swallow-ok: checking whether the process survived TERM to escalate to KILL
        if kill -0 "$_p" 2>/dev/null; then
            # swallow-ok: the read-back below reports a survivor
            kill -KILL "$_p" 2>/dev/null || true
            sleep 1
        fi
        # swallow-ok: read-back check verifying whether the process is gone
        if kill -0 "$_p" 2>/dev/null; then
            _tac_cleanroom_msg "clean-room: could NOT stop pid $_p - census may refuse"
        else
            _tac_cleanroom_msg \
                "clean-room: stopped pid $_p (no unit to restore - relaunch by hand)"
        fi
    done < <(_tac_unsupervised_cuda_pids)
}

# _tac_cleanroom_drain_card — wait (bounded) for VRAM usage to settle after stops.
#
# SETTLED IS A BAND, NOT AN EQUALITY (v47, 2026-12-08).  This gate used to require three
# BIT-EXACT consecutive readings, which no unified-memory box can produce: the WSL2
# compositor holds 1.6-2.4 GiB and drifts by tens of MiB between samples, so memory.used
# never repeats (measured at idle on the RTX Spark N1X, 2026-12-08: 1639 1619 1608 1591
# 1612 1606 1604 1607 1608 1606 1605 1626).  It returned 1 on EVERY run, exported
# AUTOTUNE_DRAIN_UNSETTLED=1, and stamped every row on this box INDICATIVE — the autotune-1
# run of 2026-12-08 printed "still moving (2347 MiB) after 30s" and then, in the same
# breath, a census that PROVED single tenancy (tenant_count=0, held 2361 MiB of 6144).
# A tenant that is still unloading releases hundreds of MiB per sample; a desktop releases
# none.  Settling on a tolerance band keeps the teeth against a draining tenant and stops
# refusing a card that is merely breathing.  TAC_CLEANROOM_DRAIN_TOL_MIB overrides the band.
_tac_cleanroom_drain_card() {
    command -v nvidia-smi >/dev/null 2>&1 || return 0
    local _cr_used="" _cr_waited=0 _cr_n=0 _cr_tries=15
    local _cr_band="${TAC_CLEANROOM_DRAIN_TOL_MIB:-64}"
    local _cr_gap="${TAC_CLEANROOM_DRAIN_INTERVAL_S:-2}"
    local _cr_i _cr_lo _cr_hi
    local -a _cr_hist=()
    [[ "$_cr_band" =~ ^[0-9]+$ ]] || _cr_band=64
    [[ "$_cr_gap" =~ ^[0-9]+$ ]] || _cr_gap=2
    # A SAMPLE COUNT, not a seconds counter: the window stays the 15 readings the gate has
    # always taken, and the poll interval is a seam the suite can set to 0.
    while (( _cr_n < _cr_tries )); do
        _cr_used="$(_tac_gpu_used_mib)"
        [[ -n "$_cr_used" ]] || break
        if [[ "$_cr_used" =~ ^[0-9]+$ ]]; then
            _cr_hist+=("$_cr_used")
            # Only the last three readings decide: a tenant's release is visible there,
            # and an older floor says nothing about what the card is doing now.
            if (( ${#_cr_hist[@]} > 3 )); then _cr_hist=("${_cr_hist[@]:1}"); fi
            if (( ${#_cr_hist[@]} == 3 )); then
                _cr_lo="${_cr_hist[0]}"
                _cr_hi="${_cr_hist[0]}"
                for _cr_i in "${_cr_hist[@]}"; do
                    # `if`, not `(( )) && x=`: a false test would make the loop body fail
                    # under the `set -e` some suites run this helper under.
                    if (( _cr_i < _cr_lo )); then _cr_lo="$_cr_i"; fi
                    if (( _cr_i > _cr_hi )); then _cr_hi="$_cr_i"; fi
                done
                if (( _cr_hi - _cr_lo <= _cr_band )); then
                    _tac_cleanroom_msg \
                        "clean-room: card drained - ${_cr_used} MiB held within a ${_cr_band} MiB band after ${_cr_waited}s"
                    return 0
                fi
            fi
        fi
        _cr_n=$(( _cr_n + 1 ))
        if (( _cr_n < _cr_tries )); then
            sleep "$_cr_gap"
            _cr_waited=$(( _cr_waited + _cr_gap ))
        fi
    done
    if [[ -n "$_cr_used" ]]; then
        _tac_cleanroom_msg \
            "clean-room: WARNING still moving (${_cr_used} MiB, above a ${_cr_band} MiB band) after ${_cr_waited}s"
        # 1 = the baseline below would judge a card another process still owns.  The caller
        # exports the flag so every row this hold measures is stamped INDICATIVE.
        return 1
    fi
    return 0
}

# _tac_cleanroom_note_unsettled_drain — record that the drain closed with VRAM moving, so
# every row this hold measures is stamped INDICATIVE.  Extracted from the enter function to
# keep it under the function-length ratchet's bound.
_tac_cleanroom_note_unsettled_drain() {
    AUTOTUNE_DRAIN_UNSETTLED=1
    export AUTOTUNE_DRAIN_UNSETTLED
    _tac_cleanroom_warn \
        "clean-room: the card was still MOVING when the drain window closed —" \
        "rows measured under this hold are stamped INDICATIVE (single-tenancy was not proved)"
}

# _tac_cleanroom_switch_fleet [lane] -- point the fleet model away from the lane under test.
# Sets _TAC_CLEANROOM_FLEET_SWITCHED on success so the restore path knows to switch it back.
_tac_cleanroom_switch_fleet() {
    local _lane="${1:-}"
    local _fleet_script="$_TAC_CLEANROOM_REPO/bin/fleet-model.sh"
    local _openclaw_cfg="${OPENCLAW_CONFIG:-$HOME/.openclaw/openclaw.json}"
    [[ -f "$_openclaw_cfg" && -f "$_fleet_script" ]] || return 0
    local _fleet_out=""
    if _fleet_out=$(bash "$_fleet_script" sweep 2>&1); then
        _TAC_CLEANROOM_FLEET_SWITCHED=1
        [[ -n "$_fleet_out" ]] && _tac_cleanroom_msg "$_fleet_out"
    else
        [[ -n "$_fleet_out" ]] && _tac_cleanroom_msg "$_fleet_out"
        _tac_cleanroom_msg \
            "=== WARNING: fleet model NOT switched - agents will be denied ${_lane:-lane}"
    fi
}

# _tac_cleanroom_stops_allowed -- may this clean-room stop units? (v28)
#
# THE PROBLEM.  The stops in _tac_cleanroom_enter are keyed on LITERAL unit names and on the
# host profile's lane, NOT on LLAMA_WATCHDOG_CUDA_SUSPEND_FILE: that variable decides where the
# hold is RECORDED, not what gets STOPPED.  So sandboxing the marker left the stops live, and a
# test took the CUDA tier down three times (journal: watchdogs at 18:08:10, 18:42:12, 18:50:07;
# embedding lane 18:08:11/18:42:12/18:50:08; coder lane 18:08:15/18:42:17/18:50:13).
#
# Exporting LLAMA_CUDA_LANE_UNIT / LLM_AUTOTUNE_CENSUS from a test does NOT help:
# tools/host-profile.sh:442 UNSETS both before applying the profile, so a caller's value is
# discarded by design.  Measured: with both exported, `source env.sh` still yields the real
# units.  The override seam is not reachable from a test at all.
#
# THE PREDICATE.  TAC_TEST_TMPDIR is set by every suite that sandboxes this code and by nothing
# in production.  Refusing is safe because the VRAM baseline gate downstream
# (_tac_vram_baseline_verdict -> autotune-rows.sh:307-318 `exit 1`) refuses a resident lane as an
# `unlisted-holder`, so a skipped stop ABORTS the batch rather than producing a contended reading
# reported as clean.
#
# THE SEAM.  Refusing everything cost the only coverage of the stop ORDER -- every suite sets
# TAC_TEST_TMPDIR, so case 85 could never observe a stop.  TAC_CLEANROOM_ALLOW_STOPS=1 reopens
# the stops, and `declare -F systemctl` is what makes that safe: the predicate is about the CALL,
# not the caller's promise.  Every stop site invokes bare `systemctl` -- never `sudo`,
# `bash -c` or a "$SYSTEMCTL" indirection (4 sites, 0 indirections) -- so one function stub
# covers them all; a function is inherited by command substitution; and an unstubbed systemctl
# is a binary on PATH, which fails `declare -F`.  A production shell can only satisfy it by
# defining a fake systemctl first, which no script in this repo does.
#
# The REAP is deliberately NOT covered by the seam: a stop is restorable and recorded in the
# stopped-list, a kill is neither, and no systemctl stub can cover a `kill`.
_tac_cleanroom_stops_allowed() {
    [[ -z "${TAC_TEST_TMPDIR:-}" ]] && return 0
    if [[ "${TAC_CLEANROOM_ALLOW_STOPS:-0}" == "1" ]] && declare -F systemctl >/dev/null 2>&1; then
        _tac_cleanroom_msg \
            "=== clean-room: stops ENABLED under TAC_TEST_TMPDIR (systemctl is a shell function stub)"
        return 0
    fi
    return 1
}

# _tac_cleanroom_enter [repo_root] [lane_unit] [log_file] [quiet] — isolate GPU and CPU for
# clean-room measurement.  Refuses first (v51) while a CI runner has a job in flight or the
# card is another run's — nothing is touched in either case.  Then switches the fleet model
# off the primary lane, holds watchdogs, stops declared census tenants, holds actions.runner.*
# CI services, reaps unsupervised CUDA servers, stops the primary lane, and drains the card.
# _tac_cleanroom_runner_ctl <scope> <action> <unit> [flags...] — one runner unit driven in its
# OWN systemd scope.  A user unit needs `--user`; a SYSTEM unit needs root, so its action goes
# through `sudo -n` (never a prompt: a sweep must not hang waiting for a password) and its
# failure is the caller's to report.
_tac_cleanroom_runner_ctl() {
    local _scope="$1" _action="$2" _unit="$3"
    shift 3
    if [[ "$_scope" == system ]]; then
        "${_TAC_CLEANROOM_SUDO:-sudo}" -n systemctl "$_action" "$@" "$_unit"
    else
        systemctl --user "$_action" "$@" "$_unit"
    fi
}

# _tac_cleanroom_runner_units — every actions.runner.* unit on this box as "<scope>|<unit>".
#
# BOTH SCOPES (v48, measured 2026-12-08).  This box's own registrations are user units, but
# systemd/runner-cpu-isolation.conf declares its destinations as `system/<unit>` — its drop-ins
# land in /etc/systemd/system/ and describe SYSTEM units.  So a runner installed the way that
# file prepares for was invisible to this hold AND to bin/ci-runner-guard.sh, and would have
# competed for CPU through every measured row while both reported a clean box.  Listing needs no
# privilege in either scope; only acting on a system unit does.
_tac_cleanroom_runner_units() {
    local _scope _u
    for _scope in user system; do
        while IFS= read -r _u; do
            [[ -n "$_u" ]] && printf '%s|%s\n' "$_scope" "$_u"
        done < <(if [[ "$_scope" == user ]]; then
                     # swallow-ok: an unreadable USER manager yields no units, an answer (none)
                     systemctl --user list-unit-files 'actions.runner.*' --no-legend 2>/dev/null
                 else
                     # swallow-ok: as above, for the SYSTEM manager
                     systemctl list-unit-files 'actions.runner.*' --no-legend 2>/dev/null
                 fi | awk '{print $1}')
    done
}

# _tac_cleanroom_runner_pids — CI runner listeners on the box as "<pid>|<dir>", unit or not.
#
# WHY A PROCESS CENSUS (v49).  _tac_cleanroom_runner_units enumerates systemd units, and
# this box runs neither of its runners that way: `Runner.Listener run` under a supervisor,
# with no actions.runner.* unit in either scope.  So the hold saw nothing and the bench
# printed "0 runner" over a box running a 105-file unit suite and a 2 h integration job.
#
# EXE ONLY — the same rule as _tac_cuda_server_pids: a process can rename its argv, it
# cannot rename what it exec'd.  The EXE separates the listener from a job's worker, which
# execs .../bin/Runner.Worker, so one runner is never counted twice (busy and idle).  An
# argv test on $3 == run was tried first and is WRONG here: this box's cmdline carries only
# `Runner.Listener run` (measured 2026-12-10), so $3 is empty and the filter matched nothing.
# <dir> is the runner's own root (the parent of bin/), which is where its _diag/Worker_*.log
# lives.
#
# A systemctl FUNCTION is a test's stub (tests/unit/88-cleanroom-stop-seam.bats): the
# census yields nothing rather than reading the real /proc under a stub.
_tac_cleanroom_runner_pids() {
    declare -F systemctl >/dev/null && return 0
    local _d _exe
    for _d in /proc/[0-9]*
    do
        # swallow-ok: a process that exits mid-scan has no exe link; it cannot be a live runner
        _exe="$(readlink -f "$_d/exe" 2>/dev/null)" || continue
        [[ "${_exe##*/}" == "Runner.Listener" ]] || continue
        printf '%s|%s\n' "${_d#/proc/}" "$(
            # swallow-ok: an unreadable cwd reports the runner's exe path instead of its root
            cd "$(dirname "$_exe")/.." 2>/dev/null && pwd || printf '%s' "$_exe"
        )"
    done
}

# _tac_cleanroom_runner_busy_dir <runner-dir> — is a GitHub Actions job running there now?
# The unit-scoped _tac_cleanroom_runner_busy reads its answer from `systemctl show`; a
# runner with no unit has only its own working directory, and the evidence is the same:
# a Worker_<ts>-utc.log written inside the last two minutes (the reasoning and the bias are
# in _tac_cleanroom_runner_busy's header — a contended reading is a cost, a killed CI run
# is a false red on main).
_tac_cleanroom_runner_busy_dir() {
    local _dir="$1" _work
    [[ -n "$_dir" && -d "$_dir/_diag" ]] || return 1
    # swallow-ok: an unreadable _diag yields nothing, so the runner is NOT reported busy
    if ! _work="$(find "$_dir/_diag" -name 'Worker_*-utc.log' -mmin -2 2>/dev/null | head -1)"; then
        _work=""
    fi
    [[ -n "$_work" ]]
}

# _tac_cleanroom_hold_runners [restart] — stand every CI runner down for the sweep, journaling
# the request that brings it back.  Its own function since v48: the two-scope version pushed
# _tac_cleanroom_enter past the 100-line counter (§18.3 10.4).
#
# THREE OUTCOMES FOR ONE RUNNER, AND ONLY ONE OF THEM IS A HOLD:
#   * a unit that is up -> stopped (restartable through systemd) and journalled;
#   * an idle runner with NO unit (v49) -> held at SIGSTOP, released at restore by SIGCONT;
#   * a runner with a job IN FLIGHT (v49) -> named busy, left alone, and the sweep REFUSES
#     (rc 7).  A stop's safe direction is "leave it"; a measurement's is the opposite, and
#     this box's bench at 00:57-01:23 measured beside a CI job that then started a second
#     llama-server on the shared card.  There is no override: the job ends, the box frees.
# Returns 0 to proceed and 7 when a busy runner makes the box unusable for measurement.
_tac_cleanroom_hold_runners() {
    local _runner_units="" _rscope="" _r="" _pid _dir _busy=0
    _runner_units=$(_tac_cleanroom_runner_units)
    while IFS='|' read -r _rscope _r; do
        [[ -n "$_r" ]] || continue
        # The stop seam opens only for a `systemctl` FUNCTION (see the header of
        # tests/unit/88-cleanroom-stop-seam.bats), and a SYSTEM unit's stop goes through
        # sudo, which no such function can cover — so under a stub the system half is
        # refused rather than run against the real root manager.
        if [[ "$_rscope" == system ]] && declare -F systemctl >/dev/null; then
            _tac_cleanroom_msg \
                "clean-room: NOT holding system runner $_r - systemctl is a stub (test)"
            continue
        fi
        # swallow-ok: inactive runner units have nothing to hold
        _tac_cleanroom_runner_ctl "$_rscope" is-active --quiet "$_r" 2>/dev/null || continue
        # A job in flight is not a free unit -- see _tac_cleanroom_runner_busy above, which
        # owns the whole finding (v40).
        if _tac_cleanroom_runner_busy "$_r" "$_rscope"; then
            _TAC_CLEANROOM_RUNNERS_BUSY+=("unit|$_r")
            _tac_cleanroom_msg \
                "clean-room: runner $_r has a job IN FLIGHT - leaving CI alone"
            _busy=1
            continue
        fi
        # Journal the REQUEST to start it back before taking it down (v38).  A hard
        # kill of the sweep (SIGKILL, OOM, `wsl --shutdown`) skips restore() entirely,
        # and the stop above is lost with the stopped-list that held it — measured
        # 2026-11-25: two autotune sweeps were killed at 00:13 and 00:47 and all three
        # actions.runner.* units stayed stopped for 30+ min, so ubuntu-console CI
        # received nothing (CI-RUNNER-OFFLINE-001).  bin/ci-runner-guard.sh reads these
        # lines and holds the request for a bounded TTL, which keeps a LIVE sweep's
        # hold intact; here it is only the fallback for the process that dies.
        _tac_cleanroom_msg "clean-room: runner-hold-request $_r pid=$$ ts=$(date +%s)"
        # swallow-ok: a failed hold is reported by the else branch below, never hidden
        if _tac_cleanroom_runner_ctl "$_rscope" stop "$_r" >/dev/null 2>&1; then
            _TAC_CLEANROOM_RUNNERS_STOPPED+=("$_rscope|$_r")
            _tac_cleanroom_msg "clean-room: held runner $_r (prevents CI contention)"
        elif [[ "$_rscope" == system ]]; then
            _tac_cleanroom_msg \
                "clean-room: could NOT hold system runner $_r - needs passwordless sudo" \
                "(sudo -n systemctl stop $_r); CI may contend"
        else
            _tac_cleanroom_msg "clean-room: could NOT hold runner $_r - CI may contend"
        fi
    done <<< "$_runner_units"

    # The runners that are NOT units (v49).  A SYSTEMD unit's process is left to the loop
    # above: systemd owns its lifecycle, so SIGSTOP on it would fight the manager.
    while IFS='|' read -r _pid _dir
    do
        [[ "${_pid:-}" =~ ^[0-9]+$ ]] || continue
        [[ -n "${_TAC_CLEANROOM_RUNNERS_STOPPED[*]-}" ]] && \
            [[ " ${_TAC_CLEANROOM_RUNNERS_STOPPED[*]} " == *"|$_dir"* ]] && continue
        if _tac_cleanroom_runner_busy_dir "$_dir"; then
            _TAC_CLEANROOM_RUNNERS_BUSY+=("process|$_pid|$_dir")
            _tac_cleanroom_msg \
                "clean-room: runner pid $_pid ($_dir) has a job IN FLIGHT - leaving CI alone"
            _busy=1
            continue
        fi
        # THE SEAM IS THE `systemctl` STUB, not TAC_TEST_TMPDIR (v49).  Every BATS case sets
        # TAC_TEST_TMPDIR, so gating the hold on it would leave the hold itself untestable —
        # the same hole v28 closed for the stops.  Under a stub the census already yields
        # nothing (see _tac_cleanroom_runner_pids), so nothing can be signalled by accident;
        # the test's own overridden census is the only way a pid reaches here, which is the
        # property wanted: a pid is held only when BOTH the census and the hold agree on it.
        # SIGSTOP is restorable where a kill is not, so no journal request is needed; the
        # pair is the held-list entry and _tac_cleanroom_restore's SIGCONT.
        # swallow-ok: a pid that exited between the census and here is already not competing
        if kill -STOP "$_pid" 2>/dev/null; then
            _TAC_CLEANROOM_RUNNERS_HELD+=("$_pid|$_dir")
            _tac_cleanroom_msg \
                "clean-room: held runner pid $_pid (SIGSTOP, no unit; resumes at restore)"
        else
            _tac_cleanroom_msg \
                "clean-room: could NOT hold runner pid $_pid - CI may contend"
        fi
    done < <(_tac_cleanroom_runner_pids)

    (( _busy == 0 )) || return 7   # 7 = a busy runner makes the box unusable for measurement
    return 0
}

# _tac_cleanroom_runner_report — one line naming EVERY runner the census found and what
# happened to it.  "0 runner" over a running job was the false all-clear (v49); a count
# whose terms are never printed cannot be checked by the operator reading it.
_tac_cleanroom_runner_report() {
    local _n_stopped=${#_TAC_CLEANROOM_RUNNERS_STOPPED[@]}
    local _n_held=${#_TAC_CLEANROOM_RUNNERS_HELD[@]}
    local _n_busy=${#_TAC_CLEANROOM_RUNNERS_BUSY[@]} _b
    if (( _n_stopped + _n_held + _n_busy == 0 )); then
        _tac_cleanroom_msg "clean-room: runners: none running (units and processes both surveyed)"
        return 0
    fi
    _tac_cleanroom_msg \
        "clean-room: runners: ${_n_stopped} stopped, ${_n_held} held (SIGSTOP), ${_n_busy} busy"
    for _b in "${_TAC_CLEANROOM_RUNNERS_BUSY[@]:-}"
    do
        [[ -n "$_b" ]] || continue
        _tac_cleanroom_msg "clean-room:   BUSY ${_b#*|}"
    done
}

# _tac_cleanroom_runner_busy <unit> — is a GitHub Actions job running in this runner right now?
#
# A RUNNING JOB IS NOT A FREE UNIT.  `is-active` is true whenever the listener is up, including
# while it is executing a job, so the clean-room hold that tested only that killed CI mid-run:
# measured 2026-11-30, the sweep at 11:22:51 took wsl-console-arm64 down 1s into its job and
# GitHub recorded the run as `failure` (exit 143, "The runner has received a shutdown signal")
# with 514 BATS cases passed and none failed -- a killed job is indistinguishable from a broken
# commit to every reader of the run icon.  The same sweep at 10:36:34 stopped all three runners
# mid-flight.
#
# The runner's own diagnostics answer the only question that matters.  Each job writes
# `_diag/Worker_<YYYYMMDD-HHMMSS>-utc.log` (measured 2026-11-30; the name carries no agent), the
# file is appended to while the job runs, and it stops being written when the job ends.  An mtime
# inside the last two minutes therefore means a job is in flight or has only just finished --
# both are reasons not to stop the unit, and the bias is deliberately toward leaving CI alone:
# a contended reading is a cost, a killed CI run is a false red on main.
#
# Returns 0 when a job is in flight (caller must NOT stop), 1 otherwise.  The SCOPE is
# required for the `show` query (v48): a system-scope unit answers nothing to `--user show`,
# which read as "no job in flight" and would have stopped a system runner mid-job.
_tac_cleanroom_runner_busy() {
    local _unit="$1" _scope="${2:-user}" _dir="" _dg="" _work=""
    [[ -n "$_unit" ]] || return 1
    # `if !` rather than `|| _dir=""`: the assignment's status is the substitution's, so this
    # reads a failed probe without a swallow operator and stays safe under `set -e` in any caller.
    # swallow-ok: a unit with no WorkingDirectory yields empty, handled by the -d test below
    if ! _dir="$(_tac_cleanroom_runner_ctl "$_scope" show "$_unit" -p WorkingDirectory --value 2>/dev/null)"; then
        _dir=""
    fi
    [[ -n "$_dir" && -d "$_dir/_diag" ]] || return 1
    _dg="$_dir/_diag"
    # swallow-ok: an unreadable _diag yields nothing, so the runner is NOT reported busy
    if ! _work="$(find "$_dg" -name 'Worker_*-utc.log' -mmin -2 2>/dev/null | head -1)"; then
        _work=""
    fi
    [[ -n "$_work" ]]
}

# _tac_cleanroom_runners_in_flight — 0 when ANY CI runner on this box has a job in flight
# (or one that ended inside the busy window), 1 when every runner is idle.
#
# ONE PREDICATE, TWO CALLERS (v50).  _tac_cleanroom_hold_runners decides "busy" per runner
# and refuses with 7; autotune-rows' pre-flight wait must ask the SAME question before it
# announces the box idle, or the two disagree one line apart.  Measured 2026-12-10 05:47:51
# (`model autotune 1`): the pre-flight counted `Runner.Worker` processes, read 0 the second
# the job ended, printed "CI runner idle after 105s", and the clean-room then refused for the
# two minutes its Worker-log window stays hot — the batch exited 5 having measured nothing.
_tac_cleanroom_runners_in_flight() {
    local _scope _r _pid _dir
    # A live Worker process is a job running, whatever the logs say.  This is the arm the
    # pre-flight used to ask on its own; it stays as one SIGNAL, never the whole answer.
    # swallow-ok: pgrep exit 1 means no worker runs, which is the idle answer
    pgrep -fc '[R]unner\.Worker' >/dev/null 2>&1 && return 0
    while IFS='|' read -r _scope _r; do
        [[ -n "$_r" ]] || continue
        # swallow-ok: an inactive unit has no job to be in flight
        _tac_cleanroom_runner_ctl "$_scope" is-active --quiet "$_r" 2>/dev/null || continue
        _tac_cleanroom_runner_busy "$_r" "$_scope" && return 0
    done < <(_tac_cleanroom_runner_units)
    while IFS='|' read -r _pid _dir; do
        [[ -n "$_pid" ]] || continue
        _tac_cleanroom_runner_busy_dir "$_dir" && return 0
    done < <(_tac_cleanroom_runner_pids)
    return 1
}

# _tac_cleanroom_foreign_tenant — 0 when the GPU belongs to another agent's run, after
# SAYING so; 1 when the card is free.
#
# A FOREIGN TENANT IS NOT OURS TO STAND DOWN FOR (measured 2026-12-03 10:48-10:50 in
# ubuntu-console).  The VRAM baseline every caller asks AFTER the clean-room judges BYTES,
# and a lock holder that has not allocated yet is invisible to it: an investigator ingest
# held gpu.lock (pid 4041945) while the card read 6016 MiB, under the 6144 MiB census cap,
# so the census PASSED and the clean-room stopped two tenants, three CI runners, the
# watchdog timers and the chat lane, switched the fleet model — and the batch then halted
# at its own per-row tenancy gate (exit 5) without measuring a single row.
_tac_cleanroom_foreign_tenant() {
    local _holder=""
    _tac_gpu_foreign_owner || return 1
    # swallow-ok: the recorded pid is diagnostic detail; the refusal below does not depend on it
    _holder="$(_tac_gpu_lock_holder 2>/dev/null || true)"
    _tac_cleanroom_warn \
        "=== clean-room: REFUSING — the GPU belongs to another agent's run"
    _tac_cleanroom_warn \
        "    (investigator GPU lock, pid ${_holder:-unknown}); nothing was stood down and"
    _tac_cleanroom_warn \
        "    nothing was measured.  A restart will not fix it; re-run when the holder exits."
    return 0
}

# _tac_ci_cancel_in_flight — cancel the CI runs in flight on this repo, and say which.
#
# Only ever reached from _tac_ci_gate's explicit "c" choice: cancelling a peer's job is a
# visible act and is never taken automatically.  gh is asked for in_progress runs only — a
# QUEUED run holds no worker on the card, so it cannot contend and is left alone.
_tac_ci_cancel_in_flight() {
    local _gh="${TAC_GH_BIN:-gh}" _tpl='{{range .}}{{.databaseId}} {{.workflowName}}{{"\n"}}{{end}}'
    local _ids="" _id="" _name=""
    if ! command -v "$_gh" >/dev/null 2>&1
    then
        _tac_cleanroom_warn \
            "=== cannot cancel CI: $_gh is not on PATH — REFUSING rather than measuring beside it"
        return 1
    fi
    # swallow-ok: gh may be unauthenticated or offline; an empty answer refuses below
    _ids="$("$_gh" run list --status in_progress --limit 20 --template "$_tpl" 2>/dev/null)" || _ids=""
    if [[ -z "$_ids" ]]
    then
        _tac_cleanroom_warn \
            "=== CI reads in flight but gh listed no in_progress run — REFUSING; cancel it by hand"
        return 1
    fi
    while read -r _id _name
    do
        [[ -n "$_id" ]] || continue
        # swallow-ok: a failed cancel is warned on the else branch below
        if "$_gh" run cancel "$_id" >/dev/null 2>&1
        then
            _tac_cleanroom_msg "=== CI cancelled on your choice: run $_id ($_name)"
        else
            _tac_cleanroom_warn "=== FAILED to cancel CI run $_id ($_name) — cancel it by hand"
        fi
    done <<< "$_ids"
    return 0
}

# _tac_ci_wait_idle — poll the ONE in-flight predicate until CI clears, or give up.
# Returns 0 cleared, 1 still busy when the budget ran out (nothing was measured).
_tac_ci_wait_idle() {
    local _max="${TAC_CI_WAIT_SECONDS:-300}" _poll="${TAC_CI_POLL_SECONDS:-15}"
    local _waited=0 _step=0
    [[ "$_max" =~ ^[0-9]+$ ]] || _max=300
    [[ "$_poll" =~ ^[0-9]+$ ]] || _poll=15
    (( _poll > 0 )) || _poll=15
    _tac_cleanroom_msg "=== waiting up to ${_max}s for CI to finish (poll ${_poll}s)"
    while _tac_cleanroom_runners_in_flight
    do
        if (( _waited >= _max ))
        then
            _tac_cleanroom_warn \
                "=== CI is STILL in flight after ${_waited}s — REFUSING; nothing was measured"
            return 1
        fi
        _step=$_poll
        (( _step > _max - _waited )) && _step=$(( _max - _waited ))
        sleep "$_step"
        _waited=$(( _waited + _step ))
    done
    _tac_cleanroom_msg "=== CI runner idle after ${_waited}s — proceeding"
    return 0
}

# _tac_ci_gate — the card must be OURS before a bench or a sweep: refuse, cancel, or wait.
#
# Wayne, 2026-12-10: "keep refuse-by-default ... give the option to either cancel the ci and
# run the bench/autotune or wait for the ci to finish first.  I never want bench or autotune
# to run whilst something like ci is running."  So there is NO arm that measures anyway.
# The pre-flight this replaces waited 300 s, then WARNED that rows would be "stamped
# INDICATIVE" and returned 0, while the clean-room refused one line later for the same
# runner (measured 18:18-18:24, `model autotune 3`) — a promise the run never kept.
#
# Returns 0 when the card is ours (CI idle, cancelled on request, or a wait that cleared);
# 7 to refuse: the default, the answer "r", no controlling terminal, or a spent wait.
# The choice is ASKED, never taken — cancelling someone's job is theirs to say.
# TAC_CI_GATE_CHOICE=c|w|r answers without a terminal (scripted use and the suite).
_tac_ci_gate() {
    _tac_cleanroom_runners_in_flight || return 0
    local _choice="${TAC_CI_GATE_CHOICE:-}"
    if [[ -z "$_choice" ]]
    then
        if [[ ! -t 0 && ! -t 2 ]] || [[ -n "${GITHUB_ACTIONS:-}" ]]
        then
            _tac_cleanroom_warn \
                "=== CI is IN FLIGHT on this box — REFUSING.  A bench or a sweep beside a CI" \
                "job is CONTENDED (measured 8-15x) and its rows cannot certify; nothing was" \
                "measured.  Re-run when CI is idle, or answer with TAC_CI_GATE_CHOICE=c|w."
            return 7   # 7 = CI in flight; nothing was measured
        fi
        _tac_cleanroom_warn "=== CI is IN FLIGHT on this box.  A row taken beside it is CONTENDED (8-15x)."
        _tac_cleanroom_warn "    [c] cancel the running CI job(s) and continue"
        _tac_cleanroom_warn "    [w] wait up to ${TAC_CI_WAIT_SECONDS:-300}s for CI to finish"
        _tac_cleanroom_warn "    [r] refuse — nothing measured, nothing changed (DEFAULT)"
        printf '    choice: ' > /dev/tty
        IFS= read -r _choice < /dev/tty || _choice=""
    fi
    case "$_choice" in
        c|C)
            _tac_ci_cancel_in_flight || return 7   # 7 = the cancel failed; refuse
            _tac_cleanroom_runners_in_flight || return 0
            _tac_cleanroom_warn "=== CI still reads in flight after the cancel — REFUSING"
            return 7   # 7 = CI still in flight after the cancel; nothing was measured
            ;;
        w|W)
            _tac_ci_wait_idle || return 7   # 7 = the wait ran out; refuse
            return 0
            ;;
        *)
            _tac_cleanroom_warn \
                "=== REFUSING — CI is in flight and the choice was '${_choice:-no answer}'." \
                "Nothing was measured and nothing was changed."
            return 7   # 7 = the operator refused, or gave no answer
            ;;
    esac
}

# _tac_cleanroom_enter [lane] — take the box exclusive for a measurement sweep.  Stops the
# clean-room set (watchdogs, census tenants, CI runner holds — units AND unit-less processes,
# v49 — unsupervised CUDA servers, the lane), records every stop for restore(), and journals
# each hold so a killed sweep is recoverable by bin/ci-runner-guard.sh.  Returns 0 on entry, 1
# when the box could not be cleared, 5 when the GPU belongs to another tenant — in which case
# NOTHING is stopped or switched, because a run that cannot measure must not stand the fleet
# down for nothing — and 7 when a CI runner has a job IN FLIGHT (v49): refused before anything
# is touched (v51), or, if the job appeared in the gap, leaving the job running and releasing
# what had been held by then.  Nothing is measured either way.
_tac_cleanroom_enter() {
    local _default_repo
    _default_repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    _TAC_CLEANROOM_REPO="${1:-${REPO:-$_default_repo}}"
    local _lane="${2:-${LLAMA_CUDA_LANE_UNIT:-}}"
    _TAC_CLEANROOM_LOG="${3:-}"
    local _quiet="${4:-}"
    if [[ "$_quiet" == "--quiet" || "$_quiet" == "quiet" ]] \
        || [[ "$_quiet" == "1" || "${TAC_CLEANROOM_QUIET:-0}" == "1" ]]; then
        _TAC_CLEANROOM_QUIET=1
    else
        _TAC_CLEANROOM_QUIET=0
    fi
    _TAC_CLEANROOM_WATCHDOGS_STOPPED=()
    _TAC_CLEANROOM_TENANTS_STOPPED=()
    _TAC_CLEANROOM_RUNNERS_STOPPED=()
    _TAC_CLEANROOM_RUNNERS_HELD=()
    _TAC_CLEANROOM_RUNNERS_BUSY=()
    _TAC_CLEANROOM_FLEET_SWITCHED=0

    # THE CARD MUST BE OURS BEFORE ANYTHING IS STOOD DOWN (v42): the baseline judges bytes,
    # so a holder that has not allocated yet is invisible to it.  See the helper's header.
    if _tac_cleanroom_foreign_tenant; then
        _TAC_CLEANROOM_ENTERED=0
        return 5   # 5 = another tenant owns the card; nothing stood down, nothing measured
    fi

    # A test must never stop a production unit (measured 2026-11-14, three times).
    # Predicate and safety argument: _tac_cleanroom_stops_allowed above.
    local _stops_allowed=0
    _tac_cleanroom_stops_allowed && _stops_allowed=1

    # A CI JOB IN FLIGHT IS ASKED BEFORE THE FLEET IS SWITCHED OR ANYTHING IS STOPPED (v51).
    # This is the same question the runner hold asks below, so a race is still refused there;
    # here it is asked as a PURE READ, because the refusal costs the caller the whole run and
    # it must not cost the box its serving lane as well.  Measured 2026-12-10 05:40:25,
    # `model autotune 1`: the fleet primary was switched to the hosted API and the chat lane
    # stopped, the runner hold then named a busy runner, and the entry refused with 7 —
    # a serving outage for a sweep that measured nothing.  An EXIT trap loses the restore on
    # SIGKILL/OOM, so the exposure is not always recovered.
    if (( _stops_allowed == 1 )) && [[ "${AUTOTUNE_CLEAN_ROOM:-1}" == "1" ]] \
        && _tac_cleanroom_runners_in_flight; then
        _tac_cleanroom_warn \
            "=== clean-room: REFUSING — a CI runner has a job IN FLIGHT; a row taken beside it" \
            "is CONTENDED (measured 8-15x).  Nothing was stood down and nothing will be" \
            "measured; re-run when CI is idle."
        _TAC_CLEANROOM_ENTERED=0
        return 7   # 7 = CI in flight; no stop, no fleet switch, nothing measured
    fi

    _TAC_CLEANROOM_ENTERED=1

    _tac_cleanroom_switch_fleet "$_lane"

    # A RUNNER CENSUS NEEDS NO STOP (v49).  The runner hold sits inside the stops_allowed gate
    # below only because every stop does; reading /proc and REPORTING is not a stop, and
    # leaving it out there would make a box with a job in flight read "not surveyed" — the
    # same false all-clear, one reason over.  A busy runner returns 7 like any other entry.
    if (( _stops_allowed == 0 )) && declare -F systemctl >/dev/null \
        && [[ "${AUTOTUNE_CLEAN_ROOM:-1}" == "1" ]]
    then
        # propagates 0 (proceed) or 7 (CI in flight), the same codes the measuring path returns
        _tac_cleanroom_runner_refusal || return $?
    fi

    if (( _stops_allowed == 0 )); then
        _tac_cleanroom_msg \
            "=== clean-room: REFUSING to stop real units under TAC_TEST_TMPDIR=${TAC_TEST_TMPDIR}" \
            "- a test must not take the production tier down; the baseline gate will refuse"
    elif [[ "${AUTOTUNE_CLEAN_ROOM:-1}" == "1" ]]; then
        _tac_cleanroom_msg "=== clean-room: isolating GPU and CPU for measurement"
        local _w _t _r _runner_units=""
        for _w in llama-watchdog.timer llama-watchdog-guard.timer llama-watchdog.service; do
            # swallow-ok: inactive watchdog units have nothing to hold
            systemctl --user is-active --quiet "$_w" 2>/dev/null || continue
            # swallow-ok: a failed hold is reported by the else branch below, never hidden
            if systemctl --user stop "$_w" >/dev/null 2>&1; then
                _TAC_CLEANROOM_WATCHDOGS_STOPPED+=("$_w")
                _tac_cleanroom_msg "clean-room: held $_w (would otherwise revive stopped tenants)"
            else
                _tac_cleanroom_msg "clean-room: could NOT hold $_w - a tenant may revive mid-run"
            fi
        done
        for _t in ${LLM_AUTOTUNE_CENSUS:-}; do
            # swallow-ok: inactive tenant units have nothing to stop
            if systemctl --user is-active --quiet "$_t" 2>/dev/null; then
                # swallow-ok: a failed stop is reported by the else branch below
                if systemctl --user stop "$_t" >/dev/null 2>&1; then
                    _TAC_CLEANROOM_TENANTS_STOPPED+=("$_t")
                    _tac_cleanroom_msg "clean-room: stopped tenant $_t"
                else
                    _tac_cleanroom_msg "clean-room: could NOT stop $_t - readings will be CONTENDED"
                fi
            fi
        done
        # Codes, not words (v38): the file-state column is OFFSET from `first` and
        # 7 = CI in flight, propagated exactly as the census-only path above returns it
        _tac_cleanroom_runner_refusal || return $?
        # The reap is NOT covered by the seam: a stop is restorable and recorded in the
        # stopped-list, a kill is neither, and no systemctl stub can cover a `kill`.
        if [[ "${AUTOTUNE_CLEAN_ROOM_REAP_UNSUPERVISED:-1}" == "1" ]]; then
            if [[ -n "${TAC_TEST_TMPDIR:-}" ]]; then
                _tac_cleanroom_msg \
                    "=== clean-room: REFUSING to reap unsupervised pids under TAC_TEST_TMPDIR"
            else
                _tac_cleanroom_reap_unsupervised
            fi
        fi
    else
        _tac_cleanroom_msg \
            "=== clean-room: DISABLED (AUTOTUNE_CLEAN_ROOM=${AUTOTUNE_CLEAN_ROOM:-})"
    fi

    # OUTSIDE the AUTOTUNE_CLEAN_ROOM block: =0 skips the revivers and tenants, still reaches
    # here, and prints "DISABLED" while doing it. Same predicate: a test must not stop a lane.
    if [[ -n "$_lane" ]] && (( _stops_allowed == 1 )); then
        # swallow-ok: failure to stop the lane is warned explicitly below
        if ! systemctl --user stop "$_lane" >/dev/null 2>&1; then
            _tac_cleanroom_warn "clean-room: could not stop $_lane — baseline below decides"
        fi
    fi

    if [[ "${AUTOTUNE_CLEAN_ROOM:-1}" == "1" ]]; then
        # swallow-ok: an unsettled card is reported here AND stamped on the rows below, not hidden
        if ! _tac_cleanroom_drain_card; then
            _tac_cleanroom_note_unsettled_drain
        fi
    fi
}

# _tac_cleanroom_restore — idempotently restore watchdogs, tenants, runners, and fleet model.
_tac_cleanroom_restore() {
    # RESTORE WHAT WAS DONE, NOT WHAT ONE FLAG SAYS SHOULD HAVE BEEN (v55).  The flag alone
    # was the whole guard, so any path that cleared it first made this function a no-op while
    # everything it owed was still owed — which is exactly what the runner refusal did (see
    # its header).  A recorded stop, a held runner, or a fleet switch each owe a restore on
    # their own, so the question is asked of the RECORD.
    local _owed=0
    if (( ${_TAC_CLEANROOM_ENTERED:-0} == 1 )); then _owed=1; fi
    if (( ${_TAC_CLEANROOM_FLEET_SWITCHED:-0} == 1 )); then _owed=1; fi
    if (( ${#_TAC_CLEANROOM_WATCHDOGS_STOPPED[@]} > 0 )); then _owed=1; fi
    if (( ${#_TAC_CLEANROOM_TENANTS_STOPPED[@]} > 0 )); then _owed=1; fi
    if (( ${#_TAC_CLEANROOM_RUNNERS_STOPPED[@]} > 0 )); then _owed=1; fi
    if (( ${#_TAC_CLEANROOM_RUNNERS_HELD[@]} > 0 )); then _owed=1; fi
    (( _owed == 1 )) || return 0
    _TAC_CLEANROOM_ENTERED=0
    local _w _t _r _rscope _runit
    for _w in "${_TAC_CLEANROOM_WATCHDOGS_STOPPED[@]:-}"; do
        [[ -n "$_w" ]] || continue
        # swallow-ok: a failed release is reported by the else branch below, never hidden
        if systemctl --user start "$_w" >/dev/null 2>&1; then
            _tac_cleanroom_msg "clean-room: released watchdog $_w"
        else
            _tac_cleanroom_warn "clean-room: FAILED to release $_w - start it by hand"
        fi
    done
    _TAC_CLEANROOM_WATCHDOGS_STOPPED=()
    for _t in "${_TAC_CLEANROOM_TENANTS_STOPPED[@]:-}"; do
        [[ -n "$_t" ]] || continue
        # swallow-ok: a failed restore is reported by the else branch below, never hidden
        if systemctl --user start "$_t" >/dev/null 2>&1; then
            _tac_cleanroom_msg "clean-room: restored tenant $_t"
        else
            _tac_cleanroom_warn "clean-room: FAILED to restore $_t - start it by hand"
        fi
    done
    _TAC_CLEANROOM_TENANTS_STOPPED=()
    for _r in "${_TAC_CLEANROOM_RUNNERS_STOPPED[@]:-}"; do
        [[ -n "$_r" ]] || continue
        # "<scope>|<unit>": a system unit goes back through sudo, a user unit through --user.
        _rscope="${_r%%|*}"
        _runit="${_r#*|}"
        # swallow-ok: a failed release is reported by the else branch below, never hidden
        if _tac_cleanroom_runner_ctl "$_rscope" start "$_runit" >/dev/null 2>&1; then
            _tac_cleanroom_msg "clean-room: released runner $_runit"
        else
            _tac_cleanroom_warn "clean-room: FAILED to release $_runit - start it by hand"
        fi
    done
    _TAC_CLEANROOM_RUNNERS_STOPPED=()
    # The SIGSTOP holds (v49) go back FIRST: a frozen listener is not in any stopped-list
    # systemd can restart, and SIGCONT on a pid that has since exited is harmless.
    local _hp _hdir
    for _hp in "${_TAC_CLEANROOM_RUNNERS_HELD[@]:-}"; do
        [[ -n "$_hp" ]] || continue
        _hdir="${_hp#*|}"
        # swallow-ok: a pid that exited while held is already not competing; the warning below reports a live one
        if kill -CONT "${_hp%%|*}" 2>/dev/null; then
            _tac_cleanroom_msg "clean-room: released runner pid ${_hp%%|*} (SIGCONT, $_hdir)"
        else
            _tac_cleanroom_warn \
                "clean-room: runner pid ${_hp%%|*} ($_hdir) is gone - nothing to resume"
        fi
    done
    _TAC_CLEANROOM_RUNNERS_HELD=()
    _TAC_CLEANROOM_RUNNERS_BUSY=()
    if (( ${_TAC_CLEANROOM_FLEET_SWITCHED:-0} == 1 )); then
        _TAC_CLEANROOM_FLEET_SWITCHED=0
        local _fleet_script="${_TAC_CLEANROOM_REPO:-}/bin/fleet-model.sh"
        # A FROZEN SNAPSHOT CAN BE GONE BY THE TIME THE RUN ENDS (v53), and this used to skip
        # the restore in SILENCE.  Measured 2026-12-10: a finished `autotune-rows.sh 3` left
        # the fleet on the sweep model with its slot intact, and nothing on disk said why.  A
        # long run executes from /tmp/llm-harness-snap.* and another run's cleanup reaps those
        # trees BY AGE, so a run can outlive its own copy of this tool.  The slot is an
        # absolute path and `restore` is idempotent, so the real checkout answers instead;
        # only when NEITHER exists does this refuse, by name, with the command a human needs.
        if [[ ! -f "$_fleet_script" ]]
        then
            _fleet_script="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/fleet-model.sh"
            _tac_cleanroom_warn \
                "clean-room: the run's snapshot has no fleet-model.sh - restoring through $_fleet_script"
        fi
        if [[ ! -f "$_fleet_script" ]]
        then
            _tac_cleanroom_warn \
                "clean-room: FAILED to restore fleet model - no fleet-model.sh to run; run bin/fleet-model.sh restore"
        elif ! bash "$_fleet_script" restore
        then
            _tac_cleanroom_warn \
                "clean-room: FAILED to restore fleet model - run bin/fleet-model.sh restore"
        fi
    fi
}

# end of file
