"""Land Hugging Face model downloads in the store's `<model>/<QUANT>/` convention.

WHY (Wayne, 2026-12-11).  A download that names no destination lands in the hub cache:
`models--<org>--<repo>/blobs/<sha>` with symlinked snapshots.  llma.cpp does not follow
that layout reliably, and `model scan` registers the file by its path, so a cache tree
either hides the model or registers the symlink.  Every model download therefore lands
under `$LLAMA_MODEL_DIR/<model>/<QUANT>/` — the shape the store already uses.

The derivation is deliberately strict: it REFUSES rather than guesses.
  * model = the repo id's last segment, minus a trailing `-GGUF` (`unsloth/Qwen4-35B-A3B-GGUF`
    -> `Qwen4-35B-A3B`); unsafe characters become `-`.
  * QUANT = the quant token every requested file name shares (`Qwen4-...-UD-Q8_K_XL-00001-of-…`
    -> `UD-Q8_K_XL`).  Mixed quants, or a name with no token, is a refusal: a wrong
    directory is a model the lane never points at.
  * An explicit `local_dir=` is always honoured — this module only fills in the default.

The shell wrapper (`scripts/04-aliases.sh`) and `bin/llm-pull` call the CLI here, so the
rule is stated once.  `tests/test_hf_local.py` drives both sides with the same table and
refuses a bare `snapshot_download(`/`hf_hub_download(` in tracked Python.
"""

from __future__ import annotations

import argparse
import os
import re
import sys
from pathlib import Path
from typing import Any

# `Q8_0`, `Q4_K_M`, `UD-Q8_K_XL`, `IQ3_M`, `BF16`, … — matched on a filename boundary so
# `Qwen4` cannot contribute a `Q4`, and the LONGEST token wins inside one name.
_QUANT_RE = re.compile(r"(?i)(?<![A-Za-z0-9])((?:UD-)?(?:IQ|Q)\d+(?:_[A-Z0-9]+)*|BF16|F16|F32)(?![A-Za-z0-9])")
_SAFE_RE = re.compile(r"[^A-Za-z0-9._-]+")


class TargetError(ValueError):
    """The download cannot be placed under <model>/<QUANT> without guessing."""


def _clean_name(repo_id: str) -> str:
    name = repo_id.rstrip("/").split("/")[-1]
    name = re.sub(r"(?i)[-_]GGUF$", "", name)
    name = _SAFE_RE.sub("-", name).strip("-.")
    if not name:
        raise TargetError(f"cannot derive a model name from repo id {repo_id!r}")
    return name


def _quant_of(name: str) -> str:
    hits = [m.group(1).upper() for m in _QUANT_RE.finditer(Path(name).name)]
    if not hits:
        raise TargetError(f"no quant token in {name!r}")
    return max(hits, key=len)


def derive_target(repo_id: str, names: tuple[str, ...] = (), include: str | None = None) -> str:
    """Return `<model>/<QUANT>` for a download, or raise TargetError.

    `names` are the requested file names/globs; `include` is a single --include glob.
    One quant must be common to every name — two quants in one directory would mix a
    sharded set with another size, and the registry row would name one of them only.
    """
    model = _clean_name(repo_id)
    quants: list[str] = []
    for raw in names:
        try:
            quants.append(_quant_of(raw))
        except TargetError:
            # A glob carries the quant in its own literal text (`*UD-Q8_K_XL*`).
            hits = [m.group(1).upper() for m in _QUANT_RE.finditer(raw)]
            if not hits:
                raise
            quants.append(max(hits, key=len))
    if include:
        hits = [m.group(1).upper() for m in _QUANT_RE.finditer(include)]
        if not hits:
            raise TargetError(f"no quant token in --include {include!r}")
        quants.append(max(hits, key=len))
    if not quants:
        raise TargetError(
            "no file names and no --include: a whole-repo download can hold several "
            "quants; name the GGUF files or narrow --include"
        )
    distinct = sorted(set(quants))
    if len(distinct) > 1:
        raise TargetError("mixed quants in one download: " + ", ".join(distinct))
    return f"{model}/{distinct[0]}"


def target_path(
    repo_id: str,
    names: tuple[str, ...] = (),
    include: str | None = None,
    *,
    root: str | os.PathLike[str] | None = None,
) -> Path:
    """`$LLAMA_MODEL_DIR/<model>/<QUANT>` (or `root`), created if missing."""
    base = root if root is not None else os.environ.get("LLAMA_MODEL_DIR")
    if not base:
        raise TargetError("LLAMA_MODEL_DIR is not set, so the model store is unknown")
    path = Path(base) / derive_target(repo_id, names, include)
    path.mkdir(parents=True, exist_ok=True)
    return path


def snapshot_download(repo_id: str, *, local_dir: str | None = None, **kwargs: Any) -> object:
    """huggingface_hub.snapshot_download, defaulting local_dir to <model>/<QUANT>.

    An explicit `local_dir` is passed through untouched.  `allow_patterns` is the quant
    source when no explicit destination is given.

    ``Any`` on the forwarded keywords is the honest annotation, not a shortcut: the values
    come from the caller and go straight to a third-party function whose overloads accept
    ``str``, ``Path | None``, sequences and numbers across a dozen parameters.  A closed
    union cannot express that, and ``object`` made every call fail overload resolution —
    measured 2026-12-13, two ``call-overload`` errors that reddened the repo-wide mypy gate.
    """
    from huggingface_hub import snapshot_download as _snapshot_download

    if local_dir is None:
        allow = kwargs.get("allow_patterns")
        patterns: tuple[str, ...] = ()
        if isinstance(allow, str):
            patterns = (allow,)
        elif isinstance(allow, (list, tuple)):
            patterns = tuple(str(p) for p in allow)
        local_dir = str(target_path(repo_id, patterns))
    return _snapshot_download(repo_id, local_dir=local_dir, **kwargs)


def hf_hub_download(repo_id: str, filename: str, *, local_dir: str | None = None, **kwargs: Any) -> object:
    """huggingface_hub.hf_hub_download, defaulting local_dir to <model>/<QUANT>."""
    from huggingface_hub import hf_hub_download as _hf_hub_download

    if local_dir is None:
        local_dir = str(target_path(repo_id, (filename,)))
    return _hf_hub_download(repo_id, filename, local_dir=local_dir, **kwargs)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="hf_local", description=__doc__.splitlines()[0])
    parser.add_argument("--target", metavar="REPO", help="print <model>/<QUANT> for REPO")
    parser.add_argument("--path", metavar="REPO", help="print $LLAMA_MODEL_DIR/<model>/<QUANT>")
    parser.add_argument("--include", metavar="GLOB", help="a single --include pattern")
    parser.add_argument("names", nargs="*", help="requested file names")
    args = parser.parse_args(argv)
    repo = args.target or args.path
    if not repo:
        parser.error("one of --target/--path is required")
    try:
        if args.path:
            print(target_path(repo, tuple(args.names), args.include))
        else:
            print(derive_target(repo, tuple(args.names), args.include))
    except TargetError as exc:
        print(f"hf_local: {exc}", file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
