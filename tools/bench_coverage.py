#!/usr/bin/env python3
"""Bench coverage: which registry rows each artefact family actually measured.

WHY THIS EXISTS.  Coverage is fragmented by design: the GGUF bench TSV, the
capability-eval TSV, the Basalt autotune JSON, the ComfyUI image record,
the outcomes sidecars and the autotune history each cover a different
subset of the registry, on different dates, keyed differently (row number,
model name, model file).  No single artefact covers every row, and row
numbers renumber on scan, so an old TSV row number is not identity.  A
reader who opens only the newest bench TSV sees a subset and can mistake
it for the fleet.

This tool joins the families against the CURRENT registry and prints, per
row, measured / unmeasured per family with denominators.  It invents
nothing: a row with no artefact is ``-``, a registry ``tps`` of 0/blank is
unmeasured (never zero performance), and artefact rows that match no
current registry row are counted as unmatched rather than silently
attached to whoever now holds their row number.  Matching is by model
file where the artefact carries one, else by (row number AND name) --
name alone is not identity (two quant rows can share a name).

Usage:
    python3 tools/bench_coverage.py [--registry PATH] [--state-dir PATH]
                                    [--json]
Defaults: $LLM_REGISTRY / $LLM_STATE_DIR, else ~/.llm/models.conf and
~/.llm.  Read-only: it writes nothing.
"""

from __future__ import annotations

import argparse
import json
import os
import sys
from dataclasses import asdict, dataclass, field
from pathlib import Path
from typing import Any


@dataclass
class RowCoverage:
    """One registry row and which artefact families measured it."""

    num: str
    name: str
    file: str
    backend: str
    meas_state: str
    registry_tps: float | None
    in_latest_bench: bool = False
    in_any_bench: bool = False
    in_latest_eval: bool = False
    in_any_eval: bool = False
    basalt_record: bool = False
    image_record: bool = False
    outcomes_record: bool = False
    history_records: int = 0
    history_certified: int = 0


@dataclass
class CoverageReport:
    """The joined view, with every count carrying its denominator."""

    registry: str
    state_dir: str
    rows: list[RowCoverage] = field(default_factory=list)
    bench_files: int = 0
    eval_files: int = 0
    latest_bench: str = ""
    latest_bench_rows: int = 0
    latest_eval: str = ""
    latest_eval_rows: int = 0
    latest_nonempty_eval: str = ""
    latest_nonempty_eval_rows: int = 0
    unmatched_bench_rows: int = 0
    unmatched_eval_rows: int = 0
    unmatched_history_records: int = 0
    unmatched_basalt_records: int = 0

    def summary(self) -> dict[str, Any]:
        """Counted summary; every figure is n/N over the registry rows."""
        total = len(self.rows)

        def count(pred: Any) -> dict[str, int]:
            return {"n": sum(1 for row in self.rows if pred(row)), "of": total}

        return {
            "registry_rows": total,
            "registry_tps_measured": count(lambda r: r.registry_tps is not None),
            "certified": count(lambda r: r.meas_state == "certified"),
            "indicative": count(lambda r: r.meas_state == "indicative"),
            "meas_state_blank": count(lambda r: not r.meas_state),
            "in_latest_bench": count(lambda r: r.in_latest_bench),
            "in_any_bench": count(lambda r: r.in_any_bench),
            "in_latest_eval": count(lambda r: r.in_latest_eval),
            "in_any_eval": count(lambda r: r.in_any_eval),
            "basalt_record": count(lambda r: r.basalt_record),
            "image_record": count(lambda r: r.image_record),
            "outcomes_record": count(lambda r: r.outcomes_record),
            "history_any": count(lambda r: r.history_records > 0),
            "history_certified": count(lambda r: r.history_certified > 0),
            "bench_files": self.bench_files,
            "eval_files": self.eval_files,
            "latest_bench": self.latest_bench,
            "latest_bench_rows": self.latest_bench_rows,
            "latest_eval": self.latest_eval,
            "latest_eval_rows": self.latest_eval_rows,
            "latest_nonempty_eval": self.latest_nonempty_eval,
            "latest_nonempty_eval_rows": self.latest_nonempty_eval_rows,
            "unmatched_bench_rows": self.unmatched_bench_rows,
            "unmatched_eval_rows": self.unmatched_eval_rows,
            "unmatched_history_records": self.unmatched_history_records,
            "unmatched_basalt_records": self.unmatched_basalt_records,
        }


def parse_registry(path: Path) -> list[RowCoverage]:
    """Read the pipe registry by header name; tps 0/blank is unmeasured."""
    lines = [line for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    if not lines:
        return []
    header = lines[0].lstrip("#|").split("|")
    rows: list[RowCoverage] = []
    for line in lines[1:]:
        if line.startswith("#"):
            continue
        parts = line.split("|")
        record = dict(zip(["num", *header], parts, strict=False))
        try:
            tps = float(record.get("tps") or 0)
        except ValueError:
            tps = 0.0
        rows.append(
            RowCoverage(
                num=record.get("num", ""),
                name=record.get("name", ""),
                file=record.get("file", ""),
                backend=record.get("backend", ""),
                meas_state=record.get("meas_state", ""),
                registry_tps=tps if tps > 0 else None,
            )
        )
    return rows


def _tsv_rows(path: Path) -> list[list[str]]:
    """Data rows of a bench/eval TSV (header and junk lines excluded)."""
    out: list[list[str]] = []
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        cells = line.split("\t")
        if cells and cells[0].strip().isdigit():
            out.append(cells)
    return out


def build_report(registry: Path, state_dir: Path) -> CoverageReport:
    """Join every artefact family in *state_dir* onto the registry rows."""
    report = CoverageReport(registry=str(registry), state_dir=str(state_dir))
    report.rows = parse_registry(registry)
    by_num_name = {(row.num, row.name): row for row in report.rows}
    by_file = {row.file: row for row in report.rows if row.file}
    by_name: dict[str, list[RowCoverage]] = {}
    for row in report.rows:
        by_name.setdefault(row.name, []).append(row)

    bench_files = sorted(state_dir.glob("bench_*.tsv"))
    report.bench_files = len(bench_files)
    for index, path in enumerate(bench_files):
        cells_rows = _tsv_rows(path)
        if index == len(bench_files) - 1:
            report.latest_bench = path.name
            report.latest_bench_rows = len(cells_rows)
        for cells in cells_rows:
            row = by_num_name.get((cells[0].strip(), cells[1].strip() if len(cells) > 1 else ""))
            if row is None:
                report.unmatched_bench_rows += 1
                continue
            row.in_any_bench = True
            if index == len(bench_files) - 1:
                row.in_latest_bench = True

    eval_files = sorted((state_dir / "evals").glob("eval_*.tsv"))
    report.eval_files = len(eval_files)
    latest_eval_matched: list[RowCoverage] = []
    for index, path in enumerate(eval_files):
        cells_rows = _tsv_rows(path)
        if index == len(eval_files) - 1:
            report.latest_eval = path.name
            report.latest_eval_rows = len(cells_rows)
        if cells_rows:
            report.latest_nonempty_eval = path.name
            report.latest_nonempty_eval_rows = len(cells_rows)
            latest_eval_matched = []
        for cells in cells_rows:
            file_cell = cells[2].strip() if len(cells) > 2 else ""
            row = by_file.get(file_cell) or by_num_name.get(
                (cells[0].strip(), cells[1].strip() if len(cells) > 1 else "")
            )
            if row is None:
                report.unmatched_eval_rows += 1
                continue
            row.in_any_eval = True
            if path.name == report.latest_nonempty_eval:
                latest_eval_matched.append(row)

    for row in latest_eval_matched:
        row.in_latest_eval = True

    for path in sorted(state_dir.glob("basalt-autotune-*.json")):
        try:
            record = json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            report.unmatched_basalt_records += 1
            continue
        model = str(record.get("model", "")) if isinstance(record, dict) else ""
        row = by_file.get(model)
        if row is None and len(by_name.get(model, [])) == 1:
            row = by_name[model][0]
        if row is None:
            # Real records carry model="basalt-pack"; the filename row
            # number is the only key, and it renumbers.  Accept it only
            # when that row is still a Basalt row; a stale number that
            # now points at a GGUF row is unmatched, never attached.
            stem = path.stem.removeprefix("basalt-autotune-")
            candidate = next((r for r in report.rows if r.num == stem), None)
            if candidate is not None and candidate.backend == "basalt":
                row = candidate
        if row is not None:
            row.basalt_record = True
        else:
            report.unmatched_basalt_records += 1

    image_latest = state_dir / "image-autotune" / "latest.json"
    if image_latest.is_file():
        try:
            record = json.loads(image_latest.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            record = {}
        name = str(record.get("name", "")) if isinstance(record, dict) else ""
        for row in by_name.get(name, []):
            row.image_record = True

    outcomes = state_dir / "outcomes"
    if outcomes.is_dir():
        names = {path.name for path in outcomes.glob("*.json")}
        for row in report.rows:
            flattened = row.file.replace("/", "_") + ".json"
            if flattened in names:
                row.outcomes_record = True

    history = state_dir / "autotune-history.jsonl"
    if history.is_file():
        for line in history.read_text(encoding="utf-8").splitlines():
            if not line.strip():
                continue
            try:
                record = json.loads(line)
            except ValueError:
                report.unmatched_history_records += 1
                continue
            row = by_file.get(str(record.get("model", "")))
            if row is None:
                report.unmatched_history_records += 1
                continue
            row.history_records += 1
            if record.get("meas_state") == "certified":
                row.history_certified += 1
    return report


def render_text(report: CoverageReport) -> str:
    """Human table: '-' is unmeasured, never a zero."""
    summary = report.summary()
    lines = [
        f"registry {report.registry} ({summary['registry_rows']} rows)",
        f"state dir {report.state_dir}",
        f"bench files {report.bench_files}, latest {report.latest_bench or '-'} ({report.latest_bench_rows} rows)",
        f"eval files {report.eval_files}, latest {report.latest_eval or '-'} "
        f"({report.latest_eval_rows} rows), latest non-empty "
        f"{report.latest_nonempty_eval or '-'} ({report.latest_nonempty_eval_rows} rows)",
        "",
        f"{'#':>3} {'backend':<8} {'meas':<11} {'tps':>8} bench eval basalt image outcomes hist  name",
    ]
    for row in report.rows:
        lines.append(
            f"{row.num:>3} {row.backend:<8} {row.meas_state or '-':<11} "
            f"{(f'{row.registry_tps:.2f}' if row.registry_tps is not None else '-'):>8} "
            f"{'latest' if row.in_latest_bench else ('any' if row.in_any_bench else '-'):>5} "
            f"{'latest' if row.in_latest_eval else ('any' if row.in_any_eval else '-'):>4} "
            f"{'yes' if row.basalt_record else '-':>6} "
            f"{'yes' if row.image_record else '-':>5} "
            f"{'yes' if row.outcomes_record else '-':>8} "
            f"{row.history_certified}/{row.history_records:<4} {row.name}"
        )
    lines.append("")
    for key, value in summary.items():
        if isinstance(value, dict):
            lines.append(f"{key}: {value['n']}/{value['of']}")
    lines.append(f"unmatched bench rows (renumbered/removed): {report.unmatched_bench_rows}")
    lines.append(f"unmatched eval rows: {report.unmatched_eval_rows}")
    lines.append(f"unmatched history records: {report.unmatched_history_records}")
    lines.append(f"unmatched basalt records: {report.unmatched_basalt_records}")
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    """CLI entry: read-only coverage report, text or JSON."""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--registry",
        default=os.environ.get("LLM_REGISTRY", str(Path.home() / ".llm" / "models.conf")),
    )
    parser.add_argument(
        "--state-dir",
        default=os.environ.get("LLM_STATE_DIR", str(Path.home() / ".llm")),
    )
    parser.add_argument("--json", action="store_true", help="emit JSON instead of text")
    args = parser.parse_args(argv)
    registry = Path(args.registry).expanduser()
    if not registry.is_file():
        print(f"bench-coverage: registry not found: {registry}", file=sys.stderr)
        return 1
    report = build_report(registry, Path(args.state_dir).expanduser())
    if args.json:
        print(json.dumps({"summary": report.summary(), "rows": [asdict(r) for r in report.rows]}, indent=1))
    else:
        print(render_text(report), end="")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
