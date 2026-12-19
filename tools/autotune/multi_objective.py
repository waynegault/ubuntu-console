"""Multi-objective, depth-aware scoring for autotune finalists.

Confirmation so far ranks on decode (tg) alone. That ignores prefill
(pp), memory headroom and load time, and on Wayne's ASUS the tg winner
itself flips with context depth: base won at depth 0 (266.1 vs
257.5 tps) while q8 KV cache nominally won at depth 8192 (200.4 vs
197.7 tps, inside noise). A single tg number — or worse, an average
across depths — hides both facts. This module is the pure-logic slice
that scores all four objectives without hiding either:

- **Per depth, never pooled.** Measurements at different depths are
  different populations. Normalisation maxima/minima, weighted scores,
  Pareto frontiers and winners are computed inside one depth only.
  There is deliberately no cross-depth aggregate score: when the
  winner differs by depth, ``depth_disagreement`` says so and names
  each depth's winner instead of averaging the flip away.
- **Explicit weights.** :class:`ObjectiveWeights` carries the pp / tg /
  memory-headroom / load-time trade-off; the normalised weights used
  are reported back so a ranking can be audited against its weights.
- **Missing is flagged, never invented.** A missing, non-numeric,
  boolean, NaN, infinite or non-positive objective value is
  *unmeasured*: the candidate is named in ``missing_objectives``, gets
  no score, and enters neither the weighted ranking nor the Pareto
  frontier. No zero, mean or default is substituted.
- **Hard constraints gate certification.** A candidate that does not
  fit in memory (or whose fit is unknown), that is provisional, or
  that is scored below the minimum depth is excluded from the
  *certified* ranking and frontier, with the reason named. Its score
  may still be shown for diagnosis, labelled ineligible.
- **Pareto frontier alongside the weighted ranking**, so a candidate
  the weights rank second but nothing dominates stays visible.

Normalisation inside a depth: benefit objectives (pp, tg, headroom)
score ``value / best value at that depth``; load time scores
``fastest at that depth / value``. Scores are therefore relative to
the measured field at that depth, in ``(0, 1]`` — comparable within a
depth, meaningless across depths, which is the point.

Pure logic only: no probing, no I/O. Callers supply measurements
(:func:`measurements_from_depth_records` adapts depth-probe records;
headroom / load time / fit must come from the caller, never guessed).
"""

from __future__ import annotations

import math
from collections.abc import Sequence
from dataclasses import dataclass, field
from typing import Any

from tools.autotune.depth_probe import DepthProbeRecord

#: Objective names, in report order.
OBJECTIVES: tuple[str, ...] = ("pp_tps", "tg_tps", "memory_headroom_bytes", "load_time_s")

#: Objectives where larger is better; load time is the cost objective.
_BENEFIT: frozenset[str] = frozenset({"pp_tps", "tg_tps", "memory_headroom_bytes"})


def _measured(value: Any) -> float | None:
    """A usable objective value, or None when unmeasured.

    Booleans, non-numbers, NaN, infinities and non-positive values are
    unmeasured — never zero performance and never a fabricated number.
    """
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    out = float(value)
    return out if math.isfinite(out) and out > 0.0 else None


@dataclass(frozen=True)
class ObjectiveWeights:
    """Explicit pp/tg/headroom/load-time trade-off (need not sum to 1)."""

    pp_tps: float = 0.25
    tg_tps: float = 0.50
    memory_headroom_bytes: float = 0.15
    load_time_s: float = 0.10

    def normalised(self) -> dict[str, float]:
        """Weights scaled to sum to 1, validated; raises on nonsense."""
        raw = {name: getattr(self, name) for name in OBJECTIVES}
        for name, value in raw.items():
            if isinstance(value, bool) or not isinstance(value, (int, float)):
                raise ValueError(f"weight {name} must be a number, got {value!r}")
            if not math.isfinite(float(value)) or float(value) < 0.0:
                raise ValueError(f"weight {name} must be finite and >= 0, got {value!r}")
        total = sum(float(v) for v in raw.values())
        if total <= 0.0:
            raise ValueError("at least one objective weight must be positive")
        return {name: float(value) / total for name, value in raw.items()}


@dataclass(frozen=True)
class ScoringConstraints:
    """Hard gates for the certified ranking (never softened by score)."""

    #: Depths below this cannot certify (working depth, not empty ctx).
    min_depth: int = 0
    #: Unknown fit (fits_memory=None) excludes, same as not fitting.
    require_fits_memory: bool = True
    #: Provisional candidates (e.g. depth-confirm provisional) exclude.
    exclude_provisional: bool = True

    def validate(self) -> None:
        if isinstance(self.min_depth, bool) or not isinstance(self.min_depth, int) or self.min_depth < 0:
            raise ValueError("min_depth must be a non-negative integer")


@dataclass(frozen=True)
class CandidateMeasurement:
    """One candidate measured at one depth; None means unmeasured."""

    name: str
    depth: int
    pp_tps: float | None = None
    tg_tps: float | None = None
    memory_headroom_bytes: float | None = None
    load_time_s: float | None = None
    #: True only when known to fit; False/None both fail the fit gate.
    fits_memory: bool | None = None
    provisional: bool = False

    def objectives(self) -> dict[str, float | None]:
        return {name: _measured(getattr(self, name)) for name in OBJECTIVES}


@dataclass(frozen=True)
class CandidateScore:
    """One candidate's per-depth verdict: score, flags, eligibility."""

    name: str
    depth: int
    score: float | None
    components: dict[str, float] = field(default_factory=dict)
    missing_objectives: tuple[str, ...] = ()
    exclusion_reasons: tuple[str, ...] = ()

    @property
    def certified_eligible(self) -> bool:
        return self.score is not None and not self.exclusion_reasons

    def as_dict(self) -> dict[str, Any]:
        return {
            "name": self.name,
            "depth": self.depth,
            "score": self.score,
            "components": dict(self.components),
            "missing_objectives": list(self.missing_objectives),
            "exclusion_reasons": list(self.exclusion_reasons),
            "certified_eligible": self.certified_eligible,
        }


@dataclass(frozen=True)
class DepthScoring:
    """Scoring inside one depth population — nothing pooled across."""

    depth: int
    scores: tuple[CandidateScore, ...]
    certified_ranking: tuple[str, ...]
    pareto_frontier: tuple[str, ...]
    winner: str | None
    tie: bool = False

    def as_dict(self) -> dict[str, Any]:
        return {
            "depth": self.depth,
            "scores": [s.as_dict() for s in self.scores],
            "certified_ranking": list(self.certified_ranking),
            "pareto_frontier": list(self.pareto_frontier),
            "winner": self.winner,
            "tie": self.tie,
        }


@dataclass(frozen=True)
class MultiObjectiveResult:
    """Per-depth scoring plus the disagreement report (no aggregate)."""

    weights: dict[str, float]
    min_depth: int
    per_depth: tuple[DepthScoring, ...]
    winners_by_depth: dict[int, str | None]
    depth_disagreement: bool
    disagreement_reasons: tuple[str, ...] = ()

    def as_dict(self) -> dict[str, Any]:
        return {
            "weights": dict(self.weights),
            "min_depth": self.min_depth,
            "per_depth": [d.as_dict() for d in self.per_depth],
            "winners_by_depth": {str(d): w for d, w in self.winners_by_depth.items()},
            "depth_disagreement": self.depth_disagreement,
            "disagreement_reasons": list(self.disagreement_reasons),
        }


def _exclusions(m: CandidateMeasurement, constraints: ScoringConstraints) -> tuple[str, ...]:
    reasons: list[str] = []
    if m.depth < constraints.min_depth:
        reasons.append(f"depth {m.depth} below minimum certifying depth {constraints.min_depth}")
    if constraints.require_fits_memory and m.fits_memory is not True:
        reasons.append("does not fit in memory" if m.fits_memory is False else "memory fit unknown")
    if constraints.exclude_provisional and m.provisional is not False:
        reasons.append("provisional result excluded from certified ranking")
    return tuple(reasons)


def _dominates(a: dict[str, float], b: dict[str, float]) -> bool:
    """True when a is at least as good everywhere and better somewhere."""
    better_somewhere = False
    for name in OBJECTIVES:
        if name in _BENEFIT:
            if a[name] < b[name]:
                return False
            better_somewhere = better_somewhere or a[name] > b[name]
        else:
            if a[name] > b[name]:
                return False
            better_somewhere = better_somewhere or a[name] < b[name]
    return better_somewhere


def _score_depth(
    depth: int,
    measurements: Sequence[CandidateMeasurement],
    weights: dict[str, float],
    constraints: ScoringConstraints,
) -> DepthScoring:
    objectives = {m.name: m.objectives() for m in measurements}
    complete: dict[str, dict[str, float]] = {
        name: {k: v for k, v in vals.items() if v is not None}
        for name, vals in objectives.items()
        if all(v is not None for v in vals.values())
    }
    # Normalisation reference is this depth's complete field only.
    reference: dict[str, float] = {}
    for objective in OBJECTIVES:
        present = [vals[objective] for vals in complete.values()]
        if present:
            reference[objective] = max(present) if objective in _BENEFIT else min(present)

    scores: list[CandidateScore] = []
    for m in measurements:
        vals = objectives[m.name]
        missing = tuple(name for name in OBJECTIVES if vals[name] is None)
        reasons = list(_exclusions(m, constraints))
        if missing:
            reasons.append("unmeasured objective(s): " + ", ".join(missing))
        components: dict[str, float] = {}
        score: float | None = None
        if not missing:
            for objective in OBJECTIVES:
                value = complete[m.name][objective]
                components[objective] = (
                    value / reference[objective] if objective in _BENEFIT else reference[objective] / value
                )
            score = sum(weights[name] * components[name] for name in OBJECTIVES)
        scores.append(
            CandidateScore(
                name=m.name,
                depth=depth,
                score=score,
                components=components,
                missing_objectives=missing,
                exclusion_reasons=tuple(reasons),
            )
        )

    eligible = [s for s in scores if s.certified_eligible]
    ranked = sorted(eligible, key=lambda s: (-(s.score or 0.0), s.name))
    tie = len(ranked) > 1 and ranked[0].score == ranked[1].score
    winner = ranked[0].name if ranked and not tie else None

    frontier: list[str] = []
    eligible_values = {s.name: complete[s.name] for s in eligible}
    for name in sorted(eligible_values):
        if not any(_dominates(other, eligible_values[name]) for other_name, other in eligible_values.items()
                   if other_name != name):
            frontier.append(name)

    return DepthScoring(
        depth=depth,
        scores=tuple(scores),
        certified_ranking=tuple(s.name for s in ranked),
        pareto_frontier=tuple(frontier),
        winner=winner,
        tie=tie,
    )


def score_candidates(
    measurements: Sequence[CandidateMeasurement],
    *,
    weights: ObjectiveWeights | None = None,
    constraints: ScoringConstraints | None = None,
) -> MultiObjectiveResult:
    """Score candidates per depth: weighted ranking + Pareto frontier.

    Every candidate named at any depth is reported at every depth: a
    candidate with no measurement at a depth is flagged unmeasured
    there rather than silently dropped. Duplicate (name, depth)
    measurements raise — two populations must not be merged by fiat.
    """
    chosen_weights = (weights or ObjectiveWeights()).normalised()
    chosen_constraints = constraints or ScoringConstraints()
    chosen_constraints.validate()
    if not measurements:
        raise ValueError("multi-objective scoring needs at least one measurement")

    seen: set[tuple[str, int]] = set()
    by_depth: dict[int, dict[str, CandidateMeasurement]] = {}
    names: list[str] = []
    for m in measurements:
        if not isinstance(m.name, str) or not m.name.strip():
            raise ValueError("candidate name must be a non-empty string")
        if isinstance(m.depth, bool) or not isinstance(m.depth, int) or m.depth < 0:
            raise ValueError("depth must be a non-negative integer")
        key = (m.name, m.depth)
        if key in seen:
            raise ValueError(f"duplicate measurement for {m.name!r} at depth {m.depth}")
        seen.add(key)
        if m.name not in names:
            names.append(m.name)
        by_depth.setdefault(m.depth, {})[m.name] = m

    per_depth: list[DepthScoring] = []
    for depth in sorted(by_depth):
        rows = [by_depth[depth].get(name) or CandidateMeasurement(name=name, depth=depth) for name in names]
        per_depth.append(_score_depth(depth, rows, chosen_weights, chosen_constraints))

    winners = {d.depth: d.winner for d in per_depth}
    named_winners = {w for w in winners.values() if w is not None}
    reasons: list[str] = []
    if len(named_winners) > 1:
        detail = ", ".join(f"depth {d}: {w!r}" for d, w in sorted(winners.items()) if w is not None)
        reasons.append(f"winner differs by depth ({detail}); reported per depth, not averaged")
    for d in per_depth:
        if d.tie:
            reasons.append(f"exact score tie at depth {d.depth}; no winner named there")
        elif d.winner is None and len(per_depth) > 1:
            reasons.append(f"no certified winner at depth {d.depth}")
    disagreement = len(named_winners) > 1 or (len(per_depth) > 1 and any(w is None for w in winners.values()))

    return MultiObjectiveResult(
        weights=chosen_weights,
        min_depth=chosen_constraints.min_depth,
        per_depth=tuple(per_depth),
        winners_by_depth=winners,
        depth_disagreement=disagreement,
        disagreement_reasons=tuple(reasons),
    )


def measurements_from_depth_records(
    name: str,
    records: Sequence[DepthProbeRecord],
    *,
    memory_headroom_bytes: float | None = None,
    load_time_s: float | None = None,
    fits_memory: bool | None = None,
    provisional: bool = False,
) -> list[CandidateMeasurement]:
    """Adapt depth-probe pp/tg records for one candidate.

    Headroom, load time and fit are candidate-level facts the probe
    does not measure; they pass through exactly as supplied (None
    stays unmeasured and will be flagged, never invented). A depth
    with only a tg row keeps pp unmeasured.
    """
    by_depth: dict[int, dict[str, float]] = {}
    for record in records:
        if record.test in ("pp", "tg"):
            by_depth.setdefault(record.depth, {})[record.test] = record.mean_tps
    return [
        CandidateMeasurement(
            name=name,
            depth=depth,
            pp_tps=tests.get("pp"),
            tg_tps=tests.get("tg"),
            memory_headroom_bytes=memory_headroom_bytes,
            load_time_s=load_time_s,
            fits_memory=fits_memory,
            provisional=provisional,
        )
        for depth, tests in sorted(by_depth.items())
    ]
