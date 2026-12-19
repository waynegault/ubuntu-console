"""Hermetic unit tests for ``tools.oc_agents`` package."""

from __future__ import annotations

import json
import sqlite3
from pathlib import Path

import pytest
from pydantic import ValidationError

from tools.oc_agents.auth_store import sync_auth_profile_stores
from tools.oc_agents.cli import main as oc_cli_main
from tools.oc_agents.env_names import gateway_resolved_env_names
from tools.oc_agents.models import AuthSyncResult, PatchVerifyResult, SecretRefPlan
from tools.oc_agents.secret_refs import entries, plan_secret_refs, verify_secret_ref_patch


def test_oc_agent_models_forbid_extra_and_bool_ints() -> None:
    with pytest.raises(ValidationError):
        SecretRefPlan.model_validate({"changed": 0, "skipped": 0, "extra": 1})
    with pytest.raises(ValidationError, match="boolean"):
        SecretRefPlan(changed=True, skipped=0)
    with pytest.raises(ValidationError, match="boolean"):
        PatchVerifyResult(landed=0, total=True)
    with pytest.raises(ValidationError, match="boolean"):
        AuthSyncResult(stores_written=True, stores_unchanged=0, skipped=0)


def test_secret_ref_planner_and_verifier_hermetic(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    assert any(path == "skills.entries.typesafe-ai.apiKey" and var == "TYPESAFE_API_KEY" for path, var in entries)

    home = tmp_path / "home"
    oc_dir = home / ".openclaw"
    env_dir = home / ".config/environment.d"
    cache = tmp_path / "cache"
    oc_dir.mkdir(parents=True)
    env_dir.mkdir(parents=True)
    cache.mkdir(parents=True)

    cfg_path = oc_dir / "openclaw.json"
    cfg_path.write_text(
        json.dumps(
            {
                "auth": {"profiles": {"openai:manual": {"provider": "openai"}}},
                "models": {
                    "providers": {
                        "deepseek": {},
                        "openai": {"apiKey": "openai:manual"},
                    }
                },
            }
        ),
        encoding="utf-8",
    )
    (oc_dir / "gateway.systemd.env").write_text("GATEWAY_ONLY=1\n", encoding="utf-8")
    (env_dir / "90-openclaw.conf").write_text("export DROPIN_ONLY=1\n", encoding="utf-8")
    (cache / "tac_win_api_keys").write_text(
        "export DEEPSEEK_API_KEY='sk-1'\nexport UNPLACED_VAR='u1'\n", encoding="utf-8"
    )
    (cache / "tac_win_api_keys.resolved").write_text("", encoding="utf-8")

    env = {"HOME": str(home), "DEEPSEEK_API_KEY": "sk-1", "OPENAI_API_KEY": "sk-2", "TYPESAFE_API_KEY": "ts-1"}
    plan = plan_secret_refs(config_path=cfg_path, cache_dir=cache, home_dir=home, env=env)
    assert plan.changed == 2
    assert "models.providers.deepseek.apiKey" in plan.changed_paths
    assert "skills.entries.typesafe-ai.apiKey" in plan.changed_paths
    assert "models.providers.openai.apiKey" not in plan.changed_paths
    assert "models.providers.anthropic.apiKey" not in plan.changed_paths
    assert "1 injected" in plan.env_msg_ok
    assert "UNPLACED_VAR" in plan.env_msg_ok
    assert "0 injected" in plan.env_msg_failed

    patch_json = json.dumps(plan.patch)
    vr_before = verify_secret_ref_patch(cfg_path, patch_json)
    assert vr_before.landed == 0
    assert vr_before.total == 2
    assert len(vr_before.missing) == 2

    # Simulate partial persistence (comments + trailing comma JSON5 format).
    cfg_path.write_text(
        '{\n  // json5 comment\n  "models": {"providers": {"deepseek": {"apiKey": {"source": "env", '
        '"provider": "default", "id": "DEEPSEEK_API_KEY"},}}},\n}\n',
        encoding="utf-8",
    )
    vr_partial = verify_secret_ref_patch(cfg_path, patch_json)
    assert vr_partial.landed == 1
    assert vr_partial.total == 2
    assert vr_partial.missing == ["skills.entries.typesafe-ai.apiKey"]

    monkeypatch.setenv("HOME", str(home))
    monkeypatch.setenv("DEEPSEEK_API_KEY", "sk-1")
    assert oc_cli_main(["verify-patch", "--config", str(cfg_path), "--patch", patch_json]) == 0


def test_auth_store_sync_and_env_names_hermetic(tmp_path: Path, capsys: pytest.CaptureFixture[str]) -> None:
    cfg = tmp_path / "openclaw.json"
    cfg.write_text(json.dumps({"agents": {"defaults": {"systemAgent": {"agentId": "main"}}}}), encoding="utf-8")
    agents_root = tmp_path / "agents"
    for agent in ("main", "helper"):
        db_dir = agents_root / agent / "agent"
        db_dir.mkdir(parents=True)
        con = sqlite3.connect(db_dir / "openclaw-agent.sqlite")
        con.execute("CREATE TABLE auth_profile_store (store_key TEXT PRIMARY KEY, store_json TEXT, updated_at INTEGER)")
        con.commit()
        con.close()

    res1 = sync_auth_profile_stores(agents_root, config_path=cfg, env={"DEEPSEEK_API_KEY": "sk-d"})
    assert res1.stores_written == 2
    assert res1.stores_unchanged == 0
    assert res1.config_error == ""

    res2 = sync_auth_profile_stores(agents_root, config_path=cfg, env={"DEEPSEEK_API_KEY": "sk-d"})
    assert res2.stores_written == 0
    assert res2.stores_unchanged == 2

    res_err = sync_auth_profile_stores(
        agents_root, config_path=(tmp_path / "missing.json"), env={"DEEPSEEK_API_KEY": "x"}
    )
    assert "FileNotFoundError" in res_err.config_error

    cfg.write_text(
        json.dumps({"models": {"providers": {"openai": {"apiKey": {"source": "env", "id": "OPENAI_API_KEY"}}}}}),
        encoding="utf-8",
    )
    rc = oc_cli_main(["env-names", "--config", str(cfg), "--state", str(tmp_path)])
    assert rc == 0
    out_names = capsys.readouterr().out.splitlines()
    assert out_names == ["DEEPSEEK_API_KEY", "OPENAI_API_KEY"]
    assert gateway_resolved_env_names(cfg, tmp_path) == ["DEEPSEEK_API_KEY", "OPENAI_API_KEY"]
