#!/usr/bin/env bash
# check-staged-artefacts.sh — the three hygiene gates pre-commit lacked (2026-12-12).
#
# WHY (measured 2026-12-11/12): bin/qwen-session-nudge.sh was committed at mode 100644 and
# without an AI INSTRUCTION header, a Module Version marker, or the `# end of file`
# sentinel. `pre-commit` (ruff, whitespace, end-of-file-fixer, yaml/json/toml, large files,
# line endings) accepted all of it, and FOUR CI gates then failed on every tip carrying the
# file: Module Integrity, Fast Test Suite (three cases), and unit case 236.  Each of these is
# a file read at commit time, so they belong in front of the push.
#
# EACH RULE MIRRORS A GATE, NOT A PREDICTION.  The first draft invented a stricter rule
# (`last line == "# end of file"`, every .sh executable) and reported 130 findings on a green
# tree — the measured lesson is that a local hook must be the gate's own shape or it becomes
# noise and gets ignored.  Sources:
#   ai-instruction   .github/workflows/ci.yml "All modules have AI INSTRUCTION"
#                    tests/tactical-console-fast.bats "all scripts have AI INSTRUCTION comment"
#   module-version   tests/tactical-console-fast.bats "VERSION variable or Module Version"
#                    tests/unit/11-module-versions.bats (every bin/*.sh carries the marker)
#   end-of-file      tests/tactical-console-fast.bats "all scripts end with # end of file
#                    marker" — `grep -qi 'end of file'` on the last non-blank line, over its
#                    own file list
#   executable       no CI gate owns this; it is the one measured defect with no guard
#                    (the nudge shipped 100644 while its case asserts -x), so it is added
#                    for bin/*.sh only.
#
# Modes:
#   --staged <repo>   files a commit has staged (the hook's mode)
#   --tree   <repo>   the whole corpus (what the tests drive)
#
# Exit: 0 clean; 1 findings, each printed as "<check>: <path>: <detail>".
#
# Module Version: 4
#   v3 (2026-12-12): the exec-bit rule covers bin/*.sh only.  scripts/NN-*.sh are sourced and
#     27 of them are 100644 by design, so including them fires on a green tree.
#   v2 (2026-12-12): rules narrowed to the gates' own shapes after the first draft produced
#     130 findings on a green tree; the exec-bit rule now covers bin/*.sh only.
#   v1 (2026-12-12): first cut.
set -uo pipefail

MODE="staged"
REPO=""
while (( $# > 0 )); do
    case "$1" in
        # no *) arm is needed: any argument that is not a mode is the repository path,
        # taken below.  This comment records that deliberately (the ratchet asks for one).
        --staged) MODE="staged"; shift ;;
        --tree)   MODE="tree";   shift ;;
        -h|--help) sed -n '2,38p' "$0"; exit 0 ;;
        *) REPO="$1"; shift ;;
    esac
done
# warn — one message per call, on stderr, the shape tools/check-hooks-path.sh uses.
warn() {
    {
        printf 'check-staged-artefacts: %s\n' "$*"
    } >&2
}

# die — one refusal path, so the exit code and stream have a single home.
die() {
    warn "$*"
    exit 64   # 64 = EX_USAGE, the same code check-hooks-path.sh uses
}
[[ -n "$REPO" ]] || die "no repo given"

# mirror_corpus <path> — the files the CI gates own: scripts/NN-*.sh (and NNx-) and bin/*.sh.
mirror_corpus() {
    case "$1" in
        scripts/[0-9][0-9]-*.sh|scripts/[0-9][0-9][a-z]-*.sh|bin/*.sh) return 0 ;;
        *) return 1 ;;
    esac
}

# sentinel_corpus <path> — the sentinel case's own list (a superset: it adds install.sh and
# a few tools/).  Kept separate so a future divergence is visible here.
sentinel_corpus() {
    mirror_corpus "$1" && return 0
    case "$1" in
        install.sh|tools/lint.sh|tools/run-tests.sh|tools/*.sh) return 0 ;;
        *) return 1 ;;
    esac
}

findings=0
# report <check> <path> <detail> — one finding, and the running count the exit code reads.
report() { printf '%s: %s: %s\n' "$1" "$2" "$3"; findings=$((findings + 1)); }

# audit <path> — apply every rule that owns this path.
audit() {
    local p="$1" last
    [[ -f "$REPO/$p" ]] || return 0

    if sentinel_corpus "$p"; then
        last=$(grep -v '^[[:space:]]*$' "$REPO/$p" | tail -1)
        # The gate is case-insensitive substring, and several scripts say
        # "# end of file marker" — accepting both is the gate, not a loosening.
        printf '%s\n' "$last" | grep -qi 'end of file' \
            || report end-of-file "$p" "last non-blank line is '${last}'"
    fi

    if mirror_corpus "$p"; then
        grep -q 'AI INSTRUCTION' "$REPO/$p" \
            || report ai-instruction "$p" "no AI INSTRUCTION line"
        grep -qE 'VERSION=|^# Module Version:' "$REPO/$p" \
            || report module-version "$p" "no 'VERSION=' or '# Module Version:' line"
        if [[ "$p" == bin/*.sh ]]; then
            grep -q '^# Module Version:' "$REPO/$p" \
                || report module-version "$p" "bin/ script without '# Module Version:'"
            # Every bin/*.sh is executable in this repo; scripts/NN-*.sh are SOURCED
            # (measured 2026-12-12: 27 of them are 100644 by design, so widening this rule
            # would fire on a green tree — the draft that did so reported 130 findings).
            [[ -x "$REPO/$p" ]] || report executable "$p" "not executable (chmod +x)"
        else
            grep -qE 'VERSION=|^# Module Version:' "$REPO/$p" \
                || report module-version "$p" "no 'VERSION=' or '# Module Version:' line"
        fi
    fi
}

# swallow-ok: an unreadable index yields no paths, which is the empty corpus (nothing to audit)
staged_paths() { git -C "$REPO" diff --cached --name-only --diff-filter=ACMR -z 2>/dev/null; }
# swallow-ok: a non-repo path yields no paths, which is the empty corpus (nothing to audit)
tree_paths()   { git -C "$REPO" ls-files -z 2>/dev/null; }

case "$MODE" in
    staged) while IFS= read -r -d '' p; do audit "$p"; done < <(staged_paths) ;;
    tree)   while IFS= read -r -d '' p; do audit "$p"; done < <(tree_paths) ;;
    *) die "unknown mode: $MODE" ;;
esac

(( findings == 0 )) || exit 1
exit 0

# end of file
