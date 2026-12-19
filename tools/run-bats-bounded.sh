#!/usr/bin/env bash
# run-bats-bounded.sh — run each BATS file under its own timeout, and name the one that wedged.
#
# WHY (measured 2026-12-11/12): a single case whose FIFO rendezvous never completed wedged the
# unit suite twice — once killed at the 45-minute job cap with its TAP at 1,651/1,681, then
# frozen for 57 minutes at 1,652/1,681.  Bats 1.11.1 has no per-test timeout, so the only
# bound was the job cap, and hitting it discards the whole run's verdict: every case after the
# wedge is unjudged and the red is not attributable.
#
# This runner gives each FILE its own bound.  A wedge now costs that file (and names it),
# while every file after it still runs and reports.  The per-file bound is generous on
# purpose — the slowest legitimate file is ~6 minutes — so it catches a hang, not a slow box.
#
# Usage:
#   run-bats-bounded.sh [--per-file-seconds N] [--formatter tap] file...
#
# Exit: 0 all files passed; 1 a file failed; 2 a file hit its bound (a WEDGE, named).
#
# Module Version: 2
#   v2 (2026-12-12): stderr through one `warn` helper and every non-0/1 exit explained.
#   v1 (2026-12-12): first cut, from the two wedges of 2026-12-11/12.
set -uo pipefail

# warn — one message per call, on stderr, the shape tools/check-hooks-path.sh uses.
warn() {
    {
        printf 'run-bats-bounded: %s\n' "$*"
    } >&2
}

PER_FILE=900
FORMATTER="tap"
FILES=()
while (( $# > 0 )); do
    case "$1" in
        # no *) arm needed: anything that is not an option is a test file (taken below).
        --per-file-seconds) PER_FILE="${2:-900}"; shift 2 ;;
        --formatter)        FORMATTER="${2:-tap}"; shift 2 ;;
        -h|--help)          sed -n '2,24p' "$0"; exit 0 ;;
        *) FILES+=("$1"); shift ;;
    esac
done
(( ${#FILES[@]} > 0 )) || { warn "no test files given"; exit 64; }   # 64 = EX_USAGE

wedged=0
failed=0
for f in "${FILES[@]}"; do
    [[ -f "$f" ]] || continue
    start=$SECONDS
    timeout --kill-after=30 "$PER_FILE" bats --formatter "$FORMATTER" "$f"
    rc=$?
    took=$(( SECONDS - start ))
    case "$rc" in
        0)  printf '# file ok      %5ss  %s\n' "$took" "$f" ;;
        124|137)
            warn "$(printf '# WEDGED       %5ss  %s  (hit the %ss per-file bound; the rest of the suite still runs)' \
                "$took" "$f" "$PER_FILE")"
            wedged=$((wedged + 1)) ;;
        *)
            warn "$(printf '# file FAILED  %5ss  %s  (rc=%s)' "$took" "$f" "$rc")"
            failed=$((failed + 1)) ;;
    esac
done

warn "$(printf '# summary: %d file(s), %d failed, %d wedged' "${#FILES[@]}" "$failed" "$wedged")"
(( wedged == 0 )) || exit 2   # 2 = a file wedged; named above
(( failed == 0 )) || exit 1
exit 0

# end of file
