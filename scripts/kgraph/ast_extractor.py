"""AST-based code-to-concept extraction using tree-sitter.

Extracts function/class/variable definitions, call graphs, and
file-level dependencies from source files (Bash, Python).
No API calls — deterministic, language-specific parsing.

Produces a ``Graph`` model with typed nodes and labelled edges,
suitable for merging into the main kgraph via ``GraphBuilder``.
"""

from __future__ import annotations

import builtins
import logging
import os
import posixpath
import re
from pathlib import Path
from typing import Any

from .constants import (
    AST_EDGE_DOCUMENTS,
    AST_EDGE_INHERITS,
    AST_EDGE_REGISTERS,
    AST_EDGE_RUNS_SCRIPT,
    AST_NODE_DOCSTRING,
)
from .models import ConfidenceLevel, Graph, GraphBuilder, slugify, source_key

logger = logging.getLogger(__name__)

_AST_AVAILABLE = False
# Pre-declared so the optional tree-sitter import can fall back to None
# without sprinkling `type: ignore` on every use site.
Language: Any
Parser: Any
Query: Any
QueryCursor: Any
try:
    from tree_sitter import Language, Parser, Query, QueryCursor

    _AST_AVAILABLE = True
except ImportError:
    _AST_AVAILABLE = False

_LANGUAGES: dict[str, Any] = {}


def _load_grammars() -> dict:
    """Lazy-load tree-sitter language grammars."""
    global _LANGUAGES, _AST_AVAILABLE
    if _LANGUAGES or not _AST_AVAILABLE:
        return _LANGUAGES
    try:
        import tree_sitter_bash
        import tree_sitter_python

        _LANGUAGES["bash"] = Language(tree_sitter_bash.language())
        _LANGUAGES["python"] = Language(tree_sitter_python.language())
    except ImportError as exc:
        # A partial/absent grammar set disables AST extraction entirely; log it
        # so the graph silently losing all code nodes is visible.
        logger.warning("tree-sitter grammars unavailable (%s); AST extraction disabled", exc)
        _AST_AVAILABLE = False
    return _LANGUAGES


# ── helpers ─────────────────────────────────────────────────────────────


# Compiled queries, keyed by (language, pattern text).  Compiling a pattern into a state
# machine is the most expensive thing this module does: measured 2026-09-21, one
# compilation costs ~7ms and a single extraction performed 522 of them — 3.7s of a 4.9s
# run — because every consumer recompiled the same text, once per file.  `Language` is
# hashable, so the key is the object itself rather than id(), which would be unsound if a
# language were ever rebuilt.
_QUERY_CACHE: dict[tuple[Any, str], Any] = {}


def _compiled_query(lang: Any, query_text: str) -> Any:
    """`Query(lang, query_text)`, compiled once per (language, pattern)."""
    key = (lang, query_text)
    query = _QUERY_CACHE.get(key)
    if query is None:
        query = Query(lang, query_text)
        _QUERY_CACHE[key] = query
    return query


def _query_captures(lang: Any, query_text: str, root_node) -> list[tuple]:
    """Run a tree-sitter query and return (node, capture_name) tuples."""
    cursor = QueryCursor(_compiled_query(lang, query_text))
    results = []
    for _pattern_index, captures_dict in cursor.matches(root_node):
        for cap_name, nodes in captures_dict.items():
            for node in nodes:
                results.append((node, cap_name))
    return results


def _node_text(node, code: bytes) -> str:
    try:
        return code[node.start_byte : node.end_byte].decode("utf-8")
    except (UnicodeDecodeError, IndexError) as exc:
        logger.warning("Failed to decode node text from source bytes: %s", exc)
        return ""


# Characters that may appear in an id verbatim.  Anything else is escaped.
_SYMBOL_SAFE_RE = re.compile(r"^[A-Za-z0-9_.-]+$")
# A shebang naming one of these shells means the file is bash, whatever it is called.
_SHEBANG_RE = re.compile(r"#!.*\b(bash|zsh|sh)\b")


def _symbol_slug(name: str) -> str:
    """Id-safe, INJECTIVE encoding of a symbol name.

    ``slugify`` is lossy — it lowercases AND collapses runs of non-alphanumerics to a
    single ``-`` — so two different functions, ``__model_recommend`` and
    ``model-recommend``, both produced ``model-recommend``.  The second definition
    replaced the first in the graph and a call to either bound to the one surviving
    node; six slugs collided that way (11 definitions, 6 nodes), and the mis-binding
    was verified (a call to ``__model_recommend`` was recorded as calling
    ``model-recommend``).  A symbol id must round-trip its name, so a name that is
    already id-safe is kept verbatim and anything else is escaped character-wise.

    The escaped form is prefixed ``~`` (the safe form can never contain one) and
    escapes ``_`` as well as non-alphanumerics, so an escape can never be mistaken
    for a literal name.  File ids keep using ``slugify``: a repo path is unique and
    the slug is the readable, stable id for it.
    """
    if _SYMBOL_SAFE_RE.match(name):
        return name
    body = "".join(ch if (ch.isascii() and (ch.isalnum() or ch in "-.")) else f"_{ord(ch):x}" for ch in name)
    return f"~{body}"


def _symbol_id(kind: str, lang: str, name: str, scope: str = "") -> str:
    """``ast_<kind>:<language>[:<file-scope>]::<injective slug>`` — a symbol id.

    The language is part of the id because the graph is otherwise keyed by the bare
    name: `main` alone merged SIX definitions across bash and Python into one
    `ast_func:main` node carrying six `defines` edges (measured 2026-09-21), so a
    per-`main` verdict was confounded and five of the six definitions were invisible.
    With the language in the id, a call can only resolve to a definition in its own
    language, which is what "who calls this" has always meant here.

    A DEFINITION also carries its file.  Without it every `setup` in 121 BATS suites
    was ONE node: a call in any of them read as a call of all, so "who calls this" was
    file-blind and the god-node/community rankings inherited the merge (measured
    2026-11-28).  ``scope`` is the repo-relative path; it is slugified exactly as the
    file node's is, so `ast_func:python:<file-slug>::<name>` names one definition.
    Calls carry a scope too: a call site belongs to one file, and only a per-file call
    node can be resolved against that file's own definition.

    File ids keep `ast_file:<slug>`: a repo path is unique and the readable form is the
    useful one.
    """
    slug = _symbol_slug(name)
    if scope:
        return f"ast_{kind}:{lang}:{slugify(scope)}::{slug}"
    return f"ast_{kind}:{lang}:{slug}"


def _scope_of(builder: GraphBuilder, file_id: str) -> str:
    """The repo-relative path a file node stands for ("" when it is not a file node)."""
    node = builder.get_node(file_id)
    return node.rel_path if node is not None and node.rel_path else ""


def _definition_index(builder: GraphBuilder) -> dict[tuple[str, str, str], list[tuple[str, str]]]:
    """(type, language, label) → every (definition id, defining file) with that name."""
    index: dict[tuple[str, str, str], list[tuple[str, str]]] = {}
    for node in builder.nodes_list:
        if node.type not in ("function", "class") or not node.label:
            continue
        key = (node.type, node.language or "bash", node.label.strip())
        index.setdefault(key, []).append((node.id, node.file or ""))
    return index


def _resolve_definition(
    builder: GraphBuilder,
    index: dict[tuple[str, str, str], list[tuple[str, str]]],
    lang: str,
    name: str,
    scope: str,
    *,
    allow_cross_file: bool = True,
    allow_ambiguous: bool = True,
) -> list[str]:
    """The definition(s) a reference in ``scope`` resolves to, best-first.

    1. The file's own function, then its own class — the same rule the languages use.
    2. Otherwise a name defined in exactly ONE other file: the cross-file helper case
       (a BATS case calling into a sourced script), which is unambiguous.
    3. Otherwise EVERY function of that name.  Linking all of them keeps the old,
       tolerated error direction: an extra caller makes dead code look alive, while
       dropping the edge would report live code as dead.

    ``allow_cross_file=False`` stops after step 1.  That is right for a shell BUILTIN
    (`cd` outside the file that overrides it is the builtin).  ``allow_ambiguous=False``
    keeps the unique-name fallback but refuses to link one name to SEVERAL definitions:
    that is right for a METHOD call (`.get(...)` on an unknown receiver is not every
    module-level `get`), while a unique `builder.has_edge(...)` still resolves.  An
    ambiguous METHOD name is still linked when every candidate lives in ONE file: the
    receiver is then an instance of one of that module's classes, which is how
    `obj.to_dict()` reaches `models.py` without guessing at another module's `get`.
    """
    for kind in ("function", "class"):
        own = _symbol_id("func" if kind == "function" else "class", lang, name, scope)
        if builder.has_node(own):
            return [own]
    if not allow_cross_file:
        return []
    for kind in ("function", "class"):
        candidates = [(cid, owner) for cid, owner in index.get((kind, lang, name), []) if builder.has_node(cid)]
        if not candidates:
            continue
        ids = [cid for cid, _owner in candidates]
        owners = {owner for _cid, owner in candidates}
        if len(ids) == 1 or len(owners) == 1 or allow_ambiguous:
            return ids
        return []
    return []


def _shebang_lang(path: Path) -> str | None:
    """The language a script's shebang implies, or None.

    Source files were discovered by EXTENSION alone, so this repo's nine
    extensionless ``bin/*`` scripts were never parsed — including ``bin/tac-exec``,
    the dispatcher every wrapper routes through.  Functions invoked only from those
    files therefore read as call-orphans, which is a coverage gap in the graph
    rather than dead code.
    """
    try:
        with path.open("rb") as fh:
            first = fh.readline(256)
    except OSError as exc:
        logger.debug("skipping unreadable script %s: %s", path, exc, exc_info=True)
        return None
    if not first.startswith(b"#!"):
        return None
    return "bash" if _SHEBANG_RE.match(first.decode("utf-8", "replace").lower()) else None


# ── file extension → language lookup ──────────────────────────────────

# Directories never walked: vendored deps, build output, caches, VCS metadata.
_SKIP_DIRS = ("venv", "node_modules", "__pycache__", "dist", "build", ".git")

EXT_LANG = {
    ".sh": "bash",
    # Bats files ARE bash: 119 suites of 2.0M here, and they are the only place the
    # shell functions under test are called. Leaving them out made every shell
    # function look test-uncovered and made `tests/*.bats` invisible as test code
    # (measured 2026-11-26: production coverage read 39.3% with them missing).
    ".bats": "bash",
    ".bash": "bash",
    ".zsh": "bash",
    ".py": "python",
    ".pyw": "python",
}

# ── Bash query patterns ───────────────────────────────────────────────

BASH_QUERIES = {
    "function_def": """
      (function_definition
        name: (word) @name
      ) @func
    """,
    "function_call": """
      (command_name
        (word) @call
      )
    """,
    "variable_def": """
      (variable_assignment
        name: (variable_name) @name
      ) @assign
    """,
}

# ── Python query patterns ────────────────────────────────────────────

PYTHON_QUERIES = {
    "function_def": """
      (function_definition
        name: (identifier) @name
      ) @func
    """,
    "class_def": """
      (class_definition
        name: (identifier) @name
      ) @class
    """,
    "import": """
      (import_statement
        name: (dotted_name) @module
      )
    """,
    "import_from": """
      (import_from_statement
        module_name: (dotted_name) @module
        name: (dotted_name) @name
      )
    """,
    "function_call": """
      (call
        function: (identifier) @call
      )
    """,
    "method_call": """
      (call
        function: (attribute
          attribute: (identifier) @call
        )
      )
    """,
    # A function named as a VALUE, not called: `"benchmark": cmd_benchmark,`.
    # The CLI dispatch tables in this repo are built exactly that way, so a command
    # handler had no caller at all (measured 2026-11-26: cmd_benchmark, cmd_audit,
    # cmd_serve and 9 ratchet counters were all reported unused).
    "reference": """
      (identifier) @ref
    """,
}


# ── public API ────────────────────────────────────────────────────────


def ast_available() -> bool:
    """Return True when tree-sitter and grammars are installed."""
    _load_grammars()
    return _AST_AVAILABLE and bool(_LANGUAGES)


def extract_repo_graph(repo_root: str, **kwargs) -> dict:
    """Walk a repo directory and extract nodes/edges via AST.

    Returns a plain dict (``{'nodes': [...], 'edges': [...]}``) for
    backward compatibility with callers that merge via ``GraphBuilder``.
    """
    _load_grammars()
    if not _AST_AVAILABLE:
        return {"nodes": [], "edges": [], "_meta": {"error": "tree-sitter not available"}}

    include_variables = kwargs.get("include_variables", False)
    max_files = kwargs.get("max_files", 0)
    scan_subdirs = kwargs.get("subdirs")

    root = Path(repo_root).resolve()
    if scan_subdirs:
        selected: list[str] = []
        for raw_subdir in scan_subdirs:
            norm = posixpath.normpath(raw_subdir.strip())
            if posixpath.isabs(norm) or norm == ".." or norm.startswith("../"):
                raise ValueError(f"subdirs are relative to {root}: {raw_subdir!r}")
            if norm == ".":
                raise ValueError("subdir '.' selects the whole repo; omit the subdir filter instead")
            selected.append(norm)
        scan_subdirs = selected
        missing = [s for s in selected if not (root / s).exists()]
        if missing:
            # A filter naming a directory that does not exist selects nothing, and a
            # run reporting 0 nodes at exit 0 is indistinguishable from a repo with no
            # code.  Measured 2026-11-29 in investigator: `--ast-subdirs
            # pipeline,scripts` reached here as the single literal "pipeline,scripts".
            raise ValueError(f"subdir(s) not found under {root}: {', '.join(sorted(missing))}")

    builder = GraphBuilder()

    # ── file discovery: ONE pruned walk ──
    # Extension first (EXT_LANG), shebang second.  This used to be one
    # `root.glob("**/*<ext>")` per extension plus a separate shebang pass: six
    # unprunable walks of the whole tree, ~82k entries on this repo and almost all of
    # them under .venv, which cost seconds per extraction even when nothing changed.
    # os.walk prunes the skipped directories so they are never entered at all, and the
    # sorted names make the discovered order deterministic (glob order is
    # filesystem-defined, so two checkouts could differ).
    source_files: list[tuple[Path, str]] = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = sorted(d for d in dirnames if not d.startswith(".") and d not in _SKIP_DIRS)
        for name in sorted(filenames):
            if name.startswith("."):
                continue
            fpath = Path(dirpath) / name
            lang = EXT_LANG.get(fpath.suffix)
            if lang is None:
                # Extensionless scripts carry a shebang as their only signal
                # (bin/tac-exec, bin/oc-*, ...); they were invisible before this pass.
                lang = _shebang_lang(fpath)
                if lang is None:
                    continue
            rel = fpath.relative_to(root).as_posix()
            # `rel == subdir or rel.startswith(subdir + "/")`, not a bare
            # startswith: that let `scripts-old/x.py` in for `scripts`.
            if scan_subdirs and not any(rel == s or rel.startswith(s + "/") for s in scan_subdirs):
                continue
            source_files.append((fpath, lang))

    if scan_subdirs and not source_files:
        raise ValueError(
            f"no parseable source files under {', '.join(scan_subdirs)} in {root} "
            f"(grammars: {', '.join(sorted(set(EXT_LANG.values())))})"
        )

    if max_files and len(source_files) > max_files:
        source_files = source_files[:max_files]

    # ── defined-name pre-scan ──
    # A reference pass must know whether a name is a function ANYWHERE in the repo, not
    # only in the files already processed.  Without this, a reference from
    # `tests/e2e/...` to a function defined in `tools/...` was dropped because `tools/`
    # sorts later (measured 2026-11-26: `default_ctx_size` read unused while a test
    # reads it as an attribute).  Linking still happens in `_link_call_defs`, so this
    # set only decides whether a reference is worth recording.
    known_funcs: dict[str, set[str]] = {"python": set(), "bash": set()}
    known_classes: set[str] = set()
    # (file_id, lang, name, file_source) collected while parsing and resolved AFTER
    # every file is read: a string-dispatched target may be defined in a file that has
    # not been reached yet.
    pending_registers: list[tuple[str, str, str, str]] = []
    # (call_node_id, receiver type, method, caller id, file scope, source) for a
    # method/attribute whose receiver type was inferred; resolved after every class
    # and its members exist.
    pending_typed: list[tuple[str, str, str, str, str, str]] = []
    typed_call_ids: set[str] = set()
    for fpath, lang in source_files:
        try:
            text = fpath.read_text(encoding="utf-8", errors="replace")
        except OSError as exc:
            logger.debug("pre-scan skipped %s: %s", fpath, exc, exc_info=True)
            continue
        if lang == "python":
            known_funcs["python"].update(
                re.findall(r"^[ \t]*(?:async[ \t]+)?def[ \t]+([A-Za-z_]\w*)", text, re.MULTILINE)
            )
            # CLASSES too.  A class used as a VALUE (`return _ConfiguredHandler`) or
            # only in an annotation (a TypedDict field) has no call syntax, so the
            # reference pass must know the name to record the use — otherwise an
            # instantiated-and-returned handler reads as isolated (measured
            # 2026-11-28: 21 such classes).
            known_funcs["python"].update(re.findall(r"^[ \t]*class[ \t]+([A-Za-z_]\w*)", text, re.MULTILINE))
            known_classes.update(re.findall(r"^[ \t]*class[ \t]+([A-Za-z_]\w*)", text, re.MULTILINE))
        elif lang == "bash":
            known_funcs["bash"].update(
                re.findall(r"^[ \t]*(?:function[ \t]+)?([A-Za-z_][\w-]*)[ \t]*\(\)", text, re.MULTILINE)
            )

    # ── per-file extraction ──
    parsers: dict[str, Any] = {}
    file_node_ids: dict[str, str] = {}
    # Every shell script's rel path -> file node id, for the `runs_script` edge.  A
    # test that runs `bash tools/x.sh` executes that script's own top level; the call
    # graph sees only `bash` unless the edge is recorded.
    shell_files = {
        p.relative_to(root).as_posix(): f"ast_file:{slugify(p.relative_to(root).as_posix())}"
        for p, lang in source_files
        if lang == "bash"
    }
    basename_counts: dict[str, int] = {}
    for rel in shell_files:
        base = posixpath.basename(rel)
        basename_counts[base] = basename_counts.get(base, 0) + 1
    shell_by_basename = {
        posixpath.basename(rel): rel for rel in shell_files if basename_counts[posixpath.basename(rel)] == 1
    }

    for fpath, lang in source_files:
        grammar_lang = _LANGUAGES.get(lang)
        if not grammar_lang:
            continue
        if lang not in parsers:
            parsers[lang] = Parser(grammar_lang)
        parser = parsers[lang]

        try:
            code = fpath.read_bytes()
        except OSError as exc:
            logger.debug("skipping unreadable source file %s: %s", fpath, exc, exc_info=True)
            continue

        rel_path = fpath.relative_to(root).as_posix()
        file_id = f"ast_file:{slugify(rel_path)}"
        file_node_ids[rel_path] = file_id
        # The source key for this file: repo-RELATIVE, so the same document gets
        # the same key on every machine (an absolute path would differ per
        # checkout) and so a merge with a memory-DB import of the same document
        # unions instead of duplicating.  Same shape as the files/chunks branch's
        # ``file:<path>`` key in memory_import.py.
        file_source = source_key("file", rel_path)

        builder.add_node(
            {
                "id": file_id,
                "label": fpath.name,
                "type": "file",
                "path": str(fpath),
                "rel_path": rel_path,
                "language": lang,
                "source": "ast",
                "sources": [file_source],
            }
        )

        tree = parser.parse(code)
        root_node = tree.root_node

        if lang == "python":
            _extract_python_defs(root_node, code, rel_path, file_id, builder, include_variables, file_source)
        elif lang == "bash":
            _extract_bash_defs(root_node, code, rel_path, file_id, builder, include_variables, file_source)

        _extract_calls(
            root_node,
            code,
            lang,
            rel_path,
            file_id,
            builder,
            file_source,
            known_funcs[lang],
            known_classes if lang == "python" else set(),
            pending_typed,
            typed_call_ids,
        )
        if lang == "bash":
            _extract_script_runs(
                root_node, code, rel_path, file_id, builder, file_source, shell_files, shell_by_basename
            )
        elif lang == "python":
            _collect_string_registrations(
                root_node, code, file_id, file_source, known_funcs["python"], pending_registers
            )

    # ── inter-file refs from imports ──
    graph = builder.build()
    _resolve_import_edges(file_node_ids, graph, builder)
    _link_call_defs(builder, typed_call_ids)
    _link_typed_methods(builder, pending_typed)
    _link_string_registrations(builder, pending_registers)
    graph = builder.build()

    result = graph.to_dict()
    result["_meta"] = {
        "source": "ast",
        "files_parsed": len(source_files),
        "languages": list({lang for _, lang in source_files}),
    }
    return result


# ── language-specific extraction helpers ──────────────────────────────


def _extract_bash_defs(
    root_node,
    code: bytes,
    rel_path: str,
    file_id: str,
    builder: GraphBuilder,
    include_variables: bool,
    file_source: str,
) -> None:
    """Extract bash function definitions and variable assignments."""
    lang = _LANGUAGES.get("bash")
    if not lang:
        return

    for node, tag in _query_captures(lang, BASH_QUERIES["function_def"], root_node):
        if tag == "name":
            name = _node_text(node, code)
            if not name or not name.strip():
                continue
            nid = _symbol_id("func", "bash", name, rel_path)
            builder.add_node(
                {
                    "id": nid,
                    "label": name.strip(),
                    "type": "function",
                    "language": "bash",
                    "source": "ast",
                    "file": rel_path,
                    "confidence": ConfidenceLevel.EXTRACTED,
                    # The file that defines it is the document asserting the node.
                    "sources": [file_source],
                }
            )
            builder.add_edge(
                {
                    "source": file_id,
                    "target": nid,
                    "label": "defines",
                    "confidence": ConfidenceLevel.EXTRACTED,
                    "sources": [file_source],
                }
            )

    if include_variables:
        for node, tag in _query_captures(lang, BASH_QUERIES["variable_def"], root_node):
            if tag == "name":
                name = _node_text(node, code)
                if not name or not name.strip():
                    continue
                nid = _symbol_id("var", "bash", name)
                builder.add_node(
                    {
                        "id": nid,
                        "label": name.strip(),
                        "type": "variable",
                        "language": "bash",
                        "source": "ast",
                        "confidence": ConfidenceLevel.EXTRACTED,
                        "sources": [file_source],
                    }
                )
                builder.add_edge(
                    {
                        "source": file_id,
                        "target": nid,
                        "label": "defines",
                        "confidence": ConfidenceLevel.EXTRACTED,
                        "sources": [file_source],
                    }
                )


# Decorator names that REGISTER the decorated callable into a runtime table.  The last
# dotted segment is matched, so `mcp.tool()`, `app.route(...)`, `celery.task` and
# `pytest.fixture` all count, while a decorator like `functools.cache` (which returns a
# wrapper the source calls directly) does not.
_REGISTRATION_DECORATORS = frozenset(
    {
        "tool",
        "register",
        "command",
        "route",
        "task",
        "resource",
        "handler",
        "on_event",
        "callback",
        "job",
        "endpoint",
        "subscribe",
        "receiver",
        "fixture",
        "middleware",
        "exception_handler",
        # pydantic: a validator is invoked by the model, never by a call site.
        "model_validator",
        "field_validator",
        "root_validator",
        "validator",
        # a property is read as an attribute; so are its setter and deleter.
        "property",
        "cached_property",
        "setter",
        "deleter",
    }
)

# Names a RUNTIME invokes with neither a decorator nor a call site.  Measured
# 2026-11-26: three `pytest_*` hooks in tools/vscode-pytest-log and the HTTP verb
# handlers in scripts/kgraph/mcp_server were callerless for this reason alone.
_RUNTIME_NAME_PATTERNS = (
    re.compile(r"^pytest_[a-z_]+$"),
    re.compile(r"^do_(GET|POST|PUT|DELETE|OPTIONS|HEAD|PATCH)$"),
    # A dunder is invoked by the interpreter — `len(x)` calls `__len__`, `x.attr`
    # falls back to `__getattr__`.
    re.compile(r"^__[a-z][a-z0-9_]*__$"),
    # ast.NodeVisitor dispatches on the node class name: `visit_Call`.
    re.compile(r"^visit_[A-Z]\w*$"),
    # urllib calls a handler's overrides BY PROTOCOL, never from source: a redirect
    # handler's `redirect_request` and an error processor's `http_error_*` have no
    # call site anywhere (measured 2026-11-28: the one isolated callable left).
    re.compile(r"^redirect_request$"),
    re.compile(r"^http_error_[0-9a-z_]+$"),
)


_DOCSTRING_CAP = 120


def _first_sentence(text: str, cap: int = _DOCSTRING_CAP) -> str:
    """The first sentence of a docstring, capped.

    Wayne's rule (2026-11-27): "docstrings only, first sentence, cap 120".  A whole
    docstring becomes an unreadable node label -- this repo's run to hundreds of words --
    and the first sentence is what says what the symbol is FOR.

    Sentence ends at the first `.`, `!` or `?` followed by whitespace or end of text, so
    `scripts/kgraph/html.py` (a period inside a token) does not end a sentence early.
    An over-cap sentence is truncated with an ellipsis rather than dropped.
    """
    collapsed = " ".join(text.split())
    if not collapsed:
        return ""
    match = re.search(r"(?<=[.!?])(?:\s|$)", collapsed)
    sentence = collapsed[: match.end()].strip() if match else collapsed
    if len(sentence) > cap:
        sentence = sentence[: cap - 1].rstrip() + "…"
    return sentence


def _docstring_of(func_node, code: bytes) -> tuple[str, int] | None:
    """(first sentence, line) of a function/class docstring, or None.

    A docstring is the first STATEMENT of the body: tree-sitter parses leading comments
    (shebangs, license headers) as siblings, and Python's docstring rule skips past
    them, so `comment` children are skipped rather than terminating the search.
    """
    body = func_node.child_by_field_name("body")
    if body is None:
        return None
    for child in body.children:
        if child.type == "comment":
            continue
        if child.type != "expression_statement":
            return None
        for sub in child.children:
            if sub.type in ("string", "concatenated_string"):
                raw = _node_text(sub, code)
                text = _strip_quotes(raw)
                # No minimum length: the earlier extractor skipped docstrings <=20
                # chars, and copying that dropped "Do it." and "A thing." entirely
                # (measured 2026-11-27, two tests red).  The first-sentence rule and
                # the cap are the noise control; length is not a reason to lose the
                # only description a symbol has.
                if not text.strip():
                    return None
                return _first_sentence(text), sub.start_point[0] + 1
        return None
    return None


def _add_docstring_edge(
    builder: GraphBuilder, node, code: bytes, rel_path: str, owner_nid: str, file_source: str
) -> None:
    """A `documents` edge from a docstring node to the function/class it describes.

    DELIBERATELY NOT called `rationale_for`, and deliberately NOT a USE edge.  The
    earlier tool names this relation `rationale_for`, which oversells a one-line
    docstring, and a name promising "why" invites exactly the misreading made on
    2026-11-27.  It must never count toward caller coverage: documenting an uncalled
    function does not make it called, and counting it would let documentation mask
    the dead code the whole certification bar exists to find.
    """
    # The query captures the NAME identifier, not the definition: resolving the
    # definition here is what makes the body reachable (measured 2026-11-27 — the
    # probe passed `node.parent` and worked, the extractor passed `node` and emitted
    # nothing at all, silently).
    definition = node.parent if node.type in ("identifier", "word") else node
    if definition is None:
        return
    found = _docstring_of(definition, code)
    if not found:
        return
    sentence, line = found
    if not sentence:
        return
    doc_id = _symbol_id(AST_NODE_DOCSTRING, "python", f"{rel_path}:{line}:{sentence[:40]}")
    builder.add_node(
        {
            "id": doc_id,
            "label": sentence,
            "type": AST_NODE_DOCSTRING,
            "language": "python",
            "source": "ast",
            "file": rel_path,
            "confidence": ConfidenceLevel.EXTRACTED,
            "sources": [file_source],
        }
    )
    builder.add_edge(
        {
            "source": doc_id,
            "target": owner_nid,
            "label": AST_EDGE_DOCUMENTS,
            "confidence": ConfidenceLevel.EXTRACTED,
            "sources": [file_source],
        }
    )


def _registration_decorator(node, code: bytes) -> str:
    """The decorator that registers this function, or "" when none does.

    WHY (2026-11-26, Wayne: "find where retrieval_coverage is registered"): it is
    reached through `@mcp.tool()`, which registers the function by `__name__` into
    FastMCP's table.  Nothing in the source names it, so a name-based reference pass
    cannot see it and a dead-code verdict called it unused.
    """
    parent = node.parent
    if parent is None or parent.type != "function_definition":
        return ""
    holder = parent.parent
    if holder is None or holder.type != "decorated_definition":
        return ""
    for child in holder.children:
        if child.type not in ("decorator", "decorated_definition"):
            continue
        text = _node_text(child, code).strip().lstrip("@").strip()
        head = text.split("(", 1)[0]
        last = head.rsplit(".", 1)[-1].strip()
        if last in _REGISTRATION_DECORATORS:
            return head
    return ""


def _extract_python_defs(
    root_node,
    code: bytes,
    rel_path: str,
    file_id: str,
    builder: GraphBuilder,
    include_variables: bool,
    file_source: str,
) -> None:
    """Extract Python function and class definitions."""
    lang = _LANGUAGES.get("python")
    if not lang:
        return

    pending_members: list[tuple[str, str]] = []
    pending_bases: list[tuple[str, str]] = []
    for node, tag in _query_captures(lang, PYTHON_QUERIES["function_def"], root_node):
        if tag == "name":
            name = _node_text(node, code)
            if not name or not name.strip():
                continue
            nid = _symbol_id("func", "python", name, rel_path)
            parent = node.parent
            is_async = (
                parent and parent.type == "function_definition" and any(c.type == "async" for c in parent.children)
            )
            builder.add_node(
                {
                    "id": nid,
                    "label": name.strip(),
                    "type": "function",
                    "language": "python",
                    "source": "ast",
                    "file": rel_path,
                    "confidence": ConfidenceLevel.EXTRACTED,
                    "is_async": is_async,
                    "sources": [file_source],
                }
            )
            builder.add_edge(
                {
                    "source": file_id,
                    "target": nid,
                    "label": "defines",
                    "confidence": ConfidenceLevel.EXTRACTED,
                    "sources": [file_source],
                }
            )
            _add_docstring_edge(builder, node, code, rel_path, nid, file_source)
            enclosing_class = _enclosing_class_name(node, code)
            if enclosing_class:
                pending_members.append((enclosing_class, nid))
            # DECORATOR REGISTRATION. `@mcp.tool()` (and `@app.route`, `@celery.task`,
            # `@pytest.fixture`, …) registers the function BY NAME into a runtime table,
            # so nothing in the source ever names it.  Measured 2026-11-26: investigator's
            # `retrieval_coverage` is invoked through `@mcp.tool()` and read as unused —
            # the only false-unused on a 132-row sample.
            registered_as = _registration_decorator(node, code)
            if not registered_as and any(pat.match(name.strip()) for pat in _RUNTIME_NAME_PATTERNS):
                registered_as = "runtime-name:" + name.strip()
            if registered_as:
                builder.add_edge(
                    {
                        "source": file_id,
                        "target": nid,
                        "label": AST_EDGE_REGISTERS,
                        "confidence": ConfidenceLevel.EXTRACTED,
                        # The decorator's name is deliberately NOT in metadata: that
                        # model is extra="forbid" and rejected it.  The edge itself is
                        # the fact; which decorator it was is recoverable from source.
                        "sources": [file_source],
                    }
                )

    for node, tag in _query_captures(lang, PYTHON_QUERIES["class_def"], root_node):
        if tag == "name":
            name = _node_text(node, code)
            if not name or not name.strip():
                continue
            nid = _symbol_id("class", "python", name, rel_path)
            builder.add_node(
                {
                    "id": nid,
                    "label": name.strip(),
                    "type": "class",
                    "language": "python",
                    "source": "ast",
                    "file": rel_path,
                    "confidence": ConfidenceLevel.EXTRACTED,
                    "sources": [file_source],
                }
            )
            builder.add_edge(
                {
                    "source": file_id,
                    "target": nid,
                    "label": "defines",
                    "confidence": ConfidenceLevel.EXTRACTED,
                    "sources": [file_source],
                }
            )
            _add_docstring_edge(builder, node, code, rel_path, nid, file_source)
            class_ast = node.parent
            superclasses = (
                class_ast.child_by_field_name("superclasses")
                if class_ast is not None and class_ast.type == "class_definition"
                else None
            )
            if superclasses is not None:
                for child in superclasses.children:
                    if child.type == "identifier":
                        pending_bases.append((name.strip(), _node_text(child, code).strip()))
                    elif child.type == "attribute":
                        last = child.child_by_field_name("attribute")
                        if last is not None:
                            pending_bases.append((name.strip(), _node_text(last, code).strip()))

    for class_name, base_name in pending_bases:
        class_id = _symbol_id("class", "python", class_name, rel_path)
        base_id = _symbol_id("class", "python", base_name, rel_path)
        if builder.has_node(class_id) and builder.has_node(base_id):
            builder.add_edge(
                {
                    "source": class_id,
                    "target": base_id,
                    "label": AST_EDGE_INHERITS,
                    "confidence": ConfidenceLevel.EXTRACTED,
                    "sources": [file_source],
                }
            )

    for enclosing_class, function_id in pending_members:
        class_id = _symbol_id("class", "python", enclosing_class, rel_path)
        if builder.has_node(class_id) and builder.has_node(function_id):
            builder.add_edge(
                {
                    "source": class_id,
                    "target": function_id,
                    "label": "defines",
                    "confidence": ConfidenceLevel.EXTRACTED,
                    "sources": [file_source],
                }
            )

    for query_key in ("import", "import_from"):
        for node, tag in _query_captures(lang, PYTHON_QUERIES[query_key], root_node):
            if tag == "module":
                module = _node_text(node, code)
                if module:
                    nid = _symbol_id("module", "python", module)
                    builder.add_node(
                        {
                            "id": nid,
                            "label": module.strip(),
                            "type": "module",
                            "language": "python",
                            "source": "ast",
                            "confidence": ConfidenceLevel.EXTRACTED,
                            "sources": [file_source],
                        }
                    )
                    builder.add_edge(
                        {
                            "source": file_id,
                            "target": nid,
                            "label": "imports",
                            "confidence": ConfidenceLevel.EXTRACTED,
                            "sources": [file_source],
                        }
                    )


# Bash functions that invoke a function NAME handed to them as an argument.  Such a
# call sits in argument position, so the `command_name` query never sees it and the
# dispatched function reads as uncalled — that shape accounted for most of this
# repo's call-orphans.  Only names listed here are treated this way: inferring "this
# function runs its argument" in general would over-connect, because plenty of
# functions take a name they never invoke.  Each entry is verified by reading it:
#   scripts/07-telemetry.sh  _telemetry              — runs "$@"
#   scripts/11e-llm-model.sh __bench_run_with_timeout — declares and runs "$1"
_BASH_DISPATCHERS = {
    "_telemetry",
    "__bench_run_with_timeout",
}


def _extract_dispatched_calls(
    command_nodes: list, code: bytes, file_id: str, builder: GraphBuilder, seen_calls: set[str], file_source: str
) -> None:
    """Record function names passed to a known dispatcher as call references.

    The edge is deliberately the ordinary call shape — file -> ast_call -> ast_func —
    so `_link_call_defs` resolves it against the whole corpus by name and no new
    resolution machinery is needed.  `command_nodes` is the file's `command_name` words,
    captured once by `_extract_calls`: each consumer used to re-run this same query, which
    recompiled it as well.
    """
    scope = _scope_of(builder, file_id)
    for node in command_nodes:
        dispatcher = _node_text(node, code).strip()
        if dispatcher not in _BASH_DISPATCHERS or node.parent is None:
            continue
        command = node.parent.parent
        if command is None:
            continue
        for child in command.children:
            if child.type != "word":
                continue
            name = _node_text(child, code).strip()
            # Bare words only: a quoted/variable/substituted argument is not a
            # function name we can resolve statically.
            if not name or name == dispatcher or name in seen_calls:
                continue
            if any(ch in name for ch in "$`|;&<>()'\" "):
                continue
            seen_calls.add(name)
            nid = _symbol_id("call", "bash", name, scope)
            builder.add_node(
                {
                    "id": nid,
                    "label": name,
                    "type": "call",
                    "language": "bash",
                    "file": scope,
                    "source": "ast",
                    "confidence": ConfidenceLevel.EXTRACTED,
                }
            )
            builder.add_edge(
                {
                    "source": file_id,
                    "target": nid,
                    "label": "calls",
                    "confidence": ConfidenceLevel.EXTRACTED,
                    "sources": [file_source],
                }
            )


# A trap handler is shell code held in a STRING, so the `command_name` capture never so the `command_name` capture never
# saw the commands inside it.  scripts/11e-llm-model.sh's __bench_cleanup is the case
# that surfaced: it is defined inside another function and invoked ONLY from
# `trap '...; __bench_cleanup; ...' INT|TERM`, so it read as a call-orphan with no
# caller anywhere.  Handler text is re-parsed with the bash grammar and its command
# names recorded as ordinary calls, so the existing whole-corpus name resolution
# binds them with no extra machinery.
_TRAP_STRING_NODES = {"raw_string", "string"}
_BASH_NAME_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_-]*$")
# A Python name that is a BUILTIN (`open`, `len`, `str`) called in another module is
# the builtin, not a same-named helper in some test file.  Same-file calls still
# resolve, so a module's own override is not lost.
_PYTHON_BUILTINS = frozenset(dir(builtins))
# Names that are shell BUILTINS (or close enough): a call outside the file that
# overrides one is the builtin, not that file's function.  Without this, a custom
# `cd` in scripts/06-hooks.sh collected every `cd` in the repo and ranked as a god
# node (measured 2026-11-28: degree 303).
_BASH_BUILTINS = frozenset(
    {
        "alias",
        "break",
        "builtin",
        "cd",
        "command",
        "continue",
        "declare",
        "dirs",
        "echo",
        "eval",
        "exec",
        "exit",
        "export",
        "false",
        "getopts",
        "hash",
        "jobs",
        "kill",
        "let",
        "local",
        "popd",
        "printf",
        "pushd",
        "pwd",
        "read",
        "return",
        "set",
        "shift",
        "source",
        "test",
        "trap",
        "true",
        "type",
        "typeset",
        "ulimit",
        "umask",
        "unalias",
        "unset",
        "wait",
    }
)


def _trap_handler_node(command):
    """The handler argument of a `trap` command: its first child after the name."""
    seen_name = False
    for child in command.children:
        if not seen_name:
            seen_name = child.type == "command_name"
            continue
        if child.type in (";", "comment"):
            continue
        return child
    return None


def _shell_command_names(grammar_lang: Any, source: str) -> list[str]:
    """The command-position words in a snippet of shell source (a trap handler)."""
    if not source.strip():
        return []
    snippet = source.encode("utf-8")
    parser = Parser(grammar_lang)
    names = []
    for node, tag in _query_captures(grammar_lang, BASH_QUERIES["function_call"], parser.parse(snippet).root_node):
        if tag != "call":
            continue
        name = _node_text(node, snippet).strip()
        if name:
            names.append(name)
    return names


def _extract_trap_handlers(
    grammar_lang: Any,
    command_nodes: list,
    code: bytes,
    file_id: str,
    builder: GraphBuilder,
    seen_calls: set[str],
    file_source: str,
) -> None:
    """Record the calls made from `trap '<handler>' SIGNAL` handler strings.

    `command_nodes` is the file's `command_name` words, captured once by `_extract_calls`.
    """
    scope = _scope_of(builder, file_id)
    for node in command_nodes:
        if _node_text(node, code).strip() != "trap" or node.parent is None:
            continue
        command = node.parent.parent
        if command is None:
            continue
        handler = _trap_handler_node(command)
        if handler is None:
            continue
        if handler.type in _TRAP_STRING_NODES:
            # An expansion inside the quotes is a name that cannot be resolved
            # statically — same rule as a quoted dispatcher argument.
            if any("expansion" in child.type for child in handler.children):
                continue
            raw = _node_text(handler, code)
            inner = raw[1:-1] if len(raw) >= 2 else ""
        elif handler.type == "word":
            inner = _node_text(handler, code).strip()
        else:
            continue
        for name in _shell_command_names(grammar_lang, inner):
            if name in seen_calls or not _BASH_NAME_RE.match(name):
                continue
            seen_calls.add(name)
            nid = _symbol_id("call", "bash", name, scope)
            builder.add_node(
                {
                    "id": nid,
                    "label": name,
                    "type": "call",
                    "language": "bash",
                    "file": scope,
                    "source": "ast",
                    "confidence": ConfidenceLevel.EXTRACTED,
                }
            )
            builder.add_edge(
                {
                    "source": file_id,
                    "target": nid,
                    "label": "calls",
                    "confidence": ConfidenceLevel.EXTRACTED,
                    "sources": [file_source],
                }
            )


def _resolve_repo_script(
    raw: str,
    rel_path: str,
    scripts: dict[str, str],
    by_basename: dict[str, str],
    variables: dict[str, str] | None = None,
) -> str:
    """The repo-relative path a shell word names, or "" when it is not one.

    Handles the five shapes this repo uses: a repo-relative path
    (`tools/x.sh`), a `$REPO_ROOT/...` expansion, a path relative to the
    invoking file (`./x.sh`), a bare basename unique in the tree, and a
    variable this file assigned to one of those (`HOOK="$REPO_ROOT/..."; "$HOOK"`).
    Anything still carrying a different expansion is resolved only by its
    longest known suffix, so `"$(dirname "$0")/lib.sh"` reaches `lib.sh`.
    """
    text = raw.strip().strip("'\"")
    if variables:
        variable = re.fullmatch(r"\$\{?([A-Za-z_]\w*)\}?", text)
        if variable:
            return variables.get(variable.group(1), "")
    for prefix in ("${REPO_ROOT}/", "$REPO_ROOT/", "${PWD}/", "$PWD/"):
        if text.startswith(prefix):
            text = text[len(prefix) :]
            break
    if "$" in text or "`" in text:
        for known in sorted(scripts, key=len, reverse=True):
            if text.endswith(known):
                return known
        return by_basename.get(posixpath.basename(text.rstrip("\"'")), "")
    for candidate in (
        posixpath.normpath(posixpath.join(posixpath.dirname(rel_path), text)),
        posixpath.normpath(text.lstrip("./")),
    ):
        if candidate in scripts:
            return candidate
    return by_basename.get(posixpath.basename(text), "")


def _script_path_variables(
    root_node, code: bytes, rel_path: str, scripts: dict[str, str], by_basename: dict[str, str]
) -> dict[str, str]:
    """File-wide NAME -> repo script, for `HOOK="$REPO_ROOT/tools/x.sh"`."""
    variables: dict[str, str] = {}
    for node in _walk_nodes(root_node):
        if node.type != "variable_assignment":
            continue
        name_node = node.child_by_field_name("name")
        value_node = node.child_by_field_name("value")
        if name_node is None or value_node is None:
            continue
        resolved = _resolve_repo_script(_node_text(value_node, code), rel_path, scripts, by_basename)
        if resolved:
            variables[_node_text(name_node, code).strip()] = resolved
    return variables


def _extract_script_runs(
    root_node,
    code: bytes,
    rel_path: str,
    file_id: str,
    builder: GraphBuilder,
    file_source: str,
    scripts: dict[str, str],
    by_basename: dict[str, str],
) -> None:
    """Emit `runs_script` from this file to each repo script it executes.

    WHY (2026-11-28).  A test that runs `bash tools/qwen-hooks/post-edit-check.sh`
    exercises that script's top level and every helper its own `main` reaches, but
    the call graph saw only `bash`, so all 69 helpers across 26 scripts read as
    uncovered.  The edge names the SCRIPT, not its functions: coverage then follows
    the script's own module-level call chain, so a helper no path calls stays
    uncovered.  A blanket per-file credit would hide exactly the dead helper this
    is meant to find.
    """
    runners = {"bash", "sh", "source", ".", "exec", "nohup"}
    variables = _script_path_variables(root_node, code, rel_path, scripts, by_basename)
    for node in _walk_nodes(root_node):
        if node.type != "command":
            continue
        name_node = node.child_by_field_name("name")
        if name_node is None:
            continue
        name = _node_text(name_node, code).strip().strip("'\"")
        arguments = [
            child for index, child in enumerate(node.children) if node.field_name_for_child(index) == "argument"
        ]
        targets = []
        if name == "@test":
            # tree-sitter-bash does not know BATS syntax: `@test "name" { run bash
            # x.sh; }` is ONE command whose arguments are the whole body.  Resolving
            # every path-like argument is the only static route, and a path in a
            # printf string only adds a tolerated false-used edge.
            targets = list(arguments)
        elif name in runners:
            targets = [a for a in arguments if not _node_text(a, code).strip().startswith("-")]
        elif "/" in name or name.startswith((".", "$")):
            # `./bin/x`, `$REPO_ROOT/bin/x`, `tools/x.sh` as the command itself.
            targets = [name_node]
        for target in targets:
            target_rel = _resolve_repo_script(_node_text(target, code), rel_path, scripts, by_basename, variables)
            if not target_rel or scripts[target_rel] == file_id:
                continue
            builder.add_edge(
                {
                    "source": file_id,
                    "target": scripts[target_rel],
                    "label": AST_EDGE_RUNS_SCRIPT,
                    "confidence": ConfidenceLevel.EXTRACTED,
                    "sources": [file_source],
                }
            )


# A call's caller is the nearest enclosing function-like node.  Both grammars name
# their definition node `function_definition`; `function_declaration` and
# `method_definition` are here so a grammar that spells it differently does not
# silently drop the caller.
_FUNCTION_NODE_TYPES = frozenset({"function_definition", "function_declaration", "method_definition"})


def _enclosing_function(node, code: bytes) -> str:
    """The name of the function this call sits inside, or "" at file scope.

    WHY THIS EXISTS (2026-11-26).  Every call edge used to originate at the FILE
    (`ast_file:X -> ast_call:name`), so the graph could say "somewhere in this file
    something calls X" but never "FUNCTION Y calls X".  Two things follow from that
    gap: a call made only by dead code keeps its target looking live, and the
    earlier per-call analyses (unused call edges, call frequency) have no caller to
    attribute a frequency to.  Walking the tree-sitter parents is exact — no text
    matching — so the caller recorded here is the enclosing definition, not a guess.
    """
    parent = node.parent
    while parent is not None:
        if parent.type in _FUNCTION_NODE_TYPES:
            named = parent.child_by_field_name("name")
            if named is not None:
                return _node_text(named, code).strip()
            # A bash function_definition may carry the name as a plain child word.
            for child in parent.children:
                if child.type in ("word", "identifier"):
                    return _node_text(child, code).strip()
            return ""
        parent = parent.parent
    return ""


def _enclosing_class_name(node, code: bytes) -> str:
    """The name of the class a method/assignment sits inside, or "" at module scope."""
    parent = node.parent
    while parent is not None:
        if parent.type == "class_definition":
            named = parent.child_by_field_name("name")
            return _node_text(named, code).strip() if named is not None else ""
        parent = parent.parent
    return ""


def _type_name(node, code: bytes, known_classes: set[str]) -> str:
    """The known class a type expression names (`Foo`, `"Foo"`, `Optional[Foo]`)."""
    if node is None:
        return ""
    text = _node_text(node, code).strip().strip("'\"")
    if text in known_classes:
        return text
    for child in _walk_nodes(node):
        if child.type == "identifier":
            name = _node_text(child, code).strip()
            if name in known_classes:
                return name
    return ""


def _constructor_type(node, code: bytes, known_classes: set[str]) -> str:
    """The known class a `Foo(...)` constructor call names, else ""."""
    if node is None or node.type != "call":
        return ""
    function = node.child_by_field_name("function")
    if function is None:
        return ""
    name = _node_text(function, code).strip().rsplit(".", 1)[-1]
    return name if name in known_classes else ""


def _python_type_bindings(
    root_node, code: bytes, known_classes: set[str]
) -> tuple[dict[tuple[str, str], str], dict[tuple[str, str], str]]:
    """Infer `name -> class` from annotations and constructors.

    Returns ``(locals, self_attrs)``: locals keyed by (enclosing function, name),
    attributes keyed by (enclosing class, attribute).  Sources, in order of
    reliability: a parameter annotation, an annotated assignment, a constructor
    assignment (`x = Foo()`), and `self.attr = Foo()` / `self.attr: Foo`.
    """
    locals_: dict[tuple[str, str], str] = {}
    self_attrs: dict[tuple[str, str], str] = {}
    for node in _walk_nodes(root_node):
        function = _enclosing_function(node, code)
        klass = _enclosing_class_name(node, code)
        if node.type in ("typed_parameter", "typed_default_parameter"):
            name_node = next((child for child in node.children if child.type == "identifier"), None)
            type_name = _type_name(node.child_by_field_name("type"), code, known_classes)
            if name_node is not None and type_name:
                locals_[(function, _node_text(name_node, code).strip())] = type_name
        elif node.type in ("assignment", "annotated_assignment"):
            left = node.child_by_field_name("left")
            right = node.child_by_field_name("right")
            type_node = node.child_by_field_name("type")
            type_name = (
                _type_name(type_node, code, known_classes)
                if type_node is not None
                else _constructor_type(right, code, known_classes)
            )
            if not type_name or left is None:
                continue
            if left.type == "identifier":
                locals_[(function, _node_text(left, code).strip())] = type_name
            elif left.type == "attribute":
                obj = left.child_by_field_name("object")
                attr = left.child_by_field_name("attribute")
                if obj is not None and attr is not None and _node_text(obj, code).strip() == "self":
                    self_attrs[(klass, _node_text(attr, code).strip())] = type_name
    return locals_, self_attrs


def _receiver_type(
    node,
    code: bytes,
    locals_: dict[tuple[str, str], str],
    self_attrs: dict[tuple[str, str], str],
) -> str:
    """The class a method call's receiver is known to be, or "".

    `self.method()` is the enclosing class, `self.attr.method()` is the type
    assigned to that attribute, and `x.method()` is the annotation/constructor
    binding for x in the enclosing function.
    """
    if node.type == "call":
        function = node.child_by_field_name("function")
        if function is None or function.type != "attribute":
            return ""
        receiver = function.child_by_field_name("object")
    elif node.type == "attribute":
        receiver = node.child_by_field_name("object")
    else:
        return ""
    if receiver is None:
        return ""
    text = _node_text(receiver, code).strip()
    klass = _enclosing_class_name(node, code)
    if text == "self":
        return klass
    if text.startswith("self."):
        return self_attrs.get((klass, text[len("self.") :]), "")
    return locals_.get((_enclosing_function(node, code), text), "")


def _extract_calls(
    root_node,
    code: bytes,
    lang: str,
    rel_path: str,
    file_id: str,
    builder: GraphBuilder,
    file_source: str,
    known: set[str] | None = None,
    known_classes: set[str] | None = None,
    typed_hints: list[tuple[str, str, str, str, str, str]] | None = None,
    typed_call_ids: set[str] | None = None,
) -> None:
    """Extract function/method call references."""
    grammar_lang = _LANGUAGES.get(lang)
    if not grammar_lang:
        return
    known = known if known is not None else set()
    known_classes = known_classes if known_classes is not None else set()
    locals_, self_attrs = _python_type_bindings(root_node, code, known_classes) if lang == "python" else ({}, {})
    seen_typed: set[tuple[str, str]] = set()
    hints = typed_hints if typed_hints is not None else []
    typed_ids = typed_call_ids if typed_call_ids is not None else set()

    if lang == "python":
        queries = [PYTHON_QUERIES["function_call"], PYTHON_QUERIES["method_call"]]
    elif lang == "bash":
        queries = [BASH_QUERIES["function_call"]]
    else:
        return

    seen_calls: set[str] = set()
    # One edge per (caller, callee-name): a function that calls `warn` nine times is
    # still one edge.  Call FREQUENCY is a separate question and is not asserted here,
    # because a repeated edge would inflate every traversal that counts them.
    seen_caller_edges: set[tuple[str, str]] = set()
    command_nodes: list = []
    for qtext in queries:
        for node, tag in _query_captures(grammar_lang, qtext, root_node):
            if tag != "call":
                continue
            command_nodes.append(node)
            name = _node_text(node, code)
            if not name or not name.strip():
                continue
            receiver_type = (
                _receiver_type(node.parent, code, locals_, self_attrs)
                if lang == "python" and node.parent is not None
                else ""
            )
            if receiver_type:
                key = (name.strip(), receiver_type)
                if key in seen_typed:
                    continue
                seen_typed.add(key)
                nid = _symbol_id("call", "python", f"{receiver_type}.{name.strip()}", rel_path)
                caller = _enclosing_function(node, code)
                caller_id = file_id
                if caller:
                    resolved = _symbol_id("func", "python", caller, rel_path)
                    if builder.has_node(resolved):
                        caller_id = resolved
                builder.add_node(
                    {
                        "id": nid,
                        "label": name.strip(),
                        "type": "call",
                        "language": "python",
                        "file": rel_path,
                        "role": "method",
                        "source": "ast",
                        "confidence": ConfidenceLevel.EXTRACTED,
                    }
                )
                builder.add_edge(
                    {
                        "source": file_id,
                        "target": nid,
                        "label": "calls",
                        "confidence": ConfidenceLevel.EXTRACTED,
                        "sources": [file_source],
                    }
                )
                if caller and (caller, nid) not in seen_caller_edges:
                    seen_caller_edges.add((caller, nid))
                    if caller_id != nid:
                        builder.add_edge(
                            {
                                "source": caller_id,
                                "target": nid,
                                "label": "calls",
                                "confidence": ConfidenceLevel.EXTRACTED,
                                "sources": [file_source],
                            }
                        )
                hints.append((nid, receiver_type, name.strip(), caller_id, rel_path, file_source))
                typed_ids.add(nid)
                continue
            if name.strip() in seen_calls:
                continue
            seen_calls.add(name.strip())
            # File-scope ONLY a name the repo defines: an external command (`echo`,
            # `printf`) cannot resolve to a definition, so sharing one node for it is
            # both correct and what keeps the graph from growing per-caller.  A known
            # function name is scoped so `setup` in 121 BATS files is 121 nodes.
            call_scope = rel_path if name.strip() in known else ""
            nid = _symbol_id("call", lang, name, call_scope)
            builder.add_node(
                {
                    "id": nid,
                    "label": name.strip(),
                    "type": "call",
                    "language": lang,
                    "file": call_scope,
                    "role": "method" if node.parent is not None and node.parent.type == "attribute" else "",
                    "source": "ast",
                    "confidence": ConfidenceLevel.EXTRACTED,
                    # A call node is keyed by (language, file, name) when the name is a
                    # definition, so two files calling `setup` are two nodes, each
                    # resolvable against its OWN file's definition.  The file -> call
                    # edge below still carries the asserting file.
                }
            )
            builder.add_edge(
                {
                    "source": file_id,
                    "target": nid,
                    "label": "calls",
                    "confidence": ConfidenceLevel.EXTRACTED,
                    "sources": [file_source],
                }
            )
            # WHO calls it, not just which file.  Same call node, a second edge: the
            # file edge keeps describing the file, and this one names the enclosing
            # definition when there is one.  Emitted only when the caller's def node
            # already exists, so an unresolved caller cannot invent a dangling func.
            caller = _enclosing_function(node, code)
            if caller and (caller, nid) not in seen_caller_edges:
                seen_caller_edges.add((caller, nid))
                caller_id = _symbol_id("func", lang, caller, rel_path)
                if caller_id != nid and builder.has_node(caller_id):
                    builder.add_edge(
                        {
                            "source": caller_id,
                            "target": nid,
                            "label": "calls",
                            "confidence": ConfidenceLevel.EXTRACTED,
                            "sources": [file_source],
                        }
                    )

    if lang == "python":
        _extract_python_references(
            grammar_lang,
            root_node,
            code,
            file_id,
            builder,
            seen_calls,
            seen_caller_edges,
            file_source,
            known,
            locals_,
            self_attrs,
            seen_typed,
            hints,
            typed_ids,
        )

    if lang == "bash":
        # A known function NAMED INSIDE A STRING is still reached: `bash -c '…; fn'`
        # and `alias chat:='local_chat'` both invoke fn with no command node to see.
        # Measured 2026-11-26: `libcuda_shadowed` (called only via `bash -c` inside a
        # bats case) and `local_chat` (alias body) both read as unused.
        _extract_bash_string_calls(root_node, code, file_id, builder, seen_calls, seen_caller_edges, file_source, known)

        # A name passed as an ARGUMENT is a call site too (v53): `run_it helper` is how
        # this repo dispatches callbacks, and a `command_name` query cannot see it —
        # measured 2026-11-26, `_oc_promote_pass` (09c-oc-core.sh:972) is invoked only
        # as `__oc_purge_offline_window _oc_promote_pass` (:1057) and had no caller.
        _extract_argument_calls(
            command_nodes,
            code,
            file_id,
            builder,
            seen_calls,
            seen_caller_edges,
            file_source,
            known,
        )
        # One capture, three consumers: each used to re-run (and recompile) this query.
        _extract_dispatched_calls(command_nodes, code, file_id, builder, seen_calls, file_source)
        _extract_trap_handlers(grammar_lang, command_nodes, code, file_id, builder, seen_calls, file_source)


def _extract_bash_string_calls(
    root_node,
    code: bytes,
    file_id: str,
    builder: GraphBuilder,
    seen_calls: set[str],
    seen_caller_edges: set[tuple[str, str]],
    file_source: str,
    known: set[str],
) -> None:
    """Record a KNOWN function named inside a shell string literal.

    Two shapes in this repo reach a function only that way: a `bash -c '… fn'` probe
    (a bats case) and an alias body (`alias chat:='local_chat'`).  The container is the
    STRING, so there is no `command` node for the call pass to see.

    Only a token that resolves to a known bash function is recorded, and the edge is
    INFERRED: the string may never be evaluated.  Same bias as the other passes — an
    extra edge hides dead code, a missing one kills live code.
    """
    scope = _scope_of(builder, file_id)
    for node in _walk_nodes(root_node):
        if node.type not in ("string", "raw_string", "ansii_c_string", "string_content"):
            continue
        text = _node_text(node, code)
        for token in re.findall(r"[A-Za-z_][A-Za-z0-9_-]*", text):
            if token not in known:
                continue
            call_id = _symbol_id("call", "bash", token, scope)
            if call_id not in seen_calls:
                seen_calls.add(token)
                builder.add_node(
                    {
                        "id": call_id,
                        "label": token,
                        "type": "call",
                        "language": "bash",
                        "file": scope,
                        "source": "ast",
                        "confidence": ConfidenceLevel.INFERRED,
                    }
                )
            caller = _enclosing_function(node, code)
            caller_id = file_id
            if caller:
                resolved = _symbol_id("func", "bash", caller, scope)
                if builder.has_node(resolved):
                    caller_id = resolved
            for source_id in dict.fromkeys((file_id, caller_id)):
                if (source_id, call_id) in seen_caller_edges:
                    continue
                seen_caller_edges.add((source_id, call_id))
                builder.add_edge(
                    {
                        "source": source_id,
                        "target": call_id,
                        "label": "calls",
                        "confidence": ConfidenceLevel.INFERRED,
                        "sources": [file_source],
                    }
                )


def _walk_nodes(node):
    """Depth-first over every node, including unnamed ones."""
    yield node
    for child in node.children:
        yield from _walk_nodes(child)


def _extract_python_references(
    lang: Any,
    root,
    code: bytes,
    file_id: str,
    builder: GraphBuilder,
    seen_calls: set[str],
    seen_caller_edges: set[tuple[str, str]],
    file_source: str,
    known: set[str],
    locals_: dict[tuple[str, str], str],
    self_attrs: dict[tuple[str, str], str],
    seen_typed: set[tuple[str, str]],
    hints: list[tuple[str, str, str, str, str, str]],
    typed_ids: set[str],
) -> None:
    """Record a function used as a VALUE (registry entry, table value, callback).

    `"benchmark": cmd_benchmark` reaches cmd_benchmark, and no call site exists for a
    static analyser to see.  Only identifiers that resolve to a KNOWN function of this
    graph are recorded, and the edge is INFERRED because the value may never be
    invoked.  The bias matches the bash pass: an extra edge makes dead code look alive
    (tolerated), a missing one reports live code as dead.

    Definition names and attribute parts are skipped — they are not values — and an
    identifier that is also a call's function is already covered by the call pass.
    """
    scope = _scope_of(builder, file_id)
    names = _query_captures(lang, PYTHON_QUERIES["reference"], root)
    for node, tag in names:
        if tag != "ref":
            continue
        name = _node_text(node, code).strip()
        if not name:
            continue
        if name not in known:
            continue
        parent = node.parent
        if parent is not None and parent.type == "keyword_argument":
            # The keyword's NAME (`target=`) is not a reference; its VALUE is.
            # `threading.Thread(target=worker)` and `field(default_factory=resolve_total_vram_mb)`
            # both reach the function through the value (measured 2026-11-26: both read
            # unused while plainly used).  An ATTRIBUTE parent is kept too, because
            # `row.certified` reads a @property, which has no call syntax at all.
            if parent.child_by_field_name("name") == node:
                continue
        elif parent is not None and parent.type in (
            "function_definition",
            "class_definition",
            "parameters",
        ):
            continue
        if parent is not None:
            # Not a VALUE: the OBJECT of an attribute is a module/instance name
            # (`json.loads`, `builder.has_edge`), and a bound TARGET is a variable.
            # Without these, a module named `json` and every local named `name` read as
            # callers of same-named test helpers (measured 2026-11-28: degrees 307/251).
            if parent.type == "attribute" and parent.child_by_field_name("object") == node:
                continue
            if parent.type in ("assignment", "augmented_assignment", "named_expression") and (
                parent.child_by_field_name("left") == node
            ):
                continue
            if parent.type == "for_statement" and parent.child_by_field_name("left") == node:
                continue
            if parent.type == "with_item" and parent.child_by_field_name("alias") == node:
                continue
            if parent.type == "pair" and parent.child_by_field_name("key") == node:
                continue
        attribute = parent if parent is not None and parent.type == "attribute" else None
        receiver_type = _receiver_type(attribute, code, locals_, self_attrs) if attribute is not None else ""
        if receiver_type:
            key = (name, receiver_type)
            if key not in seen_typed:
                seen_typed.add(key)
                call_id = _symbol_id("call", "python", f"{receiver_type}.{name}", scope)
                caller = _enclosing_function(node, code)
                caller_id = file_id
                if caller:
                    resolved = _symbol_id("func", "python", caller, scope)
                    if builder.has_node(resolved):
                        caller_id = resolved
                builder.add_node(
                    {
                        "id": call_id,
                        "label": name,
                        "type": "call",
                        "language": "python",
                        "file": scope,
                        "role": "attribute",
                        "source": "ast",
                        "confidence": ConfidenceLevel.INFERRED,
                    }
                )
                if caller_id != call_id:
                    builder.add_edge(
                        {
                            "source": caller_id,
                            "target": call_id,
                            "label": "calls",
                            "confidence": ConfidenceLevel.INFERRED,
                            "sources": [file_source],
                        }
                    )
                hints.append((call_id, receiver_type, name, caller_id, scope, file_source))
                typed_ids.add(call_id)
            continue
        call_id = _symbol_id("call", "python", name, scope)
        if call_id not in seen_calls:
            seen_calls.add(name)
            builder.add_node(
                {
                    "id": call_id,
                    "label": name,
                    "type": "call",
                    "language": "python",
                    "file": scope,
                    "role": "attribute" if node.parent is not None and node.parent.type == "attribute" else "",
                    "source": "ast",
                    "confidence": ConfidenceLevel.INFERRED,
                }
            )
        caller = _enclosing_function(node, code)
        caller_id = file_id
        if caller:
            resolved = _symbol_id("func", "python", caller, scope)
            if builder.has_node(resolved):
                caller_id = resolved
        for source_id in dict.fromkeys((file_id, caller_id)):
            if (source_id, call_id) in seen_caller_edges:
                continue
            seen_caller_edges.add((source_id, call_id))
            builder.add_edge(
                {
                    "source": source_id,
                    "target": call_id,
                    "label": "calls",
                    "confidence": ConfidenceLevel.INFERRED,
                    "sources": [file_source],
                }
            )


def _extract_argument_calls(
    command_nodes: list,
    code: bytes,
    file_id: str,
    builder: GraphBuilder,
    seen_calls: set[str],
    seen_caller_edges: set[tuple[str, str]],
    file_source: str,
    known: set[str],
) -> None:
    """Record a KNOWN FUNCTION passed as a command argument as a call.

    `__oc_purge_offline_window _oc_promote_pass` runs `_oc_promote_pass`: the callee is
    an argument, so no `command_name` capture ever sees it and the target looked
    callerless.  That is the shape bash uses for callbacks, and it is invisible to a
    command-position scanner by construction.

    ONLY names that resolve to a function this graph knows are recorded, and only when
    the word is a plain name (`_BASH_NAME_RE`): an argument that happens to be a string,
    a path or a flag cannot become a call.  The bias is deliberate — an extra call edge
    makes dead code look alive (tolerated), while a missing one reports live code as
    dead (the one error a dead-code verdict must not make).
    """
    scope = _scope_of(builder, file_id)
    for command_name in command_nodes:
        # The query capture is the `word` INSIDE `command_name`, so the enclosing
        # `command` is two levels up: word -> command_name -> command.  Using
        # `command_name.parent` iterated the command's own name children and found no
        # arguments at all (measured 2026-11-26).
        command = command_name.parent
        if command is not None and command.type == "command_name":
            command = command.parent
        if command is None or command.type != "command":
            continue
        for child in command.children:
            # The command's own name is not an argument.  Skipped by TYPE here: an
            # earlier version cleared a `first_word` flag on the first word-typed
            # child, which consumed the first ARGUMENT instead, so `run_it helper`
            # recorded nothing (measured 2026-11-26 against
            # `__oc_purge_offline_window _oc_promote_pass`).
            if child.type == "command_name":
                continue
            if child.type not in ("word", "string", "raw_string"):
                continue
            raw = _node_text(child, code).strip().strip("'\"")
            if not raw or not _BASH_NAME_RE.match(raw):
                continue
            if raw not in known:
                continue
            call_id = _symbol_id("call", "bash", raw, scope)
            if call_id not in seen_calls:
                seen_calls.add(raw)
                builder.add_node(
                    {
                        "id": call_id,
                        "label": raw,
                        "type": "call",
                        "language": "bash",
                        "file": scope,
                        "source": "ast",
                        "confidence": ConfidenceLevel.EXTRACTED,
                    }
                )
            caller = _enclosing_function(command, code)
            caller_id = file_id
            if caller:
                resolved = _symbol_id("func", "bash", caller, scope)
                if builder.has_node(resolved):
                    caller_id = resolved
            # BOTH edges, because they answer different questions and existing
            # consumers rely on the first: `file -> call` is what the dispatcher and
            # trap passes emit, and `TestDispatcherCallEdges` pins it; `caller -> call`
            # is the caller identity this pass adds.  Emitting only the second made a
            # dispatched call lose its file edge (measured 2026-11-26, red unit case).
            for source_id in dict.fromkeys((file_id, caller_id)):
                if (source_id, call_id) in seen_caller_edges:
                    continue
                seen_caller_edges.add((source_id, call_id))
                builder.add_edge(
                    {
                        "source": source_id,
                        "target": call_id,
                        "label": "calls",
                        "confidence": ConfidenceLevel.INFERRED,
                        "sources": [file_source],
                    }
                )


def _resolve_import_edges(file_node_ids: dict[str, str], graph: Graph, builder: GraphBuilder) -> None:
    """Connect import nodes to file nodes when module name matches path.

    No ``sources``: this edge is DERIVED by matching a module name against file
    names, so no single document asserts it.  The module node and the file node
    it resolves to each carry their own source, which is what a citation needs.
    """
    for n in graph.nodes:
        if n.type != "module":
            continue
        label = n.label.strip().lower()
        for rel_path, fid in file_node_ids.items():
            rel_stem = Path(rel_path).stem.lower().replace("-", "_")
            if label == rel_stem or label.endswith("." + rel_stem):
                builder.add_edge(
                    {"source": n.id, "target": fid, "label": "resolves_to", "confidence": ConfidenceLevel.INFERRED}
                )
                break


def _strip_quotes(text: str) -> str:
    """Drop a surrounding pair of quote characters, one layer only."""
    for quote in ('"""', "'''", '"', "'"):
        if text.startswith(quote) and text.endswith(quote) and len(text) >= 2 * len(quote):
            return text[len(quote) : -len(quote)].strip()
    return text.strip()


def _collect_string_registrations(
    root_node,
    code: bytes,
    file_id: str,
    file_source: str,
    known: set[str],
    pending: list[tuple[str, str, str, str]],
) -> None:
    """Collect string literals that name a known function — dispatch by name.

    Measured 2026-11-26 on this repo: kgraph's own MCP server maps tools as
    `{"kgraph_path": "_tool_path"}` and then `getattr(self, name)`, so five `_tool_*`
    handlers had no caller at all — the name exists only inside a string.

    A string must EQUAL the function name, never merely contain it: a docstring that
    mentions a name is not a dispatch, and substring matching would mark code used for
    the wrong reason.  `_strip_quotes` removes exactly one surrounding pair, which is
    what a tree-sitter string node carries.
    """
    for node in _walk_nodes(root_node):
        if node.type not in ("string", "concatenated_string"):
            continue
        name = _strip_quotes(_node_text(node, code))
        if name and name in known:
            pending.append((file_id, "python", name, file_source))


def _link_string_registrations(builder: GraphBuilder, pending: list[tuple[str, str, str, str]]) -> None:
    """Emit `registers` edges for string-dispatched functions that now exist.

    Resolution is file-aware: the registering file's own definition wins, then the
    functions of that name.  A string in one module naming a helper in another is the
    normal case, so the fallback is not optional.
    """
    index = _definition_index(builder)
    for file_id, lang, name, file_source in pending:
        scope = _scope_of(builder, file_id)
        for target_id in _resolve_definition(builder, index, lang, name, scope):
            builder.add_edge(
                {
                    "source": file_id,
                    "target": target_id,
                    "label": AST_EDGE_REGISTERS,
                    "confidence": ConfidenceLevel.INFERRED,
                    "sources": [file_source],
                }
            )


def _link_call_defs(builder: GraphBuilder, skip_ids: set[str] | None = None) -> None:
    """Link each ``ast_call:<lang>:X`` node to the symbol X defines.

    ``_extract_calls`` records which files call a name but never connects the
    call node to the function it resolves to, so "who calls X" is
    untraversable in the graph.  This pass adds ``ast_call:<lang>:X ->
    ast_func:<lang>:X`` edges (labeled "calls") when the definition exists in the
    SAME language — a bash call never resolves to a Python definition, which is what
    the language segment in the id is for.  Calls to external commands / undefined
    names are left unlinked.

    A CLASS CONSTRUCTOR is a call too.  ``Foo(...)`` produced
    ``ast_call:python:Foo`` with no edge to ``ast_class:python:Foo``, so every
    instantiated dataclass looked isolated and its call counted as unresolved
    (measured 2026-11-28: 21 classes, including two defined and used in this
    package).  A function of the same name wins, because that is the callable a
    bare ``Foo()`` means when both exist.

    No ``sources``: the link is DERIVED by name resolution, not asserted by any
    document — the file -> call edges that produced the call node carry the
    asserting files, and the definition node carries its file.
    """
    index = _definition_index(builder)
    for node in builder.nodes_list:
        if node.type != "call":
            continue
        if skip_ids and node.id in skip_ids:
            # A typed call is resolved by `_link_typed_methods` against its receiver
            # type; the generic name fallback here would only guess past that.
            continue
        name = (node.label or "").strip()
        if not name:
            continue
        lang = node.language or "bash"
        allow_cross_file = True
        allow_ambiguous = True
        if node.role in ("method", "attribute"):
            # A method/attribute name is not a module-level name: only a UNIQUE
            # definition is evidence enough to link it.
            allow_ambiguous = False
        if lang == "python" and name in _PYTHON_BUILTINS:
            allow_cross_file = False
        if lang == "bash" and name in _BASH_BUILTINS:
            allow_cross_file = False
        for target_id in _resolve_definition(
            builder,
            index,
            lang,
            name,
            node.file or "",
            allow_cross_file=allow_cross_file,
            allow_ambiguous=allow_ambiguous,
        ):
            builder.add_edge(
                {
                    "source": node.id,
                    "target": target_id,
                    "label": "calls",
                    "confidence": ConfidenceLevel.INFERRED,
                }
            )


def _link_typed_methods(builder: GraphBuilder, hints: list[tuple[str, str, str, str, str, str]]) -> None:
    """Resolve a typed `obj.method()` / `obj.attr` to the receiver class's member.

    WHY (2026-11-28).  A method name alone cannot be attributed: `.get()` is a
    different method on every class, and the generic fallback either guesses at one
    same-named definition or refuses.  When the receiver's type is known from an
    annotation or a constructor assignment, the class's OWN member is evidence, so
    the call node gets a `calls` edge and the enclosing caller gets one too (coverage
    follows the caller chain).  Membership is an EXTRACTED `class -> method` edge, so
    a same-named module-level function is never mistaken for the member.
    """
    index = _definition_index(builder)
    classes: dict[str, list[Any]] = {}
    for node in builder.nodes_list:
        if node.type == "class":
            classes.setdefault(node.label, []).append(node)
    inherits: dict[str, set[str]] = {}
    for edge in builder.build().edges:
        if edge.label == AST_EDGE_INHERITS:
            inherits.setdefault(edge.source, set()).add(edge.target)

    def member_ids(class_id: str, method: str, visited: set[str]) -> list[str]:
        """This class's member, then its bases' — inheritance is a real resolution."""
        if class_id in visited:
            return []
        visited.add(class_id)
        class_node = builder.get_node(class_id)
        if class_node is None:
            return []
        found = [
            candidate_id
            for candidate_id, owner in index.get(("function", "python", method), [])
            if owner == class_node.file
            and builder.has_node(candidate_id)
            and builder.has_edge(class_id, candidate_id, "defines")
        ]
        for base in inherits.get(class_id, ()):
            found.extend(member_ids(base, method, visited))
        return found

    linked: set[tuple[str, str]] = set()
    for call_id, type_name, method, caller_id, scope, file_source in hints:
        own = _symbol_id("class", "python", type_name, scope)
        candidates = [builder.get_node(own)] if builder.has_node(own) else classes.get(type_name, [])
        for class_node in candidates:
            if class_node is None:
                continue
            for candidate_id in member_ids(class_node.id, method, set()):
                for source in (call_id, caller_id):
                    if not source or source == candidate_id or (source, candidate_id) in linked:
                        continue
                    linked.add((source, candidate_id))
                    builder.add_edge(
                        {
                            "source": source,
                            "target": candidate_id,
                            "label": "calls",
                            "confidence": ConfidenceLevel.INFERRED,
                            "sources": [file_source],
                        }
                    )
