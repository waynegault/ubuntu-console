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
    if [[ -f "$STUB_DIR/fake.pid" ]]
    then
        # swallow-ok: the fake may already be dead — that is the assertion
        kill "$(cat "$STUB_DIR/fake.pid")" 2>/dev/null || true
    fi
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
    # Every Basalt behaviour below is Spark-only: on intel-xe-cuda the profile declares
    # BASALT_ENABLE=0 and basalt-lane.sh refuses before parsing arguments, so the case never
    # reaches the refusal it pins.  The Spark profile is pinned for those; case 5 pins that the
    # enable guard still fires.
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 1" BASALT_BIN="$STUB_DIR/nope" \
        BASALT_PACK="/nonexistent.basalt" "$SCRIPT" --smoke
    [ "$status" -eq 1 ]
    [[ "$output" == *"BASALT_BIN"* ]] || { echo "the refusal must name BASALT_BIN: $output"; return 1; }
    [[ "$output" != *"suspend:"* ]] || { echo "the window must not have been entered: $output"; return 1; }
}

@test "no pack is a refusal naming BASALT_PACK" {
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 1" BASALT_BIN="$STUB_DIR/basalt" \
        BASALT_PACK="/nonexistent.basalt" "$SCRIPT" --smoke
    [ "$status" -eq 1 ]
    [[ "$output" == *"BASALT_PACK"* ]] || { echo "the refusal must name BASALT_PACK: $output"; return 1; }
}

@test "an unknown argument is refused before anything is resolved" {
    # The argument refusal is Basalt's, so it is only reachable past the enable guard — on
    # intel-xe-cuda the profile's BASALT_ENABLE=0 refused first and this case read rc 1, not 2.
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 1" "$SCRIPT" --nonsense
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

@test "--clear-stale kills a verified orphan Basalt server on the port" {
    # Falsifier for 2026-12-22: the engine python outlived its lane wrapper
    # holding the port unloaded; the replacement died "port in use" and the
    # lane polled the orphan's health for 240 s.  A fake serve.server naming
    # the port must be cleared by identity, before any window.
    bash -c 'exec -a "python -m serve.server --port 18195" sleep 60' &
    echo $! > "$STUB_DIR/fake.pid"
    # PIN THE SPARK PROFILE (2026-12-23).  `--clear-stale` is a Basalt operation, and Basalt is
    # Spark-only: on intel-xe-cuda the host profile declares BASALT_ENABLE=0 and basalt-lane.sh
    # refuses BEFORE parsing arguments, so this case never reached the clear it exists to test.
    # Measured on the XPS: both clear-stale cases failed with "BASALT_ENABLE=0 ... REFUSING" and
    # the foreign-holder case lost its "foreign pid" sentence entirely.  The enable guard keeps
    # its own case below, which is what proves it still fires.
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 1" "$SCRIPT" --clear-stale --port 18195
    [ "$status" -eq 0 ]
    [[ "$output" == *"clearing stale Basalt server"* ]] || { echo "must name the clear: $output"; return 1; }
    # swallow-ok: rc 1 is the dead-fake answer this case asserts
    ! kill -0 "$(cat "$STUB_DIR/fake.pid")" 2>/dev/null
}

@test "--clear-stale refuses a foreign holder and leaves it alive" {
    # The clear must never signal a pid whose cmdline does not prove it is a
    # Basalt server for the port.
    python3 -m http.server 18196 --bind 127.0.0.1 >/dev/null 2>&1 &
    echo $! > "$STUB_DIR/fake.pid"
    for _i in 1 2 3 4 5 6 7 8 9 10
    do
        curl -s --max-time 1 http://127.0.0.1:18196/ >/dev/null && break
        sleep 0.5
    done
    # Same pin, same reason: the foreign-holder sentence is only reachable past the enable guard.
    run env HEAVY_JOB_HELD=1 LLM_HOST_PROFILE=asus-n1n-rtx-spark \
        TAC_HOST_FACTS_OVERRIDE="aarch64 1 1" "$SCRIPT" --clear-stale --port 18196
    [ "$status" -eq 1 ]
    [[ "$output" == *"foreign pid"* ]] || { echo "must name the foreign holder: $output"; return 1; }
    kill -0 "$(cat "$STUB_DIR/fake.pid")"
}

@test "clock sampler captures utilization.gpu as column 7 of the canonical shape" {
    # Catches: a sampler without utilization.gpu, whose idle gaps between
    # probe requests clocks.py judged as a clamp; and utilization landing
    # in column 4, where the judge reads the throttle mask.  The query is
    # built in two pieces, so pin both pieces and their order.
    grep -q '_q="clocks.sm,clocks.max.sm,temperature.gpu"' "$SCRIPT"
    grep -q '_q+=",clocks_throttle_reasons.active,power.draw"' "$SCRIPT"
    grep -q '_q+=",utilization.memory,utilization.gpu"' "$SCRIPT"
}
