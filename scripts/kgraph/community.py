"""Community detection and clustering for kgraph using Leiden / greedy modularity.

Detects semantic communities (clusters) in a node graph, computes
centrality scores, and identifies 'god nodes' — highly central
concepts that bridge otherwise disconnected groups.

Also writes the per-community digest: the article's "community reports" —
a cached, deterministic summary of each community (central nodes, bridging
god nodes, boundary edges) that a global "what are the main themes" question
can be answered from without re-running detection.

REF: "GraphRAG: A Practitioner's Guide to 6 Advanced Architectural Patterns"
     (Partha Sarkar, TDS, 2026-09-20) — https://towardsdatascience.com/graphrag-a-practitioners-guide-to-6-advanced-architectural-patterns/
The article's Microsoft-GraphRAG section: hierarchical community detection plus
LLM-generated community reports, then a GLOBAL SEARCH map-reduce over those
reports to answer "what are the main themes in this dataset?"; community reports
"are especially important for global reasoning".  The membership and centrality
half is deterministic and local, so it is built here; no LLM call is needed to
produce the digest, and none is made at query time.

Uses networkx as the graph engine under the hood.  Accepts ``Graph``
models or legacy dicts.
"""

from __future__ import annotations

import importlib
import logging
import time
import warnings
from pathlib import Path
from typing import Any

from .constants import COMMUNITY_DIGEST_VERSION, AST_EDGE_DEFINES, AST_EDGE_REGISTERS
from .models import CommunityBoundaryEdge, CommunityRecord, Graph, as_graph

logger = logging.getLogger(__name__)

# networkx is an optional dependency with no type stubs: pre-declare the
# names as Any so the fallback path needs no `type: ignore` comments and both
# mypy and pyright stay happy.
nx: Any
greedy_modularity_communities: Any
louvain_communities: Any
try:
    nx = importlib.import_module("networkx")
    _community_mod = importlib.import_module("networkx.algorithms.community")
    greedy_modularity_communities = _community_mod.greedy_modularity_communities
    louvain_communities = _community_mod.louvain_communities
    _NX_AVAILABLE = True
except ImportError as exc:
    _NX_AVAILABLE = False
    logger.warning(
        "networkx is unavailable (%s) — community detection and centrality "
        "will return the graph unchanged / an empty mapping",
        exc,
    )

# Method names accepted by detect_communities.  "leiden_like" is the historic
# default name; there is no Leiden implementation here, and it used to fall
# through to greedy modularity — measured on this repo's symbol projection
# (6,360 nodes / 32,007 edges, 2026-12-19) greedy took ~92 s for modularity
# 0.593 while Louvain took ~0.9 s for 0.645.  The alias now maps to Louvain,
# the algorithm actually run, and meta.community_method records that name.
_METHOD_ALIASES = {"leiden_like": "louvain", "louvain": "louvain", "greedy": "greedy"}


def communities_available() -> bool:
    return _NX_AVAILABLE


def _build_nx_graph(graph: Graph) -> Any:
    """Build a networkx Graph from a kgraph Graph model."""
    G = nx.Graph()
    for n in graph.nodes:
        G.add_node(n.id)
    for e in graph.edges:
        if G.has_node(e.source) and G.has_node(e.target):
            # REF: "GraphRAG with TypeSafe Jev: A System One Approach to Scalable
            # Knowledge Graphs" (Partha Sarkar, TDS, 2026-09-27) —
            # https://towardsdatascience.com/graphrag-with-typesafe-jev-a-system-one-approach-to-scalable-knowledge-graphs/
            # Relationship strength comes from `semantic_score`, the package's
            # single continuous strength vocabulary (constants.py).  An edge with
            # no score is strength 1.0: an AST `defines`/`calls` edge is asserted,
            # not weak, and scoring it below a semantic edge would cluster
            # structure differently from meaning.  The former `GraphEdge.weight`
            # field was removed (GRAPHRAG-JEV-005) — it shadowed this same
            # meaning and had no other reader, and its 1.0 default meant the old
            # fallback could only ever be the constant this line now states.
            strength = e.semantic_score if e.semantic_score is not None else 1.0
            # `strength` is a similarity (higher = stronger tie) and is
            # used as tie-strength by Louvain/eigenvector. networkx shortest-path
            # algorithms instead treat a `weight` attribute as a *distance*, so
            # store an explicit `distance` (stronger = shorter) and use that for
            # betweenness; otherwise a strong-linked hub is scored as a weak
            # bridge.
            G.add_edge(e.source, e.target, weight=strength, distance=1.0 / max(float(strength), 1e-9))
    return G


def _is_test_file_path(rel_path: str) -> bool:
    """A path that is test code: under tests/, named test_*, or a .bats suite."""
    path = Path(rel_path)
    return "tests" in path.parts or path.name.startswith("test_") or path.suffix == ".bats"


def _build_symbol_nx_graph(
    graph: Graph, *, include_files: bool = False, exclude_tests: bool = False, files_only: bool = False
) -> Any:
    """A symbol graph with CALLS projected through the call nodes.

    WHY (2026-11-28).  The full graph's most central nodes were unresolved EXTERNAL
    call names — `get` 459, `main` 329, `len`, `join`, `str`, `printf`, `dirname` — and
    the top three of 121 communities held 7,694 of 9,636 nodes.  A call node with no
    definition is a hub that bridges everything, so both rankings described the
    extractor's unresolved names rather than the code's architecture.

    Projection: for every call node, each caller is joined directly to the call's
    resolved function/class.  Call, docstring and module nodes are not vertices here;
    nothing is lost from the full graph, only from this view.

    ``files_only`` collapses both ends to the file that owns the symbol, which is the
    view ``find_god_nodes`` ranks: a file is an unambiguous vertex, while a bare
    function name can still be a common method name (`split`, `get`) that resolution
    cannot attribute with certainty.  ``exclude_tests`` drops test files from the file
    set, so the ranking describes the production modules.
    """
    types = {n.id: n.type for n in graph.nodes}
    owner_file: dict[str, str] = {}
    for e in graph.edges:
        if e.label == "defines" and types.get(e.source) == "file":
            owner_file[e.target] = e.source

    G = nx.Graph()
    allowed: set[str] = set()
    for n in graph.nodes:
        if files_only:
            if n.type == "file" and not (exclude_tests and _is_test_file_path(n.rel_path or n.path)):
                allowed.add(n.id)
        elif n.type in ("function", "class"):
            allowed.add(n.id)
        elif include_files and n.type == "file":
            if exclude_tests and _is_test_file_path(n.rel_path or n.path):
                continue
            allowed.add(n.id)
    G.add_nodes_from(allowed)

    callers: dict[str, set[str]] = {}
    callees: dict[str, set[str]] = {}
    for e in graph.edges:
        if e.label != "calls":
            continue
        if types.get(e.target) == "call":
            callers.setdefault(e.target, set()).add(e.source)
        if types.get(e.source) == "call" and types.get(e.target) in ("function", "class"):
            callees.setdefault(e.source, set()).add(e.target)
    for call_id, caller_ids in callers.items():
        targets = callees.get(call_id, ())
        for source in caller_ids:
            src = owner_file.get(source, source) if files_only else source
            if src not in allowed:
                continue
            for target in targets:
                dst = owner_file.get(target, target) if files_only else target
                if dst in allowed and src != dst:
                    G.add_edge(src, dst, weight=1.0, distance=1.0)

    # Registration and containment are real ties between a file and its symbols.
    if not files_only:
        for e in graph.edges:
            if e.label == AST_EDGE_REGISTERS and e.source in allowed and e.target in allowed:
                G.add_edge(e.source, e.target, weight=1.0, distance=1.0)
            elif e.label == AST_EDGE_DEFINES and e.source in allowed and e.target in allowed:
                G.add_edge(e.source, e.target, weight=1.0, distance=1.0)
    return G


def detect_communities(graph: Graph | dict, method: str = "leiden_like", **kwargs) -> Graph:
    """Detect communities in a graph.

    Args:
        graph: Graph model or dict.
        method: 'louvain' or 'greedy' (greedy modularity).
        min_community_size: drop communities below this size.

    Returns:
        Updated Graph with meta.communities populated.
    """
    graph = as_graph(graph)

    if not _NX_AVAILABLE:
        logger.debug("community detection skipped: networkx unavailable")
        return graph

    min_community_size = kwargs.get("min_community_size", 2)
    # Default is the SYMBOL projection, so a call-name hub cannot bridge every
    # community.  Pass `symbol_projection=False` to cluster the raw node set.
    symbol_projection = kwargs.get("symbol_projection", True)
    G = _build_symbol_nx_graph(graph, include_files=True) if symbol_projection else _build_nx_graph(graph)
    if symbol_projection and G.number_of_nodes() < 3:
        # A typed fixture (or a memory-only graph) has no function/class nodes to
        # project through; clustering the raw node set is the only answer, and it is
        # still better than reporting "no communities".
        logger.debug("symbol projection has %d node(s); clustering the full graph", G.number_of_nodes())
        G = _build_nx_graph(graph)

    if G.number_of_nodes() < 3 or G.number_of_edges() < 2:
        logger.debug(
            "community detection skipped: graph has %d nodes / %d edges", G.number_of_nodes(), G.number_of_edges()
        )
        return graph

    node_labels = {n.id: ((n.rel_path or n.label) if n.type == "file" else (n.label or n.id)) for n in graph.nodes}

    if method not in _METHOD_ALIASES:
        raise ValueError(f"unknown community method {method!r}; expected one of {sorted(_METHOD_ALIASES)}")
    effective_method = _METHOD_ALIASES[method]

    started = time.monotonic()
    try:
        if effective_method == "louvain":
            comms = list(louvain_communities(G, weight="weight", seed=42))
        else:
            comms = list(greedy_modularity_communities(G, weight="weight"))
    except (ValueError, ZeroDivisionError) as exc:
        logger.warning("Community detection failed, returning unclustered graph: %s", exc)
        return graph
    elapsed = time.monotonic() - started
    logger.info(
        "Community detection (%s) on %d nodes, %d edges: %.1fs",
        effective_method,
        G.number_of_nodes(),
        G.number_of_edges(),
        elapsed,
    )

    graph.meta.community_method = effective_method
    community_list: list[CommunityRecord] = []
    for idx, members in enumerate(comms):
        if len(members) < min_community_size:
            continue
        mlist = sorted(members)
        labels = [str(node_labels.get(m, m) or m) for m in mlist[:3]]
        label = " · ".join(labels) if len(labels) >= 2 else (labels[0] if labels else f"community_{idx}")
        if len(mlist) > 3:
            label += f" (+{len(mlist) - 3})"
        community_list.append(
            {
                "id": f"community_{idx}",
                "label": label[:80],
                "members": mlist,
                "size": len(mlist),
            }
        )

    if community_list:
        graph.meta.communities = community_list

    return graph


def _eigenvector_centrality(G: Any) -> tuple[dict[str, float], list[set]]:
    """Eigenvector centrality per connected component, plus the components.

    A disconnected graph has no single dominant eigenvector, so calling
    ``eigenvector_centrality_numpy`` on the whole graph is guaranteed to raise
    ``AmbiguousSolution`` — and this graph is disconnected BY CONSTRUCTION:
    the file projection joins files only through resolved calls, so the shell
    files (157) and the Python files (118) form separate components with 21
    isolates (measured 2026-12-19).  That is expected structure, not missing
    edges and not a failure, so it must not warn on every update.  Each
    nontrivial component is scored on its own dominant-eigenvector scale
    (numpy/scipy when available, power iteration otherwise); isolated nodes
    stay at 0.0.  A warning is logged only when a component genuinely cannot
    be scored by either method.
    """
    components = [set(c) for c in nx.connected_components(G)]
    eigenvector: dict[str, float] = {}
    for component in components:
        if len(component) < 2:
            continue
        subgraph = G.subgraph(component)
        # Capture — and log — any warnings numpy emits for ill-conditioned
        # components rather than hiding them behind a blanket filter.
        with warnings.catch_warnings(record=True) as caught:
            warnings.simplefilter("always")
            try:
                if len(component) == 2:
                    # scipy eigs cannot run at k >= N-1 (N=2): it warns, then
                    # raises TypeError.  Power iteration is exact here.
                    raise TypeError("two-node component: power iteration is exact")
                ev = nx.eigenvector_centrality_numpy(subgraph, weight="weight")
            except (
                ImportError,
                nx.AmbiguousSolution,
                ValueError,
                TypeError,
                ZeroDivisionError,
                ArithmeticError,
            ) as exc:
                # ImportError: no numpy/scipy in this environment.  The rest:
                # this component defeated the eigensolver.  Power iteration is
                # the answer either way; a missing optional accelerator must
                # not kill the whole update.
                logger.debug(
                    "eigenvector_centrality_numpy unavailable for component of %d nodes (%s); using power iteration",
                    len(component),
                    exc,
                )
                try:
                    ev = nx.eigenvector_centrality(subgraph, max_iter=200, weight="weight")
                except (
                    nx.PowerIterationFailedConvergence,
                    ValueError,
                    TypeError,
                    ZeroDivisionError,
                    ArithmeticError,
                ) as exc2:
                    logger.warning(
                        "Eigenvector centrality failed for component of %d nodes: %s",
                        len(component),
                        exc2,
                    )
                    continue
        for warning in caught:
            logger.warning(
                "eigenvector_centrality_numpy warning at %s:%s: %s",
                warning.filename,
                warning.lineno,
                warning.message,
            )
        eigenvector.update(ev)
    return eigenvector, components


def compute_centrality(graph: Graph | dict, *, symbol_only: bool = False) -> dict:
    """Compute degree, betweenness, and eigenvector centrality.

    ``symbol_only=True`` ranks the SYMBOL projection (functions and classes, with
    calls projected through the call nodes) and is what ``find_god_nodes`` uses by
    default.  The full graph's top nodes are unresolved external call names, which
    describe the extractor's gaps rather than the code.

    Returns a dict mapping node_id -> {degree, betweenness, eigenvector, label}.
    """
    graph = as_graph(graph)

    if not _NX_AVAILABLE:
        logger.debug("centrality skipped: networkx unavailable")
        return {}

    G = (
        _build_symbol_nx_graph(graph, include_files=True, exclude_tests=True, files_only=True)
        if symbol_only
        else _build_nx_graph(graph)
    )
    if symbol_only and G.number_of_nodes() < 3:
        logger.debug("symbol projection has %d node(s); using the full graph for centrality", G.number_of_nodes())
        G = _build_nx_graph(graph)
    if G.number_of_nodes() < 2:
        logger.debug("centrality skipped: graph has %d node(s)", G.number_of_nodes())
        return {}

    node_labels = {n.id: ((n.rel_path or n.label) if n.type == "file" else (n.label or n.id)) for n in graph.nodes}
    result: dict[str, dict] = {}

    degree = dict(G.degree())
    try:
        betweenness = nx.betweenness_centrality(G, weight="distance", k=min(200, G.number_of_nodes()))
    except (ValueError, ZeroDivisionError) as exc:
        logger.warning("Betweenness centrality computation failed: %s", exc)
        betweenness = {}

    eigenvector, components = _eigenvector_centrality(G)
    if symbol_only:
        # Eigenvector centrality is normalised PER COMPONENT, so a small island's
        # centre scores ~0.7 and outranks a real hub (measured 2026-11-28:
        # `_main_with`, degree 6, ranked first).  Scale each component by its share of
        # the largest one, so a 7-node island contributes sqrt(7/N) of its score.
        largest = max((len(c) for c in components), default=1)
        for component in components:
            factor = (len(component) / largest) ** 0.5
            for nid in component:
                eigenvector[nid] = eigenvector.get(nid, 0.0) * factor

    for nid in G.nodes():
        result[nid] = {
            "id": nid,
            "label": node_labels.get(nid, nid),
            "degree": degree.get(nid, 0),
            "betweenness": round(betweenness.get(nid, 0.0), 4),
            "eigenvector": round(eigenvector.get(nid, 0.0), 4),
        }

    return result


def _rank_nodes(centralities: dict) -> list[dict]:
    """Rank nodes by the composite centrality score, highest first.

    One definition of the composite formula: ``find_god_nodes`` and
    ``digest_communities`` both rank with it, and the digest reuses a single
    ``compute_centrality`` pass rather than running betweenness twice.
    """
    scored = []
    for nid, data in centralities.items():
        degree_norm = min(1.0, data["degree"] / 20.0)
        # NB: btw_norm/eig_norm are unbounded multipliers, so composite_score
        # is a relative ranking value, not a normalised 0–1 metric — even
        # though the report prints it with 3 decimals.
        btw_norm = data["betweenness"] * 5.0
        eig_norm = data["eigenvector"] * 3.0
        composite = round((degree_norm * 0.3 + btw_norm * 0.4 + eig_norm * 0.3), 4)
        scored.append(
            {
                "id": nid,
                "label": data["label"],
                "composite_score": composite,
                "degree": data["degree"],
                "betweenness": data["betweenness"],
                "eigenvector": data["eigenvector"],
            }
        )

    # id as the tie-break, so two runs on the same graph order identically.
    scored.sort(key=lambda x: (-x["composite_score"], x["id"]))
    return scored


def find_god_nodes(
    graph: Graph | dict, top_n: int = 10, *, symbol_only: bool = True, centralities: dict | None = None
) -> list[dict]:
    """Identify 'god nodes' — the most central, highly-connected nodes.

    Combines degree, betweenness, and eigenvector centrality into a
    composite score.  Returns sorted list with scores.

    ``symbol_only`` defaults True: it ranks PRODUCTION MODULES (files), the one
    unambiguous vertex, rather than bare function names — on the full graph the top
    nodes were unresolved external call names (`get`, `len`, `printf`), and on a
    function projection a common method name (`split`, `get`) still collects false
    callers that resolution cannot attribute with certainty.
    """
    if centralities is None:
        centralities = compute_centrality(graph, symbol_only=symbol_only)
    if not centralities:
        return []
    ranked = _rank_nodes(centralities)
    if symbol_only:
        # A degree-1 node in a two-node component scores eigenvector 0.707 and would
        # top the list on that alone (measured 2026-11-28: `_Output`, `read_holder`).
        # "Most central" must at least have two neighbours.
        ranked = [entry for entry in ranked if entry["degree"] >= 2]
    return ranked[:top_n]


# ── Community digest (the article's community report) ──────────────────

DEFAULT_CENTRAL_NODES = 3
DEFAULT_BOUNDARY_EDGES = 5


def digest_communities(
    graph: Graph | dict, central_nodes: int = DEFAULT_CENTRAL_NODES, boundary_edges: int = DEFAULT_BOUNDARY_EDGES
) -> Graph:
    """Write a short, deterministic community report onto each community.

    REF: "GraphRAG: A Practitioner's Guide to 6 Advanced Architectural
    Patterns" (Partha Sarkar, TDS, 2026-09-20) — the article's community reports
    "are especially important for global reasoning".

    Adds, per ``graph.meta.communities`` entry (in place):

    ``central_nodes``
        the community's ``central_nodes`` most central members, by the same
        composite score ``find_god_nodes`` ranks with, each with its label.
    ``god_nodes``
        the members that are also global god nodes — the bridging concepts.
    ``boundary_edges``
        up to ``boundary_edges`` edges with exactly one endpoint inside the
        community (its interface to the rest of the graph), with ``direction``
        ``"out"``/``"in"``, plus ``boundary_edge_count`` for the true total.
    ``digest_version``
        :data:`~kgraph.constants.COMMUNITY_DIGEST_VERSION`, so a stored digest
        written to an older shape is identifiable.

    Deterministic and local: membership comes from ``detect_communities``,
    centrality from ``compute_centrality``, and the ordering is fixed by
    (score desc, id asc) / (source, target, label).  Nothing here calls an LLM
    and nothing here is recomputed per query — the update path stores the
    result with the graph.

    A graph with no detected communities is returned unchanged.
    """
    graph = as_graph(graph)

    if not graph.meta.communities:
        return graph

    centralities = compute_centrality(graph, symbol_only=True)
    if not centralities:
        # networkx unavailable, or fewer than two nodes: membership may still
        # exist (it was cached with the graph), but the digest fields cannot be
        # derived, so leave the records as they are rather than writing empty
        # lists that read like "no central nodes".
        logger.info("No centrality available — community digest fields left unset")
        return graph

    ranked = _rank_nodes(centralities)
    god_ids = {entry["id"] for entry in ranked[:10]}
    rank_by_id = {entry["id"]: entry for entry in ranked}

    # Boundary edges in ONE pass over the edge list: an edge is a boundary
    # edge of exactly the communities containing one endpoint but not the
    # other (the symmetric difference of the endpoints' memberships).  The
    # former per-community rescan was O(communities x edges) — 46 x 64k on
    # this repo — for the same result.
    membership: dict[str, set[int]] = {}
    for idx, community in enumerate(graph.meta.communities):
        for member in community.get("members") or []:
            membership.setdefault(str(member), set()).add(idx)
    boundaries: list[list[CommunityBoundaryEdge]] = [[] for _ in graph.meta.communities]
    for e in graph.edges:
        for idx in membership.get(e.source, set()) ^ membership.get(e.target, set()):
            boundaries[idx].append(
                {
                    "source": e.source,
                    "target": e.target,
                    "label": e.label,
                    "direction": "out" if idx in membership.get(e.source, set()) else "in",
                }
            )

    for idx, community in enumerate(graph.meta.communities):
        members = [str(m) for m in (community.get("members") or [])]
        picks = [rank_by_id[m] for m in members if m in rank_by_id]
        picks.sort(key=lambda r: (-r["composite_score"], r["id"]))
        community["central_nodes"] = [
            {"id": r["id"], "label": r["label"], "composite_score": r["composite_score"]} for r in picks[:central_nodes]
        ]
        community["god_nodes"] = [{"id": r["id"], "label": r["label"]} for r in picks if r["id"] in god_ids]
        boundary = sorted(boundaries[idx], key=lambda b: (b["source"], b["target"], b["label"]))
        community["boundary_edge_count"] = len(boundary)
        community["boundary_edges"] = boundary[:boundary_edges]
        community["digest_version"] = COMMUNITY_DIGEST_VERSION

    return graph


def community_for_node(graph: Graph | dict, node_id: str) -> CommunityRecord | None:
    """The community record containing *node_id*, or None when it is unclustered."""
    graph = as_graph(graph)
    for community in graph.meta.communities:
        if node_id in (community.get("members") or []):
            return community
    return None


def community_view(graph: Graph | dict, community_id: str = "") -> dict:
    """Read-only answer to "what are the main themes" from the community digest.

    REF: "GraphRAG: A Practitioner's Guide to 6 Advanced Architectural
    Patterns" (Partha Sarkar, TDS, 2026-09-20) — the global-search side of the
    article, scoped to what the structure already holds: this is a READ over the
    cached digest, not an LLM map-reduce (the article itself calls full global
    search "not a universal solution").

    With *community_id* empty, returns the digest's own summary list — one entry
    per community, small enough to put in a prompt.  With an id, returns that
    community's full record (members, central nodes, god/bridging nodes, boundary
    edges).  ``source`` names where the membership came from: ``"digest"`` when
    it was cached with the graph, ``"computed"`` when this call had to detect it.
    """
    graph = as_graph(graph)

    source = "digest"
    if not graph.meta.communities:
        # A graph saved before the digest existed, or one passed in as a plain
        # JSON file: compute membership so the tool still answers, and say so.
        source = "computed"
        graph = detect_communities(graph)

    records = graph.meta.communities
    if community_id:
        for community in records:
            if str(community.get("id")) == community_id:
                return {"source": source, "community": community}
        return {
            "source": source,
            "error": f'Community "{community_id}" not found',
            "community_ids": [str(c.get("id")) for c in records],
        }

    return {
        "source": source,
        "method": graph.meta.community_method,
        "count": len(records),
        "communities": [
            {
                "id": str(c.get("id")),
                "label": c.get("label", ""),
                "size": c.get("size", len(c.get("members") or [])),
                "central_nodes": c.get("central_nodes", []),
                "god_nodes": c.get("god_nodes", []),
                "boundary_edge_count": c.get("boundary_edge_count", 0),
            }
            for c in records
        ],
    }
