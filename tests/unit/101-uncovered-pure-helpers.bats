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
    # THE PRIMARY LANE IS A BOX FACT AND MUST BE PINNED (measured 2026-12-02 on the
    # XPS 15, x86_64 / intel-xe-cuda).  A case below pins LLAMA_CUDA_LANE_UNIT="" to
    # exercise the LLAMA_LANE_SPECS filter, and the function then falls back to
    # TAC_HOST_PRIMARY_LANE -- which the profile applier has already set to THIS box's
    # serving lane.  On the XPS that is `llama-xe-minicpm5-1b-chat.service`, a NON-CUDA
    # lane, so the case read "llama-xe- …" in a list it asserted to be CUDA-only and
    # failed here while passing on the ASUS, whose primary IS a CUDA lane.  That is the
    # box-literal defect in a test rather than in code: the assertion was about the
    # filter and the ambient profile answered for it.  Pinning it here makes every case
    # below measure the function instead of the box it ran on.
    TAC_HOST_PRIMARY_LANE="llama-cuda-a-8081"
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

@test "lane units: a NON-CUDA primary IS listed — the XPS serves through that lane" {
    # THE OTHER BOX'S SHAPE, pinned so the case above cannot be "fixed" by dropping the
    # primary.  intel-xe-cuda declares `llama-xe-minicpm5-1b-chat.service` as its PRIMARY
    # lane (config/hosts.d/intel-xe-cuda.conf), so on the XPS the one lane a caller can
    # stop, measure or restore is an Xe lane.  Excluding non-CUDA tiers from the list
    # would leave every consumer with nothing to act on there — which is why the function
    # lists the primary whatever tier it is, and filters only the LLAMA_LANE_SPECS tail.
    # This case is what keeps that asymmetry deliberate rather than a leak.
    LLAMA_LANE_SPECS=$'llama-xe-minicpm5-1b-chat.service|18081\nllama-cuda-a|18087'
    LLAMA_CUDA_LANE_UNIT=""
    TAC_HOST_PRIMARY_LANE="llama-xe-minicpm5-1b-chat.service"
    run _tac_cuda_lane_units
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | grep -c 'llama-xe-minicpm5-1b-chat.service')" -eq 1 ]
    [[ "$output" == *"llama-cuda-a"* ]]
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
