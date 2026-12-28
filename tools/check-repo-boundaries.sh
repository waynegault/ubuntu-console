#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 4
#   v4 (2026-12-28): document 2 prerequisite/error exit 2 codes (§18.3 9.7).
#   v3 (2026-12-27): add blank line after header so v2 changelog prose is not treated as a marker.
#   v2 (2026-12-22): the ripgrep probe swallow is classified at its site (`# swallow-ok:`).

set -euo pipefail

# Guardrail: ubuntu-console should not contain investigator implementation code.

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"

if ! command -v rg >/dev/null 2>&1; then
    echo "ERROR: rg (ripgrep) is required for boundary checks."
    # 2 = required tool rg not installed
    exit 2
fi

# `nas/` is a mirrored tree — the NAS tooling is deployed from here — so it is
# the one path that could carry investigator implementation code the guard would
# otherwise never see.  Scan it with the rest.
declare -a SEARCH_PATHS=("scripts" "tools" "bin" "tests" "nas")

declare -a FORBIDDEN_PATTERNS=(
    "pipeline/model_benchmark.py"
    "\\bBenchmarkCase\\b"
    "\\bBenchmarkResult\\b"
    "\\b_CONFIDENCE_SCORE\\b"
    "\\b_CONFIDENCE_ALIASES\\b"
    "\\b_normalize_confidence_label\\b"
    "counter-allegation taxonomy classification"
)

status=0
hit_file=$(mktemp)
for pattern in "${FORBIDDEN_PATTERNS[@]}"; do
    rg_rc=0
    # swallow-ok: rg's own diagnostics are superseded — rc is captured and rc>1 gets a named ERROR below
    rg -n -S --glob '!tools/check-repo-boundaries.sh' "$pattern" "${SEARCH_PATHS[@]}" >"$hit_file" 2>/dev/null || rg_rc=$?
    if (( rg_rc == 0 )); then
        echo "Boundary violation in ubuntu-console: pattern '$pattern' is present in source files:"
        cat "$hit_file"
        echo
        status=1
    elif (( rg_rc > 1 )); then
        # rc 2 = ripgrep error (bad pattern, unreadable target): fail closed
        # rather than reporting "clean" when the scan could not run.
        echo "ERROR: ripgrep failed (rc=$rg_rc) scanning pattern '$pattern'" >&2
        rm -f "$hit_file"
        # 2 = required tool rg not installed
    exit 2
    fi
done
rm -f "$hit_file"

if (( status == 0 )); then
    echo "Boundary check passed (ubuntu-console)."
fi

exit "$status"
# end of file
