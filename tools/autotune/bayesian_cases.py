"""Schema-complete Bayesian case collection and readiness counting.

Depth confirmation is the only sweep measurement that is both a
depth-axis measurement (0/8192) and carries mean/stddev plus engine
provenance per candidate.  The P1 certifying window is not a depth
measurement, so history records from it honestly keep depth absent.

This module appends every depth-confirm candidate to an append-only
JSONL case file.  A record is an *eligible scored case* only when it
is the certified winner at its depth and every preregistered field is
present: box, model, config, depth, mean, stddev, engine build,
group and clamp-free telemetry.  Provisional and non-winning
candidates are retained as teaching/counting records, never scored.

Readiness counting is not validation.  It reports the preregistered
R1-R6 bars per box and leaves ``decides_certification`` False.
"""

from __future__ import annotations

import collections
from datetime import UTC, datetime
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

from tools.fsutil import atomic_write_text

SCHEMA_VERSION: Literal[1] = 1
MIN_CASES = 30
MIN_GROUPS = 10
MAX_GROUP_SHARE = 0.25


def _reject_bool(value: Any) -> Any:
    if isinstance(value, bool):
        raise ValueError("boolean values are not valid numbers")
    return value


class BayesianCaseRecord(BaseModel):
    """One depth-confirm candidate, eligible only under the rules above."""

    model_config = ConfigDict(extra="forbid")

    schema_version: Literal[1] = SCHEMA_VERSION
    ts_utc: str
    box: str = ""
    model: str = Field(min_length=1)
    config: str = Field(min_length=1)
    extra: str = ""
    depth: int = Field(ge=0)
    mean_tps: float | None = Field(default=None, gt=0)
    stddev_tps: float | None = Field(default=None, ge=0)
    reps: int = Field(default=0, ge=0)
    engine_build: str = ""
    engine_commit: str = ""
    backends: str = ""
    status: Literal["certified", "provisional"]
    winner: bool = False
    telemetry_status: str = "unknown"
    clamp_free: bool = False
    group: str = ""

    @field_validator("depth", "mean_tps", "stddev_tps", "reps", mode="before")
    @classmethod
    def _no_bool(cls, value: Any) -> Any:
        return _reject_bool(value)

    @property
    def eligible(self) -> bool:
        """Preregistered scored-case eligibility, every dimension required."""
        return bool(
            self.status == "certified"
            and self.winner
            and self.box
            and self.mean_tps is not None
            and self.stddev_tps is not None
            and self.engine_build
            and self.group
            and self.clamp_free
        )


def _model_identity(model: str) -> str:
    """Registry-style identity: strip the ASUS active-models prefix only."""
    marker = "/models/active/"
    return model.split(marker, 1)[1] if marker in model else model


def cases_from_depth_record(record: dict[str, Any], *, box: str, ts_utc: str | None = None) -> list[BayesianCaseRecord]:
    """Convert a depth-confirm JSON record into appendable case records."""
    model = _model_identity(str(record.get("model") or ""))
    status = "certified" if record.get("status") == "certified" else "provisional"
    extras = {
        str(item.get("name")): str(item.get("extra") or "")
        for item in record.get("finalists", [])
        if isinstance(item, dict)
    }
    telemetry = record.get("telemetry") if isinstance(record.get("telemetry"), dict) else {}
    stamp = ts_utc or datetime.now(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")
    cases: list[BayesianCaseRecord] = []
    # Bind once so the isinstance guard narrows: re-calling .get() in the
    # conditional expression leaves mypy with Any | dict | None (CI 52758961922).
    per_depth_raw = record.get("per_depth")
    per_depth: dict[str, Any] = per_depth_raw if isinstance(per_depth_raw, dict) else {}
    for depth_key in sorted(per_depth, key=lambda value: int(value)):
        depth_data = per_depth[depth_key] or {}
        depth = int(depth_data.get("depth", depth_key))
        winner = depth_data.get("winner")
        for candidate in depth_data.get("candidates", []):
            if not isinstance(candidate, dict):
                continue
            config = str(candidate.get("name") or "")
            tele = telemetry.get(config) if isinstance(telemetry, dict) else None
            tele_status = str(tele.get("status") or "unknown") if isinstance(tele, dict) else "unknown"
            cases.append(
                BayesianCaseRecord(
                    ts_utc=stamp,
                    box=box,
                    model=model,
                    config=config,
                    extra=extras.get(config, ""),
                    depth=depth,
                    mean_tps=candidate.get("mean_tps"),
                    stddev_tps=candidate.get("stddev_tps"),
                    reps=int(record.get("reps") or 0),
                    engine_build=str(candidate.get("engine_build") or ""),
                    engine_commit=str(candidate.get("engine_commit") or ""),
                    backends=str(candidate.get("backends") or ""),
                    status=status,  # type: ignore[arg-type]
                    winner=bool(status == "certified" and winner == config),
                    telemetry_status=tele_status,
                    # Unknown telemetry is not clamp-free evidence.
                    clamp_free=tele_status == "ok",
                    group=f"{box}|{model}|depth={depth}" if box and model else "",
                )
            )
    return cases


def read_cases(path: str) -> list[BayesianCaseRecord]:
    """Read case records; a missing file is an honest empty collection."""
    try:
        with open(path, encoding="utf-8") as handle:
            lines = handle.readlines()
    except FileNotFoundError:
        return []
    cases: list[BayesianCaseRecord] = []
    for lineno, line in enumerate(lines, start=1):
        if not line.strip():
            continue
        try:
            cases.append(BayesianCaseRecord.model_validate_json(line))
        except ValueError as exc:
            raise ValueError(f"{path}:{lineno}: not a Bayesian case record: {exc}") from exc
    return cases


def append_cases(path: str, cases: list[BayesianCaseRecord]) -> int:
    """Append cases atomically; returns how many were appended."""
    if not cases:
        return 0
    existing = ""
    try:
        with open(path, encoding="utf-8") as handle:
            existing = handle.read()
    except FileNotFoundError:
        existing = ""
    if existing and not existing.endswith("\n"):
        existing += "\n"
    atomic_write_text(path, existing + "".join(case.model_dump_json() + "\n" for case in cases))
    return len(cases)


def readiness(cases: list[BayesianCaseRecord], *, box: str) -> dict[str, Any]:
    """Count preregistered R1-R6 readiness for one box; never validate."""
    scoped = [case for case in cases if case.box == box]
    eligible = [case for case in scoped if case.eligible]
    groups = collections.Counter(case.group for case in eligible)
    max_share = (max(groups.values()) / len(eligible)) if eligible else 0.0
    checks = {
        "cases_at_least_30": len(eligible) >= MIN_CASES,
        "groups_at_least_10": len(groups) >= MIN_GROUPS,
        "max_group_share_at_most_25pct": bool(eligible) and max_share <= MAX_GROUP_SHARE,
        "stddev_recorded_100pct": bool(eligible) and all(case.stddev_tps is not None for case in eligible),
        "engine_build_recorded_100pct": bool(eligible) and all(bool(case.engine_build) for case in eligible),
        "clamp_free_100pct": bool(eligible) and all(case.clamp_free for case in eligible),
    }
    return {
        "box": box,
        "records_total": len(scoped),
        "records_all_boxes": len(cases),
        "eligible_cases": len(eligible),
        "eligible_target": MIN_CASES,
        "groups": len(groups),
        "groups_target": MIN_GROUPS,
        "max_group_share": round(max_share, 4),
        "provisional_records": sum(case.status == "provisional" for case in scoped),
        "certified_nonwinner_records": sum(case.status == "certified" and not case.winner for case in scoped),
        "checks": checks,
        "ready_to_validate": all(checks.values()),
        "validation_run": False,
        "decides_certification": False,
    }


def render_readiness(report: dict[str, Any]) -> str:
    """One counted readiness summary, with denominators."""
    return (
        f"bayesian readiness box={report['box'] or '(unset)'}: "
        f"eligible {report['eligible_cases']}/{report['eligible_target']} cases, "
        f"groups {report['groups']}/{report['groups_target']}, "
        f"max group share {report['max_group_share']:.1%}, "
        f"records {report['records_total']} "
        f"(provisional {report['provisional_records']}, "
        f"certified non-winner {report['certified_nonwinner_records']}); "
        f"ready_to_validate={str(report['ready_to_validate']).lower()}; "
        "validation not run; decides_certification=false"
    )
