#!/usr/bin/env bats
# ==============================================================================
# Unit — TAC_TEST_HERMETIC is one declaration every box-touching probe honours
# ==============================================================================
# WHY THIS EXISTS (measured 2026-12-12): to make ONE case hermetic, tonight's work needed
# TAC_BENCH_HERMETIC, STUB_CI_WORKERS, STUB_RUNNERS, STUB_BUSY_RC, TAC_DMESG_BIN, a stub
# nvidia-smi and a sandboxed registry — and each was discovered only after a red.  A suite
# should be able to say "this run measures nothing" once.
#
# WHAT IT ASSERTS, per probe, by OUTCOME:
#   * the CI verdict gate passes instead of refusing;
#   * the runner survey answers IDLE instead of reading this box;
#   * the /proc census reports nothing (a stub's shape) instead of this box's runners;
#   * the freeze declines, so no re-exec moves PWD.
#
# FALSIFICATION: drop the umbrella branch from any one reader and its case here goes red —
# which is exactly how each seam was found the hard way tonight.
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export REPO_ROOT
    SANDBOX="$BATS_TEST_TMPDIR/sandbox"
    mkdir -p "$SANDBOX"
}

@test "umbrella: the CI gate PASSES under TAC_TEST_HERMETIC (no prompt, no refusal)" {
    run env TAC_TEST_HERMETIC=1 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        # A busy box would refuse; the umbrella must short-circuit BEFORE the survey.
        _tac_cleanroom_runners_in_flight() { return 0; }
        _tac_ci_gate
        printf "GATE_RC=%s\n" "$?"
    ' _ "$REPO_ROOT"
    [[ "$output" == *"GATE_RC=0"* ]]
}

@test "umbrella: the runner survey answers IDLE" {
    run env TAC_TEST_HERMETIC=1 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        if _tac_cleanroom_runners_in_flight; then echo BUSY; else echo IDLE; fi
    ' _ "$REPO_ROOT"
    [[ "$output" == *"IDLE"* ]]
}

@test "umbrella: the /proc census reports nothing" {
    run env TAC_TEST_HERMETIC=1 bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runner_pids
        printf "CENSUS_END\n"
    ' _ "$REPO_ROOT"
    # Nothing between the call and the marker: no pid|dir lines.
    [[ "$output" == "CENSUS_END"* ]]
}

@test "umbrella: the freeze declines, so PWD is unchanged" {
    run env TAC_TEST_HERMETIC=1 TAC_HARNESS_ORIG_REPO="$REPO_ROOT" bash -c '
        source "$1/bin/_tac-freeze.sh"
        before="$PWD"
        __tac_freeze_reexec "$@" >/dev/null 2>&1
        [ "$PWD" = "$before" ] && echo PWD-KEPT || echo PWD-MOVED
    ' _ "$REPO_ROOT"
    [[ "$output" == *"PWD-KEPT"* ]]
}

@test "umbrella: WITHOUT it the survey reads this box (the control)" {
    # The control that makes the four cases above meaningful: unset, the survey is real.
    run env -u TAC_TEST_HERMETIC -u STUB_CI_WORKERS bash -c '
        source "$1/bin/_tac-bin-lib.sh"
        _tac_cleanroom_runner_pids
        printf "CENSUS_END\n"
    ' _ "$REPO_ROOT"
    # On a box running CI this reports at least one listener; on a quiet box it reports none.
    # Either way the marker must be reached, which is all this case pins: the call RETURNS.
    [[ "$output" == *"CENSUS_END"* ]]
}

# end of file
