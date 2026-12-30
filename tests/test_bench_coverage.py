"""Hermetic tests for tools/bench_coverage.py.

The falsifiers: an unmeasured row must read as unmeasured (never 0), an
artefact row from before a renumber must count as unmatched (never attach
to whoever now holds its number), a shared name must not merge two quant
rows, and an empty latest eval must be reported as empty beside the
latest non-empty one.
"""

from __future__ import annotations

import json
from pathlib import Path

from tools.bench_coverage import build_report, main, render_text

HEADER = (
    "#|name|file|size_gb|quant_cache|arch|gpu_layers|gguf_ctx|ctx|threads|batch|ubatch|"
    "parallel|fit_target_mb|backend|mmap_mode|flash_attn|tps|autotuned|is_default|in_vram|"
    "prefill_tps|p2_ctx|p2_batch|p2_ubatch|p2_tps|p2_prefill|spec_type|spec_draft_model|"
    "spec_draft_n_max|spec_draft_ngl|spec_draft_device|spec_accept_len|workload|ttft_ms|"
    "bench_ctx|bench_max_chunks|bench_avg_prompt_tokens|repeat_penalty|repeat_last_n|"
    "meas_load|meas_n|meas_spread_pct|meas_drift_pct|meas_state|ctx_policy|llama_build|"
    "llama_build_prev|gpu_carve|moe_placement|engram|pack_sha256|spec_draft_sampling"
)


def _row(num: int, name: str, file: str, backend: str, tps: str, meas: str) -> str:
    fields = [""] * 53
    fields[0] = str(num)
    fields[1] = name
    fields[2] = file
    fields[14] = backend
    fields[17] = tps
    fields[44] = meas
    return "|".join(fields)


def _fixture(tmp_path: Path) -> tuple[Path, Path]:
    registry = tmp_path / "models.conf"
    registry.write_text(
        HEADER
        + "\n"
        + "\n".join(
            [
                _row(1, "Alpha", "alpha/q4.gguf", "native", "50.0", "certified"),
                _row(2, "Shared", "shared/q6.gguf", "native", "20.0", "certified"),
                _row(3, "Shared", "shared/q8.gguf", "native", "15.0", "certified"),
                _row(4, "Pack", "pack/model.basalt", "basalt", "130.0", "indicative"),
                _row(5, "Image", "img/model.gguf", "comfyui", "0", ""),
                _row(6, "New", "new/model.weights", "fermion", "0", ""),
            ]
        )
        + "\n",
        encoding="utf-8",
    )
    state = tmp_path / "state"
    (state / "evals").mkdir(parents=True)
    (state / "outcomes").mkdir()
    (state / "image-autotune").mkdir()
    # Old bench: row 1 was a different model before a renumber (unmatched),
    # row 2 matches. Latest bench: rows 1-3 only.
    (state / "bench_20260101_000000.tsv").write_text(
        "#\tmodel\tsize\ttps\n1\tGone\t1G\t10 tps\n2\tShared\t1G\t20 tps\n", encoding="utf-8"
    )
    (state / "bench_20260102_000000.tsv").write_text(
        "#\tmodel\tsize\ttps\n1\tAlpha\t1G\t50 tps\n2\tShared\t1G\t20 tps\n3\tShared\t1G\t15 tps\n",
        encoding="utf-8",
    )
    (state / "evals" / "eval_20260102_000000.tsv").write_text(
        "#\tmodel\tfile\tacc\n1\tAlpha\talpha/q4.gguf\t0.9\n", encoding="utf-8"
    )
    (state / "evals" / "eval_20260103_000000.tsv").write_text("#\tmodel\tfile\tacc\n", encoding="utf-8")
    (state / "basalt-autotune-4.json").write_text(
        json.dumps({"model": "pack/model.basalt", "meas_state": "indicative"}), encoding="utf-8"
    )
    # Stale pre-renumber Basalt record: filename row 1 is native now.
    (state / "basalt-autotune-1.json").write_text(
        json.dumps({"model": "basalt-pack", "meas_state": "indicative"}), encoding="utf-8"
    )
    (state / "image-autotune" / "latest.json").write_text(
        json.dumps({"name": "Image", "certified": "steps6"}), encoding="utf-8"
    )
    (state / "outcomes" / "alpha_q4.gguf.json").write_text("{}", encoding="utf-8")
    (state / "autotune-history.jsonl").write_text(
        json.dumps({"model": "alpha/q4.gguf", "meas_state": "certified"})
        + "\n"
        + json.dumps({"model": "gone.gguf", "meas_state": "certified"})
        + "\n",
        encoding="utf-8",
    )
    return registry, state


def test_coverage_counts_with_denominators(tmp_path: Path) -> None:
    registry, state = _fixture(tmp_path)
    report = build_report(registry, state)
    summary = report.summary()
    assert summary["registry_rows"] == 6
    assert summary["registry_tps_measured"] == {"n": 4, "of": 6}
    assert summary["certified"] == {"n": 3, "of": 6}
    assert summary["indicative"] == {"n": 1, "of": 6}
    assert summary["meas_state_blank"] == {"n": 2, "of": 6}
    assert summary["in_latest_bench"] == {"n": 3, "of": 6}
    assert summary["in_any_eval"] == {"n": 1, "of": 6}
    assert summary["basalt_record"] == {"n": 1, "of": 6}
    assert summary["image_record"] == {"n": 1, "of": 6}
    assert summary["outcomes_record"] == {"n": 1, "of": 6}
    assert summary["history_certified"] == {"n": 1, "of": 6}


def test_unmeasured_is_never_zero_and_unmatched_is_counted(tmp_path: Path) -> None:
    registry, state = _fixture(tmp_path)
    report = build_report(registry, state)
    new_row = report.rows[5]
    assert new_row.registry_tps is None
    assert not new_row.in_any_bench and not new_row.in_any_eval
    # The pre-renumber bench row and the orphan history record attach to nobody.
    assert report.unmatched_bench_rows == 1
    assert report.unmatched_history_records == 1
    assert report.unmatched_basalt_records == 1
    text = render_text(report)
    assert "unmatched bench rows" in text
    assert "3/6" in text


def test_empty_latest_eval_reported_beside_latest_nonempty(tmp_path: Path) -> None:
    registry, state = _fixture(tmp_path)
    report = build_report(registry, state)
    assert report.latest_eval == "eval_20260103_000000.tsv"
    assert report.latest_eval_rows == 0
    assert report.latest_nonempty_eval == "eval_20260102_000000.tsv"
    assert report.latest_nonempty_eval_rows == 1
    assert report.rows[0].in_latest_eval


def test_shared_name_rows_stay_distinct(tmp_path: Path) -> None:
    registry, state = _fixture(tmp_path)
    report = build_report(registry, state)
    q6, q8 = report.rows[1], report.rows[2]
    assert q6.in_latest_bench and q8.in_latest_bench
    assert q6.file != q8.file


def test_cli_json_and_missing_registry(tmp_path: Path, capsys: object) -> None:
    registry, state = _fixture(tmp_path)
    assert main(["--registry", str(registry), "--state-dir", str(state), "--json"]) == 0
    payload = json.loads(capsys.readouterr().out)  # type: ignore[attr-defined]
    assert payload["summary"]["registry_rows"] == 6
    assert main(["--registry", str(tmp_path / "nope.conf")]) == 1
