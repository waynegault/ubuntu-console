"""Row certification verdicts, TPS collapse guards, and beam/spec stop predicates."""

from __future__ import annotations

import re
from collections.abc import Sequence

from tools.autotune.models import MeasurementVerdictResult

_INT_RE = re.compile(r"^[0-9]+$")
_FLOAT_RE = re.compile(r"^[0-9]+(\.[0-9]+)?$")


def measurement_verdict(
    load: str,
    cores: str,
    allow: str = "0",
    force: str = "0",
    psi: str = "",
    ci: str = "",
    *,
    psi_max_pct: str = "10",
    load_frac_max_pct: str = "50",
) -> MeasurementVerdictResult:
    """Evaluate load/PSI/CI contention against `--allow-contended` and `--force` policy.

    LOAD ABOVE THE CORE COUNT IS NOT THE BAR (v242).  Measured 2026-12-16 22:35-22:48: row 10
    (Qwen2.5 1.5B MoE) certified from samples ``6.55 6.06 66.42 62.83 19.27`` — two populations
    ten-fold apart, 89.58% spread — while this gate read ``load 7.53`` on ``12`` cores and called
    it certified, because 7.53 does not exceed 12.  Every other measurement in that run scattered
    the same way (beam probes at one window: 19.70 to 118.05 tps).  A load that is 63% of the
    machine leaves a co-tenant free to halve a small model's throughput, and PSI does not see it:
    ``some avg10`` counts STALL time, and a spinning tenant barely stalls.

    The two measured anchors on this box: load 2.28 on 12 cores certified at 31.62 tps with 5.83%
    spread; load 7.53 scattered ten-fold.  50% of the cores sits between them — above the sweep's
    own server and samplers, below a tenant that would distort the figure.  ``load_frac_max_pct``
    is the knob; 0 disables the fraction test and leaves the absolute one.
    """
    if force == "1" and allow == "1":
        return MeasurementVerdictResult(verdict="indicative", reason="")

    psi_max_val = float(psi_max_pct) if _FLOAT_RE.match(psi_max_pct) else 10.0
    contended = ""
    if _INT_RE.match(ci) and int(ci) > 0:
        contended = f"{int(ci)} CI runner worker(s) active"
    if _FLOAT_RE.match(psi) and float(psi) > psi_max_val:
        contended = f"cpu pressure {psi}% (some avg10, threshold {psi_max_pct}%)"

    if contended:
        return MeasurementVerdictResult(
            verdict="indicative" if allow == "1" else "refuse",
            reason=contended,
        )

    if _FLOAT_RE.match(load) and _INT_RE.match(cores) and int(cores) > 0:
        # The absolute test keeps its meaning: more runnable work than cores is saturated.
        if float(load) > int(cores):
            return MeasurementVerdictResult(
                verdict="indicative" if allow == "1" else "refuse",
                reason=f"load {load} on {cores} cores",
            )
        frac_max = float(load_frac_max_pct) if _FLOAT_RE.match(load_frac_max_pct) else 50.0
        if frac_max > 0:
            frac = float(load) * 100.0 / int(cores)
            if frac > frac_max:
                return MeasurementVerdictResult(
                    verdict="indicative" if allow == "1" else "refuse",
                    reason=(
                        f"load {load} on {cores} cores is {frac:.0f}% of the machine"
                        f" (bound {frac_max:.0f}%) — a co-tenant can distort the figure"
                    ),
                )
        return MeasurementVerdictResult(verdict="certified", reason="")

    return MeasurementVerdictResult(
        verdict="indicative" if allow == "1" else "refuse",
        reason=f'load unreadable ("{load}")',
    )


def collapse_verdict(recorded: str, measured: str) -> bool:
    """Return True when a valid recorded TPS (< 1000) has collapsed by >= 2x."""
    if not (_FLOAT_RE.match(recorded) and _FLOAT_RE.match(measured)):
        return False
    rec = float(recorded)
    meas = float(measured)
    return 0.0 < rec < 1000.0 and rec >= 2.0 * meas


def beam_anchors_flat(flat_pct_str: str, values: Sequence[str]) -> tuple[str, str] | None:
    """Return ``(min_str, max_str)`` when >= 2 positive anchor TPS values lie within ``flat_pct``%."""
    pct = float(flat_pct_str) if _FLOAT_RE.match(flat_pct_str) else 5.0
    positives: list[tuple[float, str]] = []
    for raw in values:
        if _FLOAT_RE.match(raw):
            val = float(raw)
            if val > 0.0:
                positives.append((val, f"{val:g}" if "." not in raw and val.is_integer() else raw))
    if len(positives) < 2:
        return None
    min_pair = min(positives, key=lambda item: item[0])
    max_pair = max(positives, key=lambda item: item[0])
    if max_pair[0] <= min_pair[0] * (1.0 + pct / 100.0):
        return (min_pair[1], max_pair[1])
    return None


def beam_round_improved(before: str, after: str, min_gain_pct: str = "2") -> bool:
    """Return True when *after* beats *before* by more than *min_gain_pct*%."""
    if not (_FLOAT_RE.match(after) and _FLOAT_RE.match(before)):
        try:
            a = float(after)
            b = float(before)
        except ValueError:
            return False
    else:
        a = float(after)
        b = float(before)
    pct = float(min_gain_pct) if _FLOAT_RE.match(min_gain_pct) else 2.0
    return a > 0.0 and (b <= 0.0 or a > b * (1.0 + pct / 100.0))


def spec_monotonic_stop(best_tps: str, best_rate: str, cur_tps: str, cur_rate: str) -> bool:
    """Return True when a larger draft block dropped > 5% below peak TPS AND lost acceptance rate."""
    try:
        bt = float(best_tps)
        br = float(best_rate)
        ct = float(cur_tps)
        cr = float(cur_rate)
    except ValueError:
        return False
    return bt > 0.0 and br > 0.0 and ct > 0.0 and ct < bt * 0.95 and cr < br
