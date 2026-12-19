#!/usr/bin/env bats
# ==============================================================================
# Unit — tools/check-module-versions.sh (Module Version discipline guard)
# ==============================================================================
# Hermetic: every case builds a throwaway git repository under $BATS_TEST_TMPDIR
# and points the guard at it with --repo, so this repo's index — which another
# session may share — is never staged or committed against.
#
# The guard exists because TACTICAL_PROFILE_VERSION is the SUM of every module's
# `# Module Version: N`: a forgotten bump mislabels every version derived from
# it, while the module still loads and its tests still pass.
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    export GUARD="$REPO_ROOT/tools/check-module-versions.sh"
    export TMPREPO
    TMPREPO="$(mktemp -d)"

    ( cd "$TMPREPO" \
        && git init -q . \
        && git config user.email t@example.com \
        && git config user.name t \
        && mkdir -p scripts \
        && printf '#!/usr/bin/env bash\n# Module Version: 5\necho hi\n' > scripts/x.sh \
        && git add -A \
        && git commit -qm init )
    mkdir -p "$TMPREPO/.git/info"
}

teardown() {
    rm -rf "${TMPREPO:-/tmp/bats-noop}"
}

@test "module-versions: a changed module that kept its version fails (staged)" {
    printf '#!/usr/bin/env bash\n# Module Version: 5\necho hi\necho more\n' > "$TMPREPO/scripts/x.sh"
    ( cd "$TMPREPO" && git add -A )
    run "$GUARD" --staged --repo "$TMPREPO"
    [[ "$status" -eq 1 ]]
    [[ "$output" == *"unchanged on a modified file"* ]]
}

@test "module-versions: a changed module with a bumped version passes (staged)" {
    printf '#!/usr/bin/env bash\n# Module Version: 6\necho hi\necho more\n' > "$TMPREPO/scripts/x.sh"
    ( cd "$TMPREPO" && git add -A )
    run "$GUARD" --staged --repo "$TMPREPO"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"all versions bumped"* ]]
}

@test "module-versions: a changed .sh without the marker is ignored" {
    printf '#!/usr/bin/env bash\necho no-marker\n' > "$TMPREPO/scripts/nomarker.sh"
    ( cd "$TMPREPO" && git add -A )
    run "$GUARD" --staged --repo "$TMPREPO"
    [[ "$status" -eq 0 ]]
    [[ "$output" == *"no changed module versions to check"* ]]

    # ...but the "ignored" class must not quietly grow to cover the scripts that
    # matter.  Every bin/*.sh is deliberately INSIDE the guard (2026-09-14: the
    # watchdog, bench-timeout-runner and tac_hostmetrics were all outside it, so
    # an edit to any of them passed review unnoticed).
    local f
    for f in "$REPO_ROOT"/bin/*.sh; do
        grep -q '^# Module Version:' "$f" \
            || { echo "FAIL: ${f##*/} carries no Module Version marker"; return 1; }
    done
}

@test "module-versions: a brand-new module file is skipped (no previous version)" {
    printf '#!/usr/bin/env bash\n# Module Version: 1\necho new\n' > "$TMPREPO/scripts/new.sh"
    ( cd "$TMPREPO" && git add -A )
    run "$GUARD" --staged --repo "$TMPREPO"
    [[ "$status" -eq 0 ]]
}

@test "module-versions: --worktree compares against the given base" {
    printf '#!/usr/bin/env bash\n# Module Version: 5\necho hi\necho more\n' > "$TMPREPO/scripts/x.sh"
    run "$GUARD" --worktree --repo "$TMPREPO"
    [[ "$status" -eq 1 ]]

    printf '#!/usr/bin/env bash\n# Module Version: 7\necho hi\necho more\n' > "$TMPREPO/scripts/x.sh"
    run "$GUARD" --worktree --repo "$TMPREPO"
    [[ "$status" -eq 0 ]]
}

@test "module-versions: refuses with a clear error outside a git repository" {
    local nogit
    nogit="$(mktemp -d)"
    run "$GUARD" --staged --repo "$nogit"
    [[ "$status" -eq 2 ]]
    [[ "$output" == *"not a git repository"* ]]
    rm -rf "$nogit"
}

@test "module-versions: --version prints its version" {
    run "$GUARD" --version
    [[ "$status" -eq 0 ]]
    [[ "$output" == "check-module-versions 1" ]]
}

@test "module-versions: every canonical module carries exactly ONE version line" {
    # Catches the 2026-10-25 defect recurring (measured again 2026-11-11, inspection
    # 13.4.3): a module that keeps its history as additional `# Module Version: N`
    # lines.  The loader greps EVERY match and sums them, so the profile version was
    # 13.553 against a canonical 13.463 with nothing else wrong.  The canonical set is
    # _module-list.sh, not a glob: 18-lint.sh is a utility, not a module.
    run bash -c 'source "$1"; __tac_module_list' _ "$REPO_ROOT/scripts/_module-list.sh"
    [ "$status" -eq 0 ]
    [ -n "$output" ]
    local module count
    while IFS= read -r module; do
        [[ -n "$module" ]] || continue
        count=$(grep -c '^# Module Version:' "$REPO_ROOT/scripts/$module.sh")
        [ "$count" -eq 1 ] || {
            echo "$module.sh carries $count '# Module Version:' lines, expected 1"
            return 1
        }
    done <<< "$output"

    # The canonical list is not the whole risk: a SUB-module (11d/11e, 09a-09f) keeps
    # the same marker, and the day one joins the list its history lines would be summed.
    # Measured 2026-11-28: 11d carried 2, 11e 5 and autotune-model 13; all normalised.
    local f count
    for f in "$REPO_ROOT"/scripts/*.sh; do
        count=$(grep -c '^# Module Version:' "$f")
        [ "$count" -le 1 ] || {
            echo "${f##*/} carries $count '# Module Version:' lines, expected at most 1"
            return 1
        }
    done
}

# end of file
