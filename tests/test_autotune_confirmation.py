"""Hermetic tests for top-k interleaved confirmation (winner's-curse correction).

Pure logic only: the probe is a callable, so no GPU, server or WSL is
involved and every case runs identically on either box and in CI.
"""

from __future__ import annotations

import math
import random
from collections.abc import Callable, Iterator

import pytest

from tools.autotune import confirm_top_k
from tools.autotune.confirmation import confirm_top_k as confirm_direct


def _scripted(series: dict[str, list[float | None]]) -> tuple[Callable[[str], float | None], list[str]]:
    """Return a probe replaying per-candidate sample lists, plus its call log."""
    iterators: dict[str, Iterator[float | None]] = {name: iter(values) for name, values in series.items()}
    calls: list[str] = []

    def probe(name: str) -> float | None:
        calls.append(name)
        return next(iterators[name])

    return probe, calls


def test_median_selects_winner_and_reports_margin() -> None:
    probe, _ = _scripted(
        {
            "fast": [100.0, 102.0, 98.0, 101.0, 99.0],
            "slow": [80.0, 81.0, 79.0, 80.0, 82.0],
        }
    )
    result = confirm_top_k(["fast", "slow"], probe, rounds=5)
    assert result.winner == "fast"
    assert result.runner_up == "slow"
    assert result.margin_pct == pytest.approx(25.0)
    assert result.margin_exceeds_noise is True
    by_name = {c.name: c for c in result.candidates}
    assert by_name["fast"].median_tps == 100.0
    assert by_name["slow"].median_tps == 80.0
    assert by_name["fast"].failures == 0


def test_single_lucky_probe_does_not_win() -> None:
    """The winner's-curse case in miniature: one 140 among 90s loses to steady 100s."""
    probe, _ = _scripted(
        {
            "lucky": [140.0, 90.0, 91.0, 89.0, 90.0],
            "steady": [100.0, 101.0, 99.0, 100.0, 102.0],
        }
    )
    result = confirm_top_k(["lucky", "steady"], probe, rounds=5)
    assert result.winner == "steady"
    assert result.runner_up == "lucky"


def test_rounds_interleave_and_rotate_positions() -> None:
    probe, calls = _scripted({name: [50.0] * 4 for name in ("a", "b", "c")})
    result = confirm_top_k(["a", "b", "c"], probe, rounds=4)
    assert result.probe_order == calls
    # Every round visits every candidate exactly once.
    for start in range(0, len(calls), 3):
        assert sorted(calls[start : start + 3]) == ["a", "b", "c"]
    # No candidate is stuck first or last: each leads at least one round.
    leaders = {calls[start] for start in range(0, len(calls), 3)}
    assert leaders == {"a", "b", "c"}


def test_failed_and_zero_probes_are_unmeasured_not_zero() -> None:
    probe, _ = _scripted(
        {
            "flaky": [None, 0.0, -3.0, math.nan, 90.0],
            "dead": [None, None, None, None, None],
            "solid": [80.0, 80.0, 80.0, 80.0, 80.0],
        }
    )
    result = confirm_top_k(["flaky", "dead", "solid"], probe, rounds=5)
    by_name = {c.name: c for c in result.candidates}
    assert by_name["flaky"].samples == [90.0]
    assert by_name["flaky"].failures == 4
    assert by_name["dead"].median_tps is None
    assert by_name["dead"].failures == 5
    # The one surviving flaky sample still counts; dead cannot win on zeros.
    assert result.winner == "flaky"
    assert result.runner_up == "solid"


def test_probe_exception_counts_as_failure_not_crash() -> None:
    def probe(name: str) -> float | None:
        if name == "boom":
            raise RuntimeError("launch failed")
        return 70.0

    result = confirm_top_k(["boom", "ok"], probe, rounds=3)
    assert result.winner == "ok"
    assert result.runner_up is None
    assert result.margin_pct is None
    assert result.margin_exceeds_noise is False


def test_no_candidate_measured_has_no_winner() -> None:
    result = confirm_top_k(["a", "b"], lambda name: None, rounds=2)
    assert result.winner is None
    assert result.runner_up is None
    assert result.margin_pct is None
    assert all(c.median_tps is None for c in result.candidates)


def test_coin_flip_margin_is_labelled_inside_noise() -> None:
    """Near-identical medians with wide spreads: a win, but not a finding."""
    probe, _ = _scripted(
        {
            "a": [90.0, 110.0, 95.0, 105.0, 100.0],
            "b": [89.0, 109.0, 94.0, 104.0, 99.0],
        }
    )
    result = confirm_top_k(["a", "b"], probe, rounds=5)
    assert result.winner == "a"
    assert result.margin_pct == pytest.approx(100.0 / 99.0, rel=0.01)
    assert result.margin_exceeds_noise is False


def test_validation_rejects_empty_duplicate_and_bad_rounds() -> None:
    with pytest.raises(ValueError, match="at least one"):
        confirm_top_k([], lambda name: 1.0)
    with pytest.raises(ValueError, match="unique"):
        confirm_top_k(["a", "a"], lambda name: 1.0)
    with pytest.raises(ValueError, match="non-blank"):
        confirm_top_k([" "], lambda name: 1.0)
    with pytest.raises(ValueError, match="positive integer"):
        confirm_top_k(["a"], lambda name: 1.0, rounds=0)


def test_package_export_is_the_module_function() -> None:
    assert confirm_top_k is confirm_direct


def test_simulation_confirmation_recovers_true_best_more_often() -> None:
    """Seeded winner's-curse simulation.

    Five finalists, true decode rates 100/96/92/88/84 tps, probe noise
    sd 6 tps (the order of run-to-run variance the sweep records).
    Single-probe selection — the sweep's current explore step — picks the
    true best about 61% of the time; five interleaved confirmation rounds
    (median-of-5, the certification standard) recover it about 81% of the
    time. The confirmation costs more probes; that is the trade the design
    note prices per launch-minute. Deterministic: fixed seed, no hardware.
    """
    truth = {"a": 100.0, "b": 96.0, "c": 92.0, "d": 88.0, "e": 84.0}
    rng = random.Random(20261213)
    trials = 500
    single_wins = 0
    confirmed_wins = 0
    for _ in range(trials):
        single_wins += max(truth, key=lambda name: rng.gauss(truth[name], 6.0)) == "a"
        result = confirm_top_k(
            list(truth),
            lambda name: rng.gauss(truth[name], 6.0),
            rounds=5,
        )
        confirmed_wins += result.winner == "a"
    assert single_wins / trials == pytest.approx(0.612, abs=0.02)
    assert confirmed_wins / trials > single_wins / trials + 0.15
    assert confirmed_wins / trials > 0.75


def test_candidate_records_carry_depth_mean_and_stddev() -> None:
    probe, _ = _scripted({"a": [100.0, 110.0, 90.0], "b": [80.0, 80.0, 80.0]})
    result = confirm_top_k(["a", "b"], probe, rounds=3, depth=8192)
    assert result.depth == 8192
    by_name = {c.name: c for c in result.candidates}
    assert by_name["a"].depth == 8192
    assert by_name["a"].mean_tps == pytest.approx(100.0)
    assert by_name["a"].stddev_tps == pytest.approx(8.165, abs=0.01)
    assert by_name["b"].stddev_tps == 0.0


def test_depths_scored_separately_never_pooled() -> None:
    from tools.autotune import DEFAULT_PROBE_DEPTHS, confirm_top_k_at_depths

    assert DEFAULT_PROBE_DEPTHS == (0, 8192)
    rates = {("a", 0): 120.0, ("b", 0): 100.0, ("a", 8192): 60.0, ("b", 8192): 90.0}
    results = confirm_top_k_at_depths(["a", "b"], lambda name, depth: rates[(name, depth)], rounds=3)
    assert results[0].winner == "a"
    assert results[8192].winner == "b"
    assert all(c.depth == d for d, r in results.items() for c in r.candidates)


def test_depth_validation() -> None:
    from tools.autotune import confirm_top_k_at_depths

    with pytest.raises(ValueError, match="depth"):
        confirm_top_k(["a"], lambda name: 1.0, depth=-1)
    with pytest.raises(ValueError, match="depths"):
        confirm_top_k_at_depths(["a"], lambda name, depth: 1.0, depths=[])
    with pytest.raises(ValueError, match="unique"):
        confirm_top_k_at_depths(["a"], lambda name, depth: 1.0, depths=[0, 0])


def test_exact_tie_names_no_winner() -> None:
    result = confirm_top_k(["a", "b"], lambda name: 100.0, rounds=3)
    assert result.winner is None
    assert result.margin_pct == 0.0
    assert result.margin_exceeds_noise is False


def test_non_numeric_probe_values_are_failures_not_crashes() -> None:
    values = {"a": "fast", "b": 100.0}
    result = confirm_top_k(["a", "b"], lambda name: values[name], rounds=2)  # type: ignore[arg-type, return-value]  # deliberate non-numeric probe value
    assert result.winner == "b"
    assert {c.name: c.failures for c in result.candidates} == {"a": 2, "b": 0}


def test_rounds_must_be_real_int() -> None:
    import pytest
    with pytest.raises(ValueError):
        confirm_top_k(["a"], lambda name: 1.0, rounds=2.5)  # type: ignore[arg-type]


def test_confirmation_invariants_seeded_sweep() -> None:
    """Property sweep: winner median is max, margin/noise coherent."""
    import random
    rng = random.Random(20261218)
    for _ in range(200):
        names = [f"c{i}" for i in range(rng.randint(1, 5))]
        truth = {n: rng.uniform(50, 300) for n in names}

        def probe(name: str, t: dict[str, float] = truth) -> float:
            return t[name] * rng.uniform(0.9, 1.1)

        result = confirm_top_k(
            names,
            probe,
            rounds=rng.randint(1, 7),
        )
        medians = {c.name: c.median_tps for c in result.candidates if c.median_tps is not None}
        if result.winner is not None:
            assert medians[result.winner] == max(medians.values())
            if result.runner_up is not None:
                assert result.margin_pct is not None and result.margin_pct > 0
        if result.margin_exceeds_noise:
            assert result.winner is not None and result.margin_pct is not None and result.margin_pct > 0
