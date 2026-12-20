"""Hermetic tests for the Bayesian surrogate seam.

The simulation fixture is a 4-flag landscape whose recipe prior knows
the main effects but not the interactions — one strong clash pair the
prior cannot express. That is the stated use case, not a universal
claim: 300 seeded landscapes, probe noise sd 5 tps, greedy-by-prior
(batch top-budget, pick best observed) against sequential EI with a
posterior-mean final pick. Measured on this implementation
(2026-12-18): budget 8 greedy 132.22 tps / optimum 60.0%, surrogate
133.51 / 75.0%; budget 6 greedy 132.58 / 63.3%, surrogate 133.25 /
70.0%. An earlier prototype simulation reported larger gains
(133.19/69.3% vs 134.93/98.7% at budget 8); this implementation does
not reproduce those numbers and the test asserts only the honest,
smaller margin it actually achieves.
"""

from __future__ import annotations

import itertools
import math
import random
import statistics

import pytest

from tools.autotune import (
    RecipeRecord,
    RecipeRequest,
    SurrogateCandidate,
    SurrogateObservation,
    SurrogateRanking,
    assess_recipe_prior,
    rank_candidates,
    recommend_next,
)


def _candidate(name: str, **overrides: object) -> SurrogateCandidate:
    fields: dict[str, object] = {
        "name": name,
        "features": {"flash": 1.0, "q8kv": 0.0},
        "prior_mean_tps": 120.0,
        "prior_weight": 0.8,
    }
    fields.update(overrides)
    return SurrogateCandidate.model_validate(fields)


def test_weight_zero_claim_contributes_nothing() -> None:
    """A refused recipe (model mismatch, weight 0) must not move anything."""
    base = [_candidate("a", prior_weight=0.0, prior_mean_tps=120.0), _candidate("b")]
    inflated = [_candidate("a", prior_weight=0.0, prior_mean_tps=999.0), _candidate("b")]
    first = rank_candidates(base, baseline_tps=100.0)
    second = rank_candidates(inflated, baseline_tps=100.0)
    assert first.predictions == second.predictions
    refused = next(p for p in first.predictions if p.name == "a")
    assert refused.prior_mean_tps == 100.0


def test_model_mismatch_assessment_feeds_weight_zero() -> None:
    request = RecipeRequest(
        model="qwen/qwen4-35b-a3b", hardware="rtx-spark", os="wsl2",
        backend="llama-cpp", memory_gb=41, precision="q4-k-m", variant="vision-mtp",
    )
    rendered = RecipeRecord(
        recipe_id="qwen/qwen3.8-flash-next/rtx-spark/windows/llama-cpp/78gb/iq4-xs/vision-mtp",
        model="qwen/qwen3.8-flash-next", hardware="rtx-spark", os="windows",
        backend="llama-cpp", memory_gb=78, precision="iq4-xs", variant="vision-mtp",
        source_url="https://example.invalid/recipe", retrieved="2026-12-13",
    )
    assessment = assess_recipe_prior(request, rendered)
    assert assessment.similarity_weight == 0.0
    ranking = rank_candidates(
        [_candidate("a", prior_weight=assessment.similarity_weight, prior_mean_tps=500.0)],
        baseline_tps=100.0,
    )
    assert ranking.predictions[0].prior_mean_tps == 100.0


def test_prior_mean_and_sd_follow_weight_and_baseline() -> None:
    ranking = rank_candidates(
        [_candidate("full", prior_weight=1.0), _candidate("half", prior_weight=0.5)],
        baseline_tps=100.0,
        default_prior_sd_tps=10.0,
    )
    by_name = {p.name: p for p in ranking.predictions}
    assert by_name["full"].prior_mean_tps == pytest.approx(120.0)
    assert by_name["full"].prior_sd_tps == pytest.approx(10.0)
    assert by_name["half"].prior_mean_tps == pytest.approx(110.0)
    assert by_name["half"].prior_sd_tps == pytest.approx(10.0 * math.sqrt(1.5))


def test_baseline_from_certified_rows() -> None:
    ranking = rank_candidates(
        [_candidate("a", prior_weight=0.0), _candidate("b", prior_weight=0.0)],
        [SurrogateObservation(name="a", mean_tps=110.0, stddev_tps=2.0, certified=True)],
    )
    assert ranking.baseline_tps == pytest.approx(110.0)
    assert ranking.incumbent_tps == pytest.approx(110.0)
    assert ranking.certified_used == 1
    assert any("certified rows" in note for note in ranking.notes)


def test_posterior_pulls_toward_certified_row_and_shrinks_sd() -> None:
    candidates = [_candidate("a"), _candidate("b", features={"flash": 1.0, "q8kv": 1.0})]
    ranking = rank_candidates(
        candidates,
        [SurrogateObservation(name="a", mean_tps=140.0, stddev_tps=2.0, certified=True)],
        baseline_tps=100.0,
    )
    by_name = {p.name: p for p in ranking.predictions}
    assert by_name["a"].posterior_mean_tps > by_name["a"].prior_mean_tps
    assert by_name["a"].posterior_sd_tps < by_name["a"].prior_sd_tps
    # The unprobed neighbour sharing the flash flag learns something too.
    assert by_name["b"].posterior_mean_tps > by_name["b"].prior_mean_tps


def test_noise_comes_from_probe_stddev() -> None:
    candidates = [_candidate("a"), _candidate("b")]
    precise = rank_candidates(
        candidates,
        [SurrogateObservation(name="a", mean_tps=140.0, stddev_tps=0.5, certified=True)],
        baseline_tps=100.0,
    )
    noisy = rank_candidates(
        candidates,
        [SurrogateObservation(name="a", mean_tps=140.0, stddev_tps=20.0, certified=True)],
        baseline_tps=100.0,
    )
    precise_a = next(p for p in precise.predictions if p.name == "a")
    noisy_a = next(p for p in noisy.predictions if p.name == "a")
    assert precise_a.posterior_mean_tps > noisy_a.posterior_mean_tps
    assert precise_a.posterior_sd_tps < noisy_a.posterior_sd_tps


def test_provisional_discounted_or_excluded_and_stated() -> None:
    candidates = [_candidate("a"), _candidate("b")]
    row = SurrogateObservation(name="a", mean_tps=140.0, stddev_tps=2.0, certified=False)
    certified = rank_candidates(
        candidates, [row.model_copy(update={"certified": True})], baseline_tps=100.0
    )
    discounted = rank_candidates(candidates, [row], baseline_tps=100.0)
    excluded = rank_candidates(candidates, [row], baseline_tps=100.0, provisional_weight=0.0)
    def pull(ranking: SurrogateRanking) -> float:
        return next(p.posterior_mean_tps for p in ranking.predictions if p.name == "a")
    assert pull(certified) > pull(discounted) > pull(excluded)
    assert discounted.provisional_discounted == 1
    assert excluded.provisional_excluded == 1
    assert any("discounted" in note for note in discounted.notes)
    assert any("excluded" in note for note in excluded.notes)


def test_unmeasured_is_never_zero_and_stays_eligible() -> None:
    candidates = [_candidate("a"), _candidate("b", prior_mean_tps=110.0)]
    ranking = rank_candidates(
        candidates,
        [
            SurrogateObservation(name="a", mean_tps=None),
            SurrogateObservation(name="a", mean_tps=0.0),
            SurrogateObservation(name="a", mean_tps=float("nan")),
        ],
        baseline_tps=100.0,
    )
    assert ranking.unmeasured_ignored == 3
    a = next(p for p in ranking.predictions if p.name == "a")
    assert a.measured is False
    assert a.posterior_mean_tps == pytest.approx(a.prior_mean_tps)
    assert ranking.recommended == "a"


def test_acquisition_ranked_per_probe_cost() -> None:
    cheap = _candidate("cheap", probe_cost_s=10.0)
    dear = _candidate("dear", probe_cost_s=100.0)
    ranking = rank_candidates([dear, cheap], baseline_tps=100.0)
    assert ranking.recommended == "cheap"
    by_name = {p.name: p for p in ranking.predictions}
    assert by_name["cheap"].acquisition == pytest.approx(by_name["dear"].acquisition)
    assert by_name["cheap"].acquisition_per_cost == pytest.approx(
        10.0 * by_name["dear"].acquisition_per_cost
    )


def test_ucb_prefers_uncertain_candidate_at_equal_mean() -> None:
    certain = _candidate("certain", prior_sd_tps=1.0)
    uncertain = _candidate("uncertain", prior_sd_tps=20.0)
    ranking = rank_candidates([certain, uncertain], baseline_tps=100.0, acquisition="ucb")
    assert ranking.recommended == "uncertain"


def test_deterministic_ties_break_by_name() -> None:
    ranking = rank_candidates([_candidate("zeta"), _candidate("alpha")], baseline_tps=100.0)
    assert [p.name for p in ranking.predictions] == ["alpha", "zeta"]
    assert ranking.recommended == "alpha"


def test_measured_excluded_from_recommendation() -> None:
    candidates = [_candidate("a"), _candidate("b", prior_mean_tps=110.0)]
    rows = [SurrogateObservation(name="a", mean_tps=130.0, stddev_tps=2.0, certified=True)]
    nxt = recommend_next(candidates, rows, baseline_tps=100.0)
    assert nxt is not None and nxt.name == "b"
    both = rows + [SurrogateObservation(name="b", mean_tps=115.0, stddev_tps=2.0, certified=True)]
    assert recommend_next(candidates, both, baseline_tps=100.0) is None
    assert recommend_next(candidates, both, baseline_tps=100.0, exclude_measured=False) is not None


def test_validation_rejects_ambiguity() -> None:
    with pytest.raises(ValueError, match="at least one candidate"):
        rank_candidates([])
    with pytest.raises(ValueError, match="duplicate candidate"):
        rank_candidates([_candidate("a"), _candidate("a")], baseline_tps=100.0)
    with pytest.raises(ValueError, match="unknown candidate"):
        rank_candidates(
            [_candidate("a")],
            [SurrogateObservation(name="ghost", mean_tps=100.0, certified=True)],
            baseline_tps=100.0,
        )
    with pytest.raises(ValueError, match="needs a scale"):
        rank_candidates([_candidate("a", prior_weight=0.0, prior_mean_tps=None)])
    with pytest.raises(ValueError, match="provisional_weight"):
        rank_candidates([_candidate("a")], baseline_tps=100.0, provisional_weight=1.5)


def _simulate(budget: int, seeds: int = 300) -> tuple[float, float, float, float]:
    """Greedy-by-prior vs sequential EI on seeded interaction landscapes."""
    combos = list(itertools.product([0, 1], repeat=4))
    greedy_tps: list[float] = []
    surrogate_tps: list[float] = []
    greedy_optimum = surrogate_optimum = 0
    for seed in range(seeds):
        rng = random.Random(20261218 + seed)
        mains = [rng.gauss(mean, 0.7) for mean in (20, 6, 9, 6)]
        interactions = {
            (0, 1): rng.gauss(-12, 1.0),
            (2, 3): rng.gauss(0, 1.0),
            (0, 2): rng.gauss(0, 0.7),
            (0, 3): rng.gauss(0, 0.7),
            (1, 2): rng.gauss(0, 0.7),
            (1, 3): rng.gauss(0, 0.7),
        }
        trues = [
            100 + sum(m * x for m, x in zip(mains, combo, strict=True))
            + sum(v * combo[i] * combo[j] for (i, j), v in interactions.items())
            for combo in combos
        ]
        priors = [
            100 + sum(m * x for m, x in zip(mains, combo, strict=True)) + rng.gauss(0, 1.0)
            for combo in combos
        ]
        optimum = max(range(len(combos)), key=lambda i: trues[i])

        order = sorted(range(len(combos)), key=lambda i: -priors[i])[:budget]
        observed = {i: trues[i] + rng.gauss(0, 5) for i in order}
        pick = max(order, key=lambda i: observed[i])
        greedy_tps.append(trues[pick])
        greedy_optimum += pick == optimum

        names = [f"c{i}" for i in range(len(combos))]
        candidates = [
            SurrogateCandidate(
                name=names[i],
                features={f"f{j}": float(combos[i][j]) for j in range(4)},
                prior_mean_tps=priors[i],
                prior_weight=0.85,
                prior_sd_tps=10.0,
            )
            for i in range(len(combos))
        ]
        observations: list[SurrogateObservation] = []
        for _ in range(budget):
            ranking = rank_candidates(candidates, observations, baseline_tps=100.0)
            assert ranking.recommended is not None
            index = names.index(ranking.recommended)
            observations.append(
                SurrogateObservation(
                    name=names[index],
                    mean_tps=trues[index] + rng.gauss(0, 5),
                    stddev_tps=5.0,
                    certified=True,
                )
            )
        final = rank_candidates(candidates, observations, baseline_tps=100.0)
        pick = names.index(max(final.predictions, key=lambda p: p.posterior_mean_tps).name)
        surrogate_tps.append(trues[pick])
        surrogate_optimum += pick == optimum
    return (
        statistics.mean(greedy_tps),
        greedy_optimum / seeds,
        statistics.mean(surrogate_tps),
        surrogate_optimum / seeds,
    )


def test_simulation_surrogate_beats_greedy_by_prior() -> None:
    greedy_tps, greedy_opt, surrogate_tps, surrogate_opt = _simulate(budget=8)
    assert surrogate_tps > greedy_tps + 0.5
    assert surrogate_opt > greedy_opt + 0.08
    greedy6_tps, greedy6_opt, surrogate6_tps, surrogate6_opt = _simulate(budget=6)
    assert surrogate6_tps > greedy6_tps
    assert surrogate6_opt > greedy6_opt


def test_conflicting_layers_widen_not_tighten() -> None:
    candidate = SurrogateCandidate(
        name="a", features={"x": 0.0}, mechanistic_mean_tps=100.0, mechanistic_sd_tps=10.0,
        warm_start_mean_tps=200.0, warm_start_sd_tps=10.0,
    )
    ranking = rank_candidates([candidate])
    # Was 150 +/- 7.07 (tighter than either input) under product-of-experts.
    assert ranking.predictions[0].prior_sd_tps > 40.0


def test_refused_claim_sd_contributes_nothing() -> None:
    tight = SurrogateCandidate(name="a", features={"x": 0.0}, prior_mean_tps=999.0,
                               prior_weight=0.0, prior_sd_tps=1.0)
    loose = SurrogateCandidate(name="a", features={"x": 0.0}, prior_mean_tps=999.0,
                               prior_weight=0.0, prior_sd_tps=20.0)
    assert (rank_candidates([tight], baseline_tps=100.0).predictions[0].prior_sd_tps
            == rank_candidates([loose], baseline_tps=100.0).predictions[0].prior_sd_tps)


def test_ucb_per_cost_is_improvement_not_absolute_level() -> None:
    cheap = SurrogateCandidate(name="cheap", features={"x": 0.0}, prior_mean_tps=100.0,
                               prior_weight=1.0, prior_sd_tps=0.001, probe_cost_s=10.0)
    dear = SurrogateCandidate(name="dear", features={"x": 1.0}, prior_mean_tps=200.0,
                              prior_weight=1.0, prior_sd_tps=0.001, probe_cost_s=100.0)
    ranking = rank_candidates([cheap, dear], baseline_tps=100.0, acquisition="ucb")
    assert ranking.recommended == "dear"
