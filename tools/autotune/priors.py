"""Mechanistic mean, warm-start pooling, and certification advice.

The Bayesian design (``docs/bayesian-autotune-design.md``) stacks three
prior layers of decreasing trust — mechanistic physics, our own
certified rows, collective folklore — and insists the surrogate must
not decide certification until selection honesty and validation are
in the loop. This module implements the first two layers as pure
seams feeding ``surrogate.rank_candidates``, plus the two reporting
seams that keep the third boundary honest:

- :func:`mechanistic_mean` turns a roofline ceiling
  (``estimate.decode_ceiling``) and a *caller-stated* efficiency into
  a prior mean/sd. Efficiency is never invented here: it is the
  caller's calibrated claim (e.g. from certified rows on the same
  box), its sd is a required argument, and an efficiency above 1 is
  refused outright — a mean above the ceiling is impossible, not a
  strong opinion.
- :func:`warm_start_prior` is hierarchical partial pooling in work
  clothes. Donors are previously measured rows; what pools is the
  dimensionless *efficiency* ``tps / ceiling_tps`` on a log scale,
  never raw tps, so a donor model twice the target's size does not
  drag the target's prior toward its own absolute figure, and
  cross-box pooling (different memory architecture, different
  treatment) is excluded by default and only discounted-in when the
  caller explicitly allows it. Similarity (arch family, quant,
  backend) and certification state scale each donor's weight;
  between-donor heterogeneity is estimated from the donors
  themselves with a floor, so identical donors cannot claim
  certainty; and the pooled mean shrinks toward a population centre
  (caller-supplied ``global_efficiency``, else the donors' own
  unweighted mean) with a stated pseudo-count. No usable donor
  returns ``None`` — the caller keeps its baseline, nothing is
  fabricated. A donor above its own ceiling is an impossible rate:
  excluded and counted, as in ``estimate.classify``.
- :func:`validate_surrogate_loo` is the falsifier the surrogate has
  to pass before its advice means anything: leave-one-out predictive
  coverage and standardised residuals over certified rows, with an
  explicit baseline so the held-out row cannot leak into its own
  prediction through the scale. Below ``min_n`` the verdict is
  ``insufficient-data``, never "validated"; the thresholds are
  stated heuristics, and LOO on one sweep's correlated candidates is
  not hardware validation.
- :func:`certification_advice` is reporting only, by construction.
  The certified winner comes solely from the existing depth-confirm
  seam (``depth_record.certified_winner``); the surrogate and the
  multi-objective scoring may *agree or disagree* with it, and a
  disagreement recommends re-probing finalists — it cannot upgrade
  a provisional record, demote a certified one, or name a winner.
  ``decides_certification``/``can_upgrade``/``can_demote`` are
  literal ``False`` in every return, and the tests falsify each
  direction. Letting any of this decide certification remains a
  separate, hardware-validated decision.

Pure logic: no probing, no fetching, no persistence. Callers supply
ceilings, efficiencies, donor rows and records, and act (or not) on
the advice. Stubs in tests are built from the shapes these seams
already carry (depth-confirm records, captured depth-probe figures),
never from assumed hardware output.
"""

from __future__ import annotations

import math
import statistics
from collections.abc import Mapping, Sequence
from dataclasses import dataclass, field
from typing import Any, Literal

from tools.autotune.depth_record import DepthRecordError, certified_winner, validate_depth_record
from tools.autotune.estimate import RowReading, decode_ceiling
from tools.autotune.models import SurrogateCandidate, SurrogateObservation, SurrogateRanking
from tools.autotune.multi_objective import MultiObjectiveResult
from tools.autotune.surrogate import DEFAULT_PROVISIONAL_WEIGHT, rank_candidates

#: Similarity discounts for warm-start donors, mirroring the coarse,
#: provenance-stated factors in ``recipe_prior``. They order donors;
#: they do not calibrate belief.
_ARCH_MISMATCH = 0.25
_QUANT_MISMATCH = 0.6
_BACKEND_MISMATCH = 0.4
_CROSS_BOX = 0.25

#: Heterogeneity floor (log-efficiency sd, ~5%): even identical donors
#: disagree with the next model by at least this much.
_MIN_HETEROGENEITY_SD = 0.05
#: Cap on estimated heterogeneity, so a wild donor set widens the
#: prior instead of producing an absurd sd.
_MAX_HETEROGENEITY_SD = 1.0
#: Relative sd assumed for a donor row carrying no stddev of its own.
_DEFAULT_DONOR_RELATIVE_SD = 0.05
_MIN_DONOR_RELATIVE_SD = 0.01

#: Default shrinkage pseudo-count, in units of one fully-similar
#: certified donor. Two means a single donor moves the pooled mean
#: only a third of the way from the population centre.
DEFAULT_SHRINKAGE_PSEUDO_COUNT = 2.0

#: LOO verdict thresholds (heuristics, stated so they can be argued
#: with): 90% intervals should cover at least 70% of held-out rows
#: and RMS standardised residual should stay within 2.
_LOO_MIN_COVERAGE_90 = 0.7
_LOO_MAX_ABS_MEAN_Z = 0.5
_LOO_MAX_RELATIVE_SD = 0.5  # mean predictive sd / observed: sharpness gate
_LOO_MAX_RMS_Z = 2.0
_Z_90 = 1.6448536269514722


def _positive_finite(label: str, value: float) -> float:
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or value <= 0.0:
        raise ValueError(f"{label} must be a positive finite number, got {value!r}")
    return float(value)


# ---------------------------------------------------------------------------
# Mechanistic mean
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class MechanisticMean:
    """A roofline-derived prior mean: efficiency x ceiling, with its sd."""

    mean_tps: float
    sd_tps: float
    ceiling_tps: float
    efficiency: float
    efficiency_sd: float

    def as_dict(self) -> dict[str, Any]:
        return {
            "mean_tps": self.mean_tps,
            "sd_tps": self.sd_tps,
            "ceiling_tps": self.ceiling_tps,
            "efficiency": self.efficiency,
            "efficiency_sd": self.efficiency_sd,
        }

    def apply(self, candidate: SurrogateCandidate) -> SurrogateCandidate:
        """Return *candidate* carrying this mechanistic layer and ceiling."""
        return candidate.model_copy(
            update={
                "mechanistic_mean_tps": self.mean_tps,
                "mechanistic_sd_tps": self.sd_tps,
                "ceiling_tps": self.ceiling_tps,
            }
        )


def mechanistic_mean(
    ceiling_tps: float,
    efficiency: float,
    *,
    efficiency_sd: float,
) -> MechanisticMean:
    """Prior mean ``efficiency * ceiling_tps`` with sd from *efficiency_sd*.

    Both efficiency figures are the caller's calibrated claim — this
    module invents neither. ``efficiency`` must lie in ``(0, 1]``: a
    mean above the roofline ceiling is impossible and is refused,
    matching ``estimate.classify``. The sd scales with the ceiling
    (``ceiling_tps * efficiency_sd``), so the same efficiency belief
    is wider in tps for a faster candidate.
    """
    ceiling = _positive_finite("ceiling_tps", ceiling_tps)
    eff = _positive_finite("efficiency", efficiency)
    if eff > 1.0:
        raise ValueError(f"efficiency must be <= 1 (mean above ceiling is impossible), got {efficiency!r}")
    eff_sd = _positive_finite("efficiency_sd", efficiency_sd)
    return MechanisticMean(
        mean_tps=ceiling * eff,
        sd_tps=ceiling * eff_sd,
        ceiling_tps=ceiling,
        efficiency=eff,
        efficiency_sd=eff_sd,
    )


def mechanistic_mean_from_reading(
    reading: RowReading,
    bandwidth_bytes_per_s: float,
    efficiency: float,
    *,
    efficiency_sd: float,
) -> MechanisticMean:
    """Mechanistic mean from a row reading and a calibrated bus figure.

    The ceiling comes from ``estimate.decode_ceiling`` (active bytes
    when the caller supplied them, else the whole file — reported in
    that module, never guessed here). Bandwidth likewise is the
    caller's, e.g. ``estimate.calibrate_bandwidth`` over certified
    rows on the same box.
    """
    ceiling = decode_ceiling(reading, bandwidth_bytes_per_s)
    return mechanistic_mean(ceiling.decode_tps_ceiling, efficiency, efficiency_sd=efficiency_sd)


# ---------------------------------------------------------------------------
# Warm-start partial pooling
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class WarmStartTarget:
    """The row being warm-started: identity plus its roofline ceiling."""

    name: str
    box: str
    arch_family: str
    quant: str
    ceiling_tps: float
    backend: str = ""


@dataclass(frozen=True)
class WarmStartDonor:
    """One previously measured row offered as a pooling donor.

    ``ceiling_tps`` is that row's own roofline ceiling; without it the
    row cannot be normalised to an efficiency and is excluded —
    raw tps is never pooled across models or boxes. ``meas_state``
    mirrors the registry: only ``certified`` teaches at full weight.
    """

    name: str
    box: str
    arch_family: str
    quant: str
    tps: float | None
    ceiling_tps: float | None
    meas_state: Literal["certified", "indicative", "provisional"] = "certified"
    stddev_tps: float | None = None
    backend: str = ""


@dataclass(frozen=True)
class DonorContribution:
    """One donor's audited contribution to the pooled prior."""

    name: str
    efficiency: float
    similarity: float
    state_weight: float
    weight: float  # dimensionless pooling weight a_i in (0, 1]
    share: float  # a_i / (sum a + shrinkage pseudo-count)


@dataclass(frozen=True)
class WarmStartPrior:
    """Pooled empirical prior for a target row, with honesty counts."""

    prior_mean_tps: float
    prior_sd_tps: float
    pooled_efficiency: float
    heterogeneity_sd: float  # log-efficiency between-donor sd (floored)
    effective_donors: float
    contributions: tuple[DonorContribution, ...]
    donors_used: int
    donors_discounted: int  # used below full weight (similarity/state)
    donors_excluded: int  # cross-box, self, or unnormalisable
    donors_impossible: int  # efficiency > 1: probe falsifier, excluded
    donors_unmeasured: int
    notes: tuple[str, ...] = ()

    def as_dict(self) -> dict[str, Any]:
        return {
            "prior_mean_tps": self.prior_mean_tps,
            "prior_sd_tps": self.prior_sd_tps,
            "pooled_efficiency": self.pooled_efficiency,
            "heterogeneity_sd": self.heterogeneity_sd,
            "effective_donors": self.effective_donors,
            "contributions": [
                {
                    "name": c.name,
                    "efficiency": c.efficiency,
                    "similarity": c.similarity,
                    "state_weight": c.state_weight,
                    "weight": c.weight,
                    "share": c.share,
                }
                for c in self.contributions
            ],
            "donors_used": self.donors_used,
            "donors_discounted": self.donors_discounted,
            "donors_excluded": self.donors_excluded,
            "donors_impossible": self.donors_impossible,
            "donors_unmeasured": self.donors_unmeasured,
            "notes": list(self.notes),
        }

    def apply(self, candidate: SurrogateCandidate) -> SurrogateCandidate:
        """Return *candidate* carrying this warm-start layer."""
        return candidate.model_copy(
            update={
                "warm_start_mean_tps": self.prior_mean_tps,
                "warm_start_sd_tps": self.prior_sd_tps,
            }
        )


def _similarity(target: WarmStartTarget, donor: WarmStartDonor, *, allow_cross_box: bool) -> float | None:
    """Similarity weight, or None when the donor may not pool at all."""
    if donor.box.lower() != target.box.lower():
        if not allow_cross_box:
            return None
        weight = _CROSS_BOX
    else:
        weight = 1.0
    if donor.arch_family.lower() != target.arch_family.lower():
        weight *= _ARCH_MISMATCH
    if donor.quant.lower() != target.quant.lower():
        weight *= _QUANT_MISMATCH
    if donor.backend and target.backend and donor.backend.lower() != target.backend.lower():
        weight *= _BACKEND_MISMATCH
    return weight


def warm_start_prior(
    target: WarmStartTarget,
    donors: Sequence[WarmStartDonor],
    *,
    allow_cross_box: bool = False,
    provisional_weight: float = DEFAULT_PROVISIONAL_WEIGHT,
    shrinkage_pseudo_count: float = DEFAULT_SHRINKAGE_PSEUDO_COUNT,
    global_efficiency: float | None = None,
) -> WarmStartPrior | None:
    """Pool donor efficiencies into a shrunk prior for *target*.

    Normal-normal partial pooling on log efficiency. Each usable
    donor contributes weight ``a_i = similarity * state_weight /
    (1 + within_var / heterogeneity_var)`` — a donor measured
    precisely relative to how much donors disagree with each other
    counts near its similarity; a noisy one counts less. The pooled
    log efficiency shrinks toward the population centre with
    ``shrinkage_pseudo_count`` pseudo-donors, and the predictive sd
    carries heterogeneity plus mean-estimation uncertainty, so few
    or disagreeing donors widen the prior instead of merely moving
    it. Returns ``None`` when no donor is usable: no prior is
    invented. The target itself among the donors is excluded (a row
    must not warm-start from its own measurement).
    """
    ceiling = _positive_finite("target ceiling_tps", target.ceiling_tps)
    if not target.name.strip() or not target.box.strip():
        raise ValueError("target needs a non-blank name and box")
    if isinstance(provisional_weight, bool) or not 0.0 <= provisional_weight <= 1.0:
        raise ValueError(f"provisional_weight must be in [0, 1], got {provisional_weight!r}")
    if (
        isinstance(shrinkage_pseudo_count, bool)
        or not math.isfinite(shrinkage_pseudo_count)
        or shrinkage_pseudo_count < 0.0
    ):
        raise ValueError(f"shrinkage_pseudo_count must be finite and >= 0, got {shrinkage_pseudo_count!r}")
    centre_log: float | None = None
    if global_efficiency is not None:
        eff = _positive_finite("global_efficiency", global_efficiency)
        if eff > 1.0:
            raise ValueError(f"global_efficiency must be <= 1, got {global_efficiency!r}")
        centre_log = math.log(eff)

    excluded = impossible = unmeasured = 0
    usable: list[tuple[WarmStartDonor, float, float, float]] = []  # donor, log eff, within var, a-pre
    seen_names: set[str] = set()
    for donor in donors:
        if donor.meas_state not in ("certified", "indicative", "provisional"):
            raise ValueError(f"donor {donor.name!r} meas_state must be certified/indicative/provisional")
        if donor.name in seen_names:
            excluded += 1  # same row twice is one measurement, not two
            continue
        seen_names.add(donor.name)
        if donor.name == target.name:
            excluded += 1
            continue
        if donor.tps is None or isinstance(donor.tps, bool) or not math.isfinite(donor.tps) or donor.tps <= 0.0:
            unmeasured += 1
            continue
        if (
            donor.ceiling_tps is None
            or isinstance(donor.ceiling_tps, bool)
            or not math.isfinite(donor.ceiling_tps)
            or donor.ceiling_tps <= 0.0
        ):
            excluded += 1  # unnormalisable: raw tps is never pooled
            continue
        efficiency = donor.tps / donor.ceiling_tps
        if efficiency > 1.0:
            impossible += 1
            continue
        similarity = _similarity(target, donor, allow_cross_box=allow_cross_box)
        if similarity is None:
            excluded += 1
            continue
        state_weight = 1.0 if donor.meas_state == "certified" else provisional_weight
        if state_weight == 0.0:
            excluded += 1
            continue
        if donor.stddev_tps is not None:
            if isinstance(donor.stddev_tps, bool) or not math.isfinite(donor.stddev_tps) or donor.stddev_tps < 0.0:
                raise ValueError(f"donor {donor.name!r} stddev_tps must be finite and >= 0")
            relative_sd = max(donor.stddev_tps / donor.tps, _MIN_DONOR_RELATIVE_SD)
        else:
            relative_sd = _DEFAULT_DONOR_RELATIVE_SD
        usable.append((donor, math.log(efficiency), relative_sd * relative_sd, similarity * state_weight))

    if not usable:
        return None

    # Heterogeneity: weighted dispersion of log efficiencies beyond
    # within-donor noise, floored and capped. One donor cannot
    # estimate it, so the floor is the estimate — stated, not hidden.
    # Weight by similarity/state AND measurement precision: a distant,
    # provisional, noisy donor must not move heterogeneity or (below)
    # the shrinkage centre as if it were a close certified row. The
    # earlier unweighted centre let a donor with share 0.0002 move the
    # pooled prior by 46% (audit 2026-12-20).
    pre_weights = [a / (v + _MIN_HETEROGENEITY_SD**2) for (_, _, v, a) in usable]
    weighted_mean = sum(w * y for w, (_, y, _, _) in zip(pre_weights, usable, strict=True)) / sum(pre_weights)
    dispersion = sum(w * (y - weighted_mean) ** 2 for w, (_, y, _, _) in zip(pre_weights, usable, strict=True)) / sum(
        pre_weights
    )
    mean_within = sum(w * v for w, (_, _, v, _) in zip(pre_weights, usable, strict=True)) / sum(pre_weights)
    heterogeneity_var = min(
        max(dispersion - mean_within, _MIN_HETEROGENEITY_SD**2),
        _MAX_HETEROGENEITY_SD**2,
    )
    heterogeneity_sd = math.sqrt(heterogeneity_var)

    weights = [a / (1.0 + within / heterogeneity_var) for (_, _, within, a) in usable]
    total_weight = sum(weights)
    external_centre = centre_log is not None
    if centre_log is None:
        centre_log = sum(w * y for w, (_, y, _, _) in zip(weights, usable, strict=True)) / total_weight
        centre_note = "shrinkage centre is the donors' weighted mean log efficiency (no external information)"
    else:
        centre_note = "shrinkage centre is the caller-supplied global efficiency"
    pooled_log = (
        sum(w * y for w, (_, y, _, _) in zip(weights, usable, strict=True)) + shrinkage_pseudo_count * centre_log
    ) / (total_weight + shrinkage_pseudo_count)
    pooled_efficiency = min(math.exp(pooled_log), 1.0)

    effective = total_weight * total_weight / sum(w * w for w in weights)
    # Predictive variance: heterogeneity plus pooled-mean uncertainty.
    # Denominator is total weight magnitude, not the scale-invariant
    # effective count: eight donors each weighted 2e-5 are not eight
    # donors. The pseudo-count is information only when the centre is
    # external; shrinking toward the donors' own mean adds none.
    info = total_weight + (shrinkage_pseudo_count if external_centre else 0.0)
    mean_var = heterogeneity_var / max(info, 1e-9)
    predictive_var = heterogeneity_var + mean_var
    prior_mean = ceiling * pooled_efficiency
    prior_sd = prior_mean * math.sqrt(math.expm1(predictive_var))
    prior_sd = max(prior_sd, 0.02 * prior_mean)

    contributions = tuple(
        DonorContribution(
            name=donor.name,
            efficiency=math.exp(y),
            similarity=_similarity(target, donor, allow_cross_box=allow_cross_box) or 0.0,
            state_weight=1.0 if donor.meas_state == "certified" else provisional_weight,
            weight=w,
            share=w / (total_weight + shrinkage_pseudo_count),
        )
        for (donor, y, _, _), w in zip(usable, weights, strict=True)
    )
    discounted = sum(1 for c in contributions if c.similarity < 1.0 or c.state_weight < 1.0)
    notes = [
        "pooled on log efficiency (tps/ceiling), never raw tps",
        centre_note,
        f"shrinkage pseudo-count {shrinkage_pseudo_count} donor(s)",
    ]
    if not allow_cross_box:
        notes.append("cross-box donors excluded (different memory architecture is a different treatment)")
    if impossible:
        notes.append(f"{impossible} donor(s) above their own ceiling excluded as impossible rates")
    if unmeasured:
        notes.append(f"{unmeasured} unmeasured donor(s) ignored, never read as zero")
    return WarmStartPrior(
        prior_mean_tps=prior_mean,
        prior_sd_tps=prior_sd,
        pooled_efficiency=pooled_efficiency,
        heterogeneity_sd=heterogeneity_sd,
        effective_donors=effective,
        contributions=contributions,
        donors_used=len(usable),
        donors_discounted=discounted,
        donors_excluded=excluded,
        donors_impossible=impossible,
        donors_unmeasured=unmeasured,
        notes=tuple(notes),
    )


# ---------------------------------------------------------------------------
# Surrogate validation (leave-one-out falsifier)
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class LooRow:
    """One held-out certified row and what the surrogate predicted."""

    name: str
    observed_tps: float
    predicted_mean_tps: float
    predicted_sd_tps: float
    z: float
    covered_90: bool
    #: Grouped-LOO key the row was held out under ("" = name-only legacy).
    group: str = ""


@dataclass(frozen=True)
class SurrogateValidation:
    """LOO calibration report; ``insufficient-data`` is not validation."""

    verdict: Literal["insufficient-data", "consistent", "miscalibrated"]
    n: int
    min_n: int
    coverage_90: float | None
    mean_abs_pct_error: float | None
    rms_z: float | None
    mean_z: float | None = None
    mean_relative_sd: float | None = None
    mean_log_score: float | None = None
    rows: tuple[LooRow, ...] = ()
    provisional_excluded: int = 0
    unmeasured_ignored: int = 0
    notes: tuple[str, ...] = ()

    def as_dict(self) -> dict[str, Any]:
        return {
            "verdict": self.verdict,
            "n": self.n,
            "min_n": self.min_n,
            "coverage_90": self.coverage_90,
            "mean_abs_pct_error": self.mean_abs_pct_error,
            "rms_z": self.rms_z,
            "mean_z": self.mean_z,
            "mean_relative_sd": self.mean_relative_sd,
            "mean_log_score": self.mean_log_score,
            "rows": [
                {
                    "name": r.name,
                    "group": r.group,
                    "observed_tps": r.observed_tps,
                    "predicted_mean_tps": r.predicted_mean_tps,
                    "predicted_sd_tps": r.predicted_sd_tps,
                    "z": r.z,
                    "covered_90": r.covered_90,
                }
                for r in self.rows
            ],
            "provisional_excluded": self.provisional_excluded,
            "unmeasured_ignored": self.unmeasured_ignored,
            "notes": list(self.notes),
        }


def validate_surrogate_loo(
    candidates: Sequence[SurrogateCandidate],
    observations: Sequence[SurrogateObservation],
    *,
    baseline_tps: float,
    min_n: int = 8,
    provisional_weight: float = DEFAULT_PROVISIONAL_WEIGHT,
) -> SurrogateValidation:
    """Leave-one-out predictive check over the certified observations.

    ``baseline_tps`` is required and explicit: deriving it from the
    certified rows (``rank_candidates``' fallback) would leak each
    held-out row into its own prediction's scale. Only certified,
    measured rows are held out; provisional rows still teach the
    remaining fit at their discounted weight but are never scored,
    and unmeasured rows are ignored, never zero. Holdout is grouped
    where the observation carries a group key (box, model, depth --
    the preregistered unit): every observation sharing the group, and
    every twin sharing the candidate name, leaves the fit, so a
    same-group config cannot teach the held-out answer. Rows without
    a group fall back to name-only holdout and say so in their row.
    The verdict is a
    stated heuristic screen — coverage of the 90% interval and RMS
    standardised residual — not a calibration proof, and candidates
    from one sweep are correlated, so even ``consistent`` is not
    hardware validation and does not license certification use.
    """
    _positive_finite("baseline_tps", baseline_tps)
    if isinstance(min_n, bool) or not isinstance(min_n, int) or min_n < 1:
        raise ValueError("min_n must be a positive integer")
    rows: list[LooRow] = []
    provisional_excluded = 0
    unmeasured_ignored = 0
    held_out: list[int] = []
    seen_keys: set[str] = set()
    for index, row in enumerate(observations):
        if row.mean_tps is None or not math.isfinite(row.mean_tps) or row.mean_tps <= 0.0:
            unmeasured_ignored += 1
        elif not row.certified:
            provisional_excluded += 1
        else:
            # One scored row per group (or per candidate name when no
            # group was recorded); twins are held out with it below.
            key = row.group_key or f"name:{row.name}"
            if key not in seen_keys:
                seen_keys.add(key)
                held_out.append(index)
    for index in held_out:
        row = observations[index]
        assert row.mean_tps is not None
        # Hold out EVERY observation of this group and candidate: a
        # provisional or certified twin left in would teach the answer.
        rest = [
            obs
            for obs in observations
            if obs.name != row.name and not (row.group_key and obs.group_key == row.group_key)
        ]
        ranking = rank_candidates(
            candidates,
            rest,
            baseline_tps=baseline_tps,
            provisional_weight=provisional_weight,
            exclude_measured=False,
        )
        prediction = next(p for p in ranking.predictions if p.name == row.name)
        # Predictive sd includes the probe's own noise: the held-out
        # figure is a measurement, not the latent mean.
        noise_sd = row.stddev_tps if row.stddev_tps is not None else 0.0
        predictive_sd = math.sqrt(prediction.posterior_sd_tps**2 + noise_sd**2)
        predictive_sd = max(predictive_sd, 1e-9)
        z = (row.mean_tps - prediction.posterior_mean_tps) / predictive_sd
        rows.append(
            LooRow(
                name=row.name,
                observed_tps=row.mean_tps,
                predicted_mean_tps=prediction.posterior_mean_tps,
                predicted_sd_tps=predictive_sd,
                z=z,
                covered_90=abs(z) <= _Z_90,
                group=row.group_key,
            )
        )
    notes = [
        "grouped leave-one-out (box, model, depth) where recorded; name-only otherwise",
        "leave-one-out over certified rows only; provisional rows teach but are not scored",
        "explicit baseline: held-out rows cannot leak into their own scale",
        "heuristic screen, not a calibration proof or hardware validation",
    ]

    def _metrics() -> dict[str, float | None]:
        if not rows:
            return {"mean_z": None, "mean_relative_sd": None, "mean_log_score": None}
        return {
            "mean_z": statistics.fmean(r.z for r in rows),
            "mean_relative_sd": statistics.fmean(r.predicted_sd_tps / r.observed_tps for r in rows),
            "mean_log_score": statistics.fmean(
                -0.5 * r.z * r.z - math.log(r.predicted_sd_tps) - 0.5 * math.log(2.0 * math.pi) for r in rows
            ),
        }

    if len(rows) < min_n:
        return SurrogateValidation(
            verdict="insufficient-data",
            n=len(rows),
            min_n=min_n,
            coverage_90=(sum(r.covered_90 for r in rows) / len(rows)) if rows else None,
            mean_abs_pct_error=(
                statistics.fmean(abs(r.observed_tps - r.predicted_mean_tps) * 100.0 / r.observed_tps for r in rows)
                if rows
                else None
            ),
            rms_z=math.sqrt(statistics.fmean(r.z * r.z for r in rows)) if rows else None,
            rows=tuple(rows),
            provisional_excluded=provisional_excluded,
            unmeasured_ignored=unmeasured_ignored,
            notes=tuple([*notes, f"{len(rows)} certified row(s) below min_n={min_n}; surrogate is unvalidated"]),
            **_metrics(),  # type: ignore[arg-type]
        )
    coverage = sum(r.covered_90 for r in rows) / len(rows)
    rms_z = math.sqrt(statistics.fmean(r.z * r.z for r in rows))
    metrics = _metrics()
    # Coverage alone is sharpness-blind: an sd of 1000 covers everything
    # and validates nothing. Gate bias and relative width too.
    consistent = (
        coverage >= _LOO_MIN_COVERAGE_90
        and rms_z <= _LOO_MAX_RMS_Z
        and abs(metrics["mean_z"] or 0.0) <= _LOO_MAX_ABS_MEAN_Z
        and (metrics["mean_relative_sd"] or 0.0) <= _LOO_MAX_RELATIVE_SD
    )
    return SurrogateValidation(
        verdict="consistent" if consistent else "miscalibrated",
        n=len(rows),
        min_n=min_n,
        coverage_90=coverage,
        mean_abs_pct_error=statistics.fmean(
            abs(r.observed_tps - r.predicted_mean_tps) * 100.0 / r.observed_tps for r in rows
        ),
        rms_z=rms_z,
        rows=tuple(rows),
        provisional_excluded=provisional_excluded,
        unmeasured_ignored=unmeasured_ignored,
        notes=tuple(notes),
        **metrics,  # type: ignore[arg-type]
    )


# ---------------------------------------------------------------------------
# Certification advice (reporting only)
# ---------------------------------------------------------------------------


@dataclass(frozen=True)
class CertificationAdvice:
    """Agreement report between certification and the advisory layers.

    Every field that could be mistaken for authority is literal:
    ``decides_certification``, ``can_upgrade`` and ``can_demote`` are
    always ``False``. The only winner named is the depth-confirm
    record's own certified winner, via the existing gate.
    """

    record_status: Literal["certified", "provisional", "invalid"]
    certified_winner: str | None
    surrogate_pick: str | None
    surrogate_agrees: bool | None
    scoring_winners_by_depth: dict[int, str | None] = field(default_factory=dict)
    scoring_agrees: bool | None = None
    validation_verdict: str | None = None
    disagreement_reasons: tuple[str, ...] = ()
    recommended_action: Literal["none", "reprobe-finalists", "collect-validation", "fix-record"] = "none"
    decides_certification: Literal[False] = False
    can_upgrade: Literal[False] = False
    can_demote: Literal[False] = False
    notes: tuple[str, ...] = ()

    def as_dict(self) -> dict[str, Any]:
        return {
            "record_status": self.record_status,
            "certified_winner": self.certified_winner,
            "surrogate_pick": self.surrogate_pick,
            "surrogate_agrees": self.surrogate_agrees,
            "scoring_winners_by_depth": {str(d): w for d, w in self.scoring_winners_by_depth.items()},
            "scoring_agrees": self.scoring_agrees,
            "validation_verdict": self.validation_verdict,
            "disagreement_reasons": list(self.disagreement_reasons),
            "recommended_action": self.recommended_action,
            "decides_certification": self.decides_certification,
            "can_upgrade": self.can_upgrade,
            "can_demote": self.can_demote,
            "notes": list(self.notes),
        }


def certification_advice(
    record: Mapping[str, Any],
    *,
    ranking: SurrogateRanking | None = None,
    scoring: MultiObjectiveResult | None = None,
    validation: SurrogateValidation | None = None,
) -> CertificationAdvice:
    """Report whether surrogate/scoring agree with the certified record.

    The record is judged by the existing ``depth_record`` gate and
    nothing else: a provisional record stays provisional however
    strongly the surrogate prefers a finalist, and a certified
    record keeps its winner however strongly the surrogate or the
    multi-objective scoring disagree — disagreement only recommends
    re-probing the finalists interleaved (the selection-honesty
    step), never a different winner. An unvalidated or miscalibrated
    surrogate (``validation``) is named as such and its agreement
    carries no weight. This is the bounded form of
    "certification-deciding" that is safe before hardware
    validation: the deciding stays with measured depth confirmation.
    """
    notes = [
        "advisory only: certification is decided by measured depth confirmation, not the surrogate",
        "surrogate/scoring agreement cannot upgrade a provisional record or demote a certified one",
    ]
    try:
        checked = validate_depth_record(record)
    except DepthRecordError as exc:
        return CertificationAdvice(
            record_status="invalid",
            certified_winner=None,
            surrogate_pick=None,
            surrogate_agrees=None,
            validation_verdict=validation.verdict if validation else None,
            disagreement_reasons=(f"depth record invalid: {exc}",),
            recommended_action="fix-record",
            notes=tuple(notes),
        )
    status: Literal["certified", "provisional"] = checked["status"]
    winner = certified_winner(checked)

    surrogate_pick: str | None = None
    if ranking is not None and ranking.predictions:
        surrogate_pick = (
            ranking.recommended or max(ranking.predictions, key=lambda p: (p.posterior_mean_tps, p.name)).name
        )
    surrogate_agrees: bool | None = None
    reasons: list[str] = []
    if surrogate_pick is not None and winner is not None:
        surrogate_agrees = surrogate_pick == winner
        if not surrogate_agrees:
            reasons.append(
                f"surrogate prefers {surrogate_pick!r} over certified winner {winner!r}; "
                "winner unchanged, re-probe finalists interleaved before acting on either"
            )
    elif surrogate_pick is not None and status == "provisional":
        reasons.append(
            f"surrogate prefers {surrogate_pick!r} but the record is provisional "
            f"({'; '.join(checked['provisional_reasons'])}); advice cannot upgrade it"
        )

    scoring_winners: dict[int, str | None] = {}
    scoring_agrees: bool | None = None
    if scoring is not None:
        scoring_winners = dict(scoring.winners_by_depth)
        if winner is not None:
            named = {w for w in scoring_winners.values() if w is not None}
            scoring_agrees = named == {winner} and not scoring.depth_disagreement
            if not scoring_agrees:
                reasons.append(
                    f"multi-objective scoring winners {scoring_winners} do not unanimously "
                    f"match certified winner {winner!r}; winner unchanged"
                )
        elif status == "provisional" and any(w is not None for w in scoring_winners.values()):
            reasons.append("scoring names a winner but the record is provisional; advice cannot upgrade it")

    validation_verdict = validation.verdict if validation else None
    if ranking is not None and validation_verdict != "consistent":
        notes.append(
            f"surrogate validation is {validation_verdict or 'not supplied'}; "
            "its agreement carries no weight until LOO-consistent on certified rows"
        )

    if reasons and status == "certified":
        action: Literal["none", "reprobe-finalists", "collect-validation", "fix-record"] = "reprobe-finalists"
    elif ranking is not None and validation_verdict in (None, "insufficient-data"):
        action = "collect-validation"
    else:
        action = "none"
    return CertificationAdvice(
        record_status=status,
        certified_winner=winner,
        surrogate_pick=surrogate_pick,
        surrogate_agrees=surrogate_agrees,
        scoring_winners_by_depth=scoring_winners,
        scoring_agrees=scoring_agrees,
        validation_verdict=validation_verdict,
        disagreement_reasons=tuple(reasons),
        recommended_action=action,
        notes=tuple(notes),
    )
