"""Roofline ceiling for a decode-bound row, and the reading check built on it.

WHY THIS EXISTS.  Decode on this box is bandwidth-bound: a token can only be
produced as fast as the weights it must read can be read.  That gives an
UPPER BOUND which costs no GPU time — ``tps <= bandwidth / bytes_touched_per_token`` —
and three uses, none of which needs a new measurement:

* a priori ordering: a context ladder can start where the predicted figure is
  highest instead of at a fixed first rung;
* a falsifier: a measured figure ABOVE the ceiling is impossible, so the probe
  is broken (tools/autotune's own lesson — an impossible rate is a probe bug);
* a per-box calibration: the highest implied bandwidth across certified rows is
  the bus figure the box actually attains, measured rather than assumed.

WHAT IT DOES NOT DO.  It does not predict prefill.  Prefill on a long prompt is
compute-bound and this repo has no per-box TFLOPS figure to model it with, so
inventing one here would be the "omitted argument is an unmade decision" shape.
Every prediction this module makes is a memory-bound decode ceiling.

UNITS.  Bytes and bytes/second throughout.  The registry's ``size_gb`` column is
GiB, not GB — ``size_gb=$(awk "BEGIN{printf "%.1f", $fbytes/1024/1024/1024}")``
in scripts/11e-llm-model.sh — so :func:`gib_to_bytes` is the only conversion
callers should use for a registry figure.  A bus figure quoted as "GB/s" is
decimal (1e9 B/s), which is how :func:`gb_per_s_to_bytes_per_s` reads it.

MoE models read only their ACTIVE experts per token, so their bytes-touched is
far below the file size.  ``active_bytes`` is therefore an explicit input with no
guess inside this module: when it is absent the reading is treated as dense, and
a dense reading of a MoE row comes back impossible — which is the signal that
the caller owes an active-parameter figure.  Nothing here infers it from a name.
"""

from __future__ import annotations

from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

GIB = 1024**3


def gib_to_bytes(gib: float) -> int:
    """Convert a registry ``size_gb`` figure (GiB) to bytes."""
    return int(round(gib * GIB))


def gb_per_s_to_bytes_per_s(gb_per_s: float) -> float:
    """Convert a decimal GB/s bus figure to bytes/second."""
    return gb_per_s * 1_000_000_000.0


def _reject_bool(value: Any) -> Any:
    """Reject booleans where a number is required (they pass ``isinstance(int)``)."""
    if isinstance(value, bool):
        raise ValueError("boolean values are not valid numbers")
    return value


class RowReading(BaseModel):
    """One certified row, as the inputs a roofline ceiling needs.

    ``active_bytes`` is the weights read per decoded token.  Leaving it unset
    means "dense": the whole file is read per token.  That is the honest default
    for a model whose per-token active size is unknown, and it is *reported* in
    :attr:`RooflineCeiling.active_source` rather than applied silently.
    """

    model_config = ConfigDict(extra="forbid")

    label: str = ""
    model_bytes: int = Field(gt=0)
    certified_tps: float | None = Field(default=None, gt=0)
    active_bytes: int | None = Field(default=None, gt=0)

    @field_validator("model_bytes", "active_bytes", "certified_tps", mode="before")
    @classmethod
    def _no_bool(cls, value: Any) -> Any:
        return _reject_bool(value)

    def bytes_per_token(self) -> int:
        """Weights read per decoded token (active size when given, else the file)."""
        return self.active_bytes if self.active_bytes is not None else self.model_bytes


class RooflineCeiling(BaseModel):
    """A row's memory-bound decode ceiling and where the certified figure sits."""

    model_config = ConfigDict(extra="forbid")

    bytes_per_token: int = Field(gt=0)
    active_source: Literal["active", "model"]
    decode_tps_ceiling: float = Field(gt=0)
    certified_tps: float | None = Field(default=None, gt=0)
    pct_of_ceiling: float | None = Field(default=None, ge=0)

    @field_validator("bytes_per_token", "decode_tps_ceiling", "certified_tps", "pct_of_ceiling", mode="before")
    @classmethod
    def _no_bool(cls, value: Any) -> Any:
        return _reject_bool(value)


class ReadingClass(BaseModel):
    """Verdict for one reading against the ceiling.  No tolerance constant."""

    model_config = ConfigDict(extra="forbid")

    verdict: Literal["within-ceiling", "impossible-rate"]
    pct_of_ceiling: float = Field(ge=0)


def decode_ceiling(reading: RowReading, bandwidth_bytes_per_s: float) -> RooflineCeiling:
    """Memory-bound decode ceiling for *reading* on a bus of the given bandwidth."""
    if bandwidth_bytes_per_s <= 0:
        raise ValueError("bandwidth_bytes_per_s must be positive")
    per_token = reading.bytes_per_token()
    ceiling = bandwidth_bytes_per_s / per_token
    pct = round(reading.certified_tps / ceiling, 4) if reading.certified_tps is not None else None
    return RooflineCeiling(
        bytes_per_token=per_token,
        active_source="active" if reading.active_bytes is not None else "model",
        decode_tps_ceiling=round(ceiling, 4),
        certified_tps=reading.certified_tps,
        pct_of_ceiling=pct,
    )


def calibrate_bandwidth(readings: list[RowReading]) -> float:
    """Lowest bus figure that makes every reading possible: ``max(tps * bytes_per_token)``.

    A row cannot have decoded faster than its own bytes-touched allow, so the
    maximum implied bandwidth across certified rows is a lower bound on the bus
    the box attains.  This is derived from the rows (data), never chosen.
    """
    if not readings:
        raise ValueError("calibrate_bandwidth needs at least one reading")
    implied: list[float] = []
    for reading in readings:
        if reading.certified_tps is None:
            raise ValueError(
                f"calibrate_bandwidth needs a certified tps for every reading: {reading.label or reading.model_bytes}"
            )
        implied.append(reading.certified_tps * reading.bytes_per_token())
    return max(implied)


def classify(ceiling: RooflineCeiling) -> ReadingClass:
    """A certified figure above its own ceiling is impossible; anything else is not.

    Deliberately one-sided and tolerance-free: below the ceiling is simply "the
    row is not bus-limited", which is a fact, not a fault.  Only the impossible
    direction is a claim about the instrument.
    """
    if ceiling.pct_of_ceiling is None:
        raise ValueError("classify needs a ceiling computed with a certified figure")
    verdict: Literal["within-ceiling", "impossible-rate"] = (
        "impossible-rate" if ceiling.pct_of_ceiling > 1.0 else "within-ceiling"
    )
    return ReadingClass(verdict=verdict, pct_of_ceiling=ceiling.pct_of_ceiling)


def kv_ceiling_tokens(pool_bytes: int, model_bytes: int, kv_bytes_per_token: float) -> int:
    """Tokens of context whose KV cache still fits beside the model in *pool_bytes*."""
    if kv_bytes_per_token <= 0:
        raise ValueError("kv_bytes_per_token must be positive")
    free = pool_bytes - model_bytes
    if free <= 0:
        return 0
    return int(free / kv_bytes_per_token)
