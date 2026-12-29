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
# Module Version: 74
#   v74 (2026-12-29): _tac_suspend_release's handover wait is a WALL-CLOCK
#     bound and the gpu-busy probe inside it is timeout-wrapped.  The old
#     loop counted only its own 3 s polls, so a slow or hung detector
#     (gpu-busy.sh's nvidia-smi calls carry no timeout) stretched a nominal
#     30 s wait without limit — the EXIT-trap hang the wait's own comment
#     says must not happen, and the shape behind test file 85 hitting CI's
#     900 s bound (run 52530899257).
#   v73 (2026-12-27): fix swallow-ok marker quality (3 orphan, 4 short) in suspend helpers.
#   v72 (2026-12-26): suspend release/clear_own refuse by name when
#     the marker mutex cannot be taken or the rm does not land — the
#     unlocked check+rm fallback could delete a new owner's marker,
#     and an unchecked rm journalled a release that never happened
#     (audit batch C).
#   v71 (2026-12-23): suspend acquire/held/release serialise on a flock
#     ("<marker>.lock", never unlinked) across check+stamp, stale-clear
#     and owner-check+remove.  The check-then-overwrite acquire let two
#     acquirers both read NOT HELD and both stamp (both believing they
#     owned the card), and a reader's stale-clear could delete a marker
#     stamped live between its check and its rm.  Semantics and return
#     codes are unchanged; a lock that cannot be taken makes acquire
#     refuse (rc 2) and held answer HELD (conservative).
#   v70 (2026-12-21): restore executable bit stripped by snapshot push.
#   v69 (2026-12-20): pure autotune chunk arithmetic
#     (_tac_autotune_chunk_rows / _tac_autotune_boots_needed) so a multi-row
#     sweep is planned against the 60-cycle boot budget before it starts.
#   v67 (2026-12-20): inherit live ancestor clean-room ownership token.
#   v61 (2026-12-19): suspend acquire is re-entrant for its own pid —
#     refreshing an own-shell serve marker instead of refusing it.
#   v59 (2026-12-18): suspend marker records pid, /proc start-time, purpose
#     and cmd; pid-reuse and aged legacy bare-shell markers read stale, while
#     purpose=serve/measure live owners remain protected.
#   v58 (2026-12-10): split GPU VRAM/health helpers into bin/_tac-lib-gpu.sh,
#     CI runner gate into bin/_tac-lib-ci.sh (with bounded TAC_CI_PROMPT_TIMEOUT),
#     and clean-room/window lifecycle into bin/_tac-lib-cleanroom.sh behind this facade.
#   v57 (2026-12-10): (1) define _tac_gpu_free_mib (honouring TAC_SMI_BIN and multi-GPU min);
#     (2) fix _tac_cleanroom_restore's reaped-snapshot fallback to prefer TAC_HARNESS_ORIG_REPO
#     and verify BASH_SOURCE dir exists; (3) release $SUSPEND before _tac_cleanroom_restore in
#     _tac_cleanroom_runner_refusal so llama-lane-arbiter does not skip lane restart, and
#     record non-census _lane stops in _TAC_CLEANROOM_TENANTS_STOPPED; (4) make _tac_ci_gate [c]
#     wait boundedly for async cancel + 2m Worker log cool-down and skip runs on other boxes;
#     (5) add github-actions-runner*.service to _tac_cleanroom_runner_units, fix cgroup dedup
#     for unit-owned Runner.Listener PIDs, and journal runner-sigstop-request.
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

# The suspend mutex: a flock on "<marker>.lock" (never unlinked — unlinking
# the flocked file would let a waiter hold the old inode while a third
# party locks a fresh one).  Held only across the short check+stamp /
# stale-clear / check+remove critical sections, never across a run: the
# MARKER is the hold, the flock only makes deciding who owns it atomic.
# Depth-counted per shell so a nested call for the same marker cannot
# deadlock against itself; nesting a DIFFERENT marker is refused.
# Conditional init: this library is re-sourced (bench-rows sources it
# twice), and resetting the depth under a held mutex would leak the fd
# and deadlock the shell against itself.
: "${_TAC_SUSPEND_LOCK_FD:=}"
: "${_TAC_SUSPEND_LOCK_PATH:=}"
: "${_TAC_SUSPEND_LOCK_DEPTH:=0}"

# _tac_suspend_lock <file> — take (or nest) the marker mutex.
# @returns 0 held, 1 unavailable (no flock, unopenable, or busy past bound).
_tac_suspend_lock() {
    local _f="$1" _fd=""
    if (( _TAC_SUSPEND_LOCK_DEPTH > 0 )); then
        [[ "$_TAC_SUSPEND_LOCK_PATH" == "$_f" ]] || return 1
        _TAC_SUSPEND_LOCK_DEPTH=$(( _TAC_SUSPEND_LOCK_DEPTH + 1 ))
        return 0
    fi
    command -v flock >/dev/null 2>&1 || return 1
    if ! exec {_fd}>>"${_f}.lock"; then
        return 1
    fi
    if ! flock -x -w "${TAC_SUSPEND_LOCK_WAIT_S:-10}" "$_fd"; then
        # swallow-ok: closing the fd of a lock we never took
        { exec {_fd}>&-; } 2>/dev/null || true
        return 1
    fi
    _TAC_SUSPEND_LOCK_FD="$_fd"
    _TAC_SUSPEND_LOCK_PATH="$_f"
    _TAC_SUSPEND_LOCK_DEPTH=1
    return 0
}

# _tac_suspend_unlock — drop one nesting level; unlock at depth zero.
_tac_suspend_unlock() {
    (( _TAC_SUSPEND_LOCK_DEPTH > 0 )) || return 0
    _TAC_SUSPEND_LOCK_DEPTH=$(( _TAC_SUSPEND_LOCK_DEPTH - 1 ))
    (( _TAC_SUSPEND_LOCK_DEPTH > 0 )) && return 0
    local _fd="$_TAC_SUSPEND_LOCK_FD"
    _TAC_SUSPEND_LOCK_FD=""
    _TAC_SUSPEND_LOCK_PATH=""
    if [[ "$_fd" =~ ^[0-9]+$ ]]; then
        # swallow-ok: releasing a lock this shell holds; a second release is harmless
        flock -u "$_fd" 2>/dev/null || true
        # swallow-ok: closing the lock fd after unlock; closing twice is harmless
        { exec {_fd}>&-; } 2>/dev/null || true
    fi
    return 0
}

# _tac_suspend_pid <file> — the holder pid recorded in the suspend file, or empty.
_tac_suspend_pid() {
    [[ -f "$1" ]] || return 0
    # First field only: v59 markers carry start-time/purpose/cmd after the pid,
    # and digit-stripping the whole file would concatenate them into a false pid.
    # swallow-ok: unreadable/empty yields empty = "no owner recorded"
    awk 'NR==1 && $1 ~ /^[0-9]+$/ {print $1}' "$1" 2>/dev/null
}

# _tac_suspend_field <file> <n> — nth field of the marker's first line.
_tac_suspend_field() {
    [[ -f "$1" ]] || return 0
    # swallow-ok: absent suspend field reads empty for caller handling
    awk -v n="$2" 'NR==1 {print $n}' "$1" 2>/dev/null
}

# _tac_proc_start <pid> — /proc start-time (field 22), the pid-reuse witness.
_tac_proc_start() {
    # comm may contain spaces/parens: strip through the last ") " first.
    # swallow-ok: unreadable stat yields empty, treated as unknown, never stale
    sed 's/^.*) //' "/proc/$1/stat" 2>/dev/null | awk '{print $20}'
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
    # An unreadable cmdline yields empty, which the line records as unknown.
    # Collapse NUL AND newline: an argv element can contain a newline (a shell -c script
    # does), and one event then becomes several physical lines, so the log stops being
    # one-record-per-line and a reader cannot pair acquire against release. Measured
    # 2026-11-12: a bench acquire whose -c script was multi-line wrote the whole script
    # into the journal as raw lines.
    # swallow-ok: an unreadable cmdline is recorded as unknown; the audit line must not fail the hold
    _cmd=$(tr '\0\n' '  ' < "/proc/$$/cmdline" 2>/dev/null)
    # Journalling is best-effort by definition; the caller's rc is the result.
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

# _tac_suspend_stale_clear <file> <reason> — remove a stale marker; caller
# holds the marker mutex.  "Cleared" is claimed only on read-back: an
# unchecked rm logged a clear that never happened, once per reader tick.
# The NOT HELD answer stands either way (the owner is gone); a marker
# that survives is named and retried by the next reader.
_tac_suspend_stale_clear() {
    local _f="$1" _reason="$2"
    if rm -f "$_f" && [[ ! -e "$_f" ]]; then
        log "suspend: NOT HELD — $_reason ($_f); cleared the stale marker"
    else
        log "suspend: NOT HELD — $_reason ($_f); FAILED to clear the stale marker"
    fi
    return 0
}

# _tac_suspend_stale_owner <file> <pid> — 0 = stale (cleared), 1 = live owner.
_tac_suspend_stale_owner() {
    local _f="$1" _pid="$2"
    # PID REUSE: recorded start-time must match the live process, else the
    # owner died and an unrelated process inherited the pid (2026-12-18).
    local _rec_start _live_start
    _rec_start="$(_tac_suspend_field "$_f" 2)"
    if [[ "$_rec_start" =~ ^[0-9]+$ ]]; then
        _live_start="$(_tac_proc_start "$_pid")"
        if [[ -n "$_live_start" && "$_live_start" != "$_rec_start" ]]; then
            _tac_suspend_stale_clear "$_f" \
                "owner pid $_pid was recycled (start-time mismatch)"
            return 0
        fi
    fi
    # AGED LEGACY BARE-SHELL MARKER: pre-v59 markers carry only a pid, and
    # model use stamped the interactive shell's, which lives for days — pid
    # liveness alone wedged Basalt behind a shell that held nothing
    # (2026-12-18, owner bash aged 1h01m). A legacy marker whose owner is a
    # bare shell and older than TAC_SUSPEND_SHELL_STALE_S (default 3600) is
    # stale. v59 purpose=serve/measure markers are exempt: their owner is
    # deliberately holding, however long it lives.
    local _purpose _comm _age _stale_s
    _purpose="$(_tac_suspend_field "$_f" 3)"
    if [[ -z "$_purpose" ]]; then
        # swallow-ok: unreadable comm reads empty and the marker stays HELD
        _comm="$(cat "/proc/$_pid/comm" 2>/dev/null)"
        _stale_s="${TAC_SUSPEND_SHELL_STALE_S:-3600}"
        [[ "$_stale_s" =~ ^[0-9]+$ ]] || _stale_s=3600
        # swallow-ok: unstat-able marker ages 0 and stays HELD (conservative)
        _age=$(( $(date +%s) - $(stat -c %Y "$_f" 2>/dev/null || date +%s) ))
        case "$_comm" in
            # no *) arm: any other comm is a live owner, held by default
            bash|sh|zsh|fish|-bash|-zsh)
                if (( _age > _stale_s )); then
                    _tac_suspend_stale_clear "$_f" \
                        "legacy marker owned by bare shell pid $_pid, aged ${_age}s > ${_stale_s}s"
                    return 0
                fi
                ;;
        esac
    fi
    return 1
}

# _tac_suspend_held <file> — 0 = HELD, 1 = not held.  THE rule, for readers too.
# The decision runs under the marker mutex: the stale-clear inside is an rm,
# and unlocked it could delete a marker another acquirer had just stamped
# live between this reader's check and its rm.  A mutex that cannot be
# taken answers HELD — conservative for every reader (the watchdog delays
# a lane restart one tick; an acquirer refuses rather than double-owning).
_tac_suspend_held() {
    local _f="$1" _rc=0
    if ! _tac_suspend_lock "$_f"; then
        log "suspend: HELD (conservative) — cannot take ${_f}.lock to decide ownership"
        return 0
    fi
    _tac_suspend_held_locked "$_f" || _rc=$?
    _tac_suspend_unlock
    return "$_rc"
}

# _tac_suspend_held_locked — the held decision; caller holds the marker mutex.
_tac_suspend_held_locked() {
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
        _tac_suspend_stale_clear "$_f" "owner pid $_pid is gone"
        return 1
    fi
    local _state
    # Conservative: a holder we cannot classify is not evidence of a free lane.
    # swallow-ok: an unreadable stat yields empty, which the test below treats as HELD
    _state=$(awk '{print $3}' "/proc/$_pid/stat" 2>/dev/null)
    if [[ "$_state" == "Z" || "$_state" == "X" ]]
    then
        # v31: same reasoning as the gone-owner branch above — an unreaped dead
        # owner cannot release its own hold either, so nothing else will ever
        # clean this up.
        _tac_suspend_stale_clear "$_f" \
            "owner pid $_pid has EXITED (state $_state, unreaped)"
        return 1
    fi
    if _tac_suspend_stale_owner "$_f" "$_pid"; then return 1; fi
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
    local _f="$1" _rc=0
    if ! _tac_suspend_lock "$_f"; then
        log "suspend: REFUSING acquire — cannot take ${_f}.lock to decide ownership atomically"
        return 2   # 2 = the marker could not be written; the caller refuses to start
    fi
    _tac_suspend_acquire_locked "$_f" || _rc=$?
    _tac_suspend_unlock
    # Journalling outside the mutex: it is audit, not ownership, and a slow
    # journal append must not extend the critical section.
    if (( _rc == 0 )); then
        _tac_suspend_journal acquire "$_f"
    fi
    return "$_rc"
}

# _tac_suspend_acquire_locked — the acquire decision and stamp; caller holds
# the marker mutex, so check and stamp are one atomic step.
_tac_suspend_acquire_locked() {
    local _f="$1" _tmp
    # Own hold: refresh it (purpose/timestamp) rather than refuse. The
    # GGUF claim stamps the interactive shell, which outlives the server;
    # refusing its own marker wedged the next model use from that shell.
    if [[ "$(_tac_suspend_pid "$_f")" != "$$" ]] && _tac_suspend_held_locked "$_f"; then
        # Ancestor serve handover: a lane or measure run launched by the
        # shell that took the GGUF serve claim inherits the card, not a
        # foreign hold (2026-12-19 basalt-lane refused Wayne's own shell;
        # 2026-12-20 model autotune 4 refused the same shell, pid
        # 3054127, purpose=serve). Measure never takes an ancestor
        # MEASURE marker: the parent sweep owns it for the whole run and
        # a child release would drop it early. A serve marker is only
        # the shell's claim that its model holds the card; the measure
        # run taking it over (and releasing it at exit, letting the
        # watchdog restore the lane) is the intended succession.
        if [[ "$(_tac_suspend_field "$_f" 3)" != "serve" ]] \
           || ! _tac_suspend_owner_is_ancestor "$_f"; then
            return 1
        fi
    fi
    # Written to a temp file in the SAME directory (/dev/shm — one filesystem, so the
    # rename is atomic) and moved into place: a reader sees the old marker or the new
    # one, never an EMPTY one mid-write.  That matters more now than before, because
    # "empty" is NOT HELD — a torn write would let the watchdog restart the lane in
    # the microseconds an acquirer spends stamping it.
    _tmp="${_f}.tmp.$$"
    local _purpose="${TAC_SUSPEND_PURPOSE:-measure}" _cmd
    # swallow-ok: unreadable cmdline records unknown; the hold is the result
    _cmd=$(tr '\0\n' '  ' < "/proc/$$/cmdline" 2>/dev/null)
    if ! printf '%s %s %s %s\n' "$$" "$(_tac_proc_start "$$")" \
        "$_purpose" "${_cmd:0:160}" > "$_tmp" 2>/dev/null # swallow-ok: if ! tests write failure and returns rc 2
    then
        rm -f "$_tmp" 2>/dev/null   # swallow-ok: best-effort drop of the temp; rc 2 reports the outcome
        return 2   # 2 = the marker could not be written; the caller refuses to start
    fi
    if ! mv -f "$_tmp" "$_f" 2>/dev/null   # swallow-ok: the `if !` tests the failure and reports rc 2
    then
        rm -f "$_tmp" 2>/dev/null   # swallow-ok: best-effort drop of the temp; rc 2 reports the outcome
        return 2   # 2 = the rename could not be made; the caller refuses to start
    fi
    return 0
}

# _tac_suspend_clear_own <file> — remove the marker ONLY if this process
# owns it, atomically under the marker mutex, with NO gpu-busy wait (the
# hand-off paths in 11e clear a serve marker so a detached lane can take
# it; _tac_suspend_release's wait would stall that hand-off).  The unlocked
# pid-check-then-rm this replaces could delete a marker stamped by a new
# owner between the check and the rm.
# @returns 0 removed, 1 not ours (or mutex unavailable / rm failed;
# marker left, refusal named, no release journalled).
_tac_suspend_clear_own() {
    local _f="$1"
    if ! _tac_suspend_lock "$_f"; then
        log "suspend: REFUSING clear of $_f without the marker mutex (lock unavailable) — marker left"
        return 1
    fi
    if [[ "$(_tac_suspend_pid "$_f")" != "$$" ]]; then
        _tac_suspend_unlock
        return 1
    fi
    # The rm rc AND a read-back decide: an unchecked rm journalled a
    # release for a marker still standing (audit batch C).
    if ! rm -f "$_f" || [[ -e "$_f" ]]; then
        _tac_suspend_unlock
        log "suspend: FAILED to remove own marker $_f — marker left, no release recorded"
        return 1
    fi
    _tac_suspend_unlock
    _tac_suspend_journal release "$_f"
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
    [[ "$_wait" =~ ^[0-9]+$ ]] || _wait=30
    _poll="${TAC_SUSPEND_RELEASE_POLL_S:-3}"
    if ! [[ "$_poll" =~ ^[0-9]+$ ]] || (( _poll < 1 )); then
        _poll=3
    fi
    if [[ -x "$_sh" ]] && (( _wait > 0 )); then
        # WALL CLOCK, not poll-counting: the detector's own runtime is part
        # of the wait, and each probe is bounded by what is left of it, so
        # a hung gpu-busy.sh cannot hold this release past _wait.
        local _deadline=$(( SECONDS + _wait )) _left _probe
        while (( SECONDS < _deadline )); do
            _left=$(( _deadline - SECONDS ))
            _probe="$_left"
            (( _probe > 10 )) && _probe=10
            if timeout -k 2 "$_probe" "$_sh" --json >/dev/null 2>&1; then
                _stuck=0
                break
            fi
            _left=$(( _deadline - SECONDS ))
            (( _left > 0 )) || break
            (( _left < _poll )) && _poll="$_left"
            sleep "$_poll"
        done
        _waited=$(( _wait - (_deadline - SECONDS) ))
        (( _waited > _wait )) && _waited="$_wait"
        if (( _stuck == 1 )); then
            log "suspend-release: card still held after ${_waited}s - releasing the marker anyway (watchdog is the backstop)"
        elif (( _waited > 0 )); then
            log "suspend-release: card clear after ${_waited}s - releasing now so the watchdog can restart the lane"
        fi
    fi
    # Owner-check and remove under the marker mutex: unlocked, a takeover
    # acquirer could stamp its own live marker between the check above and
    # this rm, and the release would delete the NEW owner's hold.  A mutex
    # that cannot be taken REFUSES by name and leaves the marker (audit
    # batch C): the old unlocked fallback traded that race for a marker
    # a stale-clear removes once this pid is gone, and a named refusal
    # is recoverable where deleting a live owner's hold is not.
    if ! _tac_suspend_lock "$_f"; then
        log "suspend: REFUSING release of $_f without the marker mutex (lock unavailable) — marker left"
        return 1
    fi
    if [[ "$(_tac_suspend_pid "$_f")" != "$$" ]]; then
        _tac_suspend_unlock
        return 1
    fi
    if ! rm -f "$_f" || [[ -e "$_f" ]]; then
        _tac_suspend_unlock
        log "suspend: FAILED to remove own marker $_f — marker left, no release recorded"
        return 1
    fi
    _tac_suspend_unlock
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

# _tac_autotune_chunk_rows <cycles_left> <est_per_row> <min_per_row> <n_rows> — how many
# of the requested rows this boot should START.  Pure arithmetic, so the plan is testable
# without a GPU.  Five GGUF rows at the measured 13-21 cycles each (Glimmer 21, plus the
# spec-sampling probes) cannot fit one 60-cycle boot; starting them all anyway meant the
# last row began with the 13-cycle minimum in hand and died mid-row, spending the remainder
# for no verdict.  Planning by the ESTIMATE (default 20 in the wrapper) defers whole rows
# to the next boot instead.  0 = start none (below one row's minimum); an estimate of 0
# disables chunking and starts every row (the legacy behaviour, kept as the opt-out).
_tac_autotune_chunk_rows() {
    local _left="${1:-0}" _est="${2:-0}" _min="${3:-0}" _n="${4:-0}" _chunk=0
    [[ "$_left" =~ ^[0-9]+$ ]] || _left=0
    [[ "$_est" =~ ^[0-9]+$ ]] || _est=0
    [[ "$_min" =~ ^[0-9]+$ ]] || _min=0
    [[ "$_n" =~ ^[0-9]+$ ]] || _n=0
    if (( _n == 0 )); then printf '0\n'; return 0; fi
    if (( _est == 0 )); then printf '%s\n' "$_n"; return 0; fi
    if (( _left < _min )); then printf '0\n'; return 0; fi
    _chunk=$(( _left / _est ))
    # One row may still finish under the estimate when the minimum is met, and
    # deferring a sole row to a fresh boot it may not need wastes a restart.
    (( _chunk < 1 )) && _chunk=1
    (( _chunk > _n )) && _chunk="$_n"
    printf '%s\n' "$_chunk"
}

# _tac_autotune_boots_needed <cycles_left> <budget> <est_per_row> <n_rows> — estimated
# boots for the whole list: this boot spends what is left, later boots a full budget each.
_tac_autotune_boots_needed() {
    local _left="${1:-0}" _budget="${2:-0}" _est="${3:-0}" _n="${4:-0}" _total=0
    [[ "$_left" =~ ^[0-9]+$ ]] || _left=0
    [[ "$_budget" =~ ^[0-9]+$ ]] || _budget=0
    [[ "$_est" =~ ^[0-9]+$ ]] || _est=0
    [[ "$_n" =~ ^[0-9]+$ ]] || _n=0
    _total=$(( _n * _est ))
    if (( _total <= _left || _budget == 0 )); then printf '1\n'; return 0; fi
    printf '%s\n' "$(( 1 + (_total - _left + _budget - 1) / _budget ))"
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

# ── Shared clean-room isolation (autotune-rows, bench-rows, model bench) ──────
_TAC_CLEANROOM_WATCHDOGS_STOPPED=()
_TAC_CLEANROOM_TENANTS_STOPPED=()
_TAC_CLEANROOM_RUNNERS_STOPPED=()
_TAC_CLEANROOM_RUNNERS_HELD=()
_TAC_CLEANROOM_RUNNERS_BUSY=()
_TAC_CLEANROOM_FLEET_SWITCHED=0
# Inherit a live ancestor clean-room: entered=1 without owning its holds,
# so child rows neither re-park nor release the parent's runner hold.
# swallow-ok: dead owner means not inherited
if [[ "${TAC_CLEANROOM_OWNER_PID:-}" =~ ^[0-9]+$ ]] && kill -0 "$TAC_CLEANROOM_OWNER_PID" 2>/dev/null \
    && [[ "$TAC_CLEANROOM_OWNER_PID" != "$$" ]]
then
    _TAC_CLEANROOM_ENTERED=1
    _TAC_CLEANROOM_INHERITED=1
else
    _TAC_CLEANROOM_ENTERED=0
    _TAC_CLEANROOM_INHERITED=0
fi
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

# _tac_bin_lib_resolve <fragment> — resolve a companion library fragment next to this file,
# or via TAC_HARNESS_ORIG_REPO / REPO_ROOT for reaped snapshots and test sandboxes.
_tac_bin_lib_resolve() {
    local _frag="$1" _dir
    _dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    if [[ -f "$_dir/$_frag" ]]; then
        printf '%s\n' "$_dir/$_frag"
    elif [[ -n "${TAC_HARNESS_ORIG_REPO:-}" && -f "${TAC_HARNESS_ORIG_REPO}/bin/$_frag" ]]; then
        printf '%s\n' "${TAC_HARNESS_ORIG_REPO}/bin/$_frag"
    elif [[ -n "${REPO_ROOT:-}" && -f "${REPO_ROOT}/bin/$_frag" ]]; then
        printf '%s\n' "${REPO_ROOT}/bin/$_frag"
    elif [[ -n "${REPO:-}" && -f "${REPO}/bin/$_frag" ]]; then
        printf '%s\n' "${REPO}/bin/$_frag"
    else
        printf '_tac-bin-lib: missing fragment %s\n' "$_frag" >&2
        return 1
    fi
}

# shellcheck source=_tac-lib-gpu.sh
source "$(_tac_bin_lib_resolve _tac-lib-gpu.sh)"
# shellcheck source=_tac-lib-ci.sh
source "$(_tac_bin_lib_resolve _tac-lib-ci.sh)"
# shellcheck source=_tac-lib-cleanroom.sh
source "$(_tac_bin_lib_resolve _tac-lib-cleanroom.sh)"

# end of file
