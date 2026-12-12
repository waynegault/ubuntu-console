# tools/llama-box — this box's llama.cpp setup, versioned here

The llama.cpp checkout is a **pure upstream mirror**: its origin is `ggml-org/llama.cpp` and push
is refused 403, so nothing versioned inside it can reach the other box, and a local commit there
is replayed on every pull against files that also sit untracked on disk. That combination stopped
a rebase twice (2026-12-10, 2026-12-12) and the second time deleted `pyproject.toml` from the
worktree on `git rebase --abort`.

So the checkout holds no box content of ours. It lives here instead and is placed by one command:

```sh
ubuntu-console/tools/llama-box/install.sh --check    # what would change
ubuntu-console/tools/llama-box/install.sh            # into this box's LLAMA_SRC
```

## What it installs into the checkout

| Path | Content | Why it cannot live in the checkout |
|---|---|---|
| `.vscode/settings.json` | this box's pytest adapter | `.vscode/` is upstream-gitignored |
| `.vscode/test.env` | rendered from the profile: the served binary, the model store | same |
| `BOX-RULES.md` | a pointer to `docs/box-sensitive-code.md` | box rules are this repo's standard |
| `pytest.ini` | the three upstream markers (`heavy`, `slow`, `serial`), so a run started at the repo root knows them | upstream declares them only in `tools/server/tests/pytest.ini`, which a root run does not read |
| `.git/info/exclude` | the paths above | keeps `git status` silent without a tracked `.gitignore` entry |

**Nothing tracked is modified.** An earlier revision of this directory edited `pyproject.toml`
itself - to drop the undeclared `source = "pypi"` and to declare the markers. That left a permanent
modification in a repo whose whole point is to stay a mirror, and a pull reverted it silently
(measured twice on 2026-12-12). The markers now go in the untracked `pytest.ini`; the `pypi` defect
is upstream's to fix, and a manual `poetry check` there exits 1 until they do.

It also **retires `tools/build-box.sh`** from the checkout. That script existed only because
`llm-build` required the build tree to sit inside the checkout it pulled; `LLAMA_SRC` supplies
that now, so two recipes would only drift (they already had: the NCCL flag was wrong in both,
and needed the same fix twice).

## Box awareness

`install.sh` sources `tools/host-profile.sh` and installs **that profile's** facts:

- the checkout comes from `LLAMA_SRC` (the arm64 box: `~/github-wsl/llama.cpp`), falling back to
  `LLAMA_ROOT`, then `$HOME/llama.cpp`;
- `test.env` is rendered from `LLAMA_BUILD_DIR` and `LLAMA_MODEL_DIR`, so no box literal is stored;
- editor files are keyed by profile id (`asus-n1n-rtx-spark/`), and a box with none is skipped with a message
  rather than given the wrong box's settings.

## What each box should see

| | **ASUS ProArt P16** (measured 2026-12-12) | **Dell XPS15-9520** (expected, not yet run) |
|---|---|---|
| checkout | `~/github-wsl/llama.cpp`, declared as `LLAMA_SRC` | `~/llama.cpp` — the checkout *is* `LLAMA_ROOT`, so no `LLAMA_SRC` |
| `llama-box --check` | reports 5 paths, writes nothing | the same 5, different root |
| build path | `llm-build` pulls `LLAMA_SRC`, configures `LLAMA_BUILD_DIR` | unchanged: pulls and builds in place |
| editor files | `asus-n1n-rtx-spark/settings.json` | none yet - add `intel-xe-cuda/` when one is measured |
| after install | `.git/info/exclude` covers the untracked paths | the same steps |

## patches/ — owed upstream, applied to nothing

`patches/owed-upstream-server-tests-download-dir.diff` is a real fix for
`tools/server/tests/utils.py` (`download_file` never created the `./tmp` its wget target needs, so
every `test_lora` case errored). It was a local commit in the checkout until 2026-12-12, which is
the one thing this directory exists to prevent: that mirror had something to push and a tracked
upstream file permanently modified.

The diff is kept for the eventual upstream PR and is applied to no working tree. Applying it locally
would re-create exactly the state that was removed, so it is recorded, not installed. Drop the file
when it lands in `ggml-org/llama.cpp`. Until then, a `tools/server/tests` run started from a
directory without `./tmp` still fails that way - the checkout is upstream, upstream's bug.

`BOX-RULES.md` is rendered into the checkout and points back at `docs/box-sensitive-code.md`, whose
§5 states the rule this directory exists to satisfy: a checkout that cannot push carries no box
content, **and neither its history nor its reflog does** - the 2026-12-12 move ended with
`git reflog expire --expire=now --all && git gc --prune=now`, leaving `git fsck --unreachable` at 0.

`config/hosts.d/intel-xe-cuda.conf` needs no `LLAMA_SRC`: there the checkout is `LLAMA_ROOT`, which
is the default.

## Verification

`tests/unit/44-llm-build-cmake-status.bats` covers the build side (34 cases). The installer itself
is checked by running it twice: the second run must report `unchanged` for every path.
