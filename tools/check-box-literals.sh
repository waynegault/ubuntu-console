#!/usr/bin/env bash
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# check-box-literals.sh — refuse one box's own literal in code BOTH boxes run.
# Module Version: 2
#   v2 (2026-12-28): document 2 usage/setup exit 2 codes (§18.3 9.7).
#   v1 (2026-12-16): first cut.  AGENTS.md §1 and docs/box-sensitive-code.md §1 state the rule;
#     nothing enforced it outside tools/box's own unit tests, so the class survived review.
#     Measured the same day: seven shared lines carried the Dell's 18081 as LLM_SERVICE_PORT's
#     fallback, and with the profile unmatched on this box `so` reported "Local LLM offline"
#     against a port nothing serves — a false symptom that sent the diagnosis to a model store.
#
# WHAT IT REFUSES.  A file under bin/, scripts/ or tools/ (the shared, both-boxes code) must not
# carry a fact that belongs to ONE box, unless that file's subject IS the boxes.  The facts are
# DERIVED, never pasted: every *_PORT the host profiles declare, every profile id (a conf's own
# file name), and the two machines' hostnames.  A profile added tomorrow extends the set with no
# edit here, so the gate cannot drift from config/hosts.d.
#
# WHAT IT ALLOWS.
#   tools/box/**                   the profile model itself — it exists to name the boxes
#   tools/check-box-literals.sh    this file, which must name them to forbid them
#   tests/**                       not scanned: a case that SIMULATES a box is the point of it
#   comments                       the standard asks you to record which box you measured on
#   `# box-literal-ok: <reason>`   an explicit, reviewable exception on the line itself
#
# WHY COMMENTS AND DOCSTRINGS ARE SKIPPED.  Every fix in this repo names the box it was measured
# on — that is required, not forbidden.  Only a line that can EXECUTE is a literal the other box
# would act on.  Python docstrings are skipped with a small state machine for the same reason.
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# --root <dir> scans ANOTHER checkout.  A case needs a tree it can plant a literal in without
# writing into the working copy, and the derived facts must come from that tree's own profiles.
while (( $# ))
do
    case "$1" in
        --root) REPO_ROOT="${2:?--root needs a directory}"; shift 2 ;;
        # 2 = invalid CLI usage
        *) echo "usage: $0 [--root DIR]" >&2; exit 2 ;;
    esac
done
cd "$REPO_ROOT"

# ---- the forbidden set, derived from the host profiles ----------------------
# grep/find exit 1 when the profiles declare nothing at all; that is the vacuous state the guard
# below refuses by name, so the empty result is carried in a variable rather than the status.
_ports_raw="$(grep -hoE '[A-Z_]+_PORT:=[0-9]+' config/hosts.d/*.conf)" || _ports_raw=""
_ids_raw="$(find config/hosts.d -maxdepth 1 -name '*.conf' -printf '%f\n')" || _ids_raw=""
_ports="$(printf '%s\n' "$_ports_raw" | grep -oE '[0-9]+$' | sort -u | paste -sd'|')" || _ports=""
_ids="$(printf '%s\n' "$_ids_raw" | sed 's/\.conf$//' | sort | paste -sd'|')" || _ids=""
_hosts='ProArtH7607|XPS15-9520'

# An empty set would make this gate pass vacuously — the exact failure it exists to catch.
if [[ -z "$_ports" || -z "$_ids" ]]
then
    echo "ERROR: cannot derive the box facts from config/hosts.d — refusing to pass vacuously." >&2
    exit 2  # 2 = cannot derive box facts from config/hosts.d
fi

# __allowed <path> — 0 when the path's subject IS the boxes (or is this gate itself).
function __allowed() {
    case "$1" in
        tools/box/*) return 0 ;;
        tools/check-box-literals.sh) return 0 ;;
        *) return 1 ;;
    esac
}

# __code_lines <file> — "LINENO:TEXT" for every line that can execute.
# Shell comments (`^#`) and Python docstrings are dropped; everything else is code.
function __code_lines() {
    case "$1" in
        *.py)
            awk '
                BEGIN { doc = 0 }
                {
                    line = $0
                    if (doc) {
                        # inside a docstring: skip, and leave it when the same delimiter closes
                        if (line ~ /"""/ || line ~ /\x27\x27\x27/) { doc = 0 }
                        next
                    }
                    # a comment is not code, exactly as in the shell branch below
                    if (line ~ /^[[:space:]]*#/) { next }
                    # a line whose first token is a triple quote opens a docstring
                    if (line ~ /^[[:space:]]*"""/ || line ~ /^[[:space:]]*\x27\x27\x27/) {
                        # a single-line docstring opens and closes together
                        if (line !~ /"""[^"]*"""/ && line !~ /\x27\x27\x27[^\x27]*\x27\x27\x27/) { doc = 1 }
                        next
                    }
                    printf "%d:%s\n", FNR, line
                }
            ' "$1"
            ;;
        *)
            # `grep -v` exits 1 when EVERY line is a comment, which is a legitimate empty answer:
            # the assignment keeps that status out of the pipeline without hiding a real failure.
            _code="$(grep -nvE '^[[:space:]]*#' "$1")" || _code=""
            printf '%s\n' "$_code"
            ;;
    esac
}

_fail=0
_scanned=0
_pat="(${_ids}|${_hosts}|${_ports})"
while IFS= read -r _f
do
    __allowed "$_f" && continue
    _scanned=$(( _scanned + 1 ))
    # ONE pass per file, not one per line: a 7,000-line script would otherwise fork twice a line.
    # awk does the match AND the escape filter together, so no pipeline status has to be
    # discarded — grep's "no match" exit 1 is this gate's clean case, and swallowing it is the
    # very success-without-a-write shape the gate exists to remove.
    while IFS= read -r _ln
    do
        [[ -n "$_ln" ]] || continue
        printf '%s:%s: %s\n' \
            "$_f" "${_ln%%:*}" \
            "$(printf '%s' "${_ln#*:}" | grep -oE "$_pat" | head -1)"
        _fail=1
    done < <(__code_lines "$_f" \
        | awk -v pat="$_pat" '$0 ~ pat && $0 !~ /box-literal-ok:/')
done < <(find bin scripts tools -maxdepth 1 -type f \( -name '*.sh' -o -name '*.py' \) | sort)

if (( _fail ))
then
    echo "" >&2
    echo "A single box's literal in shared code is silently right on that box and wrong on the" >&2
    echo "other (AGENTS.md §1, docs/box-sensitive-code.md §1).  Take the value from the host" >&2
    echo "profile, resolve it at runtime, or mark the line '# box-literal-ok: <reason>'." >&2
    exit 1
fi

echo "  PASS  no single-box literal in shared executable code (${_scanned} files)"

# end of file
