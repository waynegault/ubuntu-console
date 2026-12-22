"""Launch failure log classification and operator-facing reason labels."""

from __future__ import annotations

import logging
import re
from pathlib import Path

from tools.autotune.models import FailureClassificationResult

logger = logging.getLogger(__name__)

_RE_VINTAGE = re.compile(
    r"key not found in model:|"
    r"has wrong type .* but expected type|"
    r"error loading model hyperparameters|"
    r"gguf version .* (not supported|unsupported)|"
    r"unsupported gguf version|"
    r"unknown gguf (key|value type)|"
    r"tensor .* not found|"
    r"check_tensor_dims|"
    r"wrong shape",
    re.IGNORECASE,
)

_RE_RESOURCE = re.compile(
    r"out of memory|"
    r"out-of-memory|"
    r"cuda error: out of memory|"
    r"cudamalloc|"
    r"cudaerror(memoryallocation)?|"
    r"failed to allocate|"
    r"unable to allocate|"
    r"not enough (vram|memory|gpu memory)|"
    r"insufficient (vram|memory|gpu memory)|"
    r"alloc_buffer: allocating|"
    r"ggml_backend_(cuda|vulkan|metal)_buffer_type_alloc_buffer",
    re.IGNORECASE,
)

_RE_UNSUPPORTED = re.compile(
    r"unknown model architecture|"
    r"unsupported model|"
    r"unsupported architecture|"
    r"architectures? (is|are) not supported|"
    r"is not supported by this|"
    r"not supported by this (build|backend)|"
    r"no (matching|suitable|supported) backend|"
    r"failed to find (a |the )?(matching |suitable )?backend|"
    r"requires ctx_other to be set|"
    r"support for .* was not (built|compiled)|"
    r"model architecture .* (not supported|unknown)|"
    r"without text generation|"
    r"decision model|"
    r"classifier model|"
    r"use /v1/systemone",
    re.IGNORECASE,
)

# A SHARD the set declares and this box does not hold (AUTOTUNE-SHARD-001).  Ordered
# BEFORE _RE_LOAD in classify_failure, whose "no such file" would otherwise claim it:
# the loader naming a missing -NNNNN-of-NNNNN member is a DOWNLOAD fault, not a model
# that cannot be loaded.  The class matters because unsupported_arch is
# model-attributable in bin/llm-archive-unusable.sh, so a repeated partial download
# could otherwise archive 40-70 GiB of weights.  The filename alone is not enough —
# an OOM on a split model names a shard too — so _RE_SHARD_ABSENT must also match,
# and the resource arm still outranks both.
_RE_SHARD = re.compile(r"-00\d{3}-of-00\d{3}\.gguf", re.IGNORECASE)
_RE_SHARD_ABSENT = re.compile(r"no such file|cannot open|failed to open|not found", re.IGNORECASE)

_RE_LOAD = re.compile(
    r"failed to load model|"
    r"error loading model|"
    r"failed to open|"
    r"cannot open model file|"
    r"no such file",
    re.IGNORECASE,
)

_RE_LAUNCH = re.compile(
    r"invalid argument|"
    r"unknown argument|"
    r"unrecognized (option|argument)|"
    r"unexpected argument|"
    r"error while handling argument|"
    r"invalid value for|"
    r"failed to parse|"
    r"usage: |"
    r"address already in use|"
    r"cannot open model",
    re.IGNORECASE,
)

_LOADER_VINTAGE_LABEL = (
    "the FILE and the LOADER disagree about a required GGUF key or tensor (a key is absent or "
    "mistyped, or a tensor the loader names is absent; the weights are not at fault).  Two "
    "causes, and the download is usually NOT one of them: (a) a LAYOUT mismatch — the file "
    "was converted before llama.cpp renamed the tensor (an MoE converted before 2024 writes "
    "blk.N.ffn_down.0.weight where the loader now names ffn_down_exps); (b) a STALE BUILD — "
    "the file is newer than llama.cpp.  Identify your side first: compare the file's sha256 "
    "with the repository's LFS oid (https://huggingface.co/api/models/<repo>/tree/main) — if "
    "they MATCH the file is exactly what that repo publishes and re-downloading it can never "
    "help, so obtain a differently-converted GGUF from another uploader, and range-read the "
    "candidate's header (curl -r 0-1048575) to see its tensor names before pulling the whole "
    "file; if they DIFFER your copy is stale or truncated and a re-fetch fixes it.  Then "
    "check the build: strings <libllama.so> | grep <the name the error reported> — present means "
    "the loader is current and the FILE's layout is the problem; absent means rebuild llama.cpp"
)

_STATIC_LABELS: dict[str, str] = {
    "resource_exhausted": "resource exhaustion (OOM / failed allocation)",
    "unsupported_arch": "unsupported architecture / non-generative model",
    "launch_error": "launch or flag error, or a model the server could not load (the server rejected its invocation)",
    "loader_vintage": _LOADER_VINTAGE_LABEL,
    "insufficient_host_staging": (
        "the largest shard cannot be staged in host memory (split GGUFs stage one shard; guest RAM is the wall, not VRAM)"
    ),
    "insufficient_host_ram": (
        "the row's HOST footprint (weights not offloaded at this ngl, plus any staged shard) "
        "exceeds MemAvailable — guest RAM is the wall, not the GPU pool"
    ),
    "incomplete_download": (
        "an incomplete split GGUF — the model is one file of a -NNNNN-of-NNNNN set and this "
        "box does not hold every shard, so llama.cpp cannot load the weights that are absent.  "
        "The file is unfinished, not unsupported: re-download or complete the set.  This run "
        "made no verdict about the model and left the row unchanged"
    ),
    "loader_crash_unknown": (
        "the launch died with no OOM witness and no load signature "
        "(unexplained — stopped without a descent, so nothing was measured)"
    ),
    "window_timeout": "the readiness window expired with no error signature (a slow load or a degraded adapter, NOT an OOM)",
    "adapter_degraded": "WSL2 GPU adapter degraded (CUDA cycle budget, stalls, a tps collapse, or kernel dxgkrnl errors; restart WSL)",
    "missing_dependency": "missing required autotune components or shell functions",
    "certified": "certified",
    # A saved-but-unverified row, NOT a launch failure: the result writer stamps
    # classification=<meas_state> on rc 0, so without this entry an indicative row's
    # reason fell through to the unclassified-launch label (Nightly 2026-12-22,
    # run 50963414016: outcome=indicative, reason="unclassified (the launch output
    # matched no known signature)" — the launch was fine; contention demoted it).
    "indicative": "indicative (measured and saved, but not certified — see detail)",
}


def classify_failure(log_path: Path) -> str:
    """Classify a failed llama-server launch log in priority order."""
    try:
        text = log_path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        # No launch log is an ordinary outcome (the launcher may die before writing one); the
        # caller records "unclassified".  Debug-level so an unreadable PATH is traceable.
        logger.debug("launch log unreadable, classification withheld: %s", log_path, exc_info=True)
        return "unclassified"

    if _RE_VINTAGE.search(text):
        return "loader_vintage"
    if _RE_RESOURCE.search(text):
        return "resource_exhausted"
    if _RE_UNSUPPORTED.search(text):
        return "unsupported_arch"
    if _RE_SHARD.search(text) and _RE_SHARD_ABSENT.search(text):
        return "incomplete_download"
    if _RE_LOAD.search(text) or _RE_LAUNCH.search(text):
        return "launch_error"
    return "unclassified"


def failure_label(token: str, *, clock_floor_pct: int = 60) -> str:
    """Return the operator-facing explanation string for *token*."""
    if token == "card_clamped":
        return (
            f"the card was CLAMPED (below the {clock_floor_pct}% clock floor) for the whole "
            "measurement — a clamp measures the HOST's power state, not the model; "
            "arm bin/standby-keeper.sh and re-run"
        )
    return _STATIC_LABELS.get(token, "unclassified (the launch output matched no known signature)")


def classify_and_label(log_path: Path, *, clock_floor_pct: int = 60) -> FailureClassificationResult:
    """Classify *log_path* and return both token and operator label."""
    cls = classify_failure(log_path)
    return FailureClassificationResult(classification=cls, label=failure_label(cls, clock_floor_pct=clock_floor_pct))
