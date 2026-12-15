"""hf_local — the <model>/<QUANT> placement rule, the wrappers, and the repo gate."""

from __future__ import annotations

import re
from pathlib import Path

import pytest

from tools.hf_local import (
    TargetError,
    derive_target,
    hf_hub_download,
    snapshot_download,
    target_path,
)

REPO_ROOT = Path(__file__).resolve().parent.parent

# Criterion: Wayne's 2026-12-11 path convention — models/active/<model>/<QUANT>/ —
# and the refusal rule: derive name from the repo, quant from the files, never guess.
# Each (repo, names, expected) is a consequence of that rule, not of the implementation.
TABLE = [
    (
        "unsloth/Qwen4-35B-A3B-GGUF",
        (
            "Qwen4-35B-A3B-UD-Q8_K_XL-00001-of-00002.gguf",
            "Qwen4-35B-A3B-UD-Q8_K_XL-00002-of-00002.gguf",
        ),
        "Qwen4-35B-A3B/UD-Q8_K_XL",
    ),
    ("bartowski/Llama-3.2-1B-Instruct-GGUF", ("Llama-3.2-1B-Instruct-Q4_K_M.gguf",), "Llama-3.2-1B-Instruct/Q4_K_M"),
    ("ggml-org/gemma-3-4b-it-GGUF", ("gemma-3-4b-it-Q4_0.gguf",), "gemma-3-4b-it/Q4_0"),
    ("acme/tiny", ("tiny-IQ3_M.gguf",), "tiny/IQ3_M"),
    ("acme/tiny", ("tiny-BF16.gguf",), "tiny/BF16"),
]


@pytest.mark.parametrize(("repo", "names", "expected"), TABLE)
def test_the_target_is_model_slash_quant(repo, names, expected) -> None:
    assert derive_target(repo, names) == expected


def test_a_quant_glob_is_enough_when_the_file_names_are_not_given() -> None:
    # The include form is what `hf download <repo> --include '*UD-Q8_K_XL*'` gives us.
    assert derive_target("unsloth/Qwen4-35B-A3B-GGUF", (), "*UD-Q8_K_XL*") == "Qwen4-35B-A3B/UD-Q8_K_XL"


@pytest.mark.parametrize(
    ("repo", "names", "reason"),
    [
        # A whole-repo download can hold several quants: refuse rather than pick one.
        ("acme/multi", (), "no file names"),
        # Two sizes in one directory would mix a sharded set with another quant.
        ("acme/mixed", ("m-Q4_K_M.gguf", "m-Q8_0.gguf"), "mixed quants"),
        # A name with no quant token cannot be placed without a guess.
        ("acme/plain", ("model.gguf",), "no quant token"),
    ],
)
def test_an_underivable_target_is_refused(repo, names, reason) -> None:
    with pytest.raises(TargetError, match=reason):
        derive_target(repo, names)


def test_the_path_lives_under_the_store_and_is_created(tmp_path: Path) -> None:
    path = target_path("acme/tiny", ("tiny-Q4_K_M.gguf",), root=tmp_path)
    assert path == tmp_path / "tiny" / "Q4_K_M"
    assert path.is_dir()


def test_an_unset_store_is_a_refusal_not_a_guess(monkeypatch) -> None:
    monkeypatch.delenv("LLAMA_MODEL_DIR", raising=False)
    with pytest.raises(TargetError, match="LLAMA_MODEL_DIR"):
        target_path("acme/tiny", ("tiny-Q4_K_M.gguf",))


def _fake_hub(monkeypatch, name: str):
    """A stand-in module: this box's venv does not install huggingface_hub (the CLI is a
    separate tool), and the wrapper imports it lazily, so faking sys.modules is enough."""
    import sys
    import types

    calls: list[dict[str, object]] = []

    def fake(repo_id: str, *args: object, **kwargs: object) -> str:
        calls.append({"args": args, **kwargs})
        return str(kwargs.get("local_dir"))

    module = types.ModuleType("huggingface_hub")
    setattr(module, name, fake)
    monkeypatch.setitem(sys.modules, "huggingface_hub", module)
    return calls


def test_snapshot_download_defaults_local_dir_and_honours_an_explicit_one(tmp_path: Path, monkeypatch) -> None:
    calls = _fake_hub(monkeypatch, "snapshot_download")
    monkeypatch.setenv("LLAMA_MODEL_DIR", str(tmp_path))

    got = snapshot_download("acme/tiny", allow_patterns=["*tiny-Q4_K_M*"])
    assert got == str(tmp_path / "tiny" / "Q4_K_M")

    explicit = tmp_path / "elsewhere"
    snapshot_download("acme/tiny", local_dir=str(explicit))
    assert calls[-1]["local_dir"] == str(explicit), "an explicit local_dir must pass through untouched"


def test_hf_hub_download_derives_from_the_filename(tmp_path: Path, monkeypatch) -> None:
    calls = _fake_hub(monkeypatch, "hf_hub_download")
    monkeypatch.setenv("LLAMA_MODEL_DIR", str(tmp_path))
    assert hf_hub_download("acme/tiny", "tiny-Q5_K_M.gguf") == str(tmp_path / "tiny" / "Q5_K_M")
    assert calls == [{"args": ("tiny-Q5_K_M.gguf",), "local_dir": str(tmp_path / "tiny" / "Q5_K_M")}]


_CALL_RE = re.compile(r"\b(snapshot_download|hf_hub_download)\s*\(")


def _call_blocks(source: str) -> list[str]:
    blocks = []
    for match in _CALL_RE.finditer(source):
        depth = 0
        for pos in range(match.end() - 1, len(source)):
            if source[pos] == "(":
                depth += 1
            elif source[pos] == ")":
                depth -= 1
                if depth == 0:
                    blocks.append(source[match.start() : pos + 1])
                    break
    return blocks


def test_no_tracked_python_calls_the_api_without_local_dir() -> None:
    """The gate: every repo call names its destination, so none can land in the cache.

    What this case catches: a new script importing huggingface_hub directly and letting
    the cache layout back in.  `tools/hf_local.py` is the implementation, and tests are
    fixtures — both are out of scope.
    """
    offenders = []
    # GENERATED TREES ARE NOT SOURCE (2026-12-15).  The name says "tracked", and the scan must
    # mean it: `build/lib/tools/hf_local.py` is a COPY setuptools leaves behind (gitignored at
    # .gitignore:56), so its bare `snapshot_download(...)` call is this gate's own file seen
    # twice — measured on this box, where a two-day-old `build/` redded the suite while the
    # tree was clean.  Deleting the artifact would only red it again after the next build, on
    # either box, so the scan skips what a build emits.
    for path in sorted(REPO_ROOT.rglob("*.py")):
        rel = path.relative_to(REPO_ROOT)
        if rel.parts[0] in {"build", "dist", ".eggs", ".venv", "tests"}:
            continue
        if rel.as_posix() == "tools/hf_local.py":
            continue
        try:
            source = path.read_text(encoding="utf-8")
        except (OSError, UnicodeDecodeError):
            continue
        for block in _call_blocks(source):
            if "local_dir=" not in block:
                offenders.append(f"{rel}: {block.splitlines()[0].strip()}")
    assert not offenders, "download calls without local_dir=:\n  " + "\n  ".join(offenders)
