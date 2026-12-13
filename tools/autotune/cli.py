"""CLI entry point exposing ``tools.autotune`` helpers to shell orchestrators."""

from __future__ import annotations

import argparse
import logging
import re
import sys
from collections.abc import Sequence
from pathlib import Path

from tools.autotune.clocks import (
    bus_trend,
    clamp_evidence,
    clock_state_from_samples,
    clock_throttle_from_samples,
    clock_verdict,
    position_drift,
    sample_spread,
)
from tools.autotune.failures import classify_failure, failure_label
from tools.autotune.http_probe import (
    bench_preflight_step,
    bench_request_once,
    build_ttft_payload,
    task_quality_probe,
    ttft_preflight,
    ttft_stream_probe,
)
from tools.autotune.sizing import (
    anchors,
    combos,
    engram_off_fits,
    kv_bytes_per_element,
    moe_descent_next,
    oom_remedy,
    reasoning_flags,
)
from tools.autotune.result import build_autotune_result, write_autotune_result
from tools.autotune.verdicts import (
    beam_anchors_flat,
    beam_round_improved,
    collapse_verdict,
    measurement_verdict,
    spec_monotonic_stop,
)
from tools.llm_client import LLMClientError

logger = logging.getLogger(__name__)

_FLOAT_RE = re.compile(r"^[0-9]+(\.[0-9]+)?$")
_INT_RE = re.compile(r"^[0-9]+$")


def _parse_nonneg_int(raw: str, default: int) -> int:
    """Parse non-negative integer string, falling back to *default* when malformed."""
    return int(raw) if _INT_RE.match(raw) else default


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="tools.autotune", description="Typed autotune decision & probe helpers")
    sub = parser.add_subparsers(dest="command", required=True)

    p_cs = sub.add_parser("clock-state", help="Compute SM drift, pct-of-max, temp median, SM median from CSV")
    p_cs.add_argument("file", nargs="?", default="", help="Sample CSV path")

    p_ct = sub.add_parser("clock-throttle", help="Detect SW thermal slowdown bit 0x20 in CSV samples")
    p_ct.add_argument("file", nargs="?", default="", help="Sample CSV path")

    p_ce = sub.add_parser("clamp-evidence", help="Detect hardware clamp evidence in low-clock samples")
    p_ce.add_argument("--floor", default="60", help="SM clock floor percentage")
    p_ce.add_argument("--power-w", default="0", help="Optional clamp wattage threshold")
    p_ce.add_argument("file", nargs="?", default="", help="Sample CSV path")

    p_bt = sub.add_parser("bus-trend", help="Compute memory-bus utilization half-median spread pct")
    p_bt.add_argument("file", nargs="?", default="", help="Sample CSV path")

    p_cv = sub.add_parser("clock-verdict", help="Evaluate clock floor / trend / ok / unknown verdict")
    p_cv.add_argument("--floor", default="60", help="SM clock floor percentage")
    p_cv.add_argument("--tol", default="10", help="Plateau drift tolerance percentage")
    p_cv.add_argument("drift", nargs="?", default="", help="SM drift percentage")
    p_cv.add_argument("ofmax", nargs="?", default="", help="SM pct of max")
    p_cv.add_argument("clamp", nargs="?", default="", help="Clamp flag (0/1/empty)")
    p_cv.add_argument("bus", nargs="?", default="", help="Memory bus trend percentage")

    p_ss = sub.add_parser("sample-spread", help="Compute full and trimmed spread pct for probe TPS values")
    p_ss.add_argument("values", nargs="*", help="Probe TPS values")

    p_pd = sub.add_parser("position-drift", help="Compute (max-min)/max*100 between two positions")
    p_pd.add_argument("p1", nargs="?", default="", help="Position 1 TPS")
    p_pd.add_argument("p2", nargs="?", default="", help="Position 2 TPS")

    p_mv = sub.add_parser("measurement-verdict", help="Evaluate load/PSI/CI certification gate")
    p_mv.add_argument("--psi-max", default="10", help="CPU pressure threshold percentage")
    p_mv.add_argument("load", nargs="?", default="", help="1-minute load average")
    p_mv.add_argument("cores", nargs="?", default="", help="CPU core count")
    p_mv.add_argument("allow", nargs="?", default="0", help="Allow contended (0/1)")
    p_mv.add_argument("force", nargs="?", default="0", help="Force flag (0/1)")
    p_mv.add_argument("psi", nargs="?", default="", help="CPU pressure avg10")
    p_mv.add_argument("ci", nargs="?", default="", help="Active CI worker count")

    p_col = sub.add_parser("collapse-verdict", help="Check if recorded TPS collapsed >= 2x")
    p_col.add_argument("recorded", nargs="?", default="", help="Recorded TPS")
    p_col.add_argument("measured", nargs="?", default="", help="Measured TPS")

    p_cf = sub.add_parser("classify-failure", help="Classify failed llama-server log")
    p_cf.add_argument("file", nargs="?", default="", help="Log path")

    p_fl = sub.add_parser("failure-label", help="Render operator-facing label for failure class token")
    p_fl.add_argument("--floor", default="60", help="Clock floor pct for card_clamped message")
    p_fl.add_argument("token", nargs="?", default="", help="Classification token")

    p_cb = sub.add_parser("combos", help="Print Phase 1 batch:ubatch candidates highest-first")
    p_cb.add_argument("model_mb", nargs="?", default="0", help="Model size in MiB")
    p_cb.add_argument("host_avail_mb", nargs="?", default="0", help="Available host RAM in MiB")
    p_cb.add_argument("shared", nargs="?", default="0", help="Shared memory flag (0/1)")

    p_an = sub.add_parser("anchors", help="Print Phase 2 anchor batch:ubatch candidates highest-first")
    p_an.add_argument("model_mb", nargs="?", default="0", help="Model size in MiB")
    p_an.add_argument("host_avail_mb", nargs="?", default="0", help="Available host RAM in MiB")
    p_an.add_argument("shared", nargs="?", default="0", help="Shared memory flag (0/1)")

    p_mr = sub.add_parser("moe-descent-next", help="Next --n-cpu-moe step")
    p_mr.add_argument("current", nargs="?", default="", help="Current step")

    p_oom = sub.add_parser("oom-remedy", help="Determine OOM remedy (none/release/experts)")
    p_oom.add_argument("ngl", nargs="?", default="", help="Current ngl")
    p_oom.add_argument("moe_flags", nargs="?", default="0", help="Count of existing MoE flags")
    p_oom.add_argument("has_moe", nargs="?", default="0", help="Model is MoE (0/1)")
    p_oom.add_argument("shared", nargs="?", default="0", help="Shared memory host (0/1)")
    p_oom.add_argument("current_moe", nargs="?", default="", help="Current --n-cpu-moe step")

    p_kv = sub.add_parser("kv-bytes", help="Return bytes per KV cache element")
    p_kv.add_argument("cache_type", nargs="?", default="q8_0", help="KV cache dtype")

    p_ef = sub.add_parser("engram-fits", help="Check whether Engram off-arm fits pool")
    p_ef.add_argument("dev_mib", nargs="?", default="", help="Device weights MiB")
    p_ef.add_argument("kv_mib", nargs="?", default="", help="KV cache MiB")
    p_ef.add_argument("pool_mib", nargs="?", default="", help="Pool MiB")
    p_ef.add_argument("margin_mib", nargs="?", default="512", help="Margin MiB")

    p_bf = sub.add_parser("beam-anchors-flat", help="Exit 0 and print min|max if anchors lie within flat_pct")
    p_bf.add_argument("flat_pct", nargs="?", default="5", help="Flatness tolerance percentage")
    p_bf.add_argument("values", nargs="*", help="Anchor TPS values")

    p_bi = sub.add_parser("beam-round-improved", help="Exit 0 if after beats before by > min_gain_pct")
    p_bi.add_argument("before", nargs="?", default="0", help="Before TPS")
    p_bi.add_argument("after", nargs="?", default="0", help="After TPS")
    p_bi.add_argument("min_gain_pct", nargs="?", default="2", help="Min gain pct")

    p_sm = sub.add_parser("spec-monotonic-stop", help="Exit 0 if larger draft block lost >5 pct TPS and acceptance")
    p_sm.add_argument("best_tps", nargs="?", default="0")
    p_sm.add_argument("best_rate", nargs="?", default="0")
    p_sm.add_argument("cur_tps", nargs="?", default="0")
    p_sm.add_argument("cur_rate", nargs="?", default="0")

    p_br = sub.add_parser("bench-request", help="Run one completion probe, parse timings, query /props")
    p_br.add_argument("--url", required=True)
    p_br.add_argument("--payload", required=True)
    p_br.add_argument("--timeout", type=float, required=True)
    p_br.add_argument("--mode", required=True)
    p_br.add_argument("--metrics", required=True)
    p_br.add_argument("--served-ctx", required=True)
    p_br.add_argument("--acc-len", default="0")
    p_br.add_argument("--acc-rate", default="0")
    p_br.add_argument("--spec-block", type=int, default=0)

    p_tp = sub.add_parser("ttft-preflight", help="Run 1-token chat completion readiness check")
    p_tp.add_argument("--url", required=True)
    p_tp.add_argument("--timeout", type=float, default=5.0)

    p_tb = sub.add_parser("build-ttft-payload", help="Build streaming TTFT payload JSON")
    p_tb.add_argument("--tokens", type=int, required=True)
    p_tb.add_argument("--out", required=True)
    p_tb.add_argument("--source", required=True)

    p_ts = sub.add_parser("ttft-stream", help="Run SSE streaming TTFT probe")
    p_ts.add_argument("--url", required=True)
    p_ts.add_argument("--payload", required=True)
    p_ts.add_argument("--start-ns", type=int, required=True)
    p_ts.add_argument("--body", required=True)
    p_ts.add_argument("--timeout", type=float, default=1200.0)

    p_rf = sub.add_parser("reasoning-flags", help="Print reasoning budget flags for model row/arch")
    p_rf.add_argument("--override", default="", help="LLAMA_REASONING_BUDGET override value")
    p_rf.add_argument("row_file", nargs="?", default="", help="Registry file name or path")
    p_rf.add_argument("row_arch", nargs="?", default="", help="Detected model architecture")

    p_bp = sub.add_parser("bench-preflight-step", help="Check completion readiness or decision-model rejection")
    p_bp.add_argument("--url", required=True)
    p_bp.add_argument("--log", default="", help="Optional llama-server log path")
    p_bp.add_argument("--timeout", type=float, default=5.0)

    p_tq = sub.add_parser("task-quality-probe", help="Run deterministic task-quality contract probe")
    p_tq.add_argument("--url", required=True)
    p_tq.add_argument("--workload", required=True, choices=("legal", "agentic"))
    p_tq.add_argument("--prompt", required=True)
    p_tq.add_argument("--timeout", type=float, required=True)

    p_wr = sub.add_parser("write-result", help="Atomically write a validated per-row autotune result file")
    p_wr.add_argument("--out", required=True)
    p_wr.add_argument("--rc", type=int, default=0)
    p_wr.add_argument("--meas-state", default="")
    p_wr.add_argument("--collapse-detail", default="")
    p_wr.add_argument("--preflight-stage", default="preflight")
    p_wr.add_argument("--preflight-class", default="")
    p_wr.add_argument("--preflight-detail", default="")
    p_wr.add_argument("--exit3-reason", default="")
    p_wr.add_argument("--model", default="")
    p_wr.add_argument("--row", default="")
    p_wr.add_argument("--baseline-mode", default="")
    p_wr.add_argument("--baseline-as-of", default="")
    p_wr.add_argument("--baseline-held-mib", default="")
    p_wr.add_argument("--baseline-cap-mib", default="")
    p_wr.add_argument("--baseline-tenants", default="")
    p_wr.add_argument("--baseline-tenant-count", default="")
    p_wr.add_argument("--best-ctx", default="0")
    p_wr.add_argument("--best-b", default="")
    p_wr.add_argument("--best-u", default="")
    p_wr.add_argument("--best-tps", default="")
    p_wr.add_argument("--fail-file", default="")
    p_wr.add_argument("--row-kept-certified", action="store_true")
    p_wr.add_argument("--final-registry-state", default="")
    p_wr.add_argument("--clock-floor", default="60")

    return parser


def main(argv: Sequence[str] | None = None) -> int:
    """Dispatch ``tools.autotune`` subcommands."""
    parser = _build_parser()
    args = parser.parse_args(list(argv) if argv is not None else None)
    cmd = args.command

    if cmd == "clock-state":
        if not args.file:
            return 2
        stats = clock_state_from_samples(Path(args.file))
        if stats is None:
            return 2
        print(f"{stats.drift_pct},{stats.pct_of_max},{stats.temp_med_c},{stats.sm_med_mhz}")
        return 0

    if cmd == "clock-throttle":
        hit = bool(args.file) and clock_throttle_from_samples(Path(args.file))
        print("1" if hit else "0")
        return 0

    if cmd == "clamp-evidence":
        if not args.file:
            return 2
        ev = clamp_evidence(
            Path(args.file),
            floor_pct=_parse_nonneg_int(args.floor, 60),
            clamp_power_w=_parse_nonneg_int(args.power_w, 0),
        )
        if ev is None:
            return 2
        print("1" if ev.clamped else "0")
        return 0

    if cmd == "bus-trend":
        if not args.file:
            return 0
        tr = bus_trend(Path(args.file))
        if tr is not None:
            print(tr)
        return 0

    if cmd == "clock-verdict":
        res = clock_verdict(
            args.drift,
            args.ofmax,
            args.clamp,
            args.bus,
            floor_pct=_parse_nonneg_int(args.floor, 60),
            tol_pct=_parse_nonneg_int(args.tol, 10),
        )
        print(res.verdict, end="")
        return 0

    if cmd == "sample-spread":
        nums: list[float] = []
        for item in args.values:
            if _FLOAT_RE.match(item):
                nums.append(float(item))
            else:
                try:
                    nums.append(float(item))
                except ValueError:
                    # A non-numeric sample is dropped rather than defaulted to 0, which would
                    # silently widen the spread; said at debug so a caller can see the drop.
                    logger.debug("sample-spread dropped a non-numeric sample: %r", item, exc_info=True)
        sp = sample_spread(nums)
        print(f"{sp.full_pct:.2f} {sp.trimmed_pct:.2f}", end="")
        return 0

    if cmd == "position-drift":
        out = position_drift(args.p1, args.p2)
        if out:
            print(out, end="")
        return 0

    if cmd == "measurement-verdict":
        mv = measurement_verdict(
            args.load,
            args.cores,
            args.allow,
            args.force,
            args.psi,
            args.ci,
            psi_max_pct=args.psi_max,
        )
        print(f"{mv.verdict}\n{mv.reason}")
        return 0

    if cmd == "collapse-verdict":
        return 0 if collapse_verdict(args.recorded, args.measured) else 1

    if cmd == "classify-failure":
        token = classify_failure(Path(args.file)) if args.file else "unclassified"
        print(token, end="")
        return 0

    if cmd == "failure-label":
        text = failure_label(args.token, clock_floor_pct=_parse_nonneg_int(args.floor, 60))
        if args.token in {"adapter_degraded", "card_clamped"}:
            print(text)
        else:
            print(text, end="")
        return 0

    if cmd == "combos":
        mb = int(args.model_mb) if _INT_RE.match(args.model_mb) else 0
        host = int(args.host_avail_mb) if _INT_RE.match(args.host_avail_mb) else 0
        for entry in combos(mb, host, args.shared == "1"):
            print(entry)
        return 0

    if cmd == "anchors":
        mb = int(args.model_mb) if _INT_RE.match(args.model_mb) else 0
        host = int(args.host_avail_mb) if _INT_RE.match(args.host_avail_mb) else 0
        for entry in anchors(mb, host, args.shared == "1"):
            print(entry)
        return 0

    if cmd == "moe-descent-next":
        nxt = moe_descent_next(args.current)
        if nxt is None:
            return 1
        print(nxt)
        return 0

    if cmd == "oom-remedy":
        mf = int(args.moe_flags) if _INT_RE.match(args.moe_flags) else 0
        print(oom_remedy(args.ngl, mf, args.has_moe == "1", args.shared == "1", args.current_moe))
        return 0

    if cmd == "kv-bytes":
        print(kv_bytes_per_element(args.cache_type), end="")
        return 0

    if cmd == "engram-fits":
        return engram_off_fits(args.dev_mib, args.kv_mib, args.pool_mib, args.margin_mib)

    if cmd == "beam-anchors-flat":
        pair = beam_anchors_flat(args.flat_pct, args.values)
        if pair is None:
            return 1
        print(f"{pair[0]}|{pair[1]}")
        return 0

    if cmd == "beam-round-improved":
        return 0 if beam_round_improved(args.before, args.after, args.min_gain_pct) else 1

    if cmd == "spec-monotonic-stop":
        return 0 if spec_monotonic_stop(args.best_tps, args.best_rate, args.cur_tps, args.cur_rate) else 1

    if cmd == "bench-request":
        ok, metrics = bench_request_once(
            health_url=args.url,
            payload_path=Path(args.payload),
            timeout_s=args.timeout,
            mode=args.mode,
            acc_len=args.acc_len,
            acc_rate=args.acc_rate,
            spec_block=args.spec_block,
            metrics_path=Path(args.metrics),
            served_ctx_path=Path(args.served_ctx),
        )
        if ok:
            print(f"{metrics.decode_tps:.2f}")
            return 0
        return 1

    if cmd == "ttft-preflight":
        return 0 if ttft_preflight(args.url, timeout_s=args.timeout) else 1

    if cmd == "build-ttft-payload":
        build_ttft_payload(args.tokens, Path(args.out), args.source)
        return 0

    if cmd == "ttft-stream":
        try:
            st = ttft_stream_probe(
                args.url,
                Path(args.payload),
                args.start_ns,
                Path(args.body),
                timeout_s=args.timeout,
            )
        except LLMClientError as exc:
            print(f"[autotune] warning: {exc}", file=sys.stderr)
            return 1
        print(f"{st.ttft_ms}|{st.token_count}")
        return 0

    if cmd == "reasoning-flags":
        for flag in reasoning_flags(args.row_file, args.row_arch, args.override):
            print(flag)
        return 0

    if cmd == "bench-preflight-step":
        log_path = Path(args.log) if args.log else None
        status = bench_preflight_step(args.url, log_path, timeout_s=args.timeout)
        if status == "ready":
            return 0
        if status == "decision_err":
            return 2
        return 1

    if cmd == "task-quality-probe":
        transport_ok, contract_ok, message = task_quality_probe(
            args.url,
            args.workload,
            args.prompt,
            timeout_s=args.timeout,
        )
        print(message)
        if not transport_ok:
            return 3
        return 0 if contract_ok else 1

    if cmd == "write-result":
        result = build_autotune_result(
            rc=args.rc,
            meas_state=args.meas_state,
            collapse_detail=args.collapse_detail,
            preflight_stage=args.preflight_stage,
            preflight_class=args.preflight_class,
            preflight_detail=args.preflight_detail,
            exit3_reason=args.exit3_reason,
            model_file=args.model,
            row_num=args.row,
            baseline_mode=args.baseline_mode,
            baseline_as_of=args.baseline_as_of,
            baseline_held_mib=_parse_nonneg_int(args.baseline_held_mib, 0) if args.baseline_held_mib else None,
            baseline_cap_mib=_parse_nonneg_int(args.baseline_cap_mib, 0) if args.baseline_cap_mib else None,
            baseline_tenants=args.baseline_tenants,
            baseline_tenant_count=(
                _parse_nonneg_int(args.baseline_tenant_count, 0) if args.baseline_tenant_count else None
            ),
            best_ctx=_parse_nonneg_int(args.best_ctx, 0),
            best_b=args.best_b,
            best_u=args.best_u,
            best_tps=args.best_tps,
            fail_file=Path(args.fail_file) if args.fail_file else None,
            row_kept_certified=args.row_kept_certified,
            final_registry_state=args.final_registry_state,
        )
        write_autotune_result(
            Path(args.out),
            result,
            clock_floor_pct=_parse_nonneg_int(args.clock_floor, 60),
        )
        return 0

    return 2
