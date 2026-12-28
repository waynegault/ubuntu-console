#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 54
#   v54 (2026-12-28): convert 2 single-bracket [ ... ] tests to [[ ... ]] (§18.3 6.7).
#   v53 (2026-12-28): document cuda_cycles() and __rab_footer() (§18.3 9.5).
#   v52 (2026-12-27): remove orphan swallow-ok prefix above guarded path resolution.
#   v51 (2026-12-21): restore executable bit stripped by snapshot push.
#   v50 (2026-12-20): chunk-plan deferred rows (AUTOTUNE_DEFERRED_ROWS from
#     bin/autotune-rows.sh) join the footer's remaining/resume-plan list,
#     and a clean chunk with rows deferred exits 4 (budget-for-planning
#     spent) so the wrapper arms the restart for the next boot instead of
#     reporting a finished sweep with rows silently unrun.
#   v47 (2026-12-19): heavy-job entry is class-aware — pass through only
#     inside a measure session (legacy HEAVY_JOB_HELD=1 reads as measure);
#     inside batch/serve it re-execs through `heavy-job --class measure`,
#     which takes the missing lock or refuses measure-inside-serve (exit 4).
#   v46 (2026-12-16): a row that cannot finish is refused BEFORE it spends the remainder.
#     Measured 14:03, `model autotune 4`: the batch started at ledger 56 of 60 — four cycles
#     against a row that costs 13-18 — and spent them on preflight, two Phase-1 probes (45.48
#     and 45.87 tps at 30,720) and two beam combos (45.72, 44.41) before the budget halted it
#     with nothing certified.  The halt gate answered "is the budget spent" and was correct;
#     the missing question was "can this row finish", and its absence turns the last few
#     cycles into no data at all.
#     AUTOTUNE_ROW_CYCLES_MIN (default 13 — the smallest complete row measured, from 13, 13,
#     16 and 17 across this session's four attempts) is compared against the remaining budget
#     before each row.  Short budget halts with the same exit 4 and the same restart arming
#     the spent-budget halt would produce, minus the waste; 0 disables it.
#   v45 (2026-12-15): a tps-collapse halt reads the CAUSE the row recorded, not the exit code.
#     A collapse used to mean "restart WSL" whatever produced it.  Measured 2026-12-14 22:30:
#     the row's >=2x ratios came from the card moving between its idle clock (P8, 663-780 MHz,
#     3.3 W) and its boost (P0, 2587 MHz, 48 W), with no dxgkrnl line and 42 C; the halt still
#     told the operator to restart WSL, which cannot help.  The row now ends its detail with
#     `cause: clock|degraded|unattributable`; `clock` halts WITHOUT the restart advice (re-run
#     on a boosting card), `degraded` and anything unread keep it.  Exit stays 3 for every
#     cause — v44's note still holds: a collapse is not a reboot, it is a re-measure.
#   v44 (2026-12-12): a VRAM-drift halt exits EXIT_BUDGET (4), so the restart arms.  The branch
#     already said "restart WSL" (HALT_NEEDS_WSL_RESTART=1) and returned EXIT_ADAPTER (3), which
#     `bin/autotune-rows.sh` never arms on — so post-boot dxgkrnl drift, whose only remedy is the
#     next boot, could never reach the restart machinery built for it.  Measured 19:47: 1104 MiB
#     unattributable drift of 4096 MiB, 2684 MiB model, 108 MiB KV budget, nothing armed.
#     Wayne's ruling: "the drift arm should be able to restart by itself. i can always click
#     cancel on the dialogue box if needed."  A tps collapse keeps exit 3 (same flag, different
#     fact: three collapses that day, zero dxg lines, row 4 certified 49.16 tps minutes later).
#   v43 (2026-12-08): freeze the harness before the batch — see bin/_tac-freeze.sh.  Bash
#     reads this script and the per-row autotune-model.sh lazily for hours, so a peer
#     lane's in-place edit mid-run shifts the byte offsets (measured 2026-12-08, filed
#     against the model as "unclassified"); the snapshot makes the run immune.
#   v42 (2026-12-04): fix __rab_footer meas_state tally (_rab_row_meas_state reads col 45
#     from __llm_registry_entry_by_num / __llm_registry_entry_by_file and falls back to
#     per-row result meas_state rather than passing a row number to awk -F'|' $45).
#   v41 (2026-12-04): the owed-row selector reads autotuned at 19 and meas_state at 45
#     (gguf_ctx 8 was inserted left of ctx).
#   v40 (2026-12-03): the batch reports what a row COST, and the tally distinguishes a
#     certified row from an indicative one.  "ledger before/after" only printed across the
#     whole run, so a 1-row run showed 34 -> 53 with no per-row figure; each row now prints
#     "cycles: X -> Y (this row spent N; M of BUDGET remain)".  The finished line read
#     "1/1 tuned, 0 failed" whether the row certified or was stamped INDICATIVE, so two runs
#     could not be compared; it now reads meas_state (col 44) per row and names `N certified,
#     M indicative, U unverified` — an unreadable row is UNVERIFIED, never folded into
#     certified.
#   v39 (2026-12-03): deleted the stray second module-version header, numbered 37 — the case
#   v39 (2026-12-03): deleted the stray second module-version header, numbered 37 — the case
#       refused the file for carrying two, and the version gate SUMS them, so it double-counted
#       this module.  The v37 changelog entry below it is unchanged.
#   v38 (2026-12-03): the banner names the SCOPE it was asked for, and the resume hint names
#       this checkout.  `model autotune 10 11` printed `model autotune all` / `models: 2
#       untuned` while the wrapper above it printed `=== autotune 2 row(s): 10 11` (measured
#       10:50:06) — a false scope in the log a reader quotes afterwards.  An explicit list now
#       prints the list and "rows: N requested"; only the no-argument default says "all".  The
#       resume line also printed `~/github-wsl/ubuntu-console/bin/autotune-rows.sh`, which
#       contradicts v30's own rule that this batch runs the tree it was invoked from.
#   v37 (2026-12-01): a halt that arms a restart now WRITES the resume plan, not only prints it.
#       The footer computed REMAINING and the arm path rebooted, so autotune-resume.service woke
#       with no plan and answered "nothing to resume" — the halted row left the campaign silently
#       (measured 2026-11-30: Flint NVFP4, cycle budget spent one test in, nothing written).
#       The plan carries the same REMAINING the footer prints, FAILED rows first.
#   v36 (2026-11-24): read classification= from LLM_AUTOTUNE_RESULT_FILE on any non-zero exit so
#       deterministic per-model incompatibilities (loader_vintage, unsupported_arch, host RAM/staging)
#       do not increment CONSECUTIVE_FAILURES or falsely halt a batch for "adapter degradation".
#   v35 (2026-11-23): filter LLM_DRAFT_ARCHS and keep indicative slow rows eligible in default
#       scope; inspect per-row exit3_reason/detail to distinguish budget, stall, collapse, and drift.
#   v34 (2026-11-19): the per-row header shows a bare row NUMBER as itself and '?' for an
#       empty lookup; "(row , cyc 33/60)" was printed for `autotune-rows.sh 8 9`.
#   v33 (2026-11-18): classify all remaining swallow sites so run-autotune-batch.sh has zero
#       unclassified swallows in tools/contracts-swallows-baseline.tsv.
#   v32 (2026-11-18): the lane comes from this box's profile (_tac_cuda_lane_unit) and
#       keep_lane_down REFUSES an empty lane instead of falling back to the Dell's unit name
#       in code shared with the ASUS box.
#   v31 (2026-11-17): keep_lane_down refuses to stop the lane under TAC_TEST_TMPDIR.  The
#       wrapper's clean-room already refused every production stop in a test, but this
#       function stops the lane on its own and had no such predicate — so a unit test
#       drove the batch, the guard fired in the wrapper, and the lane went down here
#       anyway (measured 2026-11-17: llama-cuda-qwen3coder-30b-chat down 10:00:58 ->
#       10:42:32, 41 minutes, from a green suite).  Same predicate as
#       _tac_cleanroom_stops_allowed so the two cannot drift apart.
#   v30 (2026-11-11): wsl_gpu_health_suspect routes through _tac_dxg_health_check to detect
#       critical kernel dxgkrnl failures (-12, -75, wait timeouts) without missing scripts.
#   v29 (2026-11-06): the nvidia-smi timeout wrappers are split (18.3 8.1.8).
#     Behaviour unchanged.
#   v26 (2026-11-05): the no-argument default applies the two rules the wrapper and the
#   resume loop already apply — "slow" is terminal, and the autotune TOMBSTONE retires a
#   row by name.  Measured 2026-11-05: this default re-selected the archived 70B (weights
#   moved to archived/) and the 88 GiB artefact that OOM-killed at staging.  An explicit
#   row list is untouched; TAC_RESUME_INCLUDE_RETIRED=1 is the documented override.
#   v25 (2026-11-01): the default scope (no explicit rows) skips embedding models (arch
#   field 6 contains "embedding") — they have no generation to measure.
#   v23 (2026-10-20): a degraded paravirtualization (TAC_LOAD_DEGRADED=1) refuses at startup
#   with exit 5 — the row script already checked it, but this batch discarded env.sh's report
#   and ran against a card it could not attribute.  And the row engine now runs from
#   $_SELF_DIR, not $HOME/github-wsl/ubuntu-console, so a worktree measures with its own tree.
#   v22 (2026-10-16): the two card-tenancy halts (a supervised TRAINING run, or a foreign
#   owner) now exit 5 instead of falling through with HALT_EXIT unset.  Measured
#   2026-10-16: a 10-row batch halted on the training-tenant gate 9 s in and exited 0, so
#   bin/autotune-resume.sh — which resumes only on 4 — read a chunk that measured NOTHING
#   as a completed run.  5 is deliberately not 4: the tenant's presence is not something a
#   restart of this box fixes, so the re-arm must not treat it as "carry on".
#   v21 (2026-10-15): the adapter stops got DISTINCT exit codes, so the boot re-arm can
#   tell "carry on" from "stop and look".  A spent cycle budget is now 4 (the designed
#   end of one boot's measuring, and the only halt a restart resumes) and a stall with
#   the budget UNSPENT stays 3.  The row-exit-3 branch asks the LEDGER which it was,
#   because autotune-model.sh exits 3 for both.  The printed resume line also names
#   bin/autotune-rows.sh (the wrapper that suspends the CUDA lane) instead of this
#   runner, which refuses on VRAM when nothing suspended the lane.
#   v20 (2026-10-14): re-assert the CUDA lane's DOWN state before the first row and before
#   every row, while OUR suspend hold is live.  A cross-lane hand-off (investigator's
#   GpuExclusivityClaim release) RESTORES llama-cuda-llama32-3b-chat.service as well as
#   releasing the bench flock, and that restore can land AFTER the wrapper's own stop — so
#   the lane came back mid-chunk and the next row refused its VRAM baseline (measured
#   2026-10-14: 590 MiB free of 4096, 3506 held, and the row spent 0 cycles).  Guarded by
#   _tac_suspend_held, so a stand-alone run — which takes no hold — never stops the lane.
#   v19 (2026-10-02): halts when a supervised TRAINING run holds the card (card
#   UBC-GRPO-002). The run claims the bench lock for the whole of its run, so a row
#   launched alongside it would fail its VRAM baseline after a wasted spawn — the
#   same shape as the existing foreign-owner gate, and named the same way.
#   v18 (2026-10-01): routes through bin/heavy-job so at most one saturating job runs on
#   the box at a time — see the serialisation prologue after `set -uo pipefail`.
#===============================================================================
# run-autotune-batch.sh — Run autotune sequentially on all untuned models
#
# Usage: run-autotune-batch.sh [model nums...]
#   Default: all models where field 18 (autotuned) != "yes"
#
# Interleaves a VRAM-aware drain between each model to prevent OOM cascade.
# Estimates total run time and reports progress.
#
# WSL2 dxgkrnl guard (2026-09-05): repeated CUDA context create/destroy cycles
# leak GPU VA reservations and degrade the adapter until the WSL VM hangs (which
# drops VS Code's remote connection and kills the batch mid-model). This batch
# now halts GRACEFULLY — instead of crashing WSL — when any of:
#   (a) the CUDA context-cycle budget is exceeded (CUDA_CYCLE_BUDGET),
#   (b) a chunk size is reached (MAX_MODELS_PER_CHUNK), or
#   (c) rows fail CONSECUTIVELY (MAX_CONSECUTIVE_FAILURES), which is the batch's
#       own corroboration that something is wrong with the run.
# The WSL2 GPU health detector WARNS rather than halting (changed 2026-09-15,
# Wayne): its dxg EOVERFLOW count tracks HOST state, not this batch's activity —
# last boot it read 22 while the ledger read 18, and at 20 cycles this boot it
# still read 4.  Gating on it cost one WSL restart per row while measuring nothing.
# On halt it prints the remaining models and the exact resume command. The only
# real fix for an exhausted adapter is `wsl --shutdown` from Windows; the cycle
# counter is namespaced by boot ID, so a restart starts a fresh counter.
#
# Exit codes are a contract shared with autotune-model.sh (docs/llm.md):
#   0  every requested row certified
#   1  at least one row failed
#   3  stopped for the ADAPTER with the cycle BUDGET UNSPENT — a row stalled or was
#      refused, so the adapter (or that row) is the suspect.  A person looks.
#   4  the cycle BUDGET is spent — the designed end of ONE boot's measuring, and
#      the only halt a restart resumes.  Split from 3 on 2026-10-15, because one
#      code for both meant the boot re-arm could not tell "carry on" from "stop and
#      look", and it read the designed halt as a failure.
#   (a chunk-cap or foreign-owner halt exits 0 or 1 by whether rows failed)
#
# Timing estimate per model (RTX 3050 4GB, autotune v4). The figures date from
# 2026-06, when the model drive was still a Windows mount — it became native ext4
# on 2026-08-16 — so they are likely pessimistic today:
#   quick: ctx discovery + beam search + filled-cache certification
#   <2GB models:  ~20-30 min (8 ctx × 2-3 combos + beam + cert)
#   >=2GB models: ~30-50 min (1 combo + beam + ngl/KV sweep + filled cert)
#   39 models total:  roughly 10-20 hours
#===============================================================================

set -uo pipefail

# __rab_collapse_policy <exit3 detail> — set HALT_NEEDS_WSL_RESTART from the CAUSE the row
# recorded, for a tps-collapse halt (v45, defect (d) of 2026-12-15).
#
# A collapse used to mean "restart WSL" for every cause.  Measured 2026-12-14 22:30: the row's
# >=2x ratios came from the card moving between its idle clock (P8, 663-780 MHz, 3.3 W) and its
# boost (P0, 2587 MHz, 48 W) — no dxgkrnl line, die at 42 C — and the halt still told the
# operator to restart WSL, which cannot lift an idle clock.  autotune-model.sh now ends the
# detail with `cause: clock|degraded|unattributable`; only a degraded card justifies the
# restart, and an unread cause keeps the conservative reading.  Exit stays 3 for every cause:
# a collapse is a re-measure, not a reboot (v44).
__rab_collapse_policy() {
    local _detail="${1:-}"
    case "$_detail" in
        *"cause: clock"*) printf '0\n' ;;
        *)                printf '1\n' ;;
    esac
}

# ── Box-wide heavy-job serialisation (bin/heavy-job) ─────────────────────────
# At most ONE heavy job runs on this box at a time: two of them oversubscribe all
# 16 cores and starve every interactive turn (bin/heavy-job records the
# measurement).  Class-aware re-entrancy: only a measure session passes through; a
# batch/serve ancestor re-execs through heavy-job --class measure (below).  The path is resolved
# from this script's own location so the guard does not depend on ~/.local/bin
# being on PATH (a CI runner's PATH is not the box's).
if [[ "${HEAVY_JOB_HELD:-}" != "measure" && "${HEAVY_JOB_HELD:-}" != "1" ]]; then
    exec "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/heavy-job" --class measure \
        "${BASH:-bash}" "${BASH_SOURCE[0]}" "$@"
fi

# Freeze the harness before the batch: bash reads this script (and the per-row
# autotune-model.sh it spawns) lazily for hours, so a peer lane's in-place edit mid-run
# shifts the byte offsets — measured 2026-12-08, filed against the model as
# "unclassified".  Re-execs into a ~7 MB snapshot; nested scripts see
# TAC_HARNESS_SNAPSHOT and return.  "$@" is still the caller's original list here.
# shellcheck source=../bin/_tac-freeze.sh
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/../bin/_tac-freeze.sh"
__tac_freeze_reexec "$@"

_SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_BATCH_ROOT="$(cd "$_SELF_DIR/.." && pwd)"
cd "$_SELF_DIR/.." || exit 1
# swallow-ok: env.sh failure is handled by the explicit exit 1 and TAC_LOAD_DEGRADED check below
source env.sh 2>/dev/null || { echo "Failed to source env.sh"; exit 1; }
# A degraded paravirtualization is a halt-for-a-person, not a row failure (v85).  The row
# script already checks this; the batch used to discard env.sh's report and run anyway.
if [[ "${TAC_LOAD_DEGRADED:-0}" == "1" ]]; then
    echo "ERROR: env.sh reports a degraded load — refusing to run the batch"
    exit 5  # degraded load: a person must look, not a retry
fi
# Shared helpers (_tac_suspend_held / _tac_suspend_pid) — the SAME tenancy predicate the
# wrapper acquires the hold with and the watchdog honours, never a second copy of the rule.
# shellcheck source=_tac-bin-lib.sh
source "$_SELF_DIR/../bin/_tac-bin-lib.sh"

# Parse model list.
# The list is MODEL FILE NAMES, not row numbers: a row number is only a view of the
# registry, reassigned by every `model scan`, so a number captured here can point at a
# different model by the time its turn comes (2026-09-16: one new model moved every row
# after it).  Numbers are still accepted from the caller — autotune-model.sh resolves
# them once and then works from the file name throughout.
_scope_explicit=0
if [[ $# -eq 0 ]]; then
    # "slow" is TERMINAL (a row measured below the floor at every ctx) and the
    # tombstone retires a row by name — the same two rules autotune-rows.sh applies.
    # Without them this default re-selected the archived 70B and the 88 GiB artefact.
    mapfile -t MODEL_ARRAY < <(awk -F'|' -v draft_archs="${LLM_DRAFT_ARCHS:-}" '
        $1 ~ /^[0-9]+$/ && $19 != "yes" && !($19 == "slow" && $45 != "indicative") \
            && tolower($6) !~ /embedding/ \
            && index(" " draft_archs " ", " " tolower($6) " ") == 0 {print $3}
    ' "$LLM_REGISTRY" | sort)
    if [[ "${TAC_RESUME_INCLUDE_RETIRED:-0}" != "1" ]]; then
        _kept=()
        for _r in ${MODEL_ARRAY[@]+"${MODEL_ARRAY[@]}"}; do
            _tac_is_retired "$_r" || _kept+=("$_r")
        done
        MODEL_ARRAY=(${_kept[@]+"${_kept[@]}"})
    fi
    MODELS="${MODEL_ARRAY[*]:-}"
else
    _scope_explicit=1
    MODELS="$*"
    read -r -a MODEL_ARRAY <<< "$MODELS"
fi
TOTAL=${#MODEL_ARRAY[@]}
# Rows the wrapper's chunk plan deferred to the next boot (newline-separated;
# file names may carry spaces).  They are not this batch's to run, but they
# ARE owed, so the footer counts them in remaining and the resume plan.
_RAB_DEFERRED_ROWS=()
if [[ -n "${AUTOTUNE_DEFERRED_ROWS:-}" ]]; then
    mapfile -t _RAB_DEFERRED_ROWS <<< "$AUTOTUNE_DEFERRED_ROWS"
fi
COUNT=0
HALT_REASON=""
# Only an exhausted adapter (cycle budget) or a degraded paravirtualization is
# fixed by restarting WSL — and a restart also clears the boot-scoped cycle
# ledger.  The footer therefore distinguishes the halt reasons instead of
# printing "wsl --shutdown" for a deliberate chunk-cap stop (2026-09-15).
HALT_NEEDS_WSL_RESTART=0
# A row that FAILED is still owed a run, and the batch must not exit 0 when it
# certified nothing: chunk 2 of the 2026-09-15 re-tune logged `batch exit=0` on a
# 2-of-2 failure, which read as progress.  Both are tracked here.
FAILED_ROWS=()
TUNED_COUNT=0
CONSECUTIVE_FAILURES=0
declare -A _ROW_STATES=()
# Fail-fast (Wayne, 2026-09-10): after this many consecutive row failures, stop and
# fix the cause instead of grinding on — consecutive failures mean something is
# broken, and every further row spends GPU time reproducing it.  Chunk 2 is the
# shape: two rows, both refused on a baseline no row could have passed.
MAX_CONSECUTIVE_FAILURES="${MAX_CONSECUTIVE_FAILURES:-2}"
# One warning per batch is enough for a host-state flag that no longer halts.
_GPU_HEALTH_WARNED=0
# The batch's exit code is a contract (docs/llm.md, and autotune-model.sh's own
# exit 3): 0 = clean, 1 = rows failed, 3 = stopped for the ADAPTER with the budget
# unspent, 4 = the cycle budget is spent, 5 = the card belongs to another TENANT.
# A budget halt outranks a failed row because it is the condition a WSL restart
# fixes and it explains any failures alongside it.  5 exists so a card-tenancy halt
# is not read as a FINISHED run: until 2026-10-16 the two tenancy gates fell through
# with HALT_EXIT unset, so a batch that measured NOTHING exited 0 and the boot re-arm
# (bin/autotune-resume.sh, which resumes only on 4) took the refusal for a completed
# chunk.  5 is deliberately not 4 — the tenant is not something this box's restart
# fixes, so the re-arm must not call it "carry on".
EXIT_ADAPTER=3   # the adapter stalled, refused, or launched-unhealthy
EXIT_BUDGET=4    # this boot's measuring is done: restart, then resume
EXIT_TENANT=5    # the card is another tenant's: not ours to take, and not a restart's to fix
HALT_EXIT=0

# --- WSL2 dxgkrnl cycle-budget knobs ---
# The leak is proportional to the number of CUDA context create/destroy cycles;
# a batch that runs too long in one WSL session hangs the VM. The ledger is
# namespaced by boot ID — a WSL restart is the only leak reset, and it changes
# the boot ID — and lives in /dev/shm, NOT /tmp: /tmp is cleaned aggressively on
# this box, and a mid-boot clean would silently reset the budget while the leak
# persists (2026-09-14). autotune-model.sh reads the same file and enforces the
# same budget, so a batch and a directly-driven row share one ledger. Override
# via env to tune for a different GPU / WSL build.
# swallow-ok: an unreadable boot_id falls back to the 'unknown' suffix on the next line
_AUTOTUNE_BOOT_ID="$(tr -d '-' < /proc/sys/kernel/random/boot_id 2>/dev/null | cut -c1-12)"
CUDA_CYCLE_FILE="${CUDA_CYCLE_FILE:-/dev/shm/autotune-cuda-cycles-${_AUTOTUNE_BOOT_ID:-unknown}}"
CUDA_CYCLE_BUDGET="${CUDA_CYCLE_BUDGET:-60}"        # CUDA context create/destroy cycles before halt
# The 60 default (was 250) reflects the measured degradation knee: ~26
# launch/kill cycles at 109K ctx collapsed tps ~16 -> ~3.8 (2026-09-05). With
# the ctx probe now capped at ~2x the KV-fit estimate (~54K), each cycle leaks
# ~2x less VA, so ~60 is a safe margin below the ~70-100-cycle threshold at
# that ctx. Override via env for a different GPU / WSL build.
MAX_MODELS_PER_CHUNK="${MAX_MODELS_PER_CHUNK:-0}"   # 0 = unlimited; else halt after this many models
# A ROW MUST BE ABLE TO FINISH (v46).  Measured 2026-12-16 14:03: the batch started row 4 at
# ledger 56 of 60 — four cycles against a row that costs 13-18 — and spent them on preflight,
# two Phase-1 probes and two beam combos before the budget halted it with nothing certified.
# The halt gate below answers "is the budget spent"; this one answers "can this row finish",
# which is the question that avoids burning the remainder for no data.  13 is the smallest
# complete row measured (13, 13, 16, 17 across this session's four attempts); 0 disables it.
ROW_CYCLES_MIN="${AUTOTUNE_ROW_CYCLES_MIN:-13}"
export CUDA_CYCLE_FILE

# Read the current boot CUDA context-cycle count from the ledger.
cuda_cycles() {
    # swallow-ok: an unreadable or absent cycle file defaults to 0 cycles
    [[ -f "$CUDA_CYCLE_FILE" ]] && cat "$CUDA_CYCLE_FILE" 2>/dev/null || echo 0
}

# The CUDA chat lane and the hold that names it — the same defaults the wrapper uses.
_lane_suspend="${LLAMA_WATCHDOG_CUDA_SUSPEND_FILE:-/dev/shm/llama-watchdog-cuda.suspend}"
# THE PROFILE'S LANE, never a hardcoded unit name (v32).  This read
# `${LLAMA_CUDA_LANE_UNIT:-llama-cuda-llama32-3b-chat.service}`, and that is the DELL XPS's
# lane (intel-xe-cuda.conf:80) hardcoded in code the ASUS box runs too.  The profile always
# wins, so it never fired here — but a shell where the profile did not load would have held
# down, or restored, the WRONG machine's unit and reported success.  TAC_HOST_PRIMARY_LANE
# is declared by every profile; when neither is set this is EMPTY on purpose, and
# keep_lane_down refuses rather than acting on a name it cannot justify.
_lane_unit="${LLAMA_CUDA_LANE_UNIT:-${TAC_HOST_PRIMARY_LANE:-}}"

# keep_lane_down — re-assert the lane's DOWN state, but ONLY while our own suspend hold is
# live.  A cross-lane hand-off restores the lane as well as releasing the bench flock, and
# that restore can land after the wrapper's own stop, so the lane comes back mid-chunk and
# the next row refuses its VRAM baseline (cross-lane-gpu-handoff-restores-the-lane).  The
# hold is the tenancy test: a stand-alone run takes none, so it is left alone here.
keep_lane_down() {
    declare -f _tac_suspend_held &>/dev/null || return 0
    _tac_suspend_held "$_lane_suspend" || return 0
    # A TEST MUST NOT STOP THE PRODUCTION LANE (measured 2026-11-17: a unit test drove
    # this batch through the wrapper, the wrapper's own clean-room refused under
    # TAC_TEST_TMPDIR, and THIS call stopped the chat lane anyway — 41 minutes down,
    # because the guard lived only in the wrapper's clean-room and not here).  Same
    # predicate as _tac_cleanroom_stops_allowed, so the two cannot drift apart.
    if declare -f _tac_cleanroom_stops_allowed &>/dev/null \
        && ! _tac_cleanroom_stops_allowed; then
        return 0
    fi
    # AN UNRESOLVED LANE IS A REFUSAL, not a `systemctl stop ""`.  The name now comes from
    # the profile (see _lane_unit above), so an empty one means the profile did not load —
    # and stopping nothing while reporting success is how a sweep ends up measuring beside
    # a serving lane.  Say it once and leave the unit alone.
    if [[ -z "$_lane_unit" ]]; then
        if [[ "${_LANE_UNRESOLVED_SAID:-0}" != "1" ]]; then
            warn "  keep_lane_down: no CUDA lane resolved (profile not loaded) — NOT stopping any unit"
            _LANE_UNRESOLVED_SAID=1
        fi
        return 0
    fi
    systemctl --user stop "$_lane_unit" >/dev/null
}

# The banner names the SCOPE it was actually asked for (v38).  It printed "model autotune
# all" unconditionally, so a wrapper run for two named rows (`model autotune 10 11`) logged
# a claim about all 39 — measured 2026-12-03 10:50:06, the log read `model autotune all` /
# `models: 2 untuned` directly under the wrapper's own `=== autotune 2 row(s): 10 11`.
if (( _scope_explicit == 1 )); then
    echo "model autotune ${MODELS}"
    echo "  rows: ${TOTAL} requested"
else
    echo "model autotune all"
    echo "  models: ${TOTAL} untuned"
fi
echo "  cycle budget: ${CUDA_CYCLE_BUDGET} (current $(cuda_cycles))"
if (( ${#_RAB_DEFERRED_ROWS[@]} > 0 )); then
    echo "  deferred by chunk plan to the next boot (${#_RAB_DEFERRED_ROWS[@]}): ${_RAB_DEFERRED_ROWS[*]}"
fi
echo "  start:  $(date '+%H:%M')"
echo ""

#------------------------------------------------------------------------------
# VRAM drain — poll total GPU memory, not process list
# (WSL2's nvidia-smi process listing doesn't expose process names)
#------------------------------------------------------------------------------
drain_vram() {
    local before="" after="" _smi_raw=""
    local -a _smi_cmd=(nvidia-smi "--query-gpu=memory.used" "--format=csv,noheader")
    # swallow-ok: an unreadable nvidia-smi leaves _smi_raw empty, which triggers the WARN and full wait below
    _smi_raw=$(timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "${_smi_cmd[@]}" 2>/dev/null)
    before=$(awk '{print $1}' <<< "$_smi_raw")
    if ! [[ "$before" =~ ^[0-9]+$ ]]; then
        # Empty operands compare equal in bash, which would look like a
        # completed drain after a single sleep — wait the full window instead.
        echo "WARN: nvidia-smi returned no VRAM reading; waiting the full drain window" >&2
        before=""
    fi
    # CUDA-scoped llama kill — never the Xe fleet / persistent units.
    if declare -f __llm_kill_cuda_llama_servers &>/dev/null; then
        # swallow-ok: best-effort kill of stray CUDA servers before polling memory drop below
        __llm_kill_cuda_llama_servers || true
    else
        echo "WARN: __llm_kill_cuda_llama_servers not loaded — skipping llama cleanup" >&2
    fi
    local waited=0
    while [[ $waited -lt 15 ]]; do
        sleep 1
        waited=$((waited + 1))
        # swallow-ok: an unreadable reading stays empty so the loop keeps waiting the full window
        _smi_raw=$(timeout -k 2 "${TAC_SMI_TIMEOUT:-10}" "${_smi_cmd[@]}" 2>/dev/null)
        after=$(awk '{print $1}' <<< "$_smi_raw")
        # Break only on a strict drop; "unchanged" means the server is not
        # actually gone; an unreadable value means keep waiting.
        if [[ "$after" =~ ^[0-9]+$ ]] && [[ -n "$before" ]] && (( after < before )); then
            break
        fi
    done
    waited=0
    while [[ "$waited" -lt 10 ]]; do
        # swallow-ok: ss stderr is noise; port 8081 absence exits the wait loop
        if ! ss -ltn 2>/dev/null | awk '{print $4}' | grep -Eq '(^|:)8081$'; then
            break
        fi
        sleep 1
        waited=$((waited + 1))
    done
}

#------------------------------------------------------------------------------
# wsl_gpu_health_suspect — 0 when the dxgkrnl reports critical errors (-75, -12, or wait timeouts).
#
# A WARNING signal, not a verdict.  Routes through _tac_dxg_health_check to read kernel
# ring buffer for genuine driver/residency failure signatures.
#------------------------------------------------------------------------------
wsl_gpu_health_suspect() {
    # swallow-ok: testing whether helper is declared in execution environment
    if declare -f _tac_dxg_health_check >/dev/null 2>&1; then
        # swallow-ok: health check returns 1 when suspect/errors found, matching function contract
        ! _tac_dxg_health_check >/dev/null 2>&1
        return $?
    fi
    local script="$HOME/investigator/scripts/check_wsl_gpu.py" rc
    if [[ -f "$script" ]]; then
        # swallow-ok: external check script exit code is the condition
        sh "$script" >/dev/null 2>&1
        rc=$?
        return $(( rc == 1 ? 0 : 1 ))
    fi
    local errs
    # swallow-ok: dmesg read failure defaults to healthy; an unreadable log must not halt batch
    errs=$(dmesg 2>/dev/null | grep -iE 'dxg.*(failed: -(12|75)|wait_for_completion.*timeout)' | tail -1)
    [[ -n "$errs" ]]
}

# Initial drain — skipped when another agent owns the card: there is nothing of
# ours to reap, and waiting for a foreign holder's VRAM to drop cannot succeed.
# Same for a supervised TRAINING run (card UBC-GRPO-002): the card is a live
# tenant's, not ours to drain.  Identity is the EXECUTING runner artefact
# (11d-llm-gpu.sh::__llm_train_lane_holder), never a word, so a stale lock file
# alone cannot refuse here.
train_lane_holder() {
    declare -f __llm_train_lane_holder &>/dev/null || return 0
    # swallow-ok: an unloaded tree or a vanished process IS the "no training tenant" answer
    __llm_train_lane_holder 2>/dev/null || true
}

_train_lane_pid="$(train_lane_holder)"
# The wrapper stopped the lane, but a foreign hand-off can have restored it since — take
# it down again before the first row, so the card is ours when that row measures.
keep_lane_down
if [[ -n "$_train_lane_pid" ]]; then
    echo "GPU held by a TRAINING run (pid $_train_lane_pid) — skipping the initial drain"
elif declare -f __llm_gpu_foreign_owner &>/dev/null && __llm_gpu_foreign_owner; then
    echo "GPU owned by another agent's run (investigator GPU lock) — skipping the initial drain"
else
    drain_vram
fi

for ((i = 0; i < TOTAL; i++)); do
    m="${MODEL_ARRAY[$i]}"

    # Halt gate BEFORE the next model: cycle budget + chunk size.
    _cyc=$(cuda_cycles)
    if [[ "$_cyc" =~ ^[0-9]+$ ]] && [[ "$_cyc" -ge "$CUDA_CYCLE_BUDGET" ]]; then
        HALT_REASON="the CUDA cycle budget is spent (${_cyc} >= ${CUDA_CYCLE_BUDGET}) — one boot's measuring is done"
        HALT_EXIT="$EXIT_BUDGET"
        HALT_NEEDS_WSL_RESTART=1
        break
    fi
    if [[ "$MAX_MODELS_PER_CHUNK" -gt 0 && "$COUNT" -ge "$MAX_MODELS_PER_CHUNK" ]]; then
        HALT_REASON="chunk size reached (${MAX_MODELS_PER_CHUNK} models this WSL session)"
        break
    fi
    # CAN THIS ROW FINISH?  (v46)  A row that cannot reach its verdict spends the remainder for
    # nothing — measured 2026-12-16 14:03, four cycles spent on preflight plus two probes and
    # two beam combos, no certification.  Halting here instead is the same outcome the budget
    # halt would produce, minus the waste, and it arms the same restart.
    if [[ "$ROW_CYCLES_MIN" =~ ^[0-9]+$ ]] && (( ROW_CYCLES_MIN > 0 )) \
        && [[ "$_cyc" =~ ^[0-9]+$ ]]; then
        _left=$(( CUDA_CYCLE_BUDGET - _cyc ))
        if (( _left < ROW_CYCLES_MIN )); then
            HALT_REASON="only ${_left} cycle(s) left of ${CUDA_CYCLE_BUDGET} and a row"
            HALT_REASON+=" costs ~${ROW_CYCLES_MIN} — not starting model #${m} to spend"
            HALT_REASON+=" them for nothing"
            HALT_EXIT="$EXIT_BUDGET"
            HALT_NEEDS_WSL_RESTART=1
            break
        fi
    fi
    # Exclusivity bridge (BENCH-GPU-EXCLUSIVITY-001): another agent can own the
    # card through the investigator's flock.  The cleanup helper honours that
    # lock, so nothing would be killed — but with the card still held every row
    # would fail its VRAM baseline after a wasted spawn.  Halt up front and let
    # the standard footer print the real resume command.
    #
    # A supervised TRAINING run is the same shape (card UBC-GRPO-002): it holds the
    # bench lock for the whole of its run, so halt with the lane named rather than
    # let a row fail against a tenant the console already knows about.  The
    # execution identity is the runner artefact, so a stale lock file never fires it.
    _train_lane_pid="$(train_lane_holder)"
    if [[ -n "$_train_lane_pid" ]]; then
        HALT_REASON="GPU held by a TRAINING run (pid $_train_lane_pid, bin/train-timeout-runner.sh)"
        HALT_EXIT="$EXIT_TENANT"
        break
    fi
    if declare -f __llm_gpu_foreign_owner &>/dev/null && __llm_gpu_foreign_owner; then
        # swallow-ok: holder pid is diagnostic detail for HALT_REASON; HALT_EXIT is set unconditionally
        HALT_REASON="GPU owned by another agent's run (investigator GPU lock, pid $(__llm_gpu_lock_holder 2>/dev/null || true))"
        HALT_EXIT="$EXIT_TENANT"
        break
    fi

    # Re-assert the lane's down state per row: a hand-off can restore it between rows.
    keep_lane_down
    COUNT=$((COUNT + 1))
    # Identity is the file name; the row number is resolved for DISPLAY only, so the
    # line stays useful to a human reading the log without carrying a stale identity.
    # A bare row NUMBER is its own display; the lookup answers empty with rc 0 for an
    # unknown file, so the '?' is applied to an empty answer, not to a failed status
    # (measured 2026-11-19: `autotune-rows.sh 8 9` printed "(row , cyc 33/60)").
    if [[ "$m" =~ ^[0-9]+$ ]]; then
        _disp_row="$m"
    else
        # swallow-ok: display-only lookup; an empty or failed answer becomes '?' on the next line
        _disp_row=$(__llm_registry_row_for_file "$m" 2>/dev/null) || _disp_row=""
        [[ -n "$_disp_row" ]] || _disp_row='?'
    fi
    printf '\n[%d/%d] model %s (row %s, cyc %s/%s) ... ' "$COUNT" "$TOTAL" "$m" \
        "$_disp_row" "$(cuda_cycles)" "$CUDA_CYCLE_BUDGET"
    _row_rc=0
    # TAC_CONTENDED=1 means the CI gate was BYPASSED for this run (bin/autotune-resume.sh
    # exports it).  Without this the row would be written as if the box had been quiet:
    # --allow-contended is what stamps meas_state=indicative, so the caveat travels with
    # the number instead of living in a log nobody re-reads.
    _contended=()
    if [[ "${TAC_CONTENDED:-0}" == "1" ]]; then
        _contended=(--allow-contended)
        printf "CONTENDED RUN: measuring %s while CI is live - the row is stamped indicative\n" "$m"
    fi
    _row_res="$(mktemp "${TMPDIR:-/tmp}/autotune-row-result.XXXXXX")"
    _row_cyc_before=$(cuda_cycles)
    LLM_AUTOTUNE_RESULT_FILE="$_row_res" bash "$_SELF_DIR/autotune-model.sh" "$m" "${_contended[@]}" 2>&1 || _row_rc=$?
    _e3_reason=""; _e3_detail=""; _row_cls=""; _row_state=""
    if (( _row_rc == 0 )) && [[ -r "$_row_res" ]]; then
        # The write path records the state it just stamped, so the row header can name it
        # without a second registry read that a peer's row edit could already have moved.
        # swallow-ok: an absent write path leaves the header bare, which is the old behaviour
        _row_state=$(sed -n 's/^meas_state=//p' "$_row_res" 2>/dev/null | head -1) || _row_state=""
        [[ "$_row_state" =~ ^(certified|indicative|refused|slow)$ ]] || _row_state=""
        [[ -n "$_row_state" ]] && _ROW_STATES["$m"]="$_row_state"
    fi
    if (( _row_rc != 0 )) && [[ -r "$_row_res" ]]; then
        if (( _row_rc == 3 )); then
            # swallow-ok: an absent or partial result file leaves _e3_reason empty and uses the ledger check below
            _e3_reason=$(sed -n 's/^exit3_reason=//p' "$_row_res" 2>/dev/null | head -1) || _e3_reason=""
            # swallow-ok: missing detail line simply falls back to a generic description
            _e3_detail=$(sed -n 's/^detail=//p' "$_row_res" 2>/dev/null | head -1) || _e3_detail=""
        fi
        # swallow-ok: missing classification falls back to systemic failure accounting below
        _row_cls=$(sed -n 's/^classification=//p' "$_row_res" 2>/dev/null | head -1) || _row_cls=""
    fi
    # swallow-ok: best-effort cleanup of per-row temp result file
    rm -f "$_row_res" 2>/dev/null || true
    if (( _row_rc == 0 )); then
        # Name the state beside the verdict: an INDICATIVE row and a certified one both
        # printed "done", so the log could not tell them apart (measured 2026-12-03).
        printf 'done%s\n' "${_row_state:+ (${_row_state})}"
        TUNED_COUNT=$((TUNED_COUNT + 1))
        CONSECUTIVE_FAILURES=0
    else
        FAILED_ROWS+=("$m")
        case "${_row_rc}:${_row_cls}" in
            1:loader_vintage|1:unsupported_arch|1:insufficient_host_ram|1:insufficient_host_staging)
                printf 'failed (exit %s, %s — per-model, continuing)\n' "$_row_rc" "$_row_cls" ;;
            *)
                printf 'failed (exit %s)\n' "$_row_rc"
                CONSECUTIVE_FAILURES=$((CONSECUTIVE_FAILURES + 1)) ;;
        esac
        # autotune-model.sh exits 3 for the ADAPTER backstops (the cycle budget,
        # consecutive stalls, tps collapse, or VRAM drift). Read the actual exit3_reason
        # before blaming the adapter or telling the operator to reboot.
        if (( _row_rc == 3 )); then
            _cyc_now=$(cuda_cycles)
            if [[ "$_e3_reason" == "cycle_budget" ]] || \
               { [[ "$_cyc_now" =~ ^[0-9]+$ ]] && (( _cyc_now >= CUDA_CYCLE_BUDGET )); }; then
                HALT_REASON="model #${m} exited 3 with the cycle budget spent"
                HALT_REASON+=" (${_cyc_now:-?} >= ${CUDA_CYCLE_BUDGET}) — one boot's measuring is done"
                HALT_EXIT="$EXIT_BUDGET"
                HALT_NEEDS_WSL_RESTART=1
            elif [[ "$_e3_reason" == "readiness_stall" ]]; then
                HALT_REASON="model #${m} halted (exit 3) at ${_cyc_now:-?}/${CUDA_CYCLE_BUDGET}"
                HALT_REASON+=": readiness stall${_e3_detail:+ — $_e3_detail}"
                HALT_EXIT="$EXIT_ADAPTER"
                HALT_NEEDS_WSL_RESTART=0
            elif [[ "$_e3_reason" == "tps_collapse" ]]; then
                HALT_REASON="model #${m} halted (exit 3) at ${_cyc_now:-?}/${CUDA_CYCLE_BUDGET}"
                HALT_REASON+=": tps collapse${_e3_detail:+ — $_e3_detail}"
                # The row's own cause decides the next step (v45): see __rab_collapse_policy.
                HALT_NEEDS_WSL_RESTART=$(__rab_collapse_policy "${_e3_detail:-}")
                # Anything but a clean 0 keeps the restart advice: an unreadable policy must not
                # silently drop it.
                [[ "$HALT_NEEDS_WSL_RESTART" =~ ^[01]$ ]] || HALT_NEEDS_WSL_RESTART=1
                HALT_EXIT="$EXIT_ADAPTER"
                if [[ "$HALT_NEEDS_WSL_RESTART" == "0" ]]; then
                    HALT_REASON+=" — the card's clock changed mid-row, not a GPU fault;" \
                        "re-run when it is boosting"
                fi
            elif [[ "$_e3_reason" == "vram_drift" ]]; then
                HALT_REASON="model #${m} halted (exit 3) at ${_cyc_now:-?}/${CUDA_CYCLE_BUDGET}"
                HALT_REASON+=": VRAM drift${_e3_detail:+ — $_e3_detail}"
                # DRIFT EXITS THE BUDGET CODE, SO THE RESTART ARMS (v44, Wayne 2026-12-12).
                # This branch already set HALT_NEEDS_WSL_RESTART=1 — the batch printed
                # "resume: wsl --shutdown" — and then returned EXIT_ADAPTER (3), the code that
                # means "look, do NOT reboot", while `bin/autotune-rows.sh` arms on 4 alone.  So
                # the one condition a reboot provably clears (measured 2026-12-10/12: a fresh
                # boot returns the card's free MiB) could never reach the machinery built for
                # it.  Wayne, 2026-12-12: "the drift arm should be able to restart by itself. i
                # can always click cancel on the dialogue box if needed."  Measured 19:47 on
                # this box: 1104 MiB unattributable drift of a 4096 MiB card, and a 2684 MiB
                # model left a 108 MiB KV budget.
                #
                # A COLLAPSE STAYS AT 3 ON PURPOSE.  It is the same flag but not the same fact:
                # on 2026-12-12 three collapses produced zero critical dxg lines, VRAM held
                # steady at 3422-3462 MiB, and row 4 certified 49.16 tps minutes later.
                HALT_EXIT="$EXIT_BUDGET"
                HALT_NEEDS_WSL_RESTART=1
            else
                HALT_REASON="model #${m} exited 3 with budget UNSPENT"
                HALT_REASON+=" (${_cyc_now:-?}/${CUDA_CYCLE_BUDGET})${_e3_detail:+: $_e3_detail}"
                HALT_EXIT="$EXIT_ADAPTER"
                HALT_NEEDS_WSL_RESTART=0
            fi
            break
        fi
    fi
    drain_vram
    # The CUDA cycle ledger is the batch's SCARCEST resource: a halt comes from spending it,
    # and "ledger before/after" only printed across the whole run.  Name this row's cost so a
    # 1-row run still says what it consumed and what is left.
    _row_cyc_after=$(cuda_cycles)
    _row_cyc_spent=$(( _row_cyc_after - _row_cyc_before ))
    printf '  cycles:  %s \u2192 %s  (this row spent %s; %s of %s remain)\n' \
        "$_row_cyc_before" "$_row_cyc_after" "$_row_cyc_spent" \
        "$(( CUDA_CYCLE_BUDGET - _row_cyc_after ))" "$CUDA_CYCLE_BUDGET"
    # WARN, do not halt: see the header.  Said once per batch, loudly.
    if (( _GPU_HEALTH_WARNED == 0 )) && wsl_gpu_health_suspect; then
        echo "WARN: the WSL2 GPU health probe reports a high dxg EOVERFLOW count." >&2
        echo "      That count tracks HOST state, not this batch's activity, so it is a SUSPECT flag and not a halt." >&2
        echo "      Continuing. A genuinely degraded adapter shows up as rows that FAIL with collapsing tps." >&2
        _GPU_HEALTH_WARNED=1
    fi
    if (( MAX_CONSECUTIVE_FAILURES > 0 && CONSECUTIVE_FAILURES >= MAX_CONSECUTIVE_FAILURES )); then
        HALT_REASON="${CONSECUTIVE_FAILURES} consecutive row failures — stopping to fix the cause (a degraded adapter is one candidate: check the dxg count and the tps in the failed rows)"
        break
    fi
done

echo ""

# ---------------------------------------------------------------------------
# __rab_footer <halt_reason> <needs_wsl_restart> — print the summary, and return
# the exit code the batch should use.
#
# Two contracts live here, both broken before 2026-09-15:
#   * a row that FAILED is still owed a run, and the un-attempted slice starts at
#     COUNT — so failed rows must be prepended or the resume line silently skips
#     them (chunk 2 printed "remaining models: 18 27" while 5 and 7 had failed and
#     still needed doing);
#   * a batch that certified nothing must not return 0 (chunk 2 logged
#     `batch exit=0` on a 2-of-2 failure, which read as progress in the log).
#
# It reads global state rather than arguments for the row bookkeeping, so the
# contract can be exercised without a GPU (see tests/unit/12-gpu-exclusivity.bats).
# ---------------------------------------------------------------------------
# _rab_row_meas_state <row_or_file> — resolve col 45 (meas_state) from registry or per-row result.
_rab_row_meas_state() {
    local _ref="${1:-}" _tr="" _ts=""
    if [[ "$_ref" =~ ^[0-9]+$ ]] && declare -f __llm_registry_entry_by_num &>/dev/null; then
        # swallow-ok: an unreadable row falls back to _ROW_STATES or empty (unverified)
        _tr=$(__llm_registry_entry_by_num "$_ref" 2>/dev/null) || _tr=""
    elif declare -f __llm_registry_entry_by_file &>/dev/null; then
        # swallow-ok: an unreadable row falls back to _ROW_STATES or empty (unverified)
        _tr=$(__llm_registry_entry_by_file "$_ref" 2>/dev/null) || _tr=""
    fi
    [[ -n "$_tr" ]] && _ts=$(awk -F'|' '{print $45}' <<< "$_tr")
    if [[ -z "$_ts" ]] && declare -p _ROW_STATES &>/dev/null; then
        _ts="${_ROW_STATES[$_ref]:-}"
    fi
    printf '%s' "$_ts"
}

# Print the batch autotune summary footer on exit.
__rab_footer() {
    local _halt_reason="$1" _needs_restart="$2" _plan="" _resume_root=""
    # Failed rows FIRST: they are owed a run.
    REMAINING=("${FAILED_ROWS[@]}" "${MODEL_ARRAY[@]:COUNT}")
    # Chunk-plan deferred rows are owed too, after this chunk's own remainder.
    # The extraction harness sets _RAB_DEFERRED_ROWS directly; a footer driven
    # without it must not trip nounset.
    if declare -p _RAB_DEFERRED_ROWS >/dev/null 2>&1; then
        local _def _seen
        for _def in ${_RAB_DEFERRED_ROWS[@]+"${_RAB_DEFERRED_ROWS[@]}"}; do
            _seen=0
            local _rem
            for _rem in ${REMAINING[@]+"${REMAINING[@]}"}; do
                [[ "$_rem" == "$_def" ]] && _seen=1
            done
            (( _seen == 1 )) || REMAINING+=("$_def")
        done
    fi

    # STATE OF THIS RUN'S TUNED ROWS — a tally that counts an INDICATIVE row as "tuned"
    # cannot be compared with another run: "1/1 tuned, 0 failed" read the same on a certified
    # row and on one the box could not certify (measured 2026-12-03).  Read each row's own
    # meas_state (col 45) rather than infer it, and name an unreadable row UNVERIFIED — never
    # fold it into certified.
    local _tf _ts _state_tally="" _n_cert=0 _n_ind=0 _n_unv=0
    for _tf in "${MODEL_ARRAY[@]:0:COUNT}"; do
        [[ " ${FAILED_ROWS[*]:-} " == *" $_tf "* ]] && continue
        _ts=""
        if declare -F _rab_row_meas_state >/dev/null 2>&1; then
            _ts=$(_rab_row_meas_state "$_tf")
        fi
        case "$_ts" in
            certified)  _n_cert=$(( _n_cert + 1 )) ;;
            indicative) _n_ind=$(( _n_ind + 1 )) ;;
            *)          _n_unv=$(( _n_unv + 1 )) ;;
        esac
    done
    _state_tally="${_n_cert} certified"
    (( _n_ind > 0 )) && _state_tally+=", ${_n_ind} indicative"
    (( _n_unv > 0 )) && _state_tally+=", ${_n_unv} unverified"

    if [[ -n "$_halt_reason" ]]; then
        echo "=== HALTED: ${_halt_reason} ==="
    else
        echo "=== finished: ${TUNED_COUNT}/${TOTAL} tuned (${_state_tally}), ${#FAILED_ROWS[@]} failed ==="
    fi
    if [[ ${#FAILED_ROWS[@]} -gt 0 ]]; then
        echo "  FAILED (still untuned, and NOT counted as done): ${FAILED_ROWS[*]}"
    fi
    if [[ ${#REMAINING[@]} -gt 0 ]]; then
        echo "  remaining models: ${REMAINING[*]}"
        if [[ "$_needs_restart" == 1 ]]; then
            echo "  resume:  wsl --shutdown (from Windows), then:"
        else
            echo "  resume:"
        fi
        # The batch's OWN tree, never the main clone's path: v30 made this script run the
        # tree it was invoked from (worktrees, secondary clones), so a printed resume that
        # hardcoded ~/github-wsl/ubuntu-console would hand the next run to a different
        # checkout than the one that just measured.  Resolved without depending on the
        # top-level _BATCH_ROOT, so a harness that extracts this function and sets only the
        # row bookkeeping still runs (the extraction contract in tests/unit/12).
        _resume_root="${_BATCH_ROOT:-}"
        if [[ -z "$_resume_root" ]]; then
            # A failed resolve leaves the printed path wrong, never the run; the
            # caller is a human who can read the log's own name.
            _resume_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)" || _resume_root=""
        fi
        echo "    bash ${_resume_root:-.}/bin/autotune-rows.sh ${REMAINING[*]}"
        echo "  (through the WRAPPER, never this batch alone: only the wrapper takes the"
        echo "   box lock and holds the CUDA lane down, so the card is free enough for a"
        echo "   row to pass its VRAM baseline; a bare batch launch refuses on VRAM)"
        echo "  (after a restart autotune-resume.service claims the resume plan written"
        echo "   below, and arms the next restart when a budget halt made progress)"
    fi

    # A restart is a REBOOT, and a reboot forgets the remainder.  Until v37 this footer only
    # PRINTED the resume line, so the armed restart woke autotune-resume.service with no plan
    # and it answered "no plan … nothing to resume" while the halted row dropped out of the
    # campaign silently (measured 2026-11-30: Flint NVFP4 halted on the cycle budget, one test
    # in, and nothing was written for the next boot to claim).  The row a halt cut off is
    # already in FAILED_ROWS, so writing the same REMAINING the footer prints carries it too.
    # A batch that ends cleanly leaves any existing plan alone: deleting the campaign's plan
    # from here could discard rows this batch was never asked to run.
    _plan="${TAC_RESUME_PLAN:-${TAC_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/tactical-console}/autotune-resume.rows}"
    # Deferred rows force the plan write even when this chunk itself halted
    # for a reason that does not restart: they were promised to the next
    # boot by the chunk plan, and only the plan carries that promise.
    local _has_deferred=0
    if declare -p _RAB_DEFERRED_ROWS >/dev/null 2>&1 \
        && (( ${#_RAB_DEFERRED_ROWS[@]} > 0 )); then
        _has_deferred=1
    fi
    if [[ ( "$_needs_restart" == 1 || "$_has_deferred" == 1 ) && ${#REMAINING[@]} -gt 0 ]]; then
        # swallow-ok: an unwritable state dir is reported by the WARN below, not hidden
        if mkdir -p "$(dirname "$_plan")" 2>/dev/null && printf '%s\n' "${REMAINING[@]}" > "$_plan"; then
            echo "  resume plan: ${_plan} (${#REMAINING[@]} row(s) for the next boot)"
        else
            echo "  WARN: could not write the resume plan ${_plan} — the next boot has nothing to claim"
        fi
    fi

    if [[ "${HALT_EXIT:-0}" != "0" ]]; then
        return "$HALT_EXIT"
    fi
    (( ${#FAILED_ROWS[@]} > 0 )) && return 1
    return 0
}

# A clean chunk with rows deferred is NOT a finished sweep: the planning
# budget for this boot is spent, which is exit 4's meaning, and 4 is the
# code the wrapper arms the restart on.  Without this the batch exited 0,
# the wrapper armed nothing, and the deferred rows waited for a human to
# notice the plan.  A halt with its own reason (adapter, tenant, failures)
# keeps that reason and code; the footer still plans the deferred rows.
if (( ${#_RAB_DEFERRED_ROWS[@]} > 0 )) && [[ -z "$HALT_REASON" && "$HALT_EXIT" == "0" ]]; then
    HALT_REASON="chunk complete — ${#_RAB_DEFERRED_ROWS[@]} row(s) deferred to the next boot by the cycle chunk plan"
    HALT_EXIT="$EXIT_BUDGET"
    HALT_NEEDS_WSL_RESTART=1
fi
__rab_footer "$HALT_REASON" "$HALT_NEEDS_WSL_RESTART"
rc=$?
exit "$rc"

# end of file marker
