#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 298
#   v298 (2026-12-31): an unreadable sample spread is warned about, and no longer silently empty.
#     `read -r _spread_full _spread < <(__autotune_sample_spread …)` ran against two UNINITIALISED
#     variables, so a helper that printed nothing (a python that cannot import, a snapshot with no
#     `.venv`) left both halves empty with no warning and no /tmp/at-spread-$$ written.  Measured on
#     rows 10 and 17 of the 2026-12-28 sweep: `_meas_drift_pct` was empty — exactly the case
#     `_p1_certifies_without_p2` exists to admit — and both rows were stamped INDICATIVE at that
#     function's `[[ "$_s" =~ ^[0-9] ]]` guard, on a spread it never measured.  The halves are now
#     initialised, and an empty spread prints a warning naming the python to check.  The p1-alone
#     decision itself is unchanged: an unreadable spread still fails closed.
#   v297 (2026-12-30): history-append now records engine-build provenance
#   v297 (2026-12-31): the drift refusal is recorded per BOOT
#     ($TAC_STATE_DIR/autotune-vram-drift.cache, `<boot_id> <MiB>`), so the rows wrapper can
#     refuse before it stands the lane down.  Card 4e221942: a known drift refusal stopped
#     the 24 GB lane and refused afterwards, so a repeat attempt on the same boot cost a
#     lane cycle for a run that could not measure.  A WSL restart changes boot_id, so the
#     entry cannot outlive the condition.
#   v296 (2026-12-30): history-append now records engine-build provenance
#     (LLAMA_BUILD_ID) beside the samples, per the Bayesian preregistration
#     readiness criteria; depth stays unrecorded here because the P1
#     certifying window is not a depth-axis (0/8192) measurement.
#   v295 (2026-12-28): the NVML sampler no longer probes under load.
#     Row 12 rerun with v294: the clock-sample probe was killed at its
#     15 s timeout in all three filled windows (P1, P2, P2-lift), so
#     every window fell back to hanging nvidia-smi and the row VOIDed
#     on an unreadable clock again; the same probe answers in 0.32 s
#     idle.  The stream now starts before the warm card, is supervised
#     (no probe), and only an exit-2 stream hands over to the smi loop.
#   v294 (2026-12-28): the bench clock sampler reads NVML when present.
#     Measured on the Dell under a sustained decode: every nvidia-smi
#     form hangs past its timeout and returns nothing (serial and
#     concurrent polls alike), so row 12's P1 window held one idle
#     sample and stamped INDICATIVE on an unreadable clock three runs
#     running, while NVML answered the same fields in ~0.02 s loaded
#     (735/2100 MHz, 75 C, 0x20).  tools.autotune clock-sample-stream
#     is tried first; nvidia-smi remains the fallback where NVML is
#     absent (ASUS GB10).  Floor, trend and thermal terms unchanged.
#   v293 (2026-12-28): convert 3 single-bracket [ -z ... ] tests to [[ -z ... ]] (§18.3 6.7).
#   v292 (2026-12-28): document unknown-arg exit 2 code (§18.3 9.7).
#   v291 (2026-12-28): document 10 autotune helper functions directly above definitions (§18.3 9.5).
#   v290 (2026-12-28): two more Dell doors from the same night. Row 12's P1
#     trend wait re-measured into a floor verdict and refused, because the
#     thermal explanation was only judged on the pre-wait window; the P1
#     window's own sustained SW-thermal share (S0 absence proven) now
#     explains trend/floor before and after the lift wait, as v239/v240
#     already did for the recorded share. Row 5 (ngl 24, CPU-bound) saved
#     indicative solely on p2 load 6.70/12: the row's own 6 decode threads
#     are half the machine, so the p2 contention re-sample now subtracts
#     the row's own threads (raw load above the core count still refuses
#     unadjusted). Floor and load bound unchanged.
#   v289 (2026-12-28): Dell row 12 VOIDed on a thermal clamp the P1 window
#     could not explain: P1 clock capture held one sample (a hung nvidia-smi
#     call ate the sampler window), so _THERMAL_EXPLAINS stayed unset while
#     the P2 window itself showed SW Thermal 0x20 in 80/82 samples at
#     735 MHz / 74-77 C, and the row was refused as a host clamp after a
#     300 s wait. Three fixes, floor unchanged: the clock sampler bounds
#     each smi call with timeout; the host-power query asks Id=507 in the
#     filter (the ProviderName-only form exited 1 after printing S0=0, so
#     standby absence was unreadable); and Phase 6 accepts the P2 window's
#     own sustained thermal share as the explanation when S0 entries read
#     0 in 6 h (the v238-v240 fact through the P2 door), stamping
#     thermal-limited instead of VOID. Unexplained or standby-ambiguous
#     clamps still VOID exactly as before.
#   v288 (2026-12-28): dflash discovery finds the Glimmer Aggressive draft.
#     The prefix glob used the full quant stem (...-Aggressive-Q6_K_P), but
#     the shipped draft is dflash-...-Aggressive-Q8_0.gguf, so HAS_DFLASH
#     stayed 0, Phase 5a never offered draft-dflash2, and the save cleared
#     the wired spec fields (rows 2/3 certified-slow, dflash restored by
#     hand).  Candidates now: env, the row's DECLARED draft when spec_type
#     is draft-dflash*, exact-stem prefix, quant-stripped-stem prefix, then
#     -LiLiCorr.  The declared draft also stops leaking into the MTP arm:
#     _sdmodel is only an MTP candidate when spec_type is draft-mtp.
#   v287 (2026-12-28): expand 6 single-line for loops in beam search (§18.3 4.2.6).
#   v286 (2026-12-27): fix swallow-ok marker quality (3 orphan, 1 short) in probe helpers.
#   v285 (2026-12-27): replace non-ASCII glyphs on executable echo lines
#     (bullet, em-dash, approx) with plain ASCII so tools/lint.sh reports
#     zero non-ASCII warnings.
#   v284 (2026-12-26): _bump_cuda_cycle refuses by name when the
#     shared ledger writer is unloaded, instead of a truncating
#     unlocked printf over the ledger — a reader mid-write saw an
#     empty count and a racing locked charge could be overwritten
#     (audit batch C).
#   v283 (2026-12-24): VRAM drift is sampled QUIESCENT, never against a
#     resident live server.  v275 reuse leaves a successful probe's server
#     up; the guard after Phase 1 then read baseline-free minus
#     resident-free as "drift" — measured row 3, fresh boot, ledger 3/60:
#     baseline 21384 of the 24576 MiB carve, drift 20933 MiB, halt,
#     restart armed, resume, same halt (the loop).  Night bench same
#     shape: 22843 MiB.  That number is the model's own footprint in the
#     carve, not dxgkrnl VA leak.  Drift now compares the boot baseline
#     with the last QUIESCENT free reading (preflight census, and after
#     every cleanup_gpu clear); a live sample taken while our own server
#     is resident is unattributable and never halts, and a geometry
#     re-seed never seeds from a resident footprint.  Genuine drift
#     still halts at the next clear/preflight, where it is defined.
#   v282 (2026-12-23): _HOST_FREE_MB was set only in the else branch, so on a box
#     whose host profile exports TAC_HOST_RAM_AVAIL_BYTES (the ASUS) the unified-pool
#     budget line hit `set -u` and aborted every run — measured e2e at 17:59 GMT:
#     autotune-model.sh:2582: _HOST_FREE_MB: unbound variable.  MemFree is now read
#     whichever source named MemAvailable.
#   v281 (2026-12-23): a sustained SW-thermal certification is
#     meas_state=thermal-limited, not certified-unclamped and not VOID
#     solely for being thermal.  v238's ruling stands in substance —
#     the figure is saved with its share attached instead of refused —
#     but the registry state now says what the figure is: measured
#     under a sustained thermal clamp, not comparable to an unclamped
#     certification.  The 60% clock floor is unchanged; a standby/
#     unexplained floor still VOIDs, and a prior certified row is kept
#     over a thermal-limited re-measure exactly as over indicative.
#   v280 (2026-12-23): __autotune_live_forget stops the recorded server, not just
#     its record.  Mismatch/mainline callers forget then cleanup_gpu, whose
#     hermetic arm skips the CUDA kill and waits on the port our own live
#     server still holds (20s x retries, e2e timeout, orphan fake server).
#   v279 (2026-12-23): ctx-by-kv derivation corrected in comment/test: 1840/59.36*1024
#     = 31,741, floored to 512 quantum = 31,232, not 30,720.
#   v278 (2026-12-23): MemFree beside MemAvailable in the unified-
#     memory host-budget line (mem guard telemetry,
#     docs/rtx-spark-memory.md): on this box MemAvailable is mostly
#     page cache, and the gap is the cache-reclaim exposure a
#     certification figure must be argued against.
#   v277 (2026-12-23): SparkHelper observer capture for the row
#     (bin/_tac-spark-observer.sh): started beside the AlwaysOn-LLM hold,
#     stopped in __autotune_exit_trap before the result file is written,
#     CSV filed beside the result file (or LLM_STATE_DIR) and named in
#     it as spark_observer_csv=.  Gated asus-n1n-rtx-spark + spark.exe
#     present, silent elsewhere, fail-open; nested under a bench capture
#     it rides the parent's monitor.  Observer only: no profiles, no
#     helper, no power writes.
#   v275 (2026-12-23): reuse the live server across same-parameter probes.
#     Measured 2026-12-23 row 2 (67.1G, ctx 246,784): 11 launches, most of
#     2h45 was 9-14 min reloads — every phase stopped the server and the
#     next phase relaunched IDENTICAL parameters (certification, TTFT,
#     recheck).  bench_once/bench_once_multi/ttft_probe now record the
#     live server (pid + full launch signature) and reuse it when the
#     signature matches exactly and health answers: no cleanup_gpu, no
#     reload, no CUDA cycle charged for a launch that did not happen.
#     Any parameter difference, a dead/unhealthy server, a failed probe,
#     or LLM_AUTOTUNE_REUSE_SERVER=0 forces the old stop+spawn path.
#     Certification meaning is unchanged: filled-cache payload, spread and
#     clamp checks run exactly as before, on a server at the same filled
#     depth; the exit trap stops the live server BEFORE restoring lanes.
#     SIGINT/SIGTERM now exit through that trap (130/143) instead of
#     killing the shell wherever it stood.  Falsifiers in
#     tests/unit/116-stop-and-fix.bats.
#   v274 (2026-12-23): merged P1 locking + P2 guards. _bump_cuda_cycle delegates to the shared
#     _tac_cuda_cycle_bump (bin/_tac-lib-gpu.sh): flock + tmp-rename, so a
#     bench launch charging the same ledger (11e v241) cannot lose or tear
#     a count against an autotune spawn.  CUDA_CYCLE_FILE is now actually
#     exported with the resolved path (the old `export CUDA_CYCLE_FILE`
#     exported an unset name when the env seam was absent, so children
#     re-derived the path themselves).
#     P2 fail-closed certification + power hold.  An unreadable
#     SM clock (p1 or p2 window) and an unmeasured sample spread now stamp the
#     row INDICATIVE with the term named, instead of skipping the term and
#     certifying on the remaining evidence.  Contention is sampled again after
#     p2 (load + CI workers; PSI stays the run-start foreign-only reading) and
#     the worse verdict decides.  The engine also takes its own AlwaysOn-LLM
#     power-scheme hold at entry: via heavy-job that is a second refcount
#     holder beside the wrapper (released in the exit trap, wrapper restores
#     last), and an inherited HEAVY_JOB_HELD=measure with no live ancestor
#     hold no longer runs unprotected.
#   v272 (2026-12-23): the ctx clamp's unit and its budget now agree with the figures it
#     quotes.  `sizing.ctx_that_kv_affords` divided by 1000 while `__kv_mb_per_1k` prices MiB
#     per 1024 tokens and this clip message multiplied by /1024 — so row 17 (Dell) printed
#     "needs 1221 MiB at the old ceiling against a 1253 MiB budget" (1221 fits 1253) while
#     clamping 65,536 -> 64,000, and at 19.08 MiB/1k the 1,224 MiB marginal budget really does
#     afford 65,536 (1221 MiB).  The ceiling was 2.4 % low and the sentence contradicted itself.
#     The message also now names the MARGINAL budget the comparison uses, not the raw one.
#   v271 (2026-12-22): killed depth-confirm advisory names the
#     depth-confirm-resume route from the pending record instead of
#     re-running autotune to re-probe.
#   v270 (2026-12-22): depth-confirm advisory names a signal kill
#     (130/143) distinctly; progress now prints to stderr from the
#     Python probe so a healthy llama-bench wait is not killed as hung.
#   v269 (2026-12-22): mmproj detection uses the serve builder's candidate
#     list (__model_mmproj_candidates, 11e v238), so a projector in a
#     sibling quant directory (Nemotron VL: Q8_0/ beside Q4_0/ weights)
#     is measured with the same projector serve launches.  The local
#     same-directory glob remains only for a standalone run with no
#     console sourced.
#   v268 (2026-12-22): Nightly e2e clean-certification row stamped INDICATIVE
#     (run 50963414016). The hermetic sandbox stubbed smi/server/pgrep but the
#     contention verdict read the REAL /proc/loadavg and /proc/pressure/cpu,
#     so the nightly box's own load demoted a fake-server row. Load/pressure
#     paths are now overridable (TAC_LOADAVG_FILE / TAC_PRESSURE_CPU_FILE,
#     TAC_UPTIME_FILE precedent) and the sandbox pins them quiet. The result
#     file also carries detail=<verdict reason> on an indicative save, so the
#     demotion names its term instead of reading as an unclassified launch.
#   v267 (2026-12-22): host-power line garble was a carriage return, not a
#     second writer. powershell.exe emits CRLF; read strips the LF and kept
#     the CR at the end of LAST=, so the terminal returned to column 0 and
#     "; lowest draw 0.5W" overwrote the line's head, leaving "iting Modern
#     Standby..." visible (ASUS 2026-12-22; Dell "; unreadable; lowest draw
#     4.14Wict:"). Strip the trailing CR from every evidence line read.
#   v266 (2026-12-21): restore executable bit stripped by snapshot push.
#   v265 (2026-12-21): P1 clock snapshot survives P2's bench. bench_once_multi
#     deleted /tmp/at-clock-raw-p1-$$ at every launch, so P1 was judged on a
#     missing file: clamp evidence unreadable, low-clock no-clamp rows VOIDed
#     as floor (CI e2e low-clock case). Capture now clears any stale snapshot
#     before copying, so freshness does not depend on the bench deleting it.
#   v264 (2026-12-21): restore executable bit stripped by snapshot push.
#   v263 (2026-12-21): recorded-collapse guard is like-for-like across
#     spec-decode. A recorded spec figure (Glimmer 33.68 draft-dflash2/5)
#     no longer collapse-halts the pre-spec baseline (16.27, matching the
#     previous no-spec 16.50) before the sweep can run; the recorded
#     verdict is deferred and re-judged after the sweep only against a
#     spec winner. No spec winner -> certified-outranks keeps the row.
#   v262 (2026-12-21): Dell row-10 clock defects A-C. P1 raw samples are
#     snapshotted at capture so P1 is judged on P1 evidence (P2's bench
#     overwrote the shared raw file first); evidence lines name their
#     window (P1/P2); trend gets floor's lift/re-measure path; the
#     no-clamp reassurance prints only when the verdict is ok.
#   v261 (2026-12-21): restore executable bit stripped by snapshot push.
#   v260 (2026-12-20): merged parallel branches; both entries below.
#   v259 (2026-12-20): __autotune_clock_signal returns kind+value in
#     _CLOCK_SIGNAL_KIND/_CLOCK_SIGNAL_VALUE and the judge calls it
#     directly; capturing it with $( ) discarded the kind in the
#     subshell, so the log named the "memory bus" default even when
#     the draw arm had judged the window.
#   v259 (2026-12-20): probabilistic draft sampling arm.  After a greedy
#     model-based draft winner, and only when the measuring binary
#     advertises --spec-draft-sampling in --help (Wayne's ASUS build
#     does; an unverified build is never handed the flag), probabilistic
#     is tried at n_max 5 and 7, must beat the greedy winner in a
#     three-arm same-window recheck (probabilistic / greedy / no-spec,
#     median-of-3), and the mode is saved in col 53.  Greedy fallback
#     keeps the greedy winner when probabilistic fails that recheck.
#   v257 (2026-12-20): spec sweep list-selection and winner draft-path
#     recording match draft-dflash* (not only draft-dflash): a prefix
#     drafter sweeping as draft-dflash2 used the generic n_max list and
#     recorded no draft path, so the same-window recheck relaunched
#     without the draft and rejected a 32.88 tps winner at baseline.
#   v255 (2026-12-20): drafter discovery tries the prefix convention
#     dflash-<stem>*.gguf beside the weights (Glimmer) as well as the
#     -LiLiCorr suffix and the env override; a prefix drafter sweeps as
#     draft-dflash2, the winner path is stored relative to the model store
#     (basename lost the nested directory), and the n_max sweep includes 15.
#   v253 (2026-12-19): depth-confirm advisory also runs after the
#     full-path save, not only on early-keep. Extracted to
#     _autotune_depth_confirm_advisory; model 1/2 hardware runs
#     2026-12-19 saved/kept via full path and never reached the
#     early-keep-only call, contradicting v247 "after the save".
#   v251 (2026-12-19): KV geometry line reports a derived head_dim as
#     derived (field 8 of __gguf_metadata), and the fallback warning names
#     only the geometry actually missing instead of always blaming both
#     KV heads and head dim (Dell model 10: kv_heads=2 was known).
#   v249 (2026-12-19): an INCOMPLETE split GGUF is refused before launch as
#     incomplete_download (AUTOTUNE-SHARD-001; PR #3 updated onto current main, suite
#     renumbered 91 -> 112).  A row names one file of a -NNNNN-of-NNNNN set and llama.cpp
#     opens every shard, so a set missing a member could not load at ANY ctx; the run
#     walked the whole ladder, retried with --flash-attn off (a hypothesis that cannot
#     help an absent file), printed "unsupported model" and left the reader concluding
#     the QUANT was broken on this card.  Measured 2026-11-02: three of eight rows were
#     shard 1 of N with the rest absent.  Pieces, all keyed off the CLASSIFIER:
#       * __autotune_split_refusal (pure, in 11b v67) refuses above the CUDA cleanup and
#         the lane stand-down, so a refusal stops no serving lane and spends no cycle;
#       * _preflight_refuse writes the result file EAGERLY, because that gate runs before
#         the EXIT trap is installed and an absent result reads as "no cause recorded";
#       * the classifier (now tools/autotune/failures.py, which __autotune_classify_failure
#         and __autotune_failure_label delegate to) gains an incomplete_download arm
#         ordered BEFORE the load regex, whose "no such file" would otherwise claim it,
#         plus its label; _startup_fail_type names the same class so the FA-retry arm in
#         11b is reachable when a shard vanishes between the gate and the launch; and
#         _gguf_unrunnable carries the class to both ctx walks so a missing shard never
#         descends;
#       * the failure report and the per-line label say DOWNLOAD fault, never "unsupported
#         model", and the row is left unchanged (not model-attributable, so
#         bin/llm-archive-unusable.sh never archives it).
#     tests/unit/112 pins all of it (16 cases) and 08's ctx-walk assertion follows the
#     predicate.
#   v248 (2026-12-19): executable-bit restore after snapshot merge.
#   v247 (2026-12-19): surrogate/scoring/telemetry wired into the sweep.
#     Phase 2 probes up to LLM_AUTOTUNE_SURROGATE_PROBES (default 2,
#     0 disables) GP/EI-suggested combos after the anchors, fail-soft
#     to the greedy beam; quick probes are provisional evidence for
#     the surrogate, never certified rows. After the save, the top
#     measured combos are depth-confirmed at 0/8192 with sampled clock
#     telemetry and multi-objective scoring, written to
#     $LLM_STATE_DIR/autotune-depth-confirm.json as an advisory record
#     (LLM_AUTOTUNE_DEPTH_CONFIRM=0 disables): provisional/clamped/
#     disagreement is printed, never averaged, and the saved row's
#     meas_state is neither upgraded nor demoted by it.
#   v244 (2026-12-19): heavy-job entry is class-aware — pass through only
#     inside a measure session (legacy HEAVY_JOB_HELD=1 reads as measure);
#     inside batch/serve it re-execs through `heavy-job --class measure`,
#     which takes the missing lock or refuses measure-inside-serve (exit 4).
#   v243 (2026-12-16): v242's entry, recorded.  The header went to 242 by sed without its
#     changelog text, and the version gate refuses a modified file whose version does not move —
#     correctly, because 242 shipped with no account of why.  This entry is that account: the
#     row-10 measurement (samples 6.55 6.06 66.42 62.83 19.27, 89.58% spread, while beam probes
#     at one window scattered 19.70 to 118.05 tps), the old `load > cores` rule it defeated at
#     7.53 of 12, the two anchors the new `load_frac_max_pct` bound sits between (2.28 clean,
#     7.53 ten-fold messy), and the knob that disables it.
#   v242 (2026-12-16): a load that is most of the machine no longer certifies a figure.
#     Measured 22:35-22:48, row 10 (Qwen2.5 1.5B MoE, ctx 47,104): the certification's five
#     samples were 6.55 6.06 66.42 62.83 19.27 — two populations ten-fold apart, 89.58% spread.
#     The measurement-verdict gate passed it because its only load test was `load > cores`, and
#     7.53 does not exceed 12.  PSI cannot see it either: `some avg10` counts STALL time, and a
#     spinning co-tenant barely stalls.  In that run the co-tenant was this session's own tests.
#     measurement_verdict now also refuses when load exceeds `load_frac_max_pct` (default 50,
#     LLM_AUTOTUNE_LOAD_FRAC_MAX_PCT) percent of the cores — between the two measured anchors,
#     load 2.28 on 12 cores certified at 31.62 tps with 5.83% spread, and 7.53 scattering
#     ten-fold — and above the sweep's own server and samplers.  The absolute test is unchanged;
#     0 disables the fraction test.
#   v241 (2026-12-16): the indicative warning stops asserting "the box was quiet".
#     Measured 22:35-22:48 on row 10 (Qwen2.5 1.5B MoE, ctx 47,104): the certification's five
#     samples were 6.55 6.06 66.42 62.83 19.27 — two populations about ten-fold apart, 89.58%
#     spread — and every other measurement in the run scattered the same way (beam probes at one
#     window: 19.70 31.91 42.95 84.30 110.82 118.05).  That is a co-tenant, not a slow card.
#     The warning read "The box itself was quiet (load 7.53 on 12 cores), so the constraint is
#     the reason named above, not contention" — but 7.53 on 12 cores is 63% of the machine, and
#     NOTHING measured contention: the quiet gate beside it is a FLEET gate (session windows,
#     CI) and never reads CPU load.  It now states the figure and says what it does not rule out.
#     The contamination was this session's own test work on the same box; the refusal was right.
#   v240 (2026-12-16): the THIRD door into the clock verdict honours the recorded thermal share.
#     Measured 15:50: a Phase-6 run recorded "SW Thermal Slowdown held for 62/81 samples (76%)
#     — certified WITH THAT SHARE ATTACHED", then the P2 gate voided it —
#     "VOID: card clamped at 55% of max clock (floor 60%) — a clamp is not measured" — spent
#     300 s waiting for a host lift that was never the cause, and failed exit 1 on 15 cycles.
#     That gate's premise ("the clamp is the HOST's power state (Modern Standby)") is an
#     assumption; a recorded thermal share is the evidence that says otherwise.  v239 patched
#     the P1 form; this is the Phase-6 P2 form.  An UNEXPLAINED floor still refuses as before.
#     The case's guard count is now exact (>= 4) because a loose ">= 2" was satisfied by the
#     guards elsewhere while this door was open.
#   v239 (2026-12-16): the thermal share is honoured at BOTH doors into the clock verdict.
#     Measured 14:49 on the resumed row 4, three lines apart:
#       SW Thermal Slowdown held for 98/100 samples (98%) — certified WITH THAT SHARE ATTACHED
#       VOID: P1 card clamped at 54% of max clock (floor 60%)
#     v238 taught the TREND arms to accept a recorded share; the FLOOR arm — a second door into
#     the same verdict, from the same evidence — still refused it.  __autotune_eval_p1_clock's
#     floor arm now accepts when _THERMAL_EXPLAINS is set: it prints the level and the reason,
#     settles P1's verdict as ok, and skips the 300 s clamp wait.  An UNEXPLAINED floor still
#     voids exactly as before, and the wait survives for that case.
#   v238 (2026-12-16): a row measured on a throttling card CERTIFIES with the share attached,
#     the host-power line is one atomic write, and the log stops repeating itself.
#     Wayne's ruling: "a row measured at a recorded thermal share should certify with that share
#     attached, rather than being refused."  Row 4 read 34.65 tps — 2.9x the certified 12.11 —
#     with the card at 73% thermal and 74 C, and was discarded on that share alone.
#       (i)   The sustained-thermal branch no longer sets `indicative`: it records the percentage
#             and certifies.  The share travels into the measurement record as `thermal_pct`
#             (history.jsonl) and into the summary as "[thermal 73%]", so what the figure was
#             taken under is attached to it rather than implied by a log line.
#       (ii)  The clock-trend refusal consults that share: a 17% slide between half-windows IS
#             the throttling, so refusing the trend after accepting the share would undo the
#             ruling.  An UNEXPLAINED trend still stamps INDICATIVE, and a HOST CLAMP still
#             refuses outright — the box being unable to run is not the card getting hot.
#       (iii) An unparseable share certifies with a reason saying none was attached, rather
#             than implying one was.
#     The host-power line printed its own "host power:" prefix and two callers wrapped it in
#     $() with a second prefix — `host power at this window:   host power: S0 entries …` — and
#     the halves could flush either side of another writer, which is the order-reversed fragment
#     measured at 01:41.  It now emits facts only, as one `printf '%s\n'` (one write), and each
#     caller owns its label.
#     Layout: the warm-up line drops "— the clock is the signal here" (printed on every bench),
#     the spread note drops its fixed explanation, and the clock note is one line instead of two.
#   v237 (2026-12-16): one window states its clamp evidence once.
#     Measured 01:41 on row 4: the clamp question and the clock verdict both judge the same raw
#     window, so the CLI's stderr line printed twice with identical numbers — "clamp evidence:
#     27 of 91 samples below the floor, 27 of 27 carrying a cap bit" back to back.  A repeated
#     line reads as a second measurement, which is the opposite of what evidence is for.
#     `clamp-evidence` is now silent unless asked (--evidence), and the caller asks once per
#     (window, floor).  The state lives at the caller because the helper runs inside $( ), so a
#     variable it sets is discarded with the subshell — measured, not assumed.
#   v236 (2026-12-16): the thermal share is quoted from the window it describes, and the
#     indicative warning stops advising the condition it had.
#     Measured 00:08 on row 4: the row was stamped INDICATIVE on "SW Thermal Slowdown crossed
#     the 50% bound … the sample share was not carried over", while the clamp line three rows
#     later read 73 samples from the same window.  The evidence existed and had not travelled:
#     _P1_THROTTLE_SHARE was snapshotted from /tmp/at-throttle-$$ beside the flag, and that file
#     is rewritten per bench, so an arm can carry a flag whose string was read from a file that
#     no longer held it.  __autotune_throttle_share_text now re-derives the share from the raw
#     window at the point of use, so the sentence reads "held for 42/73 samples (57%) of the
#     measurement" instead of apologising.  An unreadable window still says so plainly.
#     Same run, second sentence: the box was quiet (load 1.64 on 12 cores) and the warning
#     advised "retuning on a quiet box" — the condition it already had.  It now names the
#     reason stamped and says the constraint is not contention.
#     NOT changed, because it is Wayne's call: the 50% thermal bound stamped a row measured at
#     74 °C / 52% of max clock.  That the card was throttling for most of the window is
#     measured (14 of 73 samples below the floor, all carrying a cap bit); whether 50% is the
#     right bound at that temperature is a threshold decision, not a defect.
#   v235 (2026-12-15): the KV pair is exported from the site that DERIVES it, and the descent
#     counts its ladder properly.
#     Two faults in what v233/v234 shipped, both found by the 23:19 run rather than by review.
#     (i)  v233 exported the pair from an 11b local (kv_budget_mb) — a different quantity on a
#          different code path.  The clamp read an empty pair, returned 0, took the "cannot
#          price it" branch and left MAX_CTX at 61,440: the run climbed to 61,440, beamed there
#          and certified 8.63 tps, with no "ctx ceiling:" line anywhere in the log.  The export
#          now sits beside the echo that prints "kv budget N MiB" and the geometry, mirroring
#          BUDGET (pool - model - 200) and _kv_mb, so the clamp uses the two numbers a reader
#          sees.  11b's v63 export is withdrawn in its v64.
#     (ii) v234 counted "offered" candidates by incrementing inside the loop, so the post-loop
#          line could never exceed the windows visited: a walk that broke on its first candidate
#          printed "1 window(s) of 1 offered" for a ladder of ten, which reads as "there was only
#          one window" — precisely the wrong impression, and it hid the very stop v234 was
#          written to explain.  The ladder's size is now priced from the pure generator.
#   v234 (2026-12-15): a below-floor row reports the window it measured, and no walk ends
#     silently.
#     Measured 19:15-19:37, `model autotune 4`: the post-certification descent took the row to
#     ctx 46,080 and measured 9.44 tps, visiting ONE of the ten windows its ladder offered and
#     printing no reason for stopping.  The summary then read "6.06 tps < 10 even at min ctx"
#     — the figure from the FAILED capacity ctx, and a claim that the search reached min ctx
#     (4,096) which that run never established.  So the row reported its worst rung as its
#     verdict and asserted a floor it had not reached.
#     The walk now counts what it was offered, visits and measures; every exit names itself
#     (floor met / flat across ctx / "the ladder ran out") and a post-loop line states where
#     it stopped; the best filled figure it saw becomes BEST_TPS, because the summary below
#     says it is "recording best-effort config (max TPS)".  __autotune_floor_miss_note says
#     "even at min ctx" only when the reported ctx really is MIN_CTX, and otherwise names the
#     smallest window measured.  Phase 4's own below-floor line uses the same helper.
#   v233 (2026-12-15): the ctx ceiling is what the KV cache can HOLD, not what the model
#     supports.
#     Measured 19:15-19:37, `model autotune 4` on intel-xe-cuda.  The preflight printed
#     "kv budget 1840 MiB" and "kv geometry: layers=28 kv_heads=8 head_dim=128 -> 59.36
#     MiB/1k" — and those two numbers were used ONLY to raise the START floor.  The climb
#     took ctx to 61,440 where the q8_0 KV costs 3,562 MiB against that 1,840 MiB budget, so
#     the row could not be held on the card: it CERTIFIED 6.06 tps, descended once to 46,080
#     (2,671 MiB, also over) for 9.44, then recorded a best-effort config.  The one ctx that
#     fits — 30,720 at 1,781 MiB — was never measured filled, and its empty-cache probe read
#     49.41 tps.  The 6-versus-50 gap was never the card, a clamp, or bandwidth: it was a
#     window the KV cache could not hold.
#     MAX_CTX is now clamped by __autotune_ctx_by_kv on the pair 11b already computes and now
#     exports (__LLM_AUTOTUNE_KV_BUDGET_MB / __LLM_AUTOTUNE_KV_MB_PER_1K), and the clamp says
#     what it moved and why.  An unpriced pair yields 0 and the old bounds stand.  This is the
#     measurement-backed form of "derive the ctx ceiling from the card": it uses the KV
#     geometry llama.cpp will actually allocate, not a multiplier on the start ctx.
#   v231 (2026-12-15): the low end reads the WORKING window, not the whole sample file.
#     The awk it replaces took a bare 10th percentile of every sample in the file, and the file
#     spans one bench — idle before the decode launches, the decode, and the ramp-down after the
#     last token.  A percentile over that set is pinned to the row's coldest moment by
#     construction.  Measured 10:16-11:05 across rows 4, 10 and 11: the low end read 35% on ALL
#     THREE while their own certification windows read 87%, 68% and 68%, so the term could not
#     distinguish a healthy window from a clamped one.  clock_verdict's regime arm (v227) and
#     probe_regime both consumed that same 35% as "the window was already at the floor",
#     which is what made a capped dip read as a pinned card (v230 fixed the clamp arm; this
#     fixes the statistic both arms quote).
#     tools/autotune/clocks.py:clock_low_pct drops the samples below the window's own median
#     before taking the percentile — no per-box clock or wattage figure needed — and a window
#     HELD low has its median at the clamped level, so nothing is trimmed and it still reports
#     its true low end.  The index formula is the awk's own (k = int(n/10)+1), so an untrimmed
#     window reads exactly as before.  A mid-window regime change stays the trend term's
#     business: the half-median spread answers "did the level move", this answers "was the
#     working level at the floor".
#   v230 (2026-12-15): a cap is a share of the slow samples, not one sample.
#     Measured 10:40-11:05 on rows 10 and 11 of `model autotune 4 10 11 12 15 16 17`, both of
#     which CERTIFIED healthy figures — 48.02 tps at 68-76% of max clock and 57.66 tps at 68% —
#     and were then VOIDed as "P1 card clamped at 35% of max clock".  The evidence was a single
#     sample at 735 MHz carrying 0x4 (SW Power Cap): a 45 W laptop card obeying its own limit
#     mid-decode.  Three defects:
#       (i)   clamp_evidence answered "clamped" from the FIRST below-floor sample carrying any
#             non-benign bit — the exact single-sample-decides shape v224 removed from the
#             thermal term.  It now takes the share over below-floor samples and requires
#             AUTOTUNE_CLAMP_SHARE_PCT (50, mirroring the thermal bound).  A real Modern
#             Standby clamp holds the clock low across the window, so its share stays near
#             100% and the row is still refused; a cap covering part of the window no longer
#             discards the measurement made in the rest of it.
#       (ii)  the two re-certification arms assigned _P1_THROTTLE_SW but never the share, so a
#             row logged "SW Thermal Slowdown held for an unknown share ... above the 50%
#             bound" — a bound claim no absent figure can support.  __autotune_read_probe_meta
#             now snapshots the share beside the flag, and the no-share branch says only what
#             it knows.
#       (iii) the host-power line carried no prefix, so when it interleaved with a warm-up
#             note the reader got "; unreadable; lowest draw 9.87W" with no subject.
#     Cost of the defect: each false VOID spends the 300 s clamp wait plus two full re-measures,
#     17-18 of a 60-cycle boot — rows 10 and 11 alone took the budget from 18 to 52 and halted
#     the sweep on 2 consecutive failures.
#   v229 (2026-12-15): a certified figure taken at 22% of the clock is refused AS the clock, and
#     the refusal names the baseline that fired.
#     The v228 fixes worked and the 07:57 re-run still could not save row 4 — the row measured
#     13.1-14.7 tps at SM 669-692 MHz for its whole length, both warm-ups expired saying so, and
#     the collapse guard then refused it with "certified 14.37 tps vs 14.73 tps (>=2x drop)".
#     That pair is not a 2x drop: the baseline that fired was the REGISTRY's 42.15, and the
#     detail had preferred the row's own quick peak.  Three defects, all in the evidence chain:
#       (i)   clock_verdict's floor branch needed `clamp` evidence, which this card cannot give
#             (no throttle bit, draw under the pinned threshold), so a steady window at 22% of
#             the clock passed as `ok` and was certified.  A level below the floor is now the
#             finding when the bus cannot report that the workload is bandwidth-bound.
#       (ii)  a baseline-driven collapse was stamped `unattributable` although the certification
#             window's own regime was readable and clamped.  It now reads that window.
#       (iii) the halt detail names the baseline that actually fired (row peak or recorded).
#     The host evidence also stopped answering with Kernel-Power 566 (a session transition) and
#     now reads 507, the S0 exit, truncated to the fact rather than the whole message.
#   v228 (2026-12-15): a ratio is not a cause, and a signal that cannot answer is not evidence.
#     Measured 2026-12-14 22:06 on row 4 (Qwen4-35B-A3B), reproducing Wayne's "still isn't
#     working properly": the row read 36.55 / 37.30 tps, then 18.43, then 13-14 for every later
#     probe, and the save-time guard refused it as "GPU may be degraded (WSL2 dxgkrnl leak)".
#     Nothing was degraded: no dxgkrnl line existed, the die held 42 C, and Windows had entered
#     Modern Standby at 22:09:36 (Kernel-Power 506) while the keeper logged nudge rc=0 every
#     30 s.  Re-measured 2026-12-15 on the idle lane: the same request reads 44.97 tps at
#     2567 MHz (P0) and 18.3-20.6 tps at 663-780 MHz (P8, 3.3 W) — the 13 was the idle clock
#     and the 37 was the boosted outlier.  Four defects, one per letter:
#       (a) record_best reads the finished probe's own clock window and names the cause: a
#           regime change, a clamped window, or a degraded card that held its clock while the
#           tps halved.  Only the last one says "restart WSL".  The save-time guard prints the
#           host's power evidence and the loaded clock state beside the verdict.
#       (b) utilization.memory reads 0 in every sample on this box's unified memory (and
#           clocks.mem is N/A), so a bus-based warm-up expired on every row and a 0 bus reading
#           turned every trend into a demotion.  The warm-up selects its readiness signal from
#           the column as it is read and falls back to the clock floor where the bus cannot
#           report; clock_verdict no longer demotes on an unreadable bus, and a low end below
#           the floor still demotes on its own.  The clock trend term reads power-draw-per-token
#           (tools.autotune power-trend) where the bus is absent.
#       (c) a guard firing now reads as a guard firing: the verdict names its cause in words,
#           prints the host's power evidence and the loaded clock state beside the figures, and
#           the row is refused for the CLOCK (re-run on a boosting card) rather than discarded
#           as a broken GPU.  The row is still refused — a certification taken at 22% of the
#           clock is not a measurement, and saving 13.60 tps would retire a good row's 42.15.
#       (d) every non-ok clock verdict prints the host's Modern Standby count for the last 6 h,
#           its last transition, and the card's lowest draw from this box's clocks.log, so the
#           operator no longer has to read the Windows log after the fact to learn the cause.
#       Two silent-abort hazards went with it: a `(( pct > peak )) && { ...; }` brace list
#           returns the last assignment's status, and a false one under the script's `set -e`
#           scope aborted the warm-up; and a `${class}:` expansion no longer expands the class.
#   v227 (2026-12-14): a clock trend demotes only when it crosses a REGIME.  Measured 03:57 in
#     the model-bench autotune stage: a row cleared the floor at ctx 26,112 with 33.31 tps and
#     was stamped INDICATIVE for "P1 clock trend (drift 14 MHz, 87% of ceiling); SM clock trend
#     15% > 10%" — the half medians were ~1,830 and ~2,100 MHz, BOTH boosted, so the 15% was
#     their ratio rather than a change of state.  `clock_verdict` now takes the window's LOW END
#     (10th percentile of sampled SM percentages, `__autotune_clock_low_pct`, from the same
#     in-load rows as the bus trend) and keeps the strict refuse unless that low end is readable
#     and at or above the clock floor: a steady bus plus a boosted window is this workload's own
#     DVFS; a dip below the floor is still a demotion.  The helper's own `2>/dev/null` is gone —
#     an unreadable file now returns empty at the guard above it.
#   v226 (2026-12-13): a SUSTAINED SW-thermal cap is seen again.  v224 changed the sampler's
#     throttle file from a boolean to "throttled|total|pct", but the probe writer still compared
#     it to "1" — so the probe record said "not throttled" for a row with 0x20 in 100% of its
#     samples, and __autotune_read_probe_meta (which the certification capture trusts) read the
#     flag from that record.  Measured by
#     tests/test_autotune_phase4_6_e2e.py::test_e2e_thermal_throttle_0x20_kept_certified_preserves_prior_row:
#     the capped row certified and overwrote a clean certified row, where the case requires
#     meas_state=indicative + registry_state=kept_certified.  The writer now applies the same
#     LLM_AUTOTUNE_THERMAL_FRACTION_PCT bound as the two readers, so a blip is still recorded
#     and a cap still demotes.
#   v225 (2026-12-13): the spread note goes to stderr.  This function's stdout is CAPTURED by its
#     caller, so `echo "  note: sample spread …"` did not print a note — it became part of the
#     value: row 2 of the 20:46 sweep logged `winner: ctx=27,648 batch=1,024/512 note: sample
#     spread 22.05% …` and then `ValueError: could not convert string to float: '  note: sample
#     spread 22.05%…'`.  The spread variable held the sentence, so _p1_certifies_without_p2 could
#     never see a number and every row fell through to "second position failed".  `warn` writes to
#     stderr; the case pins that it is not an echo.
#   v224 (2026-12-13): the thermal verdict is a SHARE, not a single sample.  The SW-thermal bit
#     was tested with "seen in ANY sample" over the ~130 samples a bench takes, so one flicker
#     stamped a row INDICATIVE — measured 21:19 on a row that had cleared the floor at ctx 27,648
#     (trimmed spread 2.59%) while the card read 63 C and `sw_thermal_slowdown: Not Active`
#     minutes later.  `clock-throttle-share` now reports throttled|total|pct and the row demotes
#     only when the flagged share reaches LLM_AUTOTUNE_THERMAL_FRACTION_PCT (default 50), printing
#     the share either way.  A sustained cap still demotes; a blip is recorded, not a verdict.
#   v223 (2026-12-13): the metrics reset names itself.  bench_ctx writes a transient class file
#     before every probe, and it wrote an EMPTY line — so a caller reading the class before a
#     probe had written one saw "" and printed `unclassified crash (no failure token recorded)`,
#     measured at ctx 38,912 in the 20:46 sweep on a launch that never reached a request.  The
#     reset now writes `probe_not_run`, labelled "probe did not run (the launch never reached a
#     request)" — a different state with a different next step from any crash.
#   v222 (2026-12-13): ONE version marker again.  The rebase replay left a second marker in the
#     header (the v218 one), and tests/unit/11-module-versions.bats refuses a file carrying two.
#     The entries beneath are unchanged; only the duplicate marker line is gone.
#   v220 (2026-12-13): the sample loop and its report move out of bench_once_multi into
#     _bench_collect_samples and _bench_report_samples.  v219's accounting pushed that
#     function past the §18.3 10.4 bound (functions longer than 100 lines); the extraction
#     keeps the diagnostic and the bound, and routes both stderr lines through `warn` so the
#     hand-written `>&2` count (10.7) does not rise either.  No behaviour change: the same
#     five probes, the same median, the same emptiness hazards.
#   v219 (2026-12-13): the p1-alone gate reads P1's clock window, and a probe with no usable
#     sample names its cause.  v217 admitted a row on p1 when p1 was clean, but the clock term
#     it tested was `_clk_verdict`, which __autotune_window_clock_state fills from the SECOND
#     position's samples — the measurement the gate exists to stand in for.  p2 produced no
#     figure in every row of every sweep on 2026-12-13 (after the card wound down, SM
#     390/2100 MHz at the read against 1845 for p1), so its window trended, the gate refused,
#     and not one row certified: each was "kept certified" against a figure from an older run.
#     `_P1_CLK_VERDICT` is now taken from __autotune_eval_p1_clock, which judges p1's own
#     in-window samples, and an unmeasured p1 window fails closed rather than falling back to
#     p2's.  Separately, bench_once_multi reported "no usable sample" as an absent figure: the
#     failure class was computed inside a command substitution, so `_BENCH_FAIL_TYPE` never
#     reached the caller and five sweeps logged `unclassified crash (no failure token
#     recorded)` with no token anywhere.  The token is now read back from the metrics file the
#     probe writes, per attempt, and both the empty case and a partial sample set are reported
#     with counts — so the next failure names itself instead of costing a boot.  The sample
#     loop moved into _bench_collect_samples so §18.3 10.4 still holds.
#   v218 (2026-12-13): a transport failure is NAMED, and an absent metrics file is a plumbing
#   v219 (2026-12-13): every certification now PERSISTS its five samples and the second
#     position's fate (docs/autotune-explained.md weaknesses #3 and #7).  The registry keeps
#     one figure and a spread percentage; the raw samples, the clock verdict and whether p2
#     produced a figure at all existed only in the sweep log, and the samples only on the
#     paths that chose to print them.  `tools.autotune history-append` appends one typed
#     record to ${LLM_STATE_DIR}/autotune-history.jsonl, so a noise floor can be computed
#     from data we own and "p2 agreed" can no longer be confused with "p2 never measured".
#     A sidecar, deliberately: no registry column changes, so the 51-field row and its
#     fixtures do not move.  The write is non-fatal but LOUD — a missing record says so.
#   v218 (2026-12-13): three repairs, each reproduced against CI run 49132591299.
#     * ONE version line.  v216 and v217 each PREPENDED a "# Module Version:" marker above the
#       previous one, so the header carried three and tests/unit/11-module-versions.bats refused
#       the file on the runner ("carries 3 … expected at most 1").  The two extra markers are
#       gone; their entries remain as changelog lines.
#     * INTERPRETER.  Seventeen call sites read "${TAC_PYTHON:-${_r}/.venv/bin/python3}", so on
#       the runner — whose checkout carries no .venv — every tools.autotune entrypoint printed
#       "No such file or directory" and twelve cases in
#       tests/unit/68-autotune-fail-class-token.bats went red there while green here.  A
#       configured/venv PATH that does not exist now falls back to PATH python3 (a NAME is left
#       alone for the shell to resolve).  Deliberately NOT a shared resolver function: the
#       suites extract these functions one by one and carry no loader, so each must stay
#       self-contained.
#     * NGRAM GATE.  v216 skipped the sweep when the workload PROMPT carried no repeated 4-word
#       span, but the sweep benches the FILLED payload (bench_ctx mode "filled"), which repeats
#       that prompt to fill the context — so the predicate read text that is never served, and
#       in practice no workload swept at all, leaving the in-window recheck unreachable
#       (tests/test_autotune_stall_chain.py produced no winner).  The gate now judges the SERVED
#       text: the source doubled, the minimum repetition every real fill carries.
#   v220 (2026-12-13): a transport failure is NAMED, and an absent metrics file is a plumbing
#     gap rather than a crash.  At ctx 40,960 the server completed the sample
#     (`eval time = 71813.99 ms / 256 tokens`, 3.55 tok/s) and the row printed
#     `unclassified crash (no failure token recorded)`: the probe raised something the old
#     `except LLMClientError` did not catch, died before writing metrics, and exit 1 only ever
#     writes `0|0|oom` — so an ABSENT line is the signature of this class.  The Python side now
#     catches OSError/HTTPException too and classifies the failure as request_timeout,
#     response_truncated or probe_error; _bench_request_once reads the class the probe wrote
#     instead of asserting `oom`, and names an absent file `probe_no_metrics`.  Each label
#     states a different next step, so none may collapse into "crash".
#   v217 (2026-12-13): a CLEAN first position certifies without the second one.  Measured across
#     12 sweeps and 31 completed rows: the second position produced no figure 113 times out of
#     113, each time discarding a row that had already certified cleanly, because it is measured
#     minutes after p1 on a card that has since wound down (SM 390/2100 MHz (18%) at the read
#     against 1035 for p1), so its own halves differ ~51% and the 10% trend term voids it.  A
#     check that fails on EVERY row measures the box's thermal cycle, not the row.
#     _p1_certifies_without_p2 admits a row on p1 alone when p1 is clean — trimmed spread within
#     AUTOTUNE_P2_STRICT_SPREAD_PCT (default 10), in-window clock verdict `ok`, rate at or above
#     the floor.  Everything weaker still requires p2, and the p2 failure is recorded in the
#     verdict reason either way, so the instrument's behaviour stays visible.
#   v216 (2026-12-13): three of the seven weaknesses published in docs/autotune-explained.md.
#     (2) The ngram sweep is gated on the PROMPT TEXT: __prompt_has_repeat decides whether the
#     workload's prompt carries a repeated 4-word span, and only then is ngram swept.  Measured
#     13:50 on the chat prompt — blocks 4 and 8 both returned `accept len 0, rate 0` and were
#     rejected: two launches to learn what the text says outright.  legal/agentic prompts repeat
#     clauses, so the sweep still runs there.  (5) The batch/ubatch grid is a declared PAIR
#     (LLM_AUTOTUNE_BATCHES/UBATCHES), so a box states its own grid without unbalancing the two
#     axes.  (6) Every row now logs `thresholds:` — floor, spread, spec gain, kv quants and clock
#     bounds in force — so a figure is never read against another box's tolerances.
#     NOT done, and named so they are not mistaken for done: conditional second-position
#     verification, a modelled search, and a measured noise floor (the sweep logs carry the
#     per-sample data to compute the last retrospectively).
#   v215 (2026-12-13): classify all 123 remaining swallow sites across scripts/autotune-model.sh
#     with explicit reasons and flatten multiline subshells/continuations cleanly.
#   v214 (2026-12-13): wire --reasoning-budget launch parity (qwen4* -> 96 unless overridden
#     by LLAMA_REASONING_BUDGET) in both _launch_server and _launch_ttft_server via
#     tools.autotune reasoning-flags; migrate _bench_preflight_ready and
#     __autotune_task_quality_check to tools.autotune; make __autotune_write_result atomic;
#     and classify remaining _bench_spawn stderr/kill-0 swallows.
#   v213 (2026-12-13): migrate pure decision math, clock/clamp/bus-trend analysis, failure
#     classification/labels, sizing/beam/spec predicates, and OpenAI HTTP/SSE probes from
#     inline awk/bc/curl/python heredocs into the strict Pydantic v2 package tools/autotune/
#     while keeping all extracted shell entrypoints self-contained for BATS parity.
#   v212 (2026-12-13): readiness and the trend term are judged on the MEMORY BUS, not the SM
#     clock.  Measured 07:0x with the SM at 49%: memory 5501/5501 MHz (100% of max), util.gpu
#     94%, util.mem 62%, 70.5 °C, 28 W, P0, throttle reasons 0x0 — decode of a 2 GB model on
#     this card is bandwidth-bound, so the SM has no reason to boost and a 60% SM floor expires
#     on every row by construction (9 of 13 rows stamped INDICATIVE across four sweeps, each
#     after producing a real figure such as 10.31 tps at ctx 36,864).  The warm-up now waits
#     for the decode to reach `LLM_AUTOTUNE_WARM_MEM_UTIL_PCT` (default 50) of memory-bus
#     utilisation, records the SM peak beside it, and says so when the SM stayed under the old
#     clock floor.  The trend term takes a fourth arg — the same half-median statistic over
#     utilization.memory from the same in-load samples — and demotes only when the BUS moved,
#     because an SM oscillating between 780 and 1035 MHz on a steady bus is this workload's
#     DVFS response, not a changing card.  An empty fourth arg keeps the strict refuse, exactly
#     as the clamp arg does.
#   v211 (2026-12-13): the probe order starts at the HIGHEST batch/ubatch and walks down
#     (Wayne, "yes do that. start at the highest b and ub settings and work down"), and the ctx
#     climb no longer compares a reading against a certified figure taken at different
#     coordinates.  Measured on row 4 (58.0G, certified 42.15 tps at batch 4096/ubatch 1024):
#     Phase 1 probed 1024/256, read 11.92 tps and announced "the larger window already costs
#     throughput" — a difference of batch called a difference of window — and Phase 2's five
#     low-end anchors read 12.77-13.94 tps before 4096/512 reached 36.97.  `__autotune_combos`
#     and `__autotune_anchors` now own both orders as functions (a case can ask them and
#     disagree), the candidate space is built descending, and `__autotune_cert_ctx_comparable`
#     withholds the stop unless the batch/ubatch match — a blank registry value keeps it.
#   v210 (2026-12-13): the expiring warm-up's NOTE is recorded again.  v208 built it with
#     `__AUTOTUNE_WARM_NOTES+="..." \` followed by `" peak ..."`, which bash parses as an
#     assignment PREFIX to the command `peak 656 MHz (21%), util ?% after 0s`: the note was
#     never saved (a prefixed assignment does not persist) and every expired window printed
#     "command not found" to stderr.  Found through the repo's own case, which read `NOTES=`
#     empty on run 49044537553 — 102-autotune-report-fixes.bats case 10, the BATS job's single
#     red on that run.  Three plain appends; the case now asserts the note AND the absence of the
#     stray command, and follows v208's wider wording (peak, util) on its stated criterion.
#   v209 (2026-12-13): the sample-spread verdict trims the single high and single low sample, so
#     it agrees with the median it sits beside.  Measured 00:17 on row 1: `samples: 85.29 89.62
#     84.22 59.08 90.48` — four within 7% and one at 59.08 — read as a 34.70% spread and stamped
#     INDICATIVE a row whose median (85.29) beat its certified 82.76.  A genuine decline moves
#     adjacent samples and survives the trim (85 89 40 42 84 -> 50.59%), which is pinned.
#   v208 (2026-12-12): the warm-up gates on the PEAK clock in its window, not on the reading
#     that follows the last request, and it records GPU utilisation when it expires.  DVFS
#     peaks within a second of a decode and sags while the next request is prepared — one lane
#     read 1335, 1335, 1350 and then 1035, 1072, 637, 465 on the same probe — so testing each
#     reading in turn reports the sag rather than the card.  The floor also moves 65 -> 60:
#     that probe's ceiling here is 1335-1400 of 2100 MHz (64-67%), idle reads 780-907
#     (37-43%), and a row's filled certification reached 1837 (87%), so 65 sat one point above
#     what the instrument can produce and every warm-up expired by construction.  Measured
#     2026-12-12 post-boot: five warm-ups at 780/2100 (37%) on a card that then certified at
#     full boost.  `util` now separates "the decode ran elsewhere" from "the card will not
#     boost", which this log could not previously tell apart.
#   v207 (2026-12-12): the save-time collapse guard compares LIKE WITH LIKE.  Its row-own arm
#     pitted `_ROW_BEST_QUICK_TPS` — an empty-cache probe from `probe_upward`, on a card that
#     had not yet done the row's work — against the filled-cache 5-sample certification, and
#     on a discrete card that ratio is expected, not a collapse: measured 14:23 on row 3,
#     the descent reached `✓ floor met at ctx 4,096 — 10.93 tps` at `SM 1837 MHz (87%)` and
#     the guard discarded it against a 34.46 tps empty-cache probe (3.1x).  `record_best`'s
#     mid-row arm already declines this comparison on a discrete card (the ngl ladder probes
#     partial offload, legitimately slower); the save-time arm now asks the same question
#     through `__autotune_row_quick_collapsed`, so it fires only where both figures are one
#     protocol position (shared-memory hosts).  The registry arm is a previous CERTIFICATION
#     and stays as it was.  A failed p1 warm-up is now printed BESIDE the certification's own
#     clock, because the two disagree by 2x here and apart they read as a contradiction.
#   v206 (2026-12-12): the runner park honours the hermetic UMBRELLA (TAC_TEST_HERMETIC), so a
#     suite can declare "nothing is measured" once rather than per probe.
#   v205 (2026-12-11): a HERMETIC run parks NOTHING.  v204 skipped the gate for
#     TAC_BENCH_HERMETIC but still called _tac_cleanroom_hold_runners, whose process scan
#     reads /proc directly — so on the CI runner it found that runner's own Runner.Listener,
#     saw the job in flight and refused, and the e2e sandbox's row was never saved
#     (row[44] IndexError on the runner, green locally).  A hermetic run measures nothing, so
#     it has nothing to protect: it neither gates nor parks.  Measured in run 48875917505.
#   v204 (2026-12-11): a standalone row PARKS the CI listeners; the gate alone was a
#     point-in-time read.  Measured 19:23: `_tac_ci_gate` saw no Runner.Worker, the BATS job
#     started while row 2 measured, and the row saved `meas_state=indicative` — a detector,
#     not a barrier.  The row now runs `_tac_ci_gate` and then `_tac_cleanroom_hold_runners`
#     before Phase 1, and `_tac_cleanroom_restore` in the EXIT trap starts them again; a
#     caller that already entered the clean-room owns the hold, so this is standalone-only.
#     A job that starts between the two calls is still caught: the hold re-checks each
#     runner and refuses with 7 rather than measuring beside it.
#   v203 (2026-12-11): the VRAM-drift guard is keyed to the CARD GEOMETRY.  Measured after
#     the 17:49 restart: the baseline file written at 18:02 held `32000` MiB free while the
#     card reported a 24576 MiB TOTAL, so `init_free - now_free` read 10504 MiB of "drift"
#     that was a unified-memory CARVE change, and a fresh-boot row was refused twice.  The
#     baseline now stores "FREE TOTAL"; a total different from the recorded one re-seeds the
#     file with a printed note, because drift is only defined within one geometry.  The
#     same-geometry threshold is unchanged, so a genuine wedge is still refused.
#   v202 (2026-12-11): the clamp gate refuses only what the CARD reports.  Measured on
#     XPS15-9520: row 3 (Grounded Phi3.5, ngl=8 of 30 blocks) sat at 780/2100 MHz = 37%,
#     throttle reasons 0x1 (GpuIdle only), 10-16 W of a 45 W limit, with ZERO
#     Kernel-Power 506 Modern Standby entries in 24 h and the keeper's nudge answering
#     rc=0 every 30 s — and the gate VOIDed it as "card clamped", burning the boot's cycle
#     budget (43 -> 60) without certifying a row.  A low clock on a CPU-bound row is DVFS,
#     not a clamp.  `__autotune_clamp_evidence` now decides from the sample row itself: a
#     throttle reason other than GpuIdle (0x1) / DisplayClockSetting (0x100), plus an
#     OPTIONAL median-power arm (AUTOTUNE_CLAMP_POWER_W, default 0 = off) that only a box
#     with a measured wattage sets — the S0ix signature is a per-box fact, and the ASUS GB10
#     has none.  `__autotune_clock_verdict` takes that evidence and only returns `floor` on
#     positive proof; an unknown signal keeps the strict refuse.  `__autotune_judge_clock`
#     prints the note when a sub-floor clock is NOT a clamp, so the change is never silent.
#     Also: `__autotune_clock_state_from_samples` accepted only INTEGER temperatures, so this
#     driver's `59.50` was rejected and every row printed "temp unreadable" / skipped the
#     thermal term; the regex now takes a decimal and truncates it.
#   v201 (2026-12-11): `__autotune_cpu_pressure_pct` actually reads the instrument.  Its
#     `$(</proc/pressure/cpu 2>/dev/null)` substituted EMPTY on every box (the fast path
#     needs the literal `$(<file)`; the redirect makes it a null command, rc 0), so the PSI
#     term always read "no instrument" — a pressure gate that could never fire.  It now
#     takes an optional path (so a case can pass a fixture; /proc is not writable) and reads
#     it with `IFS= read -r`.
#   v200 (2026-12-11): ONE header per file.  The module's history was being kept as
#     extra `# Module Version:` lines, and the loader SUMS every match, so the profile
#     version drifted from the canonical total; tests/unit/11-module-versions.bats
#     refuses it.  Each duplicate header is now its `#   vNN (date):` entry, unchanged.
#   v199 (2026-12-10): persist per-probe metadata atomically to /tmp/at-probe-$$.json via
#     tools.autotune_record (write-probe/read-probe), dispatch registry saves through
#     typed Pydantic v2 __llm_autotune_profile_save_json when loaded (retaining legacy
#     __llm_autotune_profile_save fallback), and guard startup/__llm_kill_cuda/cleanup_gpu
#     host-wide pkill/drop_caches calls when TAC_TEST_TMPDIR is set for hermetic E2E.
#   v198 (2026-12-10): systematic correctness & parity fixes (F1, F8, F9, F11):
#     (1) snapshot P1 loaded clock & SW thermal throttle alongside spread in
#         __autotune_capture_cert_spread, evaluate P1 clock before P2 (wait/re-measure both
#         on clamp or refuse VOID), query loaded clocks_throttle_reasons.active in
#         _bench_clock_sampler, and remove the _P1_WARM_COLD drift-demotion exemption;
#     (2) isolate spec-decode and engram recheck arm spread/clock before the baseline arm
#         overwrites /tmp/at-*-$$, guard engram _eg_off_unmeasured, and pass __CLEAR__ to
#         wipe stale spec_* columns when a re-tuned row drops speculation;
#     (3) re-confirm BEST_TPS when TUNE_THREADS changes, prevent indicative runs from
#         overwriting existing certified rows, report real _meas_state in outcome=, handle
#         --help before heavy-job, and make fmts() C-locale safe.
#   v197 (2026-12-10): a launch that returned a measured generation stamps the dxg `serve`
#     watermark, so a `-12` raised DURING that generation no longer refuses the card (the
#     verdict moves with bin/_tac-bin-lib.sh v53).  Measured 17:12:58 on XPS15-9520: a
#     `dxgkio_make_resident: -12` 0.7 s after the ctx-20480 load stamp, then 28.76 tps from
#     the same launch, then model 2 of 18 refused.  A dxg refusal AFTER the row measured is
#     now staged `guarded` instead of `preflight`, so the bench stops calling a three-context
#     quick scan "refused BEFORE any launch".
#   v196 (2026-12-10): the report's thousands separators are PRINTED, not delegated to a
#     locale.  `printf "%'d"` honours the `'` flag only where a locale defines a thousands
#     separator, and this box has none (LANG=C.UTF-8, no en_US), so fmt and fmtf emitted
#     bare digits and the contract tests/unit/102 asserts — "1,504" — could not be met by
#     the code that claimed it.  Both now go through _tac_group_thousands, an explicit C-
#     locale grouping, so the figure reads the same on either box and under any LC_ALL.
#   v195 (2026-12-10): an EXCLUSIVE baseline gap that no CUDA process owns is reported as
#     post-boot dxgkrnl drift and the row proceeds, instead of being filed as another
#     process's contention.  The verdict itself moves to bin/_tac-bin-lib.sh v51; this is
#     the call site that says what the figure is and what returns the card.  Measured
#     2026-12-10 12:33-12:47: an 18-row bench measured row 1, then refused rows 2-18 for
#     15 minutes over 1431 MiB that nothing held (row 1 spent 27 of 60 CUDA cycles).
#   v194 (2026-12-08): two measurement-reporting defects of the "value read, then
#     silently not used" shape.  (1) The thread probe could only offer counts ABOVE the
#     recorded one, so an overshoot was permanent — row 1 recorded 16 of 20 threads on a
#     box whose profile names 10, and 10 was never launched; candidates now come from
#     __autotune_thread_candidates, which offers the profile base either way.  (2) The
#     engram OFF arm printed a FAILED LAUNCH as "0 tps" beside a real figure, so the
#     verdict read as if it had beaten a measurement ("engram on : 48.91 tps    engram
#     off: 0 tps", 10:41 log); each arm now says UNMEASURABLE and names the failure, and
#     the verdict says it is not a measured preference.
#   v193 (2026-12-08): freeze the harness at entry — see bin/_tac-freeze.sh.  This is the
#     script the 2026-12-08 byte-offset corruption landed in, and `model bench` and
#     direct invocations reach it WITHOUT passing through a frozen parent, so the guard
#     lives here too: every caller, frozen or not, runs the snapshot copy.
#   v192 (2026-12-08): the layout preflight passes the model PATH to
#     __gguf_layout_verdict, so a split whose every part sits beside part 1 is accepted as
#     loadable instead of refused as "a shard cannot load alone" (llama.cpp resolves the set
#     by that naming convention).  Measured 2026-12-08: Qwen3-Coder-Next Q4_K_M's four parts
#     were all present and the row was refused; with this and 11b v57 it certified at
#     54.62 tps on 262144 ctx.
#   v191 (2026-12-08): the sampler policy now RESOLVES the row it runs.  _sampler_args
#     passed `${1##*/}` but __llm_registry_field matches the `file` column EXACTLY
#     (11a:225), and every live `file` carries sub-directories, so no row ever matched:
#     each probe launched without --repeat-penalty/--repeat-last-n.  [CORRECTED by v194:
#     this entry first read "while the serve path applied them" — it did not.  11e keyed
#     its own lookup on a basename too, so BOTH paths launched without the row's sampler
#     and the row's "sampler=1.1/256" described no argv at all.]  The runner reported
#     "columns 39/40 blank" instead of a miss.
#     Measured in autotune-20261208-101553: :66 "none configured — defaults apply",
#     :145 "sampler=1.1/256".  _sampler_registry_key strips LLAMA_MODEL_DIR and leaves
#     any other path untouched; _log_sampler_policy_once now names a MISS as a miss.
#     Consequence to note when reading old rows: a tps certified before this version
#     was measured under llama.cpp's defaults, not the sampler the row serves with.
#     The ngram note also loses its "on 4 GB" clause — a Dell literal in a message every
#     box prints, wrong on this box's 24 GiB carve.
#   v190 (2026-12-08): the engram OFF arm is priced against the pool that actually binds.
#     On shared-memory hosts weights and KV draw the SAME guest pool — the footprint's
#     "device" part and the host-offloaded part are the same MemAvailable — so the arm
#     must price the WHOLE model plus KV against a FRESH /proc/meminfo reading less the
#     keep reserve.  EFFECTIVE_POOL_MB was sampled at script start, before the probes'
#     own footprint existed, and its discrete-GPU shape misprices a borderline row on
#     unified memory: too high launches the structural OOM v186 exists to prevent,
#     too low skips a winner.  Discrete cards keep EFFECTIVE_POOL_MB — there the
#     device part really is VRAM-bound.
#   v189 (2026-12-08): the clamp-lift re-measure now RECOMPUTES the drift term it was moved
#     below the clock gate to judge.  v188 reassigned _meas_pos2 but left _meas_drift_pct
#     holding the clamped first measurement's drift (computed at the original p2 site), so
#     the reordered verdict still scored the discarded figure — a lifted healthy p2 kept
#     the phantom 59% drift, and a bad re-measure passed on a stale-good one.  The lift
#     block clears and recomputes drift from the new p2, mirroring the original site's
#     `[[ -n ]]` guard so a failed re-measure leaves drift empty rather than stale.
#   v186 (2026-12-08): the engram OFF arm is PRICED before it is launched.
#     __autotune_engram_off_footprint computes what `off` must hold on the device
#     (model minus what ngl leaves on the host, via __autotune_host_weight_bytes, plus
#     the KV at BEST_CTX in the certified dtype) and __autotune_engram_off_fits compares
#     it with EFFECTIVE_POOL_MB; LLM_AUTOTUNE_ENGRAM_FIT_MARGIN_MB (512) is the band.
#     An arm that cannot fit is skipped with the arithmetic named and the column left
#     untouched, instead of being launched to prove it.  Measured in the autotune-1 run
#     of 2026-12-08 (Qwen4-35B-A3B, 59405 MiB, ctx 1048576, f16/f16): the off arm spent
#     ~2 min loading and died in common_init_from_params with `CUDA error`
#     (at-fail: classification=resource_exhausted).  CORRECTED 2026-12-08: this header
#     first blamed that OOM for the damped probes that followed, and the host's own log
#     refutes it — Windows entered Modern Standby at 10:36, three minutes AFTER the
#     10:33 OOM, and the 27%-of-max clock that stamped the row INDICATIVE is that clamp
#     (see v187).  The arm's OOM is still worth not spending: it costs a load and it
#     leaves a CUDA error behind, but it was not the cause of the bad measurement.
#     __autotune_kv_bytes_per_element (q8_0 1.06, f16 2.0, q4_0 0.56) feeds the estimate
#     with the LARGER of the two dtypes, because an arm that only just misses still dies.
#   v188 (2026-12-08): the clamp gate WAITS and re-measures instead of only refusing, and the
#     verdict order is inverted to make that sound.  v187 refused a clamped row outright; Wayne
#     asked for parity with `model bench`, which waits a bounded 900 s for the host to lift the
#     clamp and retries the row.  AUTOTUNE_CLAMP_WAIT_SECONDS (300, bench's retry step; 0 =
#     refuse immediately) gates the wait, and it is skipped when the CUDA cycle budget cannot pay
#     for the extra launch.  On a lift the second position is re-measured and the drift term
#     judges THAT figure — which is why the position verdict moved below the clock gate: judged
#     earlier it described the measurement the wait had just discarded, the same defect that made
#     a clamped p2 read as model instability.  __autotune_window_clock_state is extracted so the
#     retry re-reads the same loaded-window source rather than a hand-copied parse.
#   v187 (2026-12-08): a CLAMPED card refuses the row instead of stamping it indicative.
#     The clock-floor arm used to save the damped figure with meas_state=indicative; the
#     autotune-1 run of 2026-12-08 wrote 20.54 tps at 27% of max clock beside the real
#     50.32 that way.  Wayne ruled on 2026-12-02 that a bench is either not run while
#     clamped or the clamp is lifted, and 11e's `model bench` already implements it as
#     VOID (__bench_clock_note); this is that ruling in the autotune path.  The refusal
#     names `card_clamped`, files stage=clock, and points at the lift.  Root cause of the
#     2026-12-08 clamp, from the host: Kernel-Power 506 "entering Modern Standby, Reason:
#     Idle Timeout" once per minute from 10:36, woken only by a mouse move at 10:41:53 —
#     with STANDBYIDLE at 300 s on AC (0x12c) and 180 s on DC (0xb4), and this box
#     offering S0 Low Power Idle only.  The guest cannot lift it; bin/standby-keeper.sh is
#     the mechanism, and it had never run (timer linked, not enabled; C:\models\nudge.ps1
#     absent).  The bounded wait-and-retry that `model bench` runs inside 900 s is still
#     owed here: it needs this block's verdict order inverted to re-measure the position.
#   v185 (2026-12-07): engram offload becomes a swept, recorded dimension.  New
#     registry column engram (51, 01-constants v67): the sweep compares the
#     certified on-argv (-ot per_layer_token_embd=CPU + --lazy-mode, mmap kept)
#     against the pre-offload argv (--load-mode none, no engram flags — what
#     serve produces for engram=off) at the winning spec/thread configuration,
#     and writes the verdict through profile_save slot 38.  BENCH_ENGRAM=off in
#     both probe launchers suppresses __llm_engram_flags; an off verdict also
#     pins EFFECTIVE_MMAP=off so every later probe (threads, TTFT, quality,
#     drift) launches the certified argv.  AUTOTUNE_ENGRAM_SWEEP=0 skips;
#     LLM_ENGRAM_OFFLOAD=0 already disables detection and skips the sweep.
#   v184 (2026-12-07): engram offload parity (phase 2).  Both probe launchers —
#     _bench_spawn's _launch_server and ttft_probe's _launch_ttft_server — now emit
#     __llm_engram_flags for a GGUF carrying per_layer_token_embd, the same argv the
#     serve builder produces (11e v166/v167), so the certified ctx/tps describe the
#     configuration actually served.  --lazy-mode is suppressed when the probe runs
#     --load-mode none (mmap_mode=off), matching serve's lazy_ok rule; -ot stays.
#     LLM_ENGRAM_OFFLOAD=0 disables everywhere.  HAS_ENGRAM is recorded beside
#     HAS_MTP/HAS_MOE and announced at startup.  No new sweep dimension: the ctx
#     ladder already prices the lazy table's smaller resident footprint, and there
#     is no registry column to certify an "engram off" winner — the flag is
#     auto-applied on detection, so parity IS the certification.
#   v183 (2026-12-04): faster convergence, certified-row early stop, thread floor & UX:
#     (1) Fallback legacy _thr_init lift to LLAMA_CPU_THREADS when LLAMA_CPU_THREADS_BASE is
#         empty (asus-n1n-rtx-spark derives LLAMA_CPU_THREADS=10 in 01-constants.sh).
#     (2) Early exit right after Phase 1/2 when a certified row already outranks this run
#         and no draft head (MTP/dflash) exists, skipping 20-30 min of futile Phases 3-6.
#     (3) Early stop in Phase 5a spec-decode sweep after an acceptance knee (>5% slower than
#         the type's peak TPS AND strictly lower acceptance rate), logging untested blocks.
#     (4) Format spec-decode recheck margin/drift to %.1f% and suppress duplicate bare `done`
#         when invoked under run-autotune-batch.sh (LLM_AUTOTUNE_RESULT_FILE set).
#   v182 (2026-12-04): unify Preflight memory reporting and remove duplicate split-model
#     Preflight banner: move the single Preflight banner ahead of baseline:, show free/total
#     carve beside held MiB, show unified pool / reserve / kv budget in pools:, clarify
#     unified-memory weight vs cpu-only 0 MiB footprint in host budget:, and clarify GPU
#     carve vs unified pool in _bench_log_vram_after_clear.
#   v181 (2026-12-04): harden GPU warm-up, speed up beam/Phase-4 convergence, and order
#     console output chronologically:
#     (1) Move __autotune_warm_card_twice inside bench_once_multi (against the live server,
#         not before _bench_spawn), fail fast after 2 unreachable curls, remove post-curl
#         sleep 2 cooldown, and calibrate default LLM_AUTOTUNE_WARM_FLOOR_PCT to 65 (above
#         the 21-31% Modern Standby clamp and below the 79% p50 loaded clock).
#     (2) Beam search expands only top-1 when top-2 are within 2%, checks cycle headroom,
#         and converges early when a round gains <2%; Phase 4 fast-paths >=2x-floor models
#         directly into 5-sample filled-cache certification and explicitly prints the
#         certified p1 result and quick-vs-filled note.
#     (3) Add sequential Phase 1/2/3/4/5a/5b/5c/6/Summary headers and phase breadcrumb for
#         the live heartbeat, move Summary (time/winner/saved) after Phase 6 drift/clock/
#         quality verification, format prefill with fmtf, fix single-sample TTFT label,
#         suppress duplicate single-note spec sweep record, and fix columns 39/40 label.
#   v180 (2026-12-04): a CERTIFIED row is no longer replaced by a slower re-tune, and the
#     walk stops at the rung that proves it.  Measured on row 5 (73.3 GiB, certified 13.57
#     tps at ctx 40960, batch 4096/4096): this run measured 10.21 at ctx 146432, batch
#     1024/256 — ABOVE the floor, so the all-weights-ceiling stop (gated on
#     tps < MIN_TPS) never fired — then paid a 16-minute load for 219648 that expired, and
#     was heading for a save that would have replaced a certified config with a slower,
#     INDICATIVE one measured at another window AND batch.  The collapse guard sees only a
#     >=2x drop.  __autotune_certified_outranks now supplies the missing term: one rung
#     below the certified figure ends the climb, and a save that would be slower keeps the
#     certified row and names both figures.  EQUAL still saves, and an indicative recorded
#     figure is not a bar at all.
#   v179 (2026-12-04): a failed TTFT probe names its class and its log, and the class it
#     publishes is finally READ.  v178 stopped a no-token stream being saved as 0 ms, but
#     the failure still printed bare `sample 1: failed`: the row-2 crash's only evidence
#     (`CUDA error: unknown error`, prompt progress 0.71) sat inside
#     /tmp/at-ttft-<model>-c<ctx>.log and nothing in the run pointed at it.  _ttft_witness
#     now names the context, the class when this probe wrote one, and that log, at every
#     failure exit (readiness expiry, pre-flight death, pre-flight completion, stream).
#     The class file was written by the expiry arm and read by nothing — the "written and
#     never read" artifact — so the witness is its reader, and ttft_probe truncates it at
#     entry: the name is per-PID, not per-probe, and an earlier rung's class must not be
#     reported as this one's.
#   v178 (2026-12-04): a TTFT stream that ends without a token is a failed probe, not a
#     measurement.  Measured in the row-2 log of 2026-12-04: llama-server aborted with
#     `CUDA error: unknown error` mid-prefill, the framed stream closed cleanly with a
#     0-byte body, and the probe printed `ttft 0 ms (per-step decode 0 ms/token)` — then
#     the row SAVED ttft_ms=0.  Zero is the probe's unmeasured sentinel and 0 ms/step is
#     impossible beside a 36.30 tps row, but the caller accepted it as a sample.
#     ttft_probe now exits 1 and names the stream's end when no content token arrives
#     (the same refusal tools/llm_benchmark.py makes), and TTFT_MS starts EMPTY rather
#     than 0, so an unmeasured probe saves a blank column instead of a false best-case.
#     The census banner also stops claiming "readings are single-tenant" when
#     AUTOTUNE_DRAIN_UNSETTLED says the drain never settled; the same run printed that
#     claim beside "single-tenancy was not proved" at the save.
#   v177 (2026-12-04): the saved-row report and the avg-prompt read follow gguf_ctx (8);
#     tps is 18, tps->autotuned is 19, workload 34, ttft 35, avg prompt 38, meas_state 45.
#   v176 (2026-12-04): the row-5 halt of 2026-12-03 is read as what it was, not as a wedge
#     by default.  Four separate defects each turned a slow 73.3 GiB load into a lost row:
#       * the readiness window is sized from the FILE alone, so a model that loaded in ~730 s
#         at ctx 12288 and ~850 s at ctx 18432 still got 960 s; __autotune_launch_window now
#         sizes the NEXT launch from the ready time this row MEASURED (2x, hard-capped);
#       * a timeout is counted as adapter degradation even at a ctx/KV the row never loaded;
#         __autotune_launch_signature makes the stall chain COMPARABLE-only, so "needs
#         longer" is recorded as the rung's window_timeout instead of halting the batch;
#       * a server healthy on the window's LAST second returned 0 with hw == AT_WINDOW_S and
#         was then read as a timeout: the launch now sets _BENCH_LAUNCH_READY and the caller
#         tests that flag, not the loop counter;
#       * the phase-4 climb paid two more 16-minute loads on a row already at the
#         all-weights ceiling (3.49/3.57 tps vs 3.64 bandwidth/size) — it now stops there.
#     Row 1's false INDICATIVE is the same clock story: a warm-up that expired at 21% was
#     ignored, so p1 became a cold drift anchor and a p2 sample set was saved beside a p1
#     tps.  __autotune_warm_card_twice retries the warm-up once with a doubled bound, an
#     anchor known cold no longer fires the drift term, and the cert's spread/samples are
#     snapshotted so the saved figure and its spread describe the same measurement.
#     The clean-room drain now returns 1 when VRAM is still moving, and AUTOTUNE_DRAIN_
#     UNSETTLED stamps the rows INDICATIVE: single-tenancy was not proved.
#   v175 (2026-12-03): a certification the row has ALREADY taken survives a budget that
#     its own spawn exhausted.  Measured in `model autotune 1 5 13 15 16 17` (log
#     autotune-20261203-181342-rows-1_to_17.log): the campaign started at 53/60 with seven
#     cycles left, row 1's ctx walk + four beam anchors + filled bench took six, and the
#     median-of-5 certification took the seventh — so the guard AFTER that certification
#     read 60 >= 60 and discarded a healthy 28.73 tps row with "nothing was certified this
#     run", and the batch halted having certified nothing.  The guard at that boundary now
#     yields its CYCLE arm (still halting on stalls and dxg kernel errors) and the row SAVES
#     what it measured; every spawn below is headroom-gated, so the tail is skipped:
#     profile 2 / spec-decode / threads already were, and the TTFT probe and the
#     second-position recheck now are — the latter stamps the row INDICATIVE, the same
#     verdict an unmeasurable second position already gets (v85 FAIL CLOSED), so a row
#     measured at one position is not written as certified.  The final certification also
#     gains the pre-spawn guard it was missing, so no phase can spawn past the ceiling.
#     A NON-CHAT workload keeps the old refusal at its task-quality gate: that contract is
#     a launch of its own, and an unverified contract is not a certification.
#   v174 (2026-12-03): the spec-decode sweep now records what it did not test, and a
#     winner must survive a same-window recheck before spec_type is stamped.  The
#     economy stop names the untested blocks instead of leaving "planned: [4 8 16 32]"
#     to read as "swept"; per-type coverage (tested/total, probe, stop reason) and the
#     recheck outcome accumulate in __AUTOTUNE_SPEC_SWEEP_NOTES — the warm-up-notes
#     channel, informational only — so "2 of 4 stopped by rule" no longer reads as
#     "4 of 4, none won" in the run record.  A winning block is re-measured adjacent — arm then
#     no-spec baseline, median-of-3 each — and must beat the baseline by the LARGER of
#     SPEC_MIN_GAIN_PCT and the drift that re-measurement itself exposes; BEST_TPS is
#     stamped from the recheck arm figure, not the sweep's single sample.  Both
#     findings survived v173's review named-not-fixed; this is the fix.
#   v173 (2026-12-03): the review's report fixes.  Each line here was measured in the row-18
#     log and printed something its own number contradicted:
#       * `threads: 20 gave no material gain (0 tps)` printed the probe's sentinel beside a
#         26.97 tps measurement — __autotune_thread_probe now returns "tps|keep";
#       * `card free before start: … used` and `VRAM cleared: 12796 MiB free` (88 MiB LESS
#         than the earlier read) inverted their own direction; `profile-missing` and
#         `ngram blocks:` announced a state they did not state;
#       * `prefill 1300.3889065749224` printed llama.cpp's JSON rate verbatim beside a
#         rounded certified figure — every prefill now goes through fmtf;
#       * `thermal at certification: GPU 0,2421` accepted a 0 °C die as a reading;
#         `ttft … (median)` came from ONE sample; `time:` carried no zone;
#       * the verdict reason never named the warm-up's expiry, and `saved:` never showed
#         meas_state, so the row's certification was only in the log.
#     Findings that SURVIVED review are named, not fixed: the ngram sweep announces four
#     blocks and stops after two (that is its economy rule working), and the spec-decode
#     baseline remains the per-request figure.
#   v172 (2026-12-03): the warm-up probe's clocks read is bounded again, and its verdict is
#     reconciled with the in-window sample (see v173's entry for the reader-facing half).
#   v171 (2026-12-01): each drift position is taken only on a card at the clock floor
#     (__autotune_warm_card, LLM_AUTOTUNE_WARM_FLOOR_PCT 80 of clocks.max.sm, bounded at 60 s).
#     Measured Calme p1 26.30 against p2 44.48 (40.87%) twice, on a box at load 2.04 with CI
#     quiet, so the 25% drift bound was judging a cold first position rather than the model.
#   v170 (2026-11-30): the ceiling comment no longer calls 262,144 the box's max — that
#     figure was a batch-1024 compute-buffer allocation, not a window limit; the ASUS
#     profile now declares 1,048,576 (Wayne: "dont artificially limit LLAMA_MAX_PROBE_CTX").
#   v169 (2026-11-28): the twelve older history entries are `#   vN` lines, not
#     `# Module Version:` markers; one canonical marker (inspection 13.4.3).
#   v166 (2026-11-25): define fmt/fmts above the LLAMA_MAX_PROBE_CTX ceiling banner so
#   bash calls the comma-format helper instead of /usr/bin/fmt.
#   v165 (2026-11-25): three fixes from row 4 live autotune (Inkling-2-Mini, 16.4G):
#   (1) Record boot-monotonic load and witnessed-OOM watermarks (_tac_dxg_record_model_load /
#       _tac_dxg_record_oom_refusal) across _bench_spawn, bench_once*, and ttft_probe instead
#       of halting with exit 3 in _cuda_guard_or_exit after an expected candidate cudaMalloc
#       OOM logs `dxgkio_make_resident: Ioctl failed: -12` (-ENOMEM) to dmesg.
#   (2) Honour per-host LLAMA_MAX_PROBE_CTX (262144 on asus-n1n-rtx-spark, 65536 on
#       intel-xe-cuda) on both START_CTX and MAX_CTX so small models with 1M+ native windows
#       do not allocate 100+ GiB compute buffers above the box's serving ceiling.
#   (3) Wire _bench_ctx_batch_descend + _adopt_batch_win into Phase 1/2 ctx discovery/climb,
#       probe_upward, and Phase 4 filled-cache floor recovery so a compute-buffer OOM retries
#       one smaller batch/ubatch pair at the same ctx before dropping context.
#   v164 (2026-11-24): a file-layout preflight, and a loader_vintage message that does not
#   send the operator in a circle.  Two rows failed on load-time tensor checks that the
#   header decided: Calme-4x7B-MoE (row 1) was a hash-perfect download of a pre-2024
#   per-expert conversion, and Inkling-2-Mini (row 4) declared block_count=48 over
#   physical blocks 0..23.  The estimate path's five fields cannot see either, so a new
#   preflight runs __gguf_layout_census (scripts/11b) — a purpose-built header reader
#   with a 128 MB window — and refuses a SHORT file (declared blocks above the highest
#   physical block) or a split SHARD before the VRAM baseline is spent.  It is a
#   SEPARATE reader, not a mode on __gguf_metadata: that function is every row's hot
#   path, and threading a census through its awk walk broke the program three times
#   before the reader was split out.  The refusal is a DECLARED one and names the
#   numbers, because the loader's own message ("blk.24.attn_q.weight not found") names
#   the first absent layer and reads as a stale llama.cpp.  The census reports -1/-2
#   when it could not measure, and that reads as "no verdict", never as a pass.
#   loader_vintage now separates a LAYOUT mismatch from a TRUNCATED file and says to
#   compare the file's sha256 with the repository's LFS oid BEFORE re-downloading: the
#   old text called a hash-perfect file "incomplete or misnamed", which is exactly the
#   loop row 1 was stuck in (three recorded failures, three identical re-fetches).
#   v163 (2026-11-24): promote BEST_TPS (and matching P2_TPS) when spec-decode wins, and apply
#   winning spec flags across threads probe and _meas_pos2 via _apply_win_spec/_clear_bench_spec.
#   Both helpers are defined above the sweep block: they were first written after it, where bash
#   had not defined them yet when the threads probe called them (shellcheck SC2218).
#   v162 (2026-11-24): refresh stale/unknown quant prefix via __quant_label on save; record and log
#   per-sample TPS values when sample spread exceeds AUTOTUNE_SPREAD_WARN_PCT.
#   v161 (2026-11-23): sample SM clocks/thermals during bench_once_multi load; gate high
#   meas_spread_pct and always populate __AUTOTUNE_VERDICT_REASON; accept float accept_len in
#   spec sweep, compare against BEST_TPS, preserve draft-dflash fields/TTFT/n_max=5; enforce
#   GPU-only rule on shared-memory hosts and fix discrete subshell OOM ladder; separate exit-3
#   reasons, guard NGL/KV loops, fix fa_required message; pass compatible --mmproj; keep
#   gpu_carve=VRAM_TOTAL and persist EFFECTIVE_MMAP/flash_attn; guard pkill block on
#   TAC_TEST_TMPDIR.
#   v160 (2026-11-23): the consecutive-stall chain resets at the start of each ROW.
#   The counter file is boot-scoped, so a row that ended with its chain full left the next
#   row refused before its first launch: measured 2026-11-23, the 120B's three readiness
#   timeouts made Calme-4x7B (13.6G) exit 3 at 8/60 with no load attempted and the ledger
#   unmoved.  "Consecutive" is one row's launch sequence; a degraded adapter still halts
#   the campaign, because the first row that stalls trips this guard and the batch stops.
#   v159 (2026-11-23): a DRAFT ARCH refuses before the heavy-job lock.  An arch in
#   LLM_DRAFT_ARCHS (`dflash`, `eagle3`) is a draft head passed beside its target as
#   --spec-draft-model, so measuring it alone can only fail.  Measured: row 7 is a 1.26 GiB
#   `dflash` draft, and --all-but-done would have swept it.  The derived scopes drop it too
#   (autotune-rows v31); this is the chokepoint that also covers an explicit row number.
#   v158 (2026-11-23): draft-dflash is a DECLARED per-row spec type (Wayne's decision),
#   matched to the row by NAME: "<main basename>-LiLiCorr.gguf" beside the weights, or
#   LLM_AUTOTUNE_DFLASH_DRAFT_MODEL.  Four seams are joined — the capability probe sets
#   HAS_DFLASH/DFLASH_DRAFT_PATH, the sweep's type list offers draft-dflash, the sweep
#   selects it with --spec-draft-ngl 999, and the argv builder emits it.  The type was
#   previously UNREACHABLE: --spec-draft-* was emitted in one branch only (draft-mtp) and
#   the type list named only ngram/draft-mtp.  The dflash branch never emits
#   --spec-draft-device none, because no part of a model may run on the CPU.
#   v157 (2026-11-23): a remedy rung must SURVIVE to count.  The v156 arm tested
#   `_launch_server && ! _startup_load_fail`, so a rung that launched, reported no load
#   failure and then died on `CUDA error: out of memory` inside
#   ggml_backend_cuda_buffer_set_tensor was credited as working — the caller halved ctx and
#   the next rung was never earned (the 120B row, measured tonight).  _arm_rung_held requires
#   the process still to be alive; both arms consult it, and suite 99 pins both.
#   v156 (2026-11-23): the measured row-4 failure, fixed.  A remedy inside the `descend` arm
#   could never be classified by its caller — the arm falls through to
#   `_launch_or_record_failure || return 1`, which ends the spawn before the failure is read,
#   so the release fired, still OOMed, and ctx halved for three tests with the ladder never
#   reached.  Both remedies now relaunch and classify IN PLACE, and the order lives in
#   __autotune_oom_remedy (top-level, so suite 99 can prove it): release, then experts.
#   v155 (2026-11-23): the OOM descent is GPU FIRST.  An explicit -ngl equal to the layer
#   count pins every layer to the card and disables --fit's adjustment, so the first remedy
#   releases the pin to 'auto' and lets llama.cpp keep on the GPU every layer that fits.
#   Only then does an MoE row with no placement take --n-cpu-moe 8/16/32/64/999 — partial
#   first, because --cpu-moe is all-or-nothing.  Wayne's constraint: the row must keep
#   working through the GPU, not slide onto the CPU.
#   v154 (2026-11-23): an OOM on an MoE row with no expert placement now buys --n-cpu-moe
#   (8 -> 16 -> 32 -> 64 -> 999) before the context descends, because a weights allocation
#   is independent of ctx.  Row 4 (73.3 GiB NVFP4) failed cudaMalloc of 72114 MiB while the
#   pool arithmetic called it a fit; --cpu-moe there would have been all-or-nothing, so the
#   ladder starts partial.  Dense rows and rows already carrying --cpu-moe are untouched.
#   v153 (2026-11-23): _startup_fail_type asks for an OOM witness FIRST.  A failed
#   cudaMalloc also matches the load-failure signature, so `load_fail` won and the FA
#   retry ran where a descent belonged; with a quantised V that printed "a quantised V
#   needs flash-attn; not retrying" (FA was on) and killed row 4, which then read
#   "unsupported model".  Evidence: /tmp/at-4-c44032-b1024.log, cudaMalloc of 72114 MiB.
#   v152 (2026-11-22): the clock term gains its LEVEL half, and both thresholds are calibrated
#       from this chassis's own clocks.log (3525 loaded samples: util>=50%, pwr>=15W; 30 s
#       cadence over 18 days).  Steadiness alone passes the Modern Standby clamp, which holds a
#       perfectly steady 663-942 MHz — and this box's idle card really does read 656 of 3003 MHz
#       (state 0,21), so a trend-only term would certify a third of the throughput as comparable.
#       The level is median SM clock as a percentage of median clocks.max.sm, with a 60% floor:
#       loaded rows sit at p50 79% / p95 84% of max, the clamp at 22-31%, and 60% is the elbow
#       (3.1% of loaded samples below it; 65% would demote 17.9%, 70% would demote 30.1%).
#       The 10% drift tolerance is likewise just above the measured p95 of 9.2% at a 3-minute
#       window — looser still at this term's 2.5 s one.  Medians are now TRUE medians (the
#       middle pair averaged for an even count), matching the statistics the bounds came from.
#       Both bounds are inclusive, and `floor` outranks `trend`.
#   v151 (2026-11-22): the clock-plateau term.  A certified tps is only comparable to another
#       row when the card held a steady clock; the position-drift and SW-thermal terms catch a
#       collapse and a FLAGGED throttle, but neither sees a card still ramping — measured
#       2026-11-21 row 8, a mid-sweep 8.10 -> 3.94 dip that recovered by certification was an
#       honest reading of a moving clock, and the 2026-11-04 standby measurement showed a 3.3x
#       swing from clock state alone.  The term compares the MEDIAN SM clock of the window's
#       first and second half, so oscillation under a power limit passes and a monotonic ramp
#       does not; a trending card is stamped INDICATIVE, and an unreadable clocks.sm is
#       skipped rather than demoted (a box with no SM clock cannot be judged by one).
#       A SECOND term from the same window is the LEVEL: steadiness alone passes the Modern
#       Standby clamp, which holds a perfectly steady 663-942 MHz while certifying a third of
#       the throughput.  Both thresholds were calibrated from this chassis's own clocks.log
#       (3525 loaded samples, 18 days): loaded level p50 79% of max, standby 22-31%; half-median
#       drift p50 1.4%, p95 9.2%.
#       Knobs: AUTOTUNE_PLATEAU_SAMPLES (6), AUTOTUNE_PLATEAU_INTERVAL_S (0.5),
#       AUTOTUNE_PLATEAU_TOL_PCT (10), AUTOTUNE_CLOCK_FLOOR_PCT (60).
#   v150 (2026-11-21): two fixes from row 8 live autotune on RTX Spark:
#   (1) Sticky _meas_collapse false-positive guard: a transient mid-sweep dip (e.g. laptop
#       thermal/power throttle during beam search) set _meas_collapse=1 and never re-evaluated
#       it when certification recovered (measured: certified 8.05 tps vs 8.38 tps earlier
#       wrongly exited 3 with "(>=2x drop)"). Now clear _meas_collapse when certified BEST_TPS
#       itself has recovered (neither >=2x below _ROW_BEST_QUICK_TPS nor recorded _tps),
#       printing a transient-dip note instead of discarding a healthy certified reading.
#   (2) Thread baseline honours LLAMA_CPU_THREADS_BASE when a row's stored thread count is
#       below the box profile's base (e.g. legacy rows carrying threads=6 on the 10-P-core
#       asus-n1n-rtx-spark profile now start at threads=10 instead of 6).
#   v149 (2026-11-19): four autotune cycle-budget & waste fixes from row 9 (27.7G dense):
#   (1) Post-certification floor descent no longer re-walks a row Phase 4 already judged too
#       slow (_P4_TOO_SLOW), and carries its own flat-curve early stop (_cert_flat).
#   (2) Beam search stops after anchor probes when anchors are flat (<=5% spread,
#       __autotune_beam_anchors_flat), and skips redundant re-climb when BEST_CTX == MAX_CTX.
#   (3) _cuda_guard_or_exit runs inside multi-launch sweep loops (top-level, never inside $(...))
#       so the cycle budget halts mid-sweep instead of overshooting (62 >= 60).
#   (4) _cuda_budget_has_headroom reserves _POST_CERT_RESERVE cycles so tight budgets skip
#       optional post-cert sweeps (profile 2, spec-decode, threads) and preserve the save.
#   v148 (2026-11-18): box-aware RTX Spark / unified-memory autotune improvements:
#   (1) Unified-memory pool sizing (TAC_HOST_PROFILE_SHARED_MEMORY=1): size BUDGET and
#       BAND_MIN_MB against the effective pool (max of FREE_VRAM and guest MemAvailable minus
#       LLAMA_FIT_KEEP_RESERVE_MB) so an 8 GiB Windows GPU carve does not clamp >8 GB models
#       to START_CTX=4096 / MAX_CTX=8192 while discrete cards keep strict FREE_VRAM bounds.
#   (2) Sidecar MTP draft model (`mtp-*.gguf`) and `n_max=3` support: __autotune_file_capabilities
#       detects sidecar MTP files in addition to in-file `nextn` heads, adds `3` (NVIDIA's
#       RTX Spark recipe default) to MTP_N_MAX_LIST, passes `--spec-draft-model` /
#       `--spec-draft-ngl` on launch, and preserves `WIN_SPEC_DRAFT_MODEL` / `WIN_SPEC_NGL` on save.
#   (3) Smarter thread-count probing on 10x Cortex-X925 + 10x Cortex-A725: probes
#       LLAMA_CPU_THREADS (10 P-cores) and the host ceiling (20 cores), and reuses BEST_TPS as
#       the initial reference to save one redundant CUDA server launch per row.
#   (4) MoE expert offload (`--cpu-moe`) parity with `model use` when an MoE model's weight
#       footprint exceeds EFFECTIVE_POOL_MB (or when LLM_AUTOTUNE_CPU_MOE=1).
#   v147 (2026-11-18): THREADS are measured, not assumed.  Every row here certified at
#   threads=6 of 20 because that is what the registry column said — and the count is a
#   bandwidth multiplier on this box (20-core memcpy ~145 GB/s against ~51 at one).  After
#   the beam settles, one extra launch at the ceiling is compared against the recorded count
#   and a >5% gain is kept; otherwise the recorded count stands (a tie is not evidence).
#   The winner travels to the registry through __llm_autotune_profile_save's new 34th
#   argument, so the measurement is persisted, not printed and dropped.  AUTOTUNE_THREAD_SWEEP=0
#   skips it.
#   FLASH ATTENTION is NOT probed, deliberately: a quantised V cache will not load with
#   flash off (measured 2026-11-11, both paths), and rows certify at k/v q8_0 — the arm is
#   only meaningful once the KV sweep has chosen f16.
#   v146 (2026-11-18): the sweep can now draft with MTP, and says when a file cannot.
#     The speculative sweep only ever tried `ngram-mod`, whose n_min suits repeated text
#     and accepted 0 tokens on chat, so every row was certified with spec off.  MTP
#     (`--spec-type draft-mtp`, which drafts from the model's OWN nextn head) is the
#     method the published Qwen3.8-27B tuning for this memory class uses, and our
#     llama-server supports it — but a conversion can drop those tensors, so the head is
#     probed from the tensor table BEFORE a cycle is spent (gguf_metadata_add.py
#     --has-tensor-prefix nextn).  Measured here: the two richardyoung Q8 files carry NO
#     nextn tensors; the Unsloth UD-Q4_K_M and the Q6 abliterated carry four.  The same
#     probe answers MoE (`_exps.`), which (a) keeps the new ceiling arithmetic off MoE
#     rows, whose bandwidth is their ACTIVE experts, and (b) is the gate a later expert-
#     placement probe will use.
#     Also: the below-floor verdict now names the ceiling the file size implies
#     (MiB x tps against ~273 GB/s), because rows 8/9 spent ~44 minutes each proving that
#     a dense 27 GB file cannot clear 10 tps on this bus — "slow" is the hardware, and the
#     lever is a smaller quant, not another flag.  And on unified memory the beam gains a
#     4096:1024 anchor: the 2048:512 ceiling exists to avoid OOM on a 4 GB card, which is
#     not what this box is.
#   v145 (2026-11-16): the dxgkrnl pre-flight gate is skipped under AUTOTUNE_SELFTEST.
#     The gate reads the REAL dmesg, so a box whose kernel log still carried dxgkrnl
#     errors from an earlier run refused every def-024 case before the classifier was
#     reached (measured 2026-11-16 on the intel-xe-cuda box: 40 stale
#     `dxgkio_reserve_gpu_va: Ioctl failed: -75` lines, four red cases in
#     tests/unit/08-autotune-workload.bats).  A selftest never launches a server, so the
#     gate is not applicable to it; it still runs for every real autotune and keeps its
#     own coverage in tests/test_dxg_health.py.  Same selftest-only posture as the VRAM
#     verdict a hundred lines below.
#   v144 (2026-11-16): the tps-collapse guard can see a FRESH row and now HALTS instead
#     of saving.  It compared the certification only to the registry baseline (`_tps`),
#     which is 0 for a first-time model, so three 27B rows were recorded `autotuned=slow`
#     at ~2 tps while the adapter was collapsing mid-row (measured: 7.84 -> 2.19 tps at
#     the KV-quant sweep, then 2.0 for every later row).  `record_best` now keeps the
#     row's own best quick probe as a baseline, so a >=2x drop between two quick probes
#     is a collapse even with no recorded figure; the guard exits 3 before the profile
#     save, which is the adapter backstop the bench turns into a wsl-restart.sh call.
#   v143 (2026-11-14): OOM is a DIAGNOSIS, so only the `oom` token may print it.  The
#     failure-label mapper ended in a `*) printf 'OOM'` catch-all, so every token it did
#     not recognise - including the EMPTY string an unread /tmp/at-metrics-$$ yields -
#     was printed as OOM.  Measured on autotune-20261107-004316-rows-...Sakura-Nemotron:
#     line 48 says "no OOM evidence and no load-failure signature", line 49 labels the
#     same attempt "OOM".  An unrecognised token now prints itself, so the next
#     unclassified failure is visible instead of absorbed into the one label that
#     carries a cause.  (Jarvis, life/defects/2026-11-14-autotune-oom-verdict-names-an-
#     unseen-witness.md.)
#   v142 (2026-11-14): the KV sweep prints the ELIGIBILITY GATE's own answer for a refused
#     pair instead of a fixed sentence.  The line read "Skipped (requires retrieval
#     validation test)" — a claim of our own that discarded which cause fired, while
#     kv_pair_status already returns the reason (it names KVCACHE-QUANT-VALIDATE-001).
#     Measured 2026-11-14: tests/unit/23-prompt-cache-and-gpu-classify.bats could only
#     assert a literal it no longer printed, so a real refusal reason was both discarded
#     and untestable.
#   v141 (2026-11-12): re-arm the readiness window before the flash-attn-off retry in
#     ttft_probe (the retry inherited an exhausted hw and timed out instantly), and emit
#     the same 60s load heartbeat the bench spawn already prints.
#   v140 (2026-11-12): increase AT_WINDOW_S scaling for >40 GiB models (12s/GiB, cap 1200s);
#     print 60s loading heartbeat during long waits; seed SEEN/COMBO_TPS in beam search to
#     avoid re-testing BEST_COMBO; skip beam search for >=64 GiB models unless overridden.
#   v139 (2026-11-12): scale AT_WINDOW_S for large multi-shard models (>40 GiB) when not
#     explicitly set; emit window_timeout instead of load_fail on readiness expiry so descent
#     reports "readiness timeout" rather than "unsupported model".
#   v138 (2026-11-12): fix multi-part format in adapter_degraded failure label to emit one line.
#   v137 (2026-11-12): classify non-generative / decision models as unsupported_arch and abort
#     preflight immediately; carry window_timeout class on readiness expiry; assign typed
#     adapter_degraded classification to preflight GPU guards instead of unclassified.
#   v136 (2026-11-12): clarify autotune progress lines (human-friendly layer offload
#     and KV cache eligibility notices).
#   v135 (2026-11-12): consolidate and shorten verbose header and inline comments.
#   v134 (2026-11-12): _cuda_guard_or_exit passes explicit detail strings to _preflight_refuse.
#   v133 (2026-11-12): default ALLOW_CONTENDED=${TAC_CONTENDED:-1}; --refuse-contended opts out.
#
# autotune-model.sh — Sweep ctx, batch/ubatch, ngl, kv-quant, and spec-decode for a GGUF.
# Usage: autotune-model.sh <model.gguf> [--workload chat|legal|agentic|mix] [--allow-contended|--refuse-contended]

set -uo pipefail

# warn — one stderr channel for this file's operator messages. §18.3 10.7 counts a
# hand-written `>&2` on echo/printf, so it is defined here, ahead of every early refusal
# (the draft-arch guard below runs before the heavy-job re-exec and cannot reach a helper
# defined 200 lines later).
warn() { printf '%s\n' "$*" >&2; }

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    echo "Usage: $(basename "$0") MODEL_NUM|MODEL_FILE [--workload chat|legal|agentic|mix]"
    echo "       [--allow-contended|--refuse-contended]"
    exit 0
fi

# ── Box-wide heavy-job serialisation (bin/heavy-job) ─────────────────────────
_AUTOTUNE_ORIG_ARGS=("$@")

# The model may be given as a registry row NUMBER or as a model FILE name.  Both are
MODEL_REF="${1:?Usage: autotune-model.sh MODEL_NUM|MODEL_FILE [--workload chat|legal|agentic|mix] [--allow-contended]}"

# AUTOTUNE-001: workload-selectable scoring payload.  The ctx/batch/TPS
WORKLOAD="${LLM_AUTOTUNE_WORKLOAD:-chat}"
# 3c: contended runs persist stamped meas_state=indicative (retuning advised on a
ALLOW_CONTENDED="${TAC_CONTENDED:-1}"
shift  # drop MODEL_NUM
while [[ $# -gt 0 ]]; do
    case "$1" in
        --workload) WORKLOAD="${2:-}"; shift 2 ;;
        --allow-contended) ALLOW_CONTENDED=1; shift ;;
        --refuse-contended) ALLOW_CONTENDED=0; shift ;;
        # 2 = unknown CLI argument
        *) echo "Unknown arg: $1 (usage: autotune-model.sh MODEL_NUM [--workload chat|legal|agentic|mix] [--allow-contended|--refuse-contended])" >&2; exit 2 ;;
    esac
done
case "$WORKLOAD" in
    chat|legal|agentic|mix) ;;
    *) echo "Error: --workload must be one of chat|legal|agentic|mix (got '$WORKLOAD')" >&2; exit 1 ;;
esac

_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Freeze the harness BEFORE the run: bash reads this ~6k-line script lazily for the
# whole sweep, so a peer lane's in-place edit mid-run shifts the byte offsets — the
# measured 2026-12-08 corruption.  Re-execs into a snapshot of the tree; when a frozen
# parent already set TAC_HARNESS_SNAPSHOT this returns immediately.  "$@" is the
# caller's ORIGINAL arg list (_AUTOTUNE_ORIG_ARGS), not the post-shift remainder.
# shellcheck source=../bin/_tac-freeze.sh
source "$_SELF_DIR/../bin/_tac-freeze.sh"
__tac_freeze_reexec "${_AUTOTUNE_ORIG_ARGS[@]}"

cd "$_SELF_DIR/.." || exit 1
# swallow-ok: env.sh failure is handled by the explicit exit 1 and TAC_LOAD_DEGRADED check below
source env.sh 2>/dev/null || { echo "Failed to source env.sh"; exit 1; }
# env.sh's degraded-load report goes to stderr, which the line above discards —
if [[ "${TAC_LOAD_DEGRADED:-0}" == "1" ]]; then
    echo "Error: the console loaded degraded (sub-modules failed to load) — refusing to autotune." >&2
    echo "       Run 'source env.sh' in a shell to see which; nothing was benchmarked."
    exit 1
fi
# These are (re)loaded through the shared helper, which REPORTS a missing or failing
__tac_source_submodules "$PWD/scripts" "autotune-model" 01-constants 11-llm-manager prompt-sets

# Source the tactical console for shared functions (__gguf_metadata, __kv_mb_per_1k,

# Resolve the model reference to a FILE NAME — the row's definitive identity — now that
MODEL=""
MODEL_FILE=""
# Startup-validation messages go to STDERR: they report a refusal to start, which is an
if [[ "$MODEL_REF" =~ ^[0-9]+$ ]]; then
    # swallow-ok: an unmatched row returns empty MODEL_FILE, which the next line refuses with exit 1
    MODEL_FILE="$(__llm_registry_file_for_row "$MODEL_REF" 2>/dev/null || true)"
    [[ -n "$MODEL_FILE" ]] || { echo "Error: registry row $MODEL_REF does not exist" >&2; exit 1; }
else
    MODEL_FILE="$MODEL_REF"
fi

# swallow-ok: an absent registry or unmatched file leaves ENTRY empty, which the next line refuses with exit 1
ENTRY=$(awk -F'|' -v f="$MODEL_FILE" '$3 == f {print; exit}' "$LLM_REGISTRY" 2>/dev/null) || true
# swallow-ok: an absent registry leaves this empty, and an empty state is not "certified"
_row_meas_state=$(awk -F'|' -v f="$MODEL_FILE" '$3 == f {print $45; exit}' "$LLM_REGISTRY" 2>/dev/null) || true
[[ -n "$ENTRY" ]] || {
    echo "Error: '$MODEL_REF' is not a model file in the registry — pass a row number or the .gguf file name" >&2
    exit 1; }

IFS='|' read -r _num name file size _qc _arch gpu_layers _gguf_ctx _ctx _thr _ba _ub _pa _fi _be _mm _fa _tps _autotuned _isdef _vram _prefill _p2ctx _p2b _p2u _p2tps _p2pf _stype _sdmodel _snmax _sngl _sdevice _sacceptlen <<< "$ENTRY"
MODEL="$_num"
[[ -n "$MODEL" ]] || { echo "Error: registry row for '$MODEL_FILE' has no number" >&2; exit 1; }

# Direct-entry Basalt refusal (F9): llama.cpp cannot read a pack; every
# entry point must refuse before burning cycles, not only the dispatcher.
if [[ "${_be:-}" == "basalt" || "$file" == *.basalt ]]
then
    warn "Error: '$file' is a Basalt pack — use: model autotune $_num"
    exit 1
fi
MODEL_PATH="$LLAMA_MODEL_DIR/$file"
[[ -f "$MODEL_PATH" ]] || { echo "Error: File not found: $MODEL_PATH" >&2; exit 1; }

# A DRAFT HEAD is not a standalone model (__model_is_draft_head, 11e): it is passed beside
# its target as --spec-draft-model, so measuring it on its own can only fail.  Refused HERE
# because this is the chokepoint every caller reaches — `model autotune`, an explicit row,
# the derived scopes and the resume loop — and it sits before the heavy-job lock and any GPU
# work, so a named draft costs nothing.  Measured 2026-11-23: row 7 is a `dflash` draft.
_arch_lc="${_arch,,}"
if [[ -n "$_arch_lc" && " ${LLM_DRAFT_ARCHS:-} " == *" $_arch_lc "* ]]
then
    warn "Error: '$file' is a speculative draft head (arch '$_arch'), not a standalone model."
    warn "       It belongs beside its target as --spec-draft-model; autotune the TARGET row"
    warn "       and let its spec-decode sweep compare the draft."
    exit 1
fi

# ── Box-wide heavy-job serialisation (bin/heavy-job) ─────────────────────────
if [[ "${HEAVY_JOB_HELD:-}" != "measure" && "${HEAVY_JOB_HELD:-}" != "1" ]]; then
    exec "$(cd "$_SELF_DIR/.." && pwd)/bin/heavy-job" --class measure \
        "${BASH:-bash}" "$_SELF_DIR/$(basename "${BASH_SOURCE[0]}")" \
        "${_AUTOTUNE_ORIG_ARGS[@]}"
fi

# AlwaysOn-LLM hold, taken by THIS process (v273).  Via heavy-job the wrapper
# already holds a reference; the helper is refcounted by holder pid, so this
# is a second holder, not a second switch, and the wrapper's release remains
# the last-out restore.  The hole it closes is the pass-through above: an
# inherited HEAVY_JOB_HELD=measure whose ancestor never acquired (or is gone)
# used to measure with no hold at all.  Fail-open like bench: a missing
# helper warns and the run proceeds.  The provisional EXIT trap covers exits
# before __autotune_exit_trap is installed; that trap replaces it and
# releases last, after the lanes are restored.
if [[ "${AUTOTUNE_SELFTEST:-0}" != "1" ]]; then
    _power_helper="$_SELF_DIR/../bin/_tac-power-scheme.sh"
    if [[ -r "$_power_helper" ]]; then
        # shellcheck source=../bin/_tac-power-scheme.sh
        source "$_power_helper"
    fi
    if declare -F _tac_power_scheme_acquire >/dev/null; then
        _tac_power_scheme_acquire
        trap '_tac_power_scheme_release' EXIT
    else
        warn "power-scheme helper missing — autotuning without AlwaysOn-LLM"
    fi
    unset _power_helper
    # SparkHelper observer (v277): telemetry beside the row, same
    # fail-open contract as the power hold.  The provisional EXIT trap
    # stops it too; __autotune_exit_trap replaces that trap and stops it
    # before writing the result file.
    _spark_helper="$_SELF_DIR/../bin/_tac-spark-observer.sh"
    if [[ -r "$_spark_helper" ]]; then
        # shellcheck source=../bin/_tac-spark-observer.sh
        source "$_spark_helper"
    fi
    if declare -F _tac_spark_observer_start >/dev/null; then
        _spark_dir="${LLM_STATE_DIR:-$HOME/.llm}"
        if [[ -n "${LLM_AUTOTUNE_RESULT_FILE:-}" ]]; then
            _spark_dir="$(dirname "$LLM_AUTOTUNE_RESULT_FILE")"
        fi
        _tac_spark_observer_start "autotune-row${MODEL:-x}" "$_spark_dir"
        unset _spark_dir
        trap '_tac_spark_observer_stop; _tac_power_scheme_release' EXIT
    fi
    unset _spark_helper
fi

# The ctx this row currently has recorded, captured before anything can mutate it.  The
PREV_CERT_CTX="${_ctx:-0}"

SIZE_INT=${size%G}; SIZE_INT=${SIZE_INT%.*}; SIZE_INT=${SIZE_INT:-1}
[[ "$SIZE_INT" =~ ^[0-9]+$ ]] || SIZE_INT=1

# swallow-ok: a missing nproc falls back to the conservative 6-thread default
CPU_COUNT=$(nproc 2>/dev/null || echo 6)
# SPEC-DEC-002: the thread count is hard-capped at the box's P-core cap (__llm_thread_cap).
# On boxes whose host profile declares LLAMA_CPU_THREADS_BASE (e.g. 10 P-cores on
# asus-n1n-rtx-spark), lift legacy rows whose recorded thread count is below that base so
# sweeps start on the box's native P-core count instead of an inherited 6-thread default.
_thr_init="${_thr:-}"
if [[ "${LLAMA_CPU_THREADS_BASE:-0}" =~ ^[0-9]+$ ]] && (( ${LLAMA_CPU_THREADS_BASE:-0} > 0 )); then
    if [[ ! "$_thr_init" =~ ^[0-9]+$ ]] || (( _thr_init < LLAMA_CPU_THREADS_BASE )); then
        _thr_init="$LLAMA_CPU_THREADS_BASE"
    fi
elif [[ "${LLAMA_CPU_THREADS:-0}" =~ ^[0-9]+$ ]] && (( LLAMA_CPU_THREADS > 0 )); then
    if [[ ! "$_thr_init" =~ ^[0-9]+$ ]] || (( _thr_init < LLAMA_CPU_THREADS )); then
        _thr_init="$LLAMA_CPU_THREADS"
    fi
fi
if [[ "$_thr_init" =~ ^[0-9]+$ ]] && [[ $_thr_init -gt 0 ]] && [[ $_thr_init -le $CPU_COUNT ]]; then
    TUNE_THREADS=$(__llm_thread_cap "$_thr_init")
else
    TUNE_THREADS=$(__llm_thread_cap "$CPU_COUNT")
fi
BENCH_NGL="${gpu_layers:-999}"
[[ ${gpu_layers:-999} -eq 0 ]] && TUNE_THREADS=$(__llm_thread_cap "$CPU_COUNT")

# __autotune_thread_candidates <recorded> <profile base> <ceiling> — the thread counts
# to probe, one per line.  The profile's base is a candidate whether it sits ABOVE or
# BELOW the recorded count: only offering values above the recorded one made an
# overshoot permanent (measured 2026-12-08 — row 1 recorded 16 of 20 threads on a box
# whose profile names 10, the 10 X925 cores, so 10 was never launched and could not
# win).  A count equal to the recorded one is not a candidate: re-measuring what the
# row already says costs a launch and settles nothing.
__autotune_thread_candidates() {
    local recorded="${1:-0}" base="${2:-}" cap="${3:-}"
    if [[ ! "$base" =~ ^[0-9]+$ ]] || [[ ! "$cap" =~ ^[0-9]+$ ]]; then
        return 0
    fi
    if (( base != recorded && base < cap )); then
        printf '%s\n' "$base"
    fi
    if (( cap != recorded )); then
        printf '%s\n' "$cap"
    fi
    return 0
}

# __autotune_thread_probe <cap> — two launches that differ ONLY in the thread count.
#
# Prints the tps at <cap> when it beats the recorded count by more than 5%, and "0"
# otherwise; the caller keeps RECORDED_THREADS on a 0.  A tie is not evidence — the bench
# carries a few percent of error — and the narrower count leaves the box's cores for the
# gateway and the embed lane.
#
# Prints "<measured_tps>|<keep>" — the measurement FIRST, so the caller can name the number
# it is declining.  The old contract printed "0" on no-gain, and the caller's summary then
# read "gave no material gain (0 tps)" beside a line that had just measured 26.97 tps.
#
# It is a FUNCTION, not inline, for two reasons: the 10.4 counter attributes top-level code
# to the definition above it, and a probe that hides a launch failure inside an unquoted
# `$( ... )` is how `${1:-0}` ends up being evaluated by the CALLER's shell (measured on the
# first cut of this probe: "bad substitution").  bench_ctx is defined by the time this runs.
__autotune_thread_probe() {
    local cap="$1" reference="${2:-}" wide gain
    if [[ -z "$reference" || "$reference" == "0" ]]; then
        reference=$(bench_ctx "$BEST_CTX" "$BEST_B" "$BEST_U" 1 "$EFFECTIVE_MMAP" "$WIN_NGL" \
            "filled" "$WIN_KVK" "$WIN_KVV")
    fi
    [[ -n "$reference" ]] || reference=0
    TUNE_THREADS="$cap"
    wide=$(bench_ctx "$BEST_CTX" "$BEST_B" "$BEST_U" 1 "$EFFECTIVE_MMAP" "$WIN_NGL" \
        "filled" "$WIN_KVK" "$WIN_KVV")
    [[ -n "$wide" ]] || wide=0
    gain=$(awk -v w="$wide" -v r="$reference" 'BEGIN{print (w>0 && r>0 && w>r*1.05) ? 1 : 0}')
    warn "  threads ${cap}: ${wide} tps (recorded ${reference}, keep=${gain})"
    printf '%s|%s\n' "$wide" "$gain"
}

# WHERE THIS SKILL'S DEFAULT CAME FROM, captured before any probe replaces TUNE_THREADS.
# The row is read by FILE (field 3), never by the number the caller typed — adding a model
# renumbers the registry, and a number captured here could name another model at save time
# (measured 2026-09-16).
RECORDED_THREADS="$TUNE_THREADS"

echo "[${MODEL}] ${name} (${size}, ${gpu_layers:-0} gpu layers)"
echo "  Bench NGL: ${BENCH_NGL}  — max envelope: 999"
echo ""

MIN_CTX=4096
# Uniform minimum acceptable generation speed. Sourced from env.sh (default 10).
MIN_TPS=${LLM_MIN_TPS:-10}

# ── Autotune v4 knobs (documented in env.sh) ────────────────────────────────
FILL_RATIO=${LLM_AUTOTUNE_FILL_RATIO:-0.75}
FILL_MAX_TOKENS=${LLM_AUTOTUNE_FILL_MAX_TOKENS:-16384}
FILL_MIN_TOKENS=${LLM_AUTOTUNE_FILL_MIN_TOKENS:-2048}
MIN_PREFILL_TPS=${LLM_MIN_PREFILL_TPS:-50}
BEAM_WIDTH=${LLM_AUTOTUNE_BEAM_WIDTH:-2}
BEAM_ROUNDS=${LLM_AUTOTUNE_BEAM_ROUNDS:-2}
NGL_BAND_FRAC=${LLM_AUTOTUNE_NGL_BAND_FRAC:-0.55}
BENCH_TIMEOUT=${LLM_AUTOTUNE_BENCH_TIMEOUT:-300}
KV_QUANTS=${LLM_AUTOTUNE_KV_QUANTS:-"q8_0/q8_0 q4_0/q4_0"}

# Sanitize the numeric knobs so a bad env value can't produce garbage math.
[[ "$FILL_RATIO" =~ ^0(\.[0-9]+)?$|^1(\.0+)?$ ]] || FILL_RATIO=0.75
[[ "$FILL_MAX_TOKENS" =~ ^[0-9]+$ ]] && [[ $FILL_MAX_TOKENS -gt 0 ]] || FILL_MAX_TOKENS=16384
[[ "$FILL_MIN_TOKENS" =~ ^[0-9]+$ ]] && [[ $FILL_MIN_TOKENS -gt 0 ]] || FILL_MIN_TOKENS=2048
[[ "$MIN_PREFILL_TPS" =~ ^[0-9]+(\.[0-9]+)?$ ]] || MIN_PREFILL_TPS=0
[[ "$BEAM_WIDTH" =~ ^[0-9]+$ ]] && [[ $BEAM_WIDTH -ge 1 ]] || BEAM_WIDTH=2
[[ "$BEAM_ROUNDS" =~ ^[0-9]+$ ]] && [[ $BEAM_ROUNDS -ge 0 ]] || BEAM_ROUNDS=2
[[ "$NGL_BAND_FRAC" =~ ^0(\.[0-9]+)?$|^1(\.0+)?$ ]] || NGL_BAND_FRAC=0.55
[[ "$BENCH_TIMEOUT" =~ ^[0-9]+$ ]] && [[ $BENCH_TIMEOUT -gt 0 ]] || BENCH_TIMEOUT=300
[[ $FILL_MAX_TOKENS -lt $FILL_MIN_TOKENS ]] && FILL_MAX_TOKENS=$FILL_MIN_TOKENS

# --- WSL2 dxgkrnl leak accounting (CUDA context-cycle ledger) ---
# swallow-ok: missing or unreadable boot_id falls back cleanly to 'unknown' suffix
_AUTOTUNE_BOOT_ID="$(tr -d '-' < /proc/sys/kernel/random/boot_id 2>/dev/null | cut -c1-12)"
_CUDA_CYCLE_FILE="${CUDA_CYCLE_FILE:-/dev/shm/autotune-cuda-cycles-${_AUTOTUNE_BOOT_ID:-unknown}}"
_CUDA_STALL_FILE="${CUDA_STALL_FILE:-/dev/shm/autotune-degrade-stalls-${_AUTOTUNE_BOOT_ID:-unknown}}"
_CUDA_STALL_SIG_FILE="${CUDA_STALL_SIG_FILE:-/dev/shm/autotune-degrade-stall-sig-${_AUTOTUNE_BOOT_ID:-unknown}}"
_VRAM_BOOT_BASELINE_FILE="${TAC_VRAM_BASELINE_FILE:-/dev/shm/autotune-vram-baseline-${_AUTOTUNE_BOOT_ID:-unknown}}"
CUDA_CYCLE_FILE="$_CUDA_CYCLE_FILE"
export CUDA_CYCLE_FILE
# Halting budget, same default and same counter file as run-autotune-batch.sh:
CUDA_CYCLE_BUDGET="${CUDA_CYCLE_BUDGET:-60}"
# Reserve enough cycles after Phase 4 for TTFT + pos2 + task-quality + margin.
_POST_CERT_RESERVE="${LLM_AUTOTUNE_POST_CERT_RESERVE:-4}"
[[ "$_POST_CERT_RESERVE" =~ ^[0-9]+$ ]] || _POST_CERT_RESERVE=4
# The certification's own TAIL: the TTFT probe and the second-position recheck, one launch
# each.  These are the last spawns before the save, and an unmeasured second position is
# INDICATIVE (v85 FAIL CLOSED), so a budget that cannot pay for BOTH skips them and stamps
# the row rather than refusing a certification already taken (v175).
_CERT_TAIL_RESERVE="${LLM_AUTOTUNE_CERT_TAIL_RESERVE:-2}"
[[ "$_CERT_TAIL_RESERVE" =~ ^[0-9]+$ ]] || _CERT_TAIL_RESERVE=2
# Maximum allowed cumulative VRAM baseline drift (MiB) before halting due to VA fragmentation.
LLM_AUTOTUNE_MAX_DRIFT_MIB="${LLM_AUTOTUNE_MAX_DRIFT_MIB:-1536}"
# Drift positions are taken only on a card at or above this share of clocks.max.sm, and the
# warm-up that gets it there is bounded (see __autotune_warm_card).  Measured 2026-12-01:
# p1 26.30 vs p2 44.48 on an otherwise idle box, which is a cold first position, not a model.
#
# THE FLOOR SITS BELOW WHAT THE WARM-UP'S OWN PROBE CAN REACH (v208, measured 2026-12-12).
# The probe is a 96-token decode, and on this box that shape peaks at 1335-1400 of 2100 MHz
# (64-67%) and sags to 465-1072 MHz if repeated, while an idle card reads 780-907 (37-43%)
# and the row's own filled certification reached 1837 (87%).  A 65% floor therefore sat one
# point above the instrument's ceiling: every warm-up expired, every row was stamped cold,
# and the floor "fired" on the probe's shape rather than on the card.  60% (1260 MHz) is
# below that ceiling with margin and far above idle, so it separates "the decode reached the
# card and it boosted" from "it did not".  The bound is unchanged; both are overridable.
LLM_AUTOTUNE_WARM_FLOOR_PCT="${LLM_AUTOTUNE_WARM_FLOOR_PCT:-60}"
LLM_AUTOTUNE_WARM_MAX_SECONDS="${LLM_AUTOTUNE_WARM_MAX_SECONDS:-60}"
# Consecutive launches that stall (health never ready, process still alive, no
CUDA_DEGRADE_CONSECUTIVE_STALLS="${CUDA_DEGRADE_CONSECUTIVE_STALLS:-2}"

# _fail — the one refusal path for a pre-measurement check.  It routes through the repo's
_AT_WINDOW_USER_SET="${AT_WINDOW_S:-}"
AT_WINDOW_S="${AT_WINDOW_S:-300}"
# The ready time and the set of configs this row has loaded, PERSISTED because bench_ctx
# runs in a $(...) subshell: a shell variable set there dies with the subshell, and the
# next launch would size its window from 0 and call every timeout non-comparable.  $$ is
# the parent PID inside a subshell, so every launch of this row shares one file pair.
_AT_LAST_READY_FILE="${LLM_AUTOTUNE_LAST_READY_FILE:-/tmp/at-last-ready-$$}"
_AT_LOADED_SIGS_FILE="${LLM_AUTOTUNE_LOADED_SIGS_FILE:-/tmp/at-loaded-sigs-$$}"
_AT_PHASE_FILE="${LLM_AUTOTUNE_PHASE_FILE:-/tmp/at-phase-${_AUTOTUNE_BOOT_ID:-unknown}}"
# _autotune_set_phase <label> — publish current tuning phase for live heartbeat display.
_autotune_set_phase() {
    # swallow-ok: phase breadcrumb is advisory for the live heartbeat
    printf '%s\n' "${1:-}" > "$_AT_PHASE_FILE" 2>/dev/null || true
}
_autotune_set_phase "Preflight"
# swallow-ok: an uncreatable state file is the pre-launch state — every reader defaults to 0
: > "$_AT_LAST_READY_FILE" 2>/dev/null || true
# swallow-ok: the signature list is empty until a launch lands, which is that same state
: > "$_AT_LOADED_SIGS_FILE" 2>/dev/null || true
# The certification's own sample set, snapshotted by __autotune_capture_cert_spread so the
# saved figure and its spread describe one measurement, never the p2 recheck's.
_CERT_SAMPLES_N=5
_CERT_SPREAD_PCT=""
_CERT_SPREAD_VALS=""
# P1's own in-window clock verdict, set by __autotune_eval_p1_clock (v219).  Deliberately
# separate from _clk_verdict, which describes the second position's window.
_P1_CLK_VERDICT=""
# Row-scoped flags: a warm-up that expired below the clock floor makes that position an
# invalid drift anchor (v176).
_P1_WARM_COLD=0
_P2_WARM_COLD=0
_P2_PROF_WARM_COLD=0
_BENCH_WARM_LABEL=""
_P1_CLOCK_STATE=""
_P1_THROTTLE_SW=0
_ROW_KEPT_CERTIFIED=0
_SPEC_SWEEP_RAN=0
# Hard ceiling on one launch's readiness poll, however slow the load measured.  A wedged
# adapter must still reach its verdict inside a bounded wall clock.
LLM_AUTOTUNE_WINDOW_MAX_S="${LLM_AUTOTUNE_WINDOW_MAX_S:-1800}"

# _fail — refuse before any launch: print the reason, then exit 1 with the class recorded.
_fail() {
    if declare -f __tac_info >/dev/null; then
        __tac_info "Autotune" "[ERROR: $*]" "${C_Error:-}"
    else
        echo "ERROR: $*"
    fi
    # DEF-024: every _fail site is a pre-measurement refusal, so the result file must
    _PREFLIGHT_CLASS="${_FAIL_CLASS:-unclassified}"
    exit 1
}

# DEF-024 — the run's verdict, and the refusal that never launched a server.

# __autotune_failure_label <token> — the operator-facing name of a classification.
__autotune_failure_label() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune failure-label \
        --floor "${AUTOTUNE_CLOCK_FLOOR_PCT:-60}" -- "${1:-}"
}

# warn is defined near the top of this file, ahead of the early refusals.

# _preflight_refuse <classification> <exit-rc> [detail] — end a run that never launched a
# server, recording WHY for the result file.  The caller has already printed its own message;
# this carries the verdict (and an optional one-line detail) to the result writer.
_preflight_refuse() {
    _PREFLIGHT_CLASS="${1:-unclassified}"
    _PREFLIGHT_RC="${2:-1}"
    _PREFLIGHT_DETAIL="${3:-}"
    # Write the verdict HERE as well as in the EXIT trap.  A refusal raised BEFORE the trap is
    # installed (the incomplete-split gate is one: it runs above the lane stand-down so that a
    # refusal cannot stop a serving lane) would otherwise exit with no result file at all, and
    # the batch reads the ABSENCE of a result as "no cause recorded".  Idempotent: when the trap
    # does run it writes the same bytes again.  __autotune_write_result is defined just below;
    # bash resolves it at call time, and every caller runs after both definitions.
    # swallow-ok: the EXIT trap repeats this write with the same bytes, so a failure here still lands the verdict
    __autotune_write_result "$_PREFLIGHT_RC" 2>/dev/null || true
    exit "$_PREFLIGHT_RC"
}

# __autotune_write_result <rc> — the run's machine-readable verdict, written on EVERY
__autotune_write_result() {
    local _rc="${1:-0}" _out="${LLM_AUTOTUNE_RESULT_FILE:-}"
    local _stage="unknown" _cls="unclassified" _outcome="not_certified"
    local _line=""
    [[ -n "$_out" ]] || return 0
    if (( _rc == 0 )); then
        _outcome="${_meas_state:-certified}"; _stage="certified"; _cls="${_meas_state:-certified}"
    elif [[ -n "${_COLLAPSE_DETAIL:-}" ]]; then
        # A mid-row tps collapse is not a preflight refusal and not a launch failure: it
        # is the adapter degrading under load, and the bench must say so (v144).
        _stage="collapse"; _cls="adapter_degraded"
    elif [[ -n "${_PREFLIGHT_CLASS:-}" ]]; then
        # A refusal is usually a PREFLIGHT one, but not always: the clock gate refuses at
        # Phase 6, after the measurement, so the stage is nameable by the caller (v187).
        _stage="${_PREFLIGHT_STAGE:-preflight}"; _cls="$_PREFLIGHT_CLASS"
    elif [[ -r "/tmp/at-fail-$$" ]]; then
        _stage="launch"
        _cls=$(sed -n 's/^classification=//p' "/tmp/at-fail-$$" | head -1)
        [[ -n "$_cls" ]] || _cls="unclassified"
    fi
    local _tmp="${_out}.tmp.$$"
    {
        printf 'outcome=%s\n' "$_outcome"
        printf 'stage=%s\n' "$_stage"
        printf 'classification=%s\n' "$_cls"
        printf 'reason=%s\n' "$(__autotune_failure_label "$_cls")"
        if [[ -n "${_PREFLIGHT_DETAIL:-}" ]]; then
            printf 'detail=%s\n' "$_PREFLIGHT_DETAIL"
        elif [[ -n "${_COLLAPSE_DETAIL:-}" ]]; then
            printf 'detail=%s\n' "$_COLLAPSE_DETAIL"
        elif [[ "$_cls" == "indicative" && -n "${__AUTOTUNE_VERDICT_REASON:-}" ]]; then
            # The demotion term (contention, drift, spread...) — without it an
            # indicative result named no cause (Nightly 2026-12-22).
            printf 'detail=%s\n' "$__AUTOTUNE_VERDICT_REASON"
        fi
        if [[ -n "${_EXIT3_REASON:-}" ]]; then
            printf 'exit3_reason=%s\n' "$_EXIT3_REASON"
        fi
        printf 'exit_rc=%s\n' "$_rc"
        if [[ -n "${_TAC_SPARK_OBSERVER_CSV:-}" ]]; then
            printf 'spark_observer_csv=%s\n' "$_TAC_SPARK_OBSERVER_CSV"
        fi
        printf 'model=%s\n' "${MODEL_FILE:-}"
        printf 'row=%s\n' "${MODEL:-}"
        # The baseline provenance.  A census pass means the card was NOT empty: the
        if [[ -n "${_BASELINE_MODE:-}" ]]; then
            printf 'baseline=%s\n' "$_BASELINE_MODE"
            printf 'baseline_as_of=%s\n' "${_BASELINE_AS_OF:-}"
            if [[ "$_BASELINE_MODE" == "census" ]]; then
                printf 'baseline_held_mib=%s\n' "${_BASELINE_HELD:-}"
                printf 'baseline_cap_mib=%s\n' "${_BASELINE_CAP:-}"
                printf 'baseline_tenants=%s\n' "${_BASELINE_TENANTS:-}"
                printf 'baseline_tenant_count=%s\n' "${_BASELINE_TENANT_COUNT:-}"
            fi
        fi
        if [[ "$_stage" == "certified" ]]; then
            printf 'config=ctx=%s batch=%s ubatch=%s tps=%s\n' \
                "${BEST_CTX:-0}" "${BEST_B:-}" "${BEST_U:-}" "${BEST_TPS:-}"
            # `state=` has always been written here, and no reader parsed it: the batch's
            # tally looked only for exit3_reason= and classification=, so the one line that
            # says whether the row CERTIFIED was inert.  It keeps its name and gains the
            # key the batch reads, so both an old reader and the new one see the state.
            printf 'state=%s\n' "${_meas_state:-}"
            printf 'meas_state=%s\n' "${_meas_state:-}"
        elif [[ "$_stage" == "launch" ]]; then
            sed -n 's/^config=//p' "/tmp/at-fail-$$" | head -1 | sed 's/^/config=/'
            sed -n 's/^log=//p' "/tmp/at-fail-$$" | head -1 | sed 's/^/log=/'
            while IFS= read -r _line; do
                [[ -n "$_line" ]] || continue
                printf 'tail=%s\n' "$_line"
            done < <(sed -n 's/^tail=//p' "/tmp/at-fail-$$")
        fi
        if [[ "${_ROW_KEPT_CERTIFIED:-0}" == "1" ]]; then
            _FINAL_REGISTRY_STATE="kept_certified"
        fi
        if [[ -n "${_FINAL_REGISTRY_STATE:-}" ]]; then
            printf 'registry_state=%s\n' "$_FINAL_REGISTRY_STATE"
        fi
    } > "$_tmp" && mv -f "$_tmp" "$_out"
    rm -f "$_tmp"
    return 0
}

# __autotune_exit_trap — one EXIT path for the lane hold AND the result file.  It
__autotune_exit_trap() {
    local _rc=$?
    # Stop a reused/live probe server BEFORE restoring lanes: restoring a
    # tenant beside it would co-load two large models (v275).
    if declare -f __autotune_live_stop >/dev/null; then
        __autotune_live_stop
    fi
    if [[ -n "${_TAC_SUSPEND_HELD:-}" ]] && declare -f _tac_suspend_release &>/dev/null; then
        # swallow-ok: release is owner-checked and idempotent; a failed release leaves a marker the reader treats as NOT HELD
        _tac_suspend_release "${_LANE_SUSPEND:-}" 2>/dev/null || true
    fi
    # Put back the lanes this run stood down (v127).  The watchdog is not a substitute: its
    if declare -f __llm_restore_stopped_lanes &>/dev/null; then
        __llm_restore_stopped_lanes
    fi
    # A standalone row parked the CI listeners for its duration (v204): put them back.  The
    # restore is record-driven, so with no hold recorded it is a no-op, and a sweep that
    # already owns the clean-room never reaches here with the flag set.
    if (( ${_AUTOTUNE_CI_PARKED:-0} == 1 )) && declare -f _tac_cleanroom_restore &>/dev/null; then
        _tac_cleanroom_restore
    fi
    # Observer stop before the result write (v277) so the filed CSV path
    # is final when __autotune_write_result records it.
    if declare -F _tac_spark_observer_stop >/dev/null; then
        _tac_spark_observer_stop
    fi
    # swallow-ok: the result file is a report; a run that cannot write it has already reported on stderr
    __autotune_write_result "$_rc" 2>/dev/null || true
    local -a _at_tmp_clean=(
        "/tmp/at-clock-$$" "/tmp/at-clock-raw-$$" "/tmp/at-clock-raw-p1-$$" "/tmp/at-throttle-$$" "/tmp/at-remedy-$$"
        "/tmp/at-fa-$$" "/tmp/at-batch-win-$$" "/tmp/at-warm-cold-$$" "/tmp/at-warm-notes-$$"
        "/tmp/at-probe-$$.json" "/tmp/at-save-$$.json"
        "$_AT_LAST_READY_FILE" "$_AT_LOADED_SIGS_FILE" "$_AT_PHASE_FILE" "$_CUDA_STALL_SIG_FILE"
        "/tmp/at-spread-vals-$$" "/tmp/at-live-server-$$"
    )
    # swallow-ok: temp per-run state cleanup is best-effort
    rm -f "${_at_tmp_clean[@]}" 2>/dev/null || true
    # Power hold last (v273): lanes restore under AlwaysOn-LLM, then this
    # process drops its reference; a heavy-job wrapper ancestor, if any, is
    # the last holder out and performs the restore.
    if declare -F _tac_power_scheme_release >/dev/null; then
        _tac_power_scheme_release
    fi
    exit "$_rc"
}

# Read the current boot CUDA context-cycle count from the ledger.
_cuda_cycles() {
    local n=0
    # swallow-ok: absent or unreadable cycle ledger defaults to 0 cleanly
    [[ -f "$_CUDA_CYCLE_FILE" ]] && n=$(cat "$_CUDA_CYCLE_FILE" 2>/dev/null || echo 0)
    [[ "$n" =~ ^[0-9]+$ ]] || n=0
    printf '%s\n' "$n"
}

# Read the current boot CUDA stall count from the ledger.
_cuda_stalls() {
    local n=0
    # swallow-ok: absent or unreadable stall counter defaults to 0 cleanly
    [[ -f "$_CUDA_STALL_FILE" ]] && n=$(cat "$_CUDA_STALL_FILE" 2>/dev/null || echo 0)
    [[ "$n" =~ ^[0-9]+$ ]] || n=0
    printf '%s\n' "$n"
}

# _cuda_stall_bump [signature] — count a stall and record WHICH config stalled.
# The guard prints the signature so a restart is asked for by evidence, not by a count.
_cuda_stall_bump() {
    # swallow-ok: the count is advisory state; a failed write reads as 0 and only under-warns
    printf '%s\n' "$(( $(_cuda_stalls) + 1 ))" > "$_CUDA_STALL_FILE" 2>/dev/null
    # swallow-ok: the signature is diagnostic detail; its absence only drops the detail line
    [[ -n "${1:-}" ]] && printf '%s\n' "$1" > "$_CUDA_STALL_SIG_FILE" 2>/dev/null
    return 0
}
# swallow-ok: best-effort stall counter reset on transient /dev/shm file
_cuda_stall_reset() { : > "$_CUDA_STALL_FILE" 2>/dev/null; }

# The stall chain is PER ROW, not per boot.  The counter file is boot-scoped, so a row
# that ended with its chain still full left the NEXT row refused before its first launch:
# measured 2026-11-23, the 120B's three readiness timeouts made Calme-4x7B (13.6G, a small
# row never tried) exit 3 at 8/60 with no load attempted and the ledger unmoved.  Clearing
# here — at the start of this process, before any row work — is what makes a new row a new
# chain.  A genuinely degraded adapter still halts the campaign: the first row that stalls
# fills the chain again, trips the guard, and the batch stops on that row's exit 3.
_cuda_stall_reset

# Increment the boot CUDA context-cycle ledger via the shared locked writer.
_bump_cuda_cycle() {
    # The shared writer (bin/_tac-lib-gpu.sh, sourced below before any
    # launch): flock + tmp-rename.  Bench/eval launches charge through the
    # same helper, so the two paths cannot lose each other's increment.
    if declare -F _tac_cuda_cycle_bump >/dev/null 2>&1; then
        _tac_cuda_cycle_bump
        return 0
    fi
    # Partial tree without the bin library: refuse by name rather than
    # the old truncating unlocked write, which a reader could catch
    # mid-truncate (empty = 0) and whose rename-free overwrite could
    # discard a locked charger's increment.  The launch already
    # happened, so this warns and returns 0 like the shared writer.
    warn "cuda-ledger: NOT charged — _tac_cuda_cycle_bump is not loaded," \
        "refusing a truncating unlocked write to $_CUDA_CYCLE_FILE"
    return 0
}

# __autotune_live_server_resident — 0 when our recorded live server is alive.
__autotune_live_server_resident() {
    local _f="${LLM_AUTOTUNE_LIVE_SERVER_FILE:-/tmp/at-live-server-$$}" _pid=""
    [[ -r "$_f" ]] || return 1
    # swallow-ok: a torn record reads empty and answers "not resident"
    IFS=$'\t' read -r _pid _ < "$_f" 2>/dev/null || _pid=""
    [[ "$_pid" =~ ^[0-9]+$ ]] || return 1
    # swallow-ok: a dead recorded pid is not resident
    kill -0 "$_pid" 2>/dev/null
}

# __autotune_quiescent_free — last free-VRAM reading taken with no probe
# server resident (preflight census / after a cleanup_gpu clear), or empty.
__autotune_quiescent_free() {
    local _f="${LLM_AUTOTUNE_QUIESCENT_FREE_FILE:-/tmp/at-vram-quiescent-$$}" _v=""
    [[ -r "$_f" ]] || return 0
    # swallow-ok: a torn sample reads empty and the guard falls back
    read -r _v < "$_f" 2>/dev/null || _v=""
    [[ "$_v" =~ ^[0-9]+$ ]] && printf '%s\n' "$_v"
    return 0
}

# __autotune_record_quiescent_free [free_mib] — record a quiescent sample.
__autotune_record_quiescent_free() {
    local _f="${LLM_AUTOTUNE_QUIESCENT_FREE_FILE:-/tmp/at-vram-quiescent-$$}" _v="${1:-}"
    if [[ ! "$_v" =~ ^[0-9]+$ ]]; then
        declare -f _tac_gpu_free_mib >/dev/null 2>&1 || return 0
        _v=$(_tac_gpu_free_mib)
    fi
    [[ "$_v" =~ ^[0-9]+$ ]] || return 0
    # swallow-ok: a lost sample only defers the drift verdict to the next clear
    printf '%s\n' "$_v" > "$_f" 2>/dev/null || true
    return 0
}

# __autotune_drift_guard — the quiescent VRAM-drift arm of the guard (v283).
__autotune_drift_guard() {
    if [[ -f "$_VRAM_BOOT_BASELINE_FILE" ]]; then
        local _init_free _init_total _curr_free _curr_total _vram_drift
        local _quiescent_free="" _live_resident=0
        if declare -f __autotune_quiescent_free >/dev/null 2>&1; then
            _quiescent_free=$(__autotune_quiescent_free)
        fi
        if declare -f __autotune_live_server_resident >/dev/null 2>&1 \
            && __autotune_live_server_resident; then
            _live_resident=1
        fi
        # The baseline carries "FREE TOTAL" (v203).  WSL2's unified-memory CARVE is not
        # constant: measured 2026-12-11, the file written at 18:02 said 32000 MiB free
        # while the card then reported a 24576 MiB TOTAL, so init-free - now-free read
        # 10504 MiB of "drift" that was a geometry change, and the guard refused a row on
        # a fresh boot whose ledger read absent.  Drift is only defined WITHIN one geometry;
        # a changed total re-seeds the baseline and says so.
        # swallow-ok: baseline file read failure skips drift check
        read -r _init_free _init_total < "$_VRAM_BOOT_BASELINE_FILE" 2>/dev/null || true
        # swallow-ok: an unreadable card leaves this empty, and the numeric test below then skips
        _curr_total=$(timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "${TAC_SMI_BIN:-nvidia-smi}" 2>/dev/null \
            --query-gpu=memory.total --format=csv,noheader,nounits | tr -d ' ' | head -1)
        if [[ "$_curr_total" =~ ^[0-9]+$ ]] \
            && { { [[ "$_init_total" =~ ^[0-9]+$ ]] && (( _init_total != _curr_total )); } \
                 || { [[ -z "$_init_total" && "$_init_free" =~ ^[0-9]+$ ]] && (( _init_free > _curr_total )); }; }
        then
            # Re-seed only from a QUIESCENT reading: seeding from a resident
            # server's footprint would bake the model into the baseline and
            # call every later clear a negative drift.
            _curr_free="$_quiescent_free"
            if [[ ! "$_curr_free" =~ ^[0-9]+$ && $_live_resident -eq 0 ]]; then
                _curr_free=$(_tac_gpu_free_mib)
            fi
            if [[ "$_curr_free" =~ ^[0-9]+$ ]]; then
                warn "note: boot VRAM baseline (${_init_free} MiB free of ${_init_total:-?} MiB)" \
                     "predates a carve change to ${_curr_total} MiB — re-seeding; drift across" \
                     "geometries is not drift."
                # swallow-ok: re-seeding is best-effort and a failure is reported on the next line
                if ! printf '%s %s\n' "$_curr_free" "$_curr_total" > "$_VRAM_BOOT_BASELINE_FILE" 2>/dev/null; then
                    warn "note: could not re-seed $_VRAM_BOOT_BASELINE_FILE; drift check skipped"
                fi
            fi
            _init_free=""
        fi
        if [[ "$_init_free" =~ ^[0-9]+$ ]] && declare -f _tac_gpu_free_mib >/dev/null 2>&1; then
            # DRIFT IS DEFINED QUIESCENT (v283).  Prefer the last clear-point
            # sample; a live sample is only attributable when no probe server
            # of ours is resident — otherwise it measures the model, and on
            # the 24576 MiB carve that read 20933 MiB of "drift" at ledger
            # 3/60 on a fresh boot and looped restart/resume/halt.
            _curr_free="$_quiescent_free"
            if [[ ! "$_curr_free" =~ ^[0-9]+$ ]]; then
                _curr_free=$(_tac_gpu_free_mib)
                if [[ $_live_resident -eq 1 && "$_curr_free" =~ ^[0-9]+$ ]] \
                    && (( _init_free - _curr_free >= LLM_AUTOTUNE_MAX_DRIFT_MIB )); then
                    local _noted="/tmp/at-drift-resident-noted-$$"
                    if [[ ! -f "$_noted" ]]; then
                        warn "note: free VRAM is $(( _init_free - _curr_free )) MiB below the" \
                             "boot baseline while our live server is resident — that is the" \
                             "model in the carve, not drift; verdict deferred to the next clear"
                        # swallow-ok: the once-only note marker is cosmetic
                        : > "$_noted" 2>/dev/null || true
                    fi
                    _curr_free=""
                fi
            fi
            if [[ "$_curr_free" =~ ^[0-9]+$ ]] && (( _init_free > _curr_free )); then
                _vram_drift=$(( _init_free - _curr_free ))
                if (( _vram_drift >= LLM_AUTOTUNE_MAX_DRIFT_MIB )); then
                    warn "ERROR: Cumulative post-boot VRAM drift (${_vram_drift} MiB" \
                         ">= ${LLM_AUTOTUNE_MAX_DRIFT_MIB} MiB, quiescent free" \
                         "${_curr_free} vs baseline ${_init_free} MiB)."
                    warn "       WSL2 dxgkrnl GPU VA fragmentation limit reached. Restart WSL ('wsl --shutdown')."
                    _EXIT3_REASON="vram_drift"
                    _autotune_drift_cache_write "$_vram_drift"
                    _preflight_refuse adapter_degraded 3 \
                        "cumulative post-boot VRAM drift ${_vram_drift} MiB >= ${LLM_AUTOTUNE_MAX_DRIFT_MIB} MiB (quiescent free ${_curr_free} vs baseline ${_init_free} MiB); restart WSL"
                fi
            fi
        fi
    fi
    return 0
}

# _autotune_drift_cache_write <mib> — remember THIS BOOT's drift refusal, so a repeat
# attempt refuses before anything is stood down (card 4e221942: a known drift refusal used
# to stop the 24 GB lane first and refuse second, costing a lane cycle for a run that could
# not measure).  Keyed by boot_id, and a WSL restart changes that id, so the entry cannot
# outlive the condition it records.
_autotune_drift_cache_write() {
    local _mib="${1:-}" _boot="" _tmp=""
    local _state="${TAC_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tactical-console}"
    local _cache="${AUTOTUNE_DRIFT_CACHE:-$_state/autotune-vram-drift.cache}"
    [[ "$_mib" =~ ^[0-9]+$ ]] || return 0
    # swallow-ok: an unreadable boot id leaves nothing recorded, which is the no-refusal answer
    read -r _boot < /proc/sys/kernel/random/boot_id 2>/dev/null || _boot=""
    [[ -n "$_boot" ]] || return 0
    mkdir -p "${_cache%/*}" || return 0
    _tmp="${_cache}.$$"
    printf '%s %s\n' "$_boot" "$_mib" > "$_tmp" && mv -f "$_tmp" "$_cache"
}

# _cuda_guard_or_exit [after-cert] — halt BEFORE the next spawn when the ledger says the
# budget is spent, or launches have stalled, or the kernel log carries dxg errors.
#
# `after-cert` marks the boundary that FOLLOWS the median-of-5 certification.  The spawn
# that produced that figure can be the one that spends the last cycle, and refusing here
# discarded a certification already taken — measured 2026-12-03: row 1 measured 28.73 tps
# at ctx 32768, the certification took the ledger to 60/60, and this guard threw the row
# away with "nothing was certified this run".  In that mode the CYCLE arm prints its own
# line and YIELDS: every spawn below (profile 2, the spec-decode sweep, the threads probe,
# TTFT, the second position) is headroom-gated and skips itself, so the row saves what it
# measured.  The STALL and dxg arms still halt even after a certification: those name an
# adapter the row's own measurement does not explain, and a restart is the remedy.
_cuda_guard_or_exit() {
    local c s _mode="${1:-}"
    c=$(_cuda_cycles)
    if (( c >= CUDA_CYCLE_BUDGET )); then
        if [[ "$_mode" == "after-cert" ]]; then
            # 3 = the adapter backstop, but this one has a row to save: the pre-flight
            # refusal below exits and would discard it.  Say which reading decides.
            echo "  budget spent (${c}/${CUDA_CYCLE_BUDGET}) after certification —" \
                 "skipping the remaining post-certification probes and SAVING this row"
        else
            echo "ERROR: CUDA context-cycle budget reached (${c} >= ${CUDA_CYCLE_BUDGET}) — WSL2 dxgkrnl leaks GPU VA on every llama-server spawn and an exhausted adapter hangs the VM." >&2
            echo "       Restart WSL from Windows ('wsl --shutdown') to reset the ledger; nothing was certified this run." >&2
            _EXIT3_REASON="cycle_budget"
            # DEF-024: a refused pre-flight is not a failed configuration list.  The class is
            _preflight_refuse adapter_degraded 3 \
                "CUDA context-cycle budget reached (${c} >= ${CUDA_CYCLE_BUDGET}); restart WSL"
        fi
    fi
    if (( CUDA_DEGRADE_CONSECUTIVE_STALLS > 0 )); then
        s=$(_cuda_stalls)
        if (( s >= CUDA_DEGRADE_CONSECUTIVE_STALLS )); then
            local _stall_msg _stall_detail=""
            if [[ -r "$_CUDA_STALL_SIG_FILE" ]]; then
                _stall_detail=" (last stalled: $(< "$_CUDA_STALL_SIG_FILE"), last ready $(__autotune_last_ready_s)s)"
            fi
            _stall_msg="ERROR: ${s} consecutive launches stalled (health never ready while the process stayed alive)"
            _stall_msg+=" — the dxgkrnl degradation signature, at ${c}/${CUDA_CYCLE_BUDGET} cycles.${_stall_detail}"
            _stall_msg+=$'\n'"       Restart WSL from Windows ('wsl --shutdown'); nothing was certified this run."
            echo "$_stall_msg" >&2
            _EXIT3_REASON="readiness_stall"
            _preflight_refuse adapter_degraded 3 \
                "${s} consecutive launches stalled (dxgkrnl degradation); restart WSL"
        fi
    fi
    # AUTOTUNE_SELFTEST never launches a server, so a live adapter-health gate is not
    # applicable to it: the check reads the REAL dmesg, and a box whose kernel log still
    # carried dxgkrnl errors from an earlier run refused every def-024 case before the
    # classifier was reached (measured 2026-11-16 on the intel-xe-cuda box).  The gate
    # keeps its own coverage in tests/test_dxg_health.py and still runs for every real
    # autotune — this is the same selftest-only posture as the VRAM verdict above.
    if [[ "${AUTOTUNE_SELFTEST:-0}" != "1" ]] \
        && declare -f _tac_dxg_health_check >/dev/null 2>&1; then
        local _dxg_err
        if ! _dxg_err=$(_tac_dxg_health_check); then
            # The stage is decided by whether this run MEASURED, not by the fact that this
            # guard sits ahead of the next spawn: measured 2026-12-10, a refusal after a
            # three-context quick scan (10,240/15,360/20,480 probed, 28.75 tps) read
            # "refused BEFORE any launch" and threw the measurements away from the report.
            # A refusal now always costs the row, but the operator must hear which it was.
            if [[ -n "${BEST_COMBO:-}" && "${BEST_CTX:-0}" -gt 0 ]]; then
                _PREFLIGHT_STAGE="guarded"
            fi
            warn "ERROR: WSL2 dxgkrnl reported critical kernel GPU errors (-12/-75/wait timeout):"
            while IFS= read -r _l; do warn "  $_l"; done <<< "$_dxg_err"
            warn "       Restart WSL from Windows ('wsl --shutdown') to clear adapter state."
            _EXIT3_REASON="dxg_kernel"
            _preflight_refuse adapter_degraded 3 \
                "WSL2 dxgkrnl kernel GPU errors in dmesg (-12/-75/wait timeout); restart WSL"
        fi
    fi
    if declare -f __autotune_drift_guard >/dev/null 2>&1; then
        __autotune_drift_guard
    fi
    return 0
}

# _cuda_budget_has_headroom <reserve> — return 0 when more than <reserve> CUDA cycles remain.
_cuda_budget_has_headroom() {
    local _reserve="${1:-4}" _c
    [[ "$_reserve" =~ ^[0-9]+$ ]] || _reserve=4
    _c=$(_cuda_cycles)
    (( _c + _reserve < CUDA_CYCLE_BUDGET ))
}

# ---------------------------------------------------------------------------
# INCOMPLETE SPLIT GGUF (AUTOTUNE-SHARD-001) — refuse BEFORE anything is stood down.
#
# A row names one file of a -NNNNN-of-NNNNN set; llama.cpp opens every shard.  A set with
# a member missing cannot load at ANY ctx, so the run used to walk the whole ladder (and
# retry with --flash-attn off, a quant/attention hypothesis that cannot help), report
# "unsupported model", and leave the reader concluding the QUANT was broken on this card.
# Measured 2026-11-02: three of eight rows on disk were shard 1 of N with the rest absent.
#
# THE CLASS IS incomplete_download, NOT unsupported_arch.  DEF-024's rule is that only a
# durable verdict about the MODEL marks meas_state; an unfinished download is a property of
# a transfer, so the row is left exactly as it is and the operator is told which files to
# fetch.  This gate is the reason the classifier's incomplete_download arm is a backstop
# rather than the control.
#
# Placed HERE — after _preflight_refuse and __autotune_write_result exist, and BEFORE the
# CUDA cleanup and the lane stand-down below (and before the EXIT trap is installed, which
# is why _preflight_refuse writes the result file eagerly) — because a refusal must not
# stop a serving lane, spawn a server, or spend a CUDA cycle to discover that a file was
# never downloaded.
if declare -f __autotune_split_refusal &>/dev/null; then
    _incomplete_detail=$(__autotune_split_refusal "$MODEL_PATH") || _incomplete_detail=""
    if [[ -n "$_incomplete_detail" ]]; then
        warn "ERROR: incomplete split GGUF: ${_incomplete_detail}"
        warn "       ${MODEL_FILE} is one file of a split set and this box does not hold all of it."
        warn "       Nothing was launched and the registry row is unchanged: this is a DOWNLOAD fault," \
             "not an unsupported model."
        _preflight_refuse incomplete_download 1 "incomplete split GGUF: ${_incomplete_detail}"
    fi
fi

# VRAM-baseline guarantee: the KV-math START_CTX below is only trustworthy
if [[ -z "${TAC_TEST_TMPDIR:-}" ]]; then
    if declare -f __llm_kill_cuda_llama_servers &>/dev/null; then
        # swallow-ok: best-effort CUDA cleanup before baseline census
        __llm_kill_cuda_llama_servers || true
    else
        echo "WARN: __llm_kill_cuda_llama_servers not loaded — skipping llama cleanup (a name-based pkill would evict the Xe fleet)" >&2
    fi

    # The sweep above SPARES every declared lane — right for a sweep, fatal for a baseline on
    if declare -f __llm_stand_down_cuda_lanes &>/dev/null; then
        # swallow-ok: best-effort lane stand-down before baseline census
        __llm_stand_down_cuda_lanes || true
    fi
fi

# Keep the lane down for the WHOLE run.  The stop above only wins until the watchdog's
if [[ "${AUTOTUNE_SELFTEST:-0}" == "1" && -z "${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-}" ]]; then
    # Stubs cannot reach this: the hold is a file, not a command.  Under selftest the hold goes to
    LLAMA_WATCHDOG_CUDA_SUSPEND_FILE="${TMPDIR:-/tmp}/autotune-selftest-$$.suspend"
    echo "selftest: suspend hold redirected to $LLAMA_WATCHDOG_CUDA_SUSPEND_FILE (never the real one)"
fi
_LANE_SUSPEND="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
# The suspend helpers live in bin/_tac-bin-lib.sh — the ONE reviewed implementation of
# shellcheck source=../bin/_tac-bin-lib.sh
# swallow-ok: the library is optional for a standalone copy; absence is reported by the declare -f guard below
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../bin/_tac-bin-lib.sh" 2>/dev/null || true
if [[ -z "${_TAC_SUSPEND_HELD:-}" ]] && declare -f _tac_suspend_acquire &>/dev/null; then
    if _tac_suspend_acquire "$_LANE_SUSPEND"; then
        _TAC_SUSPEND_HELD=1
    elif declare -f _tac_suspend_owner_is_ancestor &>/dev/null &&
         _tac_suspend_owner_is_ancestor "$_LANE_SUSPEND"; then
        # The holder is an ANCESTOR - bin/autotune-rows.sh, which took the hold for the whole
        echo "suspend: already held by ancestor pid $(_tac_suspend_pid "$_LANE_SUSPEND") - this row runs under that hold"
    else
        warn "WARN: $_LANE_SUSPEND is held by another run " \
             "(pid $(_tac_suspend_pid "$_LANE_SUSPEND")) — the watchdog may restart the CUDA lane mid-run"
    fi
fi
# ONE exit handler, installed on every path: it releases the lane hold when this run
trap '__autotune_exit_trap' EXIT
trap 'exit 130' INT   # 130 = 128+SIGINT; EXIT trap restores lanes
trap 'exit 143' TERM  # 143 = 128+SIGTERM; EXIT trap restores lanes
if [[ "${AUTOTUNE_SELFTEST:-0}" != "1" && -z "${TAC_TEST_TMPDIR:-}" ]]; then
    # The OpenClaw gateway's local embedding workers each hold ~430 MiB VRAM
    # swallow-ok: no running embedding workers or already exited
    pkill -u "$(id -un)" -f "memory-core-local-embedding-worker[.]js" 2>/dev/null || true
    _ew_wait=0
    _ew_pat="memory-core-local-embedding-worker[.]js"
    # swallow-ok: background pgrep poll ignores non-zero when no workers remain
    while pgrep -u "$(id -un)" -f "$_ew_pat" >/dev/null 2>&1 && [[ $_ew_wait -lt 10 ]]; do
        sleep 1; _ew_wait=$((_ew_wait + 1))
    done
    # swallow-ok: no surviving embedding workers left to SIGKILL
    pkill -9 -u "$(id -un)" -f "memory-core-local-embedding-worker[.]js" 2>/dev/null || true
    sleep 1
    if declare -f __gpu_clear_stale_processes &>/dev/null; then
        # swallow-ok: best-effort stale GPU context clear during baseline reset
        __gpu_clear_stale_processes || true
    fi
    # WSL2 ghost-VRAM release — same double-kill trick cleanup_gpu uses later.
    # swallow-ok: no orphaned nvidia-smi processes left to kill
    pkill -9 -u "$(id -un)" -x nvidia-smi 2>/dev/null || true
    sleep 1
    # swallow-ok: sync during ghost-VRAM release is best-effort
    sync 2>/dev/null || true
    if [[ -w /proc/sys/vm/drop_caches ]]; then
        # swallow-ok: drop_caches write may be denied by container policy
        echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true
    fi
    _vram_kick=(
        timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" nvidia-smi
        --query-gpu=memory.used "--format=csv,noheader,nounits"
    )
    # swallow-ok: ghost-VRAM probe kick ignores transient smi fault before retry loop
    "${_vram_kick[@]}" >/dev/null 2>&1 || true
    # swallow-ok: no surviving nvidia-smi process after ghost-VRAM kick
    pkill -9 -u "$(id -un)" -x nvidia-smi 2>/dev/null || true
    sleep 1
fi
# BOUNDED RETRY (2026-10-24): the run above forces kills and a cache drop, and a
_vram_st="${TAC_SMI_TIMEOUT:-10}"
_vram_sb="${TAC_SMI_BIN:-nvidia-smi}"
_vram_base=(timeout -k 2 "$_vram_st" "$_vram_sb" "--format=csv,noheader,nounits")
for _vram_attempt in 1 2 3; do
    # swallow-ok: non-numeric VRAM_TOTAL triggers retry then fails closed below
    VRAM_TOTAL=$("${_vram_base[@]}" --query-gpu=memory.total 2>/dev/null | head -1 | tr -d ' ')
    # swallow-ok: non-numeric FREE_VRAM triggers retry then fails closed below
    FREE_VRAM=$("${_vram_base[@]}" --query-gpu=memory.free 2>/dev/null | head -1 | tr -d ' ')
    [[ "$VRAM_TOTAL" =~ ^[0-9]+$ && "$FREE_VRAM" =~ ^[0-9]+$ ]] && break
    if (( _vram_attempt < 3 )); then sleep 1; fi
done
unset _vram_attempt _vram_st _vram_sb _vram_base _vram_kick
# FAIL CLOSED (v85): these used to default to 4096/3965, so an unreadable card produced a
if ! [[ "$VRAM_TOTAL" =~ ^[0-9]+$ ]] || ! [[ "$FREE_VRAM" =~ ^[0-9]+$ ]]; then
    _fail "cannot read VRAM (total='${VRAM_TOTAL}' free='${FREE_VRAM}') - refusing to autotune."
fi
if [[ ! -f "$_VRAM_BOOT_BASELINE_FILE" && "$FREE_VRAM" =~ ^[0-9]+$ ]]; then
    # The TOTAL is stored beside the free reading (v203): drift is only comparable within
    # one carve, and this box's unified-memory total moves with it.
    # swallow-ok: recording initial post-boot VRAM baseline is best-effort
    printf '%s %s\n' "$FREE_VRAM" "$VRAM_TOTAL" > "$_VRAM_BOOT_BASELINE_FILE" 2>/dev/null || true
fi
# The preflight census is a quiescent reading (lanes stood down, no probe
# server yet): it is this row's first drift sample (v283).
if declare -f __autotune_record_quiescent_free >/dev/null 2>&1; then
    __autotune_record_quiescent_free "$FREE_VRAM"
fi
# Trust check: after clearing, free VRAM must sit ~at the card total.  A
BASELINE_GAP_MAX=${LLM_AUTOTUNE_BASELINE_GAP_MAX:-800}
BASELINE_GAP=$(( VRAM_TOTAL - FREE_VRAM ))
# CENSUS MODE (owner decision, 2026-11-05; card AUTOTUNE-BASELINE-002 v92).
_VRAM_VERDICT=""
_vram_rc=0
if [[ "${AUTOTUNE_SELFTEST:-0}" == "1" ]]; then
    # A selftest replaces the engine with canned curves and NEVER launches a server, so
    _VRAM_VERDICT=$'mode=selftest\nverdict=pass'
elif declare -f _tac_vram_baseline_verdict &>/dev/null; then
    _VRAM_VERDICT=$(_tac_vram_baseline_verdict "$FREE_VRAM" "$VRAM_TOTAL")
    _vram_rc=$?
else
    # bin/_tac-bin-lib.sh is mandatory for this script; a partial tree keeps the old
    if (( BASELINE_GAP > BASELINE_GAP_MAX )); then
        _VRAM_VERDICT=$'mode=exclusive\nverdict=refuse\nreason=gap-exceeds-bound'
        _vram_rc=1
    else
        _VRAM_VERDICT=$'mode=exclusive\nverdict=pass'
    fi
fi
_BASELINE_MODE=$(sed -n 's/^mode=//p' <<< "$_VRAM_VERDICT" | head -1)
_BASELINE_HELD=$(sed -n 's/^held_mib=//p' <<< "$_VRAM_VERDICT" | head -1)
_BASELINE_CAP=$(sed -n 's/^held_cap_mib=//p' <<< "$_VRAM_VERDICT" | head -1)
_BASELINE_TENANTS=$(sed -n 's/^tenants=//p' <<< "$_VRAM_VERDICT" | head -1)
_BASELINE_TENANT_COUNT=$(sed -n 's/^tenant_count=//p' <<< "$_VRAM_VERDICT" | head -1)
_BASELINE_AS_OF=$(date -u +%Y-%m-%dT%H:%M:%SZ)
if (( _vram_rc != 0 )); then
    _BASELINE_REASON=$(sed -n 's/^reason=//p' <<< "$_VRAM_VERDICT" | head -1)
    if [[ "$_BASELINE_REASON" == "census-unbounded" ]]; then
        _fail "LLM_AUTOTUNE_CENSUS names tenants but LLM_AUTOTUNE_CENSUS_MAX_MIB is not" \
              "a positive integer (${LLM_AUTOTUNE_CENSUS_MAX_MIB:-unset}) — a census with no bound is not a gate."
    fi
    echo "ERROR: VRAM baseline not cleared — ${FREE_VRAM} MiB free of ${VRAM_TOTAL} MiB" \
         "(${BASELINE_GAP} MiB still held; ${_BASELINE_REASON})." \
         "Refusing to autotune against an untrustworthy baseline." >&2
    # Name the holder.  Without this the operator has to go and run nvidia-smi to learn
    if declare -f __llm_vram_holder_report &>/dev/null; then
        warn "Held by:"
        # swallow-ok: diagnostic holder summary only; baseline refusal proceeds below
        __llm_vram_holder_report >&2 || true
    elif declare -f _tac_vram_holder_identities &>/dev/null; then
        warn "Held by:"
        # swallow-ok: the holder list is a diagnostic; a failed scan must not replace the refusal with a shell error
        _tac_vram_holder_identities >&2 || true
    fi
    if [[ "$_BASELINE_REASON" == "unlisted-holder" ]]; then
        # "Outside the declared census <tenants>:" read as if the DECLARED tenant were the
        warn "Unlisted holders (declared tenants: ${_BASELINE_TENANTS:-<unset>}):"
        sed -n 's/^unlisted=//p' <<< "$_VRAM_VERDICT" | head -1 | tr ' ' '\n' | sed 's/^/  /' >&2
    fi
    warn "Remedy: stop the holding lane (model stop, or systemctl --user stop <unit>) and re-run; " \
         "a foreign run's GPU lock is never evicted by this check."
    # DEF-024: the card is held by someone else.  That is resource exhaustion from THIS
    _preflight_refuse resource_exhausted 1 \
        "VRAM baseline not cleared — ${BASELINE_GAP} MiB still held by another process (${_BASELINE_REASON})"
fi

# A GAP NO PROCESS OWNS IS DRIFT, AND IT IS SAID OUT LOUD (2026-12-10).
# The shared verdict passes this arm when the card is discrete and no CUDA process is
# resident; the run then measures against the free figure it actually has.  Measured that
# day on the XPS15-9520: the alternative was 15 minutes of per-row refusals over 1431 MiB
# that nothing held.  The drift arm above/below still ends the boot's measuring past
# LLM_AUTOTUNE_MAX_DRIFT_MIB, so this is not an open-ended allowance.
if (( _vram_rc == 0 )) && [[ "$(sed -n 's/^reason=//p' <<< "$_VRAM_VERDICT" | head -1)" == "post-boot-drift" ]]
then
    warn "baseline: ${BASELINE_GAP} MiB held with no CUDA process attributable" \
         "— post-boot dxgkrnl drift, not a contender; sizing against ${FREE_VRAM} MiB free"
    warn "baseline: 'wsl --shutdown' returns the card; past ${LLM_AUTOTUNE_MAX_DRIFT_MIB} MiB" \
         "of drift this run halts (adapter_degraded) instead of measuring."
fi

# __autotune_census_banner <tenant_count> <tenants> — what the census actually PROVED.
# A CENSUS does not mean CONTENDED.  Measured 2026-11-06 14:22: the clean-room had just
# closed and byte accounting alone read as clean.
# A FUNCTION, not an inline block: the claim this line makes is the thing that must be
# tested, and an inline banner is only testable by matching the script's source.  The
# weaker true fact is stated ONCE — measured 2026-12-04, the row-2 run printed "readings
# are single-tenant" here and "single-tenancy was not proved" at the save, because
# 3659 MiB was held by an in-flight CI job the census cannot name.  The drain above is
# the term that proves single-tenancy; when it did not settle, the banner says so.
__autotune_census_banner() {
    local count="$1" tenants="$2"
    if [[ "$count" != "0" ]]; then
        warn "baseline: CENSUS — declared tenants resident: ${tenants}"
        warn "baseline: TPS from this run are CONTENDED, not clean-room."
    elif [[ "${AUTOTUNE_DRAIN_UNSETTLED:-0}" == "1" ]]; then
        warn "baseline: CENSUS — no declared tenant resident (${tenants}), but the" \
             "clean-room drain did not settle — single-tenancy was NOT proved"
    else
        warn "baseline: CENSUS — no declared tenant resident (${tenants}); readings are single-tenant"
    fi
}

echo "  ── Preflight: hardware, memory & file layout ──"
if [[ "$_BASELINE_MODE" == "census" ]]; then
    __autotune_census_banner "${_BASELINE_TENANT_COUNT:-0}" "${_BASELINE_TENANTS:-}"
    warn "baseline: ${_BASELINE_HELD} MiB held of ${_BASELINE_CAP} allowed" \
         "(${FREE_VRAM}/${VRAM_TOTAL} MiB gpu free, ${_BASELINE_AS_OF})"
fi

# Refuse before the first spawn if the dxgkrnl ledger is already exhausted.
_cuda_guard_or_exit
# The row names one file; llama.cpp loads the whole shard SET. Summing the set is what
if declare -f __autotune_model_bytes &>/dev/null; then
    MODEL_BYTES=$(__autotune_model_bytes "$MODEL_PATH")
else
    # 11b is mandatory for this script, so reaching here means a partial tree: keep the
    warn "  __autotune_model_bytes is not loaded — sizing on the named file alone (split GGUFs under-count)"
    # swallow-ok: unreadable model file stat leaves MODEL_BYTES at 0 safely checked below
    MODEL_BYTES=$(stat --format=%s "$MODEL_PATH" 2>/dev/null || echo 0)
fi
[[ "$MODEL_BYTES" =~ ^[0-9]+$ ]] || MODEL_BYTES=0
MODEL_MB=$(( MODEL_BYTES / 1048576 ))

# ── What this FILE can do, before a single CUDA cycle is spent (2026-11-18) ──
# A FUNCTION, not a bare block: top-level code between two definitions is attributed to
# the preceding one by the 10.4 counter, and inlining this pushed a 100-line neighbour to
# 103 — a rise about placement, not about a long function.
# (1) MTP.  `--spec-type draft-mtp` drafts from the model's OWN nextn head, so a
#     conversion that dropped those tensors cannot use it at all.  This sweep only ever
#     tried ngram, whose n_min suits repeated text and accepted 0 tokens on chat — while
#     the Qwen3.8 conversions that KEPT the head were never offered it.  Measured here
#     through this tool: the two richardyoung Q8 files carry NO `blk.N.nextn.*`; the
#     Unsloth UD-Q4_K_M and the Q6 abliterated carry four.  Header-only read.
# (2) MoE.  The same probe answers whether expert tensors exist, which keeps the ceiling
#     arithmetic off rows whose bandwidth is their ACTIVE experts, and is the gate a
#     later expert-placement probe will use.
# __autotune_dflash_candidates — fill _DF_CANDS with this row's dflash
# draft candidates in priority order (see the candidate-order comment
# inside).  Extracted from __autotune_file_capabilities so that function
# stays under the 100-line ratchet (10.4) after the quant-strip arm.
__autotune_dflash_candidates() {
    # Candidate order: env override, the row's DECLARED draft (spec_type
    # draft-dflash* + spec_draft_model — Wayne's declared-per-row rule, and
    # the only candidate that names the file exactly), prefix
    # dflash-<stem>*.gguf beside the weights, the same prefix with the
    # weights' quant suffix stripped, then the -LiLiCorr suffix.
    # Name-matched only.  The quant strip is load-bearing: Glimmer
    # Aggressive weights are ...-Aggressive-Q6_K_P.gguf / -Q8_K_P.gguf but
    # the shipped draft is dflash-...-Aggressive-Q8_0.gguf, so the
    # exact-stem glob matched nothing, HAS_DFLASH stayed 0, Phase 5a never
    # offered draft-dflash2 and the save cleared the wired spec fields
    # (rows 2/3, 2026-12-27; dflash had to be restored by hand).
    _DF_CANDS=()
    [[ -n "${LLM_AUTOTUNE_DFLASH_DRAFT_MODEL:-}" ]] && _DF_CANDS+=("$LLM_AUTOTUNE_DFLASH_DRAFT_MODEL")
    if [[ "${_stype:-}" == draft-dflash* && -n "${_sdmodel:-}" ]]
    then
        _DF_CANDS+=("$_sdmodel")
    fi
    if [[ "$file" == *.gguf && -n "${LLAMA_MODEL_DIR:-}" ]]; then
        local _df_dir="${file%/*}"; [[ "$_df_dir" == "$file" ]] && _df_dir="."
        local _df_stem="${file##*/}"; _df_stem="${_df_stem%.gguf}"
        local _df_glob
        for _df_glob in "$LLAMA_MODEL_DIR/$_df_dir/dflash-$_df_stem"*.gguf; do
            [[ -f "$_df_glob" ]] && _DF_CANDS+=("${_df_glob#"$LLAMA_MODEL_DIR"/}")
        done
        if [[ "$_df_stem" =~ ^(.+)-Q[0-9][A-Za-z0-9_]*$ ]]
        then
            local _df_base="${BASH_REMATCH[1]}"
            for _df_glob in "$LLAMA_MODEL_DIR/$_df_dir/dflash-$_df_base"*.gguf; do
                [[ -f "$_df_glob" ]] && _DF_CANDS+=("${_df_glob#"$LLAMA_MODEL_DIR"/}")
            done
        fi
        _DF_CANDS+=("${file%.gguf}-LiLiCorr.gguf")
    fi
}

# __autotune_file_capabilities — probe MTP/dflash/MoE/engram for this row.
__autotune_file_capabilities() {
    HAS_MTP=0
    HAS_MOE=0
    MTP_DRAFT_FILE=""
    MTP_DRAFT_PATH=""
    MTP_DRAFT_NGL=""
    # _sdmodel is the row's declared draft for WHATEVER spec_type the row
    # carries: a draft-dflash2 row's dflash file is not an MTP draft, and
    # feeding it to the MTP arm offered draft-mtp with the wrong file while
    # dflash itself went undiscovered (rows 2/3, 2026-12-27).
    local _cand="${LLM_AUTOTUNE_MTP_DRAFT_MODEL:-}"
    if [[ -z "$_cand" && "${_stype:-}" == "draft-mtp" ]]
    then
        _cand="${_sdmodel:-}"
    fi
    if [[ -z "$_cand" && -n "${LLAMA_MODEL_DIR:-}" && -f "$LLAMA_MODEL_DIR/mtp-${file}" ]]; then
        _cand="mtp-${file}"
    fi
    if [[ "${LLM_AUTOTUNE_MTP:-1}" != "0" && -n "$_cand" ]]; then
        if [[ "$_cand" != /* && -n "${LLAMA_MODEL_DIR:-}" && -f "$LLAMA_MODEL_DIR/$_cand" ]]; then
            MTP_DRAFT_FILE="$_cand"
            MTP_DRAFT_PATH="$LLAMA_MODEL_DIR/$_cand"
            HAS_MTP=1
        elif [[ -f "$_cand" ]]; then
            MTP_DRAFT_FILE="$_cand"
            MTP_DRAFT_PATH="$_cand"
            HAS_MTP=1
        fi
        if (( HAS_MTP == 1 )); then
            if [[ "${_sngl:-}" =~ ^[0-9]+$ ]] && (( _sngl > 0 )); then
                MTP_DRAFT_NGL="$_sngl"
            elif [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]]; then
                MTP_DRAFT_NGL="999"
            else
                MTP_DRAFT_NGL="0"
            fi
        fi
    fi
    # ── dflash: DECLARED per row, matched to the row by NAME (2026-11-23) ────────
    # Wayne's decision: declared per row, matching draft only.  A dflash draft is a
    # SEPARATE GGUF beside the main file, conventionally "<main basename>-LiLiCorr.gguf",
    # held on the DEVICE at --spec-draft-ngl 999 (1.26 GiB for the 120B).  It is offered
    # only where the row's own file has that sidecar -- never to a row that merely has
    # some draft lying around, because the flags change every measurement of that row.
    HAS_DFLASH=0
    DFLASH_DRAFT_PATH=""
    DFLASH_SPEC_TYPE="draft-dflash"
    __autotune_dflash_candidates
    local -a _df_cands=("${_DF_CANDS[@]}")
    local _df_cand _df_path=""
    for _df_cand in "${_df_cands[@]}"; do
        if [[ "$_df_cand" == /* ]]; then
            _df_path="$_df_cand"
        elif [[ -n "${LLAMA_MODEL_DIR:-}" && -f "$LLAMA_MODEL_DIR/$_df_cand" ]]; then
            _df_path="$LLAMA_MODEL_DIR/$_df_cand"
        else
            _df_path=""
        fi
        [[ -n "$_df_path" && -f "$_df_path" ]] && break
        _df_path=""
    done
    if [[ -n "$_df_path" ]]; then
        HAS_DFLASH=1
        DFLASH_DRAFT_PATH="$_df_path"
        case "${_df_path##*/}" in
            dflash-*) DFLASH_SPEC_TYPE="draft-dflash2" ;;
            *) ;; # suffix drafter keeps draft-dflash
        esac
    fi

    local _probe="$_SELF_DIR/gguf_metadata_add.py"
    if [[ ! -f "$_probe" ]]
    then
        # Without the probe neither header feature is claimed; sidecar MTP still stands.
        return 0
    fi
    if [[ "${LLM_AUTOTUNE_MTP:-1}" != "0" ]] && (( HAS_MTP == 0 )) \
        && "$TAC_PYTHON" "$_probe" --src "$MODEL_PATH" --has-tensor-prefix nextn >/dev/null 2>&1
    then
        HAS_MTP=1
    fi
    if "$TAC_PYTHON" "$_probe" --src "$MODEL_PATH" --has-tensor-prefix _exps. >/dev/null 2>&1
    then
        HAS_MOE=1
    fi
    # Engram: the per-layer token-embedding table (~20 GB on Qwen4-35B-A3B) is
    # offloaded to CPU with lazy paging when present — same detection the serve
    # builder runs (11d __llm_engram_detect), so probe and serve agree on whether
    # the table exists at all.
    HAS_ENGRAM=0
    if __llm_engram_detect "$MODEL_PATH"
    then
        HAS_ENGRAM=1
    fi
    return 0
}
# The decode ceiling implied by the file size on this bus.  A dense model streams every
# weight per token, so its tps cannot exceed bandwidth / size however the flags are set:
# rows 8/9 (27 GB) measured 8.3-8.7 tps = ~230 GB/s, against ~273 GB/s of LPDDR5X.  Named
# where the floor verdict is made, so "slow" reads as the hardware, not as a search that
# gave up.  Only meaningful for a DENSE file — see HAS_MOE above.
MEM_BW_GB_S=${LLM_MEM_BW_GB_S:-273}
__autotune_file_capabilities

_ENGRAM_ENABLED=1
case "${LLM_ENGRAM_OFFLOAD:-auto}" in
    0|false|FALSE|no|NO|off|OFF) _ENGRAM_ENABLED=0 ;;
    *) ;;
esac
if [[ "${HAS_ENGRAM:-0}" == "1" && "$_ENGRAM_ENABLED" == "1" ]]
then
    echo "  engram: per-layer token embedding -> CPU (-ot per_layer_token_embd=CPU)"
fi
unset _ENGRAM_ENABLED

# Scale readiness window for large multi-shard models (>40 GiB) when AT_WINDOW_S wasn't pinned.
if [[ -z "${_AT_WINDOW_USER_SET:-}" ]] && (( MODEL_MB >= 40960 )); then
    _scaled_window=$(( 300 + ((MODEL_MB - 40960) / 1024) * 20 ))
    (( _scaled_window > 1500 )) && _scaled_window=1500
    (( _scaled_window > AT_WINDOW_S )) && AT_WINDOW_S="$_scaled_window"
fi

# _detect_mmproj_flag — detect a compatible mmproj*.gguf for VL models.
_detect_mmproj_flag() {
    BENCH_MMPROJ_FLAG=()
    local _mmproj="${LLAMA_MMPROJ:-}" _cand
    if [[ -z "$_mmproj" ]]; then
        # The serve builder's candidate list, in its order: beside the
        # weights and in sibling quant directories, model-named before
        # generic.  Generic-first certified with a different projector
        # than serve launched in a shared directory, and a same-directory
        # search missed a mixed-quant VL pair's projector entirely.
        local -a _mm_ordered=()
        if declare -F __model_mmproj_candidates >/dev/null 2>&1; then
            mapfile -t _mm_ordered < <(__model_mmproj_candidates "$MODEL_PATH")
        else
            for _cand in "$(dirname "$MODEL_PATH")"/*mmproj*.gguf; do
                [[ -f "$_cand" ]] && _mm_ordered+=("$_cand")
            done
        fi
        for _cand in "${_mm_ordered[@]}"; do
            if [[ -f "$_cand" ]] && {
                ! declare -F __model_mmproj_compatible >/dev/null 2>&1 \
                || __model_mmproj_compatible "$MODEL_PATH" "$_cand"
            }; then
                _mmproj="$_cand"
                break
            fi
        done
    fi
    if [[ -n "$_mmproj" && -f "$_mmproj" ]]; then
        BENCH_MMPROJ_FLAG=(--mmproj "$_mmproj")
        if [[ "${LLAMA_IMAGE_MAX_TOKENS:-}" =~ ^[0-9]+$ ]]; then
            BENCH_MMPROJ_FLAG+=(--image-max-tokens "$LLAMA_IMAGE_MAX_TOKENS")
        fi
        echo "  mmproj: $(basename "$_mmproj")"
    fi
}
_detect_mmproj_flag

# __autotune_combos <model_mb> <host_avail_mb> <shared> — Phase 1's starting pairs, HIGHEST
# FIRST (Wayne, 2026-12-13).  A function because the ORDER is the thing to pin: a case can
# call this with a model size and read the list, which a list built inline in a 6,800-line
# script cannot be asked about.
#
# Row 4 (58.0G, certified 42.15 tps at ctx 1,048,576, batch 4096, ubatch 1024) used to probe
# at 1024:256 and read 11.92 tps, then compare that against the certified figure as though
# only the window differed.  4096:1024 leads ONLY where the host has room (>64 GiB, shared
# memory); on a 4 GiB discrete card the same rule leaves this branch's own highest safe pair,
# which is the 1024:256 it has always used.
# __autotune_combos <model_mb> <host_avail_mb> <shared> — Phase 1 candidates, HIGHEST FIRST.
__autotune_combos() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune combos \
        -- "${1:-0}" "${2:-0}" "${3:-0}"
}

# __autotune_anchors <model_mb> <host_avail_mb> <shared> — Phase 2's anchor pairs, HIGHEST FIRST.
__autotune_anchors() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune anchors \
        -- "${1:-0}" "${2:-0}" "${3:-0}"
}

# NAME BOTH POOLS (2026-11-03).  On a discrete card (TAC_HOST_PROFILE_SHARED_MEMORY=0)
# FREE_VRAM is the allocation bound.  On a unified-memory WSL2 host
# (TAC_HOST_PROFILE_SHARED_MEMORY=1), CUDA allocations draw from the guest RAM pool
# (MemAvailable minus LLAMA_FIT_KEEP_RESERVE_MB) even when the Windows dedicated carve
# reported by nvidia-smi is small (e.g. 8192 MiB).
if [[ "${TAC_HOST_RAM_AVAIL_BYTES:-}" =~ ^[0-9]+$ ]] && (( TAC_HOST_RAM_AVAIL_BYTES > 0 ))
then
    _HOST_AVAIL_MB=$(( TAC_HOST_RAM_AVAIL_BYTES / 1048576 ))
else
    # swallow-ok: an unreadable /proc/meminfo is reported by the UNREADABLE branch below
    _HOST_AVAIL_MB=$(awk '/^MemAvailable:/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null)
fi
# MemFree is read WHICHEVER source named MemAvailable: TAC_HOST_RAM_AVAIL_BYTES carries
# only the available figure, so leaving this in the else branch left it unset under `set -u`
# on the ASUS, where the host profile exports that variable (measured 2026-12-23:
# autotune-model.sh:2582: _HOST_FREE_MB: unbound variable).
# swallow-ok: an unreadable /proc/meminfo leaves MemFree empty and the budget line says unknown
_HOST_FREE_MB=$(awk '/^MemFree:/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || true)
[[ "${_HOST_FREE_MB:-}" =~ ^[0-9]+$ ]] || _HOST_FREE_MB="unknown"
EFFECTIVE_POOL_MB=$FREE_VRAM
if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]] && [[ "$_HOST_AVAIL_MB" =~ ^[0-9]+$ ]]
then
    _keep_reserve_mb="${LLAMA_FIT_KEEP_RESERVE_MB:-12288}"
    [[ "$_keep_reserve_mb" =~ ^[0-9]+$ ]] || _keep_reserve_mb=12288
    if (( _HOST_AVAIL_MB > _keep_reserve_mb ))
    then
        _guest_pool_mb=$(( _HOST_AVAIL_MB - _keep_reserve_mb ))
        (( _guest_pool_mb > EFFECTIVE_POOL_MB )) && EFFECTIVE_POOL_MB=$_guest_pool_mb
    fi
fi
BUDGET=$(( EFFECTIVE_POOL_MB - MODEL_MB - 200 ))

# Combos — HIGHEST FIRST, WORKING DOWN (Wayne, 2026-12-13).  Chosen here, after
# _HOST_AVAIL_MB is known, because the top pair is admissible only where the host has room.
mapfile -t COMBOS < <(__autotune_combos "$MODEL_MB" "${_HOST_AVAIL_MB:-0}" \
    "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}")
BENCH_MOE_FLAG=()
if [[ "${LLM_AUTOTUNE_CPU_MOE:-0}" == "1" ]]; then
    BENCH_MOE_FLAG=(--cpu-moe)
elif (( HAS_MOE == 1 )) \
    || { declare -F __llm_arch_is_moe >/dev/null 2>&1 && __llm_arch_is_moe "$_arch"; } \
    || [[ "${_arch,,}" == *moe* ]]; then
    HAS_MOE=1
    if (( MODEL_MB + 200 > EFFECTIVE_POOL_MB )) \
        && (( ${_HOST_AVAIL_MB:-0} == 0 || MODEL_MB <= _HOST_AVAIL_MB )); then
        if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]]; then
            echo "  placement: ${MODEL_MB} MiB MoE exceeds ${EFFECTIVE_POOL_MB} MiB pool" \
                 "(GPU-only policy forbids --cpu-moe)"
        else
            BENCH_MOE_FLAG=(--cpu-moe)
            echo "  placement: ${MODEL_MB} MiB MoE exceeds ${EFFECTIVE_POOL_MB} MiB pool — using --cpu-moe"
        fi
    fi
fi
# ── MoE expert-placement descent (row 4, 2026-11-23) ────────────────────────────
# The placement rule above decides ONCE, from pool arithmetic.  On a discrete card an OOM
# on an MoE row that carries NO expert placement earns -ngl release first, then --n-cpu-moe.
# On shared-memory hosts (TAC_HOST_PROFILE_SHARED_MEMORY=1 / full_only), owner policy forbids
# CPU offload, so OOM descends ctx or fails cleanly instead.
BENCH_N_CPU_MOE=""
# __autotune_oom_remedy <ngl> <moe_flag_count> <has_moe> [shared] — remedy on OOM, or `none`.
# Top-level and pure so a suite can prove the ORDER without launching a 73 GiB model.
function __autotune_oom_remedy() {
    local ngl="${1:-}" moe_flags="${2:-0}" has_moe="${3:-0}"
    local shared="${4:-${TAC_HOST_PROFILE_SHARED_MEMORY:-0}}"
    if [[ "$shared" == "1" ]]; then
        printf 'none\n'
        return 0
    fi
    if [[ "$ngl" != "auto" ]]; then
        printf 'release\n'
        return 0
    fi
    if [[ "$has_moe" == "1" ]] && (( moe_flags == 0 )) && _moe_descent_next >/dev/null; then
        printf 'experts\n'
        return 0
    fi
    printf 'none\n'
}

# _moe_descent_next — the next --n-cpu-moe step, or non-zero when the ladder is spent.
_moe_descent_next() {
    local step
    if [[ -z "$BENCH_N_CPU_MOE" ]]; then
        step=8
    else
        case "$BENCH_N_CPU_MOE" in
            8)  step=16 ;;
            16) step=32 ;;
            32) step=64 ;;
            64) step=999 ;;
            *)  return 1 ;;
        esac
    fi
    printf '%s\n' "$step"
}
if [[ "$_HOST_AVAIL_MB" =~ ^[0-9]+$ ]]; then
    if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]]; then
        echo "  pools: unified ${EFFECTIVE_POOL_MB} MiB (host avail ${_HOST_AVAIL_MB}" \
             "- ${_keep_reserve_mb:-12288} reserve; gpu carve ${VRAM_TOTAL}, free ${FREE_VRAM})" \
             "| model ${MODEL_MB} MiB | kv budget ${BUDGET} MiB"
    else
        echo "  pools: gpu ${VRAM_TOTAL} MiB (free ${FREE_VRAM}) | host avail" \
             "${_HOST_AVAIL_MB} MiB | model ${MODEL_MB} MiB | kv budget ${BUDGET} MiB"
    fi
else
    warn "  pools: gpu ${VRAM_TOTAL} MiB (free ${FREE_VRAM}) | host avail UNREADABLE | model ${MODEL_MB} MiB"
fi

# WHICH THRESHOLDS THIS BOX MEASURED WITH (v216).  Recorded in every row's log so a figure is
# never read against another box's tolerances: the floor, the spread and the spec-gain bound
# are all overridable per host conf (LLM_MIN_TPS, LLM_AUTOTUNE_SPREAD_WARN_PCT,
# LLM_AUTOTUNE_SPEC_MIN_GAIN_PCT), and the grids likewise (LLM_AUTOTUNE_KV_QUANTS,
# LLM_AUTOTUNE_BATCHES/UBATCHES).  A row that certified under one box's thresholds is not
# evidence for the other box, and this line is what makes that visible in the log.
echo "  thresholds: floor ${MIN_TPS:-10} tps | spread ${AUTOTUNE_SPREAD_WARN_PCT:-25}%" \
     "| spec gain ${LLM_AUTOTUNE_SPEC_MIN_GAIN_PCT:-5}% | kv quants ${KV_QUANTS:-?}" \
     "| clock floor ${AUTOTUNE_CLOCK_FLOOR_PCT:-60}% trend ${AUTOTUNE_PLATEAU_TOL_PCT:-10}%"

# SPLIT-GGUF STAGING PREFLIGHT (2026-11-04).  A split model is loaded by staging one
if declare -f __autotune_staged_shard_bytes &>/dev/null \
   && declare -f __autotune_staging_fits &>/dev/null; then
    _staged_bytes=$(__autotune_staged_shard_bytes "$MODEL_PATH")
    [[ "$_staged_bytes" =~ ^[0-9]+$ ]] || _staged_bytes=0
    _staged_mb=$(( _staged_bytes / 1048576 ))
    _staging_margin_mb="${LLM_AUTOTUNE_STAGING_MARGIN_MB:-4096}"
    [[ "$_staging_margin_mb" =~ ^[0-9]+$ ]] || _staging_margin_mb=4096
    if (( _staged_mb > 0 )); then
        echo "  staging: largest shard ${_staged_mb} MiB + ${_staging_margin_mb} MiB margin, host avail ${_HOST_AVAIL_MB:-0} MiB"
        if [[ "$_HOST_AVAIL_MB" =~ ^[0-9]+$ ]] \
           && ! __autotune_staging_fits "$_staged_bytes" \
                "$(( _HOST_AVAIL_MB * 1048576 ))" "$(( _staging_margin_mb * 1048576 ))"; then
            _preflight_refuse insufficient_host_staging 1 \
                "largest shard ${_staged_mb} MiB cannot be staged: MemAvailable ${_HOST_AVAIL_MB} MiB less the ${_staging_margin_mb} MiB margin"
        fi
    fi
fi

if declare -f __kv_mb_per_1k &>/dev/null && declare -f __gguf_metadata &>/dev/null; then
    # Shared function path — architecture-aware estimate
    # swallow-ok: unreadable GGUF header leaves _meta empty and falls back cleanly below
    _meta=$(__gguf_metadata "$MODEL_PATH" 2>/dev/null || true)
    if [[ -n "$_meta" ]]; then
        _n_layers=$(cut -d'|' -f3 <<< "$_meta")
        _native_ctx=$(cut -d'|' -f4 <<< "$_meta")
        _gguf_ftype=$(cut -d'|' -f5 <<< "$_meta")
        # KV geometry (11d v35 fields 6 and 7) — see __kv_mb_per_1k.  Passing it means
        _kv_heads=$(cut -d'|' -f6 <<< "$_meta")
        _kv_dim=$(cut -d'|' -f7 <<< "$_meta")
        _kv_dim_src=$(cut -d'|' -f8 <<< "$_meta")
        _swa_win=$(cut -d'|' -f9 <<< "$_meta")
        _swa_layers=$(cut -d'|' -f10 <<< "$_meta")
        _kv_mb=$(__kv_mb_per_1k "${_n_layers:-0}" "${_kv_heads:-0}" "${_kv_dim:-0}" 1.06 "${_swa_layers:-0}")
        # Say whether the number IS geometry or the fallback constant.  The old line printed
        # "head_dim=0 -> 64.00 MiB/1k" as if derived, then warned it was not (v176).
        _kv_note=""
        if declare -f __kv_geometry_known &>/dev/null \
           && ! __kv_geometry_known "${_kv_heads:-0}" "${_kv_dim:-0}"; then
            _kv_note=" (constant fallback)"
        fi
        _kv_dim_show="${_kv_dim:-0}"
        [[ "$_kv_dim_show" =~ ^[0-9]+$ ]] && (( _kv_dim_show > 0 )) || _kv_dim_show="unknown"
        [[ "${_kv_dim_src:-}" == "derived" && "$_kv_dim_show" != "unknown" ]] \
            && _kv_dim_show="${_kv_dim_show} (derived)"
        echo "  kv geometry: layers=${_n_layers:-0} kv_heads=${_kv_heads:-0}" \
             "head_dim=${_kv_dim_show} -> ${_kv_mb} MiB/1k${_kv_note}"
        # THE PAIR THE CEILING NEEDS, EXPORTED FROM WHERE IT IS DERIVED (v235).  v233 exported
        # 11b's kv_budget_mb local instead; measured 2026-12-15 23:19, the clamp then saw an
        # empty pair, returned 0, and the climb went to ctx 61,440 again — the log carried no
        # "ctx ceiling:" line at all.  11b's figure is a different quantity AND a different
        # code path; BUDGET (pool - model - 200) is the one this preflight prints, and _kv_mb
        # is the geometry beside it, so the clamp now uses exactly the numbers a reader sees.
        __LLM_AUTOTUNE_KV_BUDGET_MB="${BUDGET:-}"
        __LLM_AUTOTUNE_KV_MB_PER_1K="${_kv_mb:-}"
        # Fixed SWA term (v255): the marginal rate above prices only global
        # layers; SWA layers hold window-sized KV whatever ctx is chosen, so
        # the clamp subtracts that fixed MiB from the budget first.
        __LLM_AUTOTUNE_KV_FIXED_MB=0
        if [[ "${_swa_layers:-0}" =~ ^[0-9]+$ && "${_swa_win:-0}" =~ ^[0-9]+$ ]] \
           && (( _swa_layers > 0 && _swa_win > 0 )) && declare -f __kv_mb_at_ctx &>/dev/null; then
            __LLM_AUTOTUNE_KV_FIXED_MB=$(__kv_mb_at_ctx "$_swa_layers" \
                "${_kv_heads:-0}" "${_kv_dim:-0}" 1.06 "$_swa_win" 0 0)
            echo "  kv sliding-window: ${_swa_layers} SWA layers window ${_swa_win}" \
                 "-> fixed ${__LLM_AUTOTUNE_KV_FIXED_MB} MiB + ${_kv_mb} MiB/1k marginal"
        fi
        # BOTH DIRECTIONS OF THE FALLBACK, SAID.  A header without the two keys still gets the
        if [[ -n "$_kv_note" ]]; then
            _kv_missing=""
            [[ "${_kv_heads:-0}" =~ ^[0-9]+$ ]] && (( _kv_heads > 0 )) || _kv_missing="KV heads"
            if ! [[ "${_kv_dim:-0}" =~ ^[0-9]+$ ]] || (( _kv_dim == 0 )); then
                [[ -n "$_kv_missing" ]] && _kv_missing="${_kv_missing} and "
                _kv_missing="${_kv_missing}head dim"
            fi
            warn "  kv geometry: absent from the GGUF header — falling back to the shape-agnostic" \
                 "${_kv_mb} MiB/1k constant (${_kv_missing} unknown for this file)"
        fi
        # THE SECOND BUDGET (card bf92711c).  Everything above prices the probe against the GPU
        if declare -f __autotune_host_weight_bytes &>/dev/null \
           && declare -f __autotune_host_budget_verdict &>/dev/null; then
            _host_weights_bytes=$(__autotune_host_weight_bytes "$MODEL_BYTES" "${_n_layers:-0}" "${BENCH_NGL:-999}")
            [[ "$_host_weights_bytes" =~ ^[0-9]+$ ]] || _host_weights_bytes=0
            _host_need_bytes=$(( _host_weights_bytes + ${_staged_bytes:-0} ))
            _host_need_mb=$(( _host_need_bytes / 1048576 ))
            _host_weights_mb=$(( _host_weights_bytes / 1048576 ))
            _host_factor="${LLM_AUTOTUNE_HOST_FACTOR_PCT:-100}"
            _host_tight="${LLM_AUTOTUNE_HOST_TIGHT_PCT:-75}"
            _host_verdict=$(__autotune_host_budget_verdict "$_host_need_bytes" \
                "$(( ${_HOST_AVAIL_MB:-0} * 1048576 ))" "$_host_factor" "$_host_tight")
            _staging_mb=$(( ${_staged_bytes:-0} / 1048576 ))
            _host_detail="host footprint ${_host_need_mb} MiB (weights ${_host_weights_mb} MiB"
            _host_detail+=" not offloaded at ngl=${BENCH_NGL:-999} + staging ${_staging_mb} MiB)"
            _host_detail+=" exceeds MemAvailable ${_HOST_AVAIL_MB} MiB at the stated factor ${_host_factor}%"
            case "$_host_verdict" in
                refuse)
                    _preflight_refuse insufficient_host_ram 1 "$_host_detail"
                    ;;
                clamp)
                    # Above the tight band but inside the bound: go ahead, ask for the least the
                    _HOST_CTX_CLAMP=1
                    warn "  host budget: footprint ${_host_need_mb} MiB (weights" \
                         "${_host_weights_mb} MiB at ngl=${BENCH_NGL:-999} + staging ${_staging_mb} MiB)" \
                         "is above ${_host_tight}% of MemAvailable ${_HOST_AVAIL_MB} MiB — probing at" \
                         "MIN_CTX; the HOST, not the card, is the binding pool"
                    ;;
                unknown)
                    warn "  host budget: MemAvailable UNREADABLE — no host-side verdict this run" \
                         "(the GPU pool was still measured)"
                    ;;
                *)
                    if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]] && (( _host_need_mb == 0 )); then
                        if (( MODEL_MB <= EFFECTIVE_POOL_MB )); then
                            echo "  host budget: unified memory — ${MODEL_MB} MiB weights in unified pool" \
                                 "(of ${_HOST_AVAIL_MB} MiB host avail, MemFree ${_HOST_FREE_MB} MiB;" \
                                 "cpu-only footprint 0 MiB) — fits"
                        else
                            echo "  host budget: unified memory — ${MODEL_MB} MiB weights exceed" \
                                 "${EFFECTIVE_POOL_MB} MiB reserved pool (${_HOST_AVAIL_MB} MiB host avail;" \
                                 "cpu-only footprint 0 MiB)"
                        fi
                    elif (( _host_need_mb == 0 )); then
                        echo "  host budget: cpu-only footprint 0 MiB vs MemAvailable" \
                             "${_HOST_AVAIL_MB} MiB (all layers on GPU) — fits"
                    else
                        echo "  host budget: footprint ${_host_need_mb} MiB (weights ${_host_weights_mb}" \
                             "MiB + staging ${_staging_mb} MiB) vs MemAvailable ${_HOST_AVAIL_MB} MiB" \
                             "(factor ${_host_factor}%) — fits"
                    fi
                    ;;
            esac
        fi
    else
        _native_ctx=""
        _kv_mb=$(__kv_mb_per_1k "0")
    fi
    if (( BUDGET > 0 )); then
        START_CTX=$(awk -v b="$BUDGET" -v k="$_kv_mb" 'BEGIN{c=int((b/k)*1000); print c<4096?4096:c}')
    else
        START_CTX=$MIN_CTX
    fi
else
    # Standalone fallback: size-class factor heuristic
    _native_ctx=""
    if [[ $MODEL_MB -gt 3000 ]]; then FACTOR=50
    elif [[ $MODEL_MB -gt 2000 ]]; then FACTOR=100
    elif [[ $MODEL_MB -gt 1000 ]]; then FACTOR=500
    else FACTOR=1000; fi
    if [[ $BUDGET -gt 0 ]]; then START_CTX=$(( BUDGET * FACTOR ))
    else START_CTX=$MIN_CTX; fi
fi

START_CTX=$(( (START_CTX / 1024) * 1024 ))
[[ $START_CTX -lt $MIN_CTX ]] && START_CTX=$MIN_CTX
[[ $START_CTX -gt 4194304 ]] && START_CTX=4194304

# Comma-format numbers (standalone helpers — no outer-scope capture)
#
# BOTH GO THROUGH ONE BODY (v196).  `printf "%'d"` honours the `'` flag only in a locale
# that defines a thousands separator, and this box has none — so the format was a no-op
# here and the separators the report's contract asks for were never printed: measured
# 2026-12-10, tests/unit/102-autotune-report-fixes.bats pinned "1,504" against a "1504"
# the box could not produce.  Grouping is now an explicit act in the C locale, so the same
# figure reads the same on either box and under any LC_ALL.
#
# fmtf is SELF-CONTAINED on purpose: the suite extracts one function by name and runs it,
# so a helper beside it would be "command not found" in that harness while working in the
# real script — a difference the test would report and the box would never show.
# fmtf — comma-format a figure that may arrive with a fractional part, truncating it.  A
# prefill rate reaches this script as "1504.5357246183094" from llama.cpp's JSON, and printing
# thirteen decimals in a summary beside a rounded tps made the two numbers read as unrelated.
fmtf() {
    local _v="${1:-0}" _n="" _out="" _chunk=""
    [[ "$_v" =~ ^[0-9]+([.][0-9]+)?$ ]] || { printf '%s' "$_v"; return 0; }
    _n="${_v%%.*}"
    while (( ${#_n} > 3 ))
    do
        _chunk=",${_n: -3}${_chunk}"
        _n="${_n:0:$((${#_n} - 3))}"
    done
    _out="${_n}${_chunk}"
    printf '%s' "$_out"
}
# fmt — the integer form of fmtf, so every figure in the report groups the same way.
fmt() { fmtf "${1:-0}"; }
# fmts — comma-format each "batch:ubatch" combo passed as args.
fmts() {
    local _c _out=""
    for _c in "$@"; do
        _out+="$(fmt "${_c%%:*}"):$(fmt "${_c##*:}") "
    done
    printf '%s' "${_out% }"
}

# ── THE BOX'S SERVING CEILING (2026-11-30, Wayne) ─────────────────────────────
# The KV math above asks "how much window fits in the pool", and on a unified-memory
# host that answer can exceed what a single allocation survives.  Row 4
# (Inkling-2-Mini, 16.4G) served 1,048,576 tokens at 28.80 tps with batch 512/128; the
# same window at 1024/512 asked cudaMalloc for a 101,566 MiB compute buffer and died —
# the batch was too large, not the window (measured 2026-11-25 00:14-00:19).  The
# 262,144 declared from 2026-11-25 was that allocation read as a limit on the window;
# Wayne lifted it on 2026-11-30 ("dont artificially limit LLAMA_MAX_PROBE_CTX").  A
# compute-buffer OOM now retries one smaller batch at the same ctx
# (_bench_ctx_batch_descend), so a batch failure cannot refuse a window.
#
# LLAMA_MAX_PROBE_CTX is a HOST PROFILE fact declared in config/hosts.d/*.conf
# (1048576 on asus-n1n-rtx-spark, 65536 on intel-xe-cuda).  Empty or 0 means no
# declared ceiling.
_MAX_PROBE_CTX="${LLAMA_MAX_PROBE_CTX:-}"
if [[ "$_MAX_PROBE_CTX" =~ ^[0-9]+$ ]] && (( _MAX_PROBE_CTX > 0 )); then
    if (( START_CTX > _MAX_PROBE_CTX )); then
        echo "  ceiling: probe start $(fmt "$START_CTX") -> $(fmt "$_MAX_PROBE_CTX")" \
             "(LLAMA_MAX_PROBE_CTX, this box's probe ceiling)"
        START_CTX=$_MAX_PROBE_CTX
    fi
else
    _MAX_PROBE_CTX=0
fi

# ── FILE-LAYOUT preflight (2026-11-24) ─────────────────────────────────────────
# A file that is SHORT (its header declares more blocks than it carries) or is one
# SHARD of a split model cannot load, and the loader's own message hides both facts:
# it names the first absent tensor ("blk.24.attn_q.weight not found") and leaves the
# operator to conclude that llama.cpp is stale.  Measured on row 4 (Inkling-2-Mini):
# `inkling2.block_count=48` over physical blocks 0..23, where 24 blocks looped over
# [6,18) three times IS the model's 48 cache slots — 734 tensors present, every eighth
# one absent.  __gguf_layout_census is a separate reader (128 MB window) rather than a
# mode on __gguf_metadata, whose 256 KB read every row already pays ~47 ms for.
if declare -f __gguf_layout_census &>/dev/null && declare -f __gguf_layout_verdict &>/dev/null; then
    _layout_row=$(__gguf_layout_census "$MODEL_PATH")
    IFS='|' read -r _l_blocks _l_split _l_maxblk _l_ntensors <<< "$_layout_row"
    # The PATH goes to the verdict: a split whose every part sits beside part 1 is loadable —
    # llama.cpp resolves the set by that naming convention — so only a LONE shard is refused.
    _layout_verdict=$(__gguf_layout_verdict "$_l_blocks" "$_l_split" "$_l_maxblk" "$MODEL_PATH")
    case "$_layout_verdict" in
        short)
            echo "  layout: header declares block_count=${_l_blocks}, highest physical block is" \
                 "${_l_maxblk} — the file is MISSING ITS TAIL (${_l_ntensors} tensors present)"
            _preflight_refuse loader_vintage 1 \
                "the file is SHORT: block_count=${_l_blocks} declared, blocks present" \
                "0..${_l_maxblk} of ${_l_ntensors} tensors. The download is incomplete or a stale" \
                "revision — re-fetch it, and compare its sha256 against the repo's LFS oid first"
            ;;
        split)
            echo "  layout: split.count=${_l_split} — this file is ONE SHARD of a split model"
            _preflight_refuse insufficient_host_staging 1 \
                "the row is shard 1 of ${_l_split}: a shard cannot load alone. Place every" \
                "shard in the store (the staging preflight then prices the largest) or fetch" \
                "the single-file build"
            ;;
        unknown)
            warn "  layout: census UNREADABLE (blocks=${_l_blocks}, split=${_l_split}," \
                 "max_blk=${_l_maxblk}) — no file-layout verdict this run; the first launch decides"
            ;;
        *)
            echo "  layout: ${_l_blocks} blocks, ${_l_ntensors} tensors, split=${_l_split} — one complete model"
            ;;
    esac
fi

# __autotune_ctx_by_kv <budget_mb> <mb_per_1k> — largest ctx the KV budget affords, or 0.
#
# Defined HERE, above the preflight mainline that calls it: the ceiling clamp at ~2212 runs at
# source time, and a helper defined further down would not exist yet (bash resolves a function
# only once its definition has been executed).  The arithmetic is the one the preflight already
# prints, applied to the CEILING as well as the start floor (v233): a 1,840 MiB budget at
# 59.36 MiB/1k affords 31,232 ctx (1840/59.36*1024=31,741 floored to the 512 quantum), while 61,440 needs 3,562 MiB — the row then cannot be held
# on the card and certifies ~6 tps instead of ~50.  0 means the pair could not be priced; every
# unreadable case lands there, so the caller keeps the bounds it was given.
__autotune_ctx_by_kv() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune ctx-by-kv \
        -- "${1:-}" "${2:-}" 512
}

# __autotune_clamp_ctx_by_kv <start> <max> <min> — print "start max min", ceiling-bounded by
# what the KV cache can hold.  A function rather than inline mainline code so a case can
# exercise it; the message goes to stderr so the caller's `read` stays clean.
#
# Nothing is changed when the pair could not be priced (0), when the ceiling already fits, or
# when the ceiling is not above the budget's answer.  The start and the floor follow the
# ceiling down for the same reason MIN_CTX does in __autotune_ctx_bounds: a floor above the
# ceiling is not a floor.
__autotune_clamp_ctx_by_kv() {
    local start="${1:-0}" max="${2:-0}" min="${3:-0}" ceil="" need=""
    local _budget="${__LLM_AUTOTUNE_KV_BUDGET_MB:-}"
    if [[ "$_budget" =~ ^[0-9]+$ && "${__LLM_AUTOTUNE_KV_FIXED_MB:-0}" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
        _budget=$(awk -v b="$_budget" -v f="${__LLM_AUTOTUNE_KV_FIXED_MB}" \
            'BEGIN{ r = b - f; printf "%d", (r > 0 ? r : 0) }')
    fi
    ceil=$(__autotune_ctx_by_kv "$_budget" \
        "${__LLM_AUTOTUNE_KV_MB_PER_1K:-}") || ceil=""
    if [[ "$ceil" =~ ^[0-9]+$ ]] && (( ceil > 0 )) && (( max > ceil )); then
        # NAME THE BUDGET THE DECISION USED (v272).  The comparison runs against `_budget`
        # (the raw KV budget less the fixed SWA term); the message printed the RAW figure, so a
        # Dell row read "needs 1221 MiB at the old ceiling against a 1253 MiB budget" — 1221
        # fits 1253, so the sentence argued against its own clamp.  1221 against the 1224 MiB
        # marginal budget is the arithmetic that actually fired.
        need=$(awk -v k="${__LLM_AUTOTUNE_KV_MB_PER_1K}" -v c="$max" 'BEGIN{printf "%d", k*c/1024}')
        printf '  ctx ceiling: %s -> %s — the KV cache needs %s MiB at the old ceiling' \
            "$(fmt "$max")" "$(fmt "$ceil")" "$need" >&2
        printf ' against a %s MiB marginal budget, so the row would run off the card (v233)\n' \
            "$_budget" >&2
        max=$ceil
        (( start > max )) && start=$max
        (( min > max )) && min=$max
    fi
    printf '%s %s %s\n' "$start" "$max" "$min"
}

# Probe bounds — floor AND ceiling — come from __autotune_ctx_bounds in
if ! declare -f __autotune_ctx_bounds &>/dev/null || ! declare -f __autotune_descent_candidates &>/dev/null; then
    echo "ERROR: __autotune_ctx_bounds / __autotune_descent_candidates are not loaded (scripts/11b-llm-autotune.sh missing?) — refusing to autotune without tested ctx bounds." >&2
    _preflight_refuse missing_dependency 1
fi
read -r START_CTX MAX_CTX MIN_CTX < <(__autotune_ctx_bounds \
    "$START_CTX" "${_native_ctx:-}" "${LLM_AUTOTUNE_VRAM_CAP_MULT:-2}" "$MIN_CTX")

# The ceiling binds the CLIMB too, not only the first probe.  __autotune_ctx_bounds
# derives MAX_CTX from START_CTX x mult and the model's native window — and a 1M native
# window leaves it at the absolute cap.  Without this, the box's ceiling would cap Test 1
# and then let Test 2 climb straight back over it.
if (( _MAX_PROBE_CTX > 0 )) && (( MAX_CTX > _MAX_PROBE_CTX )); then
    MAX_CTX=$_MAX_PROBE_CTX
fi

# THE CEILING IS WHAT THE KV CACHE CAN HOLD (v233).  Measured 2026-12-15 19:15-19:37,
# `model autotune 4` on intel-xe-cuda: the preflight printed "kv budget 1840 MiB" and
# "kv geometry: layers=28 kv_heads=8 head_dim=128 -> 59.36 MiB/1k", and then climbed to
# ctx 61,440 anyway — that pair was used only to raise the START floor.  A q8_0 KV at
# 61,440 costs 3,562 MiB against a 1,840 MiB budget, so the row could not be held on the
# card: it CERTIFIED 6.06 tps, and its descent to 46,080 (2,671 MiB, also over) read 9.44.
# The one ctx that fits — 30,720, at 1,781 MiB — was never measured filled, and its
# empty-cache probe read 49.41 tps.  That is the whole 6-versus-50 gap: not the card, not
# a host clamp, a window the KV cache cannot hold.
read -r START_CTX MAX_CTX MIN_CTX < <(__autotune_clamp_ctx_by_kv "$START_CTX" "$MAX_CTX" "$MIN_CTX")

# The host verdict's clamp lands here, after the bounds: both the start AND the ceiling drop to
if [[ "${_HOST_CTX_CLAMP:-0}" == "1" ]]; then
    START_CTX=$MIN_CTX
    MAX_CTX=$MIN_CTX
fi

# ── 3c: the certification's write gate ──────────────────────────────────────
# __autotune_measurement_verdict <load> <cores> [allow] [force] [psi] [ci] — certification gate verdict.
__autotune_measurement_verdict() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    __AUTOTUNE_VERDICT=""
    __AUTOTUNE_VERDICT_REASON=""
    {
        IFS= read -r __AUTOTUNE_VERDICT
        IFS= read -r __AUTOTUNE_VERDICT_REASON
    } < <(PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune measurement-verdict \
        --psi-max "${LLM_AUTOTUNE_PSI_MAX_PCT:-10}" \
        --load-frac-max "${LLM_AUTOTUNE_LOAD_FRAC_MAX_PCT:-50}" -- \
        "${1:-}" "${2:-}" "${3:-0}" "${4:-0}" "${5:-}" "${6:-}")
    if [[ -z "$__AUTOTUNE_VERDICT" ]]; then
        __AUTOTUNE_VERDICT="refuse"
        __AUTOTUNE_VERDICT_REASON="verdict helper unavailable"
    fi
    echo "$__AUTOTUNE_VERDICT"
    return 0
}

# __autotune_cpu_pressure_pct [file] - `some avg10` from the pressure file, or EMPTY.
# The path is a parameter so a case can hand it a fixture: /proc cannot be written, and
# the old `$(<file 2>/dev/null)` substituted EMPTY for every file (the fast path only
# matches the literal `$(<file)`), which read as "no instrument" on every box.
__autotune_cpu_pressure_pct() {
    local line="" _file="${1:-${TAC_PRESSURE_CPU_FILE:-/proc/pressure/cpu}}"
    # swallow-ok: a kernel without CONFIG_PSI yields nothing, and the caller reads empty as no evidence
    IFS= read -r line < "$_file" 2>/dev/null
    # A line without some/avg10 yields EMPTY — "no instrument", the same reading as an
    [[ "$line" =~ some[[:space:]]+avg10=([0-9]+([.][0-9]+)?) ]] || return 0
    printf '%s' "${BASH_REMATCH[1]}"
}

# __autotune_collapse_verdict <recorded> <measured> — the tps-collapse guard's predicate,
__autotune_collapse_verdict() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune collapse-verdict \
        -- "${1:-}" "${2:-}"
}

# __autotune_row_quick_collapsed <row quick probe> <certified> — the collapse guard's
# ROW-OWN arm, which only applies where the two figures are the same protocol position.
#
# WHY THE POSITION TEST IS HERE AND NOT AT THE CALL SITE (v207, 2026-12-12).  The row's
# `_ROW_BEST_QUICK_TPS` is an EMPTY-CACHE probe from `probe_upward`, taken before the card
# has done the row's work; certification is a FILLED-CACHE 5-sample decode on a card that
# has been under load for minutes.  Comparing them is not a collapse test, and treating it
# as one destroyed the only floor-clearing figure a row produced all day: measured
# 2026-12-12 14:23 on row 3 — descent `3.00 4.01 5.83 7.44 10.93 ✓ floor met at ctx 4,096`,
# then `⚠ tps collapse — certified 10.93 tps vs 34.46 tps earlier in this row` and
# `NOT SAVING this row`.  The 34.46 was an empty-cache probe; the 10.93 was the row's BEST
# measurement, taken at 87% clock.  `record_best`'s own mid-row arm already declines this
# comparison on a discrete card for the same reason (the ngl ladder probes partial offload,
# which is legitimately slower); the save-time arm was never given the same test.
#
# The registry baseline is unaffected: it is a previous CERTIFICATION (filled, this
# protocol), so that arm stays filled-vs-filled and keeps its dxgkrnl duty on a re-tune.
__autotune_row_quick_collapsed() {
    [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]] || return 1
    __autotune_collapse_verdict "${1:-0}" "${2:-0}"
}

# __autotune_recorded_spec_active <spec_type> <spec_n_max> — 0 when the registry
# row's recorded tps was measured WITH spec-decode, so it is not comparable to a
# pre-spec baseline. Measured 2026-12-21 Glimmer: recorded 33.68 was
# draft-dflash2/5; the pre-spec certified baseline 16.27 matched the previous
# run's no-spec 16.50, yet the guard read it as a >=2x collapse and halted
# before the spec sweep — the one stage that could reproduce the recorded
# figure. The previous run never fired it because its recorded row was the
# no-spec 16.31.
__autotune_recorded_spec_active() {
    local _st="${1:-}" _sn="${2:-}"
    [[ -n "$_st" && "$_st" != "off" && "$_st" != "none" && "$_st" != "__CLEAR__" ]] || return 1
    [[ "$_sn" =~ ^[0-9]+$ ]] && (( _sn > 0 ))
}

# __autotune_recorded_collapse_applies <recorded> <measured> <spec_type>
# <spec_n_max> <final_spec_n_max> — 0 when the recorded-collapse verdict may
# halt the row. A spec-recorded figure compared against a figure with no spec
# winner standing (pre-sweep, or sweep rejected/off) is not like-for-like and
# never halts; a spec winner re-judged against the recorded spec figure is.
__autotune_recorded_collapse_applies() {
    __autotune_collapse_verdict "${1:-}" "${2:-}" || return 1
    if __autotune_recorded_spec_active "${3:-}" "${4:-}" && [[ -z "${5:-}" ]]; then
        return 1
    fi
    return 0
}

# __autotune_certified_outranks <meas_state> <recorded_tps> <measured_tps> — 0 when a
# CERTIFIED row's recorded figure is faster than this measurement, i.e. the re-tune found
# no candidate worth replacing it with.  Measured 2026-12-04 on row 5 (73.3 GiB): certified
# 13.57 tps at ctx 40960, batch 4096/4096, this run measured 10.21 at ctx 146432, batch
# 1024/256 — ABOVE the floor, so the all-weights-ceiling stop (gated on tps < MIN_TPS)
# never fired and the walk paid a 16-minute load for 219648 to prove a loss.  The collapse
# guard only sees a >=2x drop, so the ordinary band had no term at all.
# EQUAL is not slower: a re-measure at the same figure may still update the row, and an
# indicative (unverified) figure is not evidence to hold a row against.
__autotune_certified_outranks() {
    local state="${1:-}" recorded="${2:-}" measured="${3:-}"
    [[ "$state" == "certified" ]] || return 1
    [[ "$recorded" =~ ^[0-9]+([.][0-9]+)?$ && "$measured" =~ ^[0-9]+([.][0-9]+)?$ ]] || return 1
    awk -v r="$recorded" -v m="$measured" 'BEGIN{exit !(r > 0 && m > 0 && m < r)}'
}

# __autotune_cert_ctx_comparable <row_b> <row_u> <probe_b> <probe_u> — 0 when a certified
# figure and a fresh probe were taken at the SAME batch/ubatch, so their tps may be compared.
#
# Wayne, 2026-12-13, after row 4: the row was certified 42.15 tps at batch 4096/ubatch 1024,
# the run probed 1024/256, read 11.92, and the ctx climb stopped because the reading was
# "BELOW the certified" — a difference of batch, reported as a difference of window.  A blank
# registry value keeps the old behaviour (comparable), because the row cannot say otherwise
# and withholding the stop there would climb past a genuine decline.
__autotune_cert_ctx_comparable() {
    local _rb="${1:-}" _ru="${2:-}" _pb="${3:-}" _pu="${4:-}"
    [[ -n "$_rb" && -n "$_ru" ]] || return 0
    [[ "$_rb" == "$_pb" && "$_ru" == "$_pu" ]]
}

# __autotune_should_keep_certified_early <p1_outranked> <state> <rec> <best> <mtp> <dflash>
# Returns 0 when Phase 1 already stopped below a certified row, Phase 2 did not beat it,
# and no draft head (MTP/dflash) is present that could lift filled-cache decode above it.
__autotune_should_keep_certified_early() {
    local p1_flag="${1:-0}" state="${2:-}" rec="${3:-}" best="${4:-}"
    local has_mtp="${5:-0}" has_dflash="${6:-0}"
    [[ "$p1_flag" == "1" ]] || return 1
    [[ "$has_mtp" != "1" && "$has_dflash" != "1" ]] || return 1
    __autotune_certified_outranks "$state" "$rec" "$best"
}


# _autotune_depth_confirm_advisory — advisory depth confirmation of the
# top measured combos (v247 wiring, v253 extracted). Called on BOTH the
# early-keep path and after the full-path save: a row that goes through
# Phases 3-6 and saves must get the same record. Never rewrites the
# saved row or its meas_state; provisional/clamped is printed, not averaged.
_autotune_depth_confirm_advisory() {
    if [[ "${LLM_AUTOTUNE_DEPTH_CONFIRM:-1}" != "0" \
        && "${AUTOTUNE_SELFTEST:-0}" != "1" \
        && -n "${MODEL_FILE:-}" \
        && -n "${LLM_STATE_DIR:-}" ]] \
        && declare -F __autotune_depth_confirm_finalists >/dev/null 2>&1 \
        && declare -p COMBO_TPS >/dev/null 2>&1 \
        && (( ${#COMBO_TPS[@]} >= 2 )); then
        local -a _dc_finalists=()
        local _dc_combo _dc_b _dc_u _dc_k _dc_rc=0
        while IFS= read -r _dc_combo; do
            [[ -n "$_dc_combo" ]] || continue
            _dc_b="${_dc_combo%%:*}"; _dc_u="${_dc_combo##*:}"
            _dc_finalists+=("$_dc_combo=-b $_dc_b -ub $_dc_u -ctk ${WIN_KVK:-q8_0} -ctv ${WIN_KVV:-q8_0}")
        done < <(
            for _dc_k in "${!COMBO_TPS[@]}"; do
                printf '%s|%s\n' "${COMBO_TPS[$_dc_k]}" "$_dc_k"
            done | sort -t'|' -k1,1nr | head -n 3 | cut -d'|' -f2
        )
        if (( ${#_dc_finalists[@]} >= 2 )); then
            echo ""
            echo "  ── Depth confirmation (advisory, depths 0/8192) ──"
            AUTOTUNE_DEPTH_CONFIRM_NGL="${WIN_NGL:-}" \
                __autotune_depth_confirm_finalists "${MODEL_PATH:-$MODEL_FILE}" \
                "$LLM_STATE_DIR/autotune-depth-confirm.json" \
                "${_dc_finalists[@]}" >/dev/null || _dc_rc=$?
            if (( _dc_rc == 0 )); then
                echo "  depth-confirm: certified at depth (record: $LLM_STATE_DIR/autotune-depth-confirm.json)"
            elif (( _dc_rc == 130 || _dc_rc == 143 )); then
                echo "  depth-confirm: KILLED (rc=$_dc_rc) — result stays provisional, saved row unchanged"
                echo "    (resume without re-autotune:"
                echo "     .venv/bin/python -m tools.autotune depth-confirm-resume \\"
                echo "       --pending $LLM_STATE_DIR/autotune-depth-confirm.pending.json)"
            elif (( _dc_rc == 3 )); then
                echo "  depth-confirm: PROVISIONAL at depth — see $LLM_STATE_DIR/autotune-depth-confirm.json"
                echo "    (saved row unchanged; depth verdict is advisory, not a demotion)"
            else
                echo "  depth-confirm: could not run (rc=$_dc_rc) — saved row unchanged"
            fi
        fi
    fi
    return 0
}

# _autotune_print_saved_row — print the compact saved= summary line for $MODEL_FILE.
_autotune_print_saved_row() {
    if [[ "${AUTOTUNE_SELFTEST:-0}" != "1" ]] && [[ -r "${LLM_REGISTRY:-}" ]]; then
        awk -F'|' -v f="$MODEL_FILE" '
            $3 == f {
                rp = ($39 == "" ? "none" : $39)
                rln = ($40 == "" ? "none" : $40)
                ms = ($45 == "" ? "?" : $45)
                printf "  saved:   ctx=%s batch=%s/%s parallel=%s tps=%s prefill=%s",
                    $9, $11, $12, $13, $18, $22
                printf " autotuned=%s spec_type=%s spec_n_max=%s spec_accept_len=%s",
                    $19, $28, $30, $33
                printf " workload=%s ttft_ms=%s sampler=%s/%s meas_state=%s\n",
                    $34, $35, rp, rln, ms
            }' "$LLM_REGISTRY"
    fi
}

# ── 1a: the position term ────────────────────────────────────────────────────
AUTOTUNE_DRIFT_WARN_PCT=25

# __autotune_position_drift <p1> <p2> — the probe's OWN formula (cache-ram-probe.sh:512,
__autotune_position_drift() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune position-drift \
        -- "${1:-}" "${2:-}"
    return 0
}

# __autotune_launch_window <base_s> <last_ready_s> [cap_s] — how long THIS launch may
# hold the readiness poll.  stdout: seconds.
#
# Measured 2026-12-03 (autotune-20261203-234423-rows-1_to_17.log): a 73.3 GiB model became
# ready in ~730 s at ctx 12288 and ~850 s at ctx 18432, but the window is sized from the
# FILE alone (300 + (MiB-40960)/1024*20, capped 1500) and read 960 s.  The next rung
# (ctx 24576) and the KV sweep at the already-loaded ctx 18432 both died on that flat 960,
# and the stall chain halted the batch at 20/60 with 44 cycles unspent.  A launch that took
# N seconds earns at least 2N on the next: a bigger ctx and a wider KV both grow the load,
# and a size-derived window turns that growth into a false stall.  A base already wide
# enough is left alone; the cap keeps one wedged launch from paying an unbounded wall
# clock.
__autotune_launch_window() {
    local base="${1:-300}" last="${2:-0}" cap="${3:-1800}" win
    [[ "$base" =~ ^[0-9]+$ ]] || base=300
    [[ "$last" =~ ^[0-9]+$ ]] || last=0
    [[ "$cap" =~ ^[0-9]+$ ]] || cap=1800
    (( base > 0 )) || base=300
    (( cap < base )) && cap=$base
    win=$base
    if (( last > 0 && last * 2 > win )); then win=$(( last * 2 )); fi
    (( win > cap )) && win=$cap
    printf '%s\n' "$win"
}

# __autotune_launch_signature <model> <ctx> <batch> <ubatch> <kv_pair> — the identity a
# stall chain compares.  Two launches are COMPARABLE only when every field that changes
# what the loader must allocate matches: a timeout at a ctx (or a KV dtype) this row has
# never loaded is "needs longer", not evidence the adapter wedged.  MODEL scopes the
# signature so a previous row cannot make a fresh row's first launch look comparable.
__autotune_launch_signature() {
    printf '%s|%s|%s|%s|%s\n' "${1:-?}" "${2:-0}" "${3:-0}" "${4:-0}" "${5:-?}"
}

# __autotune_last_ready_s — the ready time the last successful launch of this row measured.
# stdout: seconds, or 0 before the first success.  Reads the PERSISTED file, because the
# launch that wrote it ran in a $(...) subshell.
__autotune_last_ready_s() {
    local n=0
    # An absent file is the first launch of the row -- 0 is its true reading.
    [[ -r "${_AT_LAST_READY_FILE:-}" ]] && n=$(< "$_AT_LAST_READY_FILE")
    [[ "$n" =~ ^[0-9]+$ ]] || n=0
    printf '%s\n' "$n"
}

# __autotune_launch_prelude <c> <b> <u> <kv_pair> — set the three variables one launch
# needs: the effective window, the ready flag, and the config signature.  Extracted so
# BOTH spawn helpers stay one line shorter than the function-length ratchet's bound.
__autotune_launch_prelude() {
    local c="${1:-0}" b="${2:-0}" u="${3:-0}" kv="${4:-?}" last=0
    if [[ -r "${_AT_LAST_READY_FILE:-}" ]]; then last=$(< "$_AT_LAST_READY_FILE"); fi
    _LAUNCH_WINDOW_S=$(__autotune_launch_window "$AT_WINDOW_S" \
        "${last:-0}" "${LLM_AUTOTUNE_WINDOW_MAX_S:-1800}")
    _BENCH_LAUNCH_READY=0
    _bench_sig=$(__autotune_launch_signature "$MODEL" "$c" "$b" "$u" "$kv")
}

# __autotune_launch_record_ready — a launch became healthy: mark it ready, and PERSIST the
# ready time and config signature.  Persist, not assign: the launch runs in a $(...) subshell
# (see the files' comment).  Extracted so the spawn helpers stay under the function-length
# ratchet's bound.
__autotune_launch_record_ready() {
    _BENCH_LAUNCH_READY=1
    # swallow-ok: an unwritable ready file leaves the next window at its base — the safe side
    printf '%s\n' "$hw" > "$_AT_LAST_READY_FILE" 2>/dev/null
    # swallow-ok: an unwritable signature list makes the next timeout non-comparable — the safe side
    [[ -n "${_bench_sig:-}" ]] && printf '%s\n' "$_bench_sig" >> "$_AT_LOADED_SIGS_FILE" 2>/dev/null
}

# __autotune_capture_cert_spread — snapshot the sample count/spread/list of the measurement
# that just set BEST_TPS.
#
# Measured 2026-12-03 (row 1): the save read /tmp/at-spread-$$ AFTER the position recheck
# had overwritten it, so it recorded p2's set (27.43 31.37 40.25 73.24 50.68, median 40.25)
# beside the p1 tps 30.10 and labelled the result "sample spread".  Two different
# measurements were then judged by one number.  Call this immediately after every
# BEST_TPS assignment that follows a multi-sample bench_ctx; the save reads the snapshot.
# _at_record_python — resolve .venv Python and repo root for tools.autotune_record.
_at_record_python() {
    local _at_root _rec_repo _py=""
    _at_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    _rec_repo="${TAC_HARNESS_ORIG_REPO:-$_at_root}"
    if ! declare -F _tac_python_path >/dev/null 2>&1 && [[ -f "$_rec_repo/tools/python-runtime.sh" ]]; then
        # shellcheck source=../tools/python-runtime.sh
        source "$_rec_repo/tools/python-runtime.sh"
    fi
    if declare -F _tac_python_path >/dev/null 2>&1; then
        _py="$(_tac_python_path "$_rec_repo")" || return 1
    elif [[ -x "$_rec_repo/.venv/bin/python3" ]]; then
        _py="$_rec_repo/.venv/bin/python3"
    else
        return 1
    fi
    printf '%s|%s\n' "$_py" "$_rec_repo"
}

# __autotune_capture_cert_spread — snapshot the sample count/spread/clock/throttle for BEST_TPS.
__autotune_capture_cert_spread() {
    # P1'S EVIDENCE MUST SURVIVE P2 (v262).  The raw sample file is shared:
    # P2's bench truncates it before __autotune_eval_p1_clock judges P1, so
    # P1's scalars were judged on P2's clamp/bus/low-end evidence and the
    # log presented two windows as one (Dell row 10, 2026-12-21).  Snapshot
    # the certifying window's samples beside its scalars, here, where both
    # are captured together.
    rm -f "/tmp/at-clock-raw-p1-$$"
    if [[ -r "/tmp/at-clock-raw-$$" ]]; then
        cp "/tmp/at-clock-raw-$$" "/tmp/at-clock-raw-p1-$$"
    fi
    if declare -F __autotune_read_probe_meta >/dev/null 2>&1; then
        __autotune_read_probe_meta _CERT_SAMPLES_N _CERT_SPREAD_PCT _CERT_SPREAD_VALS \
            _P1_CLOCK_STATE _P1_THROTTLE_SW
        return 0
    fi
    _CERT_SAMPLES_N=5
    if [[ -r "/tmp/at-samples-$$" ]]; then _CERT_SAMPLES_N=$(< "/tmp/at-samples-$$"); fi
    [[ "$_CERT_SAMPLES_N" =~ ^[0-9]+$ ]] || _CERT_SAMPLES_N=5
    _CERT_SPREAD_PCT=""
    if [[ -r "/tmp/at-spread-$$" ]]; then _CERT_SPREAD_PCT=$(< "/tmp/at-spread-$$"); fi
    _CERT_SPREAD_VALS=""
    if [[ -r "/tmp/at-spread-vals-$$" ]]; then _CERT_SPREAD_VALS=$(< "/tmp/at-spread-vals-$$"); fi
    _P1_CLOCK_STATE=""
    if [[ -r "/tmp/at-clock-$$" ]]; then _P1_CLOCK_STATE=$(< "/tmp/at-clock-$$"); fi
    _P1_THROTTLE_SW=0
    _P1_THROTTLE_SHARE=""
    if [[ -r "/tmp/at-throttle-$$" ]]; then
        _p1t_n=0; _p1t_d=0; _p1t_pct=0
        # swallow-ok: an unreadable share leaves 0|0|0, below every bound by construction
        IFS='|' read -r _p1t_n _p1t_d _p1t_pct < "/tmp/at-throttle-$$" || true
        _P1_THROTTLE_SHARE="${_p1t_n:-0}/${_p1t_d:-0} samples (${_p1t_pct:-0}%)"
        if [[ "${_p1t_pct:-0}" =~ ^[0-9]+$ ]] \
            && (( _p1t_pct >= ${LLM_AUTOTUNE_THERMAL_FRACTION_PCT:-50} )); then
            _P1_THROTTLE_SW=1
        fi
    fi
}

# __autotune_read_probe_meta <n_var> <sp_var> <sv_var> <clk_var> <th_var> — snapshot the
# five per-probe metadata files into caller variables before a sibling probe overwrites them.
#
# THE SHARE IS PART OF THE SNAPSHOT (v230).  The flag alone was snapshotted, and the two
# re-certification arms assigned it while leaving _P1_THROTTLE_SHARE at whatever an earlier
# window left.  Measured 2026-12-15 10:41 and 10:55: the log printed "SW Thermal Slowdown held
# for an unknown share of the measurement — above the 50% bound", which is a claim an absent
# figure cannot support.  The string is built here, once, from the same evidence file the
# flag's arithmetic reads, so the two can never disagree about what was judged.
__autotune_read_probe_meta() {
    local __rpm_n="5" __rpm_sp="" __rpm_sv="" __rpm_clk="" __rpm_th="0" __rpm_pair __rpm_py __rpm_repo
    _AUTOTUNE_PROBE_THROTTLE_SHARE=""
    if [[ -r "/tmp/at-throttle-$$" ]]; then
        _rpm0_n=0; _rpm0_d=0; _rpm0_pct=0
        # swallow-ok: an unreadable share leaves 0|0|0, below every bound by construction
        IFS='|' read -r _rpm0_n _rpm0_d _rpm0_pct < "/tmp/at-throttle-$$" || true
        _AUTOTUNE_PROBE_THROTTLE_SHARE="${_rpm0_n:-0}/${_rpm0_d:-0} samples (${_rpm0_pct:-0}%)"
    fi
    if [[ -r "/tmp/at-probe-$$.json" ]] && __rpm_pair="$(_at_record_python)"; then
        __rpm_py="${__rpm_pair%%|*}"
        __rpm_repo="${__rpm_pair#*|}"
        local __rpm_out=""
        local -a __rpm_cmd=(-m tools.autotune_record read-probe --file "/tmp/at-probe-$$.json" --format lines)
        # swallow-ok: malformed or unreadable probe JSON falls back cleanly to raw per-probe files
        if __rpm_out="$(PYTHONPATH="$__rpm_repo" "$__rpm_py" "${__rpm_cmd[@]}" 2>/dev/null)"; then
            {
                IFS= read -r __rpm_n
                IFS= read -r __rpm_sp
                IFS= read -r __rpm_sv
                IFS= read -r __rpm_clk
                IFS= read -r __rpm_th
            } <<< "$__rpm_out"
            [[ "$__rpm_n" =~ ^[0-9]+$ ]] || __rpm_n=5
            [[ "$__rpm_th" == "1" ]] || __rpm_th=0
            printf -v "$1" '%s' "$__rpm_n"
            printf -v "$2" '%s' "$__rpm_sp"
            printf -v "$3" '%s' "$__rpm_sv"
            printf -v "$4" '%s' "$__rpm_clk"
            printf -v "$5" '%s' "$__rpm_th"
            return 0
        fi
    fi
    if [[ -r "/tmp/at-samples-$$" ]]; then __rpm_n=$(< "/tmp/at-samples-$$"); fi
    [[ "$__rpm_n" =~ ^[0-9]+$ ]] || __rpm_n=5
    if [[ -r "/tmp/at-spread-$$" ]]; then __rpm_sp=$(< "/tmp/at-spread-$$"); fi
    if [[ -r "/tmp/at-spread-vals-$$" ]]; then __rpm_sv=$(< "/tmp/at-spread-vals-$$"); fi
    if [[ -r "/tmp/at-clock-$$" ]]; then __rpm_clk=$(< "/tmp/at-clock-$$"); fi
    if [[ -r "/tmp/at-throttle-$$" ]]; then
        _rpm_n=0; _rpm_d=0; _rpm_pct=0
        # swallow-ok: an unreadable share leaves 0|0|0, below every bound by construction
        IFS='|' read -r _rpm_n _rpm_d _rpm_pct < "/tmp/at-throttle-$$" || true
        if [[ "${_rpm_pct:-0}" =~ ^[0-9]+$ ]] \
            && (( _rpm_pct >= ${LLM_AUTOTUNE_THERMAL_FRACTION_PCT:-50} )); then
            __rpm_th=1
        fi
    fi
    printf -v "$1" '%s' "$__rpm_n"
    printf -v "$2" '%s' "$__rpm_sp"
    printf -v "$3" '%s' "$__rpm_sv"
    printf -v "$4" '%s' "$__rpm_clk"
    printf -v "$5" '%s' "$__rpm_th"
}

# __autotune_sample_spread <v1> <v2> ... — "<full> <trimmed>", both as percentages of the
# largest sample.
#
# ONE STRAY SAMPLE DOES NOT DECIDE A ROW (v209, measured 2026-12-13 00:17).  A revised row read
# `samples: 85.29 89.62 84.22 59.08 90.48` — four within 7% of each other and one at 59.08 —
# and (max-min)/max turned that into a 34.70% spread, which stamped INDICATIVE a row whose own
# median was 85.29 against a certified 82.76.  The MEDIAN already ignores one extreme; the
# spread did not, so two statistics disagreed about the same five numbers.
#
# The trimmed figure drops the single low and single high sample, which is what makes it agree
# with the median.  A genuine decline moves two or more ADJACENT samples and survives the trim:
# 85 89 40 42 84 reads 55.06% full and 50.59% trimmed, still far past any tolerance.
# __autotune_sample_spread <values...> — full and 1-low/1-high trimmed spread %.
__autotune_sample_spread() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune sample-spread -- "$@"
}

# __autotune_warm_sampler <smi> <outfile> — sample the card for 25 s, one row every 0.2 s.
#
# THE CLOCK IS SAMPLED WHILE THE DECODE RUNS, NOT AFTER IT RETURNS (v208).  A dedicated card
# drops back to idle within the time curl + nvidia-smi take after the response ends, so a
# post-hoc read reports the wind-down: measured 2026-12-12, five warm-ups all read 780/2100 MHz
# (37%) on a fresh boot while that same row's filled certification reached 1837 MHz (87%), and
# an identical probe on a BUSY lane read 1335-1350 (64%).  The difference was never the card,
# it was when the sample was taken.  Runs alongside the request; the fold takes the maxima.
__autotune_warm_sampler() {
    local _smi="${1:-nvidia-smi}" _out="${2:-}" _until
    [[ -n "$_out" ]] || return 0
    _until=$(( $(date +%s) + 25 ))
    while (( $(date +%s) < _until )); do
        # swallow-ok: an unreadable sample contributes no line; the clock read reports it
        timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "$_smi" >>"$_out" 2>/dev/null \
            --query-gpu=clocks.sm,clocks.max.sm,utilization.gpu,utilization.memory \
            --format=csv,noheader,nounits
        sleep 0.2
    done
}

# __autotune_warm_fold <samples> <pct-var> <sm-var> <util-var> <bus-var> — fold a sample file
# into the window's maxima, writing each through printf -v into the named variable.
__autotune_warm_fold() {
    local _f="${1:-}" _pctvar="${2:-}" _smvar="${3:-}" _utilvar="${4:-}" _busvar="${5:-}"
    local _s="" _m="" _u="" _mu="" _p=0 _pct=0 _sm=0 _util="" _bus=0
    [[ -r "$_f" ]] || return 0
    while IFS=',' read -r _s _m _u _mu; do
        _s="${_s// /}"; _m="${_m// /}"; _u="${_u// /}"; _mu="${_mu// /}"
        [[ "$_s" =~ ^[0-9]+$ && "$_m" =~ ^[0-9]+$ ]] || continue
        (( _m > 0 )) || continue
        _p=$(( _s * 100 / _m ))
        if (( _p > _pct )); then _pct="$_p"; _sm="$_s"; _util="$_u"; fi
        if [[ "$_mu" =~ ^[0-9]+$ ]] && (( _mu > _bus )); then _bus="$_mu"; fi
    done < "$_f"
    [[ -n "$_pctvar" ]] && printf -v "$_pctvar" '%s' "$_pct"
    [[ -n "$_smvar" ]] && printf -v "$_smvar" '%s' "$_sm"
    [[ -n "$_utilvar" ]] && printf -v "$_utilvar" '%s' "$_util"
    [[ -n "$_busvar" ]] && printf -v "$_busvar" '%s' "$_bus"
}

# __autotune_warm_expired <label> <sm> <max> <pct> <peak sm> <peak pct> <gpu util> <bus util>
# <waited> <bus floor> — record and print a warm-up window that expired.
#
# The note is the WARM-UP's own fact, not a verdict on the measurement, and it names BOTH
# utilisations because that is what separates "the decode ran somewhere else" (gpu idle, bus
# idle) from "the card is busy and will not go faster" (gpu busy, bus busy).
__autotune_warm_expired() {
    local label="$1" sm="$2" max="$3" pct="$4" _peak_sm="$5" _peak_pct="$6"
    local _util="$7" _peak_mem_util="$8" waited="$9" mem_floor="${10}"
    if [[ -n "${__AUTOTUNE_WARM_NOTES:-}" ]]; then
        __AUTOTUNE_WARM_NOTES+="; "
    fi
    __AUTOTUNE_WARM_NOTES+="${label} stopped at ${sm}/${max} MHz (${pct}%),"
    __AUTOTUNE_WARM_NOTES+=" peak ${_peak_sm} MHz (${_peak_pct}%),"
    __AUTOTUNE_WARM_NOTES+=" gpu util ${_util}%, bus util ${_peak_mem_util}% after ${waited}s"
    echo "  warm-up ${label}: SM clock ${sm}/${max} MHz (${pct}%), peak ${_peak_sm}/${max} MHz" \
         "(${_peak_pct}%), gpu util ${_util}%, bus util ${_peak_mem_util}% after ${waited}s" \
         "— the decode did not reach ${mem_floor}% memory-bus utilisation before the launch"
}

# __autotune_warm_expired_clock <label> <sm> <max> <pct> <peak sm> <peak pct> <util> <waited>
# <floor> — record and print a window that expired with the BUS SILENT and the clock under its
# floor.  A separate note from __autotune_warm_expired on purpose: that one reports a bus floor
# the decode missed, and on a card whose utilization.memory never leaves 0 there is no bus floor
# to miss — claiming one would send the reader after an instrument that cannot answer (v228).
__autotune_warm_expired_clock() {
    local label="$1" sm="$2" max="$3" pct="$4" _peak_sm="$5" _peak_pct="$6"
    local _util="$7" waited="$8" floor_pct="$9"
    if [[ -n "${__AUTOTUNE_WARM_NOTES:-}" ]]; then
        __AUTOTUNE_WARM_NOTES+="; "
    fi
    __AUTOTUNE_WARM_NOTES+="${label} stopped at ${sm}/${max} MHz (${pct}%),"
    __AUTOTUNE_WARM_NOTES+=" peak ${_peak_sm} MHz (${_peak_pct}%),"
    __AUTOTUNE_WARM_NOTES+=" gpu util ${_util}% after ${waited}s"
    echo "  warm-up ${label}: SM clock ${sm}/${max} MHz (${pct}%), peak ${_peak_sm}/${max} MHz" \
         "(${_peak_pct}%), gpu util ${_util}% after ${waited}s — the clock did not reach the" \
         "${floor_pct}% floor, and utilization.memory never reported above 0% on this card, so" \
         "there is no bus signal to fall back on"
}

# __autotune_warm_card <label> — wait until the decode is actually running on the card, before
# a drift position is measured.
#
# READINESS IS THE BUS, NOT THE SM CLOCK (v212, measured 2026-12-13 07:0x).  With the SM at 49%
# this card read memory 5501/5501 (100% of max), util.gpu 94%, util.mem 62%, 70.5 C, 28 W, P0,
# no throttle bits: decode of a 2 GB model is bandwidth-bound, so the SM has no reason to boost
# and a 60% SM floor expires on every row by construction.  What must be true before a position
# is measured is that the decode REACHED the card, and utilization.memory is what says so.
#
# THE TEST IS ON THE HIGHEST THE CARD HAS SHOWN, NOT ON THE LAST READING (v208).  A single
# instantaneous sample answers "what is the clock now", which is not the question: DVFS peaks
# within a second of the decode and sags while the next request is prepared, so one probe read
# 1335, 1335, 1350 and then 1035, 1072, 637, 465 on one lane (measured 2026-12-12).  The
# readiness question — "is this decode on the card" — is a maximum over the window.
#
# WHY THE EXPIRING NOTE PRINTS BOTH UTILISATIONS: a card reading 37% SM AFTER a decode is doing
# that decode somewhere else (CPU or another device), which is a different fault from a card
# that is busy and cannot boost — measured 2026-12-12 post-boot, every warm-up read 780/2100 MHz
# while that row's certification reached 1837 (87%), and the log could not say which it was.
#
# A CONTINUATION AFTER AN ASSIGNMENT IS A COMMAND, NOT MORE VALUE (2026-12-13).  The note once
# read `__AUTOTUNE_WARM_NOTES+="..." \` newline `" peak ..."`, which bash parses as an
# assignment PREFIX to the command `peak 656 MHz (21%)...`, so the note was never recorded and
# every expiring warm-up printed "command not found".  Three plain appends instead.

# __autotune_warm_signal <peak bus %|""> <peak sm %|""> <floor_pct> <mem_floor_pct> —
# which signal says the decode is on the card: `bus`, `clock`, or `wait` (v228).
#
# A SIGNAL THAT CANNOT ANSWER IS NOT A READINESS TEST.  v212 made readiness the memory bus,
# which is right on a discrete card (a 2 GB decode is bandwidth-bound and may never boost).
# On this box's unified memory `utilization.memory` reads 0 through a decode at 90%
# utilization.gpu (measured 2026-12-15) and the column is absent when the driver omits it, so
# the bus can never answer and every warm-up expired on that floor alone: 2026-12-14
# 22:20-22:24, both attempts stopped at "bus util 0% after 62s/125s" on a card doing 13.6 tps
# — the warm-up was failing a test the instrument could not pass, and its failure then fed the
# clock terms a "cold position" the card had not earned.
#
#   bus    the bus answered at or above the floor: use it (v212's contract).
#   clock  the bus cannot answer but the clock reached the floor: readiness by boost.
#   wait   neither: keep sampling.
__autotune_warm_signal() {
    local _bus="${1:-}" _pct="${2:-}" _floor="${3:-60}" _mem_floor="${4:-50}"
    if [[ "$_bus" =~ ^[0-9]+$ ]] && (( _bus >= _mem_floor )); then
        printf 'bus\n'
        return 0
    fi
    if [[ "$_pct" =~ ^[0-9]+$ ]] && (( _pct >= _floor )); then
        printf 'clock\n'
        return 0
    fi
    printf 'wait\n'
}

# Measured 2026-11-30/12-01: Calme's p1 read 25.47 and 26.30 while p2 read 39.59 and 44.48, so
# the position-drift guard stamped INDICATIVE at 35.67% and 40.87% on a box whose own log said
# "load 2.04 was under 20 cores" (and, on the second run, three clean CI-quiet checks before it
# started).  The warm-up in the launch path sends 8 tokens, or 64 when the card is not yet at
# P0: it ends, the card cools through the ctx walk, and the certification sample is then taken
# on a low SM clock while the p2 sample, arriving minutes later, is taken warm.  A drift bound
# cannot judge two positions measured at different clocks, so each position is now taken only
# after clocks.sm has reached LLM_AUTOTUNE_WARM_FLOOR_PCT of clocks.max.sm.
#
# Returns 0 when the card is at the floor, or when the clock is unreadable (a box that cannot
# report clocks is not made worse by this), and 1 when the floor was never reached inside the
# bounded window — recording the level it stopped at in __AUTOTUNE_WARM_NOTES, so the
# in-window clock verdict can print it beside the term that actually decided the row.
__autotune_warm_card() {
    local label="${1:-warm}"
    local floor_pct="${LLM_AUTOTUNE_WARM_FLOOR_PCT:-60}"
    local mem_floor="${LLM_AUTOTUNE_WARM_MEM_UTIL_PCT:-50}"
    local max_s="${LLM_AUTOTUNE_WARM_MAX_SECONDS:-60}"
    local url="${_BENCH_HEALTH_URL:-http://127.0.0.1:${AUTOTUNE_PORT:-18082}}"
    local _endpoint="$url/v1/chat/completions"
    local _payload='{"messages":[{"role":"user","content":"Warmup"}],"max_tokens":96,"temperature":0}'
    local _smi="${TAC_SMI_BIN:-nvidia-smi}"
    local sm="" max="" pct=0 waited=0 _fail_streak=0 _curl_rc=0 _t0=0 _dt=0
    local _util="" _peak_sm=0 _peak_pct=0 _peak_util="" _mu="" _peak_mem_util=0 _sig=""
    local _sample_f="" _sampler=""
    __AUTOTUNE_WARM_UNREACHABLE=0
    # WHICH SIGNAL DECIDES READINESS IS A LIMITATION OF THE INSTRUMENT (v228).  On a discrete
    # card utilization.memory is a real reading and the decode is bandwidth-bound (v212).  On
    # this box's unified-memory RTX Spark it reads 0 in EVERY sample, including a decode at
    # 90 % utilization.gpu (measured 2026-12-15), so waiting for it expires on every row by
    # construction: measured 2026-12-14 22:20-22:24, both warm-ups stopped at "bus util 0 %
    # after 62 s / 125 s" on a card doing 13.6 tps of real work.  Where the bus cannot report,
    # the clock floor is the readiness signal it already was before v212 — audio invalid
    # samples no longer outrank a signal that can answer.
    while :; do
        # swallow-ok: clocks unreadable is the branch directly below (marker must be adjacent)
        IFS=',' read -r sm max _util _mu < <(timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" 2>/dev/null \
            "$_smi" --query-gpu=clocks.sm,clocks.max.sm,utilization.gpu,utilization.memory \
            --format=csv,noheader,nounits \
            | head -1 | tr -d ' ')
        if ! [[ "$sm" =~ ^[0-9]+$ && "$max" =~ ^[0-9]+$ ]] || (( max <= 0 )); then
            echo "  warm-up ${label}: clocks unreadable — measuring without a clock floor"
            return 0
        fi
        pct=$(( sm * 100 / max ))
        if [[ "$_mu" =~ ^[0-9]+$ ]] && (( _mu > _peak_mem_util )); then
            _peak_mem_util="$_mu"
        fi
        if (( pct > _peak_pct )); then
            _peak_pct="$pct"
            _peak_sm="$sm"
            _peak_util="${_util:-?}"
        fi
        # ONE decision, from the helper, so "the bus cannot answer here" is a stated fact rather
        # than an accident of two hand-copied branches (v228).
        _sig=$(__autotune_warm_signal "${_peak_mem_util:-}" "${_peak_pct:-}" "$floor_pct" "$mem_floor")
        case "$_sig" in
            bus)
                echo "  warm-up ${label}: memory bus ${_peak_mem_util}% busy (floor ${mem_floor}%)," \
                     "SM ${sm}/${max} MHz (${pct}%), peak ${_peak_sm}/${max} MHz (${_peak_pct}%)"
                (( _peak_pct < floor_pct )) \
                    && echo "    SM under the floor: bandwidth-bound, so the bus is the signal (v212)"
                return 0
                ;;
            clock)
                # Compact by default (v238): this printed "— the clock is the signal here" on
                # every warm-up of every bench — four-plus identical clauses per row — which is
                # the kind of repetition that stops a reader seeing the numbers.
                echo "  warm-up ${label}: SM ${_peak_sm}/${max} MHz (${_peak_pct}%) after ${waited}s"
                return 0
                ;;
            *) ;;
        esac
        if (( waited >= max_s )); then
            if [[ "${_peak_mem_util:-0}" =~ ^[0-9]+$ ]] && (( _peak_mem_util == 0 )); then
                __autotune_warm_expired_clock "$label" "$sm" "$max" "$pct" \
                    "$_peak_sm" "$_peak_pct" "${_util:-?}" "$waited" "$floor_pct"
            else
                __autotune_warm_expired "$label" "$sm" "$max" "$pct" \
                    "$_peak_sm" "$_peak_pct" "${_util:-?}" "$_peak_mem_util" "$waited" "$mem_floor"
            fi
            return 1
        fi
        _t0=$(date +%s)
        _curl_rc=0
        _sample_f="/tmp/at-warm-clocks-$$"; : > "$_sample_f"
        __autotune_warm_sampler "$_smi" "$_sample_f" &
        _sampler=$!
        # A failed warm-up request is retried once or aborted as unreachable below.
        curl -fsS --max-time 20 "$_endpoint" -H 'Content-Type: application/json' \
            -d "$_payload" >/dev/null 2>&1 || _curl_rc=$?
        if [[ -n "${_sampler:-}" ]]; then
            # swallow-ok: a short-lived child that exits on its own schedule; already gone is ordinary
            kill "$_sampler" 2>/dev/null
            # swallow-ok: same child, same reason — the reaped status is not examined on purpose
            wait "$_sampler" 2>/dev/null
            _sampler=""
        fi
        __autotune_warm_fold "$_sample_f" _peak_pct _peak_sm _peak_util _peak_mem_util
        rm -f "$_sample_f"
        if (( _curl_rc == 0 )); then
            _fail_streak=0
            _dt=$(( $(date +%s) - _t0 ))
            (( _dt < 1 )) && _dt=1
            waited=$(( waited + _dt ))
        else
            _fail_streak=$(( _fail_streak + 1 ))
            if (( _fail_streak >= 2 )); then
                __AUTOTUNE_WARM_UNREACHABLE=1
                if [[ -n "${__AUTOTUNE_WARM_NOTES:-}" ]]; then
                    __AUTOTUNE_WARM_NOTES+="; "
                fi
                __AUTOTUNE_WARM_NOTES+="${label} aborted: endpoint unreachable after ${waited}s"
                echo "  warm-up ${label}: endpoint unreachable — aborting warm-up (server not listening)"
                return 1
            fi
            sleep 1
            waited=$(( waited + 1 ))
        fi
    done
}

# __autotune_warm_card_twice <label> — warm once, and once more with a doubled bound when
# the first attempt expires below the floor.  Returns 1 only when BOTH expire.
#
# Measured 2026-12-03 (row 1): the single 60 s attempt stopped at 656/3003 MHz (21%), the
# certification then read 30.10 tps against a warm p2 of 40.25, and the position term
# stamped a healthy row INDICATIVE at 25.22% for a clock the warm-up never reached.  A card
# clamped by Modern Standby can need longer than one window to lift; one retry is bounded
# (2x) and converts a false INDICATIVE into a measured row when it works.  The caller
# decides what a double failure means: a cold p1 invalidates the drift anchor; a cold p2
# makes the drift comparison one-sided.
__autotune_warm_card_twice() {
    local label="${1:-warm}" bound
    __AUTOTUNE_WARM_UNREACHABLE=0
    __autotune_warm_card "$label" && return 0
    [[ "${__AUTOTUNE_WARM_UNREACHABLE:-0}" == "1" ]] && return 1
    bound="${LLM_AUTOTUNE_WARM_MAX_SECONDS:-60}"
    [[ "$bound" =~ ^[0-9]+$ ]] || bound=60
    LLM_AUTOTUNE_WARM_MAX_SECONDS="$(( bound * 2 ))" \
        __autotune_warm_card "${label}-retry" && return 0
    return 1
}

# ── 1b: the clock-plateau term ───────────────────────────────────────────────
# A certified tps is only comparable to another row when the card held a steady clock: the
# 2026-11-04 standby measurement swung 3.3x at c=1 and 2.3x at c=16 on clock state alone
# (663-942 MHz asleep vs 2411 awake, identical binary/model/flags).  The position term and
# the SW-thermal bit catch a collapse and a FLAGGED throttle; neither sees a card still
# RAMPING — 2026-11-21 row 8 certified 8.05 tps after a mid-sweep 8.10 -> 3.94 dip that was
# an honest reading of a moving clock.  This term compares the MEDIAN clock of the window's
# first and second half, so oscillation around a plateau (normal under a power limit) passes
# while a monotonic ramp does not; a max-min spread would fail the former, which is every
# healthy run on a laptop.
#
# TWO facts are read from one window, because steadiness and LEVEL fail differently: a card
# clamped by Modern Standby holds a perfectly steady 663-942 MHz and would pass a trend-only
# term while certifying a third of its throughput.  Both thresholds are calibrated from this
# chassis's own clocks.log (3525 loaded samples: util>=50%, pwr>=15W; 30 s cadence, 18 days):
#   level   p50 2385 MHz of 3003 max = 79%, p95 84%, and the standby clamp 22-31%;
#   drift   half-median over 6 loaded samples p50 1.4%, p90 6.6%, p95 9.2%.
# 10% drift is just above normal oscillation at a 3-MINUTE window and looser at this term's
# 2.5 s one; a 60% floor sits at the elbow of the level distribution (3.1% of loaded samples
# fall below it, where 65% demotes 17.9% and 70% demotes 30.1%).
AUTOTUNE_PLATEAU_SAMPLES="${AUTOTUNE_PLATEAU_SAMPLES:-6}"
AUTOTUNE_PLATEAU_INTERVAL_S="${AUTOTUNE_PLATEAU_INTERVAL_S:-0.5}"
AUTOTUNE_PLATEAU_TOL_PCT="${AUTOTUNE_PLATEAU_TOL_PCT:-10}"
AUTOTUNE_CLOCK_FLOOR_PCT="${AUTOTUNE_CLOCK_FLOOR_PCT:-60}"
AUTOTUNE_SPREAD_WARN_PCT="${AUTOTUNE_SPREAD_WARN_PCT:-25}"
# How tight the FIRST position's trimmed spread must be for a row to certify without a second
# position (see _p1_certifies_without_p2).  Stricter than the 25% demotion bound on purpose:
# this is the evidence a row must carry when the comparability check did not run.
AUTOTUNE_P2_STRICT_SPREAD_PCT="${AUTOTUNE_P2_STRICT_SPREAD_PCT:-10}"
# Seconds to wait for the HOST to lift a clamp before re-measuring the second position once.
# 0 restores the refuse-immediately behaviour; the wait is skipped anyway when the CUDA cycle
# budget cannot pay for the extra launch.  300 matches `model bench`'s retry step.
AUTOTUNE_CLAMP_WAIT_SECONDS="${AUTOTUNE_CLAMP_WAIT_SECONDS:-300}"
# Wattage at or below which a MEDIAN power draw counts as clamp evidence (see
# __autotune_clamp_evidence).  0 = OFF, and that is the shared default on purpose: the
# threshold is a per-box measurement (this box: S0ix held 663-942 MHz at ~4 W on 2026-12-08,
# while a loaded CPU-bound row draws 10-16 W on 2026-12-11), and the ASUS GB10 is unified
# memory with different power reporting and no measurement.  A box sets it in its own
# config/hosts.d conf; a box that has not keeps the throttle-bits arm alone.
AUTOTUNE_CLAMP_POWER_W="${AUTOTUNE_CLAMP_POWER_W:-0}"
# How much of the window's SLOW samples must carry the card's own cap bit before it is called a
# clamp (v230).  50 mirrors LLM_AUTOTUNE_THERMAL_FRACTION_PCT, and for the same measured reason:
# a single flagged sample must not condemn a whole row.  Measured 2026-12-15 10:40-11:05 — rows
# 10 and 11 certified 48.02 and 57.66 tps at 68-76% of max clock, then VOIDed as "P1 card
# clamped at 35% of max clock" on ONE 735 MHz sample carrying 0x4 (SW Power Cap), which is a
# 45 W laptop card obeying its own limit mid-decode.  A real Modern Standby clamp holds the
# clock low across the window, so its share sits near 100% and it is still refused.
AUTOTUNE_CLAMP_SHARE_PCT="${AUTOTUNE_CLAMP_SHARE_PCT:-50}"

# __autotune_clock_state <smi> — the two clock facts a certification needs, from ONE window.
# Prints "<half-median drift pct>,<median SM clock as pct of median max>" on stdout.  Exit 0
# when readable, 2 when clocks.sm/clocks.max.sm are not (no driver, or the field is unexposed)
# — a different fact from either a trend or a clamp, so the caller demotes on neither.
__autotune_clock_state() {
    local smi="${1:-nvidia-smi}" n="$AUTOTUNE_PLATEAU_SAMPLES" i value sm maxv half
    local -a _clock_sm=() _clock_max=()
    half=$(( n / 2 ))
    (( half > 0 )) || { printf '0,0'; return 2; }   # 2 = no window to judge from
    for (( i = 0; i < n; i++ )); do
        # swallow-ok: an unreadable clock is reported by the rc-2 branch below, not by the driver's stderr
        value=$("$smi" --query-gpu=clocks.sm,clocks.max.sm --format=csv,noheader,nounits 2>/dev/null \
            | head -1 | tr -d ' ')
        sm="${value%%,*}"; maxv="${value#*,}"
        [[ "$sm" =~ ^[0-9]+$ && "$maxv" =~ ^[0-9]+$ ]] || return 2   # 2 = clocks unreadable
        _clock_sm+=("$sm"); _clock_max+=("$maxv")
        if (( i < n - 1 )); then sleep "$AUTOTUNE_PLATEAU_INTERVAL_S"; fi
    done
    local first second hi drift sm_med max_med pct
    # True median (the middle pair averaged for an even count), matching the statistics the
    # thresholds were calibrated from — a lower-median would read a 6-sample window ~2% low.
    local med_awk='{a[NR]=$1} END{n=NR; print int(n%2 ? a[(n+1)/2] : (a[n/2]+a[n/2+1])/2)}'
    first=$(printf '%s\n' "${_clock_sm[@]:0:half}" | sort -n | awk "$med_awk")
    second=$(printf '%s\n' "${_clock_sm[@]:half}" | sort -n | awk "$med_awk")
    [[ "$first" =~ ^[0-9]+$ && "$second" =~ ^[0-9]+$ ]] || return 2   # 2 = medians unreadable
    hi=$first
    if (( second > hi )); then hi=$second; fi
    drift=0
    if (( hi > 0 )); then drift=$(( (first > second ? first - second : second - first) * 100 / hi )); fi
    sm_med=$(printf '%s\n' "${_clock_sm[@]}" | sort -n | awk "$med_awk")
    max_med=$(printf '%s\n' "${_clock_max[@]}" | sort -n | awk "$med_awk")
    pct=0
    if [[ "$max_med" =~ ^[0-9]+$ ]] && (( max_med > 0 )); then pct=$(( sm_med * 100 / max_med )); fi
    printf '%d,%d' "$drift" "$pct"
}

# __autotune_clock_verdict <drift pct> <pct of max> [clamp evidence] — the certification's
# clock verdict.
# `floor` outranks `trend`: a card at a third of its clock is the more useful fact, and it is
# what the 2026-11-04 standby rows looked like (663-942 MHz, 3.3x slower at c=1).  A floor
# pct of exactly the bound PASSES, as does a drift of exactly the tolerance — the bounds are
# inclusive, so a boundary value never demotes a row on rounding alone.
#
# `floor` now needs the CARD to have reported a clamp (third arg "1", see
# __autotune_clamp_evidence).  A low clock with the card reporting none ("0") is a CPU-bound
# row, not a wired-down one: measured 2026-12-11 on XPS15-9520, a partially-offloaded row at
# 37% of boost max with throttle reasons GpuIdle-only was VOIDed as clamped while the host
# had entered no Modern Standby at all.  An EMPTY/unknown third arg keeps the strict refuse,
# so an unreadable signal can never promote a row — only positive refutation can.
#
# THE TREND TERM IS JUDGED ON THE MEMORY BUS, NOT ON THE SM CLOCK (v212, measured 2026-12-13).
# This card's decode is bandwidth-bound: with the SM at 49% the memory clock read 5501/5501
# MHz (100% of max), util.gpu 94%, util.mem 62%, 70.5 C, 28 W, P0 and throttle reasons 0x0.
# The SM therefore oscillates between ~780 and ~1035 MHz as the kernel mix changes, and a
# half-median over that oscillation reads "47% trend" on a card that is not changing state at
# all.  The fourth arg is the SAME statistic over utilization.memory in the same samples: a
# steady bus means the SM wander is this workload's own DVFS response and the figure stands;
# a bus that itself trends means the work changed and the row is demoted.  An EMPTY/unknown
# fourth arg keeps the strict refuse, on the same principle as the clamp arg.
# __autotune_clock_verdict <drift> <pct_of_max> [clamp] [bus] — ok/floor/trend/unknown.
__autotune_clock_verdict() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune clock-verdict \
        --floor "${AUTOTUNE_CLOCK_FLOOR_PCT:-60}" --tol "${AUTOTUNE_PLATEAU_TOL_PCT:-10}" \
        -- "${1:-}" "${2:-}" "${3:-}" "${4:-}" "${5:-}"
}

# __autotune_window_clock_state — the LOADED clock state of the position just measured.
#   Sets _clock_state ("<drift pct>,<pct of max>") and _clock_rc.  Reads the samples taken
#   DURING the bench (/tmp/at-clock-$$, written by bench_once_multi) and falls back to a bare
#   nvidia-smi read only when no loaded sample exists — an idle read cannot see a clamp.
#   Extracted (v188) because the clamp retry has to re-read exactly the same source after its
#   own re-measure, and two hand-copied parse blocks is how the two drift.
__autotune_window_clock_state() {
    _clock_state=""
    _clock_rc=2
    if [[ -r "/tmp/at-clock-$$" ]]; then
        if IFS=, read -r _cs_d _cs_p _cs_rest < "/tmp/at-clock-$$"; then
            if [[ "${_cs_d:-}" =~ ^[0-9]+$ && "${_cs_p:-}" =~ ^[0-9]+$ ]]; then
                _clock_state="${_cs_d},${_cs_p}"
                _clock_rc=0
            fi
        fi
    fi
    if (( _clock_rc != 0 )); then
        _clock_state=$(__autotune_clock_state "${TAC_SMI_BIN:-nvidia-smi}")
        _clock_rc=$?
    fi
}

# _append_verdict_reason <msg> — record every indicative/refuse reason in __AUTOTUNE_VERDICT_REASON.
_append_verdict_reason() {
    local _r="${1:-}"
    [[ -n "$_r" ]] || return 0
    if [[ -n "${__AUTOTUNE_VERDICT_REASON:-}" ]]; then
        __AUTOTUNE_VERDICT_REASON="${__AUTOTUNE_VERDICT_REASON}; ${_r}"
    else
        __AUTOTUNE_VERDICT_REASON="$_r"
    fi
}

# _bench_clock_sampler <smi> <out_file> — sample clocks, temp, and throttle bitmask under load.
_bench_clock_sampler() {
    local _smi="${1:-nvidia-smi}" _out="${2:-}" _line
    # ONE --query-gpu FLAG, NOT TWO (measured 2026-12-13): a second flag REPLACES the first, so
    # splitting the list that way silently dropped clocks.sm and temperature from every sample.
    local _q="clocks.sm,clocks.max.sm,temperature.gpu,clocks_throttle_reasons.active"
    _q+=",power.draw,utilization.memory,utilization.gpu"
    [[ -n "$_out" ]] || return 0
    : > "$_out"
    # NVML FIRST (v294, supervised v295): under a sustained decode on
    # the Dell nvidia-smi hangs past every timeout and the window
    # captures ~1 idle sample, while NVML answers the same fields
    # loaded.  NO PROBE: v294 probed clock-sample inside the filled
    # window and the probe was killed at 15 s in all three row-12
    # windows (0.32 s idle), so the stream never started.  The caller
    # starts this sampler before the warm card; the stream initialises
    # on an idle card and is supervised here -- an exit-2 stream (NVML
    # absent, ASUS GB10) hands over to the bounded smi loop, appending
    # to the same schema.  TAC_CLOCK_SAMPLER=smi forces the smi loop.
    if [[ "${TAC_CLOCK_SAMPLER:-auto}" != "smi" ]]; then
        local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
        _r="${_r:-$PWD}"
        local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
        local _interval="${AUTOTUNE_PLATEAU_INTERVAL_S:-0.5}"
        [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
        env PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" \
            -m tools.autotune clock-sample-stream \
            --interval "$_interval" >> "$_out" 2>/dev/null & # swallow-ok: stream stderr is not sample data
        local _stream_pid=$!
        # The bench kills this sampler shell; take the stream with it.
        trap 'kill "$_stream_pid" 2>/dev/null; exit 0' TERM INT # swallow-ok: stream may already be gone
        local _stream_rc=0
        wait "$_stream_pid" || _stream_rc=$?
        trap - TERM INT
        # Exit 2 is NVML-unavailable: fall through to the smi loop.
        # Any other exit (killed with the bench, clean end) is final.
        [[ "$_stream_rc" == "2" ]] || return 0
    fi
    while :; do
        # Bound each call: one hung smi ate a whole P1 window on the Dell
        # (2026-12-28, row 12: one sample, clock terms unjudged, then VOID).
        _line=$(timeout -k 2 "${TAC_SMI_TIMEOUT:-5}" "$_smi" \
            --query-gpu="$_q" --format=csv,noheader,nounits \
            2>/dev/null | head -1 | tr -d ' ') # swallow-ok: sampler ignores transient smi miss
        [[ -n "$_line" ]] && printf '%s\n' "$_line" >> "$_out"
        sleep "${AUTOTUNE_PLATEAU_INTERVAL_S:-0.5}"
    done
}

# __autotune_clock_state_from_samples <file> — compute drift,pct_of_max,temp_med,sm_med from CSV rows.
# Prints "<drift>,<pct_of_max>,<temp_med>,<sm_med>" and exits 0 when >=2 valid rows exist, else 2.
__autotune_clock_state_from_samples() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune clock-state -- "${1:-}"
}

# __autotune_clock_throttle_from_samples <file> — print 1 if any sample reports SW thermal slowdown (0x20), else 0.
__autotune_clock_throttle_from_samples() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    # THE SHARE, NOT A BOOLEAN (v224): "throttled|total|pct".  A single flicker of the driver's
    # SW-thermal bit across ~130 samples used to condemn a whole row; the caller compares the
    # percentage against its own bound and can print the share it judged.
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune clock-throttle-share -- "${1:-}"
}

# __autotune_clamp_evidence <raw-samples-file> — did the CARD report a clamp?
#
# A low SM clock is NOT evidence of a clamp.  On a partially-offloaded row the GPU is not
# the binding resource, so DVFS legitimately holds it near idle: measured 2026-12-11 on
# XPS15-9520, ngl=8 of 30 blocks at 780/2100 MHz (37%), throttle reasons 0x1 (GpuIdle
# only), 10-16 W of a 45 W limit, zero Kernel-Power 506 Modern Standby entries in 24 h
# and the keeper's nudge answering rc=0 throughout — and that row was VOIDed as "clamped".
# The gate now refuses only what the card itself reports (Wayne, 2026-12-11).
#
# Evidence, from the sample row's own fields:
#   1. A throttle reason other than GpuIdle (0x1) or DisplayClockSetting (0x100):
#      ApplicationsClocks 0x2, SWPowerCap 0x4, HwSlowdown 0x8, SyncBoost 0x10,
#      SWThermal 0x20, HWThermal 0x40, HwPowerBrake 0x80.
#   2. Optionally, a MEDIAN power draw at or below AUTOTUNE_CLAMP_POWER_W while the clock
#      is low — the S0ix signature the keeper measured on 2026-12-08 (663-942 MHz, ~4 W)
#      against this box's loaded DVFS floor (10-16 W).  Median, so one idle gap between
#      requests cannot declare a clamp.  DISABLED unless a box sets it: the wattage is a
#      per-box measurement, and the ASUS GB10 (unified memory) has none — see
#      config/hosts.d/.  A box that has not measured it keeps the bits-only arm.
#
# Prints 1 when a sample AT THE LOW CLOCK carries that evidence, 0 when the samples are
# readable and none does.  Exits 2 with no output when the file is unreadable or holds no
# sample row, so the caller keeps the STRICT verdict rather than certifying on an absent
# signal.
#
# The reason is read ONLY from samples below the floor, because a bit on a fast sample
# describes a healthy boost, not the clamp being judged: measured 2026-12-11 in this box's
# own keeper log, 0x400 appeared on every 1830-1837 MHz / 29-31 W sample (88% of max) and
# on none of the 780 MHz ones.  Judging the whole window would refuse the row it belongs to.
# __autotune_clamp_evidence <raw-samples-file> [floor_pct] — did the CARD report a clamp?
# __autotune_clamp_evidence <raw-samples-file> [floor_pct] [ask] — did the CARD report a clamp?
__autotune_clamp_evidence() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    # ONE EVIDENCE LINE PER WINDOW (v237).  Measured 2026-12-16 01:41: a window is judged more
    # than once (the clamp question, then the clock verdict), so the CLI's stderr line printed
    # twice with identical numbers — "27 of 91 samples below the floor, 27 of 27 carrying a cap
    # bit" back to back — and a repeated line reads as a second measurement.
    #
    # The caller owns the "already shown" state because THIS function runs inside $( ), so a
    # variable it sets is discarded with the subshell.  Third argument = 1 asks for the pair.
    local _ask=()
    [[ "${3:-}" == "1" ]] && _ask=(--evidence)
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune clamp-evidence \
        "${_ask[@]}" \
        --floor "${2:-${AUTOTUNE_CLOCK_FLOOR_PCT:-60}}" \
        --power-w "${AUTOTUNE_CLAMP_POWER_W:-0}" \
        --share "${AUTOTUNE_CLAMP_SHARE_PCT:-50}" \
        -- "${1:-}"
}

# __autotune_judge_clock <raw-samples-file> <drift pct> <pct of max> — judge one window and
# print the note that must not be silent when a low clock is NOT a clamp.
# Sets _CLOCK_VERDICT (ok/trend/floor/unknown); prints one line to stdout for the log.
# __autotune_bus_trend <raw sample file> — the half-median spread of utilization.memory over
# the samples taken DURING the bench, as a percentage, or empty when the column is absent.
__autotune_bus_trend() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune bus-trend -- "${1:-}"
}

# __autotune_power_trend <raw sample file> — half-median spread of power.draw (v228), the
# trend signal used where the memory bus cannot answer.
__autotune_power_trend() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune power-trend -- "${1:-}"
}

# __autotune_clock_signal <raw sample file> — the per-token draw as a percentage, or the bus
# trend when the bus is readable.  Sets _CLOCK_SIGNAL_KIND (bus|draw) and
# _CLOCK_SIGNAL_VALUE so the caller can say which quantity it judged (v228).
# Call it DIRECTLY, never inside $( ): command substitution runs it in a
# subshell and both variables die there, which is how the judge came to print
# the "memory bus" default for a window the draw arm had judged (v259).
__autotune_clock_signal() {
    _CLOCK_SIGNAL_KIND=""
    _CLOCK_SIGNAL_VALUE=""
    local _bus="" _draw=""
    _bus=$(__autotune_bus_trend "${1:-}") || _bus=""
    if [[ "$_bus" =~ ^[0-9]+$ ]]; then
        _CLOCK_SIGNAL_KIND="bus"
        _CLOCK_SIGNAL_VALUE="$_bus"
        return 0
    fi
    _draw=$(__autotune_power_trend "${1:-}") || _draw=""
    [[ "$_draw" =~ ^[0-9]+$ ]] || return 0
    _CLOCK_SIGNAL_KIND="draw"
    _CLOCK_SIGNAL_VALUE="$_draw"
}

# __autotune_host_power_evidence — record Modern Standby entries, the last transition, and the
# card's lowest wattage in the last 6 h, for a run that needs the WSL restart.  Defect (d),
# measured 2026-12-15: the 2026-12-14 row's halt said "restart WSL" while the actual cause was
# three Modern Standby entries that the log never named.  Every read here is the HOST's and
# optional (no powershell, no Windows, no journal — every reading becomes "unreadable").
# Prints ONE line.  Degrades token by token, never aborting the run: it is evidence, not a gate.
__autotune_host_power_evidence() {
    local _ps="${TAC_POWERSHELL_BIN:-}"
    if [[ -z "$_ps" ]]; then
        if [[ -x /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe ]]; then
            _ps=/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe
        else
            # swallow-ok: no powershell on PATH is a box without the Windows host; "unreadable" is the answer
            _ps="$(command -v powershell.exe 2>/dev/null || true)"
        fi
    fi
    local _s0="unreadable" _last="unreadable" _minw="unreadable" _out="" _rc=0
    if [[ -n "$_ps" ]]; then
        local _q="\$e=@(Get-WinEvent -FilterHashtable @{LogName='System'; Id=506;"
        _q+=" StartTime=(Get-Date).AddHours(-6)} -EA SilentlyContinue);"
        _q+="Write-Output ('S0=' + \$e.Count);"
        _q+="\$x=@(Get-WinEvent -FilterHashtable @{LogName='System'; Id=507;"
        _q+=" ProviderName='Microsoft-Windows-Kernel-Power';"
        _q+=" StartTime=(Get-Date).AddHours(-6)} -EA SilentlyContinue);"
        # 507 is the S0 EXIT; 566 is a session transition and was answering here instead
        # (measured 2026-12-15: "Reason SessionUnlock" reported as the power event).
        _q+="if(\$x.Count -gt 0){\$m=(\$x[0].Message -replace '\s+',' ');"
        _q+="Write-Output ('LAST=' + \$m.Substring(0,[Math]::Min(120,\$m.Length)))}"
        _q+="else{Write-Output 'LAST=none in last 6h'};exit 0"
        # swallow-ok: the host event log is optional evidence; an unreadable one keeps "unreadable"
        _out=$(timeout -k 5 45 "$_ps" -NoProfile -NonInteractive -Command "$_q" 2>/dev/null) || _rc=$?
        if (( _rc != 0 )); then
            warn "  host power: the Windows event log was unreadable (powershell exit ${_rc}) —" \
                 "Modern Standby cannot be ruled out"
        fi
    else
        warn "  host power: no powershell on this box — Modern Standby cannot be ruled out"
    fi
    while IFS= read -r _line; do
        _line="${_line%$'\r'}"  # powershell CRLF: a kept CR overwrites the line head on the terminal (v267)
        case "$_line" in
            S0=[0-9]*) _s0="${_line#S0=}" ;;
            LAST=*) _last="${_line#LAST=}" ;;
            *) ;;  # the boot id and blank lines carry no fact this line reports
        esac
    done <<< "$_out"
    # The card's lowest draw in the same 6 h, from this box's own clocks.log: an idle-clock
    # decode reads 3.35 W where a boosted one reads 30-48 W, so the minimum separates them.
    local _cl="${STANDBY_KEEPER_LOG:-${HOME}/logs/campaign/clocks.log}" _since=""
    # swallow-ok: a date without -d yields an empty window, which skips the draw read rather than guessing
    _since=$(date -u -d '-6 hours' '+%Y-%m-%dT%H:%M' 2>/dev/null) || _since=""
    if [[ -n "$_since" && -r "$_cl" ]]; then
        _minw=$(awk -F',' -v since="$_since" '
            $1 >= since { w = $3 + 0; if (w > 0 && (minw == "" || w < minw)) minw = w }
            # swallow-ok: an unreadable clocks.log IS the answer "unreadable"; the caller prints it
            END { if (minw == "") print "unreadable"; else print minw "W" }' "$_cl" 2>/dev/null) || _minw="unreadable"
    fi
    # THE FACTS ONLY, ONE WRITE (v238).  This used to print its own "host power:" prefix, and two
    # of its three callers capture it with $( ) and add a prefix of their own — so the line read
    # "host power at this window:   host power: S0 entries (6h) 0; …", and when the two halves
    # were flushed separately against the row's own output it appeared as the order-reversed
    # "; unreadable; lowest draw 3.73Whost power: S0 entries (6h) 0" measured 2026-12-16 01:41.
    # A single printf of one argument is one write(), which cannot be split by another writer
    # under PIPE_BUF, and the caller owns the label.
    local _hp_line="S0 entries (6h) ${_s0}; ${_last}; lowest draw ${_minw}"
    printf '%s\n' "$_hp_line"
}

# __autotune_collapse_cause <earlier regime> <later regime> — print clock|degraded|unattributable,
# the COLLAPSE arm's decision for a >=2x ratio between two probes (v228).
#
# This is the arm's whole judgement, and it is a separate command so a case can drive it:
# two same-regime probes may halve (a degradation), two probes in different regimes may not
# be compared at all (a regime change), and an unreadable window claims neither.
__autotune_collapse_cause() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune collapse-cause \
        -- "${1:-}" "${2:-}"
}

# __autotune_probe_regime <low pct> — one probe window's regime (v228): boosted/clamped/unknown.
__autotune_probe_regime() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune probe-regime \
        --floor "${AUTOTUNE_CLOCK_FLOOR_PCT:-60}" -- "${1:-}"
}

# __autotune_judge_clock <raw samples> <sm drift> <pct of max> — set _CLOCK_VERDICT for the
# position just measured, with clamp evidence and the memory-bus trend both read from the same
# in-load samples.
# __autotune_throttle_share_text <raw-samples-file> — "N/M samples (P%)", or empty.
#
# THE EVIDENCE IS RE-DERIVED WHERE IT IS QUOTED (v236).  `_P1_THROTTLE_SHARE` is snapshotted
# from /tmp/at-throttle-$$ beside the flag, but that file is rewritten per bench, so an arm can
# carry a flag whose string was read from a file that no longer held it.  Measured 2026-12-16
# 00:08: row 4 was stamped INDICATIVE on "SW Thermal Slowdown crossed the 50% bound … the sample
# share was not carried over" while the clamp line three rows later read 73 samples from the
# very same window — the figure existed, it just had not travelled.  The raw file belongs to the
# window being judged, so the sentence can always quote it.
__autotune_throttle_share_text() {
    local raw="${1:-}" out="" n="" d="" p=""
    [[ -n "$raw" && -r "$raw" ]] || return 0
    out=$(__autotune_clock_throttle_from_samples "$raw") || return 0
    [[ "$out" =~ ^[0-9]+\|[0-9]+\|[0-9]+$ ]] || return 0
    IFS='|' read -r n d p _ <<< "$out"
    (( d > 0 )) || return 0
    printf '%s/%s samples (%s%%)' "$n" "$d" "$p"
}

# __autotune_p2_thermal_share <raw sample file> — the P2 window's own thermal
# explanation, or empty. Prints the share text only when SW Thermal held at
# or above the bound in THIS window and the host log proves no S0 entries in
# 6 h; standby-ambiguous or unexplained clamps print nothing and still VOID.
__autotune_p2_thermal_share() {
    local _share="" _pct="" _hp=""
    _share=$(__autotune_throttle_share_text "${1:-}") || return 0
    [[ "$_share" =~ \(([0-9]+)%\) ]] || return 0
    _pct="${BASH_REMATCH[1]}"
    (( _pct >= ${LLM_AUTOTUNE_THERMAL_FRACTION_PCT:-50} )) || return 0
    _hp=$(__autotune_host_power_evidence)
    [[ "$_hp" == *"S0 entries (6h) 0;"* ]] || return 0
    printf '%s\n' "$_share"
}

# __autotune_foreign_load <load> <cores> <own_threads> — load minus the
# row's own decode threads, for the p2 contention re-sample. A partial-
# offload row's own threads are half this box, so raw load stamps it
# indicative for measuring itself (Dell row 5, 2026-12-28: 6.70/12).
# Raw load above the core count is saturation and prints unadjusted.
__autotune_foreign_load() {
    awk -v l="${1:-}" -v c="${2:-0}" -v t="${3:-0}" 'BEGIN {
        if (l !~ /^[0-9]+(\.[0-9]+)?$/) { print l; exit }
        if (c + 0 > 0 && l + 0 > c + 0) { printf "%.2f\n", l; exit }
        f = l - t; if (f < 0) f = 0; printf "%.2f\n", f
    }'
}

# __autotune_p1_thermal_door <window label> — if the P1 raw window's own
# sustained SW-thermal share explains the clamp (S0 absence proven), stamp
# thermal-limited and return 0; otherwise return 1 and change nothing.
__autotune_p1_thermal_door() {
    [[ "${_THERMAL_EXPLAINS:-0}" == "1" ]] && return 0
    local _share=""
    _share=$(__autotune_p2_thermal_share "/tmp/at-clock-raw-p1-$$")
    [[ -n "$_share" ]] || return 1
    _THERMAL_EXPLAINS=1
    _THERMAL_PCT="$(printf '%s' "$_share" | sed -n 's/.*(\([0-9][0-9]*\)%).*/\1/p')"
    _THERMAL_TAG="  [thermal-limited ${_THERMAL_PCT}%]"
    [[ "${_meas_state:-}" == "certified" ]] && _meas_state="thermal-limited"
    echo "  SW Thermal Slowdown held for ${_share} of the ${1:-P1} window" \
         "with no S0 entries in 6 h - thermal-limited WITH THAT SHARE" \
         "ATTACHED (not certified-unclamped, not VOID)"
    local _reason="thermal-limited: SW Thermal Slowdown for"
    _reason+=" ${_share} of ${1:-P1} window, no S0 entries in 6h"
    _append_verdict_reason "$_reason"
    return 0
}

# __autotune_clock_low_pct <raw sample file> — the LOW END of the window as a percentage of max
# clock (10th percentile of the sampled SM percentages), or empty when the file is unusable.
#
# WHY THE LOW END AND NOT THE TWO HALVES.  The trend statistic is |m1-m2|/max(m1,m2) of the half
# medians, so two halves at 1,830 and 2,100 MHz read as a 15% "trend" while BOTH are boosted —
# measured 2026-12-14 03:57, which demoted a row holding a clean 33.31 tps figure.  What makes
# two positions incomparable is a change of REGIME, and the question "did any part of the window
# sit below the floor" answers it in one number.  Empty means "cannot tell", and the verdict keeps
# its strict refuse on that.
#
# THE WINDOW, NOT THE FILE (v231).  The awk this replaces took a 10th percentile of every sample
# in the file, and the file spans one bench: idle before the decode, the decode, and the
# ramp-down after the last token.  A percentile is therefore pinned to the row's coldest moment by
# construction — measured 2026-12-15 10:16-11:05, the low end read 35% on ALL THREE rows while
# their own certification windows read 87%, 68% and 68%, so the term could not tell a healthy
# window from a clamped one.  `clock_verdict`'s regime arm (v227) and probe_regime both took that
# same 35% as "the window was already at the floor".  tools/autotune/clocks.py:clock_low_pct now
# drops the samples below the window's own median first, which needs no per-box clock or wattage
# figure and keeps a window that was HELD low reading its true low end.
__autotune_clock_low_pct() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune clock-low \
        --floor "${AUTOTUNE_CLOCK_FLOOR_PCT:-60}" -- "${1:-}"
}

# __autotune_floor_miss_note <ctx_reported> <min_ctx> — the tail of a below-floor line.
#
# ONLY CLAIM "even at min ctx" WHEN IT IS TRUE (v234).  Measured 2026-12-15 19:15, row 4: the
# summary printed "6.06 tps < 10 even at min ctx" for a row whose walk had taken it to 46,080
# and whose own MIN_CTX was 4,096 — so the sentence asserted a floor the search never reached,
# and a reader had no way to tell a row that ran out of windows from one that was simply slow.
# The window it reports is printed either way, so the claim is checkable against the line.
__autotune_floor_miss_note() {
    local ctx="${1:-0}" min="${2:-0}"
    if [[ "$ctx" =~ ^[0-9]+$ ]] && (( ctx > 0 )) \
        && [[ "$min" =~ ^[0-9]+$ ]] && (( ctx > min )); then
        printf ' at ctx %s, the smallest window this search measured, and still above the %s floor' \
            "$(fmt "$ctx")" "$(fmt "$min")"
    else
        printf ' even at min ctx %s' "$(fmt "$min")"
    fi
}

# __autotune_judge_clock <raw sample file> <drift> <pct of max> — set _CLOCK_VERDICT, with
# clamp evidence, the bus trend and the window's low end all read from the same in-load samples.
__autotune_judge_clock() {
    local _jc_raw="${1:-}" _jc_drift="${2:-}" _jc_pct="${3:-}" _jc_ev="" _jc_bus=""
    # NAME THE WINDOW (v262, defect C): every evidence line carries its
    # window label (P1/P2) so mixed windows are visible in the log.
    local _jc_win="${4:-window}"
    _jc_ev=""
    # One evidence line per window (v237): the clamp question and the clock verdict both judge
    # this file, and the state lives HERE because the helper runs inside $( ) and loses it.
    _jc_ev_key="$_jc_raw|${AUTOTUNE_CLOCK_FLOOR_PCT:-60}"
    _jc_ev_ask=""
    if [[ "${_AUTOTUNE_CLAMP_SHOWN:-}" != "$_jc_ev_key" ]]; then
        _jc_ev_ask=1
        _AUTOTUNE_CLAMP_SHOWN="$_jc_ev_key"
    fi
    _jc_ev=$(__autotune_clamp_evidence "$_jc_raw" "" "$_jc_ev_ask") || _jc_ev=""
    __autotune_clock_signal "$_jc_raw"
    _jc_bus="$_CLOCK_SIGNAL_VALUE"
    _jc_low=$(__autotune_clock_low_pct "$_jc_raw") || _jc_low=""
    _CLOCK_VERDICT=$(__autotune_clock_verdict "$_jc_drift" "$_jc_pct" "$_jc_ev" "$_jc_bus" "$_jc_low")
    # A JUDGEMENT THAT DOES NOT NAME ITS EVIDENCE IS A GUESS (v228, defect (d)).  Every verdict
    # that is not plain `ok` now prints the host's own power state beside it, so "the clock
    # moved" and "Windows put the box in Modern Standby" are one reading instead of a post-mortem.
    if [[ "$_CLOCK_VERDICT" != "ok" ]]; then
        printf '  %s window host power: %s\n' "$_jc_win" "$(__autotune_host_power_evidence)"
        printf '  %s window clock: %s; bus trend %s%%; low end %s%% of max\n' "$_jc_win" \
            "${_CLOCK_SIGNAL_KIND:-unreadable}" "${_jc_bus:-unreadable}" "${_jc_low:-unreadable}"
    fi
    if [[ "$_CLOCK_VERDICT" == "ok" && "$_jc_drift" =~ ^[0-9]+$ && "$_jc_bus" =~ ^[0-9]+$ ]] \
        && (( _jc_drift > AUTOTUNE_PLATEAU_TOL_PCT )) && (( _jc_bus <= AUTOTUNE_PLATEAU_TOL_PCT )); then
        echo "  SM clock moved ${_jc_drift}% but the ${_CLOCK_SIGNAL_KIND:-memory bus} held within" \
             "${_jc_bus}% — bandwidth-bound DVFS, so the figure stands (the trend term is on the"
        echo "  ${_CLOCK_SIGNAL_KIND:-bus}, v212/v228)."
    fi
    if [[ "$_CLOCK_VERDICT" == "ok" && "$_jc_pct" =~ ^[0-9]+$ ]] \
        && (( _jc_pct < AUTOTUNE_CLOCK_FLOOR_PCT )) && [[ "$_jc_ev" == "0" ]]; then
        echo "  ${_jc_win} window clock ${_jc_pct}% of max, and the card reports no clamp —"
        echo "  CPU-bound row (not clamped): the low clock is this row's own DVFS response,"
        echo "  so the measurement stands."
    fi
}

# __autotune_eval_p1_clock — enforce clock floor/trend on P1 certification before P2 judge/save.
__autotune_eval_p1_clock() {
    if [[ -z "${_P1_CLOCK_STATE:-}" ]]; then
        # FAIL CLOSED (v273): no p1 clock window is not a clean p1 window.
        _P1_CLK_VERDICT="unknown"
        echo "  P1 SM clock could not be read — stamping this row INDICATIVE"
        _meas_state="indicative"
        _append_verdict_reason "P1 SM clock unreadable (clock terms unjudged)"
        return 0
    fi
    local _p1_drift="" _p1_pct="" _p1_rest="" _p1_verdict="" _p1_wait=0
    local _re_p1="" _re_p2="" _served_p1="" _fd="" _fp=""
    IFS=, read -r _p1_drift _p1_pct _p1_rest <<< "$_P1_CLOCK_STATE"
    __autotune_judge_clock "/tmp/at-clock-raw-p1-$$" "$_p1_drift" "$_p1_pct" "P1"
    _p1_verdict="$_CLOCK_VERDICT"
    # P1's OWN in-window verdict, for the p1-alone decision.  _clk_verdict describes the SECOND
    # position's window, which is the measurement _p1_certifies_without_p2 stands in for when it
    # fails — so judging a p1-alone row on it makes the gate depend on the evidence it exists to
    # replace (v219).
    _P1_CLK_VERDICT="$_p1_verdict"
    if [[ "$_p1_verdict" == "floor" || "$_p1_verdict" == "trend" ]]; then
        # swallow-ok: no thermal share simply leaves the verdict to the arm below
        __autotune_p1_thermal_door "P1" || true
    fi
    case "$_p1_verdict" in
        floor|trend)
            if [[ "${_THERMAL_EXPLAINS:-0}" == "1" ]]; then
                # THE SAME FACT ARRIVES THROUGH A SECOND DOOR (v239).  v238 certified a recorded
                # thermal share and this arm voided the very same window — measured 2026-12-16
                # 14:49, "SW Thermal Slowdown held for 98/100 samples (98%) — certified WITH
                # THAT SHARE ATTACHED" followed three lines later by "VOID: P1 card clamped at
                # 54% of max clock".  A card held at 54% because it is throttling IS the share
                # already recorded, so refusing it here would undo the ruling.  The wait is
                # pointless too: the collapse is inside each decode, so it only costs cycles.
                echo "  P1 read ${_p1_pct}% of max clock, below the ${AUTOTUNE_CLOCK_FLOOR_PCT}%"
                echo "  floor, and the thermal share recorded above accounts for it — the figure"
                echo "  stands thermal-limited with that share attached (v239/v281); no clamp wait."
                _p1_verdict="ok"
                _P1_CLK_VERDICT="ok"
            else
            if [[ "$_p1_verdict" == "floor" ]]; then
                echo "  VOID: P1 card clamped at ${_p1_pct}% of max clock (floor ${AUTOTUNE_CLOCK_FLOOR_PCT}%)"
            else
                # TREND GETS FLOOR'S LIFT PATH (v262, defect A; Wayne's ruling
                # 2026-12-21: re-measure P1 like floor does, never certify
                # from P2).  Trend was irrefutable and terminal; now the
                # same wait re-measures P1 and P2 and the new window judges.
                echo "  P1 clock trend (drift ${_p1_drift}%, ${_p1_pct}% of ceiling) —"
                echo "  re-measuring P1 and P2 after the lift wait, as floor does"
            fi
            _p1_wait="${AUTOTUNE_CLAMP_WAIT_SECONDS:-300}"
            if [[ "$_p1_wait" =~ ^[0-9]+$ ]] && (( _p1_wait > 0 )) && _cuda_budget_has_headroom 2; then
                echo "  waiting ${_p1_wait}s for the host to lift P1 ${_p1_verdict}, then re-measuring P1 and P2"
                sleep "$_p1_wait"
                _P1_WARM_COLD=0
                _apply_win_spec
                _BENCH_WARM_LABEL="p1-lift"
                _re_p1=$(bench_ctx "$BEST_CTX" "$BEST_B" "$BEST_U" 5 "$EFFECTIVE_MMAP" \
                    "$WIN_NGL" "filled" "$WIN_KVK" "$WIN_KVV") || _re_p1=""
                _BENCH_WARM_LABEL=""
                _autotune_absorb_warm_state _P1_WARM_COLD
                _clear_bench_spec
                if [[ -n "$_re_p1" ]] && awk -v a="$_re_p1" 'BEGIN{exit !(a+0 > 0)}'; then
                    BEST_TPS="$_re_p1"
                    _served_p1=""
                    # swallow-ok: served ctx file is optional when re-measuring P1
                    _served_p1=$(cat "/tmp/at-served-ctx-$$" 2>/dev/null || true)
                    # swallow-ok: missing metrics file leaves prefill at previous value
                    IFS='|' read -r _fd _fp _ < "/tmp/at-metrics-$$" 2>/dev/null || true
                    [[ -n "${_fp:-}" ]] && BEST_PREFILL="$_fp"
                    [[ "${_served_p1:-}" =~ ^[0-9]+$ && "$_served_p1" -gt 0 ]] && AUTOTUNE_SERVED_CTX="$_served_p1"
                    __autotune_capture_cert_spread
                fi
                if (( _pos2_skipped == 0 )); then
                    _P2_WARM_COLD=0
                    _apply_win_spec
                    _BENCH_WARM_LABEL="drift-p2"
                    _re_p2=$(bench_ctx "$BEST_CTX" "$BEST_B" "$BEST_U" 5 "$EFFECTIVE_MMAP" \
                        "$WIN_NGL" "filled" "$WIN_KVK" "$WIN_KVV") || _re_p2=""
                    _BENCH_WARM_LABEL=""
                    _autotune_absorb_warm_state _P2_WARM_COLD
                    _clear_bench_spec
                    [[ -n "$_re_p2" ]] && _meas_pos2="$_re_p2"
                    _meas_drift_pct=""
                    [[ -n "${_meas_pos2:-}" ]] \
                        && _meas_drift_pct=$(__autotune_position_drift "${BEST_TPS:-0}" "$_meas_pos2")
                fi
                if [[ -n "${_P1_CLOCK_STATE:-}" ]]; then
                    IFS=, read -r _p1_drift _p1_pct _p1_rest <<< "$_P1_CLOCK_STATE"
                    __autotune_judge_clock "/tmp/at-clock-raw-p1-$$" "$_p1_drift" "$_p1_pct" "P1"
                    _p1_verdict="$_CLOCK_VERDICT"
                    _P1_CLK_VERDICT="$_p1_verdict"
                fi
            fi
            if [[ "$_p1_verdict" == "floor" || "$_p1_verdict" == "trend" ]] \
                && __autotune_p1_thermal_door "re-measured P1"; then
                _p1_verdict="ok"
                _P1_CLK_VERDICT="ok"
            fi
            if [[ "$_p1_verdict" == "trend" ]]; then
                _meas_state="indicative"
                _append_verdict_reason "P1 clock trend (drift ${_p1_drift}%, ${_p1_pct}% of ceiling) after re-measure"
            fi
            if [[ "$_p1_verdict" == "floor" ]]; then
                _append_verdict_reason "P1 SM clock ${_p1_pct}% < ${AUTOTUNE_CLOCK_FLOOR_PCT}% floor (VOID)"
                _PREFLIGHT_STAGE="clock"
                _preflight_refuse card_clamped 1 \
                    "P1 card clamped at ${_p1_pct}% of ceiling (drift ${_p1_drift} MHz)"
            fi
            fi
            ;;
        unknown)
            echo "  P1 SM clock verdict unknown — stamping this row INDICATIVE"
            _meas_state="indicative"
            _append_verdict_reason "P1 SM clock unreadable (clock terms unjudged)"
            ;;
        *) ;;
    esac
}

echo "============================================="
echo ""
echo "  threads=$(fmt "$TUNE_THREADS")  cpu=$(fmt "$CPU_COUNT")"
echo "  combos: $(fmts "${COMBOS[@]}")"
echo "  probe:  start=$(fmt "$START_CTX") min_tps=${MIN_TPS}  workload=${WORKLOAD}"
START_TS=$(date -u '+%H:%M:%S')
echo "  start:  ${START_TS}"
echo ""
START_EPOCH=$(date +%s)
# FOREIGN CPU pressure, read NOW — before any server this run launches exists.  The
START_PSI_PCT=$(__autotune_cpu_pressure_pct)
if [[ "$START_PSI_PCT" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    echo "  psi:    cpu some avg10=${START_PSI_PCT}% before launch (foreign load only)"
fi

LLAMA_BIN="${LLAMA_CUDA_SERVER_BIN:-$HOME/llama.cpp/build-cuda/bin/llama-server}"

# BUILD IDENTITY (card 8d144104, Wayne 2026-11-04: "Bench rows should carry build identity").
LLAMA_BUILD_ID=""
if declare -F __llm_llama_build_id >/dev/null 2>&1; then
    LLAMA_BUILD_ID="$(__llm_llama_build_id "$LLAMA_BIN")"
fi

# ── Workload scoring payload (AUTOTUNE-001) ─────────────────────────────────
__workload_payload_json() {
    local _w="$1" _system=""
    case "$_w" in
        legal)
            _prompt="${PROMPTS_LEGAL[0]:-}"
            ;;
        agentic)
            _prompt="${PROMPTS_AGENTIC[0]:-}"
            ;;
        mix)
            _system="You have tools: search_corpus(query), fetch_document(id), summarize(text). Plan and execute the minimal sequence of tool calls, then return a structured verdict."
            _prompt="${PROMPTS_LEGAL[0]:-} ${PROMPTS_AGENTIC[0]:-}"
            ;;
        chat|*)
            _prompt="${PROMPTS_PHYSICS[0]:-Explain special relativity: time dilation, length contraction, mass-energy equivalence.}"
            ;;
    esac
    "$TAC_PYTHON" - "$_system" "$_prompt" << 'PYEOF'
import json, sys
system, prompt = sys.argv[1], sys.argv[2]
messages = []
if system:
    messages.append({"role": "system", "content": system})
messages.append({"role": "user", "content": prompt})
payload = {"messages": messages, "max_tokens": 256, "temperature": 0}
print(json.dumps(payload))
PYEOF
}
# __workload_prompt_text <chat|legal|agentic|mix> — @stdout the plain prompt
# p1 IS THE MEASUREMENT; p2 IS A COMPARABILITY CHECK (v217, Wayne's decision 2026-12-13).
#
# Across 12 sweeps and 31 completed rows on 2026-12-13 the second position produced no figure
# 113 times out of 113, and each failure threw away a row that had already certified cleanly.
# The mechanism is in the log: p2 is measured minutes after p1 on a card that has since wound
# down (`warm-up drift-p2: SM 390/2100 MHz (18%)` at the read against 1035 for p1), so p2's own
# halves differ by ~51% and the 10% trend term discards it.  A check that fails on EVERY row is
# not measuring the row; it is measuring the box's thermal cycle.
#
# So a row may certify on p1 alone when p1 is CLEAN: its trimmed spread within
# AUTOTUNE_P2_STRICT_SPREAD_PCT (default 10, tighter than the 25% demotion bound), its in-window
# clock verdict `ok`, and its rate at or above the floor.  Anything weaker keeps the p2
# requirement — that is exactly the case the check was built for.  The p2 failure is still
# recorded in the verdict reason, so the instrument's own behaviour stays visible.
#
# NOTE the absence of _P1_WARM_COLD from this test on purpose: the warm-up's SM floor is 60% of
# a clock this bandwidth-bound workload never reaches (v212), so treating an expired warm-up as
# disqualifying would re-block every row.  The in-window verdict is the authority, as the code
# above already says.
_p1_certifies_without_p2() {
    local _s="${_CERT_SPREAD_PCT:-}"
    [[ "$_s" =~ ^[0-9]+([.][0-9]+)?$ ]] || return 1
    awk -v s="$_s" -v w="${AUTOTUNE_P2_STRICT_SPREAD_PCT:-10}" 'BEGIN{exit !(s + 0 <= w + 0)}' || return 1
    # THE CLOCK TERM IS P1'S OWN WINDOW (v219).  It read _clk_verdict, which
    # __autotune_window_clock_state fills from the SECOND position's samples — so a p1-alone
    # row needed the very measurement this function stands in for to have been stable.
    # Measured 2026-12-13: p2 produced no figure 113 times out of 113 after the card wound
    # down, its window trended, and every row that reached this gate was refused by it.
    [[ "${_P1_CLK_VERDICT:-}" == "ok" ]] || return 1
    awk -v t="${BEST_TPS:-0}" -v f="${MIN_TPS:-10}" 'BEGIN{exit !(t + 0 >= f + 0)}' || return 1
    return 0
}

# ngram speculative decoding drafts by copying a span that ALREADY appears in the context, so a
# prompt with no repetition cannot accept a draft at all.  Measured 2026-12-13 on the chat prompt:
# blocks 4 and 8 both returned `accept len 0, rate 0` and were rejected — two launches to learn
# what the prompt text says outright.  Word-normalised (punctuation split, case folded) so a
# repeated clause still counts when its punctuation differs.
# __prompt_has_repeat <text> — 0 when the text contains a repeated 4-word span, else 1.
__prompt_has_repeat() {
    printf '%s\n' "${1:-}" | tr -cs '[:alnum:]' '\n' | awk '
        NF { w[++n] = tolower($1) }
        END {
            if (n < 8) exit 1
            for (i = 1; i + 3 <= n; i++) {
                k = w[i] " " w[i+1] " " w[i+2] " " w[i+3]
                if (k in seen) { found = 1; break }
                seen[k] = 1
            }
            exit(found ? 0 : 1)
        }'
}

# __workload_prompt_text <chat|legal|agentic|mix> — @stdout the plain prompt text of a workload,
# which is both the scoring payload's source and what __prompt_has_repeat examines.
__workload_prompt_text() {
    case "$1" in
        legal)   printf '%s\n' "${PROMPTS_LEGAL[0]:-}" ;;
        agentic) printf '%s\n' "${PROMPTS_AGENTIC[0]:-}" ;;
        mix)     printf '%s\n' "${PROMPTS_LEGAL[0]:-} ${PROMPTS_AGENTIC[0]:-}" ;;
        chat|*)  printf '%s\n' "${PROMPTS_PHYSICS[0]:-Explain special relativity: time dilation, length contraction, mass-energy equivalence.}" ;;
    esac
}

PAYLOAD_FILE="/tmp/autotune-payload-${MODEL}.json"
__workload_payload_json "$WORKLOAD" > "$PAYLOAD_FILE"

# Filled-cache payload generator — pre-fills the KV cache with a long prompt
gen_fill_payload() {
    local _ctx="$1" _out="$2"
    local _fill_tokens _source
    _fill_tokens=$(awk -v c="$_ctx" -v r="$FILL_RATIO" 'BEGIN{printf "%d", c*r}')
    [[ $_fill_tokens -gt $FILL_MAX_TOKENS ]] && _fill_tokens=$FILL_MAX_TOKENS
    [[ $_fill_tokens -lt $FILL_MIN_TOKENS ]] && _fill_tokens=$FILL_MIN_TOKENS
    if [[ "${BENCH_NGL:-999}" == "0" ]]; then
        local _cpu_cap=8192
        [[ $_fill_tokens -gt $_cpu_cap ]] && _fill_tokens=$_cpu_cap
    fi
    _source="$(__workload_prompt_text "$WORKLOAD")"
    "$TAC_PYTHON" - "$_fill_tokens" "$_out" "$_source" << 'PYEOF'
import json, sys
tokens = int(sys.argv[1])
out = sys.argv[2]
source = sys.argv[3]
count = tokens * 4 // max(1, len(source)) + 1
content = (source * count)[: tokens * 5]
payload = {
    "messages": [{"role": "user", "content": content}],
    "max_tokens": 256,
    "temperature": 0,
}
with open(out, "w") as f:
    json.dump(payload, f)
PYEOF
}

# Fast-reject payload generator — a SMALL prefill (2048 tokens) + tiny decode
gen_fast_fill_payload() {
    local _out="$1"
    local _source; _source="$(__workload_prompt_text "$WORKLOAD")"
    "$TAC_PYTHON" - "$_out" "$_source" << 'PYEOF'
import json, sys
out = sys.argv[1]
source = sys.argv[2]
tokens = 2048
count = tokens * 4 // max(1, len(source)) + 1
content = (source * count)[: tokens * 5]
payload = {
    "messages": [{"role": "user", "content": content}],
    "max_tokens": 32,
    "temperature": 0,
}
with open(out, "w") as f:
    json.dump(payload, f)
PYEOF
}

# Helpers

# Shared cleanup — kills llama-server, stale processes, and forces WSL2
cleanup_gpu() {
    local max_retries="${1:-1}"
    local attempt=0
    while [[ $attempt -lt $max_retries ]]; do
        if [[ -z "${TAC_TEST_TMPDIR:-}" ]]; then
            # CUDA-scoped llama kill — never the Xe fleet / persistent units.
            if declare -f __llm_kill_cuda_llama_servers &>/dev/null; then
                # swallow-ok: best-effort CUDA cleanup inside port-release loop
                __llm_kill_cuda_llama_servers || true
            fi
            sleep 1
            if declare -f __gpu_clear_stale_processes &>/dev/null; then
                __gpu_clear_stale_processes
            fi

            # WSL2 ghost-VRAM workaround: kill nvidia-smi to recycle the CUDA
            # swallow-ok: no orphaned nvidia-smi processes left to SIGKILL
            pkill -9 -u "$(id -un)" -x nvidia-smi 2>/dev/null || true
            sleep 1
            # swallow-ok: sync during GPU cleanup is best-effort
            sync 2>/dev/null || true
            if [[ -w /proc/sys/vm/drop_caches ]]; then
                # swallow-ok: drop_caches write may be denied by container policy
                echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true
            fi
            local -a _cu_smi=(timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" nvidia-smi)
            _cu_smi+=(--query-gpu=memory.used "--format=csv,noheader,nounits")
            # swallow-ok: ghost-VRAM probe kick ignores transient smi failure
            "${_cu_smi[@]}" >/dev/null 2>&1 || true
            # swallow-ok: no surviving nvidia-smi process after cleanup kick
            pkill -9 -u "$(id -un)" -x nvidia-smi 2>/dev/null || true
            sleep 1
        fi

        local waited=0
    local cleanup_port="${AUTOTUNE_PORT:-18082}"
        while [[ $waited -lt 20 ]]; do
            # swallow-ok: failed ss probe treats port as occupied and keeps waiting
            if ! ss -ltn 2>/dev/null | awk '{print $4}' | grep -Eq "(^|:)$cleanup_port\$"; then
                # Card cleared and port free: a quiescent drift sample (v283).
                if declare -f __autotune_record_quiescent_free >/dev/null 2>&1; then
                    __autotune_record_quiescent_free
                fi
                return 0
            fi
            sleep 1; waited=$((waited + 1))
        done

        attempt=$((attempt + 1))
        [[ $attempt -lt $max_retries ]] && sleep 2
    done
    echo "ERROR: Port $cleanup_port still occupied after ${max_retries} cleanup attempts" >&2
    return 1
}

# _bench_stop <pid> — graceful llama-server shutdown (WSL2 dxgkrnl leak fix).
_bench_stop() {
    local _p="$1" _w=0
    [[ "$_p" =~ ^[0-9]+$ ]] || return 0
    # swallow-ok: server pid may exit concurrently before SIGTERM
    kill "$_p" 2>/dev/null || true
    while [[ $_w -lt 15 ]]; do
        # swallow-ok: non-zero kill -0 means server pid exited cleanly
        kill -0 "$_p" 2>/dev/null || return 0
        sleep 1; _w=$((_w + 1))
    done
    # swallow-ok: server pid may exit during grace wait before SIGKILL
    kill -9 "$_p" 2>/dev/null || true
}

# _bench_stop_unknown — the stop action for a death with NEITHER an OOM witness NOR a load
_bench_stop_unknown() {
    warn "  no OOM evidence and no load-failure signature — stopping this row (no descent, no FA retry)"
    _bench_stop "${_BENCH_PID:-}"
    _bench_record_failure "$c" "$b" "$u" "$effective_ngl" "$kv_k/$kv_v" "loader_crash_unknown"
    echo "0|0|loader_crash_unknown" > "/tmp/at-metrics-$$"
    _BENCH_FAIL_TYPE="loader_crash_unknown"
}

# _sampler_registry_key <model path> — the value the registry's `file` column holds for
# THIS model, which is what __llm_registry_field matches on (11a:225 compares $3 with
# `==`).  MODEL_PATH is built as "$LLAMA_MODEL_DIR/$file" (this file, :527) and `file`
# carries sub-directories, so the basename this used to pass matched no row at all:
# every probe launched WITHOUT the row's --repeat-penalty/--repeat-last-n while the
# serve path applied them, and the run reported the columns as "blank".  Measured
# 2026-12-08: autotune-20261208-101553 logged "columns 39/40 blank — llama.cpp defaults
# apply" at :66 and saved sampler=1.1/256 at :145, so the certified 50.32 tps was taken
# under a sampler the served lane never uses.
# @returns the registry key on stdout (the input unchanged when it is not under the dir).
_sampler_registry_key() {
    local _p="${1:-}"
    if [[ -n "${LLAMA_MODEL_DIR:-}" && "$_p" == "$LLAMA_MODEL_DIR"/* ]]
    then
        printf '%s\n' "${_p#"$LLAMA_MODEL_DIR"/}"
    else
        printf '%s\n' "$_p"
    fi
}

# _sampler_args <model path> — the row's decode-sampler flags, one argv word per line.
# Prints nothing (and returns 0) when the row carries no policy, so a caller can hand
# the list straight to an argv array without testing it first.
_sampler_args() {
    local _f _rp="" _rln=""
    # The model is an ARGUMENT, not a caller-scope global.  It used to read
    if [[ -z "${1:-}" ]]; then
        __tac_info "Sampler" "[needs the model path - refusing to guess]" "${C_Warning:-}"
        return 1
    fi
    _f=$(_sampler_registry_key "$1")
    _rp=$(__llm_registry_field "$_f" repeat_penalty)
    _rln=$(__llm_registry_field "$_f" repeat_last_n)
    if [[ -n "$_rp" ]]
    then
        printf '%s\n' "--repeat-penalty" "$_rp"
    fi
    if [[ -n "$_rln" ]]
    then
        printf '%s\n' "--repeat-last-n" "$_rln"
    fi
    return 0
}

# DEF-024 — the witness a failed run used to throw away.

# _bench_log_tail <log> [lines] — the last N non-blank lines of a server log.
_bench_log_tail() {
    local _log="${1:-}" _n="${2:-20}" _tail=""
    [[ -n "$_log" && -r "$_log" ]] || return 1
    # swallow-ok: an unreadable/blank log yields an empty tail, which the caller reports as "no witness captured"
    _tail=$(grep -v '^[[:space:]]*$' "$_log" 2>/dev/null | tail -n "$_n") || _tail=""
    [[ -n "$_tail" ]] || return 1
    printf '%s\n' "$_tail"
}

# __autotune_classify_failure <log> — classify a failed launch FROM ITS OWN OUTPUT.
__autotune_classify_failure() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune classify-failure -- "${1:-}"
    return 0
}

# _bench_class_from_startup <startup-type> — carry a DETECTED cause to the writer, or nothing.
_bench_class_from_startup() {
    case "${1:-}" in
        oom) printf 'resource_exhausted' ;;
        # Carried through under its own name: this is not an OOM, and filing it as one is the defect
        loader_crash_unknown) printf 'loader_crash_unknown' ;;
        # Carried under its own name for the same reason: a missing shard is not a load
        # failure the model owns (AUTOTUNE-SHARD-001).
        incomplete_download) printf 'incomplete_download' ;;
        *)   printf '' ;;
    esac
}

# _bench_record_failure <ctx> <batch> <ubatch> <ngl> <cache> [class] — keep the LAST failed
_bench_record_failure() {
    local _c="${1:-0}" _b="${2:-}" _u="${3:-}" _ngl="${4:-}" _kv="${5:-}"
    local _carried="${6:-}"
    local _log="${_BENCH_LOG:-}" _cls="" _tail="" _line=""
    _cls=$(__autotune_classify_failure "$_log")
    # The LOG is the arbiter and keeps winning whenever it names something - it can see a
    if [[ -z "$_cls" || "$_cls" == "unclassified" ]] && [[ -n "$_carried" ]]; then
        _cls="$_carried"
    fi
    [[ -n "$_cls" ]] || _cls="unclassified"
    _tail=$(_bench_log_tail "$_log" 20) || _tail=""
    {
        printf 'classification=%s\n' "$_cls"
        printf 'config=ctx=%s batch=%s ubatch=%s ngl=%s cache=%s\n' "$_c" "$_b" "$_u" "$_ngl" "$_kv"
        printf 'log=%s\n' "$_log"
        while IFS= read -r _line; do
            [[ -n "$_line" ]] || continue
            printf 'tail=%s\n' "$_line"
        done <<< "$_tail"
    } > "/tmp/at-fail-$$"
}


# _bench_sync_remedy_state — load persisted discrete-card OOM remedy state into parent/child.
_bench_sync_remedy_state() {
    [[ -r "/tmp/at-remedy-$$" ]] || return 0
    local _rk _rv
    while IFS='=' read -r _rk _rv; do
        case "$_rk" in
            BENCH_NGL) BENCH_NGL="$_rv" ;;
            BENCH_N_CPU_MOE)
                BENCH_N_CPU_MOE="$_rv"
                BENCH_MOE_FLAG=(--n-cpu-moe "$_rv")
                ;;
            _FIT_ON) _BENCH_FIT_MODE="on" ;;
            *) ;;
        esac
    done < "/tmp/at-remedy-$$"
}

# _bench_spawn <ctx> <batch> <ubatch> [mmap] [ngl] [kv_k] [kv_v] — launch llama-server
# once for a probe (with the flash-attn retry and the pre-flight that names a refusal),
# leaving _BENCH_PID/_BENCH_LOG for the sampler and the failure classifier.
_bench_spawn() {
    _bench_sync_remedy_state
    local c="$1" b="$2" u="$3" mmap_mode="${4:-auto}" override_ngl="${5:-}" kv_k="${6:-q8_0}" kv_v="${7:-q8_0}"
    local effective_ngl="${override_ngl:-${BENCH_NGL:-999}}"
    local _fit_arg="${_BENCH_FIT_MODE:-off}"
    [[ "$effective_ngl" == "auto" ]] && _fit_arg="on"
    local autotune_port="${AUTOTUNE_PORT:-18082}"
    local health_url="http://127.0.0.1:$autotune_port"
    _BENCH_PID="" _BENCH_HEALTH_URL="$health_url" _BENCH_LOG="/tmp/at-${MODEL}-c${c}-b${b}.log"

    # build 10955 removed --no-mmap; an array (not a string) so the two words
    # stay two argv entries and shellcheck's SC2086 stays quiet.
    local -a mmap_flag=()
    [[ $mmap_mode == off ]] && mmap_flag=(--load-mode none)

    # Flash-attn can hang or crash model load for some architectures (e.g.
    local flash_attn="on"
    local hw=0
    # Launch an ephemeral llama-server instance with the current probe arguments.
    _launch_server() {
        local -a fa_args=()
        [[ $flash_attn == "on" ]] && fa_args=(--flash-attn on) || fa_args=(--flash-attn off)
        # The sampler fragment is built in BOTH launch helpers (the bench spawn and the
        local -a sampler_args=()
        mapfile -t sampler_args < <(_sampler_args "$MODEL_PATH")
        # Engram offload (phase 2): the same flags the serve builder emits for this
        # file, so the certified argv IS the served argv.  --lazy-mode requires
        # mmap; a probe launched --load-mode none keeps -ot only.  BENCH_ENGRAM=off
        # is the sweep's off arm: no engram flags at all (registry col 51 verdict).
        local _engram_lazy=1
        [[ "$mmap_mode" == "off" ]] && _engram_lazy=0
        local -a engram_args=()
        if [[ "${BENCH_ENGRAM:-on}" != "off" ]]; then
            mapfile -t engram_args < <(__llm_engram_flags "$MODEL_PATH" "$_engram_lazy")
        fi
        # SPEC-DEC-004: the block-size sweep drives spec-decode via these
        local -a spec_args=()
        if [[ "${BENCH_SPEC_TYPE:-off}" == "ngram" ]]; then
            local _block="${BENCH_SPEC_N_MAX:-16}"
            spec_args=(--spec-type ngram-mod \
                --spec-ngram-mod-n-max "$_block" \
                --spec-ngram-mod-n-min "$_block")
        elif [[ "${BENCH_SPEC_TYPE:-off}" == "draft-mtp" ]]; then
            # MTP drafts from the model's OWN nextn head or a sidecar mtp-*.gguf file.
            # Presence was established before the sweep (HAS_MTP), so a launch is not a guess.
            spec_args=(--spec-type draft-mtp --spec-draft-n-max "${BENCH_SPEC_N_MAX:-3}")
            if [[ -n "${BENCH_SPEC_DRAFT_MODEL:-}" ]]; then
                spec_args+=(--spec-draft-model "$BENCH_SPEC_DRAFT_MODEL" --spec-draft-backend-sampling)
                if [[ "${BENCH_SPEC_NGL:-0}" =~ ^[0-9]+$ ]] && (( BENCH_SPEC_NGL > 0 )); then
                    spec_args+=(--spec-draft-ngl "$BENCH_SPEC_NGL")
                elif [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]]; then
                    spec_args+=(--spec-draft-ngl 999)
                else
                    spec_args+=(--spec-draft-device none)
                fi
            fi
        elif [[ "${BENCH_SPEC_TYPE:-off}" == draft-dflash* \
            || "${BENCH_SPEC_TYPE:-off}" == "draft-lilicorr" ]]; then
            # DECLARED per row (Wayne, 2026-11-23): the draft is a SEPARATE GGUF held ON THE
            # DEVICE at --spec-draft-ngl 999.  It is never given --spec-draft-device none:
            # Wayne's rule is that no part of a model runs on the CPU, and a CPU draft would
            # also defeat the point at ~1 GiB of weights per draft step.
            spec_args=(--spec-type "$BENCH_SPEC_TYPE" \
                --spec-draft-n-max "${BENCH_SPEC_N_MAX:-15}" --spec-draft-backend-sampling)
            if [[ -n "${BENCH_SPEC_DRAFT_MODEL:-}" ]]; then
                spec_args+=(--spec-draft-model "$BENCH_SPEC_DRAFT_MODEL")
                if [[ "${BENCH_SPEC_NGL:-0}" =~ ^[0-9]+$ ]] && (( BENCH_SPEC_NGL > 0 )); then
                    spec_args+=(--spec-draft-ngl "$BENCH_SPEC_NGL")
                else
                    spec_args+=(--spec-draft-ngl 999)
                fi
            fi
        elif [[ -n "${BENCH_SPEC_DRAFT_MODEL:-}" ]]; then
            if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]]; then
                spec_args=(--spec-draft-model "$BENCH_SPEC_DRAFT_MODEL" --spec-draft-ngl 999)
            else
                spec_args=(--spec-draft-model "$BENCH_SPEC_DRAFT_MODEL" --spec-draft-device none)
            fi
            [[ -n "${BENCH_SPEC_N_MAX:-}" ]] && spec_args+=(--spec-draft-n-max "$BENCH_SPEC_N_MAX")
        fi
        # Probabilistic draft sampling (col 53): only the non-default arm is
        # named, and only for a model-based draft — ngram has no draft sampler.
        if [[ "${BENCH_SPEC_SAMPLING:-}" == "probabilistic" \
            && "${BENCH_SPEC_TYPE:-off}" == draft-* ]]; then
            spec_args+=(--spec-draft-sampling probabilistic)
        fi
        local -a reasoning_args=()
        local _at_r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
        _at_r="${_at_r:-$PWD}"
        local _at_py="${TAC_PYTHON:-${_at_r}/.venv/bin/python3}"
        [[ "$_at_py" != */* || -x "$_at_py" ]] || _at_py="python3"
        mapfile -t reasoning_args < <(PYTHONPATH="${_at_r}${PYTHONPATH:+:${PYTHONPATH}}" \
            "$_at_py" -m tools.autotune reasoning-flags \
            --override "${LLAMA_REASONING_BUDGET:-}" -- "${MODEL_FILE:-$MODEL_PATH}" "${_arch:-}")
        # Size THIS launch's poll from the ready time the row has MEASURED (v176).  A
        # size-derived window is what turned a ~850 s load into a false stall at 960 s.
        __autotune_launch_prelude "$c" "$b" "$u" "$kv_k/$kv_v"
        "$LLAMA_BIN" --model "$MODEL_PATH" --port "$autotune_port" --host 127.0.0.1 \
            --ctx-size "$c" --batch-size "$b" --ubatch-size "$u" \
            --threads "$TUNE_THREADS" --n-gpu-layers "$effective_ngl" \
            "${BENCH_MOE_FLAG[@]}" "${BENCH_MMPROJ_FLAG[@]}" \
            --parallel "${BENCH_PARALLEL:-1}" --fit "$_fit_arg" "${fa_args[@]}" --kv-offload \
            --cache-type-k "$kv_k" --cache-type-v "$kv_v" "${mmap_flag[@]}" \
            "${spec_args[@]}" "${sampler_args[@]}" "${engram_args[@]}" "${reasoning_args[@]}" \
            > "$_BENCH_LOG" 2>&1 &
        _BENCH_PID=$!
        _bump_cuda_cycle
        hw=0
        while [[ $hw -lt "$_LAUNCH_WINDOW_S" ]]; do
            sleep 1; hw=$((hw + 1))
            # swallow-ok: exited pid is the startup-death signal handled below
            if ! kill -0 "$_BENCH_PID" 2>/dev/null; then
                if _oom_witness_present && declare -f _tac_dxg_record_oom_refusal >/dev/null; then
                    _tac_dxg_record_oom_refusal
                fi
                return 1
            fi
            # swallow-ok: transient curl errors while server warms up are retried in the poll loop
            if curl -sS --max-time 2 "$health_url/health" 2>/dev/null | grep -q '"status":"ok"'; then
                declare -f _tac_dxg_record_model_load >/dev/null && _tac_dxg_record_model_load
                __autotune_launch_record_ready
                return 0
            fi
            (( _LAUNCH_WINDOW_S > 300 && hw % 60 == 0 )) \
                && warn "    ... still loading (${hw}s / ${_LAUNCH_WINDOW_S}s)"
        done
        return 1
    }
    # _startup_witness <pattern> — print the log line that produced a load_fail verdict.  The server
    _startup_witness() {
        local _w
        # swallow-ok: missing log yields empty witness line cleanly
        _w=$(grep -iE "$1" "$_BENCH_LOG" 2>/dev/null | tail -1)
        echo "  server log said: $_w" >&2
    }
    # _startup_load_fail <quiet|anything> — 0 when the server log names a load failure.  Holds the
    _startup_load_fail() {
        local _pat='unknown model architecture|failed to load model|error loading model|'
        _pat+='unsupported (model|architecture)|failed to open|no such file|'
        _pat+='requires ctx_other to be set'
        # swallow-ok: unreadable log is treated as no load-failure signature
        grep -qiE "$_pat" "$_BENCH_LOG" 2>/dev/null || return 1
        [[ "${1:-}" == "quiet" ]] || _startup_witness "$_pat"
        return 0
    }
    # _oom_witness_present — the 11b evidence test, guarded for a partial tree (no 11b, no claim).
    _oom_witness_present() {
        declare -f __autotune_oom_evidence &>/dev/null \
            && __autotune_oom_evidence "$_BENCH_LOG" "${_BENCH_PID:-}"
    }
    # _arm_rung_held — did the rung just relaunched actually HOLD?
    #
    # `_launch_server && ! _startup_load_fail` was not enough, measured 2026-11-23: the Nemotron
    # 120B row launched, reported no load failure, and was handed back as a working rung — then the
    # server died on `CUDA error: out of memory` inside ggml_backend_cuda_buffer_set_tensor while a
    # tensor was being copied, ~80 s later.  The caller saw the death, halved ctx, and the OOM
    # remedy never earned its second rung.  A rung holds only if the process is STILL ALIVE after
    # the readiness window: that is the same signal the row itself is judged by.
    _arm_rung_held() {
        local _pid="${_BENCH_PID:-}"
        [[ -n "$_pid" ]] || return 1
        # swallow-ok: a dead pid IS the answer this helper exists to give
        kill -0 "$_pid" 2>/dev/null || return 1
        return 0
    }

    # _startup_missing_shard — 0 when the log names a split-GGUF shard this box does not hold.
    # The filename alone is not enough (an OOM on a split model names a shard too): the
    # absent-file verb must also be present.  Mirrors the incomplete_download arm in
    # tools/autotune/failures.py, which is the classifier of record for the result file.
    _startup_missing_shard() {
        # swallow-ok: an unreadable log names no missing shard, and the arms below decide
        grep -qiE '[-]00[0-9]{3}-of-00[0-9]{3}\.gguf' "$_BENCH_LOG" 2>/dev/null || return 1
        # swallow-ok: same unreadable-log reading as above
        grep -qiE 'no such file|cannot open|failed to open|not found' "$_BENCH_LOG" 2>/dev/null
    }
    # _startup_fail_type <quiet> — load_fail | incomplete_download | oom | loader_crash_unknown,
    # from the log and the kernel.
    _startup_fail_type() {
        # OOM OUTRANKS the load-failure signature, because a failed allocation IS one.
        # Measured 2026-11-23 on row 4 (NVFP4 120B, 73.3 GiB): llama.cpp printed
        #   allocating 72114.70 MiB on device 0: cudaMalloc failed: out of memory
        #   llama_model_load: error loading model: unable to allocate CUDA0 buffer
        # so `load_fail` matched FIRST, `oom` was never consulted, and the FA retry ran
        # instead of a descent.  With a quantised V that path prints "a quantised V needs
        # flash-attn; not retrying" — a CAUSE THAT WAS NEVER ESTABLISHED, since the argv
        # carried --flash-attn on — and kills the row, which then reads "unsupported model
        # - model cannot run at any ctx".  A row that ran before was declared unrunnable by
        # a message about the wrong subsystem.
        if _oom_witness_present; then
            declare -f _tac_dxg_record_oom_refusal >/dev/null && _tac_dxg_record_oom_refusal
            printf 'oom'
        elif _startup_missing_shard; then
            # Before load_fail, whose "no such file" would otherwise claim a missing shard
            # and make the row model-attributable (AUTOTUNE-SHARD-001).
            printf 'incomplete_download'
        elif _startup_load_fail "${1:-}"; then
            printf 'load_fail'
        else
            printf 'loader_crash_unknown'
        fi
    }
    # _record_window_timeout — classify a readiness expiry and count it ONLY when this exact
    # ctx/KV loaded earlier in this row (v176).  A config the row has never loaded is "needs
    # longer", not evidence the adapter wedged.  Nested beside the launch helpers so the
    # evidence logic does not push _launch_or_record_failure over the length bound.
    _record_window_timeout() {
        local _sft; _sft=$(_startup_fail_type)
        case "$_sft" in
            oom|loader_crash_unknown) _sft=window_timeout ;;
            *) ;;
        esac
        # swallow-ok: dead server process falls into the reset arm below
        if kill -0 "$_BENCH_PID" 2>/dev/null && [[ "$_sft" != "load_fail" ]]; then
            # swallow-ok: an absent sig file is the first launch — "never loaded here" is the answer
            if [[ -n "${_bench_sig:-}" ]] && grep -qxF -- "$_bench_sig" "$_AT_LOADED_SIGS_FILE" 2>/dev/null; then
                _cuda_stall_bump "$_bench_sig"
                local _stall_msg
                _stall_msg="  the readiness window (${_LAUNCH_WINDOW_S}s) expired at ctx $(fmt "$c"),"
                _stall_msg+=" a config this row loaded earlier (last ready $(__autotune_last_ready_s)s)"
                _stall_msg+=" — dxgkrnl degradation, NOT an OOM and NOT an unsupported model"
                echo "$_stall_msg" >&2
            else
                echo "  the readiness window (${_LAUNCH_WINDOW_S}s) expired at ctx $(fmt "$c") —" \
                     "this ctx/KV has never loaded in this row, so it is 'needs longer'," \
                     "NOT adapter degradation; recording window_timeout for this rung" >&2
            fi
        else
            _cuda_stall_reset
        fi
        _bench_stop "$_BENCH_PID"
        _bench_record_failure "$c" "$b" "$u" "$effective_ngl" "$kv_k/$kv_v" "$_sft"
        echo "0|0|$_sft" > "/tmp/at-metrics-$$"; _BENCH_FAIL_TYPE="$_sft"; return 1
    }
    # Every path that used to `return` out of _bench_spawn lives here instead, so the 100-line
    _launch_or_record_failure() {
    _launch_server || {
        # Hand live AT_WINDOW_S expiry to the window_timeout path below, not loader_crash_unknown.
        # swallow-ok: exited process should classify via _startup_fail_type below instead of timeout
        (( hw >= AT_WINDOW_S )) && kill -0 "${_BENCH_PID:-}" 2>/dev/null \
            && ! _startup_load_fail quiet && return 0
        # The REASON must be READ, never assumed: labelling every launch failure
        local _fa_cause _fa_act
        _fa_cause=$(_startup_fail_type quiet)
        if declare -f __autotune_fa_retry >/dev/null 2>&1
        then
            _fa_act=$(__autotune_fa_retry "$_fa_cause" "$flash_attn" "$kv_v")
        else
            # Standalone run with no 11b on disk — this script already refuses to run
            _fa_act="retry"
        fi
        case "$_fa_act" in
            retry)
                local _fa_label="launch failed (no load-failure signature)"
                [[ "$_fa_cause" == "load_fail" ]] && _fa_label="model load failure"
                echo "  ${_fa_label} — retrying once with --flash-attn off" >&2
                _bench_stop "$_BENCH_PID"
                flash_attn="off"
                # swallow-ok: failure of the one FA-off retry is handled by the post-launch readiness check below
                _launch_server || true
                ;;
            descend)
                # GPU FIRST (discrete cards only; __autotune_oom_remedy returns none on shared_memory=1).
                local _remedy
                _remedy="$(__autotune_oom_remedy "${BENCH_NGL:-}" "${#BENCH_MOE_FLAG[@]}" "${HAS_MOE:-0}")"
                if [[ "$_remedy" == "release" ]]; then
                    BENCH_NGL_RELEASED="${BENCH_NGL:-999}"
                    BENCH_NGL="auto"
                    effective_ngl="auto"
                    _fit_arg="on"
                    warn "  OOM — releasing the pinned -ngl ${BENCH_NGL_RELEASED} to 'auto'" \
                         "with --fit on so the GPU keeps every layer it can"
                    _bench_stop "$_BENCH_PID"
                    local _relaunch_try=0
                    while (( _relaunch_try < 2 )); do
                        _relaunch_try=$(( _relaunch_try + 1 ))
                        if _launch_server && ! _startup_load_fail quiet && _arm_rung_held; then
                            printf 'BENCH_NGL=auto\n_FIT_ON=1\n' > "/tmp/at-remedy-$$"
                            return 0
                        fi
                        _bench_stop "$_BENCH_PID"
                    done
                fi
                # ONLY THEN, on discrete cards for MoE with no placement yet: --n-cpu-moe N.
                if [[ "$_remedy" == "experts" ]]; then
                    local _moe_n
                    if _moe_n="$(_moe_descent_next)"; then
                        BENCH_N_CPU_MOE="$_moe_n"; BENCH_MOE_FLAG=(--n-cpu-moe "$_moe_n")
                        warn "  OOM — moving ${_moe_n} layers of experts to CPU (--n-cpu-moe)"
                        _bench_stop "$_BENCH_PID"
                        if _launch_server && ! _startup_load_fail quiet && _arm_rung_held; then
                            printf 'BENCH_NGL=%s\nBENCH_N_CPU_MOE=%s\n_FIT_ON=1\n' \
                                "${BENCH_NGL:-auto}" "$_moe_n" > "/tmp/at-remedy-$$"
                            return 0
                        fi
                        _bench_stop "$_BENCH_PID"
                    fi
                fi
                warn "  OOM at this ctx — NOT retrying with --flash-attn off; descending"
                _bench_stop "$_BENCH_PID"
                ;;
            fa_required)
                # llama.cpp refuses a quantised V cache with flash attention off, so skip FA-off retry
                # while naming the actual startup cause from the server log.
                warn "  ${_fa_cause} (with --flash-attn on); skipping --flash-attn off retry" \
                     "because cache-type-v ${kv_v} requires flash-attn"
                [[ "$_fa_cause" == "load_fail" ]] && { _startup_load_fail || :; }
                _bench_stop "$_BENCH_PID"
                _bench_record_failure "$c" "$b" "$u" "$effective_ngl" "$kv_k/$kv_v"
                echo "0|0|load_fail" > "/tmp/at-metrics-$$"; _BENCH_FAIL_TYPE="load_fail"
                return 1
                ;;
            stop) _bench_stop_unknown; return 1 ;;
            incomplete_download)
                # A shard named by this split set is absent.  No flag pair, no smaller ctx and no
                # --load-mode makes a file that is not there loadable, so this row stops here with
                # the DOWNLOAD class recorded — not load_fail, which bin/llm-archive-unusable.sh
                # counts as model-attributable and would retire a half-downloaded model.
                warn "  a shard named by this split set is missing — stopping this row (no descent, no FA retry)"
                _bench_stop "${_BENCH_PID:-}"
                _bench_record_failure "$c" "$b" "$u" "$effective_ngl" "$kv_k/$kv_v" "incomplete_download"
                echo "0|0|incomplete_download" > "/tmp/at-metrics-$$"; _BENCH_FAIL_TYPE="incomplete_download"
                return 1
                ;;
            *)
                # Unreachable through __autotune_fa_retry, but a silent fall-through
                warn "  unrecognised fa-retry decision '${_fa_act}' — leaving flash attention as it is"
                _bench_stop "$_BENCH_PID"
                ;;
        esac
        }
    }
    # The helper returns 1 on exactly the paths that used to `return` straight out of
    _launch_or_record_failure || return 1
    if [[ $hw -ge "${_LAUNCH_WINDOW_S:-$AT_WINDOW_S}" && "${_BENCH_LAUNCH_READY:-0}" != "1" ]]; then
        _record_window_timeout
        return 1
    fi

    # _bench_preflight_ready — verify slot serves /v1/chat/completions before benchmarking.
    _bench_preflight_ready() {
        local _pf_w=0 _pf_step_rc=0
        local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
        _r="${_r:-$PWD}"
        while [[ $_pf_w -lt 60 ]]; do
            _pf_step_rc=0
            PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$TAC_PYTHON" -m tools.autotune \
                bench-preflight-step --url "$health_url" --log "$_BENCH_LOG" --timeout 5 || _pf_step_rc=$?
            if (( _pf_step_rc == 0 )); then
                return 0
            elif (( _pf_step_rc == 2 )); then
                return 1
            fi
            # swallow-ok: exited process aborts preflight wait and classifies startup failure
            kill -0 "$_BENCH_PID" 2>/dev/null || {
                local _sft; _sft=$(_startup_fail_type)
                # _sft is derived HERE from the log, so it is always set (no -u risk) and it is
                _bench_record_failure "$c" "$b" "$u" "$effective_ngl" "$kv_k/$kv_v" \
                    "$(_bench_class_from_startup "$_sft")"
                echo "0|0|$_sft" > "/tmp/at-metrics-$$"
                _BENCH_FAIL_TYPE="$_sft"
                return 1
            }
            sleep 1; _pf_w=$((_pf_w + 1))
        done
        return 1
    }

    local _pf_rc=0
    _bench_preflight_ready || _pf_rc=$?
    if (( _pf_rc != 0 )); then
        _bench_stop "$_BENCH_PID"
        local _pf_fail_cls
        _pf_fail_cls=$(__autotune_classify_failure "$_BENCH_LOG")
        [[ "$_pf_fail_cls" == "unclassified" ]] && _pf_fail_cls="resource_exhausted"
        _bench_record_failure "$c" "$b" "$u" "$effective_ngl" "$kv_k/$kv_v" "$_pf_fail_cls"
        if [[ "$_pf_fail_cls" == "unsupported_arch" || "$_pf_fail_cls" == "launch_error" ]]; then
            echo "0|0|load_fail" > "/tmp/at-metrics-$$"; _BENCH_FAIL_TYPE="load_fail"; return 1
        else
            echo "0|0|oom" > "/tmp/at-metrics-$$"; _BENCH_FAIL_TYPE="oom"; return 1
        fi
    fi

    # GPU warmup: wake clocks from power-save (P5/P8 → P0).
    local warmup_tokens=8
    local _pstate="" _w_st="${TAC_SMI_TIMEOUT:-10}" _w_sb="${TAC_SMI_BIN:-nvidia-smi}"
    # swallow-ok: unreadable pstate safely defaults to full 64-token warmup
    _pstate=$(timeout -k 2 "$_w_st" "$_w_sb" --query-gpu=pstate --format=csv,noheader 2>/dev/null | head -1 | tr -d ' ')
    if [[ -n "$_pstate" ]] && [[ "$_pstate" != "P0" ]]; then
        warmup_tokens=64
    fi
    local _warm_body='{"messages":[{"role":"user","content":"Warmup"}],'
    _warm_body+="\"max_tokens\":${warmup_tokens},\"temperature\":0}"
    local -a _warm_curl=(
        curl -sS --max-time 30 "$health_url/v1/chat/completions"
        -H "Content-Type: application/json" -d "$_warm_body"
    )
    # swallow-ok: best-effort P0 clock warmup probe before sampling begins
    "${_warm_curl[@]}" > /dev/null 2>&1 || true

    printf '%s\n' "$flash_attn" > "/tmp/at-fa-$$"
    _cuda_stall_reset   # a healthy launch breaks the consecutive-stall chain
    return 0
}

# _bench_nonce_payload <file> — prepend a unique probe nonce to the first
# message so the server prefix cache cannot serve this probe from a previous
# probe on a REUSED live server (stop-and-fix, 2026-12-23): sample 1 of every
# probe is a cold prefill exactly as on a fresh spawn, while samples 2..N of
# the same probe share the file and keep the filled-cache hit they rely on.
# Without this, reuse would report a cache lookup as prefill/TTFT.
_bench_nonce_payload() {
    "${TAC_PYTHON:-python3}" - "$1" << 'PYEOF2'
import json, sys, uuid
path = sys.argv[1]
with open(path) as f:
    payload = json.load(f)
msgs = payload.get("messages") or []
if msgs and isinstance(msgs[0].get("content"), str):
    msgs[0]["content"] = "[probe " + uuid.uuid4().hex + "]\n" + msgs[0]["content"]
with open(path, "w") as f:
    json.dump(payload, f)
PYEOF2
}

# _bench_resolve_payload — echo "payload_file|bench_timeout" for a bench at
_bench_resolve_payload() {
    local c="$1" mode="$2"
    local payload_file="$PAYLOAD_FILE" bench_timeout="$BENCH_TIMEOUT"
    if [[ $mode == filled ]]; then
        if [[ "${_FAST_REJECT:-0}" == "1" ]]; then
            payload_file="/tmp/at-fast-${MODEL}-${c}.json"
            gen_fast_fill_payload "$payload_file"
            # Fast-reject (Phase-4 descent): a 2K fill + 32-token decode is
            [[ $bench_timeout -lt 180 ]] && bench_timeout=180
        else
            payload_file="/tmp/at-fill-${MODEL}-${c}.json"
            gen_fill_payload "$c" "$payload_file"
            # Filled prefill can be slow: with the KV cache spilling into host RAM
            [[ $bench_timeout -lt 1200 ]] && bench_timeout=1200
        fi
    fi
    if [[ $mode != filled ]]; then
        __workload_payload_json "$WORKLOAD" > "$PAYLOAD_FILE"
    fi
    _bench_nonce_payload "$payload_file"
    echo "${payload_file}|${bench_timeout}"
}

# _bench_request_once — one completion request against the spawned server.
_bench_request_once() {
    local mode="$1" payload_file="$2" bench_timeout="$3"
    local health_url="${_BENCH_HEALTH_URL:-http://127.0.0.1:${AUTOTUNE_PORT:-18082}}"
    local _acc_len="0" _acc_rate="0"
    if declare -f __spec_decode_stats &>/dev/null; then
        IFS='|' read -r _acc_rate _acc_n _acc_g _acc_len _acc_present \
            <<< "$(__spec_decode_stats "${_BENCH_LOG}")"
    fi
    local _spec_block="${BENCH_SPEC_N_MAX:-0}"
    [[ "$_spec_block" =~ ^[0-9]+$ ]] || _spec_block=0
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    if ! PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune bench-request \
        --url "$health_url" \
        --payload "$payload_file" \
        --timeout "$bench_timeout" \
        --mode "$mode" \
        --metrics "/tmp/at-metrics-$$" \
        --served-ctx "/tmp/at-served-ctx-$$" \
        --acc-len "${_acc_len:-0}" \
        --acc-rate "${_acc_rate:-0}" \
        --spec-block "${_spec_block}"; then
        echo ""
        # TAKE THE CLASS THE PROBE WROTE; DO NOT INVENT ONE (v218, measured 2026-12-13).
        # This branch used to assert `oom` for every non-zero exit, while the label printed
        # below reads the class back from the metrics file.  When the probe died before
        # writing — a truncated response the old handler did not catch — the file was absent,
        # the label read an empty token, and the row was filed as
        # `unclassified crash (no failure token recorded)` on a request the server had
        # COMPLETED (eval time = 71813.99 ms / 256 tokens at ctx 40,960).  Now the token comes
        # from the file, and an absent file is named for what it is: a plumbing gap.
        _BENCH_FAIL_TYPE="$(last_fail_type)"
        if [[ -z "$_BENCH_FAIL_TYPE" || "$_BENCH_FAIL_TYPE" == "0" ]]; then
            _BENCH_FAIL_TYPE="probe_no_metrics"
        fi
        echo "0|0|${_BENCH_FAIL_TYPE}" > "/tmp/at-metrics-$$"
        return 1
    fi
    return 0
}

# __autotune_task_quality_check — run one deterministic task-contract probe per
__autotune_quality_error() {
    __tac_info "Autotune" "[ERROR: $1]" "${C_Error:-}"
}

# Validate the selected workload contract once at the final tuned configuration.
__autotune_task_quality_check() {
    local -a probe_workloads=()
    case "$WORKLOAD" in
        legal) probe_workloads=(legal) ;;
        agentic) probe_workloads=(agentic) ;;
        mix) probe_workloads=(legal agentic) ;;
        chat) return 0 ;;
        *) __autotune_quality_error "no task-quality contract for workload $WORKLOAD"; return 1 ;;
    esac

    local _quality_checker="$_SELF_DIR/../tools/llm_task_quality.py"
    if [[ ! -f "$_quality_checker" ]]; then
        __autotune_quality_error "task-quality checker is missing: $_quality_checker"
        return 1
    fi
    local _saved_spec_type="${BENCH_SPEC_TYPE:-off}"
    local _saved_spec_n_max="${BENCH_SPEC_N_MAX:-}"
    local _saved_draft_model="${BENCH_SPEC_DRAFT_MODEL:-}"
    local _saved_spec_ngl="${BENCH_SPEC_NGL:-}"
    local _saved_spec_sampling="${BENCH_SPEC_SAMPLING:-}"
    BENCH_SPEC_TYPE="${WIN_SPEC_TYPE:-off}"
    BENCH_SPEC_N_MAX="${WIN_SPEC_N_MAX:-}"
    BENCH_SPEC_DRAFT_MODEL="${WIN_SPEC_DRAFT_PATH:-${WIN_SPEC_DRAFT_MODEL:-}}"
    BENCH_SPEC_NGL="${WIN_SPEC_NGL:-}"
    BENCH_SPEC_SAMPLING="${WIN_SPEC_SAMPLING:-}"
    local _q_ngl="${WIN_NGL:-${BENCH_NGL:-999}}" _q_fit="${_BENCH_FIT_MODE:-off}"
    [[ "$_q_ngl" == "auto" ]] && _q_fit="on"
    local _q_sig
    _q_sig=$(__autotune_live_signature bench "$BEST_CTX" "$BEST_B" "$BEST_U" \
        "$EFFECTIVE_MMAP" "$_q_ngl" "$WIN_KVK" "$WIN_KVV" "$_q_fit" "${BENCH_PARALLEL:-1}")
    local _q_reused=0
    if __autotune_live_reusable bench "$_q_sig"; then
        _q_reused=1
    else
        __autotune_live_forget
        cleanup_gpu >&2 || { __autotune_quality_error "could not clear the GPU for task-quality checks"; return 1; }
    fi
    if (( _q_reused == 0 )); then
    if ! _bench_spawn "$BEST_CTX" "$BEST_B" "$BEST_U" "$EFFECTIVE_MMAP" \
        "$WIN_NGL" "$WIN_KVK" "$WIN_KVV"; then
        _bench_stop "$_BENCH_PID"
        BENCH_SPEC_TYPE="$_saved_spec_type"
        BENCH_SPEC_N_MAX="$_saved_spec_n_max"
        BENCH_SPEC_DRAFT_MODEL="$_saved_draft_model"
        BENCH_SPEC_NGL="$_saved_spec_ngl"
        BENCH_SPEC_SAMPLING="$_saved_spec_sampling"
        __autotune_quality_error "task-quality probe could not start the winner configuration"
        return 1
    fi

    __autotune_live_record "$_q_sig"
    fi
    local _qworkload _qprompt _quality_failed=0 _qout="" _qrc=0
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    for _qworkload in "${probe_workloads[@]}"; do
        case "$_qworkload" in
            legal) _qprompt="${PROMPTS_LEGAL[1]}" ;;
            agentic) _qprompt="${PROMPTS_AGENTIC[0]}" ;;
            *) __autotune_quality_error "unknown task-quality probe workload: $_qworkload"; _quality_failed=1; break ;;
        esac
        _qrc=0
        _qout=$(PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$TAC_PYTHON" -m tools.autotune \
            task-quality-probe --url "$_BENCH_HEALTH_URL" --workload "$_qworkload" \
            --prompt "$_qprompt" --timeout "$BENCH_TIMEOUT") || _qrc=$?
        if (( _qrc == 3 )); then
            __autotune_quality_error \
                "$_qworkload task-contract probe returned no response; refusing to save this profile"
            _quality_failed=1
            break
        elif (( _qrc != 0 )); then
            __autotune_quality_error \
                "$_qworkload task-contract probe failed: ${_qout:-no diagnostic}"
            __autotune_quality_error \
                "$_qworkload refuses to save (ONE probe per workload: a smoke test, not a rate)"
            _quality_failed=1
            break
        fi
        echo "  $_qout"
    done

    if (( _quality_failed != 0 )); then
        _bench_stop "$_BENCH_PID"; __autotune_live_forget
    fi
    BENCH_SPEC_TYPE="$_saved_spec_type"
    BENCH_SPEC_N_MAX="$_saved_spec_n_max"
    BENCH_SPEC_DRAFT_MODEL="$_saved_draft_model"
    BENCH_SPEC_NGL="$_saved_spec_ngl"
        BENCH_SPEC_SAMPLING="$_saved_spec_sampling"
    return "$(( _quality_failed == 0 ? 0 : 1 ))"
}

# _bench_log_vram_after_clear <tag_file> — report free GPU carve (and unified pool when shared) once per ctx.
_bench_log_vram_after_clear() {
    local _tag="${1:-}" _g=""
    [[ -n "$_tag" && ! -f "$_tag" ]] || return 0
    local -a _free_cmd=(
        timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "${TAC_SMI_BIN:-nvidia-smi}"
        --query-gpu=memory.free "--format=csv,noheader,nounits"
    )
    # swallow-ok: an unreadable free-VRAM figure logs '?' below rather than failing the bench
    _g=$("${_free_cmd[@]}" 2>/dev/null | head -1 | tr -d ' ')
    if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]]; then
        warn "  VRAM after clear: $(fmt "${_g:-?}") MiB free" \
             "(gpu carve of $(fmt "$VRAM_TOTAL"); unified pool $(fmt "$EFFECTIVE_POOL_MB") MiB)"
    else
        warn "  VRAM after clear: $(fmt "${_g:-?}") MiB free (of $(fmt "$VRAM_TOTAL") MiB)"
    fi
    touch "$_tag"
}

# bench_once — start server, run one benchmark, return decode TPS on stdout.
# --- Live-server reuse (v275) -------------------------------------------------
# A probe that succeeds leaves its server up, recorded as pid<TAB>signature<TAB>log<TAB>fa (signature itself contains |)
# in /tmp/at-live-server-$$ ($$ is the parent pid inside $(...) subshells, so
# the record survives the capture that bench_ctx runs under).  The next probe
# reuses it ONLY on an exact signature match with health answering.
# __autotune_live_signature — full launch identity for reuse matching.
__autotune_live_signature() {
    # <kind> <ctx> <batch> <ubatch> <mmap> <ngl> <kv_k> <kv_v> <fit> <parallel>
    local _kind="$1" _spec_type="" _spec_n="" _spec_draft="" _spec_ngl="" _spec_sampling=""
    if [[ "$_kind" == "ttft" ]]; then
        _spec_type="${WIN_SPEC_TYPE:-}"; _spec_n="${WIN_SPEC_N_MAX:-}"
        _spec_draft="${WIN_SPEC_DRAFT_PATH:-}"; _spec_ngl="${WIN_SPEC_NGL:-}"
        _spec_sampling="${WIN_SPEC_SAMPLING:-}"
    else
        _spec_type="${BENCH_SPEC_TYPE:-}"; _spec_n="${BENCH_SPEC_N_MAX:-}"
        _spec_draft="${BENCH_SPEC_DRAFT_MODEL:-}"; _spec_ngl="${BENCH_SPEC_NGL:-}"
        _spec_sampling="${BENCH_SPEC_SAMPLING:-}"
    fi
    # Draft-spec argv differs in detail between the bench and TTFT launchers
    # (backend-sampling arms), so a draft server is only reused by its own kind.
    local _spec_kind="shared"
    [[ "$_spec_type" == draft-* ]] && _spec_kind="$_kind"
    printf '%s|%s|%s|%s|%s|%s|%s/%s|fit=%s|par=%s|thr=%s|engram=%s|spec=%s,%s,%s,%s,%s,%s|moe=%s|mmproj=%s|reason=%s|arch=%s\n' \
        "${MODEL_PATH:-}" "$2" "$3" "$4" "$5" "$6" "$7" "$8" "$9" "${10}" \
        "${TUNE_THREADS:-}" "${BENCH_ENGRAM:-on}" \
        "$_spec_kind" "$_spec_type" "$_spec_n" "$_spec_draft" "$_spec_ngl" "$_spec_sampling" \
        "${BENCH_MOE_FLAG[*]:-}" "${BENCH_MMPROJ_FLAG[*]:-}" \
        "${LLAMA_REASONING_BUDGET:-}" "${_arch:-}"
}

# __autotune_live_reusable — exact-match + health gate for reuse.
__autotune_live_reusable() {
    # <kind> <signature> — 0 and _BENCH_PID/_BENCH_LOG set when reuse is exact.
    [[ "${LLM_AUTOTUNE_REUSE_SERVER:-1}" != "0" ]] || return 1
    [[ "${AUTOTUNE_SELFTEST:-0}" != "1" ]] || return 1
    local _f="/tmp/at-live-server-$$" _pid="" _sig="" _log="" _fa=""
    [[ -r "$_f" ]] || return 1
    IFS=$'\t' read -r _pid _sig _log _fa < "$_f" || return 1
    [[ "$_pid" =~ ^[0-9]+$ && "$_sig" == "$2" ]] || return 1
    # A flash-attn-off fallback server is not the argv TTFT would launch.
    if [[ "$1" == "ttft" && "$_fa" == "off" ]]; then return 1; fi
    # swallow-ok: a dead recorded pid is simply not reusable
    kill -0 "$_pid" 2>/dev/null || return 1
    local _port="${AUTOTUNE_PORT:-18082}"
    # swallow-ok: an unhealthy recorded server is simply not reusable
    curl -sS --max-time 2 "http://127.0.0.1:${_port}/health" 2>/dev/null \
        | grep -q '"status":"ok"' || return 1
    _BENCH_PID="$_pid"; _BENCH_LOG="$_log"
    _BENCH_HEALTH_URL="http://127.0.0.1:${_port}"
    warn "  reusing live server pid ${_pid} (identical launch parameters — no reload, no cycle charged)"
    return 0
}

# __autotune_live_record — persist the live server identity.
__autotune_live_record() {
    # <signature> — record _BENCH_PID/_BENCH_LOG as the live server.
    [[ "${LLM_AUTOTUNE_REUSE_SERVER:-1}" != "0" ]] || return 0
    [[ "${_BENCH_PID:-}" =~ ^[0-9]+$ ]] || return 0
    local _fa="${_LIVE_FA:-on}"
    if [[ -z "${_LIVE_FA:-}" && -r "/tmp/at-fa-$$" ]]; then
        _fa=$(< "/tmp/at-fa-$$")
    fi
    printf '%s\t%s\t%s\t%s\n' "$_BENCH_PID" "$1" "${_BENCH_LOG:-}" "$_fa" \
        > "/tmp/at-live-server-$$"
}

# __autotune_live_forget — stop the recorded live server and drop its record.
# Stopping here, not only in __autotune_live_stop: mismatch/mainline callers
# forget then cleanup_gpu, and cleanup's hermetic arm skips the CUDA kill and
# waits on the port our own server still holds (measured 2026-12-23: e2e
# clean-certification timed out at 120s, port occupied after cleanup, orphan
# fake server).  Callers that already _bench_stop first are unaffected —
# _bench_stop on a dead pid is a no-op.
__autotune_live_forget() {
    local _f="/tmp/at-live-server-$$" _pid=""
    if [[ -r "$_f" ]]; then
        IFS=$'\t' read -r _pid _ < "$_f" || _pid=""
        if [[ "$_pid" =~ ^[0-9]+$ ]] && declare -f _bench_stop >/dev/null; then
            _bench_stop "$_pid"
        fi
    fi
    rm -f "$_f"
}

# __autotune_live_stop — stop the recorded live server, if any.
__autotune_live_stop() { __autotune_live_forget; }


# Run a single timed decode/prefill probe against the live ephemeral server.
bench_once() {
    local c="$1" b="$2" u="$3" mmap_mode="${4:-auto}" override_ngl="${5:-}"
    local mode="${6:-quick}" kv_k="${7:-q8_0}" kv_v="${8:-q8_0}"
    local tag="/tmp/at-vram-${MODEL}-${c}"

    _BENCH_FAIL_TYPE=""  # global: "load_fail" or "oom"; reset before each bench
    local _eff_ngl="${override_ngl:-${BENCH_NGL:-999}}" _fit="${_BENCH_FIT_MODE:-off}"
    [[ "$_eff_ngl" == "auto" ]] && _fit="on"
    local _live_sig
    _live_sig=$(__autotune_live_signature bench "$c" "$b" "$u" "$mmap_mode" \
        "$_eff_ngl" "$kv_k" "$kv_v" "$_fit" "${BENCH_PARALLEL:-1}")
    local pf_info; pf_info=$(_bench_resolve_payload "$c" "$mode")
    local payload_file bench_timeout
    IFS='|' read -r payload_file bench_timeout <<< "$pf_info"
    if ! __autotune_live_reusable bench "$_live_sig"; then
        __autotune_live_forget
        cleanup_gpu >&2 || { echo "0|0|oom" > "/tmp/at-metrics-$$"; echo ""; return 1; }
        _bench_log_vram_after_clear "$tag"
        _bench_spawn "$c" "$b" "$u" "$mmap_mode" "$override_ngl" "$kv_k" "$kv_v" || {
            _bench_stop "$_BENCH_PID"
            echo ""; return 1
        }
        # Record with post-remedy ngl/fit: a remedy relaunch changed the argv.
        _eff_ngl="${BENCH_NGL:-$_eff_ngl}"
        [[ "$_eff_ngl" == "auto" ]] && _fit="on"
        _live_sig=$(__autotune_live_signature bench "$c" "$b" "$u" "$mmap_mode" \
            "$_eff_ngl" "$kv_k" "$kv_v" "$_fit" "${BENCH_PARALLEL:-1}")
        __autotune_live_record "$_live_sig"
    fi

    local tps; tps=$(_bench_request_once "$mode" "$payload_file" "$bench_timeout") || tps=""
    if [[ -z "$tps" ]] && declare -f __autotune_oom_evidence >/dev/null \
        && __autotune_oom_evidence "${_BENCH_LOG:-}" "${_BENCH_PID:-}"; then
        declare -f _tac_dxg_record_oom_refusal >/dev/null && _tac_dxg_record_oom_refusal
    fi
    if [[ -z "$tps" ]]; then
        # A failed probe's server is never reused.
        _bench_stop "$_BENCH_PID"; __autotune_live_forget
        echo ""; return 1
    fi
    declare -f _tac_dxg_record_model_served >/dev/null && _tac_dxg_record_model_served
    echo "$tps"
    return 0
}

# _bench_multi_warm_card — warm the live server inside bench_once_multi when _BENCH_WARM_LABEL is set.
_bench_multi_warm_card() {
    rm -f "/tmp/at-warm-cold-$$" "/tmp/at-warm-notes-$$"
    [[ -n "${_BENCH_WARM_LABEL:-}" && "${AUTOTUNE_SELFTEST:-0}" != "1" ]] || return 0
    __AUTOTUNE_WARM_NOTES=""
    if __autotune_warm_card_twice "$_BENCH_WARM_LABEL" >&2; then
        printf '0\n' > "/tmp/at-warm-cold-$$"
    else
        printf '1\n' > "/tmp/at-warm-cold-$$"
    fi
    if [[ -n "${__AUTOTUNE_WARM_NOTES:-}" ]]; then
        printf '%s\n' "$__AUTOTUNE_WARM_NOTES" > "/tmp/at-warm-notes-$$"
    fi
    return 0
}

# _autotune_absorb_warm_state <flag_var> — absorb warm-up cold flag and notes from bench_ctx subshell.
_autotune_absorb_warm_state() {
    local _var="${1:-}" _cold="0" _note=""
    if [[ -r "/tmp/at-warm-cold-$$" ]]; then
        _cold=$(< "/tmp/at-warm-cold-$$")
    fi
    [[ "$_cold" == "1" ]] || _cold=0
    if [[ -n "$_var" ]]; then
        printf -v "$_var" '%s' "$_cold"
    fi
    if [[ -r "/tmp/at-warm-notes-$$" ]]; then
        _note=$(< "/tmp/at-warm-notes-$$")
        if [[ -n "$_note" ]]; then
            if [[ -n "${__AUTOTUNE_WARM_NOTES:-}" ]]; then
                __AUTOTUNE_WARM_NOTES+="; "
            fi
            __AUTOTUNE_WARM_NOTES+="$_note"
        fi
    fi
    rm -f "/tmp/at-warm-cold-$$" "/tmp/at-warm-notes-$$"
}

# _bench_report_samples <ctx> <mode> <attempts> <zero_n> <usable_n> [fail tokens...]
# Say what a multi-sample probe actually got.  "No usable sample" was the whole story for
# five sweeps on 2026-12-13: the caller printed it on every row and the log carried no token,
# because the failure class was computed in a subshell and discarded.  A partial sample set
# is reported too — a median resting on 3 of 5 is a weaker figure and must not read as 5.
_bench_report_samples() {
    local _c="${1:-0}" _mode="${2:-quick}" _attempts="${3:-0}" _zero="${4:-0}" _usable="${5:-0}"
    local _tokens="${*:6}"
    if (( _usable == 0 )); then
        warn "  probe: no usable sample at ctx $(fmt "$_c") (${_mode}, ${_attempts} attempt(s)):" \
             "fail tokens [${_tokens:-none}], zero-token answers [${_zero}]"
        warn "  probe: /tmp/at-metrics-$$ reads back as [$(last_fail_type)]"
        return 0
    fi
    if (( _usable < _attempts )); then
        warn "  probe: ${_usable} of ${_attempts} attempts produced a figure (${_zero} answered 0)" \
             "— this median rests on ${_usable}"
    fi
}

# _bench_collect_samples <samples> <mode> <payload-file> <timeout>
# Issue the probe N times and fill _BC_VALS (usable figures), _BC_ZERO (answers of 0 tokens),
# _BC_FAILS (the failure token of each attempt that produced no figure) and _BC_COLD (sample
# 1's metrics line).  Extracted from bench_once_multi (v219) so that function stays inside the
# §18.3 10.4 bound while every attempt is still accounted for.
_bench_collect_samples() {
    local _n="${1:-0}" _mode="${2:-quick}" _payload="${3:-}" _timeout="${4:-0}"
    local _i _v _ok
    _BC_VALS=(); _BC_ZERO=0; _BC_FAILS=(); _BC_COLD=""
    for ((_i = 0; _i < _n; _i++)); do
        # _bench_request_once runs in a command substitution, so the _BENCH_FAIL_TYPE it sets
        # never reaches this shell.  The class it WRITES to /tmp/at-metrics-$$ is the record,
        # so the token is read back from there rather than assumed (v219).
        _ok=1
        _v=$(_bench_request_once "$_mode" "$_payload" "$_timeout") || {
            _BC_FAILS+=("$(last_fail_type)")
            _ok=0
            _v=""
        }
        # Sample 1 is the only COLD one.  llama.cpp caches the prompt prefix, so
        if (( _i == 0 )); then
            # swallow-ok: missing metrics file on cold sample leaves _BC_COLD empty
            _BC_COLD="$(cat "/tmp/at-metrics-$$" 2>/dev/null || true)"
        fi
        # swallow-ok: bc error or empty _v yields 0 so sample is skipped
        _v=$(echo "$_v" | bc 2>/dev/null || echo "0")
        # swallow-ok: non-numeric _v safely evaluates positive check as false
        if [[ $(echo "$_v > 0" | bc 2>/dev/null || echo "0") == 1 ]]; then
            _BC_VALS+=("$_v")
        elif (( _ok == 1 )); then
            _BC_ZERO=$(( _BC_ZERO + 1 ))
        fi
    done
}

# bench_once_multi — single-server multi-sample bench (WSL2 dxgkrnl fix).
bench_once_multi() {
    local samples="$1" c="$2" b="$3" u="$4" mmap_mode="${5:-auto}" override_ngl="${6:-}"
    local mode="${7:-quick}" kv_k="${8:-q8_0}" kv_v="${9:-q8_0}"
    local tag="/tmp/at-vram-${MODEL}-${c}"
    # NOT the P1 snapshot: it must survive this (possibly P2) bench until
    # __autotune_eval_p1_clock judges P1 on it (v265).
    rm -f "/tmp/at-clock-$$" "/tmp/at-clock-raw-$$" \
        "/tmp/at-throttle-$$" "/tmp/at-probe-$$.json"

    _BENCH_FAIL_TYPE=""
    # cleanup_gpu failing is NOT an out-of-memory verdict: it means the card could not be
    # cleared, so the measurement never happened. Recording it as "oom" made the
    # certification descend past rows that were never tested and report a memory verdict
    # about a port that was still held (T-JARVIS-120). The type travels, so the caller's
    # message and the metrics file both name the real cause.
    local _eff_ngl="${override_ngl:-${BENCH_NGL:-999}}" _fit="${_BENCH_FIT_MODE:-off}"
    [[ "$_eff_ngl" == "auto" ]] && _fit="on"
    local _live_sig
    _live_sig=$(__autotune_live_signature bench "$c" "$b" "$u" "$mmap_mode" \
        "$_eff_ngl" "$kv_k" "$kv_v" "$_fit" "${BENCH_PARALLEL:-1}")
    local pf_info; pf_info=$(_bench_resolve_payload "$c" "$mode")
    local payload_file bench_timeout
    IFS='|' read -r payload_file bench_timeout <<< "$pf_info"
    if ! __autotune_live_reusable bench "$_live_sig"; then
        __autotune_live_forget
        if ! cleanup_gpu >&2; then
            _BENCH_FAIL_TYPE="cleanup_failed"
            echo "0|0|cleanup_failed" > "/tmp/at-metrics-$$"
            echo ""; return 1
        fi
        _bench_log_vram_after_clear "$tag"
        _bench_spawn "$c" "$b" "$u" "$mmap_mode" "$override_ngl" "$kv_k" "$kv_v" || {
            _bench_stop "$_BENCH_PID"
            echo ""; return 1
        }
        _eff_ngl="${BENCH_NGL:-$_eff_ngl}"
        [[ "$_eff_ngl" == "auto" ]] && _fit="on"
        _live_sig=$(__autotune_live_signature bench "$c" "$b" "$u" "$mmap_mode" \
            "$_eff_ngl" "$kv_k" "$kv_v" "$_fit" "${BENCH_PARALLEL:-1}")
        __autotune_live_record "$_live_sig"
    fi
    local _clk_pid="" _clk_stat=""
    if [[ "${AUTOTUNE_SELFTEST:-0}" != "1" ]] && command -v "${TAC_SMI_BIN:-nvidia-smi}" >/dev/null 2>&1; then
        # SAMPLER BEFORE THE WARM CARD (v295): the NVML stream must
        # initialise on an idle card -- started inside the filled
        # window its probe died at 15 s three windows running.  Idle
        # head samples are already dropped by the loaded-lines filter.
        # WHAT THE HOST WAS DOING DURING THE WINDOW, captured BEFORE it, so a window the clock
        # term demotes travels with the evidence that explains it (v228, defect (d)).  Every
        # previous clamp verdict made an OPERATOR read the Windows event log after the fact —
        # 2026-12-14's "13.60 vs 37.30, restart WSL, likely a dxgkrnl leak" had no dxgkrnl line
        # and three Kernel-Power 506 entries, and saying so costs one call here.
        warn "  host power at this clamp verdict: $(__autotune_host_power_evidence)"
        _bench_clock_sampler "${TAC_SMI_BIN:-nvidia-smi}" "/tmp/at-clock-raw-$$" &
        _clk_pid=$!
    fi
    _bench_multi_warm_card
    _bench_collect_samples "$samples" "$mode" "$payload_file" "$bench_timeout"
    local -a vals=("${_BC_VALS[@]}")
    local -a _sample_fails=("${_BC_FAILS[@]}")
    local _zero_n="$_BC_ZERO" _cold_metrics="$_BC_COLD"
    if [[ -n "$_clk_pid" ]]; then
        # swallow-ok: background clock sampler may have already exited
        kill "$_clk_pid" 2>/dev/null || true
        # swallow-ok: reap sampler before reading raw clock samples
        wait "$_clk_pid" 2>/dev/null || true
        # swallow-ok: missing/insufficient samples simply fall back to post-run smi query
        _clk_stat=$(__autotune_clock_state_from_samples "/tmp/at-clock-raw-$$" 2>/dev/null) || _clk_stat=""
        [[ -n "$_clk_stat" ]] && printf '%s\n' "$_clk_stat" > "/tmp/at-clock-$$"
        if [[ -s "/tmp/at-clock-raw-$$" ]]; then
            __autotune_clock_throttle_from_samples "/tmp/at-clock-raw-$$" > "/tmp/at-throttle-$$"
        fi
    fi
    if [[ ${#vals[@]} -eq 0 ]]; then
        _bench_stop "$_BENCH_PID"; __autotune_live_forget
    fi
    # Restore the cold sample's metrics (decode|prefill|accept...) for the callers.
    [[ -n "$_cold_metrics" ]] && printf '%s\n' "$_cold_metrics" > "/tmp/at-metrics-$$"

    if [[ ${#vals[@]} -eq 0 ]]; then
        # NAME THE FAILURE (v219).  The caller prints "produced no figure" and the row is
        # stamped INDICATIVE; with nothing else recorded, five sweeps on 2026-12-13 reported
        # that on every row and the log held no token for any of them.
        _bench_report_samples "$c" "$mode" "$samples" "$_zero_n" 0 "${_sample_fails[@]:-}"
        if declare -f __autotune_oom_evidence >/dev/null \
            && __autotune_oom_evidence "${_BENCH_LOG:-}" "${_BENCH_PID:-}"; then
            declare -f _tac_dxg_record_oom_refusal >/dev/null && _tac_dxg_record_oom_refusal
        fi
        echo ""; return 1
    fi
    _bench_report_samples "$c" "$mode" "$samples" "$_zero_n" "${#vals[@]}" "${_sample_fails[@]:-}"

    local tps
    if [[ ${#vals[@]} -eq 1 ]]; then
        tps="${vals[0]}"
    elif [[ $samples -eq 2 ]]; then
        # swallow-ok: bc error on 2-sample mean falls back cleanly to first sample
        tps=$(echo "scale=2; (${vals[0]}+${vals[1]})/${#vals[@]}" | bc -l 2>/dev/null || echo "${vals[0]}")
    else
        # Median of the survivors (LC_ALL=C sort keeps decimals locale-safe).
        tps=$(printf '%s\n' "${vals[@]}" | LC_ALL=C sort -n | awk '{a[NR]=$1} END { if (NR%2) print a[(NR+1)/2]; else printf "%.2f\n", (a[NR/2]+a[NR/2+1])/2 }')
    fi
    # swallow-ok: bc rounding error keeps raw tps string cleanly
    tps=$(echo "scale=2; $tps / 1" | bc -l 2>/dev/null || echo "$tps"); [[ -z "$tps" ]] && tps=0
    # Expose how many samples the figure really rests on (v85): the save used to stamp a
    printf '%s\n' "${#vals[@]}" > "/tmp/at-samples-$$"
    # AN UNREADABLE SPREAD MUST NOT READ AS A CLEAN ONE (v298, measured 2026-12-28).  Both halves
    # start empty, so when the helper prints nothing (a python that cannot import, a snapshot
    # without a `.venv`) `read -r a b` succeeds with two EMPTY strings: no warning, no value in
    # /tmp/at-spread-$$, and `_p1_certifies_without_p2` then refuses the row at its
    # `[[ "$_s" =~ ^[0-9] ]] || return 1` on grounds it never measured.  Measured on rows 10 and
    # 17 of the 2026-12-28 sweep: `_meas_drift_pct` was empty — exactly the case that function
    # exists to admit — and both were stamped INDICATIVE for a spread they never owed.
    _spread_full="" _spread=""
    # swallow-ok: the empty-spread warning below is this read's failure report
    read -r _spread_full _spread < <(__autotune_sample_spread "${vals[@]}") || true
    if [[ -z "$_spread" || -z "$_spread_full" ]]; then
        warn "  WARNING: the sample spread could not be computed for ${#vals[@]} sample(s)" \
             "— the p1-alone path will refuse this row; check the python tools.autotune runs under"
    fi
    if [[ "$_spread" != "$_spread_full" ]]; then
        # TO STDERR, NOT STDOUT (v225, measured 2026-12-13 21:26).  This function's stdout is
        # CAPTURED by its caller, so an `echo` here did not print a note — it became part of the
        # value.  Measured in row 2 of the 20:46 sweep: `winner: ctx=27,648 batch=1,024/512
        # note: sample spread 22.05% over all 5 samples, 1.48% over the middle 3 —` and, further
        # down, `ValueError: could not convert string to float: '  note: sample spread 22.05%…'`.
        # The spread variable then held the sentence instead of a number, so the p1-alone gate
        # could never see a spread it could compare and every row fell through to "second
        # position failed".  `warn` writes to stderr and joins its arguments.
        warn "  note: sample spread ${_spread_full}% over all ${#vals[@]} samples," \
             "${_spread}% over the middle $(( ${#vals[@]} - 2 )) (extremes excluded)"
    fi
    printf '%s\n' "$_spread" > "/tmp/at-spread-$$"
    printf '%s\n' "${vals[*]}" > "/tmp/at-spread-vals-$$"
    local _probe_th="0" _probe_pair _probe_py _probe_repo
    if __autotune_probe_throttled; then _probe_th="1"; fi
    if _probe_pair="$(_at_record_python)"; then
        _probe_py="${_probe_pair%%|*}"
        _probe_repo="${_probe_pair#*|}"
        local -a _wp_cmd=(
            -m tools.autotune_record write-probe
            --out "/tmp/at-probe-$$.json"
            --samples "${#vals[@]}"
            --spread-pct "${_spread:-}"
            --spread-vals "${vals[*]}"
            --clock-verdict "${_clk_stat:-}"
            --throttle-sw "$_probe_th"
            --tps "${tps:-0}"
        )
        # swallow-ok: non-fatal when venv pydantic is unavailable in minimal sandboxes; raw files stand
        PYTHONPATH="$_probe_repo" "$_probe_py" "${_wp_cmd[@]}" >/dev/null 2>&1 || true
    fi
    declare -f _tac_dxg_record_model_served >/dev/null && _tac_dxg_record_model_served
    echo "$tps"
    return 0
}

# __autotune_probe_throttled — 0 when the sampler's last share reached the thermal bound.
# The share file holds "throttled|total|pct" (v224).  The probe writer compared it to "1" for a
# day, so the probe record it writes said "not throttled" for a 100% cap — and
# __autotune_read_probe_meta, which the certification capture trusts, takes the flag from that
# record (v226, measured by tests/test_autotune_phase4_6_e2e.py::test_e2e_thermal_throttle_0x20…).
__autotune_probe_throttled() {
    local _f="/tmp/at-throttle-$$" _n=0 _d=0 _pct=0
    [[ -r "$_f" ]] || return 1
    # swallow-ok: an unreadable share answers "not throttled", the same direction as an absent file
    IFS='|' read -r _n _d _pct < "$_f" || true
    [[ "${_pct:-}" =~ ^[0-9]+$ ]] || return 1
    (( _pct >= ${LLM_AUTOTUNE_THERMAL_FRACTION_PCT:-50} ))
}

# bench_ctx — returns decode TPS on stdout, empty on failure. RC 0/1.
bench_ctx() {
    local c="$1" b="$2" u="$3" samples="${4:-1}" mmap_mode="${5:-auto}" override_ngl="${6:-}"
    local mode="${7:-quick}" kv_k="${8:-q8_0}" kv_v="${9:-q8_0}"
    _BENCH_FAIL_TYPE=""
    # THE RESET CARRIES A NAME (v223, measured 2026-12-13 21:0x).  This wrote an EMPTY line, so a
    # caller that read the class before a probe had written one saw "" and printed
    # `unclassified crash (no failure token recorded)` — measured at ctx 38,912 in the 20:46
    # sweep, on a launch that never reached a request (the file was the 1-byte newline this line
    # leaves).  "No probe has reported yet" is its own state with its own next step, and it must
    # not read as a crash.
    # swallow-ok: best-effort reset of transient metrics file before probe
    echo "0|0|probe_not_run" > "/tmp/at-metrics-$$" 2>/dev/null || true

    if [[ $samples -eq 1 ]]; then
        local tps; tps=$(bench_once "$c" "$b" "$u" "$mmap_mode" "$override_ngl" "$mode" "$kv_k" "$kv_v") || { echo ""; return 1; }
        # Pre-check tps=0 edge-cases that bc may miss (locale, trailing whitespace).
        if [[ -z "$tps" || "$tps" == "0" || "$tps" == "0.00" || "$tps" == "0,00" ]]; then
            echo "DEBUG: bench_once raw tps=[$tps] for ctx=$c — classified as OOM" >&2
            echo ""; return 1
        fi
        # swallow-ok: bc error yields 0 which is rejected as OOM cleanly below
        tps=$(echo "$tps" | bc 2>/dev/null || echo "0"); [[ -z "$tps" ]] && tps=0
        # swallow-ok: bc evaluation error rejects unparseable tps conservatively as OOM
        if [[ $(echo "$tps <= 0" | bc 2>/dev/null || echo "1") == 1 ]]; then
            echo "DEBUG: bc-evaluated tps=[$tps] for ctx=$c — classified as OOM" >&2
            echo ""; return 1
        fi
        # Phase 1: only check for actual OOM (0 tokens). TPS floor is applied
        echo "$tps"
        return 0
    fi

    # Multi-sample (samples >= 2): spawn ONE server and issue N requests
    local tps; tps=$(bench_once_multi "$samples" "$c" "$b" "$u" "$mmap_mode" "$override_ngl" "$mode" "$kv_k" "$kv_v") || { echo ""; return 1; }
    # Refinement: only check for actual OOM (0 tokens). TPS floor is applied
    echo "$tps"
    return 0
}

# _bench_ctx_batch_descend <ctx> <batch> <ubatch> [samples] [mmap] [ngl] [mode] [kv_k] [kv_v]
#
# bench_ctx, plus ONE retry at a smaller batch/ubatch when the failure was an OOM.
#
# WHY (2026-11-25, Wayne's decision "yes retry at lower batch on OOM").  An OOM was
# treated as a verdict on the whole (ctx, batch, ubatch) triple, so the sweep moved on
# and the model lost a window it had just served.  Measured on row 4 at 00:19: ctx
# 1,048,576 at 512/128 returned 28.80 tps and the same ctx at 1024 asked cudaMalloc for
# a 101,566 MiB compute buffer and died — the batch was too large, not the window.
#
# The retry runs at the SAME ctx, because that is the value being certified.  It writes
# the winning pair to /tmp/at-batch-win-$$ so the caller can adopt it; the function
# itself only reports the tps on stdout, like bench_ctx, so every existing `tps=$(...)`
# call site keeps working.  The ladder is a pure function in 11b
# (__autotune_batch_descent), so its arithmetic is unit-tested without a GPU.
# One rung only: a second descent spends a cycle the budget may not have, and the
# measured failure cleared on the first.
_bench_ctx_batch_descend() {
    local _c="$1" _b="$2" _u="$3"
    shift 3
    local _tps _pair _nb _nu
    rm -f "/tmp/at-batch-win-$$"
    _tps=$(bench_ctx "$_c" "$_b" "$_u" "$@") && { printf '%s\n' "$_tps"; return 0; }
    # Only an OOM earns the retry: a load failure, a crash or a timeout is not a
    # statement about the batch, and retrying it would spend a cycle to re-learn it.
    [[ "$(last_fail_type)" == "oom" ]] || return 1
    declare -f __autotune_batch_descent >/dev/null || return 1
    _pair=$(__autotune_batch_descent "$_b" "$_u")
    [[ -n "$_pair" ]] || return 1
    _nb="${_pair%%:*}" _nu="${_pair##*:}"
    warn "  OOM at batch ${_b}/${_u} — retrying the SAME ctx at ${_nb}/${_nu} before descending"
    _tps=$(bench_ctx "$_c" "$_nb" "$_nu" "$@") || return 1
    printf '%s:%s\n' "$_nb" "$_nu" > "/tmp/at-batch-win-$$"
    printf '%s\n' "$_tps"
    return 0
}

# _adopt_batch_win <b_var> <u_var> — update caller's batch/ubatch vars when batch descent won.
_adopt_batch_win() {
    [[ -r "/tmp/at-batch-win-$$" ]] || return 1
    local _wb="" _wu=""
    IFS=':' read -r _wb _wu < "/tmp/at-batch-win-$$"
    rm -f "/tmp/at-batch-win-$$"
    [[ "$_wb" =~ ^[0-9]+$ && "$_wu" =~ ^[0-9]+$ ]] || return 1
    printf -v "$1" '%s' "$_wb"
    printf -v "$2" '%s' "$_wu"
    return 0
}

# --- AUTOTUNE_SELFTEST: canned bench_ctx for decision-logic regression ---
if [[ "${AUTOTUNE_SELFTEST:-0}" == "1" ]]; then
    # Stub bench_ctx for selftest mode.
    bench_ctx() {
        local c="$1" b="$2" u="$3" samples="${4:-1}" mmap_mode="${5:-auto}" override_ngl="${6:-}"
        local mode="${7:-quick}"
        # THREADS-AWARE SELFTEST (2026-11-18): the thread probe compares two launches whose
        # ONLY difference is TUNE_THREADS, so a canned bench_ctx that ignores it would make
        # every selftest row "tie" and never prove the probe works.  _SELFTEST_THREAD_TPS
        # maps a thread count to the tps it should report; unset keeps the old behaviour.
        if [[ -n "${_SELFTEST_THREAD_TPS:-}" ]]
        then
            local _tp=""
            for _pair in $_SELFTEST_THREAD_TPS; do
                [[ "${_pair%%:*}" == "$TUNE_THREADS" ]] && _tp="${_pair##*:}"
            done
            if [[ -n "$_tp" ]]
            then
                echo "0|0|0|0|0|0" > "/tmp/at-metrics-$$"
                echo "$_tp"; return 0
            fi
        fi
        _BENCH_FAIL_TYPE=""
        # Optional OOM ceiling: _SELFTEST_OOM_ABOVE makes ctx beyond the
        if [[ -n "${_SELFTEST_OOM_ABOVE:-}" ]] && [[ $c -gt ${_SELFTEST_OOM_ABOVE} ]]; then
            echo ""; return 1
        fi
        # Optional hard-load-failure mode: _SELFTEST_LOAD_FAIL makes every bench
        if [[ -n "${_SELFTEST_LOAD_FAIL:-}" ]]; then
            echo "0|0|load_fail" > "/tmp/at-metrics-$$"
            echo ""; return 1
        fi
        # Optional LAUNCH-failure mode (DEF-024): _SELFTEST_LAUNCH_FAIL=<oom|unsupported|
        if [[ -n "${_SELFTEST_LAUNCH_FAIL:-}" ]]; then
            _BENCH_LOG="/tmp/at-${MODEL}-c${c}-b${b}.log"
            case "$_SELFTEST_LAUNCH_FAIL" in
                oom)
                    cat > "$_BENCH_LOG" <<'EOF'
llama_model_load: loading model from '/models/stub.gguf'
ggml_backend_cuda_buffer_type_alloc_buffer: allocating 61440.00 MiB on device 0: cudaMalloc failed: out of memory
llama_model_load: error loading model: unable to allocate CUDA0 buffer
CUDA error: out of memory
EOF
                    printf '0|0|oom\n' > "/tmp/at-metrics-$$" ;;
                unsupported)
                    cat > "$_BENCH_LOG" <<'EOF'
llama_model_load: loading model from '/models/stub.gguf'
llama_model_load: error loading model: unknown model architecture: 'gpt-oss'
llama_load_model_from_file: failed to load model
EOF
                    printf '0|0|load_fail\n' > "/tmp/at-metrics-$$" ;;
                launch)
                    cat > "$_BENCH_LOG" <<'EOF'
error while handling argument "--spec-ngram-mod-n-max": invalid argument: 16
usage: llama-server [options]
EOF
                    printf '0|0|oom\n' > "/tmp/at-metrics-$$" ;;
                *)
                    cat > "$_BENCH_LOG" <<'EOF'
terminate called after throwing an instance of 'std::runtime_error'
  what():  unexpected internal state
EOF
                    printf '0|0|oom\n' > "/tmp/at-metrics-$$" ;;
            esac
            _bench_record_failure "$c" "$b" "$u" "${override_ngl:-0}" "q8_0/q8_0"
            echo ""; return 1
        fi
        # Optional TPS-floor threshold: _SELFTEST_FLOOR_ABOVE makes ctx above
        local _st_tps="8.5"
        if [[ -n "${_SELFTEST_FLOOR_ABOVE:-}" ]]; then
            if [[ $c -gt ${_SELFTEST_FLOOR_ABOVE} ]]; then
                _st_tps="5.0"
            else
                _st_tps="12.0"
            fi
        fi
        # _SELFTEST_CERT_GAP_ABOVE / _SELFTEST_CERT_GAP_FACTOR model the 2026-09-17 defect:
        if [[ -n "${_SELFTEST_CERT_GAP_ABOVE:-}" ]] \
            && (( c >= _SELFTEST_CERT_GAP_ABOVE )) \
            && (( samples >= 5 )); then
            # swallow-ok: selftest division fallback preserves unscaled _st_tps cleanly
            _st_tps=$(echo "scale=2; $_st_tps / ${_SELFTEST_CERT_GAP_FACTOR:-4}" | bc -l 2>/dev/null || echo "$_st_tps")
        fi
        # _SELFTEST_SPEC_GAIN models a spec-decode win for the v174 recheck path:
        # tps scales and the metrics file reports draft acceptance, both keyed on
        # BENCH_SPEC_TYPE != off so the sweep, the winner record and the same-window
        # recheck all see a consistent arm.
        if [[ "${BENCH_SPEC_TYPE:-off}" != "off" && -n "${_SELFTEST_SPEC_GAIN:-}" ]]; then
            # swallow-ok: selftest scale fallback preserves unscaled _st_tps cleanly
            _st_tps=$(echo "scale=4; $_st_tps * $_SELFTEST_SPEC_GAIN" | bc -l 2>/dev/null || echo "$_st_tps")
            # _SELFTEST_SPEC_GAIN_DRAFT scales only model-based draft arms, so
            # a case can make the draft (not ngram) the greedy winner.
            if [[ "${BENCH_SPEC_TYPE:-}" == draft-* && -n "${_SELFTEST_SPEC_GAIN_DRAFT:-}" ]]; then
                # swallow-ok: selftest scale fallback preserves _st_tps cleanly
                _st_tps=$(echo "scale=4; $_st_tps * $_SELFTEST_SPEC_GAIN_DRAFT" | bc -l 2>/dev/null || echo "$_st_tps")
            fi
            # _SELFTEST_PROB_GAIN maps n_max to a further factor for the
            # probabilistic arm ("5:1.10 7:1.25"); SELECTION_ONLY makes the
            # factor vanish at recheck samples, modelling a selection win
            # that does not survive the same window.
            if [[ "${BENCH_SPEC_SAMPLING:-}" == "probabilistic" && -n "${_SELFTEST_PROB_GAIN:-}" ]] \
                && ! [[ "${_SELFTEST_PROB_SELECTION_ONLY:-0}" == "1" && "$samples" -gt 1 ]]; then
                local _pp=""
                for _pp in $_SELFTEST_PROB_GAIN; do
                    if [[ "${_pp%%:*}" == "${BENCH_SPEC_N_MAX:-}" ]]; then
                        # swallow-ok: selftest scale fallback preserves _st_tps cleanly
                        _st_tps=$(echo "scale=4; $_st_tps * ${_pp##*:}" | bc -l 2>/dev/null || echo "$_st_tps")
                    fi
                done
            fi
            echo "${_st_tps}|500.0||2.5|0.6|${BENCH_SPEC_N_MAX:-8}|${c}" > "/tmp/at-metrics-$$"
        else
            echo "${_st_tps}|500.0|0" > "/tmp/at-metrics-$$"
        fi
        # _SELFTEST_CERT_TAKES_LAST_CYCLE: the certification (samples >= 5) is ONE CUDA
        # context create/destroy, and it can be the spawn that reaches the ceiling.  The
        # canned curve spends nothing by itself, so without this no case could tell a guard
        # that discards such a row from one that saves it (measured 2026-12-03, row 1).
        if [[ "${_SELFTEST_CERT_TAKES_LAST_CYCLE:-0}" == "1" ]] && (( samples >= 5 )); then
            # swallow-ok: canned ledger write, best-effort like _bump_cuda_cycle
            printf '%s\n' "$CUDA_CYCLE_BUDGET" > "$_CUDA_CYCLE_FILE" 2>/dev/null
        fi
        echo "$_st_tps"
        return 0
    }
    # TTFT probe stubbed too — it launches a real server at the certified
    ttft_probe() {
        echo "250.0|120.0"
        return 0
    }
    # cleanup_gpu stubbed — its ~4s of kill/sleep/drop-cache cycles per call
    cleanup_gpu() {
        return 0
    }
fi

# Probe

BEST_TPS="0"; BEST_COMBO=""; BEST_CTX=0; ANY_OK=false
# Within-row collapse baseline (v144): the best quick probe this row has seen.  A fresh
# row has registry tps=0, so this is the only baseline the collapse guard can use there.
_ROW_BEST_QUICK_TPS="0"; _meas_collapse=0
# WHY a >=2x ratio was flagged, and the clock state that said so (v228).  clock = the card
# changed regime or sat clamped (not a collapse); degraded = the card held its clock and the
# tps still halved; unattributable = the clock state could not be read.
_COLLAPSE_CAUSE=""; _ROW_BEST_REGIME="unknown"; _ROW_BEST_REGIME_LOW=""
# Profile 1's prefill tok/s (filled-cache certification) and profile 2.
BEST_PREFILL="0"
# Profile 2 (interactive): config with the highest decode TPS anywhere in the
P2_TPS="0"; P2_CTX=0; P2_B=""; P2_U=""; P2_PREFILL="0"
# Set to 1 when the --load-mode none fallback produced the winner; the beam search,
MMAP_FALLBACK_USED=0

# Writes to BEST_TPS/BEST_COMBO/BEST_CTX/ANY_OK globals.
record_best() {
    local c=$1 tps=$2 b=$3 u=$4

    # Within-row collapse detector (v144).  The registry baseline is empty for a
    # first-time model, so the collapse guard had nothing to compare and a degraded
    # adapter was recorded as a slow model.  The row's OWN best quick probe is a
    # baseline that exists after the first probe: a >=2x drop between two quick probes
    # is the dxgkrnl signature (measured 2026-11-16: 7.84 -> 2.19 tps mid-row), not a
    # model property.  The flag is read by the guard before the profile save.
    # Shared-memory hosts only: the ngl ladder (discrete cards) deliberately probes
    # partial offload, which is legitimately slower, so a within-row drop there is not
    # evidence of degradation.  On a unified-memory box the ladder is skipped and the
    # KV sweep is the like-for-like comparison that caught the 2026-11-16 collapse.
    #
    # A RATIO IS NOT A CAUSE (v228, defect (a)).  The two probes are only comparable if they
    # ran in one clock regime, and this box's card does not stay in one: the row below read
    # 36.55 / 37.30 tps, then 18.43, then 13-14 for every later probe.  The 37 was the
    # boosted outlier and the 13s were the clamp.  Leaving the discrepancy to the save-time
    # guard is not enough: it flags the row and never reaches a SAVE, so the whole run is
    # thrown away.  The clock state of the probe that just finished is read here, and the
    # collapse flag is only set for a ratio the evidence actually supports.
    local _cl_low="" _cl_regime="" _cl_base_regime=""
    # THIS probe's own window, read once and used by both the guard and the baseline update.
    # A sample file that is gone yields an empty low end, which answers `unknown` — the
    # unattributable reading — rather than being assumed boosted.
    _cl_low=$(__autotune_clock_low_pct "/tmp/at-clock-raw-$$") || _cl_low=""
    _cl_regime=$(__autotune_probe_regime "${_cl_low:-}")
    if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]] \
        && __autotune_collapse_verdict "${_ROW_BEST_QUICK_TPS:-0}" "$tps"; then
        # The regime of the probe that set the baseline, compared with this one's.  A
        # baseline with no recorded regime (an older code path) is `unknown` — the
        # unattributable reading — never assumed boosted.
        _cl_base_regime="${_ROW_BEST_REGIME:-unknown}"
        _COLLAPSE_CAUSE=$(__autotune_collapse_cause "${_cl_base_regime}" "${_cl_regime}") \
            || _COLLAPSE_CAUSE="unattributable"
        _ROW_BEST_REGIME_LOW="$_cl_low"
        case "$_COLLAPSE_CAUSE" in
            clock)
                _meas_collapse=1
                warn "  ⚠ tps moved ${tps} tps vs ${_ROW_BEST_QUICK_TPS} tps earlier (>=2x) —" \
                     "the card's clock regime moved between them (earlier ${_cl_base_regime}," \
                     "this probe ${_cl_regime} at low end ${_cl_low:-unreadable}% of max, floor" \
                     "${AUTOTUNE_CLOCK_FLOOR_PCT}%): not a collapse, not a model property."
                ;;
            degraded)
                _meas_collapse=1
                warn "  ⚠ tps collapse within this row — ${tps} tps vs" \
                     "${_ROW_BEST_QUICK_TPS} tps earlier (>=2x drop), and BOTH probes held the" \
                     "clock floor (low end ${_cl_low}% of max): the card held its clock, so this is" \
                     "a degradation, not a regime change."
                ;;
            *)
                _meas_collapse=1
                warn "  ⚠ tps moved ${tps} tps vs ${_ROW_BEST_QUICK_TPS} tps earlier (>=2x) —" \
                     "the clock state of the probes could not be read (earlier" \
                     "${_cl_base_regime}, this probe ${_cl_regime}), so neither a collapse nor a" \
                     "regime change can be claimed."
                ;;
        esac
    fi
    # Every probe records its own regime, so the NEXT ratio has the like-for-like half it needs.
    # Best-tps only: the baseline is the probe the guard compares against.
    # swallow-ok: bc unavailable or unparseable reads 0, which leaves the baseline's regime untouched
    if [[ "$(echo "$tps >= ${_ROW_BEST_QUICK_TPS:-0}" | bc 2>/dev/null || echo 0)" == "1" ]]; then
        _ROW_BEST_REGIME="$_cl_regime"
        _ROW_BEST_REGIME_LOW="$_cl_low"
    fi
    # swallow-ok: an unusable bc leaves the baseline unchanged, which is the no-improvement answer
    if [[ $(echo "$tps > ${_ROW_BEST_QUICK_TPS:-0}" | bc 2>/dev/null || echo "0") == 1 ]]; then
        _ROW_BEST_QUICK_TPS=$tps
    fi

    # Profile 2 (interactive): highest decode TPS across every probed config,
    local _p2_gt _p2_eq _p2_cgt
    # swallow-ok: bc fallback 0 prevents spurious P2 update on unparseable throughput
    _p2_gt=$(echo "$tps > $P2_TPS" | bc 2>/dev/null || echo "0")
    # swallow-ok: bc fallback 0 skips tiebreak on unparseable throughput
    _p2_eq=$(echo "$tps == $P2_TPS" | bc 2>/dev/null || echo "0")
    # swallow-ok: bc fallback 0 skips context tiebreak on unparseable ctx
    _p2_cgt=$(echo "$c > $P2_CTX" | bc 2>/dev/null || echo "0")
    if [[ "$_p2_gt" == 1 ]] || { [[ "$_p2_eq" == 1 ]] && [[ "$_p2_cgt" == 1 ]]; }; then
        P2_TPS=$tps; P2_CTX=$c; P2_B=$b; P2_U=$u
    fi

    local above best_above
    # swallow-ok: bc fallback 0 treats unparseable throughput as below floor
    above=$(echo "$tps >= $MIN_TPS" | bc 2>/dev/null || echo "0")
    # swallow-ok: bc fallback 0 treats unparseable best throughput as below floor
    best_above=$(echo "$BEST_TPS >= $MIN_TPS" | bc 2>/dev/null || echo "0")

    # Rule 1: floor-meeting config always wins over a below-floor one.
    if [[ $above == 1 && $best_above == 0 ]]; then
        BEST_TPS=$tps; BEST_COMBO="$b:$u"; BEST_CTX=$c
        __autotune_capture_cert_spread
        return
    fi
    if [[ $above == 0 && $best_above == 1 ]]; then
        return  # keep current — it meets the floor, the candidate does not
    fi

    if [[ $above == 1 ]]; then
        # Rule 2: both meet floor → max ctx, tiebreak max TPS.
        local _r2_cgt _r2_ceq _r2_tgt
        # swallow-ok: bc fallback 0 skips ctx promotion on unparseable values
        _r2_cgt=$(echo "$c > $BEST_CTX" | bc 2>/dev/null || echo "0")
        # swallow-ok: bc fallback 0 skips equal-ctx tiebreak on unparseable values
        _r2_ceq=$(echo "$c == $BEST_CTX" | bc 2>/dev/null || echo "0")
        # swallow-ok: bc fallback 0 skips TPS tiebreak on unparseable values
        _r2_tgt=$(echo "$tps > $BEST_TPS" | bc 2>/dev/null || echo "0")
        if [[ "$_r2_cgt" == 1 ]] || { [[ "$_r2_ceq" == 1 ]] && [[ "$_r2_tgt" == 1 ]]; }; then
            BEST_TPS=$tps; BEST_COMBO="$b:$u"; BEST_CTX=$c
            __autotune_capture_cert_spread
        fi
    else
        # Rule 3: both below floor (best-effort) → max TPS, tiebreak max ctx.
        local _r3_tgt _r3_teq _r3_cgt
        # swallow-ok: bc fallback 0 skips TPS promotion on unparseable values
        _r3_tgt=$(echo "$tps > $BEST_TPS" | bc 2>/dev/null || echo "0")
        # swallow-ok: bc fallback 0 skips equal-TPS tiebreak on unparseable values
        _r3_teq=$(echo "$tps == $BEST_TPS" | bc 2>/dev/null || echo "0")
        # swallow-ok: bc fallback 0 skips ctx tiebreak on unparseable values
        _r3_cgt=$(echo "$c > $BEST_CTX" | bc 2>/dev/null || echo "0")
        if [[ "$_r3_tgt" == 1 ]] || { [[ "$_r3_teq" == 1 ]] && [[ "$_r3_cgt" == 1 ]]; }; then
            BEST_TPS=$tps; BEST_COMBO="$b:$u"; BEST_CTX=$c
            __autotune_capture_cert_spread
        fi
    fi
}

# last_fail_type — read the last bench's failure classification from the
last_fail_type() {
    # swallow-ok: missing metrics file returns empty classification string handled safely by caller
    cut -d'|' -f3 "/tmp/at-metrics-$$" 2>/dev/null | head -1
}

# _last_fail_label [fail_type] — map a bench_ctx failure token to its display label.
#
# The label must be DERIVED from the token, never asserted beside it.  Measured
# 2026-11-14 (Jarvis, life/defects/2026-11-14-autotune-oom-verdict-names-an-unseen-witness.md):
# this function used to end in `*) printf 'OOM'`, so EVERY unrecognised token — including
# the empty string, which is what an unread /tmp/at-metrics-$$ yields — was printed as
# `OOM`.  In autotune-20261107-004316-rows-...Sakura-Nemotron-3.5-Bolt-74B...log the
# harness wrote "no OOM evidence and no load-failure signature" on line 48 and then
# labelled the same attempt "OOM" on line 49, because the token was
# loader_crash_unknown and the catch-all overrode it.  A row marked OOM was therefore
# indistinguishable from a row marked OOM that actually saw one, and any downstream
# count of OOM failures was unreliable.
#
# `oom` is now the ONLY token that prints OOM.  An unknown token prints itself, so the
# next unclassified failure is visible as unclassified instead of being absorbed into
# the one label that carries a diagnosis.
_last_fail_label() {
    local _t="${1:-$(last_fail_type)}"
    case "$_t" in
        oom)                  printf '%s\n' "OOM" ;;
        load_fail)            printf '%s\n' "unsupported model" ;;
        incomplete_download)  printf '%s\n' "incomplete download (shard missing)" ;;
        window_timeout)       printf '%s\n' "readiness timeout" ;;
        # The three transport classes and the plumbing gap (v218).  Each is a DIFFERENT next
        # step, so none of them may collapse into "crash": a request timeout means the sample
        # was slower than the client bound, a truncated response means the server closed
        # mid-answer, a probe error is any other wire fault, and probe_no_metrics means the
        # probe died without writing — the case that printed "no failure token recorded".
        request_timeout)      printf '%s\n' "request timed out at the client bound" ;;
        response_truncated)   printf '%s\n' "server closed before the response completed" ;;
        probe_error)          printf '%s\n' "probe failed on the wire" ;;
        probe_not_run)        printf '%s\n' "probe did not run (the launch never reached a request)" ;;
        probe_no_metrics)     printf '%s\n' "probe wrote no metrics (plumbing gap, not the model)" ;;
        loader_crash_unknown) printf '%s\n' "unclassified crash" ;;
        "")                   printf '%s\n' "unclassified crash (no failure token recorded)" ;;
        *)                    printf '%s\n' "unclassified crash (token: $_t)" ;;
    esac
}

# _gguf_unrunnable — is the last failure one a SMALLER CTX cannot fix?
# @returns 0 for load_fail and incomplete_download, 1 for anything else (oom, empty).
#
# One predicate, because the ctx-walk call sites had each spelled the test as a literal
# `== "load_fail"`, and every one of them would have had to be found and edited by hand
# when incomplete_download was added — the listed-scope failure mode.  Shrinking the ctx
# is pointless for both: an unloadable file does not become loadable, and neither does
# a file that is not there.  Everything else still descends.
_gguf_unrunnable() {
    case "$(last_fail_type)" in
        load_fail|incomplete_download) return 0 ;;
        *) return 1 ;;
    esac
}

# _fail_label_for_unrunnable — the operator-facing per-line label for the two classes
# _gguf_unrunnable stops on.  Naming them apart is the whole point: "unsupported model"
# for a missing shard is the sentence AUTOTUNE-SHARD-001 exists to delete.
# @stdout the label; empty when the last failure is not one of these classes.
_fail_label_for_unrunnable() {
    case "$(last_fail_type)" in
        load_fail)           printf 'unsupported model' ;;
        incomplete_download) printf 'incomplete download (shard missing)' ;;
        *)                   printf '' ;;
    esac
}

# --- KV-quant certification gate (KVCACHE-CONSOLE-PROMPT-CACHE-001) ---
KV_CERTIFIED_PAIRS="q8_0/q8_0"

# The REFERENCE dtypes are eligible without a retrieval probe, and that is not a
KV_REFERENCE_TYPES="f16 f32 bf16"

# kv_pair_status <type_k> <type_v> — print "certified" when this pair may be
kv_pair_status() {
    local _pair="$1/$2" _c
    for _c in $KV_CERTIFIED_PAIRS; do
        if [[ "$_c" == "$_pair" ]]; then
            printf '%s\n' "certified"
            return 0
        fi
    done
    if [[ "$1" == "$2" ]] && [[ " $KV_REFERENCE_TYPES " == *" $1 "* ]]; then
        printf '%s\n' "certified"
        return 0
    fi
    printf '%s\n' "not eligible: no long-context retrieval validation (KVCACHE-QUANT-VALIDATE-001)"
}

# _log_sampler_policy_once — print the active decode sampler policy once per autotune row.
# A lookup that matched no row is NOT the same as a row with blank columns: the first
# means "the launch is running a different policy from the one this row serves with",
# and saying "columns 39/40 blank" there hides it (measured 2026-12-08, :2333's note).
_log_sampler_policy_once() {
    if [[ -z "${_SAMPLER_POLICY_LOGGED:-}" ]]; then
        _SAMPLER_POLICY_LOGGED=1
        local -a _policy_args=()
        mapfile -t _policy_args < <(_sampler_args "$MODEL_PATH")
        if (( ${#_policy_args[@]} > 0 )); then
            echo "  sampler: ${_policy_args[*]}   (registry columns 39/40)"
        elif [[ -n "$(__llm_registry_field "$(_sampler_registry_key "$MODEL_PATH")" name)" ]]; then
            echo "  sampler: none configured (registry columns 39/40 blank) — llama.cpp defaults apply"
        else
            echo "  sampler: NO registry row for '$(_sampler_registry_key "$MODEL_PATH")' —" \
                 "llama.cpp defaults apply, not this row's policy"
        fi
    fi
}

# __autotune_beam_anchors_flat <flat_pct> <tps...> — return 0 when >=2 anchors lie within flat_pct%.
__autotune_beam_anchors_flat() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    local _res
    _res=$(PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune beam-anchors-flat -- "$@") \
        || return 1
    _BEAM_MIN_TPS="${_res%%|*}"
    _BEAM_MAX_TPS="${_res##*|}"
    return 0
}

# __autotune_beam_round_improved <before_tps> <after_tps> [min_gain_pct] — 0 when after beats before by > min_gain_pct%.
__autotune_beam_round_improved() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune beam-round-improved \
        -- "${1:-0}" "${2:-0}" "${3:-2}"
}

# probe_upward — bounded ctx re-climb for a fixed config (quick benches).
probe_upward() {
    local _pc="$1" _pb="$2" _pu="$3" _pm="${4:-auto}" _pngl="${5:-$BENCH_NGL}"
    local _pkk="${6:-q8_0}" _pkv="${7:-q8_0}"
    local _tps _lo _hi=0 _steps=0 _mid _fail_label

    _log_sampler_policy_once

    _tps=$(bench_ctx "$_pc" "$_pb" "$_pu" 1 "$_pm" "$_pngl" "quick" "$_pkk" "$_pkv") || {
        _fail_label=$(_last_fail_label)
        echo "    ctx $(fmt "$_pc") - ${_fail_label}"
        return 1
    }
    echo "    ctx $(fmt "$_pc") - ${_tps} tps"
    record_best "$_pc" "$_tps" "$_pb" "$_pu"
    _lo=$_pc
    while [[ $_steps -lt 2 ]]; do
        _steps=$((_steps + 1))
        _pc=$(( _lo * 3 / 2 )); [[ $_pc -gt $MAX_CTX ]] && _pc=$MAX_CTX
        [[ $_pc -eq $_lo ]] && break
        _tps=$(_bench_ctx_batch_descend "$_pc" "$_pb" "$_pu" 1 "$_pm" "$_pngl" "quick" "$_pkk" "$_pkv") || {
            _hi=$_pc
            _fail_label=$(_last_fail_label)
            echo "    ctx $(fmt "$_pc") - ${_fail_label}: binary probe"
            break
        }
        _adopt_batch_win _pb _pu || :
        echo "    ctx $(fmt "$_pc") - ${_tps} tps - climbing"
        _lo=$_pc; record_best "$_lo" "$_tps" "$_pb" "$_pu"
    done
    if [[ $_hi -gt 0 ]] && [[ $(( _hi - _lo )) -ge 512 ]]; then
        _mid=$(( ( _lo + _hi ) / 2 / 512 * 512 ))
        [[ $_mid -eq $_lo ]] && return 0
        _tps=$(bench_ctx "$_mid" "$_pb" "$_pu" 1 "$_pm" "$_pngl" "quick" "$_pkk" "$_pkv") || {
            _fail_label=$(_last_fail_label)
            echo "    ctx $(fmt "$_mid") - ${_fail_label}"
            return 0
        }
        echo "    ctx $(fmt "$_mid") - ${_tps} tps"
        record_best "$_mid" "$_tps" "$_pb" "$_pu"
    fi
    return 0
}

# A QUEUED CI JOB MUST NOT BE ABLE TO START MID-ROW (2026-12-11).  The CI check in this
# script was a POINT-IN-TIME read of Runner.Worker: at 19:23 it saw none, the BATS job then
# began while row 2 was measuring, and the row saved as `indicative` — a detector, not a
# barrier.  A single-row run now does what the sweep already does: the gate decides whether
# CI is in flight (refuse/wait), and the listeners are then PARKED for the row, with
# clean-room's journal letting bin/ci-runner-guard.sh recover a hard-killed run.  A caller
# that already entered the clean-room (autotune-rows.sh) owns the hold, so this is
# standalone-only and its release is guarded the same way.
if (( ${_TAC_CLEANROOM_ENTERED:-0} != 1 )) \
    && [[ "${TAC_TEST_HERMETIC:-0}" != "1" ]] && [[ "${TAC_BENCH_HERMETIC:-0}" != "1" ]] \
    && declare -f _tac_ci_gate >/dev/null 2>&1; then
    if ! _tac_ci_gate; then
        _fail "CI is in flight - refusing; a row taken beside it cannot certify"
    fi
    if declare -f _tac_cleanroom_hold_runners >/dev/null 2>&1; then
        _ci_park_rc=0
        _tac_cleanroom_hold_runners || _ci_park_rc=$?
        if (( _ci_park_rc == 7 )); then
            _fail "a CI runner has a job IN FLIGHT - refusing to measure beside it"
        fi
        _AUTOTUNE_CI_PARKED=1
    fi
fi

_P1_CERT_OUTRANKED=0
_autotune_set_phase "Phase 1: ctx probe"
echo ""
echo "  ── Phase 1: context probe (empty-cache quick scan) ──"
for combo in "${COMBOS[@]}"; do
    IFS=':' read -r b u <<< "$combo"
    echo ""
    echo "  batch $(fmt "$b")/$(fmt "$u")"
    echo "  ---------------------"

    c0=$START_CTX
    if [[ $BEST_CTX -gt 0 ]]; then
        tps=$(bench_ctx "$BEST_CTX" "$b" "$u" 1) || tps=""
        if [[ -n $tps ]]; then
            echo "  ctx $(fmt "$BEST_CTX") - ${tps} tps"
            ANY_OK=true; record_best "$BEST_CTX" "$tps" "$b" "$u"
        else
            fail_label=$(_last_fail_label)
            echo "  ctx $(fmt "$BEST_CTX") - ${fail_label} with batch $(fmt "$b")/$(fmt "$u")"
        fi
        continue
    fi
    test_num=0; c=$c0; found=false; _ALL_LOAD_FAIL=true; _ABORT_COMBO_WALK=0
    while [[ $c -ge $MIN_CTX ]]; do
        test_num=$((test_num + 1))
        tps=$(_bench_ctx_batch_descend "$c" "$b" "$u" 1) || {
            _lft=$(last_fail_type)
            fail_label=$(_last_fail_label "$_lft")
            # STOP, do not halve, on a hard load failure, timeout, or unclassified crash:
            if _gguf_unrunnable; then
                break
            fi
            if [[ "$_lft" == "loader_crash_unknown" || "$_lft" == "window_timeout" ]]; then
                echo "  Test $test_num: ctx $(fmt "$c") - ${fail_label} (stopping descent)"
                _ALL_LOAD_FAIL=false
                _ABORT_COMBO_WALK=1
                break
            fi
            echo "  Test $test_num: ctx $(fmt "$c") - ${fail_label}: dropping to $(fmt $((c/2)))"
            _ALL_LOAD_FAIL=false
            _next_c=$((c/2)); [[ $_next_c -lt $MIN_CTX ]] && break; c=$_next_c; continue
        }
        _adopt_batch_win b u || :
        echo "  Test $test_num: ctx $(fmt "$c") - ${tps} tps"
        found=true; ANY_OK=true; _ALL_LOAD_FAIL=false
        record_best "$c" "$tps" "$b" "$u"

        # A below-floor decode is the memory bus, not the window (v176).  The 73.3 GiB row
        # measured 3.49 tps at ctx 12288 then 3.57 at 18432 — 96-98% of bandwidth/size
        # (3.64) and flat — yet the climb paid two more ~16-minute loads and a binary probe.
        # One rung WITHIN 30% of the all-weights ceiling is the verdict: record slow, do not
        # climb.  The lower bound matters: a 4 GiB model reading 5 tps (ceiling ~66) is not
        # at the bus wall, and stopping it would call a cold card a hardware limit.
        if [[ "$MODEL_MB" =~ ^[0-9]+$ ]] && (( MODEL_MB > 0 )); then
            # swallow-ok: bc error treats throughput as >= floor and continues climb safely
            if [[ $(echo "$tps < $MIN_TPS" | bc 2>/dev/null || echo "0") == 1 ]]; then
                _ceil_tps=$(awk -v mb="$MODEL_MB" -v bw="$MEM_BW_GB_S" 'BEGIN{printf "%.2f", bw*1000/mb}')
                if awk -v t="$tps" -v c="$_ceil_tps" \
                    'BEGIN{lo=(c+0)*0.70; hi=(c+0)*1.15; exit !(t+0 >= lo && t+0 <= hi)}'; then
                    echo "  Test $test_num: ctx $(fmt "$c") - ${tps} tps is at the all-weights ceiling" \
                         "(~${_ceil_tps} tps) — the bus, not the window, is the wall; stopping the climb"
                    if [[ "${HAS_MOE:-0}" == "1" ]]; then
                        echo "  (expert sparsity is not buying anything: this MoE streams every weight per token)"
                    fi
                    break
                fi
            fi
        fi

        # A certified row's own figure is the bar a re-tune must beat (v180, 2026-12-04).
        # The ceiling stop above is gated on tps < MIN_TPS, so a row that clears the floor
        # by 2% — row 5 measured 10.21 against a floor of 10 and a certified 13.57 — still
        # paid the climb.  One rung below the certified figure is the verdict: a larger
        # window that already costs throughput is not a candidate.
        #
        # LIKE FOR LIKE, OR NOT AT ALL (Wayne, 2026-12-13).  The certified figure was taken at
        # the row's RECORDED batch/ubatch; this probe is at ${b}/${u}.  Row 4 certified 42.15
        # tps at batch 4096/ubatch 1024 and the run probed 1024/256, read 11.92, and announced
        # that "the larger window already costs throughput" — a difference of batch, called a
        # difference of window.  When the coordinates differ the verdict is withheld and the
        # climb continues; only a matched pair may stop it.
        if __autotune_certified_outranks "$_row_meas_state" "$_tps" "$tps"; then
            _row_b=""; _row_u=""
            # swallow-ok: an absent column keeps the old stop — the registry cannot say
            _row_b=$(__llm_registry_field "$MODEL_FILE" batch 2>/dev/null) || _row_b=""
            # swallow-ok: same contract for the ubatch column, whose absence keeps the old stop
            _row_u=$(__llm_registry_field "$MODEL_FILE" ubatch 2>/dev/null) || _row_u=""
            if ! __autotune_cert_ctx_comparable "$_row_b" "$_row_u" "$b" "$u"
            then
                echo "  Test $test_num: ctx $(fmt "$c") - ${tps} tps is below the certified ${_tps} tps," \
                     "but that figure is at batch ${_row_b}/${_row_u} and this probe is at ${b}/${u} —" \
                     "not like for like; climbing instead of stopping"
            else
                echo "  Test $test_num: ctx $(fmt "$c") - ${tps} tps is BELOW the certified ${_tps} tps" \
                     "at ctx $(fmt "$_ctx") — the larger window already costs throughput; stopping the climb"
                _P1_CERT_OUTRANKED=1
                break
            fi
        fi

        # Always climb past the first success (fixed 2026-09-14): START_CTX
        lo=$c; hi=0; c=$((c * 3 / 2)); [[ $c -gt $MAX_CTX ]] && c=$MAX_CTX
        while true; do
            [[ $c -eq $lo ]] && break
            test_num=$((test_num + 1))
            _bench_ctx_batch_descend "$c" "$b" "$u" 1 > /tmp/at-tps-$$; rc=$?
            # swallow-ok: missing temp tps file yields empty string caught cleanly below
            tps=$(cat /tmp/at-tps-$$ 2>/dev/null)
            # REF: ubuntu-console card b564d801 — bench_ctx can return rc=0 with tps=0
            if [[ $rc -ne 0 ]] || [[ -z "$tps" || "$tps" == "0" || "$tps" == "0.00" || "$tps" == "0,00" ]]; then
                hi=$c
                fail_label=$(_last_fail_label)
                if [[ -n "$tps" && "$tps" == "0" ]]; then
                    echo "  Test $test_num: ctx $(fmt "$c") - 0 tps (${fail_label}): binary probe $(fmt $(( (lo+hi)/2/512*512 )))"
                else
                    echo "  Test $test_num: ctx $(fmt "$c") - ${fail_label}: binary probe $(fmt $(( (lo+hi)/2/512*512 )))"
                fi
                break
            fi
            _adopt_batch_win b u || :
            lo=$c; record_best "$lo" "$tps" "$b" "$u"
            # Capacity-first (2026-08-27, Wayne): the climb does NOT stop on
            echo "  Test $test_num: ctx $(fmt "$c") - ${tps} tps - climbing to $(fmt $((c*3/2)))"
            c=$((c * 3 / 2)); [[ $c -gt $MAX_CTX ]] && c=$MAX_CTX
        done

        # If first step-up OOM'd and TPS was marginal (< 25), skip binary probe.
        # swallow-ok: bc error treats BEST_TPS as non-marginal and allows refinement probe
        if [[ $hi -gt 0 ]] && [[ $(echo "$BEST_TPS < 25" | bc 2>/dev/null || echo "0") == 1 ]]; then
            echo "  (TPS marginal, no binary probe needed)"
        else
        # Binary probe between lo (working) and hi (OOM) — max 5 steps
        prev_c=-1; probe_count=0
        while [[ $((hi - lo)) -ge 512 ]] && [[ $probe_count -lt 5 ]]; do
            probe_count=$((probe_count + 1))
            nsamples=1
            [[ $probe_count -gt 1 ]] && nsamples=2   # double-sample in refinement zone
            c=$(( (lo + hi) / 2 / 512 * 512 ))
            [[ $c -eq $prev_c ]] && break
            prev_c=$c
            test_num=$((test_num + 1))
            bench_ctx "$c" "$b" "$u" "$nsamples" > /tmp/at-tps-$$; rc=$?
            # swallow-ok: missing temp tps file yields empty string caught on next line
            tps=$(cat /tmp/at-tps-$$ 2>/dev/null)
            if [[ $rc -ne 0 ]]; then
                hi=$c
                fail_label=$(_last_fail_label)
                echo "  Test $test_num: ctx $(fmt "$c") - ${fail_label}"
            else
                lo=$c; record_best "$lo" "$tps" "$b" "$u"
                echo "  Test $test_num: ctx $(fmt "$c") - ${tps} tps"
            fi
        done
        fi
        break
    done
    if [[ $found == false ]]; then
        fail_label=$(_last_fail_label)
        [[ $_ALL_LOAD_FAIL == true ]] && fail_label="unsupported model"
        # No attempt at all is NOT a model verdict.  _ALL_LOAD_FAIL is initialised
        if [[ $test_num -eq 0 ]]; then
            fail_label="PROBE BUG (no ctx attempted)"
            echo "  WARNING: START_CTX=$(fmt "$START_CTX") < MIN_CTX=$(fmt "$MIN_CTX") — the probe never ran. This is a probe-bounds bug, NOT an unsupported model." >&2
        fi
        echo "  Test $test_num: ctx $(fmt "$c") - ${fail_label} - model cannot run at any ctx"
        # Early abort: if the model never loaded at any ctx (load_fail at every
        if [[ $_ALL_LOAD_FAIL == true ]]; then
            echo "  (model cannot be loaded — skipping remaining combos)"
            break
        fi
        if [[ "${_ABORT_COMBO_WALK:-0}" == "1" ]]; then
            echo "  (unclassified crash on default load — skipping remaining combos)"
            break
        fi
    fi
done

# --- mmap fallback ---
_probe_no_mmap_climb() {
    local _lo="$1" _b="$2" _u="$3" _c _tps _rc _fl
    _c=$((_lo * 3 / 2)); [[ $_c -gt $MAX_CTX ]] && _c=$MAX_CTX
    while true; do
        [[ $_c -eq $_lo ]] && break
        bench_ctx "$_c" "$_b" "$_u" 1 "off" > /tmp/at-tps-$$; _rc=$?
        # swallow-ok: missing metrics temp file reads empty, which triggers the failure branch below
        _tps=$(cat /tmp/at-tps-$$ 2>/dev/null)
        if [[ $_rc -ne 0 ]]; then
            _fl=$(_last_fail_label)
            echo "  ctx $(fmt "$_c") - ${_fl}"
            break
        fi
        _lo=$_c; record_best "$_lo" "$_tps" "$_b" "$_u"
        echo "  ctx $(fmt "$_c") - ${_tps} tps - climbing to $(fmt $((_c*3/2)))"
        _c=$((_c * 3 / 2)); [[ $_c -gt $MAX_CTX ]] && _c=$MAX_CTX
    done
}

# probe_no_mmap — retry the probe with --load-mode none after default (mmap) loads fail.
probe_no_mmap() {
    echo ""
    echo "  default (mmap) load failed at all ctx — retrying with --load-mode none"
    echo ""
    _ALL_LOAD_FAIL=true
    local _abort_no_mmap=0
    _P1_CERT_OUTRANKED=0
_autotune_set_phase "Phase 1: ctx probe"
echo ""
echo "  ── Phase 1: context probe (empty-cache quick scan) ──"
for combo in "${COMBOS[@]}"; do
        IFS=':' read -r b u <<< "$combo"
        echo "  batch $(fmt "$b")/$(fmt "$u")  (--load-mode none)"
        echo "  ---------------------"

        c=$START_CTX; found=false
        while [[ $c -ge $MIN_CTX ]]; do
            tps=$(bench_ctx "$c" "$b" "$u" 1 "off") || {
                local _lft _next_c
                _lft=$(last_fail_type)
                fail_label=$(_last_fail_label "$_lft")
                # Same stop-on-load-fail rule as the mmap walk: an unloadable GGUF
                if _gguf_unrunnable; then
                    break
                fi
                if [[ "$_lft" == "loader_crash_unknown" || "$_lft" == "window_timeout" ]]; then
                    echo "  ctx $(fmt "$c") - ${fail_label} (stopping descent)"
                    _ALL_LOAD_FAIL=false
                    _abort_no_mmap=1
                    break
                fi
                echo "  ctx $(fmt "$c") - ${fail_label}: dropping to $(fmt $((c/2)))"
                _ALL_LOAD_FAIL=false
                _next_c=$((c/2)); [[ $_next_c -lt $MIN_CTX ]] && break; c=$_next_c; continue
            }
            echo "  ctx $(fmt "$c") - ${tps} tps"
            found=true; ANY_OK=true; _ALL_LOAD_FAIL=false; MMAP_FALLBACK_USED=1
            record_best "$c" "$tps" "$b" "$u"
            _probe_no_mmap_climb "$c" "$b" "$u"
            break
        done
        # Likewise early-abort remaining combos in the fallback path
        if [[ $_ALL_LOAD_FAIL == true ]]; then
            echo "  (model cannot be loaded even with --load-mode none — aborting)"
            break
        fi
        if (( _abort_no_mmap == 1 )); then
            echo "  (unclassified crash with --load-mode none — aborting)"
            break
        fi
    done
}

# A model that never loaded at any ctx (a load_fail at every step) is un-runnable
if [[ $ANY_OK == false && ${_ALL_LOAD_FAIL:-true} != true ]]; then
    probe_no_mmap
fi

_cuda_guard_or_exit

# --- Beam search over batch/ubatch at the winning ctx ---
EFFECTIVE_MMAP="auto"
[[ $MMAP_FALLBACK_USED == 1 ]] && EFFECTIVE_MMAP="off"
if [[ $ANY_OK == true && -n $BEST_COMBO ]] && [[ $BEST_CTX -gt 0 ]] \
    && (( MODEL_MB >= 65536 )) && [[ "${LLM_AUTOTUNE_BEAM_LARGE:-0}" != "1" ]]; then
    IFS=':' read -r BEST_B BEST_U <<< "$BEST_COMBO"
    _autotune_set_phase "Phase 2: beam search (skipped)"
    echo ""
    echo "  ── Phase 2: beam search: skipped for ${MODEL_MB} MiB model (keeping ${BEST_B}/${BEST_U};" \
         "set LLM_AUTOTUNE_BEAM_LARGE=1 to override) ──"
elif [[ $ANY_OK == true && -n $BEST_COMBO ]] && [[ $BEST_CTX -gt 0 ]]; then
    IFS=':' read -r BEST_B BEST_U <<< "$BEST_COMBO"

    BATCHES=()
    UBATCHES=()
    # ANCHORS ARE HIGHEST-FIRST (Wayne, 2026-12-13), from the one function that owns that
    # order.  Neighbours still walk the axis arrays in their own ascending order, so the
    # index arithmetic in beam_neighbors is unchanged.
    mapfile -t ANCHORS < <(__autotune_anchors "$MODEL_MB" "${_HOST_AVAIL_MB:-0}" \
        "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}")
    # A BOX MAY DECLARE ITS OWN GRID (v216).  The two axes are read as a PAIR, because batch
    # and ubatch are not independent — ubatch is the compute chunk inside a batch, and a grid
    # that pairs the large batch with the small ubatch measures a configuration the serving
    # lane would never use.  Declared in config/hosts.d/<box>.conf:
    #   LLM_AUTOTUNE_BATCHES="512 1024 2048"   LLM_AUTOTUNE_UBATCHES="128 256 512"
    if [[ -n "${LLM_AUTOTUNE_BATCHES:-}" && -n "${LLM_AUTOTUNE_UBATCHES:-}" ]]; then
        read -r -a BATCHES <<< "${LLM_AUTOTUNE_BATCHES}"
        read -r -a UBATCHES <<< "${LLM_AUTOTUNE_UBATCHES}"
        if (( ${#BATCHES[@]} != ${#UBATCHES[@]} )); then
            echo "  grid: LLM_AUTOTUNE_BATCHES and LLM_AUTOTUNE_UBATCHES differ in length" \
                 "(${#BATCHES[@]} vs ${#UBATCHES[@]}) — falling back to the built-in grid"
            BATCHES=(); UBATCHES=()
        fi
    fi
    if (( ${#BATCHES[@]} == 0 )); then
    if [[ $MODEL_MB -lt 1000 ]]; then
        BATCHES=(1024 2048 4096); UBATCHES=(256 512 1024)
    else
        BATCHES=(512 1024 2048); UBATCHES=(128 256 512)
        # The 4096/1024 axis is admitted only where the host has room — the same gate
        # __autotune_anchors applies, so the anchor and the grid agree.
        if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]] \
            && (( ${_HOST_AVAIL_MB:-0} > 65536 )); then
            BATCHES+=(4096); UBATCHES+=(1024)
        fi
    fi
    fi

    # Candidate space, gated by ctx (big batches need big compute buffers) — built HIGHEST
    # FIRST as well, because a fallback that takes its first candidates takes the top of the
    # grid, not the bottom.
    SPACE=()
    _b=""; _u=""
    for (( _bi = ${#BATCHES[@]} - 1; _bi >= 0; _bi-- )); do
        _b="${BATCHES[$_bi]}"
        [[ $BEST_CTX -lt 8192 && $_b -gt 1024 ]] && continue
        [[ $BEST_CTX -lt 16384 && $_b -gt 1536 ]] && continue
        for (( _ui = ${#UBATCHES[@]} - 1; _ui >= 0; _ui-- )); do
            _u="${UBATCHES[$_ui]}"
            [[ $_u -le $_b ]] || continue
            SPACE+=("${_b}:${_u}")
        done
    done

    declare -A SEEN=()
    declare -A COMBO_TPS=()
    if [[ -n "${BEST_COMBO:-}" && -n "${BEST_TPS:-}" ]]; then
        SEEN["$BEST_COMBO"]=1
        COMBO_TPS["$BEST_COMBO"]="$BEST_TPS"
    fi
    BEAM=()
    FRONTIER=()

    _autotune_set_phase "Phase 2: beam search"
    echo ""
    echo "  ── Phase 2: beam search at ctx=$(fmt "$BEST_CTX")  (batch/ubatch, empty-cache) ──"
    echo "  ---------------------"

    # Evaluate one batch/ubatch candidate in the beam search space.
    beam_eval() {
        local key="$1"
        [[ -n "${SEEN[$key]:-}" ]] && return
        _cuda_guard_or_exit
        SEEN[$key]=1
        local _b2 _u2 tps fail_label
        IFS=':' read -r _b2 _u2 <<< "$key"
        tps=$(bench_ctx "$BEST_CTX" "$_b2" "$_u2" 1) || tps=""
        if [[ -n $tps ]]; then
            echo "  combo $_b2/$_u2 - ${tps} tps"
            COMBO_TPS[$key]="$tps"
            record_best "$BEST_CTX" "$tps" "$_b2" "$_u2"
        else
            fail_label=$(_last_fail_label)
            echo "  combo $_b2/$_u2 - ${fail_label}"
        fi
    }

    # Print the top-scoring beam candidates in descending TPS order.
    beam_top() {
        local k t above
        for k in "${!COMBO_TPS[@]}"; do
            t="${COMBO_TPS[$k]}"
            above=0
            # swallow-ok: bc fallback 0 keeps unparseable t below floor for beam ranking
            [[ $(echo "$t >= $MIN_TPS" | bc 2>/dev/null || echo "0") == 1 ]] && above=1
            printf '%s|%s|%s\n' "$above" "$t" "$k"
        done | sort -t'|' -k1,1nr -k2,2nr | head -n "$BEAM_WIDTH" | cut -d'|' -f3
    }

    # Enumerate neighbouring batch/ubatch candidates around a beam seed.
    beam_neighbors() {
        local key="$1"
        local _b3 _u3 bi=0 ui=0 _i _nb _nu
        local -a out=()
        IFS=':' read -r _b3 _u3 <<< "$key"
        for _i in "${!BATCHES[@]}"; do
            [[ "${BATCHES[$_i]}" == "$_b3" ]] && bi=$_i && break
        done
        for _i in "${!UBATCHES[@]}"; do
            [[ "${UBATCHES[$_i]}" == "$_u3" ]] && ui=$_i && break
        done
        [[ $bi -gt 0 ]] && out+=("${BATCHES[$((bi-1))]}:$_u3")
        [[ $bi -lt $(( ${#BATCHES[@]} - 1 )) ]] && out+=("${BATCHES[$((bi+1))]}:$_u3")
        [[ $ui -gt 0 ]] && out+=("$_b3:${UBATCHES[$((ui-1))]}")
        [[ $ui -lt $(( ${#UBATCHES[@]} - 1 )) ]] && out+=("$_b3:${UBATCHES[$((ui+1))]}")
        # Diagonal moves jump the grid toward higher-throughput corners.
        [[ $bi -gt 0 && $ui -gt 0 ]] && out+=("${BATCHES[$((bi-1))]}:${UBATCHES[$((ui-1))]}")
        [[ $bi -lt $(( ${#BATCHES[@]} - 1 )) && $ui -lt $(( ${#UBATCHES[@]} - 1 )) ]] \
            && out+=("${BATCHES[$((bi+1))]}:${UBATCHES[$((ui+1))]}")
        printf '%s\n' "${out[@]}"
    }

    # Filter anchors to the ctx-gated space.
    FILTERED_ANCHORS=()
    _a=""; _sk=""
    for _a in "${ANCHORS[@]}"; do
        for _sk in "${SPACE[@]}"; do
            [[ "$_sk" == "$_a" ]] && FILTERED_ANCHORS+=("$_a") && break
        done
    done
    if [[ ${#FILTERED_ANCHORS[@]} -eq 0 ]]; then
        FILTERED_ANCHORS=("${SPACE[@]:0:4}")
    fi
    _a2=""
    for _a2 in "${FILTERED_ANCHORS[@]}"; do
        beam_eval "$_a2"
    done

    # Surrogate exploration (v247): greedy neighbours only confirm the
    # anchor prior. Ask the GP/EI surrogate which unprobed combo is
    # worth a quick probe next, bounded and fail-soft — any failure
    # (no python, no suggestion, already seen) keeps the beam order.
    _surr_probes="${LLM_AUTOTUNE_SURROGATE_PROBES:-2}"
    [[ "$_surr_probes" =~ ^[0-9]+$ ]] || _surr_probes=2
    _surr_i=0
    while (( _surr_i < _surr_probes )); do
        if ! _cuda_budget_has_headroom "$(( _POST_CERT_RESERVE + 2 ))"; then
            echo "  surrogate: stopping to preserve CUDA cycle budget"
            break
        fi
        _surr_space=""; _surr_measured=""; _surr_seen=""
        for _sk in "${SPACE[@]}"; do
            _surr_space="${_surr_space:+$_surr_space,}$_sk"
        done
        for _sk in "${!COMBO_TPS[@]}"; do
            _surr_measured="${_surr_measured:+$_surr_measured,}$_sk=${COMBO_TPS[$_sk]}"
        done
        for _sk in "${!SEEN[@]}"; do
            _surr_seen="${_surr_seen:+$_surr_seen,}$_sk"
        done
        _surr_next=""
        if declare -F __autotune_surrogate_next_combo >/dev/null 2>&1; then
            _sa=("$_surr_space" "$_surr_measured" "$_surr_seen")
            # swallow-ok: surrogate lookup is advisory and fails soft to empty
            _surr_next="$(__autotune_surrogate_next_combo "${_sa[@]}" 2>/dev/null)" || _surr_next=""
        fi
        if [[ -z "$_surr_next" || -n "${SEEN[$_surr_next]:-}" ]]; then
            echo "  surrogate: no new combo suggested — keeping beam order"
            break
        fi
        echo "  surrogate suggests $_surr_next (GP/EI over ${#COMBO_TPS[@]} provisional probes)"
        beam_eval "$_surr_next"
        _surr_i=$(( _surr_i + 1 ))
    done

    _beam_flat_pct="${LLM_AUTOTUNE_BEAM_FLAT_PCT:-5}"
    _beam_min_gain_pct="${LLM_AUTOTUNE_BEAM_MIN_GAIN_PCT:-2}"
    _BEAM_MIN_TPS=""; _BEAM_MAX_TPS=""
    if (( ${#COMBO_TPS[@]} >= 2 )) && __autotune_beam_anchors_flat "$_beam_flat_pct" "${COMBO_TPS[@]}"; then
        echo "  beam search: anchors flat (${_BEAM_MIN_TPS}-${_BEAM_MAX_TPS} tps," \
             "<=${_beam_flat_pct}% spread) — skipping neighbor rounds"
    else
        mapfile -t BEAM < <(beam_top)
        _round=0
        while [[ $_round -lt $BEAM_ROUNDS ]] && [[ ${#BEAM[@]} -gt 0 ]]; do
            if ! _cuda_budget_has_headroom "$(( _POST_CERT_RESERVE + 2 ))"; then
                echo "  beam search: stopping neighbor rounds to preserve CUDA cycle budget"
                break
            fi
            _round=$((_round + 1))
            _round_best_before="${BEST_TPS:-0}"
            _seed_beam=("${BEAM[@]}")
            if (( ${#BEAM[@]} >= 2 )) \
                && ! __autotune_beam_round_improved "${COMBO_TPS[${BEAM[1]}]:-0}" \
                    "${COMBO_TPS[${BEAM[0]}]:-0}" "$_beam_min_gain_pct"; then
                _seed_beam=("${BEAM[0]}")
            fi
            FRONTIER=()
            _bk=""; _nk=""; _in=0; _dup=0
            for _bk in "${_seed_beam[@]}"; do
                while IFS= read -r _nk; do
                    [[ -n $_nk ]] || continue
                    _in=0
                    for _sk in "${SPACE[@]}"; do
                        [[ "$_sk" == "$_nk" ]] && _in=1 && break
                    done
                    [[ $_in == 1 ]] || continue
                    [[ -n "${SEEN[$_nk]:-}" ]] && continue
                    _dup=0
                    _fk=""
                    for _fk in "${FRONTIER[@]}"; do
                        [[ "$_fk" == "$_nk" ]] && _dup=1 && break
                    done
                    [[ $_dup == 1 ]] && continue
                    FRONTIER+=("$_nk")
                done < <(beam_neighbors "$_bk")
            done
            (( ${#FRONTIER[@]} > 0 )) || break
            _nk2=""
            for _nk2 in "${FRONTIER[@]}"; do
                beam_eval "$_nk2"
            done
            if ! __autotune_beam_round_improved "$_round_best_before" "${BEST_TPS:-0}" "$_beam_min_gain_pct"; then
                echo "  beam search: converged at ${BEST_COMBO//:/\/} (${BEST_TPS} tps" \
                     "— <${_beam_min_gain_pct}% gain in round ${_round})"
                break
            fi
            _nb2=()
            while IFS= read -r _nk3; do _nb2+=("$_nk3"); done < <(beam_top)
            if [[ "${_nb2[*]:-}" == "${BEAM[*]}" ]]; then break; fi
            BEAM=("${_nb2[@]}")
        done
    fi

    # The beam winner may enable a higher ctx ceiling (smaller ubatch → less
    if [[ -n $BEST_COMBO ]]; then
        IFS=':' read -r BEST_B BEST_U <<< "$BEST_COMBO"
        echo "  beam winner: batch $(fmt "$BEST_B")/$(fmt "$BEST_U") at ctx $(fmt "$BEST_CTX")" \
             "— ${BEST_TPS} tps (empty-cache quick probe)"
        _log_sampler_policy_once
        if (( BEST_CTX < MAX_CTX )); then
            echo "  re-climbing ctx for combo $(fmt "$BEST_B")/$(fmt "$BEST_U")"
            probe_upward "$BEST_CTX" "$BEST_B" "$BEST_U" "$EFFECTIVE_MMAP"
        else
            echo "  re-climbing ctx: skipped — already at max ctx $(fmt "$MAX_CTX")"
        fi
    fi
fi

if [[ "${AUTOTUNE_SELFTEST:-0}" != "1" ]] && [[ $ANY_OK == true ]] \
    && __autotune_should_keep_certified_early "$_P1_CERT_OUTRANKED" "$_row_meas_state" \
        "$_tps" "$BEST_TPS" "${HAS_MTP:-0}" "${HAS_DFLASH:-0}"; then
    _autotune_depth_confirm_advisory

    _autotune_set_phase "Summary"
    echo ""
    echo "  ── Summary & save ──"
    echo "  --------------------"
    echo "  keeping the certified row early: best this run ${BEST_TPS} tps at ctx $(fmt "$BEST_CTX")" \
         "is slower than the certified ${_tps} tps at ctx $(fmt "$_ctx")" \
         "— skipping Phases 3-6 to save time & CUDA cycles"
    END_TS=$(date -u '+%H:%M:%S')
    DURATION=$(( $(date +%s) - START_EPOCH ))
    printf '  time:    %s \u2192 %s UTC  (%dm %ds)\n' \
        "$START_TS" "$END_TS" $((DURATION/60)) $((DURATION%60))
    _autotune_print_saved_row
    echo ""
    echo "============================================="
    [[ -z "${LLM_AUTOTUNE_RESULT_FILE:-}" ]] && echo "  done"
    exit 0
fi

_cuda_guard_or_exit

# --- n_gpu_layers / KV-quant sweep (the "almost fits" band) ---
# Sync discrete-card OOM remedy state from subshell spawns into parent state before Phase 3/4.
if [[ -r "/tmp/at-remedy-$$" ]]; then
    while IFS='=' read -r _rk _rv; do
        case "$_rk" in
            BENCH_NGL) BENCH_NGL="$_rv" ;;
            BENCH_N_CPU_MOE)
                BENCH_N_CPU_MOE="$_rv"
                BENCH_MOE_FLAG=(--n-cpu-moe "$_rv")
                ;;
            *) ;;
        esac
    done < "/tmp/at-remedy-$$"
fi
WIN_NGL="$BENCH_NGL"; WIN_KVK="q8_0"; WIN_KVV="q8_0"
BAND_MIN_MB=$(awk -v f="$EFFECTIVE_POOL_MB" -v fr="$NGL_BAND_FRAC" 'BEGIN{printf "%d", f*fr}')
if [[ $ANY_OK == true && -n $BEST_COMBO ]] && [[ $MODEL_MB -ge $BAND_MIN_MB ]]; then
    _autotune_set_phase "Phase 3: ngl/kv sweep"
    IFS=':' read -r BEST_B BEST_U <<< "$BEST_COMBO"

    # ngl candidates: skip completely on shared-memory hosts (full_only) and when
    # BENCH_NGL already covers all layers (llama.cpp clamps -ngl 999 to _n_layers).
    NGL_CANDIDATES=()
    # SHARED-MEMORY HOSTS GET NO LADDER (2026-11-03).  The ladder exists for a discrete
    if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]]
    then
        echo "  - Layer offload: Keeping full offload (unified memory detected)"
    else
        _nl_ok=0
        if [[ "${_n_layers:-}" =~ ^[0-9]+$ ]] && [[ "$BENCH_NGL" =~ ^[0-9]+$ ]] \
            && (( BENCH_NGL >= _n_layers )); then
            _nl_ok=1
        fi
        if [[ "$BENCH_NGL" != "999" ]] && (( _nl_ok == 0 )); then
            NGL_CANDIDATES+=("999")
        fi
        if [[ -n "${_n_layers:-}" ]] && [[ "$_n_layers" =~ ^[0-9]+$ ]] && [[ $_n_layers -gt 1 ]]; then
            for _frac in 3 1; do
                _ngl_cand=$(( _n_layers * _frac / 4 ))
                [[ $_ngl_cand -lt 1 ]] && _ngl_cand=1
                [[ "$_ngl_cand" != "$BENCH_NGL" ]] || continue
                _dup=0
                for _existing in "${NGL_CANDIDATES[@]:-}"; do
                    [[ "$_existing" == "$_ngl_cand" ]] && _dup=1 && break
                done
                (( _dup )) || NGL_CANDIDATES+=("$_ngl_cand")
            done
            unset _frac _ngl_cand _dup _existing
        fi
    fi

    if [[ ${#NGL_CANDIDATES[@]} -gt 0 ]]; then
        echo ""
        echo "  n_gpu_layers sweep (band) at ctx=$(fmt "$BEST_CTX")  [${NGL_CANDIDATES[*]}]"
        echo "  ---------------------"
        _ngl=""
        for _ngl in "${NGL_CANDIDATES[@]}"; do
            _cuda_guard_or_exit
            _before="$BEST_CTX|$BEST_TPS"
            echo "  ngl=$_ngl:"
            # swallow-ok: failing ngl rung leaves _after == _before so candidate band continues
            probe_upward "$BEST_CTX" "$BEST_B" "$BEST_U" "$EFFECTIVE_MMAP" "$_ngl" "q8_0" "q8_0" || true
            _after="$BEST_CTX|$BEST_TPS"
            [[ "$_after" != "$_before" ]] && WIN_NGL="$_ngl"
        done
    fi

    # KV-quant candidates: e.g. "q8_0/q8_0 q4_0/q4_0" — the default pair was
    KV_PAIRS=()
    _pair=""
    for _pair in $KV_QUANTS; do
        _kk="${_pair%%/*}"; _kv="${_pair##*/}"
        [[ "$_kk" == "$WIN_KVK" && "$_kv" == "$WIN_KVV" ]] && continue
        _kv_status=$(kv_pair_status "$_kk" "$_kv")
        if [[ "$_kv_status" != "certified" ]]; then
            # Print the GATE's reason, not a sentence of our own.  kv_pair_status can refuse
            # for different causes, and a fixed message replaced the one fact that tells an
            # operator which: measured 2026-11-14, the sweep said "Skipped (requires
            # retrieval validation test)" while the gate's answer carries the card id
            # (KVCACHE-QUANT-VALIDATE-001) and any future cause it learns to name.
            echo "  - KV Cache ($_kk/$_kv): Skipped -- $_kv_status"
            continue
        fi
        KV_PAIRS+=("$_pair")
    done
    unset _kv_status

    if [[ ${#KV_PAIRS[@]} -gt 0 ]]; then
        echo ""
        echo "  KV-quant sweep (band) at ctx=$(fmt "$BEST_CTX")  [${KV_PAIRS[*]}]"
        echo "  ---------------------"
        _pair=""
        for _pair in "${KV_PAIRS[@]}"; do
            _cuda_guard_or_exit
            _kk="${_pair%%/*}"; _kv="${_pair##*/}"
            _before="$BEST_CTX|$BEST_TPS"
            echo "  cache k=$_kk v=$_kv:"
            # swallow-ok: failing KV-quant rung leaves _after == _before so remaining pairs test
            probe_upward "$BEST_CTX" "$BEST_B" "$BEST_U" "$EFFECTIVE_MMAP" "$WIN_NGL" "$_kk" "$_kv" || true
            _after="$BEST_CTX|$BEST_TPS"
            if [[ "$_after" != "$_before" ]]; then WIN_KVK="$_kk"; WIN_KVV="$_kv"; fi
        done
    fi
fi

_cuda_guard_or_exit

# --- Phase 4: filled-cache TPS floor recovery ---
if [[ $ANY_OK == true && -n $BEST_COMBO ]]; then
    IFS=':' read -r BEST_B BEST_U <<< "$BEST_COMBO"
    _autotune_set_phase "Phase 4: filled cert (p1)"
    echo ""
    echo "  ── Phase 4: filled-cache TPS floor recovery & certification ──"
    echo "  ---------------------"
    _dc=$BEST_CTX
    _ft=""
    # 1 = Phase 4 itself concluded the row is below the floor at every rung it walked (flat
    # curve or min ctx reached).  The post-certification descent below must not re-walk it.
    _P4_TOO_SLOW=0
    _P4_CERT_DONE=0
    _cert=""
    _p4_fast_path=0
    if [[ "${AUTOTUNE_SELFTEST:-0}" != "1" ]] \
        && awk -v t="${BEST_TPS:-0}" -v m="${MIN_TPS:-10}" 'BEGIN{exit !(t+0 >= m*2)}'; then
        _p4_fast_path=1
        echo "  fast-path: quick probe ${BEST_TPS} tps >= 2x floor (${MIN_TPS})" \
             "— running 5-sample filled certification directly"
        _FAST_REJECT=0
        _P1_WARM_COLD=0
        rm -f "/tmp/at-served-ctx-$$"
        _BENCH_WARM_LABEL="p1"
        _cert=$(_bench_ctx_batch_descend "$_dc" "$BEST_B" "$BEST_U" 5 \
            "$EFFECTIVE_MMAP" "$WIN_NGL" "filled" "$WIN_KVK" "$WIN_KVV") || _cert=""
        _BENCH_WARM_LABEL=""
        _autotune_absorb_warm_state _P1_WARM_COLD
        if _adopt_batch_win BEST_B BEST_U; then
            BEST_COMBO="${BEST_B}:${BEST_U}"
        fi
        if [[ -n "$_cert" ]] && awk -v a="$_cert" 'BEGIN{exit !(a+0 > 0)}'; then
            _served_now=""
            [[ -r "/tmp/at-served-ctx-$$" ]] && _served_now=$(< "/tmp/at-served-ctx-$$")
            _fd2="" _fp2="" _ff2="" _fa2="" _fr2="" _fb2="" _served2=""
            if [[ -r "/tmp/at-metrics-$$" ]]; then
                # swallow-ok: EOF or short read on metrics file leaves trailing fields empty
                IFS='|' read -r _fd2 _fp2 _ff2 _fa2 _fr2 _fb2 _served2 < "/tmp/at-metrics-$$" || true
            fi
            [[ -n "${_served_now:-}" ]] && _served2="$_served_now"
            if [[ "${_served2:-}" =~ ^[0-9]+$ ]] && (( _served2 > 0 )); then
                AUTOTUNE_SERVED_CTX=$_served2
            fi
            BEST_CTX=$_dc; BEST_TPS=$_cert; BEST_PREFILL="${_fp2:-0}"
            __autotune_capture_cert_spread
            _pok=0
            if [[ $MIN_PREFILL_TPS == 0 ]] \
                || awk -v p="${BEST_PREFILL:-0}" -v m="$MIN_PREFILL_TPS" 'BEGIN{exit !(p+0 >= m+0)}'; then
                _pok=1
            fi
            if (( _pok == 1 )); then
                _P4_CERT_DONE=1
            else
                _ft="$_cert"
            fi
        fi
    fi

    if (( _P4_CERT_DONE == 0 )); then
        if (( _p4_fast_path == 0 )) || [[ -n "$_ft" ]]; then
            # TPS-first (2026-08-29, Wayne): the certified ctx is the highest ctx
            if [[ -z "$_ft" ]]; then
                _FAST_REJECT=1
                _ft=$(_bench_ctx_batch_descend "$_dc" "$BEST_B" "$BEST_U" 1 \
                    "$EFFECTIVE_MMAP" "$WIN_NGL" "filled" "$WIN_KVK" "$WIN_KVV") || _ft=""
                if _adopt_batch_win BEST_B BEST_U; then
                    BEST_COMBO="${BEST_B}:${BEST_U}"
                fi
            fi
        fi
        # swallow-ok: bc error treats empty/invalid _ft as failed filled run below
        if [[ -n $_ft ]] && [[ $(echo "$_ft > 0" | bc 2>/dev/null || echo "0") == 1 ]]; then
            _fp="0"
            # swallow-ok: missing metrics file leaves prefill at 0 safely
            IFS='|' read -r _fd _fp _ff < "/tmp/at-metrics-$$" 2>/dev/null || true
            echo "  ctx $(fmt "$_dc") - filled ${_ft} tps (prefill $(fmtf "${_fp:-0}") tok/s)"
            BEST_CTX=$_dc; BEST_TPS=$_ft; BEST_PREFILL="${_fp:-0}"
            _dok=0; _pok=0
            # swallow-ok: bc error leaves _dok at 0 conservatively
            [[ $(echo "$_ft >= $MIN_TPS" | bc 2>/dev/null || echo "0") == 1 ]] && _dok=1
            if [[ $MIN_PREFILL_TPS == 0 ]]; then
                _pok=1
            else
                # swallow-ok: bc error leaves _pok at 0 conservatively
                [[ $(echo "${_fp:-0} >= $MIN_PREFILL_TPS" | bc 2>/dev/null || echo "0") == 1 ]] && _pok=1
            fi
            if [[ $_dok == 0 || $_pok == 0 ]]; then
                echo "  below TPS floor at capacity ctx $(fmt "$_dc")" \
                 "— descending to the highest ctx that sustains ${MIN_TPS} tps"
                # Candidates are pre-built (descending, and including this row's PREVIOUS
                _flat=0 _prev_tps=$_ft
                # The ladder is computed ONCE, from the ctx that failed, so capture it before the
                _dc_from=$_dc
                while IFS= read -r _dc; do
                    _cuda_guard_or_exit
                    _ft=$(bench_ctx "$_dc" "$BEST_B" "$BEST_U" 1 "$EFFECTIVE_MMAP" "$WIN_NGL" \
                        "filled" "$WIN_KVK" "$WIN_KVV") || _ft=""
                    # swallow-ok: bc error skips unparseable filled sample safely
                    if [[ -n $_ft ]] && [[ $(echo "$_ft > 0" | bc 2>/dev/null || echo "0") == 1 ]]; then
                        # swallow-ok: missing metrics file leaves prefill at 0 safely
                        IFS='|' read -r _fd _fp _ff < "/tmp/at-metrics-$$" 2>/dev/null || true
                        echo "  ctx $(fmt "$_dc") - filled ${_ft} tps (prefill $(fmtf "${_fp:-0}") tok/s)"
                        BEST_CTX=$_dc; BEST_TPS=$_ft; BEST_PREFILL="${_fp:-0}"
                        _dok=0; _pok=0
                        # swallow-ok: bc error leaves _dok at 0 conservatively
                        [[ $(echo "$_ft >= $MIN_TPS" | bc 2>/dev/null || echo "0") == 1 ]] && _dok=1
                        if [[ $MIN_PREFILL_TPS == 0 ]]; then
                            _pok=1
                        else
                            # swallow-ok: bc error leaves _pok at 0 conservatively
                            [[ $(echo "${_fp:-0} >= $MIN_PREFILL_TPS" | bc 2>/dev/null || echo "0") == 1 ]] && _pok=1
                        fi
                        if [[ $_dok == 1 && $_pok == 1 ]]; then
                            echo "  ✓ floor met at ctx $(fmt "$_dc") — certifying this as the usable ctx"
                            break
                        fi
                        if [[ $_dok == 0 ]]; then
                            # swallow-ok: bc's own failure is the "no improvement" answer below, which fails safe (the walk continues)
                            if [[ $(echo "$_ft > $_prev_tps * 1.10" | bc -l 2>/dev/null || echo "0") == 1 ]]
                            then
                                _flat=0
                            else
                                _flat=$((_flat + 1))
                            fi
                            _prev_tps=$_ft
                            if (( _flat >= 2 )); then
                                echo "  tps is flat across ctx (no >10% gain in 2 descents) — stopping the walk early"
                                break
                            fi
                        fi
                    fi
                done < <(__autotune_descent_candidates "$_dc_from" "$MIN_CTX" "$PREV_CERT_CTX")
                if [[ $_dok == 0 || $_pok == 0 ]]; then
                    _P4_TOO_SLOW=1
                    if (( _flat >= 2 )); then
                        echo "  ⚠ below floor and flat across ctx — too slow (walk stopped early)"
                        echo "    recording best-effort config (max TPS) for capability profiling"
                    else
                        echo "  ⚠ below floor$(__autotune_floor_miss_note "$BEST_CTX" "$MIN_CTX")" \
                            "— too slow for our purposes; recording best-effort config"
                    fi
                fi
            fi
        else
            _FAST_REJECT=0
            fail_label=$(_last_fail_label)
            echo "  ctx $(fmt "$_dc") - filled ${fail_label} (capacity ctx failed the filled load — descending once)"
            # The capacity ctx failed the FILLED load (memory pressure at fill) — fall back to a
            _dc_from=$_dc
            while IFS= read -r _dc; do
                _cuda_guard_or_exit
                _ft=$(bench_ctx "$_dc" "$BEST_B" "$BEST_U" 3 "$EFFECTIVE_MMAP" "$WIN_NGL" \
                    "filled" "$WIN_KVK" "$WIN_KVV") || _ft=""
                # swallow-ok: bc error skips unparseable filled sample during descent
                if [[ -n $_ft ]] && [[ $(echo "$_ft > 0" | bc 2>/dev/null || echo "0") == 1 ]]; then
                    # swallow-ok: missing metrics file leaves prefill at 0 safely
                    IFS='|' read -r _fd _fp _ff < "/tmp/at-metrics-$$" 2>/dev/null || true
                    echo "  ctx $(fmt "$_dc") - filled ${_ft} tps (prefill $(fmtf "${_fp:-0}") tok/s)"
                    BEST_CTX=$_dc; BEST_TPS=$_ft; BEST_PREFILL="${_fp:-0}"
                    break
                fi
            done < <(__autotune_descent_candidates "$_dc_from" "$MIN_CTX" "$PREV_CERT_CTX")
        fi

        # Final certification: multi-sample (median) at the winner for the
        # This is a spawn of its own and it is the row's one ESSENTIAL launch, so it gets the
        # same pre-spawn gate every phase boundary has (v175): a ledger already at the ceiling
        # must refuse here, where nothing has been certified yet, instead of overshooting with
        # the last sample of a row it would then have to discard.
        _cuda_guard_or_exit
        _FAST_REJECT=0
        # The p1 sample becomes the drift anchor, so warm the live server inside bench_once_multi
        # before sampling begins (v181 — previously ran before _bench_spawn with no server listening).
        _P1_WARM_COLD=0
        # swallow-ok: best-effort reset of transient /tmp/at-served-ctx file
        : > "/tmp/at-served-ctx-$$" 2>/dev/null || rm -f "/tmp/at-served-ctx-$$" 2>/dev/null || true
        _BENCH_WARM_LABEL="p1"
        _cert=$(bench_ctx "$BEST_CTX" "$BEST_B" "$BEST_U" 5 "$EFFECTIVE_MMAP" "$WIN_NGL" \
            "filled" "$WIN_KVK" "$WIN_KVV") || _cert=""
        _BENCH_WARM_LABEL=""
        _autotune_absorb_warm_state _P1_WARM_COLD
        # The ctx the server ACTUALLY served, captured by bench_ctx from its live server.
        # swallow-ok: absent served-ctx file falls back to metrics-line value below
        _served_now=$(cat "/tmp/at-served-ctx-$$" 2>/dev/null || true)
        # swallow-ok: missing metrics file leaves prefill/served2 defaults safely
        IFS='|' read -r _fd2 _fp2 _ff2 _fa2 _fr2 _fb2 _served2 < "/tmp/at-metrics-$$" 2>/dev/null || true
        [[ -n "${_served_now:-}" ]] && _served2="$_served_now"
        if [[ "${_served2:-}" =~ ^[0-9]+$ ]] && (( _served2 > 0 )); then
            AUTOTUNE_SERVED_CTX=$_served2
        fi
        # swallow-ok: bc error skips promotion when _cert is unparseable
        if [[ -n $_cert ]] && [[ $(echo "$_cert > 0" | bc 2>/dev/null || echo "0") == 1 ]]; then
            BEST_TPS=$_cert
            BEST_PREFILL="${_fp2:-0}"
            __autotune_capture_cert_spread
        fi
    fi

    if [[ -n "$_cert" ]] && awk -v a="$_cert" 'BEGIN{exit !(a+0 > 0)}'; then
        echo "  certified (p1, ${_CERT_SAMPLES_N:-5} samples, filled cache): ${BEST_TPS} tps" \
             "(prefill $(fmtf "${BEST_PREFILL:-0}") tok/s${_CERT_SPREAD_PCT:+, spread ${_CERT_SPREAD_PCT}%})"
        if [[ -n "${_CERT_SPREAD_VALS:-}" ]]; then
            echo "    samples: ${_CERT_SPREAD_VALS}"
        fi
        if [[ "${_ROW_BEST_QUICK_TPS:-0}" =~ ^[0-9]+([.][0-9]+)?$ ]] \
            && awk -v q="${_ROW_BEST_QUICK_TPS:-0}" -v c="${BEST_TPS:-0}" \
                'BEGIN{exit !(q > 0 && c > 0 && (q - c > c * 0.03 || c - q > c * 0.03))}'; then
            echo "    note: empty-cache quick peak was ${_ROW_BEST_QUICK_TPS} tps;" \
                 "sustained filled-cache decode is ${BEST_TPS} tps"
        fi
    fi

    # POST-CERTIFICATION FLOOR DESCENT (2026-09-17).  Phase 4's floor gate judges every rung
    # from ONE sample, so a rung can pass it and then certify below the floor on the 5-sample
    # median; this walk finds the window that holds the floor under the SAME measurement.
    # It is for that gap ONLY: a row Phase 4 already judged too slow (_P4_TOO_SLOW) has no
    # window left to find, and re-walking it burned 13 spawns on 2026-11-19 (v149).
    _cert_below_floor=0
    # swallow-ok: bc fallback 0 keeps certification if BEST_TPS cannot be compared to floor
    _cert_below_floor=$(echo "${BEST_TPS:-0} < $MIN_TPS" | bc 2>/dev/null || echo "0")
    if [[ "${_P4_TOO_SLOW:-0}" != "1" ]] \
        && [[ $BEST_CTX -gt $MIN_CTX ]] \
        && [[ "$_cert_below_floor" == 1 ]]; then
        echo "  certified ${BEST_TPS} tps is below the floor at ctx $(fmt "$BEST_CTX")" \
            "— descending at the certification's sample count"
        _cert_from=$BEST_CTX
        _cert_flat=0 _cert_prev=$BEST_TPS
        # WHAT THE WALK OFFERED, VISITED AND MEASURED (v234).  Measured 2026-12-15 19:15: the
        # walk visited one window out of the ten its ladder offered and stopped without saying
        # why, and the summary then reported the FAILED capacity figure as the row's verdict.
        # Counting the three makes a short walk legible in its own log instead of a question
        # for the operator, and lets the below-floor line quote the best window actually tried.
        _cert_offered=0 _cert_visited=0 _cert_low=""
        _cert_best_ctx=$BEST_CTX _cert_best_tps=$BEST_TPS
        _cert_stop=""
        # THE LADDER'S SIZE, COUNTED SEPARATELY (v235).  v234 counted "offered" by incrementing
        # inside the loop, so it could never exceed the windows visited — measured 23:19, a walk
        # that broke on its first candidate printed "1 window(s) of 1 offered" for a ladder of
        # ten, which reads as "there was only one window" and is exactly the wrong impression.
        # The generator is pure arithmetic, so pricing the ladder costs nothing.
        _cert_total=$(__autotune_descent_candidates "$_cert_from" "$MIN_CTX" "$PREV_CERT_CTX" | wc -l)
        while IFS= read -r _cert_dc; do
            _cert_offered=$((_cert_offered + 1))
            _cert_visited=$((_cert_visited + 1))
            _cert_low=$_cert_dc
            _cuda_guard_or_exit
            # swallow-ok: best-effort reset of transient /tmp/at-served-ctx file
            : > "/tmp/at-served-ctx-$$" 2>/dev/null || rm -f "/tmp/at-served-ctx-$$" 2>/dev/null || true
            _BENCH_WARM_LABEL="p1"
            _cert_t=$(bench_ctx "$_cert_dc" "$BEST_B" "$BEST_U" 5 \
                "$EFFECTIVE_MMAP" "$WIN_NGL" "filled" "$WIN_KVK" "$WIN_KVV") || _cert_t=""
            _BENCH_WARM_LABEL=""
            _autotune_absorb_warm_state _P1_WARM_COLD
            # swallow-ok: bc fallback 0 treats unparseable post-cert sample as failed load
            if [[ -z "$_cert_t" ]] || [[ $(echo "${_cert_t:-0} > 0" | bc 2>/dev/null || echo "0") != 1 ]]; then
                echo "  ctx $(fmt "$_cert_dc") — filled load failed (cause=${_BENCH_FAIL_TYPE:-unclassified})," \
            "continuing down"
                continue
            fi
            # swallow-ok: missing metrics file leaves prefill at 0 cleanly
            IFS='|' read -r _cert_d _cert_p _cert_f < "/tmp/at-metrics-$$" 2>/dev/null || true
            echo "  ctx $(fmt "$_cert_dc") - filled ${_cert_t} tps (prefill $(fmtf "${_cert_p:-0}") tok/s)"
            # The best filled figure this walk saw, floor met or not: the row's verdict may not
            # be its worst rung (v234).
            # swallow-ok: bc error on an unparseable figure keeps the previous best
            if [[ $(echo "${_cert_t} > $_cert_best_tps" | bc -l 2>/dev/null || echo "0") == 1 ]]; then
                _cert_best_ctx=$_cert_dc _cert_best_tps=$_cert_t
            fi
            # swallow-ok: bc error keeps walking rather than prematurely declaring floor met
            if [[ $(echo "$_cert_t >= $MIN_TPS" | bc 2>/dev/null || echo "0") == 1 ]]; then
                BEST_CTX=$_cert_dc; BEST_TPS=$_cert_t; BEST_PREFILL="${_cert_p:-0}"
                __autotune_capture_cert_spread
                # swallow-ok: missing served-ctx file skips updating AUTOTUNE_SERVED_CTX cleanly
                _cert_served=$(cat "/tmp/at-served-ctx-$$" 2>/dev/null || true)
                if [[ "${_cert_served:-}" =~ ^[0-9]+$ ]] && (( _cert_served > 0 )); then
                    AUTOTUNE_SERVED_CTX=$_cert_served
                fi
                echo "  ✓ floor met at ctx $(fmt "$_cert_dc") — certifying this as the usable ctx"
                _cert_stop="floor met"
                break
            fi
            # The same flat-curve stop Phase 4 uses: two rungs with no >10% gain means a
            # smaller window will not reach the floor either, so stop spending spawns.
            # swallow-ok: bc's own failure is the "no improvement" answer, which stops the walk (the cheap side)
            if [[ $(echo "$_cert_t > $_cert_prev * 1.10" | bc -l 2>/dev/null || echo "0") == 1 ]]; then
                _cert_flat=0
            else
                _cert_flat=$((_cert_flat + 1))
            fi
            _cert_prev=$_cert_t
            if (( _cert_flat >= 2 )); then
                echo "  tps is flat across ctx at the certification's sample count — stopping the walk early"
                _cert_stop="flat across ctx"
                break
            fi
        done < <(__autotune_descent_candidates "$_cert_from" "$MIN_CTX" "$PREV_CERT_CTX")
        # NO WALK ENDS SILENTLY (v234).  Every exit above names itself; an exit with no reason
        # is the ladder running out, which is now said in those words rather than left to be
        # inferred from an absent line.
        [[ -z "$_cert_stop" ]] && _cert_stop="the ladder ran out"
        echo "  descent ended at ctx $(fmt "$_cert_low") after ${_cert_visited} window(s)" \
            "of ${_cert_total:-0} offered — ${_cert_stop}"
        # THE ROW'S VERDICT IS ITS BEST MEASURED WINDOW, not its worst (v234): the summary
        # below says "recording best-effort config (max TPS)", so the figure it records has to
        # be the max TPS this walk actually saw.
        # swallow-ok: bc error on an unparseable figure keeps the capacity-cfg figure
        if [[ $(echo "$_cert_best_tps > $BEST_TPS" | bc -l 2>/dev/null || echo "0") == 1 ]]; then
            echo "  best filled figure this walk: $(fmtf "$_cert_best_tps") tps at ctx" \
                "$(fmt "$_cert_best_ctx") — reporting that, not the capacity ctx's"
            BEST_CTX=$_cert_best_ctx
            BEST_TPS=$_cert_best_tps
        fi
    fi
    # Record GPU thermal/clock state from loaded samples (prefer under-load over post-stop idle).
    _gpu_thermal=""
    if [[ -r "/tmp/at-clock-$$" ]]; then
        if IFS=, read -r _tc_d _tc_p _tc_t _tc_sm < "/tmp/at-clock-$$"; then
            if [[ "${_tc_sm:-}" =~ ^[0-9]+$ ]] && (( _tc_sm > 0 )); then
                # A 0 °C die is not a reading: the sampler writes 0 when it collected no
                # temperature, so printing it as a figure claimed a value nothing measured.
                if [[ "${_tc_t:-}" =~ ^[0-9]+$ ]] && (( _tc_t > 0 )); then
                    _gpu_thermal="${_tc_t},${_tc_sm}"
                else
                    _gpu_thermal="?,${_tc_sm}"
                fi
            fi
        fi
    fi
    if [[ -z "$_gpu_thermal" ]] && command -v nvidia-smi >/dev/null 2>&1; then
        _th_cmd=(
            timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "${TAC_SMI_BIN:-nvidia-smi}"
            "--query-gpu=temperature.gpu,clocks.sm" "--format=csv,noheader,nounits"
        )
        # swallow-ok: fallback thermal read prints '?' cleanly if unreadable
        _gpu_thermal=$("${_th_cmd[@]}" 2>/dev/null | head -1 | tr -d ' ')
        unset _th_cmd
        [[ "$_gpu_thermal" =~ ^0, ]] && _gpu_thermal="?,${_gpu_thermal#0,}"
    fi
    IFS=, read -r _gt_temp _gt_sm <<< "${_gpu_thermal:-?,?}"
    if [[ "${_gt_temp:-?}" == "?" ]]; then
        echo "  thermal at certification: temp unreadable, SM ${_gt_sm:-?} MHz —" \
             "the thermal term is SKIPPED for this row"
    else
        echo "  thermal at certification: temp ${_gt_temp} °C, SM ${_gt_sm:-?} MHz"
    fi
    # THE FIGURE'S OWN CLOCK, BESIDE THE WARM-UP THAT FAILED TO REACH ITS FLOOR (v207).  A
    # warm-up that expires records only that a 96-token probe could not ramp the card — it
    # does not say the measurement ran slow, and on this card the two disagree by 2x:
    # measured 2026-12-12 14:23 on row 3, every warm-up read 787-1042 MHz (37-49%) while
    # this same row's certification read SM 1837 MHz.  Printed together, a reader can see
    # which reading governs the figure; printed apart, they read as a contradiction.
    if [[ "${_P1_WARM_COLD:-0}" == "1" ]]; then
        echo "  the p1 warm-up expired without the decode reaching" \
             "${LLM_AUTOTUNE_WARM_MEM_UTIL_PCT:-50}% memory-bus utilisation" \
             "(${__AUTOTUNE_WARM_NOTES:-no note}); the certified figure above was taken at" \
             "SM ${_gt_sm:-?} MHz"
    fi

    # tps-collapse guard.  Two baselines: the row's own best quick probe (v144, works on a
    # fresh row) and the registry's recorded figure (a re-tune).  A transient mid-sweep dip
    # that RECOVERED before certification (e.g. thermal or power throttle during beam search,
    # then certified 8.05 vs 8.38 tps) is NOT a collapsed certification: clear _meas_collapse
    # when certified BEST_TPS is healthy against both baselines, and only refuse/exit 3 when
    # certification itself collapsed.
    #
    # THE CAUSE IS NAMED FROM EVIDENCE, NOT ASSUMED (v228, defect (a)).  This guard used to
    # print "GPU may be degraded (WSL2 dxgkrnl leak)" for ANY >=2x ratio.  Measured 2026-12-14
    # 22:06: the row's ratios came from the card moving between its idle clock (P8, 663-780
    # MHz, 3.3 W) and its boost (P0, 2587 MHz, 48 W); there was no dxgkrnl line and the die
    # held 42 C.  A regime change says the probes were never comparable; it does not say the
    # GPU failed, and it does not make the model slow.  The arm that saw the clocks records
    # which cause it found (_COLLAPSE_CAUSE), and each cause names its own next step.
    _RECORDED_COLLAPSE_DEFERRED=0
    if __autotune_recorded_spec_active "${_stype:-}" "${_snmax:-}" \
        && __autotune_collapse_verdict "${_tps:-}" "${BEST_TPS:-0}"; then
        _RECORDED_COLLAPSE_DEFERRED=1
        echo "  note: recorded ${_tps} tps was measured with spec-decode" \
             "(${_stype}/${_snmax}); pre-spec baseline ${BEST_TPS} tps is not" \
             "like-for-like — recorded-collapse verdict deferred until after" \
             "the spec sweep."
    fi
    if [[ "${_meas_collapse:-0}" == "1" ]] \
        && ! __autotune_row_quick_collapsed "${_ROW_BEST_QUICK_TPS:-0}" "${BEST_TPS:-0}" \
        && ! __autotune_recorded_collapse_applies "${_tps:-}" "${BEST_TPS:-0}" "${_stype:-}" "${_snmax:-}" ""; then
        echo "  note: transient mid-sweep tps dip recovered by certification" \
             "(certified ${BEST_TPS} tps vs peak ${_ROW_BEST_QUICK_TPS} tps) — keeping row."
        _meas_collapse=0
        _COLLAPSE_CAUSE=""
    fi
    if [[ "${_meas_collapse:-0}" == "1" ]] \
        || __autotune_row_quick_collapsed "${_ROW_BEST_QUICK_TPS:-0}" "${BEST_TPS:-0}" \
        || __autotune_recorded_collapse_applies "${_tps:-}" "${BEST_TPS:-0}" "${_stype:-}" "${_snmax:-}" ""; then
        _meas_collapse=1
        if [[ -z "${_COLLAPSE_CAUSE:-}" ]]; then
            # Reached only when the BASELINE moved, not a mid-row probe pair.  The certification
            # window's OWN regime is still readable, and it decides: a figure taken at 22% of the
            # clock is a clock fact, not an adapter one (measured 2026-12-15 07:57 — 14.37 tps at
            # SM 692 MHz, refused as "unattributable" while the row's own log named the clock).
            # swallow-ok: an unreadable window leaves the regime unknown, which is the unread answer
            _base_low=$(__autotune_clock_low_pct /tmp/at-clock-raw-$$) || _base_low=""
            _base_regime=$(__autotune_probe_regime "${_base_low:-}")
            if [[ "$_base_regime" == "clamped" ]]; then
                _COLLAPSE_CAUSE="clock"
                _ROW_BEST_REGIME_LOW="$_base_low"
            else
                _COLLAPSE_CAUSE="unattributable"
            fi
        fi
        echo ""
        if __autotune_row_quick_collapsed "${_ROW_BEST_QUICK_TPS:-0}" "${BEST_TPS:-0}"; then
            echo "  ⚠ WARN: tps collapse — certified ${BEST_TPS} tps vs" \
                 "${_ROW_BEST_QUICK_TPS} tps earlier in this row (>=2x drop)."
        else
            echo "  ⚠ WARN: tps collapse — certified ${BEST_TPS} tps vs" \
                 "recorded ${_tps} tps (>=2x drop)."
        fi
        printf '           host power during this row: %s\n' "$(__autotune_host_power_evidence)"
        # swallow-ok: an unreadable sample file prints "unreadable", which is the fact being reported
        _loaded_clk=$(__autotune_clock_state_from_samples /tmp/at-clock-raw-$$ 2>/dev/null) \
            || _loaded_clk="unreadable"
        echo "           the card's loaded clock state: ${_loaded_clk}"
        case "$_COLLAPSE_CAUSE" in
            clock)
                echo "           CAUSE: the card's clock regime moved inside this row — one probe sat" \
                     "below the ${AUTOTUNE_CLOCK_FLOOR_PCT}% clock floor and the other did not (this" \
                     "probe's low end ${_ROW_BEST_REGIME_LOW:-unreadable}% of max)."
                echo "           Nothing is wrong with the model or the GPU: the probes are simply not"
                echo "           comparable, so no tps ratio is a measurement."
                echo "           Re-run when the card is boosting (P0); a WSL restart does not fix an"
                echo "           idle clock — the awake re-measure of this same row reads 2-3x these."
                ;;
            degraded)
                echo "           CAUSE: both probes held the clock floor and the tps still halved" \
                     "— an adapter degradation is the reading that fits."
                echo "           GPU may be degraded (WSL2 dxgkrnl leak); the re-certified numbers are untrustworthy."
                echo "           Restart WSL (bin/wsl-restart.sh --restart --now) before trusting this re-tune."
                ;;
            *)
                echo "           CAUSE: unread — the probes' clock state was not recoverable, so neither a" \
                     "collapse nor a regime change is claimed."
                echo "           Re-run the row before drawing a conclusion from these figures."
                ;;
        esac
        _EXIT3_REASON="tps_collapse"
        echo ""
        echo "  ⚠ NOT SAVING this row: a collapsed measurement is not a measurement."
        # WHICH BASELINE FIRED, NAMED (v229).  The detail preferred the row's own quick peak, so
        # a refusal driven by the REGISTRY figure printed "14.37 tps vs 14.73 tps (>=2x drop)" —
        # a pair that is not a 2x drop at all (measured 2026-12-15 07:57).
        if __autotune_row_quick_collapsed "${_ROW_BEST_QUICK_TPS:-0}" "${BEST_TPS:-0}"; then
            _COLLAPSE_BASE="row peak ${_ROW_BEST_QUICK_TPS:-?}"
        else
            _COLLAPSE_BASE="recorded ${_tps:-?}"
        fi
        _COLLAPSE_DETAIL="certified ${BEST_TPS} tps vs ${_COLLAPSE_BASE} tps (>=2x drop; cause: ${_COLLAPSE_CAUSE})"
        # 3 = the adapter backstop: the bench restarts WSL, the batch halts for a restart.
        exit 3
    fi
fi

# The certification above is the row's cargo.  A spent budget must not discard it — the
# spawn that produced the figure can be the one that took the ledger to the ceiling — but
# a FAILED certification leaves only the Phase 4 single sample, which a spent budget must
# still refuse rather than write as a budget-exhausted save.  Both classes stay in ONE call
# so no future edit can drop the stall/dxg arms from this boundary.
# swallow-ok: bc fallback 0 keeps pre-cert guard strict when _cert is invalid
if [[ -n "${_cert:-}" ]] && [[ $(echo "${_cert:-0} > 0" | bc 2>/dev/null || echo "0") == 1 ]]; then
    _cuda_guard_or_exit after-cert
else
    _cuda_guard_or_exit
fi
if [[ $P2_CTX -gt $BEST_CTX ]]; then
    echo "  profile 2 ctx $(fmt "$P2_CTX") clamped to certified $(fmt "$BEST_CTX")"
    P2_CTX=$BEST_CTX
fi

# Profile 2 (interactive) certification: one filled bench at the max-TPS
if [[ $ANY_OK == true && -n $BEST_COMBO ]] && [[ $P2_CTX -gt 0 ]]; then
    if [[ "$P2_CTX|$P2_B:$P2_U" != "$BEST_CTX|$BEST_B:$BEST_U" ]]; then
        if ! _cuda_budget_has_headroom "$_POST_CERT_RESERVE"; then
            echo "  profile 2: skipped to preserve CUDA cycle budget" \
                 "($(_cuda_cycles)/${CUDA_CYCLE_BUDGET}) — reusing certified profile"
            P2_TPS=$BEST_TPS; P2_PREFILL=$BEST_PREFILL
        else
            echo "  certifying profile 2 (interactive) at ctx=$(fmt "$P2_CTX")  $(fmt "$P2_B")/$(fmt "$P2_U")"
            # 3 samples (2026-09-14, was 1).  The old "one sample keeps churn to a
            _BENCH_WARM_LABEL="p2"
            _p2t=$(bench_ctx "$P2_CTX" "$P2_B" "$P2_U" 3 "$EFFECTIVE_MMAP" "$WIN_NGL" "filled" "$WIN_KVK" "$WIN_KVV") || _p2t=""
            _BENCH_WARM_LABEL=""
            _autotune_absorb_warm_state _P2_PROF_WARM_COLD
            # swallow-ok: bc fallback 0 leaves P2 at certified baseline if unparseable
            if [[ -n $_p2t ]] && [[ $(echo "$_p2t > 0" | bc 2>/dev/null || echo "0") == 1 ]]; then
                P2_TPS=$_p2t
                # swallow-ok: missing metrics file leaves P2_PREFILL at 0 cleanly
                IFS='|' read -r _pd3 _pp3 _pf3 < "/tmp/at-metrics-$$" 2>/dev/null || true
                P2_PREFILL="${_pp3:-0}"
            fi
        fi
    else
        P2_TPS=$BEST_TPS; P2_PREFILL=$BEST_PREFILL
    fi
fi

# ── SPEC-DEC-004: speculative-decoding sweep (type x block) ─────────────────
WIN_SPEC_TYPE=""; WIN_SPEC_DRAFT_MODEL=""; WIN_SPEC_DRAFT_PATH=""
WIN_SPEC_N_MAX=""; WIN_SPEC_NGL=""; WIN_SPEC_ACCEPT_LEN=""; WIN_SPEC_SAMPLING=""
BENCH_SPEC_SAMPLING=""
# Engram verdict (registry col 51): "" = sweep never ran (column untouched),
# "on"/"off" = the measured winner.  BENCH_ENGRAM carries it into every probe
# launch after the sweep; EFFECTIVE_MMAP is pinned to "off" when off wins,
# because serve's engram=off resolves to --load-mode none on this box.
WIN_ENGRAM=""
BENCH_ENGRAM="on"
SPEC_N_MAX_LIST=${LLM_AUTOTUNE_SPEC_N_MAX_LIST:-"4 8 16 32"}
DFLASH_N_MAX_LIST=${LLM_AUTOTUNE_DFLASH_N_MAX_LIST:-"4 5 8 15 16"}
# MTP's ladder is 2/3/4/8, not 4/8/16/32: the head proposes a few tokens ahead, and its
# default in llama.cpp and NVIDIA's RTX Spark recipe is 3.
MTP_N_MAX_LIST=${LLM_AUTOTUNE_MTP_N_MAX_LIST:-"2 3 4 8"}
SPEC_MIN_GAIN_PCT=${LLM_AUTOTUNE_SPEC_MIN_GAIN_PCT:-5}

# _apply_win_spec — activate winning spec-decode globals for post-sweep probes.
# Defined before the sweep block below: the threads probe calls it, and bash resolves a
# function at call time, so a definition placed after the sweep is not yet defined there
# (shellcheck SC2218, and `command not found` at the first sweep).
_apply_win_spec() {
    if [[ -n "${WIN_SPEC_N_MAX:-}" ]]; then
        BENCH_SPEC_TYPE="${WIN_SPEC_TYPE:-off}"
        BENCH_SPEC_N_MAX="$WIN_SPEC_N_MAX"
        BENCH_SPEC_DRAFT_MODEL="${WIN_SPEC_DRAFT_PATH:-}"
        BENCH_SPEC_NGL="${WIN_SPEC_NGL:-}"
        BENCH_SPEC_SAMPLING="${WIN_SPEC_SAMPLING:-}"
    else
        _clear_bench_spec
    fi
}

# _clear_bench_spec — reset spec-decode globals after a spec-aware probe.
_clear_bench_spec() {
    BENCH_SPEC_TYPE="off"
    BENCH_SPEC_N_MAX=""
    BENCH_SPEC_DRAFT_MODEL=""
    BENCH_SPEC_NGL=""
    BENCH_SPEC_SAMPLING=""
}

# _spec_sweep_note <msg> — accumulate spec-sweep provenance for the record line.
# Mirrors __AUTOTUNE_WARM_NOTES: informational only, never feeds meas_state.
_spec_sweep_note() {
    local _m="${1:-}"
    [[ -n "$_m" ]] || return 0
    __AUTOTUNE_SPEC_SWEEP_NOTES="${__AUTOTUNE_SPEC_SWEEP_NOTES:+${__AUTOTUNE_SPEC_SWEEP_NOTES}; }${_m}"
}

# __autotune_spec_sampling_supported — 0 when the measuring binary advertises
# --spec-draft-sampling.  The flag is build-specific (Wayne's ASUS llama-server
# takes {greedy,probabilistic}; the Dell build is unverified), and handing an
# unknown flag to llama-server is a launch crash, so support is PROBED from
# --help, never assumed from the host profile.  Cached per row; the opt-out
# LLM_AUTOTUNE_SPEC_SAMPLING=0 skips the arm entirely.
__autotune_spec_sampling_supported() {
    [[ "${LLM_AUTOTUNE_SPEC_SAMPLING:-1}" == "0" ]] && return 1
    if [[ -n "${_SPEC_SAMPLING_SUPPORTED:-}" ]]; then
        [[ "$_SPEC_SAMPLING_SUPPORTED" == "1" ]]
        return
    fi
    _SPEC_SAMPLING_SUPPORTED=0
    if [[ -n "${LLAMA_BIN:-}" && -x "$LLAMA_BIN" ]]; then
        # swallow-ok: a help probe that fails reads as unsupported; greedy stands
        if timeout 10 "$LLAMA_BIN" --help 2>&1 | grep -q -- '--spec-draft-sampling'; then
            _SPEC_SAMPLING_SUPPORTED=1
        fi
    fi
    [[ "$_SPEC_SAMPLING_SUPPORTED" == "1" ]]
}

# __autotune_spec_monotonic_stop <best_tps> <best_rate> <cur_tps> <cur_rate> — 0 when a
# larger draft block dropped >5% below the type's peak TPS AND lost acceptance rate.
__autotune_spec_monotonic_stop() {
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local _p="${TAC_PYTHON:-${_r}/.venv/bin/python3}"
    [[ "$_p" != */* || -x "$_p" ]] || _p="python3"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$_p" -m tools.autotune spec-monotonic-stop \
        -- "${1:-0}" "${2:-0}" "${3:-0}" "${4:-0}"
}

# _autotune_spec_untested <done_list> <planned_list> — return untested blocks space-prefixed.
_autotune_spec_untested() {
    local _done="${1:-}" _list="${2:-}" _left="" _b2
    for _b2 in $_list; do
        case " ${_done} " in
            *" ${_b2} "*) ;;
            *) _left="${_left} ${_b2}" ;;
        esac
    done
    printf '%s' "$_left"
}

if [[ $ANY_OK == true && -n $BEST_COMBO ]]; then
    _autotune_set_phase "Phase 5a: spec-decode"
    IFS=':' read -r _sb_b _sb_u <<< "$BEST_COMBO"
    echo ""
    # NO guard here (v175): this block decides for itself before its first launch — the
    # _sb_skip headroom check below skips the sweep on a tight budget, and every launch
    # inside the loops is guarded.  The boundary guard above already ran on this same
    # state, so a second refusal here could only discard a certification already taken.
    # Candidate TYPES, not only block sizes (2026-11-18).  ngram needs no model and stays
    # first; draft-mtp is offered only when the file carries the nextn head or a sidecar
    # mtp-*.gguf draft file (HAS_MTP), so a launch is never a guess.
    _sb_types="ngram"
    # NGRAM DRAFTS COPY A SPAN THAT IS IN THE SERVED CONTEXT — and the context this sweep
    # benches is the FILLED payload (bench_ctx mode "filled"), whose generator repeats the
    # workload prompt to fill the cache.  v216 judged the prompt AS TYPED, which is not the
    # text a draft ever sees: no workload's index-0 prompt carries a 4-word repeat, so the
    # sweep was skipped everywhere and the in-window recheck could not run at all (measured
    # 2026-12-13).  Judge the served text instead — the source doubled is the minimum
    # repetition every real fill carries.  A sweep that still cannot win is bounded by
    # __autotune_spec_sweep_stop's two consecutive zero-accept blocks, the exact pair v216
    # measured, so no launch is spent beyond that existing economy rule.
    _sb_src="$(__workload_prompt_text "$WORKLOAD")"
    if ! __prompt_has_repeat "${_sb_src} ${_sb_src}"
    then
        _sb_types=""
        echo "  ngram: ${WORKLOAD}'s served text cannot repeat a 4-word span — a draft would"
        echo "  have nothing to copy, so this type is not swept"
    fi
    [[ "${HAS_MTP:-0}" == "1" ]] && _sb_types="${_sb_types:+$_sb_types }draft-mtp"
    # dflash is a DECLARED row's own draft, so when one is present it is compared against
    # the ngram baseline (and draft-mtp where the row also has that head) rather than
    # assumed.  Cross-seam gap measured 2026-11-23: the argv branch alone was unreachable
    # because this list never named the type.
    [[ "${HAS_DFLASH:-0}" == "1" ]] && _sb_types="${_sb_types:+$_sb_types }${DFLASH_SPEC_TYPE:-draft-dflash}"
    echo "  ── Phase 5a: spec-decode sweep (${_sb_types:-none viable}) ──"
    echo "  -------------------------------------"
    _sb_best_tps=$(awk -v b="${BEST_TPS:-0}" -v g="${SPEC_MIN_GAIN_PCT:-5}" 'BEGIN{
        if (b + 0 > 0) printf "%.4f", b * (1.0 + g / 100.0); else print "0"
    }')
    # AUTOTUNE_SPEC_SWEEP=0 skips the sweep: it is SEVERAL launches per row and its
    _sb_skip=0
    _sb_skip_why=""
    if [[ "${AUTOTUNE_SPEC_SWEEP:-1}" == "0" ]]; then
        _sb_skip=1; _sb_skip_why="AUTOTUNE_SPEC_SWEEP=0"
        echo "  (AUTOTUNE_SPEC_SWEEP=0 — skipping the sweep to conserve CUDA cycles)"
    elif [[ -z "$_sb_types" ]]; then
        _sb_skip=1; _sb_skip_why="no viable type"
        echo "  (no speculative type is viable for this row and prompt — nothing to sweep)"
    elif ! _cuda_budget_has_headroom "$_POST_CERT_RESERVE"; then
        _sb_skip=1; _sb_skip_why="cycle budget"
        echo "  (budget tight ($(_cuda_cycles)/${CUDA_CYCLE_BUDGET}) —" \
             "skipping spec-decode sweep to preserve certification save)"
    elif [[ "${_P4_TOO_SLOW:-0}" == "1" && "${HAS_MTP:-0}" != "1" && "${HAS_DFLASH:-0}" != "1" ]]; then
        _sb_skip=1; _sb_skip_why="below floor, no draft head"
        echo "  (row is below floor with no MTP/dflash head — skipping ngram-only spec sweep to save CUDA cycles)"
    fi
    for _sb_type in $_sb_types
    do
        (( _sb_skip == 0 )) || break
        _SPEC_SWEEP_RAN=1
        if [[ "$_sb_type" == "draft-mtp" ]]; then
            _sb_list="$MTP_N_MAX_LIST"
        elif [[ "$_sb_type" == draft-dflash* ]]; then
            _sb_list="$DFLASH_N_MAX_LIST"
        else
            _sb_list="$SPEC_N_MAX_LIST"
        fi
        echo "  ${_sb_type} blocks (planned): [${_sb_list}]"
        _sb_zero=0
        _sb_done=""; _sb_stop=""
        _sb_type_best_tps="0"; _sb_type_best_ar="0"
        for _sb_block in $_sb_list
        do
            if [[ ! "$_sb_block" =~ ^[0-9]+$ ]] || (( _sb_block <= 0 )); then
                continue
            fi
            if ! _cuda_budget_has_headroom "$_POST_CERT_RESERVE"; then
                echo "  ${_sb_type}: stopping sweep early to preserve CUDA cycle budget" \
                     "($(_cuda_cycles)/${CUDA_CYCLE_BUDGET})"
                _sb_skip=1; _sb_stop="cycle budget"; _sb_skip_why="cycle budget"
                break
            fi
            _cuda_guard_or_exit
            BENCH_SPEC_TYPE="$_sb_type"; BENCH_SPEC_N_MAX="$_sb_block"
            if [[ "$_sb_type" == "draft-mtp" && -n "${MTP_DRAFT_PATH:-}" ]]; then
                BENCH_SPEC_DRAFT_MODEL="$MTP_DRAFT_PATH"
                BENCH_SPEC_NGL="${MTP_DRAFT_NGL:-}"
            elif [[ ( "$_sb_type" == draft-dflash* || "$_sb_type" == "draft-lilicorr" ) \
                && "${HAS_DFLASH:-0}" == "1" ]]; then
                BENCH_SPEC_DRAFT_MODEL="$DFLASH_DRAFT_PATH"
                BENCH_SPEC_NGL="999"
            else
                BENCH_SPEC_DRAFT_MODEL=""
                BENCH_SPEC_NGL=""
            fi
            # samples=1 (not 3): the block sweep is a *selection*, not a recorded
            _sb_t=$(bench_ctx "$BEST_CTX" "$_sb_b" "$_sb_u" 1 "$EFFECTIVE_MMAP" "$WIN_NGL" "filled" "$WIN_KVK" "$WIN_KVV") || _sb_t=""
            # swallow-ok: bc error resets invalid _sb_t to 0 for spec sweep evaluation
            _sb_t=$(echo "$_sb_t" | bc 2>/dev/null || echo "0"); [[ -z "$_sb_t" ]] && _sb_t=0
            _sb_al="0"; _sb_ar="0"
            # swallow-ok: metrics file may not exist on a failed launch; al/ar stay 0
            IFS='|' read -r _sb_d _sb_p _sb_f _sb_al _sb_ar _sb_bl < "/tmp/at-metrics-$$" 2>/dev/null || true
            _sb_done="${_sb_done} ${_sb_block}"
            echo "  ${_sb_type} block ${_sb_block}: ${_sb_t} tps (accept len ${_sb_al:-0}, rate ${_sb_ar:-0})"
            # ECONOMY (2026-11-03): two consecutive blocks that accepted nothing is enough
            if ! __autotune_spec_worth_keeping "${_sb_al:-0}" "${_sb_ar:-0}"
            then
                _sb_zero=$((_sb_zero + 1))
            else
                _sb_zero=0
            fi
            if __autotune_spec_sweep_stop "$_sb_zero"
            then
                # v174: name the blocks the economy rule left untested — "planned:
                # [4 8 16 32]" must not read as "swept".  A longer draft is strictly
                # harder to accept, so the stop is a declared ceiling, not a fault.
                _sb_left=$(_autotune_spec_untested "$_sb_done" "$_sb_list")
                echo "  ${_sb_type}: stopped after ${_sb_zero} consecutive zero-accept blocks" \
                     "(economy rule, not a failure); untested:${_sb_left:- none}"
                _sb_stop="economy rule (${_sb_zero} consecutive zero-accept)"
                break
            fi
            if awk -v t="$_sb_t" -v bt="$_sb_type_best_tps" 'BEGIN{exit !(t+0 > bt+0)}' \
                && __autotune_spec_worth_keeping "${_sb_al:-0}" "${_sb_ar:-0}"; then
                _sb_type_best_tps="$_sb_t"
                _sb_type_best_ar="${_sb_ar:-0}"
            elif __autotune_spec_monotonic_stop "$_sb_type_best_tps" "$_sb_type_best_ar" \
                "$_sb_t" "${_sb_ar:-0}"; then
                _sb_left=$(_autotune_spec_untested "$_sb_done" "$_sb_list")
                echo "  ${_sb_type}: stopped past acceptance knee (${_sb_t} tps / rate" \
                     "${_sb_ar:-0} < peak ${_sb_type_best_tps} tps / rate ${_sb_type_best_ar});" \
                     "untested:${_sb_left:- none}"
                _sb_stop="past acceptance knee"
                break
            fi
            # swallow-ok: bc error skips unparseable spec-decode candidate TPS
            if [[ $(echo "$_sb_t > $_sb_best_tps" | bc 2>/dev/null || echo "0") == 1 ]]; then
                # Faster is not enough: the block must actually PLACE draft tokens, or every
                if __autotune_spec_worth_keeping "${_sb_al:-0}" "${_sb_ar:-0}"
                then
                    _sb_best_tps="$_sb_t"
                    WIN_SPEC_TYPE="$_sb_type"; WIN_SPEC_N_MAX="$_sb_block"; WIN_SPEC_ACCEPT_LEN="$_sb_al"
                    if [[ "$_sb_type" == "draft-mtp" && -n "${MTP_DRAFT_FILE:-}" ]]; then
                        WIN_SPEC_DRAFT_MODEL="$MTP_DRAFT_FILE"
                        WIN_SPEC_DRAFT_PATH="$MTP_DRAFT_PATH"
                        WIN_SPEC_NGL="${MTP_DRAFT_NGL:-}"
                    elif [[ "$_sb_type" == draft-dflash* ]]; then
                        if [[ -n "${DFLASH_DRAFT_PATH:-}" ]]; then
                            # Relative to the model store, like the row file
                            # column: basename lost muse-glimmer-1.5-30b/ and
                            # serve resolved against the store root only.
                            WIN_SPEC_DRAFT_MODEL="${DFLASH_DRAFT_PATH#"$LLAMA_MODEL_DIR"/}"
                            WIN_SPEC_DRAFT_PATH="$DFLASH_DRAFT_PATH"
                            WIN_SPEC_NGL="999"
                        fi
                    else
                        WIN_SPEC_DRAFT_MODEL=""
                        WIN_SPEC_DRAFT_PATH=""
                        WIN_SPEC_NGL=""
                    fi
                else
                    echo "  ${_sb_type} block ${_sb_block}: faster but accepted ${_sb_al:-0} tokens —" \
                         "NOT recorded (a draft that never hits is pure overhead)"
                fi
            fi
        done
        # v174 coverage provenance: "2 of 4 stopped by rule" and "4 of 4, none won"
        # are different facts about the model — they must not land as the same row.
        # probe=bench_ctx/filled names the workload whose acceptance decided the
        # stop: the fixed filled-cache bench prompt, the same one certification uses.
        _sb_tested=$(echo "${_sb_done:-}" | wc -w | tr -d "[:space:]")
        _sb_total=$(echo "$_sb_list" | wc -w | tr -d "[:space:]")
        _sb_cov="spec sweep ${_sb_type}: ${_sb_tested}/${_sb_total} blocks on probe=bench_ctx/filled"
        [[ -n "${_sb_stop:-}" ]] && _sb_cov="${_sb_cov}, stopped early (${_sb_stop})"
        echo "  ${_sb_cov}"
        _spec_sweep_note "$_sb_cov"
        _sb_types_seen="${_sb_types_seen:-} ${_sb_type}"
    done
    # Types the skip never reached are coverage too — name them with the reason.
    for _sb_type in $_sb_types
    do
        case " ${_sb_types_seen:-} " in
            *" ${_sb_type} "*) ;;
            *) _sb_m="spec sweep ${_sb_type}: not attempted (${_sb_skip_why:-skipped})"
               echo "  ${_sb_m}"; _spec_sweep_note "$_sb_m" ;;
        esac
    done
    # ── Probabilistic draft sampling arm ──────────────────────────────────
    # The sweep above is the GREEDY arm (no --spec-draft-sampling flag: the
    # binary default).  With a model-based draft winner, probabilistic is a
    # different acceptance regime, not a different block size, so it is
    # tried at the two n_max values Wayne named (5 and 7) against the greedy
    # winner — but only when the measuring binary advertises the flag, and
    # only with headroom for two selection launches plus the extra recheck
    # arm.  A candidate must beat the greedy winner's sweep figure to enter
    # the recheck; the recheck then decides between the modes in one window.
    _prob_candidate=0; _greedy_n_max=""; _greedy_accept=""; _greedy_tps=""
    if [[ -n "$WIN_SPEC_N_MAX" && "$WIN_SPEC_TYPE" == draft-* ]]; then
        WIN_SPEC_SAMPLING="greedy"
        if [[ "${LLM_AUTOTUNE_SPEC_SAMPLING:-1}" == "0" ]]; then
            echo "  spec sampling: probabilistic not attempted (LLM_AUTOTUNE_SPEC_SAMPLING=0)"
            _spec_sweep_note "spec sampling probabilistic: not attempted (opt-out)"
        elif ! __autotune_spec_sampling_supported; then
            echo "  spec sampling: probabilistic not attempted — this llama-server"
            echo "  does not advertise --spec-draft-sampling in --help; greedy stands"
            _spec_sweep_note "spec sampling probabilistic: not attempted (flag unsupported)"
        elif ! _cuda_budget_has_headroom "$(( _POST_CERT_RESERVE + 3 ))"; then
            echo "  spec sampling: probabilistic not attempted — cycle budget tight" \
                 "($(_cuda_cycles)/${CUDA_CYCLE_BUDGET}); greedy stands"
            _spec_sweep_note "spec sampling probabilistic: not attempted (cycle budget)"
        else
            _greedy_n_max="$WIN_SPEC_N_MAX"; _greedy_accept="$WIN_SPEC_ACCEPT_LEN"
            _greedy_tps="$_sb_best_tps"
            _prob_best_tps="0"; _prob_best_n=""; _prob_best_al=""
            for _prob_n in ${LLM_AUTOTUNE_SPEC_SAMPLING_N_MAX_LIST:-5 7}; do
                [[ "$_prob_n" =~ ^[0-9]+$ ]] && (( _prob_n > 0 )) || continue
                _cuda_guard_or_exit
                BENCH_SPEC_TYPE="$WIN_SPEC_TYPE"; BENCH_SPEC_N_MAX="$_prob_n"
                BENCH_SPEC_DRAFT_MODEL="${WIN_SPEC_DRAFT_PATH:-}"
                BENCH_SPEC_NGL="${WIN_SPEC_NGL:-}"
                BENCH_SPEC_SAMPLING="probabilistic"
                _prob_t=$(bench_ctx "$BEST_CTX" "$_sb_b" "$_sb_u" 1 "$EFFECTIVE_MMAP" \
                    "$WIN_NGL" "filled" "$WIN_KVK" "$WIN_KVV") || _prob_t=""
                # swallow-ok: bc error resets invalid _prob_t to 0 for comparison
                _prob_t=$(echo "$_prob_t" | bc 2>/dev/null || echo "0")
                [[ -z "$_prob_t" ]] && _prob_t=0
                _prob_al="0"; _prob_ar="0"
                IFS='|' read -r _prob_d _prob_p _prob_f _prob_al _prob_ar _prob_bl \
                    < "/tmp/at-metrics-$$" 2>/dev/null || true # swallow-ok: metrics may be absent; al/ar stay 0
                echo "  ${WIN_SPEC_TYPE} probabilistic block ${_prob_n}: ${_prob_t} tps" \
                     "(accept len ${_prob_al:-0}, rate ${_prob_ar:-0}; greedy winner" \
                     "${_greedy_tps} tps at block ${_greedy_n_max})"
                if awk -v t="$_prob_t" -v bt="$_prob_best_tps" 'BEGIN{exit !(t+0 > bt+0)}' \
                    && __autotune_spec_worth_keeping "${_prob_al:-0}" "${_prob_ar:-0}"; then
                    _prob_best_tps="$_prob_t"; _prob_best_n="$_prob_n"
                    _prob_best_al="${_prob_al:-0}"
                fi
            done
            _clear_bench_spec
            if [[ -n "$_prob_best_n" ]] \
                && awk -v t="$_prob_best_tps" -v g="$_greedy_tps" 'BEGIN{exit !(t+0 > g+0)}'; then
                _prob_candidate=1
                WIN_SPEC_N_MAX="$_prob_best_n"; WIN_SPEC_ACCEPT_LEN="$_prob_best_al"
                WIN_SPEC_SAMPLING="probabilistic"
                echo "  spec sampling: probabilistic block ${_prob_best_n} (${_prob_best_tps} tps)" \
                     "beats the greedy winner — same-window recheck decides"
                _spec_sweep_note "spec sampling probabilistic/${_prob_best_n}: selection " \
                    "${_prob_best_tps} vs greedy ${_greedy_tps} tps"
            else
                echo "  spec sampling: probabilistic did not beat the greedy winner" \
                     "(${_prob_best_tps} vs ${_greedy_tps} tps) — greedy stands"
                _spec_sweep_note "spec sampling probabilistic: selection ${_prob_best_tps} " \
                    "vs greedy ${_greedy_tps} tps, greedy stands"
            fi
        fi
    fi
    BENCH_SPEC_TYPE="off"; BENCH_SPEC_N_MAX=""; BENCH_SPEC_DRAFT_MODEL=""; BENCH_SPEC_NGL=""
    BENCH_SPEC_SAMPLING=""
    if [[ -n "$WIN_SPEC_N_MAX" ]]; then
        # v174 same-window recheck: the winning tps is ONE sample taken minutes
        # after certification, on a clock that has drifted, and its margin was never
        # compared against the run noise floor.  Re-measure BOTH arms adjacent — winner
        # config then no-spec baseline, median-of-3 each — and require the arm to beat
        # the baseline by the LARGER of SPEC_MIN_GAIN_PCT and the drift this recheck
        # itself exposes vs the certified BEST_TPS.  BEST_TPS is stamped from the
        # recheck arm figure, not the single sample the sweep recorded.
        _rc_ok=0
        _rc_tag="${WIN_SPEC_TYPE}/${WIN_SPEC_N_MAX}${WIN_SPEC_SAMPLING:+/${WIN_SPEC_SAMPLING}}"
        if ! _cuda_budget_has_headroom "$_POST_CERT_RESERVE"; then
            echo "  spec-decode winner ${_rc_tag}: recheck skipped —" \
                 "CUDA budget tight; leaving spec-decode off"
            _spec_sweep_note "sweep ${_rc_tag} rejected: recheck skipped (cycle budget)"
        else
            _cuda_guard_or_exit
            _apply_win_spec
            _rc_arm=$(bench_ctx "$BEST_CTX" "$_sb_b" "$_sb_u" 3 "$EFFECTIVE_MMAP" "$WIN_NGL" \
                "filled" "$WIN_KVK" "$WIN_KVV") || _rc_arm=""
            # swallow-ok: bc on empty/garbage yields 0, normalized below
            _rc_arm=$(echo "$_rc_arm" | bc 2>/dev/null || echo "0"); [[ -z "$_rc_arm" ]] && _rc_arm=0
            _rc_arm_n="" _rc_arm_sp="" _rc_arm_sv="" _rc_arm_clk="" _rc_arm_th=""
            __autotune_read_probe_meta _rc_arm_n _rc_arm_sp _rc_arm_sv _rc_arm_clk _rc_arm_th
            _clear_bench_spec
            # Three-arm window when probabilistic is the candidate: the greedy
            # winner is re-measured adjacent too, so the mode decision is made
            # on figures from one clock regime, not selection-vs-recheck.
            _rc_greedy=""
            _rc_greedy_n=""; _rc_greedy_sp=""; _rc_greedy_sv=""
            _rc_greedy_clk=""; _rc_greedy_th=""
            if [[ "${_prob_candidate:-0}" == "1" ]]; then
                _cuda_guard_or_exit
                BENCH_SPEC_TYPE="$WIN_SPEC_TYPE"; BENCH_SPEC_N_MAX="$_greedy_n_max"
                BENCH_SPEC_DRAFT_MODEL="${WIN_SPEC_DRAFT_PATH:-}"
                BENCH_SPEC_NGL="${WIN_SPEC_NGL:-}"; BENCH_SPEC_SAMPLING="greedy"
                _rc_greedy=$(bench_ctx "$BEST_CTX" "$_sb_b" "$_sb_u" 3 "$EFFECTIVE_MMAP" \
                    "$WIN_NGL" "filled" "$WIN_KVK" "$WIN_KVV") || _rc_greedy=""
                # swallow-ok: bc on empty/garbage yields 0, normalized below
                _rc_greedy=$(echo "$_rc_greedy" | bc 2>/dev/null || echo "0")
                [[ -z "$_rc_greedy" ]] && _rc_greedy=0
                __autotune_read_probe_meta _rc_greedy_n _rc_greedy_sp _rc_greedy_sv \
                    _rc_greedy_clk _rc_greedy_th
                _clear_bench_spec
            fi
            _cuda_guard_or_exit
            _rc_base=$(bench_ctx "$BEST_CTX" "$_sb_b" "$_sb_u" 3 "$EFFECTIVE_MMAP" "$WIN_NGL" \
                "filled" "$WIN_KVK" "$WIN_KVV") || _rc_base=""
            # swallow-ok: bc on empty/garbage yields 0, normalized below
            _rc_base=$(echo "$_rc_base" | bc 2>/dev/null || echo "0"); [[ -z "$_rc_base" ]] && _rc_base=0
            if awk -v a="$_rc_arm" -v b="$_rc_base" "BEGIN{exit !(a+0 > 0 && b+0 > 0)}"; then
                _rc_drift=$(awk -v a="$_rc_base" -v b="${BEST_TPS:-0}" \
                    "BEGIN{if (b+0>0){d=(a-b<0?b-a:a-b)/b*100; printf \"%.4f\", d}else print \"0\"}")
                _rc_margin=$(awk -v g="${SPEC_MIN_GAIN_PCT:-5}" -v d="$_rc_drift" \
                    "BEGIN{m=(g+0>d+0?g+0:d+0); printf \"%.4f\", m}")
                _rc_need=$(awk -v b="$_rc_base" -v m="$_rc_margin" \
                    "BEGIN{printf \"%.4f\", b*(1+m/100)}")
                _rc_margin_fmt=$(awk -v m="$_rc_margin" 'BEGIN{printf "%.1f", m+0}')
                _rc_drift_fmt=$(awk -v d="$_rc_drift" 'BEGIN{printf "%.1f", d+0}')
                _rc_arm_wins=0; _rc_greedy_wins=0
                if awk -v a="$_rc_arm" -v n="$_rc_need" "BEGIN{exit !(a+0 > n+0)}"; then
                    _rc_arm_wins=1
                fi
                if [[ "${_prob_candidate:-0}" == "1" ]]; then
                    # Probabilistic takes the row only by beating BOTH the
                    # no-spec margin and the greedy arm in this window.
                    if (( _rc_arm_wins == 1 )) \
                        && ! awk -v a="$_rc_arm" -v g="${_rc_greedy:-0}" \
                            "BEGIN{exit !(a+0 > g+0)}"; then
                        _rc_arm_wins=0
                    fi
                    if awk -v g="${_rc_greedy:-0}" -v n="$_rc_need" \
                        "BEGIN{exit !(g+0 > n+0)}"; then
                        _rc_greedy_wins=1
                    fi
                fi
                if (( _rc_arm_wins == 1 )); then
                    _rc_ok=1
                    BEST_TPS="$_rc_arm"
                    _CERT_SAMPLES_N="${_rc_arm_n:-3}"
                    _CERT_SPREAD_PCT="${_rc_arm_sp:-}"
                    _CERT_SPREAD_VALS="${_rc_arm_sv:-}"
                    _P1_CLOCK_STATE="${_rc_arm_clk:-}"
                    _P1_THROTTLE_SW="${_rc_arm_th:-0}"
                    _P1_THROTTLE_SHARE="${_AUTOTUNE_PROBE_THROTTLE_SHARE:-}"
                    _P1_WARM_COLD=0
                    if [[ "${P2_CTX:-0}" == "${BEST_CTX:-0}" ]]; then
                        P2_TPS="$BEST_TPS"
                    fi
                    echo "  spec-decode winner confirmed in-window: ${_rc_tag}" \
                         "(${_rc_arm} tps vs no-spec ${_rc_base};" \
                         "margin ${_rc_margin_fmt}% required)"
                    printf -v _rc_msg \
                        'sweep %s confirmed in-window: %s vs %s tps, margin %s%%' \
                        "$_rc_tag" "$_rc_arm" "$_rc_base" "$_rc_margin_fmt"
                    _spec_sweep_note "$_rc_msg"
                elif (( _rc_greedy_wins == 1 )); then
                    # Probabilistic failed the window but greedy passed it:
                    # keep the greedy winner rather than losing spec entirely.
                    _rc_ok=1
                    WIN_SPEC_N_MAX="$_greedy_n_max"
                    WIN_SPEC_ACCEPT_LEN="$_greedy_accept"
                    WIN_SPEC_SAMPLING="greedy"
                    BEST_TPS="$_rc_greedy"
                    _CERT_SAMPLES_N="${_rc_greedy_n:-3}"
                    _CERT_SPREAD_PCT="${_rc_greedy_sp:-}"
                    _CERT_SPREAD_VALS="${_rc_greedy_sv:-}"
                    _P1_CLOCK_STATE="${_rc_greedy_clk:-}"
                    _P1_THROTTLE_SW="${_rc_greedy_th:-0}"
                    _P1_THROTTLE_SHARE="${__AUTOTUNE_PROBE_THROTTLE_SHARE:-}"
                    _P1_WARM_COLD=0
                    if [[ "${P2_CTX:-0}" == "${BEST_CTX:-0}" ]]; then
                        P2_TPS="$BEST_TPS"
                    fi
                    echo "  spec sampling: probabilistic ${_rc_arm} tps did not beat" \
                         "greedy ${_rc_greedy} tps in-window — greedy winner" \
                         "${WIN_SPEC_TYPE}/${WIN_SPEC_N_MAX} confirmed instead"
                    _spec_sweep_note "spec sampling probabilistic rejected at recheck: " \
                        "${_rc_arm} vs greedy ${_rc_greedy} tps"
                else
                    echo "  spec-decode winner ${_rc_tag} FAILED same-window recheck:" \
                         "${_rc_arm} tps < required ${_rc_need} (baseline ${_rc_base} +" \
                         " ${_rc_margin_fmt}% margin; drift ${_rc_drift_fmt}%) —" \
                         "leaving spec-decode off"
                    _rc_msg="sweep ${_rc_tag} rejected at recheck: ${_rc_arm} < ${_rc_need} tps"
                    _spec_sweep_note "$_rc_msg"
                fi
            else
                echo "  spec-decode winner recheck unmeasurable" \
                     "(arm=${_rc_arm} base=${_rc_base}) — leaving spec-decode off"
                _spec_sweep_note "sweep ${_rc_tag} rejected at recheck: unmeasurable"
            fi
        fi
        if [[ $_rc_ok != 1 ]]; then
            WIN_SPEC_TYPE=""; WIN_SPEC_N_MAX=""; WIN_SPEC_DRAFT_MODEL=""
            WIN_SPEC_DRAFT_PATH=""; WIN_SPEC_NGL=""; WIN_SPEC_ACCEPT_LEN=""
            WIN_SPEC_SAMPLING=""
        fi
        if [[ -n "$WIN_SPEC_N_MAX" ]]; then
            echo "  spec-decode winner: ${WIN_SPEC_TYPE} block ${WIN_SPEC_N_MAX}" \
                 "(${BEST_TPS} tps, accept len ${WIN_SPEC_ACCEPT_LEN:-0}" \
                 "${WIN_SPEC_SAMPLING:+, sampling ${WIN_SPEC_SAMPLING}})"
            echo "  spec-decode is LOSSLESS (rejects preserve the target distribution) — preferred over"
            echo "  lossy quantization for quality-critical paths; ngram needs no extra model file."
        fi
    else
        echo "  spec-decode: no block beat the no-spec baseline — leaving spec-decode off"
        if [[ ${HAS_MTP:-0} != 1 ]]; then
            echo "  (this file carries no nextn head, so draft-mtp was not offered — a"
            echo "   conversion that dropped it cannot use MTP at all; re-convert to gain it)"
        fi
    fi
    if [[ -n "${__AUTOTUNE_SPEC_SWEEP_NOTES:-}" && "${__AUTOTUNE_SPEC_SWEEP_NOTES}" == *"; "* ]]; then
        echo "  spec sweep record: ${__AUTOTUNE_SPEC_SWEEP_NOTES}"
    fi
fi

# Deferred recorded-collapse verdict (v263): only a spec winner standing
# against the recorded spec figure is like-for-like. No winner means the
# certified-outranks save guard keeps the recorded row; it is not a halt.
if [[ "${_RECORDED_COLLAPSE_DEFERRED:-0}" == "1" ]] \
    && __autotune_recorded_collapse_applies "${_tps:-}" "${BEST_TPS:-0}" \
        "${_stype:-}" "${_snmax:-}" "${WIN_SPEC_N_MAX:-}"; then
    echo ""
    echo "  ⚠ WARN: tps collapse — spec-decode ${BEST_TPS} tps vs" \
         "recorded spec-decode ${_tps} tps (${_stype}/${_snmax}) (>=2x drop)."
    echo "  ⚠ NOT SAVING this row: a collapsed measurement is not a measurement."
    _EXIT3_REASON="tps_collapse"
    _COLLAPSE_CAUSE="${_COLLAPSE_CAUSE:-unattributable}"
    _COLLAPSE_DETAIL="spec ${BEST_TPS} tps vs recorded spec ${_tps} tps (>=2x drop; cause: ${_COLLAPSE_CAUSE})"
    # 3 = adapter backstop, same as the pre-spec collapse guard above.
    exit 3
fi

# ── Engram offload verdict (registry col 51) ────────────────────────────────
# Since v184 every probe launches the engram argv (-ot per_layer_token_embd=CPU
# + --lazy-mode, mmap kept), but nothing measured the alternative: OFF is the
# pre-offload argv — --load-mode none, no engram flags — which is exactly what
# serve emits for a row whose engram column says off.  Two arms at the winning
# spec configuration; OFF must beat ON by ENGRAM_MIN_GAIN_PCT in a same-window
# recheck to take the row, because ON is the incumbent and a noisy single sample
# must not flip a placement.  A skipped or unmeasurable sweep leaves the column
# untouched (""), so the next run asks again rather than inheriting a guess.

# __autotune_kv_bytes_per_element <cache-type> — bytes per KV element for the pool arithmetic.
# q8_0 is 1.06 (32 values per 34 bytes), the figure __kv_mb_per_1k documents; f16/bf16 are
# 2.0.  An unknown type answers 1.06 so the estimate stays at the probe's own assumption.
__autotune_kv_bytes_per_element() {
    case "${1:-q8_0}" in
        f16|bf16|FP16|BF16) printf '2.0' ;;
        f32|FP32)           printf '4.0' ;;
        q4_0|q4_1)          printf '0.56' ;;
        *)                  printf '1.06' ;;
    esac
}

# __autotune_engram_off_footprint <ctx> <ngl> <kv_k> <kv_v> — what the OFF arm must hold on
# the DEVICE, as "<device weights MiB> <kv MiB>".  Empty when the row cannot be priced.
# OFF means the offloaded layer set is resident again, so the device part is the model MINUS
# whatever ngl leaves on the host — the same split __autotune_host_weight_bytes already
# makes — plus the KV cache at this ctx in the certified dtype.
__autotune_engram_off_footprint() {
    local _ctx="${1:-0}" _ngl="${2:-999}" _kvk="${3:-q8_0}" _kv_v="${4:-q8_0}"
    local _model="${MODEL_BYTES:-0}" _layers="${_n_layers:-0}"
    local _host_bytes _dev_mib _bpe_k _bpe_v _bpe _per_1k _kv_mib
    [[ "$_ctx" =~ ^[0-9]+$ ]] && (( _ctx > 0 )) || return 1
    [[ "$_model" =~ ^[0-9]+$ ]] && (( _model > 0 )) || return 1
    [[ "$_layers" =~ ^[0-9]+$ ]] && (( _layers > 0 )) || return 1
    declare -f __autotune_host_weight_bytes >/dev/null 2>&1 || return 1
    declare -f __kv_mb_per_1k >/dev/null 2>&1 || return 1
    _host_bytes=$(__autotune_host_weight_bytes "$_model" "$_layers" "$_ngl")
    [[ "$_host_bytes" =~ ^[0-9]+$ ]] || return 1
    _dev_mib=$(( (_model - _host_bytes) / 1048576 ))
    (( _dev_mib > 0 )) || return 1
    # The LARGER of the two dtypes: an arm that only just misses is still an arm that dies
    # in the loader, and the cost of guessing low is a wasted launch plus a CUDA error.
    _bpe_k=$(__autotune_kv_bytes_per_element "$_kvk")
    _bpe_v=$(__autotune_kv_bytes_per_element "$_kv_v")
    _bpe="$_bpe_k"
    if awk -v a="$_bpe_v" -v b="$_bpe_k" 'BEGIN{exit !(a+0 > b+0)}'; then _bpe="$_bpe_v"; fi
    _per_1k=$(__kv_mb_per_1k "$_layers" "${_kv_heads:-0}" "${_kv_dim:-0}" "$_bpe" "${_swa_layers:-0}")
    [[ "$_per_1k" =~ ^[0-9]+([.][0-9]+)?$ ]] || return 1
    _kv_mib=$(awk -v p="$_per_1k" -v c="$_ctx" 'BEGIN{printf "%d", p * c / 1000}')
    [[ "$_kv_mib" =~ ^[0-9]+$ ]] || return 1
    printf '%d %d\n' "$_dev_mib" "$_kv_mib"
}

# __autotune_engram_off_fits <device MiB> <kv MiB> <pool MiB> [margin MiB] — 0 fits,
# 1 does not, 2 cannot be priced (the launch is then left to decide, not guessed at).
__autotune_engram_off_fits() {
    local _dev="${1:-}" _kv="${2:-}" _pool="${3:-}" _margin="${4:-512}"
    [[ "$_dev" =~ ^[0-9]+$ && "$_kv" =~ ^[0-9]+$ && "$_pool" =~ ^[0-9]+$ ]] || return 2   # 2 = not priced
    [[ "$_margin" =~ ^[0-9]+$ ]] || _margin=512
    if (( _dev + _kv + _margin > _pool )); then return 1; fi
    return 0
}

if [[ $ANY_OK == true && -n $BEST_COMBO && "${HAS_ENGRAM:-0}" == "1" \
    && "${AUTOTUNE_ENGRAM_SWEEP:-1}" != "0" \
    && "${LLM_ENGRAM_OFFLOAD:-auto}" != "0" \
    && "${LLM_ENGRAM_OFFLOAD:-auto}" != "false" \
    && "${LLM_ENGRAM_OFFLOAD:-auto}" != "FALSE" \
    && "${LLM_ENGRAM_OFFLOAD:-auto}" != "no" \
    && "${LLM_ENGRAM_OFFLOAD:-auto}" != "NO" \
    && "${LLM_ENGRAM_OFFLOAD:-auto}" != "off" \
    && "${LLM_ENGRAM_OFFLOAD:-auto}" != "OFF" ]]
then
    _autotune_set_phase "Engram offload"
    IFS=':' read -r _eg_b _eg_u <<< "$BEST_COMBO"
    _EG_MIN_GAIN_PCT=${LLM_AUTOTUNE_ENGRAM_MIN_GAIN_PCT:-5}
    echo ""
    echo "  ── Engram offload sweep: on (lazy CPU table) vs off (--load-mode none) ──"
    echo "  -------------------------------------"
    _eg_skip=0
    if ! _cuda_budget_has_headroom "$_POST_CERT_RESERVE"; then
        _eg_skip=1
        echo "  (budget tight ($(_cuda_cycles)/${CUDA_CYCLE_BUDGET}) —" \
             "skipping engram sweep to preserve certification save)"
    fi
    # PRICE THE OFF ARM BEFORE LAUNCHING IT (v186, 2026-12-08).  `off` puts the offloaded
    # layer set back on the device, and at a ctx the row certifies BECAUSE of the offload
    # that is the one configuration it has already proved it cannot afford.  Measured in
    # the autotune-1 run of 2026-12-08: the arm was launched anyway, spent ~2 min loading
    # at ctx 1048576, and died in common_init_from_params with `CUDA error`
    # (/tmp/at-fail-*, classification=resource_exhausted, cache=q8_0/q8_0).  Every probe
    # after it then measured a degraded card — engram on 48.91 tps, threads 40.83, and the
    # second POSITION 20.54 against p1 50.32 at 27% of max SM clock — which is the drift
    # term that stamped the row INDICATIVE.  A structural OOM is arithmetic, not a
    # measurement: decide it here so the launch is never spent and nothing is poisoned.
    if (( _eg_skip == 0 )); then
        _eg_foot=""
        if declare -f __autotune_engram_off_footprint >/dev/null 2>&1; then
            _eg_foot=$(__autotune_engram_off_footprint "$BEST_CTX" "$WIN_NGL" \
                "$WIN_KVK" "$WIN_KVV") || _eg_foot=""
        fi
        if [[ -n "$_eg_foot" ]]; then
            read -r _eg_dev _eg_kv <<< "$_eg_foot"
            _eg_pool="$EFFECTIVE_POOL_MB"
            _eg_pool_desc="${EFFECTIVE_POOL_MB} MiB effective pool"
            if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]]; then
                # Unified memory: one guest pool for weights AND KV, so price the whole
                # model (MODEL_MB already counts every shard, engram included — the OFF
                # arm has no lazy table) plus KV against a FRESH MemAvailable.  A stale
                # or VRAM-shaped ceiling misprices a borderline arm both ways.
                # swallow-ok: an unreadable /proc/meminfo keeps the EFFECTIVE_POOL_MB fallback
                _eg_avail=$(awk '/^MemAvailable:/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null)
                if [[ "$_eg_avail" =~ ^[0-9]+$ ]] && (( _eg_avail > 0 )) \
                    && [[ "$MODEL_MB" =~ ^[0-9]+$ ]] && (( MODEL_MB > 0 ))
                then
                    _eg_reserve="${LLAMA_FIT_KEEP_RESERVE_MB:-12288}"
                    [[ "$_eg_reserve" =~ ^[0-9]+$ ]] || _eg_reserve=12288
                    _eg_pool=$(( _eg_avail - _eg_reserve ))
                    (( _eg_pool < 0 )) && _eg_pool=0
                    _eg_dev="$MODEL_MB"
                    _eg_pool_desc="${_eg_pool} MiB fresh host pool"
                    _eg_pool_desc="${_eg_pool_desc} (${_eg_avail} MiB MemAvailable, reserve ${_eg_reserve} MiB)"
                fi
            fi
            _eg_fits_rc=0
            __autotune_engram_off_fits "$_eg_dev" "$_eg_kv" "$_eg_pool" \
                "${LLM_AUTOTUNE_ENGRAM_FIT_MARGIN_MB:-512}" || _eg_fits_rc=$?
            if (( _eg_fits_rc == 1 )); then
                _eg_skip=1
                echo "  engram offload sweep: skipped — off needs ${_eg_dev} MiB of weights +" \
                     "${_eg_kv} MiB of KV at ctx $(fmt "$BEST_CTX"), which does not fit the" \
                     "${_eg_pool_desc}; loading it would only spend a launch" \
                     "and a CUDA error, so the on-arm stands (column left untouched)"
            fi
        fi
    fi
    _eg_t_on=""; _eg_t_off=""
    if (( _eg_skip == 0 )); then
        _cuda_guard_or_exit
        _apply_win_spec
        BENCH_ENGRAM="on"
        # samples=1: the sweep is a SELECTION, same contract as the spec blocks.
        _eg_t_on=$(bench_ctx "$BEST_CTX" "$_eg_b" "$_eg_u" 1 "$EFFECTIVE_MMAP" "$WIN_NGL" \
            "filled" "$WIN_KVK" "$WIN_KVV") || _eg_t_on=""
        # swallow-ok: bc on empty/garbage yields 0, normalized below
        _eg_t_on=$(echo "$_eg_t_on" | bc 2>/dev/null || echo "0"); [[ -z "$_eg_t_on" ]] && _eg_t_on=0
        _cuda_guard_or_exit
        BENCH_ENGRAM="off"
        _eg_t_off=$(bench_ctx "$BEST_CTX" "$_eg_b" "$_eg_u" 1 "off" "$WIN_NGL" \
            "filled" "$WIN_KVK" "$WIN_KVV") || _eg_t_off=""
        # swallow-ok: bc on empty/garbage yields 0, normalized below
        _eg_t_off=$(echo "$_eg_t_off" | bc 2>/dev/null || echo "0"); [[ -z "$_eg_t_off" ]] && _eg_t_off=0
        _clear_bench_spec
        # A zero is a FAILED LAUNCH, not a measurement of 0 tps.  Printed as "0 tps" it
        # read like a datum, and the verdict then said "on" as if it had beaten one
        # (measured 2026-12-08, autotune-20261208-101553: "engram on : 48.91 tps
        # engram off: 0 tps").  Name the arm that produced no figure.
        if [[ "$_eg_t_off" == "0" ]]; then
            echo "  engram on : ${_eg_t_on} tps    engram off: UNMEASURABLE" \
                 "($(_last_fail_label)) — keeping on: off produced no figure"
            _eg_off_unmeasured=1
        elif [[ "$_eg_t_on" == "0" ]]; then
            echo "  engram on : UNMEASURABLE ($(_last_fail_label))    engram off: ${_eg_t_off} tps" \
                 "— keeping on: the launch that defines this row failed"
            _eg_off_unmeasured=1
        else
            echo "  engram on : ${_eg_t_on} tps    engram off: ${_eg_t_off} tps"
            _eg_off_unmeasured=0
        fi
        _eg_prov="on"
        if (( _eg_off_unmeasured == 0 )) && awk -v o="$_eg_t_off" -v n="$_eg_t_on" -v g="$_EG_MIN_GAIN_PCT" \
            'BEGIN{exit !(o+0 > 0 && (n+0 <= 0 || o+0 > n+0*(1+g/100)))}'
        then
            _eg_prov="off"
        fi
        _eg_ok=0
        if [[ "$_eg_prov" == "off" ]]; then
            # Same-window recheck (v174 pattern): the selection sample is ONE
            # launch minutes after certification; re-measure BOTH arms adjacent,
            # median-of-3, and require off to beat on by the larger of the gain
            # floor and the drift the recheck itself exposes vs its own sample.
            _cuda_guard_or_exit
            _apply_win_spec
            BENCH_ENGRAM="off"
            _eg_rc_off=$(bench_ctx "$BEST_CTX" "$_eg_b" "$_eg_u" 3 "off" "$WIN_NGL" \
                "filled" "$WIN_KVK" "$WIN_KVV") || _eg_rc_off=""
            # swallow-ok: bc on empty/garbage yields 0, normalized below
            _eg_rc_off=$(echo "$_eg_rc_off" | bc 2>/dev/null || echo "0"); [[ -z "$_eg_rc_off" ]] && _eg_rc_off=0
            _eg_off_n="" _eg_off_sp="" _eg_off_sv="" _eg_off_clk="" _eg_off_th=""
            __autotune_read_probe_meta _eg_off_n _eg_off_sp _eg_off_sv _eg_off_clk _eg_off_th
            _cuda_guard_or_exit
            BENCH_ENGRAM="on"
            _eg_rc_on=$(bench_ctx "$BEST_CTX" "$_eg_b" "$_eg_u" 3 "$EFFECTIVE_MMAP" "$WIN_NGL" \
                "filled" "$WIN_KVK" "$WIN_KVV") || _eg_rc_on=""
            # swallow-ok: bc on empty/garbage yields 0, normalized below
            _eg_rc_on=$(echo "$_eg_rc_on" | bc 2>/dev/null || echo "0"); [[ -z "$_eg_rc_on" ]] && _eg_rc_on=0
            _clear_bench_spec
            if awk -v a="$_eg_rc_off" -v b="$_eg_rc_on" 'BEGIN{exit !(a+0 > 0 && b+0 > 0)}'; then
                _eg_drift=$(awk -v a="$_eg_rc_on" -v b="$_eg_t_on" \
                    'BEGIN{if (b+0>0){d=(a-b<0?b-a:a-b)/b*100; printf "%.4f", d}else print "0"}')
                _eg_margin=$(awk -v g="$_EG_MIN_GAIN_PCT" -v d="$_eg_drift" \
                    'BEGIN{m=(g+0>d+0?g+0:d+0); printf "%.4f", m}')
                _eg_need=$(awk -v b="$_eg_rc_on" -v m="$_eg_margin" \
                    'BEGIN{printf "%.4f", b*(1+m/100)}')
                if awk -v a="$_eg_rc_off" -v n="$_eg_need" 'BEGIN{exit !(a+0 > n+0)}'; then
                    _eg_ok=1
                    WIN_ENGRAM="off"
                    BEST_TPS="$_eg_rc_off"
                    _CERT_SAMPLES_N="${_eg_off_n:-3}"
                    _CERT_SPREAD_PCT="${_eg_off_sp:-}"
                    _CERT_SPREAD_VALS="${_eg_off_sv:-}"
                    _P1_CLOCK_STATE="${_eg_off_clk:-}"
                    _P1_THROTTLE_SW="${_eg_off_th:-0}"
                    _P1_THROTTLE_SHARE="${_AUTOTUNE_PROBE_THROTTLE_SHARE:-}"
                    _P1_WARM_COLD=0
                    if [[ "${P2_CTX:-0}" == "${BEST_CTX:-0}" ]]; then
                        P2_TPS="$BEST_TPS"
                    fi
                    echo "  engram off confirmed in-window: ${_eg_rc_off} tps vs on ${_eg_rc_on}" \
                         "(margin $(awk -v m="$_eg_margin" 'BEGIN{printf "%.1f", m+0}')%)"
                else
                    echo "  engram off FAILED same-window recheck: ${_eg_rc_off} tps <" \
                         "required ${_eg_need} (on ${_eg_rc_on}) — keeping on"
                fi
            else
                echo "  engram off recheck unmeasurable (off=${_eg_rc_off} on=${_eg_rc_on})" \
                     "— keeping on"
            fi
        fi
        if [[ "$_eg_ok" != 1 ]]; then
            WIN_ENGRAM="on"
        fi
        BENCH_ENGRAM="$WIN_ENGRAM"
        if [[ "$WIN_ENGRAM" == "off" ]]; then
            # Serve's engram=off resolves to --load-mode none (the WSL/>=3 GB
            # no-mmap rules apply once the exemption is gone), so the certified
            # mmap IS off — pin it for every probe that follows (threads, TTFT,
            # quality, drift) and for the mmap_mode column this save writes.
            EFFECTIVE_MMAP="off"
        fi
        if [[ "${_eg_off_unmeasured:-0}" == "1" ]]; then
            echo "  engram verdict: ${WIN_ENGRAM} — recorded to the row's engram column," \
                 "but NOT a measured preference: the other arm produced no figure"
        else
            echo "  engram verdict: ${WIN_ENGRAM} — recorded to the row's engram column"
        fi
    else
        echo "  engram sweep: skipped — column left untouched"
    fi
elif [[ "${HAS_ENGRAM:-0}" == "1" && "${AUTOTUNE_ENGRAM_SWEEP:-1}" == "0" ]]; then
    echo "  (AUTOTUNE_ENGRAM_SWEEP=0 — skipping the engram sweep)"
fi


# ── Where the other two knobs stand (2026-11-18) ────────────────────────────
# threads and flash attention were ASSUMED, never measured: every row here certified at
# threads=6 of 20 (the registry's column, not the core count), and flash was pinned on at
# every launch.  Both already have a registry column (9 and 16), so a winner can be
# persisted without a schema change — a probe whose result is discarded would be a success
# message with no write behind it.
#
# THREADS first: on a 10x Cortex-X925 + 10x Cortex-A725 box (LLAMA_CPU_THREADS=10,
# ceiling=20), probe both the 10-P-core base and the 20-core ceiling when above the
# recorded count, reusing BEST_TPS as the initial reference to save a redundant launch.
if [[ $ANY_OK == true && -n $BEST_COMBO && "${AUTOTUNE_THREAD_SWEEP:-1}" != "0" ]]; then
    IFS=':' read -r _th_b _th_u <<< "$BEST_COMBO"
    _th_cap=$(__llm_thread_cap "$CPU_COUNT")
    _th_base=$(__llm_thread_cap "${LLAMA_CPU_THREADS:-$_th_cap}")
    _th_candidates=()
    mapfile -t _th_candidates < <(__autotune_thread_candidates "$TUNE_THREADS" "$_th_base" "$_th_cap")
    if (( ${#_th_candidates[@]} > 0 )); then
        echo ""
        if ! _cuda_budget_has_headroom "$_POST_CERT_RESERVE"; then
            echo "  threads probe: skipped to preserve CUDA cycle budget" \
                 "($(_cuda_cycles)/${CUDA_CYCLE_BUDGET}) — keeping ${RECORDED_THREADS}"
        else
            _cuda_guard_or_exit
            _autotune_set_phase "Phase 5b: threads"
            echo "  ── Phase 5b: threads probe: ${TUNE_THREADS} (recorded) vs ${_th_candidates[*]} (ceiling) ──"
            echo "  -------------------------------------"
            _th_best_threads="$RECORDED_THREADS"
            _th_best_tps="${BEST_TPS:-0}"
            _th_last_tps=""
            _apply_win_spec
            for _th_cand in "${_th_candidates[@]}"; do
                _th_meas="" _th_keep=""
                IFS='|' read -r _th_meas _th_keep <<< "$(__autotune_thread_probe "$_th_cand" "$_th_best_tps")"
                [[ -n "$_th_meas" ]] && _th_last_tps="$_th_meas"
                if [[ "$_th_keep" == "1" ]] && [[ "$_th_meas" =~ ^[0-9] ]] && (( ${_th_meas%%.*} > 0 ))
                then
                    _th_best_threads="$_th_cand"
                    _th_best_tps="$_th_meas"
                fi
            done
            _clear_bench_spec
            TUNE_THREADS="$_th_best_threads"
            if (( TUNE_THREADS != RECORDED_THREADS ))
            then
                echo "  threads winner: ${TUNE_THREADS} (${_th_best_tps} tps — a material gain over the"
                echo "                  recorded count, so column 9 is rewritten below)"
                if _cuda_budget_has_headroom "${_POST_CERT_RESERVE:-2}"; then
                    _cuda_guard_or_exit
                    _apply_win_spec
                    _BENCH_WARM_LABEL="threads-reconf"
                    _th_reconf=$(bench_ctx "$BEST_CTX" "$_th_b" "$_th_u" 5 "$EFFECTIVE_MMAP" "$WIN_NGL" \
                        "filled" "$WIN_KVK" "$WIN_KVV") || _th_reconf=""
                    _BENCH_WARM_LABEL=""
                    _clear_bench_spec
                    if [[ -n "$_th_reconf" ]] && awk -v a="$_th_reconf" 'BEGIN{exit !(a+0 > 0)}'; then
                        _autotune_absorb_warm_state _P1_WARM_COLD
                        BEST_TPS="$_th_reconf"
                        # swallow-ok: metrics file may be absent on edge failure; leave prefill unchanged
                        IFS='|' read -r _fd_th _fp_th _ < "/tmp/at-metrics-$$" 2>/dev/null || true
                        [[ -n "${_fp_th:-}" ]] && BEST_PREFILL="$_fp_th"
                        __autotune_capture_cert_spread
                    else
                        BEST_TPS="$_th_best_tps"
                        _CERT_SAMPLES_N=1
                        _CERT_SPREAD_PCT=""
                        _CERT_SPREAD_VALS=""
                    fi
                else
                    BEST_TPS="$_th_best_tps"
                    _CERT_SAMPLES_N=1
                    _CERT_SPREAD_PCT=""
                    _CERT_SPREAD_VALS=""
                fi
                if [[ "${P2_CTX:-0}" == "${BEST_CTX:-0}" ]]; then
                    P2_TPS="$BEST_TPS"
                fi
            else
                echo "  threads: ${_th_cap} measured ${_th_last_tps:-?} tps against the recorded" \
                     "${RECORDED_THREADS} — no material gain, keeping ${RECORDED_THREADS}"
            fi
        fi
    else
        echo "  threads probe: skipped — the ceiling (${_th_cap:-?}) is not above ${TUNE_THREADS}"
    fi
fi

# FLASH is deliberately NOT probed here, and the reason is a measured refusal rather than a
# missing column: a QUANTISED V cache will not load with flash attention off (llama.cpp:
# "quantized V cache requires flash_attn to be enabled", then "failed to create context",
# measured 2026-11-11 on both the CUDA and CPU paths).  Rows certify at k/v q8_0, so an
# FA-off arm would fail its launch on nearly every row and spend a cycle proving a fact we
# already know.  The arm becomes meaningful only when the KV sweep has chosen f16 — then
# flash-off is loadable, and f16/f16 measured recall 1.00 at every depth.

# ttft_probe — time-to-first-token at a config (AUTOTUNE-003).
ttft_probe() {
    local c="$1" b="$2" u="$3" mmap_mode="${4:-auto}" override_ngl="${5:-}"
    local kv_k="${6:-q8_0}" kv_v="${7:-q8_0}"
    local effective_ngl="${override_ngl:-${BENCH_NGL:-999}}"
    local autotune_port="${AUTOTUNE_PORT:-18082}"
    local health_url="http://127.0.0.1:$autotune_port"
    local flash_attn="on" pid="" hw=0

    # This probe's OWN failure class.  The name is per-PID, not per-probe, so a class
    # written by an earlier rung must not survive into this one's message.
    if ! : > "/tmp/at-ttft-metrics-$$"; then
        warn "  could not clear /tmp/at-ttft-metrics-$$ — a stale class may be named"
    fi

    # _ttft_witness <what> — a probe that did not measure names the class and the log.
    # Measured 2026-12-04 (row 2): the only evidence of the crash — `CUDA error: unknown
    # error`, prompt progress 0.71 — was inside this log, and nothing in the run pointed
    # at it, so the failure read as `sample 1: failed` and cost a hand dig through /tmp.
    # The class file is written only on the readiness-expiry arm, so an empty class is
    # the ordinary failure and is left out rather than guessed.
    _ttft_witness() {
        local _cls=""
        if [[ -r "/tmp/at-ttft-metrics-$$" ]]; then
            _cls=$(awk -F'|' 'NR == 1 && NF >= 3 { print $3 }' "/tmp/at-ttft-metrics-$$")
        fi
        warn "  ttft probe ${1} at ctx=$(fmt "$c")${_cls:+ — class ${_cls}} — see /tmp/at-ttft-${MODEL}-c${c}.log"
    }

    local _live_sig
    _live_sig=$(__autotune_live_signature ttft "$c" "$b" "$u" "$mmap_mode" \
        "$effective_ngl" "$kv_k" "$kv_v" "off" "1")
    local _ttft_reused=0
    if __autotune_live_reusable ttft "$_live_sig"; then
        _ttft_reused=1
        pid="$_BENCH_PID"
        _BENCH_LAUNCH_READY=1
    else
        __autotune_live_forget
        cleanup_gpu >&2 || { echo ""; return 1; }
    fi

    # build 10955 removed --no-mmap; an array (not a string) so the two words
    # stay two argv entries and shellcheck's SC2086 stays quiet.
    local -a mmap_flag=()
    [[ $mmap_mode == off ]] && mmap_flag=(--load-mode none)

    # Launch an ephemeral llama-server configured for the TTFT probe.
    _launch_ttft_server() {
        local -a fa_args=()
        [[ $flash_attn == "on" ]] && fa_args=(--flash-attn on) || fa_args=(--flash-attn off)
        # The sampler fragment is built in BOTH launch helpers (the bench spawn and the
        local -a sampler_args=()
        mapfile -t sampler_args < <(_sampler_args "$MODEL_PATH")
        # Engram offload (phase 2): same flags as _bench_spawn — the TTFT probe
        # must launch the argv that will actually be served and certified.
        # BENCH_ENGRAM=off is the sweep's off arm (registry col 51 verdict).
        local _engram_lazy=1
        [[ "$mmap_mode" == "off" ]] && _engram_lazy=0
        local -a engram_args=()
        if [[ "${BENCH_ENGRAM:-on}" != "off" ]]; then
            mapfile -t engram_args < <(__llm_engram_flags "$MODEL_PATH" "$_engram_lazy")
        fi
        local -a spec_args=()
        if [[ "${WIN_SPEC_TYPE:-}" == "ngram" ]]; then
            local _block="${WIN_SPEC_N_MAX:-16}"
            spec_args=(--spec-type ngram-mod --spec-ngram-mod-n-max "$_block" --spec-ngram-mod-n-min "$_block")
        elif [[ "${WIN_SPEC_TYPE:-}" == "draft-mtp" ]]; then
            spec_args=(--spec-type draft-mtp --spec-draft-n-max "${WIN_SPEC_N_MAX:-3}")
            if [[ -n "${WIN_SPEC_DRAFT_PATH:-}" ]]; then
                spec_args+=(--spec-draft-model "$WIN_SPEC_DRAFT_PATH" --spec-draft-backend-sampling)
                if [[ "${WIN_SPEC_NGL:-0}" =~ ^[0-9]+$ ]] && (( WIN_SPEC_NGL > 0 )); then
                    spec_args+=(--spec-draft-ngl "$WIN_SPEC_NGL")
                elif [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]]; then
                    spec_args+=(--spec-draft-ngl 999)
                else
                    spec_args+=(--spec-draft-device none)
                fi
            fi
        elif [[ "${WIN_SPEC_TYPE:-}" == draft-dflash* \
            || "${WIN_SPEC_TYPE:-}" == "draft-lilicorr" ]]; then
            spec_args=(--spec-type "$WIN_SPEC_TYPE" --spec-draft-n-max "${WIN_SPEC_N_MAX:-15}")
            if [[ -n "${WIN_SPEC_DRAFT_PATH:-}" ]]; then
                spec_args+=(--spec-draft-model "$WIN_SPEC_DRAFT_PATH" --spec-draft-backend-sampling)
                spec_args+=(--spec-draft-ngl "${WIN_SPEC_NGL:-999}")
            fi
        fi
        if [[ "${WIN_SPEC_SAMPLING:-}" == "probabilistic" \
            && "${WIN_SPEC_TYPE:-}" == draft-* ]]; then
            spec_args+=(--spec-draft-sampling probabilistic)
        fi
        local -a reasoning_args=()
        local _at_r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
        _at_r="${_at_r:-$PWD}"
        local _at_py="${TAC_PYTHON:-${_at_r}/.venv/bin/python3}"
        [[ "$_at_py" != */* || -x "$_at_py" ]] || _at_py="python3"
        mapfile -t reasoning_args < <(PYTHONPATH="${_at_r}${PYTHONPATH:+:${PYTHONPATH}}" \
            "$_at_py" -m tools.autotune reasoning-flags \
            --override "${LLAMA_REASONING_BUDGET:-}" -- "${MODEL_FILE:-$MODEL_PATH}" "${_arch:-}")
        # Same measured-window sizing as _bench_spawn (v176): a size-derived poll turns
        # a slow load at a larger ctx into a false timeout.
        __autotune_launch_prelude "$c" "$b" "$u" "$kv_k/$kv_v"
        "$LLAMA_BIN" --model "$MODEL_PATH" --port "$autotune_port" --host 127.0.0.1 \
            --ctx-size "$c" --batch-size "$b" --ubatch-size "$u" \
            --threads "$TUNE_THREADS" --n-gpu-layers "$effective_ngl" \
            "${BENCH_MOE_FLAG[@]}" "${BENCH_MMPROJ_FLAG[@]}" \
            --parallel 1 --fit off "${fa_args[@]}" --kv-offload \
            --cache-type-k "$kv_k" --cache-type-v "$kv_v" "${mmap_flag[@]}" \
            "${spec_args[@]}" "${sampler_args[@]}" "${engram_args[@]}" "${reasoning_args[@]}" \
            > "/tmp/at-ttft-${MODEL}-c${c}.log" 2>&1 &
        pid=$!
        _bump_cuda_cycle
        hw=0
        while [[ $hw -lt "$_LAUNCH_WINDOW_S" ]]; do
            sleep 1; hw=$((hw + 1))
            # swallow-ok: exited pid is the startup-death signal handled below
            if ! kill -0 "$pid" 2>/dev/null; then
                if declare -f __autotune_oom_evidence >/dev/null \
                    && __autotune_oom_evidence "/tmp/at-ttft-${MODEL}-c${c}.log" "$pid"; then
                    declare -f _tac_dxg_record_oom_refusal >/dev/null && _tac_dxg_record_oom_refusal
                fi
                return 1
            fi
            # swallow-ok: transient curl errors while server warms up are retried in the poll loop
            if curl -sS --max-time 2 "$health_url/health" 2>/dev/null | grep -q '"status":"ok"'; then
                declare -f _tac_dxg_record_model_load >/dev/null && _tac_dxg_record_model_load
                __autotune_launch_record_ready
                return 0
            fi
            (( _LAUNCH_WINDOW_S > 300 && hw % 60 == 0 )) \
                && warn "    ... still loading (${hw}s / ${_LAUNCH_WINDOW_S}s)"
        done
        return 1
    }
    if (( _ttft_reused == 0 )); then
    _launch_ttft_server || {
        if [[ $flash_attn == "on" ]]; then
            _bench_stop "$pid"
            flash_attn="off"
            # v141: re-arm the window.  The first launch consumed it, so a
            # fallback launch inherited an exhausted hw and reported a timeout
            # instantly.  The retry is a fresh launch: either it serves, or it
            # earns its own full window.
            hw=0
            # swallow-ok: fallback flash_attn=off TTFT launch failure is handled by hw/ready check
            _launch_ttft_server || true
        fi
    }
    if [[ $hw -ge "${_LAUNCH_WINDOW_S:-$AT_WINDOW_S}" && "${_BENCH_LAUNCH_READY:-0}" != "1" ]]; then
        _bench_stop "$pid"
        # v141: publish the class the bench spawn already publishes, so a probe
        # timeout is reported as one instead of the generic OOM label.  Written
        # BESIDE the file the probes own: overwriting theirs would replace a
        # real class (load_fail, loader_crash_unknown) with a later guess.
        echo "0|0|window_timeout" > "/tmp/at-ttft-metrics-$$"
        _ttft_witness "timed out"
        __autotune_live_forget
        echo ""; return 1
    fi
    _BENCH_PID="$pid"; _BENCH_LOG="/tmp/at-ttft-${MODEL}-c${c}.log"
    _LIVE_FA="$flash_attn" __autotune_live_record "$_live_sig"
    fi

    # Pre-flight: one real completion confirms the slot is actually serving
    local _r="${TAC_HARNESS_ORIG_REPO:-${REPO_ROOT:-${_SELF_DIR:+${_SELF_DIR}/..}}}"
    _r="${_r:-$PWD}"
    local pf_ok=0 pf_w=0
    while [[ $pf_w -lt 60 ]]; do
        if PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$TAC_PYTHON" -m tools.autotune ttft-preflight \
            --url "$health_url" --timeout 5; then
            pf_ok=1; break
        fi
        # swallow-ok: exited pid aborts pre-flight wait on server death
        kill -0 "$pid" 2>/dev/null \
            || { _ttft_witness "died during the pre-flight"; __autotune_live_forget; echo ""; return 1; }
        sleep 1; pf_w=$((pf_w + 1))
    done
    if [[ $pf_ok -ne 1 ]]; then
        _bench_stop "$pid"; __autotune_live_forget
        _ttft_witness "failed the pre-flight completion"
        echo ""; return 1
    fi

    # Streaming payload: the workload prompt fills the cache (same length
    local ttft_payload="/tmp/at-ttft-${MODEL}-${c}.json"
    local _fill_tokens
    _fill_tokens=$(awk -v cc="$c" -v r="$FILL_RATIO" 'BEGIN{printf "%d", cc*r}')
    [[ $_fill_tokens -gt $FILL_MAX_TOKENS ]] && _fill_tokens=$FILL_MAX_TOKENS
    [[ $_fill_tokens -lt $FILL_MIN_TOKENS ]] && _fill_tokens=$FILL_MIN_TOKENS
    if [[ "${BENCH_NGL:-999}" == "0" ]]; then
        local _cpu_cap=8192
        [[ $_fill_tokens -gt $_cpu_cap ]] && _fill_tokens=$_cpu_cap
    fi
    local _fill_source
    _fill_source="$(__workload_prompt_text "$WORKLOAD")"
    PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$TAC_PYTHON" -m tools.autotune build-ttft-payload \
        --tokens "$_fill_tokens" --out "$ttft_payload" --source "$_fill_source"

    local start_ns; start_ns=$(date +%s%N)
    local body="/tmp/at-ttft-body-$$"
    local parsed
    # AUTOTUNE-003: the stream probe must POST to the chat-completions
    parsed=$(PYTHONPATH="${_r}${PYTHONPATH:+:${PYTHONPATH}}" "$TAC_PYTHON" -m tools.autotune ttft-stream \
        --url "$health_url/v1/chat/completions" \
        --payload "$ttft_payload" \
        --start-ns "$start_ns" \
        --body "$body" \
        --timeout 1200)
    local _tt_rc=$?
    local end_ns; end_ns=$(date +%s%N)
    if [[ $_tt_rc -ne 0 ]] || [[ -z "$parsed" ]]; then
        _bench_stop "$pid"; __autotune_live_forget
        # A request/stream failure (HTTP 400, connection reset, etc.) is NOT
        _ttft_witness "failed"
        return 1
    fi

    local total_ms=$(( (end_ns - start_ns) / 1000000 ))
    local ttft_ms delivered per_step
    IFS='|' read -r ttft_ms delivered <<< "$parsed"
    [[ "$ttft_ms" =~ ^[0-9]+$ ]] || ttft_ms=0
    [[ "$delivered" =~ ^[0-9]+$ ]] || delivered=0
    if [[ $ttft_ms -gt 0 ]] && [[ $delivered -gt 0 ]] && [[ $total_ms -gt $ttft_ms ]]; then
        per_step=$(awk -v t="$total_ms" -v f="$ttft_ms" -v d="$delivered" 'BEGIN{printf "%.1f", (t-f)/d}')
    else
        per_step=0
    fi
    echo "${ttft_ms}|${per_step}"
}

# ── AUTOTUNE-003: time-to-first-token at the winning config ─────────────────
# EMPTY, not 0: 0 is a real number to the registry writer, so a probe that never measured
# would be saved as the best possible latency.  A blank column is the honest unmeasured.
TTFT_MS=""; TTFT_PER_STEP=""
if [[ $ANY_OK == true && -n $BEST_COMBO ]]; then
    IFS=':' read -r BEST_B BEST_U <<< "$BEST_COMBO"
    if ! _cuda_budget_has_headroom "$_CERT_TAIL_RESERVE"; then
        # TTFT and the second-position recheck are one launch each.  TTFT is a SECONDARY
        # latency metric, so a budget that cannot pay for the pair spends nothing here and
        # the row saves what it measured (v175).  The second position is gated the same way
        # below and stamps the row INDICATIVE, so ttft stays unmeasured on an indicative row.
        echo ""
        echo "  TTFT probe: skipped to preserve CUDA cycle budget" \
             "($(_cuda_cycles)/${CUDA_CYCLE_BUDGET}) — ttft stays unmeasured"
    else
        _autotune_set_phase "Phase 5c: TTFT"
        echo ""
        # 1 sample (not 3): TTFT is a secondary latency metric; a single sample
        echo "  ── Phase 5c: TTFT probe at ctx=$(fmt "$BEST_CTX")  (workload ${WORKLOAD}, 1 sample) ──"
        echo "  ---------------------"
        _tt_samples=()
        _ps_samples=()
        _tt=$(ttft_probe "$BEST_CTX" "$BEST_B" "$BEST_U" "$EFFECTIVE_MMAP" "$WIN_NGL" "$WIN_KVK" "$WIN_KVV") || _tt=""
        if [[ -n "$_tt" ]]; then
            IFS='|' read -r _ttv _psv <<< "$_tt"
            echo "  sample 1: ttft ${_ttv:-0} ms (per-step decode ${_psv:-0} ms/token)"
            [[ "$_ttv" =~ ^[0-9]+$ ]] && _tt_samples+=("$_ttv")
            [[ "$_psv" =~ ^[0-9]+(\.[0-9]+)?$ ]] && _ps_samples+=("$_psv")
        else
            echo "  sample 1: failed"
        fi
        if [[ ${#_tt_samples[@]} -ge 1 ]]; then
            TTFT_MS=$(printf '%s\n' "${_tt_samples[@]}" | LC_ALL=C sort -n | awk '{a[NR]=$1} END { if (NR%2) print a[(NR+1)/2]; else printf "%.0f\n", (a[NR/2]+a[NR/2+1])/2 }')
            TTFT_PER_STEP=$(printf '%s\n' "${_ps_samples[@]}" | LC_ALL=C sort -n | awk '{a[NR]=$1} END { if (NR%2) print a[(NR+1)/2]; else printf "%.1f\n", (a[NR/2]+a[NR/2+1])/2 }')
            if (( ${#_tt_samples[@]} == 1 )); then
                echo "  ttft: ${TTFT_MS} ms (single sample)  per-step decode: ${TTFT_PER_STEP} ms/token"
            else
                echo "  ttft: ${TTFT_MS} ms (median)  per-step decode: ${TTFT_PER_STEP} ms/token"
            fi
        fi
    fi
fi

# ── AUTOTUNE-004 retired (2026-09-14): there is no envelope to measure ──────
WIN_PARALLEL=1

# REF: ubuntu-console card ca23ec0a — cleanup_gpu uses AUTOTUNE_PORT (18082), not the production port 18081
_autotune_failure_report() {
    local _src="/tmp/at-fail-$$" _cls="unclassified" _config="" _log="" _line=""
    local -a _tail=()
    if [[ -r "$_src" ]]; then
        _cls=$(sed -n 's/^classification=//p' "$_src" | head -1)
        _config=$(sed -n 's/^config=//p' "$_src" | head -1)
        _log=$(sed -n 's/^log=//p' "$_src" | head -1)
        mapfile -t _tail < <(sed -n 's/^tail=//p' "$_src")
    fi
    [[ -n "$_cls" ]] || _cls="unclassified"
    _FINAL_FAIL_CLASS="$_cls"

    # The headline must not outrun the class.  It used to say "the model cannot be loaded at any
    case "$_cls" in
        unsupported_arch)
            echo "  failed: the model cannot be loaded at any ctx — NOT CERTIFIED" ;;
        resource_exhausted)
            echo "  failed: every configuration ran out of memory on this card — not certified on this run" ;;
        launch_error)
            echo "  failed: the server rejected its launch before it could be measured — not certified on this run" ;;
        loader_vintage)
            echo "  failed: the file and the loader disagree about a required GGUF key — NOT CERTIFIED" ;;
        incomplete_download)
            echo "  failed: the split GGUF is INCOMPLETE — shards are missing, so nothing was" \
                 "launched and the row is not at fault" ;;
        *)
            echo "  failed: no configuration could be measured — not certified on this run" ;;
    esac
    echo "  reason:  $(__autotune_failure_label "$_cls")"
    if [[ -n "$_config" ]]; then
        echo "  last launch attempted: ${_config}"
    fi
    if (( ${#_tail[@]} > 0 )); then
        echo "  server stderr (last ${#_tail[@]} lines${_log:+ of $_log}):"
        for _line in "${_tail[@]}"; do
            printf '    | %s\n' "$_line"
        done
    elif [[ -n "$_log" ]]; then
        echo "  server stderr: the launch wrote nothing to $_log before it exited"
    else
        echo "  server stderr: no launch output was captured for this run"
    fi

    # A DURABLE verdict is one about the model or the build: an architecture the binary
    if [[ "$_cls" == "unsupported_arch" ]]; then
        if [[ "${AUTOTUNE_SELFTEST:-0}" == "1" ]]; then
            echo "  registry: would mark meas_state=unacceptable (selftest — registry untouched)"
            _FINAL_REGISTRY_STATE="unacceptable (selftest, not written)"
        elif declare -f __llm_autotune_mark_state &>/dev/null \
            && __llm_autotune_mark_state "$MODEL_FILE" "unacceptable"; then
            _FINAL_REGISTRY_STATE="unacceptable"
            echo "  registry: row marked meas_state=unacceptable — NOT CERTIFIED; consumers must not select it"
        else
            _FINAL_REGISTRY_STATE="unmarked (write failed)"
            warn "  registry: WARNING — could not mark $MODEL_FILE not-certified; the row still reads as usable"
        fi
    else
        _FINAL_REGISTRY_STATE="unchanged"
        echo "  registry: row left unchanged — this failure is not a verdict on the model; fix it and re-run"
    fi
    # 2026-11-06 (Wayne): record every classified failure durably, and archive the ones
    _arch="$(dirname "$(readlink -f "$0")")/../bin/llm-archive-unusable.sh"
    if [[ -x "$_arch" ]]; then
        # swallow-ok: the recorder must never change this row verdict; its own output is the record
        "$_arch" --record-failure "$MODEL_FILE" --class "$_cls" || true
        # swallow-ok: a failed assess prints nothing, so the too-big test simply does not fire
        if "$_arch" --assess "$MODEL_FILE" 2>/dev/null | grep -qx verdict=too-big; then
            # swallow-ok: archival failure is reported by the tool; the row verdict stands
            "$_arch" --archive "$MODEL_FILE" --reason "capacity: the weight set exceeds this box guest-RAM ceiling" || true
        fi
    else
        echo "  archive: recorder not found at $_arch - failure not recorded" >&2
    fi
    if [[ -n "${LLM_AUTOTUNE_RESULT_FILE:-}" ]]; then
        echo "  result:  ${LLM_AUTOTUNE_RESULT_FILE}"
    fi
}

__autotune_live_forget
cleanup_gpu 3 >/dev/null 2>&1 || { echo "ERROR: cleanup_gpu failed after 3 retries — port ${AUTOTUNE_PORT:-18082} still bound" >&2; exit 1; }
echo ""

if [[ $ANY_OK == true && -n $BEST_COMBO ]]; then
    IFS=':' read -r BEST_B BEST_U <<< "$BEST_COMBO"

    # Record what the server ACTUALLY served, not what we asked for.  llama.cpp clamps
    if [[ $BEST_CTX -gt 0 ]]
    then
        # AUTOTUNE_SERVED_CTX was captured by bench_ctx from ITS live server, via the
        if [[ "${AUTOTUNE_SERVED_CTX:-}" =~ ^[0-9]+$ ]] && (( AUTOTUNE_SERVED_CTX > 0 ))
        then
            if (( AUTOTUNE_SERVED_CTX != BEST_CTX ))
            then
                echo "  served:  ctx=$(fmt "$AUTOTUNE_SERVED_CTX")  (the server reduced the requested ctx=$(fmt "$BEST_CTX") at load — recording what a client receives)"
            fi
            BEST_CTX=$AUTOTUNE_SERVED_CTX
        else
            echo "  WARNING: the served ctx was never captured from a live server — recording the requested ctx=$(fmt "$BEST_CTX"), which may be larger than this server serves" >&2
        fi
    fi

    # Profile-2 fields only when profile 2 exists (BEST exists ⇒ P2 exists).
    _P2ARGS=("" "" "" "" "")
    [[ $P2_CTX -gt 0 ]] && _P2ARGS=("$P2_CTX" "$P2_B" "$P2_U" "$P2_TPS" "$P2_PREFILL")
    # KV quant save: "QUANT/type-k/type-v" (field 5), refreshing unknown prefix via __quant_label.
    KV_QUANT_SAVE=""
    _quant_prefix="${_qc%%/*}"
    if [[ -z "$_quant_prefix" || "$_quant_prefix" == "unknown" ]] && declare -f __quant_label >/dev/null 2>&1; then
        _q_derived=$(__quant_label "${_gguf_ftype:-}" "$MODEL_FILE")
        [[ -n "$_q_derived" && "$_q_derived" != "unknown" ]] && _quant_prefix="$_q_derived"
    fi
    if [[ -n "$_quant_prefix" ]]; then
        KV_QUANT_SAVE="${_quant_prefix}/${WIN_KVK}/${WIN_KVV}"
    fi
    # Measurement context (2b/3c): the box's load is read ONCE, BEFORE the selftest and
    # swallow-ok: unreadable loadavg falls back to unknown marker '?'
    _row_load=$(cut -d' ' -f1 "${TAC_LOADAVG_FILE:-/proc/loadavg}" 2>/dev/null || echo "?")
    # swallow-ok: missing nproc binary falls back to unknown marker '?'
    _row_cores=$(nproc 2>/dev/null || echo "?")
    # AUTOTUNE_SELFTEST never persists — the canned curve is a decision-logic
    if [[ "${AUTOTUNE_SELFTEST:-0}" == "1" ]]; then
        echo "  (selftest — registry write skipped)"
    elif declare -f __llm_autotune_profile_save &>/dev/null; then
        # SPEC-DEC-004: record the winning spec block + measured acceptance
        # swallow-ok: pgrep exit 1 means no runners, which is the quiet reading — not an error
        _row_ci=$(pgrep -fc '[R]unner\.Worker' 2>/dev/null) || _row_ci=0
        # NOT in a subshell (v126).  Both the word and the reason are script-scope state, and
        __AUTOTUNE_VERDICT=""
        __autotune_measurement_verdict "$_row_load" "$_row_cores" \
            "${ALLOW_CONTENDED:-0}" "${TAC_CONTENDED:-0}" \
            "${START_PSI_PCT:-}" "$_row_ci" >/dev/null
        _meas_state="$__AUTOTUNE_VERDICT"
        if [[ "$_meas_state" == "refuse" ]]; then
            echo "  REFUSING to write: ${__AUTOTUNE_VERDICT_REASON:-the gate named no term} — the box"
            echo "  was CONTENDED, so this row's tps is indicative, not certified — nothing was written."
            echo "  Re-run on a quiet box, or pass --allow-contended to save it as meas_state=indicative."
            exit 1
        fi
        _autotune_set_phase "Phase 6: drift check (p2)"
        echo ""
        echo "  ── Phase 6: certification verification (drift, clocks, quality) ──"
        echo "  ---------------------------------------------------------------"
        # A collapse never reaches here: the guard above exits 3 before the save, so a
        # collapsed row is not written at all (v144).  The verdict is the WEAKEST of the
        # remaining terms, not the load alone.
        # 1a — the POSITION term.  The winner above is a median of 5 taken at ONE point in
        _meas_drift_pct=""
        _meas_pos2=""
        _pos2_skipped=0
        if ! _cuda_budget_has_headroom 1; then
            # The TTFT gate above already decided the PAIR was affordable; this is the last
            # launch and it needs one cycle.  A budget that cannot pay for it is NOT a
            # failed probe, so the row is stamped INDICATIVE with the BUDGET named as the
            # reason (v175) — FAIL CLOSED is kept (v85): one position is not evidence of
            # stability either way.
            echo "  second-position recheck: skipped to preserve CUDA cycle budget" \
                 "($(_cuda_cycles)/${CUDA_CYCLE_BUDGET}) — stamping this row INDICATIVE"
            _pos2_skipped=1
        else
            # Warm the SECOND position on the live server inside bench_once_multi (v181).
            _P2_WARM_COLD=0
            rm -f "/tmp/at-clock-$$" "/tmp/at-clock-raw-$$"
            _apply_win_spec
            _BENCH_WARM_LABEL="drift-p2"
            _meas_pos2=$(bench_ctx "$BEST_CTX" "$BEST_B" "$BEST_U" 5 "$EFFECTIVE_MMAP" \
                "$WIN_NGL" "filled" "$WIN_KVK" "$WIN_KVV") || _meas_pos2=""
            _BENCH_WARM_LABEL=""
            _autotune_absorb_warm_state _P2_WARM_COLD
            _clear_bench_spec
            [[ -n "$_meas_pos2" ]] \
                && _meas_drift_pct=$(__autotune_position_drift "${BEST_TPS:-0}" "$_meas_pos2")
        fi
        # THE POSITION VERDICT IS EVALUATED FURTHER DOWN, after the clock gate (v188).  A clamp
        # there re-measures this position, and a drift judged before that would describe the
        # discarded measurement — the exact defect that made a clamped p2 look like instability.
        # v85: a thermally throttled card is NOT a comparable measurement.  The SW Thermal
        if [[ "${AUTOTUNE_SELFTEST:-0}" != "1" ]]; then
            _th_share="${_P1_THROTTLE_SHARE:-}"
            if [[ -z "$_th_share" ]]; then
                _th_share=$(__autotune_throttle_share_text "${AUTOTUNE_RAW_CLOCK_FILE:-/tmp/at-clock-raw-$$}")
            fi
            if [[ "${_P1_THROTTLE_SW:-0}" == "1" && -n "$_th_share" ]]; then
                # SAVE WITH THE SHARE ATTACHED, AS thermal-limited (v238 ruling,
                # v277 label).  A sustained thermal share used to stamp the row
                # INDICATIVE, so a real measurement was discarded: row 4 read
                # 34.65 tps — 2.9x the certified 12.11 — with the card at 73%
                # and 74 C, and nothing was saved.  The figure is saved with
                # its share attached (history --thermal-pct, summary tag),
                # but meas_state=thermal-limited: not certified-unclamped
                # (it is not comparable to one) and not VOID solely for
                # being thermal.  A HOST CLAMP still refuses — that is the
                # box not being able to run, not the card getting hot.
                _THERMAL_PCT="$(printf '%s' "$_th_share" | sed -n 's/.*(\([0-9][0-9]*\)%).*/\1/p')"
                if [[ "$_THERMAL_PCT" =~ ^[0-9]+$ ]]; then
                    _THERMAL_EXPLAINS=1
                    _THERMAL_TAG="  [thermal-limited ${_THERMAL_PCT}%]"
                    [[ "${_meas_state:-}" == "certified" ]] && _meas_state="thermal-limited"
                    echo "  SW Thermal Slowdown held for ${_th_share} of the measurement —" \
                         "thermal-limited WITH THAT SHARE ATTACHED (not certified-unclamped, not VOID)"
                    _append_verdict_reason "thermal-limited: SW Thermal Slowdown for ${_th_share}"
                else
                    # The share string did not parse, so the percentage cannot be attached.  The
                    # row is still certified, but the reason says the figure is missing rather
                    # than implying a share was recorded.
                    [[ "${_meas_state:-}" == "certified" ]] && _meas_state="thermal-limited"
                    echo "  SW Thermal Slowdown was flagged for this row, but its sample share" \
                         "could not be parsed — thermal-limited WITHOUT a share attached"
                    _append_verdict_reason "thermal-limited; SW Thermal Slowdown share unparseable"
                fi
            elif [[ "${_P1_THROTTLE_SW:-0}" == "1" ]]; then
                # THE FLAG ARRIVED WITHOUT ITS EVIDENCE (v230).  This printed "held for an
                # unknown share — above the 50% bound", which is a bound claim an absent figure
                # cannot support (measured 2026-12-15 10:41 and 10:55).  The flag still stamps
                # the row, because the arm that set it judged a share against the bound; only
                # the phrasing may not pretend to quote one.
                echo "  SW Thermal Slowdown crossed the ${LLM_AUTOTUNE_THERMAL_FRACTION_PCT:-50}% bound" \
                     "in the probe that certified this row; the sample share was not carried over;"
                echo "  stamping this row INDICATIVE"
                _meas_state="indicative"
                _append_verdict_reason "SW Thermal Slowdown above the bound (share not carried)"
            elif [[ -n "${_P1_THROTTLE_SHARE:-}" ]]; then
                echo "  SW Thermal Slowdown was seen in ${_P1_THROTTLE_SHARE} — below the" \
                     "${LLM_AUTOTUNE_THERMAL_FRACTION_PCT:-50}% bound, so it is recorded, not a verdict"
            elif [[ ! -r "/tmp/at-throttle-$$" ]]; then
                _tr_cmd=(
                    timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "${TAC_SMI_BIN:-nvidia-smi}"
                    --query-gpu=clocks_throttle_reasons.active "--format=csv,noheader"
                )
                # swallow-ok: idle throttle fallback ignores missing/unresponsive nvidia-smi
                _throttle=$("${_tr_cmd[@]}" 2>/dev/null | head -1 | tr -d ' ')
                unset _tr_cmd
                if [[ "$_throttle" =~ ^0x[0-9a-fA-F]+$ ]] && (( _throttle & 0x20 )); then
                    echo "  SW Thermal Slowdown is ACTIVE at certification — stamping this row INDICATIVE"
                    _meas_state="indicative"
                    _append_verdict_reason "SW Thermal Slowdown active"
                fi
            fi
            __autotune_eval_p1_clock
            # Sample clocks DURING _meas_pos2 (saved in /tmp/at-clock-$$); the helper falls
            # back to __autotune_clock_state only when no loaded sample is present (v188).
            __autotune_window_clock_state
            if (( _clock_rc == 0 )); then
                IFS=, read -r _clock_trend_pct _clock_of_max <<< "$_clock_state"
                __autotune_judge_clock "/tmp/at-clock-raw-$$" "$_clock_trend_pct" "$_clock_of_max" "P2"
                _clk_verdict="$_CLOCK_VERDICT"
                # THE THIRD DOOR, SAME FACT (v240).  Measured 2026-12-16 15:50: this gate voided
                # a row that had already certified "SW Thermal Slowdown held for 62/81 samples
                # (76%) — certified WITH THAT SHARE ATTACHED", and spent 300 s waiting for a
                # host lift that was never the cause.  Its premise — "the clamp is the HOST's
                # power state (Modern Standby)" — is an assumption, and a recorded thermal share
                # is the evidence that says otherwise.  v239 fixed the P1 form of this; this is
                # the Phase-6 P2 form.  An UNEXPLAINED floor still refuses exactly as before.
                if [[ "${_THERMAL_EXPLAINS:-0}" != "1" && "$_clk_verdict" == "floor" ]]; then
                    _p2_th_share=$(__autotune_p2_thermal_share "/tmp/at-clock-raw-$$")
                    if [[ -n "${_p2_th_share:-}" ]]; then
                        _THERMAL_EXPLAINS=1
                        _THERMAL_PCT="$(printf '%s' "$_p2_th_share" | sed -n 's/.*(\([0-9][0-9]*\)%).*/\1/p')"
                        _THERMAL_TAG="  [thermal-limited ${_THERMAL_PCT}%]"
                        [[ "${_meas_state:-}" == "certified" ]] && _meas_state="thermal-limited"
                        echo "  SW Thermal Slowdown held for ${_p2_th_share} of the P2 window" \
                             "with no S0 entries in 6 h - thermal-limited WITH THAT SHARE" \
                             "ATTACHED (not certified-unclamped, not VOID)"
                        _p2_th_reason="thermal-limited: SW Thermal Slowdown for"
                        _p2_th_reason+=" ${_p2_th_share} of P2 window, no S0 entries in 6h"
                        _append_verdict_reason "$_p2_th_reason"
                    fi
                fi
                if [[ "${_THERMAL_EXPLAINS:-0}" == "1" && "$_clk_verdict" == "floor" ]]; then
                    echo "  card at ${_clock_of_max}% of max clock, below the"
                    echo "  ${AUTOTUNE_CLOCK_FLOOR_PCT}% floor, and the thermal share recorded above"
                    echo "  accounts for it — the figure stands thermal-limited with that share"
                    echo "  attached (v240/v281); no clamp wait."
                    _clk_verdict="ok"
                    _CLOCK_VERDICT="ok"
                fi
                case "$_clk_verdict" in
                    floor)
                           # A CLAMPED CARD IS NOT A MEASUREMENT (v187, 2026-12-08).  Wayne ruled
                           # 2026-12-02 that a bench is either not run while the card is clamped or
                           # the clamp is lifted, and `model bench` implements that as VOID in
                           # 11e-llm-model.sh (__bench_clock_note).  Autotune only STAMPED the row
                           # indicative and saved the figure, which is how 20.54 tps at 27% of max
                           # clock was written beside a real 50.32 — the level is a measurement of
                           # the host's power state, so keeping it as any kind of tps is a lie.
                           #
                           # The clamp is host-side and the guest cannot lift it: the driver refuses
                           # --lock-gpu-clocks and --reset-gpu-clocks at any level (measured
                           # 2026-12-02 via the path-named root helper).  Measured 2026-12-08: the
                           # box entered Windows Modern Standby on Idle Timeout once per minute
                           # from 10:36 (Kernel-Power 506) with STANDBYIDLE at 300 s on AC, and the
                           # only thing that woke it was a mouse move at 10:41:53 — after the save.
                           # So this REFUSES the row and names the lift (bin/standby-keeper.sh via
                           # standby-awake.timer), rather than persisting a damped figure.
                           # `model bench` waits and retries inside a 900 s budget; v188 brought that
                           # here — this gate now runs BEFORE the drift verdict, so a lift can
                           # re-measure the position and the drift judges the figure that stands.
                           echo "  VOID: card clamped at ${_clock_of_max}% of max clock" \
                                "(floor ${AUTOTUNE_CLOCK_FLOOR_PCT}%) — a clamp is not measured"
                           echo "  the clamp is the HOST's power state (Modern Standby); this guest" \
                                "cannot lift it on its own."
                           # BOUNDED WAIT (v188) — parity with `model bench`, which waits rather
                           # than throwing away a run the host was about to let finish.  The wait
                           # can only help if the HOST lifts the clamp (the keeper's nudge does),
                           # so it is skipped when the cycle budget cannot pay for another launch;
                           # AUTOTUNE_CLAMP_WAIT_SECONDS=0 keeps the refuse-immediately form.
                           _clamp_wait="${AUTOTUNE_CLAMP_WAIT_SECONDS:-300}"
                           if [[ "$_clamp_wait" =~ ^[0-9]+$ ]] && (( _clamp_wait > 0 )) \
                               && _cuda_budget_has_headroom 1; then
                               echo "  waiting ${_clamp_wait}s for the host to lift it, then" \
                                    "re-measuring the second position"
                               sleep "$_clamp_wait"
                               _P2_WARM_COLD=0
                               rm -f "/tmp/at-clock-$$" "/tmp/at-clock-raw-$$"
                               _apply_win_spec
                               _BENCH_WARM_LABEL="drift-p2-lift"
                               _meas_pos2=$(bench_ctx "$BEST_CTX" "$BEST_B" "$BEST_U" 5 "$EFFECTIVE_MMAP" \
                                   "$WIN_NGL" "filled" "$WIN_KVK" "$WIN_KVV") || _meas_pos2=""
                               _BENCH_WARM_LABEL=""
                               _autotune_absorb_warm_state _P2_WARM_COLD
                               _clear_bench_spec
                               _meas_drift_pct=""
                               [[ -n "$_meas_pos2" ]] \
                                   && _meas_drift_pct=$(__autotune_position_drift "${BEST_TPS:-0}" "$_meas_pos2")
                               __autotune_window_clock_state
                               if (( _clock_rc == 0 )); then
                                   IFS=, read -r _clock_trend_pct _clock_of_max <<< "$_clock_state"
                                   __autotune_judge_clock "/tmp/at-clock-raw-$$" \
                                       "$_clock_trend_pct" "$_clock_of_max" "P2"
                                   _clk_verdict="$_CLOCK_VERDICT"
                               else
                                   _clk_verdict="unknown"
                               fi
                               case "$_clk_verdict" in
                                   floor) echo "  the clamp did NOT lift within ${_clamp_wait}s" ;;
                                   trend) if [[ "${_THERMAL_EXPLAINS:-0}" == "1" ]]; then
                                              # The slide is the thermal share already recorded
                                              # above, so it explains the trend rather than
                                              # condemning the figure (v238).
                                              echo "  the clamp lifted; the clock trends" \
                                                   "${_clock_trend_pct}%, accounted for by the" \
                                                   "thermal share recorded above — thermal-limited"
                                          else
                                              echo "  the clamp lifted, but the clock now trends" \
                                                   "${_clock_trend_pct}% — stamping this row INDICATIVE"
                                              _meas_state="indicative"
                                              _tr_after="SM clock trend ${_clock_trend_pct}%"
                                              _tr_after+=" > ${AUTOTUNE_PLATEAU_TOL_PCT}%"
                                              _append_verdict_reason "$_tr_after (after the clamp wait)"
                                          fi ;;
                                   unknown)
                                      echo "  SM clock unreadable after the clamp wait —" \
                                           "stamping this row INDICATIVE"
                                      _meas_state="indicative"
                                      _append_verdict_reason \
                                          "SM clock unreadable after clamp wait (unjudged)" ;;
                                   *) echo "  the clamp lifted: the second position re-measured at" \
                                             "${_clock_of_max}% of max clock" ;;
                               esac
                           fi
                           if [[ "$_clk_verdict" == "floor" ]]; then
                               echo "  the figure is refused rather than saved."
                               _clamp_reason="SM clock ${_clock_of_max}% < ${AUTOTUNE_CLOCK_FLOOR_PCT}% floor (VOID)"
                               _append_verdict_reason "$_clamp_reason"
                               # stage=clock: this refusal happens AFTER the measurement, so it must
                               # not be filed as a preflight refusal in the batch's result file.
                               _PREFLIGHT_STAGE="clock"
                               _clamp_detail="card clamped at ${_clock_of_max}% of max clock"
                               _clamp_detail+=" (floor ${AUTOTUNE_CLOCK_FLOOR_PCT}%) at ctx $(fmt "$BEST_CTX")"
                               _clamp_detail+=" — the row is VOID, not indicative; arm bin/standby-keeper.sh"
                               _clamp_detail+=" via standby-awake.timer (nudge.ps1) and re-run"
                               _preflight_refuse card_clamped 1 "$_clamp_detail"
                           fi ;;
                    trend) if [[ "${_THERMAL_EXPLAINS:-0}" == "1" ]]; then
                               # The same physical fact the share above records: the card slid
                               # because it was hot.  Wayne's 2026-12-16 ruling — certify with
                               # the share attached rather than refuse — would be undone if the
                               # trend refused instead, since the slide IS the throttling (v238).
                               echo "  SM clock slid ${_clock_trend_pct}% between the halves of its" \
                                    "window — accounted for by the thermal share recorded above;"
                               echo "  the figure stands thermal-limited with that share attached."
                           else
                               echo "  SM clock still trending ${_clock_trend_pct}% between the halves of its sample"
                               echo "  window (tolerance ${AUTOTUNE_PLATEAU_TOL_PCT}%) — stamping this row INDICATIVE:"
                               echo "  the card was not at a steady clock, so the number is not comparable."
                               _meas_state="indicative"
                               _tr_msg="SM clock trend ${_clock_trend_pct}% > ${AUTOTUNE_PLATEAU_TOL_PCT}%"
                               _append_verdict_reason "$_tr_msg"
                           fi ;;
                    unknown)
                           echo "  SM clock verdict unknown — stamping this row INDICATIVE"
                           _meas_state="indicative"
                           _append_verdict_reason "SM clock unreadable (clock terms unjudged)" ;;
                    *) ;;
                esac
                # The pre-launch warm-up is an ATTEMPT; this window is the measurement.  Say
                # which one decided, so a warm-up that expired on a clamped card is not read
                # as a finding when the sample it precedes held the floor (measured 2026-12-03:
                # warm-up capped at 656 MHz, in-window 2421 MHz, row certified).
                if [[ -n "${__AUTOTUNE_WARM_NOTES:-}" ]]; then
                    if [[ "$_clk_verdict" == "ok" ]]; then
                        echo "  warm-up notes: ${__AUTOTUNE_WARM_NOTES} — the in-window sample held the floor,"
                        echo "                so the pre-launch level is not a finding"
                    else
                        echo "  warm-up notes: ${__AUTOTUNE_WARM_NOTES} — the in-window verdict above decides"
                    fi
                fi
            else
                # FAIL CLOSED (v273): an unreadable clock used to skip the
                # clock terms and certify on the rest — exactly the damped
                # window those terms exist to catch, minus the evidence.
                echo "  clocks.sm could not be read — stamping this row INDICATIVE" \
                     "(the clock terms are unjudged, not passed)"
                _clk_verdict="unknown"
                _meas_state="indicative"
                _append_verdict_reason "SM clock unreadable (clocks.sm; terms unjudged)"
            fi
        fi
        # CONTENTION, SAMPLED AT BOTH POSITIONS (v273).  The verdict above
        # read load/CI once, after p1 and before p2; a neighbour arriving
        # during p2 was invisible to it.  Re-sample load + CI workers now
        # that the final p2 has run and let the WORSE verdict decide.  PSI
        # is deliberately NOT re-sampled: after launch it measures this
        # run's own threads, so the run-start foreign-only reading stands.
        # A p2 refusal demotes to indicative rather than discarding the
        # measured row — the figure exists, it just is not certified.
        # swallow-ok: unreadable loadavg falls back to unknown marker, as at p1
        _p2_load=$(cut -d' ' -f1 "${TAC_LOADAVG_FILE:-/proc/loadavg}" 2>/dev/null || echo "?")
        # swallow-ok: pgrep exit 1 means no runners, which is the quiet reading
        _p2_ci=$(pgrep -fc '[R]unner\.Worker' 2>/dev/null) || _p2_ci=0
        _p2_load_foreign=$(__autotune_foreign_load "$_p2_load" "$_row_cores" \
            "${TUNE_THREADS:-0}")
        _reason_before="${__AUTOTUNE_VERDICT_REASON:-}"
        __autotune_measurement_verdict "$_p2_load_foreign" "$_row_cores" \
            "${ALLOW_CONTENDED:-0}" "${TAC_CONTENDED:-0}" \
            "${START_PSI_PCT:-}" "$_p2_ci" >/dev/null
        _p2_verdict="$__AUTOTUNE_VERDICT"
        _p2_reason="$__AUTOTUNE_VERDICT_REASON"
        __AUTOTUNE_VERDICT_REASON="$_reason_before"
        if [[ "$_p2_verdict" != "certified" && "${_meas_state:-}" == "certified" ]]; then
            echo "  contention at p2 (load ${_p2_load} on ${_row_cores} cores," \
                 "${_p2_ci} CI worker(s)) — stamping this row INDICATIVE"
            _meas_state="indicative"
            _append_verdict_reason "contention at p2: ${_p2_reason:-$_p2_verdict}"
        fi
        # 1a — the POSITION verdict (v188: after the clock gate, so it judges the FINAL
        # second position — the first measurement, or the one the clamp wait produced).
        if (( _pos2_skipped == 1 )); then
            _meas_state="indicative"
            _append_verdict_reason "second-position recheck skipped (cycle budget)"
        elif [[ -z "$_meas_drift_pct" ]]; then
            if _p1_certifies_without_p2; then
                # CLEAN p1, failed p2: certify and record the instrument's failure (v217).
                echo "  the second-position re-measurement produced no figure — p1 stands on its own"
                echo "    (trimmed spread ${_CERT_SPREAD_PCT}% <= ${AUTOTUNE_P2_STRICT_SPREAD_PCT}%," \
                     "p1 clock ${_P1_CLK_VERDICT:-unmeasured}, ${BEST_TPS} tps >= floor ${MIN_TPS})"
                echo "    CERTIFYING on p1; the p2 failure is recorded against the instrument, not the row"
                _append_verdict_reason "second position failed (not comparable);" \
                    "certified on a clean p1 (spread ${_CERT_SPREAD_PCT}%, clock ${_clk_verdict})"
            else
                # FAIL CLOSED (v85): an unmeasurable second position is not evidence of stability.
                echo "  the second-position re-measurement produced no figure — stamping this row INDICATIVE"
                _meas_state="indicative"
                _append_verdict_reason "second-position re-measurement failed"
            fi
        elif awk -v d="$_meas_drift_pct" -v w="$AUTOTUNE_DRIFT_WARN_PCT" 'BEGIN{exit !(d > w)}'; then
            if [[ "${_P1_WARM_COLD:-0}" == "1" || "${_P2_WARM_COLD:-0}" == "1" ]]; then
                echo "  position drift ${_meas_drift_pct}% (p1=${BEST_TPS} p2=${_meas_pos2}) exceeds" \
                     "the ${AUTOTUNE_DRIFT_WARN_PCT}% bound (warm-up expired below" \
                     "${LLM_AUTOTUNE_WARM_FLOOR_PCT:-60}% clock floor) — stamping INDICATIVE"
                _meas_state="indicative"
                _append_verdict_reason \
                    "position drift ${_meas_drift_pct}% > ${AUTOTUNE_DRIFT_WARN_PCT}% (warm-up below clock floor)"
            else
                echo "  position drift ${_meas_drift_pct}% (p1=${BEST_TPS} p2=${_meas_pos2}) exceeds" \
                     "the ${AUTOTUNE_DRIFT_WARN_PCT}% hazard bound — stamping this row INDICATIVE"
                _meas_state="indicative"
                _append_verdict_reason "position drift ${_meas_drift_pct}% > ${AUTOTUNE_DRIFT_WARN_PCT}%"
            fi
        else
            echo "  position drift ${_meas_drift_pct}% (p1=${BEST_TPS} p2=${_meas_pos2}) —" \
                 "within the ${AUTOTUNE_DRIFT_WARN_PCT}% hazard bound"
        fi
        if [[ "${WORKLOAD:-chat}" != "chat" ]]; then
            # The contract probe is a launch of its own (a chat row's probe spawns nothing).
            # A spent budget cannot pay for it and an UNVERIFIED contract is not a
            # certification, so this boundary keeps the pre-v175 refusal for a non-chat
            # row: only a row whose contract needs no launch saves at the ceiling.
            _cuda_guard_or_exit
        fi
        if ! __autotune_task_quality_check; then
            __autotune_quality_error "task-quality contract was not verified — the winner was NOT saved"
            exit 1
        fi
        # CTXBUDGET-003: report how the certified window relates to the observed input
        _row_avg_prompt=$(awk -F'|' -v f="$MODEL_FILE" '$3 == f {print $38; exit}' "$LLM_REGISTRY")
        _ctx_policy=$(__autotune_window_policy "$BEST_CTX" "$_row_avg_prompt")
        case "$_ctx_policy" in
            profile-missing)
                echo "  profile: not measured yet (cols 36-38 empty) — max-ctx certification unchanged" ;;
            profile-fits:*)
                echo "  ${_ctx_policy}" ;;
            profile-over:*)
                echo "  ${_ctx_policy} (a smaller window would cover the observed profile)" ;;
            profile-under:*)
                echo "  WARNING: ${_ctx_policy} — the observed prompt does not fit this window" ;;
            *)
                echo "  WARNING: window policy returned an unexpected verdict '${_ctx_policy}'" ;;
        esac
        # v85: the REAL sample count and spread of the measurement that set BEST_TPS,
        # snapshotted before the position recheck rewrote the shared files (v176).
        _meas_n="${_CERT_SAMPLES_N:-5}"
        [[ "$_meas_n" =~ ^[0-9]+$ ]] || _meas_n=5
        _meas_spread="${_CERT_SPREAD_PCT:-}"
        if [[ ! "$_meas_spread" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
            # FAIL CLOSED (v273): an empty spread used to pass this term by
            # construction — the regex simply did not match and no demotion
            # fired.  No captured spread is unjudged stability, not stability.
            echo "  sample spread was not captured — stamping this row INDICATIVE"
            _meas_state="indicative"
            _append_verdict_reason "sample spread unmeasured (not captured)"
        fi
        if [[ "$_meas_spread" =~ ^[0-9]+([.][0-9]+)?$ ]] \
            && awk -v s="$_meas_spread" -v w="$AUTOTUNE_SPREAD_WARN_PCT" 'BEGIN{exit !(s > w)}'; then
            echo "  sample spread ${_meas_spread}% exceeds ${AUTOTUNE_SPREAD_WARN_PCT}% — stamping INDICATIVE"
            if [[ -n "${_CERT_SPREAD_VALS:-}" ]]; then
                echo "    samples: ${_CERT_SPREAD_VALS}"
            fi
            _meas_state="indicative"
            _append_verdict_reason "sample spread ${_meas_spread}% > ${AUTOTUNE_SPREAD_WARN_PCT}%"
        fi
        # The clean-room drain is the term that proves single-tenancy.  If it closed with
        # VRAM still moving, the baseline below was read on a card another process owned
        # (measured 2026-12-03: "still moving (4311 MiB) after 30s" then verdict=pass, and a
        # stale GPU process was killed later in row 5).  Not a failed probe — an unproved
        # baseline, which is INDICATIVE (v176).
        if [[ "${AUTOTUNE_DRAIN_UNSETTLED:-0}" == "1" ]]; then
            echo "  the clean-room drain did not settle before this run — stamping INDICATIVE" \
                 "(single-tenancy was not proved)"
            _meas_state="indicative"
            _append_verdict_reason "clean-room drain unsettled (contention at start)"
        fi
        # A below-floor verdict is saved as autotuned=slow, not "yes" and not "no":
        # swallow-ok: an unusable bc is the below-floor branch, which records "slow" — the safe side
        if [[ $(echo "$BEST_TPS >= $MIN_TPS" | bc 2>/dev/null || echo "0") == 1 ]]
        then
            AUTOTUNE_SAVE_STATE=yes
        else
            AUTOTUNE_SAVE_STATE=slow
        fi
        export AUTOTUNE_SAVE_STATE
        # ── MEASUREMENT HISTORY (v219) ──────────────────────────────────────
        # What the registry cannot hold: the five raw samples, the clock verdict, and
        # whether the second position produced a figure at all.  "no-figure" and
        # "measured" are different facts and only the first is a statement about the
        # instrument; collapsing them is what hid a 113/113 p2 failure rate until the
        # values were read back out of the logs (v217).  Written even when the row is
        # kept rather than overwritten: this is a record of the measurement, not of the
        # registry write.  Non-fatal, but it says so when it does not land.
        _hist_p2="no-figure"
        (( _pos2_skipped == 1 )) && _hist_p2="skipped-budget"
        [[ -n "${_meas_drift_pct:-}" ]] && _hist_p2="measured"
        if [[ -z "${LLM_STATE_DIR:-}" ]]; then
            echo "  WARNING: LLM_STATE_DIR is unset — the measurement history record was NOT written"
        elif [[ -z "${_CERT_SPREAD_VALS:-}" ]]; then
            echo "  WARNING: no per-sample values were captured — the measurement history record was NOT written"
        elif _hist_pair="$(_at_record_python)"; then
            PYTHONPATH="${_hist_pair#*|}" "${_hist_pair%%|*}" -m tools.autotune history-append \
                --file "$LLM_STATE_DIR/autotune-history.jsonl" \
                --model "$MODEL_FILE" --box "${TAC_HOST_PROFILE:-}" \
                --ctx "$BEST_CTX" --batch "$BEST_B" --ubatch "$BEST_U" \
                --kv "${WIN_KVK}/${WIN_KVV}" --ngl "${WIN_NGL:-}" \
                --workload "${WORKLOAD:-chat}" \
                --samples "${_CERT_SPREAD_VALS}" \
                --spread-pct "${_CERT_SPREAD_PCT:-}" \
                --clock-verdict "${_clk_verdict:-}" \
                --clock-pct-of-max "${_clock_of_max:-}" \
                --p2-state "$_hist_p2" \
                --p2-tps "${_meas_pos2:-}" --drift-pct "${_meas_drift_pct:-}" \
                --thermal-pct "${_THERMAL_PCT:-}" \
                --engine-build "${LLAMA_BUILD_ID:-}" \
                --meas-state "${_meas_state:-indicative}" \
                || echo "  WARNING: the measurement history record was NOT written (history-append failed)"
        else
            echo "  WARNING: no usable python for tools.autotune — the measurement history record was NOT written"
        fi
        _save_carve="$VRAM_TOTAL"
        _win_flash_attn="on"
        [[ -r "/tmp/at-fa-$$" ]] && _win_flash_attn=$(< "/tmp/at-fa-$$")
        # A certified row is NOT replaced by a slower measurement (v180, 2026-12-04).
        # Row 5 was about to lose 13.57 tps at ctx 40960 / batch 4096-4096 to 10.21 at
        # 146432 / 1024-256, stamped INDICATIVE — a different window AND batch, so the
        # comparison is cross-coordinate as well as slower.  The collapse guard catches
        # only a >=2x drop; this is the ordinary band where a re-tune silently loses
        # throughput.  Keep the certified figure and name what this run measured.
        if [[ "${_row_meas_state:-}" == "certified" \
            && ( "${_meas_state:-}" == "indicative" || "${_meas_state:-}" == "thermal-limited" ) ]]; then
            echo "  keeping the certified row: this run is ${_meas_state}" \
                 "(${__AUTOTUNE_VERDICT_REASON:-unstated}) — not overwriting certified ${_tps} tps"
            _ROW_KEPT_CERTIFIED=1
        elif __autotune_certified_outranks "$_row_meas_state" "$_tps" "$BEST_TPS"; then
            echo "  keeping the certified row: best this run ${BEST_TPS} tps at ctx $(fmt "$BEST_CTX")" \
                 "is slower than the certified ${_tps} tps at ctx $(fmt "$_ctx") — not saved"
            _ROW_KEPT_CERTIFIED=1
        else
            _save_spec_type="$WIN_SPEC_TYPE"
            if (( _SPEC_SWEEP_RAN == 1 )) && [[ -z "${WIN_SPEC_N_MAX:-}" ]]; then
                _save_spec_type="__CLEAR__"
            fi
            _save_pair=""
            _save_py=""
            _save_repo=""
            if declare -F __llm_autotune_profile_save_json &>/dev/null \
                && _save_pair="$(_at_record_python)"; then
                _save_py="${_save_pair%%|*}"
                _save_repo="${_save_pair#*|}"
                PYTHONPATH="$_save_repo" "$_save_py" - "/tmp/at-save-$$.json" \
                    "$MODEL_FILE" "native" "$BEST_CTX" "$BEST_B" "$BEST_U" "$WIN_PARALLEL" "256" "$BEST_TPS" \
                    "$BEST_PREFILL" "${_P2ARGS[0]:-}" "${_P2ARGS[1]:-}" "${_P2ARGS[2]:-}" "${_P2ARGS[3]:-}" \
                    "${_P2ARGS[4]:-}" "$KV_QUANT_SAVE" "$WIN_NGL" "$_save_spec_type" "$WIN_SPEC_DRAFT_MODEL" \
                    "$WIN_SPEC_N_MAX" "$WIN_SPEC_NGL" "$WIN_SPEC_ACCEPT_LEN" "$WORKLOAD" "$TTFT_MS" \
                    "$_row_load" "$_meas_n" "$_meas_spread" "$_meas_drift_pct" "$_meas_state" "$_ctx_policy" \
                    "$LLAMA_BUILD_ID" "$_save_carve" "$TUNE_THREADS" "$EFFECTIVE_MMAP" "$_win_flash_attn" \
                    "$WIN_ENGRAM" "${AUTOTUNE_SAVE_STATE:-yes}" "${LLAMA_THREAD_CAP:-6}" \
                    "$WIN_SPEC_SAMPLING" <<'PY' \
                    || { echo "  ERROR: failed to stage typed save payload"; exit 1; }
import json, sys
from tools.fsutil import atomic_write_text
a = sys.argv[2:]
payload = {
    "model_ref": a[0], "backend": a[1], "ctx_size": int(a[2]),
    "batch": int(a[3]), "ubatch": int(a[4]), "parallel": int(a[5]),
    "fit_target_mb": int(a[6]), "tps": a[7], "prefill_tps": a[8],
    "p2_ctx": a[9], "p2_batch": a[10], "p2_ubatch": a[11], "p2_tps": a[12],
    "p2_prefill": a[13], "kv_quant": a[14], "ngl": a[15],
    "spec_type": a[16], "spec_draft_model": a[17], "spec_n_max": a[18],
    "spec_ngl": a[19], "spec_accept_len": a[20], "workload": a[21],
    "ttft_ms": a[22], "meas_load": a[23], "meas_n": a[24],
    "meas_spread_pct": a[25], "meas_drift_pct": a[26],
    "meas_state": a[27], "ctx_policy": a[28], "llama_build": a[29],
    "gpu_carve": a[30], "threads_override": a[31],
    "mmap_mode_override": a[32], "flash_attn_override": a[33],
    "engram": a[34], "save_state": "slow" if a[35] == "slow" else "yes",
    "thread_cap": int(a[36]) if a[36].isdigit() else 6,
    "spec_draft_sampling": a[37] if len(a) > 37 else "",
}
atomic_write_text(sys.argv[1], json.dumps(payload, indent=2) + "\n")
PY
                __llm_autotune_profile_save_json "/tmp/at-save-$$.json" \
                    || { echo "  ERROR: registry write not verified - the winner was NOT saved"; exit 1; }
            else
                __llm_autotune_profile_save "$MODEL_FILE" "native" "$BEST_CTX" "$BEST_B" "$BEST_U" "$WIN_PARALLEL" "256" "$BEST_TPS" \
                    "" "$BEST_PREFILL" "${_P2ARGS[@]}" "$KV_QUANT_SAVE" "$WIN_NGL" \
                    "$_save_spec_type" "$WIN_SPEC_DRAFT_MODEL" "$WIN_SPEC_N_MAX" "$WIN_SPEC_NGL" "" "$WIN_SPEC_ACCEPT_LEN" \
                    "$WORKLOAD" "$TTFT_MS" \
                    "$_row_load" "$_meas_n" "$_meas_spread" "$_meas_drift_pct" "$_meas_state" "$_ctx_policy" \
                    "$LLAMA_BUILD_ID" "$_save_carve" \
                    "$TUNE_THREADS" "$EFFECTIVE_MMAP" "$_win_flash_attn" \
                    "" "$WIN_ENGRAM" "$WIN_SPEC_SAMPLING" \
                    || { echo "  ERROR: registry write not verified - the winner was NOT saved"; exit 1; }
            fi
        fi
    else
        # A missing helper used to take NEITHER branch and then still print the
        echo "  ERROR: __llm_autotune_profile_save is not loaded — the winner was NOT saved." >&2
        echo "         The console's llm-manager helpers failed to load; look for 'missing sub-module' above." >&2
        exit 1
    fi

    _autotune_set_phase "Summary"
    echo ""
    echo "  ── Summary & save ──"
    echo "  --------------------"

    # Capability verdict relative to the floor (filled-cache decode TPS). We
    # swallow-ok: bc fallback 0 treats unparseable BEST_TPS conservatively as below floor
    if [[ $(echo "$BEST_TPS >= $MIN_TPS" | bc 2>/dev/null || echo "0") == 1 ]]; then
        # THE SHARE IS PART OF THE VERDICT (v238): a certified figure taken on a throttling card
        # is only honest if the reader can see what it was taken under.
        echo "  ✓ meets floor: ${BEST_TPS} tps >= ${MIN_TPS} at ctx $(fmt "$BEST_CTX")${_THERMAL_TAG:-}"
    else
        # SAY WHICH WINDOW, AND HOW LOW THE SEARCH ACTUALLY GOT (v234).  Measured 2026-12-15
        # 19:15-19:37, row 4: the walk reached ctx 46,080 and measured 9.44 tps, then this line
        # reported "6.06 tps < 10 even at min ctx" — the figure from the FAILED capacity ctx,
        # and a claim that the walk reached min ctx which the run never established.  A row
        # that reports its worst rung as its verdict reads as a slower card than it is.
        echo "  ⚠ below floor: ${BEST_TPS} tps < ${MIN_TPS}$(__autotune_floor_miss_note "$BEST_CTX" "$MIN_CTX")" \
            "— too slow for our purposes"
        echo "    recording best-effort config (max TPS) for capability profiling"
        # Name the ceiling the file size implies, so "slow" is read as the hardware rather
        # than as a search that gave up.  Dense only: a MoE streams its ACTIVE experts, so
        # size x tps is not its bandwidth and the arithmetic would be a lie there.
        if [[ ${HAS_MOE:-0} != 1 ]] && (( MODEL_MB > 0 )); then
            _ceil=$(awk -v mb="$MODEL_MB" -v bw="$MEM_BW_GB_S" 'BEGIN{printf "%.1f", bw*1000/mb}')
            _stream=$(awk -v mb="$MODEL_MB" -v tps="$BEST_TPS" 'BEGIN{printf "%.0f", mb*tps/1000}')
            echo "    hardware ceiling: ${MODEL_MB} MiB streamed per token at ~${MEM_BW_GB_S} GB/s" \
                 "~ ${_ceil} tps; this row measured ${_stream} GB/s of it"
            echo "    (a dense model cannot beat bandwidth/size — the lever is a smaller quant,"
            echo "     not another flag; LLM_MEM_BW_GB_S overrides the bus figure)"
        fi
        echo "    NOTE: below-floor can also be WSL2 GPU degradation (dxgkrnl tps collapse,"
        echo "          not just model slowness) — if the tps is implausibly low for this"
        echo "          model, restart WSL (wsl --shutdown) and re-tune to disambiguate."
    fi
    echo "      prefill: $(fmtf "${BEST_PREFILL:-0}") tok/s"
    if [[ $MIN_PREFILL_TPS != 0 ]]; then
        # swallow-ok: bc fallback 0 skips prefill warning if prefill figure unparseable
        if [[ $(echo "${BEST_PREFILL:-0} < $MIN_PREFILL_TPS" | bc 2>/dev/null || echo 0) == 1 ]]; then
            echo "  ⚠ prefill $(fmtf "${BEST_PREFILL:-0}") tok/s below prefill floor ${MIN_PREFILL_TPS}"
        fi
    fi
    if [[ $WIN_NGL != "$BENCH_NGL" ]]; then
        echo "  ✓ ngl swept: ${BENCH_NGL} -> ${WIN_NGL}"
    fi
    if [[ "$WIN_KVK:$WIN_KVV" != "q8_0:q8_0" ]]; then
        echo "  ✓ KV quant swept: cache k=$WIN_KVK v=$WIN_KVV"
    fi
    if [[ -n "$WIN_ENGRAM" ]]; then
        echo "  ✓ engram offload swept: verdict ${WIN_ENGRAM} (registry col 51)"
    fi
    if [[ $P2_CTX -gt 0 ]]; then
        echo "  profile 2: ctx=$(fmt "$P2_CTX")  batch=$(fmt "$P2_B")/$(fmt "$P2_U")  ${P2_TPS} tps (prefill $(fmtf "${P2_PREFILL:-0}"))"
    fi

    END_TS=$(date -u '+%H:%M:%S')
    DURATION=$(( $(date +%s) - START_EPOCH ))
    printf '  time:    %s \u2192 %s UTC  (%dm %ds)\n' "$START_TS" "$END_TS" $((DURATION/60)) $((DURATION%60))
    echo "  winner:  ctx=$(fmt "$BEST_CTX")  batch=$(fmt "$BEST_B")/$(fmt "$BEST_U")  ${BEST_TPS} tps  (workload ${WORKLOAD})"
    if [[ -n "$TTFT_MS" ]]; then
        echo "  ttft:    ${TTFT_MS} ms at ctx=$(fmt "$BEST_CTX")  (single sample, per-step decode ${TTFT_PER_STEP} ms/token)"
    fi
    echo "  envelope: ctx=$(fmt "$BEST_CTX") / parallel ${WIN_PARALLEL}"

    _autotune_print_saved_row

    # v253: depth-confirm after the full-path save too (advisory only).
    _autotune_depth_confirm_advisory

    # Measurement context (2026-09-16).  A certified tps is only comparable to another
    if [[ "$_row_load" =~ ^[0-9.]+$ && "$_row_cores" =~ ^[0-9]+$ ]] \
        && awk -v l="$_row_load" -v c="$_row_cores" 'BEGIN{exit !(l > c)}'
    then
        echo "  WARNING: measured at load ${_row_load} on ${_row_cores} cores — the box was CONTENDED, so this row's tps is indicative, not certified (retuning advised on a quiet box)."
    elif [[ "${_meas_state:-}" == "thermal-limited" ]]; then
        echo "  WARNING: ${__AUTOTUNE_VERDICT_REASON:-sustained SW thermal clamp} — this row's tps is"
        echo "  THERMAL-LIMITED, not certified-unclamped and not comparable to an unclamped figure."
        echo "  Load was ${_row_load} on ${_row_cores} cores."
    elif [[ "${_meas_state:-}" == "indicative" ]]; then
        # DEFAULT THE PARAMETER.  `_meas_state` is assigned only inside the save branch, so
        # NAME THE ACTUAL CONSTRAINT (v236).  Measured 2026-12-16 00:08: load was 1.64 on 12
        # cores — the box WAS quiet — yet this said "load 1.64 was under 12 cores (retuning
        # advised on a quiet box)", which advises the exact condition it had.  The row was
        # stamped for a thermal share; the advice must follow the reason named.
        # A LOAD BELOW THE CORE COUNT IS NOT "QUIET" (v241).  The sentence here read "The box
        # itself was quiet (load 7.53 on 12 cores), so the constraint is not contention" — but
        # 7.53 on 12 cores is 63% of the machine, and that run's own samples were bimodal at
        # 6.06/6.55 and 62.83/66.42 tps (89.58% spread), which is the signature of a co-tenant
        # arriving and leaving.  Nothing measured contention: the quiet gate beside this is a
        # FLEET gate (session windows, CI) and never reads CPU load.  So state the number and
        # what it does not rule out, rather than asserting the conclusion.
        echo "  WARNING: ${__AUTOTUNE_VERDICT_REASON:-an unstated term} — this row's tps is" \
             "INDICATIVE, not certified.  Load was ${_row_load} on ${_row_cores} cores;" \
             "CPU contention is NOT excluded by that figure, and nothing here measured it."
    else
        echo "  measured at load ${_row_load} on ${_row_cores} cores"
    fi
    echo ""
    echo "============================================="
    [[ -z "${LLM_AUTOTUNE_RESULT_FILE:-}" ]] && echo "  done"
    exit 0
else
    # ── DEF-024: say WHY, and never call an unqualified failure "unsupported" ────
    _autotune_failure_report
    exit 1
fi

# end of file

# end of file marker
