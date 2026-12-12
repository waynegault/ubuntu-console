# Box rules for this checkout

This checkout is one of two machines' trees (ASUS ProArt P16, Dell XPS15-9520) and is **never
pushed**: `origin` is `ggml-org/llama.cpp` and push is refused. So nothing box-specific is
versioned here, and the canonical text is not here either.

**The canonical copy is `docs/box-sensitive-code.md` in the ubuntu-console repo.** Read it before
adding anything machine-dependent. In short:

1. No single-box literal in shared code - take it from the host profile, or resolve it at runtime.
2. Dependencies install the host's own build; one dependency mechanism per repo.
3. Each box tends only its own registrations, services and state.
4. Any "verified" hand-back names the box it was verified on.

Where this box's facts live:

| What | Where |
|---|---|
| `LLAMA_SRC`, `LLAMA_BUILD_DIR`, CUDA arch, FA quants | `ubuntu-console/config/hosts.d/<box>.conf` |
| Editor test adapter, this file, the local `pyproject.toml` edits | installed by `ubuntu-console/tools/llama-box/install.sh` |
| The build recipe | `llm-build` in ubuntu-console, driven by `LLAMA_SRC` and `LLAMA_BUILD_DIR` |

Installed by `tools/llama-box/install.sh`; kept out of `git status` by `.git/info/exclude`, so a
`git pull` here is a plain fast-forward with nothing to replay.
