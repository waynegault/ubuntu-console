"""The VS Code Testing-run recorder: hook surface and pure helpers.

The plugin is loaded with ``-p`` / by the patched extension wrapper, so no normal test
imports it.  Importing it here is the wiring: the five ``pytest_*`` hooks register as
runtime names, and their bodies reach the helpers.  The pure helpers are exercised
against a patched output base so nothing touches ``~/.cache``.
"""

from __future__ import annotations

import json
import os

import vscode_pytest_log as vpl


def test_the_five_pytest_hooks_exist() -> None:
    for name in (
        "pytest_configure",
        "pytest_collectreport",
        "pytest_runtest_logreport",
        "pytest_sessionfinish",
        "pytest_cmdline_main",
    ):
        assert callable(getattr(vpl, name)), name


def test_write_lands_a_complete_json_file_and_leaves_no_temporary(tmp_path, monkeypatch) -> None:
    monkeypatch.setattr(vpl, "BASE", tmp_path / "base")
    target = tmp_path / "run.json"
    vpl._write(target, {"status": "done", "counts": {"total": 1}})
    assert json.loads(target.read_text(encoding="utf-8")) == {
        "status": "done",
        "counts": {"total": 1},
    }
    assert not list(tmp_path.glob(".*.tmp")), "the atomic writer left a temporary behind"


def test_run_dir_is_stable_and_keyed_by_the_full_path(tmp_path, monkeypatch) -> None:
    monkeypatch.setattr(vpl, "BASE", tmp_path)
    one = vpl._run_dir("/repos/alpha")
    two = vpl._run_dir("/repos/alpha")
    other = vpl._run_dir("/elsewhere/alpha")
    assert one == two
    assert one != other, "two repos named alpha must not share a log directory"


def test_slug_is_filesystem_safe() -> None:
    slug = vpl._slug("a/b c:d")
    assert slug == "a-b-c-d"
    assert "/" not in slug


def test_prune_keeps_the_newest_runs_and_spares_latest(tmp_path, monkeypatch) -> None:
    """Detects: pruning by name order instead of mtime, or deleting latest.json."""
    monkeypatch.setattr(vpl, "KEEP", 2)
    for index in range(4):
        path = tmp_path / f"20260101T00000{index}Z.json"
        path.write_text("{}", encoding="utf-8")
        os.utime(path, (1_000 + index, 1_000 + index))
    latest = tmp_path / "latest.json"
    latest.write_text("{}", encoding="utf-8")
    vpl._prune(tmp_path)
    remaining = sorted(p.name for p in tmp_path.glob("*.json"))
    assert remaining == ["20260101T000002Z.json", "20260101T000003Z.json", "latest.json"]
