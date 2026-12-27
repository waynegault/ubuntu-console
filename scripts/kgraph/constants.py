"""Constants and import-time setup for the kgraph package."""

import json
import logging
import os
import re
import sys

logger = logging.getLogger(__name__)


def fold_text(text: str, *, allowed: str = r"a-z0-9\s-") -> str:
    """Lowercase, collapse whitespace, drop characters outside ``allowed``, trim edges.

    The mechanical half of every concept key in this package.  It lives in one
    place because three callers had three copies that differed only in the
    character class they kept, and a difference that is not stated is a
    difference nobody can review.
    """
    norm = re.sub(r"\s+", " ", str(text or "").strip().lower())
    norm = re.sub(rf"[^{allowed}]", " ", norm)
    return re.sub(r"\s+", " ", norm).strip(" .:-")


def normalize_canonical_name(text: str) -> str:
    """A display-safe canonical key: keeps ``. _ : -`` because a name may carry them."""
    return fold_text(text, allowed=r"a-z0-9\s._:-")


# The registries that ACTUALLY exist on this box (measured 2026-10-17, KG-SOURCE-001).  Two
# legacy candidates were removed because neither path has ever existed here —
# `~/.openclaw/memory-system/data/memory.db` and `~/.openclaw/memory/main.sqlite` — and a
# candidate that is never present is worse than a missing one: it makes "no memory DB found"
# read as a path bug instead of what it was (a starved store).  The two that remain both hold
# the real `memory_*` schema; `resolve_all_memory_db_paths()` returns whichever exist and
# `update.py` merges every one of them.
MEMORY_DB_CANDIDATES = [
    "~/memory/registry.sqlite",
    "~/.openclaw/workspace-rook/memory/registry.sqlite",
]

GRAPH_DB_DEFAULT = "~/.openclaw/kgraph.sqlite"
LIFE_ROOT_DEFAULT = "~/.openclaw/life"
CANONICAL_CONCEPTS_DEFAULT = "~/.openclaw/life/canonical-concepts.json"

# Annotated so the type is not inferred from the heterogeneous literal, which
# mypy widens to `dict[str, object]` and makes every element access un-iterable.
SAMPLE_GRAPH: dict[str, list[dict[str, object]]] = {
    "nodes": [
        {"id": 1, "label": "Cluster A"},
        {"id": 2, "label": "Cluster B"},
        {"id": 3, "label": "Item 1"},
        {"id": 4, "label": "Item 2"},
    ],
    "edges": [{"from": 1, "to": 3}, {"from": 1, "to": 4}, {"from": 2, "to": 4}],
}

# ── Concept classification data — ONE loader, ONE home ──────────────────────
# `config/concept-aliases.json` is the single source for every piece of concept
# classification.  This loader used to live in memory_import.py while models.py
# and projection.py each carried their OWN hardcoded subset, and the three had
# drifted: models.py held seven alias keys the JSON did not have at all, and
# projection.py applied a narrower set — so the same label could be classified
# differently depending on which module looked at it.  The seven keys were folded
# into the JSON on 2026-09-16 and every consumer now reads it from here
# (docs/inspection.md 11.14).  It lives in constants.py because that module
# imports nothing local, so no consumer can create an import cycle.
_CONCEPT_CONFIG_PATH = os.path.join(os.path.dirname(__file__), "..", "..", "config", "concept-aliases.json")


class ConceptConfigError(RuntimeError):
    """The concept classification config is missing or unusable.

    Raising is deliberate.  Returning an empty mapping disabled every filter
    (scaffolding labels, aliases, low-value concepts, agent roles) while the
    import continued, so the graph filled with noise and the only trace was a
    warning.  The classifier's own comment already says a warning nobody reads is
    the same as no warning; absence must stop the run.
    """


def load_concept_config() -> dict:
    """Load concept aliases and classification data from config/concept-aliases.json.

    Tries the package copy, the repo checkout's config/, then the installed
    prefix.  A file that parses but is not the expected mapping is refused for
    the same reason a missing one is.
    """
    candidates = (
        os.path.join(os.path.dirname(__file__), "config", "concept-aliases.json"),
        os.path.normpath(_CONCEPT_CONFIG_PATH),
        os.path.join(sys.prefix, "config", "concept-aliases.json"),
    )
    last_exc: Exception | None = None
    for path in candidates:
        try:
            with open(path, "r", encoding="utf-8") as fh:
                config = json.load(fh)
        except (OSError, json.JSONDecodeError) as exc:
            last_exc = exc
            continue
        if not isinstance(config, dict):
            last_exc = ValueError(f"{path} holds {type(config).__name__}, not an object")
            continue
        missing = [
            key
            for key in ("scaffolding_labels", "concept_aliases", "low_value_semantic_concepts", "stopwords")
            if not isinstance(config.get(key), (list, dict))
        ]
        if missing:
            last_exc = ValueError(f"{path} is missing {', '.join(missing)}")
            continue
        return config
    logger.error("concept config unavailable at %s: %s", " or ".join(candidates), last_exc)
    raise ConceptConfigError(f"concept config unusable ({last_exc}); tried {', '.join(candidates)}")


_concept_config = load_concept_config()
SCAFFOLDING_LABELS = frozenset(_concept_config.get("scaffolding_labels", []))
CONCEPT_ALIASES: dict[str, str] = _concept_config.get("concept_aliases", {})
LOW_VALUE_CONCEPTS = frozenset(_concept_config.get("low_value_semantic_concepts", []))
WRAPPER_TERMS = frozenset(_concept_config.get("canonical_wrapper_terms", []))
AGENT_ROLES: dict[str, str] = _concept_config.get("agent_roles", {})
STOPWORDS = frozenset(_concept_config.get("stopwords", []))

# ── Node/edge vocabulary — ONE declaration, ONE home ────────────────────────
# REF: "GraphRAG: A Practitioner's Guide to 6 Advanced Architectural Patterns"
#      (Partha Sarkar, TDS, 2026-09-20) — https://towardsdatascience.com/graphrag-a-practitioners-guide-to-6-advanced-architectural-patterns/
#
# The article's Challenge 2 discipline is "a minimal, rigid ontology ... version
# control and strict governance ... the LLM should be restricted from inventing
# new node labels on the fly".  The console had the algorithm and none of the
# governance: CURATED_EDGE_LABELS, AST_EDGE_LABELS and AST_NODE_TYPES lived in
# projection.py while label literals sat in memory_import.py, confidence.py and
# query.py, and nothing checked membership.  That is the same shape that already
# cost a real drift incident here — the concept-alias sets were duplicated across
# models.py, projection.py and memory_import.py and diverged by seven keys (see
# the loader note above; docs/inspection.md 11.14).
#
# Declared in constants.py for the same reason the alias loader is: this module
# imports nothing local, so no consumer can create an import cycle.  validate.py
# now checks membership against these sets, so a fourth consumer or a new
# extractor path cannot introduce a label that no other module understands and
# have the node silently drop out of derived views.
#
# Bump VOCABULARY_VERSION whenever a member is added or removed, and write it
# into the graph DB at build time, so a graph built under an older label set is
# identifiable rather than merely wrong.
#
# v1 -> v2 (2026-12-27): the four AST relation labels below (documents,
# registers, runs_script, inherits) were emitted from ast_extractor.py as string
# literals and matched by name in analysis.py/community.py/diff_report.py, but
# were never declared — so the declaration was not a truthful description of the
# store. Measured against the live store /home/wayne/.openclaw/kgraph.sqlite
# (69,734 edges, mtime 2026-12-27T02:21:32Z) by the graph-integrity weekly of
# 2026-12-27: documents 2,060, registers 1,382, runs_script 344, inherits 11 —
# 3,797 edges, 5.4% of the store, outside EDGE_LABELS v1.  Nothing was rejected
# (validate.py reports this as a WARNING by design), but a consumer trusting
# EDGE_LABELS silently missed those edges.  The literals are now named constants
# at both ends, which is the actual fix: the emitter vocabulary can no longer
# outgrow the declaration without an import that a reader can see.
#
# The same re-check found the NODE-type half of the same defect inside a
# minute: "docstring" (2,060x, ast_extractor.py) was emitted and consumed by
# name but absent from AST_NODE_TYPES.  Both members are declared here.
#
# v2 -> v3 (2026-12-27): the guard added in v2 opened ast_extractor.py by name, so
# a second emitter module was invisible to it.  memory_import.py is live
# (server.py imports load_from_memory_db) and emitted 8 members that EDGE_LABELS
# and NODE_TYPES did not declare: labels "claims", "contains chunk", "mentions"
# and node types "belief", "claim", "entity", "open_loop", "synthesis".  Measured
# 2026-12-27 against /home/wayne/.openclaw/kgraph.sqlite (21,270 nodes, 69,756
# edges): 0 rows for all eight, so this was latent, not live drift — but one
# literal added there would have reproduced the 3,797-edge finding with all five
# guards green.  The eight are declared here as named constants and the emit
# sites use them; the guards now derive the emit-site file set from
# scripts/kgraph/*.py (minus this module) and read it with an AST walk, so
# "label=..." and {"label": name} are visible too.
VOCABULARY_VERSION = "3"

# Lineage stamp (GRAPHRAG-ARCH-007).  Written into the graph DB at build time
# alongside every node/edge's ``sources`` list, so a graph whose elements predate
# the field is identifiable rather than merely lineage-less.  Same shape and same
# reason as VOCABULARY_VERSION above: a reader can tell an old graph from a
# current one instead of silently reading an empty source list as "no sources".
SOURCES_VERSION = "1"

# Community-digest stamp (GRAPHRAG-ARCH-006).  Stamped with the cached
# per-community report so a digest written by a future, differently-shaped digest
# is not read as if it were current.
COMMUNITY_DIGEST_VERSION = "1"

CURATED_EDGE_LABELS = frozenset(
    {
        "covers topic",
        "mentions actor",
        "authored by",
        "references file",
        "file mentions actor",
        "file authored by",
        "has project",
        "has decision",
        "has issue",
        "has outcome",
    }
)

AST_EDGE_DEFINES = "defines"
AST_EDGE_CALLS = "calls"
AST_EDGE_IMPORTS = "imports"
AST_EDGE_RESOLVES_TO = "resolves_to"
# Emitted by ast_extractor.py and matched by name in analysis.py, community.py
# and diff_report.py.  Declared here from v2 (see the VOCABULARY_VERSION note):
# they were literals at both ends, so the set could not tell a reader that these
# relations existed at all.
AST_EDGE_DOCUMENTS = "documents"
AST_EDGE_REGISTERS = "registers"
AST_EDGE_RUNS_SCRIPT = "runs_script"
AST_EDGE_INHERITS = "inherits"
#
# The node type emitted by _add_docstring_edge(), declared from v2 for the same
# reason as the four edge labels above and found by the same re-check: the live
# store carried 2,060 docstring nodes that AST_NODE_TYPES v1 did not list, so
# validate.py reported every one as an undeclared type and no projection or
# confidence rule could match them.  The literal at the emitter and the two
# comparisons in analysis.py are now this name, so the node vocabulary cannot
# outgrow the declaration without an import a reader can see.
AST_NODE_DOCSTRING = "docstring"
AST_NODE_TYPES = frozenset({"function", "class", "call", "module", "variable", AST_NODE_DOCSTRING})
AST_EDGE_LABELS = frozenset(
    {
        AST_EDGE_DEFINES,
        AST_EDGE_CALLS,
        AST_EDGE_IMPORTS,
        AST_EDGE_RESOLVES_TO,
        AST_EDGE_DOCUMENTS,
        AST_EDGE_REGISTERS,
        AST_EDGE_RUNS_SCRIPT,
        AST_EDGE_INHERITS,
    }
)

# The canonical project/decision/issue relation labels.  projection.py declared
# this set and confidence.py carried a byte-identical private copy
# (_CANONICAL_RELATION_LABELS), so a change to one would have silently
# reclassified edges in the other.  Declared here once, imported by both.
CANONICAL_RELATION_LABELS = frozenset(
    {
        "project decision",
        "project issue",
        "project outcome",
        "project topic",
        "project owner",
        "decision addresses issue",
        "decision drives outcome",
        "issue affects outcome",
        "topic decision",
        "topic issue",
        "topic outcome",
        "actor decision",
        "actor issue",
        "actor outcome",
    }
)

# Labels that emitters write as literals, named so a consumer imports the name
# instead of retyping the string.  Reading the emitters found two members the
# first version of this set had missed — "related concept" (memory_import.py:472)
# and the node type "summary" (memory_import.py:698) — which is exactly the drift
# this declaration exists to make visible: validate.py now reports an undeclared
# label instead of letting it pass unnoticed.
# Emitted by memory_import.py from the memory registry.  Inline literals until v3;
# see the VOCABULARY_VERSION note for the measurement and why they are declared
# rather than removed.  Named constants so the emitter and the declaration cannot
# drift apart without an import a reader can see (same shape as AST_EDGE_* above).
MEMORY_EDGE_CLAIMS = "claims"
MEMORY_EDGE_MENTIONS = "mentions"
MEMORY_EDGE_CONTAINS_CHUNK = "contains chunk"
MEMORY_NODE_ENTITY = "entity"
MEMORY_NODE_CLAIM = "claim"
MEMORY_NODE_BELIEF = "belief"
MEMORY_NODE_OPEN_LOOP = "open_loop"
MEMORY_NODE_SYNTHESIS = "synthesis"
MEMORY_EDGE_LABELS = frozenset({MEMORY_EDGE_CLAIMS, MEMORY_EDGE_MENTIONS, MEMORY_EDGE_CONTAINS_CHUNK})
MEMORY_NODE_TYPES = frozenset(
    {
        MEMORY_NODE_ENTITY,
        MEMORY_NODE_CLAIM,
        MEMORY_NODE_BELIEF,
        MEMORY_NODE_OPEN_LOOP,
        MEMORY_NODE_SYNTHESIS,
    }
)

SEMANTIC_SUMMARY_LABEL = "semantic summary"
SEMANTIC_RELATED_LABEL = "semantic related"
RELATED_CONCEPT_LABEL = "related concept"
MENTIONS_ACTOR_LABEL = "mentions actor"

# Node types seen in the projected graph: the curated memory-derived set, the
# AST set, and "unknown" — which models.py assigns by default, so it is a
# member rather than a finding (a node with no type is worth seeing, but it is
# expected, and flagging every one would bury the labels that are not).
NODE_TYPES = (
    frozenset(
        {
            "actor",
            "chunk",
            "decision",
            "file",
            "issue",
            "memory",
            "organization",
            "outcome",
            "person",
            "place",
            "project",
            "summary",
            "topic",
            "unknown",
        }
    )
    | AST_NODE_TYPES
    | MEMORY_NODE_TYPES
)

# Labels that are families rather than fixed strings, e.g. "summarizes <topic>".
# Kept separate from EDGE_LABELS because a prefix cannot be a set member, but it
# still has to be declared or every summarises-edge reads as unknown.
EDGE_LABEL_PREFIXES = ("summarizes ",)

# Everything an edge label may be: the curated set, the AST set, and the
# semantic/derived labels the emitters and confidence rules match by name.
EDGE_LABELS = frozenset(
    (
        CURATED_EDGE_LABELS
        | AST_EDGE_LABELS
        | MEMORY_EDGE_LABELS
        | {
            SEMANTIC_SUMMARY_LABEL,
            SEMANTIC_RELATED_LABEL,
            RELATED_CONCEPT_LABEL,
            MENTIONS_ACTOR_LABEL,
        }
    )
)


def is_summary_edge_label(label: str) -> bool:
    """True for the summary-edge family: the fixed label or any "summarizes *".

    projection.py and confidence.py each carried this test separately, which is
    the shape that drifted before. One predicate, one place: if the family ever
    changes, both consumers change with it.
    """
    return label == SEMANTIC_SUMMARY_LABEL or label.startswith(EDGE_LABEL_PREFIXES)
