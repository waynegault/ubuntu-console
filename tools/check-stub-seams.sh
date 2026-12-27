#!/usr/bin/env bash
# check-stub-seams.sh — every test-visible seam must have a READER in production code.
#
# WHY (measured 2026-12-11/12): three separate reds in one evening came from a test that
# supplied a stub the code path never read —
#   * STUB_CI_WORKERS was exported by tests/unit/92 and nothing read it, until ci lib v6;
#   * suite 88's v49 case stubbed the runner census, but _tac_cleanroom_enter refused at the
#     in-flight layer IN FRONT of it, so the stub never mattered;
#   * and the same case then reddened in CI while passing locally.
# A green from a stub nothing calls proves nothing, and the failure is silent: the case keeps
# passing until the code under it changes.  This tool makes the population visible.
#
# WHAT COUNTS AS A SEAM.  A variable whose name starts STUB_ or is an explicit TAC_* seam
# (…_HERMETIC, …_ALLOW_STOPS, …_SEAM).  For each one it answers three questions:
#
#   exported   a test exports it for a CHILD process (export VAR= / "VAR": "…" in a dict)
#   consumed   a test file itself reads it (${VAR}) — a stub block parameterising its own
#              doubles, which is legitimate and needs no production reader
#   reader     the production tree reads it (bin/ scripts/ tools/)
#
# The finding is **exported and NOT consumed by the test that exports it and NOT read by
# production** — an exported seam that nothing anywhere reads.  That is the STUB_CI_WORKERS
# shape.  A seam read by production but never exported is a WARNING: it may be dead code, or
# it may be set by an operator.
#
# Modes:
#   (default) <repo>    report, exit 1 on any finding
#   --list   <repo>     the full census table, exit 0 (for reading, not gating)
#
# Module Version: 4
#   v4 (2026-12-27): remove orphan swallow-ok prefix above read_in_tests() definition.
#   v3 (2026-12-22): set -e joins set -uo pipefail.  Audit: every grep probe is a
#     function's last command reached only through `&&` lists or process
#     substitutions, where -e cannot fire; verdict exits are explicit.
#   v2 (2026-12-12): the §18.3 rows this tool raised are fixed at source — stderr through a
#     `warn` helper, the refusal through one `die`, and the parse case block documented.
#   v1 (2026-12-12): first cut, from the three stub-inert reds of 2026-12-11.
set -euo pipefail

MODE="gate"
REPO=""
while (( $# > 0 )); do
    case "$1" in
        --list) MODE="list"; shift ;;
        -h|--help) sed -n '2,34p' "$0"; exit 0 ;;
        *) REPO="$1"; shift ;;
    esac
done
# warn — one message per call, on stderr, the shape tools/check-hooks-path.sh uses.
warn() {
    {
        printf 'check-stub-seams: %s\n' "$*"
    } >&2
}

# function definitions need a comment directly above (the repo's own rule).
# die — one refusal path, so the exit code and stream have a single home.
die() {
    warn "$*"
    exit 64   # 64 = EX_USAGE, the same code check-hooks-path.sh uses
}
[[ -n "$REPO" ]] || die "no repo given"

# seam_vars — every seam-typed variable name mentioned anywhere under tests/.
seam_vars() {
    local _pat='\b(STUB_[A-Z_]+|TAC_[A-Z_]*(HERMETIC|ALLOW_STOPS|SEAM)[A-Z_]*)'
    # swallow-ok: a tree with no test files yields no seams, which is the empty corpus
    grep -rhoE "$_pat" "$REPO"/tests --include='*.bats' --include='*.py' 2>/dev/null | sort -u
}

# is_exported <var> — true when a test hands it to a child (shell export or a Python env dict).
is_exported() {
    # swallow-ok: grep exit 1 IS the answer ("not exported")
    grep -rqE "export +$1=|[\"']$1[\"'] *:" "$REPO"/tests --include='*.bats' --include='*.py' 2>/dev/null
}

# read_in_tests <var> — true when a test file itself consumes it (a stub block's parameter).
# `$VAR` AND `${VAR` both count.  The first draft matched only `${VAR`: measured 2026-12-12,
# that reported FIVE false findings (STUB_BODY, STUB_CALLS, STUB_CODE, STUB_ROOT, STUB_STATE),
# each of which a stub heredoc reads as a plain `$VAR` — a gate that cries wolf on correct
# code is worse than no gate.
# grep exit 1 IS the answer ("not read"); the two forms are both tried.
read_in_tests() {
    # swallow-ok: grep exit 1 IS the answer ("the $VAR form is absent")
    if grep -rqF "\$$1" "$REPO"/tests --include='*.bats' 2>/dev/null; then
        return 0
    fi
    # swallow-ok: grep exit 1 IS the answer (the ${VAR form is simply absent)
    grep -rqF "\${$1" "$REPO"/tests --include='*.bats' 2>/dev/null
}

# read_in_prod <var> — true when production code consumes it.
read_in_prod() {
    # swallow-ok: grep exit 1 IS the answer ("production does not read it")
    grep -rqF "$1" "$REPO"/bin "$REPO"/scripts "$REPO"/tools --include='*.sh' --include='*.py' 2>/dev/null
}

findings=0
warnings=0
printf '%-26s %-8s %-9s %-7s\n' VAR EXPORTED TEST-READ PROD-READ
while IFS= read -r v; do
    [[ -n "$v" ]] || continue
    ex="no"; tr="no"; pr="no"
    is_exported "$v"   && ex="yes"
    read_in_tests "$v" && tr="yes"
    read_in_prod "$v"  && pr="yes"
    printf '%-26s %-8s %-9s %-7s' "$v" "$ex" "$tr" "$pr"
    if [[ "$ex" == "yes" && "$tr" == "no" && "$pr" == "no" ]]; then
        printf '  FINDING: exported by a test, read nowhere'
        findings=$((findings + 1))
    elif [[ "$ex" == "no" && "$pr" == "yes" ]]; then
        printf '  WARN: production reads it; no test exports it'
        warnings=$((warnings + 1))
    fi
    printf '\n'
done < <(seam_vars)

printf '\n%s seam(s): %d finding(s), %d warning(s)\n' \
    "$(seam_vars | wc -l)" "$findings" "$warnings"

[[ "$MODE" == "list" ]] && exit 0
(( findings == 0 )) || exit 1
exit 0

# end of file
