"""Discover env-backed SecretRef variable names referenced by OpenClaw config and stores."""

from __future__ import annotations

import glob
import json
import os
import re
import shutil
import sqlite3
import tempfile
from pathlib import Path
from typing import Any


def _load_json5_optional(path: Path) -> Any:
    if not path.is_file():
        return None
    raw = path.read_text(encoding="utf-8", errors="strict")
    try:
        return json.loads(raw)
    except Exception:
        try:
            stripped = re.sub(r"^\s*//.*$", "", raw, flags=re.M)
            return json.loads(re.sub(r",(\s*[}\]])", r"\1", stripped))
        except Exception:
            return None


def gateway_resolved_env_names(config_path: Path, state_dir: Path) -> list[str]:
    """Return sorted unique env var names referenced as SecretRefs across config and agent stores."""
    names: set[str] = set()
    doc = _load_json5_optional(config_path)
    if doc is not None:
        stack: list[Any] = [doc]
        while stack:
            node = stack.pop()
            if isinstance(node, dict):
                if node.get("source") == "env" and isinstance(node.get("id"), str):
                    names.add(node["id"])
                stack.extend(node.values())
            elif isinstance(node, list):
                stack.extend(node)

    pattern = os.path.join(str(state_dir), "agents", "*", "agent", "openclaw-agent.sqlite")
    for db_path in glob.glob(pattern):
        try:
            with tempfile.TemporaryDirectory(prefix="oc-envnames-") as tmpdir:
                tmp_db = os.path.join(tmpdir, "store.sqlite")
                shutil.copy(db_path, tmp_db)
                conn = sqlite3.connect(f"file:{tmp_db}?mode=ro", uri=True)
                try:
                    for (blob,) in conn.execute("select store_json from auth_profile_store"):
                        for hit in re.finditer(r'"id"\s*:\s*"([A-Z_][A-Z0-9_]*)"', blob or ""):
                            names.add(hit.group(1))
                finally:
                    conn.close()
        except Exception:
            continue

    return sorted(names)
