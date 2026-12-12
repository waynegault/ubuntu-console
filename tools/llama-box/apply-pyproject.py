#!/usr/bin/env python3
"""Apply this box's local-only pyproject.toml edits, idempotently.

WHY THIS IS A SCRIPT AND NOT A PATCH.  The edits were carried as a local commit in the
llama.cpp checkout until 2026-12-12; every pull replayed that commit, and the same commit
twice stopped a rebase because the working tree already held the result.  A patch file rots
against upstream the moment they touch the same lines, so this applies two named edits and
reports what it did:

  1. drop `source = "pypi"` from the torch entries.  Upstream names a source it never
     declares (only `pytorch` is declared, `priority = "explicit"`), so `poetry check`
     exits 1.  PyPI is the implicit default, so removing the key changes no resolution.
  2. register pytest markers for a run started at the repo root, where
     tools/server/tests/pytest.ini is not read.

Usage: apply-pyproject.py [--check] <path to pyproject.toml>
Exit:  0 = applied or already current, 1 = --check found work, 2 = bad invocation.
"""

from __future__ import annotations

import sys
from pathlib import Path

MARKERS_BLOCK = """# Also declared in tools/server/tests/pytest.ini, which pytest does not read when the run starts
# at the repo root (the editor's test adapter sets --rootdir to the workspace folder).
[tool.pytest.ini_options]
markers = [
    "heavy: requires a dedicated runner and large model downloads",
    "slow: marks tests as slow",
    "serial",
]

"""

PYPI_KEY = ', source = "pypi"'


def strip_pypi_sources(text: str) -> tuple[str, int]:
    """Remove the undeclared pypi source from torch entries; return the new text and count."""
    count = text.count(PYPI_KEY)
    return text.replace(PYPI_KEY, ""), count


def add_markers(text: str) -> tuple[str, bool]:
    """Insert the markers block before [build-system] unless it is already there."""
    if "[tool.pytest.ini_options]" in text:
        return text, False
    anchor = "[build-system]"
    if anchor not in text:
        raise SystemExit("pyproject.toml has no [build-system] section to anchor the markers block")
    return text.replace(anchor, MARKERS_BLOCK + anchor, 1), True


def main(argv: list[str]) -> int:
    check = False
    args = argv[1:]
    if args and args[0] == "--check":
        check = True
        args = args[1:]
    if len(args) != 1:
        print("usage: apply-pyproject.py [--check] <pyproject.toml>")
        return 2

    path = Path(args[0])
    if not path.is_file():
        print(f"ERROR: no such file: {path}")
        return 2

    original = path.read_text(encoding="utf-8")
    text, removed = strip_pypi_sources(original)
    text, added = add_markers(text)

    if text == original:
        print(f"unchanged: {path} (no pypi source left, markers registered)")
        return 0

    if check:
        print(f"would edit: {path}")
        if removed:
            print(f'  drop {removed} undeclared source = "pypi" entries')
        if added:
            print("  register [tool.pytest.ini_options] markers")
        return 1

    path.write_text(text, encoding="utf-8")
    print(f"edited: {path}")
    if removed:
        print(f'  dropped {removed} undeclared source = "pypi" entries')
    if added:
        print("  registered [tool.pytest.ini_options] markers")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
