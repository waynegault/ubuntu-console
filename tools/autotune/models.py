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
    low_clock_power_median_w: float | None = Field(default=None, ge=0.0)

    @field_validator("sample_count", mode="before")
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
