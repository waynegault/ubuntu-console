#!/usr/bin/env bash
# shellcheck shell=bash
# ==============================================================================
# test-count.sh — the accurate test count for this repo, in one command
# ==============================================================================
# Why this exists (measured 2026-11-05): the VS Code Testing view's headline
# number is NOT a count of tests.  It sums every registered test provider, and
# this workspace had two — ms-python.python (pytest) and kherring.bats-test-runner,
# which listed every .bats file and every @test a SECOND time beside the pytest
# bridge that already exposes each case.  The view read 4,3xx while pytest
# collected 2,577, and moved whenever either half changed; the BATS half of its
# total was also parsed by regex, so it even invented cases from @test text inside
# comments and printf strings.
#
# The extension was removed on both boxes on 2026-12-12, so the panel now lists
# pytest alone.  The panel figure is still printed, computed from whatever
# providers ARE installed, because an extension can return and the question
# "is this headline a count?" recurs the moment it does.
#
# pytest is the count of record because tests/test_bats_bridge.py makes every
# BATS @test a pytest item, so pytest reports each test exactly once.
#
# Usage:
#   tools/test-count.sh
# ==============================================================================
# Module Version: 4
#   v4 (2026-12-22): set -e joins set -uo pipefail.  Audit: both `collected` calls
#     are behind `|| exit 1`, the grep -c reads capture rc explicitly, and every
#     remaining command is an assignment, a guarded test, or a printf.
#   v3 (2026-12-12): the panel figure reads VS Code's extension REGISTRY, not the extension
#     directory — an uninstalled extension leaves its directory on disk until the window
#     reloads, so the glob reported 6557 for a panel listing 4015 (measured).
#   v2 (2026-12-12): prints the VS Code panel's figure beside the repo's, computed from the
#     provider set installed on this box and labelled with which providers it sums, so
#     neither box's headline is mistaken for a count.
#   v1 (2026-11-05): the pytest/BATS split.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PY="$ROOT/.venv/bin/python3"

if [[ ! -x "$PY" ]]; then
    echo "test-count: no interpreter at $PY — create the venv (README: Development)" >&2
    exit 1
fi

# collected <pytest args...> — prints pytest's own collected total.
# Nothing is discarded: a failing collection is reported whole, because a
# suppressed stderr would turn "could not collect" into an empty number.
collected() {
    local out rc=0 total
    out="$("$PY" -m pytest --collect-only -q "$@" 2>&1)" || rc=$?
    if [[ "$rc" -ne 0 ]]; then
        echo "test-count: 'pytest --collect-only $*' failed (rc=$rc):" >&2
        printf '%s\n' "$out" >&2
        return 1
    fi
    total="$(printf '%s\n' "$out" | sed -n 's/^\([0-9][0-9]*\) tests\? collected.*/\1/p' | tail -1)"
    if [[ -z "$total" ]]; then
        echo "test-count: could not read a collected total from pytest output:" >&2
        printf '%s\n' "$out" >&2
        return 1
    fi
    printf '%s' "$total"
}

tests_total="$(collected tests)" || exit 1
python_total="$(collected tests --ignore=tests/test_bats_bridge.py)" || exit 1
full_total="$(collected)" || exit 1

# BATS cases, counted over the same directories tests/bats-suites.tsv names.
# grep -c exits 1 on a zero count, which is the number this wants, not a fault.
bats_total=0
for f in "$ROOT"/tests/*.bats "$ROOT"/tests/unit/*.bats "$ROOT"/tests/integration/*.bats; do
    [[ -f "$f" ]] || continue
    rc=0
    n="$(grep -c '^@test ' "$f")" || rc=$?
    if [[ "$rc" -gt 1 ]]; then
        echo "test-count: cannot read $f (grep rc=$rc)" >&2
        exit 1
    fi
    bats_total=$((bats_total + n))
done

bridge_total=$((tests_total - python_total))
meta_total=$((bridge_total - bats_total))
if [[ "$meta_total" -lt 0 ]]; then
    echo "test-count: the bridge holds $bridge_total items but $bats_total @test cases" >&2
    echo "  were counted — the case globs here and in tests/bats-suites.tsv disagree." >&2
    exit 1
fi

printf 'ubuntu-console test count\n\n'
printf '  BATS @test cases                    %6s\n' "$bats_total"
printf '  pytest items in tests/              %6s   (what VS Code runs)\n' "$tests_total"
printf '    via the BATS bridge               %6s   (%s cases + %s meta-cases)\n' \
    "$bridge_total" "$bats_total" "$meta_total"
printf '    plain Python items                %6s\n' "$python_total"
printf '  full suite (pytest.ini + nas/)      %6s\n' "$full_total"
# THE PANEL FIGURE, MEASURED RATHER THAN DESCRIBED (2026-12-12).  The total below used to
# be a sentence telling the reader the view "counts the BATS half twice"; both boxes then
# had to work out by hand whether it applied.  It is now the number itself, computed from
# the provider set actually installed on THIS box, so neither headline can be mistaken
# for a count.
#
# The BATS tree is a second provider only while kherring.bats-test-runner is installed:
# measured 2026-12-12, the ASUS box read 4011 with it and the Dell read 4010 without, at
# commits one case apart — so the panel figure names the providers it sums, never a bare
# total.
# THE REGISTRY IS THE ORACLE, NOT THE DIRECTORY (measured 2026-12-12).  Uninstalling leaves the
# extension's directory on disk until the window reloads, so a directory glob reported the BATS
# tree as installed while VS Code's own registry had already dropped it — the figure would have
# said 6557 for a panel that lists 4015.  Read `extensions/extensions.json`, which is what the
# editor loads.
panel_total="$tests_total"
panel_note="pytest alone"
_ext_json="$HOME/.vscode-server/extensions/extensions.json"
[[ -f "$_ext_json" ]] || _ext_json="$HOME/.vscode/extensions/extensions.json"
if [[ -f "$_ext_json" ]] && grep -q 'kherring.bats-test-runner' "$_ext_json"; then
    panel_total=$((panel_total + bridge_total))
    panel_note="pytest + BATS tree; BATS counted twice"
fi

printf '\n'
printf '  VS Code panel (pytest + BATS tree)  %6s   (%s)\n' "$panel_total" "$panel_note"
printf '\n'
printf 'The panel figure is not a test count: it sums the registered providers, so with\n'
printf 'kherring.bats-test-runner installed the BATS half appears twice.  Compare the\n'
printf 'panel with a panel, and a count with "BATS @test cases" + "plain Python items".\n'

# end of file
