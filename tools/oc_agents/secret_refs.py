"""JSON5 OpenClaw config SecretRef planning and read-back verification."""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from tools.oc_agents.models import PatchVerifyResult, SecretRefPlan

# Canonical SecretRef mapping table validated against `openclaw config patch --dry-run`
# by tests/helpers/check-secret-ref-paths.py (which parses `entries = [...]`).
entries = [
    # Web Search Plugin API Keys
    ("plugins.entries.google.config.webSearch.apiKey", "GEMINI_API_KEY"),
    ("plugins.entries.brave.config.webSearch.apiKey", "BRAVE_API_KEY"),
    ("plugins.entries.tavily.config.webSearch.apiKey", "TAVILY_API_KEY"),
    ("plugins.entries.perplexity.config.webSearch.apiKey", "PERPLEXITY_API_KEY"),
    ("plugins.entries.xai.config.webSearch.apiKey", "XAI_API_KEY"),
    ("plugins.entries.moonshot.config.webSearch.apiKey", "MOONSHOT_API_KEY"),
    ("plugins.entries.firecrawl.config.webSearch.apiKey", "FIRECRAWL_API_KEY"),
    # Bundled Model Provider API Keys
    ("models.providers.deepseek.apiKey", "DEEPSEEK_API_KEY"),
    ("models.providers.openai.apiKey", "OPENAI_API_KEY"),
    ("models.providers.anthropic.apiKey", "ANTHROPIC_API_KEY"),
    ("models.providers.groq.apiKey", "GROQ_API_KEY"),
    ("models.providers.moonshot.apiKey", "MOONSHOT_API_KEY"),
    ("models.providers.openrouter.apiKey", "OPENROUTER_API_KEY"),
    ("models.providers.xai.apiKey", "XAI_API_KEY"),
    ("models.providers.qwen.apiKey", "QWEN_API_KEY"),
    ("models.providers.nvidia.apiKey", "NVIDIA_API_KEY"),
    ("models.providers.fireworks.apiKey", "FIREWORKS_API_KEY"),
    ("models.providers.huggingface.apiKey", "HUGGINGFACE_TOKEN"),
    # Tool / Platform / Control UI API Keys
    ("plugins.entries.firecrawl.config.webFetch.apiKey", "FIRECRAWL_API_KEY"),
    ("tools.web.search.serp.apiKey", "SERP_API_KEY"),
    ("gateway.controlUi.github.token", "GH_TOKEN"),
    # Skill credentials (installed skills live under skills.entries)
    ("skills.entries.typesafe-ai.apiKey", "TYPESAFE_API_KEY"),
    ("skills.entries.agentmail-cli.apiKey", "AGENTMAIL_API_KEY"),
    # Speech provider & Qwen Token Plan provider
    ("talk.providers.elevenlabs.apiKey", "ELEVENLABS_API_KEY"),
    ("models.providers.qwen-token-plan.apiKey", "QWEN_TOKEN_PLAN_API_KEY"),
]


def load_json5_config(path: Path) -> Any:
    """Load an OpenClaw JSON or JSON5 config file."""
    raw = path.read_text(encoding="utf-8", errors="strict")
    try:
        return json.loads(raw)
    except ValueError:
        stripped = re.sub(r"^\s*//.*$", "", raw, flags=re.M)
        return json.loads(re.sub(r",(\s*[}\]])", r"\1", stripped))


def _set_path(node: dict[str, Any], path: str, value: Any) -> None:
    parts = path.split(".")
    for part in parts[:-1]:
        node = node.setdefault(part, {})
    node[parts[-1]] = value


def _get_path(node: Any, path: str) -> Any:
    for part in path.split("."):
        if not isinstance(node, dict) or part not in node:
            return None
        node = node[part]
    return node


def _collect_config_refs(
    node: Any, refs_env: set[str], refs_other: list[tuple[str, str, Any]], prefix: str = ""
) -> None:
    if isinstance(node, dict):
        if isinstance(node.get("id"), str) and "source" in node:
            if node.get("source") == "env":
                refs_env.add(node["id"])
            else:
                refs_other.append((node["id"], prefix, node.get("source")))
        for key, value in node.items():
            next_prefix = f"{prefix}.{key}" if prefix else key
            _collect_config_refs(value, refs_env, refs_other, next_prefix)
    elif isinstance(node, list):
        for idx, value in enumerate(node):
            _collect_config_refs(value, refs_env, refs_other, f"{prefix}[{idx}]")


def _collect_write_env_ids(node: Any, out: set[str]) -> None:
    if isinstance(node, dict):
        if node.get("source") == "env" and isinstance(node.get("id"), str):
            out.add(node["id"])
        for value in node.values():
            _collect_write_env_ids(value, out)


def _collect_patch_leaves(node: Any, prefix: str = "") -> dict[str, dict[str, Any]]:
    found: dict[str, dict[str, Any]] = {}
    if isinstance(node, dict):
        if node.get("source") == "env" and isinstance(node.get("id"), str) and isinstance(node.get("provider"), str):
            found[prefix] = node
        for key, value in node.items():
            next_prefix = f"{prefix}.{key}" if prefix else key
            found.update(_collect_patch_leaves(value, next_prefix))
    return found


def _read_surface_env_names(path: Path) -> set[str]:
    found: set[str] = set()
    try:
        raw_lines = path.read_text(encoding="utf-8", errors="strict").splitlines()
    except FileNotFoundError:
        return found
    except OSError as exc:
        print(f"[tac] gateway env: cannot read {path} ({exc}); counting it as placing nothing", file=sys.stderr)
        return found
    for raw in raw_lines:
        stripped = raw.strip()
        if not stripped or stripped.startswith("#") or "=" not in stripped:
            continue
        body = stripped[7:] if stripped.startswith("export ") else stripped
        key = body.split("=", 1)[0].strip()
        if key:
            found.add(key)
    return found


def _read_manager_env_names(cache_dir: Path) -> tuple[set[str], str]:
    surface = "the user-manager env"
    try:
        proc = subprocess.run(
            ["systemctl", "--user", "show-environment"],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            timeout=20,
            check=False,
        )
        names = {line.split("=", 1)[0] for line in proc.stdout.splitlines() if "=" in line}
        return names, surface
    except (OSError, subprocess.SubprocessError) as exc:
        surface = f"the recorded push set (user-manager env unreadable: {exc})"
        resolved_path = cache_dir / "tac_win_api_keys.resolved"
        try:
            text = resolved_path.read_text(encoding="utf-8", errors="strict")
            names = {line.strip() for line in text.splitlines() if line.strip()}
            return names, surface
        except OSError as exc2:
            surface = f"no surface at all (user-manager env AND the recorded push set are unreadable: {exc2})"
            return set(), surface


def plan_secret_refs(
    config_path: Path | None = None,
    cache_dir: Path | None = None,
    home_dir: Path | None = None,
    env: Mapping[str, str] | None = None,
) -> SecretRefPlan:
    """Compute batched OpenClaw env-backed SecretRef patch and diagnostic messages."""
    env_map = os.environ if env is None else env
    resolved_home = Path(home_dir) if home_dir is not None else Path(env_map.get("HOME", str(Path.home())))
    resolved_cfg = (
        Path(config_path)
        if config_path is not None
        else Path(
            os.path.expanduser(env_map.get("OPENCLAW_CONFIG_PATH") or str(resolved_home / ".openclaw/openclaw.json"))
        )
    )
    resolved_cache = Path(cache_dir) if cache_dir is not None else Path(env_map.get("TAC_CACHE_DIR") or "/dev/shm")

    cfg: Any = {}
    try:
        cfg = json.loads(resolved_cfg.read_text(encoding="utf-8", errors="strict"))
    except Exception as exc:
        print(
            f"[tac] warning: could not read {resolved_cfg} ({exc}); patching from an empty config",
            file=sys.stderr,
        )

    patch: dict[str, Any] = {}
    changed = 0
    skipped = 0
    changed_paths: list[str] = []
    profiles = ((cfg.get("auth") or {}).get("profiles") or {}) if isinstance(cfg, dict) else {}

    for dot_path, var in entries:
        if not env_map.get(var):
            skipped += 1
            continue
        ref = {"source": "env", "provider": "default", "id": var}
        current = _get_path(cfg, dot_path)
        if current == ref:
            continue
        if isinstance(current, str) and current in profiles:
            skipped += 1
            continue
        if dot_path.startswith("models.providers.") and dot_path.endswith(".apiKey"):
            providers = (cfg.get("models") or {}).get("providers") if isinstance(cfg, dict) else None
            provider_name = dot_path.split(".")[2]
            if not isinstance(providers, dict) or provider_name not in providers:
                skipped += 1
                continue
        _set_path(patch, dot_path, ref)
        changed += 1
        changed_paths.append(dot_path)

    refs_cfg: set[str] = set()
    refs_other: list[tuple[str, str, Any]] = []
    _collect_config_refs(cfg, refs_cfg, refs_other)

    refs_write: set[str] = set()
    _collect_write_env_ids(patch, refs_write)
    refs_env = set(refs_cfg) | refs_write

    bridged: set[str] = set()
    cache_file = resolved_cache / "tac_win_api_keys"
    try:
        for line in cache_file.read_text(encoding="utf-8", errors="strict").splitlines():
            if line.startswith("export "):
                name = line[7:].split("=", 1)[0]
                if name and name == name.upper() and name.replace("_", "").isalnum():
                    bridged.add(name)
    except OSError as exc:
        print(f"[tac] gateway env: cannot read the bridge cache ({exc})", file=sys.stderr)

    env_msg_ok = ""
    env_msg_failed = ""
    if bridged:
        gaps = sorted({(v, p, s) for (v, p, s) in refs_other if v in bridged})
        surface_files = _read_surface_env_names(
            resolved_home / ".openclaw/gateway.systemd.env"
        ) | _read_surface_env_names(resolved_home / ".config/environment.d/90-openclaw.conf")
        manager_names, manager_surface = _read_manager_env_names(resolved_cache)

        def _render_env_msg(refs: set[str]) -> str:
            non_env_ids = {v for v, _p, _s in refs_other}
            placed = refs | non_env_ids | surface_files | manager_names
            unplaced = sorted(bridged - placed)
            out = f"{len(bridged & refs)} injected, {len(bridged - refs - non_env_ids)} waiting for a consumer"
            if gaps:
                out += " -- NOT injectable (config refs with a NON-env source): " + ", ".join(
                    f"{v}@{p} (source {s})" for v, p, s in gaps
                )
            if unplaced:
                out += (
                    " -- ON NO SURFACE (bridged, but named by no config ref and present on neither the unit "
                    f"EnvironmentFile, the environment.d drop-in, nor {manager_surface}): {', '.join(unplaced)}"
                )
            return out

        env_msg_ok = _render_env_msg(refs_env)
        env_msg_failed = _render_env_msg(refs_cfg)

    failed_note = ""
    if changed:
        tail = f"…(+{len(changed_paths) - 6})" if len(changed_paths) > 6 else ""
        failed_note = f" -- {changed} config ref write(s) NOT applied ({', '.join(changed_paths[:6])}{tail})"

    return SecretRefPlan(
        patch=patch,
        changed=changed,
        skipped=skipped,
        changed_paths=changed_paths,
        failed_note=failed_note,
        env_msg_ok=env_msg_ok,
        env_msg_failed=env_msg_failed,
    )


def verify_secret_ref_patch(config_path: Path, patch_json: str) -> PatchVerifyResult:
    """Re-read ``config_path`` after ``openclaw config patch`` and report landed vs missing paths."""
    want = _collect_patch_leaves(json.loads(patch_json))
    try:
        cfg = load_json5_config(Path(os.path.expanduser(str(config_path))))
    except (OSError, ValueError) as exc:
        print(f"[tac] could not re-read {config_path} to verify the write ({exc})", file=sys.stderr)
        return PatchVerifyResult(landed=0, total=len(want), missing=[])
    missing = [dot_path for dot_path, ref in want.items() if _get_path(cfg, dot_path) != ref]
    return PatchVerifyResult(landed=(len(want) - len(missing)), total=len(want), missing=missing)
