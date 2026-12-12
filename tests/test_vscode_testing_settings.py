"""The workspace's VS Code testing settings are coherent and machine-neutral.

Criteria, both external to this file:

* VS Code's own extension manifests declare each `python-envs.*` key's scope.  Measured
  2026-12-12 against `ms-python.vscode-python-envs-1.46.0`: `defaultEnvManager` is
  **window**, `globalSearchPaths` is **machine**, `workspaceSearchPaths` is **resource**.
  A machine-scoped key cannot interpolate `${workspaceFolder}`.
* `docs/box-sensitive-code.md` §1 item 3: no single-box literal in shared code, and each
  box supplies its own facts.  `.vscode/` is tracked, so it is SHARED between the two boxes
  by construction — anything that must differ belongs in the per-box machine scope.

What each case catches:

* `test_workspace_settings_are_valid_json_with_a_pytest_path` — a hand-edit that breaks the
  file (VS Code silently ignores a malformed settings.json, so the panel goes dark with no
  message).
* `test_the_pytest_path_and_args_point_at_this_repo` — the panel pointed at another repo's
  venv, which shows a tree that is not this repo's.
* `test_no_workspace_folder_variable_in_a_machine_scoped_key` — the measured defect: this
  box's machine settings carried `python-envs.globalSearchPaths: ["${workspaceFolder}/.venv"]`
  while the extension declares that key `scope: machine`, so the variable could not resolve
  and the key's own default (`[".venv", "*/.venv"]`) already covered it.
"""

from __future__ import annotations

import json
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parents[1]
SETTINGS = REPO_ROOT / ".vscode" / "settings.json"

# Keys the extension declares `scope: machine` (measured above).  A workspace value for one
# of these is ignored with a warning at activation, so it is a defect here, not a style
# choice.
MACHINE_SCOPED = frozenset({"python-envs.globalSearchPaths", "python-envs.alwaysUseUv"})


def _settings() -> dict[str, object]:
    return json.loads(SETTINGS.read_text(encoding="utf-8"))


def test_workspace_settings_are_valid_json_with_a_pytest_path() -> None:
    """Catches a malformed .vscode/settings.json, which VS Code ignores silently."""
    data = _settings()
    assert data["python.testing.pytestEnabled"] is True
    assert data["python.testing.pytestPath"] == "${workspaceFolder}/.venv/bin/pytest"


def test_the_pytest_path_and_args_point_at_this_repo() -> None:
    """Catches the panel aimed at another repo's venv or a narrowed test directory."""
    data = _settings()
    assert data["python.testing.pytestArgs"] == ["tests"]
    assert data["python.testing.cwd"] == "${workspaceFolder}"
    assert data["python.testing.unittestEnabled"] is False


def test_no_workspace_folder_variable_in_a_machine_scoped_key() -> None:
    """Catches the measured machine-scope defect: an unresolvable `${workspaceFolder}`."""
    data = _settings()
    offending = {
        key: value for key, value in data.items() if key in MACHINE_SCOPED and "${workspaceFolder}" in json.dumps(value)
    }
    assert not offending, (
        f"{offending} uses ${{workspaceFolder}} in a key the extension declares scope: machine, "
        "where the variable cannot resolve — put it in the machine scope per box, or drop it"
    )
