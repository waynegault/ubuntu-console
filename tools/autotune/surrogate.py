"""Bayesian surrogate seam: which flag combination is worth probing next.

The sweep's greedy order — probe the candidates a recipe prior ranks
highest — spends the whole probe budget confirming the prior. It never
learns that an interaction the recipe did not model (a KV-cache type
that only pays off with flash attention on, a batch size that only
hurts at depth) has moved the optimum somewhere the prior ranked low.
This module is the pure decision seam that fixes the order: a
Gaussian-process surrogate over numeric flag features, updated by every
probe already measured, ranking the unprobed candidates by expected
improvement (or UCB) per second of probe cost.

Design rules, mirroring the rest of the autotune subsystem:

- **Priors are discounted claims, never truth.** A candidate's prior
  mean is the baseline pulled toward its external claim by the
  recipe-prior similarity weight (``recipe_prior.assess_recipe_prior``);
  its prior sd widens as that weight falls. Weight 0 — a model
  mismatch — contributes *nothing*: changing the refused claim's figure
  changes no prediction, exactly as if it had never been offered.
- **Certified rows teach at full weight; provisional rows are
  discounted, and the discount is stated.** A provisional observation's
  noise variance is divided by ``provisional_weight`` (default 0.25,
  i.e. 4x variance); weight 0 excludes provisional rows entirely. The
  ranking reports how many rows of each kind were used, discounted,
  excluded, or ignored, so the posterior can be audited.
- **Unmeasured is never zero.** A failed probe (``mean_tps`` None,
  non-positive, or NaN) is ignored and counted; the candidate stays
  eligible with its prior/posterior intact.
- **Noise comes from the probe's own stddev** (depth-probe records
  carry one), floored so identical reps do not claim infinite
  precision; a missing stddev falls back to a stated default.
- **Mechanistic and warm-start layers are separate, precision-combined
  priors.** A candidate may carry a mechanistic mean (efficiency x
  roofline ceiling, ``priors.mechanistic_mean``) and/or an empirical
  warm-start mean pooled from certified rows
  (``priors.warm_start_prior``). Each combines with the
  baseline/recipe prior by inverse variance, so a layer with a small
  stated sd moves the prior more — and the GP then models the
  residual from that combined mean, which is the
  residual-from-physics target the design asks for. Absent layers
  change nothing: the ranking is byte-identical to the
  baseline/recipe-only surrogate. A ``ceiling_tps`` caps the prior
  mean and the mean acquisition may chase (physics is a hard bound),
  but a posterior above the ceiling is reported uncapped and flagged
  ``exceeds_ceiling``: an impossible measured rate falsifies the
  probe, and clipping it would destroy that evidence.
- **Deterministic.** Feature order, scaling, and tie-breaking
  (score, then posterior mean, then name) are all fixed; the same
  inputs always recommend the same next probe.

Advisory limit: this ranking orders probes. It does not certify, and
nothing here may upgrade or demote a depth-confirm record; see
``priors.certification_advice`` for the reporting seam that keeps
that boundary explicit and falsifier-tested.

Pure Python, no numpy: candidate counts are tens to low hundreds and
the observation count is a probe budget, so a hand-rolled Cholesky
solve is ample and keeps the seam hermetically testable on both boxes.
Nothing here probes, fetches, or persists — callers supply candidates
and observations and act on the recommendation.
"""

from __future__ import annotations

import math
from collections.abc import Sequence
from typing import Literal

from tools.autotune.models import (
    SurrogateCandidate,
    SurrogateObservation,
    SurrogatePrediction,
    SurrogateRanking,
)

#: Default prior sd (tps) for a fully-weighted external claim. Coarse on
#: purpose: it orders exploration, it does not calibrate belief.
DEFAULT_PRIOR_SD_TPS = 15.0

#: Noise sd assumed when a probe row carries no stddev of its own.
DEFAULT_NOISE_SD_TPS = 5.0

#: Floor on probe noise sd: identical reps are luck, not certainty.
_MIN_NOISE_SD_TPS = 0.1

#: Provisional rows teach at this fraction of a certified row's weight
#: (implemented as noise variance divided by the weight).
DEFAULT_PROVISIONAL_WEIGHT = 0.25


def _cholesky(matrix: list[list[float]]) -> list[list[float]]:
    """Lower-triangular Cholesky factor, with escalating jitter if needed."""
    size = len(matrix)
    jitter = 0.0
    for _ in range(8):
        factor = [[0.0] * size for _ in range(size)]
        ok = True
        for i in range(size):
            for j in range(i + 1):
                total = matrix[i][j] + (jitter if i == j else 0.0)
                total -= sum(factor[i][k] * factor[j][k] for k in range(j))
                if i == j:
                    if total <= 0.0 or not math.isfinite(total):
                        ok = False
                        break
                    factor[i][j] = math.sqrt(total)
                else:
                    factor[i][j] = total / factor[j][j]
            if not ok:
                break
        if ok:
            return factor
        jitter = 1e-9 if jitter == 0.0 else jitter * 10.0
    raise ValueError("surrogate covariance is not positive definite even with jitter")


def _solve(factor: list[list[float]], rhs: list[float]) -> list[float]:
    """Solve ``(L L^T) x = rhs`` given the Cholesky factor ``L``."""
    size = len(rhs)
    forward = [0.0] * size
    for i in range(size):
        forward[i] = (rhs[i] - sum(factor[i][k] * forward[k] for k in range(i))) / factor[i][i]
    result = [0.0] * size
    for i in range(size - 1, -1, -1):
        result[i] = (forward[i] - sum(factor[k][i] * result[k] for k in range(i + 1, size))) / factor[i][i]
    return result


def _expected_improvement(mean: float, sd: float, incumbent: float) -> float:
    """Expected improvement over *incumbent* for a Gaussian posterior."""
    improvement = mean - incumbent
    if sd <= 1e-12:
        return max(improvement, 0.0)
    z = improvement / sd
    cdf = 0.5 * (1.0 + math.erf(z / math.sqrt(2.0)))
    pdf = math.exp(-0.5 * z * z) / math.sqrt(2.0 * math.pi)
    return improvement * cdf + sd * pdf


def rank_candidates(
    candidates: Sequence[SurrogateCandidate],
    observations: Sequence[SurrogateObservation] = (),
    *,
    baseline_tps: float | None = None,
    acquisition: Literal["ei", "ucb"] = "ei",
    ucb_beta: float = 2.0,
    default_prior_sd_tps: float = DEFAULT_PRIOR_SD_TPS,
    default_noise_sd_tps: float = DEFAULT_NOISE_SD_TPS,
    lengthscale: float = 1.0,
    provisional_weight: float = DEFAULT_PROVISIONAL_WEIGHT,
    exclude_measured: bool = True,
) -> SurrogateRanking:
    """Rank *candidates* by acquisition per probe cost, posterior-updated.

    The prior mean of each candidate is ``baseline + weight * (claim -
    baseline)`` where the baseline is, in order: the caller's
    ``baseline_tps``, the mean of the certified observation rows, or
    the weight-averaged usable claims. With none of those, a
    mechanistic or warm-start mean on *every* candidate carries the
    scale and no baseline prior is combined; otherwise there is no
    honest scale, so this raises rather than inventing one. The base
    prior sd is the candidate's own ``prior_sd_tps`` if given, else
    ``default_prior_sd_tps * sqrt(2 - weight)`` — a fully trusted
    claim keeps the default sd, an absent/refused one widens by
    sqrt(2) — then any mechanistic/warm-start layer
    precision-combines with it (a layer mean without a stated sd
    uses ``default_prior_sd_tps``). Kernel: basis of intercept, main
    effects and pairwise flag
    interactions (pair terms scaled by ``1/lengthscale``) over
    range-scaled features, amplitude from the prior sds.

    ``exclude_measured`` (default) keeps already-probed candidates out
    of the recommendation — the budget buys new information — while
    still reporting their posteriors. Ties break by posterior mean,
    then name, so recommendations are reproducible.
    """
    if not candidates:
        raise ValueError("surrogate needs at least one candidate")
    if acquisition not in ("ei", "ucb"):
        raise ValueError(f"acquisition must be 'ei' or 'ucb', got {acquisition!r}")
    for label, value in (
        ("ucb_beta", ucb_beta),
        ("default_prior_sd_tps", default_prior_sd_tps),
        ("default_noise_sd_tps", default_noise_sd_tps),
        ("lengthscale", lengthscale),
    ):
        if isinstance(value, bool) or not math.isfinite(value) or value <= 0.0:
            raise ValueError(f"{label} must be a positive finite number, got {value!r}")
    if isinstance(provisional_weight, bool) or not 0.0 <= provisional_weight <= 1.0:
        raise ValueError(f"provisional_weight must be in [0, 1], got {provisional_weight!r}")
    if baseline_tps is not None and (isinstance(baseline_tps, bool) or not math.isfinite(baseline_tps) or baseline_tps <= 0.0):
        raise ValueError(f"baseline_tps must be positive and finite, got {baseline_tps!r}")

    by_name: dict[str, SurrogateCandidate] = {}
    for candidate in candidates:
        if candidate.name in by_name:
            raise ValueError(f"duplicate candidate name: {candidate.name!r}")
        for feature, value in candidate.features.items():
            if not math.isfinite(value):
                raise ValueError(f"candidate {candidate.name!r} feature {feature!r} is not finite: {value!r}")
        for layer in ("mechanistic", "warm_start"):
            mean = getattr(candidate, f"{layer}_mean_tps")
            sd = getattr(candidate, f"{layer}_sd_tps")
            if sd is not None and mean is None:
                raise ValueError(f"candidate {candidate.name!r} has {layer}_sd_tps without {layer}_mean_tps")
            if mean is not None and candidate.ceiling_tps is not None and mean > candidate.ceiling_tps:
                raise ValueError(
                    f"candidate {candidate.name!r} {layer} mean {mean} exceeds its ceiling "
                    f"{candidate.ceiling_tps}; a prior mean above physics is refused, not clipped"
                )
        by_name[candidate.name] = candidate

    certified_used = 0
    provisional_discounted = 0
    provisional_excluded = 0
    unmeasured_ignored = 0
    usable: list[tuple[SurrogateObservation, float]] = []  # (row, noise variance)
    certified_counts = dict.fromkeys(by_name, 0)
    provisional_counts = dict.fromkeys(by_name, 0)
    measured: set[str] = set()
    certified_means: list[float] = []
    for row in observations:
        if row.name not in by_name:
            raise ValueError(f"observation for unknown candidate: {row.name!r}")
        if row.mean_tps is None or not math.isfinite(row.mean_tps) or row.mean_tps <= 0.0:
            unmeasured_ignored += 1
            continue
        measured.add(row.name)
        noise_sd = max(row.stddev_tps if row.stddev_tps is not None else default_noise_sd_tps, _MIN_NOISE_SD_TPS)
        if row.certified:
            certified_used += 1
            certified_counts[row.name] += 1
            certified_means.append(row.mean_tps)
            usable.append((row, noise_sd * noise_sd))
        elif provisional_weight == 0.0:
            provisional_excluded += 1
            provisional_counts[row.name] += 1
        else:
            provisional_discounted += 1
            provisional_counts[row.name] += 1
            usable.append((row, noise_sd * noise_sd / provisional_weight))

    notes: list[str] = []
    baseline: float | None
    if baseline_tps is not None:
        baseline = float(baseline_tps)
    elif certified_means:
        baseline = sum(certified_means) / len(certified_means)
        notes.append("baseline from certified rows; they also update the posterior")
    else:
        weighted = [
            (c.prior_mean_tps, c.prior_weight)
            for c in candidates
            if c.prior_mean_tps is not None and c.prior_weight > 0.0
        ]
        if weighted:
            baseline = sum(mean * w for mean, w in weighted if mean is not None) / sum(w for _, w in weighted)
            notes.append("baseline from weight-averaged usable prior claims")
        elif all(
            c.mechanistic_mean_tps is not None or c.warm_start_mean_tps is not None for c in candidates
        ):
            # Structured layers carry their own scale. No baseline prior
            # is combined (that would double-count a layer as its own
            # baseline); the reported baseline is their mean, for scale.
            baseline = None
            notes.append("no baseline prior; mechanistic/warm-start layers carry the scale")
        else:
            raise ValueError(
                "surrogate needs a scale: pass baseline_tps, a certified row, "
                "a candidate claim with prior_weight > 0, or a mechanistic/"
                "warm-start mean on every candidate"
            )
    if provisional_discounted:
        notes.append(
            f"{provisional_discounted} provisional row(s) discounted at weight {provisional_weight} "
            "(noise variance inflated, not excluded)"
        )
    if provisional_excluded:
        notes.append(f"{provisional_excluded} provisional row(s) excluded (provisional_weight=0)")
    if unmeasured_ignored:
        notes.append(f"{unmeasured_ignored} unmeasured row(s) ignored, never read as zero")

    prior_mean: dict[str, float] = {}
    prior_sd: dict[str, float] = {}
    prior_capped: dict[str, bool] = {}
    mechanistic_used = 0
    warm_start_used = 0
    for candidate in candidates:
        # Inverse-variance combination of the prior layers present.
        # With no structured layer this reduces exactly to the original
        # baseline/recipe prior (same mean, same sd).
        components: list[tuple[float, float]] = []  # (mean, sd)
        if baseline is not None:
            if candidate.prior_mean_tps is not None and candidate.prior_weight > 0.0:
                base_mean = baseline + candidate.prior_weight * (candidate.prior_mean_tps - baseline)
            else:
                # No claim, or a refused one (weight 0): the claim's figure
                # must not move the prediction by any amount.
                base_mean = baseline
            # A refused claim (weight 0) contributes nothing, including
            # its sd: honouring prior_sd_tps there would let wrong data
            # tighten the prior it was refused from moving.
            base_sd = (
                candidate.prior_sd_tps
                if candidate.prior_sd_tps is not None and candidate.prior_weight > 0.0
                else default_prior_sd_tps * math.sqrt(2.0 - candidate.prior_weight)
            )
            components.append((base_mean, base_sd))
        for layer in ("mechanistic", "warm_start"):
            layer_mean = getattr(candidate, f"{layer}_mean_tps")
            if layer_mean is None:
                continue
            if layer == "mechanistic":
                mechanistic_used += 1
            else:
                warm_start_used += 1
            layer_sd = getattr(candidate, f"{layer}_sd_tps")
            # A layer mean without a stated sd gets the default prior
            # sd, stated in the notes below — never a tight invented one.
            components.append((layer_mean, layer_sd if layer_sd is not None else default_prior_sd_tps))
        precision = sum(1.0 / (sd * sd) for _, sd in components)
        combined_mean = sum(mean / (sd * sd) for mean, sd in components) / precision
        # Conflict must widen, not tighten: inverse-variance product of
        # experts assumes independent unbiased layers, which recycled
        # certified rows are not. Add the precision-weighted variance of
        # layer means (mixture term) so a 7-sigma disagreement reads as
        # uncertainty, not confidence. Identical layers still shrink:
        # provenance/double-counting remains the caller's to avoid.
        conflict_var = (
            sum((mean - combined_mean) ** 2 / (sd * sd) for mean, sd in components) / precision
        )
        combined_sd = math.sqrt(1.0 / precision + conflict_var)
        capped = candidate.ceiling_tps is not None and combined_mean > candidate.ceiling_tps
        prior_capped[candidate.name] = capped
        prior_mean[candidate.name] = candidate.ceiling_tps if capped and candidate.ceiling_tps else combined_mean
        prior_sd[candidate.name] = combined_sd
    if mechanistic_used:
        notes.append(
            f"{mechanistic_used} mechanistic prior mean(s) precision-combined "
            "(GP models the residual from the combined prior)"
        )
    if warm_start_used:
        notes.append(f"{warm_start_used} warm-start prior mean(s) precision-combined")
    if any(prior_capped.values()):
        notes.append("prior mean(s) above the roofline ceiling capped at the ceiling and flagged")
    reported_baseline = (
        baseline
        if baseline is not None
        else sum(prior_mean.values()) / len(prior_mean)
    )

    # Scale each feature by its range across candidates so a batch size
    # in the thousands cannot drown a 0/1 switch; a constant feature
    # carries no information and drops out.
    feature_names = sorted({name for c in candidates for name in c.features})
    scales: dict[str, float] = {}
    for feature in feature_names:
        values = [c.features.get(feature, 0.0) for c in candidates]
        span = max(values) - min(values)
        scales[feature] = span if span > 0.0 else 1.0

    # Kernel over an explicit basis — intercept, main effects, pairwise
    # flag interactions — equivalent to Bayesian linear regression on
    # that basis. The pairwise terms carry the most weight: they are
    # what a main-effects recipe prior cannot express (a KV-cache switch
    # that only pays with flash attention on is a pair coefficient), so
    # they are where the residual uncertainty lives. Cosine form keeps
    # each candidate's prior variance at its prior sd squared.
    def basis(candidate: SurrogateCandidate) -> list[float]:
        values = [
            (candidate.features.get(f, 0.0) - min(c.features.get(f, 0.0) for c in candidates)) / scales[f]
            for f in feature_names
        ]
        pairs = [
            values[i] * values[j] / lengthscale
            for i in range(len(values))
            for j in range(i + 1, len(values))
        ]
        return [0.5, *[0.5 * v for v in values], *pairs]

    bases = {c.name: basis(c) for c in candidates}

    def kernel(a: SurrogateCandidate, b: SurrogateCandidate) -> float:
        phi_a, phi_b = bases[a.name], bases[b.name]
        dot = sum(x * y for x, y in zip(phi_a, phi_b, strict=True))
        norm_a = math.sqrt(sum(x * x for x in phi_a)) or 1.0
        norm_b = math.sqrt(sum(x * x for x in phi_b)) or 1.0
        return prior_sd[a.name] * prior_sd[b.name] * dot / (norm_a * norm_b)

    posterior_mean = dict(prior_mean)
    posterior_var = {name: sd * sd for name, sd in prior_sd.items()}
    if usable:
        obs_candidates = [by_name[row.name] for row, _ in usable]
        covariance = [
            [kernel(obs_candidates[i], obs_candidates[j]) + (usable[i][1] if i == j else 0.0) for j in range(len(usable))]
            for i in range(len(usable))
        ]
        factor = _cholesky(covariance)
        residuals = [
            row.mean_tps - prior_mean[row.name] for row, _ in usable if row.mean_tps is not None
        ]
        alpha = _solve(factor, residuals)
        for candidate in candidates:
            cross = [kernel(candidate, obs) for obs in obs_candidates]
            posterior_mean[candidate.name] = prior_mean[candidate.name] + sum(
                k * a for k, a in zip(cross, alpha, strict=True)
            )
            solved = _solve(factor, cross)
            posterior_var[candidate.name] = max(
                prior_sd[candidate.name] ** 2 - sum(k * s for k, s in zip(cross, solved, strict=True)),
                0.0,
            )

    if certified_means:
        incumbent = max(certified_means)
    else:
        usable_claims = [
            prior_mean[c.name]
            for c in candidates
            if c.prior_weight > 0.0
            or c.mechanistic_mean_tps is not None
            or c.warm_start_mean_tps is not None
        ]
        incumbent = max(usable_claims) if usable_claims else reported_baseline

    predictions: list[SurrogatePrediction] = []
    ceiling_violations = 0
    for candidate in candidates:
        mean = posterior_mean[candidate.name]
        sd = math.sqrt(posterior_var[candidate.name])
        exceeds = candidate.ceiling_tps is not None and mean > candidate.ceiling_tps
        ceiling_violations += int(exceeds)
        # Acquisition may not chase a mean physics forbids; the
        # posterior itself stays uncapped above so the impossible
        # rate remains visible as probe evidence.
        chase_mean = min(mean, candidate.ceiling_tps) if candidate.ceiling_tps is not None else mean
        score = (
            _expected_improvement(chase_mean, sd, incumbent)
            if acquisition == "ei"
            else max(chase_mean + ucb_beta * sd - incumbent, 0.0)
        )
        predictions.append(
            SurrogatePrediction(
                name=candidate.name,
                prior_mean_tps=prior_mean[candidate.name],
                prior_sd_tps=prior_sd[candidate.name],
                posterior_mean_tps=mean,
                posterior_sd_tps=sd,
                acquisition=score,
                acquisition_per_cost=score / candidate.probe_cost_s,
                probe_cost_s=candidate.probe_cost_s,
                measured=candidate.name in measured,
                certified_observations=certified_counts[candidate.name],
                provisional_observations=provisional_counts[candidate.name],
                mechanistic_mean_tps=candidate.mechanistic_mean_tps,
                warm_start_mean_tps=candidate.warm_start_mean_tps,
                ceiling_tps=candidate.ceiling_tps,
                prior_capped_at_ceiling=prior_capped[candidate.name],
                exceeds_ceiling=exceeds,
            )
        )
    if ceiling_violations:
        notes.append(
            f"{ceiling_violations} posterior mean(s) above the roofline ceiling: "
            "impossible rate flagged, not clipped; check the probe, not the candidate"
        )
    predictions.sort(key=lambda p: (-p.acquisition_per_cost, -p.posterior_mean_tps, p.name))

    recommended = next(
        (p.name for p in predictions if not (exclude_measured and p.measured)),
        None,
    )
    return SurrogateRanking(
        acquisition=acquisition,
        baseline_tps=reported_baseline,
        incumbent_tps=incumbent,
        predictions=predictions,
        recommended=recommended,
        certified_used=certified_used,
        provisional_discounted=provisional_discounted,
        provisional_excluded=provisional_excluded,
        unmeasured_ignored=unmeasured_ignored,
        mechanistic_used=mechanistic_used,
        warm_start_used=warm_start_used,
        ceiling_violations=ceiling_violations,
        notes=notes,
    )


def recommend_next(
    candidates: Sequence[SurrogateCandidate],
    observations: Sequence[SurrogateObservation] = (),
    *,
    baseline_tps: float | None = None,
    acquisition: Literal["ei", "ucb"] = "ei",
    ucb_beta: float = 2.0,
    default_prior_sd_tps: float = DEFAULT_PRIOR_SD_TPS,
    default_noise_sd_tps: float = DEFAULT_NOISE_SD_TPS,
    lengthscale: float = 1.0,
    provisional_weight: float = DEFAULT_PROVISIONAL_WEIGHT,
    exclude_measured: bool = True,
) -> SurrogatePrediction | None:
    """The single next probe to run, or ``None`` when all are measured.

    Thin convenience over :func:`rank_candidates` for the sweep loop;
    keyword arguments pass through unchanged.
    """
    ranking = rank_candidates(
        candidates,
        observations,
        baseline_tps=baseline_tps,
        acquisition=acquisition,
        ucb_beta=ucb_beta,
        default_prior_sd_tps=default_prior_sd_tps,
        default_noise_sd_tps=default_noise_sd_tps,
        lengthscale=lengthscale,
        provisional_weight=provisional_weight,
        exclude_measured=exclude_measured,
    )
    if ranking.recommended is None:
        return None
    return next(p for p in ranking.predictions if p.name == ranking.recommended)
