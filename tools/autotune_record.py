"""Typed Pydantic v2 records and atomic registry helpers for LLM autotune.

Replaces fragile ad-hoc `/tmp/at-*-$$` scratch files and 38-positional-arg
registry mutation calls with validated JSON structures (`ProbeRecord` and
`RegistryUpdate`), preserving exact backwards compatibility with the shell
registry schema in ``scripts/11b-llm-autotune.sh``.
"""

from __future__ import annotations

import argparse
import os
import re
import sys
from collections.abc import Sequence
from pathlib import Path
from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field, ValidationError, field_validator

from tools.fsutil import atomic_write_text

_INT_STR_RE = re.compile(r"^[0-9]+$")
_POS_INT_RE = re.compile(r"^[1-9][0-9]*$")
_FLOAT_STR_RE = re.compile(r"^[0-9]+(\.[0-9]+)?$")
_CTX_POLICY_RE = re.compile(r"^(profile-missing|profile-(fits|over|under):[0-9]+)$")
_MOE_PLACEMENT_RE = re.compile(r"^(cpu-moe(:[0-9]+)?|tensor|moe-cache:[0-9]+(,(0\.[0-9]+|1(\.0+)?))?)$")


def _reject_bool_num(value: Any, *, allow_float: bool = False) -> int | float:
    """Reject booleans passed where int or float is expected."""
    if isinstance(value, bool):
        raise ValueError("boolean values are not valid numeric measurements")
    if isinstance(value, int):
        return value
    if allow_float and isinstance(value, float):
        return value
    raise ValueError(f"expected numeric value, got {type(value).__name__}")


def _sanitize_token(token: str) -> str:
    """Mirror ``__llm_autotune_sanitize_token`` (replace ``| ; ,`` with ``_``)."""
    return token.replace("|", "_").replace(";", "_").replace(",", "_")


def _round2(raw: str | float | int) -> str:
    """Mirror ``__llm_round2`` (render up to 2 decimal places without trailing zeros)."""
    val = float(raw)
    rendered = f"{val:.2f}".rstrip("0").rstrip(".")
    return rendered if rendered else "0"


def _non_empty_opt_int(value: str) -> str:
    return value if _INT_STR_RE.match(value) else ""


def _non_empty_opt_float(value: str) -> str:
    return value if _FLOAT_STR_RE.match(value) else ""


class ProbeRecord(BaseModel):
    """Validated per-probe measurement metadata written by ``bench_once_multi``."""

    model_config = ConfigDict(extra="forbid")

    samples: int = Field(default=5, ge=0)
    spread_pct: str = ""
    spread_vals: str = ""
    clock_verdict: str = ""
    throttle_sw: Literal[0, 1] = 0
    tps: float = Field(default=0.0, ge=0.0)
    prefill_tps: float = Field(default=0.0, ge=0.0)
    ttft_ms: float = Field(default=0.0, ge=0.0)

    @field_validator("samples", "throttle_sw", mode="before")
    @classmethod
    def _validate_int_no_bool(cls, value: Any) -> int:
        res = _reject_bool_num(value, allow_float=False)
        return int(res)

    @field_validator("tps", "prefill_tps", "ttft_ms", mode="before")
    @classmethod
    def _validate_float_no_bool(cls, value: Any) -> float:
        res = _reject_bool_num(value, allow_float=True)
        return float(res)


class RegistryUpdate(BaseModel):
    """Typed registry update payload matching ``__llm_autotune_profile_save``."""

    model_config = ConfigDict(extra="forbid")

    model_ref: str = Field(min_length=1)
    backend: str = "native"
    ctx_size: int = Field(ge=0)
    batch: int = Field(ge=0)
    ubatch: int = Field(ge=0)
    parallel: int = Field(ge=1)
    fit_target_mb: int = Field(ge=0)
    tps: float | str = "0"
    stamp: str = ""
    prefill_tps: float | str = ""
    p2_ctx: str = ""
    p2_batch: str = ""
    p2_ubatch: str = ""
    p2_tps: float | str = ""
    p2_prefill: float | str = ""
    kv_quant: str = ""
    ngl: str = ""
    spec_type: str = ""
    spec_draft_model: str = ""
    spec_n_max: str = ""
    spec_ngl: str = ""
    spec_device: str = ""
    spec_accept_len: str = ""
    workload: str = ""
    ttft_ms: str = ""
    meas_load: str = ""
    meas_n: str = ""
    meas_spread_pct: str = ""
    meas_drift_pct: str = ""
    meas_state: Literal["", "certified", "indicative", "thermal-limited"] = ""
    ctx_policy: str = ""
    llama_build: str = ""
    gpu_carve: str = ""
    threads_override: str = ""
    mmap_mode_override: Literal["", "auto", "on", "off"] = ""
    flash_attn_override: Literal["", "on", "off"] = ""
    moe_placement: str = ""
    engram: Literal["", "on", "off"] = ""
    spec_draft_sampling: Literal["", "greedy", "probabilistic"] = ""
    save_state: Literal["yes", "slow"] = "yes"
    thread_cap: int = Field(default=6, ge=0)

    @field_validator("model_ref")
    @classmethod
    def _validate_model_ref(cls, value: str) -> str:
        stripped = value.strip()
        if not stripped:
            raise ValueError("model_ref must not be blank or whitespace-only")
        return value

    @field_validator("ctx_size", "batch", "ubatch", "parallel", "fit_target_mb", "thread_cap", mode="before")
    @classmethod
    def _validate_strict_int(cls, value: Any) -> int:
        return int(_reject_bool_num(value, allow_float=False))

    @field_validator("tps", "prefill_tps", "p2_tps", "p2_prefill", mode="before")
    @classmethod
    def _validate_num_or_str(cls, value: Any) -> float | str:
        if isinstance(value, bool):
            raise ValueError("boolean values are not valid numeric measurements")
        return value

    @field_validator("threads_override")
    @classmethod
    def _validate_threads_override(cls, value: str) -> str:
        if value and not _POS_INT_RE.match(value):
            raise ValueError(f"threads_override must be a positive integer (got {value!r})")
        return value


def _resolve_model_file(rows: list[list[str]], model_ref: str) -> str:
    """Resolve row number or file path against parsed registry rows."""
    is_row_num = bool(_INT_STR_RE.match(model_ref))
    for cols in rows:
        if len(cols) < 3 or cols[0] == "#":
            continue
        if is_row_num and cols[0] == model_ref:
            return cols[2]
        if not is_row_num and cols[2] == model_ref:
            return cols[2]
    raise ValueError(f"model_ref {model_ref!r} not found in registry")


def update_registry_file(
    registry_path: Path,
    tmp_path: Path,
    update: RegistryUpdate,
    header: str,
) -> tuple[str, str]:
    """Apply *update* to *registry_path*, writing fsynced output to *tmp_path*.

    Returns ``(model_file, normalized_tps)`` so callers can perform read-back
    verification after atomically renaming ``tmp_path`` onto ``registry_path``.
    """
    if not registry_path.is_file():
        raise FileNotFoundError(f"registry not found: {registry_path}")

    raw_lines = registry_path.read_text(encoding="utf-8", errors="strict").splitlines()
    parsed_rows = [line.split("|") for line in raw_lines]
    model_file = _resolve_model_file(parsed_rows, update.model_ref)

    header_cols = header.split("|")
    ncols = len(header_cols)

    raw_tps = str(update.tps)
    tps_norm = _round2(raw_tps) if _FLOAT_STR_RE.match(raw_tps) else "0"
    prefill_str = str(update.prefill_tps)
    prefill_norm = _round2(prefill_str) if _FLOAT_STR_RE.match(prefill_str) else ""
    p2_tps_str = str(update.p2_tps)
    p2_tps_norm = _round2(p2_tps_str) if _FLOAT_STR_RE.match(p2_tps_str) else ""
    p2_prefill_str = str(update.p2_prefill)
    p2_prefill_norm = _round2(p2_prefill_str) if _FLOAT_STR_RE.match(p2_prefill_str) else ""

    p2_ctx = _non_empty_opt_int(update.p2_ctx)
    p2_batch = _non_empty_opt_int(update.p2_batch)
    p2_ubatch = _non_empty_opt_int(update.p2_ubatch)
    kv_quant = _sanitize_token(update.kv_quant)
    ngl = _non_empty_opt_int(update.ngl)
    clear_spec = update.spec_type == "__CLEAR__"
    spec_type = "__CLEAR__" if clear_spec else _sanitize_token(update.spec_type)
    spec_draft_model = _sanitize_token(update.spec_draft_model)
    spec_n_max = _non_empty_opt_int(update.spec_n_max)
    spec_ngl = _non_empty_opt_int(update.spec_ngl)
    spec_device = _sanitize_token(update.spec_device)
    spec_accept_len = _non_empty_opt_float(update.spec_accept_len)
    workload = _sanitize_token(update.workload)
    ttft_ms = _non_empty_opt_float(update.ttft_ms)

    meas_load = _non_empty_opt_float(update.meas_load)
    meas_n = _non_empty_opt_int(update.meas_n)
    meas_spread = _non_empty_opt_float(update.meas_spread_pct)
    meas_drift = _non_empty_opt_float(update.meas_drift_pct)
    meas_state = update.meas_state
    ctx_policy = update.ctx_policy if _CTX_POLICY_RE.match(update.ctx_policy) else ""
    moe_placement = update.moe_placement if _MOE_PLACEMENT_RE.match(update.moe_placement) else ""
    gpu_carve = _non_empty_opt_int(update.gpu_carve)
    threads_override = int(update.threads_override) if update.threads_override else 0

    out_lines: list[str] = [header]
    for cols in parsed_rows:
        if not cols or cols[0] == "#":
            continue
        row = list(cols)
        if len(row) <= 49:
            while len(row) < ncols:
                row.append("")
            for idx in range(ncols - 1, 7, -1):
                row[idx] = row[idx - 1]
            row[7] = ""
        elif len(row) < ncols:
            row.extend([""] * (ncols - len(row)))

        if row[2] == model_file:
            row[8] = str(update.ctx_size)
            row[10] = str(update.batch)
            row[11] = str(update.ubatch)
            row[12] = str(update.parallel)
            row[13] = str(update.fit_target_mb)
            row[14] = update.backend
            if update.mmap_mode_override:
                row[15] = update.mmap_mode_override
            if update.flash_attn_override:
                row[16] = update.flash_attn_override
            elif not row[16]:
                row[16] = "on"
            row[17] = tps_norm
            row[18] = "slow" if update.save_state == "slow" else "yes"
            if kv_quant:
                row[4] = kv_quant
            if ngl:
                row[6] = ngl
            if prefill_norm:
                row[21] = prefill_norm
            if p2_ctx:
                row[22] = p2_ctx
                row[23] = p2_batch
                row[24] = p2_ubatch
                row[25] = p2_tps_norm
                row[26] = p2_prefill_norm
            if clear_spec:
                for idx in range(27, 33):
                    row[idx] = ""
                if len(row) > 52:
                    row[52] = ""
            else:
                if spec_type:
                    row[27] = spec_type
                if spec_draft_model:
                    row[28] = spec_draft_model
                if spec_n_max:
                    row[29] = spec_n_max
                if spec_ngl:
                    row[30] = spec_ngl
                if spec_device:
                    row[31] = spec_device
                if spec_accept_len:
                    row[32] = spec_accept_len
            if workload:
                row[33] = workload
            if ttft_ms:
                row[34] = ttft_ms
            if meas_state:
                row[40] = meas_load
                row[41] = meas_n
                row[42] = meas_spread
                row[43] = meas_drift
                row[44] = meas_state
            if ctx_policy:
                row[45] = ctx_policy
            if update.llama_build:
                if row[46] and row[46] != update.llama_build:
                    row[47] = row[46]
                row[46] = update.llama_build
            if gpu_carve:
                row[48] = gpu_carve
            if moe_placement:
                row[49] = moe_placement
            if update.engram:
                row[50] = update.engram
            if update.spec_draft_sampling and len(row) > 52:
                row[52] = update.spec_draft_sampling
            if threads_override > 0:
                row[9] = str(threads_override)

        if update.thread_cap > 0 and row[9] and _INT_STR_RE.match(row[9]):
            if int(row[9]) > update.thread_cap:
                row[9] = str(update.thread_cap)

        out_lines.append("|".join(row))

    if len(out_lines) < 2:
        raise ValueError("refusing to write empty registry")

    tmp_path.parent.mkdir(parents=True, exist_ok=True)
    with tmp_path.open("w", encoding="utf-8", errors="strict") as handle:
        handle.write("\n".join(out_lines) + "\n")
        handle.flush()
        os.fsync(handle.fileno())
    return model_file, tps_norm


def verify_registry_file(
    registry_path: Path,
    model_file: str,
    expected_tps: str,
    *,
    want_state: str = "yes",
    meas_state: str = "",
    ctx_policy: str = "",
    expect_spec_cleared: bool = False,
) -> bool:
    """Verify persisted registry fields by reading *registry_path* back from disk."""
    if not registry_path.is_file():
        return False
    for line in registry_path.read_text(encoding="utf-8", errors="strict").splitlines():
        cols = line.split("|")
        if len(cols) < 46 or cols[0] == "#":
            continue
        if cols[2] != model_file:
            continue
        if cols[17] != expected_tps or cols[18] != want_state:
            return False
        if meas_state and cols[44] != meas_state:
            return False
        if ctx_policy and cols[45] != ctx_policy:
            return False
        if expect_spec_cleared and any(cols[idx] != "" for idx in range(27, 33)):
            return False
        if expect_spec_cleared and len(cols) > 52 and cols[52] != "":
            return False
        return True
    return False


def _build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="Typed Pydantic v2 probe & registry helper for autotune.")
    sub = parser.add_subparsers(dest="command", required=True)

    wp = sub.add_parser("write-probe", help="Validate and atomically write a ProbeRecord JSON file.")
    wp.add_argument("--out", required=True)
    wp.add_argument("--samples", type=int, default=5)
    wp.add_argument("--spread-pct", default="")
    wp.add_argument("--spread-vals", default="")
    wp.add_argument("--clock-verdict", default="")
    wp.add_argument("--throttle-sw", type=int, default=0)
    wp.add_argument("--tps", type=float, default=0.0)
    wp.add_argument("--prefill-tps", type=float, default=0.0)
    wp.add_argument("--ttft-ms", type=float, default=0.0)

    rp = sub.add_parser("read-probe", help="Read and validate a ProbeRecord JSON file.")
    rp.add_argument("--file", required=True)
    rp.add_argument("--format", choices=("lines", "json"), default="lines")

    ur = sub.add_parser("update-registry", help="Validate RegistryUpdate JSON and write fsynced tmp file.")
    ur.add_argument("--registry", required=True)
    ur.add_argument("--tmp", required=True)
    ur.add_argument("--json", required=True)
    ur.add_argument("--header", default="")

    vr = sub.add_parser("verify-registry", help="Read-back verify persisted registry row against RegistryUpdate.")
    vr.add_argument("--registry", required=True)
    vr.add_argument("--json", default="")
    vr.add_argument("--model-file", default="")
    vr.add_argument("--tps", default="")
    vr.add_argument("--want-state", default="yes")
    vr.add_argument("--meas-state", default="")
    vr.add_argument("--ctx-policy", default="")
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    parser = _build_parser()
    args = parser.parse_args(argv)
    try:
        if args.command == "write-probe":
            record = ProbeRecord(
                samples=args.samples,
                spread_pct=args.spread_pct,
                spread_vals=args.spread_vals,
                clock_verdict=args.clock_verdict,
                throttle_sw=1 if args.throttle_sw == 1 else 0,
                tps=args.tps,
                prefill_tps=args.prefill_tps,
                ttft_ms=args.ttft_ms,
            )
            atomic_write_text(args.out, record.model_dump_json(indent=2) + "\n")
            return 0

        if args.command == "read-probe":
            record = ProbeRecord.model_validate_json(Path(args.file).read_text(encoding="utf-8", errors="strict"))
            if args.format == "json":
                sys.stdout.write(record.model_dump_json() + "\n")
            else:
                sys.stdout.write(
                    f"{record.samples}\n"
                    f"{record.spread_pct}\n"
                    f"{record.spread_vals}\n"
                    f"{record.clock_verdict}\n"
                    f"{record.throttle_sw}\n"
                )
            return 0

        if args.command == "update-registry":
            header = args.header or os.environ.get("LLM_REGISTRY_HEADER", "")
            if not header:
                sys.stderr.write("autotune_record: missing --header / LLM_REGISTRY_HEADER\n")
                return 1
            update = RegistryUpdate.model_validate_json(Path(args.json).read_text(encoding="utf-8", errors="strict"))
            model_file, norm_tps = update_registry_file(Path(args.registry), Path(args.tmp), update, header)
            sys.stdout.write(f"{model_file}|{norm_tps}\n")
            return 0

        if args.command == "verify-registry":
            if args.json:
                update = RegistryUpdate.model_validate_json(
                    Path(args.json).read_text(encoding="utf-8", errors="strict")
                )
                reg_path = Path(args.registry)
                raw_lines = reg_path.read_text(encoding="utf-8", errors="strict").splitlines()
                model_file = _resolve_model_file([ln.split("|") for ln in raw_lines], update.model_ref)
                raw_tps = str(update.tps)
                exp_tps = _round2(raw_tps) if _FLOAT_STR_RE.match(raw_tps) else "0"
                ctx_policy = update.ctx_policy if _CTX_POLICY_RE.match(update.ctx_policy) else ""
                ok = verify_registry_file(
                    reg_path,
                    model_file,
                    exp_tps,
                    want_state=update.save_state,
                    meas_state=update.meas_state,
                    ctx_policy=ctx_policy,
                    expect_spec_cleared=(update.spec_type == "__CLEAR__"),
                )
            else:
                ok = verify_registry_file(
                    Path(args.registry),
                    args.model_file,
                    args.tps,
                    want_state=args.want_state,
                    meas_state=args.meas_state,
                    ctx_policy=args.ctx_policy,
                )
            return 0 if ok else 1
    except (OSError, ValueError, ValidationError) as exc:
        sys.stderr.write(f"autotune_record: {exc}\n")
        return 1
    return 1


if __name__ == "__main__":
    raise SystemExit(main())
