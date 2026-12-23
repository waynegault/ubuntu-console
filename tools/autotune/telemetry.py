"""Thermal/clock covariate for depth confirmation: clamped probes never certify.

Sweep probes already carry clock verdicts (clocks.py), but depth-confirm
records carried no telemetry, so a finalist probed while the card was
clamped -- Modern Standby precedent: 27-33% of max clock against a 60%
floor, bench VOID -- could still be certified on its depressed numbers.

Telemetry is injectable and fail-soft: absent/malformed samples yield
status "unknown" with no fabricated values, and absence alone does not
block certification (no repo policy requires telemetry to certify; sweep
verdicts already have an "unknown" state). Measured clamp evidence, or
working-stretch clock below the floor, forces provisional.
"""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Any

from tools.autotune.clocks import (
    clamp_evidence,
    clock_low_pct,
    clock_state_from_samples,
    clock_throttle_pct_from_samples,
)

DEFAULT_CLOCK_FLOOR_PCT = 60
#: Share of samples that must carry the SW thermal bit (0x20) before a low clock reads as the
#: card's own throttle rather than a clamp.  Mirrors LLM_AUTOTUNE_THERMAL_FRACTION_PCT, whose
#: default is 50 for the same measured reason.
DEFAULT_THERMAL_FRACTION_PCT = 50


@dataclass(frozen=True)
class ProbeTelemetry:
    status: str  # "ok" | "thermal" | "clamped" | "unknown"
    pct_of_max: int | None = None
    low_pct: int | None = None
    temp_med_c: int | None = None
    sm_med_mhz: int | None = None
    power_median_w: float | None = None
    floor_pct: int = DEFAULT_CLOCK_FLOOR_PCT
    thermal_pct: int | None = None
    reason: str | None = None

    def as_dict(self) -> dict[str, Any]:
        return {
            "status": self.status,
            "pct_of_max": self.pct_of_max,
            "low_pct": self.low_pct,
            "temp_med_c": self.temp_med_c,
            "sm_med_mhz": self.sm_med_mhz,
            "power_median_w": self.power_median_w,
            "floor_pct": self.floor_pct,
            "thermal_pct": self.thermal_pct,
            "reason": self.reason,
        }


def telemetry_from_samples(
    path: str | Path | None,
    *,
    floor_pct: int = DEFAULT_CLOCK_FLOOR_PCT,
    thermal_bound_pct: int = DEFAULT_THERMAL_FRACTION_PCT,
) -> ProbeTelemetry:
    """Judge nvidia-smi CSV samples via clocks.py; unknown if absent/malformed.

    A SUSTAINED THERMAL SHARE IS NOT A HOST CLAMP (2026-12-23, Dell `model autotune 17 18`).
    Both rows measured with "SW Thermal Slowdown held for 90/158 samples (56%)" and 62/70 (88%),
    yet every finalist of both was refused here as "clock clamped: working stretch 39% of max,
    floor 60%" and the depth records came back PROVISIONAL — the gate was the last reader still
    insisting a hot card could not have been hot.  The honest label is thermal-limited: the
    figure stands WITH THAT SHARE ATTACHED, not certified-unclamped (not comparable to one)
    and not VOID/provisional solely for being thermal.  The share travels in ``thermal_pct``.
    A HOST clamp (no throttle bit, or a cap bit that is not the thermal one) still reports
    ``clamped``.  The 60% floor is unchanged.
    """
    if isinstance(floor_pct, bool) or not isinstance(floor_pct, int) or not 0 < floor_pct <= 100:
        raise ValueError("floor_pct must be an int in 1..100")
    if path is None:
        return ProbeTelemetry(status="unknown", floor_pct=floor_pct, reason="no telemetry supplied")
    p = Path(path)
    try:
        stats = clock_state_from_samples(p)
        low = clock_low_pct(p, floor_pct=floor_pct)
        clamp = clamp_evidence(p, floor_pct=floor_pct)
        thermal = clock_throttle_pct_from_samples(p)
    except Exception:  # noqa: BLE001 - malformed telemetry is unknown, never fabricated
        return ProbeTelemetry(status="unknown", floor_pct=floor_pct, reason="telemetry unreadable")
    if stats is None and low is None:
        return ProbeTelemetry(status="unknown", floor_pct=floor_pct, reason="telemetry insufficient")
    power = clamp.low_clock_power_median_w if clamp else None
    clamped = bool(clamp and clamp.clamped) or (low is not None and low < floor_pct)
    status = "clamped" if clamped else "ok"
    reason = None
    if clamped:
        reason = (
            f"clock clamped: working stretch {low}% of max, floor {floor_pct}%"
            if low is not None
            else "clamp evidence in clock samples"
        )
        # The thermal bit itself is a cap bit, so `clamped` above is true for a throttling card;
        # the share is what says the card was hot rather than held down by the host.
        if thermal >= thermal_bound_pct:
            status = "thermal"
            reason = (
                f"thermal-limited: thermal share {thermal}% of samples (bound {thermal_bound_pct}%): "
                f"the low clock is the card's own throttle — stands with that share attached, "
                f"not certified-unclamped"
            )
    return ProbeTelemetry(
        status=status,
        pct_of_max=stats.pct_of_max if stats else None,
        low_pct=low,
        temp_med_c=stats.temp_med_c if stats else None,
        sm_med_mhz=stats.sm_med_mhz if stats else None,
        power_median_w=power,
        floor_pct=floor_pct,
        thermal_pct=thermal,
        reason=reason,
    )
