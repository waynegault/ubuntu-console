#!/usr/bin/env bash
# ci-watch.sh — wait for the run that JUDGES a commit, then report its verdict from artifacts.
#
# WHY (measured 2026-12-11/12): watching CI by hand failed three ways in one evening.
#   1. A push fires SEVERAL workflows for the same SHA.  `gh run list` newest-first answered
#      the `Secret Scan` run, a one-job workflow that concludes success early, so a watcher
#      armed on "the newest run for the tip" reported green for a commit whose CI was red.
#   2. The LIVE TAP is not the verdict.  A watcher read `ok=1415 notok=0` mid-suite and
#      reported it as green; the suite settled at one red minutes later.
#   3. A run reads `queued` for minutes after its push, so a single-shot lookup finds nothing
#      and a loop that gives up reports "no run" for a run that starts a minute later.
#
# This tool encodes all three: it selects by workflow AND sha, waits for `completed`, and
# reads the TAP tally from the UPLOADED artifact (never the live file, which the job deletes).
#
# Usage:
#   ci-watch.sh [--workflow CI] [--timeout-minutes 90] [--poll-seconds 60] [<sha>]
#
# With no <sha> the tip of origin/main is used.  Exit: 0 the run concluded success; 1 the run
# concluded anything else; 2 no run appeared within the timeout (a NOT-RUN, never a pass).
#
# Module Version: 2
#   v2 (2026-12-12): stderr through one `warn` helper and every non-0/1 exit explained, so the
#     tool adds no §18.3 row of its own.
#   v1 (2026-12-12): first cut, from the three watching failures above.
set -uo pipefail

WORKFLOW="CI"
TIMEOUT_MIN=90
POLL=60
SHA=""
while (( $# > 0 )); do
    case "$1" in
        # no *) arm needed: anything that is not an option is the sha (taken below).
        --workflow)       WORKFLOW="${2:-CI}"; shift 2 ;;
        --timeout-minutes) TIMEOUT_MIN="${2:-90}"; shift 2 ;;
        --poll-seconds)   POLL="${2:-60}"; shift 2 ;;
        -h|--help)        sed -n '2,26p' "$0"; exit 0 ;;
        *) SHA="$1"; shift ;;
    esac
done

# warn — one message per call, on stderr, the shape tools/check-hooks-path.sh uses.
warn() {
    {
        printf 'ci-watch: %s\n' "$*"
    } >&2
}

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT" || exit 64   # 64 = EX_USAGE (not run from the repo)

if [[ -z "$SHA" ]]; then
    # swallow-ok: an offline box keeps the local ref, which is still a valid sha to watch
    git fetch -q origin 2>/dev/null
    SHA="$(git rev-parse origin/main)"
fi
SHORT="${SHA:0:8}"

# find_run — the judging run's id for this sha and workflow, empty when none exists yet.
find_run() {
    # swallow-ok: an API hiccup yields no run, which the caller reports as NOT-RUN
    gh run list --limit 40 --json databaseId,workflowName,headSha 2>/dev/null \
        | python3 -c '
import json,sys
sha, wf = sys.argv[1], sys.argv[2]
try:
    rows = json.load(sys.stdin)
except Exception:
    print(""); raise SystemExit
hits = [r for r in rows if r.get("headSha","").startswith(sha) and r.get("workflowName")==wf]
print(hits[0]["databaseId"] if hits else "")
' "$SHORT" "$WORKFLOW"
}

deadline=$(( SECONDS + TIMEOUT_MIN * 60 ))
RUN=""
while (( SECONDS < deadline )); do
    RUN="$(find_run)"
    [[ -n "$RUN" ]] && break
    sleep "$POLL"
done
if [[ -z "$RUN" ]]; then
    warn "NO RUN for $SHORT on workflow $WORKFLOW within $TIMEOUT_MIN min — a NOT-RUN, not a pass"
    exit 2   # 2 = NO RUN appeared; never a pass
fi
printf 'ci-watch: run %s judges %s (%s)\n' "$RUN" "$SHORT" "$WORKFLOW"

while (( SECONDS < deadline )); do
    # swallow-ok: a transient read failure leaves status empty, and the loop retries
    status="$(gh run view "$RUN" --json status --jq .status 2>/dev/null)"
    [[ "$status" == "completed" ]] && break
    sleep "$POLL"
done
if [[ "$status" != "completed" ]]; then
    warn "run $RUN still $status after $TIMEOUT_MIN min — no verdict"
    exit 2   # 2 = the run never completed; never a pass
fi

# swallow-ok: a failed read leaves it empty, reported as "unknown" three lines down
conclusion="$(gh run view "$RUN" --json conclusion --jq .conclusion 2>/dev/null)"
gh run view "$RUN" --json jobs --jq '.jobs[]|"  \(.name): \(.conclusion // .status)"'

# The TAP tally comes from the UPLOADED artifact.  The live file under _work/_temp is deleted
# when the job ends, and reading it mid-run is how a 1,415/0 snapshot got reported as green.
# swallow-ok: no matching artifact IS the answer — a run with none simply skips the tally
# swallow-ok: no matching artifact IS the answer — a run with none simply skips the tally
_arts="repos/{owner}/{repo}/actions/runs/$RUN/artifacts"
# swallow-ok: no matching artifact IS the answer — a run with none simply skips the tally
art="$(gh api "$_arts" --jq '.artifacts[].name' 2>/dev/null | grep -m1 '^unit-tests-' || true)"
if [[ -n "$art" ]]; then
    tmp="$(mktemp -d)"
    if gh run download "$RUN" -n "$art" -D "$tmp" >/dev/null 2>&1; then
        # swallow-ok: a tap with no ok line yields 0, which is the true count
        ok="$(grep -ch '^ok ' "$tmp"/*.tap 2>/dev/null || echo 0)"
        # swallow-ok: a tap with no red line yields 0, which is the true count
        bad="$(grep -ch '^not ok' "$tmp"/*.tap 2>/dev/null || echo 0)"
        printf 'ci-watch: unit TAP from artifact: ok=%s not-ok=%s\n' "$ok" "$bad"
        # swallow-ok: zero reds IS the good answer; grep exits 1 and prints nothing
        grep -h '^not ok' "$tmp"/*.tap 2>/dev/null | head -5 || true
    fi
    rm -rf "$tmp"
fi

printf 'ci-watch: CONCLUSION %s\n' "${conclusion:-unknown}"
[[ "$conclusion" == "success" ]] && exit 0
exit 1

# end of file
