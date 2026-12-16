# We must design Box-Sensitive Code

This repository should be able to be run on **either of two machines**. Both are in use, and a
session may be on either. `AGENTS.md` §1 summarizes this standard; this file is its full text.

*Establish which box you are on before you act* — `uname -m` decides it, and `hostname`
corroborates. Which box a session runs on changes between sessions; never infer it from the repo you
have open.

## The two boxes

| | **Dell XPS15-9520** | **ASUS ProArt P16** |
|---|---|---|
| Architecture | `x86_64` | `aarch64` |
| CPU | Intel Core i9-12900HK, 14 cores (6 P + 8 E), 20 logical | 20 logical (10× Cortex-X925 + 10× Cortex-A725) |
| System RAM | **64 GB** | **128 GB unified LPDDR5X** |
| GPU | Intel Iris Xe iGPU **+** RTX 3050 Ti, 4 GB discrete CUDA VRAM | NVIDIA RTX Spark N1X (Blackwell, `sm_121a`), memory shared with the system pool |
| Hostname | `XPS15-9520` | `ProArtH7607` |
| Repo host profile | `intel-xe-cuda` (ubuntu-console), `xps15` (investigator) | `asus-n1n-rtx-spark` (ubuntu-console), `proart-p16` (investigator) |

## 1. No single-box literal in shared code

Architecture flags, ports, unit names, build directories, model/state roots, thread caps, VRAM
ceilings, RAM sizes and path layouts come from **that repo's own host profile or box config**.
Where the repo has none, resolve at runtime rather than pasting a value.

A literal correct on the box it was written on is **silently** wrong on the other. The failure is
quiet — a port nobody serves, a tree that is not there, a size against a card that box does not
have — not a crash. Correctness on one box is not evidence of correctness on the other.

**This is enforced, not just documented.** `tools/check-box-literals.sh` (run by `tools/lint.sh`,
so on every pre-push and in CI) derives its forbidden set from `config/hosts.d` — every `*_PORT`
the profiles declare, every profile id, both hostnames — and refuses a match in an executable line
under `bin/`, `scripts/` or `tools/`. Comments are exempt by design: naming the box you measured
on is required here. A justified exception carries `# box-literal-ok: <reason>` on the line.

## 2. Dependencies must install the host's own build

- **One dependency mechanism per repo** — `pyproject.toml`, `package.json`, whatever the repo
  already declares. Do not add a parallel list beside it: two lists drift and the second goes
  stale.
- Every dependency resolution must yield the **x86_64 build on the Dell** and the **aarch64
  build on the ProArt**. A dependency pinned for one architecture only is a defect, even if the
  other box happens to have the package cached.
- Pinned binary downloads name the asset per architecture (`linux.x86_64` / `linux.aarch64`,
  `linux_x64` / `linux_arm64`) and pin **both** checksums. An unsupported host is **refused by
  name**, never mapped onto a neighbouring asset.
- The `.venv` (or equivalent) is **gitignored and built per box**. After a rebuild, prove the
  interpreter and at least one wheel-backed import **on that box**. "It installed here" is not
  evidence for there.

## 3. Each box tends only its own registrations and state

- The **x86_64 CI runner belongs to the Dell XPS15-9520**; the **aarch64 runner belongs to the
  ASUS ProArt P16**.
- A session diagnoses, reports and acts on **its own box's** registrations and services only.
  A job queued for the other box's labels is that box's to serve — not a fault to fix here, and
  not something this session investigates.
- Before installing, registering, restarting or re-pointing a runner, establish which box this
  is and which repo the registration serves.
- The same confinement applies to state: this box's services, timers and lanes are yours to
  inspect; the other box's are not.

## 4. State which box a change was verified on

Any hand-back that says "verified" names the box it was verified on. A change verified on one box
and not the other is reported exactly that way — never as "works".

## 5. Box content never lives in a checkout that cannot push

`llama.cpp` is the case that forced this rule. Its checkout's `origin` is `ggml-org/llama.cpp`,
which refuses this fleet's push (403), so anything committed there exists only on the box that wrote
it — and every pull replays it against the same files sitting untracked on disk. That stopped a
rebase on 2026-12-10 and again on 2026-12-12, when the abort also deleted `pyproject.toml` from the
worktree. `llm-build` then needed a second, hand-maintained build recipe (`tools/build-box.sh`)
purely because it could not be pointed at a checkout away from the tree root.

- **Where it lives.** The checkout's box content — this box's editor test adapter, the rules
  pointer, a root `pytest.ini` — is versioned **in this repo**, under `tools/llama-box/`, and
  placed into whichever checkout by `llama-box` (or `tools/llama-box/install.sh`, which has
  `--check`).
- **Nothing tracked is modified, at all.** A local change to an upstream file is not box content
  kept somewhere safe; it is a permanent modification that `git status` reports forever and that a
  pull silently reverts. The first version of this directory did exactly that to
  `pyproject.toml`, and `poetry check` was back to its upstream failure twice in one day. If a
  tracked file seems to need a local edit, the answer is an untracked file that the tool reads
  (a root `pytest.ini`, a `.vscode` adapter) or an upstream fix — never a working-copy edit.
- **The checkout stays a mirror.** `git status` is empty and `git pull` is a fast-forward instead
  of a replay. `tools/build-box.sh` is retired: `llm-build` takes `LLAMA_SRC` for the checkout and
  `LLAMA_BUILD_DIR` for the tree.
- **Its history must hold none of it, reflog included.** After the 2026-12-12 move,
  `git reflog expire --expire=now --all && git gc --prune=now` removed the last reachable copies
  and `git fsck --unreachable` reports 0. A rewrite that leaves the box commits in the reflog has
  not moved the content out at all.
- **Per box.** On the arm64 box the checkout is `~/github-wsl/llama.cpp` and its host profile
  declares `LLAMA_SRC`; on the x86 Dell the checkout **is** `$LLAMA_ROOT`, so no `LLAMA_SRC` is
  declared and nothing about the build path changes — the installer still places the editor files
  and the rules pointer there. (The arm64 side is measured; the x86 side is the suite's control
  case, not a run on that box.)
