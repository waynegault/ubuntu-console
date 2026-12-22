# Bash Script Inspection, Improvement & Audit Checklist

A comprehensive, repeatable checklist for auditing the Tactical Console Profile
and its modular architecture. Covers the thin loader (tactical-console.bashrc),
16 profile modules under scripts/ (01-constants through 15-model-recommender,
plus 09b-gog), the numbered utility `scripts/18-lint.sh`, standalone scripts in
bin/, and companion files. Derived from real-world production audits.
Each item includes the rationale, a concrete test command, and the expected outcome.

Scope

The following file classes are in-scope for every audit pass:

- `tactical-console.bashrc` — thin loader
- `scripts/[0-9][0-9]-*.sh` — the numbered profile modules. The CANONICAL list is
  `scripts/_module-list.sh`; re-derived 2026-12-22 it still names **16** modules while
  **29** numbered scripts exist on disk, because several are sub-modules sourced by a
  parent (`11a`-`11f` under `11e`, `09a`-`09e` under `09-openclaw`), not loader
  entries. `18-lint.sh` is a numbered UTILITY, not a module.
- `scripts/09b-gog.sh` — a profile module with a non-numeric name, listed in the same
  canonical list
- `tools/*.sh` — utility scripts. Enumerated by the DIRECTORY, not by a hand-list: the
  hand-list that used to sit here had drifted (21 named against 28 on disk at
  2026-11-28; **35** on disk re-derived 2026-12-22). Read `ls tools/*.sh` for the
  current set; the ones
  an audit pass is most likely to need are `lint.sh`, `run-tests.sh`, `check-contracts.sh`
  (which dispatches to `tools/contracts_check.py`), `check-module-versions.sh`,
  `count-ratchet.sh`, `docs-sync-check.sh`, `check-swallows-staged.sh` and
  `check-repo-boundaries.sh`.
- `tools/hooks/*` — the repo's git hooks (`pre-commit`, `pre-push`, `post-commit`,
  `post-merge`, `_kgraph-auto-rebuild`). Tracked here, NOT in `.git/hooks/`
  (which holds only git's own samples); activated via `core.hooksPath`
- `tools/qwen-hooks/*` — the Qwen agent hooks, installed by absolute path into
  `~/.qwen/hooks/` (`guard-patch-check.sh`, `memory-markdownlint.sh`,
  `post-edit-check.sh`, plus `shell-command-scan.py`)
- `bin/*.sh` — standalone helper scripts
- `bin/tac-exec` — non-interactive function runner (symlinked to `~/.local/bin/`)
- `nas/butler/**` — the versioned mirror of the NAS (butler) shell / Python / conf / php
  tooling (WD MyCloudEX2Ultra; see README's "NAS (butler) mirror"). Its `*.sh` are scanned by
  the swallow check (`nas/**/*.sh`, the one group walked recursively) and by the §18.3 count
  ratchet, and its `*.py` are in `pyproject.toml`'s mypy and pyright scope — but
  `tools/lint.sh`'s whole-tree pass does NOT reach `nas/` (it enumerates `scripts/`, `tools/`,
  `tools/qwen-hooks/` and `bin/`), so its shell files are shellchecked only when staged
- `env.sh` — library loader for non-interactive shells
- `install.sh` — installer
- `tools/lint.sh`, `tools/run-tests.sh` — CI helper scripts
- `tests/*.bats` — BATS test files at root level
- `tests/unit/*.bats` — BATS unit test files
- `tests/integration/*.bats` — BATS integration test files
- `tests/test_bats_bridge.py` — Pytest parametrize bridge for BATS suites
- `tests/test_kgraph.py` — Python tests for kgraph package
- `tests/test_source_import.py` — source adapter, idempotent replacement/pruning, layer provenance, and the scored-edge end-to-end
- `tests/test_models.py` — Pydantic model tests (GraphNode, GraphEdge, Graph, GraphBuilder)
- `tests/test_<module>.py` — per-module kgraph tests (call_flow, update, life_index, benchmark, mcp_server, pr_dashboard, validate, server, report, cli, memory_import, projection, ast_extractor, source_import), split out of the former `test_untested_modules.py` (card 842f2b93); `tests/_kgraph_fixtures.py` holds the shared graph fixtures
- `tests/conftest.py` — Pytest fixtures (BATS serialization via flock)

Inventory re-derived 2026-12-22: 90 `tests/*.py` files (plus 7 `tests/e2e/test_*.py`),
3 root `.bats`, 130 `tests/unit/*.bats` and 6 `tests/integration/*.bats`. The per-file list
above is illustrative, not exhaustive — a new suite in any of those directories
joins the audit even when it is not named here. (Superseded censuses: 2026-11-28 read
59 Python, 116 unit; 2026-11-21 read 66 Python, 4 e2e, 112 unit. The counts rose
because suites were split and added, not because coverage moved.)

- `pytest.ini` — Pytest configuration (markers, testpaths)
- `scripts/kgraph/models.py` — Pydantic models (GraphNode, GraphEdge, Graph, GraphBuilder, ConfidenceLevel)
- `scripts/kgraph/calibrate.py` — calibration harness for the two INFERRED/AMBIGUOUS
  thresholds (GRAPHRAG-JEV-005-CALIB): `--export` draws a sample with the score withheld
  from the labelling file, `--score` turns filled-in labels into per-signal
  precision/recall curves. Tests: `tests/test_kgraph_calibration.py` — that file pins the
  harness's honesty, not a calibration
- `scripts/kgraph/source_import.py` — the MemorySource protocol and markdown adapter: a source becomes a files/chunks store the existing scored-edge ingest reads; `source_meta` keeps layer provenance (KG-SOURCE-001)
- `scripts/kgraph/templates/kgraph.html` — Cytoscape.js viewer template
- `config/concept-aliases.json` — kgraph concept classification data
- `tools/hooks/pre-push` — whole-tree gates judged against HEAD. Every gate now
  announces its start ("gate 1/2", name, clock time, cap), prints a still-running
  line every `PRE_PUSH_GATE_TICK_SECS` (default 20 s) while it works, and reports its
  own duration; a gate past `PRE_PUSH_GATE_TIMEOUT_SECS` (default 1800 s) is a
  **TIMEOUT refusal** — never a pass and never a gate failure — and the remaining
  gates are named as skipped. Why: a whole-tree `tools/lint.sh` can legitimately take
  minutes on a busy box, and silence for that long is indistinguishable from a wedged
  hook, so pushes were being killed mid-gate (2026-11-06, pushing 285bbaa4). Model
  cap for a hang, not a budget: the worst honest measurement is ~350 s contended.
  Suite: `tests/unit/76-pre-push-gate-visibility.bats`
- `tools/hooks/pre-commit` — pre-commit hook: runs `tools/lint.sh --staged`
  (bash -n + shellcheck on staged `.sh`) then
  `tools/check-module-versions.sh --staged`. Bypass: `git commit --no-verify`
- `tools/hooks/post-commit`, `tools/hooks/post-merge` — kgraph auto-update
- Activate all three with `git config core.hooksPath <repo>/tools/hooks`;
  `install.sh` does it. The hooks are tracked (reviewable, diffable) precisely
  because `.git/hooks/` is not version-controlled — a hook inlined there drifted
  from `tools/lint.sh` on 2026-09-15 when only one copy of its shellcheck flags
  was updated. Keep persistent checks in `tools/`, never inline in a hook.
- `systemd/*` — systemd unit files. These are per-box LANE declarations, not shared
  code: a unit names one model, one port and one card, so its absence on the other box
  is not an orphan. §14 audits the declaration, not a repo-wide lane set.
- `tools/box/**` — the single source of truth for hardware profiles: `models.py`
  (typed profile, `compute_effective_vram_mb`), `profiles.py` (the two declared boxes),
  `conf_facts.py` (reads `config/hosts.d/<id>.conf`), `prober.py` (detection) and
  `cli.py` (`python -m tools.box detect|query|export-env`). §14 audits it.
- `tools/host-profile.sh` — the shell resolver: picks the box's profile (override, then
  `~/.llm/host-profile`, then detection) and exports its facts. `config/hosts.d/*.conf`
  — the per-box declarations it selects; the `TAC_HOST_PROFILE_*` lines are matching
  metadata, everything else a value the console reads. §14 audits both.
- `tests/test_box_awareness.py` — the parity gate for BOTH profiles' declared facts
  (arch, memory model, VRAM, serving shape, ports). Run it after any conf change.
- `config/kv-recall-baseline.tsv` and `config/wslconfig` — machine-local MEASUREMENTS,
  gitignored by design. Audit their ignore status (§14.9), never their contents.

Files excluded by `.gitignore` are out of scope — with the box-local exception above: a
machine-local file that becomes TRACKED is the defect §14.9 exists to catch. Companion
config files (`config/quant-guide.conf`, `*.json`) are reviewed for correctness but not
subject to shell-specific checks.

Usage: Work through each section top-to-bottom. Mark items [x] as you
go. Items marked 🔧 require code changes; items marked 🔍 are read-only checks.

How to run a full pass (added 2026-09-16, after the first complete one)

A full pass is 252 items and is not one sitting. What worked:

- Split it by section across parallel auditors, then verify every FAIL yourself
  with the command that produced it. An auditor's report is evidence, not truth:
  the first full pass produced real findings and also two that did not survive
  re-running the command that was supposed to prove them.
- Audit read-only. Fixes land afterwards as their own commits. Editing files while
  the pass is still reading them makes the remaining sections describe a tree that
  no longer exists, and any finding touching an edited file must be re-derived.
- Re-run the pass after fixing. "Fixed" is not "verified fixed".

Four rules the first pass earned:

- **A check whose command cannot run is a FAILURE of the check, not a pass.** Three
  commands in this document had never executed: 5.4's was a BRE in which `|` is
  literal, 6.2's had a literal newline inside a character class, and 6.3's was
  matching 245 arithmetic lines instead of the ~52 subshell openings it aimed at.
  All three were corrected on 2026-09-16. Treat "grep: Invalid regular expression"
  or a conspicuously empty result as the finding.
- **Every clean result needs a control.** Prove the probe CAN fail before believing
  it passed. Worked example: `bash -n` against `/usr/bin/bash` appeared to confirm
  the autotune benches parse under Bash 5.2 — but `/usr/bin/bash` is a symlink to
  the Homebrew bash 5.3.9, so the probe ran the very interpreter it claimed to rule
  out. A green that cannot go red is worth nothing.
- **Re-derive every count from the repo.** A number asserted in two places and
  checked in one drifts in the other — which is why `tools/docs-sync-check.sh`
  exists, and it caught README's test totals going stale by four on 2026-09-16.
- **Measure the artefact, not the label.** `/proc/PID/exe` over `comm`,
  `dpkg --verify` over a version string, `grep -c '^@test'` over a documented
  test count.

**Added 2026-09-18, after a pass that ran against a moving document and found three dead probes.
These are instructions for an agent running this checklist, not historical notes:**

- **Freeze the revision and name it.** Do not edit this file while a pass reads it. On
  2026-09-18 it grew 3019 → 3030 lines mid-pass, so a running auditor's line windows stopped
  matching the section boundaries it was given and its findings required re-derivation. Pass
  the commit hash to every auditor; a pass against a moving target is not a pass.
- **A report with no failing control is not evidence.** Ask any delegated auditor for the
  command that WOULD have failed had the probe been blind. On 2026-09-18 six delegated passes
  returned mostly NOT-RUN, and one PASS was self-flagged as having proved nothing.
- **Date every count, because fixing moves it.** Two of this document's own §17.1 fixes removed
  two of the directives that item counts, so its figure is dated, not eternal.
- **A comment can break a tool two ways.** Never reproduce a directive's literal text in prose —
  it becomes a phantom hit for every grep-based audit, including §17.1's own; and never start a
  prose line with the token the directive parser scans for, because a comment reading
  "shellcheck reports …" failed the entire file with SC1073/SC1072 on 2026-09-18.
- **Suspect the probe before the code, and prove which it is by equivalence.** Three dead probes
  have now been found in this document: §5.4, §6.2 and §6.3 (2026-09-16), then §2.1.3 and §6.1
  (2026-09-18 — §2.1.3 matched nothing anywhere, §6.1 matched every line mentioning `echo`).
  When a probe returns zero or thousands, reduce the pattern and show both forms return the same
  thing; that is what proved §6.1 blind.

**Added 2026-11-28 — record the BOX, not just the commit.** The repo serves two machines
with one tree (`asus-n1n-rtx-spark`: aarch64, one 128 GiB unified-memory GPU; `intel-xe-cuda`:
x86_64, an Intel Xe iGPU plus a 4 GiB RTX 3050 Ti). Run
`.venv/bin/python3 -m tools.box detect` before the pass and cite the id beside every
measurement. A GPU-count, VRAM or lane finding is a fact about the box it ran on until
re-measured on the other; §14 is the item set for that difference.

Table of Contents

Pre-Flight

Security — Critical

Safety — Critical

Correctness & Clean Code — High

Robustness — High

Efficiency & Native Bash — Medium

Portability — Medium

Style & Formatting — Medium

Documentation & Future-Proofing — Medium

Refactor & Maintainability — Low

Testing & CI — Low

llama.cpp Integration — Medium

Cross-Script Consistency — Medium

Box Awareness — High

AI Agent Access — High

Final Validation

New Insights & Standards (2026-09-12)

Field Notes — the 2026-09-16 pass

1. Pre-Flight

Before making any changes, establish a baseline and ensure foundational rules are met.

#

Check

Command / Action

Expected

1.1

🔍 Record file line count

wc -l <file>

Note baseline

1.2

🔧 Mandatory version variable

Loader: `grep 'TACTICAL_PROFILE_VERSION=' <file>`. Modules: `grep '^# Module Version:' <file>`.

For the loader: `_TAC_LOADER_VERSION="N"` near the top; `TACTICAL_PROFILE_VERSION` auto-computed as `${_TAC_LOADER_VERSION}.${_tac_mod_sum}`. For each module in scripts/: `# Module Version: N` comment in the header block. All modules must have this comment to satisfy the `grep '^# Module Version:'` check used in cross-script tests.

1.3

🔧 Mandatory AI instruction

grep 'AI INSTRUCTION' <file>

For the loader: `# AI INSTRUCTION: Increment version on significant changes.` above the version variable. For each module: an AI instruction block stating that on any change the module's `# Module Version: N` comment must be incremented (`TACTICAL_PROFILE_VERSION` then auto-computes from the sum of all module versions).

1.4

🔍 Ensure clean git state

git status --short

Working tree clean (or stash first)

1.5

🔍 Create a checkpoint

git stash or cp <file> <file>.bak

Backup exists

1.6

🔍 Identify target shell

head -1 <file>

`#!/usr/bin/env bash` or `#!/bin/bash` for standalone scripts. Sourced modules and tracked hook libraries (`tools/hooks/_kgraph-auto-rebuild`) use `# shellcheck shell=bash` instead of a shebang. The `nas/butler/` mirror is the exception: its scripts run on the Debian NAS and deliberately use `#!/bin/sh` (11 at 2026-11-21) — foreign code for a different target, not a repo shebang.

1.7

🔍 Record baseline error count

shellcheck -s bash -x --source-path="$PWD" <file> 2>&1 | grep -c 'In '

Note baseline finding count for before/after comparison

1.8

🔍 Verify file is UTF-8 without BOM

file <file>

Reports "UTF-8 Unicode text" or "ASCII text", never "with BOM"

1.9

🔍 Check for carriage returns

grep -Pcn '\r' <file>

Zero matches (no Windows \r\n line endings)

1.10

🔍 Verify file ends with newline

tail -c 1 <file> | xxd | grep -q '0a'

Last byte is 0x0a (newline)

1.11

🔧 Mandatory end-of-file comment

grep -v '^[[:space:]]*$' <file> | tail -1

Last non-blank line must mention `end of file`, AND the file must end with a newline
(`tail -c 1 <file> | xxd -p` prints `0a`). Two accepted forms: the plain
`# end of file`, and the older two-line trailer (`# end of file`, blank,
`# end of file marker`) that 23 files still carry. In the two-line form the last
non-blank line is the `marker` one, which is why the check greps for the phrase
rather than matching the line exactly. Both halves are checked because they rot
independently: `bin/llama-gpu-clear.sh` had the comment but no final newline, and six
files had neither — all fixed 2026-09-16.

COVERAGE GAP, closed for `tools/hooks/*` on 2026-11-21: the automated hygiene tests
(`tests/tactical-console.bats`, "hygiene: all scripts end with …") glob `scripts/*.sh`,
`bin/*.sh`, `install.sh`, `tools/*.sh` and `tools/qwen-hooks/*.sh`, and all 5 tracked files
in `tools/hooks/*` (`pre-commit`, `pre-push`, `post-commit`, `post-merge`,
`_kgraph-auto-rebuild`) now carry `# end of file`. That leaves only the `nas/butler/`
mirror outside the repo's Bash EOF convention.

1.12

🔍 Shellcheck directives documented

grep 'shellcheck disable' <file>

Each disabled rule has a rationale comment on the line above or same line.
File-level `# shellcheck disable=...` lists must be MINIMAL: only the codes the
file actually produces. Audit by removing the line and reading what shellcheck
reports, then declaring exactly that set — 2026-09-12 narrowed every module
this way (07-telemetry, 09-openclaw and 11-llm-manager need no file-level
suppression at all). Note `-x`/`external-sources=true` does not help here:
these are structural cross-module findings (a var owned by another module →
SC2034/SC2154) that no source-following can resolve.

1.13

🔍 Host shell integrity

`ls -la /usr/bin/bash /usr/bin/bash.distrib; dpkg-divert --list | grep 'usr/bin/bash'; dpkg --verify bash`

`/usr/bin/bash` must be a KNOWN, DELIBERATE interpreter rather than whatever dpkg
last happened to write.

**WITHDRAWN as an arrangement, 2026-11-20 — the substitution described below no
longer exists on this box, and the audit that recorded it is wrong about the state.**
The 2026-11-11 audit (§1.13 of the audit record, removed from the tree as a stale
record on 2026-11-28 — it remains in git history at `df5fb8aa`) already measured
"no symlink, no `.distrib`, no diversion" on `asus-n1n-rtx-spark`; re-measured
2026-11-20 at `27a6b32c`: `dpkg -S /usr/bin/bash` answers `bash: /usr/bin/bash`,
`ls /usr/bin/bash.distrib` is absent, `dpkg-divert --list | grep usr/bin/bash` is
empty, `dpkg --verify bash` is silent, and `/usr/bin/bash --version` reports
`5.3.9(1)-release`, which is the packaged `bash 5.3-2ubuntu1`'s version.
`/home/linuxbrew/.linuxbrew/bin/bash` does not exist. So the check still has teeth
(it catches a *future* substitution), but its "expected" answer is now the packaged
bash, not a diversion — read the three observations above, not the paragraph below.

The paragraph that follows records the 2026-09-16 experiment that was **reverted**:
the box then ran Homebrew 5.3.9 at `/usr/bin/bash`, replacing packaged
`bash 5.2.21-2ubuntu4`, registered as a dpkg diversion so it survived apt:

    local diversion of /usr/bin/bash to /usr/bin/bash.distrib

so an `apt upgrade bash` writes the new binary to `/usr/bin/bash.distrib` and leaves
the symlink alone. Proven 2026-09-16 by reinstalling the package: the symlink
survived, and `dpkg --verify bash` went from reporting `?M5?????? /usr/bin/bash` to
silent — the substitution stopped being a modified package file. `/bin` is a symlink
to `usr/bin` here, so this one path covers both.

dpkg warns that diverting a file from an Essential package is dangerous, so this
check exists to catch the two ways it can still go wrong:

- `/usr/bin/bash` DANGLING (Homebrew removed) — the system's shell is missing.
- `/usr/bin/bash.distrib` NEWER than the running bash — apt shipped a bash update
    that is installed but NOT in effect, so packaged fixes are sitting unused.

Revert the arrangement entirely with:
`sudo rm -f /usr/bin/bash && sudo dpkg-divert --local --rename --remove /usr/bin/bash`

(The revert has since been performed: as of 2026-11-20 the box is back on the
packaged bash and every probe above reports the packaged arrangement.)

2. Security — Critical

These issues can lead to arbitrary code execution, data exfiltration, or
privilege escalation. Fix all findings before proceeding.

2.1 Remote Code Execution

#

Check

Command

Expected

2.1.1

🔧 No curl | bash / wget | sh

grep -nE '(curl[^|;\n]*\|[[:space:]]*(bash|sh)|wget[^|;\n]*\|[[:space:]]*(bash|sh))' <file>

Zero matches (comments OK)

2.1.2

🔧 No eval on untrusted input

grep -n '\beval\b' <file>

Zero matches, or each use verified safe

2.1.3

🔧 No source of untrusted paths

`grep -nE '(^|[;&|!]|\bif\b|\belif\b|\bthen\b|\bdo\b)[[:space:]]*(source|\.)[[:space:]]+["$~./]' <file>`

All source targets are trusted/validated. **The command that used to be here could not fail:**
`grep -n '\bsource\b|\. '` is a BRE, so `|` is literal and it matched *nothing* — not even in
`env.sh` (3 real sites) or `tactical-console.bashrc` (6). That is a green that cannot go red, the
same defect class the preamble records as fixed for 5.4, 6.2 and 6.3 (2026-09-16). The replacement
above is anchored at a command position and requires a path-like target; re-verified both ways on
2026-09-18 — it finds `env.sh`'s sites *including* `if ! source "$_tac_lib_f"`, returns 0 on a
prose-only markdown file, and matches a synthetic `if ! source "$x/y"`. Re-derived same day:
**100 sites** across `*.sh`/`*.bashrc`/`*.bats`. A first attempt at the fix (just adding `-E`)
was ALSO wrong, silently matching ordinary prose — `. The`, `. A`, `. This` — which is why the
target must look like a path; anchoring is what makes this discriminate.

2.2 Secrets & Credentials

#

Check

Command

Expected

2.2.1

🔧 No hardcoded passwords/tokens

grep -niE 'password|passwd|secret|token|api.key' <file>

Only pattern-matching or env-var reads

2.2.2

🔧 No API keys in plain text

grep -nE '[A-Za-z0-9]{32,}' <file>

No long random strings that look like keys

2.2.3

🔍 Secrets loaded securely

Inspect all credential reads

From env vars, files with 600 perms, or secret managers

2.2.4

🔧 Prevent log leakage

`grep -nE 'set -x|set -o xtrace' <file>`

set -x is not enabled across blocks processing credentials. **The command that used
to be here was a BRE** (`'set -x|set -o xtrace'`), in which `|` is literal, so it
could never match. Re-derived 2026-10-25: the `-E` form also returns 0, so the
expected result stands — but the old zero was not evidence.

2.3 Privilege & Permissions

#

Check

Command

Expected

2.3.1

🔧 No sudo in startup path

grep -n '\bsudo\b' <file>

None in code that runs at source-time; OK in explicit functions

2.3.2

🔧 No chmod 777

`grep -nE 'chmod 777' <file>; grep -nE 'chmod a\+rwx' <file>`

Zero matches. **The old command was a BRE** (`'chmod 777|chmod a+rwx'`), in which
`|` is literal, so it could never match. Re-derived 2026-10-25: the two-branch form
returns one hit — a regex literal in `tools/qwen-hooks/post-edit-check.sh:137`, not a
chmod — so the answer is still zero.

2.3.3

🔧 No chown root without justification

grep -n 'chown root' <file>

Zero or justified

2.3.4

🔍 Temp files use mktemp

`grep -nE '>[[:space:]]*"?[$]?[{]?(TMPDIR|/tmp|/dev/shm)' <file | grep -vE ':[0-9]+:[[:space:]]*#'`

All temp files created via mktemp or atomic .tmp → mv. **The probe that used to be here asked for a
substring rather than for the thing:** `grep -nE 'tmp|temp'` returns **375** lines over the corpus,
25 of them prose ("attempt", "template"), so it could neither find a write to a temp path nor tell
one from a comment about it. The probe above asks the actual question — a redirection *into* a temp
location — and returns **21** sites. They are one design, not 21 oversights: 18 are in
`scripts/autotune-model.sh`, `$$`-suffixed scratch files (`/tmp/at-metrics-$$`, `/tmp/at-tps-$$`,
`/tmp/at-served-ctx-$$`) whose name the reader reconstructs from the same `$$` — a documented
in-process hand-off (the helper's own comment: it writes `decode|prefill` in tok/s to
`/tmp/at-metrics-$$` "for callers that …", `autotune-model.sh:904`) — so `mktemp` would mean
threading a variable to every reader to buy an unpredictability the `$$` already provides per run.
(Those 18 include one name keyed by model rather than PID, `/tmp/at-ttft-${MODEL}-c${c}.log` at
`:1971`.) The other three sites are `/tmp/llm-modelshell.$$.pid`
(`scripts/11e-llm-model.sh:1202`, the documented PID-file protocol),
`/tmp/autotune_verify_use_${model_num}.log` (`scripts/11b-llm-autotune.sh:457`), and
`/tmp/burn_transport_recover_use.log` (`scripts/11f-llm-runtime.sh:302`) — the last carrying no key
at all, and the only one a concurrent run could clobber. All three are on the autotune/bench path,
which the GPU lock serializes, so none has collided. Noted, not changed: this is a read-only check,
and making those names unique is a behaviour change on the bench path rather than a cleanup.

2.3.5

🔧 No world-writable output files

`grep -nE 'chmod[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*[0-7][0-7][2367]([[:space:]]|$)|chmod[[:space:]]+(-[a-zA-Z]+[[:space:]]+)*((o|a|ugo|go|uo)[+]?|\+)[rwxXst]*w([[:space:]]|$)|umask[[:space:]]+0{1,4}([[:space:]]|$)' <file | grep -vE ':[0-9]+:[[:space:]]*#'`

Zero matches. **The probe that used to be here could never match anything:** it was written without
`-E`, so in a BRE both `|` and `+` are literal, and the pattern required the literal text
`chmod.*o+w|chmod.*666`. Proved by control — `chmod o+w file` does not match it. Its "Zero matches"
was therefore not evidence. This is the same defect §5.4 records having been fixed in the 2026-09-16
sweep; this instance was missed in it.

Re-derived 2026-09-18 at `f7403d24` with a probe that can fail: **0 sites**, against **17**
`chmod`/`umask` lines actually present in the corpus — that coverage count is what makes the zero
mean something rather than being vacuous. The probe reads the world permission as the *last* octal
digit, so `666`/`777` are flagged and `755`/`700`/`644`/`600` are not; symbolically it accepts
`o+w`, `a+w`, `ugo+w`, `go+w` and bare `+w`, and rejects `u+w`, `g+w` and `ug+w` — the last of which
was a false positive in the first draft of this probe, found by adding it to the must-not-match set.
Controls: 9/9 must-match samples match, 0/10 must-not-match samples do not.

2.3.6

🔧 Cache files secured with chmod 600

grep -n 'umask 077\|chmod 600' <file>

All cache files containing credentials or sensitive data use restrictive permissions

2.3.7

🔍 /dev/shm files are user-owned

ls -la /dev/shm/tac_*

All tac_* files owned by the user, mode 600 or 644

2.4 Process, Path & Signal Safety

#

Check

Command

Expected

2.4.1

🔧 No . in PATH

grep -n 'PATH=.*:\.:' <file>

Zero matches

2.4.2

🔧 pkill -x not pkill -f

`grep -n 'pkill -f' <file> | grep -vE ':[0-9]+:[[:space:]]*#'`

Zero code matches (use -x for exact match). Re-derived 2026-10-25: the two hits are
prose comments (`scripts/autotune-model.sh:415`, `bin/interview-benchmark.sh:12`),
which the comment filter now removes — the unfiltered probe reported them as findings.

2.4.3

🔧 No unquoted command substitution in kill

grep -n 'kill \$(' <file>

All quoted: kill "$pid"

2.4.4

🔧 pkill scoped to current user

`grep -n 'pkill' <file> | grep -vE ':[0-9]+:[[:space:]]*#'`

All pkill calls use -u "$USER" to avoid killing other users' processes. Re-derived
2026-10-25: every real invocation carries `-u`; the eight non-`-u` hits are prose
comments or warnings (e.g. `scripts/11d-llm-gpu.sh:430`), which the comment filter
removes.

2.4.5

🔧 Killed processes verified before cleanup

Inspect kill/pkill calls

After pkill, sleep before assuming process is dead; verify with pgrep

2.5 Input Handling

#

Check

Command

Expected

2.5.1

🔧 No unquoted $@ or $*

grep -nE '\$@|\$\*' <file> | grep -v '"'

All uses double-quoted: "$@"

2.5.2

🔧 No unquoted variable in [[ ]]

grep -nE '\[\[.*\$[a-zA-Z]' <file>

Variables quoted (except inside (( )))

2.5.3

🔧 No injection via variable in printf format

grep -n 'printf.*\$' <file>

Variables in args, not format string

2.5.4

🔧 No unquoted variable expansion in paths

grep -nE 'rm.*\$|mv.*\$|cp.*\$' <file>

All path variables double-quoted to prevent word splitting on spaces

2.5.5

🔧 read -r always used

grep -n '\bread\b' <file> | grep -v '\-r'

All read calls use -r to prevent backslash interpretation

2.5.6

🔧 IFS-sensitive reads are explicit

grep -n 'IFS=' <file>

IFS changes are local to the read or restored afterward

2.6 Race Conditions & Atomicity

#

Check

Command

Expected

2.6.1

🔍 File writes use atomic pattern

grep -nE '> .*\$|>> ' <file>

All writes to shared state use tmp→mv atomic pattern, not direct overwrite

2.6.2

🔍 Lock files used for concurrent access

Inspect scripts callable from timers/cron

flock or lockfile guards present for scripts executed by systemd timers

2.6.3

🔍 PID file staleness handled

Inspect PID file reads

PID files are validated (process still alive) before trusting content

2.6.4

🔍 No TOCTOU on file checks

Inspect [[ -f ... ]] followed by operations

Check and use are in the same atomic block where possible

3. Safety — Critical

Prevent the script from damaging the host environment.

#

Check

Command

Expected

3.1

🔧 Interactive shell guard

`grep -n "case \$- in" <file>`

Non-interactive shells exit early in profiles — the loader (`tactical-console.bashrc:53`) and
`scripts/14-wsl-extras.sh:158`. Expect **one known false positive**, not zero:
`scripts/12-dashboard-help.sh:513` *echoes* the idiom (`$(case $- in (*i*) …)`) to print the
interactive state, so three hits are two guards. Re-derived 2026-09-18 (line numbers
2026-10-22): 2 guards across
`*.sh`/`*.bashrc`. This item is about PROFILES, not every module — a reading that demanded a
guard in each of the 16 numbered modules would report 14 false failures (they define
functions and are sourced by the guarded loader).

3.2

🔧 No background daemons at source-time

grep -nE 'nohup|&$|disown' <file>

bg processes only inside explicit user-invoked functions

3.3

🔍 Strict Mode (scope-dependent)

head -10 <file>

Strict mode requirements vary by file type:

- **Loader + sourced modules** (`tactical-console.bashrc`, `scripts/[0-9][0-9]-*.sh`): MUST NOT use `set -euo pipefail` (breaks interactive shell — see 3.8).
- **`install.sh`**: SHOULD use `set -euo pipefail`.
- **`bin/*.sh`**: MAY use `set -euo pipefail`. The premise that used to be here —
  "sourced into the environment via install.sh symlinks, so MUST NOT use `set -e`" —
  is wrong on both halves: `install.sh` installs them as `exec` shims (`launcher()`)
  or symlinks that are invoked as COMMANDS, never sourced. Two of them,
  `bin/bench-timeout-runner.sh:54` and `bin/tac_hostmetrics.sh:19`, legitimately use
  `set -euo pipefail` (verified 2026-09-16).
- **Standalone utilities under `scripts/`** (e.g. `oc-update-enhanced.sh`,
  `qwen-transcript-retention.sh`, `spec-decode-bench.sh`): MAY use `set -euo pipefail`
  or `set -uo pipefail`. They are entry points, never sourced by either loader, so the
  interactive-shell prohibition above does not reach them.
- **`tools/lint.sh`, `tools/run-tests.sh`**: document an intentional omission with a
  comment if `set -e` is absent (e.g., bare `(( ))` operators return exit 1 on zero).
  `tools/lint.sh` has `-e`; `tools/run-tests.sh:16` deliberately omits it so that one
  failing suite cannot abort the run before the summary is printed — that reason is
  now stated in the file (2026-09-16) rather than left to be guessed.

3.4

🔍 Subshell error inheritance

grep -n 'set -E' <file>

set -E is used if trapping ERR so subshells trigger traps

3.5

🔍 Trap cleans up on signals

grep -n 'trap' <file>

Traps handle EXIT, INT, TERM, ERR properly

3.6

🔧 No rm -rf with variables

grep -n 'rm -rf.*\$' <file>

Variable is validated non-empty; path is anchored

3.7

🔧 No destructive operations on unvalidated paths

grep -nE 'rm -rf|rm -f' <file>

Every rm target is either a literal path, validated non-empty, or under a known safe directory

3.8

🔧 set -euo pipefail NOT used in sourced profiles

Inspect .bashrc files

Profiles sourced into interactive shells MUST NOT use set -e (breaks interactive use). Standalone scripts SHOULD use it.

3.9

🔍 ERR trap tolerates expected failures

Inspect ERR trap handler

ERR trap filters exit code 1 (normal grep/test/[[ "not found" returns) to avoid log flooding

3.10

🔧 sudo calls are gated with sudo -n

grep -n 'sudo' <file>

All sudo calls in startup paths use sudo -n (non-interactive) to avoid hanging on password prompt

3.11

🔍 Background processes tracked for cleanup

grep -n '&$\|&)' <file>

Background PIDs are captured in an array and killed on EXIT trap

3.12

🔧 No infinite loops without a timeout or break condition

Inspect while/for loops

All loops have a bounded iteration count, timeout, or explicit break condition

3.13

🔧 Network calls in startup path are non-blocking

Inspect code executed at source-time

No curl/wget/nc calls in the startup (source-time) path; all behind functions or lazy caches

3.14

🔍 Startup does not hang if network is down

Inspect __bridge_windows_api_keys and similar

All pwsh.exe / typeperf.exe calls have timeout wrappers

4. Correctness & Clean Code — High

4.1 Syntax & Static Analysis

#

Check

Command

Expected

4.1.1

🔍 bash -n passes

bash -n <file>

Exit code 0, no output

4.1.2

🔍 ShellCheck passes (all severities)

shellcheck -s bash -x --source-path="$PWD" <file> (no `-S` severity filter)

Zero findings at all severity levels (error, warning, info, style). The invocation
above is the canonical one — the same flags `tools/lint.sh` runs, where
`-x --source-path` resolves the source-following SC1090/SC1091 class rather than
hiding it.

Directives: this repo DOES carry `# shellcheck disable=` lines — **25 across 14 files** at the
2026-09-16-era tip (`4381948d`), down from 37 across 25 before the module-graph change in
`tools/lint.sh` (§17.1), and **20 across 14** when re-derived on 2026-10-25 (20 across 13 on
2026-09-18) — five were removed by
fixing their cause or proving them redundant, not by adjusting the count (two cause-fixes in
§17.1, `bin/tac-exec`'s and the two in `tactical-console.bashrc` that its file-wide directive at
`:47` already covered). The "22 across 12 files" that used to be here
reproduces under NO scope of the command, at either revision — measured with
`git grep -c 'shellcheck disable=SC' <rev> -- scripts bin tools tests tactical-console.bashrc env.sh`.
The wording before that claimed the repo carried
none, which made this item unpassable and meant the count was never tracked. What the
repo requires is not zero directives but MINIMAL, REASONED ones: narrow where the
cause is local, with a note saying why. (The instruction that `disable=SC2034` /
`SC2154` be removed by "fixing the cause" per file is what led to linting the module
graph instead — a module's interface is only visible alongside its consumers.)

4.1.3

🔧 Fix all ShellCheck errors (SCxxxx)

Address each finding

Severity error = must fix; warning = should fix; info = evaluate

4.1.4

🔍 No syntax errors in embedded awk/sed

Inspect awk/sed snippets

All embedded awk/sed programs are syntactically correct and tested

4.1.5

🔍 No deprecated bash constructs

grep -nE '\$\[|\blet\b' <file>

Use $(( )) instead of deprecated $[ ]. Use (( )) instead of let.

4.2 Control Flow (Longhand Bash Enforced)

#

Check

Command

Expected

4.2.1

🔧 No golfed `&&` / `||` logic for branching

grep -nE '&&.*\|\||.*&&[^&]' <file>

Use explicit if/then/else instead of cmd && success || failure (which is NOT equivalent to if/then/else when success can fail)

4.2.2

🔧 Multi-line statements

Inspect script

Avoid ; to chain commands on one line. Use newlines.

4.2.3

🔍 All case branches end with ;;

shellcheck catches this

No fall-through warnings

4.2.4

🔧 case statements have a default *) branch

grep -A5 'case.*in' <file>

Every case has a *) catch-all for unexpected inputs, or a comment explaining why not

4.2.5

🔧 No compressed if/then on single lines

grep -nE 'if .*;.*then' <file>

Each if, then, else, elif, fi on its own line for readability

4.2.6

🔧 No compressed for/while on single lines

    grep -nE 'for .* do .* done' <file>

Loop body on separate lines; do/done on their own lines

4.2.7

🔧 Consistent return vs exit usage

Inspect functions vs scripts

Functions use return. Only top-level scripts use exit. Never exit from a sourced file.

4.2.8

🔧 No nested functions that capture outer scope unexpectedly

grep -n 'function.*function\|function.*()' <file>

If nested functions are used, comment explains dynamic scoping dependency

4.3 Variable Handling, Types & Dead Code

#

Check

Command

Expected

4.3.1

🔧 Separate declare and assignment

grep -nE 'local \w+=\$\(' <file>

(SC2155) Split: local x; x=$(cmd)

4.3.2

🔧 Lists use Arrays

Inspect assignment of lists

Use arr=(a b c), not str="a b c". Iterate with "${arr[@]}"

4.3.3

🔧 No dead/unused variables

`tools/lint.sh` (which lints the module graph), **not** a per-file shellcheck

All declared variables used. **Use the canonical gate.** A per-file
`shellcheck -s bash -x --source-path="$PWD" <file>` reports ~112 findings on a lone member of
this graph (mostly SC2034/SC2154) because a module's interface only exists alongside its
consumers — those are not dead variables, and chasing them file-by-file is the trap the
module-graph pass exists to remove. Verified 2026-09-17: two SC2034 claimants checked by hand
(`01-constants.sh`'s `VENV_DIR`, `LAST_TPS`) are genuinely used from other modules, so the
graph's clean result is correct rather than a suppression artifact. Item §1.12 and §17.1 carry
the same caveat.

4.3.4

🔧 No dead/unused functions

kgraph — caller identity from the code graph (`kgraph deadcode --repo .`), **not** `grep '^function'`

Delete unused functions to reduce bloat — after verifying each by hand. **Use the graph, not a
text probe.** Measured 2026-11-27: a regex over the 80 shell files named **162** candidates, and
three of four spot-checks had real call sites it could not see (`if chunk_is_live; then` puts the
name after `if`, which a command-position regex misses) — so that count was a not-run, not a
finding. kgraph, which resolves enclosing-caller identity, reports **2** bash functions with no
caller: `_tac_cuda_lane_units` (named only in comments) and `ocstat` (replaced by `oc-status`; its
only mention is an argument list of alias names). Both were confirmed dead by reading them, and
its caller verdicts are certified at 197/200 on this repo's sample
(`tools/kgraph_deadcode_audit.py --check tools/kgraph-deadcode-sample.tsv`).

4.3.5

🔍 Local variables declared local

Inspect functions

No accidental globals inside functions

4.3.6

🔧 Consistent variable naming: lowercase for locals, UPPER for exports/globals

Inspect variable declarations

Local vars: snake_case. Exported/global constants: UPPER_SNAKE_CASE. No mixedCase.

4.3.7

🔧 No unnecessary global variables

Inspect top-level assignments outside functions

Variables used only inside one function should be local to that function

4.3.8

🔍 Arithmetic variables (no declare -i requirement)

Inspect arithmetic variables

No requirement here, deliberately — this item was WITHDRAWN rather than met. It used to
ask that counters and numeric accumulators use `declare -i`; the repo uses **zero** of
them (measured 2026-09-16) and writes `local n=0; (( n++ ))` throughout.

That idiom is the better one, which is why the rule went: `declare -i` makes every
assignment to the variable an ARITHMETIC one, so `x=08` becomes an octal error, `x=abc`
silently becomes 0, and `x="1+1"` becomes 2. Assignments stop being assignments, and
that is a subtle trap rather than a safety feature. `(( ))` already gives integer
semantics in the places that need them.

A check that makes code harder to read and harder to reason about is not a standard
worth meeting.

4.3.9

🔧 Readonly variables declared readonly

Inspect constants

Constants that must not change after initialization use readonly

4.3.10

🔧 No shadowed variables

Inspect nested function calls

Inner functions do not re-declare variables that shadow outer scope without explicit intent

4.3.11

🔧 No deprecated OPENCLAW_ROOT usage

grep -n 'OPENCLAW_ROOT' <file>

Migrated to OC_ROOT; OPENCLAW_ROOT only kept as compatibility alias with deprecation comment

5. Robustness — High

Handle failures gracefully.

#

Check

Command

Expected

5.1

🔍 External commands guarded

grep -n 'command -v' <file>

Optional external tools checked before use via command -v

5.2

🔍 Network calls have timeouts

grep -nE 'curl|wget|nc ' <file>

--connect-timeout or --max-time present

5.3

🔍 Fallback values used

Inspect ${var:-default} usage

Critical paths have explicit default values

5.4

🔍 Error messages to stderr

`grep -rnE '(echo|printf)[^;]*(\[FAIL\]|Error:|ERROR:)' <file> | grep -v '>&2'`

Diagnostics in STANDALONE scripts go to stderr. Two deliberate exemptions, both
verified 2026-09-16: this repo's UI engine renders to stdout by design, so the
styled `[FAIL]`/`[WARN]` lines in the sourced modules ARE the interface and moving
them to stderr changes what callers capture; and `install.sh`'s `[WARNING]` lines
are progress output, not errors. Read the hits and judge them — do not expect zero.
The previous command here was a BRE, in which `|` is literal, so it matched nothing
and could never fail.

5.5

🔧 Failing subcommands checked

Inspect command sequences

After apt-get, pip, npm, etc.: check $? or use if/then; do not silently continue

5.6

🔧 Arithmetic errors guarded

Inspect $(( )) expressions

Division by zero is prevented with (( divisor > 0 )) checks; modular arithmetic is safe

5.7

🔧 File existence checked before reading

Inspect $(<file>) and source calls

All file reads preceded by [[ -f "$file" ]] guard

5.8

🔧 cd failures handled

grep -n '\bcd\b' <file>

No `cd` may silently proceed in the wrong directory. `|| return` / `|| exit` is the
usual remedy — but check what follows before applying it: where the continuation is
load-bearing, ending the shell is worse than the wrong cwd. The stdin keeper in
`scripts/11e-llm-model.sh` is the worked example (2026-09-16) — exiting the subshell
closes fd 3 and EOFs llama-server's stdin, so the fix creates the directory and
reports instead. The requirement is that the failure be neither silent nor fatal.

5.9

🔍 Pipe failures detected

grep -n 'pipefail' <file>

Applies to STANDALONE scripts only: `set -o pipefail` must NOT be set in a sourced
module, where it leaks into the user's interactive shell. For modules the
requirement is that the segment whose status matters is captured explicitly —
`${PIPESTATUS[0]}`, with `scripts/04-aliases.sh:212` as the reference. "pipefail
absent" in `scripts/` is therefore correct behaviour, not a finding.

5.10

🔧 curl responses validated

Inspect curl calls

HTTP response body is checked for validity (non-empty, valid JSON) before parsing

5.11

🔧 jq inputs validated

Inspect jq calls

jq calls wrapped with 2>/dev/null and output checked for empty/null before use

5.12

🔧 pwsh.exe/typeperf.exe calls have timeout wrappers

grep -nE 'pwsh|typeperf|powershell' <file>

All WSL interop calls wrapped with timeout to prevent hangs after sleep/hibernate

5.13

🔧 Stale cache data handled

Inspect cache reads

Functions degrade gracefully when cache data is corrupt, truncated, or zero-length

5.14

🔧 mkdir -p used before writing to directories

Inspect file write targets

Directories are created before writing files that depend on them existing

6. Efficiency & Native Bash — Medium

Performance Notes

Subshells: Subshells $(...) incur a fork overhead. In loops, this destroys performance. Use native Bash builtins (e.g., parameter expansion ${var%pattern}) instead of piping to sed, awk, or grep.

I/O Operations: Avoid while read -r line; do ... done < file for processing large files. Use mapfile to load files into memory as an array.

Tooling: Only use Python/Perl/Ruby if doing complex templating or math that Bash cannot natively handle.

#

Check

Command

Expected

6.1

🔧 Remove sed/awk/grep for strings

`grep -nE '\b(sed|awk|grep)\b' <file> | grep -vE ':[0-9]+:[[:space:]]*#'`

Replaced with native Bash ${var//find/replace} or ${var#prefix}. **The probe that used to be here
was non-discriminating:** `grep -nE 'echo.*|.*awk|echo.*|.*sed|echo.*|.*grep'` is equivalent to
`echo|awk|sed|grep` — proved by running both and getting the same 2,201 lines repo-wide — so it
counted every line that merely mentions `echo`. The contrast is stark per file: on
`scripts/11e-llm-model.sh` the old pattern returns 203 lines and the anchored one 18.
Re-derived 2026-09-18 over the tracked shell corpus (`*.sh`, `*.bashrc`, `bin/*`): **228** uses
with comments excluded, **256** with them — so "comments excluded: 256" was quoting the count the
exclusion is meant to remove, which is why re-running this item's own command does not reproduce it.
That is a migration backlog, not a crash — read the hits rather than chasing the number to zero.

**Read on 2026-09-18 at `f7403d24`, and the number is not a worklist.** Parameter expansion replaces
a *simple string* operation; the 228 are three different jobs — sed 34, awk 94, grep 115
(overlapping, since a line can hold more than one):

- **awk (94)** is the tool item 6.5 exists to sanction: "only if doing complex templating or math
  that Bash cannot natively handle". Field extraction and `printf "%.2f"` rounding are that.
- **sed (34)** does per-line and stream work parameter expansion cannot express: `sed 's/^/  /'`
  (indent every line), `sed '$d'`, `sed '/^[[:space:]]*$/d'` (drop blanks), `sed -n 's/^port=//p'`
  (pull one field out of a stream), `sed "$__unit_fix"` (a script held in a variable). `sed -i` — the
  only form that edits a file — is **0** sites.
- **grep (115)** searches files and streams rather than testing a variable. Only a `grep` fed by a
  here-string can become `[[ ]]`, and there are **4**. One of them,
  `grep -qvE '^[0-9]*$' <<< "${smi_out:-0}"` (`bin/gpu-busy.sh:95`), is *not* equivalent — tested,
  `123\n456` gives exit 1 from grep ("every line is numeric") where `[[ ! $x =~ ^[0-9]*$ ]]` is true —
  and `smi_out` is multi-line nvidia-smi output by construction.

Two sites were the real thing and were changed on 2026-09-18 (`scripts/04-aliases.sh:168`,
`bin/llama-watchdog.sh:287`). That is this item's shape: a number in the hundreds, a worklist in the
single digits.

6.2

🔧 No Useless Use of Cat (UUOC)

`grep -nE '\bcat [^|]*\|[[:space:]]*[a-z]' <file>`

No `cmd <file> | cmd` where `<file` or `<<<` would do. **Re-derived 2026-11-21: 0 real
UUOCs remain.** The three hits from the probe over `scripts/*.sh`, `bin/*` and `tools/*.sh`
are all non-UUOC false positives: `journalctl --output=cat | grep`
(`scripts/09a-oc-gateway.sh:674`, where `cat` is a flag value), `systemctl --user cat
"$_unit" | grep` (`scripts/11e-llm-model.sh:1184`, where `cat` is a systemctl subcommand),
and a usage comment (`scripts/11f-llm-runtime.sh:816`). The genuine UUOC that used to sit
at `scripts/cache-ram-probe-watch.sh` (`cat /dev/shm/autotune-cuda-cycles-* | awk`) was
fixed in `8083d981` (v2 of that script: `awk` now reads the glob directly). The previous
command here had a literal newline inside its character class plus an empty alternative, so
grep rejected it rather than reporting anything.

6.3

🔧 No unnecessary subshells

`grep -nE '^\s*\([^(]' <file>`

`{ }` grouping where a subshell is not needed. The `[^(]` is what makes this
discriminating: `^\s*\(` alone also matches every `(( ... ))` arithmetic line — 245
of them at the 2026-09-16 audit, against 52 real subshell openings then. Re-derived
2026-09-18 with this item's command: **53**, i.e. the tree gained one subshell while the
number here stayed put. The arithmetic figure is scope-sensitive and I could not reproduce
245 under my globs (`*.sh` + `*.bashrc`, excluding `.venv`/`examples` → 198), so it is left
attributed to that audit rather than overwritten with a number I cannot defend. Most of the
subshell hits are justified (background groups, `( trap ... EXIT; ... )`,
`( umask 077; ... )`), so read them rather than counting them.

6.4

🔧 Optimize file reading

`grep -nE '^[[:space:]]*while[[:space:]]+(IFS=[^[:space:]]*[[:space:]]+)?read([^[:alnum:]_]|$)' <file | grep -vE ':[0-9]+:[[:space:]]*#'`

`mapfile -t` used for array ingestion instead of while-loops. **The probe that used to be here was
blind in the direction that matters:** `grep -n 'while read'` misses every `while IFS= read` site —
the standard whole-line idiom, and where most of these sites live — while also matching prose,
because `while read` is a substring of "while reading" (`scripts/autotune-model.sh:2284` is a comment
the old probe counted). Measured at `f7403d24` (2026-09-18, comments excluded): the old spelling
returns **7**, the anchored probe **75**. Those 75 are two populations and only one is this item's
business: **46** read a whole line (`while read`, `while IFS= read`) and **29** split fields
(`while IFS='|' read -r a b`), where `mapfile -t` is *not* equivalent and must not be used. Narrow
again to whole-line reads whose matching `done` carries a redirection — `done < file` or
`done < <(cmd)` — and the worklist is **41**. A loop fed by `cmd | while` is not in it: converting
one means moving the command into the process substitution, which is a different change.

**The 41 were then read, on 2026-09-18 at `f7403d24`, and reading them closes the item: not one
ingests a large input.** The item's rationale is "for processing large files", and the measured
sizes are 1–45 lines — `$HOME/.bashrc` 27 (`install.sh:157`), `~/.llm/models.conf` 28
(`scripts/11e-llm-model.sh:309`), `/dev/shm/tac_win_api_keys` 45 (`scripts/09d-oc-agents.sh:849`),
`find /proc/*/fd -lname '*llm-stdin*'` 0 (`tools/clean-orphans.sh:163`, `scripts/11d-llm-gpu.sh:122`),
`pgrep -af 'sleep 3600'` 3 (`clean-orphans:190`, `11d:198`, `11e:1395`),
`nvidia-smi --query-compute-apps` 1 (`11d:375`), and 22 `bench_*.tsv` files. A `while read` over 27
lines is not the cost this item exists to remove, and `mapfile -t` would add an array to save
nothing.

Two of the 41 are streams, where the conversion is not merely pointless but wrong — and both say so
in their own code:

- `tools/run-tests.sh:100` calls `test_line` per TAP line so a 386-test suite is seen to advance.
  Buffering it into an array shows nothing for 5–15 minutes and then everything at once.
- `scripts/11f-llm-runtime.sh:512` reads `curl --no-buffer` SSE chunks, `printf`s each delta as it
  arrives and `break`s on `[DONE]`. `mapfile` would hold a whole generation back until it finished.

The one site in this family worth touching has been touched, and it was a change *away* from the
pattern rather than toward `mapfile`: `scripts/09d-oc-agents.sh:866` read an already-in-memory array
back through `done < <(printf '%s\n' "${_var_names[@]}")`, forking a `printf` and a subshell to hand
`read` one line at a time. It is a plain `for` loop now (2026-09-18, module version 8 → 9). So the
item is satisfied by the tree as it stands, and re-opening it requires a site that actually reads
something large.

6.5

🔧 No external non-bash tooling

grep -nE '\bpython\b|\bperl\b|\bnode\b' <file>

Used strictly for templating/specialized tasks. Core logic stays native.

    awk '
    { if ($0 ~ /^[[:space:]]*#/) next
      if ($0 ~ /(^|[;&|[:space:]])do[[:space:]]*$/) { d++; next }
      if ($0 ~ /(^|[;&|[:space:]])done([^[:alnum:]_]|$)/) { if (d>0) d--; next }
      if (d>0 && $0 ~ /(^|[^[:alnum:]_-])(date|grep|awk|cut|sed|sort|basename|dirname)[[:space:]]/) print FILENAME":"FNR": "$0 }
    ' <file>

Loops that iterate >10× must not call `date`, `grep`, `awk`, `cut` inside the body; hoist or cache
the result beforehand. The old cell said only "Inspect for/while bodies", so every pass invented its
own probe and published its own number. **The tracker above keys on `do`/`done`, not on
`for`/`while`, and that is what makes it discriminating:** a shell script that embeds an AWK program
(`bin/tac_hostmetrics.sh`, `scripts/09d-oc-agents.sh`, `scripts/11d-llm-gpu.sh`) contains AWK
`for (luid in sums) { … }` loops that close with `}`, so keying on the shell keyword counts them as
loop headers and never closes them — a leak across files that inflated a first attempt at this
probe to 383 before it was caught. AWK has no `do…done`, so `do` cannot be an AWK header. Controls:
a `date` call inside a `for …; do` body matches, the same call outside any loop does not.
Re-derived 2026-09-18 at `f7403d24` (comments excluded): **63** calls inside a loop body, headed by
`scripts/11e-llm-model.sh` (10) and `tools/lint.sh` (7). Two limits, stated rather than hidden:
iteration count is not statically knowable, so read the hits and apply the >10× test by eye; and a
`do`/`done` pair inside a heredoc that *generates* a script is counted, so a file's own `do`/`done`
totals can differ by a few — that difference is the probe's uncertainty, not a finding.

**Read on 2026-09-18 at `f7403d24`, and the item's own remedy applies to none of the 63.** Split by
tool: grep 24, awk 15, basename 10, date 8, sed 4, cut 3, dirname 2, sort 0.

- **Nothing is hoistable.** All 8 `date` calls are per-iteration by construction —
  `start_ns=$(date +%s%N)` / `end_ns=$(date +%s%N)` timing a measurement
  (`11f-llm-runtime.sh:205,210`, `spec-decode-bench.sh:114,117`, `tactical-console.bashrc:177,179`),
  a filename stamp (`chat_$(date +%Y%m%d_%H%M%S).json`), and a per-event log timestamp. Hoisting any
  of them breaks the thing it measures. The grep/awk/sed/cut sites are per-iteration by necessity
  too — each filters or parses the item the loop is currently on, so there is no invariant to cache.
- **The 10 `basename` sites were the work**: a fork per iteration with an exact native equivalent,
  converted to `${f##*/}` (module versions 08-maintenance 40→41, 11e-llm-model 40→41,
  docs-sync-check 5→6). Each takes its path from a glob, an array or `find`, so a trailing slash is
  impossible and the two forms agree — that qualifier is load-bearing, since `basename a/b/` is `b`
  where `${a/b/##*/}` is empty.
- **Left alone with reasons**: the 2 `dirname` sites (`09f-oc-misc.sh:575,587`) — `${x%/*}` is *not*
  its equivalent, verified: `dirname c.sh` is `.` where the expansion is `c.sh`, and `dirname a//b`
  is `a` where the expansion is `a/`; and the 3 `cut` sites, where bash has no single-step delimiter
  split.

The item's enumeration says `date, grep, awk, cut`; the probe also matches `sed`, `sort`, `basename`
and `dirname`, and that is what let it find the 10 real sites. Its two apparent misses were checked
rather than assumed: `basename` also appears at `08-maintenance.sh:780` and `11e-llm-model.sh:456`,
but both sit outside any loop (an `if` block and straight-line code), so excluding them was correct
and the 63 stands.

6.7

🔧 String tests prefer [[ ]]

grep -nE '^\s*\[ ' <file>

Use [[ ]] instead of [ ] for string/regex tests — no word-splitting, supports pattern matching

6.8

🔧 Arithmetic tests prefer (( ))

`grep -nE '\[\[.*[[:space:]]-(gt|lt|ge|le|eq|ne)[[:space:]].*\]\]' <file | grep -vE ':[0-9]+:[[:space:]]*#'`

Use `(( n > 5 ))` instead of `[[ $n -gt 5 ]]` for numeric comparisons. The old cell said only
"Inspect numeric comparisons", so three passes produced three numbers for the same tree — 245 at the
2026-09-16 audit, 240 later, and 234 from a loose `\[\[.*-(gt|…)\b` — none of them reproducible from
the item. One way to get this wrong is worth recording, because the first attempt here did: writing
the operand as `[^]]*` ("no `]` before the operator") silently drops every test whose left side is an
array length, since `${#arr[@]}` contains a `]` — 17 sites, which is the whole gap to the loose
pattern. The probe above closes on `]]` without constraining the operand. Controls: `[[ "$n" -gt 5 ]]`
matches, `[[ ${#a[@]} -gt 0 ]]` matches, and `(( n > 5 ))` does not — it cannot report the very form
this item asks for. Re-derived 2026-09-18 at `f7403d24`: **232** comments excluded, 234 raw, and the
loose pattern agrees at 232 once it too excludes comments — that agreement is the cross-check that
the operand class is now right.

**Read on 2026-09-18, and this item saves nothing — it is syntax, not cost.** Unlike 6.1 and 6.6 there
is no fork to remove: `[[ ]]` and `(( ))` are both shell builtins. And the two forms are
behaviourally identical, not merely similar: tested across 11 operand values — `5`, `0`, `-1`, `5.5`,
`abc`, `" 5"`, `0x10`, `1e3`, empty, whitespace, `007` — the comparison status *and* the stderr text
matched every time, including the errors (`5.5` and `1e3` produce the same "invalid arithmetic
operator" / "value too great for base" from both). `[[ x -gt y ]]` evaluates its operands
arithmetically exactly as `(( ))` does, so there is no loud-failure-versus-silent-coercion trade
either — the reason to replace one with the other is spelling alone. The operator split is `-eq` 82,
`-gt` 79, `-lt` 40, `-ge` 23, `-ne` 13, `-le` 2.

Converting 232 sites across 8 files — 100 of them in `scripts/autotune-model.sh` — therefore buys a
shorter spelling and nothing else, at the cost of eight module-version bumps and eight
re-verifications. It is not even uniformly possible: mixed tests such as
`[[ "$_behind" -eq 0 && "$_ahead" -eq 0 ]]` (`08-maintenance.sh:658`) and
`[[ "$RECOVERY" -eq 1 && -z "${STALE:-}" ]]` (`bin/llama-gpu-clear.sh:139`) must stay `[[ ]]` or be
split into two statements, because a string test cannot live inside `(( ))`. Read this item as
guidance for new code whose operand is provably numeric; it is not a migration, and the count should
not be chased.

6.9

🔧 Here-strings over echo | pipe

    awk '
    { s = $0
      gsub(/"[^"]*"/, "Q", s); gsub(/'[^']*'/, "Q", s)
      if (s !~ /(^|[;&({]|do[[:space:]]|then[[:space:]])[[:space:]]*echo([^[:alnum:]_]|$)/) next
      if (s !~ /echo[^|]*\|[^|]/) next
      print FILENAME":"FNR": "$0 }
    ' <file>

Use `<<< "$var"` instead of `echo "$var" | cmd` where possible; avoids a fork. **The item's own
command counts the wrong thing**, in both directions: `grep -nE 'echo.*\|'` asks only that an `echo`
appear somewhere before a `|`, so `echo "0|0|0"`, the `… ; echo true || echo false` form (the `||` of
the `&&`/`||` idiom) and `case` alternations such as `…|echo|enable|…` all count. Re-derived
2026-09-18 at `f7403d24`, comments excluded: the item's command returns **179**, the probe above
**89** — and that 90-line difference decomposes cleanly, which is the check that the probe is right.
56 of the 90 have no `echo` at command position at all (13 of those are `||` or a `case`
alternation), and 34 are command-position echoes with no pipe to feed, most of them the
`[[ … ]] && echo a || echo b` idiom. The probe strips quoted text before testing, so a literal `|`
in the message neither counts nor hides a real pipe behind it, and it requires `echo` to be *at
command position*, so `cmd | echo …` (echo as the consumer) is not a candidate. Controls:
`echo "$x" | wc`, `echo "a|b" | wc`, `x=$(echo "$y" | …)` and `…; then echo q | cat` match;
`echo "0|0|0"`, `foo || echo hi`, `ls | grep "$(echo x)"`, `cmd | echo x` and a `case` alternation
do not.

**The 78 in §18.3 is unattributable**, the same shape as §4.1.2, where no scope of an item's own
command reproduced its stated count. Re-derived at both `4381948d` (the 2026-09-16-era tip) and
`f7403d24`: raw 177 → 179; "a command letter follows the pipe" 106 → 110; "pipe then non-space"
89 → 87; "the argument is a variable" 92 → 96; numbered modules only 89; `scripts/` only 164;
`tools/` + `bin/` only 15. Nothing lands on 78, and the tree did not grow into it — 69 shell files
at both revisions, 35 commits apart.

The concentration is real and worth reading: `scripts/autotune-model.sh` holds 53 of the 89, then
`scripts/08-maintenance.sh` (7) and `scripts/11e-llm-model.sh` (6). For scale, `<<<` is already used
**98** times, so this is a partial migration rather than an untouched one.

**Read on 2026-09-18 at `f7403d24`, and for more than half the sites the prescribed remedy is the
wrong one.** Splitting the 89 by what is actually on the left of the pipe:

- **46 of the 53 in `scripts/autotune-model.sh` are `echo "<arithmetic expression>" | bc`** — for
  example `[[ $(echo "${decode_tps:-0} > 0" | bc 2>/dev/null || echo "0") == 1 ]]`. Here `echo` is a
  shell builtin, so what the pipe costs is the subshell on its left; the fork that actually costs is
  **`bc`**, and `bc` is what item 6.5 exists to sanction ("templating or math that Bash cannot
  natively handle" — these are float comparisons and 2-decimal rounding). Rewriting these to
  `bc <<< "…"` would remove one subshell per site and leave the expensive fork in place. The real
  change, if any is wanted, is to delete `bc` and compare after `${x%.*}` — that is item 6.1's
  question, not this one, and it is decision logic where a typo is *silent*: this file documents
  past silent-wrong-number defects (`autotune-model.sh:979` exists because a value was overwritten
  every request). Left alone deliberately.
- **24 are `echo "$var" | <text tool>` in-line**, where the transformation is a straight
  substitution: the here-string attaches to the first command, so a chain becomes
  `awk -F'\t' '{print $1}' <<< "$session_data" | sort -u | wc -l`. **Converted** (2026-09-18, ten
  files, module versions bumped): 04-aliases 4, `08-maintenance.sh` 6, `11e-llm-model.sh` 4,
  `tools/lint.sh` 2, `spec-decode-bench.sh` 2, `autotune-model.sh` 2, and one each in
  `bin/tac_hostmetrics.sh`, `09e-oc-health.sh`, `11d-llm-gpu.sh`, `tools/install-shellcheck.sh`.
  One subshell each — real, and unmeasurable in cold code, exactly as with 6.6's `basename` sites;
  the item is a style migration and this is the part of it that is unambiguously correct. **5 more
  are deliberately left**: `tac_hostmetrics.sh:77,109,170`, `11d-llm-gpu.sh:967` and
  `autotune-model.sh:797` are multi-line invocations, where the redirect would have to move to the
  end of the command — a restructure rather than a substitution, not worth the risk to save one
  subshell. With those five, the item's own probe returns **65** where it returned 89.
- **4 are `echo "$x" | while read …`** (`08-maintenance.sh:561`, `run-tests.sh:343` and `:445`) and
  must **not** be converted: a here-string on the loop would move the body out of the subshell the
  pipe creates today, silently changing which variables survive. That is item 6.4's shape, and it is
  a behaviour change, not a cleanup.
- **1 carries `echo -n`** (`run-tests.sh:343`), where `<<<` is not equivalent at all: a here-string
  appends a newline that `-n` suppresses.
- **1 is a false positive of this item's own probe** — `11e-llm-model.sh:3155`, a multi-line quoted
  usage string whose `|` characters are inside the message. The probe strips quoted text *per line*,
  so a quoted string spanning lines defeats it. Known limit, not a site.

6.10

🔧 printf over echo -e

grep -n 'echo -e' <file>

printf is portable and unambiguous; echo -e behavior varies across shells

6.11

🔧 Process substitution over temp files

`grep -nE '\bmktemp\b' <file | grep -vE ':[0-9]+:[[:space:]]*#'`

Use `<(cmd)` or `>(cmd)` instead of writing to temp files when data is consumed once. The old cell
said only "Inspect mktemp usage", so it carried no command and no count at all. Re-derived
2026-09-18 at `f7403d24`: **23** sites, against 27 for the bare `grep -n mktemp` — the four extra are
comments that mention it (`scripts/07-telemetry.sh:31`, `scripts/09f-oc-misc.sh:485` and `:487`,
`scripts/14-wsl-extras.sh:28`). The distribution is concentrated: `scripts/09d-oc-agents.sh` holds
6, then two each in `tools/sync-openclaw-completion.sh`, `tools/normalize-fixture.sh`,
`scripts/11e-llm-model.sh` and `scripts/07-telemetry.sh`. A `mktemp` that a `trap … EXIT` deletes
and several commands write to is legitimate; the item's test is "consumed once", which the probe
cannot see, so read the 23 rather than counting them.

**Read on 2026-09-18 at `f7403d24`. By the item's own test — "consumed once" — 21 of the 23 are not
candidates**, and the reasons are structural:

- **3 are `mktemp -d`** — `09f-oc-misc.sh:489`, `11e-llm-model.sh:1133` and
  `tools/install-shellcheck.sh:49`, a work directory for a download-and-extract and a directory to
  hold the keeper FIFO. `<(cmd)` yields a *file*, never a directory, so the remedy cannot apply.
- **4 are the atomic-replace form** — `11b-llm-autotune.sh:681` (`${store}.tmp.XXXXXX`),
  `14-wsl-extras.sh:24` (`$_dest.XXXXXX`) and the two registry snapshots
  (`11a-llm-registry.sh:276`, `11e-llm-model.sh:99`, both `"${LLM_REGISTRY}.old.XXXXXX"`). These are
  what §2.3.4 *asks for* ("atomic .tmp → mv"), and a snapshot is kept so a failed rescan can restore
  it — a path that must survive, not a stream.
- **2 need a real file for a reason the item cannot see** — `scripts/07-telemetry.sh:30` exists to
  keep the getter a child of the interactive shell so background-refresh PID tracking works, and its
  own comment records that the command-substitution fallback costs exactly that; and
  `tools/sync-openclaw-completion.sh:23` stages new completions for `cmp`/`cp` into place.
- **the remainder accumulate output from several commands, or are read repeatedly** —
  `tools/check-repo-boundaries.sh:27` (ripgrep output per pattern, then `cat`ed), `load-vault-env.sh:90`,
  `tools/lint.sh:182`, `install.sh:154` (a rewritten `.bashrc`), `tools/sync-openclaw-completion.sh:22`
  and `09d-oc-agents.sh:91,92,147,278,318,1055`. For every one of these, the variable holding the path
  is referenced more than once in its file.

**One site is the item's case: `tools/normalize-fixture.sh --diff`.** Two temps were written by
`normalize` and read once each by `diff`; it is now
`diff --color=always -u <(normalize "$a") <(normalize "$b")`, which also removes the `rm -f` pair.
Changed 2026-09-18. So 6.11 is a two-site item: the count is a census of `mktemp` uses, and the
precondition it turns on holds for one pair of them.

6.12

🔧 Avoid du on drvfs mounts

grep -n '\bdu\b' <file>

du -sb on /mnt/c (drvfs) is extremely slow; use stat --printf='%s' or wc -c instead

6.13

🔧 Cache expensive lookups

    for L in 'command -v' uname lsb_release hostname nproc getconf; do
        for f in <files>; do
            c=$(grep -nE "(^|[^[:alnum:]_])${L// / }([^[:alnum:]_]|$)" "$f" | grep -vcE ':[0-9]+:[[:space:]]*#')
            [ "$c" -gt 1 ] && echo "$L: $f ($c)"
        done
    done

Results of `command -v`, `uname`, `lsb_release`, etc. called once and stored in a variable. The old
cell said only "Inspect repeated calls to same command", so like 6.6 it had no command and no count.
The item's claim is *repetition within one file*, and that has to be the probe or it answers a
different question: word-bounded and comments excluded, this tree holds **100** lookup call sites,
but only **23** (file, lookup) pairs where one lookup appears more than once. The boundaries are a
correctness guard rather than a number-changer here — measured both ways, the bare substring returns
the same 23 — but they are what keeps `my_command -v` and `nproc_file` from counting as lookups. The
distribution is the finding: `scripts/08-maintenance.sh` alone holds **23** `command -v` calls,
then `scripts/09d-oc-agents.sh` (8), `scripts/09f-oc-misc.sh` (7), and `scripts/09a-oc-gateway.sh`
and `scripts/11e-llm-model.sh` (6 each); `nproc` repeats in three files. A lookup whose answer
genuinely varies between calls is not a candidate — read the pairs.

**Read on 2026-09-18, and the item's premise fails on its own dominant case: `command -v` is a shell
builtin.** It resolves in-process, so there is no fork and nothing to cache — and `command -v` is
**20 of the 23** pairs. Measured rather than assumed: 2000 iterations of `command -v bash` take
**0.038 s** against **1.895 s** for 2000 iterations of `nproc` — the same loop over a builtin and an
external, ~50× apart. So `scripts/08-maintenance.sh`'s 23 `command -v` calls, spread across its 20
numbered steps, cost nothing, and "caching" them would mean threading a global through the module to
save zero.

The other 3 pairs are `nproc` (`11d-llm-gpu.sh` 3, `11e-llm-model.sh` 2, `autotune-model.sh` 3 — 8
calls in all). Those are real forks, so a memoising global is *possible*, but it would add a
declaration and an initialization to three modules to save about eight milliseconds on a run
measured in minutes. No action taken; the item is recorded as read.

7. Portability — Medium

#

Check

Command

Expected

7.1

🔍 Shebang is correct

    head -1 <file>

    #!/usr/bin/env bash

`#!/usr/bin/env bash` for every executable; a sourced module uses
`# shellcheck shell=bash` and no shebang. A machine-specific absolute interpreter
path — `#!/home/linuxbrew/.linuxbrew/bin/bash` — needs a stated reason in the file
or the commit, and is justified only when the script genuinely needs that
interpreter: check for a version-specific construct before assuming it does. Note
also that a shebang is IGNORED whenever the caller runs `bash <script>`, which is
how every in-repo caller of the autotune benches invokes them (added 2026-09-16).
The `nas/butler/` mirror is exempt: it is foreign code for a `/bin/sh` target and its
`#!/bin/sh` shebangs are correct there, not drift.

7.2

🔍 GNU extensions documented

grep -nE 'stat -c|find.*-printf|date \+%s%N|readarray|mapfile' <file>

GNU-ism justified & documented (Standard for Ubuntu/WSL)

7.3

🔍 Bash version minimum documented

Inspect file header

Minimum required Bash version stated (e.g., 5.1+ for ${var@Q}, mapfile -d)

7.4

🔍 WSL-specific paths guarded

grep -rnE '/mnt/[c-z]|wslpath|wsl\.exe|clip\.exe|pwsh\.exe' --include='*.sh' .

Every interop call must fail predictably off-WSL. Two acceptable forms, in this
order of preference: an explicit detection guard (`[[ -n "${WSL_DISTRO_NAME:-}" ]]`,
or `grep -qi microsoft /proc/version` as `scripts/09f-oc-misc.sh:172` does), or an
availability probe on the binary itself (`command -v pwsh.exe`), which is what most
call sites use because it answers the question that matters — can this call work at
all. What is NOT acceptable is an unconditional `/mnt/c` path. Measured 2026-09-16:
one site detects WSL; the rest rely on availability probes.

7.5

🔍 Windows executable calls documented

grep -nE '\.exe\b' <file>

Each .exe call has a comment explaining what it does and why native Linux alternative isn't used

7.6

🔍 /dev/shm availability assumed safely

grep -n '/dev/shm' <file>

All /dev/shm usage preceded by a mount check or documented as WSL/Linux-only requirement

7.7

🔍 drvfs performance caveats documented

Inspect /mnt/ usage

Any heavy I/O on /mnt/c paths has a comment noting drvfs performance penalty

8. Style & Formatting — Medium

Strictly enforce "Classic Longhand Bash" and extreme readability. Do not compress code.

8.1 Spacing & Readability

#

Check

Command

Expected

8.1.1

🔧 Liberal vertical spacing

Inspect script visually

Blank lines exist between logical blocks, variable declarations, and loops.

8.1.2

🔧 Liberal horizontal spacing

Inspect script visually

Spaces around operators (=, ==, +). e.g., [[ $a == $b ]] not [[$a==$b]].

8.1.3

🔧 Consistent indentation

grep -Pc '\t' <file>

Uniform 4 spaces (No tabs).

8.1.4

🔧 No trailing whitespace

grep -Pn ' +$' <file>

Zero matches.

8.1.5

🔧 No compressed if/then on one line

`grep -nE ';.*fi$' <file>`

A whole `if/then/else/fi` compressed onto one line is not allowed; the body goes on
its own line. Measured 2026-09-16: 48 lines. The command that used to be here —
`if .*;.*then|;.*fi$` — ALSO matched 627 ordinary `if [[ … ]]; then` headers, the
idiomatic form with the body on the next line, so its output was never a clean
signal and its count was unusable.

8.1.6

🔧 No compressed for/while/do on one line

`grep -nE ';.*done$' <file>`

A whole `for/do/done` or `while/do/done` compressed onto one line is not allowed.
Measured 2026-09-16: 9 lines. As in 8.1.5, the command that used to be here also
matched normal `for …; do` headers — 144 of them — so it over-reported by ~15x.

8.1.7

🔧 && / || not used as if replacements

grep -nE '&&|\|\|' <file>

Avoid cmd && success || failure pattern; use explicit if/then/else for clarity

8.1.8

🔧 Long lines wrapped

awk 'length > 120' <file>

Lines under 120 characters; long strings broken with backslash continuation. No exemptions — URLs must be extracted to variables; heredoc content must be wrapped or refactored.

8.1.9

🔧 No <<- heredocs (tabs are banned)

`grep -n '<<-' <file>`

Zero, and none is wanted. `<<-` only strips TAB indentation, and 8.1.3 forbids tabs
outright — so the two rules cannot both hold, and this one loses. Heredoc bodies here
are indented with spaces and the delimiter sits at column 0. Measured 2026-09-16: 0
occurrences of `<<-`; 27 real heredocs and 98 `<<<` herestrings.

The command that used to be here, `grep -n '<<[^-]'`, had two faults: it matched
`<<<` herestrings (98 of its 125 hits), so ordinary herestrings were reported as a
heredoc-style violation, and its expectation (`<<-` with tabs) contradicted 8.1.3.

8.2 Declarations

#

Check

Command

Expected

8.2.1

🔍 Functions named consistently

`grep -cE '^function ' <file>` and `grep -cE '^[a-z_][A-Za-z0-9_]*\(\)' <file>`

House style is `function name() {`. Re-derived 2026-11-21: **453** definitions use the
`function` keyword and **946** use the bare `name()`, and **no shell or BATS file mixes the
two** — each file is internally consistent, which is the property that actually matters.
The 2026-11-21 pass restored that property after three modules (`01-constants.sh`,
`11b-llm-autotune.sh`, `11d-llm-gpu.sh`) and seven BATS suites had drifted by one or two
outlier declarations (note: `51-memory-index-patch.bats` and
`76-vscode-bats-timeout-patch.bats` embed JavaScript `function name(...)` inside heredocs,
not Bash declarations).

So the requirement is ONE STYLE PER FILE. The previous wording ("prefer func_name() { }")
implied migrating the 298, and that is not wanted: it is churn that buries findings, and
`function` is the more greppable and unambiguous of the two. Do not unify them, and do
not mix styles inside a file.

8.2.2

🔍 Constants in UPPER_CASE

Inspect constant declarations

Read-only global constants in ALL_CAPS.

8.2.3

🔍 Local variables in lower_case

Inspect function bodies

All function-scoped variables declared with local and named in lower_snake_case

8.2.4

🔍 Section headers use consistent divider style

Inspect section markers

All major sections use identical divider format (e.g., # ═══════════... with §N tag)

8.2.5

🔍 Function opening brace on same line

grep -nE '^\{' <file>

Always func_name() { not func_name()\n{ — K&R style consistently

8.2.6

🔍 Quoting style consistent

Inspect variable references

Double-quote variables ("$var") everywhere unless explicitly splitting; single quotes only for literal strings

9. Documentation & Future-Proofing — Medium

Optimize for Wayne, future maintainers, and AI systems (specifically for future PowerShell conversion).

#

Check

Action

Expected

9.1

🔍 File header present

head -20 <file>

Purpose, author, version, date

9.2

🔧 Liberal inline commenting

Scan script visually

Comments explain why logic exists, not just what it does.

9.3

🔧 AI / PowerShell translation notes

Inspect complex Bashisms

Difficult regex, file-descriptor manipulation, or Bash-specific tricks have comments explaining the intent so an AI can port it to pwsh.

9.4

� Modular Architecture

`ls scripts/[0-9][0-9]-*.sh | grep -v 18-lint.sh; ls scripts/09b-gog.sh`

16 profile module files exist under scripts/ (01-constants through 15-model-recommender + 09b-gog). **Do not count the raw glob:** `ls scripts/[0-9][0-9]-*.sh scripts/09b-gog.sh` returns **17**, because the numbered pattern also matches `scripts/18-lint.sh`, a standalone utility that is not a profile module — so "16 numbered + 09b" double-counts against both the glob (17) and `scripts/_module-list.sh` (16). Correct composition: 15 numbered profile modules + `09b-gog.sh` = 16. The utility scripts in `tools/` are enumerated by the DIRECTORY, not by a hand-count: read `ls tools/*.sh` for the current set (2026-11-27: **28**). A fixed figure used to sit here and had drifted twice over — "21" against 27 in the Scope section forty lines above, itself stale against the 28 on disk — which is why this line now names the command rather than a number, matching the change made in the Scope list for the same reason. The loaders (tactical-console.bashrc, env.sh) source the profile modules in the order given by scripts/_module-list.sh. Each module has `@modular-section`, `@depends`, and `@exports` annotations below its header.

9.4.1

🔍 Module load order matches dependencies

Inspect @depends annotations

Every module's @depends is validated against the load order by `tools/check-contracts.sh modules` (wired into `tools/lint.sh`), which resolves that order from `scripts/_module-list.sh` through its own `__tac_module_list`. Corrected 2026-09-23, when the check was first run: the sentence that stood here — "Every module's @depends lists only modules with a lower numeric prefix. No circular dependencies." — was **false**. 12 `@depends` edges named a module that loads *after* the dependent, and `11a-11b-11c-11d-11e-11f` formed one strongly-connected component. **Resolved the same day by a relabel, not a reorder:** those 12 edges and the cycle were run-time *calls*, not load-order needs — `@depends` had been carrying two relationships at once. `@depends` now means load order only, the run-time collaborators moved to a new `@uses:` field (12 edges across 6 modules), `13-init`'s prose `@depends: all sections above` became `constants, design-tokens, openclaw`, and `tools/contracts-modules-baseline.tsv` was **deleted**, so a disagreement now fails immediately with no baseline to soften it. No module moved in the load order and no code changed: sourcing `env.sh` in a scrubbed `env -i` gives rc=0, 302 functions defined, and empty stderr both before and after. Separately, that check also found `m` and `h` missing from `scripts/04-aliases.sh`'s @exports while `docs/contracts/command-contracts.yaml` already had a contract for each; fixed there.

9.4.2

🔧 Module version tracks changes

grep 'Module Version:' scripts/[0-9][0-9]-*.sh

Each module has a `# Module Version: N` comment in its header. When a module is modified, its version number is incremented; `TACTICAL_PROFILE_VERSION` then auto-computes from the sum of all module versions. `_TAC_LOADER_VERSION` in `tactical-console.bashrc` is bumped only when the loader itself changes.

9.4.3

🔍 Loader sources all modules

grep '_module-list' tactical-console.bashrc

Both loaders read the canonical module list from `scripts/_module-list.sh` (via `__tac_module_list`). The loader does NOT glob `scripts/`; adding or removing a module means editing that shared list, which keeps the interactive and library loaders in sync.

9.4.4

🔍 No executable code in loader

Inspect tactical-console.bashrc

The loader contains only: header comments, the interactive guard, the 10-line
startup output-hold block (`mktemp` + `exec 8>&1 9>&2` to hold notices until the
header renders), `HOMEBREW_NO_PATH_SHADOW_CHECK`, sourcing of the shared fragments
(`_startup-env.sh`, `_module-list.sh`), `TACTICAL_PROFILE_VERSION`, the module loop,
`unset` cleanup, the `-f`-guarded host-env sources (`~/.openclaw/secrets.env`, wrapped
in `set -a`/`set +a`, and `~/.config/environment.d/90-openclaw.conf`) and the optional
display banner (`__TAC_DISPLAY_BANNER`, which calls `clear_tactical`). All LOGIC lives
in modules. Re-derived 2026-11-21: 113 non-comment lines — those are the loader's only
non-comment lines.

9.5

🔧 Every function has a purpose comment

Inspect function definitions

A one-line comment above each function stating what it does (not a full docstring — just purpose)

9.6

🔧 Complex regex patterns explained

grep -nE '\[\[.*=~' <file>

Every =~ regex or sed/awk pattern beyond trivial has an inline comment explaining what it matches

9.7

🔧 Non-obvious exit codes documented

Inspect return/exit statements

Any return code other than 0/1 has a comment explaining its meaning

9.8

🔧 Global state mutations documented

Inspect global variable writes in functions

Functions that modify global variables have a comment at top listing which globals they change

9.9

🔧 TODO/FIXME/HACK tags tracked

`grep -nEi '\b(TODO|FIXME|HACK)\b' <file>`

Each tag has an owner or date; stale tags (>6 months) flagged for resolution.
**The old probe was blind:** `grep -nEi 'TODO|FIXME|HACK|XXX|TEMP'` matches every
`mktemp …XXXXXX` template, so at 2026-10-25 it returned 148 lines where the
word-bounded probe returns 0. The `XXX`/`TEMP` branches are why.

9.10

🔍 Significant changes are recorded

`git log --oneline`

NO separate CHANGELOG, by design. The commit history IS the changelog here, and unlike a
hand-maintained file it carries the WHY: each commit states what was wrong, what the
evidence was, and what was deliberately left alone. Measured 2026-09-16: no CHANGELOG
file or section exists anywhere in the repo, and `README.md`'s "Version System" section
documents the versioning scheme instead.

A hand-written CHANGELOG would be a SECOND record of the same facts, maintained by hand,
that drifts — the exact failure mode this repo keeps hitting (test counts asserted in
three places, shellcheck flags in three places, ci.yml's copy of the lint flags). If a
user-facing artifact is ever wanted, GENERATE it from git (release notes / `git log`);
never maintain it by hand.

9.11

🔧 Design decisions documented

Inspect §0 or file header

Key architectural choices (modular loader + 16 profile modules, /dev/shm caching, WSL interop strategy, dual-version scheme) documented for future maintainers

10. Refactor & Maintainability — Low

#

Check

Action

Expected

10.1

🔍 Abstract repeated logic

Search for 3+ identical code blocks

Extract to helper functions

10.2

🔍 Magic numbers extracted

grep -nE '[^0-9][0-9]{4,}[^0-9]' <file>

Named constants used instead of hardcoded numbers

10.3

🔧 Diagnostic utilities

Inspect for diagnose/dryrun

Script includes a --dry-run or validation mode

10.4

🔍 Function length reasonable

`grep -cE '^(function )?[A-Za-z_][A-Za-z0-9_]*\(\)' <file>` for the definition count,
then read the long ones — there is NO reliable one-liner for the length itself

Functions under 100 lines; longer ones carry subsection comments or are split
candidates. Measured 2026-09-16, brace-matched parse over 63 files (287 definitions):
**21 functions exceed 100 lines**, longest `ockeys` (`scripts/09d-oc-agents.sh:399`)
at 436.

Two warnings, both measured, because the obvious commands do not work:

- The command that used to be here,
    `awk '/^[a-z_].*\(\)/{name=$1; start=NR} /^}/{…}'`, reports `$1`. For `foo() {`
    that is the name, but for `function foo() {` — the repo's dominant style, 301 of
    385 defs — it prints the literal word `function`, so every hit was
    unattributable. Do not restore it.
- Brace counting is not a safe substitute either: heredocs in this repo contain
    braces, so depth never returns to zero and the span runs away — the candidate
    probe reported one "function" as **16,452 lines**. An over-100-line hit from
    that method is noise, not a finding.

10.5

🔍 Cyclomatic complexity reasonable

Inspect deeply nested if/case blocks

No function exceeds 4 levels of nesting; deeply nested logic refactored to early-return or helper functions

10.6

🔍 Configuration separated from logic

Inspect hardcoded values

Paths, ports, URLs, and thresholds defined as constants at top of file or in config files, not embedded in functions

10.7

🔍 Consistent error reporting pattern

Inspect error output

A single error reporting helper (e.g., __tac_error) used throughout instead of ad-hoc echo/printf to stderr

10.8

🔍 Dead feature flags removed

Inspect ENABLE_* or feature toggle variables

No feature flags that are permanently enabled/disabled; remove the flag and keep the code

10.9

🔍 Startup path is linear and clear

Inspect §13 init sequence

Initialization follows a predictable sequence with clear dependency ordering; no circular calls

11. Testing & CI — Low

#

Check

Action

Expected

11.1

🔧 Lint script exists

`tools/lint.sh` — three modes: whole repo (default), `--staged` (the staged
`.sh` files, used by the pre-commit hook), and `--files F...` (an explicit list,
used by the BATS suites)

bash -n + shellcheck executed automatically, with the flags defined in exactly
one place. shellcheck runs `-x --source-path` so the SC1090/SC1091
source-following class resolves instead of being suppressed; callers must not
re-invoke shellcheck with their own flags.

Measured 2026-09-16: `.github/workflows/ci.yml` was the LAST caller doing exactly
that — `shellcheck -s bash "$f"`, no `-x`, so CI analysed every module STANDALONE and
failed on `01-constants.sh` (SC2034 for `VENV_DIR`, `LAST_TPS` — both used by other
modules) while `tools/lint.sh` passed on the same tree. It had passed only because of
the file-wide disables the module-graph change removed. CI now calls `tools/lint.sh`
and nothing else. Add a future caller as `tools/lint.sh --files`, never as a fresh
shellcheck invocation.

Two facts to preserve. (1) lint.sh's `bash -n` and shellcheck loops cover `env.sh` —
they did NOT until 2026-09-16, while CI's hand-rolled loops did, so removing those
without adding it here would have dropped 218 lines from every check. (2) A sourced
MODULE is only analysed correctly through the graph: a bare
`shellcheck -s bash <module>.sh` reports its interface (SC2034/SC2154 for variables
that other modules use) BY DESIGN, and that is not a finding.

CI YAML is covered by NO check — shellcheck cannot read it and lint.sh never looks at
it. Validate it explicitly after editing:

    .venv/bin/python3 -c "import yaml;yaml.safe_load(open('.github/workflows/ci.yml'))"

A colon+space inside an unquoted step name is a YAML syntax error, and nothing in this
repo will tell you: on 2026-09-16 a step named `Lint & static analysis (canonical:
tools/lint.sh)` broke the whole workflow silently.

⚠ A comment line must never BEGIN with the directive word (the `#` + the tool
name): shellcheck parses any such line as a directive and fails the file with
SC1072/SC1073. A wrapped sentence is enough to trigger it — hit 2026-09-15 by a
comment in `install.sh` whose continuation line started that way. Wrap earlier,
or reword.

11.2

🔍 BATS integration

Check for tests/*.bats

Core logic functions are sourced and tested via BATS-core

11.3

🔍 Smoke test exists

Check for test script

Basic script invocation works without errors

11.4

🔧 Lint covers all file types

Inspect lint.sh scope

lint.sh runs on .sh files AND .bashrc files; not just scripts in bin/

11.5

🔧 ShellCheck directives are minimal and justified

grep -c 'shellcheck disable' <file>

Each disable has an inline comment explaining why; no blanket disables at file level covering unrelated issues

11.6

🔧 CI runs on commit

`tools/hooks/pre-commit` — tracked, and activated by `core.hooksPath` (which
`install.sh` sets) — plus `.github/workflows/`

Linting and bash -n run automatically before commits land. The hook must CALL the
tracked tools (`tools/lint.sh --staged`, `tools/check-module-versions.sh --staged`)
rather than inlining them: an inlined copy drifted from `tools/lint.sh` on
2026-09-15 because `.git/hooks/` is not version-controlled, so one of the two
copies of the shellcheck flags was never updated. Hooks live in `tools/hooks/`.

11.7

🔍 Integration test for source cycle

`grep -rn 'env -i' tests/*.bats tests/unit/*.bats tests/integration/*.bats`

A test sources the loader in a CLEAN environment (`env -i`) and fails if it errors or
hangs. Added 2026-09-16 to `tests/tactical-console-fast.bats`; before it, the only
sourcing of the profile in any suite was a sed-patched derivative run with
`&>/dev/null || true`, so nothing failed if sourcing broke.

TWO assertions are required, and the reason matters:

- `source tactical-console.bashrc` non-interactively returns at its interactive guard —
    rc 0, nothing defined, `TACTICAL_PROFILE_VERSION` left unset. So "it exits 0" is true
    even of a no-op, and an item satisfied by that alone is a green that cannot go red.
- `source env.sh` from the SAME empty environment must define the interface
    (`declare -F model`, `declare -F so`). That is the half with teeth, and it is the
    library loader rather than the interactive profile — verified 2026-09-16.

11.8

🔧 Python lint (ruff) passes

`.venv/bin/python3 -m ruff check tools/ scripts/ bin/ tests/ nas/`

All checks passed — no bare excepts (BLE001), no unused imports (F401), no import order violations (E402)

11.9

🔧 Python tests pass

`.venv/bin/python3 -m pytest tests/test_kgraph.py tests/test_models.py tests/test_call_flow.py tests/test_update.py tests/test_life_index.py tests/test_benchmark.py tests/test_mcp_server.py tests/test_pr_dashboard.py tests/test_validate.py tests/test_graph_server.py tests/test_report.py tests/test_cli.py tests/test_memory_import.py tests/test_projection.py tests/test_ast_extractor.py tests/test_kgraph_package.py --timeout=60 -q`

All collected tests pass. Do not trust a written-down count: derive it with
`--collect-only -q` before quoting one. Measured 2026-11-21 by collection: **477**
tests across the 16 kgraph test modules (and **981** across the full non-BATS unit suite
plus **333** in `tests/e2e/runner.py`). A stale pass-count is worse than none: it reads as
a target and quietly stops being checked. The 16 files named above are the kgraph
split of the former `test_untested_modules.py` (card 842f2b93).

11.10

🔧 Pydantic models enforce schema

Check `scripts/kgraph/models.py`

GraphNode requires `id`; GraphEdge canonicalises `from`/`to` → `source`/`target`; GraphBuilder deduplicates; all kgraph modules accept `Graph | dict`

11.11

🔧 Python CI job exists

Check `.github/workflows/ci.yml`

`python` job runs ruff lint + pytest on Python 3.14

11.12

🔍 No bare `except Exception:` in Python

`.venv/bin/python3 -m ruff check --select BLE001,S110,S112 tools/ scripts/ bin/`

0 violations across `tools/`, `scripts/`, and `bin/` — all exception handlers use specific types (re-verified 2026-11-21 after narrowing the remaining `BLE001`/`S110` handlers in `scripts/bench-openai-endpoint.py`, `scripts/grpo-vram-probe.py`, `scripts/oc-converge-shared-auth-profiles.py`, `tools/llm_benchmark.py`, and `tools/vscode-pytest-log/vscode_pytest_log.py`)

11.13

🔍 Python .venv compliance

Check `tools/python-runtime.sh` (`_tac_python_path`), `scripts/01-constants.sh` (`TAC_PYTHON`), and shebangs across `scripts/`, `tools/`, `bin/`, and `nas/butler/scripts/`

Linux shebangs cannot carry repo-relative paths, so standalone Python scripts use `#!/usr/bin/env python3` (the last hardcoded `#!/opt/bin/python3` in `nas/butler/scripts/mi-scale-subscriber.py` was replaced on 2026-11-21), while every shell caller (`scripts/01-constants.sh`, `tools/python-runtime.sh`, `tools/lint.sh`, `tools/check-contracts.sh`, `tools/count-ratchet.sh`, `tools/docs-sync-check.sh`) resolves `.venv/bin/python3` explicitly via `_tac_python_path "$REPO_ROOT"` or `TAC_PYTHON`. `.venv/lib/python3.14/site-packages/ubuntu_console.pth` and `pytest.ini` (`pythonpath = . scripts tools nas/butler/scripts`) provide repo import resolution without `sys.path.insert` hacks.

11.14

🔍 Concept aliases externalised

Check `config/concept-aliases.json` exists and `scripts/kgraph/memory_import.py` loads from it

No hardcoded alias dicts in Python source; all classification data in JSON config

Resolved 2026-09-16. The copies had diverged, so the JSON gained the seven `models.py`
keys it never had plus a `stopwords` section, and `scripts/kgraph/constants.py` is now
the single loader: `SCAFFOLDING_LABELS`, `CONCEPT_ALIASES`, `LOW_VALUE_CONCEPTS`,
`WRAPPER_TERMS`, `AGENT_ROLES` and `STOPWORDS` all come from `load_concept_config()`.
`memory_import.py`, `models.py` and `projection.py` import them instead of keeping
their own dicts, and the test that patched the config path patches
`kgraph.constants._CONCEPT_CONFIG_PATH` now.

12. llama.cpp Integration — Medium

Audit llama-server CLI flags, model management, health monitoring, and inference configuration for correctness against current llama.cpp best practices.

12.1 Build & Version Currency

#

Check

Command

Expected

12.1.1

🔍 llama.cpp version tracked

grep -rn 'LLAMA_BUILD_VERSION' scripts/01-constants.sh

Build version or commit hash stored/displayed so a regression can be traced to a specific build. The variable is `LLAMA_BUILD_VERSION` — 01-constants.sh derives it from the llama.cpp checkout's short commit (`unknown` when that tree is not a git repo), `model status` renders it for a running server (JSON `"build"`, plain `build=`), and `llm-build` refreshes it after a build. There is no `LLAMA_VERSION`: an earlier version of this row named that, and it never existed

12.1.2

🔍 Build flags validated, per box

`grep -rnE 'CMAKE_CUDA_ARCHITECTURES|sm_121a|sm_86|GGML_CUDA|AVX' scripts/ bin/ tools/ config/`

CUDA build uses `-DGGML_CUDA=ON`, and the CUDA arch is read from the box's profile
(`LLAMA_CUDA_ARCH`): `sm_121a` on `asus-n1n-rtx-spark`, `sm_86` on `intel-xe-cuda`.
AVX2/AVX512 is an x86_64 question only — the aarch64 ASUS has neither, so a zero AVX
hit there is CORRECT, not a missing feature (§14.7). A hardcoded arch in shared code is
the defect; see §14.2.

12.1.3

🔍 Update path documented

Inspect maintenance commands

A rebuild/update command or alias exists (e.g., llm rebuild) with steps documented

12.2 Server Flags & Configuration

#

Check

Command

Expected

12.2.1

🔍 --jinja flag used for chat templates

grep -n '\-\-jinja' <file>

--jinja present for models with Jinja chat templates (mandatory for Qwen3, Qwen3.5, Llama 3.x)

12.2.2

🔍 --flash-attn enabled

grep -n '\-\-flash-attn\|--fa' <file>

--flash-attn used to reduce memory bandwidth (requires CUDA flash attention support)

12.2.3

🔍 MoE expert offload is wired, and only the launcher emits it

`grep -rn -- '--cpu-moe' scripts/ bin/ tools/ config/ | grep -vE ':[0-9]+: *#'`
→ exactly **two** lines, both in `scripts/11e-llm-model.sh`: the `moe_offload_flag`
assignment and the Placement message that reports it

`grep -rn -- '--cpu-moe' systemd/ | grep -vE ':[0-9]+: *#'` → expect ZERO (a unit must not
pin a placement the launcher decides; comments that NAME the flag are excluded, as in the
check above — `systemd/oom-score-gateway.conf` cites it in its own WHY note)

`grep -rnE -- 'override-tensor|--n-cpu-ffn|-ot ' scripts/ bin/ tools/ config/` → expect ZERO

**This item used to assert the opposite, and the assertion was wrong.** It said the repo
passes no `--cpu-moe` because "expert weights stay on CPU anyway". They do not: `-ngl` moves
whole layers, expert tensors included, and experts leave VRAM only with
`--cpu-moe`/`--n-cpu-moe`. Measured 2026-11-06: a 73.3 GB MoE was launched at a 24 GiB card
with the full layer count, copied weights for three minutes, and died with
`CUDA error: out of memory` — after stopping the resident lane.

The current treatment is a verdict taken **before** the card is taken
(`__model_use_fit_preflight` → `__model_use_fit_verdict`): GPU-resident weights versus the
card's total, then whether a MoE's remainder can live in host RAM. Only `cpu-moe` sets
`moe_offload_flag`, and only `__model_use_build_command` appends it — one emitter, so a
lane unit cannot drift from the launcher. The per-layer `--n-cpu-moe N` search and the dense
`--n-cpu-ffn`/`--override-tensor` spill stay unwired and are recorded as such in
[llm.md](llm.md) → "Known gaps"; those are measured-search levers, not defaults to guess.

12.2.4

🔍 -ngl set appropriately

grep -n '\-ngl' <file>

GPU layers set to 999 (all) for small models; documented if partial offload is intentional
for VRAM-constrained setups.

**UNIFIED-MEMORY HOSTS INVERT THIS (measured 2026-11-03).** On a discrete card, fewer
layers on the GPU means less VRAM pressure — which is why the autotune's ladder walked
`999 -> 3/4 -> 1/4`. On a host where the GPU pool and system RAM are one physical pool
that has been SPLIT (here 98304 MiB to the card, 29.8 GiB to Linux), a lower `-ngl` moves
weights OUT of the large pool and INTO the small one: the ladder is a host-RAM amplifier,
not a relief. Measured on a 60.9 GB model: the ladder reached `ngl=27`, MemAvailable fell
to 448 MiB and the kernel OOM killer fired 8 times in three minutes; the same model at
`ngl=999` held 64 GiB of the pool and measured 39-40 tps. So the audit question on a
shared-memory profile is the opposite: `-ngl 999` is the SAFE value, and any partial
offload needs a stated reason.

Measured 2026-11-28 against the declared profiles: `gpu_layers=999` on
`asus-n1n-rtx-spark` and `24` on `intel-xe-cuda`
(`.venv/bin/python3 -m tools.box query serving.gpu_layers`). The two boxes therefore sit
on OPPOSITE sides of this item, which is why the profile — not a repo-wide default —
owns the value (§14.4).

12.2.5

🔍 --load-mode mlock used consciously

grep -n 'load-mode' <file>

`--load-mode mlock` pins the model in RAM; document the trade-off with system memory pressure. Build 10955 removed `--mlock`/`--mmap`/`--no-mmap` — passing the old spelling is a fatal `invalid argument`, not a warning.

12.2.6

🔍 --no-context-shift considered

grep -n '\-\-no-context-shift' <file>

If present, documented why context shift is disabled (avoids silent truncation; forces explicit context management)

12.2.7

🔍 Thinking models are controlled by `--reasoning`, not a "budget"

`grep -rn -- '--reasoning' scripts/ bin/ tools/ systemd/ config/`

Thinking models are controlled by `--reasoning on|off|auto`, plus `--reasoning-effort
LEVEL` and `--reasoning-format FORMAT`. There is **no `--reasoning-budget` in this
build** — `llama-server --help` lists exactly the three above and nothing containing
"budget" — so the wording this item used to carry named a flag that does not exist.

And something IS passed: every lane unit pins `--reasoning off` in its ExecStart
(`systemd/llama-cuda-llama32-3b-chat.service`, `llama-cuda-qwen35-4b-pipeline.service`,
`llama-xe-minicpm5-1b-chat.service`, and — added since this item was written —
`llama-xe-llama32-3b-chat.service` and `llama-cpu-qwen25-3b-chat.service`; five at
2026-10-25; four since the CPU tier was retired on 2026-12-04), confirmed against the
live processes. That is the
deliberate choice — thinking traces off for the served lanes.

Update 2026-12-13: later upstream llama.cpp builds added `--reasoning-budget N` (`-1`
unrestricted, `0` immediate end), wired across `systemd/llama-cuda-qwen4-35b-a3b-chat.service`
(`e7096980`, `6965ef25`), `scripts/11e-llm-model.sh` (`v203`, `__model_launch_reasoning_flags`),
and `scripts/autotune-model.sh` (`v214`) via `tools/autotune/sizing.py::reasoning_flags`.

A 2026-09-16 audit pass reported "no `--reasoning*` flag is passed" and was WRONG: its
grep covered `scripts/ bin/ tools/ .github/` and missed `systemd/`, which is where these
flags live. Read the units, not only the scripts.

12.2.8

🔍 Batch/ubatch sizes tuned

grep -nE '\-\-batch-size|\-b |\-ub ' <file>

Batch and ubatch sizes documented relative to available VRAM; default of 2048/512 noted

12.2.9

🔍 Context size (--ctx-size / -c) validated

grep -nE '\-c [0-9]|\-\-ctx-size' <file>

Context size doesn't exceed model's training context; VRAM impact documented

12.2.10

🔍 Concurrency is expressed through --parallel, not --cont-batching

`grep -rn 'cont-batching' scripts/ bin/ tools/ .github/` → expect ZERO

`--cont-batching` is never passed (measured 2026-09-16: zero occurrences) and is not
wanted. Concurrency is configured per row through the registry's `parallel` column, and
`11e-llm-model.sh` PINS it to 1 with a loud warning, because `kv_unified` is off by
default: `--parallel N` DIVIDES the served window by N, so a row would serve `ctx/N` per
request while advertising `ctx` (21504 → 1344). Real concurrency must set the window
explicitly with `--kv-unified-per-slot`, never derive it.

The governing decision is one LLM per card with one full window, so this item's original
expectation described a flag the design does not need.

12.3 Health & Monitoring

#

Check

Command

Expected

12.3.1

🔍 Health endpoint polled correctly

grep -n '/health' <file>

Uses /health endpoint (not /v1/models) for liveness checks; checks HTTP 200 AND JSON status field

12.3.2

🔍 Health check is time-bounded

`grep -rn '/health' scripts/*.sh bin/* | grep -c connect-timeout` → 0, and that is correct

Every `/health` curl carries `--max-time` (2-5s) and NONE carries `--connect-timeout`
(measured 2026-09-16: zero). That is right rather than a gap: the probes target
`127.0.0.1`, where a TCP connect cannot hang — there is no network to wait on — so
`--max-time` alone bounds the call, which is the property this item is about.
`--connect-timeout` is used everywhere it matters, on the outbound calls (`08-maintenance`,
`09e-oc-health`, `09f-oc-misc`, `11e-llm-model`, `tools/install-shellcheck`).

The old wording required BOTH flags on health calls, which no amount of diligence would
have produced, because the second one had nothing to do.

12.3.3

🔍 Slot counts are NOT used for saturation (item WITHDRAWN)

Inspect health response parsing

Nothing parses `slots_idle` or `slots_processing`, and this item was withdrawn rather
than met. Measured 2026-09-16: zero occurrences of either name; the only slot-related code
is a 5s-TTL cached `GET /slots` used for display (`07-telemetry.sh`).

The reason is the one that demoted the dxgkrnl counter (item §18, card WSL-GATE-001): a
probe is only worth acting on when its threshold has a measured baseline behind it, and
there is none for slot saturation on this box. Saturation is judged by what the repo
already measures — TPS collapse and the health status code (200 ok / 503 loading / down),
which `docs/llm.md` argues for explicitly.

Adding the parse without that baseline would create a signal nobody can calibrate, which
is exactly how the counter it replaced became a gate that stopped healthy lanes.

12.3.4

🔍 TPS (tokens per second) tracking valid

Inspect TPS parsing

TPS extracted from streaming response or /completion endpoint; validated as numeric before display

12.3.5

🔍 Watchdog restart is safe

Inspect watchdog script

Watchdog uses graceful shutdown (SIGTERM, then wait, then SIGKILL); doesn't corrupt in-flight requests

12.4 Model Management

#

Check

Command

Expected

12.4.1

🔍 GGUF file validation

Inspect model loading code

Model file existence and readability checked before passing to llama-server; file size sanity-checked

12.4.2

🔍 Model registry format documented

Inspect .registry or model config

Model metadata format (name, path, flags, context size) documented and validated on load

12.4.3

🔍 Quantization recommendations enforced

Inspect config/quant-guide.conf usage

config/quant-guide.conf consulted or referenced when selecting/recommending models; VRAM limits respected

12.4.4

🔍 --load-mode none available as fallback

Inspect model load error handling

If model loading hangs or fails, `--load-mode none` documented as a recovery option (the removed `--no-mmap` spelling is fatal on build 10955)

12.4.5

🔍 Model switch handles in-flight requests

Inspect model swap logic

Active connections drained or errored cleanly before server restart with new model

13. Cross-Script Consistency — Medium

Verify that constants, patterns, and conventions are consistent across all scripts in the repository. With the modular architecture, this includes consistency between the loader, the 16 profile modules in scripts/, standalone scripts in bin/, and companion files.

13.1 Shared Constants

#

Check

Command

Expected

13.1.1

🔍 LLM_PORT consistent

grep -rn 'LLM_PORT\|8081' scripts/ bin/ tactical-console.bashrc

Defined once in 01-constants.sh; every other file references the variable. Every
literal must agree on 8081 — a disagreement is the finding, not the existence of a
literal. The sanctioned sites are: `scripts/run-autotune-batch.sh` (an `ss` grep
pattern for the interactive port, not a bind), `${LLM_PORT:-8081}` DEFAULT
EXPRESSIONS (`scripts/spec-decode-bench.sh`, `scripts/09a-oc-gateway.sh` — a
fallback, not a second definition), and comment prose. **`scripts/oc-health-check.py`
does NOT carry the 8081 default** (corrected 2026-10-25): it probes the production
lane with `LLM_SERVICE_PORT`, whose default is 18081, and mentions 8081 only in
comments at `:780-787`. Note that the autotune bench
binds `AUTOTUNE_PORT` (18082), never 8081. Measured 2026-09-16: 5 code sites, all
agreeing. (The old enumeration here listed three and called them exhaustive; it
missed the two fallbacks — an incomplete list reads as a finding when it is not.)

13.1.2

🔍 ACTIVE_LLM_FILE consistent

grep -rn '/dev/shm/active_llm' scripts/ bin/ tactical-console.bashrc

Zero matches outside `01-constants.sh` — the literal path appears in exactly one place, and the eleven modules that track the active model all go through `$ACTIVE_LLM_FILE`. Do NOT check `bin/llama-watchdog.sh` for this variable: since the lane units replaced the single managed server, the watchdog supervises unit states and no longer reads this file (it did when this check was written)

13.1.3

🔍 LLAMA_BIN path consistent

grep -rn 'LLAMA_BIN\|llama-server' scripts/ bin/ tactical-console.bashrc

`01-constants.sh` is the single source (`LLAMA_SERVER_BIN`, `LLAMA_CUDA_SERVER_BIN`, `LLAMA_XE_SERVER_BIN`). The two card launchers (`bin/llama-cuda-server`, `bin/llama-xe-server`) REPEAT the CUDA/Xe default deliberately — a lane start must not depend on the module tree — and `tests/unit/12-gpu-exclusivity.bats` asserts the launcher default and the constants agree, so a one-sided repoint fails the suite. Anything that hardcodes a third location is drift

13.1.4

🔍 Health endpoint URL consistent

grep -rn '/health\|/v1/models' scripts/ bin/ tactical-console.bashrc

Same health check URL and parsing logic used in modules and watchdog

13.1.5

🔍 /dev/shm paths consistent

grep -rn '/dev/shm/' scripts/ bin/ tactical-console.bashrc

Cache file paths match between scripts that write and read them

13.2 Error Handling Patterns

#

Check

Command

Expected

13.2.1

🔍 Error output format consistent

grep -rn 'echo.*error\|printf.*error' scripts/ bin/

Error messages use the same format/prefix across all scripts (e.g., [tac], [watchdog])

13.2.2

🔍 Exit codes consistent

Inspect exit/return patterns

Scripts use consistent exit codes: 0=success, 1=general error, 2=usage error

13.2.3

🔍 Logging approach consistent

Inspect log output patterns

All scripts log to the same mechanism (journald, file, stderr) or document why they differ

13.3 Convention Alignment

#

Check

Command

Expected

13.3.1

🔍 ShellCheck directives aligned

grep -rn 'shellcheck' scripts/ bin/ tactical-console.bashrc

Each module has `# shellcheck shell=bash` at line 1. Existing `disable=` codes are legacy debt: remove them and fix the cause (17.1). New files must not add any. No blanket disables covering unrelated issues.

13.3.2

🔍 Quoting conventions aligned

Inspect variable usage across files

All scripts quote variables consistently — no script uses bare $var while another uses "$var"

13.3.3

🔍 Function naming aligned

Inspect function names across files

If multiple scripts define similar functions, naming follows the same convention

13.3.4

🔍 Install script keeps symlinks current

Inspect install.sh

install.sh creates/updates symlinks for all scripts in bin/ and systemd/; no manual steps required

13.5 Non-Interactive Access (env.sh + tac-exec)

`env.sh` and `bin/tac-exec` provide non-interactive access to all profile
functions for AI agents, cron, and exec environments.

#

Check

Command

Expected

13.5.1

🔍 env.sh sources all profile modules except 13-init.sh

`grep -c 'continue' ~/github-wsl/ubuntu-console/env.sh`

Returns 2, and the count is not the signal. Line 153 is the documented
`case/continue` skip of `13-init.sh`; line 199 is a PID-validation `continue` inside
`__tac_env_cleanup_bg_pids`. What matters is that env.sh loads the 16 canonical
modules from `scripts/_module-list.sh` and skips ONLY `13-init.sh`. Note:
`14-wsl-extras.sh` has an interactive guard (`case $- in`) and returns early in
library mode, so its side-effects don’t run.

13.5.2

🔍 env.sh has idempotency guard

`grep '__TAC_ENV_LOADED' ~/github-wsl/ubuntu-console/env.sh`

Guard variable is checked at entry and set after first load.

13.5.3

🔍 tac-exec delegates via `"$@"`

`grep '"\$@"' ~/github-wsl/ubuntu-console/bin/tac-exec`

Arguments are passed through unmodified.

13.5.4

🔍 tac-exec is executable

`[[ -x ~/github-wsl/ubuntu-console/bin/tac-exec ]] && echo OK`

Prints `OK`.

13.5.5

🔍 end-of-file markers present

`for f in env.sh bin/tac-exec; do grep -v '^[[:space:]]*$' "$f" | tail -1 | grep -qi 'end of file' || echo "MISSING: $f"; done`

Both files end with `# end of file` as last non-blank line.

13.4 Module Versioning

#

Check

Command

Expected

13.4.1

🔍 All modules have version comment

for f in scripts/[0-9][0-9]-*.sh; do grep -q '^# Module Version:' "$f" || echo "MISSING: $f"; done

Zero output — every module contains a `# Module Version: N` comment in its header block.

13.4.2

🔍 All modules have AI instruction

for f in scripts/[0-9][0-9]-*.sh; do grep -q 'AI INSTRUCTION' "$f" || echo "MISSING: $f"; done

Zero output — every module contains the AI instruction to bump its Module Version on any change

13.4.3

🔍 Module version comments all present

grep -h '^# Module Version:' scripts/[0-9][0-9]-*.sh scripts/09b-gog.sh | sort -t: -k3 -n

**Exactly one** `# Module Version: N` line per module, with a plain integer N. The
command's glob also matches `scripts/18-lint.sh` — a standalone utility, NOT a profile
module (env.sh lists only the 16 held in `scripts/_module-list.sh`) — so it prints 17
lines, not 16. Count the canonical modules from `_module-list.sh`, not from the glob.
Measured 2026-10-25: 17 lines, 16 of them canonical. "Exactly one" is load-bearing:
the loader sums EVERY match, so a changelog heading that repeats the prefix inflates
`TACTICAL_PROFILE_VERSION` silently — measured 2026-10-25 it read **10.538** against a
correct **411** until the duplicate lines were removed.

**RECURRED and re-fixed 2026-11-28.** Three files carried the same shape again:
`scripts/11d-llm-gpu.sh` 2 markers, `scripts/11e-llm-model.sh` 5, and
`scripts/autotune-model.sh` 13. The 16 canonical modules were clean, so
`TACTICAL_PROFILE_VERSION` was NOT inflated on this occasion — 11d/11e are sub-modules and
autotune-model is standalone — but the guard only looked at the canonical list. All three
now carry one marker, and `tests/unit/11-module-versions.bats` sweeps every `scripts/*.sh`
that carries the marker, not only the 16. The canonical sum is unchanged; the trap is
closed for the day a sub-module joins the list.

13.4.4

🔍 Profile version reflects module versions

Inspect TACTICAL_PROFILE_VERSION composition

`TACTICAL_PROFILE_VERSION` is `<loader version>.<sum of all module versions>`; its sum component changes automatically whenever any module version is incremented, so no manual cross-check between it and individual module versions is required.

13.4.5

🔍 Module headers follow standard format

head -8 scripts/[0-9][0-9]-*.sh

Each module starts with `# shellcheck shell=bash`, a `# ─── Module: <name>` (or
`# --- Module:`) divider, a 3-line AI instruction block and the version line.

The shellcheck disable line is NOT part of the standard: it belongs only to files
that still need one, and most file-wide disables were removed on 2026-09-15/16. The
cross-module SC2034/SC2154 class is now resolved by analysing the module graph in
`tools/lint.sh`, so a module no longer needs a disable to describe an interface its
consumers use. Never "fix" a module by ADDING a disable to match this item. Measured
2026-09-16: 6 of 17 files carry no file-wide disable, deliberately.

14. Box Awareness — High

**Added 2026-11-28.** This repository is the SAME CODE on two machines, and the machines
do not share a single tuning default. A check that assumes one box's GPU count, VRAM size,
architecture or lane set is wrong on the other — silently, because the code still runs.
The governing rule (Wayne, 2026-11-18): *"keep commonality shared; each box supplies its
own facts."* Shared logic lives in `tools/box/` and `tools/host-profile.sh`; the facts live
in `config/hosts.d/<id>.conf`; `~/.llm/host-profile` (machine-local, never committed)
records which profile this box chose.

The two DECLARED profiles are `config/hosts.d/asus-n1n-rtx-spark.conf` and
`config/hosts.d/intel-xe-cuda.conf`:

| id | ARCH | GPU devices | memory model | serving shape | primary lane |
|---|---|---|---|---|---|
| `asus-n1n-rtx-spark` | `aarch64`, 20 logical CPUs (10 Cortex-X925 + 10 Cortex-A725) | ONE NVIDIA GB10 / RTX Spark N1X (`sm_121a`) | 128 GiB unified LPDDR5X, split as a GPU pool; `TAC_HOST_PROFILE_SHARED_MEMORY=1`, host reserve 12288 MiB | `gpu_layers=999`, `parallel_slots=4`, `threads_base=10`, `thread_cap=0` | `llama-cuda-qwen3coder-30b-chat.service`, port 18087 |
| `intel-xe-cuda` | `x86_64`, i9-12900HK hybrid P/E cores | TWO: an Intel Iris Xe iGPU (uses system RAM, `TAC_HOST_PROFILE_XE=1`) and an NVIDIA RTX 3050 Ti (`sm_86`) | 4 GiB DISCRETE CUDA VRAM; `TAC_HOST_PROFILE_SHARED_MEMORY=0` | `gpu_layers=24`, `parallel_slots=1`, `threads_base=6`, `thread_cap=6` | `llama-xe-minicpm5-1b-chat.service`, port 18081 |

A measurement is only meaningful with the box it was taken on. Record the profile id
(`.venv/bin/python3 -m tools.box detect`) beside any count or verdict in this document.
A figure with no box is a figure for whichever box last ran the probe — the 2026-11-11
audit's CUDA figures were taken on `asus-n1n-rtx-spark` and must not be read as XPS facts.

#

Check
Command
Expected

14.1
🔍 Identify the box before any probe
`.venv/bin/python3 -m tools.box detect` and `source tools/host-profile.sh; tac_host_profile_apply; echo "$TAC_HOST_PROFILE_ID"`
Exactly one id from `PROFILES`. Resolution REFUSES an unknown override, no match, or two matches, and prints the machine's own `ARCH`/`CUDA`/`RENDER` facts — never a silently chosen neighbour. That refusal is the feature: a 4 GiB box served with 128 GiB defaults fails only when a model does not fit.

14.2
🔍 No box's literal in shared code
`grep -rnE '18087|18081|sm_121a|sm_86' scripts/ bin/ tools/ | grep -vE '^tools/(box|host-profile)|:[0-9]+: *#'`
Ideally ZERO. Measured 2026-11-28 at `df5fb8aa`, six uncommented sites remain — `scripts/01-constants.sh:768` (`LLM_SERVICE_PORT:-18081`), `scripts/09a-oc-gateway.sh:372,1041`, `scripts/11c-llm-server.sh:268`, `tools/clean-orphans.sh:218` and `bin/llm-rebuild-monthly.sh:82` (`CHAT_PORT:=18087`). Each is a profile-less fallback; the 18087 one is an ASUS-only monthly script. A box literal belongs in `config/hosts.d/*.conf` (the declaration) or `tools/box` (shared defaults); a fallback is permitted only where a profile genuinely cannot be applied, and then it must say so at the site.

14.3
🔍 Both GPU devices are NAMED, not guessed
On the XPS: `nvidia-smi -L` and `ls /dev/dri/renderD*`; then `nvidia-smi --query-gpu=name,memory.total --format=csv`
The CUDA card is named (RTX 3050 Ti, 4096 MiB) and the Intel iGPU is a separate render node. A probe that sees two devices and cannot say which one a lane uses must REFUSE with both names; "first device wins" is how a lane gets sized against the iGPU or the wrong card. The ASUS has ONE device, so its probe must not require two.

14.4
🔍 VRAM sizing uses the box's memory model
`.venv/bin/python3 -m tools.box query total_memory_mb`; `… query serving.gpu_layers`; `… query serving.parallel_slots`
131072 / 999 / 4 on the ASUS; 4096 / 24 / 1 on the XPS. `compute_effective_vram_mb` subtracts the declared host reserve on a unified box and uses the card's own total on a discrete one. A partial-offload ladder is a HOST-RAM amplifier on a split unified pool (§12.2.4), so the safe direction reverses.

14.5
🔍 Thread counts respect the core topology
`.venv/bin/python3 -m tools.box query serving.threads_base`; `… query serving.thread_cap`
10 / 0 (no ceiling) on the homogeneous 20-core ASUS; 6 / 6 on the hybrid XPS, so decode never spills onto E-cores. `nproc` is wrong on both boxes as a decode-thread answer.

14.6
🔍 Serving flags are read from the profile, not restated
`grep -nE 'gpu_layers|parallel_slots|threads_base|thread_cap' scripts/11e-llm-model.sh scripts/01-constants.sh`
Every value is consumed from the profile. A second literal copy is drift waiting to happen: the ASUS lane would get 24 layers, or the XPS 999. `tests/test_box_awareness.py` pins the declared facts of BOTH profiles and is the parity gate for a conf edit.

14.7
🔍 Build flags are per box, including the CUDA arch
`grep -rnE 'CMAKE_CUDA_ARCHITECTURES|sm_121a|sm_86|GGML_CUDA' scripts/ bin/ tools/ config/`
`sm_121a` on the ASUS, `sm_86` on the XPS, read from the box's conf (`LLAMA_CUDA_ARCH`). AVX2/AVX512 is an x86_64 question only: the aarch64 box has neither, so a bare `grep AVX` returning zero there is CORRECT, not a missing feature.

14.8
🔍 A lane is a box's declaration, not a repo-wide fact
`grep -c '^# install-dropin:' systemd/*.conf`; `grep -rn '^ExecStart' systemd/*.service`; `tools/check-hooks-path.sh`
Every `.conf` names its own destinations and every service names one lane. Do not delete a lane because it is not installed on the box you are sitting at — the other box may serve it. A unit that exists on only one box is still reviewed text for that box.

14.9
🔍 Machine-local measurements are never committed
`git check-ignore -v config/wslconfig config/kv-recall-baseline.tsv`; `ls ~/.llm/host-profile`
All three are box-local: this box's WSL memory/CPU shape, the KV-quant rows measured on THIS card at THIS ctx, and which profile the box picked. A committed copy makes one box's facts the other box's default. `config/hosts.d/*.conf` and `systemd/*` ARE tracked — they are declarations, not measurements.

14.10
🔍 Both boxes can run the changed path
`.venv/bin/python3 -m pytest -W error tests/test_box_awareness.py -q`; `tools/ci-boxes.sh`
The parity suite passes for both declared profiles, and the CI matrix is DERIVED from the confs (`TAC_HOST_CI_BOX`/`ENABLED`), not written as a literal `[ARM64, X64]` list. A change to shared code is not done until it has run on both boxes; a test that needs the local box must declare or skip, never assume.

14.11
🔍 Record the box with the measurement
`.venv/bin/python3 -m tools.box detect` in the same shell as any probe; cite the id in the audit row
A FAIL recorded on one box is a fact about that box until re-measured on the other. Two of the six measured box-literal sites above are ASUS-only tooling; calling them defects without naming the box would be the same mistake this section exists to prevent.

15. AI Agent Access — High

AI agents (OpenClaw, Copilot, etc.) run commands via exec in non-interactive
shells. The interactive bashrc guard (`case $-`) blocks these shells from
loading the profile, leaving ~100+ functions invisible. This section audits
the `env.sh` library loader and `tac-exec` wrapper that bridge this gap.

Background: The profile's interactive guard exists to protect sftp/rsync/scp
from side-effects. But AI agents need the function library without the
interactive side-effects (screen clear, prompt, completions, WSL loopback).
The solution is a two-layer architecture:

- `env.sh` — Sources modules 01-12 (skips 13-init). No interactive guard.
  Idempotent (guarded by `__TAC_ENV_LOADED`). Sets `TAC_LIBRARY_MODE=1`.
- `bin/tac-exec` — Sources `env.sh`, then runs `"$@"`. Symlinked to
  `~/.local/bin/tac-exec` (on PATH via `~/.profile` and `01-constants.sh`).

#

Check

Command / Action

Expected

15.1

🔍 env.sh exists and is sourced correctly

`bash -c 'source ~/github-wsl/ubuntu-console/env.sh && echo $__TAC_ENV_LOADED'`

Prints `1`. No errors on stderr.

15.2

🔍 env.sh loads all function-defining modules

`bash -c 'source ~/github-wsl/ubuntu-console/env.sh && type oc && type so && type model && type tactical_dashboard && type serve && type halt && type commit_auto && type __test_port' >/dev/null 2>&1 && echo OK`

Prints `OK`. Every user-facing function from modules 01-12 is available.

15.3

🔍 env.sh skips 13-init.sh

`bash -c 'source ~/github-wsl/ubuntu-console/env.sh && echo ${__TAC_INITIALIZED:-unset}'`

Prints `unset`. The init module (banner, completions, loopback check, EXIT trap) must not run in library mode.

15.4

🔍 env.sh is idempotent

`bash -c 'source ~/github-wsl/ubuntu-console/env.sh; source ~/github-wsl/ubuntu-console/env.sh && echo OK'`

Prints `OK`. No readonly variable collision errors. Second source is a no-op.

15.5

🔍 tac-exec is executable and on PATH

`ls -la ~/github-wsl/ubuntu-console/bin/tac-exec ~/.local/bin/tac-exec`

`bin/tac-exec` is `-rwxr-xr-x`. `~/.local/bin/tac-exec` is a symlink to it.

15.6

🔍 tac-exec runs functions in non-interactive shell

`bash -c '~/github-wsl/ubuntu-console/bin/tac-exec oc 2>&1 | head -5'`

Prints the `oc` help reference (subcommand list). Not `command not found`.

15.7

🔍 tac-exec propagates arguments correctly

`bash -c '~/github-wsl/ubuntu-console/bin/tac-exec model list 2>&1 | head -3'`

Prints the model registry table header. Multi-word arguments are preserved.

15.8

🔍 tac-exec with no arguments shows usage

`bash -c '~/github-wsl/ubuntu-console/bin/tac-exec 2>&1'`

Prints usage message. Exits non-zero.

15.9

🔍 ~/.local/bin wrappers delegate to tac-exec

`for f in so xo serve oc-backup oc-model-list oc-model-stop; do grep -q tac-exec ~/.local/bin/$f && echo "$f: OK" || echo "$f: FAIL"; done`

All wrappers print `OK`. None contain re-implemented logic — they must delegate via `exec ~/github-wsl/ubuntu-console/bin/tac-exec`.

15.10

🔍 No standalone function extractions in ~/.local/bin

`for f in ~/.local/bin/{so,xo,serve,oc-backup,oc-model-*,oc-wake,oc-gpu-status,oc-quick-diag}; do lines=$(wc -l < "$f" 2>/dev/null); (( lines > 6 )) && echo "WARN: $f has $lines lines (should be ≤6)"; done`

No warnings. All wrapper scripts must be ≤ 6 lines (shebang, comment, exec line, end-of-file comment). Anything larger suggests an extracted copy that should be replaced with a tac-exec delegation.

15.11

🔍 OpenClaw TOOLS.md documents tac-exec

`grep -c 'tac-exec' ~/.openclaw/workspace/TOOLS.md`

Returns ≥ 5. TOOLS.md must contain: usage examples, the "do not extract" instruction, and the full-path fallback.

15.12

🔍 env.sh does not leak interactive side-effects

`bash -c 'source ~/github-wsl/ubuntu-console/env.sh; [[ -z "$PROMPT_COMMAND" ]] && echo OK || echo "LEAK: PROMPT_COMMAND is set"'`

Prints `OK`. PROMPT_COMMAND, PS1 customisations, and DEBUG traps from hooks (§6) should not fire in library mode. If they do, the hooks module needs a `TAC_LIBRARY_MODE` guard.

15.13

🔍 env.sh does not run slow startup operations

`time bash -c 'source ~/github-wsl/ubuntu-console/env.sh' 2>&1 | grep real`

real < 1.0s. env.sh must not call `pwsh.exe` (API key bridge), `sudo` (loopback), or `clear` (screen). Those belong in 13-init only.

15.14

🔧 No mcp-tools/ directory present

`[[ -d ~/github-wsl/ubuntu-console/mcp-tools ]] && echo "FAIL: mcp-tools/ still exists" || echo "OK: removed"`

Prints `OK: removed`. The mcp-tools directory was superseded by tac-exec and should not be recreated. If it exists, it contains stale duplicates.

15.15

🔍 TAC_LIBRARY_MODE is exported

`bash -c 'source ~/github-wsl/ubuntu-console/env.sh && env | grep TAC_LIBRARY_MODE'`

Prints `TAC_LIBRARY_MODE=1`. Functions that need to detect library mode (e.g., to skip UI output) can check this variable.

15.16

🔍 Minimal-PATH fallback works

`env -i HOME="$HOME" PATH="/usr/local/bin:/usr/bin:/bin" bash -c '~/github-wsl/ubuntu-console/bin/tac-exec oc 2>&1 | head -3'`

Prints the `oc` help header. Even without `~/.local/bin` on PATH, the full path to tac-exec must work. TOOLS.md should document this fallback.

16. Final Validation

#

Check

Command

Expected

16.1

🔍 bash -n passes on all files

bash -n tactical-console.bashrc && for f in scripts/[0-9][0-9]-*.sh bin/*.sh; do bash -n "$f"; done

Exit 0 for the loader and all 16 profile modules plus bin/ scripts

16.2

🔍 ShellCheck passes

shellcheck tactical-console.bashrc scripts/[0-9][0-9]-*.sh

Zero findings. Suppression directives are not a fix — see 17.1: remove the directive and fix the cause.

16.3

🔍 Sourcing works

bash -ic 'source ~/github-wsl/ubuntu-console/tactical-console.bashrc; exit'

Exit 0 — loader sources all 16 profile modules without error

16.4

🔍 No regressions in key functions

Manually test 3-5 core commands (e.g., model, m, h, oc)

Commands produce expected output; no errors on stderr

16.5

🔍 Watchdog timer fires correctly (on the active box)

`systemctl --user list-timers '*watchdog*' --no-pager`

The active box's watchdog unit is active and its last trigger is recent. Check the BOX
first (§14.1): a timer that exists on one box is not evidence for the other, and a box
with no resident CUDA lane has nothing for the CUDA watchdog to watch.

16.6

🔍 Clean environment source test

env -i HOME="$HOME" bash --noprofile --norc -c 'source ~/github-wsl/ubuntu-console/tactical-console.bashrc'

Sourcing in a minimal environment doesn't fail due to missing dependencies

16.7

🔍 BATS test suite passes

bats tests/tactical-console.bats

All BATS tests pass (0 failures). Verify count matches `grep -c '^@test' tests/tactical-console.bats`. Tests cover syntax, shellcheck, structure, constants, function availability, cross-script consistency, and code hygiene (EOF markers, line length, whitespace, carriage returns).

16.8

🔍 Module count matches expectations

ls scripts/[0-9][0-9]-*.sh | wc -l

16 files match the numbered glob — 15 profile modules (01-15) plus the `18-lint.sh` utility — and `scripts/_module-list.sh` lists 16 profile modules (01-15 + 09b-gog). If a module is added or removed, update `scripts/_module-list.sh` (the shared list) and the drift-guard BATS test; `tools/docs-sync-check.sh` derives the count from that list, and README.md must be updated with it.

16.9

🔍 Audit findings logged

Review audit todo list

All findings from this inspection documented with severity, location, and remediation plan. Each measurement names the box it was taken on (`python -m tools.box detect`); a finding without one is a fact about the box that last ran the probe.

16.10

🔍 Both boxes can run the changed path

`.venv/bin/python3 -m tools.box detect`; `tools/ci-boxes.sh`; `.venv/bin/python3 -m pytest -W error tests/test_box_awareness.py -q`

The active profile id and CI arm are printed, the parity suite passes for both declared profiles, and a shared-code change has been run on BOTH boxes (or the hand-back says plainly which box it was not run on). A test that reads the local GPU/arch must declare or skip, never assume.

16.11

🔍 The full gates, not only the new test

`tools/lint.sh`; `.venv/bin/python3 -m pytest -W error -m "not bats" --ignore=tests/e2e -q`; `.venv/bin/python3 tests/e2e/runner.py -q`

A new case passing says nothing about the cross-cutting guards it interacts with. Run the repo's own gates, and report which ran and which did not.

17. New Insights & Standards (2026-09-12)

#

Check

Command

Expected

17.1

🔧 No suppression comments anywhere

`grep -rnE '# *noqa|# *type: *ignore|shellcheck disable=SC' scripts/ bin/ tools/ tests/ tactical-console.bashrc env.sh`

No new suppressions — fix the cause instead. A suppression is only acceptable for genuinely third-party, unpatchable output: one narrowly scoped filter, owned, with a comment naming the emitting package and `file:line` plus the tracking path. Never for our own code.

Re-derived 2026-11-21 with this item's own command: **24 `shellcheck disable=` lines
across 17 files** (every one carrying an inline or immediately preceding explanation;
see §18.6 bullet 11.5), **0 `# noqa` directive lines** (all 7 former E402 `sys.path.insert`
path-bootstrap directives were eliminated on 2026-11-21 by `.venv` `.pth` and
`PYTHONPATH` configuration), and **2 `# type: ignore[arg-type]` directive lines** in
`tests/test_heavy_job_gate.py:328,347` (for passing `_FakeSession` to a
`pytest.Session`-typed helper; all 8 frozen-model/monkeypatch `type: ignore` lines
across `tests/` and `tests/e2e/` were replaced by `setattr`), plus 2 prose comments in
`tests/tactical-console.bats:486` and `tests/unit/16-swallow-audit.bats:68`.  Every remaining
shellcheck line's code is structural rather than noise — SC1090/SC1091 (computed source paths:
the loaders' own module loop, the optional files they source, the tests' run-time
generated copies), SC2016 (single-quoted pwsh payloads that must reach Windows
unexpanded), SC2317/SC2329 (functions referenced only from quoted trap strings;
quoting the trap instead changes when bash expands it, so that fix is not available),
SC2034 (version headers read by people and by `tools/check-module-versions.sh`),
SC2086/SC2154/SC2221/SC2222. Two causes were FIXED rather than suppressed on
2026-09-18: `__bench_cleanup`'s `return $_exit_code` is now quoted (SC2086), and the
bench status line's `$(<file || echo unknown)` — which never ran its fallback, because
bash's `$(<file)` takes no trailing command — became a plain assignment (SC2188). Both
directives are gone and `tools/lint.sh` stays green.

**Control for this count, because a looser grep over-counts.** Several module headers *document* a removed file-wide disable ("relying on a file-wide `disable=SC2154` (removed 2026-09-15)") without carrying one, so an unanchored `grep -rhoE 'disable=SC[0-9]+'` reports 35 where this item's command reports 20. Use the command above, and never write a comment that reproduces the directive text verbatim — it becomes a phantom hit for every grep-based audit, including this one — and never let a prose line *begin* with the word `shellcheck`, because the directive parser reads it as a malformed directive and fails the file (measured 2026-09-18: one such comment cost a full lint cycle with SC1073/SC1072).

17.2

🔧 Both loaders read one shared module list

grep -l '_module-list\.sh' env.sh tactical-console.bashrc; tools/docs-sync-check.sh

Both loaders source `scripts/_module-list.sh` (via `__tac_module_list`), and docs-sync-check exits 0 with the module count derived from that list. Interactive and library shells must expose the same module functions; the profile adds only 13-init's completion/direnv machinery.

17.3

🔧 Loaders never hardcode or glob the module set

! grep -q '_tac_expected_modules=(' tactical-console.bashrc; ! grep -q '\[0-9\]\[0-9\]-\*\.sh' env.sh

No hardcoded array and no module glob in either loader — add modules to `scripts/_module-list.sh` only. A numbered module missing from the list fails the drift-guard BATS test.

17.4

🔧 Never exec inside a shell function

grep -rnE '^[[:space:]]*exec [^0-9{]' scripts/*.sh tactical-console.bashrc

None. `exec` in a function dispatched by the interactive shell replaces (and on exit kills) the user's shell — this was oc-update's bug. Use a plain call and `return $?`. `exec {fd}>file` redirections and standalone wrappers under `bin/` are fine. **Re-derived 2026-10-25: the probe returns 7, and none is the defect.** Three are inside heredocs that GENERATE the pwsh shims (`scripts/14-wsl-extras.sh:48,55,66`), and four are top-level `exec`s in standalone `scripts/` entry points (`autotune-model.sh:239`, `retune-band-chunk.sh:64`, `run-autotune-batch.sh:90`, `spec-decode-bench.sh:57`). Narrow the probe to function bodies before treating a hit as a finding.

17.5

🔧 Health probes match the JSON/HTTP status

grep -rn "grep -q 'ok'" scripts/ bin/

None. A bare `ok` substring also matches "token"/"blocked". Match `"status":"ok"` or use the HTTP status code (llama-watchdog's `health()` returns 0 ok / 1 down / 2 still-loading).

17.6

🔧 A loading (503) server is never struck or restarted

inspect the lanes in bin/llama-watchdog.sh

`health()` returning 2 must skip both the strike increment and the restart — bouncing a unit that is still loading only lengthens the outage (and can trip the start-limit).

17.7

🔧 Anchor every alternative in path-safety regexes

grep -rn '=~ \^/' scripts/

Group and anchor: `=~ ^(/home|/tmp|/dev/shm)`. In an unanchored alternation only the first branch is anchored, so `/etc/tmp` would pass an `rm -rf` guard.

17.8

🔧 Never append a fallback echo to grep -c

grep -rn 'grep -c .*|| echo' scripts/ bin/ tools/

None. `grep -c` already prints 0 on no match; `|| echo 0` yields "0\n0" and breaks the following arithmetic.

17.9

🔍 Registry schema field numbers are contractual

compare column consumers against the header in scripts/11e-llm-model.sh

Consumers use the documented field numbers (tps = 17, mmap_mode = 15, …). Rows whose field count is unexpected are preserved verbatim by `__llm_registry_sync_state`, never silently dropped.

17.10

🔧 The kgraph write path validates before it writes

POST probes against /graph.json

Requires `Content-Type: application/json`; rejects cross-origin Origins and POST preflights; no wildcard CORS on write responses; enforces `MAX_PAYLOAD_SIZE` before reading the body; runs `validate_graph_payload` before `save_to_graph_db`, so no malformed or hostile body can wipe the graph.

17.11

🔧 Generated HTML escapes interpolated data

inspect scripts/kgraph/pr_dashboard.py, call_flow.py, html.py

Every interpolated value passes through `html.escape()`; JSON embedded in a `<script>` element escapes `<`, `>` and `&`, so a `</script>` in a label cannot break out.

17.12

🔍 BATS serialisation lock tolerates contention

inspect tests/conftest.py; hold the lock externally for >2 min, then run one bridge test

The wait is bounded by the BATS file's own timeout (never a fixed 120s cap), and stale detection is PID + process start-time aware so a recycled PID is not mistaken for a live holder. A legitimate holder must produce a wait, not an `ERROR at setup`.

17.13

🔧 Extracted bash helpers document dynamic-scope dependencies

inspect helpers called from functions (e.g. `__cl_step` in 08-maintenance.sh)

A helper that reads or mutates the caller's locals (`yes_mode`, `deep_count`) must say so in its doc block — bash dynamic scope makes it work but leaves it invisible otherwise.

17.14

🔍 Shared fragments use the `_` prefix

ls scripts/_*.sh

`_startup-env.sh` and `_module-list.sh` are skipped by the module globs, the hygiene checks and the docs-sync module count. A new shared fragment must use the prefix.

17.15

🔧 Bench runs abort after 2 consecutive errors

inspect the bench loops (autotune-model.sh, spec-decode benches)

A bench stops after 2 consecutive case *errors* (exception, timeout, empty generation) and diagnoses rather than grinding through the whole set; a merely wrong verdict is data, not a failure.

17.16

🔍 Graph and wiring health

`.venv/bin/python3 -m kgraph update --repo .; .venv/bin/python3 -m kgraph wiring --repo .`

The update completes with a node/edge count, and wiring reports 0 orphans, 0 broken internal imports, 0 unused facades (verified 2026-11-21 after aligning `DEFAULT_ENTRY_DIRS` in `scripts/kgraph/wiring.py` with `pytest.ini`'s `pythonpath`: `scripts`, `tools`, `nas/butler/scripts`, `nas/butler/openclaw/salus-it500`). Note: `weak_wiring` reports test-only helpers (`tests/_paths.py`, `tests/_kgraph_fixtures.py`, `tests/_bats_suites.py`, `tools/vscode-pytest-log/vscode_pytest_log.py`) and `cross_file_call_gaps` reports dynamic/cross-module name collisions across unconnected scripts.

18. Field Notes — the 2026-09-16 pass

Read this before starting the next pass: what the checklist itself got wrong, what
is deliberately not worth fixing, and what was still open when this pass ended.

18.1 Checks corrected as a result

  5.4   the command was a BRE (in which `|` is literal) and could never match
        anything; replaced, and the UI-engine's stdout rendering exempted
  5.8   the literal remedy (`|| exit`) is harmful where the continuation is
        load-bearing; the requirement is now "neither silent nor fatal"
  5.9   scope narrowed to standalone scripts — pipefail in a sourced module leaks
        into the user's interactive shell; `${PIPESTATUS[0]}` is the module idiom
  6.2   the command had a literal newline inside its character class and the item
        had no expected outcome at all; both supplied
  6.3   the command matched `(( ))` arithmetic; `[^(]` makes it discriminating
  7.4   both acceptable guard forms stated, ranked — an availability probe on the
        binary is legitimate, not a lesser substitute

18.2 Findings from that pass — re-derived 2026-09-18 (one was stale, one fixed, one wrong)

- `scripts/spec-decode-bench.sh` HAD no consecutive-error abort (item 17.15) — **FIXED since
    this note was written.** Re-derived 2026-09-18: the bench carries
    `MAX_CONSECUTIVE_ERRORS=2` (line 56), a `--max-consecutive-errors N` flag (line 61) and
    enforcement at line 144, so a curl timeout or an empty generation still scores a zero, but
    the run stops after two in a row instead of grinding through every remaining prompt.
    `autotune-model.sh`'s `CUDA_DEGRADE_CONSECUTIVE_STALLS` remains a *different* signal
    (health-never-ready stalls). Item 17.15 is therefore satisfied, and this entry is the
    worked example of why a pass must re-derive rather than trust its own notes.
- Suppression residue (item 17.1): re-derived 2026-09-18 as **25 directive lines across 14
    files** — this line said 68 across 36 — and zero `# noqa` / `# type: ignore`. Item 17.1
    now carries the per-class breakdown, the two causes fixed on 2026-09-18 (SC2086, SC2188),
    and the control that makes the count reproducible: an unanchored grep reports 35, because
    several module headers *document* a removed file-wide disable without carrying one. The
    SC2154 half of this note is obsolete — those file-wide disables were removed on
    2026-09-15 in favour of each module declaring the globals it consumes. Still true and
    still the reason the loader cannot be linted alone: `tools/lint.sh` lints each
    file as its own entry, so a module's interface looks unused to itself, and `env.sh`'s
    module loop is `source "$_tac_lib_f"`, which shellcheck cannot follow.
- Item 7.4: this line said "only one call site actually detects WSL (`09f-oc-misc.sh:157`)".
    Re-derived 2026-09-18 (line numbers 2026-10-22): there are **three** `/proc/version` greps —
    `09f-oc-misc.sh:172`, `11e-llm-model.sh:1279`, `14-wsl-extras.sh:219` — plus
    `12-dashboard-help.sh:228` reading `$WSL_DISTRO_NAME`. The item's corrected text already
    accepts env-var and `command -v pwsh.exe` probes, so the conclusion ("no call site needs
    changing") stands, but the count in this line was wrong.

18.3 Migration backlog — count it, do not fix it during a correctness pass

  Five items are repo-wide style migrations rather than defects. They were
  deliberately not actioned in the 2026-09-16 pass, because the churn would have
  buried the findings that mattered. Baselines, measured that day:

    6.1   sed/awk/grep on non-comment lines ....................... 230
    6.4   `while read` where `mapfile -t` applies ................... 6
    6.7   single-bracket `[ ]` ..................................... 20
    6.8   `[[ n -gt m ]]` where `(( ))` applies ................... 245
    6.9   `echo "$var" | cmd` where `<<<` applies .................. 78
    8.1.5 if/then/fi compressed onto one line ...................... 48
    8.1.6 for/while/done compressed onto one line ................... 9
    8.1.7 lines carrying both `&&` and `||` ....................... 143
    8.1.8 lines over 120 characters (longest 513) ................. 240
    8.2.2 `readonly` names not in ALL_CAPS ......................... 10
    8.2.4 distinct section-divider forms ........................... 10
    9.1   files carrying an Author / Purpose / Date header ....... 1 / 9 / 14
    9.3   Bash-specific constructs with no explanatory comment:
          `printf -v` 36/0, process substitution 43/2, `mapfile` 13/1,
          indirect `${!` 14/0, `set -a` 2/0  (total/commented)
    9.5   functions with no comment above them ..................... 67
    9.7   non-0/1 exit codes with no explanation ................... 34
    9.8   functions setting a global with no note .................. 30
    10.2  non-comment lines holding a 4+-digit literal ............ 202
    10.5  functions nested deeper than 4 levels .................... 43
    10.7  ad-hoc `echo/printf … >&2` rather than a helper ......... 125
    10.4  functions over 100 lines ................................. 21
    4.2.1 `cmd && success || failure` lines ........................ 41
    4.2.2 lines chaining commands with `;` ........................ 262
    4.2.4 `case` blocks with no `*)` and no comment ............. 9 of 94
    4.2.5 same-line `if …; then` headers (idiomatic, not a defect) 576
    4.2.6 one-line `for/do/done` loops .............................. 8
    4.2.8 nested functions with no dynamic-scope note ............ 18 of 20
    4.3.6 mixedCase `local` names .................................. 20

  RE-DERIVED 2026-09-18 — 6.4, 6.6, 6.8, 6.9, 6.11, 6.13. Four of these six items carried no command
  at all ("Inspect …" stood in the Command cell), and the two that had one were both defective in
  opposite directions: 6.4's missed every `while IFS= read`, 6.9's counted any line with an `echo`
  anywhere before a `|`. That is why successive passes produced different numbers for an unchanged
  tree. Each item now carries a command with controls, and the figures below are that command's
  output at `f7403d24`:

    6.4   75 `while`-`read` sites — 46 whole-line, 29 splitting fields — of which 41 are real
          `mapfile` candidates (the table's 6 was the bare `while read` spelling only). All 41
          were read on 2026-09-18 and none ingests a large input, so the item reads as satisfied
          — see 6.4 for the sizes and the two streaming sites that must not change
    6.6   63 forking-tool calls inside a `do…done` body (was: no command). Read 2026-09-18: none
          is hoistable and 10 were in-loop `basename`s, now converted — see 6.6
    6.8   232 `[[ … ]]` arithmetic comparisons, comments excluded. Read 2026-09-18: no action —
          both forms are builtins that behave identically, so there is nothing to save (see 6.8)
    6.9   89 `echo … | cmd` sites. The item's own command returns 179 and the table's 78 is
          reproducible under no scope of it at either revision — see 6.9 for the breakdown
    6.11  23 `mktemp` sites, comments excluded — 27 for the bare `grep -n mktemp` (was: no command).
          Read 2026-09-18: 21 are structurally not the case (3 are `mktemp -d`, 4 are the atomic
          form §2.3.4 itself asks for, 2 need a durable path, the rest accumulate or are re-read);
          one pair was converted, `normalize-fixture.sh --diff` — see 6.11
    6.13  100 lookup call sites, but only 23 (file, lookup) pairs repeated within one file (was: no
          command). Read 2026-09-18: no action — 20 of the 23 pairs are `command -v`, a builtin
          with no fork to save, and the 3 `nproc` pairs would need a global to save ~8 ms; see 6.13

  §4–§5 DEAD-PROBE SWEEP, 2026-09-18. All 38 items were extracted from the document and their
  Command cells tested against the tracked shell corpus (`*.sh`, `*.bashrc`, `bin/*`, comments
  excluded). The first question is the one §5.4 and §2.3.5 both failed: *can this command run at
  all, and can its control go red?*

    **22 of 38 carry no command** — "Inspect …", "Address each finding" — so they cannot fail;
    that is the item's shape rather than a defect, but it means none of them is evidence either
    (§3.1's rule). The 16 runnable ones include two that are already the canonical gates —
    `bash -n` (4.1.1) and shellcheck (4.1.2), both inside `tools/lint.sh`, which 4.3.3 names
    directly — so **14 were swept**.

    **None errored.** The 2.3.5/6.2/6.3 invalid-regex class does not recur here. Three findings
    came out of reading what they returned:

    * **4.2.1 is non-discriminating.** `grep -nE '&&.*\|\||.*&&[^&]'` returns **844** lines, of
      which **731** match only the second alternative — an ordinary `cmd && cmd2` — because
      `.*&&[^&]` means precisely "contains `&&` not followed by `&`". The item is about *golfed*
      `&&`/`||` branching and §18.3 baselines it at 41, so the probe cannot tell the 41 from the
      844 and that baseline is not reproducible from it. Read the hits as `&&` uses, not defects.
    * **4.2.8 is non-discriminating the same way.** `grep -n 'function.*function\|function.*()'`
      returns **303** lines while **316** lines in the corpus contain `function`: the second
      alternative matches any line with `function` before a later `()` — a plain definition —
      where the item asks about *nested* functions.
    * **4.1.5's single hit is a false positive**, and it is the same line that defeated §6.9's
      probe: `scripts/05-ui-engine.sh:200` is a case-style list of shell builtin *names*
      (`…|echo|enable|help|let|mapfile|…`), where `let` is a name being compared, not a deprecated
      `let` construct. The item's real answer is zero deprecated constructs.

    Two non-zero results are *correct* and are recorded so a later pass does not "fix" them:
    **4.3.11 returns 2** OPENCLAW_ROOT occurrences, which is exactly what the item describes — the
    compatibility alias (`01-constants.sh:56`, carrying an explicit `# DEPRECATION:` comment naming
    OC_ROOT) and the display at `09e-oc-health.sh:727` that labels it deprecated. And 4.2.5, 4.2.6,
    4.2.4, 5.1, 5.2, 5.8, 5.9 and 5.12 are **listers, not deciders**: they enumerate candidate
    lines, while each item's Expected is a judgement the probe cannot make. 4.3.4 is hybrid
    (`grep … then search usages`) and was not run as a single command.

  ACTIONED, not backlogged — 4.3.4's dead code. `__llm_median_from_list` and
  `__llm_stddev_from_list` had no caller anywhere in the tree and neither is in
  11b's `@exports`; only a tautological existence assertion kept them alive. Both
  were removed, with that assertion, on 2026-09-16. The pass named only the stddev
  one — its median sibling had the same problem and the same single reference.

  The §8–§10 figures come from that pass's own parsers and it flagged 8.2.3, 9.5,
  9.6, 9.8, 10.1, 10.4 and 10.5 as approximations; treat them as a starting count,
  not a verdict. The §3–§4 figures are direct counts (grep/parse), except 4.2.4,
  which that pass read a block at a time.

  RE-DERIVED 2026-09-21 — 4.2.4, 8.2.2, 4.2.1, after the "do not fix it during a
  correctness pass" instruction above was lifted for these three. All three come back
  as no-action, and in each case the table's own figure is wrong:

    4.2.4   10 case blocks have no `*)` arm, not 9 — counted after applying the item's
            own criterion, under which a comment explaining the absence satisfies it
            (run-tests.sh:263 carries one). The first probe got this wrong twice: it
            missed that comment, and separately credited `Platform*`-style globs as
            defaults. All 10 are deliberate filters or early-returns — an interpreter
            allow-list (bin/gpu-busy.sh:203), a case-style name reject list
            (05-ui-engine.sh:194), an `--json/--wait` parser (gpu-busy.sh:316), two
            offset tables (docs-sync-check.sh:72,100), a `*.bats` dispatch
            (tools/lint.sh:300), two skip-lists (gpu-busy.sh:132, run-tests.sh:304)
            and a status counter (run-tests.sh:241) — and each already carries an
            explanatory comment immediately above, so a `*)` arm would be a no-op or
            a behaviour change. No action. Note the item's probe (`grep -A5 'case.*in'`)
            cannot answer its own question: it never looks for `*`.
    8.2.2   19 `readonly` names are not ALL_CAPS, not 10, and they are two populations.
            Ten are the `C_*` design tokens (03-design-tokens.sh:22-31) — a documented,
            repo-wide API with 2,649 references and a README note about its `readonly`
            collision guard — so renaming them is a 2,649-site breaking change for no
            benefit. The other nine are private constants that *are* ALL_CAPS apart from
            a leading `_` (`_COMMIT_MAX_TOKENS`, `_MODEL_SIZE_LARGE`). No action.
    4.2.1   112 lines carry both `&&` and `||`, against this table's 41. Read rather
            than counted: the corpus already uses the braced-group form
            (`echo … > "$t" && { mv "$t" "$f" || rm -f "$t"; }`) which keeps the `||`
            from firing when the middle command fails — the fragile `a && b || c` shape
            this item exists to catch is not what is there. No action.

  The four figures this block corrects (9→10, 10→19, 41→112, and 6.4/6.8/6.13 above)
  are themselves the argument for the order these items should be taken in: re-derive
  one at a time with a probe that has a control that can go red, then read what it
  returns, then decide — exactly as the 2026-09-18 block had to do.

  THE RATCHET (2026-09-21). This section's own closing note says these numbers belong in a
  guard rather than a to-do list, so one now exists: `tools/count-ratchet.sh` with
  `tools/ratchet-baseline.tsv`, invoked from `tools/lint.sh` and therefore enforced by CI's
  lint job on the committed tree. A count that FALLS is reported so the baseline can follow
  it; a count that RISES fails the build naming the item, both numbers and the two
  legitimate resolutions. `--selftest` exercises every counter against a fixture whose
  expected value is written down — a counter nobody can make go red is not evidence (§3.1).

  The counters are deliberately simple, stable patterns over the tracked shell corpus
  (`*.sh`, `*.bashrc`, `bin/*`, comment-only lines excluded): comparable across revisions,
  not a semantic measurement of quality. **Do not quote the figures from this paragraph:
  read `tools/count-ratchet.sh --list` (or `tools/ratchet-baseline.tsv`) at the revision
  you are auditing.** At 2026-10-25 the ten rows were 4.2.4 20, 4.2.6 9, 4.3.6 31,
  6.7 107, 8.1.8 293, 9.5 119, 9.7 80, 10.4 52, 10.7 222, 10.8 0; the figures that used
  to stand here (4.2.4 10 … 10.7 156) were 2026-09-21 values and had drifted.

  Three of the ten items first counted are deliberately NOT ratcheted — 4.2.1 (`&&` with
  `||`), 4.2.5 (`if …; then` one-liners) and 8.2.2 (`readonly` not ALL_CAPS) — because
  their populations ARE the house style: the safe braced `X && { a || b; }` form, this
  table's own 634 sites it calls "idiomatic, not a defect", and the documented `C_*`
  design-token API. A ratchet on those fails on ordinary new code rather than on drift
  worth stopping, and the guard's first CI run demonstrated exactly that: the tool file
  itself carries four of those patterns, so adding it raised four counts at once.

  That run also exposed the baseline's one trap, now stated in the tool's own header: the
  corpus is `git ls-files`, so a baseline taken while the new file is still UNTRACKED is
  computed over a smaller corpus than CI's, and the first `--check` in CI fails. Baseline
  after committing.

  One correction to the block above, which stands even though 4.2.1 is no longer ratcheted:
  it re-derived to 142 against the 112 recorded there. The 112 came from
  `git grep … | grep -v ':\s*#'`, whose comment filter also discarded lines carrying an
  INLINE comment — a `#` preceded by a space anywhere in the line — so it under-counted.
  The counter's rule (drop comment-only lines, keep inline ones) is the recorded one.

  THE TWO STANDARDS DECISIONS ARE MADE (2026-09-21), and in both cases the ITEM is
  withdrawn rather than the code migrated: the item's expectation is the minority or the
  unused idiom, so a migration would be churn without a beneficiary.

    * 8.2.1 — withdrawn. It asks for `name() {`; the repo is 302 `function name` to 126
      `name()` (re-derived 2026-09-21 — the note here said 301/84, and the second figure
      has moved), and no file mixes the two. The majority style is the house style.
    * 4.3.8 — withdrawn. It asks counters to use `declare -i`; the repo uses ZERO anywhere
      and writes `local x=0; (( x++ ))` throughout, which is a builtin either way.

  DISPOSITION OF EVERY REMAINING ITEM (2026-09-21). Nothing is left ownerless. Of the
  table's 27: nine ratcheted, three withdrawn, fifteen closed with a reason. The 2026-09-18
  set (6.6, 6.11, 6.13) was closed then, and both standards decisions above are withdrawn.

    RATCHETED (9) — baselines as listed above; growth is now a build failure:
      4.2.4, 4.2.6, 4.3.6, 6.7, 8.1.8, 9.5, 9.7, 10.4, 10.7
      10.8 joined on 2026-10-14 (9981662e, baseline 0), so TEN are ratcheted at HEAD;
      `tools/ratchet-baseline.tsv` carries their current counts.

    WITHDRAWN (3 of the table's, 5 in total) — the expectation contradicts a deliberate
    convention:
      4.2.1  the population is the SAFE braced `X && { a || b; }` form
      4.2.5  this table's own 576 sites, which it calls "idiomatic, not a defect"
      8.2.2  the population is the documented `C_*` design-token API (2,649 references)
      8.2.1, 4.3.8   the two standards decisions, above

    CLOSED (15) — counted, read, no action:
      6.1    no counter: the figure tracks how much text work the repo does, so any new
             script that greps raises it — a ratchet would fail on ordinary code
      6.4, 6.8, 6.9   closed 2026-09-18, see the block above
      8.1.5  the same population as 4.2.5 — one pattern, one disposition
      8.1.6  the same population as the ratcheted 4.2.6 — not counted twice
      8.1.7  the same population as the withdrawn 4.2.1 — likewise
      8.2.4  the three divider tiers are deliberate (module `───`, section `═══`, item
             `---`); requiring one format would flatten a scheme that encodes level
      9.1    git supersedes Author/Date, and the header contract this repo enforces is
             Module Version + AI INSTRUCTION (Module Integrity)
      9.3    the constructs are idiomatic; a comment per use is the noise the comment rule
             forbids
      9.8    the fact is documented once per module in its `@exports` header, which owns it
      10.2   the literals are domain constants (ctx sizes, thread caps, byte multiples);
             01-constants.sh names the ones that matter
      10.5   the nested-function idiom is deliberate (`__bench_cleanup` lives inside its
             owner until a trap calls it); a depth metric needs a real parser, and nobody
             has asked to act on the number
      4.2.2  `a; b` on one line is used idiomatically (guard-then-act) in the repo's own
             hot paths
      4.2.8  same deliberate nesting as 10.5; the notes that matter exist where the
             handlers are traps, and the 2026-09-21 trap work documented them

  This section belongs in a ratchet — a guard that fails when the count RISES — not in a
  per-pass to-do list. A number with no owner and no enforcement only grows; the ten
  above have an owner, and the closed ones have a reason instead.

18.4 Checks this pass added

- 1.13 — host shell integrity. `/usr/bin/bash` may not be the packaged bash.
- 7.1 — a machine-specific absolute interpreter path in a tracked file now needs a
    stated reason; `#!/usr/bin/env bash` is the default. The two benches carrying
    `#!/home/linuxbrew/.linuxbrew/bin/bash` were switched on 2026-09-16: nothing in
    them needs more than 5.2, and every caller runs `bash <script>`, so the shebang
    was never read in the first place.

18.5 The host shell substitution, made deliberate (2026-09-16)

Found by this pass and fixed the same day. `/usr/bin/bash` and `/bin/bash` were
symlinks to Homebrew's bash 5.3.9 while dpkg still owned `bash 5.2.21-2ubuntu4`, and
`dpkg --verify bash` reported the packaged file as MODIFIED. The arrangement worked,
but nothing announced it: any `apt upgrade bash` would have restored the packaged
binary and changed the interpreter under the console, its hooks, kgraph and the
benches — a 5.3.9 → 5.2.21 change the console tolerates, which is exactly why nobody
would have noticed it happening.

Wayne chose to keep Homebrew bash as the system shell and make it durable, so it is
now a registered dpkg diversion (`of /usr/bin/bash to /usr/bin/bash.distrib`), which
is the mechanism dpkg provides for deliberately replacing a packaged file. Verified
by reinstalling the package twice: the symlink survives and the diversion keeps the
packaged binary available as a real, runnable fallback.

The one genuine cost, recorded here because dpkg warns about exactly this: apt's bash
security updates now land in `/usr/bin/bash.distrib` and are NOT in effect — the box
runs Homebrew's newer bash instead. That is a deliberate trade, and 1.13 is the check
that keeps it from becoming silent: it fails if the symlink dangles or if `.distrib`
becomes newer than the running interpreter. Revert is one command, recorded in 1.13.
If a second machine ever needs this, the three commands belong in `install.sh`
alongside its other host steps rather than in a runbook.

18.6 §11–§12: items whose expectation does not match the product

Two items were simply corrected in the document on 2026-09-16 (11.1 and 11.9 — see
their text for the CI flag drift and the stale pass-count). The rest below were
DECISIONS, because the honest options are "build the missing thing" or "change what
the checklist asks", and neither is a doc edit. Each has its measured evidence.

RE-CHECKED 2026-09-16 (late): most of this list had already been settled IN ITS ITEM
while the summary below kept describing it as open. Only ONE entry is still real work —
11.5, the suppression migration. The others are kept here with what actually happened,
because a stale summary reads exactly like an open decision.

CLOSED 2026-11-20: 11.5 has since been done and re-measured (24 sites, every one
reasoned — see its bullet at the end of this section), so **no entry in this list is
real work any more**.

- 12.2.3 — SETTLED as a design choice (item updated 2026-09-16), with one
    correction: the FLAGS DO EXIST in this build — `-cmoe/--cpu-moe`,
    `-ncmoe/--n-cpu-moe` and `-ot/--override-tensor` are all in `llama-server --help`
    (verified 2026-09-16). What is true is that the repo passes none of them and
    handles MoE by LAYER COUNT instead. "No flag exists" was wrong; "no flag is
    passed, deliberately" is the claim the item defends.
- 12.2.7 — CORRECTED, not decided: the flag the item named (`--reasoning-budget`)
    does not exist in this build, and ``--reasoning off`` IS passed — in the systemd
    units, which that pass's grep did not cover. See the item. No measurement is
    outstanding here.
- 12.2.10 — SETTLED as deliberate (item updated 2026-09-16). `--cont-batching` is
    never passed and is not wanted: the build's `-cb` default IS "enabled", but
    `--parallel` is pinned to 1, so there is one slot and batching has nothing to
    batch. Raising `--parallel` would divide the served window (`ctx/N`) unless
    `--kv-unified-per-slot` sets it explicitly.
- 12.3.3 — WITHDRAWN in the item itself: no measured baseline for slot saturation
    exists on this box, and saturation is already judged by TPS collapse plus the
    health status code. Adding the parse would create a signal nobody can calibrate.
- 12.4.1 — DONE (8c4216ff), and this bullet was stale in BOTH directions. The check
    landed in `11e-llm-model.sh` ("Readability, not just existence … the last gate
    before launch") while an earlier pass recorded it as open, and the pass that
    re-checked this list then repeated it as open WITHOUT READING THE CODE — which is
    precisely the failure this section exists to catch. What it did not have is a test;
    that gap is closed in `tests/tactical-console-fast.bats`.
- 11.7 — RESOLVED 2026-09-16 (c16bec50): `tests/tactical-console-fast.bats` now
    sources the loader under `env -i` and asserts the half with teeth — `env.sh`
    defines the interface. The item records why "it exits 0" alone was a green that
    could not go red.
- 11.14 — RESOLVED 2026-09-16 (49507347): the three copies are one. The config
    absorbed `models.py`'s divergent keys plus `stopwords`; `constants.py` owns the
    loader and the three modules import it. See the item.
- 11.6 — ADDRESSED 2026-09-16: the two kgraph hooks now prefer this repo's OWN
    `kgraph` through `.venv/bin/python3` and warn loudly when they fall back to the
    PATH install, so the silent no-op under a system Python is gone (verified in
    `tools/hooks/post-commit` and `post-merge`). Remaining nit: neither sets
    `set -uo pipefail`. NOTE: this bullet's subject does not match §11.6's own text,
    which is about the CI-on-commit hook — the numbering needs checking.
- 12.2.8 — FIXED in docs/llm.md, which now records the measured split rather than a
    fixed pair: "There is NO fixed GPU/CPU pair — measured across the 27 live rows on
    2026-09-16: 1024 ×14, 512 ×7, 2048 ×6", and that the old "4096 (GPU)" figure was
    a stale copy of the bench's candidate ladder.

  11.5 — CLOSED 2026-11-20. It was the last item this section still called open, and a
  re-measurement shows the migration finished underneath it: **24** `# shellcheck
  disable=` sites remain at `27a6b32c` (down from 46 on 2026-09-16), and **every one
  carries its reason** — 18 inline after the directive, 6 on the line immediately
  above — which is the item's own "inline comment explaining why, same or previous
  line". No blanket file-level disable covers unrelated issues: the two file-level
  lines that remain (`env.sh:2`, `tactical-console.bats:13` /
  `-fast.bats:14`) name their exact codes and state why the code must be muted. The
  item's opening claims are therefore stale in both directions (46 → 24 sites; 41
  undocumented → 0). A ratchet on the count would need a baseline that a legitimate
  new suppression has to justify, which is what the per-line reason already does;
  §18.3's RATCHETED set is left unchanged for that reason.
  The 2026-09-16 text it replaces recorded the migration as still open: *"46
  `# shellcheck disable=` lines exist (16 shell, 30 `.bats`; recounted 2026-09-16 —
  the shell count has fallen from 20 as file-wide disables were removed) and 41 of the
  46 end the line stating no reason — the 30 `.bats` ones are all bare
  `disable=SC1090`. Fix the cause where a fix exists (a `# shellcheck source=`
  directive resolves SC1090 rather than muting it), remove what the module graph made
  unnecessary, and see §18.3: this belongs in a RATCHET that fails when the count
  rises, not in a per-pass to-do list."* That work has since been done; the
  directive/ratchet question is answered by the per-line-reason requirement above.

18.7 Field Notes — the 2026-10-25 pass

Re-derived at `478c1ccc` (before the pass's own fixes) and landed as four code commits
plus this document revision:

- `89e23ffa` — duplicate `# Module Version:` lines in `08-maintenance.sh` and
  `12-dashboard-help.sh` inflated `TACTICAL_PROFILE_VERSION` from 411 to 538; the
  loader sums EVERY match. Fixed at source, both modules bumped. Final banner 10.414
  after the later commits.
- `1ffe2207` — 28 `# noqa` / `# type: ignore` directives had accumulated since
  2026-09-18. 19 became `setattr`, one `F401` became `importlib.import_module`, and
  the 7 E402 bootstrap imports now state their reason. 8 directives remain, all
  reasoned.
- `438c59b5` — five tracked shell files lacked the end-of-file sentinel; the hygiene
  tests' globs could not see them. Sentinels added, globs widened to `scripts/*.sh`
  and `tools/qwen-hooks/*.sh`.
- `7d12dd14` — two files mixed `function name()` with bare `name()`; normalised to
  each file's majority style.

Two probes were found dead in this pass and are now fixed: §2.2.4 and §2.3.2 both used
a BRE in which `|` is literal, so neither could ever match. §9.9's `XXX` matched every
`mktemp …XXXXXX` template (148 false hits). That is the same class §5.4/§6.2/§6.3
recorded, and the control rule still applies: a zero from a probe that cannot match is
not evidence.

One genuine finding is left open rather than carded silently: §6.2's third hit, the
`cat … | awk` at `scripts/cache-ram-probe-watch.sh:118`, is a real UUOC. It is recorded
in §6.2 with its replacement and was deliberately not folded into this document commit.

18.8 Field Notes — the 2026-11-21 pass

Re-derived against `docs/inspection.md` and the 2026-11-11 audit record (since removed
from the tree; it remains readable at `git show df5fb8aa:docs/inspection-audit-2026-11-11.md`):

- **§1.6 & §1.11 (`tools/hooks/` shellcheck & EOF sentinels)**: Added `# shellcheck shell=bash` and `# end of file` to `tools/hooks/_kgraph-auto-rebuild`, and `# end of file` to `tools/hooks/pre-push` (preserving its `GATE_TOTAL=2` structure).
- **§8.2.1 (per-file function-declaration consistency)**: Normalised `scripts/01-constants.sh` (Module Version 60), `scripts/11b-llm-autotune.sh` (Module Version 49), and `scripts/11d-llm-gpu.sh` (Module Version 58) so 100% of functions in each use `function name() {`. Normalised `tests/tactical-console.bats` (VERSION 1.8), `tests/unit/{01-refresh-keys,17-startup-notice-hold,22-contracts-state,25-claimed-success-witness}.bats`, and `tests/integration/{01-maintenance,05-refresh-keys}.bats` so 100% of shell helpers in each use `name() {`. Zero files in the repo now mix the two forms.
- **§11.8, §11.12 & §11.13 (Python ruff, `BLE001`/`S110`, `.venv` & `sys.path` hygiene)**: Eliminated all `sys.path.insert` / `sys.path.append` hacks across `tools/` and `scripts/` (removing all 7 `# noqa: E402` directives), narrowed all remaining blind `except Exception` handlers across `tools/` and `scripts/` to specific exception tuples (`.venv/bin/python3 -m ruff check --select BLE001,S110,S112 tools/ scripts/ bin/` now passes with 0 violations), and fixed the hardcoded `#!/opt/bin/python3` shebang in `nas/butler/scripts/mi-scale-subscriber.py`.
- **§11.10 (Pydantic v2 runtime wiring)**: Wired previously disconnected Pydantic v2 models (`ChatCompletionRequest`, `ChatCompletionResponse`, `UsageInfo`, `ProjectedGraph`, `LifeIndexRecord`, `JsonRpcRequest`, `JsonRpcResponse`, `JsonRpcError`, `WorkloadSpec`, `ManifestWorkloadSpec`, `WorkloadResultRow`) directly into their runtime validation boundaries, and consolidated atomic file persistence on `tools.fsutil.atomic_write_text`.
- **§17.1 (suppression directive reduction)**: Replaced 8 `# type: ignore` attribute mutations in `tests/` and `tests/e2e/` with `setattr(...)`, leaving 0 `# noqa` lines and only 2 `# type: ignore[arg-type]` lines (`tests/test_heavy_job_gate.py:328,347`) across the repository.
- **§17.2 & §17.16 (docs-sync & kgraph wiring)**: Updated `scripts/kgraph/wiring.py` (`DEFAULT_ENTRY_DIRS`) to support multi-segment `pythonpath` roots (`scripts`, `tools`, `nas/butler/scripts`, `nas/butler/openclaw/salus-it500`), eliminating the 3 false-positive orphans and 1 false-positive unused facade (`nas/butler/scripts/lib/__init__.py`). Re-synced `README.md` test counts via `tools/docs-sync-check.sh --fix`.

18.9 Field Notes — the 2026-11-28 end-of-project pass

Box: **`asus-n1n-rtx-spark`** (`.venv/bin/python3 -m tools.box detect`), aarch64, one
128 GiB unified-memory GPU. HEAD `df5fb8aa`. The repo's own gates were the instrument;
every count below was re-derived on this tree.

- **NEW §14 (Box Awareness) and the edits it forced.** Added eleven items covering profile
  resolution, the two device sets, VRAM/thread/batch shape, per-box CUDA arch, lane
  declarations, box-local measurements and two-box validation. Scope now names
  `tools/box/**`, `tools/host-profile.sh`, `config/hosts.d/*.conf`,
  `tests/test_box_awareness.py` and the two gitignored measurement files; §12.1.2
  (AVX is x86_64-only), §12.2.4 (999 vs 24 layers), §16.5 (watchdog on the active box)
  and §16.9–16.11 were corrected to match. **Known gap, recorded not hidden:** six
  uncommented box literals remain (`LLM_SERVICE_PORT`'s 18081 fallback in four files and
  `CHAT_PORT:=18087` in `bin/llm-rebuild-monthly.sh`); §14.2 names each one.
- **CI was red at HEAD, and both causes are fixed.** `Python Lint & Tests` failed on four
  mypy errors (`scripts/kgraph/diff_report.py:106,113` reused `n` as `int` then `str`;
  `scripts/kgraph/analysis.py:323` and `:355` read an optional node). `Behavioral BATS
  (ARM64)` failed four cases: three sqlite3 cases in `tests/unit/09c-purge-scope.bats`
  lacked the `command -v sqlite3 || skip` guard every sibling case has, and test 164 in
  `tests/unit/10-clean-orphans.bats` waited for `/proc` to be READABLE (the forked bash's
  cmdline is readable before `exec -a /init` lands) and raced on the loaded runner. Both
  fixed and the two suites pass locally.
- **§13.4.3 recurred; normalised and the guard widened.** `11d-llm-gpu.sh` carried 2
  `# Module Version:` markers, `11e-llm-model.sh` 5, `autotune-model.sh` 13. Versions
  bumped (63 / 151 / 169). `tests/unit/11-module-versions.bats` now sweeps every
  `scripts/*.sh` with a marker, not only the canonical 16.
- **§1.11 coverage gap closed.** Four shipped shell files had no `# end of file`
  (`.agents/hooks/agent-quality-gate.sh`, `bin/heavy-job`, `bin/llm-pull`,
  `bin/markdownlint`); `tests/tactical-console.bats` now checks extensionless `bin/`
  entries whose shebang is bash/sh, so the former `bin/*.sh` blind spot cannot reopen.
  `tests/*.bats` (80 files) remain outside the item's stated scope, as §1.11 records.
- **§5.2 one real gap fixed.** `bin/llm-rebuild-monthly.sh`'s two loopback health curls
  carried no timeout; they now carry `--connect-timeout 2 -m 5` (Module Version 2).
- **§18.3 stale record fixed.** `tools/contracts-swallows-baseline.tsv` still carried
  `scripts/09c-oc-core.sh 8` after that file reached zero unclassified swallows (the gate
  printed `STALE`). Row removed; header re-measured to 781 sites / 40 files.
- **Retired graph tool removed.** Its cache directory, the stale `GRAPH_REPORT.md`, the
  `.gitignore` block, the `.gitleaks.toml` allowlist entry, four `*-mcp-*` drop-in
  declarations in `systemd/cpu-affinity-0-7.conf`, the two
  `71-systemd-dropin-install.bats` assertions and every source/docstring mention were
  removed. The retired drop-in symlinks in `~/.config/systemd/user/*-mcp-*.service.d/`
  were deleted too. kgraph is the graph.
- **kgraph: a class constructor is now a call.** `Foo(...)` created
  `ast_call:python:Foo` with no edge to `ast_class:python:Foo`, so every instantiated
  class read as isolated and its call as unresolved. `_link_call_defs` now resolves to
  the class when no function of that name exists; `unresolved_calls` accepts a class as
  a known target. Rebuilt graph: **9,636 nodes / 39,876 edges**, isolated symbols
  **826 → 812** (zero classes; the residual 7 classes are TypedDicts used only as
  annotations and two HTTP handler classes used as values), unresolved calls
  **802 → 688**. Two regression tests pin the class path and function precedence.
- **Stale audit record removed.** `docs/inspection-audit-2026-11-11.md` was a point-in-time
  record at superseded commits; its two references now cite the git object
  (`git show df5fb8aa:docs/...`) instead of a path that no longer exists.
- **Measured, holding:** `gitleaks git` (2,394 commits, 115.9 MB) found no leaks; 0 BOM,
  0 CR, 0 missing final newlines, 0 `set -x`, 0 absolute-interpreter shebangs, 0
  trailing whitespace, 0 tab indentation, 4 TODO-shaped strings all inside data/config
  (no shipped TODO tag), no `chmod 777` code site (one regex literal in the post-edit
  hook), and the one unscoped `pkill` is `-P "$GATE_PID"` (its own children).
- **Gates run:** `ruff` PASS (all checks); `mypy` PASS (159 files); `check-contracts.sh`
  PASS; `count-ratchet.sh` PASS (10 counters); `check-repo-boundaries.sh` PASS;
  `check-module-versions.sh` PASS; `docs-sync-check.sh` PASS after `--fix`;
  `pytest -W error -m "not bats"` PASS (1,048 tests, 27 subtests); e2e PASS (333);
  the two edited BATS suites and the hygiene/module-version cases PASS. **Not run in
  this pass:** the full 252-item sweep (§5.4/5.11/6.x/8.1.1/10.x remain sampled or
  reported, not re-derived) and the full 402-test BATS suite. `tools/lint.sh` passes
  every gate except the CI verdict, which is red on remote `df5fb8aa` until this
  change-set is pushed and CI re-runs.

18.10 Field Notes — the six graph anomalies, addressed (2026-11-28, later)

The first end-of-project pass measured six structural anomalies on the new graph and
left them as recommendations. This pass fixes them. The dead-code bar is unchanged:
`tools/kgraph_deadcode_audit.py --check tools/kgraph-deadcode-sample.tsv` reads
**197/200, 0 false-unused, PASS**.

1. **Name-only ids merged symbols.** `ast_func:<lang>:<name>` carried no file, so
   `setup` was ONE node with 121 definitions, `teardown` 64, `main` 46 (`warn` 22), and
   211 function nodes and 21 class nodes collided. Ids now carry the file
   (`ast_func:<lang>:<file-slug>::<name>`), and CALL nodes do too for any name the repo
   defines, so a call resolves against its own file's definition first. After: **0
   collisions**; a call in `tests/unit/a.bats` no longer credits `setup` in 120 others.
   A method/attribute call links only to a same-file definition or a UNIQUE name, and a
   shell/Python builtin is never linked to another file's override — the rules that stop
   `obj.get()` and `cd` from collecting hundreds of false callers.
2. **God nodes were unresolved call names.** `get` 459, `main` 329, `len`, `join`,
   `str`, `printf`, `dirname`. The table now ranks **production modules** over a
   projected call graph (test files excluded, degree ≥ 2, per-component eigenvector
   scaled by component share). After: `scripts/kgraph/__init__.py`,
   `scripts/11e-llm-model.sh`, `tools/vscode-companion-state/…trim.py`, …
3. **Communities collapsed.** Top 3 of 121 held 7,694 of 9,636 nodes (80%). Detection now
   runs over the function/class/file projection with calls projected through call nodes,
   so an unresolved call hub is not a bridge. After: **30 communities**, top 3 hold
   **26.7%**.
4. **Coverage was a 83.6% lower bound.** The 326 uncovered concentrated in dispatch.
   Coverage now seeds from a test file's direct calls, module-level calls and `registers`
   edges in a test-imported file, and a covered function makes its file import-reachable.
   After: **94.7% (2,053/2,168)**, 115 remaining, still reported as a lower bound.
5. **TypedDicts and value-passed classes read isolated.** Classes now join the
   known-name set, and a bare identifier is recorded as a reference unless it is an
   attribute's OBJECT or a bound target. After: **0 isolated classes**; the only
   isolated callable is `redirect_request`, a `urllib` override the stdlib invokes (known
   residual — keep).
6. **The headline counted docstrings.** 803 of the 812 "defined but never referenced"
   symbols were documentation. `format_report` now prints callable symbols and
   documentation-only separately (`--deadcode-all` lists the docstrings). After:
   **1 callable, 808 documentation-only** — the same tree, read at the right scale.

Costs, stated: the graph grew to **15,497 nodes / 50,097 edges** (from 9,636 / 39,876)
because call nodes are per-file for known names and type-annotation references are
recorded; unresolved call sites rose to **1,427** (from 688) because a method name with
no type information is now honestly unresolved instead of falsely linked. `recall_by_depth`
stays as the sample's known-dead control; it is no longer in the isolated list because it
has an outgoing call (degree 2), which is the analysis's degree rule, not a change of
verdict — the sample still certifies it as unused.

18.11 Field Notes — working the uncovered set (2026-11-28, later still)

Coverage **2,095 / 2,169 (96.6%)**, uncovered **74** (from 115). **Zero isolated
callables**: the isolated list is 810 docstrings and nothing else.

- **What closed the gap.** A test importing the Salus tool registry (17 functions, the
  module-level table is the registration), the VS Code Testing recorder imported with its
  pure helpers exercised (13), the box quant helpers and `list_profiles` (3), `fsutil`'s
  byte writer (1), `llm_client.stream_chat` (1), `check_ci_status.as_line` (1), the WSL2
  GPU-process probe (1), the scheduler's `cancel_task`/`cleanup_old_tasks` (2), and the
  outcome log's JSON/text adapter (1). `pytest.ini` gained the two module roots rather
  than a `sys.path` hack.
- **A REAL defect the probe test found.** `discover_wsl2_gpu_processes` applied its
  `executable_filter` to the `/proc` fallback only; the nvidia-smi PIDs were added
  unfiltered, so a caller asking for `llama-server` received EVERY GPU process (measured:
  a python bench row returned for a filter that matched nothing on the box). Fixed in
  `prober.py` v2 — one predicate serves both paths — and the test asserts a filter no
  process can match returns `[]`.
- **`redirect_request` is no longer a wiring gap.** urllib dispatches handler overrides
  by protocol, so `redirect_request` / `http_error_*` are runtime-name registrations like
  `pytest_*` and `do_POST`. It is still not "covered" (no test imports that NAS script),
  which is the honest split between wiring and coverage.
- **`recall_by_depth` now says what it is**: a docstring names it the certification
  sample's hand-verified known-dead control, so a future tidy pass does not delete a true
  positive.
- **What is left, and why:**
  - **69 bash functions in 26 scripts** that a test or hook runs as a PROCESS
    (`bash tools/qwen-hooks/post-edit-check.sh`). The call graph sees `bash`, not the
    script's functions. The structural fix is a `runs_script` edge from the invoker to
    the script's own module-level call chain — not a blanket per-file credit, which would
    mark a dead helper covered because its sibling ran.
  - **`wait_and_execute`** (async plus subprocess), **`_get_bearer_token`** and
    **`_get_fresh_otp`** (live Okta OAuth), **`to_dict`** in `scripts/kgraph/models.py`
    (a method name also defined in `salus_scheduler.py`, so receiver type is needed), and
    **`recall_by_depth`** (the control).
- **Unresolved calls: 1,429 — 698 method, 25 attribute, 706 bare.** The report now prints
  that split, because a method name with no receiver type is a different fact from a
  missing function, and one number for both was the misreading this pass set out to end.

18.12 Field Notes — the `runs_script` edge (2026-11-28, later still)

Coverage **2,132 / 2,172 (98.2%)**, uncovered **40** (from 74; bash 69 → 35). The
graph carries **265 `runs_script` edges**.

- **What the edge is.** A bash command that executes a repo script — `bash tools/x.sh`,
  `source scripts/lib.sh`, `./bin/x`, `exec "$REPO_ROOT/bin/x"`, or a file variable
  (`HOOK="$REPO_ROOT/tools/x.sh"` then `"$HOOK"`) — emits `runs_script` from the
  invoking file to the script's file node. Coverage then treats the target's module
  level as executed, so its `main` and everything `main` calls is reached.
- **What it does NOT do.** It never credits every function in the script. A helper no
  executed path calls stays uncovered, and the unit case asserts exactly that:
  `main` and `helper` covered, `dead` uncovered.
- **The BATS syntax gap.** tree-sitter-bash parses `@test "name" { ... }` as ONE
  command whose arguments are the whole body, so the pass resolves every path-like
  argument of `@test`. A path in a `printf` string can therefore add a tolerated
  false-used edge; it cannot make a dead helper reachable.
- **Result.** `memory-markdownlint.sh` (11 functions) and `bench-spec-ab.sh` (10) moved
  to covered through their suites' `HOOK=` / `SCRIPT=` variables.
- **Remaining 40.** **35 bash functions in 18 scripts that NO test executes**
  (`post-edit-check.sh` 8, `gpu-passthrough-check.sh` 6, `13-init.sh` 3,
  `retune-band-chunk.sh` 3, …) — the honest limit of a test-reachability metric, not a
  missing edge. Plus the same 5 Python: `wait_and_execute` (async + subprocess),
  `_get_bearer_token` / `_get_fresh_otp` (live OAuth), `to_dict` (receiver type), and
  `recall_by_depth` (the control).

18.13 Field Notes — receiver-type inference (2026-11-28, last)

Coverage **2,143 / 2,179 (98.3%)**, uncovered **36** = 35 bash + the
`recall_by_depth` control. **Python uncovered: 1** (from 5).

- **What is inferred.** A parameter annotation (`x: Foo`), an annotated local
  (`x: Foo = …`), a constructor (`x = Foo()`), and `self.attr = Foo()` /
  `self.attr: Foo` (class-wide). A method/attribute call then resolves to the
  receiver class's OWN member, and the class's bases are followed via `inherits`
  edges — so `SourceLineage.bound_sources` is reached through `GraphNode` and
  `GraphEdge`, which no name-based pass could do.
- **Effect.** 709 typed call nodes, **292 resolved** to a repository member.
  `Graph.to_dict()` now resolves to `scripts/kgraph/models.py`, not to
  `salus_scheduler.to_dict`; `bound_sources` moved from uncovered to covered.
- **The unresolved count rose 1,429 → 1,835** (method 702 → 1,082). That is the
  precision effect: a typed call to a Pydantic, stdlib or externally-inherited
  method has NO repository definition, so it is reported unresolved instead of
  being guessed onto a same-named function. It is a measure of the dispatch
  surface, not of broken code.
- **Two sample truths corrected, and that is a finding.** `ServingParameters.max_ctx_size`
  and `.default_ctx_size` were marked "used" because the e2e suite's OWN class
  defines the same property names; the typed pass attributes those reads to that
  class, so the production properties have **no in-repo caller**. They are public
  API; leaving them is a deliberate choice, not a missed deletion.
- **The last Python gap is the control.** `wait_and_execute`, `_get_fresh_otp` and
  `_get_bearer_token` gained tests. The OAuth pair are called by name from a test
  that loads the hyphen-named script by path, which is enough for coverage (the
  names are unique) even though kGraph cannot record an import edge for a file it
  cannot name as a module.
- **Remaining 35 bash** functions belong to 17 scripts no test executes
  (`post-edit-check` 8, `gpu-passthrough-check` 6, …): the honest limit of a
  test-reachability metric.

18.14 Field Notes — the last bash gap, and what was NOT invented (2026-11-28, final)

**One** of the 35 was a pure function with a silent failure mode, so it gained a
suite: `_tac_cuda_lane_units` in `bin/_tac-bin-lib.sh` — primary lane first,
de-duplicated, non-CUDA tier filtered, and an absent profile printing the primary
alone. `tests/unit/101-uncovered-pure-helpers.bats`, named in `ci.yml`.

The other **34 stay uncovered on purpose**, in four classes:

- **Side-effecting probes**: `gpu-passthrough-check` (6), `gateway-quiesce` (2),
  `retune-band-chunk` (3), `qwen-guard-selfheal`, `nas-temp-logger`, `import-windows-env`.
  Calling them in the test suite would make CI depend on one box's live state.
- **Interactive-shell-only**: `_direnv_hook`, `ocstat`, `_openclaw_completion`,
  `__tac_oc_completion_stub`.
- **Self-unsets on success**: `scripts/load-vault-env.sh` deletes `_lve_cleanup` at the
  end of its own body, so no caller can reach it — that is by design and no test can
  observe it from outside.
- **Process-output helpers**: `collected`, `aggregate_throughput`, `smart_field`,
  `backup_one`, and the `check_*`/`scan_patterns` set in `post-edit-check` — each needs a
  fixture of command output rather than an input/output function.

Writing tests that merely execute these would be **coverage inflation**: the metric
would rise and the code would be no better proved. Measured after the addition: coverage
**2,144 / 2,179 (98.4%)**, uncovered **35** = 34 bash + the control, and the reason for
each of the 34 is named below.

One measurement worth keeping, **and it corrects the note written earlier in this pass**:
the first explanation here said "the profile applier repopulates `LLAMA_LANE_SPECS` when
the lib is sourced". That is FALSE — grep shows `bin/_tac-bin-lib.sh` only READS the
variable (lines 856 and 870), and with `env -u LLAMA_LANE_SPECS` the lib leaves it unset.
The real mechanism has two independent halves:

- **The interactive shell exports it.** `scripts/01-constants.sh:783` runs
  `export LLAMA_LANE_SPECS="${LLAMA_LANE_SPECS:-}"`, so every descendant — an agent shell, a
  bats runner — starts with the box's lane list already set. A test that assigns `""`
  must therefore *unset* it to get the empty case; assigning empty is not the same thing.
- **`LLAMA_CUDA_LANE_UNIT` is populated by the same constants.** So even with an empty
  spec list the function legitimately prints ONE unit — the primary — which is why the
  case asserts "the primary alone", not "nothing".

A `tests/unit/*.bats` trap found while writing this: under bats, `${BASH_SOURCE[0]}`
inside `setup()` is **bats's own runner**, so `dirname "${BASH_SOURCE[0]}"/../..`
resolves to `/` and a `source` silently no-ops. The repo idiom is `BATS_TEST_FILENAME`.

<!-- end of file -->
