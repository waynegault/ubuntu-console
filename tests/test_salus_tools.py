"""The Salus tool registry must stay importable and complete.

Importing the module is the wiring: ``SALUS_TOOLS`` is a module-level table of
callables, so a test that imports it proves every tool function is registered and
that the agent-facing surface did not silently lose an entry.  Without it the whole
module reads as unreachable from a test, which is why its 17 functions were the
largest uncovered cluster on 2026-11-28.
"""

from __future__ import annotations

import salus_tools


def _entries() -> list[dict[str, object]]:
    entries: list[dict[str, object]] = salus_tools.SALUS_TOOLS
    return entries


def test_every_registered_tool_has_a_unique_name_and_a_callable() -> None:
    entries = _entries()
    names: list[str] = []
    for entry in entries:
        name, description, function = entry["name"], entry["description"], entry["callable"]
        assert isinstance(name, str) and name, entry
        assert isinstance(description, str) and description.strip(), name
        assert callable(function), name
        names.append(name)
    assert len(entries) >= 16, "the agent-facing tool table shrank"
    assert len(names) == len(set(names))


def test_the_registry_names_the_function_it_calls() -> None:
    """Detects: a table entry whose callable is a different function than its name."""
    for entry in _entries():
        name, function = entry["name"], entry["callable"]
        assert isinstance(name, str) and callable(function)
        assert getattr(function, "__name__", "") == name, name
