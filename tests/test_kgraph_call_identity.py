"""Call-site identity: the graph must name WHO calls a function, not just which file.

Each case names the wrong outcome it detects:

* without caller identity, a call made only from dead code keeps its target looking
  live, and no per-call analysis (frequency, unused call edges) can be attributed;
* without argument-call detection, a function dispatched as `run_it helper` looks
  callerless — measured 2026-11-26 on `_oc_promote_pass`, which is only ever invoked
  as an argument and was reported dead;
* if ANY argument word became a call, a path or a flag would invent a caller for a
  function of the same name, so a dead function could hide behind an unrelated string.
"""

from __future__ import annotations

import textwrap

import pytest

from _paths import SCRIPT_DIR  # noqa: F401  (import puts scripts/ on sys.path)

from kgraph.ast_extractor import extract_repo_graph


def _graph(tmp_path, filename: str, body: str):
    (tmp_path / filename).write_text(textwrap.dedent(body).lstrip(), encoding="utf-8")
    return extract_repo_graph(str(tmp_path))


def _edges(graph):
    """(source, target, label) for every edge, in either serialisation."""
    out = set()
    for e in graph["edges"]:
        src = e.get("source") or e.get("from")
        dst = e.get("target") or e.get("to")
        out.add((src, dst, e.get("label")))
    return out


def test_bash_caller_is_the_enclosing_function(tmp_path):
    """Detects: a call attributed only to the file, so "who calls it" is unanswerable."""
    g = _graph(
        tmp_path,
        "a.sh",
        """
        #!/usr/bin/env bash
        helper() { echo hi; }
        caller() { helper; }
        """,
    )
    edges = _edges(g)
    assert ("ast_func:bash:a-sh::caller", "ast_call:bash:a-sh::helper", "calls") in edges, (
        "the enclosing function must be recorded as the caller"
    )
    assert ("ast_call:bash:a-sh::helper", "ast_func:bash:a-sh::helper", "calls") in edges


def test_bash_function_passed_as_an_argument_is_a_call(tmp_path):
    """Detects: `run_it helper` leaving `helper` with no caller at all."""
    g = _graph(
        tmp_path,
        "a.sh",
        """
        #!/usr/bin/env bash
        callback() { echo hi; }
        run_it() { "$@"; }
        main() { run_it callback; }
        """,
    )
    edges = _edges(g)
    assert ("ast_func:bash:a-sh::main", "ast_call:bash:a-sh::callback", "calls") in edges
    assert ("ast_call:bash:a-sh::callback", "ast_func:bash:a-sh::callback", "calls") in edges


def test_an_argument_that_is_not_a_known_function_is_not_a_call(tmp_path):
    """Detects: over-matching, where a path or flag invents a caller for a dead function."""
    g = _graph(
        tmp_path,
        "a.sh",
        """
        #!/usr/bin/env bash
        callback() { echo hi; }
        run_it() { "$@"; }
        main() { run_it /tmp/some/path --flag; }
        """,
    )
    edges = _edges(g)
    assert not any(dst == "ast_call:bash:a-sh::callback" for _, dst, _ in edges), (
        "no real call site exists, so no call node may be created"
    )
    assert ("ast_func:bash:a-sh::main", "ast_call:bash:a-sh::callback", "calls") not in edges


def test_python_caller_is_the_enclosing_function(tmp_path):
    """Detects: Python calls attributed to the file only, as bash was."""
    g = _graph(
        tmp_path,
        "m.py",
        """
        def helper():
            return 1


        def caller():
            return helper()
        """,
    )
    edges = _edges(g)
    assert ("ast_func:python:m-py::caller", "ast_call:python:m-py::helper", "calls") in edges


@pytest.mark.parametrize("lang_file", ["a.sh"])
def test_file_level_edges_are_retained(tmp_path, lang_file):
    """Detects: the caller edge replacing the file edge instead of joining it."""
    g = _graph(
        tmp_path,
        lang_file,
        """
        #!/usr/bin/env bash
        helper() { echo hi; }
        caller() { helper; }
        """,
    )
    edges = _edges(g)
    assert any(src.startswith("ast_file:") and dst == "ast_call:bash:a-sh::helper" for src, dst, _ in edges), (
        "the file -> call edge must survive; consumers count callers by file"
    )


def test_python_function_used_as_a_table_value_is_a_call(tmp_path):
    """Detects: a CLI dispatch handler looked dead because it is only NAMED in a dict.

    `"benchmark": cmd_benchmark,` reaches the function; no call syntax exists, so a
    call-only extractor reports it unused (measured 2026-11-26: cmd_benchmark,
    cmd_audit and cmd_serve were all in the unused list).
    """
    g = _graph(
        tmp_path,
        "cli.py",
        """
        def cmd_benchmark():
            return 1


        COMMANDS = {"benchmark": cmd_benchmark}
        """,
    )
    edges = _edges(g)
    assert ("ast_call:python:cli-py::cmd_benchmark", "ast_func:python:cli-py::cmd_benchmark", "calls") in edges
    assert any(dst == "ast_call:python:cli-py::cmd_benchmark" for _, dst, _ in edges), (
        "the file that names it must be recorded as a caller"
    )


def test_a_definition_name_is_not_a_reference(tmp_path):
    """Detects: a function credited with calling itself because its `def` line matches."""
    g = _graph(
        tmp_path,
        "m.py",
        """
        def lonely():
            return 1
        """,
    )
    edges = _edges(g)
    assert not any(src == "ast_call:python:m-py::lonely" for src, _, _ in edges), (
        "the definition name must not create a call node"
    )


def test_a_registration_decorator_makes_the_function_used(tmp_path):
    """Detects: `@mcp.tool()` registering a function by name, which no textual
    reference can see — investigator's `retrieval_coverage` read as dead this way."""
    g = _graph(
        tmp_path,
        "tools.py",
        """
        from pipeline._mcp_app import mcp


        @mcp.tool()
        def retrieval_coverage(settings=None):
            return "{}"
        """,
    )
    edges = _edges(g)
    assert ("ast_file:tools-py", "ast_func:python:tools-py::retrieval_coverage", "registers") in edges


def test_a_non_registration_decorator_does_not_register(tmp_path):
    """Detects: every decorator counting as registration, which would hide real dead code."""
    g = _graph(
        tmp_path,
        "m.py",
        """
        import functools


        @functools.cache
        def memoised():
            return 1
        """,
    )
    edges = _edges(g)
    assert not any(label == "registers" for _, _, label in edges)


def test_a_function_named_only_inside_a_string_is_registered(tmp_path):
    """Detects: dispatch by name — `{"kgraph_path": "_tool_path"}` then getattr —
    which kgraph's own MCP server does, leaving five handlers callerless."""
    g = _graph(
        tmp_path,
        "srv.py",
        """
        def _tool_path(params):
            return params


        HANDLERS = {"kgraph_path": "_tool_path"}
        """,
    )
    edges = _edges(g)
    assert ("ast_file:srv-py", "ast_func:python:srv-py::_tool_path", "registers") in edges


def test_a_docstring_mentioning_a_name_is_not_a_registration(tmp_path):
    """Detects: substring/whitespace matching that would mark code used because prose
    happened to mention it — the failure that produced three bad oracles."""
    g = _graph(
        tmp_path,
        "m.py",
        '''
        def helper():
            return 1


        def caller():
            """Calls _tool_path and helper in prose only."""
            return 0
        ''',
    )
    edges = _edges(g)
    assert not any(label == "registers" for _, _, label in edges)


def test_a_pydantic_validator_registers(tmp_path):
    """Detects: `@model_validator` invoked by pydantic, never by a call site."""
    g = _graph(
        tmp_path,
        "m.py",
        """
        from pydantic import model_validator


        class P:
            @model_validator(mode="after")
            def validate_invariants(self):
                return self
        """,
    )
    edges = _edges(g)
    assert ("ast_file:m-py", "ast_func:python:m-py::validate_invariants", "registers") in edges


def test_runtime_name_patterns_register_without_a_decorator(tmp_path):
    """Detects: `pytest_*` hooks and HTTP verb handlers, which pytest/http.server call
    by NAME with no decorator and no identifier anywhere."""
    g = _graph(
        tmp_path,
        "h.py",
        """
        def pytest_runtest_logreport(report):
            return None


        class H:
            def do_POST(self):
                return None
        """,
    )
    targets = {dst for _, dst, label in _edges(g) if label == "registers"}
    assert "ast_func:python:h-py::pytest_runtest_logreport" in targets
    assert "ast_func:python:h-py::do_POST" in targets


def test_same_name_functions_in_two_files_are_two_nodes_and_resolve_by_file(tmp_path):
    """Detects: `setup` in two suites merging into one node, so a call in one file
    credits the other — the name-only id that made "who calls this" file-blind."""
    (tmp_path / "a.py").write_text(
        "def setup():\n    return 1\n\ndef caller():\n    return setup()\n", encoding="utf-8"
    )
    (tmp_path / "b.py").write_text(
        "def setup():\n    return 2\n\ndef caller():\n    return setup()\n", encoding="utf-8"
    )
    g = extract_repo_graph(str(tmp_path))
    ids = {n["id"] for n in g["nodes"]}
    assert "ast_func:python:a-py::setup" in ids
    assert "ast_func:python:b-py::setup" in ids
    edges = _edges(g)
    assert ("ast_call:python:a-py::setup", "ast_func:python:a-py::setup", "calls") in edges
    assert ("ast_call:python:b-py::setup", "ast_func:python:b-py::setup", "calls") in edges
    assert ("ast_call:python:a-py::setup", "ast_func:python:b-py::setup", "calls") not in edges


def test_an_ambiguous_method_name_does_not_link_to_every_definition(tmp_path):
    """Detects: `obj.get()` crediting every module-level `get` — the false-used flood
    that made `get` a god node (degree 479 in the 2026-11-28 measurement)."""
    (tmp_path / "one.py").write_text("def get():\n    return 1\n", encoding="utf-8")
    (tmp_path / "two.py").write_text("def get():\n    return 2\n", encoding="utf-8")
    (tmp_path / "use.py").write_text("def f(obj):\n    return obj.get()\n", encoding="utf-8")
    edges = _edges(extract_repo_graph(str(tmp_path)))
    assert not any(
        src == "ast_call:python:use-py::get" and label == "calls" and dst.startswith("ast_func:")
        for src, dst, label in edges
    )


def test_a_unique_method_name_still_resolves(tmp_path):
    """Detects: refusing every method call, which reports `builder.has_edge(...)` as
    unused — a false-unused on the certified sample (measured 2026-11-28)."""
    (tmp_path / "models.py").write_text(
        "class Builder:\n    def has_edge(self):\n        return True\n", encoding="utf-8"
    )
    (tmp_path / "use.py").write_text("def f(builder):\n    return builder.has_edge()\n", encoding="utf-8")
    edges = _edges(extract_repo_graph(str(tmp_path)))
    assert (
        "ast_call:python:use-py::has_edge",
        "ast_func:python:models-py::has_edge",
        "calls",
    ) in edges


def test_a_shell_builtin_is_not_linked_to_another_files_override(tmp_path):
    """Detects: every `cd` in the repo crediting a custom `cd` in one script — the
    degree-303 god node measured 2026-11-28."""
    (tmp_path / "a.sh").write_text("#!/usr/bin/env bash\ncd() { :; }\n", encoding="utf-8")
    (tmp_path / "b.sh").write_text("#!/usr/bin/env bash\ncd /tmp\n", encoding="utf-8")
    edges = _edges(extract_repo_graph(str(tmp_path)))
    assert not any(
        src == "ast_call:bash:b-sh::cd" and dst == "ast_func:bash:a-sh::cd" and label == "calls"
        for src, dst, label in edges
    )


def test_a_protocol_override_registers_by_its_runtime_name(tmp_path):
    """Detects: a urllib override reported as an unwired function — `redirect_request`
    is called BY the stdlib and has no call site anywhere (the last isolated callable)."""
    (tmp_path / "h.py").write_text(
        "import urllib.request\n\n\nclass NoRedirect(urllib.request.HTTPRedirectHandler):\n"
        "    def redirect_request(self, req, fp, code, msg, headers, newurl):\n        return None\n",
        encoding="utf-8",
    )
    edges = _edges(extract_repo_graph(str(tmp_path)))
    assert ("ast_file:h-py", "ast_func:python:h-py::redirect_request", "registers") in edges


def test_an_ambiguous_method_resolves_when_every_candidate_is_in_one_module(tmp_path):
    """Detects: refusing `obj.render()` because one module defines `render` on two
    classes.  The receiver is an instance of one of THAT module's classes, so the
    module is the unit of evidence; a `get` defined in several FILES stays unresolved."""
    (tmp_path / "models.py").write_text(
        "class A:\n    def render(self):\n        return {}\n\n\nclass B:\n    def render(self):\n        return {}\n",
        encoding="utf-8",
    )
    (tmp_path / "use.py").write_text("def f(obj):\n    return obj.render()\n", encoding="utf-8")
    edges = _edges(extract_repo_graph(str(tmp_path)))
    targets = {dst for src, dst, label in edges if src == "ast_call:python:use-py::render" and label == "calls"}
    assert targets == {"ast_func:python:models-py::render"}


def test_an_annotated_receiver_resolves_to_its_classes_method(tmp_path):
    """Detects: `x: Foo; x.bar()` staying unresolved because `bar` is only a method."""
    (tmp_path / "foo.py").write_text("class Foo:\n    def bar(self):\n        return 1\n", encoding="utf-8")
    (tmp_path / "use.py").write_text("from foo import Foo\n\n\ndef f(x: Foo):\n    return x.bar()\n", encoding="utf-8")
    edges = _edges(extract_repo_graph(str(tmp_path)))
    assert (
        "ast_class:python:foo-py::Foo",
        "ast_func:python:foo-py::bar",
        "defines",
    ) in edges, "the class must own its method"
    assert (
        "ast_call:python:use-py::Foo.bar",
        "ast_func:python:foo-py::bar",
        "calls",
    ) in edges
    assert (
        "ast_func:python:use-py::f",
        "ast_func:python:foo-py::bar",
        "calls",
    ) in edges, "coverage follows the caller, not only the call node"


def test_a_constructor_binding_resolves_and_does_not_pick_another_files_to_dict(tmp_path):
    """Detects: `g = Graph(); g.to_dict()` crediting `salus_scheduler.to_dict`
    because the name is the same — the real unresolved row in this repo."""
    (tmp_path / "models.py").write_text("class Graph:\n    def to_dict(self):\n        return {}\n", encoding="utf-8")
    (tmp_path / "scheduler.py").write_text(
        "class Scheduler:\n    def to_dict(self):\n        return {}\n", encoding="utf-8"
    )
    (tmp_path / "use.py").write_text(
        "from models import Graph\n\n\ndef f():\n    g = Graph()\n    return g.to_dict()\n",
        encoding="utf-8",
    )
    edges = _edges(extract_repo_graph(str(tmp_path)))
    targets = {dst for src, dst, label in edges if src == "ast_call:python:use-py::Graph.to_dict" and label == "calls"}
    assert targets == {"ast_func:python:models-py::to_dict"}


def test_a_self_attribute_assignment_resolves_a_cross_file_type(tmp_path):
    """Detects: `self.h = Helper(); self.h.run()` unresolved — the attribute's type
    is only visible in another method."""
    (tmp_path / "helpers.py").write_text("class Helper:\n    def run(self):\n        return 1\n", encoding="utf-8")
    (tmp_path / "main.py").write_text(
        "from helpers import Helper\n\n\n"
        "class Main:\n"
        "    def __init__(self):\n"
        "        self.h = Helper()\n\n"
        "    def go(self):\n"
        "        return self.h.run()\n",
        encoding="utf-8",
    )
    edges = _edges(extract_repo_graph(str(tmp_path)))
    assert (
        "ast_call:python:main-py::Helper.run",
        "ast_func:python:helpers-py::run",
        "calls",
    ) in edges
    assert (
        "ast_func:python:main-py::go",
        "ast_func:python:helpers-py::run",
        "calls",
    ) in edges


def test_an_inherited_method_resolves_through_the_base_class(tmp_path):
    """Detects: `c.run()` on a subclass losing its caller because `run` is defined on
    the base — the `bound_sources` shape in scripts/kgraph/models.py."""
    (tmp_path / "shapes.py").write_text(
        "class Base:\n"
        "    def run(self):\n"
        "        return 1\n\n\n"
        "class Child(Base):\n"
        "    pass\n\n\n"
        "def f(c: Child):\n"
        "    return c.run()\n",
        encoding="utf-8",
    )
    edges = _edges(extract_repo_graph(str(tmp_path)))
    assert (
        "ast_class:python:shapes-py::Child",
        "ast_class:python:shapes-py::Base",
        "inherits",
    ) in edges
    assert (
        "ast_call:python:shapes-py::Child.run",
        "ast_func:python:shapes-py::run",
        "calls",
    ) in edges
