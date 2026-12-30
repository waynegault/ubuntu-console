#!/usr/bin/env bash
# qwen-guard-patch.sh — re-apply the local relaxations to the Qwen daemon's shell guard,
# after an IDE-companion update replaces the bundled chunk.
#
# WHAT IT PATCHES (three states, reported separately; "the two states" Wayne asked to be
# reported distinctly on 2026-10-01 are states 2 and 3 — state 1 is the older 2026-09-16 patch):
#
#   1. read-only allowlist (LOCAL PATCH 2026-09-16)
#      The guard's RELOCATED_READ_ONLY_GIT_SUBCOMMANDS lists exactly two verbs stock
#      ("cat-file", "rev-parse"), so every other read-only verb (log, status, diff, show,
#      ls-files, ...) is refused as a "mutating Git command" when it targets a repository
#      outside the session working directory.  This hunk adds the read-only-in-every-form
#      verbs.  Verbs with a write mode behind a flag (branch, tag, config, remote, worktree,
#      stash, reflog, symbolic-ref) are deliberately NOT listed: a subcommand-keyed allowlist
#      cannot express "only with --list".
#
#   2. git token must name git (LOCAL PATCH 2026-10-01)
#      evaluateUnrecognizedRun treated ANY token whose text contains the word `git` as a git
#      program (GIT_WORD_PATTERN = /\bgit\b/i).  So an ordinary argument that merely NAMES a
#      path — `.../qwen-memory-stores-under-git.md`, `/tmp/probe-git.md` — turned an unrelated
#      command into a "relocated Git command", and the denial then asserted a mutation AND a
#      repository target that did not exist.  Measured 2026-10-01, same cwd, byte-identical
#      files, only the filename differing:
#        DENIED   cd ~/.qwen && markdownlint --config .markdownlint.jsonc \
#                   memories/reference/qwen-memory-stores-under-git.md
#                 -> "denied a mutating Git command outside the session working directory:
#                     /home/wayne/.qwen"
#        ALLOWED  the same command naming /tmp/qgc/control-plain.md
#      A git token must now NAME git: the program word itself (`git`, `/usr/bin/git`) or a path
#      component named `.git`.  That keeps `cd <other> && cat .git/HEAD` refused (audit row 14)
#      while dropping matches inside plain arguments and quoted words.  Dropping those is safe:
#      command-substitution bodies are still evaluated recursively on their own merits, so a
#      mutating git hidden in `"$(...)"` is refused by the body's own evaluation, not by this
#      token test.  The test stays fail-CLOSED on purpose — it accepts any program-shaped git
#      token, which is what catches an unmodelled wrapper such as `nice -n 5 git -C <other>
#      commit` — so a bare `git` word used as an argument is still refused when the working
#      directory is outside the session root.  That residual false positive is stock behaviour,
#      unchanged here, and is now reported honestly rather than as a "mutating Git command".
#      The same hunk makes two denials name what was actually matched, instead of reusing the
#      "mutating Git command" prefix for a decision that is not a git invocation at all.
#
#   3. allowed mutating repositories (LOCAL PATCH 2026-10-01)
#      Wayne, 2026-10-01: "i authorise widening the guard's mutating-verb allowlist" so this
#      session can commit the ~/.qwen memory stores (two repos, the second nested in the
#      first).  Implemented as an EXPLICIT repository-root allowlist — those two paths only at
#      the time — NOT a blanket "any relocated mutating git", which would remove the protection
#      the guard exists to provide for every other repository on the box.  Extended 2026-10-25
#      to add /home/wayne/github-wsl/ubuntu-console on Wayne's explicit instruction.  Applied at the three gates
#      that decide an OUTSIDE_TARGET denial, so it relaxes ONLY "which repository is
#      reachable"; the dynamic-relocation, unparseable-payload and unrecognized-program
#      refusals are untouched.
#
# WHY THIS EXISTS
#   Full rationale, evidence and the harness that tests the patched file:
#   /home/wayne/github-wsl/ubuntu-console/docs/qwen-shell-guard-audit.md  (that doc now documents all
#   three states — state 1 under "Local patch", states 2 and 3 under "The 2026-10-01 patch";
#   ubuntu-console owns it).
#
# WHICH COPY MATTERS (corrected 2026-09-27)
#   Which copy enforces a session depends on where THAT session runs.  A WSL-remote
#   session's daemon and extension host both run WSL-side (that is what `-linux-x64`
#   means), so for the sessions this box actually runs the Linux copy is the one in
#   play; the win32 copy would be the one in play for a Windows-hosted session.  So:
#   patch EVERY copy (this script globs both roots), then restart the process that enforces
#   the session in question — for a WSL session that is a VS Code window reload, not a WSL
#   reboot (measured 2026-09-16: a reboot did not reload it).
#
#   A window that is NOT reloaded keeps running the code its daemon loaded at start, even
#   with the file already patched on disk — measured 2026-10-01: Wayne reloaded a window and
#   this session's daemon still refused, so the session's own daemon had to be identified
#   before the patch could be believed.  Companion updates revert the patch again; re-run
#   this script and reload.
#
# 0.24.6 SUPPORT (added 2026-09-27)
#   The 0.24.6 companion re-spelled the declaration without a semantic change, so the
#   0.24.5 anchor no longer matched and this script refused (correctly).  Both spellings
#   are now recognised, and the replacement is emitted in the matching style:
#     0.23.4-0.24.5:  var RELOCATED_READ_ONLY_GIT_SUBCOMMANDS = /* @__PURE__ */ new Set(["cat-file", "rev-parse"]);
#     0.24.6:         var RELOCATED_READ_ONLY_GIT_SUBCOMMANDS=new Set(["cat-file","rev-parse"]);
#
# 0.35.0 SUPPORT (added 2026-12-30)
#   The 0.35.0 companion minifies the declaration into a comma-separated var statement with a
#   one- or two-letter identifier, so the NAME is no longer a stable anchor:
#     var yt=new Set(["cat-file","rev-parse"]),kt=new Set(["--filters","--output","--textconv"]);
#   The stock pair is unchanged in meaning, so the patch is still needed.  The third spelling
#   therefore anchors on the VALUE (`=<ident>=new Set(["cat-file","rev-parse"])`) and rewrites
#   only that set, keeping the identifier and the trailing comma that joins the next declarator.
#   Deliberately NOT keyed on `yt`: the minifier renames it on every release.
#   (The doc's first draft of the 0.24.6 re-audit said "no var"; that was a grep-pattern
#   artefact — the pattern excluded it.  The var IS there; only the @__PURE__ annotation
#   and the spacing changed.)
#
#   The optional second hunk (naming the refused verb in the OUTSIDE_TARGET message) is
#   applied only when its 0.24.5-shaped anchor is present.  On 0.24.6+ it is SKIPPED and
#   reported: the new shape's enclosing scope for `invocation` is not verifiable by inspection
#   here, and `node --check` validates syntax only — a wrong reference would pass the check and
#   fail at runtime, which is not a trade worth making for a diagnostic nicety.  The honest
#   wording in state 2 covers the same ground without touching that scope.
#
# SAFETY
#   * Patches by EXACT string match and refuses anything it does not recognise —
#     a future bundle whose shape has changed is REPORTED, never patched blind.
#   * The hunks are per-chunk all-or-nothing: if any anchor a chunk needs is missing, the
#     chunk is left byte-identical, the backup taken for the attempt is removed, and the
#     chunk is reported MISMATCH.
#   * Backs up the chunk once (…js.orig-<timestamp>) before the first patch.
#   * Asserts the stock pair ("cat-file", "rev-parse") AND every allowlisted repository root
#     survive into the replacement — the 2026-09-27 fault listed only the ADDITIONS and so
#     shipped a guard STRICTER than stock; that now fails loudly instead of silently.
#   * Runs `node --check` afterwards and rolls back if the bundle stops parsing.
#   * Idempotent: a chunk already carrying all three markers is left alone.
#
# USAGE
#   qwen-guard-patch.sh          # apply (or report) for every installed companion
#   qwen-guard-patch.sh --check  # report only; exit 1 if any state is missing
#
# TRACKED HERE since 2026-10-01: this script lived only as a loose copy at
# ~/.local/bin/qwen-guard-patch.sh, so the patch that keeps relocated read-only git
# working (docs/qwen-shell-guard-audit.md) was unversioned and its re-application
# after a companion update rested on an untracked file.  `install.sh` links every file
# in `bin/` into ~/.local/bin, so the stable path keeps resolving — now as a symlink to
# this file.  The companion to it, qwen-guard-selfheal.sh, is tracked beside it.
#
# AI INSTRUCTION: Increment version on significant changes.
# Module Version: 5
#   v2 (2026-10-15): embedded Python uses the shared repository-venv-first resolver.
#   v3 (2026-10-25): add /home/wayne/github-wsl/ubuntu-console to the mutating-repository allowlist.
#   v4 (2026-10-30): repo relocated to ~/github-wsl/ubuntu-console - allowlist repointed.
#   v5 (2026-12-30): 0.35.0 minified spelling supported - allowlist anchored on the VALUE (the
#                    identifier is mangled), and the git-token / mutating-repo hunks ported to
#                    the minified names (v = realpath, P = isWithinRoot, q = executableBaseName).
set -euo pipefail

_BIN_PATH="$(readlink -f -- "${BASH_SOURCE[0]}")"
REPO_ROOT="$(cd "$(dirname "$_BIN_PATH")/.." && pwd)"
# shellcheck source=tools/python-runtime.sh
source "$REPO_ROOT/tools/python-runtime.sh"
PYTHON_BIN="$(_tac_python_path "$REPO_ROOT")"

MARKER_RO="LOCAL PATCH 2026-09-16"
MARKER_TOKEN="LOCAL PATCH 2026-10-01 (git token must name git)"
MARKER_WRITE="LOCAL PATCH 2026-10-01 (allowed mutating repositories)"

STOCK_0245='var RELOCATED_READ_ONLY_GIT_SUBCOMMANDS = /* @__PURE__ */ new Set(["cat-file", "rev-parse"]);'
STOCK_0246='var RELOCATED_READ_ONLY_GIT_SUBCOMMANDS=new Set(["cat-file","rev-parse"]);'
# 0.35.0 minified spelling: the identifier is mangled, so match the VALUE only.
STOCK_MANGLED='new Set(["cat-file","rev-parse"])'
# 0.35.0 layout signature: the minified unrecognised-run evaluator.  This, not the state, is
# what selects the mangled hunk set (see the style-selection comment).
MANGLED_LAYOUT='async function oe(e,o,t,i,r){'

# Repository roots this box may mutate from OUTSIDE the session working directory.  The two
# ~/.qwen stores are git repositories and the second is nested inside the first, so both are
# named explicitly; ~/github-wsl/ubuntu-console was added 2026-10-25 on Wayne's explicit instruction.
ALLOWED_MUTATING_REPOSITORY_ROOTS=(
    "/home/wayne/.qwen"
    "/home/wayne/.qwen/memories"
    "/home/wayne/github-wsl/ubuntu-console"
)

check_only=0
[[ "${1:-}" == "--check" ]] && check_only=1

shopt -s nullglob
chunks=(
    # WSL-side (remote) installs
    "$HOME"/.vscode-server/extensions/qwenlm.qwen-code-vscode-ide-companion-*/dist/qwen-cli/chunks/daemon-git-worktree-guard-*.js
    # Windows-side installs
    /mnt/c/Users/*/.vscode/extensions/qwenlm.qwen-code-vscode-ide-companion-*/dist/qwen-cli/chunks/daemon-git-worktree-guard-*.js
)
if (( ${#chunks[@]} == 0 ))
then
    echo "qwen-guard-patch: no companion guard chunk found — nothing to do"
    exit 0
fi

# The allowlisted roots as a JavaScript array-literal body, via python's json encoder, so a
# path containing a quote or a backslash cannot break the emitted source.
roots_as_json="$("$PYTHON_BIN" -c 'import json,sys; print(",".join(json.dumps(a) for a in sys.argv[1:]))' \
    "${ALLOWED_MUTATING_REPOSITORY_ROOTS[@]}")"

rc=0
for f in "${chunks[@]}"
do
    name="$(basename "$f")"

    # The three states, as they stand on disk right now.  state_ro: any value other than
    # applied/BROKEN means the stock anchor is not there either, i.e. UNKNOWN shape.
    state_ro="MISSING"
    if grep -qF "$MARKER_RO" "$f"
    then
        if grep -qF '"cat-file"' "$f" && grep -qF '"rev-parse"' "$f"
        then
            state_ro="applied"
        else
            state_ro="BROKEN"
        fi
    elif grep -qF "$MANGLED_LAYOUT" "$f"
    then
        # A mangled chunk that carries no allowlist marker is patched but unmarked - the state
        # 0.35.0 v5 passes left behind (the write was committed, the marker spelling was not
        # what the state detection greps for).  Fall through to the style block, which restamps.
        state_ro="applied"
    elif ! grep -qF "$STOCK_0245" "$f" && ! grep -qF "$STOCK_0246" "$f" \
        && ! grep -qF "$STOCK_MANGLED" "$f"
    then
        state_ro="UNKNOWN"
    fi
    state_token="MISSING"
    grep -qF "$MARKER_TOKEN" "$f" && state_token="applied"
    state_write="MISSING"
    grep -qF "$MARKER_WRITE" "$f" && state_write="applied"

    if [[ "$state_ro" == "BROKEN" ]]
    then
        echo "  BROKEN   $name (read-only allowlist: BROKEN; git-token rule: $state_token; mutating-repo allowlist: $state_write)" >&2
        echo "           carries the LOCAL PATCH 2026-09-16 marker but the stock verbs are gone." >&2
        echo "           That is the 2026-09-27 allowlist-replacement fault: restore the" >&2
        echo "           …js.orig-* backup over the chunk and re-run this script." >&2
        rc=1
        continue
    fi

    if [[ "$state_ro" == "UNKNOWN" ]]
    then
        echo "  UNKNOWN  $name (read-only allowlist: UNKNOWN — neither known stock allowlist string is present)" >&2
        echo "           The bundle changed shape again; inspect it before patching:" >&2
        echo "           grep -n RELOCATED_READ_ONLY_GIT_SUBCOMMANDS $f" >&2
        rc=1
        continue
    fi

    if [[ "$state_ro" == "applied" && "$state_token" == "applied" && "$state_write" == "applied" ]]
    then
        echo "  ok       $name (read-only allowlist: applied; git-token rule: applied; mutating-repo allowlist: applied)"
        continue
    fi

    if (( check_only ))
    then
        echo "  NEEDS    $name (read-only allowlist: $state_ro; git-token rule: $state_token; mutating-repo allowlist: $state_write)" >&2
        rc=1
        continue
    fi

    # The 0.35.0 layout is detected by its own minified evaluator signature, NOT by the state:
    # once the allowlist hunk has landed, state_ro reads "applied" and the value anchor is gone,
    # so a state-keyed choice would fall back to the un-minified hunks and their anchors would
    # miss every time (measured 2026-12-30: patched 0.35.0 refused on "predicate ... occurs 0
    # times" exactly that way).  The signature survives our own edit, so it stays true.
    if grep -qF "$MANGLED_LAYOUT" "$f"
    then
        style="mangled"
    elif [[ "$state_ro" == "applied" ]]
    then
        style=""
    elif grep -qF "$STOCK_0246" "$f"
    then
        style="0246"
    else
        style="0245"
    fi

    backup="$f.orig-$(date +%Y%m%d-%H%M%S)"
    cp -p "$f" "$backup"
    echo "  backup   $backup"

    # The edits are applied by python (exact, multi-line, no sed escaping games).  Every anchor
    # must be present exactly once; nothing is written unless every hunk that is still needed
    # finds its anchor, so the states are applied atomically per chunk.  Post-conditions then
    # re-check the promises (stock verbs, allowlisted roots, the inserted symbols) before the
    # new text is written.
    if ! PATCH_FILE="$f" PATCH_STYLE="$style" PATCH_ROOTS="$roots_as_json" "$PYTHON_BIN" - <<'PY'
import json, os, pathlib, re

p = pathlib.Path(os.environ["PATCH_FILE"])
style = os.environ["PATCH_STYLE"]
roots_literal = os.environ["PATCH_ROOTS"]
roots = json.loads("[" + roots_literal + "]") if roots_literal else []
src = p.read_text(encoding="utf-8")

VERBS_AND_COMMENT = '''  // LOCAL PATCH 2026-09-16 (see docs/qwen-shell-guard-audit.md): the stock set held
  // only cat-file and rev-parse, so `git -C <other-repo> log|status|diff|show ...` was
  // denied as a "mutating Git command" although nothing is written. Every verb added
  // here is read-only in EVERY form it accepts. Verbs with a write mode behind a flag
  // (branch, tag, config, remote, worktree, stash, reflog, symbolic-ref) are
  // deliberately NOT listed - a subcommand-keyed allowlist cannot express "only with
  // --list" - and --output/--filters/--textconv remain disqualifying below.
  //
  // The stock pair is repeated FIRST because NEW replaces the whole declaration. The
  // 0.24.6 revision of this script listed only the additions, which silently DROPPED
  // cat-file and rev-parse - taking away the two verbs upstream verifies and shipping
  // a guard stricter than stock. Caught 2026-09-27 by evaluating the patched chunk
  // through its own exported guard, before the reload that would have made it live.
  // The assertion below now makes that mistake fail loudly instead of silently.
  "cat-file", "rev-parse",
  "blame", "count-objects", "describe", "diff", "for-each-ref", "grep", "log",
  "ls-files", "ls-tree", "merge-base", "name-rev", "rev-list", "shortlog", "show",
  "show-ref", "status", "verify-commit", "verify-tag", "whatchanged"
'''

# Inserted immediately before evaluateUnrecognizedRun.  Escapes are doubled for the Python
# literal; the emitted JavaScript is what the comments below describe.
INSERTED_BLOCK = '''// LOCAL PATCH 2026-10-01 (git token must name git): the stock rule treated ANY token
// whose text contains the word git as a git program (GIT_WORD_PATTERN), so an ordinary argument
// that merely NAMES a path - ".../qwen-memory-stores-under-git.md", "/tmp/probe-git.md" - turned
// an unrelated command into a "relocated Git command", and the denial then asserted a mutation
// and a repository target that did not exist. Measured 2026-10-01, same cwd, byte-identical
// files, only the filename differing: `cd ~/.qwen && markdownlint --config .markdownlint.jsonc
// memories/reference/qwen-memory-stores-under-git.md` -> "denied a mutating Git command outside
// the session working directory: /home/wayne/.qwen", while the same command naming
// /tmp/qgc/control-plain.md was allowed. A git token must now NAME git: the program word itself
// (git, /usr/bin/git) or a path component named .git - which keeps `cd <other> && cat .git/HEAD`
// refused. Matches inside plain arguments and quoted words no longer count, and that is safe
// because command-substitution bodies are still evaluated recursively on their own merits: a
// mutating git hidden in "$(...)" is refused by the body's own evaluation, not by this token
// test. The test stays fail-CLOSED on purpose - it accepts any program-shaped git token, which is
// what catches an unmodelled wrapper such as `nice -n 5 git -C <other> commit` - so a bare `git`
// word used as an argument is still refused when the working directory is outside the session
// root; that residual false positive is stock behaviour, unchanged here, and now reported honestly.
function isGitCommandPositionToken(token) {
  return executableBaseName(token) === "git" || /(?:^|[\\\\/])\\.git(?:[\\\\/]|$)/i.test(token.text);
}
__name(isGitCommandPositionToken, "isGitCommandPositionToken");
// LOCAL PATCH 2026-10-01 (allowed mutating repositories): an EXPLICIT allowlist of the repository
// roots this box may mutate from OUTSIDE the session working directory - the ~/.qwen memory
// stores, the second nested inside the first. Deliberately narrow: naming those two stores keeps
// the protection the guard exists to provide for every OTHER repository on the box, which a
// blanket "any relocated mutating git" would remove. Applied at the three OUTSIDE_TARGET gates,
// so it relaxes only WHICH repository is reachable and leaves the dynamic-relocation,
// unparseable-payload and unrecognized-program refusals intact.
var ALLOWED_MUTATING_GIT_REPOSITORY_ROOTS = new Set([__ROOTS__]);
async function isAllowedMutatingGitTarget(target) {
  const canonicalTarget = await realpathNearestExistingAsync(target);
  for (const root of ALLOWED_MUTATING_GIT_REPOSITORY_ROOTS) {
    if (isWithinRoot(canonicalTarget, await realpathNearestExistingAsync(root))) return true;
  }
  return false;
}
__name(isAllowedMutatingGitTarget, "isAllowedMutatingGitTarget");
// LOCAL PATCH 2026-10-01 (honest denial): two denials used to reuse the "mutating Git command"
// prefix for a decision that is not a git invocation at all - a run the guard does not model, and
// a requested working directory. Name what was actually matched instead of asserting a mutation.
// The wording says "names git" rather than "in command position" on purpose: the token test is
// deliberately fail-closed, so it accepts ANY program-shaped git token (which is what catches an
// unmodelled wrapper such as `nice -n 5 git -C <other> commit`), and that token can be an
// argument. Claiming command position would overstate what was matched.
function denyUnrecognizedGitToken(token, target) {
  const matched = token === void 0 ? "git" : JSON.stringify(token.text);
  const prefix = `Daemon shell guard denied a shell command: its text contains the token ${matched}, which names git, and its working directory is outside the session working directory: `;
  return { allowed: false, reason: prefix + sanitizeDenialPath(target, prefix) };
}
__name(denyUnrecognizedGitToken, "denyUnrecognizedGitToken");
var WORKDIR_OUTSIDE_DENIAL_PREFIX = "Daemon shell guard denied a shell command whose requested working directory is outside the session working directory: ";
'''
INSERTED_BLOCK = INSERTED_BLOCK.replace("__ROOTS__", roots_literal)

A1_OLD = 'if(!run.some(token=>GIT_WORD_PATTERN.test(token.text)))return void 0;'
A1_NEW = 'if(!run.some(token=>isGitCommandPositionToken(token)))return void 0;'
A2_OLD = 'async function evaluateUnrecognizedRun(run,state,basisCwd,context,relink){'
A2_NEW = INSERTED_BLOCK + A2_OLD

W1_OLD = 'if(!isWithinRoot(repositoryTarget,context.canonicalEffectiveCwd)){return denyTarget(OUTSIDE_TARGET_DENIAL_PREFIX,repositoryTarget)}'
W1_NEW = 'if(!isWithinRoot(repositoryTarget,context.canonicalEffectiveCwd)&&!await isAllowedMutatingGitTarget(repositoryTarget)){return denyTarget(OUTSIDE_TARGET_DENIAL_PREFIX,repositoryTarget)}'
W2_OLD = 'if(!isWithinRoot(canonicalDiscovered,context.canonicalEffectiveCwd)){return denyTarget(OUTSIDE_TARGET_DENIAL_PREFIX,canonicalDiscovered)}'
W2_NEW = 'if(!isWithinRoot(canonicalDiscovered,context.canonicalEffectiveCwd)&&!await isAllowedMutatingGitTarget(canonicalDiscovered)){return denyTarget(OUTSIDE_TARGET_DENIAL_PREFIX,canonicalDiscovered)}'
W3_OLD = 'const canonicalBasis=await realpathNearestExistingAsync(basisCwd);if(!isWithinRoot(canonicalBasis,context.canonicalEffectiveCwd)){return denyTarget(OUTSIDE_TARGET_DENIAL_PREFIX,canonicalBasis)}'
W3_NEW = 'const canonicalBasis=await realpathNearestExistingAsync(basisCwd);if(!isWithinRoot(canonicalBasis,context.canonicalEffectiveCwd)&&!await isAllowedMutatingGitTarget(canonicalBasis)){return denyUnrecognizedGitToken(run.find(token=>isGitCommandPositionToken(token)),canonicalBasis)}'
W4_OLD = 'if(!isWithinRoot(startDirectory,canonicalEffectiveCwd)){return denyTarget(OUTSIDE_TARGET_DENIAL_PREFIX,startDirectory)}'
W4_NEW = 'if(!isWithinRoot(startDirectory,canonicalEffectiveCwd)){return denyTarget(WORKDIR_OUTSIDE_DENIAL_PREFIX,startDirectory)}'

hunks = []
if style == "0245":
    STOCK = 'var RELOCATED_READ_ONLY_GIT_SUBCOMMANDS = /* @__PURE__ */ new Set(["cat-file", "rev-parse"]);'
    hunks.append(("read-only allowlist", STOCK, 'var RELOCATED_READ_ONLY_GIT_SUBCOMMANDS = /* @__PURE__ */ new Set([\n' + VERBS_AND_COMMENT + ']);'))
elif style == "0246":
    # 0.24.6 spelling: `var` present, no @__PURE__ annotation, no spaces after commas.
    STOCK = 'var RELOCATED_READ_ONLY_GIT_SUBCOMMANDS=new Set(["cat-file","rev-parse"]);'
    hunks.append(("read-only allowlist", STOCK, 'var RELOCATED_READ_ONLY_GIT_SUBCOMMANDS=new Set([\n' + VERBS_AND_COMMENT + ']);'))
elif style == "mangled":
    # 0.35.0 spelling: the identifier is minified, and the declaration is one comma-separated
    # `var` statement, so there is NO semicolon to replace.  Anchor on the value, keep the
    # identifier, and leave the following declarator (the disqualifying-flags set) untouched.
    matches = list(re.finditer(r'([A-Za-z_$][\w$]*)=new Set\(\["cat-file","rev-parse"\]\)', src))
    if not matches and "'log'" in src and '"cat-file"' in src:
        # Already patched by an earlier pass: the 23-verb set is there, only the marker was
        # missing and has just been stamped back.  Nothing to do for this hunk.
        matches = []
        hunks_none = True
    if matches and len(matches) != 1:
        raise SystemExit(
            f"refusing to patch: the mangled stock allowlist matched {len(matches)} times (expected exactly 1)"
        )
    if matches:
        STOCK = matches[0].group(0)
        hunks.append(("read-only allowlist", STOCK,
                      matches[0].group(1) + '=new Set([\n' + VERBS_AND_COMMENT + '])'))

# v5: a mangled chunk that already carries the 23-verb set needs no allowlist hunk at all.
# The value is ours, only the marker line was missing, and that was stamped back above.
if style == "mangled" and "'log'" in src and '"cat-file"' in src:
    hunks = [h for h in hunks if h[0] != "read-only allowlist"]

# The replacement replaces the whole declaration, so every verb the stock set carried must be
# present in it.  This is the check that would have caught the 2026-09-27 drop.
for label, _old, new in hunks:
    if label == "read-only allowlist":
        for required in ('"cat-file"', '"rev-parse"'):
            if required not in new:
                raise SystemExit(f"refusing to patch: {required} is missing from the replacement allowlist")

# The 0.35.0 chunk renamed and restructured the guard: the path helpers are minified (`v` is
# realpathNearestExistingAsync, `P` is isWithinRoot, `q` is executableBaseName), the token
# predicate is `at.test(d.text)` where `at` is still /\bgit\b/i (so the 2026-10-01 false
# positive is still live), and every OUTSIDE_TARGET gate has a single spelling.  The hunks
# below therefore carry the same three promises in the 0.35.0 spelling; `denyUnrecognizedGitToken`
# and the W4 working-directory wording have no counterpart here and are NOT ported.
M1_OLD = 'if(!e.some(d=>at.test(d.text)))return;'
M1_NEW = 'if(!e.some(d=>isGitCommandPositionToken(d)))return;'
M2_OLD = 'async function oe(e,o,t,i,r){'
M2_NEW = '''// LOCAL PATCH 2026-10-01 (git token must name git)
// LOCAL PATCH 2026-10-01 (allowed mutating repositories)
var ALLOWED_MUTATING_GIT_REPOSITORY_ROOTS = new Set([__ROOTS__]);
async function isAllowedMutatingGitTarget(target) {
  const canonicalTarget = await v(target);
  for (const root of ALLOWED_MUTATING_GIT_REPOSITORY_ROOTS) {
    if (P(canonicalTarget, await v(root))) return true;
  }
  return false;
}
function isGitCommandPositionToken(token) {
  return q(token) === "git" || /(?:^|[\\\\/])\\.git(?:[\\\\/]|$)/i.test(token.text);
}
''' + M2_OLD
M3_OLD = 'if(y=await v(y),!P(y,r.canonicalEffectiveCwd))return W(le,y)'
M3_NEW = 'if(y=await v(y),!P(y,r.canonicalEffectiveCwd)&&!await isAllowedMutatingGitTarget(y))return W(le,y)'
M4_OLD = 'if(!P(r,o.canonicalEffectiveCwd))return W(le,r)'
M4_NEW = 'if(!P(r,o.canonicalEffectiveCwd)&&!await isAllowedMutatingGitTarget(r))return W(le,r)'
M5_OLD = 'return P(a,i.canonicalEffectiveCwd)?Ee(a,i):W(le,a)'
M5_NEW = 'return P(a,i.canonicalEffectiveCwd)||await isAllowedMutatingGitTarget(a)?Ee(a,i):W(le,a)'
M2_NEW = M2_NEW.replace("__ROOTS__", roots_literal)

if style == "mangled":
    # States 2 and 3 in the 0.35.0 spelling, same pass, one window reload.
    hunks += [
        ("git-token rule: predicate at the evaluateUnrecognizedRun entry", M1_OLD, M1_NEW),
        ("git-token rule: helpers inserted before the unrecognised-run evaluator", M2_OLD, M2_NEW),
        ("mutating-repo allowlist: git-invocation repository gate", M3_OLD, M3_NEW),
        ("mutating-repo allowlist: discovered-repository gate", M4_OLD, M4_NEW),
        ("mutating-repo allowlist: unrecognized-run gate", M5_OLD, M5_NEW),
    ]
else:
    # States 2 and 3 are applied in the same pass, so one window reload covers both.
    hunks += [
        ("git-token rule: predicate at the evaluateUnrecognizedRun entry", A1_OLD, A1_NEW),
        ("git-token rule: helpers inserted before evaluateUnrecognizedRun", A2_OLD, A2_NEW),
        ("mutating-repo allowlist: git-invocation repository gate", W1_OLD, W1_NEW),
        ("mutating-repo allowlist: discovered-repository gate", W2_OLD, W2_NEW),
        ("mutating-repo allowlist: unrecognized-run gate + honest denial", W3_OLD, W3_NEW),
        ("honest denial: directory-argument working-directory gate", W4_OLD, W4_NEW),
    ]

# v5's first pass on 0.35.0 wrote the helpers WITHOUT the marker comments, so an upgrade from
# that pass must restamp them rather than insert a second copy (two identical function
# declarations is a syntax error at load time, and `node --check` would not catch a
# redeclaration in module scope only if it is a var/function pair — never risk it).
MARKER_LINES = (
    '// LOCAL PATCH 2026-10-01 (git token must name git)\n'
    '// LOCAL PATCH 2026-10-01 (allowed mutating repositories)\n'
)
M2_UNMARKED = M2_NEW.replace(MARKER_LINES, '')
preapplied = []
if style == "mangled" and M2_NEW not in src and M2_UNMARKED in src:
    src = src.replace(M2_UNMARKED, M2_NEW)
    preapplied.append('markers stamped into the inserted helpers')
MARKER_RO_LINE = "// LOCAL PATCH 2026-09-16"
if style == "mangled" and MARKER_RO_LINE not in src and '"cat-file"' in src and '"rev-parse"' in src:
    # The allowlist value is ours (it carries 23 verbs), but its marker line was lost by an
    # earlier unmarked pass.  Stamp it back before the hunks are applied, so the write is
    # idempotent and `--check` can see the state.
    import re as _re
    _m = _re.search(r'([A-Za-z_$][\w$]*)=new Set\(\["cat-file"', src)
    if _m:
        src = src.replace(_m.group(0), MARKER_RO_LINE + '\n' + _m.group(0), 1)
        preapplied.append('allowlist marker stamped')

applied = list(preapplied)
already = []
for label, old, new in hunks:
    if new in src:
        already.append(label)
        continue
    count = src.count(old)
    if count != 1:
        raise SystemExit(
            f"refusing to patch: the anchor for '{label}' occurs {count} times (expected exactly 1)"
        )
    src = src.replace(old, new)
    applied.append(label)

# Post-conditions: everything this patch promises must be present in the text about to be written.
required_symbols = [
    '"cat-file"',
    '"rev-parse"',
    "isGitCommandPositionToken",
    "isAllowedMutatingGitTarget",
    "ALLOWED_MUTATING_GIT_REPOSITORY_ROOTS",
]
if style != "mangled":
    # These two exist only in the un-minified layout; 0.35.0 has no counterpart for either.
    required_symbols += ["denyUnrecognizedGitToken", "WORKDIR_OUTSIDE_DENIAL_PREFIX"]
for symbol in required_symbols:
    if symbol not in src:
        raise SystemExit(f"refusing to patch: post-condition failed, {symbol} is absent from the result")
for root in roots:
    if json.dumps(root) not in src:
        raise SystemExit(f"refusing to patch: post-condition failed, allowlisted root {root} is absent")

for label in applied:
    print(f"  patched  {label}")
for label in already:
    print(f"  already  {label}")
print(f"  roots    mutating-git allowlist: {', '.join(roots)}")

p.write_text(src, encoding="utf-8")
PY
    then
        rm -f "$backup"
        echo "  MISMATCH $name — an anchor did not match; the chunk is UNCHANGED and the backup removed" >&2
        rc=1
        continue
    fi

    if node --check "$f"
    then
        echo "  ok       $name (syntax verified)"
    else
        echo "  BROKEN   $name — rolling back from $backup" >&2
        cp -p "$backup" "$f"
        rc=1
    fi
done

if (( rc == 0 ))
then
    echo "qwen-guard-patch: done. The patch is loaded per daemon/window, so a VS Code WINDOW RELOAD is required before it takes effect; the next companion update reverts it (re-check with --check)."
fi
exit "$rc"
# end of file
