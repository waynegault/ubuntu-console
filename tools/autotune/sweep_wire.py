"""Wire surrogate, scoring and telemetry into the GGUF sweep path.

The pure seams already existed — ``surrogate.rank_candidates`` (GP/EI),
``multi_objective.score_candidates`` (per-depth pp/tg/headroom/load)
and ``telemetry.telemetry_from_samples`` (clamp gate) — but nothing in
the sweep called them: Phase 2 beam-searched neighbours greedily, and
the depth-confirm helper in ``scripts/11b-llm-autotune.sh`` had no
caller at all. This module is the adapter layer the sweep actually
uses, kept fail-soft and honest:

- :func:`suggest_next_combo` ranks the Phase 2 batch/ubatch space with
  the surrogate. Empty-cache quick probes are *provisional*
  observations (discounted by the surrogate, never certified), the
  baseline is the median of what was measured, and probe cost is
  stated as assumed-equal because the sweep does not time quick
  probes per combo. A combo already seen (measured or failed) is
  never re-suggested; a failed probe is unmeasured, never zero.
- :func:`score_depth_record` scores a depth-confirm record per depth
  with the multi-objective weights. Headroom and load time are only
  scored when the caller measured them — absent, they are flagged
  missing and no certified scoring winner is named. Nothing is
  invented to fill the table. Scoring never upgrades a provisional
  record, and a depth disagreement is reported, not averaged.
- :class:`ClockSampler` samples ``nvidia-smi`` clocks *during* a
  finalist's depth probe, in the CSV shape the Basalt lane captures
  (``clocks.sm,clocks.max.sm,temperature.gpu`` plus the throttle mask
  here; the lane itself appends power/bus/utilization.gpu), so the
  clamp gate judges the window the probe
  actually ran in. Absent/malformed samples read ``unknown``.
"""

from __future__ import annotations

import math
import statistics
import subprocess
import tempfile
import threading
from collections.abc import Callable, Mapping, Sequence
from pathlib import Path
from types import TracebackType
from typing import Any

from tools.autotune.models import SurrogateCandidate, SurrogateObservation
from tools.autotune.multi_objective import (
    CandidateMeasurement,
    ObjectiveWeights,
    score_candidates,
)
from tools.autotune.surrogate import rank_candidates
from tools.autotune.telemetry import ProbeTelemetry, telemetry_from_samples

#: The nvidia-smi query shape: the Basalt sampler's sm/max/temp head, plus the throttle mask.
#:
#: THE MASK IS COLUMN 4 BECAUSE A THERMAL SHARE MUST EXPLAIN A LOW CLOCK (2026-12-23, Dell
#: `model autotune 17 18`).  With only sm/max/temp there were no bits to read, so the gate judged
#: a window on its LEVEL alone: all three finalists of a row that had just CERTIFIED with
#: `SW Thermal Slowdown held for 90/158 samples (56%)` were refused as "clock clamped: working
#: stretch 39% of max", and both rows' depth records came back PROVISIONAL.  The autotune arms
#: already honour that share (v238-v240, Wayne's ruling); the depth gate was the one reader still
#: insisting the card could not have been hot.  Column 4 is where `clamp_evidence` looks.
SMI_QUERY = "clocks.sm,clocks.max.sm,temperature.gpu,clocks_throttle_reasons.active"


def parse_combo(name: str) -> tuple[int, int]:
    """Parse a Phase 2 ``batch:ubatch`` combo name; raise on nonsense."""
    batch, sep, ubatch = str(name).partition(":")
    if not sep or not batch.isdigit() or not ubatch.isdigit():
        raise ValueError(f"combo must be batch:ubatch positive integers, got {name!r}")
    pair = (int(batch), int(ubatch))
    if pair[0] <= 0 or pair[1] <= 0:
        raise ValueError(f"combo must be batch:ubatch positive integers, got {name!r}")
    return pair


def suggest_next_combo(
    space: Sequence[str],
    measured: Mapping[str, float],
    *,
    seen: Sequence[str] = (),
) -> dict[str, Any]:
    """Surrogate suggestion for the next Phase 2 combo to probe.

    ``measured`` maps combo -> quick-probe tps (provisional evidence);
    ``seen`` lists combos already attempted, including failures.
    Returns a JSON-ready dict whose ``recommended`` is a combo in
    ``space`` that is neither measured nor seen, or ``None`` when the
    space is exhausted or nothing has been measured yet (no honest
    scale to predict on — the caller keeps its greedy order).
    """
    combos = list(dict.fromkeys(space))
    for combo in combos:
        parse_combo(combo)
    usable: dict[str, float] = {}
    for combo, tps in measured.items():
        parse_combo(combo)
        if isinstance(tps, bool) or not isinstance(tps, (int, float)):
            continue
        if math.isfinite(float(tps)) and float(tps) > 0.0 and combo in combos:
            usable[combo] = float(tps)
    seen_set = {c for c in seen if c in combos}
    notes = [
        "quick probes are provisional observations, discounted by the surrogate",
        "probe cost assumed equal per combo (sweep does not time quick probes)",
    ]
    if not combos or not usable:
        return {
            "recommended": None,
            "baseline_tps": None,
            "incumbent_tps": None,
            "measured": len(usable),
            "seen": len(seen_set),
            "notes": [*notes, "nothing measured yet; no surrogate scale"],
            "predictions": [],
        }
    candidates = [
        SurrogateCandidate(
            name=combo,
            features={
                "log2_batch": math.log2(parse_combo(combo)[0]),
                "log2_ubatch": math.log2(parse_combo(combo)[1]),
            },
        )
        for combo in combos
    ]
    observations = [
        SurrogateObservation(name=combo, mean_tps=tps, certified=False) for combo, tps in sorted(usable.items())
    ]
    observations += [
        SurrogateObservation(name=combo, mean_tps=None, certified=False) for combo in sorted(seen_set - set(usable))
    ]
    baseline = float(statistics.median(usable.values()))
    ranking = rank_candidates(candidates, observations, baseline_tps=baseline)
    recommended = next(
        (p.name for p in ranking.predictions if p.name not in usable and p.name not in seen_set),
        None,
    )
    return {
        "recommended": recommended,
        "baseline_tps": baseline,
        "incumbent_tps": ranking.incumbent_tps,
        "measured": len(usable),
        "seen": len(seen_set),
        "certified_used": ranking.certified_used,
        "provisional_discounted": ranking.provisional_discounted,
        "unmeasured_ignored": ranking.unmeasured_ignored,
        "notes": [*notes, "baseline is the median measured quick-probe tps", *ranking.notes],
        "predictions": [p.model_dump() for p in ranking.predictions],
    }


def parse_measured_spec(text: str) -> dict[str, float]:
    """Parse ``2048:512=123.4,1024:256=99`` into a combo -> tps map."""
    out: dict[str, float] = {}
    for part in str(text).split(","):
        part = part.strip()
        if not part:
            continue
        combo, sep, raw = part.partition("=")
        if not sep:
            raise ValueError(f"measured entry must be combo=tps, got {part!r}")
        parse_combo(combo.strip())
        try:
            out[combo.strip()] = float(raw)
        except ValueError:
            raise ValueError(f"measured tps must be numeric, got {part!r}") from None
    return out


def parse_name_float_spec(text: str, *, label: str) -> dict[str, float]:
    """Parse ``name=value,...`` float specs (headroom bytes, load s)."""
    out: dict[str, float] = {}
    for part in str(text).split(","):
        part = part.strip()
        if not part:
            continue
        name, sep, raw = part.partition("=")
        if not sep or not name.strip():
            raise ValueError(f"{label} entry must be name=value, got {part!r}")
        try:
            out[name.strip()] = float(raw)
        except ValueError:
            raise ValueError(f"{label} value must be numeric, got {part!r}") from None
    return out


def parse_fits_spec(text: str) -> dict[str, bool]:
    """Parse ``name=yes|no,...`` memory-fit specs."""
    out: dict[str, bool] = {}
    for part in str(text).split(","):
        part = part.strip()
        if not part:
            continue
        name, sep, raw = part.partition("=")
        value = raw.strip().lower()
        if not sep or not name.strip() or value not in ("yes", "no", "true", "false"):
            raise ValueError(f"fits entry must be name=yes|no, got {part!r}")
        out[name.strip()] = value in ("yes", "true")
    return out


def _per_name(value: Mapping[str, Any] | float | bool | None, name: str) -> Any:
    if isinstance(value, Mapping):
        return value.get(name)
    return value


def score_depth_record(
    record: Mapping[str, Any],
    *,
    headroom_bytes: Mapping[str, float] | float | None = None,
    load_time_s: Mapping[str, float] | float | None = None,
    fits_memory: Mapping[str, bool] | bool | None = None,
    weights: ObjectiveWeights | None = None,
) -> dict[str, Any]:
    """Multi-objective scoring of a depth-confirm record, per depth.

    pp/tg come from the record's own measured candidates. Headroom and
    load time score only when supplied; absent they stay missing and
    block a certified scoring winner (named, never invented). Fit is
    taken from the caller, else derived only from the fact a finalist
    was actually measured at depth (the probe loaded and ran), else
    unknown. A provisional or clock-clamped finalist is excluded from
    the certified scoring ranking with the reason named.
    """
    per_depth = record.get("per_depth")
    if not isinstance(per_depth, Mapping) or not per_depth:
        raise ValueError("depth record carries no per_depth candidates to score")
    telemetry = record.get("telemetry")
    telemetry_map: Mapping[str, Any] = telemetry if isinstance(telemetry, Mapping) else {}
    record_provisional = record.get("status") != "certified"
    measurements: list[CandidateMeasurement] = []
    for depth_key in sorted(per_depth, key=lambda d: int(d)):
        entry = per_depth[depth_key]
        candidates = entry.get("candidates") if isinstance(entry, Mapping) else None
        if not isinstance(candidates, list):
            continue
        for cand in candidates:
            if not isinstance(cand, Mapping) or not isinstance(cand.get("name"), str):
                continue
            name = cand["name"]
            pp = cand.get("pp_mean_tps")
            tg = cand.get("mean_tps")
            fits = _per_name(fits_memory, name)
            if fits is None and (pp is not None or tg is not None):
                fits = True  # measured at depth: the probe demonstrably ran
            tele = telemetry_map.get(name)
            clamped = isinstance(tele, Mapping) and tele.get("status") == "clamped"
            measurements.append(
                CandidateMeasurement(
                    name=name,
                    depth=int(depth_key),
                    pp_tps=pp if isinstance(pp, (int, float)) else None,
                    tg_tps=tg if isinstance(tg, (int, float)) else None,
                    memory_headroom_bytes=_per_name(headroom_bytes, name),
                    load_time_s=_per_name(load_time_s, name),
                    fits_memory=fits,
                    provisional=record_provisional or clamped,
                )
            )
    if not measurements:
        raise ValueError("depth record carries no scoreable candidates")
    result = score_candidates(measurements, weights=weights)
    notes = [
        "scoring is per depth, never pooled or averaged across depths",
        "scoring never upgrades a provisional depth record",
    ]
    if headroom_bytes is None:
        notes.append("memory headroom unmeasured; flagged missing, not invented")
    if load_time_s is None:
        notes.append("load time unmeasured; flagged missing, not invented")
    return {
        "status": record.get("status"),
        "depth_disagreement": result.depth_disagreement,
        "disagreement_reasons": list(result.disagreement_reasons),
        "winners_by_depth": {str(d): w for d, w in result.winners_by_depth.items()},
        "scoring": result.as_dict(),
        "notes": notes,
    }


def _smi_runner(smi: str) -> Callable[[], str]:
    def run() -> str:
        proc = subprocess.run(
            [smi, f"--query-gpu={SMI_QUERY}", "--format=csv,noheader,nounits"],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="strict",
            check=False,
            shell=False,
            timeout=5,
        )
        return proc.stdout

    return run


class ClockSampler:
    """Sample nvidia-smi clocks during a probe; judge with the clamp gate.

    Fail-soft by construction: a missing/failing ``nvidia-smi`` yields
    no samples and telemetry ``unknown`` — never a fabricated clock.
    ``runner`` is injectable for tests and must return one captured
    CSV row (``sm, max, temp``; spaces are stripped, matching the
    Basalt lane sampler).
    """

    def __init__(
        self,
        *,
        smi: str = "nvidia-smi",
        interval_s: float = 1.0,
        runner: Callable[[], str] | None = None,
    ) -> None:
        if isinstance(interval_s, bool) or not math.isfinite(interval_s) or interval_s <= 0:
            raise ValueError("interval_s must be a positive finite number")
        self._interval_s = float(interval_s)
        self._runner = runner or _smi_runner(smi)
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._path: Path | None = None
        self._telemetry = ProbeTelemetry(status="unknown", reason="sampler not run")

    def _poll(self) -> None:
        assert self._path is not None
        while not self._stop.is_set():
            try:
                row = self._runner().strip().replace(" ", "")
            except Exception:  # noqa: BLE001 - absent smi is unknown, never fabricated
                row = ""
            if row:
                with self._path.open("a", encoding="utf-8") as handle:
                    handle.write(row.splitlines()[0] + "\n")
            self._stop.wait(self._interval_s)

    def __enter__(self) -> ClockSampler:
        handle = tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", suffix=".csv", delete=False)
        handle.close()
        self._path = Path(handle.name)
        self._thread = threading.Thread(target=self._poll, daemon=True)
        self._thread.start()
        return self

    def __exit__(
        self,
        exc_type: type[BaseException] | None,
        exc: BaseException | None,
        tb: TracebackType | None,
    ) -> None:
        self._stop.set()
        if self._thread is not None:
            self._thread.join(timeout=10)
        if self._path is not None:
            self._telemetry = telemetry_from_samples(self._path)
            self._path.unlink(missing_ok=True)
            self._path = None

    @property
    def telemetry(self) -> ProbeTelemetry:
        """Telemetry for the sampled window (unknown until sampled)."""
        return self._telemetry
