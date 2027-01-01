"""Endpoint bench/autotune for Basalt packs (basalt-bench is undocumented).

``basalt-bench`` exists in the v0.8.0 tarball but its output format is
not documented in this repo or upstream docs we hold, so inventing a
parser would repeat the stub-shaped-like-the-code failure of
2026-12-18.  Instead this probes the serving endpoint the lane already
exposes, using response shapes captured on the ASUS that day:

- ``GET /health`` -> ``{"loaded": true, "loading": false, ...}``
  (json.dumps spacing; the compact form never occurs);
- ``GET /v1/models`` -> kv ``supported: [fp16, int8, nvfp4, k8v4,
  k8v5]``, ``experimental: [k8v5]`` -- so the sweep offers the four
  non-experimental KV types and never k8v5;
- ``POST /v1/chat/completions`` -> ``timings`` with ``prompt_n``,
  ``prompt_per_second``, ``predicted_n``, ``predicted_ms``,
  ``predicted_per_second`` (the lane's --smoke already quotes these).

Depth: the prompt is padded with filler words toward ``depth + 512``
tokens and the ACTUAL ``prompt_n`` the engine reports is recorded; a
probe whose prompt_n falls far short of the depth is unmeasured, never
relabeled depth 0.  Filler is a seeded random sequence of common words,
unique per rep: on the ASUS 2026-12-18 a repeated-word filler reported
``prompt_n`` 4 at depth 8192 for every KV candidate -- the engine's
block cache served every repeated block from one cached copy, so pp
measured cache lookup, not prefill.  A large ``cache_n`` likewise makes
the probe unmeasured.  Records are DepthProbeRecord, so confirmation,
noise screening and the thermal clamp gate are the same code the
llama.cpp finalists go through.
"""

from __future__ import annotations

import json
import math
import random
import secrets
import statistics
import time
import urllib.request
from collections.abc import Callable, Mapping, Sequence
from typing import Any

from tools import llm_client as _llm
from tools.autotune.depth_confirm import Finalist, confirm_finalists_at_depth
from tools.autotune.depth_probe import DepthProbeRecord
from tools.autotune.telemetry import ProbeTelemetry

#: KV types captured from /v1/models on the ASUS 2026-12-18, minus the
#: one the engine itself flags experimental (k8v5).
BASALT_KV_CANDIDATES: tuple[str, ...] = ("int8", "fp16", "nvfp4", "k8v4")
BASALT_ENGINE_BUILD = "basalt-0.8.0"
PROBE_GEN_TOKENS = 256
PROBE_PROMPT_TOKENS = 512

Transport = Callable[[str, Mapping[str, Any]], Mapping[str, Any]]


class BasaltBenchError(RuntimeError):
    """Endpoint probe could not be measured; never recorded as zero."""


def parse_health(body: Mapping[str, Any]) -> bool:
    """Loaded only when loaded and not still loading (captured shape)."""
    return body.get("loaded") is True and body.get("loading") is not True


def kv_candidates_from_models(body: Mapping[str, Any]) -> tuple[str, ...]:
    """Sweepable KV types from a captured /v1/models body.

    Supported minus experimental, in engine order; falls back to the
    captured candidate tuple when the body carries no kv block.
    """
    data = body.get("data")
    if isinstance(data, list) and data and isinstance(data[0], Mapping):
        kv = data[0].get("kv")
        if isinstance(kv, Mapping):
            supported = kv.get("supported")
            experimental = kv.get("experimental") or []
            if isinstance(supported, list) and supported:
                out = tuple(str(k) for k in supported if isinstance(k, str) and k not in experimental)
                if out:
                    return out
    return BASALT_KV_CANDIDATES


# Common words, ~one token each with a leading space.  A seeded random
# sequence makes every cache block unique; a repeated word does not
# (prompt_n 4 at depth 8192 on hardware, 2026-12-18).
_FILLER_WORDS = (
    "time year people way day man thing woman life child world school state family student group country "
    "problem hand part place case week company system program question work government number night point "
    "home water room mother area money story fact month lot right study book eye job word business issue "
    "side kind head house service friend father power hour game line end member law car city community name"
).split()


def _filler_prompt(depth: int, seed: str) -> str:
    words = depth + PROBE_PROMPT_TOKENS
    rng = random.Random(seed)
    return " ".join(rng.choices(_FILLER_WORDS, k=words)) + "\nExplain the key concepts in detail."


def parse_timings(body: Mapping[str, Any], *, depth: int) -> tuple[float, float, int, int]:
    """(pp_tps, tg_tps, prompt_n, predicted_n) from a captured timings body."""
    timings = body.get("timings")
    if not isinstance(timings, Mapping):
        raise BasaltBenchError("completion response carries no timings block")

    def _pos(key: str) -> float:
        value = timings.get(key)
        if isinstance(value, bool) or not isinstance(value, (int, float)):
            raise BasaltBenchError(f"timings.{key} missing or non-numeric")
        out = float(value)
        if not math.isfinite(out) or out <= 0:
            raise BasaltBenchError(f"timings.{key} not positive: {value!r}")
        return out

    prompt_n = int(_pos("prompt_n"))
    predicted_n = int(_pos("predicted_n"))
    cache_raw = timings.get("cache_n", 0)
    cache_n = int(cache_raw) if isinstance(cache_raw, (int, float)) and not isinstance(cache_raw, bool) else 0
    if cache_n > 0.2 * (prompt_n + cache_n):
        raise BasaltBenchError(
            f"cache_n {cache_n} of {prompt_n + cache_n} prompt tokens; pp would measure cache, probe unmeasured"
        )
    if depth > 0 and prompt_n < int(depth * 0.8):
        raise BasaltBenchError(f"prompt_n {prompt_n} far short of depth {depth}; probe unmeasured")
    return _pos("prompt_per_second"), _pos("predicted_per_second"), prompt_n, predicted_n


def _http_transport(base_url: str, timeout_s: float) -> Transport:
    def transport(path: str, payload: Mapping[str, Any]) -> Mapping[str, Any]:
        req = urllib.request.Request(
            base_url.rstrip("/") + path,
            data=json.dumps(dict(payload)).encode(),
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=timeout_s) as resp:
                body = json.loads(resp.read().decode())
        except Exception as exc:  # noqa: BLE001 - unmeasured, named
            raise BasaltBenchError(f"POST {path} failed: {exc}") from None
        if not isinstance(body, Mapping):
            raise BasaltBenchError(f"POST {path} returned non-object JSON")
        return body

    return transport


def _stream_openai_timings(
    base_url: str,
    payload: Mapping[str, Any],
    *,
    depth: int,
    timeout_s: float,
) -> tuple[float, float, int, int]:
    """Measure (pp_tps, tg_tps, prompt_n, predicted_n) via OpenAI SSE streaming."""
    stream_payload = dict(payload)
    stream_payload["stream"] = True
    stream_payload["stream_options"] = {"include_usage": True}
    endpoint = base_url.rstrip("/") + "/v1/chat/completions"
    start = time.perf_counter()
    first_gen: float | None = None
    usage: Mapping[str, Any] | None = None
    try:
        for chunk in _llm.stream_url(endpoint, stream_payload, timeout=timeout_s):
            if chunk.usage is not None:
                usage = chunk.usage
            if (chunk.content or chunk.reasoning_content) and first_gen is None:
                first_gen = time.perf_counter()
            if chunk.done:
                break
    except Exception as exc:  # noqa: BLE001 - unmeasured, named
        raise BasaltBenchError(f"streaming probe failed: {exc}") from None
    end = time.perf_counter()
    if first_gen is None:
        raise BasaltBenchError("streaming probe ended without any generated token")
    if not isinstance(usage, Mapping):
        raise BasaltBenchError("streaming probe omitted usage")
    prompt_n = usage.get("prompt_tokens")
    predicted_n = usage.get("completion_tokens")
    if (
        isinstance(prompt_n, bool)
        or not isinstance(prompt_n, int)
        or prompt_n <= 0
        or isinstance(predicted_n, bool)
        or not isinstance(predicted_n, int)
        or predicted_n <= 0
    ):
        raise BasaltBenchError(f"invalid usage counts: prompt={prompt_n!r}, completion={predicted_n!r}")
    if depth > 0 and prompt_n < int(depth * 0.8):
        raise BasaltBenchError(f"prompt_n {prompt_n} far short of depth {depth}; probe unmeasured")
    ttft = max(first_gen - start, 1e-4)
    decode_s = max(end - first_gen, 1e-4)
    return prompt_n / ttft, predicted_n / decode_s, prompt_n, predicted_n


def probe_endpoint(
    base_url: str = "http://127.0.0.1:18095",
    *,
    depths: Sequence[int] = (0, 8192),
    reps: int = 3,
    transport: Transport | None = None,
    timeout_s: float = 120.0,
    engine: str = "basalt",
    warmup: bool | None = None,
) -> list[DepthProbeRecord]:
    """pp/tg records per depth from the serving endpoint, reps each."""
    if reps < 1:
        raise ValueError("reps must be positive")
    send = transport or _http_transport(base_url, timeout_s)
    # Fresh seed per probe run: filler must not hit a previous
    # candidate's or rep's cached blocks on the same engine.
    seed_base = secrets.token_hex(8)
    engine_build = BASALT_ENGINE_BUILD if engine == "basalt" else engine
    do_warmup = (transport is None) if warmup is None else warmup
    if do_warmup:
        warm_payload = {
            "messages": [{"role": "user", "content": _filler_prompt(0, f"{seed_base}-warmup")}],
            "max_tokens": 16,
            "temperature": 0.0,
            "stream": False,
        }
        if engine == "fermion" and transport is None:
            _stream_openai_timings(base_url, warm_payload, depth=0, timeout_s=timeout_s)
        else:
            send("/v1/chat/completions", warm_payload)
    records: list[DepthProbeRecord] = []
    for depth in depths:
        pp: list[float] = []
        tg: list[float] = []
        prompt_n = predicted_n = 0
        for rep in range(1, reps + 1):
            req_payload = {
                "messages": [{"role": "user", "content": _filler_prompt(depth, f"{seed_base}-{depth}-{rep}")}],
                "max_tokens": PROBE_GEN_TOKENS,
                "temperature": 0.0,
                "stream": False,
            }
            if engine == "fermion" and transport is None:
                pp_tps, tg_tps, prompt_n, predicted_n = _stream_openai_timings(
                    base_url, req_payload, depth=depth, timeout_s=timeout_s
                )
            else:
                body = send("/v1/chat/completions", req_payload)
                pp_tps, tg_tps, prompt_n, predicted_n = parse_timings(body, depth=depth)
            print(
                f"=== {engine}-probe depth={depth} rep {rep}/{reps}: pp {pp_tps:.1f} tok/s tg {tg_tps:.1f} tok/s",
                flush=True,
            )
            pp.append(pp_tps)
            tg.append(tg_tps)
        for test, values, n_prompt, n_gen in (
            ("pp", pp, prompt_n, 0),
            ("tg", tg, 0, predicted_n),
        ):
            records.append(
                DepthProbeRecord(
                    test=test,
                    depth=depth,
                    n_prompt=n_prompt,
                    n_gen=n_gen,
                    mean_tps=round(statistics.fmean(values), 2),
                    stddev_tps=round(statistics.pstdev(values), 2) if len(values) > 1 else 0.0,
                    reps=reps,
                    engine_build=engine_build,
                    engine_commit=None,
                    backends=engine,
                )
            )
    return records


def confirm_basalt_candidates(
    candidates: Mapping[str, Sequence[DepthProbeRecord]],
    *,
    ctx: int,
    telemetry: Mapping[str, ProbeTelemetry] | None = None,
    depths: Sequence[int] = (0, 8192),
    engine: str = "basalt",
) -> dict[str, Any]:
    """Depth-confirm KV candidates; winner + registry-ready summary.

    Certified only under the same rules as llama finalists (same winner
    every depth, margin clears noise, no clamped finalist).  A
    provisional record still names the best measured candidate for
    serving, labelled indicative -- never certified.
    """
    names = list(candidates)
    if not names:
        raise ValueError("no Basalt candidates measured")
    record = confirm_finalists_at_depth(
        "basalt-pack",
        [Finalist(n) for n in names],
        depths=list(depths),
        measure=lambda f: candidates[f.name],
        telemetry=telemetry,
    )

    def tg(name: str, depth: int) -> float | None:
        for r in candidates[name]:
            if r.test == "tg" and r.depth == depth and r.mean_tps > 0:
                return r.mean_tps
        return None

    def pp(name: str, depth: int) -> float | None:
        for r in candidates[name]:
            if r.test == "pp" and r.depth == depth and r.mean_tps > 0:
                return r.mean_tps
        return None

    deepest = max(depths)
    measured = [n for n in names if tg(n, deepest) is not None]
    if not measured:
        raise BasaltBenchError("no candidate measured at working depth")
    serving = record["winner"] or max(measured, key=lambda n: tg(n, deepest) or 0.0)
    base_tg, deep_tg = tg(serving, min(depths)), tg(serving, deepest)
    spread = 0.0
    for r in candidates[serving]:
        if r.test == "tg" and r.depth == deepest and r.mean_tps > 0:
            spread = round(r.stddev_tps * 100.0 / r.mean_tps, 2)
    record.update(
        {
            "engine": engine,
            "ctx": ctx,
            "serving_kv": serving,
            "meas_state": "certified" if record["status"] == "certified" else "indicative",
            "tps": base_tg,
            "prefill_tps": pp(serving, min(depths)),
            "tg_depth_tps": deep_tg,
            "meas_spread_pct": spread,
            "meas_drift_pct": (round((base_tg - deep_tg) * 100.0 / base_tg, 2) if base_tg and deep_tg else None),
            "candidates": {n: [r.as_dict() for r in candidates[n]] for n in names},
        }
    )
    return record
