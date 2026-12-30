"""Strict Pydantic v2 boundary models for the autotune subsystem."""

from __future__ import annotations

from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator


def _reject_bool_int(value: Any) -> Any:
    """Reject booleans where an integer is required."""
    if isinstance(value, bool):
        raise ValueError("boolean values are not valid integers")
    return value


def _reject_bool_float(value: Any) -> Any:
    """Reject booleans where a float is required."""
    if isinstance(value, bool):
        raise ValueError("boolean values are not valid floats")
    return value


class ClockSampleStats(BaseModel):
    """Summary clock/temperature statistics parsed from nvidia-smi CSV samples."""

    model_config = ConfigDict(extra="forbid")

    drift_pct: int = Field(ge=0)
    pct_of_max: int = Field(ge=0)
    temp_med_c: int = Field(ge=0)
    sm_med_mhz: int = Field(ge=0)

    @field_validator("drift_pct", "pct_of_max", "temp_med_c", "sm_med_mhz", mode="before")
    @classmethod
    def _no_bool(cls, value: Any) -> Any:
        return _reject_bool_int(value)


class ClampEvidenceResult(BaseModel):
    """Hardware clamp evidence extracted from in-load low-clock samples."""

    model_config = ConfigDict(extra="forbid")

    clamped: bool
    sample_count: int = Field(ge=0)
    #: Below-floor samples seen, and how many of them carried the card's own cap bit (v230).
    #: The pair is what makes "3 of 138" sayable instead of a bare verdict.
    low_clock_samples: int = Field(default=0, ge=0)
    clamped_samples: int = Field(default=0, ge=0)
    low_clock_power_median_w: float | None = Field(default=None, ge=0.0)

    @field_validator("sample_count", "low_clock_samples", "clamped_samples", mode="before")
    @classmethod
    def _no_bool_int(cls, value: Any) -> Any:
        return _reject_bool_int(value)

    @field_validator("low_clock_power_median_w", mode="before")
    @classmethod
    def _no_bool_float(cls, value: Any) -> Any:
        if value is None:
            return None
        return _reject_bool_float(value)


class ClockVerdictResult(BaseModel):
    """Clock gate verdict combining SM drift, floor %, clamp evidence, and memory-bus trend."""

    model_config = ConfigDict(extra="forbid")

    verdict: Literal["ok", "floor", "trend", "unknown"]


class SampleSpreadResult(BaseModel):
    """Full and 1-low/1-high trimmed spread percentages over multi-sample probes."""

    model_config = ConfigDict(extra="forbid")

    full_pct: float = Field(ge=0.0)
    trimmed_pct: float = Field(ge=0.0)

    @field_validator("full_pct", "trimmed_pct", mode="before")
    @classmethod
    def _no_bool(cls, value: Any) -> Any:
        return _reject_bool_float(value)


class MeasurementVerdictResult(BaseModel):
    """Row certification gate verdict and operator-facing contention reason."""

    model_config = ConfigDict(extra="forbid")

    verdict: Literal["certified", "indicative", "refuse"]
    reason: str = ""


class FailureClassificationResult(BaseModel):
    """Failure log classification token and operator explanation."""

    model_config = ConfigDict(extra="forbid")

    classification: str = Field(min_length=1)
    label: str = Field(min_length=1)


class SizingPlan(BaseModel):
    """Host-profile-aware batch/ubatch candidate lists for Phase 1 and Phase 2."""

    model_config = ConfigDict(extra="forbid")

    combos: list[str]
    anchors: list[str]


class HttpProbeMetrics(BaseModel):
    """Metrics extracted from one bench completion request and `/props` query."""

    model_config = ConfigDict(extra="forbid")

    decode_tps: float = Field(ge=0.0)
    prefill_tps: float = Field(ge=0.0)
    fail_type: str = ""
    delivered_tokens: int = Field(ge=0)
    prompt_tokens: int = Field(ge=0)
    elapsed_ms: int = Field(ge=0)
    served_ctx: int | None = Field(default=None, ge=1)

    @field_validator("delivered_tokens", "prompt_tokens", "elapsed_ms", "served_ctx", mode="before")
    @classmethod
    def _no_bool_int(cls, value: Any) -> Any:
        if value is None:
            return None
        return _reject_bool_int(value)

    @field_validator("decode_tps", "prefill_tps", mode="before")
    @classmethod
    def _no_bool_float(cls, value: Any) -> Any:
        return _reject_bool_float(value)


class ConfirmationCandidateResult(BaseModel):
    """One finalist's interleaved re-measurement record in top-k confirmation.

    ``median_tps`` is ``None`` when every probe failed: unmeasured is a
    distinct state from zero performance, and the two must never merge.
    """

    model_config = ConfigDict(extra="forbid")

    name: str = Field(min_length=1)
    samples: list[float]
    failures: int = Field(ge=0)
    median_tps: float | None = Field(default=None, gt=0.0)
    mean_tps: float | None = Field(default=None, gt=0.0)
    stddev_tps: float | None = Field(default=None, ge=0.0)
    trimmed_spread_pct: float | None = Field(default=None, ge=0.0)
    depth: int = Field(default=0, ge=0)

    @field_validator("failures", "depth", mode="before")
    @classmethod
    def _no_bool_int(cls, value: Any) -> Any:
        return _reject_bool_int(value)

    @field_validator("median_tps", "mean_tps", "stddev_tps", "trimmed_spread_pct", mode="before")
    @classmethod
    def _no_bool_float(cls, value: Any) -> Any:
        if value is None:
            return None
        return _reject_bool_float(value)


class ConfirmationResult(BaseModel):
    """Top-k confirmation outcome: winner, runner-up, and margin honesty.

    ``margin_pct`` is the winner's lead over the runner-up as a percentage
    of the runner-up median, ``None`` when fewer than two candidates
    measured. ``margin_exceeds_noise`` is a heuristic screen against the
    observed trimmed spreads, not a significance test.
    """

    model_config = ConfigDict(extra="forbid")

    winner: str | None = None
    runner_up: str | None = None
    margin_pct: float | None = Field(default=None, ge=0.0)
    margin_exceeds_noise: bool
    depth: int = Field(default=0, ge=0)
    rounds: int = Field(ge=1)
    probe_order: list[str]
    candidates: list[ConfirmationCandidateResult]

    @field_validator("rounds", "depth", mode="before")
    @classmethod
    def _no_bool_int(cls, value: Any) -> Any:
        return _reject_bool_int(value)

    @field_validator("margin_pct", mode="before")
    @classmethod
    def _no_bool_float(cls, value: Any) -> Any:
        if value is None:
            return None
        return _reject_bool_float(value)


class TtftStreamResult(BaseModel):
    """Streaming TTFT measurement requiring at least one content or reasoning token."""

    model_config = ConfigDict(extra="forbid")

    ttft_ms: int = Field(ge=0)
    token_count: int = Field(ge=1)
    bytes_read: int = Field(ge=0)

    @field_validator("ttft_ms", "token_count", "bytes_read", mode="before")
    @classmethod
    def _no_bool_int(cls, value: Any) -> Any:
        return _reject_bool_int(value)


class RecipeRequest(BaseModel):
    """The recipe identity the caller asked an external source for."""

    model_config = ConfigDict(extra="forbid")

    model: str = Field(min_length=1)
    hardware: str = Field(min_length=1)
    os: str = Field(min_length=1)
    backend: str = Field(min_length=1)
    memory_gb: int = Field(ge=1)
    precision: str = Field(min_length=1)
    variant: str = Field(min_length=1)

    @field_validator("memory_gb", mode="before")
    @classmethod
    def _no_bool_int(cls, value: Any) -> Any:
        return _reject_bool_int(value)


class RecipeRecord(BaseModel):
    """One external recipe as actually rendered/parsed, with provenance.

    ``source_url`` and ``retrieved`` are mandatory: an external prior
    without provenance cannot be audited or retired, so it is not admitted.
    Flags and measured figures are carried as claims, never as truth.
    """

    model_config = ConfigDict(extra="forbid")

    recipe_id: str = Field(min_length=1)
    model: str = Field(min_length=1)
    hardware: str = Field(min_length=1)
    os: str = Field(min_length=1)
    backend: str = Field(min_length=1)
    backend_version: str = ""
    memory_gb: int = Field(ge=1)
    precision: str = Field(min_length=1)
    variant: str = Field(min_length=1)
    flags: dict[str, str] = Field(default_factory=dict)
    source_url: str = Field(min_length=1)
    retrieved: str = Field(min_length=1)

    @field_validator("memory_gb", mode="before")
    @classmethod
    def _no_bool_int(cls, value: Any) -> Any:
        return _reject_bool_int(value)


class RecipePriorAssessment(BaseModel):
    """Identity validation and similarity weight for an external recipe prior."""

    model_config = ConfigDict(extra="forbid")

    usable: bool
    similarity_weight: float = Field(ge=0.0, le=1.0)
    mismatches: list[str]
    reason: str = Field(min_length=1)

    @field_validator("similarity_weight", mode="before")
    @classmethod
    def _no_bool_float(cls, value: Any) -> Any:
        return _reject_bool_float(value)


class SurrogateCandidate(BaseModel):
    """One flag combination the Bayesian surrogate may recommend probing.

    ``features`` is the numeric flag vector (0/1 for switches, log-scaled
    values for sizes such as batch/ubatch). ``prior_mean_tps`` is an
    external claim — typically a recipe figure — and ``prior_weight`` is
    the similarity weight from :func:`assess_recipe_prior`: weight 0 (a
    model mismatch) means the claim contributes nothing at all.
    ``probe_cost_s`` is the expected wall-clock cost of one probe, so
    acquisition can be ranked per second spent, not per probe.

    Two further prior layers may be supplied, each precision-combined
    with the baseline/recipe prior in ``surrogate.rank_candidates`` and
    reported separately so provenance never blurs: the mechanistic
    layer (``mechanistic_mean_tps``/``mechanistic_sd_tps``, normally a
    caller-stated efficiency times the roofline ``ceiling_tps``) and
    the empirical warm-start layer (``warm_start_mean_tps``/
    ``warm_start_sd_tps``, pooled from certified rows by
    ``priors.warm_start_prior``). ``ceiling_tps`` alone is a hard bound
    on the prior mean and on the mean acquisition may chase; a
    posterior above it is flagged, never clipped away, because an
    impossible rate is evidence about the probe, not the candidate.
    """

    model_config = ConfigDict(extra="forbid")

    name: str = Field(min_length=1)
    features: dict[str, float] = Field(default_factory=dict)
    prior_mean_tps: float | None = Field(default=None, gt=0.0, allow_inf_nan=False)
    prior_weight: float = Field(default=0.0, ge=0.0, le=1.0, allow_inf_nan=False)
    prior_sd_tps: float | None = Field(default=None, gt=0.0, allow_inf_nan=False)
    mechanistic_mean_tps: float | None = Field(default=None, gt=0.0, allow_inf_nan=False)
    mechanistic_sd_tps: float | None = Field(default=None, gt=0.0, allow_inf_nan=False)
    warm_start_mean_tps: float | None = Field(default=None, gt=0.0, allow_inf_nan=False)
    warm_start_sd_tps: float | None = Field(default=None, gt=0.0, allow_inf_nan=False)
    ceiling_tps: float | None = Field(default=None, gt=0.0, allow_inf_nan=False)
    probe_cost_s: float = Field(default=1.0, gt=0.0, allow_inf_nan=False)

    @field_validator(
        "prior_mean_tps",
        "prior_weight",
        "prior_sd_tps",
        "mechanistic_mean_tps",
        "mechanistic_sd_tps",
        "warm_start_mean_tps",
        "warm_start_sd_tps",
        "ceiling_tps",
        "probe_cost_s",
        mode="before",
    )
    @classmethod
    def _no_bool_float(cls, value: Any) -> Any:
        if value is None:
            return None
        return _reject_bool_float(value)

    @field_validator("features", mode="before")
    @classmethod
    def _no_bool_features(cls, value: Any) -> Any:
        if isinstance(value, dict):
            for feature_value in value.values():
                _reject_bool_float(feature_value)
        return value


class SurrogateObservation(BaseModel):
    """One measured (or failed) probe row offered to the surrogate.

    ``mean_tps`` is ``None`` — or a non-positive/NaN sentinel from a
    failed probe — for unmeasured: the seam ignores such rows and counts
    them, it never reads them as zero performance. ``certified`` rows
    (depth confirmation passed) enter at full weight; provisional rows
    are discounted by inflating their noise variance, or excluded when
    the caller sets the provisional weight to zero.
    """

    model_config = ConfigDict(extra="forbid")

    name: str = Field(min_length=1)
    mean_tps: float | None = None
    stddev_tps: float | None = Field(default=None, ge=0.0, allow_inf_nan=False)
    certified: bool = False
    #: Preregistration provenance (2026-12-30): box, prompt depth and
    #: engine build, plus the explicit group key.  Empty/None means
    #: unrecorded -- never defaulted into existence, so readiness counts
    #: see the gap.  ``group`` is (box, model identity, depth); when it
    #: is not supplied it is derived only from a known box AND depth.
    box: str = ""
    depth: int | None = Field(default=None, ge=0)
    engine_build: str = ""
    group: str = ""

    @field_validator("mean_tps", "stddev_tps", mode="before")
    @classmethod
    def _no_bool_float(cls, value: Any) -> Any:
        if value is None:
            return None
        return _reject_bool_float(value)

    @field_validator("depth", mode="before")
    @classmethod
    def _no_bool_depth(cls, value: Any) -> Any:
        if value is None:
            return None
        return _reject_bool_int(value)

    @property
    def group_key(self) -> str:
        """Grouped-LOO key, or "" when box/depth were not recorded."""
        if self.group:
            return self.group
        if self.box and self.depth is not None:
            return f"{self.box}|{self.name}|depth={self.depth}"
        return ""


class SurrogatePrediction(BaseModel):
    """Prior and posterior for one candidate, with its acquisition score."""

    model_config = ConfigDict(extra="forbid")

    name: str = Field(min_length=1)
    prior_mean_tps: float
    prior_sd_tps: float = Field(ge=0.0)
    posterior_mean_tps: float
    posterior_sd_tps: float = Field(ge=0.0)
    acquisition: float
    acquisition_per_cost: float
    probe_cost_s: float = Field(gt=0.0)
    measured: bool
    certified_observations: int = Field(ge=0)
    provisional_observations: int = Field(ge=0)
    #: Prior layers as supplied (None = layer absent), for audit.
    mechanistic_mean_tps: float | None = Field(default=None, gt=0.0)
    warm_start_mean_tps: float | None = Field(default=None, gt=0.0)
    ceiling_tps: float | None = Field(default=None, gt=0.0)
    #: Prior mean was capped at the ceiling (claim above physics).
    prior_capped_at_ceiling: bool = False
    #: Posterior mean above the ceiling: impossible rate, flagged not clipped.
    exceeds_ceiling: bool = False


class SurrogateRanking(BaseModel):
    """A full surrogate ranking: predictions, recommendation, and honesty counts.

    The counts state exactly what the posterior was allowed to learn
    from — certified rows used, provisional rows discounted or excluded,
    unmeasured rows ignored — so a recommendation can be audited rather
    than trusted.
    """

    model_config = ConfigDict(extra="forbid")

    acquisition: Literal["ei", "ucb"]
    baseline_tps: float
    incumbent_tps: float
    predictions: list[SurrogatePrediction]
    recommended: str | None = None
    certified_used: int = Field(ge=0)
    provisional_discounted: int = Field(ge=0)
    provisional_excluded: int = Field(ge=0)
    unmeasured_ignored: int = Field(ge=0)
    mechanistic_used: int = Field(default=0, ge=0)
    warm_start_used: int = Field(default=0, ge=0)
    ceiling_violations: int = Field(default=0, ge=0)
    notes: list[str] = Field(default_factory=list)
