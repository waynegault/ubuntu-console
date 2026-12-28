"""Top-k interleaved confirmation: selection honesty for autotune finalists.

The sweep phases explore with cheap, noisy probes and then certify only the
winner. That verifies the winner's figure is stable; it does not verify the
winner actually beats the runner-up. The maximum of many noisy measurements
is biased upward (winner's curse), so a configuration can win the sweep by
drawing a lucky probe rather than by being fastest.

This module is the corrective step, kept as pure logic with no hardware
calls so it is fully unit-testable off-box: given the k finalist
configurations and a probe callable, re-measure every finalist in
interleaved rounds, take the median per candidate, and report the winner
together with its margin over the runner-up and whether that margin exceeds
the observed sample noise. A coin-flip win should look like one.

Interleaving matters as much as repetition. Sequential measurement confounds
the candidate with position in time (thermal drift, a degrading card), so
each round visits every candidate once, rotating the start position and
alternating direction per round; no candidate systematically measures first
or last. This is the same reasoning as the filled-vs-filled and
two-position rules elsewhere in autotune, applied to selection.

Failed, zero, negative or non-finite probes are unmeasured, never zero
performance: they count as failures and are excluded from the median,
matching the ``ttft_ms=0`` sentinel lesson recorded in the sweep.
"""

from __future__ import annotations

import math
import statistics
from collections.abc import Callable, Sequence

from tools.autotune.clocks import sample_spread
from tools.autotune.models import ConfirmationCandidateResult, ConfirmationResult

Probe = Callable[[str], float | None]
DepthProbe = Callable[[str, int], float | None]

#: Default context depths (tokens already in KV) for confirmation probes.
#: Depth 0 is the empty-context figure; 8192 is a realistic working depth.
#: Rows at different depths are different populations and are never mixed.
DEFAULT_PROBE_DEPTHS: tuple[int, ...] = (0, 8192)


def _round_order(candidates: Sequence[str], round_index: int) -> list[str]:
    """Return one round's visit order: rotated start, alternating direction.

    Rotation spreads the first/last positions across candidates over rounds;
    reversing on odd rounds breaks any residual monotone drift advantage.
    """
    n = len(candidates)
    start = round_index % n
    step = -1 if round_index % 2 == 1 else 1
    return [candidates[(start + step * offset) % n] for offset in range(n)]


def _validate_depth(depth: int) -> int:
    if isinstance(depth, bool) or not isinstance(depth, int) or depth < 0:
        raise ValueError("depth must be a non-negative integer")
    return depth


def confirm_top_k(
    candidates: Sequence[str],
    probe: Probe,
    *,
    rounds: int = 5,
    depth: int = 0,
) -> ConfirmationResult:
    """Re-measure *candidates* interleaved and select on median performance.

    ``probe(name)`` returns one decode-tps sample, or ``None`` when the probe
    failed to measure. Exceptions from the probe are treated the same way:
    a crashed launch is an unmeasured candidate, not a zero. ``rounds`` is
    the number of interleaved rounds (samples attempted per candidate);
    five matches the certification median-of-5 elsewhere in autotune.

    The winner is the highest median. ``margin_pct`` is its lead over the
    runner-up as a percentage of the runner-up median. ``margin_exceeds_noise``
    compares that margin with the candidates' trimmed sample spreads and
    with 2x the standard error of the median difference. That is a heuristic
    noise screen, not a significance test — it exists so a win inside the
    noise is labelled as one, and callers can demand more rounds instead of
    recording a coin flip as a finding.
    """
    names = list(candidates)
    if not names:
        raise ValueError("confirm_top_k needs at least one candidate")
    if len(set(names)) != len(names):
        raise ValueError("candidate names must be unique")
    if any(not name.strip() for name in names):
        raise ValueError("candidate names must be non-blank")
    if isinstance(rounds, bool) or not isinstance(rounds, int) or rounds < 1:
        raise ValueError("rounds must be a positive integer")
    depth = _validate_depth(depth)

    samples: dict[str, list[float]] = {name: [] for name in names}
    failures: dict[str, int] = {name: 0 for name in names}
    probe_order: list[str] = []

    for round_index in range(rounds):
        for name in _round_order(names, round_index):
            probe_order.append(name)
            try:
                value = probe(name)
            except Exception:
                value = None
            if (
                value is None
                or isinstance(value, bool)
                or not isinstance(value, (int, float))
                or not math.isfinite(value)
                or value <= 0.0
            ):
                failures[name] += 1
            else:
                samples[name].append(float(value))

    results: list[ConfirmationCandidateResult] = []
    for name in names:
        measured = samples[name]
        results.append(
            ConfirmationCandidateResult(
                name=name,
                samples=measured,
                failures=failures[name],
                median_tps=statistics.median(measured) if measured else None,
                mean_tps=statistics.fmean(measured) if measured else None,
                stddev_tps=statistics.pstdev(measured) if measured else None,
                trimmed_spread_pct=sample_spread(measured).trimmed_pct if measured else None,
                depth=depth,
            )
        )

    ranked = sorted(
        (r for r in results if r.median_tps is not None),
        key=lambda r: r.median_tps if r.median_tps is not None else 0.0,
        reverse=True,
    )
    if not ranked:
        return ConfirmationResult(
            winner=None,
            runner_up=None,
            margin_pct=None,
            margin_exceeds_noise=False,
            depth=depth,
            rounds=rounds,
            probe_order=probe_order,
            candidates=results,
        )

    winner = ranked[0]
    runner = ranked[1] if len(ranked) > 1 else None
    if runner is not None and winner.median_tps == runner.median_tps:
        return ConfirmationResult(
            winner=None,
            runner_up=runner.name,
            margin_pct=0.0,
            margin_exceeds_noise=False,
            depth=depth,
            rounds=rounds,
            probe_order=probe_order,
            candidates=results,
        )
    margin_pct: float | None = None
    exceeds = False
    if runner is not None and winner.median_tps is not None and runner.median_tps:
        margin_pct = (winner.median_tps - runner.median_tps) * 100.0 / runner.median_tps
        spread_noise = ((winner.trimmed_spread_pct or 0.0) + (runner.trimmed_spread_pct or 0.0)) / 4.0
        # Compared quantities are medians of n samples: noise on the
        # difference is ~2x its standard error (median SE ~1.253*sd/sqrt(n)),
        # not a single sample's CV -- reps must be able to shrink the screen.
        se_sq = 0.0
        for cand in (winner, runner):
            if cand.stddev_tps is not None and cand.median_tps and cand.samples:
                cv_pct = cand.stddev_tps * 100.0 / cand.median_tps
                se_sq += (1.253 * cv_pct / len(cand.samples) ** 0.5) ** 2
        cv_noise = 2.0 * se_sq**0.5
        exceeds = margin_pct > max(spread_noise, cv_noise)

    return ConfirmationResult(
        winner=winner.name,
        runner_up=runner.name if runner is not None else None,
        margin_pct=margin_pct,
        margin_exceeds_noise=exceeds,
        depth=depth,
        rounds=rounds,
        probe_order=probe_order,
        candidates=results,
    )


def confirm_top_k_at_depths(
    candidates: Sequence[str],
    probe: DepthProbe,
    *,
    rounds: int = 5,
    depths: Sequence[int] = DEFAULT_PROBE_DEPTHS,
) -> dict[int, ConfirmationResult]:
    """Confirm finalists separately at each context depth.

    ``probe(name, depth)`` measures decode tps with *depth* tokens already
    in the KV cache. Each depth gets its own interleaved confirmation and
    its own winner: a configuration fastest at empty context may collapse
    at working depth (KV-cache type especially), so depth rows are scored
    as distinct populations and never pooled into one median.
    """
    checked = [_validate_depth(d) for d in depths]
    if not checked:
        raise ValueError("depths must contain at least one depth")
    if len(set(checked)) != len(checked):
        raise ValueError("depths must be unique")
    results: dict[int, ConfirmationResult] = {}
    for d in checked:

        def at_depth(name: str, d: int = d) -> float | None:
            return probe(name, d)

        results[d] = confirm_top_k(candidates, at_depth, rounds=rounds, depth=d)
    return results
