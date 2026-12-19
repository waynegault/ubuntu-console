"""Per-agent SQLite auth-profile SecretRef store synchronization."""

from __future__ import annotations

import json
import os
import sqlite3
import time
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from tools.oc_agents.models import AuthSyncResult

_AUTH_MAP: tuple[tuple[str, str, str, str], ...] = (("deepseek", "deepseek", "api_key", "DEEPSEEK_API_KEY"),)


def sync_auth_profile_stores(
    agents_root: Path,
    config_path: Path | None = None,
    env: Mapping[str, str] | None = None,
) -> AuthSyncResult:
    """Synchronize env-backed SecretRefs into per-agent SQLite auth profile stores."""
    env_map = os.environ if env is None else env
    resolved_cfg = (
        Path(config_path) if config_path is not None else Path(env_map.get("HOME", "")) / ".openclaw" / "openclaw.json"
    )

    default_agent = ""
    config_error = ""
    try:
        doc = json.loads(resolved_cfg.read_text(encoding="utf-8", errors="strict"))
        default_agent = str(
            (((doc.get("agents") or {}).get("defaults") or {}).get("systemAgent") or {}).get("agentId") or ""
        )
    except Exception as exc:
        config_error = f"{type(exc).__name__}: {exc}"

    changed = 0
    unchanged = 0
    skipped = 0
    if agents_root.is_dir():
        for name in sorted(os.listdir(agents_root)):
            db = agents_root / name / "agent" / "openclaw-agent.sqlite"
            if not db.is_file():
                continue
            con = sqlite3.connect(db, timeout=8.0)
            try:
                row = con.execute("SELECT store_json FROM auth_profile_store WHERE store_key='primary'").fetchone()
                store: dict[str, Any] = json.loads(row[0]) if row else {"version": 1, "profiles": {}}
                raw_profiles = store.get("profiles")
                if not isinstance(raw_profiles, dict):
                    raw_profiles = {}
                    store["profiles"] = raw_profiles
                profiles_map: dict[str, Any] = raw_profiles
                for pid, provider, ctype, var in _AUTH_MAP:
                    if not env_map.get(var):
                        skipped += 1
                        continue
                    ref = {"source": "env", "provider": "default", "id": var}
                    profile: dict[str, Any] = {"type": ctype, "provider": provider}
                    profile["keyRef" if ctype == "api_key" else "tokenRef"] = ref
                    profiles_map[pid] = profile
                if default_agent and name == default_agent:
                    for _pid, provider, ctype, var in _AUTH_MAP:
                        if not env_map.get(var):
                            continue
                        extra_ref = {"source": "env", "provider": provider, "id": var}
                        extra: dict[str, Any] = {"type": ctype, "provider": provider}
                        extra["keyRef" if ctype == "api_key" else "tokenRef"] = extra_ref
                        profiles_map[f"{provider}:default"] = extra
                if row and json.loads(row[0]) == store:
                    unchanged += 1
                    continue
                new_json = json.dumps(store, sort_keys=True)
                con.execute(
                    "INSERT OR REPLACE INTO auth_profile_store (store_key, store_json, updated_at) "
                    "VALUES ('primary', ?, ?)",
                    (new_json, int(time.time() * 1000)),
                )
                con.commit()
                changed += 1
            finally:
                con.close()

    return AuthSyncResult(
        stores_written=changed,
        stores_unchanged=unchanged,
        skipped=skipped,
        default_agent=default_agent,
        config_error=config_error,
    )
