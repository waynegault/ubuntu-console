"""Hermetic unit tests for ``tools.gguf_projector`` GGUF KV validator."""

from __future__ import annotations

import struct
from pathlib import Path

import pytest
from pydantic import ValidationError

from tools.gguf_projector import (
    ProjectorCheckResult,
    check_projector_compatibility,
    main as projector_cli_main,
    read_gguf_kv,
)


def _pack_gguf(kv_pairs: list[tuple[str, str | int]]) -> bytes:
    buf = bytearray()
    buf.extend(b"GGUF")
    buf.extend(struct.pack("<IQQ", 3, 0, len(kv_pairs)))
    for key, val in kv_pairs:
        key_b = key.encode("utf-8")
        buf.extend(struct.pack("<Q", len(key_b)))
        buf.extend(key_b)
        if isinstance(val, str):
            val_b = val.encode("utf-8")
            buf.extend(struct.pack("<IQ", 8, len(val_b)))
            buf.extend(val_b)
        else:
            buf.extend(struct.pack("<II", 4, val))
    return bytes(buf)


def test_projector_model_rejects_extra_and_bool_dims() -> None:
    with pytest.raises(ValidationError):
        ProjectorCheckResult.model_validate({"compatible": True, "reason": "ok", "extra": 1})
    with pytest.raises(ValidationError, match="boolean"):
        ProjectorCheckResult(compatible=True, reason="ok", projection_dim=True)


def test_projector_gguf_compatibility_cases(tmp_path: Path) -> None:
    model = tmp_path / "model.gguf"
    mm_ok = tmp_path / "mm-ok.gguf"
    mm_dim_bad = tmp_path / "mm-dim-bad.gguf"
    mm_name_bad = tmp_path / "mm-name-bad.gguf"
    stub = tmp_path / "stub.gguf"

    model.write_bytes(
        _pack_gguf(
            [
                ("general.architecture", "qwen35"),
                ("general.basename", "Qwen3.5-VL"),
                ("qwen35.embedding_length", 4096),
            ]
        )
    )
    mm_ok.write_bytes(
        _pack_gguf(
            [
                ("general.basename", "Qwen3.5-VL"),
                ("clip.vision.projection_dim", 4096),
            ]
        )
    )
    mm_dim_bad.write_bytes(
        _pack_gguf(
            [
                ("general.basename", "Qwen3.5-VL"),
                ("clip.vision.projection_dim", 5120),
            ]
        )
    )
    mm_name_bad.write_bytes(
        _pack_gguf(
            [
                ("general.basename", "Llama-3-Vision"),
                ("clip.vision.projection_dim", 4096),
            ]
        )
    )
    stub.write_bytes(b"NOT_GGUF")

    kv = read_gguf_kv(model)
    assert kv is not None and kv["qwen35.embedding_length"] == 4096
    assert check_projector_compatibility(model, mm_ok).compatible is True
    assert projector_cli_main([str(model), str(mm_ok)]) == 0

    dim_res = check_projector_compatibility(model, mm_dim_bad)
    assert dim_res.compatible is False
    assert dim_res.projection_dim == 5120
    assert dim_res.embedding_length == 4096
    assert "5120 != embedding_length 4096" in dim_res.reason
    assert projector_cli_main([str(model), str(mm_dim_bad)]) == 1

    name_res = check_projector_compatibility(model, mm_name_bad)
    assert name_res.compatible is False
    assert "basename mismatch" in name_res.reason
    assert projector_cli_main([str(model), str(mm_name_bad)]) == 1

    assert check_projector_compatibility(model, stub).compatible is True
    assert projector_cli_main([str(model), str(stub)]) == 0
