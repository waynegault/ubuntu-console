#!/usr/bin/env python3
"""One selection artefact: throughput, contract failures and correctness TOGETHER.

The console measures the three dimensions in three places — `tools/llm_benchmark.py`
(TTFT, decode/prefill rates), `tools/llm_task_quality.py` (response contract, typed
codes) and `tools/llm_outcome_cases.py` (right answers).  Each says something the
others do not, and none of them says "this model is the best one to use".  A reader
had to hold three outputs in their head and reconcile them, which is how a fast
model with wrong answers keeps winning: the number that would have disqualified it
never appeared on the same page as the number that qualified it.

This tool is that page.  It joins the registry's certified figures to whatever
measured outcomes exist and prints ONE table, then states what it could not cover.

It cannot invent a dimension.  A model with no correctness observation is printed
with `quality = no observation` and is listed again under "coverage", and if NO
model has one the report says in the header that the selection is quality-blind —
recording the trade-off instead of leaving it as an unstated default.

# REF: "Jev Your Engines: Seven Open Decision Models vs. a Generative LLM"
# (Lambert Leong, TDS, 2026-10-15) —
# https://towardsdatascience.com/jev-your-engines-seven-open-decision-models-vs-a-generative-llm/
# The article's recipe for a comparison: "Give them the same requests and menus.
# Measure correct routes, invalid outputs, latency and abstentions together."  The
# load-bearing word is TOGETHER — a comparison that reports throughput in one tool and
# a format check in another has not measured the thing the choice turns on.  It also
# separates DOCUMENTED capability from a MEASURED number; every column below is a
# number read from a file, and an absent one is printed as absent.

Usage:
    python tools/llm_selection_report.py                       # markdown to stdout
    python tools/llm_selection_report.py --json
    python tools/llm_selection_report.py --recommended 7 \
        --outcomes ~/.llm/outcomes/latest.json --out ~/.llm/selection.md
    python tools/llm_selection_report.py --evals ~/.llm/evals/latest
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from dataclasses import dataclass, field
from typing import Any

from tools.fsutil import atomic_write_text

# Registry columns (schema v6 + the 2b measurement columns), 1-based as documented
# in docs/llm.md.  Named here rather than used as bare indexes so a schema move
# breaks one line instead of every reader.
COL_NUM = 0
COL_NAME = 1
COL_FILE = 2
COL_SIZE = 3
COL_ARCH = 5
COL_BACKEND = 14
COL_TPS = 17
COL_WORKLOAD = 33
COL_TTFT = 34
COL_MEAS_STATE = 44
REGISTRY_COLUMNS = 45

# Outcomes, in the order a reader should care about them.
OUTCOME_COLUMNS = ("correct", "incorrect", "abstain", "invalid")


def _norm_key(text: str) -> str:
    """Normalise a model identifier to a join key: basename, no .gguf, casefolded."""
    base = os.path.basename(text.strip()).casefold()
    return base[:-5] if base.endswith(".gguf") else base


def _safe_file_key(text: str) -> str:
    """Normalise a model path/file using the bash safe-file transform."""
    folded = re.sub(r"[^A-Za-z0-9._-]", "_", text.strip()).casefold()
    return folded[:-5] if folded.endswith(".gguf") else folded


@dataclass
class RegistryRow:
    """One model's certified figures, as the registry recorded them."""

    num: str
    name: str
    size_gb: str
    tps: str
    workload: str
    ttft_ms: str
    meas_state: str
    file: str = ""
    arch: str = ""
    backend: str = ""

    @property
    def is_image(self) -> bool:
        """A diffusion image creator (ComfyUI lane), not a llama row."""
        if self.backend.strip().casefold() == "comfyui":
            return True
        if self.arch.strip().casefold() in {
            "qwen_image",
            "qwen-image",
            "flux",
            "sdxl",
            "stable-diffusion",
            "sd3",
            "z_image",
        }:
            return True
        hay = f"{self.name} {self.file}".casefold()
        return any(
            hint in hay
            for hint in (
                "qwen-image",
                "stable-diffusion",
                "sdxl",
                "flux",
                "text-to-image",
                "image-gen",
                "z-image",
                "hunyuan-image",
            )
        )

    @property
    def key(self) -> str:
        """Join key from the display name."""
        return _norm_key(self.name)

    @property
    def file_key(self) -> str:
        """Join key from the artifact FILENAME, which is what a server reports."""
        return _norm_key(self.file) if self.file.strip() else ""

    @property
    def safe_file_key(self) -> str:
        """Join key from the registry file path with non-[A-Za-z0-9._-] folded to '_'."""
        return _safe_file_key(self.file) if self.file.strip() else ""

    def matches(self, key: str) -> bool:
        """True when `key` names this model by display name OR by artifact filename.

        Both are needed: the registry calls model #12 "Nexus Legal" but launches
        `Nexus-Legal-Q4_K_M.gguf`, and the server reports whichever one it was told
        to.  Matching only one of them would silently drop a measured model from the
        report, which reads exactly like "no observation".
        """
        return key in {self.key, self.file_key, self.safe_file_key} - {""}

    @property
    def certified(self) -> bool:
        return self.meas_state.strip().casefold() == "certified"

    @property
    def tps_number(self) -> float | None:
        raw = self.tps.strip().split()
        if not raw:
            return None
        try:
            return float(raw[0])
        except ValueError:
            return None


@dataclass
class Dimension:
    """What one measurement file actually covered."""

    source: str
    present: bool = False
    detail: str = ""
    models: list[str] = field(default_factory=list)


def parse_registry(path: str) -> list[RegistryRow]:
    """Read the pipe-delimited registry, padding legacy short rows.

    A row shorter than the current schema is padded rather than skipped: an old
    20-column registry is still a valid input and its rows simply carry no
    `workload` / `meas_state`, which the report then prints as absent.
    """
    rows: list[RegistryRow] = []
    if not path or not os.path.exists(path):
        return rows
    with open(path, encoding="utf-8", errors="replace") as handle:
        for line in handle:
            stripped = line.rstrip("\n")
            if not stripped.strip() or stripped.lstrip().startswith("#"):
                continue
            fields = stripped.split("|")
            if len(fields) < 5:
                continue
            fields += [""] * (REGISTRY_COLUMNS - len(fields))
            rows.append(
                RegistryRow(
                    num=fields[COL_NUM].strip(),
                    name=fields[COL_NAME].strip(),
                    size_gb=fields[COL_SIZE].strip(),
                    tps=fields[COL_TPS].strip(),
                    workload=fields[COL_WORKLOAD].strip() or "-",
                    ttft_ms=fields[COL_TTFT].strip() or "-",
                    meas_state=fields[COL_MEAS_STATE].strip() or "-",
                    file=fields[COL_FILE].strip(),
                    arch=fields[COL_ARCH].strip(),
                    backend=fields[COL_BACKEND].strip(),
                )
            )
    return rows


def _lookup_entry(row: RegistryRow, table: dict[str, dict[str, Any]]) -> dict[str, Any] | None:
    """Match a row against an artefact map by id, basename, or safe-file stem."""
    for candidate in (row.key, row.file_key, row.safe_file_key):
        if candidate and candidate in table:
            return table[candidate]
    wanted = {k for k in (row.safe_file_key, row.file_key) if k}
    if wanted:
        for entry in table.values():
            stem_key = str(entry.get("file_stem_key") or "")
            if stem_key and stem_key in wanted:
                return entry
    return None


def outcome_for(row: RegistryRow, outcomes: dict[str, dict[str, Any]]) -> dict[str, Any] | None:
    """Return this row's outcome entry, matched on display name, filename, or stem."""
    return _lookup_entry(row, outcomes)


def eval_for(row: RegistryRow, table: dict[str, dict[str, Any]]) -> dict[str, Any] | None:
    """Return this row's contract/perf entry, matched like `outcome_for`."""
    return _lookup_entry(row, table)


def _contract_cell(entry: dict[str, Any] | None) -> str:
    """Compact `legal 3/3 · agentic 2/3` contract summary for the table."""
    if not entry:
        return "-"
    parts = []
    for name in sorted((entry.get("workloads") or {})):
        verdict = entry["workloads"][name]
        parts.append(f"{name} {verdict.get('passed')}/{verdict.get('probes')}")
    return " · ".join(parts) if parts else "-"


def _perf_cell(entry: dict[str, Any] | None) -> str:
    """Median decode tps from the perf manifest, or `-` when unmeasured."""
    if not entry or entry.get("decode_median") is None:
        return "-"
    return f"{entry['decode_median']:.1f}"


def _outcome_files(path: str) -> list[str]:
    """Every outcomes artefact at `path`: a single file, or every *.json in a directory.

    A DIRECTORY is the normal case, because correctness is measured per model: one
    artefact per model accumulates under ~/.llm/outcomes/ and the report compares
    across them.  A single file still works for a one-model check.
    """
    if os.path.isdir(path):
        return sorted(os.path.join(path, name) for name in os.listdir(path) if name.endswith(".json"))
    return [path]


def _outcome_entry(file_path: str) -> dict[str, Any] | None:
    """Parse one `llm_outcome_cases --write` artefact into a joinable entry."""
    with open(file_path, encoding="utf-8") as handle:
        artefact = json.load(handle)
    if not isinstance(artefact, dict):
        return None
    summary = artefact.get("summary") or {}
    model = str(artefact.get("model") or "").strip()
    results = artefact.get("results") or []
    key = _norm_key(model)
    if not key or not results:
        return None
    per_workload: dict[str, dict[str, int]] = {}
    for result in results:
        workload = str(result.get("workload") or "-")
        bucket = per_workload.setdefault(workload, {name: 0 for name in OUTCOME_COLUMNS})
        outcome = str(result.get("outcome") or "invalid")
        bucket[outcome] = bucket.get(outcome, 0) + 1
    return {
        "model": model,
        "accuracy": summary.get("accuracy"),
        "by_workload": per_workload,
        "cases_total": summary.get("cases", len(results)),
        "limits": artefact.get("limits") or [],
        "results": results,
        "source": file_path,
    }


def load_outcomes(path: str) -> tuple[dict[str, dict[str, Any]], Dimension]:
    """Read `llm_outcome_cases --write` artefacts, keyed by normalised model name."""
    dimension = Dimension(source="correctness (tools/llm_outcome_cases.py)")
    if not path:
        dimension.detail = "not supplied (--outcomes)"
        return {}, dimension
    if not os.path.exists(path):
        dimension.detail = f"not found: {path}"
        return {}, dimension

    outcomes: dict[str, dict[str, Any]] = {}
    scored = 0
    for file_path in _outcome_files(path):
        entry = _outcome_entry(file_path)
        if entry is None:
            continue
        outcomes[_norm_key(entry["model"])] = entry
        scored += len(entry["results"])

    dimension.present = bool(outcomes)
    dimension.models = [entry["model"] for entry in outcomes.values()]
    if not outcomes:
        dimension.detail = f"no scored cases found at {path}"
    else:
        names = ", ".join(dimension.models)
        dimension.detail = f"{scored} case(s) across {len(outcomes)} model(s): {names}"
    return outcomes, dimension


def _eval_key(artefact: dict[str, Any]) -> str:
    """Join key for a bench eval artefact: its recorded model id, normalised."""
    manifest = artefact.get("manifest") or {}
    model = artefact.get("model") or manifest.get("model_id") or ""
    return _norm_key(str(model))


def _load_contract_artefact(file_path: str) -> dict[str, Any] | None:
    """One `*.contract.json` from a bench eval run -> per-workload pass ratios."""
    with open(file_path, encoding="utf-8") as handle:
        artefact = json.load(handle)
    if not isinstance(artefact, dict):
        return None
    key = _eval_key(artefact)
    if not key:
        return None
    workloads: dict[str, dict[str, Any]] = {}
    for name, verdict in artefact.items():
        if name in ("model", "policy") or not isinstance(verdict, dict):
            continue
        probes = verdict.get("probes")
        passed = verdict.get("passed")
        if isinstance(probes, int) and isinstance(passed, int):
            workloads[name] = {
                "passed": passed,
                "probes": probes,
                "failed": verdict.get("failed"),
                "policy": verdict.get("policy") or artefact.get("policy"),
            }
    if not workloads:
        return None
    return {
        "key": key,
        "model": str(artefact.get("model") or ""),
        "workloads": workloads,
        "source": file_path,
    }


def _load_perf_artefact(file_path: str) -> dict[str, Any] | None:
    """One `*.perf.json` llm_benchmark manifest -> median decode / p90 TTFT."""
    with open(file_path, encoding="utf-8") as handle:
        artefact = json.load(handle)
    if not isinstance(artefact, dict):
        return None
    key = _eval_key(artefact)
    manifest = artefact.get("manifest") or {}
    model = manifest.get("model_id") or artefact.get("model") or ""
    if not key or not model:
        return None
    decode: list[float] = []
    ttft: list[float] = []
    for workload in artefact.get("workloads") or []:
        summary = workload.get("summary") or {}
        rate = (summary.get("decode_tokens_per_second") or {}).get("median")
        ttft_p90 = (summary.get("ttft_ms") or {}).get("p90")
        if isinstance(rate, (int, float)) and not isinstance(rate, bool):
            decode.append(float(rate))
        if isinstance(ttft_p90, (int, float)) and not isinstance(ttft_p90, bool):
            ttft.append(float(ttft_p90))
    if not decode and not ttft:
        return None
    decode.sort()
    return {
        "key": key,
        "model": str(model),
        "decode_median": decode[len(decode) // 2] if decode else None,
        "ttft_p90_max": max(ttft) if ttft else None,
        "workloads": len(artefact.get("workloads") or []),
        "status": artefact.get("status"),
        "source": file_path,
    }


def load_evals(path: str) -> tuple[dict[str, Any], dict[str, Any], dict[str, Any], list[Dimension]]:
    """Read a `model bench` eval artefact directory (evals/latest or a run dir).

    Three artefact families share the directory, distinguished by suffix:
    `*.outcomes.json` (correctness), `*.contract.json` (task contract, merged
    per workload) and `*.perf.json` (llm_benchmark manifest).  Returns the
    outcomes map in the same shape `load_outcomes` produces plus the contract
    and perf maps, keyed by normalised model id.
    """
    outcomes: dict[str, dict[str, Any]] = {}
    contracts: dict[str, dict[str, Any]] = {}
    perfs: dict[str, dict[str, Any]] = {}
    dims: list[Dimension] = []
    if not path or not os.path.isdir(path):
        detail = "not supplied (--evals)" if not path else f"not a directory: {path}"
        for source in (
            "correctness (evals/*.outcomes.json)",
            "contract (evals/*.contract.json)",
            "perf (evals/*.perf.json)",
        ):
            dims.append(Dimension(source=source, detail=detail))
        return outcomes, contracts, perfs, dims

    counts = {"outcomes": 0, "contract": 0, "perf": 0}
    for name in sorted(os.listdir(path)):
        file_path = os.path.join(path, name)
        if not os.path.isfile(file_path):
            continue
        try:
            if name.endswith(".outcomes.json"):
                entry = _outcome_entry(file_path)
                if entry is not None:
                    stem_key = _safe_file_key(name[: -len(".outcomes.json")])
                    entry["file_stem_key"] = stem_key
                    store_key = _norm_key(entry["model"])
                    if store_key in outcomes and outcomes[store_key].get("file_stem_key") != stem_key and stem_key:
                        store_key = stem_key
                    outcomes[store_key] = entry
                    counts["outcomes"] += 1
            elif name.endswith(".contract.json"):
                entry = _load_contract_artefact(file_path)
                if entry is not None:
                    stem_key = _safe_file_key(name[: -len(".contract.json")])
                    entry["file_stem_key"] = stem_key
                    store_key = entry["key"]
                    if store_key in contracts and contracts[store_key].get("file_stem_key") != stem_key and stem_key:
                        store_key = stem_key
                    contracts[store_key] = entry
                    counts["contract"] += 1
            elif name.endswith(".perf.json"):
                entry = _load_perf_artefact(file_path)
                if entry is not None:
                    stem_key = _safe_file_key(name[: -len(".perf.json")])
                    entry["file_stem_key"] = stem_key
                    store_key = entry["key"]
                    if store_key in perfs and perfs[store_key].get("file_stem_key") != stem_key and stem_key:
                        store_key = stem_key
                    perfs[store_key] = entry
                    counts["perf"] += 1
        except (OSError, json.JSONDecodeError):
            continue

    dims.append(
        Dimension(
            source="correctness (evals/*.outcomes.json)",
            present=bool(outcomes),
            detail=f"{counts['outcomes']} artefact(s), {len(outcomes)} model(s)",
        )
    )
    dims.append(
        Dimension(
            source="contract (evals/*.contract.json)",
            present=bool(contracts),
            detail=f"{counts['contract']} artefact(s), {len(contracts)} model(s)",
        )
    )
    dims.append(
        Dimension(
            source="perf (evals/*.perf.json)",
            present=bool(perfs),
            detail=f"{counts['perf']} artefact(s), {len(perfs)} model(s)",
        )
    )
    return outcomes, contracts, perfs, dims


def load_format(path: str) -> tuple[dict[str, Any], Dimension]:
    """Read a `llm_task_quality.py --json` result."""
    dimension = Dimension(source="format contract (tools/llm_task_quality.py)")
    if not path:
        dimension.detail = "not supplied (--format)"
        return {}, dimension
    if not os.path.exists(path):
        dimension.detail = f"file not found: {path}"
        return {}, dimension
    with open(path, encoding="utf-8") as handle:
        payload = json.load(handle)
    if not isinstance(payload, dict):
        dimension.detail = "not a single JSON object"
        return {}, dimension
    dimension.present = bool(payload.get("probes"))
    dimension.detail = (
        f"workload={payload.get('workload')} probes={payload.get('probes')} "
        f"policy={payload.get('policy')} counts={payload.get('counts')}"
    )
    return payload, dimension


def _coverage_note(rows: list[RegistryRow], outcomes: dict[str, dict[str, Any]]) -> list[str]:
    """Name the models that have no correctness observation, so coverage is visible."""
    missing = [row for row in rows if outcome_for(row, outcomes) is None]
    if not missing:
        return []
    names = ", ".join(f"#{row.num}" for row in missing[:12])
    more = "" if len(missing) <= 12 else f" (+{len(missing) - 12} more)"
    return [f"no correctness observation for {len(missing)} model(s): {names}{more}"]


def best_measured(
    outcomes: dict[str, dict[str, Any]], rows: list[RegistryRow], workload: str | None = None
) -> tuple[str, dict[str, int]] | None:
    """Return the model with the best measured outcome, and its counts.

    Ranked on CORRECT first (the only column that says an answer was right), then on
    fewest invalid, then on fewest incorrect, then on certified TPS.  A model with
    no observation is never "best" — absent evidence cannot win an ordering.
    """
    candidates: list[tuple[tuple[int, int, int, float], str, dict[str, int]]] = []
    tps_by_key: dict[str, float] = {}
    for row in rows:
        for candidate in (row.key, row.file_key, row.safe_file_key):
            if candidate:
                tps_by_key[candidate] = row.tps_number or 0.0
    for key, entry in outcomes.items():
        by_workload: dict[str, dict[str, int]] = {
            str(name): {col: int(bucket.get(col, 0) or 0) for col in OUTCOME_COLUMNS}
            for name, bucket in (entry.get("by_workload") or {}).items()
        }
        counts = {name: 0 for name in OUTCOME_COLUMNS}
        if workload and workload in by_workload:
            counts = dict(by_workload[workload])
        elif not workload:
            for bucket in by_workload.values():
                for name in OUTCOME_COLUMNS:
                    counts[name] += bucket[name]
        if not any(counts.values()):
            continue
        stem_key = str(entry.get("file_stem_key") or "")
        tps_val = tps_by_key.get(key)
        if tps_val is None and stem_key:
            tps_val = tps_by_key.get(stem_key, 0.0)
        rank = (
            -counts["correct"],
            counts["invalid"],
            counts["incorrect"],
            -(tps_val or 0.0),
        )
        candidates.append((rank, str(entry.get("model") or key), counts))
    if not candidates:
        return None
    candidates.sort(key=lambda item: item[0])
    return candidates[0][1], candidates[0][2]


def agreement(
    recommended: str,
    outcomes: dict[str, dict[str, Any]],
    rows: list[RegistryRow],
) -> dict[str, Any]:
    """Was the recommended model the one with the best measured task outcome?

    This is the recommender's own quality as a number.  `available=False` with a
    reason is the honest answer when nothing was measured — a recommendation is not
    "correct" because no counter-evidence exists.
    """
    if not recommended:
        return {"available": False, "reason": "no recommendation supplied (--recommended)"}
    if not outcomes:
        return {"available": False, "reason": "no correctness observations"}
    match: RegistryRow | None = None
    wanted = recommended.strip()
    for row in rows:
        if row.num == wanted or row.matches(_norm_key(wanted)):
            match = row
            break
    if match is None:
        return {"available": False, "reason": f"model {recommended!r} is not in the registry"}
    best = best_measured(outcomes, rows, match.workload if match.workload != "-" else None)
    if best is None:
        return {"available": False, "reason": "no scored cases for this workload"}
    best_name, best_counts = best
    match_entry = outcome_for(match, outcomes)
    agreed = match.matches(_norm_key(best_name)) or (
        match_entry is not None and str(match_entry.get("model") or "") == best_name
    )
    return {
        "available": True,
        "recommended": match.name,
        "recommended_num": match.num,
        "workload": match.workload,
        "best_measured": best_name,
        "best_counts": best_counts,
        "agree": agreed,
    }


def load_image_autotune(path: str | None) -> dict[str, Any] | None:
    """The image lane's latest sweep record, or None when absent.

    Absent is printed as absent (the row then reads `image`, no
    s/image figure invented); a malformed record is likewise None
    rather than a crash in a report about other models.
    """
    if not path:
        return None
    if not os.path.exists(path):
        # Legacy location: the first sweep wrote ~/.llm because the
        # lane ignored LLM_STATE_DIR (live state is ~/models/.llm).
        legacy = os.path.expanduser("~/.llm/image-autotune/latest.json")
        if legacy == path or not os.path.exists(legacy):
            return None
        path = legacy
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def image_summary_for(row: RegistryRow, image: dict[str, Any] | None) -> dict[str, Any] | None:
    """Certified s/image for THIS image row, matched by name/unet."""
    if not image or not row.is_image:
        return None
    if image.get("name") != row.name and image.get("unet") != os.path.basename(row.file):
        return None
    certified = image.get("certified") or ""
    secs = image.get("certified_s_per_image")
    if not isinstance(secs, (int, float)):
        measured = [
            r["seconds"]
            for r in image.get("rows") or []
            if isinstance(r, dict) and r.get("label") == certified and isinstance(r.get("seconds"), (int, float))
        ]
        secs = round(sum(measured) / len(measured), 1) if measured else None
    return {
        "certified": certified,
        "s_per_image": secs,
        "verdict": image.get("verdict") or "",
        "stamp": image.get("stamp") or "",
    }


def render_markdown(
    rows: list[RegistryRow],
    outcomes: dict[str, dict[str, Any]],
    fmt: dict[str, Any],
    dims: list[Dimension],
    agreement_result: dict[str, Any],
    contracts: dict[str, dict[str, Any]] | None = None,
    perfs: dict[str, dict[str, Any]] | None = None,
    image_autotune: dict[str, Any] | None = None,
) -> str:
    lines: list[str] = []
    lines.append("# Model selection report")
    lines.append("")
    quality_blind = not outcomes
    if quality_blind:
        lines.append(
            "**QUALITY-BLIND**: no correctness observation is available, so this report "
            "ranks on throughput and contract shape only. The recommended model is "
            "therefore the fastest one that did not break the tool contract — a faster "
            "model with worse answers cannot lose under this evidence."
        )
    else:
        lines.append(
            "All three dimensions appear below. `correct/incorrect/abstain/invalid` come "
            "from the held-out outcome cases; a model with no observation says so rather "
            "than inheriting a neighbour's figure."
        )
    lines.append("")
    have_contract = bool(contracts)
    have_perf = bool(perfs)
    header = "| # | model | workload | tps | ttft ms | meas | correct | incorrect | abstain | invalid |"
    if have_contract:
        header += " contract |"
    if have_perf:
        header += " perf tps |"
    lines.append(header)
    lines.append(
        "|---|-------|----------|-----|---------|------|"
        + "---|" * 4
        + ("---|" if have_contract else "")
        + ("---|" if have_perf else "")
    )
    for row in rows:
        entry = outcome_for(row, outcomes)
        if entry:
            counts = {name: 0 for name in OUTCOME_COLUMNS}
            for bucket in (entry.get("by_workload") or {}).values():
                for name in OUTCOME_COLUMNS:
                    counts[name] += int(bucket.get(name, 0))
            quality = " | ".join(str(counts[name]) for name in OUTCOME_COLUMNS)
        else:
            quality = "no observation | | | "
        tps = row.tps or "-"
        workload = row.workload
        meas = row.meas_state
        if row.is_image:
            # An image creator's speed is s/image from the ComfyUI
            # sweep, never the registry tps column (0 / tok/s-shaped).
            summary = image_summary_for(row, image_autotune)
            workload = "image"
            if summary and summary["certified"]:
                meas = f"image {summary['certified']} certified"
                tps = f"{summary['s_per_image']}s/img" if summary["s_per_image"] is not None else "-"
            else:
                meas = "image"
                tps = "-"
        line = f"| {row.num} | {row.name} | {workload} | {tps} | {row.ttft_ms} | {meas} | {quality} |"
        if have_contract:
            line += f" {_contract_cell(eval_for(row, contracts or {}))} |"
        if have_perf:
            line += f" {_perf_cell(eval_for(row, perfs or {}))} |"
        lines.append(line)
    lines.append("")
    if fmt:
        lines.append(
            f"Format contract: workload={fmt.get('workload')} probes={fmt.get('probes')} "
            f"policy={fmt.get('policy')} counts={json.dumps(fmt.get('counts'))}"
        )
        lines.append("")
    if agreement_result.get("available"):
        verdict = "AGREES" if agreement_result.get("agree") else "DISAGREES"
        lines.append(
            f"Recommendation check: recommended `{agreement_result['recommended']}` "
            f"(#{agreement_result['recommended_num']}, workload "
            f"{agreement_result['workload']}); best measured `"
            f"{agreement_result['best_measured']}` {agreement_result['best_counts']} — "
            f"{verdict}."
        )
    else:
        lines.append(f"Recommendation check: not available — {agreement_result.get('reason')}.")
    lines.append("")
    lines.append("## Coverage and limits")
    lines.append("")
    for dimension in dims:
        state = "present" if dimension.present else "ABSENT"
        lines.append(f"- {dimension.source}: **{state}** — {dimension.detail}")
    for note in _coverage_note(rows, outcomes):
        lines.append(f"- {note}")
    if any(row.is_image for row in rows):
        lines.append(
            "- Image creator row(s) run in ComfyUI, not llama.cpp: their "
            "figure is s/image from the image-autotune sweep (certified "
            "config named in `meas`), not tok/s, and they are not "
            "throughput-ranked against chat rows."
        )
    limits: list[str] = []
    for entry in outcomes.values():
        limits.extend(entry.get("limits") or [])
    for limit in dict.fromkeys(limits):
        lines.append(f"- {limit}")
    if quality_blind:
        lines.append(
            "- A throughput winner is not a quality winner. Run "
            "`tools/llm_outcome_cases.py --run --write` to give the next report a "
            "quality axis."
        )
    return "\n".join(lines).rstrip() + "\n"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--registry",
        default=os.environ.get("LLM_REGISTRY") or os.path.expanduser("~/.llm/models.conf"),
        help="pipe-delimited model registry (default: $LLM_REGISTRY)",
    )
    parser.add_argument(
        "--outcomes",
        help=(
            "correctness artefact from tools/llm_outcome_cases.py --write, or a "
            "DIRECTORY of them (one per model) so models can be compared"
        ),
    )
    parser.add_argument("--format", dest="format_path", help="JSON from tools/llm_task_quality.py --json")
    parser.add_argument(
        "--evals",
        help=(
            "directory of `model bench` capability-eval artefacts "
            "(~/.llm/evals/latest or a run dir): *.outcomes.json, "
            "*.contract.json and *.perf.json are all ingested"
        ),
    )
    parser.add_argument(
        "--recommended",
        default="",
        help="the model number (or artifact name) the recommender chose, for the agreement check",
    )
    parser.add_argument(
        "--image-autotune",
        default=os.path.join(
            os.environ.get("LLM_STATE_DIR") or os.path.expanduser("~/.llm"),
            "image-autotune",
            "latest.json",
        ),
        help="image lane sweep record (default: $LLM_STATE_DIR/image-autotune/latest.json)",
    )
    parser.add_argument("--json", action="store_true", help="emit the report as JSON")
    parser.add_argument("--out", help="also write the markdown report to this path")
    args = parser.parse_args()

    rows = parse_registry(args.registry)
    if not rows:
        print(f"selection report: no registry rows read from {args.registry}", file=sys.stderr)
        return 1
    outcomes, outcomes_dim = load_outcomes(args.outcomes)
    eval_outcomes, contracts, perfs, eval_dims = load_evals(args.evals)
    outcomes.update(eval_outcomes)
    fmt, format_dim = load_format(args.format_path)
    agreement_result = agreement(args.recommended, outcomes, rows)
    dims = [outcomes_dim, format_dim, *eval_dims]
    image_autotune = load_image_autotune(args.image_autotune)
    markdown = render_markdown(
        rows,
        outcomes,
        fmt,
        dims,
        agreement_result,
        contracts=contracts,
        perfs=perfs,
        image_autotune=image_autotune,
    )

    if args.json:
        artefact = {
            "tool": "llm_selection_report",
            "registry": args.registry,
            "models": [
                {
                    "num": row.num,
                    "name": row.name,
                    "size_gb": row.size_gb,
                    "tps": row.tps,
                    "ttft_ms": row.ttft_ms,
                    "workload": row.workload,
                    "meas_state": row.meas_state,
                    "certified": row.certified,
                    "eval_accuracy": (outcome_for(row, outcomes) or {}).get("accuracy"),
                    "outcomes": (outcome_for(row, outcomes) or {}).get("by_workload"),
                    "contract": eval_for(row, contracts),
                    "perf": eval_for(row, perfs),
                    "backend": row.backend,
                    "image_autotune": image_summary_for(row, image_autotune),
                }
                for row in rows
            ],
            "format": fmt,
            "recommendation": agreement_result,
            "quality_blind": not outcomes,
            "coverage_notes": _coverage_note(rows, outcomes),
        }
        printed = json.dumps(artefact)
    else:
        printed = markdown

    if args.out:
        atomic_write_text(args.out, markdown)

    print(printed)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
