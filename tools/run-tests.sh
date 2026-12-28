#!/usr/bin/env bash
# shellcheck shell=bash
# ==============================================================================
# run-tests.sh — Tactical Console Test Runner
# ==============================================================================
# Runs Python tests via pytest and BATS suites directly with live TAP display.
#
# Usage:
#   tools/run-tests.sh                    # all tests (default)
#   tools/run-tests.sh --fast             # fast static-analysis tests only
#   tools/run-tests.sh --llm              # with LLM-dependent tests
#   tools/run-tests.sh --integration      # with integration tests
#   tools/run-tests.sh --jobs N           # run up to N BATS cases in parallel
#   tools/run-tests.sh -- --filter "bash" # pass extra args to bats
# ==============================================================================
# Module Version: 20
#   v20 (2026-12-28): document missing-bats exit 2 code (§18.3 9.7).
#   v19 (2026-12-28): document 4 output formatting helpers directly above definitions (§18.3 9.5).
#   v18 (2026-12-28): add explicit *) default arms to 2 status/line case blocks (§18.3 4.2.4).
#   v17 (2026-12-27): remove orphan swallow-ok prefix above glob-reading while loop.
#   v14 (2026-12-19): class-aware re-entrancy — pass through only inside a
#     measure/batch session; inside serve it re-execs through
#     `heavy-job --class batch` and takes the main lock it does not hold.
#   v13 (2026-12-19): heavy-job --class batch — a test suite saturates
#     but measures nothing, so it must not starve serving (model use).
#   v12 (2026-12-13): add --jobs/-j N (and BATS_JOBS) for parallel BATS execution
#   inside _run_bats_file, and classify all remaining swallow sites explicitly.
#   v11 (2026-11-19): the sandbox's failure line goes through test_line, the file's
#   own stderr helper, instead of a hand-written printf (ratchet 10.7).  test_line is
#   defined further down, but nothing between the two points calls it, so the helper
#   is bound by the time the exit-2 branch can run.
#   v10 (2026-11-19): every suite inherits a SANDBOXED LLM store.  The operator's
#   shell exports the live paths and the runner passed them through, so a suite that
#   did not pin LLM_STATE_DIR / LLM_REGISTRY / LLAMA_MODEL_DIR wrote production —
#   631 of 782 scan backups were fixtures, 286 row-999 logs, stub.gguf failure
#   tallies, and a 0-byte beta.gguf in the model store (measured 2026-11-19).  The
#   sandbox sits under TAP_DIR, so the existing EXIT trap removes it.
#   v9 (2026-11-19): every suite is bounded by the budget tests/bats-suites.tsv already
#   carries.  The table's per-case and per-file budgets were honoured by the pytest
#   bridge and ignored here, so a wedged case had no bound at all (measured: a 2 h 9 m
#   stall at case 833).  BATS_TEST_TIMEOUT bounds each case — bats marks it "not ok ...
#   # timeout after Ns" and carries on — and `timeout` bounds the file; a file that hits
#   its budget is named and reddens the run.  Also drops the repo-wide __pycache__ purge
#   before pytest: Python invalidates bytecode by source mtime and size, so the walk
#   protected nothing and defeated the cache it was meant to protect.
#   v8 (2026-11-19): `unittest` now ends with a junit record and one summary.  The bats
#   half is TAP, which nothing outside this script reads, so each suite's TAP is kept and
#   converted (tools/tap_to_junit.py) while the pytest half writes its own report
#   (--junitxml in pytest.ini addopts); scripts/pytest_junit_summary.py then prints counts,
#   failures and the slowest cases across BOTH halves.  Previous reports are deleted at
#   the start, so a summary can only describe this run — a stale file would otherwise be
#   reported as this run's results.  REPO_ROOT is also resolved with -P, matching
#   install.sh, whose canonical loader/symlink targets three install suites compare
#   against (they failed when the run was started through the ~/ubuntu-console symlink).
#   v7 (2026-11-19): a BATS case can no longer wedge the run on the operator's terminal.
#   bats was started with the caller's stdin, so a case reaching a `read` prompt inherited
#   the pty and blocked forever — bats has no per-test timeout — while the same case
#   passed in CI, where stdin is not a tty.  Measured: the run printed its last case at
#   833, 2 h 9 m in, blocked in 14-registry-identity #32 ("a byte-identical pair ... off a
#   terminal").  bats now runs with its stdin on /dev/null.
#   v6 (2026-10-15): the duration-anomaly helper no longer hides its own failures.  It used
#   a bare `python3`, interpolated the durations path INTO the program text, swallowed
#   every error with `except: sys.exit(0)`, and discarded stderr with `2>/dev/null` - so a
#   detector that could not read the file printed exactly what a clean run prints ("No
#   duration anomalies detected").  Now: the venv interpreter when present, the path as
#   ARGV, `except (OSError, ValueError)` naming the failure on stderr, and no redirect.
#   v5 (2026-10-01): the full suite routes through bin/heavy-job, so a ~30-minute
#   saturating run cannot overlap another heavy job — see the prologue after `set -uo pipefail`.
# No -e on purpose: the runner must execute every suite and print the summary even
# when one fails. With -e the first failing suite would abort the run and the
# summary — the thing this script exists to produce — would never be printed.
# (docs/inspection.md 3.3)
set -uo pipefail

# ── Box-wide heavy-job serialisation (bin/heavy-job) ─────────────────────────
# The full suite is a saturating job: it bridges every BATS case and runs the
# Python tests, ~30 min of the box.  At most ONE heavy job runs at a time (two
# oversubscribe all 16 cores and starve every interactive turn — bin/heavy-job
# records the measurement).  Class-aware re-entrancy: a measure/batch
# ancestor already holds main and passes through; a serve ancestor does
# not, so the suite re-execs through heavy-job --class batch.  Resolved from this
# script's own location, so the guard does not depend on ~/.local/bin being on
# PATH (a CI runner's PATH is not the box's).
if [[ "${HEAVY_JOB_HELD:-}" != "measure" && "${HEAVY_JOB_HELD:-}" != "1" && "${HEAVY_JOB_HELD:-}" != "batch" ]]; then
    exec "$(cd "$(dirname "$0")/.." && pwd)/bin/heavy-job" --class batch \
        "${BASH:-bash}" "${BASH_SOURCE[0]}" "$@"
fi

# -P: the path handed to bats becomes $BATS_TEST_FILENAME, and the suites derive
# their own REPO_ROOT from it.  install.sh canonicalises with `pwd -P`, so a run
# started through the ~/ubuntu-console symlink compared a symlinked root against
# canonical `readlink -f` targets and failed five install cases (2026-11-19).
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"

# The bats half is streamed for the operator but also kept: one TAP file per suite
# lets tools/tap_to_junit.py turn this run into junit without losing which file a
# case came from.  Removed on exit.
TAP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tac-tap.XXXXXX")" || {
    # Routed through the file's own output helper (§10.7) and on stderr, because the
    # run never started.
    test_line "ERROR: cannot create a temp dir for the TAP record." >&2
    # 2 = required bats test runner not installed
    exit 2  # environment error, like the missing-bats check; a test failure is 1
}
trap 'rm -rf "$TAP_DIR"' EXIT

# ── Hermetic LLM state (AGENTS.md §4) ───────────────────────────────────────
# The operator's shell exports the LIVE store paths (env.sh names
# LLM_STATE_DIR=~/models/.llm, LLM_REGISTRY=~/models/active/models.conf and
# LLAMA_MODEL_DIR=~/models/active), and every suite inherited them.  A suite that
# did not pin all three then wrote production: measured 2026-11-19, 631 of 782 scan
# backups in ~/models/.llm/backups were Alpha/Beta/Gamma fixtures, 286 rows-999 logs
# sat beside the real autotune logs, autotune-failures.tsv carried stub.gguf tallies,
# and a 0-byte beta.gguf appeared in the model store.
#
# The sandbox lives under TAP_DIR, so the EXIT trap above removes it with the TAP
# record.  A suite that genuinely needs the live paths must export them itself.
# shellcheck source=tools/test-state-sandbox.sh
source "$REPO_ROOT/tools/test-state-sandbox.sh"
if ! tac_test_state_sandbox "$TAP_DIR/llm"
then
    # Routed through the file's own stderr helper (10.7), not a hand-written printf.
    test_line "ERROR: cannot create the test LLM sandbox under $TAP_DIR." >&2
    # 2 = required bats test runner not installed
    exit 2  # environment error, like the TAP-dir failure above; a test failure is 1
fi

# A summary must describe THIS run, so drop the previous run's reports before
# anything can fail and leave an old one in place.
mkdir -p "$REPO_ROOT/.pytest_cache"
rm -f "$REPO_ROOT/.pytest_cache/bats.xml" "$REPO_ROOT/.pytest_cache/unittest.xml"

# ── Per-suite budgets (tests/bats-suites.tsv) ────────────────────────────────
# The table carries a per-case and a per-file budget, and the pytest bridge honours
# both.  This runner honoured neither, so a hung case had no bound at all (measured
# 2026-11-19: a 2 h 9 m stall at case 833).  Read the same table rather than
# restating the numbers here.
declare -A _SUITE_PERCASE=() _SUITE_FILEBUDGET=()

# _load_suite_budgets — read the per-case and per-file budgets from the suite table.
_load_suite_budgets() {
    local path _marker percase filebudget f
    while IFS=$'\t' read -r path _marker percase filebudget; do
        [[ -n "$path" && "$path" != \#* ]] || continue
        [[ "$percase" =~ ^[0-9]+$ && "$filebudget" =~ ^[0-9]+$ ]] || continue
        if [[ "$path" == *'*'* ]]; then
            # A glob row that matches nothing contributes no budget; the
            # table's coverage is checked by the bridge, not here.
            while IFS= read -r f; do
                [[ -n "$f" ]] || continue
                _SUITE_PERCASE["${f#"$REPO_ROOT"/}"]="$percase"
                _SUITE_FILEBUDGET["${f#"$REPO_ROOT"/}"]="$filebudget"
            # swallow-ok: compgen exits 1 when a glob matches nothing; bridge validates coverage
            done < <(compgen -G "$REPO_ROOT/$path" || true)
        else
            _SUITE_PERCASE["$path"]="$percase"
            _SUITE_FILEBUDGET["$path"]="$filebudget"
        fi
    done < "$REPO_ROOT/tests/bats-suites.tsv"
}
_load_suite_budgets

# Fail fast: without bats every suite silently produces zero results, which the
# summary would otherwise report as "ALL N TESTS PASSED".
if ! command -v bats >/dev/null 2>&1
then
    echo "ERROR: 'bats' is not installed or not on PATH; cannot run BATS suites." >&2
    echo "       Install it (sudo apt install bats, or npm i -g bats) and retry." >&2
    # 2 = required bats test runner not installed
    exit 2
fi

# ── Colours ──────────────────────────────────────────────────────────────────
C_Reset=$'\e[0m'
C_Green=$'\e[32m'
C_Red=$'\e[31m'
C_Yellow=$'\e[33m'
C_Dim=$'\e[2m'
C_BoldGreen=$'\e[1;32m'
C_BoldRed=$'\e[1;31m'

PASS_SYMBOL=$'\u2713'
FAIL_SYMBOL=$'\u2717'

# ── Drawing helpers (plain, no box) ─────────────────────────────────────────
header()     { printf '\033[1m%s\033[0m\n' "  $*"; }
# Print a dimmed subheader line.
subheader()  { printf '\033[2m%s\033[0m\n' "  $*"; }
# Print an indented test status line.
test_line()  { printf '  %s\n' "$*"; }
# Print a bold section summary line.
summary()    { printf '\n\033[1m%s\033[0m\n' "  $*"; }
# Print a blank separator line.
spacer()     { echo; }

# ── Parse flags ──────────────────────────────────────────────────────────────
_MODE="all"
_BATS_JOBS="${BATS_JOBS:-1}"
_EXTRA_ARGS=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --all)          _MODE="all";          shift ;;
        --llm)          _MODE="llm";          shift ;;
        --integration)  _MODE="integration";  shift ;;
        --fast)         _MODE="fast";         shift ;;
        -j|--jobs)
            if [[ $# -lt 2 ]]; then
                test_line "ERROR: $1 requires a positive integer argument." >&2
                # 2 = required bats test runner not installed
    exit 2  # usage error: missing value for --jobs/-j flag
            fi
            _BATS_JOBS="$2"
            shift 2
            ;;
        --jobs=*)
            _BATS_JOBS="${1#--jobs=}"
            shift
            ;;
        --)             shift; _EXTRA_ARGS+=("$@"); break ;;
        *)              _EXTRA_ARGS+=("$1");   shift ;;
    esac
done
if ! [[ "$_BATS_JOBS" =~ ^[1-9][0-9]*$ ]]; then
    test_line "ERROR: --jobs/BATS_JOBS must be a positive integer (got '$_BATS_JOBS')." >&2
    # 2 = required bats test runner not installed
    exit 2  # usage error: non-positive or non-numeric parallel job count
fi

# ── Determine BATS files to run ──────────────────────────────────────────────
_build_bats_list() {
    local mode="$1"
    local files=()

    case "$mode" in
        fast)
            files=( "$REPO_ROOT/tests/tactical-console-fast.bats"
                    "$REPO_ROOT/tests/tactical-console-function-availability.bats" )
            ;;
        all|llm|integration)
            for f in "$REPO_ROOT/tests"/*.bats \
                     "$REPO_ROOT/tests"/unit/*.bats \
                     "$REPO_ROOT/tests"/integration/*.bats; do
                [[ -f "$f" ]] && files+=("$f")
            done
            ;;
        *)
            # Defensive: unknown/empty mode falls back to the unit & fast subset.
            for f in "$REPO_ROOT/tests"/unit/*.bats \
                     "$REPO_ROOT/tests"/tactical-console-fast.bats; do
                [[ -f "$f" ]] && files+=("$f")
            done
            ;;
    esac

    printf '%s\n' "${files[@]}"
}

# ── Run a single BATS file and stream TAP ────────────────────────────────────
_run_bats_file() {
    local bats_file="$1"
    local label="$2"  # optional label prefix for display
    # The suite path as the summary should name it, and where its TAP is kept.
    local _bf_rel="${bats_file#"$REPO_ROOT"/}"
    local _tap_file="$TAP_DIR/${_bf_rel//\//-}.tap"
    local _rc_file="$TAP_DIR/${_bf_rel//\//-}.rc"
    # The table's own budgets; the defaults match its unit row, so a suite the table
    # does not name is still bounded rather than unbounded.
    local _percase="${_SUITE_PERCASE[$_bf_rel]:-300}"
    local _filebudget="${_SUITE_FILEBUDGET[$_bf_rel]:-900}"
    local -a _bats_cmd=(bats --tap --timing)
    if (( _BATS_JOBS > 1 )); then
        _bats_cmd+=(--jobs "$_BATS_JOBS")
    fi
    _bats_cmd+=("$bats_file" "${_EXTRA_ARGS[@]}")

    while IFS= read -r line; do
        # Parse timing from TAP: "ok N test_name in XXXms" or "not ok N test_name in XXXs"
        local timing=""
        if [[ "$line" =~ ^(ok|not\ ok)\ [0-9]+\ .*#\ skip ]]; then
            # bats emits skips inline ("ok N name in Xms # skip reason"), not as
            # a separate "# skip" line — count them as skips, not passes.
            _LIVE_NUM=$(( _LIVE_NUM + 1 ))
            _LIVE_SKIP=$(( _LIVE_SKIP + 1 ))
            _SKIPPED+=("$line")
        elif [[ "$line" =~ ^(ok|not\ ok)\ [0-9]+\ (.+)\ in\ ([0-9.]+)(sec|ms)$ ]]; then
            local status="${BASH_REMATCH[1]}"
            local test_name="${BASH_REMATCH[2]}"
            local duration="${BASH_REMATCH[3]}${BASH_REMATCH[4]}"
            timing=" ${C_Dim}(${duration})${C_Reset}"
            if [[ "$status" == "ok" ]]; then
                _LIVE_NUM=$(( _LIVE_NUM + 1 ))
                _LIVE_PASS=$(( _LIVE_PASS + 1 ))
                test_line "${C_Dim}${_LIVE_NUM}.${C_Reset} ${label}${test_name} ${C_Green}${PASS_SYMBOL}${C_Reset}${timing}"
            else
                _LIVE_NUM=$(( _LIVE_NUM + 1 ))
                _LIVE_FAIL=$(( _LIVE_FAIL + 1 ))
                test_line "${C_Red}${C_Dim}${_LIVE_NUM}.${C_Reset} ${label}${test_name} ${FAIL_SYMBOL}${C_Reset}${timing}"
            fi
        elif [[ "$line" =~ ^(ok|not\ ok)\ [0-9]+\ (.+)$ ]]; then
            # Fallback for lines without timing
            local status="${BASH_REMATCH[1]}"
            local test_name="${BASH_REMATCH[2]}"
            if [[ "$status" == "ok" ]]; then
                _LIVE_NUM=$(( _LIVE_NUM + 1 ))
                _LIVE_PASS=$(( _LIVE_PASS + 1 ))
                test_line "${C_Dim}${_LIVE_NUM}.${C_Reset} ${label}${test_name} ${C_Green}${PASS_SYMBOL}${C_Reset}"
            else
                _LIVE_NUM=$(( _LIVE_NUM + 1 ))
                _LIVE_FAIL=$(( _LIVE_FAIL + 1 ))
                test_line "${C_Red}${C_Dim}${_LIVE_NUM}.${C_Reset} ${label}${test_name} ${FAIL_SYMBOL}${C_Reset}"
            fi
        elif [[ "$line" =~ ^1\.\.0$ ]]; then
            # bats printed an empty TAP plan: every test in this file was
            # filtered out (e.g. `run-tests.sh -- --filter X`). That is not a
            # crash — nothing was selected to run.
            _LIVE_EMPTY_PLAN=1
        elif [[ "$line" =~ ^#\ skip ]]; then
            # Skipped test diagnostic line — captured but not displayed inline
            _LIVE_NUM=$(( _LIVE_NUM + 1 ))
            _LIVE_SKIP=$(( _LIVE_SKIP + 1 ))
            _SKIPPED+=("$line")
        fi
        _TAP_OUTPUT+="$line"$'\n'
    # stdin is /dev/null, never the caller's terminal.  A case that reaches a `read`
    # prompt would otherwise block forever — bats has no per-test timeout — while the
    # same case passes in CI, where stdin is not a tty.  Measured 2026-11-19: the suite
    # hung at case 14-registry-identity #32 because it inherited the operator's pty.
    # The tee keeps the TAP as well: the live stream is for reading, the file is what
    # the junit record is built from.  BATS_TEST_TIMEOUT bounds each CASE (bats marks
    # it "not ok ... # timeout after Ns" and carries on); `timeout` bounds the FILE,
    # so a suite that wedges outside a case cannot outlive its table budget either.
    done < <(
        {
            env BATS_TEST_TIMEOUT="$_percase" timeout -k 5 "$((_filebudget + 15))" \
                "${_bats_cmd[@]}" 2>&1 < /dev/null
            printf '%s\n' "$?" > "$_rc_file"
        # swallow-ok: subshell exit code is read via _rc_file; pipeline status must not stop runner
        } | tee "$_tap_file" || true
    )
    _JUNIT_PAIRS+=("$_bf_rel=$_tap_file")

    local _rc=""
    # A missing rc file leaves _rc empty (matches no branch below); TAP still reports cases.
    # swallow-ok: missing _rc_file leaves _rc empty and is handled cleanly by branch logic below
    _rc=$(cat "$_rc_file" 2>/dev/null || true)
    if [[ "$_rc" == "124" ]]; then
        _BATS_TIMEOUT=1
        test_line "  ${C_Red}${FAIL_SYMBOL}${C_Reset} ${_bf_rel}: file budget ${_filebudget}s" \
            "exceeded — the run was killed"
    fi
}

# ── Parse TAP output into section arrays ─────────────────────────────────────
_parse_tap() {
    local tap="$1"
    T_STATUS=(); T_NAME=(); T_PREFIX=(); T_DIAG=()
    local total=0 diag_buf=""

    while IFS= read -r line; do
        [[ "$line" =~ ^1\.\.  ]] && continue
        if [[ "$line" =~ ^#\  ]]; then
            diag_buf+="${line}"$'\n'
            continue
        fi
        if [[ "$line" =~ ^(ok|not\ ok)\ [0-9]+\ (.+)$ ]]; then
            if (( total > 0 )); then T_DIAG[total - 1]="$diag_buf"; fi
            diag_buf=""
            local status="${BASH_REMATCH[1]}"
            # A skipped test is reported by bats as "ok N name # skip reason";
            # keep it distinct from a real pass so it is not counted as one.
            if [[ "${BASH_REMATCH[2]}" == *"# skip"* ]]; then status="skip"; fi
            T_STATUS+=("$status")
            T_NAME+=("${BASH_REMATCH[2]}")
            T_PREFIX+=("${BASH_REMATCH[2]%%:*}")
            (( total++ ))
        fi
    done <<< "$tap"
    if (( total > 0 )); then T_DIAG[total - 1]="$diag_buf"; fi
}

# ── Section display names ────────────────────────────────────────────────────

# ── Main ─────────────────────────────────────────────────────────────────────
_TAP_OUTPUT=""
_LIVE_NUM=0 _LIVE_PASS=0 _LIVE_FAIL=0 _LIVE_SKIP=0
_SKIPPED=()
_BATS_EMPTY=0
_BATS_TIMEOUT=0
_JUNIT_PAIRS=()
_JUNIT_EXIT=0
_LIVE_EMPTY_PLAN=0
GRAND_PASS=0 GRAND_FAIL=0 GRAND_SKIP=0

case "${_MODE:-}" in
    fast)  _DESC="fast static-analysis only" ;;
    all)   _DESC="ALL TESTS" ;;
    llm)   _DESC="with LLM tests" ;;
    integration) _DESC="with integration tests" ;;
    *)     _DESC="unit & fast tests" ;;
esac

header "Test Suite — ${_DESC}"
subheader "$(date '+%Y-%m-%d %H:%M:%S')"
spacer

# ── Part 1: BATS Live Stream ─────────────────────────────────────────────────

mapfile -t BATS_FILES < <(_build_bats_list "${_MODE:-}")

for bf in "${BATS_FILES[@]}"; do
    [[ -f "$bf" ]] || continue
    bf_rel="${bf#"$REPO_ROOT"/}"
    spacer
    subheader "${bf_rel}"
    _before_count=$_LIVE_NUM
    _LIVE_EMPTY_PLAN=0
    _run_bats_file "$bf" ""
    if (( _LIVE_NUM == _before_count )); then
        if (( _LIVE_EMPTY_PLAN == 1 )); then
            # Empty TAP plan (1..0): the filter selected nothing in this file.
            test_line "  ${C_Dim}(no tests selected in ${bf_rel})${C_Reset}"
        else
            # No TAP results AND no plan: the file failed to run (missing tool,
            # syntax error, crash) — count it instead of silently passing.
            _BATS_EMPTY=1
            test_line "  ${C_Red}${FAIL_SYMBOL}${C_Reset} ${bf_rel}: no TAP results produced"
        fi
    fi
done

# ── Part 1b: junit record of the bats half ──────────────────────────────────
# The Python half writes its own report (--junitxml in pytest.ini addopts); bats
# speaks TAP, so its results are converted here and both are summarised at the end.
_BATS_XML="$REPO_ROOT/.pytest_cache/bats.xml"
if (( ${#_JUNIT_PAIRS[@]} > 0 )); then
    _junit_py="$REPO_ROOT/.venv/bin/python3"
    [[ -x "$_junit_py" ]] || _junit_py="python3"
    if ! "$_junit_py" "$REPO_ROOT/tools/tap_to_junit.py" -o "$_BATS_XML" \
            "${_JUNIT_PAIRS[@]}"
    then
        _JUNIT_EXIT=1
        test_line "  ${C_Red}${FAIL_SYMBOL}${C_Reset} the bats junit record could not be written (${_BATS_XML})"
    fi
fi

# ── Part 2: Aggregate section counts (no display) ───────────────────────────
_parse_tap "$_TAP_OUTPUT"
total=${#T_STATUS[@]}
GRAND_SKIP=$_LIVE_SKIP

declare -A SEC_PASS=() SEC_TOTAL=() SEC_SKIP=()
declare -a SEC_ORDER=()

for (( i = 0; i < total; i++ )); do
    p="${T_PREFIX[$i]}"
    if [[ -z "${SEC_TOTAL[$p]+x}" ]]; then
        SEC_TOTAL[$p]=0; SEC_PASS[$p]=0; SEC_SKIP[$p]=0
        SEC_ORDER+=("$p")
    fi
    (( SEC_TOTAL[$p]++ ))
    case "${T_STATUS[$i]}" in
        ok)   (( SEC_PASS[$p]++ )) ;;
        skip) (( SEC_SKIP[$p]++ )) ;;
        *) : ;;
    esac
done

_sum_num=0
for p in "${SEC_ORDER[@]}"; do
    local_pass=${SEC_PASS[$p]}
    local_total=${SEC_TOTAL[$p]}
    local_skip=${SEC_SKIP[$p]:-0}
    (( GRAND_PASS += local_pass ))
    (( GRAND_FAIL += local_total - local_pass - local_skip ))
done

# ── Run Python tests via pytest ──────────────────────────────────────────────
_PY_EXIT=0
if [[ "${_MODE:-}" != "fast" ]]; then
    spacer
    subheader "Python Tests"

    _PY_MARKERS=""
    case "${_MODE:-}" in
        # `all` and `integration` both include integration-marked tests;
        # only `llm` narrows the selection.
        llm) _PY_MARKERS="-m not bats_integration" ;;
    esac

    cd "$REPO_ROOT" || exit 1

    # No __pycache__ purge: Python invalidates bytecode by source mtime and size, so
    # a stale .pyc cannot be imported, and the purge cost a whole-tree walk on every
    # run while defeating the cache it was meant to protect.  (It was added when a
    # test seemed to run old code; the cause was the interpreter, not the cache.)

    _PYTHON="python3"
    if [[ -f "$REPO_ROOT/.venv/bin/python" ]]; then
        _PYTHON="$REPO_ROOT/.venv/bin/python"
    fi

    # Run pytest with verbose output, then strip header/summary lines
    _PY_OUTPUT=$($_PYTHON -m pytest tests/ --tb=line -v --no-header --durations=5 \
        ${_PY_MARKERS:+"$_PY_MARKERS"} \
        --ignore=tests/test_bats_bridge.py 2>&1) || _PY_EXIT=$?

    # Parse pytest output line by line, numbering continues from BATS count
    _PY_NUM=$total
    _PY_PASS=0 _PY_FAIL=0 _PY_SKIP=0
    _PY_DURATIONS=""
    _in_durations=0
    while IFS= read -r _py_line; do
        [[ -z "$_py_line" ]] && continue
        # Capture slowest test durations section (starts with ===== slowest...)
        if [[ "$_py_line" == *"slowest test durations"* ]]; then
            _in_durations=1
            continue
        fi
        if (( _in_durations )); then
            _PY_DURATIONS+="$_py_line"$'\n'
            # End when we hit another === boundary
            [[ "$_py_line" == ===* ]] && _in_durations=0
            continue
        fi
        # Skip remaining header/footer/warning lines
        case "$_py_line" in
            ===*|--*|collected*|Platform*|plugins*|$'\u26a0'*) continue ;;
            *) : ;;
        esac
        # pytest verbose line format: "path::TestClass::test_name PASSED"
        if [[ "$_py_line" =~ ^(.*)::([^[]+.*[A-Za-z].*)\ (PASSED|FAILED|ERROR|SKIP|SKIPPED).*$ ]]; then
            _PY_NUM=$(( _PY_NUM + 1 ))
            _status="${BASH_REMATCH[3]}"
            _tname="${BASH_REMATCH[2]}"
            case "$_status" in
                PASSED) _PY_PASS=$(( _PY_PASS + 1 )); _sym="${C_Green}${PASS_SYMBOL}${C_Reset}"; test_line "${C_Dim}${_PY_NUM}.${C_Reset} ${_tname} ${_sym}" ;;
                FAILED|ERROR) _PY_FAIL=$(( _PY_FAIL + 1 )); _PY_EXIT=1; _sym="${FAIL_SYMBOL}"; test_line "${C_Red}${C_Dim}${_PY_NUM}.${C_Reset} ${_tname} ${_sym}${C_Reset}" ;;
                SKIP|SKIPPED) _PY_SKIP=$(( _PY_SKIP + 1 )); _sym="⊘"; test_line "${C_Yellow}${C_Dim}${_PY_NUM}.${C_Reset} ${_tname} ${_sym}${C_Reset}" ;;
                *) _sym="?"; test_line "${C_Dim}${_PY_NUM}.${C_Reset} ${_tname} ${_sym}" ;;
            esac
        fi
    done <<< "$_PY_OUTPUT"

    # Fold Python results into the grand totals by outcome (previously every
    # collected Python test was counted as a pass).
    GRAND_PASS=$(( GRAND_PASS + _PY_PASS ))
    GRAND_FAIL=$(( GRAND_FAIL + _PY_FAIL ))
    GRAND_SKIP=$(( GRAND_SKIP + _PY_SKIP ))

    # Show slowest Python test durations (if any)
    if [[ -n "$_PY_DURATIONS" ]]; then
        # Extract tests > 300s (5 min) for highlighting
        _slow_py=""
        while IFS= read -r _dur_line; do
            [[ -z "$_dur_line" ]] && continue
            if [[ "$_dur_line" =~ ^([0-9.]+)s[[:space:]]+(call|setup|teardown)[[:space:]]+(.*) ]]; then
                _dur_secs="${BASH_REMATCH[1]}"
                _dur_test="${BASH_REMATCH[3]}"
                # swallow-ok: missing bc or unparseable duration skips slow-test highlight safely
                if (( $(echo "$_dur_secs > 300" | bc 2>/dev/null || echo 0) )); then
                    _slow_py+="  ${C_Red}${_dur_test} took ${_dur_secs}s (>5 min)${C_Reset}"$'\n'
                fi
            fi
        done <<< "$_PY_DURATIONS"
        if [[ -n "$_slow_py" ]]; then
            header "Slow Python Tests (>5 min)"
            echo -n "$_slow_py" | while IFS= read -r _s; do test_line "$_s"; done
        fi
    fi
fi

# ── Summary ──────────────────────────────────────────────────────────────────
spacer
grand_total=$(( GRAND_PASS + GRAND_FAIL ))
grand_skipped=${GRAND_SKIP:-0}

# Compute total duration from tap timing data
total_duration_s=0
for (( i = 0; i < total; i++ )); do
    tname="${T_NAME[$i]}"
    if [[ "$tname" =~ ^(.+)\ in\ ([0-9.]+)(sec|ms)$ ]]; then
        val="${BASH_REMATCH[2]}"
        unit="${BASH_REMATCH[3]}"
        if [[ "$unit" == "sec" ]]; then
            # swallow-ok: bc absence or malformed duration keeps accumulated total_duration_s
            total_duration_s=$(echo "$total_duration_s + $val" | bc 2>/dev/null || echo "$total_duration_s")
        else
            # swallow-ok: bc absence or malformed ms duration keeps accumulated total_duration_s
            total_duration_s=$(echo "$total_duration_s + $val / 1000" | bc 2>/dev/null || echo "$total_duration_s")
        fi
    fi
done

if (( GRAND_FAIL == 0 && _PY_EXIT == 0 && _BATS_EMPTY == 0 )); then
    _msg="${C_BoldGreen}ALL ${grand_total} TESTS PASSED ${PASS_SYMBOL}${C_Reset}"
    [[ "$grand_skipped" -gt 0 ]] && _msg+="  ${C_Dim}(${grand_skipped} skipped)${C_Reset}"
    summary "$_msg"
else
    if (( GRAND_FAIL > 0 )); then
        summary "${C_BoldRed}${GRAND_FAIL} FAILED  ${C_Dim}|${C_Reset}  ${grand_total} total${C_Reset}"
    elif (( _BATS_EMPTY == 1 )); then
        summary "${C_BoldRed}BATS SUITE PRODUCED NO RESULTS${C_Reset}"
    else
        summary "${C_Green}${GRAND_PASS} passed${C_Reset}"
    fi

    # Show failing test details with diagnostics
    if (( GRAND_FAIL > 0 )); then
        spacer
        header "Failed Tests"
        for (( i = 0; i < total; i++ )); do
            if [[ "${T_STATUS[$i]}" == "not ok" ]]; then
                test_line "  ${C_Red}${FAIL_SYMBOL}${C_Reset} ${T_NAME[$i]}"
                if [[ -n "${T_DIAG[$i]:-}" ]]; then
                    while IFS= read -r dline; do
                        [[ -z "$dline" ]] && continue
                        dline_clean="${dline//$'\033'[\[0-9;]*m/}"
                        test_line "    ${C_Dim}${dline_clean}${C_Reset}"
                    done <<< "${T_DIAG[$i]}"
                fi
            fi
        done
    fi
fi

# Show skipped test details (regardless of pass/fail)
if [[ "$grand_skipped" -gt 0 ]]; then
    spacer
    header "Skipped Tests"
    for sk in "${_SKIPPED[@]}"; do
        sk_clean="${sk#not ok }"
        sk_clean="${sk_clean#ok }"
        sk_clean="${sk_clean#[0-9]* }"
        test_line "  ${C_Yellow}⊘${C_Reset} ${C_Dim}${sk_clean}${C_Reset}"
    done
fi

# Duration summary
spacer
if command -v bc &>/dev/null && (( total > 0 )); then
    # swallow-ok: float formatting failure safely falls back to total count display
    total_duration_s=$(printf "%.0f" "$total_duration_s" 2>/dev/null || echo "$total")
    subheader "Duration: ${total_duration_s}s for ${grand_total} tests"
else
    subheader "Duration: ${grand_total} tests executed"
fi

# Duration anomaly detection (if tac-durations.json exists)
_dur_file="$REPO_ROOT/.pytest_cache/tac-durations.json"
if [[ -f "$_dur_file" ]]; then
    # The interpreter: the repo's venv when it exists, else PATH python3 - the same
    # resolution the pytest step above uses.  NOT a bare `python3`: this box's system
    # python3.12 carries no pytest, and this file is written by the venv's pytest.
    _dur_py="$REPO_ROOT/.venv/bin/python"
    [[ -x "$_dur_py" ]] || _dur_py="python3"
    # The path goes in as ARGV, never interpolated into the program text (a quote in a
    # path would otherwise be executed as code), and stderr is NOT discarded: a helper
    # that cannot read the file must say so, because "no anomalies detected" and "the
    # detector failed" are different answers and a bare `except: sys.exit(0)` plus
    # `2>/dev/null` rendered them identical.
    anomalies=$("$_dur_py" - "$_dur_file" <<'PY'
import json, sys
try:
    with open(sys.argv[1]) as fh:
        d = json.load(fh)
except (OSError, ValueError) as exc:
    print(f"  duration anomalies UNREADABLE: {exc}", file=sys.stderr)
    sys.exit(0)
warnings = []
for key, times in d.items():
    if len(times) < 2:
        continue
    last = times[-1]
    median = sorted(times)[len(times)//2]
    if median > 0 and last > median * 2 and last > 0.5:
        warnings.append((key, last, median, last/median))
if warnings:
    warnings.sort(key=lambda x: -x[3])
    for key, last, median, ratio in warnings[:3]:
        short = key.split('::')[-1][:80]
        print(f'  {short}  took {last:.1f}s ({ratio:.1f}x median {median:.1f}s)')
PY
)
    if [[ -n "$anomalies" ]]; then
        header "Duration Anomalies"
        echo "$anomalies" | while IFS= read -r line; do
            test_line "  ${C_Yellow}${line}${C_Reset}"
        done
    else
        subheader "No duration anomalies detected"
    fi
fi

# ── JUnit summary ────────────────────────────────────────────────────────────
# One view of both halves, from the reports THIS run wrote.  Exit 1 means failures
# were found (already counted above); exit 2 means there was no report to read —
# this run left no record, which is a failure of the runner rather than of a test.
spacer
header "JUnit summary"
_sum_py="$REPO_ROOT/.venv/bin/python3"
[[ -x "$_sum_py" ]] || _sum_py="python3"
_sum_rc=0
( cd "$REPO_ROOT" && "$_sum_py" scripts/pytest_junit_summary.py ) || _sum_rc=$?
(( _sum_rc == 2 )) && _JUNIT_EXIT=1

exit_code=0
(( GRAND_FAIL > 0 )) && exit_code=1
(( _PY_EXIT != 0 )) && exit_code=1
(( _BATS_EMPTY == 1 )) && exit_code=1
(( _BATS_TIMEOUT == 1 )) && exit_code=1
(( _JUNIT_EXIT != 0 )) && exit_code=1
exit $exit_code

# end of file
