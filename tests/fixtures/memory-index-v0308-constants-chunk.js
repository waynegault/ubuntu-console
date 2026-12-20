/* 0.30.8 SPLIT FIXTURE — the constants chunk.
 *
 * Measured 2026-12-20 from the live companion, `dist/qwen-cli/chunks/chunk-URBZWDTM.js`: 0.30.8
 * divided the memory-index code between two chunks, and this is the half that carries the CAPS
 * and the budget helper.  The other half (`memory-index-v0308-builder-chunk.js`) carries
 * docIndexLine, assembleIndex and the builders, and declares NO cap at all.
 *
 * Why both halves are needed: before v31 the applier required every hunk to find its anchor in
 * every file, so it refused BOTH chunks at the first missing anchor and neither the caps nor the
 * title budget could be raised on any 0.30.8 tree.
 *
 * The bodies below are byte-for-byte the chunk's, NOT tidied: the patcher's anchors are matched
 * against `const entries=lines.slice(0,maxLines);` and the exact early return, and a reformatted
 * copy fails for the wrong reason.  The first draft of this fixture used spaces around `=` and an
 * `if (raw.length <= maxChars)` guard; the apply refused it, which is the harness disagreeing
 * with the fixture rather than with the code.
 */
var MAX_INDEX_LINE_CHARS=150;var MAX_INDEX_LINES=200;var MAX_INDEX_CHARS=25e3;var SMALL_CONTEXT_WINDOW=128e3;
var INDEX_TRUNCATION_NOTICE_START="\n\n> WARNING: MEMORY.md is too large";
var MAX_NAMED_DROPPED_ENTRIES=8;
function describeDroppedIndexEntries(dropped,total,unit="entries",droppedCount){const removed=dropped.filter(line=>line.trim().length>0);if(removed.length===0){return""}const count=droppedCount??removed.length;return` Dropped ${count} of ${total} ${unit}.`}__name(describeDroppedIndexEntries,"describeDroppedIndexEntries");
function trimIndexToBudgetWithIndices(lines,priorityPrefixLength=0,maxLines=MAX_INDEX_LINES,maxChars=MAX_INDEX_CHARS){const entries=lines.slice(0,maxLines);const overLineCap=lines.slice(maxLines);const overLineCapIndices=overLineCap.map((_,idx)=>maxLines+idx);const raw=entries.join("\n");if(raw.length<=maxChars){return{content:raw,dropped:overLineCap,droppedIndices:overLineCapIndices}}const kept=new Set;let size=0;const boundary=Math.min(priorityPrefixLength,entries.length);for(const[start,end]of[[0,boundary],[boundary,entries.length]]){for(const limit of[MAX_INDEX_LINE_CHARS,maxChars]){for(let index=start;index<end;index++){const line=entries[index];if(kept.has(index)||line.length>limit){continue}const next=size+(kept.size>0?1:0)+line.length;if(next>maxChars){continue}size=next;kept.add(index)}}}const surviving=[];const dropped=[];const droppedIndices=[];for(const[index,line]of entries.entries()){if(kept.has(index)){surviving.push(line)}else{dropped.push(line);droppedIndices.push(index)}}return{content:surviving.join("\n"),dropped:[...dropped,...overLineCap],droppedIndices:[...droppedIndices,...overLineCapIndices]}}__name(trimIndexToBudgetWithIndices,"trimIndexToBudgetWithIndices");
function trimIndexToBudgetDetailed(lines,priorityPrefixLength=0,maxLines=MAX_INDEX_LINES,maxChars=MAX_INDEX_CHARS){const{content,dropped}=trimIndexToBudgetWithIndices(lines,priorityPrefixLength,maxLines,maxChars);return{content,dropped}}__name(trimIndexToBudgetDetailed,"trimIndexToBudgetDetailed");
module.exports={trimIndexToBudgetWithIndices,trimIndexToBudgetDetailed,MAX_INDEX_LINES,MAX_INDEX_CHARS};
