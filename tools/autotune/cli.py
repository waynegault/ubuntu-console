"""CLI entry point exposing ``tools.autotune`` helpers to shell orchestrators."""

from __future__ import annotations

import argparse
import json
import logging
import re
import sys
import time
from collections.abc import Sequence
from pathlib import Path

from tools.fsutil import atomic_write_text

from tools.autotune.bayesian_cases import (
    append_cases,
    cases_from_depth_record,
    read_cases,
    readiness,
    render_readiness,
)
from tools.autotune.basalt_bench import (
    BasaltBenchError,
    confirm_basalt_candidates,
    probe_endpoint,
)
from tools.autotune.clocks import (
    bus_trend,
    clamp_evidence,
    clock_low_pct,
    clock_state_from_samples,
    clock_throttle_counts_from_samples,
    clock_throttle_from_samples,
    clock_throttle_pct_from_samples,
    NvmlClockSampler,
    clock_verdict,
    collapse_cause,
    nvml_clock_sample,
    position_drift,
    power_trend,
    probe_regime,
    regime_change,
    sample_spread,
)
from tools.autotune.depth_confirm import (
    Finalist,
    confirm_finalists_at_depth,
    find_llama_bench,
    parse_finalist,
)
from tools.autotune.depth_pending import (
    build_pending,
    clear_pending,
    load_pending,
    validate_pending,
    write_pending,
)
from tools.autotune.depth_probe import DepthProbeError, DepthProbeRecord, parse_depths, run_depth_probe
from tools.autotune.estimate import (
    RowReading,
    calibrate_bandwidth,
    classify,
    decode_ceiling,
    gb_per_s_to_bytes_per_s,
    gib_to_bytes,
    kv_ceiling_tokens,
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
from tools.autotune.history import SecondPosition, append_record, build_record
from tools.autotune.ledger import aggregate, log_paths, parse_log, render
from tools.autotune.sizing import (
    anchors,
    combos,
    engram_off_fits,
    ctx_that_kv_affords,
    kv_bytes_per_element,
    moe_descent_next,
    oom_remedy,
    reasoning_flags,
)
from tools.autotune.result import build_autotune_result, write_autotune_result
from tools.autotune.retro import (
    backtest_gate,
    load_registry,
    render_report,
    report_as_dict,
    report_json,
    scan_logs,
)
from tools.autotune.sweep_wire import (
    ClockSampler,
    parse_fits_spec,
    parse_measured_spec,
    parse_name_float_spec,
    score_depth_record,
    suggest_next_combo,
)
from tools.autotune.telemetry import ProbeTelemetry, telemetry_from_samples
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

    sub.add_parser(
        "clock-sample",
        help="One NVML clock sample CSV row (exit 2 when NVML is unavailable)",
    )
    p_cstream = sub.add_parser(
        "clock-sample-stream",
        help="Stream NVML clock sample CSV rows until killed (exit 2 when NVML is unavailable)",
    )
    p_cstream.add_argument("--interval", default="0.5", help="Seconds between samples")

    p_ct = sub.add_parser("clock-throttle", help="Detect SW thermal slowdown bit 0x20 in CSV samples")
    p_ct.add_argument("file", nargs="?", default="", help="Sample CSV path")

    p_cts = sub.add_parser(
        "clock-throttle-share",
        help="Share of samples carrying SW thermal slowdown bit 0x20: prints throttled|total|pct",
    )
    p_cts.add_argument("file", nargs="?", default="", help="Sample CSV path")

    p_cl = sub.add_parser(
        "clock-low",
        help="10th percentile of SM clock as pct of max, over the working stretch (v231)",
    )
    p_cl.add_argument("--floor", default="60", help="SM clock floor percentage the working stretch starts at")
    p_cl.add_argument("file", nargs="?", default="", help="Sample CSV path")

    p_ce = sub.add_parser("clamp-evidence", help="Detect hardware clamp evidence in low-clock samples")
    p_ce.add_argument("--floor", default="60", help="SM clock floor percentage")
    p_ce.add_argument("--power-w", default="0", help="Optional clamp wattage threshold")
    p_ce.add_argument(
        "--share",
        default="50",
        help="Percent of below-floor samples that must carry the cap bit (v230)",
    )
    p_ce.add_argument(
        "--evidence",
        action="store_true",
        help="Print the two shares to stderr (the caller asks once per window, v237)",
    )
    p_ce.add_argument("file", nargs="?", default="", help="Sample CSV path")

    p_bt = sub.add_parser("bus-trend", help="Compute memory-bus utilization half-median spread pct")
    p_bt.add_argument("file", nargs="?", default="", help="Sample CSV path")

    p_pt = sub.add_parser("power-trend", help="Half-median spread pct of power.draw over a window")
    p_pt.add_argument("file", nargs="?", default="", help="Sample CSV path")

    p_pr = sub.add_parser("probe-regime", help="Name one probe window's clock regime")
    p_pr.add_argument("--floor", default="60", help="SM clock floor percentage")
    p_pr.add_argument("low", nargs="?", default="", help="Low end of the window (%% of max)")

    p_rc = sub.add_parser("regime-change", help="Compare two probes' regimes")
    p_rc.add_argument("earlier", nargs="?", default="", help="probe-regime of the earlier probe")
    p_rc.add_argument("later", nargs="?", default="", help="probe-regime of the later probe")

    p_cc = sub.add_parser("collapse-cause", help="Judge a >=2x tps ratio from the probes' regimes")
    p_cc.add_argument("earlier", nargs="?", default="", help="regime of the earlier probe")
    p_cc.add_argument("later", nargs="?", default="", help="regime of the later probe")

    p_cv = sub.add_parser("clock-verdict", help="Evaluate clock floor / trend / ok / unknown verdict")
    p_cv.add_argument("--floor", default="60", help="SM clock floor percentage")
    p_cv.add_argument("--tol", default="10", help="Plateau drift tolerance percentage")
    p_cv.add_argument("drift", nargs="?", default="", help="SM drift percentage")
    p_cv.add_argument("ofmax", nargs="?", default="", help="SM pct of max")
    p_cv.add_argument("clamp", nargs="?", default="", help="Clamp flag (0/1/empty)")
    p_cv.add_argument("bus", nargs="?", default="", help="Memory bus trend percentage")
    p_cv.add_argument(
        "low",
        nargs="?",
        default="",
        help="Low end of the window as pct of max clock (10th percentile); a trend across a "
        "regime boundary still demotes, a wander inside the boosted band does not",
    )

    p_ss = sub.add_parser("sample-spread", help="Compute full and trimmed spread pct for probe TPS values")
    p_ss.add_argument("values", nargs="*", help="Probe TPS values")

    p_pd = sub.add_parser("position-drift", help="Compute (max-min)/max*100 between two positions")
    p_pd.add_argument("p1", nargs="?", default="", help="Position 1 TPS")
    p_pd.add_argument("p2", nargs="?", default="", help="Position 2 TPS")

    p_mv = sub.add_parser("measurement-verdict", help="Evaluate load/PSI/CI certification gate")
    p_mv.add_argument("--psi-max", default="10", help="CPU pressure threshold percentage")
    p_mv.add_argument(
        "--load-frac-max",
        default="50",
        help="Refuse when load exceeds this percent of the cores (v242); 0 disables it",
    )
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

    p_rl = sub.add_parser("roofline", help="Memory-bound decode ceiling for one row (no GPU)")
    p_rl.add_argument("--model-gib", type=float, required=True, help="GGUF file size, GiB (registry size_gb)")
    p_rl.add_argument("--active-gib", type=float, default=None, help="Weights read per token, GiB; omit for dense")
    p_rl.add_argument("--certified-tps", type=float, default=None, help="Certified figure to place on the ceiling")
    p_rl.add_argument("--bandwidth-gb-s", type=float, default=None, help="Bus figure, decimal GB/s")
    p_rl.add_argument("--pool-mib", type=int, default=None, help="Memory available to model + KV, MiB")
    p_rl.add_argument("--kv-bytes-per-token", type=float, default=None, help="KV bytes per token of context")
    p_rl.add_argument("--label", default="", help="Row label carried into the output")

    p_rc = sub.add_parser("roofline-calibrate", help="Lowest bus figure that makes every reading possible")
    p_rc.add_argument(
        "--reading",
        action="append",
        required=True,
        metavar="MODEL_GIB[::ACTIVE_GIB]::TPS",
        help="Repeatable: file GiB, optional active GiB, certified tps",
    )

    p_lg = sub.add_parser("ledger", help="Per-phase launch cost from retained autotune sweep logs")
    p_lg.add_argument("--dir", default="", help="Directory of sweep logs (default: none)")
    p_lg.add_argument("--log", action="append", default=[], help="A single sweep log (repeatable)")

    p_ha = sub.add_parser("history-append", help="Append one certification record to the measurement history")
    p_ha.add_argument("--file", required=True, help="History JSONL path")
    p_ha.add_argument("--model", required=True)
    p_ha.add_argument("--box", default="")
    p_ha.add_argument("--ctx", type=int, required=True)
    p_ha.add_argument("--batch", type=int, required=True)
    p_ha.add_argument("--ubatch", type=int, required=True)
    p_ha.add_argument("--kv", default="")
    p_ha.add_argument("--ngl", default="")
    p_ha.add_argument("--samples", required=True, help="Space-separated decode TPS samples")
    p_ha.add_argument("--spread-pct", default="", help="Trimmed spread pct as recorded by the sweep")
    p_ha.add_argument("--clock-verdict", default="")
    p_ha.add_argument("--clock-pct-of-max", default="")
    p_ha.add_argument("--p2-state", required=True, choices=["measured", "no-figure", "skipped-budget", "not-run"])
    p_ha.add_argument("--p2-tps", default="")
    p_ha.add_argument("--drift-pct", default="")
    p_ha.add_argument("--thermal-pct", default="", help="SW Thermal Slowdown share, percent (v238)")
    p_ha.add_argument("--meas-state", required=True, choices=["certified", "indicative", "thermal-limited"])
    p_ha.add_argument("--workload", default="")
    p_ha.add_argument("--depth", default="", help="Prompt depth of the samples, if known (blank = unrecorded)")
    p_ha.add_argument("--engine-build", default="", help="Engine build provenance, e.g. llama.cpp build id")
    p_ha.add_argument("--group", default="", help="Explicit (box, model, depth) group key; derived when blank")

    p_ef = sub.add_parser("engram-fits", help="Check whether Engram off-arm fits pool")
    p_ef.add_argument("dev_mib", nargs="?", default="", help="Device weights MiB")
    p_ef.add_argument("kv_mib", nargs="?", default="", help="KV cache MiB")
    p_ef.add_argument("pool_mib", nargs="?", default="", help="Pool MiB")
    p_ef.add_argument("margin_mib", nargs="?", default="512", help="Margin MiB")

    p_ck = sub.add_parser(
        "ctx-by-kv",
        help="Largest ctx the KV budget affords (v233): prints the ctx, or 0 when it cannot be priced",
    )
    p_ck.add_argument("budget_mb", nargs="?", default="", help="KV budget MiB")
    p_ck.add_argument("mb_per_1k", nargs="?", default="", help="KV MiB per 1024 tokens")
    p_ck.add_argument("quantum", nargs="?", default="512", help="Round the answer down to this")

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

    p_dp = sub.add_parser("depth-probe", help="Probe a model at context depths via llama-bench -d; JSON lines out")
    p_dp.add_argument("--model", required=True)
    p_dp.add_argument("--depths", default="0,8192")
    p_dp.add_argument("--reps", type=int, default=3)
    p_dp.add_argument("--ngl", type=int, default=None)
    p_dp.add_argument("--extra", default="")
    p_dp.add_argument("--llama-bench", default="llama-bench")

    p_dc = sub.add_parser(
        "depth-confirm",
        help="Probe sweep finalists at context depths and confirm a winner per depth; JSON out",
    )
    p_dc.add_argument("--model", required=True)
    p_dc.add_argument(
        "--finalist",
        action="append",
        required=True,
        help="NAME[=EXTRA llama-bench args], repeatable, e.g. 'q8kv=-ctk q8_0 -ctv q8_0'",
    )
    p_dc.add_argument("--depths", default="0,8192")
    p_dc.add_argument("--reps", type=int, default=3)
    p_dc.add_argument("--rounds", type=int, default=1)
    p_dc.add_argument("--ngl", type=int, default=None)
    p_dc.add_argument("--llama-bench", default="", help="default: $AUTOTUNE_LLAMA_BENCH, PATH, ~/llama.cpp builds")
    p_dc.add_argument("--out", default="", help="also write the JSON record to this file")
    p_dc.add_argument(
        "--telemetry",
        action="append",
        default=[],
        help="NAME=samples.csv clock samples for a finalist, repeatable; clamped forces provisional",
    )
    p_dc.add_argument(
        "--sample-telemetry",
        action="store_true",
        help="sample nvidia-smi clocks during each finalist probe (fail-soft unknown)",
    )
    p_dc.add_argument("--smi", default="nvidia-smi", help="nvidia-smi binary for --sample-telemetry")
    p_dc.add_argument(
        "--score",
        action="store_true",
        help="embed multi-objective per-depth scoring (pp/tg/headroom/load) in the record",
    )
    p_dc.add_argument("--headroom", default="", help="NAME=bytes,... measured memory headroom")
    p_dc.add_argument("--load-time", default="", help="NAME=seconds,... measured load time")
    p_dc.add_argument("--fits", default="", help="NAME=yes|no,... measured memory fit")
    p_dc.add_argument(
        "--pending-out",
        default="",
        help="write finalists here BEFORE probing; cleared on completion, "
        "left behind by a kill for depth-confirm-resume",
    )
    p_dc.add_argument("--registry", default="", help="registry path recorded in the pending record for stale-row guard")
    p_dc.add_argument("--box", default="", help="host profile recorded on Bayesian case records")
    p_dc.add_argument(
        "--bayesian-file",
        default="",
        help="append schema-complete Bayesian case records to this JSONL file",
    )

    p_br = sub.add_parser(
        "bayesian-readiness",
        help="Count preregistered Bayesian eligibility per box; never runs validation",
    )
    p_br.add_argument("--file", required=True, help="Bayesian case JSONL path")
    p_br.add_argument("--box", required=True, help="host profile to count, never pooled")
    p_br.add_argument("--json", action="store_true", help="full readiness JSON")

    p_dcr = sub.add_parser(
        "depth-confirm-resume",
        help="Resume a killed depth-confirm from its pending record (no re-autotune)",
    )
    p_dcr.add_argument("--pending", required=True, help="pending record written by depth-confirm --pending-out")
    p_dcr.add_argument("--llama-bench", default="", help="override the recorded llama-bench path")

    p_sn = sub.add_parser(
        "surrogate-next",
        help="Suggest the next Phase 2 batch:ubatch combo by GP/EI over measured quick probes",
    )
    p_sn.add_argument("--space", required=True, help="comma list of batch:ubatch combos")
    p_sn.add_argument("--measured", default="", help="combo=tps,... provisional quick probes")
    p_sn.add_argument("--seen", default="", help="comma list of combos already attempted")
    p_sn.add_argument("--json", action="store_true", help="full ranking JSON instead of the combo")

    p_bp2 = sub.add_parser(
        "basalt-probe",
        help="Probe a serving Basalt endpoint at depths; JSON records out",
    )
    p_bp2.add_argument("--port", type=int, default=18095)
    p_bp2.add_argument("--depths", default="0,8192")
    p_bp2.add_argument("--reps", type=int, default=3)
    p_bp2.add_argument("--engine", choices=("basalt", "fermion"), default="basalt")
    p_bp2.add_argument("--out", default="")

    p_bc = sub.add_parser(
        "basalt-confirm",
        help="Depth-confirm Basalt/Fermion KV candidates from probe JSON files",
    )
    p_bc.add_argument("--candidate", action="append", required=True, help="KV=probe.json[,samples.csv], repeatable")
    p_bc.add_argument("--ctx", type=int, default=32768)
    p_bc.add_argument("--engine", choices=("basalt", "fermion"), default="basalt")
    p_bc.add_argument("--out", default="")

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

    p_rt = sub.add_parser("retro", help="Retrospective: spread floor, position drift, gate replay")
    p_rt.add_argument("--registry", default="", help="Registry path (pipe-delimited)")
    p_rt.add_argument("--logs", default="", help="Directory of sweep logs to pool")
    p_rt.add_argument("--strict-spread", default="10", help="p1-alone trimmed-spread bound, pct")
    p_rt.add_argument("--floor", default="10", help="tps floor in force for these rows")
    p_rt.add_argument("--drift-bound", default="25", help="drift demotion bound, pct")
    p_rt.add_argument("--min-n", default="10", help="Rows below which a conclusion is withheld")
    p_rt.add_argument("--json", action="store_true", help="Machine-readable output")

    return parser


def _dispatch_depth_confirm(args: argparse.Namespace) -> int:
    """Probe finalists at depth; pending record survives a kill."""
    try:
        finalists = [parse_finalist(f) for f in args.finalist]
        depths = parse_depths(args.depths)
        executable = find_llama_bench(args.llama_bench)
        supplied_telemetry = {}
        for spec in args.telemetry:
            name, sep, samples = spec.partition("=")
            if not sep or not name.strip():
                raise ValueError("--telemetry must be NAME=samples.csv")
            supplied_telemetry[name.strip()] = telemetry_from_samples(samples.strip() or None)
        sampled: dict[str, ProbeTelemetry] = {}
        measure = None
        telemetry_for = None
        if args.sample_telemetry:

            def measure(finalist: Finalist) -> list[DepthProbeRecord]:
                sampler = ClockSampler(smi=args.smi)
                try:
                    with sampler:
                        return run_depth_probe(
                            args.model,
                            depths=depths,
                            reps=args.reps,
                            ngl=args.ngl,
                            extra=finalist.extra,
                            executable=executable,
                        )
                finally:
                    sampled[finalist.name] = sampler.telemetry

            def telemetry_for(finalist: Finalist) -> ProbeTelemetry | None:
                return sampled.get(finalist.name)

        if getattr(args, "pending_out", ""):
            write_pending(
                args.pending_out,
                build_pending(
                    model=args.model,
                    finalists=list(args.finalist),
                    depths=args.depths,
                    reps=args.reps,
                    rounds=args.rounds,
                    ngl=args.ngl,
                    score=bool(args.score),
                    sample_telemetry=bool(args.sample_telemetry),
                    llama_bench=args.llama_bench,
                    out=args.out,
                    registry=getattr(args, "registry", "") or "",
                    box=getattr(args, "box", "") or "",
                    bayesian_file=getattr(args, "bayesian_file", "") or "",
                ),
            )
        _dc_started = time.monotonic()

        def _dc_progress(message: str) -> None:
            print(
                f"[autotune] {message} (elapsed {time.monotonic() - _dc_started:.0f}s)",
                file=sys.stderr,
                flush=True,
            )

        depth_record = confirm_finalists_at_depth(
            args.model,
            finalists,
            depths=depths,
            reps=args.reps,
            rounds=args.rounds,
            ngl=args.ngl,
            executable=executable,
            measure=measure,
            telemetry=supplied_telemetry or None,
            telemetry_for=telemetry_for,
            progress=_dc_progress,
        )
        if args.score:
            try:
                depth_record["scoring"] = score_depth_record(
                    depth_record,
                    headroom_bytes=parse_name_float_spec(args.headroom, label="headroom") or None,
                    load_time_s=parse_name_float_spec(args.load_time, label="load-time") or None,
                    fits_memory=parse_fits_spec(args.fits) or None,
                )
            except ValueError as exc:
                # Scoring unavailable is named, never invented, and
                # never upgrades or downgrades the depth verdict.
                depth_record["scoring"] = {"status": "unavailable", "reason": str(exc)}
    except (DepthProbeError, ValueError) as exc:
        print(f"[autotune] depth-confirm failed: {exc}", file=sys.stderr)
        return 1
    if getattr(args, "bayesian_file", ""):
        appended = append_cases(
            args.bayesian_file,
            cases_from_depth_record(depth_record, box=getattr(args, "box", "") or ""),
        )
        print(
            f"[autotune] bayesian cases appended: {appended} -> {args.bayesian_file}",
            file=sys.stderr,
        )
    text = json.dumps(depth_record, sort_keys=True)
    print(text)
    if args.out:
        atomic_write_text(args.out, text + "\n")
    # A written record completes the probe: the pending record has
    # done its job.  A kill never reaches here, so it survives.
    if getattr(args, "pending_out", "") and not depth_record.get("errors"):
        clear_pending(args.pending_out)
    elif getattr(args, "pending_out", ""):
        print(
            f"[autotune] probe errors recorded; pending kept for resume: {args.pending_out}",
            file=sys.stderr,
        )
    # 0 = certified at depth; 3 = provisional (see provisional_reasons).
    # The sweep must not treat 3 as certification.
    return 0 if depth_record["status"] == "certified" else 3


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

    if cmd == "clock-sample":
        row = nvml_clock_sample()
        if row is None:
            return 2
        print(row)
        return 0

    if cmd == "clock-sample-stream":
        # The bench sampler's loaded window: nvidia-smi hangs under a
        # sustained decode on the Dell (measured 2026-12-28) while NVML
        # answers in ~0.02 s, so the stream is one long-lived process
        # printing flushed rows until the bench kills it.  Exit 2 with
        # no output when NVML is absent, so the caller falls back to
        # nvidia-smi instead of judging an empty window.
        try:
            sampler = NvmlClockSampler()
        except OSError:
            return 2
        interval = float(args.interval) if _FLOAT_RE.match(args.interval) else 0.5
        try:
            while True:
                row = sampler.sample()
                if row is not None:
                    print(row, flush=True)
                time.sleep(interval)
        except KeyboardInterrupt:
            return 0
        finally:
            sampler.close()

    if cmd == "clock-throttle":
        hit = bool(args.file) and clock_throttle_from_samples(Path(args.file))
        print("1" if hit else "0")
        return 0

    if cmd == "clock-throttle-share":
        if not args.file:
            return 2
        throttled, total = clock_throttle_counts_from_samples(Path(args.file))
        pct = clock_throttle_pct_from_samples(Path(args.file))
        print(f"{throttled}|{total}|{pct}")
        return 0

    if cmd == "clock-low":
        # 2 with no output when the window is unreadable or holds fewer than two samples, so
        # the caller keeps its strict handling rather than judging an absent signal (v231).
        if not args.file:
            return 2
        low = clock_low_pct(Path(args.file), floor_pct=_parse_nonneg_int(args.floor, 60))
        if low is None:
            return 2
        print(low)
        return 0

    if cmd == "clamp-evidence":
        if not args.file:
            return 2
        ev = clamp_evidence(
            Path(args.file),
            floor_pct=_parse_nonneg_int(args.floor, 60),
            clamp_power_w=_parse_nonneg_int(args.power_w, 0),
            share_pct=_parse_nonneg_int(args.share, 50),
        )
        if ev is None:
            return 2
        print("1" if ev.clamped else "0")
        # The shares go to stderr only when the caller asks (v237).  Measured 2026-12-16 01:41:
        # the same window was judged twice and this line printed twice, identically, so the log
        # read "27 of 91 samples below the floor, 27 of 27 carrying a cap bit" back to back — a
        # repeated line looks like a second measurement, which is the opposite of evidence.
        if args.evidence:
            print(
                f"clamp evidence: {ev.low_clock_samples} of {ev.sample_count} samples below the floor,"
                f" {ev.clamped_samples} of {ev.low_clock_samples} carrying a cap bit",
                file=sys.stderr,
            )
        return 0

    if cmd == "bus-trend":
        if not args.file:
            return 0
        tr = bus_trend(Path(args.file))
        if tr is not None:
            print(tr)
        return 0

    if cmd == "power-trend":
        if not args.file:
            return 0
        trend = power_trend(Path(args.file))
        if trend is not None:
            print(trend)
        return 0

    if cmd == "probe-regime":
        print(probe_regime(args.low, floor_pct=_parse_nonneg_int(args.floor, 60)), end="")
        return 0

    if cmd == "regime-change":
        print(regime_change(args.earlier, args.later), end="")
        return 0

    if cmd == "collapse-cause":
        print(collapse_cause(args.earlier, args.later), end="")
        return 0

    if cmd == "clock-verdict":
        res = clock_verdict(
            args.drift,
            args.ofmax,
            args.clamp,
            args.bus,
            args.low,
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
            load_frac_max_pct=args.load_frac_max,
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

    if cmd == "ctx-by-kv":
        # Prints the largest ctx the KV budget affords, or 0 when it cannot be priced; the
        # caller leaves its ceiling alone on 0 rather than guessing one (v233).
        print(ctx_that_kv_affords(args.budget_mb, args.mb_per_1k, args.quantum), end="")
        return 0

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

    if cmd == "depth-probe":
        try:
            records = run_depth_probe(
                args.model,
                depths=parse_depths(args.depths),
                reps=args.reps,
                ngl=args.ngl,
                extra=args.extra,
                executable=args.llama_bench,
            )
        except (DepthProbeError, ValueError) as exc:
            print(f"[autotune] depth-probe failed: {exc}", file=sys.stderr)
            return 1
        for probe_record in records:
            print(json.dumps(probe_record.as_dict(), sort_keys=True))
        return 0

    if cmd == "surrogate-next":
        try:
            suggestion = suggest_next_combo(
                [c.strip() for c in args.space.split(",") if c.strip()],
                parse_measured_spec(args.measured),
                seen=[c.strip() for c in args.seen.split(",") if c.strip()],
            )
        except ValueError as exc:
            print(f"[autotune] surrogate-next failed: {exc}", file=sys.stderr)
            return 1
        if args.json:
            print(json.dumps(suggestion, sort_keys=True))
        elif suggestion["recommended"]:
            print(suggestion["recommended"])
        return 0

    if cmd == "depth-confirm":
        return _dispatch_depth_confirm(args)

    if cmd == "bayesian-readiness":
        try:
            report = readiness(read_cases(args.file), box=args.box)
        except ValueError as exc:
            print(f"[autotune] bayesian-readiness failed: {exc}", file=sys.stderr)
            return 2
        print(json.dumps(report, sort_keys=True) if args.json else render_readiness(report))
        return 0

    if cmd == "depth-confirm-resume":
        # Rebuild the depth-confirm invocation from the pending record a
        # killed probe left behind.  Stale guards first: a changed model
        # file or registry row refuses, naming the reason, rather than
        # probing finalists measured against a different row.
        try:
            pending = load_pending(args.pending)
        except (OSError, ValueError) as exc:
            print(f"[autotune] depth-confirm-resume failed: {exc}", file=sys.stderr)
            return 2
        problems = validate_pending(pending)
        if problems:
            for problem in problems:
                print(f"[autotune] depth-confirm-resume refused: {problem}", file=sys.stderr)
            return 2
        print(
            f"[autotune] resuming depth-confirm for {pending['model']} "
            f"({len(pending['finalists'])} finalists, recorded {pending.get('created_at', '?')})",
            file=sys.stderr,
        )
        resume_args = argparse.Namespace(
            model=pending["model"],
            finalist=list(pending["finalists"]),
            depths=pending.get("depths") or "0,8192",
            reps=int(pending.get("reps") or 3),
            rounds=int(pending.get("rounds") or 1),
            ngl=pending.get("ngl"),
            llama_bench=args.llama_bench or pending.get("llama_bench") or "",
            out=pending.get("out") or "",
            telemetry=[],
            sample_telemetry=bool(pending.get("sample_telemetry")),
            smi="nvidia-smi",
            score=bool(pending.get("score")),
            headroom="",
            load_time="",
            fits="",
            pending_out=args.pending,
            registry=pending.get("registry") or "",
            box=pending.get("box") or "",
            bayesian_file=pending.get("bayesian_file") or "",
        )
        # Re-enter the depth-confirm handler with the rebuilt args; its
        # pending write refreshes the record and completion clears it.
        return _dispatch_depth_confirm(resume_args)

    if cmd == "basalt-probe":
        try:
            records = probe_endpoint(
                f"http://127.0.0.1:{args.port}",
                depths=parse_depths(args.depths),
                reps=args.reps,
                engine=args.engine,
            )
        except (BasaltBenchError, ValueError) as exc:
            print(f"[autotune] basalt-probe failed: {exc}", file=sys.stderr)
            return 1
        text = json.dumps([r.as_dict() for r in records], sort_keys=True)
        print(text)
        if args.out:
            atomic_write_text(args.out, text + "\n")
        return 0

    if cmd == "basalt-confirm":
        try:
            candidates = {}
            telemetry = {}
            for spec in args.candidate:
                kv, _, rest = spec.partition("=")
                probe_path, _, samples = rest.partition(",")
                rows = json.loads(Path(probe_path).read_text(encoding="utf-8"))
                candidates[kv] = [DepthProbeRecord(**row) for row in rows]
                telemetry[kv] = telemetry_from_samples(samples or None)
            basalt_record = confirm_basalt_candidates(
                candidates,
                ctx=args.ctx,
                telemetry=telemetry,
                engine=args.engine,
            )
        except Exception as exc:  # noqa: BLE001 - named refusal, never a basalt_record
            print(f"[autotune] basalt-confirm failed: {exc}", file=sys.stderr)
            return 1
        text = json.dumps(basalt_record, sort_keys=True)
        print(text)
        if args.out:
            atomic_write_text(args.out, text + "\n")
        return 0 if basalt_record["status"] == "certified" else 3

    if cmd == "roofline":
        reading = RowReading(
            label=args.label,
            model_bytes=gib_to_bytes(args.model_gib),
            active_bytes=gib_to_bytes(args.active_gib) if args.active_gib is not None else None,
            certified_tps=args.certified_tps,
        )
        if args.bandwidth_gb_s is None:
            print("roofline needs --bandwidth-gb-s (calibrate it from certified rows first)", file=sys.stderr)
            return 2
        ceiling = decode_ceiling(reading, gb_per_s_to_bytes_per_s(args.bandwidth_gb_s))
        print(f"bytes_per_token={ceiling.bytes_per_token}")
        print(f"active_source={ceiling.active_source}")
        print(f"decode_tps_ceiling={ceiling.decode_tps_ceiling}")
        if ceiling.certified_tps is not None:
            print(f"certified_tps={ceiling.certified_tps}")
            print(f"pct_of_ceiling={ceiling.pct_of_ceiling}")
            print(f"verdict={classify(ceiling).verdict}")
        if args.pool_mib is not None and args.kv_bytes_per_token is not None:
            tokens = kv_ceiling_tokens(
                args.pool_mib * 1024 * 1024,
                reading.model_bytes,
                args.kv_bytes_per_token,
            )
            print(f"kv_ceiling_tokens={tokens}")
        return 0

    if cmd == "roofline-calibrate":
        readings: list[RowReading] = []
        for spec in args.reading:
            parts = spec.split("::")
            if len(parts) not in (2, 3):
                print(f"bad --reading {spec!r}: expected MODEL_GIB[::ACTIVE_GIB]::TPS", file=sys.stderr)
                return 2
            try:
                model_gib = float(parts[0])
                active_gib = float(parts[1]) if len(parts) == 3 else None
                certified = float(parts[-1])
            except ValueError:
                print(f"bad --reading {spec!r}: numbers required", file=sys.stderr)
                return 2
            readings.append(
                RowReading(
                    label=spec,
                    model_bytes=gib_to_bytes(model_gib),
                    active_bytes=gib_to_bytes(active_gib) if active_gib is not None else None,
                    certified_tps=certified,
                )
            )
        bandwidth = calibrate_bandwidth(readings)
        print(f"bandwidth_bytes_per_s={bandwidth:.1f}")
        print(f"bandwidth_gb_s={bandwidth / 1_000_000_000.0:.2f}")
        return 0

    if cmd == "ledger":
        explicit = [Path(item) for item in args.log]
        if not explicit and not args.dir:
            print("ledger needs --dir <sweep log dir> or --log <file>", file=sys.stderr)
            return 2
        paths = log_paths(Path(args.dir), explicit)
        if not paths:
            print(f"no sweep logs found under {args.dir}", file=sys.stderr)
            return 2
        ledgers = [parse_log(path) for path in paths]
        for ledger in ledgers:
            print(render(ledger))
            print("")
        print(render(aggregate(ledgers)))
        return 0

    if cmd == "history-append":
        try:
            samples = [float(value) for value in args.samples.split()]
        except ValueError:
            print("--samples must be space-separated numbers", file=sys.stderr)
            return 2
        # A NON-NUMERIC FIGURE IS A REFUSAL, NOT A CRASH (measured 2026-12-28).  On rows 10 and
        # 17 of that day's sweep the caller captured a spread note instead of a number into its
        # p2 tps, so `float(args.p2_tps)` raised ValueError out of main() and the whole history
        # record was lost behind a traceback ("could not convert string to float: '  note: sample
        # spread 22.05% …'").  Both rows are absent from autotune-history.jsonl for that reason.
        # Naming the offending argument makes the sweep log say WHICH value was poisoned rather
        # than leaving a five-frame traceback to be read back out of the log.
        for _flag, _raw in (
            ("--p2-tps", args.p2_tps),
            ("--drift-pct", args.drift_pct),
            ("--spread-pct", args.spread_pct),
            ("--thermal-pct", args.thermal_pct),
            ("--clock-pct-of-max", args.clock_pct_of_max),
        ):
            if _raw and _raw.strip():
                try:
                    float(_raw)
                except ValueError:
                    print(
                        f"history-append refused: {_flag} is not a number: {_raw.strip()[:120]!r}",
                        file=sys.stderr,
                    )
                    return 2
        second = SecondPosition(
            state=args.p2_state,
            tps=float(args.p2_tps) if args.p2_tps else None,
            drift_pct=float(args.drift_pct) if args.drift_pct else None,
        )
        history_record = build_record(
            model=args.model,
            box=args.box,
            ctx=args.ctx,
            batch=args.batch,
            ubatch=args.ubatch,
            kv=args.kv,
            ngl=args.ngl,
            workload=args.workload,
            samples=samples,
            spread_pct=float(args.spread_pct) if args.spread_pct else None,
            clock_verdict=args.clock_verdict,
            clock_pct_of_max=int(args.clock_pct_of_max) if args.clock_pct_of_max else None,
            thermal_pct=int(args.thermal_pct) if args.thermal_pct else None,
            second_position=second,
            meas_state=args.meas_state,
            depth=int(args.depth) if args.depth else None,
            engine_build=args.engine_build,
            group=args.group,
        )
        append_record(args.file, history_record)
        print(f"history: appended {args.file} (median {history_record.median} tps, p2 {second.state})")
        return 0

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

    if cmd == "retro":
        if not args.registry:
            print("[autotune] retro needs --registry", file=sys.stderr)
            return 2
        rows = load_registry(Path(args.registry))
        logs = scan_logs(Path(args.logs)) if args.logs else []
        backtest = backtest_gate(
            rows,
            strict_spread_pct=float(args.strict_spread),
            floor_tps=float(args.floor),
            drift_bound_pct=float(args.drift_bound),
        )
        if args.json:
            print(
                report_json(
                    report_as_dict(
                        registry_path=Path(args.registry),
                        rows=rows,
                        logs=logs,
                        backtest=backtest,
                    )
                )
            )
            return 0
        print(
            render_report(
                registry_path=Path(args.registry),
                rows=rows,
                logs=logs,
                backtest=backtest,
                min_n=_parse_nonneg_int(args.min_n, 10),
            )
        )
        return 0

    return 2
