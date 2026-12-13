"""Allow running ``python3 -m tools.oc_agents``."""

from __future__ import annotations

import sys

from tools.oc_agents.cli import main

if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
