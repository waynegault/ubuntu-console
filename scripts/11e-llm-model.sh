# shellcheck shell=bash
# --- Module: 11e-llm-model ---
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 267
#   v267 (2027-01-01): default FERMION_PORT to 18096 across __model_fermion_*
#     helpers so interactive shells that have not re-sourced host-profile never
#     pass an empty --port to bin/fermion-lane.sh --clear-stale.
#   v266 (2027-01-01): bare `model bench` now also auto-autotunes untuned or
#     indicative Basalt/Fermion rows (and evals any missing eval artefacts when
#     eval is on), and explicit `model bench <fermion-row>` dispatches
#     __model_fermion_autotune (mirroring Basalt).
#   v265 (2027-01-01): wire Fermion (.weights) autotune and eval:
#     __model_fermion_autotune sweeps KV modes via bin/fermion-lane.sh --autotune
#     and writes winning kv/tps/verdict to models.conf; __model_fermion_eval
#     runs held-out outcomes + legal/agentic contract probes against FERMION_PORT
#     so model list shows real TOK/S, VERDICT, EVAL, CONTRACT, and TUNED=yes.
#   v264 (2027-01-01): skip __model_stop_basalt_if_active / __model_stop_fermion_if_active
#     when __BENCH_MODE is set.  Measured 2027-01-01 15:26: GGUF bench row 1 left
#     ACTIVE_LLM_FILE naming *.basalt, so __model_stop tore down Basalt, printed
#     'production lane NOT serving' mid-bench, and returned 0 before __llm_server_stop.
#   v263 (2027-01-01): `model bench --status` names the live run's owner PID, start, mode
#     (speed-only / speed+eval / eval-only) and selectors, and exits 3 while a run is live.
#     The bench now records those beside the lock (`<lock>.run`) and the "already active"
#     refusal prints them too, so a holder is identified before anyone reaches for a
#     signal — on 2026-12-31 the lock held a bare PID, a live speed-only run and a stale
#     marker were indistinguishable, and the run was killed.  --check and --status share
#     __bench_lock_is_live so they cannot disagree about the same lock.
#   v262 (2027-01-01): `model bench --compare` joins two bench TSVs and names the moves.
#     Read-only (no lock, no card): joins on NAME AND SIZE because two quant builds share a
#     name, orders its arguments by mtime so a delta cannot invert, and prints GONE for a
#     row the newer run dropped.  Rows beyond the band (--band, default 25) are flagged and
#     the summary names the regression.  Falsifiers in tests/unit/121-bench-compare.bats.
#   v261 (2026-12-30): `model autotune N` on a Fermion .weights row is an
#     explicit REFUSING (rc 2 aggregated, first failure still wins in mixed
#     lists) instead of a bracketed note with rc 0 that read as success
#     though nothing was measured; the refusal names the next steps
#     (fermion-lane --smoke, or model use N) and that the row stays untuned.
#   v260 (2026-12-30): Basalt CONTRACT axis wired: __model_basalt_eval_contract
#     mirrors the GGUF __bench_eval_contract probes/checker/latest gating
#     against the serving pack lane, outcomes and contract skip independently
#     (LLM_BENCH_SKIP_OUTCOMES=1 is the contract-only run), the capability
#     report records axes.contract + contract_artefact/summary, and a pack
#     already serving under systemd (active pointer + /health loaded, no lane
#     pid file) is reused by eval instead of displaced and killed under its
#     Restart=always unit.  Prepared only; no probe run in this change.
#   v259 (2026-12-29): Fermion draft .weights (Neutrino-2-Draft) are
#     speculative companions, not standalone rows: scan skips *-draft-*.weights
#     and nonregistry notices stay silent for them, so rescan registers only
#     the 4.5G server pack (15 rows), not the 0.1G draft as a duplicate.
#   v258 (2026-12-29): wire Fermion (.weights, backend=fermion) as a managed
#     engine alongside Basalt and ComfyUI: model scan registers Neutrino/Fermion
#     .weights on FERMION_ENABLE=1 hosts, model use/stop/status/info/default
#     dispatch through bin/fermion-lane.sh (FERMION_PORT 18096), nonregistry
#     notices skip registered .weights, and model autotune/bench/recommend
#     route Fermion rows cleanly without touching llama.cpp.
#   v257 (2026-12-29): list --json normalises image rows at top level
#     (autotuned/meas_state from the sweep artefact, was no/- contradicting
#     plain list); doctor counts active != default as an issue instead of
#     displaying the divergence under "0 issue(s)".
#   v256 (2026-12-29): update Neutrino-2 non-registry notice from stale
#     "no aarch64 runtime" to "no Fermion lane wired" (fermion-research 0.3.46
#     now ships linux_aarch64 wheels on PyPI).
#   v255 (2026-12-29): `model use` validates the row/args (and, on the llama
#     path, ctx/download/backend/fit and the sweep-ownership refusal) BEFORE
#     stopping the idle-release monitor, so a refused use leaves the serving
#     lane's monitor running; a ComfyUI row never stops it at all (resident
#     lanes are undisplaced).  The stop now sits at displacement: inside
#     __model_use_claim_cuda_card after its refusals, and in
#     __model_use_basalt after its preflight.
#     Also: model list --json emitted a literal backslash-newline after
#     the arch field (inside the single-quoted printf format), so the
#     output was not parseable JSON; the format is now one line, and empty numeric
#     cells print null instead of an invalid bare comma.
#   v254 (2026-12-28): document 23 non-0/1 exit/return codes (§18.3 9.7).
#   v253 (2026-12-28): the EVAL and CONTRACT cells name the code that dominates them.
#     Measured the same day: `model list` showed "0% 0/13 (13 inv)" for three rows whose
#     thirteen invalids were three different defects — Qwen4-9B answered in prose with no
#     ANSWER marker (10 no-answer-marker + 3 raw-syntax), Zubr Mini was cut off at the
#     1024-token budget (10 outcome-truncated), Qwen2.5-1.5B-MoE echoed and looped (4 echo
#     + 4 repetition + 2 wrong). CONTRACT showed "0/6" for five rows whose six probes were
#     all `empty` because `content` was "" with the text in `reasoning_content`; the cell
#     now reads "0/6 (6 trunc)" once the checker codes that, and the legend explains both.
#   v252
#   v252 (2026-12-28): document __model_scan() and model() directly above definitions (§18.3 9.5).
#   v251 (2026-12-27): fix swallow-ok marker quality (18 see, 2 orphan, 21 short)
#     so every marker carries a self-contained >=25-char reason directly on or above its site.
#   v250 (2026-12-27): image lane finalised. The ComfyUI sweep's
#     certified result (latest.json) now shows in list/info/report
#     (TUNED=yes, TOK/S=<s>/img, VERDICT=image <config>) instead of
#     TUNED=-/EVAL=- forever; `model use N` on a comfyui row checks/
#     starts ComfyUI and prints its URL (never a llama launch, never
#     displacing Basalt/harrier, active/default unchanged) and
#     `model default N` refuses an image row. Scan/list also name
#     non-registry model files instead of hiding them: embedding
#     GGUFs (harrier) and unsupported proprietary .weights
#     (Neutrino-2, no aarch64 runtime) get a named notice, still
#     no registry row (Wayne 2026-11-05: no embedding rows), so row
#     counts and every row consumer are unchanged.
#   v249 (2026-12-26): image creators are not llama rows. Qwen-Image
#     scanned in as row 4 (arch qwen_image), llama autotune failed it
#     with 'tensor name too long' and recorded strike 1 for being a
#     diffusion model. Scan now tags backend=comfyui, list shows
#     ENGINE=comfyui / VERDICT=image / TUNED=-, and `model autotune N`
#     routes the row to bin/image-autotune.py (ComfyUI sweep) instead
#     of the llama clean-room; bench/eval skip it by name.
#   v248 (2026-12-26): model delete/archive move the file rm/mv
#     and the renumber under ONE registry-lock hold, rechecking
#     that the row number still names the confirmed file before
#     touching it.  The row was resolved, confirmed at leisure,
#     the file deleted/moved, and only then renumbered by number:
#     a scan/renumber in between deleted one model's file and
#     removed another model's row (audit batch C).
#   v247 (2026-12-26): ledger charging warns when the charge helper is
#     missing, and the duplicate-delete renumber checks its rc (audit
#     batch B).  The bench/eval launch charge was guarded by
#     `declare -F _tac_cuda_cycle_bump`, so a tree where the bin
#     library never loaded spent CUDA cycles the ledger never saw,
#     silently — the exact undercount the charge exists to prevent.
#     __model_use_charge_ledger now names the missing helper; an
#     interactive or CPU-only launch still charges nothing and says
#     nothing.  The duplicate-delete path also read
#     remaining=$(__renumber_registry) unchecked, unlike delete/archive.
#   v246 (2026-12-26): __model_delete/__model_archive check
#     __renumber_registry's rc before claiming success.  Both read
#     `remaining=$(__renumber_registry ...)` and printed "Removed/
#     Archived and renumbered" unconditionally, so a lock refusal or
#     a failed rewrite left the row in place behind a success line
#     and rc 0, with the file already deleted/moved.  A renumber
#     failure now names itself, states the file side already
#     happened, and returns 1 (audit batch A).
#   v245 (2026-12-26): `model list` EVAL/CONTRACT/NOTES layout. The one
#     cryptic EVAL cell ("69% 9/13 1inv 1abs · c5/6", right-aligned so the
#     % wandered row to row) splits into EVAL (" 69%  9/13 (1 inv, 1 abs)" —
#     % and correct/total padded so they scan down the column) and its own
#     CONTRACT column (passed/total); the legend explains both in plain
#     words with a worked example instead of "multi-axis eval cell". A NOTES
#     column beside MODEL names traits the row itself states (vision,
#     coding, image creator, abliterated, MoE, instruct...) derived only
#     from name/file/architecture — '-' when nothing is stated, never an
#     invented capability. Display only; no serving/autotune change.
#   v244 (2026-12-23): the verdict display knows thermal-limited
#     (autotune v281) instead of reading it as unrated/untuned.
#   v243 (2026-12-23): mem guard (RTX Spark shortlist item 1, the
#     gb10-guard principle adapted in bin/_tac-mem-guard.sh).
#     __model_use_fit_preflight prints MemFree-aware telemetry and
#     refuses/warns on the MemFree dimension MemAvailable hides
#     (live 2026-12-23: MemFree 9,206 MiB vs MemAvailable 70,233
#     MiB, ~63 GiB of it page cache a CUDA allocation cannot assume
#     reclaimable).  __model_use holds the cross-process allocation
#     flock from fit preflight until the lane is healthy or the
#     launch failed, closing the check-then-load race where two
#     loaders pass the same preflight and co-load into the unified
#     pool.  TAC_MEM_GUARD=off opts out by name.  Falsifiers in
#     tests/unit/118-mem-guard.bats; method in docs/rtx-spark-memory.md.
#   v242 (2026-12-23): P1 locking + UX guards (merged). P1 locking.  __model_scan (real scans only; a
#     --dry-run writes nothing and stays unlocked) runs under the shared
#     registry flock from 11a across snapshot, walk, mv, remap, sync and
#     the archive renumber, so a concurrent writer cannot be overwritten
#     by the scan or overwrite it; its temp files are per-writer mktemp,
#     not the shared "<registry>.tmp" / ".renum.$$".  A bench/eval launch
#     (__BENCH_MODE, gpu_layers > 0) now charges the CUDA cycle ledger in
#     __model_use_launch_server via _tac_cuda_cycle_bump — bench spawns
#     leaked dxgkrnl VA exactly as autotune spawns do but were never
#     charged.  Autotune's own spawns do not pass through here, so no
#     launch is charged twice; an already-active row launches nothing and
#     charges nothing.
#     P1 fixes 6-7 + UX guards. Bench/eval env exports are
#     saved and restored (unset state included) so a one-shot --eval-only no
#     longer leaks into later benches; dispatcher no-arg arms reject extras
#     at rc 2 and `model stop --help` prints usage instead of stopping the
#     server; unknown subcommands are named with a did-you-mean at rc 2;
#     `model list` rejects unknown flags; register-trained/delete/archive
#     reject unknown --flags instead of treating them as the target, and a
#     missing register-trained flag value errors instead of hanging on
#     shift 2; `model autotune --help` no longer clears the shell's traps.
#     Falsifiers in tests/unit/115-p1-ux-guards.bats.
#   v238 (2026-12-22): mmproj discovery follows the store layout.  The
#     convention is <model>/<QUANT>/ and a mixed-quant download is refused,
#     so a VL pair lands in two quant directories (Nemotron 3.5 Super VL:
#     weights in Q4_0/, mmproj-...-Q8_0.gguf in Q8_0/); the same-directory
#     search launched that row with no projector, only the vision warning.
#     __model_mmproj_candidates also tries the model directory and its
#     sibling quant directories, ascending only from a quant-named
#     directory so a flat row never borrows another model's projector.
#     Falsifiers in tests/unit/90-model-mmproj.bats (real captured
#     nemotron_h_moe/clip metadata, projection_dim = embedding = 4096).
#   v237 (2026-12-22): model use Basalt output tidied. The lane launch
#     leaked raw job-control lines into Wayne's shell ('[1] <pid>' and
#     '[1]+ Done setsid ...' with the full command); launching from a
#     subshell keeps the job out of the interactive shell's table. The
#     load wait now prints a clean heartbeat (elapsed, health percent
#     when the engine reports one) instead of silence, then the final
#     active line. Falsifier in tests/unit/111-basalt-model.bats.
#   v236 (2026-12-22): restore report witnesses /health, not just a
#     listening port: acceptance run 1 printed 'production lane serving'
#     while 18091 answered 503 Loading model for over two minutes. A
#     listening-but-loading lane now reports STARTING.
#   v235 (2026-12-22): model list marker shows both facts when the loaded
#     row is also the default ('>*'); loaded used to shadow default, so
#     row 6 lost its '*' exactly when it was serving. Legend names it.
#   v234 (2026-12-22): `model stop` claimed "production lane restored by the lane
#     trap" while the unit was inactive and 18091 was empty.  `systemctl start`
#     returns 0 for a unit the arbiter SKIPS by exec-condition (12:50:00 GMT:
#     "REFUSED start ... suspend is HELD" -> "Skipped due to 'exec-condition'"),
#     so the call's status was never a witness.  __model_basalt_report_restore
#     watches the PORT (bounded, BASALT_RESTORE_WAIT_S default 15 s) and reports
#     serving / STARTING / NOT serving, naming the suspend hold that refused the
#     start and the retry timer.  Falsifier in tests/unit/111-basalt-model.bats.
#   v233 (2026-12-22): shorten five refusal lines under the 120-char ratchet.
#   v232 (2026-12-22): `model use 6` reported "stopping the Basalt lane (pid N)"
#     while a DIFFERENT pid still answered on 18095, and only basalt-lane's own
#     clear removed it — in a log the operator never reads.  __model_basalt_stop_lane
#     now reads the PORT back once the recorded lane is gone, names the server
#     still holding it, clears it by the lane's own rule (SIGTERM, 15 s,
#     SIGKILL) and REFUSES by pid when the holder is not a Basalt server,
#     instead of launching over it.  __model_basalt_already_active names a
#     degraded lane (recorded active, /health not loaded) instead of leaving a
#     bare stop/start pair.  Falsifiers in tests/unit/111-basalt-model.bats.
#   v231 (2026-12-20): merged parallel branches; both entries below.
#   v230 (2026-12-20): chunk-stop Basalt deferral (below) merged with v229.
#   v229 (2026-12-20): Basalt capability eval is real (outcomes against the
#     lane's OpenAI surface + a structured capability report, Spark-only
#     fail-soft) instead of a loud refusal; eval/bench/autotune dispatch
#     aggregates exit codes without overwriting an earlier failure; health
#     gains a model-identity witness (__llm_serving_identity) in
#     wait-healthy, already-active and status.
#   v229b (2026-12-20): a GGUF chunk/budget stop (exit 4) defers the Basalt
#   v230 (2026-12-20): spec_draft_sampling (col 53) carried across scan,
#     passed to __spec_launch_flags at serve, and bound in list/info reads
#     so it cannot pollute pack_sha256 (the previous last field).
#   v229 (2026-12-20): a GGUF chunk/budget stop (exit 4) defers the Basalt
#     arm like the adapter stop (3): the wrapper has armed a WSL restart
#     for the deferred GGUF rows, and starting a Basalt sweep into that
#     restart would have it killed mid-measure.  The message names the
#     resume plan instead of a generic INCOMPLETE.
#   v228 (2026-12-20): __model_is_embedding asks the structural GGUF reader
#     (gguf_metadata_add.py --has-metadata-key-suffix pooling_type) instead of
#     substring-scanning a fixed 256 KiB window — the same bug class as the
#     Glimmer context_length header: a pooling key written after tokenizer
#     arrays read as a chat model, and the string inside a value (chat
#     template, name) read as an embedding export.  The window remains only
#     as the fallback when no Python/reader is resolved or the header is
#     refused, mirroring __gguf_metadata's awk fallback in 11d.
#   v227 (2026-12-20): __model_stop ends the idle-release monitor BEFORE the
#     Basalt early return (suite 89): the Basalt arm returned first, leaving
#     a monitor polling a dead port to act on it later.  The stop helper is
#     idempotent and cmdline-guarded, so running it on the Basalt path too
#     (where no monitor was started) is a no-op.
#   v226 (2026-12-20): validate-before-displace no-ctx refusal speaks the
#     AUTOTUNE-002 vocabulary ("No context for model ... (AUTOTUNE-002)"),
#     one refusal wording wherever it fires (suite 41).
#   v225 (2026-12-20): scan ctx repair keys on the ROW, not the old gguf_ctx:
#     an untuned row stuck at the 4096 floor whose header now declares more
#     (Glimmer: gguf_ctx was 0/unknown, not 4096, so the 4096/4096 repair
#     never fired) recalculates ctx; a tuned row is never touched.
#   v224 (2026-12-20): dispatch partitions GGUF/Basalt rows for autotune
#     and bench (mixed lists dropped rows; autotune all never reached the
#     Basalt row), eval refuses Basalt instead of autotuning it, model use
#     validates its flags and consumes TAC_CTX_SIZE exactly once, scan
#     repairs a ctx capped at a bogus 4096 gguf_ctx, list shows unknown ctx
#     as -, mmproj glob matches *mmproj*.gguf, Glimmer reads as vision, and
#     LLAMA_IMAGE_MAX_TOKENS reaches the serve argv.
#   v223 (2026-12-19): already-active ctx check runs BEFORE the lock
#     preflight, and the preflight exempts our own lane's serve lock —
#     `model use 5 --ctx-size 65536` while serving 32768 refused BUSY
#     on its own lane and never reached the restart (Wayne, main c03dda47).
#   v222 (2026-12-19): Basalt already-active early return compares the
#     serving ctx (health max_context) with the requested ctx — a
#     --ctx-size change restarts the lane instead of being silently
#     ignored (Wayne, larger-ctx experiment); unknown serving ctx warns.
#   v220 (2026-12-19): own-shell serve marker no longer wedges the next
#     model use/stop from that shell (GGUF claim stamps the interactive
#     shell pid; claim refused its own hold, stop would not release it —
#     Wayne had to rm the marker by hand). Active pointer re-asserted
#     before the ONLINE witness kills a healthy server: Basalt->GGUF
#     restore loaded in ~179s then failed the witness and was stopped.
#   v219 (2026-12-19): Basalt preflight recognises a class-less legacy
#     pytest holder as batch — a queued CI run from a pre-class commit
#     writes no class= field, and reading that as measure starved
#     `model use 5` behind CI again (Wayne, main 385a77d5).
#   v218 (2026-12-19): OpenCL library resolved via ldconfig, arch-neutral,
#     refusing by name if absent (was an x86_64 literal in shared code);
#     renumbered over the lock-class v216/v217 on merge with main.
#   v217 (2026-12-19): heavy-job exit codes split (3 busy / 4 measure-in-
#     serve refusal) named at the build steps; the rebuild quiet gate asks
#     explicit --class measure --status (both locks), plain --status being
#     main-only for legacy parsers.  The ~1506 HEAVY_JOB_HELD check is a
#     diagnostic note, not a measurement entry — left as is, by design.
#   v216 (2026-12-19): Basalt serve preflight is class-aware — a batch
#     holder (CI pytest) no longer refuses model use; only a measure
#     holder on the main lock or another serve on the serve lock does.
#   v214 (2026-12-18): Basalt /health probe matches the real json.dumps
#     shape ('"loaded": true', space after colon) and rejects loading.
#     PR #16 validation 4: server loaded in 11.7 s, probe waited 240 s.
#   v209 (2026-12-18): model use on a Basalt row passes --serve and stdin
#     /dev/null; GGUF card claim stamps purpose=serve in the suspend marker.
#   v208 (2026-12-18): Basalt use preflights the heavy-job lock and records
#     the real session-leader pid.  PR #16 hardware validation 2: the lane
#     waited behind an unrelated heavy-job holder until the 240 s load
#     timeout, and setsid had forked, so the recorded pid was its dead
#     parent — timeout cleanup signalled nothing and orphaned the waiting
#     wrapper.  Now a BUSY lock refuses up front naming the holder (the
#     production lane is stood down by the measurement window only AFTER
#     the lock is held, never before it), the leader writes its own pid,
#     and stop/timeout signal the whole process group.
#   v207 (2026-12-18): scan reports its .basalt outcome visibly — registered
#     count, or each skip reason (host profile, in-flight, flat duplicate,
#     unreadable size) — never silence.  PR #16 hardware validation: Wayne
#     checked out the branch in a shell whose `model` function was sourced
#     before the checkout, so the old scan ran and the pack stayed invisible
#     with no line explaining anything; docs now state the reload step
#     (`reload` / exec bash) after checkout/pull, and a reloaded scan names
#     what it did with every pack it found.
#   v206 (2026-12-18): .basalt packs are first-class registry rows (Wayne:
#     "model scan should see .basalt packs and be able to set it as an active
#     model").  Scan discovers *.basalt under the store on the Spark/aarch64
#     host profile only, tagged backend=basalt (col 15, the engine column)
#     with pack_sha256 (52) recorded without hashing 33 GiB per scan;
#     `model list` shows an ENGINE column; `model use N` on a Basalt row
#     validates host/pack/binary (and the recorded hash only under
#     BASALT_VERIFY_SHA256=1) BEFORE touching the active pointer, then serves
#     through bin/basalt-lane.sh in the background and flags the row active
#     only once /health reports loaded.  `model stop`, and `model use` on a
#     GGUF row, stop the lane first (its trap restores the production lane).
#     Bench/autotune/recommend never select a Basalt row: llama.cpp,
#     llama-bench and the depth probe cannot read the container.
#   v205 (2026-12-13): delegate __model_mmproj_compatible GGUF header metadata validation to
#     typed Pydantic helper tools/gguf_projector.py cleanly instead of inline heredoc Python.
#   v204 (2026-12-13): classify all 44 remaining swallow sites and flatten multiline
#     continuations into clean helpers/arrays with zero continuation comments.
#   v203 (2026-12-13): __model_launch_reasoning_flags appends --reasoning-budget 96 for qwen4*
#     hybrid-thinking rows (overridable via LLAMA_REASONING_BUDGET=<int|off>) so serve and bench
#     paths preserve output formatting without starving 256-token probes into CODE_EMPTY.
#   v202 (2026-12-12): __llm_build asks for NCCL only when the box has more than one CUDA device,
#     because the recipe passed -DGGML_CUDA_NCCL=ON unconditionally and every single-card
#     configure printed "Warning: NCCL not found" - a request nothing could satisfy.
#     LLAMA_CUDA_NCCL=ON|OFF overrides the count.
#     llm-build also learns LLAMA_SRC, the checkout to pull and compile, separate from LLAMA_ROOT
#     (the tree's parent): this box clones under github-wsl and builds under ~/llama.cpp.  It
#     defaults to LLAMA_ROOT live, so a box with one root is untouched; a tree inside a DIFFERENT
#     source checkout is refused.  This retires the separate tools/build-box.sh recipe.
#   v201 (2026-12-11): __model_is_embedding no longer reads `dd | grep -qa` under
#     `set -o pipefail` (tac-exec sets it): grep's early exit SIGPIPEs dd and the pipeline
#     reported dd's 141, so an embedding export was never recognised and the scan
#     registered harrier-oss-v1-0.6b as a chat row.  Read the window first instead.
#   v200 (2026-12-11): `model download` lands at the store's `<model>/<QUANT>/` convention
#     through tools/hf_local.py (shared with the `hf` wrapper and llm-pull); a name that
#     cannot be named is a FAIL row with the reason, never a flat or cache download.
#     HF_HOME/HF_HUB_CACHE default to the model store, not ~/hf_cache, so a bare
#     huggingface_hub call still lands inside it.
#   v199 (2026-12-11): `model bench --check` names the lock holder again.  The owner read
#     was `$(< "$lock" 2>/dev/null) || owner=""`: bash's `$(<file)` fast path needs the
#     substitution to be exactly `< file`, so the redirect made it a null command that
#     substituted EMPTY and exited 0 — the fallback never ran and a lock body naming pid
#     304907 printed "lock held by PID unknown".  It now reads the first line with
#     `IFS= read -r`, keeping the value even without a trailing newline.
#   v198 (2026-12-11): `model scan` collapses its routine skips (under the 300 MB floor,
#     multimodal projector, speculative draft head, embedding) into ONE counted summary
#     line instead of a line per file — a HuggingFace snapshot tree held dozens of them and
#     buried the found models.  In-flight and incomplete-split warnings still print per file.
#   v197 (2026-12-11): ONE header per file.  The module's history was being kept as
#     extra `# Module Version:` lines, and the loader SUMS every match, so the profile
#     version drifted from the canonical total; tests/unit/11-module-versions.bats
#     refuses it.  Each duplicate header is now its `#   vNN (date):` entry, unchanged.
#   v196 (2026-12-10): extract benchmark engine, eval harness, timeout wrapper,
#     and bench history/diff/trend into scripts/11g-llm-bench.sh (with lazy source
#     fallback when 11e is sourced standalone).
#   v195 (2026-12-10): harden `__model_bench` and dispatch: validate selectors and run
#     `_tac_ci_gate` before stopping watchdog or acquiring suspend; restore watchdog inside
#     `__bench_cleanup`; propagate clean-room/CI rc (`5`/`7`) and `autotune all` rc (`3`/`4`/`5`/`7`);
#     keep `b_notes` aligned on `FAIL_HARNESS`/`FAIL_AUTOTUNE`; stop auto-restarting WSL mid-bench on
#     rc 3 (halt with clean-room restore + return 3); count held runners in summary; probe `.mutex`
#     with `flock -n` in `model bench --check`.
#   v194 (2026-12-10): `model bench` asks the CI gate before the clean-room: refuse by
#     default, or CANCEL/WAIT on the operator's word.  Never measure beside a CI job.
#   v193 (2026-12-10): the failure reason says WHICH stage the refusal came from.  An
#     autotuner refusal AFTER the quick scan had measured (10,240/15,360/20,480 probed,
#     28.75 tps) was reported as "refused BEFORE any launch" and its measurements were
#     presented as if none had been taken; scripts/autotune-model.sh now stages that
#     refusal as `guarded` and this arm names it "halted mid-row, after probes that
#     measured".
#   v192 (2026-12-10): the bench QUEUE stops after LLM_BENCH_MAX_CONSECUTIVE_FAILURES
#     (default 2) consecutive autotune failures and returns non-zero, instead of filing the
#     same failure for every remaining row.  Measured 2026-12-10 12:33-12:47: rows 2-18 of
#     an 18-row bench each failed with the identical VRAM-baseline refusal for 15 minutes;
#     a refusal is rc 1, so the existing rc-3 halt never fired.  The row was never
#     measured, so the cause is the box, not the model — Wayne's 2026-09-10 rule.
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
#   __model_stop, __model_doctor, __model_recommend,
#   __model_download, __model_register_trained, __model_split_shards_missing,
#   __model_mmproj_candidates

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

# Mem guard helpers (fit verdict, allocation flock, telemetry) — same
# sourcing discipline as above: functions only, no shell options set.
# shellcheck source=../bin/_tac-mem-guard.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/_tac-mem-guard.sh"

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
# export declares and a chat export does not.
#
# The pooling signal is read STRUCTURALLY (gguf_metadata_add.py
# --has-metadata-key-suffix pooling_type): the KV walk seeks past each value by type and
# length, so the key is found wherever the converter wrote it.  The previous classifier
# substring-scanned a fixed 256 KiB window — the same bug class as the Glimmer
# context_length header (KV 33/39, beyond 4 MiB): a pooling key after the tokenizer arrays
# read as a chat model and registered, while the string "pooling_type" occurring inside a
# value (chat template, model name) inside the window read as an embedding export and was
# skipped.  A definitive structural answer (key present rc 0 / absent rc 3) settles it; the
# window scan below remains only as the fallback when no Python/reader is resolved or the
# header is refused, mirroring __gguf_metadata's awk fallback in 11d.
function __model_is_embedding() {
    local fpath="$1" arch="${2:-}"
    case "${arch,,}" in
        # Deliberately no `*)` arm: every other arch falls through to the metadata read below,
        # which is the point of the second signal, so a default here would return early on
        # every chat model.
        *embed*|*bert*) return 0 ;;
    esac
    local _reader
    _reader="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/gguf_metadata_add.py"
    if [[ -f "$_reader" && -n "${TAC_PYTHON:-}" ]]
    then
        local _rc=0
        # swallow-ok: a refused header (rc 2) falls through to the window scan below
        "$TAC_PYTHON" "$_reader" --src "$fpath" --has-metadata-key-suffix pooling_type >/dev/null 2>/dev/null || _rc=$?
        [[ $_rc -eq 0 ]] && return 0
        [[ $_rc -eq 3 ]] && return 1
    fi
    # Fallback window scan (no Python/reader, or a refused header).  `dd | grep -qa` breaks
    # under `set -o pipefail` (tac-exec sets it): grep exits at the first match, dd takes
    # SIGPIPE and the pipeline's status is dd's 141 — so every embedding export read as
    # "not an embedding" and the scan registered harrier-oss-v1-0.6b as a chat row (measured
    # 2026-12-11: `tac-exec model scan` found 4 models, the same scan from a plain shell
    # found 3).  Read the whole window first: no early close, no SIGPIPE.
    local _window=""
    # tr -d strips the header's NUL bytes before command substitution sees
    # them: raw binary in $() printed "ignored null byte in input" once per
    # GGUF per scan (measured 2026-12-18).  The pooling_type key is ASCII,
    # so deleting NULs cannot hide or fabricate it.
    # swallow-ok: an unreadable file yields an empty window, i.e. not an embedding export
    _window="$(dd if="$fpath" bs=262144 count=1 2>/dev/null \
        | tr -d '\000')" || return 1
    [[ "$_window" == *pooling_type* ]]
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

# __model_is_fermion_draft_weights <path> — true for a Fermion speculative
# draft pack (neutrino-2-draft-server.weights, config model_type
# neutrino2-draft, target_model Neutrino-2). It rides beside the server
# pack and must never register as a second standalone Fermion row.
function __model_is_fermion_draft_weights() {
    local _base="${1##*/}"
    local _lc="${_base,,}"
    [[ "$_lc" == *-draft-*.weights || "$_lc" == draft-*.weights \
        || "$_lc" == *-draft.weights ]]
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


# ---------------------------------------------------------------------------
# Basalt packs (.basalt) — a second engine in the same registry.
# The row's ENGINE is the existing backend column (15): llama_server/python
# for GGUF rows, `basalt` for a pack.  No parallel engine column to drift.
# A pack is served ONLY by bin/basalt-lane.sh (measurement window, process-
# group stop, --ple-io ram); nothing here builds a llama.cpp argv for it.
# ---------------------------------------------------------------------------

# __model_is_basalt_row <backend> <file> — true when a registry row is a pack.
function __model_is_basalt_row() {
    [[ "${1:-}" == "basalt" || "${2,,}" == *.basalt ]]
}

# __model_is_fermion_row <backend> <file> — true when a registry row is a
# Fermion .weights pack.
function __model_is_fermion_row() {
    [[ "${1:-}" == "fermion" || "${2,,}" == *.weights ]]
}

# __model_fermion_row_is <num> — true when registry row N is a Fermion pack.
function __model_fermion_row_is() {
    [[ -n "${LLM_REGISTRY:-}" && -f "$LLM_REGISTRY" ]] || return 1
    awk -F'|' -v n="$1" \
        '$1 == n && ($15 == "fermion" || tolower($3) ~ /\.weights$/) {f=1} END {exit !f}' \
        "$LLM_REGISTRY"
}

# __model_is_image_creator <name> <file> <arch> — true for a diffusion
# image GGUF (Qwen-Image, Flux, SDXL...). It is not a llama.cpp model:
# llama-server cannot read its tensors (measured 2026-12-26, row 4:
# "tensor name 2 is too long: 71 >= 64", strike 1 recorded). Arch is
# the strong signal; name/file hints mirror the NOTES column.
function __model_is_image_creator() {
    local _hay="${1,,} ${2,,}" _arch="${3,,}"
    case "$_arch" in
        qwen_image|qwen-image|flux|sdxl|stable-diffusion|sd3|z_image)
            return 0 ;;
        *) ;;
    esac
    case "$_hay" in
        *qwen-image*|*stable-diffusion*|*sdxl*|*flux*|*text-to-image*|\
        *image-gen*|*z-image*|*hunyuan-image*) return 0 ;;
        *) return 1 ;;
    esac
}

# __model_image_row_is <num> — true when registry row N is an image creator.
function __model_image_row_is() {
    local _row _n _name _file _rest _arch
    [[ -n "${LLM_REGISTRY:-}" && -f "$LLM_REGISTRY" ]] || return 1
    _row=$(awk -F'|' -v n="$1" '$1 == n {print; exit}' "$LLM_REGISTRY")
    [[ -n "$_row" ]] || return 1
    _name=$(cut -d'|' -f2 <<< "$_row")
    _file=$(cut -d'|' -f3 <<< "$_row")
    _arch=$(cut -d'|' -f6 <<< "$_row")
    local _backend
    _backend=$(cut -d'|' -f15 <<< "$_row")
    [[ "$_backend" == "comfyui" ]] && return 0
    __model_is_image_creator "$_name" "$_file" "$_arch"
}


# __model_engine_disp <backend> <name> <file> <arch> — the ENGINE word
# every surface prints: basalt pack, fermion pack, comfyui image creator, else llama.
function __model_engine_disp() {
    if __model_is_basalt_row "${1:-}" "${3:-}"
    then
        printf '%s\n' "basalt"
    elif __model_is_fermion_row "${1:-}" "${3:-}"
    then
        printf '%s\n' "fermion"
    elif [[ "${1:-}" == "comfyui" ]] || __model_is_image_creator "${2:-}" "${3:-}" "${4:-}"
    then
        printf '%s\n' "comfyui"
    else
        printf '%s\n' "llama"
    fi
}

# __model_image_autotune_latest — where bin/image-autotune.py records
# its last sweep (state dir, beside the eval artefacts). The
# 2026-12-26 sweep landed in ~/.llm because the lane ignored
# LLM_STATE_DIR (live state is ~/models/.llm), so that legacy path
# is read as a fallback until a sweep writes the canonical one.
function __model_image_autotune_latest() {
    if [[ -n "${IMAGE_AUTOTUNE_LATEST:-}" ]]
    then
        printf '%s\n' "$IMAGE_AUTOTUNE_LATEST"
        return 0
    fi
    local _canonical="${LLM_STATE_DIR:-$HOME/.llm}/image-autotune/latest.json"
    if [[ -f "$_canonical" || ! -f "$HOME/.llm/image-autotune/latest.json" ]]
    then
        printf '%s\n' "$_canonical"
    else
        printf '%s\n' "$HOME/.llm/image-autotune/latest.json"
    fi
}

# __model_image_autotune_summary <name> <file> — TSV
# "certified<TAB>s/image<TAB>verdict<TAB>stamp" from the image lane's
# latest report when it names THIS row (by name or unet basename);
# empty when no sweep has run or the report is another model's.
# The registry row itself stays autotuned=no/tps=0: those columns are
# llama tok/s facts and an s/image figure written into them would be
# read as tok/s by every consumer. The sweep artefact is the record.
function __model_image_autotune_summary() {
    local _latest
    _latest="$(__model_image_autotune_latest)"
    [[ -f "$_latest" ]] || return 0
    command -v jq >/dev/null 2>&1 || return 0
    jq -r --arg name "$1" --arg unet "${2##*/}" '
        select(.name == $name or .unet == $unet)
        | (.certified // "") as $cert
        | ([.rows[]? | select(.label == $cert) | .seconds | numbers]) as $secs
        | [ $cert,
            (if (.certified_s_per_image | type) == "number"
             then (.certified_s_per_image | tostring)
             elif ($secs | length) > 0
             then ((($secs | add) / ($secs | length) * 10 | round) / 10 | tostring)
             else "" end),
            (.verdict // ""), (.stamp // "") ] | @tsv' \
        "$_latest" 2>/dev/null || true # swallow-ok: unreadable image report reads as no sweep yet
}

# __model_comfyui_url / __model_comfyui_healthy — the image lane's
# endpoint (COMFYUI_URL overrides, as in bin/image-autotune.py).
function __model_comfyui_url() {
    printf '%s\n' "${COMFYUI_URL:-http://127.0.0.1:8188}"
}

# __model_comfyui_healthy — true when ComfyUI answers either
# system_stats spelling (the UI's and the /api one image-autotune uses).
function __model_comfyui_healthy() {
    local _url
    _url="$(__model_comfyui_url)"
    curl -fsS -m "${COMFYUI_HEALTH_TIMEOUT_S:-3}" \
        "$_url/system_stats" >/dev/null 2>&1 && return 0
    curl -fsS -m "${COMFYUI_HEALTH_TIMEOUT_S:-3}" \
        "$_url/api/system_stats" >/dev/null 2>&1
}

# __model_use_comfyui — `model use N` on an image-creator row. There
# is no llama lane to start and no active/default pointer to move:
# check ComfyUI, start it when it is the local install and not
# answering (COMFYUI_AUTOSTART=0 opts out), print the URL. Resident
# lanes (Basalt, harrier embedding) are never displaced.
# Uses dynamic scope from __model_use: num, name, file.
function __model_use_comfyui() {
    local _url _summary _cert="" _secs="" _verdict="" _stamp="" _tuned_note=""
    _url="$(__model_comfyui_url)"
    _summary="$(__model_image_autotune_summary "$name" "$file")"
    if [[ -n "$_summary" ]]
    then
        IFS=$'\t' read -r _cert _secs _verdict _stamp <<< "$_summary"
        if [[ -n "$_cert" ]]
        then
            _tuned_note=", certified ${_cert}"
            [[ -n "$_secs" ]] && _tuned_note+=" at ${_secs}s/image"
        fi
    fi
    if __model_comfyui_healthy
    then
        local _msg="[#${num} ${name} is an image creator — ComfyUI already"
        _msg+=" answering at ${_url}${_tuned_note}; no llama lane started,"
        _msg+=" active/default unchanged]"
        __tac_info "ComfyUI" "$_msg" "$C_Success"
        return 0
    fi
    local _dir="${COMFYUI_DIR:-$HOME/github-wsl/ComfyUI}"
    local _start="cd ${_dir} && .venv/bin/python main.py --listen 127.0.0.1 --port 8188"
    case "$_url" in
        http://127.0.0.1:*|http://localhost:*) ;;
        *)
            local _msg="[ComfyUI not answering at ${_url} and it is not a"
            _msg+=" local endpoint to start; start it there, then open ${_url}]"
            __tac_info "Error" "$_msg" "$C_Error"
            return 1
            ;;
    esac
    if [[ "${COMFYUI_AUTOSTART:-1}" == "0" \
        || ! -x "$_dir/.venv/bin/python" || ! -f "$_dir/main.py" ]]
    then
        local _msg="[ComfyUI not answering at ${_url} — start it: ${_start} ;"
        _msg+=" then 'model use ${num}' again. Active/default unchanged]"
        __tac_info "Error" "$_msg" "$C_Error"
        return 1
    fi
    local _port="${_url##*:}"
    _port="${_port%%/*}"
    [[ "$_port" =~ ^[0-9]+$ ]] || _port=8188
    local _state="${LLM_STATE_DIR:-$HOME/.llm}"
    mkdir -p "$_state" || return 1
    local _log="$_state/comfyui-model-use.log"
    __tac_info "ComfyUI" \
        "[starting ComfyUI for #${num} ${name} at ${_url}${_tuned_note} — log: ${_log}]" \
        "$C_Highlight"
    # Detached like the Basalt lane: a subshell owns the job so no
    # job-control lines leak into model use output.
    ( cd "$_dir" && setsid .venv/bin/python main.py \
        --listen 127.0.0.1 --port "$_port" >> "$_log" 2>&1 </dev/null & )
    local _bound="${COMFYUI_START_TIMEOUT_S:-60}" _waited=0
    [[ "$_bound" =~ ^[0-9]+$ ]] || _bound=60
    while (( _waited <= _bound ))
    do
        if __model_comfyui_healthy
        then
            local _msg="[#${num} ${name} ready in ComfyUI at ${_url}"
            _msg+="${_tuned_note}; no llama lane started, active/default unchanged]"
            __tac_info "ComfyUI" "$_msg" "$C_Success"
            return 0
        fi
        (( _waited >= _bound )) && break
        sleep 1
        ((++_waited))
    done
    __tac_info "Error" \
        "[ComfyUI did not answer at ${_url} within ${_bound}s — see ${_log}; start it manually: ${_start}]" \
        "$C_Error"
    return 1
}

# __model_nonregistry_notices — model files in the store that have NO
# registry row BY DESIGN, named instead of silently invisible:
# embedding GGUFs (Wayne 2026-11-05: no embedding rows; the lane
# declares its own model — harrier on :18080) and unsupported
# proprietary .weights (Neutrino-2: Fermion runtime, no Fermion
# lane wired yet). Human surfaces only (list footer); --json/--plain keep
# their registry-only shape and row counts never move. Only GGUFs
# the registry does not name are embedding-checked, and only over
# the scan's 300 MB floor, so the check stays one file on this box.
function __model_nonregistry_notices() {
    local _store="${LLAMA_MODEL_DIR:-}"
    [[ -n "$_store" && -d "$_store" ]] || return 0
    local _registered=""
    if [[ -n "${LLM_REGISTRY:-}" && -f "$LLM_REGISTRY" ]]
    then
        _registered="$(awk -F'|' '$1 ~ /^[0-9]+$/ {print $3}' "$LLM_REGISTRY")"
    fi
    local -a _lines=()
    local _path _rel _bytes
    while IFS= read -r _path
    do
        [[ -f "$_path" ]] || continue
        _rel="${_path#"$_store"/}"
        [[ $'\n'"$_registered"$'\n' == *$'\n'"$_rel"$'\n'* ]] && continue
        if [[ "$_rel" == *.weights ]]
        then
            __model_is_fermion_draft_weights "$_rel" && continue
            if [[ "${_rel,,}" == *neutrino* ]]
            then
                local _line="unsupported: ${_rel} — Neutrino/Fermion .weights"
                _line+=" (enable FERMION_ENABLE=1 and run 'model scan'); not in registry"
                _lines+=("$_line")
            else
                local _uline="unsupported: ${_rel} — proprietary .weights format,"
                _uline+=" no llama/ComfyUI/Fermion lane; not in registry"
                _lines+=("$_uline")
            fi
            continue
        fi
        if [[ "${_rel##*/}" =~ -([0-9]{5})-of-[0-9]{5}\.gguf$ \
            && "${BASH_REMATCH[1]}" != "00001" ]]
        then
            continue
        fi
        __model_is_projector "${_rel##*/}" && continue
        __model_is_draft_head "${_rel##*/}" "" && continue
        [[ "$_rel" == */* && -e "$_store/${_rel##*/}" ]] && continue
        _bytes="$(stat --format=%s "$_path" \
            2>/dev/null || echo 0)" # swallow-ok: unstattable reads 0, unnoticed
        [[ "$_bytes" =~ ^[0-9]+$ ]] && (( _bytes >= 300000000 )) || continue
        if __model_is_embedding "$_path" ""
        then
            _lines+=("embedding: ${_rel} — not a chat row; its lane declares it separately, not in registry")
        fi
    done < <(find -L "$_store" \
        \( -name '.cache' -o -name 'blobs' -o -name 'backups' -o -name 'xet' \
           -o -name '.locks' -o -name 'models--*' \) -prune \
        -o -type f \( -name '*.gguf' -o -name '*.weights' \) -print \
        2>/dev/null | sort) # swallow-ok: unreadable store entries are simply not noticed
    local _i
    for _i in "${!_lines[@]}"
    do
        if (( _i < 10 ))
        then
            printf '  %s\n' "${_lines[$_i]}"
        fi
    done
    if (( ${#_lines[@]} > 10 ))
    then
        printf '  ... and %d more non-registry model file(s)\n' \
            "$(( ${#_lines[@]} - 10 ))"
    fi
}

# __model_image_autotune <row> — the ComfyUI sweep lane for image rows.
function __model_image_autotune() {
    local _lane
    _lane="$(__autotune_script_path ../bin/image-autotune.py)"
    # PIL lives in the ComfyUI venv; fall back to system python3.
    local _py="python3"
    if [[ -x "$HOME/github-wsl/ComfyUI/.venv/bin/python" ]]
    then
        _py="$HOME/github-wsl/ComfyUI/.venv/bin/python"
    fi
    "$_py" "$_lane" --row "$1" --registry "$LLM_REGISTRY"
}

# __model_basalt_host_supported — true only on the Spark/aarch64 profile.
# Basalt v0.8.0 is a linux-arm64 Blackwell (sm_121) build; the Dell
# (intel-xe-cuda, x86_64, sm_86) must never be offered a pack it cannot load.
# Keyed on the declared profile, never on a hostname: the named Spark profile,
# or any aarch64 shared-memory CUDA profile (the shape a successor Spark
# profile would declare).  An unmatched/absent profile is unsupported.
function __model_basalt_host_supported() {
    [[ "${TAC_HOST_PROFILE_ID:-}" == "asus-n1n-rtx-spark" ]] && return 0 # box-literal-ok: Spark-only pack
    [[ "${TAC_HOST_PROFILE_ARCH:-}" == "aarch64" \
        && "${TAC_HOST_PROFILE_SHARED_MEMORY:-}" == "1" \
        && "${TAC_HOST_PROFILE_CUDA:-}" == "1" ]]
}

# __model_fermion_host_supported — true when FERMION_ENABLE is enabled on the
# active host profile (default 1 on Spark, 0 on 4 GiB discrete cards).
function __model_fermion_host_supported() {
    [[ "${FERMION_ENABLE:-}" == "1" ]] && return 0
    [[ "${FERMION_ENABLE:-}" == "0" ]] && return 1
    __model_basalt_host_supported
}

# __model_fermion_validate <relative-file> — preflight a Fermion .weights row
# before touching active/default pointers or displacing any serving lane.
function __model_fermion_validate() {
    local _rel="$1"
    if ! __model_fermion_host_supported
    then
        __tac_info "Error" \
            "[Fermion lane disabled on ${TAC_HOST_PROFILE_ID:-this box} (FERMION_ENABLE=0)]" \
            "$C_Error"
        return 1
    fi
    local _full="$LLAMA_MODEL_DIR/$_rel"
    if [[ ! -f "$_full" ]]
    then
        __tac_info "Error" "[Fermion weights not found: $_full]" "$C_Error"
        return 1
    fi
    local _bin="${FERMION_BIN:-$HOME/fermion-venv/bin/fermion}"
    if [[ ! -x "$_bin" ]]
    then
        __tac_info "Error" \
            "[No Fermion binary at $_bin (set FERMION_BIN) — active model unchanged]" \
            "$C_Error"
        return 1
    fi
    return 0
}

# __model_fermion_lane_pid_file — where `model use` records the Fermion lane pid.
function __model_fermion_lane_pid_file() {
    printf '%s/fermion-lane.pid\n' "${LLM_STATE_DIR:-$HOME/.llm}"
}

# __model_fermion_lane_pid — echo live pid of the Fermion lane started by
# `model use`, or empty when absent/stale.
function __model_fermion_lane_pid() {
    local _pf _pid _cmd
    _pf="$(__model_fermion_lane_pid_file)"
    [[ -r "$_pf" ]] || return 0
    read -r _pid < "$_pf" || return 0
    [[ "$_pid" =~ ^[0-9]+$ && -r "/proc/$_pid/cmdline" ]] || return 0
    _cmd=$(tr '\0' ' ' < "/proc/$_pid/cmdline")
    [[ "$_cmd" == *fermion-lane.sh* ]] && printf '%s\n' "$_pid"
}

# __model_fermion_health_ok — true when FERMION_PORT /health answers HTTP 200.
function __model_fermion_health_ok() {
    local _fport="${FERMION_PORT:-18096}" # box-literal-ok: lane default
    local _code="" _furl="http://127.0.0.1:${_fport}/health"
    # swallow-ok: unreachable health endpoint during startup is the not-ready answer
    _code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "$_furl" 2>/dev/null || true)
    [[ "$_code" == "200" ]]
}

# __model_fermion_stop_lane — stop the Fermion lane started by `model use`.
function __model_fermion_stop_lane() {
    local _pid _i
    _pid="$(__model_fermion_lane_pid)"
    if [[ -n "$_pid" ]]
    then
        # swallow-ok: process already exited before SIGTERM is the state sought
        kill -TERM "$_pid" 2>/dev/null || true
        for (( _i = 1; _i <= 30; _i++ ))
        do
            # swallow-ok: kill -0 rc 1 means the lane wrapper has exited cleanly
            kill -0 "$_pid" 2>/dev/null || break
            sleep 1
        done
    fi
    rm -f "$(__model_fermion_lane_pid_file)"
    local _lane="${FERMION_LANE_BIN:-}"
    if [[ -z "$_lane" ]]
    then
        local _src
        _src="$(readlink -f "${BASH_SOURCE[0]}")"
        _lane="${_src%/*}/../bin/fermion-lane.sh"
    fi
    if [[ -x "$_lane" ]]
    then
        local _fport="${FERMION_PORT:-18096}" # box-literal-ok: lane default
        "$_lane" --clear-stale --port "$_fport" >/dev/null || return 1
    fi
    return 0
}

# __model_use_stop_alt_lanes — stop any active Basalt or Fermion lane before
# switching back to a GGUF row.
function __model_use_stop_alt_lanes() {
    if [[ -n "$(__model_basalt_lane_pid)" ]]
    then
        __model_basalt_stop_lane || return 1
        rm -f "$ACTIVE_LLM_FILE"
    fi
    if [[ -n "$(__model_fermion_lane_pid)" ]]
    then
        __model_fermion_stop_lane || return 1
        rm -f "$ACTIVE_LLM_FILE"
    fi
    return 0
}

# __model_use_fermion — serve the resolved Fermion row through bin/fermion-lane.sh.
function __model_use_fermion() {
    __model_fermion_validate "$file" || return 1
    local _ctx="${ctx:-32768}"
    [[ "$_ctx" =~ ^[0-9]+$ ]] && (( _ctx > 0 )) || _ctx=32768
    local _port="${FERMION_PORT:-18096}" # box-literal-ok: lane default
    local _active_now=""
    [[ -f "$ACTIVE_LLM_FILE" ]] && _active_now=$(< "$ACTIVE_LLM_FILE")
    if [[ "$_active_now" == "$file" && -n "$(__model_fermion_lane_pid)" ]] \
        && __model_fermion_health_ok
    then
        __tac_info "Fermion" \
            "[#${num} ${name} is already active on http://127.0.0.1:${_port}/v1 (ctx $_ctx)]" \
            "$C_Success"
        return 0
    fi
    __model_idle_release_stop
    if [[ -n "$(__model_basalt_lane_pid)" ]]
    then
        __model_basalt_stop_lane || return 1
    fi
    __model_fermion_stop_lane || return 1
    local _lane="${FERMION_LANE_BIN:-}"
    if [[ -z "$_lane" ]]
    then
        local _src
        _src="$(readlink -f "${BASH_SOURCE[0]}")"
        _lane="${_src%/*}/../bin/fermion-lane.sh"
    fi
    if [[ ! -x "$_lane" ]]
    then
        __tac_info "Error" "[No executable fermion-lane wrapper at $_lane]" "$C_Error"
        return 1
    fi
    local _state="${LLM_STATE_DIR:-$HOME/.llm}"
    mkdir -p "$_state"
    local _log="$_state/fermion-lane-model-use.log"
    __tac_info "Fermion" \
        "[starting #${num} ${name} through fermion-lane (ctx $_ctx, port $_port)]" \
        "$C_Dim"
    nohup "$_lane" --serve --weights "$LLAMA_MODEL_DIR/$file" \
        --port "$_port" --ctx "$_ctx" >"$_log" 2>&1 </dev/null &
    local _lpid=$!
    printf '%s\n' "$_lpid" > "$(__model_fermion_lane_pid_file)"
    local _i _bound="${FERMION_START_TIMEOUT_S:-180}"
    for (( _i = 1; _i <= _bound; _i++ ))
    do
        if __model_fermion_health_ok
        then
            printf '%s\n' "$file" > "$ACTIVE_LLM_FILE"
            # swallow-ok: best-effort registry sync after verified /health ready
            __llm_registry_sync_state >/dev/null 2>&1 || true
            __tac_info "Fermion" \
                "[#${num} ${name} ready at http://127.0.0.1:${_port}/v1 (pid $_lpid)]" \
                "$C_Success"
            return 0
        fi
        # swallow-ok: kill -0 rc 1 means the background lane exited early
        if ! kill -0 "$_lpid" 2>/dev/null
        then
            rm -f "$(__model_fermion_lane_pid_file)"
            __tac_info "Error" \
                "[fermion-lane exited before health ready — see $_log]" "$C_Error"
            return 1
        fi
        sleep 1
    done
    __tac_info "Error" \
        "[fermion-lane did not answer /health within ${_bound}s — see $_log]" "$C_Error"
    return 1
}

# __model_stop_fermion_if_active — stop a serving Fermion lane and clear active.
function __model_stop_fermion_if_active() {
    local _active=""
    [[ -f "$ACTIVE_LLM_FILE" ]] && _active=$(< "$ACTIVE_LLM_FILE")
    [[ -n "$(__model_fermion_lane_pid)" || "${_active,,}" == *.weights ]] || return 1
    __model_fermion_stop_lane
    rm -f "$ACTIVE_LLM_FILE"
    # swallow-ok: best-effort registry sync after lane stop completes
    __llm_registry_sync_state >/dev/null 2>&1 || true
    __tac_info "Fermion" "[Fermion lane stopped]" "$C_Success"
    return 0
}

# __model_status_fermion <output-mode> — status for an active .weights row.
function __model_status_fermion() {
    local output_mode="$1" _status_active=""
    [[ -f "$ACTIVE_LLM_FILE" ]] && _status_active=$(< "$ACTIVE_LLM_FILE")
    [[ "${_status_active,,}" == *.weights ]] || return 1
    local _f_entry="" _f_num="" _f_name="" _f_file="" _f_size="" _f_rest=""
    # swallow-ok: unregistered pack still reports file path and health state
    _f_entry=$(__llm_registry_entry_by_file "$_status_active" 2>/dev/null || true)
    if [[ -n "$_f_entry" ]]
    then
        IFS='|' read -r _f_num _f_name _f_file _f_size _f_rest <<< "$_f_entry"
    fi
    local _f_online=0 _f_port="${FERMION_PORT:-18096}" # box-literal-ok: lane default
    __model_fermion_health_ok && _f_online=1
    if [[ "$output_mode" == "json" ]]
    then
        local _online_json=false _health_json=UNHEALTHY
        if (( _f_online == 1 )); then _online_json=true; _health_json=OK; fi
        printf '{"online":%s,"port":%s,"engine":"fermion","active_num":"%s",' \
            "$_online_json" "$_f_port" "$(__llm_json_escape "$_f_num")"
        printf '"active_name":"%s","active_file":"%s","size":"%s","health":"%s"}\n' \
            "$(__llm_json_escape "$_f_name")" "$(__llm_json_escape "$_status_active")" \
            "$(__llm_json_escape "$_f_size")" "$_health_json"
        return 0
    fi
    if [[ "$output_mode" == "plain" ]]
    then
        printf '%s\n' "online=$_f_online"
        printf '%s\n' "port=$_f_port"
        printf '%s\n' "engine=fermion"
        printf '%s\n' "active_num=$_f_num"
        printf '%s\n' "active_name=$_f_name"
        printf '%s\n' "active_file=$_status_active"
        printf '%s\n' "size=$_f_size"
        return 0
    fi
    if (( _f_online == 1 ))
    then
        __tac_info "Status" \
            "[ONLINE — #${_f_num:-?} ${_f_name:-$_status_active} (fermion, port $_f_port)]" \
            "$C_Success"
    else
        __tac_info "Status" \
            "[OFFLINE — active pointer names ${_status_active} (fermion, port $_f_port)]" \
            "$C_Warning"
    fi
    return 0
}

# __model_basalt_known_sha256 <basename> <size_gb> — the recorded hash of the
# one pack measured on this box (2026-12-18), or empty.  Scan must not hash
# 33 GiB on every run, so the known pack (name AND scanned size) records its
# known hash; any other pack records empty until `model scan --hash-basalt`
# or a previous row's carried hash supplies one.  Empty means "not taken",
# never "verified".
function __model_basalt_known_sha256() {
    if [[ "$1" == "Qwen4-35B-A3B-NVFP4.basalt" && "$2" == "32.0" ]]
    then
        printf '%s\n' "09bc931b1a7b8e2544fcc2b9d8c567f72e778fd4b4cbad0d7c21f7a74e3d07c0"
    fi
}

# __model_basalt_validate <relative-file> <recorded-sha256> — every refusal
# that can be known before anything is stood down or any pointer moves:
# wrong host, missing pack, missing engine binary, and (only when
# BASALT_VERIFY_SHA256=1, because it reads the whole pack) a recorded-hash
# mismatch.  Prints the refusal; returns 1.  Callers leave the active/default
# pointer exactly as it was on a non-zero return.
function __model_basalt_validate() {
    local _rel="$1" _recorded="${2:-}"
    if ! __model_basalt_host_supported
    then
        local _msg="[Basalt packs need the Spark/aarch64 host (asus-n1n-rtx-spark);" # box-literal-ok: Spark-only pack
        _msg+=" this profile is ${TAC_HOST_PROFILE_ID:-unmatched} — active model unchanged]"
        __tac_info "Error" "$_msg" "$C_Error"
        return 1
    fi
    if [[ ! -f "$LLAMA_MODEL_DIR/$_rel" ]]
    then
        __tac_info "Error" \
            "[Basalt pack not found: $LLAMA_MODEL_DIR/$_rel — run 'model scan'; active model unchanged]" \
            "$C_Error"
        return 1
    fi
    local _bin="${BASALT_BIN:-$HOME/basalt/current/bin/basalt}"
    if [[ ! -x "$_bin" ]]
    then
        __tac_info "Error" \
            "[No Basalt binary at $_bin (set BASALT_BIN) — active model unchanged]" \
            "$C_Error"
        return 1
    fi
    if [[ "${BASALT_VERIFY_SHA256:-0}" == "1" && -n "$_recorded" ]]
    then
        local _actual=""
        # swallow-ok: an unreadable pack yields no hash, which the mismatch arm below refuses by name
        _actual=$(sha256sum -- "$LLAMA_MODEL_DIR/$_rel" 2>/dev/null | cut -d' ' -f1)
        if [[ "$_actual" != "$_recorded" ]]
        then
            local _msg="[Basalt pack hash mismatch for $_rel: recorded $_recorded,"
            _msg+=" on disk ${_actual:-unreadable} — active model unchanged]"
            __tac_info "Error" "$_msg" "$C_Error"
            return 1
        fi
    fi
    return 0
}

# __model_use_record_active <file> — atomically record the active pointer
# (unique tmp, so a concurrent writer cannot tear it) and read it back.
function __model_use_record_active() {
    local _tmp="${ACTIVE_LLM_FILE}.tmp.$$"
    # swallow-ok: write/mv failure is the return value; stderr adds nothing
    { printf '%s\n' "$1" > "$_tmp" && mv "$_tmp" "$ACTIVE_LLM_FILE"; } 2>/dev/null \
        || { rm -f "$_tmp"; return 1; }
    __llm_active_state_recorded "$1"
}

# __model_basalt_lane_pid_file — where `model use` records the lane it started.
function __model_basalt_lane_pid_file() {
    printf '%s\n' "${BASALT_LANE_PID_FILE:-${LLM_STATE_DIR:-$HOME/.llm}/basalt-lane.pid}"
}

# __model_basalt_lane_pid — the recorded lane pid when it is alive AND its
# cmdline still names the lane script (a recycled pid must not be signalled).
function __model_basalt_lane_pid() {
    local _pf _pid="" _cmd=""
    _pf=$(__model_basalt_lane_pid_file)
    [[ -r "$_pf" ]] || return 0
    read -r _pid < "$_pf" || _pid=""
    [[ "$_pid" =~ ^[0-9]+$ ]] || return 0
    # swallow-ok: a dead pid has no cmdline, which is the not-running answer
    kill -0 "$_pid" 2>/dev/null || return 0
    if [[ -r "/proc/$_pid/cmdline" ]]
    then
        _cmd=$(tr '\0' ' ' < "/proc/$_pid/cmdline")
        [[ "$_cmd" == *basalt-lane* ]] || return 0
    fi
    printf '%s\n' "$_pid"
}

# __model_basalt_health_ok — true when the lane's engine reports loaded.
function __model_basalt_health_ok() {
    local _h=""
    # swallow-ok: connection refused while the engine loads is the not-yet answer
    _h=$(curl -s --max-time 2 "http://127.0.0.1:${BASALT_PORT:-18095}/health" 2>/dev/null)
    # Basalt serialises /health with json.dumps defaults: '"loaded": true'
    # (space after the colon).  The compact form never occurs; match either,
    # and never while it still reports loading.
    [[ "$_h" =~ \"loaded\"[[:space:]]*:[[:space:]]*true ]] \
        && ! [[ "$_h" =~ \"loading\"[[:space:]]*:[[:space:]]*true ]]
}

# __model_basalt_health_ctx — print the serving ctx (health max_context),
# empty when health is unreachable or does not report it.
function __model_basalt_health_ctx() {
    local _h=""
    # swallow-ok: unreachable health reads empty, i.e. serving ctx unknown
    _h=$(curl -s --max-time 2 "http://127.0.0.1:${BASALT_PORT:-18095}/health" 2>/dev/null)
    if [[ "$_h" =~ \"max_context\"[[:space:]]*:[[:space:]]*([0-9]+) ]]
    then
        printf '%s\n' "${BASH_REMATCH[1]}"
    fi
}

# __model_basalt_port_pids — pids LISTENing on the Basalt port, one per line,
# empty when the port is free.  The pid FILE names the launcher; the engine
# runs in its own session and can outlive it, so a stop that trusts only the
# file reports an effect it never checked (measured 2026-12-22: `model use 6`
# said "stopping the Basalt lane (pid 2845363)" while the server answering on
# 18095 was pid 2054959, and only basalt-lane's own clear removed it).
function __model_basalt_port_pids() {
    local _port="${BASALT_PORT:-18095}" _line="" _listing=""
    local -a _found=()
    # swallow-ok: no ss yields no listing, which is the free-port answer
    _listing=$(ss -H -ltnp "sport = :$_port" 2>/dev/null) || _listing=""
    [[ -n "$_listing" ]] || return 0
    while IFS= read -r _line
    do
        [[ "$_line" =~ pid=([0-9]+) ]] && _found+=("${BASH_REMATCH[1]}")
    done <<< "$_listing"
    if (( ${#_found[@]} ))
    then
        printf '%s\n' "${_found[@]}" | sort -u
        return 0
    fi
    # LISTENing with no visible pid: the holder belongs to another user or
    # another namespace, so it can be neither named nor signalled.  Say THAT
    # rather than "free" — a lane launched over it burns its whole load
    # timeout and then reports the wrong cause.
    printf 'unknown\n'
}

# __model_basalt_pid_is_lane <pid> — true when the pid's cmdline names a
# Basalt server, mirroring bin/basalt-lane.sh's __basalt_pid_is_basalt.  A
# holder that is NOT one is refused by name and never signalled: 18095 is a
# port, and another program may legitimately own it.
function __model_basalt_pid_is_lane() {
    local _pid="${1:-}" _cmd=""
    [[ "$_pid" =~ ^[0-9]+$ ]] || return 1
    # swallow-ok: a dead pid has no cmdline, which is the not-a-lane answer
    _cmd=$(tr '\0' ' ' < "/proc/$_pid/cmdline" 2>/dev/null) || return 1
    [[ "$_cmd" == *basalt* ]]
}

# __model_basalt_health_is_ours — true when the port's own /health answers in
# Basalt's shape (service name, or the loaded/loading pair).  Identity from the
# SERVICE's answer, not from argv alone: the engine is launched in ways whose
# command line does not spell "basalt" (the suite's stub runs `python3 - PORT
# CTX`), and refusing those would block a stop that is entirely legitimate.
function __model_basalt_health_is_ours() {
    local _h=""
    # An unreachable health is not evidence either way: the caller then falls
    # back to the argv test and refuses by pid when that is silent too.
    # swallow-ok: no answer from the port is the not-ours answer here
    _h=$(curl -s --max-time 2 "http://127.0.0.1:${BASALT_PORT:-18095}/health" 2>/dev/null)
    [[ -n "$_h" ]] || return 1
    [[ "$_h" == *'"service": "basalt"'* || "$_h" == *'"service":"basalt"'* ]] && return 0
    [[ "$_h" == *'"loaded"'* && "$_h" == *'"loading"'* ]]
}

# __model_basalt_stop_lane — stop the lane `model use` started and wait for
# its restore trap to put the production lane back.  No lane is success, and
# so is a port already free — but a server the pid file does not name is
# NAMED and cleared, or refused when it is not ours.
function __model_basalt_stop_lane() {
    local _pid _bs_joined="" _h _pgid _i
    local -a _bs_pids=() _bs_alive=()
    _pid=$(__model_basalt_lane_pid)
    if [[ -n "$_pid" ]]
    then
        __tac_info "Basalt" "[stopping the Basalt lane (pid $_pid); its trap restores the production lane]" "$C_Dim"
        # The lane is a session leader (setsid), so signal its GROUP: the leader
        # execs heavy-job, which execs the lane again, and a wrapper still
        # waiting on the lock must die with it — signalling one pid orphaned
        # exactly that wrapper on the ASUS (2026-12-18).
        # swallow-ok: a lane/group that already exited is the state sought
        if ! kill -TERM -- "-$_pid" 2>/dev/null
        then
            # swallow-ok: single-pid fallback for a leader that is not a group
            kill -TERM "$_pid" 2>/dev/null || true
        fi
        local _bound="${BASALT_STOP_TIMEOUT_S:-120}"
        _i=0
        [[ "$_bound" =~ ^[0-9]+$ ]] || _bound=120
        while (( _i < _bound ))
        do
            # swallow-ok: rc 1 from this probe means the lane is gone, which ends the wait
            kill -0 "$_pid" 2>/dev/null || break
            sleep 1
            ((++_i))
        done
        # swallow-ok: this probe decides only whether a SIGKILL is needed
        if kill -0 "$_pid" 2>/dev/null
        then
            __tac_info "Basalt" "[lane pid $_pid outlived SIGTERM — sending SIGKILL]" "$C_Warning"
            # swallow-ok: an already-dead lane/group is the desired end state
            if ! kill -KILL -- "-$_pid" 2>/dev/null
            then
                # swallow-ok: single-pid fallback for a leader that is not a group
                kill -KILL "$_pid" 2>/dev/null || true
            fi
        fi
    fi
    rm -f "$(__model_basalt_lane_pid_file)"
    # READ THE PORT BACK (2026-12-22).  "The lane is gone" was reported while a
    # server the pid file never named still answered on the port; the operator
    # saw a clean stop and only basalt-lane's log recorded the clear.  Name the
    # holder, refuse it when it is not ours, and clear it when it is.
    mapfile -t _bs_pids < <(__model_basalt_port_pids)
    (( ${#_bs_pids[@]} )) || return 0
    local _ours=0
    __model_basalt_health_is_ours && _ours=1
    for _h in "${_bs_pids[@]}"
    do
        if [[ "$_h" == "unknown" ]]
        then
            __tac_info "Error" \
                "[port ${BASALT_PORT:-18095} LISTENing, holder not visible — nothing stopped, no lane started]" \
                "$C_Error"
            return 1
        fi
        if (( ! _ours )) && ! __model_basalt_pid_is_lane "$_h"
        then
            __tac_info "Error" \
                "[port ${BASALT_PORT:-18095} held by pid $_h, not a Basalt server — nothing stopped]" \
                "$C_Error"
            return 1
        fi
        _bs_joined+="${_bs_joined:+ }$_h"
    done
    __tac_info "Basalt" \
        "[server pid $_bs_joined still holds port ${BASALT_PORT:-18095} after the lane stop — clearing it]" \
        "$C_Warning"
    for _h in "${_bs_pids[@]}"
    do
        _pgid=""
        # swallow-ok: a pid that already exited has no pgid, which is the single-pid path
        _pgid=$(ps -o pgid= -p "$_h" 2>/dev/null | tr -d ' ') || _pgid=""
        if [[ "$_pgid" == "$_h" ]]
        then
            # swallow-ok: a group already gone is the desired end state
            kill -TERM -- "-$_h" 2>/dev/null || true
        else
            # swallow-ok: a pid already gone is the desired end state
            kill -TERM "$_h" 2>/dev/null || true
        fi
    done
    for (( _i = 0; _i < 15; _i++ ))
    do
        [[ -z "$(__model_basalt_port_pids)" ]] && return 0
        sleep 1
    done
    __tac_info "Basalt" "[server pid $_bs_joined outlived SIGTERM — sending SIGKILL]" "$C_Warning"
    mapfile -t _bs_alive < <(__model_basalt_port_pids)
    for _h in "${_bs_alive[@]}"
    do
        # Every pid here was verified as the port's own above; a numeric one is
        # the only thing to signal ("unknown" never reaches this line).
        [[ "$_h" =~ ^[0-9]+$ ]] || continue
        # swallow-ok: a pid already gone is the desired end state
        kill -KILL "$_h" 2>/dev/null || true
    done
    for (( _i = 0; _i < 5; _i++ ))
    do
        [[ -z "$(__model_basalt_port_pids)" ]] && return 0
        sleep 1
    done
    _bs_joined=""
    mapfile -t _bs_alive < <(__model_basalt_port_pids)
    for _h in "${_bs_alive[@]}"
    do
        _bs_joined+="${_bs_joined:+ }$_h"
    done
    __tac_info "Error" \
        "[port ${BASALT_PORT:-18095} still held by pid $_bs_joined after SIGKILL — refusing]" \
        "$C_Error"
    return 1
}

# __model_basalt_lock_preflight — refuse BEFORE launching when a measure
# or serve holder owns the locks serving needs (batch never refuses).  The lane takes that lock first
# and only then stands the production lane down (measurement window), so
# waiting behind an unrelated holder can never succeed by stopping
# production ourselves — it just burns the load timeout and orphans a
# wrapper.  Name the holder so the refusal is actionable.
function __model_basalt_lock_preflight() {
    # Any enclosing class is fine here: measure/serve already hold serve,
    # and batch deliberately runs beside serving — the lane's own bounded
    # serve wait is the backstop for a serve holder this skip cannot see.
    [[ -n "${HEAVY_JOB_HELD:-}" ]] && return 0
    local _hj="${BASALT_HEAVY_JOB_BIN:-}"
    if [[ -z "$_hj" ]]
    then
        local _src
        _src="$(readlink -f "${BASH_SOURCE[0]}")"
        _hj="${_src%/*}/../bin/heavy-job"
    fi
    [[ -x "$_hj" ]] || return 0
    local _status="" _serve_status=""
    # swallow-ok: unreadable status is not proof of BUSY; bounded lock wait is the backstop
    _status="$("$_hj" --status 2>/dev/null || true)"
    # swallow-ok: same advisory read for the serve lock
    _serve_status="$("$_hj" --class serve --status 2>/dev/null || true)"
    # Serving is not measurement: a batch holder (CI pytest, test suite)
    # saturates CPU but takes no measurement, so it must not starve
    # model use.  Refuse only a measure holder or another serve already
    # holding the serve lock.  A legacy record with no class= field
    # predates classes: it reads as measure UNLESS its cmd is pytest,
    # which is batch in substance — a queued CI run from a pre-class
    # commit writes exactly that record (conftest owner "pytest ..."),
    # and reading it as measure re-starved model use behind CI.
    local _batch_holder=0
    [[ "$_status" == *"class=batch"* ]] && _batch_holder=1
    if [[ "$_status" != *"class="* ]] && \
        { [[ "$_status" =~ cmd=pytest([[:space:]]|$) ]] || \
          [[ "$_status" =~ cmd=[^[:space:]]*python[0-9.]*[[:space:]]+-m[[:space:]]+pytest([[:space:]]|$) ]]; }
    then
        _batch_holder=1
    fi
    # Our own lane holding the serve lock is not a foreign holder: a
    # ctx-change restart (or a switch to another pack) stops that lane
    # below, releasing the lock before the new lane takes it.  Refusing
    # here wedged exactly that restart on its own lock (2026-12-19).
    local _own_lane_pid=""
    _own_lane_pid="$(__model_basalt_lane_pid)"
    if [[ "$_serve_status" == *"BUSY"* ]] && \
        { [[ -z "$_own_lane_pid" ]] || [[ "$_serve_status" != *"pid=$_own_lane_pid "* ]]; }
    then
        local _msg="[Basalt lane not started — $_serve_status; active model unchanged."
        _msg+=" Wait for it to clear (bin/heavy-job --class serve --status), then retry]"
        __tac_info "Error" "$_msg" "$C_Error"
        return 1
    fi
    if [[ "$_status" == *"BUSY"* ]] && (( ! _batch_holder ))
    then
        local _msg="[Basalt lane not started — $_status; active model unchanged."
        _msg+=" Wait for it to clear (bin/heavy-job --status), then retry]"
        __tac_info "Error" "$_msg" "$C_Error"
        return 1
    fi
    return 0
}

# __model_basalt_release_own_suspend — hand this shell's serve marker to
# the lane. The GGUF claim stamps $$ purpose=serve; the lane is launched
# setsid-detached, so it cannot see this shell as an ancestor and would
# refuse the marker as a foreign hold (2026-12-19). Only our own marker
# is cleared; a foreign hold is the lane window's to refuse.
function __model_basalt_release_own_suspend() {
    local _suspend="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
    # Atomic owner-check+remove under the marker mutex (bin/_tac-bin-lib.sh).
    # swallow-ok: not-own is the ordinary foreign-hold answer; the lane window refuses it
    _tac_suspend_clear_own "$_suspend" || true
}

# __model_basalt_already_active — 0 when the active lane already serves
# this row at the requested ctx (or its ctx is unreported, warned by
# name); 1 when the caller should (re)launch, including a ctx mismatch.
# Uses dynamic scope from __model_use_basalt: num, name, file, _ctx.
function __model_basalt_already_active() {
    local _active_now=""
    [[ -f "$ACTIVE_LLM_FILE" ]] && _active_now=$(< "$ACTIVE_LLM_FILE")
    [[ "$_active_now" == "$file" && -n "$(__model_basalt_lane_pid)" ]] || return 1
    if ! __model_basalt_health_ok
    then
        # Name the reason.  Recorded active + a live lane pid + a server that
        # does not report loaded is a DEGRADED lane: restarting it is the fix,
        # but the operator was told only "stopping ..." then "starting ..." with
        # no term at all (measured 2026-12-22: 18095 answered {"loaded": false}).
        local _health=""
        # swallow-ok: an unreachable health is named as such in the lines below
        _health=$(curl -s --max-time 2 "http://127.0.0.1:${BASALT_PORT:-18095}/health" 2>/dev/null)
        if [[ -n "$_health" ]]
        then
            __tac_info "Basalt" \
                "[#${num} ${name} recorded active but /health not loaded — restarting the lane]" \
                "$C_Warning"
        else
            __tac_info "Basalt" \
                "[#${num} ${name} recorded active but /health does not answer — restarting]" \
                "$C_Warning"
        fi
        return 1
    fi
    local _serving_ctx=""
    _serving_ctx="$(__model_basalt_health_ctx)"
    if [[ -z "$_serving_ctx" ]]
    then
        local _msg="[#${num} ${name} is already active on"
        _msg+=" http://127.0.0.1:${BASALT_PORT:-18095}/v1 — health does not"
        _msg+=" report its ctx, so requested ctx $_ctx was NOT applied;"
        _msg+=" model stop, then model use ${num} --ctx-size $_ctx to force it]"
        __tac_info "Basalt" "$_msg" "$C_Warning"
        return 0
    fi
    if [[ "$_serving_ctx" == "$_ctx" ]]
    then
        __tac_info "Basalt" \
            "[#${num} ${name} is already active on http://127.0.0.1:${BASALT_PORT:-18095}/v1 (ctx $_ctx)]" \
            "$C_Success"
        return 0
    fi
    __tac_info "Basalt" \
        "[#${num} ${name} is serving ctx $_serving_ctx, requested ctx $_ctx — restarting the lane at the new ctx]" \
        "$C_Highlight"
    return 1
}

# __model_basalt_health_percent — load percent the engine reports on
# /health while loading, or empty when it reports none (percent is null
# once loaded, and absent before the server binds).
function __model_basalt_health_percent() {
    local _health="" _pct=""
    # swallow-ok: no health answer yet means no percent to report
    _health=$(curl -s --max-time 1 "http://127.0.0.1:${BASALT_PORT:-18095}/health" 2>/dev/null)
    _pct=$(printf '%s' "$_health" \
        | sed -n 's/.*"percent"[[:space:]]*:[[:space:]]*\([0-9][0-9.]*\).*/\1/p')
    [[ -n "$_pct" ]] && printf '%s\n' "$_pct"
    return 0
}

# __model_use_basalt — serve the resolved Basalt row through bin/basalt-lane.sh.
# Uses dynamic scope from __model_use: num, name, file, ctx.  Validation runs
# before the active pointer or any lane is touched, so a refusal leaves the
# previously active model exactly as it was.  The lane runs in the background
# (its own session, so the shell exiting does not strand it); the row is
# flagged active only after /health reports loaded.
function __model_use_basalt() {
    local _recorded=""
    # swallow-ok: an absent hash column reads empty, i.e. no recorded hash to verify
    _recorded=$(__llm_registry_field "$file" pack_sha256 2>/dev/null || true)
    __model_basalt_validate "$file" "$_recorded" || return 1
    local _ctx="${ctx:-32768}"
    [[ "$_ctx" =~ ^[0-9]+$ ]] && (( _ctx > 0 )) || _ctx=32768
    # Already-active BEFORE the lock preflight: the serving lane holds
    # the serve lock, so preflighting first refuses a same-ctx reuse —
    # and a ctx-change restart — on our own lock (2026-12-19).
    __model_basalt_already_active && return 0
    __model_basalt_lock_preflight || return 1
    # Validation and preflight passed and displacement is next: end the
    # previous lane's idle-release monitor (a refusal above left it running).
    __model_idle_release_stop
    # A different lane (or a stale one) goes down first; its trap restores the
    # production lane before the new pack takes the card.
    __model_basalt_stop_lane || return 1
    __model_basalt_release_own_suspend

    local _lane="${BASALT_LANE_BIN:-}"
    if [[ -z "$_lane" ]]
    then
        local _src
        _src="$(readlink -f "${BASH_SOURCE[0]}")"
        _lane="${_src%/*}/../bin/basalt-lane.sh"
    fi
    if [[ ! -r "$_lane" ]]
    then
        __tac_info "Error" "[Basalt lane script is not readable: $_lane — active model unchanged]" "$C_Error"
        return 1
    fi
    # A snapshot push cannot carry file modes (measured 2026-12-18: the lane
    # arrived 100644), so a lost +x must not wedge model use: run via bash.
    local -a _lane_cmd=("$_lane")
    [[ -x "$_lane" ]] || _lane_cmd=("${BASH:-bash}" "$_lane")
    local _state="${LLM_STATE_DIR:-$HOME/.llm}"
    mkdir -p "$_state"
    local _log="$_state/basalt-lane-model-use.log"
    __tac_info "Basalt" \
        "[starting #${num} ${name} through basalt-lane (ctx $_ctx, port ${BASALT_PORT:-18095})]" \
        "$C_Highlight"
    # setsid forks when it is already a process-group leader (interactive
    # job control), so $! can be the dead parent — that is how the waiting
    # heavy-job wrapper was orphaned.  The session leader writes its OWN
    # pid, then execs the lane (same pid, group == pid for stop/timeout).
    rm -f "$(__model_basalt_lane_pid_file)"
    # Launch from a SUBSHELL: a background job started directly in an
    # interactive shell leaks job-control lines ('[1] <pid>', then
    # '[1]+ Done setsid ...' with the full command) into model use
    # output. The subshell owns the job and exits at once; the lane is
    # setsid-detached either way, and the pid file names it.
    ( setsid "${BASH:-bash}" -c 'printf "%s\n" "$$" > "$1"; shift; exec "$@"' \
        _ "$(__model_basalt_lane_pid_file)" "${_lane_cmd[@]}" \
        --pack "$LLAMA_MODEL_DIR/$file" \
        --serve --port "${BASALT_PORT:-18095}" --ctx "$_ctx" \
        --kv "${BASALT_KV:-$(__model_basalt_row_kv "$file")}" >> "$_log" 2>&1 </dev/null & )
    local _pid="" _pw=0
    while (( _pw < 50 ))
    do
        [[ -s "$(__model_basalt_lane_pid_file)" ]] && break
        sleep 0.1
        ((++_pw))
    done
    # swallow-ok: a missing pid file reads empty and the wait below ends on it
    read -r _pid < "$(__model_basalt_lane_pid_file)" 2>/dev/null || _pid=""
    # No $! fallback: the launch subshell is gone by design, so the pid
    # file is the only name the lane has. Empty ends the wait below.
    [[ "$_pid" =~ ^[0-9]+$ ]] || _pid=""

    local _bound="${BASALT_LOAD_TIMEOUT_S:-240}" _poll="${BASALT_HEALTH_POLL_S:-1}" _waited=0
    [[ "$_bound" =~ ^[0-9]+$ ]] || _bound=240
    [[ "$_poll" =~ ^[0-9]+([.][0-9]+)?$ ]] || _poll=1
    while (( _waited <= _bound ))
    do
        if __model_basalt_health_ok
        then
            if ! __model_use_record_active "$file"
            then
                __tac_info "Error" \
                    "[Basalt is serving but $ACTIVE_LLM_FILE could not be written]" "$C_Error"
                return 1
            fi
            # swallow-ok: best-effort registry sync: the health answer above is the witness
            __llm_registry_sync_state >/dev/null 2>&1 || true
            local _ok="[#${num} ${name} is the active model —"
            _ok+=" http://127.0.0.1:${BASALT_PORT:-18095}/v1 (model stop restores the lane)]"
            __tac_info "Basalt" "$_ok" "$C_Success"
            return 0
        fi
        # swallow-ok: a dead lane pid ends the wait; the log tail below names why
        if [[ -z "$_pid" ]] || ! kill -0 "$_pid" 2>/dev/null; then break; fi
        sleep "$_poll"
        ((++_waited))
        local _heartbeat="${BASALT_LOAD_HEARTBEAT_S:-10}"
        [[ "$_heartbeat" =~ ^[0-9]+$ ]] && (( _heartbeat > 0 )) || _heartbeat=10
        if (( _waited % _heartbeat == 0 )); then
            local _pct="" _progress="[loading #${num} ${name} — ${_waited}s"
            _pct=$(__model_basalt_health_percent)
            [[ -n "$_pct" ]] && _progress+=", ${_pct}%"
            _progress+="]"
            __tac_info "Basalt" "$_progress" "$C_Dim"
        fi
    done
    local _lock_note=""
    # Diagnostic only, not a measurement entry point: inside any heavy
    # session the status line would name our own family, so it is skipped
    # rather than routed through heavy-job --class measure.
    if [[ -z "${HEAVY_JOB_HELD:-}" ]]
    then
        # swallow-ok: status is diagnostic only; the log tail follows regardless
        _lock_note="$("${BASALT_HEAVY_JOB_BIN:-${TACTICAL_REPO_ROOT:-.}/bin/heavy-job}" --status 2>/dev/null || true)"
    fi
    __tac_info "Error" \
        "[Basalt lane did not report loaded within ${_bound}s${_lock_note:+ — $_lock_note} — see $_log]" "$C_Error"
    tail -20 "$_log" >&2
    __model_basalt_stop_lane
    return 1
}

# __model_basalt_row_is <num> — true when registry row N is a pack.
function __model_basalt_row_is() {
    awk -F'|' -v n="$1" \
        '$1 == n && ($15 == "basalt" || $3 ~ /\.basalt$/) {f=1} END {exit !f}' \
        "$LLM_REGISTRY"
}

# __model_basalt_row_kv <file> — tuned KV type from quant_cache
# (basalt/<kv>/<kv>), default int8 (the captured serving config).
function __model_basalt_row_kv() {
    local _qc=""
    # swallow-ok: absent row reads empty and defaults below
    _qc=$(__llm_registry_field "$1" quant_cache 2>/dev/null || true)
    local _kv="${_qc#*/}"; _kv="${_kv%%/*}"
    case "$_kv" in int8|fp16|nvfp4|k8v4) printf '%s\n' "$_kv" ;; *) printf 'int8\n' ;; esac
}

# __model_basalt_autotune <num> [kv-list] — sweep KV types through the
# lane's one-window autotune, then save the depth-confirm record into
# the registry row (tps/prefill/meas_state), so model list shows a
# measured TOK/S and verdict instead of untuned.  basalt-bench format
# is undocumented; candidates are endpoint-probed at depth 0/8192.
function __model_basalt_autotune() {
    local _num="$1" _kv_list="${2:-}"
    local _row=""
    _row=$(awk -F'|' -v n="$_num" '$1 == n {print; exit}' "$LLM_REGISTRY")
    [[ -n "$_row" ]] || return 1
    local _name _file _ctx _backend
    IFS='|' read -r _ _name _file _ _ _ _ _ _ctx _ _ _ _ _ _backend _ <<< "$_row"
    __model_is_basalt_row "$_backend" "$_file" || return 1
    local _recorded=""
    # swallow-ok: absent hash reads empty, i.e. nothing to verify
    _recorded=$(__llm_registry_field "$_file" pack_sha256 2>/dev/null || true)
    __model_basalt_validate "$_file" "$_recorded" || return 1
    __model_basalt_lock_preflight || return 1
    __model_basalt_stop_lane || return 1
    __model_basalt_release_own_suspend
    local _lane="${BASALT_LANE_BIN:-}"
    if [[ -z "$_lane" ]]
    then
        local _src; _src="$(readlink -f "${BASH_SOURCE[0]}")"
        _lane="${_src%/*}/../bin/basalt-lane.sh"
    fi
    local -a _lane_cmd=("$_lane")
    [[ -x "$_lane" ]] || _lane_cmd=("${BASH:-bash}" "$_lane")
    local _state="${LLM_STATE_DIR:-$HOME/.llm}"; mkdir -p "$_state"
    local _record="$_state/basalt-autotune-${_num}.json"
    [[ "$_ctx" =~ ^[0-9]+$ ]] && (( _ctx > 0 )) || _ctx=32768
    if [[ "${TAC_CTX_SIZE:-}" =~ ^[0-9]+$ ]] && (( TAC_CTX_SIZE > 0 ))
    then
        _ctx="$TAC_CTX_SIZE"
    fi
    __tac_info "Basalt" \
        "[autotuning #${_num} ${_name}: KV sweep at ctx ${_ctx}, depth 0/8192]" \
        "$C_Highlight"
    if [[ -n "$_kv_list" ]]
    then
        BASALT_KV_LIST="$_kv_list" "${_lane_cmd[@]}" --autotune \
            --pack "$LLAMA_MODEL_DIR/$_file" --port "${BASALT_PORT:-18095}" \
            --ctx "$_ctx" --out "$_record" || return 1
    else
        "${_lane_cmd[@]}" --autotune \
            --pack "$LLAMA_MODEL_DIR/$_file" --port "${BASALT_PORT:-18095}" \
            --ctx "$_ctx" --out "$_record" || return 1
    fi
    [[ -s "$_record" ]] || return 1
    local _py="${TAC_PYTHON:-python3}" _vals=""
    _vals=$("$_py" - "$_record" <<'PYEOF'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
print("|".join(str(r.get(k) if r.get(k) is not None else "") for k in
      ("serving_kv", "tps", "prefill_tps", "meas_spread_pct",
       "meas_drift_pct", "meas_state", "status")))
PYEOF
    ) || return 1
    local _kv _tps _prefill _spread _drift _state_v _status
    IFS='|' read -r _kv _tps _prefill _spread _drift _state_v _status <<< "$_vals"
    [[ -n "$_kv" && -n "$_tps" ]] || return 1
    # batch/ubatch/fit are llama.cpp knobs with no Basalt meaning: 0.
    __llm_autotune_profile_save "$_file" basalt "$_ctx" 0 0 1 0 "$_tps" "" \
        "$_prefill" "" "" "" "" "" "basalt/$_kv/$_kv" "" "" "" "" "" "" "" \
        "chat" "" "" 3 "$_spread" "$_drift" "$_state_v" || return 1
    __tac_info "Basalt" \
        "[#${_num} ${_name}: kv=$_kv ${_tps} tok/s, $_status ($_state_v) — record $_record]" \
        "$C_Success"
    return 0
}

# __model_fermion_row_kv <file> — extract recorded Fermion KV mode from quant_cache.
function __model_fermion_row_kv() {
    local _qc=""
    # swallow-ok: absent row reads empty and defaults to auto below
    _qc=$(__llm_registry_field "$1" quant_cache 2>/dev/null || true)
    local _kv="${_qc#*/}"; _kv="${_kv%%/*}"
    case "$_kv" in
        auto|compact|balanced|fp16|fkv5) printf '%s\n' "$_kv" ;;
        *) printf 'auto\n' ;;
    esac
}

# __model_fermion_autotune <num> [kv-list] — sweep Fermion KV modes in one
# clean-room window through bin/fermion-lane.sh --autotune and save winning
# kv/tps/prefill/meas_state into models.conf.
function __model_fermion_autotune() {
    local _num="$1" _kv_list="${2:-}"
    local _row=""
    _row=$(awk -F'|' -v n="$_num" '$1 == n {print; exit}' "$LLM_REGISTRY")
    [[ -n "$_row" ]] || return 1
    local _name _file _ctx _backend
    IFS='|' read -r _ _name _file _ _ _ _ _ _ctx _ _ _ _ _ _backend _ <<< "$_row"
    __model_is_fermion_row "$_backend" "$_file" || return 1
    __model_fermion_validate "$_file" || return 1
    __model_fermion_stop_lane || return 1
    local _lane="${FERMION_LANE_BIN:-}"
    if [[ -z "$_lane" ]]
    then
        local _src; _src="$(readlink -f "${BASH_SOURCE[0]}")"
        _lane="${_src%/*}/../bin/fermion-lane.sh"
    fi
    local -a _lane_cmd=("$_lane")
    [[ -x "$_lane" ]] || _lane_cmd=("${BASH:-bash}" "$_lane")
    local _state="${LLM_STATE_DIR:-$HOME/.llm}"; mkdir -p "$_state"
    local _record="$_state/fermion-autotune-${_num}.json"
    [[ "$_ctx" =~ ^[0-9]+$ ]] && (( _ctx > 0 )) || _ctx=32768
    if [[ "${TAC_CTX_SIZE:-}" =~ ^[0-9]+$ ]] && (( TAC_CTX_SIZE > 0 ))
    then
        _ctx="$TAC_CTX_SIZE"
    fi
    local _fport="${FERMION_PORT:-18096}" # box-literal-ok: lane default
    __tac_info "Fermion" \
        "[autotuning #${_num} ${_name}: KV sweep at ctx ${_ctx}, depth 0/8192]" \
        "$C_Highlight"
    if [[ -n "$_kv_list" ]]
    then
        FERMION_KV_LIST="$_kv_list" "${_lane_cmd[@]}" --autotune \
            --weights "$LLAMA_MODEL_DIR/$_file" --port "$_fport" \
            --ctx "$_ctx" --out "$_record" || return 1
    else
        "${_lane_cmd[@]}" --autotune \
            --weights "$LLAMA_MODEL_DIR/$_file" --port "$_fport" \
            --ctx "$_ctx" --out "$_record" || return 1
    fi
    [[ -s "$_record" ]] || return 1
    local _py="${TAC_PYTHON:-python3}" _vals=""
    _vals=$("$_py" - "$_record" <<'PYEOF'
import json, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
print("|".join(str(r.get(k) if r.get(k) is not None else "") for k in
      ("serving_kv", "tps", "prefill_tps", "meas_spread_pct",
       "meas_drift_pct", "meas_state", "status")))
PYEOF
    ) || return 1
    local _kv _tps _prefill _spread _drift _state_v _status
    IFS='|' read -r _kv _tps _prefill _spread _drift _state_v _status <<< "$_vals"
    [[ -n "$_kv" && -n "$_tps" ]] || return 1
    __llm_autotune_profile_save "$_file" fermion "$_ctx" 0 0 1 0 "$_tps" "" \
        "$_prefill" "" "" "" "" "" "fermion/$_kv/$_kv" "" "" "" "" "" "" "" \
        "chat" "" "" 3 "$_spread" "$_drift" "$_state_v" || return 1
    __tac_info "Fermion" \
        "[#${_num} ${_name}: kv=$_kv ${_tps} tok/s, $_status ($_state_v) — record $_record]" \
        "$C_Success"
    return 0
}

# __model_aggregate_rc <current> <new> — the aggregated exit code: the
# FIRST failure wins and is never overwritten by a later row's verdict
# (a later success must not erase it, a later failure must not replace
# the code that named the first cause).
function __model_aggregate_rc() {
    if [[ "${1:-}" =~ ^[0-9]+$ ]] && (( $1 != 0 ))
    then
        printf '%s\n' "$1"
    elif [[ "${1:-}" == "0" && "${2:-}" =~ ^[0-9]+$ ]]
    then
        printf '%s\n' "$2"
    else
        printf '1\n'
    fi
}

# __model_basalt_eval_python — interpreter for the eval tools/report
# (AGENTS §2: the .venv resolver, never a bare guess when one is known).
function __model_basalt_eval_python() {
    if declare -f __bench_eval_python >/dev/null 2>&1
    then
        __bench_eval_python
        return 0
    fi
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

# __model_basalt_capability_report <num> <name> <file> <status> <reason>
#   <serving-identity> <identity> <serving-ctx> <kv> <outcomes-path>
#   [contract-path] [contract-note]
# Writes the structured capability report every Basalt eval leaves behind
# — evaluated or skipped — to evals/latest/<safe>.capability.json and
# prints its path.  A skipped eval with no artefact is indistinguishable
# from an eval nobody ran; the report is what makes fail-soft honest.
function __model_basalt_capability_report() {
    local _num="$1" _name="$2" _file="$3" _status="$4" _reason="$5"
    local _serving="$6" _identity="$7" _serving_ctx="$8" _kv="$9"
    local _outcomes="${10:-}" _contract="${11:-}" _contract_note="${12:-}"
    local _state="${LLM_STATE_DIR:-$HOME/.llm}"
    local _safe="${_file//[^A-Za-z0-9._-]/_}"
    local _dir="$_state/evals/latest"
    # swallow-ok: mkdir failure is the return value; the caller names it
    mkdir -p "$_dir" 2>/dev/null || return 1
    local _path="$_dir/${_safe}.capability.json"
    local _host_supported=false
    __model_basalt_host_supported && _host_supported=true
    local _py
    _py="$(__model_basalt_eval_python)"
    BASALT_CAP_PATH="$_path" BASALT_CAP_NUM="$_num" \
    BASALT_CAP_NAME="$_name" BASALT_CAP_FILE="$_file" \
    BASALT_CAP_STATUS="$_status" BASALT_CAP_REASON="$_reason" \
    BASALT_CAP_SERVING="$_serving" BASALT_CAP_IDENTITY="$_identity" \
    BASALT_CAP_CTX="$_serving_ctx" BASALT_CAP_KV="$_kv" \
    BASALT_CAP_OUTCOMES="$_outcomes" \
    BASALT_CAP_CONTRACT="$_contract" \
    BASALT_CAP_CONTRACT_NOTE="$_contract_note" \
    BASALT_CAP_HOST="${TAC_HOST_PROFILE_ID:-unmatched}" \
    BASALT_CAP_HOST_SUPPORTED="$_host_supported" \
    BASALT_CAP_PORT="${BASALT_PORT:-18095}" \
    "$_py" - <<'PYEOF' || return 1
import datetime, json, os
env = os.environ
ctx = env.get("BASALT_CAP_CTX", "")
outcomes_path = env.get("BASALT_CAP_OUTCOMES", "") or None
contract_path = env.get("BASALT_CAP_CONTRACT", "") or None
contract_note = env.get("BASALT_CAP_CONTRACT_NOTE", "")
contract_summary = None
if contract_path and os.path.isfile(contract_path):
    try:
        with open(contract_path, encoding="utf-8") as handle:
            _con = json.load(handle) or {}
        contract_summary = {
            workload: {
                "passed": (_con.get(workload) or {}).get("passed"),
                "probes": (_con.get(workload) or {}).get("probes"),
            }
            for workload in ("legal", "agentic")
        }
    except Exception:
        contract_summary = None
summary = None
if outcomes_path and os.path.isfile(outcomes_path):
    try:
        with open(outcomes_path, encoding="utf-8") as handle:
            summary = (json.load(handle) or {}).get("summary")
    except Exception:
        summary = None
report = {
    "schema_version": 1,
    "engine": "basalt",
    "row": int(env["BASALT_CAP_NUM"]) if env["BASALT_CAP_NUM"].isdigit() else None,
    "name": env["BASALT_CAP_NAME"],
    "file": env["BASALT_CAP_FILE"],
    "host_profile": env["BASALT_CAP_HOST"],
    "host_supported": env["BASALT_CAP_HOST_SUPPORTED"] == "true",
    "status": env["BASALT_CAP_STATUS"],
    "reason": env["BASALT_CAP_REASON"],
    "serving_port": int(env["BASALT_CAP_PORT"]) if env["BASALT_CAP_PORT"].isdigit() else None,
    "serving_identity": env["BASALT_CAP_SERVING"] or None,
    "identity": env["BASALT_CAP_IDENTITY"],
    "serving_ctx": int(ctx) if ctx.isdigit() else None,
    "kv": env["BASALT_CAP_KV"],
    "axes": {
        "outcomes": "evaluated" if summary is not None else "not_evaluated",
        "perf": "skipped: Basalt speed is the autotune record (model autotune)",
        "contract": (
            "evaluated" if contract_summary is not None
            else contract_note or "not_evaluated"
        ),
    },
    "outcomes_artefact": outcomes_path,
    "outcomes_summary": summary,
    "contract_artefact": contract_path,
    "contract_summary": contract_summary,
    "evaluated_at": datetime.datetime.now(datetime.timezone.utc)
        .strftime("%Y-%m-%dT%H:%M:%SZ"),
}
path = env["BASALT_CAP_PATH"]
tmp = f"{path}.tmp.{os.getpid()}"
with open(tmp, "w", encoding="utf-8") as handle:
    json.dump(report, handle, indent=2)
    handle.write("\n")
os.replace(tmp, path)
PYEOF
    printf '%s\n' "$_path"
}

# __model_basalt_eval_outcomes — run the held-out outcome cases against
# the serving Basalt lane.  Dynamic scope from __model_basalt_eval:
# _num, _file, _state, _safe, _serving in; _status, _reason, _rc,
# _outcomes out.
function __model_basalt_eval_outcomes() {
    local _repo="${TACTICAL_REPO_ROOT:-}"
    if [[ -z "$_repo" ]]
    then
        local _src
        _src="$(readlink -f "${BASH_SOURCE[0]}")"
        _repo="${_src%/*}/.."
    fi
    local _tool="$_repo/tools/llm_outcome_cases.py"
    # Shared with the contract axis when the caller declared _run_dir, so
    # one eval leaves one per-run directory holding both artefacts.
    [[ -n "${_run_dir:-}" ]] \
        || _run_dir="$_state/evals/$(date +%Y%m%d_%H%M%S)-basalt-${_num}"
    # swallow-ok: mkdir failure is named by the status below
    if [[ ! -f "$_tool" ]] || ! mkdir -p "$_run_dir" \
        "$_state/evals/latest" "$_state/outcomes" 2>/dev/null  # swallow-ok: failure named by status below
    then
        _status="failed"
        _reason="outcome tool or artefact dir unavailable ($_tool)"
        _rc=1
    else
        _outcomes="$_run_dir/${_safe}.outcomes.json"
        local _log="$_run_dir/${_safe}.eval.log"
        local _py
        _py="$(__model_basalt_eval_python)"
        local _repeat="${LLM_BENCH_OUTCOMES_REPEAT:-1}"
        [[ "$_repeat" =~ ^[0-9]+$ ]] && (( _repeat >= 1 )) \
            || _repeat=1
        local _req_timeout="${LLM_BENCH_EVAL_REQUEST_TIMEOUT:-300}"
        [[ "$_req_timeout" =~ ^[0-9]+$ ]] || _req_timeout=300
        local _served_model="${_serving:-${_file##*/}}"
        _served_model="${_served_model##*/}"
        local _ep="${_eval_port:-${BASALT_PORT:-18095}}"
        local _out_mt="${LLM_BENCH_OUTCOMES_MAX_TOKENS:-4096}"
        [[ "$_out_mt" =~ ^[0-9]+$ ]] && (( _out_mt >= 1 )) || _out_mt=4096
        local -a _eval_cmd=(
            env PYTHONPATH="$_repo" "$_py" "$_tool" --run
            --base-url "http://127.0.0.1:${_ep}/v1"
            --model "$_served_model" --repeat "$_repeat"
            --max-tokens "$_out_mt"
            --write "$_outcomes" --json
            --timeout "$_req_timeout"
        )
        local _tool_rc=0
        if declare -f __bench_run_with_timeout >/dev/null 2>&1
        then
            __bench_run_with_timeout $(( 2400 * _repeat )) \
                "${_eval_cmd[@]}" >>"$_log" 2>&1 || _tool_rc=$?
        else
            "${_eval_cmd[@]}" >>"$_log" 2>&1 || _tool_rc=$?
        fi
        if [[ -f "$_outcomes" ]]
        then
            # swallow-ok: latest/ is a convenience copy; the per-run artefact is the record
            cp "$_outcomes" "$_state/evals/latest/${_safe}.outcomes.json" 2>/dev/null || true
            # swallow-ok: the outcomes/ copy feeds llm_selection_report.py; the per-run artefact is saved
            cp "$_outcomes" "$_state/outcomes/${_safe}.json" 2>/dev/null || true
            _status="evaluated"
            _reason="held-out outcome cases against :${_ep}/v1 (tool rc=${_tool_rc})"
        else
            _status="failed"
            _reason="outcome cases produced no artefact (rc=${_tool_rc}); see $_log"
            _outcomes=""
            _rc=1
        fi
    fi
}

# __model_basalt_eval_contract_workload <workload> <probe> — probe one
# workload LLM_BENCH_CONTRACT_REPEAT times and judge the responses.
# Dynamic scope from __model_basalt_eval_contract: _run_dir, _safe,
# _repeat, _con_mt, _req_timeout, _url, _payload_filter, _tool, _py,
# _log in; _con_files, _con_bad, _notes out.
function __model_basalt_eval_contract_workload() {
    local _work="$1" _probe="$2"
    local _resp_file="$_run_dir/${_safe}.contract.${_work}.responses.jsonl"
    # swallow-ok: an unwritable responses file skips this workload; note says so
    : > "$_resp_file" 2>/dev/null || return 0
    local _got=0 _rep _payload _resp
    for (( _rep=0; _rep < _repeat; _rep++ ))
    do
        # swallow-ok: a payload that cannot be built skips this rep; count is real
        _payload=$(jq -nc --arg p "$_probe" --argjson mt "$_con_mt" "$_payload_filter" 2>/dev/null) || _payload=""
        [[ -n "$_payload" ]] || break
        local -a _curl=(curl -fsS --max-time "$_req_timeout" \
            -H "Content-Type: application/json")
        _curl+=(-d "$_payload" "$_url")
        # swallow-ok: a failed probe request is not counted; _got is the real n
        _resp=$("${_curl[@]}" 2>/dev/null) || _resp=""
        [[ -n "$_resp" ]] || continue
        # swallow-ok: an unwritable responses file loses this sample only
        printf '%s\n' "$_resp" >> "$_resp_file" 2>/dev/null || true
        _got=$(( _got + 1 ))
    done
    if (( _got == 0 ))
    then
        _notes="${_notes:+$_notes; }contract-${_work}: no responses"
        return 0
    fi
    local _checker_out="$_run_dir/${_safe}.contract.${_work}.json"
    local -a _tk=("$_py" "$_tool" --workload "$_work" \
        --repeat "$_got" --json)
    # The checker's rc IS the verdict (0 pass / 1 fail); anything else
    # is a broken checker, and its output is not a verdict.
    local _checker_rc=0
    "${_tk[@]}" < "$_resp_file" > "$_checker_out" 2>>"$_log" \
        || _checker_rc=$?
    (( _checker_rc <= 1 )) || _con_bad=1
    _con_files+=("$_checker_out")
}

# __model_basalt_eval_contract_merge — merge the per-workload verdicts
# and promote to evals/latest/ only on a COMPLETE contract, same rule
# as the GGUF phase: both workloads judged, no broken checker, merge
# rc 0.  A partial verdict stays per-run and never overwrites the last
# complete one.  Dynamic scope: _run_dir, _safe, _state, _serving,
# _file, _py, _log, _con_files, _con_bad, _notes in; _contract,
# _contract_note out.
function __model_basalt_eval_contract_merge() {
    local _con_json="$_run_dir/${_safe}.contract.json" _merge_rc=0
    local _served="${_serving:-${_file##*/}}"
    "$_py" - "$_run_dir" "$_safe" "$_served" "${_con_files[@]}" <<'PYEOF' > "$_con_json" 2>>"$_log"
import json, os, sys
d, safe, model = sys.argv[1], sys.argv[2], sys.argv[3]
out = {"model": model, "policy": "strict"}
bad = False
for path in sys.argv[4:]:
    workload = os.path.basename(path).rsplit(".", 2)[-2]
    try:
        with open(path, encoding="utf-8") as handle:
            out[workload] = json.load(handle)
    except Exception as exc:  # a missing verdict is recorded, and gates latest/
        out[workload] = {"error": str(exc)}
        bad = True
print(json.dumps(out))
sys.exit(1 if bad else 0)
PYEOF
    _merge_rc=$?
    if [[ "$_merge_rc" -eq 0 && "$_con_bad" -eq 0 \
        && ${#_con_files[@]} -eq 2 && -s "$_con_json" ]]
    then
        _contract="$_state/evals/latest/${_safe}.contract.json"
        # swallow-ok: latest/ is a convenience copy; per-run artefact is the record
        cp "$_con_json" "$_contract" 2>/dev/null || _contract=""
        [[ -n "$_contract" ]] \
            || _contract_note="partial: latest/ copy failed; per-run $_con_json"
    else
        _contract_note="partial: ${#_con_files[@]}/2 workloads, merge rc=${_merge_rc}"
        _contract_note+="; latest/ not updated; per-run $_con_json"
        [[ -n "$_notes" ]] && _contract_note+="; $_notes"
    fi
}

# __model_basalt_eval_contract — run the task-quality contract probes
# against the serving Basalt lane, mirroring the GGUF phase
# (__bench_eval_contract in 11g) probe for probe: PROMPTS_LEGAL[1] and
# PROMPTS_AGENTIC[0], LLM_BENCH_CONTRACT_REPEAT (default 3) each at
# temperature 0 with the same 4096-token budget, judged by the same
# tools/llm_task_quality.py strict checker.  The pack lane serves the
# same OpenAI surface and the same no-model-field payload shape its
# own smoke uses, so no probe is softened for Basalt.  Dynamic scope
# from __model_basalt_eval: _num, _file, _state, _safe, _serving,
# _run_dir in; _contract (promoted latest/ path, or empty) and
# _contract_note out.  A contract failure never fails the eval by
# itself, exactly as on the GGUF path: it lands in the note/report.
function __model_basalt_eval_contract() {
    _contract=""
    _contract_note=""
    if [[ "${LLM_BENCH_SKIP_CONTRACT:-0}" == "1" ]]
    then
        _contract_note="skipped: LLM_BENCH_SKIP_CONTRACT=1"
        return 0
    fi
    # prompt-sets.sh is a standalone library, not an interactive module —
    # load it on demand through the shared helper, same guard as 11g.
    if ! type -t __prompt_set_revision >/dev/null
    then
        __tac_source_submodules "${TACTICAL_REPO_ROOT:-.}/scripts" \
            "llm-model" prompt-sets || true # swallow-ok: missing prompt-sets degrades to a named note
    fi
    local _repo="${TACTICAL_REPO_ROOT:-}"
    if [[ -z "$_repo" ]]
    then
        local _src
        _src="$(readlink -f "${BASH_SOURCE[0]}")"
        _repo="${_src%/*}/.."
    fi
    local _tool="$_repo/tools/llm_task_quality.py"
    [[ -n "${_run_dir:-}" ]] \
        || _run_dir="$_state/evals/$(date +%Y%m%d_%H%M%S)-basalt-${_num}"
    if [[ ! -f "$_tool" ]] || ! mkdir -p "$_run_dir" \
        "$_state/evals/latest" 2>/dev/null # swallow-ok: mkdir failure named by note below
    then
        _contract_note="not_evaluated: contract tool or artefact dir unavailable ($_tool)"
        return 0
    fi
    # swallow-ok: command -v probe; absence is named in the note below
    if ! command -v jq >/dev/null 2>&1
    then
        # Named, not silent: without jq every payload build fails and
        # the axis would read as unanswered probes, not a missing tool.
        _contract_note="not_evaluated: jq unavailable on PATH (probe payloads cannot be built)"
        return 0
    fi
    local _log="$_run_dir/${_safe}.eval.log"
    local _py
    _py="$(__model_basalt_eval_python)"
    local _repeat="${LLM_BENCH_CONTRACT_REPEAT:-3}"
    [[ "$_repeat" =~ ^[0-9]+$ ]] || _repeat=3
    (( _repeat < 1 )) && _repeat=1
    # 4096, not 1024: the same budget the GGUF contract phase uses, for
    # the same measured reason (11g v36) — a thinking model spends 1024
    # inside reasoning_content and the column reports the budget.
    local _con_mt="${LLM_BENCH_CONTRACT_MAX_TOKENS:-4096}"
    [[ "$_con_mt" =~ ^[0-9]+$ ]] && (( _con_mt >= 1 )) || _con_mt=4096
    local _req_timeout="${LLM_BENCH_EVAL_REQUEST_TIMEOUT:-300}"
    [[ "$_req_timeout" =~ ^[0-9]+$ ]] || _req_timeout=300
    local _ep="${_eval_port:-${BASALT_PORT:-18095}}"
    local _url="http://127.0.0.1:${_ep}/v1/chat/completions"
    local _payload_filter='{messages:[{role:"user",content:$p}],max_tokens:$mt,temperature:0}'
    local _con_bad=0 _notes=""
    local -a _con_files=()
    [[ -n "${PROMPTS_LEGAL[1]:-}" ]] \
        && __model_basalt_eval_contract_workload legal "${PROMPTS_LEGAL[1]}"
    [[ -n "${PROMPTS_AGENTIC[0]:-}" ]] \
        && __model_basalt_eval_contract_workload agentic "${PROMPTS_AGENTIC[0]}"
    if (( ${#_con_files[@]} == 0 ))
    then
        _contract_note="not_evaluated: ${_notes:-contract produced no verdicts}"
        return 0
    fi
    __model_basalt_eval_contract_merge
}

# __model_basalt_eval_restore — stop a lane this eval started and put
# the previously active model back.  Dynamic scope from
# __model_basalt_eval: _started, _prior_active, _file in; _reason, _rc out.
function __model_basalt_eval_restore() {
# Restore exactly what this eval displaced — and only that.  A lane
# already serving the pack before the eval is not ours to stop.
if (( _started == 1 ))
then
    __model_stop_basalt_if_active >/dev/null
    if [[ -n "$_prior_active" && "$_prior_active" != "$_file" ]]
    then
        local _prior_num=""
        # swallow-ok: an unregistered prior model cannot be restored by row; named below
        _prior_num=$(__llm_registry_row_for_file "$_prior_active" 2>/dev/null || true)
        if [[ -z "$_prior_num" ]] || ! __model_use "$_prior_num"
        then
            _reason="${_reason:+$_reason; }prior active model $_prior_active was NOT restored"
            _rc=1
        fi
    fi
fi
}


# __model_basalt_eval_axes — run the outcomes and contract axes, each
# skippable independently (LLM_BENCH_SKIP_OUTCOMES=1 is the
# contract-only run; both set is a named skip, not an evaluation).
# Dynamic scope from __model_basalt_eval: _status, _reason, _contract,
# _contract_note in/out.
function __model_basalt_eval_axes() {
    if [[ "${LLM_BENCH_SKIP_OUTCOMES:-0}" == "1" \
        && "${LLM_BENCH_SKIP_CONTRACT:-0}" == "1" ]]
    then
        _status="skipped_axes_disabled"
        _reason="LLM_BENCH_SKIP_OUTCOMES=1 and LLM_BENCH_SKIP_CONTRACT=1"
        _contract_note="skipped: LLM_BENCH_SKIP_CONTRACT=1"
        return 0
    fi
    if [[ "${LLM_BENCH_SKIP_OUTCOMES:-0}" == "1" ]]
    then
        _status="evaluated"
        _reason="outcomes skipped: LLM_BENCH_SKIP_OUTCOMES=1"
    else
        __model_basalt_eval_outcomes
    fi
    __model_basalt_eval_contract
    if [[ -n "$_contract" ]]
    then
        _reason="${_reason:+$_reason; }contract probes against :${BASALT_PORT:-18095}/v1"
        [[ "$_status" == "failed" ]] || _status="evaluated"
    elif [[ -n "$_contract_note" ]]
    then
        _reason="${_reason:+$_reason; }$_contract_note"
    fi
}

# __model_basalt_eval <num> — capability-evaluate a .basalt row.
#
# The GGUF eval harness launches llama.cpp, which cannot read a pack, so
# this used to refuse loudly.  The pack's own lane serves an OpenAI
# surface, and capability is a property of the served model, not of the
# launcher: serve the row through the existing lane path (or reuse the
# lane already serving it), verify the serving identity, then run the
# same held-out outcome cases the GGUF eval runs, writing the same
# artefacts (evals/latest/<safe>.outcomes.json + outcomes/) so model
# list/info/report read a Basalt rating exactly like a GGUF one, and
# the contract axis runs the same probes/checker/latest gating as the
# GGUF phase (__model_basalt_eval_contract).  Perf is not re-measured
# here — the Basalt autotune record is its speed figure — and that
# skip is named in the structured capability report every run leaves
# behind.  Outcomes and contract skip independently:
# LLM_BENCH_SKIP_OUTCOMES=1 is the contract-only run.
#
# Spark-only fail-soft: an unsupported host, a missing pack/binary, or a
# lane that cannot start is a SKIPPED report (rc 0), never a loud
# refusal that kills a mixed GGUF+Basalt eval.  A supported host whose
# eval actually runs and fails (identity mismatch, no artefact) is rc 1.
# A lane this eval started is stopped afterwards and the previously
# active model restored; a lane already serving the pack is left alone.
function __model_basalt_eval() {
    local _num="${1:-}"
    [[ "$_num" =~ ^[0-9]+$ ]] || return 1
    local _row=""
    _row=$(awk -F'|' -v n="$_num" '$1 == n {print; exit}' "$LLM_REGISTRY")
    [[ -n "$_row" ]] || return 1
    local _name _file _ctx _backend
    IFS='|' read -r _ _name _file _ _ _ _ _ _ctx _ _ _ _ _ _backend _ <<< "$_row"
    __model_is_basalt_row "$_backend" "$_file" || return 1
    local _kv
    _kv="$(__model_basalt_row_kv "$_file")"
    local _state="${LLM_STATE_DIR:-$HOME/.llm}"
    local _safe="${_file//[^A-Za-z0-9._-]/_}"
    local _status="" _reason="" _serving="" _identity=unknown
    local _serving_ctx="" _outcomes="" _rc=0
    local _contract="" _contract_note="" _run_dir=""
    local _prior_active=""
    [[ -f "$ACTIVE_LLM_FILE" ]] && _prior_active=$(< "$ACTIVE_LLM_FILE")
    local _was_serving=0 _started=0
    # Reuse a pack already serving this row — lane-started OR the systemd
    # boot lane (llama-basalt-abliterated-chat.service), which writes the
    # active pointer but no lane pid file.  Requiring the pid file here
    # displaced the resident pack and killed its server under a
    # Restart=always unit; the identity check below still gates scoring,
    # and a lane this eval did not start is never stopped by it.
    if [[ "$_prior_active" == "$_file" ]] && __model_basalt_health_ok
    then
        _was_serving=1
    fi
    if ! __model_basalt_host_supported
    then
        _status="skipped_unsupported_host"
        _reason="Basalt packs need the Spark/aarch64 host; this profile is ${TAC_HOST_PROFILE_ID:-unmatched}"
    elif [[ ! -f "$LLAMA_MODEL_DIR/$_file" ]]
    then
        _status="skipped_missing_pack"
        _reason="pack not found: $LLAMA_MODEL_DIR/$_file — run 'model scan'"
    elif [[ ! -x "${BASALT_BIN:-$HOME/basalt/current/bin/basalt}" ]]
    then
        _status="skipped_missing_binary"
        _reason="no Basalt binary at ${BASALT_BIN:-$HOME/basalt/current/bin/basalt} (set BASALT_BIN)"
    else
        if (( _was_serving == 0 ))
        then
            if __model_use "$_num"
            then
                _started=1
            else
                _status="skipped_lane_unavailable"
                _reason="the Basalt lane did not start/load; see $_state/basalt-lane-model-use.log"
            fi
        fi
        if (( _was_serving == 1 || _started == 1 ))
        then
            local _identity_rc=0
            _serving=$(__llm_serving_identity "${BASALT_PORT:-18095}" \
                "$_file") || _identity_rc=$?
            case "$_identity_rc" in
                0) _identity=match ;;
                1) _identity=mismatch ;;
                *) _identity=unknown ;;
            esac
            _serving_ctx="$(__model_basalt_health_ctx)"
            if (( _identity_rc == 1 ))
            then
                _status="failed_identity_mismatch"
                _reason=":${BASALT_PORT:-18095} serves '${_serving}', not $_file — not scoring the wrong model"
                _rc=1
            else
                __model_basalt_eval_axes
            fi
        fi
    fi
    __model_basalt_eval_restore
    local _report=""
    _report=$(__model_basalt_capability_report "$_num" "$_name" "$_file" \
        "$_status" "$_reason" "$_serving" "$_identity" "$_serving_ctx" \
        "$_kv" "$_outcomes" "$_contract" "$_contract_note") || _report=""
    if [[ -z "$_report" ]]
    then
        __tac_info "Eval" \
            "[#${_num} ${_name}: ${_status} — capability report could not be written under $_state/evals/latest]" \
            "$C_Error"
        return 1
    fi
    local _eval_msg="[#${_num} ${_name}: ${_status}"
    [[ -n "$_reason" ]] && _eval_msg+=" — ${_reason}"
    _eval_msg+="; report $_report]"
    if (( _rc == 0 ))
    then
        __tac_info "Eval" "$_eval_msg" "$C_Success"
    else
        __tac_info "Eval" "$_eval_msg" "$C_Error"
    fi
    return "$_rc"
}

# __model_bench_env_save <eval_set_var> <eval_val_var> <only_set_var>
# <only_val_var> — snapshot LLM_BENCH_EVAL / LLM_BENCH_EVAL_ONLY, including
# whether each was set at all, into the caller's named locals (namerefs).
# The bench dispatcher exports these for one run; without the snapshot a
# one-shot --eval-only leaked into every later bench in the shell (P1 fix 6).

# __bench_compare_rows <older.tsv> <newer.tsv> [band%]
# Print a per-model tps delta between two bench TSVs, flagging moves beyond the band.
#
# Why this exists (2026-12-31): the bench writes a fresh TSV per run and nothing joins them,
# so a real regression is invisible unless a human diffs two files by hand.
#
# The join key is NAME **and SIZE**, not name: two builds of one model share a name (the two
# Muse-Glimmer rows differ only by quant, 24.6G vs 32.9G), and joining on name alone matched
# one row's baseline against the other's figure — measured in this function's first run,
# where a 12.60 tps Q8 row was reported as +61% against the Q6 row's 20.30.
__bench_compare_rows() {
    local _older="$1" _newer="$2" _band="${3:-25}"
    [[ "$_band" =~ ^[0-9]+$ ]] && (( _band > 0 )) || _band=25
    if [[ ! -r "$_older" ]]
    then
        __tac_info "Compare" "[cannot read $(_bench_short_path "$_older")]" "$C_Error"
        return 1
    fi
    if [[ ! -r "$_newer" ]]
    then
        __tac_info "Compare" "[cannot read $(_bench_short_path "$_newer")]" "$C_Error"
        return 1
    fi
    awk -F'\t' -v band="$_band" -v C_R="$C_Reset" -v C_E="$C_Error" -v C_D="$C_Dim" '
        # tps is written "<num> tps"; the number is the first token of column 4.
        function num(s,   a) { split(s, a, /[ \t]+/); return (a[1] ~ /^[0-9]+\.[0-9]*$/) ? a[1] + 0 : "" }
        # key joins on NAME AND SIZE: two quant builds share a name (Glimmer 24.6G vs 32.9G).
        function key(name, size) { return name "\t" size }
        NR == FNR {
            if (FNR == 1) next
            v = num($4); k = key($2, $3)
            if (v != "") { old[k] = v; old_order[++n_old] = k } else { gone[k] = 1; old_order[++n_old] = k }
            next
        }
        FNR == 1 { next }
        {
            k = key($2, $3); v = num($4); seen[k] = 1
            label = $2 " (" $3 ")"
            if (v == "") next
            if (!(k in old)) { printf "NEW    %-52s %8s -> %8.2f\n", substr(label,1,52), "-", v; n_new++; next }
            o = old[k]; d = v - o
            pct = (o > 0) ? (d * 100.0 / o) : 0
            mag = (pct < 0 ? -pct : pct)
            mark = (mag >= band) ? "MOVED " : "      "
            dir = (d > 0 ? "up" : (d < 0 ? "down" : "flat"))
            printf "%s %-52s %8.2f -> %8.2f  %+5.1f%%  %s\n", mark, substr(label,1,52), o, v, pct, dir
            if (mag >= band) { if (d < 0) n_down++; else n_up++ }
            matched++
        }
        END {
            for (i = 1; i <= n_old; i++) {
                k = old_order[i]
                if (!(k in seen)) printf "GONE   %-52s %8.2f ->   absent\n", substr(k,1,52), old[k] + 0
            }
            printf "\n%d compared, %d beyond the %d%% band: %d down, %d up, %d new\n", \
                matched + 0, n_down + n_up, band, n_down, n_up, n_new + 0
            if (n_down > 0) printf "REGRESSION: %d model(s) dropped by %d%% or more\n", n_down, band
        }
    ' "$_older" "$_newer"
    # The summary is the report; a caller reads it rather than the awk status.
    return 0
}

# _bench_short_path <path> — the basename, so a long state dir does not wrap a line.
_bench_short_path() { printf '%s' "${1##*/}"; }

# __bench_latest_tsv [n] — the n-th newest bench TSV under LLM_STATE_DIR (1 = newest).
__bench_latest_tsv() {
    local _n="${1:-1}"
    [[ "$_n" =~ ^[0-9]+$ ]] && (( _n >= 1 )) || _n=1
    # A first run has no TSV to find, and the caller reports that as "none found" rather than
    # failing here; the find's own stderr is therefore the expected-shape case, not an error.
    # A comment may not sit inside a `\` continuation, so the swallow and its marker share
    # ONE line; the listing is split so that line stays inside 120 characters.
    local _listing=""
    _listing=$(find "${LLM_STATE_DIR:-$HOME/.llm}" -maxdepth 1 -name 'bench_*.tsv' -type f \
        -printf '%T@ %p\n' 2>/dev/null) || _listing="" # swallow-ok: nothing saved yet; caller names it
    [[ -n "$_listing" ]] || return 0
    printf '%s\n' "$_listing" | sort -rn | sed -n "${_n}p" | cut -d' ' -f2-
}

# __model_bench_check <lock-file> — the `--check` answer: is a bench live, and whose.
# Split from __model_bench_query on 2027-01-01 to keep both functions under the
# 100-line ratchet (§18.3 10.4).  Live-or-not is __bench_lock_is_live, the SAME
# predicate the launch refusal uses, so the two can never disagree.
function __model_bench_check() {
    local _bench_lock="${1:-${LLM_BENCH_LOCK_FILE:-/tmp/llm-bench.lock}}"
    local _bench_owner=""
    # Live-or-not comes from __bench_lock_is_live (11g), the same predicate
    # the launch refusal uses.  A local copy of the flock probe let the
    # two answer differently about the same lock.
    if __bench_lock_is_live "$_bench_lock"
    then
        # `$(<file)`'s fast path needs the substitution to be EXACTLY
        # `< file`.  A trailing redirection turns it into a null command
        # that substitutes EMPTY and exits 0, so `$(<file 2>/dev/null)
        # || fallback` both lost the value and never ran the fallback:
        # measured 2026-12-11, `/tmp/llm-bench.lock` named 304907 while
        # `model bench --check` printed "lock held by PID unknown".  Read
        # the first line and KEEP it even without a trailing newline
        # (read returns 1 at EOF after assigning).
        _bench_owner=""
        # swallow-ok: an unreadable body leaves the value empty, rendered as 'unknown' below
        IFS= read -r _bench_owner < "$_bench_lock" 2>/dev/null
        _bench_owner="${_bench_owner//[[:space:]]/}"
        __tac_info "Bench" "[RUNNING — lock held by PID ${_bench_owner:-unknown}]" "$C_Warning"
        __model_bench_env_restore "$_bench_env_eval_set" \
        "$_bench_env_eval_val" "$_bench_env_only_set" \
        "$_bench_env_only_val"
        return 0
    elif [[ -f "$_bench_lock" ]]
    then
        __tac_info "Bench" "[STALE — lock file exists but no active holder]" "$C_Warning"
        __tac_info "Bench" "[Run 'model bench' to auto-clean and start]" "$C_Dim"
        __model_bench_env_restore "$_bench_env_eval_set" \
        "$_bench_env_eval_val" "$_bench_env_only_set" \
        "$_bench_env_only_val"
        return 0
    fi
    __tac_info "Bench" "[IDLE — no bench running]" "$C_Success"
    __model_bench_env_restore "$_bench_env_eval_set" \
        "$_bench_env_eval_val" "$_bench_env_only_set" \
        "$_bench_env_only_val"
    return 0
}

# __model_bench_query <subcommand> [args...] — the read-only bench subcommands
# (--compare, --check, --status) that answer without measuring.  Lifted out of the
# `bench)` arm on 2027-01-01: adding --status pushed that arm past the 100-line
# ratchet (§18.3 10.4), and these three share one property — no lock, no GPU, no run.
# Returns the arm's own code: 3 from --status means a bench is live.
function __model_bench_query() {
    case "${1:-}" in
        --compare|compare)
            # Read-only: two TSVs and a band, no GPU and no lock.  Defaults to
            # "the previous run vs the newest", the comparison a reader makes by
            # hand after every bench.
            shift
            local _new_tsv="" _old_tsv="" _band=25
            local _cmp_args=("$@") _i
            for _i in "${!_cmp_args[@]}"
            do
                case "${_cmp_args[$_i]}" in
                    --band=*) _band="${_cmp_args[$_i]#*=}" ;;
                    *) if [[ -z "$_new_tsv" ]]; then _new_tsv="${_cmp_args[$_i]}"
                       elif [[ -z "$_old_tsv" ]]; then _old_tsv="${_cmp_args[$_i]}"; fi ;;
                esac
            done
            # ONE argument names the OLDER file: naming the baseline is the common
            # intent, and "compare X" reading as "X vs X" would print an empty diff.
            if [[ -n "$_new_tsv" && -z "$_old_tsv" ]]
            then
                _old_tsv="$_new_tsv"
                _new_tsv="$(__bench_latest_tsv 1)"
            elif [[ -z "$_new_tsv" ]]
            then
                _new_tsv="$(__bench_latest_tsv 1)"
                _old_tsv="$(__bench_latest_tsv 2)"
            fi
            if [[ -z "$_new_tsv" || -z "$_old_tsv" ]]
            then
                __tac_info "Compare" "[need two bench TSVs: only one run is saved, or none]" \
                    "$C_Error"
                __model_bench_env_restore "$_bench_env_eval_set" \
                    "$_bench_env_eval_val" "$_bench_env_only_set" "$_bench_env_only_val"
                return 1
            fi
            # ORDER BY MTIME, not by which slot was filled: the caller may name either
            # file, and a delta with the wrong sign reads as a regression that is really
            # an improvement.  Measured in this subcommand's first run.
            if [[ "$_new_tsv" -ot "$_old_tsv" ]]
            then
                local _cmp_swap="$_new_tsv"
                _new_tsv="$_old_tsv"
                _old_tsv="$_cmp_swap"
            fi
            __tac_info "Compare" \
                "baseline $(_bench_short_path "$_old_tsv") -> $(_bench_short_path "$_new_tsv")" \
                "$C_Text"
            local _cmp_rc=0
            __bench_compare_rows "$_old_tsv" "$_new_tsv" "$_band" || _cmp_rc=$?
            __model_bench_env_restore "$_bench_env_eval_set" \
                "$_bench_env_eval_val" "$_bench_env_only_set" "$_bench_env_only_val"
            return "$_cmp_rc"
            ;;
        --check|check)
            __model_bench_check "${LLM_BENCH_LOCK_FILE:-/tmp/llm-bench.lock}"
            ;;
        --status|status)
            # WHO is running, DOING WHAT — the question --check cannot answer.
            # 2026-12-31: /tmp/llm-bench.lock held a bare PID, so a live
            # speed-only run and a stale marker looked identical on disk and a
            # second launch's "already active" was the only signal.  It was
            # killed.  This reports mode and selectors as well as the owner, and
            # exits 3 while a run is live so a script can branch on it.
            local _st_lock="${LLM_BENCH_LOCK_FILE:-/tmp/llm-bench.lock}"
            local _st_pid=""
            if __bench_lock_is_live "$_st_lock"
            then
                # swallow-ok: an unreadable body leaves the PID empty, shown as 'unknown'
                IFS= read -r _st_pid < "$_st_lock" 2>/dev/null
                _st_pid="${_st_pid//[[:space:]]/}"
                __tac_info "Bench" "[RUNNING — lock held by PID ${_st_pid:-unknown}]" \
                    "$C_Warning"
                if ! __bench_run_record_report "${_st_lock}.run"
                then
                    __tac_info "Bench" \
                        "[No run record — mode unknown (older holder, or one killed mid-write)]" \
                        "$C_Dim"
                fi
                __tac_info "Bench" \
                    "[A second launch is REFUSED, not raced; stop it by its PID: kill ${_st_pid:-<pid>}]" \
                    "$C_Dim"
                __model_bench_env_restore "$_bench_env_eval_set" \
                    "$_bench_env_eval_val" "$_bench_env_only_set" \
                    "$_bench_env_only_val"
                return 3  # 3 = a bench is live; a caller can branch on it
            fi
            if [[ -f "$_st_lock" ]]
            then
                __tac_info "Bench" \
                    "[STALE — lock file exists but no active holder; the next bench reclaims it]" \
                    "$C_Warning"
                __model_bench_env_restore "$_bench_env_eval_set" \
                    "$_bench_env_eval_val" "$_bench_env_only_set" \
                    "$_bench_env_only_val"
                return 0
            fi
            __tac_info "Bench" "[IDLE — no bench running]" "$C_Success"
            __model_bench_env_restore "$_bench_env_eval_set" \
                "$_bench_env_eval_val" "$_bench_env_only_set" \
                "$_bench_env_only_val"
            return 0
            ;;
        *) return 1 ;;
        esac
}

# snapshots the bench's four env vars — value AND whether each was set at all — into the
# caller's named locals (namerefs).  The operator's env is restored on every exit path.
# My compare block was inserted directly above this function and orphaned its comment
# (caught by §18.3 9.5 on 2027-01-01), so the comment is restated here rather than
# assumed present above.
function __model_bench_env_save() {
    local -n _save_eval_set="$1" _save_eval_val="$2"
    local -n _save_only_set="$3" _save_only_val="$4"
    _save_eval_set=0
    _save_eval_val=""
    _save_only_set=0
    _save_only_val=""
    if [[ -v LLM_BENCH_EVAL ]]
    then
        _save_eval_set=1
        _save_eval_val="$LLM_BENCH_EVAL"
    fi
    if [[ -v LLM_BENCH_EVAL_ONLY ]]
    then
        _save_only_set=1
        _save_only_val="$LLM_BENCH_EVAL_ONLY"
    fi
}

# __model_bench_env_restore <eval_set> <eval_val> <only_set> <only_val> —
# put the snapshot back exactly: a variable that was unset is unset again,
# not left exported at the bench run's value.
function __model_bench_env_restore() {
    if (( $1 ))
    then
        export LLM_BENCH_EVAL="$2"
    else
        unset LLM_BENCH_EVAL
    fi
    if (( $3 ))
    then
        export LLM_BENCH_EVAL_ONLY="$4"
    else
        unset LLM_BENCH_EVAL_ONLY
    fi
}

# __model_fermion_eval <num> — run held-out outcomes and legal/agentic contract
# probes against a Fermion .weights row via bin/fermion-lane.sh (FERMION_PORT).
function __model_fermion_eval() {
    local _num="${1:-}"
    [[ "$_num" =~ ^[0-9]+$ ]] || return 1
    local _row=""
    _row=$(awk -F'|' -v n="$_num" '$1 == n {print; exit}' "$LLM_REGISTRY")
    [[ -n "$_row" ]] || return 1
    local _name _file _ctx _backend
    IFS='|' read -r _ _name _file _ _ _ _ _ _ctx _ _ _ _ _ _backend _ <<< "$_row"
    __model_is_fermion_row "$_backend" "$_file" || return 1
    local _state="${LLM_STATE_DIR:-$HOME/.llm}"
    local _safe="${_file//[^A-Za-z0-9._-]/_}"
    local _eval_port="${FERMION_PORT:-18096}" # box-literal-ok: lane default
    local _status="" _reason="" _serving="" _outcomes="" _contract="" _contract_note=""
    local _run_dir _rc=0
    _run_dir="$_state/evals/$(date +%Y%m%d_%H%M%S)-fermion-${_num}"
    local _prior_active="" _was_serving=0 _started=0
    [[ -f "$ACTIVE_LLM_FILE" ]] && _prior_active=$(< "$ACTIVE_LLM_FILE")
    if [[ "$_prior_active" == "$_file" ]] && __model_fermion_health_ok
    then
        _was_serving=1
    fi
    if ! __model_fermion_host_supported || [[ ! -f "$LLAMA_MODEL_DIR/$_file" ]] \
        || [[ ! -x "${FERMION_BIN:-$HOME/fermion-venv/bin/fermion}" ]]
    then
        __tac_info "Fermion" "[eval #${_num} ${_name}: skipped — host/pack/binary unavailable]" "$C_Warning"
        return 0
    fi
    if (( _was_serving == 0 ))
    then
        if __model_use "$_num"
        then
            _started=1
        else
            __tac_info "Fermion" "[eval #${_num} ${_name}: skipped — lane did not start]" "$C_Warning"
            return 0
        fi
    fi
    _serving="${FERMION_MODEL_NAME:-neutrino-2}"
    __model_basalt_eval_axes
    if (( _started == 1 ))
    then
        __model_stop_fermion_if_active >/dev/null
        if [[ -n "$_prior_active" && "$_prior_active" != "$_file" ]]
        then
            local _pnum=""
            # swallow-ok: prior row missing simply leaves default lane restored
            _pnum=$(__llm_registry_row_for_file "$_prior_active" 2>/dev/null || true)
            # swallow-ok: best-effort prior model restore after Fermion eval completes
            [[ -n "$_pnum" ]] && __model_use "$_pnum" >/dev/null 2>&1 || true
        fi
    fi
    __tac_info "Fermion" \
        "[eval #${_num} ${_name}: ${_status:-done} (${_reason:-ok})${_contract_note:+; $_contract_note}]" \
        "$C_Success"
    return "$_rc"
}

# __model_bench_untuned_alt_rows — run autotune for untuned/indicative Basalt
# and Fermion rows (and eval for any missing eval artefacts) at the end of a
# bare `model bench` so non-GGUF rows are not silently left untuned/indicative.
function __model_bench_untuned_alt_rows() {
    [[ -n "${LLM_REGISTRY:-}" && -f "$LLM_REGISTRY" ]] || return 0
    local _rc=0 _state="${LLM_STATE_DIR:-$HOME/.llm}"
    local _num _file _be _tuned _ms _alt_rc _safe _kv
    while IFS='|' read -r _num _file _be _tuned _ms
    do
        [[ -n "$_num" && -n "$_file" ]] || continue
        _safe="${_file//[^A-Za-z0-9._-]/_}"
        if [[ "$_be" == "basalt" || "${_file,,}" == *.basalt ]]
        then
            if [[ "$_tuned" != "yes" || "$_ms" == "indicative" ]]
            then
                _alt_rc=0
                _kv=""
                [[ "$_tuned" == "yes" ]] && _kv="$(__model_basalt_row_kv "$_file")"
                __model_basalt_autotune "$_num" "$_kv" || _alt_rc=$?
                _rc=$(__model_aggregate_rc "$_rc" "$_alt_rc")
            fi
            if [[ "${LLM_BENCH_EVAL:-1}" != "0" ]] \
                && [[ ! -f "$_state/evals/latest/${_safe}.outcomes.json" ]]
            then
                _alt_rc=0
                __model_basalt_eval "$_num" || _alt_rc=$?
                _rc=$(__model_aggregate_rc "$_rc" "$_alt_rc")
            fi
        elif [[ "$_be" == "fermion" || "${_file,,}" == *.weights ]]
        then
            if [[ "$_tuned" != "yes" || "$_ms" == "indicative" ]]
            then
                _alt_rc=0
                _kv=""
                [[ "$_tuned" == "yes" ]] && _kv="$(__model_fermion_row_kv "$_file")"
                __model_fermion_autotune "$_num" "$_kv" || _alt_rc=$?
                _rc=$(__model_aggregate_rc "$_rc" "$_alt_rc")
            fi
            if [[ "${LLM_BENCH_EVAL:-1}" != "0" ]] \
                && [[ ! -f "$_state/evals/latest/${_safe}.outcomes.json" ]]
            then
                _alt_rc=0
                __model_fermion_eval "$_num" || _alt_rc=$?
                _rc=$(__model_aggregate_rc "$_rc" "$_alt_rc")
            fi
        fi
    done < <(awk -F'|' '$1 ~ /^[0-9]+$/ && ($15 == "basalt" || $15 == "fermion" \
        || tolower($3) ~ /\.(basalt|weights)$/) {print $1 "|" $3 "|" $15 "|" $19 "|" $45}' \
        "$LLM_REGISTRY")
    return "$_rc"
}

# __model_eval_rows [MODEL ...] — capability-eval dispatch: GGUF rows via
# the bench eval-only harness, Basalt rows via __model_basalt_eval, each
# named row exactly once, exit codes aggregated (first failure wins; a
# fail-soft Basalt skip is rc 0 and never masks a GGUF failure).  No
# selectors means every row: the GGUF sweep plus every Basalt pack.
function __model_eval_rows() {
    local _rc=0 _brow
    # The eval exports are for this dispatch only; restore the caller's
    # environment (unset state included) on every exit (P1 fix 6).
    local _env_eval_set _env_eval_val _env_only_set _env_only_val
    __model_bench_env_save _env_eval_set _env_eval_val _env_only_set _env_only_val
    export LLM_BENCH_EVAL=1 LLM_BENCH_EVAL_ONLY=1
    if (( $# == 0 ))
    then
        __model_bench || _rc=$?
        while IFS= read -r _brow
        do
            [[ -n "$_brow" ]] || continue
            local _eval_rc=0
            __model_basalt_eval "$_brow" || _eval_rc=$?
            _rc=$(__model_aggregate_rc "$_rc" "$_eval_rc")
        done < <(if [[ -f "$LLM_REGISTRY" ]]; then
            awk -F'|' '$15 == "basalt" || $3 ~ /\.basalt$/ {print $1}' \
                "$LLM_REGISTRY"
        fi)
        local _frow
        while IFS= read -r _frow
        do
            [[ -n "$_frow" ]] || continue
            local _feval_rc=0
            __model_fermion_eval "$_frow" || _feval_rc=$?
            _rc=$(__model_aggregate_rc "$_rc" "$_feval_rc")
        done < <(if [[ -f "$LLM_REGISTRY" ]]; then
            awk -F'|' '$15 == "fermion" || tolower($3) ~ /\.weights$/ {print $1}' \
                "$LLM_REGISTRY"
        fi)
    else
        __model_partition_rows "$@"
        if (( ${#_PART_OTHER[@]} > 0 ))
        then
            __model_bench "${_PART_OTHER[@]}" || _rc=$?
        fi
        for _brow in "${_PART_BASALT[@]}"
        do
            local _eval_rc=0
            __model_basalt_eval "$_brow" || _eval_rc=$?
            _rc=$(__model_aggregate_rc "$_rc" "$_eval_rc")
        done
        local _frow
        for _frow in "${_PART_FERMION[@]}"
        do
            local _feval_rc=0
            __model_fermion_eval "$_frow" || _feval_rc=$?
            _rc=$(__model_aggregate_rc "$_rc" "$_feval_rc")
        done
    fi
    __model_bench_env_restore "$_env_eval_set" "$_env_eval_val" \
        "$_env_only_set" "$_env_only_val"
    return "$_rc"
}

# Scan the active model directory and rebuild or update models.conf.
function __model_scan() {
    # A dry run writes no registry byte, so it must stay runnable while a
    # writer holds the lock — and must not queue behind one either.
    local _scan_arg
    for _scan_arg in "$@"; do
        if [[ "$_scan_arg" == "--dry-run" || "$_scan_arg" == "-n" ]]; then
            __model_scan_locked "$@"
            return $?
        fi
    done
    # An unmounted store is the body's named refusal; locking first would
    # replace that remedy with a lock wait under contention.
    if [[ "${__LLAMA_DRIVE_MOUNTED:-0}" != "1" ]]; then
        __model_scan_locked "$@"
        return $?
    fi
    if ! declare -F __llm_registry_with_lock >/dev/null 2>&1; then
        __tac_info "Registry" \
            "[REFUSING model scan — registry lock helper (11a) is not loaded]" "$C_Error"
        return 3  # 3 = registry lock helper not loaded
    fi
    # The whole scan under the lock: it reads the old registry throughout
    # the walk (prev-row carry), moves shard/archive files, then mv's,
    # remaps, syncs and renumbers.  Locking only the final mv would still
    # let a writer land mid-walk and be silently overwritten by the scan.
    # The cost is named: other writers wait up to
    # LLM_REGISTRY_LOCK_WAIT_SECONDS and then refuse by name.
    __llm_registry_with_lock "$LLM_REGISTRY" __model_scan_locked "$@"
}

# __model_scan_locked — the scan body; caller holds the registry lock, or
# this is a dry run / unmounted refusal that writes nothing.
function __model_scan_locked() {
    local _scan_dry_run=0 _scan_hash_basalt=0
    while (( $# > 0 ))
    do
        case "$1" in
            --dry-run|-n) _scan_dry_run=1; shift ;;
            # Hashing a pack reads all of it (33 GiB for the known one), so it
            # is opt-in; a plain scan records the known/carried hash instead.
            --hash-basalt) _scan_hash_basalt=1; shift ;;
            # 2 = unknown model scan option
            *) __tac_info "Usage" "[model scan [--dry-run] [--hash-basalt]]" "$C_Error"; return 2 ;;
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
    # Per-writer temp (the 11a v23 rule): a shared "${LLM_REGISTRY}.tmp"
    # let a dry run and a real scan interleave each other's half-written
    # registry.  The registry directory is created first so a first scan
    # on a fresh box still lands.
    mkdir -p "$(dirname "$LLM_REGISTRY")" || return 1
    local tmpconf
    tmpconf=$(mktemp "${LLM_REGISTRY}.tmp.XXXXXX") || return 1
    local old_registry_snapshot=""
    if [[ -f "$LLM_REGISTRY" ]]
    then
        old_registry_snapshot=$(mktemp "${LLM_REGISTRY}.oldscan.XXXXXX") || return 1
        # swallow-ok: failure to snapshot old registry cleans up temp file and aborts scan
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
    # Routine skips are counted, not printed: a store holding a HuggingFace snapshot tree
    # carries dozens of tokenizer/floor/draft/projector files, and one line each buried the
    # three models that were actually found.  Warnings (an in-flight file, a split model
    # missing a shard) still print per file — those name an action, not a category.
    local _skip_floor=0 _skip_projector=0 _skip_draft=0 _skip_embedding=0
    local -a _embedding_names=()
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
            ((++_skip_floor))
            continue
        fi

        # A projector is not a model: it rides beside its weights and is passed as
        # --mmproj, so a row for one is a model that can never load.  Checked before the
        # metadata read, because the decision does not need it.
        if __model_is_projector "$fname"
        then
            ((++_skip_projector))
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
            ((++_skip_draft))
            continue
        fi

        # The registry is the CHAT registry. An embedding lane declares its own model in its
        # unit, so a row here is unused — and it is a re-add hazard for the very row Wayne had
        # removed by hand on 2026-11-05 (see the Module Version note).
        if __model_is_embedding "$gguf" "$march"
        then
            ((++_skip_embedding))
            _embedding_names+=("$rel")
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
        local prev_gpu_carve="" prev_moe_placement="" prev_engram="" prev_pack_sha256=""
        local prev_spec_sampling=""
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
            # swallow-ok: missing/unreadable registry entry leaves prev_row empty for fresh scan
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
                IFS='|' read -r _pn _pname _pfile _psize _pqc _parch _pgpu _pgguf _pctx _pthr prev_batch prev_ubatch prev_parallel prev_fit prev_backend prev_mmap prev_flash_attn prev_tps prev_autotuned prev_default prev_active prev_prefill prev_p2_ctx prev_p2_batch prev_p2_ubatch prev_p2_tps prev_p2_prefill prev_spec_type prev_spec_draft_model prev_spec_n_max prev_spec_ngl prev_spec_device prev_spec_accept_len prev_workload prev_ttft prev_bench_ctx prev_bench_max_chunks prev_bench_avg_prompt_tokens prev_repeat_penalty prev_repeat_last_n prev_meas_load prev_meas_n prev_meas_spread prev_meas_drift prev_meas_state prev_ctx_policy prev_llama_build prev_llama_build_prev prev_gpu_carve prev_moe_placement prev_engram prev_pack_sha256 prev_spec_sampling <<< "$prev_row"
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

        # Fresh-row spec discovery: a sibling dflash-*/mtp-* head shipped with
        # the weights is declared on the row at scan, so first activation
        # attaches it instead of silently serving without the draft.
        if [[ -z "${prev_spec_type:-}" ]]
        then
            local _spec_dir="${rel%/*}"; [[ "$_spec_dir" == "$rel" ]] && _spec_dir="."
            local _spec_cand
            for _spec_cand in "$LLAMA_MODEL_DIR/$_spec_dir"/dflash-*.gguf \
                              "$LLAMA_MODEL_DIR/$_spec_dir"/mtp-*.gguf
            do
                [[ -f "$_spec_cand" ]] || continue
                prev_spec_draft_model="${_spec_cand#"$LLAMA_MODEL_DIR"/}"
                case "${_spec_cand##*/}" in
                    dflash-*) prev_spec_type="draft-dflash2"; prev_spec_n_max="15" ;;
                    *) prev_spec_type="draft-mtp" ;;
                esac
                break
            done
        fi
        # Preserve autotuned ctx: use prev_ctx instead of fresh calc when autotuned
        local _final_ctx="$ctx"
        if [[ "$prev_autotuned" == "yes" ]] && [[ -n "${_pctx:-}" ]] && (( _pctx > 0 ))
        then
            _final_ctx="$_pctx"
        fi
        # Repair a ctx stuck at the 4096 floor: an UNTUNED row at 4096 while
        # the header now declares more was capped by the parser (Glimmer's
        # prev gguf_ctx was 0/unknown — context_length sits after the
        # tokenizer arrays — so keying on prev gguf_ctx == 4096 never fired),
        # not measured there.  A tuned row's ctx is a measurement: untouched.
        if [[ "$prev_autotuned" != "yes" && "${_pctx:-}" == "4096" ]] \
           && [[ "$mctx" =~ ^[0-9]+$ ]] && (( mctx > 4096 ))
        then
            _final_ctx="$ctx"
        fi
        # The previous row's NAME wins when there is one.  It is a curation, not a
        # derivation: the GGUF's own `general.name` is junk for Unsloth/HF merges (rows
        # displayed as "Unsloth_Gguf_Swgaw2A2", "Hf Model", "Merged"), so a rescan must not
        # undo a name the operator set.  A genuinely new file still takes the GGUF's name
        # on its first scan, which is what makes the name editable at all.
        local _row_name="${_pname:-${_mname:-$fname}}"
        # An image creator keeps its row (visible, NOTES=image creator)
        # but its engine is ComfyUI, never llama: backend=comfyui is the
        # tag autotune/bench/eval exclusion keys on.
        if __model_is_image_creator "$_row_name" "$rel" "$march"
        then
            prev_backend="comfyui"
            prev_autotuned="no"
            prev_meas_state=""
        fi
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
        _reg_line+="|${prev_meas_load:-}|${prev_meas_n:-}|${prev_meas_spread:-}|${prev_meas_drift:-}|${prev_meas_state:-}|${prev_ctx_policy:-}|${prev_llama_build:-}|${prev_llama_build_prev:-}|${prev_gpu_carve:-}|${prev_moe_placement:-}|${prev_engram:-}|${prev_pack_sha256:-}|${prev_spec_sampling:-}"
        echo "$_reg_line" >> "$tmpconf"

        # Progress: not printing each model individually
    # swallow-ok: an unreadable store is reported by the caller's own mount/store check
    done < <(find -L "$LLAMA_MODEL_DIR" -name '*.gguf' 2>/dev/null | sort)


    # .basalt packs: the same walk, a different engine.  Only on the
    # Spark/aarch64 profile — registering a pack on the Dell would offer a
    # model that box can never load, so there it is counted as skipped, by
    # name, and no row is written.  No 300 MB floor and no GGUF metadata
    # read: a .basalt file IS the pack, and its header is Basalt's own.
    local _skip_basalt_host=0 _basalt_found=0 _basalt_registered=0 _skip_basalt_other=0
    local _pack _prel _pfname
    while IFS= read -r _pack
    do
        [[ -f "$_pack" ]] || continue
        ((++_basalt_found))
        _prel="${_pack#"$LLAMA_MODEL_DIR"/}"
        _pfname="${_prel##*/}"
        if ! __model_basalt_host_supported
        then
            ((++_skip_basalt_host))
            continue
        fi
        if __model_in_flight "$_pack"
        then
            __tac_info "Skipping" "possibly in-flight $_prel (mtime inside LLM_SCAN_WRITE_GUARD_SEC)" "$C_Warning"
            continue
        fi
        if [[ "$_prel" == */* && -e "$LLAMA_MODEL_DIR/$_pfname" ]]
        then
            ((++_skip_basalt_other))
            __tac_info "Skipping" "nested duplicate pack $_prel — flat copy at store root registers" "$C_Dim"
            continue
        fi
        local _pbytes
        _pbytes=$(__model_scan_row_bytes "$LLAMA_MODEL_DIR" "$_prel")
        if [[ -z "$_pbytes" ]] || (( _pbytes <= 0 ))
        then
            ((++_skip_basalt_other))
            __tac_info "Skipping" "pack $_prel — size unreadable or zero" "$C_Warning"
            continue
        fi
        local _psize_gb
        _psize_gb=$(awk "BEGIN{printf \"%.1f\", $_pbytes/1024/1024/1024}")
        # Previous row, by file identity: name/default/active/ctx/hash carry.
        local _pprev="" _pp_name="" _pp_ctx="" _pp_default="no" _pp_active="no" _pp_sha=""
        if [[ -f "$LLM_REGISTRY" ]]
        then
            # swallow-ok: no previous row leaves the defaults above, i.e. a new pack
            _pprev=$(awk -F'|' -v f="$_prel" '$3 == f {print; exit}' "$LLM_REGISTRY" 2>/dev/null || true)
        fi
        if [[ -n "$_pprev" ]]
        then
            local _pp_rest=""
            IFS='|' read -r _pp_num _pp_name _pp_file _pp_size _pp_qc _pp_arch _pp_gpu \
                _pp_gguf _pp_ctx _pp_thr _pp_b _pp_ub _pp_par _pp_fit _pp_be _pp_mm _pp_fa \
                _pp_tps _pp_auto _pp_default _pp_active _pp_rest <<< "$_pprev"
            # pack_sha256 is col 52; a pre-v206 row simply has no field there.
            _pp_sha=$(awk -F'|' '{print $52}' <<< "$_pprev")
        fi
        local _psha="$_pp_sha"
        if (( _scan_hash_basalt == 1 ))
        then
            # swallow-ok: an unreadable pack records no hash rather than a wrong one
            _psha=$(sha256sum -- "$_pack" 2>/dev/null | cut -d' ' -f1)
        elif [[ -z "$_psha" ]]
        then
            _psha=$(__model_basalt_known_sha256 "$_pfname" "$_psize_gb")
        fi
        local _pquant="basalt"
        [[ "${_pfname^^}" == *NVFP4* ]] && _pquant="NVFP4"
        local _pctx="${_pp_ctx:-32768}"
        [[ "$_pctx" =~ ^[0-9]+$ ]] && (( _pctx > 0 )) || _pctx=32768
        ((++num))
        # Columns llama.cpp owns (threads/batch/spec/meas/engram...) stay
        # empty or zero: a Basalt row must never read as a tuned GGUF row.
        # backend=basalt is the engine tag every consumer keys on.
        # Built as an array so the column count is countable: 1-10 identity,
        # 11-21 launch, 22-38 prefill/spec/workload (empty), 39-40 sampler,
        # 41-51 measurement/engram (empty), 52 pack_sha256, 53 spec sampling (empty).
        local -a _pf=(
            "$num" "${_pp_name:-${_pfname%.basalt}}" "$_prel" "${_psize_gb}G"
            "${_pquant}/int8/int8" "basalt" "999" "" "$_pctx" "0"
            "0" "0" "1" "0" "basalt" "auto" "on" "0" "no"
            "${_pp_default:-no}" "${_pp_active:-no}"
            "" "" "" "" "" "" "" "" "" "" "" "" "" "" "" "" ""
            "1.1" "256"
            "" "" "" "" "" "" "" "" "" "" ""
            "$_psha" ""
        )
        local _pline
        _pline=$(IFS='|'; printf '%s' "${_pf[*]}")
        echo "$_pline" >> "$tmpconf"
        ((++_basalt_registered))
    # swallow-ok: an unreadable store is reported by the caller's own mount/store check
    done < <(find -L "$LLAMA_MODEL_DIR" -name '*.basalt' 2>/dev/null | sort)
    if (( _skip_basalt_host > 0 ))
    then
        __tac_info "Skipped" \
            "${_skip_basalt_host} .basalt pack(s) — needs Spark/aarch64, not ${TAC_HOST_PROFILE_ID:-unmatched}" \
            "$C_Dim"
    fi
    if (( _basalt_found > 0 ))
    then
        local _basalt_msg="${_basalt_registered} pack(s) registered as engine=basalt rows"
        _basalt_msg+=" (${_basalt_found} found, ${_skip_basalt_host} host-skipped,"
        _basalt_msg+=" ${_skip_basalt_other} other-skipped)"
        __tac_info "Basalt" "$_basalt_msg" "$C_Dim"
    fi

    # Fermion .weights packs (e.g. Neutrino-2): registered on FERMION_ENABLE=1
    # hosts when sibling config.json names library_name=fermion or filename
    # matches *neutrino*.  Unknown .weights stay unregistered for notices.
    local _skip_fermion_host=0 _fermion_found=0 _fermion_registered=0 _skip_fermion_draft=0
    local _fw _frel _ffname _fdir _fcfg
    while IFS= read -r _fw
    do
        [[ -f "$_fw" ]] || continue
        _frel="${_fw#"$LLAMA_MODEL_DIR"/}"
        _ffname="${_frel##*/}"
        _fdir="$(dirname "$_fw")"
        _fcfg="$_fdir/config.json"
        if __model_is_fermion_draft_weights "$_frel"
        then
            ((++_skip_fermion_draft))
            continue
        fi
        if [[ "${_frel,,}" != *neutrino* ]] \
            && ! { [[ -f "$_fcfg" ]] && grep -q '"library_name"[[:space:]]*:[[:space:]]*"fermion"' "$_fcfg"; }
        then
            continue
        fi
        ((++_fermion_found))
        if ! __model_fermion_host_supported
        then
            ((++_skip_fermion_host))
            continue
        fi
        if __model_in_flight "$_fw"
        then
            __tac_info "Skipping" "possibly in-flight $_frel (mtime inside LLM_SCAN_WRITE_GUARD_SEC)" "$C_Warning"
            continue
        fi
        local _fbytes
        _fbytes=$(__model_scan_row_bytes "$LLAMA_MODEL_DIR" "$_frel")
        [[ -n "$_fbytes" ]] && (( _fbytes > 0 )) || continue
        local _fsize_gb
        _fsize_gb=$(awk "BEGIN{printf \"%.1f\", $_fbytes/1024/1024/1024}")
        local _farch="neutrino2" _fmax_ctx="131072" _fdef_name=""
        if [[ -f "$_fcfg" ]]
        then
            local _cfg_arch _cfg_ctx
            _cfg_arch=$(sed -n 's/.*"model_type"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$_fcfg" | head -n 1)
            _cfg_ctx=$(sed -n 's/.*"max_position_embeddings"[[:space:]]*:[[:space:]]*\([0-9]*\).*/\1/p' \
                "$_fcfg" | head -n 1)
            [[ -n "$_cfg_arch" ]] && _farch="$_cfg_arch"
            [[ "$_cfg_ctx" =~ ^[0-9]+$ ]] && _fmax_ctx="$_cfg_ctx"
        fi
        _fdef_name="$(basename "$_fdir")"
        [[ "$_fdef_name" == "$(basename "$LLAMA_MODEL_DIR")" ]] && _fdef_name="${_ffname%.weights}"
        local _fprev="" _fp_name="" _fp_ctx="" _fp_default="no" _fp_active="no"
        if [[ -f "$LLM_REGISTRY" ]]
        then
            # swallow-ok: no previous row leaves defaults for a newly scanned pack
            _fprev=$(awk -F'|' -v f="$_frel" '$3 == f {print; exit}' "$LLM_REGISTRY" 2>/dev/null || true)
        fi
        if [[ -n "$_fprev" ]]
        then
            local _fp_rest=""
            IFS='|' read -r _ _fp_name _ _ _ _ _ _ _fp_ctx _ _ _ _ _ _ _ _ _ _ \
                _fp_default _fp_active _fp_rest <<< "$_fprev"
        fi
        local _fctx="${_fp_ctx:-32768}"
        [[ "$_fctx" =~ ^[0-9]+$ ]] && (( _fctx > 0 )) || _fctx=32768
        ((++num))
        local -a _ff=(
            "$num" "${_fp_name:-$_fdef_name}" "$_frel" "${_fsize_gb}G"
            "fermion/auto/auto" "$_farch" "999" "$_fmax_ctx" "$_fctx" "0"
            "0" "0" "1" "0" "fermion" "auto" "on" "0" "no"
            "${_fp_default:-no}" "${_fp_active:-no}"
            "" "" "" "" "" "" "" "" "" "" "" "" "" "" "" "" ""
            "1.1" "256"
            "" "" "" "" "" "" "" "" "" "" ""
            "" ""
        )
        local _fline
        _fline=$(IFS='|'; printf '%s' "${_ff[*]}")
        echo "$_fline" >> "$tmpconf"
        ((++_fermion_registered))
    done < <(find -L "$LLAMA_MODEL_DIR" \
        \( -name '.cache' -o -name 'blobs' -o -name 'backups' -o -name 'xet' \
           -o -name '.locks' -o -name 'models--*' \) -prune \
        -o -type f -name '*.weights' -print 2>/dev/null | sort) # swallow-ok: unreadable store dirs skipped
    if (( _skip_fermion_host > 0 ))
    then
        __tac_info "Skipped" \
            "${_skip_fermion_host} Fermion .weights pack(s) — FERMION_ENABLE=0 on ${TAC_HOST_PROFILE_ID:-unmatched}" \
            "$C_Dim"
    fi
    if (( _fermion_found > 0 || _skip_fermion_draft > 0 ))
    then
        local _fermion_msg="${_fermion_registered} pack(s) registered as engine=fermion rows"
        _fermion_msg+=" (${_fermion_found} found, ${_skip_fermion_host} host-skipped,"
        _fermion_msg+=" ${_skip_fermion_draft} draft-skipped)"
        __tac_info "Fermion" "$_fermion_msg" "$C_Dim"
    fi

    local _skip_total=$(( _skip_floor + _skip_projector + _skip_draft + _skip_embedding ))
    if (( _skip_total > 0 ))
    then
        local _skip_msg="" _skip_s
        (( _skip_floor > 0 )) && _skip_msg+="${_skip_floor} under the 300 MB floor, "
        _skip_s="s"; (( _skip_projector == 1 )) && _skip_s=""
        (( _skip_projector > 0 )) && _skip_msg+="${_skip_projector} projector${_skip_s}, "
        _skip_s="s"; (( _skip_draft == 1 )) && _skip_s=""
        (( _skip_draft > 0 )) && _skip_msg+="${_skip_draft} draft head${_skip_s}, "
        (( _skip_embedding > 0 )) && _skip_msg+="${_skip_embedding} embedding${_skip_s}, "
        __tac_info "Skipped" "${_skip_total} non-model files — ${_skip_msg%, }" "$C_Dim"
    fi
    # Named, not just counted: an embedding model and a proprietary
    # .weights pack in the store are models Wayne put there, and a
    # bare count reads as "scan cannot see them". Still no row for
    # either (embedding by Wayne's 2026-11-05 ruling; .weights has
    # no Fermion lane wired yet), so registry counts/consumers are unchanged.
    local _emb_name
    for _emb_name in "${_embedding_names[@]}"
    do
        __tac_info "Embedding" \
            "[${_emb_name} — not a chat row; its lane declares it separately, not in registry]" \
            "$C_Dim"
    done
    local _weights_path _weights_rel
    while IFS= read -r _weights_path
    do
        [[ -f "$_weights_path" ]] || continue
        _weights_rel="${_weights_path#"$LLAMA_MODEL_DIR"/}"
        __model_is_fermion_draft_weights "$_weights_rel" && continue
        if [[ -f "$tmpconf" ]] && grep -Fq "|${_weights_rel}|" "$tmpconf"
        then
            continue
        fi
        if [[ "${_weights_rel,,}" == *neutrino* ]]
        then
            local _wmsg="[${_weights_rel} — Neutrino/Fermion .weights"
            _wmsg+=" (enable FERMION_ENABLE=1 and run 'model scan'); not in registry]"
            __tac_info "Unsupported" "$_wmsg" "$C_Warning"
        else
            local _uwmsg="[${_weights_rel} — proprietary .weights format,"
            _uwmsg+=" no llama/ComfyUI/Fermion lane; not in registry]"
            __tac_info "Unsupported" "$_uwmsg" "$C_Warning"
        fi
    done < <(find -L "$LLAMA_MODEL_DIR" \
        \( -name '.cache' -o -name 'blobs' -o -name 'backups' -o -name 'xet' \
           -o -name '.locks' -o -name 'models--*' \) -prune \
        -o -type f -name '*.weights' -print 2>/dev/null | sort) # swallow-ok: unreadable store entries are not named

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
        # swallow-ok: absent/unreadable ACTIVE_LLM_FILE means no active model skips archive guard
        active_file=$(cat "$ACTIVE_LLM_FILE" 2>/dev/null)
        local archived=0
        local to_archive=()
        local _qnum _qname _qfile _qsize _qqcache _qarch _qgpu _qgguf _qctx _qthr _qb _qub _qp _qfit _qbe _qmm _qfa _qtps _qautotuned _qdefault _qactive
        while IFS='|' read -r _qnum _qname _qfile _qsize _qqcache _qarch _qgpu _qgguf _qctx _qthr _qb _qub _qp _qfit _qbe _qmm _qfa _qtps _qautotuned _qdefault _qactive
        do
            [[ "$_qnum" == "#"* || -z "$_qname" ]] && continue
            [[ "$_qfile" == "$active_file" ]] && continue
            # A .basalt or .weights pack is not a GGUF quant: the guide rates GGUF filenames.
            [[ "$_qbe" == "basalt" || "${_qfile,,}" == *.basalt ]] && continue
            [[ "$_qbe" == "fermion" || "${_qfile,,}" == *.weights ]] && continue
            [[ "$_qbe" == "comfyui" ]] && continue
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
            local clean_tmp
            clean_tmp=$(mktemp "${LLM_REGISTRY}.renum.XXXXXX") || clean_tmp=""
            local new_num=0
            if [[ -z "$clean_tmp" ]]
            then
                __tac_info "Registry" \
                    "[Refusing to renumber — cannot create a temp file beside $LLM_REGISTRY]" "$C_Error"
                return 1
            fi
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

    # The scan summary already named embedding/unsupported files;
    # the closing list must not repeat them in its footer.
    local _model_list_suppress_notices=1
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
    local remaining _renum_rc=0
    remaining=$(__renumber_registry "$num") || _renum_rc=$?
    if (( _renum_rc != 0 ))
    then
        __tac_info "Duplicate" \
            "[#${num} files deleted but RENUMBER FAILED (rc ${_renum_rc}) - row not removed]" \
            "$C_Error"
        return 1
    fi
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
        $1 ~ /^[0-9]+$/ && $4 != "" && $15 != "basalt" { count[$4]++; rows[$4] = rows[$4] $1 "|" $3 "\n" }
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
# __model_launch_reasoning_flags <registry file value> <arch> — bounded thinking
# budget for hybrid-thinking models (e.g. qwen4exp), one argv word per line.
# Defaults to --reasoning-budget 96 for qwen4* unless LLAMA_REASONING_BUDGET is
# set (integer >= -1, or "off" to omit the flag).
# ---------------------------------------------------------------------------
function __model_launch_reasoning_flags() {
    local _row_file="${1:-}" _row_arch="${2:-}" _budget="${LLAMA_REASONING_BUDGET:-}"
    if [[ -z "$_budget" ]]
    then
        if [[ "${_row_arch,,}" == qwen4* || "${_row_file,,}" == *qwen4* ]]
        then
            _budget="96"
        fi
    fi
    [[ -z "$_budget" || "$_budget" == "off" ]] && return 0
    if [[ "$_budget" =~ ^(-1|[0-9]+)$ ]]
    then
        printf '%s\n' "--reasoning-budget" "$_budget"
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
    if (( _v == 0 ))
    then
        printf '%s\n' "-"
    elif (( _v >= 1048576 ))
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
# __model_list_eval_cell <registry-file> — capability cell for `model list`:
# ` <pct>% <ok>/<cases>[(<inv> inv[, <abs> abs])][ · contract <pass>/<n>]`
# (% and correct/total padded to fixed widths so they align down the column;
# __model_list splits the contract part into its own column), or `-` when
# neither outcomes nor contract artefacts exist.
# @returns 0 always.
# ---------------------------------------------------------------------------
# __model_list_code_short <code> — the display name for a dominant verdict code.
# The codes are the checkers' own words; shorten only the ones that would push the
# cell past the table's width, and keep the mapping in ONE place so the EVAL and
# CONTRACT cells cannot drift apart.  Empty for `ok`/unknown: a passing code is
# not named beside a ratio that already says it.
function __model_list_code_short() {
    local _c="${1:-}" _s
    case "$_c" in
        "" | ok) printf '%s\n' ""; return 0 ;;
        outcome-invalid-*) _s="${_c#outcome-invalid-}" ;;
        outcome-*) _s="${_c#outcome-}" ;;
        *) _s="$_c" ;;
    esac
    case "$_s" in
        reasoning-truncated) _s="reasoning-trunc" ;;
        truncated) _s="trunc" ;;
        wrong-shape) _s="shape" ;;
        raw-syntax) _s="syntax" ;;
        fenced-json) _s="fenced" ;;
        fenced-json-prose) _s="fenced-prose" ;;
        *) : ;;
    esac
    printf '%s\n' "$_s"
}

# __model_list_eval_cell <file> — the EVAL and CONTRACT cell text for one row,
# from its outcomes/contract artefacts; '-' for a check that never ran.
function __model_list_eval_cell() {
    local _file="${1:-}" _out_p="" _con_p="" _out_s="" _con_s=""
    _out_p=$(__model_eval_artefact_path "$_file" outcomes)
    _con_p=$(__model_eval_artefact_path "$_file" contract)
    if [[ -n "$_out_p" && -f "$_out_p" ]]
    then
        local _out_filter _out_row
        # The dominant non-answer code travels with the count: three different
        # defects (answered in prose with no marker, cut off at the token budget,
        # echoed the prompt) all read "13 inv" without it, and only one of them is
        # about the model's ability.  `ok`, `wrong-answer` and `abstain-lexical`
        # are excluded because they are scored as their own outcomes, not invalid.
        _out_filter='[(.summary.accuracy // "-"), (.summary.counts.correct // "-"), '
        _out_filter+='(.summary.counts.abstain // 0), (.summary.counts.invalid // 0), '
        _out_filter+='(.summary.cases // "-"), '
        _out_filter+='((.summary.invalid_subcodes // {}) | to_entries | map(.value) | add // 0), '
        _out_filter+='((.summary.code_counts // {}) | to_entries '
        _out_filter+='| map(select(.key != "ok" and .key != "wrong-answer" and .key != "abstain-lexical")) '
        _out_filter+='| sort_by(-.value) | (.[0] // {}) | .key // ""), '
        _out_filter+='((.summary.code_counts // {}) | to_entries '
        _out_filter+='| map(select(.key != "ok" and .key != "wrong-answer" and .key != "abstain-lexical")) '
        _out_filter+='| sort_by(-.value) | (.[0] // {}) | .value // 0)] | @tsv'
        # swallow-ok: an unreadable outcomes artefact omits outcome rating in model list
        _out_row=$(jq -r "$_out_filter" "$_out_p" 2>/dev/null) || _out_row=""
        if [[ -n "$_out_row" ]]
        then
            local _acc _ok _abs _inv _cases _inv_sub _dom_code _dom_n
            IFS=$'\t' read -r _acc _ok _abs _inv _cases _inv_sub _dom_code _dom_n <<< "$_out_row"
            if [[ "$_acc" =~ ^[0-9]+([.][0-9]+)?$ ]]
            then
                local _pct
                _pct=$(awk -v a="$_acc" 'BEGIN{printf "%3d%%", a*100+0.5}')
                if [[ "$_ok" =~ ^[0-9]+$ && "$_cases" =~ ^[0-9]+$ ]]
                then
                    printf -v _out_s '%s %5s' "$_pct" "${_ok}/${_cases}"
                else
                    _out_s="$_pct"
                fi
                # inv/abs are the exceptions, so they sit in parentheses after
                # the score and only when above zero; echo/repetition is a
                # sub-code of invalid (diagnostic; the invalid total stands).
                local -a _flags=()
                if [[ "$_inv" =~ ^[0-9]+$ ]] && (( _inv > 0 ))
                then
                    # Name the dominant non-answer code beside the count: "13 inv"
                    # alone reads as thirteen failures of ability, while "13 inv:
                    # 10 no-marker" says the answers arrived in prose the case set
                    # does not accept (measured 2026-12-28 on Qwen4-9B).
                    local _dom_short
                    _dom_short=$(__model_list_code_short "${_dom_code:-}")
                    if [[ -n "$_dom_short" && "$_dom_n" =~ ^[0-9]+$ ]] && (( _dom_n > 0 ))
                    then _flags+=("${_inv} inv: ${_dom_n} ${_dom_short}")
                    else _flags+=("${_inv} inv")
                    fi
                fi
                [[ "$_abs" =~ ^[0-9]+$ ]] && (( _abs > 0 )) && _flags+=("${_abs} abs")
                if (( ${#_flags[@]} > 0 ))
                then
                    local _flag_str
                    printf -v _flag_str '%s, ' "${_flags[@]}"
                    _out_s+=" (${_flag_str%, })"
                fi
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
        # The dominant code across both workloads travels with the ratio.  Six
        # probes all coded `truncated` is a budget finding about the harness, not
        # six contract failures by the model, and "0/6" cannot tell them apart.
        _con_filter+=' | if length > 0 then . as $w'
        _con_filter+=' | ([$w[].counts // {} | to_entries[]] | group_by(.key)'
        _con_filter+=' | map({k: .[0].key, n: (map(.value) | add)}) | sort_by(-.n)) as $codes'
        _con_filter+=' | [([$w[].passed] | add), ([$w[].probes] | add),'
        _con_filter+=' ($codes[0].k // ""), ($codes[0].n // 0)] | @tsv'
        _con_filter+=' else empty end'
        # swallow-ok: an unreadable contract artefact omits contract ratio in model list
        _con_row=$(jq -r "$_con_filter" "$_con_p" 2>/dev/null) || _con_row=""
        if [[ -n "$_con_row" ]]
        then
            local _cp _cn _ccode _cn2
            IFS=$'\t' read -r _cp _cn _ccode _cn2 <<< "$_con_row"
            if [[ "$_cp" =~ ^[0-9]+$ && "$_cn" =~ ^[0-9]+$ ]] && (( _cn > 0 ))
            then
                _con_s="contract ${_cp}/${_cn}"
                local _con_short
                _con_short=$(__model_list_code_short "${_ccode:-}")
                # Only when EVERY probe carries that one code: a uniform column is
                # one finding about the harness or the model, while a mix is
                # already summarised by the ratio itself.
                if [[ -n "$_con_short" && "$_cn2" =~ ^[0-9]+$ ]] && (( _cn2 == _cn ))
                then _con_s+=" (${_cn} ${_con_short})"
                fi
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
# __model_list_notes <name> <file> <arch> — traits the row itself states,
# for the NOTES column beside MODEL: vision, image creator, coding,
# embedding, reranker, abliterated, MoE, instruct, reasoning.  Derived ONLY
# from the registry name/file/architecture (the vision arch list mirrors the
# launcher's vision-like check); '-' when nothing is stated.  Absence of a
# note is not a claim the model lacks the trait — nothing is invented.
# @returns 0 always.
# ---------------------------------------------------------------------------
function __model_list_notes() {
    local _hay="${1,,} ${2,,}" _arch="${3,,}"
    local -a _notes=()
    if __model_is_image_creator "$1" "$2" "$3"
    then
        _notes+=("image creator")
    fi
    case "$_arch" in
        qwen2vl|qwen2_vl|qwen25vl|qwen2.5vl|qwen3vl|qwen3_vl|qwen3vlmoe|inkling2|inkling2_loop|\
        muse-glimmer|muse.glimmer|llava*|bakllava|minicpmv*|gemma3*|mllama*|pixtral*|idefics*|\
        internvl*|glm4v*|molmo*|ovis*|smolvlm*)
            _notes+=("vision") ;;
        *)
            case "$_hay" in
                *-vl-*|*-vl.*|*_vl*|*vision*|*llava*|*minicpmv*) _notes+=("vision") ;;
                *) ;;
            esac ;;
    esac
    case "$_hay" in
        *coder*|*coding*|*-code-*|*code-*) _notes+=("coding") ;;
        *) ;;
    esac
    case "$_hay" in
        *embed*) _notes+=("embedding") ;;
        *) ;;
    esac
    case "$_hay" in
        *rerank*) _notes+=("reranker") ;;
        *) ;;
    esac
    case "$_hay" in
        *abliterated*|*uncensored*) _notes+=("abliterated") ;;
        *) ;;
    esac
    # MoE: the arch says so, or the name carries the total/active pair
    # (35B-A3B = 35B total, 3B active — the mixture-of-experts naming).
    if [[ "$_arch" == *moe* || "$_hay" =~ [0-9]b-a[0-9]+b ]]
    then _notes+=("MoE")
    fi
    case "$_hay" in
        *instruct*) _notes+=("instruct") ;;
        *) ;;
    esac
    case "$_hay" in
        *thinking*|*reasoning*) _notes+=("reasoning") ;;
        *) ;;
    esac
    if (( ${#_notes[@]} == 0 ))
    then
        printf '%s\n' "-"
        return 0
    fi
    local _joined
    printf -v _joined '%s, ' "${_notes[@]:0:3}"
    printf '%s\n' "${_joined%, }"
}

# ---------------------------------------------------------------------------
# __model_list
# @description Display the numbered registry with active/default markers and drive usage.
# @returns 0 on success, 1 if the registry does not exist.
# ---------------------------------------------------------------------------
function __model_list() {
    local output_mode="human" _list_arg
    # Every argument is accounted for: an unknown flag used to fall through
    # to silent human output, so a mistyped --json in a script read as a
    # successful listing in the wrong format (P1 fix 7).
    for _list_arg in "$@"
    do
        case "$_list_arg" in
            --json) output_mode="json" ;;
            --plain) output_mode="plain" ;;
            --help|-h|help)
                echo "Usage: model list [--json|--plain]"
                return 0
                ;;
            *)
                __tac_info "Error" \
                    "[unknown model list argument: '$_list_arg' (want --json or --plain)]" \
                    "$C_Error"
                return 2  # 2 = invalid model list argument
                ;;
        esac
    done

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
        while IFS='|' read -r num name file size quant_cache arch gpu_layers gguf_ctx ctx threads batch ubatch parallel fit_target_mb backend mmap_mode flash_attn tps autotuned is_default in_vram _prefill_tps _p2_ctx _p2_batch _p2_ubatch _p2_tps _p2_prefill _spec_type _spec_draft_model _spec_draft_n_max _spec_draft_ngl _spec_draft_device _spec_accept_len _workload _ttft_ms _bench_ctx _bench_max_chunks _bench_avg_prompt_tokens _repeat_penalty _repeat_last_n _meas_load _meas_n _meas_spread meas_drift meas_state _ctx_policy _lb _lbp _gc _moe _eng pack_sha256 _spec_sampling
        do
            [[ "$num" == "#" || -z "$num" ]] && continue
            local quant_rating="unknown"
            quant_rating=$(__llm_quant_rating "$file")
            local _eval_acc=""
            _eval_acc=$(__model_list_eval_accuracy "$file")
            [[ "$_eval_acc" =~ ^[0-9]+([.][0-9]+)?$ ]] || _eval_acc="null"
            local is_active="false"
            local is_default_json="false"
            local _engine_json _img_json="null"
            _engine_json="$(__model_engine_disp "$backend" "$name" "$file" "$arch")"
            if [[ "$_engine_json" == "comfyui" ]]
            then
                local _img_summary _img_cert _img_secs _img_verdict _img_stamp
                _img_summary="$(__model_image_autotune_summary "$name" "$file")"
                if [[ -n "$_img_summary" ]]
                then
                    IFS=$'\t' read -r _img_cert _img_secs _img_verdict _img_stamp <<< "$_img_summary"
                    [[ "$_img_secs" =~ ^[0-9]+([.][0-9]+)?$ ]] || _img_secs="null"
                    printf -v _img_json '{"certified":"%s","s_per_image":%s,"verdict":"%s","stamp":"%s"}' \
                        "$(__llm_json_escape "$_img_cert")" "$_img_secs" \
                        "$(__llm_json_escape "$_img_verdict")" "$(__llm_json_escape "$_img_stamp")"
                    # Top-level fields must agree with plain list: registry cells
                    # are deliberately blank for image rows, artefact is record.
                    autotuned="yes"
                    meas_state="image ${_img_cert} certified"
                    tps="-"
                fi
            fi
            # Numeric fields print unquoted: an empty registry cell would
            # emit "threads":, and break the whole document.  Absent is
            # null, never a fabricated zero.
            local _num_field
            for _num_field in num gpu_layers ctx threads batch ubatch parallel fit_target_mb
            do
                [[ "${!_num_field}" =~ ^-?[0-9]+$ ]] || printf -v "$_num_field" 'null'
            done
            [[ "${in_vram:-no}" == "yes" ]] && is_active="true"
            [[ "${is_default:-no}" == "yes" ]] && is_default_json="true"
            (( first )) || printf ',\n'
            printf '    {"num":%s,"name":"%s","file":"%s","size":"%s","quant_cache":"%s","arch":"%s","gpu_layers":%s,"gguf_ctx":"%s","ctx":%s,"threads":%s,"batch":%s,"ubatch":%s,"parallel":%s,"fit":%s,"backend":"%s","engine":"%s","pack_sha256":"%s","mmap_mode":"%s","flash_attn":"%s","tps":"%s","autotuned":"%s","quant_rating":"%s","active":%s,"default":%s,"meas_state":"%s","meas_drift_pct":"%s","eval_accuracy":%s,"image_autotune":%s}' \
                "$num" "$(__llm_json_escape "$name")" "$(__llm_json_escape "$file")" "$size" "$(__llm_json_escape "$quant_cache")" \
                "$(__llm_json_escape "$arch")" "$gpu_layers" "$(__llm_json_escape "${gguf_ctx:--}")" "$ctx" "$threads" "$batch" "$ubatch" "$parallel" "$fit_target_mb" \
                "$(__llm_json_escape "$backend")" "$_engine_json" "$(__llm_json_escape "${pack_sha256:-}")" "$(__llm_json_escape "${mmap_mode:-auto}")" "$(__llm_json_escape "${flash_attn:-on}")" "$(__llm_json_escape "${tps:--}")" "$(__llm_json_escape "${autotuned:-no}")" "$(__llm_json_escape "$quant_rating")" "$is_active" "$is_default_json" "$(__llm_json_escape "${meas_state:--}")" "$(__llm_json_escape "${meas_drift:--}")" "$_eval_acc" "$_img_json"
            first=0
        done < "$LLM_REGISTRY"
        printf '\n  ],\n'
        local d_used_bytes d_total_bytes d_avail_bytes d_pct_n
        # swallow-ok: df query failure defaults d_used_bytes to 0 for JSON drive summary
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
        while IFS='|' read -r num name file size quant_cache arch gpu_layers gguf_ctx ctx threads batch ubatch parallel fit_target_mb backend mmap_mode flash_attn tps autotuned is_default in_vram _prefill_tps _p2_ctx _p2_batch _p2_ubatch _p2_tps _p2_prefill _spec_type _spec_draft_model _spec_draft_n_max _spec_draft_ngl _spec_draft_device _spec_accept_len _workload _ttft_ms _bench_ctx _bench_max_chunks _bench_avg_prompt_tokens _repeat_penalty _repeat_last_n _meas_load _meas_n _meas_spread meas_drift meas_state _ctx_policy _lb _lbp _gc _moe _eng _psha
        do
            [[ "$num" == "#" || -z "$num" ]] && continue
            local status="idle"
            [[ "${in_vram:-no}" == "yes" ]] && status="active"
            [[ "${is_default:-no}" == "yes" ]] && status="default"
            printf '%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n' \
                "$num" "$name" "$file" "$size" "$quant_cache" "$arch" "$gpu_layers" "${gguf_ctx:--}" "$ctx" "$threads" "$batch" "$ubatch" "$parallel" "$fit_target_mb" "$backend" "${mmap_mode:-auto}" "${flash_attn:-on}" "${tps:--}" "${autotuned:-no}" "$status" "${meas_state:--}" "${meas_drift:--}" "$(__model_engine_disp "$backend" "$name" "$file" "$arch")"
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
    local -a _r_ctx=() _r_gguf=() _r_tuned=() _r_off=() _r_quant=() _r_eval=() _r_color=() _r_engine=()
    local -a _r_contract=() _r_notes=()
    local _w_name=5 _w_notes=5 _w_size=4 _w_tps=5 _w_verd=7 _w_ctx=3 _w_gguf=4 _w_tuned=5 _w_off=3
    local _w_quant=5 _w_eval=4 _w_contract=8 _w_engine=6

    # Fields this view reads, then the ones it binds for position only (underscored, so
    # SC2034 stays quiet and a reader can see which columns this table does not show).
    # `file` is read, not skipped: it is the store-relative name the header's path resolves.
    local num name file size quant_cache arch gpu_layers gguf_ctx ctx _threads _batch _ubatch _parallel _fit_target_mb _backend _mmap_mode _flash_attn tps autotuned is_default in_vram _prefill_tps _p2_ctx _p2_batch _p2_ubatch _p2_tps _p2_prefill _spec_type _spec_draft_model _spec_draft_n_max _spec_draft_ngl _spec_draft_device _spec_accept_len _workload _ttft_ms _bench_ctx _bench_max_chunks _bench_avg_prompt_tokens _repeat_penalty _repeat_last_n _meas_load _meas_n _meas_spread meas_drift _meas_state _ctx_policy
    while IFS='|' read -r num name file size quant_cache arch gpu_layers gguf_ctx ctx _threads _batch _ubatch _parallel _fit_target_mb _backend _mmap_mode _flash_attn tps autotuned is_default in_vram _prefill_tps _p2_ctx _p2_batch _p2_ubatch _p2_tps _p2_prefill _spec_type _spec_draft_model _spec_draft_n_max _spec_draft_ngl _spec_draft_device _spec_accept_len _workload _ttft_ms _bench_ctx _bench_max_chunks _bench_avg_prompt_tokens _repeat_penalty _repeat_last_n _meas_load _meas_n _meas_spread meas_drift _meas_state _ctx_policy
    do
        [[ "$num" == "#" || -z "$num" ]] && continue
        local marker="  "
        local color=""
        if [[ "${in_vram:-no}" == "yes" && "${is_default:-no}" == "yes" ]]
        then
            marker=">*"
            color="$C_Success"
        elif [[ "${in_vram:-no}" == "yes" ]]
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
            certified|indicative|thermal-limited|unacceptable) _verdict_disp="$_meas_state" ;;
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
        if __model_is_image_creator "$name" "$file" "$arch" \
            || [[ "${_backend:-}" == "comfyui" ]]
        then
            _verdict_disp="image"
            _tuned_disp="-"
            # A certified ComfyUI sweep IS this row's autotune: show it
            # (TUNED=yes, s/image in the speed column, certified config
            # in the verdict) instead of TUNED=- forever. The registry
            # tps/autotuned columns stay llama facts; see the summary
            # helper. No sweep yet keeps image/- exactly as before.
            local _img_summary _img_cert _img_secs _img_verdict _img_stamp
            _img_summary="$(__model_image_autotune_summary "$name" "$file")"
            if [[ -n "$_img_summary" ]]
            then
                IFS=$'\t' read -r _img_cert _img_secs _img_verdict _img_stamp <<< "$_img_summary"
                if [[ -n "$_img_cert" ]]
                then
                    _tuned_disp="yes"
                    [[ -n "$_img_secs" ]] && _tps_disp="${_img_secs}s/img"
                    _verdict_disp="image ${_img_cert}"
                fi
            fi
        fi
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
        # EVAL is capability, not speed: % correct on held-out questions, then
        # correct/total, with inv/abs exceptions in parentheses.  CONTRACT
        # (instruction-following probes passed/total) is its own column so
        # both fractions align down the table instead of trailing a cell of
        # varying length.  '-' in either = that check was never run; a
        # missing rating must not read as a zero.
        local _eval_full _eval_disp _contract_disp
        _eval_full=$(__model_list_eval_cell "$file")
        case "$_eval_full" in
            *" · contract "*)
                _eval_disp="${_eval_full%% · contract *}"
                _contract_disp="${_eval_full##* · contract }" ;;
            "contract "*)
                _eval_disp="-"
                _contract_disp="${_eval_full#contract }" ;;
            *)
                _eval_disp="${_eval_full:--}"
                _contract_disp="-" ;;
        esac
        local _notes_disp
        _notes_disp=$(__model_list_notes "$name" "$file" "$arch")
        [[ -n "$_notes_disp" ]] || _notes_disp="-"
        _r_mark+=("$marker"); _r_num+=("$num"); _r_name+=("$name")
        _r_size+=("$size"); _r_tps+=("$_tps_disp"); _r_verd+=("$_verdict_disp")
        _r_ctx+=("$_ctx_disp"); _r_gguf+=("$_gguf_disp"); _r_tuned+=("$_tuned_disp")
        _r_off+=("$_offload_disp"); _r_quant+=("$_quant_disp"); _r_eval+=("$_eval_disp")
        _r_contract+=("$_contract_disp"); _r_notes+=("$_notes_disp")
        local _engine_disp
        _engine_disp="$(__model_engine_disp "$_backend" "$name" "$file" "$arch")"
        _r_engine+=("$_engine_disp")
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
        (( ${#_contract_disp} > _w_contract )) && _w_contract=${#_contract_disp}
        (( ${#_notes_disp} > _w_notes )) && _w_notes=${#_notes_disp}
        (( ${#_engine_disp} > _w_engine )) && _w_engine=${#_engine_disp}
    done < "$LLM_REGISTRY"

    local _col_spec _list_rule _rule_w _line
    _col_spec="%s%2s  %-${_w_name}s  %-${_w_notes}s  %-${_w_engine}s  %${_w_size}s  %${_w_tps}s"
    _col_spec+="  %-${_w_verd}s  %-${_w_eval}s  %${_w_contract}s  %${_w_ctx}s  %${_w_gguf}s"
    _col_spec+="  %-${_w_tuned}s  %${_w_off}s  %-${_w_quant}s"
    _rule_w=$(( 2 + 2 + 2 + _w_name + 2 + _w_notes + 2 + _w_engine + 2 + _w_size + 2 + _w_tps \
        + 2 + _w_verd + 2 + _w_eval + 2 + _w_contract + 2 + _w_ctx + 2 + _w_gguf \
        + 2 + _w_tuned + 2 + _w_off + 2 + _w_quant ))
    printf -v _list_rule '%*s' "$_rule_w" ''
    _list_rule="${_list_rule// /${BOX_SL}}"

    # The store's full path, once, on the header's own row.  Every row is recorded relative
    # to it (18 of 18 on this box), so a PATH column repeated the same directory down the
    # table; the row's own file is `model info N`, and a row living outside the store would
    # be the one case this header cannot show.
    printf '\n%s  %s%s\n' "$C_Dim" "$LLAMA_MODEL_DIR" "$C_Reset"
    printf '%s' "$C_Dim"
    printf -v _line "$_col_spec" "  " "#" "MODEL" "NOTES" "ENGINE" "SIZE" "TOK/S" \
        "VERDICT" "EVAL" "CONTRACT" "CTX" "GGUF" "TUNED" "GPU" "QUANT"
    printf '%s%s\n' "${_line%"${_line##*[! ]}"}" "$C_Reset"
    printf '%s%s%s\n' "$C_Dim" "$_list_rule" "$C_Reset"
    local _i _line
    for _i in "${!_r_num[@]}"
    do
        printf -v _line "$_col_spec" "${_r_mark[$_i]}" "${_r_num[$_i]}" "${_r_name[$_i]}" "${_r_notes[$_i]}" \
            "${_r_engine[$_i]}" "${_r_size[$_i]}" "${_r_tps[$_i]}" "${_r_verd[$_i]}" "${_r_eval[$_i]}" \
            "${_r_contract[$_i]}" "${_r_ctx[$_i]}" \
            "${_r_gguf[$_i]}" "${_r_tuned[$_i]}" "${_r_off[$_i]}" "${_r_quant[$_i]}"
        printf '%s%s%s\n' "${_r_color[$_i]}" "${_line%"${_line##*[! ]}"}" "$C_Reset"
    done

    printf '\n'
    local -a _leg=(
        "TOK/S    decode speed from the last autotune; '-' means it has not been measured yet."
        "         An image creator shows s/img (seconds per image) here instead."
        "VERDICT  whether that speed can be trusted: certified = it repeats on a quiet box;"
        "         indicative = a check failed, so treat it as a best effort (the failed check"
        "         is named, e.g. \"drift 59.2%\"); untuned = autotune has never run."
        "NOTES    traits the row itself states (vision, coding, image creator, MoE ="
        "         mixture-of-experts, abliterated, instruct), read from its name and"
        "         architecture only; '-' = nothing stated, not proof it cannot."
        "EVAL     capability, not speed: % correct on held-out questions, then"
        "         correct/total. E.g. \" 69%  9/13 (1 inv, 1 abs)\" = 9 of 13 right,"
        "         1 invalid/unusable answer, 1 abstention; inv/abs shown only if > 0."
        "         When invalid answers dominate, the commonest code is named, e.g."
        "         \"0/13 (13 inv: 10 no-answer-marker)\" = it answered in prose the"
        "         case set does not accept, not that it answered wrongly; \"truncated\""
        "         = the token budget ran out first."
        "CONTRACT instruction-following probes passed/total, e.g. \"5/6\". A code in"
        "         parentheses means EVERY probe carried it, e.g. \"0/6 (6 trunc)\" —"
        "         six probes cut off at max_tokens is a budget finding, not six"
        "         contract failures by the model."
        "         '-' in EVAL or CONTRACT = that check has never been run on the row."
        "         'model info N' = one model in detail, incl. perf;"
        "         'model report' = all rows compared side by side."
        "CTX      the context window this row runs at; for a tuned row, the window autotune certified."
        "GGUF     the most context this file supports, estimated from its own metadata."
        "TUNED    yes = autotune has run for this row; no = never autotuned."
        "GPU      \"all\" = every layer runs on the card; a number = the rest runs on the CPU."
        "QUANT    weight precision, then the K/V cache precision - higher is better, slower."
        "ENGINE   llama = a GGUF served by llama.cpp; basalt = a .basalt pack served"
        "         through bin/basalt-lane.sh (Spark/aarch64 only; KV autotune);"
        "         fermion = a Neutrino/Fermion .weights pack served through"
        "         bin/fermion-lane.sh (host-profile FERMION_PORT);"
        "         comfyui = an image creator: not a llama row, never llama-"
        "         autotuned; 'model autotune N' sweeps it in ComfyUI and a"
        "         certified config shows as VERDICT=image <config>, TUNED=yes,"
        "         TOK/S=<s>/img (TUNED=- before any sweep). 'model use N'"
        "         checks/starts ComfyUI and prints its URL."
        ""
        "> loaded now"
        "*  default"
        ">* loaded now and default"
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
    # swallow-ok: df query failure defaults d_used_bytes to 0 for list drive footer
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

    # Non-registry model files, named (embedding/unsupported): the
    # scan that ends in this list suppresses the footer because it
    # already named them in its own summary (dynamic-scope flag).
    if [[ -z "${_model_list_suppress_notices:-}" ]]
    then
        local _notices
        _notices="$(__model_nonregistry_notices)"
        if [[ -n "$_notices" ]]
        then
            printf '\n%s  Not in registry (no row, by design):\n%s%s\n' \
                "$C_Dim" "$_notices" "$C_Reset"
        fi
    fi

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
        --image-autotune "${_state}/image-autotune/latest.json" \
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
    local _def_backend=""
    _def_backend=$(awk -F'|' '{print $15}' <<< "$entry")
    local _def_arch=""
    _def_arch=$(awk -F'|' '{print $6}' <<< "$entry")
    if [[ "$_def_backend" == "comfyui" ]] \
        || __model_is_image_creator "$name" "$file" "$_def_arch"
    then
        local _def_msg="[#$target $name is an image creator (ComfyUI) — it"
        _def_msg+=" cannot be the default chat model; default unchanged."
        _def_msg+=" Use 'model use $target' to open ComfyUI]"
        __tac_info "Error" "$_def_msg" "$C_Error"
        return 1
    fi
    if __model_is_basalt_row "$_def_backend" "$file"
    then
        local _def_sha=""
        _def_sha=$(awk -F'|' '{print $52}' <<< "$entry")
        __model_basalt_validate "$file" "$_def_sha" || return 1
    elif __model_is_fermion_row "$_def_backend" "$file"
    then
        __model_fermion_validate "$file" || return 1
    fi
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
    # spec_draft_sampling is col 53, far past the positional read above;
    # take it by index so the read list does not grow twenty dummy names.
    row_spec_sampling=$(awk -F'|' '{print $53}' <<< "$entry")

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
            # swallow-ok: missing bc or non-numeric size skips large-download prompt safely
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

    # Split completeness at USE, not only scan: shard 2 missing must refuse
    # before any lane stops, and fit must budget every shard.
    if declare -f __model_split_shards_missing >/dev/null 2>&1
    then
        local _missing_shards=""
        _missing_shards="$(__model_split_shards_missing "$LLAMA_MODEL_DIR" "$file")"
        if [[ -n "$_missing_shards" ]]
        then
            __tac_info "Error" "[split model incomplete — missing shard(s): $_missing_shards]" "$C_Error"
            return 1
        fi
    fi
    # swallow-ok: an unreadable size reads as 0 bytes, which the caller reports rather than mistaking for a full file
    model_bytes=$(stat --format=%s "$model_path" 2>/dev/null || echo 0)
    local _shard
    for _shard in "${model_path%-00001-of-*.gguf}"-[0-9][0-9][0-9][0-9][0-9]-of-[0-9][0-9][0-9][0-9][0-9].gguf
    do
        [[ -f "$_shard" && "$_shard" != "$model_path" ]] || continue
        # swallow-ok: unreadable shard counts 0, fit still guards
        model_bytes=$(( model_bytes + $(stat --format=%s "$_shard" 2>/dev/null || echo 0) ))
    done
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
        # swallow-ok: missing python backend binary is reported explicitly on the next lines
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
        # -x is not runnable: a stale/wrong-arch binary passes -x, lanes are
        # displaced, then the server dies at load. Probe before displacement.
        # swallow-ok: probe output discarded, rc is the verdict
        if ! timeout 10 "$LLAMA_SERVER_BIN" --version >/dev/null 2>&1
        then
            __tac_info "Error" "[llama-server binary does not run: $LLAMA_SERVER_BIN — run llm-build]" "$C_Error"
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
            return 21  # 21 = models.conf row has no valid context size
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
            # swallow-ok: nvidia-smi failure or N/A memory.free defaults free_vram_mb to 0 below
            free_vram_mb=$("$smi_cmd" --query-gpu=memory.free --format=csv,noheader,nounits 2>/dev/null | head -1 | tr -d ' ')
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
        local _holder=""
        # swallow-ok: missing/unreadable lock holder pid reads empty inside error notice
        _holder=$(__llm_gpu_lock_holder 2>/dev/null || true)
        __tac_info "Error" \
            "[CUDA card is owned by another run (pid ${_holder}) — not adding a second LLM to it]" "$C_Error"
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
    # Our OWN shell's serve marker is this console's previous claim, not a
    # foreign sweep: the GGUF claim stamps $$, which in an interactive
    # shell outlives the server, so refusing it wedged every later
    # model use from that shell until the marker was rm'd by hand.
    local _claim_owner=""
    # swallow-ok: unreadable marker pid reads empty, i.e. not our own hold
    _claim_owner="$(_tac_suspend_pid "$_cuda_suspend" 2>/dev/null)"
    if [[ "$_claim_owner" == "$$" ]]
    then
        _ancestor_suspend_held=1
    elif declare -f _tac_suspend_held &>/dev/null && _tac_suspend_held "$_cuda_suspend"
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

    # 1c. The claim will proceed: end the previous lane's idle-release
    #     monitor before anything is displaced, so it cannot fire on the
    #     port this launch is about to take.  After the refusals above, so
    #     a refused claim leaves the serving lane's monitor running.
    __model_idle_release_stop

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
    local _suspend_owner=""
    # swallow-ok: unreadable marker pid reads empty, i.e. not our own hold
    _suspend_owner="$(_tac_suspend_pid "$_cuda_suspend" 2>/dev/null)"
    if { (( _ancestor_suspend_held == 0 )) || [[ "$_suspend_owner" == "$$" ]]; } \
       && ! TAC_SUSPEND_PURPOSE=serve _tac_suspend_acquire "$_cuda_suspend" \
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

# __model_use_mem_guard_preflight <model_mb> — MemFree dimension, before
# anything is displaced (v243).  Telemetry always (the memory preview);
# a MemFree-floor refusal returns 1 while the resident lane still
# serves; a cache-reclaim warning proceeds but is on the record.  The
# guard's need+reserve refusal is NOT applied here — the placement
# verdict owns that arithmetic with the card add-back — so only refuse
# verdicts naming MemFree gate this point.
function __model_use_mem_guard_preflight() {
    local _mg_model_mb="${1:-0}" _mg_verdict
    # swallow-ok: an absent guard fragment means no telemetry, not a failed load
    declare -F _tac_mem_guard_telemetry >/dev/null 2>&1 || return 0
    __tac_info "Memory" "[$(_tac_mem_guard_telemetry "$_mg_model_mb")]" "$C_Dim"
    _mg_verdict=$(_tac_mem_guard_check "$_mg_model_mb" 0 \
        "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}") || true # swallow-ok: verdict string is the decision, rc repeats it
    case "$_mg_verdict" in
        refuse:*MemFree*)
            __tac_info "Error" "[${_mg_verdict#refuse:}]" "$C_Error"
            __BENCH_LAST_REASON="refused: ${_mg_verdict#refuse:}"
            return 1
            ;;
        warn:*)
            __tac_info "Warning" "[${_mg_verdict#warn:}]" "$C_Warning"
            ;;
        unknown:*)
            __tac_info "Warning" "[mem guard: ${_mg_verdict#unknown:}]" "$C_Warning"
            ;;
        *) ;; # ok, and need+reserve refusals the placement verdict owns
    esac
    return 0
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
    __model_use_mem_guard_preflight "$_model_mb" || return 1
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
# __model_mmproj_candidates <model_path> — projector candidates in the order
# the launcher should try them, one per line.
#
# Beside the weights is only ONE of the places a projector lands.  The store
# convention is <model>/<QUANT>/ (tools/hf_local.py) and a mixed-quant
# download is refused, so a VL pair whose projector is a different quant
# from its weights lands in a SIBLING quant directory — measured 2026-12-22:
# NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-Q4_0.gguf in Q4_0/ and
# mmproj-NVIDIA-Nemotron-3.5-Super-VL-120B-A12B-Q8_0.gguf in Q8_0/, and a
# same-directory search launched that row with no projector at all.
#
# Ascending is licensed by the quant-directory shape alone: only when the
# model's own directory names a quant (Q4_0, UD-Q8_K_XL, BF16 — the token
# hf_local derives) is its parent a model directory whose other quant
# subdirectories belong to this model.  A flat row's parent is the store
# root, and so is a plain model directory's; their siblings are other
# models, and a projector found there must never attach here.
#
# Order: a MODEL-NAMED projector (mmproj-<model>-<quant>.gguf) before a
# GENERIC one (mmproj-BF16.gguf / mmproj-Q8_0.gguf names no model, and in a
# shared store may belong to another row), beside the weights before a
# sibling directory within each.  Compatibility still decides admission.
# ---------------------------------------------------------------------------
function __model_mmproj_candidates() {
    local _dir _parent _sub _cand _cb _quant_re
    local -a _far_dirs=()
    local -a _near_specific=() _far_specific=() _near_generic=() _far_generic=()
    _dir="$(dirname "$1")"
    _quant_re='^([Uu][Dd]-)?([Ii][Qq]|[Qq])[0-9]+(_[A-Za-z0-9]+)*$'
    _quant_re+='|^([Bb][Ff]16|[Ff]16|[Ff]32)(_[A-Za-z0-9]+)*$'
    _quant_re+='|^([Mm][Xx][Ff][Pp]4|[Nn][Vv][Ff][Pp]4|[Ff][Pp]8)(_[A-Za-z0-9]+)*$'
    if [[ "${_dir##*/}" =~ $_quant_re ]]
    then
        _parent="$(dirname "$_dir")"
        _far_dirs+=("$_parent")
        for _sub in "$_parent"/*/
        do
            [[ -d "$_sub" ]] || continue
            [[ "${_sub%/}" == "$_dir" ]] && continue
            # Sibling QUANT directories only: a plain subdirectory of the
            # model directory is not a download destination this pair
            # could have landed in.
            _cb="${_sub%/}"
            [[ "${_cb##*/}" =~ $_quant_re ]] || continue
            _far_dirs+=("${_sub%/}")
        done
    fi
    for _cand in "$_dir"/*mmproj*.gguf
    do
        [[ -f "$_cand" ]] || continue
        _cb="${_cand##*/}"
        # Generic is matched on the LOWERCASED basename: the store's own
        # generic files are spelled mmproj-BF16.gguf / mmproj-F16.gguf and
        # =~ is case-sensitive, so an uppercase pattern classified them as
        # model-specific and the ordering did nothing (90-model-mmproj).
        if [[ "${_cb,,}" =~ ^mmproj-(bf16|f16|f32|q[0-9][^/-]*)\.gguf$ ]]
        then
            _near_generic+=("$_cand")
        else
            _near_specific+=("$_cand")
        fi
    done
    for _sub in "${_far_dirs[@]}"
    do
        for _cand in "$_sub"/*mmproj*.gguf
        do
            [[ -f "$_cand" ]] || continue
            _cb="${_cand##*/}"
            if [[ "${_cb,,}" =~ ^mmproj-(bf16|f16|f32|q[0-9][^/-]*)\.gguf$ ]]
            then
                _far_generic+=("$_cand")
            else
                _far_specific+=("$_cand")
            fi
        done
    done
    if (( ${#_near_specific[@]} + ${#_far_specific[@]} \
          + ${#_near_generic[@]} + ${#_far_generic[@]} > 0 ))
    then
        printf '%s\n' "${_near_specific[@]}" "${_far_specific[@]}" \
            "${_near_generic[@]}" "${_far_generic[@]}"
    fi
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
    local _gguf_repo="${TACTICAL_REPO_ROOT:-.}"
    local _gguf_py_path="${_gguf_repo}${PYTHONPATH:+:$PYTHONPATH}"
    # swallow-ok: non-zero means GGUF metadata proved a mismatch; unreadable/parse errors return 0 cleanly
    PYTHONPATH="$_gguf_py_path" "$_py" -m tools.gguf_projector "$_m_path" "$_p_path" 2>/dev/null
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
        # Candidates come from __model_mmproj_candidates: beside the weights, and —
        # for a <model>/<QUANT>/ row — the model directory and its sibling quant
        # directories, where a mixed-quant VL pair's projector actually lands.
        # LLAMA_MMPROJ names another file deliberately.  Bench mode passes neither,
        # because the autotune certifies an argv without a projector and this
        # builder must reproduce it.
        if [[ -z "${__BENCH_MODE:-}" ]]
        then
            local _mmproj="${LLAMA_MMPROJ:-}" _cand _vision_like=0
            if [[ -z "$_mmproj" ]]
            then
                local -a _mm_ordered=()
                mapfile -t _mm_ordered < <(__model_mmproj_candidates "$model_path")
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
                    # Glimmer's card recommends an image-token ceiling; the
                    # knob is opt-in so no row changes silently.
                    if [[ "${LLAMA_IMAGE_MAX_TOKENS:-}" =~ ^[0-9]+$ ]]
                    then
                        cmd+=("--image-max-tokens" "$LLAMA_IMAGE_MAX_TOKENS")
                    fi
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
                    inkling2|inkling2_loop|muse-glimmer|muse.glimmer)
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
                    _vis_msg="[this row reads as a vision model but no mmproj*.gguf was"
                    _vis_msg+=" found beside it or in a sibling quant directory - image"
                    _vis_msg+=" input will fail; place mmproj-F16.gguf beside the model"
                    _vis_msg+=" or set LLAMA_MMPROJ]"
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
            "$row_spec_ngl" "$row_spec_device" "${row_spec_sampling:-}")
        (( ${#_spec_flags[@]} > 0 )) && cmd+=("${_spec_flags[@]}")

        # Anti-repetition sampler (BENCH-SAMPLER-001).  Applied HERE so the serve path
        # and the bench path - which both come through this builder, and the autotune,
        # which reads the same registry columns - cannot disagree about the decode
        # policy.  The lookup lives in __model_launch_sampler_flags so it can be tested
        # without building an argv: it keys on the row's `file` (the column 11a matches
        # EXACTLY), never a basename.
        mapfile -t _samp_flags < <(__model_launch_sampler_flags "$file")
        (( ${#_samp_flags[@]} > 0 )) && cmd+=("${_samp_flags[@]}")

        local -a _reason_flags=()
        mapfile -t _reason_flags < <(__model_launch_reasoning_flags "$file" "${arch:-}")
        (( ${#_reason_flags[@]} > 0 )) && cmd+=("${_reason_flags[@]}")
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
            # swallow-ok: non-WSL or unreadable /proc/version falls through to size guard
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

# __model_use_charge_ledger <gpu_layers> — charge one CUDA cycle for a
# bench/eval launch.  Interactive `model use` and CPU-only launches are
# outside the ledger's campaign scope and charge nothing.  A bench launch
# whose charge helper (_tac_cuda_cycle_bump, bin/_tac-lib-gpu.sh) is not
# loaded WARNS by name: silently skipping the charge is how a sweep
# spends the adapter past the budget the next autotune halts on.
function __model_use_charge_ledger() {
    local _gpu_layers="${1:-0}"
    [[ -n "${__BENCH_MODE:-}" ]] || return 0
    [[ "$_gpu_layers" =~ ^[0-9]+$ ]] && (( _gpu_layers > 0 )) || return 0
    if declare -F _tac_cuda_cycle_bump >/dev/null 2>&1
    then
        _tac_cuda_cycle_bump
    else
        __tac_info "Warning" \
            "[CUDA cycle ledger NOT charged: _tac_cuda_cycle_bump is not loaded]" \
            "$C_Warning"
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
            # A failed cd must not END the keeper (closing fd 3 would EOF llama-server),
            # so it explicitly prints a WARN line instead of silent suppression.
            # swallow-ok: failure warning is explicitly emitted on stderr below
            if ! mkdir -p "$LLM_KEEPER_DIR" 2>/dev/null; then
                echo "WARN: could not create keeper dir $LLM_KEEPER_DIR" >&2
            fi
            # swallow-ok: failure warning is explicitly emitted on stderr below
            if ! cd "$LLM_KEEPER_DIR" 2>/dev/null; then
                local _k_warn="WARN: keeper could not enter $LLM_KEEPER_DIR"
                _k_warn+=" — orphan reaper matches /proc/PID/cwd and cannot attribute this keeper"
                echo "$_k_warn" >&2
            fi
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
    # Charge the boot CUDA cycle ledger for a bench/eval launch (v241):
    # this spawn creates a CUDA context and leaks dxgkrnl VA exactly as an
    # autotune spawn does, but only autotune-model.sh ever bumped the
    # ledger, so a bench sweep could spend the adapter past the budget
    # the next autotune then halted on.  __BENCH_MODE is the bench/eval
    # marker (eval-only runs through the bench harness); interactive
    # `model use` is not charged, matching the ledger's campaign scope.
    # Autotune spawns never pass through here, so nothing double-charges.
    __model_use_charge_ledger "$gpu_layers"
    # Save the model subshell PID so __model_stop can kill it.
    # Include our own PID to prevent stale PIDs from overlapping runs.
    echo "$model_shell_pid" > "${LLM_MODELSHELL_PID_DIR:-/tmp}/llm-modelshell.$$.pid"

    # The pointer holds the model FILE NAME — the row's identity.  It used to hold the row
    # NUMBER, which `model scan` reassigns: a scan between a launch and a later read
    # silently re-pointed every consumer (status, burn timeout, spec block size, dashboard,
    # the gateway) at a DIFFERENT model, and the scan's own archive pass could then move
    # the model that was actually serving.
    # The compound's status is what the if tests, so a marker that cannot be written is not ignored.
    if ! __model_use_record_active "$file"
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

# __model_use_identity_witness — 0 when the healthy port serves this
# launch's model (or cannot prove otherwise), 1 on a positive mismatch
# (server stopped, pointer cleared).  Dynamic scope: file.
function __model_use_identity_witness() {
    # Identity witness: /health "ok" proves SOMETHING answers on the
    # port, not that it is this launch's model — a stale/foreign
    # listener would otherwise be reported ONLINE under this row's
    # name.  A positive mismatch (/props model_path or a *.gguf
    # /v1/models id naming another file) fails the launch; an alias
    # or silent identity surface is unknown and fails soft, named.
    local _serving_identity="" _identity_rc=0
    _serving_identity=$(__llm_serving_identity "$LLM_PORT" "$file") \
        || _identity_rc=$?
    if (( _identity_rc == 1 ))
    then
        local _identity_msg="[FAILED: :$LLM_PORT is healthy but serving"
        _identity_msg+=" '${_serving_identity}', not $file — refusing to"
        _identity_msg+=" report ONLINE for the wrong model]"
        __tac_info "Error" "$_identity_msg" "$C_Error"
        __llm_server_stop
        rm -f "$ACTIVE_LLM_FILE"
        # swallow-ok: best-effort registry sync on the identity-failure path
        __llm_registry_sync_state >/dev/null 2>&1 || true
        return 1
    fi
    if (( _identity_rc == 2 )) && [[ -z "${__BENCH_MODE:-}" ]]
    then
        local _identity_note="[serving identity unconfirmed on :$LLM_PORT"
        _identity_note+=" (/props and /v1/models name no model file)"
        _identity_note+=" — ONLINE rests on /health alone]"
        __tac_info "Warning" "$_identity_note" "$C_Warning"
    fi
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
            local -a _pf_curl=(
                curl -s -o /dev/null -w '%{http_code}' --max-time 30
                -H 'Content-Type: application/json' -d "$_preflight"
                "http://127.0.0.1:$LLM_PORT/v1/chat/completions"
            )
            local _pf_rc
            # swallow-ok: curl error during warmup returns 0 and enters readiness retry loop
            _pf_rc=$("${_pf_curl[@]}" 2>/dev/null || echo 0)
            # If preflight didn't get a 200, the slot wasn't ready yet — wait for
            # it to stabilise by polling /health until it sticks.
            if [[ "$_pf_rc" != "200" ]]
            then
                local _pf
                for (( _pf=0; _pf < 60; _pf++ ))
                do
                    sleep 1
                    # swallow-ok: curl error during warmup retry leaves _pf_rc at 0 to continue polling
                    _pf_rc=$("${_pf_curl[@]}" 2>/dev/null || echo 0)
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
        # swallow-ok: absent or unreachable /props leaves _props_json empty and skips mismatch check
        _props_json=$(curl -s --max-time 10 "http://127.0.0.1:$LLM_PORT/props" 2>/dev/null || true)
        # swallow-ok: non-JSON /props reply leaves _slot_ctx empty and skips mismatch check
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
                # swallow-ok: best-effort bench sidecar note if cache path is unwritable
                printf 'advertised=%s served=%s\n' "$ctx" "$_slot_ctx" > "$LLM_WINDOW_MISMATCH_CACHE" 2>/dev/null
            fi
        fi
        __model_use_identity_witness || return 1
        # Read back the recorded state immediately before the success line (card
        # CLAIMED-SUCCESS-WITNESS-001).  This is the read-back that makes "ONLINE"
        # mean something: the port answers AND the model this launch started is the
        # one every consumer will resolve.  It is re-asserted here, not only after
        # the write, because the pointer can be removed in between (a concurrent
        # `model stop`, a /dev/shm clean, a failed mv) and the echo is the claim.
        # The pointer can be cleared/overwritten during a multi-minute
        # load (Basalt restore, 2026-12-19: loaded, witness failed, the
        # healthy server was stopped). This launch owns the claim, so
        # re-assert its pointer once before treating mismatch as failure.
        if ! __llm_active_state_recorded "$file" \
            && ! __model_use_record_active "$file"
        then
            __llm_server_stop
            local _witness_msg _witness_actual=""
            [[ -f "$ACTIVE_LLM_FILE" ]] && _witness_actual=$(< "$ACTIVE_LLM_FILE")
            _witness_msg="[FAILED: the server answered but the active-model state does not"
            _witness_msg+=" record $file (holds '${_witness_actual:-nothing}')"
            _witness_msg+=" — refusing to report ONLINE]"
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
        # swallow-ok: missing log file or absent offload line omits optional GPU Offload row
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

# __model_use_already_active — 0 when this GGUF row is already serving
# healthy, at the requested ctx, with a matching (or unprovable) serving
# identity: a no-op success.  Uses dynamic scope from __model_use:
# num, name, file, ctx.
function __model_use_already_active() {
    # Already-active GGUF: same file serving healthy at the requested ctx is
    # a no-op success, from any shell (Basalt had this; GGUF tore down and
    # reloaded, or refused on another shell's serve marker).
    # swallow-ok: absent pointer/unhealthy reads as not already-active
    if [[ -f "${ACTIVE_LLM_FILE:-}" ]] && [[ "$(cat "$ACTIVE_LLM_FILE" 2>/dev/null)" == "$file" ]] \
        && __test_port "$LLM_PORT" && __llm_is_healthy 2>/dev/null # swallow-ok: unhealthy means not already active
    then
        # Healthy is not enough: the pointer can name this file while a
        # different model actually serves the port.  Only a POSITIVE
        # identity mismatch breaks the no-op; unknown fails soft.
        local _aa_identity="" _aa_identity_rc=0
        _aa_identity=$(__llm_serving_identity "$LLM_PORT" "$file") \
            || _aa_identity_rc=$?
        if (( _aa_identity_rc == 1 ))
        then
            __tac_info "Model" \
                "[#$num $name recorded active but :$LLM_PORT serves '${_aa_identity}' — restarting]" \
                "$C_Warning"
        else
            local _serving_ctx=""
            local _props_raw=""
            # swallow-ok: unreachable /props leaves serving ctx unknown; no-op stands
            _props_raw=$(curl -s --max-time 5 "http://127.0.0.1:$LLM_PORT/props" 2>/dev/null)
            # swallow-ok: non-JSON /props leaves serving ctx unknown; no-op stands
            _serving_ctx=$(printf '%s' "$_props_raw" | jq -r '.default_generation_settings.n_ctx // empty' || true)
            if [[ ! "$_serving_ctx" =~ ^[0-9]+$ ]] || (( _serving_ctx == ctx ))
            then
                __tac_info "Model" \
                    "[#$num $name already active and healthy at ctx ${ctx} — nothing to do]" \
                    "$C_Success"
                return 0
            fi
            __tac_info "Model" "[#$num $name serving ctx ${_serving_ctx}, requested ${ctx} — restarting]" "$C_Info"
        fi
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
    local ctx gguf_ctx threads batch_size ubatch_size parallel_slots fit_target_mb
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
    local row_spec_sampling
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
    # The idle-release monitor is NOT stopped here: row/args validation and
    # every refusal below must leave the serving lane exactly as it was,
    # monitor included.  It is ended at displacement instead — inside
    # __model_use_claim_cuda_card after its ownership refusals, and in
    # __model_use_basalt after its preflight — so exactly one monitor
    # follows one lane without a refused `model use` disarming the old one.
    __model_use_resolve_model "$@" || return 1
    if __model_is_basalt_row "${row_backend:-}" "${file:-}"; then __model_use_basalt; return $?; fi
    if __model_is_fermion_row "${row_backend:-}" "${file:-}"; then __model_use_fermion; return $?; fi
    # An image creator has no llama lane: check/start ComfyUI and
    # print its URL instead of attempting a llama launch (which
    # cannot read its tensors) or displacing a resident lane.
    if [[ "${row_backend:-}" == "comfyui" ]] \
        || __model_is_image_creator "${name:-}" "${file:-}" "${arch:-}"
    then
        __model_use_comfyui
        return $?
    fi
    # VALIDATE BEFORE DISPLACE (2026-12-20 audit): ctx, file, shards, binary
    # and fit are all proven before the Basalt lane or any resident lane is
    # stopped. A refusal here leaves the serving model serving.
    if [[ ! "${ctx:-}" =~ ^[0-9]+$ ]] || (( ctx == 0 ))
    then
        local _no_ctx_msg="[No context for model #$num: no autotuned ctx and"
        _no_ctx_msg+=" no --ctx-size given — run 'model autotune $num'"
        _no_ctx_msg+=" or pass --ctx-size (AUTOTUNE-002)]"
        __tac_info "Error" "$_no_ctx_msg" "$C_Error"
        return 1
    fi
    if [[ "${gguf_ctx:-}" =~ ^[0-9]+$ ]] && (( gguf_ctx > 0 && ctx > gguf_ctx ))
    then
        __tac_info "Error" "[ctx $ctx exceeds the GGUF window $gguf_ctx for model #$num]" "$C_Error"
        return 1
    fi
    __model_use_already_active && return 0
    __model_use_ensure_downloaded || return 1
    __model_use_select_backend || return 1
    # ALLOCATION LOCK (v243): held from fit preflight until the lane is
    # healthy or the launch failed, so a second loader cannot pass the
    # same preflight against the same MemAvailable and co-load.  Every
    # return below releases it; TAC_MEM_GUARD=off opts out by name.
    # swallow-ok: an absent guard fragment means no allocation lock, named in docs
    if declare -F _tac_mem_guard_alloc_acquire >/dev/null 2>&1
    then
        if ! _tac_mem_guard_alloc_acquire "model-use-${num:-?}"
        then
            __tac_info "Error" "[another model load holds the allocation lock — not loading beside it]" "$C_Error"
            return 1
        fi
    fi
    # BEFORE the card is taken: an impossible placement must not stop a serving lane.
    if ! __model_use_fit_preflight
    then
        _tac_mem_guard_alloc_release
        return 1
    fi
    # Switching back to a GGUF: only now do Basalt/Fermion lanes go down.
    if ! __model_use_stop_alt_lanes
    then
        _tac_mem_guard_alloc_release
        return 1
    fi
    if ! __model_use_claim_cuda_card
    then
        _tac_mem_guard_alloc_release
        return 1
    fi
    # configure_params refuses with rc 21 when the registry row has no autotuned
    # ctx and no --ctx-size was given (AUTOTUNE-002); that refusal must abort the
    # launch, not be discarded and followed by a launch with no certified ctx
    # (card a370221d).
    if ! __model_use_configure_params
    then
        _tac_mem_guard_alloc_release
        return 1
    fi
    if ! __model_use_build_command
    then
        _tac_mem_guard_alloc_release
        return 1
    fi
    # The launch's own read-back (the active-model pointer) can fail, and a failed
    # launch must not continue into the health wait as if it had started something
    # (card CLAIMED-SUCCESS-WITNESS-001): the subshell is already torn down by then,
    # so the wait would report a timeout for a server that was deliberately stopped.
    # Clock starts BEFORE the launch: the notice reports what the launch cost,
    # and the health loop alone can read 0 s (see __model_use_wait_healthy).
    local _launch_t0=$SECONDS
    if ! __model_use_launch_server
    then
        _tac_mem_guard_alloc_release
        return 1
    fi
    __model_use_wait_healthy "$_model_swap" "$(( SECONDS - _launch_t0 ))"
    local _health_rc=$?
    # Allocation is decided once health is known; serving is not locked.
    _tac_mem_guard_alloc_release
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

# __model_stop_basalt_if_active — stop a serving Basalt lane and clear the
# active pointer.  Returns 0 when a Basalt lane was the active model (the
# caller must not fall through to the llama-server stop, which would kill
# the production lane the lane trap just restored), 1 when it was not.
function __model_stop_basalt_if_active() {
    local _active=""
    [[ -f "$ACTIVE_LLM_FILE" ]] && _active=$(< "$ACTIVE_LLM_FILE")
    [[ -n "$(__model_basalt_lane_pid)" || "${_active,,}" == *.basalt ]] || return 1
    __model_basalt_stop_lane
    rm -f "$ACTIVE_LLM_FILE"
    # swallow-ok: best-effort registry sync: the lane stop above is the witness
    __llm_registry_sync_state >/dev/null 2>&1 || true
    __model_basalt_report_restore
    return 0
}

# __model_basalt_report_restore — report the production lane's ACTUAL state after
# the lane trap was asked to restore it.  The request's own status is not a
# witness: `systemctl start` returns 0 for a unit the arbiter SKIPS by
# exec-condition (measured 2026-12-22 12:50:00 GMT — "REFUSED start … suspend is
# HELD", "Skipped due to 'exec-condition'", exit 0), so `model stop` printed
# "production lane restored" while the unit was inactive and 18091 was empty.
# Watch the PORT, and name the hold that refused the start when it is still up.
function __model_basalt_report_restore() {
    local _port="${LLM_SERVICE_PORT:-}" _unit="${TAC_HOST_PRIMARY_LANE:-}"
    local _bound="${BASALT_RESTORE_WAIT_S:-15}" _i=0 _state=""
    [[ "$_bound" =~ ^[0-9]+$ ]] || _bound=15
    if [[ -n "$_port" ]]
    then
        while (( _i < _bound ))
        do
            __test_port "$_port" && break
            sleep 1
            ((++_i))
        done
        if __test_port "$_port"
        then
            local _health=""
            # swallow-ok: no health answer is the not-serving-yet answer
            _health=$(curl -s --max-time 2 "http://127.0.0.1:$_port/health" 2>/dev/null)
            if [[ "$_health" == *'"status":"ok"'* \
                || "$_health" == *'"status": "ok"'* ]]
            then
                __tac_info "Basalt" \
                    "[STOPPED — production lane serving on port $_port${_unit:+ ($_unit)}]" "$C_Success"
                return 0
            fi
            # Listening is not serving: llama-server binds the port, then
            # answers 503 Loading model while the weights load (measured
            # over two minutes for the 58G production row). Fall through
            # to the STARTING report below.
        fi
    fi
    if [[ -n "$_unit" ]]
    then
        # swallow-ok: a unit systemd cannot report is named "unknown" below
        _state=$(systemctl --user is-active "$_unit" 2>/dev/null) || true
    fi
    [[ -n "$_state" ]] || _state="unknown"
    if [[ "$_state" == "active" ]]
    then
        __tac_info "Basalt" \
            "[STOPPED — production lane is STARTING ($_unit active, port ${_port:-?} not answering yet)]" "$C_Highlight"
        return 0
    fi
    local _marker="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
    local _hold=""
    if [[ -e "$_marker" ]]
    then
        _hold=", and the CUDA suspend hold ($_marker) is still up — the arbiter refuses a start while it is"
    fi
    local _not_serving="[STOPPED — but the production lane is NOT serving: "
    _not_serving+="${_unit:-the lane} is $_state, port ${_port:-?} "
    _not_serving+="does not answer${_hold}; "
    _not_serving+="llama-lane-retry.timer retries within 5 min]"
    __tac_info "Basalt" "$_not_serving" "$C_Warning"
    return 0
}

# ---------------------------------------------------------------------------
# __model_stop
# @description Stop the running llama-server process and clear active model state.
# @returns 0 always.
# ---------------------------------------------------------------------------
function __model_stop() {
    # End the idle-release monitor FIRST, before either lane stops: a monitor
    # left polling a dead port would act on it later (suite 89).  This must
    # precede the Basalt early return, which previously skipped it entirely.
    # Safe on every path: __model_idle_release_stop is idempotent (absent pid
    # record = no-op) and signals only a pid whose cmdline names the monitor.
    __model_idle_release_stop
    if [[ -z "${__BENCH_MODE:-}" ]]
    then
        __model_stop_basalt_if_active && return 0
        __model_stop_fermion_if_active && return 0
    fi
    __llm_server_stop
    # Release the CUDA card mark this lane took (__model_use_claim_cuda_card) so
    # the watchdog may bring the CUDA lane back.  Left in place when a bench or
    # autotune run owns the card: clearing it would let a second LLM load
    # alongside that run.
    local _cuda_suspend="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
    if [[ -f "${LLM_BENCH_LOCK_FILE:-/tmp/llm-bench.lock}" || -f "${LLM_AUTOTUNE_LOCK_FILE:-/tmp/llm-autotune.lock}" ]]
    then
        __tac_info "CUDA" "card mark left in place (a bench/autotune run owns the card)" "$C_Dim"
    elif _tac_suspend_clear_own "$_cuda_suspend"
    then
        __tac_info "CUDA" "card released — the CUDA lane may start again" "$C_Dim"
    elif _tac_suspend_held "$_cuda_suspend"
    then
        # v62: a LIVE owner holds it — leave it.  Only the holder (or a stale/dead
        # mark, which reads as NOT held) may be cleared here.
        __tac_info "CUDA" "card mark left in place (live owner pid $(_tac_suspend_pid "$_cuda_suspend"))" "$C_Dim"
    else
        # Not held: _tac_suspend_held already stale-cleared under the marker
        # mutex.  A further unlocked rm here could delete a marker stamped
        # live in between, so there is deliberately no rm on this path.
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
        # swallow-ok: dead keeper pid skips SIGTERM and proceeds to pid-file removal
        if [[ "$_keeper_pid" =~ ^[0-9]+$ ]] && kill -0 "$_keeper_pid" 2>/dev/null; then
            # swallow-ok: vanished keeper cmdline reads empty and leaves unmatched pid alone
            if [[ "$(tr '\0' ' ' < "/proc/$_keeper_pid/cmdline" 2>/dev/null)" == *"sleep 3600"* ]]; then
                # swallow-ok: best-effort kill of the keeper: a pid that already exited is the outcome sought
                kill -TERM "$_keeper_pid" 2>/dev/null || true
            fi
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

# __model_status_health <expected-file> — health verdict for the GGUF
# lane, identity included: a healthy port serving a DIFFERENT file than
# the active pointer names is MISMATCH, not OK; unknown identity (alias
# id / silent /props) keeps the health verdict.  Sets _STATUS_HEALTH_LABEL,
# _STATUS_HEALTH_COLOR, _STATUS_SERVING, _STATUS_IDENTITY.
function __model_status_health() {
    local _health=""
    # swallow-ok: the empty result renders as UNHEALTHY — the fail-safe wording, not a claim of health
    _health=$(curl -s --max-time 2 "http://127.0.0.1:$LLM_PORT/health" 2>/dev/null || true)
    if __llm_is_healthy
    then
        _STATUS_HEALTH_LABEL="OK"
        _STATUS_HEALTH_COLOR="$C_Success"
    else
        _STATUS_HEALTH_LABEL="${_health:-UNHEALTHY}"
        _STATUS_HEALTH_COLOR="$C_Warning"
    fi
    __model_status_identity "$LLM_PORT" "${1:-}"
    if [[ "$_STATUS_IDENTITY" == "mismatch" ]]
    then
        _STATUS_HEALTH_LABEL="MISMATCH"
        _STATUS_HEALTH_COLOR="$C_Error"
    fi
}

# __model_status_identity <port> <expected-file> — set _STATUS_SERVING /
# _STATUS_IDENTITY (match|mismatch|unknown) from the identity witness.
function __model_status_identity() {
    _STATUS_SERVING=""
    _STATUS_IDENTITY=unknown
    [[ -n "${2:-}" ]] || return 0
    local _rc=0
    _STATUS_SERVING=$(__llm_serving_identity "$1" "$2") || _rc=$?
    case "$_rc" in
        0) _STATUS_IDENTITY=match ;;
        1) _STATUS_IDENTITY=mismatch ;;
        *) _STATUS_IDENTITY=unknown ;;
    esac
}

# __model_status_basalt <output-mode> <active-file> — status for a .basalt
# active row, from the lane's own /health on BASALT_PORT.
function __model_status_basalt() {
    local output_mode="$1" _status_active=""
    [[ -f "$ACTIVE_LLM_FILE" ]] && _status_active=$(< "$ACTIVE_LLM_FILE")
    [[ "${_status_active,,}" == *.basalt ]] || return 1
    local _b_entry="" _b_num="" _b_name="" _b_file="" _b_size="" _b_rest=""
    # swallow-ok: an unregistered pack still reports its file and health below
    _b_entry=$(__llm_registry_entry_by_file "$_status_active" 2>/dev/null || true)
    if [[ -n "$_b_entry" ]]
    then
        IFS='|' read -r _b_num _b_name _b_file _b_size _b_rest <<< "$_b_entry"
    fi
    local _b_online=0
    __model_basalt_health_ok && _b_online=1
    # Identity witness: loaded:true proves a pack serves, not WHICH pack.
    local _b_serving="" _b_identity=unknown
    if (( _b_online == 1 ))
    then
        __model_status_identity "${BASALT_PORT:-18095}" "$_status_active"
        _b_serving="$_STATUS_SERVING"
        _b_identity="$_STATUS_IDENTITY"
    fi
    if [[ "$output_mode" == "json" ]]
    then
        local _online_json=false _health_json=UNHEALTHY
        if (( _b_online == 1 )); then _online_json=true; _health_json=OK; fi
        [[ "$_b_identity" == "mismatch" ]] && _health_json=MISMATCH
        printf '{"online":%s,"port":%s,"engine":"basalt","active_num":"%s",' \
            "$_online_json" "${BASALT_PORT:-18095}" "$(__llm_json_escape "$_b_num")"
        printf '"active_name":"%s","active_file":"%s","size":"%s","health":"%s",' \
            "$(__llm_json_escape "$_b_name")" "$(__llm_json_escape "$_status_active")" \
            "$(__llm_json_escape "$_b_size")" "$_health_json"
        printf '"serving_file":"%s","identity":"%s"}\n' \
            "$(__llm_json_escape "$_b_serving")" "$_b_identity"
        return 0
    fi
    if [[ "$output_mode" == "plain" ]]
    then
        printf '%s\n' "online=$_b_online"
        printf '%s\n' "port=${BASALT_PORT:-18095}"
        printf '%s\n' "engine=basalt"
        printf '%s\n' "active_num=$_b_num"
        printf '%s\n' "active_name=$_b_name"
        printf '%s\n' "active_file=$_status_active"
        printf '%s\n' "size=$_b_size"
        printf '%s\n' "serving_file=$_b_serving"
        printf '%s\n' "identity=$_b_identity"
        return 0
    fi
    if (( _b_online == 1 )) && [[ "$_b_identity" == "mismatch" ]]
    then
        __tac_info "Status" \
            "[identity mismatch: recorded active $_status_active but :${BASALT_PORT:-18095} serves '${_b_serving}']" \
            "$C_Error"
    elif (( _b_online == 1 ))
    then
        __tac_info "Active" \
            "#${_b_num} ${_b_name} (${_b_size}) — basalt :${BASALT_PORT:-18095}/v1" \
            "$C_Success"
    else
        __tac_info "Status" \
            "[Basalt pack recorded active but not answering on :${BASALT_PORT:-18095}]" \
            "$C_Warning"
    fi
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

    { __model_status_basalt "$output_mode" || __model_status_fermion "$output_mode"; } && return 0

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
        __model_status_health "${file:-}"
        local health_label="$_STATUS_HEALTH_LABEL" health_color="$_STATUS_HEALTH_COLOR"
        local _serving_file="$_STATUS_SERVING" _identity="$_STATUS_IDENTITY"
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
            printf '"serving_file":"%s",' "$(__llm_json_escape "$_serving_file")"
            printf '"identity":"%s",' "$_identity"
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
            printf '%s\n' "serving_file=$_serving_file"
            printf '%s\n' "identity=$_identity"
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
        if [[ "$_identity" == "mismatch" ]]
        then
            __tac_info "Serving" \
                "[identity mismatch: recorded active ${file} but :$LLM_PORT serves '${_serving_file}']" \
                "$C_Error"
        fi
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
        _llama_build _llama_build_prev _gpu_carve _moe_placement _engram pack_sha256 _spec_sampling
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
        _ctx_policy _llama_build _llama_build_prev _gpu_carve _moe_placement _engram \
        pack_sha256 _spec_sampling <<< "$entry"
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
    local _info_engine _img_summary="" _img_cert="" _img_secs="" _img_verdict="" _img_stamp=""
    _info_engine="$(__model_engine_disp "$backend" "$name" "$file" "$arch")"
    if [[ "$_info_engine" == "comfyui" ]]
    then
        _img_summary="$(__model_image_autotune_summary "$name" "$file")"
        if [[ -n "$_img_summary" ]]
        then
            IFS=$'\t' read -r _img_cert _img_secs _img_verdict _img_stamp <<< "$_img_summary"
        fi
    fi
    if __model_is_basalt_row "$backend" "$file"
    then
        __tac_info "engine" "basalt (bin/basalt-lane.sh, port ${BASALT_PORT:-18095})" "$C_Text"
        __tac_info "pack_sha256" "${pack_sha256:-not recorded — model scan --hash-basalt records it}" "$C_Text"
    elif __model_is_fermion_row "$backend" "$file"
    then
        local _info_fport="${FERMION_PORT:-18096}" # box-literal-ok: lane default
        __tac_info "engine" "fermion (bin/fermion-lane.sh, port ${_info_fport})" "$C_Text"
    elif [[ "$_info_engine" == "comfyui" ]]
    then
        __tac_info "engine" \
            "comfyui (image creator; 'model use $num' checks/starts ComfyUI at $(__model_comfyui_url), no llama lane)" \
            "$C_Text"
    fi
    __tac_info "mmap_mode" "${mmap_mode:-auto}" "$C_Text"
    __tac_info "flash_attn" "${flash_attn:-on}" "$C_Text"
    if [[ "$_info_engine" == "comfyui" && -n "$_img_secs" ]]
    then
        __tac_info "tps" "${_img_secs}s/image (image lane; not tok/s)" "$C_Text"
    else
        __tac_info "tps" "${tps:--}" "$C_Text"
    fi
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
    # spec_draft_sampling (53): printed only when the sweep recorded a mode.
    [[ -n "${_spec_sampling:-}" ]] && __tac_info "spec_draft_sampling" "${_spec_sampling}" "$C_Text"
    if [[ "$_info_engine" == "comfyui" && -n "$_img_cert" ]]
    then
        __tac_info "autotuned" \
            "yes (image lane: ${_img_cert} certified${_img_secs:+, ${_img_secs}s/image})" \
            "$C_Text"
        __tac_info "image_autotune" \
            "${_img_verdict} [report $(__model_image_autotune_latest)${_img_stamp:+, stamp ${_img_stamp}}]" \
            "$C_Text"
    elif [[ "$_info_engine" == "comfyui" ]]
    then
        __tac_info "autotuned" "no (image lane: run 'model autotune $num')" "$C_Text"
    else
        __tac_info "autotuned" "${autotuned:-no}" "$C_Text"
    fi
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
        _ev_filter+='((.summary.flaky_cases // []) | length), '
        _ev_filter+='((.summary.invalid_subcodes // {}) | to_entries | map(.value) | add // 0)] | @tsv'
        # swallow-ok: an unreadable outcomes artefact omits the eval_accuracy line in model info
        _ev_row=$(jq -r "$_ev_filter" "$_eval_out" 2>/dev/null) || _ev_row=""
        if [[ -n "$_ev_row" ]]
        then
            local _ev_acc _ev_ok _ev_wrong _ev_abs _ev_inv _ev_cases _ev_flaky _ev_inv_sub
            IFS=$'\t' read -r _ev_acc _ev_ok _ev_wrong _ev_abs _ev_inv _ev_cases _ev_flaky _ev_inv_sub <<< "$_ev_row"
            if [[ "$_ev_acc" =~ ^[0-9]+([.][0-9]+)?$ ]]
            then
                local _ev_pct _ev_detail
                _ev_pct=$(awk -v a="$_ev_acc" 'BEGIN{printf "%d%%", a*100+0.5}')
                _ev_detail="${_ev_ok:-?} ok · ${_ev_wrong:-?} wrong"
                _ev_detail+=" · ${_ev_abs:-?} abstain · ${_ev_inv:-?} invalid / ${_ev_cases:-?}"
                if [[ "${_ev_inv_sub:-}" =~ ^[0-9]+$ ]] && (( _ev_inv_sub > 0 ))
                then
                    _ev_detail+=" (${_ev_inv_sub} echo/repetition)"
                fi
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
# Bench subsystem (scripts/11g-llm-bench.sh) — lazy-loaded when 11e is sourced standalone.
# ---------------------------------------------------------------------------
if ! declare -F __model_bench >/dev/null 2>&1
then
    _llm_bench_mod="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/11g-llm-bench.sh"
    if [[ -f "$_llm_bench_mod" ]]
    then
        # shellcheck source=11g-llm-bench.sh
        source "$_llm_bench_mod"
    fi
fi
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

    # swallow-ok: missing default file leaves default_file empty for doctor checks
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
    if command -v systemctl >/dev/null 2>&1
    then
        # swallow-ok: inactive/disabled watchdog timer returns non-zero cleanly (watchdog_active stays 0)
        if systemctl --user is-active --quiet "${LLM_BENCH_WATCHDOG_TIMER:-llama-watchdog.timer}" 2>/dev/null
        then
            watchdog_active=1
        fi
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
        # swallow-ok: absent or corrupt active-model entry leaves active_known=0 for doctor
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
    # Active != default is a footgun (no-arg serve swaps loaded -> default),
    # not a cosmetic display difference: count it.
    local active_default_diverge=0
    if [[ -n "$active_num" && -n "$default_file" ]]
    then
        local _active_file=""
        IFS='|' read -r _ _ _active_file _ <<< "$active_entry"
        [[ "$_active_file" != "$default_file" ]] && active_default_diverge=1
    fi
    (( active_default_diverge == 0 )) || ((++issues))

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
        printf '"active_default_diverge":%s,' "$([[ $active_default_diverge -eq 1 ]] && echo true || echo false)"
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
        printf '%s\n' "active_default_diverge=$active_default_diverge"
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
    if (( active_default_diverge ))
    then
        __tac_info "Active vs Default" \
            "[DIVERGE loaded #${active_num} != default; no-arg serve swaps]" "$C_Warning"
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
        # A .basalt or .weights pack has no llama.cpp tps to rank; `model list` shows it.
        __model_is_basalt_row "$backend" "$file" && continue
        __model_is_fermion_row "$backend" "$file" && continue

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
# __model_delete_locked <target> <file> <name> — the delete body; caller
# holds the registry lock (via __llm_registry_with_lock).  Rechecks that
# row <target> still names <file> and that <file> has not become the
# default/active model since the confirmation, then removes the files
# and renumbers in the same hold, so no writer can renumber between
# the file rm and the row removal.
function __model_delete_locked() {
    local target="$1" file="$2" name="$3"
    local entry _n _name _file _rest
    entry=$(__llm_registry_entry_by_num "$target")
    IFS='|' read -r _n _name _file _rest <<< "$entry"
    if [[ "$_file" != "$file" ]]
    then
        __tac_info "Error" \
            "[REFUSING delete: row #${target} now names ${_file:-nothing}, not ${file} -" \
            "the registry changed since confirmation; nothing deleted]" \
            "$C_Error"
        return 1
    fi
    local _def_file=""
    # swallow-ok: missing default-model file leaves _def_file empty so delete proceeds
    _def_file=$(__llm_default_file 2>/dev/null || true)
    if [[ -n "$_def_file" && "$file" == "$_def_file" ]]
    then
        __tac_info "Error" \
            "[#${target} ${name} is now the default LLM - change the default first]" \
            "$C_Error"
        return 1
    fi
    local active_file=""
    # swallow-ok: absent pointer file means no model is currently recorded as active
    active_file=$(cat "$ACTIVE_LLM_FILE" 2>/dev/null || true)
    if [[ -n "$active_file" && "$file" == "$active_file" ]]
    then
        __tac_info "Error" \
            "[REFUSING delete: ${file} became the active model since confirmation]" \
            "$C_Error"
        return 1
    fi
    local -a _del_files=()
    mapfile -t _del_files < <(__model_row_files "$LLAMA_MODEL_DIR" "$file")
    if (( ${#_del_files[@]} > 0 ))
    then
        # swallow-ok: failure branch explicitly reports permission denied and returns 1
        if rm -f "${_del_files[@]}" 2>/dev/null
        then
            __tac_info "File" "[DELETED]" "$C_Success"
        else
            __tac_info "File" "[DELETE FAILED - permission denied]" "$C_Error"
            return 1
        fi
    fi
    local remaining _renum_rc=0
    remaining=$(__renumber_registry "$target") || _renum_rc=$?
    if (( _renum_rc != 0 ))
    then
        __tac_info "Registry" \
            "[RENUMBER FAILED (rc ${_renum_rc}) - the file is deleted but row " \
            "#${target} was NOT removed; fix the registry by hand]" \
            "$C_Error"
        return 1
    fi
    __tac_info "Registry" "[Removed and renumbered - ${remaining} models remain]" "$C_Success"
}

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
            --help|-h|help)
                echo "Usage: model delete [--dry-run] <number>"
                return 0
                ;;
            -*)
                # An unknown flag must not become the target: `model delete
                # --bogus 3` used to silently delete row 3 (P1 UX guard).
                __tac_info "Error" "[unknown model delete option: '$1']" "$C_Error"
                return 2  # 2 = unknown model delete option
                ;;
            *)
                if [[ -n "$target" ]]
                then
                    __tac_info "Error" \
                        "[model delete takes one number: '$target' and '$1']" "$C_Error"
                    return 2  # 2 = too many model delete arguments
                fi
                target="$1"
                ;;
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
    # swallow-ok: missing default-model file leaves _del_def_file empty so delete proceeds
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

    # File rm + renumber under ONE registry-lock hold, with the row
    # identity rechecked inside it (__model_delete_locked): unlocked,
    # a scan between the confirmation and here could renumber the
    # registry so the rm took this file and the renumber removed a
    # different model's row.  A missing lock helper refuses by name
    # rather than deleting unlocked.
    if ! declare -F __llm_registry_with_lock >/dev/null 2>&1
    then
        __tac_info "Error" \
            "[REFUSING delete: __llm_registry_with_lock is not loaded -" \
            "the file and row cannot be removed atomically; nothing deleted]" \
            "$C_Error"
        return 1
    fi
    __llm_registry_with_lock "$LLM_REGISTRY" \
        __model_delete_locked "$target" "$file" "$name"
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

    # The cache root IS the store (Wayne, 2026-12-11): a bare hub call still lands inside.
    export HF_HOME="${HF_HOME:-$LLAMA_MODEL_DIR}"
    export HF_HUB_CACHE="${HF_HUB_CACHE:-$HF_HOME}"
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
        # swallow-ok: df query failure defaults d_used_bytes to 0 before download check
        d_used_bytes=$(df -B1 --output=used "$LLAMA_DRIVE_ROOT" 2>/dev/null | awk 'NR==2{print $1+0}')
        d_used_bytes=${d_used_bytes:-0}
        local d_total_now
        # swallow-ok: df query failure falls back to LLAMA_DRIVE_SIZE budget constant
        d_total_now=$(df -B1 --output=size "$LLAMA_DRIVE_ROOT" 2>/dev/null | awk 'NR==2{print $1+0}')
        d_total_now=${d_total_now:-$LLAMA_DRIVE_SIZE}
        local d_avail_bytes=$(( d_total_now - d_used_bytes ))
        (( d_avail_bytes < 0 )) && d_avail_bytes=0

        if [[ "$d_avail_bytes" =~ ^[0-9]+$ ]]
        then
            local remote_size _hf_hdrs
            local _hf_url="https://huggingface.co"
            _hf_url+="/${dl_repo}/resolve/main/${dl_file}"
            # swallow-ok: remote HEAD probe failure skips optional pre-flight space check
            _hf_hdrs=$(curl -sfI --max-time 10 "$_hf_url" 2>/dev/null || true)
            remote_size=$(awk 'BEGIN{IGNORECASE=1} /^content-length:/ {sub(/\r$/,"",$2); print $2; exit}' <<< "$_hf_hdrs")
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

        # <model>/<QUANT>/ is the store's convention (Wayne, 2026-12-11).  The pull form
        # derives from the include pattern (which carries the quant), the direct form
        # from the file name; an underivable target is a FAIL row, never a guess.
        local _dl_source="$dl_file" _dl_pair="" _dl_target="" _dl_dest=""
        (( _use_llm_pull )) && _dl_source="$_dl_pattern"
        if ! _dl_pair="$(__model_download_target "$dl_repo" "$_dl_source")"
        then
            ((++fail))
            continue
        fi
        _dl_target="${_dl_pair%%|*}"
        _dl_dest="${_dl_pair#*|}"

        __tac_info "Downloading" "$dl_repo ${ARROW_R} $_dl_pattern" "$C_Highlight"
        if (( _use_llm_pull ))
        then
            local _pull_bin
            # swallow-ok: absent llm-pull on PATH falls back to the repo's bin/llm-pull below
            _pull_bin="$(command -v llm-pull 2>/dev/null || true)"
            [[ -z "$_pull_bin" && -x "${TACTICAL_REPO_ROOT:-}/bin/llm-pull" ]] \
                && _pull_bin="${TACTICAL_REPO_ROOT}/bin/llm-pull"
            if [[ -n "$_pull_bin" ]] \
               && LLM_MODELS_DIR="$LLAMA_MODEL_DIR" LLM_PULL_TARGET="$_dl_target" \
                  "$_pull_bin" "$dl_repo" "$_dl_pattern"
            then
                __tac_info "OK" "$_dl_pattern" "$C_Success"
                ((++ok))
            else
                __tac_info "FAIL" "$dl_repo $_dl_pattern" "$C_Error"
                ((++fail))
            fi
        elif hf download "$dl_repo" "$dl_file" --local-dir "$_dl_dest"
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

# __tac_hf_target <repo> [<include>] [<name>...] — <model>/<QUANT>, or a named refusal.
# The derivation lives ONCE in tools/hf_local.py; this is the shell adapter used by
# `model download` (11e), the `hf` wrapper (04-aliases) and anything else that needs it.
function __tac_hf_target() {
    local _repo="$1" _include="$2" _root="${TACTICAL_REPO_ROOT:-}" _py=""
    shift 2
    if [[ -z "$_root" ]]
    then
        __tac_info "Error" "TACTICAL_REPO_ROOT is not set, so tools/hf_local.py cannot be found" "$C_Error"
        return 1
    fi
    if declare -F _tac_python_path >/dev/null 2>&1
    then
        _py="$(_tac_python_path "$_root")" || return 1
    else
        _py="$(command -v python3)"
    fi
    if [[ -z "$_py" ]]
    then
        __tac_info "Error" "no python3 to derive <model>/<QUANT>" "$C_Error"
        return 1
    fi
    local -a _cmd=(--target "$_repo")
    [[ -n "$_include" ]] && _cmd+=(--include "$_include")
    (( $# > 0 )) && _cmd+=("$@")
    PYTHONPATH="${_root}${PYTHONPATH:+:$PYTHONPATH}" "$_py" -m tools.hf_local "${_cmd[@]}"
}

# __model_download_target <repo> <file-or-pattern> — "<target>|<dest>", created, or a
# named FAIL.  Keeps `model download` inside the function-length budget while giving
# every caller the SAME derivation (tools/hf_local.py through __tac_hf_target).
function __model_download_target() {
    local _repo="$1" _source="$2" _target="" _dest=""
    if ! _target="$(__tac_hf_target "$_repo" "" "$_source")"
    then
        __tac_info "FAIL" \
            "$_repo $_source — cannot derive <model>/<QUANT>; name the files or pass --local-dir" \
            "$C_Error"
        return 1
    fi
    _dest="$LLAMA_MODEL_DIR/$_target"
    if ! mkdir -p "$_dest"
    then
        __tac_info "FAIL" "$_repo $_source — cannot create $_dest" "$C_Error"
        return 1
    fi
    printf '%s|%s\n' "$_target" "$_dest"
}

# ---------------------------------------------------------------------------
# __model_archive_locked <target> <file> <name> — the archive body;
# caller holds the registry lock.  Same recheck contract as
# __model_delete_locked: the row must still name the confirmed file
# and it must not have become default/active, then the mv and the
# renumber happen in the same hold.
function __model_archive_locked() {
    local target="$1" file="$2" name="$3"
    local archive_dir="$LLAMA_ARCHIVE_DIR"
    local entry _n _name _file _rest
    entry=$(__llm_registry_entry_by_num "$target")
    IFS='|' read -r _n _name _file _rest <<< "$entry"
    if [[ "$_file" != "$file" ]]
    then
        __tac_info "Error" \
            "[REFUSING archive: row #${target} now names ${_file:-nothing}, not ${file} -" \
            "the registry changed since confirmation; nothing moved]" \
            "$C_Error"
        return 1
    fi
    local _def_file=""
    # swallow-ok: missing default-model file leaves _def_file empty so archive proceeds
    _def_file=$(__llm_default_file 2>/dev/null || true)
    if [[ -n "$_def_file" && "$file" == "$_def_file" ]]
    then
        __tac_info "Error" \
            "[#${target} ${name} is now the default LLM - change the default first]" \
            "$C_Error"
        return 1
    fi
    local active_file=""
    # swallow-ok: absent pointer file means no model is currently recorded as active
    active_file=$(cat "$ACTIVE_LLM_FILE" 2>/dev/null || true)
    if [[ -n "$active_file" && "$file" == "$active_file" ]]
    then
        __tac_info "Error" \
            "[REFUSING archive: ${file} became the active model since confirmation]" \
            "$C_Error"
        return 1
    fi
    mkdir -p "$archive_dir"
    local -a _arc_files=()
    mapfile -t _arc_files < <(__model_row_files "$LLAMA_MODEL_DIR" "$file")
    if (( ${#_arc_files[@]} > 0 ))
    then
        # swallow-ok: failure branch explicitly reports move error and returns 1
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
    local remaining _renum_rc=0
    remaining=$(__renumber_registry "$target") || _renum_rc=$?
    if (( _renum_rc != 0 ))
    then
        __tac_info "Registry" \
            "[RENUMBER FAILED (rc ${_renum_rc}) - the file is archived but row " \
            "#${target} was NOT removed; fix the registry by hand]" \
            "$C_Error"
        return 1
    fi
    __tac_info "Registry" "[Archived and renumbered - ${remaining} models remain]" "$C_Success"
}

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
            --help|-h|help)
                echo "Usage: model archive [--dry-run] <number>"
                return 0
                ;;
            -*)
                # An unknown flag must not become the target: `model archive
                # --bogus 3` used to silently archive row 3 (P1 UX guard).
                __tac_info "Error" "[unknown model archive option: '$1']" "$C_Error"
                return 2  # 2 = unknown model archive option
                ;;
            *)
                if [[ -n "$target" ]]
                then
                    __tac_info "Error" \
                        "[model archive takes one number: '$target' and '$1']" "$C_Error"
                    return 2  # 2 = too many model archive arguments
                fi
                target="$1"
                ;;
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
    # swallow-ok: missing default-model file leaves _arc_def_file empty so archive proceeds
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

    # File mv + renumber under ONE registry-lock hold, identity
    # rechecked inside it — see __model_delete for the race this
    # closes.  A missing lock helper refuses by name.
    if ! declare -F __llm_registry_with_lock >/dev/null 2>&1
    then
        __tac_info "Error" \
            "[REFUSING archive: __llm_registry_with_lock is not loaded -" \
            "the file and row cannot be moved atomically; nothing moved]" \
            "$C_Error"
        return 1
    fi
    __llm_registry_with_lock "$LLM_REGISTRY" \
        __model_archive_locked "$target" "$file" "$name"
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
            --benchmark|--held-out|--prompt-set|--notes)
                # A trailing flag with no value must not reach the shift 2:
                # with one argument left the shift fails, $# never drops,
                # and this loop spins forever (P1 UX guard).
                if [[ $# -lt 2 ]]
                then
                    __tac_info "Error" \
                        "[register-trained $_arg needs a value]" "$C_Error"
                    return 2  # 2 = missing option value
                fi
                case "$_arg" in
                    --benchmark)  benchmark="$2" ;;
                    --held-out)   held_out="$2" ;;
                    --prompt-set) prompt_set="$2" ;;
                    --notes)      notes="$2" ;;
                esac
                shift 2
                ;;
            --help|-h)    __model_usage; return 0 ;;
            -*)
                # An unknown flag must not become the target file.
                __tac_info "Error" \
                    "[unknown register-trained option: '$_arg']" "$C_Error"
                return 2  # 2 = unknown register-trained option
                ;;
            *)
                if [[ -n "$target" ]]
                then
                    __tac_info "Error" \
                        "[register-trained takes one file: '$target' and '$_arg']" \
                        "$C_Error"
                    return 2  # 2 = too many register-trained arguments
                fi
                target="$_arg"; shift ;;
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

# __model_no_arg_guard <arm> <usage> [args...] — gate for dispatcher arms
# that take no arguments. Returns 0 to proceed, 1 when --help/-h/help was
# the sole argument and usage has been printed (caller returns 0), 2 when
# extra arguments were rejected by name (caller returns 2). `model stop
# --help` must never stop the server (P1 fix 7).
function __model_no_arg_guard() {
    local _arm="$1" _usage="$2"
    shift 2
    if (( $# == 0 ))
    then
        return 0
    fi
    if (( $# == 1 )) && [[ "$1" == "--help" || "$1" == "-h" || "$1" == "help" ]]
    then
        echo "Usage: $_usage"
        return 1
    fi
    __tac_info "Error" "[model $_arm takes no arguments: $*]" "$C_Error"
    echo "Usage: $_usage"
    return 2  # 2 = invalid CLI usage
}

# __model_edit_distance <a> <b> — Levenshtein distance between two words,
# printed. Small inputs only (subcommand names); no external process.
function __model_edit_distance() {
    local _a="$1" _b="$2" _i _j _cost _del _ins _sub _min
    local -a _ed_prev=() _ed_cur=()
    for (( _j = 0; _j <= ${#_b}; _j++ ))
    do
        _ed_prev[_j]=$_j
    done
    for (( _i = 1; _i <= ${#_a}; _i++ ))
    do
        _ed_cur[0]=$_i
        for (( _j = 1; _j <= ${#_b}; _j++ ))
        do
            if [[ "${_a:_i-1:1}" == "${_b:_j-1:1}" ]]
            then
                _cost=0
            else
                _cost=1
            fi
            _del=$(( _ed_prev[_j] + 1 ))
            _ins=$(( _ed_cur[_j-1] + 1 ))
            _sub=$(( _ed_prev[_j-1] + _cost ))
            _min=$_del
            if (( _ins < _min )); then _min=$_ins; fi
            if (( _sub < _min )); then _min=$_sub; fi
            _ed_cur[_j]=$_min
        done
        _ed_prev=("${_ed_cur[@]}")
    done
    printf '%s\n' "${_ed_prev[${#_b}]}"
}

# __model_suggest_arm <typed> — print the closest model subcommand when one
# is plausibly what was meant (edit distance <= 2, or a >= 3 character
# prefix of an arm); print nothing when no arm is close, so the caller
# names the typo without inventing a suggestion.
function __model_suggest_arm() {
    local _typed="$1" _arm _dist _best="" _best_dist=99
    local -a _arms=(scan list default use stop status lanes doctor recommend
        ctx-check info report eval bench autotune bench-diff bench-compare
        bench-latest bench-history bench-trend delete download
        register-trained archive token-plan-quota tp-quota tpq)
    for _arm in "${_arms[@]}"
    do
        _dist=$(__model_edit_distance "$_typed" "$_arm")
        if (( ${#_typed} >= 3 )) && [[ "$_arm" == "$_typed"* ]]
        then
            # A true prefix outranks a merely close word: bench-l means
            # bench-latest, not bench (edit distance 2 the other way).
            if (( _dist > 1 )); then _dist=1; fi
        fi
        if (( _dist < _best_dist ))
        then
            _best_dist=$_dist
            _best="$_arm"
        fi
    done
    if (( _best_dist <= 2 ))
    then
        printf '%s\n' "$_best"
    fi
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


# __llm_build_rollback_tree <build_dir> <prev_dir> — restore the moved-aside
# tree after a failed build. A fresh move followed by pull/arch/configure/
# build failure left no llama-server at the lane path (2026-12-20); the
# partial new tree is kept beside it, never deleted.
function __llm_build_rollback_tree() {
    local _bd="$1" _prev="$2"
    [[ -n "$_prev" && -d "$_prev" ]] || return 0
    if [[ -e "$_bd" ]]
    then
        mv "$_bd" "${_bd}.failed-$(date +%Y%m%d%H%M%S)" || return 1
    fi
    mv "$_prev" "$_bd" || return 1
    __tac_info "Fresh" "build failed — previous tree restored from ${_prev}" "$C_Warning"
}

# __model_partition_rows <args...> — split numeric selectors into Basalt rows
# (_PART_BASALT) and everything else (_PART_OTHER: GGUF rows, text selectors,
# flags). Mixed lists used to drop rows silently: a Basalt first row returned
# after itself, a Basalt later row was handed to the GGUF clean-room, which
# refuses it. Every named row must reach its own engine exactly once.
function __model_partition_rows() {
    _PART_BASALT=()
    _PART_FERMION=()
    _PART_IMAGE=()
    _PART_OTHER=()
    local _a
    for _a in "$@"
    do
        if [[ "$_a" =~ ^[0-9]+$ ]] && __model_basalt_row_is "$_a"
        then
            _PART_BASALT+=("$_a")
        elif [[ "$_a" =~ ^[0-9]+$ ]] && __model_fermion_row_is "$_a"
        then
            _PART_FERMION+=("$_a")
        elif [[ "$_a" =~ ^[0-9]+$ ]] && __model_image_row_is "$_a"
        then
            _PART_IMAGE+=("$_a")
        else
            _PART_OTHER+=("$_a")
        fi
    done
}

# Interactive CLI dispatcher for LLM model management (`model`).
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
            local _use_ctx="" _use_idle="" _use_rc=0
            local _use_num="${1:-}"
            # swallow-ok: shifting past the arguments is a no-op with nothing to report
            shift 2>/dev/null || true
            while [[ $# -gt 0 ]]
            do
                case "$1" in
                    --ctx-size=*|--ctx=*)
                        _use_ctx="${1#*=}"
                        if [[ ! "$_use_ctx" =~ ^[0-9]+$ ]]
                        then
                            __tac_info "Error" "[--ctx-size needs a whole number of tokens]" "$C_Error"
                            return 1
                        fi
                        shift
                        ;;
                    --ctx-size|--ctx)
                        if [[ $# -lt 2 || ! "$2" =~ ^[0-9]+$ ]]
                        then
                            __tac_info "Error" \
                                "[--ctx-size needs a whole number of tokens]" "$C_Error"
                            return 1
                        fi
                        _use_ctx="$2"
                        shift 2
                        ;;
                    --idle-timeout|--idle)
                        if [[ $# -lt 2 ]]
                        then
                            __tac_info "Error" \
                                "[--idle-timeout needs a whole number of seconds]" "$C_Error"
                            return 1
                        fi
                        _use_idle="$2"
                        shift 2
                        ;;
                    *)
                        __tac_info "Error" \
                            "[unknown model use argument: $1]" "$C_Error"
                        return 1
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
            _use_rc=$?
            # One-shot overrides: a ctx/idle meant for this activation must
            # not leak into the next one through the exported variables.
            unset TAC_CTX_SIZE TAC_IDLE_TIMEOUT
            return "$_use_rc"
            ;;

        stop)
            local _guard_rc=0
            __model_no_arg_guard stop "model stop" "$@" || _guard_rc=$?
            if (( _guard_rc == 1 )); then return 0; fi
            if (( _guard_rc != 0 )); then return 2; fi  # 2 = usage error from guard
            __model_stop
            ;;

        status)
            __model_status "${1:-}"
            ;;

        lanes)
            local _guard_rc=0
            __model_no_arg_guard lanes "model lanes" "$@" || _guard_rc=$?
            if (( _guard_rc == 1 )); then return 0; fi
            if (( _guard_rc != 0 )); then return 2; fi  # 2 = usage error from guard
            # SWITCH-CONSOLE-METRICS-001: the lane-health surface for the two
            # Prometheus counters the resident lanes now expose.  Lives in the
            # telemetry module because it reads the endpoint, not the registry.
            __llm_lanes_report
            ;;

        doctor)
            __model_doctor "${1:-}"
            ;;

        recommend)
            local _guard_rc=0
            __model_no_arg_guard recommend "model recommend" "$@" || _guard_rc=$?
            if (( _guard_rc == 1 )); then return 0; fi
            if (( _guard_rc != 0 )); then return 2; fi  # 2 = usage error from guard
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
                    echo "Basalt rows: outcome cases + contract probes against the pack lane (Spark-only;"
                    echo "  elsewhere a structured skipped report, rc 0). No selectors = all rows."
                    echo "Artefacts write to \$LLM_STATE_DIR/evals/ and \$LLM_STATE_DIR/outcomes/."
                    echo "Knobs: LLM_BENCH_OUTCOMES_REPEAT (default 1), LLM_BENCH_CONTRACT_REPEAT (default 3)."
                    echo "View results with: model list | model info N | model report"
                    return 0
                    ;;
                *)
                    # Eval must never autotune: GGUF rows go to the bench
                    # eval-only harness, Basalt rows to their own lane
                    # capability eval (Spark-only fail-soft, structured
                    # report) — never to the KV sweep bench dispatch uses.
                    __model_eval_rows "$@"
                    return $?
                    ;;
            esac
            ;;

        bench)
            # Snapshot the eval env before the flag loop exports into it;
            # every exit below restores it, failure included, so a one-shot
            # --eval-only cannot leak into later benches (P1 fix 6).
            local _bench_env_eval_set _bench_env_eval_val
            local _bench_env_only_set _bench_env_only_val _bench_arm_rc=0
            __model_bench_env_save _bench_env_eval_set _bench_env_eval_val \
                _bench_env_only_set _bench_env_only_val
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
                    echo "       model bench --compare [NEW.tsv [OLD.tsv]] [--band=N]"
                    echo "       model bench --status   (who is running, doing what; rc 3 while live)"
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
                    echo "  model bench --compare        (newest vs previous TSV; flags moves >25%)"
                    echo "  model bench --compare old.tsv --band=15   (that baseline vs the newest)"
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
                    __model_bench_env_restore "$_bench_env_eval_set" \
                        "$_bench_env_eval_val" "$_bench_env_only_set" \
                        "$_bench_env_only_val"
                    return 0
                    ;;
                --compare|compare|--check|check|--status|status)
                    __model_bench_query "$@"
                    _bench_arm_rc=$?
                    __model_bench_env_restore "$_bench_env_eval_set" "$_bench_env_eval_val" \
                        "$_bench_env_only_set" "$_bench_env_only_val"
                    return "$_bench_arm_rc"
                    ;;
            esac
            __model_partition_rows "$@"
            if (( ${#_PART_BASALT[@]} > 0 || ${#_PART_FERMION[@]} > 0 ))
            then
                if [[ "${LLM_BENCH_EVAL_ONLY:-}" == "1" ]]
                then
                    # Eval-only must never autotune a pack: same dispatch
                    # as `model eval`, aggregated exit code.
                    __model_eval_rows "$@"
                    _bench_arm_rc=$?
                    __model_bench_env_restore "$_bench_env_eval_set" \
                        "$_bench_env_eval_val" "$_bench_env_only_set" \
                        "$_bench_env_only_val"
                    return "$_bench_arm_rc"
                fi
                local _bench_rc=0 _brow _bfile _b_rc=0 _frow _ffile _f_rc=0
                if (( ${#_PART_OTHER[@]} > 0 ))
                then
                    __model_bench "${_PART_OTHER[@]}" || _bench_rc=$?
                fi
                for _brow in "${_PART_BASALT[@]}"
                do
                    _bfile=$(awk -F'|' -v n="$_brow" '$1 == n {print $3; exit}' "$LLM_REGISTRY")
                    _b_rc=0
                    __model_basalt_autotune "$_brow" "$(__model_basalt_row_kv "$_bfile")" \
                        || _b_rc=$?
                    _bench_rc=$(__model_aggregate_rc "$_bench_rc" "$_b_rc")
                done
                for _frow in "${_PART_FERMION[@]}"
                do
                    _ffile=$(awk -F'|' -v n="$_frow" '$1 == n {print $3; exit}' "$LLM_REGISTRY")
                    _f_rc=0
                    __model_fermion_autotune "$_frow" "$(__model_fermion_row_kv "$_ffile")" \
                        || _f_rc=$?
                    _bench_rc=$(__model_aggregate_rc "$_bench_rc" "$_f_rc")
                done
            __model_bench_env_restore "$_bench_env_eval_set" "$_bench_env_eval_val" \
                "$_bench_env_only_set" "$_bench_env_only_val"
                return "$_bench_rc"
            fi
            if [[ "${LLM_BENCH_EVAL_ONLY:-}" == "1" ]] && (( $# == 0 ))
            then
                # No selectors = every row, Basalt/Fermion packs included.
                __model_eval_rows
                _bench_arm_rc=$?
            __model_bench_env_restore "$_bench_env_eval_set" "$_bench_env_eval_val" \
                "$_bench_env_only_set" "$_bench_env_only_val"
                return "$_bench_arm_rc"
            fi
            __model_bench "$@"
            _bench_arm_rc=$?
            if (( $# == 0 && _bench_arm_rc != 3 && _bench_arm_rc != 4 && _bench_arm_rc != 7 ))
            then
                local _alt_bench_rc=0
                __model_bench_untuned_alt_rows || _alt_bench_rc=$?
                _bench_arm_rc=$(__model_aggregate_rc "$_bench_arm_rc" "$_alt_bench_rc")
            fi
            __model_bench_env_restore "$_bench_env_eval_set" "$_bench_env_eval_val" \
                "$_bench_env_only_set" "$_bench_env_only_val"
            return "$_bench_arm_rc"
            ;;

        autotune)
            # Help first: asking for usage must not clear the shell's traps.
            if [[ "${1:-}" == "--help" || "${1:-}" == "-h" || "${1:-}" == "help" ]]
            then
                __model_autotune_help
                return 0
            fi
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
                # --all-but-done is the GGUF sweep only; Basalt packs were
                # never reached by "autotune all". Run each pack row through
                # its own KV sweep unless a stop says restart first: exit 3
                # (adapter) and exit 4 (cycle chunk/budget — the wrapper has
                # armed a restart for the deferred GGUF rows, so a Basalt
                # sweep started now would be killed by that restart).
                if (( _at_rc != 3 && _at_rc != 4 )) && [[ -n "${LLM_REGISTRY:-}" && -f "$LLM_REGISTRY" ]]
                then
                    local _at_brow
                    while IFS= read -r _at_brow
                    do
                        [[ -n "$_at_brow" ]] || continue
                        local _at_b_rc=0
                        __model_basalt_autotune "$_at_brow" || _at_b_rc=$?
                        _at_rc=$(__model_aggregate_rc "$_at_rc" "$_at_b_rc")
                    done < <(awk -F'|' '$15 == "basalt" || $3 ~ /\.basalt$/ {print $1}' "$LLM_REGISTRY")
                fi
                if (( _at_rc != 3 && _at_rc != 4 )) && [[ -n "${LLM_REGISTRY:-}" && -f "$LLM_REGISTRY" ]]
                then
                    local _at_irow_all
                    while IFS= read -r _at_irow_all
                    do
                        [[ -n "$_at_irow_all" ]] || continue
                        local _at_ia_rc=0
                        __model_image_autotune "$_at_irow_all" || _at_ia_rc=$?
                        _at_rc=$(__model_aggregate_rc "$_at_rc" "$_at_ia_rc")
                    done < <(awk -F'|' '$15 == "comfyui" {print $1}' "$LLM_REGISTRY")
                fi
                if (( _at_rc == 0 ))
                then
                    __tac_info "Autotune All" "[Complete — all untuned models processed]" "$C_Success"
                elif (( _at_rc == 3 ))
                then
                    # Report adapter-halt exit 3 from autotune-rows to operator.
                    __tac_info "Autotune All" "[STOPPED for the adapter (exit 3) — see the HALTED line above; restart WSL before re-running the printed resume command]" "$C_Error"
                    return 3  # 3 = stopped for adapter / exhausted cycle budget
                elif (( _at_rc == 4 ))
                then
                    local _chunk_msg="[CHUNK DONE for this boot — remaining GGUF rows are in "
                    _chunk_msg+="the resume plan and the restart is armed (see CHUNK PLAN "
                    _chunk_msg+="above); Basalt row(s) deferred to after the restart, not run into it]"
                    __tac_info "Autotune All" "$_chunk_msg" "$C_Warning"
                    return 4  # 4 = this boot's cycle chunk is spent; resume next boot
                else
                    __tac_info "Autotune All" "[INCOMPLETE (exit ${_at_rc}) — see the FAILED line above, then re-run the printed resume command]" "$C_Error"
                    return "$_at_rc"
                fi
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
            # Partition: GGUF rows/flags to the clean-room, Basalt rows to
            # their KV sweep, each exactly once, aggregate exit code.
            # --ctx-size N is consumed here and honoured by the Basalt arm
            # (row ctx otherwise); GGUF bounds derive their own ceiling.
            local -a _at_args=()
            local _at_ctx=""
            while (( $# > 0 ))
            do
                case "$1" in
                    --ctx-size|--ctx)
                        if [[ $# -lt 2 || ! "$2" =~ ^[0-9]+$ ]]
                        then
                            __tac_info "Error" \
                                "[--ctx-size needs a whole number of tokens]" "$C_Error"
                            return 1
                        fi
                        _at_ctx="$2"; shift 2 ;;
                    *) _at_args+=("$1"); shift ;;
                esac
            done
            __model_partition_rows "${_at_args[@]}"
            local _at_final=0 _at_brow2
            if (( ${#_PART_OTHER[@]} > 0 ))
            then
                __model_autotune_clean_room "${_PART_OTHER[@]}" || _at_final=$?
            fi
            if (( _at_final != 3 && _at_final != 4 ))
            then
                for _at_brow2 in "${_PART_BASALT[@]}"
                do
                    local _at_b2_rc=0
                    if [[ -n "$_at_ctx" ]]
                    then
                        TAC_CTX_SIZE="$_at_ctx" __model_basalt_autotune "$_at_brow2" \
                            || _at_b2_rc=$?
                    else
                        __model_basalt_autotune "$_at_brow2" || _at_b2_rc=$?
                    fi
                    _at_final=$(__model_aggregate_rc "$_at_final" "$_at_b2_rc")
                done
            elif (( ${#_PART_BASALT[@]} > 0 ))
            then
                local _basalt_msg="[Basalt row(s) ${_PART_BASALT[*]} not run — GGUF stop "
                _basalt_msg+="(exit ${_at_final}); re-run after the WSL restart]"
                __tac_info "Autotune" "$_basalt_msg" "$C_Warning"
            fi
            if (( _at_final != 3 && _at_final != 4 ))
            then
                local _at_irow
                for _at_irow in "${_PART_IMAGE[@]}"
                do
                    local _at_i_rc=0
                    __model_image_autotune "$_at_irow" || _at_i_rc=$?
                    _at_final=$(__model_aggregate_rc "$_at_final" "$_at_i_rc")
                done
            fi
            if (( _at_final != 3 && _at_final != 4 ))
            then
                local _at_frow
                for _at_frow in "${_PART_FERMION[@]}"
                do
                    local _at_f_rc=0
                    if [[ -n "$_at_ctx" ]]
                    then
                        TAC_CTX_SIZE="$_at_ctx" __model_fermion_autotune "$_at_frow" \
                            || _at_f_rc=$?
                    else
                        __model_fermion_autotune "$_at_frow" || _at_f_rc=$?
                    fi
                    _at_final=$(__model_aggregate_rc "$_at_final" "$_at_f_rc")
                done
            elif (( ${#_PART_FERMION[@]} > 0 ))
            then
                local _fermion_msg="[Fermion row(s) ${_PART_FERMION[*]} not run — GGUF stop "
                _fermion_msg+="(exit ${_at_final}); re-run after the WSL restart]"
                __tac_info "Autotune" "$_fermion_msg" "$C_Warning"
            fi
            return "$_at_final"
            ;;

        bench-diff)
            __model_bench_diff "$@"
            ;;

        bench-compare)
            __model_bench_diff "$@"
            ;;

        bench-latest)
            local _guard_rc=0
            __model_no_arg_guard bench-latest "model bench-latest" "$@" || _guard_rc=$?
            if (( _guard_rc == 1 )); then return 0; fi
            if (( _guard_rc != 0 )); then return 2; fi  # 2 = usage error from guard
            __model_bench_latest
            ;;

        bench-history)
            __model_bench_history "${1:-}"
            ;;

        bench-trend)
            local _guard_rc=0
            __model_no_arg_guard bench-trend "model bench-trend" "$@" || _guard_rc=$?
            if (( _guard_rc == 1 )); then return 0; fi
            if (( _guard_rc != 0 )); then return 2; fi  # 2 = usage error from guard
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
            local _guard_rc=0
            __model_no_arg_guard "$action" "model $action" "$@" || _guard_rc=$?
            if (( _guard_rc == 1 )); then return 0; fi
            if (( _guard_rc != 0 )); then return 2; fi  # 2 = usage error from guard
            __model_token_plan_quota
            ;;

        ""|--help|-h|help)
            __model_usage
            ;;

        *)
            # Name the typo and suggest the closest arm; a bare usage dump
            # at rc 0 read as success to any script checking $? (P1 fix 7).
            local _suggest=""
            _suggest=$(__model_suggest_arm "$action")
            if [[ -n "$_suggest" ]]
            then
                __tac_info "Error" \
                    "[unknown model subcommand: '$action' — did you mean '$_suggest'?]" \
                    "$C_Error"
            else
                __tac_info "Error" "[unknown model subcommand: '$action']" "$C_Error"
            fi
            __model_usage
            return 2  # 2 = unknown model subcommand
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
        local ocl_lib="${LLAMA_OPENCL_LIBRARY:-}"
        if [[ -z "$ocl_lib" ]]
        then
            # Arch-neutral: the multiarch dir differs (x86_64-linux-gnu on the
            # Dell, aarch64-linux-gnu on the Spark), so ask the loader cache
            # rather than naming one box's path in shared code.
            # swallow-ok: no ldconfig or no libOpenCL leaves ocl_lib empty, refused below
            ocl_lib=$(ldconfig -p 2>/dev/null | awk '/libOpenCL\.so\.1 /{print $NF; exit}' || true)
        fi
        if [[ -z "$ocl_lib" || ! -e "$ocl_lib" ]]
        then
            __tac_info "OpenCL" "no libOpenCL.so.1 found (set LLAMA_OPENCL_LIBRARY)" "$C_Error"
            return 1
        fi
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
        # 3 = lock busy, 4 = measure-in-serve refusal (bin/heavy-job): both refuse.
        if (( rc_configure == 3 || rc_configure == 4 )); then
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
        if (( rc_build == 3 || rc_build == 4 )); then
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

# llama-box — place this box's llama.cpp setup (editor test adapter, the rules pointer, the local
# pyproject edits) into its checkout.  That content is versioned here because the llama.cpp
# checkout is a pure upstream mirror this box cannot push to.  See tools/llama-box/README.md.
function llama-box() {
    "$TACTICAL_REPO_ROOT/tools/llama-box/install.sh" "$@"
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
    # The CHECKOUT to pull and build from, which a box may keep away from the tree's parent:
    # the arm64 box clones under ~/github-wsl/llama.cpp while the served tree is
    # ~/llama.cpp/build-cuda, and there is no checkout under ~/llama.cpp at all.  Declared by
    # the host profile (LLAMA_SRC); everywhere else the checkout IS LLAMA_ROOT, so this
    # defaults to it rather than naming a second literal.
    local src="${LLAMA_SRC:-$root}"
    if [[ ! -d "$src" ]]; then
        __tac_info "Clone" "Cloning llama.cpp from github.com/ggml-org/llama.cpp into ${src} ..." "$C_Info"
        git clone https://github.com/ggml-org/llama.cpp.git "$src" || {
            __tac_info "Error" "Clone failed" "$C_Error"; return 1
        }
        no_pull=true  # already on latest after clone
    fi

    cd "$src" || return 1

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
    # The same mistake from the other side: a build tree INSIDE the source checkout mixes the
    # pair this function keeps apart and litters the checkout with objects.  Only a mistake when
    # the two roots differ - a box with the checkout at LLAMA_ROOT builds in-tree on purpose.
    if [[ "$src" != "$root" ]] && [[ "$build_dir" == "$src" || "$build_dir" == "$src"/* ]]
    then
        __tac_info "Error" "${build_dir} is inside the source checkout (${src}) - build somewhere\
 else, or unset LLAMA_SRC to build in-tree" "$C_Error"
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
    if [[ "${HEAVY_JOB_HELD:-}" == "measure" || "${HEAVY_JOB_HELD:-}" == "1" ]]
    then
        lock_note="inside a measure heavy-job session (already held)"
    else
        # A batch ancestor holds main itself, so only serve can block the
        # rebuild; anyone else asks the aggregate measure status (plain
        # --status is main-only, legacy).  A serve ancestor reads BUSY
        # there, correctly: measure inside serve is refused (exit 4).
        local lock_state=""
        if [[ "${HEAVY_JOB_HELD:-}" == "batch" ]]
        then
            # swallow-ok: an unreadable lock state is treated as NOT quiet below
            lock_state="$("$heavy_job" --class serve --status 2>&1)"
        else
            # swallow-ok: an unreadable lock state is treated as NOT quiet below
            lock_state="$("$heavy_job" --class measure --status 2>&1)"
        fi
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
        git -C "$src" fetch --quiet origin 2>/dev/null || true
        # swallow-ok: an unset upstream is the case the '?' rows below exist for
        upstream=$(git -C "$src" rev-parse --abbrev-ref --symbolic-full-name '@{u}' 2>/dev/null || true)
        if [[ -n "$upstream" ]]; then
            # swallow-ok: a question mark is the printed unknown; the report shows it as one rather than as zero
            behind=$(git -C "$src" rev-list --count "HEAD..$upstream" 2>/dev/null || echo "?")
            # swallow-ok: a question mark is the printed unknown; the report shows it as one rather than as zero
            target=$(git -C "$src" rev-parse --short "$upstream" 2>/dev/null || echo "?")
            # The hazard class that has actually bitten us: flag/default churn.
            # swallow-ok: a diffstat for the report; no output means the row simply omits the figure
            churn=$(git -C "$src" diff --stat "HEAD..$upstream" -- common/arg.cpp common/common.h 2>/dev/null | tail -1)
            [[ -z "$churn" ]] && churn="none (no changes to common/arg.cpp or common/common.h)"
        else
            upstream="(no upstream tracking branch)"
        fi
    fi

    echo ""
    __tac_info "Plan" "llama.cpp build plan - nothing has changed yet" "$C_Info"
    # swallow-ok: a question mark is the printed unknown; the report shows it as one rather than as zero
    echo "  source:   $src   @ $(git -C "$src" rev-parse --short HEAD 2>/dev/null || echo '?')"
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
    local _build_prev_dir=""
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
        jump=$(git -C "$src" rev-list --count "HEAD..@{u}" 2>/dev/null) || jump=0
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
    head_short=$(git -C "$src" rev-parse --short HEAD 2>/dev/null) || head_short=""
    if [[ -n "$head_short" ]]
    then
        # swallow-ok: an object id this repo does not know cannot date the tree, and the elif reads that as stale
        if [[ -n "$tree_commit" ]] && git -C "$src" cat-file -e "${tree_commit}^{commit}" 2>/dev/null
        then
            # swallow-ok: a failed count leaves 0, which reads as a tree that matches HEAD
            tree_behind=$(git -C "$src" rev-list --count "${tree_commit}..HEAD" 2>/dev/null) || tree_behind=0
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
        _build_prev_dir="$prev_dir"
        __tac_info "Fresh" "moved the build tree aside (${why}) -> ${prev_dir}" "$C_Info"
    fi

    # Pull latest upstream
    if [[ "$no_pull" != "true" ]]; then
        __tac_info "Pull" "Fetching latest upstream ..." "$C_Info"
        git -C "$src" pull --ff-only || {
            __tac_info "Error" "git pull failed (force-push? try: git fetch && git reset --hard origin/master)" "$C_Error"
            __llm_build_rollback_tree "$build_dir" "$_build_prev_dir"; _build_prev_dir=""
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
            __llm_build_rollback_tree "$build_dir" "$_build_prev_dir"; _build_prev_dir=""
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
        # 3 = lock busy within --timeout, 4 = measure-in-serve refusal
        # (bin/heavy-job) - neither is a cmake failure: the box stopped
        # being quiet between the gate and this step.
        if [[ $configure_rc -eq 3 || $configure_rc -eq 4 ]]; then
            __tac_info "Refused" "heavy-job lock not acquired for configure - box not quiet, nothing built" "$C_Error"
            __llm_build_rollback_tree "$build_dir" "$_build_prev_dir"; _build_prev_dir=""
            return 1
        fi
        if [[ $configure_rc -ne 0 ]]; then
            __tac_info "Error" "CMake configuration failed (exit=$configure_rc)" "$C_Error"
            __llm_build_rollback_tree "$build_dir" "$_build_prev_dir"; _build_prev_dir=""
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
    # 3 = lock busy, 4 = measure-in-serve refusal, as at configure above.
    if [[ $rc -eq 3 || $rc -eq 4 ]]; then
        __tac_info "Refused" "heavy-job lock not acquired for the build - box not quiet" "$C_Error"
        __llm_build_rollback_tree "$build_dir" "$_build_prev_dir"; _build_prev_dir=""
        return 1
    fi
    if [[ $rc -ne 0 ]]; then
        __tac_info "Error" "Build failed (exit=$rc)" "$C_Error"
        __llm_build_rollback_tree "$build_dir" "$_build_prev_dir"; _build_prev_dir=""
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
        local size
        # swallow-ok: unreadable binary stat yields empty size and displays ? below
        size=$(stat --format=%s "$bin" 2>/dev/null)
        local human_size
        if [[ -n "$size" ]]; then
            # swallow-ok: falls back to the raw byte count when numfmt cannot scale it
            human_size=$(numfmt --to=iec "$size" 2>/dev/null || echo "${size}B")
        else
            human_size="?"
        fi
        # swallow-ok: a question mark is the printed unknown; the report shows it as one rather than as zero
        local commit; commit=$(git -C "$src" rev-parse --short HEAD 2>/dev/null || echo "?")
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
    if ! __llm_build_opencl "$src" "$jobs" "$lock_wait" "$heavy_job" "$quick"; then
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

    local -a _tp_curl=(
        curl -s -w "\n%{http_code}"
        "https://token-plan.ap-southeast-1.maas.aliyuncs.com/compatible-mode/v1/chat/completions"
        -H "Authorization: Bearer ${BAILIAN_TOKEN_PLAN_API_KEY}"
        -H "Content-Type: application/json"
        -d '{"model":"qwen3.7-plus","messages":[{"role":"user","content":"hi"}],"max_tokens":1}'
        --connect-timeout 10 --max-time 20
    )
    local result
    # swallow-ok: network timeout or curl error yields empty result reported as unreachable below
    result=$(__os_fetch_cached "$cache_file" "$cache_ttl" "${_tp_curl[@]}" 2>/dev/null) || result=""

    local http_code
    http_code=$(tail -1 <<< "$result")
    local body
    body=$(sed '$d' <<< "$result")

    local console_url="https://modelstudio.console.alibabacloud.com/ap-southeast-1"

    if [[ "$http_code" == "429" ]]; then
        # Extract reset time from the error message
        local reset_msg
        # swallow-ok: malformed 429 JSON body yields empty reset_msg cleanly
        reset_msg=$(jq -r '.error.message // empty' <<< "$body" 2>/dev/null)
        if [[ -n "$reset_msg" ]]; then
            # Parse: "Your token-plan 5-hour quota has been exhausted. The quota will reset at 07-22 14:44:00 UTC."
            local reset_date
            reset_date=$(grep -oP 'reset at \K[0-9]{2}-[0-9]{2} [0-9\:]+' <<< "$reset_msg")
            if [[ -n "$reset_date" ]]; then
                local current_year
                current_year=$(date +%Y)
                local reset_epoch
                # swallow-ok: unparseable reset timestamp yields empty reset_epoch cleanly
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
        return 2  # 2 = unauthorized API key

    elif [[ "$http_code" == "000" || -z "$http_code" ]]; then
        __tac_info "Token Plan" "Endpoint unreachable (network/VPN?)" "$C_Error"
        return 2  # 2 = endpoint unreachable

    else
        # Surface WHY.  The body carries the provider's own reason, and throwing
        # it away turned a whole entitlement state into a bare "unexpected
        # response": measured 2026-09-22, every model returned
        # `403 AccessDenied.Unpurchased` — the key authenticated (GET /models was
        # 200) but no plan was active for it, which the status code alone cannot
        # distinguish from a transient fault.
        local err_code err_msg
        # swallow-ok: non-JSON error body leaves err_code empty for fallback message below
        err_code=$(jq -r '.error.code // empty' <<< "$body" 2>/dev/null)
        # swallow-ok: non-JSON error body leaves err_msg empty for fallback message below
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
        return 2  # 2 = non-200 token-plan API response
    fi
}

# @llm-build

# end of file
