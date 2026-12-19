"""Typed Pydantic v2 autotune result model and atomic ledger writer."""

from __future__ import annotations

import logging
from pathlib import Path
from typing import Any

from pydantic import BaseModel, ConfigDict, field_validator

from tools.autotune.failures import failure_label
from tools.autotune.models import _reject_bool_int
from tools.fsutil import atomic_write_text

logger = logging.getLogger(__name__)


class AutotuneResult(BaseModel):
    """Machine-readable per-row autotune outcome matching ``__autotune_write_result``."""

    model_config = ConfigDict(extra="forbid")

    outcome: str = "not_certified"
    stage: str = "unknown"
    classification: str = "unclassified"
    reason: str = ""
    detail: str = ""
    exit3_reason: str = ""
    exit_rc: int = 0
    model: str = ""
    row: str = ""
    baseline_mode: str = ""
    baseline_as_of: str = ""
    baseline_held_mib: int | None = None
    baseline_cap_mib: int | None = None
    baseline_tenants: str = ""
    baseline_tenant_count: int | None = None
    best_ctx: int = 0
    best_b: str = ""
    best_u: str = ""
    best_tps: str = ""
    meas_state: str = ""
    launch_config: str = ""
    launch_log: str = ""
    launch_tails: tuple[str, ...] = ()
    row_kept_certified: bool = False
    final_registry_state: str = ""

    @field_validator(
        "exit_rc",
        "best_ctx",
        "baseline_held_mib",
        "baseline_cap_mib",
        "baseline_tenant_count",
        mode="before",
    )
    @classmethod
    def _validate_non_bool_ints(cls, value: Any) -> Any:
        if value is None:
            return None
        return _reject_bool_int(value)


def _parse_fail_file(fail_file: Path | None) -> tuple[str, str, str, tuple[str, ...]]:
    """Extract classification, config, log path, and tail lines from a launch fail file."""
    if fail_file is None or not fail_file.is_file():
        return "unclassified", "", "", ()
    try:
        raw = fail_file.read_text(encoding="utf-8", errors="replace")
    except OSError:
        # The launcher may die before writing its fail file; "unclassified" is then the honest
        # answer, and the debug line keeps an unreadable path traceable.
        logger.debug("fail file unreadable, classification withheld: %s", fail_file, exc_info=True)
        return "unclassified", "", "", ()

    classification = ""
    config = ""
    log_path = ""
    tails: list[str] = []
    for line in raw.splitlines():
        if line.startswith("classification=") and not classification:
            classification = line.split("=", 1)[1]
        elif line.startswith("config=") and not config:
            config = line.split("=", 1)[1]
        elif line.startswith("log=") and not log_path:
            log_path = line.split("=", 1)[1]
        elif line.startswith("tail="):
            tail_val = line.split("=", 1)[1]
            if tail_val:
                tails.append(tail_val)
    return (classification or "unclassified"), config, log_path, tuple(tails)


def build_autotune_result(
    *,
    rc: int,
    meas_state: str = "",
    collapse_detail: str = "",
    preflight_stage: str = "preflight",
    preflight_class: str = "",
    preflight_detail: str = "",
    exit3_reason: str = "",
    model_file: str = "",
    row_num: str = "",
    baseline_mode: str = "",
    baseline_as_of: str = "",
    baseline_held_mib: int | None = None,
    baseline_cap_mib: int | None = None,
    baseline_tenants: str = "",
    baseline_tenant_count: int | None = None,
    best_ctx: int = 0,
    best_b: str = "",
    best_u: str = "",
    best_tps: str = "",
    fail_file: Path | None = None,
    row_kept_certified: bool = False,
    final_registry_state: str = "",
) -> AutotuneResult:
    """Construct a validated :class:`AutotuneResult` from shell runner state."""
    _reject_bool_int(rc)
    outcome = "not_certified"
    stage = "unknown"
    classification = "unclassified"
    launch_config = ""
    launch_log = ""
    launch_tails: tuple[str, ...] = ()

    if rc == 0:
        outcome = meas_state or "certified"
        stage = "certified"
        classification = meas_state or "certified"
    elif collapse_detail:
        stage = "collapse"
        classification = "adapter_degraded"
    elif preflight_class:
        stage = preflight_stage or "preflight"
        classification = preflight_class
    elif fail_file is not None and fail_file.is_file():
        stage = "launch"
        classification, launch_config, launch_log, launch_tails = _parse_fail_file(fail_file)

    detail = preflight_detail if preflight_detail else collapse_detail
    return AutotuneResult(
        outcome=outcome,
        stage=stage,
        classification=classification,
        detail=detail,
        exit3_reason=exit3_reason,
        exit_rc=rc,
        model=model_file,
        row=row_num,
        baseline_mode=baseline_mode,
        baseline_as_of=baseline_as_of,
        baseline_held_mib=baseline_held_mib,
        baseline_cap_mib=baseline_cap_mib,
        baseline_tenants=baseline_tenants,
        baseline_tenant_count=baseline_tenant_count,
        best_ctx=best_ctx,
        best_b=best_b,
        best_u=best_u,
        best_tps=best_tps,
        meas_state=meas_state,
        launch_config=launch_config,
        launch_log=launch_log,
        launch_tails=launch_tails,
        row_kept_certified=row_kept_certified,
        final_registry_state=final_registry_state,
    )


def render_autotune_result(result: AutotuneResult, *, clock_floor_pct: int = 60) -> str:
    """Serialize an :class:`AutotuneResult` into the line-based shell result format."""
    reason_text = result.reason or failure_label(result.classification, clock_floor_pct=clock_floor_pct)
    lines: list[str] = [
        f"outcome={result.outcome}",
        f"stage={result.stage}",
        f"classification={result.classification}",
        f"reason={reason_text}",
    ]
    if result.detail:
        lines.append(f"detail={result.detail}")
    if result.exit3_reason:
        lines.append(f"exit3_reason={result.exit3_reason}")
    lines.extend(
        [
            f"exit_rc={result.exit_rc}",
            f"model={result.model}",
            f"row={result.row}",
        ]
    )
    if result.baseline_mode:
        lines.append(f"baseline={result.baseline_mode}")
        lines.append(f"baseline_as_of={result.baseline_as_of}")
        if result.baseline_mode == "census":
            held = "" if result.baseline_held_mib is None else str(result.baseline_held_mib)
            cap = "" if result.baseline_cap_mib is None else str(result.baseline_cap_mib)
            tc = "" if result.baseline_tenant_count is None else str(result.baseline_tenant_count)
            lines.extend(
                [
                    f"baseline_held_mib={held}",
                    f"baseline_cap_mib={cap}",
                    f"baseline_tenants={result.baseline_tenants}",
                    f"baseline_tenant_count={tc}",
                ]
            )
    if result.stage == "certified":
        lines.extend(
            [
                f"config=ctx={result.best_ctx} batch={result.best_b} ubatch={result.best_u} tps={result.best_tps}",
                f"state={result.meas_state}",
                f"meas_state={result.meas_state}",
            ]
        )
    elif result.stage == "launch":
        if result.launch_config:
            lines.append(f"config={result.launch_config}")
        if result.launch_log:
            lines.append(f"log={result.launch_log}")
        for tail_line in result.launch_tails:
            if tail_line:
                lines.append(f"tail={tail_line}")
    registry_state = "kept_certified" if result.row_kept_certified else result.final_registry_state
    if registry_state:
        lines.append(f"registry_state={registry_state}")
    return "\n".join(lines) + "\n"


def write_autotune_result(path: Path, result: AutotuneResult, *, clock_floor_pct: int = 60) -> str:
    """Atomically write ``result`` to ``path`` using ``atomic_write_text`` and return payload."""
    payload = render_autotune_result(result, clock_floor_pct=clock_floor_pct)
    atomic_write_text(path, payload, encoding="utf-8")
    return payload
