#!/usr/bin/env bats
# ==============================================================================
# Unit — the per-box CI matrix is DERIVED, not a hand-written literal
# ==============================================================================
# Criterion: the per-box jobs (`behavioral`, `python-unit`) must name only boxes
# whose runner can actually take the job.  A literal `[ARM64, X64]` cannot notice
# that one box's runner is gone, and an absent runner does not fail an arm — it
# QUEUES it, so the whole run never concludes and the gate says nothing.
#
# Measured 2026-11-19: `wsl-console-1` (X64, on the XPS 15) offline and its host
# unreachable over SSH while `wsl-console-arm64` served every push.  Run
# 44512057230 sat `queued` on `Behavioral BATS (X64)` indefinitely.
#
# The fix derives the matrix from `config/hosts.d/*.conf` — the same files
# tools/host-profile.sh resolves a box from — so adding or retiring a box is a
# config edit and the matrix cannot drift from the profiles the jobs run on.
#
# These cases pin the CONFIG READ and the WORKFLOW WIRING, because the failure
# they exist for was a workflow that never asked the question:
#   - the deriver must read config, not a literal
#   - a retired box must drop out (one line, no workflow edit)
#   - an empty/ambiguous config must REFUSE, not emit [] (an empty matrix is a run
#     with no per-box jobs, which is the same silent green as a queued arm)
#   - both per-box jobs must consume the derived output and depend on it
# ==============================================================================

bats_require_minimum_version 1.5.0

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"

setup() {
    WORK="$BATS_TEST_TMPDIR/work"
    mkdir -p "$WORK/tools" "$WORK/config/hosts.d" "$WORK/.github/workflows"
    cp "$REPO_ROOT/tools/ci-boxes.sh" "$WORK/tools/ci-boxes.sh"
    chmod +x "$WORK/tools/ci-boxes.sh"
}

# profile ID ARCH [BOX] [ENABLED] — write a minimal host profile into the sandbox.
profile() {
    local id="$1" arch="$2" box="${3:-}" enabled="${4:-}"
    {
        printf 'TAC_HOST_PROFILE_ID="%s"\n' "$id"
        printf 'TAC_HOST_PROFILE_ARCH="%s"\n' "$arch"
        if [ -n "$box" ]; then printf 'TAC_HOST_CI_BOX="%s"\n' "$box"; fi
        if [ -n "$enabled" ]; then printf 'TAC_HOST_CI_BOX_ENABLED=%s\n' "$enabled"; fi
    } > "$WORK/config/hosts.d/$id.conf"
    return 0
}

@test "ci-boxes reads the declared CI box from each profile" {
    profile arm-box aarch64 ARM64
    profile x64-box x86_64 X64
    run "$WORK/tools/ci-boxes.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "ARM64 X64" ]
}

@test "ci-boxes derives the box from the declared arch when TAC_HOST_CI_BOX is absent" {
    profile arm-box aarch64
    profile x64-box x86_64
    run "$WORK/tools/ci-boxes.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "ARM64 X64" ]
}

@test "a retired box drops out of the matrix on one config line" {
    profile arm-box aarch64 ARM64
    profile x64-box x86_64 X64 0
    run --separate-stderr "$WORK/tools/ci-boxes.sh" --json
    [ "$status" -eq 0 ]
    [ "$output" = '["ARM64"]' ]
}

@test "ci-boxes refuses an empty matrix instead of emitting []" {
    profile arm-box aarch64 ARM64 0
    run --separate-stderr "$WORK/tools/ci-boxes.sh" --json
    [ "$status" -eq 2 ]
    [ -z "$output" ]
    [[ "$stderr" == *"refusing to emit an empty matrix"* ]]
}

@test "ci-boxes refuses a profile that names neither a box nor a known arch" {
    profile odd-box riscv64
    run --separate-stderr "$WORK/tools/ci-boxes.sh"
    [ "$status" -eq 2 ]
    [[ "$stderr" == *"refusing to name a box"* ]]
}

@test "ci-boxes refuses when config/hosts.d has no profiles at all" {
    run --separate-stderr "$WORK/tools/ci-boxes.sh"
    [ "$status" -eq 2 ]
    [[ "$stderr" == *"no profiles"* ]]
}

@test "ci-boxes de-duplicates two profiles naming the same box" {
    profile arm-a aarch64 ARM64
    profile arm-b aarch64 ARM64
    run "$WORK/tools/ci-boxes.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "ARM64" ]
}

@test "ci-boxes parses the conf and never executes it" {
    # A profile that would break a sourcing reader: `exit 7` and a syntax-adjacent
    # line.  A parser is unaffected; a `source` would end the deriver early and
    # leave the matrix half-built.
    printf 'TAC_HOST_PROFILE_ID="arm-box"\nTAC_HOST_PROFILE_ARCH="aarch64"\nTAC_HOST_CI_BOX="ARM64"\nexit 7\n' \
        > "$WORK/config/hosts.d/arm-box.conf"
    run "$WORK/tools/ci-boxes.sh"
    [ "$status" -eq 0 ]
    [ "$output" = "ARM64" ]
}

@test "every job consumes the derived matrix; only the producer is bare-label" {
    local ci="$REPO_ROOT/.github/workflows/ci.yml"
    # The producer exists and publishes `boxes`.
    grep -q '^  boxes:$' "$ci"
    grep -q 'boxes: ${{ steps.derive.outputs.boxes }}' "$ci"
    grep -q 'tools/ci-boxes.sh --json' "$ci"
    # Every consumer takes the matrix from it and depends on it: `behavioral` and
    # `python-unit` plus the five gates that used to take whichever box was free.
    [ "$(grep -c 'box: ${{ fromJSON(needs.boxes.outputs.boxes) }}' "$ci")" -eq 7 ]
    [ "$(grep -c '^    needs: boxes$' "$ci")" -eq 7 ]
    # The ONE bare-label job is the producer; any other is a job that can land on the
    # wrong box, which is the defect this case exists to catch.
    [ "$(grep -c 'runs-on: \[self-hosted, wsl-console\]' "$ci")" -eq 1 ]
    # A PULL-REQUEST push supersedes its run and a manual dispatch supersedes an
    # earlier dispatch, so a stale per-box job cannot hold the runner; on MAIN a
    # queued push run waits and nothing can cancel it, because cancelling cost four
    # BATS verdicts in one evening (2026-12-12).  That safety comes from the GROUP
    # SPLIT below (dispatch has its own group, never main's), not from restricting
    # cancel to PRs (Wayne's ruling 2026-12-21).  The literal `true` must not come back.
    grep -q '^concurrency:$' "$ci"
    grep -qF "cancel-in-progress: \${{ github.event_name != 'push' }}" "$ci"
    # The group is keyed by PR NUMBER: a merged PR's closed event carries
    # refs/heads/main, so a ref-only key would cancel main's run, not the PR's
    # (2026-12-18 queue).  `closed` must be a listed type and every job gated
    # off it, or the cancelling run would take runner time itself: seven matrix
    # consumers, four plainly and three that ALSO skip when the changed-path
    # classifier says their work is untouched (2026-12-20) — the extra clause may
    # only ever read the classifier's own outputs, never a second condition.
    grep -qF "group: \${{ github.workflow }}-\${{ github.event_name == 'pull_request' && format('pr-{0}', github.event.pull_request.number) || format('{0}-{1}', github.event_name, github.ref) }}" "$ci"
    grep -qF 'types: [opened, synchronize, reopened, closed]' "$ci"
    [ "$(grep -cE "^    if: github\.event\.action != 'closed'( && .*)?$" "$ci")" -eq 7 ]
    [ "$(grep -E "^    if: github\.event\.action != 'closed' && " "$ci" | grep -v 'needs\.boxes\.outputs\.' | wc -l)" -eq 0 ]
    grep -qE "^    if: github\.event_name != 'push' && github\.event\.action != 'closed'( && .*)?$" "$ci"
    # Secret scan drops superseded full-history scans (a newer tip covers an
    # older one) with the same PR-number key and closed gate; nightly can
    # never stack a dispatch on the schedule.
    local ss="$REPO_ROOT/.github/workflows/secret-scan.yml"
    grep -q '^concurrency:$' "$ss"
    grep -qF 'group: ${{ github.workflow }}-${{ github.event.pull_request.number || github.ref }}' "$ss"
    grep -qF 'types: [opened, synchronize, reopened, closed]' "$ss"
    grep -qF "if: github.event.action != 'closed'" "$ss"
    local nt="$REPO_ROOT/.github/workflows/nightly.yml"
    grep -q '^concurrency:$' "$nt"
    grep -qF 'group: ${{ github.workflow }}' "$nt"
    grep -qF 'cancel-in-progress: false' "$nt"
    # The literal must not come back.
    run grep -n 'box: \[ARM64, X64\]' "$ci"
    [ "$status" -ne 0 ]
}

@test "the repo's own profiles derive a non-empty matrix" {
    run bash -c "'$REPO_ROOT/tools/ci-boxes.sh' --check"
    [ "$status" -eq 0 ]
    [ -n "$output" ]
}

@test "this box's arm is in the derived matrix while its runner serves CI" {
    # The ARM64 profile must stay enabled: it is the one box that serves.  This is
    # the case that would have caught retiring the wrong profile.
    run bash -c "'$REPO_ROOT/tools/ci-boxes.sh'"
    [[ "$output" == *ARM64* ]]
}

@test "the subset pytest step is push-only; the full suite owns PR/dispatch" {
    # 2026-12-21 dedupe: python-unit runs `pytest tests/` (superset) on PR and
    # dispatch, so the python job's subset pytest step must be gated to push,
    # or the single runner pays for the same cases twice.  Ruff/mypy/pyright
    # are not in python-unit and must stay ungated.
    local ci="$REPO_ROOT/.github/workflows/ci.yml"
    [ "$(grep -c "^        if: github.event_name == 'push'$" "$ci")" -eq 2 ]
    grep -qF 'run: python -m pytest -m "not host_coupled" --timeout=120 -q' "$ci"
    grep -qF 'run: python -m pytest tests/ --timeout=120 -q' "$ci"
    # The superset relation the dedupe rests on: python-unit's gate admits
    # every event the python job's gate admits, plus bats-only changes.
    grep -qF "if: github.event_name != 'push' && github.event.action != 'closed' && (needs.boxes.outputs.python == 'true' || needs.boxes.outputs.shell == 'true' || needs.boxes.outputs.bats == 'true')" "$ci"
}
