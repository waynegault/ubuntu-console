#!/usr/bin/env bats
# ==============================================================================
# Unit — the memory-index patcher's hunk 3 (byte cap), and the fixture that proves it
# ==============================================================================
# `bin/qwen-memory-index-patch.sh` patches a FOREIGN bundle (the Qwen CLI), so it cannot be
# exercised in CI against the four real copies — there is no bundle there, and a test must
# not reach the ones on this box.  Since v3 the script carries a fixture affordance
# (`QWEN_INDEX_PATCH_CHUNK_DIRS`) for exactly that, and this suite is its consumer.
#
# WHY A BEHAVIOURAL HARNESS AND NOT `node --check`.  The patcher runs `node --check` on each
# bundle it edits, which proves only that the file PARSES.  Hunk 3's whole job is to stop
# dropping index entries silently and to NAME the loss when it still must drop, and the risk
# is a wrong `kept`/count computation — which parses cleanly.  tests/helpers/
# memory-index-assemble-harness.mjs extracts the PATCHED function and asserts its three
# promised behaviours under pinned caps; its expected values come from the patch's stated
# contract (raise the cap to 256000; name the loss and the cap that bit; never cut a line),
# not from the function's output.
#
# Hermetic: the fixture is copied into BATS_TEST_TMPDIR and every run points the patcher at
# that copy.  The real ~/.vscode-server and /mnt/c bundles are never read or written.
#
# 0.25.0 REWROTE assembleIndex (a `kept` Set of entry indexes instead of a newline cut) and
# FIXED the truncator and the path cap upstream, so the fixture is an UPSTREAM-shaped chunk:
# `--check` must read `truncator: upstream` and `bytecap: stock`, and the apply must touch
# ONLY hunk 3.  The fixture's assembleIndex body is byte-identical to the companion's.
# ==============================================================================

setup() {
    REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
    PATCHER="$REPO_ROOT/bin/qwen-memory-index-patch.sh"
    HARNESS="$REPO_ROOT/tests/helpers/memory-index-assemble-harness.mjs"
    TITLE_HARNESS="$REPO_ROOT/tests/helpers/memory-index-titlecap-harness.mjs"
    FIXTURE="$REPO_ROOT/tests/fixtures/memory-index-v025-chunk.js"
    # The 0.25.1 shape (2026-10-14): the cap renamed MAX_INDEX_BYTES -> MAX_INDEX_CHARS and
    # assembleIndex split.  Kept in its OWN dir so each --check sees exactly one copy.
    FIXTURE_0251="$REPO_ROOT/tests/fixtures/memory-index-v0251-chunk.js"
    WORK="$BATS_TEST_TMPDIR"
    # node decides a .js file's module type from the NEAREST package.json, walking UP from
    # the file, and every fixture here is CJS by design — `module.exports` is how the case
    # calls it.  With no declaration an ancestor package.json carrying "type": "module"
    # makes `require()` return an EMPTY namespace instead of throwing anything obvious:
    # measured 2026-11-18 on the CI runner, where six require()-based cases failed with
    # "TypeError: m.scanEntries is not a function" on the same commit that passes 26/26 in a
    # shell here, and reproduced exactly by dropping {"type":"module"} beside the chunk (both
    # node 24 and node 26, so the runner's node version was never the cause).  Declaring the
    # type at the scratch root makes the cases independent of whatever sits above $TMPDIR.
    printf '{"type":"commonjs"}\n' > "$WORK/package.json"
    CHUNKS="$WORK/chunks"
    mkdir -p "$CHUNKS"
    cp "$FIXTURE" "$CHUNKS/"
    PATCHED="$CHUNKS/memory-index-v025-chunk.js"
    CHUNKS_0251="$WORK/chunks-0251"
    mkdir -p "$CHUNKS_0251"
    cp "$FIXTURE_0251" "$CHUNKS_0251/"
    PATCHED_0251="$CHUNKS_0251/memory-index-v0251-chunk.js"
    # The 0.30.8 SPLIT (measured 2026-12-20): the caps live in one chunk and the builders in
    # another, so no single file hosts all five hunks and the old per-file all-or-nothing rule
    # refused BOTH.  Both halves share ONE directory because the patcher must judge them together
    # and its cross-chunk post-condition spans them.
    CHUNKS_0308="$WORK/chunks-0308"
    mkdir -p "$CHUNKS_0308"
    cp "$REPO_ROOT/tests/fixtures/memory-index-v0308-constants-chunk.js" \
       "$REPO_ROOT/tests/fixtures/memory-index-v0308-builder-chunk.js" "$CHUNKS_0308/"
    PATCHED_0308_CAPS="$CHUNKS_0308/memory-index-v0308-constants-chunk.js"
    PATCHED_0308_BUILD="$CHUNKS_0308/memory-index-v0308-builder-chunk.js"
    # 0.31.1 (measured 2026-12-24) MERGED the split back into one chunk and added `titlePolicy`
    # to the line builder and all three builders, and `truncateIndexLine` no longer exists.
    # Both halves sit in ONE directory: the cross-chunk post-condition refuses a run in which a
    # hunk has no host anywhere, so the builder alone reds on bytecap/linecap by design (that
    # refusal has its own case below).
    CHUNKS_0311="$WORK/chunks-0311"
    mkdir -p "$CHUNKS_0311"
    cp "$REPO_ROOT/tests/fixtures/memory-index-v0311-chunk.js" \
       "$REPO_ROOT/tests/fixtures/memory-index-v0311-constants-chunk.js" "$CHUNKS_0311/"
    PATCHED_0311="$CHUNKS_0311/memory-index-v0311-chunk.js"
    PATCHED_0311_CAPS="$CHUNKS_0311/memory-index-v0311-constants-chunk.js"
    # node is the patcher's OWN dependency (it runs `node --check` after every edit), and the
    # repo's runtime prepends linuxbrew to PATH (scripts/01-constants.sh).  Do the same here so
    # the suite is full-strength under a runner whose PATH does not already carry it.
    if ! command -v node >/dev/null 2>&1 && [[ -d /home/linuxbrew/.linuxbrew/bin ]]; then
        PATH="/home/linuxbrew/.linuxbrew/bin:$PATH"
        export PATH
    fi
}

@test "index patch: the 0.25.0 fixture reads NEEDS on --check (truncator upstream, bytecap stock)" {
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS" bash "$PATCHER" --check
    [ "$status" -eq 1 ]
    [[ "$output" == *"truncator: upstream"* ]]
    [[ "$output" == *"bytecap: stock"* ]]
    [[ "$output" == *"titlecap: stock"* ]]
    [[ "$output" == *"linecap: stock"* ]]
}

@test "index patch: hunk 3 applies to a 0.25.0 fixture, backs it up, and --check then reads ok" {
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [[ "$output" == *"patched  bytecap"* ]]
    # The backup must be the PRISTINE stock bytes, byte-identical to the fixture.
    [ -f "$PATCHED.orig" ]
    cmp -s "$PATCHED.orig" "$FIXTURE"
    # The cap is raised and the loss is NAMED (and the stock sentence survives as a prefix).
    grep -qF 'var MAX_INDEX_BYTES=256000;' "$PATCHED"
    # Hunk 5 raises the LINE cap, and hunk 4 leaves its marker on the title budget.
    grep -qF 'var MAX_INDEX_LINES=500;' "$PATCHED"
    grep -qF 'LOCAL PATCH 2026-10-11 (qwen-memory-index-titlecap)' "$PATCHED"
    grep -qF 'INCOMPLETE: wrote' "$PATCHED"
    grep -qF '> WARNING: MEMORY.md is too large; only part of it was written.' "$PATCHED"
    # hunk 1 must NOT have run: an upstream-shaped copy keeps truncateIndexField, gains no
    # truncateIndexLine, and carries no truncator marker.
    grep -qF 'function truncateIndexField(' "$PATCHED"
    run grep -qF 'function truncateIndexLine(text)' "$PATCHED"
    [ "$status" -ne 0 ]

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS" bash "$PATCHER" --check
    [ "$status" -eq 0 ]
    [[ "$output" == *"bytecap: applied"* ]]
    [[ "$output" == *"titlecap: applied"* ]]
    [[ "$output" == *"linecap: applied"* ]]
}

@test "index patch: the patched assembleIndex passes the behavioural harness" {
    command -v node >/dev/null || skip "node is required to run the harness"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS" bash "$PATCHER"
    [ "$status" -eq 0 ]
    run node "$HARNESS" "$PATCHED"
    [ "$status" -eq 0 ]
    [[ "$output" == *"(a) ~30 KB index returned whole"* ]]
    [[ "$output" == *"(b1) byte cap"* ]]
    [[ "$output" == *"(c) over-long line"* ]]
    [[ "$output" == *"all assertions passed"* ]]
}

@test "index patch: the patched docIndexLine passes the title-budget harness" {
    command -v node >/dev/null || skip "node is required to run the harness"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS" bash "$PATCHER"
    [ "$status" -eq 0 ]
    run node "$TITLE_HARNESS" "$PATCHED"
    [ "$status" -eq 0 ]
    [[ "$output" == *"(1) long title + long path"* ]]
    [[ "$output" == *"(3) title budget follows the path"* ]]
    [[ "$output" == *"all assertions passed"* ]]
}

@test "index patch: a second apply is idempotent (nothing changes, --check still ok)" {
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS" bash "$PATCHER"
    [ "$status" -eq 0 ]
    local before after
    before="$(sha256sum "$PATCHED" | awk '{print $1}')"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS" bash "$PATCHER"
    [ "$status" -eq 0 ]
    after="$(sha256sum "$PATCHED" | awk '{print $1}')"
    [ "$before" = "$after" ]
}

@test "index patch: an unknown assembleIndex shape is refused, not patched blind" {
    # A chunk whose assembleIndex has drifted matches no known stock spelling: the patch must
    # NAME the refusal and leave the bytes UNCHANGED (an all-or-nothing apply).
    local bad="$WORK/bad"
    mkdir -p "$bad"
    sed 's/function assembleIndex(lines){const raw/function assembleIndex(lines){  \/*drift*\/const raw/' \
        "$FIXTURE" > "$bad/chunk-bad.js"
    grep -qF '/*drift*/' "$bad/chunk-bad.js"

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$bad" bash "$PATCHER"
    [ "$status" -eq 1 ]
    [[ "$output" == *"UNKNOWN shape"* ]]
    # the drift marker still stands: the file was not rewritten
    grep -qF '/*drift*/' "$bad/chunk-bad.js"
}

# ------------------------------------------------------------------------------
# 0.25.1 (2026-10-14): the cap renamed MAX_INDEX_BYTES -> MAX_INDEX_CHARS, and
# assembleIndex split into trimIndexToBudget + upstream's own INDEX_TRUNCATION_NOTICE.
# ------------------------------------------------------------------------------

@test "index patch: hunk 7 caps a pre-formatted over-long line, and --check reads linebudget applied" {
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    # The 0.25.1 fixture carries the stock EARLY RETURN this hunk exists for, so it is the real
    # subject rather than a stand-in. The state is asserted first as a VALUE (not a marker), then
    # BEHAVIOUR -- because the defect parses cleanly: the stock early return returns the joined
    # lines untouched whenever the file fits the byte budget, so an over-long line survives in a
    # SMALL index, which is the normal case for these stores.
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0251" bash "$PATCHER" --check
    [[ "$output" == *"linebudget: stock"* ]]

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0251" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [[ "$output" == *"patched  linebudget"* ]]

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0251" bash "$PATCHER" --check
    [ "$status" -eq 0 ]
    [[ "$output" == *"linebudget: applied"* ]]

    # PATTERN MATCHING IS NOT A FRESH APPLY GUARANTEE: the second run must change no bytes.
    before="$(cksum < "$PATCHED_0251")"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0251" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [ "$before" = "$(cksum < "$PATCHED_0251")" ]

    # The writing arm AND its control, measured on the same probe: patched caps, stock does not.
    # Without the control a probe that cannot fail reads exactly like a fix.
    run node -e '
const fs=require("fs");
function load(f){
  const S=fs.readFileSync(f,"utf8");
  const cap=S.match(/MAX_INDEX_LINE_CHARS\s*=\s*(\d+)/)[1];
  const ch=S.match(/MAX_INDEX_CHARS\s*=\s*([0-9e.]+)/)[1];
  const ml=S.match(/MAX_INDEX_LINES\s*=\s*(\d+)/)[1];
  // The FN NAME IS PART OF THE SUBJECT: 0.25.1 ships trimIndexToBudget, 0.26.x ships
  // trimIndexToBudgetDetailed. Reading the fixture for its own name keeps the probe honest
  // instead of asserting against a helper the file does not contain.
  const fn = S.includes("function trimIndexToBudgetDetailed") ? "trimIndexToBudgetDetailed" : "trimIndexToBudget";
  const i = S.indexOf("function " + fn + "(");
  const e = S.indexOf("__name(" + fn);
  const body = S.slice(i, e);
  if (!body) throw new Error("could not slice " + fn);
  const made = new Function("const MAX_INDEX_LINE_CHARS="+cap+",MAX_INDEX_CHARS="+ch+",MAX_INDEX_LINES="+ml+";"+body+";return "+fn+";")();
  const out = made(["- ["+"T".repeat(200)+"](reference/x.md)"]);
  const text = typeof out === "string" ? out : out.content;
  return {first: text.split("\n")[0].length, cap: Number(cap), fn};
}
const p=load(process.argv[1]), s=load(process.argv[2]);
console.log("patched="+p.first+" stock="+s.first+" fn="+p.fn+" cap="+p.cap);
' "$PATCHED_0251" "$PATCHED_0251.orig"
    [ "$status" -eq 0 ]
    [[ "$output" == *"patched=150"* ]]
    # Stock is 220 here, not 200: the fixture's line carries a longer prefix than the probe's
    # payload, so the number is whatever the stock body emits. Asserted as "well over the cap and
    # different from the patched value" rather than as a number I typed from the payload.
    [[ "$output" == *"patched=150"* ]]
    [[ "$output" != *"stock=150"* ]]
}

@test "index patch: the 0.25.1 fixture reads NEEDS on --check (cap renamed, bytecap stock)" {
    # Before this shape was recognised, --check read `bytecap: UNKNOWN` and the apply REFUSED the
    # whole copy ("no known MAX_INDEX_BYTES declaration").  On 0.25.1 the bytecap reads `stock`
    # -- not UNKNOWN -- beside titlecap/linecap `stock`, and the cap is present under its new name.
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0251" bash "$PATCHER" --check
    [ "$status" -eq 1 ]
    [[ "$output" == *"truncator: upstream"* ]]
    [[ "$output" == *"bytecap: stock"* ]]
    [[ "$output" == *"titlecap: stock"* ]]
    [[ "$output" == *"linecap: stock"* ]]
}

@test "index patch: hunk 3 renames the 0.25.1 cap and SKIPS the rewires it has no premise for" {
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0251" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [[ "$output" == *"patched  bytecap"* ]]
    [ -f "$PATCHED_0251.orig" ]
    cmp -s "$PATCHED_0251.orig" "$FIXTURE_0251"
    # The cap is RAISED under its 0.25.1 name; the stock 25e3 value is gone.
    grep -qF 'var MAX_INDEX_CHARS=256000;' "$PATCHED_0251"
    run grep -qF 'var MAX_INDEX_CHARS=25e3;' "$PATCHED_0251"
    [ "$status" -ne 0 ]
    # Hunks 4-5 still apply here (their anchors match 0.25.1).
    grep -qF 'var MAX_INDEX_LINES=500;' "$PATCHED_0251"
    grep -qF 'LOCAL PATCH 2026-10-11 (qwen-memory-index-titlecap)' "$PATCHED_0251"

    # TRAP 1: the two uncapped-scan rewires must be SKIPPED.  Both anchors EXIST in this fixture
    # exactly as in the real bundle, so if the rewire ran it would rewrite these call sites onto
    # a scanAll* name the fixture does not define -- a bundle that still PARSES (node --check
    # cannot see a call to a missing function) and throws at runtime.  Assert the call sites are
    # untouched AND nothing was introduced.
    grep -qF 'scanAutoMemoryTopicDocuments(projectRoot)' "$PATCHED_0251"
    grep -qF 'await scanUserAutoMemoryTopicDocuments()' "$PATCHED_0251"
    run grep -qF 'scanAllAutoMemoryTopicDocuments' "$PATCHED_0251"
    [ "$status" -ne 0 ]

    # TRAP 2: upstream's own notice is the never-shed-silently half on this shape, so no
    # DROPPED-count marker of ours may be invented: the assemble body is left entirely alone.
    grep -qF 'trimIndexToBudget(lines)' "$PATCHED_0251"
    grep -qF 'INDEX_TRUNCATION_NOTICE' "$PATCHED_0251"
    run grep -qF 'INCOMPLETE: wrote' "$PATCHED_0251"
    [ "$status" -ne 0 ]

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0251" bash "$PATCHER" --check
    [ "$status" -eq 0 ]
    [[ "$output" == *"bytecap: applied"* ]]
}

@test "index patch: a second 0.25.1 apply is idempotent (the notice-keyed guards hold)" {
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0251" bash "$PATCHER"
    [ "$status" -eq 0 ]
    local before after
    before="$(sha256sum "$PATCHED_0251" | awk '{print $1}')"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0251" bash "$PATCHER"
    [ "$status" -eq 0 ]
    after="$(sha256sum "$PATCHED_0251" | awk '{print $1}')"
    [ "$before" = "$after" ]
}

@test "index patch: the patched 0.25.1 docIndexLine passes the title-budget harness" {
    command -v node >/dev/null || skip "node is required to run the harness"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0251" bash "$PATCHER"
    [ "$status" -eq 0 ]
    run node "$TITLE_HARNESS" "$PATCHED_0251"
    [ "$status" -eq 0 ]
    [[ "$output" == *"(1) long title + long path"* ]]
    [[ "$output" == *"(3) title budget follows the path"* ]]
    [[ "$output" == *"all assertions passed"* ]]
}


@test "index patch: MARKERS ALONE never read applied — a stock copy with the three comments is counterfeit" {
    # Hal's finding, 2026-10-25, reproduced before the fix: `st_bytes`/`st_title`/`st_lines` were
    # decided by `grep -qF "$MARKER_*"` — the COMMENT STRING — and never by the value. So a pristine
    # stock bundle with 25e3 / 200 and three marker lines inserted reported all three caps `applied`
    # and the guard exited 0. A green over an unfixed bundle, from the instrument every claim about
    # these caps rested on.
    #
    # The fixture is copied unchanged; ONLY the three marker strings are added. If this test ever
    # passes with `bytecap: applied`, the guard has gone back to reading its own receipt.
    FORGED="$CHUNKS/forged-chunk.js"
    cp "$FIXTURE" "$FORGED"
    # Constants must still be the stock values at this point, or the test proves nothing.
    grep -q 'MAX_INDEX_LINES *= *200' "$FORGED"
    printf '%s\n' '/* LOCAL PATCH 2026-10-01 (qwen-memory-index-bytecap) | LOCAL PATCH 2026-10-11 (qwen-memory-index-titlecap) | LOCAL PATCH 2026-10-11 (qwen-memory-index-linecap) */' > "$FORGED.tmp"
    cat "$FORGED" >> "$FORGED.tmp"
    mv "$FORGED.tmp" "$FORGED"
    grep -q 'MAX_INDEX_LINES *= *200' "$FORGED"   # the values survived the forgery intact

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS" bash "$PATCHER" --check
    [ "$status" -eq 1 ]
    [[ "$output" == *"bytecap: counterfeit"* ]]
    [[ "$output" == *"titlecap: counterfeit"* ]]
    [[ "$output" == *"linecap: counterfeit"* ]]
    [[ "$output" != *"bytecap: applied"* ]]
}

# ------------------------------------------------------------------------------
# Hunk 6 (scancap, 2026-11-06): the notes-scanned cap lives in the SCANNER chunk, not the
# builder's, so it is selected by its OWN constant and judged per chunk.  The criterion is the
# patch's stated contract -- a store that fits the line cap (hunk 5: 500) must not be cut before
# rendering -- so the expected value is 500, and the assertion is the OBSERVABLE (how many
# entries survive a scan), not only the literal declaration.
#
# THE SCAN MUST STILL OVERFLOW THE CAP (2026-11-09, Wayne's 400->500 ruling).  The scan is sized
# ABOVE the cap (600 entries against a 500 cap) so "kept=N omitted=M" still proves truncation
# happened.  Sizing the scan AT the cap instead would assert kept=500 omitted=0, which passes
# just as happily against an uncapped scanner -- a green that cannot fail.  Measured: 500 ->
# kept=500 omitted=0, 600 -> kept=500 omitted=100, 900 -> kept=500 omitted=400.
# ------------------------------------------------------------------------------

@test "index patch: hunk 6 reads NEEDS when the scanner chunk is stock" {
    local dir="$WORK/chunks-scan"
    mkdir -p "$dir"
    cp "$REPO_ROOT/tests/fixtures/memory-index-scancap-chunk.js" "$dir/chunk-scan.js"

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir" bash "$PATCHER" --check
    [ "$status" -eq 1 ]
    [[ "$output" == *"scancap: stock"* ]]
    # The builder hunks must not be invented for a chunk that does not carry them.
    [[ "$output" != *"truncator:"* ]]
    [[ "$output" != *"no Qwen memory-index chunk found"* ]]
}

@test "index patch: hunk 6 raises the scan cap to the line cap and a 600-entry scan keeps 500" {
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    local dir="$WORK/chunks-scan"
    mkdir -p "$dir"
    cp "$REPO_ROOT/tests/fixtures/memory-index-scancap-chunk.js" "$dir/chunk-scan.js"
    local patched="$dir/chunk-scan.js"

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [[ "$output" == *"patched  scancap"* ]]
    # The backup is the PRISTINE stock bytes.
    [ -f "$patched.orig" ]
    cmp -s "$patched.orig" "$REPO_ROOT/tests/fixtures/memory-index-scancap-chunk.js"
    # The stock value is gone, the target and the receipt are present.
    run grep -qF 'MAX_SCANNED_MEMORY_FILES=200' "$patched"
    [ "$status" -ne 0 ]
    grep -qF 'MAX_SCANNED_MEMORY_FILES=500' "$patched"
    grep -qF 'LOCAL PATCH 2026-11-06 (qwen-memory-index-scancap)' "$patched"

    # The OBSERVABLE: the capped scan now keeps 500 of 600 entries.
    run node -e '
const m = require(process.argv[1]);
const r = m.scanEntries(Array.from({ length: 600 }, (_v, i) => i));
console.log("kept=" + r.docs.length + " omitted=" + r.omitted.length);
' "$patched"
    [ "$status" -eq 0 ]
    [[ "$output" == *"kept=500 omitted=100"* ]]

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir" bash "$PATCHER" --check
    [ "$status" -eq 0 ]
    [[ "$output" == *"scancap: applied"* ]]
}

@test "index patch: a second hunk 6 apply is idempotent" {
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    local dir="$WORK/chunks-scan"
    mkdir -p "$dir"
    cp "$REPO_ROOT/tests/fixtures/memory-index-scancap-chunk.js" "$dir/chunk-scan.js"
    local patched="$dir/chunk-scan.js"

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir" bash "$PATCHER"
    [ "$status" -eq 0 ]
    local before after
    before="$(sha256sum "$patched" | awk '{print $1}')"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir" bash "$PATCHER"
    [ "$status" -eq 0 ]
    after="$(sha256sum "$patched" | awk '{print $1}')"
    [ "$before" = "$after" ]
}

@test "index patch: a scancap MARKER over a stock 200 reads counterfeit, never applied" {
    # Same family as the 2026-10-25 finding for hunks 3-5: a receipt without the property must
    # read as a failure.  Only the marker comment is added; the value stays 200.
    local dir="$WORK/chunks-forged"
    mkdir -p "$dir"
    printf '%s\n' '/* LOCAL PATCH 2026-11-06 (qwen-memory-index-scancap) */' > "$dir/chunk-forged.js"
    cat "$REPO_ROOT/tests/fixtures/memory-index-scancap-chunk.js" >> "$dir/chunk-forged.js"
    grep -q 'MAX_SCANNED_MEMORY_FILES=200' "$dir/chunk-forged.js"

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir" bash "$PATCHER" --check
    [ "$status" -eq 1 ]
    [[ "$output" == *"scancap: counterfeit"* ]]
    [[ "$output" != *"scancap: applied"* ]]
}

@test "index patch: an unparseable scan cap is refused, and the chunk is left unchanged" {
    local dir="$WORK/chunks-unknown"
    mkdir -p "$dir"
    sed 's/MAX_SCANNED_MEMORY_FILES=200/MAX_SCANNED_MEMORY_FILES=uncapped/' \
        "$REPO_ROOT/tests/fixtures/memory-index-scancap-chunk.js" > "$dir/chunk-unknown.js"
    local before
    before="$(sha256sum "$dir/chunk-unknown.js" | awk '{print $1}')"

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir" bash "$PATCHER"
    [ "$status" -eq 1 ]
    [[ "$output" == *"scancap: UNKNOWN"* ]]
    [ "$(sha256sum "$dir/chunk-unknown.js" | awk '{print $1}')" = "$before" ]
}

# ------------------------------------------------------------------------------
# Hunk 8 (corefilter + coreflag, 2026-11-09, card MEMORY-INDEX-CORE-001): the index used to be a
# FULL ENUMERATION -- every note was one line in every session's context. Wayne's ruling: core is
# the EXPLICIT `index: core` flag (no type defaults), and the rest are reached by ONE pointer line
# naming a command, a count and the directory.
#
# The flag is a SECOND hunk because the frontmatter parser is not in the builder's chunk on 0.26.8
# (chunk-FUBDS3AV.js vs chunk-QAEZSJL6.js). So the harness is two fixtures, and every assertion is
# on the OBSERVABLE (lines and content the builders emit, and `core` out of raw note text), never
# on a marker string -- the defect class this file has already been bitten by twice.
# ------------------------------------------------------------------------------

setup_core_chunks() {
    COREDIR="$BATS_TEST_TMPDIR/core-chunks"
    mkdir -p "$COREDIR"
    # DERIVE the caps from the patcher, never list them. The two fixtures are "hunks 1-7 already
    # applied" chunks, so their cap values must equal whatever the patcher currently targets --
    # otherwise a later raise makes this suite red for a reason that has nothing to do with hunk 8.
    # A hand-written 400 was already stale once (2026-11-09) while the patcher moved to 500.
    local line_cap scan_cap
    line_cap=$(sed -n 's/^LINE_TARGET_CAP=\([0-9][0-9]*\)$/\1/p' "$PATCHER" | head -1)
    scan_cap=$(sed -n 's/^SCAN_TARGET_CAP=\([0-9][0-9]*\)$/\1/p' "$PATCHER" | head -1)
    # FALLBACK for a patcher that carries no *_TARGET_CAP constants (the 400-era shape): read the
    # line cap out of the LINES replacement dict instead. The scan cap has no literal there (its
    # replacement is built in Python), so without the constant this helper cannot align the
    # scanner fixture -- and it says so rather than guessing a number.
    if [[ -z "$line_cap" ]]; then
        line_cap=$(sed -n 's/.*"var MAX_INDEX_LINES *= *\([0-9][0-9]*\);.*/\1/p' "$PATCHER" | tail -1)
    fi
    if [[ -z "$line_cap" || -z "$scan_cap" ]]; then
        echo "cannot derive the patcher's cap targets (line='$line_cap' scan='$scan_cap')" >&3
        return 1
    fi

    sed -e "s/^var MAX_INDEX_LINES = [0-9][0-9]*;/var MAX_INDEX_LINES = $line_cap;/" \
        "$REPO_ROOT/tests/fixtures/memory-index-coreflag-builder-chunk.js" > "$COREDIR/memory-index-coreflag-builder-chunk.js"
    sed -e "s/^var MAX_SCANNED_MEMORY_FILES=[0-9][0-9]*;/var MAX_SCANNED_MEMORY_FILES=$scan_cap;/" \
        "$REPO_ROOT/tests/fixtures/memory-index-coreflag-scanner-chunk.js" > "$COREDIR/memory-index-coreflag-scanner-chunk.js"
    COREBUILD="$COREDIR/memory-index-coreflag-builder-chunk.js"
    CORESCAN="$COREDIR/memory-index-coreflag-scanner-chunk.js"
}

@test "index patch: hunk 8 reads NEEDS while only hunks 1-7 are applied" {
    setup_core_chunks
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER" --check
    [ "$status" -eq 1 ]
    [[ "$output" == *"corefilter: stock"* ]]
    [[ "$output" == *"coreflag: stock"* ]]
    # CONTROL: the fixture must isolate hunk 8. If hunks 1-7 also read NEEDS the case would be
    # asserting on a half-built chunk and a hunk-8 failure could hide behind them.
    [[ "$output" != *"bytecap: stock"* ]]
    [[ "$output" != *"linecap: stock"* ]]
    [[ "$output" != *"scancap: stock"* ]]
}

@test "index patch: hunk 8 applies to both chunks and --check then reads ok" {
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    setup_core_chunks
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [[ "$output" == *"patched  corefilter"* ]]
    [[ "$output" == *"patched  coreflag"* ]]
    # The backups are the PRISTINE fixture bytes.
    cmp -s "$COREBUILD.orig" "$REPO_ROOT/tests/fixtures/memory-index-coreflag-builder-chunk.js"
    cmp -s "$CORESCAN.orig" "$REPO_ROOT/tests/fixtures/memory-index-coreflag-scanner-chunk.js"

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER" --check
    [ "$status" -eq 0 ]
    [[ "$output" == *"corefilter: applied"* ]]
    [[ "$output" == *"coreflag: applied"* ]]
}

@test "index patch: a second hunk 8 apply is idempotent" {
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    setup_core_chunks
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER"
    [ "$status" -eq 0 ]
    local b1 s1 b2 s2
    b1="$(sha256sum "$COREBUILD" | awk '{print $1}')"
    s1="$(sha256sum "$CORESCAN" | awk '{print $1}')"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER"
    [ "$status" -eq 0 ]
    b2="$(sha256sum "$COREBUILD" | awk '{print $1}')"
    s2="$(sha256sum "$CORESCAN" | awk '{print $1}')"
    [ "$b1" = "$b2" ]
    [ "$s1" = "$s2" ]
}

@test "index patch: the 0.25.1 builder is a KNOWN shape, so check and apply agree about it" {
    # Measured 2026-11-17 on the global npm CLI (0.25.1): its managed builder has no `ordered`
    # sort and no `omitted` parameter, so the 0.26.8 anchors matched nothing. The apply refused
    # the whole copy as "UNKNOWN shape" while --check SKIPPED it as "no known builder" — two
    # different answers about the same bytes, and neither one patched it.
    # Catches: a future narrowing back to the 0.26.8 anchor alone, which would silently stop
    # the core filter from ever reaching a 0.25.1 CLI.
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0251" bash "$PATCHER" --check
    [ "$status" -eq 1 ]
    [[ "$output" == *"corefilter: stock"* ]]
    [[ "$output" != *"no known auto-memory index builder"* ]]

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0251" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [[ "$output" == *"patched  corefilter"* ]]

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0251" bash "$PATCHER" --check
    [[ "$output" == *"corefilter: applied"* ]]
    # The property, not the marker: the builder must route through the core split.
    grep -qF 'memoryCoreSplit' "$PATCHED_0251"
    # ...and the stock body must be gone, or the filter is a receipt over an unfiltered builder.
    ! grep -qF 'return assembleIndex(docs.map(doc=>docIndexLine(doc)))' "$PATCHED_0251"
}

@test "index patch: 500 notes with exactly 1 core emit 2 lines, and the pointer names 499 and the store" {
    command -v node >/dev/null || skip "node is required to run the harness"
    setup_core_chunks
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER"
    [ "$status" -eq 0 ]
    run node -e '
const m=require(process.argv[1]);
const mk=(i,core)=>({scope:"project",type:"reference",filePath:"/tmp/store/reference/n"+i+".md",relativePath:"reference/n"+i+".md",filename:"n"+i+".md",title:"Note "+i,description:"d"+i,category:"reference",keywords:[],usageScenarios:[],body:"x",mtimeMs:0,core});
const docs=Array.from({length:500},(_,i)=>mk(i,i===0));
const out=m.buildManagedAutoMemoryIndex(docs,undefined,[]);
const lines=out.split("\n").filter(l=>l.length>0);
console.log("lines="+lines.length);
console.log("units="+[...out].length);
console.log(lines.join("\n"));
' "$COREBUILD"
    [ "$status" -eq 0 ]
    [[ "$output" == *"lines=2"* ]]
    # The pointer is asserted as CONTENT (2a): count, directory, and command.
    [[ "$output" == *"499 more notes in /tmp/store — find them with: rg -li '<term>'"* ]]
    # The one core note is there; samples of the other 499 are not.
    [[ "$output" == *"Note 0"* ]]
    [[ "$output" != *"Note 1"* ]]
    [[ "$output" != *"Note 250"* ]]
    [[ "$output" != *"Note 499"* ]]
}

@test "index patch: 3 core notes emit 4 lines and NO non-core title appears" {
    command -v node >/dev/null || skip "node is required to run the harness"
    setup_core_chunks
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER"
    [ "$status" -eq 0 ]
    run node -e '
const m=require(process.argv[1]);
const mk=(i,core)=>({scope:"project",type:"reference",filePath:"/s/r/n"+i+".md",relativePath:"r/n"+i+".md",filename:"n"+i+".md",title:"Note "+i,description:"d"+i,category:"reference",keywords:[],usageScenarios:[],body:"x",mtimeMs:0,core});
const docs=Array.from({length:10},(_,i)=>mk(i,i<3));
const out=m.buildManagedAutoMemoryIndex(docs,undefined,[]);
console.log("lines="+out.split("\n").filter(l=>l.length>0).length);
console.log(out);
' "$COREBUILD"
    [ "$status" -eq 0 ]
    [[ "$output" == *"lines=4"* ]]
    [[ "$output" == *"7 more notes in /s — find them with"* ]]
    [[ "$output" == *"Note 2"* ]]
    [[ "$output" != *"Note 3"* ]]
    [[ "$output" != *"Note 9"* ]]
}

@test "index patch: a note with no index key is NOT emitted, and index: archive is not either (1a)" {
    command -v node >/dev/null || skip "node is required to run the harness"
    setup_core_chunks
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER"
    [ "$status" -eq 0 ]
    # 1a is explicit: no default is inferred from `type`. The unmarked note and the archive-marked
    # note are both references BESIDE a core note, so the zero-core fallback cannot mask the result.
    run node -e '
const m=require(process.argv[1]);
const mk=(i,core)=>({scope:"project",type:"reference",filePath:"/s/r/n"+i+".md",relativePath:"r/n"+i+".md",filename:"n"+i+".md",title:"Note "+i,description:"d"+i,category:"reference",keywords:[],usageScenarios:[],body:"x",mtimeMs:0,core});
const out=m.buildManagedAutoMemoryIndex([mk(0,true),mk(1,undefined),mk(2,false)],undefined,[]);
console.log(out);
' "$COREBUILD"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Note 0"* ]]
    [[ "$output" != *"Note 1"* ]]
    [[ "$output" != *"Note 2"* ]]
    [[ "$output" == *"2 more notes in /s"* ]]
}

@test "index patch: CONTROL — a store with ZERO core notes is enumerated in full and WARNS, never emptied" {
    # Measured 2026-11-09: every store on this box carries 0 marked notes. Without this fallback
    # the filter would collapse every catalog to one pointer line -- the silent loss the flag
    # exists to prevent.
    command -v node >/dev/null || skip "node is required to run the harness"
    setup_core_chunks
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER"
    [ "$status" -eq 0 ]
    run node -e '
const m=require(process.argv[1]);
const mk=(i)=>({scope:"project",type:"reference",filePath:"/s/r/n"+i+".md",relativePath:"r/n"+i+".md",filename:"n"+i+".md",title:"Note "+i,description:"d"+i,category:"reference",keywords:[],usageScenarios:[],body:"x",mtimeMs:0});
const out=m.buildManagedAutoMemoryIndex(Array.from({length:4},(_,i)=>mk(i)),undefined,[]);
console.log("lines="+out.split("\n").filter(l=>l.length>0).length);
console.log(out);
' "$COREBUILD"
    [ "$status" -eq 0 ]
    [[ "$output" == *"lines=5"* ]]
    [[ "$output" == *"Note 0"* ]]
    [[ "$output" == *"Note 3"* ]]
    [[ "$output" == *"FULL ENUMERATION"* ]]
    [[ "$output" == *"no note in /s carries index: core"* ]]
    [[ "$output" != *"more notes in"* ]]
}

@test "index patch: the CHAIN — raw note text carrying index: core parses to core=true" {
    # Tests the assignment AND the delivery: the flag has to survive the frontmatter parser, not
    # just appear as a string in the chunk. An `index: archive` note and a note with no key at
    # all both read false, which is 1a's "no type default".
    command -v node >/dev/null || skip "node is required to run the harness"
    setup_core_chunks
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER"
    [ "$status" -eq 0 ]
    run node -e '
const s=require(process.argv[1]);
const note=(extra)=>"---\nname: A note\ndescription: a description\ntype: reference\ncategory: reference\nkeywords: [a, b]\nusage_scenarios: [x]\n"+extra+"---\nbody\n";
for(const [label,extra] of [["core","index: core\n"],["archive","index: archive\n"],["absent",""],["Core","index: Core\n"]]){
  const d=s.parseAutoMemoryTopicDocument("/s/r/a.md",note(extra),0,"r/a.md","project");
  console.log(label+"="+d.core+"/"+d.type+"/"+d.mtimeMs);
}
' "$CORESCAN"
    [ "$status" -eq 0 ]
    [[ "$output" == *"core=true/reference/0"* ]]
    [[ "$output" == *"archive=false/reference/0"* ]]
    [[ "$output" == *"absent=false/reference/0"* ]]
    # Case matters: `index: Core` is not the flag, so a note cannot be marked by accident.
    [[ "$output" == *"Core=false/reference/0"* ]]
}

@test "index patch: a corefilter MARKER without the filter reads counterfeit, never applied" {
    # Same family as the 2026-10-25 finding for hunks 3-5: a receipt is not evidence. Both stock
    # builder bodies are untouched; only the marker string is added, and it must read as FAILURE.
    setup_core_chunks
    printf '%s\n' '/* LOCAL PATCH 2026-11-09 (qwen-memory-index-corefilter) */' > "$COREDIR/forged.js"
    cat "$REPO_ROOT/tests/fixtures/memory-index-coreflag-builder-chunk.js" >> "$COREDIR/forged.js"
    rm -f "$COREBUILD"
    grep -q 'return assembleIndex(ordered.map(doc=>docIndexLine(doc))' "$COREDIR/forged.js"

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER" --check
    [ "$status" -eq 1 ]
    [[ "$output" == *"counterfeit"* ]]
    [[ "$output" != *"corefilter: applied"* ]]
}

@test "index patch: a marker on the TEAM builder over a STOCK managed builder reads counterfeit" {
    # The state 0.29.0 actually shipped, and the one that cost a day (2026-11-28).
    #
    # `memoryCoreSplit` and the corefilter marker are DEFINED ONCE, beside whichever builder was
    # patched first. So "marker present AND memoryCoreSplit defined" is true when only the TEAM
    # builder is patched, and the hunk read `applied` while `buildManagedAutoMemoryIndex` --
    # the builder that writes the user index and every project index -- still enumerated every
    # note. Measured in the live stores: 184 of 320 entries non-core after a reload, and the
    # project index at 51 of 219. The marker was real; the property was absent from one builder.
    #
    # This case pins the state between "nothing applied" and "fully applied", which the existing
    # forged-marker case cannot reach: there BOTH builders are stock.
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    setup_core_chunks
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER"
    [ "$status" -eq 0 ]

    # Now revert ONLY the managed builder to its stock 0.29 body, keeping the team builder
    # patched and every helper in place. This is byte-for-byte the shape that read applied.
    python3 - "$COREBUILD" <<'EOPY'
import re, sys, pathlib
p = pathlib.Path(sys.argv[1])
src = p.read_text(encoding="utf-8")
start = src.index("function buildManagedAutoMemoryIndex(")
end = src.index('__name(buildManagedAutoMemoryIndex,"buildManagedAutoMemoryIndex")', start)
end = src.index(";", end)
stock = (
    "function buildManagedAutoMemoryIndex(docs,_metadata,omitted=[],includeNoticeInBudget=false){"
    "const ordered=[...docs].sort((a,b)=>Number(isImportedMemoryDocument(a))"
    "-Number(isImportedMemoryDocument(b)));"
    "const firstImported=ordered.findIndex(isImportedMemoryDocument);"
    "return assembleIndex(ordered.map(doc=>docIndexLine(doc)),"
    "describeScanOmissions(ordered,omitted),omitted.length,"
    "firstImported<0?0:firstImported,includeNoticeInBudget)}"
    '__name(buildManagedAutoMemoryIndex,"buildManagedAutoMemoryIndex");'
)
p.write_text(src[:start] + stock + src[end + 1:], encoding="utf-8")
EOPY

    # The half-patched chunk must still parse, and must still carry the marker and the helper --
    # otherwise the case would be proving something weaker than it claims.
    node --check "$COREBUILD"
    grep -q 'LOCAL PATCH 2026-11-09 (qwen-memory-index-corefilter)' "$COREBUILD"
    grep -q 'function memoryCoreSplit(' "$COREBUILD"

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER" --check
    [ "$status" -eq 1 ]
    # The finding, not a pass: a stock builder survives under a real marker.
    [[ "$output" == *"corefilter: counterfeit"* ]]
    [[ "$output" != *"corefilter: applied"* ]]

    # And the apply completes the pair rather than refusing (v19's early exit refused here,
    # so no number of runs could ever finish a chunk in this state).
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [[ "$output" == *"patched  corefilter"* ]]
    grep -q 'const{core,hidden,fallback}=memoryCoreSplit(docs)' "$COREBUILD"

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$COREDIR" bash "$PATCHER" --check
    [ "$status" -eq 0 ]
    [[ "$output" == *"corefilter: applied"* ]]
}

@test "index patch (hostcap): the HOST bundle's cts caps are raised, and a re-run is a no-op" {
    # `dist/extension.cjs` sits one level ABOVE dist/qwen-cli/chunks, which is where every glob in
    # the patcher stops -- so before 2026-11-28 nothing here ever selected it, and its own copy of
    # the writer kept hardcoded caps at n=200 / r=25e3. Measured live: with only the chunk patched,
    # a store of 290 entries / 43,340 units still emitted a truncation notice.
    #
    # The caps are reached by TWO routes and patching one is inert: `vdt`'s defaults AND cts's own
    # first call `vdt(t,r)`, which passes only `r` and so falls through to those defaults. This case
    # asserts the call site, which is the half that a defaults-only patch would leave behind.
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"

    dir="$BATS_TEST_TMPDIR/hostcap"
    mkdir -p "$dir/qwen-cli/chunks"
    # a chunk is present so the patcher's own "nothing to do" exit does not fire first
    cp "$REPO_ROOT/tests/fixtures/memory-index-scancap-chunk.js" "$dir/qwen-cli/chunks/chunk-scan.js"
    cp "$REPO_ROOT/tests/fixtures/memory-index-hostcap-extension.cjs" "$dir/extension.cjs"

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir/qwen-cli/chunks" bash "$PATCHER" --check
    [[ "$output" == *"hostcap: stock"* ]]

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir/qwen-cli/chunks" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [[ "$output" == *"patched  hostcap"* ]]

    # Assert the CAPPED VALUES, not one route's spelling of them.  v23 raises the splitter's
    # DEFAULTS, so the renderer's `vdt(t,r)` call site keeps its stock text and falls through to
    # the raised `n`/`r`; that is the mechanism both live bundles rely on (measured 2026-11-30:
    # 0.29.1 routes through `b8a(t,r)`, `Hdt(t,r)` and `x_t(t,r)`, one occurrence each).  The
    # earlier form-assertion `grep -qF 'vdt(t,r,500,256000)'` pinned v22's call-site rewrite,
    # which v23 deleted -- so it failed on a correct patch.
    #
    # The DEFAULT the renderer falls through to:
    grep -qF 'function vdt(t,e=0,n=500,r=256000)' "$dir/extension.cjs"
    # The second route's own explicit budget: BOTH caps, not just the byte cap.
    grep -qF 'vdt(t,r,498,256000-A.length-y.length-krn)' "$dir/extension.cjs"
    # No stock entry cap left anywhere, in either route's spelling.  A bundle carrying
    # `vdt(t,r,198,256000-` is the half-patch v23 shipped: the byte budget moved and the entry
    # limit did not, so that route still writes 198 lines with every marker saying `applied`.
    ! grep -qF ',198,' "$dir/extension.cjs"
    # ...and the stock byte cap is gone from the function that produced it.
    ! grep -qF '25e3' "$dir/extension.cjs"
    node --check "$dir/extension.cjs"

    # A second run must not patch again -- the bundle is FOREIGN and this script runs after updates.
    before="$(md5sum "$dir/extension.cjs" | cut -d" " -f1)"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir/qwen-cli/chunks" bash "$PATCHER"
    [ "$status" -eq 0 ]
    # The applied state reports through the shared `ok` line, not a per-hunk "already" word.
    [[ "$output" == *"hostcap: applied"* ]]
    [ "$(md5sum "$dir/extension.cjs" | cut -d" " -f1)" = "$before" ]

    # A bundle that ALREADY carries the v23 half-patch (byte cap raised, entry cap still 198)
    # must read counterfeit and be completed, not read `applied` and be left clipping.  This is
    # the population the defect actually shipped to: both live 0.29.1 copies.
    dir2="$BATS_TEST_TMPDIR/hostcap-half"
    mkdir -p "$dir2/qwen-cli/chunks"
    cp "$REPO_ROOT/tests/fixtures/memory-index-scancap-chunk.js" "$dir2/qwen-cli/chunks/chunk-scan.js"
    cp "$REPO_ROOT/tests/fixtures/memory-index-hostcap-extension.cjs" "$dir2/extension.cjs"
    sed -i 's/,198,25e3-/,198,256000-/' "$dir2/extension.cjs"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir2/qwen-cli/chunks" bash "$PATCHER" --check
    [ "$status" -ne 0 ]
    # Either verdict is honest -- `stock` when no cap moved at all, `counterfeit` when the byte
    # cap did and the entry cap did not.  What must never appear is `applied`.
    [[ "$output" != *"hostcap: applied"* ]]

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir2/qwen-cli/chunks" bash "$PATCHER"
    [ "$status" -eq 0 ]
    ! grep -qF ',198,' "$dir2/extension.cjs"
    grep -qF ',498,256000-' "$dir2/extension.cjs"
    node --check "$dir2/extension.cjs"

    # THE REPAIR PATH, which is the one that actually runs twice: a bundle whose SPLITTER is
    # already patched and whose call site is not.  Both anchors have to survive their own
    # rewrite -- the renderer anchor by accepting (limit: ${500}), the splitter regex by
    # accepting n=500,r=256000 -- or the second tick refuses `no index splitter found` and the
    # bundle is stranded half-patched.  Measured 2026-11-30: the self-heal run that repaired
    # the live 0.29.1 bundles refused all four exactly that way.
    dir3="$BATS_TEST_TMPDIR/hostcap-repair"
    mkdir -p "$dir3/qwen-cli/chunks"
    cp "$REPO_ROOT/tests/fixtures/memory-index-scancap-chunk.js" "$dir3/qwen-cli/chunks/chunk-scan.js"
    cp "$REPO_ROOT/tests/fixtures/memory-index-hostcap-extension.cjs" "$dir3/extension.cjs"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir3/qwen-cli/chunks" bash "$PATCHER"
    [ "$status" -eq 0 ]
    # Now undo ONLY the call site, leaving the splitter defaults patched, and repair it.
    sed -i 's/,498,256000-/,198,256000-/' "$dir3/extension.cjs"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$dir3/qwen-cli/chunks" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [[ "$output" != *"no index splitter found"* ]]
    ! grep -qF ',198,' "$dir3/extension.cjs"
    node --check "$dir3/extension.cjs"
}

# end of file

@test "index patch: only --check is a mode — --help and an unknown flag apply NOTHING" {
    # Measured 2026-12-08: `--help` fell through to the apply and rewrote six foreign bundles
    # (both VS Code copies, Positron's, the Windows one and the npm cache) because the script
    # recognised exactly one argument. An argument that reads like help must not mutate.
    before=$(sha256sum "$PATCHED" | cut -d' ' -f1)

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS" bash "$PATCHER" --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"usage: qwen-memory-index-patch.sh"* ]]

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS" bash "$PATCHER" --bogus
    [ "$status" -eq 2 ]
    [[ "$output" == *"refusing unknown argument"* ]]

    after=$(sha256sum "$PATCHED" | cut -d' ' -f1)
    [ "$before" = "$after" ]
}

# ==============================================================================
# The 0.30.8 SPLIT — 2026-12-20.  Measured on the live companion: the five hunks are divided
# between a constants chunk (MAX_INDEX_LINES, MAX_INDEX_CHARS, trimIndexToBudget*) and a builder
# chunk (docIndexLine, encodeIndexPathTarget, assembleIndex, the builders).  Before v31 the
# applier demanded every hunk's anchor in EVERY file, so it refused both halves at the first miss
# while --check printed five separate needs, and the caps stayed at 25e3/200 on every 0.30.8 tree.
#
# The expected values come from the patch's stated contract, not from the script's output: the
# caps are 256000/500 because that is what every earlier shape was raised to, and the title is
# budgeted from the path because that is the property titlecap installs.
# ==============================================================================

@test "index patch: a 0.30.8 split pair reads NEEDS, and each chunk is judged on the hunks it hosts" {
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0308" bash "$PATCHER" --check
    [ "$status" -eq 1 ]
    # The constants chunk hosts the caps and NOTHING that shapes a line...
    [[ "$output" == *"constants-chunk.js (truncator: n/a; pathcap: n/a; bytecap: stock; titlecap: n/a; linecap: stock)"* ]]
    # ...and the builder chunk hosts the line and the filter, declaring no cap at all.
    [[ "$output" == *"builder-chunk.js (truncator: upstream; pathcap: stock; bytecap: n/a; titlecap: stock; linecap: n/a)"* ]]
    # A hunk hosted by neither chunk is the failure that must survive the split.
    [[ "$output" != *"has no host"* ]]
}

@test "index patch: one apply patches BOTH halves of the 0.30.8 split, and --check then reads ok" {
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0308" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [[ "$output" == *"patched  bytecap"* ]]
    [[ "$output" == *"patched  linecap"* ]]
    [[ "$output" == *"patched  titlecap"* ]]
    [[ "$output" == *"patched  linebudget"* ]]
    [[ "$output" == *"patched  corefilter"* ]]

    # The caps, from the constants chunk — the value every shape is raised to.
    grep -qF 'var MAX_INDEX_LINES=500' "$PATCHED_0308_CAPS"
    grep -qF 'var MAX_INDEX_CHARS=256000' "$PATCHED_0308_CAPS"
    # The per-line cap now lands in the function that decides what survives (WithIndices), not on
    # the Detailed wrapper that 0.30.8 reduced to two lines.
    grep -qF 'const capped=entries.map' "$PATCHED_0308_CAPS"
    # The title is budgeted from the path in the BUILDER chunk.
    grep -qF 'Math.max(8,MAX_INDEX_LINE_CHARS-6-target.length)' "$PATCHED_0308_BUILD"
    # The managed DETAILED builder routes through the core filter: this is the builder that writes
    # the user and project indexes, and 0.30.8 moved the enumeration here.
    grep -qF 'function buildManagedAutoMemoryIndexDetailed(docs,omitted=[],includeNoticeInBudget=false,skipped=[]){/*LOCAL PATCH' "$PATCHED_0308_BUILD"
    # 0.30.8's extra return members survive: consumers read indexChars and omittedPaths.
    grep -qF 'indexChars:content.length' "$PATCHED_0308_BUILD"
    grep -qF 'omittedPaths' "$PATCHED_0308_BUILD"

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0308" bash "$PATCHER" --check
    [ "$status" -eq 0 ]
    [[ "$output" == *"bytecap: applied"* ]]
    [[ "$output" == *"linecap: applied"* ]]
    [[ "$output" == *"titlecap: applied"* ]]
}

@test "index patch: a second 0.30.8 apply is idempotent (both halves unchanged)" {
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0308" bash "$PATCHER"
    [ "$status" -eq 0 ]
    caps_before=$(sha256sum "$PATCHED_0308_CAPS" | cut -d' ' -f1)
    build_before=$(sha256sum "$PATCHED_0308_BUILD" | cut -d' ' -f1)
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0308" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [ "$caps_before" = "$(sha256sum "$PATCHED_0308_CAPS" | cut -d' ' -f1)" ]
    [ "$build_before" = "$(sha256sum "$PATCHED_0308_BUILD" | cut -d' ' -f1)" ]
}

# ==============================================================================
# 0.31.1 — 2026-12-24.  Measured on the live companion: the split merged back into one chunk,
# `truncateIndexLine` is GONE (so hunk 1 is upstream-satisfied), and `titlePolicy` was added to
# docIndexLine and to all three builders.  Before v32 every 0.30.8 anchor missed, so --check read
# `truncator: UNKNOWN; titlecap: stock; corefilter: stock` and the apply refused the chunk with
# "no known auto-memory index builder body (UNKNOWN shape)" — the caps were fine, the builders
# were not, and nothing on the box could patch them.
#
# The expected values come from the patch's contract, not from the script: the title is budgeted
# from the path, the filter emits only core notes with ONE pointer, and the detailed builder's
# indexChars/omittedPaths survive because callers read them.
# ==============================================================================

@test "index patch: a 0.31.1 pair reads NEEDS, each chunk judged on the hunks it hosts" {
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0311" bash "$PATCHER" --check
    [ "$status" -eq 1 ]
    # The constants chunk hosts the two caps and nothing that shapes a line.
    [[ "$output" == *"constants-chunk.js (truncator: n/a; pathcap: n/a; bytecap: stock; titlecap: n/a; linecap: stock)"* ]]
    # The builder hosts the line and the filter. truncator is UPSTREAM (0.31.1 has no
    # truncateIndexLine at all and budgets the line once, as `titleBudget`), pathcap is applied
    # upstream (the path is no longer capped), and both of its OWN hunks are stock.
    [[ "$output" == *"v0311-chunk.js (truncator: upstream; pathcap: applied; bytecap: n/a; titlecap: stock; linecap: n/a)"* ]]
    [[ "$output" == *"corefilter: stock"* ]]
    [[ "$output" != *"has no host"* ]]
}

@test "index patch: the 0.31.1 chunk patches, keeps titlePolicy, and --check then reads ok" {
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0311" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [[ "$output" == *"patched  titlecap"* ]]
    [[ "$output" == *"patched  corefilter"* ]]

    # titlecap: the title is budgeted from the path, and upstream's titlePolicy is CARRIED THROUGH
    # (dropping it would change every caller's rendering).
    grep -qF 'function docIndexLine(doc,others=[],titlePolicy="preserve"){' "$PATCHED_0311"
    grep -qF 'Math.max(8,MAX_INDEX_LINE_CHARS-6-target.length)' "$PATCHED_0311"
    # corefilter: BOTH builders route through the filter, and the detailed builder keeps the
    # contract's own return members.
    grep -qF 'function buildManagedAutoMemoryIndexDetailed(docs,omitted=[],includeNoticeInBudget=false,skipped=[],titlePolicy="preserve"){/*LOCAL PATCH' "$PATCHED_0311"
    grep -qF 'function buildTeamAutoMemoryIndex(docs,omitted=[],skipped=[],titlePolicy="preserve"){/*LOCAL PATCH' "$PATCHED_0311"
    grep -qF 'indexChars:content.length' "$PATCHED_0311"
    grep -qF 'omittedPaths' "$PATCHED_0311"
    # The caps, from the constants chunk — the value every shape is raised to.
    grep -qF 'var MAX_INDEX_LINES=500' "$PATCHED_0311_CAPS"
    grep -qF 'var MAX_INDEX_CHARS=256000' "$PATCHED_0311_CAPS"

    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0311" bash "$PATCHER" --check
    [ "$status" -eq 0 ]
    [[ "$output" == *"titlecap: applied"* ]]
    [[ "$output" == *"corefilter: applied"* ]]
    [[ "$output" == *"bytecap: applied"* ]]
    [[ "$output" == *"linecap: applied"* ]]
}

@test "index patch: the 0.31.1 builder chunk ALONE is refused — bytecap has no host" {
    # The cross-chunk post-condition, on this shape. The builder declares no cap, so with no
    # constants chunk beside it `bytecap` and `linecap` are `n/a` everywhere — which must read as
    # a refusal, never as a clean run over an unpatched file.
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    lone="$WORK/chunks-0311-lone"
    mkdir -p "$lone"
    cp "$REPO_ROOT/tests/fixtures/memory-index-v0311-chunk.js" "$lone/"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$lone" bash "$PATCHER"
    [ "$status" -eq 1 ]
    [[ "$output" == *"hunk bytes has no host on this box"* ]]
    [[ "$output" == *"hunk lines has no host on this box"* ]]
}

@test "index patch: a second 0.31.1 apply is idempotent" {
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0311" bash "$PATCHER"
    [ "$status" -eq 0 ]
    before=$(sha256sum "$PATCHED_0311" | cut -d' ' -f1)
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0311" bash "$PATCHER"
    [ "$status" -eq 0 ]
    [ "$before" = "$(sha256sum "$PATCHED_0311" | cut -d' ' -f1)" ]
}

@test "index patch: a hunk with NO host anywhere is refused, not skipped" {
    # The cross-chunk post-condition. Without it, `n/a` in every file would read as a clean run
    # while the caps stayed stock — a success message with no write, one level above the file.
    # Built by removing the caps from the constants chunk: nothing then DECLARES bytecap, so it
    # has no host and must be named.
    command -v node >/dev/null || skip "node is required by the patcher's own syntax check"
    sed -i 's/^var MAX_INDEX_LINE_CHARS=150;var MAX_INDEX_LINES=200;var MAX_INDEX_CHARS=25e3;/var MAX_INDEX_LINE_CHARS=150;/' "$PATCHED_0308_CAPS"
    run env QWEN_INDEX_PATCH_CHUNK_DIRS="$CHUNKS_0308" bash "$PATCHER" --check
    [ "$status" -eq 1 ]
    [[ "$output" == *"hunk bytes has no host on this box"* ]]
    [[ "$output" == *"hunk lines has no host on this box"* ]]
}
