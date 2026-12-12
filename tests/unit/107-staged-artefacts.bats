#!/usr/bin/env bats
# ==============================================================================
# Unit — check-staged-artefacts.sh: the three gates pre-commit lacked
# ==============================================================================
# WHY THIS EXISTS (measured 2026-12-11/12): bin/qwen-session-nudge.sh shipped at mode
# 100644 without an AI INSTRUCTION, a Module Version marker, or the `# end of file`
# sentinel.  `pre-commit` accepted it and FOUR CI gates then failed on every tip carrying
# it — Module Integrity, three Fast Test cases, and unit case 236.  The tool mirrors those
# gates; these cases pin that it FIRES on each defect and stays silent on a clean tree.
#
# FALSIFICATION: delete any one `report` line from the tool and the matching case below
# goes red.  The last case runs the tool over THIS REPO, which is the shape pre-push uses —
# a rule that invents findings on a green tree is worse than no rule (a first draft did
# exactly that: 130 findings, because scripts/NN-*.sh are sourced and not executable).
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export REPO_ROOT
    TOOL="$REPO_ROOT/tools/check-staged-artefacts.sh"
    SANDBOX="$BATS_TEST_TMPDIR/repo"
    mkdir -p "$SANDBOX/bin" "$SANDBOX/scripts"
    git -C "$SANDBOX" init -q .
    # A compliant bin/ script, so each case isolates ONE defect.
    printf '#!/usr/bin/env bash\n# AI INSTRUCTION: bump the version below.\n# Module Version: 1\necho ok\n\n# end of file\n' \
        > "$SANDBOX/bin/good.sh"
    chmod +x "$SANDBOX/bin/good.sh"
    git -C "$SANDBOX" add -A
}

@test "artefacts: a compliant bin script passes" {
    run "$TOOL" --staged "$SANDBOX"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "artefacts: the nudge's four defects are each reported" {
    printf '#!/usr/bin/env bash\necho nudge\nexit 0\n' > "$SANDBOX/bin/qwen-session-nudge.sh"
    git -C "$SANDBOX" add -A
    run "$TOOL" --staged "$SANDBOX"
    [ "$status" -eq 1 ]
    [[ "$output" == *"end-of-file: bin/qwen-session-nudge.sh"* ]]
    [[ "$output" == *"ai-instruction: bin/qwen-session-nudge.sh"* ]]
    [[ "$output" == *"module-version: bin/qwen-session-nudge.sh"* ]]
    [[ "$output" == *"executable: bin/qwen-session-nudge.sh"* ]]
}

@test "artefacts: a missing end-of-file sentinel alone fails" {
    printf '#!/usr/bin/env bash\n# AI INSTRUCTION: x\n# Module Version: 1\necho ok\n' > "$SANDBOX/bin/good.sh"
    chmod +x "$SANDBOX/bin/good.sh"
    git -C "$SANDBOX" add -A
    run "$TOOL" --staged "$SANDBOX"
    [ "$status" -eq 1 ]
    [[ "$output" == *"end-of-file: bin/good.sh"* ]]
    [[ "$output" != *"ai-instruction"* ]]
}

@test "artefacts: a sourced scripts/NN-*.sh is NOT required to be executable" {
    # The gate that would be wrong: 27 sourced modules are 100644 by design.
    printf '#!/usr/bin/env bash\n# AI INSTRUCTION: x\n# Module Version: 1\necho ok\n\n# end of file\n' \
        > "$SANDBOX/scripts/01-constants.sh"
    git -C "$SANDBOX" add -A
    run "$TOOL" --staged "$SANDBOX"
    [ "$status" -eq 0 ]
}

@test "artefacts: this repo's committed corpus is clean" {
    # The shape pre-push uses.  A finding here means the rule invents work.
    run "$TOOL" --tree "$REPO_ROOT"
    [ "$status" -eq 0 ] || { echo "$output"; return 1; }
}

# end of file
