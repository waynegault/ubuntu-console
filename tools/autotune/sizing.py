"""Host-profile-aware sizing, candidate batch/ubatch orders, MoE descent, and KV helpers."""

from __future__ import annotations

import re

from tools.autotune.models import SizingPlan

_INT_RE = re.compile(r"^[0-9]+$")
_REASONING_BUDGET_RE = re.compile(r"^(-1|[0-9]+)$")
_MOE_LADDER: dict[str, int] = {"": 8, "8": 16, "16": 32, "32": 64, "64": 999}
_KV_BYTES_PER_ELEMENT: dict[str, float] = {
    "f16": 2.0,
    "bf16": 2.0,
    "f32": 4.0,
    "q4_0": 0.56,
    "q4_1": 0.56,
}


def combos(model_mb: int, host_avail_mb: int, shared: bool) -> list[str]:
    """Return Phase 1 ``batch:ubatch`` candidates ordered highest-first for safe hosts."""
    if model_mb < 1000:
        return ["4096:1024", "2048:512", "1024:256"]
    if model_mb < 2000:
        return ["2048:512", "1024:256"]
    if shared and host_avail_mb > 65536:
        return ["4096:1024", "2048:512", "1024:256"]
    return ["1024:256"]


def anchors(model_mb: int, host_avail_mb: int, shared: bool) -> list[str]:
    """Return Phase 2 ``batch:ubatch`` anchor pairs ordered highest-first."""
    if model_mb < 1000:
        return ["4096:1024", "2048:512", "1024:256"]
    result: list[str] = []
    if shared and host_avail_mb > 65536:
        result.append("4096:1024")
    result.extend(["2048:512", "1024:512", "1024:256", "512:128"])
    return result


def build_sizing_plan(model_mb: int, host_avail_mb: int, shared: bool) -> SizingPlan:
    """Build validated Phase 1 and Phase 2 candidate lists."""
    return SizingPlan(
        combos=combos(model_mb, host_avail_mb, shared),
        anchors=anchors(model_mb, host_avail_mb, shared),
    )


def moe_descent_next(cur_step: str) -> int | None:
    """Return next ``--n-cpu-moe`` step on the descent ladder, or ``None`` when exhausted."""
    return _MOE_LADDER.get(cur_step)


def oom_remedy(ngl: str, moe_flags: int, has_moe: bool, shared: bool, cur_n_cpu_moe: str = "") -> str:
    """Return ``release``, ``experts``, or ``none`` for an OOM on a discrete vs shared host."""
    if shared:
        return "none"
    if ngl != "auto":
        return "release"
    if has_moe and moe_flags == 0 and moe_descent_next(cur_n_cpu_moe) is not None:
        return "experts"
    return "none"


def kv_bytes_per_element(cache_type: str = "q8_0") -> float:
    """Return bytes per KV cache element for *cache_type* (default ``1.06`` for q8_0)."""
    return _KV_BYTES_PER_ELEMENT.get(cache_type.lower(), 1.06)


def engram_off_fits(dev_mib: str, kv_mib: str, pool_mib: str, margin_mib: str = "512") -> int:
    """Return ``0`` if fits, ``1`` if exceeds pool, ``2`` if any input cannot be priced."""
    if not (_INT_RE.match(dev_mib) and _INT_RE.match(kv_mib) and _INT_RE.match(pool_mib)):
        return 2
    margin = int(margin_mib) if _INT_RE.match(margin_mib) else 512
    return 1 if int(dev_mib) + int(kv_mib) + margin > int(pool_mib) else 0


def reasoning_flags(row_file: str, row_arch: str = "", env_override: str = "") -> list[str]:
    """Return bounded thinking-budget flags matching ``__model_launch_reasoning_flags``."""
    budget = env_override.strip()
    if not budget and (row_arch.lower().startswith("qwen4") or "qwen4" in row_file.lower()):
        budget = "96"
    if not budget or budget == "off":
        return []
    if _REASONING_BUDGET_RE.match(budget):
        return ["--reasoning-budget", budget]
    return []
