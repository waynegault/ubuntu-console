"""Per-phase launch cost from retained autotune sweep logs.

WHY THIS EXISTS.  A row's cost is not the number of *measurements*: every
configuration change relaunches ``llama-server``, so a launch pays a model load
(60 s to 5+ minutes on a 58 GiB file).  Choosing between "fewer configurations"
and "fewer loads" therefore needs the launch ledger, not the protocol diagram.
The sweep already logs both, so this reads them back rather than asking for a new
run.

WHAT IT COUNTS, AND WHAT IT REFUSES TO PRETEND.  Launches are attributed to the
phase whose header precedes them, using the result lines the log actually writes.
The ledger's ground truth is the sweep's own CUDA cycle counter (``cycles: A → B``),
so ``unattributed`` is reported whenever the counted launches fall short.  It is
never folded into a phase and never silently dropped: a parser that quietly loses
half the launches would make a cost argument out of a bug.

Load waits are the ``... still loading (Ns / Ms)`` lines; the maximum N in each
contiguous run is that launch's wait.  The sum is a floor, not a total — a launch
that loads without printing is not visible here.
"""

from __future__ import annotations

import re
from pathlib import Path
from typing import Any

from pydantic import BaseModel, ConfigDict, Field, field_validator

_PHASE_RE = re.compile(r"^\s*─+\s*(?P<name>.+?)\s*─+\s*$")
_LOADING_RE = re.compile(r"^\s+\.\.\. still loading \((?P<secs>\d+)s / (?P<cap>\d+)s\)\s*$")
_CYCLES_RE = re.compile(r"^\s*cycles:\s+(?P<start>\d+)\s*→\s+(?P<end>\d+)")
_TIME_RE = re.compile(r"^\s*time:\s+.*\((?P<mins>\d+)m (?P<secs>\d+)s\)")

# One launch each.  Every pattern is a RESULT line (or the announcement of a
# launch whose result is printed later); warm-up banners are excluded because
# they precede a launch already counted, and counting both would inflate a phase.
_LAUNCH_PATTERNS: tuple[re.Pattern[str], ...] = (
    # Anchored to the tps figure: a probe's follow-up note ("Test 1: ctx ... is
    # BELOW the certified ...") is the SAME launch and must not be counted twice.
    re.compile(r"^\s+Test \d+: ctx [\d,]+ - [\d.]+ tps\s*$"),
    re.compile(r"^\s+combo \d+/\d+ - "),
    re.compile(r"^\s{2,}ctx [\d,]+ - "),
    # Same guard: "ngram block 4: faster but accepted 0 tokens — NOT recorded" is
    # the verdict on the launch counted by "ngram block 4: 33.13 tps ...".
    re.compile(r"^\s+(?:ngram|draft-mtp|draft-dflash) block \d+: [\d.]+ tps"),
    re.compile(r"^\s+engram (?:on|off)\s*: "),
    re.compile(r"^\s+threads \d+: "),
    re.compile(r"^\s+sample \d+: ttft "),
    re.compile(r"^\s+certifying profile \d+"),
    re.compile(r"^\s+spec-decode winner confirmed in-window"),
    re.compile(r"^\s+certified \(p1, "),
)

_PHASE_UNKNOWN = "(before any phase header)"
_ENGRAM_BOTH_RE = re.compile(r"^\s+engram on\s*:.*engram off:")


def _reject_bool(value: Any) -> Any:
    """Reject booleans where a count is required."""
    if isinstance(value, bool):
        raise ValueError("boolean values are not valid counts")
    return value


class PhaseCost(BaseModel):
    """Launches and load-wait seconds attributed to one phase of one sweep."""

    model_config = ConfigDict(extra="forbid")

    name: str
    launches: int = Field(ge=0)
    load_wait_s: int = Field(ge=0)

    @field_validator("launches", "load_wait_s", mode="before")
    @classmethod
    def _no_bool(cls, value: Any) -> Any:
        return _reject_bool(value)


class LogLedger(BaseModel):
    """Everything one sweep log says about where its launches went."""

    model_config = ConfigDict(extra="forbid")

    path: str
    duration_s: int | None = Field(default=None, ge=0)
    cycles_spent: int | None = Field(default=None, ge=0)
    launches: int = Field(ge=0)
    unattributed: int | None = None
    load_wait_s: int = Field(ge=0)
    phases: list[PhaseCost] = Field(default_factory=list)


def _normalise_phase(name: str) -> str:
    """Collapse a phase header to its stable prefix.

    ``Phase 2: beam search at ctx=262144`` is the same phase as ``at ctx=1048576``,
    and a parenthesised tail (the recorded count, the workload) is detail rather
    than identity — so both are cut, or the cost table splits one phase per row.
    """
    head = re.split(r"\s+at ctx=|\s+\(", name, maxsplit=1)[0]
    return head.rstrip(" :-") or name.strip()


def parse_log_text(text: str, *, path: str = "") -> LogLedger:
    """Parse one sweep log's text into a :class:`LogLedger`."""
    phase = _PHASE_UNKNOWN
    launches: dict[str, int] = {}
    waits: dict[str, int] = {}
    cycles_total = 0
    cycles_seen = False
    duration_total = 0
    duration_seen = False
    run_peak = 0

    def flush_wait() -> None:
        nonlocal run_peak
        if run_peak:
            waits[phase] = waits.get(phase, 0) + run_peak
        run_peak = 0

    for raw in text.splitlines():
        line = raw.rstrip()

        header = _PHASE_RE.match(line)
        if header:
            flush_wait()
            phase = _normalise_phase(header.group("name"))
            launches.setdefault(phase, launches.get(phase, 0))
            waits.setdefault(phase, waits.get(phase, 0))
            continue

        loading = _LOADING_RE.match(line)
        if loading:
            run_peak = max(run_peak, int(loading.group("secs")))
            continue
        flush_wait()

        cyc = _CYCLES_RE.match(line)
        if cyc:
            # One line per ROW, so a multi-row log must sum its deltas: taking the
            # last one would price both rows at the second row's spend.
            cycles_total += int(cyc.group("end")) - int(cyc.group("start"))
            cycles_seen = True
            continue

        timed = _TIME_RE.match(line)
        if timed:
            duration_total += int(timed.group("mins")) * 60 + int(timed.group("secs"))
            duration_seen = True
            continue

        matches = sum(1 for pattern in _LAUNCH_PATTERNS if pattern.match(line))
        if matches and _ENGRAM_BOTH_RE.match(line):
            # One line reports BOTH arms, and each arm was its own launch.
            matches += 1
        if matches:
            launches[phase] = launches.get(phase, 0) + matches

    flush_wait()

    total = sum(launches.values())
    spent = cycles_total if cycles_seen else None
    phases = [
        PhaseCost(name=name, launches=count, load_wait_s=waits.get(name, 0))
        for name, count in sorted(launches.items(), key=lambda kv: (-kv[1], kv[0]))
        if count or waits.get(name)
    ]
    return LogLedger(
        path=path,
        duration_s=duration_total if duration_seen else None,
        cycles_spent=spent,
        launches=total,
        unattributed=(spent - total) if spent is not None else None,
        load_wait_s=sum(waits.values()),
        phases=phases,
    )


def parse_log(path: Path) -> LogLedger:
    """Parse one sweep log file."""
    return parse_log_text(path.read_text(encoding="utf-8", errors="replace"), path=str(path))


def aggregate(ledgers: list[LogLedger]) -> LogLedger:
    """Sum several ledgers into one, so a fleet of logs reads as one cost picture."""
    launches: dict[str, int] = {}
    waits: dict[str, int] = {}
    for ledger in ledgers:
        for phase in ledger.phases:
            launches[phase.name] = launches.get(phase.name, 0) + phase.launches
            waits[phase.name] = waits.get(phase.name, 0) + phase.load_wait_s
    spent = [ledger.cycles_spent for ledger in ledgers if ledger.cycles_spent is not None]
    durations = [ledger.duration_s for ledger in ledgers if ledger.duration_s is not None]
    total = sum(launches.values())
    spent_total = sum(spent) if spent else None
    return LogLedger(
        path=f"{len(ledgers)} log(s)",
        duration_s=sum(durations) if durations else None,
        cycles_spent=spent_total,
        launches=total,
        unattributed=(spent_total - total) if spent_total is not None else None,
        load_wait_s=sum(waits.values()),
        phases=[
            PhaseCost(name=name, launches=count, load_wait_s=waits.get(name, 0))
            for name, count in sorted(launches.items(), key=lambda kv: (-kv[1], kv[0]))
        ],
    )


def render(ledger: LogLedger) -> str:
    """Render a ledger as fixed-width text (one line per phase)."""
    lines = [f"{ledger.path}"]
    if ledger.duration_s is not None:
        lines.append(f"  duration     {ledger.duration_s // 60}m {ledger.duration_s % 60}s")
    if ledger.cycles_spent is not None:
        lines.append(f"  cycles spent {ledger.cycles_spent}")
    lines.append(f"  launches     {ledger.launches} counted")
    if ledger.unattributed is not None:
        lines.append(f"  unattributed {ledger.unattributed} (cycles not matched to a phase line)")
    lines.append(f"  load wait    {ledger.load_wait_s}s (sum of each run's longest 'still loading')")
    width = max((len(p.name) for p in ledger.phases), default=0)
    for phase in ledger.phases:
        lines.append(f"    {phase.name:<{width}}  {phase.launches:>3} launches  {phase.load_wait_s:>5}s waiting")
    return "\n".join(lines)


def log_paths(directory: Path, explicit: list[Path] | None = None) -> list[Path]:
    """The logs to read: the named ones, else every ``*.log`` in *directory*."""
    if explicit:
        return list(explicit)
    if not directory.is_dir():
        return []
    return sorted(directory.glob("*.log"))
