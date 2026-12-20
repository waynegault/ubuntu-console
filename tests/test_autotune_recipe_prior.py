"""Hermetic tests for external recipe-prior identity checks and weighting.

The mismatch fixture is real: on 2026-12-13 a NVIDIA local-ai-inference
recipes URL requesting qwen/qwen4-35b-a3b (41 GB, q4-k-m, vision-mtp,
RTX Spark, Windows, llama.cpp) rendered the qwen3.8-flash-next recipe
(78 GB, iq4-xs) instead. That record must be refused, not ingested.
"""

from __future__ import annotations

import pytest

from tools.autotune import (
    RecipeRecord,
    RecipeRequest,
    assess_recipe_prior,
    parse_recipe_id,
)

REQUEST = RecipeRequest(
    model="qwen/qwen4-35b-a3b",
    hardware="rtx-spark",
    os="windows",
    backend="llama-cpp",
    memory_gb=41,
    precision="q4-k-m",
    variant="vision-mtp",
)

SOURCE = (
    "https://nvidia.github.io/local-ai-inference-recipes/hardware/rtx-spark/index.html"
    "?model=qwen%2Fqwen4-35b-a3b&os=windows&backend=llama-cpp&memory=41"
    "&precision=q4-k-m&variant=vision-mtp&memoryConfig=128"
)


def _record(**overrides: object) -> RecipeRecord:
    fields: dict[str, object] = {
        "recipe_id": "qwen/qwen4-35b-a3b/rtx-spark/windows/llama-cpp/41gb/q4-k-m/vision-mtp",
        "model": "qwen/qwen4-35b-a3b",
        "hardware": "rtx-spark",
        "os": "windows",
        "backend": "llama-cpp",
        "backend_version": "b12948",
        "memory_gb": 41,
        "precision": "q4-k-m",
        "variant": "vision-mtp",
        "flags": {"batch-size": "2048", "ubatch-size": "512", "ctx-size": "262144"},
        "source_url": SOURCE,
        "retrieved": "2026-12-13",
    }
    fields.update(overrides)
    return RecipeRecord.model_validate(fields)


def test_parse_recipe_id_fields() -> None:
    parsed = parse_recipe_id("qwen/qwen3.8-flash-next/rtx-spark/windows/llama-cpp/78gb/iq4-xs/vision-mtp")
    assert parsed == {
        "model": "qwen/qwen3.8-flash-next",
        "hardware": "rtx-spark",
        "os": "windows",
        "backend": "llama-cpp",
        "memory_gb": "78",
        "precision": "iq4-xs",
        "variant": "vision-mtp",
    }


def test_parse_recipe_id_rejects_wrong_shape() -> None:
    with pytest.raises(ValueError, match="8 fields"):
        parse_recipe_id("qwen/qwen4-35b-a3b/rtx-spark")
    with pytest.raises(ValueError, match="memory field"):
        parse_recipe_id("qwen/qwen4-35b-a3b/rtx-spark/windows/llama-cpp/big/q4-k-m/vision-mtp")


def test_rendered_recipe_mismatch_is_refused_not_ingested() -> None:
    """The measured 2026-12-13 mismatch: requested Qwen4, rendered Qwen3.8."""
    rendered = _record(
        recipe_id="qwen/qwen3.8-flash-next/rtx-spark/windows/llama-cpp/78gb/iq4-xs/vision-mtp",
        model="qwen/qwen3.8-flash-next",
        memory_gb=78,
        precision="iq4-xs",
    )
    assessment = assess_recipe_prior(REQUEST, rendered)
    assert assessment.usable is False
    assert assessment.similarity_weight == 0.0
    assert assessment.mismatches == ["model", "precision", "memory_gb"]
    assert "qwen/qwen3.8-flash-next" in assessment.reason


def test_exact_match_is_usable_at_full_weight_but_still_a_prior() -> None:
    assessment = assess_recipe_prior(REQUEST, _record())
    assert assessment.usable is True
    assert assessment.similarity_weight == 1.0
    assert assessment.mismatches == []
    assert "not ground truth" in assessment.reason


def test_os_mismatch_discounts_rather_than_disqualifies() -> None:
    """Windows-native recipe, WSL2 serving: same silicon, imperfect transfer."""
    wsl_request = REQUEST.model_copy(update={"os": "wsl2"})
    assessment = assess_recipe_prior(wsl_request, _record())
    assert assessment.usable is True
    assert assessment.mismatches == ["os"]
    assert assessment.similarity_weight == pytest.approx(0.7)


def test_mismatches_compound_multiplicatively() -> None:
    assessment = assess_recipe_prior(
        REQUEST,
        _record(hardware="rtx-5090", precision="q8-0", variant="text"),
    )
    assert assessment.usable is True
    assert assessment.mismatches == ["hardware", "precision", "variant"]
    assert assessment.similarity_weight == pytest.approx(0.25 * 0.6 * 0.8)


def test_record_requires_provenance() -> None:
    with pytest.raises(ValueError, match="source_url"):
        _record(source_url="")
    with pytest.raises(ValueError, match="retrieved"):
        _record(retrieved="")


def test_recipe_id_disagreeing_with_fields_is_refused() -> None:
    # Fields claim the requested identity; the id names another recipe.
    assessment = assess_recipe_prior(
        REQUEST,
        _record(recipe_id="qwen/qwen3.8-flash-next/rtx-spark/windows/llama-cpp/78gb/iq4-xs/vision-mtp"),
    )
    assert assessment.usable is False
    assert assessment.similarity_weight == 0.0
    assert "model" in assessment.mismatches
