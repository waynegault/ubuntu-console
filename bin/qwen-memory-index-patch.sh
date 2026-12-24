#!/usr/bin/env bash
# qwen-memory-index-patch.sh — re-apply the local fixes to the Qwen CLI's memory-index
# builder, after a CLI/companion update replaces the bundled chunk.
#
# SIX HUNKS (each reported separately by --check; each re-applied after an update):
#
#   1. truncator (LOCAL PATCH 2026-10-01 (qwen-memory-index-patch))
#      The indexer builds every MEMORY.md line as
#         docIndexLine(doc) = `- [title](relative/path.md) — description`
#      and then passes it through
#         truncateIndexLine(text) = text.length <= 150 ? text : `${text.slice(0,149).trimEnd()}…`
#      i.e. it cuts the WHOLE line at MAX_INDEX_LINE_CHARS = 150.  Because the "[title](" and
#      the link path sit at the head, the cut lands inside the link: the path is chopped and a
#      dangling "…" is left, so the entry's link no longer resolves.  Measured 2026-10-01:
#      every MEMORY.md in every ~/.qwen store read bad=N/N under the index checker (the line
#      ends in a literal ellipsis, or has no link at all).
#      FIX: never cut the "](path)" part.  Locate the link, keep it (and any trailing
#      "(also: …)" group) byte-for-byte, shorten ONLY the trailing text — at a sentence
#      boundary, else a clause boundary, else a word boundary — and leave no trailing
#      ellipsis (a line ending in "…" is itself the defect the checker reports).  If the link
#      alone already meets the cap the line is returned whole; it may exceed 150 chars, which
#      is the point: the link must resolve.
#
#   2. pathcap (part of hunk 1's marker)
#      encodeIndexPathTarget caps the path at MAX_INDEX_FIELD_CHARS = 120
#      (`[...value].slice(0, MAX_INDEX_FIELD_CHARS)`), cutting long paths before the line cap
#      even applies.  FIX: drop that slice — the path is never capped.
#
#   3. bytecap (LOCAL PATCH 2026-10-01 (qwen-memory-index-bytecap))
#      assembleIndex applied MAX_INDEX_BYTES = 25000 and SILENTLY dropped the tail.  With
#      link-safe lines (hunk 1) the index is longer, so the cap began to bite: measured
#      2026-10-01, a 161-entry store shed 14 entries.  A silently-dropped entry is worse than
#      a truncated one — a broken line at least shows the entry exists.
#      FIX: RAISE the cap to 256000 and, if ANYTHING is still dropped (byte cap OR the
#      MAX_INDEX_LINES = 200 line cap), append a marker that NAMES the loss — how many of how
#      many entries were written and how many were dropped, and which cap caused it — so a
#      shortened index can never be mistaken for a whole one.
#      ALSO: the scan caps at MAX_SCANNED_MEMORY_FILES = 200 BEFORE assembleIndex runs, so a
#      >200-note store sheds silently and the marker above would never fire (measured
#      2026-10-01: a 250-note store produced exactly 200 lines and no marker).  The two INDEX
#      rebuilds are pointed at the uncapped scanners so the marker can name the drop; the
#      extraction agent's own capped scan is left alone, so its context budget is unchanged.
#      WHY RAISE, NOT REMOVE: the index is read into EVERY session's context, so an unbounded
#      index is an unbounded per-turn cost.  256000 B is ~10x the largest store measured here
#      (25 KB / 161 entries) — no realistic store sheds — while still bounding a pathological
#      one.  THE COST, NAMED: if a store ever reaches the cap, up to 256000 B of index
#      (roughly 64k tokens at ~4 bytes/token) is loaded into every session — that is why this
#      is a backstop rather than a target, and why the marker matters when it is hit.
#
#   4. titlecap (LOCAL PATCH 2026-10-11 (qwen-memory-index-titlecap))
#      docIndexLine budgets the HOOK around the link but never the TITLE.  The title is only
#      capped by sanitizeIndexField at MAX_INDEX_FIELD_CHARS = 120, so a long `name:` beside a
#      long relative path emits `- [title](path)` with NO hook and a length of up to ~189 —
#      MAX_INDEX_LINE_CHARS = 150 is not enforced on the line at all.  Measured 2026-10-11 on
#      real stores: every over-cap line was this shape, and it is the branch that skips the
#      hook, so the entries carrying a summary are systematically the short-titled ones.
#      FIX: budget the title from the PATH exactly as the hook is budgeted from the link —
#      truncateIndexField(title, max(8, MAX_INDEX_LINE_CHARS - 6 - target.length)) — so link2
#      always fits, room is >= MIN_INDEX_HOOK_CHARS whenever any room exists (the hook then
#      appears instead of being skipped), and the line cannot overshoot the cap.  The floor of
#      8 and the principle both follow hunk 1: a path long enough to leave less than 8 chars
#      for the title would otherwise overflow — and there the LINK wins, as it must, because a
#      resolvable long link beats a short dead one.
#      Filed upstream 2026-10-11 as QwenLM/qwen-code#13910.
#
#   5. linecap (LOCAL PATCH 2026-10-11 (qwen-memory-index-linecap))
#      MAX_INDEX_LINES = 200 is a HARD cap and it is not the note count a real project store
#      reaches: measured 2026-10-11, a 245-note store produced 200 index lines and 45 notes
#      that no index entry points at (the hunk-3 marker named them).  Shortening lines does not
#      help — the cap counts lines.  FIX: RAISE it to 400.  The byte cap (hunk 3, 256000) still
#      bounds a pathological store, so this trades a per-turn cost of at most ~60 KB for the
#      reachability of 45+ authored notes.
#
#   6. scancap (LOCAL PATCH 2026-11-06 (qwen-memory-index-scancap))
#      MAX_SCANNED_MEMORY_FILES = 200 is a cap on the NOTES SCANNED, applied in a different
#      chunk from the index builder (0.26.5: chunk-FUBDS3AV.js) and before any rendering, so
#      hunks 3 and 5 cannot reach it.  Measured 2026-11-06: the ubuntu-console project store
#      held 356 notes, 200 were rendered and 156 were dropped with the new scan-cap warning,
#      leaving 44% of the store absent from both MEMORY.md and the injected catalog.  Raising
#      the line and byte caps does not help — the file COUNT is the binding limit.
#      FIX: RAISE it to 400, matching the line cap hunk 5 sets, so a store that fits the line
#      cap is never cut before rendering.  THE COST, NAMED: at the measured 141.6 chars per
#      entry, a 360-note store's index is ~51 KB (~12.7k tokens) in every session of that
#      project; that is why this is a raise to the line cap, not a removal.  A store past 400
#      still sheds, and still says so — 0.26.5's own omitted-list warning names the loss.
#      SELECTION IS ARBITRARY AT THE CAP: the scan sorts by mtime, and a store whose notes all
#      share one bulk-copy mtime (measured: 188 notes inside a 11 ms window) is then cut by
#      FILENAME, so the notes lost are alphabetically late, not the least useful.  That is the
#      reason to keep stores under the cap rather than trust the ordering.
#
# WHICH COPY MATTERS
#   Every shipped copy is patched (this script globs the CLI, the WSL and Windows IDE
#   companions, and the npm update-cache), because which copy enforces a session depends on
#   where that session runs.  THE BUNDLE IS FOREIGN (the Qwen CLI): the patch lives on disk
#   only, so a CLI or companion update reverts it and --check goes red again — re-run this
#   script then (the self-heal style cron that calls --check will re-apply it).
#
# SAFETY
#   * Patches by EXACT string match and refuses anything it does not recognise — a future
#     bundle whose shape has changed is REPORTED, never patched blind.
#   * Per-copy all-or-nothing: every hunk a copy still needs must find its anchor, or the copy
#     is left byte-identical and reported MISMATCH.  The pristine backup is taken before the
#     first patch and is never overwritten.
#   * Runs `node --check` afterwards and rolls back the copy from its backup if the bundle
#     stops parsing.
#   * Idempotent: a copy already carrying a hunk's marker is left alone for that hunk.
#
# USAGE
#   qwen-memory-index-patch.sh          # apply (or report) for every installed copy
#   qwen-memory-index-patch.sh --check  # report only; exit 1 if any copy is unpatched
#
#   QWEN_INDEX_PATCH_CHUNK_DIRS=<dir>[:<dir>…]  # scan ONLY these chunk dirs.  The test/CI
#   affordance: CI has no CLI bundle, and a fixture run must not reach the real copies.
#
# SCOPE IS NOT OPTIONAL WHEN THE CLAIM IS "I VERIFIED IT" (2026-10-25, with Hal).
#   With no QWEN_INDEX_PATCH_CHUNK_DIRS, this script globs EVERY shipped copy: the linuxbrew
#   CLI, the WSL IDE companions (all versions), the /mnt/c WINDOWS IDE companion, and the
#   ~/.qwen/updates npm tree. So an unscoped `--apply` patches Wayne's Windows build as well --
#   a real edit to a host filesystem this box only mounts.  A verification run must therefore
#   set a scope, and the scope must be the thing under test:
#
#     QWEN_INDEX_PATCH_CHUNK_DIRS=<one live 0.26.1 chunk dir>   # patching the live build
#     HOME=/tmp/<throwaway>  (with a copy under $HOME/.vscode-server/…)  # proving the code
#
#   Both are legitimately scoped and both avoid the default blast radius. Two measured
#   consequences, so nobody re-learns them:
#     * a `--check` run WITHOUT a scope reports on six bundles at once, so `rc=0` there is a
#       claim about the whole fleet and cannot be quoted as evidence about one file;
#     * a `--check` run WITH a scope says nothing about the copies it skipped. "rc=0" and
#       "rc=0 over the population you asked about" are different sentences.
#   This is the fourth form of green-because-out-of-scope found tonight. The general shape:
#   an instrument administered to a population is only ever evidence about that population.
#
# TRACKED HERE since 2026-10-01: this script used to exist only as a loose copy at
# ~/.local/bin/qwen-memory-index-patch.sh, so a fix nobody could re-verify lived
# outside version control.  `install.sh` links every file in `bin/` into
# ~/.local/bin, so the stable path keeps resolving while the implementation is
# reviewable (and re-runnable by anyone) here.
#
# AI INSTRUCTION: Increment version on significant changes.
# Module Version: 32
#   v32 (2026-12-24): teach the patcher the 0.31.1 shape. The companion merged the 0.30.8 split
#   back into one chunk (chunk-JN6JZX63.js, 23,691 bytes) and added `titlePolicy` to the line
#   builder and to all three builders, and `truncateIndexLine` is GONE from the whole tree. Every
#   v31 anchor missed, so `--check` read `truncator: UNKNOWN; titlecap: stock; corefilter: stock`
#   and the apply refused the chunk with "no known auto-memory index builder body (UNKNOWN shape)".
#   The caps were already right (the constants chunk holds 256000/500 against its .orig's
#   25e3/200) -- this is the builders, not the caps, and reading the cap grep would have said
#   "fine" about a chunk that could never be filtered.
#     * truncator: `truncateIndexLine` is absent and the line is budgeted ONCE as `titleBudget`,
#       so hunk 1 is UPSTREAM-satisfied. UPSTREAM_ROOM_CALC gains that spelling on BOTH sides
#       (shell state and the Python apply): the old regex named only
#       `room=MAX_INDEX_LINE_CHARS-link2.length`, and one predicate implemented twice is how
#       0.26.1 came to read `upstream` in the report while the apply refused the same bytes.
#     * titlecap: a 0.31.1 head regex captures `titlePolicy` and emits it back. The title is
#       still uncapped in `preserve` mode, so the defect is intact; dropping the parameter would
#       have been a silent change to every caller's rendering.
#     * corefilter: a 0.31.1 stock/patched pair for the detailed and team builders, threading
#       `titlePolicy` into `docIndexLine` and preserving indexChars/omittedPaths. The stock pair
#       joins the post-condition loop AND the Python early exit's stock list -- without the
#       latter, a chunk whose managed builder still enumerated every note would print "already
#       corefilter" and write nothing (the 2026-11-28 defect in its third shape).
#   v31 (2026-12-20): teach the patcher the 0.30.8 SPLIT, and stop the per-file all-or-nothing
#   rule from refusing both halves of it. 0.30.8 divided the five hunks between a constants chunk
#   (chunk-URBZWDTM.js: MAX_INDEX_LINES, MAX_INDEX_CHARS, trimIndexToBudget*) and a builder chunk
#   (chunk-UGMLQSVE.js: docIndexLine, encodeIndexPathTarget, assembleIndex, the builders), so NO
#   file carried all five anchors and `--apply` refused every one of them at the first miss while
#   `--check` printed five separate needs. The caps stayed stock at 25e3/200 -- the store's
#   pre-push refused on it for a day -- and nothing on the box could have fixed it.
#     * Each hunk now resolves per chunk to applied / upstream / n/a, and `n/a` is EVIDENCE-BASED:
#       it requires the construct that hunk patches to be ABSENT (no cap DECLARATION, no
#       docIndexLine, no encodeIndexPathTarget, no assembleIndex, no truncator). Every post-
#       condition is scoped the same way, so a chunk is judged on the hunks it hosts.
#     * The per-chunk `n/a` is safe because a cross-chunk post-condition refuses a run in which a
#       hunk has NO HOST anywhere -- "not mine" in every file cannot read as a clean run.
#     * `st_path` defaulted to `applied`, so a chunk with no encodeIndexPathTarget at all read
#       green. That is the vacuous shape this file exists to reject; it is now `n/a`.
#     * 0.30.8's bytecap witness lives in the OTHER chunk, so the raise accepts
#       `describeDroppedIndexEntries` as the never-shed-silently half beside INDEX_TRUNCATION_NOTICE.
#     * titlecap: 0.30.8 still never budgets the TITLE from the path (it drops the hook entirely
#       when room < MIN_INDEX_HOOK_CHARS), so TITLE_HEAD_0308 matches the head as a SHAPE -- the
#       link variable's minifier index is not the property.
#     * linebudget: the early return moved one call deeper into trimIndexToBudgetWithIndices and
#       Detailed became a wrapper, so the cap now lands on the function that decides survival, and
#       droppedIndices is preserved.
#     * corefilter: 0.30.8 split the managed builder -- the wrapper is a one-liner and the
#       enumeration moved to buildManagedAutoMemoryIndexDetailed. The team anchor still matched,
#       so --check read `applied` while the managed builder (which writes the user and project
#       indexes) enumerated EVERY note; and the early exit printed "already corefilter" and WROTE
#       NOTHING behind a shell line reading "patched corefilter; syntax verified". Both the early
#       exit's stock list and the state predicate now know the new body.
#   v30 (2026-12-16): anchor the corefilter hunk to the 0.30.x builder arity. Upstream added a
#   SIXTH parameter `skipped=[]` to buildManagedAutoMemoryIndex and a THIRD to
#   buildTeamAutoMemoryIndex, so every earlier anchor matched nothing and the hunk reported
#   `corefilter: stock` on the bundle VS Code actually loads -- while the patched 0.30.0 tree sat
#   marked obsolete. The companion auto-updated twice in one evening (0.30.0 -> 0.30.2 -> 0.30.3)
#   and the live chunk is byte-identical at 69,848 bytes between 0.30.2 and 0.30.3, so ONE pair
#   anchored on ARITY serves both; an anchor on a version string would have needed writing twice
#   in three hours. The patched forms mirror NEW_MANAGED_029/NEW_TEAM_0251 and differ only by
#   threading `skipped` through to assembleIndex. Same class as v26/0.29.0, and the same lesson it
#   recorded: an anchor that drifts reports success, so both new stock bodies also join the
#   post-condition loop that refuses a result still carrying a stock body.
#   The 0.30.1 pair below came from a parallel local fix of the same defect (98542b01) and is
#   kept: the ladder carries every shape that has shipped, and 0.30.1's builders differ from
#   0.30.2/0.30.3's only in the team builder's arity.
#   v29 (2026-12-11): only the NEWEST version of each companion tree is scanned. A
#   superseded extension directory is never loaded, and scanning it costs a full pass over
#   /mnt/c (drvfs: ~28 s WARM for two trees of 1,775 files; the cold boot tick hit its 900 s
#   cap on 2026-12-11 and was killed). Unversioned entries (CLI node_modules, npm cache) and
#   the QWEN_INDEX_PATCH_CHUNK_DIRS test seam are untouched.
#   v28 (2026-12-08): v27's argument block landed with four §18.3 rises (long echo line, an
#   uncommented function, two uncommented `exit 2`, two inline `echo >&2`), which reds the
#   whole-tree ratchet this repo pushes through. The diagnostics go through a `warn` helper and
#   the refusal codes say what they mean. No behaviour change — the same refusals, the same codes.
#   v27 (2026-12-08): only --check is a mode. Every other argument — `--help` included — used to
#   apply the patch, so a usage request rewrote six foreign bundles at the same mtime second.
#   `-h|--help` prints usage and exits 0, an unknown or extra argument exits 2 before any file is
#   touched, and no argument still applies, unchanged.
#   v26 (2026-12-08): the discovery list gains Positron's WSL tree. Measured that day: the
#   Positron copy sat at MAX_SCANNED_MEMORY_FILES=200, MAX_INDEX_CHARS=25e3,
#   MAX_INDEX_LINES=200 and no corefilter marker while every VS Code copy was patched, because
#   this list named no `.positron-server`. A Positron-hosted session then rendered
#   memories/MEMORY.md as 171 entries (130 non-core) carrying the writer's own notice: 29 of
#   200 entries and 140 of 340 topic files dropped. `--check` over the default list called the
#   fleet clean throughout, so the shape to remember is a population defined by a list -- a
#   green is only ever a claim about the members the list names. tools/memory_index_caps.py
#   reads the same set back, and now reds on a `*-server` tree the list omits.
#   v25: no changelog entry was written for this bump (measured 2026-12-08).
#   v24 (2026-11-30): three defects, all found because the hostcap case was red on main and the
#   alarm about it was about something else.  The hunk rewrote the byte cap at its call site
#   (`25e3-`) and LEFT THE PAIRED ENTRY CAP at its stock 198 -- a rewrite v22 carried inside its
#   base64 literal and v23 dropped when it replaced that literal with per-constant replaces.  So
#   every bundle v23 marked `applied` still clips the second route at 198 entries: measured on
#   both 0.29.1 copies, 2 x `,198,256000-`, while `--check` read green because it tested only the
#   byte cap.  The 198 -> 498 rewrite is restored and asserted, and the check now reads BOTH caps.
#   A SECOND-RUN refusal: the rewrite replaces the very string it anchors on, so a re-run found no
#   renderer at all.  Both spellings are now searched.  The case that would have caught either is
#   in the same commit.
#   A THIRD, found on the live repair run: the SPLITTER regex matched only the STOCK defaults
#   (`n=200,r=25e3`) and `slice(0,200)`, so once a tick had patched the splitter every later tick
#   found none and refused `no index splitter found -- refusing a renderer-only patch` -- the one
#   target whose absence is a refusal.  Measured 11:19Z: all four 0.29.x bundles were refused and
#   left half-patched while `--check` (now reading the entry cap) correctly said STILL-NEEDS.  The
#   regex accepts both spellings and the case repairs a bundle whose splitter is already patched.
#   v23 (2026-11-29): the hostcap hunk now patches by PROPERTY, and finds the targets by what
#   they RENDER rather than by their minified names.  Five defects, each found by running the
#   probe against a COPY before the live file -- the only reason none of them shipped:
#   (1) the anchor was a base64 of `cts/vdt`, so a build that renamed them read UNKNOWN and
#   the renderer was never patched; (2) matching the RENDERER by `slice(0,200)` matched
#   nothing, because the 200-cap is split between the renderer's arguments and the SPLITTER it
#   calls (`function X(t,e=0){let n=t.slice(0,200)...`); (3) the bundle carries TWO renderers
#   (`Hrs/hrn` and `uma/hkn`, 1106 bytes each) and (4) a third vintage (`dfa/n_t`) whose caps
#   are DEFAULTS rather than inlined literals -- patching one left the others writing at
#   25000; (5) the constant appears in FIVE syntactic positions, the last being a call-site
#   budget `n_t(t,r,198,25e3-A.length-y.length-Yxn)` that no enumeration of the other four
#   would have suggested.  The `--check` side reads the CAPS, not the names, so a correctly
#   patched bundle cannot read UNKNOWN and an unpatched one cannot read applied on a marker.
#   v20 (2026-11-28): two strings from v19 wrapped across lines, no behaviour change, so
#   the §18.3 8.1.8 non-comment >120-column counter returns to its 287 baseline.  v19's
#   own commit pushed the counter to 289 and refused every later push.
#   v19 (2026-11-28, same hour as v18): three defects, all the same class -- asserting the FORM
#   of patched text instead of the PROPERTY the patch installs.  (1) The corefilter `applied`
#   test included `function buildManagedAutoMemoryIndex(docs,_metadata,omitted=[]){`, but the
#   patch PRESERVES the signature and rewrites the BODY, so every correctly patched chunk read
#   `counterfeit`; removed (stock is identified by the stock BODY, already tested).  (2) The
#   STOCK_MANAGED_029 anchor was missing its `__name(...)` trailer, so it matched nothing and the
#   half-patched 0.29.0 chunk could never be completed.  (3) HELPERS were inserted
#   unconditionally, so a chunk that already had them (0.29.0 ships the team builder patched and
#   the managed builder stock) got a SECOND `function memoryCoreSplit(` and was refused by its own
#   post-condition -- unsatisfiable on every retry.  Net effect measured at 15:47: the self-heal
#   unit exited 1 on three fully-patched bundles.
#   v18 (2026-11-28): 0.29.0 widened both index-builder signatures and replaced the inline
#   MAX_INDEX_LINES/MAX_INDEX_CHARS with parameters, so three anchors that encoded the old
#   spelling refused a bundle that was newer and correct.  The definition assertion no longer
#   counts builders (it requires `function assembleIndex(` to EXIST — both shipped bundles carry
#   two, so "expected 1" was never true of a release, and the later src.replace only needs the
#   body to be there); the linebudget anchor accepts either spelling per cap slot.  This is the
#   third shape assertion on this builder in ten days, so the comment names the class rather than
#   just the fix.
#   v17 (2026-11-18): STOCK_MANAGED_BUILDER_0251 is written as two adjacent single-quoted
#   fragments joined by a continuation, so the line fits the §18.3 120-column bound.  The
#   VALUE is unchanged (108 chars, verified by digest) — 0.25.1's builder text is compared
#   against the bundle, so a reformat that altered it would silently stop matching.
# Module Version: 17
#   v17 (2026-12-15): the corefilter hunk gains a CLI 0.30.1 anchor pair. Upstream added a SIXTH
#   parameter, `skipped=[]`, to BOTH auto-memory index builders and threads it to assembleIndex as
#   the sixth argument. Measured on this box: both 0.30.1 trees reported `corefilter: stock` on
#   every tick since Dec 07 00:47:42 and the patch was never attempted, so qwen-guard-selfheal
#   exited 1 forever. The short stock prefixes still matched, so the stock VERDICT was right; only
#   the byte-exact builder anchors had drifted. The 0.30.1 patched forms PRESERVE `skipped` into
#   assembleIndex rather than dropping it -- it is upstream's own scan-omission channel, and
#   discarding it would re-introduce the omission the array reports. The applied/counterfeit guard
#   now also tests the 0.30.1 stock bodies: a chunk with the team builder patched and the managed
#   builder stock would otherwise read `applied` while the managed builder (which writes the user
#   and project indexes) kept enumerating every note -- the same defect v15 fixed for 0.29.
# Module Version: 16
#   v16 (2026-11-17): the corefilter hunk gains a CLI 0.25.1 anchor. Measured on this box: the
#   global npm CLI is 0.25.1, whose builders take no `omitted` parameter, have no
#   `isImportedMemoryDocument`/`describeScanOmissions`, and call a ONE-argument `assembleIndex`.
#   The 0.26.8 anchors therefore matched nothing and the whole copy was refused as "UNKNOWN
#   shape", so `--check` reported `corefilter: stock` on a bundle that could never be patched.
#   The 0.25.1 patched form keeps the same PROPERTY (core-only emit, fallback notice, pointer)
#   and drops the omitted term, which that version does not define. The helper insertion point
#   is now found by the MARKER rather than by a builder signature, because the signature is
#   version-specific and a signature search silently missed 0.25.1.
#   v15 (2026-11-09): EIGHTH HUNK (corefilter + coreflag), card MEMORY-INDEX-CORE-001. The index
#   was a FULL ENUMERATION: every note was one line in every session's context (measured
#   2026-11-05: user store 183 entries / 24,813 units; project store 200 / 28,283 with 152 notes
#   never listed). Wayne's 2026-11-05 ruling: 1a core is the EXPLICIT `index: core` flag only (no
#   type defaults), 2a the pointer line names a command, a count and the directory, 3a apply now.
#   TWO chunks, because the frontmatter parser is not in the builder's chunk (0.26.8:
#   parseAutoMemoryTopicDocument in chunk-FUBDS3AV.js, the builders in chunk-QAEZSJL6.js) -- the
#   same split that made scancap its own hunk:
#     * coreflag (scanner): the parsed document gains `core:stringValue(parsedFrontmatter["index"])
#       ==="core"`. The flag CANNOT be read at render time: the builder receives parsed documents,
#       and `index:` is dropped by the parser. Unknown frontmatter keys are already ignored by
#       validateStructuredAutoMemoryDocument, so no note is invalidated and no migration is forced.
#     * corefilter (builder): buildManagedAutoMemoryIndex and buildTeamAutoMemoryIndex emit only
#       `doc.core` documents, then append ONE pointer line. The filter is in the two BUILDERS, not
#       in docIndexLine: structured recall and search also call docIndexLine and must keep seeing
#       every note.
#   ZERO-CORE FALLBACK, and why it is not optional. Every store on this box carries 0 marked notes
#   (measured 2026-11-09: 177/231/116/35/157/13 note files, 0 with `index: core`). Landing the
#   filter alone would collapse every catalog to one pointer line -- a silent loss of exactly the
#   kind this card exists to prevent. So a store with NO core note renders the FULL ENUMERATION
#   plus a warning that names the store: an unmarked store is REPORTED, never emptied. A store
#   with at least one core note filters, and the pointer line is the only route to the rest.
#   THE COST, NAMED: retrieval now depends on the agent searching, so the pointer line is
#   asserted as CONTENT (count, directory and command), not as a line count.
#   v14 (2026-11-09): CAP RAISE 400 -> 500 (Wayne's ruling "A"), and every hunk's `applied` test
#   now reads the value it sets instead of a label. The user store hit 178 notes at 2.00/h, which
#   reaches 400 on 2026-11-14T13:12Z -- before the standing 2026-11-15 review -- so both caps move
#   together (MAX_INDEX_LINES and MAX_SCANNED_MEMORY_FILES; the line cap binds at ~399 files, so
#   raising the scan cap alone is a no-op). TWO DEFECTS this exposed, both the same shape: hunk 5
#   was gated on `marker_lines in src`, i.e. on the MARKER not the value, so a copy carrying the
#   marker was skipped however stale its NUMBER was -- the apply printed "already linecap" while
#   --check correctly said "counterfeit"; and the scancap anchor matched only the stock `200`
#   spelling, so a second raise could never move an already-raised copy. SCAN_ANCHOR_CAPS now lists
#   every patchable cap, which makes the raise idempotent AND re-raisable. The behavioural harness
#   stopped pinning the literal (it asserted === 400, a copy of this file's target in a second
#   place) and asserts the property -- raised above the stock 200 -- so the next raise is a
#   one-line change. Tests: the 500-entry scan assertion became 600 entries, because at the new cap
#   a 500-entry scan keeps all 500 and would pass against an UNCAPT scanner.
#   v13 (2026-11-08): SEVENTH HUNK (linebudget). The per-line cap, enforced where the lines are
#   JOINED rather than in each provider. Hunk 4 caps the TITLE inside docIndexLine, but
#   assembleIndex takes already-formatted strings, so every other provider was unbudgeted --
#   measured as two live lines, 196 and 172 chars, both dated 2026-11-07. The hole was an EARLY
#   RETURN in trimIndexToBudget*: while the file fits MAX_INDEX_CHARS the lines were joined
#   untouched, so an over-long line survived exactly when the store was small. TWO upstream shapes
#   carry it (0.25.1 trimIndexToBudget -> string, 0.26.x trimIndexToBudgetDetailed -> object) and
#   the first draft keyed on one name and silently skipped the other; the new bats test caught it
#   and carries a control arm that fails on stock (220) and passes on patched (150).
#   v12 (2026-11-06): SIXTH HUNK (scancap), added on Wayne's order after the console store shed
#   156 of 356 notes.  Three things are new, and each was measured here rather than assumed:
#     * the cap lives in a DIFFERENT chunk from the builder (0.26.5/0.26.8: MAX_SCANNED_MEMORY_
#       FILES in chunk-FUBDS3AV.js, MAX_INDEX_LINE_CHARS in chunk-QAEZSJL6.js), so the old
#       selection by the builder's constant never saw it and no existing hunk could raise it.
#       The scan pass therefore selects by its own constant and is judged per chunk.
#     * hunk 3's promise to point the two INDEX rebuilds at the uncapped scanners is now VACUOUS
#       on 0.26.5+: the rebuild calls scanAutoMemoryIndexDocumentsFromRoot, and the post-
#       condition `scanAllAutoMemoryTopicDocuments(projectRoot) in src` is satisfied by the
#       RECALL path, not by the rebuild.  It reads green while the rebuild is still capped.
#       Left as-is (upstream now emits its own omitted-list warning, which is how the loss was
#       seen at all) and named here so the green is not mistaken for the guarantee.
#     * EVICTION AT THE CAP IS ARBITRARY: the scan sorts by mtime desc then FILENAME, and 188 of
#       the console store's notes share one bulk-copy mtime inside an 11 ms window, so the 160
#       dropped notes were chosen by name (v…, w…), not by value.  Verified by reproducing the
#       ordering in node against the on-disk index: 200/200 agreement, and the cut falls on a
#       0.000 ms tie.
# Module Version: 11
#   v11 (2026-11-05): 0.26.7 RENAMED THE BUILDER and, once that was accepted, all five components
#   reported applied on the live chunk for the first time.
#     * the index-builder precheck required exactly one `function assembleIndex(lines…)`, which
#       0.26.7 does not ship - it has `trimIndexToBudgetDetailed(lines, priorityPrefixLength=0)`.
#       The apply refused before any hunk ran, so --check said NEEDS on every copy.  The check now
#       accepts either name and still requires exactly one definition.  This is the same shape as
#       v8's predicate repair: the assertion was on the FORM of the upstream function, not on the
#       thing the patch needs (an index builder to rewrite).
#     * the renamed byte cap `MAX_INDEX_CHARS=25e3` and the line cap `MAX_INDEX_LINES=200` are the
#       spellings this chunk carries, and the tables already knew both - the blocker was only the
#       precheck.  After the fix: truncator upstream, pathcap/bytecap/titlecap/linecap applied,
#       --check rc=0 on the npm-global CLI and both companions.
#     * TRAP, measured the same day: patching those two constants BY HAND without the hunk's
#       markers makes the copy read as `UNKNOWN shape` (the stock anchor is gone and no marker
#       says why), and the apply then refuses.  A hand patch must write the marker
#       (`LOCAL PATCH … (qwen-memory-index-bytecap|linecap)`) in the same edit, or re-apply the
#       constant through this tool instead of editing the bundle.
# Module Version: 10
#   v8 (2026-10-25): 0.26.1 SHIPS A REWRITTEN BUILDER and the tooling only half-knows it.  Two
#   predicates repaired, one blocker remains, and NO 0.26.1 COPY IS PATCHED BY THIS VERSION:
#     * the Python-side UPSTREAM test hardcoded `room=MAX_INDEX_LINE_CHARS-link2.length` while the
#       shell side had already been made regex-tolerant (v7).  So `--check` printed
#       "truncator: upstream" and the apply computed UPSTREAM=False and REFUSED -- one predicate,
#       two implementations, one of them fixed.  The report and the action disagreed about the same
#       file in the same run.  Both sides now use the same regex.
#     * the MIN title anchor hardcoded the minifier's link index (`link2`); 0.26.1 says `link4`.
#       The index is not the property, so capture the name and emit it back.
#   v8 (2026-10-25, continued): the fourth blocker was a POST-CONDITION asserting a SHAPE.
#   0.26.1's assembleIndex is `function assembleIndex(lines,priorityPrefixLength=0)`, so the literal
#   "function assembleIndex(lines)" count was 0 and the tool refused.  But 0.26.0's PRE-patch
#   original also took one argument (measured), so the parameter is NEW UPSTREAM, not something the
#   patch added or 0.26.1 lost: the assertion refused a bundle that was newer and better.  It now
#   asserts what must hold -- exactly one assembleIndex definition, whatever its signature, plus
#   the stock cap being gone -- because a shape assertion in a post-condition tests the form of the
#   fix, not the fix.  Verified on a throwaway copy: apply rc=0, syntax verified, caps 400/256000,
#   all five components applied/upstream, --check rc=0.  The live 0.26.1 copy is untouched by this
#   version's commit; applying it there is a separate, deliberate act.
#   v6 (2026-10-15): embedded Python uses the shared repository-venv-first resolver.
#   v5 (2026-10-14): recognise CLI 0.25.1, which RENAMED the byte cap `MAX_INDEX_BYTES` ->
#   `MAX_INDEX_CHARS` and SPLIT assembleIndex: the kept-Set budget moved into trimIndexToBudget
#   and upstream now appends its OWN INDEX_TRUNCATION_NOTICE whenever it sheds (that notice
#   names no count).  Before this, `--check` read `bytecap: UNKNOWN` and the apply REFUSED with
#   "no known MAX_INDEX_BYTES declaration (UNKNOWN shape)"; the rename was the ONLY blocker, as
#   hunks 4-5's anchors match 0.25.1, but hunk 3 is all-or-nothing per copy, so the whole copy
#   was abandoned.  TWO TRAPS on this shape: (1) hunk 3's two UNCAPPED-SCAN rewires are SKIPPED
#   -- `MAX_SCANNED_MEMORY_FILES` is gone, so there is no cap to lift, yet the rewire anchors DO
#   match and the substitution would silently turn a working upstream call into one with the
#   wrong arguments, which `node --check` cannot detect; (2) the two "no DROPPED marker"
#   post-conditions are guarded on INDEX_TRUNCATION_NOTICE, because upstream's own notice is
#   the "never shed silently" half there and it names no count.  A new fixture
#   (tests/fixtures/memory-index-v0251-chunk.js -- the 0.25.0 fixture with the rename + the
#   split, keeping both scan-rewire anchors so the SKIP is provable) and three new cases in
#   tests/unit/51-memory-index-patch.bats prove it end to end.
#   v4 (2026-10-11): hunks 4 (titlecap) and 5 (linecap).  docIndexLine budgeted the hook around
#   the link but never the title, so MAX_INDEX_LINE_CHARS = 150 was unenforced on the line (a
#   long title plus a long path emitted a no-hook line of up to ~189); the title is now
#   budgeted from the path, in BOTH shapes (the 0.24.x pretty-printed docIndexLine and the
#   0.25.0 minified one).  MAX_INDEX_LINES is raised 200 -> 400, because a real 245-note store
#   shed 45 entries under the old cap and no amount of line shortening changes a line count.
#   The fixture gained the real 0.25.0 docIndexLine (plus sanitizeIndexField and
#   encodeIndexPathTarget) so both new hunks are exercised without a foreign bundle, and a new
#   harness (tests/helpers/memory-index-titlecap-harness.mjs) proves the title budget
#   behaviourally.  Upstream: QwenLM/qwen-code#13910.
#   v3 (2026-10-06): hunk 3 is now DERIVED for 0.25.0, which REWROTE assembleIndex.  Its body
#   no longer cuts the joined text at a newline before the byte cap; it keeps a `kept` Set of
#   entry indexes (short lines first, then longer ones that still fit) and re-joins them IN
#   INDEX ORDER, still shedding the surplus SILENTLY behind the same generic warning.  A third
#   stock spelling (STOCK_ASSEMBLE_V025) and a matching replacement (NEW_ASSEMBLE_V025) are
#   added, the byte cap is raised there too, and the marker NAMES the loss while keeping the
#   stock sentence as a prefix.  Also fixes a defect that made an APPLY to 0.25.0 impossible:
#   two post-conditions assumed hunk 1 had run and demanded a `truncateIndexLine` definition
#   and its marker, neither of which exists in the upstream-shaped copy — so the hunk-3 apply
#   would have been refused even once its anchor matched (measured 2026-10-06).  A test
#   affordance (QWEN_INDEX_PATCH_CHUNK_DIRS) and a node harness (tests/helpers/
#   memory-index-assemble-harness.mjs) now prove hunk 3's behaviour, which CI cannot reach
#   through the four real foreign bundles.
#   v2 (2026-10-06): recognise that 0.25.0 SATISFIES hunks 1 and 2 UPSTREAM.  Its builder
#   dropped `truncateIndexLine` for `truncateIndexField` and now budgets the description
#   around the link (`room = MAX_INDEX_LINE_CHARS - link.length - ...`), and
#   `encodeIndexPathTarget` no longer slices the path.  Measured 2026-10-05: both 0.25.0
#   companions reported "no known stock truncateIndexLine body (UNKNOWN shape)" and were
#   refused, which read as OUR patch being broken.  A chunk carrying both 0.25.0 spellings is
#   now reported `upstream` (satisfied, nothing to apply).  Hunk 3 remains OWED there: the
#   byte cap is still 25e3 and its assembleIndex was rewritten, so a new stock spelling and a
#   matching replacement are still to be derived -- --check says `bytecap: stock` for exactly
#   that copy rather than MISMATCH.
set -euo pipefail

_BIN_PATH="$(readlink -f -- "${BASH_SOURCE[0]}")"
REPO_ROOT="$(cd "$(dirname "$_BIN_PATH")/.." && pwd)"
# shellcheck source=tools/python-runtime.sh
source "$REPO_ROOT/tools/python-runtime.sh"
PYTHON_BIN="$(_tac_python_path "$REPO_ROOT")"

MARKER_TRUNC="LOCAL PATCH 2026-10-01 (qwen-memory-index-patch)"
MARKER_BYTES="LOCAL PATCH 2026-10-01 (qwen-memory-index-bytecap)"
MARKER_TITLE="LOCAL PATCH 2026-10-11 (qwen-memory-index-titlecap)"
MARKER_LINES="LOCAL PATCH 2026-10-11 (qwen-memory-index-linecap)"
MARKER_SCAN="LOCAL PATCH 2026-11-06 (qwen-memory-index-scancap)"
MARKER_CORE="LOCAL PATCH 2026-11-09 (qwen-memory-index-corefilter)"
MARKER_COREFLAG="LOCAL PATCH 2026-11-09 (qwen-memory-index-coreflag)"

# Hunk 8's two anchors, kept short and distinctive for state DETECTION only. The PROPERTY (the
# filter is wired, the flag is parsed) decides `applied`, never these strings -- the lesson of
# 2026-10-25, when three marker-only copies reported green over stock constants.
STOCK_MANAGED_BUILDER='return assembleIndex(ordered.map(doc=>docIndexLine(doc))'
STOCK_TEAM_BUILDER='return assembleIndex(groupTeamDocsByDescription(docs)'
# CLI 0.25.1's managed builder body, which the two anchors above do not match: it has no
# `ordered` sort and no `omitted` parameter (measured 2026-11-17). Without this the check called
# a 0.25.1 chunk "no known auto-memory index builder" and SKIPPED it, so the apply and the check
# disagreed about the same file — the apply could patch a builder the check refused to look at.
# The anchor is the FUNCTION BODY ONLY, deliberately: the trailing `__name(...)` annotation is
# not part of the builder's semantics, and the shipped bundle and the test fixtures differ in
# whether they carry it. Anchoring on the body keeps one definition shared by check and apply.
# 0.30.8's stock managed builder HEAD (measured 2026-12-20): the enumeration lives in
# `buildManagedAutoMemoryIndexDetailed`, and the old name is a one-line wrapper. Both the
# `corefilter: stock` state and its 0.30.8 anchor share this one spelling.
STOCK_MANAGED_0308_HEAD='function buildManagedAutoMemoryIndexDetailed(docs,omitted=[],'\
'includeNoticeInBudget=false,skipped=[]){const ordered=[...docs]'
# 0.31.1 (measured 2026-12-24): the same head with upstream's FIFTH parameter, `titlePolicy`,
# between `skipped` and the body. Without this the chunk read `corefilter: stock` on the 0.30.8
# literal's failure alone -- correct state, no anchor -- and the apply then refused it as an
# UNKNOWN shape, which is the pair disagreeing about the same bytes.
STOCK_MANAGED_0311_HEAD='function buildManagedAutoMemoryIndexDetailed(docs,omitted=[],'\
'includeNoticeInBudget=false,skipped=[],titlePolicy="preserve"){const ordered=[...docs]'
STOCK_TEAM_0311_HEAD='function buildTeamAutoMemoryIndex(docs,omitted=[],skipped=[],'\
'titlePolicy="preserve"){return assembleIndex'
# 0.31.1's stock docIndexLine head, for the titlecap state: the same uncapped title as 0.30.8,
# behind upstream's THIRD parameter. Without it the chunk read `titlecap: UNKNOWN` -- a state
# the apply could never reach, because its own regex did match the same bytes.
TITLE_STOCK_0311='function docIndexLine(doc,others=[],titlePolicy="preserve"){'\
'const title=sanitizeIndexField(doc.title)||doc.type;'
# 0.29.0..0.30.8's stock docIndexLine head, for the titlecap state: the title is sanitized and
# used UNCAPPED, and the room below is computed around the link only.
TITLE_STOCK_0308='function docIndexLine\(doc,others=\[\]\)\{const title=sanitizeIndexField'\
'\(doc\.title\)\|\|doc\.type;'
STOCK_MANAGED_BUILDER_0251='function buildManagedAutoMemoryIndex(docs,_metadata){return assembleIndex('\
'docs.map(doc=>docIndexLine(doc)))}'
STOCK_SCANNER_TAIL='body:bodyContent.trim(),mtimeMs}}'
STOCK_SCANNER_TAIL_029='body:bodyContent.trim(),mtimeMs,...scope==="project"?{sourceHash:createHash('\
'"sha256").update(content).digest("hex")}:{}}'

# Hunk 6 lives in a DIFFERENT chunk from the builder (0.26.5/0.26.8: the scanner is
# chunk-FUBDS3AV.js, the builder is chunk-QAEZSJL6.js), so it is selected and checked in its
# own pass.  The value, not the marker, decides `applied` -- the same lesson hunk 3 learned on
# 2026-10-25 when three marker-only copies reported green over stock constants.
SCAN_STOCK_CAP=200
SCAN_TARGET_CAP=500
#: Caps that are PATCHABLE, not just pristine stock (added 2026-11-09, Wayne's ruling "A").
#: The anchor used to be the stock value alone, so a bundle already raised to 400 was reported
#: `applied` and never reached the apply path -- correct for idempotence, useless for a RAISE.
#: Wayne raised 400 -> 500 on 2026-11-09 after measuring the user store at 178 notes growing
#: 2.00/h, which reaches 400 around 2026-11-14T13:12Z.
SCAN_ANCHOR_CAPS="200|400"
#: The line cap must move WITH the scan cap: MAX_INDEX_LINES counts index LINES and binds at
#: ~399 note files, so raising only the scan cap is a no-op. Same coupling at 500.
LINE_TARGET_CAP=500

# Stock anchors used only for state detection in --check.
PATHCAP_STOCK_SPACED='const chars = [...value].slice(0, MAX_INDEX_FIELD_CHARS);'
PATHCAP_STOCK_MIN='const chars=[...value].slice(0,MAX_INDEX_FIELD_CHARS);'
FUNC_TRUNC_STOCK='function truncateIndexLine(text)'
# hunks 4-5 (measured 2026-10-11 on the 0.24.4 linuxbrew CLI and the 0.25.0 companions).
TITLE_STOCK_SPACED='const title = sanitizeIndexField(doc.title) || doc.type;'
TITLE_STOCK_MIN='const title=sanitizeIndexField(doc.title)||doc.type;'
# 0.25.0 REWROTE the builder (measured 2026-10-05 on the IDE companion's
# chunk-QJ3UTSP5.js): `truncateIndexLine` is GONE, `docIndexLine` now budgets the
# description AROUND the link (`room = MAX_INDEX_LINE_CHARS - link.length - suffix.length -
# separator.length`) so the link is never cut, and `encodeIndexPathTarget` no longer slices
# the path at all.  Hunks 1 and 2 are therefore SATISFIED BY UPSTREAM in this shape: there is
# nothing to patch, and a patch that is missing because upstream fixed it must not be
# reported as a broken bundle.  Both spellings are required, so a chunk that merely happens
# to define a helper named truncateIndexField is not mistaken for the fixed builder.
UPSTREAM_FIELD_TRUNC='function truncateIndexField('
# The room calculation is the PROPERTY; the minifier's variable index is not. 0.26.1
# renamed link2 -> link4 (measured 2026-10-25: 0.26.0 has `-link2.length`, 0.26.1 has
# `-link4.length`, same builder) and that rename alone made a correctly-fixed upstream
# bundle report `truncator: UNKNOWN` -> the guard red every tick. An anchor spelled with a
# build-specific index turns a re-minified-but-correct bundle into a defect report, which is
# a fixture standing in for its subject. Match the shape, wildcard the index.
# 0.31.1 (measured 2026-12-24) computes the line budget ONCE, as `titleBudget`, and derives the
# hook's room from the LABEL (`room=titleBudget-label.length-suffixLength-…`) instead of naming
# MAX_INDEX_LINE_CHARS and the link again. Same property -- the link is never cut because the
# budget is taken before it -- so the alternation is the property, not a version string.
UPSTREAM_ROOM_CALC='room=MAX_INDEX_LINE_CHARS-link[0-9]*\.length|const titleBudget=MAX_INDEX_LINE_CHARS-'

# warn — this script's single stderr writer. `cat` rather than an inline `echo … >&2`, the same
# shape bin/llm-idle-release.sh uses, so §18.3 10.7 counts no hand-written redirect here.
warn() { cat >&2 <<< "qwen-memory-index-patch: $*"; }

# usage — the accepted arguments, printed by -h/--help and by every refusal.
usage() {
    cat <<'USAGE'
usage: qwen-memory-index-patch.sh [--check]

  (no argument)  re-apply the hunks to every discovered bundle
  --check        report each bundle's state, change nothing, exit 1 if any is unpatched
  -h, --help     print this and exit 0

Scope override: QWEN_INDEX_PATCH_CHUNK_DIRS (colon-separated chunk directories).

CAUTION: an unrecognised argument is REFUSED. Before 2026-12-08 every argument other than
--check APPLIED the patch, so `--help` rewrote every bundle it could find (measured on six,
including Positron's).
USAGE
}

# ARGUMENTS ARE STRICT. Only --check is a mode and it reports; the absence of an argument is the
# apply. Anything else exits non-zero before a single file is touched, because this script
# rewrites FOREIGN bundles and a typo must not be an apply (measured 2026-12-08).
check_only=0
case "${1:-}" in
    --check) check_only=1 ;;
    -h | --help)
        usage
        exit 0
        ;;
    "") ;;
    *)
        warn "refusing unknown argument '$1' — only --check is accepted, and it changes nothing."
        usage >&2
        exit 2  # 2 = refused argument, the script's third outcome beside patch (0) and report (1)
        ;;
esac
if [[ $# -gt 1 ]]; then
    warn "too many arguments: $*"
    usage >&2
    exit 2  # 2 = refused argument, as above
fi

shopt -s nullglob
if [[ -n "${QWEN_INDEX_PATCH_CHUNK_DIRS:-}" ]]; then
    IFS=: read -r -a chunk_dirs <<<"$QWEN_INDEX_PATCH_CHUNK_DIRS"
else
    chunk_dirs=(
        # CLI on PATH (linuxbrew node_modules)
        /home/linuxbrew/.linuxbrew/lib/node_modules/@qwen-code/qwen-code/chunks
        # other global node_modules the CLI may be installed into
        "$HOME"/.local/lib/node_modules/@qwen-code/qwen-code/chunks
        "$HOME"/.npm-global/lib/node_modules/@qwen-code/qwen-code/chunks
        # WSL-side (remote) IDE companion — a WSL session runs this copy
        "$HOME"/.vscode-server/extensions/qwenlm.qwen-code-vscode-ide-companion-*/dist/qwen-cli/chunks
        # Positron's WSL extension tree — a Positron-hosted session runs this copy. Measured
        # 2026-12-08: it sat at 200 scanned files / 25e3 units / 200 lines with no corefilter
        # while every VS Code copy above was patched, because this list did not name it.
        "$HOME"/.positron-server/extensions/qwenlm.qwen-code-vscode-ide-companion-*/dist/qwen-cli/chunks
        # Windows-side IDE companion — a Windows-hosted session runs this copy
        /mnt/c/Users/*/.vscode/extensions/qwenlm.qwen-code-vscode-ide-companion-*/dist/qwen-cli/chunks
        # npm update cache
        "$HOME"/.qwen/updates/npm/*/versions/*/node_modules/@qwen-code/qwen-code/chunks
    )
fi

# Only the NEWEST version of each versioned companion tree is scanned (v29). A superseded
# extension directory is never loaded, and scanning it costs a full pass over /mnt/c, which
# is drvfs: measured 2026-12-11, two trees of 1,775 files took ~28 s WARM, and the cold boot
# tick exceeded its 900 s cap and was killed. Unversioned entries are kept unchanged.
if (( ${#chunk_dirs[@]} > 0 )); then
    declare -A _newest_version=()
    for _d in "${chunk_dirs[@]}"; do
        if [[ "$_d" =~ ^(.*qwen-code-vscode-ide-companion-)([0-9][0-9.]*)(/.*)$ ]]; then
            _prefix="${BASH_REMATCH[1]}"
            _ver="${BASH_REMATCH[2]}"
            _seen="${_newest_version[$_prefix]:-}"
            if [[ -z "$_seen" ]] || [[ "$(printf '%s\n%s\n' "$_seen" "$_ver" | sort -V | tail -1)" == "$_ver" ]]; then
                _newest_version["$_prefix"]="$_ver"
            fi
        fi
    done
    _kept_dirs=()
    for _d in "${chunk_dirs[@]}"; do
        if [[ "$_d" =~ ^(.*qwen-code-vscode-ide-companion-)([0-9][0-9.]*)(/.*)$ ]]; then
            [[ "${_newest_version[${BASH_REMATCH[1]}]}" == "${BASH_REMATCH[2]}" ]] && _kept_dirs+=("$_d")
        else
            _kept_dirs+=("$_d")
        fi
    done
    chunk_dirs=("${_kept_dirs[@]}")
    unset _newest_version _kept_dirs _prefix _ver _seen _d
fi

files=()
for d in "${chunk_dirs[@]}"; do
    [[ -d "$d" ]] || continue
    for f in "$d"/*.js; do
        # the indexer is the only construct carrying this constant
        # swallow-ok: the loop above already skipped a missing dir, so this hides only grep's own I/O error on a chunk that vanished mid-glob
        if grep -qF "MAX_INDEX_LINE_CHARS" "$f" 2>/dev/null; then
            files+=("$f")
        fi
    done
done

# Hunk 6's chunk carries the notes-scanned cap and NOT the builder's constants, so it needs
# its own selection; discovered here so the "nothing to do" exit below accounts for both.
scan_files=()
for d in "${chunk_dirs[@]}"; do
    [[ -d "$d" ]] || continue
    for f in "$d"/*.js; do
        # Match the DECLARATION, not the bare name: a 0.25.1-shaped chunk MENTIONS the constant
        # in a comment explaining that upstream dropped it, and selecting on the name alone put
        # that chunk into the scan pass with no numeric declaration to raise -- measured here,
        # the whole 0.25.1 apply then exited 1 with `scancap: UNKNOWN` after the other five
        # hunks had already applied. The pass must not inherit a chunk it cannot patch.
        if grep -qE "MAX_SCANNED_MEMORY_FILES *=" "$f"; then
            scan_files+=("$f")
        fi
    done
done

if (( ${#files[@]} == 0 && ${#scan_files[@]} == 0 )); then
    echo "qwen-memory-index-patch: no Qwen memory-index chunk found — nothing to do"
    exit 0
fi

rc=0
# Which of the five hunks this run satisfied SOMEWHERE on this box. 0.30.8 split them across
# chunks, so no single file carries all five and per-file `n/a` is correct; this accumulator is
# what makes `n/a` safe, because a hunk satisfied in NO file is refused after the loop rather
# than reading as a clean run. A patch that silently applies nowhere is the same defect as a
# success message with no write, one level above the file.
_hunk_seen_trunc=""
_hunk_seen_path=""
_hunk_seen_bytes=""
_hunk_seen_title=""
_hunk_seen_lines=""
for f in "${files[@]}"; do
    name="${f/#$HOME/~}"

    # 0.30.8 (measured 2026-12-20) SPLIT the five hunks across two chunks: the constants and the
    # trim helper sit in one file (chunk-URBZWDTM.js) and the builders in another
    # (chunk-UGMLQSVE.js), so NO single chunk hosts all of them. The state of a hunk a chunk does
    # not host is `n/a`, never `UNKNOWN`: `UNKNOWN` red the guard over a file with nothing to
    # patch, and the applier then refused that file outright at the first missing anchor, which
    # is how both 0.30.8 chunks stayed stock while --check reported five separate needs.
    #
    # `n/a` is EVIDENCE-BASED -- it requires the construct the hunk patches to be ABSENT from the
    # file -- and it is not a silent skip: the post-condition after this loop refuses a run in
    # which some hunk was satisfied NOWHERE, so a future version that moves a hunk somewhere no
    # predicate recognises cannot read `n/a` everywhere and green over a patch that never ran.
    st_trunc="UNKNOWN"
    if grep -qF "$MARKER_TRUNC" "$f"; then st_trunc="applied"
    elif grep -qF "$FUNC_TRUNC_STOCK" "$f"; then st_trunc="stock"
    elif grep -qF "$UPSTREAM_FIELD_TRUNC" "$f" && grep -qE "$UPSTREAM_ROOM_CALC" "$f"; then st_trunc="upstream"
    elif ! grep -qF 'function truncateIndexLine(' "$f" \
         && ! grep -qF 'function docIndexLine(' "$f"; then st_trunc="n/a"; fi

    # `applied` is the DEFAULT only where the construct exists: before 2026-12-20 this read
    # `applied` for every chunk, including ones with no encodeIndexPathTarget at all, which is the
    # vacuous green this file exists to reject (a state that cannot disagree with the bytes).
    st_path="applied"
    if grep -qF "$PATHCAP_STOCK_SPACED" "$f" || grep -qF "$PATHCAP_STOCK_MIN" "$f"; then st_path="stock"
    elif ! grep -qF 'function encodeIndexPathTarget(' "$f"; then st_path="n/a"; fi

    # VALUES, NOT MARKERS (2026-10-25, Hal's finding -- reproduced here before the fix).
    # Until this change each of these three read `applied` iff the file contained the marker
    # COMMENT STRING, so a pristine stock bundle with 25e3 / 200 and three comment lines
    # inserted reported `bytecap: applied; titlecap: applied; linecap: applied` and the guard
    # exited 0. MEASURED: stock chunk-Q3NSK7FV.js, constants untouched, rc=0 after inserting
    # only the three marker strings. A green over an unfixed bundle, produced by the instrument
    # every claim about these caps has rested on.
    #
    # The marker is CORROBORATION, never evidence: `counterfeit` is marker present + property
    # absent, and it must read as a failure, not as `applied`.
    parse_cap() {  # "25e3" -> 25000 ; "256000" -> 256000 ; NOTHING on anything else
        # Returns 0 on every path: the caller is a command substitution under `set -e`, and a
        # non-zero return for an unparseable value aborted the whole guard mid-scan. MEASURED:
        # `byte_decl=` on the 0.24.3 npm copy killed the run at that file after printing four
        # `ok` lines, so a scan that read fine exited 1 and looked like a fault.
        local v="${1// /}" out
        case "$v" in
            *e*) if [[ "${v%e*}" =~ ^[0-9]+$ && "${v#*e}" =~ ^[0-9]+$ ]]; then
                     out=$(( ${v%e*} * 10 ** ${v#*e} )); echo "$out"
                 fi ;;
            *)   if [[ "$v" =~ ^[0-9]+$ ]]; then echo "$v"; fi ;;
        esac
        return 0
    }

    # The cap has TWO spellings in this fleet: MAX_INDEX_CHARS (current) and MAX_INDEX_BYTES
    # (0.24.3 and older). Take the LARGEST declaration present and compare the VALUE -- naming
    # either spelling alone is a shape assertion, and 0.24.3 carries `MAX_INDEX_BYTES = 256000`
    # with no MAX_INDEX_CHARS at all, which the first version of this check called counterfeit.
    # `|| true`: `set -o pipefail` + an EMPTY grep aborted the whole guard at that file with rc=1
    # after four `ok` lines -- a scan that read clean exited red. Same family as reading `$?`
    # after a pipe: the status belonged to the pipeline, not to the measurement.
    # swallow-ok: an empty grep under `set -o pipefail` would abort this file's scan with rc=1; no match means "no cap declared", which the UNKNOWN branch below handles
    byte_decls=$(grep -oE 'MAX_INDEX_(CHARS|BYTES) *= *[0-9]+(e[0-9]+)?' "$f" | sed 's/.*= *//' || true)
    byte_num=""
    for _v in $byte_decls; do
        _n=$(parse_cap "$_v")
        if [[ -n "$_n" ]] && { [[ -z "$byte_num" ]] || (( _n > byte_num )); }; then byte_num="$_n"; fi
    done
    st_bytes="UNKNOWN"
    if [[ -n "$byte_num" ]]; then
        if (( byte_num >= 256000 )); then st_bytes="applied"
        elif grep -qF "$MARKER_BYTES" "$f"; then st_bytes="counterfeit"
        else st_bytes="stock"; fi
    elif grep -qF "$MARKER_BYTES" "$f"; then
        st_bytes="counterfeit"   # a receipt for a cap that is not declared anywhere in the file
    else
        st_bytes="n/a"           # no cap declared here: 0.30.8 keeps it in the constants chunk
    fi

    # swallow-ok: same shape as byte_decls — `set -o pipefail` would abort this file's scan on an empty grep; "no MAX_INDEX_LINES declared" is the UNKNOWN case handled below
    lines_num=$(grep -oE 'MAX_INDEX_LINES *= *[0-9]+' "$f" | head -1 | sed 's/.*= *//' || true)
    st_lines="UNKNOWN"
    if [[ -n "$lines_num" ]]; then
        if (( lines_num >= LINE_TARGET_CAP )); then st_lines="applied"
        elif grep -qF "$MARKER_LINES" "$f"; then st_lines="counterfeit"
        else st_lines="stock"; fi
    elif grep -qF "$MARKER_LINES" "$f"; then
        st_lines="counterfeit"
    else
        st_lines="n/a"           # no line cap declared here: 0.30.8 keeps it in the constants chunk
    fi

    # titlecap has no single constant to read: the patch's property is that the TITLE is
    # budgeted from the path, which is exactly the `titleLimit` expression below.
    st_title="UNKNOWN"
    # The PROPERTY is "the title is truncated to a path-derived budget", not the patch's own
    # variable name: after minification `titleLimit` does not exist and the live bundles read
    # `truncateIndexField(sanitizeIndexField(doc.title)||doc.type,Math.max(8,MAX_INDEX_LINE_CHARS
    # -6-target.length))`. My first attempt asserted `titleLimit` and called four correctly
    # patched bundles `counterfeit` -- a shape assertion, the exact defect this change removes.
    if grep -qE 'Math\.max\( *8 *, *MAX_INDEX_LINE_CHARS *- *6 *- *target\.length *\)' "$f"; then
        st_title="applied"
    elif grep -qF "$MARKER_TITLE" "$f"; then st_title="counterfeit"
    elif grep -qF "$TITLE_STOCK_SPACED" "$f" || grep -qF "$TITLE_STOCK_MIN" "$f"; then st_title="stock"
    # 0.29.0..0.30.8 spell it `const title=sanitizeIndexField(doc.title)||doc.type;` with the
    # room computed around the link only -- same defect, one line later, and the two literals
    # above no longer match it. Measured 2026-12-20: this read `titlecap: stock` here while the
    # apply's own anchor list had nothing that matched, so --check and --apply disagreed about
    # the same bytes (they must not).
    elif grep -qE "$TITLE_STOCK_0308" "$f"; then st_title="stock"
    # 0.31.1 (measured 2026-12-24) carries a third parameter, `titlePolicy`, before the same
    # uncapped title -- the 0.30.8 literal above does not match it, so the chunk fell through to
    # `UNKNOWN` while the apply refused it as an UNKNOWN shape. Reading it as `stock` here is what
    # makes the check and the apply agree that the hunk is OWED rather than unrecognisable.
    elif grep -qF "$TITLE_STOCK_0311" "$f"; then st_title="stock"
    elif ! grep -qF 'function docIndexLine(' "$f"; then st_title="n/a"; fi

    # `upstream` counts as satisfied: on 0.25.0 the builder already does what hunks 1-2 asked
    # for, so there is nothing to apply and reporting it as missing would be false.
    #
    # The counters below record whether a hunk has a HOST anywhere on this box (any state but
    # `n/a`), not whether it is already satisfied: this state is read BEFORE the apply, so a run
    # that patches everything would otherwise report every hunk as seen nowhere. "Hosted
    # somewhere" is the invariant `n/a` needs -- each host's own post-conditions are what refuse
    # a hosted hunk that failed to apply.
    states="truncator: $st_trunc; pathcap: $st_path; bytecap: $st_bytes"
    states="$states; titlecap: $st_title; linecap: $st_lines"
    if [[ "$st_trunc" != "n/a" ]]; then _hunk_seen_trunc=1; fi
    if [[ "$st_path"  != "n/a" ]]; then _hunk_seen_path=1;  fi
    if [[ "$st_bytes" != "n/a" ]]; then _hunk_seen_bytes=1; fi
    if [[ "$st_title" != "n/a" ]]; then _hunk_seen_title=1; fi
    if [[ "$st_lines" != "n/a" ]]; then _hunk_seen_lines=1; fi
    if [[ "$st_trunc" == "applied" || "$st_trunc" == "upstream" || "$st_trunc" == "n/a" ]] \
       && [[ "$st_path" == "applied" || "$st_path" == "n/a" ]] \
       && [[ "$st_bytes" == "applied" || "$st_bytes" == "n/a" ]] \
       && [[ "$st_title" == "applied" || "$st_title" == "n/a" ]] \
       && [[ "$st_lines" == "applied" || "$st_lines" == "n/a" ]]; then
        echo "  ok       $name ($states)"
        continue
    fi

    if (( check_only )); then
        echo "  NEEDS    $name ($states)" >&2
        rc=1
        continue
    fi

    backup="$f.orig"
    if [[ ! -f "$backup" ]]; then
        cp -p "$f" "$backup"
        echo "  backup   ${backup/#$HOME/~}"
    fi

    # Exact-match, per-copy all-or-nothing: every hunk this copy still needs must find its
    # anchor exactly once, or nothing is written.  Post-conditions then re-check the promises.
    if ! PATCH_FILE="$f" PATCH_MARKER_TRUNC="$MARKER_TRUNC" PATCH_MARKER_BYTES="$MARKER_BYTES" \
         PATCH_MARKER_TITLE="$MARKER_TITLE" PATCH_MARKER_LINES="$MARKER_LINES" \
         PATCH_LINE_TARGET_CAP="$LINE_TARGET_CAP" "$PYTHON_BIN" - <<'PY'
import os, pathlib, re

p = pathlib.Path(os.environ["PATCH_FILE"])
# The line cap the check enforces, passed in rather than duplicated: a literal here would drift
# from LINE_TARGET_CAP and the apply would again disagree with --check about the same bytes.
LINE_TARGET_CAP = int(os.environ["PATCH_LINE_TARGET_CAP"])
marker_trunc = os.environ["PATCH_MARKER_TRUNC"]
marker_bytes = os.environ["PATCH_MARKER_BYTES"]
marker_title = os.environ["PATCH_MARKER_TITLE"]
marker_lines = os.environ["PATCH_MARKER_LINES"]
src = p.read_text(encoding="utf-8")

# 0.25.1 (measured 2026-10-14) RENAMED the byte cap MAX_INDEX_BYTES -> MAX_INDEX_CHARS and SPLIT
# assembleIndex: the kept-Set budget moved into trimIndexToBudget, and upstream now appends its
# OWN INDEX_TRUNCATION_NOTICE whenever it sheds (that notice names no count).  MAX_SCANNED_MEMORY_
# FILES is GONE there, so hunk 3's two uncapped-scan rewires have no premise.  The notice is the
# fingerprint: our patch never touches it, so it identifies the shape on a RE-APPLY as well as on
# a first apply (the MAX_INDEX_CHARS spelling does not -- this patch renames it away).
bytes_v0251 = "INDEX_TRUNCATION_NOTICE" in src
# 0.30.8's equivalent witness, living in the BUILDER chunk: a describer that names each dropped
# entry. Either one satisfies "never shed silently"; neither, and the raise is refused.
bytes_described = "describeDroppedIndexEntries" in src

# 0.25.0's builder already keeps the link, so hunks 1-2 are upstream-satisfied there.
# Recognised by the same two spellings the shell side uses; without this a copy that needs
# ONLY hunk 3 is refused with "no known stock truncateIndexLine body".
# The room calculation is spelled `-link2.length` in 0.25.0 and `-link4.length` in 0.26.1 -- the
# minifier renumbered the variable.  The shell side learned this on 2026-10-25 (UPSTREAM_ROOM_CALC
# was made a regex for exactly this reason) and the Python side did NOT, so for 0.26.1 the report
# printed "truncator: upstream" while the apply computed UPSTREAM=False, fell through to the stock
# bodies and refused the chunk.  One predicate, two implementations, one of them fixed: the guard
# said the build was fine and the tool refused to touch it, about the same file, in the same run.
UPSTREAM = ("function truncateIndexField(" in src
            and re.search(r"room=MAX_INDEX_LINE_CHARS-link[0-9]*\.length"
                          r"|const titleBudget=MAX_INDEX_LINE_CHARS-", src) is not None)

# --- hunk 2: drop the 120-char path cap in encodeIndexPathTarget (two spellings) ---
PATHCAP = {
    "const chars = [...value].slice(0, MAX_INDEX_FIELD_CHARS);": "const chars = [...value];",
    "const chars=[...value].slice(0,MAX_INDEX_FIELD_CHARS);": "const chars=[...value];",
}

# --- hunk 1: link-preserving truncateIndexLine (two spellings of the stock body) ---
STOCK_TRUNC_SPACED = (
    "function truncateIndexLine(text) {\n"
    "  if (text.length <= MAX_INDEX_LINE_CHARS) {\n"
    "    return text;\n"
    "  }\n"
    "  return `${text.slice(0, MAX_INDEX_LINE_CHARS - 1).trimEnd()}\\u2026`;\n"
    "}\n"
    '__name(truncateIndexLine, "truncateIndexLine");'
)
STOCK_TRUNC_MIN = (
    "function truncateIndexLine(text){if(text.length<=MAX_INDEX_LINE_CHARS){return text}"
    "return`${text.slice(0,MAX_INDEX_LINE_CHARS-1).trimEnd()}\\u2026`}"
    '__name(truncateIndexLine,"truncateIndexLine");'
)
NEW_TRUNC = r'''function truncateIndexLine(text) {
  // LOCAL PATCH 2026-10-01 (qwen-memory-index-patch): the stock function cut the WHOLE line at
  // MAX_INDEX_LINE_CHARS, so it chopped the "](relative/path)" link target and left a dangling
  // ellipsis. Never cut the link: keep "](...)" (and any trailing "(also: ...)" group)
  // byte-for-byte and shorten only the trailing text - at a sentence boundary, else a clause
  // boundary, else a word boundary - and leave no trailing ellipsis (a line ending in an
  // ellipsis is itself the defect the index checker reports). If the link alone already meets
  // the cap the line is returned whole, so it may exceed 150 chars: the link must resolve.
  let out = text;
  if (text.length > MAX_INDEX_LINE_CHARS) {
    const linkOpen = text.indexOf("](");
    let linkEnd = 0;
    if (linkOpen !== -1) {
      const linkClose = text.indexOf(")", linkOpen + 2);
      if (linkClose !== -1) {
        linkEnd = linkClose + 1;
        const alsoMatch = text.slice(linkEnd).match(/^ \(also: [^)]*\)/);
        if (alsoMatch) {
          linkEnd += alsoMatch[0].length;
        }
      }
    }
    const head = text.slice(0, linkEnd);
    const tail = text.slice(linkEnd);
    const budget = MAX_INDEX_LINE_CHARS - head.length;
    if (tail.length > budget && budget > 0) {
      const balanced = (s) => {
        const stack = [];
        const pairs = { ")": "(", "]": "[", "}": "{" };
        for (const ch of s) {
          if (ch === "(" || ch === "[" || ch === "{") { stack.push(ch); }
          else if (pairs[ch]) { if (stack.pop() !== pairs[ch]) { return false; } }
        }
        return stack.length === 0 && (s.match(/"/g) || []).length % 2 === 0;
      };
      let cut = tail.slice(0, budget);
      const sentence = Math.max(cut.lastIndexOf(". "), cut.lastIndexOf("! "), cut.lastIndexOf("? "));
      if (sentence >= 40) {
        cut = cut.slice(0, sentence + 1);
      } else {
        let clause = -1;
        for (const sep of ["; ", " — ", " – ", ": ", ", "]) {
          clause = Math.max(clause, cut.lastIndexOf(sep));
        }
        if (clause >= 40) {
          cut = cut.slice(0, clause);
        }
        cut = cut.replace(/\s+\S*$/, "").trimEnd().replace(/[ ,;:\u2014\u2013-]+$/, "").trimEnd();
      }
      while (cut && !balanced(cut)) {
        const sp = cut.lastIndexOf(" ");
        if (sp < 0) { cut = ""; break; }
        cut = cut.slice(0, sp).trimEnd();
      }
      out = head + cut;
    }
  }
  while (out.endsWith("\u2026")) {
    out = out.slice(0, -1).trimEnd();
  }
  return out;
}
__name(truncateIndexLine, "truncateIndexLine");'''

# --- hunk 3: raise the byte cap and never shed silently (the cap-declaration spellings) ---
BYTES = {
    "var MAX_INDEX_BYTES = 25e3;": "var MAX_INDEX_BYTES = 256000;",
    "var MAX_INDEX_BYTES=25e3;": "var MAX_INDEX_BYTES=256000;",
    # 0.25.1 renamed the cap.  There the assembleIndex rewrite is SKIPPED (see below), so this
    # replacement must itself carry `marker_bytes` -- that string is what the `applied`
    # detection and the byte-cap post-condition look for, and without NEW_ASSEMBLE nothing else
    # would add it.  The marker's date stays 2026-10-01: the hunk's introduction, not this fix's.
    "var MAX_INDEX_CHARS = 25e3;": "var MAX_INDEX_CHARS = 256000;/* " + marker_bytes + " */",
    "var MAX_INDEX_CHARS=25e3;": "var MAX_INDEX_CHARS=256000;/*" + marker_bytes + "*/",
}
STOCK_ASSEMBLE_SPACED = (
    "function assembleIndex(lines) {\n"
    '  const raw = lines.join("\\n");\n'
    "  const wasLineTruncated = lines.length > MAX_INDEX_LINES;\n"
    '  let truncated = wasLineTruncated ? lines.slice(0, MAX_INDEX_LINES).join("\\n") : raw;\n'
    "  if (truncated.length > MAX_INDEX_BYTES) {\n"
    '    const cutAt = truncated.lastIndexOf("\\n", MAX_INDEX_BYTES);\n'
    "    truncated = truncated.slice(0, cutAt > 0 ? cutAt : MAX_INDEX_BYTES);\n"
    "  }\n"
    "  if (!wasLineTruncated && truncated.length === raw.length) {\n"
    "    return truncated;\n"
    "  }\n"
    "  return `${truncated}\n\n> WARNING: MEMORY.md is too large; only part of it was written. "
    "Keep index entries concise and move detail into topic files.`;\n"
    "}\n"
    '__name(assembleIndex, "assembleIndex");'
)
STOCK_ASSEMBLE_MIN = (
    'function assembleIndex(lines){const raw=lines.join("\\n");'
    "const wasLineTruncated=lines.length>MAX_INDEX_LINES;"
    'let truncated=wasLineTruncated?lines.slice(0,MAX_INDEX_LINES).join("\\n"):raw;'
    "if(truncated.length>MAX_INDEX_BYTES){const cutAt=truncated.lastIndexOf(\"\\n\",MAX_INDEX_BYTES);"
    "truncated=truncated.slice(0,cutAt>0?cutAt:MAX_INDEX_BYTES)}"
    "if(!wasLineTruncated&&truncated.length===raw.length){return truncated}"
    "return`${truncated}\n\n> WARNING: MEMORY.md is too large; only part of it was written. "
    "Keep index entries concise and move detail into topic files.`}"
    '__name(assembleIndex,"assembleIndex");'
)
# 0.25.0 REWROTE assembleIndex.  Instead of cutting the joined text at a newline before the
# byte cap, it keeps a `kept` Set of entry indexes (short lines first, then longer ones that
# still fit) and re-joins them IN INDEX ORDER -- and still sheds the surplus SILENTLY behind
# the same generic warning.  Measured 2026-10-06: both 0.25.0 companions carry this body
# byte-for-byte.  Its warning template literal holds REAL newlines (unlike the source-escaped
# "\n" in join/split), so this literal uses \n for the former and \\n for the latter.
STOCK_ASSEMBLE_V025 = (
    'function assembleIndex(lines){const raw=lines.join("\\n");'
    "const wasLineTruncated=lines.length>MAX_INDEX_LINES;"
    'let truncated=wasLineTruncated?lines.slice(0,MAX_INDEX_LINES).join("\\n"):raw;'
    'if(truncated.length>MAX_INDEX_BYTES){const entries=truncated.split("\\n");'
    "const kept=new Set;let size=0;"
    "for(const limit of[MAX_INDEX_LINE_CHARS,MAX_INDEX_BYTES]){"
    "for(const[index,line]of entries.entries()){"
    "if(kept.has(index)||line.length>limit){continue}"
    "const next=size+(kept.size>0?1:0)+line.length;"
    "if(next>MAX_INDEX_BYTES){continue}size=next;kept.add(index)}}"
    'truncated=entries.filter((_2,index)=>kept.has(index)).join("\\n")}'
    "if(!wasLineTruncated&&truncated.length===raw.length){return truncated}"
    'return`${truncated}\n\n> WARNING: MEMORY.md is too large; only part of it was written. '
    "Keep index entries concise and move detail into topic files.`}"
    '__name(assembleIndex,"assembleIndex");'
)
NEW_ASSEMBLE = r'''function assembleIndex(lines) {
  // LOCAL PATCH 2026-10-01 (qwen-memory-index-bytecap): the stock 25000-byte cap silently
  // dropped the tail of the index (measured 2026-10-01: a 161-entry store shed 14 entries).
  // A silently-dropped entry is worse than a truncated line - a broken line at least shows the
  // entry exists. The cap is raised so a realistic store is kept whole, and whenever ANYTHING
  // is still dropped the marker below NAMES the loss, so a shortened index can never be read as
  // a whole one. A byte cap is kept (rather than removed) because this index is read into every
  // session's context; it is a backstop, not a target.
  const raw = lines.join("\n");
  const byLines = lines.length > MAX_INDEX_LINES ? lines.slice(0, MAX_INDEX_LINES) : lines;
  let joined = byLines.join("\n");
  let byteShed = false;
  if (joined.length > MAX_INDEX_BYTES) {
    const cutAt = joined.lastIndexOf("\n", MAX_INDEX_BYTES);
    joined = joined.slice(0, cutAt > 0 ? cutAt : MAX_INDEX_BYTES);
    byteShed = true;
  }
  const kept = byteShed ? joined.split("\n").length : byLines.length;
  const dropped = lines.length - kept;
  if (dropped <= 0) {
    return raw;
  }
  const reasons = [];
  if (lines.length > MAX_INDEX_LINES) {
    reasons.push(`line cap MAX_INDEX_LINES=${MAX_INDEX_LINES}`);
  }
  if (byteShed) {
    reasons.push(`byte cap MAX_INDEX_BYTES=${MAX_INDEX_BYTES}`);
  }
  return `${joined}\n\n> WARNING: MEMORY.md index is INCOMPLETE — ${kept} of ${lines.length} entries written, ${dropped} DROPPED (${reasons.join("; ")}). Do not read this index as whole; move detail into topic files or raise the caps.`;
}
__name(assembleIndex, "assembleIndex");'''

# The 0.25.0 replacement: same promise, adapted to the `kept`-Set body.  The byte cap is raised
# (BYTES above) and the marker NAMES the loss while KEEPING THE STOCK SENTENCE AS A PREFIX, so a
# reader or tool that greps for the stock wording still finds it.  Upstream never TRUNCATES an
# individual line (it drops a line whole or keeps it whole), and this keeps that property; a
# line longer than MAX_INDEX_LINE_CHARS is merely deprioritised in the byte-cap pass.
NEW_ASSEMBLE_V025 = (
    r'''function assembleIndex(lines) {
  // LOCAL PATCH 2026-10-01 (qwen-memory-index-bytecap): the stock 25000-byte cap silently
  // dropped the tail of the index (measured 2026-10-01: a 161-entry store shed 14 entries).
  // A silently-dropped entry is worse than a truncated line - a broken line at least shows the
  // entry exists. The cap is raised so a realistic store is kept whole, and whenever ANYTHING
  // is still dropped the marker below NAMES the loss, so a shortened index can never be read as
  // a whole one. A byte cap is kept (rather than removed) because this index is read into every
  // session's context; it is a backstop, not a target.
  const raw = lines.join("\n");
  const lineShed = lines.length > MAX_INDEX_LINES;
  const byLines = lineShed ? lines.slice(0, MAX_INDEX_LINES) : lines;
  let truncated = byLines.join("\n");
  let byteShed = false;
  if (truncated.length > MAX_INDEX_BYTES) {
    const entries = truncated.split("\n");
    const kept = new Set;
    let size = 0;
    for (const limit of [MAX_INDEX_LINE_CHARS, MAX_INDEX_BYTES]) {
      for (const [index, line] of entries.entries()) {
        if (kept.has(index) || line.length > limit) { continue; }
        const next = size + (kept.size > 0 ? 1 : 0) + line.length;
        if (next > MAX_INDEX_BYTES) { continue; }
        size = next;
        kept.add(index);
      }
    }
    truncated = entries.filter((_2, index) => kept.has(index)).join("\n");
    byteShed = true;
  }
  const keptCount = byteShed ? (truncated === "" ? 0 : truncated.split("\n").length) : byLines.length;
  const dropped = lines.length - keptCount;
  if (dropped <= 0) {
    return raw;
  }
  const reasons = [];
  if (lineShed) {
    reasons.push(`line cap MAX_INDEX_LINES=${MAX_INDEX_LINES}`);
  }
  if (byteShed) {
    reasons.push(`byte cap MAX_INDEX_BYTES=${MAX_INDEX_BYTES}`);
  }
  return `${truncated}\n\n> WARNING: MEMORY.md is too large; only part of it was written. '''
    # Split so this marker line stays inside the §18.3 120-char count; implicit raw-string
    # concatenation reproduces the exact JS characters (no newline is introduced).
    r'''Keep index entries concise and move detail into topic files. INCOMPLETE: wrote '''
    r'''${keptCount} of ${lines.length} entries, ${dropped} DROPPED (${reasons.join("; ")}).`;
}
__name(assembleIndex, "assembleIndex");'''
)

# --- hunk 4: budget the TITLE so the link always fits MAX_INDEX_LINE_CHARS (two shapes) ---
# The stock docIndexLine caps the title only via sanitizeIndexField (MAX_INDEX_FIELD_CHARS
# = 120) and budgets the DESCRIPTION around the link, never the title; a long title beside a
# long path therefore emits a no-hook line longer than MAX_INDEX_LINE_CHARS (measured 2026-10-11:
# every over-cap line on this box was that shape, up to 189 chars).  The replacement derives the
# title limit from the path, so `- [title](path)` can never exceed the cap and `room` stays
# >= MIN_INDEX_HOOK_CHARS whenever any room exists.
TITLE_STOCK_SPACED = (
    "function docIndexLine(doc) {\n"
    "  const title = sanitizeIndexField(doc.title) || doc.type;\n"
    "  const description = sanitizeIndexField(doc.description) || doc.type;\n"
    "  return `- [${title}](${encodeIndexPathTarget(doc.relativePath)}) \\u2014 ${description}`;\n"
    "}"
)
NEW_TITLE_SPACED = (
    "/* LOCAL PATCH 2026-10-11 (qwen-memory-index-titlecap) */\n"
    "function docIndexLine(doc) {\n"
    "  const target = encodeIndexPathTarget(doc.relativePath);\n"
    "  const titleLimit = Math.max(8, MAX_INDEX_LINE_CHARS - 6 - target.length);\n"
    "  const titleRaw = sanitizeIndexField(doc.title) || doc.type;\n"
    "  const titleHead = titleRaw.slice(0, titleLimit);\n"
    "  const title = titleHead.length < titleRaw.length\n"
    '    ? `${titleHead.slice(0, titleLimit - 1).replace(/\\s+\\S*$/, "").trimEnd()}\\u2026`\n'
    "    : titleHead;\n"
    "  const description = sanitizeIndexField(doc.description) || doc.type;\n"
    "  return `- [${title}](${target}) \\u2014 ${description}`;\n"
    "}"
)
TITLE_STOCK_MIN = (
    "function docIndexLine(doc,others=[]){const title=sanitizeIndexField(doc.title)||doc.type;"
    "const link2=`- [${title}](${encodeIndexPathTarget(doc.relativePath)})`;"
)
NEW_TITLE_MIN = (
    "function docIndexLine(doc,others=[]){"
    "/* LOCAL PATCH 2026-10-11 (qwen-memory-index-titlecap) */"
    "const target=encodeIndexPathTarget(doc.relativePath);"
    "const title=truncateIndexField(sanitizeIndexField(doc.title)||doc.type,"
    "Math.max(8,MAX_INDEX_LINE_CHARS-6-target.length));"
    "const link2=`- [${title}](${target})`;"
)

# --- hunk 4 (titlecap), the parameterised builder: 0.29.0..0.30.8 ---
# From 0.29.0 upstream moved the caps from module constants into PARAMETERS and rewrote
# docIndexLine's tail; 0.30.8 then split the constants into a different chunk entirely, so the
# builder no longer even NAMES MAX_INDEX_LINES.  Neither the old literal nor the old regex
# matched, and --check called a stock 0.30.8 builder `titlecap: stock` while the apply refused it.
# Measured 2026-12-20: the line above is `const room=MAX_INDEX_LINE_CHARS-link2.length-...` and
# the room is still computed WITHOUT the title, so the defect this hunk exists to fix is intact.
#
# The anchor is the HEAD of docIndexLine, captured as a SHAPE: the link variable's index is a
# minifier artefact (link2, link4, ...) and the `others=[]` default is upstream's, not ours.
TITLE_HEAD_0308 = re.compile(
    r"function docIndexLine\(doc,others=\[\]\)\{"
    r"const title=sanitizeIndexField\(doc\.title\)\|\|doc\.type;"
    r"const (link[0-9]+)=`- \[\$\{title\}\]\(\$\{encodeIndexPathTarget\(doc\.relativePath\)\}\)`;"
)


# 0.31.1 (measured 2026-12-24) added a THIRD parameter, `titlePolicy`, and computes `target`
# BEFORE the title, so the 0.30.8 regex matched nothing and the hunk refused the chunk as an
# UNKNOWN shape. The title is still UNCAPPED (`const title=sanitizeIndexField(doc.title)||doc.type;`)
# and `room` is still derived without it, so the defect this hunk exists to fix is intact.
# Both the policy parameter and the `target` line are CAPTURED and emitted back: the policy
# selects how the title is rendered, so dropping it would change every caller's output.
TITLE_HEAD_0311 = re.compile(
    r"function docIndexLine\(doc,others=\[\],(titlePolicy=\"[a-z]+\")\)\{"
    r"const title=sanitizeIndexField\(doc\.title\)\|\|doc\.type;"
    r"const target=encodeIndexPathTarget\(doc\.relativePath\);"
)


def titlecap_0311_body(policy: str) -> str:
    """The 0.31.1 docIndexLine head, with the title budgeted from the path.

    `titlePolicy` is carried through unchanged, and the rest of upstream's body (the `also:`
    loop, the `room` calculation, the hook) stays as it is: this hunk owns the title's budget,
    not the description's.
    """
    return (
        "function docIndexLine(doc,others=[]," + policy + "){"
        "/* LOCAL PATCH 2026-10-11 (qwen-memory-index-titlecap) */"
        "const target=encodeIndexPathTarget(doc.relativePath);"
        "const title=truncateIndexField(sanitizeIndexField(doc.title)||doc.type,"
        "Math.max(8,MAX_INDEX_LINE_CHARS-6-target.length));"
    )


def titlecap_0308_body(link: str) -> str:
    """The 0.30.8 docIndexLine head, with the title budgeted from the path.

    The `also:` loop and the suffix stay upstream's: they feed the `room` the description gets,
    and rewriting them here would be a second, unbudgeted copy of logic this hunk does not own.
    """
    return (
        "function docIndexLine(doc,others=[]){"
        "/* LOCAL PATCH 2026-10-11 (qwen-memory-index-titlecap) */"
        "const target=encodeIndexPathTarget(doc.relativePath);"
        "const title=truncateIndexField(sanitizeIndexField(doc.title)||doc.type,"
        "Math.max(8,MAX_INDEX_LINE_CHARS-6-target.length));"
        "const " + link + "=`- [${title}](${target})`;"
    )

# --- hunk 5: raise MAX_INDEX_LINES so a real store is not truncated at 200 (two spellings) ---
# The line cap counts LINES, so no amount of shortening an entry's text frees a slot: measured
# 2026-10-11, a 245-note store produced 200 index lines and 45 notes that nothing pointed at.
# 400 keeps the reachability of those notes; the hunk-3 byte cap (256000) is the backstop that
# still bounds a pathological store (400 lines x ~150 chars is ~60 KB).
LINES = {
    "var MAX_INDEX_LINES = 200;":
        "var MAX_INDEX_LINES = 500; /* LOCAL PATCH 2026-10-11 (qwen-memory-index-linecap) */",
    "var MAX_INDEX_LINES=200;":
        "var MAX_INDEX_LINES=500;/* LOCAL PATCH 2026-10-11 (qwen-memory-index-linecap) */",
    # Already-patched-at-400 copies (2026-11-09, Wayne's ruling "A"). Without these the dict
    # matched only the STOCK spelling, so a copy raised to 400 earlier found no anchor and the
    # raise could not move it. Exact bytes, verified on all three live bundles.
    "var MAX_INDEX_LINES = 400; /* LOCAL PATCH 2026-10-11 (qwen-memory-index-linecap) */":
        "var MAX_INDEX_LINES = 500; /* LOCAL PATCH 2026-10-11 (qwen-memory-index-linecap) */",
    "var MAX_INDEX_LINES=400;/* LOCAL PATCH 2026-10-11 (qwen-memory-index-linecap) */":
        "var MAX_INDEX_LINES=500;/* LOCAL PATCH 2026-10-11 (qwen-memory-index-linecap) */",
}

# --- apply, per-copy all-or-nothing (nothing is written unless every needed anchor matches) ---
applied = []
already = []

# Which constructs this chunk hosts. 0.30.8 (measured 2026-12-20) split the hunks across two
# chunks -- the constants and trim helper in one, the builders in the other -- so a file that
# does not host a hunk's construct has nothing to patch there. Each predicate tests the DECLARED
# construct, never a mention of the name: the builder chunk names MAX_INDEX_CHARS in an import
# list and declares nothing.
has_trunc_def = "function truncateIndexLine(" in src
has_docline_def = "function docIndexLine(" in src
has_cap_decl = re.search(r"var MAX_INDEX_(?:CHARS|BYTES)\s*=", src) is not None
has_lines_decl = re.search(r"var MAX_INDEX_LINES\s*=", src) is not None
has_pathcap_def = "function encodeIndexPathTarget(" in src

# hunk 1 (truncator)
if marker_trunc in src:
    already.append("truncator")
elif UPSTREAM:
    already.append("truncator (upstream 0.25.0)")
elif not has_trunc_def and not has_docline_def:
    already.append("truncator (n/a: no line builder in this chunk)")
elif STOCK_TRUNC_SPACED in src:
    src = src.replace(STOCK_TRUNC_SPACED, NEW_TRUNC)
    applied.append("truncator")
elif STOCK_TRUNC_MIN in src:
    src = src.replace(STOCK_TRUNC_MIN, NEW_TRUNC)
    applied.append("truncator")
else:
    raise SystemExit("refusing to patch: no known stock truncateIndexLine body (UNKNOWN shape)")

# hunk 2 (pathcap)
pc = None
for old, new in PATHCAP.items():
    if old in src:
        if src.count(old) != 1:
            raise SystemExit(f"refusing to patch: path-cap anchor occurs {src.count(old)} times")
        src = src.replace(old, new)
        pc = new
        break
if pc is not None:
    applied.append("pathcap")
elif UPSTREAM:
    already.append("pathcap (upstream: the path is no longer capped)")
elif marker_trunc in src and not re.search(r"\[\.\.\.value\]\.slice\(0,\s*MAX_INDEX_FIELD_CHARS\)", src):
    already.append("pathcap")
elif not has_pathcap_def:
    already.append("pathcap (n/a: no encodeIndexPathTarget in this chunk)")
else:
    raise SystemExit("refusing to patch: no known encodeIndexPathTarget path-cap anchor (UNKNOWN shape)")

# hunk 3 (bytecap)
if marker_bytes in src:
    already.append("bytecap")
elif not has_cap_decl:
    # 0.30.8 keeps the cap in the constants chunk, so the builder chunk declares neither cap and
    # carries no truncation notice.  A file with NO cap of its own has nothing for hunks 3 and 5
    # to do; that is decided by the bytes, never by which file the loop happens to be on.
    already.append("bytecap (n/a: no cap declared in this chunk)")
else:
    b = None
    for old, new in BYTES.items():
        if old in src:
            if src.count(old) != 1:
                raise SystemExit(f"refusing to patch: MAX_INDEX_BYTES anchor occurs {src.count(old)} times")
            # Renaming the 0.25.1 cap is only safe when the split's own notice is present: that
            # notice IS the "never shed silently" half there, so without it we would be raising a
            # cap and silently dropping the tail -- the exact defect hunk 3 exists to stop.
            #
            # 0.30.8 APPENDS that notice from a different call site in the builder chunk rather
            # than composing it beside the cap, so the precondition cannot be read off this file.
            # It is met there by `describeDroppedIndexEntries`, which names every dropped entry
            # and how many of how many were kept -- a stronger form of the same promise. Accept
            # either witness, and refuse only when NEITHER is present, naming both.
            if (old.startswith("var MAX_INDEX_CHARS") and not bytes_v0251
                    and not bytes_described):
                raise SystemExit(
                    "refusing to patch: a MAX_INDEX_CHARS chunk lacks both INDEX_TRUNCATION_NOTICE "
                    "and a dropped-entry describer (UNKNOWN shape)"
                )
            src = src.replace(old, new)
            b = new
            break
    if b is None:
        raise SystemExit("refusing to patch: no known MAX_INDEX_BYTES declaration (UNKNOWN shape)")
    # Four known stock shapes: the 0.24.x pretty-printed and minified bodies, the 0.25.0 rewrite,
    # and 0.25.1 (whose cap rename we just made, and where NO assembleIndex body of ours applies
    # -- see the post-conditions).  Each is matched EXACTLY ONCE, so a chunk carrying two of them
    # (or two copies of one) is refused rather than half-patched.
    assemble_forms = (
        (STOCK_ASSEMBLE_SPACED, NEW_ASSEMBLE),
        (STOCK_ASSEMBLE_MIN, NEW_ASSEMBLE),
        (STOCK_ASSEMBLE_V025, NEW_ASSEMBLE_V025),
    )
    hit = False
    for old, new in assemble_forms:
        if old not in src:
            continue
        if src.count(old) != 1:
            raise SystemExit(
                f"refusing to patch: assembleIndex anchor occurs {src.count(old)} times (expected 1)"
            )
        src = src.replace(old, new)
        hit = True
        break
    # On 0.25.1 there is no body of ours to rewrite: upstream's trimIndexToBudget + its own
    # INDEX_TRUNCATION_NOTICE already do the "never shed silently" half, so the missing anchor is
    # BY DESIGN, not drift.  (Third instance of this precedent -- v2/v3 did the same for hunks 1-2.)
    #
    # 0.30.8: the cap is in ONE chunk and assembleIndex in ANOTHER, so the constants file has no
    # builder to rewrite at all. The same is true of the scan rewires below, which reach the
    # scanners by name from the builder. Scoped on the ABSENT construct, not on the version.
    if not hit and "function assembleIndex(" not in src:
        # The cap was raised above (or was already raised); what is missing is the builder.
        # NOT gated on bytes_v0251: that flag is true for the 0.30.8 constants chunk too (it
        # declares INDEX_TRUNCATION_NOTICE), so gating on it here made this branch unreachable
        # and the run refused a file whose only defect was the absence of a builder it never had.
        already.append("bytecap (n/a: no assembleIndex in this chunk)")
    elif not hit and not bytes_v0251:
        raise SystemExit("refusing to patch: no known stock assembleIndex body (UNKNOWN shape)")

    # The SCAN itself caps at MAX_SCANNED_MEMORY_FILES = 200, BEFORE assembleIndex runs - so a
    # store with more than 200 notes sheds silently and the marker above never fires (measured
    # 2026-10-01: a 250-note store produced exactly 200 lines and NO marker). Point the two
    # INDEX rebuilds at the uncapped scanners so the index sees every note and the marker can
    # name whatever is then dropped. The extraction agent's own capped scan is left untouched,
    # so its context budget is unchanged.
    # TRAP: on 0.25.1 these two anchors DO match, so the rewrite is NOT prevented by the anchor
    # -- it simply has no premise there (MAX_SCANNED_MEMORY_FILES is gone, so there is no cap to
    # lift) and it is actively harmful: it would swap a working upstream call for one with the
    # wrong arguments (the 0.25.1 scanAll* signature differs).  `node --check` cannot see that,
    # so the bundle would pass its syntax gate and throw at runtime.  The rewires are therefore
    # SKIPPED on that shape -- skipped, not merely tolerated, because `re.subn` would rewrite it
    # whether or not the raise fires.
    if not bytes_v0251 and "function assembleIndex(" in src:
        managed_scan = re.subn(
            r"scanAutoMemoryTopicDocuments\(projectRoot\)(\s*,\s*)readAutoMemoryMetadata\(projectRoot\)",
            r"scanAllAutoMemoryTopicDocuments(projectRoot)\1readAutoMemoryMetadata(projectRoot)",
            src,
        )
        if managed_scan[1] != 1:
            raise SystemExit(
                f"refusing to patch: managed-rebuild scan anchor occurred {managed_scan[1]} times (expected 1)"
            )
        src = managed_scan[0]
        user_scan = re.subn(
            r"await scanUserAutoMemoryTopicDocuments\(\)"
            r"(\s*;\s*const content\s*=\s*buildManagedAutoMemoryIndex\(docs\))",
            r"await scanAllUserAutoMemoryTopicDocuments()\1",
            src,
        )
        if user_scan[1] != 1:
            raise SystemExit(
                f"refusing to patch: user-rebuild scan anchor occurred {user_scan[1]} times (expected 1)"
            )
        src = user_scan[0]
    applied.append("bytecap")

# hunk 4 (titlecap)
if marker_title in src:
    already.append("titlecap")
elif not has_docline_def:
    # 0.30.8 keeps docIndexLine in the builder chunk, and the constants chunk hosts no line
    # builder at all, so there is no title here to budget.
    already.append("titlecap (n/a: no docIndexLine in this chunk)")
else:
    t = None
    for old, new in ((TITLE_STOCK_SPACED, NEW_TITLE_SPACED), (TITLE_STOCK_MIN, NEW_TITLE_MIN)):
        if old not in src:
            continue
        if src.count(old) != 1:
            raise SystemExit(
                f"refusing to patch: docIndexLine title anchor occurs {src.count(old)} times (expected 1)"
            )
        src = src.replace(old, new)
        t = new
        break
    if t is None:
        # 0.26.1: the same minified builder, with the link variable renumbered link2 -> link4 and
        # the title left UNCAPPED in docIndexLine (sanitizeIndexField trims it to 120, so a long
        # title eats the description's room instead of being shortened to fit the line).  The
        # minifier's index is not the property -- measured 2026-10-25 across 0.25.1 (link2) and
        # 0.26.1 (link4) -- so capture the NAME and emit it back unchanged.
        mt = TITLE_HEAD_0308.search(src)
        if mt is None:
            # 0.31.1's head: `titlePolicy` as the third parameter, `target` computed before the
            # title. Checked AFTER the 0.30.8 shape so a 0.30.8 chunk keeps its own replacement.
            m31 = TITLE_HEAD_0311.search(src)
            if m31 is None:
                raise SystemExit("refusing to patch: no known docIndexLine title anchor (UNKNOWN shape)")
            src = src[:m31.start()] + titlecap_0311_body(m31.group(1)) + src[m31.end():]
        else:
            src = src[:mt.start()] + titlecap_0308_body(mt.group(1)) + src[mt.end():]
    applied.append("titlecap")

# hunk 5 (linecap)
# The MARKER is corroboration, never evidence (v16). Measured 2026-11-17 on the 0.25.1 global
# CLI: the copy carried the marker with MAX_INDEX_LINES still at 400, so this branch printed
# "already linecap" and skipped the raise while --check read `linecap: counterfeit` — the apply
# and the check disagreeing about the same bytes. The apply now tests the NUMBER, which is the
# property --check tests, so a stale marker is upgraded instead of trusted.
_lines_decl = re.search(r"MAX_INDEX_LINES *= *([0-9]+)", src)
if _lines_decl and int(_lines_decl.group(1)) >= LINE_TARGET_CAP:
    already.append("linecap")
elif not _lines_decl and not has_lines_decl:
    # 0.30.8 keeps MAX_INDEX_LINES in the constants chunk. A builder chunk that never names it
    # has no line cap of its own to raise, so "no anchor" there is the shape, not drift.
    already.append("linecap (n/a: no line cap declared in this chunk)")
else:
    ln = None
    for old, new in LINES.items():
        if old not in src:
            continue
        if src.count(old) != 1:
            raise SystemExit(
                f"refusing to patch: MAX_INDEX_LINES anchor occurs {src.count(old)} times (expected 1)"
            )
        src = src.replace(old, new)
        ln = new
        break
    if ln is None:
        raise SystemExit("refusing to patch: no known MAX_INDEX_LINES declaration (UNKNOWN shape)")
    applied.append("linecap")

# Post-conditions: everything this patch promises must be present in the text about to be written.
# The truncator marker and its definition are required ONLY where our hunk 1 ran: a 0.25.0-shaped
# copy has no `truncateIndexLine` at all (upstream keeps the link itself), so demanding them there
# would refuse a hunk-3-only apply -- the defect fixed in v3.  The same scoping applies to the
# byte-cap marker for the 0.30.8 split: the builder chunk hosts no cap, so requiring its marker
# there refused a file whose OWN hunks (titlecap) had applied cleanly.
if "bytecap" in applied and marker_bytes not in src:
    raise SystemExit("refusing to patch: the byte-cap marker is absent from the result")
if "truncator" in applied and marker_trunc not in src:
    raise SystemExit("refusing to patch: the truncator marker is absent from the result")
if re.search(r"\[\.\.\.value\]\.slice\(0,\s*MAX_INDEX_FIELD_CHARS\)", src):
    raise SystemExit("refusing to patch: path cap still present in result")
if ("var MAX_INDEX_BYTES = 25e3;" in src or "var MAX_INDEX_BYTES=25e3;" in src
        or "var MAX_INDEX_CHARS = 25e3;" in src or "var MAX_INDEX_CHARS=25e3;" in src):
    raise SystemExit("refusing to patch: the stock byte-cap declaration is still present")
# The signature is the FORM; the cap value is the PROPERTY.  0.26.1 added a second parameter
# (`function assembleIndex(lines,priorityPrefixLength=0)`), which upstream introduced on purpose --
# measured 2026-10-25: the 0.26.0 pre-patch original ALSO took one argument, so the parameter is
# neither something this patch added nor something 0.26.1 lost.  Asserting the old shape refused a
# bundle that was newer and better, which is the same defect as a marker assertion in --check:
# it tests the form of the fix rather than the fix.  What must hold is that exactly one definition
# exists and that the stock cap is gone (asserted above).
# 2026-11-28, 0.29.0: BOTH signatures widened again --
# `assembleIndex(lines,scanNotice="",scanOmitted=0,priorityPrefixLength=0,includeNoticeInBudget=false)`
# and `trimIndexToBudgetDetailed(lines,priorityPrefixLength=0,maxLines=MAX_INDEX_LINES,maxChars=MAX_INDEX_CHARS)`.
# That is THREE shape assertions on this one builder in ten days (0.25.1's one-arg form, 0.26.1's
# added `priorityPrefixLength`, now the scan-notice form), and each one refused a bundle that was
# NEWER and correct.  The count-of-one assertion was itself a provisional tightening of an older
# `"function assembleIndex(lines)"` literal (line 250 above says so), so the failure was already
# documented as this exact class and the fix had only moved the goalposts.
#
# What the code below actually needs is not a count: it needs `assembleIndex` to EXIST as a
# definition, because a later `src.replace()` targets its body.  A second definition is harmless to
# that operation -- and the last TWO released bundles (0.28.6 on the Windows side and 0.29.0 here)
# both carry two, so "expected 1" was never true of a shipped copy.  Assert the property the code
# depends on, and name the count in the error so a genuinely missing builder is still loud.
if not re.search(r"function assembleIndex\(", src) and not any(
        a.startswith("bytecap (n/a") for a in already):
    raise SystemExit(
        "refusing to patch: no `function assembleIndex(` definition in this chunk, so the "
        "index builder is not here to patch (a builder that EXISTS is all this code needs; the "
        "count is not asserted -- see the comment above)"
    )
if UPSTREAM:
    if "function truncateIndexField(" not in src:
        raise SystemExit("refusing to patch: the upstream truncateIndexField is absent from the result")
    if "function truncateIndexLine(text)" in src:
        raise SystemExit("refusing to patch: truncateIndexLine appeared in an upstream-shaped result")
elif has_trunc_def and src.count("function truncateIndexLine(text)") != 1:
    # Scoped to a chunk that HAS a truncateIndexLine: 0.30.8's constants chunk has none at all,
    # and counting zero definitions there refused a file whose own hunks had all applied.
    raise SystemExit("refusing to patch: the truncateIndexLine definition count is not 1")
# The two "we rewired it" promises hold only where our own body ran.  On 0.25.1 hunk 3 skipped
# both by design: upstream's INDEX_TRUNCATION_NOTICE is the never-shed-silently half (and it
# names no count -- so there is no `DROPPED (` marker), and MAX_SCANNED_MEMORY_FILES is gone, so
# there is no scan to lift.  Guarding on bytes_v0251 is what keeps a lawful skip from reading as
# a broken apply -- and, keyed on the notice, it holds on a re-apply too.
if "DROPPED (" not in src and not bytes_v0251:
    raise SystemExit("refusing to patch: the explicit drop marker is absent from the result")
if ("scanAllAutoMemoryTopicDocuments(projectRoot)" not in src
        or "scanAllUserAutoMemoryTopicDocuments()" not in src) and not bytes_v0251:
    raise SystemExit("refusing to patch: the uncapped index scan is not wired")
if "titlecap" in applied and marker_title not in src:
    raise SystemExit("refusing to patch: the title-cap marker is absent from the result")
if "linecap" in applied and marker_lines not in src:
    raise SystemExit("refusing to patch: the line-cap marker is absent from the result")
if "var MAX_INDEX_LINES = 200;" in src or "var MAX_INDEX_LINES=200;" in src:
    raise SystemExit("refusing to patch: the stock MAX_INDEX_LINES declaration is still present")
if has_docline_def and src.count("function docIndexLine") != 1:
    raise SystemExit("refusing to patch: the docIndexLine definition count is not 1")

for label in applied:
    print(f"  patched  {label}")
for label in already:
    print(f"  already  {label}")

p.write_text(src, encoding="utf-8")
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

# The cross-chunk post-condition for the `n/a` above. Each of the five hunks must have a HOST
# somewhere on this box; if every chunk said "not mine", the hunk's construct has moved somewhere
# no predicate here recognises, and the run would otherwise report clean while the caps stayed
# stock -- the silent no-apply this file exists to refuse. Either a chunk hosts the construct
# (and `n/a` elsewhere is then correct), or none does: name the hunk.
for _hunk in trunc:"$_hunk_seen_trunc" path:"$_hunk_seen_path" bytes:"$_hunk_seen_bytes" \
             title:"$_hunk_seen_title" lines:"$_hunk_seen_lines"; do
    if [[ -z "${_hunk#*:}" && ${#files[@]} -gt 0 ]]; then
        warn "  NEEDS    all chunks - hunk ${_hunk%%:*} has no host on this box"
        rc=1
    fi
done
unset _hunk

# ------------------------------------------------------------------------------
# Hunk 6 (scancap): the notes-scanned cap, in the SCANNER chunk rather than the builder's.
# Selected by the constant because a copy carrying the builder does not carry the cap (0.26.8:
# chunk-QAEZSJL6.js vs chunk-FUBDS3AV.js), so the loop above would never see it.  Split out
# rather than folded in because the two chunks must be judged independently: a bundle can have
# the builder patched and the scanner stock, which is exactly the state measured 2026-11-06
# (truncator/pathcap/bytecap/titlecap/linecap all `applied`, 156 of 356 notes dropped).
# `scan_files` is selected above, beside the builder's set.
# ------------------------------------------------------------------------------
for f in "${scan_files[@]}"; do
    name="${f/#$HOME/~}"

    # `grep | head` inside `if`: an empty result is a legitimate state (no numeric declaration),
    # and putting it in a condition keeps `set -o pipefail` from aborting the scan.
    scan_num=""
    if decl=$(grep -oE "MAX_SCANNED_MEMORY_FILES *= *[0-9]+" "$f" | head -1); then
        scan_num="${decl#*=}"
        scan_num="${scan_num// /}"
    fi

    st_scan="UNKNOWN"
    if [[ -n "$scan_num" ]]; then
        if (( scan_num >= SCAN_TARGET_CAP )); then
            st_scan="applied"
        elif grep -qF "$MARKER_SCAN" "$f"; then
            st_scan="counterfeit"
        else
            st_scan="stock"
        fi
    elif grep -qF "$MARKER_SCAN" "$f"; then
        st_scan="counterfeit"   # a receipt for a cap whose declaration is not a number
    fi

    if [[ "$st_scan" == "UNKNOWN" ]]; then
        echo "  NEEDS    $name (scancap: UNKNOWN — the declaration is not a number; refusing to patch)" >&2
        rc=1
        continue
    fi
    if [[ "$st_scan" == "applied" ]]; then
        echo "  ok       $name (scancap: applied)"
        continue
    fi
    if (( check_only )); then
        echo "  NEEDS    $name (scancap: $st_scan)" >&2
        rc=1
        continue
    fi

    backup="$f.orig"
    if [[ ! -f "$backup" ]]; then
        cp -p "$f" "$backup"
        echo "  backup   ${backup/#$HOME/~}"
    fi

    # The anchor is the STOCK VALUE, exactly once.  A copy already at 400 is `applied` above and
    # never reaches here, so a second apply changes nothing (the suite asserts idempotence).
    if ! PATCH_FILE="$f" PATCH_MARKER_SCAN="$MARKER_SCAN" PATCH_SCAN_STOCK="$SCAN_STOCK_CAP" \
         PATCH_SCAN_TARGET="$SCAN_TARGET_CAP" PATCH_SCAN_ANCHORS="$SCAN_ANCHOR_CAPS" "$PYTHON_BIN" - <<'PY'
import os, pathlib, re

p = pathlib.Path(os.environ["PATCH_FILE"])
marker = os.environ["PATCH_MARKER_SCAN"]
stock = os.environ["PATCH_SCAN_STOCK"]
target = os.environ["PATCH_SCAN_TARGET"]
anchors = os.environ["PATCH_SCAN_ANCHORS"].split("|")
src = p.read_text(encoding="utf-8")

# Any listed cap is patchable, not just pristine stock: a copy already raised to an earlier
# target must still be movable by a later raise (2026-11-09).
anchor_re = (
    r"MAX_SCANNED_MEMORY_FILES\s*=\s*(" + "|".join(re.escape(a) for a in anchors) + r")\s*;"
)
new, n = re.subn(
    anchor_re,
    f"MAX_SCANNED_MEMORY_FILES={target};/*{marker}*/",
    src,
)
if n != 1:
    raise SystemExit(
        f"refusing to patch: a patchable MAX_SCANNED_MEMORY_FILES anchor "
        f"({'|'.join(anchors)}) occurred {n} times (expected 1)"
    )

# Post-conditions: the value is raised, there is exactly one declaration, and the marker is on it.
decls = re.findall(r"MAX_SCANNED_MEMORY_FILES\s*=\s*([0-9]+)\s*;", new)
if len(decls) != 1:
    raise SystemExit(f"refusing to patch: {len(decls)} scan-cap declarations in the result (expected 1)")
if int(decls[0]) < int(target):
    raise SystemExit(f"refusing to patch: the scan cap reads {decls[0]} in the result, expected {target}")
if marker not in new:
    raise SystemExit("refusing to patch: the scan-cap marker is absent from the result")
if any(f"MAX_SCANNED_MEMORY_FILES={a};" in new for a in anchors):
    raise SystemExit("refusing to patch: a pre-patch scan cap is still present in the result")

p.write_text(new, encoding="utf-8")
PY
    then
        echo "  MISMATCH $name — the scan-cap anchor did not match; the chunk is UNCHANGED (backup kept)" >&2
        rc=1
        continue
    fi

    if node --check "$f"; then
        echo "  patched  scancap ($name; syntax verified)"
    else
        echo "  BROKEN   $name — rolling back from ${backup/#$HOME/~}" >&2
        cp -p "$backup" "$f"
        rc=1
    fi
done

# ------------------------------------------------------------------------------
# Hunk 7 (linebudget): the per-line cap, enforced where the lines are JOINED.
#
# WHY THIS EXISTS (measured 2026-11-08). Hunk 4 budgets the TITLE inside docIndexLine, and
# docIndexLine cannot emit a line over MAX_INDEX_LINE_CHARS. Neither covers lines that do not come
# from docIndexLine: assembleIndex accepts ALREADY-FORMATTED strings, so every other provider is
# unbudgeted. Two live lines made the point the same night: 196 chars in the root store and 172 in
# this project's store, both dated 2026-11-07, both in the ordinary `- [title](path) - description`
# shape with a long title. Trimming the store buys about a day.
#
# The precise hole is in trimIndexToBudgetDetailed and it is an EARLY RETURN: when the whole index
# already fits MAX_INDEX_CHARS the function returns entries.join("\n") untouched, so the per-line
# cap is never consulted. An over-long line survives precisely when the file is small -- which is
# the normal case for these stores.
#
# The fix caps each entry before joining. It does not change the file budget: the oversized-index
# arm keeps 400 lines and drops 3600 on both the stock and the patched body (measured 2026-11-08).
# ------------------------------------------------------------------------------
for f in "${files[@]}"; do
    name="${f/#$HOME/~}"

    st_linebudget="UNKNOWN"
    if grep -qF 'const capped=entries.map' "$f"; then
        st_linebudget="applied"
    elif grep -qE 'function trimIndexToBudget(WithIndices|Detailed)?\(' "$f"; then
        st_linebudget="stock"
    fi

    # TWO upstream shapes carry this hole, and only one name was ever written down: 0.25.1's
    # `trimIndexToBudget(lines)` returns the joined string, 0.26.x's `trimIndexToBudgetDetailed`
    # returns {content,dropped}. Both open with the same early return. A detector keyed on the
    # Detailed name alone skipped the other and reported nothing -- a green over an unlooked
    # object, which is the shape this file exists to reject.
    if [[ "$st_linebudget" == "UNKNOWN" ]]; then
        if grep -qF 'raw.length<=MAX_INDEX_CHARS' "$f"; then
            st_linebudget="stock"
        else
            echo "  skip     $name (linebudget: no trimIndexToBudget early return in this chunk)"
            continue
        fi
    fi
    if [[ "$st_linebudget" == "applied" ]]; then
        echo "  ok       $name (linebudget: applied)"
        continue
    fi
    if (( check_only )); then
        echo "  NEEDS    $name (linebudget: $st_linebudget)" >&2
        rc=1
        continue
    fi

    backup="$f.orig"
    if [[ ! -f "$backup" ]]; then
        cp -p "$f" "$backup"
        echo "  backup   ${backup/#$HOME/~}"
    fi

    if ! PATCH_FILE="$f" "$PYTHON_BIN" - <<'PATCHPY'
import os, pathlib, re
p = pathlib.Path(os.environ["PATCH_FILE"])
src = p.read_text(encoding="utf-8")

# The anchor is the stock EARLY RETURN, matched as a SHAPE not a literal: the minifier's variable
# names and spacing are build-specific, the structure is not.
# TWO shapes, one hole. Detailed (0.26.x) returns an object; plain (0.25.1) returns a string.
# 0.29.0 (2026-11-28) moved the caps from module CONSTANTS into PARAMETERS: it slices by `maxLines`
# and compares `raw.length<=maxChars`, where 0.26.x said `MAX_INDEX_LINES`/`MAX_INDEX_CHARS`
# inline.  Naming the constant was a literal in the structure's clothing, so the anchor stopped
# matching and the tick reported "no stock trimIndexToBudget early return (UNKNOWN shape)" -- a
# true alarm about an anchor, a false one about the patch.  Accept either spelling per slot: the
# shape is "slice by the line cap, then early-return when the joined length is within the char cap",
# and which of the two spellings upstream chose is not part of it.
_LINES_CAP = r"(?:MAX_INDEX_LINES|maxLines)"
_CHARS_CAP = r"(?:MAX_INDEX_CHARS|maxChars)"
pat_detailed = re.compile(
    r"(function trimIndexToBudgetDetailed\([^)]*\)\{"
    r"const entries=lines\.slice\(0," + _LINES_CAP + r"\);"
    r"const overLineCap=lines\.slice\(" + _LINES_CAP + r"\);)"
    r"const raw=entries\.join\(\"\\n\"\);"
    r"if\(raw\.length<=" + _CHARS_CAP + r"\)\{return\{content:raw,dropped:overLineCap\}\}"
)
pat_plain = re.compile(
    r"(function trimIndexToBudget\([^)]*\)\{"
    r"const entries=lines\.slice\(0,MAX_INDEX_LINES\);)"
    r"const raw=entries\.join\(\"\\n\"\);"
    r"if\(raw\.length<=MAX_INDEX_CHARS\)\{return raw\}"
)
# 0.30.8 (measured 2026-12-20): the same hole, one call deeper. `trimIndexToBudgetWithIndices`
# holds the early return and returns {content,dropped,droppedIndices}; `trimIndexToBudgetDetailed`
# is now a two-line wrapper over it. Matched as the same shape -- the caps arrive as parameters
# here, which the slotted regex above already tolerates.
pat_withindices = re.compile(
    r"(function trimIndexToBudgetWithIndices\([^)]*\)\{"
    r"const entries=lines\.slice\(0," + _LINES_CAP + r"\);"
    r"const overLineCap=lines\.slice\(" + _LINES_CAP + r"\);"
    r"const overLineCapIndices=overLineCap\.map\(\(_,idx\)=>" + _LINES_CAP + r"\+idx\);)"
    r"const raw=entries\.join\(\"\\n\"\);"
    r"if\(raw\.length<=" + _CHARS_CAP + r"\)\{return\{content:raw,dropped:overLineCap,"
    r"droppedIndices:overLineCapIndices\}\}"
)

m = pat_detailed.search(src)
if m:
    capped = (
        m.group(1)
        + "const capped=entries.map(function(line2){"
          "return line2.length>MAX_INDEX_LINE_CHARS?line2.slice(0,MAX_INDEX_LINE_CHARS):line2});"
          "const raw=capped.join(\"\\n\");"
          "if(raw.length<=MAX_INDEX_CHARS){return{content:raw,dropped:overLineCap}}"
    )
    fnname = "trimIndexToBudgetDetailed"
else:
    m = pat_withindices.search(src)
    if m:
        # 0.30.8 (measured 2026-12-20): the early return moved one call deeper, into
        # trimIndexToBudgetWithIndices, and Detailed became a wrapper that returns only
        # {content,dropped}. Patching the wrapper would leave the hole; the cap belongs on the
        # function that decides what survives. The return keeps the extra droppedIndices member,
        # which upstream added for its own callers and which this hunk does not own.
        capped = (
            m.group(1)
            + "const capped=entries.map(function(line2){"
              "return line2.length>MAX_INDEX_LINE_CHARS?line2.slice(0,MAX_INDEX_LINE_CHARS):line2});"
              "const raw=capped.join(\"\\n\");"
              "if(raw.length<=maxChars){return{content:raw,dropped:overLineCap,droppedIndices:overLineCapIndices}}"
        )
        fnname = "trimIndexToBudgetWithIndices"
    else:
        m = pat_plain.search(src)
        if not m:
            raise SystemExit("refusing to patch: no stock trimIndexToBudget early return (UNKNOWN shape)")
        capped = (
            m.group(1)
            + "const capped=entries.map(function(line2){"
              "return line2.length>MAX_INDEX_LINE_CHARS?line2.slice(0,MAX_INDEX_LINE_CHARS):line2});"
              "const raw=capped.join(\"\\n\");"
              "if(raw.length<=MAX_INDEX_CHARS){return raw}"
        )
        fnname = "trimIndexToBudget"
out = src[:m.start()] + capped + src[m.end():]

# Post-conditions: the cap is present exactly once, and the stock early return is GONE from the
# function body. The second check scopes to that body so a same-shaped join elsewhere cannot
# satisfy it.
if out.count("const capped=entries.map") != 1:
    raise SystemExit("refusing to patch: the per-line cap is not present exactly once in the result")
body = out.split("function " + fnname, 1)[1].split("__name(" + fnname, 1)[0]
if "const raw=entries.join(\"\\n\");" in body:
    raise SystemExit("refusing to patch: the stock early return is still present in the result")
p.write_text(out, encoding="utf-8")
PATCHPY
    then
        echo "  MISMATCH $name - the linebudget anchor did not match; the chunk is UNCHANGED (backup kept)" >&2
        rc=1
        continue
    fi

    if node --check "$f"; then
        echo "  patched  linebudget ($name; syntax verified)"
    else
        echo "  BROKEN   $name - rolling back from ${backup/#$HOME/~}" >&2
        cp -p "$backup" "$f"
        rc=1
    fi
done

# ------------------------------------------------------------------------------
# Hunk 8a (coreflag): the SCANNER keeps the `index:` key.
#
# WHY IT CANNOT BE READ AT RENDER TIME (measured 2026-11-06 on 0.26.8). The builder receives
# already-parsed documents; parseAutoMemoryTopicDocument returns a fixed object
# {scope,type,filePath,relativePath,filename,title,description,category,keywords,usageScenarios,
# body,mtimeMs} and DROPS every unknown frontmatter key. So `index: core` is invisible to
# docIndexLine no matter what the builder does. The flag is therefore carried on the document, at
# the one place that still holds the raw frontmatter -- the same chunk split that made scancap a
# separate hunk (parser in chunk-FUBDS3AV.js, builder in chunk-QAEZSJL6.js).
#
# SAFE ON EXISTING NOTES: validateStructuredAutoMemoryDocument ignores unknown keys, so a note
# without the key still validates, and one with it gains a field nobody else reads.
# ------------------------------------------------------------------------------
for f in "${scan_files[@]}"; do
    name="${f/#$HOME/~}"

    st_coreflag="UNKNOWN"
    if grep -qF 'parsedFrontmatter["index"]' "$f"; then st_coreflag="applied"
    elif grep -qF "$MARKER_COREFLAG" "$f"; then st_coreflag="counterfeit"
    elif grep -qF "$STOCK_SCANNER_TAIL" "$f" || grep -qF "$STOCK_SCANNER_TAIL_029" "$f"; then
        st_coreflag="stock"
    fi

    if [[ "$st_coreflag" == "UNKNOWN" ]]; then
        echo "  skip     $name (coreflag: no parseAutoMemoryTopicDocument tail in this chunk)"
        continue
    fi
    if [[ "$st_coreflag" == "applied" ]]; then
        echo "  ok       $name (coreflag: applied)"
        continue
    fi
    if (( check_only )); then
        echo "  NEEDS    $name (coreflag: $st_coreflag)" >&2
        rc=1
        continue
    fi

    backup="$f.orig"
    if [[ ! -f "$backup" ]]; then
        cp -p "$f" "$backup"
        echo "  backup   ${backup/#$HOME/~}"
    fi

    if ! PATCH_FILE="$f" PATCH_MARKER_COREFLAG="$MARKER_COREFLAG" "$PYTHON_BIN" - <<'PY'
import os, pathlib

p = pathlib.Path(os.environ["PATCH_FILE"])
marker = os.environ["PATCH_MARKER_COREFLAG"]
src = p.read_text(encoding="utf-8")

# The anchor is the parser's RETURN OBJECT TAIL, matched exactly once. It is the last field of the
# returned literal, so the flag is appended beside `mtimeMs` rather than replacing anything.
# Two tails: the original `…,mtimeMs}}` and 0.29.0's `…,mtimeMs,...scope==="project"?{sourceHash…}:{}}`.
# Exactly one must be present; the flag is inserted BEFORE the spread so it lands on the object.
FLAG = 'core:stringValue(parsedFrontmatter["index"])==="core"' + "/*" + marker + "*/"
tails = [
    "body:bodyContent.trim(),mtimeMs}}",
    'body:bodyContent.trim(),mtimeMs,...scope==="project"?{sourceHash:createHash('
    '"sha256").update(content).digest("hex")}:{}}',
]
present = [t for t in tails if src.count(t) == 1]
if len(present) != 1:
    raise SystemExit(
        "refusing to patch: expected exactly one known parser tail, found "
        + str([(t[:40], src.count(t)) for t in tails])
    )
stock = present[0]
new = stock.replace("body:bodyContent.trim(),mtimeMs", "body:bodyContent.trim(),mtimeMs," + FLAG, 1)
out = src.replace(stock, new)

# Post-conditions: the flag is present exactly once, the stock tail is gone, and the parser still
# returns mtimeMs (the patch appends; it must not swallow the field it anchored on).
if out.count('core:stringValue(parsedFrontmatter["index"])==="core"') != 1:
    raise SystemExit("refusing to patch: the core flag is not present exactly once in the result")
if stock in out:
    raise SystemExit("refusing to patch: the stock parser tail is still present in the result")
if out.count("mtimeMs") < 1:
    raise SystemExit("refusing to patch: mtimeMs vanished from the result")
if out.count("function parseAutoMemoryTopicDocument(") != 1:
    raise SystemExit("refusing to patch: the parser definition count is not 1 in the result")

p.write_text(out, encoding="utf-8")
PY
    then
        echo "  MISMATCH $name - the parser tail anchor did not match; the chunk is UNCHANGED (backup kept)" >&2
        rc=1
        continue
    fi

    if node --check "$f"; then
        echo "  patched  coreflag ($name; syntax verified)"
    else
        echo "  BROKEN   $name - rolling back from ${backup/#$HOME/~}" >&2
        cp -p "$backup" "$f"
        rc=1
    fi
done

# ------------------------------------------------------------------------------
# Hunk 8b (corefilter): the BUILDERS emit only core notes, plus ONE pointer line.
#
# Wayne's 2026-11-05 ruling, card MEMORY-INDEX-CORE-001: 1a core is the EXPLICIT `index: core`
# flag only -- no default is inferred from `type`; 2a the pointer line names a command, a count and
# the directory: `N more notes in <store dir> - find them with: rg -li '<term>'`.
#
# WHY THE FILTER IS IN THE BUILDERS AND NOT IN docIndexLine: structured recall and search also
# call docIndexLine, and they must keep seeing every note. Filtering there would make a note
# unfindable by the very mechanism that replaces the catalog.
#
# ZERO-CORE FALLBACK -- THE LOAD-BEARING HALF. Measured 2026-11-09: every store on this box holds
# 0 notes carrying `index: core` (177 / 231 / 116 / 35 / 157 / 13 note files, 0 marked). Shipping
# the filter without this would collapse every catalog to a single pointer line on the next
# rebuild -- a silent loss of exactly the kind the flag exists to prevent. A store with NO core
# note therefore renders the FULL ENUMERATION plus a warning that names the store: unmarked is
# REPORTED, never emptied. Only a store with at least one core note filters.
#
# THE POINTER IS APPENDED AFTER assembleIndex, so it is never itself counted by MAX_INDEX_LINES
# and never competes with the cap markers for a slot. N counts what the catalog does NOT show:
# the non-core documents PLUS the notes the scan cap omitted.
# ------------------------------------------------------------------------------
for f in "${files[@]}"; do
    name="${f/#$HOME/~}"

    st_core="UNKNOWN"
    # A RECEIPT IS NOT EVIDENCE (the 2026-10-25 lesson): marker present with the property absent
    # is `counterfeit`, and it must read as a failure rather than as `applied`.
    # `memoryCoreSplit` is DEFINED once beside whichever builder was patched first, so its presence
    # proves only that SOME builder was patched. 0.29.0 shipped the team builder patched and the
    # managed builder stock, and this line called that `applied` — measured 2026-11-28: the managed
    # builder writes the user and project indexes, so 184 of 320 entries stayed non-core after a
    # reload. The state is now read from the property: a chunk counts as applied only when no
    # known stock builder body survives in it.
    #
    # 2026-11-28, second fix in the same hour: the fourth condition tested the SIGNATURE
    # (`function buildManagedAutoMemoryIndex(docs,_metadata,omitted=[]){`), but the patch
    # PRESERVES the signature and rewrites the BODY -- so every correctly patched chunk still
    # carried that literal and read `counterfeit`, which is why the 15:47 self-heal exited 1 on
    # three fully-patched bundles. Stock is identified by the stock BODY (`STOCK_MANAGED_BUILDER`
    # et al, tested in the `stock` branch below); the signature proves nothing either way.
    # This is the same defect as the 13:26 builder-shape fix: asserting the FORM of the patched
    # text instead of the PROPERTY the patch installs.
    if grep -qF 'memoryCoreSplit' "$f" \
        && ! grep -qF 'includeNoticeInBudget=false){const ordered=[...docs]' "$f" \
        && ! grep -qF 'includeNoticeInBudget=false,skipped=[]){const ordered=[...docs]' "$f" \
        && ! grep -qF "$STOCK_MANAGED_0311_HEAD" "$f" \
        && ! grep -qF "$STOCK_MANAGED_0308_HEAD" "$f" \
        && ! grep -qF 'function buildTeamAutoMemoryIndex(docs,omitted=[]){return assembleIndex' "$f" \
        && ! grep -qF 'function buildTeamAutoMemoryIndex(docs,omitted=[],skipped=[]){return assembleIndex' "$f"; then
        st_core="applied"
    elif grep -qF "$MARKER_CORE" "$f"; then st_core="counterfeit"
    # 0.30.8 (measured 2026-12-20): the managed enumeration moved into a *Detailed builder and
    # the old signature became a one-line wrapper, so BOTH tests below missed it -- the `applied`
    # branch's stock-body literal was absent, and so was this branch's. The chunk read
    # `corefilter: applied` on the team builder's marker alone while the managed builder (the one
    # that writes the user and project indexes) enumerated every note.
    elif grep -qF "$STOCK_MANAGED_BUILDER" "$f" || grep -qF "$STOCK_TEAM_BUILDER" "$f" \
        || grep -qF "$STOCK_MANAGED_BUILDER_0251" "$f" \
        || grep -qF 'includeNoticeInBudget=false,skipped=[]){const ordered=[...docs]' "$f" \
        || grep -qF "$STOCK_MANAGED_0311_HEAD" "$f" \
        || grep -qF "$STOCK_TEAM_0311_HEAD" "$f" \
        || grep -qF "$STOCK_MANAGED_0308_HEAD" "$f" \
        || grep -qF 'function buildTeamAutoMemoryIndex(docs,omitted=[],skipped=[]){return assembleIndex' "$f"; then
        st_core="stock"
    fi

    if [[ "$st_core" == "UNKNOWN" ]]; then
        echo "  skip     $name (corefilter: no known auto-memory index builder in this chunk)"
        continue
    fi
    if [[ "$st_core" == "applied" ]]; then
        echo "  ok       $name (corefilter: applied)"
        continue
    fi
    if (( check_only )); then
        echo "  NEEDS    $name (corefilter: $st_core)" >&2
        rc=1
        continue
    fi

    backup="$f.orig"
    if [[ ! -f "$backup" ]]; then
        cp -p "$f" "$backup"
        echo "  backup   ${backup/#$HOME/~}"
    fi

    if ! PATCH_FILE="$f" PATCH_MARKER_CORE="$MARKER_CORE" "$PYTHON_BIN" - <<'PY'
import os, pathlib

p = pathlib.Path(os.environ["PATCH_FILE"])
marker = os.environ["PATCH_MARKER_CORE"]
src = p.read_text(encoding="utf-8")

# ALREADY APPLIED is a success, not an UNKNOWN shape (v16). Without this, a second --apply on a
# patched copy found no stock anchor, counted zero hits and refused — so the hunk could be
# applied once and never re-verified, and a run that had already succeeded reported a failure.
# The marker alone is not trusted: the property is checked below, and a marker with no
# memoryCoreSplit is still refused.
# A stock builder body that survives the substitution below is the real test, so the early exit
# only reports success when NOTHING stock is left. It cannot refuse on a stock body either: that
# state is exactly what the anchors below are for. Measured 2026-11-28 — a chunk carrying the team
# builder patched and the managed builder stock reported `applied` and kept enumerating.
_STOCK_BODIES = (
    "includeNoticeInBudget=false){const ordered=[...docs]",
    # 0.30.8 (measured 2026-12-20) added `skipped=[]` to the managed builder, and the SPLIT put
    # the enumeration in `buildManagedAutoMemoryIndexDetailed`. Without this literal the early
    # exit read `marker present + nothing stock` on a bundle whose managed builder was still
    # enumerating every note, printed "already corefilter", and WROTE NOTHING -- while the shell
    # printed "patched corefilter; syntax verified". A success message with no write, produced by
    # the check that exists to catch it.
    "includeNoticeInBudget=false,skipped=[]){const ordered=[...docs]",
    # 0.31.1 (measured 2026-12-24) adds `titlePolicy` as the FIFTH parameter of the detailed
    # builder and the FOURTH of the team builder. Same defect as the 0.30.8 line above it: with
    # neither literal here, a chunk whose managed builder still enumerated every note read
    # `marker present + nothing stock`, printed "already corefilter" and wrote nothing.
    'includeNoticeInBudget=false,skipped=[],titlePolicy="preserve"){const ordered=[...docs]',
    'function buildTeamAutoMemoryIndex(docs,omitted=[],skipped=[],titlePolicy="preserve")',
    "function buildTeamAutoMemoryIndex(docs,omitted=[]){return assembleIndex",
    "function buildManagedAutoMemoryIndex(docs,_metadata,omitted=[]){",
)
if marker in src and not any(b in src for b in _STOCK_BODIES):
    if src.count("function memoryCoreSplit(") == 1:
        print("  already  corefilter")
        raise SystemExit(0)
    raise SystemExit("refusing to patch: the corefilter marker is present but memoryCoreSplit is not")

# The two stock builders, byte-for-byte as 0.26.8 ships them. Each must match EXACTLY ONCE: a
# chunk carrying two copies is refused rather than half-patched, the same all-or-nothing rule the
# other hunks use.
STOCK_MANAGED = (
    "function buildManagedAutoMemoryIndex(docs,_metadata,omitted=[]){"
    "const ordered=[...docs].sort((a,b2)=>Number(isImportedMemoryDocument(a))"
    "-Number(isImportedMemoryDocument(b2)));"
    "const firstImported=ordered.findIndex(isImportedMemoryDocument);"
    "return assembleIndex(ordered.map(doc=>docIndexLine(doc)),"
    "describeScanOmissions(ordered,omitted),omitted.length,"
    "firstImported<0?0:firstImported)}"
    '__name(buildManagedAutoMemoryIndex,"buildManagedAutoMemoryIndex");'
)
STOCK_TEAM = (
    "function buildTeamAutoMemoryIndex(docs,omitted=[]){"
    "return assembleIndex(groupTeamDocsByDescription(docs).map(({primary,others})=>"
    "docIndexLine(primary,others)),describeScanOmissions(docs,omitted),omitted.length)}"
    '__name(buildTeamAutoMemoryIndex,"buildTeamAutoMemoryIndex");'
)

# 0.29.0 (measured 2026-11-28) added a FIFTH parameter, `includeNoticeInBudget`, to the managed
# builder. The 0.26.8 anchor above then matched nothing, `hits` stayed 0 for it, and — because the
# team anchor still matched — the hunk reported `applied` while the managed builder, which writes
# the user and project indexes, kept enumerating every note. Measured: memories/MEMORY.md listed
# 184 of 320 non-core entries AFTER the coreflag fix and a reload. Same class as the skipped
# coreflag hunk: an anchor that drifted, reported as success.
STOCK_MANAGED_029 = (
    "function buildManagedAutoMemoryIndex(docs,_metadata,omitted=[],includeNoticeInBudget=false){"
    "const ordered=[...docs].sort((a,b)=>Number(isImportedMemoryDocument(a))"
    "-Number(isImportedMemoryDocument(b)));"
    "const firstImported=ordered.findIndex(isImportedMemoryDocument);"
    "return assembleIndex(ordered.map(doc=>docIndexLine(doc)),"
    "describeScanOmissions(ordered,omitted),omitted.length,"
    "firstImported<0?0:firstImported,includeNoticeInBudget)}"
    '__name(buildManagedAutoMemoryIndex,"buildManagedAutoMemoryIndex");'
)

# 0.30.1 (measured 2026-12-15) added a SIXTH parameter, `skipped=[]`, and threads it to
# assembleIndex. Both builders changed at once, so both 0.29 anchors matched nothing and the
# hunk reported `corefilter: stock` on every 0.30.1 tree -- the 30-minute self-heal then refused
# with "no known auto-memory index builder body (UNKNOWN shape)" and had failed on every tick
# since Dec 07 00:47:42. Byte-for-byte from chunk-RY3XCV7P.js. `skipped` is PRESERVED into
# assembleIndex as the sixth argument rather than dropped: it is upstream's own scan-omission
# channel, and discarding it would silently re-introduce the omission the array reports.
STOCK_MANAGED_0301 = (
    "function buildManagedAutoMemoryIndex(docs,_metadata,omitted=[],includeNoticeInBudget=false,skipped=[]){"
    "const ordered=[...docs].sort((a,b)=>Number(isImportedMemoryDocument(a))"
    "-Number(isImportedMemoryDocument(b)));"
    "const firstImported=ordered.findIndex(isImportedMemoryDocument);"
    "return assembleIndex(ordered.map(doc=>docIndexLine(doc)),"
    "describeScanOmissions(ordered,omitted),omitted.length,"
    "firstImported<0?0:firstImported,includeNoticeInBudget,skipped)}"
    '__name(buildManagedAutoMemoryIndex,"buildManagedAutoMemoryIndex");'
)
STOCK_TEAM_0301 = (
    "function buildTeamAutoMemoryIndex(docs,omitted=[],skipped=[]){"
    "return assembleIndex(groupTeamDocsByDescription(docs).map(({primary,others})=>"
    "docIndexLine(primary,others)),describeScanOmissions(docs,omitted),omitted.length,0,false,skipped)}"
    '__name(buildTeamAutoMemoryIndex,"buildTeamAutoMemoryIndex");'
)

# 0.30.8 (measured 2026-12-20) SPLIT the managed builder in two: `buildManagedAutoMemoryIndex` is
# now a one-line wrapper and the enumeration moved into `buildManagedAutoMemoryIndexDetailed`,
# which also returns the window's CHARACTER COUNT and the omitted paths. Two consequences, both
# measured on the same bundle:
#
#   1. The team anchor still matched, so `--check` read `corefilter: applied` while the managed
#      builder -- the one that writes the user and project indexes -- enumerated EVERY note. The
#      2026-11-28 incident in a new shape: one builder patched, the other stock, reported green.
#   2. The new one-line wrapper matched STOCK_MANAGED_0301's PREFIX, so the no-overwrite guard
#      fired and the MANAGED hunk could not apply at all.
#
# The detailed body is a full literal, never a substring of the wrapper, so listing it here
# cannot shadow the older anchor.
STOCK_MANAGED_0308 = (
    "function buildManagedAutoMemoryIndexDetailed(docs,omitted=[],includeNoticeInBudget=false,skipped=[]){"
    "const ordered=[...docs].sort((a,b)=>Number(isImportedMemoryDocument(a))"
    "-Number(isImportedMemoryDocument(b)));"
    "const firstImported=ordered.findIndex(isImportedMemoryDocument);"
    "const assembled=assembleIndexDetailed(ordered.map(doc=>docIndexLine(doc)),"
    "describeScanOmissions(ordered,omitted),omitted.length,"
    "firstImported<0?0:firstImported,includeNoticeInBudget,skipped);"
    "const omittedPaths=[...assembled.droppedIndices.map(index=>ordered[index].relativePath),"
    "...omitted.map(doc=>doc.relativePath)];"
    "return{content:assembled.content,indexChars:assembled.content.length,omittedPaths}}"
    '__name(buildManagedAutoMemoryIndexDetailed,"buildManagedAutoMemoryIndexDetailed");'
)

# CLI 0.25.1's builders, byte-for-byte. A DIFFERENT SHAPE, not a variant of the above: 0.25.1
# has no `omitted` parameter, no `isImportedMemoryDocument` and no `describeScanOmissions`, and
# its `assembleIndex` takes ONE argument. Measured 2026-11-17: the global npm CLI on this box is
# 0.25.1, so the 0.26.8 anchors above matched nothing and the whole copy was refused as
# "UNKNOWN shape" — the corefilter hunk could not be applied to it at all.
STOCK_MANAGED_0251 = (
    "function buildManagedAutoMemoryIndex(docs,_metadata){"
    "return assembleIndex(docs.map(doc=>docIndexLine(doc)))}"
)
STOCK_TEAM_0251 = (
    "function buildTeamAutoMemoryIndex(docs){"
    "return assembleIndex(groupTeamDocsByDescription(docs).map(({primary,others})=>"
    "docIndexLine(primary,others)))}"
)

HELPERS = (
    "function memoryCoreStoreDir(docs){"
    "if(docs.length===0){return\"\"}"
    "const rel=docs[0].relativePath||\"\";const abs=docs[0].filePath||\"\";"
    "if(!rel||!abs.endsWith(rel)){return\"\"}"
    "const dir=abs.slice(0,abs.length-rel.length).replace(/\\/+$/,\"\");"
    "return dir||\"/\"}"
    '__name(memoryCoreStoreDir,"memoryCoreStoreDir");'
    "function memoryCoreSplit(docs){"
    "const core=docs.filter(doc=>doc.core===true);"
    "const fallback=core.length===0&&docs.length>0;"
    "const hidden=fallback?[]:docs.filter(doc=>doc.core!==true);"
    "return{core,hidden,fallback}}"
    '__name(memoryCoreSplit,"memoryCoreSplit");'
    "function memoryCoreFallbackNotice(docs){"
    "return`\\n\\n> WARNING: no note in ${memoryCoreStoreDir(docs)} carries index: core, so this "
    "catalog is a FULL ENUMERATION. Mark the durable notes with index: core and rebuild the "
    "index.`}"
    '__name(memoryCoreFallbackNotice,"memoryCoreFallbackNotice");'
    "function memoryCorePointerLine(docs,more){"
    "return`${more} more notes in ${memoryCoreStoreDir(docs)} \\u2014 find them with: "
    "rg -li '<term>'`}"
    '__name(memoryCorePointerLine,"memoryCorePointerLine");'
)

NEW_MANAGED = (
    "function buildManagedAutoMemoryIndex(docs,_metadata,omitted=[]){"
    "/*" + marker + "*/"
    "const{core,hidden,fallback}=memoryCoreSplit(docs);"
    "const emit=fallback?docs:core;"
    "const ordered=[...emit].sort((a,b)=>Number(isImportedMemoryDocument(a))"
    "-Number(isImportedMemoryDocument(b)));"
    "const firstImported=ordered.findIndex(isImportedMemoryDocument);"
    "const content=assembleIndex(ordered.map(doc=>docIndexLine(doc)),"
    "describeScanOmissions(docs,omitted),omitted.length,"
    "firstImported<0?0:firstImported);"
    "if(fallback){return content+memoryCoreFallbackNotice(docs)}"
    "const more=hidden.length+omitted.length;"
    "return more>0?content+\"\\n\\n\"+memoryCorePointerLine(docs,more):content}"
    '__name(buildManagedAutoMemoryIndex,"buildManagedAutoMemoryIndex");'
)
NEW_TEAM = (
    "function buildTeamAutoMemoryIndex(docs,omitted=[]){"
    "/*" + marker + "*/"
    "const{core,hidden,fallback}=memoryCoreSplit(docs);"
    "const emit=fallback?docs:core;"
    "const content=assembleIndex(groupTeamDocsByDescription(emit).map(({primary,others})=>"
    "docIndexLine(primary,others)),describeScanOmissions(docs,omitted),omitted.length);"
    "if(fallback){return content+memoryCoreFallbackNotice(docs)}"
    "const more=hidden.length+omitted.length;"
    "return more>0?content+\"\\n\\n\"+memoryCorePointerLine(docs,more):content}"
    '__name(buildTeamAutoMemoryIndex,"buildTeamAutoMemoryIndex");'
)

# The 0.30.1 patched forms: the same PROPERTY as NEW_MANAGED_029, with upstream's sixth
# parameter `skipped` carried through to assembleIndex rather than dropped.
NEW_MANAGED_0301 = (
    "function buildManagedAutoMemoryIndex(docs,_metadata,omitted=[],includeNoticeInBudget=false,skipped=[]){"
    "/*" + marker + "*/"
    "const{core,hidden,fallback}=memoryCoreSplit(docs);"
    "const emit=fallback?docs:core;"
    "const ordered=[...emit].sort((a,b)=>Number(isImportedMemoryDocument(a))"
    "-Number(isImportedMemoryDocument(b)));"
    "const firstImported=ordered.findIndex(isImportedMemoryDocument);"
    "const content=assembleIndex(ordered.map(doc=>docIndexLine(doc)),"
    "describeScanOmissions(docs,omitted),omitted.length,"
    "firstImported<0?0:firstImported,includeNoticeInBudget,skipped);"
    "if(fallback){return content+memoryCoreFallbackNotice(docs)}"
    "const more=hidden.length+omitted.length;"
    "return more>0?content+\"\\n\\n\"+memoryCorePointerLine(docs,more):content}"
    '__name(buildManagedAutoMemoryIndex,"buildManagedAutoMemoryIndex");'
)
NEW_TEAM_0301 = (
    "function buildTeamAutoMemoryIndex(docs,omitted=[],skipped=[]){"
    "/*" + marker + "*/"
    "const{core,hidden,fallback}=memoryCoreSplit(docs);"
    "const emit=fallback?docs:core;"
    "const content=assembleIndex(groupTeamDocsByDescription(emit).map(({primary,others})=>"
    "docIndexLine(primary,others)),describeScanOmissions(docs,omitted),omitted.length,0,false,skipped);"
    "if(fallback){return content+memoryCoreFallbackNotice(docs)}"
    "const more=hidden.length+omitted.length;"
    "return more>0?content+\"\\n\\n\"+memoryCorePointerLine(docs,more):content}"
    '__name(buildTeamAutoMemoryIndex,"buildTeamAutoMemoryIndex");'
)

# The 0.25.1 patched forms. Same PROPERTY as NEW_MANAGED/NEW_TEAM — emit only core notes, add
# the fallback notice, add the pointer — expressed against 0.25.1's one-argument assembleIndex
# and its absent scan-omission helpers. `omitted` does not exist there, so `more` is the hidden
# count alone; inventing an omitted term would reference a variable the bundle never defines.
NEW_MANAGED_0251 = (
    "function buildManagedAutoMemoryIndex(docs,_metadata){"
    "/*" + marker + "*/"
    "const{core,hidden,fallback}=memoryCoreSplit(docs);"
    "const emit=fallback?docs:core;"
    "const content=assembleIndex(emit.map(doc=>docIndexLine(doc)));"
    "if(fallback){return content+memoryCoreFallbackNotice(docs)}"
    "const more=hidden.length;"
    "return more>0?content+\"\\n\\n\"+memoryCorePointerLine(docs,more):content}"
)
NEW_MANAGED_029 = (
    "function buildManagedAutoMemoryIndex(docs,_metadata,omitted=[],includeNoticeInBudget=false){"
    "/*" + marker + "*/"
    "const{core,hidden,fallback}=memoryCoreSplit(docs);"
    "const emit=fallback?docs:core;"
    "const ordered=[...emit].sort((a,b)=>Number(isImportedMemoryDocument(a))"
    "-Number(isImportedMemoryDocument(b)));"
    "const firstImported=ordered.findIndex(isImportedMemoryDocument);"
    "const content=assembleIndex(ordered.map(doc=>docIndexLine(doc)),"
    "describeScanOmissions(docs,omitted),omitted.length,"
    "firstImported<0?0:firstImported,includeNoticeInBudget);"
    "if(fallback){return content+memoryCoreFallbackNotice(docs)}"
    "const more=hidden.length+omitted.length;"
    "return more>0?content+\"\\n\\n\"+memoryCorePointerLine(docs,more):content}"
    '__name(buildManagedAutoMemoryIndex,"buildManagedAutoMemoryIndex");'
)
NEW_TEAM_0251 = (
    "function buildTeamAutoMemoryIndex(docs){"
    "/*" + marker + "*/"
    "const{core,hidden,fallback}=memoryCoreSplit(docs);"
    "const emit=fallback?docs:core;"
    "const content=assembleIndex(groupTeamDocsByDescription(emit).map(({primary,others})=>"
    "docIndexLine(primary,others)));"
    "if(fallback){return content+memoryCoreFallbackNotice(docs)}"
    "const more=hidden.length;"
    "return more>0?content+\"\\n\\n\"+memoryCorePointerLine(docs,more):content}"
)

# 0.30.2/0.30.3 (measured 2026-12-15T22:36Z, and again 2026-12-16T00:1xZ after the companion
# auto-updated a SECOND time in one evening): a SIXTH parameter, `skipped=[]`, on the managed
# builder, and a THIRD, `skipped=[]`, on the team builder. Identical class to the 0.29.0 widening
# above -- every earlier anchor matched nothing, hits stayed 0 for this chunk, and the hunk
# reported `corefilter: stock` on the bundle VS Code actually loads while the patched 0.30.0 tree
# sat marked obsolete. Measured before writing this pair: the live chunk is 69,848 bytes and
# byte-identical between 0.30.2 and 0.30.3, so ONE pair serves both.
# The patched forms mirror NEW_MANAGED_029/NEW_TEAM_0251 exactly (same memoryCoreSplit, same
# zero-core fallback, same single pointer line) and differ ONLY by threading `skipped` through to
# assembleIndex, which is what makes the filter survive the new arity.
STOCK_MANAGED_030 = (
    "function buildManagedAutoMemoryIndex(docs,_metadata,omitted=[],includeNoticeInBudget=false,skipped=[]){"
    "const ordered=[...docs].sort((a,b)=>Number(isImportedMemoryDocument(a))"
    "-Number(isImportedMemoryDocument(b)));"
    "const firstImported=ordered.findIndex(isImportedMemoryDocument);"
    "return assembleIndex(ordered.map(doc=>docIndexLine(doc)),"
    "describeScanOmissions(ordered,omitted),omitted.length,"
    "firstImported<0?0:firstImported,includeNoticeInBudget,skipped)}"
    '__name(buildManagedAutoMemoryIndex,"buildManagedAutoMemoryIndex");'
)
STOCK_TEAM_030 = (
    "function buildTeamAutoMemoryIndex(docs,omitted=[],skipped=[]){"
    "return assembleIndex(groupTeamDocsByDescription(docs).map(({primary,others})=>"
    "docIndexLine(primary,others)),describeScanOmissions(docs,omitted),omitted.length,0,false,skipped)}"
    '__name(buildTeamAutoMemoryIndex,"buildTeamAutoMemoryIndex");'
)
NEW_MANAGED_030 = (
    "function buildManagedAutoMemoryIndex(docs,_metadata,omitted=[],includeNoticeInBudget=false,skipped=[]){"
    "/*" + marker + "*/"
    "const{core,hidden,fallback}=memoryCoreSplit(docs);"
    "const emit=fallback?docs:core;"
    "const ordered=[...emit].sort((a,b)=>Number(isImportedMemoryDocument(a))"
    "-Number(isImportedMemoryDocument(b)));"
    "const firstImported=ordered.findIndex(isImportedMemoryDocument);"
    "const content=assembleIndex(ordered.map(doc=>docIndexLine(doc)),"
    "describeScanOmissions(docs,omitted),omitted.length,"
    "firstImported<0?0:firstImported,includeNoticeInBudget,skipped);"
    "if(fallback){return content+memoryCoreFallbackNotice(docs)}"
    "const more=hidden.length+omitted.length;"
    "return more>0?content+\"\\n\\n\"+memoryCorePointerLine(docs,more):content}"
    '__name(buildManagedAutoMemoryIndex,"buildManagedAutoMemoryIndex");'
)
NEW_TEAM_030 = (
    "function buildTeamAutoMemoryIndex(docs,omitted=[],skipped=[]){"
    "/*" + marker + "*/"
    "const{core,hidden,fallback}=memoryCoreSplit(docs);"
    "const emit=fallback?docs:core;"
    "const content=assembleIndex(groupTeamDocsByDescription(emit).map(({primary,others})=>"
    "docIndexLine(primary,others)),describeScanOmissions(docs,omitted),omitted.length,0,false,skipped);"
    "if(fallback){return content+memoryCoreFallbackNotice(docs)}"
    "const more=hidden.length;"
    "return more>0?content+\"\\n\\n\"+memoryCorePointerLine(docs,more):content}"
    '__name(buildTeamAutoMemoryIndex,"buildTeamAutoMemoryIndex");'
)

# 0.31.1 (measured 2026-12-24) MERGED the split back into one chunk and added `titlePolicy` to
# the line builder and to all three builders. Measured on chunk-JN6JZX63.js of the live 0.31.1
# companion: the managed builder reads
# `buildManagedAutoMemoryIndexDetailed(docs,omitted=[],includeNoticeInBudget=false,skipped=[],titlePolicy="preserve")`
# and threads the policy into `docIndexLine(doc,[],titlePolicy)`; the team builder takes it as a
# FOURTH parameter. No 0.30.8 anchor matched, so the hunk reported `corefilter: stock` and the
# apply refused the chunk with "no known auto-memory index builder body (UNKNOWN shape)".
# `titlePolicy` is PRESERVED into docIndexLine exactly as upstream passes it: it selects whether
# the title is fitted to the line, and dropping it would silently change the caller's rendering.
STOCK_MANAGED_0311 = (
    "function buildManagedAutoMemoryIndexDetailed(docs,omitted=[],includeNoticeInBudget=false,skipped=[],"
    'titlePolicy="preserve"){'
    "const ordered=[...docs].sort((a,b)=>Number(isImportedMemoryDocument(a))"
    "-Number(isImportedMemoryDocument(b)));"
    "const firstImported=ordered.findIndex(isImportedMemoryDocument);"
    "const assembled=assembleIndexDetailed(ordered.map(doc=>docIndexLine(doc,[],titlePolicy)),"
    "describeScanOmissions(ordered,omitted),omitted.length,"
    "firstImported<0?0:firstImported,includeNoticeInBudget,skipped);"
    "const omittedPaths=[...assembled.droppedIndices.map(index=>ordered[index].relativePath),"
    "...omitted.map(doc=>doc.relativePath)];"
    "return{content:assembled.content,indexChars:assembled.content.length,omittedPaths}}"
    '__name(buildManagedAutoMemoryIndexDetailed,"buildManagedAutoMemoryIndexDetailed");'
)
STOCK_TEAM_0311 = (
    'function buildTeamAutoMemoryIndex(docs,omitted=[],skipped=[],titlePolicy="preserve"){'
    "return assembleIndex(groupTeamDocsByDescription(docs).map(({primary,others})=>"
    "docIndexLine(primary,others,titlePolicy)),describeScanOmissions(docs,omitted),omitted.length,0,false,skipped)}"
    '__name(buildTeamAutoMemoryIndex,"buildTeamAutoMemoryIndex");'
)
NEW_MANAGED_0311 = (
    "function buildManagedAutoMemoryIndexDetailed(docs,omitted=[],includeNoticeInBudget=false,skipped=[],"
    'titlePolicy="preserve"){'
    "/*" + marker + "*/"
    "const{core,hidden,fallback}=memoryCoreSplit(docs);"
    "const emit=fallback?docs:core;"
    "const ordered=[...emit].sort((a,b)=>Number(isImportedMemoryDocument(a))"
    "-Number(isImportedMemoryDocument(b)));"
    "const firstImported=ordered.findIndex(isImportedMemoryDocument);"
    "const assembled=assembleIndexDetailed(ordered.map(doc=>docIndexLine(doc,[],titlePolicy)),"
    "describeScanOmissions(docs,omitted),omitted.length,"
    "firstImported<0?0:firstImported,includeNoticeInBudget,skipped);"
    "const omittedPaths=[...assembled.droppedIndices.map(index=>ordered[index].relativePath),"
    "...omitted.map(doc=>doc.relativePath)];"
    "if(fallback){const content=assembled.content+memoryCoreFallbackNotice(docs);"
    "return{content,indexChars:content.length,omittedPaths}}"
    "const more=hidden.length+omitted.length;"
    "const content=more>0?assembled.content+\"\\n\\n\"+memoryCorePointerLine(docs,more):assembled.content;"
    "return{content,indexChars:content.length,omittedPaths}}"
    '__name(buildManagedAutoMemoryIndexDetailed,"buildManagedAutoMemoryIndexDetailed");'
)
NEW_TEAM_0311 = (
    'function buildTeamAutoMemoryIndex(docs,omitted=[],skipped=[],titlePolicy="preserve"){'
    "/*" + marker + "*/"
    "const{core,hidden,fallback}=memoryCoreSplit(docs);"
    "const emit=fallback?docs:core;"
    "const content=assembleIndex(groupTeamDocsByDescription(emit).map(({primary,others})=>"
    "docIndexLine(primary,others,titlePolicy)),describeScanOmissions(docs,omitted),omitted.length,0,false,skipped);"
    "if(fallback){return content+memoryCoreFallbackNotice(docs)}"
    "const more=hidden.length+omitted.length;"
    "return more>0?content+\"\\n\\n\"+memoryCorePointerLine(docs,more):content}"
    '__name(buildTeamAutoMemoryIndex,"buildTeamAutoMemoryIndex");'
)

NEW_MANAGED_0308 = (
    "function buildManagedAutoMemoryIndexDetailed(docs,omitted=[],includeNoticeInBudget=false,skipped=[]){"
    "/*" + marker + "*/"
    "const{core,hidden,fallback}=memoryCoreSplit(docs);"
    "const emit=fallback?docs:core;"
    "const ordered=[...emit].sort((a,b)=>Number(isImportedMemoryDocument(a))"
    "-Number(isImportedMemoryDocument(b)));"
    "const firstImported=ordered.findIndex(isImportedMemoryDocument);"
    "const assembled=assembleIndexDetailed(ordered.map(doc=>docIndexLine(doc)),"
    "describeScanOmissions(docs,omitted),omitted.length,"
    "firstImported<0?0:firstImported,includeNoticeInBudget,skipped);"
    # indexChars and omittedPaths are the DETAILED contract's own return members: the wrapper
    # publishes them and callers read them, so dropping them would turn the core filter into a
    # silent breaking change of the builder's API.
    "const omittedPaths=[...assembled.droppedIndices.map(index=>ordered[index].relativePath),"
    "...omitted.map(doc=>doc.relativePath)];"
    "if(fallback){const content=assembled.content+memoryCoreFallbackNotice(docs);"
    "return{content,indexChars:content.length,omittedPaths}}"
    "const more=hidden.length+omitted.length;"
    "const content=more>0?assembled.content+\"\\n\\n\"+memoryCorePointerLine(docs,more):assembled.content;"
    "return{content,indexChars:content.length,omittedPaths}}"
    '__name(buildManagedAutoMemoryIndexDetailed,"buildManagedAutoMemoryIndexDetailed");'
)

hits = 0
for stock, new in ((STOCK_MANAGED_0311, NEW_MANAGED_0311), (STOCK_TEAM_0311, NEW_TEAM_0311),
                   (STOCK_MANAGED_0308, NEW_MANAGED_0308),
                   (STOCK_MANAGED_030, NEW_MANAGED_030), (STOCK_TEAM_030, NEW_TEAM_030),
                   (STOCK_MANAGED_0301, NEW_MANAGED_0301),
                   (STOCK_TEAM_0301, NEW_TEAM_0301),
                   (STOCK_MANAGED_029, NEW_MANAGED_029),
                   (STOCK_MANAGED, NEW_MANAGED), (STOCK_TEAM, NEW_TEAM),
                   (STOCK_MANAGED_0251, NEW_MANAGED_0251), (STOCK_TEAM_0251, NEW_TEAM_0251)):
    n = src.count(stock)
    if n == 0:
        continue
    if n != 1:
        raise SystemExit(f"refusing to patch: a builder anchor occurs {n} times (expected 1)")
    src = src.replace(stock, new)
    hits += 1

if hits == 0:
    raise SystemExit("refusing to patch: no known auto-memory index builder body (UNKNOWN shape)")

# The helpers are defined ONCE, immediately before the first builder that uses them, so the
# pointer and the fallback cannot drift between the managed and the team builder. Located by the
# MARKER rather than by a builder signature, because the signature differs per CLI version
# (0.26.8 carries `omitted=[]`, 0.25.1 does not) and a signature search silently missed 0.25.1.
first = src.find("/*" + marker + "*/")
if first < 0:
    raise SystemExit("refusing to patch: the patched builders are not found in the result")
# THE HELPERS MAY ALREADY BE HERE.  A half-patched chunk (0.29.0 ships the team builder
# patched and the managed builder stock) has them from the earlier patch, and inserting them
# again produced TWO `function memoryCoreSplit(` definitions -- which the post-condition below
# then refused, so the chunk could never be completed by any number of runs.  Measured
# 2026-11-28: the 15:47 self-heal failed on exactly this file for exactly this reason.
if "function memoryCoreSplit(" not in src:
    first = src.rfind("function build", 0, first)
    if first < 0:
        raise SystemExit("refusing to patch: the patched builder's function head is not found")
    src = src[:first] + HELPERS + src[first:]

# Post-conditions: the property, not the marker. Both builders must route through
# memoryCoreSplit; the helper set must exist exactly once; the stock enumeration must be gone from
# BOTH builders; and docIndexLine must be untouched (recall and search still see every note).
if src.count("function memoryCoreSplit(") != 1:
    raise SystemExit("refusing to patch: memoryCoreSplit is not defined exactly once in the result")
# One pointer call per builder this chunk actually carries, plus the definition. A chunk with
# only the managed builder (the 0.25.0 fixture, and any bundle that ships one) legitimately has
# two, so a fixed `>= 3` refused a correct patch — measured 2026-11-17.
if src.count("memoryCorePointerLine(") < hits + 1:
    raise SystemExit("refusing to patch: the pointer line is not wired into every patched builder")
for stock in (STOCK_MANAGED_0311, STOCK_TEAM_0311,
              STOCK_MANAGED_0308, STOCK_MANAGED_030, STOCK_TEAM_030, STOCK_MANAGED_0301, STOCK_TEAM_0301,
              STOCK_MANAGED_029, STOCK_MANAGED, STOCK_TEAM,
              STOCK_MANAGED_0251, STOCK_TEAM_0251):
    if stock in src:
        raise SystemExit("refusing to patch: a stock builder body is still present in the result")
if src.count("function docIndexLine") != 1:
    raise SystemExit("refusing to patch: the docIndexLine definition count is not 1 in the result")
if marker not in src:
    raise SystemExit("refusing to patch: the core-filter marker is absent from the result")

p.write_text(src, encoding="utf-8")
PY
    then
        echo "  MISMATCH $name - a builder anchor did not match; the chunk is UNCHANGED (backup kept)" >&2
        rc=1
        continue
    fi

    if node --check "$f"; then
        echo "  patched  corefilter ($name; syntax verified)"
    else
        echo "  BROKEN   $name - rolling back from ${backup/#$HOME/~}" >&2
        cp -p "$backup" "$f"
        rc=1
    fi
done

# ------------------------------------------------------------------------------
# Hunk 9 (hostcap): the HOST bundle's own index caps.
#
# `dist/extension.cjs` sits ONE LEVEL ABOVE the chunk dirs the globs above reach, so nothing here
# ever selected it. Measured 2026-11-28: it carries a SECOND copy of the writer (`cts`/`vdt`) whose
# caps are hardcoded at n=200 / r=25e3, reached by BOTH routes -- `vdt`'s defaults AND `cts`'s first
# call `vdt(t,r)`, which passes only `r` and so falls through to those defaults. Patching only the
# defaults is INERT, because the call site supplies them explicitly.
#
# THE TARGET IS FOUND BY WHAT IT RENDERS, not by its name and not by a base64 of one build's
# minified text.  The two former constants here (`cts` and its patched form) are deleted, not
# kept: the v23 rewrite replaced their only consumer, so shellcheck's SC2034 was reporting real
# dead code rather than a false positive, and an unused anchor is an anchor nobody re-verifies.
# Individual strings are still not unique in this 21 MB file -- measured 2026-11-28, the stock
# `(limit: ${200})` line occurs TWICE and `slice(0,200)` more often -- so the apply locates the
# entries-limit line, walks back to its enclosing `function`, brace-walks that body, and rewrites
# only the caps inside it, refusing if a stock cap survives.
# ------------------------------------------------------------------------------

host_files=()
for d in "${chunk_dirs[@]}"; do
    # .../dist/qwen-cli/chunks -> .../dist/extension.cjs
    host="${d%/qwen-cli/chunks}/extension.cjs"
    [[ -f "$host" ]] && host_files+=("$host")
done

for f in "${host_files[@]}"; do
    name="${f/#$HOME/~}"

    # Three states, read from the property rather than the marker alone: the patched call site is
    # `vdt(t,r,500,256000)`, the stock one is `vdt(t,r)`. A marker without the call site is a
    # counterfeit receipt -- the exact shape that made the defaults-only patch look applied.
    # Read the state from the CAPS the renderer actually applies, never from a minified name or a
    # marker.  Measured 2026-11-28: the name-keyed test above called a correctly patched bundle
    # `UNKNOWN` on the Windows copy because its identifiers differ (`Hrs`/`hrn` for `cts`/`vdt`),
    # and would equally have called an unpatched one `applied` had the marker survived a reinstall.
    # Two literals, both inside the 200-entry renderer, answer the only question that matters.
    st_host="UNKNOWN"
    if grep -qF 't.slice(0,500)' "$f"; then
        if grep -qF 't.slice(0,200)' "$f"; then
            st_host="counterfeit"     # both caps present: a half-rewritten file
        elif grep -qF ',198,256000-' "$f"; then
            # The byte cap moved and the ENTRY cap did not: v23 dropped that rewrite, so every
            # bundle it marked `applied` shipped in exactly this state (measured 2026-11-30 on
            # both 0.29.1 copies).  Reading that as `applied` is why nothing ever revisited them.
            st_host="counterfeit"
        elif grep -qF ',198,25e3-' "$f"; then
            # Byte cap still stock on this route: the earliest half-patch, and the one v23 fixed.
            st_host="counterfeit"
        else
            st_host="applied"
        fi
    elif grep -qF 't.slice(0,200)' "$f"; then
        if grep -qF 'qwen-memory-index-hostcap' "$f"; then
            st_host="counterfeit"     # a receipt for a rewrite that is not there
        else
            st_host="stock"
        fi
    fi

    if [[ "$st_host" == "UNKNOWN" ]]; then
        echo "  NEEDS    $name (hostcap: UNKNOWN — neither the stock nor the patched call site is present)" >&2
        rc=1
        continue
    fi
    if [[ "$st_host" == "applied" ]]; then
        echo "  ok       $name (hostcap: applied)"
        continue
    fi
    if (( check_only )); then
        echo "  NEEDS    $name (hostcap: $st_host)" >&2
        rc=1
        continue
    fi

    backup="$f.orig-hostcap"
    if [[ ! -f "$backup" ]]; then
        cp -p "$f" "$backup"
        echo "  backup   ${backup/#$HOME/~}"
    fi

    if ! env PYTHONPATH= python3 - "$f" <<'HOSTCAP'
import pathlib, re, sys
p = pathlib.Path(sys.argv[1])
src = p.read_text(encoding="utf-8")

# FIND THE FUNCTION BY ITS SHAPE, NOT BY ITS NAME.
#
# v19 carried this as a base64 whole-function anchor naming `cts` and `vdt`.  Measured 2026-11-28 on
# the Windows 0.28.6 copy: the SAME function ships as `Hrs(t,e="",n=0,r=0)` calling `hrn(t,r)` --
# different minified identifiers, four parameters instead of five, and `c>25e3` where the anchor
# expected `u>256000`.  The anchor therefore matched nothing, reported `hostcap: UNKNOWN`, and the
# self-heal unit exited 1 every tick from 19:47 onward.  Minified names are not a property of this
# code; they are an artefact of one build.
#
# What IS a property: a function that renders an index with a 200-entry cap and a 25e3 unit cap.
# Locate it by that body, then rewrite ONLY the cap literals.  The literals themselves are not
# unique in a 21 MB bundle, so the substitution is scoped to the matched function's text, never the
# whole file -- `(limit: ${200})` occurs twice and `slice(0,200)` eighteen times file-wide.
# The 200-cap lives TWO places: the RENDERER's arguments and the SPLITTER it calls, whose own
# signature is `function X(t,e=0){let n=t.slice(0,200),r=t.slice(200)`.  My first attempt matched
# only a renderer containing `slice(0,200)` and therefore matched NOTHING -- found by running it
# against a COPY of the bundle before the live file, which is the only reason it did not ship.
# Anchor on the renderer by what it RENDERS: the entries-limit line is unique to it.
# `[^)]{0,60}` was the first attempt and matched NOTHING: the parameter list contains a
# DEFAULT STRING with no parens but the body's first statement follows a `)`, and the renderer's
# own head is `(t,e="",n=0,r=0)`.  Bracket the search on the literal instead of trying to describe
# the signature -- the entries-limit line occurs ONCE in this 21 MB bundle, which the copy run
# confirmed, so the enclosing function can be recovered by scanning backwards for `function`.
# Both spellings, because the anchor must survive its own work: the rewrite below replaces this
# exact string with the 500 form, so a SECOND run found zero renderers and refused `a renderer was
# found but nothing changed` -- or, before that guard existed, raised `no 200-entry index renderer
# found in this bundle`.  The patcher is documented as re-runnable and a --check self-heal cron
# calls it after every CLI update, so "idempotent" is a property it needs, not a nicety.  The
# stock form is tried first so the 200-only assertion below still reflects the STOCK input.
LITERALS = ('entries (limit: ${200})', 'entries (limit: ${500})')
# The literal occurs MORE THAN ONCE, and that is correct rather than suspicious: measured
# 2026-11-28, this bundle carries TWO structurally identical renderers (`Hrs`/`hrn` and
# `uma`/`hkn`, 1106 bytes each, 5 25e3-caps apiece) -- one per code path. Patching one would leave
# the other writing at 25000, which is the half-patched state that made the defaults-only fix look
# applied. So patch EVERY occurrence, and require them all to verify.
# THE SPLITTER IS A SECOND TARGET, not part of the renderer.  Measured 2026-11-28: the renderer
# calls `X(t,r)` where `X` is `function X(t,e=0){let n=t.slice(0,200)...` carrying its OWN 200-line
# cap and THREE 25e3 caps.  Rewriting only the renderer moved the argument it passes and left the
# truncation itself intact -- the fix would have looked applied while the index still clipped.
# Anchor on `t.slice(0,200),` followed by `t.slice(200)`, which occurs once per splitter and nowhere
# else in the bundle.
# TWO SPLITTER SHAPES ship, and they are not variants of each other:
#   (a) caps INLINED -- `function X(t,e=0){let n=t.slice(0,200)...` with three literal 25e3
#       (the Windows 0.28.6 copy); rewrite the literals.
#   (b) caps as DEFAULTS -- `function X(t,e=0,n=200,r=25e3){...` whose body only ever uses `n`/`r`
#       (the Linux 0.29.0 copy); rewrite the DEFAULTS.  Here the renderer passes the caps
#       explicitly at its call site, so patching the body would be inert -- and patching only the
#       defaults would be inert where the caller supplies them.  Both routes are covered: the
#       renderer's own call site is rewritten above, and these defaults catch the other caller.
# The STOCK and PATCHED spellings both have to match, for the same reason LITERALS carries both:
# the rewrite below turns `,n=200,r=25e3` into `,n=500,r=256000` and `slice(0,200)` into
# `slice(0,500)`, so a pattern naming only the stock form cannot see a splitter that is ALREADY
# patched.  That is not hypothetical -- measured 2026-11-30, the self-heal run that repaired the
# 0.29.1 bundles refused all four with `no index splitter found -- refusing a renderer-only
# patch`, because its own earlier tick had rewritten the very shape it searches for.  The
# splitter is the one target whose absence is a refusal, so this made the repair path one-shot:
# the first tick patched, every later tick refused, and the bundle was left half-patched.
_CAPS = r'(?:,[a-zA-Z_$][\w$]*=(?:200|500),[a-zA-Z_$][\w$]*=(?:25e3|256000))?'
_BODY = r'\{(?:let [a-zA-Z_$][\w$]*=[a-zA-Z_$][\w$]*\.slice\(0,(?:200|500)\)|[^}]{0,40}slice\(0,n\))'
split_re = re.compile(
    r'function\s+[A-Za-z_$][\w$]*\([a-zA-Z_$][\w$]*,e=0' + _CAPS + r'\)'
    + _BODY + r'[\s\S]{0,600}?\}\}?'
)
split_spans = []
for m in split_re.finditer(src):
    depth, end = 0, None
    for k in range(m.start(), len(src)):
        if src[k] == '{':
            depth += 1
        elif src[k] == '}':
            depth -= 1
            if depth == 0:
                end = k + 1
                break
    if end is None:
        raise SystemExit("could not find the end of an index splitter's body")
    split_spans.append((m.start(), end))
if not split_spans:
    raise SystemExit("no index splitter found -- refusing a renderer-only patch")
for sfn, send in reversed(split_spans):
    sbody = src[sfn:send]
    snew = (sbody
        # shape (b): the cap DEFAULTS
        .replace(',n=200,r=25e3)', ',n=500,r=256000)')
        # shape (a): the inlined literals
        .replace('.length<=25e3', '.length<=256000')
        .replace('>25e3', '>256000')
        .replace('t.slice(0,200)', 't.slice(0,500)')
        .replace('[150,25e3]', '[150,256000]')
    )
    if '25e3' in snew:
        raise SystemExit("a stock 25e3 cap survived inside a rewritten splitter")
    if 'slice(0,200)' in snew:
        raise SystemExit("a stock 200-entry cap survived inside a rewritten splitter")
    src = src[:sfn] + snew + src[send:]
spans = []
seen_fn = set()
for literal in LITERALS:
    start = 0
    while True:
        lit_at = src.find(literal, start)
        if lit_at < 0:
            break
        fn_at = src.rfind('function ', 0, lit_at)
        if fn_at < 0:
            raise SystemExit("no enclosing function found before an entries-limit line")
        depth, end = 0, None
        for k in range(fn_at, len(src)):
            if src[k] == '{':
                depth += 1
            elif src[k] == '}':
                depth -= 1
                if depth == 0:
                    end = k + 1
                    break
        if end is None:
            raise SystemExit("could not find the end of an index renderer's body")
        # De-duplicated by the function's start offset: both spellings must resolve to the SAME
        # renderers, and a span collected twice would be spliced twice.
        if fn_at not in seen_fn:
            seen_fn.add(fn_at)
            spans.append((fn_at, end))
        start = lit_at + 1
if not spans:
    raise SystemExit("no 200-entry index renderer found in this bundle")
for fn_at, end in reversed(spans):
    body = src[fn_at:end]
    new_body = (body
        .replace('t.length>200&&', 't.length>500&&')
        .replace('(limit: ${200})', '(limit: ${500})')
        .replace('t.slice(0,200)', 't.slice(0,500)')
        # Every syntactic position the cap appears in, taken from the bundle rather than assumed:
        # `c>25e3&&u<=25e3`, `c>25e3?`, and the `${25e3}` render in the notice.  An earlier
        # attempt handled only the `&&` form and left `:c>25e3?` behind, which the survivor
        # assertion then caught -- that assertion is the reason this is right and not merely quiet.
        .replace('>25e3?', '>256000?')
        .replace('>25e3&&', '>256000&&')
        .replace('>=25e3', '>=256000')
        .replace('<=25e3', '<=256000')
        .replace('(limit: ${25e3})', '(limit: ${256000})')
        # A CALL-SITE BUDGET: `n_t(t,r,198,25e3-A.length-y.length-Yxn)` passes the REMAINING cap
        # after two measured deductions.  This is the fifth syntactic position the constant
        # appears in and the one no enumeration of the other four would have found -- it was
        # found by running the probe against the real 0.29.0 bundle after three green-on-copy
        # rounds.  Narrow by construction: only a literal `25e3` immediately followed by `-`.
        #
        # THE PAIRED ENTRY CAP IN THAT SAME CALL, and the reason it is rewritten FIRST: the third
        # argument is an ENTRY cap of 198 (the 200-line cap less the two the caller already
        # accounted for), so raising only the byte budget leaves the second route writing 198
        # lines -- patched by every marker this script writes, and still clipping.  v22 carried
        # this mapping inside a base64 whole-function literal; v23 replaced the literal with
        # per-constant rewrites and dropped it, so every bundle this script has since marked
        # `applied` (measured 2026-11-30 on 0.29.1: 2 x `,198,256000-`) clips at 198 while the
        # check reads green.  BOTH spellings of the following byte cap are matched, because a
        # bundle that already carries the raised byte cap and the stock ENTRY cap is exactly the
        # population v23 shipped (0.29.1); matching only the stock spelling would refuse those
        # files with "a stock 198-entry call-site cap survived", which is how this half was found.
        .replace(',198,25e3-', ',498,25e3-')
        .replace(',198,256000-', ',498,256000-')
        .replace('25e3-', '256000-')
    )
    if '25e3' in new_body:
        raise SystemExit("a stock 25e3 cap survived inside a rewritten function")
    if '>200&&' in new_body or 'slice(0,200)' in new_body:
        raise SystemExit("a stock 200-entry cap survived inside a rewritten function")
    # The second route's budget call, after both substitutions above.  A rewritten renderer that
    # still carries the stock 198 here is the half-patch this hunk exists to prevent, and it
    # would otherwise be reported as `patched` -- the byte cap moved, the entry cap did not.
    if ',198,' in new_body:
        raise SystemExit("a stock 198-entry call-site cap survived inside a rewritten function")
    if new_body == body:
        raise SystemExit("a renderer was found but nothing changed -- refusing a no-op")
    src = src[:fn_at] + new_body + src[end:]
p.write_text(src, encoding="utf-8")
HOSTCAP
    then
        echo "  MISMATCH $name - the host anchor did not match; the bundle is UNCHANGED (backup kept)" >&2
        rc=1
        continue
    fi

    if node --check "$f"; then
        echo "  patched  hostcap ($name; syntax verified)"
    else
        echo "  BROKEN   $name - rolling back from ${backup/#$HOME/~}" >&2
        cp -p "$backup" "$f"
        rc=1
    fi
done

if (( rc == 0 )); then
    echo "qwen-memory-index-patch: done. The Qwen CLI bundle is FOREIGN — a CLI/companion update reverts this; re-run this script (or let a --check self-heal cron do it) after any update."
fi
exit "$rc"
# end of file
