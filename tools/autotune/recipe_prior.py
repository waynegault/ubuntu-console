"""External recipe priors: provenance-checked, similarity-weighted, never truth.

Vendor recipe collections (e.g. NVIDIA's local AI inference recipes for
RTX Spark) publish launch flags and measured performance for specific
hardware/model/backend combinations. In the Bayesian autotune design that
is the collective-prior layer: hypothesis-generating, heavily discounted,
never allowed to override local measurements.

Two rules make that safe, and both are enforced here as pure logic:

1. **Identity before ingestion.** A fetched recipe page can render a
   different recipe than the URL parameters requested — measured
   2026-12-13: a URL asking for ``qwen/qwen4-35b-a3b``, 41 GB, ``q4-k-m``
   rendered recipe ``qwen/qwen3.8-flash-next/.../78gb/iq4-xs/vision-mtp``.
   Ingesting that as a Qwen4 prior would poison the prior with another
   model's flags. So a record is validated field-by-field against the
   request, mismatches are reported by name, and a model mismatch zeroes
   the similarity weight outright.
2. **Similarity is a weight, not a verdict.** Hardware, backend, OS,
   precision and variant matches scale how much the prior may influence
   where the search looks first. Windows-native recipes measured on the
   same RTX Spark silicon still transfer imperfectly to WSL2 serving, so
   an OS mismatch discounts rather than disqualifies.

No fetching happens here: callers supply the parsed record, this module
judges it. A scraper is a separate decision with its own failure modes.
"""

from __future__ import annotations

from tools.autotune.models import RecipePriorAssessment, RecipeRecord, RecipeRequest

# Discount factors per mismatched dimension. Heuristics with provenance,
# deliberately coarse: they order priors, they do not calibrate them.
_DISCOUNTS: dict[str, float] = {
    "hardware": 0.25,
    "backend": 0.4,
    "os": 0.7,
    "precision": 0.6,
    "variant": 0.8,
    "memory_gb": 0.7,
}


def parse_recipe_id(recipe_id: str) -> dict[str, str]:
    """Split a vendor recipe id into its declared fields.

    Expected shape (NVIDIA local-ai-inference-recipes):
    ``<org>/<model>/<hardware>/<os>/<backend>/<memory>gb/<precision>/<variant>``.
    Raises ``ValueError`` on any other shape rather than guessing.
    """
    parts = recipe_id.strip().strip("/").split("/")
    if len(parts) != 8:
        raise ValueError(f"recipe id must have 8 fields, got {len(parts)}: {recipe_id!r}")
    org, model, hardware, os_name, backend, memory, precision, variant = parts
    if not memory.endswith("gb") or not memory[:-2].isdigit():
        raise ValueError(f"recipe id memory field must look like '<n>gb': {memory!r}")
    return {
        "model": f"{org}/{model}",
        "hardware": hardware,
        "os": os_name,
        "backend": backend,
        "memory_gb": memory[:-2],
        "precision": precision,
        "variant": variant,
    }


def assess_recipe_prior(request: RecipeRequest, record: RecipeRecord) -> RecipePriorAssessment:
    """Validate *record* against *request* and weight its prior influence.

    Returns every mismatched field by name. A model mismatch is fatal
    (weight 0.0, ``usable=False``): another model's recipe is not a weak
    prior for this model, it is wrong data. Other mismatches multiply the
    documented discount factors. ``usable`` means the record may inform
    search order; it never means its flags or figures are trusted.
    """
    mismatches: list[str] = []

    def _add(items: list[str], field: str) -> None:
        if field not in items:
            items.append(field)

    # Identity consistency: the record's own recipe_id must agree with
    # its parsed fields, else a poisoned/misparsed record can claim the
    # requested identity while its id names another recipe entirely.
    try:
        declared = parse_recipe_id(record.recipe_id)
    except ValueError:
        declared = {}
        mismatches.append("recipe_id")
    if declared:
        field_values = {
            "model": record.model, "hardware": record.hardware, "os": record.os,
            "backend": record.backend, "memory_gb": str(record.memory_gb),
            "precision": record.precision, "variant": record.variant,
        }
        for field, value in field_values.items():
            if declared[field].lower() != value.lower() and field not in mismatches:
                mismatches.append(field)
        if declared["model"].lower() != request.model.lower() and "model" not in mismatches:
            _add(mismatches, "model")
    if record.model.lower() != request.model.lower():
        _add(mismatches, "model")
    if record.hardware.lower() != request.hardware.lower():
        _add(mismatches, "hardware")
    if record.backend.lower() != request.backend.lower():
        _add(mismatches, "backend")
    if record.os.lower() != request.os.lower():
        _add(mismatches, "os")
    if record.precision.lower() != request.precision.lower():
        _add(mismatches, "precision")
    if record.variant.lower() != request.variant.lower():
        _add(mismatches, "variant")
    if record.memory_gb != request.memory_gb:
        _add(mismatches, "memory_gb")

    if "model" in mismatches or "recipe_id" in mismatches:
        return RecipePriorAssessment(
            usable=False,
            similarity_weight=0.0,
            mismatches=mismatches,
            reason=(
                f"recipe is for {record.model}, not {request.model}; "
                "refusing to ingest another model's flags as a prior"
            ),
        )

    weight = 1.0
    for field in mismatches:
        weight *= _DISCOUNTS[field]
    reason = (
        "exact identity match; still an external prior, not ground truth"
        if not mismatches
        else f"discounted for mismatched: {', '.join(mismatches)}"
    )
    return RecipePriorAssessment(
        usable=True,
        similarity_weight=round(weight, 4),
        mismatches=mismatches,
        reason=reason,
    )
