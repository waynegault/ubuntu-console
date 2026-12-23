"""Wiring tests: surrogate/scoring/telemetry in the GGUF sweep path.

Stubs use captured shapes only: llama-bench JSON rows as parsed by
depth_probe (n_prompt/n_gen/n_depth/avg_ts/stddev_ts) and the
nvidia-smi CSV row the Basalt lane sampler captures
(clocks.sm,clocks.max.sm,temperature.gpu, spaces included).
"""

from __future__ import annotations

import json
import time
from pathlib import Path

import pytest

from tools.autotune.cli import main
from tools.autotune.depth_confirm import Finalist, confirm_finalists_at_depth
from tools.autotune.depth_probe import DepthProbeRecord
from tools.autotune.sweep_wire import (
    SMI_QUERY,
    ClockSampler,
    parse_measured_spec,
    score_depth_record,
    suggest_next_combo,
)
from tools.autotune.telemetry import ProbeTelemetry

SPACE = ["4096:1024", "4096:512", "2048:1024", "2048:512", "1024:256"]


def test_surrogate_suggests_unseen_combo_from_provisional_probes() -> None:
    out = suggest_next_combo(
        SPACE,
        {"4096:1024": 100.0, "1024:256": 80.0},
        seen=["4096:1024", "1024:256", "4096:512"],  # 4096:512 failed: unmeasured
    )
    assert out["recommended"] in {"2048:1024", "2048:512"}
    assert out["certified_used"] == 0
    assert out["provisional_discounted"] == 2
    assert out["unmeasured_ignored"] == 1
    assert out["baseline_tps"] == 90.0  # median of measured, stated


def test_surrogate_no_measurement_no_suggestion() -> None:
    out = suggest_next_combo(SPACE, {}, seen=[])
    assert out["recommended"] is None
    assert suggest_next_combo(SPACE, {"4096:1024": 0.0})["recommended"] is None
    with pytest.raises(ValueError):
        suggest_next_combo(["bogus"], {"bogus": 1.0})
    assert parse_measured_spec("2048:512=99.5") == {"2048:512": 99.5}
    with pytest.raises(ValueError):
        parse_measured_spec("2048:512")


def _rec(test: str, depth: int, mean: float) -> DepthProbeRecord:
    return DepthProbeRecord(
        test=test,
        depth=depth,
        n_prompt=512 if test == "pp" else 0,
        n_gen=0 if test == "pp" else 128,
        mean_tps=mean,
        stddev_tps=0.1,
        reps=3,
        engine_build="b13152",
        engine_commit="abc",
        backends="CUDA",
    )


def _record(telemetry=None, telemetry_for=None):
    table = {
        "base": [_rec("pp", 0, 900.0), _rec("tg", 0, 200.0), _rec("pp", 8192, 700.0), _rec("tg", 8192, 190.0)],
        "q8kv": [_rec("pp", 0, 850.0), _rec("tg", 0, 180.0), _rec("pp", 8192, 720.0), _rec("tg", 8192, 170.0)],
    }
    return confirm_finalists_at_depth(
        "m.gguf",
        [Finalist("base"), Finalist("q8kv")],
        measure=lambda f: table[f.name],
        telemetry=telemetry,
        telemetry_for=telemetry_for,
    )


def test_depth_record_carries_pp_for_scoring() -> None:
    record = _record()
    cand = record["per_depth"]["0"]["candidates"][0]
    assert cand["pp_mean_tps"] == 900.0
    assert record["status"] == "certified"


def test_scoring_missing_headroom_load_flagged_never_invented() -> None:
    scored = score_depth_record(_record())
    assert scored["winners_by_depth"] == {"0": None, "8192": None}
    missing = scored["scoring"]["per_depth"][0]["scores"][0]["missing_objectives"]
    assert set(missing) == {"memory_headroom_bytes", "load_time_s"}
    assert any("not invented" in note for note in scored["notes"])


def test_scoring_with_measured_objectives_names_winner_per_depth() -> None:
    scored = score_depth_record(
        _record(),
        headroom_bytes={"base": 1_000_000, "q8kv": 1_000_000},
        load_time_s={"base": 10.0, "q8kv": 10.0},
    )
    assert scored["winners_by_depth"]["0"] == "base"
    assert scored["depth_disagreement"] is False


def test_scoring_never_upgrades_provisional_or_clamped() -> None:
    clamped = {"base": ProbeTelemetry(status="clamped", low_pct=30, reason="clock clamped")}
    record = _record(telemetry=clamped)
    assert record["status"] == "provisional"
    scored = score_depth_record(record, headroom_bytes=1_000_000, load_time_s=10.0)
    assert scored["winners_by_depth"] == {"0": None, "8192": None}
    reasons = scored["scoring"]["per_depth"][0]["scores"][0]["exclusion_reasons"]
    assert any("provisional" in r for r in reasons)


def test_sampled_telemetry_forces_provisional() -> None:
    record = _record(
        telemetry_for=lambda f: (
            ProbeTelemetry(status="clamped", low_pct=30, reason="clock clamped")
            if f.name == "base"
            else ProbeTelemetry(status="ok")
        )
    )
    assert record["status"] == "provisional"
    assert record["telemetry"]["base"]["status"] == "clamped"


def test_clock_sampler_captured_shape_and_fail_soft() -> None:
    sampler = ClockSampler(interval_s=0.01, runner=lambda: "2900, 3000, 65\n")
    with sampler:
        time.sleep(0.05)
    assert sampler.telemetry.status == "ok"

    # THE QUERY MUST CARRY THE THROTTLE MASK (2026-12-23).  Without column 4 the depth gate
    # judged a window on its clock level alone and refused a row that had just certified with a
    # 56 % thermal share; `sw_thermal_share` is the property the query change exists for.
    assert SMI_QUERY.split(",")[3] == "clocks_throttle_reasons.active", SMI_QUERY
    hot = ClockSampler(interval_s=0.01, runner=lambda: "900, 3000, 74, 0x20\n")
    with hot:
        time.sleep(0.05)
    assert hot.telemetry.status == "thermal", hot.telemetry.reason
    assert hot.telemetry.thermal_pct == 100

    def boom() -> str:
        raise OSError("no nvidia-smi")

    sampler = ClockSampler(interval_s=0.01, runner=boom)
    with sampler:
        time.sleep(0.03)
    assert sampler.telemetry.status == "unknown"
    assert sampler.telemetry.pct_of_max is None


def _stub_llama_bench(tmp_path: Path) -> Path:
    rows = [
        {
            "n_prompt": 512,
            "n_gen": 0,
            "n_depth": d,
            "avg_ts": pp,
            "stddev_ts": 1.0,
            "build_number": 13152,
            "build_commit": "abc",
            "backends": "CUDA",
        }
        for d, pp in ((0, 900.0), (8192, 700.0))
    ] + [
        {
            "n_prompt": 0,
            "n_gen": 128,
            "n_depth": d,
            "avg_ts": tg,
            "stddev_ts": 0.1,
            "build_number": 13152,
            "build_commit": "abc",
            "backends": "CUDA",
        }
        for d, tg in ((0, 200.0), (8192, 190.0))
    ]
    stub = tmp_path / "llama-bench"
    stub.write_text(
        "#!/bin/sh\ncat <<'JSON'\n" + json.dumps(rows) + "\nJSON\n",
        encoding="utf-8",
    )
    stub.chmod(0o755)
    return stub


def test_cli_depth_confirm_score_and_telemetry(tmp_path, capsys) -> None:
    stub = _stub_llama_bench(tmp_path)
    samples = tmp_path / "clocks.csv"
    samples.write_text("\n".join("900,3000,65" for _ in range(20)) + "\n", encoding="utf-8")
    rc = main(
        [
            "depth-confirm",
            "--model",
            "m.gguf",
            "--finalist",
            "base",
            "--finalist",
            "q8kv=-ctk q8_0 -ctv q8_0",
            "--llama-bench",
            str(stub),
            "--score",
            "--telemetry",
            f"base={samples}",
            "--headroom",
            "base=1000000,q8kv=2000000",
            "--load-time",
            "base=10,q8kv=10",
        ]
    )
    record = json.loads(capsys.readouterr().out)
    assert rc == 3  # clamped telemetry: provisional, never certified
    assert record["status"] == "provisional"
    assert record["telemetry"]["base"]["status"] == "clamped"
    assert "scoring" in record
    assert record["scoring"]["winners_by_depth"] == {"0": None, "8192": None}


def test_cli_surrogate_next(capsys) -> None:
    rc = main(
        [
            "surrogate-next",
            "--space",
            ",".join(SPACE),
            "--measured",
            "4096:1024=100,1024:256=80",
            "--seen",
            "4096:1024,1024:256",
        ]
    )
    assert rc == 0
    assert capsys.readouterr().out.strip() in SPACE[1:4]
    assert main(["surrogate-next", "--space", "bogus"]) == 1


def test_sweep_shell_wiring() -> None:
    root = Path(__file__).resolve().parent.parent
    sweep = (root / "scripts" / "autotune-model.sh").read_text(encoding="utf-8")
    assert "__autotune_surrogate_next_combo" in sweep
    assert "LLM_AUTOTUNE_SURROGATE_PROBES" in sweep
    assert "__autotune_depth_confirm_finalists" in sweep
    assert "autotune-depth-confirm.json" in sweep
    assert "LLM_AUTOTUNE_DEPTH_CONFIRM" in sweep
    helper = (root / "scripts" / "11b-llm-autotune.sh").read_text(encoding="utf-8")
    assert "surrogate-next" in helper
    assert "--score" in helper
    assert "--sample-telemetry" in helper


def test_depth_confirm_called_after_full_path_save() -> None:
    """v253: depth-confirm must not live only in the early-keep branch.

    Hardware 2026-12-19: models 1/2 took the full path and no
    depth-confirm ran, despite v247 claiming "after the save".
    Pin a call site after the full-path Summary & save, outside the
    early-keep block (which exits before Phases 3-6).
    """
    root = Path(__file__).resolve().parent.parent
    sweep = (root / "scripts" / "autotune-model.sh").read_text(encoding="utf-8")
    calls = [i for i in range(len(sweep)) if sweep.startswith("    _autotune_depth_confirm_advisory\n", i)]
    assert len(calls) >= 2, "expected early-keep AND full-path call sites"
    early = sweep.index("__autotune_should_keep_certified_early")
    early_exit = sweep.index("    exit 0\nfi", early)
    full_summary = sweep.rindex("Summary & save")
    assert any(early < c < early_exit for c in calls), "early-keep call missing"
    assert any(c > full_summary for c in calls), "no depth-confirm call after the full-path save"
