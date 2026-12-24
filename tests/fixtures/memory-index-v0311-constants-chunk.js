/* 0.31.1 CONSTANTS FIXTURE — the cap declarations the builder chunk IMPORTS.
 *
 * Measured 2026-12-24 from the live companion 0.31.1, `dist/qwen-cli/chunks/chunk-BU57OEGV.js`.
 * The three declarations below are that chunk's own lines, copied verbatim; the builder chunk
 * (`memory-index-v0311-chunk.js`) imports these names and declares none of them.
 *
 * WHY THE CASES NEED THIS FILE AT ALL: the patcher's cross-chunk post-condition refuses a run in
 * which a hunk has NO HOST anywhere on the box, and `n/a` is evidence-based — a hunk reads `n/a`
 * only where its construct is genuinely absent.  With the builder chunk alone, bytecap and
 * linecap are `n/a` everywhere and the apply exits 1 by design ("hunk bytes has no host on this
 * box").  That refusal is correct and is pinned by its own case; these cases need the pair, the
 * same way the 0.30.8 split cases do.
 *
 * The values are STOCK on purpose: 0.31.1 ships the raised pair only because a previous patcher
 * run raised them (the `.orig` beside the live file still reads 25e3/200), so a fixture that
 * started at 256000/500 would be asserting the patch's own output as its input.
 */
var MAX_INDEX_LINE_CHARS=150;
var MAX_INDEX_LINES=200;
var MAX_INDEX_CHARS=25e3;
/* The notice lines below are also verbatim from chunk-BU57OEGV.js, and they are LOAD-BEARING:
 * the byte-cap raise refuses a MAX_INDEX_CHARS chunk that carries neither this notice nor a
 * dropped-entry describer, because raising the cap without the never-shed-silently half would
 * trade one silent loss for another.  0.31.1 keeps them in the SAME chunk as the caps. */
var INDEX_TRUNCATION_NOTICE_START="\n\n> WARNING: MEMORY.md is too large; only part of it was written.";
var INDEX_SCAN_CAP_NOTICE_START="\n\n> WARNING: MEMORY.md does not list every topic file.";
var INDEX_TRUNCATION_WARNING=`${INDEX_TRUNCATION_NOTICE_START.trimStart()} Keep index entries concise and move detail into topic files.`;
var INDEX_TRUNCATION_NOTICE=`\n\n${INDEX_TRUNCATION_WARNING}`;
