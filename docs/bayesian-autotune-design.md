# Bayesian autotune — design note

Status: proposal, 2026-12-13. Companion to `docs/autotune-explained.md` and
`docs/box-sensitive-code.md`. Nothing here is implemented yet; the sequencing
at the end is the point.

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

## Selection honesty (prerequisite, not optional)

Bayesian machinery fed biased selection is confidently wrong. Before any
surrogate work:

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

1. Top-k interleaved re-measurement + margin recording. (Selection honesty.)
2. Noise floor per box from `autotune-history.jsonl`; derived thresholds.
3. Warm start / partial pooling from certified rows. (Empirical prior.)
4. Mechanistic mean function + feasibility mask from sizing/roofline.
5. GP surrogate + cost-aware acquisition, residual-from-physics target.
6. Build-effect estimation wired into the rebuild path.

Each step pays for itself in launches saved before the next is built.
Steps 1-3 need no new dependencies; step 5 should be judged against the
launch budget it actually saves on both boxes, not on elegance.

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
