"""Retrospective analysis of completed autotune measurements.

Three questions can be answered from rows the sweep has already paid for, with no GPU
time and no protocol change:

(a) how wide a within-row spread this box actually produces, overall and per stratum —
    the noise floor that ``AUTOTUNE_SPREAD_WARN_PCT`` and ``AUTOTUNE_P2_STRICT_SPREAD_PCT``
    are currently asserted against rather than derived from;
(b) whether the second position sits systematically below the first, or differs
    symmetrically — the difference decides whether position drift is noise to be absorbed
    or a covariate to be controlled;
(c) what the p1-alone gate would have skipped, and what those skips would have cost.

The inputs are the registry (one row per model, holding the last saved measurement) and
the sweep logs (which hold every measurement, including the ones no save reached, and the
signed p1/p2 pair the registry keeps only as an absolute difference).

Nothing here changes a measurement or a threshold.  Each section states the n it rests on
and refuses a conclusion below :data:`MIN_N` — a small sample reported as a finding is the
failure this module exists to avoid.
"""

from __future__ import annotations

import json
import logging
import re
from collections import defaultdict
from collections.abc import Iterable, Sequence
from dataclasses import asdict, dataclass, field
from pathlib import Path

from pydantic import BaseModel, ConfigDict

logger = logging.getLogger(__name__)

#: Below this many rows a section reports its numbers and withholds the conclusion.
MIN_N = 10

_FLOAT_RE = re.compile(r"^[0-9]+(\.[0-9]+)?$")
_ROW_HEADER_RE = re.compile(r"^\[\d+/\d+\] model (\S+) \(row \d+, cyc (\d+)/(\d+)\)")
_POSITION_RE = re.compile(
    r"position drift ([0-9]+(?:\.[0-9]+)?)% \(p1=([0-9]+(?:\.[0-9]+)?) p2=([0-9]+(?:\.[0-9]+)?)\)"
)
_SPREAD_NOTE_RE = re.compile(
    r"note: sample spread ([0-9]+(?:\.[0-9]+)?)% over all (\d+) samples, "
    r"([0-9]+(?:\.[0-9]+)?)% over the middle"
)
_SAMPLES_LINE_RE = re.compile(r"^\s{2,}samples: ((?:[0-9]+(?:\.[0-9]+)?[ ]*)+)$")


def _opt_float(raw: str) -> float | None:
    """Return *raw* as a float, or ``None`` when it is not a plain non-negative number."""
    return float(raw) if _FLOAT_RE.match(raw) else None


def _opt_int(raw: str) -> int | None:
    """Return *raw* as an int, or ``None`` when it is not a plain non-negative integer."""
    return int(raw) if raw.isdigit() else None


class RowEvidence(BaseModel):
    """One registry row reduced to the columns the retrospective reads."""

    model_config = ConfigDict(extra="forbid")

    name: str
    tps: float | None = None
    spread_trimmed_pct: float | None = None
    drift_pct: float | None = None
    meas_state: str = ""
    ngl: int | None = None
    ctx: int = 0
    size_gb: float | None = None
    workload: str = ""
    build: str = ""

    @property
    def offload(self) -> str:
        """Full / partial / none, from the ``-ngl`` the row was certified with."""
        if self.ngl is None:
            return "unknown"
        if self.ngl >= 999:
            return "full"
        return "none" if self.ngl == 0 else "partial"

    @property
    def size_band(self) -> str:
        """Coarse weight-size band, so a dense 9 B and a 1 B are not pooled."""
        if self.size_gb is None:
            return "unknown"
        if self.size_gb < 1.0:
            return "sub-1G"
        if self.size_gb < 3.0:
            return "1-3G"
        if self.size_gb < 6.0:
            return "3-6G"
        return "6G+"

    @property
    def stratum(self) -> str:
        """The covariate cell a measurement is pooled in."""
        return f"{self.offload}/{self.size_band}"


class LogMeasurement(BaseModel):
    """One row block from a sweep log: what the instrument measured, as it measured it."""

    model_config = ConfigDict(extra="forbid")

    model: str
    cycles_at_start: int = 0
    cycles_budget: int = 0
    p1_tps: float | None = None
    p2_tps: float | None = None
    spread_full_pct: float | None = None
    spread_trimmed_pct: float | None = None
    samples: tuple[float, ...] = ()

    @property
    def drift_signed_pct(self) -> float | None:
        """``(p2 - p1) / p1 * 100`` — negative when the second position read lower."""
        if self.p1_tps is None or self.p2_tps is None or self.p1_tps <= 0.0:
            return None
        return round((self.p2_tps - self.p1_tps) * 100.0 / self.p1_tps, 2)


@dataclass(frozen=True)
class Stat:
    """A small distribution: enough to read a noise floor without implying precision."""

    n: int
    minimum: float
    median: float
    p90: float
    maximum: float

    def render(self) -> str:
        """One line, naming the sample it rests on."""
        return f"n={self.n} min={self.minimum:.2f} median={self.median:.2f} p90={self.p90:.2f} max={self.maximum:.2f}"


def summarise(values: Sequence[float]) -> Stat | None:
    """Summarise *values* (median and nearest-rank p90), or ``None`` when empty."""
    if not values:
        return None
    ordered = sorted(values)
    n = len(ordered)
    median = ordered[n // 2] if n % 2 == 1 else (ordered[n // 2 - 1] + ordered[n // 2]) / 2.0
    p90_index = min(n - 1, max(0, -(-9 * n // 10) - 1))
    return Stat(
        n=n,
        minimum=round(ordered[0], 2),
        median=round(median, 2),
        p90=round(ordered[p90_index], 2),
        maximum=round(ordered[-1], 2),
    )


def coefficient_of_variation_pct(samples: Sequence[float]) -> float | None:
    """``stdev / mean * 100`` for *samples*, or ``None`` when it is not computable.

    This is the statistic practitioners compare against llama-bench results; it is kept
    beside the trimmed spread so the two can be checked against each other rather than one
    silently replacing the other.
    """
    n = len(samples)
    if n < 2:
        return None
    mean = sum(samples) / n
    if mean <= 0.0:
        return None
    variance = sum((value - mean) ** 2 for value in samples) / (n - 1)
    return round((variance**0.5) * 100.0 / mean, 2)


def load_registry(path: Path) -> list[RowEvidence]:
    """Read the pipe-delimited registry into :class:`RowEvidence` rows.

    Raises :class:`OSError` when the file cannot be read: a missing registry is a wrong
    path, and reporting an empty analysis for it would be a silent failure.
    """
    text = path.read_text(encoding="utf-8", errors="replace")
    lines = [line.rstrip("\n") for line in text.splitlines() if line.strip()]
    if not lines:
        return []
    header = lines[0].lstrip("#").lstrip("|").split("|")
    rows: list[RowEvidence] = []
    for line in lines[1:]:
        fields = line.split("|")
        if len(fields) < len(header):
            logger.warning(
                "registry row has %d fields, header has %d — skipped: %s", len(fields), len(header), line[:60]
            )
            continue
        record = dict(zip(header, fields[1:]))
        rows.append(
            RowEvidence(
                name=record.get("file", ""),
                tps=_opt_float(record.get("tps", "")),
                spread_trimmed_pct=_opt_float(record.get("meas_spread_pct", "")),
                drift_pct=_opt_float(record.get("meas_drift_pct", "")),
                meas_state=record.get("meas_state", ""),
                ngl=_opt_int(record.get("gpu_layers", "")),
                ctx=_opt_int(record.get("ctx", "")) or 0,
                size_gb=_opt_float(record.get("size_gb", "")),
                workload=record.get("workload", ""),
                build=record.get("llama_build", ""),
            )
        )
    return rows


def scan_log(path: Path) -> list[LogMeasurement]:
    """Extract per-row measurement evidence from one sweep log.

    Each ``[n/N] model ...`` header starts a row block; the position pair, the spread note
    and the printed sample list that follow belong to it.  The last occurrence of the
    spread note in a block is the certification's (the descent prints one per rung).
    """
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        logger.warning("sweep log unreadable, skipped: %s", path, exc_info=True)
        return []
    blocks: list[LogMeasurement] = []
    current: LogMeasurement | None = None
    for line in text.splitlines():
        header = _ROW_HEADER_RE.match(line)
        if header:
            if current is not None:
                blocks.append(current)
            current = LogMeasurement(
                model=header.group(1),
                cycles_at_start=int(header.group(2)),
                cycles_budget=int(header.group(3)),
            )
            continue
        if current is None:
            continue
        position = _POSITION_RE.search(line)
        if position:
            current.p1_tps = float(position.group(2))
            current.p2_tps = float(position.group(3))
            continue
        note = _SPREAD_NOTE_RE.search(line)
        if note:
            current.spread_full_pct = float(note.group(1))
            current.spread_trimmed_pct = float(note.group(3))
            continue
        samples = _SAMPLES_LINE_RE.match(line)
        if samples:
            current.samples = tuple(float(value) for value in samples.group(1).split())
    if current is not None:
        blocks.append(current)
    return blocks


def scan_logs(directory: Path, pattern: str = "autotune-*.log") -> list[LogMeasurement]:
    """Scan every sweep log in *directory*, oldest first, and pool their row blocks."""
    if not directory.is_dir():
        logger.warning("sweep-log directory absent, no logs pooled: %s", directory)
        return []
    pooled: list[LogMeasurement] = []
    for path in sorted(directory.glob(pattern)):
        pooled.extend(scan_log(path))
    return pooled


@dataclass(frozen=True)
class SkipDecision:
    """One row's fate under the p1-alone gate, with the drift it actually showed."""

    model: str
    spread_trimmed_pct: float
    tps: float
    drift_pct: float | None


@dataclass
class GateBacktest:
    """What the p1-alone gate would have skipped, and the cost of skipping it."""

    strict_spread_pct: float
    floor_tps: float
    drift_bound_pct: float
    skipped: list[SkipDecision] = field(default_factory=list)
    verified: int = 0
    undecidable: int = 0

    @property
    def false_negatives(self) -> list[SkipDecision]:
        """Skipped rows whose position drift exceeded the demotion bound."""
        return [row for row in self.skipped if row.drift_pct is not None and row.drift_pct > self.drift_bound_pct]


def backtest_gate(
    rows: Iterable[RowEvidence],
    *,
    strict_spread_pct: float,
    floor_tps: float,
    drift_bound_pct: float,
) -> GateBacktest:
    """Replay the p1-alone gate over saved rows.

    The gate's terms are the ones ``scripts/autotune-model.sh`` states: trimmed spread at or
    below ``AUTOTUNE_P2_STRICT_SPREAD_PCT`` (inclusive), rate at or above the tps floor, and
    a clean p1 clock window.  The clock term is not persisted per row, so a row the spread
    and floor terms admit is counted as *skipped* and the clock term is named in the report
    as the missing evidence rather than assumed to have passed.
    """
    result = GateBacktest(
        strict_spread_pct=strict_spread_pct,
        floor_tps=floor_tps,
        drift_bound_pct=drift_bound_pct,
    )
    for row in rows:
        if row.spread_trimmed_pct is None or row.tps is None or row.tps <= 0.0:
            result.undecidable += 1
            continue
        if row.spread_trimmed_pct <= strict_spread_pct and row.tps >= floor_tps:
            result.skipped.append(
                SkipDecision(
                    model=row.name,
                    spread_trimmed_pct=row.spread_trimmed_pct,
                    tps=row.tps,
                    drift_pct=row.drift_pct,
                )
            )
        else:
            result.verified += 1
    return result


def spread_by_stratum(rows: Sequence[RowEvidence]) -> tuple[Stat | None, dict[str, Stat], int]:
    """Within-row trimmed spread: overall, per stratum, and how many rows lack it."""
    recorded = [row for row in rows if row.spread_trimmed_pct is not None]
    missing = len(rows) - len(recorded)
    grouped: dict[str, list[float]] = defaultdict(list)
    for row in recorded:
        spread = row.spread_trimmed_pct
        if spread is not None:
            grouped[row.stratum].append(spread)
    by_stratum = {key: stat for key, values in sorted(grouped.items()) if (stat := summarise(values)) is not None}
    return summarise([value for values in grouped.values() for value in values]), by_stratum, missing


def signed_drift(logs: Sequence[LogMeasurement]) -> list[tuple[int, float]]:
    """``(cycles_at_start, signed drift pct)`` for every row that logged both positions."""
    pairs: list[tuple[int, float]] = []
    for block in logs:
        signed = block.drift_signed_pct
        if signed is not None:
            pairs.append((block.cycles_at_start, signed))
    return pairs


def render_report(
    *,
    registry_path: Path,
    rows: Sequence[RowEvidence],
    logs: Sequence[LogMeasurement],
    backtest: GateBacktest,
    min_n: int = MIN_N,
) -> str:
    """Render the retrospective in the operator's language, with every denominator named."""
    out: list[str] = []
    add = out.append
    add("Autotune retrospective")
    add("=====================")
    add(f"registry: {registry_path}  ({len(rows)} row(s))")
    verified = [row for row in rows if row.meas_state in {"certified", "indicative"}]
    add(f"rows with a saved measurement: {len(verified)}")
    add(f"sweep log row-blocks pooled: {len(logs)}")
    add("")

    overall, by_stratum, missing = spread_by_stratum(rows)
    add("1. Within-row spread (trimmed: one low and one high sample dropped)")
    add("---------------------------------------------------------------")
    if overall is None:
        add("  no row carries a recorded spread — nothing to measure the noise floor with")
    else:
        add(f"  all rows: {overall.render()}")
        for stratum, stat in by_stratum.items():
            verdict = "" if stat.n >= min_n else "  (below the " + str(min_n) + "-row minimum)"
            add(f"  {stratum:<18} {stat.render()}{verdict}")
        add("")
        add(f"  {missing} of {len(rows)} row(s) record NO spread. A floor computed from the")
        add("  rest is a floor for the rows that happened to record one, not for the box.")
        if overall.n < min_n:
            add(f"  WITHHELD: n={overall.n} is below {min_n}; this distribution cannot set a threshold.")
    add("")

    pairs = signed_drift(logs)
    add("2. Second position against the first (signed: negative means p2 read lower)")
    add("--------------------------------------------------------------------------")
    if not pairs:
        add("  no log line carried both positions — the direction is not recoverable from these files")
    else:
        negatives = [value for _, value in pairs if value < 0.0]
        magnitudes = [abs(value) for _, value in pairs]
        signed_stat = summarise([value for _, value in pairs])
        if signed_stat is not None:
            add(f"  signed drift: {signed_stat.render()}")
        add(f"  p2 read LOWER in {len(negatives)} of {len(pairs)} rows")
        magnitude_stat = summarise(magnitudes)
        if magnitude_stat is not None:
            add(f"  |drift|: {magnitude_stat.render()}")
        early_stat = summarise([abs(value) for cycles, value in pairs if cycles < 30])
        late_stat = summarise([abs(value) for cycles, value in pairs if cycles >= 30])
        add(f"  |drift| with cycles_at_start < 30: {early_stat.render() if early_stat else 'n=0'}")
        add(f"  |drift| with cycles_at_start >= 30: {late_stat.render() if late_stat else 'n=0'}")
        if len(pairs) >= min_n:
            share_lower = round(100.0 * len(negatives) / len(pairs), 1)
            if share_lower >= 75.0:
                add("  READ: the second position sits below the first far more often than not —")
                add("  a one-sided drift, which is a covariate to control, not noise to average.")
            elif 25.0 <= share_lower <= 75.0:
                add("  READ: the difference is symmetric — consistent with noise, so a single")
                add("  position plus a spot-check is defensible.")
            else:
                add("  READ: the second position sits ABOVE the first far more often than not —")
                add("  a warm-up effect (the card is hotter for p1), not a decay over the sweep.")
        else:
            add(f"  WITHHELD: n={len(pairs)} is below {min_n}; direction is not yet a finding.")
    add("")

    add("3. Conditional-verification gate, replayed over the saved rows")
    add("------------------------------------------------------------")
    add(
        f"  gate: trimmed spread <= {backtest.strict_spread_pct:g}% AND rate >= "
        f"{backtest.floor_tps:g} tps AND a clean p1 clock window"
    )
    add(f"  would SKIP the second position: {len(backtest.skipped)} row(s)")
    add(f"  would still verify:              {backtest.verified} row(s)")
    add(f"  undecidable (no spread or no tps): {backtest.undecidable} row(s)")
    for row in backtest.skipped:
        drift = "no drift recorded" if row.drift_pct is None else f"{row.drift_pct:.2f}%"
        add(f"    - {row.model[:38]:<38} spread {row.spread_trimmed_pct:5.2f}%  tps {row.tps:7.2f}  drift {drift}")
    skipped_negatives = backtest.false_negatives
    add(f"  skips whose drift exceeded the {backtest.drift_bound_pct:g}% demotion bound: {len(skipped_negatives)}")
    for negative in skipped_negatives:
        add(f"    ! {negative.model[:38]:<38} drift {negative.drift_pct}%")
    add("  NOTE: the clock term is not persisted per row, so every count above assumes it")
    add("  passed. The gate cannot be fully replayed until it is recorded.")
    if len(backtest.skipped) < min_n:
        add(f"  WITHHELD: only {len(backtest.skipped)} row(s) would have been skipped; a")
        add(f"  false-negative rate needs at least {min_n} of them to mean anything.")
    add("")

    add("What would settle these questions")
    add("---------------------------------")
    gaps: list[str] = []
    if missing:
        gaps.append(
            f"- {missing} saved row(s) carry no meas_spread_pct: persist the winning sample set "
            "(it is already in /tmp/at-probe-$$.json) so every row can contribute."
        )
    if backtest.skipped and backtest.undecidable:
        gaps.append(
            f"- {backtest.undecidable} row(s) cannot enter the backtest at all; that selection "
            "bias is why the gate's false-negative rate is withheld."
        )
    gaps.append(
        "- persist the p1 in-window clock verdict per row, which is the one gate term the registry does not carry."
    )
    add("\n".join(gaps))
    return "\n".join(out)


def report_as_dict(
    *,
    registry_path: Path,
    rows: Sequence[RowEvidence],
    logs: Sequence[LogMeasurement],
    backtest: GateBacktest,
) -> dict[str, object]:
    """Machine-readable form of :func:`render_report`, for a caller that wants to diff runs."""
    overall, by_stratum, missing = spread_by_stratum(rows)
    pairs = signed_drift(logs)
    return {
        "registry": str(registry_path),
        "rows": len(rows),
        "logs": len(logs),
        "spread": {
            "overall": None if overall is None else asdict(overall),
            "by_stratum": {key: asdict(stat) for key, stat in by_stratum.items()},
            "missing": missing,
        },
        "second_position": {
            "pairs": len(pairs),
            "lower": sum(1 for _, value in pairs if value < 0.0),
            "signed": [value for _, value in pairs],
        },
        "gate": {
            "strict_spread_pct": backtest.strict_spread_pct,
            "floor_tps": backtest.floor_tps,
            "drift_bound_pct": backtest.drift_bound_pct,
            "skipped": [row.model for row in backtest.skipped],
            "verified": backtest.verified,
            "undecidable": backtest.undecidable,
            "false_negatives": [row.model for row in backtest.false_negatives],
        },
    }


def report_json(payload: dict[str, object]) -> str:
    """Serialise *payload* for the CLI's ``--json`` output."""
    return json.dumps(payload, indent=2, sort_keys=True)
