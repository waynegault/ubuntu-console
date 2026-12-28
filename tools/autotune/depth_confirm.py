"""Depth confirmation for sweep finalists: probe at depth, then certify.

The bash sweep explores with cheap empty-context HTTP probes and picks
top-k finalists. PR #6 taught confirmation to score per context depth
and PR #7 built the llama-bench depth probe, but nothing connected
them: a finalist fastest at depth 0 could still be certified while
collapsing at working depth. On Wayne's ASUS (Llama-3.2-1B Q4_K_M,
CUDA, llama.cpp b13152) decode fell 276.0 -> 197.3 tps from depth 0 to
8192 (-28.5%) and its coefficient of variation rose 0.8% -> 7.8%, so
empty-context certification is measuring a different population.

This module is the connecting step, kept pure/injectable for tests:

- :func:`find_llama_bench` discovers the binary (explicit path, env
  ``AUTOTUNE_LLAMA_BENCH``/``LLAMA_BENCH``, PATH, then the conventional
  ``~/llama.cpp/build-cuda/bin`` / ``build/bin`` locations — on Wayne's
  box llama-bench is not on PATH). Missing binary is a clear error,
  never a silent skip.
- :func:`confirm_finalists_at_depth` probes every finalist (name +
  extra llama-bench args, e.g. KV-cache type) at each depth via
  :func:`run_depth_probe`, feeds the tg means to
  :func:`confirm_top_k_at_depths`, and returns a JSON-ready record:
  per-depth winner, margin, margin-vs-noise, and per-candidate
  mean/stddev/provenance.
- Certification honesty: ``status`` is ``"certified"`` only when every
  finalist measured at every depth, a winner exists at each depth, the
  same finalist wins at every depth, and each margin exceeds noise
  (single-finalist runs certify on measurement alone). Anything else —
  probe failure, unmeasured depth, depth winners disagreeing, margin
  inside noise — is ``"provisional"`` with named reasons. A failed
  depth confirmation must never silently certify.
"""

from __future__ import annotations

import os
import shutil
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass
from pathlib import Path
from typing import Any

from tools.autotune.confirmation import DEFAULT_PROBE_DEPTHS, confirm_top_k_at_depths
from tools.autotune.depth_probe import (
    DEFAULT_REPS,
    DepthProbeError,
    DepthProbeRecord,
    Runner,
    run_depth_probe,
)
from tools.autotune.telemetry import ProbeTelemetry

#: Env vars naming the llama-bench binary, in priority order.
LLAMA_BENCH_ENV_VARS: tuple[str, ...] = ("AUTOTUNE_LLAMA_BENCH", "LLAMA_BENCH")

#: Conventional build locations checked when PATH has no llama-bench.
LLAMA_BENCH_CANDIDATES: tuple[str, ...] = (
    "~/llama.cpp/build-cuda/bin/llama-bench",
    "~/llama.cpp/build/bin/llama-bench",
)


@dataclass(frozen=True)
class Finalist:
    """One sweep finalist: a name and its extra llama-bench args."""

    name: str
    extra: str = ""


def parse_finalist(text: str) -> Finalist:
    """Parse a CLI ``--finalist NAME[=EXTRA ARGS]`` value."""
    name, sep, extra = str(text).partition("=")
    name = name.strip()
    if not name:
        raise ValueError("--finalist needs a name, e.g. --finalist 'q8kv=-ctk q8_0 -ctv q8_0'")
    return Finalist(name=name, extra=extra.strip() if sep else "")


def find_llama_bench(
    explicit: str = "",
    *,
    env: Mapping[str, str] | None = None,
    which: Callable[[str], str | None] = shutil.which,
    exists: Callable[[str], bool] | None = None,
) -> str:
    """Locate llama-bench or raise DepthProbeError with the remedy.

    Order: explicit path, env vars, PATH, conventional build dirs.
    An explicit/env path that does not exist is an error, not a
    fallthrough — a typo must not silently probe with another binary.
    """
    environ = os.environ if env is None else env
    check = exists or (lambda p: os.path.isfile(p) and os.access(p, os.X_OK))

    def _require(path: str, source: str) -> str:
        expanded = str(Path(path).expanduser())
        if not check(expanded):
            raise DepthProbeError(
                f"llama-bench from {source} is not an executable file: {path} "
                "(fix the path or unset it to use discovery)"
            )
        return expanded

    if explicit:
        return _require(explicit, "--llama-bench")
    for var in LLAMA_BENCH_ENV_VARS:
        if environ.get(var):
            return _require(environ[var], f"${var}")
    on_path = which("llama-bench")
    if on_path:
        return on_path
    for candidate in LLAMA_BENCH_CANDIDATES:
        expanded = str(Path(candidate).expanduser())
        if check(expanded):
            return expanded
    raise DepthProbeError(
        "llama-bench not found: not on PATH and not in "
        + ", ".join(LLAMA_BENCH_CANDIDATES)
        + "; pass --llama-bench PATH or set AUTOTUNE_LLAMA_BENCH"
    )


def confirm_finalists_at_depth(
    model: str,
    finalists: Sequence[Finalist],
    *,
    depths: Sequence[int] = DEFAULT_PROBE_DEPTHS,
    reps: int = DEFAULT_REPS,
    rounds: int = 1,
    ngl: int | None = None,
    executable: str = "llama-bench",
    runner: Runner | None = None,
    measure: Callable[[Finalist], Sequence[DepthProbeRecord]] | None = None,
    telemetry: Mapping[str, ProbeTelemetry] | None = None,
    telemetry_for: Callable[[Finalist], ProbeTelemetry | None] | None = None,
    progress: Callable[[str], None] | None = None,
) -> dict[str, Any]:
    """Probe finalists at each depth and confirm a winner per depth.

    ``measure`` is injectable for tests; by default each finalist gets
    one :func:`run_depth_probe` call carrying its extra args. Returns
    the JSON-ready record described in the module docstring. Probe
    failures are captured per finalist and force provisional status;
    they never raise past this function and never read as zero tps.
    """
    names = [f.name for f in finalists]
    if not names:
        raise ValueError("depth confirmation needs at least one finalist")
    if len(set(names)) != len(names):
        raise ValueError("finalist names must be unique")
    checked_depths = list(depths)
    if not checked_depths:
        raise ValueError("depths must contain at least one depth")

    records: dict[str, list[DepthProbeRecord]] = {}
    errors: dict[str, str] = {}

    def _measure(finalist: Finalist) -> Sequence[DepthProbeRecord]:
        if measure is not None:
            return measure(finalist)
        return run_depth_probe(
            model,
            depths=checked_depths,
            reps=reps,
            ngl=ngl,
            extra=finalist.extra,
            executable=executable,
            runner=runner,
        )

    sampled_telemetry: dict[str, ProbeTelemetry] = {}
    for index, finalist in enumerate(finalists, start=1):
        # A healthy depth-confirm looks hung without this: the Python
        # parent sits at ~0% CPU waiting on its llama-bench child, and
        # the advisory caller discards stdout.  Progress goes to the
        # caller's stderr so a wait is named, not mistaken for a hang
        # (Dell 2026-12-22: killed at 0.1% CPU, row left provisional).
        if progress is not None:
            progress(
                f"depth-confirm: probing finalist {index}/{len(finalists)} "
                f"{finalist.name!r} at depths {checked_depths} x{reps} reps "
                f"via llama-bench (parent waits on the child; low parent "
                f"CPU is expected)"
            )
        try:
            records[finalist.name] = list(_measure(finalist))
        except Exception as exc:  # noqa: BLE001 - unmeasured, never zero; forces provisional
            records[finalist.name] = []
            errors[finalist.name] = f"{type(exc).__name__}: {exc}"
        if telemetry_for is not None:
            # Telemetry sampled during this finalist's own probe window;
            # a sampler failure is unknown, never a fabricated clock.
            try:
                sampled = telemetry_for(finalist)
            except Exception:  # noqa: BLE001 - fail-soft, named unknown below
                sampled = ProbeTelemetry(status="unknown", reason="telemetry sampler failed")
            if sampled is not None:
                sampled_telemetry[finalist.name] = sampled

    def probe(name: str, depth: int) -> float | None:
        for record in records.get(name, []):
            if record.test == "tg" and record.depth == depth and record.mean_tps > 0.0:
                return record.mean_tps
        return None

    results = confirm_top_k_at_depths(names, probe, rounds=rounds, depths=checked_depths)

    reasons: list[str] = []
    telemetry_map = {**dict(telemetry or {}), **sampled_telemetry}
    for name in names:
        tele = telemetry_map.get(name)
        if tele is not None and tele.status == "clamped":
            reasons.append(f"finalist {name!r} {tele.reason or 'clock clamped'}; probe not certifiable")
    for name in names:
        if name in errors:
            reasons.append(f"finalist {name!r} probe failed: {errors[name]}")
    winners: dict[int, str | None] = {}
    per_depth: dict[str, Any] = {}
    for depth in checked_depths:
        result = results[depth]
        winners[depth] = result.winner
        if result.winner is None:
            if result.margin_pct == 0.0:
                reasons.append(f"exact tie at depth {depth}: no winner named")
            else:
                reasons.append(f"no finalist measured at depth {depth}")
        for cand in result.candidates:
            if cand.median_tps is None and cand.name not in errors:
                reasons.append(f"finalist {cand.name!r} unmeasured at depth {depth}")
        # Noise screen from the records' own stddev: confirmation samples
        # here are cached means (one probe per finalist), so its internal
        # spread screen would be vacuous. The compared quantities are
        # MEANS of `reps` probes, so the noise on their difference is the
        # standard error, not the raw coefficient of variation: comparing
        # a margin of means against a single-probe CV (the pre-2026-12-28
        # screen) made certification structurally unreachable however
        # many reps were measured -- reps could not shrink the screen.
        # Margin must clear 2x the SE of the difference (~95% screen,
        # still a heuristic, not a significance proof: reps are small and
        # probe noise need not be Gaussian or independent).
        exceeds_noise = result.margin_exceeds_noise
        noise_pct = None
        if len(names) > 1 and result.winner is not None and result.margin_pct is not None:
            ses = []
            for cand_name in (result.winner, result.runner_up):
                rec = next(
                    (r for r in records.get(cand_name or "", []) if r.test == "tg" and r.depth == depth),
                    None,
                )
                if rec is not None and rec.mean_tps > 0.0:
                    cv_pct = rec.stddev_tps * 100.0 / rec.mean_tps
                    ses.append(cv_pct / max(1, rec.reps) ** 0.5)
            if ses:
                noise_pct = 2.0 * sum(se * se for se in ses) ** 0.5
            exceeds_noise = noise_pct is not None and result.margin_pct > noise_pct
            if not exceeds_noise:
                reasons.append(f"margin at depth {depth} does not exceed observed noise")
        candidates = []
        for cand in result.candidates:
            record = next(
                (r for r in records.get(cand.name, []) if r.test == "tg" and r.depth == depth),
                None,
            )
            pp_record = next(
                (r for r in records.get(cand.name, []) if r.test == "pp" and r.depth == depth),
                None,
            )
            candidates.append(
                {
                    "name": cand.name,
                    "mean_tps": record.mean_tps if record else None,
                    "stddev_tps": record.stddev_tps if record else None,
                    "pp_mean_tps": pp_record.mean_tps if pp_record else None,
                    "pp_stddev_tps": pp_record.stddev_tps if pp_record else None,
                    "median_tps": cand.median_tps,
                    "failures": cand.failures,
                    "engine_build": record.engine_build if record else None,
                    "engine_commit": record.engine_commit if record else None,
                    "backends": record.backends if record else None,
                }
            )
        per_depth[str(depth)] = {
            "depth": depth,
            "winner": result.winner,
            "runner_up": result.runner_up,
            "margin_pct": result.margin_pct,
            "margin_exceeds_noise": exceeds_noise,
            "margin_noise_pct": noise_pct,
            "candidates": candidates,
        }
    distinct_winners = {w for w in winners.values() if w is not None}
    if len(distinct_winners) > 1:
        reasons.append("depth winners disagree: " + ", ".join(f"depth {d}={w}" for d, w in winners.items()))
    # De-duplicate while keeping order (unmeasured reasons can repeat).
    reasons = list(dict.fromkeys(reasons))
    certified = not reasons and len(distinct_winners) == 1
    return {
        "status": "certified" if certified else "provisional",
        "provisional_reasons": reasons,
        "model": model,
        "depths": checked_depths,
        "reps": reps,
        "rounds": rounds,
        "finalists": [{"name": f.name, "extra": f.extra} for f in finalists],
        "winner": next(iter(distinct_winners)) if certified else None,
        "per_depth": per_depth,
        "errors": errors,
        "telemetry": {
            n: (
                telemetry_map[n].as_dict()
                if n in telemetry_map
                else ProbeTelemetry(status="unknown", reason="no telemetry supplied").as_dict()
            )
            for n in names
        },
    }
