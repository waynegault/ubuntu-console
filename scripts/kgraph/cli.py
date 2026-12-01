"""CLI entry point for kgraph.

Each mode is a SUBCOMMAND — ``kgraph update``, ``kgraph query --query PATTERN``,
``kgraph serve`` … — with one ``cmd_<mode>(args)`` handler per mode, looked up in
``_DISPATCH``.  ``main`` does nothing but parse the command and call its handler.

There is NO flat-flag form: a mode flag such as ``--update`` is not accepted as a
selector.  Every mode is reached as a subcommand, and bare ``kgraph`` (no command)
prints the command list and exits non-zero via argparse's required-command error.

``kgraph html`` is the default render: it writes the HTML viewer to a temp path
(or ``--output``) and prints the command list; ``kgraph serve`` additionally
serves that file.
"""

from __future__ import annotations

import argparse
import json
import logging
import os
from pathlib import Path
import subprocess
import sys
import tempfile
from collections.abc import Callable

from pydantic import ValidationError
from tools.fsutil import atomic_write_text

from .constants import GRAPH_DB_DEFAULT, SAMPLE_GRAPH
from .graph_db import load_from_graph_db, resolve_memory_db_path
from .html import generate_html
from .memory_import import load_from_memory_db
from .server import serve_file
from .confidence import confidence_stats, tag_confidence
from .community import communities_available, detect_communities, find_god_nodes
from .report import generate_report
from .ast_extractor import ast_available, extract_repo_graph
from .query import (
    PATH_MODE_BFS,
    PATH_MODE_STRONGEST,
    explain_node,
    find_path_result,
    format_explain,
    format_path,
    query_nodes,
)
from .call_flow import generate_call_flow_html, generate_call_flow_mermaid
from .update import UpdateError, incremental_update, start_watch
from .models import Graph

logger = logging.getLogger(__name__)

_DESCRIPTION = "Knowledge graph — server, AST extraction, community detection, MCP, and CLI tools"

# The marker an installed hook must carry for --uninstall-hook to remove it (and
# for --install-hook to rewrite it rather than refuse).
_KGRAPH_HOOK_MARKER = "kgraph auto-rebuild"

# Written by --install-hook.  Subcommand form, matching the CLI it is installed by.
_KGRAPH_HOOK_BODY = (
    "#!/bin/bash\n"
    "# kgraph auto-rebuild post-commit hook\n"
    "if command -v kgraph &>/dev/null; then\n"
    "    kgraph update --source-dir \"$(git rev-parse --show-toplevel)\" 2>&1 | sed 's/^/[kgraph] /'\n"
    "fi\n"
)


def _load_graph(args: argparse.Namespace) -> dict:
    """Load graph from best available source as a plain dict.

    Fallback chain: --graph file → graph DB → memory DB → sample.
    """
    if args.graph:
        try:
            with open(args.graph, "r", encoding="utf-8") as gf:
                data = json.load(gf)
        except (OSError, json.JSONDecodeError) as exc:
            print(f"Error: failed to load graph file '{args.graph}': {exc}", file=sys.stderr)
            sys.exit(1)
        # Validate here so a single malformed edge (e.g. a provenance tag left
        # in `source` with no endpoint) fails with a clear message instead of a
        # pydantic traceback deep inside a renderer.
        try:
            validated = Graph.from_dict(data)
        except ValidationError as exc:
            print(f"Error: invalid graph in '{args.graph}': {exc}", file=sys.stderr)
            sys.exit(1)
        # Return the VALIDATED model's dict, not the raw file: the model coerces
        # legacy shapes (_meta -> meta, legacy edge endpoint keys), and discarding
        # it meant the validation ran and then nothing used its result — the same
        # "validate then ignore" shape the server's json-store branch had (card
        # 79d69304).
        return validated.to_dict()

    graph_db = args.graph_db or os.path.expanduser(GRAPH_DB_DEFAULT)
    memory_db = args.import_db or resolve_memory_db_path()

    if os.path.exists(os.path.expanduser(graph_db)):
        try:
            d = load_from_graph_db(graph_db).to_dict()
            if d.get("nodes") or d.get("edges"):
                return d
        except (OSError, ValueError) as exc:
            logger.warning("Failed to load graph from graph DB '%s': %s", graph_db, exc)

    if memory_db and os.path.exists(memory_db):
        try:
            d = load_from_memory_db(memory_db).to_dict()
            if d.get("nodes") or d.get("edges"):
                return d
        except (OSError, ValueError) as exc:
            logger.warning("Failed to load graph from memory DB '%s': %s", memory_db, exc)

    return SAMPLE_GRAPH


# ── options ──────────────────────────────────────────────────────────────────
def _add_common_options(parser: argparse.ArgumentParser) -> None:
    """Add every flag kgraph accepts.

    One definition shared by the legacy parser and by every subcommand, so a
    flag, its default and its help can never drift between the two routes.
    """
    # ── Mode flags ──
    parser.add_argument("--serve", action="store_true", help="Serve graph viewer in browser")
    parser.add_argument("--wiring-all", action="store_true", help="Show full wiring report without truncation")
    parser.add_argument(
        "--deadcode-all", action="store_true", help="Show every row of the deadcode report, untruncated"
    )
    parser.add_argument("--deadcode-json", action="store_true", help="Emit the deadcode report as JSON instead of text")

    # Query tools
    parser.add_argument("--query", help="Search nodes matching a pattern")
    parser.add_argument("--diff-before", metavar="PATH", help="Snapshot before a change (JSON or store)")
    parser.add_argument("--diff-after", metavar="PATH", help="Snapshot after a change (JSON or store)")
    parser.add_argument(
        "--fail-on-orphan",
        action="store_true",
        help="With --diff: exit 1 when a function that had a caller loses its last one",
    )
    parser.add_argument(
        "--report-html",
        metavar="PATH",
        help="Also write the HTML viewer with the narrative report embedded in the page",
    )
    parser.add_argument(
        "--path", nargs=2, metavar=("SOURCE", "TARGET"), help="Path between two nodes (see --path-mode)"
    )
    parser.add_argument(
        "--path-mode",
        choices=[PATH_MODE_BFS, PATH_MODE_STRONGEST],
        default=PATH_MODE_BFS,
        help="'bfs' (default): fewest hops. 'strongest': maximize the product of the edges' semantic_score strengths",
    )
    parser.add_argument("--explain", help="Describe a node and its graph connections")

    # Shared I/O
    parser.add_argument("--output", "-o", help="Output file path")
    parser.add_argument("--graph", help="Path to graph JSON file")
    parser.add_argument("--store", help="Path to persistent graph JSON store")
    parser.add_argument(
        "--graph-db", default=GRAPH_DB_DEFAULT, help=f"SQLite graph DB path (default: {GRAPH_DB_DEFAULT})"
    )
    parser.add_argument("--import-db", help="Memory SQLite DB path (overrides auto-detect)")
    parser.add_argument(
        "--source",
        choices=("markdown", "directory", "chroma"),
        default="markdown",
        help="Memory source adapter for import-source",
    )
    parser.add_argument(
        "--source-kind",
        default="directory",
        help="source_kind label for the directory adapter (e.g. investigator-layer3)",
    )
    parser.add_argument(
        "--layer-key", default="mves_layer", help="Chroma metadata key for the layer filter (default: mves_layer)"
    )
    parser.add_argument("--layer-values", default="1,2,3,5", help="comma-separated layer values for the chroma source")
    parser.add_argument("--limit", type=int, default=0, help="max chunks per layer for the chroma source (0 = all)")
    parser.add_argument("--source-path", help="Source root or file for import-source")
    parser.add_argument("--source-db", help="Output files/chunks store for import-source")
    parser.add_argument("--dry-run", action="store_true", help="Count import-source records without writing")
    parser.add_argument(
        "--min-chars", type=int, default=1, help="Skip source sections shorter than this (import-source)"
    )
    parser.add_argument(
        "--include-all", action="store_true", help="Skip registry filter (import stale/low-value memories too)"
    )
    parser.add_argument("--host", default="127.0.0.1", help="Server bind host")
    parser.add_argument("--port", type=int, default=0, help="Server port (0 = ephemeral)")
    parser.add_argument("--view", choices=["overview", "topics", "files", "semantic", "raw"], default="overview")
    parser.add_argument("--semantic-threshold", type=float, default=0.82)
    parser.add_argument("--embed", action="store_true", help="Force embedded HTML mode")

    # AST
    parser.add_argument("--repo", help="Repository root for AST extraction")
    parser.add_argument("--ast-vars", action="store_true", help="Include variable nodes")
    parser.add_argument("--ast-max-files", type=int, default=0, help="Max source files to parse (0=unlimited)")
    parser.add_argument(
        "--ast-subdirs",
        nargs="*",
        metavar="DIR",
        help="Subdirs to scan, comma- or space-separated and relative to --repo (default: all)",
    )

    # Analysis
    parser.add_argument("--report-path", default="GRAPH_REPORT.md", help="Report output path")
    parser.add_argument("--community-method", choices=["louvain", "greedy"], default="louvain")
    parser.add_argument("--min-community-size", type=int, default=2)
    parser.add_argument("--top-god-nodes", type=int, default=10)

    # Source lineage (GRAPHRAG-ARCH-007)
    parser.add_argument(
        "--remove-source",
        metavar="SOURCE_KEY",
        help="Remove one source document's id from every node/edge in the graph DB "
        "(e.g. 'file:scripts/foo.sh', 'memory:<uuid>'); elements are deleted only "
        "when that was their last source",
    )

    # Watch / update
    parser.add_argument("--watch-interval", type=int, default=30, help="Poll interval in seconds")
    parser.add_argument("--source-dir", help="Source directory for AST + watch")
    parser.add_argument(
        "--allow-partial",
        action="store_true",
        help="Save the graph even when a memory DB or AST extraction fails "
        "(the saved graph is then explicitly incomplete)",
    )

    # PR dashboard / benchmark
    parser.add_argument("--days", type=int, default=30, help="History window in days")
    parser.add_argument("--author", help="Filter by author")
    parser.add_argument("--max-prs", type=int, default=30, help="Max PRs/merges to include")


def _build_subcommand_parser() -> argparse.ArgumentParser:
    """The subcommand parser: `kgraph <command> [flags]`."""
    parser = argparse.ArgumentParser(prog="kgraph", description=_DESCRIPTION)
    common = argparse.ArgumentParser(add_help=False)
    _add_common_options(common)
    sub = parser.add_subparsers(dest="command", required=True, metavar="COMMAND")
    for name, help_text in _COMMANDS:
        sub.add_parser(name, parents=[common], help=help_text, description=help_text)
    return parser


# ── handlers: one per mode, each reading only the flags it owns ──────────────
def cmd_ast(args: argparse.Namespace) -> None:
    if not args.repo:
        print("Error: --repo is required for AST extraction", file=sys.stderr)
        sys.exit(1)
    if not ast_available():
        print(
            "Error: tree-sitter not available. Install with: pip install tree-sitter tree-sitter-bash tree-sitter-python",
            file=sys.stderr,
        )
        sys.exit(1)
    try:
        raw = extract_repo_graph(
            args.repo, include_variables=args.ast_vars, max_files=args.ast_max_files, subdirs=args.ast_subdirs
        )
    except ValueError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        sys.exit(2)
    g = tag_confidence(raw)
    s = confidence_stats(g)
    node_count = len(g.nodes)
    edge_count = len(g.edges)
    if not node_count:
        # Reporting 0 nodes and exiting 0 makes "nothing parsed" look like success —
        # the same shape as the 2026-11-29 `--ast-subdirs pipeline,scripts` run.
        print(f"Error: AST extraction found no parseable source files under {args.repo}", file=sys.stderr)
        sys.exit(1)
    print(f"AST extraction: {node_count} nodes, {edge_count} edges")
    print(f"Confidence: {s['extracted']} EXTRACTED, {s['inferred']} INFERRED, {s['ambiguous']} AMBIGUOUS")
    out_data = g.to_dict()
    if args.output:
        atomic_write_text(args.output, json.dumps(out_data, indent=2))
        print(f"Saved to {args.output}")
    else:
        print(json.dumps(out_data, indent=2))


def cmd_wiring(args: argparse.Namespace) -> None:
    if not args.repo:
        print("Error: --repo is required for wiring analysis", file=sys.stderr)
        sys.exit(1)
    from .wiring import analyze_wiring, format_wiring_report, wiring_summary

    report = analyze_wiring(args.repo)
    print(format_wiring_report(report, show_all=args.wiring_all))
    print(f"\nSUMMARY: {wiring_summary(report)}")


def cmd_diff(args: argparse.Namespace) -> None:
    """Structural diff between two snapshots — see scripts/kgraph/diff_report.py."""
    from .diff_report import format_report, diff

    before, after = Path(args.diff_before), Path(args.diff_after)
    report = diff(before, after)
    print(format_report(report))
    if args.fail_on_orphan and report.has_orphaning:
        sys.exit(f"FAIL — {len(report.lost_last_caller)} function(s) lost their last caller")


def cmd_deadcode(args: argparse.Namespace) -> None:
    """Per-call code health: isolated symbols, unresolved calls, test coverage.

    A report, not a verdict: every section says what it does not mean.  The
    dead-code BAR is tools/kgraph_deadcode_audit.py --check, which is separate data.
    """
    from dataclasses import asdict

    from .analysis import build_report, format_report

    graph = Graph.from_dict(_load_graph(args))
    # Frequency needs SOURCE: the graph holds one edge per pair by design, so the
    # count is an overlay. Without a root the section says so rather than printing 0.
    source_root = Path(args.repo) if args.repo else None
    report = build_report(graph, source_root)
    if args.deadcode_json:
        print(json.dumps(asdict(report), indent=2, default=list))
        return
    print(format_report(report, show_all=args.deadcode_all))


def _hooks_dir_or_exit() -> str:
    """The active hooks dir, or exit 1 with the reason (shared by both hook modes)."""
    hook_dir = _find_git_hooks_dir()
    if not hook_dir:
        print("Error: not in a git repository", file=sys.stderr)
        sys.exit(1)
    if not os.path.isdir(hook_dir):
        print(f"Error: hooks directory {hook_dir} does not exist", file=sys.stderr)
        sys.exit(1)
    return hook_dir


def cmd_install_hook(args: argparse.Namespace) -> None:
    hook_dir = _hooks_dir_or_exit()
    for name in ("post-commit", "post-merge"):
        path = os.path.join(hook_dir, name)
        if os.path.exists(path):
            # Never clobber a hook kgraph did not install (pre-commit, husky, …):
            # overwriting one would silently break the user's existing tooling.
            try:
                with open(path, "r", encoding="utf-8", errors="replace") as existing:
                    current = existing.read()
            except OSError as exc:
                print(f"Skipped {name}: cannot read existing hook ({exc})", file=sys.stderr)
                continue
            if _KGRAPH_HOOK_MARKER not in current:
                print(f"Skipped {name}: existing hook was not installed by kgraph (left untouched)", file=sys.stderr)
                continue
        with open(path, "w") as f:
            f.write(_KGRAPH_HOOK_BODY)
        os.chmod(path, 0o755)
        print(f"Installed {name} hook in {hook_dir}")


def cmd_uninstall_hook(args: argparse.Namespace) -> None:
    hook_dir = _hooks_dir_or_exit()
    for name in ("post-commit", "post-merge"):
        path = os.path.join(hook_dir, name)
        if not os.path.exists(path):
            continue
        try:
            with open(path, "r", encoding="utf-8", errors="replace") as existing:
                current = existing.read()
        except OSError as exc:
            # Fail closed: if we cannot prove it is ours, keep it.
            print(f"Skipped {name}: cannot read hook ({exc})", file=sys.stderr)
            continue
        if _KGRAPH_HOOK_MARKER not in current:
            print(f"Skipped {name}: not a kgraph hook (left untouched)", file=sys.stderr)
            continue
        os.remove(path)
        print(f"Removed {path}")


def cmd_import_source(args: argparse.Namespace) -> None:
    """Write a memory source into the files/chunks store kgraph reads."""
    from .source_import import (
        ChromaMemorySource,
        DirectoryMemorySource,
        MarkdownMemorySource,
        import_source,
    )

    if not args.source_path:
        print("Error: --source-path is required for import-source", file=sys.stderr)
        sys.exit(1)
    if args.min_chars < 0:
        print("Error: --min-chars must be non-negative", file=sys.stderr)
        sys.exit(1)
    source: MarkdownMemorySource | DirectoryMemorySource | ChromaMemorySource
    try:
        if args.source == "directory":
            source = DirectoryMemorySource(
                args.source_path,
                source_kind=args.source_kind,
                min_chars=args.min_chars,
            )
        elif args.source == "chroma":
            layers = tuple(part.strip() for part in args.layer_values.split(",") if part.strip())
            source = ChromaMemorySource(
                args.source_path,
                layer_values=layers,
                layer_key=args.layer_key,
                limit=args.limit,
            )
        else:
            source = MarkdownMemorySource(args.source_path, min_chars=args.min_chars)
    except (OSError, ValueError) as exc:
        print(f"Error: cannot read source: {exc}", file=sys.stderr)
        sys.exit(1)

    if args.dry_run:
        records = list(source.iter_records())
        files = len({record.path for record in records})
        print(f"Would import {len(records)} chunk(s) from {files} file(s)")
        return
    if not args.source_db:
        print("Error: --source-db is required unless --dry-run", file=sys.stderr)
        sys.exit(1)
    result = import_source(source, args.source_db, prune_prefix=source.root)
    print(f"Imported {result.chunks} chunk(s) from {result.files} file(s) into {result.dbpath}")
    print(f"Next: kgraph update --import-db {result.dbpath} --source-dir <repo>")


def cmd_update(args: argparse.Namespace) -> None:
    graph_db = os.path.expanduser(args.graph_db)
    # Explicit --import-db overrides auto-detect; otherwise pass None so
    # incremental_update resolves ALL memory DB candidates (multi-registry).
    mem_db = args.import_db or None
    src = args.source_dir or args.repo
    try:
        g = incremental_update(
            graph_db,
            mem_db_path=mem_db,
            source_dir=src,
            ast=bool(src),
            ast_vars=args.ast_vars,
            ast_max_files=args.ast_max_files,
            ast_subdirs=args.ast_subdirs,
            include_all=args.include_all,
            allow_partial=args.allow_partial,
        )
    except UpdateError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        print("  Re-run with --allow-partial to save an explicitly incomplete graph.", file=sys.stderr)
        sys.exit(2)
    s = confidence_stats(g)
    node_count = len(g.nodes)
    edge_count = len(g.edges)
    print(f"Update complete: {node_count} nodes, {edge_count} edges")
    print(f"  EXTRACTED: {s['extracted']}, INFERRED: {s['inferred']}, AMBIGUOUS: {s['ambiguous']}")
    if args.output:
        out_data = g.to_dict()
        atomic_write_text(args.output, json.dumps(out_data, indent=2))


def cmd_watch(args: argparse.Namespace) -> None:
    graph_db = os.path.expanduser(args.graph_db)
    mem_db = args.import_db or resolve_memory_db_path()
    src = args.source_dir or args.repo
    start_watch(
        graph_db,
        mem_db_path=mem_db,
        source_dir=src,
        interval=args.watch_interval,
        ast=bool(src),
        ast_vars=args.ast_vars,
        ast_max_files=args.ast_max_files,
        ast_subdirs=args.ast_subdirs,
        reporter=print,
    )


def cmd_mcp(args: argparse.Namespace) -> None:
    from .mcp_server import serve_mcp

    serve_mcp(host=args.host, port=args.port or 8331, graph_db=args.graph_db, reporter=print)


def cmd_remove_source(args: argparse.Namespace) -> None:
    from .graph_db import save_to_graph_db

    graph_db = os.path.expanduser(args.graph_db)
    if not os.path.exists(graph_db):
        print(f"Error: graph DB {graph_db} does not exist", file=sys.stderr)
        sys.exit(1)
    g = load_from_graph_db(graph_db)
    counts = g.remove_source(args.remove_source)
    save_to_graph_db(graph_db, g)
    print(
        f"Removed source '{args.remove_source}': "
        f"{counts['nodes_removed']} nodes deleted, {counts['nodes_updated']} nodes updated, "
        f"{counts['edges_removed']} edges deleted, {counts['edges_updated']} edges updated"
    )


def cmd_query(args: argparse.Namespace) -> None:
    if args.query is None:
        print("Error: --query PATTERN is required for the query command", file=sys.stderr)
        sys.exit(1)
    graph = _load_graph(args)
    results = query_nodes(graph, args.query)
    if not results:
        print(f'No nodes matching "{args.query}"')
    else:
        print(f"{len(results)} matching nodes:")
        for n in results:
            print(
                f"  [{n.get('type', '?')}] {n.get('label', '')} ({n.get('id', '')}) "
                f"score={n.get('score', 0):g} match={n.get('match', '?')}"
            )


def cmd_path(args: argparse.Namespace) -> None:
    if args.path is None:
        print("Error: --path SOURCE TARGET is required for the path command", file=sys.stderr)
        sys.exit(1)
    graph = _load_graph(args)
    # Name the mode in the output: "the path" is a different path in each mode,
    # and the default (bfs) must not be assumed silently.
    result = find_path_result(graph, args.path[0], args.path[1], mode=args.path_mode)
    print(format_path(result["edges"], mode=result["mode"]))


def cmd_explain(args: argparse.Namespace) -> None:
    if args.explain is None:
        print("Error: --explain NODE is required for the explain command", file=sys.stderr)
        sys.exit(1)
    graph = _load_graph(args)
    print(format_explain(explain_node(graph, args.explain)))


def cmd_communities(args: argparse.Namespace) -> None:
    if not communities_available():
        print("Error: networkx not available. pip install networkx", file=sys.stderr)
        sys.exit(1)
    graph = _load_graph(args)
    # Prefer the digest cached with the graph (written by --update) and detect
    # only when there is none, so this is a READ wherever a digest exists.
    cached = Graph.from_dict(graph).meta.communities
    if cached:
        clusters = cached
    else:
        g = detect_communities(graph, method=args.community_method, min_community_size=args.min_community_size)
        clusters = g.meta.communities if hasattr(g.meta, "communities") else []
    if not clusters:
        print("No communities detected")
    else:
        origin = "cached digest" if cached else "detected now"
        print(f"{len(clusters)} communities ({origin}):")
        for c in clusters:
            print(f"  {c['label']} — {c['size']} members")
            central = c.get("central_nodes") or []
            if central:
                names = " · ".join(str(n.get("label", n.get("id", ""))) for n in central)
                print(f"    central: {names}")


def cmd_god_nodes(args: argparse.Namespace) -> None:
    if not communities_available():
        print("Error: networkx not available. pip install networkx", file=sys.stderr)
        sys.exit(1)
    graph = _load_graph(args)
    gods = find_god_nodes(graph, top_n=args.top_god_nodes)
    if not gods:
        print("No god nodes found")
    else:
        print(f"Top {len(gods)} god nodes:")
        for idx, gn in enumerate(gods, 1):
            print(f"  {idx}. {gn['label'][:35]:35s} score={gn['composite_score']:.3f}  deg={gn['degree']}")


def cmd_call_flow(args: argparse.Namespace) -> None:
    graph = _load_graph(args)
    if args.output and args.output.endswith(".html"):
        html = generate_call_flow_html(graph)
        atomic_write_text(args.output, html)
        print(f"Written to {args.output}")
    else:
        print(generate_call_flow_mermaid(graph))


def cmd_confidence(args: argparse.Namespace) -> None:
    graph = _load_graph(args)
    g = tag_confidence(graph)
    s = confidence_stats(g)
    print("Edge confidence:")
    print(f"  Total: {s['total']}")
    print(f"  EXTRACTED: {s['extracted']} ({s['extracted_pct']}%)")
    print(f"  INFERRED:  {s['inferred']} ({s['inferred_pct']}%)")
    print(f"  AMBIGUOUS: {s['ambiguous']} ({s['ambiguous_pct']}%)")


def cmd_report(args: argparse.Namespace) -> None:
    graph = _load_graph(args)
    # generate_report returns the text and writes the file; the user-facing
    # "Wrote …" line is this CLI boundary's job (the library never prints).
    text = generate_report(graph, outpath=args.report_path)
    if args.report_path:
        print(f"Wrote {args.report_path}")
    # The narrative can travel WITH the viewer, which is what makes the summary, god
    # nodes and suggested questions visible beside the graph instead of in a markdown
    # file nobody opens next to it.
    if args.report_html:
        generate_html(graph, args.report_html, report_text=text)
        print(f"Wrote {args.report_html}")
    print(text)


def cmd_pr_dashboard(args: argparse.Namespace) -> None:
    from .pr_dashboard import generate_pr_dashboard

    graph = _load_graph(args)
    out = args.output or "kgraph_pr_dashboard.html"
    generate_pr_dashboard(
        os.getcwd(), days=args.days, graph_data=graph, output_path=out, author=args.author, max_prs=args.max_prs
    )
    print(f"PR dashboard written to {out}")
    print(f"Written to {out}")


def cmd_benchmark(args: argparse.Namespace) -> None:
    from .benchmark import benchmark_graph_vs_raw, format_benchmark

    graph = _load_graph(args)
    out = args.output or "benchmark_results.json"
    result = benchmark_graph_vs_raw(graph, output_path=out)
    print(f"Benchmark written to {out}")
    print(format_benchmark(result))


def cmd_audit(args: argparse.Namespace) -> None:
    audit_path = os.path.join(os.path.dirname(__file__), "audit_security.md")
    if os.path.exists(audit_path):
        with open(audit_path) as f:
            print(f.read())
    else:
        print("Security audit report not found at", audit_path)


def cmd_render(args: argparse.Namespace) -> None:
    """The default mode: write the HTML viewer, then serve it or print the commands."""
    graph_data = _load_graph(args)
    outpath = args.output or os.path.join(tempfile.gettempdir(), "kgraph.html")
    generate_html(graph_data, outpath)
    print("Wrote", outpath)

    if args.serve:
        serve_file(
            outpath,
            host=args.host,
            port=args.port,
            store_path=args.store,
            force_embed=args.embed,
            graph_db_path=os.path.expanduser(args.graph_db),
            view_mode=args.view,
            semantic_threshold=args.semantic_threshold,
            reporter=print,
        )
    else:
        _build_subcommand_parser().print_help()


def cmd_serve(args: argparse.Namespace) -> None:
    args.serve = True
    cmd_render(args)


# ── dispatch ─────────────────────────────────────────────────────────────────
# The subcommand table: `kgraph <name>` → handler.  `html` is the default render
# (the legacy no-mode invocation) and `serve` is that render plus the server.
_COMMANDS: tuple[tuple[str, str], ...] = (
    ("serve", "Write the HTML viewer and serve it in the browser"),
    ("html", "Write the HTML viewer (the default mode)"),
    ("update", "Incremental rebuild from the memory DB + AST"),
    ("import-source", "Import a memory source into a files/chunks store (markdown now; layer adapters)"),
    ("watch", "Watch files and auto-rebuild"),
    ("report", "Generate GRAPH_REPORT.md"),
    ("ast", "Extract AST code concepts from a repo"),
    ("wiring", "Analyze source-tree wiring (stdlib AST import graph)"),
    ("deadcode", "Per-call code health: isolated symbols, unresolved calls, test coverage"),
    ("diff", "Structural diff between two graph snapshots (what a change did to the wiring)"),
    ("communities", "Detect communities/clusters"),
    ("god-nodes", "List the most central nodes"),
    ("call-flow", "Generate call-flow HTML/Mermaid"),
    ("mcp", "Serve the MCP JSON-RPC server"),
    ("confidence", "Show confidence stats for edges"),
    ("pr-dashboard", "Generate the PR dashboard HTML"),
    ("benchmark", "Run the token-reduction benchmark"),
    ("audit", "Show the security audit report"),
    ("install-hook", "Install the git post-commit/post-merge hooks"),
    ("uninstall-hook", "Remove the git post-commit/post-merge hooks"),
    ("query", "Search nodes matching a pattern (--query)"),
    ("path", "Path between two nodes (--path SOURCE TARGET)"),
    ("explain", "Describe a node and its connections (--explain NODE)"),
    ("remove-source", "Remove one source document's assertions (--remove-source KEY)"),
)

_DISPATCH: dict[str, Callable[[argparse.Namespace], None]] = {
    "serve": cmd_serve,
    "html": cmd_render,
    "update": cmd_update,
    "import-source": cmd_import_source,
    "watch": cmd_watch,
    "report": cmd_report,
    "ast": cmd_ast,
    "wiring": cmd_wiring,
    "deadcode": cmd_deadcode,
    "diff": cmd_diff,
    "communities": cmd_communities,
    "god-nodes": cmd_god_nodes,
    "call-flow": cmd_call_flow,
    "mcp": cmd_mcp,
    "confidence": cmd_confidence,
    "pr-dashboard": cmd_pr_dashboard,
    "benchmark": cmd_benchmark,
    "audit": cmd_audit,
    "install-hook": cmd_install_hook,
    "uninstall-hook": cmd_uninstall_hook,
    "query": cmd_query,
    "path": cmd_path,
    "explain": cmd_explain,
    "remove-source": cmd_remove_source,
}


def _normalise_ast_subdirs(parser: argparse.ArgumentParser, args: argparse.Namespace) -> None:
    """Flatten ``--ast-subdirs a,b`` and ``--ast-subdirs a b`` to one directory list.

    argparse keeps ``--ast-subdirs a,b`` as the single string ``"a,b"``, which no
    directory can ever equal, so the filter selected nothing and the run printed
    "0 nodes, 0 edges" at exit 0 (measured 2026-11-29 in investigator).
    """
    if args.ast_subdirs is None:
        return
    dirs = [part.strip() for token in args.ast_subdirs for part in token.split(",") if part.strip()]
    if not dirs:
        parser.error("--ast-subdirs needs at least one directory (comma- or space-separated)")
    args.ast_subdirs = dirs


def main(argv: list[str] | None = None) -> None:
    parser = _build_subcommand_parser()
    args = parser.parse_args(sys.argv[1:] if argv is None else argv)
    _normalise_ast_subdirs(parser, args)
    _DISPATCH[args.command](args)


def _hooks_path_from_config(repo_root: str) -> str | None:
    """``core.hooksPath`` for *repo_root* as an absolute path, or None when unset.

    A repo that tracks its hooks (e.g. ubuntu-console's ``tools/hooks/``) sets
    this, and git then ignores ``.git/hooks`` entirely — so installing a hook
    there writes one git never runs.
    """
    try:
        result = subprocess.run(
            ["git", "-C", repo_root, "config", "--get", "core.hooksPath"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
    except (OSError, subprocess.SubprocessError):
        logger.debug("core.hooksPath probe failed for %s", repo_root, exc_info=True)
        return None
    configured = result.stdout.strip()
    if not configured:
        return None
    if os.path.isabs(configured):
        return configured
    return os.path.join(repo_root, configured)


def _find_git_hooks_dir() -> str | None:
    """Locate the ACTIVE git hooks directory for the repository containing cwd.

    Honours ``core.hooksPath`` first and falls back to walking up for
    ``.git/hooks``; git uses the configured path and ignores ``.git/hooks`` when
    it is set.
    """
    cwd = os.getcwd()
    while cwd:
        gitdir = os.path.join(cwd, ".git")
        if os.path.isdir(gitdir):
            configured = _hooks_path_from_config(cwd)
            if configured:
                return configured
            return os.path.join(gitdir, "hooks")
        parent = os.path.dirname(cwd)
        if parent == cwd:
            break
        cwd = parent
    return None


if __name__ == "__main__":
    main()
