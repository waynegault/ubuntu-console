"""Append-only certification history: the samples and the second position's fate.

WHY THIS EXISTS.  The registry keeps one figure per row and a spread percentage;
the five raw samples and the second-position outcome live only in the sweep log,
which prints them on some paths and not others.  That makes the two open
questions in docs/autotune-explained.md unanswerable from data we own:

* a noise floor needs the per-certification samples, across rows and boxes;
* "did the second position disagree, or did it never produce a figure?" needs a
  typed outcome — today a failure is prose in the verdict reason, and the
  registry's ``meas_drift_pct`` is blank both when p2 agreed and when p2 never
  ran.

This file is a sidecar: it changes no registry column, so the 51-field row and
its fixtures are untouched.  One newline-delimited JSON record per certification,
appended atomically, readable by ordinary tooling.

DELIBERATE LIMIT.  A record is written only when a row is actually certified,
stamped indicative, or stamped thermal-limited (sustained SW thermal clamp:
saved with its share, not certified-unclamped, not VOID solely for thermal).  It is history, not telemetry: a sweep that fails before
certification records nothing, and the log remains the place to look for it.
"""

from __future__ import annotations

import statistics
from datetime import UTC, datetime
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

from tools.fsutil import atomic_write_text

SCHEMA_VERSION: Literal[1] = 1


def _reject_bool(value: Any) -> Any:
    """Reject booleans where a number is required."""
    if isinstance(value, bool):
        raise ValueError("boolean values are not valid numbers")
    return value


class SecondPosition(BaseModel):
    """What the Phase-6 second position actually produced.

    ``no-figure`` is a launch that produced nothing usable (the measured case in
    v217's note: the card had wound down).  ``skipped-budget`` is the cycle guard;
    ``not-run`` is a row admitted on a clean p1 without the second launch.
    """

    model_config = ConfigDict(extra="forbid")

    state: Literal["measured", "no-figure", "skipped-budget", "not-run"]
    tps: float | None = Field(default=None, gt=0)
    drift_pct: float | None = Field(default=None, ge=0)

    @field_validator("tps", "drift_pct", mode="before")
    @classmethod
    def _no_bool(cls, value: Any) -> Any:
        return _reject_bool(value)


class MeasurementRecord(BaseModel):
    """One certification: where it was measured, the samples, and what p2 did."""

    model_config = ConfigDict(extra="forbid")

    schema_version: Literal[1] = SCHEMA_VERSION
    ts_utc: str
    box: str = ""
    model: str = Field(min_length=1)
    ctx: int = Field(gt=0)
    batch: int = Field(gt=0)
    ubatch: int = Field(gt=0)
    kv: str = ""
    ngl: str = ""
    workload: str = ""
    samples: list[float] = Field(min_length=1)
    median: float = Field(gt=0)
    spread_pct: float | None = Field(default=None, ge=0)
    full_spread_pct: float | None = Field(default=None, ge=0)
    clock_verdict: str = ""
    clock_pct_of_max: int | None = Field(default=None, ge=0, le=100)
    #: Share of the window's samples the card reported SW Thermal Slowdown for, in percent.
    #: Measured 2026-12-16: a sustained filled decode on this box sat at 73% and the clock slid
    #: 17% between the halves of its own window — the figure is real but it was taken on a
    #: throttling card, so Wayne ruled it CERTIFIES with this share attached rather than being
    #: refused.  None means the row carried no thermal evidence.
    thermal_pct: int | None = Field(default=None, ge=0, le=100)
    second_position: SecondPosition
    meas_state: Literal["certified", "indicative", "thermal-limited"]
    #: Preregistration provenance (2026-12-30), all optional so records
    #: written before these fields existed still read back -- with the
    #: fields honestly absent (depth None, build/group ""), never
    #: back-filled.  ``stddev_tps`` is derived from the recorded samples
    #: by build_record; ``group`` is (box, model, depth) and is derived
    #: only when box and depth are both known.
    depth: int | None = Field(default=None, ge=0)
    engine_build: str = ""
    group: str = ""
    stddev_tps: float | None = Field(default=None, ge=0)

    @field_validator(
        "ctx",
        "batch",
        "ubatch",
        "clock_pct_of_max",
        "thermal_pct",
        "median",
        "spread_pct",
        "depth",
        "stddev_tps",
        mode="before",
    )
    @classmethod
    def _no_bool(cls, value: Any) -> Any:
        return _reject_bool(value)

    @field_validator("samples")
    @classmethod
    def _positive_samples(cls, value: list[float]) -> list[float]:
        if any(sample <= 0 for sample in value):
            raise ValueError("every sample must be positive")
        return value


def full_spread_pct(samples: list[float]) -> float | None:
    """Full (untrimmed) spread as a percentage of the median, or None for one sample."""
    if len(samples) < 2:
        return None
    median = statistics.median(samples)
    if median <= 0:
        return None
    return round((max(samples) - min(samples)) / median * 100.0, 2)


def build_record(
    *,
    model: str,
    ctx: int,
    batch: int,
    ubatch: int,
    samples: list[float],
    second_position: SecondPosition,
    meas_state: Literal["certified", "indicative", "thermal-limited"],
    box: str = "",
    kv: str = "",
    ngl: str = "",
    workload: str = "",
    spread_pct: float | None = None,
    clock_verdict: str = "",
    clock_pct_of_max: int | None = None,
    thermal_pct: int | None = None,
    ts_utc: str | None = None,
    depth: int | None = None,
    engine_build: str = "",
    group: str = "",
) -> MeasurementRecord:
    """Build a record, deriving median, full spread, stddev and group.

    The group is derived only from a known box AND depth: pooling an
    unknown depth into a fabricated group would leak across depths,
    which the preregistration forbids.  An explicit *group* wins.
    """
    return MeasurementRecord(
        ts_utc=ts_utc or datetime.now(UTC).strftime("%Y-%m-%dT%H:%M:%SZ"),
        box=box,
        model=model,
        ctx=ctx,
        batch=batch,
        ubatch=ubatch,
        kv=kv,
        ngl=ngl,
        workload=workload,
        samples=samples,
        median=round(statistics.median(samples), 4),
        spread_pct=spread_pct,
        full_spread_pct=full_spread_pct(samples),
        clock_verdict=clock_verdict,
        clock_pct_of_max=clock_pct_of_max,
        thermal_pct=thermal_pct,
        second_position=second_position,
        meas_state=meas_state,
        depth=depth,
        engine_build=engine_build,
        group=group or (f"{box}|{model}|depth={depth}" if box and depth is not None else ""),
        stddev_tps=round(statistics.stdev(samples), 4) if len(samples) > 1 else 0.0,
    )


def read_records(path: str) -> list[MeasurementRecord]:
    """Read every record, failing loudly on a line that is not a valid record."""
    records: list[MeasurementRecord] = []
    with open(path, encoding="utf-8") as handle:
        for lineno, line in enumerate(handle, start=1):
            if not line.strip():
                continue
            try:
                records.append(MeasurementRecord.model_validate_json(line))
            except ValueError as exc:
                raise ValueError(f"{path}:{lineno}: not a measurement record: {exc}") from exc
    return records


def append_record(path: str, record: MeasurementRecord) -> None:
    """Append one record, rewriting the file atomically (no partial line on a crash)."""
    existing = ""
    try:
        with open(path, encoding="utf-8") as handle:
            existing = handle.read()
    except FileNotFoundError:
        existing = ""
    if existing and not existing.endswith("\n"):
        existing += "\n"
    atomic_write_text(path, existing + record.model_dump_json() + "\n")
