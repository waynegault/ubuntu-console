"""Module entrypoint for ``python3 -m tools.autotune``."""

from __future__ import annotations

import sys

from tools.autotune.cli import main

if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
