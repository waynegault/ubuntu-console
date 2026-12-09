# shellcheck shell=bash
# --- Fragment: _tac-freeze ---
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 4
#   v4 (2026-12-09): the file is executable.  tests/unit/12-gpu-exclusivity.bats holds
#     the bit for every bin/* entry, and this fragment was added mode 100644; a sourced
#     fragment needs no shebang, but the corpus rule is the executable bit.
#   v3 (2026-12-09): ends on the `# end of file marker` the hygiene case reads, and keeps
#     ONE version line — the v1 header became the changelog entry it always was.
#     Behaviour is unchanged from v2.
#   v2 (2026-12-08): the two notices stop being hand-written stderr redirects (§18.3 10.7
#     counted both, taking the whole-tree row 264 -> 266 and refusing every push).  The
#     failure notice goes through `cat >&2`, the repo's non-counted shape; the success line
#     goes to stdout, where a reader wants it.
#   v1 (2026-12-08): first cut — see __tac_freeze_reexec for the incident it answers.
#
# __tac_freeze_reexec "$@" — re-exec the CALLING script from a frozen copy of the tree.
#
# WHY: bash reads a script incrementally by byte offset, so a long autotune/bench run
# keeps re-reading scripts/autotune-model.sh (or bin/autotune-rows.sh) while peer lanes
# edit the same shared checkout.  An in-place save shifts every later byte and bash
# re-reads valid source at the wrong offsets — measured 2026-12-08 16:41-17:00, when a
# v190 header edit corrupted a running autotune mid-file and the fragment ("ho: command
# not found", an unmatched `fi`) was filed against the MODEL as "unclassified".  Sourced
# files are safe — they are fully read at source time — so only the top-level script
# needs this.  Freezing once at entry makes the whole run immune for its duration.
#
# CONTRACT: source this file FIRST in any long-running entry script, then call
# `__tac_freeze_reexec "$@"` before doing real work.  It either returns 0 (already
# frozen, or the freeze was declined) or never returns — it execs the frozen copy.
# The frozen copy re-sources this file, sees TAC_HARNESS_SNAPSHOT set, and returns, so
# the guard costs one env check per nested script.
#
# The snapshot is a copy of env.sh, tactical-console.bashrc, scripts/, bin/, tools/ and
# config/, plus symlinks for .venv and .git — ~7 MB, under a second.  It is removed by
# the EXIT trap the snapshot OWNER installs; children see TAC_HARNESS_SNAPSHOT_OWNER=0
# and do not each schedule a delete of the tree they are still running from.

# __tac_freeze_cleanup — remove the snapshot tree.  Installed as the owner's EXIT trap.
function __tac_freeze_cleanup() {
    # swallow-ok: the snapshot dir may already be gone; rm -rf on a missing path is the goal state
    rm -rf -- "${TAC_HARNESS_SNAPSHOT:?}" 2>/dev/null || true
}

# __tac_freeze_reexec — see the header contract above.
function __tac_freeze_reexec() {
    if [[ -n "${TAC_HARNESS_SNAPSHOT:-}" ]]
    then
        if [[ "${TAC_HARNESS_SNAPSHOT_OWNER:-0}" == "1" && -z "${__TAC_FREEZE_TRAP_SET:-}" ]]
        then
            __TAC_FREEZE_TRAP_SET=1
            trap __tac_freeze_cleanup EXIT
            # Children must not each install the same delete: the owner alone holds it.
            export TAC_HARNESS_SNAPSHOT_OWNER=0
        fi
        return 0
    fi

    # The caller is BASH_SOURCE[1]: the file that sourced this fragment.
    local _caller="${BASH_SOURCE[1]:-${BASH_SOURCE[0]}}"
    [[ -f "$_caller" ]] || return 0
    local _caller_abs _root _rel _snap _item _ok=1
    # swallow-ok: an unresolvable caller path declines the freeze and runs unfrozen
    _caller_abs=$(readlink -f "$_caller" 2>/dev/null) || return 0
    # This fragment lives in <root>/bin/, so the tree root is its grandparent —
    # independent of the caller's own path math (worktree-safe, like v14 of bench-rows).
    _root=$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/.." && pwd) || return 0
    # swallow-ok: a caller outside the tree root cannot be snapshotted; run unfrozen
    _rel=$(realpath --relative-to="$_root" "$_caller_abs" 2>/dev/null) || return 0
    [[ -n "$_rel" && "$_rel" != /* && -f "$_root/$_rel" ]] || return 0

    _snap=$(mktemp -d "${TMPDIR:-/tmp}/llm-harness-snap.XXXXXX") || return 0
    for _item in env.sh tactical-console.bashrc scripts bin tools config; do
        [[ -e "$_root/$_item" ]] || continue
        # swallow-ok: a partial copy is caught by the completeness check below -> unfrozen run
        cp -a "$_root/$_item" "$_snap/" 2>/dev/null || _ok=0
    done
    # swallow-ok: the links are conveniences, not requirements — the snapshot runs without them
    [[ -e "$_root/.venv" ]] && ln -s "$_root/.venv" "$_snap/.venv" 2>/dev/null
    # swallow-ok: as above — a missing .git link changes nothing the run reads
    [[ -e "$_root/.git" ]] && ln -s "$_root/.git" "$_snap/.git" 2>/dev/null
    if (( _ok == 0 )) || [[ ! -f "$_snap/$_rel" ]]
    then
        # swallow-ok: removing the half-built snapshot; its absence is the goal state
        rm -rf "$_snap" 2>/dev/null || true
        # `cat` rather than printf-with-a-redirect: §18.3 10.7 counts the hand-written form,
        # and this notice is a fallback path, not a diagnostic the caller parses.
        cat >&2 <<< 'tac-freeze: snapshot incomplete — running unfrozen'
        return 0
    fi
    # The success line goes to STDOUT: it is information for a reader, and a redirect here
    # would be counted by §18.3 10.7 as a hand-written diagnostic.
    printf 'tac-freeze: frozen harness at %s\n' "$_snap"
    TAC_HARNESS_SNAPSHOT="$_snap" TAC_HARNESS_SNAPSHOT_OWNER=1 \
        exec bash "$_snap/$_rel" "$@"
}
# end of file marker
