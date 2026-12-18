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

from tools.autotune.clocks import clamp_evidence, clock_low_pct, clock_state_from_samples

DEFAULT_CLOCK_FLOOR_PCT = 60

@dataclass(frozen=True)
class ProbeTelemetry:
    status: str  # "ok" | "clamped" | "unknown"
    pct_of_max: int | None = None
    low_pct: int | None = None
    temp_med_c: int | None = None
    sm_med_mhz: int | None = None
    power_median_w: float | None = None
    floor_pct: int = DEFAULT_CLOCK_FLOOR_PCT
    reason: str | None = None
    def as_dict(self) -> dict[str, Any]:
        return {"status": self.status, "pct_of_max": self.pct_of_max,
                "low_pct": self.low_pct, "temp_med_c": self.temp_med_c,
                "sm_med_mhz": self.sm_med_mhz,
                "power_median_w": self.power_median_w,
                "floor_pct": self.floor_pct, "reason": self.reason}

def telemetry_from_samples(path: str | Path | None, *, floor_pct: int = DEFAULT_CLOCK_FLOOR_PCT) -> ProbeTelemetry:
    """Judge nvidia-smi CSV samples via clocks.py; unknown if absent/malformed."""
    if isinstance(floor_pct, bool) or not isinstance(floor_pct, int) or not 0 < floor_pct <= 100:
        raise ValueError("floor_pct must be an int in 1..100")
    if path is None:
        return ProbeTelemetry(status="unknown", floor_pct=floor_pct, reason="no telemetry supplied")
    p = Path(path)
    try:
        stats = clock_state_from_samples(p)
        low = clock_low_pct(p, floor_pct=floor_pct)
        clamp = clamp_evidence(p, floor_pct=floor_pct)
    except Exception:  # noqa: BLE001 - malformed telemetry is unknown, never fabricated
        return ProbeTelemetry(status="unknown", floor_pct=floor_pct, reason="telemetry unreadable")
    if stats is None and low is None:
        return ProbeTelemetry(status="unknown", floor_pct=floor_pct, reason="telemetry insufficient")
    power = clamp.low_clock_power_median_w if clamp else None
    clamped = bool(clamp and clamp.clamped) or (low is not None and low < floor_pct)
    reason = None
    if clamped:
        reason = (f"clock clamped: working stretch {low}% of max, floor {floor_pct}%"
                  if low is not None else "clamp evidence in clock samples")
    return ProbeTelemetry(status="clamped" if clamped else "ok",
        pct_of_max=stats.pct_of_max if stats else None, low_pct=low,
        temp_med_c=stats.temp_med_c if stats else None,
        sm_med_mhz=stats.sm_med_mhz if stats else None,
        power_median_w=power, floor_pct=floor_pct, reason=reason)
