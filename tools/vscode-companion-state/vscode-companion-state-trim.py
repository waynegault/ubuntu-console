#!/usr/bin/env python3
"""Bound the Qwen companion's conversation blob inside VS Code's extension state.

WHY THIS EXISTS
    The companion persists its ENTIRE WebView conversation history in ONE
    `globalState` value — key `qwenlm.qwen-code-vscode-ide-companion` — inside the
    profile's state DB.  On this box that value reached 75,342,349 bytes (1006
    conversations, 12,095 messages) and VS Code logged its own warning:

        large extension state detected (extensionId: qwenlm.qwen-code-vscode-ide-companion,
        global: true): 73577.216796875kb.  Consider to use 'storageUri' or
        'globalStorageUri' to store this data on disk instead.

    VS Code serialises extension state wholesale on write and loads that DB at window
    start, so the blob is a per-write and per-startup cost, not just disk.  The durable
    fix is the extension moving the store to disk (QwenLM/qwen-code#14262); until that
    lands, this tool bounds the local copy.  It is the same shape as the transcript
    retention policy, because it is the same problem one store over.

CONTRACT
    no arguments    DRY RUN: print exactly what would be removed, change NOTHING.
    --apply         the only path that writes the VALUE.  Takes a timestamped backup
                    FIRST, then rewrites the value; re-reads and re-reports afterwards.
    --vacuum        compact each state DB instead of trimming.  Deleting a value frees
                    PAGES, and only a VACUUM returns them (measured 2026-10-15: the key
                    fell 75,342,349 -> 297 bytes while the file stayed at 153,202,688
                    with 152,252,416 free).  Reports alone; --vacuum --apply gzips the
                    DB to the backup home first, then VACUUMs and re-reports from disk.
                    It writes the DB FILE; --apply writes the value.
    --keep-days N   keep conversations that HAVE MESSAGES and were updated within N days
                    (default 90).  Conversations with no messages are always dropped —
                    measured 2026-10-15: 641 of 1006 held nothing at all.
    --state-dir D   override the auto-detected VS Code user-data dir.
    --backup-dir D  override the backup home (default $LLM_STATE_DIR/backups, else ~/.llm/backups).
    -h / --help     this text.

PRECONDITION — READ IT
    VS Code must be CLOSED.  The running app caches extension state in memory and flushes
    it, so a write made under a live window can be silently overwritten (a trim) or refused
    with "database is locked" (a VACUUM — the refusal is reported, not a crash).  This tool
    cannot see the Windows-side app from inside WSL, so it states the precondition and
    requires --apply rather than pretending it can check.
"""

from __future__ import annotations

import argparse
import gzip
import json
import os
import shutil
import sqlite3
import sys
import time
from pathlib import Path

KEY = "qwenlm.qwen-code-vscode-ide-companion"
DEFAULT_KEEP_DAYS = 90


def _atomic_write_bytes():
    """fsutil.atomic_write_bytes resolved by path — this script runs standalone,
    so ``tools`` is not importable; ``tools/fsutil.py`` is two levels up."""
    import importlib.util as _ilu

    fsutil = Path(__file__).resolve().parent.parent / "fsutil.py"
    spec = _ilu.spec_from_file_location("_vscode_companion_state_fsutil", fsutil)
    if spec is None or spec.loader is None:
        raise ImportError(f"no loader for {fsutil}")
    module = _ilu.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.atomic_write_bytes


def candidate_user_dirs(explicit: str | None = None) -> list[Path]:
    """The VS Code user-data dir(s) to search, most specific first."""
    if explicit:
        return [Path(explicit)]
    dirs = []
    env = os.environ.get("VSCODE_USER_DIR")
    if env:
        dirs.append(Path(env))
    # The Windows app's user dir is where this window's profile actually lives
    # (measured: profileAssociations bind the WSL workspace to a Windows profile).
    for p in (
        Path("/mnt/c/Users/wayne/AppData/Roaming/Code/User"),
        Path("/mnt/c/Users/wayne/AppData/Roaming/Code - Insiders/User"),
        Path.home() / ".vscode-server/data/User",
    ):
        if p.is_dir():
            dirs.append(p)
    return dirs


def state_dbs(user_dir: Path) -> list[Path]:
    """Every state.vscdb under a user dir, profile ones included."""
    found = []
    top = user_dir / "globalStorage/state.vscdb"
    if top.is_file():
        found.append(top)
    profiles = user_dir / "profiles"
    if profiles.is_dir():
        found.extend(sorted(profiles.glob("*/globalStorage/state.vscdb")))
    return found


def read_blob(db: Path) -> bytes | None:
    """The raw value, or None when this DB cannot hold the key at all."""
    conn = sqlite3.connect(f"file:{db}?mode=ro", uri=True, timeout=10)
    try:
        have = conn.execute("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'ItemTable'").fetchone()
        if have is None:
            # e.g. the remote server's state.vscdb can exist at 0 bytes with no tables;
            # a DB without ItemTable holds no extension state, which is not an error.
            return None
        row = conn.execute("SELECT value FROM ItemTable WHERE key = ?", (KEY,)).fetchone()
    finally:
        conn.close()
    if row is None:
        return None
    value = row[0]
    # `bytes(value)` rather than returning the value: sqlite3 can hand back a
    # `bytearray`, which is deliberately NOT part of this function's `bytes` contract.
    return bytes(value) if isinstance(value, (bytes, bytearray)) else str(value).encode()


def split(state: dict, keep_days: int, now_ms: float) -> tuple[list[dict], list[dict]]:
    """(keep, drop) under the stated rule.  Pure — the selftest drives this."""
    cutoff = now_ms - keep_days * 86_400_000
    keep: list[dict] = []
    drop: list[dict] = []
    for conv in state.get("conversations", []) or []:
        has_messages = bool(conv.get("messages"))
        recent = float(conv.get("updatedAt") or 0) >= cutoff
        (keep if (has_messages and recent) else drop).append(conv)
    return keep, drop


def projected(state: dict, keep: list) -> bytes:
    """Exactly what --apply would store: the state with `conversations` replaced."""
    out = dict(state)
    out["conversations"] = keep
    return json.dumps(out, separators=(",", ":")).encode()


def describe(state: dict, keep: list, drop: list, before: int) -> str:
    after = len(projected(state, keep))
    lines = [
        f"  conversations: {len(keep) + len(drop)} -> {len(keep)}  (dropping {len(drop)})",
        f"  bytes:         {before:,} -> {after:,}  (reclaiming {before - after:,})",
        "  by rule:       kept = has messages AND updated within the window;",
        f"                 dropped = empty or older ({len(drop)} here)",
    ]
    return "\n".join(lines)


def apply_trim(db: Path, state: dict, keep: list, backup_dir: Path) -> dict:
    """Back up, rewrite the value, then re-read.  Returns a result summary."""
    backup_dir.mkdir(parents=True, exist_ok=True)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    backup = backup_dir / f"companion-conversations-{stamp}.json.gz"
    _atomic_write_bytes()(backup, gzip.compress(json.dumps(state, separators=(",", ":")).encode()))
    payload = projected(state, keep)
    conn = sqlite3.connect(db, timeout=20)
    try:
        # Bind TEXT, not bytes: VS Code writes this column as TEXT, and a BLOB is read back as
        # a non-string, so the extension host logs "[extHostStorage] unexpected error parsing
        # storage contents … not valid JSON" on its next start (measured 2026-10-15).
        conn.execute("UPDATE ItemTable SET value = ? WHERE key = ?", (payload.decode(), KEY))
        conn.commit()
    finally:
        conn.close()
    fresh = read_blob(db)
    after = json.loads(fresh) if fresh else {}
    return {
        "backup": backup,
        "wrote": len(payload),
        "after_bytes": len(fresh or b""),
        "after_conversations": len(after.get("conversations", []) or []),
    }


def freelist_bytes(db: Path) -> int:
    """Bytes SQLite can hand back to the filesystem: free pages x page size.

    READ-ONLY, so it answers for a DB VS Code currently holds open, and 0 for a DB with
    no tables to compact.  This is the measure the trim cannot move: deleting a value
    frees PAGES, and only a VACUUM returns them (measured 2026-10-15 — the companion's
    key fell from 75 MB to 297 bytes and the file stayed at 153,202,688).
    """
    conn = sqlite3.connect(f"file:{db}?mode=ro", uri=True, timeout=10)
    try:
        page_size = conn.execute("PRAGMA page_size").fetchone()[0]
        free_pages = conn.execute("PRAGMA freelist_count").fetchone()[0]
    finally:
        conn.close()
    return int(page_size) * int(free_pages)


def vacuum_db(db: Path, backup_dir: Path) -> dict:
    """Back the DB up, VACUUM it, and report the sizes read back from DISK."""
    before = db.stat().st_size
    backup_dir.mkdir(parents=True, exist_ok=True)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    slug = db.parent.parent.parent.name or "state"
    backup = backup_dir / f"state-vscdb-{slug}-{stamp}.sqlite.gz"
    # Streamed to a .part sibling then renamed: the DB can be hundreds of MB, so
    # it cannot be buffered for fsutil.atomic_write_bytes; os.replace gives the
    # same never-a-partial-file guarantee.
    part = backup.with_name(backup.name + ".part")
    with db.open("rb") as src, gzip.open(part, "wb") as dst:
        shutil.copyfileobj(src, dst)
        dst.flush()
        os.fsync(dst.fileno())
    os.replace(part, backup)
    conn = sqlite3.connect(db, timeout=60)
    try:
        conn.execute("VACUUM")
    finally:
        conn.close()
    return {"backup": backup, "before": before, "after": db.stat().st_size}


def run_vacuum(dbs: list[Path], apply: bool, backup_dir: Path) -> int:
    """Report — and with APPLY, perform — one VACUUM per state DB."""
    print(f"mode: {'APPLY' if apply else 'DRY RUN (nothing will be written)'}")
    print("rule: compact each DB, returning pages freed by deleted values")
    if apply:
        print("PRECONDITION: VS Code must be CLOSED — it holds the DB open, and a VACUUM")
        print("              against a live DB is refused ('database is locked').")
    print()
    rc = 0
    for db in dbs:
        free = freelist_bytes(db)
        print(f"{db}")
        print(f"  size: {db.stat().st_size:,} bytes,  free pages: {free:,} bytes")
        if free == 0:
            print("  nothing to compact")
            print()
            continue
        if not apply:
            print("  (dry run — pass --vacuum --apply with VS Code closed to compact this)")
            print()
            continue
        try:
            res = vacuum_db(db, backup_dir)
        except sqlite3.OperationalError as exc:
            # Not a crash: a live VS Code is the expected reason, and it is the operator's
            # to clear - so name it and keep going rather than half-compacting a profile.
            print(f"  REFUSED: {exc} — is VS Code still open?", file=sys.stderr)
            rc = 1
            print()
            continue
        print(f"  backup:        {res['backup']} ({res['backup'].stat().st_size:,} bytes gz)")
        print(f"  after VACUUM:  {res['after']:,} bytes  (reclaimed {res['before'] - res['after']:,})")
        print()
    return rc


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(
        prog="vscode-companion-state-trim.py",
        description="Bound the companion's conversation blob in VS Code extension state.",
    )
    ap.add_argument("--apply", action="store_true", help="write the trim (backup taken first)")
    ap.add_argument(
        "--vacuum",
        action="store_true",
        help="compact each state DB instead of trimming: returns freed pages to the "
        "filesystem.  Reports only unless --apply",
    )
    ap.add_argument(
        "--keep-days",
        type=int,
        default=DEFAULT_KEEP_DAYS,
        help=f"keep conversations with messages updated within N days (default {DEFAULT_KEEP_DAYS})",
    )
    ap.add_argument("--state-dir", default=None, help="VS Code user-data dir")
    ap.add_argument(
        "--backup-dir",
        default=os.path.join(
            os.environ.get("LLM_STATE_DIR", os.path.expanduser("~/.llm")),
            "backups",
        ),
    )
    args = ap.parse_args(argv)

    user_dirs = candidate_user_dirs(args.state_dir)
    targets = [(d, db) for d in user_dirs for db in state_dbs(d)]
    if not targets:
        print("no state.vscdb found; searched:", ", ".join(str(d) for d in user_dirs), file=sys.stderr)
        return 2

    if args.vacuum:
        return run_vacuum([db for _d, db in targets], args.apply, Path(args.backup_dir))

    now_ms = time.time() * 1000
    print(f"mode: {'APPLY' if args.apply else 'DRY RUN (nothing will be written)'}")
    print(f"rule: keep conversations with messages updated within {args.keep_days} days; drop empty ones")
    if args.apply:
        print("PRECONDITION: VS Code must be CLOSED — a live window can overwrite this write.")
    print()

    rc = 0
    for _user_dir, db in targets:
        blob = read_blob(db)
        if blob is None:
            print(f"{db}\n  (no ItemTable or no such key — nothing to do)")
            print()
            continue
        state = json.loads(blob)
        keep, drop = split(state, args.keep_days, now_ms)
        print(f"{db}")
        print(describe(state, keep, drop, len(blob)))
        if not drop:
            print("  nothing to do — already within the rule")
            print()
            continue
        if args.apply:
            res = apply_trim(db, state, keep, Path(args.backup_dir))
            print(f"  backup:        {res['backup']} ({res['backup'].stat().st_size:,} bytes gz)")
            print(f"  after re-read: {res['after_bytes']:,} bytes, {res['after_conversations']} conversations")
            if res["after_conversations"] != len(keep):
                print("  MISMATCH: the re-read disagrees with the write — investigate", file=sys.stderr)
                rc = 1
        else:
            print("  (dry run — pass --apply with VS Code closed to write this)")
        print()
    return rc


if __name__ == "__main__":
    sys.exit(main())
