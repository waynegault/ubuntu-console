# shellcheck shell=bash
# --- Module: 11e-llm-model ---
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 194
#   v194 (2026-12-10): `model bench` asks the CI gate before the clean-room: refuse by
#     default, or CANCEL/WAIT on the operator's word.  Never measure beside a CI job.
#   v193 (2026-12-10): the failure reason says WHICH stage the refusal came from.  An
#     autotuner refusal AFTER the quick scan had measured (10,240/15,360/20,480 probed,
#     28.75 tps) was reported as "refused BEFORE any launch" and its measurements were
#     presented as if none had been taken; scripts/autotune-model.sh now stages that
#     refusal as `guarded` and this arm names it "halted mid-row, after probes that
#     measured".
# Module Version: 192
#   v192 (2026-12-10): the bench QUEUE stops after LLM_BENCH_MAX_CONSECUTIVE_FAILURES
#     (default 2) consecutive autotune failures and returns non-zero, instead of filing the
#     same failure for every remaining row.  Measured 2026-12-10 12:33-12:47: rows 2-18 of
#     an 18-row bench each failed with the identical VRAM-baseline refusal for 15 minutes;
#     a refusal is rc 1, so the existing rc-3 halt never fired.  The row was never
#     measured, so the cause is the box, not the model — Wayne's 2026-09-10 rule.
# Module Version: 191
#   v191 (2026-12-10): the store's FULL PATH sits on the header's own row, above the columns.
#     Every row is recorded relative to it (18 of 18 on this box), so a per-row PATH column
#     repeated the same directory down the whole table.  Printed from $LLAMA_MODEL_DIR, never
#     hardcoded; `model info N` still gives one row's full file.  (v190, same day, added that
#     column; v189 put the path in a separate line — both superseded here.)
#   v190 (2026-12-10): `model list` gains a PATH column carrying each row's FULL file path.
#     The registry records a row's file relative to the store (that path is its identity),
#     and the row's NAME is the GGUF's own general.name, so two copies of the same weights
#     printed identically with nothing to tell them apart.  PATH is $LLAMA_MODEL_DIR joined
#     to the recorded name — read from the store, never hardcoded — and --json/--plain are
#     unchanged.  (v189, same day, put the directory in a header line alone; superseded here
#     before it was pushed.)
#   v189 (2026-12-10): `model list` states the ACTIVE DIRECTORY once, above the table.
#     A row's file is recorded by name only — its identity is the path relative to the
#     store — so the directory the names live in was absent from the list entirely.
#     Printed from $LLAMA_MODEL_DIR, so it follows the store rather than hardcoding
#     /mnt/m/active; `model info N` still prints one model's full file path.
#   v188 (2026-12-10): wire LLM_BENCH_OUTCOMES_REPEAT into the eval stage.
#     __bench_eval_outcomes forwards `--repeat N` to tools/llm_outcome_cases.py
#     and scales both the per-phase and outer row timeouts by N; `model info N`
#     surfaces `flaky_cases` count when repeated generations flip an outcome.
#   v187 (2026-12-10): capability rating becomes a first-class bench output.
#     (1) __bench_eval_enabled flips to ON by default — owner decision
#     2026-12-10; the v179 opt-in's stray-listener risk is covered by a new
#     served-model identity guard in __bench_eval_row: the endpoint's reported
#     id must name this row's .gguf (or be unidentifiable, e.g. an alias) or
#     the row's eval is skipped with a named note.  --no-eval/LLM_BENCH_EVAL=0
#     restores speed-only.
#     (2) `model eval [MODEL...]` and `model bench --eval-only`
#     (LLM_BENCH_EVAL_ONLY=1): rate capability at the row's RECORDED config —
#     the auto-autotune block and the burn are skipped, no speed TSV is written
#     ("EVAL" marks the row), and a clamped card is a note rather than a retry
#     since correctness is clock-independent.
#     (3) `model report` — fleet scorecard via tools/llm_selection_report.py
#     over this box's evals/latest + outcomes; `model info N` shows
#     eval_accuracy/eval_contract/eval_perf independently (no raw tabs);
#     `model list` EVAL column shows multi-axis summary (accuracy + ok/cases +
#     inv/abs flags + contract ratio).  (4) __model_eval_artefact_path locates
#     outcomes, contract, and perf artefacts by exact name first, then by the
#     artefact's recorded model id (case-insensitive basename/stem), so a
#     rescan rename no longer orphans a rating.
#   v186 (2026-12-10): the bench names a CI-in-flight refusal instead of calling it "the
#     clean-room refused".  The clean-room now returns 7 when a runner has a job IN FLIGHT
#     (_tac-bin-lib.sh v49) — the count that printed "0 runner" over a running 105-file suite
#     at 00:57, 2026-12-10.  rc 7 says wait for CI; every other refusal keeps its message.
#   v185 (2026-12-10): __bench_row_attempt's out-params reach the caller again.
#     v157 extracted the row attempt and left the caller with
#     `_clk_note=$(__bench_row_attempt "$i")` — a command substitution, i.e. a
#     SUBSHELL — so the function's own `__BENCH_ROW_RC` was assigned inside the
#     subshell and thrown away.  The caller then read an empty string, and
#     __bench_rc_reason '' falls to its `*)` arm: every row printed "[Model run
#     failed for model #N (rc=)]" and was filed with the note "run failed (rc=)".
#     Measured 2026-12-10 00:57 in bench_20261210_010616.tsv — both rows had
#     measured (43.2 and 35.9 tps) and both read as failures.
#     __bench_clock_note now sets __BENCH_CLK_NOTE instead of echoing, the attempt
#     sets both globals, and the caller invokes it as a plain statement.  An empty
#     rc can no longer render as a blank either: it prints (rc=unknown), so a lost
#     code is visible instead of reading as a code that was never set.
#   v184 (2026-12-09): the eval stage skips its perf phase on a clamped card.
#     The row's VOID verdict only exists after the runner exits, so eval inside
#     __bench_run_single_model could not see it; the still-running clock
#     sampler's .clock-<num>.log is now read before eval, and a median under
#     LLM_BENCH_CLOCK_FLOOR_PCT sets LLM_BENCH_SKIP_PERF for the row — outcomes
#     and contract are clock-independent and still recorded, while a depressed
#     TPS profile can no longer clobber a good evals/latest/ measurement.
#   v183 (2026-12-09): wrap the v180 lane-stop notice past the 120-column bar —
#     the §18.3 ratchet counts non-comment lines, and the one-line __tac_info
#     call had pushed 8.1.8 to 289.  The continuation form matches the calls
#     around it; no behaviour change.
#   v182 (2026-12-09): bench hygiene around the eval hand-off.  __bench_rc_reason
#     sent its operator-facing __tac_info lines to stdout, where the caller's
#     capture filed them into bench_reason — bracketed noise in every notes
#     column; they now go to stderr and display live instead.  And
#     __bench_cleanup unsets the __BENCH_EVAL_* hand-off variables, so a
#     finished bench leaves nothing exported for whatever runs next.
#   v181 (2026-12-09): __bench_row_attempt sends the row runner's stdout to stderr.
#     The per-row capture exists to read the clock verdict alone, but the runner
#     inherits the substitution's fd1, so the whole burn/eval transcript landed in
#     _clk_note — non-empty reads as "clamped", every row burned the wait budget
#     and stamped VOID (measured: bench_20261209_001841.tsv notes held the full
#     transcript).  >&2 keeps the transcript live for the operator and leaves the
#     capture carrying only __bench_clock_note's verdict.
#   v180 (2026-12-09): __model_use_claim_cuda_card disposes of lanes the table does not
#     name.  Measured 11:02-11:37 that day: 12de1ef3 removed llama-cuda-qwen3coder-30b-chat
#     from LLAMA_LANE_SPECS ("start it by hand only after stopping Qwen4"); the operator
#     started it anyway, `model use 2` displaced only what the table named, and Qwen4 died
#     6.5 s into its load with `cudaMalloc failed` on a 5,936 MiB compute buffer (77,064 MiB
#     weights+KV + 1,914 MiB MTP draft against 82.1 GiB MemAvailable).  The table is a
#     DECLARATION; a declaration cannot displace what it deliberately omits.  A census of
#     resident CUDA servers (shared _tac_vram_holder_identities, cgroup unit, Xe/CPU builds
#     excluded) now runs after the table loop and stops any unnamed llama-cuda-* unit, or
#     names and keeps it when it is in LLAMA_LANE_KEEP_UNITS.  Units already displaced or
#     kept by the table pass are remembered (_displaced) so none is stopped twice.
#   v179 (2026-12-09): the capability-eval stage is OPT-IN.  Owner decision, 2026-12-09:
#     a routine `model bench` must be deterministic and must not depend on whatever
#     answers 127.0.0.1:$LLM_PORT.  Measured the same day: with the stage on by default
#     it curled a dead :8081, and the per-request knob is 300 s, so a single row could
#     wait hours — an accidental server on that port would have scored a different model
#     as if it were this one.  `--eval` / LLM_BENCH_EVAL=1 turns it on; the default is
#     off, and `--no-eval` still forces it off.
#   v178 (2026-12-09): the capability eval runs INSIDE the row runner, and the served
#     model's subshell no longer inherits the caller's stdout.  An eval after
#     __bench_run_with_timeout returned found the endpoint already stopped by the
#     runner's exit cleanup (measured 2026-12-09: a reparented orphan the runner
#     TERM'd), so the eval crosses into the runner as exported definitions plus env
#     vars and rebuilds the b_* row arrays from the registry.  Like v177's stdin
#     keeper, the server subshell lives as long as the server, and its inherited fd1
#     held `model bench`'s per-row capture open; both streams now go to /dev/null.
#   v177 (2026-12-09): the stdin keeper's stdout goes to /dev/null.  The keeper lives up
#     to an hour; an orphaned one inherited the caller's fd1, so `model bench`'s row
#     capture sat in anon_pipe_read until the sleep expired (measured 2026-12-09).
#   v176 (2026-12-08): `model list` gains an EVAL column — the held-out correctness
#     accuracy the last bench capability eval recorded for the row
#     (evals/latest/<safe-file>.outcomes.json), '-' when never evaluated; --json
#     carries the same figure as eval_accuracy (null when absent).  The column is
#     measured like the rest: widths come from the rendered rows.
#   v175 (2026-12-08): `model bench` gains the capability-eval stage.  A row that
#     reaches a measured rate now also runs three axes against the production
#     server __model_use launched — tools/llm_benchmark.py (TTFT/prefill/decode
#     percentiles over config/bench/workloads.jsonl), tools/llm_outcome_cases.py
#     --run (the 12 held-out right-answer cases), and tools/llm_task_quality.py
#     on the same legal/agentic probes autotune certifies — because speed alone
#     cannot say what a model is FOR.  Artefacts persist under
#     $LLM_STATE_DIR/evals/<run>/ and evals/latest/, with the outcomes copy in
#     $LLM_STATE_DIR/outcomes/ where tools/llm_selection_report.py already reads;
#     a per-run evals TSV summarises every row.  Each phase has its own timeout
#     and skip knob and never aborts the sweep; LLM_BENCH_EVAL=0 or
#     `model bench --no-eval` restores the speed-only bench.  The registry
#     schema is untouched — ratings live in artefacts, not columns.
#   v174 (2026-12-08): `model list`'s legend puts each row marker on its own line under a
#     blank separator.  One crowded line ("> loaded now    * default    model info N = the
#     full row …") read as a sentence rather than as two legend entries, which is how a
#     reader ended up asking what it meant.
#   v173 (2026-12-08): the table keeps v172's measured widths and folded drift, and
#     restores the two facts v172 folded away: GGUF (the file's own metadata estimate
#     of its maximum context, ALWAYS shown beside the certified CTX so "tuned below
#     the file's ceiling" is visible without decoding a slash pair) and TUNED (yes/no —
#     whether autotune has run at all, which VERDICT's untuned/unrated pair only
#     answered to a reader who had memorised the legend).  Owner ask, same day.
#   v172 (2026-12-08): `model list` measures its own columns.  The rows are rendered
#     first and every width comes from them, so each header sits over its own column and
#     the rule matches the table; the previous fixed spec drew a rule wider than the
#     header and let a long model name push every later field off its column.  The drift
#     folds into VERDICT ("indicative (drift 59.2%)") — a bare DRIFT column made the
#     reader pair a number with a consequence — and the GGUF/TUNED/DRIFT columns go,
#     their facts living in CTX's "tuned/file-max" pair and in the verdict.  The legend
#     is rewritten to explain each column and what a verdict means, with a blank line
#     separating it from the table.
#     Also: the serve path's anti-repetition lookup keyed on a BASENAME while
#     __llm_registry_field matches the row's `file` column exactly, so `model use` had
#     been launching with llama.cpp's defaults while the row advertised 1.1/256 — the
#     same defect autotune-model.sh v191 fixed on the measurement side.  The lookup is
#     now __model_launch_sampler_flags, keyed on `$file` and testable without an argv.
#     `model info` also NAMES the evidence behind a non-certified verdict ("why: the
#     run's two timed samples disagreed by 59.2% (bound 25%)", plus the sample count,
#     spread and load), and says so plainly when the failing term is not one the schema
#     carries — a clamped clock or a clean-room that never settled lived only in the log.
#   v171 (2026-12-08): `model list` names its measurements instead of implying them.
#     TPS is the measured decode figure, CTX the window the autotune run actually
#     certified, GGUF the file's own metadata estimate of its maximum (shown always,
#     beside CTX, so "tuned below the file's ceiling" is visible without decoding
#     WINDOW's slash), and TUNED states plainly whether autotune has run — VERDICT's
#     untuned/unrated pair answered it only to a reader who had memorised the legend.
#   v170 (2026-12-08): `model list` speaks to a reader who has not memorised the header.
#     VERDICT (the stamped certified|indicative|unacceptable) is back and named, DRIFT is
#     one decimal with a legend, WINDOW is humanised (1.0M) and pairs with the file's own
#     ceiling only when the two differ, OFFLOAD prints the 999 sentinel as "all", and
#     QUANT separates the weights from the K/V cache pair.  ARCH, BACK and FA leave the
#     table; a 0 tps reads "-" (never measured, not zero speed).  A dim legend under the
#     table defines every column, because "DRIFT 59.18%" beside "ATUNE yes" and a headline
#     TPS was the one fact an operator could not act on: the row was INDICATIVE.
#   v169 (2026-12-08): __model_use's entry normalisation now inserts at 8 only for
#     PRE-gguf_ctx rows (NF <= 49).  Keyed on NF < ncols, the engram column's arrival
#     would have shifted a live 50-field row's fields right and blanked gguf_ctx
#     before the positional read — post-gguf_ctx rows missing only trailing columns
#     resolve correctly without it.
#   v168 (2026-12-07): the row's engram column (51) now gates the offload.  A
#     certified "off" suppresses detection, the mmap exemption and the flags —
#     reproducing the pre-offload argv the autotune measured — while "" and "on"
#     keep auto-detect.  LLM_ENGRAM_OFFLOAD=0/1 still overrides the row for ops.
#     `model info` surfaces the recorded verdict beside moe_placement.
#   v167 (2026-12-07): engram detection now runs under __BENCH_MODE too, so `model
#     bench` launches the same engram argv the autotune probes emit (phase 2 parity:
#     serve = bench = autotune).  Phase 1's serve-only gate predated the autotune
#     emitting the flags; leaving it would have made bench reproduce an argv no
#     probe ever ran.
#   v166 (2026-12-07): engram offload, phase 1 (serve path only).  A GGUF carrying a
#     per-layer token-embedding table (__llm_engram_detect, 11d v64) now launches with
#     `-ot per_layer_token_embd=CPU` and keeps mmap so --lazy-mode pages the ~20 GB
#     table from the file instead of holding it resident; the exemption precedes the
#     WSL /proc/version and ≥3 GB no-mmap rules (lazy paging is the point on this
#     box) while explicit mmap_mode=off and the moe/low-VRAM guards still win.
#     __BENCH_MODE
#     is untouched — it must keep reproducing the certified argv until the autotune
#     sweeps the flag (phase 2).  LLM_ENGRAM_OFFLOAD=0 disables.
#   v165 (2026-12-07): `model list` down to ~111 chars — B, UB, RATING and STATE
#     leave the table as well (tuning detail and provenance, all still in
#     --json/--plain/model info N), so the row fits a ~115-col terminal.  GGUF
#     ctx and DRIFT stay: the file's own ceiling and the one provenance signal
#     that still fits the budget.
#   v164 (2026-12-07): `model list` down to ~138 chars — THR, PAR, FIT and MMAP
#     leave the table too (launch tuning, all still in --json/--plain/model info
#     N), so the row fits a ~140-col terminal.  v163's GGUF/DEF/VRAM rationale
#     stands.
#   v163 (2026-12-07): `model list` fits one row per model on ~160-col terminals.
#     The table was ~195 chars wide, so every row soft-wrapped on narrower
#     terminals.  GGUF, DEF and VRAM leave the table — GGUF ctx duplicates CTX,
#     and DEF/VRAM are already the >/* row marker — and the remaining columns
#     tighten to a ~158-char spec.  All three fields still print in --json,
#     --plain and `model info N`.
#   v162 (2026-12-07): `model list` columns re-balanced — text columns left-align
#     (MODEL, Q/CACHE, ARCH, BACK, MMAP) and the starved ones widen so values stop
#     truncating: Q/CACHE 9->15 (Q8_K/q8_0/q8_0 fit whole), ARCH 7->10 (deepseek2,
#     qwen3next), BACK 7->12 (llama_server no longer prints as llama_s), B/UB/FIT/TPS
#     gain a digit for four/five-figure values.  The rule length now matches the spec
#     (it was 7 chars short, stopping before DRIFT).
#   v161 (2026-12-04): every positional binding follows gguf_ctx (8), inserted left of
#     ctx.  The scan writes it from the file's own header (<arch>.context_length) on
#     every pass, and `model list`/`model info`/`--plain`/`--json` show it beside CTX so
#     a low window that is the model's own ceiling reads differently from one autotune
#     stopped short of.  ctx and every field after it move one place right.
#   v160 (2026-12-03): the bench launch's stderr-suppression marker moved ABOVE the `{ setsid
#     bash -lc … }` statement.  As a line inside the backslash continuation it joined the
#     `bash -lc` call, so that call received no `$1`/`$2` (a repro printed `A1= A2=`) and the
#     runner script ran as a separate backgrounded command — both ran, so nothing failed
#     visibly, but the login-shell prelude was inert.  Same class as the clocks read in
#     scripts/autotune-model.sh v172.
#   v159 (2026-12-03): deleted the stray second module-version header, numbered 157.  It sat
#     directly above the v157 CHANGELOG entry and made the file carry two version lines,
#     so the module-version case refused it (the duplicate measured in CI run
#     47116343549 at 13:36:51Z); the v157 entry below it is unchanged.
#   v158 (2026-12-03): __model_bench honours the clean-room's REFUSAL (rc=5, the GPU belongs
#     to another tenant's run) and stops before the baseline instead of measuring beside it.
#     The enter records no stop on a refusal, so the restore is already a no-op; what was
#     missing is the caller reading the answer.  Same rule as bin/autotune-rows.sh v33,
#     bin/bench-rows.sh v15 and bin/bench-spec-ab.sh v5.
#   v157 (2026-12-02): a clamped row WAITS for the host instead of aborting. The guest cannot set
#     this card clock (--lock and --reset both refused), and the clamp lifted by itself within
#     minutes, so the attempt repeats every LLM_BENCH_CLAMP_RETRY_SECONDS (300) until the loaded
#     clock recovers or LLM_BENCH_CLAMP_WAIT_SECONDS (900) runs out; 0 restores abort-now.
#   v156 (2026-12-02): the bench tries RESET before a forced lock, and says what a refusal means.
#     Measured: this driver refuses --lock-gpu-clocks at 1000 and at 2803 and refuses
#     --reset-gpu-clocks too, while the card sat at 2236 MHz by its own DVFS — so the guest has no
#     clock control, and a clamped row is the host's power state, not something the bench can fix.
#   v155 (2026-12-02): the clamp lift calls bin/gpu-clock-lock.sh, the one root operation a
#     NOPASSWD entry can name — `sudo nvidia-smi` answers "command not found" because sudo strips
#     ~/.npm-global/bin (measured 2026-12-02). The helper bounds its own argument to the device range.
#   v154 (2026-12-02): bench refuses to record a card it cannot trust. Wayne: "there is
#     absolutely no point running bench when the pc is clamped. either dont run bench whilst
#     clamped or unclamp when running bench. i'd prefer the latter." (1) A sampler runs beside each
#     row and the LOADED-clock level (util>=50% samples, median) decides: idle reads 2431 of
#     3003 MHz even while the clamp holds 663-871 under load, so an idle probe cannot see it.
#     (2) Below LLM_BENCH_CLOCK_FLOOR_PCT (default 60, the autotune's own floor) the row is
#     written VOID with the level, `sudo -n nvidia-smi -lgc` is attempted to lift the clamp, and
#     the run stops after that row instead of spending an hour on more VOID rows. Measured
#     2026-12-02: LFM3 13.8 tps and Calme 6.6 tps against certificates of 96.26 and 27.23.
#   v153 (2026-12-02): the bench tells you WHY a row failed, and the MoE refusal's arithmetic
#     reads true. Measured on bench_20261202_112019: rows 5 and 7 recorded "FAIL" with an empty
#     notes column, and row 5's message said "MoE weights (75047 MiB) exceed 75057 MiB" — it had
#     compared 75047 + 1024 margin against the budget and printed neither the margin nor the sum.
#     (1) the refusal names the margin it counted; (2) every non-zero exit (timeout, unhealthy,
#     burn, run) and the "exited 0 with no rate" case are written into that row's notes, so the
#     table and the TSV carry the reason; (3) a row's log is copied only when that row wrote to
#     it — a pre-flight refusal used to file the previous model's transcript under the new name.
#   v152 (2026-12-02): two scan/launch rules for the Verre-26B-A3B card
#     (moeru-ai/Verre-26B-A3B-Preview-1129-GGUF). (1) `__model_is_draft_head` gains the
#     `dspark-*` basename arm: the card ships `dspark-Verre-…-Q8_0.gguf` for
#     `--spec-type draft-dspark`, its arch IS the target's (`inkling2_loop`), and its
#     name carries neither `mtp-` nor `dflash` — so it registered as a second chat row
#     for the same weights. (2) The auto-attached projector now prefers a MODEL-NAMED
#     `mmproj-<model>-<quant>.gguf` over the generic `mmproj-BF16.gguf` / `mmproj-F16.gguf`,
#     which named no model and were tried first for every row in the shared store; a
#     candidate the compatibility check cannot parse reads as compatible, so a generic
#     projector could be attached to a model it was never built for and only an image
#     request would fail. (3) `inkling2` / `inkling2_loop` join the vision-like arch list,
#     so a row of that family with no projector beside it warns instead of answering text
#     and failing every image silently.
#   v151 (2026-11-28): history markers normalised — the four older entries that
#     carried a second `# Module Version:` line now use the `#   vN` form, so the
#     canonical marker count is ONE again (inspection 13.4.3).
#   v150 (2026-11-25): `model info` binds and prints moe_placement (col 49) when a row
#     states one, and the fit preflight WARNS when a row records host experts on a
#     shared-memory host whose policy forbids them — the row is not launched from that
#     value, and a tps measured with offload does not describe a GPU-only launch.
#   v149 (2026-11-23): honour GPU-only rule on shared-memory hosts in __model_use_fit_verdict
#   (never emit cpu-moe on shared=1) and broaden MoE arch detection beyond *moe*.
#   v148 (2026-11-23): `__model_is_draft_head` reads the ARCH as its second signal, and the
#   scan calls it after the metadata read.  The basename arms (`mtp-*`, `*dflash*`) could not
#   see NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-NVFP4-LiLiCorr.gguf — a `dflash` draft whose
#   name says nothing — so it registered as row 7 and `--all-but-done` would have autotuned
#   it as a chat model that can never serve.  The arch list is LLM_DRAFT_ARCHS (01-constants).
#   v147 (2026-11-20, rebased from AUTOTUNE-CARD-ATTR-003): the CARD DISCIPLINE note in
#   __model_use_claim_cuda_card stopped calling the spared embedding lane an Xe lane.  It named
#   llama-xe-embeddinggemma-embed (:18080) as a lane that "keeps serving throughout", but :18080
#   on this box is llama-cuda-qwen3embedding-embed, on the CUDA card — so the block justified
#   sparing a tenant on the very card the incoming model needs by a belief about a different
#   card.  The SPARING is unchanged and still correct: the lane is kept for memory search, and
#   its ~1.5 GB is what --fit already sizes around.  Comment only — no scheduling change.  The
#   fact is now mechanical rather than a comment: every lane unit declares Environment=LLAMA_GPU
#   and bin/llama-card-assert checks it against the binary the launcher is about to exec.
#   (Landed as v147 because v111 was already taken on main by the model-shell PID-file note.)
#   v146 (2026-11-19): __bench_heavy_lock_acquire opens the lock through its caller's
#   scope.  Bash's `exec {var}>file` ASSIGNS `var` in the function that runs it, so
#   `exec {_bench_heavy_fd}>` bound the name in the HELPER's own dynamic scope and left
#   __model_bench's `_bench_heavy_fd` at the "" it was initialised to.  The release gate
#   (`_bench_acquired_heavy == 1`) still fired, but its two steps then ran on an empty
#   name — `flock -u ""` and `exec {}>&-` — and both are swallowed by `2>/dev/null ||
#   true`, so the descriptor stayed open and the box-wide heavy-job lock was shipped to
#   the caller's parent.  The helper now takes the fd name and declares it with
#   `local -n`, so `exec` assigns the caller's variable; the nameref is deliberately not
#   called _bench_heavy_fd, because bash warns "circular name reference" when a nameref
#   shares its target's name.  Found by reading while chasing the wedge below; the leak
#   itself was not observed in the wild, and the case added to
#   tests/unit/85-model-use-sweep-ownership.bats fails on the pre-fix code.
#   Separately, that suite never sandboxed HEAVY_JOB_LOCK, so its __model_bench cases
#   contended for the REAL box lock with no bound (LLM_BENCH_HEAVY_LOCK_WAIT_SECONDS is
#   unset by default).  Measured 2026-11-19: the VS Code BATS runner sat 25+ minutes in
#   `flock -x` on /tmp/heavy-job.lock while an unrelated pytest session held it.  The
#   suite now points HEAVY_JOB_LOCK at its own sandbox, as 02-model-lifecycle,
#   e2e-bench-autotune, 08-autotune-workload and 38-heavy-job already do.
#   v145 (2026-11-19): (1) __model_autotune_clean_room only exports TAC_CONTENDED=1 when
#   --allow-contended or an upstream TAC_CONTENDED=1 bypass is set, so quiet `model autotune`
#   runs certify instead of forcing meas_state=indicative; (2) __model_bench acquires the
#   re-entrant global heavy-job lock (HEAVY_JOB_LOCK / HEAVY_JOB_HELD) before its bench mutex;
#   (3) __model_bench writes the benchmark TSV atomically via a temp file and checks write/mv
#   status before reporting "Saved".
#   v144 (2026-11-18): in __model_bench, size _bench_free_vram_mb on unified-memory hosts
#   (TAC_HOST_PROFILE_SHARED_MEMORY=1) against max(free_vram, MemAvailable - LLAMA_FIT_KEEP_RESERVE_MB)
#   so a small Windows dedicated GPU carve (e.g. 8 GiB with ~7 GiB held) does not trigger the
#   <1200 MiB low-VRAM fallback (LLAMA_GPU_LAYERS=0) when 70+ GiB of unified memory is free.
#   v143 (2026-11-18): the first real Xe build found two defects, both fixed here.  The
#   configure passed -B without -S, so cmake took the CALLER's cwd as the source (it
#   configured ubuntu-console and died on a missing CMakeLists.txt); and a tree moved
#   aside was not put back when the build failed, which left build-opencl/ empty and took
#   all three Xe lanes down.  -S "$root" is passed now, and one failure tail restores the
#   aside tree unless the new one produced a binary.
#   v142 (2026-11-18): llm-build owns the OpenCL (Xe) tree.  __llm_build_opencl runs AFTER
#   the CUDA build, switched by the host profile (LLAMA_OPENCL_ENABLE/_DIR/_ADRENO/_TARGET),
#   so a CUDA-only box grows no OpenCL step and the XPS's Xe lanes stop running a tarball
#   build that no forward ever refreshed.  It refuses to reuse a cache configured from
#   another source (the tarball trap) and configures at the tree's FINAL name, because the
#   RPATH pins the configure path.
#   v141 (2026-11-18): with no host profile, `model use` displaces NO lane and says so.  It
#   fell back to a hardcoded pair of the x86 box's units, which do not exist on the ASUS, so
#   it displaced nothing while printing "[CUDA lanes displaced]" — the operator believed the
#   card had been cleared.
#   v140 (2026-11-16): a scan that finds two identical copies of the same model offers to
#   drop the older one.  The registry keys a row on the file PATH, so a model downloaded
#   twice into the store (`X.gguf` and `X (1).gguf`) became two rows sharing one display
#   name, two independent autotune records and two full copies on disk — measured
#   2026-11-16: 30.3 GB across two byte-identical pairs, and in BOTH pairs the older `(1)`
#   copy held the certified tuning while the newer one read `indicative`.  Identity is
#   size + a head/tail witness, because a full hash of a 30 GB model is minutes of I/O on
#   every scan; the newest mtime is kept and the older copy is offered for deletion under
#   the same default/active guards `model delete` applies, plus a serving-lane check.  With
#   no terminal to ask on it reports the pair and deletes nothing.
#   v139 (2026-11-16): a mid-row tps collapse is rendered as its own stage.  The autotuner
#   now exits 3 before saving a collapsed row (v144 there), and its result file says
#   `stage=collapse`; without this arm the bench printed the generic "unclassified failure"
#   and the operator could not tell a degraded adapter from a model that would not load.
#   v138 (2026-11-14): the card gate calls gpu-busy.sh through TACTICAL_REPO_ROOT again.  v137
#   shipped a second seam, `LLAMA_BUILD_GPU_BUSY_BIN`, for the same problem the test double
#   already solves: tests/unit/44 mirrors the root and drops its own `bin/gpu-busy.sh`, and no
#   case anywhere sets the variable, so it was a mechanism with no caller.  One seam, the one
#   the suite uses.
#   v137 (2026-11-14): a rebuilt lane's own servers are sanctioned, and the quiet gate sees the
#   card.  Two causes from the 14:xx rebuild, one per surface.  In `bin/gpu-busy.sh` a sanctioned
#   tree's `.prev-<commit>` incarnation now counts as ours, because the lanes keep running from
#   the moved path; here, the gate asked only about the lock and CI workers, so a pytest GPU
#   suite holding 5768 of 8192 MiB read "free".  `gpu-busy.sh --json` is the third input;
#   `foreign-app`, `declared:` and `lock:` refuse, our own `util`/`serving` do not, and the
#   override is `LLAMA_BUILD_ALLOW_CARD` because `LLAMA_BUILD_ALLOW_CI` answers another question.
#   v136 (2026-11-14): the watchdog-active probe in __model_info addresses the timer through
#   LLM_BENCH_WATCHDOG_TIMER instead of the literal llama-watchdog.timer.  A literal is a
#   second, un-overridable call site: measured by tests/integration/e2e-bench-autotune.bats
#   F3, whose stubbed run still queried the REAL unit.
#   v135 (2026-11-14): the quiet gate gains a THIRD input - the card itself.  The lock and the
#   Runner.Worker count cannot see a GPU consumer that takes no lock and starts no runner job; an
#   investigator pytest suite (tests/gpu, -n 8) held 5768 of 8192 MiB while `heavy-job --status`
#   read free and no worker existed, so a rebuild would have started into it.  `bin/gpu-busy.sh
#   --json` is asked additively; only a reason naming ANOTHER tenant (`foreign-app`, `declared:`,
#   `lock:`) refuses, because a serving lane reads `util`/`serving` and that is a normal time to
#   rebuild.  It has its own override, `LLAMA_BUILD_ALLOW_CARD` - `LLAMA_BUILD_ALLOW_CI` does not
#   waive it, since building through a CI job and alongside a GPU tenant are different decisions.
#   v134 (2026-11-12): pass --now to wsl-restart.sh so confirmation dialogue appears immediately;
#     auto-trigger restart mid-bench on rc=3 without interactive prompt.
#   v133 (2026-11-12): prompt for clean wsl-restart.sh restart on adapter degradation in interactive terminal.
#   v132 (2026-11-12): __model_bench runs _tac_adapter_health_check as upfront first check,
#     and halts benchmark queue immediately (break) on autotune rc=3 adapter degradation.
#   v131 (2026-11-12): suppress pre-banner suspend acquire and clean-room stdout chatter
#     so the MODEL BENCHMARK box is the clean first output; bound Models selector row.
#   v130 (2026-11-12): suppress misleading "CUDA keeping <unit>" notice during __BENCH_MODE=1
#     when declared tenants are already stopped by clean-room.
#   v129 (2026-11-12): __model_bench emits clean-room/suspend setup logs before opening
#     the MODEL BENCHMARK summary box and adds Clean-Room + Models rows inside the box.
#   v128 (2026-11-12): __model_bench enters shared clean-room (_tac_cleanroom_enter /
#     _tac_cleanroom_restore) when it owns the card (_bench_acquired_suspend=1) so
#     declared tenants, watchdogs, CI runners, unsupervised CUDA servers, and the
#     primary lane do not contend `model bench` or its inner autotune pass.
#   v127 (2026-11-12): __model_autotune_clean_room defaults TAC_CONTENDED=1 so contended
#     autotune runs persist stamped meas_state=indicative; __model_info notes retuning
#     advised on non-certified rows.
#   v126 (2026-11-12): __model_mmproj_compatible verifies GGUF projection_dim and
#     general.basename/name before attaching a sibling mmproj*.gguf in a shared
#     flat store (such as ~/models/active), preventing mismatched projectors from
#     breaking non-matching models during `model use` and `model bench` restore.
#   v125 (2026-11-12): (1) __model_bench acquires /dev/shm/llama-watchdog-cuda.suspend
#     under its live PID (unless an ancestor such as bin/bench-rows.sh already holds it)
#     and releases it before restoring the prior model; __model_use_claim_cuda_card honors
#     that ancestor hold under __BENCH_MODE=1 instead of refusing or stamping dead child
#     subshell PIDs; (2) __model_bench derives bench_model_timeout from __llm_health_timeout
#     plus __llm_burn_request_timeout when LLM_BENCH_MODEL_TIMEOUT is unset; (3) suppress
#     interactive job-start [1] pid noise in __bench_run_with_timeout while keeping stderr.
#   v124 (2026-11-11): the v123 refusal's `case` gains its `*)` arm and its message is
#     built in parts, so §18.3's 4.2.4 (case without a default) and 8.1.8 (a non-comment
#     line over 120 columns) do not rise.  Behaviour is unchanged.
#   v123 (2026-11-11): `model use` REFUSES a quantised V cache with flash attention off,
#     before the card is taken.  Measured on this build (CUDA and CPU): llama.cpp exits at
#     context creation with "quantized V cache requires flash_attn to be enabled" — it does
#     not fall back.  The builder's warning arrived after __model_use_claim_cuda_card had
#     stopped the resident lane, so a load that cannot succeed displaced a serving model
#     first.  The check now lives in __model_use_fit_preflight and names the remedy (f16 for
#     V, or enable flash attention); the q4_1/q5_0/q5_1 no-FA-kernel warning stays in the
#     builder, where a warning is still the right shape.
#   v122 (2026-11-11): `model autotune N` / `model autotune all` route through
#     bin/autotune-rows.sh (__model_autotune_clean_room), so the clean room — lane,
#     tenant, runner and unsupervised-server stop, then restore — runs first instead of
#     the engine refusing a busy card.  --workload / --allow-contended travel as env.
#   v121 (2026-11-11): one canonical version line; the historical entries below
#     are changelog only, so the loader sums this file once (inspection 13.4.3).
#   v120 (2026-11-11): the keeper .pid reaper checks liveness AND the cmdline before
#       signalling (inspection 2.6.3): a pid reused after the keeper exited is no longer
#       TERMed.  A pid that fails either check is left to the cwd-scoped fallback.
#   v119 (2026-11-10): (1) `model scan` skips speculative draft heads (`__model_is_draft_head`:
#     `mtp-*.gguf` / `*dflash*.gguf`) just as v116 skips `mmproj*.gguf`, so auxiliary draft
#     heads do not register as standalone chat rows.  (2) `__model_use_build_command` passes
#     `--fit off` in serve mode on a shared-memory host when the row is already certified
#     (`autotuned=yes`) and full-offloaded (`moe_offload_flag` empty), matching the certified
#     `autotune-model.sh` argv and avoiding `llama_params_fit`'s double-load penalty (~121 s ->
#     ~8 s on `#5 Qwen3.8-27B` + `draft-mtp`) and WDDM carve window shrinkage.
#   v118 (2026-11-10): multi-file GGUF support across `model download`, `model delete`, and
#     `model archive`.  (1) `__model_row_files` resolves all on-disk shards of a split row
#     (`-00001-of-NNNNN.gguf` -> shards `1..N`), so `model delete` and `model archive` remove
#     or move the entire shard set instead of leaving shards `2..N` orphaned in the store.
#     (2) `__model_download` accepts repo-relative subdirectory paths (e.g. `BF16/Model.gguf`)
#     and globs while still rejecting `..` traversal, auto-expands a single shard spec
#     (`-00001-of-NNNNN.gguf`) to its full `-*-of-NNNNN.gguf` set, and routes subfolder/shard
#     downloads through `llm-pull` so they land flat in `$LLAMA_MODEL_DIR` before `__model_scan`.
#   v117 (2026-11-10): (1) `llm-build` promotes compute 12.1 (Blackwell GB10 / RTX Spark N1X)
#     to `121a-real` (or honors a matching `LLAMA_CUDA_ARCH` suffix) and reads
#     `LLAMA_CUDA_FA_QUANTS` (set to `all` on `asus-n1n-rtx-spark`, the upstream replacement
#     for the deprecated `GGML_CUDA_FA_ALL_QUANTS=ON`).  (2) `__model_use_build_command` keeps
#     `mmap` enabled (`use_no_mmap=0`) under `auto` mode on shared-memory hosts with a native
#     non-mount model store for single-file GPU-offloaded GGUFs, avoiding the double-read
#     anonymous-RAM penalty of `--load-mode none` + `--fit on`.
#   v116 (2026-11-10): `model scan` skips a multimodal projector.  The walk takes every
#     *.gguf over the 300 MB floor, and a projector is one of those, so mmproj-BF16.gguf
#     (931 MB, arch `clip`) registered as a SECOND row named "Qwen3.8-27B" beside the
#     50.9 GiB model of the same name — a row that can never load, since llama.cpp is
#     handed it as --mmproj, not as -m.  `__model_is_projector` matches the basename,
#     case-insensitively, because the launcher's own candidate list is mmproj*.gguf.
#   v115 (2026-11-10): the @extractable note above model() said "~500 lines"; measured,
#     the function is 242, so the note named a function twice its real size and made the
#     split look far more urgent than it is. The number is now measured and dated.
#   v114 (2026-11-10): `model autotune <row>` names a RETIRED row's reason before it runs it.
#     bin/autotune-rows.sh has warned since v21 of that file, but this path calls
#     autotune-model.sh directly and so said nothing: measured 09:16 today, `model autotune 5`
#     stopped the chat lane and staged Qwen3.8-Flash-Next-Coder-cut240 — retired as
#     "qwen4exp.expert_count is an array, the loader reads u32 — re-convert" — without a word.
#     The row is still honoured (the documented explicit override); it is just no longer silent.
#   v113 (2026-11-10): `model default` reports FAILURE when the default-model write
#     fails.  It printed [SET TO: …] unconditionally after an unchecked redirect, so
#     a read-only or missing directory produced a success line for no write.
#   v112 (2026-11-10): the bench lock is a flock on a NEVER-UNLINKED ${lock}.mutex,
#     with the old lock path kept as the PID marker every probe reads.  Removing
#     the flocked file on release let a waiter hold the old inode while a third
#     process locked a fresh file, so two benches could run.
#   v111 (2026-11-10): the model-shell PID file uses LLM_MODELSHELL_PID_DIR (one
#     constant) instead of the hardcoded /tmp literal, so a test can sandbox it and
#     the writer and 11d's reaper cannot disagree about the path.
#   v110 (2026-11-09): `model info` binds and shows gpu_carve (col 48).  The carve is what makes
#   a recorded tps comparable: the same model certified at 24 GiB and at 32 GiB are two different
#   numbers, and the row is the only place that says which pool a figure came from.  Columns 46-47
#   are bound for position only, so 48 lands on the carve.  A rescan keeps the column: the scan's
#   previous-row read stops at col 39, and bash's `read` puts the remainder in the last variable,
#   which the scan re-emits verbatim (verified 2026-11-09 against a 48-column fixture row).
#   v109 (2026-11-09): a taken rollback name no longer blocks the build.  The move must not `mv`
#   onto an existing directory (it nests and exits 0), so an existing `${build_dir}.prev-<commit>`
#   was a hard refusal - and one interrupted build leaves its tree undated, so every retry then
#   tried the SAME taken name and refused (measured 2026-11-09: a compile killed at 15:09 stopped
#   the rebuild until the name was cleared by hand).  The next free `-2`, `-3` suffix is used
#   instead: nothing overwritten, nothing nested, nothing deleted.
#   v108 (2026-11-09): `llm-build`'s fresh-tree rule dates the TREE, not only the pull.  v107 moved
#   the tree when `HEAD..@{u}` reached LLAMA_BUILD_FRESH_AT - which answers "how far is the source
#   from upstream", and reads 0 when the checkout has already advanced and only the build stood
#   still.  Measured 2026-11-09 on this box: binary 3ed7284f2 under HEAD a4d4f2fd4, jump 0, no move,
#   and the rebuild reused objects built 61 commits earlier.  The binary reports the commit it was
#   built from, so the tree is now dated directly: a lag of at least LLAMA_BUILD_FRESH_AT moves it,
#   and a tree that cannot name its commit (no binary, or an unreadable banner) counts as stale.
#   `--no-pull` no longer disables the rule - it only drops the pull's contribution.
#   v107 (2026-11-09): `llm-build` refuses a symlinked build tree and starts a FRESH tree for a
#   large jump.  Measured 2026-11-05: build-cuda/ was a symlink into the previous checkout, so
#   `cmake -B` followed the link and reconciled a cache whose objects were 147 commits old - a
#   rebuild that reported Done and produced nothing current.  The tree is now refused when it is
#   a link, before the plan is printed.  The jump rule is the audit's: a few commits are a
#   reconfigure in place, a large forward needs the objects thrown away, so the tree is MOVED
#   aside (never deleted - a lane may hold the binary it contains) when HEAD..@{u} is at least
#   `LLAMA_BUILD_FRESH_AT` (default 20) commits, or when `--fresh` asks for it.  The move is
#   never a plain `mv` onto a name that exists: `mv` onto an existing DIRECTORY nests it and
#   exits 0, so an existing `${build_dir}.prev-<commit>` is a refusal.
#   v106 (2026-11-09): two opt-in lifecycle facts a lane could not state before.
#     (a) IDLE RELEASE.  `model use N --idle-timeout S` starts bin/llm-idle-release.sh,
#     which watches llama-server's own Prometheus counters and runs `tac-exec halt` when
#     the lane has served nothing for S seconds.  Activity is the counters, NOT the
#     log's mtime: /health probes and scrapes do not log, so mtime is neither activity
#     nor its absence (measured 2026-11-09).  Off unless asked for, because this lane is
#     also the Qwen Code backend and unloading it would kill a live session.  `model
#     stop` kills the monitor with the lane; a stale monitor is ended before a new one.
#     (b) MULTIMODAL PROJECTOR.  A `mmproj*.gguf` beside the model (or LLAMA_MMPROJ) is
#     passed as --mmproj.  Without it a vision row launches and answers text while every
#     image request fails - silently, because the server is healthy.  A row whose arch
#     or file name reads as vision with no projector present now says so before launch.
#     Bench mode passes neither: the autotune certifies an argv without them.
#     Also: TAC_CTX_SIZE and TAC_IDLE_TIMEOUT are consumed once.  Exported for a single
#     `serve`/`model use`, they used to survive in the shell and silently apply to the
#     NEXT launch in it.
#   v105 (2026-11-09): `model use` HANDS the row's spec columns to the launch.  The
#   registry has carried spec_type/spec_draft_model/spec_draft_n_max/spec_draft_ngl/
#   spec_draft_device (columns 27-31) since SPEC-DEC-004, and __spec_launch_flags reads
#   them from dynamic scope — but __model_use never declared or assigned them, so every
#   row's spec settings were parsed (as `_row_spec_*`, deliberately unread) and dropped.
#   Measured: row 11 carries spec_type=ngram with spec_n_max=16 and its lane's argv has
#   no spec flag.  Same failure shape as the flag builder's missing --spec-type: the
#   value is read, then silently not used.
#   v103 (2026-11-08): the sweep-ownership refusal dd714d23 added was 178 chars, so it is wrapped
#     with a backslash-newline INSIDE the quoted string — bash removes it, so the emitted text is
#     byte-identical and §18.3 8.1.8 (289 -> 288) is satisfied without changing the message.
#   v102 (2026-11-08): `model use` refuses when a live sweep/bench holds the card, and it asks
#   BEFORE stopping the CUDA lanes.  __model_use_claim_cuda_card ran its lane-stop loop
#   (step 2) first and only looked at the suspend marker in step 3, where a failed acquire
#   printed a Warning and still returned 0 — so a `model use` arriving mid-sweep killed the
#   lane the sweep was serving and then reported success.  Measured 2026-11-07 12:18:47
#   (llama-cuda-qwen3coder-30b-chat stopped, status=9/KILL, 14.1G peak).  New step 1b uses
#   _tac_suspend_held, so a dead owner still reads NOT HELD and cannot wedge the command.
#   v101 (2026-11-07): concurrent requests.  `--parallel N` is the slot count, and with
#   N > 1 the builder now also passes `--kv-unified`: without it llama.cpp gives each slot
#   ctx/N, so four "workers" would quarter the advertised window.  LLAMA_PARALLEL_SLOTS
#   overrides the row's certified count for a serving lane (the row stays the record).
#   Continuous batching is already on by default, so slots are what was missing.
#   v100 (2026-11-07): the shared-memory budget now counts the VRAM the switch frees and
#   keeps a 12 GiB reserve.  Both parts are measured at the 32 GiB carve: with 80,269 MiB
#   of guest RAM and 66,875 MiB available, judging `avail` alone refused a model the switch
#   could host (the chat lanes' ~31 GiB returns), while a 2 GiB reserve let a 72 GiB
#   allocation through and the WHOLE distro went down mid-load (the previous boot's journal
#   ends with WSL relay errors, no guest OOM line).  The sum is clamped to MemTotal, and
#   LLAMA_FIT_KEEP_RESERVE_MB overrides the reserve.  The 120B row now refuses at this split.
#   v99 (2026-11-07): two corrections read from the same failed launch.  (a) On a
#   SHARED-MEMORY host the GPU budget is host MemAvailable, not the pool total: with the
#   carve at 98,304 MiB a cudaMalloc of 72,114 MiB failed while nvidia-smi reported 92,393
#   MiB free, because the guest held 30,512 MiB with ~13 GiB available — the allocation is
#   backed by the same physical pool.  The verdict now refuses that row instead of launching
#   it.  (b) The health wait is told the server pid, so an exited process is reported as
#   "exited while loading" in a second rather than as "FAILED OR TIMEOUT" after four
#   minutes of dots.
#   v98 (2026-11-06): placement is decided BEFORE the card is taken.  __model_use_fit_verdict
#   is a pure arithmetic on (model_mb, layers, ngl, arch, card total, host MemAvailable):
#   fits -> ok; a MoE too big for the card but resident in host RAM -> --cpu-moe (experts
#   to the CPU, attention + KV on the GPU); too big for BOTH -> a refusal carrying the two
#   figures.  Measured: `model use 2` (73.3 GB MoE, 24 GiB card) ran 3 minutes, died with
#   CUDA OOM after stopping the resident lane, and said "FAILED OR TIMEOUT" — and
#   __calc_gpu_layers' MoE branch had returned all layers on a premise llama.cpp does not
#   honour.  The pre-flight runs before __model_use_claim_cuda_card, so a refused model no
#   longer evicts a serving lane.
#   v97 (2026-11-06): v96's changelog now records the body that shipped with it — the notice
#   rides __tac_info like this file's other warnings (18.3 10.7), and the remedy names
#   GGML_CUDA_FA_QUANTS, the toggle this repo pins, not the deprecated ALL_QUANTS, which warns
#   on every configure.  No executable line changes.
#   v96 (2026-11-06): the KV dtype is resolved once and warned about before launch.  Two pairs
#   fail silently rather than loudly: a quantised V cache with --flash-attn off cannot load
#   (llama.cpp refuses it), and q4_1/q5_0/q5_1 have no CUDA flash-attention kernel by default,
#   so attention falls back to the CPU.  Both now print the reason and the remedy before the
#   lane starts instead of surfacing as a dead lane or a mysteriously slow one.  The message
#   rides __tac_info like this file's other notices (18.3 10.7), and the remedy names
#   GGML_CUDA_FA_QUANTS — the toggle the repo pins — not the deprecated ALL_QUANTS, which
#   warns on every configure.
#   v95 (2026-11-05): a split family is REUNITED before it is paired.  v93/v94 made a nested
#   model usable, but pairing still looks in the file's own directory (llama.cpp resolves
#   -00002 beside the -m path), so a download that left one shard nested — part 1 at the store
#   root, part 2 in <quant>/ — made BOTH halves read as "missing its sibling" and neither
#   model registered, although the bytes were complete.  Measured on two GSQ-RCO sets; after
#   the move, `model scan` read 14 models -> 15 with the paired sizes.  `mv -n`, and a
#   destination that already exists wins, so a duplicate can never be overwritten.
#   v94 (2026-11-05): the row's size is read with `stat -L`.  v93's walk follows a snapshot
#   symlink, but `stat` does NOT follow by default, so a nested 2 GB model measured as its
#   ~50-byte link and was then dropped by the 300 MB floor — the walk found it and silently
#   discarded it, which is the exact failure this change-set exists to end.  Measured with a
#   probe store: before, "No models found"; after, `qwen2.5-3b-instruct | deep/…/nested.gguf |
#   2.0G | arch qwen2`.  Shard sizes use -L for the same reason.
#   v93 (2026-11-05): the registry's file column is a path RELATIVE to the store, and the scan
#   WALKS it instead of globbing the top level — Wayne: "i want to be able to use all llms in
#   active or below. cant we point to the appropriate file nomatter where it is nested in
#   active?"  A flat name is a relative path with no directory component, so the
#   "$LLAMA_MODEL_DIR/$file" join every consumer already uses needs no change, and `find -L`
#   follows an HF snapshot symlink to its blob.  Shard siblings are looked for in the file's OWN
#   directory (both helpers take the relative path), and a nested entry whose basename exists at
#   the top level is skipped as the same model seen twice — so flatten-then-rescan is idempotent
#   (measured: byte-identical registry).  v91/v92's nested-GGUF report is removed: recursion makes
#   the omission it warned about impossible.
#   v92 (2026-11-05): the nested-GGUF report counts only entries with NO flat counterpart.  Once
#   an entry is flattened (hardlinked by name into the store root) its model scans, so reporting it
#   again is a warning that can never clear.  Measured the same evening: after flattening all seven,
#   a rescan still warned about them until this narrowed the count.
#   v91 (2026-11-05): `model scan` NAMES the GGUFs it cannot see.  Its glob is deliberately flat,
#   so a bare `hf download`'s nested `models--*/snapshots/**` entries were skipped in silence —
#   measured 2026-11-05, seven such trees holding 210.8 GiB (two of them complete models) while
#   the scan said "No models found".  The count and one example now print before the flat walk,
#   with the remedy (`llm-pull`, or the `hf` wrapper, which lands files flat).
#   v90 (2026-11-05): an INERT keep entry is named BEFORE anything is stopped.  Measured 17:20:
#   a shell still exported the pre-rename embedding unit, the lane table had moved on, no keep
#   entry matched, and `model use 1` stopped the lane — the operator only learned it after the
#   load, from the confirmation line.  host-profile v11 clears the variable (the root cause);
#   this makes a surviving disagreement (hand-set value, a profile mid-edit) loud and early.
#   v89 (2026-11-05): `model use` now REPORTS the always-on lane's measured state after the new
#   model is up — unit active, and llama-server's /health on its declared port — instead of leaving
#   "unaffected" to inference (Wayne's requirement).  A lane that is stopped, or active but not
#   answering, is named as such: then memory search is down and this model is not the cause.  Silent
#   under __BENCH_MODE, whose output is parsed.
#   v88 (2026-11-05): `model use` no longer displaces a lane named in LLAMA_LANE_KEEP_UNITS.  The
#   claim stopped every `llama-cuda-*` unit in the profile's lane table, the always-on embedding
#   lane included — measured on the arm64 box, `model use 1` stopped it and memory search stayed
#   down for the life of the server, because the suspend marker keeps the watchdog from starting
#   it again.  The kept lane is named in the output, and 12-gpu-exclusivity pins the behaviour
#   against the pre-fix function.
#   v87 (2026-11-05): the case in `__model_is_embedding` carries an explanatory comment, because
#   §18.3 item 4.2.4 counts a `case` with neither a `*)` arm nor one (20 -> 21 when the case was
#   added).  No `*)` arm belongs there: every other arch must fall through to the pooling read.
#   v86 (2026-11-05): `model scan` no longer gives an embedding export a registry row.  Wayne's
#   ruling, after the EmbeddingGemma row was removed by hand the same day: "we really shouldnt
#   have any embedding models in this registry".  The test is the arch OR the GGUF's pooling
#   metadata, because Qwen3-Embedding's arch is plain `qwen3` — the same string a chat model
#   carries — so arch alone would let exactly the model that prompted the ruling back in.
#   v85 (2026-11-05): the quiet gate sees CI.  `bin/heavy-job` cannot: the workflow calls bats
#   directly, so a 77-file suite ran while the gate reported "free" and a rebuild was cleared
#   into it.  `llm-build` now counts `Runner.Worker` processes and treats any as NOT quiet,
#   naming the count and the override (`LLAMA_BUILD_ALLOW_CI=1`) rather than refusing silently
#   - the requirement it implements is "quieted and stays quiet, or it does not build".
#   v84 (2026-11-05): `llm-build` refuses to build into a BUSY box, and holds the box's own
#   heavy-job lock while cmake runs, so nothing else starts behind it.  The quiet gate reads
#   `bin/heavy-job --status`'s WORD - that command exits 0 whether the lock is free or BUSY,
#   so a status-code check would have read busy as quiet.  The gate runs BEFORE the pull, so a
#   refusal leaves both the source and LLAMA_BUILD_VERSION where they were.  Both cmake steps
#   run under `heavy-job --timeout ${LLAMA_BUILD_LOCK_WAIT_S:-0}`; losing the lock mid-flow
#   (exit 3) is named as a refusal, not as a build failure.
#   v83 (2026-11-05): `llm-build` builds the tree this box actually serves, and stops inventing a
#   CUDA architecture.  It configured `$LLAMA_ROOT/build` unconditionally, so on the arm64 box -
#   which serves build-cuda/ - a 40-60 minute rebuild landed in a tree no launcher reads, and the
#   run then warned that the launcher disagreed with it.  The tree is now
#   `${LLAMA_BUILD_DIR:-$LLAMA_ROOT/build}`, declared per host profile.  The architecture keeps the
#   driver read and adds the profile's LLAMA_CUDA_ARCH as the fallback: the old `86` literal
#   compiled Ampere kernels on a 12.1 card when nvidia-smi could not answer, and an unknown card
#   now names the variable and stops instead of guessing.
#   v82 (2026-11-04): `model use` displaces the CUDA lanes the PROFILE declares (the gated lane plus every llama-cuda-* row in LLAMA_LANE_SPECS) instead of the x86 box's two literals — on the arm64 box that stopped nothing and left the LIVE lane serving.
#   v81 (2026-11-04): every bench TSV row carries BUILD IDENTITY in four appended columns —
#   driver, CUDA, engine build (commit) and embedded arch.  A t/s figure without the binary
#   that produced it cannot separate "this model is slower" from "this binary lost its arch
#   target after a rebuild", and this box rebuilds llama.cpp for a new architecture (sm_121
#   on RTX Spark).  Appended, not inserted: every consumer reads $1-$4 by position
#   (__model_bench_diff, __model_bench_latest, 11d's file resolver), so the existing five
#   columns keep their places.  A field that cannot be read is "unknown", never empty.
#   v80 (2026-11-02): seven over-long lines wrapped
#   Formatting only: the read/printf argument lists were diffed token-for-token against the
#   previous blob (48/20/23 tokens, identical).
#   v79 (2026-11-02): the bench summary appends the autotuner's `detail=` when the result
#   carries one (bounded to 160 chars), so the measured case reads "refused BEFORE any
#   launch: resource exhaustion (...) — VRAM baseline not cleared — 27626 MiB still held".
#   v78 (2026-11-02): DEF-024 — `model bench` no longer says "(no working config)" for every
#   non-zero autotune return.  It sets LLM_AUTOTUNE_RESULT_FILE per model and reports the
#   autotuner's own verdict through __bench_autotune_failure_why: "refused BEFORE any launch:
#   resource exhaustion (OOM / failed allocation)" is a different sentence from "no working
#   configuration", and the measured case was the former (VRAM baseline held, 2026-11-02).
#   A missing result file is NAMED as missing rather than replaced by a guess.
#   Also: `model info` now prints meas_state and an explicit NOT CERTIFIED line for an
#   `unacceptable` row, and `model scan`'s STATE column widened to 12 so that word is not
#   truncated to "unacceptab".
#   Also: the three autotune entry points resolved $HOME/github-wsl/ubuntu-console/... — an
#   absolute path to ONE checkout, so a workflow tree or installed copy ran a different,
#   older autotuner than the one under test.  __autotune_script_path resolves beside this
#   module instead.
#   v77 (2026-11-02): a split GGUF missing any shard is SKIPPED, not registered from the
#   bytes of the shards that happen to be present.  Measured 2026-11-02: Llama-3.3-70B
#   NVFP4 was registered as 8.3G from 00001-of-00005 alongside a genuine 73.3G model —
#   selectable, unloadable, and indistinguishable from a complete one in every listing.
#   v76 (2026-11-02): the previous-row identity fields are re-initialised on every scan
#   iteration.  They were assigned without a `local`, so after any file matched a previous
#   row, every later file with no previous row inherited its NAME — seven rows measured as
#   'Embeddinggemma 300m' on the live store, on their way to becoming permanent.
#   v75 (2026-11-01): the scan backup and bench TSV paths live under $LLM_STATE_DIR.
#   v73 (2026-10-30): a store that is a plain directory is told to be CREATED, not
#   mounted — the refusal keeps its teeth but names the remedy the host actually has.
#   v72 (2026-10-28): `llm-build` no longer pins -DCMAKE_CUDA_ARCHITECTURES=86.  The
#   compute architecture is a property of the CARD: 86 is this box's RTX 3050 Ti
#   (Ampere), while an arm64 CUDA box reports 12.1 (GB10) or 8.7 (Orin), and nvcc
#   refuses an architecture it does not know.  The driver is asked, and the
#   fallback to 86 is PRINTED with its source rather than assumed.
#   v70 (2026-10-22): the switch notice's number now spans the LAUNCH, not just the health
#   poll.  Observed in a real swap that day: `model use 17` on the Xe lane printed
#   "Swap: loaded in 0s; …" because /health answers on the first probe while the model is
#   still loading, so the health loop's counter never advanced and the line under-reported
#   the cost it was describing.  `__model_use` now stamps $SECONDS before the launch and
#   passes the elapsed time into `__model_use_wait_healthy`, which adds it to the loop's own
#   count.  The notice text is unchanged; tests/unit/23 pins it by calling the helper.
#   v67 (2026-10-20): __model_stop's fallback keeper reaper asks __tac_ppid_is_init instead
#   of a bare `ppid == 1`.  On WSL the reparenting target is the relayed /init at pid 18459,
#   so 27 `sleep 3600` keepers survived a completed 27-row bench and were reaped by hand.
#   v66 (2026-10-18): `model ctx-check` dispatches scripts/check-ctx-profile.sh.  The
#   checker stays OPT-IN rather than a CI gate: a registry with no measurable profile
#   (all 28 rows at HEAD) exits 2, which is correct for an operator and wrong for a
#   routine gate.  It reads the header by name and changes no certification.
#   v65 (2026-10-18): the three fixed `read -r` row lists bind ctx_policy (col 45) as a
#   trailing, unread position holder, so the new 45th field cannot be glued onto meas_state
#   by bash's last-variable-gets-the-rest rule (CTXBUDGET-003; no output change).
#   v64 (2026-10-16): `model list` SHOWS the provenance columns.  The registry stores cols 40-44
#   (meas_load, meas_n, meas_spread_pct, meas_drift_pct, meas_state - added by 01-constants v29) and
#   `model scan` has emitted them since, but NO reader surfaced them: the table printed ATUNE, the
#   `autotuned` column, which reads `yes` for all 28 rows - so a CERTIFIED row and an INDICATIVE one
#   looked identical (measured 2026-10-16: grounded-ai reads indicative and law-chat certified, and
#   both printed `ATUNE yes`).  The human table gains STATE + DRIFT, --json gains meas_state and
#   meas_drift_pct, and --plain APPENDS both at the END so positional consumers of the first 19 keep
#   working.  Read-lists now run to column 44; the unused 27-39 tail stays prefixed `_` (SC2034).
#   v63 (2026-10-15): `model scan` SEEDS the sampler columns (38, 39) for a model it has no
#   predecessor for, from LLAMA_REPEAT_PENALTY/LLAMA_REPEAT_LAST_N (default 1.1 / 256) —
#   the same shape as batch/ubatch/parallel/fit.  The two columns were only CARRIED before,
#   so a genuinely new model was written with both blank, and blank is not neutral: the
#   serve builder omits --repeat-penalty/--repeat-last-n and llama.cpp's own default (no
#   repetition penalty) applies silently, while the autotune builds its argv from these
#   same columns and re-saves what it read, so nothing downstream ever filled them in.
#   Measured 2026-10-15: Edge4-SQL, gemma-4-E2B, Qwen2.5-1.5B-MoE, Qwen2.5-7b-Q2_K.
#   v62 (2026-10-11): the CUDA "card mark" is OWNER-STAMPED and read by liveness.
#   `model use` used to bare-`touch` the marker and `model stop` removed it on a
#   mere `[[ -f ]]` test, so a `model use` whose shell was SIGKILLed wedged the CUDA
#   lane down exactly like the bench holds did (the marker existed, its owner was
#   gone, and every reader — the watchdog included — only tested existence).  The
#   mark now goes through _tac_suspend_acquire (bin/_tac-bin-lib.sh, sourced below)
#   so it records THIS shell's pid, and the release leaves a marker a LIVE owner
#   still holds while cleaning up a dead one.
#   v61 (2026-10-10): bench mode no longer appends --cache-ram, so a validation bench
#   reproduces the argv the autotune CERTIFIES with (scripts/autotune-model.sh:759-766
#   and :2194-2200 pass no --cache-ram).  `model bench` shares THIS builder, so the
#   recorded decision that benches deliberately omit the flag (01-constants.sh:380-383,
#   "changing what a bench server caches would change what the certified number means")
#   had been violated by construction — bench mode silently reused the serve argv and
#   appended --cache-ram 0.  The serve branch is unchanged (still the explicit
#   LLAMA_CACHE_RAM_MB, default 0); only the bench arm is added.  A test in
#   tests/unit/23-prompt-cache-and-gpu-classify.bats now pins the two sides together.
#   v60 (2026-10-02): the scan and renumber header writes use LLM_REGISTRY_HEADER
#   (01-constants) instead of two more literal copies; __model_doctor accepts that
#   SAME header (it previously only accepted the 26/20-column shapes, so a current
#   39-column registry reported "Registry Header [BAD]"); and the post-scan remap
#   call is no longer `|| true` — a failure is retried once and then NAMED, because
#   a silently-failed remap leaves every scanned row with blank tuning (card
#   e0579318).
#   v59 (2026-10-02): llm-build reads CMake's OWN status, not `tail`'s, for both the
#   configure and the build pipeline (`${PIPESTATUS[0]}`, the repo idiom).  With no
#   pipefail set, `cmake ... 2>&1 | tail -5 || { … }` and `cmake --build … | tail -5`
#   followed by `local rc=$?` both read tail's 0, so a failed cmake fell through to
#   the "built" report and reused whatever binary was already on disk (card 50ab5c38).
#   v58 (2026-10-02): __model_use guards __model_use_configure_params and
#   __model_use_build_command with `|| return 1`, like their four neighbours.  The
#   AUTOTUNE-002 no-ctx refusal (rc 21) was discarded by the unguarded call, so
#   `model use N` proceeded to launch a model with no certified context (card a370221d).
#   v55 (2026-09-27): `model register-trained` (card UBC-GRPO-004) — a trained artifact
#   lands as an ordinary registry row, with the two facts a row cannot carry (which
#   benchmark, which held-out set) and the served prompt contract's revision recorded in
#   a provenance sidecar. Refuses without them, and refuses a non-GGUF file, so the
#   hand-placed artifact the card exists to prevent has nowhere to hide.
#   v54 (2026-09-26): five more sites read in place.  The two health-preflight curls
#   move their stderr redirect to the head of the command so it can carry its reason; the
#   window-mismatch cache write becomes if/then, because a bare `[[ ]] && printf` returns
#   non-zero when the test is false, which errexit reads as a failed step; the stale
#   log-dir reap and the doctor's watchdog test get their own lines; and three duplicate
#   VRAM-clear markers collapse to the one that was doing the work.
#   v53 (2026-09-24): the build report's diagnostics recorded — each read feeds a
#   row that prints '?' or omits the figure when it fails, so nothing here is a claim.
#   v52 (2026-09-24): sixteen more sites, each verified against the line or two
#   that consume it — the numeric guards in __model_scan_row_bytes, the refusals in
#   __model_use_resolve_model, the empty-resolver skips, the claim path's handled touch,
#   the preflight's 0-is-not-200, the keeper-cwd/ppid tests, the non-numeric wait break,
#   the optional tps cache and the three trap saves the restore reads back.
#   v51 (2026-09-24): six more sites read in place — __model_stop's keeper-dir
#   fallback (whose comment says a mismatch reaps NOTHING, the safe direction), the smi
#   resolver whose emptiness skips the VRAM wait, the numeric test that catches a failed
#   probe, and three in the launch path where the failure is already the branch taken.
#   v50 (2026-09-24): eleven more read-backs recorded, each verified against the
#   code around it — the empty results in __model_status and __model_doctor are the
#   BRANCHES tested on the next lines (and each leaves a flag the doctor reports), and
#   the four clear_vram calls are best-effort with the free-VRAM reading taken after.
#   v49 (2026-09-24): nine sites read out of __bench_run_with_timeout and its
#   helpers — the pgid probes, both bare waits inside 'it already exited' branches, the
#   TERM/KILL pairs the next phase re-checks, and the launch helper's TERM.  The stale-log
#   prune is a CONTINUATION TAIL and stays unmarked on purpose: a marker above it splits
#   the statement, and an inline reason would not fit the 120-character budget.
#   v48 (2026-09-24): 79 of this file's 211 unclassified swallow sites now carry
#   a `# swallow-ok:` reason (its baseline row falls 211 -> 132), and the marker is
#   NEVER placed between a line ending in a backslash and its continuation — that
#   broke the file once, measured.  The 132 left are the read-back and parse sites
#   whose consumer needs reading per site.  NOT a behaviour change: comments only.
# ==============================================================================
# 11e-llm-model
# ==============================================================================
# @modular-section: llm-manager
# @depends: constants, design-tokens, ui-engine, hooks, llm-registry,
#   llm-autotune, llm-server, llm-gpu
# @uses: llm-runtime
# @exports: model, __model_scan, __model_list, __model_default, __model_use,
#   __model_bench, __model_stop, __model_doctor, __model_recommend,
#   __model_download, __model_register_trained, __model_split_shards_missing

# Idempotent include guard: sub-modules are sourced both by their thin
# loader and directly by the profile/env loaders, so run the body once.
[[ -n "${__TAC_MOD_11E_LLM_MODEL_LOADED:-}" ]] && return 0
__TAC_MOD_11E_LLM_MODEL_LOADED=1

# Shared CUDA-suspend ownership helpers — ONE rule for acquirers and readers
# (_tac_suspend_held, _tac_suspend_acquire, _tac_suspend_pid).  Sourced by
# realpath, like the other consumers (bin/autotune-rows.sh, bin/bench-rows.sh,
# scripts/retune-band-chunk.sh, bin/llama-watchdog.sh), so the repo path and any
# installed copy both resolve.  It defines only functions and sets no shell
# options, so sourcing it here cannot change this module's behaviour.
# shellcheck source=../bin/_tac-bin-lib.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/_tac-bin-lib.sh"

# Globals assigned by sibling modules at source time, named here instead of
# relying on a file-wide `disable=SC2154`: shellcheck lints each module in
# isolation and cannot see an assignment made elsewhere, so the module declares
# what it consumes.
#   colours  — 03-design-tokens.sh (as `readonly`)
#   UIWidth  — 01-constants.sh
# `:=` assigns ONLY when the variable is unset, so this is a runtime no-op and is
# safe against the `readonly` in 03 (a plain C_Dim="$C_Dim" would abort).
: "${C_Text:=}"
: "${C_Reset:=}"
: "${C_Dim:=}"
: "${C_Warning:=}"
: "${C_Error:=}"
: "${C_Success:=}"
: "${C_Highlight:=}"
: "${C_Warn:=}"
: "${C_Info:=}"
: "${UIWidth:=}"

# __model_scan_row_bytes <model-dir> <basename> — the byte size this file should be
# scanned as, or EMPTY when it must not become a row at all.
#
# Split GGUFs: __model_scan iterates over FILES, so a 2-shard model used to become two
# rows — and a later shard is a fragment whose header lives in shard 1, so it scanned as
# `arch=unknown` with a guessed ctx and size, then failed every launch.  Measured
# 2026-09-16: registry row 19 was exactly that (0.6G, arch=unknown) and one autotune row
# spent 12 CUDA cycles discovering it.
#
# Only the FIRST shard becomes a row, and its size is the SUM over the group: the
# VRAM-fit maths downstream must see the whole model, and shard 1 alone under-reports by
# the size of every later shard (3.7G reported for a 4.4G model on this box).
#
# Pure on purpose — no logging, no profile dependencies — so a test can extract this body
# and exercise it against fixture shards without sourcing the console.
# __model_split_shards_missing <model-dir> <relative-path> — the shard file names this
# split GGUF declares but the file's OWN DIRECTORY does not hold, one per line; EMPTY when
# the set is complete or the file is not a split at all.
#
# Takes the path RELATIVE to the store (Wayne, 2026-11-05: a model may sit "nowhere in
# particular" under active/), so siblings are looked for beside the file — a nested
# download's shards live in its own directory, never in the store root.
#
# DEF-023 (UAT 2026-11-02): __model_scan_row_bytes sums the shards it FINDS, so a
# half-downloaded model registered happily with shard 1's bytes and looked loadable.
# Measured on this box: Llama-3.3-70B-Instruct-NVFP4 registered as 8.3G from
# 00001-of-00005, next to a 120B at 73.3G — a model that can never launch, presented as
# if it were complete, and selectable by every consumer of the registry.
#
# Pure on purpose (no logging, no profile dependencies), like its neighbour, so a test can
# extract the body and exercise it against fixture shards without sourcing the console.
function __model_split_shards_missing() {
    local _dir="$1" _rel="$2" _sub="" _fname _i _expected _prefix _want
    [[ "$_rel" == */* ]] && _sub="${_rel%/*}"
    _fname="${_rel##*/}"
    [[ "$_fname" =~ -([0-9]{5})-of-([0-9]{5})\.gguf$ ]] || return 0
    _expected=$(( 10#${BASH_REMATCH[2]} ))
    (( _expected > 1 )) || return 0
    _prefix="${_fname%-[0-9][0-9][0-9][0-9][0-9]-of-*.gguf}"
    for (( _i = 1; _i <= _expected; _i++ ))
    do
        printf -v _want '%s-%05d-of-%05d.gguf' "$_prefix" "$_i" "$_expected"
        [[ -f "$_dir/${_sub:+$_sub/}$_want" ]] || printf '%s\n' "$_want"
    done
}

# __model_scan_row_bytes — total on-disk size of a row's model file plus its shards.
# <relative-path> is resolved against the store and its shard siblings are looked for in the
# file's OWN directory, so a nested split model is sized correctly too.
function __model_scan_row_bytes() {
    local _dir="$1" _rel="$2" _sub="" _fname _fbytes _shard _shard_bytes _total=0
    [[ "$_rel" == */* ]] && _sub="${_rel%/*}"
    _fname="${_rel##*/}"
    # -L: a HuggingFace snapshot entry is a SYMLINK to blobs/<sha>, and `stat` does NOT follow
    # by default — measured 2026-11-05, a nested 2 GB model measured as its 50-byte link and was
    # dropped by the size floor, so the walk found it and then silently discarded it.
    # swallow-ok: the numeric test on the next line is the guard: no usable size means this returns no value at all
    _fbytes=$(stat -L --format=%s "$_dir/$_rel" 2>/dev/null || stat -L -f%z "$_dir/$_rel" 2>/dev/null)
    [[ "$_fbytes" =~ ^[0-9]+$ ]] || return 0
    if [[ "$_fname" =~ -([0-9]{5})-of-([0-9]{5})\.gguf$ ]]
    then
        [[ "${BASH_REMATCH[1]}" != "00001" ]] && return 0
        for _shard in "$_dir/${_sub:+$_sub/}${_fname%-[0-9][0-9][0-9][0-9][0-9]-of-*}"-*-of-"${BASH_REMATCH[2]}".gguf
        do
            [[ -f "$_shard" ]] || continue
            # swallow-ok: the numeric test on the next line decides whether the shard is counted, so an unread size is simply not added
            _shard_bytes=$(stat -L --format=%s "$_shard" 2>/dev/null || stat -L -f%z "$_shard" 2>/dev/null)
            [[ "$_shard_bytes" =~ ^[0-9]+$ ]] && _total=$(( _total + _shard_bytes ))
        done
        (( _total > 0 )) && _fbytes=$_total
    fi
    printf '%s\n' "$_fbytes"
}

# __model_row_files <dir> <rel> — print every existing on-disk file belonging to a registry row.
# For a single-file GGUF, prints <dir>/<rel> when present.  For a split GGUF row
# (<stem>-00001-of-NNNNN.gguf), prints every existing shard 1..N in that file's directory so
# `model delete` and `model archive` act on the whole shard set instead of orphaning shards 2..N.
function __model_row_files() {
    local _dir="$1" _rel="$2" _sub="" _fname _i _expected _prefix _want _cand
    [[ "$_rel" == */* ]] && _sub="${_rel%/*}"
    _fname="${_rel##*/}"
    if [[ "$_fname" =~ -([0-9]{5})-of-([0-9]{5})\.gguf$ ]]
    then
        _expected=$(( 10#${BASH_REMATCH[2]} ))
        if (( _expected > 1 ))
        then
            _prefix="${_fname%-[0-9][0-9][0-9][0-9][0-9]-of-*.gguf}"
            for (( _i = 1; _i <= _expected; _i++ ))
            do
                printf -v _want '%s-%05d-of-%05d.gguf' "$_prefix" "$_i" "$_expected"
                _cand="$_dir/${_sub:+$_sub/}$_want"
                [[ -f "$_cand" ]] && printf '%s\n' "$_cand"
            done
            return 0
        fi
    fi
    [[ -f "$_dir/$_rel" ]] && printf '%s\n' "$_dir/$_rel"
    return 0
}

# __model_is_embedding — true when a GGUF is an embedding export, which must never become a
# registry row (Wayne, 2026-11-05: "we really shouldnt have any embedding models in this
# registry").  TWO signals, because the arch alone is not enough: EmbeddingGemma names itself
# in the arch (`gemma-embedding`), while Qwen3-Embedding exports arch `qwen3` — the very string
# a chat model carries — and is distinguishable only by the POOLING metadata an embedding
# export declares and a chat export does not.  GGUF keys are plain UTF-8 in the header, so a
# byte scan over the same 256 KiB window `__gguf_metadata` already reads is enough.
function __model_is_embedding() {
    local fpath="$1" arch="${2:-}"
    case "${arch,,}" in
        # Deliberately no `*)` arm: every other arch falls through to the metadata read below,
        # which is the point of the second signal, so a default here would return early on
        # every chat model.
        *embed*|*bert*) return 0 ;;
    esac
    # swallow-ok: an unreadable file yields no match, i.e. "not an embedding export", which the scan then handles as before
    dd if="$fpath" bs=262144 count=1 2>/dev/null | grep -qa 'pooling_type'
}

# __model_is_projector <path> — true when a GGUF is a multimodal PROJECTOR, which is not a
# model and must never become a registry row.  It rides beside its weights and the launcher
# passes it as --mmproj (__model_use_build_command); the scan walks every *.gguf over the
# 300 MB floor, so without this a projector registers as a chat row of its own.
# Measured 2026-11-10: mmproj-BF16.gguf (931 MB, arch `clip`) scanned as a SECOND row named
# "Qwen3.8-27B", beside the 50.9 GiB model of the same name, and could never load.
# Matched on the BASENAME, case-insensitively: the launcher's own candidate list is
# `mmproj-F16.gguf` / `mmproj-BF16.gguf` / `mmproj*.gguf`, and exporters vary the case.
# Pure on purpose, like its neighbours, so a test can exercise it without the console.
function __model_is_projector() {
    local _base="${1##*/}"
    [[ "${_base,,}" == *mmproj* ]]
}

# __model_is_draft_head <path> [arch] — true when a GGUF is a speculative-decoding draft
# head (`mtp-*.gguf` or `*dflash*.gguf`), which is passed via `--spec-draft-model` beside its
# target model and must never register as a standalone chat row in `models.conf`.
#
# Two signals, like `__model_is_embedding` beside it.  The BASENAME arms come first and need
# no metadata: an exporter may name a draft `mtp-*`, `*dflash*` or `dspark-*` while its arch is
# its target's (an MTP head shares the target's architecture).  The ARCH arm catches a draft
# that names itself neither way — measured 2026-11-23: NVIDIA-Nemotron-3.5-Super-VL-120B-
# A12B-NVFP4-LiLiCorr.gguf is a `dflash` draft and reached the registry as a chat row,
# because this function looked only at the basename.
#
# `dspark-*` added 2026-12-02 from moeru-ai/Verre-26B-A3B-Preview-1129-GGUF, which ships
# `dspark-Verre-…-Q8_0.gguf` as its `--spec-type draft-dspark` head.  Its arch is the
# target's (`inkling2_loop`), so the ARCH arm cannot see it and the basename does not
# contain `dflash` — without this arm the scan registers a 0.38 GiB draft as a second
# chat row for the same weights, and `--all-but-done` would autotune it.
function __model_is_draft_head() {
    local _base="${1##*/}"
    local _lc="${_base,,}"
    local _arch_lc="${2,,}"
    [[ "$_lc" == mtp-* || "$_lc" == *dflash* || "$_lc" == dspark-* ]] && return 0
    [[ -n "$_arch_lc" && " ${LLM_DRAFT_ARCHS:-} " == *" $_arch_lc "* ]] && return 0
    return 1
}

# __model_split_shard_walk <dir> — every split-GGUF shard under the store, excluding the
# store's own machinery directories (HF cache trees, blobs, backups, locks).
function __model_split_shard_walk() {
    local _dir="$1"
    find "$_dir" \
        \( -name '.cache' -o -name 'blobs' -o -name 'backups' -o -name 'xet' \
           -o -name '.locks' -o -name 'models--*' \) -prune \
        -o -type f -name '*-[0-9][0-9][0-9][0-9][0-9]-of-[0-9][0-9][0-9][0-9][0-9].gguf' -print
}

# __model_split_shard_moves <dir> — print "src<TAB>dst" for shards of one split family that
# sit in a different directory from that family's lowest-numbered shard.
#
# Scanning pairs shards INSIDE one directory, because llama.cpp resolves the later shards
# beside the path it was given with -m.  A download can still leave part 1 in the store root
# and part 2 in <quant>/ — measured 2026-11-05: both GSQ-RCO sets had one half nested, every
# half was then skipped as "missing its sibling", and neither model registered although the
# bytes were complete.  Pure on purpose: the caller performs and logs the moves.
function __model_split_shard_moves() {
    local _dir="$1" _f _base _idx _total _family
    local -A _first=() _first_dir=()
    # Pass 1: the lowest-numbered shard of each family decides the destination directory.
    while IFS= read -r _f
    do
        _base="${_f##*/}"
        [[ "$_base" =~ -([0-9]{5})-of-([0-9]{5})\.gguf$ ]] || continue
        _idx=$(( 10#${BASH_REMATCH[1]} ))
        _total="${BASH_REMATCH[2]}"
        _family="${_base%-[0-9][0-9][0-9][0-9][0-9]-of-*.gguf}|$_total"
        if [[ -z "${_first[$_family]:-}" ]] || (( _idx < _first[$_family] ))
        then
            _first[$_family]=$_idx
            _first_dir[$_family]="${_f%/*}"
        fi
    done < <(__model_split_shard_walk "$_dir")
    # Pass 2: every shard of that family outside the destination is a move.  An existing
    # destination file wins — a duplicate is never overwritten, and the scan's own
    # duplicate rule then decides which copy becomes the row.
    while IFS= read -r _f
    do
        _base="${_f##*/}"
        [[ "$_base" =~ -([0-9]{5})-of-([0-9]{5})\.gguf$ ]] || continue
        _total="${BASH_REMATCH[2]}"
        _family="${_base%-[0-9][0-9][0-9][0-9][0-9]-of-*.gguf}|$_total"
        [[ "${_f%/*}" == "${_first_dir[$_family]}" ]] && continue
        [[ -e "${_first_dir[$_family]}/$_base" ]] && continue
        printf '%s\t%s\n' "$_f" "${_first_dir[$_family]}/$_base"
    done < <(__model_split_shard_walk "$_dir")
}

# __model_scan — rebuild the registry from the store.
# __model_in_flight <path> — is this file probably still being written?
# @returns 0 when the file's mtime is inside LLM_SCAN_WRITE_GUARD_SEC (default 0 =
# off), 1 otherwise.  A *.gguf mid-download has a fresh mtime; registering it produces
# a row for a file that keeps changing under the registry (measured need 2026-12-08:
# a 4-shard download was live in active/ while scan ran).  The window is a knob, not
# a constant, because "recently copied" is indistinguishable from "still downloading"
# by mtime alone — the skip is always logged with the override named.
# ---------------------------------------------------------------------------
function __model_in_flight() {
    local _guard="${LLM_SCAN_WRITE_GUARD_SEC:-0}"
    [[ "$_guard" =~ ^[0-9]+$ ]] || _guard=0
    (( _guard > 0 )) || return 1
    local _mt=0 _now
    # swallow-ok: an unreadable mtime reads 0, which is never recent, so the file is judged on merit
    _mt=$(stat -c %Y "$1" 2>/dev/null || echo 0)
    [[ "$_mt" =~ ^[0-9]+$ ]] || return 1
    _now=$(date +%s)
    (( _now - _mt < _guard ))
}

function __model_scan() {
    local _scan_dry_run=0
    while (( $# > 0 ))
    do
        case "$1" in
            --dry-run|-n) _scan_dry_run=1; shift ;;
            *) __tac_info "Usage" "[model scan [--dry-run]]" "$C_Error"; return 2 ;;
        esac
    done
    if (( ! __LLAMA_DRIVE_MOUNTED ))
    then
        # The two shapes fail differently and the remedy differs: an absent mount is
        # a mount to run, a plain directory store is one to create.
        if [[ "${TAC_HOST_PROFILE_MODEL_STORE_IS_MOUNT:-1}" == "1" ]]
        then
            __tac_info "Error" \
                "[Model drive $LLAMA_DRIVE_ROOT is not mounted - run: sudo mount $LLAMA_DRIVE_ROOT (fstab: bind of /srv/models)]" \
                "$C_Error"
        else
            __tac_info "Error" \
                "[Model store $LLAMA_MODEL_DIR does not exist - create it: mkdir -p $LLAMA_MODEL_DIR]" \
                "$C_Error"
        fi
        return 1
    fi

    # Before scanning, count how many autotuned rows exist. If any will be
    # lost by a fresh scan, warn the user so 3 days of tuning data is not
    # silently destroyed (as happened in the 2026-06-05 incident).
    local _autotuned_count=0
    if [[ -f "$LLM_REGISTRY" ]]
    then
        _autotuned_count=$(awk -F'|' '$19 == "yes" {count++} END {print count+0}' "$LLM_REGISTRY")
        if (( _autotuned_count > 0 ))
        then
            __tac_info "Note" "[$_autotuned_count models with autotuned data — remapped from previous scan]" "$C_Dim"
        fi
    fi

    __tac_info "Scanning" "$LLAMA_MODEL_DIR" "$C_Highlight"
    local tmpconf="${LLM_REGISTRY}.tmp"
    local old_registry_snapshot=""
    if [[ -f "$LLM_REGISTRY" ]]
    then
        old_registry_snapshot=$(mktemp "${LLM_REGISTRY}.oldscan.XXXXXX") || return 1
        cp "$LLM_REGISTRY" "$old_registry_snapshot" 2>/dev/null || {
            rm -f "$old_registry_snapshot"
            return 1
        }
        # Persistent backup in the tool-state home so pre-scan state can be
        # recovered if autotune data is accidentally lost (issue 2026-07-07).
        local _scan_backup_dir
        _scan_backup_dir="$LLM_STATE_DIR/backups"
        mkdir -p "$_scan_backup_dir"
        cp "$LLM_REGISTRY" "$_scan_backup_dir/models.conf.$(date +%Y%m%d-%H%M%S).pre-scan"
    fi
    # The ONE header definition (01-constants), not another literal copy.
    echo "$LLM_REGISTRY_HEADER" > "$tmpconf"

    local num=0
    __tac_info "Reading" "files from $LLAMA_MODEL_DIR..." "$C_Dim"
    # Reunite a split family BEFORE pairing.  __model_split_shards_missing looks for a
    # shard in the file's OWN directory (llama.cpp resolves the rest beside the -m path),
    # so a part left in another directory reads as missing and the whole model is skipped.
    # Measured 2026-11-05: two complete GSQ-RCO sets, one half nested each, neither registered.
    local _src _dst
    while IFS=$'\t' read -r _src _dst
    do
        [[ -n "$_src" && -n "$_dst" ]] || continue
        # A shard still being written must not be mv'd out from under the downloader.
        if __model_in_flight "$_src"
        then
            __tac_info "Skipping" "reunite of ${_src##*/} — file is in-flight (fresh mtime)" "$C_Warning"
            continue
        fi
        if (( _scan_dry_run == 0 )) && mv -n -- "$_src" "$_dst"
        then
            __tac_info "Reunited" "${_src##*/} -> ${_dst%/*}" "$C_Dim"
        elif (( _scan_dry_run == 1 ))
        then
            __tac_info "Dry-run" "would reunite ${_src##*/} -> ${_dst%/*}" "$C_Dim"
        else
            __tac_info "Warning" "could not move $_src beside its shards" "$C_Warning"
        fi
    done < <(__model_split_shard_moves "$LLAMA_MODEL_DIR")
    # WALK the store, do not glob its top level.  Wayne, 2026-11-05: "i want to be able to
    # use all llms in active or below. cant we point to the appropriate file nomatter where
    # it is nested in active?"  The row's file column is the path RELATIVE to the store, so
    # a flat name is unchanged (no directory component) and a nested one resolves through the
    # same "$LLAMA_MODEL_DIR/$file" join every consumer already uses.  `-L` because a
    # HuggingFace snapshot entry is a SYMLINK to blobs/<sha>, and following it is the point.
    local rel fname gguf
    while IFS= read -r gguf
    do
        [[ -f "$gguf" ]] || continue
        rel="${gguf#"$LLAMA_MODEL_DIR"/}"
        fname="${rel##*/}"
        # In-flight download guard: a *.gguf still being written has a fresh mtime and
        # would register as a row for a file that keeps changing underneath it.
        if __model_in_flight "$gguf"
        then
            __tac_info "Skipping" "possibly in-flight $rel (mtime inside LLM_SCAN_WRITE_GUARD_SEC)" "$C_Warning"
            continue
        fi
        # The same model seen twice: a nested entry whose basename also exists at the top
        # level is a flattened hardlink, and the FLAT one scans.  Without this a rescan after
        # flattening would add a second row for every model that was flattened.
        [[ "$rel" == */* && -e "$LLAMA_MODEL_DIR/$fname" ]] && continue
        local fbytes
        fbytes=$(__model_scan_row_bytes "$LLAMA_MODEL_DIR" "$rel")
        # A split model missing any shard cannot load, so it must not become a row at all:
        # the registry is what every consumer selects from, and a half-download presented
        # as a model is worse than an absent one (DEF-023, measured 2026-11-02).
        local _missing_shards
        _missing_shards=$(__model_split_shards_missing "$LLAMA_MODEL_DIR" "$rel")
        if [[ -n "$_missing_shards" ]]
        then
            local _missing_list
            _missing_list=$(printf '%s' "$_missing_shards" | tr '\n' ' ')
            __tac_info "Skipping" "incomplete split model $rel — missing $_missing_list" "$C_Warning"
            continue
        fi
        # Empty byte count = a LATER shard of a split GGUF: it gets no row of its own, and
        # the first shard's row carries the group's summed size (see the helper above).
        [[ -n "$fbytes" ]] || continue
        if (( fbytes < 300000000 ))
        then
            __tac_info "Skipping" "${rel} — under the 300 MB model floor (${fbytes} bytes)" "$C_Dim"
            continue
        fi

        # A projector is not a model: it rides beside its weights and is passed as
        # --mmproj, so a row for one is a model that can never load.  Checked before the
        # metadata read, because the decision does not need it.
        if __model_is_projector "$fname"
        then
            __tac_info "Skipping" "multimodal projector $rel — a projector is not a model" "$C_Dim"
            continue
        fi

        local meta
        meta=$(__gguf_metadata "$gguf")
        local _mname march mblocks mctx mftype
        IFS='|' read -r _mname march mblocks mctx mftype <<< "$meta"

        # A draft head is not a model either, but this one is checked AFTER the metadata
        # read: a draft named neither `mtp-` nor `*dflash*` is only recognisable from its
        # arch, and a basename-only check let a `dflash` draft register as a chat row
        # (measured 2026-11-23).
        if __model_is_draft_head "$fname" "$march"
        then
            __tac_info "Skipping" "speculative draft head $rel — a draft head is not a standalone model" "$C_Dim"
            continue
        fi

        # The registry is the CHAT registry. An embedding lane declares its own model in its
        # unit, so a row here is unused — and it is a re-add hazard for the very row Wayne had
        # removed by hand on 2026-11-05 (see the Module Version note).
        if __model_is_embedding "$gguf" "$march"
        then
            __tac_info "Skipping" "embedding model $rel — the registry holds chat models only" "$C_Dim"
            continue
        fi

        local size_gb
        size_gb=$(awk "BEGIN{printf \"%.1f\", $fbytes/1024/1024/1024}")
        local quant
        quant=$(__quant_label "$mftype" "$fname")
        local gpu_layers
        gpu_layers=$(__calc_gpu_layers "$fbytes" "$mblocks" "$march")
        local ctx
        ctx=$(__calc_ctx_size "$fbytes" "$mctx" "$march")
        local threads
        threads=$(__calc_threads "$gpu_layers" "$mblocks")

        ((++num))
        local prev_batch="${LLAMA_BATCH_SIZE:-1024}"
        local prev_ubatch="${LLAMA_UBATCH_SIZE:-256}"
        local prev_parallel="${LLAMA_PARALLEL_SLOTS:-1}"
        local prev_fit="${LLAMA_FIT_TARGET_MB:-256}"
        local prev_backend="llama_server"
        local prev_mmap="auto"
        local prev_flash_attn="on"
        local prev_tps="0"
        local prev_autotuned="no"
        local prev_default="no"
        local prev_active="no"
        local prev_spec_type="" prev_spec_draft_model="" prev_spec_n_max="" prev_spec_ngl="" prev_spec_device="" prev_spec_accept_len=""
        local prev_workload="" prev_ttft="" prev_bench_ctx="" prev_bench_max_chunks="" prev_bench_avg_prompt_tokens=""
        # BENCH-SAMPLER-001: the sampler columns (38, 39) are seeded from the fleet default
        # exactly like batch/ubatch/parallel/fit above — the `read` below is skipped when a
        # model has no previous row, so these values are what a NEW row is born with.  Left
        # empty, an empty column is not a policy: the serve builder then omits
        # --repeat-penalty/--repeat-last-n and llama.cpp's own default (no repetition
        # penalty) applies silently, and the autotune builds its argv from these same
        # columns and re-saves what it read, so nothing downstream ever fills them in.
        # Measured 2026-10-15: Edge4-SQL, gemma-4-E2B, Qwen2.5-1.5B-MoE and Qwen2.5-7b-Q2_K
        # had gone through exactly that loop.  An EXISTING row still wins, including a
        # deliberately blank one — this seeds a new row, it does not repair an old one.
        local prev_repeat_penalty="${LLAMA_REPEAT_PENALTY:-1.1}" prev_repeat_last_n="${LLAMA_REPEAT_LAST_N:-256}"
        # Columns 41-51 carry forward like every other prev_* — declared here so a file
        # with NO previous row resets them instead of inheriting the last matched row's
        # verdict (the "Embeddinggemma 300m" leak this block exists to prevent).
        local prev_meas_load="" prev_meas_n="" prev_meas_spread="" prev_meas_drift=""
        local prev_meas_state="" prev_ctx_policy="" prev_llama_build="" prev_llama_build_prev=""
        local prev_gpu_carve="" prev_moe_placement="" prev_engram=""
        # prefill/p2_* are ALSO read from the previous row — they must be declared and
        # initialised here like the rest.  They used to be assigned only by the `read`
        # below, which is skipped when the model has no previous row, so a newly added
        # model silently inherited the PREVIOUS MODEL'S measurements: on 2026-09-16 the
        # new Spark-X2.5-4B row was written with smollm3's exact prefill (23.56) and p2
        # profile (26624/512/128/27.56/944.55) — measurements it had never earned, and
        # which the next scan would then re-read from its own row and make permanent.
        local prev_prefill="" prev_p2_ctx="" prev_p2_batch="" prev_p2_ubatch="" prev_p2_tps="" prev_p2_prefill=""
        # The previous-row identity fields are PER ROW and must be re-initialised on every
        # iteration.  They were assigned by the `read` below without a `local`, so they
        # persisted across rows: a file with no previous row inherited whatever the last
        # matched file had read.  Measured 2026-11-02: with the row for embeddinggemma matched
        # first, the next seven scanned files — gpt-oss-120b, Llama-3.3-70B, Llama-3-70B,
        # Nemotron-120B, qwen2.5-3b, Qwen3.8 — were each registered under the name
        # "Embeddinggemma 300m", and because `_row_name` prefers the previous name the wrong
        # name would be re-read from the registry and made permanent on every later scan.
        local _pn="" _pname="" _pfile="" _psize="" _pqc="" _parch="" _pgpu="" _pctx="" _pthr=""
        if [[ -f "$LLM_REGISTRY" ]]
        then
            local prev_row
            prev_row=$(awk -F'|' -v f="$rel" '$3 == f {print; exit}' "$LLM_REGISTRY" 2>/dev/null || true)
            if [[ -n "$prev_row" ]]
            then
                # Normalise a PRE-gguf_ctx row (NF <= 49 — fixed history, NOT ncols-derived)
                # before the positional read, or every carried field lands one column left.
                # The same rule the registry writers and the remap apply; without it an
                # old snapshot's ctx would be carried into gguf_ctx.
                local _prev_nf
                _prev_nf=$(awk -F'|' '{print NF}' <<< "$prev_row")
                if (( _prev_nf <= 49 ))
                then
                    prev_row=$(awk -F'|' 'BEGIN{OFS="|"} {$0=$0; for(i=NF+1;i>=9;i--)$i=$(i-1); $8=""; print}' <<< "$prev_row")
                fi
                IFS='|' read -r _pn _pname _pfile _psize _pqc _parch _pgpu _pgguf _pctx _pthr prev_batch prev_ubatch prev_parallel prev_fit prev_backend prev_mmap prev_flash_attn prev_tps prev_autotuned prev_default prev_active prev_prefill prev_p2_ctx prev_p2_batch prev_p2_ubatch prev_p2_tps prev_p2_prefill prev_spec_type prev_spec_draft_model prev_spec_n_max prev_spec_ngl prev_spec_device prev_spec_accept_len prev_workload prev_ttft prev_bench_ctx prev_bench_max_chunks prev_bench_avg_prompt_tokens prev_repeat_penalty prev_repeat_last_n prev_meas_load prev_meas_n prev_meas_spread prev_meas_drift prev_meas_state prev_ctx_policy prev_llama_build prev_llama_build_prev prev_gpu_carve prev_moe_placement prev_engram <<< "$prev_row"
                [[ -z "${prev_flash_attn:-}" ]] && prev_flash_attn="on"
            fi
        fi

        # Carry the K/V cache types across a rescan.  They are NOT derivable from the GGUF
        # — only the autotune's KV-quant sweep decides them — so taking them from the env
        # defaults silently resets a measured choice.  Measured 2026-09-17: a scan took
        # three rows from q4_0/q4_0 back to q8_0/q8_0, roughly doubling KV bytes per token,
        # which invalidates the ctx each row was certified at (row 26 at 139,264).  A prev
        # row whose quant LABEL still matches keeps its whole field-5 value.
        local kv_k="${LLAMA_CACHE_TYPE_K:-q8_0}"
        local kv_v="${LLAMA_CACHE_TYPE_V:-q8_0}"
        if [[ -n "${_pqc:-}" ]] && [[ "${_pqc%%/*}" == "$quant" ]]
        then
            local _pq _pk _pv _prest
            IFS='/' read -r _pq _pk _pv _prest <<< "$_pqc"
            [[ -n "${_pk:-}" ]] && kv_k="$_pk"
            [[ -n "${_pv:-}" ]] && kv_v="$_pv"
        fi
        local quant_cache="${quant}/${kv_k}/${kv_v}"

        # Preserve autotuned ctx: use prev_ctx instead of fresh calc when autotuned
        local _final_ctx="$ctx"
        if [[ "$prev_autotuned" == "yes" ]] && [[ -n "${_pctx:-}" ]] && (( _pctx > 0 ))
        then
            _final_ctx="$_pctx"
        fi
        # The previous row's NAME wins when there is one.  It is a curation, not a
        # derivation: the GGUF's own `general.name` is junk for Unsloth/HF merges (rows
        # displayed as "Unsloth_Gguf_Swgaw2A2", "Hf Model", "Merged"), so a rescan must not
        # undo a name the operator set.  A genuinely new file still takes the GGUF's name
        # on its first scan, which is what makes the name editable at all.
        local _row_name="${_pname:-${_mname:-$fname}}"
        # gguf_ctx (8) is the window THIS file declares, read fresh from its header on
        # every scan — never a carried value: the file is the authority, and a re-quant
        # that changed the ceiling must change this column rather than keep the old one.
        local _reg_line="${num}|${_row_name}|${rel}|${size_gb}G|${quant_cache}|${march}|${gpu_layers}|${mctx}"
        _reg_line+="|${_final_ctx}|${threads}"
        _reg_line+="|${prev_batch}|${prev_ubatch}|${prev_parallel}|${prev_fit}|${prev_backend}|${prev_mmap}|${prev_flash_attn}|${prev_tps}|${prev_autotuned}|${prev_default}|${prev_active}"
        _reg_line+="|${prev_prefill}|${prev_p2_ctx}|${prev_p2_batch}|${prev_p2_ubatch}|${prev_p2_tps}|${prev_p2_prefill}"
        _reg_line+="|${prev_spec_type:-}|${prev_spec_draft_model:-}|${prev_spec_n_max:-}|${prev_spec_ngl:-}|${prev_spec_device:-}|${prev_spec_accept_len:-}"
        # AUTOTUNE-001/003/005: preserve the v6 measurement columns on scan
        # (workload 33, ttft_ms 34, bench_* input-profile 35-37) so a rescan
        # never truncates the schema back to 32 columns.
        _reg_line+="|${prev_workload:-}|${prev_ttft:-}|${prev_bench_ctx:-}|${prev_bench_max_chunks:-}|${prev_bench_avg_prompt_tokens:-}"
        # BENCH-SAMPLER-001: the sampler columns (38, 39) are carried exactly like the
        # measurement columns above.  A writer that did not know about them would drop
        # them on the next scan and silently turn the sampler OFF for every row - the
        # same class of loss this file already records for the KV quant and the curated
        # name, both of which had to be carried for the same reason.
        _reg_line+="|${prev_repeat_penalty:-}|${prev_repeat_last_n:-}"
        # Columns 41-51 (meas_*, ctx_policy, llama_build(+prev), gpu_carve, moe_placement,
        # engram) are carried EXPLICITLY now: the row is emitted at full schema width, so a
        # failed remap no longer silently drops the verdict and engram columns.  The remap
        # still runs afterwards as the normaliser for pre-gguf_ctx snapshots.
        _reg_line+="|${prev_meas_load:-}|${prev_meas_n:-}|${prev_meas_spread:-}|${prev_meas_drift:-}|${prev_meas_state:-}|${prev_ctx_policy:-}|${prev_llama_build:-}|${prev_llama_build_prev:-}|${prev_gpu_carve:-}|${prev_moe_placement:-}|${prev_engram:-}"
        echo "$_reg_line" >> "$tmpconf"

        # Progress: not printing each model individually
    # swallow-ok: an unreadable store is reported by the caller's own mount/store check
    done < <(find -L "$LLAMA_MODEL_DIR" -name '*.gguf' 2>/dev/null | sort)

    if (( num == 0 ))
    then
        __tac_info "Result" "[No models found in $LLAMA_MODEL_DIR]" "$C_Warning"
        rm -f "$tmpconf"
        return 1
    fi

    __tac_info "Found" "${num} models" "$C_Success"

    # --dry-run: report what a real scan WOULD do and leave every byte untouched — no
    # registry write, no remap, no archive moves, no renumber.  The diff keys on the
    # `file` column (col 3, the row's identity), never the row number, which renumbering
    # makes meaningless across the two files.
    if (( _scan_dry_run == 1 ))
    then
        local _dry_old _dry_new _add_n=0 _del_n=0 _keep_n=0 _dry_line
        _dry_old=$(mktemp) || { rm -f "$tmpconf"; return 1; }
        _dry_new=$(mktemp) || { rm -f "$tmpconf" "$_dry_old"; return 1; }
        if [[ -f "$LLM_REGISTRY" ]]
        then
            awk -F'|' '$1 != "#" && NF > 2 {print $3 "\t" $2}' "$LLM_REGISTRY" | sort > "$_dry_old"
        fi
        awk -F'|' '$1 != "#" && NF > 2 {print $3 "\t" $2}' "$tmpconf" | sort > "$_dry_new"
        _add_n=$(comm -13 "$_dry_old" "$_dry_new" | wc -l)
        _del_n=$(comm -23 "$_dry_old" "$_dry_new" | wc -l)
        _keep_n=$(comm -12 "$_dry_old" "$_dry_new" | wc -l)
        __tac_info "Dry-run" "[+${_add_n} new  -${_del_n} removed  ${_keep_n} kept — nothing written]" "$C_Highlight"
        local _shown=0
        while IFS=$'\t' read -r _dry_line
        do
            (( _shown >= 15 )) && { __tac_info "Dry-run" "[... more additions omitted]" "$C_Dim"; break; }
            __tac_info "Dry-run" "[+ ${_dry_line#*$'\t'} (${_dry_line%%$'\t'*})]" "$C_Success"
            ((++_shown))
        done < <(comm -13 "$_dry_old" "$_dry_new")
        _shown=0
        while IFS=$'\t' read -r _dry_line
        do
            (( _shown >= 15 )) && { __tac_info "Dry-run" "[... more removals omitted]" "$C_Dim"; break; }
            __tac_info "Dry-run" "[- ${_dry_line#*$'\t'} (${_dry_line%%$'\t'*})]" "$C_Warning"
            ((++_shown))
        done < <(comm -23 "$_dry_old" "$_dry_new")
        __tac_info "Dry-run" "[quant-guide archive enforcement not previewed — a real scan may still move discouraged quants]" "$C_Dim"
        rm -f "$tmpconf" "$_dry_old" "$_dry_new"
        [[ -n "$old_registry_snapshot" ]] && rm -f "$old_registry_snapshot"
        return 0
    fi

    # Safety: never replace the registry with an empty or header-only file.
    # A failed scan (disk full, I/O error, drive unmounted mid-scan) can
    # produce a tmpconf with only the header line.  Require ≥ 2 lines
    # (header + at least 1 data row) before overwriting the registry.
    if [[ -s "$tmpconf" ]] && [[ "$(wc -l < "$tmpconf")" -ge 2 ]]
    then
        mv "$tmpconf" "$LLM_REGISTRY"
    else
        __tac_info "Registry" "[Refusing to overwrite with $(wc -l < "$tmpconf") lines — keeping existing registry]" "$C_Error"
        rm -f "$tmpconf"
        if [[ -n "$old_registry_snapshot" ]]
        then
            rm -f "$old_registry_snapshot"
        fi
        return 1
    fi
    if [[ -n "$old_registry_snapshot" ]]
    then
        # Carry the tuning columns from the pre-scan snapshot onto the freshly scanned
        # rows.  This is NOT cosmetic: a remap that fails (or no-ops on a schema it does
        # not recognise) leaves every model with blank ctx/tps/bench values.  `|| true`
        # used to hide exactly that (card e0579318).  Retry once, then NAME the failure;
        # the registry is already written, so aborting the scan now would discard it.
        # (if/then, not `&& break`: a false test in `A && B` returns non-zero and errexit
        # reads it as a failed step.)
        local _remap_rc=0 _remap_try
        for _remap_try in 1 2; do
            _remap_rc=0
            __llm_autotune_profiles_remap_by_registry "$old_registry_snapshot" "$LLM_REGISTRY" >/dev/null 2>&1 || _remap_rc=$?
            if (( _remap_rc == 0 )); then break; fi
        done
        if (( _remap_rc != 0 )); then
            __tac_info "Registry" "[tuning-column remap failed after 2 attempts (rc=${_remap_rc}) — the scanned rows keep the scan's values, not the previous tuning]" "$C_Warning"
        fi
        rm -f "$old_registry_snapshot"
    fi
    __tac_info "Registry" "[${num} models written to $LLM_REGISTRY]" "$C_Success"
    # swallow-ok: best-effort registry sync: the caller reports its own result and this must not fail it
    __llm_registry_sync_state >/dev/null 2>&1 || true

    if [[ -f "$QUANT_GUIDE" ]]
    then
        local active_file
        active_file=$(cat "$ACTIVE_LLM_FILE" 2>/dev/null)
        local archived=0
        local to_archive=()
        local _qnum _qname _qfile _qsize _qqcache _qarch _qgpu _qgguf _qctx _qthr _qb _qub _qp _qfit _qbe _qmm _qfa _qtps _qautotuned _qdefault _qactive
        while IFS='|' read -r _qnum _qname _qfile _qsize _qqcache _qarch _qgpu _qgguf _qctx _qthr _qb _qub _qp _qfit _qbe _qmm _qfa _qtps _qautotuned _qdefault _qactive
        do
            [[ "$_qnum" == "#"* || -z "$_qname" ]] && continue
            [[ "$_qfile" == "$active_file" ]] && continue
            local _qrating=""
            local _r _pat _d
            while IFS='|' read -r _r _pat _d
            do
                [[ -z "$_pat" || "$_r" == "#"* ]] && continue
                if [[ "${_qfile^^}" == *"${_pat^^}"* ]]
                then
                    _qrating="$_r"
                    break
                fi
            done < "$QUANT_GUIDE"
            if [[ "$_qrating" == "discouraged" ]]
            then
                to_archive+=("${_qnum}|${_qfile}|${_qqcache}")
            fi
        done < "$LLM_REGISTRY"

        local _ae
        for _ae in "${to_archive[@]}"
        do
            local _anum _aname _aqunt
            IFS='|' read -r _anum _aname _aqunt <<< "$_ae"
            local src="$LLAMA_MODEL_DIR/$_aname"
            if [[ -f "$src" ]]
            then
                mkdir -p "$LLAMA_ARCHIVE_DIR"
                if mv "$src" "$LLAMA_ARCHIVE_DIR/"
                then
                    __tac_info "Archived" "#${_anum} ${_aname} (${_aqunt} - discouraged)" "$C_Warning"
                    ((++archived))
                fi
            fi
        done

        if (( archived > 0 ))
        then
            __tac_info "Enforcement" "[$archived discouraged model(s) moved to archive]" "$C_Warning"
            # Use a per-run temp file (not .tmp which is shared with the
            # initial scan write and with __llm_registry_sync_state).
            # An interrupted renumber pass must never leave a half-built
            # registry behind; the original models.conf stays intact
            # until the final mv.
            local clean_tmp="${LLM_REGISTRY}.renum.$$"
            local new_num=0
            # The ONE header definition (01-constants), not another literal copy.
            echo "$LLM_REGISTRY_HEADER" > "$clean_tmp"
            local _cline
            while IFS= read -r _cline
            do
                [[ "$_cline" == "#"* || -z "$_cline" ]] && continue
                local _cfile
                _cfile=$(cut -d'|' -f3 <<< "$_cline")
                [[ -f "$LLAMA_MODEL_DIR/$_cfile" ]] || continue
                ((++new_num))
                echo "${new_num}|$(cut -d'|' -f2- <<< "$_cline")" >> "$clean_tmp"
            done < "$LLM_REGISTRY"
            if [[ -s "$clean_tmp" ]] && [[ "$(wc -l < "$clean_tmp")" -ge 2 ]]
            then
                mv "$clean_tmp" "$LLM_REGISTRY"
            else
                __tac_info "Registry" "[Refusing to renumber — output has $(wc -l < "$clean_tmp") lines, keeping existing registry]" "$C_Error"
                rm -f "$clean_tmp"
            fi
            __tac_info "Registry" "[Renumbered - ${new_num} models remain]" "$C_Success"
        fi
    fi

    # A second copy of the same weights is two rows, two tuning records and two full
    # copies on disk.  Runs after the quant-guide archive pass so a row it just moved
    # out of the store is not offered again.
    __model_scan_duplicates

    __model_list
}

# ---------------------------------------------------------------------------
# __model_duplicate_witness
# @description Cheap content identity for a GGUF: "<bytes>:<sha256 of head+tail>".
# @param $1  absolute path to the file
# @returns 0 always; prints nothing when the file cannot be read.
#
# A full-file hash of a 30 GB model is minutes of I/O on every scan, so identity is
# size plus the first and last 8 MiB.  The head carries the GGUF header (name, arch,
# tensor table) and the tail carries the last tensor, so two files that agree on size
# and on both ends are the same download.  Measured 2026-11-16: the two Qwen3.8 copies
# and the two mona copies each matched on size and on this witness.
# ---------------------------------------------------------------------------
function __model_duplicate_witness() {
    local f="$1"
    [[ -f "$f" ]] || return 0
    local bytes
    # swallow-ok: an unstattable file yields no witness, so it is never called a duplicate
    bytes=$(stat --format=%s -- "$f" 2>/dev/null) || return 0
    [[ -n "$bytes" ]] || return 0
    local digest
    # swallow-ok: a read error yields no witness, which keeps the file out of the comparison
    digest=$({ head -c 8388608 -- "$f"; tail -c 8388608 -- "$f"; } 2>/dev/null | sha256sum | cut -d' ' -f1)
    [[ -n "$digest" ]] || return 0
    printf '%s:%s\n' "$bytes" "$digest"
}

# ---------------------------------------------------------------------------
# __model_duplicate_file_in_lane
# @description True when an enabled llama-* unit names this file in its ExecStart.
# @param $1  the registry's file column (relative to the store)
# @returns 0 when a lane names it, 1 otherwise.
# ---------------------------------------------------------------------------
function __model_duplicate_file_in_lane() {
    local file="$1" _unit _units
    # swallow-ok: a box without a systemd user manager has no lanes, which is the answer
    command -v systemctl >/dev/null 2>&1 || return 1
    # swallow-ok: no user manager or no llama units lists nothing, and "no lane names it" is the safe answer
    _units=$(systemctl --user list-unit-files 'llama-*.service' --no-legend --plain 2>/dev/null | awk '{print $1}')
    [[ -n "$_units" ]] || return 1
    while IFS= read -r _unit
    do
        [[ -n "$_unit" ]] || continue
        # swallow-ok: a unit that cannot be read names no file, which is the safe answer here
        if systemctl --user cat "$_unit" 2>/dev/null | grep -Fq -- "$file"
        then
            return 0
        fi
    done <<< "$_units"
    return 1
}

# ---------------------------------------------------------------------------
# __model_duplicate_delete
# @description Ask, then delete one duplicate copy and its registry row.
# @param $1  the registry's file column (relative to the store)
# @returns 0 only when the file was removed; 1 when it was kept.
#
# Takes the FILE, not a row number: an earlier deletion in the same scan renumbers the
# registry, so a number captured when the group was printed can name a different model
# by the time the question is asked.  The guards are the ones `model delete` applies
# (default, active) plus the serving-lane check, because a lane whose ExecStart names
# this copy would fail to start once the file is gone.
# ---------------------------------------------------------------------------
function __model_duplicate_delete() {
    local file="$1"
    local num
    num=$(__llm_registry_row_for_file "$file")
    if [[ -z "$num" ]]
    then
        __tac_info "Duplicate" "[${file} is no longer in the registry — skipped]" "$C_Warning"
        return 1
    fi
    local _def_file=""
    # swallow-ok: no default configured reads as empty, which is the "not the default" answer
    _def_file=$(__llm_default_file 2>/dev/null || true)
    if [[ -n "$_def_file" && "$file" == "$_def_file" ]]
    then
        __tac_info "Duplicate" "[#${num} is the default model — kept]" "$C_Warning"
        return 1
    fi
    local _active_file=""
    # swallow-ok: no active pointer means no model is recorded as serving
    _active_file=$(cat "$ACTIVE_LLM_FILE" 2>/dev/null || true)
    if [[ -n "$_active_file" && "$file" == "$_active_file" ]]
    then
        __tac_info "Duplicate" "[#${num} is the active model — kept]" "$C_Warning"
        return 1
    fi
    if __model_duplicate_file_in_lane "$file"
    then
        __tac_info "Duplicate" "[#${num} is named by a serving lane — kept]" "$C_Warning"
        return 1
    fi
    if [[ ! -t 0 ]]
    then
        __tac_info "Duplicate" "[no terminal to ask on — kept; run: model delete ${num}]" "$C_Warning"
        return 1
    fi
    local confirm
    read -r -p "${C_Warning}Delete the older copy #${num} (${file})? [y/N]: ${C_Reset}" confirm
    if [[ "${confirm,,}" != "y" ]]
    then
        __tac_info "Duplicate" "[kept — run: model delete ${num}]" "$C_Dim"
        return 1
    fi
    local -a _files=()
    mapfile -t _files < <(__model_row_files "$LLAMA_MODEL_DIR" "$file")
    if (( ${#_files[@]} == 0 ))
    then
        __tac_info "Duplicate" "[no file on disk for #${num} — the next scan drops the row]" "$C_Warning"
        return 1
    fi
    if ! rm -f "${_files[@]}"
    then
        __tac_info "Duplicate" "[DELETE FAILED — permission denied]" "$C_Error"
        return 1
    fi
    local remaining
    remaining=$(__renumber_registry "$num")
    __tac_info "Duplicate" "[#${num} deleted — ${remaining} models remain]" "$C_Success"
    return 0
}

# ---------------------------------------------------------------------------
# __model_scan_duplicates
# @description Offer to remove a second copy of the same weights after a scan.
# @returns 0 always — a duplicate is a finding, never a scan failure.
#
# The scan keys a row on the file PATH, so a model downloaded twice into the same
# directory (`X.gguf` and `X (1).gguf`) becomes two rows with the same display name,
# two independent autotune records and two full copies on disk.  Measured 2026-11-16:
# rows 9/10 (29.8 GB each) and 15/16 (2.8 GB each) were byte-identical pairs, ~30 GB of
# duplicate storage, and in both pairs the certified tuning sat on the older `(1)` copy.
# The newest copy by mtime is kept; each older copy is offered for deletion.
# ---------------------------------------------------------------------------
function __model_scan_duplicates() {
    [[ -f "$LLM_REGISTRY" ]] || return 0

    # Prefilter on the registry's rounded size column: only a size shared by two rows can
    # be a duplicate, and the witness below settles it.  A curated name is NOT part of the
    # key — two copies share the GGUF's `general.name`, which is exactly what makes them
    # look alike, and a renamed row would otherwise escape the check.
    local _cands
    _cands=$(awk -F'|' '
        $1 ~ /^[0-9]+$/ && $4 != "" { count[$4]++; rows[$4] = rows[$4] $1 "|" $3 "\n" }
        END { for (s in count) if (count[s] > 1) printf "%s", rows[s] }
    ' "$LLM_REGISTRY")
    [[ -n "$_cands" ]] || return 0

    local _work
    _work=$(mktemp "${LLM_REGISTRY}.dup.XXXXXX") || return 0
    local _num _file _witness _mtime
    while IFS='|' read -r _num _file
    do
        [[ -n "$_file" ]] || continue
        _witness=$(__model_duplicate_witness "$LLAMA_MODEL_DIR/$_file")
        [[ -n "$_witness" ]] || continue
        # swallow-ok: an unstattable candidate is skipped rather than ordered by a guess
        _mtime=$(stat --format=%Y -- "$LLAMA_MODEL_DIR/$_file" 2>/dev/null) || continue
        printf '%s|%s|%s|%s\n' "$_witness" "$_mtime" "$_num" "$_file" >> "$_work"
    done <<< "$_cands"

    local _groups
    _groups=$(cut -d'|' -f1 "$_work" | sort | uniq -d)
    if [[ -z "$_groups" ]]
    then
        rm -f "$_work"
        return 0
    fi

    # The loops read from their OWN descriptors (4 and 5), not stdin.  A `<<<` on the
    # loop would repoint fd 0 at the here-string, so the prompt inside
    # __model_duplicate_delete would see a redirected stdin and never ask — measured
    # 2026-11-16: the pty harness printed "no terminal to ask on" for that exact reason.
    local _removed=0 _w _rows _r _r_mtime _r_num _r_file _first
    while IFS= read -r _w <&4
    do
        [[ -n "$_w" ]] || continue
        _rows=$(awk -F'|' -v w="$_w" '$1 == w' "$_work" | sort -t'|' -k2,2nr)
        _first=1
        while IFS='|' read -r _r _r_mtime _r_num _r_file <&5
        do
            [[ -n "$_r_file" ]] || continue
            if (( _first ))
            then
                _first=0
                __tac_info "Duplicate" "[#${_r_num} ${_r_file} — keeping this copy (newest)]" "$C_Warning"
                __tac_info "File" "$(date -d "@${_r_mtime}" '+%Y-%m-%d %H:%M')" "$C_Dim"
                continue
            fi
            __tac_info "Duplicate" "[#${_r_num} ${_r_file} — older copy]" "$C_Warning"
            __tac_info "File" "$(date -d "@${_r_mtime}" '+%Y-%m-%d %H:%M')" "$C_Dim"
            if __model_duplicate_delete "$_r_file"
            then
                ((++_removed))
            else
                __tac_info "Duplicate" \
                    "[kept — resolve by hand: model delete $(__llm_registry_row_for_file "$_r_file")]" \
                    "$C_Warning"
            fi
        done 5<<< "$_rows"
    done 4<<< "$_groups"
    rm -f "$_work"

    if (( _removed > 0 ))
    then
        __tac_info "Duplicate" "[${_removed} older copy/copies removed]" "$C_Success"
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __model_launch_sampler_flags <registry file value> — the row's anti-repetition
# flags (BENCH-SAMPLER-001), one argv word per line; empty when the row carries no
# policy, in which case llama.cpp's own default applies and nothing was chosen here.
#
# Keyed on the row's `file` column, which 11a:225 matches EXACTLY and which is relative
# to LLAMA_MODEL_DIR.  A basename matched no row, so this path launched with no
# --repeat-penalty while the row advertised 1.1/256 (measured 2026-12-08 — the same
# defect as autotune-model.sh v191, in the other half of the pair).
# ---------------------------------------------------------------------------
function __model_launch_sampler_flags() {
    local _row_file="${1:-}" _rp _rln
    [[ -n "$_row_file" ]] || return 0
    _rp=$(__llm_registry_field "$_row_file" repeat_penalty)
    _rln=$(__llm_registry_field "$_row_file" repeat_last_n)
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

# ---------------------------------------------------------------------------
# __model_list_ctx <tokens> — a context window in the unit a reader can hold in their
# head: 1048576 -> 1.0M, 262144 -> 256k, 8192 -> 8k.  The registry stores the exact
# count; a seven-digit number beside another seven-digit number is where "GGUF 1048576
# CTX 1048576" used to read as one field printed twice.
# @returns the humanised value on stdout (non-numeric input is echoed unchanged).
# ---------------------------------------------------------------------------
function __model_list_ctx() {
    local _v="${1:-}"
    if [[ ! "$_v" =~ ^[0-9]+$ ]]
    then
        printf '%s\n' "${_v:--}"
        return 0
    fi
    if (( _v >= 1048576 ))
    then
        printf '%d.%dM\n' $(( _v / 1048576 )) $(( (_v % 1048576) * 10 / 1048576 ))
    elif (( _v >= 1024 ))
    then
        printf '%dk\n' $(( _v / 1024 ))
    else
        printf '%s\n' "$_v"
    fi
}

# ---------------------------------------------------------------------------
# __model_eval_artefact_path <registry-file> <kind> — path to a row's latest
# capability-eval artefact (`outcomes`, `contract`, or `perf`), or nothing on
# stdout.  Tries the exact per-file name first; if a rescan renamed or
# re-pathed the file, scans evals/latest/*.<kind>.json for a matching recorded
# model id (case-insensitive basename or .gguf-stripped stem).
# @returns 0 always; prints the artefact path when one is found.
# ---------------------------------------------------------------------------
function __model_eval_artefact_path() {
    local _file="${1:-}" _kind="${2:-outcomes}"
    [[ -n "$_file" ]] || return 0
    local _dir="${LLM_STATE_DIR:-$HOME/.llm}/evals/latest"
    local _safe="${_file//[^A-Za-z0-9._-]/_}"
    local _p="${_dir}/${_safe}.${_kind}.json"
    if [[ -f "$_p" ]]
    then
        printf '%s\n' "$_p"
        return 0
    fi
    local _want="${_file##*/}"
    local _want_lc="${_want,,}"
    local _want_stem_lc="${_want_lc%.gguf}"
    local _jq_field='.model // empty'
    [[ "$_kind" == "perf" ]] && _jq_field='.manifest.model_id // .model // empty'
    local _cand _mid _mid_base _mid_lc _mid_stem_lc
    for _cand in "$_dir"/*."$_kind".json
    do
        [[ -f "$_cand" ]] || continue
        if [[ "$_kind" == "perf" ]]
        then
            # swallow-ok: an unreadable perf artefact cannot vouch for an identity
            _mid=$(jq -r "$_jq_field" "$_cand" 2>/dev/null) || continue
        else
            # swallow-ok: an unreadable artefact cannot vouch for an identity
            _mid=$(jq -r "$_jq_field" "$_cand" 2>/dev/null) || continue
        fi
        _mid_base="${_mid##*/}"
        _mid_lc="${_mid_base,,}"
        _mid_stem_lc="${_mid_lc%.gguf}"
        if [[ -n "$_mid_lc" && ( "$_mid_lc" == "$_want_lc" || "$_mid_stem_lc" == "$_want_stem_lc" ) ]]
        then
            printf '%s\n' "$_cand"
            return 0
        fi
    done
    return 0
}

# ---------------------------------------------------------------------------
# __model_eval_outcomes_path <registry-file> — path to the row's latest
# outcomes artefact, or nothing on stdout.
# @returns 0 always; prints the artefact path when one is found.
# ---------------------------------------------------------------------------
function __model_eval_outcomes_path() {
    __model_eval_artefact_path "${1:-}" outcomes
}

# ---------------------------------------------------------------------------
# __model_list_eval_accuracy <registry-file> — the held-out correctness accuracy
# the last `model bench` capability eval recorded for this row, as a 0..1
# fraction on stdout (empty when the row was never evaluated).
# @returns 0 always; an absent/unreadable artefact prints nothing.
# ---------------------------------------------------------------------------
function __model_list_eval_accuracy() {
    local _p
    _p=$(__model_eval_artefact_path "$1" outcomes)
    [[ -n "$_p" && -f "$_p" ]] || return 0
    # swallow-ok: an unreadable artefact shows no rating; the listing must not fail on it
    jq -r '.summary.accuracy // empty' "$_p" 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# __model_list_eval_cell <registry-file> — compact multi-axis capability cell
# for `model list` (`<pct>% <ok>/<cases>[ <inv>inv][ <abs>abs] · c<pass>/<n>`),
# or `-` when neither outcomes nor contract artefacts exist.
# @returns 0 always.
# ---------------------------------------------------------------------------
function __model_list_eval_cell() {
    local _file="${1:-}" _out_p="" _con_p="" _out_s="" _con_s=""
    _out_p=$(__model_eval_artefact_path "$_file" outcomes)
    _con_p=$(__model_eval_artefact_path "$_file" contract)
    if [[ -n "$_out_p" && -f "$_out_p" ]]
    then
        local _out_filter _out_row
        _out_filter='[(.summary.accuracy // "-"), (.summary.counts.correct // "-"), '
        _out_filter+='(.summary.counts.abstain // 0), (.summary.counts.invalid // 0), '
        _out_filter+='(.summary.cases // "-")] | @tsv'
        # swallow-ok: an unreadable outcomes artefact omits outcome rating in model list
        _out_row=$(jq -r "$_out_filter" "$_out_p" 2>/dev/null) || _out_row=""
        if [[ -n "$_out_row" ]]
        then
            local _acc _ok _abs _inv _cases
            IFS=$'\t' read -r _acc _ok _abs _inv _cases <<< "$_out_row"
            if [[ "$_acc" =~ ^[0-9]+([.][0-9]+)?$ ]]
            then
                local _pct
                _pct=$(awk -v a="$_acc" 'BEGIN{printf "%d%%", a*100+0.5}')
                if [[ "$_ok" =~ ^[0-9]+$ && "$_cases" =~ ^[0-9]+$ ]]
                then
                    _out_s="${_pct} ${_ok}/${_cases}"
                else
                    _out_s="$_pct"
                fi
                [[ "$_inv" =~ ^[0-9]+$ ]] && (( _inv > 0 )) && _out_s+=" ${_inv}inv"
                [[ "$_abs" =~ ^[0-9]+$ ]] && (( _abs > 0 )) && _out_s+=" ${_abs}abs"
            fi
        fi
    fi
    if [[ -n "$_con_p" && -f "$_con_p" ]]
    then
        local _con_filter _con_row
        _con_filter='[to_entries[] | select(.key != "model" and .key != "policy"'
        _con_filter+=' and (.value | type == "object")'
        _con_filter+=' and (.value.passed | type == "number")'
        _con_filter+=' and (.value.probes | type == "number")) | .value]'
        _con_filter+=' | if length > 0 then [([.[].passed] | add), ([.[].probes] | add)] | @tsv'
        _con_filter+=' else empty end'
        # swallow-ok: an unreadable contract artefact omits contract ratio in model list
        _con_row=$(jq -r "$_con_filter" "$_con_p" 2>/dev/null) || _con_row=""
        if [[ -n "$_con_row" ]]
        then
            local _cp _cn
            IFS=$'\t' read -r _cp _cn <<< "$_con_row"
            if [[ "$_cp" =~ ^[0-9]+$ && "$_cn" =~ ^[0-9]+$ ]] && (( _cn > 0 ))
            then
                _con_s="c${_cp}/${_cn}"
            fi
        fi
    fi
    if [[ -n "$_out_s" && -n "$_con_s" ]]
    then
        printf '%s · %s\n' "$_out_s" "$_con_s"
    elif [[ -n "$_out_s" ]]
    then
        printf '%s\n' "$_out_s"
    elif [[ -n "$_con_s" ]]
    then
        printf '%s\n' "$_con_s"
    else
        printf '%s\n' "-"
    fi
}

# ---------------------------------------------------------------------------
# __model_list
# @description Display the numbered registry with active/default markers and drive usage.
# @returns 0 on success, 1 if the registry does not exist.
# ---------------------------------------------------------------------------
function __model_list() {
    local output_mode="human"
    case "${1:-}" in
        --json) output_mode="json" ;;
        --plain) output_mode="plain" ;;
        *) ;;
    esac

    if [[ ! -f "$LLM_REGISTRY" ]]
    then
        if [[ "$output_mode" == "json" ]]
        then
            printf '{"error":"Registry not found","registry":"%s"}\n' "$LLM_REGISTRY"
        else
            __tac_info "Registry" "[Not found - run 'model scan' first]" "$C_Warning"
        fi
        return 1
    fi

    # swallow-ok: best-effort registry sync: the listing reports its own result and this must not fail it
    __llm_registry_sync_state >/dev/null 2>&1 || true

    # (The active model is flagged by __llm_registry_sync_state above, by FILE name.  This
    # function used to read the pointer into an `active_num` local that nothing used.)
    local default_file=""
    # swallow-ok: an empty result leaves default_set at 0, which the doctor reports
    default_file=$(__llm_default_file 2>/dev/null || true)

    if [[ "$output_mode" == "json" ]]
    then
        printf '{\n  "models": [\n'
        local first=1
        while IFS='|' read -r num name file size quant_cache arch gpu_layers gguf_ctx ctx threads batch ubatch parallel fit_target_mb backend mmap_mode flash_attn tps autotuned is_default in_vram _prefill_tps _p2_ctx _p2_batch _p2_ubatch _p2_tps _p2_prefill _spec_type _spec_draft_model _spec_draft_n_max _spec_draft_ngl _spec_draft_device _spec_accept_len _workload _ttft_ms _bench_ctx _bench_max_chunks _bench_avg_prompt_tokens _repeat_penalty _repeat_last_n _meas_load _meas_n _meas_spread meas_drift meas_state _ctx_policy
        do
            [[ "$num" == "#" || -z "$num" ]] && continue
            local quant_rating="unknown"
            quant_rating=$(__llm_quant_rating "$file")
            local _eval_acc=""
            _eval_acc=$(__model_list_eval_accuracy "$file")
            [[ "$_eval_acc" =~ ^[0-9]+([.][0-9]+)?$ ]] || _eval_acc="null"
            local is_active="false"
            local is_default_json="false"
            [[ "${in_vram:-no}" == "yes" ]] && is_active="true"
            [[ "${is_default:-no}" == "yes" ]] && is_default_json="true"
            (( first )) || printf ',\n'
            printf '    {"num":%s,"name":"%s","file":"%s","size":"%s","quant_cache":"%s","arch":"%s",\
"gpu_layers":%s,"gguf_ctx":"%s","ctx":%s,"threads":%s,"batch":%s,"ubatch":%s,"parallel":%s,"fit":%s,"backend":"%s","mmap_mode":"%s","flash_attn":"%s","tps":"%s","autotuned":"%s","quant_rating":"%s","active":%s,"default":%s,"meas_state":"%s","meas_drift_pct":"%s","eval_accuracy":%s}' \
                "$num" "$(__llm_json_escape "$name")" "$(__llm_json_escape "$file")" "$size" "$(__llm_json_escape "$quant_cache")" \
                "$(__llm_json_escape "$arch")" "$gpu_layers" "$(__llm_json_escape "${gguf_ctx:--}")" "$ctx" "$threads" "$batch" "$ubatch" "$parallel" "$fit_target_mb" \
                "$(__llm_json_escape "$backend")" "$(__llm_json_escape "${mmap_mode:-auto}")" "$(__llm_json_escape "${flash_attn:-on}")" "$(__llm_json_escape "${tps:--}")" "$(__llm_json_escape "${autotuned:-no}")" "$(__llm_json_escape "$quant_rating")" "$is_active" "$is_default_json" "$(__llm_json_escape "${meas_state:--}")" "$(__llm_json_escape "${meas_drift:--}")" "$_eval_acc"
            first=0
        done < "$LLM_REGISTRY"
        printf '\n  ],\n'
        local d_used_bytes d_total_bytes d_avail_bytes d_pct_n
        d_used_bytes=$(df -B1 --output=used "$LLAMA_DRIVE_ROOT" 2>/dev/null | awk 'NR==2{print $1+0}')
        d_used_bytes=${d_used_bytes:-0}
        d_total_bytes=$LLAMA_DRIVE_SIZE
        d_avail_bytes=$(( d_total_bytes - d_used_bytes ))
        (( d_avail_bytes < 0 )) && d_avail_bytes=0
        d_pct_n=$(( d_total_bytes > 0 ? d_used_bytes * 100 / d_total_bytes : 0 ))
        printf '  "drive": {"used_gb":%d,"total_gb":%d,"avail_gb":%d,"pct":%d}\n}' \
            "$((d_used_bytes / 1024 / 1024 / 1024))" "$((d_total_bytes / 1024 / 1024 / 1024))" \
            "$((d_avail_bytes / 1024 / 1024 / 1024))" "$d_pct_n"
        return 0
    fi

    if [[ "$output_mode" == "plain" ]]
    then
        while IFS='|' read -r num name file size quant_cache arch gpu_layers gguf_ctx ctx threads batch ubatch parallel fit_target_mb backend mmap_mode flash_attn tps autotuned is_default in_vram _prefill_tps _p2_ctx _p2_batch _p2_ubatch _p2_tps _p2_prefill _spec_type _spec_draft_model _spec_draft_n_max _spec_draft_ngl _spec_draft_device _spec_accept_len _workload _ttft_ms _bench_ctx _bench_max_chunks _bench_avg_prompt_tokens _repeat_penalty _repeat_last_n _meas_load _meas_n _meas_spread meas_drift meas_state _ctx_policy
        do
            [[ "$num" == "#" || -z "$num" ]] && continue
            local status="idle"
            [[ "${in_vram:-no}" == "yes" ]] && status="active"
            [[ "${is_default:-no}" == "yes" ]] && status="default"
            printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' \
                "$num" "$name" "$file" "$size" "$quant_cache" "$arch" "$gpu_layers" "${gguf_ctx:--}" "$ctx" "$threads" "$batch" "$ubatch" "$parallel" "$fit_target_mb" "$backend" "${mmap_mode:-auto}" "${flash_attn:-on}" "${tps:--}" "${autotuned:-no}" "$status" "${meas_state:--}" "${meas_drift:--}"
        done < "$LLM_REGISTRY"
        return 0
    fi

    # Human-readable output — one line per model.  The rows are rendered FIRST and the
    # column widths come from them, so every header sits over its own column and the
    # rule matches the table exactly: a fixed spec made the rule wider than the header
    # and pushed long model names off theirs (measured 2026-12-08).  Every column this
    # drops (arch, backend, flash-attn, sampler, sample count/spread, the P2 profile)
    # stays in --json, --plain and `model info N`.
    local -a _r_mark=() _r_num=() _r_name=() _r_size=() _r_tps=() _r_verd=()
    local -a _r_ctx=() _r_gguf=() _r_tuned=() _r_off=() _r_quant=() _r_eval=() _r_color=()
    local _w_name=5 _w_size=4 _w_tps=5 _w_verd=7 _w_ctx=3 _w_gguf=4 _w_tuned=5 _w_off=3 _w_quant=5 _w_eval=4

    # Fields this view reads, then the ones it binds for position only (underscored, so
    # SC2034 stays quiet and a reader can see which columns this table does not show).
    # `file` is read, not skipped: it is the store-relative name the header's path resolves.
    local num name file size quant_cache _arch gpu_layers gguf_ctx ctx _threads _batch _ubatch _parallel _fit_target_mb _backend _mmap_mode _flash_attn tps autotuned is_default in_vram _prefill_tps _p2_ctx _p2_batch _p2_ubatch _p2_tps _p2_prefill _spec_type _spec_draft_model _spec_draft_n_max _spec_draft_ngl _spec_draft_device _spec_accept_len _workload _ttft_ms _bench_ctx _bench_max_chunks _bench_avg_prompt_tokens _repeat_penalty _repeat_last_n _meas_load _meas_n _meas_spread meas_drift _meas_state _ctx_policy
    while IFS='|' read -r num name file size quant_cache _arch gpu_layers gguf_ctx ctx _threads _batch _ubatch _parallel _fit_target_mb _backend _mmap_mode _flash_attn tps autotuned is_default in_vram _prefill_tps _p2_ctx _p2_batch _p2_ubatch _p2_tps _p2_prefill _spec_type _spec_draft_model _spec_draft_n_max _spec_draft_ngl _spec_draft_device _spec_accept_len _workload _ttft_ms _bench_ctx _bench_max_chunks _bench_avg_prompt_tokens _repeat_penalty _repeat_last_n _meas_load _meas_n _meas_spread meas_drift _meas_state _ctx_policy
    do
        [[ "$num" == "#" || -z "$num" ]] && continue
        local marker="  "
        local color=""
        if [[ "${in_vram:-no}" == "yes" ]]
        then
            marker="> "
            color="$C_Success"
        elif [[ "${is_default:-no}" == "yes" ]]
        then
            marker="* "
            color="$C_Highlight"
        fi
        # A 0 or an empty tps is "never measured", not "0 tokens per second".
        local _tps_disp="-"
        [[ -n "$tps" && "$tps" != "0" ]] && _tps_disp="$tps"
        # The stamped verdict, in the word the reader needs.  `unrated` covers the rows
        # autotuned before the registry carried a state column (v64) — they have a figure
        # and no verdict, which is not the same as `untuned`.
        local _verdict_disp
        case "${_meas_state:-}" in
            certified|indicative|unacceptable) _verdict_disp="$_meas_state" ;;
            *) if [[ "${autotuned:-no}" == "yes" ]]
               then _verdict_disp="unrated"
               else _verdict_disp="untuned"
               fi ;;
        esac
        # A drift past the 25% hazard bound is the CAUSE of an indicative stamp, so it
        # travels in the verdict.  A bare "DRIFT 59.2%" column left the reader to infer
        # both what disagreed and what it cost; one phrase answers both, and a row with
        # no drift to report no longer prints a dash.
        if [[ "$meas_drift" =~ ^[0-9]+([.][0-9]+)?$ ]] \
            && awk -v d="$meas_drift" 'BEGIN{exit !(d+0 > 25)}'
        then
            _verdict_disp+="$(printf ' (drift %.1f%%)' "$meas_drift")"
        fi
        # CTX is the window the autotune certified; GGUF is the file's own estimate of
        # its maximum, its own column and ALWAYS shown (v173): "tuned below the file's
        # ceiling" must be visible at a glance, not only when the two happen to differ.
        local _ctx_disp _gguf_disp
        _ctx_disp=$(__model_list_ctx "$ctx")
        _gguf_disp="-"
        [[ -n "$gguf_ctx" ]] && _gguf_disp=$(__model_list_ctx "$gguf_ctx")
        local _tuned_disp="${autotuned:-no}"
        # 999 is the registry's "every layer" sentinel (LLAMA_GPU_LAYERS=999); a reader
        # cannot act on the number, and a partial offload is the fact worth seeing.
        local _offload_disp="-"
        if [[ "$gpu_layers" =~ ^[0-9]+$ ]]
        then
            if (( gpu_layers >= 999 ))
            then _offload_disp="all"
            else _offload_disp="$gpu_layers"
            fi
        fi
        # "Q8_K/q8_0/q8_0" is weights, then the K and V cache types — three facts behind
        # three slashes, which reads as one value.  Separate the weights with a middot
        # and leave K/V as the pair they are.
        local _quant_disp="${quant_cache}"
        if [[ "$quant_cache" == */* ]]
        then
            _quant_disp="${quant_cache%%/*} · ${quant_cache#*/}"
        fi
        # EVAL is a compact multi-axis capability cell (outcomes accuracy + ok/cases
        # + inv/abs flags, and contract pass ratio), '-' when never evaluated —
        # a missing rating must not read as a zero.
        local _eval_disp
        _eval_disp=$(__model_list_eval_cell "$_file")
        [[ -n "$_eval_disp" ]] || _eval_disp="-"
        _r_mark+=("$marker"); _r_num+=("$num"); _r_name+=("$name")
        _r_size+=("$size"); _r_tps+=("$_tps_disp"); _r_verd+=("$_verdict_disp")
        _r_ctx+=("$_ctx_disp"); _r_gguf+=("$_gguf_disp"); _r_tuned+=("$_tuned_disp")
        _r_off+=("$_offload_disp"); _r_quant+=("$_quant_disp"); _r_eval+=("$_eval_disp")
        _r_color+=("$color")
        (( ${#name} > _w_name )) && _w_name=${#name}
        (( ${#size} > _w_size )) && _w_size=${#size}
        (( ${#_tps_disp} > _w_tps )) && _w_tps=${#_tps_disp}
        (( ${#_verdict_disp} > _w_verd )) && _w_verd=${#_verdict_disp}
        (( ${#_ctx_disp} > _w_ctx )) && _w_ctx=${#_ctx_disp}
        (( ${#_gguf_disp} > _w_gguf )) && _w_gguf=${#_gguf_disp}
        (( ${#_tuned_disp} > _w_tuned )) && _w_tuned=${#_tuned_disp}
        (( ${#_offload_disp} > _w_off )) && _w_off=${#_offload_disp}
        (( ${#_quant_disp} > _w_quant )) && _w_quant=${#_quant_disp}
        (( ${#_eval_disp} > _w_eval )) && _w_eval=${#_eval_disp}
    done < "$LLM_REGISTRY"

    local _col_spec _list_rule _rule_w _line
    _col_spec="%s%2s  %-${_w_name}s  %${_w_size}s  %${_w_tps}s  %-${_w_verd}s  %${_w_eval}s  %${_w_ctx}s  %${_w_gguf}s  %-${_w_tuned}s  %${_w_off}s  %-${_w_quant}s"
    _rule_w=$(( 2 + 2 + 2 + _w_name + 2 + _w_size + 2 + _w_tps + 2 + _w_verd \
        + 2 + _w_eval + 2 + _w_ctx + 2 + _w_gguf + 2 + _w_tuned + 2 + _w_off + 2 + _w_quant ))
    printf -v _list_rule '%*s' "$_rule_w" ''
    _list_rule="${_list_rule// /${BOX_SL}}"

    # The store's full path, once, on the header's own row.  Every row is recorded relative
    # to it (18 of 18 on this box), so a PATH column repeated the same directory down the
    # table; the row's own file is `model info N`, and a row living outside the store would
    # be the one case this header cannot show.
    printf '\n%s  %s%s\n' "$C_Dim" "$LLAMA_MODEL_DIR" "$C_Reset"
    printf '%s' "$C_Dim"
    printf -v _line "$_col_spec" "  " "#" "MODEL" "SIZE" "TOK/S" "VERDICT" "EVAL" "CTX" "GGUF" "TUNED" "GPU" "QUANT"
    printf '%s%s\n' "${_line%"${_line##*[! ]}"}" "$C_Reset"
    printf '%s%s%s\n' "$C_Dim" "$_list_rule" "$C_Reset"
    local _i _line
    for _i in "${!_r_num[@]}"
    do
        printf -v _line "$_col_spec" "${_r_mark[$_i]}" "${_r_num[$_i]}" "${_r_name[$_i]}" \
            "${_r_size[$_i]}" "${_r_tps[$_i]}" "${_r_verd[$_i]}" "${_r_eval[$_i]}" "${_r_ctx[$_i]}" \
            "${_r_gguf[$_i]}" "${_r_tuned[$_i]}" "${_r_off[$_i]}" "${_r_quant[$_i]}"
        printf '%s%s%s\n' "${_r_color[$_i]}" "${_line%"${_line##*[! ]}"}" "$C_Reset"
    done

    printf '\n'
    local -a _leg=(
        "TOK/S    decode speed from the last autotune; '-' means it has not been measured yet."
        "VERDICT  whether that speed can be trusted: certified = it repeats on a quiet box;"
        "         indicative = a check failed, so treat it as a best effort (the failed check"
        "         is named, e.g. \"drift 59.2%\"); untuned = autotune has never run."
        "EVAL     multi-axis eval cell: held-out accuracy ok/cases (with inv/abs flags"
        "         when >0) and contract ratio c pass/probes; '-' = never evaluated."
        "         'model info N' breaks out perf; 'model report' is the fleet view."
        "CTX      the context window this row runs at; for a tuned row, the window autotune certified."
        "GGUF     the most context this file supports, estimated from its own metadata."
        "TUNED    yes = autotune has run for this row; no = never autotuned."
        "GPU      \"all\" = every layer runs on the card; a number = the rest runs on the CPU."
        "QUANT    weight precision, then the K/V cache precision - higher is better, slower."
        ""
        "> loaded now"
        "*  default"
    )
    local _leg_line
    for _leg_line in "${_leg[@]}"
    do
        if [[ -z "$_leg_line" ]]
        then
            printf '\n'
            continue
        fi
        printf '%s  %s%s\n' "$C_Dim" "$_leg_line" "$C_Reset"
    done

    local d_used_bytes d_total_bytes d_avail_bytes d_pct_n
    d_used_bytes=$(df -B1 --output=used "$LLAMA_DRIVE_ROOT" 2>/dev/null | awk 'NR==2{print $1+0}')
    d_used_bytes=${d_used_bytes:-0}
    d_total_bytes=$LLAMA_DRIVE_SIZE
    d_avail_bytes=$(( d_total_bytes - d_used_bytes ))
    (( d_avail_bytes < 0 )) && d_avail_bytes=0
    d_pct_n=$(( d_total_bytes > 0 ? d_used_bytes * 100 / d_total_bytes : 0 ))
    local d_avail_h=$(( d_avail_bytes / 1024 / 1024 / 1024 ))
    local d_total_h=$(( d_total_bytes / 1024 / 1024 / 1024 ))
    local d_color="$C_Success"
    (( d_pct_n >= 90 )) && d_color="$C_Error"
    (( d_pct_n >= 75 && d_pct_n < 90 )) && d_color="$C_Warning"
    local d_label
    d_label=$(basename "$LLAMA_DRIVE_ROOT")
    printf '\n%s  Drive %s: ' "$C_Dim" "${d_label^^}"
    printf '%s%sG free%s' "$d_color" "$d_avail_h" "$C_Reset"
    printf '%s of %sG (%s%% used)%s\n' "$C_Dim" "$d_total_h" "$d_pct_n" "$C_Reset"

    printf '\n%s  model use N  |  model stop  ' "$C_Dim"
    printf '|  model info N  |  model default N  '
    printf '|  model scan  |  model eval  |  model bench  |  model report  |  model autotune N%s\n' "$C_Reset"
}

# ---------------------------------------------------------------------------
# __model_report — the fleet capability scorecard.  Joins the registry's
# certified figures to the bench capability-eval artefacts (correctness,
# contract, perf) through tools/llm_selection_report.py — the same join `model
# list`'s EVAL column and `model info N`'s eval block read piecemeal.  Every
# argument passes through, so --json / --recommended N / --out PATH behave
# exactly as the tool documents; the evals and outcomes dirs default to this
# box's LLM_STATE_DIR.
# @returns the report tool's exit status.
# ---------------------------------------------------------------------------
function __model_report() {
    local _py _repo
    _py="$(__bench_eval_python)"
    _repo="${TACTICAL_REPO_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
    local _state="${LLM_STATE_DIR:-$HOME/.llm}"
    env PYTHONPATH="$_repo" "$_py" "$_repo/tools/llm_selection_report.py" \
        --evals "${_state}/evals/latest" \
        --outcomes "${_state}/outcomes" \
        --registry "$LLM_REGISTRY" \
        "$@"
}

# ---------------------------------------------------------------------------
# __model_default
# @description Show the current default model or set it to a registry entry.
# @returns 0 on success, 1 if the target is invalid or missing.
# ---------------------------------------------------------------------------
function __model_default() {
    local target="${1:-}"

    if [[ -z "$target" ]]
    then
        if [[ -f "$LLM_DEFAULT_FILE" ]]
        then
            local def_file
            # swallow-ok: the empty result takes the branch below that reports the default as not found in the registry
            def_file=$(__llm_default_file 2>/dev/null || true)
            local entry=""
            [[ -n "$def_file" ]] && entry=$(__llm_registry_entry_by_file "$def_file")
            if [[ -n "$entry" ]]
            then
                local num name _rest
                IFS='|' read -r num name _rest <<< "$entry"
                __tac_info "Default Model" "#${num} ${name}" "$C_Success"
            else
                __tac_info "Default Model" "[$def_file (Not found in registry)]" "$C_Warning"
            fi
        else
            __tac_info "Default Model" "[NONE SET]" "$C_Dim"
            printf '%s\n' "  ${C_Dim}Run 'model default <N>' to set one.${C_Reset}"
        fi
        return 0
    fi

    if [[ ! "$target" =~ ^[0-9]+$ ]]
    then
        __tac_info "Error" "[Not a number: '$target']" "$C_Error"
        return 1
    fi

    local entry
    entry=$(__llm_registry_entry_by_num "$target")
    if [[ -z "$entry" ]]
    then
        __tac_info "Error" "[Model #$target not found in registry]" "$C_Error"
        return 1
    fi

    local _n name file _rest
    IFS='|' read -r _n name file _rest <<< "$entry"
    # swallow-ok: a best-effort mkdir: the write below is checked and reports its own failure
    mkdir -p "$(dirname "$LLM_DEFAULT_FILE")" 2>/dev/null
    if ! printf '%s\n' "$file" > "$LLM_DEFAULT_FILE"
    then
        __tac_info "Error" "[FAILED to record the default model in $LLM_DEFAULT_FILE]" "$C_Error"
        return 1
    fi
    # swallow-ok: best-effort registry sync: the default-setting reports its own result
    __llm_registry_sync_state >/dev/null 2>&1 || true
    __tac_info "Default Model" "[SET TO: $name]" "$C_Success"
}

# ---------------------------------------------------------------------------
# ====== __model_use helper functions ======

# ---------------------------------------------------------------------------
# __model_use_resolve_model
# @description Resolve model target, look up registry entry, parse fields.
# @arg $1 target model number (may be empty to use default)
# @sets target, num, name, file, size, quant_cache, arch, gpu_layers, ctx,
#        threads, batch_size, ubatch_size, parallel_slots, fit_target_mb,
#        row_backend, row_mmap_mode, row_flash_attn, tps, autotuned,
#        is_default, in_vram; may also override ctx via TAC_CTX_SIZE
# @returns 0 on success, 1 if validation or registry lookup fails.
# ---------------------------------------------------------------------------
function __model_use_resolve_model() {
    target="${1:-}"

    if [[ -z "$target" ]]
    then
        local _use_default_file=""
        # swallow-ok: an empty result is the error branch on the next line: no default set means the command refuses rather than launching something arbitrary
        _use_default_file=$(__llm_default_file 2>/dev/null || true)
        if [[ -z "$_use_default_file" ]]
        then
            __tac_info "Error" \
                "[No model specified and no default set. Run 'model default <N>' to configure.]" \
                "$C_Error"
            return 1
        fi
        # swallow-ok: an empty result is the error branch below: the default file is not in the registry
        target=$(__llm_default_number 2>/dev/null || true)
        if [[ -z "$target" ]]
        then
            __tac_info "Error" \
                "[Default file not found in registry: $_use_default_file - run 'model scan']" \
                "$C_Error"
            return 1
        fi
        __tac_info "Default" "[Using default model #${target}]" "$C_Dim"
    fi

    if [[ ! "$target" =~ ^[0-9]+$ ]]
    then
        __tac_info "Error" "[Not a number: '$target']" "$C_Error"
        return 1
    fi
    local entry
    entry=$(__llm_registry_entry_by_num "$target")
    if [[ -z "$entry" ]]
    then
        __tac_info "Error" "[Model #$target not in registry - run 'model scan']" "$C_Error"
        return 1
    fi

    # A row written before gguf_ctx (col 8) existed is one field SHORT of the schema, so
    # its ctx still sits AT 8: read positionally, that is threads, and `model use` would
    # launch an un-certified window (or refuse a certified one).  Normalise the entry to
    # the CURRENT header width first — the same insert-at-8 the writers apply — so a
    # legacy row resolves to its own ctx instead of its neighbour.
    # The schema width comes from the CODE's header, not the registry's own: a legacy
    # registry carries a legacy header, and trusting that would compare a 20-field row
    # against 20 columns and call it current.  NF <= 49 is exactly pre-gguf_ctx (the
    # schema was 49 fields wide before the column): a wider row short of the header —
    # e.g. a 50-field row the day engram landed — is post-gguf_ctx missing only
    # TRAILING columns, which the positional read below already resolves correctly;
    # inserting at 8 would shift every field right and blank gguf_ctx.
    local _entry_ncols _entry_nf
    _entry_ncols=$(awk -F'|' '{print NF; exit}' <<< "$LLM_REGISTRY_HEADER")
    _entry_nf=$(awk -F'|' '{print NF}' <<< "$entry")
    if [[ "$_entry_nf" =~ ^[0-9]+$ && "$_entry_ncols" =~ ^[0-9]+$ ]] && (( _entry_nf <= 49 ))
    then
        entry=$(awk -F'|' -v n="$_entry_ncols" '
            BEGIN { OFS = "|" }
            {
                for (i = n; i > 8; i--) $i = $(i - 1)
                $8 = ""
                for (i = NF + 1; i <= n; i++) $i = ""
                print
            }' <<< "$entry")
    fi

    # These variables are shared with caller via dynamic scope —
    # declared as `local` in __model_use, assigned here.
    # Every field is bound, unused ones included: the registry row is positional,
    # so dropping a name would shift every field after it.  The `_` prefix marks
    # the field as deliberately unread for SC2034 — do not delete these.
    IFS='|' read -r num name file size quant_cache arch gpu_layers gguf_ctx ctx threads batch_size ubatch_size parallel_slots fit_target_mb row_backend row_mmap_mode row_flash_attn tps autotuned is_default in_vram _row_prefill _row_p2_ctx _row_p2_batch _row_p2_ubatch _row_p2_tps _row_p2_prefill row_spec_type row_spec_draft_model row_spec_n_max row_spec_ngl row_spec_device _row_spec_accept_len <<< "$entry"

    # AUTOTUNE-004 retired (2026-09-14): the registry parallel column is no
    # longer read for launch, and --parallel is pinned to 1 below.  The column
    # used to hold a "KV headroom envelope" from a sweep whose premise
    # (unified-KV) was false: without --kv-unified, N slots DIVIDE the served
    # window by N, so a stale 16 served ctx/16 while the row advertised ctx.

    # Allow context size override via TAC_CTX_SIZE environment variable
    # (set by `serve --ctx-size N` or `model use N --ctx-size N`)
    if [[ -n "${TAC_CTX_SIZE:-}" ]]
    then
        # Consumed once.  Exported for THIS launch by `serve`/`model use`, it used to
        # survive in the shell and silently size the NEXT model in it.
        local _ctx_override="$TAC_CTX_SIZE"
        unset TAC_CTX_SIZE
        if [[ "$_ctx_override" =~ ^[0-9]+$ ]]
        then
            ctx="$_ctx_override"
            __tac_info "Context" "[OVERRIDDEN to $ctx via --ctx-size]" "$C_Dim"
        else
            __tac_info "Context" \
                "[Invalid override '$_ctx_override' — using registry value $ctx]" "$C_Warning"
        fi
    fi
}

# ---------------------------------------------------------------------------
# __model_use_ensure_downloaded
# @description Check if model file exists locally; prompt and download if not.
# @uses file, name, size, target (from resolve_model scope)
# @sets model_path, model_bytes
# @returns 0 on success (file present), 1 if download fails or cancelled.
# ---------------------------------------------------------------------------
function __model_use_ensure_downloaded() {
    model_path="$LLAMA_MODEL_DIR/$file"
    model_bytes=0

    if [[ ! -f "$model_path" ]]
    then
        __tac_info "Model File" "[NOT FOUND - $file]" "$C_Warning"

        # Skip prompts in non-interactive mode - auto-confirm downloads
        if [[ "${TAC_NONINTERACTIVE:-}" == "1" ]]
        then
            __tac_info "Non-interactive" "[Auto-confirming download]" "$C_Dim"
            confirm="y"
            confirm_large="y"
        else
            local download_prompt="Would you like to download model #$target ($name)? [y/N]: "
            read -r -e -p "$download_prompt" confirm
        fi

        if [[ "${confirm,,}" == "y" || "${confirm,,}" == "yes" ]]
        then
            # Check file size before downloading
            local size_num="${size%G}"
            if (( $(echo "$size_num > 2" | bc -l 2>/dev/null || echo 0) ))
            then
                __tac_info "Download Size" "[${size} - This may take several minutes]" "$C_Warning"
                if [[ "${TAC_NONINTERACTIVE:-}" != "1" ]]
                then
                    read -r -e -p "Continue? [y/N]: " confirm_large
                fi
                if [[ "${confirm_large,,}" != "y" && "${confirm_large,,}" != "yes" ]]
                then
                    __tac_info "Download" "[CANCELLED]" "$C_Dim"
                    return 1
                fi
            fi

            # Attempt download
            __tac_info "Download" "[STARTING - $name ($size)]" "$C_Dim"
            if __model_download "$file"
            then
                __tac_info "Download" "[COMPLETE]" "$C_Success"
                # Re-check file exists after download
                if [[ ! -f "$model_path" ]]
                then
                    __tac_info "Error" "[Download completed but file not found]" "$C_Error"
                    return 1
                fi
            else
                __tac_info "Download" "[FAILED]" "$C_Error"
                __tac_info "Hint" "Run 'model download $file' manually" "$C_Dim"
                return 1
            fi
        else
            __tac_info "Download" "[CANCELLED]" "$C_Dim"
            __tac_info "Hint" "Run 'model download $file' to download manually" "$C_Dim"
            return 1
        fi
    fi

    # Readability, not just existence.  A model the process cannot READ fails inside
    # llama-server with an opaque error, which reads as "bad model file" rather than a
    # permissions problem — and the size read below would silently see 0.  Existence is
    # checked above; this is the last gate before launch (docs/inspection.md 12.4.1).
    if [[ ! -r "$model_path" ]]
    then
        __tac_info "Model File" "[NOT READABLE - $file]" "$C_Error"
        __tac_info "Hint" "Check ownership and permissions on $model_path" "$C_Dim"
        return 1
    fi

    # swallow-ok: an unreadable size reads as 0 bytes, which the caller reports rather than mistaking for a full file
    model_bytes=$(stat --format=%s "$model_path" 2>/dev/null || echo 0)
}

# ---------------------------------------------------------------------------
# __model_use_select_backend
# @description Determine server backend (native vs python) and resolve binary.
# @uses file, row_backend (from resolve_model scope)
# @sets quant_rating, llm_backend, python_bin, LLM_SERVER_PYTHON_BIN
# @returns 0 on success, 1 if required binary not found.
# ---------------------------------------------------------------------------
function __model_use_select_backend() {
    quant_rating=$(__llm_quant_rating "$file")
    llm_backend="${LLM_SERVER_BACKEND:-${row_backend:-llama_server}}"
    case "$llm_backend" in
        native|binary|llama-server|llama_server)
            llm_backend="native"
            ;;
        python|llama-cpp-python|module|"")
            llm_backend="python"
            ;;
        *)
            __tac_info "Backend" "[Unknown '$llm_backend' - falling back to python]" "$C_Warning"
            llm_backend="python"
            ;;
    esac

    python_bin=""
    if [[ "$llm_backend" == "python" ]]
    then
        python_bin=$(__llm_python_bin_resolve 2>/dev/null || true)
        if [[ -z "$python_bin" ]]
        then
            __tac_info "Error" "[No compatible Python found with llama-cpp-python==${LLAMA_CPP_PYTHON_VERSION}]" "$C_Error"
            __tac_info "Install" "[CMAKE_ARGS='-DGGML_CUDA=on' FORCE_CMAKE=1 pip install 'llama-cpp-python[server]==${LLAMA_CPP_PYTHON_VERSION}']" "$C_Dim"
            return 1
        fi
        # Read by 11c-llm-server.sh (server-binary resolution), so this is a
        # cross-module output rather than module-local state.
        export LLM_SERVER_PYTHON_BIN="$python_bin"
    else
        if [[ ! -x "$LLAMA_SERVER_BIN" ]]
        then
            __tac_info "Error" "[Native llama-server binary not found: $LLAMA_SERVER_BIN]" "$C_Error"
            return 1
        fi
    fi
}

# ---------------------------------------------------------------------------
# __model_use_configure_params
# @description Configure runtime parameters: threads, ctx, GPU layers, batch,
#   ubatch, parallel slots, free VRAM, and cache type.
# @uses TAC_CTX_SIZE, ctx, threads (initial from registry), quant_rating,
#   model_bytes, gpu_layers (initial from registry)
# @sets threads, smi_cmd, gpu_layers, batch_size, ubatch_size, parallel_slots,
#   free_vram_mb, type_k_val (all finalised)
# @returns 0 on success, 21 on the AUTOTUNE-002 no-ctx refusal.
# ---------------------------------------------------------------------------
function __model_use_configure_params() {
    # Prefer per-model registry values from model scan; fall back to global defaults.
    [[ "$threads" =~ ^[0-9]+$ ]] || threads="${LLAMA_CPU_THREADS:-6}"
    # SPEC-DEC-002: hard-cap at the i9-12900HK P-core count (6).  Registry
    # rows written before the cap (or a manual LLAMA_CPU_THREADS > 6) must
    # not spawn E-core-spilling thread counts; nproc-derived values from
    # __calc_threads are already capped, this guards every other entry path.
    # REF: DFlash TDS article (Intel, 2026) — hybrid-architecture pitfall.
    threads=$(__llm_thread_cap "$threads")
    if [[ -z "${TAC_CTX_SIZE:-}" ]]
    then
        # AUTOTUNE-002: ctx is registry-driven — no hardwired LLAMA_CTX_SIZE /
        # LLM_CONTEXT_SIZE fallback.  A model without an autotuned registry
        # ctx and without an explicit --ctx-size override fails loudly so the
        # operator runs the autotune (or passes --ctx-size) instead of
        # silently launching an un-certified context.
        if [[ ! "$ctx" =~ ^[0-9]+$ ]]
        then
            echo "Error: No context for model: the models.conf row has no autotuned ctx and no --ctx-size was given. Run 'model autotune N' or pass --ctx-size (AUTOTUNE-002)." >&2
            return 21
        fi
    fi
    # swallow-ok: an empty resolver skips the GPU-layer fallback block below, which is where the smi command is used
    smi_cmd=$(__resolve_smi 2>/dev/null || true)
    if [[ -n "$smi_cmd" ]]
    then
        # LLAMA_GPU_LAYERS / LLM_GPU_LAYERS are FALLBACKS for a row that carries no usable
        # offload count — they must never override a per-row value.  Measured 2026-09-18: this
        # block applied them AFTER the registry value, so every launch that did not unset them
        # ran at the global default (LLAMA_GPU_LAYERS=24, exported by 01-constants.sh) instead
        # of the row's certified ngl — a validation bench logged "ngl 24" against a registry
        # 999, and six rows came in a uniform 35-80% below their recorded tps.  The autotune's
        # own benches UNSET these around their launches (see below), which is why the
        # certifications were sound and the validation was not.  It also silently re-offloaded
        # layers for a row pinned to 0 (a 4.4G model on a 4 GB card): the registry had already
        # made that fit decision, and this block reversed it.
        if [[ ! "$gpu_layers" =~ ^[0-9]+$ ]]
        then
            if [[ -n "${LLAMA_GPU_LAYERS:-}" && "${LLAMA_GPU_LAYERS}" =~ ^[0-9]+$ ]]
            then
                gpu_layers="${LLAMA_GPU_LAYERS}"
            elif [[ -n "${LLM_GPU_LAYERS:-}" && "${LLM_GPU_LAYERS}" =~ ^[0-9]+$ ]]
            then
                gpu_layers="${LLM_GPU_LAYERS}"
            else
                gpu_layers=24
            fi
        fi
    else
        gpu_layers=0
    fi

    # Quant-guide-aware launch tuning for 4GB VRAM systems.  Its purpose is to keep an
    # UNVALIDATED row out of VRAM trouble, so it applies ONLY when the row has never been
    # autotuned.  A row with field 18 = yes already carries a measured, VRAM-validated
    # configuration — the autotune's own benches unset the global overrides and its logs record
    # "Bench NGL: 999" — yet this block replaced it at launch with a guess from the quant's
    # name: measured 2026-09-18, a validation bench of row 2 (Q5_K_M, rated "acceptable" in
    # config/quant-guide.conf) logged `ngl 20` against a registry value of 999, so its burn
    # could never be compared with its certified tps.  Same defect class as the
    # LLAMA_GPU_LAYERS override fixed in the previous step of this file: a global policy
    # silently replacing a per-row measurement.
    if (( gpu_layers > 0 )) && [[ "${autotuned:-no}" != "yes" ]]
    then
        case "$quant_rating" in
            discouraged)
                if (( model_bytes >= 3500000000 ))
                then
                    gpu_layers=0
                elif (( model_bytes >= 2500000000 ))
                then
                    (( gpu_layers > 12 )) && gpu_layers=12
                fi
                ;;
            acceptable)
                if (( model_bytes >= 2600000000 ))
                then
                    (( gpu_layers > 20 )) && gpu_layers=20
                fi
                ;;
            *) ;;
        esac
    fi

    __llm_server_stop
    sleep 1
    # swallow-ok: a privileged memlock raise; nothing checks it and the launch proceeds without it when passwordless sudo is unavailable
    sudo -n prlimit --memlock=unlimited:unlimited --pid $$ 2>/dev/null

    [[ "$batch_size" =~ ^[0-9]+$ ]] || batch_size=1024
    [[ "$ubatch_size" =~ ^[0-9]+$ ]] || ubatch_size=256
    [[ "$parallel_slots" =~ ^[0-9]+$ ]] || parallel_slots=1
    # Concurrency for a SERVING lane.  The row's count is the certified value; this lets an
    # operator raise it without rewriting the registry.  >1 also needs --kv-unified, which
    # the builder emits — otherwise llama.cpp divides ctx by the slot count.
    if [[ "${LLAMA_PARALLEL_SLOTS:-}" =~ ^[0-9]+$ ]] && (( LLAMA_PARALLEL_SLOTS > 0 ))
    then
        parallel_slots="$LLAMA_PARALLEL_SLOTS"
    fi
    free_vram_mb=0
    if (( gpu_layers > 0 ))
    then
        if [[ -n "$smi_cmd" ]]
        then
            free_vram_mb=$(
                "$smi_cmd" --query-gpu=memory.free --format=csv,noheader,nounits 2>/dev/null \
                | head -1 | tr -d ' '
            )
        fi
        [[ "$free_vram_mb" =~ ^[0-9]+$ ]] || free_vram_mb=0
    fi

    if [[ "${LLAMA_BATCH_SIZE:-}" =~ ^[0-9]+$ ]] && (( LLAMA_BATCH_SIZE > 0 ))
    then
        batch_size="$LLAMA_BATCH_SIZE"
    fi
    if [[ "${LLAMA_UBATCH_SIZE:-}" =~ ^[0-9]+$ ]] && (( LLAMA_UBATCH_SIZE > 0 ))
    then
        ubatch_size="$LLAMA_UBATCH_SIZE"
    fi
    if (( ubatch_size > batch_size ))
    then
        ubatch_size="$batch_size"
    fi
    # --parallel is pinned to 1 (2026-09-14).  N slots do NOT give N windows:
    # kv_unified defaults to false, so --parallel N DIVIDES the served window by
    # N — the row would serve ctx/N per request while advertising ctx (21504 ->
    # 1344).  Every live unit already pins 1, and on a 4 GB card there is no
    # room for a second full window anyway.
    #
    # A caller that explicitly asks for more is refused loudly rather than
    # silently divided.  Real concurrency, if ever wanted, must set the window
    # explicitly with --kv-unified-per-slot — never derive it.
    if [[ "${LLAMA_PARALLEL_SLOTS:-}" =~ ^[0-9]+$ ]] && (( LLAMA_PARALLEL_SLOTS > 1 ))
    then
        __tac_info "Warning" \
            "[--parallel ${LLAMA_PARALLEL_SLOTS} ignored (AUTOTUNE-004): --parallel N DIVIDES the served window by N because kv_unified is off, so the row would serve ctx/${LLAMA_PARALLEL_SLOTS} while advertising ctx. The launcher pins --parallel 1; use --kv-unified-per-slot explicitly if real concurrency is wanted.]" \
            "$C_Warning"
    fi
    parallel_slots=1

    if (( ubatch_size > batch_size ))
    then
        ubatch_size="$batch_size"
    fi

    type_k_val=$(__llm_type_k_value)

    # KV cache quantization from the registry row (field 5, "QUANT/type-k/type-v").
    # Env overrides (LLAMA_CACHE_TYPE_K/V) still win at launch; the row value is
    # the autotune-discovered default. Legacy rows store "QUANT/type-k" — the
    # missing type-v defaults to q8_0, matching the previous launch behavior.
    row_kv_k="q8_0"; row_kv_v="q8_0"
    if [[ "${quant_cache:-}" == */* ]]
    then
        local _qc_rest="${quant_cache#*/}"
        row_kv_k="${_qc_rest%%/*}"
        [[ "$_qc_rest" == */* ]] && row_kv_v="${_qc_rest#*/}"
    fi
    [[ -n "$row_kv_k" ]] || row_kv_k="q8_0"
    [[ -n "$row_kv_v" ]] || row_kv_v="q8_0"
}

# ---------------------------------------------------------------------------
# __model_use_claim_cuda_card
# @description Take the CUDA card for this interactive lane — ONE LLM PER CARD.
#
#   `model use` serves from the CUDA build (LLAMA_SERVER_BIN =
#   $LLAMA_ROOT/build/bin/llama-server), and the other CUDA lanes (llama-cuda-*)
#   .service serve the SAME card from the same trees.  Nothing used to stop them,
#   and nothing told the watchdog the card had been taken, so `model use` could
#   share the card with a service lane — two llama-servers on a 4 GB card, which
#   must never happen.
#
#   Claiming it means three things: refuse when another agent's run owns the card,
#   stop our own CUDA service lanes, and hold the CUDA lane down for as long as
#   this server runs (the file the watchdog already honours — stopping the unit
#   alone is not enough, because the watchdog would start it again on its next
#   tick, and the card reads "free" to it while an idle server serves).
#
#   A lane in LLAMA_LANE_KEEP_UNITS is NOT stopped.  That list is the host
#   profile's declaration of what is always-on, and on this box it is the
#   embedding lane that backs memory search: evicting it to serve a chat model
#   takes a different subsystem down for the life of the server.  Measured
#   2026-11-05 on the arm64 box — `model use 1` printed "stopping
#   llama-cuda-embeddinggemma-embed.service (one LLM per card; this lane takes
#   it)" (that unit was renamed the same day, see below) and nothing brought
#   memory search back until the card was released.  The incoming lane already
#   sizes itself around what is free (build_command's --fit), so keeping a
#   ~1.5 GB tenant is a considered trade, not an oversight.
#
#   WHICH CARD THE SPARED LANE IS ON (corrected 2026-11-10, AUTOTUNE-CARD-ATTR-003).
#   This block used to end by asserting that both Xe lanes keep serving throughout and
#   naming llama-xe-embeddinggemma-embed (:18080) as one of them — on this box that unit
#   is not installed and :18080 is served by a CUDA lane.  The lane this function spares
#   is llama-cuda-qwen3embedding-embed (:18080), and it is on the CUDA card — the same
#   card the incoming model needs.  It is spared for MEMORY SEARCH, not because it is
#   elsewhere: its cost (~1.5 GB) is what --fit already sizes around.  The Xe card is
#   still a different card and is still never touched here; its lanes are
#   llama-xe-minicpm5-1b-chat (:18081) and llama-xe-llama32-3b-chat (:18085), plus
#   llama-xe-embeddinggemma-embed (:18080) on the intel-xe-cuda profile only.  Measured
#   2026-11-10: no llama-xe unit is installed on this box (`systemctl --user
#   list-unit-files | grep -c '^llama-xe'` = 0), so those Xe sentences describe the
#   sibling profile, not this host.
#
# @returns 0 when the card is ours, 1 when another run owns it.
# ---------------------------------------------------------------------------
function __model_use_claim_cuda_card() {
    local _cuda_suspend="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"

    # 1. Another agent's run owns the card: refuse rather than load a second LLM.
    if declare -f __llm_gpu_foreign_owner &>/dev/null && __llm_gpu_foreign_owner
    then
        __tac_info "Error" "[CUDA card is owned by another run (pid $(__llm_gpu_lock_holder 2>/dev/null)) — not adding a second LLM to it]" "$C_Error"
        return 1
    fi

    # 1b. A LIVE SUSPEND MARKER IS A SECOND OWNER, AND IT MUST BE CHECKED *BEFORE* THE
    #     LANES ARE STOPPED (2026-11-08).  The marker is the box's "this run owns the
    #     card" flag: autotune-rows.sh and bench-rows.sh acquire it for a whole chunk and
    #     llama-watchdog.sh refuses to restart the CUDA lane while it is held.  Step 3
    #     below used to be the first thing to look at it — but step 2 had already stopped
    #     the lanes by then, so a `model use` that arrived mid-sweep killed the lane the
    #     sweep was serving and only printed a Warning about the marker it had just walked
    #     over.  Measured 2026-11-07 12:18:47: llama-cuda-qwen3coder-30b-chat was stopped
    #     (status=9/KILL, 14.1G peak) while an autostart held the marker.
    #
    #     Refusing here is a POLICY CHOICE, not a limitation: the sweep is a measurement
    #     whose numbers are only meaningful on a quiet box, so a competing load must lose,
    #     and the operator gets a name and a pid instead of a silently broken sweep.  A
    #     DEAD owner reads as NOT HELD (_tac_suspend_held checks the pid), so a killed
    #     holder can never wedge `model use`.
    local _ancestor_suspend_held=0
    if declare -f _tac_suspend_held &>/dev/null && _tac_suspend_held "$_cuda_suspend"
    then
        # Under __BENCH_MODE=1, an ancestor hold belongs to our own bench/sweep wrapper
        # (__model_bench or bin/bench-rows.sh) keeping the card down for the whole run.
        if [[ -n "${__BENCH_MODE:-}" ]] \
           && declare -f _tac_suspend_owner_is_ancestor &>/dev/null \
           && _tac_suspend_owner_is_ancestor "$_cuda_suspend"
        then
            _ancestor_suspend_held=1
        else
            local _holder
            # _tac_suspend_pid only prints the stamped pid; a read failure means the marker is
            # already gone, which still triggers this refusal — the safe direction.
            # swallow-ok: the pid is decorative in the message; the HELD verdict above is the decision
            _holder=$(_tac_suspend_pid "$_cuda_suspend" 2>/dev/null)
            __tac_info "Error" "[CUDA card is held by a live sweep/bench (owner pid ${_holder:-unknown}) — \
not stopping a lane an autotune or bench run owns; stop that run first, or wait for it to finish]" "$C_Error"
            return 1
        fi
    fi

    # 2. Displace our own CUDA service lanes.  Never the Xe ones.
    #    WHICH lanes those are is a fact about the box, so it comes from the profile:
    #    the gated lane plus every `llama-cuda-*` unit in the resident lane table.  A
    #    hardcoded pair named the x86 box's chat and pipeline lanes, so on the arm64
    #    box this stopped nothing and left the LIVE lane serving — two LLMs, one card.
    local _unit _keep _kept
    local -a _cuda_lanes=()
    # Every unit this run has ALREADY dealt with (displaced above, or skipped as a keep),
    # so the census below cannot stop one of them a second time.
    local -a _displaced=()
    [[ -n "${LLAMA_CUDA_LANE_UNIT:-}" ]] && _cuda_lanes+=("$LLAMA_CUDA_LANE_UNIT")
    while IFS='|' read -r _lane _port
    do
        [[ "$_lane" == llama-cuda-* ]] || continue
        [[ " ${_cuda_lanes[*]-} " == *" $_lane "* ]] && continue
        _cuda_lanes+=("$_lane")
    done <<< "${LLAMA_LANE_SPECS:-}"
    if (( ${#_cuda_lanes[@]} == 0 ))
    then
        # NO PROFILE: name NO lane.  This used to displace a hardcoded pair of the x86 box's
        # lanes, and on this box those units do not exist — so it displaced nothing while the
        # operator read "CUDA lanes displaced" and believed the card was cleared.
        _cuda_lanes=()
        __tac_info "CUDA" "[no host profile — no CUDA lane known, nothing displaced]" "$C_Warning"
    fi
    # 2b. A LANE THE TABLE DOES NOT NAME IS STILL ON THE CARD (added 2026-12-09).
    #
    #     Measured 11:02-11:37 on this box: llama-cuda-qwen3coder-30b-chat (:18087) was
    #     started and held the shared pool; `model use 2` then loaded Qwen4-35B-A3B on top
    #     of it and died 6.5 s in with `cudaMalloc failed` on a 5,936 MiB compute buffer
    #     (Qwen4 needs 77,064 MiB of weights+KV plus a 1,914 MiB MTP draft against 82.1 GiB
    #     MemAvailable).  The table did not name the Coder lane because commit 12de1ef3
    #     REMOVED it from LLAMA_LANE_SPECS the same day — "start it by hand only after
    #     stopping Qwen4".  The operator instruction was real; nothing enforced it.  A
    #     displacement loop driven by a declaration cannot displace what the declaration
    #     deliberately omits, and the table is the wrong instrument for "what is on the
    #     card" — the cgroup of every resident CUDA server is the right one.
    #
    #     So the census runs AFTER the table loop and a unit found only here is STOPPED
    #     (with a notice naming it) or, when it is a keep-unit, kept.  It is NOT a refusal:
    #     the table's gap is not the operator's problem to resolve before serving a model.
    if declare -f _tac_vram_holder_identities &>/dev/null
    then
        local _cpid _cunit _cexe
        while IFS='|' read -r _cpid _cunit _cexe
        do
            [[ -n "$_cunit" ]] || continue
            [[ "$_cunit" == llama-cuda-* ]] || continue
            [[ " ${_cuda_lanes[*]-} " == *" $_cunit "* ]] && continue
            [[ " ${_displaced[*]-} " == *" $_cunit "* ]] && continue
            _kept=""
            for _keep in ${LLAMA_LANE_KEEP_UNITS:-}
            do
                [[ "$_cunit" == "$_keep" ]] && _kept=1
            done
            if [[ -n "$_kept" ]]
            then
                [[ -z "${__BENCH_MODE:-}" ]] \
                    && __tac_info "CUDA" "keeping $_cunit (always-on; it backs memory search)" "$C_Dim"
                continue
            fi
            __tac_info "CUDA" \
                "stopping $_cunit (resident on the card but not in this box's lane table; one LLM per card)" \
                "$C_Warning"
            # swallow-ok: a best-effort stop; step 3's marker is the real gate and the post-load health check proves the card was cleared
            systemctl --user stop "$_cunit" 2>/dev/null || true
        done < <(_tac_vram_holder_identities)
    fi
    # An INERT keep entry is worse than none: the operator reads "always-on" and believes
    # memory search is protected while the loop below stops it.  Measured 2026-11-05
    # 17:20 — a shell still exported the pre-rename unit, the lane table had moved on,
    # nothing matched, and the embedding lane was stopped with no warning until the
    # post-load report.  host-profile v11 clears the variable; this names a disagreement
    # that survives it (a hand-set value, a profile mid-edit) BEFORE it costs a lane.
    local _keep_declared _inert_msg
    for _keep in ${LLAMA_LANE_KEEP_UNITS:-}
    do
        _keep_declared=0
        for _unit in "${_cuda_lanes[@]-}"
        do
            [[ "$_unit" == "$_keep" ]] && _keep_declared=1
        done
        if (( ! _keep_declared ))
        then
            _inert_msg="[LLAMA_LANE_KEEP_UNITS names $_keep, which is not in this box's lane"
            _inert_msg+=" table — the always-on protection is INERT for this run (stale"
            _inert_msg+=" environment?); lanes stopped below are listed as they go]"
            __tac_info "Warning" "$_inert_msg" "$C_Warning"
        fi
    done
    for _unit in "${_cuda_lanes[@]-}"
    do
        [[ -n "$_unit" ]] || continue
        # An always-on lane is not displaced: see this function's header.  It is named
        # in the output rather than passed over, so the operator can see which tenant
        # the incoming model is sharing the card with.
        _kept=""
        for _keep in ${LLAMA_LANE_KEEP_UNITS:-}
        do
            [[ "$_unit" == "$_keep" ]] && _kept=1
        done
        if [[ -n "$_kept" ]]
        then
            if [[ -z "${__BENCH_MODE:-}" ]]
            then
                __tac_info "CUDA" "keeping $_unit (always-on; it backs memory search)" "$C_Dim"
            fi
            _displaced+=("$_unit")
            continue
        fi
        # swallow-ok: the probe's failure IS the answer: a unit that is not active has nothing to stop
        if systemctl --user is-active --quiet "$_unit" 2>/dev/null
        then
            __tac_info "CUDA" "stopping $_unit (one LLM per card; this lane takes it)" "$C_Dim"
            # swallow-ok: a best-effort stop inside a loop already gated on the unit being active; the flock claim below is the real gate
            systemctl --user stop "$_unit" 2>/dev/null || true
        fi
        _displaced+=("$_unit")
    done

    # 3. Hold the CUDA lane down for the life of this server.  `model stop`
    #    releases it; a bench/autotune run that already owns the card keeps it.
    #    OWNER-STAMPED (v62): the marker carries THIS shell's pid, so a holder that
    #    is killed without running its trap no longer wedges the lane — the readers
    #    see a dead owner and treat the mark as not held.
    if (( _ancestor_suspend_held == 0 )) \
       && ! _tac_suspend_acquire "$_cuda_suspend" \
       && [[ "$(_tac_suspend_pid "$_cuda_suspend")" != "$$" ]]
    then
        __tac_info "Warning" "[could not mark the CUDA card as taken ($_cuda_suspend)]" "$C_Warning"
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __model_use_confirm_kept_lanes
# @description Report, with a witness, that this box's always-on lanes are still
#   serving once the new model holds the card.
#
#   Wayne's requirement (2026-11-05): "provide confirmation in 'model use N' that
#   the embedding model is unaffected and still operational".  A reassuring line is
#   not that: the claim no longer stops the lane (v88), and after the load it must
#   still ANSWER.  So each kept lane is probed — `is-active` for the unit, and
#   llama-server's /health on its declared port (/health needs no key, unlike
#   /v1/models on the Xe lane, which sits behind --api-key-file).
#
#   A lane that is stopped, or active but not answering, is NAMED as such, because
#   then memory search is down and this model is not the cause.  An unconditional
#   "unaffected" would be a success message with no witness behind it.
# @returns 0 always — this is a report, never a gate.
# ---------------------------------------------------------------------------
function __model_use_confirm_kept_lanes() {
    # Bench output is parsed; the notice printer next door is silent for the same reason.
    [[ -z "${__BENCH_MODE:-}" ]] || return 0
    local _unit _lane _port _candidate _active _health _declared _msg
    for _unit in ${LLAMA_LANE_KEEP_UNITS:-}
    do
        _port="" _declared=0
        while IFS='|' read -r _lane _candidate
        do
            if [[ "$_lane" == "$_unit" ]]
            then
                _port="$_candidate"
                _declared=1
                break
            fi
        done <<< "${LLAMA_LANE_SPECS:-}"
        _active=0
        # swallow-ok: is-active exits non-zero for inactive OR unknown; either way the lane is not serving
        systemctl --user is-active --quiet "$_unit" 2>/dev/null && _active=1
        _health=""
        if (( _active )) && [[ -n "$_port" ]] && command -v curl >/dev/null 2>&1
        then
            # swallow-ok: an unanswered probe IS the finding, and it is reported by name below
            _health=$(curl -fsS -m 2 "http://127.0.0.1:$_port/health" 2>/dev/null || true)
        fi
        if (( _active )) && [[ "$_health" == *'"status":"ok"'* ]]
        then
            _msg="always-on lane $_unit untouched and still serving on :$_port"
            _msg+=" (health ok) — memory search is unaffected by this model"
            __tac_info "Memory" "$_msg" "$C_Dim"
        elif (( _active ))
        then
            _msg="[always-on lane $_unit is active${_port:+ on :$_port} but /health did not answer ok"
            _msg+=" — memory search is NOT confirmed. This model did not stop it;"
            _msg+=" read the lane's journal.]"
            __tac_info "Warning" "$_msg" "$C_Warning"
        elif (( _declared ))
        then
            _msg="[always-on lane $_unit is NOT running — memory search is down, and the"
            _msg+=" suspend marker this model wrote keeps the watchdog off it."
            _msg+=" Start it when the card allows: systemctl --user start $_unit]"
            __tac_info "Warning" "$_msg" "$C_Warning"
        else
            _msg="[$_unit is named in LLAMA_LANE_KEEP_UNITS but is not in this box's lane table"
            _msg+=" — memory search cannot be confirmed; the profile and the keep list disagree]"
            __tac_info "Warning" "$_msg" "$C_Warning"
        fi
    done
    return 0
}

# ---------------------------------------------------------------------------
# __model_use_fit_verdict — may this model be placed on this card at all?
#   args: model_mb n_layers gpu_layers arch vram_total_mb mem_available_mb [shared]
#   stdout: ok | cpu-moe | refuse:<one-line reason with the numbers>
# A PURE decision, so the arithmetic is testable without a GPU.
#
# SHARED MEMORY (arg 7 = 1): the GPU pool and host RAM are ONE physical pool, and a
# CUDA allocation has to be BACKED by it.  Measured 2026-11-07: with the carve at
# 98,304 MiB, `cudaMalloc` of 72,114 MiB FAILED while nvidia-smi reported 92,393 MiB
# free — because the guest held 30,512 MiB and only ~13 GiB was available.  The repo
# already recorded the shape ("a 60 GiB allocation succeeded at 94 GiB guest and failed
# below ~30 GiB", bin/llm-archive-unusable.sh:13).  So on a shared host the GPU budget
# is host MemAvailable, NOT the pool total the card reports.
#
# WHY IT EXISTS (measured 2026-11-06): `model use 2` asked for a 73.3 GB MoE on a
# 24 GiB card because __calc_gpu_layers returns the model's FULL layer count for any
# MoE arch — on the premise that MoE experts stay on CPU.  They do not: `-ngl` moves
# whole layers, expert tensors included, and experts only stay in RAM with
# --cpu-moe/--n-cpu-moe.  The launch then spent 3 minutes copying weights and died
# with `CUDA error: out of memory`, AFTER stopping the resident lane, and reported
# "FAILED OR TIMEOUT".  So the placement is decided here, before anything is stopped.
#
# The two questions, in order:
#   1. do the GPU-resident weights fit the card's TOTAL?  (not its free figure: the
#      switch frees the card first, and an absolute impossibility is the verdict that
#      must not depend on what happens to be resident)
#   2. if not, can the remainder live in host RAM?  A MoE answers with --cpu-moe (all
#      experts on the CPU); a dense model already answers by offloading fewer layers.
#      A model too large for BOTH is refused with the two figures — the honest verdict
#      at this carve, and the one that stops a doomed load before it evicts a lane.
# REF for the placement order: https://vramcalculator.com/llama-cpp-performance-flags/
# step 4 ("--cpu-moe keeps all MoE expert weights on the CPU").
# ---------------------------------------------------------------------------
function __model_use_fit_verdict() {
    local model_mb="${1:-0}" n_layers="${2:-0}" gpu="${3:-0}" arch="${4:-}"
    local vram="${5:-0}" avail="${6:-0}" shared="${7:-0}" gpu_mb host_mb budget margin=1024

    # An unreadable size or card is NOT a verdict: the launch's own fit/health path
    # still applies, and refusing on a missing number would block a CPU-only host.
    [[ "$model_mb" =~ ^[0-9]+$ ]] && (( model_mb > 0 )) || { printf 'ok\n'; return 0; }
    [[ "$vram" =~ ^[0-9]+$ ]] && (( vram > 0 )) || { printf 'ok\n'; return 0; }
    # A row with no numeric offload count (blank, or 0 = CPU-only) asks nothing of the
    # card; __model_use_configure_params resolves the blank case later, and judging it
    # here as a full offload would refuse a row that would have run.
    [[ "$gpu" =~ ^[0-9]+$ ]] && (( gpu > 0 )) || { printf 'ok\n'; return 0; }

    if (( gpu >= 999 ))
    then
        gpu_mb=$model_mb
    elif (( gpu > 0 )) && [[ "$n_layers" =~ ^[0-9]+$ ]] && (( n_layers > 0 ))
    then
        gpu_mb=$(( model_mb * gpu / n_layers ))
        (( gpu_mb > model_mb )) && gpu_mb=$model_mb
    else
        # No usable layer geometry: the worst case is the whole file on the card.
        gpu_mb=$model_mb
    fi

    # The budget the GPU side may actually draw on.  On a shared-memory host that is
    # the HOST's available memory: the pool total is a reservation the driver cannot
    # allocate past when the guest cannot back it.
    budget=$vram
    if [[ "$shared" == "1" ]] && [[ "$avail" =~ ^[0-9]+$ ]] && (( avail > 0 ))
    then
        budget=$avail
    fi

    if (( gpu_mb + margin <= budget ))
    then
        printf 'ok\n'
        return 0
    fi

    local _is_moe=0
    case "${arch,,}" in *moe*|gpt-oss|flint|inkling2|deepseek2|mixtral) _is_moe=1 ;; esac
    if (( _is_moe == 0 )) && declare -F __llm_arch_is_moe >/dev/null 2>&1; then
        __llm_arch_is_moe "$arch" "${model_path:-}" && _is_moe=1
    fi
    if (( _is_moe == 1 ))
    then
        if [[ "$shared" == "1" ]]
        then
            # NAME THE HEADROOM.  Measured 2026-12-02, bench row 5: the guard compared
            # 75047 + 1024 against a 75057 MiB budget and the message printed only the two
            # larger numbers -- "MoE weights (75047 MiB) exceed 75057 MiB", arithmetic that
            # reads as false.  The margin is what decides a 73.3G row, so it is printed.
            printf 'refuse:MoE weights (%s MiB) + %s MiB headroom exceed %s MiB of %s MiB RAM' \
                "$gpu_mb" "$margin" "$budget" "$avail"
            printf ' (%s MiB pool; GPU-only)\n' "$vram"
            return 0
        fi
        # Experts to the CPU leaves non-expert tensors on the card; host side is bounded by the whole file.
        if [[ "$avail" =~ ^[0-9]+$ ]] && (( avail > 0 )) && (( model_mb > avail ))
        then
            host_mb=$model_mb
            printf 'refuse:MoE needs %s MiB in RAM (%s MiB free); %s MiB misses %s MiB card\n' \
                "$host_mb" "$avail" "$gpu_mb" "$vram"
            return 0
        fi
        printf 'cpu-moe\n'
        return 0
    fi

    # A DENSE row must fit the card: `-ngl` is an exact count and nothing here
    # rewrites the row, so "the rest could live in host RAM" is not an answer a
    # dense launch can act on.  The actionable refusal names the row's own request.
    if (( gpu_mb > budget ))
    then
        local _where="${vram} MiB card"
        [[ "$shared" == "1" ]] && _where="${budget} MiB of host RAM the guest can back"
        local _refusal="refuse:the row asks for ${gpu_mb} MiB of dense weights"
        _refusal+=" (n_gpu_layers=${gpu}) and only the ${_where} is available — lower"
        _refusal+=" --n-gpu-layers, use a smaller quant, or give the guest more RAM"
        printf '%s\n' "$_refusal"
        return 0
    fi
    printf 'ok\n'
}

# ---------------------------------------------------------------------------
# __model_use_fit_preflight
# @description Decide placement BEFORE the card is taken, and refuse an impossible
#   one while the resident lane is still serving.
# @uses model_path, model_bytes, arch, gpu_layers
# @sets moe_offload_flag ("--cpu-moe" when the experts must live in host RAM)
# @returns 0 when the launch may proceed, 1 when the placement cannot work.
# ---------------------------------------------------------------------------
function __model_use_fit_preflight() {
    local _vram_mb _avail_mb _n_layers="" _verdict _model_mb
    moe_offload_flag=""

    # A quantised V cache cannot be created with flash attention off.  MEASURED
    # 2026-11-11 on this build, CUDA and CPU: the server exits at context creation
    # with "llama_init_from_model: quantized V cache requires flash_attn to be
    # enabled" — it does NOT fall back to an allocatable type.  Refuse HERE, before
    # the card is taken, rather than warn in the builder after the resident lane has
    # already been stopped for a load that cannot succeed.
    local _kv_v _fa_setting _fa_off=0
    _kv_v="${LLAMA_CACHE_TYPE_V:-}"
    if [[ -z "$_kv_v" ]]
    then
        # quant_cache is QUANT/type-k/type-v; a legacy two-part row has no V and
        # llama.cpp's f16 default applies.
        _kv_v=$(__llm_registry_field "$file" quant_cache | cut -d/ -f3)
    fi
    [[ -n "$_kv_v" ]] || _kv_v="q8_0"
    _fa_setting="${LLAMA_FLASH_ATTN:-$(__llm_registry_field "$file" flash_attn)}"
    [[ -n "$_fa_setting" ]] || _fa_setting="true"
    case "${_fa_setting,,}" in
        false|0|no|off) _fa_off=1 ;;
        *) ;;  # on/auto/anything else: flash attention is not explicitly off
    esac
    case "${_kv_v,,}" in
        f16|bf16|f32) ;;
        *)
            if (( _fa_off ))
            then
                local _fa_msg="[--cache-type-v ${_kv_v} cannot load with flash attention off:"
                _fa_msg+=" llama.cpp refuses a quantised V cache at context creation"
                _fa_msg+=" (measured 2026-11-11). Use f16 for V, or enable flash attention.]"
                __tac_info "Error" "$_fa_msg" "$C_Error"
                return 1
            fi
            ;;
    esac

    # A RECORDED expert placement (col 49) is honoured only on a box whose policy permits
    # host experts: on a shared-memory host it is refused (the GPU-only rule) and reported
    # rather than silently launched as GPU-only, so a row measured off-box does not read
    # here as if it had been measured here.
    local _moe_place
    _moe_place=$(__llm_registry_field "$file" moe_placement)
    if [[ -n "$_moe_place" && "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]]
    then
        local _rp="[row records moe_placement=${_moe_place}; this box's GPU-only policy forbids"
        _rp+=" host experts, so they are placed on the device — a tps measured with offload"
        _rp+=" does not describe this launch]"
        __tac_info "Warning" "$_rp" "$C_Warning"
    fi

    _model_mb=$(( model_bytes / 1048576 ))
    _vram_mb=$(( $(__tac_vram_total_bytes) / 1048576 ))
    _avail_mb=$(awk '/^MemAvailable:/{printf "%d", $2/1024}' /proc/meminfo)
    [[ "$_avail_mb" =~ ^[0-9]+$ ]] || _avail_mb=0
    # THE SWITCH FREES THE CARD BEFORE IT LOADS, and on a shared pool that VRAM IS host
    # memory coming back.  Judging against `avail` as it stands would refuse a model the
    # switch could in fact host — measured 2026-11-07 at a 32 GiB carve: 66,875 MiB
    # available while ~31 GiB was held by the very lanes about to be stopped.  So add
    # back what the card holds, keeping a reserve for the always-on embedding lane.
    # LIMIT, stated rather than hidden: nvidia-smi gives no per-process VRAM here
    # (`used_memory` reads N/A), so a FOREIGN holder's memory is counted as reclaimable
    # too.  That is the lenient direction on a box whose foreign holders are declared.
    if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]]
    then
        local _smi _card_used_mb=0
        # 12 GiB, not 2: MEASURED 2026-11-07 — with a 32 GiB carve the guest held 80,269
        # MiB and a 72 GiB allocation passed a 2 GiB reserve; the load streamed weights
        # for ~3.5 minutes and then the WHOLE distro went down mid-load (the previous
        # boot's journal ends at 17:31:57 with WSL relay errors and there is no guest OOM
        # line, so the host reclaimed the VM rather than one process dying).  A single
        # allocation of ~90% of guest RAM is not survivable here whatever the arithmetic
        # says, so the reserve is the headroom that keeps the OS alive.
        local _reserve_mb="${LLAMA_FIT_KEEP_RESERVE_MB:-12288}"
        # swallow-ok: an unresolvable smi command leaves the card reading absent, and the budget then stays at plain MemAvailable (the stricter answer).
        _smi=$(__resolve_smi 2>/dev/null || true)
        if [[ -n "$_smi" ]]
        then
            _card_used_mb=$(
                # swallow-ok: an unreadable card leaves the reading empty, which makes the budget stricter, not looser.
                "$_smi" --query-gpu=memory.used --format=csv,noheader,nounits 2>/dev/null
            )
            _card_used_mb=$(printf '%s\n' "$_card_used_mb" | head -1 | tr -d ' ')
        fi
        [[ "$_card_used_mb" =~ ^[0-9]+$ ]] || _card_used_mb=0
        [[ "$_reserve_mb" =~ ^[0-9]+$ ]] || _reserve_mb=2048
        if (( _card_used_mb > _reserve_mb ))
        then
            _avail_mb=$(( _avail_mb + _card_used_mb - _reserve_mb ))
        fi
        # A CUDA allocation cannot exceed what the GUEST can address, so the derived
        # budget is clamped to MemTotal minus the same reserve.  Without this the sum
        # can read above MemTotal and promise memory the guest does not have (measured
        # 2026-11-07: 66,875 available + ~30 GiB held by the card > 80,269 total).
        local _mem_total_mb
        _mem_total_mb=$(awk '/^MemTotal:/{printf "%d", $2/1024}' /proc/meminfo)
        if [[ "$_mem_total_mb" =~ ^[0-9]+$ ]] && (( _mem_total_mb > _reserve_mb )) \
           && (( _avail_mb > _mem_total_mb - _reserve_mb ))
        then
            _avail_mb=$(( _mem_total_mb - _reserve_mb ))
        fi
    fi
    # The GGUF's own block count, so a partial offload is measured against the model's
    # real layer count rather than guessed.  An unreadable header leaves it empty and
    # the verdict falls back to the whole-file bound.
    if declare -f __gguf_metadata &>/dev/null
    then
        # swallow-ok: an unreadable or non-GGUF header leaves _n_layers empty, and the verdict then uses the whole-file bound — the conservative direction.
        _n_layers=$(__gguf_metadata "$model_path" 2>/dev/null | cut -d'|' -f3)
    fi
    _verdict=$(__model_use_fit_verdict "$_model_mb" "$_n_layers" "$gpu_layers" \
        "$arch" "$_vram_mb" "$_avail_mb" "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}")
    case "$_verdict" in
        ok)
            return 0
            ;;
        cpu-moe)
            moe_offload_flag="--cpu-moe"
            local _pmsg="[${_model_mb} MiB does not fit the ${_vram_mb} MiB card: MoE"
            _pmsg+=" experts go to host RAM (--cpu-moe), attention and KV stay on the GPU]"
            __tac_info "Placement" "$_pmsg" "$C_Dim"
            return 0
            ;;
        refuse:*)
            __tac_info "Error" "[${_verdict#refuse:}]" "$C_Error"
            # The bench row has no other way to learn this: the verdict is printed once and the
            # run then ends with no rate, which used to be filed as a bare "FAIL" (measured
            # 2026-12-02 on the 120B Super VL row).
            __BENCH_LAST_REASON="refused: ${_verdict#refuse:}"
            return 1
            ;;
        *)
            __tac_info "Warning" "[unrecognised fit verdict '${_verdict}' — proceeding]" "$C_Warning"
            return 0
            ;;
    esac
}

# ---------------------------------------------------------------------------
# __model_mmproj_compatible
# @description Verify a sibling mmproj*.gguf matches the target model GGUF
#   by projection_dim vs embedding_length and general.basename/name when both
#   files are real GGUFs (0-byte stubs in unit tests pass through).
# @returns 0 if compatible or non-GGUF stub, 1 if mismatched.
# ---------------------------------------------------------------------------
function __model_mmproj_compatible() {
    local _m_path="$1" _p_path="$2"
    [[ -s "$_m_path" && -s "$_p_path" ]] || return 0
    local _py="${python_bin:-${TAC_PYTHON:-}}"
    if [[ -z "$_py" ]] && declare -f _tac_python_path >/dev/null 2>&1
    then
        _py=$(_tac_python_path "${TACTICAL_REPO_ROOT:-.}")
    fi
    # An interpreter that cannot RUN the check is not evidence of compatibility.  This
    # returned 0 (compatible) when none resolved, so on a host whose PATH python3 is
    # broken every projector was attached to every model — measured 2026-11-14 on the CI
    # runner (case 1210: a 5120-dim projector attached to a 4096-dim Bolt-74B).
    # The refusal direction is SKIP, not attach: a missing projector fails loudly on every
    # image request, while a wrong one answers /health and text completions happily.
    # `python3 -c pass` is asked, not `-x`: a resolvable-but-unrunnable interpreter is
    # exactly the runner's shape (it cannot load libpython).
    if [[ -z "$_py" ]] || ! "$_py" -c 'pass' >/dev/null 2>&1
    then
        warn "  projector: no runnable python3 to verify $(basename "$_p_path") — SKIPPING it"
        warn "             rather than attaching one that may not match this model"
        return 1
    fi
    # swallow-ok: non-zero means GGUF metadata proved a mismatch; unreadable/parse errors return 0 below
    "$_py" - "$_m_path" "$_p_path" 2>/dev/null <<'PY'
import struct, sys

def read_kv(path):
    with open(path, "rb") as f:
        data = f.read(65536)
    if len(data) < 24 or data[:4] != b"GGUF":
        return None
    _, _, nkv = struct.unpack_from("<IQQ", data, 4)
    off = 24
    out = {}
    def rstr(o):
        if o + 8 > len(data): raise EOFError
        l, = struct.unpack_from("<Q", data, o); o += 8
        if o + l > len(data): raise EOFError
        return data[o:o + l].decode("utf-8", "replace"), o + l
    def skip(o, vt):
        if vt in (0, 1, 7): return o + 1
        if vt in (2, 3): return o + 2
        if vt in (4, 5, 6): return o + 4
        if vt in (10, 11, 12): return o + 8
        if vt == 8:
            if o + 8 > len(data): raise EOFError
            l, = struct.unpack_from("<Q", data, o)
            return o + 8 + l
        if vt == 9:
            if o + 12 > len(data): raise EOFError
            et, al = struct.unpack_from("<IQ", data, o); o += 12
            sz = {0:1, 1:1, 7:1, 2:2, 3:2, 4:4, 5:4, 6:4, 10:8, 11:8, 12:8}.get(et)
            if sz is not None: return o + sz * al
            for _ in range(al): o = skip(o, et)
            return o
        raise EOFError
    for _ in range(min(nkv, 500)):
        try:
            k, off = rstr(off)
            if off + 4 > len(data): break
            vt, = struct.unpack_from("<I", data, off); off += 4
            if vt == 8: v, off = rstr(off)
            elif vt in (4, 5):
                if off + 4 > len(data): break
                v, = struct.unpack_from("<I", data, off); off += 4
            elif vt in (10, 11):
                if off + 8 > len(data): break
                v, = struct.unpack_from("<Q", data, off); off += 8
            else:
                off = skip(off, vt); continue
            out[k] = v
        except EOFError:
            break
    return out

m_kv = read_kv(sys.argv[1])
p_kv = read_kv(sys.argv[2])
if m_kv is None or p_kv is None:
    sys.exit(0)
p_dim = p_kv.get("clip.vision.projection_dim")
m_arch = m_kv.get("general.architecture", "")
m_emb = m_kv.get(f"{m_arch}.embedding_length")
if m_emb is None:
    m_emb = next((v for k, v in m_kv.items() if k.endswith(".embedding_length")), None)
if isinstance(p_dim, int) and isinstance(m_emb, int) and p_dim != m_emb:
    sys.exit(1)
p_base = (p_kv.get("general.basename") or p_kv.get("general.name") or "").lower().strip()
m_base = (m_kv.get("general.basename") or m_kv.get("general.name") or "").lower().strip()
if p_base and m_base and p_base != m_base and not m_base.startswith(p_base) and not p_base.startswith(m_base):
    sys.exit(1)
sys.exit(0)
PY
}

# ---------------------------------------------------------------------------
# __model_use_build_command
# @description Build the server command array and configure mmap behavior.
# @uses llm_backend, model_path, ctx, batch_size, ubatch_size, threads,
#   gpu_layers, row_flash_attn, fit_target_mb, row_mmap_mode, arch,
#   free_vram_mb, model_bytes, parallel_slots, moe_offload_flag
# @sets cmd, fit_target_mb (finalised), use_no_mmap
# @returns 0 always.
# ---------------------------------------------------------------------------
function __model_use_build_command() {
    cmd=()
    if [[ "$llm_backend" == "native" ]]
    then
        fit_target_mb="${fit_target_mb:-${LLAMA_FIT_TARGET_MB:-1024}}"
        if [[ ! "$fit_target_mb" =~ ^[0-9]+$ ]] || (( fit_target_mb < 0 ))
        then
            fit_target_mb=1024
        fi

        local flash_attn_mode="auto"
        local _flash_attn_setting="${LLAMA_FLASH_ATTN:-${row_flash_attn:-true}}"
        case "${_flash_attn_setting}" in
            true|TRUE|1|yes|YES|on|ON) flash_attn_mode="on" ;;
            false|FALSE|0|no|NO|off|OFF) flash_attn_mode="off" ;;
            *) ;;
        esac

        local kv_offload_flag="--kv-offload"
        case "${LLAMA_OFFLOAD_KQV:-true}" in
            false|FALSE|0|no|NO|off|OFF) kv_offload_flag="--no-kv-offload" ;;
            *) ;;
        esac

        # The KV dtype is resolved ONCE, so the argv and the warnings below cannot
        # disagree about what this lane is actually running.
        local kv_k="${LLAMA_CACHE_TYPE_K:-${row_kv_k:-q8_0}}"
        local kv_v="${LLAMA_CACHE_TYPE_V:-${row_kv_v:-q8_0}}"
        # One combination a default CUDA build cannot serve as written, and it is
        # SILENT at the flag level, so it is said out loud before the launch instead
        # of surfacing as a slow lane: q4_1/q5_0/q5_1 have no flash-attention kernel
        # in a default CUDA build and attention falls back to the CPU unless the build
        # compiles that pair (GGML_CUDA_FA_QUANTS; llama.cpp #28455).
        # The remedy names GGML_CUDA_FA_QUANTS, not the deprecated ALL_QUANTS toggle,
        # which warns on every configure (ggml/cmake/common.cmake:59).
        #
        # The OTHER combination — a quantised V cache with flash attention off — is
        # not warned about here: it is a hard failure (measured 2026-11-11: the server
        # exits at context creation), so __model_use_fit_preflight REFUSES it before
        # the card is taken. A warning here would arrive after the resident lane had
        # already been stopped for a load that cannot succeed.
        # REF: https://vramcalculator.com/llama-cpp-performance-flags/ steps 6-7.
        if [[ "$gpu_layers" != "0" ]]
        then
            local _kv_warn=""
            case "$kv_v" in
                q4_1|q5_0|q5_1)
                    if [[ "$flash_attn_mode" != "off" ]]
                    then
                        _kv_warn="--cache-type-v ${kv_v} has no flash-attention kernel in a"
                        _kv_warn+=" default CUDA build — attention falls back to the CPU"
                        _kv_warn+=" (llama.cpp #28455); use f16/q8_0/q4_0, or compile the"
                        _kv_warn+=" pair via GGML_CUDA_FA_QUANTS"
                    fi
                    ;;
                *) ;;
            esac
            [[ -z "$_kv_warn" ]] || __tac_info "Warning" "[${_kv_warn}]"
        fi

        cmd=("$LLAMA_SERVER_BIN")
        cmd+=("--model" "$model_path" "--port" "$LLM_PORT" "--host" "127.0.0.1")
        # Multimodal projector (v106).  A vision row launched without one is HEALTHY
        # and answers text while every image request fails, so the failure is silent.
        # The download places mmproj*.gguf beside the weights; LLAMA_MMPROJ names
        # another file deliberately.  Bench mode passes neither, because the autotune
        # certifies an argv without a projector and this builder must reproduce it.
        if [[ -z "${__BENCH_MODE:-}" ]]
        then
            local _mmproj="${LLAMA_MMPROJ:-}" _mmdir _cand _vision_like=0
            if [[ -z "$_mmproj" ]]
            then
                _mmdir="$(dirname "$model_path")"
                # A MODEL-NAMED projector wins over a GENERIC one.  The store is shared, so
                # `mmproj-BF16.gguf` / `mmproj-F16.gguf` name no model at all and were tried
                # FIRST for every row: the 931 MB `mmproj-BF16.gguf` sat ahead of every
                # sibling, and a candidate the compatibility check cannot parse reads as
                # compatible, so a generic projector could be attached to a model it was
                # never built for — /health and text completions still answer, and only an
                # image request fails.  `mmproj-<quant>.gguf` is the generic form;
                # `mmproj-<model>-<quant>.gguf` is model-specific and goes first.
                local -a _mm_specific=() _mm_generic=() _mm_ordered=()
                local _mm_cb
                for _cand in "$_mmdir"/mmproj*.gguf
                do
                    [[ -f "$_cand" ]] || continue
                    # Match on the LOWERCASED basename: the store's own generic files are
                    # spelled `mmproj-BF16.gguf` / `mmproj-F16.gguf`, and `=~` is
                    # case-sensitive, so an uppercase pattern here classified them as
                    # model-specific and the ordering above did nothing (measured: the
                    # new case in 90-model-mmproj.bats failed with mmproj-BF16.gguf chosen).
                    _mm_cb="${_cand##*/}"
                    if [[ "${_mm_cb,,}" =~ ^mmproj-(bf16|f16|f32|q[0-9][^/-]*)\.gguf$ ]]
                    then
                        _mm_generic+=("$_cand")
                    else
                        _mm_specific+=("$_cand")
                    fi
                done
                _mm_ordered=("${_mm_specific[@]}" "${_mm_generic[@]}")
                for _cand in "${_mm_ordered[@]}"
                do
                    if [[ -f "$_cand" ]] && {
                        ! declare -F __model_mmproj_compatible >/dev/null 2>&1 \
                        || __model_mmproj_compatible "$model_path" "$_cand"
                    }
                    then
                        _mmproj="$_cand"
                        break
                    fi
                done
            fi
            if [[ -n "$_mmproj" ]]
            then
                if [[ -f "$_mmproj" ]]
                then
                    cmd+=("--mmproj" "$_mmproj")
                else
                    local _mm_msg
                    _mm_msg="[LLAMA_MMPROJ=$_mmproj does not exist - launching WITHOUT a"
                    _mm_msg+=" multimodal projector; image input will fail]"
                    __tac_info "Warning" "$_mm_msg" "$C_Warning"
                fi
            else
                case "${arch,,}" in
                    # The card's own multimodal arm: inkling2 and its loop variant share the
                    # InKling-2Mini vision tower, so an image request on a registered inkling2
                    # GGUF is answered only when a projector is attached (measured from
                    # moeru-ai/Verre-26B-A3B-Preview-1129-GGUF, whose card ships mmproj files
                    # and never states the arch its projector attaches to).
                    qwen2vl|qwen2_vl|qwen25vl|qwen2.5vl|qwen3vl|qwen3_vl|qwen3vlmoe)
                        _vision_like=1 ;;
                    inkling2|inkling2_loop)
                        _vision_like=1 ;;
                    llava*|bakllava|minicpmv*|gemma3*|mllama*|pixtral*|idefics*)
                        _vision_like=1 ;;
                    internvl*|glm4v*|molmo*|ovis*|smolvlm*)
                        _vision_like=1 ;;
                    *) ;;
                esac
                case "${model_path,,}" in
                    *-vl-*|*-vl.*|*_vl*|*vision*|*llava*|*minicpmv*)
                        _vision_like=1 ;;
                    *) ;;
                esac
                if (( _vision_like ))
                then
                    local _vis_msg
                    _vis_msg="[this row reads as a vision model but no mmproj*.gguf sits"
                    _vis_msg+=" beside it - image input will fail; place mmproj-F16.gguf"
                    _vis_msg+=" beside the model or set LLAMA_MMPROJ]"
                    __tac_info "Warning" "$_vis_msg" "$C_Warning"
                fi
            fi
        fi
        cmd+=("--ctx-size" "$ctx")
        cmd+=("--batch-size" "$batch_size" "--ubatch-size" "$ubatch_size")
        cmd+=("--threads" "$threads")
        cmd+=("--n-gpu-layers" "$gpu_layers")
        # Placement decided by __model_use_fit_preflight BEFORE the card was taken:
        # --cpu-moe is the only thing that keeps a MoE's expert weights out of VRAM,
        # and without it `-ngl all` asks the card for the whole file.
        if [[ -n "${moe_offload_flag:-}" ]]
        then
            cmd+=("$moe_offload_flag")
        fi
        if [[ -n "${__BENCH_MODE:-}" ]]; then
            # Bench mode fits by default so an exploratory model still LOADS on the 4 GB
            # card.  That changes what is measured: --fit shrinks the served window
            # (measured 2026-09-16: advertised 8192 served 2048 on a 1.7G model, and the
            # bench correctly flagged the mismatch), and the autotune certifies with
            # `--fit off`.  So a bench of a CERTIFIED row must be able to ask for the
            # certified configuration, or its tps is not comparable with the number in
            # the registry — that is what TAC_BENCH_FIT=off is for (bench-rows.sh sets
            # it).  Unset keeps today's behaviour.
            case "${TAC_BENCH_FIT:-on}" in
                off|OFF|false|FALSE|0|no|NO)
                    cmd+=("--fit" "off") ;;
                *)
                    cmd+=("--fit" "on" "--fit-target" "256") ;;
            esac
        else
            if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" \
               && "${autotuned:-}" == "yes" \
               && -z "${moe_offload_flag:-}" \
               && "${LLAMA_FIT_MODE:-auto}" != "on" ]]
            then
                cmd+=("--fit" "off")
            else
                cmd+=("--fit" "on" "--fit-target" "$fit_target_mb")
            fi
        fi
        cmd+=("--flash-attn" "$flash_attn_mode")
        cmd+=("--jinja")
        cmd+=("$kv_offload_flag")
        cmd+=("--cache-type-k" "$kv_k")
        cmd+=("--cache-type-v" "$kv_v")
        cmd+=("--parallel" "$parallel_slots")
        # ONE KV BUFFER FOR ALL SLOTS.  llama.cpp's default is unified only when the slot
        # count is AUTO; an explicit --parallel N divides ctx by N, so four slots would
        # serve a quarter of the advertised window each.  With -kvu the window stays whole
        # and the slots share it — which is what concurrent agent requests want.
        if (( parallel_slots > 1 ))
        then
            cmd+=("--kv-unified")
        fi
        # Prompt-cache budget (KVCACHE-CONSOLE-PROMPT-CACHE-001).  The SERVE path must
        # pass --cache-ram EXPLICITLY, because llama.cpp's default is 8192 MiB of
        # host RAM per server and nothing here budgets it (see 01-constants.sh,
        # LLAMA_CACHE_RAM_MB, for the number, the memory it sits inside, and the
        # MEASURED cost of 0 — the prefix is re-processed when a slot switches
        # conversations, which several agents sharing one lane do all day).  The
        # systemd lane units repeat the same literal argument — a lane start cannot
        # assume a sourced shell — and tests/unit/23-prompt-cache-and-gpu-classify.bats
        # pins the units, this launcher and 01-constants' default to one number, so
        # "the lane launches with the documented budget" is checkable rather than
        # claimed.  -1 is llama.cpp's "no limit", accepted deliberately and only
        # with that meaning.
        #
        # BENCH MODE DELIBERATELY OMITS THE FLAG, so a validation bench reproduces the
        # argv the autotune CERTIFIES with: the autotune's own spawns pass no
        # --cache-ram — scripts/autotune-model.sh:759-766 (_bench_spawn) and :2194-2200
        # (ttft_probe) — i.e. llama.cpp's default.  That is the recorded decision
        # (01-constants.sh:380-383: changing what a bench server caches "would change
        # what the certified number means") and the bench's stated purpose
        # (bin/bench-rows.sh:80: "off = measure the CERTIFIED configuration").  The two
        # sides must agree BY CONSTRUCTION, and `model bench` shares THIS builder, so
        # this branch is where they are kept in step: the serve arm below emits the
        # flag; a bench run of the same row does not, exactly as the autotune does not.
        #
        # --slot-save-path is deliberately NOT emitted, and the absence is the
        # recorded decision, not an oversight: its default is "disabled" (--help),
        # so "never write slot KV state to disk" is the choice.  Enabling it would
        # today be feedback without an effect — nothing in the fleet drives
        # /slots action=save or action=restore, so the files would be written and
        # never read — and its only plausible home is $TAC_CACHE_DIR (/dev/shm,
        # tmpfs), where persisted state is RAM again, competing with the budget
        # --cache-ram exists to respect.  Enabling it means adding a saver, a
        # restorer and a docs/contracts/state-contracts.yaml entry for the
        # directory, which is a different card.  A test pins the absence.
        if [[ -z "${__BENCH_MODE:-}" ]]
        then
            local cache_ram_mb="${LLAMA_CACHE_RAM_MB:-0}"
            # A lane with a MEASURED budget wins over the global default.  The table lives
            # beside LLAMA_CACHE_RAM_MB in scripts/01-constants.sh, and the lane's unit
            # repeats the same literal because a systemd start cannot assume a sourced shell.
            # The declare -p guard is required: this builder is also extracted and run
            # standalone by tests/unit/23-prompt-cache-and-gpu-classify.bats, which sources
            # no constants and would die on set -u without it.
            if declare -p LLAMA_CACHE_RAM_MB_BY_PORT >/dev/null 2>&1; then
                cache_ram_mb="${LLAMA_CACHE_RAM_MB_BY_PORT[$LLM_PORT]:-$cache_ram_mb}"
            fi
            if [[ ! "$cache_ram_mb" =~ ^([0-9]+|-1)$ ]]
            then
                # The message is built in a variable so the line stays inside the
                # 120-column house limit (tools/count-ratchet.sh item 8.1.8).
                local _cram_msg
                _cram_msg="[LLAMA_CACHE_RAM_MB='${cache_ram_mb}' is not an integer - using 0 (explicit-disable)"
                _cram_msg+=" instead of silently inheriting llama.cpp's unbudgeted 8192 MiB default]"
                __tac_info "Warning" "$_cram_msg" "$C_Warning"
                cache_ram_mb=0
            fi
            cmd+=("--cache-ram" "$cache_ram_mb")
            # --metrics (SWITCH-CONSOLE-METRICS-001): llama.cpp's Prometheus
            # endpoint, served by the SAME listener as the model API.  The argv
            # above binds --host 127.0.0.1, so /metrics is loopback-only and
            # never a wider interface.  SERVE ONLY, inside the same __BENCH_MODE
            # guard as --cache-ram: a validation bench reproduces the CERTIFIED
            # argv, which carries no --metrics either.
            # REF: "The Hidden Cost of LLM Routing: Why Switching Models Costs
            # More" (Nhu Hoang, TDS 2026-10-20) —
            # https://towardsdatascience.com/the-hidden-cost-of-llm-routing-why-switching-models-costs-more/
            # CARD: SWITCH-CONSOLE-METRICS-001
            cmd+=("--metrics")
        fi
        # Speculative decoding (SPEC-DEC-004): verified llama.cpp flags from
        # the registry row / env overrides; empty when disabled.  CPU draft
        # placement by default on the 4 GB card — see __spec_launch_flags.
        # The row's five columns are passed POSITIONALLY: handing a `local` to a
        # callee through dynamic scope is invisible to shellcheck and to the next
        # reader, which is how these went unset for a day (v105).
        mapfile -t _spec_flags < <(__spec_launch_flags \
            "$row_spec_type" "$row_spec_draft_model" "$row_spec_n_max" \
            "$row_spec_ngl" "$row_spec_device")
        (( ${#_spec_flags[@]} > 0 )) && cmd+=("${_spec_flags[@]}")

        # Anti-repetition sampler (BENCH-SAMPLER-001).  Applied HERE so the serve path
        # and the bench path - which both come through this builder, and the autotune,
        # which reads the same registry columns - cannot disagree about the decode
        # policy.  The lookup lives in __model_launch_sampler_flags so it can be tested
        # without building an argv: it keys on the row's `file` (the column 11a matches
        # EXACTLY), never a basename.
        mapfile -t _samp_flags < <(__model_launch_sampler_flags "$file")
        (( ${#_samp_flags[@]} > 0 )) && cmd+=("${_samp_flags[@]}")
    else
        cmd=("$python_bin" "-m" "$LLM_SERVER_MODULE")
        cmd+=("--model" "$model_path" "--port" "$LLM_PORT" "--host" "127.0.0.1")
        cmd+=("--n_ctx" "$ctx")
        cmd+=("--n_batch" "$batch_size" "--n_ubatch" "$ubatch_size")
        cmd+=("--n_threads" "$threads")
        cmd+=("--n_gpu_layers" "$gpu_layers")
        cmd+=("--flash_attn" "${LLAMA_FLASH_ATTN:-true}")
        cmd+=("--offload_kqv" "${LLAMA_OFFLOAD_KQV:-true}")
        cmd+=("--type_k" "$type_k_val")
    fi

    # Engram offload: probe once on every launch path — serve, `model bench`
    # (__BENCH_MODE) and the systemd lane builders all come through here, and the
    # autotune's own probes emit the same flags (phase 2), so every consumer of
    # this argv agrees by construction.  LLM_ENGRAM_OFFLOAD=0 disables detection
    # entirely, so a disabled row also keeps the ordinary no-mmap rules below.  The
    # result exempts the row from the WSL/≥3 GB no-mmap rules: lazy engram paging
    # IS page-cache-friendly, which is what those rules approximate for ordinary
    # large files.
    #
    # The ROW's engram column (51) sits between the env kill-switch and detection:
    # a certified "off" means the autotune measured the pre-offload argv as the
    # winner, so detection, the exemption and the flags all stay off — serve then
    # reproduces exactly what was certified.  "" (never swept) and "on" both fall
    # through to auto-detect.  The lookup is by NAME, not position, so a registry
    # that predates the column reads as "" — auto — rather than misparsing.
    local _engram_detected="" _engram_enabled=1 _engram_row=""
    case "${LLM_ENGRAM_OFFLOAD:-auto}" in
        0|false|FALSE|no|NO|off|OFF) _engram_enabled=0 ;;
        # An explicit 1 is the ops override: it bypasses the row verdict, so a
        # certified "off" can be forced back on for a diagnostic launch.
        1|true|TRUE|yes|YES|on|ON) _engram_enabled=1 ;;
        *)
            if [[ -n "${file:-}" ]]; then
                # No suppression: __llm_registry_field (11a:207) returns 0 for an
                # absent file, an absent column, and an awk failure alike, and its
                # warning is the only signal that the column read broke.  The other
                # five reads in this file call it the same way.
                _engram_row=$(__llm_registry_field "$file" engram)
                [[ "$_engram_row" == "off" ]] && _engram_enabled=0
            fi
            ;;
    esac
    if [[ "$llm_backend" == "native" && "$_engram_enabled" == "1" ]] \
        && __llm_engram_detect "$model_path"
    then
        _engram_detected=1
    fi

    # Adaptive memory-mapping behavior (video-inspired stability tuning).
    use_no_mmap=0
    local no_mmap_mode="${row_mmap_mode:-${LLAMA_NO_MMAP_MODE:-auto}}"
    case "$no_mmap_mode" in
        auto|on|off) ;;
        *) no_mmap_mode="${LLAMA_NO_MMAP_MODE:-auto}" ;;
    esac
    case "$no_mmap_mode" in
        on)
            use_no_mmap=1
            ;;
        off)
            use_no_mmap=0
            ;;
        auto|*)
            if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" \
               && "${TAC_HOST_PROFILE_MODEL_STORE_IS_MOUNT:-1}" == "0" \
               && -z "${moe_offload_flag:-}" \
               && ! "$model_path" =~ -[0-9]{5}-of-[0-9]{5}\.gguf$ ]]
            then
                use_no_mmap=0
            elif [[ "$arch" == *"moe"* ]] || (( free_vram_mb > 0 && free_vram_mb < 1500 ))
            then
                use_no_mmap=1
            elif [[ -n "${_engram_detected:-}" ]]
            then
                # Engram rows keep mmap: --lazy-mode pages the table on demand, so
                # the resident cost the no-mmap rules guard against does not apply.
                # This deliberately precedes the WSL /proc/version check — lazy
                # paging IS the experiment on this box, and LLM_ENGRAM_OFFLOAD=0
                # restores the ordinary guards.
                use_no_mmap=0
            elif grep -qi microsoft /proc/version 2>/dev/null
            then
                use_no_mmap=1
            elif (( model_bytes >= 3000000000 ))
            then
                use_no_mmap=1
            fi
            ;;
    esac

    if (( use_no_mmap ))
    then
        if [[ "$llm_backend" == "native" ]]
        then
            cmd+=("--load-mode" "none")
        else
            cmd+=("--use_mmap" "false")
        fi
    fi

    if [[ "$llm_backend" == "native" && -n "${_engram_detected:-}" ]]
    then
        local -a _engram_flags=()
        # --lazy-mode requires mmap; a lane that still resolved to --load-mode
        # none keeps -ot (CPU placement) but cannot honour lazy paging.
        mapfile -t _engram_flags < <(__llm_engram_flags "$model_path" "$(( 1 - use_no_mmap ))")
        (( ${#_engram_flags[@]} > 0 )) && cmd+=("${_engram_flags[@]}")
    fi
}

# ---------------------------------------------------------------------------
# __model_use_launch_server
# @description Print startup info, launch server with stdin FIFO keeper, save PID.
# @uses cmd, num, name, size, gpu_layers, ctx, batch_size, ubatch_size,
#   parallel_slots, threads, use_no_mmap, llm_backend, free_vram_mb,
#   autotuned, fit_target_mb, __BENCH_MODE
# @sets model_shell_pid; writes active model state to disk.
# @returns 0 always.
# ---------------------------------------------------------------------------
function __model_use_launch_server() {
    local ngl_label="CPU-only"
    (( gpu_layers > 0 )) && ngl_label="ngl=${gpu_layers}"
    local mmap_label="mmap:on"
    (( use_no_mmap )) && mmap_label="mmap:off"
    local start_msg="#${num} ${name} (${size}, ${ngl_label}, ctx ${ctx}, "
    start_msg+="b ${batch_size}/${ubatch_size}, p ${parallel_slots}, ${mmap_label}, t=${threads}, k=${LLAMA_CACHE_TYPE_K:-q8_0})"
    if [[ -z "${__BENCH_MODE:-}" ]]
    then
        __tac_info "Starting" "$start_msg" "$C_Highlight"
        __tac_info "Backend" "[$llm_backend]" "$C_Dim"
    fi

    if [[ -n "${__BENCH_MODE:-}" ]]
    then
        local _bench_vram_label _bench_clock_info
        if [[ "$free_vram_mb" =~ ^[0-9]+$ && "$free_vram_mb" -gt 0 ]]
        then
            _bench_vram_label="${free_vram_mb} MiB"
        else
            _bench_vram_label="unknown"
        fi
        _bench_clock_info=$(__llm_gpu_clock_snapshot)
        local _fit_label="fit:${fit_target_mb}"
        local _autotuned_label=""
        if [[ "${autotuned:-no}" == "yes" ]]
        then
            _autotuned_label="autotuned"
        else
            _autotuned_label="defaults"
        fi
        printf "Using %s params: ctx %s  b %s/%s  p %s  ngl %s  %s\n" \
            "$_autotuned_label" "$ctx" "$batch_size" "$ubatch_size" "$parallel_slots" "$gpu_layers" "$_fit_label"
    fi

    # llama.cpp monitors stdin and will force-shutdown on EOF.
    # We keep stdin open via a FIFO and a dedicated keeper process, then
    # explicitly tear down the keeper when llama-server exits.
    (
        trap '' HUP INT TERM

        # Close all inherited lock file descriptors (from autotune/bench locks)
        # so child processes (stdin keeper, llama-server) don't inherit them.
        local _lock_fd_dir="/proc/${BASHPID:-$$}/fd"
        for _lfd in "${_lock_fd_dir}/"*; do
            _lfdnum="${_lfd##*/}"
            if [[ "$_lfdnum" =~ ^[0-9]+$ ]] && [[ "$_lfdnum" -ge 10 ]]; then
                # swallow-ok: closing an inherited fd that may already be closed
                eval "exec ${_lfdnum}>&-" 2>/dev/null || true
            fi
        # swallow-ok: a glob that matches nothing is not an error; each fd's own result is handled inside the loop
        done 2>/dev/null

        # Clean up orphan FIFOs and keepers from any previous llama-server
        # instance that was killed without running __model_stop.
        local _okf
        for _okf in "$LLM_KEEPER_DIR"/llm-keeper.*.pid; do
            [[ -f "$_okf" ]] || continue
            _okp=$(< "$_okf")
            if [[ "$_okp" =~ ^[0-9]+$ ]]; then
                # swallow-ok: a best-effort TERM to the launch helper; the keeper teardown below waits for the outcome
                kill -TERM "$_okp" 2>/dev/null
            fi
            rm -f "$_okf"
        done
        # swallow-ok: cleanup of a /tmp glob that may match nothing at all
        rm -rf /tmp/llm-stdin.* 2>/dev/null || true

        local stdin_fifo_dir
        stdin_fifo_dir=$(mktemp -d /tmp/llm-stdin.XXXXXX)
        if [[ -z "$stdin_fifo_dir" || ! -d "$stdin_fifo_dir" ]]
        then
            __tac_info "Status" "FAILED OR TIMEOUT - could not allocate stdin fifo directory" "$C_Error"
            exit 1
        fi
        local stdin_fifo="$stdin_fifo_dir/stdin"
        # swallow-ok: the failure IS handled: the row below reports 'could not create stdin fifo' and exits 1
        if ! mkfifo "$stdin_fifo" 2>/dev/null
        then
            # swallow-ok: stdin-fifo cleanup: a second pass has nothing left to remove
            rm -rf "$stdin_fifo_dir" 2>/dev/null || true
            __tac_info "Status" "FAILED OR TIMEOUT - could not create stdin fifo" "$C_Error"
            exit 1
        fi

        # Open FIFO writer and keep it alive without producing data.
        # The keeper writes its PID to a file so __model_stop can kill it
        # directly, preventing orphan sleep processes from accumulating when
        # llama-server is killed abruptly.
        #
        # The keeper self-destructs after 1 hour if orphaned (reparented to
        # init by a SIGKILL on its parent tree). This is a safety net: in
        # normal operation __model_stop kills the keeper directly.
        local stdin_keeper_pid_file="$LLM_KEEPER_DIR/llm-keeper.$$.pid"
        {
            # Run with cwd = keeper dir so an orphan keeper can be attributed
            # back to this console (the fallback reaper matches /proc/PID/cwd).
            # Make sure the directory exists, then do not swallow a failed cd:
            # `|| true` left the keeper in the caller's cwd, where the reaper
            # cannot attribute it.  A failed cd must not END the keeper either
            # (closing fd 3 would EOF llama-server's stdin), so it reports.
            mkdir -p "$LLM_KEEPER_DIR" 2>/dev/null \
                || echo "WARN: could not create keeper dir $LLM_KEEPER_DIR" >&2
            cd "$LLM_KEEPER_DIR" 2>/dev/null \
                || echo "WARN: keeper could not enter $LLM_KEEPER_DIR — the orphan reaper matches /proc/PID/cwd and cannot attribute this keeper" >&2
            exec 3>"$stdin_fifo"
            # The PID file is written by the parent after $! is captured.
            # We just need to keep the FIFO open.
            # sleep 3600 (1 h) — if the parent is killed and we get
            # reparented, we'll eventually die on our own, preventing
            # infinite accumulation.
            sleep 3600
            # If we reach here, we were orphaned — clean up
            # swallow-ok: stdin-fifo cleanup: a second pass has nothing left to remove
            rm -f "$stdin_fifo" "$stdin_keeper_pid_file" 2>/dev/null || true
            # swallow-ok: stdin-fifo directory cleanup: a second pass has nothing left to remove
            rm -rf "$stdin_fifo_dir" 2>/dev/null || true
        # stdout goes to /dev/null: this keeper lives up to an hour and must never
        # hold a caller's pipe (or command-substitution) open — measured 2026-12-09,
        # an orphaned keeper's inherited fd1 wedged `model bench`'s row capture
        # in anon_pipe_read until the sleep expired.
        } >/dev/null &
        local stdin_keeper_pid=$!
        # Write the ACTUAL keeper PID (from $!) to the PID file.
        # Previously we wrote $$ inside the block, which was the parent's PID.
        # This caused __model_stop to kill the wrong process.
        echo "$stdin_keeper_pid" > "$stdin_keeper_pid_file"
        # Also register the PID in the parent's cleanup list if available
        if declare -p bench_cleanup_spawned_pids &>/dev/null
        then
            bench_cleanup_spawned_pids+=("$stdin_keeper_pid")
        fi

        nohup "${cmd[@]}" <"$stdin_fifo" >"$LLM_LOG_FILE" 2>&1
        local server_rc=$?

        # swallow-ok: best-effort keeper teardown; the pid may already be gone
        kill "$stdin_keeper_pid" >/dev/null 2>&1 || true
        # swallow-ok: reaping the keeper: a pid that already exited has nothing to wait for
        wait "$stdin_keeper_pid" 2>/dev/null || true
        rm -f "$stdin_fifo"
        # swallow-ok: stdin-fifo directory cleanup after the keeper exits
        rm -rf "$stdin_fifo_dir" 2>/dev/null || true
        exit "$server_rc"
    # stdout goes to /dev/null with stderr: this subshell lives exactly as long as
    # llama-server does, and its inherited fd1 would otherwise hold a caller's
    # pipe (or command substitution) open until the server exits — measured
    # 2026-12-09, `model bench`'s per-row capture wedged in anon_pipe_read for
    # the whole server lifetime.  The subshell emits nothing on stdout: the
    # server logs to LLM_LOG_FILE and every diagnostic here is >&2.
    ) >/dev/null 2>&1 &
    model_shell_pid=$!
    disown
    # Save the model subshell PID so __model_stop can kill it.
    # Include our own PID to prevent stale PIDs from overlapping runs.
    echo "$model_shell_pid" > "${LLM_MODELSHELL_PID_DIR:-/tmp}/llm-modelshell.$$.pid"

    # The pointer holds the model FILE NAME — the row's identity.  It used to hold the row
    # NUMBER, which `model scan` reassigns: a scan between a launch and a later read
    # silently re-pointed every consumer (status, burn timeout, spec block size, dashboard,
    # the gateway) at a DIFFERENT model, and the scan's own archive pass could then move
    # the model that was actually serving.
    # swallow-ok: the compound's status is what the if tests, so a marker that cannot be written is not ignored
    if ! { echo "$file" > "${ACTIVE_LLM_FILE}.tmp" 2>/dev/null && mv "${ACTIVE_LLM_FILE}.tmp" "$ACTIVE_LLM_FILE"; }
    then
        __tac_info "Warning" "[Could not save state]" "$C_Warning"
    fi
    # Read back the write before this launch is allowed to claim success (card
    # CLAIMED-SUCCESS-WITNESS-001).  The write above only WARNS, and the launch used
    # to carry on to "ONLINE [Port N]" — a success line for a side effect that never
    # landed.  The pointer is what every other consumer resolves the active model
    # through, so a launch that cannot record it is a failed launch, not a warning:
    # tear the just-started server down rather than leave it serving untracked.
    if ! __llm_active_state_recorded "$file"
    then
        # The message is built in a variable so the line stays inside the
        # 120-column house limit (tools/count-ratchet.sh item 8.1.8).
        local _witness_msg
        _witness_msg="[FAILED: the active-model state did not record $file — check that"
        _witness_msg+=" $ACTIVE_LLM_FILE is writable]"
        __tac_info "Error" "$_witness_msg" "$C_Error"
        __llm_server_stop
        # No swallow on the cleanup: a remove that fails here is part of the
        # failure being reported, and it is the line above that says so.
        rm -f "$ACTIVE_LLM_FILE"
        return 1
    fi
}

# ---------------------------------------------------------------------------
# __model_use_switch_notice <elapsed_s> <swap 0|1>
# @description State the cost the launch just paid.  A fresh lane paid a load;
#   a SWAP also discarded the lane's KV state and host prompt cache, so every
#   cached prefix is gone.  Bench mode prints nothing: its output is parsed.
# @uses __BENCH_MODE
# @returns 0 always.
#
# REF: "The Hidden Cost of LLM Routing: Why Switching Models Costs More"
# (Nhu Hoang, TDS 2026-10-20) —
# https://towardsdatascience.com/the-hidden-cost-of-llm-routing-why-switching-models-costs-more/
# CARD: SWITCH-CONSOLE-AFFINITY-001
# ---------------------------------------------------------------------------
function __model_use_switch_notice() {
    [[ -z "${__BENCH_MODE:-}" ]] || return 0
    local elapsed="${1:-0}" swap="${2:-0}" _msg
    if [[ "$swap" == "1" ]]
    then
        _msg="Swap: loaded in ${elapsed}s; the previous model's cached prefixes are gone"
        _msg+=" (KV state + host prompt cache discarded)."
    else
        _msg="Cold start: loaded in ${elapsed}s; this lane has no cached prefixes yet."
    fi
    printf '%s\n' "$_msg"
    return 0
}

# ---------------------------------------------------------------------------
# __model_use_wait_healthy
# @description Wait for server health check, run bench preflight if needed.
# @uses size, gpu_layers, name, num, __BENCH_MODE, ACTIVE_LLM_FILE
# @returns 0 when healthy, 1 on timeout/failure (after cleanup).
# ---------------------------------------------------------------------------
function __model_use_wait_healthy() {
    local _model_swap="${1:-0}" _elapsed_base="${2:-0}"
    local health_timeout
    health_timeout=$(__llm_health_timeout "$size" "$gpu_layers" "$name")
    local _health_elapsed=0
    local _health_progress="silent"
    [[ -n "${__BENCH_MODE:-}" ]] || _health_progress="dots"
    local _wait_rc
    __llm_wait_for_health "$health_timeout" _health_elapsed "$_health_progress" \
        "Loading LLM (health check)" "${model_shell_pid:-}"
    _wait_rc=$?
    if (( _wait_rc == 0 ))
    then
        # The notice reports what the LAUNCH cost, so the caller's pre-launch
        # clock is added to the health loop's own count.  Measured 2026-10-22: a
        # real swap printed "loaded in 0s" because /health answers on the first
        # poll while the model is still loading, so the loop never advanced.
        _health_elapsed=$(( _elapsed_base + _health_elapsed ))
        # swallow-ok: best-effort registry sync: the health wait reports its own result
        __llm_registry_sync_state >/dev/null 2>&1 || true
        # Bench mode: pre-flight a tiny completion to make sure the model slot is
        # actually ready to serve (WSL2: /health returns OK before slot is ready,
        # causing curl 52 on the first real request).
        if [[ -n "${__BENCH_MODE:-}" ]]
        then
            local _preflight='{"messages":[{"role":"user","content":"hi"}],"max_tokens":1,"temperature":0}'
            local _pf_rc
            _pf_rc=$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 2>/dev/null \
                -H 'Content-Type: application/json' \
                -d "$_preflight" "http://127.0.0.1:$LLM_PORT/v1/chat/completions" || echo 0)
            # If preflight didn't get a 200, the slot wasn't ready yet — wait for
            # it to stabilise by polling /health until it sticks.
            if [[ "$_pf_rc" != "200" ]]
            then
                local _pf
                for (( _pf=0; _pf < 60; _pf++ ))
                do
                    sleep 1
                    _pf_rc=$(curl -s -o /dev/null -w '%{http_code}' --max-time 30 2>/dev/null \
                        -H 'Content-Type: application/json' \
                        -d "$_preflight" "http://127.0.0.1:$LLM_PORT/v1/chat/completions" || echo 0)
                    [[ "$_pf_rc" == "200" ]] && break
                done
            fi
        fi
        # Window invariant (2026-09-14): the window a request actually gets must
        # equal the ctx this launch advertises.  --parallel N divides it
        # (kv_unified defaults to false), a --fit reduction can shrink it, and a
        # KV-type change moves it.  Semantics-independent form — advertised ctx
        # == n_ctx_slot — which holds whether or not -kvu is ever enabled.
        # Loud, never suppressed.
        local _props_json _slot_ctx
        _props_json=$(curl -s --max-time 10 "http://127.0.0.1:$LLM_PORT/props" 2>/dev/null || true)
        _slot_ctx=$(printf '%s' "$_props_json" | jq -r '.default_generation_settings.n_ctx // empty' 2>/dev/null || true)
        if [[ "$_slot_ctx" =~ ^[0-9]+$ ]] && (( _slot_ctx != ctx ))
        then
            __tac_info "Warning" \
                "[window mismatch: advertising ctx ${ctx} but the server serves ${_slot_ctx} per request (n_ctx_slot from /props). Check --parallel (N slots DIVIDE the window unless --kv-unified) and --fit.]" \
                "$C_Warning"
            # Non-destructive: a bench-time sidecar note, never a registry write.
            # The mismatch reflects THIS run's GPU contention (other loaded
            # servers eating VRAM), not a re-certified capability — writing it
            # into LLM_REGISTRY would contaminate the autotune-certified ctx
            # with a value that can flap between runs for reasons unrelated to
            # the model itself (2026-09-14).
            if [[ -n "${__BENCH_MODE:-}" ]]
            then
                printf 'advertised=%s served=%s\n' "$ctx" "$_slot_ctx" > "$LLM_WINDOW_MISMATCH_CACHE" 2>/dev/null
            fi
        fi
        # Read back the recorded state immediately before the success line (card
        # CLAIMED-SUCCESS-WITNESS-001).  This is the read-back that makes "ONLINE"
        # mean something: the port answers AND the model this launch started is the
        # one every consumer will resolve.  It is re-asserted here, not only after
        # the write, because the pointer can be removed in between (a concurrent
        # `model stop`, a /dev/shm clean, a failed mv) and the echo is the claim.
        if ! __llm_active_state_recorded "$file"
        then
            __llm_server_stop
            local _witness_msg
            _witness_msg="[FAILED: the server answered but the active-model state does not"
            _witness_msg+=" record $file — refusing to report ONLINE]"
            __tac_info "Error" "$_witness_msg" "$C_Error"
            # No swallows on the cleanup: this branch is already the loud failure,
            # and a remove or sync that also fails belongs in front of the reader.
            rm -f "$ACTIVE_LLM_FILE"
            __llm_registry_sync_state >/dev/null
            return 1
        fi
        [[ -n "${__BENCH_MODE:-}" ]] || __tac_info "Status" "ONLINE [Port $LLM_PORT]" "$C_Success"
        # The ONLINE row says READY; this says what that readiness cost.  The
        # elapsed value is the health wait's own count, passed in deliberately.
        __model_use_switch_notice "$_health_elapsed" "$_model_swap"
        local offload_info
        offload_info=$(grep -oiE 'offload(ing|ed) [0-9]+ .* layers' "$LLM_LOG_FILE" 2>/dev/null | tail -1)
        if [[ -n "$offload_info" ]]
        then
            __tac_info "GPU Offload" "[$offload_info]" "$C_Dim"
        fi
        return 0
    fi

    # Failed startup must not leave a lingering server process.
    __llm_server_stop
    rm -f "$ACTIVE_LLM_FILE"
    # swallow-ok: best-effort registry sync: the health wait reports its own result
    __llm_registry_sync_state >/dev/null 2>&1 || true
    # A server that EXITED is not a timeout, and saying so is the difference between
    # "the box is slow" and "the load failed" (measured 2026-11-07: a cudaMalloc
    # failure at 25 s was reported as FAILED OR TIMEOUT after four minutes of dots).
    if (( _wait_rc == 2 ))
    then
        local _dead_msg="[FAILED: the server exited while loading, before /health"
        _dead_msg+=" answered — the reason is in $LLM_LOG_FILE]"
        [[ -z "${__BENCH_MODE:-}" ]] && __tac_info "Status" "$_dead_msg" "$C_Error"
    else
        [[ -z "${__BENCH_MODE:-}" ]] && __tac_info "Status" "FAILED OR TIMEOUT - check: tail $LLM_LOG_FILE" "$C_Error"
    fi
    return 1
}

# ---------------------------------------------------------------------------
# __model_use (thin orchestrator)
# @description Start a registry model with adaptive llama-server settings
#   and health checks.
# @returns 0 on success, 1 if validation or startup fails.
# ---------------------------------------------------------------------------
function __model_use() {
    # Shared variables — declared local here, populated by helpers via
    # dynamic scope (caller locals are visible to called functions).
    local target num name file size quant_cache arch gpu_layers
    local ctx threads batch_size ubatch_size parallel_slots fit_target_mb
    local row_backend row_mmap_mode row_flash_attn tps autotuned is_default in_vram
    local row_kv_k row_kv_v
    # SPEC-DEC-004 inputs.  __model_use_resolve_model fills these from the row (they
    # were declared and never set until v105, which is why a row's spec columns once
    # reached no launch at all — measured 2026-11-09: row 11 carried spec_type=ngram
    # and spec_n_max=16 while its lane's argv had no spec flag).  They are READ at the
    # __spec_launch_flags call below, passed positionally: the callee's dynamic-scope
    # fallback stays for cache-ram-probe.sh, but a handoff nothing reads is a handoff
    # the next reader cannot see.
    local row_spec_type row_spec_draft_model row_spec_n_max row_spec_ngl row_spec_device
    local model_path model_bytes quant_rating llm_backend python_bin
    local smi_cmd free_vram_mb type_k_val use_no_mmap
    local cmd model_shell_pid moe_offload_flag=""
    # Consumed ONCE at entry, so a launch that fails on any later branch cannot leave
    # the setting behind for the next `model use` in the same shell.
    local _idle_timeout_requested="${TAC_IDLE_TIMEOUT:-}"
    unset TAC_IDLE_TIMEOUT
    # Captured BEFORE the launch stops anything.  The predicate is the MODEL-USE
    # port, not __llm_server_running: that helper scans every llama backend the
    # user owns, so the five resident lanes would make every `model use` claim a
    # swap.  A listener on LLM_PORT is the lane this launch is about to replace.
    local _model_swap=0
    __test_port "$LLM_PORT" && _model_swap=1
    # A monitor from a previous launch would watch the port this launch is about to
    # take; end it first, so exactly one monitor follows one lane.
    __model_idle_release_stop

    __model_use_resolve_model "$@" || return 1
    __model_use_ensure_downloaded || return 1
    __model_use_select_backend || return 1
    # BEFORE the card is taken: an impossible placement must not stop a serving lane.
    __model_use_fit_preflight || return 1
    __model_use_claim_cuda_card || return 1
    # configure_params refuses with rc 21 when the registry row has no autotuned
    # ctx and no --ctx-size was given (AUTOTUNE-002); that refusal must abort the
    # launch, not be discarded and followed by a launch with no certified ctx
    # (card a370221d).
    __model_use_configure_params || return 1
    __model_use_build_command || return 1
    # The launch's own read-back (the active-model pointer) can fail, and a failed
    # launch must not continue into the health wait as if it had started something
    # (card CLAIMED-SUCCESS-WITNESS-001): the subshell is already torn down by then,
    # so the wait would report a timeout for a server that was deliberately stopped.
    # Clock starts BEFORE the launch: the notice reports what the launch cost,
    # and the health loop alone can read 0 s (see __model_use_wait_healthy).
    local _launch_t0=$SECONDS
    __model_use_launch_server || return 1
    __model_use_wait_healthy "$_model_swap" "$(( SECONDS - _launch_t0 ))"
    local _health_rc=$?
    # Only a lane that answered is worth watching: the monitor's clock starts when
    # the model can serve, not when the load began.
    if (( _health_rc == 0 ))
    then
        __model_use_start_idle_release "$_idle_timeout_requested"
    fi
    # Reported AFTER the model is up, so "still operational" is measured with the
    # card already taken — the point of keeping the lane, not a claim about intent.
    __model_use_confirm_kept_lanes
    return $_health_rc
}

# ---------------------------------------------------------------------------
# __model_autotune_help
# @description Print detailed help for model autotune.
# @returns 0 always.
# ---------------------------------------------------------------------------
function __model_autotune_help() {
    echo "Usage: model autotune <N> [--workload chat|legal|agentic|mix]"
    echo "       model autotune all"
    echo ""
    echo "Tests a range of context sizes and batch/ubatch combos to find the"
    echo "optimal configuration for model #N. Saves the best combo (ctx \u00d7 tps)"
    echo "to models.conf as the model's default runtime profile."
    echo ""
    echo "Strategy:"
    echo "  - Context ladder: 4096 \u2192 32768, stops at first level that OOMs"
    echo "  - Batch combos: 1-3 depending on model size"
    echo "  - Parallel always 1 (4GB VRAM limit)"
    echo "  - No --fit flag (projection bug in this llama-server build)"
    echo "  - Full VRAM drain between each test"
    echo ""
    echo "Batch:"
    echo "  model autotune all          Run autotune on all untuned models"
    echo ""
    echo "Examples:"
    echo "  model autotune 3"
    echo "  model autotune 3 --workload legal"
    echo "  model autotune all"
    return 0
}

# ---------------------------------------------------------------------------
# __model_idle_release_stop
# @description End the idle-release monitor watching the current `model use`
#   lane, if one is running.  Safe when there is none.
# @uses LLM_IDLE_PID_FILE
# @returns 0 always.
# ---------------------------------------------------------------------------
function __model_idle_release_stop() {
    local _pid_file="${LLM_IDLE_PID_FILE:-/dev/shm/llm-idle-release.pid}"
    local _pid="" _cmd=""
    if [[ -r "$_pid_file" ]]
    then
        read -r _pid < "$_pid_file" || _pid=""
    fi
    if [[ "$_pid" =~ ^[0-9]+$ ]] && [[ "$_pid" != "$$" ]]
    then
        if [[ -r "/proc/$_pid/cmdline" ]]
        then
            # The monitor's argv carries its own file name, so a recycled pid cannot
            # make a stale record kill an unrelated process.
            _cmd=$(tr '\0' ' ' < "/proc/$_pid/cmdline")
        fi
        if [[ "$_cmd" == *llm-idle-release.sh* ]]
        then
            # swallow-ok: a monitor that already exited is the outcome this seeks
            kill -TERM "$_pid" 2>/dev/null || true
            if [[ -z "${__BENCH_MODE:-}" ]]
            then
                __tac_info "Idle release" "[stopped the monitor (pid $_pid)]" "$C_Dim"
            fi
        fi
    fi
    rm -f "${LLM_IDLE_PID_FILE:-/dev/shm/llm-idle-release.pid}"
}

# ---------------------------------------------------------------------------
# __model_use_start_idle_release
# @description Start the idle-release monitor for the lane this launch started.
#   Called only after /health answers: a monitor started earlier would count the
#   model load as idleness.
# @uses LLM_PORT, LLM_LOG_FILE, LLM_IDLE_PID_FILE, TAC_IDLE_TIMEOUT, __BENCH_MODE
# @returns 0 always; a monitor that cannot start is reported, not hidden.
# ---------------------------------------------------------------------------
function __model_use_start_idle_release() {
    [[ -z "${__BENCH_MODE:-}" ]] || return 0
    # The requested value is passed in by __model_use, which consumes the exported
    # one at entry: a launch that fails early must not leave it set for the next.
    local _timeout="${1:-${LLAMA_IDLE_TIMEOUT_S:-0}}"
    [[ "$_timeout" =~ ^[0-9]+$ ]] || return 0
    (( _timeout > 0 )) || return 0

    local _bin="${LLM_IDLE_RELEASE_BIN:-}"
    if [[ -z "$_bin" ]]
    then
        local _src
        _src="$(readlink -f "${BASH_SOURCE[0]}")"
        _bin="${_src%/*}/../bin/llm-idle-release.sh"
    fi
    if [[ ! -x "$_bin" ]]
    then
        local _msg
        _msg="[idle release requested but $_bin is not executable - the lane will NOT be released]"
        __tac_info "Warning" "$_msg" "$C_Warning"
        return 0
    fi

    # nohup, so closing the terminal does not end the release: an idle lane is
    # usually forgotten precisely because the shell that started it is gone.  Its
    # own output belongs in the lane log, where `mlogs` shows it.
    nohup "$_bin" --port "$LLM_PORT" --timeout "$_timeout" \
        --pid-file "${LLM_IDLE_PID_FILE:-/dev/shm/llm-idle-release.pid}" \
        --log "$LLM_LOG_FILE" >> "$LLM_LOG_FILE" 2>&1 &
    local _mon_pid=$!
    __tac_info "Idle release" \
        "[${_timeout}s with no requests stops this lane (monitor pid ${_mon_pid})]" "$C_Dim"
}

# ---------------------------------------------------------------------------
# __model_stop
# @description Stop the running llama-server process and clear active model state.
# @returns 0 always.
# ---------------------------------------------------------------------------
function __model_stop() {
    __model_idle_release_stop
    __llm_server_stop
    # Release the CUDA card mark this lane took (__model_use_claim_cuda_card) so
    # the watchdog may bring the CUDA lane back.  Left in place when a bench or
    # autotune run owns the card: clearing it would let a second LLM load
    # alongside that run.
    local _cuda_suspend="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
    if [[ -f "${LLM_BENCH_LOCK_FILE:-/tmp/llm-bench.lock}" || -f "${LLM_AUTOTUNE_LOCK_FILE:-/tmp/llm-autotune.lock}" ]]
    then
        __tac_info "CUDA" "card mark left in place (a bench/autotune run owns the card)" "$C_Dim"
    elif _tac_suspend_held "$_cuda_suspend"
    then
        # v62: a LIVE owner holds it — leave it.  Only the holder (or a stale/dead
        # mark, which reads as NOT held) may be cleared here.
        __tac_info "CUDA" "card mark left in place (live owner pid $(_tac_suspend_pid "$_cuda_suspend"))" "$C_Dim"
    else
        rm -f "$_cuda_suspend" 2>/dev/null || true   # swallow-ok: releasing the CAS marker; absent already means released
        __tac_info "CUDA" "card released — the CUDA lane may start again" "$C_Dim"
    fi
    # Kill any lingering stdin keeper processes (sleep-loop bash children)
    # that were orphaned when llama-server was killed.
    local _keeper_pid
    for _keeper_file in "$LLM_KEEPER_DIR"/llm-keeper.*.pid
    do
        [[ -f "$_keeper_file" ]] || continue
        _keeper_pid=$(< "$_keeper_file")
        # A .pid file is a CLAIM, not a fact.  Two checks before signalling: the pid
        # must be alive, and its cmdline must still be the keeper's (`sleep 3600`).
        # Without the second, a pid reused by an unrelated process after the keeper
        # exited would be TERMed — measured by inspection 2.6.3, which found 11d:199
        # checking liveness and this path not.  A pid that fails either check is left
        # alone and the fallback below (cwd-scoped, `sleep 3600` only) still reaps it.
        if [[ "$_keeper_pid" =~ ^[0-9]+$ ]] \
           && kill -0 "$_keeper_pid" 2>/dev/null \
           && [[ "$(tr '\0' ' ' < "/proc/$_keeper_pid/cmdline" 2>/dev/null)" == *"sleep 3600"* ]]
        then
            # swallow-ok: best-effort kill of the keeper: a pid that already exited is the outcome sought
            kill -TERM "$_keeper_pid" 2>/dev/null || true
        fi
        rm -f "$_keeper_file"
    done
    # Fallback for keepers that lost their PID file or were reparented to an
    # unexpected shell by the VS Code terminal relay. Only keepers whose cwd is
    # THIS directory are reaped — a `sleep 3600` belonging elsewhere is left alone.
    local _keeper_line _keeper_ppid _keeper_cmd _keeper_dir
    # /proc/PID/cwd is ALREADY canonical (no trailing slash, symlinks resolved),
    # so a raw LLM_KEEPER_DIR with a trailing slash or a symlinked path would
    # never match and this guard would silently reap nothing. Normalise it once.
    # swallow-ok: the realpath failure falls back to the raw value, and the comment above explains that a path that does not match means this guard reaps NOTHING — the safe direction
    _keeper_dir=$(realpath -m -- "${LLM_KEEPER_DIR:-/tmp}" 2>/dev/null || printf '%s' "${LLM_KEEPER_DIR:-/tmp}")
    while IFS= read -r _keeper_line
    do
        [[ -n "$_keeper_line" ]] || continue
        _keeper_pid=${_keeper_line%% *}
        _keeper_cmd=${_keeper_line#* }
        [[ "$_keeper_pid" =~ ^[0-9]+$ ]] || continue
        [[ "$_keeper_cmd" == *"sleep 3600"* ]] || continue
        # swallow-ok: only keepers whose cwd is this directory are reaped, so an unreadable cwd leaves the keeper ALONE
        [[ "$(readlink "/proc/$_keeper_pid/cwd" 2>/dev/null || true)" == "$_keeper_dir" ]] || continue
        # swallow-ok: an empty ppid means the parent is gone, and __tac_ppid_is_init treats that as orphaned — the keeper is exactly what this reaps
        _keeper_ppid=$(ps -o ppid= -p "$_keeper_pid" 2>/dev/null | tr -d '[:space:]')
        if __tac_ppid_is_init "$_keeper_ppid"
        then
            # swallow-ok: best-effort KILL of a keeper that survived the TERM: an exited pid is the outcome sought
            kill -KILL "$_keeper_pid" 2>/dev/null || true
        fi
    # swallow-ok: a pgrep that matches nothing prints nothing, and the loop then has nothing to do
    done < <(pgrep -af 'sleep 3600' 2>/dev/null || true)
    # Kill the model subshell (the `( ... ) & disown` wrapper from __model_use)
    # and its entire process tree (inner bash, stdin keeper, any children).
    # We kill children before the parent to prevent reparenting to init.
    local _ms_pid _ms_child _ms_depth
    # Kill ALL model subshells from any PID file.
    # We read all /tmp/llm-modelshell.*.pid files (including caller-specific
    # and legacy) and kill every subshell tree found. This handles stale PID
    # files from overlapping/previous runs.
    for _ms_kf in "${LLM_MODELSHELL_PID_DIR:-/tmp}"/llm-modelshell.*.pid \
                  "${LLM_MODELSHELL_PID_DIR:-/tmp}"/llm-modelshell.pid
    do
        [[ -f "$_ms_kf" ]] || continue
        _ms_pid=$(< "$_ms_kf")
        rm -f "$_ms_kf"
        [[ "$_ms_pid" =~ ^[0-9]+$ ]] || continue
        # Kill child tree recursively (up to 4 levels)
        for ((_ms_depth=0; _ms_depth<4; _ms_depth++))
        do
            # swallow-ok: a pgrep that matches nothing prints nothing, and the loop then has nothing to do
            for _ms_child in $(pgrep -P "$_ms_pid" 2>/dev/null || true)
            do
                # swallow-ok: best-effort kill of a bench child; a pid that already exited is the outcome sought
                kill -KILL "$_ms_child" 2>/dev/null || true
            done
        done
        # Kill the parent subshell
        # swallow-ok: best-effort KILL of the bench child that survived the TERM
        kill -KILL "$_ms_pid" 2>/dev/null || true
    done
    rm -f "$ACTIVE_LLM_FILE"
    # swallow-ok: best-effort registry sync: the stop reports its own result
    __llm_registry_sync_state >/dev/null 2>&1 || true

    # ---- GPU memory reclamation ----
    # After killing llama-server, the CUDA driver may hold VRAM for a grace
    # period. We must wait for it to be released before the next model loads,
    # otherwise fragmented memory from the previous run causes OOM.
    local _smi _free_before _free_after _mem_waited _mem_max_wait
    # swallow-ok: an empty resolver takes the branch below that skips the VRAM-release wait, rather than waiting on an unread figure
    _smi=$(__resolve_smi 2>/dev/null || true)
    if [[ -n "$_smi" ]]
    then
        # swallow-ok: a probe that failed is non-numeric, and the numeric test on the next line sends it down the 'cannot measure' path
        _free_before=$(timeout 3 "$_smi" --query-gpu=memory.free --format=csv,noheader,nounits 2>/dev/null | head -1 | tr -d ' ')
        if [[ "$_free_before" =~ ^[0-9]+$ ]]
        then
            _mem_waited=0
            _mem_max_wait=3
            while (( _mem_waited < _mem_max_wait ))
            do
                # swallow-ok: a non-numeric reading breaks the wait loop on the next line, so an unread figure ends the wait rather than being compared
                _free_after=$(timeout 3 "$_smi" --query-gpu=memory.free --format=csv,noheader,nounits 2>/dev/null | head -1 | tr -d ' ')
                [[ "$_free_after" =~ ^[0-9]+$ ]] || break
                (( _free_after <= _free_before )) && break
                _free_before="$_free_after"
                _mem_waited=$(( _mem_waited + 1 ))
            done
        fi
    fi
    # Read back the stop before claiming it (card CLAIMED-SUCCESS-WITNESS-001).
    # "[STOPPED]" used to print unconditionally: __llm_server_stop waits for the
    # processes IT signalled and SIGKILLs the rest, but it never re-queries, so a
    # server that survived (a systemd lane, a second server on the port, a process
    # the sweep could not see) still produced the success line — and the reader
    # then trusts that the card and the port are free.  A stop that did not land is
    # a failure, reported as one.
    if ! __llm_server_gone
    then
        local _stop_msg
        _stop_msg="[FAILED: a llama backend is still running or port $LLM_PORT is still bound"
        _stop_msg+=" — NOT stopped]"
        __tac_info "Error" "$_stop_msg" "$C_Error"
        return 1
    fi
    [[ -z "${__BENCH_MODE:-}" ]] && __tac_info "Llama Server" "[STOPPED]" "$C_Success"
    return 0
}

# ---------------------------------------------------------------------------
# __model_status
# @description Show the currently running model, health, TPS, and build information.
# @returns 0 always.
# ---------------------------------------------------------------------------
function __model_status() {
    local output_mode="human"
    case "${1:-}" in
        --json) output_mode="json" ;;
        --plain) output_mode="plain" ;;
        *) ;;
    esac

    # swallow-ok: best-effort registry sync: the status report carries its own result
    __llm_registry_sync_state >/dev/null 2>&1 || true

    if __llm_server_running && __test_port "$LLM_PORT"
    then
        # The pointer names the model FILE; the row number is resolved from the row for
        # display and for the JSON/plain contract, which still reports active_num.
        local active_num="" active_file=""
        [[ -f "$ACTIVE_LLM_FILE" ]] && active_file=$(< "$ACTIVE_LLM_FILE")
        local entry=""
        local name="" file="" size=""
        if [[ -n "$active_file" ]]
        then
            # swallow-ok: an empty result is the branch tested on the next line: no registry entry means no row number to display
            entry=$(__llm_active_entry 2>/dev/null || true)
            [[ -n "$entry" ]] && active_num=$(printf '%s' "$entry" | cut -d'|' -f1)
        fi
        if [[ -n "$entry" ]]
        then
            local _n _rest
            IFS='|' read -r _n name file size _rest <<< "$entry"
        fi
        local health health_label health_color
        # swallow-ok: the empty result renders as UNHEALTHY in the row below — the fail-safe wording, not a claim of health
        health=$(curl -s --max-time 2 "http://127.0.0.1:$LLM_PORT/health" 2>/dev/null || true)
        if __llm_is_healthy
        then
            health_label="OK"
            health_color="$C_Success"
        else
            health_label="${health:-UNHEALTHY}"
            health_color="$C_Warning"
        fi
        local tps
        # swallow-ok: the trailing ignore is the author's optional marker: an absent cache leaves the field empty rather than failing the report
        tps=$(cat "$LLM_TPS_CACHE" 2>/dev/null) || true
        if [[ "$output_mode" == "json" ]]
        then
            printf '{'
            printf '"online":true,'
            printf '"port":%s,' "$LLM_PORT"
            printf '"active_num":"%s",' "$(__llm_json_escape "$active_num")"
            printf '"active_name":"%s",' "$(__llm_json_escape "$name")"
            printf '"active_file":"%s",' "$(__llm_json_escape "$file")"
            printf '"size":"%s",' "$(__llm_json_escape "$size")"
            printf '"health":"%s",' "$(__llm_json_escape "$health_label")"
            printf '"last_tps":"%s",' "$(__llm_json_escape "$tps")"
            printf '"build":"%s"' "$(__llm_json_escape "$LLAMA_BUILD_VERSION")"
            printf '}\n'
            return 0
        fi
        if [[ "$output_mode" == "plain" ]]
        then
            printf '%s\n' "online=1"
            printf '%s\n' "port=$LLM_PORT"
            printf '%s\n' "active_num=${active_num:-}"
            printf '%s\n' "active_name=${name:-}"
            printf '%s\n' "active_file=${file:-}"
            printf '%s\n' "size=${size:-}"
            printf '%s\n' "health=$health_label"
            printf '%s\n' "last_tps=${tps:-}"
            printf '%s\n' "build=$LLAMA_BUILD_VERSION"
            return 0
        fi
        if [[ -n "$entry" ]]
        then
            __tac_info "Active" "#${active_num} ${name} (${size})" "$C_Success"
        else
            __tac_info "Active" "[Running but unknown model]" "$C_Warning"
        fi
        __tac_info "Health" "$health_label" "$health_color"
        [[ -n "$tps" ]] && __tac_info "Last TPS" "$tps" "$C_Dim"
        __tac_info "Build" "$LLAMA_BUILD_VERSION" "$C_Dim"
        return 0
    fi

    if [[ "$output_mode" == "json" ]]
    then
        printf '{"online":false,"port":%s,"health":"OFFLINE","build":"%s"}\n' \
            "$LLM_PORT" "$(__llm_json_escape "$LLAMA_BUILD_VERSION")"
        return 0
    fi
    if [[ "$output_mode" == "plain" ]]
    then
        printf '%s\n' "online=0"
        printf '%s\n' "port=$LLM_PORT"
        printf '%s\n' "health=OFFLINE"
        printf '%s\n' "build=$LLAMA_BUILD_VERSION"
        return 0
    fi
    __tac_info "Status" "[OFFLINE]" "$C_Dim"
    return 0
}

# ---------------------------------------------------------------------------
# __model_info
# @description Print detailed registry metadata for one model.
# @returns 0 on success, 1 if the target is invalid or missing.
# ---------------------------------------------------------------------------
function __model_info() {
    local target="${1:-}"
    if [[ -z "$target" ]]
    then
        __tac_info "Usage" "[model info <number>]" "$C_Error"
        return 1
    fi
    if [[ ! "$target" =~ ^[0-9]+$ ]]
    then
        __tac_info "Error" "[Not a number: '$target']" "$C_Error"
        return 1
    fi
    local entry
    entry=$(__llm_registry_entry_by_num "$target")
    if [[ -z "$entry" ]]
    then
        __tac_info "Error" "[Model #$target not found]" "$C_Error"
        return 1
    fi
    local num name file size quant_cache arch gpu_layers ctx threads batch ubatch parallel fit_target_mb backend mmap_mode flash_attn tps autotuned is_default in_vram _prefill_tps _p2_ctx _p2_batch _p2_ubatch _p2_tps _p2_prefill
    local _spec_type _spec_draft_model _spec_draft_n_max _spec_draft_ngl \
        _spec_draft_device _spec_accept_len _workload _ttft_ms _bench_ctx \
        _bench_max_chunks _bench_avg_prompt_tokens _repeat_penalty _repeat_last_n \
        meas_load meas_n meas_spread meas_drift meas_state _ctx_policy \
        _llama_build _llama_build_prev _gpu_carve _moe_placement _engram
    # The trailing fields are bound for position only, and marked unread (SC2034)
    # so the positional binding needs no suppression.  The list runs to column 50
    # because meas_state (45) is the registry's own not-certified flag and DEF-024
    # requires `model info` to SURFACE it: before this, the row of an unloadable model
    # printed its FIT and TPS values and said nothing about usability.  47-48 are bound
    # only so 49 lands on gpu_carve — the carve that qualifies the tps figure above it.
    IFS='|' read -r num name file size quant_cache arch gpu_layers gguf_ctx ctx threads \
        batch ubatch parallel fit_target_mb backend mmap_mode flash_attn tps \
        autotuned is_default in_vram _prefill_tps _p2_ctx _p2_batch _p2_ubatch \
        _p2_tps _p2_prefill _spec_type _spec_draft_model _spec_draft_n_max \
        _spec_draft_ngl _spec_draft_device _spec_accept_len _workload _ttft_ms \
        _bench_ctx _bench_max_chunks _bench_avg_prompt_tokens _repeat_penalty \
        _repeat_last_n meas_load meas_n meas_spread meas_drift meas_state \
        _ctx_policy _llama_build _llama_build_prev _gpu_carve _moe_placement _engram <<< "$entry"
    local quant_rating="unknown"
    quant_rating=$(__llm_quant_rating "$file")

    # Explicitly print every models.conf field so schema visibility is complete.
    __tac_info "#" "$num" "$C_Highlight"
    __tac_info "name" "$name" "$C_Success"
    __tac_info "file" "$file" "$C_Text"
    __tac_info "size_gb" "$size" "$C_Text"
    __tac_info "quant_cache" "$quant_cache" "$C_Text"
    __tac_info "quant_rating" "$quant_rating" "$C_Text"
    __tac_info "arch" "$arch" "$C_Text"
    __tac_info "gpu_layers" "$gpu_layers" "$C_Highlight"
    __tac_info "gguf_ctx" "${gguf_ctx:--}" "$C_Dim"
    __tac_info "ctx" "$ctx" "$C_Text"
    __tac_info "threads" "$threads" "$C_Text"
    __tac_info "batch" "$batch" "$C_Text"
    __tac_info "ubatch" "$ubatch" "$C_Text"
    __tac_info "parallel" "$parallel" "$C_Text"
    __tac_info "fit_target_mb" "$fit_target_mb" "$C_Text"
    __tac_info "backend" "$backend" "$C_Text"
    __tac_info "mmap_mode" "${mmap_mode:-auto}" "$C_Text"
    __tac_info "flash_attn" "${flash_attn:-on}" "$C_Text"
    __tac_info "tps" "${tps:--}" "$C_Text"
    # The carve qualifies the tps: the same model certified at 24 GiB and at 32 GiB is two
    # different numbers, so a bare figure without its pool is not comparable to anything.
    [[ -n "${_gpu_carve:-}" ]] && __tac_info "gpu_carve" "${_gpu_carve} MiB" "$C_Text"
    # moe_placement (49): printed only when the row states one, so a GPU-only row stays quiet —
    # but when present it is the difference between "fits the card" and "experts in host RAM",
    # which the tps above cannot show on its own.
    [[ -n "${_moe_placement:-}" ]] && __tac_info "moe_placement" "${_moe_placement}" "$C_Text"
    # engram (51): the certified offload verdict, printed only when the sweep ran —
    # "" means auto-detect at launch, which is the ordinary state and stays quiet.
    [[ -n "${_engram:-}" ]] && __tac_info "engram" "${_engram}" "$C_Text"
    __tac_info "autotuned" "${autotuned:-no}" "$C_Text"
    __tac_info "is_default" "${is_default:-no}" "$C_Text"
    __tac_info "in_vram" "${in_vram:-no}" "$C_Text"
    # DEF-024: the certification state is part of what this row IS.  An `unacceptable`
    # row (the autotune could not load the model at all, or the resume loop capped it)
    # must read as unusable here, not only in a log the operator no longer has.
    __tac_info "meas_state" "${meas_state:--}" \
        "$([ "${meas_state:-}" = "unacceptable" ] && printf '%s' "$C_Error" || printf '%s' "$C_Text")"
    if [[ "${meas_state:-}" == "unacceptable" ]]
    then
        __tac_info "certification" \
            "[NOT CERTIFIED — no working configuration was found for this model; do not select it]" \
            "$C_Error"
    elif [[ -n "${meas_state:-}" && "${meas_state:-}" != "certified" ]]
    then
        __tac_info "certification" \
            "[${meas_state} — retuning advised; the recorded numbers are not a certification]" \
            "$C_Warning"
        # WHY, from the row's own evidence.  The autotune stamps the verdict but the row
        # only stores the numbers behind it, so "indicative" arrived without a reason
        # (measured 2026-12-08: row 1 printed indicative beside tps 50.32 and
        # meas_drift_pct 59.18, and nothing said the two belonged together).
        local _cert_why=""
        if [[ "$meas_drift" =~ ^[0-9]+([.][0-9]+)?$ ]] \
            && awk -v d="$meas_drift" 'BEGIN{exit !(d+0 > 25)}'
        then
            _cert_why="the run's two timed samples disagreed by $(printf '%.1f' "$meas_drift")% (bound 25%)"
        elif [[ "$meas_spread" =~ ^[0-9]+([.][0-9]+)?$ ]] \
            && awk -v s="$meas_spread" 'BEGIN{exit !(s+0 > 25)}'
        then
            _cert_why="the ${meas_n:-?} samples spread $(printf '%.1f' "$meas_spread")% (bound 25%)"
        fi
        if [[ -n "$_cert_why" ]]
        then
            __tac_info "why" "[$_cert_why]" "$C_Warning"
        else
            # A row can be demoted for a reason the schema does not carry — a clamped
            # clock, a clean-room that never settled.  Say so instead of implying the
            # numbers above are the whole story.
            __tac_info "why" "[no failing term is recorded in this row — the run's own log names it]" \
                "$C_Dim"
        fi
        [[ -n "${meas_n:-}" ]] && __tac_info "run" \
            "[${meas_n} samples, spread ${meas_spread:-?}%, load ${meas_load:-?} when this figure was taken]" \
            "$C_Dim"
    fi
    # Capability eval (v187): the last bench/eval rating for this row, broken
    # into its three independent axes — correctness, contract pass ratios, perf.
    # `model report` carries the same join across every row.
    local _eval_out="" _eval_con="" _eval_perf=""
    _eval_out=$(__model_eval_artefact_path "$file" outcomes)
    _eval_con=$(__model_eval_artefact_path "$file" contract)
    _eval_perf=$(__model_eval_artefact_path "$file" perf)
    if [[ -n "$_eval_out" && -f "$_eval_out" ]]
    then
        local _ev_filter _ev_row
        _ev_filter='[(.summary.accuracy // "-"), (.summary.counts.correct // "-"), '
        _ev_filter+='(.summary.counts.incorrect // "-"), (.summary.counts.abstain // "-"), '
        _ev_filter+='(.summary.counts.invalid // "-"), (.summary.cases // "-"), '
        _ev_filter+='((.summary.flaky_cases // []) | length)] | @tsv'
        # swallow-ok: an unreadable outcomes artefact omits the eval_accuracy line in model info
        _ev_row=$(jq -r "$_ev_filter" "$_eval_out" 2>/dev/null) || _ev_row=""
        if [[ -n "$_ev_row" ]]
        then
            local _ev_acc _ev_ok _ev_wrong _ev_abs _ev_inv _ev_cases _ev_flaky
            IFS=$'\t' read -r _ev_acc _ev_ok _ev_wrong _ev_abs _ev_inv _ev_cases _ev_flaky <<< "$_ev_row"
            if [[ "$_ev_acc" =~ ^[0-9]+([.][0-9]+)?$ ]]
            then
                local _ev_pct _ev_detail
                _ev_pct=$(awk -v a="$_ev_acc" 'BEGIN{printf "%d%%", a*100+0.5}')
                _ev_detail="${_ev_ok:-?} ok · ${_ev_wrong:-?} wrong"
                _ev_detail+=" · ${_ev_abs:-?} abstain · ${_ev_inv:-?} invalid / ${_ev_cases:-?}"
                [[ "$_ev_flaky" =~ ^[0-9]+$ ]] && (( _ev_flaky > 0 )) && _ev_detail+=" · ${_ev_flaky} flaky"
                __tac_info "eval_accuracy" "${_ev_pct} (${_ev_detail})" "$C_Text"
            fi
        fi
    fi
    if [[ -n "$_eval_con" && -f "$_eval_con" ]]
    then
        local _ev_con _ev_l _ev_a _ev_pol
        local _ev_contract_filter='[(.legal.passed // "-" | tostring) + "/" + (.legal.probes // "-" | tostring),
            (.agentic.passed // "-" | tostring) + "/" + (.agentic.probes // "-" | tostring),
            (.policy // "strict")] | @tsv'
        # swallow-ok: an unreadable contract artefact omits the eval_contract line in model info
        _ev_con=$(jq -r "$_ev_contract_filter" "$_eval_con" 2>/dev/null) || _ev_con=""
        if [[ -n "$_ev_con" ]]
        then
            IFS=$'\t' read -r _ev_l _ev_a _ev_pol <<< "$_ev_con"
            __tac_info "eval_contract" "legal ${_ev_l:-?} · agentic ${_ev_a:-?} (${_ev_pol:-strict})" "$C_Text"
        fi
    fi
    if [[ -n "$_eval_perf" && -f "$_eval_perf" ]]
    then
        local _ev_perf_fields
        local _ev_perf_filter='[([.workloads[]?.summary.decode_tokens_per_second.median | select(. != null)]
            | sort | .[length/2] // "-"),
            ([.workloads[]?.summary.ttft_ms.p90 | select(. != null)]
            | if length > 0 then max else "-" end),
            (.workloads | length)] | @tsv'
        # swallow-ok: an unreadable perf artefact omits the eval_perf line in model info
        _ev_perf_fields=$(jq -r "$_ev_perf_filter" "$_eval_perf" 2>/dev/null) || _ev_perf_fields=""
        if [[ -n "$_ev_perf_fields" ]]
        then
            local _ev_dec _ev_ttft _ev_nwl
            IFS=$'\t' read -r _ev_dec _ev_ttft _ev_nwl <<< "$_ev_perf_fields"
            if [[ "$_ev_dec" != "-" || "$_ev_ttft" != "-" ]]
            then
                __tac_info "eval_perf" \
                    "decode med ${_ev_dec:-?} tps · ttft p90 max ${_ev_ttft:-?} ms · ${_ev_nwl:-?} workloads" \
                    "$C_Text"
            fi
        fi
    fi
    if [[ -f "$LLAMA_MODEL_DIR/$file" ]]
    then
        __tac_info "On Disk" "[FOUND]" "$C_Success"
    else
        __tac_info "On Disk" "[MISSING]" "$C_Error"
    fi
}

# ---------------------------------------------------------------------------
# ---------------------------------------------------------------------------
# __bench_run_with_timeout — Wrap a command with an overall timeout.
# Kills the entire process group if the timeout is exceeded, preventing runaway
# llama-server or sleep processes from accumulating.
#
# SAFETY: Uses SIGTERM-first with a grace period to let EXIT traps fire.
# SIGKILL is only used as a last resort, and ONLY on the child's own
# process group — never on the parent. This prevents parent process
# EXIT traps (lock file cleanup, model stop) from being bypassed.
# @usage  __bench_run_with_timeout <seconds> <command...>
# @returns 0 if command completes, 124 on timeout.
# ---------------------------------------------------------------------------
function __bench_run_with_timeout() {
    local timeout_s="$1"
    shift
    if (( $# == 0 ))
    then
        __tac_info "Bench" "[Timeout wrapper called without a command]" "$C_Error"
        return 2
    fi
    if [[ ! "$timeout_s" =~ ^[0-9]+$ ]] || (( timeout_s < 1 ))
    then
        timeout_s=120
    fi
    local _monitor_was_on=0
    [[ "$-" == *m* ]] && _monitor_was_on=1
    local _self_pgid=""
    # swallow-ok: an empty pgid makes the SIGKILL guard below refuse to group-kill, which is its safe direction
    _self_pgid=$(ps -o pgid= -p "$$" 2>/dev/null | tr -d ' ')

    local _is_shell_func=0
    if declare -F "$1" >/dev/null 2>&1
    then
        _is_shell_func=1
    fi

    local _bench_runner_script="${TACTICAL_REPO_ROOT:-}/bin/bench-timeout-runner.sh"

    local _bwt_err_fd=""
    exec {_bwt_err_fd}>&2
    if (( _is_shell_func == 1 ))
    then
        local _bench_profile_path="${TACTICAL_PROFILE_PATH:-}"
        if [[ -z "$_bench_profile_path" || ! -f "$_bench_profile_path" ]]
        then
            _bench_profile_path="${TACTICAL_REPO_ROOT:-}/env.sh"
        fi
        # Shell functions cannot be exec'd by setsid directly.  Run them in a dedicated shell
        # process-group when available.  The launcher is BUILT, not branched, so the launch is
        # ONE statement and its marker can sit on the line directly above it: a comment inside
        # the group's backslash continuation is joined to the launch and strips the prelude's
        # `$1`/`$2` (the defect repaired in v160), and a marker above the `if` is not read for
        # a site two levels down.
        # swallow-ok: exporting a function into a subshell; the call below carries the outcome
        declare -fx "$1" 2>/dev/null || true
        (( _monitor_was_on == 1 )) && set +m
        local -a _bwt_launch=()
        if command -v setsid >/dev/null 2>&1
        then
            _bwt_launch=(setsid)
        fi
        _bwt_launch+=(bash -lc "__BENCH_MODE=${__BENCH_MODE:-1} \"\$1\" \"\$2\" \"\${@:3}\"" _)
        _bwt_launch+=("$_bench_runner_script" "$_bench_profile_path" "$@")
        # swallow-ok: interactive bash job-start noise ([1] pid); child stderr kept on _bwt_err_fd
        { "${_bwt_launch[@]}" 2>&"${_bwt_err_fd}" & } 2>/dev/null
    elif command -v setsid >/dev/null 2>&1; then
        (( _monitor_was_on == 1 )) && set +m
        # swallow-ok: suppress interactive bash job-start noise ([1] pid) while keeping child stderr on _bwt_err_fd
        { setsid "$@" 2>&"${_bwt_err_fd}" & } 2>/dev/null
    else
        (( _monitor_was_on == 1 )) && set +m
        # swallow-ok: suppress interactive bash job-start noise ([1] pid) while keeping child stderr on _bwt_err_fd
        { "$@" 2>&"${_bwt_err_fd}" & } 2>/dev/null
    fi
    local cmd_pid=$!
    exec {_bwt_err_fd}>&-
    # swallow-ok: job-control bookkeeping for a process that is already running
    disown "$cmd_pid" 2>/dev/null || true
    __BENCH_TIMEOUT_LAST_PID="$cmd_pid"
    local cmd_pgid=""
    # swallow-ok: an empty pgid falls back to signalling the PID alone, which the phase comments spell out
    cmd_pgid=$(ps -o pgid= -p "$cmd_pid" 2>/dev/null | tr -d ' ')
    local waited=0
    local interval=1
    while (( waited < timeout_s ))
    do
        # swallow-ok: the probe's failure IS the answer: an exited pid needs no signal
        if ! kill -0 "$cmd_pid" 2>/dev/null
        then
            # swallow-ok: this branch was taken because the child had exited, so there is nothing to wait for — and its status IS returned on the next line
            # swallow-ok: as above: the branch is 'it already exited'
            wait "$cmd_pid" 2>/dev/null
            if (( _monitor_was_on == 1 ))
            then
                # swallow-ok: enabling job control; not every context allows it and the waits below do not need it
                set -m 2>/dev/null || true
            fi
            return $?
        fi
        sleep "$interval"
        waited=$(( waited + interval ))
    done

    # Phase 1 — SIGTERM with grace period (lets EXIT traps fire).
    if [[ -n "$cmd_pgid" ]] && [[ "$cmd_pgid" =~ ^[0-9]+$ ]] && [[ -n "$_self_pgid" ]] && [[ "$cmd_pgid" != "$_self_pgid" ]]
    then
        # swallow-ok: TERM first, then the grace loop re-checks with kill -0; a group already gone is the outcome sought
        kill -TERM -- "-$cmd_pgid" 2>/dev/null || true
    else
        # swallow-ok: the no-pgid fallback for the same TERM, checked by the same grace loop
        kill -TERM -- "$cmd_pid" 2>/dev/null || true
    fi

    # Grace wait: poll for clean exit, giving the child time to run EXIT traps.
    local _grace=10 _g_i
    for (( _g_i=0; _g_i < _grace; _g_i++ ))
    do
        # swallow-ok: the probe's failure IS the answer: an exited pid needs no signal
        if ! kill -0 "$cmd_pid" 2>/dev/null
        then
            wait "$cmd_pid" 2>/dev/null
            if (( _monitor_was_on == 1 ))
            then
                # swallow-ok: enabling job control; not every context allows it and the waits below do not need it
                set -m 2>/dev/null || true
            fi
            return 124
        fi
        sleep 1
    done

    # Phase 2 — SIGKILL only if the child process group is distinct from ours.
    # NEVER send SIGKILL to our own process group — it would kill the parent
    # without triggering EXIT traps, leaving stale lock files.
    if [[ -n "$cmd_pgid" ]] && [[ "$cmd_pgid" =~ ^[0-9]+$ ]] && [[ -n "$_self_pgid" ]] && [[ "$cmd_pgid" != "$_self_pgid" ]]
    then
        # swallow-ok: SIGKILL is uncatchable, so a failure here can only mean the group is already gone
        kill -KILL -- "-$cmd_pgid" 2>/dev/null || true
    elif [[ "$cmd_pgid" =~ ^[0-9]+$ ]] && [[ "$cmd_pgid" == "$_self_pgid" ]]
    then
        # Child shares our PGID — can't safely SIGKILL it without killing
        # ourselves. Just orphan it; our EXIT trap will clean locks anyway.
        :
    else
        # No PGID info — last resort, try killing just the child PID.
        # swallow-ok: the last-resort KILL of the PID alone, on the same uncatchable-signal ground
        kill -KILL -- "$cmd_pid" 2>/dev/null || true
    fi
    # swallow-ok: waiting for a child that may already have been reaped
    wait "$cmd_pid" 2>/dev/null || true
    if (( _monitor_was_on == 1 ))
    then
        # swallow-ok: enabling job control; not every context allows it and the waits below do not need it
        set -m 2>/dev/null || true
    fi
    return 124
}

# __model_bench
# @description Benchmark on-disk models, save TPS results, and restore prior state.
# @returns 0 on success, 1 if the registry or benchmark candidates are unavailable.
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# __autotune_script_path — the autotune entry point FOR THIS CHECKOUT.
#
# The call sites below used to spell "$HOME/github-wsl/ubuntu-console/scripts/autotune-model.sh",
# an absolute path to ONE checkout.  A workflow tree, an installed copy or a second clone
# therefore ran a DIFFERENT autotuner than the one under test — measured 2026-11-02, when a
# fix to autotune-model.sh could not take effect in a bench run because bench invoked the
# other checkout's copy.  This module knows its own directory, so it resolves beside itself.
# ---------------------------------------------------------------------------
function __autotune_script_path() {
    local _dir _name="${1:-autotune-model.sh}"
    _dir=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
    printf '%s\n' "$_dir/$_name"
}

# ---------------------------------------------------------------------------
# __model_autotune_clean_room — run `model autotune` through bin/autotune-rows.sh.
#
# `model autotune N` used to call autotune-model.sh directly: the inner engine, which
# never stops a lane.  With the chat and embed lanes resident it could only refuse its
# VRAM baseline (measured 2026-11-11 09:39: 2983 MiB free of 32768).  The wrapper owns
# the clean room — heavy-job lock, watchdog hold, lane/tenant/runner stop, unsupervised
# server reap, census — and restores everything on exit.  The engine's flags travel as
# the environment the batch already honours: --workload -> LLM_AUTOTUNE_WORKLOAD,
# --allow-contended -> TAC_CONTENDED=1.
# @param $@ <row|file>... | --all-but-done, plus --workload X / --allow-contended
# @returns the wrapper's exit code; 2 on a malformed flag.
# ---------------------------------------------------------------------------
function __model_autotune_clean_room() {
    local _wl="${LLM_AUTOTUNE_WORKLOAD:-}" _cont="${TAC_CONTENDED:-}"
    local -a _rows=()
    while (( $# > 0 ))
    do
        case "$1" in
            --workload)
                if [[ -z "${2:-}" ]]
                then
                    if declare -f __tac_info >/dev/null 2>&1
                    then
                        __tac_info "Error" "[--workload needs a value (chat|legal|agentic|mix)]" "${C_Error:-}"
                    else
                        printf 'Error: [--workload needs a value (chat|legal|agentic|mix)]\n'
                    fi
                    # Exit 2: invalid argument (missing workload parameter value)
                    return 2
                fi
                _wl="$2"
                shift 2
                ;;
            --allow-contended) _cont=1; shift ;;
            *) _rows+=("$1"); shift ;;
        esac
    done
    if (( ${#_rows[@]} == 0 ))
    then
        __model_autotune_help
        # Exit 2: missing required row/file argument
        return 2
    fi
    if [[ "$_cont" == "1" ]]
    then
        LLM_AUTOTUNE_WORKLOAD="${_wl:-chat}" TAC_CONTENDED=1 \
            bash "$(__autotune_script_path ../bin/autotune-rows.sh)" "${_rows[@]}" 2>&1
    else
        LLM_AUTOTUNE_WORKLOAD="${_wl:-chat}" \
            bash "$(__autotune_script_path ../bin/autotune-rows.sh)" "${_rows[@]}" 2>&1
    fi
}

# ---------------------------------------------------------------------------
# __bench_build_identity — the build a throughput number came from
# @description Echo four TAB-separated fields: driver, cuda, build, arch.
# @returns 0 always.  An unreadable field is echoed as "unknown", never as empty.
#
# Read once per bench run, not per row: the file is written when the run ends, so this
# costs one nvidia-smi, one --version and one strings over the CUDA backend library.
# Measured on this box 2026-11-04: 621.12 / 13.5 / commit 3c809f4 / sm_121.
# ---------------------------------------------------------------------------
function __bench_build_identity() {
    local _drv="unknown" _cuda="unknown" _build="unknown" _arch="unknown"
    local _out=""

    # swallow-ok: a host without nvidia-smi gets "unknown" fields, not a refused bench.
    if command -v nvidia-smi >/dev/null 2>&1
    then
        # swallow-ok: no NVIDIA driver is a legitimate reading of "unknown", not a refused bench.
        _out=$(nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -n1)
        [[ -n "$_out" ]] && _drv="$_out"
        # The banner names it "CUDA Version" on older drivers, "CUDA UMD Version" now.
        # swallow-ok: the banner is informational; its absence yields "unknown", not a refusal.
        _out=$(nvidia-smi 2>/dev/null | grep -oE 'CUDA (UMD )?Version: *[0-9]+(\.[0-9]+)*' | head -n1)
        _out="${_out##*: }"
        [[ -n "$_out" ]] && _cuda="$_out"
    fi

    local _bin="${LLAMA_SERVER_BIN:-}"
    if [[ -n "$_bin" && -x "$_bin" ]]
    then
        # --version writes to STDERR, not stdout: measured 2026-11-04, and the first
        # version of this probe read the wrong stream and recorded "unknown" while the
        # binary answered perfectly.
        _out=$(timeout 10 "$_bin" --version 2>&1 | grep -oE 'commit [0-9a-f]+' | head -n1)
        [[ -n "$_out" ]] && _build="${_out#commit }"
        local _lib
        _lib="$(dirname "$_bin")/libggml-cuda.so"
        # swallow-ok: a missing "strings" is answered by the elif branch below, not hidden.
        if [[ -r "$_lib" ]] && command -v strings >/dev/null 2>&1
        then
            # Arch targets are baked in at build time.  An empty set is the failure this
            # column exists to make visible, so it is named rather than left blank.
            # swallow-ok: an unreadable library is reported as "unreadable" further down.
            _out=$(timeout 20 strings "$_lib" 2>/dev/null | grep -oE 'sm_[0-9]+' | sort -u | paste -sd, -)
            [[ -n "$_out" ]] && _arch="$_out"
        elif [[ -r "$_lib" ]]
        then
            _arch="unreadable"
        else
            _arch="no-cuda-lib"
        fi
    fi

    printf '%s\t%s\t%s\t%s\n' "$_drv" "$_cuda" "$_build" "$_arch"
}

# ---------------------------------------------------------------------------
# __bench_autotune_failure_why <result-file> <rc> — WHY an autotune failed, in the
# autotuner's own words.  DEF-024: the bench used to print "(no working config)" for
# EVERY non-zero return, including the measured case where the autotuner had refused
# before launching anything ("VRAM baseline not cleared — 27626 MiB still held").
# Reads the key=value result file the autotuner writes when LLM_AUTOTUNE_RESULT_FILE
# is set; when it is absent it says so instead of inventing a cause.
# @stdout a single-line reason. @returns 0 when a result file was read, 1 otherwise.
# ---------------------------------------------------------------------------
function __bench_autotune_failure_why() {
    local _f="${1:-}" _rc="${2:-1}" _stage="" _reason="" _detail="" _line=""
    if [[ -z "$_f" || ! -r "$_f" ]]; then
        printf 'rc=%s, no result recorded — see the autotune output above' "$_rc"
        return 1
    fi
    while IFS= read -r _line
    do
        case "$_line" in
            # Three fixed keys and nothing else: this reads the file the autotuner writes,
            # so the arms are exhaustive for that format rather than for any input.
            stage=*) _stage="${_line#stage=}" ;;
            reason=*) _reason="${_line#reason=}" ;;
            detail=*) _detail="${_line#detail=}" ;;
        esac
    done < "$_f"
    [[ -n "$_reason" ]] || _reason="unclassified failure (the autotuner recorded no reason)"
    # The detail is the fact the caller would otherwise have to scroll up for — e.g. the
    # 27626 MiB a foreign lane still held when the measured refusal fired.  Bounded so one
    # failure cannot grow the summary line without limit.
    _detail="${_detail:0:160}"
    local _suffix=""
    [[ -n "$_detail" ]] && _suffix=" — ${_detail}"
    case "$_stage" in
        preflight) printf 'refused BEFORE any launch: %s%s' "$_reason" "$_suffix" ;;
        guarded)   printf 'halted mid-row, after probes that measured: %s%s' "$_reason" "$_suffix" ;;
        launch)    printf '%s — no working configuration%s' "$_reason" "$_suffix" ;;
        collapse)  printf 'tps collapsed mid-row — %s%s' "$_reason" "$_suffix" ;;
        *)         printf '%s%s' "$_reason" "$_suffix" ;;
    esac
    return 0
}

# __bench_heavy_lock_acquire — acquire the global heavy-job lock when not already held.
# Opens the lock into the caller's `_bench_heavy_fd` (name passed as $1, by reference, so
# the caller can gate its own release on it — see v146), sets caller-scoped
# _bench_acquired_heavy=1 and exports HEAVY_JOB_HELD=1.
# Returns 0 on success (or re-entrant pass-through), 1 on open failure, 3 on lock timeout.
function __bench_heavy_lock_acquire() {
    # The nameref must NOT be called _bench_heavy_fd: bash warns "circular name
    # reference" when a nameref's own name matches its target, and the warning is
    # the only thing that would tell us the indirection had gone wrong.
    local -n _bench_heavy_fd_ref="$1"
    shift
    local _lock="${HEAVY_JOB_LOCK:-/tmp/heavy-job.lock}"
    local _wait="${LLM_BENCH_HEAVY_LOCK_WAIT_SECONDS:-}"
    if [[ -n "${HEAVY_JOB_HELD:-}" ]] || ! command -v flock >/dev/null 2>&1
    then
        return 0
    fi
    if ! exec {_bench_heavy_fd_ref}>"$_lock"
    then
        __tac_info "Bench" "[Unable to open heavy-job lock: $_lock]" "$C_Error"
        return 1
    fi
    if [[ -n "$_wait" ]]
    then
        if ! flock -x -w "$_wait" "$_bench_heavy_fd_ref"
        then
            __tac_info "Bench" "[Heavy-job lock still busy after ${_wait}s]" "$C_Error"
            exec {_bench_heavy_fd_ref}>&-
            # Exit 3: matches bin/heavy-job lock-timeout status
            return 3
        fi
    elif ! flock -x -n "$_bench_heavy_fd_ref"
    then
        __tac_info "Bench" "[Waiting for box-wide heavy-job lock ($_lock)...]" "$C_Warning"
        flock -x "$_bench_heavy_fd_ref"
    fi
    local _note
    _note="pid=$$ started=$(date -Is) cmd=model bench $*"
    # swallow-ok: advisory last-holder record; flock owns the lock even if write fails
    printf '%s\n' "$_note" > "$_lock" 2>/dev/null || true
    export HEAVY_JOB_HELD=1
    _bench_acquired_heavy=1
    return 0
}

# __bench_heavy_lock_release — release the global heavy-job lock if this bench acquired it.
function __bench_heavy_lock_release() {
    if (( ${_bench_acquired_heavy:-0} == 1 ))
    then
        # swallow-ok: releasing the heavy-job lock; releasing twice is harmless
        flock -u "$_bench_heavy_fd" 2>/dev/null || true
        # swallow-ok: closing the heavy-job lock fd; closing twice is harmless
        exec {_bench_heavy_fd}>&- 2>/dev/null || true
        unset HEAVY_JOB_HELD
        _bench_acquired_heavy=0
    fi
}

# __bench_eval_enabled — is the capability-eval stage on for this bench run?
# DEFAULT ON (v187): a bench row's rating is the point of the run.  The v179
# opt-in existed because the stage curled whatever answered
# 127.0.0.1:$LLM_PORT; __bench_eval_row's served-model identity guard now names
# a mismatched endpoint and skips instead of scoring it, which is the check the
# opt-in was protecting.  LLM_BENCH_EVAL=0 / `model bench --no-eval` restores
# the speed-only bench, and --eval-only runs the stage without the burn.
# Top-level (not inside __model_bench) because the evals-TSV init calls it before
# the inner __bench_* helper definitions execute.
function __bench_eval_enabled() {
    case "${LLM_BENCH_EVAL:-1}" in
        0|false|no|off) return 1 ;;
        *) return 0 ;;
    esac
}

# __bench_eval_python — the .venv interpreter the eval tools run under (AGENTS §2).
function __bench_eval_python() {
    if [[ -n "${TAC_PYTHON:-}" && -x "${TAC_PYTHON}" ]]
    then
        printf '%s\n' "$TAC_PYTHON"
        return 0
    fi
    if declare -f _tac_python_path >/dev/null 2>&1
    then
        _tac_python_path "${TACTICAL_REPO_ROOT:-.}"
        return 0
    fi
    printf 'python3\n'
}

# __model_bench — bench the selected registry rows one at a time, restoring traps after each.
function __model_bench() {
    local -a bench_selectors=("$@")
    # --eval-only / LLM_BENCH_EVAL_ONLY (v187): rate capability at each row's
    # RECORDED config — no auto-autotune, no burn, no speed TSV.  The eval
    # stage is forced on: an eval-only run that measured nothing would be a
    # no-op, and correctness barely depends on the serving config, so an
    # uncertified row can be rated where a speed figure could not.
    local _bench_eval_only=0
    case "${LLM_BENCH_EVAL_ONLY:-0}" in
        1|true|yes|on) _bench_eval_only=1; export LLM_BENCH_EVAL=1 ;;
    esac
    if [[ ! -f "$LLM_REGISTRY" ]]
    then
        __tac_info "Registry" "[Not found - run 'model scan']" "$C_Error"
        return 1
    fi

    # Upfront first check: refuse immediately if WSL2 GPU adapter is degraded or cycle budget exhausted.
    local _bench_adapter_err=""
    if declare -f _tac_adapter_health_check &>/dev/null
    then
        if ! _bench_adapter_err=$(_tac_adapter_health_check)
        then
            __tac_info "Error" "[WSL2 GPU adapter degraded: ${_bench_adapter_err}]" "$C_Error"
            local _wsl_restart=""
            _wsl_restart="${TAC_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/bin/wsl-restart.sh"
            if [[ -x "$_wsl_restart" && -t 0 ]]
            then
                local _ans=""
                read -r -p "Do you want to restart WSL now? [y/N]: " _ans
                if [[ "$_ans" =~ ^[Yy] ]]
                then
                    __tac_info "Restart" "Arming immediate WSL restart via wsl-restart.sh..." "$C_Highlight"
                    bash "$_wsl_restart" --restart --now --force \
                        --reason "adapter degraded / CUDA cycle budget reached"
                    return 1
                fi
            fi
            __tac_info "Tip" \
                "Run 'bin/wsl-restart.sh --restart --now' or Windows 'wsl --shutdown' to clear adapter state" "$C_Dim"
            return 1
        fi
    fi

    # ---------------------------------------------------------------------------
    # Singleton guard: PID file + flock with stale-process detection.
    # Prevents duplicate bench runs and cleans up after killed processes.
    # ---------------------------------------------------------------------------
    local bench_pid_file="${LLM_BENCH_PID_FILE:-/tmp/llm-bench.pid}"
    local bench_lock_file="${LLM_BENCH_LOCK_FILE:-/tmp/llm-bench.lock}"
    # The MUTEX is a separate, never-unlinked file: flock's guarantee is attached
    # to the inode, so removing the file on release lets a waiter keep the old
    # inode while a third process locks a fresh one — two benches at once.  The
    # $bench_lock_file stays what every existing probe reads: a PID MARKER that
    # exists only while the mutex is held.
    local bench_mutex="${bench_lock_file}.mutex"
    local bench_lock_wait_seconds="${LLM_BENCH_LOCK_WAIT_SECONDS:-5}"
    # The timer suspended for the duration of a bench.  Overridable so a test CAN point it
    # at a name that cannot exist: this bench used to stop and start the REAL user service,
    # and a test run (measured 2026-09-18 14:17:53, journalctl -u llama-watchdog.timer) that
    # starts the scheduler mid-run can disturb a foreign GPU owner's run.
    local bench_watchdog_timer="${LLM_BENCH_WATCHDOG_TIMER:-llama-watchdog.timer}"

    # Clean up any orphaned locks, keepers, and processes from prior runs
    # before attempting to acquire the bench lock.
    __tac_cleanup_stale_locks

    # Box-wide heavy-job serialisation (same lock & order as bin/bench-rows.sh).
    local _bench_heavy_fd="" _bench_acquired_heavy=0 _bench_heavy_rc=0
    __bench_heavy_lock_acquire _bench_heavy_fd "${bench_selectors[@]}" || _bench_heavy_rc=$?
    if (( _bench_heavy_rc != 0 ))
    then
        return "$_bench_heavy_rc"
    fi

    local bench_lock_fd=""
    if command -v flock >/dev/null 2>&1
    then
        if ! exec {bench_lock_fd}>"$bench_mutex"
        then
            __tac_info "Bench" "[Unable to open lock file: $bench_mutex]" "$C_Error"
            __bench_heavy_lock_release
            return 1
        fi
        if ! flock -w "$bench_lock_wait_seconds" "$bench_lock_fd"
        then
            __tac_info "Bench" "[Another bench run is already active (lock: $bench_lock_file)]" "$C_Error"
            exec {bench_lock_fd}>&-
            __bench_heavy_lock_release
            return 1
        fi
        # Write our PID to the lock (cooperative PID tracking)
        echo "$$" > "$bench_lock_file"
    fi

    # Write PID file for stale detection
    echo "$$" > "$bench_pid_file"

    # ---------------------------------------------------------------------------
    # Cleanup trap: kill orphan processes and remove guard files on exit.
    # Handles normal completion, SIGINT (Ctrl+C), and abrupt termination.
    # The EXIT trap fires even under set -e or normal return, so lock files
    # are always cleaned unless the process receives SIGKILL.
    # ---------------------------------------------------------------------------
    local bench_cleanup_spawned_pids=()
    local _bench_cuda_suspend="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
    local _bench_acquired_suspend=0
    local _bench_cleanroom_entered=0
    local __bench_signal_rc=0
    local __bench_cleaned=0
    local __bench_prev_int_trap=""
    local __bench_prev_term_trap=""
    local __bench_prev_exit_trap=""
    # swallow-ok: an empty result means no INT trap was set, and the restore below takes its `trap -` branch for exactly that case
    __bench_prev_int_trap=$(trap -p INT || true)
    # swallow-ok: the same for TERM: the restore below takes the `trap -` branch when there was none
    __bench_prev_term_trap=$(trap -p TERM || true)
    # swallow-ok: the same for EXIT: the restore below takes the `trap -` branch when there was none
    __bench_prev_exit_trap=$(trap -p EXIT 2>/dev/null || true)
    __bench_restore_traps() {
        if [[ -n "$__bench_prev_int_trap" ]]
        then
            eval "$__bench_prev_int_trap"
        else
            trap - INT
        fi
        if [[ -n "$__bench_prev_term_trap" ]]
        then
            eval "$__bench_prev_term_trap"
        else
            trap - TERM
        fi
        if [[ -n "$__bench_prev_exit_trap" ]]
        then
            eval "$__bench_prev_exit_trap"
        else
            trap - EXIT
        fi
    }
    # shellcheck disable=SC2329  # false positive: only referenced from the
    # quoted EXIT/INT/TERM traps below, never called directly. Shellcheck 0.9.0
    # raised the same false positive as SC2317.
    __bench_cleanup() {
        local _exit_code=$?
        if (( __bench_cleaned == 1 ))
        then
            # Preserve original exit code from first call.
            return "$_exit_code"
        fi
        __bench_cleaned=1
        # Kill any subprocesses we spawned
        if (( ${#bench_cleanup_spawned_pids[@]} > 0 ))
        then
            # swallow-ok: cleanup of spawned pids at exit; any of them may be gone already
            kill "${bench_cleanup_spawned_pids[@]}" 2>/dev/null || true
        fi
        # On interrupt/termination, explicitly stop any active model server.
        if (( __bench_signal_rc != 0 ))
        then
            # swallow-ok: a stop performed as part of cleanup must not fail the cleanup
            __model_stop >/dev/null 2>&1 || true
        fi
        # Release the CUDA suspend hold only when this bench run acquired it.
        if (( _bench_acquired_suspend == 1 ))
        then
            if declare -f _tac_suspend_release &>/dev/null
            then
                # swallow-ok: cleanup release of our own hold; an already-removed marker is harmless
                _tac_suspend_release "$_bench_cuda_suspend" >/dev/null 2>&1 || true
            else
                rm -f "$_bench_cuda_suspend"
            fi
            _bench_acquired_suspend=0
        fi
        # Restore clean-room (watchdogs, tenants, CI runners, fleet model) if we entered it.
        if (( _bench_cleanroom_entered == 1 )) && declare -f _tac_cleanroom_restore &>/dev/null
        then
            # swallow-ok: cleanup restore at exit; failures are already reported to stderr
            _tac_cleanroom_restore || true
            _bench_cleanroom_entered=0
        fi
        # Remove guard files (unconditionally — these are /tmp files, safe to rm)
        rm -f "$bench_pid_file"
        if [[ -n "$bench_lock_fd" ]]
        then
            # swallow-ok: releasing the bench lock; releasing it twice is harmless
            flock -u "$bench_lock_fd" 2>/dev/null || true
            # swallow-ok: closing the bench lock fd; closing it twice is harmless
            exec {bench_lock_fd}>&- 2>/dev/null || true
        fi
        rm -f "$bench_lock_file"
        __bench_heavy_lock_release
        # The capability-eval hand-off to the row runner is per-attempt state;
        # do not leave it exported for whatever runs in this shell next.  The
        # eval functions themselves stay defined like every other __bench_*
        # helper — only the export attribute and the env vars are per-run.
        unset __BENCH_EVAL_RUN_ID __BENCH_EVAL_LOG_DIR __BENCH_EVAL_TSV
        __bench_restore_traps
        return "$_exit_code"
    }
    trap '__bench_cleanup' EXIT
    trap '__bench_signal_rc=130; __bench_cleanup; return 130' INT
    trap '__bench_signal_rc=143; __bench_cleanup; return 143' TERM

    local bench_run_id
    bench_run_id=$(date +%Y%m%d_%H%M%S)
    local bench_log_dir="${TAC_CACHE_DIR:-/dev/shm}/llm-bench-logs/${bench_run_id}"
    mkdir -p "$bench_log_dir" 2>/dev/null

    # The capability-eval stage's per-run summary.  Lives under LLM_STATE_DIR
    # (~/.llm), NOT /dev/shm like bench_log_dir: ratings must survive a reboot.
    local _bench_eval_tsv=""
    if __bench_eval_enabled
    then
        _bench_eval_tsv="${LLM_STATE_DIR}/evals/eval_${bench_run_id}.tsv"
        # swallow-ok: an unwritable evals dir downgrades to per-run artefacts only; the bench still runs
        if ! mkdir -p "${LLM_STATE_DIR}/evals" 2>/dev/null
        then
            _bench_eval_tsv=""
        fi
    fi
    if [[ -n "$_bench_eval_tsv" ]]
    then
        local _eval_hdr=$'#\tmodel\tfile\tacc\tcorrect\tincorrect\tabstain\tinvalid'
        _eval_hdr+=$'\tcontract_legal\tcontract_agentic\tperf_decode_med\tttft_p90_ms'
        _eval_hdr+=$'\tnotes'
        # swallow-ok: an unwritable evals file downgrades to per-run artefacts only; the bench still runs
        printf '%s\n' "$_eval_hdr" > "$_bench_eval_tsv" 2>/dev/null || _bench_eval_tsv=""
    fi

    local _bench_watchdog_was_active=0
    # swallow-ok: the probe's failure IS the answer: an inactive timer has nothing to stop
    if systemctl --user is-active --quiet "$bench_watchdog_timer" 2>/dev/null
    then
        _bench_watchdog_was_active=1
        systemctl --user stop "$bench_watchdog_timer" 2>/dev/null
    fi

    # Hold the CUDA suspend marker under this parent bench PID for the whole sweep so
    # child subshells do not stamp short-lived PIDs that read as dead between models.
    if declare -f _tac_suspend_acquire &>/dev/null
    then
        local _bench_acquire_out=""
        # swallow-ok: acquire stdout is debug log; if refused, refusal reason is retrieved via _tac_suspend_pid below
        if _bench_acquire_out=$(_tac_suspend_acquire "$_bench_cuda_suspend" 2>&1)
        then
            _bench_acquired_suspend=1
        # swallow-ok: ancestor check output is debug info; exit code is the verdict
        elif declare -f _tac_suspend_owner_is_ancestor &>/dev/null \
             && _tac_suspend_owner_is_ancestor "$_bench_cuda_suspend" >/dev/null 2>&1
        then
            _bench_acquired_suspend=0
        else
            local _bench_holder=""
            # swallow-ok: pid display only; the live hold refusal below does not depend on it
            _bench_holder=$(_tac_suspend_pid "$_bench_cuda_suspend" 2>/dev/null)
            __tac_info "Error" \
                "[CUDA card is held by a live sweep/bench (owner pid ${_bench_holder:-unknown})]" "$C_Error"
            if (( _bench_watchdog_was_active ))
            then
                # swallow-ok: best-effort watchdog restore on refusal; timer absence is non-fatal
                systemctl --user start "$bench_watchdog_timer" 2>/dev/null
                __tac_info "Watchdog" "Restored" "$C_Dim"
            fi
            __bench_cleanup
            return 1
        fi
    fi

    # Enter clean-room when this bench owns the card so declared tenants (e.g. embedding
    # lane), watchdogs, CI runners, unsupervised CUDA servers, and the primary lane are
    # stopped before any autotune or benchmark probe runs.  A REFUSAL (5 = the GPU is
    # another tenant's) must stop the bench HERE: the enter records no stop, but continuing
    # would measure beside a live foreign run and fail its baseline after the spawn.
    local _bench_cleanroom_rc=0
    # THE CARD MUST BE OURS FIRST (v194): refuse a CI job in flight, or cancel it / wait for
    # it on the operator's word — never measure beside it (Wayne 2026-12-10).
    if declare -f _tac_ci_gate &>/dev/null && ! _tac_ci_gate
    then
        __tac_info "Bench" \
            "[CI is in flight on this box (rc=7) - a row beside it is CONTENDED; nothing measured]" \
            "$C_Error"
        return 7   # 7 = CI in flight; nothing was measured
    fi
    if (( _bench_acquired_suspend == 1 )) && declare -f _tac_cleanroom_enter &>/dev/null
    then
        _tac_cleanroom_enter "${TAC_ROOT:-}" "${LLAMA_CUDA_LANE_UNIT:-}" "" --quiet \
            || _bench_cleanroom_rc=$?
        if (( _bench_cleanroom_rc != 0 ))
        then
            # rc 7 is its own sentence (v186): a CI job IN FLIGHT was left running and nothing
            # was measured, which is not "the clean-room refused" and is not the operator's
            # fault to fix — it clears when the job finishes.
            if (( _bench_cleanroom_rc == 7 ))
            then
                __tac_info "Error" \
                    "[a CI job is IN FLIGHT on this box — NOT benchmarking: a measured row" \
                    "beside it would be CONTENDED; re-run when CI is idle]" "$C_Error"
            else
                __tac_info "Error" \
                    "[the clean-room refused (rc=${_bench_cleanroom_rc}) — NOT benchmarking]" "$C_Error"
            fi
            __bench_cleanup
            return 1
        fi
        _bench_cleanroom_entered=1
    fi

    # Capture the model to restore afterwards as its FILE name (the stable identity): a
    # bench is exactly the window in which a rescan is plausible, and "restore whatever
    # sits at row 26 now" is how the wrong model gets started afterwards.
    local _bench_prev_file=""
    [[ -f "$ACTIVE_LLM_FILE" ]] && _bench_prev_file=$(< "$ACTIVE_LLM_FILE")
    local _bench_clamped=0
    # A QUEUE THAT FAILS THE SAME WAY MUST NOT KEEP GOING (Wayne, 2026-09-10: "after 2
    # consecutive failures, stop and try to fix").  Measured 2026-12-10 12:33-12:47: an
    # 18-row bench measured row 1 and then filed the SAME autotune failure for rows 2-18
    # over 15 minutes, because a VRAM-baseline refusal is rc 1 (skip this row) and never
    # reached the rc-3 halt above.  The counter is CONSECUTIVE, so two unrelated bad rows
    # still let the queue continue; 0 disables the guard.
    local _bench_fail_streak=0 _bench_max_streak="${LLM_BENCH_MAX_CONSECUTIVE_FAILURES:-2}"
    local _bench_halted=0
    [[ "$_bench_max_streak" =~ ^[0-9]+$ ]] || _bench_max_streak=2
    local bench_backend=""
    bench_backend=$(__llm_backend_normalize "${LLM_SERVER_BACKEND:-native}")
    local bench_autotune_mode="unified"
    if [[ -n "${LLM_BENCH_AUTOTUNE_ENGINE:-}" && "${LLM_BENCH_AUTOTUNE_ENGINE}" != "shell" ]]
    then
        __tac_info "Bench" "[Ignoring LLM_BENCH_AUTOTUNE_ENGINE=${LLM_BENCH_AUTOTUNE_ENGINE}; single autotuner mode uses shell]" "$C_Dim"
    fi

    local -a b_num=() b_name=() b_file=() b_size=() b_arch=() b_gpu=() b_tps=() b_notes=()
    local -a b_quant=() b_ctx=()

# __bench_clock_start <log> — sample the SM clock and GPU utilisation while a row runs.
#
# WHY (v154).  Measured 2026-12-02: the Modern Standby clamp holds 663-871 MHz of 3003 while the
# GPU is 87-95% busy and drawing 2 W, and `model bench` recorded those rows as if they were
# measurements (Calme 6.6 vs certified 27.2, LFM3 13.8 vs 96.3).  Autotune has a clock-LEVEL term
# for exactly this; the bench had none.  The probe runs alongside the row and the level is read
# after it, so the row can say "clamped" instead of a tps nobody should compare.
function __bench_clock_start() {
    __BENCH_CLK_LOG="${1:?__bench_clock_start needs a log path}"
    : > "$__BENCH_CLK_LOG"
    (
        while :
        do
            # swallow-ok: a transient smi failure skips one sample; the median needs samples, not every one
            nvidia-smi --query-gpu=clocks.sm,clocks.max.sm,utilization.gpu 2>/dev/null \
                --format=csv,noheader,nounits >> "$__BENCH_CLK_LOG"
            sleep 0.5
        done
    ) &
    __BENCH_CLK_PID=$!
}

# __bench_clock_stop — end the sampler started by __bench_clock_start.
function __bench_clock_stop() {
    if [[ -n "${__BENCH_CLK_PID:-}" ]]
    then
        # swallow-ok: the sampler may have exited on its own; stopping a finished sampler is the state sought
        kill "$__BENCH_CLK_PID" 2>/dev/null
        # swallow-ok: `wait` on an already-reaped sampler has nothing to report
        wait "$__BENCH_CLK_PID" 2>/dev/null
        __BENCH_CLK_PID=""
    fi
}

# __bench_clock_level <log> — median SM clock as a percentage of max over LOADED samples.
# Echoes an integer, or nothing when the row never loaded the card (nothing to judge).
function __bench_clock_level() {
    local _log="$1"
    local -a _pct=()
    if [[ -f "$_log" ]]
    then
        mapfile -t _pct < <(awk -F', *' '$3 + 0 >= 50 && $2 + 0 > 0 { printf "%d\n", ($1 * 100) / $2 }' \
            "$_log" | sort -n)
    fi
    (( ${#_pct[@]} )) || return 0
    printf '%s\n' "${_pct[$((${#_pct[@]} / 2))]}"
}

# __bench_clock_note <log> — set __BENCH_CLK_NOTE to the row's clock verdict (empty = sane).
#
# A CLAMPED CARD IS NOT A MEASUREMENT (Wayne, 2026-12-02: "there is absolutely no point running
# bench when the pc is clamped ... i'd prefer" lifting it).  The level comes from the samples
# taken while THIS row ran, because an idle card reads 2431 of 3003 MHz even while the clamp
# holds 663-871 under load -- an idle probe cannot see the defect.  Below the floor the function
# sets the note the row carries and tries to lift the clamp; the caller stops the run.
#
# OUT-PARAM, NOT STDOUT (v185).  This used to echo the note, so the caller captured it with
# $(...) — and that subshell discarded __bench_row_attempt's __BENCH_ROW_RC with it.
function __bench_clock_note() {
    local _log="$1" _pct _floor
    __BENCH_CLK_NOTE=""
    _pct=$(__bench_clock_level "$_log")
    _floor="${LLM_BENCH_CLOCK_FLOOR_PCT:-60}"
    [[ "$_floor" =~ ^[0-9]+$ ]] || _floor=60
    if [[ ! "$_pct" =~ ^[0-9]+$ ]] || (( _pct >= _floor ))
    then
        return 0
    fi
    __tac_info "Bench" \
        "[card clamped at ${_pct}% of max clock (floor ${_floor}%) - the row is VOID]" "$C_Error"
    if __bench_unclamp
    then
        __tac_info "Bench" "[clock lock accepted - re-run the bench for real numbers]" "$C_Warning"
    else
        __tac_info "Bench" "[no clock control here: this driver refuses --lock AND --reset]" \
            "$C_Warning"
        __tac_info "Bench" "[the clamp is the host's power state - it lifts on the Windows side]" "$C_Warning"
    fi
    __BENCH_CLK_NOTE="VOID: card clamped at ${_pct}% of max clock"
}

# __bench_row_attempt <i> — one run of row <i> plus that attempt's clock verdict.
# SETS TWO GLOBALS: __BENCH_ROW_RC (the runner's rc; 0 means the row ran) and
# __BENCH_CLK_NOTE (the clock verdict; empty when the card is sane).  Extracted so the clamp
# wait can re-run a row without duplicating the launch, the sampler and the cleanup.
#
# CALL IT AS A PLAIN STATEMENT — never in $(...).  It used to echo the note, so the caller
# captured it with a command substitution; that is a subshell, and __BENCH_ROW_RC was assigned
# inside it and thrown away (see v185: every measured row was filed "run failed (rc=)").
function __bench_row_attempt() {
    local _i="$1"
    local _clk_log="$bench_log_dir/.clock-${b_num[$_i]}.log"
    __BENCH_ROW_RC=0
    __BENCH_CLK_NOTE=""
    __bench_clock_start "$_clk_log"
    # The capability eval runs INSIDE the row runner (see __bench_run_single_model):
    # the runner's exit cleanup stops the server it launched, so an eval after
    # __bench_run_with_timeout returns would find the endpoint already gone —
    # measured 2026-12-09, the server was a reparented orphan the runner TERM'd
    # on exit.  The eval functions cross the process boundary as exported
    # definitions; the frame locals they need cross as env vars, and the b_*
    # row arrays are rebuilt inside the runner from the registry row.
    local _row_timeout="$bench_model_timeout"
    if __bench_eval_enabled
    then
        export __BENCH_EVAL_RUN_ID="${bench_run_id:-}"
        export __BENCH_EVAL_LOG_DIR="${bench_log_dir:-}"
        export __BENCH_EVAL_TSV="${_bench_eval_tsv:-}"
        # swallow-ok: exporting function definitions into the runner shell; a
        # failure leaves the eval stage off for the row, not the bench broken
        declare -fx __bench_eval_row __bench_eval_perf __bench_eval_outcomes \
            __bench_eval_contract __bench_eval_summary __bench_clock_level \
            2>/dev/null || true  # swallow-ok: best-effort export
        # The eval phases self-bound, but the row runner must outlive all of
        # them: budget = model timeout + perf + outcomes + contract probes.
        local _evor="${LLM_BENCH_OUTCOMES_REPEAT:-1}"
        [[ "$_evor" =~ ^[0-9]+$ ]] && (( _evor >= 1 )) || _evor=1
        local _evp="${LLM_BENCH_EVAL_PERF_TIMEOUT:-3600}" \
              _evo="${LLM_BENCH_EVAL_OUTCOMES_TIMEOUT:-$(( 2400 * _evor ))}" \
              _evr="${LLM_BENCH_CONTRACT_REPEAT:-3}" \
              _evt="${LLM_BENCH_EVAL_REQUEST_TIMEOUT:-300}"
        [[ "$_evp" =~ ^[0-9]+$ ]] || _evp=3600
        [[ "$_evo" =~ ^[0-9]+$ ]] || _evo=$(( 2400 * _evor ))
        [[ "$_evr" =~ ^[0-9]+$ ]] || _evr=3
        [[ "$_evt" =~ ^[0-9]+$ ]] || _evt=300
        _row_timeout=$(( bench_model_timeout + _evp + _evo + _evr * _evt * 2 + 600 ))
    fi
    __BENCH_ROW_RC=0
    __BENCH_ROW_TIMEOUT="$_row_timeout"
    # >&2 keeps the row transcript OUT of this function's stdout: the caller
    # captures it as the clock note, and any runner output there reads as a
    # clamp — measured 2026-12-09, bench_20261209_001841.tsv filed the whole
    # burn transcript under notes and stamped the row VOID after the wait
    # budget.  stderr keeps the output live for the operator exactly as it
    # was before the capture existed.
    __bench_run_with_timeout "$_row_timeout" __bench_run_single_model "${b_file[$_i]}" >&2 \
        || __BENCH_ROW_RC=$?
    __bench_clock_stop
    if [[ "${__BENCH_TIMEOUT_LAST_PID:-}" =~ ^[0-9]+$ ]]
    then
        bench_cleanup_spawned_pids+=("$__BENCH_TIMEOUT_LAST_PID")
    fi
    __bench_clock_note "$_clk_log"
}

# __bench_rc_reason <rc> <i> — the sentence an attempt earned, printed and echoed.
function __bench_rc_reason() {
    # stdout is the payload (the caller captures it as bench_reason); the
    # operator-facing __tac_info lines go to stderr so they display live
    # instead of landing in the notes column.
    local _rc="$1" _i="$2" _t
    case "$_rc" in
        124) __tac_info "Bench" \
                 "[Timed out after ${__BENCH_ROW_TIMEOUT:-$bench_model_timeout}s for model #${b_num[$_i]}]" \
                 "$C_Error" >&2
             printf 'timed out after %ss\n' "${__BENCH_ROW_TIMEOUT:-$bench_model_timeout}" ;;
        2)   _t=$(__llm_health_timeout "${b_size[$_i]}" "${b_gpu[$_i]}" "${b_name[$_i]}")
             __tac_info "Bench" "[Model did not reach healthy state in ${_t}s]" "$C_Error" >&2
             printf 'never reached healthy in %ss\n' "$_t" ;;
        3)   __tac_info "Bench" "[Burn failed for model #${b_num[$_i]}]" "$C_Error" >&2
             printf 'burn failed\n' ;;
        0)   : ;;
        # An EMPTY rc is not a code that was lost quietly: it names itself, because
        # "(rc=)" in a row note reads as a code that was never set (v185).
        *)   __tac_info "Bench" "[Model run failed for model #${b_num[$_i]} (rc=${_rc:-unknown})]" "$C_Error" >&2
             printf 'run failed (rc=%s)\n' "${_rc:-unknown}" ;;
    esac
}

# __bench_unclamp — try to lift the Modern Standby clock clamp before a row is recorded.
# Setting the clock needs root; the narrow sudoers grant here covers clear_vram.sh only, so this
# attempts the lock, and reports rather than assumes. Returns 0 when the lock was accepted.
function __bench_unclamp() {
    # Absolute by necessity: `nvidia-smi` here is a symlink on ~/.npm-global/bin, which sudo's
    # secure_path does not carry -- `sudo nvidia-smi` answers "command not found" (2026-12-02).
    local _smi="${LLM_NVIDIA_SMI:-/usr/lib/wsl/lib/nvidia-smi}"
    local _helper="${LLM_GPU_CLOCK_LOCK:-/usr/local/sbin/gpu-clock-lock.sh}"
    local _max_sm _want
    # swallow-ok: an unreadable max clock means the clamp cannot be lifted here; the caller reports that
    _max_sm=$("$_smi" --query-gpu=clocks.max.sm --format=csv,noheader,nounits 2>/dev/null | head -1)
    [[ "$_max_sm" =~ ^[0-9]+$ ]] || return 1
    # 200 MHz under the device max: the clamp reads 663-942, and a lock at the exact max is the
    # one the driver is most likely to refuse under thermal load.
    _want=$(( _max_sm - 200 ))
    # A GRANT NAMES A FILE, NOT A COMMAND.  sudoers cannot usefully grant `nvidia-smi -lgc`
    # (PATH aside it needs a password), so the one root operation lives in bin/gpu-clock-lock.sh,
    # which install.sh grants by name and which bounds its own argument to the device's range.
    #
    # RESET FIRST, FORCE SECOND.  Measured 2026-12-02: this driver REFUSES `--lock-gpu-clocks` at
    # any value under WSL (1000 MHz and 2803 MHz both refused, with the card at 2236 by its own
    # DVFS), so a forced lock is the weaker attempt and reset is the one that can work.
    # swallow-ok: a refusal IS the answer when the sudoers entry is absent; the caller prints the grant
    if sudo -n "$_helper" --reset >/dev/null 2>&1
    then
        __tac_info "Bench" "[clock lock cleared - the driver's own DVFS raises it under load]" "$C_Dim"
        return 0
    fi
    # swallow-ok: the forced lock is the fallback attempt; a driver that refuses both is reported below
    if sudo -n "$_helper" "$_want" >/dev/null 2>&1
    then
        __tac_info "Bench" "[clock locked at ${_want} MHz to leave the standby clamp]" "$C_Dim"
        return 0
    fi
    return 1
}

# __bench_eval_row <i> — capability eval for bench row <i> while its server is up.
#
# The bench proves a row LOADS and how fast it decodes; this proves what it can
# DO.  Three measured axes run against the production server __model_use
# launched, using the repo's own tools (no new harness):
#   perf       tools/llm_benchmark.py       — TTFT/prefill/decode percentiles
#                                            over config/bench/workloads.jsonl
#   outcomes   tools/llm_outcome_cases.py   — the 13 held-out right-answer cases
#   contract   tools/llm_task_quality.py    — the same legal/agentic probes
#                                            autotune certifies against
# Artefacts land in $LLM_STATE_DIR/evals/<run>/ (per-run detail), evals/latest/
# (per-model latest), and $LLM_STATE_DIR/outcomes/ — the directory
# tools/llm_selection_report.py already reads.  A per-run evals TSV summarises
# every row.  Every phase is bounded by its own timeout and non-fatal: a failed
# phase is named in the TSV notes column and never aborts the sweep.
# The phases are separate functions (each well under the §18.3 100-line bar) and
# share this frame's locals through dynamic scope — _eval_root, _run_dir, _safe,
# _log, _py, _base, _url, _req_timeout, _served, _notes and the b_* row arrays —
# the same convention the other __bench_* helpers above use.
function __bench_eval_row() {
    local _i="$1"
    __bench_eval_enabled || return 0
    local _num="${b_num[$_i]:-}" _name="${b_name[$_i]:-}" _file="${b_file[$_i]:-}"
    [[ -n "$_file" ]] || return 0

    local _eval_root="${LLM_STATE_DIR}/evals"
    local _run_dir="$_eval_root/${bench_run_id:-manual}"
    # swallow-ok: an unwritable artefact dir skips the stage; the bench row still stands
    if ! mkdir -p "$_run_dir" "$_eval_root/latest" "${LLM_STATE_DIR}/outcomes" 2>/dev/null
    then
        __tac_info "Bench" "[eval artefact dir unavailable — capability eval skipped]" "$C_Warning"
        return 0
    fi
    local _safe="${_file//[^A-Za-z0-9._-]/_}"
    local _log="${bench_log_dir}/eval-${_num}.log"
    local _py
    _py="$(__bench_eval_python)"
    local _base="http://127.0.0.1:${LLM_PORT}"
    local _url="$_base/v1/chat/completions"
    local _req_timeout="${LLM_BENCH_EVAL_REQUEST_TIMEOUT:-300}"
    [[ "$_req_timeout" =~ ^[0-9]+$ ]] || _req_timeout=300
    local _notes=""
    # v184: __bench_run_single_model sets LLM_BENCH_SKIP_PERF when its own read
    # of the still-running clock sampler saw a clamp — name the skip in the TSV
    # so an absent perf profile is explained rather than looking like a failure.
    [[ "${LLM_BENCH_SKIP_PERF:-0}" == "1" ]] &&
        _notes="${_notes:+$_notes; }perf skipped (card clamped)"

    # The id the served endpoint reports is the identity the outcomes artefact
    # records, and the one llm_selection_report.py joins on (basename-normalised
    # there).  An unanswered probe falls back to the file name; the eval still runs.
    local _models=""
    # swallow-ok: an unanswered /v1/models falls back to the file name; the eval still runs
    _models=$(curl -fsS --max-time 10 "$_base/v1/models" 2>/dev/null) || _models=""
    local _served=""
    _served=$(jq -r '.data[0].id // empty' <<< "$_models" 2>>"$_log") || _served=""
    [[ -n "$_served" ]] || _served="${_file##*/}"

    # IDENTITY GUARD (v187): the eval scores whatever answers
    # 127.0.0.1:$LLM_PORT, and the stage is on by default now — so a stale or
    # foreign listener must be NAMED, not scored.  The served id names this
    # row's file when it is the GGUF path/basename the launcher passed; an
    # empty /v1/models already fell back to the file name above, which always
    # matches.  The skip fires only when the endpoint POSITIVELY reports a
    # different .gguf — an alias-style id ("llama3", a display name) cannot
    # prove a mismatch and must not lock the stage out.
    local _served_base="${_served##*/}" _file_base="${_file##*/}"
    if [[ "$_served_base" == *.gguf && "$_served_base" != "$_file_base" \
        && "$_served" != *"$_file_base"* ]]
    then
        _notes="${_notes:+$_notes; }served-model mismatch ('${_served}' vs '${_file##*/}') — eval skipped"
        __tac_info "Bench" "[eval #${_num}: ${_notes}]" "$C_Warning"
        return 0
    fi

    __bench_eval_perf "$_i"
    __bench_eval_outcomes "$_i"
    __bench_eval_contract "$_i"
    __bench_eval_summary

    (( ${#_notes} > 0 )) && __tac_info "Bench" "[eval #${_num}: ${_notes}]" "$C_Warning"
    return 0
}

# __bench_eval_perf <i> — phase 1: throughput profile through tools/llm_benchmark.py.
# Non-fatal: a failed run is named in the notes and the sweep continues.
function __bench_eval_perf() {
    local _i="$1"
    local _wl_file="${TACTICAL_REPO_ROOT}/config/bench/workloads.jsonl"
    [[ "${LLM_BENCH_SKIP_PERF:-0}" != "1" && -f "$_wl_file" ]] || return 0
    local _ctx="${b_ctx[$_i]:-}"
    [[ "$_ctx" =~ ^[0-9]+$ && "$_ctx" -gt 0 ]] || _ctx=4096
    local _rtv="${LLAMA_BUILD_VERSION:-unknown}"
    [[ -n "$_rtv" && "$_rtv" != "unknown" ]] || _rtv="llama.cpp"
    local _rbuild=""
    # swallow-ok: an unreadable build identity records "unknown", a value the artefact accepts
    _rbuild=$(__bench_build_identity 2>/dev/null | cut -f3) || _rbuild=""
    [[ -n "$_rbuild" ]] || _rbuild="unknown"
    local _perf_timeout="${LLM_BENCH_EVAL_PERF_TIMEOUT:-3600}"
    [[ "$_perf_timeout" =~ ^[0-9]+$ ]] || _perf_timeout=3600
    local _perf_json="$_run_dir/${_safe}.perf.json"
    local _perf_rc=0
    __bench_run_with_timeout "$_perf_timeout" \
        env PYTHONPATH="$TACTICAL_REPO_ROOT" "$_py" \
        "$TACTICAL_REPO_ROOT/tools/llm_benchmark.py" run \
        --endpoint "$_base" \
        --workloads "$_wl_file" \
        --output "$_perf_json" --force \
        --model-id "$_served" \
        --model-file "$LLAMA_MODEL_DIR/${b_file[$_i]}" \
        --quantization "${b_quant[$_i]:-unknown}" \
        --runtime-version "$_rtv" \
        --runtime-build "$_rbuild" \
        --context-size "$_ctx" \
        --gpu-index 0 \
        --max-tokens "${LLM_BENCH_EVAL_MAX_TOKENS:-256}" \
        --repetitions "${LLM_BENCH_EVAL_REPETITIONS:-3}" \
        --warmups "${LLM_BENCH_EVAL_WARMUPS:-1}" \
        --concurrency 1 \
        --timeout "$_req_timeout" >>"$_log" 2>&1 || _perf_rc=$?
    if [[ "$_perf_rc" -eq 0 && -f "$_perf_json" ]]
    then
        # swallow-ok: the per-run copy is the artefact of record; latest/ is a convenience
        cp "$_perf_json" "$_eval_root/latest/${_safe}.perf.json" 2>/dev/null || true
    else
        _notes="${_notes:+$_notes; }perf failed (rc=${_perf_rc})"
    fi
    return 0
}

# __bench_eval_outcomes <i> — phase 2: held-out right-answer cases.
function __bench_eval_outcomes() {
    [[ "${LLM_BENCH_SKIP_OUTCOMES:-0}" != "1" ]] || return 0
    local _out_json="$_run_dir/${_safe}.outcomes.json"
    local _out_repeat="${LLM_BENCH_OUTCOMES_REPEAT:-1}"
    [[ "$_out_repeat" =~ ^[0-9]+$ ]] && (( _out_repeat >= 1 )) || _out_repeat=1
    local _out_timeout="${LLM_BENCH_EVAL_OUTCOMES_TIMEOUT:-$(( 2400 * _out_repeat ))}"
    [[ "$_out_timeout" =~ ^[0-9]+$ ]] || _out_timeout=$(( 2400 * _out_repeat ))
    local _out_rc=0
    __bench_run_with_timeout "$_out_timeout" \
        env PYTHONPATH="$TACTICAL_REPO_ROOT" "$_py" \
        "$TACTICAL_REPO_ROOT/tools/llm_outcome_cases.py" --run \
        --base-url "$_base/v1" \
        --model "$_served" \
        --repeat "$_out_repeat" \
        --write "$_out_json" \
        --json \
        --timeout "$_req_timeout" >>"$_log" 2>&1 || _out_rc=$?
    if [[ -f "$_out_json" ]]
    then
        # swallow-ok: the per-run artefact is the record; latest/ is a convenience copy
        cp "$_out_json" "$_eval_root/latest/${_safe}.outcomes.json" 2>/dev/null || true
        # swallow-ok: the outcomes/ copy feeds llm_selection_report.py; the per-run artefact is already saved
        cp "$_out_json" "${LLM_STATE_DIR}/outcomes/${_safe}.json" 2>/dev/null || true
    else
        _notes="${_notes:+$_notes; }outcomes failed (rc=${_out_rc})"
    fi
    return 0
}

# __bench_eval_contract <i> — phase 3: llm_task_quality.py on the autotune probes.
function __bench_eval_contract() {
    [[ "${LLM_BENCH_SKIP_CONTRACT:-0}" != "1" ]] || return 0
    # prompt-sets.sh is a standalone library, not an interactive module — load it
    # on demand through the shared helper, same guard as __model_register_trained.
    if ! type -t __prompt_set_revision >/dev/null
    then
        # swallow-ok: a missing prompt-sets degrades the contract phase to a note, not a failed bench
        __tac_source_submodules "$TACTICAL_REPO_ROOT/scripts" "llm-model" prompt-sets || true
    fi
    local _repeat="${LLM_BENCH_CONTRACT_REPEAT:-3}"
    [[ "$_repeat" =~ ^[0-9]+$ ]] || _repeat=3
    (( _repeat < 1 )) && _repeat=1
    local _payload_filter='{messages:[{role:"user",content:$p}],max_tokens:256,temperature:0}'
    local _work _probe _payload _resp _resp_file _checker_out _got=0
    local -a _con_files=()
    for _work in legal agentic
    do
        case "$_work" in
            legal)   _probe="${PROMPTS_LEGAL[1]:-}" ;;
            agentic) _probe="${PROMPTS_AGENTIC[0]:-}" ;;
        esac
        [[ -n "$_probe" ]] || continue
        _resp_file="$_run_dir/${_safe}.contract.${_work}.responses.jsonl"
        # swallow-ok: an unwritable responses file skips this workload; _got stays 0 and the note says so
        : > "$_resp_file" 2>/dev/null || continue
        _got=0
        local _rep
        for (( _rep=0; _rep < _repeat; _rep++ ))
        do
            # swallow-ok: a payload that cannot be built skips this rep; _got reports the real count
            _payload=$(jq -nc --arg p "$_probe" "$_payload_filter" 2>/dev/null) || _payload=""
            [[ -n "$_payload" ]] || break
            local -a _curl=(curl -fsS --max-time "$_req_timeout" -H "Content-Type: application/json")
            _curl+=(-d "$_payload" "$_url")
            # swallow-ok: a failed probe request is simply not counted; _got reports the real sample size
            _resp=$("${_curl[@]}" 2>/dev/null) || _resp=""
            [[ -n "$_resp" ]] || continue
            # swallow-ok: an unwritable responses file loses this sample; _got still reports requests made
            printf '%s\n' "$_resp" >> "$_resp_file" 2>/dev/null || true
            _got=$(( _got + 1 ))
        done
        if (( _got > 0 ))
        then
            _checker_out="$_run_dir/${_safe}.contract.${_work}.json"
            local -a _tk=("$_py" "$TACTICAL_REPO_ROOT/tools/llm_task_quality.py"
                --workload "$_work" --repeat "$_got" --json)
            # swallow-ok: the checker's exit status IS the verdict; --json output is the artefact either way
            "${_tk[@]}" < "$_resp_file" > "$_checker_out" 2>>"$_log" || true
            _con_files+=("$_checker_out")
        else
            _notes="${_notes:+$_notes; }contract-${_work}: no responses"
        fi
    done
    if (( ${#_con_files[@]} == 0 ))
    then
        _notes="${_notes:+$_notes; }contract produced no verdicts"
        return 0
    fi
    local _con_json="$_run_dir/${_safe}.contract.json"
    "$_py" - "$_run_dir" "$_safe" "$_served" "${_con_files[@]}" <<'PYEOF' > "$_con_json" 2>>"$_log"
import json, os, sys
d, safe, model = sys.argv[1], sys.argv[2], sys.argv[3]
out = {"model": model, "policy": "strict"}
for path in sys.argv[4:]:
    workload = os.path.basename(path).rsplit(".", 2)[-2]
    try:
        with open(path, encoding="utf-8") as handle:
            out[workload] = json.load(handle)
    except Exception as exc:  # a missing verdict file is data, not a crash
        out[workload] = {"error": str(exc)}
print(json.dumps(out))
PYEOF
    # swallow-ok: latest/ is a convenience copy; the per-run artefact is the record
    cp "$_con_json" "$_eval_root/latest/${_safe}.contract.json" 2>/dev/null || true
    return 0
}

# __bench_eval_summary — append one TSV row for the row just evaluated.
function __bench_eval_summary() {
    [[ -n "${_bench_eval_tsv:-}" ]] || return 0
    local _eval_fields=""
    # swallow-ok: the summariser is best-effort — a missing artefact yields dashes, stderr stays out
    _eval_fields=$("$_py" - "$_run_dir" "$_safe" <<'PYEOF' 2>/dev/null
import json, os, sys
d, safe = sys.argv[1], sys.argv[2]
def load(name):
    try:
        with open(os.path.join(d, name), encoding="utf-8") as handle:
            return json.load(handle)
    except Exception:
        return None
out = load(f"{safe}.outcomes.json") or {}
summ = out.get("summary") or {}
counts = summ.get("counts") or {}
acc = summ.get("accuracy")
acc_s = f"{acc:.3f}" if isinstance(acc, (int, float)) else "-"
con = load(f"{safe}.contract.json") or {}
def cfield(workload):
    v = con.get(workload) or {}
    p, n = v.get("passed"), v.get("probes")
    return f"{p}/{n}" if isinstance(p, int) and isinstance(n, int) and n else "-"
perf = load(f"{safe}.perf.json") or {}
dec, ttft = [], []
for w in perf.get("workloads") or []:
    s = w.get("summary") or {}
    dv = (s.get("decode_tokens_per_second") or {}).get("median")
    tv = (s.get("ttft_ms") or {}).get("p90")
    if isinstance(dv, (int, float)):
        dec.append(dv)
    if isinstance(tv, (int, float)):
        ttft.append(tv)
dec_s = f"{sorted(dec)[len(dec) // 2]:.2f}" if dec else "-"
ttft_s = f"{max(ttft):.0f}" if ttft else "-"
print("\t".join([
    acc_s, str(counts.get("correct", "-")), str(counts.get("incorrect", "-")),
    str(counts.get("abstain", "-")), str(counts.get("invalid", "-")),
    cfield("legal"), cfield("agentic"), dec_s, ttft_s,
]))
PYEOF
)
    [[ -n "$_eval_fields" ]] || _eval_fields=$'\t\t\t\t\t\t\t\t'
    local _eval_line
    printf -v _eval_line '%s\t%s\t%s\t%s\t%s' "$_num" "$_name" "$_file" "$_eval_fields" "$_notes"
    # swallow-ok: the TSV is the run's summary; a failed append loses a line, not the artefacts
    printf '%s\n' "$_eval_line" >> "$_bench_eval_tsv" 2>/dev/null || true
    return 0
}

    # NOTE: the __bench_* helpers below are deliberately global.  Bash has no
    # function-local functions, so defining them here registers them for the
    # whole shell; that is required because they are invoked from EXIT/INT/TERM
    # traps and exported into the timeout wrapper's child shell.  They resolve
    # this function's locals through dynamic scope while it is on the stack.
    # shellcheck disable=SC2329  # false positive: passed by name to
    # __bench_run_with_timeout, which runs it in a child shell, so there is no
    # direct call site. Shellcheck 0.9.0 raised the same false positive as SC2317.
    __bench_run_single_model() {
        export __BENCH_MODE=1
        # The bench loop hands over the model FILE name — the identity that survives the
        # wait between selection and this run; __model_use takes a row number, so resolve
        # it HERE rather than carrying a selection-time number across the boundary.
        local bench_ref="$1" bench_num=""
        if [[ "$bench_ref" =~ ^[0-9]+$ ]]
        then
            bench_num="$bench_ref"
        else
            bench_num=$(__llm_registry_row_for_file "$bench_ref" 2>/dev/null || true)
        fi
        if [[ -z "$bench_num" ]]
        then
            __tac_info "Bench" "[Model not in the registry any more: $bench_ref]" "$C_Error"
            return 2
        fi
        if ! __model_use "$bench_num"
        then
            return 2
        fi
        # --eval-only (v187): __model_use already waited for /health, and the
        # row's result is the capability eval — the burn is a TPS measurement
        # this mode deliberately does not take.
        local _row_eval_only=0
        case "${LLM_BENCH_EVAL_ONLY:-0}" in
            1|true|yes|on) _row_eval_only=1 ;;
        esac
        if (( _row_eval_only == 0 )) && ! burn
        then
            return 3
        fi
        # Capability eval while THIS server is up — deliberately inside the row
        # runner: the runner's exit cleanup stops the server it launched, so an
        # eval after __bench_run_with_timeout returns finds the endpoint already
        # gone (measured 2026-12-09).  The b_* arrays and the frame locals the
        # eval phases read are rebuilt here; they resolve through dynamic scope
        # exactly as they did in the parent frame.  A failed eval never changes
        # the row's verdict — every phase bounds itself and lands in notes.
        if __bench_eval_enabled
        then
            local _erow
            # swallow-ok: an unreadable registry row skips the eval; the bench row already stands
            _erow=$(awk -F'|' -v n="$bench_num" '$1==n {print; exit}' "$LLM_REGISTRY" 2>/dev/null) || _erow=""
            if [[ -n "$_erow" ]]
            then
                local _f_num _f_name _f_file _f_size _f_q _f_arch _f_gpu _f_ggufctx _f_ctx _f_rest
                IFS='|' read -r _f_num _f_name _f_file _f_size _f_q _f_arch \
                    _f_gpu _f_ggufctx _f_ctx _f_rest <<< "$_erow"
                local -a b_num=("$_f_num") b_name=("$_f_name") b_file=("$_f_file") \
                    b_ctx=("$_f_ctx") b_quant=("${_f_q%%/*}")
                local bench_run_id="${__BENCH_EVAL_RUN_ID:-manual}"
                local bench_log_dir="${__BENCH_EVAL_LOG_DIR:-${LLM_STATE_DIR:-/tmp}/evals}"
                local _bench_eval_tsv="${__BENCH_EVAL_TSV:-}"
                # The row's VOID verdict only exists AFTER this runner exits, so
                # a clamped card is invisible to the parent-side gate.  The clock
                # sampler is still writing .clock-<num>.log while eval runs —
                # read it here: correctness and contract are clock-independent
                # and still worth recording, but a perf profile taken under a
                # clamp would land depressed TPS in evals/latest/ and could
                # clobber a good prior measurement.  Empty/unreadable reads as
                # sane, mirroring __bench_clock_note.
                local _clk_pct _clk_floor="${LLM_BENCH_CLOCK_FLOOR_PCT:-60}"
                [[ "$_clk_floor" =~ ^[0-9]+$ ]] || _clk_floor=60
                # swallow-ok: an unreadable clock log reads as sane — the same default __bench_clock_note takes
                _clk_pct=$(__bench_clock_level "${bench_log_dir}/.clock-${bench_num}.log" 2>/dev/null) || _clk_pct=""
                if [[ "$_clk_pct" =~ ^[0-9]+$ ]] && (( _clk_pct < _clk_floor ))
                then
                    local LLM_BENCH_SKIP_PERF=1
                    __tac_info "Bench" \
                        "[eval #${bench_num}: card clamped at ${_clk_pct}% of max clock" \
                        "— perf profile skipped, outcomes/contract still run]" \
                        "$C_Warning"
                fi
                # swallow-ok: eval is best-effort by contract; each phase bounds itself
                __bench_eval_row 0 || true
            fi
        fi
        return 0
    }
    local num name file size _quant_cache _arch gpu_layers _gguf_ctx _ctx _threads _batch _ubatch _parallel _fit _backend _mmap _flash_attn _tps _autotuned _is_default _in_vram
    while IFS='|' read -r num name file size _quant_cache _arch gpu_layers _gguf_ctx _ctx _threads _batch _ubatch _parallel _fit _backend _mmap _flash_attn _tps _autotuned _is_default _in_vram _prefill _p2_ctx _p2_batch _p2_ubatch _p2_tps _p2_prefill
    do
        [[ "$num" == "#" || -z "$num" ]] && continue
        [[ ! -f "$LLAMA_MODEL_DIR/$file" ]] && continue
        if (( ${#bench_selectors[@]} > 0 ))
        then
            local _bench_match=0
            local _selector _selector_lc
            for _selector in "${bench_selectors[@]}"
            do
                [[ -z "$_selector" ]] && continue
                _selector_lc="${_selector,,}"
                if [[ "$_selector" =~ ^[0-9]+$ ]]; then
                    [[ "$num" == "$_selector" ]] || continue
                elif [[ "${name,,}" != *"$_selector_lc"* && "${file,,}" != *"$_selector_lc"* ]]; then
                    continue
                fi
                if [[ "${num,,}" == "$_selector_lc" || "${name,,}" == *"$_selector_lc"* || "${file,,}" == *"$_selector_lc"* ]]
                then
                    _bench_match=1
                    break
                fi
            done
            (( _bench_match == 1 )) || continue
        fi
        b_num+=("$num")
        b_name+=("$name")
        b_file+=("$file")
        b_size+=("$size")
        b_arch+=("${_arch:-}")
        b_gpu+=("${gpu_layers:-0}")
        # The eval stage needs the weight quant and certified ctx for the
        # llm_benchmark manifest; both are already bound by the positional read.
        b_quant+=("${_quant_cache%%/*}")
        b_ctx+=("${_ctx:-0}")
    done < "$LLM_REGISTRY"

    if (( ${#b_num[@]} == 0 ))
    then
        if (( ${#bench_selectors[@]} > 0 ))
        then
            __tac_info "Bench" "[No models matched selectors: ${bench_selectors[*]}]" "$C_Error"
        fi
        __tac_info "Bench" "[No on-disk models]" "$C_Warning"
        if (( _bench_watchdog_was_active ))
        then
            systemctl --user start "$bench_watchdog_timer" 2>/dev/null
            __tac_info "Watchdog" "Restored" "$C_Dim"
        fi
        if [[ -n "$bench_lock_fd" ]]
        then
            # swallow-ok: releasing the bench lock; releasing it twice is harmless
            flock -u "$bench_lock_fd" 2>/dev/null || true
            exec {bench_lock_fd}>&-
            rm -f "$bench_lock_file" "$bench_pid_file"
        fi
        __bench_restore_traps
        return 1
    fi

    __tac_header "MODEL BENCHMARK" "open"
    if (( _bench_watchdog_was_active )) || (( ${#_TAC_CLEANROOM_WATCHDOGS_STOPPED[@]} > 0 ))
    then
        __tac_info "Watchdog" "Suspended for bench (will restore)" "$C_Dim"
    fi
    if (( _bench_cleanroom_entered == 1 ))
    then
        local _cr_summary="Isolated"
        _cr_summary+=" (${#_TAC_CLEANROOM_TENANTS_STOPPED[@]} tenant,"
        _cr_summary+=" ${#_TAC_CLEANROOM_RUNNERS_STOPPED[@]} runner,"
        _cr_summary+=" ${#_TAC_CLEANROOM_WATCHDOGS_STOPPED[@]} watchdog held)"
        __tac_info "Clean-Room" "$_cr_summary" "$C_Success"
    fi
    if (( ${#bench_selectors[@]} > 0 ))
    then
        local _sel_str="${bench_selectors[*]}"
        if (( ${#_sel_str} > 28 ))
        then
            _sel_str="${_sel_str:0:25}..."
        fi
        __tac_info "Models" "${#b_num[@]} selected (${_sel_str})" "$C_Text"
    else
        __tac_info "Models" "${#b_num[@]} queued" "$C_Text"
    fi
    # swallow-ok: a wake signal to a helper that may already have exited
    wake 2>/dev/null || true
    __llm_bench_perf_prep
    printf '\n'

    local __BENCH_MODE=1
    local i
    for i in "${!b_num[@]}"
    do
        local _prog_total="${#b_num[@]}"
        local _prog_num="$(( i+1 ))"
        printf "\n\n%s── [%s/%s] %s (%s) ──%s\n" "$C_Highlight" "$_prog_num" "$_prog_total" "${b_name[$i]}" "${b_size[$i]}" "$C_Reset"

        # Full VRAM cleanup BEFORE checking VRAM state
        # swallow-ok: the VRAM clear is best-effort; the free-VRAM reading taken immediately after is what the run reports
        sudo -n /usr/local/bin/clear_vram.sh >/dev/null 2>&1 || true

        local _bench_safe_overrides=0
        local _bench_min_free_vram_mb="${LLM_BENCH_MIN_FREE_VRAM_MB:-1200}"
        local _bench_free_vram_mb=0
        local _bench_smi
        _bench_smi=$(__resolve_smi 2>/dev/null || true)
        if [[ -n "$_bench_smi" ]]
        then
            _bench_free_vram_mb=$("$_bench_smi" --query-gpu=memory.free --format=csv,noheader,nounits 2>/dev/null | head -1 | tr -d ' ')
        fi
        [[ "$_bench_min_free_vram_mb" =~ ^[0-9]+$ ]] || _bench_min_free_vram_mb=256
        [[ "$_bench_free_vram_mb" =~ ^[0-9]+$ ]] || _bench_free_vram_mb=0
        if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]]
        then
            local _bench_host_avail_mb _bench_keep_mb="${LLAMA_FIT_KEEP_RESERVE_MB:-12288}"
            # swallow-ok: an unreadable /proc/meminfo leaves _bench_host_avail_mb empty and keeps the card figure
            _bench_host_avail_mb=$(awk '/^MemAvailable:/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || true)
            [[ "$_bench_keep_mb" =~ ^[0-9]+$ ]] || _bench_keep_mb=12288
            if [[ "$_bench_host_avail_mb" =~ ^[0-9]+$ ]] && (( _bench_host_avail_mb > _bench_keep_mb ))
            then
                local _bench_eff_mb=$(( _bench_host_avail_mb - _bench_keep_mb ))
                (( _bench_eff_mb > _bench_free_vram_mb )) && _bench_free_vram_mb=$_bench_eff_mb
            fi
        fi

        # Compact VRAM line
        if [[ "$_bench_free_vram_mb" =~ ^[0-9]+$ ]] && (( _bench_free_vram_mb > 0 )); then
            printf "VRAM %s MiB VRAM free\n" "$_bench_free_vram_mb"
        fi

        if (( _bench_free_vram_mb > 0 && _bench_free_vram_mb < _bench_min_free_vram_mb ))
        then
            export LLAMA_GPU_LAYERS=0
            export LLAMA_BATCH_SIZE=512
            export LLAMA_UBATCH_SIZE=128
            export LLAMA_PARALLEL_SLOTS=1
            _bench_safe_overrides=1
            __tac_info "  VRAM" "low (${_bench_free_vram_mb} MiB) — safe overrides: ngl=0" "$C_Warning"
        fi

        local _bench_quant_rating="unknown"
        _bench_quant_rating=$(__llm_quant_rating "${b_file[$i]}")

        # Auto-autotune only if this model/backend has never been autotuned.  Keyed by FILE
        # (b_file[$i]): the row number is resolved from it inside, so a rescan during a
        # bench run cannot make this read another model's status.
        # --eval-only skips this entirely: capability does not need a certified
        # speed config, and an untuned row launches at its recorded ctx (the
        # AUTOTUNE-002 refusal still applies when the row carries none).
        if (( _bench_eval_only == 0 )) && ! __llm_autotune_done_for_model "${b_file[$i]}" "$bench_backend"
        then
            if [[ "$_bench_quant_rating" == "discouraged" && "${LLM_ALLOW_AUTOTUNE_DISCOURAGED:-0}" != "1" ]]
            then
                __tac_info "Bench" "[Skipping autotune for discouraged quant on model #${b_num[$i]} (set LLM_ALLOW_AUTOTUNE_DISCOURAGED=1 to override)]" "$C_Warning"
            else
                # If safe overrides are active (low VRAM), temporarily lift them for
                # autotune so the binary search finds the GPU-stable values, not
                # CPU-gated ones. Restore safe overrides after autotune for the
                # benchmark run itself.
                if (( _bench_safe_overrides == 1 ))
                then
                    unset LLAMA_GPU_LAYERS TAC_CTX_SIZE LLAMA_BATCH_SIZE LLAMA_UBATCH_SIZE LLAMA_PARALLEL_SLOTS
                fi
                __tac_info "  Autotune" "model #${b_num[$i]} (${bench_autotune_mode})..." "$C_Dim"
                export LLM_AUTOTUNE_RESTORE_PREV=0
                export LLM_AUTOTUNE_SKIP_LOCK=1


                local _autotune_rc=0
                local _autotune_result="${bench_log_dir}/autotune-${b_num[$i]}.result"
                # Single autotuner policy: bench and interactive flows both
                # use the standalone autotune script (no --fit bug, verified).
                # DEF-024: the result file is how the failure gets a REASON — the
                # autotuner writes it on every exit path, including a pre-flight refusal.
                # HARNESS INTEGRITY: bash reads this script incrementally BY BYTE OFFSET,
                # and the bench runs the shared tree's copy, so a peer lane's in-place
                # edit shifts every later line under the running interpreter.  Measured
                # 2026-12-08 16:41-17:00: v190 inserted 9 lines at line 3 while this run
                # was at ~line 4800; bash then re-read valid source at the wrong offsets,
                # executed a fragment ("ho: command not found") and hit an unmatched `fi`
                # — and the failure was filed against the model as "unclassified".
                # Hash before and after: if the file moved, the verdict is about the
                # tree, not the model, and must not reach the row as a model failure.
                local _at_script _at_sha_before _at_sha_after _harness_changed=0
                _at_script=$(__autotune_script_path)
                # swallow-ok: an unreadable script hashes empty, and the check below skips rather than assumes
                _at_sha_before=$(sha256sum "$_at_script" 2>/dev/null | awk '{print $1}')
                LLM_AUTOTUNE_RESULT_FILE="$_autotune_result" \
                    bash "$_at_script" "${b_file[$i]}" 2>&1 || _autotune_rc=$?
                # swallow-ok: as above, an empty after-hash cannot prove a change
                _at_sha_after=$(sha256sum "$_at_script" 2>/dev/null | awk '{print $1}')
                if [[ -n "$_at_sha_before" && "$_at_sha_before" != "$_at_sha_after" ]]
                then
                    _harness_changed=1
                    # 4, not 3: 3 is the batch's "adapter degraded, restart WSL" code.
                    (( _autotune_rc == 0 )) && _autotune_rc=4
                fi
                if (( _autotune_rc != 0 ))
                then
                    # Clear any lifted/safe overrides before skipping this model so
                    # later iterations do not inherit a failed model's bench state.
                    unset LLAMA_GPU_LAYERS TAC_CTX_SIZE LLAMA_BATCH_SIZE LLAMA_UBATCH_SIZE LLAMA_PARALLEL_SLOTS
                    unset LLM_AUTOTUNE_RESTORE_PREV
                    unset LLM_AUTOTUNE_SKIP_LOCK
                    local _autotune_why=""
                    # swallow-ok: the helper's non-zero return means "no result file", which its own stdout already states; the bench line below must still print
                    _autotune_why=$(__bench_autotune_failure_why "$_autotune_result" "$_autotune_rc") || true
                    if (( _harness_changed == 1 ))
                    then
                        local _harness_msg="HARNESS: scripts/autotune-model.sh was REWRITTEN"
                        _harness_msg+=" while the run was reading it — this verdict is about"
                        _harness_msg+=" the tree, not model #${b_num[$i]}. Re-run on a quiet"
                        _harness_msg+=" tree; a row may still have been saved."
                        __tac_info "Bench" "[${_harness_msg}]" "$C_Error"
                        b_tps+=("FAIL_HARNESS")
                    else
                        __tac_info "Bench" \
                            "[Autotune failed for model #${b_num[$i]}: ${_autotune_why} - skipping benchmark]" \
                            "$C_Error"
                        b_tps+=("FAIL_AUTOTUNE")
                    fi
                    sudo -n /usr/local/bin/clear_vram.sh >/dev/null 2>&1 || true
                    # swallow-ok: a stop before the next measurement; a model already stopped is the state sought
                    __model_stop 2>/dev/null || true
                    __gpu_clear_stale_processes
                    if (( _autotune_rc == 3 ))
                    then
                        __tac_info "Bench" \
                            "[Halting bench queue: adapter degraded / budget exhausted]" \
                            "$C_Error"
                        local _wsl_restart=""
                        _wsl_restart="${TAC_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}/bin/wsl-restart.sh"
                        if [[ -x "$_wsl_restart" ]]
                        then
                            __tac_info "Restart" "Triggering immediate WSL restart via wsl-restart.sh..." "$C_Highlight"
                            bash "$_wsl_restart" --restart --now --force \
                                --reason "adapter degraded / dxgkrnl error mid-bench"
                        fi
                        break
                    fi
                    _bench_fail_streak=$(( _bench_fail_streak + 1 ))
                    # The lib is sourced at 841 (line 841) for this whole module, so the
                    # predicate is not optional: a guard that silently disappears when a
                    # helper is missing is how a queue grinds a run to nothing.
                    if _tac_streak_reached "$_bench_fail_streak" "$_bench_max_streak"
                    then
                        # The ROW was never measured, so the cause cannot be this model's
                        # numbers: it is the box or the harness.  Repeating it costs a full
                        # row's turnaround and teaches nothing.
                        __tac_info "Bench" \
                            "[Halting the queue: ${_bench_fail_streak} consecutive autotune failures" \
                            "— the cause is the box, not one row (last: ${_autotune_why})]" \
                            "$C_Error"
                        __tac_info "Bench" \
                            "[Fix the cause, then resume; LLM_BENCH_MAX_CONSECUTIVE_FAILURES=0 disables this guard]" \
                            "$C_Dim"
                        _bench_halted=1
                        break
                    fi
                    sleep 2
                    continue
                fi
                unset LLM_AUTOTUNE_RESTORE_PREV
                unset LLM_AUTOTUNE_SKIP_LOCK
                _bench_fail_streak=0
                # Restore safe overrides that were lifted before autotune.
                if (( _bench_safe_overrides == 1 ))
                then
                    export LLAMA_GPU_LAYERS=0
                    export LLAMA_BATCH_SIZE=512
                    export LLAMA_UBATCH_SIZE=128
                    export LLAMA_PARALLEL_SLOTS=1
                fi
                # FIX-C2: Autotune success path must also clear VRAM before bench.
                # Autotune's 6 OOM tests can leave VRAM fragmented or CUDA in a
                # corrupted state. The failure path already calls clear_vram.sh;
                # the success path was missing it, jumping straight to the bench.
                # REF: ubuntu-console card b9ba4596 — Card 2
                sudo -n /usr/local/bin/clear_vram.sh >/dev/null 2>&1 || true
            fi
        fi

        rm -f "$LLM_TPS_CACHE" "$LLM_WINDOW_MISMATCH_CACHE"
        # Timeout guard: force-bound full model run (__model_use + burn).
        # Derive from health + burn timeouts when LLM_BENCH_MODEL_TIMEOUT is unset
        # so large checkpoints (e.g. 70G+ --cpu-moe) are not killed mid-load/burn.
        local bench_model_timeout="${LLM_BENCH_MODEL_TIMEOUT:-}"
        if [[ -z "$bench_model_timeout" ]]
        then
            local _bm_health_t _bm_burn_t=600
            _bm_health_t=$(__llm_health_timeout "${b_size[$i]}" "${b_gpu[$i]}" "${b_name[$i]}")
            if declare -F __llm_burn_request_timeout >/dev/null 2>&1
            then
                _bm_burn_t=$(__llm_burn_request_timeout \
                    "${b_size[$i]}" "${b_gpu[$i]}" "${b_arch[$i]:-}" 1)
            fi
            bench_model_timeout=$(( _bm_health_t + _bm_burn_t ))
            (( bench_model_timeout < 600 )) && bench_model_timeout=600
        fi
        # Cleared per row: a refusal from an earlier model must not be filed against this one.
        __BENCH_LAST_REASON=""
        # A ROW THAT FAILS MUST SAY WHY (2026-12-02).  Rows 5 and 7 of the bench_20261202 run
        # read "FAIL" with an empty notes column: the reason was printed once, in passing, and
        # the file kept no trace of it.  Every exit is captured here and written into the row.
        local bench_reason="" _clk_note="" _attempt_rc=0 _left=0
        local _log_before=-1
        if [[ -f "$LLM_LOG_FILE" ]]
        then
            _log_before=$(stat -c %s "$LLM_LOG_FILE") || _log_before=-1
        fi
        # BOUNDED WAIT FOR THE HOST (v157).  Measured 2026-12-02: the guest cannot set this card's
        # clock (--lock and --reset both refused), and the clamp lifted by itself within minutes
        # (663-871 under load, then 2215-2436).  So the attempt is repeated until the loaded clock
        # recovers or the budget runs out, instead of throwing away a run the host was about to
        # let finish.  LLM_BENCH_CLAMP_WAIT_SECONDS=0 keeps the old abort-immediately behaviour.
        local _wait_budget="${LLM_BENCH_CLAMP_WAIT_SECONDS:-900}"
        [[ "$_wait_budget" =~ ^[0-9]+$ ]] || _wait_budget=900
        local _wait_step="${LLM_BENCH_CLAMP_RETRY_SECONDS:-300}"
        if ! [[ "$_wait_step" =~ ^[0-9]+$ ]] || (( _wait_step < 1 ))
        then
            _wait_step=300
        fi
        local _wait_deadline=$(( SECONDS + _wait_budget ))
        while :
        do
            # A PLAIN CALL, not $(...): the attempt sets __BENCH_ROW_RC and
            # __BENCH_CLK_NOTE in THIS shell.  A command substitution would run it in a
            # subshell and return neither, which filed every measured row as
            # "run failed (rc=)" (v185).
            __bench_row_attempt "$i"
            _attempt_rc=$__BENCH_ROW_RC
            _clk_note=$__BENCH_CLK_NOTE
            bench_reason=$(__bench_rc_reason "$_attempt_rc" "$i")
            [[ -n "$_clk_note" ]] || break
            if (( _bench_eval_only == 1 ))
            then
                # eval-only: the capability eval already ran inside the attempt
                # and its correctness axes do not need the clock — the runner
                # itself skipped only the perf profile on the same sampler log.
                # Re-running would repeat 15-40 min of probes for a TPS this
                # mode never records, so the clamp is a note, not a retry.
                [[ "$_attempt_rc" == "0" ]] && bench_reason="${_clk_note#VOID: }"
                break
            fi
            if (( _wait_budget == 0 )) || (( SECONDS >= _wait_deadline ))
            then
                bench_reason="$_clk_note"
                _bench_clamped=1
                break
            fi
            _left=$(( _wait_deadline - SECONDS ))
            (( _left <= _wait_step )) || _left=$_wait_step
            __tac_info "Bench" \
                "[clamped - waiting ${_left}s for the host to lift it, then retrying the row]" "$C_Warning"
            sleep "$_left"
        done
        # ONLY THIS ROW'S OUTPUT.  A run that never started a server leaves the previous row's
        # log in place; copying it filed row 4's Bolt-74B transcript under row 5's Super-VL name
        # (measured 2026-12-02).
        if [[ -f "$LLM_LOG_FILE" ]]
        then
            local _log_after=$_log_before
            _log_after=$(stat -c %s "$LLM_LOG_FILE") || _log_after=$_log_before
            if [[ "$_log_after" != "$_log_before" ]]
            then
                # Named by FILE, not by selection-time number: the run-id directory bounds the
                # ambiguity either way, but a number in the name is a claim about a row that a
                # rescan can reassign.
                cp "$LLM_LOG_FILE" "$bench_log_dir/${b_file[$i]//[^A-Za-z0-9._-]/_}.log" 2>/dev/null
            fi
        fi
        local tps="FAIL"
        if (( _bench_eval_only == 1 ))
        then
            # eval-only: no burn ran, so there is no rate to read — the row's
            # result IS the eval artefact set, and "EVAL" keeps the speed
            # column honest instead of filing a bogus FAIL.
            [[ "$_attempt_rc" == "0" ]] && tps="EVAL"
        else
            [[ -f "$LLM_TPS_CACHE" ]] && tps=$(< "$LLM_TPS_CACHE")
            # The cache stores "57.5 tps" WITH the unit, so the rate test must accept it or every
            # successful row gains a false "no rate recorded" note (caught 2026-12-02 on row 7,
            # which had just read 57.5 tps).
            if [[ ! "$tps" =~ ^[0-9]+(\.[0-9]+)?(\ tps)?$ ]] && [[ -z "$bench_reason" ]]
            then
                # Prefer the placement refusal when that is what stopped the row: it names the
                # numbers that did not fit, which "exited 0" cannot.
                bench_reason="${__BENCH_LAST_REASON:-no rate recorded (exited 0)}"
            fi
        fi
        if (( _bench_clamped ))
        then
            tps="VOID"
        fi
        b_tps+=("$tps")
        local win_note=""
        [[ -f "$LLM_WINDOW_MISMATCH_CACHE" ]] && win_note="window mismatch: $(< "$LLM_WINDOW_MISMATCH_CACHE")"
        local _row_note="$bench_reason"
        [[ -n "$win_note" ]] && _row_note="${_row_note:+$_row_note; }$win_note"
        b_notes+=("$_row_note")
        # Capability eval ran INSIDE the row runner (see __bench_run_single_model)
        # while the production server was guaranteed up; the runner's exit
        # cleanup stops that server before control returns here.
        # swallow-ok: a stop before the next measurement; a model already stopped is the state sought
        __model_stop 2>/dev/null
        printf "\nClearing VRAM\n"
        sudo -n /usr/local/bin/clear_vram.sh >/dev/null 2>&1 || true
        # Always clean up any leaked overrides between model iterations.
        # LLAMA_GPU_LAYERS etc. may have been set by a previous model's safe
        # override block and persist into the next model if that model doesn't
        # enter the override block._bench_safe_overrides only tracks whether
        # //WE// set them, but another iteration may have set them earlier.
        unset LLAMA_GPU_LAYERS TAC_CTX_SIZE LLAMA_BATCH_SIZE LLAMA_UBATCH_SIZE LLAMA_PARALLEL_SLOTS
        # Cooldown: flush cached file handles and release any lingering locks
        # on the previous model's GGUF before the next model starts. Without
        # this, rapid model cycling causes curl 52 (empty reply) as
        # llama-server stalls on congested I/O.
        local _cooldown_s="${LLM_BENCH_COOLDOWN_SEC:-4}"
        [[ "$_cooldown_s" =~ ^[0-9]+$ ]] || _cooldown_s=4
        if (( _cooldown_s > 0 )); then
            sync 2>/dev/null || true
            sleep "$_cooldown_s"
        fi
        if (( _bench_clamped ))
        then
            __tac_info "Bench" \
                "[stopping: the card is clamped, so every further row would be VOID too]" "$C_Error"
            break
        fi
    done
    unset __BENCH_MODE

    echo ""
    printf "${C_Dim}  %-4s %-30s %-7s %s${C_Reset}\n" "#" "MODEL" "SIZE" "TPS"
    local _bench_rule
    printf -v _bench_rule '%*s' $((UIWidth - 4)) ''
    _bench_rule="${_bench_rule// /${BOX_SL}}"
    printf "%s  %s${C_Reset}\n" "${C_Dim}" "$_bench_rule"
    for i in "${!b_num[@]}"
    do
        printf "  %-4s %-30s %-7s %s\n" "${b_num[$i]}" "${b_name[$i]}" "${b_size[$i]}" "${b_tps[$i]}"
        [[ -n "${b_notes[$i]:-}" ]] && printf "       ${C_Warning}⚠ %s${C_Reset}\n" "${b_notes[$i]}"
    done

    local bench_file _bench_tmp _bench_save_rc=0
    # eval-only writes no speed TSV: "EVAL" is not a rate, and bench-diff /
    # bench-trend parse this file numerically.  The eval_*.tsv below is the
    # record for this mode.
    if (( _bench_eval_only == 0 ))
    then
    bench_file="$LLM_STATE_DIR/bench_$(date +%Y%m%d_%H%M%S).tsv"
    _bench_tmp="${bench_file}.tmp.$$"
    # Build identity is read ONCE for the file, not per row: every row in one run came from
    # the same binary, and a per-row probe would invent a difference that does not exist.
    local _bi_drv _bi_cuda _bi_build _bi_arch
    IFS=$'\t' read -r _bi_drv _bi_cuda _bi_build _bi_arch < <(__bench_build_identity)
    if {
        printf "#\tmodel\tsize\ttps\tnotes\tdriver\tcuda\tbuild\tarch\n"
        for i in "${!b_num[@]}"
        do
            printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n" \
                "${b_num[$i]}" "${b_name[$i]}" "${b_size[$i]}" "${b_tps[$i]}" "${b_notes[$i]:-}" \
                "${_bi_drv:-unknown}" "${_bi_cuda:-unknown}" "${_bi_build:-unknown}" "${_bi_arch:-unknown}"
        done
    } > "$_bench_tmp" && mv -f "$_bench_tmp" "$bench_file"
    then
        __tac_info "Saved" "$bench_file" "$C_Dim"
    else
        # swallow-ok: removing partial temp TSV after write/mv failure; absence is fine
        rm -f "$_bench_tmp" 2>/dev/null || true
        __tac_info "Error" "[Failed to save benchmark TSV: $bench_file]" "$C_Error"
        _bench_save_rc=1
    fi
    fi
    __tac_info "Bench Logs" "$bench_log_dir" "$C_Dim"
    if [[ -n "${_bench_eval_tsv:-}" && -f "$_bench_eval_tsv" ]]
    then
        __tac_info "Eval" "[$_bench_eval_tsv]" "$C_Dim"
        local _eval_footer="artefacts: ${LLM_STATE_DIR}/evals/latest/"
        _eval_footer+=" — scorecard: model report"
        __tac_info "Eval" "[$_eval_footer]" "$C_Dim"
    fi

    # Rotate old bench log directories — keep only the last 5 runs.
    local _bench_log_base="${TAC_CACHE_DIR:-/dev/shm}/llm-bench-logs"
    if [[ -d "$_bench_log_base" ]]
    then
        local _stale_count
        _stale_count=$(find "$_bench_log_base" -maxdepth 1 -mindepth 1 -type d 2>/dev/null | wc -l)
        if (( _stale_count > 5 ))
        then
            find "$_bench_log_base" -maxdepth 1 -mindepth 1 -type d -printf '%T@ %p\n' 2>/dev/null \
                | sort -n | head -n $(( _stale_count - 5 )) | cut -d' ' -f2- \
                | while IFS= read -r _old_dir
                  do
                      rm -rf "$_old_dir" 2>/dev/null || true
                  done
        fi
    fi

    # Release our bench suspend hold before restoring the prior model (now outside __BENCH_MODE).
    if (( _bench_acquired_suspend == 1 ))
    then
        if declare -f _tac_suspend_release &>/dev/null
        then
            # swallow-ok: normal-exit release before restoring prior model; absence is harmless
            _tac_suspend_release "$_bench_cuda_suspend" >/dev/null 2>&1 || true
        else
            rm -f "$_bench_cuda_suspend"
        fi
        _bench_acquired_suspend=0
    fi

    if [[ -n "$_bench_prev_file" ]]
    then
        # Resolve the row number NOW, from the captured file name (__model_use still takes
        # a number; the identity that survives the wait is the file).
        local _bench_prev_num=""
        _bench_prev_num=$(__llm_registry_row_for_file "$_bench_prev_file" 2>/dev/null || true)
        __tac_info "Restoring" "Model #${_bench_prev_num:-?} ${_bench_prev_file}" "$C_Dim"
        [[ -n "$_bench_prev_num" ]] && __model_use "$_bench_prev_num" 2>/dev/null
    fi

    if (( _bench_cleanroom_entered == 1 )) && declare -f _tac_cleanroom_restore &>/dev/null
    then
        _tac_cleanroom_restore
        _bench_cleanroom_entered=0
    fi

    if (( _bench_watchdog_was_active ))
    then
        systemctl --user start "$bench_watchdog_timer" 2>/dev/null
        __tac_info "Watchdog" "Restored" "$C_Dim"
    fi
    if [[ -n "$bench_lock_fd" ]]
    then
        # swallow-ok: releasing the bench lock; releasing it twice is harmless
        flock -u "$bench_lock_fd" 2>/dev/null || true
        exec {bench_lock_fd}>&-
        rm -f "$bench_lock_file" "$bench_pid_file"
    fi
    __bench_heavy_lock_release
    __bench_restore_traps
    if (( _bench_halted ))
    then
        # An early halt is a failed run, not a completed one: the exit code must say so
        # (a queue that stops itself and returns 0 is the success-message-without-a-write
        # shape).  Rows after the halt were never attempted.
        __tac_info "Bench" \
            "[HALTED by the consecutive-failure guard after $(( _bench_fail_streak ))" \
            "autotune failures — ${#b_num[@]} rows were planned, ${#b_tps[@]} attempted]" "$C_Error"
    fi
    __tac_footer
    if (( _bench_clamped || _bench_halted ))
    then
        return 1
    fi
    return "$_bench_save_rc"
}

# ---------------------------------------------------------------------------
# __model_bench_diff
# @description Compare two benchmark TSV files and print throughput deltas.
# @returns 0 on success, 1 if the bench files cannot be resolved.
# ---------------------------------------------------------------------------
function __model_bench_diff() {
    local diff_files old_bench new_bench
    diff_files=$(__bench_resolve_files "$@") || {
        __tac_info "Usage" "[model bench-diff [old.tsv new.tsv]]" "$C_Error"
        __tac_info "Hint" "Need two bench TSVs in $LLM_STATE_DIR" "$C_Dim"
        return 1
    }
    IFS='|' read -r old_bench new_bench <<< "$diff_files"

    if [[ ! -f "$old_bench" || ! -f "$new_bench" ]]
    then
        __tac_info "Error" "[Bench file missing]" "$C_Error"
        return 1
    fi

    __tac_header "MODEL BENCH DIFF" "open"
    __tac_info "Old" "$old_bench" "$C_Dim"
    __tac_info "New" "$new_bench" "$C_Dim"
    echo ""
    printf "${C_Dim}  %-30s %-8s %-8s %-8s %s${C_Reset}\n" "MODEL" "OLD" "NEW" "DELTA" "TREND"
    local _diff_rule
    printf -v _diff_rule '%*s' $((UIWidth - 4)) ''
    _diff_rule="${_diff_rule// /${BOX_SL}}"
    printf "${C_Dim}  %s${C_Reset}\n" "$_diff_rule"

    awk -F'\t' '
        function tps_num(raw, val) {
            val = raw
            gsub(/ tps/, "", val)
            return val + 0
        }
        FNR == NR {
            if ($1 == "#" || $2 == "model") next
            old[$2] = tps_num($4)
            next
        }
        {
            if ($1 == "#" || $2 == "model") next
            model = $2
            newv = tps_num($4)
            oldv = ((model in old) ? old[model] : 0)
            delta = newv - oldv
            pct = (oldv > 0 ? (delta * 100.0 / oldv) : 0)
            trend = (delta > 0.05 ? "UP" : (delta < -0.05 ? "DOWN" : "FLAT"))
            printf "  %-30s %-8.1f %-8.1f %+7.1f %s (%+.1f%%)\n", model, oldv, newv, delta, trend, pct
        }
    ' "$old_bench" "$new_bench"
    __tac_footer
}

# ---------------------------------------------------------------------------
# __model_bench_latest
# @description Show the most recent benchmark TSV summary.
# @returns 0 on success, 1 if no benchmark TSV exists.
# ---------------------------------------------------------------------------
function __model_bench_latest() {
    local latest_bench
    latest_bench=$(__bench_latest_file)
    if [[ -z "$latest_bench" || ! -f "$latest_bench" ]]
    then
        __tac_info "Bench" "[No benchmark TSV found]" "$C_Error"
        return 1
    fi
    __tac_header "LATEST BENCH" "open"
    __tac_info "File" "$latest_bench" "$C_Dim"
    echo ""
    awk -F'\t' '
        $1 == "#" || $2 == "model" { next }
        { printf "  %-4s %-30s %-7s %s\n", $1, $2, $3, $4 }
    ' "$latest_bench"
    __tac_footer
}

# ---------------------------------------------------------------------------
# __model_bench_history
# @description Summarise recent benchmark TSV files so throughput trends are visible at a glance.
# @returns 0 on success, 1 if no benchmark TSV exists.
# ---------------------------------------------------------------------------
function __model_bench_history() {
    local limit="${1:-5}"
    [[ "$limit" =~ ^[0-9]+$ ]] || limit=5

    local -a bench_files=()
    while IFS= read -r bench_file
    do
        bench_files+=("$bench_file")
    done < <(find "$LLM_STATE_DIR" -maxdepth 1 -name 'bench_*.tsv' -type f \
        -printf '%T@ %p\n' 2>/dev/null | sort -n -r | head -n "$limit" | cut -d' ' -f2-)

    if (( ${#bench_files[@]} == 0 ))
    then
        __tac_info "Bench" "[No benchmark TSV found]" "$C_Error"
        return 1
    fi

    __tac_header "BENCH HISTORY" "open"
    printf "${C_Dim}  %-20s %-6s %-28s %s${C_Reset}\n" "RUN" "MODELS" "BEST MODEL" "AVG TPS"
    local _hist_rule
    printf -v _hist_rule '%*s' $((UIWidth - 4)) ''
    _hist_rule="${_hist_rule// /${BOX_SL}}"
    printf "${C_Dim}  %s${C_Reset}\n" "$_hist_rule"

    local bench_file
    for bench_file in "${bench_files[@]}"
    do
        local bench_label
        bench_label="${bench_file##*/}"
        bench_label="${bench_label#bench_}"
        bench_label="${bench_label%.tsv}"
        local summary
        summary=$(
            awk -F'\t' '
                function tps_num(raw, val) {
                    val = raw
                    gsub(/ tps/, "", val)
                    return (val ~ /^[0-9.]+$/ ? val + 0 : -1)
                }
                $1 == "#" || $2 == "model" { next }
                {
                    t = tps_num($4)
                    total++
                    if (t >= 0) {
                        good++
                        sum += t
                        if (t > best_tps) {
                            best_tps = t
                            best_model = $2
                        }
                    }
                }
                END {
                    avg = (good > 0 ? sum / good : 0)
                    printf "%d|%s|%.1f", total, best_model, avg
                }
            ' "$bench_file"
        )
        local models_count best_model avg_tps
        IFS='|' read -r models_count best_model avg_tps <<< "$summary"
        [[ -z "$best_model" ]] && best_model="No valid TPS data"
        printf "  %-20s %-6s %-28s %s\n" \
            "$bench_label" "$models_count" "${best_model:0:28}" "${avg_tps} tps"
    done
    __tac_footer
}


# ---------------------------------------------------------------------------
# __model_bench_trend
# @description Compare latest two bench TSV files and flag per-model TPS drops >15%.
# Stores a basic benchmark history so regressions are visible without manual
# comparison.  Flags models whose TPS dropped >15% from the previous run.
#
# Reference: G-6 — node-level slowdown detection
# (source: Kaarat, TDS 2026-06-11)
# ---------------------------------------------------------------------------
function __model_bench_trend() {
    local -a bench_files=()
    while IFS= read -r bench_file
    do
        bench_files+=("$bench_file")
    done < <(find "$LLM_STATE_DIR" -maxdepth 1 -name 'bench_*.tsv' -type f \
        -printf '%T@ %p\n' 2>/dev/null | sort -n -r | head -2 | cut -d' ' -f2-)

    if (( ${#bench_files[@]} < 2 ))
    then
        __tac_info "Bench Trend" "[Need at least 2 benchmark runs — only ${#bench_files[@]} found]" "$C_Error"
        return 1
    fi

    local old_file="${bench_files[1]}"  # older
    local new_file="${bench_files[0]}"  # newer (latest)

    # Read per-model TPS from both files (TSV format: #  model  file  tps  ...)
    # Using awk to build lookup from old file, then compare with new file
    local trend_output
    trend_output=$(
        awk -F'\t' '
            function tps_num(raw, val) {
                val = raw
                gsub(/ tps/, "", val)
                return (val ~ /^[0-9.]+$/ ? val + 0 : -1)
            }

            # First file (old): build lookup
            NR == FNR {
                if (FNR == 1 || $1 == "#") next
                old_tps[$2] = tps_num($4)
                old_ctx[$2] = $5  # ctx
                next
            }

            # Second file (new): compare
            {
                if (FNR == 1 || $1 == "#") next
                if ($1 == "") next
                new_t = tps_num($4)
                old_t = old_tps[$2]
                if (old_t > 0 && new_t > 0) {
                    pct = (new_t - old_t) / old_t * 100
                    if (pct < -15) {
                        printf "FLAG|%s|%.1f|%.1f|%.0f%%|%s\n", $2, old_t, new_t, pct, $5
                    } else if (pct < -5) {
                        printf "WARN|%s|%.1f|%.1f|%.0f%%|%s\n", $2, old_t, new_t, pct, $5
                    }
                }
            }
        ' "$old_file" "$new_file"
    )

    if [[ -z "$trend_output" ]]
    then
        __tac_info "Bench Trend" "[No significant TPS changes detected between last two runs]" "$C_Success"
        return 0
    fi

    __tac_header "TPS TREND (last 2 runs)" "open"
    printf "${C_Dim}  %-6s %-50s %10s %10s %8s %s${C_Reset}\n" "STATUS" "MODEL" "OLD TPS" "NEW TPS" "CHANGE" "CTX"
    printf -v _trend_rule '%*s' $((UIWidth - 4)) ''
    _trend_rule="${_trend_rule// /${BOX_SL}}"
    printf "${C_Dim}  %s${C_Reset}\n" "$_trend_rule"

    local old_ifs="$IFS"
    while IFS='|' read -r status model old_tps new_tps pct ctx
    do
        local color="$C_Dim"
        local label="ok"
        case "$status" in
            FLAG) color="$C_Error";  label="DROP" ;;
            WARN) color="$C_Warning"; label="warn" ;;
            *) ;;
        esac
        printf "  ${color}%-6s %-50s %8.1f %8.1f %7.0f%% %s${C_Reset}\n" "$label" "${model:0:50}" "$old_tps" "$new_tps" "$pct" "$ctx"
    done <<< "$trend_output"
    IFS="$old_ifs"
    __tac_footer
    __tac_info "Tip" "Run model bench-diff for detailed per-model comparison" "$C_Dim"
}

# ---------------------------------------------------------------------------
# __model_doctor
# @description Validate registry integrity, default model wiring, GPU visibility, watchdog state, and ports.
# @returns 0 on success, 1 if one or more checks fail.
# ---------------------------------------------------------------------------
function __model_doctor() {
    local output_mode="human"
    case "${1:-}" in
        --json) output_mode="json" ;;
        --plain) output_mode="plain" ;;
        *) ;;
    esac

    local registry_exists=0
    local header_ok=0
    local numbering_ok=1
    local entries_total=0
    local missing_files=0
    local default_set=0
    local default_in_registry=0
    local gpu_visible=0
    local watchdog_active=0
    local port_listening=0
    local health_ok=0
    local active_known=0
    local issues=0
    local active_num="" active_name="" default_file=""

    if [[ -f "$LLM_REGISTRY" ]]
    then
        registry_exists=1
        local header_line
        # swallow-ok: an unreadable header leaves header_ok at 0, and the doctor reports that as an issue rather than passing the registry
        header_line=$(head -1 "$LLM_REGISTRY" 2>/dev/null)
        # Accept the CURRENT header from its ONE definition (01-constants), plus the two
        # legacy shapes this doctor still has to recognise on an un-migrated registry.
        # Comparing only the v4/legacy literals made a CURRENT (39-column) registry
        # report "Registry Header [BAD]" — the same stale-schema drift the remap had
        # (card e0579318).
        if [[ "$header_line" == "$LLM_REGISTRY_HEADER" ]] \
            || [[ "$header_line" == "#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram|prefill_tps|p2_ctx|p2_batch|p2_ubatch|p2_tps|p2_prefill" ]] \
            || [[ "$header_line" == "#|name|file|size_gb|quant_cache|arch|gpu_layers|ctx|threads|batch|ubatch|parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram" ]]
        then
            header_ok=1
        fi

        local expected_num=1
        local num _name file _rest
        while IFS='|' read -r num _name file _rest
        do
            [[ "$num" == "#" || -z "$num" ]] && continue
            ((++entries_total))
            [[ "$num" == "$expected_num" ]] || numbering_ok=0
            [[ -f "$LLAMA_MODEL_DIR/$file" ]] || ((++missing_files))
            ((++expected_num))
        done < "$LLM_REGISTRY"
    fi

    default_file=$(__llm_default_file 2>/dev/null || true)
    if [[ -n "$default_file" ]]
    then
        default_set=1
        __llm_registry_entry_by_file "$default_file" >/dev/null && default_in_registry=1
    fi

    # The timer name is the OVERRIDE, as everywhere else: a literal here is a second,
    # un-overridable call site, and the F3 contract is that the bench addresses the
    # watchdog ONLY through LLM_BENCH_WATCHDOG_TIMER (measured 2026-11-14: this line
    # named llama-watchdog.timer literally, so a stubbed run still queried the real unit).
    if command -v systemctl >/dev/null 2>&1 \
       && systemctl --user is-active --quiet "${LLM_BENCH_WATCHDOG_TIMER:-llama-watchdog.timer}" 2>/dev/null
    then
        watchdog_active=1
    fi

    if __resolve_smi >/dev/null 2>&1
    then
        gpu_visible=1
    fi

    if __test_port "$LLM_PORT"
    then
        port_listening=1
        if __llm_is_healthy
        then
            health_ok=1
        fi
    fi

    local active_entry=""
    if [[ -f "$ACTIVE_LLM_FILE" ]]
    then
        # The pointer holds the model FILE; the number and name come from the resolved row.
        active_entry=$(__llm_active_entry 2>/dev/null || true)
        if [[ -n "$active_entry" ]]
        then
            active_known=1
            IFS='|' read -r active_num active_name _ <<< "$active_entry"
        fi
    fi

    (( registry_exists )) || ((++issues))
    (( header_ok )) || ((++issues))
    (( numbering_ok )) || ((++issues))
    (( missing_files == 0 )) || ((++issues))
    (( default_set )) || ((++issues))
    (( default_in_registry )) || ((++issues))
    (( gpu_visible )) || ((++issues))

    if [[ "$output_mode" == "json" ]]
    then
        printf '{'
        printf '"registry_exists":%s,' "$([[ $registry_exists -eq 1 ]] && echo true || echo false)"
        printf '"header_ok":%s,' "$([[ $header_ok -eq 1 ]] && echo true || echo false)"
        printf '"numbering_ok":%s,' "$([[ $numbering_ok -eq 1 ]] && echo true || echo false)"
        printf '"entries_total":%s,' "$entries_total"
        printf '"missing_files":%s,' "$missing_files"
        printf '"default_set":%s,' "$([[ $default_set -eq 1 ]] && echo true || echo false)"
        printf '"default_in_registry":%s,' "$([[ $default_in_registry -eq 1 ]] && echo true || echo false)"
        printf '"default_file":"%s",' "$(__llm_json_escape "$default_file")"
        printf '"gpu_visible":%s,' "$([[ $gpu_visible -eq 1 ]] && echo true || echo false)"
        printf '"watchdog_active":%s,' "$([[ $watchdog_active -eq 1 ]] && echo true || echo false)"
        printf '"port_listening":%s,' "$([[ $port_listening -eq 1 ]] && echo true || echo false)"
        printf '"health_ok":%s,' "$([[ $health_ok -eq 1 ]] && echo true || echo false)"
        printf '"active_num":"%s",' "$(__llm_json_escape "$active_num")"
        printf '"active_name":"%s",' "$(__llm_json_escape "$active_name")"
        printf '"issues":%s' "$issues"
        printf '}\n'
        (( issues == 0 ))
        return
    fi

    if [[ "$output_mode" == "plain" ]]
    then
        printf '%s\n' "registry_exists=$registry_exists"
        printf '%s\n' "header_ok=$header_ok"
        printf '%s\n' "numbering_ok=$numbering_ok"
        printf '%s\n' "entries_total=$entries_total"
        printf '%s\n' "missing_files=$missing_files"
        printf '%s\n' "default_set=$default_set"
        printf '%s\n' "default_in_registry=$default_in_registry"
        printf '%s\n' "default_file=$default_file"
        printf '%s\n' "gpu_visible=$gpu_visible"
        printf '%s\n' "watchdog_active=$watchdog_active"
        printf '%s\n' "port_listening=$port_listening"
        printf '%s\n' "health_ok=$health_ok"
        printf '%s\n' "active_num=$active_num"
        printf '%s\n' "active_name=$active_name"
        printf '%s\n' "issues=$issues"
        (( issues == 0 ))
        return
    fi

    __tac_header "MODEL DOCTOR" "open"
    __tac_info "Registry" "[$([[ $registry_exists -eq 1 ]] && echo FOUND || echo MISSING)]" \
        "$([[ $registry_exists -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Error")"
    __tac_info "Registry Header" "[$([[ $header_ok -eq 1 ]] && echo OK || echo BAD)]" \
        "$([[ $header_ok -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Error")"
    __tac_info "Registry Numbering" "[$([[ $numbering_ok -eq 1 ]] && echo OK || echo GAP_OR_DUPLICATE)]" \
        "$([[ $numbering_ok -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Error")"
    __tac_info "Missing Files" "[$missing_files]" \
        "$([[ $missing_files -eq 0 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Error")"
    __tac_info "Default Model" "[$([[ $default_set -eq 1 ]] && echo "$default_file" || echo NONE_SET)]" \
        "$([[ $default_set -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Error")"
    __tac_info "Default In Registry" "[$([[ $default_in_registry -eq 1 ]] && echo YES || echo NO)]" \
        "$([[ $default_in_registry -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Error")"
    __tac_info "CUDA Visibility" "[$([[ $gpu_visible -eq 1 ]] && echo READY || echo OFFLINE)]" \
        "$([[ $gpu_visible -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Error")"
    __tac_info "Watchdog" "[$([[ $watchdog_active -eq 1 ]] && echo ACTIVE || echo INACTIVE)]" \
        "$([[ $watchdog_active -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Dim")"
    __tac_info "LLM Port" "[$([[ $port_listening -eq 1 ]] && echo LISTENING || echo CLOSED)]" \
        "$([[ $port_listening -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Dim")"
    __tac_info "Health" "[$([[ $health_ok -eq 1 ]] && echo OK || echo OFFLINE_OR_LOADING)]" \
        "$([[ $health_ok -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Warning")"
    if [[ -n "$active_num" ]]
    then
        __tac_info "Active Model" "[#${active_num} ${active_name:-unknown}]" \
            "$([[ $active_known -eq 1 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Warning")"
    fi
    __tac_info "Summary" "[$issues issue(s)]" \
        "$([[ $issues -eq 0 ]] && printf '%s' "$C_Success" || printf '%s' "$C_Warning")"
    __tac_footer
    (( issues == 0 ))
}

# ---------------------------------------------------------------------------
# __model_recommend
# @description Rank on-disk models for a 4 GB VRAM system using quant, size, architecture, and TPS.
# @returns 0 on success, 1 if the registry is unavailable or empty.
# ---------------------------------------------------------------------------
function __model_recommend() {
    if [[ ! -f "$LLM_REGISTRY" ]]
    then
        __tac_info "Registry" "[Not found - run 'model scan' first]" "$C_Error"
        return 1
    fi

    local -a ranked=()
    local num name file size quant_cache arch gpu_layers ctx threads batch ubatch parallel fit_target_mb backend mmap_mode flash_attn tps autotuned is_default in_vram _prefill_tps _p2_ctx _p2_batch _p2_ubatch _p2_tps _p2_prefill
    # Unused fields keep their position and take a `_` prefix — the registry line
    # is positional, so dropping a name would shift every field after it.
    while IFS='|' read -r num name file size quant_cache arch gpu_layers gguf_ctx ctx threads batch ubatch parallel fit_target_mb backend mmap_mode flash_attn tps autotuned is_default in_vram _prefill_tps _p2_ctx _p2_batch _p2_ubatch _p2_tps _p2_prefill
    do
        [[ "$num" == "#" || -z "$num" ]] && continue
        [[ -f "$LLAMA_MODEL_DIR/$file" ]] || continue

        local score=0
        local rating tps_num size_tenths=0
        rating=$(__llm_quant_rating "$file")
        tps_num=$(__llm_tps_number "$tps")

        case "$rating" in
            recommended) score=$(( score + 35 )) ;;
            acceptable)  score=$(( score + 20 )) ;;
            discouraged) score=$(( score - 20 )) ;;
            *)           score=$(( score + 10 )) ;;
        esac

        if [[ "$size" =~ ^([0-9]+)(\.([0-9]+))?G$ ]]
        then
            # Use the first fractional digit as "tenths" so a multi-decimal
            # size (e.g. 1.75G) still ranks; the old single-digit regex
            # rejected it and defaulted to the max small-size bonus.
            local _frac="${BASH_REMATCH[3]:-0}"
            size_tenths=$(( BASH_REMATCH[1] * 10 + ${_frac:0:1} ))
        fi
        if (( size_tenths <= 15 ))
        then
            score=$(( score + 25 ))
        elif (( size_tenths <= 25 ))
        then
            score=$(( score + 18 ))
        elif (( size_tenths <= 35 ))
        then
            score=$(( score + 8 ))
        else
            score=$(( score - 8 ))
        fi

        if (( gpu_layers > 0 ))
        then
            score=$(( score + 15 ))
        else
            score=$(( score - 12 ))
        fi

        if [[ "$arch" == *"moe"* ]]
        then
            score=$(( score + 6 ))
        elif [[ "$arch" == "qwen3" || "$arch" == "qwen2" || "$arch" == "llama" ]]
        then
            score=$(( score + 4 ))
        elif [[ "$arch" == gemma* ]]
        then
            score=$(( score + 2 ))
        fi

        local tps_floor=${tps_num%.*}
        [[ "$tps_floor" =~ ^[0-9]+$ ]] || tps_floor=0
        (( tps_floor > 20 )) && tps_floor=20
        score=$(( score + tps_floor ))

        ranked+=("$(printf '%04d|%s|%s|%s|%s|%s|%s|%s\n' \
            "$score" "$num" "$name" "$size" "$quant_cache" "$arch" "$tps_num" "$rating")")
    done < "$LLM_REGISTRY"

    if (( ${#ranked[@]} == 0 ))
    then
        __tac_info "Recommend" "[No on-disk models in registry]" "$C_Error"
        return 1
    fi

    __tac_header "MODEL RECOMMENDATIONS" "open"
    printf "${C_Dim}  %-4s %-28s %-7s %-8s %-9s %-7s %s${C_Reset}\n" \
        "#" "MODEL" "SIZE" "QUANT" "ARCH" "TPS" "SCORE"
    local _rec_rule
    printf -v _rec_rule '%*s' $((UIWidth - 4)) ''
    _rec_rule="${_rec_rule// /${BOX_SL}}"
    printf "${C_Dim}  %s${C_Reset}\n" "$_rec_rule"

    mapfile -t ranked < <(printf '%s\n' "${ranked[@]}" | sort -r)
    local entry
    for entry in "${ranked[@]}"
    do
        [[ -z "$entry" ]] && continue
        local score_padded rec_num rec_name rec_size rec_quant rec_arch rec_tps rec_rating
        IFS='|' read -r score_padded rec_num rec_name rec_size rec_quant rec_arch rec_tps rec_rating <<< "$entry"
        local score_display="$score_padded"
        if [[ "$score_padded" =~ ^-[0-9]+$ ]]
        then
            score_display=$(( -10#${score_padded#-} ))
        elif [[ "$score_padded" =~ ^[0-9]+$ ]]
        then
            score_display=$((10#${score_padded}))
        fi
        printf "  %-4s %-28s %-7s %-8s %-9s %-7s %s (%s)\n" \
            "$rec_num" "${rec_name:0:28}" "$rec_size" "$rec_quant" "${rec_arch:0:9}" \
            "${rec_tps}t/s" "$score_display" "$rec_rating"
    done
    __tac_footer
}

# ---------------------------------------------------------------------------
# __model_delete
# @description Delete a model from disk and renumber the registry after confirmation.
# @returns 0 on success or cancellation, 1 if validation or deletion fails.
# ---------------------------------------------------------------------------
function __model_delete() {
    local dry_run=0
    local target=""
    while (( $# > 0 ))
    do
        case "$1" in
            --dry-run|-n) dry_run=1 ;;
            *) target="${1:-}" ;;
        esac
        shift
    done
    if [[ -z "$target" ]]
    then
        __tac_info "Usage" "[model delete [--dry-run] <number>]" "$C_Error"
        return 1
    fi
    if [[ ! "$target" =~ ^[0-9]+$ ]]
    then
        __tac_info "Error" "[Not a number: '$target']" "$C_Error"
        return 1
    fi
    local entry
    entry=$(__llm_registry_entry_by_num "$target")
    if [[ -z "$entry" ]]
    then
        __tac_info "Error" "[Model #$target not found]" "$C_Error"
        return 1
    fi
    local _n name file _rest
    IFS='|' read -r _n name file _rest <<< "$entry"
    local fpath="$LLAMA_MODEL_DIR/$file"

    local _del_def_file=""
    _del_def_file=$(__llm_default_file 2>/dev/null || true)
    if [[ -n "$_del_def_file" && "$file" == "$_del_def_file" ]]
    then
        __tac_info "Error" \
            "[#${target} ${name} is the default LLM - change the default first ('model default <N>')]" \
            "$C_Error"
        return 1
    fi

    __tac_info "Delete" "#${target} ${name}" "$C_Warning"
    __tac_info "File" "$fpath" "$C_Dim"
    local -a _del_files=()
    mapfile -t _del_files < <(__model_row_files "$LLAMA_MODEL_DIR" "$file")
    if (( ${#_del_files[@]} > 1 ))
    then
        __tac_info "Shards" "[${#_del_files[@]} shard files in set]" "$C_Dim"
    fi
    if [[ -f "$fpath" ]]
    then
        local fsize_bytes
        fsize_bytes=$(__model_scan_row_bytes "$LLAMA_MODEL_DIR" "$file")
        # swallow-ok: an unreadable size reads as 0 bytes, which the caller reports rather than mistaking for a full file
        [[ "$fsize_bytes" =~ ^[0-9]+$ ]] || fsize_bytes=$(stat --format=%s "$fpath" 2>/dev/null || echo 0)
        local fsize
        fsize=$(awk "BEGIN{printf \"%.1fG\", $fsize_bytes/1024/1024/1024}")
        __tac_info "Size" "$fsize" "$C_Dim"
    fi
    if (( dry_run ))
    then
        __tac_info "Dry Run" "[Would delete file and renumber registry only]" "$C_Warning"
        return 0
    fi
    local confirm
    read -r -p "${C_Warning}Permanently delete this model? [y/N]: ${C_Reset}" confirm
    if [[ "${confirm,,}" != "y" ]]
    then
        __tac_info "Delete" "[CANCELLED]" "$C_Dim"
        return 0
    fi

    # Compare by FILE, not by number: the pointer names the model that is actually
    # serving, and after a rescan the number would match a different row — either leaving
    # this server running on a file about to be removed, or stopping the wrong one.
    local active_file=""
    # swallow-ok: absent pointer file means no model is currently recorded as active
    active_file=$(cat "$ACTIVE_LLM_FILE" 2>/dev/null || true)
    if [[ -n "$active_file" && "$file" == "$active_file" ]]
    then
        __model_stop
    fi

    if (( ${#_del_files[@]} > 0 ))
    then
        if rm -f "${_del_files[@]}" 2>/dev/null
        then
            __tac_info "File" "[DELETED]" "$C_Success"
        else
            __tac_info "File" "[DELETE FAILED - permission denied]" "$C_Error"
            return 1
        fi
    fi

    local remaining
    remaining=$(__renumber_registry "$target")
    __tac_info "Registry" "[Removed and renumbered - ${remaining} models remain]" "$C_Success"
}

# ---------------------------------------------------------------------------
# __model_download
# @description Download one or more GGUF files from Hugging Face and rescan the registry.
# @returns 0 on success, 1 if validation or downloads fail.
# ---------------------------------------------------------------------------
function __model_download() {
    if (( ! __LLAMA_DRIVE_MOUNTED ))
    then
        # The two shapes fail differently and the remedy differs: an absent mount is
        # a mount to run, a plain directory store is one to create.
        if [[ "${TAC_HOST_PROFILE_MODEL_STORE_IS_MOUNT:-1}" == "1" ]]
        then
            __tac_info "Error" \
                "[Model drive $LLAMA_DRIVE_ROOT is not mounted - run: sudo mount $LLAMA_DRIVE_ROOT (fstab: bind of /srv/models)]" \
                "$C_Error"
        else
            __tac_info "Error" \
                "[Model store $LLAMA_MODEL_DIR does not exist - create it: mkdir -p $LLAMA_MODEL_DIR]" \
                "$C_Error"
        fi
        return 1
    fi
    if [[ $# -eq 0 ]]
    then
        printf '%s\n' "${C_Error}Error:${C_Reset} No models specified."
        echo ""
        echo "Usage: model download <repo:file> [repo:file ...]"
        echo ""
        echo "Each argument must be a Hugging Face repo and filename separated by a colon:"
        echo "  <owner/repo>:<filename.gguf>"
        echo ""
        echo "Downloads are saved to ${LLAMA_MODEL_DIR}."
        echo ""
        echo "Examples:"
        echo "  model download TheBloke/Ferret_7B-GGUF:ferret_7b.Q4_K_M.gguf"
        echo "  model download Qwen/Qwen3-8B-GGUF:Qwen3-8B-Q4_K_M.gguf \\"
        echo "      bartowski/microsoft_Phi-4-mini-instruct-GGUF:"
        echo "      microsoft_Phi-4-mini-instruct-Q4_K_M.gguf"
        return 1
    fi

    if ! command -v hf >/dev/null 2>&1
    then
        printf '%s\n' "${C_Error}Error:${C_Reset} 'hf' CLI not found." \
            "Install with: pip install huggingface_hub[cli]"
        return 1
    fi

    if [[ -z "${HF_TOKEN:-}" ]]
    then
        printf '%s\n' "${C_Warning}Note:${C_Reset} HF_TOKEN is not set. Gated or private repos will fail."
        printf '%s\n' "      Set it with: export HF_TOKEN=hf_..."
        echo ""
    fi

    export HF_HOME="${HF_HOME:-$HOME/hf_cache}"
    mkdir -p "$HF_HOME" "$LLAMA_MODEL_DIR"

    local ok=0
    local fail=0
    local spec
    for spec in "$@"
    do
        if [[ "$spec" != *":"* ]]
        then
            printf '%s\n' \
                "${C_Error}Error:${C_Reset} '$spec' is not in the right format."
            printf '%s\n' \
                "       Expected ${C_Warning}<owner/repo>:<filename.gguf>${C_Reset}" \
                " e.g. TheBloke/Ferret_7B-GGUF:ferret_7b.Q4_K_M.gguf"
            ((++fail))
            continue
        fi

        local dl_repo dl_file
        IFS=":" read -r dl_repo dl_file <<< "$spec"

        # Validate filename — prevent path traversal and non-GGUF files
        if [[ -z "$dl_repo" || "$dl_repo" != *"/"* ]]
        then
            printf '%s\n' \
                "${C_Error}Error:${C_Reset} '$spec' - repo must be in" \
                "${C_Warning}<owner>/<repo>${C_Reset} format (e.g. TheBloke/Ferret_7B-GGUF)"
            ((++fail))
            continue
        fi

        if [[ -z "$dl_file" ]]
        then
            printf '%s\n' \
                "${C_Error}Error:${C_Reset} '$spec' -" \
                "missing filename after colon (e.g. :ferret_7b.Q4_K_M.gguf)"
            ((++fail))
            continue
        fi

        # Path traversal validation: forbid '..' segments and absolute paths, while
        # allowing repo-relative subfolder paths (e.g. BF16/Model-00001-of-00002.gguf)
        # and globs, which are flattened into $LLAMA_MODEL_DIR via llm-pull below.
        if [[ "$dl_file" == /* || "$dl_file" == *".."* ]]
        then
            printf '%s\n' \
                "${C_Error}Error:${C_Reset} '$spec' - invalid filename (path traversal detected)"
            ((++fail))
            continue
        fi

        # Multi-shard and subfolder normalization:
        # 1. If the caller named a single shard (e.g. Model-00001-of-00003.gguf or
        #    BF16/Model-00001-of-00003.gguf), expand the download pattern to the full
        #    shard set (*-*-of-00003.gguf) so a split model is never downloaded half-complete.
        # 2. Check existing active/archive files by the flattened basename (shard 00001 for
        #    a split set).
        local _dl_pattern="$dl_file"
        local _check_base="${dl_file##*/}"
        local _use_llm_pull=0
        if [[ "$dl_file" == */* || "$dl_file" == *[\*\?\[]* ]]
        then
            _use_llm_pull=1
        fi
        if [[ "$dl_file" =~ ^(.*)-[0-9]{5}-of-([0-9]{5})\.gguf$ ]]
        then
            local _shard_stem="${BASH_REMATCH[1]}"
            local _shard_tot="${BASH_REMATCH[2]}"
            if (( 10#$_shard_tot > 1 ))
            then
                _dl_pattern="${_shard_stem}-*-of-${_shard_tot}.gguf"
                _check_base="${_shard_stem##*/}-00001-of-${_shard_tot}.gguf"
                _use_llm_pull=1
            fi
        fi

        local dest="$LLAMA_MODEL_DIR/$_check_base"
        local archive_dest="$LLAMA_ARCHIVE_DIR/$_check_base"

        if [[ -f "$QUANT_GUIDE" ]]
        then
            local _qrating=""
            local _qdesc=""
            local _r _pat _d
            while IFS='|' read -r _r _pat _d
            do
                [[ -z "$_pat" || "$_r" == "#"* ]] && continue
                if [[ "${dl_file^^}" == *"${_pat^^}"* ]]
                then
                    _qrating="$_r"
                    _qdesc="$_d"
                    break
                fi
            done < "$QUANT_GUIDE"
            if [[ "$_qrating" == "discouraged" ]]
            then
                printf '%s\n' "${C_Warning}Warning:${C_Reset} ${_pat} is discouraged for 4GB VRAM - ${_qdesc}"
                local _qconfirm
                read -r -p "${C_Warning}Download anyway? [y/N]: ${C_Reset}" _qconfirm
                if [[ "${_qconfirm,,}" != "y" ]]
                then
                    __tac_info "Skip" "$dl_file (discouraged quant)" "$C_Dim"
                    ((++fail))
                    continue
                fi
            elif [[ "$_qrating" == "recommended" ]]
            then
                printf '%s\n' "${C_Success}${CHECK_MARK}${C_Reset} ${_pat} - ${_qdesc}"
            elif [[ "$_qrating" == "acceptable" ]]
            then
                printf '%s\n' "${C_Dim}${BULLET} ${_pat} - ${_qdesc}${C_Reset}"
            fi
        fi

        if [[ -f "$dest" ]]
        then
            __tac_info "Skip" "$dl_file already exists (active)" "$C_Warning"
            ((++ok))
            continue
        fi
        if [[ -f "$archive_dest" ]]
        then
            __tac_info "Skip" "$dl_file already exists (archived)" "$C_Warning"
            ((++ok))
            continue
        fi

        local d_used_bytes
        d_used_bytes=$(df -B1 --output=used "$LLAMA_DRIVE_ROOT" 2>/dev/null | awk 'NR==2{print $1+0}')
        d_used_bytes=${d_used_bytes:-0}
        local d_total_now
        d_total_now=$(df -B1 --output=size "$LLAMA_DRIVE_ROOT" 2>/dev/null | awk 'NR==2{print $1+0}')
        d_total_now=${d_total_now:-$LLAMA_DRIVE_SIZE}
        local d_avail_bytes=$(( d_total_now - d_used_bytes ))
        (( d_avail_bytes < 0 )) && d_avail_bytes=0

        if [[ "$d_avail_bytes" =~ ^[0-9]+$ ]]
        then
            local remote_size
            local _hf_url="https://huggingface.co"
            _hf_url+="/${dl_repo}/resolve/main/${dl_file}"
            remote_size=$(curl -sfI --max-time 10 \
                "$_hf_url" 2>/dev/null \
                | awk 'BEGIN{IGNORECASE=1} /^content-length:/ {sub(/\r$/,"",$2); print $2; exit}')
            if [[ "$remote_size" =~ ^[0-9]+$ ]] && (( remote_size > 0 ))
            then
                if (( remote_size > d_avail_bytes ))
                then
                    local need_gb=$(( remote_size / 1024 / 1024 / 1024 ))
                    local have_gb=$(( d_avail_bytes / 1024 / 1024 / 1024 ))
                    printf '%s\n' \
                        "${C_Error}Error:${C_Reset} Not enough space" \
                        "for $dl_file (need ~${need_gb}G, only ${have_gb}G free on ${LLAMA_DRIVE_ROOT})"
                    ((++fail))
                    continue
                fi
            fi
        fi

        __tac_info "Downloading" "$dl_repo ${ARROW_R} $_dl_pattern" "$C_Highlight"
        if (( _use_llm_pull ))
        then
            local _pull_bin
            # swallow-ok: absent llm-pull on PATH falls back to the repo's bin/llm-pull below
            _pull_bin="$(command -v llm-pull 2>/dev/null || true)"
            [[ -z "$_pull_bin" && -x "${TACTICAL_REPO_ROOT:-}/bin/llm-pull" ]] \
                && _pull_bin="${TACTICAL_REPO_ROOT}/bin/llm-pull"
            if [[ -n "$_pull_bin" ]] \
               && LLM_MODELS_DIR="$LLAMA_MODEL_DIR" "$_pull_bin" "$dl_repo" "$_dl_pattern"
            then
                __tac_info "OK" "$_dl_pattern" "$C_Success"
                ((++ok))
            else
                __tac_info "FAIL" "$dl_repo $_dl_pattern" "$C_Error"
                ((++fail))
            fi
        elif hf download "$dl_repo" "$dl_file" --local-dir "$LLAMA_MODEL_DIR"
        then
            __tac_info "OK" "$dl_file" "$C_Success"
            ((++ok))
        else
            __tac_info "FAIL" "$dl_repo $dl_file" "$C_Error"
            ((++fail))
        fi
    done

    echo ""
    __tac_info "Done" "$ok succeeded, $fail failed. Models in $LLAMA_MODEL_DIR" "$C_Dim"
    (( fail > 0 )) && return 1
    __model_scan
}

# ---------------------------------------------------------------------------
# __model_archive
# @description Move a model into the archive directory and renumber the registry.
# @returns 0 on success or cancellation, 1 if validation or move fails.
# ---------------------------------------------------------------------------
function __model_archive() {
    local dry_run=0
    local target=""
    while (( $# > 0 ))
    do
        case "$1" in
            --dry-run|-n) dry_run=1 ;;
            *) target="${1:-}" ;;
        esac
        shift
    done
    if [[ -z "$target" ]]
    then
        __tac_info "Usage" "[model archive [--dry-run] <number>]" "$C_Error"
        return 1
    fi
    if [[ ! "$target" =~ ^[0-9]+$ ]]
    then
        __tac_info "Error" "[Not a number: '$target']" "$C_Error"
        return 1
    fi
    local entry
    entry=$(__llm_registry_entry_by_num "$target")
    if [[ -z "$entry" ]]
    then
        __tac_info "Error" "[Model #$target not found]" "$C_Error"
        return 1
    fi
    local _n name file _rest
    IFS='|' read -r _n name file _rest <<< "$entry"
    local fpath="$LLAMA_MODEL_DIR/$file"
    local archive_dir="$LLAMA_ARCHIVE_DIR"

    local _arc_def_file=""
    _arc_def_file=$(__llm_default_file 2>/dev/null || true)
    if [[ -n "$_arc_def_file" && "$file" == "$_arc_def_file" ]]
    then
        __tac_info "Error" \
            "[#${target} ${name} is the default LLM - change the default first ('model default <N>')]" \
            "$C_Error"
        return 1
    fi

    __tac_info "Archive" "#${target} ${name}" "$C_Warning"
    __tac_info "From" "$fpath" "$C_Dim"
    __tac_info "To" "$archive_dir/$file" "$C_Dim"
    local -a _arc_files=()
    mapfile -t _arc_files < <(__model_row_files "$LLAMA_MODEL_DIR" "$file")
    if (( ${#_arc_files[@]} > 1 ))
    then
        __tac_info "Shards" "[${#_arc_files[@]} shard files in set]" "$C_Dim"
    fi
    if (( dry_run ))
    then
        __tac_info "Dry Run" "[Would move file and renumber registry only]" "$C_Warning"
        return 0
    fi
    local confirm
    read -r -p "${C_Warning}Archive this model? [y/N]: ${C_Reset}" confirm
    if [[ "${confirm,,}" != "y" ]]
    then
        __tac_info "Archive" "[CANCELLED]" "$C_Dim"
        return 0
    fi

    # Same reasoning as delete: the running model is identified by FILE name.
    local active_file=""
    # swallow-ok: absent pointer file means no model is currently recorded as active
    active_file=$(cat "$ACTIVE_LLM_FILE" 2>/dev/null || true)
    if [[ -n "$active_file" && "$file" == "$active_file" ]]
    then
        __model_stop
    fi

    mkdir -p "$archive_dir"
    if (( ${#_arc_files[@]} > 0 ))
    then
        if mv "${_arc_files[@]}" "$archive_dir/" 2>/dev/null
        then
            __tac_info "File" "[MOVED]" "$C_Success"
        else
            __tac_info "File" "[MOVE FAILED - drive root not writable: sudo chown -R \$USER $LLAMA_DRIVE_ROOT]" "$C_Error"
            return 1
        fi
    else
        __tac_info "File" "[NOT ON DISK - removing from registry only]" "$C_Warning"
    fi

    local remaining
    remaining=$(__renumber_registry "$target")
    __tac_info "Registry" "[Archived and renumbered - ${remaining} models remain]" "$C_Success"
}

# ---------------------------------------------------------------------------
# __model_register_trained — Register a TRAINED artifact on the ordinary row, with the
# provenance a row cannot carry (card UBC-GRPO-004).
#
# REF: "How GRPO Trains Small Language Models with Verifiable Rewards"
#      (Benjamin Nweke, TDS, 2026-09-23) — §4: "a training win measured under a prompt
#      template that then moves is not a win".
#      https://towardsdatascience.com/how-grpo-trains-small-language-models-with-verifiable-rewards/
#
# The serving path is deliberately the ordinary one: convert to GGUF, put the file in
# $LLAMA_MODEL_DIR, `model scan` gives it a row, and the launchers, the autotuner and the
# systemd units keep reading that row unchanged. What this command adds is what a row is
# unable to say: which benchmark and held-out set scored the artifact, and which revision
# of the served prompt contract it was trained under. Those land in a sidecar keyed by the
# model FILE name (see __llm_provenance_* in 11a), so a later rescan cannot move them.
#
# It REFUSES without --benchmark and --held-out, and refuses a file that is not a GGUF:
# an artifact whose provenance is unknown is the hand-placed file this path replaces, and
# refusing at registration is the only moment that stays cheap to enforce.
# @args <model-file|path> --benchmark <id> --held-out <id> [--prompt-set <set>] [--notes <text>]
# @returns 0 on registration, 1 on any refusal (each one named on stdout).
# ---------------------------------------------------------------------------
function __model_register_trained() {
    local target="" benchmark="" held_out="" prompt_set="all" notes="" _arg
    while (( $# > 0 ))
    do
        _arg="$1"
        case "$_arg" in
            --benchmark)  benchmark="${2:-}"; shift 2 ;;
            --held-out)   held_out="${2:-}"; shift 2 ;;
            --prompt-set) prompt_set="${2:-}"; shift 2 ;;
            --notes)      notes="${2:-}"; shift 2 ;;
            --help|-h)    __model_usage; return 0 ;;
            *)            target="$_arg"; shift ;;
        esac
    done

    if [[ -z "$target" ]]
    then
        __tac_info "Registry" "[register-trained <file> --benchmark <id> --held-out <id>]" "$C_Error"
        return 1
    fi

    # A bare name is resolved against the directory a converted artifact belongs in; a
    # path is used as given.
    local model_file model_path
    model_file="$(basename "$target")"
    if [[ -f "$target" ]]
    then
        model_path="$target"
    else
        model_path="$LLAMA_MODEL_DIR/$model_file"
    fi
    if [[ ! -f "$model_path" ]]
    then
        __tac_info "Registry" "[no such file: $model_file]" "$C_Error"
        return 1
    fi
    # GGUF magic. A safetensors directory, a LoRA adapter or a truncated download must not
    # become a servable row.
    if [[ "$(head -c 4 "$model_path")" != "GGUF" ]]
    then
        __tac_info "Registry" "[not a GGUF file: $model_file]" "$C_Error"
        return 1
    fi
    if [[ -z "$benchmark" || -z "$held_out" ]]
    then
        __tac_info "Registry" "[refused — a trained artifact needs --benchmark and --held-out]" "$C_Error"
        return 1
    fi

    local row
    row="$(__llm_registry_row_for_file "$model_file")"
    if [[ -z "$row" ]]
    then
        __tac_info "Registry" "[no registry row — place it in the model dir, then 'model scan']" "$C_Error"
        return 1
    fi

    # prompt-sets.sh is a standalone library (spec-decode-bench.sh, autotune-model.sh and
    # spec_dec_crossover.sh each source it directly), not a member of the interactive
    # module list — so load it on demand through the shared helper, which REPORTS a
    # missing or failing file rather than swallowing it.
    # `type -t` writes nothing to stderr for an undefined function, so the exit code is
    # the whole signal and needs no redirect.
    if ! type -t __prompt_set_revision >/dev/null
    then
        __tac_source_submodules "$TACTICAL_REPO_ROOT/scripts" "llm-model" prompt-sets
    fi

    local revision=""
    if ! revision="$(__prompt_set_revision "$prompt_set")" || [[ -z "$revision" ]]
    then
        __tac_info "Registry" "[unknown prompt set '$prompt_set' — refusing to record a revision]" "$C_Error"
        return 1
    fi

    local digest size
    size="$(du -h "$model_path" | cut -f1)"
    __tac_info "Registry" "[hashing $model_file ($size) — the artifact's identity]" "$C_Dim"
    digest="$(sha256sum "$model_path" | awk '{print $1}')"

    local path=""
    if ! path="$(__llm_provenance_write "$model_file" "$benchmark" "$held_out" "$revision" "$digest" "$notes")"
    then
        __tac_info "Registry" "[could not write provenance for $model_file]" "$C_Error"
        return 1
    fi

    __tac_info "Registry" "[registered row $row: $model_file]" "$C_Success"
    printf '%s\n' "  benchmark  : $benchmark"
    printf '%s\n' "  held-out   : $held_out"
    printf '%s\n' "  prompt set : $revision"
    printf '%s\n' "  sha256     : $digest"
    printf '%s\n' "  provenance : $path"
    return 0
}

# ---------------------------------------------------------------------------
# __model_usage
# @description Print the model command usage summary.
# @returns 0 always.
# ---------------------------------------------------------------------------
function __model_usage() {
    echo "Usage: model {scan|list|default|use|stop|status|doctor|recommend|info|eval|bench|report|autotune|\
bench-diff|bench-compare|bench-latest|bench-history|delete|archive|download|register-trained}"
    echo "  scan       - Scan $LLAMA_MODEL_DIR, read GGUF metadata, auto-calculate params"
    echo "  list       - Show numbered model registry (${PLAY_MARK} = active, * = default)"
    echo "  default [N] - Show current default LLM, or set it to model #N"
    echo "  use N [--ctx-size N] - Start model #N with optimal settings"
    echo "  stop       - Stop llama-server"
    echo "  status     - Show what's running (--json|--plain supported)"
    echo "  lanes      - Per-lane prompt-cache hit rate (metadata surfaced by --metrics)"
    echo "  doctor     - Validate registry/default/GPU/watchdog/ports"
    echo "  recommend  - Rank scanned models for a 4GB VRAM system"
    echo "  info N     - Detailed info for model #N"
    echo "  eval [MODEL...] - Rate capability at recorded config (alias for bench --eval-only)"
    echo "  bench [MODEL...] - Benchmark all on-disk models or a selected subset"
    echo "             --eval-only rates capability without autotune/burn; --no-eval is speed-only"
    echo "  report     - Fleet capability scorecard (throughput + correctness + contract + perf)"
    echo "  bench check - Check if a bench run is active (lock status)"
    echo "  bench --help - Show bench-specific usage and selector examples"
    echo "  autotune N [--backend native|python] [--ctx-size N] [--trials N]"
    echo "             - Sweep safe runtime configs and save best profile for model #N"
    echo "  bench-diff - Compare the latest two bench TSVs (or pass old/new files)"
    echo "  bench-compare - Alias for bench-diff"
    echo "  bench-latest - Show the newest saved benchmark TSV"
    echo "  bench-history - Summarise recent saved benchmark TSV runs
  bench-trend   - Compare latest bench TPS vs baseline, flag >15% drops"
    echo "  delete N   - Permanently delete model #N from disk and registry (--dry-run)"
    echo "  archive N  - Move model #N to archive/ and remove from registry (--dry-run)"
    echo "  download   - Download GGUF models from Hugging Face (repo:file)"
    echo "  register-trained <file> --benchmark <id> --held-out <id> [--prompt-set <set>]"
    echo "             - Register a TRAINED artifact with its eval provenance (regenerates nothing)"
    echo ""
    echo "Options:"
    echo "  --ctx-size N  Override context window (default from models.conf)"
    echo ""
    echo "Also: serve [--ctx-size N]  Start default LLM with optional context override"
    echo "      halt                  Stop the LLM server"
    return 0
}

# @extractable: model() is the largest function (~240 lines, measured 2026-11-10).
# When splitting into modules, extract it into its own file (e.g.
# ~/.bashrc.d/11-llm-model.sh) along with __renumber_registry, __quant_label,
# and __save_model_ctx.
function model() {
    local action="${1:-}"
    (( $# > 0 )) && shift

    case "$action" in
        scan)
            __model_scan "$@"
            ;;

        list)
            __model_list "$@"
            ;;

        default)
            __model_default "${1:-}"
            ;;

        use)
            # Parse --ctx-size and --idle-timeout overrides from remaining args
            local _use_ctx="" _use_idle=""
            local _use_num="${1:-}"
            # swallow-ok: shifting past the arguments is a no-op with nothing to report
            shift 2>/dev/null || true
            while [[ $# -gt 0 ]]
            do
                case "$1" in
                    --ctx-size|--ctx)
                        _use_ctx="$2"
                        shift 2
                        ;;
                    --idle-timeout|--idle)
                        _use_idle="$2"
                        shift 2
                        ;;
                    *)
                        shift
                        ;;
                esac
            done
            if [[ -n "$_use_ctx" ]]
            then
                export TAC_CTX_SIZE="$_use_ctx"
            fi
            if [[ -n "$_use_idle" ]]
            then
                if [[ ! "$_use_idle" =~ ^[0-9]+$ ]]
                then
                    __tac_info "Error" \
                        "[--idle-timeout must be a whole number of seconds: '$_use_idle']" \
                        "$C_Error"
                    return 1
                fi
                export TAC_IDLE_TIMEOUT="$_use_idle"
            fi
            __model_use "$_use_num"
            ;;

        stop)
            __model_stop
            ;;

        status)
            __model_status "${1:-}"
            ;;

        lanes)
            # SWITCH-CONSOLE-METRICS-001: the lane-health surface for the two
            # Prometheus counters the resident lanes now expose.  Lives in the
            # telemetry module because it reads the endpoint, not the registry.
            __llm_lanes_report
            ;;

        doctor)
            __model_doctor "${1:-}"
            ;;

        recommend)
            __model_recommend
            ;;

        ctx-check)
            # CTXBUDGET-003: the observed-profile check is opt-in on purpose — a
            # registry with no measurable profile exits 2, so it must not turn a routine
            # gate red.  The script reads the header by name and changes no certification.
            local _ctx_probe="${BASH_SOURCE[0]%/*}/check-ctx-profile.sh"
            "$_ctx_probe" "$@"
            ;;

        info)
            __model_info "${1:-}"
            ;;

        report)
            __model_report "$@"
            ;;

        eval)
            case "${1:-}" in
                --help|-h|help)
                    echo "Usage: model eval [MODEL ...]"
                    echo ""
                    echo "Rate capability at each row's recorded config (no autotune, no burn)."
                    echo "Equivalent to: model bench --eval-only [MODEL ...]"
                    echo "Artefacts write to \$LLM_STATE_DIR/evals/ and \$LLM_STATE_DIR/outcomes/."
                    echo "Knobs: LLM_BENCH_OUTCOMES_REPEAT (default 1), LLM_BENCH_CONTRACT_REPEAT (default 3)."
                    echo "View results with: model list | model info N | model report"
                    return 0
                    ;;
                *)
                    model bench --eval-only "$@"
                    ;;
            esac
            ;;

        bench)
            # Capability-eval flags are consumed HERE, before selector matching:
            # a "--eval" left in "$@" would be substring-matched against model
            # names like any other selector text.  The stage is on by default
            # (v187); --eval-only rates capability without the burn or autotune.
            local -a _bench_eval_args=()
            local _bench_eval_arg
            for _bench_eval_arg in "$@"
            do
                case "$_bench_eval_arg" in
                    --eval|--with-eval) export LLM_BENCH_EVAL=1 ;;
                    --eval-only|--rate-only) export LLM_BENCH_EVAL=1 LLM_BENCH_EVAL_ONLY=1 ;;
                    --no-eval|--skip-eval) export LLM_BENCH_EVAL=0; unset LLM_BENCH_EVAL_ONLY ;;
                    *) _bench_eval_args+=("$_bench_eval_arg") ;;
                esac
            done
            if (( ${#_bench_eval_args[@]} > 0 ))
            then
                set -- "${_bench_eval_args[@]}"
            else
                set --
            fi
            # Check subcommand: --check / check queries lock status without running.
            case "${1:-}" in
                --help|-h|help)
                    echo "Usage: model bench [--eval|--no-eval|--eval-only] [MODEL ...]"
                    echo ""
                    echo "Selectors (OR semantics):"
                    echo "  - Number: exact model row match (e.g. 6 15)"
                    echo "  - Text: case-insensitive substring of model name or file"
                    echo ""
                    echo "Examples:"
                    echo "  model bench"
                    echo "  model bench 6 15"
                    echo "  model bench qwen phi"
                    echo "  model bench --eval-only 6    (rate capability only: no autotune, no burn)"
                    echo "  model bench --no-eval        (speed-only; eval is ON by default)"
                    echo ""
                    echo "Environment knobs:"
                    echo "  LLM_BENCH_EVAL               0 disables the capability-eval stage (default: on)"
                    echo "  LLM_BENCH_EVAL_ONLY          1 = eval-only mode (same as --eval-only)"
                    echo "  LLM_BENCH_SKIP_PERF/OUTCOMES/CONTRACT   Skip one eval axis"
                    echo "  LLM_BENCH_EVAL_REPETITIONS   Perf workload repetitions (default 3)"
                    echo "  LLM_BENCH_OUTCOMES_REPEAT    Outcome samples per case (default 1)"
                    echo "  LLM_BENCH_CONTRACT_REPEAT    Contract probes per workload (default 3)"
                    echo "  LLM_BENCH_MODEL_TIMEOUT      Per-model timeout seconds"
                    echo "  LLM_BENCH_REQUEST_TIMEOUT    Burn request timeout seconds"
                    echo "  LLM_BENCH_BURN_TOKENS        Burn max_tokens (default 768)"
                    echo "  LLM_BENCH_COOLDOWN_SEC       Cooldown between models"
                    return 0
                    ;;
                --check|check)
                    local _bench_lock="${LLM_BENCH_LOCK_FILE:-/tmp/llm-bench.lock}"
                    local _bench_pid="${LLM_BENCH_PID_FILE:-/tmp/llm-bench.pid}"
                    if [[ -f "$_bench_lock" ]]
                    then
                        if command -v lsof >/dev/null 2>&1 && lsof "$_bench_lock" >/dev/null 2>&1
                        then
                            # Read the owner through a plain assignment: `$(<file || cmd)` is
                            # not the read-then-fallback it looks like.  Bash's `$(<file)` takes
                            # no trailing command, so the `|| echo unknown` never ran and an
                            # unreadable lock reported an empty PID instead of `unknown`.
                            local _bench_owner
                            _bench_owner=$(< "$_bench_lock" 2>/dev/null) || _bench_owner=""
                            __tac_info "Bench" "[RUNNING — lock held by PID ${_bench_owner:-unknown}]" "$C_Warning"
                            return 0
                        else
                            __tac_info "Bench" "[STALE — lock file exists but no active holder]" "$C_Warning"
                            __tac_info "Bench" "[Run 'model bench' to auto-clean and start]" "$C_Dim"
                            return 0
                        fi
                    fi
                    __tac_info "Bench" "[IDLE — no bench running]" "$C_Success"
                    return 0
                    ;;
                *) ;;
            esac
            __model_bench "$@"
            ;;

        autotune)
            # Clear stale traps from previous killed autotune runs
            trap - INT TERM EXIT
            if [[ "${1:-}" == "all" ]]
            then
                shift
                # The batch's exit code is the verdict: 3 = stopped for the adapter,
                # 1 = rows failed, 0 = clean (2026-09-15 — it used to return 0 even on
                # a 2-of-2 failure, and this line then announced "[Complete]" over it).
                _at_rc=0
                __model_autotune_clean_room --all-but-done "$@" || _at_rc=$?
                if (( _at_rc == 0 ))
                then
                    __tac_info "Autotune All" "[Complete — all untuned models processed]" "$C_Success"
                elif (( _at_rc == 3 ))
                then
                    __tac_info "Autotune All" "[STOPPED for the adapter (exit 3) — see the HALTED line above; restart WSL before re-running the printed resume command]" "$C_Error"
                    return 1
                else
                    __tac_info "Autotune All" "[INCOMPLETE — see the FAILED line above, then re-run the printed resume command]" "$C_Error"
                    return 1
                fi
                return 0
            fi
            if [[ "${1:-}" == "--help" || "${1:-}" == "-h" || "${1:-}" == "help" ]]
            then
                __model_autotune_help
                return 0
            fi
            # Route to the standalone autotune script (proven, no --fit bug).
            # Forward all remaining args so flags like --workload reach it.
            # A RETIRED row is still honoured when named explicitly — that is the documented
            # override — but it must never be silent (v114).  The tombstone records WHY, and
            # this path bypassed the warning that bin/autotune-rows.sh already prints, so
            # `model autotune 5` stopped the chat lane and staged a retired artefact without a
            # word (measured 2026-11-10 09:16).  Row numbers are not identities: resolve the
            # number to its FILE through the registry before asking.
            _at_row="${1:-}"
            if [[ -n "$_at_row" && "$_at_row" != -* ]]
            then
                _at_file="$_at_row"
                if [[ "$_at_row" =~ ^[0-9]+$ && -n "${LLM_REGISTRY:-}" ]]
                then
                    _at_file="$(awk -F'|' -v n="$_at_row" '$1 == n {print $3; exit}' "$LLM_REGISTRY")"
                fi
                if _at_why="$(_tac_retired_reason "$_at_file")"
                then
                    __tac_info "Autotune" "[RETIRED row — ${_at_why}]" "$C_Warning"
                    __tac_info "Autotune" "[running it because you named it explicitly; a sweep skips it]" "$C_Warning"
                fi
            fi
            __model_autotune_clean_room "$@"
            ;;

        bench-diff)
            __model_bench_diff "$@"
            ;;

        bench-compare)
            __model_bench_diff "$@"
            ;;

        bench-latest)
            __model_bench_latest
            ;;

        bench-history)
            __model_bench_history "${1:-}"
            ;;

        bench-trend)
            __model_bench_trend
            ;;

        delete)
            __model_delete "$@"
            ;;

        download)
            __model_download "$@"
            ;;

        register-trained)
            __model_register_trained "$@"
            ;;

        archive)
            __model_archive "$@"
            ;;

        token-plan-quota|tp-quota|tpq)
            __model_token_plan_quota
            ;;

        *)
            __model_usage
            ;;
    esac
}

# serve/halt/mlogs — convenience wrappers for the model manager.

# ---------------------------------------------------------------------------
# __llm_build — Build or rebuild llama-server from source with CUDA.
#
# Pulls the latest upstream llama.cpp, configures with this repo's CUDA CMake flags for the
# card the box actually has (compute capability read from the driver, the host profile's
# LLAMA_CUDA_ARCH when it cannot be read), builds llama-server into ${LLAMA_BUILD_DIR}, and
# reports the commit and size that landed.
#
# Usage:   llm-build [--quick] [--no-pull] [--fresh] [--yes]
# Options:
#   --quick     Skip cmake reconfigure when the build dir already exists
#              (just rebuild the binary with existing CMake cache)
#   --no-pull   Skip git pull (rebuild the current checkout only)
#   --fresh     Move the build tree aside before configuring, even for a small jump
#   --yes       Skip the pre-flight confirmation (for deliberate, scripted use)
#
# Tuning (environment):
#   LLAMA_BUILD_FRESH_AT  Commit jump that forces a fresh tree (default 20; 0 always)
#
# A pull is NOT free (2026-09-14): it moves the source under a tree the live
# CUDA lane may be serving, and a reconfiguration is a 40-60 min rebuild.  One
# such gap silently removed --mmap/--no-mmap/--mlock and broke every launch path
# that passed them.  So the plan (pull from → commit, flag churn, rebuild path,
# lane impact) is printed first and confirmed; with no terminal to confirm on,
# it FAILS CLOSED rather than pulling — pass --yes or --no-pull.
# ---------------------------------------------------------------------------
# __llm_opencl_params — validate this box's OpenCL lane and print `dir|adreno|target`.
# One place for the four refusals, so __llm_build_opencl below reads as the build it performs.
# Returns 1 with a named reason on bad input; 0 with the triple on stdout.
function __llm_opencl_params() {
    local dir="${LLAMA_OPENCL_DIR:-}"
    local adreno="${LLAMA_OPENCL_ADRENO:-0}"
    local target="${LLAMA_OPENCL_TARGET:-300}"
    if [[ -z "$dir" ]]; then
        __tac_info "Error" "LLAMA_OPENCL_ENABLE=1 but LLAMA_OPENCL_DIR is unset - refusing to guess a tree" \
            "$C_Error"
        return 1
    fi
    if [[ "$adreno" != "0" && "$adreno" != "1" ]]; then
        __tac_info "Error" "LLAMA_OPENCL_ADRENO must be 0 or 1 (got '${adreno}')" "$C_Error"
        return 1
    fi
    if [[ ! "$target" =~ ^[0-9]+$ ]]; then
        __tac_info "Error" "LLAMA_OPENCL_TARGET must be numeric (got '${target}')" "$C_Error"
        return 1
    fi
    printf '%s|%s|%s\n' "$dir" "$adreno" "$target"
}

# __llm_opencl_restore_tree <odir> <aside> — put a moved-aside tree back after a failed build.
# The lanes were serving <odir>; leaving it empty or half-built is what took all three Xe lanes
# down on 2026-11-18.  A half-configured new tree is kept beside it as .failed-<ts>, never deleted.
function __llm_opencl_restore_tree() {
    local odir="$1"
    local aside="$2"
    local failed_tree
    [[ -n "$aside" ]] || return 0
    if [[ -e "$odir" ]]; then
        failed_tree="${odir}.failed-$(date -u +%Y%m%dT%H%M%SZ)"
        mv "$odir" "$failed_tree" || __tac_info "Error" "could not set ${odir} aside" "$C_Error"
    fi
    if mv "$aside" "$odir"; then
        __tac_info "OpenCL" "build did not succeed - the previous tree is back at ${odir}" "$C_Warning"
        return 0
    fi
    __tac_info "Error" "could not restore ${aside} to ${odir} - the Xe lanes have no tree" "$C_Error"
    return 1
}
# ---------------------------------------------------------------------------
# __llm_build_opencl — build the OpenCL (Intel Xe) server, when THIS box serves one.
#
# WHY IT LIVES HERE (2026-11-18).  build-opencl/ was a hand configure from a ~/llama-src
# tarball, so the tree the Xe lanes execute could never report a commit and drifted the
# moment the checkout moved; llm-build passed no OpenCL flag at all.  Wayne's order was
# "add a capability to llm-build for build-opencl for xe gpus", with the Xe rebuild AFTER
# the CUDA one — so this is called at the END of a CUDA build, never instead of it.
#
# A CUDA-only box is untouched: with LLAMA_OPENCL_ENABLE unset or 0 this returns at once.
# The XPS declares 1 with its dir/target/adreno, the ASUS declares 0, and no code here
# names a box.
#
# TWO CONSTRAINTS, both measured on the XPS:
#   * The RPATH pins the CONFIGURE path, so the tree must be configured at its FINAL name
#     (build-opencl), never configured elsewhere and moved into place.
#   * A cache configured from ANOTHER source keeps compiling that source.  Measured: this
#     box's build-opencl/ was configured from ~/llama-src/b6b003d2..., so configuring into
#     it would have rebuilt the tarball and reported success.
#
# Arguments: <root> <jobs> <lock_wait> <heavy_job> <quick:true|false>
# Returns: 0 built or nothing to do; 1 refused or failed.  Non-fatal to its caller.
# ---------------------------------------------------------------------------
function __llm_build_opencl() {
    local root="${1:?root}" jobs="${2:?jobs}" lock_wait="${3:?}" heavy_job="${4:?heavy_job}"
    local quick="${5:-false}"
    # 0 = this box serves no Xe device; a CUDA-only box must not grow an OpenCL step.
    [[ "${LLAMA_OPENCL_ENABLE:-0}" == "1" ]] || return 0

    local params=""
    params="$(__llm_opencl_params)" || return 1
    local odir="" adreno="" target=""
    IFS='|' read -r odir adreno target <<< "$params"

    # A cache configured from another source keeps compiling THAT source (see the header).
    # `moved_aside` is what makes the move SAFE: if the build below fails, this tree goes
    # back, because the lanes were serving it.
    local moved_aside=""
    if [[ -f "$odir/CMakeCache.txt" ]]; then
        local home_dir=""
        home_dir="$(sed -n 's/^CMAKE_HOME_DIRECTORY:INTERNAL=//p' "$odir/CMakeCache.txt" | head -1)"
        if [[ -n "$home_dir" && "$home_dir" != "$root" ]]; then
            local aside
            aside="${odir}.foreign-$(date -u +%Y%m%dT%H%M%SZ)"
            __tac_info "OpenCL" "tree was configured from ${home_dir} - moving it aside and configuring fresh" \
                "$C_Warning"
            if ! mv "$odir" "$aside"; then
                __tac_info "Error" "could not move ${odir} aside; refusing to build into a foreign cache" \
                    "$C_Error"
                return 1
            fi
            moved_aside="$aside"
        fi
    fi

    local adreno_flag="OFF"
    [[ "$adreno" == "1" ]] && adreno_flag="ON"

    local rc_configure=0
    if [[ "$quick" != "true" || ! -f "$odir/CMakeCache.txt" ]]; then
        # No libOpenCL.so dev symlink exists on this box (only libOpenCL.so.1), so the
        # library is pinned by path rather than left to find_package.
        local ocl_lib="${LLAMA_OPENCL_LIBRARY:-/usr/lib/x86_64-linux-gnu/libOpenCL.so.1}"
        __tac_info "OpenCL" "configuring ${odir} from ${root} (target ${target}, adreno ${adreno_flag})" \
            "$C_Info"
        # -S is not decoration: `cmake -B` without it takes the CALLER's working directory as
        # the source.  Measured 2026-11-18 on the first real run: called from the console repo
        # it configured "…/ubuntu-console" and died on a missing CMakeLists.txt.
        "$heavy_job" --timeout "$lock_wait" cmake -S "$root" -B "$odir" \
            -DCMAKE_BUILD_TYPE=Release \
            -DGGML_CUDA=OFF \
            -DGGML_OPENCL=ON \
            -DGGML_OPENCL_USE_ADRENO_KERNELS="${adreno_flag}" \
            -DGGML_OPENCL_TARGET_VERSION="${target}" \
            -DGGML_OPENCL_EMBED_KERNELS=ON \
            -DOpenCL_LIBRARY="${ocl_lib}" \
            -DGGML_NATIVE=ON \
            -DGGML_OPENMP=ON \
            -DGGML_CCACHE=ON \
            -DBUILD_SHARED_LIBS=ON \
            -DLLAMA_BUILD_SERVER=ON \
            2>&1 | tail -5
        rc_configure=${PIPESTATUS[0]}
        # 3 is bin/heavy-job's lock-timeout status, as at the CUDA configure above.
        if (( rc_configure == 3 )); then
            __tac_info "Refused" "heavy-job lock not acquired for the OpenCL configure" "$C_Error"
        elif (( rc_configure != 0 )); then
            __tac_info "Error" "OpenCL configuration failed (exit=${rc_configure})" "$C_Error"
        fi
    else
        __tac_info "OpenCL" "using the existing cache (--quick)" "$C_Dim"
    fi

    local rc_build=0
    if (( rc_configure == 0 )); then
        __tac_info "OpenCL" "compiling llama-server (${jobs} threads) ..." "$C_Info"
        "$heavy_job" --timeout "$lock_wait" cmake --build "$odir" --target llama-server -j"$jobs" 2>&1 | tail -5
        rc_build=${PIPESTATUS[0]}
        if (( rc_build == 3 )); then
            __tac_info "Refused" "heavy-job lock not acquired for the OpenCL build" "$C_Error"
        elif (( rc_build != 0 )); then
            __tac_info "Error" "OpenCL build failed (exit=${rc_build})" "$C_Error"
        fi
    fi

    # ONE failure tail, so the tree is put back before returning (see the helper).
    if (( rc_configure != 0 || rc_build != 0 )) || [[ ! -x "$odir/bin/llama-server" ]]; then
        __llm_opencl_restore_tree "$odir" "$moved_aside"
        (( rc_configure != 0 )) && return 1
        (( rc_build != 0 )) && return "$rc_build"
        __tac_info "Error" "OpenCL binary not found at ${odir}/bin/llama-server" "$C_Error"
        return 1
    fi

    local ocommit
    # swallow-ok: an unreadable commit prints "?"; the build already succeeded
    ocommit="$(git -C "$root" rev-parse --short HEAD 2>/dev/null || echo "?")"
    __tac_info "Done" "OpenCL llama-server built: commit ${ocommit} (${odir}/bin/llama-server)" "$C_Success"
    # The running Xe lanes keep the OLD inode until restarted, and three of them do not fit at
    # once (two of three by ctx, measured), so name the restart rather than doing it.
    __tac_info "OpenCL" "running Xe lanes still execute the old inode - restart them individually" "$C_Dim"
    return 0
}

# llm-build — the entry point; its options and the pull/rebuild reasoning are in the block above.
function llm-build() {
    local quick=false no_pull=false yes=false fresh=false
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --quick) quick=true; shift ;;
            --no-pull) no_pull=true; shift ;;
            --fresh) fresh=true; shift ;;
            --yes|-y) yes=true; shift ;;
            *) __tac_info "Usage" "llm-build [--quick] [--no-pull] [--fresh] [--yes]" "$C_Warning"; return 1 ;;
        esac
    done

    local root="${LLAMA_ROOT:-$HOME/llama.cpp}"
    if [[ ! -d "$root" ]]; then
        __tac_info "Clone" "Cloning llama.cpp from github.com/ggml-org/llama.cpp ..." "$C_Info"
        git clone https://github.com/ggml-org/llama.cpp.git "$root" || {
            __tac_info "Error" "Clone failed" "$C_Error"; return 1
        }
        no_pull=true  # already on latest after clone
    fi

    cd "$root" || return 1

    # The tree to build in.  One tree per box: the arm64 host serves build-cuda/, so a
    # rebuild that landed in build/ would spend 40-60 minutes producing a binary no
    # launcher reads and leave the serving tree untouched.  Declared by the host
    # profile (LLAMA_BUILD_DIR); build/ remains the default for a box that declares none.
    local build_dir="${LLAMA_BUILD_DIR:-$root/build}"
    # The tree must live inside the checkout being pulled.  The host profile exports an
    # absolute LLAMA_BUILD_DIR, so a caller that overrides LLAMA_ROOT alone would pull one
    # tree and build another - and report Done.  Measured 2026-11-05: a test fixture with a
    # temp LLAMA_ROOT was configuring the real build-cuda/ through this gap.
    if [[ "$build_dir" != "$root"/* ]]
    then
        __tac_info "Error" "LLAMA_BUILD_DIR (${build_dir}) is outside the checkout (${root}) - refusing" "$C_Error"
        return 1
    fi

    # A symlinked tree is refused outright: `cmake -B` follows the link and reuses the cache
    # (and objects) of whatever it points at.  Measured 2026-11-05: build-cuda/ was a link into
    # the previous checkout, and the rebuild reconciled a 147-commit-old cache, reported Done,
    # and produced nothing current.  Checked here, before the plan, so no row advertises a tree
    # that will not be built.
    if [[ -L "$build_dir" ]]
    then
        __tac_info "Refused" "${build_dir} is a symlink (-> $(readlink "$build_dir")) - cmake -B would\
 follow it into that tree; unlink it first" "$C_Error"
        return 1
    fi

    # ---- Quiet gate -------------------------------------------------------------
    # A rebuild saturates the box and rewrites the tree both lanes execute from, so it may
    # only run into a QUIET box, and it takes the same lock other heavy jobs queue behind
    # (bin/heavy-job).  `--status` exits 0 whether the lock is free or BUSY - the WORD is
    # the answer, never the status - and an unreadable lock file is reported as not quiet,
    # which is the safe reading.
    local heavy_job="${TACTICAL_REPO_ROOT:?}/bin/heavy-job"
    local lock_wait="${LLAMA_BUILD_LOCK_WAIT_S:-0}"
    local lock_busy=false lock_note="free"
    if [[ -n "${HEAVY_JOB_HELD:-}" ]]
    then
        lock_note="inside a heavy-job session (already held)"
    else
        local lock_state=""
        # swallow-ok: an unreadable lock state is treated as NOT quiet by the branch below
        lock_state="$("$heavy_job" --status 2>&1)"
        case "$lock_state" in
            *"heavy-job: free"*) ;;
            *BUSY*) lock_busy=true; lock_note="${lock_state#heavy-job: }" ;;
            *) lock_busy=true; lock_note="lock state unreadable: ${lock_state}" ;;
        esac
    fi

    # CI jobs do not take bin/heavy-job - the workflow calls bats directly - so the lock
    # cannot see them, and a suite beside a -j20 CUDA compile slows both and can redden
    # timing-sensitive cases (measured 2026-11-05: a rebuild was cleared as "free" while a
    # 77-file BATS suite was running).  A runner worker therefore counts as NOT quiet;
    # LLAMA_BUILD_ALLOW_CI=1 is the deliberate override for building through one.  The
    # pattern is bracketed so the probe cannot match its own command line.
    local ci_workers=0
    # swallow-ok: no pgrep, or no match, reads as no CI job - the lock above still decides
    ci_workers=$(pgrep -fc '[R]unner\.Worker' 2>/dev/null) || ci_workers=0
    if [[ -z "${LLAMA_BUILD_ALLOW_CI:-}" && "$lock_busy" != "true" && "$ci_workers" -gt 0 ]]
    then
        lock_busy=true
        lock_note="${ci_workers} CI runner worker(s) active - set LLAMA_BUILD_ALLOW_CI=1 to build anyway"
    fi

    # ---- Third input: the CARD itself ---------------------------------------------------------
    # The two inputs above cannot see a GPU consumer that takes no lock and starts no runner job.
    # Measured 2026-11-14: an investigator pytest suite (tests/gpu, -n 8) held 5768 of 8192 MiB
    # while `heavy-job --status` read free and no runner worker existed, so a rebuild would have
    # started into it.  `gpu-busy.sh` is the box's card detector; it is asked here additively,
    # under the same override, because it also answers BUSY when our OWN lane is serving - and a
    # lane doing useful work is a normal time to rebuild, as long as nothing else holds the card.
    # Its --json carries the reasons, so those two cases are told apart instead of collapsed into
    # one busy word.
    #
    # The path is resolved through TACTICAL_REPO_ROOT, which is the seam the build cases use:
    # tests/unit/44 mirrors the root and drops a `bin/gpu-busy.sh` double into it, so a case
    # states the card's verdict instead of asking the real one.  Without that, the three
    # architecture cases (v83) went red on the CI runner simply because a GPU tenant held the
    # card at 14:48 (measured 2026-11-14, "held by foreign-app") and passed here whenever it
    # was free - a gate read through box state is not a test of the gate.
    local card_held=""
    # LLAMA_BUILD_ALLOW_CI deliberately does NOT waive this one: it exists to build THROUGH a CI
    # job, and a CI job is not a GPU tenant.  The card has its own override so that building past
    # a real tenant is a separate, named decision rather than a side effect of the CI waiver.
    if [[ -z "${LLAMA_BUILD_ALLOW_CARD:-}" && "$lock_busy" != "true" ]]
    then
        local _card_json=""
        # swallow-ok: an unreadable verdict leaves the gate as it was - the lock and CI inputs still decide
        _card_json=$("${TACTICAL_REPO_ROOT:?}/bin/gpu-busy.sh" --json 2>/dev/null) || true
        case "$_card_json" in
            *'"busy":true'*)
                # Only a reason naming ANOTHER tenant is a refusal.  `foreign-app` and
                # `declared:` say something else holds the card; `util`/`suppressed`/`serving`
                # describe our own lane's work, which is a normal time to rebuild.  The arm
                # field is not read: `"arm":"foreign-app"` repeats the word and would make a
                # reasons-less verdict look held.
                card_held=$(printf '%s' "$_card_json" | tr ',' '\n' \
                    | grep -oE '"(foreign-app[^"]*|declared:[^"]*|lock:[^"]*)"' | head -1 | tr -d '"')
                ;;
        esac
        if [[ -n "$card_held" ]]
        then
            lock_busy=true
            lock_note="the CUDA card is held by ${card_held} - set LLAMA_BUILD_ALLOW_CARD=1 to build anyway"
        fi
    fi

    # ---- Pre-flight plan: what would actually change, and what does it affect?
    # The thing a rebuild replaces is the binary the CUDA lane launches, so name THAT tree.
    # This used to test the retired `~/.local/bin/cuda-llama-server` symlink, which no
    # longer exists, so it printed "nothing live serves this tree" while both units ran
    # build-cuda/ (measured 2026-11-05 - a false reassurance before a destructive rebuild).
    local lane_target="${LLAMA_CUDA_SERVER_BIN:-}"
    local lane_unit="${LLAMA_CUDA_LANE_UNIT:-unit unset}"
    local lane_impact="no CUDA lane binary resolves in this environment"
    if [[ -n "$lane_target" ]]; then
        if [[ "${lane_target%/bin/llama-server}" == "$build_dir" ]]; then
            lane_impact="the CUDA lane (${lane_unit}) serves THIS tree - a rebuild replaces its binary"
        else
            lane_impact="the CUDA lane serves ${lane_target}, NOT this tree"
        fi
    fi

    local upstream="" behind="" target="" churn="" build_mode="full reconfigure"
    [[ "$quick" == "true" ]] && build_mode="--quick: reuse the existing CMake cache"
    if [[ "$no_pull" == "true" ]]; then
        upstream="(skipped: --no-pull)"
    else
        # swallow-ok: a best-effort fetch that updates the comparison; the rows print '?' when it could not
        git fetch --quiet origin 2>/dev/null || true
        # swallow-ok: an unset upstream is the case the '?' rows below exist for
        upstream=$(git rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true)
        if [[ -n "$upstream" ]]; then
            # swallow-ok: a question mark is the printed unknown; the report shows it as one rather than as zero
            behind=$(git rev-list --count "HEAD..$upstream" 2>/dev/null || echo "?")
            # swallow-ok: a question mark is the printed unknown; the report shows it as one rather than as zero
            target=$(git rev-parse --short "$upstream" 2>/dev/null || echo "?")
            # The hazard class that has actually bitten us: flag/default churn.
            # swallow-ok: a diffstat for the report; no output means the row simply omits the figure
            churn=$(git diff --stat "HEAD..$upstream" -- common/arg.cpp common/common.h 2>/dev/null | tail -1)
            [[ -z "$churn" ]] && churn="none (no changes to common/arg.cpp or common/common.h)"
        else
            upstream="(no upstream tracking branch)"
        fi
    fi

    echo ""
    __tac_info "Plan" "llama.cpp build plan - nothing has changed yet" "$C_Info"
    # swallow-ok: a question mark is the printed unknown; the report shows it as one rather than as zero
    echo "  source:   $root   @ $(git rev-parse --short HEAD 2>/dev/null || echo '?')"
    if [[ "$no_pull" == "true" ]]; then
        echo "  pull:     $upstream"
    else
        echo "  pull:     ${upstream} -> ${target:-?}   (${behind:-?} commits behind)"
        echo "  flags:    ${churn:-?}"
    fi
    echo "  build:    $build_dir   ($build_mode)"
    echo "  lock:     $lock_note"
    echo "  ci:       ${ci_workers} runner worker(s)${LLAMA_BUILD_ALLOW_CI:+ - override set, building anyway}"
    echo "  lane:     $lane_impact"
    echo ""

    # Refuse BEFORE the pull: a pull that moved the source while the build did not happen
    # would leave LLAMA_BUILD_VERSION advertising a commit the serving binary is not.
    if [[ "$lock_busy" == "true" ]]
    then
        __tac_info "Refused" "the box is not quiet, so nothing is pulled and nothing is built - ${lock_note}" "$C_Error"
        return 1
    fi

    if [[ "$no_pull" != "true" && "$yes" != "true" ]]; then
        if [[ -t 0 ]]; then
            local _ans=""
            read -r -p "  Proceed with this pull and rebuild? [y/N] " _ans
            if [[ ! "$_ans" =~ ^[Yy]([Ee][Ss])?$ ]]; then
                __tac_info "Aborted" "nothing pulled, nothing built" "$C_Warning"
                return 1
            fi
        else
            # No terminal to confirm on (a script, or an agent).  FAIL CLOSED:
            # silently moving the source under a live lane is the exact failure
            # this guard exists for.
            __tac_info "Refusing" "no terminal to confirm the pull on - nothing pulled, nothing built. Re-run with --yes to pull, or --no-pull to build the current checkout." "$C_Error"
            return 1
        fi
    fi

    # ---- Fresh tree for a large jump ---------------------------------------------------
    # A reconfigure in place is right for a few commits and wrong for a large forward: cmake
    # keeps objects built from the old tree, and a stale object graph is what "Done" then
    # advertises.  So the tree is MOVED aside when the jump is at least LLAMA_BUILD_FRESH_AT
    # (default 20) commits, or when --fresh asks for it.  Moved, never deleted: a lane may
    # still be executing the binary inside it, and a rename does not disturb that.
    local fresh_at="${LLAMA_BUILD_FRESH_AT:-20}"
    if [[ ! "$fresh_at" =~ ^[0-9]+$ ]]
    then
        __tac_info "Error" "LLAMA_BUILD_FRESH_AT is not a commit count: '${fresh_at}' - nothing pulled,\
 nothing built" "$C_Error"
        return 1
    fi
    # Under --no-pull nothing moves the source, so there is no pull jump to measure; the tree's
    # own staleness is still measurable and still decides.
    local jump=0
    if [[ "$no_pull" != "true" ]]
    then
        # swallow-ok: an untracked branch or a failed read counts as no jump, which leaves the tree alone
        jump=$(git rev-list --count "HEAD..@{u}" 2>/dev/null) || jump=0
    fi
    # The tree's OWN commit, not only the pull's.  `HEAD..@{u}` answers "how far is the source
    # from upstream", which is 0 when the checkout has already advanced and only the build stood
    # still - measured 2026-11-09: a tree 61 commits behind an up-to-date checkout, where that
    # rule moved nothing and the rebuild reused objects built from 3ed7284f2 while HEAD was
    # a4d4f2fd4.  The binary reports the commit it was built from, so the tree can be dated.
    local tree_commit="" tree_behind=0 tree_undated=false
    if [[ -x "$build_dir/bin/llama-server" ]]
    then
        # swallow-ok: an unreadable banner leaves tree_commit empty, and empty reads as STALE below
        tree_commit=$("$build_dir/bin/llama-server" --version 2>&1 \
            | sed -n 's/.*commit \([0-9a-f]\{7,40\}\).*/\1/p' | head -1)
    fi
    local head_short
    # swallow-ok: a checkout that cannot name HEAD has nothing to compare the tree against
    head_short=$(git rev-parse --short HEAD 2>/dev/null) || head_short=""
    if [[ -n "$head_short" ]]
    then
        # swallow-ok: an object id this repo does not know cannot date the tree, and the elif reads that as stale
        if [[ -n "$tree_commit" ]] && git cat-file -e "${tree_commit}^{commit}" 2>/dev/null
        then
            # swallow-ok: a failed count leaves 0, which reads as a tree that matches HEAD
            tree_behind=$(git rev-list --count "${tree_commit}..HEAD" 2>/dev/null) || tree_behind=0
        elif [[ -d "$build_dir" ]]
        then
            # A tree that exists but cannot say what it was built from is stale by definition.
            tree_undated=true
            tree_behind=$(( fresh_at + 1 ))
        fi
    fi
    if [[ -d "$build_dir" && ( "$fresh" == "true" || "$jump" -ge "$fresh_at" || "$tree_behind" -ge "$fresh_at" ) ]]
    then
        local why="requested with --fresh"
        if [[ "$fresh" != "true" ]]
        then
            if [[ "$jump" -ge "$fresh_at" ]]
            then
                why="${jump}-commit jump"
            elif [[ "$tree_undated" == "true" ]]
            then
                why="tree has no readable build commit"
            else
                why="${tree_behind}-commit tree lag"
            fi
        fi
        local prev_dir="${build_dir}.prev-${head_short:-unknown}"
        if [[ -e "$prev_dir" ]]
        then
            # An earlier run at this same commit already owns the rollback name.  Refusing there
            # blocks every later build after ONE interrupted run: a killed compile leaves the tree
            # undated, so the next run moves it again onto a taken name (measured 2026-11-09, when
            # a session kill stopped a compile and every retry then refused).  Take the next free
            # suffix instead - still no nesting, still nothing deleted.
            local _suffix=2
            while [[ -e "${prev_dir}-${_suffix}" ]]
            do
                _suffix=$(( _suffix + 1 ))
            done
            prev_dir="${prev_dir}-${_suffix}"
            __tac_info "Fresh" "rollback name taken; using ${prev_dir}" "$C_Dim"
        fi
        mv "$build_dir" "$prev_dir" || {
            __tac_info "Error" "could not move ${build_dir} aside" "$C_Error"; return 1
        }
        __tac_info "Fresh" "moved the build tree aside (${why}) -> ${prev_dir}" "$C_Info"
    fi

    # Pull latest upstream
    if [[ "$no_pull" != "true" ]]; then
        __tac_info "Pull" "Fetching latest upstream ..." "$C_Info"
        git pull --ff-only || {
            __tac_info "Error" "git pull failed (force-push? try: git fetch && git reset --hard origin/master)" "$C_Error"
            return 1
        }
    fi

    # Detect available parallelism
    local jobs
    # swallow-ok: a machine without nproc builds with 4 jobs, and the output names that choice
    jobs=$(nproc 2>/dev/null || echo 4)

    # The CUDA compute architecture belongs to the CARD, not to this repo: the RTX 3050 Ti
    # is Ampere 8.6, the arm64 box's RTX Spark is 12.1, and nvcc refuses an architecture it
    # does not know.  Ask the driver first; a box whose card cannot be read declares its own
    # in its host profile (LLAMA_CUDA_ARCH).  An unknown card STOPS the build and names the
    # variable - the old `86` literal compiled Ampere kernels on a 12.1 card and printed
    # that as a fallback rather than a guess.
    local cuda_arch=""
    local cuda_arch_src="driver"
    local _cuda_cap=""
    if command -v nvidia-smi >/dev/null 2>&1
    then
        # swallow-ok: an unreadable card leaves the value empty, and the error below names the variable to set
        _cuda_cap="$(nvidia-smi --query-gpu=compute_cap --format=csv,noheader 2>/dev/null)"
        _cuda_cap="${_cuda_cap%%$'\n'*}"
        _cuda_cap="${_cuda_cap// /}"
    fi
    if [[ "$_cuda_cap" =~ ^[0-9]+\.[0-9]+$ ]]
    then
        cuda_arch="${_cuda_cap/./}"
        # Blackwell GB10 / RTX Spark N1X (compute 12.1): target 121a-real so nvcc
        # compiles architecture-accelerated sm_121a Tensor Core instructions directly.
        if [[ "$cuda_arch" == "121" ]]
        then
            cuda_arch="${LLAMA_CUDA_ARCH:-121a-real}"
        fi
    else
        cuda_arch="${LLAMA_CUDA_ARCH:-}"
        cuda_arch_src="host profile"
        if [[ -z "$cuda_arch" ]]
        then
            local guess_refusal="compute capability unreadable and LLAMA_CUDA_ARCH unset - refusing to guess"
            __tac_info "Error" "${guess_refusal} (set LLAMA_CUDA_ARCH: 86 or 121a-real)" "$C_Error"
            return 1
        fi
    fi
    local fa_quants="${LLAMA_CUDA_FA_QUANTS:-q4_0-q4_0;q8_0-q8_0;f16-f16;bf16-bf16}"
    __tac_info "CUDA" "building for sm_${cuda_arch} (${cuda_arch_src}, fa_quants=${fa_quants})" "$C_Dim"

    # Configure with CMake (skip if --quick and CMakeCache exists)
    if [[ "$quick" != "true" || ! -f "$build_dir/CMakeCache.txt" ]]; then
        __tac_info "Configure" "Running CMake with CUDA flags (sm_${cuda_arch}) in ${build_dir} ..." "$C_Info"
        "$heavy_job" --timeout "$lock_wait" cmake -B "$build_dir" \
            -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_CUDA_ARCHITECTURES=${cuda_arch} \
            -DGGML_CUDA=ON \
            -DGGML_CUDA_FA=ON \
            -DGGML_CUDA_FA_QUANTS="${fa_quants}" \
            -DGGML_CUDA_GRAPHS=ON \
            -DGGML_CUDA_NCCL=ON \
            -DGGML_CUDA_COMPRESSION_MODE=size \
            -DGGML_NATIVE=ON \
            -DGGML_OPENMP=ON \
            -DGGML_CCACHE=ON \
            -DBUILD_SHARED_LIBS=ON \
            -DLLAMA_BUILD_SERVER=ON \
            -DLLAMA_BUILD_EXAMPLES=ON \
            -DLLAMA_BUILD_TESTS=ON \
            2>&1 | tail -5
        # `tail` exits 0 whatever cmake did, so the pipeline's status proves nothing:
        # read cmake's own from PIPESTATUS[0] (the repo idiom, scripts/04-aliases.sh).
        # It must be captured in the SAME command as the `local` — a bare `local`
        # between the pipeline and the assignment clobbers PIPESTATUS (measured), and
        # the expansion happens before the builtin runs, so this form is correct.
        local configure_rc=${PIPESTATUS[0]}
        # 3 is bin/heavy-job's own status for "lock not acquired within --timeout" - not a
        # cmake failure: the box stopped being quiet between the gate and this step.
        if [[ $configure_rc -eq 3 ]]; then
            __tac_info "Refused" "heavy-job lock not acquired for configure - box not quiet, nothing built" "$C_Error"
            return 1
        fi
        if [[ $configure_rc -ne 0 ]]; then
            __tac_info "Error" "CMake configuration failed (exit=$configure_rc)" "$C_Error"
            return 1
        fi
    else
        __tac_info "Configure" "Using existing CMake cache (--quick)" "$C_Dim"
    fi

    # Build
    __tac_info "Build" "Compiling llama-server (${jobs} threads) ..." "$C_Info"
    "$heavy_job" --timeout "$lock_wait" cmake --build "$build_dir" --target llama-server -j"$jobs" 2>&1 | tail -5
    # cmake's status, not tail's: `$?` here was tail's 0, so a failed build read as
    # success and the script then reported a binary it had not produced.  Captured in
    # the same command as `local` — see the configure check above for why.
    local rc=${PIPESTATUS[0]}
    # 3 is bin/heavy-job's lock-timeout status, as at the configure step above.
    if [[ $rc -eq 3 ]]; then
        __tac_info "Refused" "heavy-job lock not acquired for the build - box not quiet" "$C_Error"
        return 1
    fi
    if [[ $rc -ne 0 ]]; then
        __tac_info "Error" "Build failed (exit=$rc)" "$C_Error"
        return $rc
    fi

    # Companion tools, each with a live consumer in this profile, measured at ~9 s
    # apiece against a 40-60 minute llama-server build. They are built here because a
    # FRESH tree (the monthly Jarvis rebuild makes one) would otherwise drop them:
    #   llama-tokenize  token counting
    #   llama-cli       scripts/13-init.sh defines its alias only if this binary exists,
    #                   so a missing one silently removes `llama-cli` from the shell
    #   llama-bench     bin/gpu-busy.sh names it as a GPU workload; manual benches only
    # Deliberately non-fatal and deliberately a LIST: llama-server is the binary the
    # lanes execute, and anything not named here is not built by this function.
    local _tool _rc_tool
    for _tool in llama-tokenize llama-cli llama-bench; do
        __tac_info "Build" "Compiling ${_tool} ..." "$C_Dim"
        "$heavy_job" --timeout "$lock_wait" cmake --build "$build_dir" --target "$_tool" -j"$jobs" 2>&1 | tail -3
        _rc_tool=${PIPESTATUS[0]}
        if [[ $_rc_tool -ne 0 ]]; then
            __tac_info "Warn" "${_tool} did not build (exit=$_rc_tool) - llama-server is unaffected" "$C_Warning"
        fi
    done

    # Verify
    local bin="$build_dir/bin/llama-server"
    if [[ -x "$bin" ]]; then
        local size; size=$(stat --format=%s "$bin" 2>/dev/null)
        local human_size
        if [[ -n "$size" ]]; then
            # swallow-ok: falls back to the raw byte count when numfmt cannot scale it
            human_size=$(numfmt --to=iec "$size" 2>/dev/null || echo "${size}B")
        else
            human_size="?"
        fi
        # swallow-ok: a question mark is the printed unknown; the report shows it as one rather than as zero
        local commit; commit=$(git -C "$root" rev-parse --short HEAD 2>/dev/null || echo "?")
        __tac_info "Done" "llama-server built: commit ${commit}, ${human_size}" "$C_Success"

        # No convenience symlink any more.  This used to create
        # ~/.local/bin/llama-server-cuda, which was retired on 2026-09-15 as a third
        # CUDA name pointing at a build that serves nothing (install.sh removes it) —
        # recreating it on every build quietly undid that, and it was redundant: this
        # builds ${build_dir}, which is the tree the host profile points
        # LLAMA_CUDA_SERVER_BIN at.  What matters instead is that the two still agree,
        # so say so — or say loudly that they do not, which is the one-sided repoint
        # the launcher test also guards.
        local launcher_bin="${LLAMA_CUDA_SERVER_BIN:-$bin}"
        if [[ "$launcher_bin" == "$bin" ]]; then
            __tac_info "Launcher" "llama-cuda-server resolves this build (${bin})" "$C_Dim"
        else
            __tac_info "Warning" "[llama-cuda-server resolves ${launcher_bin}, NOT the build just made — one of the two is stale]" "$C_Warning"
        fi

        # Update LLAMA_BUILD_VERSION for model status display
        export LLAMA_BUILD_VERSION="$commit"
    else
        __tac_info "Error" "Built binary not found at ${bin}" "$C_Error"
        return 1
    fi

    # Xe/OpenCL SECOND, never instead (Wayne, 2026-11-17: "add the Xe rebuild to the plan
    # after the CUDA one").  Non-fatal on purpose: the CUDA lane is the primary reader of
    # this function, and a Xe failure must not undo a build that just succeeded.
    if ! __llm_build_opencl "$root" "$jobs" "$lock_wait" "$heavy_job" "$quick"; then
        __tac_info "Warning" "the OpenCL (Xe) tree did not build - the CUDA build above is unaffected" \
            "$C_Warning"
    fi
}

# ---------------------------------------------------------------------------
# __model_token_plan_quota — Check remaining Token Plan quota and reset time.
#
# Probes the Token Plan global endpoint with a 1-token chat request.
# Uses __os_fetch_cached (60s TTL) so repeated queries don't burn quota.
# Parses the 429 response for the reset timestamp.
#
# Output: human-readable status via __tac_info lines.
# Returns: 0 if quota available, 1 if exhausted, 2 if unreachable or not entitled
#          (a 403 AccessDenied.* is an ENTITLEMENT state, not a transient fault).
# ---------------------------------------------------------------------------
function __model_token_plan_quota() {
    local cache_file="${TAC_CACHE_DIR}/tac_token_plan_quota"
    local cache_ttl=60

    local result
    result=$(__os_fetch_cached "$cache_file" "$cache_ttl" \
        curl -s -w "\n%{http_code}" \
            "https://token-plan.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1/chat/completions" \
            -H "Authorization: Bearer ${BAILIAN_TOKEN_PLAN_API_KEY}" \
            -H "Content-Type: application/json" \
            -d '{"model":"qwen3.7-plus","messages":[{"role":"user","content":"hi"}],"max_tokens":1}' \
            --connect-timeout 10 --max-time 20 2>/dev/null) || result=""

    local http_code
    http_code=$(tail -1 <<< "$result")
    local body
    body=$(sed '$d' <<< "$result")

    local console_url="https://modelstudio.console.alibabacloud.com/ap-southeast-1"

    if [[ "$http_code" == "429" ]]; then
        # Extract reset time from the error message
        local reset_msg
        reset_msg=$(jq -r '.error.message // empty' <<< "$body" 2>/dev/null)
        if [[ -n "$reset_msg" ]]; then
            # Parse: "Your token-plan 5-hour quota has been exhausted. The quota will reset at 07-22 14:44:00 UTC."
            local reset_date
            reset_date=$(grep -oP 'reset at \K[0-9]{2}-[0-9]{2} [0-9\:]+' <<< "$reset_msg")
            if [[ -n "$reset_date" ]]; then
                local current_year
                current_year=$(date +%Y)
                local reset_epoch
                reset_epoch=$(date -d "${current_year}-${reset_date} UTC" +%s 2>/dev/null || echo "")
                local now_epoch
                now_epoch=$(date +%s)
                if [[ -n "$reset_epoch" && -n "$now_epoch" ]]; then
                    local remaining=$(( reset_epoch - now_epoch ))
                    if (( remaining > 0 )); then
                        local hours=$(( remaining / 3600 ))
                        local mins=$(( (remaining % 3600) / 60 ))
                        __tac_info "Token Plan" "Quota exhausted — resets in ${hours}h ${mins}m (${reset_date} UTC)" "$C_Warning"
                    else
                        __tac_info "Token Plan" "Quota exhausted — resetting shortly" "$C_Warning"
                    fi
                else
                    __tac_info "Token Plan" "Quota exhausted — ${reset_date} UTC" "$C_Warning"
                fi
            else
                __tac_info "Token Plan" "Quota exhausted" "$C_Error"
            fi
            __tac_info "Console" "Top up at ${console_url}" "$C_Dim"
        else
            __tac_info "Token Plan" "Quota exhausted (unknown reset)" "$C_Error"
            __tac_info "Console" "Check at ${console_url}" "$C_Dim"
        fi
        return 1

    elif [[ "$http_code" == "200" ]]; then
        __tac_info "Token Plan" "Quota available ✓" "$C_Success"
        return 0

    elif [[ "$http_code" == "401" ]]; then
        __tac_info "Token Plan" "Invalid API key — check BAILIAN_TOKEN_PLAN_API_KEY env var" "$C_Error"
        return 2

    elif [[ "$http_code" == "000" || -z "$http_code" ]]; then
        __tac_info "Token Plan" "Endpoint unreachable (network/VPN?)" "$C_Error"
        return 2

    else
        # Surface WHY.  The body carries the provider's own reason, and throwing
        # it away turned a whole entitlement state into a bare "unexpected
        # response": measured 2026-09-22, every model returned
        # `403 AccessDenied.Unpurchased` — the key authenticated (GET /models was
        # 200) but no plan was active for it, which the status code alone cannot
        # distinguish from a transient fault.
        local err_code err_msg
        err_code=$(jq -r '.error.code // empty' <<< "$body" 2>/dev/null)
        err_msg=$(jq -r '.error.message // empty' <<< "$body" 2>/dev/null)
        if [[ "$err_code" == *Unpurchased* || "$err_code" == AccessDenied* ]]
        then
            __tac_info "Token Plan" "Not entitled — no active plan for this key (${err_code})" "$C_Error"
            __tac_info "Console" "Check the plan at ${console_url}" "$C_Dim"
        elif [[ -n "$err_msg" ]]
        then
            __tac_info "Token Plan" "HTTP ${http_code} — ${err_code:-error}: ${err_msg}" "$C_Warning"
            __tac_info "Console" "Check at ${console_url}" "$C_Dim"
        else
            __tac_info "Token Plan" "HTTP ${http_code} — unexpected response (no error detail in the body)" "$C_Warning"
        fi
        return 2
    fi
}

# @llm-build

# end of file
