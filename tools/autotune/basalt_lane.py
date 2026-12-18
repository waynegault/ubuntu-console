"""Basalt engine lane: registry, discovery, doctor, config, bench seam.

Wayne's own ``bin/basalt-lane.sh`` (2026-12-18) already serves the pack
on the ASUS RTX Spark by taking the card through the measurement
window; measured load 30.3 GiB in 24.5 s, decode 97.0 tok/s. What was
missing was the typed seam around it:

- a registry record naming the pack, its verified sha256 and the host
  restriction (Spark/aarch64 only — never offered on the Dell XPS);
- fail-soft binary discovery (explicit -> env -> PATH ->
  ``~/basalt/current/bin``), mirroring ``find_llama_bench``;
- ``basalt doctor`` parsing that never calls a missing binary healthy;
- ``basalt_config.json`` generation in the documented version-2 shape
  (jesdga95/basalt docs/configuration/examples.md);
- a basalt-bench adapter stub. Its output format is NOT publicly
  documented, so parsing raises with a TODO rather than inventing a
  format; the record shape it must produce is DepthProbeRecord.
"""

from __future__ import annotations

import os
import shutil
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from tools.autotune.depth_probe import DepthProbeRecord

BASALT_ENGINE_VERSION = "0.8.0"
BASALT_HOST_PROFILE = "asus-n1n-rtx-spark"
BASALT_PACK_SHA256 = "09bc931b1a7b8e2544fcc2b9d8c567f72e778fd4b4cbad0d7c21f7a74e3d07c0"
BASALT_PACK_REL = "qwen4-35b-a3b/basalt-NVFP4/Qwen4-35B-A3B-NVFP4.basalt"
BASALT_DEFAULT_PORT = 18095


class BasaltLaneError(RuntimeError):
    """Basalt lane cannot run here, or its output cannot be trusted."""


@dataclass(frozen=True)
class BasaltRegistryEntry:
    name: str
    engine: str
    pack_rel: str
    sha256: str
    size_gib: float
    host_profiles: tuple[str, ...]
    arch: str
    native_context: int
    drafter: str
    notes: str

    def offered_on(self, host_profile: str, arch: str) -> bool:
        return host_profile in self.host_profiles and arch == self.arch


QWEN4_BASALT_NVFP4 = BasaltRegistryEntry(
    name="qwen4-35b-a3b-basalt-nvfp4",
    engine="basalt",
    pack_rel=BASALT_PACK_REL,
    sha256=BASALT_PACK_SHA256,
    size_gib=32.0,
    host_profiles=(BASALT_HOST_PROFILE,),
    arch="aarch64",
    native_context=1_048_576,
    drafter="MTP + DFlash 2 (bundled in pack)",
    notes="jesdga calibrated NVFP4 experts, int8 dense; .basalt container only, "
    "not GGUF/safetensors; card must be Basalt's alone (see docs/basalt-lane.md)",
)


def find_basalt(
    explicit: str | None = None,
    *,
    env: Any = None,
    home: Path | None = None,
) -> str:
    """Resolve the basalt binary or raise with the remedy named."""
    env = os.environ if env is None else env
    home = Path.home() if home is None else home
    cand = explicit or env.get("BASALT_BIN")
    if cand:
        if os.path.isfile(cand) and os.access(cand, os.X_OK):
            return cand
        raise BasaltLaneError(f"basalt binary not executable: {cand} (set BASALT_BIN)")
    on_path = shutil.which("basalt", path=env.get("PATH"))
    if on_path:
        return on_path
    for p in (home / "basalt/current/bin/basalt", home / "basalt/bin/basalt"):
        if p.is_file() and os.access(p, os.X_OK):
            return str(p)
    raise BasaltLaneError(
        "no Basalt binary found (explicit, $BASALT_BIN, PATH, ~/basalt/current/bin); "
        "lane is not healthy"
    )


def parse_doctor(text: str, *, binary_found: bool) -> dict[str, Any]:
    """Parse `basalt doctor` lines; healthy only if binary + clean verdict."""
    problems = [ln for ln in text.splitlines() if "problem" in ln.lower()
                and "no problems found" not in ln.lower()]
    return {
        "binary_found": binary_found,
        "healthy": bool(binary_found and "no problems found" in text and not problems),
        "problems": problems,
        "lines": [ln.strip() for ln in text.splitlines() if ln.strip()],
    }


def build_basalt_config(
    pack_path: str,
    *,
    port: int = BASALT_DEFAULT_PORT,
    max_context: int = 32768,
    kv: str = "int8",
    alias: str = "qwen4-35b-a3b",
) -> dict[str, Any]:
    """Documented version-2 config shape; model path as given."""
    if port <= 0 or max_context <= 0:
        raise BasaltLaneError("port and max_context must be positive")
    return {
        "version": 2,
        "models": [{"model": pack_path, "alias": alias, "gpu": "0",
                    "max-context": max_context, "kv": kv}],
        "server": {"host": "127.0.0.1", "port": port},
    }


def parse_basalt_bench(text: str) -> list[DepthProbeRecord]:
    """TODO: basalt-bench output format is not publicly documented.

    Capture a real run on the ASUS, pin its format with a fixture, then
    map rows to DepthProbeRecord (per-depth mean/stddev/provenance).
    Until then refuse rather than invent a format.
    """
    raise BasaltLaneError(
        "basalt-bench format undocumented; capture on-box output before parsing "
        f"({len(text)} chars received, not parsed)"
    )
