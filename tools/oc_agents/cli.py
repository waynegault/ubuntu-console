"""CLI entrypoint exposing ``tools.oc_agents`` helpers to shell scripts."""

from __future__ import annotations

import argparse
import json
import os
from collections.abc import Sequence
from pathlib import Path


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="tools.oc_agents", description="Typed OpenClaw agent & SecretRef helpers")
    sub = parser.add_subparsers(dest="command", required=True)

    p_plan = sub.add_parser("plan-secret-refs", help="Plan batched OpenClaw SecretRef patch and status messages")
    p_plan.add_argument("--config", default="", help="Path to openclaw.json (defaults to OPENCLAW_CONFIG_PATH)")
    p_plan.add_argument("--cache-dir", default="", help="Cache dir holding tac_win_api_keys")
    p_plan.add_argument("--home-dir", default="", help="Home dir containing .openclaw / .config")

    p_ver = sub.add_parser("verify-patch", help="Re-read openclaw.json and count landed patch paths")
    p_ver.add_argument("--config", required=True)
    p_ver.add_argument("--patch", required=True)

    p_auth = sub.add_parser("sync-auth-stores", help="Sync per-agent SQLite auth profile SecretRefs")
    p_auth.add_argument("--agents-root", required=True)
    p_auth.add_argument("--config", default="", help="Path to openclaw.json for default systemAgent lookup")

    p_env = sub.add_parser("env-names", help="List sorted env var names resolved as OpenClaw SecretRefs")
    p_env.add_argument("--config", required=True)
    p_env.add_argument("--state", required=True)

    return parser


def main(argv: Sequence[str] | None = None) -> int:
    """Dispatch ``tools.oc_agents`` subcommands."""
    parser = _build_parser()
    args = parser.parse_args(list(argv) if argv is not None else None)
    cmd = args.command

    if cmd == "env-names":
        from tools.oc_agents.env_names import gateway_resolved_env_names

        for name in gateway_resolved_env_names(Path(args.config), Path(args.state)):
            print(name)
        return 0

    if cmd == "plan-secret-refs":
        from tools.oc_agents.secret_refs import plan_secret_refs

        plan = plan_secret_refs(
            config_path=Path(args.config) if args.config else None,
            cache_dir=Path(args.cache_dir) if args.cache_dir else None,
            home_dir=Path(args.home_dir) if args.home_dir else None,
            env=os.environ,
        )
        print(json.dumps(plan.patch))
        print(plan.changed)
        print(plan.skipped)
        print(plan.env_msg_ok)
        print(plan.env_msg_failed)
        print(plan.failed_note)
        return 0

    if cmd == "verify-patch":
        from tools.oc_agents.secret_refs import verify_secret_ref_patch

        vr = verify_secret_ref_patch(Path(args.config), args.patch)
        print(vr.landed)
        print(vr.total)
        print(",".join(vr.missing))
        return 0

    if cmd == "sync-auth-stores":
        from tools.oc_agents.auth_store import sync_auth_profile_stores

        sr = sync_auth_profile_stores(
            agents_root=Path(args.agents_root),
            config_path=Path(args.config) if args.config else None,
            env=os.environ,
        )
        print(sr.stores_written)
        print(sr.stores_unchanged)
        print(sr.config_error)
        return 0

    return 2
