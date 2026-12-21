"""Depth-aware llama-bench probe: the sweep-side feeder for confirmation.

PR #6 taught confirmation to score candidates separately per context
depth, but nothing measured at depth: the sweep probed empty-context
only, so a configuration fastest at depth 0 could be certified while
collapsing at working depth (KV-cache type especially). This module is
the seam that actually probes at depth, via ``llama-bench -d``:

- :func:`build_llama_bench_args` builds the argv (pp512/tg128 fixed,
  depths comma-joined into ``-d``, reps into ``-r``, JSON out).
- :func:`parse_llama_bench_rows` turns llama-bench JSON into per-depth
  records carrying mean + stddev and engine provenance
  (build number/commit, backends) — rows at different depths are
  distinct populations and are never pooled.
- :func:`run_depth_probe` executes llama-bench (runner injectable for
  tests) and returns those records.
- :func:`depth_probe_callable` adapts a per-candidate record source to
  the ``probe(name, depth)`` shape :func:`confirm_top_k_at_depths`
  consumes, so finalists can be confirmed at each depth.

No code copied from any external benchmark; the depth axis, stddev
carriage and provenance fields are the borrowed ideas. Pure parsing
and argv logic is unit-testable off-box; the subprocess runner is the
only hardware-touching part and is not exercised in CI.
"""

from __future__ import annotations

import json
import os
import math
import shlex
import subprocess
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass
from typing import Any

from tools.autotune.confirmation import DEFAULT_PROBE_DEPTHS, DepthProbe

#: Fixed probe shape: pp512 prefill, tg128 decode, matching the
#: external-benchmark convention so rows stay comparable across tools.
PROBE_PROMPT_TOKENS = 512
PROBE_GEN_TOKENS = 128
DEFAULT_REPS = 3
#: Hard ceiling for one llama-bench invocation; a hung probe must
#: fail as unmeasured/provisional, never stall the sweep forever.
DEFAULT_TIMEOUT_S = 1800


class DepthProbeError(RuntimeError):
    """llama-bench could not be run or its output could not be parsed."""


@dataclass(frozen=True)
class DepthProbeRecord:
    """One measured row: a test at one context depth, with provenance."""

    test: str  # "pp" or "tg"
    depth: int
    n_prompt: int
    n_gen: int
    mean_tps: float
    stddev_tps: float
    reps: int
    engine_build: str | None = None
    engine_commit: str | None = None
    backends: str | None = None

    def as_dict(self) -> dict[str, Any]:
        return {
            "test": self.test,
            "depth": self.depth,
            "n_prompt": self.n_prompt,
            "n_gen": self.n_gen,
            "mean_tps": self.mean_tps,
            "stddev_tps": self.stddev_tps,
            "reps": self.reps,
            "engine_build": self.engine_build,
            "engine_commit": self.engine_commit,
            "backends": self.backends,
        }


def _validate_depths(depths: Sequence[int]) -> list[int]:
    checked: list[int] = []
    for d in depths:
        if isinstance(d, bool) or not isinstance(d, int) or d < 0:
            raise ValueError("depths must be non-negative integers")
        checked.append(d)
    if not checked:
        raise ValueError("depths must contain at least one depth")
    if len(set(checked)) != len(checked):
        raise ValueError("depths must be unique")
    return checked


def parse_depths(text: str) -> list[int]:
    """Parse a ``--depths 0,8192`` CLI value into validated depths."""
    try:
        depths = [int(part) for part in str(text).split(",") if part.strip() != ""]
    except ValueError:
        raise ValueError("--depths must be comma-separated integers, e.g. 0,8192") from None
    return _validate_depths(depths)


def default_ngl() -> int:
    """Offload layers when the caller did not state them: the box profile's.

    The shell exports ``LLAMA_GPU_LAYERS`` from ``config/hosts.d/<id>.conf``
    (999 ASUS, 24 Dell); a hard-coded 99 probed the Dell at full offload
    whenever --ngl was omitted.  99 remains only the no-profile fallback.
    """
    raw = os.environ.get("LLAMA_GPU_LAYERS", "").strip()
    return int(raw) if raw.isdigit() else 99


def build_llama_bench_args(
    model: str,
    *,
    depths: Sequence[int] = DEFAULT_PROBE_DEPTHS,
    reps: int = DEFAULT_REPS,
    ngl: int | None = None,
    extra: str = "",
) -> list[str]:
    """Argv after the ``llama-bench`` executable for a depth probe."""
    checked = _validate_depths(depths)
    if not isinstance(model, str) or not model.strip():
        raise ValueError("model must be a non-empty path")
    if isinstance(reps, bool) or not isinstance(reps, int) or reps < 1:
        raise ValueError("reps must be a positive integer")
    if ngl is None:
        ngl = default_ngl()
    if isinstance(ngl, bool) or not isinstance(ngl, int) or ngl < 0:
        raise ValueError("ngl must be a non-negative integer")
    args = [
        "-m", model,
        "-o", "json",
        "-r", str(reps),
        "-p", str(PROBE_PROMPT_TOKENS),
        "-n", str(PROBE_GEN_TOKENS),
        "-d", ",".join(str(d) for d in checked),
        "-ngl", str(ngl),
    ]
    if extra:
        try:
            args += shlex.split(extra)
        except ValueError as exc:
            raise ValueError(f"extra args are not shell-parseable: {exc}") from None
    return args


def _finite_nonneg(value: Any) -> float | None:
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    out = float(value)
    return out if math.isfinite(out) and out >= 0.0 else None


def _safe_nonneg_int(value: Any) -> int | None:
    if isinstance(value, bool):
        return None
    if isinstance(value, int):
        return value if value >= 0 else None
    if isinstance(value, float) and math.isfinite(value) and value >= 0 and value.is_integer():
        return int(value)
    return None


def parse_llama_bench_rows(rows: Any, *, reps: int = DEFAULT_REPS) -> list[DepthProbeRecord]:
    """Map llama-bench JSON rows to per-depth records.

    Combined pp+tg rows and rows with no usable mean are skipped, never
    recorded as zero performance. Depth comes from ``n_depth``; stddev
    from ``stddev_ts`` (absent stddev is 0.0, labelled by reps).
    """
    if not isinstance(rows, list) or not rows:
        raise DepthProbeError("llama-bench returned no result rows")
    records: list[DepthProbeRecord] = []
    seen: set[tuple[str, int]] = set()
    for row in rows:
        if not isinstance(row, Mapping):
            continue
        n_prompt = _safe_nonneg_int(row.get("n_prompt")) or 0
        n_gen = _safe_nonneg_int(row.get("n_gen")) or 0
        depth = _safe_nonneg_int(row.get("n_depth"))
        if depth is None:
            continue  # malformed/negative depth: unmeasured, never depth 0
        if n_prompt > 0 and n_gen == 0:
            test = "pp"
        elif n_gen > 0 and n_prompt == 0:
            test = "tg"
        else:
            continue
        if (test, depth) in seen:
            continue  # duplicate row for same population; first wins
        mean = _finite_nonneg(row.get("avg_ts"))
        if mean is None or mean == 0.0:
            continue
        seen.add((test, depth))
        stddev = _finite_nonneg(row.get("stddev_ts")) or 0.0
        build = row.get("build_number")
        records.append(
            DepthProbeRecord(
                test=test,
                depth=depth,
                n_prompt=n_prompt,
                n_gen=n_gen,
                mean_tps=round(mean, 2),
                stddev_tps=round(stddev, 2),
                reps=reps,
                engine_build=f"b{build}" if build is not None else None,
                engine_commit=row.get("build_commit") if isinstance(row.get("build_commit"), str) else None,
                backends=row.get("backends") if isinstance(row.get("backends"), str) else None,
            )
        )
    if not records:
        raise DepthProbeError("no pp/tg rows in llama-bench output")
    return records


def parse_llama_bench_stdout(text: str, *, reps: int = DEFAULT_REPS) -> list[DepthProbeRecord]:
    """Parse llama-bench stdout, tolerating stray log lines before JSON."""
    stripped = text.strip()
    try:
        rows = json.loads(stripped)
    except ValueError:
        start = stripped.find("\n[")
        if start < 0:
            raise DepthProbeError("llama-bench produced no JSON on stdout") from None
        try:
            rows = json.loads(stripped[start + 1:])
        except ValueError:
            raise DepthProbeError("could not parse llama-bench JSON output") from None
    return parse_llama_bench_rows(rows, reps=reps)


Runner = Callable[[list[str]], str]


def _subprocess_runner(argv: list[str], timeout_s: float = DEFAULT_TIMEOUT_S) -> str:
    try:
        proc = subprocess.run(argv, stdin=subprocess.DEVNULL, capture_output=True, text=True, check=False, timeout=timeout_s)
    except subprocess.TimeoutExpired:
        raise DepthProbeError(f"llama-bench timed out after {timeout_s:g}s (probe unmeasured)") from None
    except OSError as exc:
        raise DepthProbeError(f"could not start llama-bench: {exc}") from exc
    if proc.returncode != 0:
        tail = "\n".join(proc.stderr.strip().splitlines()[-12:])
        raise DepthProbeError(f"llama-bench failed (exit {proc.returncode}):\n{tail}")
    return proc.stdout


def run_depth_probe(
    model: str,
    *,
    depths: Sequence[int] = DEFAULT_PROBE_DEPTHS,
    reps: int = DEFAULT_REPS,
    ngl: int | None = None,
    extra: str = "",
    executable: str = "llama-bench",
    runner: Runner | None = None,
    timeout_s: float = DEFAULT_TIMEOUT_S,
) -> list[DepthProbeRecord]:
    """Probe *model* at each depth; returns per-depth pp/tg records."""
    if isinstance(timeout_s, bool) or not isinstance(timeout_s, (int, float)) or not math.isfinite(timeout_s) or timeout_s <= 0:
        raise ValueError("timeout_s must be a positive finite number")
    args = build_llama_bench_args(model, depths=depths, reps=reps, ngl=ngl, extra=extra)
    stdout = runner([executable, *args]) if runner is not None else _subprocess_runner([executable, *args], timeout_s)
    return parse_llama_bench_stdout(stdout, reps=reps)


def depth_probe_callable(
    measure: Callable[[str], Sequence[DepthProbeRecord]],
    *,
    test: str = "tg",
) -> DepthProbe:
    """Adapt per-candidate depth records to ``probe(name, depth)``.

    ``measure(name)`` returns that candidate's records (typically one
    :func:`run_depth_probe` call, cached by the caller). The probe
    returns the mean tps for the requested depth/test, or ``None``
    when unmeasured — never zero.
    """
    cache: dict[str, Sequence[DepthProbeRecord]] = {}

    def probe(name: str, depth: int) -> float | None:
        if name not in cache:
            cache[name] = measure(name)
        for record in cache[name]:
            if record.test == test and record.depth == depth:
                return record.mean_tps if record.mean_tps > 0.0 else None
        return None

    return probe
