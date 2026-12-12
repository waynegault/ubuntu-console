#!/usr/bin/env bats
# ==============================================================================
# Unit — check-stub-seams.sh: a seam a test exports must be read somewhere
# ==============================================================================
# WHY THIS EXISTS (measured 2026-12-11/12): three reds in one evening came from a test
# supplying a stub the code path never read.  STUB_CI_WORKERS was exported by tests/unit/92
# and nothing read it for a day; suite 88's v49 case stubbed the census behind a refusal
# that fired first.  Both looked green until CI disagreed.
#
# FALSIFICATION: these cases pin the TOOL.  Case 2 is the STUB_CI_WORKERS shape and must be
# a finding; case 1 is the legitimate one (a stub block reading its own parameter, `$VAR`
# form) and must NOT be.  The first draft matched only `${VAR` and reported five false
# findings on this repo's correct code — case 1 catches that regression.
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export REPO_ROOT
    TOOL="$REPO_ROOT/tools/check-stub-seams.sh"
    SANDBOX="$BATS_TEST_TMPDIR/repo"
    mkdir -p "$SANDBOX/tests" "$SANDBOX/bin" "$SANDBOX/scripts" "$SANDBOX/tools"
    printf '#!/usr/bin/env bash\necho hi\n\n# end of file\n' > "$SANDBOX/bin/x.sh"
}

@test "seams: a stub block reading its own parameter is NOT a finding" {
    cat > "$SANDBOX/tests/a.bats" <<'EOS'
@test "example" {
    export STUB_CODE=403
    cat > "$BATS_TEST_TMPDIR/s" <<EOF
printf '%s\n' "$STUB_CODE"
EOF
}
EOS
    run "$TOOL" "$SANDBOX"
    [ "$status" -eq 0 ]
    [[ "$output" != *"FINDING"* ]]
}

@test "seams: an exported seam read nowhere IS a finding (the STUB_CI_WORKERS shape)" {
    cat > "$SANDBOX/tests/a.bats" <<'EOS'
@test "example" {
    export STUB_ORPHAN_SEAM=1
    run true
}
EOS
    run "$TOOL" "$SANDBOX"
    [ "$status" -eq 1 ]
    [[ "$output" == *"STUB_ORPHAN_SEAM"*"FINDING"* ]]
}

@test "seams: giving the seam a production reader clears it" {
    cat > "$SANDBOX/tests/a.bats" <<'EOS'
@test "example" {
    export STUB_ORPHAN_SEAM=1
    run true
}
EOS
    printf '[[ -n "${STUB_ORPHAN_SEAM:-}" ]] && :\n\n# end of file\n' >> "$SANDBOX/bin/x.sh"
    run "$TOOL" "$SANDBOX"
    [ "$status" -eq 0 ]
}

@test "seams: --list reports without gating" {
    cat > "$SANDBOX/tests/a.bats" <<'EOS'
@test "example" {
    export STUB_ORPHAN_SEAM=1
    run true
}
EOS
    run "$TOOL" --list "$SANDBOX"
    [ "$status" -eq 0 ]
    [[ "$output" == *"FINDING"* ]]
}

@test "seams: this repo reports zero findings" {
    run "$TOOL" "$REPO_ROOT"
    [ "$status" -eq 0 ] || { echo "$output" | grep FINDING; return 1; }
}

# end of file
