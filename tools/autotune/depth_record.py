"""Persist and re-read depth-confirmation records, provisional-safe.

PR #8 returns a JSON-ready record and the CLI can write it with
``--out``, but nothing downstream validated that record before acting
on it: a hand-edited or truncated file claiming ``certified`` would be
taken at face value, and a provisional record's per-depth winners
could be mistaken for a certified winner. This module is the gate:

- :func:`validate_depth_record` checks the invariants
  :func:`confirm_finalists_at_depth` guarantees — certified implies a
  winner, no provisional reasons, same winner at every depth, every
  margin exceeding noise, every candidate measured; provisional
  implies no winner. Anything else is rejected, never repaired.
- :func:`certified_winner` returns the winner only for a valid
  certified record; provisional or invalid records yield ``None``.
- :func:`write_depth_record` validates then writes atomically
  (temp file + rename in the same directory), so a crash mid-write
  never leaves a truncated record that looks complete.
- :func:`read_depth_record` parses and validates; malformed JSON or
  invariant violations raise :class:`DepthRecordError`.
"""

from __future__ import annotations

import json
import math
from collections.abc import Mapping
from pathlib import Path
from typing import Any

from tools.fsutil import atomic_write_text


class DepthRecordError(ValueError):
    """A depth-confirmation record is malformed or self-contradictory."""


def _is_finite_number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def validate_depth_record(record: Any) -> dict[str, Any]:
    """Return *record* if it satisfies the depth-confirm invariants."""
    if not isinstance(record, Mapping):
        raise DepthRecordError("depth record must be a JSON object")
    status = record.get("status")
    if status not in ("certified", "provisional"):
        raise DepthRecordError(f"depth record status must be certified/provisional, got {status!r}")
    reasons = record.get("provisional_reasons")
    if not isinstance(reasons, list) or not all(isinstance(r, str) for r in reasons):
        raise DepthRecordError("provisional_reasons must be a list of strings")
    depths = record.get("depths")
    if (
        not isinstance(depths, list)
        or not depths
        or not all(isinstance(d, int) and not isinstance(d, bool) and d >= 0 for d in depths)
        or len(set(depths)) != len(depths)
    ):
        raise DepthRecordError("depths must be a non-empty list of unique non-negative integers")
    per_depth = record.get("per_depth")
    if not isinstance(per_depth, Mapping) or set(per_depth) != {str(d) for d in depths}:
        raise DepthRecordError("per_depth must carry exactly one entry per depth")
    winner = record.get("winner")
    if status == "provisional":
        if winner is not None:
            raise DepthRecordError("provisional record must not carry a winner")
        if not reasons:
            raise DepthRecordError("provisional record must name its reasons")
        return dict(record)
    # certified: every guarantee confirm_finalists_at_depth makes.
    if reasons:
        raise DepthRecordError("certified record must have no provisional reasons")
    if not isinstance(winner, str) or not winner:
        raise DepthRecordError("certified record must name a winner")
    for depth in depths:
        entry = per_depth[str(depth)]
        if not isinstance(entry, Mapping):
            raise DepthRecordError(f"per_depth[{depth}] must be an object")
        if entry.get("winner") != winner:
            raise DepthRecordError(f"certified winner {winner!r} did not win at depth {depth}")
        candidates = entry.get("candidates")
        if not isinstance(candidates, list) or not candidates:
            raise DepthRecordError(f"per_depth[{depth}] must list candidates")
        for cand in candidates:
            if not isinstance(cand, Mapping) or not _is_finite_number(cand.get("mean_tps")) or cand["mean_tps"] <= 0:
                raise DepthRecordError(f"certified record has an unmeasured candidate at depth {depth}")
        if len(candidates) > 1 and entry.get("margin_exceeds_noise") is not True:
            raise DepthRecordError(f"certified margin at depth {depth} does not exceed noise")
    return dict(record)


def certified_winner(record: Any) -> str | None:
    """Winner of a valid certified record, else ``None`` — never guess."""
    try:
        checked = validate_depth_record(record)
    except DepthRecordError:
        return None
    return checked["winner"] if checked["status"] == "certified" else None


def write_depth_record(path: str | Path, record: Mapping[str, Any]) -> Path:
    """Validate then atomically write *record* as JSON to *path*."""
    checked = validate_depth_record(record)
    target = Path(path)
    atomic_write_text(target, json.dumps(checked, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    return target


def read_depth_record(path: str | Path) -> dict[str, Any]:
    """Read and validate a depth record; malformed input raises."""
    try:
        text = Path(path).read_text(encoding="utf-8")
    except OSError as exc:
        raise DepthRecordError(f"cannot read depth record {path}: {exc}") from None
    try:
        record = json.loads(text)
    except ValueError as exc:
        raise DepthRecordError(f"depth record {path} is not valid JSON: {exc}") from None
    return validate_depth_record(record)
