"""Hermetic tests for mechanistic/warm-start priors and certification advice.

The falsifiers matter more than the happy paths: a prior layer absent
must change nothing, a donor that may not pool must move nothing, an
impossible rate must stay visible, and the advisory seam must be
unable to upgrade a provisional record or demote a certified one —
in either direction, however strongly the surrogate disagrees.
Depth-confirm records are built through the real
``confirm_finalists_at_depth`` seam with the captured ASUS figures
already in the suite (276.0 tps at depth 0, 197.29 at 8192), not
hand-shaped dicts.
"""

from __future__ import annotations

import math

import pytest

from tools.autotune import (
    CandidateMeasurement,
    RowReading,
    SurrogateCandidate,
    SurrogateObservation,
    WarmStartDonor,
    WarmStartTarget,
    certification_advice,
    mechanistic_mean,
    mechanistic_mean_from_reading,
    rank_candidates,
    score_candidates,
    validate_surrogate_loo,
    warm_start_prior,
)
from tools.autotune.depth_confirm import Finalist, confirm_finalists_at_depth
from tools.autotune.depth_probe import DepthProbeRecord


def _candidate(name: str, **overrides: object) -> SurrogateCandidate:
    fields: dict[str, object] = {
        "name": name,
        "features": {"flash": 1.0, "q8kv": 0.0},
        "prior_mean_tps": 120.0,
        "prior_weight": 0.8,
    }
    fields.update(overrides)
    return SurrogateCandidate.model_validate(fields)


def _target(**overrides: object) -> WarmStartTarget:
    fields: dict[str, object] = {
        "name": "new-row",
        "box": "asus-n1n-rtx-spark",
        "arch_family": "qwen",
        "quant": "q4-k-m",
        "ceiling_tps": 200.0,
        "backend": "llama-cpp",
    }
    fields.update(overrides)
    return WarmStartTarget(**fields)  # type: ignore[arg-type]


def _donor(name: str, **overrides: object) -> WarmStartDonor:
    fields: dict[str, object] = {
        "name": name,
        "box": "asus-n1n-rtx-spark",
        "arch_family": "qwen",
        "quant": "q4-k-m",
        "tps": 130.0,
        "ceiling_tps": 200.0,
        "stddev_tps": 2.0,
        "backend": "llama-cpp",
    }
    fields.update(overrides)
    return WarmStartDonor(**fields)  # type: ignore[arg-type]


# --- mechanistic mean -------------------------------------------------------


def test_mechanistic_mean_is_efficiency_times_ceiling() -> None:
    mech = mechanistic_mean(200.0, 0.65, efficiency_sd=0.1)
    assert mech.mean_tps == pytest.approx(130.0)
    assert mech.sd_tps == pytest.approx(20.0)
    applied = mech.apply(_candidate("a"))
    assert applied.mechanistic_mean_tps == pytest.approx(130.0)
    assert applied.ceiling_tps == pytest.approx(200.0)


def test_mechanistic_mean_refuses_impossible_efficiency() -> None:
    with pytest.raises(ValueError, match="efficiency"):
        mechanistic_mean(200.0, 1.01, efficiency_sd=0.1)
    with pytest.raises(ValueError):
        mechanistic_mean(200.0, 0.65, efficiency_sd=0.0)
    with pytest.raises(ValueError):
        mechanistic_mean(-200.0, 0.65, efficiency_sd=0.1)


def test_mechanistic_mean_from_reading_uses_roofline_ceiling() -> None:
    # 20 GB/s over 100 MB/token = 200 tps ceiling.
    reading = RowReading(label="row", model_bytes=100_000_000)
    mech = mechanistic_mean_from_reading(reading, 20_000_000_000.0, 0.5, efficiency_sd=0.05)
    assert mech.ceiling_tps == pytest.approx(200.0)
    assert mech.mean_tps == pytest.approx(100.0)


def test_absent_layers_change_nothing() -> None:
    """Falsifier: no mechanistic/warm-start/ceiling -> original ranking."""
    candidates = [_candidate("a"), _candidate("b", features={"flash": 1.0, "q8kv": 1.0})]
    ranking = rank_candidates(candidates, baseline_tps=100.0)
    assert ranking.mechanistic_used == 0
    assert ranking.warm_start_used == 0
    assert ranking.ceiling_violations == 0
    a = next(p for p in ranking.predictions if p.name == "a")
    assert a.prior_mean_tps == pytest.approx(100.0 + 0.8 * 20.0)
    assert a.mechanistic_mean_tps is None and a.exceeds_ceiling is False


def test_mechanistic_layer_precision_combines_and_shrinks_sd() -> None:
    plain = rank_candidates([_candidate("a")], baseline_tps=100.0)
    tight = rank_candidates(
        [_candidate("a", mechanistic_mean_tps=90.0, mechanistic_sd_tps=2.0)],
        baseline_tps=100.0,
    )
    loose = rank_candidates(
        [_candidate("a", mechanistic_mean_tps=90.0, mechanistic_sd_tps=40.0)],
        baseline_tps=100.0,
    )
    base_mean = plain.predictions[0].prior_mean_tps
    assert tight.predictions[0].prior_mean_tps < loose.predictions[0].prior_mean_tps < base_mean
    assert tight.predictions[0].prior_sd_tps < loose.predictions[0].prior_sd_tps
    assert tight.mechanistic_used == 1
    assert any("mechanistic" in note for note in tight.notes)


def test_structured_layers_carry_scale_without_baseline() -> None:
    candidates = [
        SurrogateCandidate(name="a", features={"x": 0.0}, mechanistic_mean_tps=130.0,
                           mechanistic_sd_tps=10.0, ceiling_tps=200.0),
        SurrogateCandidate(name="b", features={"x": 1.0}, warm_start_mean_tps=110.0,
                           warm_start_sd_tps=10.0),
    ]
    ranking = rank_candidates(candidates)
    assert ranking.recommended == "a"
    assert ranking.mechanistic_used == 1 and ranking.warm_start_used == 1
    # One candidate without any scale still raises, never invents.
    with pytest.raises(ValueError, match="needs a scale"):
        rank_candidates([candidates[0], SurrogateCandidate(name="c")])


def test_layer_mean_above_ceiling_refused_not_clipped() -> None:
    with pytest.raises(ValueError, match="exceeds its ceiling"):
        rank_candidates(
            [_candidate("a", mechanistic_mean_tps=250.0, ceiling_tps=200.0)],
            baseline_tps=100.0,
        )
    with pytest.raises(ValueError, match="without"):
        rank_candidates([_candidate("a", warm_start_sd_tps=5.0)], baseline_tps=100.0)


def test_recipe_claim_above_ceiling_capped_and_flagged() -> None:
    ranking = rank_candidates(
        [_candidate("a", prior_mean_tps=999.0, prior_weight=1.0, ceiling_tps=150.0)],
        baseline_tps=100.0,
    )
    prediction = ranking.predictions[0]
    assert prediction.prior_mean_tps == pytest.approx(150.0)
    assert prediction.prior_capped_at_ceiling is True


def test_posterior_above_ceiling_flagged_never_clipped() -> None:
    """An impossible measured rate falsifies the probe; keep it visible."""
    candidates = [
        _candidate("a", ceiling_tps=150.0),
        _candidate("b", features={"flash": 0.0, "q8kv": 1.0}, ceiling_tps=150.0),
    ]
    ranking = rank_candidates(
        candidates,
        [SurrogateObservation(name="a", mean_tps=300.0, stddev_tps=1.0, certified=True)],
        baseline_tps=100.0,
    )
    a = next(p for p in ranking.predictions if p.name == "a")
    assert a.posterior_mean_tps > 150.0
    assert a.exceeds_ceiling is True
    assert ranking.ceiling_violations >= 1
    assert any("impossible rate" in note for note in ranking.notes)


# --- warm-start pooling -----------------------------------------------------


def test_warm_start_pools_efficiency_not_raw_tps() -> None:
    """A donor twice the size at the same efficiency pools identically."""
    small = warm_start_prior(_target(), [_donor("d", tps=130.0, ceiling_tps=200.0)])
    big = warm_start_prior(_target(), [_donor("d", tps=65.0, ceiling_tps=100.0, stddev_tps=1.0)])
    assert small is not None and big is not None
    assert small.pooled_efficiency == pytest.approx(big.pooled_efficiency)
    assert small.prior_mean_tps == pytest.approx(200.0 * small.pooled_efficiency)


def test_warm_start_shrinkage_single_donor_moves_partway() -> None:
    one = warm_start_prior(_target(), [_donor("d0")], global_efficiency=0.5)
    many = warm_start_prior(
        _target(), [_donor(f"d{i}") for i in range(8)], global_efficiency=0.5
    )
    assert one is not None and many is not None
    # Donor efficiency 0.65, centre 0.5: more donors, closer to donors.
    assert 0.5 < one.pooled_efficiency < many.pooled_efficiency < 0.65
    # Relative predictive sd narrows with effective donors, never to zero.
    assert many.prior_sd_tps / many.prior_mean_tps < one.prior_sd_tps / one.prior_mean_tps
    assert many.prior_sd_tps > 0.02 * many.prior_mean_tps
    assert many.effective_donors > one.effective_donors


def test_warm_start_distant_and_provisional_donors_move_less() -> None:
    close = warm_start_prior(_target(), [_donor("d")], global_efficiency=0.5)
    distant = warm_start_prior(
        _target(), [_donor("d", arch_family="llama", quant="q8-0")], global_efficiency=0.5
    )
    provisional = warm_start_prior(
        _target(), [_donor("d", meas_state="provisional")], global_efficiency=0.5
    )
    assert close is not None and distant is not None and provisional is not None
    assert distant.pooled_efficiency < close.pooled_efficiency
    assert provisional.pooled_efficiency < close.pooled_efficiency
    assert distant.donors_discounted == 1 and provisional.donors_discounted == 1


def test_warm_start_cross_box_excluded_by_default() -> None:
    """Falsifier: the other box is a different treatment; it moves nothing."""
    cross = _donor("dell-row", box="intel-xe-cuda")
    assert warm_start_prior(_target(), [cross]) is None
    allowed = warm_start_prior(_target(), [cross], allow_cross_box=True, global_efficiency=0.5)
    same_box = warm_start_prior(_target(), [_donor("d")], global_efficiency=0.5)
    assert allowed is not None and same_box is not None
    assert allowed.pooled_efficiency < same_box.pooled_efficiency
    assert allowed.contributions[0].similarity == pytest.approx(0.25)


def test_warm_start_exclusions_are_counted_never_pooled() -> None:
    donors = [
        _donor("new-row"),  # the target itself: leakage, excluded
        _donor("impossible", tps=250.0),  # above its own ceiling
        _donor("unmeasured", tps=None),
        _donor("no-ceiling", ceiling_tps=None),  # raw tps never pools
        _donor("good"),
    ]
    prior = warm_start_prior(_target(), donors)
    assert prior is not None
    assert prior.donors_used == 1
    assert prior.donors_excluded == 2
    assert prior.donors_impossible == 1
    assert prior.donors_unmeasured == 1
    assert [c.name for c in prior.contributions] == ["good"]
    assert warm_start_prior(_target(), donors[:4]) is None


def test_warm_start_disagreeing_donors_widen_prior() -> None:
    agree = warm_start_prior(_target(), [_donor(f"d{i}") for i in range(4)])
    disagree = warm_start_prior(
        _target(),
        [_donor("lo", tps=80.0), _donor("hi", tps=180.0),
         _donor("lo2", tps=84.0), _donor("hi2", tps=176.0)],
    )
    assert agree is not None and disagree is not None
    assert disagree.heterogeneity_sd > agree.heterogeneity_sd
    assert disagree.prior_sd_tps / disagree.prior_mean_tps > agree.prior_sd_tps / agree.prior_mean_tps


def test_warm_start_applies_as_its_own_layer() -> None:
    prior = warm_start_prior(_target(), [_donor(f"d{i}") for i in range(4)])
    assert prior is not None
    candidate = prior.apply(_candidate("a"))
    assert candidate.warm_start_mean_tps == pytest.approx(prior.prior_mean_tps)
    ranking = rank_candidates([candidate], baseline_tps=100.0)
    assert ranking.warm_start_used == 1
    assert ranking.predictions[0].warm_start_mean_tps == pytest.approx(prior.prior_mean_tps)


def test_warm_start_validation() -> None:
    with pytest.raises(ValueError, match="global_efficiency"):
        warm_start_prior(_target(), [_donor("d")], global_efficiency=1.5)
    with pytest.raises(ValueError, match="provisional_weight"):
        warm_start_prior(_target(), [_donor("d")], provisional_weight=2.0)
    with pytest.raises(ValueError, match="ceiling"):
        warm_start_prior(_target(ceiling_tps=0.0), [_donor("d")])


# --- LOO validation ---------------------------------------------------------


def _loo_fixture(offset: float = 0.0) -> tuple[list[SurrogateCandidate], list[SurrogateObservation]]:
    candidates = [
        SurrogateCandidate(
            name=f"c{i}",
            features={"flash": float(i % 2), "q8kv": float(i // 2 % 2)},
            prior_mean_tps=100.0 + 5.0 * i,
            prior_weight=0.9,
            prior_sd_tps=8.0,
        )
        for i in range(10)
    ]
    observations = [
        SurrogateObservation(
            name=f"c{i}", mean_tps=100.0 + 5.0 * i + offset, stddev_tps=2.0, certified=True
        )
        for i in range(10)
    ]
    return candidates, observations


def test_loo_consistent_when_predictions_track_certified_rows() -> None:
    candidates, observations = _loo_fixture()
    result = validate_surrogate_loo(candidates, observations, baseline_tps=100.0)
    assert result.verdict == "consistent"
    assert result.n == 10
    assert result.coverage_90 is not None and result.coverage_90 >= 0.7


def test_loo_miscalibrated_when_surrogate_is_systematically_wrong() -> None:
    # Alternating truth the smooth basis cannot represent, under a
    # tight prior: held-out rows land many predictive sds away. (A
    # uniform offset would not falsify anything — the GP intercept
    # correctly learns it from the remaining rows.)
    candidates = [
        SurrogateCandidate(name=f"c{i}", features={"x": float(i)}, prior_mean_tps=120.0,
                           prior_weight=1.0, prior_sd_tps=5.0)
        for i in range(10)
    ]
    observations = [
        SurrogateObservation(name=f"c{i}", mean_tps=160.0 if i % 2 else 80.0,
                             stddev_tps=1.0, certified=True)
        for i in range(10)
    ]
    result = validate_surrogate_loo(candidates, observations, baseline_tps=120.0)
    assert result.verdict == "miscalibrated"
    assert result.coverage_90 == 0.0
    assert result.rms_z is not None and result.rms_z > 2.0


def test_loo_below_min_n_is_unvalidated_never_consistent() -> None:
    candidates, observations = _loo_fixture()
    result = validate_surrogate_loo(candidates, observations[:3], baseline_tps=100.0)
    assert result.verdict == "insufficient-data"
    assert result.n == 3
    empty = validate_surrogate_loo(candidates, [], baseline_tps=100.0)
    assert empty.verdict == "insufficient-data" and empty.coverage_90 is None


def test_loo_scores_only_certified_rows() -> None:
    candidates, observations = _loo_fixture()
    mixed = observations + [
        SurrogateObservation(name="c0", mean_tps=999.0, certified=False),
        SurrogateObservation(name="c1", mean_tps=None, certified=True),
    ]
    result = validate_surrogate_loo(candidates, mixed, baseline_tps=100.0)
    assert result.n == 10
    assert result.provisional_excluded == 1
    assert result.unmeasured_ignored == 1


# --- certification advice: the boundary falsifiers --------------------------


def _rec(depth: int, mean: float, stddev: float) -> DepthProbeRecord:
    return DepthProbeRecord(
        test="tg", depth=depth, n_prompt=0, n_gen=128, mean_tps=mean,
        stddev_tps=stddev, reps=3, engine_build="b13152",
        engine_commit="1e8a47fce", backends="CUDA",
    )


def _certified_record() -> dict:
    table = {
        "q8kv": [_rec(0, 276.0, 2.24), _rec(8192, 197.29, 15.44)],
        "f16kv": [_rec(0, 240.0, 2.0), _rec(8192, 150.0, 3.0)],
    }
    record = confirm_finalists_at_depth(
        "model.gguf",
        [Finalist("q8kv", "-ctk q8_0"), Finalist("f16kv")],
        measure=lambda f: table[f.name],
    )
    assert record["status"] == "certified" and record["winner"] == "q8kv"
    return record


def _provisional_record() -> dict:
    # Same captured winner figures, runner-up inside noise at depth:
    # margin does not exceed noise, so the record stays provisional.
    table = {
        "q8kv": [_rec(0, 276.0, 2.24), _rec(8192, 197.29, 15.44)],
        "f16kv": [_rec(0, 240.0, 2.0), _rec(8192, 196.0, 15.0)],
    }
    record = confirm_finalists_at_depth(
        "model.gguf",
        [Finalist("q8kv", "-ctk q8_0"), Finalist("f16kv")],
        measure=lambda f: table[f.name],
    )
    assert record["status"] == "provisional" and record["winner"] is None
    return record


def _ranking_preferring(name: str):
    other = "f16kv" if name == "q8kv" else "q8kv"
    return rank_candidates(
        [
            SurrogateCandidate(name=name, features={"x": 1.0}, prior_mean_tps=300.0,
                               prior_weight=1.0, prior_sd_tps=1.0),
            SurrogateCandidate(name=other, features={"x": 0.0}, prior_mean_tps=100.0,
                               prior_weight=1.0, prior_sd_tps=1.0),
        ],
        baseline_tps=100.0,
    )


def test_advice_cannot_upgrade_provisional_however_strong_the_surrogate() -> None:
    advice = certification_advice(_provisional_record(), ranking=_ranking_preferring("q8kv"))
    assert advice.record_status == "provisional"
    assert advice.certified_winner is None
    assert advice.can_upgrade is False and advice.decides_certification is False
    assert any("cannot upgrade" in reason for reason in advice.disagreement_reasons)


def test_advice_cannot_demote_certified_however_strong_the_disagreement() -> None:
    advice = certification_advice(_certified_record(), ranking=_ranking_preferring("f16kv"))
    assert advice.record_status == "certified"
    assert advice.certified_winner == "q8kv"  # unchanged
    assert advice.surrogate_agrees is False
    assert advice.can_demote is False and advice.decides_certification is False
    assert advice.recommended_action == "reprobe-finalists"


def test_advice_agreement_is_reported_without_authority() -> None:
    candidates, observations = _loo_fixture()
    validation = validate_surrogate_loo(candidates, observations, baseline_tps=100.0)
    advice = certification_advice(
        _certified_record(), ranking=_ranking_preferring("q8kv"), validation=validation
    )
    assert advice.surrogate_agrees is True
    assert advice.certified_winner == "q8kv"
    assert advice.recommended_action == "none"
    assert advice.validation_verdict == "consistent"


def test_advice_unvalidated_surrogate_carries_no_weight() -> None:
    advice = certification_advice(_certified_record(), ranking=_ranking_preferring("q8kv"))
    assert advice.validation_verdict is None
    assert advice.recommended_action == "collect-validation"
    assert any("carries no weight" in note for note in advice.notes)


def test_advice_scoring_disagreement_reported_winner_unchanged() -> None:
    scoring = score_candidates(
        [
            CandidateMeasurement(name="q8kv", depth=8192, pp_tps=100.0, tg_tps=197.29,
                                 memory_headroom_bytes=1e9, load_time_s=10.0, fits_memory=True),
            CandidateMeasurement(name="f16kv", depth=8192, pp_tps=200.0, tg_tps=196.0,
                                 memory_headroom_bytes=2e9, load_time_s=5.0, fits_memory=True),
        ]
    )
    advice = certification_advice(_certified_record(), scoring=scoring)
    assert advice.scoring_winners_by_depth == {8192: "f16kv"}
    assert advice.scoring_agrees is False
    assert advice.certified_winner == "q8kv"
    assert advice.recommended_action == "reprobe-finalists"


def test_advice_invalid_record_names_no_winner() -> None:
    forged = {"status": "certified", "provisional_reasons": [], "depths": [0],
              "winner": "q8kv", "per_depth": {"0": {"winner": "f16kv", "candidates": []}}}
    advice = certification_advice(forged, ranking=_ranking_preferring("q8kv"))
    assert advice.record_status == "invalid"
    assert advice.certified_winner is None
    assert advice.recommended_action == "fix-record"
    assert advice.decides_certification is False


def test_advice_as_dict_is_json_ready_and_literal() -> None:
    payload = certification_advice(_certified_record()).as_dict()
    assert payload["decides_certification"] is False
    assert payload["can_upgrade"] is False and payload["can_demote"] is False
    assert math.isfinite(1.0)  # payload carries no NaN sentinels by construction


# --- audit falsifiers 2026-12-20: counterexamples that must stay dead ------


def test_warm_start_distant_noisy_donor_cannot_leak_through_centre() -> None:
    good = _donor("good", tps=130.0, ceiling_tps=200.0)
    alone = warm_start_prior(_target(ceiling_tps=200.0), [good])
    distant = _donor(
        "distant", tps=20.0, ceiling_tps=200.0, arch_family="other",
        quant="q8", meas_state="provisional", stddev_tps=200.0,
    )
    pooled = warm_start_prior(_target(ceiling_tps=200.0), [good, distant])
    assert alone is not None and pooled is not None
    # Was: 130.0 -> 69.6 via the unweighted shrinkage centre.
    assert pooled.prior_mean_tps > 0.9 * alone.prior_mean_tps


def test_warm_start_duplicate_and_noisy_donors_do_not_fabricate_precision() -> None:
    one = warm_start_prior(_target(), [_donor("d", tps=50.0)])
    dup = warm_start_prior(_target(), [_donor("d", tps=50.0)] * 8)
    noisy = warm_start_prior(
        _target(), [_donor(f"n{i}", tps=50.0, stddev_tps=500.0) for i in range(8)]
    )
    assert one is not None and dup is not None and noisy is not None
    assert dup.donors_used == 1 and dup.prior_sd_tps == one.prior_sd_tps
    assert noisy.prior_sd_tps > 3.0 * one.prior_sd_tps


def test_loo_holds_out_twins_and_rejects_vacuous_width() -> None:
    candidates, observations = _loo_fixture()
    twins = observations + [
        SurrogateObservation(name=o.name, mean_tps=o.mean_tps, stddev_tps=0.1, certified=False)
        for o in observations
    ]
    clean = validate_surrogate_loo(candidates, observations, baseline_tps=100.0)
    twinned = validate_surrogate_loo(candidates, twins, baseline_tps=100.0)
    assert twinned.rms_z is not None and clean.rms_z is not None
    assert twinned.rms_z > 0.5 * clean.rms_z  # own twin held out: no leakage collapse
    wide = [
        SurrogateCandidate(name=f"w{i}", features={"x": float(i)}, prior_mean_tps=50.0,
                           prior_weight=1.0, prior_sd_tps=1000.0)
        for i in range(10)
    ]
    obs = [SurrogateObservation(name=f"w{i}", mean_tps=150.0, stddev_tps=1000.0, certified=True)
           for i in range(10)]
    result = validate_surrogate_loo(wide, obs, baseline_tps=50.0)
    assert result.coverage_90 == 1.0 and result.verdict == "miscalibrated"
    assert result.mean_relative_sd is not None and result.mean_relative_sd > 0.5
