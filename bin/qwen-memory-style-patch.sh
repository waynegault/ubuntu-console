#!/usr/bin/env bash
# qwen-memory-style-patch.sh — state the memory store's Markdown style in the Qwen CLI's
# managed auto-memory extractor prompt, after a CLI or companion update reverts it.
#
# ONE HUNK (reported separately by --check; re-applied after an update):
#
#   extractor-style (LOCAL PATCH 2026-10-02 (qwen-memory-extractor-style))
#     WHERE THE VIOLATIONS COME FROM, MEASURED 2026-10-02.  The CLI's managed auto-memory
#     extractor — a forked agent run INSIDE the CLI process, `managed-auto-memory-extractor`
#     (runForkedAgent, tools read_file/grep/glob/write_file/edit, maxTurns 5), driven by
#     EXTRACTION_AGENT_SYSTEM_PROMPT — rewrites the memory notes of `~/.qwen` unattended,
#     after user turns, with no agent-visible tool call and no transcript of its own.
#     Those stores are linted by ~/.qwen/hooks/memory-markdownlint.sh under
#     ~/.qwen/.markdownlint.jsonc, where MD049 keeps its DEFAULT ("consistent"): emphasis style
#     must agree WITHIN a file, and the store's dominant style is underscore.  So a note that
#     already uses underscores and then gains an asterisk span is flagged twice per span.  The
#     extractor's prompt says NOTHING about emphasis style: measured, the words italic / emphasis /
#     underscore / markdown / lint do not appear anywhere in it.  So the model applies its
#     own default (asterisks) and the violation is re-created every time the note is
#     rewritten.  Measured on one note — file-history 2143f15343b2dc6c@v9/@v10/@v11 of
#     spec-vv-006-spec-split-and-companion-table-2026-10-01.md — the asterisk-span count
#     rose 2 -> 4 -> 7 across successive passes: the writer re-creates the violation class
#     it is editing around, which is why a hand-fix of the text alone is reverted by the
#     next pass that touches the file.
#     FIX: insert ONE rule element into EXTRACTION_AGENT_SYSTEM_PROMPT, so the last thing
#     the extractor reads before it writes states the style.  The same element also carries
#     the second class this store's linter flags (MD032, blank lines around lists): one
#     array element costs nothing extra, and its general half ("match the store's Markdown
#     style") is what a future extractor can extend.  EXTENDED 2026-10-05 (card 59f47689)
#     to name the three further classes this store actually carries: MD041 (the single H1
#     repeats the frontmatter name value), MD022 (a blank line before AND after every
#     heading) and MD046/MD040 (code blocks fenced with a language, never indented).  Anything
#     beyond those is OWED UPSTREAM (filed 2026-10-02): the durable fix is the CLI telling
#     the extractor the store's style, or linting the files the extractor writes.
#     NOT A LINTER CHANGE: the store's markdownlint config is NOT touched by this patch.
#     A warning is answered by removing its cause, never by relaxing the rule that found it.
#
# WHY A SIBLING SCRIPT AND NOT A HUNK IN qwen-memory-index-patch.sh
#   That script's whole body — its markers, its stock anchors (MAX_INDEX_LINE_CHARS), its
#   post-conditions — is about the INDEX BUILDER.  This defect is a different mechanism with
#   a different anchor, a different file selector and different post-conditions, and the two
#   have different retirement dates: the index hunks are retired when the indexer stops
#   cutting links, this one when the CLI states a style.  Separately they can each be
#   dropped on the day upstream ships, and each keeps its own --check state.  What they
#   share is the PATTERN, and the self-heal watchdog, which is the one place a new patch
#   tool has to be announced (bin/qwen-guard-selfheal.sh).
#
# WHICH COPY MATTERS
#   Every shipped copy is patched, because which copy extracts depends on where the session
#   runs: the linuxbrew CLI, the WSL-side IDE companion (this box's live session), the
#   Windows-side IDE companion, and the npm update cache.  THE BUNDLE IS FOREIGN (the Qwen
#   CLI): the patch lives on disk only, so a CLI or companion update reverts it and --check
#   goes red again — re-run this script then, or let the existing self-heal cron do it.
#
# SAFETY
#   * Patches by EXACT string match and refuses anything it does not recognise — a future
#     bundle whose prompt shape changed is REPORTED, never patched blind; the copy is left
#     byte-identical.
#   * Per-copy all-or-nothing: the extraction prompt must be present exactly once and the
#     anchor must match exactly once, or nothing is written for that copy.
#   * The pristine backup (`.orig`) is taken before the first patch and never overwritten.
#   * Runs `node --check` afterwards and rolls the copy back from its backup if the bundle
#     stops parsing.
#   * Idempotent: a copy already carrying the marker is left alone.
#
# USAGE
#   qwen-memory-style-patch.sh          # apply (or report) for every installed copy
#   qwen-memory-style-patch.sh --check  # report only; exit 1 if any copy is unpatched
#
#   QWEN_STYLE_PATCH_CHUNK_DIRS=<dir>[:<dir>…]  # scan ONLY these chunk dirs.  The test/CI
#   affordance: CI has no CLI bundle, and a fixture run must not reach the real copies.
#
# TRACKED HERE since 2026-10-02: `install.sh` links every file in `bin/` into ~/.local/bin,
# so the stable path keeps resolving while the implementation is reviewable (and this
# patcher is re-runnable by anyone) here.
#
# AI INSTRUCTION: Increment version on significant changes.
# Module Version: 12
#   v11 (2026-12-10): clause (10) -- a topic already split into a FAMILY is extended in the child
#   that owns it, never re-created whole.  WHY: measured in ~/.qwen, a note split along its own
#   section boundaries into an index plus three children (22,982 B -> 1,884 B) was re-created
#   WHOLE about two minutes later, after the split had been committed.  Two mechanisms produced it
#   and only one is the extractor's to fix: (a) the pre-split body still sat in the extraction
#   window, so the note was re-derived from history -- repaired on the state side by resyncing
#   extract-cursor.json; (b) nothing in this payload said a split note is a POINTER, so re-deriving
#   it whole was a correct reading of the rules the extractor had.  A family split is the one case
#   where several files legitimately replace one, so the clause names it -- otherwise the next pass
#   undoes the split and the over-cap note returns.  Countable check, like clause (9): if you are
#   about to write a note whose body lists a family, or that covers material a sibling already
#   holds, emit nothing and say which child you would extend.  ACTIVATION: per-daemon; --check
#   reading applied is not evidence the writer has read it -- a window reload is owed.
#   v10 (2026-12-01): clause (9) TIGHTENED, because the v9 wording was measured to fail.  v9 said
#   "keep every section and add yours beside them", and a pass driven by the live clause text at a
#   real 24-section note returned 18 sections -- six dropped, none added -- so the clause was
#   present and did not prevent the fold.  Two changes follow from that measurement rather than
#   from taste: the instruction no longer competes with a length goal (the rewrite request in that
#   exercise asked for ~1,200 characters, and v9 gave the model nothing to prefer over compliance),
#   and it now carries a COUNTABLE self-check -- count '## ' lines before and after, and a lower
#   count means REFUSE and report rather than emit.  A rule a model can check against its own output
#   beats an adjective it can trade away.  ACTIVATION: per-daemon, as every version here; --check
#   reading applied is not evidence the writer has read it.
#   v9 (2026-11-27): clause (9) -- NEVER compacts a note it rewrote; every existing section is
#   kept and new ones are added beside them.  WHY: measured in ~/.qwen the same day, a rewrite
#   folded `memories/feedback/vacuous-gate-assertions.md` from 23 dated sections to 3 -- 492
#   lines deleted -- while the frontmatter still advertised the lost classes (a control above
#   its bar, a post-condition another path satisfies, an expected string that is a PREFIX, a
#   version probe).  Its own maintainer doctrine reads a large deletion as a fold only when the
#   recurring halves and the newest section survive; here 21 sections did not, so the note had
#   to be restored from HEAD and the new section re-added.  The budget cannot catch this on its
#   own: a folded note is SMALLER than its allowance, so every size gate stays green while the
#   content is gone.  ACTIVATION: same as every version here -- the prompt is loaded per daemon,
#   so a --check reading `applied` is not evidence the extractor has read it; a window reload is
#   owed.
#   v8 (2026-11-14): clause (8) — the frontmatter `name` is the index label and shares the
#   150-char line with its own link, so keep it under 60 characters.  WHY: the extractor kept
#   writing names of 88-89 chars, and on a 59-char reference target that leaves 89 for name +
#   separator + description, so the entry rendered at 152-153 chars and `test_note_name_cap`
#   refused it — three consecutive passes in ~/.qwen on 2026-11-14, twice on the SAME note
#   because the extractor rewrote its name after the repair.  The store-side tool
#   (tools/shorten-note-names.py) fixes a name in seconds but cannot stop the rewrite, and the
#   push hook only refuses it; the instruction is the only place that prevents it.  The bundle
#   carries no name-length rule of its own — the "1-64 characters" string in the chunk is
#   session-group naming, not the note name.  ACTIVATION: same as every version here — the
#   prompt is loaded per daemon, so a --check reading `applied` is not evidence the extractor
#   has read it; a window reload is owed.
#   v7 (2026-11-11): clause (7) — the extractor must NOT write the MEMORY.md index line itself,
#   and `index: core` is the only way to surface a note.  WHY: the CLI now BUILDS MEMORY.md from
#   the notes (memoryCoreSplit at chunk-QAEZSJL6.js, `doc.core === true`), so a hand-written
#   pointer is deleted by the next render — measured 2026-11-11, an extractor pass hand-added a
#   352-char line, four store cases went red (90 != 89, 150-char cap, non-core-in-catalog), and
#   the render then removed the line anyway: the work is thrown away either way.  The prompt
#   still carries FOUR `Step 2 — add a pointer to ... MEMORY.md` instructions (three in
#   buildManagedAutoMemoryPrompt/buildResidentAutoMemoryPrompt, one in buildTaskPrompt), and
#   this rule element sits in the extraction prompt they are read from.  The gate catches the
#   write at push time; a gate cannot stop it, so the instruction has to.  ACTIVATION: same as
#   every version here — the prompt is loaded per daemon, so a --check reading `applied` is not
#   evidence the extractor has read it.
#   v5 (2026-10-24): the injected rule gains clause (5) — NEVER begin a wrapped line with an
#   operator — after a memory note wrapped a formula so a continuation line began `+ 0 + …`,
#   which markdown reads as a list marker (MD004 on prose).  Payload v3 -> v4, and a v3 copy is
#   upgraded IN PLACE.  ACTIVATION: the extractor prompt is loaded into each daemon, so this is
#   live only after a window reload — a --check reading "applied" is not evidence it is loaded.
#   v4 (2026-10-15): embedded Python uses the shared repository-venv-first resolver.
#   v2 (2026-10-05, card 59f47689): the rule element extended to the five measured classes
#   (MD049 + MD032 as before, plus MD041 / MD022 / MD046+MD040), and the patch made
#   UPGRADE-AWARE — state is decided by the payload's own phrase, so a copy already carrying
#   the v1 element is upgraded IN PLACE instead of being skipped by its marker.
#   v3 (2026-10-08): the rule STRENGTHENED, after measuring that wording was not the problem.
#   MEASURED FIRST, so the change is aimed rather than guessed: the v2 rule IS inside the
#   EXTRACTION_AGENT_SYSTEM_PROMPT array — verified in the copy this box loads, 1134 chars
#   after the constant, exactly once — and this session's daemon STARTED 2026-10-08 09:16,
#   three days AFTER the v2 payload was written (chunk mtime 2026-10-05 09:50).  So v2 was
#   LIVE, correctly placed, and still did not hold: the extractor wrote asterisk emphasis at
#   12:04 BST with v2 in its prompt.  Misplacement and staleness are both ruled out, which
#   leaves the instruction's FORM.  v3 states the rule as a numbered, self-checked directive
#   ("read before writing and re-check before you finish") and names the one case that must
#   NOT be converted — STRONG text keeps its asterisks (**bold**) — because a rule that says
#   only "never asterisks" invites the mirror error this store ALSO flags (MD050, measured
#   2026-10-01 with two underscore strong runs).
set -euo pipefail

_BIN_PATH="$(readlink -f -- "${BASH_SOURCE[0]}")"
REPO_ROOT="$(cd "$(dirname "$_BIN_PATH")/.." && pwd)"
# shellcheck source=tools/python-runtime.sh
source "$REPO_ROOT/tools/python-runtime.sh"
PYTHON_BIN="$(_tac_python_path "$REPO_ROOT")"

MARKER="LOCAL PATCH 2026-10-02 (qwen-memory-extractor-style)"
EXTRACTOR_NAME="You are now acting as the managed memory extraction subagent"
# A copy carrying an OLDER payload is recognised by the marker; a CURRENT one by this phrase,
# which only v4 carries.  The rule text is the patch's PAYLOAD — the marker only records that
# some version of this patch ran here — so the state must be decided by content, never by the
# marker (card 59f47689: without that, an already-patched copy is skipped by its marker and the
# new clauses never land).  Each payload carries a phrase no earlier one had, so this separates
# v4 from v3/v2/v1, and the python below upgrades in place from any of them.
# The phrase that distinguishes the CURRENT payload from every earlier one. It MUST be a
# clause the newest payload alone carries: a probe pinned to an older clause that the new
# payload still contains reads every copy as "applied" and silently skips the upgrade —
# measured 2026-11-09 landing clause (6), where the v4/v5 probe "NEVER begin a wrapped line"
# is still inside v6, so all three copies reported ok and the new clause never arrived.
RULE_NEWEST_CLAUSE="A topic SPLIT INTO A FAMILY is extended in the CHILD"

check_only=0
[[ "${1:-}" == "--check" ]] && check_only=1

shopt -s nullglob
if [[ -n "${QWEN_STYLE_PATCH_CHUNK_DIRS:-}" ]]; then
    IFS=: read -r -a chunk_dirs <<<"$QWEN_STYLE_PATCH_CHUNK_DIRS"
else
    chunk_dirs=(
        # CLI on PATH (linuxbrew node_modules)
        /home/linuxbrew/.linuxbrew/lib/node_modules/@qwen-code/qwen-code/chunks
        # other global node_modules the CLI may be installed into
        "$HOME"/.local/lib/node_modules/@qwen-code/qwen-code/chunks
        "$HOME"/.npm-global/lib/node_modules/@qwen-code/qwen-code/chunks
        # WSL-side (remote) IDE companion — a WSL session runs this copy
        "$HOME"/.vscode-server/extensions/qwenlm.qwen-code-vscode-ide-companion-*/dist/qwen-cli/chunks
        # Windows-side IDE companion — a Windows-hosted session runs this copy
        /mnt/c/Users/*/.vscode/extensions/qwenlm.qwen-code-vscode-ide-companion-*/dist/qwen-cli/chunks
        # npm update cache
        "$HOME"/.qwen/updates/npm/*/versions/*/node_modules/@qwen-code/qwen-code/chunks
    )
fi

files=()
for d in "${chunk_dirs[@]}"; do
    [[ -d "$d" ]] || continue
    for f in "$d"/*.js; do
        # the extractor's system prompt is the only construct carrying this sentence
        # swallow-ok: the loop above already skipped a missing dir, so this hides only grep's own I/O error on a chunk that vanished mid-glob
        if grep -qF "$EXTRACTOR_NAME" "$f" 2>/dev/null; then
            files+=("$f")
        fi
    done
done

if (( ${#files[@]} == 0 )); then
    echo "qwen-memory-style-patch: no Qwen auto-memory extractor chunk found — nothing to do"
    exit 0
fi

rc=0
for f in "${files[@]}"; do
    name="${f/#$HOME/~}"

    state="UNKNOWN"
    if grep -qF "$RULE_NEWEST_CLAUSE" "$f"; then state="applied"
    elif grep -qF "$MARKER" "$f"; then state="superseded"
    elif grep -qF "\"Memory file format reference:\",...MEMORY_FRONTMATTER_EXAMPLE]" "$f" \
      || grep -qF "\"Memory file format reference:\"," "$f"; then state="stock"; fi

    if [[ "$state" == "applied" ]]; then
        echo "  ok       $name (extractor-style: applied)"
        continue
    fi

    if (( check_only )); then
        echo "  NEEDS    $name (extractor-style: $state)" >&2
        rc=1
        continue
    fi

    backup="$f.orig"
    if [[ ! -f "$backup" ]]; then
        cp -p "$f" "$backup"
        echo "  backup   ${backup/#$HOME/~}"
    fi

    # Exact-match, per-copy all-or-nothing: the anchor must occur exactly once, or nothing
    # is written.  Post-conditions then re-check the promises before the file is replaced.
    if ! PATCH_FILE="$f" PATCH_MARKER="$MARKER" "$PYTHON_BIN" - <<'PY'
import os
import pathlib

p = pathlib.Path(os.environ["PATCH_FILE"])
marker = os.environ["PATCH_MARKER"]
EXTRACTOR = "You are now acting as the managed memory extraction subagent"

# The v4 rule element, as a JS string literal: one line, in the prompt's own voice (the
# elements around it begin "- ").  v2 stated the style plainly and was still ignored WITH the
# payload live and correctly placed (see the v3 note in the header), so v3 was written as a
# directive that asks for a self-check.  v4 adds clause (5) for a class measured on 2026-10-24:
# a note's formula was wrapped so a continuation line began `+ 0 + ...`, which markdown reads as
# a list marker, so the lint fired on prose and the obvious "fix" would have rewritten the
# arithmetic.  The wrap is the writer's, so the instruction belongs here.
# ASCII only, like the elements it sits among.
V5_RULE_TEXT = (
    "- OUTPUT STYLE: read this before writing and re-check it before you finish. This store "
    "lints every note it holds, so: (1) EMPHASIS uses underscores ONLY, _like this_. The "
    "asterisk must NEVER delimit emphasis -- re-read every span you emit and convert "
    "*like this* to _like this_. STRONG text keeps its asterisks (**bold**); never convert "
    "those to underscores. (2) A blank line before and after every list and heading. (3) The "
    "single H1 repeats the frontmatter name value. (4) Every code block is fenced with a "
    "language tag, never indented. (5) NEVER begin a wrapped line with +, -, * or #, and never "
    "begin one with a number followed by a full stop: markdown reads a line-initial marker as a "
    "list or heading, so keep a formula or a code span on ONE line even when it is long."
)
v5_literal = '"' + V5_RULE_TEXT + '"'
rule_text = (
    "- OUTPUT STYLE: read this before writing and re-check it before you finish. This store "
    "lints every note it holds, so: (1) EMPHASIS uses underscores ONLY, _like this_. The "
    "asterisk must NEVER delimit emphasis -- re-read every span you emit and convert "
    "*like this* to _like this_. STRONG text keeps its asterisks (**bold**); never convert "
    "those to underscores. (2) A blank line before and after every list and heading. (3) The "
    "single H1 repeats the frontmatter name value. (4) Every code block is fenced with a "
    "language tag, never indented. (5) NEVER begin a wrapped line with +, -, * or #, and never "
    "begin one with a number followed by a full stop: markdown reads a line-initial marker as a "
    "list or heading, so keep a formula or a code span on ONE line even when it is long. "
    "(6) The file ENDS with "

    "EXACTLY ONE newline: no missing final newline (the linter reports MD047) and no blank "

    "line after the last paragraph. "
    "(7) NEVER adds a line to MEMORY.md: that index is BUILT from these notes, so a pointer "
    "you write is removed by the next render. To surface a note in the index, give the note "
    "the frontmatter `index: core`; without it the note is stored but not listed. "
    "(8) The frontmatter `name` is the INDEX LABEL and shares the 150-character line with its "
    "own link, so keep it under 60 characters and let it state the one fact the note records. "
    "A name too long for its line cannot be rendered: the entry overruns the cap and the note "
    "is refused at push time. Shorten the name, never the note. "
    "(9) NEVER compacts a note you rewrote. Before you write, COUNT the lines beginning '## ' "
    "in the note you read; after you write, count them again. If the count went DOWN, your "
    "output is REFUSED: do not emit it, do not shorten to fit. Emit only the sections you have "
    "new material for, keeping every existing section byte-for-byte, or emit nothing and say "
    "the note is too long. Length is NOT your goal and there is no size to reach here; a note "
    "that is over budget is REPORTED to the owner, never folded. Deleting or merging one "
    "section loses measured cases the store holds: on 2026-11-27 a rewrite cut 23 sections to "
    "3, and on 2026-12-01 a measured rewrite under a 'make it fit' instruction cut 24 to 18 "
    "with the clause present and obeyed in neither. "
    "(10) A topic SPLIT INTO A FAMILY is extended in the CHILD that owns it, never re-created "
    "whole. When a note's own sections have been moved out into sibling notes (its body lists "
    "them, or its name says it is the family index), that note is a POINTER: new material "
    "belongs in the child whose subject it is, and the index gains at most one line. Re-emitting "
    "the parent at its former size undoes a split the owner made on purpose, and the over-cap "
    "note returns. Before you write, check whether the note you are about to create already "
    "exists as a family: if it does, or if the material belongs to a sibling, write nothing and "
    "name the child you would extend."
)
rule_literal = '"' + rule_text + '"'

# v10 (clause 9 tightened) is now SUPERSEDED by v11, which appends clause (10). It MUST be listed
# below, or a live copy carrying v10 is neither "applied" (the probe names v11's family sentence)
# nor recognised as old -- so clause (10) would never arrive. Same trap as v6 on 2026-11-09.
V10_RULE_TEXT = (
    "- OUTPUT STYLE: read this before writing and re-check it before you finish. This store "
    "lints every note it holds, so: (1) EMPHASIS uses underscores ONLY, _like this_. The "
    "asterisk must NEVER delimit emphasis -- re-read every span you emit and convert "
    "*like this* to _like this_. STRONG text keeps its asterisks (**bold**); never convert "
    "those to underscores. (2) A blank line before and after every list and heading. (3) The "
    "single H1 repeats the frontmatter name value. (4) Every code block is fenced with a "
    "language tag, never indented. (5) NEVER begin a wrapped line with +, -, * or #, and never "
    "begin one with a number followed by a full stop: markdown reads a line-initial marker as a "
    "list or heading, so keep a formula or a code span on ONE line even when it is long. "
    "(6) The file ENDS with "

    "EXACTLY ONE newline: no missing final newline (the linter reports MD047) and no blank "

    "line after the last paragraph. "
    "(7) NEVER adds a line to MEMORY.md: that index is BUILT from these notes, so a pointer "
    "you write is removed by the next render. To surface a note in the index, give the note "
    "the frontmatter `index: core`; without it the note is stored but not listed. "
    "(8) The frontmatter `name` is the INDEX LABEL and shares the 150-character line with its "
    "own link, so keep it under 60 characters and let it state the one fact the note records. "
    "A name too long for its line cannot be rendered: the entry overruns the cap and the note "
    "is refused at push time. Shorten the name, never the note. "
    "(9) NEVER compacts a note you rewrote. Before you write, COUNT the lines beginning '## ' "
    "in the note you read; after you write, count them again. If the count went DOWN, your "
    "output is REFUSED: do not emit it, do not shorten to fit. Emit only the sections you have "
    "new material for, keeping every existing section byte-for-byte, or emit nothing and say "
    "the note is too long. Length is NOT your goal and there is no size to reach here; a note "
    "that is over budget is REPORTED to the owner, never folded. Deleting or merging one "
    "section loses measured cases the store holds: on 2026-11-27 a rewrite cut 23 sections to "
    "3, and on 2026-12-01 a measured rewrite under a 'make it fit' instruction cut 24 to 18 "
    "with the clause present and obeyed in neither."
)
v10_literal = '"' + V10_RULE_TEXT + '"'

# v9 (clause 9, the compacting rule) is now SUPERSEDED by v10, which tightens the same clause.
# It MUST be listed below, or a copy carrying v9 is neither "applied" (the probe names v11's
# sentence) nor recognised as old -- so the tightened clause would never arrive. That is the same
# trap recorded for v6 on 2026-11-09, and it bit v8 on 2026-11-27.
V9_RULE_TEXT = (
    "- OUTPUT STYLE: read this before writing and re-check it before you finish. This store "
    "lints every note it holds, so: (1) EMPHASIS uses underscores ONLY, _like this_. The "
    "asterisk must NEVER delimit emphasis -- re-read every span you emit and convert "
    "*like this* to _like this_. STRONG text keeps its asterisks (**bold**); never convert "
    "those to underscores. (2) A blank line before and after every list and heading. (3) The "
    "single H1 repeats the frontmatter name value. (4) Every code block is fenced with a "
    "language tag, never indented. (5) NEVER begin a wrapped line with +, -, * or #, and never "
    "begin one with a number followed by a full stop: markdown reads a line-initial marker as a "
    "list or heading, so keep a formula or a code span on ONE line even when it is long. "
    "(6) The file ENDS with "

    "EXACTLY ONE newline: no missing final newline (the linter reports MD047) and no blank "

    "line after the last paragraph. "
    "(7) NEVER adds a line to MEMORY.md: that index is BUILT from these notes, so a pointer "
    "you write is removed by the next render. To surface a note in the index, give the note "
    "the frontmatter `index: core`; without it the note is stored but not listed. "
    "(8) The frontmatter `name` is the INDEX LABEL and shares the 150-character line with its "
    "own link, so keep it under 60 characters and let it state the one fact the note records. "
    "A name too long for its line cannot be rendered: the entry overruns the cap and the note "
    "is refused at push time. Shorten the name, never the note. "
    "(9) NEVER compacts a note you rewrote: keep every section the note already has and add "
    "yours beside them. Deleting or merging an existing section loses measured cases the store "
    "already holds -- on 2026-11-27 a rewrite cut a 23-section note to 3 while its frontmatter "
    "still advertised the missing classes, and the sections had to be restored from the commit. "
    "An over-long note is REPORTED, not folded: the store budget is the owner's to re-arm."
)
v9_literal = '"' + V9_RULE_TEXT + '"'

# v8 (clause 8 only) is now SUPERSEDED by v9, so a live copy carrying it is UPGRADED IN PLACE.
# Without this literal such a copy is neither "applied" nor recognised as old, and clause (9)
# would never arrive -- the same probe trap recorded for v6 on 2026-11-09.
V8_RULE_TEXT = (
    "- OUTPUT STYLE: read this before writing and re-check it before you finish. This store "
    "lints every note it holds, so: (1) EMPHASIS uses underscores ONLY, _like this_. The "
    "asterisk must NEVER delimit emphasis -- re-read every span you emit and convert "
    "*like this* to _like this_. STRONG text keeps its asterisks (**bold**); never convert "
    "those to underscores. (2) A blank line before and after every list and heading. (3) The "
    "single H1 repeats the frontmatter name value. (4) Every code block is fenced with a "
    "language tag, never indented. (5) NEVER begin a wrapped line with +, -, * or #, and never "
    "begin one with a number followed by a full stop: markdown reads a line-initial marker as a "
    "list or heading, so keep a formula or a code span on ONE line even when it is long. "
    "(6) The file ENDS with "

    "EXACTLY ONE newline: no missing final newline (the linter reports MD047) and no blank "

    "line after the last paragraph. "
    "(7) NEVER adds a line to MEMORY.md: that index is BUILT from these notes, so a pointer "
    "you write is removed by the next render. To surface a note in the index, give the note "
    "the frontmatter `index: core`; without it the note is stored but not listed. "
    "(8) The frontmatter `name` is the INDEX LABEL and shares the 150-character line with its "
    "own link, so keep it under 60 characters and let it state the one fact the note records. "
    "A name too long for its line cannot be rendered: the entry overruns the cap and the note "
    "is refused at push time. Shorten the name, never the note."
)
v8_literal = '"' + V8_RULE_TEXT + '"'

# The two SUPERSEDED payloads, kept so an already-patched copy is UPGRADED IN PLACE rather
# than skipped: the marker records that some version of this patch ran, never which payload it
# wrote.  Inserting the new element beside an old one would leave a stale rule the extractor
# still reads, so whichever literal is found is REPLACED, and a post-condition then proves it
# did not survive.
V2_RULE_TEXT = (
    "- Match the store's Markdown style: emphasis with underscores (_like this_), never "
    "asterisks (*like this*); a blank line before and after every list and heading; the "
    "single H1 repeats the frontmatter name value; and every code block is fenced with a "
    "language tag, never indented."
)
v2_literal = '"' + V2_RULE_TEXT + '"'
# v3's payload, superseded on 2026-10-24 by clause (5).  Kept so a copy already carrying it is
# UPGRADED in place rather than skipped: the marker cannot distinguish v3 from v4.
V3_RULE_TEXT = (
    "- OUTPUT STYLE: read this before writing and re-check it before you finish. This store "
    "lints every note it holds, so: (1) EMPHASIS uses underscores ONLY, _like this_. The "
    "asterisk must NEVER delimit emphasis -- re-read every span you emit and convert "
    "*like this* to _like this_. STRONG text keeps its asterisks (**bold**); never convert "
    "those to underscores. (2) A blank line before and after every list and heading. (3) The "
    "single H1 repeats the frontmatter name value. (4) Every code block is fenced with a "
    "language tag, never indented."
)
v3_literal = '"' + V3_RULE_TEXT + '"'
V1_RULE_TEXT = (
    "- Match the store's Markdown style: emphasis with underscores (_like this_), never "
    "asterisks (*like this*), and a blank line before and after every list."
)
v1_literal = '"' + V1_RULE_TEXT + '"'
# v6 (clause 6, the final newline) is now SUPERSEDED by v7: it is the payload the three live
# copies carry, so without a v6 literal they would be refused rather than upgraded in place.
V6_RULE_TEXT = (
    "- OUTPUT STYLE: read this before writing and re-check it before you finish. This store "
    "lints every note it holds, so: (1) EMPHASIS uses underscores ONLY, _like this_. The "
    "asterisk must NEVER delimit emphasis -- re-read every span you emit and convert "
    "*like this* to _like this_. STRONG text keeps its asterisks (**bold**); never convert "
    "those to underscores. (2) A blank line before and after every list and heading. (3) The "
    "single H1 repeats the frontmatter name value. (4) Every code block is fenced with a "
    "language tag, never indented. (5) NEVER begin a wrapped line with +, -, * or #, and never "
    "begin one with a number followed by a full stop: markdown reads a line-initial marker as a "
    "list or heading, so keep a formula or a code span on ONE line even when it is long. "
    "(6) The file ENDS with "
    "EXACTLY ONE newline: no missing final newline (the linter reports MD047) and no blank "
    "line after the last paragraph."
)
v6_literal = '"' + V6_RULE_TEXT + '"'
# v7 (clause 7, the MEMORY.md pointer) is now SUPERSEDED by v8: it is the payload the live
# copies carry, so without a v7 literal they would be refused rather than upgraded in place.
V7_RULE_TEXT = (
    "- OUTPUT STYLE: read this before writing and re-check it before you finish. This store "
    "lints every note it holds, so: (1) EMPHASIS uses underscores ONLY, _like this_. The "
    "asterisk must NEVER delimit emphasis -- re-read every span you emit and convert "
    "*like this* to _like this_. STRONG text keeps its asterisks (**bold**); never convert "
    "those to underscores. (2) A blank line before and after every list and heading. (3) The "
    "single H1 repeats the frontmatter name value. (4) Every code block is fenced with a "
    "language tag, never indented. (5) NEVER begin a wrapped line with +, -, * or #, and never "
    "begin one with a number followed by a full stop: markdown reads a line-initial marker as a "
    "list or heading, so keep a formula or a code span on ONE line even when it is long. "
    "(6) The file ENDS with "
    "EXACTLY ONE newline: no missing final newline (the linter reports MD047) and no blank "
    "line after the last paragraph. "
    "(7) NEVER adds a line to MEMORY.md: that index is BUILT from these notes, so a pointer "
    "you write is removed by the next render. To surface a note in the index, give the note "
    "the frontmatter `index: core`; without it the note is stored but not listed."
)
v7_literal = '"' + V7_RULE_TEXT + '"'
SUPERSEDED = (
    v10_literal,
    v9_literal,
    v8_literal,
    v7_literal,
    v6_literal,
    v5_literal,
    v3_literal,
    v2_literal,
    v1_literal,
)

MIN_ANCHOR = '"Memory file format reference:",...MEMORY_FRONTMATTER_EXAMPLE]'
SPACED_ANCHOR = '"Memory file format reference:",\n  ...MEMORY_FRONTMATTER_EXAMPLE\n]'
# 0.35.0 spelling: the extractor prompt became an ARRAY LITERAL built by a helper, so there is no
# MEMORY_FRONTMATTER_EXAMPLE identifier any more.  The array is one of three occurrences of the
# phrase; the extractor's is the one that also carries the "If nothing durable should be saved"
# bullet, so the anchor names that bullet to make the match unique.
MANGLED_PREFIX = (
    '"- If nothing durable should be saved, make no file changes.",'
    '"",...si,...ai,...Pt,"","Memory file format reference:",...no]'
)
MANGLED_ANCHOR = '"","Memory file format reference:",...no]'

src = p.read_text(encoding="utf-8")

ANCHOR_TAIL = MANGLED_ANCHOR if MANGLED_PREFIX in src else (MIN_ANCHOR if src.count(MIN_ANCHOR) == 1 else SPACED_ANCHOR)

# Pre-conditions: the extractor prompt is present exactly once, and exactly one of the two
# anchor spellings matches exactly once.
if src.count(EXTRACTOR) != 1:
    raise SystemExit(
        f"refusing to patch: the extractor prompt sentence occurs {src.count(EXTRACTOR)} times (expected 1)"
    )
min_hits = src.count(MIN_ANCHOR)
spaced_hits = src.count(SPACED_ANCHOR)
mangled_hits = src.count(MANGLED_PREFIX)
if min_hits + spaced_hits + mangled_hits != 1:
    raise SystemExit(
        f"refusing to patch: no single anchor matched (minified={min_hits}, "
        f"pretty-printed={spaced_hits}, 0.35.0={mangled_hits})"
    )

if src.count(rule_literal) == 1:
    raise SystemExit(
        "refusing to patch: the current rule element is already present (state should read 'applied')"
    )

upgraded = False
for old_literal in SUPERSEDED:
    if src.count(old_literal) == 1:
        # UPGRADE -> current: swap the payload IN PLACE, leaving the marker and the anchor
        # exactly where the earlier version put them, so the array keeps ONE style element.
        src = src.replace(old_literal, rule_literal)
        upgraded = True
        break

if not upgraded:
    if mangled_hits == 1:
        # 0.35.0: insert the rule element immediately before the format-reference pair, keeping
        # the two-element tail intact so the join separator is unchanged.
        new = "/* %s */%s,%s" % (marker, rule_literal, MANGLED_ANCHOR)
        src = src.replace(MANGLED_ANCHOR, new)
    elif min_hits == 1:
        new = "/* %s */%s," % (marker, rule_literal) + MIN_ANCHOR
        src = src.replace(MIN_ANCHOR, new)
    else:
        new = "/* %s */\n  %s,\n  " % (marker, rule_literal) + SPACED_ANCHOR
        src = src.replace(SPACED_ANCHOR, new)

# Post-conditions: everything this patch promises must be present in the text about to be
# written, and the anchor must survive it.
if src.count(marker) != 1:
    raise SystemExit("refusing to patch: the marker is not present exactly once in the result")
if src.count(rule_literal) != 1:
    raise SystemExit("refusing to patch: the rule element is not present exactly once in the result")
for old_literal in SUPERSEDED:
    if src.count(old_literal) != 0:
        raise SystemExit(
            "refusing to patch: a superseded rule element survived — the array would carry two style rules"
        )
if src.count(EXTRACTOR) != 1:
    raise SystemExit("refusing to patch: the extractor prompt sentence did not survive the edit")
if src.count(MIN_ANCHOR) + src.count(SPACED_ANCHOR) + src.count(MANGLED_ANCHOR) != 1:
    raise SystemExit("refusing to patch: the anchor did not survive the edit")
if src.index(marker) > src.index(ANCHOR_TAIL):
    raise SystemExit("refusing to patch: the rule landed after the format reference, not before it")

p.write_text(src, encoding="utf-8")
print("  upgraded extractor-style (superseded payload -> v11)" if upgraded else "  patched  extractor-style")
PY
    then
        echo "  MISMATCH $name — an anchor did not match; the chunk is UNCHANGED (backup kept)" >&2
        rc=1
        continue
    fi

    if node --check "$f"; then
        echo "  patched  $name (syntax verified)"
    else
        echo "  BROKEN   $name — rolling back from ${backup/#$HOME/~}" >&2
        cp -p "$backup" "$f"
        rc=1
    fi
done

if (( rc == 0 )); then
    echo "qwen-memory-style-patch: done. The Qwen CLI bundle is FOREIGN — a CLI/companion update reverts this; re-run this script (or let the --check self-heal cron do it) after any update."
fi
exit "$rc"
# end of file
