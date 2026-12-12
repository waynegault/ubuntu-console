---
title: Dell XPS15 agent — questions and actions from the ASUS box
description: A cross-box hand-off. The ASUS (ProArtH7607) session has questions and actions only a session ON the Dell XPS15-9520 can answer or perform. Fill in the REPLY block at the end of each item; do not edit the ASK blocks.
---

# Dell XPS15 agent — questions and actions

**Read this first: are you on the Dell?**

```bash
hostname && uname -m && tools/arch.sh
```

You are the intended reader only if `hostname` reads **`XPS15-9520`** and `uname -m` reads
**`x86_64`**. If you are on the ASUS (`ProArtH7607`, `aarch64`), **stop** — these items are
already answered by the box that wrote them, and adding answers from the wrong box is worse
than leaving them empty. Say so in your session's hand-back instead.

**Why this file exists.** Several facts in this fleet are per box and cannot be read from the
other one: a machine-scope VS Code setting, which extensions are installed, and whether a
service is registered. The ASUS session has measured its side and refuses to infer yours —
`docs/box-sensitive-code.md` §1 item 5 makes that a rule, not a preference. So the questions
are written down, each with the exact command and the exact thing to copy back.

**How to answer.** For each item, replace the `REPLY` placeholder (not the `ASK` text) with the
command's own output and a one-line conclusion. Keep the `STATUS:` line — it is how the next
session sees at a glance what is still open. Do **not** reword the questions; if a question is
wrong, add a `CORRECTION:` line underneath rather than rewriting it.

```text
STATUS:  open      ← nothing measured yet
STATUS:  answered  ← command run, output pasted, conclusion written
STATUS:  blocked   ← could not run the command; say what stopped it
STATUS:  n/a       ← the item does not apply to this box; say why
```

---

## 1. VS Code Machine-scope settings — the keys that must differ per box

**ASK.** The ASUS session found `python-envs.globalSearchPaths` carried in **both** the workspace
file (tracked, so you have it too — fixed in `d4918c33`) and this box's *machine* file, where the
extension declares that key `scope: machine` and `${workspaceFolder}` cannot resolve. The machine
file is not in git, so yours is still whatever it was.

Run, and paste all of it:

```bash
cat ~/.vscode-server/data/Machine/settings.json
```

Then answer these three, in order:

1. Does your machine file still contain `python-envs.globalSearchPaths`? If yes, remove it —
   the extension's default is already `[".venv", "*/.venv"]` and a `${workspaceFolder}` value
   there can never resolve.
2. What does `python.defaultInterpreterPath` say? The ASUS box reads `/usr/bin/python3`. If yours
   names a `.venv` that exists on your box, say which path.
3. Are there any other `python-envs.*` or `python.testing.*` keys in your machine file? List them
   verbatim — the ASUS file has `python-envs.alwaysUseUv`,
   `python-envs.terminal.autoActivationType`, `python.analysis.excludeLibraryDiagnostics`, and
   nothing testing-related.

STATUS:  open

```text
REPLY:
   (paste the file)
```

---

## 2. Is `kherring.bats-test-runner` installed on the Dell?

**ASK.** It is *recommended* in `.vscode/extensions.json`, and a recommendation is not an
installation. On the ASUS box it is installed, so the VS Code Testing panel reports **4011**
items for this repo — pytest's 1470 plus that extension's own 2541-item BATS tree. If it is
absent on yours, your panel reads ~1470 for the **same commit**, and anybody comparing the two
figures would conclude the suite had changed.

Run:

```bash
ls -d ~/.vscode-server/extensions/*bats* 2>/dev/null || echo "NOT INSTALLED"
```

Then, if installed, run this **with VS Code already open on this repo** (it needs the live
panel, so run it from a terminal *inside* that window's folder):

```bash
cd /home/wayne/github-wsl/ubuntu-console && .venv/bin/python3 -m pytest tests --collect-only -q | tail -1
```

Answer: installed or not, and the collected total your panel's interpreter reports. State both —
the total and the extension presence — because the comparison only means something as a pair.

STATUS:  open

```text
REPLY:
   extension:
   collected:
   panel total (if you can read it):
```

---

## 3. Does your `.venv` build, and does its `pyvenv.cfg` carry the full version?

**ASK.** The ASUS box's `pyvenv.cfg` read `version_info = 3.14` (major.minor) because `uv` writes
it that way, and the VS Code Python extension then logged *"Invalid version … micro: -1"* and
refused the environment, which hides the whole suite from the Testing panel. `tools/venv-version-info.sh`
(landed 2026-12-12) rewrites that line to the full version and `install.sh` calls it.

Run all four:

```bash
cd /home/wayne/github-wsl/ubuntu-console
grep '^version_info' .venv/pyvenv.cfg
.venv/bin/python3 --version
.venv/bin/python3 -c "import sys; print(sys.version_info)"
tools/venv-version-info.sh
```

Answer: what `version_info` said before the script ran, whether it now carries all three
components, and — the part only you can answer — **whether the `.venv` built cleanly on
`x86_64`**. The two boxes install different wheels; "it installed on the ASUS" is not evidence
for the Dell (`docs/box-sensitive-code.md` §1 item 4).

STATUS:  open

```text
REPLY:
   version_info before:
   version_info after:
   venv built on x86_64:
```

---

## 4. Is the `wsl-console-x64` runner actually serving this repo's CI?

**ASK.** `docs/ci-runners.md` records your runner as `wsl-console-x64` on this repo, registered
per box. An arm whose labels no *online* runner carries does not fail — GitHub **queues** it, and
the run never concludes (measured once at 1 h 57 m). This is your registration to inspect per
`docs/box-sensitive-code.md` §1 item 5; the ASUS session must not act on it.

Run:

```bash
gh api repos/waynegault/ubuntu-console/actions/runners \
  --jq '.runners[] | "\(.name) \(.status) \(.busy) \([.labels[].name]|join(","))"'
systemctl is-active actions.runner.waynegault-ubuntu-console.wsl-console-x64.service 2>&1
```

Answer: does a runner named `wsl-console-x64` read `online`, and does its unit report `active`?
If the unit name differs, say what `systemctl list-units 'actions.runner*'` actually shows.

STATUS:  open

```text
REPLY:
   runner line:
   unit:
```

---

## 5. Anything the ASUS box's `d4918c33` broke on `x86_64`?

**ASK.** That commit is docs, a VS Code workspace setting and one new Python test
(`tests/test_vscode_testing_settings.py`). None of it is architecture-specific as far as the ASUS
box can tell — but "as far as the ASUS box can tell" is exactly the claim the two-box rule says
not to make. Three of the test's assertions read `.vscode/settings.json`; the fourth reads nothing
outside the repo.

Run:

```bash
cd /home/wayne/github-wsl/ubuntu-console
.venv/bin/python3 -m pytest -q tests/test_vscode_testing_settings.py
tools/docs-sync-check.sh
```

Answer: the test's own count of passing cases, and whether the docs gate reads
`Docs are in sync with repo facts.` If either refuses, paste the refusal verbatim.

STATUS:  open

```text
REPLY:
   pytest:
   docs-sync:
```

---

## What the ASUS side already measured (so you need not re-derive it)

Recorded 2026-12-12 at `d4918c33`, on `ProArtH7607` / `aarch64`:

| Fact | ASUS value |
|---|---|
| `.vscode/` tracked? | yes — all three files, so your workspace settings are byte-identical |
| `pytest tests --collect-only -q` | **4011** = 1470 non-bridge + 2541 bridge |
| `tools/test-count.sh` | **3600** = 2526 BATS + 1077 Python |
| `kherring.bats-test-runner` | installed (`0.1.3`) |
| `pyvenv.cfg` `version_info` | `3.14.10` (after the fix) |
| testing stack | `python-envs` manager + pytest + BATS tree |
| `investigator` (different repo) | `useEnvironmentsExtension: false`, pytest only |

---

## Returning the answers

Leave the replies in this file and commit them under your own identity, so the git history names
the box that measured them:

```bash
cd /home/wayne/github-wsl/ubuntu-console
git add docs/dell-handoff.md
git commit -m "docs(dell): answers from the XPS15-9520 to the ASUS hand-off"
git push origin main
```

The ASUS session picks the answers up from `origin/main`. If an item is still `open` when you
leave, say so in your hand-back — an unanswered question is a known gap, and leaving it `open`
records that honestly, where a plausible-sounding answer from the wrong box would not.
