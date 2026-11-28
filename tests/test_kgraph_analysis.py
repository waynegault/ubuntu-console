"""Tests for scripts/kgraph/analysis.py — the ported graph-health capabilities.

Each case names the wrong outcome it detects:

* an analysis that reads MEMORY nodes as code would flood the wiring-gap report with
  claims that cannot have callers — the first real run produced 983 such rows;
* counting call SITES as isolated symbols puts `/usr/bin/smbd` and `bats` in a list of
  unwired functions, which is how a useful signal becomes noise;
* a call that resolved to a function must not be reported unresolved — that inverts
  the whole point of the check;
* coverage that counted a test-only reference as production coverage would report a
  function as tested when no product code calls it.
"""

from __future__ import annotations

from kgraph.analysis import (
    build_report,
    call_frequency,
    format_report,
    isolated_symbols,
    test_coverage as coverage_of,
    unresolved_calls,
)
from kgraph.models import Graph


def _node(node_id: str, label: str, node_type: str, file: str = "", language: str = "python"):
    return {"id": node_id, "label": label, "type": node_type, "file": file, "language": language}


def _edge(source: str, target: str, label: str = "calls"):
    return {"source": source, "target": target, "label": label}


def _graph(nodes, edges) -> Graph:
    return Graph.from_dict({"nodes": nodes, "edges": edges})


def test_isolated_symbols_ignores_memory_nodes():
    """Detects: memory claims counted as unwired code, drowning the real signal."""
    graph = _graph(
        [
            _node("ast_func:python:lonely", "lonely", "function", "scripts/a.py"),
            _node("claim:abc", "a preference", "claim", ""),
            _node("synthesis:xyz", "current state", "synthesis", ""),
        ],
        [],
    )
    labels = {s.label for s in isolated_symbols(graph)}
    assert labels == {"lonely"}, "only code symbols belong in the wiring-gap list"


def test_isolated_symbols_ignores_call_sites():
    """Detects: external commands listed as unwired functions."""
    graph = _graph(
        [
            _node("ast_call:bash:/usr/bin/smbd", "/usr/bin/smbd", "call", "", "bash"),
            _node("ast_file:x", "x", "file", "bin/x.sh", "bash"),
        ],
        [_edge("ast_file:x", "ast_call:bash:/usr/bin/smbd")],
    )
    assert isolated_symbols(graph) == ()


def test_isolated_symbols_separates_no_edge_from_defined_only():
    """Detects: collapsing degree 0 and degree 1, which makes the count meaningless."""
    graph = _graph(
        [
            _node("ast_func:python:orphan", "orphan", "function", "a.py"),
            _node("ast_func:python:declared", "declared", "function", "a.py"),
            _node("ast_file:a", "a", "file", "a.py"),
        ],
        [_edge("ast_file:a", "ast_func:python:declared", "defines")],
    )
    by_label = {s.label: s for s in isolated_symbols(graph)}
    assert by_label["orphan"].defined_only is False, "no edge at all is the stronger signal"
    assert by_label["declared"].defined_only is True


def test_resolved_call_is_not_reported_unresolved():
    """Detects: a call with a known target listed as unresolved."""
    graph = _graph(
        [
            _node("ast_call:python:helper", "helper", "call", "scripts/a.py"),
            _node("ast_func:python:helper", "helper", "function", "scripts/a.py"),
        ],
        [_edge("ast_call:python:helper", "ast_func:python:helper")],
    )
    assert unresolved_calls(graph) == ()


def test_class_constructor_is_a_resolved_call():
    """Detects: an instantiated class counted as a call with no known target."""
    graph = _graph(
        [
            _node("ast_call:python:Thing", "Thing", "call", "scripts/a.py"),
            _node("ast_class:python:Thing", "Thing", "class", "scripts/a.py"),
        ],
        [_edge("ast_call:python:Thing", "ast_class:python:Thing")],
    )
    assert unresolved_calls(graph) == ()


def test_external_command_is_flagged_not_hidden():
    """Detects: an external program counted as a code call with no target."""
    graph = _graph(
        [
            _node("ast_call:bash:/bin/ping", "/bin/ping", "call", "bin/x.sh", "bash"),
            _node("ast_call:bash:mystery", "mystery", "call", "bin/x.sh", "bash"),
        ],
        [],
    )
    rows = {r.label: r for r in unresolved_calls(graph)}
    assert rows["/bin/ping"].external is True
    assert rows["mystery"].external is False


def test_coverage_counts_a_test_reference_only():
    """Detects: production calls inflating coverage, or test calls missed."""
    graph = _graph(
        [
            _node("ast_file:tests", "tests/test_a.py", "file", "tests/test_a.py"),
            _node("ast_call:python:covered", "covered", "call", "tests/test_a.py"),
            _node("ast_func:python:covered", "covered", "function", "scripts/a.py"),
            _node("ast_func:python:untested", "untested", "function", "scripts/b.py"),
            _node("ast_file:prod", "prod", "file", "scripts/b.py"),
            _node("ast_call:python:untested", "untested", "call", "scripts/b.py"),
            _node("ast_func:python:untested2", "untested2", "function", "scripts/b.py"),
        ],
        [
            _edge("ast_file:tests", "ast_call:python:covered"),
            _edge("ast_call:python:covered", "ast_func:python:covered"),
            _edge("ast_file:prod", "ast_call:python:untested"),
            _edge("ast_call:python:untested", "ast_func:python:untested2"),
        ],
    )
    report = coverage_of(graph)
    assert "ast_func:python:covered" in report.covered
    assert "ast_func:python:untested2" in report.uncovered
    assert report.total == 3


def test_format_report_states_what_each_section_does_not_mean():
    """Detects: a report read as a dead-code verdict."""
    text = format_report(build_report(_graph([], [])))
    for phrase in ("not dead code", "NOT a dead-code claim", "not execution"):
        assert phrase in text, f"the report must caveat itself: missing {phrase!r}"


def test_call_frequency_counts_real_occurrences(tmp_path):
    """Detects: a frequency table built from one edge per pair, i.e. all counts 1."""
    (tmp_path / "a.py").write_text(
        "def helper():\n    return 1\n\n\ndef caller():\n    helper()\n    helper()\n    helper()\n",
        encoding="utf-8",
    )
    graph = _graph(
        [
            _node("ast_func:python:helper", "helper", "function", "a.py"),
            _node("ast_func:python:caller", "caller", "function", "a.py"),
        ],
        [],
    )
    freq = call_frequency(graph, tmp_path)
    pairs = {(c, e): n for c, e, n in freq.pairs}
    assert pairs[("caller", "helper")] == 3, "the count must be occurrences, not edges"
    assert freq.total_calls == 3


def test_call_frequency_excludes_command_names_and_unknown_callees(tmp_path):
    """Detects: `grep x63` in the table — a callee no graph edge could ever weight."""
    (tmp_path / "b.sh").write_text(
        "#!/usr/bin/env bash\nhelper() { :; }\ncaller() { helper; helper; grep x /dev/null; }\n",
        encoding="utf-8",
    )
    graph = _graph(
        [
            _node("ast_func:bash:helper", "helper", "function", "b.sh", "bash"),
            _node("ast_func:bash:caller", "caller", "function", "b.sh", "bash"),
        ],
        [],
    )
    freq = call_frequency(graph, tmp_path)
    pairs = {(c, e): n for c, e, n in freq.pairs}
    assert pairs[("caller", "helper")] == 2
    assert not any(callee == "grep" for _, callee, _ in freq.pairs)


def test_report_without_a_source_root_says_so_rather_than_printing_zero():
    """Detects: a missing root rendered as '0 call sites', i.e. a false measurement."""
    text = format_report(build_report(_graph([], [])))
    assert "pass --repo" in text


def test_coverage_against_the_real_extractor_scopes_to_production(tmp_path):
    """Detects: a coverage figure that is 0% (a wrong field), OR one whose denominator
    counts pytest test functions that are collected BY NAME and never called.

    The hand-built fixture above sets `file` on the file node by hand and therefore
    cannot disagree with the implementation; this case runs the extractor that produces
    the real graph.
    """
    from kgraph.ast_extractor import extract_repo_graph

    (tmp_path / "scripts").mkdir()
    (tmp_path / "tests").mkdir()
    (tmp_path / "scripts" / "a.py").write_text(
        "def helper():\n    return 1\n\n\ndef lonely():\n    return 2\n", encoding="utf-8"
    )
    (tmp_path / "tests" / "test_a.py").write_text(
        "from scripts.a import helper\n\n\ndef test_it():\n    helper()\n", encoding="utf-8"
    )
    graph = Graph.from_dict(extract_repo_graph(str(tmp_path)))
    report = coverage_of(graph)

    assert report.total == 2, "both PRODUCTION functions, and only those"
    assert "ast_func:python:scripts-a-py::helper" in report.covered, "a function called from tests/ is covered"
    assert "ast_func:python:scripts-a-py::lonely" in report.uncovered, "nothing reaches it"
    assert not any("test_it" in nid for nid in report.covered + report.uncovered), (
        "a pytest function is collected by name, not called, so it is not a denominator"
    )


def test_isolated_report_names_the_population_by_type():
    """Detects: a headline count read as "N dead FUNCTIONS" when most are classes.

    Measured on investigator 2026-11-26: 1,749 isolated symbols were 1,729 classes and
    20 functions, and the report printed one number with no breakdown.
    """
    graph = _graph(
        [
            _node("ast_class:python:Orphan", "Orphan", "class", "a.py"),
            _node("ast_func:python:lonely", "lonely", "function", "a.py"),
            _node("ast_file:a", "a", "file", "a.py"),
            # a `defines` edge leaves each subject at degree 1
        ],
        [
            _edge("ast_file:a", "ast_class:python:Orphan", "defines"),
            _edge("ast_file:a", "ast_func:python:lonely", "defines"),
        ],
    )
    report = build_report(graph)
    assert report.isolated_by_type == {"class": 1, "function": 1}
    assert sum(report.isolated_by_type.values()) == len(report.isolated)
    assert "by node type: class=1, function=1" in format_report(report)


def test_a_class_used_only_in_an_annotation_is_not_isolated(tmp_path):
    """Detects: a TypedDict used as a type reading as an unwired class — 5 of the 7
    isolated classes in the 2026-11-28 measurement were exactly this."""
    from kgraph.ast_extractor import extract_repo_graph

    (tmp_path / "a.py").write_text(
        "from typing import TypedDict\n\n\nclass Rec(TypedDict):\n    x: int\n\n\n"
        "def f(r: Rec) -> Rec:\n    return r\n",
        encoding="utf-8",
    )
    graph = Graph.from_dict(extract_repo_graph(str(tmp_path)))
    assert "Rec" not in {symbol.label for symbol in isolated_symbols(graph)}


def test_coverage_counts_a_module_level_registration(tmp_path):
    """Detects: an argparse/dispatch table counting as uncovered because nothing
    CALLS the handler in source — importing the module registers it."""
    from kgraph.ast_extractor import extract_repo_graph

    (tmp_path / "scripts").mkdir()
    (tmp_path / "tests").mkdir()
    (tmp_path / "scripts" / "a.py").write_text(
        "def cmd_one():\n    return 1\n\n\nCOMMANDS = {'one': cmd_one}\n\n\n"
        "def main():\n    return COMMANDS['one']()\n",
        encoding="utf-8",
    )
    (tmp_path / "tests" / "test_a.py").write_text(
        "from scripts.a import main\n\n\ndef test_it():\n    main()\n",
        encoding="utf-8",
    )
    graph = Graph.from_dict(extract_repo_graph(str(tmp_path)))
    report = coverage_of(graph)
    assert "ast_func:python:scripts-a-py::cmd_one" in report.covered


def test_the_isolated_headline_splits_documentation_from_callables():
    """Detects: one number read as "N dead symbols" when 98.9% were docstrings."""
    graph = _graph(
        [
            _node("ast_file:a", "a", "file", "a.py"),
            _node("ast_docstring:python:a.py:1:Do it.", "Do it.", "docstring", "a.py"),
            _node("ast_func:python:a-py::lonely", "lonely", "function", "a.py"),
            _node("ast_func:python:a-py::documented", "documented", "function", "a.py"),
        ],
        [
            _edge("ast_file:a", "ast_func:python:a-py::lonely", "defines"),
            _edge("ast_file:a", "ast_func:python:a-py::documented", "defines"),
            _edge("ast_docstring:python:a.py:1:Do it.", "ast_func:python:a-py::documented", "documents"),
        ],
    )
    text = format_report(build_report(graph))
    assert "1 callable symbols" in text
    assert "1 documentation-only" in text
    assert "Do it." not in text, "a docstring must not be listed as a callable gap"


def test_unresolved_calls_say_which_kind_they_are():
    """Detects: one 1,427-call number read as one defect; 712 of them are methods,
    which cannot be attributed without receiver type information."""
    call = _node("ast_call:python:a-py::get", "get", "call", "a.py")
    call["role"] = "method"
    graph = _graph([_node("ast_file:a", "a", "file", "a.py"), call], [])
    report = build_report(graph)
    assert report.unresolved[0].role == "method"
    assert "by kind: method=1" in format_report(report)


def test_a_test_that_runs_a_script_covers_its_main_chain_not_its_dead_helpers(tmp_path):
    """Detects: a script executed by a test counting as one `bash` call (all helpers
    uncovered), or the opposite cheat of crediting every function in the file."""
    from kgraph.ast_extractor import extract_repo_graph

    (tmp_path / "scripts").mkdir()
    (tmp_path / "tests").mkdir()
    (tmp_path / "scripts" / "tool.sh").write_text(
        "#!/usr/bin/env bash\nhelper() { :; }\ndead() { :; }\nmain() { helper; }\nmain\n",
        encoding="utf-8",
    )
    (tmp_path / "tests" / "test_x.bats").write_text(
        '#!/usr/bin/env bash\n@test "runs the tool" { bash scripts/tool.sh; }\n',
        encoding="utf-8",
    )
    raw = extract_repo_graph(str(tmp_path))
    assert any(
        edge["label"] == "runs_script"
        and edge["source"] == "ast_file:tests-test-x-bats"
        and edge["target"] == "ast_file:scripts-tool-sh"
        for edge in raw["edges"]
    ), "the test runs the script, but the graph did not record it"
    report = coverage_of(Graph.from_dict(raw))
    assert "ast_func:bash:scripts-tool-sh::main" in report.covered
    assert "ast_func:bash:scripts-tool-sh::helper" in report.covered
    assert "ast_func:bash:scripts-tool-sh::dead" in report.uncovered, (
        "a helper no executed path calls must stay uncovered"
    )


def test_a_script_run_through_a_file_variable_is_still_an_edge(tmp_path):
    """Detects: `TOOL="$REPO_ROOT/scripts/x.sh"; bash "$TOOL"` losing the edge —
    the shape every hook suite in this repo uses."""
    from kgraph.ast_extractor import extract_repo_graph

    (tmp_path / "scripts").mkdir()
    (tmp_path / "tests").mkdir()
    (tmp_path / "scripts" / "tool.sh").write_text("#!/usr/bin/env bash\nmain() { :; }\nmain\n", encoding="utf-8")
    (tmp_path / "tests" / "test_x.bats").write_text(
        '#!/usr/bin/env bash\nTOOL="$REPO_ROOT/scripts/tool.sh"\n@test "runs" { bash "$TOOL"; }\n',
        encoding="utf-8",
    )
    raw = extract_repo_graph(str(tmp_path))
    assert any(
        edge["label"] == "runs_script"
        and edge["source"] == "ast_file:tests-test-x-bats"
        and edge["target"] == "ast_file:scripts-tool-sh"
        for edge in raw["edges"]
    )
