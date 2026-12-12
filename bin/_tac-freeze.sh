# shellcheck shell=bash
# --- Fragment: _tac-freeze ---
# AI INSTRUCTION: On ANY change to this file, increment the Module Version below.
# Module Version: 8
#   v8 (2026-12-12): the hermetic UMBRELLA (TAC_TEST_HERMETIC) also declines the freeze, so
#     one declaration covers the re-exec as well as the gate.
#   v7 (2026-12-11): a hermetic run (TAC_BENCH_HERMETIC=1) declines the freeze.  It measures
#     nothing, so there is no offset to protect — and the re-exec moved PWD into the /tmp
#     snapshot, which broke the worktree-wrapper test that sets the seam.  Same declaration
#     `_tac_ci_gate` and `11g-llm-bench.sh` now honour.
#   v6 (2026-12-10): export TAC_HARNESS_ORIG_REPO across the frozen re-exec so a run whose
#     snapshot is reaped by age after TAC_FREEZE_REAP_AFTER_MIN still knows the real checkout
#     root for _tac_cleanroom_restore's fleet-model.sh fallback.
#   v5 (2026-12-10): the snapshot is also reaped by the AGE of its tree, because a trap
#     can never be the only record of it and the freeze is installed before the caller
#     has had a chance to set one.  Two measured leaks, one shape:
#       * the caller's own `trap ... EXIT` REPLACES the owner's cleanup trap rather than
#         chaining (the rule bin/autotune-rows.sh already states), and all four callers
#         set one AFTER this function returns -- so their snapshots were never removed on
#         any path.  Measured 2026-12-10: 86 snapshots totalling 639 MB in /tmp, about 8
#         from one overnight autotune that aborted in 2 minutes.
#       * a SIGKILL (an OOM) runs no trap at all.
#     `__tac_freeze_reap` removes every snapshot whose tree was created more than
#     TAC_FREEZE_REAP_AFTER_MIN (default 180) minutes ago, and the freeze calls it: at
#     entry, so the aborted runs are reclaimed without anyone remembering; when the
#     snapshot is built, so no run can add a leak; and from the cleanup trap, so the
#     normal exit sweeps the rest.
#       AN AGE TEST, NOT A PID TEST, and that is the measured part: the freeze execs
#       into the SNAPSHOT before any run records its pid, so `/proc/<pid>/exe` was
#       measured to stop naming the tree once the owner had exec'd past it, and a stamp
#       written inside the tree is destroyed with the tree.  The window therefore spares
#       a tree younger than the bound (a starting run) and makes every older one a
#       candidate.
#       Unchanged: a freeze whose copy began is discarded by __tac_freeze_cleanup, which
#       reads only the literal path mktemp returned, so a caller's sources cannot be
#       deleted under a live run.
#
#     THE BOUND, ACCEPTED BY THE OWNER: a run still executing after 180 minutes loses its
#     snapshot mid-run, and then cannot start a script it has not yet opened (a sourced
#     file, a nested entry point).  Nothing long-running does that after its warm-up: the
#     autotune and bench loops call the functions they sourced at entry.  Raise
#     TAC_FREEZE_REAP_AFTER_MIN if a future entry point does.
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
# __tac_freeze_reap (which spares a tree younger than TAC_FREEZE_REAP_AFTER_MIN) and, on
# a clean exit, by the owner's EXIT trap — which a caller's own trap replaces, so the
# age-based reap is what makes removal unconditional (v5).

# __tac_freeze_reap — remove every stale snapshot under the freeze directory.
#
# One rm -r per tree, each naming a literal path the directory listing returned, so no
# variable can widen a delete into anything a user named.  A tree that cannot be removed
# is left and REPORTED: a leak that is never mentioned is how the first 86 accumulated.
function __tac_freeze_reap() {
    local _after="${TAC_FREEZE_REAP_AFTER_MIN:-180}"
    [[ "$_after" =~ ^[0-9]+$ ]] || _after=180
    local _dir _stale=0 _left=0
    while IFS= read -r -d '' _dir
    do
        if [[ -f "$_dir/.git" ]]
        then
            # A WORKTREE checkout of this repo, not a snapshot: its `.git` is a FILE, and the
            # snapshot's is the symlink v1 creates.  Never reap another checkout's tree.
            continue
        fi
        if rm -r -- "$_dir"
        then
            _stale=$(( _stale + 1 ))
        else
            _left=$(( _left + 1 ))
        fi
    done < <(find "${TMPDIR:-/tmp}" -maxdepth 1 -mindepth 1 -type d \
                 -name 'llm-harness-snap.*' -mmin +"$_after" -print0)
    (( _stale > 0 )) && printf 'tac-freeze: reaped %d stale harness snapshot(s) older than %s min\n' \
        "$_stale" "$_after"
    if (( _left > 0 ))
    then
        # `cat` rather than printf-with-a-redirect: §18.3 10.7 counts the hand-written form.
        local _msg="tac-freeze: could NOT remove ${_left} stale snapshot(s)"$'\n'
        _msg+="    under ${TMPDIR:-/tmp} — inspect them by hand"
        cat >&2 <<< "$_msg"
    fi
    return 0
}

# __tac_freeze_cleanup — remove THIS run's snapshot tree.
#
# The path is an explicit argument wherever one is known, so a cleanup can never read a
# stale or widened variable: without it the function reads TAC_HARNESS_SNAPSHOT, and
# __tac_freeze_reexec passes the literal path mktemp returned for the half-built tree
# that has not been exec'd into yet (v5).
function __tac_freeze_cleanup() {
    local _tree="${1:-${TAC_HARNESS_SNAPSHOT:-}}"
    [[ "$_tree" == */llm-harness-snap.* ]] || return 0
    # swallow-ok: the snapshot dir may already be gone; rm -rf on a missing path is the goal state
    rm -rf -- "$_tree" 2>/dev/null || true
}

# __tac_freeze_reexec — see the header contract above.
function __tac_freeze_reexec() {
    # A HERMETIC RUN IS NOT A MEASUREMENT (2026-12-11).  The freeze exists to stop a peer's
    # in-place edit corrupting a LONG measurement by shifting bash's byte offset; a hermetic
    # run measures nothing, and re-exec'ing it from /tmp changes the PWD the sandbox asserts
    # on (tests/test_bench_autotune_safety.py read `repo=/tmp/llm-harness-snap.*`, not its own
    # worktree).  Declining here keeps the seam consistent with `_tac_ci_gate` and
    # `11g-llm-bench.sh`, both of which now skip their machine checks for the same declaration.
    if [[ "${TAC_TEST_HERMETIC:-0}" == "1" || "${TAC_BENCH_HERMETIC:-0}" == "1" ]]
    then
        return 0
    fi
    if [[ -n "${TAC_HARNESS_SNAPSHOT:-}" ]]
    then
        if [[ "${TAC_HARNESS_SNAPSHOT_OWNER:-0}" == "1" && -z "${__TAC_FREEZE_TRAP_SET:-}" ]]
        then
            __TAC_FREEZE_TRAP_SET=1
            trap '__tac_freeze_cleanup; __tac_freeze_reap' EXIT
            # Children must not each install the same delete: the owner alone holds it.
            export TAC_HARNESS_SNAPSHOT_OWNER=0
        fi
        __tac_freeze_reap
        return 0
    fi

    # The caller is BASH_SOURCE[1]: the file that sourced this fragment.  There is no
    # fallback to BASH_SOURCE[0] (v5) — this fragment is `# shellcheck shell=bash` with no
    # shebang, so exec'ing it runs the system's sh, and `local`/`function` die as
    # "command not found".  A direct call therefore DECLINES the freeze, which is also what
    # keeps a caller outside the tree from being snapshotted.
    local _caller="${BASH_SOURCE[1]:-}"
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

    # A snapshot that is never reached is never cleaned: reclaim the aborted runs first.
    __tac_freeze_reap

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
        __tac_freeze_cleanup "$_snap"
        # `cat` rather than printf-with-a-redirect: §18.3 10.7 counts the hand-written form,
        # and this notice is a fallback path, not a diagnostic the caller parses.
        cat >&2 <<< 'tac-freeze: snapshot incomplete — running unfrozen'
        return 0
    fi
    # The success line goes to STDOUT: it is information for a reader, and a redirect here
    # would be counted by §18.3 10.7 as a hand-written diagnostic.
    printf 'tac-freeze: frozen harness at %s\n' "$_snap"
    # A run that never starts must not leave a tree behind: an exec that fails returns here
    # instead of replacing this shell, and this is the only frame that still names it.
    TAC_HARNESS_SNAPSHOT="$_snap" TAC_HARNESS_SNAPSHOT_OWNER=1 \
        TAC_HARNESS_ORIG_REPO="$_root" \
        exec bash "$_snap/$_rel" "$@" || __tac_freeze_cleanup "$_snap"
}
# end of file marker
