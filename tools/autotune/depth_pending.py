"""Persist depth-confirm finalists so a killed probe can resume cheaply.

A depth-confirm kill (rc=143, Dell 2026-12-22) used to force a full
re-autotune because the finalist combos lived only in the advisory
caller's memory.  The pending record is written BEFORE probing and
cleared only when a depth record is written, so a kill leaves exactly
what ``depth-confirm-resume`` needs — and nothing it should trust
blindly: the model fingerprint and the registry row are re-checked on
resume, and a changed row refuses with the reason named.
"""

from __future__ import annotations

import hashlib
import json
import os
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from tools.fsutil import atomic_write_text

SCHEMA = 1


def _model_fingerprint(model: str) -> dict[str, int] | None:
    try:
        st = os.stat(model)
    except OSError:
        return None
    return {"size": st.st_size, "mtime_ns": st.st_mtime_ns}


def _registry_row_sha256(registry: str, model: str) -> str | None:
    """Hash of the registry line naming *model*'s file, else None."""
    if not registry:
        return None
    base = os.path.basename(model)
    try:
        lines = Path(registry).read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError:
        return None
    for line in lines:
        fields = line.split("|")
        if len(fields) > 2 and os.path.basename(fields[2].strip()) == base:
            return hashlib.sha256(line.encode()).hexdigest()
    return None


def build_pending(
    *,
    model: str,
    finalists: list[str],
    depths: str,
    reps: int,
    rounds: int,
    ngl: int | None,
    score: bool,
    sample_telemetry: bool,
    llama_bench: str,
    out: str,
    registry: str = "",
    box: str = "",
    bayesian_file: str = "",
) -> dict[str, Any]:
    return {
        "schema": SCHEMA,
        "created_at": datetime.now(timezone.utc).isoformat(),
        "model": model,
        "model_fingerprint": _model_fingerprint(model),
        "finalists": list(finalists),
        "depths": depths,
        "reps": reps,
        "rounds": rounds,
        "ngl": ngl,
        "score": score,
        "sample_telemetry": sample_telemetry,
        "llama_bench": llama_bench,
        "out": out,
        "registry": registry,
        "registry_row_sha256": _registry_row_sha256(registry, model),
        "box": box,
        "bayesian_file": bayesian_file,
    }


def write_pending(path: str, pending: dict[str, Any]) -> None:
    atomic_write_text(path, json.dumps(pending, sort_keys=True) + "\n")


def load_pending(path: str) -> dict[str, Any]:
    data = json.loads(Path(path).read_text(encoding="utf-8"))
    if not isinstance(data, dict) or data.get("schema") != SCHEMA:
        raise ValueError(f"pending record {path} is not schema {SCHEMA}")
    if not data.get("model") or not data.get("finalists"):
        raise ValueError(f"pending record {path} lacks model/finalists")
    return data


def validate_pending(pending: dict[str, Any]) -> list[str]:
    """Stale-combo guards: reasons resume must refuse, empty if fresh."""
    problems: list[str] = []
    model = str(pending.get("model") or "")
    recorded = pending.get("model_fingerprint")
    current = _model_fingerprint(model)
    if current is None:
        problems.append(f"model file no longer exists: {model}")
    elif recorded is not None and recorded != current:
        problems.append(f"model file changed since the pending record was written: {model}")
    registry = str(pending.get("registry") or "")
    recorded_row = pending.get("registry_row_sha256")
    if registry and recorded_row:
        if not os.path.exists(registry):
            problems.append(f"registry no longer exists: {registry}")
        elif _registry_row_sha256(registry, model) != recorded_row:
            problems.append(
                "registry row for this model changed since the pending record "
                "was written — finalists may be stale; re-run autotune instead"
            )
    return problems


def clear_pending(path: str) -> None:
    try:
        os.unlink(path)
    except OSError:
        pass
