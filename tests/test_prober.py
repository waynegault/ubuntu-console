"""The WSL2 GPU-process fallback must return rows, not raise, when nothing matches."""

from __future__ import annotations

from tools.box.prober import discover_wsl2_gpu_processes


def test_discover_returns_rows_and_honours_a_filter_that_matches_nothing() -> None:
    rows = discover_wsl2_gpu_processes("qwen-no-such-executable-xyz")
    assert isinstance(rows, list)
    assert rows == [], "a filter no process can match must not return a stray row"
