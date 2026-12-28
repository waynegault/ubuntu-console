#!/usr/bin/env bash
# shellcheck shell=bash
# ==============================================================================
# lint.sh — Static analysis for the ubuntu-console repository.
# Runs bash -n syntax checks and shellcheck on all shell files.
# Usage: ./tools/lint.sh            (whole repo)
#        ./tools/lint.sh --staged   (only the shell files staged for commit)
#        ./tools/lint.sh --files F  (an explicit list of files)
#
# Gates at --severity=warning.  Info-level findings are notices, not defects:
# SC1091 ("Not following: <file>") is the one this repo emits, on conditional
# sources of runtime paths, and gating it made the pass red on something no
# change could fix.  That is a severity threshold, not suppression — every
# warning and error still gates.
# ==============================================================================
# AI INSTRUCTION: Increment version on significant changes.
# Module Version: 44
#   v44 (2026-12-28): document 4 usage/missing-shellcheck exit 2 codes (§18.3 9.7).
#   v43 (2026-12-28): document 5 module-graph lint helpers directly above definitions (§18.3 9.5).
#   v42 (2026-12-28): add explicit *) default arms to 2 file-filter case blocks (§18.3 4.2.4).
#   v41 (2026-12-22): every silent swallow is now classified at its site —
#     `# swallow-ok:` markers on the seven remaining unmarked sites (pin probes,
#     corpus enumerations, the staged-diff read, and the two grep verdict loops).
#   v40 (2026-12-22): --help/-h prints usage and exits 0 instead of
#     running the whole-tree lint (bare-PATH entry-point audit).
#   v39 (2026-12-16): the whole-tree gate also runs tools/check-box-literals.sh, so AGENTS.md §1
#     ("no single-box literal in shared code") is enforced rather than only written down.  On its
#     first run it caught the Dell's 18081 in bin/gpu-passthrough-check.sh's impact message.
# Module Version: 38
#   v38 (2026-12-12): the census stage reads the TOOL's status instead of a pipeline's last
#     element (`| tail -1` masks the verdict — the trap that let a red pass elsewhere), and
#     its swallows are classified at their site.
#   v37 (2026-12-12): the Stub Seam Census joins the whole-tree run — a seam a test exports
#     must have a reader, which is the class that made STUB_CI_WORKERS inert and left the
#     v49 hold case green over a stub the entry refused in front of.
#   v36 (2026-12-12): the Artefact Hygiene gate joins both runs — whole-tree and --staged —
#     including the path where NO shell file is staged, which used to exit 0 early and
#     would have skipped a commit that only touches README/JSON.  It mirrors the CI gates
#     that a 100644 header-less bin/ script failed four times (2026-12-12).
#   v35 (2026-12-03): the Continuation-Comment Guard joins the --staged chain as well, by
#     invoking tools/check-continuation-comments.sh — the fixed tool — rather than a helper.  A commit-time omission would let the defect it
#     exists for (`timeout` with no command) pass bash -n and shellcheck on the very commit
#     that adds a probe — the shape that produced 31 errors in one autotune log.
#   v34 (2026-12-03): the Continuation-Comment Guard joins the whole-repo chain.  A comment
#   placed between a statement's backslash-continued lines is joined INTO the logical line,
#   so the statement loses everything after the `#` and the next line runs as a NEW command
#   — measured 2026-12-03 in scripts/autotune-model.sh, where `timeout -k 2 10 \` + a
#   `# swallow-ok` comment gave timeout NO command (31 errors in one autotune log) and the
#   clocks read ran unbounded.  `bash -n` and shellcheck both accept the shape.  The guard
#   is tools/check-continuation-comments.sh; a file named on the command line must exist
#   (exit 2), so a mistyped path cannot read as a clean pass.
#   v33 (2026-11-22): the CI Verdict Gate hands the repo root to its child on PYTHONPATH.
#   check_ci_status.py imports `tools.fsutil`, and a script-path run puts only the
#   SCRIPT's directory on sys.path, so the import resolved locally only through
#   `.venv/.../ubuntu_console.pth` — an artifact nothing in this repo writes.  CI has no
#   such file, so the gate died with `ModuleNotFoundError: No module named 'tools'` and
#   failed the two jobs that run this lint (measured 2026-11-22, run 45049591270:
#   "Lint & Static Analysis" and "Fast Test Suite").  The root is PREFIXED, not
#   appended, so the pushed tree's own `tools` wins over anything ambient; a linked
#   worktree therefore imports the worktree, which is the tree the gates are judging.
#   (The same two jobs also failed on the previous tip 5649ed15 — job list measured, but
#   that run's logs are gone, so its cause is unattributed and is not claimed here.)
# Module Version: 32
#   v32 (2026-11-14): a DIRECTORY is never a shell file.  `bin/*` expands to every
#   member, including a `__pycache__/` that importing a bin tool leaves behind, so
#   `bash -n bin/__pycache__` failed with "Is a directory" and reddened the whole-tree
#   gate for a gitignored build artifact (measured 2026-11-14, after a bin/ script was
#   imported as a module).  Only regular files are analysed; a cache directory is not
#   a corpus member and no change to it could make the gate pass.
# Module Version: 31
#   v31 (2026-11-10): CI Verdict Gate resolves interpreter through tools/python-runtime.sh.
# Module Version: 30
#   v30 (2026-11-07): a Hook Path Guard stage. core.hooksPath into a linked worktree,
#   or unset, meant the gates judged another tree or none — green about the wrong scope.
#   v29 (2026-11-05): --staged selects the same corpus the whole-tree loops do, not
#   `.sh` alone — `bin/*`, `tools/hooks/*` and `tactical-console.bashrc` are shell
#   without the suffix, and the pre-commit hook's own `.sh` filter never saw them, so a
#   new bin/ script was committed with no `bash -n` and no shellcheck (measured while
#   adding bin/llm-pull: "no staged .sh files" on the commit that added it).
#   `_tac_is_shell` supplies the same `.py` exclusion as above; a
#   non-work-tree `git diff` now says so instead of reading as "nothing staged".
#   v28 (2026-10-19): the whole-tree loops skip a non-shell member of `bin/*`.
#   bin/ is the entry-point directory and was pure shell; a tracked Python tool
#   (bin/autotune-resume-quiet-gate.py) now lives there, and `bash -n` / ShellCheck
#   on it failed with `syntax error near unexpected token '('`, refusing the push
#   for every lane.  _tac_is_shell() keeps the corpus honest without narrowing the
#   glob — the extensionless shell entry points (gh, so, tac-exec, ...) still need
#   `bin/*`.  A Python file's own gate is ruff + mypy, never ShellCheck.
#   v27 (2026-10-13): four intentional glyphs join `_UNICODE_ALLOWED`, so the
#   advisory non-ASCII WARN becomes a recorded glyph rather than a standing
#   notice — U+2013 EN DASH (a separator in qwen-memory-index-patch.sh), U+2705
#   WHITE HEAVY CHECK MARK and U+1F534 LARGE RED CIRCLE (the printf status lines
#   in gpu-passthrough-check.sh), and U+FE0F VARIATION SELECTOR-16 (the emoji
#   presentation on that file's warning sign; U+26A0 itself was already allowed).
#   No executable line changes — the allowlist is the repo's recorded way to
#   declare a glyph intentional, exactly as U+2714 was in v24.
#   v26 (2026-10-11): the CI Verdict Gate forces a LIVE read — `--cache-ttl 0` on
#   both argument variants.  check_ci_status.py caches its probe for 600 s by
#   default, and this gate judges the pushed tip, so a cached verdict could judge
#   the PREVIOUS tip (measured: a cached read omitted a run's `success` conclusion
#   that a live read reported).  Cost measured at load 16.2: 0.080 s cached against
#   1.584/1.660 s live.
#   v25 (2026-10-04, card 93909ea5): resolve bats by a PIN (_BATS_PIN 1.11.1, installed by
#   tools/install-bats.sh), not PATH order — the `.bats` branch decides PASS/FAIL from
#   `bats --count`, and apt's 1.10.0 accepts a malformed suite (rc 0) that 1.11.1 rejects.
#   v24 (2026-10-02, card b55c77f5): the whole-tree loops now enumerate
#   `tools/qwen-hooks/*.sh` as well — `tools/*.sh` is a non-recursive glob, so those three hook
#   scripts (and shell-command-scan.py) were reached by NOTHING, and were outside the
#   check-contracts swallow corpus too (widened in the same change).  These files already
#   passed the pinned checker, so this closes a coverage gap rather than fixing a finding.
#   The widening surfaced one advisory non-ASCII WARN — the heavy check mark ✔ (U+2714) in
#   post-edit-check.sh's SUCCESS_RE — so the approved-glyph allowlist now carries it beside its
#   sibling ✓ (U+2713).
#   v23 (2026-09-27): the CI Verdict Gate is STRICT — an UNKNOWN verdict (gh unresolvable,
#   credential rejected, API unreachable) now fails the run instead of passing silently, with
#   CI_STATUS_ALLOW_UNKNOWN=1 as the explicit escape. Reverses v20's documented fail-open, for
#   the reason v21 and the token fix both demonstrated: the gate degraded to UNKNOWN twice
#   while this step printed PASS. A local commit still does not depend on egress — the staged
#   run skips the gate — so the strictness lands in CI and in a deliberate whole-tree run.
#   v22 (2026-09-27): the v21 line-splitting below keeps BOTH new lines inside the
#   §18.3 120-character count — v21 as first committed had two over-long lines of its
#   own, which raised that ratchet by exactly two (252 -> 254) and would have failed
#   the whole-tree gate. No behaviour change from v21.
#   v21 (2026-09-27): the via-consumer pass judges only findings in its OWN subject
#   (the consumer and the via-consumer fragment). A consumer sources other files, and
#   a finding in one of those could not be judged from a file set without its readers:
#   01-constants.sh's VENV_DIR and LAST_TPS — read by 06-hooks.sh and
#   12-dashboard-help.sh — were reported SC2034 "appears unused", so any commit that
#   touched prompt-sets.sh failed over a file nobody had edited. Those findings are
#   counted and named as ignored here; the module graph, which analyses every member
#   together, judges them.
#   v20 (2026-09-26): the CI Verdict Gate joins the whole-repo guards (card
#   CI-WATCH-CONSOLE-001) — scripts/check_ci_status.py --fail, skipped in --staged
#   because it needs egress, for the same reason the count ratchet below is.
# @modular-section: lint
# @depends: none (standalone CI helper)
# @exports: (none — standalone script, not sourced)
VERSION="1.6"
set -euo pipefail

# --version (diagnostic; also keeps VERSION referenced, so no SC2034 suppression).
if [[ "${1:-}" == "--version" || "${1:-}" == "-V" ]]; then
    echo "lint.sh $VERSION"
    exit 0
fi
if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
    echo "usage: lint.sh [--staged|--files FILE...]  (no argument: whole repo)"
    exit 0
fi

# --- Resolve the PINNED shellcheck, never PATH order --------------------------
# Diagnostics move between shellcheck releases, so the version is pinned:
# tools/install-shellcheck.sh installs v0.11.0 into /usr/local/bin, and CI runs
# it so local and CI cannot disagree (README's Lint entry).  That shadowing only
# works when /usr/local/bin precedes /usr/bin on PATH -- and when it does not,
# the same tree FAILs on a file that lints clean under the pin.  Measured
# 2026-09-21: 0.9.0 reported SC2317 for bin/bench-timeout-runner.sh's trap-only
# cleanup, where 0.11.0 reports SC2329 (already suppressed in that file).  Resolve
# the pin by version rather than trusting PATH order.
_SHELLCHECK_PIN="0.11.0"
for _sc_dir in /usr/local/bin "$HOME/.local/bin"
do
    [[ -x "$_sc_dir/shellcheck" ]] || continue
    # swallow-ok: version probe of a possibly-foreign binary; non-zero IS the signal
    _sc_ver="$("$_sc_dir/shellcheck" --version 2>/dev/null || true)"
    if [[ "$_sc_ver" == *"version: $_SHELLCHECK_PIN"* ]]
    then
        export PATH="$_sc_dir${PATH:+:$PATH}"
        break
    fi
done
unset _sc_dir _sc_ver

# --- Resolve the PINNED bats, never PATH order --------------------------------
# The `.bats` branch below asks `bats --count` whether a suite parses and turns
# its exit status into PASS or FAIL, so the gate is only as strict as the bats
# that answers.  Two installs on this box disagree about the same file: apt
# /usr/bin/bats 1.10.0 accepts an unterminated `@test {` (prints a count, rc 0),
# while ~/.local/bin/bats 1.11.1 rejects it (rc 1).  Measured 2026-10-04: the
# malformed-suite case in tests/tactical-console-fast.bats failed from a tool
# shell and passed under the console because the two resolve different bats —
# which bats answers was decided by PATH order alone.  tools/install-bats.sh
# installs the pin; resolve it by version here so the verdict cannot move.
_BATS_PIN="1.11.1"
for _bats_dir in /usr/local/bin "$HOME/.local/bin"
do
    [[ -x "$_bats_dir/bats" ]] || continue
    # swallow-ok: version probe of a possibly-foreign binary; non-zero IS the signal
    _bats_ver="$("$_bats_dir/bats" --version 2>/dev/null || true)"
    if [[ "$_bats_ver" == *"Bats $_BATS_PIN"* ]]
    then
        export PATH="$_bats_dir${PATH:+:$PATH}"
        break
    fi
done
unset _bats_dir _bats_ver

# Unicode safety check: detect non-ASCII characters in executable code lines.
# Default: enabled (SKIP_UNICODE_CHECK=0).
# Files with intentional UI glyphs (box-drawing, symbols) are excluded.
# Set SKIP_UNICODE_CHECK=1 to disable entirely.
SKIP_UNICODE_CHECK=${SKIP_UNICODE_CHECK:-0}

# Allowed non-ASCII codepoint ranges for the Unicode safety check.
# Characters matching these ranges are intentional UI glyphs and are permitted
# in any file.  Anything outside ASCII + this allowlist triggers a WARN.
#
#  \x{00A0}-\x{00FF}  Latin-1 Supplement  (degree, squared, multiply, section)
#  \x{2013}           En dash  (a separator in qwen-memory-index-patch.sh)
#  \x{2014}           Em dash
#  \x{2026}           Horizontal ellipsis
#  \x{2192}           Right arrow
#  \x{2264}           Less-than-or-equal
#  \x{2298}           Circled division slash  (⊘ — the skip marker in run-tests.sh)
#  \x{2500}-\x{2570}  Box Drawing  (─ ═ ║ ╔ ╗ ╚ ╝ ╟ ╠ ╢ ╣ …)
#  \x{25CB}-\x{25CF}  Geometric Shapes subset  (○ ●)
#  \x{26A0}           Warning sign  (⚠)
#  \x{2705}           White heavy check mark  (✅ — gpu-passthrough-check RECOVERED)
#  \x{2713}           Check mark  (✓)
#  \x{2714}           Heavy check mark  (✔ — the success detector's alternate glyph)
#  \x{2717}           Ballot X  (✗)
#  \x{2800}-\x{28FF}  Braille Patterns  (spinner glyphs)
#  \x{1F534}          Large red circle  (🔴 — gpu-passthrough-check LOST)
#  \x{FE0F}           Variation selector-16  (the emoji presentation of the ⚠ above)
_UNICODE_ALLOWED='\x{00A0}-\x{00FF}\x{2013}\x{2014}\x{2026}\x{2192}\x{2264}\x{2298}\x{2500}-\x{2570}\x{25CB}-\x{25CF}\x{26A0}\x{2705}\x{2713}\x{2714}\x{2717}\x{2800}-\x{28FF}\x{1F534}\x{FE0F}'

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
rc=0

# ── Module-graph analysis ───────────────────────────────────────────────────
# This runs shellcheck once per file, and for a SOURCED module that is the
# wrong unit of analysis.  A module's interface is consumed by other modules, so
# linted alone every constant it defines looks unused (SC2034) and every variable
# it reads from an earlier-loaded module looks unset (SC2154/SC2153).  Those were
# papered over with file-wide directives, which this repo forbids precisely
# because a suppression also hides the next, real finding.
#
# The honest fix is to analyse the graph: the modules are sourced, so shellcheck
# can see the whole set in one pass and both classes resolve for real, with the
# finding still attributed to the file it is in.
#
# The graph is NOT reachable by linting env.sh: its module loop is
# `source "$_tac_lib_f"`, a non-constant path shellcheck will not follow, so
# env.sh alone analyses nothing but env.sh itself.  The entry is therefore
# GENERATED from the same canonical list the loaders use (_module-list.sh), plus
# each thin loader's own sub-module names — which are literal ARGUMENTS to
# __tac_source_submodules, not `source` statements, so shellcheck cannot find
# them unaided either.
#
# Coverage is CHECKED, not assumed: _tac_lint_coverage_guard fails if any
# scripts/*.sh is neither a member, nor a documented via-consumer fragment, nor a
# shebang'd entry point.  A new file cannot quietly escape analysis.
_tac_graph_members_raw() {
    local _m
    # The two shared fragments load before the modules; modules rely on what they set.
    printf 'scripts/%s\n' "_module-list.sh" "_startup-env.sh"
    # __tac_module_list is pure printf, so sourcing the list has no side effects.
    while IFS= read -r _m
    do
        [[ -n "$_m" ]] || continue
        printf 'scripts/%s.sh\n' "$_m"
        # A thin loader names its sub-modules as literal arguments, one per
        # continued line, in dependency order.
        awk '
            /__tac_source_submodules/ { in_call = 1; next }
            in_call {
                for (i = 1; i <= NF; i++)
                    if ($i ~ /^[0-9][0-9][a-z]?-[a-z0-9-]+$/) print "scripts/" $i ".sh"
                if ($0 !~ /\\$/) in_call = 0
            }
        ' "$REPO_ROOT/scripts/$_m.sh" 2>/dev/null # swallow-ok: awk error precedes set -e abort
    done < <(source "$REPO_ROOT/scripts/_module-list.sh"; __tac_module_list)
}

# Computed once: a subshell cannot cache into a variable, so this is assigned at
# load time rather than lazily inside _tac_graph_members.
_TAC_GRAPH_MEMBER_LIST="$(_tac_graph_members_raw)"
# Print the cached newline-delimited list of module-graph members.
_tac_graph_members() { printf '%s\n' "$_TAC_GRAPH_MEMBER_LIST"; }

# Return 0 when the given path belongs to the analysed module graph.
_tac_is_graph_member() {
    local _rel="${1#"$REPO_ROOT"/}"
    grep -Fqx -- "$_rel" <<< "$_TAC_GRAPH_MEMBER_LIST"
}

# Must this file be kept OUT of the per-file pass?  Yes for graph members (they
# are analysed as one set below) and for fragments covered through a consumer.
_tac_is_via_consumer() {
    [[ "${1#"$REPO_ROOT"/}" == "$_TAC_VIA_CONSUMER" ]]
}

# Return 0 when a file should be skipped by per-file shellcheck because the graph covers it.
_tac_skip_perfile() {
    _tac_is_via_consumer "$1" && return 0
    _tac_is_graph_member "$1"
}

# A via-consumer fragment is only ever analysed inside something that sources
# it, so when IT is the file being linted, lint its consumers instead — otherwise
# staging only that file would analyse nothing at all.
#
# Only findings that belong to THIS pass's subject are judged here: the consumer
# itself, and $_TAC_VIA_CONSUMER. A consumer drags in everything IT sources, and a
# finding in one of those cannot be judged from a file set that lacks the readers —
# 01-constants.sh defines VENV_DIR and LAST_TPS, which 06-hooks.sh and
# 12-dashboard-help.sh read, so shellcheck reports both as SC2034 "appears unused"
# and the commit is blocked over a file nobody touched (measured 2026-09-27:
# `tools/lint.sh --files scripts/prompt-sets.sh` failed on exactly those two, while
# the module-graph pass PASSED on the same bytes). The graph analyses every member
# together, readers included, so that is where such a finding is judged; here it is
# counted and named as ignored rather than silently dropped.
_tac_lint_via_consumer() {
    local _c _out _kept _rc=0
    while IFS= read -r _c
    do
        [[ -n "$_c" ]] || continue
        # --check-sourced for the same reason as the graph pass below: the
        # finding lives in $_TAC_VIA_CONSUMER, and without the flag shellcheck
        # only reports findings in the consumer it was handed — which is why
        # this path was documented as covering prompt-sets.sh while reporting
        # nothing about it.
        _rc=0
        _out="$(shellcheck -s bash -x --severity=warning --check-sourced \
            --source-path="$REPO_ROOT" "$_c" 2>&1)" || _rc=$?
        if (( _rc == 0 ))
        then
            echo "  PASS  ${_c#"$REPO_ROOT"/}  (analyses $_TAC_VIA_CONSUMER)"
            continue
        fi
        _kept="$(printf '%s\n' "$_out" | awk -v subj="$_TAC_VIA_CONSUMER" -v cons="${_c#"$REPO_ROOT"/}" '
            /^In / { keep = ($2 == subj || $2 == cons) }
            keep { print }
        ')"
        local _n_all _n_kept
        _n_all="$(printf '%s\n' "$_out" | awk '/^In /{n++} END{print n+0}')"
        _n_kept="$(printf '%s\n' "$_kept" | awk '/^In /{n++} END{print n+0}')"
        if [[ -n "$_kept" ]]
        then
            printf '%s\n' "$_kept"
            echo "  FAIL  ${_c#"$REPO_ROOT"/}  (shellcheck, includes $_TAC_VIA_CONSUMER)" >&2
            return 1
        fi
        local _why="; $(( _n_all - _n_kept )) finding(s) in other sourced files ignored"
        _why+=" — the module graph judges those with their readers present"
        echo "  PASS  ${_c#"$REPO_ROOT"/}  (analyses $_TAC_VIA_CONSUMER$_why)"
    # swallow-ok: consumer enumeration inside a process substitution; grep's diagnostics cannot reach the verdict
    done < <(grep -ls 'prompt-sets\.sh' "$REPO_ROOT"/scripts/*.sh 2>/dev/null \
        | grep -v "/prompt-sets\.sh$")
    return 0
}

# Fragments that carry no `source` statement of their own.  They are covered
# because an entry point that IS linted sources them by a constant path, which
# gets followed — verified: linting scripts/autotune-model.sh reports nothing
# about scripts/prompt-sets.sh, while linting prompt-sets.sh alone reports its
# SC2034.
_TAC_VIA_CONSUMER="scripts/prompt-sets.sh"

# Verify that every module-shaped file is covered by the module graph.
_tac_lint_coverage_guard() {
    local _f _rel _rc=0 _consumers
    for _f in "$REPO_ROOT"/scripts/*.sh
    do
        _rel="${_f#"$REPO_ROOT"/}"
        if _tac_is_graph_member "$_rel"
        then
            continue
        fi
        if [[ "$_rel" == "$_TAC_VIA_CONSUMER" ]]
        then
            # Covered only while something still sources it, so check that
            # rather than trusting the label.
            # swallow-ok: consumer census is a grep enumeration; an unreadable or unmatched glob only empties the list
            _consumers="$(grep -ls 'prompt-sets\.sh' "$REPO_ROOT"/scripts/*.sh 2>/dev/null \
                | grep -v "/prompt-sets\.sh$" || true) # swallow-ok: grep -v exits 1 on all-filtered"
            if [[ -z "$_consumers" ]]
            then
                echo "  FAIL  $_rel is marked as covered via a consumer, but nothing" >&2
                echo "        sources it — so no analysis includes it." >&2
                _rc=1
            fi
            continue
        fi
        # Anything with a shebang is an entry point and is linted on its own.
        if head -1 "$_f" | grep -q '^#!'
        then
            continue
        fi
        echo "  FAIL  $_rel is neither a graph member nor an entry point, so no" >&2
        echo "        pass would analyse it.  Put it in scripts/_module-list.sh," >&2
        echo "        name it from a thin loader, or add it to _TAC_VIA_CONSUMER." >&2
        _rc=1
    done
    return "$_rc"
}

# _tac_is_shell — Is a corpus file shell?  `bin/*` is a broad glob because the
# directory carries extensionless entry points (gh, so, tac-exec), so it also
# sweeps in a tracked Python tool; `bash -n` and ShellCheck reject that with a
# syntax error, which reds the whole-tree gate for every pusher (measured
# 2026-10-19 on bin/autotune-resume-quiet-gate.py).  The Python gate is ruff+mypy.
_tac_is_shell() {
    # bin/cuda-context-probe (2026-11-10, card c7e15c7a) is a Python tool with no
    # extension — the CUDA context mint bin/gpu-passthrough-check.sh calls. A shebang
    # test is how a reviewer tells it from an extensionless shell entry point (gh, so).
    local _rel="${1#"$REPO_ROOT"/}"
    # A cache directory is a member of `bin/*` but not a file: `bash -n` answers
    # "Is a directory" and reds the gate for an artifact no change could fix.
    # Resolved through $_rel because --staged passes a repo-relative name while the
    # whole-tree loops pass an absolute one.
    if [[ ! -f "$REPO_ROOT/$_rel" ]]; then
        return 1
    fi
    case "$_rel" in
        *.py) return 1 ;;
        *) : ;;
    esac
    # swallow-ok: an unreadable or absent file yields no shebang and falls through
    if [[ "$_rel" == bin/* ]] && head -1 "$REPO_ROOT/$_rel" 2>/dev/null | grep -q python; then
        return 1
    fi
    return 0
}

# _tac_in_lint_scope — Is a shellcheck-reported path inside the repo's lint
# scope?  That scope is the one documented in docs/AGENT-GUIDELINES.md.
#
# Why (2026-09-22): --check-sourced is what makes the graph pass report module
# findings at all (see _tac_lint_graph), but it also makes shellcheck follow a
# `source` into vendored trees — the pass failed on 20 findings inside
# .venv/bin/activate, which nothing in this repo owns and which the scope has
# never included.  This is scope, not suppression: the graph prints how many
# findings it ignored, so the omission is visible rather than silent.
_tac_in_lint_scope() {
    local _rel="${1#./}"
    case "$_rel" in
        tactical-console.bashrc|install.sh|env.sh) return 0 ;;
        # `*` crosses `/` in a case pattern, so these also cover tools/hooks/*
        # and scripts/completions/*.
        scripts/*|tools/*|bin/*) return 0 ;;
    esac
    return 1
}

# Run shellcheck over the assembled module graph as a single analysis unit.
_tac_lint_graph() {
    local _entry _out _n
    _entry="$(mktemp)" || return 1
    _tac_graph_members | while IFS= read -r _rel
    do
        printf 'source "%s"\n' "$_rel"
    done > "$_entry"
    _n="$(wc -l < "$_entry")"
    # --check-sourced is load-bearing and is why this mode can report at all:
    # without it shellcheck reports findings ONLY for the file named on the
    # command line, so an entry that merely `source`s the modules analysed
    # nothing and the graph printed PASS over any finding inside a module —
    # including real ones.  Measured 2026-09-22 on a fixture carrying SC2034,
    # SC2086, SC2221 and SC2222: via this entry, 0 findings and rc=0 without the
    # flag; the same 7 findings as a direct per-file run with it.  It was found
    # because a real SC2221/SC2222 in scripts/09a-oc-gateway.sh went through
    # --files and --staged with "All listed files passed".
    if _out="$(shellcheck -s bash -x --severity=warning --check-sourced --source-path="$REPO_ROOT" "$_entry" 2>&1)"
    then
        echo "  PASS  module graph ($_n members, analysed as one set)"
        rm -f "$_entry"
        return 0
    fi
    # Findings stay attributed to the file they are in, because the relative
    # sources resolve against --source-path.  Drop the ones attributed to files
    # outside the lint scope (vendored trees reached through a `source`) and
    # print the count, so the omission is visible rather than silent.
    local _line _path="" _keep=1 _kept=0 _dropped=0 _kept_out=""
    while IFS= read -r _line
    do
        case "$_line" in
            # One arm only, and deliberately no `*)` arm: shellcheck emits a
            # three-line group per finding and only the "In <file> line N:"
            # header names a path, so any other line must fall through with
            # `_keep` unchanged — a catch-all arm would have nothing to do but
            # restate that.  §18.3 item 4.2.4 wants that reason written down,
            # which is why this comment is here rather than a no-op default.
            "In "*" line "*":")
                _path="${_line#In }"
                _path="${_path%% line *}"
                if _tac_in_lint_scope "$_path"
                then
                    _keep=1
                    _kept=$(( _kept + 1 ))
                else
                    _keep=0
                    _dropped=$(( _dropped + 1 ))
                fi
                ;;
        esac
        if (( _keep ))
        then
            _kept_out+="$_line"$'\n'
        fi
    done <<< "$_out"

    if (( _kept == 0 ))
    then
        echo "  PASS  module graph ($_n members, analysed as one set)"
        if (( _dropped > 0 ))
        then
            echo "        ($_dropped finding(s) in files outside the lint scope ignored)"
        fi
        rm -f "$_entry"
        return 0
    fi
    printf '%s' "$_kept_out"
    if (( _dropped > 0 ))
    then
        echo "        (also $_dropped finding(s) in files outside the lint scope ignored)"
    fi
    echo "  FAIL  module graph ($_n members)"
    rm -f "$_entry"
    return 1
}

# --staged: bash -n + shellcheck on ONLY the shell files staged for commit — what
# the pre-commit hook needs, and nothing else.
#
# This mode exists because the hook used to inline that loop.  The hook is not
# version-controlled, so the shellcheck flags then lived in two places and
# drifted the first time one of them changed (2026-09-15: -x was added here and
# the hook went on rejecting the very files this mode had just cleared).  The
# module-version check already delegates to tools/check-module-versions.sh for
# exactly this reason; the persistent check belongs in a tracked, tested tool.
#
# The selection is the SAME corpus the whole-tree loops above cover, not `.sh`
# alone: `bin/` and `tools/hooks/` carry extensionless shell entry points, and
# `tactical-console.bashrc` is shell without the suffix.  A `.sh`-only filter was
# the commit-time half of that corpus, so a new bin/ script went in with no
# `bash -n` and no shellcheck (measured 2026-11-05: the hook printed "no staged
# .sh files" on the commit that ADDED bin/llm-pull).  `_tac_is_shell` keeps the
# one tracked Python tool under `bin/` out of it, as it does in the whole-tree
# loops.
if [[ "${1:-}" == "--staged" ]]
then
    # swallow-ok: not a git work tree fails the diff; the if-branch below turns that into the SKIP path
    if ! staged=$(git -C "$REPO_ROOT" diff --cached --name-only --diff-filter=ACM 2>/dev/null)
    then
        echo "  SKIP  not a git work tree — nothing is staged, so nothing to lint"
        exit 0
    fi
    staged="$(
        while IFS= read -r _p
        do
            [[ -n "$_p" ]] || continue
            case "$_p" in
                *.sh) printf '%s\n' "$_p" ;;
                tactical-console.bashrc|bin/*|tools/hooks/*)
                    if _tac_is_shell "$_p"; then printf '%s\n' "$_p"; fi
                    ;;
                *) ;;
            esac
        done <<< "$staged"
    )"
    if [[ -z "$staged" ]]
    then
        echo "  (no staged shell files)"
        # A commit can stage ONLY non-shell files (a README, a JSON fixture) and still need
        # the artefact-hygiene gate, which owns files this selection does not carry — and an
        # `exit 0` here would skip it.  The gate that must always see a commit is run before
        # leaving (2026-12-12).
        if ! "$REPO_ROOT/tools/check-staged-artefacts.sh" --staged "$REPO_ROOT"; then
            echo "  FAIL  artefact hygiene"
            exit 1
        fi
        exit 0
    fi
    if ! command -v shellcheck >/dev/null 2>&1
    then
        echo "  FAIL  shellcheck not installed - cannot run static analysis" >&2
        echo "        Install the PINNED release: sudo tools/install-shellcheck.sh" >&2
        # 2 = invalid --files usage or required shellcheck not installed
    exit 2
    fi
    echo "=== ShellCheck (staged) ==="
    _staged_graph=0
    while IFS= read -r f
    do
        [[ -z "$f" ]] && continue
        if ! bash -n "$REPO_ROOT/$f" 2>&1
        then
            echo "  FAIL  $f  (syntax)"
            rc=1
            continue
        fi
        # A staged module is analysed with its graph below, not on its own.
        if _tac_skip_perfile "$f"
        then
            if _tac_is_graph_member "$f"; then _staged_graph=1; fi
            if _tac_is_via_consumer "$f"; then _tac_lint_via_consumer || rc=1; fi
            continue
        fi
        if shellcheck -s bash -x --severity=warning --source-path="$REPO_ROOT" "$REPO_ROOT/$f" 2>&1
        then
            echo "  PASS  $f"
        else
            echo "  FAIL  $f  (shellcheck)"
            rc=1
        fi
    done <<< "$staged"
    # The continuation-comment guard judges the STAGED set too: the defect it exists for
    # (`timeout` with no command) passed both bash -n and shellcheck, so a commit-time gate
    # has to include it or the class returns on the next hand-written probe.  It is invoked
    # as the TOOL, not an inlined helper: this mode also runs from a COPY of this script in a
    # sandbox repo, where anything defined below the mode block does not exist yet (measured:
    # `command not found` failing a clean tree).  Absolute paths, same reason.
    _staged_cc=()
    while IFS= read -r _f
    do
        [[ -n "$_f" ]] && _staged_cc+=("$REPO_ROOT/$_f")
    done <<< "$staged"
    # The tool ships WITH its tree: a copy of this script without it means the guard cannot
    # run, and a guard that cannot run is reported as missing, never as a pass.
    if [[ ! -x "$REPO_ROOT/tools/check-continuation-comments.sh" ]]
    then
        echo "  FAIL  continuation-comment guard (staged) — the tool is missing from $REPO_ROOT/tools"
        rc=1
    elif "$REPO_ROOT/tools/check-continuation-comments.sh" "${_staged_cc[@]}"
    then
        echo "  PASS  continuation-comment guard (staged)"
    else
        echo "  FAIL  continuation-comment guard (staged)"
        rc=1
    fi
    if (( _staged_graph == 1 ))
    then
        _tac_lint_graph || rc=1
    fi
    _tac_lint_coverage_guard || rc=1
    if (( rc == 0 ))
    then
        echo "  All staged shell files passed."
    else
        echo "  Some staged shell files failed." >&2
    fi
    exit "$rc"
fi

# --files <path>...: lint an explicit set of shell files with the canonical
# flags, for callers that used to invoke shellcheck themselves.  The bats suites
# replicated `shellcheck -s bash` at ~12 sites, which drifted from this file the
# same way the pre-commit hook did (2026-09-15): the flags existed in two places
# and only one of them was updated.  Tests call this instead.
if [[ "${1:-}" == "--files" ]]
then
    shift
    if [[ $# -eq 0 ]]
    then
        echo "usage: $0 --files <path>..." >&2
        # 2 = invalid --files usage or required shellcheck not installed
    exit 2
    fi
    if ! command -v shellcheck >/dev/null 2>&1
    then
        echo "  FAIL  shellcheck not installed - cannot run static analysis" >&2
        echo "        Install the PINNED release: sudo tools/install-shellcheck.sh" >&2
        # 2 = invalid --files usage or required shellcheck not installed
    exit 2
    fi
    echo "=== ShellCheck (explicit files) ==="
    _files_graph=0
    for f in "$@"
    do
        if [[ ! -f "$f" ]]
        then
            echo "  FAIL  $f  (not a file)"
            rc=1
            continue
        fi
        # A .bats suite is NOT bash: `@test "name" {` has no bash equivalent, so
        # `bash -n` and shellcheck both report a syntax error on a perfectly valid
        # suite — this branch used to answer a BATS_TEST_FILENAME-style call with
        # "FAIL (syntax)" and accuse a healthy file.  The correct parser for that
        # dialect is bats itself: `bats --count` gathers the tests and diagnoses a
        # malformed suite with file:line.  When bats is absent, refuse — never fall
        # back to a bash verdict, which would be a lie about the file.
        case "$f" in
            *.bats)
                if command -v bats >/dev/null 2>&1
                then
                    if _bats_n=$(bats --count "$f" 2>&1)
                    then
                        echo "  PASS  ${f#"$REPO_ROOT"/}  (bats suite: ${_bats_n} tests)"
                    else
                        echo "  FAIL  ${f#"$REPO_ROOT"/}  (bats suite)" >&2
                        printf '%s\n' "$_bats_n" >&2
                        rc=1
                    fi
                else
                    echo "  FAIL  ${f#"$REPO_ROOT"/}  (bats suite, and bats is not installed — this gate cannot parse .bats)" >&2
                    rc=1
                fi
                continue
                ;;
            *) : ;;
        esac
        if ! bash -n "$f" 2>&1
        then
            echo "  FAIL  ${f#"$REPO_ROOT"/}  (syntax)"
            rc=1
            continue
        fi
        # A listed module is analysed with its graph below, not on its own: its
        # interface is only meaningful alongside the modules that consume it.
        if _tac_skip_perfile "$f"
        then
            if _tac_is_graph_member "$f"; then _files_graph=1; fi
            if _tac_is_via_consumer "$f"; then _tac_lint_via_consumer || rc=1; fi
            continue
        fi
        if shellcheck -s bash -x --severity=warning --source-path="$REPO_ROOT" "$f" 2>&1
        then
            echo "  PASS  ${f#"$REPO_ROOT"/}"
        else
            echo "  FAIL  ${f#"$REPO_ROOT"/}  (shellcheck)"
            rc=1
        fi
    done
    if (( _files_graph == 1 ))
    then
        _tac_lint_graph || rc=1
    fi
    _tac_lint_coverage_guard || rc=1
    if (( rc == 0 ))
    then
        echo "  All listed files passed."
    else
        echo "  Some listed files failed." >&2
    fi
    exit "$rc"
fi

echo "=== Bash Syntax Check (bash -n) ==="
for f in "$REPO_ROOT"/tactical-console.bashrc \
         "$REPO_ROOT"/install.sh \
         "$REPO_ROOT"/env.sh \
         "$REPO_ROOT"/scripts/*.sh \
         "$REPO_ROOT"/tools/*.sh \
         "$REPO_ROOT"/tools/hooks/* \
         "$REPO_ROOT"/tools/qwen-hooks/*.sh \
         "$REPO_ROOT"/bin/*
do
    _tac_is_shell "$f" || continue
    if bash -n "$f" 2>&1
    then
        echo "  PASS  ${f#"$REPO_ROOT"/}"
    else
        echo "  FAIL  ${f#"$REPO_ROOT"/}"
        rc=1
    fi
done

echo ""
echo "=== ShellCheck ==="
if ! command -v shellcheck >/dev/null 2>&1
then
    echo "  FAIL  shellcheck not installed - cannot run static analysis" >&2
    echo "        Install the PINNED release: sudo tools/install-shellcheck.sh" >&2
    # 2 = invalid --files usage or required shellcheck not installed
    exit 2
fi

for f in "$REPO_ROOT"/tactical-console.bashrc \
         "$REPO_ROOT"/install.sh \
         "$REPO_ROOT"/env.sh \
         "$REPO_ROOT"/scripts/*.sh \
         "$REPO_ROOT"/tools/*.sh \
         "$REPO_ROOT"/tools/hooks/* \
         "$REPO_ROOT"/tools/qwen-hooks/*.sh \
         "$REPO_ROOT"/bin/*
do
    _tac_is_shell "$f" || continue
    local_rc=0
    # Graph members are analysed once, as a set, below — see the note above.
    if _tac_skip_perfile "$f"
    then
        continue
    fi
    # -x with --source-path: let shellcheck FOLLOW the repo's own sources, so
    # the SC1091 class is resolved rather than hidden behind a directive.
    # NOTE (2026-09-22): this does NOT resolve SC1090 — a source path built from
    # a variable cannot be followed at all, measured on a fixture: 0 findings
    # without a directive, and the findings return the moment one is removed.
    # Those sites carry an explicit `# shellcheck source=` line instead.
    # Sourced modules carry no shebang, so -s bash sets the dialect too.
    shellcheck -s bash -x --severity=warning --source-path="$REPO_ROOT" "$f" 2>&1 || local_rc=$?
    if (( local_rc == 0 ))
    then
        echo "  PASS  ${f#"$REPO_ROOT"/}"
    else
        echo "  FAIL  ${f#"$REPO_ROOT"/}"
        rc=1
    fi
done
_tac_lint_graph || rc=1
_tac_lint_coverage_guard || rc=1

echo ""
echo "=== Unicode Safety ==="
# Always-on FAIL: invisible codepoints that can hide code or forge identifiers —
# a BOM, zero-width characters, and bidirectional controls (Trojan Source:
# U+061C ALM plus the LRE/RLE/PDF/LRO/RLO and isolate ranges). These are never
# legitimate here, so any hit fails the build.
dangerous_rc=0
pcre_ok=1
# The guard needs PCRE (`grep -P`). Without that engine `hits` would be empty for
# every file and the check would silently pass, so treat a missing engine as a
# failure of the check itself rather than a green result.
if ! printf 'x\n' | grep -P 'x' >/dev/null 2>&1
then
    pcre_ok=0
    dangerous_rc=1
    echo "  FAIL  grep -P (PCRE) is unavailable — the dangerous-codepoint guard cannot run"
fi
if (( pcre_ok == 1 ))
then
    for f in "$REPO_ROOT"/tactical-console.bashrc \
             "$REPO_ROOT"/install.sh \
             "$REPO_ROOT"/scripts/*.sh \
             "$REPO_ROOT"/tools/*.sh \
             "$REPO_ROOT"/tools/qwen-hooks/*.sh \
             "$REPO_ROOT"/bin/*
    do
        _tac_is_shell "$f" || continue
        # swallow-ok: grep exits 1 on no dangerous codepoints — the pass case; the file list is pre-filtered to regular files
        hits=$(grep -Pn '[\x{061C}\x{200B}-\x{200F}\x{202A}-\x{202E}\x{2060}-\x{2064}\x{2066}-\x{2069}\x{FEFF}]' "$f" 2>/dev/null || true)
        if [[ -n "$hits" ]]
        then
            echo "  FAIL  ${f#"$REPO_ROOT"/}  - invisible/dangerous Unicode:"
            head -5 <<< "$hits"
            dangerous_rc=1
        fi
    done
fi
if (( dangerous_rc == 0 ))
then
    echo "  PASS  no BOM / zero-width / bidi control characters"
else
    if (( pcre_ok == 1 ))
    then
        echo "  FAIL  BOM / zero-width / bidi control characters are never allowed"
    fi
    rc=1
fi

# Advisory WARN: other non-ASCII on executable lines (often false positives from
# author names and display glyphs), reported for review but non-fatal.
if [[ "${SKIP_UNICODE_CHECK:-0}" == "1" ]]; then
    echo "  (advisory non-ASCII check skipped: SKIP_UNICODE_CHECK=1)"
else
    unicode_rc=0
    for f in "$REPO_ROOT"/tactical-console.bashrc \
             "$REPO_ROOT"/install.sh \
             "$REPO_ROOT"/scripts/*.sh \
             "$REPO_ROOT"/tools/*.sh \
             "$REPO_ROOT"/tools/qwen-hooks/*.sh \
             "$REPO_ROOT"/bin/*
    do
        _tac_is_shell "$f" || continue
        # Find non-ASCII outside the approved glyph allowlist.
        # Comment lines (# ...) are always excluded from the check.
        # swallow-ok: grep exits 1 on no non-ASCII — the pass case; the file list is pre-filtered
        hits=$(grep -Pn "[^\x00-\x7F${_UNICODE_ALLOWED}]" "$f" 2>/dev/null \
             | grep -v '^[0-9]*:[[:space:]]*#' || true) # swallow-ok: grep -v exits 1 on comments-only
        if [[ -z "$hits" ]]
        then
            echo "  PASS  ${f#"$REPO_ROOT"/}"
        else
            echo "  WARN  ${f#"$REPO_ROOT"/}  - non-ASCII on executable lines:"
            head -5 <<< "$hits"
            unicode_rc=1
        fi
    done
    # Advisory only: non-ASCII here is often a false positive, so it is reported
    # (WARN) but never fails the build.
    if (( unicode_rc == 0 ))
    then
        echo ""
        echo "  All files passed the advisory non-ASCII check."
    fi
fi

echo ""
echo "=== Repository Boundary Guard ==="
if "$REPO_ROOT/tools/check-repo-boundaries.sh"
then
    echo "  PASS  repository boundary guard"
else
    echo "  FAIL  repository boundary guard"
    rc=1
fi

echo ""
echo "=== Box-Specificity Guard ==="
# AGENTS.md §1 says no single-box literal in shared code.  Nothing enforced it outside tools/box's
# own unit tests until 2026-12-16, when seven shared lines were found carrying the Dell's 18081 as
# LLM_SERVICE_PORT's fallback: with the profile unmatched on this box, `so` reported "Local LLM
# offline" against a port nothing serves.  The gate derives its forbidden set from
# config/hosts.d, so a new profile extends it with no edit here.
if "$REPO_ROOT/tools/check-box-literals.sh"
then
    echo "  PASS  box-specificity guard"
else
    echo "  FAIL  box-specificity guard"
    rc=1
fi

echo ""
echo "=== Staged/Committed Artefact Hygiene ==="
# THREE GATES pre-commit lacked (2026-12-12).  bin/qwen-session-nudge.sh shipped at mode
# 100644 without an AI INSTRUCTION, a Module Version, or the end-of-file sentinel; the
# pre-commit path accepted it and four CI gates then failed on every tip carrying it.  This
# runs the same rules at commit time AND here, so the class is caught before a push.
# Whole-tree in this script, staged-only through the pre-commit hook (same split as every
# other gate here: a shared working tree must not fail your commit for a peer's unstaged work).
if [[ "${1:-}" == "--staged" ]]
then
    _artefact_mode="--staged"
else
    _artefact_mode="--tree"
fi
if "$REPO_ROOT/tools/check-staged-artefacts.sh" "$_artefact_mode" "$REPO_ROOT"
then
    echo "  PASS  artefact hygiene"
else
    echo "  FAIL  artefact hygiene"
    rc=1
fi
unset _artefact_mode

echo ""
echo "=== Stub Seam Census ==="
# WHOLE-TREE ONLY: it reads every test file and the production tree, so it cannot be scoped
# to a commit (a peer's unstaged test would change the answer).  It reports a seam a test
# EXPORTS that nothing reads — the shape that made STUB_CI_WORKERS inert for a day
# (2026-12-11) and left suite 88 green over a stub its own refusal pre-empted.
if [[ "${1:-}" == "--staged" ]]
then
    echo "  SKIP  staged run — the census reads the whole tests/ tree; CI enforces it"
else
    # The tool's OWN status decides, never a pipeline's last element: `| tail -1` masks it
    # (the same trap that let a red pass in this repo before), so its output is captured and
    # only the summary line is echoed.
    if _seam_out=$("$REPO_ROOT/tools/check-stub-seams.sh" "$REPO_ROOT"); then
        printf '%s\n' "$_seam_out" | tail -1
        echo "  PASS  stub seam census"
    else
        # swallow-ok: an informational echo; the failure is already named two lines down
        printf '%s\n' "$_seam_out" | grep -E 'FINDING|WARN' || true
        echo "  FAIL  stub seam census — run tools/check-stub-seams.sh . for the table"
        rc=1
    fi
    unset _seam_out
fi

echo ""
echo "=== Continuation-Comment Guard ==="
# A comment between a statement's backslash-continued lines is JOINED to the statement:
# the words after the `#` vanish and the next line runs as a new command, so a `timeout`
# received no command and ran unbounded (measured 2026-12-03 — see the tool's header).
# Both parsers accept it, so it needs its own gate.
if "$REPO_ROOT/tools/check-continuation-comments.sh"
then
    echo "  PASS  continuation-comment guard"
else
    echo "  FAIL  continuation-comment guard"
    rc=1
fi

echo ""
echo "=== Contract Drift Guard ==="
# Whole-repo only, like the boundary guard above and the ratchet below: the check
# reads the WORKING TREE, and this repo's tree is shared with other agent
# sessions, so a co-worker's unstaged edit would fail your commit for a change you
# did not make.  tools/hooks/pre-commit is deliberately staged-file-only for the
# same reason, and says so — a whole-repo scan is this script's job (CI + manual).
#
# Called with NO subcommand on purpose: a bare invocation runs every implemented
# subcommand, so the other cards' checker classes (modules, continuity, derived,
# swallows — see tools/check-contracts.sh) join this gate as they land rather
# than needing a second wiring edit here.
if "$REPO_ROOT/tools/check-contracts.sh"
then
    echo "  PASS  contract drift guard"
else
    echo "  FAIL  contract drift guard"
    rc=1
fi

echo ""
echo "=== §18.3 Count Ratchet ==="
if [[ "${1:-}" == "--staged" ]]
then
    # Skipped for a staged-only run on purpose: the ratchet counts the WORKING TREE,
    # and this repo's working tree is shared with other sessions — a co-worker's
    # unstaged edit would fail your commit for a rise you did not make.  The
    # whole-repo run (this script with no arguments, i.e. what CI and a manual
    # `tools/lint.sh` do) enforces it on the committed tree.
    echo "  SKIP  staged run — the ratchet counts the working tree; CI enforces it"
else
    if "$REPO_ROOT/tools/count-ratchet.sh"
    then
        echo "  PASS  §18.3 count ratchet"
    else
        echo "  FAIL  §18.3 count ratchet"
        rc=1
    fi
fi

echo ""
echo "=== CI Verdict Gate ==="
# Whole-repo only, like every guard above: a verdict check needs the network, and
# no commit should depend on egress — the reason tools/hooks/pre-commit is
# staged-file-only and says so.  This repo's ci.yml has no `concurrency:`, so a
# superseded run QUEUES rather than being cancelled: the check matches runs by
# headSha and reads queued/in-progress as "no verdict yet", never as green.  An
# unexempted RED main fails here.
#
# STRICT (2026-09-27) — this REVERSES the choice this comment used to record ("being unable
# to READ the verdict does not [fail], so tools/lint.sh is not the reason CI fails when the
# network is absent").  The reversal is deliberate, and the gate's own two bugs are the
# reason: a gh it could not resolve (0c1977da) and a stored credential it silently depended
# on (78f84b02), each of which degraded every verdict to UNKNOWN while this step printed
# PASS.  A gate that passes when it cannot read enforces nothing, and "nothing breaks" is
# exactly the failure mode this repo works to remove.  The cost is deliberate too: a broken
# read now shows up as a failed lint job — named in its message, cleared by a re-run —
# rather than as a silent PASS.  Nothing here makes a LOCAL COMMIT depend on egress: the
# staged run skips this gate entirely, so the strictness lands in CI and in a deliberate
# whole-tree run.  Escape, for a known outage, must be said out loud:
#   CI_STATUS_ALLOW_UNKNOWN=1 tools/lint.sh
if [[ "${1:-}" == "--staged" ]]
then
    echo "  SKIP  staged run — the verdict check needs egress; CI and a manual run enforce it"
else
    # shellcheck source=tools/python-runtime.sh
    source "$REPO_ROOT/tools/python-runtime.sh"
    _ci_status_py="$(_tac_python_path "$REPO_ROOT")"
    # --cache-ttl 0: the probe's own cache is 600 s by default, and this gate judges
    # the PUSHED TIP — reusing a verdict from up to ten minutes ago means judging the
    # PREVIOUS tip.  Measured 2026-10-11 (load 16.2): a cached read reported the
    # newest completed run without its conclusion where a live read reported
    # `success`, which is exactly the stale-verdict shape that can pass a red tip.
    # The live read costs ~1.5 s (0.080 s cached vs 1.584/1.660 s live) inside a push
    # that already takes minutes, so the cache buys nothing worth that risk here.
    _ci_status_args=(--fail --strict-unknown --cache-ttl 0)
    if [[ "${CI_STATUS_ALLOW_UNKNOWN:-0}" == "1" ]]
    then
        _ci_status_args=(--fail --cache-ttl 0)
        echo "  NOTE  CI_STATUS_ALLOW_UNKNOWN=1 — an UNKNOWN verdict will not fail this run"
    fi
    # PYTHONPATH carries the repo root for the child.  A script-path run puts only the
    # SCRIPT's directory (`scripts/`) on sys.path, so `from tools.fsutil import …` in
    # check_ci_status.py resolves here only when something else supplies the root.  On
    # this box that something is `.venv/.../ubuntu_console.pth`, which nothing in the
    # repo writes; CI has no such file, so the gate died with ModuleNotFoundError: No
    # module named 'tools' and every push went red on the two jobs that run this lint
    # (measured 2026-11-22: runs 45049591270 and 44927624945).
    if PYTHONPATH="$REPO_ROOT${PYTHONPATH:+:$PYTHONPATH}" \
        "$_ci_status_py" "$REPO_ROOT/scripts/check_ci_status.py" "${_ci_status_args[@]}"
    then
        echo "  PASS  CI verdict gate"
    else
        echo "  FAIL  CI verdict gate"
        rc=1
    fi
fi

echo ""
echo "=== Hook Path Guard ==="
# GATE-HOOKSPATH-001.  The hooks that judge this tree must be THIS tree's hooks: a
# core.hooksPath pointing into a linked worktree keeps the gates green about another
# tree's content, and pointing nowhere makes git skip them with no error at all.
# Skipped under CI by the script itself (a runner has no developer hook config).
if "$REPO_ROOT/tools/check-hooks-path.sh"; then
    echo "  PASS  hook path guard"
else
    echo "  FAIL  hook path guard"
    rc=1
fi

echo ""
if (( rc == 0 ))
then
    echo "All checks passed."
else
    echo "Some checks failed - see above."
fi
exit "$rc"

# end of file

# end of file marker
