"""GGUF multimodal projector compatibility validator using strict Pydantic v2."""

from __future__ import annotations

import argparse
import struct
import sys
from collections.abc import Sequence
from pathlib import Path
from typing import Any

from pydantic import BaseModel, ConfigDict, field_validator


class ProjectorCheckResult(BaseModel):
    """Typed compatibility verdict between a base GGUF model and mmproj projector."""

    model_config = ConfigDict(extra="forbid")

    compatible: bool
    reason: str
    projection_dim: int | None = None
    embedding_length: int | None = None
    model_base: str = ""
    projector_base: str = ""

    @field_validator("projection_dim", "embedding_length", mode="before")
    @classmethod
    def _reject_bool_dims(cls, value: Any) -> Any:
        if isinstance(value, bool):
            raise ValueError("boolean values are not valid dimensions")
        return value


def read_gguf_kv(path: Path, *, max_bytes: int = 65536, max_kv: int = 500) -> dict[str, Any] | None:
    """Read key/value metadata from the first ``max_bytes`` of a GGUF header."""
    try:
        with path.open("rb") as handle:
            data = handle.read(max_bytes)
    except OSError:
        return None
    if len(data) < 24 or data[:4] != b"GGUF":
        return None
    _, _, nkv = struct.unpack_from("<IQQ", data, 4)
    offset = 24
    out: dict[str, Any] = {}

    def _rstr(pos: int) -> tuple[str, int]:
        if pos + 8 > len(data):
            raise EOFError
        (length,) = struct.unpack_from("<Q", data, pos)
        pos += 8
        if pos + length > len(data):
            raise EOFError
        return data[pos : pos + length].decode("utf-8", "replace"), pos + length

    def _skip(pos: int, vtype: int) -> int:
        if vtype in (0, 1, 7):
            return pos + 1
        if vtype in (2, 3):
            return pos + 2
        if vtype in (4, 5, 6):
            return pos + 4
        if vtype in (10, 11, 12):
            return pos + 8
        if vtype == 8:
            if pos + 8 > len(data):
                raise EOFError
            (length,) = struct.unpack_from("<Q", data, pos)
            return pos + 8 + length
        if vtype == 9:
            if pos + 12 > len(data):
                raise EOFError
            elem_type, arr_len = struct.unpack_from("<IQ", data, pos)
            pos += 12
            elem_size = {0: 1, 1: 1, 7: 1, 2: 2, 3: 2, 4: 4, 5: 4, 6: 4, 10: 8, 11: 8, 12: 8}.get(elem_type)
            if elem_size is not None:
                return pos + elem_size * arr_len
            for _ in range(arr_len):
                pos = _skip(pos, elem_type)
            return pos
        raise EOFError

    for _ in range(min(nkv, max_kv)):
        try:
            key, offset = _rstr(offset)
            if offset + 4 > len(data):
                break
            (vtype,) = struct.unpack_from("<I", data, offset)
            offset += 4
            if vtype == 8:
                val: Any
                val, offset = _rstr(offset)
            elif vtype in (4, 5):
                if offset + 4 > len(data):
                    break
                (val,) = struct.unpack_from("<I", data, offset)
                offset += 4
            elif vtype in (10, 11):
                if offset + 8 > len(data):
                    break
                (val,) = struct.unpack_from("<Q", data, offset)
                offset += 8
            else:
                offset = _skip(offset, vtype)
                continue
            out[key] = val
        except EOFError:
            break
    return out


def check_projector_compatibility(model_path: Path, projector_path: Path) -> ProjectorCheckResult:
    """Compare GGUF embedding/projection dimensions and basenames across model and mmproj."""
    m_kv = read_gguf_kv(model_path)
    p_kv = read_gguf_kv(projector_path)
    if m_kv is None or p_kv is None:
        return ProjectorCheckResult(compatible=True, reason="non-gguf or unreadable header")

    raw_p_dim = p_kv.get("clip.vision.projection_dim")
    p_dim = raw_p_dim if isinstance(raw_p_dim, int) and not isinstance(raw_p_dim, bool) else None
    m_arch = str(m_kv.get("general.architecture", "") or "")
    raw_m_emb = m_kv.get(f"{m_arch}.embedding_length")
    if raw_m_emb is None:
        raw_m_emb = next((v for k, v in m_kv.items() if k.endswith(".embedding_length")), None)
    m_emb = raw_m_emb if isinstance(raw_m_emb, int) and not isinstance(raw_m_emb, bool) else None

    p_base = str(p_kv.get("general.basename") or p_kv.get("general.name") or "").lower().strip()
    m_base = str(m_kv.get("general.basename") or m_kv.get("general.name") or "").lower().strip()

    if p_dim is not None and m_emb is not None and p_dim != m_emb:
        return ProjectorCheckResult(
            compatible=False,
            reason=f"projection_dim {p_dim} != embedding_length {m_emb}",
            projection_dim=p_dim,
            embedding_length=m_emb,
            model_base=m_base,
            projector_base=p_base,
        )

    if p_base and m_base and p_base != m_base and not m_base.startswith(p_base) and not p_base.startswith(m_base):
        return ProjectorCheckResult(
            compatible=False,
            reason=f"basename mismatch ({p_base!r} vs {m_base!r})",
            projection_dim=p_dim,
            embedding_length=m_emb,
            model_base=m_base,
            projector_base=p_base,
        )

    return ProjectorCheckResult(
        compatible=True,
        reason="compatible",
        projection_dim=p_dim,
        embedding_length=m_emb,
        model_base=m_base,
        projector_base=p_base,
    )


def main(argv: Sequence[str] | None = None) -> int:
    """CLI entrypoint: exit 0 when projector is compatible, 1 when incompatible."""
    parser = argparse.ArgumentParser(prog="tools.gguf_projector", description="Verify mmproj GGUF compatibility")
    parser.add_argument("model_path", help="Target model GGUF path")
    parser.add_argument("projector_path", help="Target mmproj GGUF path")
    args = parser.parse_args(list(argv) if argv is not None else None)
    verdict = check_projector_compatibility(Path(args.model_path), Path(args.projector_path))
    return 0 if verdict.compatible else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
