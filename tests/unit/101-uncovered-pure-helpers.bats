#!/usr/bin/env bats
# ==============================================================================
# Unit — bin/_tac-bin-lib.sh's pure lane filter
# ==============================================================================
# WHY: `_tac_cuda_lane_units` answers "which CUDA lanes does THIS box declare" and
# nothing else executes it, so kGraph counts it uncovered.  A wrong answer is silent:
# a hardcoded fallback would hand one box another box's lane names — the box-literal
# defect inspection §14.2 names.
#
# NOT tested here, deliberately: an empty LLAMA_LANE_SPECS does not yield an empty
# list.  Measured 2026-11-28: the profile applier has already populated
# LLAMA_LANE_SPECS by the time the lib is sourced, so a caller's empty assignment is
# overridden and the function prints the box's own primary lane.  That is a fact
# about sourcing order, not about this function, and asserting either way would pin
# an environment behaviour this file does not own.

setup() {
    # BATS_TEST_FILENAME, not BASH_SOURCE: under bats, BASH_SOURCE inside setup() is
    # bats's own runner, so `${BASH_SOURCE[0]}/../..` resolved to `/` and the source
    # silently failed — measured 2026-11-28 in this very case (REPO_ROOT=/).
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd -P)"
    # shellcheck source=/dev/null
    source "$REPO_ROOT/bin/_tac-bin-lib.sh" 2>/dev/null || true
    source "$REPO_ROOT/bin/_tac-bin-lib.sh" >/dev/null 2>&1 || true
}

@test "lane units: the primary lane is listed even when the profile names only other CUDA lanes" {
    LLAMA_LANE_SPECS=$'llama-cuda-b-8082|18082\nllama-cuda-c-8083|18083'
    LLAMA_CUDA_LANE_UNIT="llama-cuda-a-8081"
    run _tac_cuda_lane_units
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | sed -n 1p)" = "llama-cuda-a-8081" ]
    [[ "$output" == *"llama-cuda-b-8082"* ]]
}

@test "lane units: a CUDA lane the profile also names is NOT printed twice" {
    LLAMA_LANE_SPECS=$'llama-cuda-b-8082|18082'
    LLAMA_CUDA_LANE_UNIT="llama-cuda-b-8082"
    run _tac_cuda_lane_units
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | grep -c 'llama-cuda-b-8082')" -eq 1 ]
}

@test "lane units: a non-CUDA tier is filtered out" {
    LLAMA_LANE_SPECS=$'llama-xe-only|18083'
    LLAMA_CUDA_LANE_UNIT=""
    run _tac_cuda_lane_units
    [ "$status" -eq 0 ]
    [[ "$output" != *"llama-xe-only"* ]]
}

@test "lane units: only CUDA lanes are listed when the profile mixes tiers" {
    LLAMA_LANE_SPECS=$'llama-xe-minicpm5-1b-chat.service|18081\nllama-cuda-a|18087'
    LLAMA_CUDA_LANE_UNIT=""
    run _tac_cuda_lane_units
    [ "$status" -eq 0 ]
    [[ "$output" == *"llama-cuda-a"* ]]
    [[ "$output" != *"llama-xe-"* ]]
}

@test "lane units: an absent profile list prints the primary lane alone" {
    # Measured 2026-11-28: the function prints ONE empty line for an empty property,
    # because the primary comes from a separate variable.  Asserted so a future change
    # that starts inventing a lane name here is caught.
    LLAMA_LANE_SPECS=""
    LLAMA_CUDA_LANE_UNIT="llama-cuda-a-8081"
    run _tac_cuda_lane_units
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | grep -c 'llama-')" -eq 1 ]
    [[ "$output" == *"llama-cuda-a-8081"* ]]
}
