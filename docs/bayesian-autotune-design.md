# Bayesian autotune — design note

Status: proposal, 2026-12-13; status refreshed 2026-12-19 against
`main` at `fbcbafe2` (PR #24 merged). Companion to
`docs/autotune-explained.md` and `docs/box-sensitive-code.md`. The
original claim that nothing here is implemented is no longer true:
several pieces exist as tested seams in `tools/autotune/`, and PR #24
wired the surrogate, multi-objective scoring and clock telemetry into
the GGUF sweep — bounded, fail-soft and advisory where it touches
certification (see "Status at refresh" below). The modelled search
does not yet decide certification, and the sequencing at the end is
still the point.

## Status at refresh (2026-12-19, `main` `fbcbafe2`)

Implemented as seams, with tests, in `tools/autotune/`, plus the
sweep wiring in `tools/autotune/sweep_wire.py`,
`scripts/11b-llm-autotune.sh` and `scripts/autotune-model.sh`:

- **Selection honesty / depth confirmation.**
  `confirmation.py` re-measures top-k finalists interleaved, takes the
  median per candidate, and reports the margin over the runner-up
  against observed noise, separately per context depth (default depths
  0 and 8192; depths are never pooled). `depth_probe.py` probes at
  depth via `llama-bench -d`, `depth_confirm.py` certifies only when
  every finalist measured at every depth, the same finalist wins at
  each depth, and each margin exceeds noise (otherwise provisional,
  with named reasons), and `telemetry.py` forces provisional on
  measured clock-clamp evidence. This is reachable as
  `tools.autotune depth-confirm`, has a shell wrapper
  (`__autotune_depth_confirm_finalists` in
  `scripts/11b-llm-autotune.sh`), and the Basalt lane's
  probe/confirm path uses the same depth-confirmation logic. Since
  PR #24 the GGUF sweep calls it after the save: the top measured
  combos are depth-confirmed at 0/8192 with clock telemetry sampled
  during each finalist's probe (`--sample-telemetry`, `ClockSampler`
  in `sweep_wire.py`) and multi-objective scoring (`--score`), and
  the record lands in `autotune-depth-confirm.json` as advisory
  evidence. A provisional, clamped or depth-disagreeing record is
  printed, never averaged, and neither upgrades nor demotes the
  saved row's `meas_state`. Letting depth confirmation decide
  certification is still open, as is hardware validation of the
  advisory record on a real GGUF sweep.
- **Surrogate.** `surrogate.py` is a pure-logic Gaussian-process seam:
  numeric flag features, expected improvement (or UCB) per second of
  probe cost, noise from each probe's own stddev, certified rows at
  full weight and provisional rows discounted (default weight 0.25).
  Since PR #24 it has a bounded sweep caller: Phase 2 probes up to
  `LLM_AUTOTUNE_SURROGATE_PROBES` (default 2, 0 disables) GP/EI
  suggestions over the batch/ubatch space after the anchors
  (`suggest_next_combo` in `sweep_wire.py`, CLI
  `tools.autotune surrogate-next`), fail-soft to the greedy beam.
  The observations are provisional empty-cache quick probes, never
  certified rows, probe cost is assumed equal per combo because the
  sweep does not time quick probes, and a combo already seen is
  never re-suggested. In the sweep its prior mean is still a
  baseline pulled toward an external claim; the mechanistic
  roofline mean and residual-from-physics target now exist as
  seams (2026-12-20 update below) but the sweep does not supply
  them, there is no feasibility mask, and the search space is
  batch/ubatch only, not the full flag space. Hardware validation
  of the Phase 2 suggestions on a real sweep is still outstanding.
- **Collective prior.** `recipe_prior.py` judges external recipe
  records identity-first (a model mismatch zeroes the similarity
  weight) and discounts by hardware/backend/OS/precision/variant
  mismatch. It fetches nothing and is not yet fed by a scraper; the
  surrogate consumes this kind of similarity weight as its prior
  discount.
- **Multi-objective scoring.** `multi_objective.py` scores prefill,
  decode, memory headroom and load time per depth (never pooled),
  with explicit weights, a Pareto frontier alongside the weighted
  ranking, and hard-constraint exclusions named rather than scored
  around. Since PR #24 it scores the depth-confirm record per depth
  (`score_depth_record` in `sweep_wire.py`, `--score` on
  `depth-confirm`): headroom and load time are scored only when the
  caller measured them — absent, they are flagged missing and no
  certified scoring winner is named — and scoring never upgrades a
  provisional record. It still does not decide certification.
- **Noise-floor analysis.** `retro.py` (CLI: `tools.autotune retro`)
  reports within-row spread, signed second-position drift and a
  gate replay from rows already paid for, withholding conclusions
  below a minimum n. It changes no threshold: deriving the sweep's
  spread/convergence constants from that floor is still open.

Update 2026-12-20 (local branch `prog-b`, not merged, not wired into
the sweep): `tools/autotune/priors.py` implements the mechanistic
mean and warm-start layers as tested seams feeding the surrogate.
A candidate may carry a mechanistic mean (caller-stated efficiency
x roofline ceiling from `estimate.py`; efficiency and its sd are
never invented, efficiency above 1 is refused) and/or a warm-start
mean pooled from donor rows by partial pooling on log efficiency
(tps/ceiling, never raw tps; similarity and certification-state
discounts, heterogeneity estimated with a floor, shrinkage toward a
population centre, cross-box donors excluded unless explicitly
allowed, impossible/unmeasured/unnormalisable donors excluded and
counted, no usable donor returns no prior). Both layers
precision-combine with the baseline/recipe prior in
`surrogate.rank_candidates`, so the GP models the residual from the
combined prior; absent layers change the ranking not at all. A
roofline ceiling caps the prior mean and the mean acquisition may
chase, while a posterior above the ceiling is flagged uncapped —
an impossible rate falsifies the probe. The same module carries
the validation falsifier (`validate_surrogate_loo`: leave-one-out
coverage/RMS-z over certified rows, explicit baseline against
leakage, `insufficient-data` below a minimum n, never "validated")
and the certification boundary (`certification_advice`: reporting
only — the winner comes solely from the depth-confirm gate, and
surrogate/scoring agreement cannot upgrade a provisional record or
demote a certified one, falsifier-tested in both directions;
disagreement recommends re-probing finalists). Honest limits: the
similarity discounts, heterogeneity floor, shrinkage pseudo-count
and LOO thresholds are stated heuristics, not calibrated values;
nothing here is hardware-validated, fed by real registry/history
rows, or called by the sweep yet, and certification still does not
depend on the surrogate in any direction.

Update 2026-12-30 (schema/grouping only, still advisory): the
preregistration gaps in the data model are closed as fields --
`SurrogateObservation` and the history `MeasurementRecord` now carry
box, depth, engine-build provenance and a group key (box, model,
depth), derived only when box and depth are both known and honestly
absent otherwise (old history records read back with the fields
absent, never back-filled); `build_record` derives `stddev_tps` from
the recorded samples; `history-append` accepts `--depth` /
`--engine-build` / `--group` and the sweep passes its
`LLAMA_BUILD_ID`. `validate_surrogate_loo` now holds out the whole
group (plus name twins) where a group is recorded, one scored row
per group. Collection completed 2026-12-30: every depth-confirm candidate is
appended to `$LLM_STATE_DIR/bayesian-cases.jsonl` with box, model,
config/extra args, depth, mean/stddev/reps, engine build/commit,
backends, certified/provisional status, winner flag, telemetry status,
clamp-free evidence and group.  Only the certified winner at a depth
with every field present and telemetry `ok` is an eligible scored
case; provisional, non-winning, unknown-telemetry and box-less records
are retained for counting/teaching and are never scored.
`tools.autotune bayesian-readiness --file ... --box ...` counts
eligible cases/groups/max group share per box against R1-R6.  What
this does NOT do: run the validation, beat the
preregistered baselines, or let the surrogate decide certification
(`decides_certification=False` stands). Readiness is still counted
per box against the preregistered bar (>= 30 scored cases, >= 10
groups, depth/build/stddev recorded on 100% of cases); records
written before 2026-12-30 carry no depth or build, so they do not
count toward it however many certified rows exist.

Still not implemented: baseline A/B/A re-probes between phases, the
feasibility mask feeding the surrogate (capacity arithmetic exists
in `sizing.py`; only the ceiling bound above is wired into the
prior), probabilistic constraint models, sweep wiring and hardware
validation of the mechanistic/warm-start layers, and build-effect
estimation on llama.cpp rebuilds (depth records carry build
provenance, but nothing yet estimates or applies a build effect).
The three-layer prior, residual-from-physics target, noise floor,
warm-start and build-effect sections below remain the design
argument for those steps.

## Problem

Autotune currently explores llama.cpp flag space (ctx, batch/ubatch, ngl,
KV quant, flash-attention, spec-decode, ...) by sequential phases of probes,
then certifies the winner with median-of-5. The certification discipline is
strong (contention refusal, filled-vs-filled, roofline ceiling, persisted raw
samples in `autotune-history.jsonl`). The search is the weak half:

- Early phases select on single/few-sample probes, so the winner is the
  maximum of many noisy measurements (winner's curse). Certification verifies
  the winner's figure is stable, not that it beats the runner-up.
- Phases run in fixed order over tens of minutes on a thermally drifting
  laptop, so axis comparisons inherit a time trend (order confounding).
- Launch cost dominates everything (~15-20 launches/row, ~4 rows/boot), so
  any design that does not reduce launches is decoration.
- llama.cpp is rebuilt roughly weekly from upstream. A rebuild currently
  threatens every certified row equally, when in fact its effect is an
  estimable quantity.

Goal: choose flags per (box, model) with far fewer launches, by putting a
prior over configurations and updating it with local runs — Bayesian
optimisation with a mechanistic prior, not a generic surrogate over raw flags.

## The prior: three layers, decreasing trust

### 1. Mechanistic prior (physics, not opinion)

- **Capacity is deterministic.** Weights + KV cache (ctx x KV quant) +
  compute buffers either fit the box's memory architecture or they do not.
  Infeasible regions have prior probability zero and are never probed.
  `tools/autotune/sizing.py` and the `tools/box/` profiles already carry
  most of this arithmetic: ASUS `UNIFIED` 131,072 MB vs XPS `DISCRETE`
  4,096 MB are the same equations with different constants.
- **Roofline ceiling.** Decode tps <= bandwidth / bytes-touched-per-token
  (`tools/autotune/estimate.py`). Every candidate gets a prior mean below
  its ceiling and a hard upper bound before any launch is spent. On the
  ASUS the binding constraint is bandwidth; on the XPS it is capacity
  first, bandwidth second.
- **Known directional effects** with modest variance: e.g. KV quant trades
  capacity for a small decode cost; ubatch affects prefill more than decode;
  ngl beyond full offload is a no-op. Encode as prior means, not rules.

### 2. Empirical prior (our own certified rows)

Every certified row is data about where optima live for its architecture
family, quant class and box. Formally: hierarchical partial pooling. A new
model borrows strength from similar certified rows, with shrinkage set by
similarity and by how much data backs each level (family > quant > box).
Warm-starting from the nearest certified row is this prior in work clothes
and is the first implementable step. `autotune-history.jsonl` (raw samples,
clock verdict, second-position fate) is the instrument that makes the noise
model below estimable rather than assumed.

### 3. Collective prior (internet folklore), heavily discounted

Community claims about flags are an unregistered observational study:
hypothesis-generating, wide variance, never allowed to override local
measurements. "Flash-attention always helps" is a prior mean with a large
standard deviation that two local runs can kill. Record provenance for any
such prior so it can be audited and retired.

## Updating: cost-aware Bayesian optimisation

- **Surrogate:** Gaussian process over the continuous/ordinal knobs
  (ctx, batch, ubatch, ngl), conditioning on discrete choices (KV quant,
  flash-attention, spec-decode mode), with the mechanistic layer supplying
  the mean function and feasibility mask. The GP models the *residual*
  from physics, which is smaller and smoother than raw tps.
- **Noise:** heteroscedastic, estimated per box from persisted raw samples.
  Configurations near the memory ceiling have fatter variance; the
  optimiser must know that. Five samples within one launch are not
  independent (shared clock/thermal/cache state), so within-launch spread
  understates uncertainty — the noise model needs a between-launch term,
  estimable once history accumulates across boots.
- **Acquisition:** expected improvement **per launch-minute**, not per
  probe. A probe that needs a fresh launch pays the full load cost; a
  same-launch re-probe is nearly free and should be priced as such.
- **Constraints as models:** OOM, quality-gate failure and ctx floor each
  get a probabilistic feasibility model, so the search learns the boundary
  instead of crashing into it repeatedly.
- **Objective:** not decode tps alone. Prefill rate and TTFT are recorded
  but not optimised, yet long-prompt agentic/legal workloads may be
  prefill/TTFT-dominated, and sweeps at parallel=1 do not measure the
  ASUS serving configuration (4 slots). Minimum viable fix: record a
  Pareto note (decode, prefill, TTFT) in the row; better: a small
  multi-objective score at the workload's actual prompt-length mix.
  `multi_objective.py` provides that scoring seam (per depth, Pareto
  frontier included) and PR #24 wired it into the advisory
  depth-confirm record; wiring it into the row, and letting it
  decide certification, are the remaining steps.

## Selection honesty (prerequisite, not optional)

Bayesian machinery fed biased selection is confidently wrong. The
surrogate now suggests a bounded number of Phase 2 probes and depth
confirmation runs as an advisory record after the save; before
either is allowed to decide certification, selection honesty has to
be in the decision, not just on the record:

1. **Top-k interleaved re-measurement.** Re-measure the top 3-5 candidates
   interleaved, median-of-5 each, select on that, and record the margin
   over the runner-up in the row so a coin-flip win looks like one.
   Interleaving also breaks order confounding between the finalists.
2. **Baseline re-probe between phases** (A/B/A) to estimate thermal/drift
   trend within a run, converting drift from confound to covariate.
3. **Thresholds from the noise floor.** Spread warnings, convergence and
   beam-flat percentages derived per box from accumulated history, not
   hand-calibrated constants. Consider sequential stopping: sample until
   the median's interval is narrower than the decision margin.

## Weekly rebuilds as a covariate, not a reset

Each llama.cpp build is a new version of the treatment. On rebuild:

1. Re-probe one or two certified baseline configurations per box on the new
   build (interleaved old/new if the old binary is retained).
2. Estimate the build effect, overall and by architecture family
   (e.g. "+8% MoE decode, dense unchanged, XPS unmeasured").
3. Shift every affected row's posterior by that effect with appropriate
   uncertainty, instead of invalidating or blindly trusting all rows.
4. A baseline regression blocks promotion of the new build before it
   contaminates the registry; the previous build stays the serving binary.

This harvests upstream engine improvements — the reason for rebuilding
weekly — without paying full re-certification each time, and it turns
"did the new build help?" into a measured quantity with a sample size.

## Sequencing

1. Top-k interleaved re-measurement + margin recording. (Selection
   honesty.) Seam implemented (`confirmation.py`, `depth_probe.py`,
   `depth_confirm.py`, `telemetry.py`) and wired into the GGUF sweep
   as an advisory depth-confirm record after the save (PR #24);
   letting it decide certification is outstanding.
2. Noise floor per box from `autotune-history.jsonl`; derived
   thresholds. Analysis seam implemented (`retro.py`); derived
   thresholds outstanding.
3. Warm start / partial pooling from certified rows. (Empirical
   prior.) Seam implemented 2026-12-20 (`priors.warm_start_prior`,
   log-efficiency pooling with shrinkage); feeding it real
   registry/history rows in the sweep is outstanding.
4. Mechanistic mean function + feasibility mask from sizing/roofline.
   Mean seam implemented 2026-12-20 (`priors.mechanistic_mean`,
   ceiling bound in the surrogate prior); feasibility mask and
   sweep wiring outstanding.
5. GP surrogate + cost-aware acquisition, residual-from-physics
   target. GP seam implemented (`surrogate.py`, EI/UCB per probe
   cost) with bounded, fail-soft Phase 2 wiring over batch/ubatch
   (PR #24); residual-from-combined-prior target implemented in
   the seam 2026-12-20, but real launch-minute pricing (probe cost
   is currently assumed equal), the full flag space, LOO validation
   on real certified rows (`priors.validate_surrogate_loo`) and
   hardware validation are outstanding. Certification-deciding
   remains deliberately unimplemented: `priors.certification_advice`
   reports agreement only and cannot upgrade or demote.
6. Build-effect estimation wired into the rebuild path. Not
   implemented.

Each step pays for itself in launches saved before the next is built.
Steps 1-3 need no new dependencies; step 5 should be judged against the
launch budget it actually saves on both boxes, not on elegance. The
bounded wiring that has landed does not change that order: the
surrogate's Phase 2 suggestions are capped, fail-soft and fed only
provisional probes, and depth confirmation is advisory, precisely
because a surrogate that decided certification before selection
honesty and the noise floor are in the loop would optimise the
winner's curse faster.

## Risks and open questions

- GP hyperparameter fitting on tens of points can overfit; keep priors on
  length scales informed by the mechanistic layer, and validate by
  replaying past sweeps (would the optimiser have found the certified
  winner in fewer launches?).
- Similarity metric for partial pooling (architecture family? active
  parameters? quant?) is itself an assumption; record it and test
  sensitivity.
- The two boxes must not pool naively: same model, different memory
  architecture is a different treatment. Pool across boxes only through
  the mechanistic layer, never raw tps.
- Quality gate remains a hard constraint, not part of the objective:
  a faster configuration that fails the task-quality contract is
  infeasible, however good its tps.
