# shellcheck shell=bash
# ─── Module: 11b-llm-autotune ───────────────────────────────────────────────────
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 77
#   v77 (2026-12-30): depth-confirm appends schema-complete Bayesian
#     case records (box/depth/build/stddev/group/clamp evidence) to
#     $LLM_STATE_DIR/bayesian-cases.jsonl; readiness is counted per
#     box and validation still does not run until eligibility is met.
#   v76 (2026-12-28): document 4 registry-lock-unloaded return 3 codes (§18.3 9.7).
#   v75 (2026-12-28): document norm_backend() awk helper directly above definition (§18.3 9.5).
#   v74 (2026-12-23): meas_state allowlist gains thermal-limited
#     (autotune v277): a sustained SW-thermal figure is saved under
#     that state instead of being coerced to empty/certified.
#   v73 (2026-12-23): every registry writer here (profile_save,
#     profile_save_json, mark_state, profiles_remap_by_registry) runs under
#     the shared registry flock from 11a-llm-registry.sh across its whole
#     read->rewrite->mv; these were read-modify-write sites the 6-mv census
#     missed because two replace via __llm_atomic_replace_file and the remap
#     mv's a variable path.  The remap temp is per-writer mktemp now, not a
#     shared "<registry>.tmp".  A shell without the 11a helper refuses by
#     name (rc 3) rather than writing unlocked.
#   v72 (2026-12-22): depth-confirm persists finalists to a pending
#     record before probing; a kill leaves it for depth-confirm-resume
#     (no full re-autotune), completion clears it.
#   v71 (2026-12-22): depth-confirm killed by signal (130/143) is
#     reported as killed, not 'could not run', and the rc propagates
#     so the advisory caller can name it.  Provisional stands.
#   v70 (2026-12-20): profile_save takes spec_draft_sampling as slot 39 and
#     writes col 53 (greedy|probabilistic only; __CLEAR__ clears it with
#     the other spec columns).
#   v69 (2026-12-20): remap no longer carries a stale 4096 ctx over the
#     scan's recalculated ctx for an untuned row whose fresh gguf_ctx
#     exceeds 4096 (Glimmer scanned GGUF 1.0M but CTX stayed 4k: the remap
#     overwrote col 9 from the old snapshot for every row).  Tuned rows
#     keep their measured ctx exactly as before.
#   v68 (2026-12-20): KV pricing knows sliding-window layers. Glimmer is
#     39 SWA (window 2048) + 13 global; pricing all 52 at full ctx overstates
#     KV ~4x at large ctx and clamps MAX_CTX far below the real ceiling.
#     __kv_mb_per_1k gains swa args (marginal global-layer rate) and
#     __kv_mb_at_ctx prices the fixed SWA term exactly.
#   v67 (2026-12-19): __autotune_split_shards_missing / __autotune_split_refusal — the shards
#     a split GGUF's own -NNNNN-of-NNNNN name requires and its directory does not hold
#     (AUTOTUNE-SHARD-001, PR #3 updated onto current main; suite renumbered 91 -> 112).
#     A half-downloaded set reached the launch, failed to load, and was reported as
#     "unsupported model" — a durable verdict about the model drawn from an unfinished
#     download, which bin/llm-archive-unusable.sh may act on.  __autotune_staged_shard_bytes
#     already sums the shards it FINDS, so it silently sizes a partial set as if it were the
#     whole model; these helpers are the test that says the set is not the whole model.
#     Pure (no logging, no profile deps) so a test can drive them against fixture shards.
#     __autotune_fa_retry also gains an incomplete_download arm: no flag pair makes an absent
#     file loadable, so an FA-off retry would only spend a CUDA cycle and record the row as
#     a load failure.
#   v66 (2026-12-19): rename surrogate locals (_seen collided with 09c's
#     associative _seen in module-graph ShellCheck SC2178/SC2128).
#   v65 (2026-12-19): wire surrogate/scoring/telemetry into the GGUF sweep.
#     __autotune_surrogate_next_combo asks tools.autotune surrogate-next
#     (GP/EI over provisional quick probes) for the next Phase 2 combo,
#     fail-soft. __autotune_depth_confirm_finalists now passes --score
#     (multi-objective per-depth scoring; headroom/load flagged missing
#     when unmeasured, never invented) and --sample-telemetry (clocks
#     sampled during each finalist probe; clamped forces provisional),
#     each disableable by env, plus AUTOTUNE_DEPTH_CONFIRM_NGL.
#   v64 (2026-12-15): v63's export is WITHDRAWN — it was the wrong site.
#     v63 exported the KV budget and MiB/1k from this function's locals so the ctx ceiling could
#     use them.  Measured 23:19 the same evening, the clamp saw an empty pair and returned 0, so
#     the climb went to ctx 61,440 again and the log carried no "ctx ceiling:" line at all: these
#     are a DIFFERENT quantity (a VRAM-derived start floor, not the printed KV budget) on a
#     different code path.  The export now lives in autotune-model.sh where BUDGET and the
#     geometry are derived and printed, so the clamp uses exactly the numbers a reader sees.
#     The lesson is the one that keeps recurring: export from the deriving source, not from a
#     local that merely looks like it.  This function's figures are unchanged.
#   v63 (2026-12-15): the KV budget and the KV cost per 1k are EXPORTED, so the ceiling can
#     use them.  They were locals feeding only the start floor; measured 2026-12-15 19:15,
#     the preflight printed "kv budget 1840 MiB" and "59.36 MiB/1k" and the climb still took
#     ctx to 61,440, where the q8_0 KV needs 3,562 MiB — the row certified 6.06 tps instead of
#     the ~49 its empty-cache probe promised.  autotune-model.sh v233 now clamps MAX_CTX with
#     the same pair; the debug line carries both so a run can be explained from its log.
#   v62 (2026-12-11): ONE header per file.  The module's history was being kept as
#     extra `# Module Version:` lines, and the loader SUMS every match, so the profile
#     version drifted from the canonical total; tests/unit/11-module-versions.bats
#     refuses it.  Each duplicate header is now its `#   vNN (date):` entry, unchanged.
#   v61 (2026-12-10): add typed Pydantic v2 __llm_autotune_profile_save_json backed by
#     tools.autotune_record (update-registry + verify-registry) and share
#     __llm_autotune_backup_registry across both registry save paths.
#   v60 (2026-12-10): __llm_autotune_profile_save supports spec_type="__CLEAR__" to clear
#     stale spec_* columns ($28-$33) when a re-tune drops speculation, fsyncs + os.replace
#     the registry via __llm_atomic_replace_file, and verifies meas_state ($45) on read-back.
#   v59 (2026-12-09): the v57/v56 history lines lose their own `# Module Version:` markers,
#     so the module carries ONE anchored header.  The loader sums every anchored match, so
#     three headers read this module as 171 rather than 58 — a miscount, not formatting —
#     and tests/unit/11-module-versions.bats refuses the tree for it.
#   v58 (2026-12-08): __llm_autotune_done_for_model read the backend from field 14,
#     which is fit_target_mb — backend is field 15 (schema v7; profile_save's own
#     writer says "$14 = fit; $15 = backend").  norm_backend("256") never matched a
#     real backend, so the check answered "not done" for EVERY row and `model bench`
#     re-ran a full autotune sweep on models already certified — measured live
#     2026-12-08 on row 1, which entered a 262144-ctx probe despite autotuned=yes.
#   v57 (2026-12-08): a complete split model is no longer refused as a short file.  Two
#   faults made Qwen3-Coder-Next Q4_K_M (4 parts, byte-exact against the hub) refuse in
#   pre-flight as loader_vintage after 74 s: the layout census skipped u16 values, so its
#   split.count (u16 here) read 0 and max_blk 44 of 48 looked like a missing tail; and a
#   split was refused even when every part sat beside part 1, although llama.cpp loads the
#   set from part 1 by that naming convention.  The census now reads u16/u8 values, and
#   __gguf_layout_verdict takes the file path and answers ok for a complete set.
#   v56 (2026-12-08): the gguf_ctx insert-at-8 in profile_save and the snapshot
#     remap now fires only on PRE-gguf_ctx rows (NF <= 49).  Keyed on NF < ncols,
#     the engram column's arrival (header 51 wide) would have shifted every live
#     50-field row's fields 8..50 right and blanked gguf_ctx on the next save —
#     post-gguf_ctx short rows pad at the end instead.
#   v55 (2026-12-07): profile_save takes engram at slot 38 and writes col 51 — the
#     certified engram-offload verdict ("" / on / off).  An unrecognised value is
#     DROPPED with a warning, and an empty one leaves the column alone, exactly like
#     moe_placement at slot 37.
#   v54 (2026-12-04): every positional read/write follows gguf_ctx (8), inserted left of
#     ctx.  profile_save records what was SERVED (ctx 9, tps 18, autotuned 19), and the
#     remap normalises a pre-gguf_ctx row by INSERTING the blank window at 8 before it
#     pads the tail — appending instead would leave ctx at 8 and misread every field.
#   v53 (2026-11-25): profile_save takes moe_placement at slot 37 and writes col 49, in the
#     forms 01-constants documents; an unrecognised value is DROPPED with a warning rather
#     than stored as a label, and an empty one leaves the column alone.
#   v52 (2026-11-25): add __autotune_batch_descent <batch> <ubatch> so an OOM during
#     context discovery, climb, or filled-cache certification steps down one batch/ubatch
#     rung (preserving ubatch <= batch down to 256:128) at the SAME ctx before descending
#     the context window.
#   v51 (2026-11-24): the GGUF layout census, and what it cost to write.  Two autotune
#     rows failed on load-time tensor checks that their own headers decided: Calme-4x7B-MoE
#     (row 1) was a pre-2024 per-expert conversion — hash-perfect, per the Hub LFS oid, so
#     re-fetching it could never help — and Inkling-2-Mini (row 4) declared
#     block_count=48 over physical blocks 0..23, where 24 physical blocks looped over
#     [6,18) three times IS its 48 cache slots.  __gguf_layout_census reads the header in
#     its own 128 MB window and reports declared blocks, split.count, the highest physical
#     blk.<N> and the tensor count; __gguf_layout_verdict turns that into ok/short/split/
#     unknown.  Deliberately a SEPARATE reader, not a mode on __gguf_metadata: that is every
#     row's hot path (256 KB, ~47 ms), and threading the census through its awk walk broke
#     the program three times in one session.
#     Two awk traps are recorded here because each cost a debugging round: `split` is an awk
#     BUILTIN, so assigning it is a syntax error (the variable is n_split); and a line of the
#     form `function u32(p) {` is read by the §18.3 9.5 ratchet as a SHELL definition with no
#     comment above it, so the awk helper carries a comment line directly above its definition.
#     max_blk -1/-2 mean "not measured"/"walk stopped", and the verdict maps both to unknown,
#     never to a pass.
#   v50 (2026-11-23): capture --version stderr in __llm_llama_build_id (build 667 logs on stderr);
#     accept float accept_len values in __autotune_spec_worth_keeping; add optional slots 35/36
#     (mmap_mode, flash_attn) to __llm_autotune_profile_save.
#   v49 (2026-11-21): normalise warn to `function warn()` so the module uses one function
#     declaration style throughout (inspection 8.2.1).
#   v48 (2026-11-18): fix positional argument collision in __llm_autotune_profile_save where
#     threads_override read ${29:-} (colliding with meas_drift_pct) instead of ${34:-} (the
#     position autotune-model.sh passes $TUNE_THREADS in), and remove the duplicate
#     `# Module Version: 46` line so there is one canonical version line.
#   v47 (2026-11-18): __llm_autotune_profile_save takes an OPTIONAL 34th argument, the
#     thread count the tuner measured (column 9).  Empty keeps the row's own value, which
#     is what every caller did before the tuner probed threads; a non-integer is refused
#     rather than written, and the SPEC-DEC-002 clamp still runs afterwards so a probe can
#     never store more than the host allows.
#   v46 (2026-11-18): respect LLAMA_THREAD_CAP (0 = uncapped on homogeneous/X925 hosts)
#     in __llm_autotune_profile_save and __llm_autotune_profiles_remap_by_registry instead of
#     hardcoding the i9-12900HK P-core ceiling (6).
#   v45 (2026-11-11): one canonical version line; the historical entries below
#     are changelog only, so the loader sums this file once (inspection 13.4.3).
#   v44 (2026-11-10): the SECOND budget (card bf92711c, host half).  __autotune_host_weight_bytes
#     and __autotune_host_budget_verdict are pure functions: the part of a row's weights that
#     lands in GUEST RAM rather than the GPU pool, and the verdict comparing that footprint
#     against MemAvailable.  autotune-model.sh refused nothing on the host side before this —
#     it sized the probe from FREE_VRAM alone, which is how a 39.8 GB row plus an --flash-attn
#     off retry drove the guest into the kernel OOM killer (7 gateway kills in 25 min) with
#     every log line naming a pool that was not the binding one.
#   v43 (2026-11-10): the state write uses a per-writer mktemp file, not the
#     shared "${LLM_REGISTRY}.tmp" that 11a's other writers also used.
#   v42 (2026-11-09): profile_save takes the GPU carve as its 33rd argument and records it in
#     col 48 (`gpu_carve`, MiB, the card total this boot).  Wayne, 2026-11-08: a tps figure
#     must name its carve — rows certified at 24 GiB and at 32 GiB were indistinguishable in
#     the registry, and a re-tune at a smaller carve replaced a better figure invisibly.  The
#     column is REPLACED by each save (col 17 is), and an empty argument leaves it alone, so a
#     caller that cannot read the card cannot erase what a measured run recorded.
#   v41 (2026-11-07): build identity (card 8d144104).  __llm_llama_build_id asks the binary
#     the caller MEASURED WITH for its own `--version` line, and profile_save takes that
#     string as its 32nd argument: col 46 records it, and col 47 keeps the value it replaced
#     when a re-bench ran under a DIFFERENT build.  A repeat run under the same build leaves
#     47 alone, so the history is not erased.
#   v40 (2026-11-07): hygiene pass (card b7602d50).  (a) The three descent loops no longer read
#   `for x in $(__autotune_descent_candidates ...)`: the emitter prints one candidate per LINE,
#   so the word-split worked only while every candidate was a bare number; they are now
#   `while IFS= read -r ... done < <(...)`, with the ladder's source ctx captured before the
#   loop reassigns the variable.  (b) The two registry backups no longer swallow a failed copy
#   with `|| true`: the write still proceeds (the row's read-back is what decides), but a
#   missing rollback copy is now SAID, with cp's own message.  (c) Old-backup pruning uses
#   `rm -f` — a backup a concurrent run already pruned is the state sought — and reports a
#   real failure instead of hiding it.  (d) One `warn` helper replaces the module's
#   hand-written `>&2` sites (style item 10.7).
#   v39 (2026-11-06): __autotune_fa_retry takes the V cache type and refuses the FA-off retry
#   when it is quantised.  llama.cpp will not run a quantised V cache without flash attention,
#   so that retry was a guaranteed second failure — and the row then read as an unsupported
#   model.  Every autotune spawn passes --cache-type-v q8_0 by default, so the old path could
#   not have succeeded for the default configuration.  f16/f32/bf16 keep the retry; OOM still
#   descends and an unexplained death still stops.  Pinned in tests/unit/13.
#   v38 (2026-11-04): __autotune_oom_evidence moves here from a nested scope inside _bench_spawn,
#   where no test could reach it — so the rule the change exists for ("OOM needs evidence") had no
#   case that could disagree.  It now takes (log, pid) and is pinned in tests/unit/13 in three
#   shapes: an allocation line is a witness, the 70B's silent four-line log is not, and an
#   unreadable log is not either.
#   v37 (2026-11-04): __autotune_oom_evidence — the witness an OOM claim needs (the server's own
#   allocation line, or a kernel OOM line naming THIS pid); and __autotune_fa_retry gains
#   `loader_crash_unknown -> stop`.  A launch that dies with no witness and no load signature must
#   not descend (nothing was measured) and must not retry with flash attention off (that asks for
#   MORE host memory — the 2026-11-03 path).
#   v36 (2026-11-04): __autotune_staged_shard_bytes + __autotune_staging_fits — the host-RAM
#   leg a split GGUF needs and a single file does not.  A single file is mmapped (120b: 62,340
#   MiB certified on 16,052 MiB available); a split set stages one whole shard as a CUDA_Host
#   buffer, which is what the kernel OOM-killed at 16:29:45 with 34.8 GiB of shmem.  Sized
#   against MemAvailable, never `free`, with a margin the caller sets.
#   v35 (2026-11-04): __autotune_model_bytes — the size of the model a row NAMES, summed
#   across its shard set.  A row points at one file of a -00001-of-00003.gguf set, so a
#   stat on that path reports shard 1 and under-counts by roughly half; measured in this
#   box's own log the same afternoon (88.0 GiB row printed 42788 MiB and derived ctx
#   262144 from it; 53.9 GiB 70B printed 38016 MiB).  BUDGET and START_CTX inherit it.
#   v29 (2026-11-02): __llm_autotune_mark_state — DEF-024's registry half.  A model the
#   backend cannot load stays in the registry indistinguishable from a certified one (its
#   FIT and TPS columns still carry values), so every consumer believes it is usable.  This
#   writes the registry's OWN terminal vocabulary (meas_state, col 44 = unacceptable) rather
#   than adding a column, verifies the read-back exactly as __llm_autotune_profile_save does,
#   and refuses every other state because recording a measurement belongs to the save.
#   v28 (2026-10-18): __autotune_window_policy — a pure verdict comparing a certified MAX-ctx
#   window against the investigator-observed input profile (bench_avg_prompt_tokens, col 37).
#   __llm_autotune_profile_save takes an optional 31st arg and writes ctx_policy (col 45),
#   verifying the re-read value when one was requested.  No scoring or saved-ctx behaviour
#   changes: certification remains the highest window that holds LLM_MIN_TPS (CTXBUDGET-003).
#   v27 (2026-10-12): __llm_autotune_profile_save takes five optional MEASUREMENT args
#   (26-30) and writes registry columns 40-44 when provided: how a certified tps was
#   measured (load, sample count, spread, position drift, certified|indicative).  Empty
#   args leave the columns untouched, so legacy callers are unaffected.  (Item 2b.)
#   v26 (2026-10-12): __llm_autotune_profile_save VERIFIES its own write — after the
#   in-place mv it reads the row back and returns 1 unless field 17 (tps) equals the
#   value asked for AND field 18 is 'yes'.  A registry write has silently VANISHED
#   before (2026-09-22, row 21), and a save whose awk matched no row used to return 0.
#   v25 (2026-10-02): the profile-save writer and the remap both take their header
#   and column count from LLM_REGISTRY_HEADER (01-constants).  The remap carried its
#   own 32-column header and a 20/26/32 width list, so it matched neither a 37- nor a
#   39-column registry and silently dropped the newer columns (card e0579318); it now
#   carries every column generically and preserves a wider-than-schema row verbatim.
# Autotune infrastructure for optimal model parameters
# ────────────────────────────────────────────────────────────────────────────────
# @modular-section: llm-manager
# @depends: constants
# @uses: llm-model, llm-runtime
# @exports: __llm_autotune_done_for_model,
#   __llm_autotune_profile_save, __llm_autotune_mark_state,
#   __llm_autotune_estimate_ctx_start, __llm_autotune_profiles_remap_by_registry,
#   __autotune_ctx_bounds, __autotune_window_policy,
#   __autotune_host_weight_bytes, __autotune_host_budget_verdict
# Idempotent include guard: sub-modules are sourced both by their thin
# loader and directly by the profile/env loaders, so run the body once.
[[ -n "${__TAC_MOD_11B_LLM_AUTOTUNE_LOADED:-}" ]] && return 0
__TAC_MOD_11B_LLM_AUTOTUNE_LOADED=1

# (Removed 2026-09-16, both unreferenced repo-wide: __llm_autotune_blob_upsert — a
# backend-keyed encoded blob — and __llm_autotune_profiles_file, which only ever returned
# $LLM_REGISTRY.  The "profile store" is the registry row itself; the blob predated that.)

# ---------------------------------------------------------------------------
# warn — the module's ONE stderr path, so every warning has the same shape and a caller can
# grep it (style item 10.7).  Nothing in this module writes to stderr by hand.
# ---------------------------------------------------------------------------
function warn() { printf '%s\n' "$*" >&2; }

# ---------------------------------------------------------------------------
# __llm_llama_build_id <binary> — the build the MEASURING binary reports, as it reports it.
#
# Card 8d144104 (Wayne, 2026-11-04: "Bench rows should carry build identity").  The value is
# the binary's own first line minus the `version: ` prefix —
# `version: 0.9.0-dev (build 166, commit 3ed7284f2)` -> `0.9.0-dev (build 166, commit 3ed7284f2)`
# — never a hand-typed number: the recipe pin counts in one scheme (b11617) and a local build
# in another (build 166), so only the reported string is comparable.
#
# The caller passes the binary it MEASURED WITH, so there is no second source of truth.
# @stdout the build string; empty when the binary cannot report one (the row then records no
#         build rather than a guess)
# @returns 0 always
# ---------------------------------------------------------------------------
function __llm_llama_build_id() {
    local bin="${1:-}" out=""
    [[ -n "$bin" ]] || return 0
    # A binary that cannot report its version yields an empty id; a guess is worse than empty.
    # swallow-ok: an unreadable or non-versioned binary leaves out empty, which records no build id
    out="$("$bin" --version 2>&1 | sed -n 's/^version: *//p' | head -n 1)" || out=""
    printf '%s\n' "$out"
}

# ---------------------------------------------------------------------------
# __llm_autotune_sanitize_token — Remove registry delimiters from profile values.
# @returns 0 always.
# ---------------------------------------------------------------------------
function __llm_autotune_sanitize_token() {
    local token="${1:-}"
    token="${token//|/_}"
    token="${token//;/_}"
    token="${token//,/_}"
    printf '%s\n' "$token"
}

# ---------------------------------------------------------------------------
# __llm_round2 — Render a numeric value to at most 2 decimals, dropping
# trailing zeros/dot (e.g. 143.0963 → 143.1, 88.00 → 88).
# ---------------------------------------------------------------------------
function __llm_round2() {
    # swallow-ok: a non-numeric input yields empty output, which the caller normalizes
    awk -v v="$1" 'BEGIN { printf "%.2f", v }' 2>/dev/null | sed -E 's/0+$//; s/\.$//'
}

# ---------------------------------------------------------------------------
# __autotune_ctx_bounds — the ctx-probe floor/ceiling arithmetic, as a pure function.
#   args: start_raw native_ctx vram_mult [min_ctx]
#   stdout: "start_ctx max_ctx min_ctx"
# Every input is an argument and nothing here touches the card, the registry or the
# ledger, so the bounds are testable without a GPU (tests/unit/13-gguf-ctx-bounds.bats).
# That matters because this failure mode is arithmetic, not hardware: on 2026-09-16 a
# ceiling that landed BELOW the floor — MAX_CTX = the model's native window (2048 for
# legalparam) against MIN_CTX = 4096 — made autotune-model.sh's phase-1 loop
# `while [[ $c -ge $MIN_CTX ]]` run ZERO iterations, so the row aborted as an
# "unsupported model" having attempted nothing (three runs, 30 s each, no spawn).
# The invariant callers rely on: 1 <= min_ctx <= start_ctx <= max_ctx.
# native_ctx may be empty/"0" when the GGUF did not yield one.  Then max_ctx stays at
# start_ctx (the climb cannot exceed the KV-math start — pre-existing behaviour, kept
# deliberately: without a native window the only thing above start is the VRAM cap,
# which cannot raise a ceiling).  vram_mult is validated here so a typo cannot reach
# the arithmetic — a bad value warns and becomes 2.
# ---------------------------------------------------------------------------
function __autotune_ctx_bounds() {
    local start="${1:-0}" native="${2:-}" mult="${3:-2}" min_ctx="${4:-4096}"
    local max cap

    if ! [[ "$mult" =~ ^[0-9]+$ ]] || (( mult < 1 )); then
        warn "WARN: vram cap multiplier '$mult' is not a positive integer — using 2"
        mult=2
    fi

    (( start < 1 )) && start=$min_ctx
    start=$(( (start / 1024) * 1024 ))
    (( start < min_ctx )) && start=$min_ctx
    (( start > 4194304 )) && start=4194304

    max=$start
    if [[ "$native" =~ ^[0-9]+$ ]] && (( native > 0 )); then
        max=$native
        (( start > max )) && start=$max
    fi
    (( max > 4194304 )) && max=4194304

    cap=$(( start * mult ))
    (( max > cap )) && max=$cap

    # The floor follows the ceiling down: MIN_CTX is a floor for a USABLE context,
    # not a licence to ask a model for more than it has.
    (( min_ctx > max )) && min_ctx=$max

    printf '%s %s %s\n' "$start" "$max" "$min_ctx"
}

# ---------------------------------------------------------------------------
# __autotune_window_policy — compare a certified window against the observed input
# profile, as a pure function.
#   args: ctx avg_prompt_tokens [reserve]
#   stdout: profile-missing | profile-(fits|over|under):<recommended>
#
# CERTIFICATION STAYS MAX-CTX.  autotune-model.sh certifies the HIGHEST ctx that holds
# LLM_MIN_TPS at a filled cache (v6 semantics; D1(a)/D2(b), and the 28 rows at HEAD were
# certified that way).  Re-defining certification as "smallest sufficient window" would
# invalidate those rows, so this function only REPORTS the relationship between the
# certified window and the measured prompt profile; it changes no score and no saved ctx.
#
# The observed profile is bench_avg_prompt_tokens (registry col 37), written by the
# investigator's bench companion.  A recommended window leaves room for the observed
# prompt plus LLM_CTX_OUTPUT_RESERVE (default 4096) of generation, rounded UP to a
# 1024-token boundary.  An empty/0/non-numeric profile is profile-missing — never a
# silent pass; at HEAD every row has cols 35-37 empty, so "no data" is the common case.
#
# REF: "Your local LLM is quietly wasting RAM on context you never use, and one setting
# gives it back" (Anurag Singh, XDA, 2026-10-05) —
# https://www.xda-developers.com/local-llm-wasting-ram-context-never-use-one-setting-gives-back/
# Insight ids: TDS-ollama-context-window-ram#2, TDS-ollama-context-window-ram#5.
# Pure: no file, no GPU — unit-tested in tests/unit/08-autotune-workload.bats.
# ---------------------------------------------------------------------------
function __autotune_window_policy() {
    local ctx="${1:-}" avg="${2:-}" reserve="${3:-${LLM_CTX_OUTPUT_RESERVE:-4096}}"
    local rec

    if ! [[ "$reserve" =~ ^[0-9]+$ ]]; then
        warn "WARN: output reserve '$reserve' is not a non-negative integer — using 4096"
        reserve=4096
    fi
    if ! [[ "$ctx" =~ ^[0-9]+$ ]]; then
        warn "WARN: ctx '$ctx' is not an integer — profile-missing"
        printf 'profile-missing\n'
        return 0
    fi
    if ! [[ "$avg" =~ ^[0-9]+$ ]] || (( avg == 0 )); then
        printf 'profile-missing\n'
        return 0
    fi

    rec=$(( ((avg + reserve + 1023) / 1024) * 1024 ))
    if (( ctx < rec )); then
        printf 'profile-under:%s\n' "$rec"
    elif (( ctx > rec )); then
        printf 'profile-over:%s\n' "$rec"
    else
        printf 'profile-fits:%s\n' "$rec"
    fi
}

# ---------------------------------------------------------------------------
# __autotune_descent_candidates <from_ctx> <min_ctx> <prev_ctx>
#   stdout: the ctx candidates for a TPS-floor descent, descending, one per line.
#
# The phase-4 descent walks DOWN from the capacity ctx by x3/4 until the filled-cache decode
# holds MIN_TPS.  That ladder can step clean over a value that matters.  Measured 2026-09-17
# on row 12 (Phi-3.5-mini-instruct-Q4_K_M, native 131072): 131072 -> 98304 -> 73728 -> 55296
# -> 41472 -> 30720 -> 23040 -> 16896 -> 12288 -> 9216 -> 6656.  It stepped over 8,192 and
# certified 6,656 without ever testing 8,192.  The filled-cache decode is 5.05 tps at 131072
# and only 6.05 at 9216, then 25.65 at 6,656 — so the 8,192 question sits exactly where the
# answer changes, and the run answered it by arithmetic instead of by measurement.
#
# 8,192 was the value the registry then held for that row, and it was itself an artifact of
# the old GGUF-parser bug (MAX_CTX = 4096 x 2), never a measurement.  That is the failure this
# guards against: a registry value nothing ever verified.  So the previous value is added as a
# candidate, and a run can no longer certify a DIFFERENT window from the one the registry
# holds without having measured the held one — whether that value was a real certification or
# a stale artifact, the new number is now backed by evidence rather than by the ladder's step.
#
# <from_ctx> is EXCLUDED: every caller has just measured it and it failed (the floor, or the
# load), so re-testing would burn a CUDA cycle to re-learn that.  Pure arithmetic — no card,
# no registry — so the ladder is unit-testable (tests/unit/13-gguf-ctx-bounds.bats).
# ---------------------------------------------------------------------------
function __autotune_descent_candidates() {
    local from="${1:-0}" min_ctx="${2:-4096}" prev="${3:-0}"

    # Explicit if/then, never the AND-then-OR fallback idiom: when the middle command fails,
    # that form silently runs the fallback instead of the branch you read (style checklist
    # 4.2.1).  Written without the literal operators so a probe scanning for the idiom does
    # not flag this comment as an instance of it.
    if [[ ! "$from" =~ ^[0-9]+$ ]] || (( from <= 0 )); then
        return 0
    fi
    if [[ ! "$min_ctx" =~ ^[0-9]+$ ]] || (( min_ctx <= 0 )); then
        min_ctx=4096
    fi

    local -a cands=()
    local c="$from" x dup
    while (( c > min_ctx )); do
        c=$(( c * 3 / 4 ))
        c=$(( c / 512 * 512 ))
        if (( c < min_ctx )); then
            c=$min_ctx
        fi
        dup=0
        for x in ${cands[@]+"${cands[@]}"}; do
            if [[ "$x" == "$c" ]]; then
                dup=1
            fi
        done
        if (( dup == 0 )); then
            cands+=("$c")
        fi
    done
    # The previously certified window, when it is a real candidate (inside the range and not
    # already on the ladder).
    if [[ "$prev" =~ ^[0-9]+$ ]] && (( prev >= min_ctx && prev < from )); then
        dup=0
        for x in ${cands[@]+"${cands[@]}"}; do
            if [[ "$x" == "$prev" ]]; then
                dup=1
            fi
        done
        if (( dup == 0 )); then
            cands+=("$prev")
        fi
    fi
    if (( ${#cands[@]} == 0 )); then
        return 0
    fi
    printf '%s\n' "${cands[@]}" | LC_ALL=C sort -nr | awk '!seen[$0]++'
}

# ---------------------------------------------------------------------------
# __autotune_batch_descent <batch> <ubatch> — the next SMALLER batch/ubatch pair, or
#   empty when there is nothing smaller to try.
#   stdout: "batch:ubatch" | ""
#
# WHY A BATCH DESCENT EXISTS (2026-11-25, Wayne's decision).  The sweep treats an OOM
# as one diagnosis and moves to the next ctx.  Measured on row 4 at 00:19: the SAME ctx
# that had just served 28.8 tps at 1024/512 and 28.8 tps at 512/128 died at 1024/512
# allocating a 101,566 MiB compute buffer — the batch, not the window, was too large.
# Marking that combo OOM discards a config the model can serve, so an OOM now buys one
# smaller pair at the same ctx before anything descends.  The ladder honours the
# ubatch <= batch invariant the candidate space enforces, and it stops at 256/128: below
# that the prefill is slow enough that the descent is worth more than the pair.
# Pure arithmetic — no card, no registry — so it is unit-tested beside the ctx bounds.
# ---------------------------------------------------------------------------
function __autotune_batch_descent() {
    local b="${1:-0}" u="${2:-0}"

    if ! [[ "$b" =~ ^[0-9]+$ ]] || ! [[ "$u" =~ ^[0-9]+$ ]]; then
        warn "WARN: batch descent asked for '$1:$2', which is not two integers — no smaller pair"
        return 0
    fi

    if (( u > 128 )); then
        local nu=$(( u / 2 ))
        (( nu > b )) && nu=$b
        printf '%s:%s\n' "$b" "$nu"
        return 0
    fi
    if (( b > 256 )); then
        # The batch halves WITH its ubatch, so the pair stays inside ubatch <= batch.
        printf '%s:%s\n' $(( b / 2 )) $(( u < b / 2 ? u : b / 2 ))
        return 0
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __autotune_fa_retry — should a failed launch be retried with --flash-attn off?
#   args: fail_type (load_fail|oom|other)  fa_state (on|off)  kv_v (cache-type-v)
#   stdout: retry | descend | noop | stop | fa_required
# A PURE decision, so the cases that must never retry are testable without a GPU.
#
# An OOM is a FIT verdict: the launch asked for more memory than the card/guest had.
# Retrying with flash attention OFF allocates the full attention buffer, i.e. asks for
# MORE of the resource that just ran out — it cannot succeed and it makes the failure
# worse.  Measured 2026-11-03: two such retries (ctx 131072 then 65536, a 39.8 GB
# NVFP4 row on the 96 GiB pool) took the 29.8 GiB guest into the kernel OOM killer,
# which killed openclaw-gateway.service 7 times in 25 minutes and ended the sweep.
# The descent is the correct response: a smaller ctx needs less.
#
# A LOAD failure is the opposite case and the one the retry exists for: an arch that
# cannot run FA fails to load with an explicit error, and FA off is the only way to
# serve it.  "other"/unknown keeps today's behaviour (retry) — an unclassified
# failure must not silently lose the one recovery we have.
#
# A QUANTISED V CACHE CLOSES THAT DOOR: llama.cpp refuses a quantised V cache with
# flash attention off, so the retry is a second guaranteed failure rather than a
# recovery, and the row is then recorded as the model's fault.  REF: vramcalculator,
# "llama.cpp / llama-server Performance Flags" (2026-09), step 6 —
# https://vramcalculator.com/llama-cpp-performance-flags/ .  The reference dtypes
# f16/f32/bf16 are unquantised and keep the retry.
# ---------------------------------------------------------------------------
function __autotune_fa_retry() {
    local fail="${1:-other}" fa="${2:-on}" kv_v="${3:-f16}"
    [[ "$fa" == "on" ]] || { printf 'noop\n'; return 0; }
    if [[ "$fail" == "oom" ]]; then
        printf 'descend\n'
        return 0
    fi
    # A death with neither an OOM witness nor a load signature is not evidence of either.  It must
    # not descend (nothing was measured to descend from) and it must not retry with flash attention
    # OFF, which asks for MORE host memory — the 2026-11-03 path that got the gateway killed 7 times.
    # Stopping the row is the only action that claims nothing.
    if [[ "$fail" == "loader_crash_unknown" ]]; then
        printf 'stop\n'
        return 0
    fi
    # A MISSING SHARD is not a hypothesis to retry.  No flag pair makes an absent file loadable,
    # so a flash-attention-off retry costs a CUDA cycle and then reports the row as an
    # unsupported model (AUTOTUNE-SHARD-001).  The pre-launch gate in autotune-model.sh refuses
    # a partial SET; this arm covers a shard that disappears between that gate and the launch.
    if [[ "$fail" == "incomplete_download" ]]; then
        printf 'incomplete_download\n'
        return 0
    fi
    # The reference dtypes run with or without flash attention; a quantised V cache
    # runs only with it, so "retry with FA off" cannot be a recovery for one.
    case "${kv_v,,}" in
        ""|f16|bf16|f32) ;;
        *)
            printf 'fa_required\n'
            return 0
            ;;
    esac
    printf 'retry\n'
}

# __autotune_oom_evidence <log> [pid] — positive evidence that a launch died for MEMORY.
# @exit 0 when the evidence exists, 1 when it does not.
#
# OOM is a CLAIM, so it needs a witness.  The absence of a signature is not one: the old classifier
# printed `oom` from its else arm, and that is how the 70B spent 2026-11-04 reading as a memory
# failure — 16 "OOM at this ctx" lines while the card reported 95,516 MiB free and the kernel held
# no OOM line at all.  Two attributable sources, and nothing else:
#   1. the server's own log: it prints the allocation text while dying, and
#   2. the kernel names THIS pid in an OOM line.
# A cgroup counter was rejected on measurement: the autotune runs under the user manager, where the
# counter is a systemd slice path, and this shell's own /sys/fs/cgroup/non-systemd/memory.events read
# oom_kill 0 immediately after a real kill (2026-11-04).
# The kernel buffer is read through a variable so an unreadable one matches nothing rather than
# being mistaken for evidence.
function __autotune_oom_evidence() {
    local _log="${1:-}" _pid="${2:-}" _re _dm
    _re='out of memory|out-of-memory|oom-kill|cuda error: out of memory|cudamalloc|'
    _re+='failed to allocate|unable to allocate|insufficient memory|cuda_host|'
    _re+='not enough (vram|memory|gpu memory)|alloc_buffer: allocating|'
    _re+='ggml_backend_(cuda|cpu|vulkan)_buffer_type_alloc_buffer'
    if [[ -n "$_log" && -r "$_log" ]] && grep -qiE "$_re" "$_log"; then
        return 0
    fi
    if [[ "$_pid" =~ ^[0-9]+$ ]]; then
        _dm=$(dmesg 2>&1) || _dm=""
        if grep -qE "Out of memory: Killed process ${_pid} " <<< "$_dm"; then
            return 0
        fi
    fi
    return 1
}

# ---------------------------------------------------------------------------
# __autotune_spec_worth_keeping — should a spec-decode block be RECORDED?
#   args: accept_len [accept_rate]
# Returns 0 (keep) only when the draft actually placed tokens: accept_len > 0.
#
# WHY THIS EXISTS (measured 2026-11-03): the block sweep picked the fastest block and
# recorded it, and "fastest" alone can be noise. gpt-oss-120b certified as
# `spec_type=ngram spec_n_max=8 spec_accept_len=0` while the sweep's own line read
# `block 4: 31.28 tps (accept len 0, rate 0)` — a draft that accepted NOTHING, so every
# token paid a draft lookup for zero gain, and the certified 32.31 tps was measured with
# that overhead in place. An empty/unreadable metric is NOT evidence of a win.
# ---------------------------------------------------------------------------
function __autotune_spec_worth_keeping() {
    local accept_len="${1:-0}" accept_rate="${2:-}"
    [[ "$accept_len" =~ ^[0-9]+([.][0-9]+)?$ ]] || return 1
    awk -v al="$accept_len" 'BEGIN{exit !(al + 0 > 0)}' || return 1
    if [[ -n "$accept_rate" ]]; then
        [[ "$accept_rate" =~ ^[0-9]+([.][0-9]+)?$ ]] || return 1
        awk -v ar="$accept_rate" 'BEGIN{exit !(ar + 0 > 0)}' || return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# __autotune_spec_sweep_stop — stop the spec-decode block sweep early?
#   args: consecutive_zero
# Returns 0 (stop) after TWO consecutive blocks whose draft accepted nothing.
#
# WHY: each block in that sweep is a fresh CUDA context — a cycle off the boot's 60-cycle
# budget, and on a 60 GB model a full load as well. Measured 2026-11-03: gpt-oss-120b
# walked four blocks and every one read `accept len 0, rate 0`; the sweep learned nothing
# and spent four cycles doing it. Two consecutive zeros is enough evidence that ngram has
# no purchase on this model's token stream, and the winner gate
# (__autotune_spec_worth_keeping) already refuses to record such a block.
# ---------------------------------------------------------------------------
function __autotune_spec_sweep_stop() {
    local consecutive_zero="${1:-0}"
    [[ "$consecutive_zero" =~ ^[0-9]+$ ]] || return 1
    (( consecutive_zero >= 2 ))
}

# ---------------------------------------------------------------------------
# __llm_backend_normalize — Normalize backend labels to native/python.
# @returns 0 and prints normalized backend label.
# ---------------------------------------------------------------------------
function __llm_backend_normalize() {
    local backend_raw="${1:-native}"
    case "$backend_raw" in
        native|binary|llama-server) printf '%s\n' "native" ;;
        python|llama-cpp-python|module|"") printf '%s\n' "python" ;;
        *) printf '%s\n' "$backend_raw" ;;
    esac
}

# ---------------------------------------------------------------------------
# __llm_autotune_done_for_model — Check autotune status for a model/backend.
# models.conf schema (single supported format):
# ...|fit_target_mb(14)|backend(15)|mmap_mode(16)|flash_attn(17)|tps(18)|autotuned(19)|...
# @returns 0 when autotuned=yes for the requested backend, 1 otherwise.
# ---------------------------------------------------------------------------
function __llm_autotune_done_for_model() {
    local model_ref="${1:-}"
    local requested_backend="${2:-}"
    [[ -n "$model_ref" ]] || return 1

    # A model FILE name is the row's identity; a row NUMBER is accepted and resolved, but
    # the row is matched on the FILE, so a rescan cannot make this report another model's
    # autotune status (it gates the auto-autotune path).
    local model_file=""
    if [[ "$model_ref" =~ ^[0-9]+$ ]]; then
        model_file="$(__llm_registry_file_for_row "$model_ref")"
    else
        model_file="$model_ref"
    fi
    [[ -n "$model_file" ]] || return 1

    if [[ -n "$requested_backend" ]]
    then
        requested_backend=$(__llm_backend_normalize "$requested_backend")
    fi

    # Awk exits 0 if the entry exists AND autotuned=yes for the requested
    # backend, 1 if not found or not yet tuned for that runtime.
    # Default awk exit code is 0 (pattern never matched), so we must force
    # exit 1 when the model row doesn't exist at all.
    awk -F'|' -v f="$model_file" -v want_backend="$requested_backend" '
        # Normalize a registry backend column value for matching.
        function norm_backend(raw) {
            if (raw == "native" || raw == "binary" || raw == "llama-server" || raw == "llama_server") return "native"
            if (raw == "python" || raw == "llama-cpp-python" || raw == "module" || raw == "") return "python"
            return raw
        }
        $3==f {
            found=1
            row_backend=norm_backend($15)
            if ($19 == "yes" && (want_backend == "" || row_backend == want_backend)) exit 0
            exit 1
        }
        END   {if (!found) exit 1}
    # swallow-ok: an unreadable or absent registry file returns non-zero (not autotuned)
    ' "$LLM_REGISTRY" 2>/dev/null
}

# __llm_atomic_replace_file <tmp> <dest> — fsync tmp and atomically replace dest via mv.
function __llm_atomic_replace_file() {
    local _tmp="$1" _dest="$2"
    if [[ -n "${TAC_PYTHON:-}" && -x "${TAC_PYTHON}" ]]; then
        "$TAC_PYTHON" - "$_tmp" <<'PY' || return 1
import os, sys
with open(sys.argv[1], "r+b") as fh:
    fh.flush()
    os.fsync(fh.fileno())
PY
    fi
    mv "$_tmp" "$_dest"
}

# ---------------------------------------------------------------------------
# __llm_autotune_backup_registry — copy LLM_REGISTRY into backups/ and prune >50.
# ---------------------------------------------------------------------------
function __llm_autotune_backup_registry() {
    local profile_file="$1"
    local _backup_dir _bk_dest _bk_err _old_backup
    _backup_dir="$(dirname "$profile_file")/backups"
    mkdir -p "$_backup_dir"
    _bk_dest="$_backup_dir/models.conf.$(date +%Y%m%d-%H%M%S)"
    if ! _bk_err=$(cp "$profile_file" "$_bk_dest" 2>&1); then
        warn "autotune: backup FAILED ($_bk_err) — continuing with no rollback copy at $_bk_dest"
    fi
    while IFS= read -r _old_backup
    do
        # swallow-ok: rm stderr is replaced by the explicit warn helper on the same line
        rm -f -- "$_old_backup" 2>/dev/null || warn "autotune: could not prune old backup $_old_backup"
    done < <(
        # swallow-ok: an unreadable backup dir yields no files to prune
        find "$_backup_dir" -maxdepth 1 -type f -name 'models.conf.*' -printf '%T@|%p\n' 2>/dev/null \
            | sort -t'|' -k1,1nr \
            | tail -n +51 \
            | cut -d'|' -f2-
    )
}

# ---------------------------------------------------------------------------
# __llm_autotune_record_python — locate .venv Python and repo root for tools.autotune_record.
# ---------------------------------------------------------------------------
function __llm_autotune_record_python() {
    local _mod_repo _rec_repo _py=""
    _mod_repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    _rec_repo="${TAC_HARNESS_ORIG_REPO:-${TACTICAL_REPO_ROOT:-$_mod_repo}}"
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

# ---------------------------------------------------------------------------
# __autotune_depth_confirm_finalists — depth confirmation for sweep finalists.
# The sweep explores at empty context; a finalist fastest at depth 0 can
# collapse at working depth (ASUS Llama-3.2-1B: tg 276.0 -> 197.3 tps,
# depth 0 -> 8192). After the sweep picks top-k finalists, call this to
# probe each at depths 0,8192 via llama-bench and confirm a winner per
# depth (tools.autotune depth-confirm). llama-bench discovery is the
# Python side's job ($AUTOTUNE_LLAMA_BENCH, PATH, ~/llama.cpp builds);
# AUTOTUNE_LLAMA_BENCH may be set by the host profile.
# Signature: __autotune_depth_confirm_finalists <model> <out.json> <finalist>...
#   finalist = NAME[=EXTRA llama-bench args], e.g. 'q8kv=-ctk q8_0 -ctv q8_0'
# @returns 0 certified at depth, 3 provisional (JSON record still written;
#   caller must not certify), 1 could not run (no record; fail soft, warn).
# ---------------------------------------------------------------------------
function __autotune_depth_confirm_finalists() {
    local _model="${1:-}" _out="${2:-}"
    if [[ -z "$_model" || -z "$_out" || $# -lt 3 ]]; then
        warn "autotune: depth-confirm needs <model> <out.json> <finalist>..."
        return 1
    fi
    shift 2
    local _py_repo _py _repo
    _py_repo="$(__llm_autotune_record_python)" || {
        warn "autotune: depth-confirm skipped — no .venv Python located; result stays provisional"
        return 1
    }
    _py="${_py_repo%%|*}"
    _repo="${_py_repo#*|}"
    local _pending="${_out%.json}.pending.json"
    local -a _args=(--model "$_model" --depths "${AUTOTUNE_DEPTH_CONFIRM_DEPTHS:-0,8192}"
        --reps "${AUTOTUNE_DEPTH_CONFIRM_REPS:-3}" --out "$_out"
        --pending-out "$_pending" --registry "${LLM_REGISTRY:-}")
    # Scoring + sampled telemetry ride the same probe: a clamped finalist
    # forces provisional, scoring disagreement is reported per depth.
    [[ "${AUTOTUNE_DEPTH_CONFIRM_SCORE:-1}" != "0" ]] && _args+=(--score)
    [[ "${AUTOTUNE_DEPTH_CONFIRM_SAMPLE_TELEMETRY:-1}" != "0" ]] && _args+=(--sample-telemetry)
    if [[ "${AUTOTUNE_DEPTH_CONFIRM_NGL:-}" =~ ^[0-9]+$ ]]; then
        _args+=(--ngl "$AUTOTUNE_DEPTH_CONFIRM_NGL")
    fi
    local _f
    for _f in "$@"; do
        _args+=(--finalist "$_f")
    done
    [[ -n "${AUTOTUNE_LLAMA_BENCH:-}" ]] && _args+=(--llama-bench "$AUTOTUNE_LLAMA_BENCH")
    if [[ -n "${LLM_STATE_DIR:-}" ]]; then
        _args+=(--box "${TAC_HOST_PROFILE:-}"
            --bayesian-file "$LLM_STATE_DIR/bayesian-cases.jsonl")
    fi
    PYTHONPATH="$_repo" "$_py" -m tools.autotune depth-confirm "${_args[@]}"
    local _rc=$?
    if [[ $_rc -eq 3 ]]; then
        warn "autotune: depth confirmation PROVISIONAL (see $_out) — do not certify on empty-context probes alone"
    elif [[ $_rc -eq 130 || $_rc -eq 143 ]]; then
        warn "autotune: depth confirmation KILLED by signal (rc=$_rc) — result stays provisional; saved row unchanged"
        warn "autotune: resume without re-autotune:"
        warn "  cd $_repo && $_py -m tools.autotune depth-confirm-resume --pending $_pending"
        return $_rc
    elif [[ $_rc -ne 0 ]]; then
        warn "autotune: depth confirmation could not run (rc=$_rc) — result stays provisional"
        return 1
    fi
    return $_rc
}

# ---------------------------------------------------------------------------
# __autotune_surrogate_next_combo <space_csv> <measured_csv> <seen_csv>
# Ask the GP/EI surrogate (tools.autotune surrogate-next) which Phase 2
# batch:ubatch combo is worth probing next, given the provisional
# empty-cache quick probes measured so far. Prints the combo, or
# nothing when the space is exhausted / nothing measured yet.
# @returns 0 with a suggestion or empty output, 1 could not run
#   (fail soft: the caller keeps its greedy beam order).
# ---------------------------------------------------------------------------
function __autotune_surrogate_next_combo() {
    local _surr_space_csv="${1:-}" _surr_measured_csv="${2:-}" _surr_seen_csv="${3:-}"
    [[ -n "$_surr_space_csv" ]] || return 1
    local _py_repo _py _repo
    _py_repo="$(__llm_autotune_record_python)" || return 1
    _py="${_py_repo%%|*}"
    _repo="${_py_repo#*|}"
    PYTHONPATH="$_repo" "$_py" -m tools.autotune surrogate-next \
        --space "$_surr_space_csv" --measured "$_surr_measured_csv" --seen "$_surr_seen_csv"
}

# ---------------------------------------------------------------------------
# __llm_autotune_profile_save — Persist latest winning autotune as defaults.
# Registry schema v6 (37 columns): the v5 32 columns plus the AUTOTUNE-001/003
# measurement columns workload(33), ttft_ms(34) and the AUTOTUNE-005
# investigator-observed input profile bench_ctx(35), bench_max_chunks(36),
# bench_avg_prompt_tokens(37).
#   v4 (26 cols)   — pre-spec-decode schema
#   v5 (32 cols)   — SPEC-DEC-004 speculative-decoding fields spec_type(27),
#                    spec_draft_model(28), spec_draft_n_max(29),
#                    spec_draft_ngl(30), spec_draft_device(31),
#                    spec_accept_len(32)
#   v6 (37 cols)   — AUTOTUNE workload(33) + ttft_ms(34) + bench_*(35-37)
#   v7 (45 cols)   — the 2b measurement columns 40-44 and ctx_policy(45), a recorded
#                    relationship between the certified MAX-ctx window and the observed
#                    input profile; empty means no verdict was requested.
# Signature:
#   __llm_autotune_profile_save <model> <backend> <ctx> <batch> <ubatch>
#       <parallel> <fit> <tps> [stamp] [prefill_tps] [p2_ctx] [p2_batch]
#       [p2_ubatch] [p2_tps] [p2_prefill] [kv_quant] [ngl]
#       [spec_type] [spec_draft_model] [spec_n_max] [spec_ngl] [spec_device]
#       [spec_accept_len] [workload] [ttft_ms] [meas_load] [meas_n]
#       [meas_spread_pct] [meas_drift_pct] [meas_state] [ctx_policy]
#       [llama_build] [gpu_carve] [threads_override] [mmap_mode] [flash_attn]
#       [moe_placement] [engram]
#   Profile 1 (existing columns) = max-ctx config; prefill_tps (col 21) is its
#   prompt-eval throughput. Profile 2 (cols 22-26) = max-decode-TPS config for
#   interactive flows. kv_quant (col 5, "QUANT/type-k/type-v"), ngl (col 7)
#   and the spec fields (cols 27-32) are only written when explicitly
#   provided — legacy callers that omit them leave those fields untouched.
#   workload (col 33) records which scoring prompt set certified the winner
#   (chat|legal|agentic|mix, AUTOTUNE-001); ttft_ms (col 34) is the measured
#   time-to-first-token at the winning ctx (AUTOTUNE-003).  The bench_*
#   columns (35-37) are written by the investigator's bench companion
#   (AUTOTUNE-005), never by this function.  ctx_policy (col 45) is the verdict of
#   __autotune_window_policy over the observed bench_avg_prompt_tokens: it records
#   that a certified MAX-ctx window over/under/fits what the investigator actually
#   sends, or profile-missing when no profile was measured.  gpu_carve (col 48) is the
#   card's total in MiB at measurement time — the pool the tps was taken in — replaced by
#   each save and left untouched when the caller passes nothing.
# @returns 0 on success, 1 on validation/write failure.
# ---------------------------------------------------------------------------
function __llm_autotune_profile_save() {
    if ! declare -F __llm_registry_with_lock >/dev/null 2>&1; then
        warn "autotune: REFUSING registry write — registry lock helper (11a) is not loaded"
        # 3 = registry lock helper not loaded; refusing unlocked write
        return 3
    fi
    __llm_registry_with_lock "$LLM_REGISTRY" __llm_autotune_profile_save_locked "$@"
}

# __llm_autotune_profile_save_locked — the profile_save body; caller holds the lock.
function __llm_autotune_profile_save_locked() {
    local model_num="${1:-}"
    local backend="${2:-llama_server}"
    local ctx_size="${3:-}"
    local batch="${4:-}"
    local ubatch="${5:-}"
    local parallel="${6:-}"
    local fit_target_mb="${7:-}"
    local tps="${8:-}"
    local stamp="${9:-}"
    local prefill_tps="${10:-}"
    local p2_ctx="${11:-}"
    local p2_batch="${12:-}"
    local p2_ubatch="${13:-}"
    local p2_tps="${14:-}"
    local p2_prefill="${15:-}"
    local kv_quant="${16:-}"
    local ngl="${17:-}"
    local spec_type="${18:-}"
    local spec_draft_model="${19:-}"
    local spec_n_max="${20:-}"
    local spec_ngl="${21:-}"
    local spec_device="${22:-}"
    local spec_accept_len="${23:-}"
    local workload="${24:-}"
    local ttft_ms="${25:-}"
    local meas_load="${26:-}" meas_n="${27:-}" meas_spread_pct="${28:-}" meas_drift_pct="${29:-}" meas_state="${30:-}"
    local ctx_policy="${31:-}"
    local llama_build="${32:-}"
    local gpu_carve="${33:-}"
    # Threads (2026-11-18): the tuner can now PROBE the count, so the winner has to be
    # writable.  Empty keeps the row's current value — the behaviour every existing caller
    # had, and what a skipped probe must do rather than silently resetting the column.
    # Slot 34 (after gpu_carve at 33); slot 29 is meas_drift_pct.
    local threads_override="${34:-}"
    local mmap_mode_override="${35:-}"
    local flash_attn_override="${36:-}"
    # moe_placement (col 49) — where this row's EXPERT weights live.  Slot 37, after the
    # three overrides, so no existing positional caller shifts.  Empty means "this caller has
    # no placement to report" and the awk leaves the column ALONE, exactly like gpu_carve: a
    # caller that did not place the experts must not erase the placement a measured run
    # recorded.
    local moe_placement="${37:-}"
    # engram (col 51) — the certified per-layer-embedding offload verdict.  Slot 38,
    # after moe_placement, so no existing positional caller shifts.  Empty means "this
    # caller has no verdict to report" and the awk leaves the column ALONE: a re-tune
    # that never reached the sweep must not erase a recorded choice.
    local engram="${38:-}"
    # spec_draft_sampling (col 53) — certified draft-sampling mode.  Slot 39,
    # after engram, so no existing positional caller shifts.  Empty leaves
    # the column alone; __CLEAR__ spec clears it in the awk below.
    local spec_sampling="${39:-}"
    if [[ -n "$threads_override" ]] && [[ ! "$threads_override" =~ ^[1-9][0-9]*$ ]]
    then
        warn "  ERROR: threads must be a positive integer (got '$threads_override')"
        return 1
    fi
    case "$mmap_mode_override" in
        ""|auto|on|off) ;;
        *) mmap_mode_override="" ;;
    esac
    case "$flash_attn_override" in
        ""|on|off) ;;
        *) flash_attn_override="" ;;
    esac
    local profile_file="$LLM_REGISTRY"

    # $1 is a row NUMBER or a model FILE name; both are accepted so existing callers
    # keep working, but the row is MATCHED by file name.  A rescan between a run and
    # its save cannot then write one model's measurements onto another (2026-09-16:
    # adding a model moved every row after it, so a number captured before the scan
    # pointed at a different model afterwards).
    local model_file="" _model_row=""
    if [[ "$model_num" =~ ^[0-9]+$ ]]; then
        _model_row="$model_num"
        model_file="$(__llm_registry_file_for_row "$model_num")"
    else
        model_file="$model_num"
        _model_row="$(__llm_registry_row_for_file "$model_num")"
    fi
    # Both must resolve.  A name that is not in the registry used to fall through to an
    # awk that matched nothing: it changed no row and returned 0, so a typo read as a
    # successful save.  Fail loudly instead.
    [[ -n "$model_file" && -n "$_model_row" ]] || return 1

    [[ "$ctx_size" =~ ^[0-9]+$ ]] || return 1
    [[ "$batch" =~ ^[0-9]+$ ]] || return 1
    [[ "$ubatch" =~ ^[0-9]+$ ]] || return 1
    [[ "$parallel" =~ ^[0-9]+$ ]] || return 1
    [[ "$fit_target_mb" =~ ^[0-9]+$ ]] || return 1
    [[ "$tps" =~ ^[0-9]+(\.[0-9]+)?$ ]] || tps="0"

    # Optional profile-2 / measurement fields — empty means "not provided":
    # keep whatever the row already holds (or pad empty for legacy rows).
    [[ "$stamp" =~ ^[0-9]+$ ]] || stamp=""
    [[ "$prefill_tps" =~ ^[0-9]+(\.[0-9]+)?$ ]] || prefill_tps=""
    [[ "$p2_ctx" =~ ^[0-9]+$ ]] || p2_ctx=""
    [[ "$p2_batch" =~ ^[0-9]+$ ]] || p2_batch=""
    [[ "$p2_ubatch" =~ ^[0-9]+$ ]] || p2_ubatch=""
    [[ "$p2_tps" =~ ^[0-9]+(\.[0-9]+)?$ ]] || p2_tps=""
    [[ "$p2_prefill" =~ ^[0-9]+(\.[0-9]+)?$ ]] || p2_prefill=""
    kv_quant=$(__llm_autotune_sanitize_token "$kv_quant")
    [[ "$ngl" =~ ^[0-9]+$ ]] || ngl=""
    local _clear_spec=0
    [[ "$spec_type" == "__CLEAR__" ]] && _clear_spec=1
    spec_type=$(__llm_autotune_sanitize_token "$spec_type")
    (( _clear_spec == 1 )) && spec_type="__CLEAR__"
    spec_draft_model=$(__llm_autotune_sanitize_token "$spec_draft_model")
    [[ "$spec_n_max" =~ ^[0-9]+$ ]] || spec_n_max=""
    [[ "$spec_ngl" =~ ^[0-9]+$ ]] || spec_ngl=""
    spec_device=$(__llm_autotune_sanitize_token "$spec_device")
    [[ "$spec_accept_len" =~ ^[0-9]+(\.[0-9]+)?$ ]] || spec_accept_len=""
    workload=$(__llm_autotune_sanitize_token "$workload")
    [[ "$ttft_ms" =~ ^[0-9]+(\.[0-9]+)?$ ]] || ttft_ms=""
    # 2b measurement columns: numeric when given, else empty (leave the column).
    [[ "$meas_load" =~ ^[0-9]+(\.[0-9]+)?$ ]] || meas_load=""
    [[ "$meas_n" =~ ^[0-9]+$ ]] || meas_n=""
    [[ "$meas_spread_pct" =~ ^[0-9]+(\.[0-9]+)?$ ]] || meas_spread_pct=""
    [[ "$meas_drift_pct" =~ ^[0-9]+(\.[0-9]+)?$ ]] || meas_drift_pct=""
    [[ "$meas_state" == "certified" || "$meas_state" == "indicative" \
        || "$meas_state" == "thermal-limited" ]] || meas_state=""
    # ctx_policy (col 45): only the verdict grammar __autotune_window_policy emits is
    # accepted; anything else is dropped rather than written as an unchecked label.
    if ! [[ "$ctx_policy" == "profile-missing" \
        || "$ctx_policy" =~ ^profile-(fits|over|under):[0-9]+$ ]]; then
        ctx_policy=""
    fi
    # gpu_carve (col 48): MiB, numeric only.  Empty means "this caller does not know the
    # carve", and the awk below then leaves the column ALONE — a caller that cannot read the
    # card must not erase the pool a measured run recorded.
    [[ "$gpu_carve" =~ ^[0-9]+$ ]] || gpu_carve=""
    # moe_placement (col 49): accepted in exactly the forms the header documents, anything
    # else DROPPED rather than written.  A rejected value is reported, not silently discarded:
    # a placement label that did not land is a row mislabelled as GPU-only, which is the
    # reading this column exists to prevent.
    if [[ -n "$moe_placement" ]] \
        && ! [[ "$moe_placement" =~ ^(cpu-moe(:[0-9]+)?|tensor|moe-cache:[0-9]+(,(0\.[0-9]+|1(\.0+)?))?)$ ]]
    then
        warn "  ERROR: moe_placement '$moe_placement' is not a recorded form" \
             "(cpu-moe, cpu-moe:N, tensor, moe-cache:MiB[,share]) — column left unchanged"
        moe_placement=""
    fi
    # engram (col 51): the only recorded verdicts are on/off — anything else is a
    # caller bug, dropped with a warning like moe_placement rather than stored.
    case "$engram" in
        ""|on|off) ;;
        *)
            warn "  ERROR: engram '$engram' is not a recorded verdict (on|off) — column left unchanged"
            engram=""
            ;;
    esac
    case "$spec_sampling" in
        ""|greedy|probabilistic) ;;
        *)
            warn "  ERROR: spec_draft_sampling '$spec_sampling' is not a recorded mode " \
                "(greedy|probabilistic) — column left unchanged"
            spec_sampling=""
            ;;
    esac

    # Registry hygiene: persist measured floats at a maximum of 2 decimal
    # places. The server timings carry full float64 precision (e.g. prefill
    # 143.09630118625265), which is noise in a config file consumers parse.
    tps=$(__llm_round2 "$tps")
    [[ -n "$prefill_tps" ]] && prefill_tps=$(__llm_round2 "$prefill_tps")
    [[ -n "$p2_tps" ]] && p2_tps=$(__llm_round2 "$p2_tps")
    [[ -n "$p2_prefill" ]] && p2_prefill=$(__llm_round2 "$p2_prefill")

    [[ -f "$profile_file" ]] || return 1

    # Update the model row in-place via awk: fields 8 (ctx), 10 (batch),
    # 11 (ubatch), 12 (parallel), 13 (fit), 14 (backend), 16 (flash_attn),
    # 17 (tps), 18 (autotuned); optional 5 (kv quant), 7 (ngl), 21-26
    # (prefill + profile 2). Legacy 20-column rows are padded to 26 so the
    # registry converges to the v4 schema on first save.
    # Auto-backup registry before mutating via shared helper.
    __llm_autotune_backup_registry "$profile_file"

    local _thread_cap="${LLAMA_THREAD_CAP:-6}"
    [[ "$_thread_cap" =~ ^[0-9]+$ ]] || _thread_cap=6
    # An EMPTY override means "keep the row's own count" — the behaviour every caller had
    # before the tuner probed threads.  0 is the sentinel the awk below reads as "none".
    local _threads_override="${threads_override:-0}"

    awk -F'|' -v f="$model_file" \
        -v ctx="$ctx_size" \
        -v batch="$batch" \
        -v ubatch="$ubatch" \
        -v parallel="$parallel" \
        -v fit="$fit_target_mb" \
        -v backend="$backend" \
        -v tps_val="$tps" \
        -v prefill_val="$prefill_tps" \
        -v p2_ctx_val="$p2_ctx" \
        -v p2_batch_val="$p2_batch" \
        -v p2_ubatch_val="$p2_ubatch" \
        -v p2_tps_val="$p2_tps" \
        -v p2_prefill_val="$p2_prefill" \
        -v kv_quant_val="$kv_quant" \
        -v ngl_val="$ngl" \
        -v spec_type_val="$spec_type" \
        -v spec_draft_model_val="$spec_draft_model" \
        -v spec_n_max_val="$spec_n_max" \
        -v spec_ngl_val="$spec_ngl" \
        -v spec_device_val="$spec_device" \
        -v spec_accept_len_val="$spec_accept_len" \
        -v workload_val="$workload" \
        -v ttft_ms_val="$ttft_ms" \
        -v meas_load_val="$meas_load" \
        -v meas_n_val="$meas_n" \
        -v meas_spread_val="$meas_spread_pct" \
        -v meas_drift_val="$meas_drift_pct" \
        -v meas_state_val="$meas_state" \
        -v ctx_policy_val="$ctx_policy" \
        -v llama_build_val="$llama_build" \
        -v gpu_carve_val="$gpu_carve" \
        -v moe_placement_val="$moe_placement" \
        -v engram_val="$engram" \
        -v spec_sampling_val="$spec_sampling" \
        -v thread_cap="$_thread_cap" \
        -v threads_override="$_threads_override" \
        -v mmap_val="$mmap_mode_override" \
        -v fa_val="$flash_attn_override" \
        -v header="$LLM_REGISTRY_HEADER" \
        'BEGIN {
            OFS="|"
            # Emit header unconditionally so a headerless registry
            # does not self-perpetuate (same guard as sync_state).  Header and
            # column count come from the ONE definition in 01-constants.
            print header
            ncols = split(header, _hdr, "|")
        }
        $1 == "#" { next }
        {
            # Pad legacy rows to the CURRENT schema (ncols, from the header) BEFORE
            # any field writes — awk extends NF only as far as the highest assigned
            # column, so a later write would otherwise cap the padded row at that
            # column.  A pre-gguf_ctx row has ctx AT 8 (the schema width before the
            # column existed was 49 fields, so NF <= 49 is exactly that case), so the
            # blank window is INSERTED there (shifting 8..oldNF up by one); appending
            # instead would leave ctx at 8 and misread every field after it.  A
            # post-gguf_ctx row short of the header — every live row the day the
            # engram column landed — is missing TRAILING columns only, so it pads at
            # the end; an insert at 8 would shift every field right and blank
            # gguf_ctx.
            if (NF <= 49) { for (i = ncols; i > 8; i--) $i = $(i-1); $8 = "" }
            else if (NF < ncols) { for (i = NF + 1; i <= ncols; i++) $i = "" }
            if ($3 == f) {
                # gguf_ctx (8) belongs to the model FILE and is written by scan, never
                # here: a save records what was SERVED (ctx, 9), not the ceiling it was
                # measured under.
                $9 = ctx; $11 = batch; $12 = ubatch; $13 = parallel
                $14 = fit; $15 = backend
                if (mmap_val != "") $16 = mmap_val
                if (fa_val != "") { $17 = fa_val } else if ($17 == "") { $17 = "on" }
                $18 = tps_val
                # Field 18 is the SCOPE key, not merely a flag: the --all-but-done
                # selector in bin/autotune-rows.sh takes rows whose field 18 is neither
                # "yes" nor "slow".  A row below LLM_MIN_TPS at EVERY ctx is DONE — it was
                # profiled and the answer is "too slow" — so leaving it "no" made every
                # future sweep re-spend a full descent on it (measured 2026-11-03: the
                # 39.8 GB 70B plateaued at 5.5-6.2 tps across 4096..131072, 13 probes).
                # The caller sets AUTOTUNE_SAVE_STATE=slow for that verdict; anything else
                # keeps "yes", so a certified save is unchanged.
                $19 = (ENVIRON["AUTOTUNE_SAVE_STATE"] == "slow" ? "slow" : "yes")
                if (kv_quant_val != "") $5 = kv_quant_val
                if (ngl_val != "") $7 = ngl_val
                if (prefill_val != "") $22 = prefill_val
                if (p2_ctx_val != "") {
                    $23 = p2_ctx_val; $24 = p2_batch_val; $25 = p2_ubatch_val
                    $26 = p2_tps_val; $27 = p2_prefill_val
                }
                if (spec_type_val == "__CLEAR__") {
                    $28 = ""; $29 = ""; $30 = ""; $31 = ""; $32 = ""; $33 = ""
                    $53 = ""
                } else {
                    if (spec_type_val != "") $28 = spec_type_val
                    if (spec_draft_model_val != "") $29 = spec_draft_model_val
                    if (spec_n_max_val != "") $30 = spec_n_max_val
                    if (spec_ngl_val != "") $31 = spec_ngl_val
                    if (spec_device_val != "") $32 = spec_device_val
                    if (spec_accept_len_val != "") $33 = spec_accept_len_val
                }
                if (workload_val != "") $34 = workload_val
                if (ttft_ms_val != "") $35 = ttft_ms_val
                # 2b: columns 40-44 carry the measurement provenance, one block so
                # they are set together and a partial write cannot half-fill them.
                if (meas_state_val != "") {
                    $41 = meas_load_val; $42 = meas_n_val; $43 = meas_spread_val
                    $44 = meas_drift_val; $45 = meas_state_val
                }
                # ctx_policy (46) is written only when a verdict was requested, so a
                # caller that does not evaluate the observed profile leaves it alone.
                if (ctx_policy_val != "") $46 = ctx_policy_val
                # BUILD IDENTITY (47-48, card 8d144104).  Col 47 is the build the binary that
                # MEASURED this row reported; col 48 keeps the build it replaced when a re-bench
                # ran under a DIFFERENT one, so the older measurement stays distinguishable
                # rather than being silently overwritten.  The same build re-saved leaves 48
                # alone, so a repeat run does not erase the history.
                if (llama_build_val != "") {
                    if ($47 != "" && $47 != llama_build_val) $48 = $47
                    $47 = llama_build_val
                }
                # GPU CARVE (48): the pool this measurement was taken in.  REPLACED rather than
                # kept beside an older value — col 17 is replaced by this same save, so a carve
                # left over from the previous run would name a pool the new figure was not
                # measured in.
                if (gpu_carve_val != "") $49 = gpu_carve_val
                # MOE EXPERT PLACEMENT (49): where this row of experts lives.  Written only
                # when the caller states it, so a caller with nothing to report cannot erase a
                # placement a measured run recorded.  An empty value is therefore NOT a way to
                # clear the column; that needs an editor on the row.  No apostrophes or double
                # quotes below: the awk program is single-quoted and either would end it early.  No double quotes below:
                # the awk program is single-quoted, and one would end it early.
                if (moe_placement_val != "") $50 = moe_placement_val
                # ENGRAM OFFLOAD VERDICT (51): on/off only, written when the sweep
                # reached a verdict; empty leaves a previously recorded choice alone.
                if (engram_val != "") $51 = engram_val
                # SPEC DRAFT SAMPLING (53): greedy|probabilistic, validated above.
                if (spec_sampling_val != "") $53 = spec_sampling_val
                # THREADS (10): the tuner measured this count, so it is written where every
                # launch reads it.  The CLAMP below still applies afterwards, so a probe
                # can never store more than the host allows.
                if (threads_override > 0) $10 = threads_override
            }
            # SPEC-DEC-002: clamp the stored thread count to the host
            # LLAMA_THREAD_CAP (0 = uncapped, 6 on i9-12900HK P-cores).
            if (thread_cap > 0 && $10 != "" && $10 + 0 > thread_cap) $10 = thread_cap
            print
        }' "$profile_file" > "${profile_file}.tmp.$$"

    # Safety: never replace the registry with an empty or truncated file.
    if [[ -s "${profile_file}.tmp.$$" ]] && [[ "$(wc -l < "${profile_file}.tmp.$$")" -ge 2 ]]
    then
        __llm_atomic_replace_file "${profile_file}.tmp.$$" "$profile_file" || {
            rm -f "${profile_file}.tmp.$$"
            return 1
        }
    else
        rm -f "${profile_file}.tmp.$$"
        return 1
    fi

    # Write verification (2026-10-12).  A registry write has silently VANISHED before
    # (2026-09-22: the row-21 retune's saved tps never persisted), and an awk whose $3
    # matched no row changed nothing and still returned 0.  Read the row BACK after the
    # mv and fail closed unless field 18 is the requested tps and field 19 is 'yes' —
    # and, when a ctx_policy was requested, unless field 46 is exactly that verdict too.
    # No message here: the CALLER must treat a non-zero return as fatal, not a warning.
    local _verified="" _v_tps="" _v_autotuned="" _v_meas_state="" _v_policy=""
    if ! _verified="$(awk -F'|' -v f="$model_file" \
            '$3 == f {print $18 "|" $19 "|" $45 "|" $46; exit}' "$profile_file")"; then
        _verified=""
    fi
    IFS='|' read -r _v_tps _v_autotuned _v_meas_state _v_policy <<< "$_verified"
    # The expected state, not a hardcoded "yes": a below-floor save legitimately writes
    # "slow" (2026-11-03) and this verifier is what refused it — the write was correct and
    # the check insisted on the certified value.
    local _want_state="yes"
    [[ "${AUTOTUNE_SAVE_STATE:-}" == "slow" ]] && _want_state="slow"
    if [[ "$_v_tps" != "$tps" || "$_v_autotuned" != "$_want_state" ]]; then
        return 1
    fi
    if [[ -n "$meas_state" && "$_v_meas_state" != "$meas_state" ]]; then
        return 1
    fi
    if [[ -n "$ctx_policy" && "$_v_policy" != "$ctx_policy" ]]; then
        return 1
    fi
}

# ---------------------------------------------------------------------------
# __llm_autotune_profile_save_json <json_path> — Pydantic v2 validated save + read-back.
# ---------------------------------------------------------------------------
function __llm_autotune_profile_save_json() {
    [[ -r "${1:-}" && -f "$LLM_REGISTRY" ]] || return 1
    if ! declare -F __llm_registry_with_lock >/dev/null 2>&1; then
        warn "autotune: REFUSING registry write — registry lock helper (11a) is not loaded"
        # 3 = registry lock helper not loaded; refusing unlocked write
        return 3
    fi
    __llm_registry_with_lock "$LLM_REGISTRY" __llm_autotune_profile_save_json_locked "$@"
}

# __llm_autotune_profile_save_json_locked — the save_json body; caller holds the lock.
function __llm_autotune_profile_save_json_locked() {
    local json_path="${1:-}"
    local profile_file="$LLM_REGISTRY"
    [[ -r "$json_path" && -f "$profile_file" ]] || return 1

    local _py_pair _py _rec_repo
    _py_pair="$(__llm_autotune_record_python)" || return 1
    _py="${_py_pair%%|*}"
    _rec_repo="${_py_pair#*|}"

    __llm_autotune_backup_registry "$profile_file"
    if ! PYTHONPATH="$_rec_repo" "$_py" -m tools.autotune_record update-registry \
        --registry "$profile_file" \
        --tmp "${profile_file}.tmp.$$" \
        --json "$json_path" \
        --header "$LLM_REGISTRY_HEADER" >/dev/null
    then
        rm -f "${profile_file}.tmp.$$"
        return 1
    fi
    if [[ ! -s "${profile_file}.tmp.$$" ]] || [[ "$(wc -l < "${profile_file}.tmp.$$")" -lt 2 ]]
    then
        rm -f "${profile_file}.tmp.$$"
        return 1
    fi
    __llm_atomic_replace_file "${profile_file}.tmp.$$" "$profile_file" || {
        rm -f "${profile_file}.tmp.$$"
        return 1
    }
    PYTHONPATH="$_rec_repo" "$_py" -m tools.autotune_record verify-registry \
        --registry "$profile_file" \
        --json "$json_path" || return 1
}

# (Removed 2026-09-20: __llm_autotune_verify_winner — its only caller was deleted in
# b48e8dbe ("remove dead autotune code"), leaving the definition unreferenced.)

# ---------------------------------------------------------------------------
# __llm_autotune_mark_state <model> <state> — record a TERMINAL verdict on a row.
#
# DEF-024: a model the backend cannot load was indistinguishable from a certified one —
# its FIT column still carried a value and nothing in STATE said otherwise, so every
# consumer believed it was usable.  This writes the registry's OWN vocabulary into the
# column that already expresses that judgement (meas_state, col 44: certified |
# indicative | unacceptable — see 01-constants' header note) rather than inventing a
# column or a second state machine.
#
# ONLY `unacceptable` is accepted, and deliberately so: it is the one terminal value
# that takes a row out of the plan.  A caller wanting to say "certified" or "indicative"
# has a measurement to record and must use __llm_autotune_profile_save, which carries it
# together with the numbers it describes.
#
# @args <row-number|model-file> <unacceptable>
# @returns 0 when the row holds the requested state afterwards, 1 otherwise (fail closed:
# a caller must treat 1 as "the row still reads usable", not as a warning).
# ---------------------------------------------------------------------------
function __llm_autotune_mark_state() {
    [[ "${2:-}" == "unacceptable" && -n "${1:-}" && -f "$LLM_REGISTRY" ]] || return 1
    if ! declare -F __llm_registry_with_lock >/dev/null 2>&1; then
        warn "autotune: REFUSING registry write — registry lock helper (11a) is not loaded"
        # 3 = registry lock helper not loaded; refusing unlocked write
        return 3
    fi
    __llm_registry_with_lock "$LLM_REGISTRY" __llm_autotune_mark_state_locked "$@"
}

# __llm_autotune_mark_state_locked — the mark_state body; caller holds the lock.
function __llm_autotune_mark_state_locked() {
    local model_ref="${1:-}" state="${2:-}"
    [[ "$state" == "unacceptable" ]] || return 1
    [[ -n "$model_ref" ]] || return 1

    # Same identity rule as the save: a FILE name is the row's identity; a number is
    # resolved through the registry helpers and matched by file, so a rescan cannot make
    # this mark land on another model.
    local model_file=""
    if [[ "$model_ref" =~ ^[0-9]+$ ]]; then
        model_file="$(__llm_registry_file_for_row "$model_ref")"
    else
        model_file="$model_ref"
    fi
    [[ -n "$model_file" ]] || return 1
    [[ -f "$LLM_REGISTRY" ]] || return 1
    awk -F'|' -v f="$model_file" '$3 == f {found=1} END {exit !found}' "$LLM_REGISTRY" || return 1

    # Auto-backup, as the profile save does: a state stamp must not be the one write that
    # has no way back.
    local _backup_dir
    _backup_dir="$(dirname "$LLM_REGISTRY")/backups"
    mkdir -p "$_backup_dir"
    # Same rule as the profile save: a failed backup must not refuse the write (the row's own
    # verification below decides that), and must not be silent either.
    _bk_dest="$_backup_dir/models.conf.$(date +%Y%m%d-%H%M%S)"
    if ! _bk_err=$(cp "$LLM_REGISTRY" "$_bk_dest" 2>&1); then
        warn "autotune: backup FAILED ($_bk_err) — continuing with no rollback copy at $_bk_dest"
    fi

    local _reg_tmp
    _reg_tmp=$(mktemp "${LLM_REGISTRY}.tmp.XXXXXX") || return 1
    awk -F'|' -v f="$model_file" -v st="$state" -v header="$LLM_REGISTRY_HEADER" '
        BEGIN { OFS="|"; print header; ncols = split(header, _hdr, "|") }
        $1 == "#" { next }
        {
            if (NF >= 20 && NF < ncols) { for (i = NF + 1; i <= ncols; i++) $i = "" }
            if ($3 == f) { $45 = st }
            print
        }' "$LLM_REGISTRY" > "$_reg_tmp" || { rm -f "$_reg_tmp"; return 1; }

    if [[ -s "$_reg_tmp" ]] && [[ "$(wc -l < "$_reg_tmp")" -ge 2 ]]; then
        # swallow-ok: a failed mv leaves the original registry in place and the read-back below refuses
        mv "$_reg_tmp" "$LLM_REGISTRY" 2>/dev/null || { rm -f "$_reg_tmp"; return 1; }
    else
        rm -f "$_reg_tmp"
        return 1
    fi

    # Read the row BACK: an awk whose $3 matched nothing changed nothing and still exits 0
    # (the same trap the profile save closed on 2026-10-12).
    local _v_state
    _v_state=$(awk -F'|' -v f="$model_file" '$3 == f {print $45; exit}' "$LLM_REGISTRY")
    [[ "$_v_state" == "$state" ]] || return 1
    return 0
}


# ---------------------------------------------------------------------------
# __autotune_model_bytes <path> — the WEIGHT FOOTPRINT of the model a row names.
# @stdout bytes (0 when nothing is readable)
#
# A row names ONE FILE, but llama.cpp loads the whole shard SET: a split GGUF is
# written <stem>-00001-of-00003.gguf and the loader opens every shard. A stat on
# the named path therefore reports shard 1 and under-counts the model — measured
# 2026-11-04 in this box's own log, twice in one afternoon:
#   * the 88.0 GiB Flash-Next row printed "model 42788 MiB" (shard 1 of 3) and
#     derived START_CTX 262144 from it;
#   * the 53.9 GiB 70B row printed "model 38016 MiB" (shard 1 of 2).
# Every consumer of MODEL_BYTES inherits the shortfall: BUDGET and START_CTX are
# sized against a model roughly half its real size, so the probe starts far above
# what can fit and the failure arrives as a launch error instead of a refusal.
function __autotune_model_bytes() {
    local path="${1:-}" total=0 f
    [[ -n "$path" ]] || { printf '0'; return 0; }
    if [[ "$path" =~ ^(.*)-[0-9]{5}-of-[0-9]{5}\.gguf$ ]]; then
        local stem="${BASH_REMATCH[1]}" part
        for f in "$stem"-[0-9][0-9][0-9][0-9][0-9]-of-[0-9][0-9][0-9][0-9][0-9].gguf; do
            [[ -f "$f" ]] || continue
            part=$(stat --format=%s "$f") || part=0
            [[ "$part" =~ ^[0-9]+$ ]] || part=0
            total=$(( total + part ))
        done
        printf '%s' "$total"
        return 0
    fi
    local single
    single=$(stat --format=%s "$path") || single=0
    [[ "$single" =~ ^[0-9]+$ ]] || single=0
    printf '%s' "$single"
}

# __autotune_split_shards_missing <path> — the shard file names a split GGUF's OWN
# -NNNNN-of-NNNNN declaration requires and the file's directory does not hold.
# @stdout one missing file name per line; EMPTY when the set is complete or the file is
#         not a split at all.
#
# A row names ONE FILE.  llama.cpp opens the whole SET, so a set missing any member is a
# model that cannot load at ANY ctx — and that is a DOWNLOAD fault, not a property of the
# architecture.  Measured 2026-11-02 (AUTOTUNE-SHARD-001): three of eight rows on disk were
# shard 1 of N with the rest absent, and the batch reported each as "unsupported model —
# model cannot be loaded at any ctx", retried with --flash-attn off (a different hypothesis
# that cannot succeed), and left the operator concluding the QUANT was broken on this card.
# The missing-shard list is what makes the sentence true, so it is returned rather than a
# boolean: the refusal names the files.
#
# Siblings are looked for beside the named file, never in the store root: a nested download's
# shards live in its own directory (11e reunites a family, but a family that was never
# complete has nothing to reunite).
#
# Pure on purpose — no logging, no profile dependencies — so a test can drive it against
# fixture shards without sourcing the console.
function __autotune_split_shards_missing() {
    local path="${1:-}" _dir _fname _expected _i _prefix _want
    [[ -n "$path" ]] || return 0
    _dir=$(dirname -- "$path")
    _fname=$(basename -- "$path")
    [[ "$_fname" =~ -([0-9]{5})-of-([0-9]{5})\.gguf$ ]] || return 0
    _expected=$(( 10#${BASH_REMATCH[2]} ))
    (( _expected > 1 )) || return 0
    _prefix="${_fname%-[0-9][0-9][0-9][0-9][0-9]-of-*.gguf}"
    for (( _i = 1; _i <= _expected; _i++ ))
    do
        printf -v _want '%s-%05d-of-%05d.gguf' "$_prefix" "$_i" "$_expected"
        [[ -f "$_dir/$_want" ]] || printf '%s\n' "$_want"
    done
    return 0
}

# __autotune_split_refusal <path> — the sentence that refuses an INCOMPLETE split GGUF, or
# nothing when the set is whole.
# @stdout "shard P of N present — expecting <names>" and nothing when the set is complete.
# @returns 0 always (the caller tests the OUTPUT, so a set that is complete and a helper that
#          is missing are both "say nothing" rather than two different empty states).
#
# Pure on purpose: every input is an argument, nothing here touches the card, the registry or
# the ledger, so the rule can be unit-tested without a GPU and without running the script
# (tests/unit/112-autotune-split-shard.bats).
function __autotune_split_refusal() {
    local path="${1:-}" _missing _count _expected=0 _present _list
    declare -f __autotune_split_shards_missing &>/dev/null || return 0
    _missing=$(__autotune_split_shards_missing "$path")
    [[ -n "$_missing" ]] || return 0
    _count=$(printf '%s\n' "$_missing" | grep -c .)
    if [[ "${path##*/}" =~ -[0-9]{5}-of-([0-9]{5})\.gguf$ ]]; then
        _expected=$(( 10#${BASH_REMATCH[1]} ))
    fi
    # The named file EXISTS (the caller checked it), so at least one shard is present; this
    # fallback keeps that true if the name ever stops matching.
    (( _expected > 0 )) || _expected=$(( _count + 1 ))
    _present=$(( _expected - _count ))
    _list=$(printf '%s' "$_missing" | tr '\n' ' ')
    _list="${_list% }"
    printf 'shard %s of %s present — expecting %s' "$_present" "$_expected" "$_list"
}

# __autotune_staged_shard_bytes <path> — bytes a LOAD must stage in HOST RAM.
# @stdout the largest single shard of a split GGUF; 0 for a single file.
#
# The asymmetry is measured, not assumed. A single-file model is mmapped and never
# needs its own size in guest RAM: gpt-oss-120b (62,340 MiB, one file) certified on
# 2026-11-03 with only 16,052 MiB of MemAvailable. A SPLIT model is different — the
# loader takes one whole shard as a CUDA_Host buffer, and on 2026-11-04 that killed
# the 88 GiB Flash-Next row outright:
#   Out of memory: Killed process 11291 (llama-server) ... shmem-rss:36494880kB
# 34.8 GiB staged into a ~35 GiB guest, after a launch that had 70,351 MiB of VRAM
# free — so the wall was host RAM, not the card.
# Returning 0 for a single file is what keeps this gate from refusing every large
# model that mmap handles perfectly well today.
function __autotune_staged_shard_bytes() {
    local path="${1:-}" max=0 f part
    [[ -n "$path" ]] || { printf '0'; return 0; }
    [[ "$path" =~ ^(.*)-[0-9]{5}-of-[0-9]{5}\.gguf$ ]] || { printf '0'; return 0; }
    local stem="${BASH_REMATCH[1]}"
    for f in "$stem"-[0-9][0-9][0-9][0-9][0-9]-of-[0-9][0-9][0-9][0-9][0-9].gguf; do
        [[ -f "$f" ]] || continue
        part=$(stat --format=%s "$f") || part=0
        [[ "$part" =~ ^[0-9]+$ ]] || part=0
        (( part > max )) && max=$part
    done
    printf '%s' "$max"
}

# __autotune_staging_fits <staged_bytes> <memavailable_bytes> <margin_bytes>
# @exit 0 when the shard can be staged with the margin intact, 1 when it cannot.
# A non-split model (staged_bytes 0) always fits — see __autotune_staged_shard_bytes.
function __autotune_staging_fits() {
    local staged="${1:-0}" avail="${2:-0}" margin="${3:-0}"
    [[ "$staged" =~ ^[0-9]+$ ]] || staged=0
    [[ "$avail" =~ ^[0-9]+$ ]] || avail=0
    [[ "$margin" =~ ^[0-9]+$ ]] || margin=0
    (( staged == 0 )) && return 0
    (( staged + margin <= avail ))
}

# ---------------------------------------------------------------------------
# __kv_mb_per_1k — Estimate KV cache cost per 1K tokens (G-5 audit).
# Uses n_layers when available (from GGUF metadata), falls back to 48.0 MB/1K.
# The old sqrt(model_mb)*0.08 heuristic was 8-48x too optimistic.
# Reference: llama.cpp KV cache = (K_dtype + V_dtype) * n_embd_head * n_kv_heads * n_layers
# The autotune runs --cache-type-k/v q8_0 (both K and V quantized), so the cost
# per layer per 1K tokens is 2 * n_kv_heads * head_dim bytes. For a 3B-class
# model (8 KV heads, 128 head dim) that is ~2.1 MB/layer/1K. The prior 0.5
# assumed only 2 KV heads and under-estimated ~4x, so START_CTX overshot into
# the KV-spill regime (a 2.5GB model got 109K when its filled-cache ceiling is
# ~27K) — which wasted Phase-4 descent levels AND leaked GPU VA on every
# huge-ctx CUDA context (WSL2 dxgkrnl degradation, 2026-09-05).
# ---------------------------------------------------------------------------
function __kv_mb_per_1k() {
    local n_layers="${1:-0}" kv_heads="${2:-0}" head_dim="${3:-0}" bpe="${4:-1.06}"
    local swa_layers="${5:-0}"
    [[ "$n_layers" =~ ^[0-9]+$ ]] || n_layers=0
    [[ "$kv_heads" =~ ^[0-9]+$ ]] || kv_heads=0
    [[ "$head_dim" =~ ^[0-9]+$ ]] || head_dim=0
    [[ "$swa_layers" =~ ^[0-9]+$ ]] || swa_layers=0
    # Marginal rate: SWA layers stop growing at their window, so only the
    # global layers price each extra 1k. The fixed SWA term is priced by
    # __kv_mb_at_ctx and subtracted from the budget by the ctx clamp.
    (( swa_layers > 0 && swa_layers < n_layers )) && n_layers=$((n_layers - swa_layers))
    # Mirror of the "one budget, two pools" defect this closes (card bf92711c): the old
    # constant was n_layers * 2.0 MiB per 1k tokens REGARDLESS of KV width — no KV heads,
    # no head dimension, no dtype.  For a GQA model with 8 KV heads the real cost is far
    # below that; for a model without GQA it is far above, so the probe's start ctx was
    # wrong in both directions and the wrongness was invisible.  Now the arithmetic comes
    # from the GGUF's own geometry when the header carries it (fields 6 and 7 of
    # __gguf_metadata), and falls back to the old constant — SAYING SO — when it does not.
    #   bytes/token = n_layers * 2 (K and V) * kv_heads * head_dim * bytes_per_element
    #   MiB per 1k    = bytes/token * 1024 / 1048576
    # bpe defaults to 1.06 bytes/element, which is q8_0 (32 values per 34 bytes) — the KV
    # dtype the probes and the resident lanes use.  f16 would be ~1.88x larger.
    if (( n_layers > 0 && kv_heads > 0 && head_dim > 0 )); then
        awk -v L="$n_layers" -v h="$kv_heads" -v d="$head_dim" -v b="$bpe" \
            'BEGIN{printf "%.2f", (L * 2 * h * d * b * 1024) / 1048576}'
    elif (( n_layers > 0 )); then
        awk -v L="$n_layers" 'BEGIN{printf "%.2f", L * 2.0}'
    else
        echo "48.0"
    fi
}


# __kv_mb_at_ctx <layers> <kv_heads> <head_dim> <bpe> <ctx> <swa_layers> <swa_window>
# Exact KV MiB at a context: global layers scale with ctx, SWA layers with
# min(ctx, window). Unknown geometry prints 0 (no arithmetic, no verdict).
function __kv_mb_at_ctx() {
    local L="${1:-0}" h="${2:-0}" d="${3:-0}" bpe="${4:-1.06}" ctx="${5:-0}"
    local swa="${6:-0}" win="${7:-0}"
    [[ "$L" =~ ^[0-9]+$ && "$h" =~ ^[0-9]+$ && "$d" =~ ^[0-9]+$ ]] || { echo "0"; return 0; }
    [[ "$ctx" =~ ^[0-9]+$ ]] || ctx=0
    [[ "$swa" =~ ^[0-9]+$ ]] || swa=0
    [[ "$win" =~ ^[0-9]+$ ]] || win=0
    (( L > 0 && h > 0 && d > 0 )) || { echo "0"; return 0; }
    (( swa > L )) && swa=$L
    awk -v L="$L" -v h="$h" -v d="$d" -v b="$bpe" -v c="$ctx" -v s="$swa" -v w="$win" \
        'BEGIN{ sw = (w > 0 && c > w) ? w : c;
                printf "%.2f", (((L - s) * c + s * sw) * 2 * h * d * b) / 1048576 }'
}

# ---------------------------------------------------------------------------
# __autotune_host_weight_bytes — the part of a row's weights that lands in GUEST RAM.
#   args: model_bytes n_layers ngl
#   stdout: bytes (0 when every layer is offloaded, or when either count is unknown)
# The GPU pool holds the OFFLOADED layers; whatever `ngl` leaves behind is resident in the
# guest, and on a unified host that is the small side (98304 MiB pool vs 29.8 GiB host on the
# 2026-11-03 boot).  ngl >= n_layers means nothing is left in host RAM — including the 999
# "max offload" sentinel every bench spawn uses.  Unknown geometry returns 0 rather than a
# guess: this number can refuse a run, and a refusal must be arithmetic, not a guess.
# ---------------------------------------------------------------------------
function __autotune_host_weight_bytes() {
    local model="${1:-0}" layers="${2:-0}" ngl="${3:-999}"
    [[ "$model" =~ ^[0-9]+$ ]] || model=0
    [[ "$layers" =~ ^[0-9]+$ ]] || layers=0
    [[ "$ngl" =~ ^[0-9]+$ ]] || ngl=999
    if (( model == 0 || layers == 0 || ngl >= layers ))
    then
        printf '0\n'
        return 0
    fi
    (( ngl < 0 )) && ngl=0
    awk -v m="$model" -v L="$layers" -v n="$ngl" 'BEGIN{printf "%d", (m * (L - n)) / L}'
}

# ---------------------------------------------------------------------------
# __autotune_host_budget_verdict — does the host side admit this run?
#   args: footprint_bytes avail_bytes [factor_pct] [tight_pct]
#   stdout: fits | clamp | refuse | unknown
# footprint is what the run must hold in GUEST RAM (weights not offloaded + staging), and
# avail is MemAvailable.  factor_pct is the stated bound — the default 100 says the footprint
# may not exceed MemAvailable at all; a caller may lower it to keep headroom.  tight_pct is
# the band below the bound where the run still goes ahead but asks for the SMALLEST probe,
# because the host, not the card, is the side that would decide the failure.  `unknown` is
# returned for an unreadable MemAvailable: no arithmetic means no verdict, and the caller
# says so instead of pretending the host was measured.
# ---------------------------------------------------------------------------
function __autotune_host_budget_verdict() {
    local need="${1:-0}" avail="${2:-0}" factor="${3:-100}" tight="${4:-75}"
    [[ "$need" =~ ^[0-9]+$ ]] || need=0
    [[ "$avail" =~ ^[0-9]+$ ]] || avail=0
    [[ "$factor" =~ ^[0-9]+$ ]] && (( factor >= 1 && factor <= 100 )) || factor=100
    [[ "$tight" =~ ^[0-9]+$ ]] && (( tight >= 0 && tight <= 100 )) || tight=75
    (( tight > factor )) && tight=$factor
    if (( avail == 0 ))
    then
        printf 'unknown\n'
        return 0
    fi
    if (( need > avail * factor / 100 ))
    then
        printf 'refuse\n'
    elif (( need > avail * tight / 100 ))
    then
        printf 'clamp\n'
    else
        printf 'fits\n'
    fi
}

# __kv_geometry_known — did the GGUF header carry usable KV geometry?
#   args: kv_heads head_dim   returns 0 when both are positive integers
# A PURE predicate so the CALLER decides how to report a fallback: the warning belongs on
# the run's own stderr through its warn() helper, not on a library function, and keeping it
# out of __kv_mb_per_1k leaves that function a single output stream (its number).
function __kv_geometry_known() {
    local kv_heads="${1:-0}" head_dim="${2:-0}"
    [[ "$kv_heads" =~ ^[0-9]+$ ]] && (( kv_heads > 0 )) || return 1
    [[ "$head_dim" =~ ^[0-9]+$ ]] && (( head_dim > 0 )) || return 1
    return 0
}

# ---------------------------------------------------------------------------
# __gguf_layout_verdict — is this file ONE model this build can load?
#   args: block_count split_count max_blk   stdout: ok | short | split | unknown
# A PURE predicate, like __kv_geometry_known, so the caller owns the wording.
#
#   short   — the header declares N blocks and the highest physical block index is
#             below N-1, i.e. the file is missing its tail.  Measured 2026-11-24 on
#             Inkling-2-Mini (declared 48, physical 0..23): the loader reports
#             "check_tensor_dims: tensor 'blk.24.attn_q.weight' not found", which names
#             the FIRST absent layer and never says the file is short.  It also reads
#             as a loader/build problem, so the operator re-downloads the same revision
#             or rebuilds llama.cpp — neither of which can fix a truncated file.
#   split   — split.count > 1, so this file is one shard of a multi-part model.  It can
#             only load beside its siblings; alone it looks exactly like `short`.
#   unknown — max_blk is not a measurement (-1 = the census never reached the tensor
#             table, -2 = it stopped part-way).  A LOW maximum would read as a pass, so
#             an absent measurement must never be reported as one.
#
# Why declared-vs-physical and not tensor NAMES: this is the check that needs no table
# of what llama.cpp currently calls a tensor, so it cannot itself go stale.  It catches
# the Inkling class (geometry disagreeing with the file).  It does NOT catch a
# same-geometry, different-layout conversion such as Calme-4x7B-MoE's per-expert vs
# _exps naming — that class is only decidable by loading, and the loader_vintage message
# carries the diagnosis.
# ---------------------------------------------------------------------------
function __gguf_layout_verdict() {
    local blocks="${1:-}" split="${2:-}" max_blk="${3:-}"
    [[ "$blocks"  =~ ^[0-9]+$ ]] || blocks=0
    [[ "$split"   =~ ^[0-9]+$ ]] || split=0
    [[ "$max_blk" =~ ^-?[0-9]+$ ]] || max_blk=-1
    if (( split > 1 )); then
        # A SPLIT IS BROKEN ONLY WHEN A PART IS MISSING (v57).  llama.cpp loads part 1 by
        # naming convention when every `-0000N-of-0000M` sibling sits beside it, so the path
        # decides: measured 2026-12-08, Qwen3-Coder-Next Q4_K_M's four parts were all present
        # and the row was still refused as "a shard cannot load alone".
        if [[ -n "${4:-}" ]] && __gguf_split_set_complete "${4}" "$split"; then
            printf 'ok\n'
        else
            printf 'split\n'
        fi
        return 0
    fi
    if (( blocks <= 0 || max_blk < 0 )); then
        printf 'unknown\n'
        return 0
    fi
    if (( max_blk < blocks - 1 )); then
        printf 'short\n'
    else
        printf 'ok\n'
    fi
}

# __gguf_split_set_complete <path> <count> — do all the shards of a split sit beside <path>?
# llama.cpp's naming is <prefix>-NNNNN-of-MMMMM.gguf, and it loads the set from part 1, so a
# part-1 whose declared count matches and whose siblings are all present is loadable.
function __gguf_split_set_complete() {
    local path="${1:-}" count="${2:-}" dir base prefix declared i cand
    [[ -n "$path" && "$count" =~ ^[0-9]+$ ]] || return 1
    [[ -f "$path" ]] || return 1
    dir="$(dirname -- "$path")"
    base="$(basename -- "$path")"
    [[ "$base" =~ ^(.+)-[0-9]{5}-of-([0-9]{5})\.gguf$ ]] || return 1
    prefix="${BASH_REMATCH[1]}"
    declared="${BASH_REMATCH[2]}"
    (( 10#$declared == count )) || return 1
    for (( i = 1; i <= count; i++ )); do
        printf -v cand '%s/%s-%05d-of-%05d.gguf' "$dir" "$prefix" "$i" "$count"
        [[ -f "$cand" ]] || return 1
    done
    return 0
}

# ---------------------------------------------------------------------------
# __gguf_layout_census <file> — the compatibility census, one line:
#   block_count|split_count|max_blk|n_tensors
# max_blk is the highest physical `blk.<N>` index found in the tensor table:
#   -1  the census could not read the header at all (no measurement)
#   -2  the metadata or the table could not be walked to the end (incomplete)
# Neither is ever reported as a number, because a low maximum reads as a pass.
#
# A PURPOSE-BUILT reader rather than a mode on __gguf_metadata, because that function
# is the estimator's hot path (every row pays for it, and its 256 KB window costs ~47 ms
# while a 128 MB one cost ~25 s) and a threaded mode through its awk walk proved
# fragile: three separate splices broke the program.  Here the whole program is one
# function's own body, so a parse error is immediate and local.
#
# Why a tensor-table walk at all: the loader reports an absent LAYER, never an incomplete
# file.  Measured 2026-11-24, Inkling-2-Mini declared inkling2.block_count=48 over
# physical blocks 0..23 and llama.cpp said only
# "check_tensor_dims: tensor 'blk.24.attn_q.weight' not found" — which reads as a stale
# build and sends the operator to rebuild llama.cpp against a file that cannot load.
# It deliberately does NOT try to catch a same-geometry layout change (Calme-4x7B-MoE's
# per-expert tensors vs llama.cpp's `_exps` naming): that is only decidable by loading.
# ---------------------------------------------------------------------------
function __gguf_layout_census() {
    local fpath="${1:-}"
    if [[ -z "$fpath" || ! -r "$fpath" ]]; then
        printf '0|0|-1|0\n'
        return 0
    fi
    # A file shorter than 128 MB makes dd exit 1 after copying all it can, which is the
    # normal case for every model under 128 MB; the bytes are what matter, and an
    # unreadable file yields an empty stream that the END block reports as `0|0|-1|0`.
    # swallow-ok: dd exits 1 on a short read; the header bytes are what matter and an empty stream becomes an explicit "no measurement".
    dd if="$fpath" bs=1048576 count=128 2>/dev/null | od -A n -vt u1 -v | LC_ALL=C awk '
        # Little-endian u32 at byte offset p.  Deliberately NOT `function u32(p) {...}`:
        # §18.3 9.5 reads a line of that shape as a SHELL definition with no comment above
        # it, because awk and shell spell a function the same way at line start.  The
        # leading comment line above this one is what satisfies 9.5, and the `function`
        # keyword is required for awk to accept a definition here at all.
        function rd_u32(p) { return b[p] + b[p+1]*256 + b[p+2]*65536 + b[p+3]*16777216 }
        { for (i = 1; i <= NF; i++) b[n++] = $i + 0 }
        END {
            if (n < 24 || b[0] != 71 || b[1] != 71 || b[2] != 85 || b[3] != 70) {
                print "0|0|-1|0"; exit
            }
            nten = rd_u32(8)
            nkv  = rd_u32(16)
            blocks = 0; n_split = 0
            off = 24
            # ---- metadata, EVERY pair consumed ----
            for (k = 0; k < nkv; k++) {
                if (off + 8 > n) { print blocks "|" n_split "|-2|" nten; exit }
                kl = rd_u32(off); off += 8
                if (kl < 0 || kl > 4096 || off + kl + 4 > n) { print blocks "|" n_split "|-2|" nten; exit }
                key = ""
                for (i = 0; i < kl; i++) key = key sprintf("%c", b[off+i])
                off += kl
                vt = rd_u32(off); off += 4
                if (vt == 8) {
                    if (off + 8 > n) { print blocks "|" n_split "|-2|" nten; exit }
                    sl = rd_u32(off); off += 8 + sl
                } else if (vt == 4 || vt == 5 || vt == 6) {
                    val = rd_u32(off); off += 4
                    if (key == "general.architecture") arch = "seen"
                    if (key == "split.count") n_split = val
                    if (key ~ /^[A-Za-z0-9_.-]+\.block_count$/) blocks = val
                } else if (vt == 0 || vt == 1 || vt == 7) {
                    val = b[off]
                    off += 1
                    if (key == "split.count") n_split = val
                } else if (vt == 2 || vt == 3) {
                    # u16/i16 VALUES are read, not skipped (v53).  Measured 2026-12-08 on
                    # Qwen3-Coder-Next Q4_K_M: its split.no/split.count are u16, the reader
                    # advanced two bytes without taking the value, split.count read 0, and a
                    # complete 4-part model was refused as "MISSING ITS TAIL" — a certification
                    # run spent 74 s to produce a false loader_vintage.
                    val = b[off] + b[off+1]*256
                    off += 2
                    if (key == "split.count") n_split = val
                    if (key ~ /^[A-Za-z0-9_.-]+\.block_count$/) blocks = val
                } else if (vt == 10 || vt == 11 || vt == 12) {
                    val = rd_u32(off); off += 8
                    if (key == "split.count") n_split = val
                    if (key ~ /^[A-Za-z0-9_.-]+\.block_count$/) blocks = val
                } else if (vt == 9) {
                    if (off + 12 > n) { print blocks "|" n_split "|-2|" nten; exit }
                    at = rd_u32(off); off += 4
                    al = rd_u32(off); off += 8
                    if      (at == 0 || at == 1 || at == 7)    off += al
                    else if (at == 2 || at == 3)               off += al * 2
                    else if (at == 4 || at == 5 || at == 6)    off += al * 4
                    else if (at == 10 || at == 11 || at == 12) off += al * 8
                    else if (at == 8) {
                        for (a = 0; a < al; a++) {
                            if (off + 8 > n) { print blocks "|" n_split "|-2|" nten; exit }
                            es = rd_u32(off); off += 8 + es
                        }
                    }
                    else { print blocks "|" n_split "|-2|" nten; exit }
                } else {
                    print blocks "|" n_split "|-2|" nten; exit
                }
            }
            # ---- tensor table ----
            maxb = -1
            for (t = 0; t < nten; t++) {
                if (off + 8 > n) { print blocks "|" n_split "|-2|" nten; exit }
                tl = rd_u32(off); off += 8
                if (tl < 0 || tl > 512 || off + tl > n) { print blocks "|" n_split "|-2|" nten; exit }
                tn = ""
                for (i = 0; i < tl; i++) tn = tn sprintf("%c", b[off+i])
                off += tl
                if (off + 4 > n) { print blocks "|" n_split "|-2|" nten; exit }
                nd = rd_u32(off); off += 4
                if (nd > 16 || off + nd * 8 + 12 > n) { print blocks "|" n_split "|-2|" nten; exit }
                off += nd * 8 + 4 + 8
                if (match(tn, /^blk\.[0-9]+\./)) {
                    bn = substr(tn, 5) + 0
                    if (bn > maxb) maxb = bn
                }
            }
            print blocks "|" n_split "|" maxb "|" nten
        }'
}

# ---------------------------------------------------------------------------
# __llm_autotune_estimate_ctx_start — Estimate a useful initial ctx probe.
# Uses saved ctx/TPS plus rough model-size and free-VRAM heuristics so autotune
# starts near the likely throughput-stable range instead of a flat default.
# @args <saved_ctx> <saved_tps> <min_tps> <max_ctx> <model_bytes> <free_vram_mb> <n_layers>
# @stdout Estimated ctx rounded to 512.
# ---------------------------------------------------------------------------
function __llm_autotune_estimate_ctx_start() {
    local _def_max_ctx=8192
    [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]] && _def_max_ctx="${LLAMA_MAX_CTX_SIZE:-262144}"
    local saved_ctx="${1:-}"
    local saved_tps="${2:-}"
    local min_tps="${3:-0}"
    local max_ctx="${4:-$_def_max_ctx}"
    local model_bytes="${5:-0}"
    local free_vram_mb="${6:-0}"
    local n_layers="${7:-0}"

    local estimate=4096
    local model_baseline_ctx=4096
    local start_floor_ctx="${LLM_AUTOTUNE_START_FLOOR_CTX:-}"
    local model_mb=0
    local dynamic_start_floor=0
    local start_floor_source="auto"
    local min_ctx_floor="${LLM_AUTOTUNE_MIN_CTX_FLOOR:-2048}"
    [[ "$min_ctx_floor" =~ ^[0-9]+$ ]] || min_ctx_floor=2048
    [[ "$max_ctx" =~ ^[0-9]+$ ]] || max_ctx="$_def_max_ctx"
    [[ "$model_bytes" =~ ^[0-9]+$ ]] || model_bytes=0
    [[ "$free_vram_mb" =~ ^[0-9]+$ ]] || free_vram_mb=0
    [[ "$start_floor_ctx" =~ ^[0-9]+$ ]] || start_floor_ctx=""
    (( model_bytes > 0 )) && model_mb=$(( model_bytes / 1048576 ))

    if [[ "${TAC_HOST_PROFILE_SHARED_MEMORY:-0}" == "1" ]] && (( model_bytes >= 3500000000 ))
    then
        estimate=8192
        model_baseline_ctx=8192
    elif (( model_bytes >= 7000000000 ))
    then
        estimate=2048
        model_baseline_ctx=2048
    elif (( model_bytes >= 3500000000 ))
    then
        estimate=4096
        model_baseline_ctx=4096
    elif (( model_bytes >= 1800000000 ))
    then
        estimate=8192
        model_baseline_ctx=8192
    elif (( model_bytes > 0 ))
    then
        estimate=12288
        model_baseline_ctx=12288
    fi

    # Saved ctx should not drag the starting point downward when stale.
    # Use it only to raise the baseline unless we also have saved TPS, where
    # ratio-based scaling below can make a more informed adjustment.
    if [[ "$saved_ctx" =~ ^[0-9]+$ ]] && (( saved_ctx > estimate ))
    then
        estimate="$saved_ctx"
    fi

    if [[ "$saved_ctx" =~ ^[0-9]+$ ]] && [[ "$saved_tps" =~ ^[0-9]+(\.[0-9]+)?$ ]] && [[ "$min_tps" =~ ^[0-9]+(\.[0-9]+)?$ ]] && awk -v m="$min_tps" 'BEGIN{exit !(m>0)}'
    then
        local scaled_estimate
        scaled_estimate=$(awk -v ctx="$saved_ctx" -v t="$saved_tps" -v m="$min_tps" 'BEGIN {
            ratio=t/m;
            if (ratio < 0.50) ratio=0.50;
            if (ratio > 1.60) ratio=1.60;
            printf "%d", ctx*ratio;
        }')
        [[ "$scaled_estimate" =~ ^[0-9]+$ ]] && estimate="$scaled_estimate"
    fi

    # Dynamic start floor: estimate from model class and live free VRAM.
    # Optional override is supported via LLM_AUTOTUNE_START_FLOOR_CTX.
    dynamic_start_floor="$model_baseline_ctx"
    if [[ -n "$start_floor_ctx" ]] && (( start_floor_ctx > 0 ))
    then
        dynamic_start_floor="$start_floor_ctx"
        start_floor_source="override"
    elif (( model_bytes >= 1800000000 && model_mb > 0 && free_vram_mb > 0 ))
    then
        # User policy: usable KV budget starts from clear VRAM minus model
        # size minus a 20% safety reserve.
        local reserve_mb=0
        local kv_budget_mb=0
        reserve_mb=$(awk -v free="$free_vram_mb" 'BEGIN{printf "%d", free*0.20}')
        [[ "$reserve_mb" =~ ^[0-9]+$ ]] || reserve_mb=0

        kv_budget_mb=$(( free_vram_mb - model_mb - reserve_mb ))
        local kv_mb_per_1k
        kv_mb_per_1k=$(__kv_mb_per_1k "${n_layers:-0}")

        if (( kv_budget_mb > 64 ))
        then
            dynamic_start_floor=$(awk -v base="$model_baseline_ctx" -v b="$kv_budget_mb" -v k="$kv_mb_per_1k" 'BEGIN {
                c = int((b / k) * 1000.0);
                if (c < base) c = base;
                print c;
            }')
        fi
        [[ "$dynamic_start_floor" =~ ^[0-9]+$ ]] || dynamic_start_floor="$model_baseline_ctx"
    elif (( model_bytes >= 1800000000 && max_ctx > 0 ))
    then
        # Fallback when live VRAM telemetry is unavailable: start from a
        # fraction of the estimated ceiling instead of falling back to the
        # small baseline.
        dynamic_start_floor=$(awk -v base="$model_baseline_ctx" -v max="$max_ctx" 'BEGIN {
            est = int(max * 0.5);
            if (est < base) est = base;
            print est;
        }')
        [[ "$dynamic_start_floor" =~ ^[0-9]+$ ]] || dynamic_start_floor="$model_baseline_ctx"
    fi
    (( dynamic_start_floor > max_ctx )) && dynamic_start_floor="$max_ctx"
    dynamic_start_floor=$(( (dynamic_start_floor / 512) * 512 ))
    (( dynamic_start_floor < model_baseline_ctx )) && dynamic_start_floor="$model_baseline_ctx"
    if (( estimate < dynamic_start_floor ))
    then
        estimate="$dynamic_start_floor"
    fi

    # Keep probe starts practical for the model class. Phase 1 now grows until
    # first failure and backs off, so starting too low only wastes time.
    (( estimate < model_baseline_ctx )) && estimate="$model_baseline_ctx"

    (( estimate > max_ctx )) && estimate="$max_ctx"
    (( estimate < min_ctx_floor )) && estimate="$min_ctx_floor"

    estimate=$(( (estimate / 512) * 512 ))
    (( estimate < 512 )) && estimate=512

    # Debug surface: explain how the probe anchor was derived.
    __LLM_AUTOTUNE_START_CTX_INFO="model_mb=${model_mb} free_vram_mb=${free_vram_mb} baseline=${model_baseline_ctx} dynamic_floor=${dynamic_start_floor} source=${start_floor_source} max_ctx=${max_ctx} min_floor=${min_ctx_floor} kv_budget_mb=${__LLM_AUTOTUNE_KV_BUDGET_MB:-} kv_mb_per_1k=${__LLM_AUTOTUNE_KV_MB_PER_1K:-}"
    printf '%s\n' "$estimate"
}

# (Removed 2026-09-20: the learned-overhead-fraction trio — __llm_autotune_overhead_file,
# __llm_autotune_get_overhead_frac, __llm_autotune_record_overhead_frac — all unreferenced.
# Nothing ever read the overhead store; record's only caller went with b48e8dbe.)

# ---------------------------------------------------------------------------
# __llm_autotune_profiles_remap_by_registry — Carry tuning columns by filename.
# @returns 0 when remap succeeds or is not needed, 1 on write failure.
# ---------------------------------------------------------------------------
function __llm_autotune_profiles_remap_by_registry() {
    [[ -s "${1:-}" && -f "${2:-}" ]] || return 0
    if ! declare -F __llm_registry_with_lock >/dev/null 2>&1; then
        warn "autotune: REFUSING registry write — registry lock helper (11a) is not loaded"
        # 3 = registry lock helper not loaded; refusing unlocked write
        return 3
    fi
    # The lock is on the DESTINATION registry: nested inside scan/renumber
    # that is the registry already held (depth++); standalone it serialises
    # against every other writer of that file.
    __llm_registry_with_lock "$2" __llm_autotune_profiles_remap_locked "$@"
}

# __llm_autotune_profiles_remap_locked — the remap body; caller holds the lock.
function __llm_autotune_profiles_remap_locked() {
    local old_registry="${1:-}"
    local new_registry="${2:-}"
    [[ -s "$old_registry" && -f "$new_registry" ]] || return 0

    local _remap_tmp
    _remap_tmp=$(mktemp "${new_registry}.tmp.XXXXXX") || return 1
    local _thread_cap="${LLAMA_THREAD_CAP:-6}"
    [[ "$_thread_cap" =~ ^[0-9]+$ ]] || _thread_cap=6

    awk -F'|' -v thread_cap="$_thread_cap" -v header="$LLM_REGISTRY_HEADER" '
        BEGIN {
            OFS="|"
            # Always emit the canonical header so a headerless input registry
            # does not self-perpetuate (same guard as in __llm_registry_sync_state).
            # Header AND column count come from the ONE definition in 01-constants;
            # the old `NF == 20 || NF == 26 || NF == 32` arms and the literal
            # 1..32 field list are gone — they silently matched NEITHER a 37- nor a
            # 39-column registry, so the remap no-opped and every tuning column was
            # lost (card e0579318).
            print header
            ncols = split(header, _hdr, "|")
        }
        FNR == NR {
            # Old snapshot: remember every carryable column, keyed by model FILE
            # name.  Whatever width the snapshot has is carried; columns beyond it
            # simply do not exist in the new row and are left blank.
            #
            # Normalise a PRE-gguf_ctx row to the new width FIRST by inserting the
            # blank window at 8 — the same rule the writers apply.  Judging by the
            # snapshot header instead would be wrong for the exact case this guards:
            # a current header sitting over rows written before the column existed.
            # NF <= 49 is exactly pre-gguf_ctx (the schema was 49 fields wide before
            # the column); a wider short row is post-gguf_ctx missing only TRAILING
            # columns, which the positional capture below already reads correctly.
            if ($1 != "#" && NF >= 8) {
                key = $3
                if (NF <= 49) { for (i = ncols; i > 8; i--) $i = $(i-1); $8 = "" }
                for (i = 8; i <= NF && i <= ncols; i++) old[key, i] = $i
                oldnf[key] = NF
            }
            next
        }
        $1 == "#" { next }
        {
            key = $3
            # A row wider than the schema is preserved verbatim: a stray pipe must
            # not make model data vanish (same rule as sync_state).
            if (NF > ncols) { print; next }
            # Pad the NEW row up to the schema width first, so the carried values land
            # in the right columns.  Pad at the END, never at 8: a fresh scan row
            # already carries gguf_ctx at 8 and is short only in its TRAILING
            # measurement columns, so an insert here would push ctx into gguf_ctx.
            if (NF < ncols) { for (i = NF + 1; i <= ncols; i++) $i = "" }
            if (key in oldnf) {
                # Carry every tuning/measurement column, EXCEPT gguf_ctx (8, the fresh
                # header read), is_default (20) and in_vram (21), which
                # __llm_registry_sync_state recomputes.  Also except ctx (9) for
                # an untuned row stuck at the 4096 floor whose fresh gguf_ctx
                # declares more: that 4096 was a parser cap, and carrying it
                # undid the scan recalculation (Glimmer, 2026-12-20).  A tuned
                # row (autotuned 19 == yes) keeps its measured ctx.
                for (i = 8; i <= ncols; i++) {
                    if (i == 8 || i == 20 || i == 21) continue
                    if (i == 9 && old[key, 19] != "yes" && old[key, 9] == "4096" && $8 + 0 > 4096) continue
                    if (i <= oldnf[key]) $i = old[key, i]
                }
            }
            if ($17 == "") $17 = "on"
            # SPEC-DEC-002: clamp the carried thread count to the host
            # LLAMA_THREAD_CAP (0 = uncapped, 6 on i9-12900HK P-cores).
            if (thread_cap > 0 && $10 != "" && $10 + 0 > thread_cap) $10 = thread_cap
            _row = $1
            for (i = 2; i <= ncols; i++) _row = _row OFS $i
            print _row
        }
    ' "$old_registry" "$new_registry" > "$_remap_tmp" || { rm -f "$_remap_tmp"; return 1; }

    if [[ -s "$_remap_tmp" ]] && [[ "$(wc -l < "$_remap_tmp")" -ge 2 ]]
    then
        mv "$_remap_tmp" "$new_registry" || { rm -f "$_remap_tmp"; return 1; }
    else
        rm -f "$_remap_tmp"
        return 1
    fi
    return 0
}

# end of file
