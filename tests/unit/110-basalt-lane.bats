#!/usr/bin/env bats
# ==============================================================================
# Unit Tests — basalt-lane.sh refusals (BASALT-LANE-001)
# ==============================================================================
# basalt-lane.sh is a CARD-TAKING switch: it stands the production lane down, serves a
# .basalt pack through the Basalt engine, and restores the lane from a trap.  A switch
# that stands the lane down for a case it could have refused is the whole defect class
# here, so every refusal is proven BEFORE the window is entered.
#
# Measured 2026-12-18 on asus-n1n-rtx-spark: the first live invocation refused with rc=7
# because a CI job was in flight, and it stood NOTHING down — which is what these cases
# pin without a card.
#
# The cases run with HEAVY_JOB_HELD=1 so the lock is not taken (the box's own CI runner
# may hold it), and each refusal is reached before `_tac_gpu_foreign_owner`, the suspend
# hold and the clean-room.
# ==============================================================================

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
SCRIPT="$REPO_ROOT/bin/basalt-lane.sh"

setup() {
    STUB_DIR="$(mktemp -d)"
    # An executable stand-in for the engine, so the pack case is reached.
    printf '#!/bin/sh\nexit 0\n' > "$STUB_DIR/basalt"
    chmod +x "$STUB_DIR/basalt"
    export HEAVY_JOB_HELD=1
}

teardown() {
    rm -rf "$STUB_DIR"
}

@test "basalt-lane answers --help before touching the card" {
    run env HEAVY_JOB_HELD=1 "$SCRIPT" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"--smoke"* ]] || { echo "--help must name --smoke: $output"; return 1; }
    [[ "$output" == *"restore"* ]] || { echo "--help must say the lane is restored: $output"; return 1; }
}

@test "no engine binary is a refusal, not a stand-down" {
    # Catches: entering the window and only then failing on a missing binary, which would leave
    # the lane down for a typo.
    run env HEAVY_JOB_HELD=1 BASALT_BIN="$STUB_DIR/nope" BASALT_PACK="/nonexistent.basalt" \
        "$SCRIPT" --smoke
    [ "$status" -eq 1 ]
    [[ "$output" == *"BASALT_BIN"* ]] || { echo "the refusal must name BASALT_BIN: $output"; return 1; }
    [[ "$output" != *"suspend:"* ]] || { echo "the window must not have been entered: $output"; return 1; }
}

@test "no pack is a refusal naming BASALT_PACK" {
    run env HEAVY_JOB_HELD=1 BASALT_BIN="$STUB_DIR/basalt" BASALT_PACK="/nonexistent.basalt" \
        "$SCRIPT" --smoke
    [ "$status" -eq 1 ]
    [[ "$output" == *"BASALT_PACK"* ]] || { echo "the refusal must name BASALT_PACK: $output"; return 1; }
}

@test "an unknown argument is refused before anything is resolved" {
    run env HEAVY_JOB_HELD=1 "$SCRIPT" --nonsense
    [ "$status" -eq 2 ]
}

@test "BASALT_ENABLE=0 is a refusal before anything is stood down" {
    # Dell audit: BASALT_ENABLE was declared by both confs (1 ASUS, 0 Dell)
    # and read by nothing, so direct invocation on the Dell proceeded.
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=intel-xe-cuda \
        TAC_HOST_FACTS_OVERRIDE="x86_64 1 1" BASALT_BIN="$STUB_DIR/basalt" \
        BASALT_PACK="/nonexistent.basalt" "$SCRIPT" --smoke
    [ "$status" -eq 1 ]
    [[ "$output" == *"BASALT_ENABLE"* ]] || { echo "the refusal must name BASALT_ENABLE: $output"; return 1; }
}
