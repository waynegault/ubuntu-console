"""OpenAI-compatible HTTP completion, `/props`, and SSE TTFT probes built on `tools/llm_client`."""

from __future__ import annotations

import http.client
import json
import logging
import re
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path
from typing import Any, Literal

from tools.autotune.models import HttpProbeMetrics, TtftStreamResult
from tools.fsutil import atomic_write_text
from tools.llm_client import USER_AGENT, LLMClientError, get_url, post_url
from tools.llm_task_quality import check_response

logger = logging.getLogger(__name__)

_DECISION_ERR_RE = re.compile(r"without text generation|decision model|use /v1/systemone", re.IGNORECASE)


def _coerce_nonneg_int(val: Any) -> int:
    if isinstance(val, bool) or not isinstance(val, (int, float)):
        return 0
    return max(0, int(val))


def _coerce_nonneg_float(val: Any) -> float:
    if isinstance(val, bool) or not isinstance(val, (int, float)):
        return 0.0
    return max(0.0, float(val))


def _format_num(value: float) -> str:
    """Render floats cleanly matching llama-server JSON / bc output without unnecessary zeros."""
    if value == 0.0:
        return "0"
    if value.is_integer():
        return str(int(value))
    return f"{value}"


def _classify_probe_error(exc: BaseException) -> str:
    """Name a transport failure so the harness never has to guess.

    Measured 2026-12-13 on row 1 at ctx 40,960: the server completed the whole sample
    (`eval time = 71813.99 ms / 256 tokens`, 3.55 tok/s) and the harness reported
    `unclassified crash (no failure token recorded)`.  The reason it had no token is that the
    request raised something the `except LLMClientError` did not catch, so `bench_request_once`
    never reached its metrics write at all — and exit 1 only ever writes `0|0|oom`, which makes
    an ABSENT metrics line the signature of this class rather than of any model failure.

    Three shapes, each with a different next step, so they are not collapsed into one:
      request_timeout     the client's bound elapsed; the decode was slower than the bound allows
      response_truncated  the peer closed mid-response (killed, reset, incomplete read)
      probe_error         anything else on the wire; the exception name is printed beside it
    """
    text = f"{type(exc).__name__}: {exc}".lower()
    if isinstance(exc, TimeoutError) or "timed out" in text or "timeout" in text:
        return "request_timeout"
    if (
        "remotedisconnected" in text
        or "incompleteread" in text
        or "reset by peer" in text
        or "connection aborted" in text
        or "connection broken" in text
        or "incomplete read" in text
    ):
        return "response_truncated"
    return "probe_error"


def bench_request_once(
    *,
    health_url: str,
    payload_path: Path,
    timeout_s: float,
    mode: str,
    acc_len: str,
    acc_rate: str,
    spec_block: int,
    metrics_path: Path,
    served_ctx_path: Path,
) -> tuple[bool, HttpProbeMetrics]:
    """Run one `/v1/chat/completions` probe, extract timings, read `/props`, and write metrics."""
    try:
        payload_raw = payload_path.read_text(encoding="utf-8", errors="replace")
        payload_obj = json.loads(payload_raw)
    except (OSError, json.JSONDecodeError) as exc:
        print(f"[tac] warning: could not read chat payload JSON: {exc}", file=sys.stderr)
        atomic_write_text(metrics_path, "0|0|oom\n")
        return False, HttpProbeMetrics(
            decode_tps=0.0,
            prefill_tps=0.0,
            fail_type="oom",
            delivered_tokens=0,
            prompt_tokens=0,
            elapsed_ms=0,
            served_ctx=None,
        )

    req_max = _coerce_nonneg_int(payload_obj.get("max_tokens", 0)) if isinstance(payload_obj, dict) else 0
    resp_obj: dict[str, Any] = {}
    _probe_fail = ""
    start_ns = time.monotonic_ns()
    try:
        resp_obj = post_url(f"{health_url.rstrip('/')}/v1/chat/completions", payload_obj, timeout=timeout_s)
    except (LLMClientError, OSError, http.client.HTTPException) as exc:
        # WIDER THAN LLMClientError ON PURPOSE (measured 2026-12-13).  A truncated or reset
        # response arrives as OSError / http.client.HTTPException and escaped the old handler,
        # so the process died before writing metrics at all and the harness filed the row as
        # "unclassified crash (no failure token recorded)" — on a request the server had
        # actually completed.  Every class is now named and written.
        _probe_fail = _classify_probe_error(exc)
        print(f"[tac] warning: chat completion probe failed ({_probe_fail}): {exc}", file=sys.stderr)
    end_ns = time.monotonic_ns()
    if _probe_fail:
        atomic_write_text(metrics_path, f"0|0|{_probe_fail}\n")
        return False, HttpProbeMetrics(
            decode_tps=0.0,
            prefill_tps=0.0,
            fail_type=_probe_fail,
            delivered_tokens=0,
            prompt_tokens=0,
            elapsed_ms=0,
            served_ctx=None,
        )
    elapsed_ms = max(1, (end_ns - start_ns) // 1_000_000) if resp_obj and end_ns > start_ns else 0

    raw_usage = resp_obj.get("usage")
    usage: dict[str, Any] = raw_usage if isinstance(raw_usage, dict) else {}
    raw_timings = resp_obj.get("timings")
    timings: dict[str, Any] = raw_timings if isinstance(raw_timings, dict) else {}
    tokens = _coerce_nonneg_int(usage.get("completion_tokens", 0))
    prompt_tokens = _coerce_nonneg_int(usage.get("prompt_tokens", 0))
    decode_tps = _coerce_nonneg_float(timings.get("predicted_per_second", 0))
    prefill_tps = _coerce_nonneg_float(timings.get("prompt_per_second", 0))
    pred_ms = _coerce_nonneg_float(timings.get("predicted_ms", 0))

    delivered_tokens = tokens
    if req_max > 0 and delivered_tokens > req_max:
        delivered_tokens = req_max

    if tokens > 0:
        if decode_tps <= 0.0:
            if pred_ms > 0.0:
                decode_tps = round((delivered_tokens * 1000.0) / pred_ms, 2)
            elif elapsed_ms > 0:
                decode_tps = round((delivered_tokens * 1000.0) / elapsed_ms, 2)
        if prefill_tps <= 0.0 and prompt_tokens > 0 and pred_ms > 0.0 and elapsed_ms > pred_ms:
            prefill_tps = round((prompt_tokens * 1000.0) / (elapsed_ms - pred_ms), 2)

    served_ctx: int | None = None
    try:
        props = get_url(f"{health_url.rstrip('/')}/props", timeout=5.0)
        dgs = props.get("default_generation_settings")
        if isinstance(dgs, dict):
            raw_ctx = dgs.get("n_ctx")
            if not isinstance(raw_ctx, bool) and isinstance(raw_ctx, int) and raw_ctx > 0:
                served_ctx = raw_ctx
                atomic_write_text(served_ctx_path, f"{served_ctx}\n")
    except LLMClientError:
        # `/props` is optional: an older server does not answer it, and the caller records the
        # served window as unknown rather than inventing one.
        logger.debug("served context unavailable from /props", exc_info=True)
        served_ctx = None

    served_ctx_str = str(served_ctx) if served_ctx is not None else ""
    metrics_line = (
        f"{_format_num(decode_tps)}|{_format_num(prefill_tps)}||{acc_len}|{acc_rate}|{spec_block}|{served_ctx_str}\n"
    )
    atomic_write_text(metrics_path, metrics_line)

    if mode == "filled" and decode_tps >= 1000.0:
        atomic_write_text(metrics_path, "0|0|oom\n")
        return False, HttpProbeMetrics(
            decode_tps=0.0,
            prefill_tps=0.0,
            fail_type="oom",
            delivered_tokens=delivered_tokens,
            prompt_tokens=prompt_tokens,
            elapsed_ms=elapsed_ms,
            served_ctx=served_ctx,
        )

    if elapsed_ms > 0 and delivered_tokens > 0 and decode_tps > 0.0:
        return True, HttpProbeMetrics(
            decode_tps=round(decode_tps, 2),
            prefill_tps=round(prefill_tps, 2),
            fail_type="",
            delivered_tokens=delivered_tokens,
            prompt_tokens=prompt_tokens,
            elapsed_ms=elapsed_ms,
            served_ctx=served_ctx,
        )

    atomic_write_text(metrics_path, "0|0|oom\n")
    return False, HttpProbeMetrics(
        decode_tps=0.0,
        prefill_tps=0.0,
        fail_type="oom",
        delivered_tokens=delivered_tokens,
        prompt_tokens=prompt_tokens,
        elapsed_ms=elapsed_ms,
        served_ctx=served_ctx,
    )


def ttft_preflight(health_url: str, *, timeout_s: float = 5.0) -> bool:
    """Run one 1-token chat completion preflight confirming the slot is serving."""
    payload = {
        "messages": [{"role": "user", "content": "hi"}],
        "max_tokens": 1,
        "temperature": 0,
    }
    try:
        resp = post_url(f"{health_url.rstrip('/')}/v1/chat/completions", payload, timeout=timeout_s)
    except LLMClientError:
        # A refused probe is the answer this helper exists to give (False), not an error, but the
        # cause belongs in the log so a dead server is distinguishable from a rejected payload.
        logger.debug("chat-completion probe refused", exc_info=True)
        return False
    usage = resp.get("usage")
    if not isinstance(usage, dict):
        return False
    ct = _coerce_nonneg_int(usage.get("completion_tokens", 0))
    return ct >= 1


def build_ttft_payload(fill_tokens: int, out_path: Path, source_text: str) -> None:
    """Build and atomically write the streaming TTFT fill prompt payload JSON."""
    count = fill_tokens * 4 // max(1, len(source_text)) + 1
    # Unique probe nonce: on a reused live server the prefix cache would
    # otherwise serve the fill from the previous probe and TTFT would
    # measure a cache lookup, not time to first token (2026-12-23).
    content = "[probe " + uuid.uuid4().hex + "]\n" + (source_text * count)[: fill_tokens * 5]
    payload = {
        "messages": [{"role": "user", "content": content}],
        "max_tokens": 64,
        "temperature": 0,
        "stream": True,
    }
    atomic_write_text(out_path, json.dumps(payload))


def ttft_stream_probe(
    url: str,
    payload_path: Path,
    start_ns: int,
    body_path: Path,
    *,
    timeout_s: float = 1200.0,
) -> TtftStreamResult:
    """Stream SSE chat completions from *url*, record first-token latency, and persist raw body."""
    data = payload_path.read_bytes()
    req = urllib.request.Request(
        url,
        data=data,
        headers={"Content-Type": "application/json", "User-Agent": USER_AGENT},
        method="POST",
    )
    ttft_ms = -1
    count = 0
    bytes_read = 0
    buf = b""
    try:
        with urllib.request.urlopen(req, timeout=timeout_s) as resp:
            with body_path.open("wb") as out:
                for raw in resp:
                    out.write(raw)
                    bytes_read += len(raw)
                    buf += raw
                    while b"\n" in buf:
                        line_b, buf = buf.split(b"\n", 1)
                        line = line_b.decode("utf-8", errors="replace").strip()
                        if not line.startswith("data: "):
                            continue
                        payload = line[6:]
                        if payload == "[DONE]":
                            break
                        try:
                            obj = json.loads(payload)
                        except json.JSONDecodeError as exc:
                            print(f"[autotune] warning: skipping malformed SSE chunk: {exc}", file=sys.stderr)
                            continue
                        choices = obj.get("choices") or [{}]
                        delta = (choices[0] if isinstance(choices[0], dict) else {}).get("delta") or {}
                        if isinstance(delta, dict) and (delta.get("content") or delta.get("reasoning_content")):
                            if ttft_ms < 0:
                                ttft_ms = max(0, (time.time_ns() - start_ns) // 1_000_000)
                            count += 1
                    else:
                        continue
                    break
    except urllib.error.HTTPError as exc:
        exc.close()
        raise LLMClientError(f"ttft probe stream failed: HTTP {exc.code} from {url}", status=exc.code) from exc
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        raise LLMClientError(f"ttft probe stream failed: {exc}") from exc

    if count == 0 or ttft_ms < 0:
        raise LLMClientError(
            f"ttft probe stream ended without a content token ({bytes_read} bytes read, {count} tokens) — not a measurement"
        )

    return TtftStreamResult(ttft_ms=ttft_ms, token_count=count, bytes_read=bytes_read)


def bench_preflight_step(
    health_url: str,
    bench_log_path: Path | None = None,
    *,
    timeout_s: float = 5.0,
) -> Literal["ready", "decision_err", "retry"]:
    """Probe ``/v1/chat/completions`` once for readiness or non-generative rejection."""
    payload = {
        "messages": [{"role": "user", "content": "hi"}],
        "max_tokens": 1,
        "temperature": 0,
    }
    resp_text = ""
    try:
        resp = post_url(f"{health_url.rstrip('/')}/v1/chat/completions", payload, timeout=timeout_s)
        raw_usage = resp.get("usage")
        usage: dict[str, Any] = raw_usage if isinstance(raw_usage, dict) else {}
        if _coerce_nonneg_int(usage.get("completion_tokens", 0)) >= 1:
            return "ready"
        resp_text = json.dumps(resp)
    except LLMClientError as exc:
        resp_text = str(exc)

    if resp_text and _DECISION_ERR_RE.search(resp_text):
        return "decision_err"
    if bench_log_path is not None:
        try:
            log_text = bench_log_path.read_text(encoding="utf-8", errors="replace")
        except OSError:
            log_text = ""
        if log_text and _DECISION_ERR_RE.search(log_text):
            return "decision_err"
    return "retry"


def task_quality_probe(
    health_url: str,
    workload: str,
    prompt: str,
    *,
    timeout_s: float,
    max_tokens: int = 1024,
) -> tuple[bool, bool, str]:
    """Run one deterministic task-quality completion probe and validate against *workload*.

    Returns ``(transport_ok, contract_ok, message)``.
    """
    payload = {
        "messages": [{"role": "user", "content": prompt}],
        "max_tokens": max_tokens,
        "temperature": 0,
    }
    try:
        resp = post_url(f"{health_url.rstrip('/')}/v1/chat/completions", payload, timeout=timeout_s)
    except LLMClientError as exc:
        return False, False, f"no response ({exc})"

    verdict = check_response(workload, resp)
    if verdict.ok:
        return True, True, f"task-quality gate passed ({workload}, policy={verdict.policy}, code={verdict.code})"
    return (
        True,
        False,
        f"task-quality gate failed ({workload}, policy={verdict.policy}, code={verdict.code}): {verdict.detail}",
    )
