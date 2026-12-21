"""Unit tests for typed Pydantic v2 autotune records and registry persistence."""

from __future__ import annotations

import json
import subprocess
import sys
from pathlib import Path

import pytest
from pydantic import ValidationError

from tools.autotune_record import (
    ProbeRecord,
    RegistryUpdate,
    update_registry_file,
    verify_registry_file,
)

REPO_ROOT = Path(__file__).resolve().parents[1]

# Match 52-column LLM_REGISTRY_HEADER field layout cleanly.
HEADER_52 = "|".join(
    [
        "#",
        "name",
        "file",
        "size",
        "quant_cache",
        "arch",
        "ngl",
        "gguf_ctx",
        "ctx",
        "threads",
        "batch",
        "ubatch",
        "parallel",
        "fit",
        "backend",
        "mmap",
        "flash_attn",
        "tps",
        "autotuned",
        "default",
        "in_vram",
        "prefill",
        "p2_ctx",
        "p2_batch",
        "p2_ubatch",
        "p2_tps",
        "p2_prefill",
        "spec_type",
        "spec_draft_model",
        "spec_n_max",
        "spec_ngl",
        "spec_device",
        "spec_accept_len",
        "workload",
        "ttft_ms",
        "bench_ctx",
        "bench_max_chunks",
        "bench_avg_prompt_tokens",
        "sampler_pen",
        "sampler_k",
        "meas_load",
        "meas_n",
        "meas_spread",
        "meas_drift",
        "meas_state",
        "ctx_policy",
        "llama_build",
        "prev_build",
        "gpu_carve",
        "moe_placement",
        "engram",
        "pack_sha256",
    ]
)


def _blank_row_52(num: int, name: str, file_name: str, *, spec: bool = False) -> str:
    cols = [""] * 52
    cols[0] = str(num)
    cols[1] = name
    cols[2] = file_name
    cols[3] = "8G"
    cols[4] = "Q4_K_M/q8_0/q8_0"
    cols[5] = "qwen2"
    cols[6] = "99"
    cols[7] = "32768"
    cols[8] = "4096"
    cols[9] = "10"
    if spec:
        cols[27] = "ngram-mod"
        cols[28] = "draft.gguf"
        cols[29] = "8"
        cols[30] = "99"
        cols[31] = "CUDA0"
        cols[32] = "2.5"
    return "|".join(cols)


def test_probe_record_rejects_extra_fields_and_bool_numbers() -> None:
    """ProbeRecord enforces ConfigDict(extra='forbid') and rejects booleans as counts/rates."""
    with pytest.raises(ValidationError):
        ProbeRecord.model_validate({"samples": 5, "bogus": 1})
    with pytest.raises(ValidationError):
        ProbeRecord.model_validate({"samples": True})
    with pytest.raises(ValidationError):
        ProbeRecord.model_validate({"tps": False})
    with pytest.raises(ValidationError):
        ProbeRecord.model_validate({"throttle_sw": True})


def test_registry_update_rejects_whitespace_ref_and_invalid_state() -> None:
    """RegistryUpdate rejects blank model_ref, booleans for ints, and bad meas_state."""
    base = {
        "model_ref": "m1.gguf",
        "ctx_size": 8192,
        "batch": 1024,
        "ubatch": 256,
        "parallel": 1,
        "fit_target_mb": 256,
        "tps": "42.5",
    }
    with pytest.raises(ValidationError):
        RegistryUpdate.model_validate({**base, "model_ref": "   "})
    with pytest.raises(ValidationError):
        RegistryUpdate.model_validate({**base, "ctx_size": True})
    with pytest.raises(ValidationError):
        RegistryUpdate.model_validate({**base, "meas_state": "gold"})


def test_cli_help_and_probe_roundtrip(tmp_path: Path) -> None:
    """`--help` exits 0 and write-probe -> read-probe preserves values atomically."""
    help_res = subprocess.run(
        [sys.executable, "-m", "tools.autotune_record", "--help"],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        check=False,
    )
    assert help_res.returncode == 0

    probe_json = tmp_path / "probe.json"
    write_res = subprocess.run(
        [
            sys.executable,
            "-m",
            "tools.autotune_record",
            "write-probe",
            "--out",
            str(probe_json),
            "--samples",
            "5",
            "--spread-pct",
            "1.42",
            "--spread-vals",
            "41.2 41.5 41.8 41.4 41.6",
            "--clock-verdict",
            "ok,98,1200,1500",
            "--throttle-sw",
            "0",
            "--tps",
            "41.5",
        ],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        check=False,
    )
    assert write_res.returncode == 0, write_res.stderr

    read_res = subprocess.run(
        [sys.executable, "-m", "tools.autotune_record", "read-probe", "--file", str(probe_json), "--format", "lines"],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
        check=False,
    )
    assert read_res.returncode == 0, read_res.stderr
    assert read_res.stdout.splitlines() == [
        "5",
        "1.42",
        "41.2 41.5 41.8 41.4 41.6",
        "ok,98,1200,1500",
        "0",
    ]


def test_update_and_verify_registry_including_spec_clear_and_tamper_detection(tmp_path: Path) -> None:
    """update-registry writes 52 columns, honors spec_type=__CLEAR__, thread_cap, and verify-registry catches tampering."""
    reg = tmp_path / "models.conf"
    tmp_out = tmp_path / "models.conf.tmp"
    reg.write_text(
        HEADER_52 + "\n" + _blank_row_52(1, "Model One", "dir/m1.gguf", spec=True) + "\n",
        encoding="utf-8",
    )

    update = RegistryUpdate(
        model_ref="1",
        backend="native",
        ctx_size=32768,
        batch=2048,
        ubatch=512,
        parallel=1,
        fit_target_mb=256,
        tps="48.50",
        prefill_tps="210.00",
        spec_type="__CLEAR__",
        meas_load="0.45",
        meas_n="5",
        meas_spread_pct="1.2",
        meas_drift_pct="0.8",
        meas_state="certified",
        ctx_policy="profile-fits:32768",
        llama_build="b1234",
        gpu_carve="118000",
        threads_override="12",
        thread_cap=6,
        engram="off",
    )
    model_file, norm_tps = update_registry_file(reg, tmp_out, update, HEADER_52)
    assert model_file == "dir/m1.gguf"
    assert norm_tps == "48.5"
    tmp_out.replace(reg)

    cols = reg.read_text(encoding="utf-8").splitlines()[1].split("|")
    assert len(cols) == 52
    assert cols[8] == "32768"
    assert cols[9] == "6"  # clamped by thread_cap=6
    assert cols[17] == "48.5"
    assert cols[18] == "yes"
    assert cols[21] == "210"
    assert all(cols[idx] == "" for idx in range(27, 33))  # spec_* cleared
    assert cols[44] == "certified"
    assert cols[45] == "profile-fits:32768"
    assert cols[46] == "b1234"
    assert cols[48] == "118000"
    assert cols[50] == "off"

    assert verify_registry_file(
        reg,
        model_file,
        norm_tps,
        want_state="yes",
        meas_state="certified",
        ctx_policy="profile-fits:32768",
        expect_spec_cleared=True,
    )

    # Tampering meas_state from certified -> indicative must fail read-back verification.
    cols[44] = "indicative"
    reg.write_text(HEADER_52 + "\n" + "|".join(cols) + "\n", encoding="utf-8")
    assert not verify_registry_file(
        reg,
        model_file,
        norm_tps,
        want_state="yes",
        meas_state="certified",
        ctx_policy="profile-fits:32768",
    )
    payload_file = tmp_path / "update.json"
    payload_file.write_text(json.dumps(update.model_dump()), encoding="utf-8")
    assert payload_file.is_file()


def test_spec_draft_sampling_written_to_col53_and_cleared_with_spec(tmp_path: Path) -> None:
    """Col 53 carries the certified sampling mode; __CLEAR__ clears it too."""
    header53 = HEADER_52 + "|spec_draft_sampling"
    reg = tmp_path / "models.conf"
    tmp_out = tmp_path / "models.conf.tmp"
    reg.write_text(
        header53 + "\n" + _blank_row_52(1, "Model One", "dir/m1.gguf", spec=True) + "|\n",
        encoding="utf-8",
    )
    update = RegistryUpdate(
        model_ref="1",
        ctx_size=32768,
        batch=2048,
        ubatch=512,
        parallel=1,
        fit_target_mb=256,
        tps="48.50",
        spec_type="draft-dflash2",
        spec_draft_model="dflash-m1.gguf",
        spec_n_max="7",
        spec_draft_sampling="probabilistic",
    )
    update_registry_file(reg, tmp_out, update, header53)
    tmp_out.replace(reg)
    cols = reg.read_text(encoding="utf-8").splitlines()[1].split("|")
    assert len(cols) == 53
    assert cols[52] == "probabilistic"

    clear = RegistryUpdate(
        model_ref="1",
        ctx_size=32768,
        batch=2048,
        ubatch=512,
        parallel=1,
        fit_target_mb=256,
        tps="48.50",
        spec_type="__CLEAR__",
    )
    update_registry_file(reg, tmp_out, clear, header53)
    tmp_out.replace(reg)
    cols = reg.read_text(encoding="utf-8").splitlines()[1].split("|")
    assert cols[52] == ""
    assert verify_registry_file(reg, "dir/m1.gguf", "48.5", expect_spec_cleared=True)
