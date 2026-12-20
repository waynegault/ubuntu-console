/* 0.30.8 SPLIT FIXTURE — the builder chunk.
 *
 * Measured 2026-12-20 from the live companion, `dist/qwen-cli/chunks/chunk-UGMLQSVE.js`.  It
 * declares NO cap (the constants live in `memory-index-v0308-constants-chunk.js`) and hosts the
 * hunks that shape the LINE and the FILTER: docIndexLine (titlecap), encodeIndexPathTarget
 * (pathcap), assembleIndex, and the two builders (corefilter).
 *
 * The shapes that matter, each copied verbatim from the chunk:
 *   - docIndexLine budgets only the DESCRIPTION.  The title is sanitized (120 by default) and
 *     used uncapped, so a long title eats the hook's room and the line loses its description.
 *   - `room=MAX_INDEX_LINE_CHARS-link2.length` is the upstream property that makes the truncator
 *     hunk report `upstream`: the link itself is never cut.
 *   - buildManagedAutoMemoryIndex is a ONE-LINE WRAPPER over buildManagedAutoMemoryIndexDetailed,
 *     and the enumeration (with `skipped`) lives in the detailed body.  That split is what made
 *     the old anchors report `corefilter: applied` over an unpatched managed builder.
 *
 * `MAX_INDEX_LINE_CHARS` and friends are DECLARED IN THE OTHER CHUNK, so they are undefined here
 * exactly as they are at runtime; the patcher only parses this file with `node --check` and the
 * cases below never execute these builders for their output.
 */
function truncateIndexField(value,limit){if(value.length<=limit){return value}let head=value.slice(0,limit-1);return`${head.trimEnd()}\u2026`}__name(truncateIndexField,"truncateIndexField");
function sanitizeIndexField(value){const cleaned=value.replace(/\s+/g," ").trim();return truncateIndexField(cleaned,MAX_INDEX_FIELD_CHARS)}__name(sanitizeIndexField,"sanitizeIndexField");
function encodeIndexPathTarget(value){const chars=[...value].slice(0,MAX_INDEX_FIELD_CHARS);return chars.join("")}__name(encodeIndexPathTarget,"encodeIndexPathTarget");
function formatIndexEntry({link,description,suffix}){return`${link}${description===void 0?"":`${INDEX_HOOK_SEPARATOR}${description}`}${suffix}`}__name(formatIndexEntry,"formatIndexEntry");
function docIndexLine(doc,others=[]){const title=sanitizeIndexField(doc.title)||doc.type;const link2=`- [${title}](${encodeIndexPathTarget(doc.relativePath)})`;let also="";for(const other of others){const target=encodeIndexPathTarget(other.relativePath);const next=also?`${also}, ${target}`:target;if(link2.length+INDEX_ALSO_OPEN.length+next.length+1>MAX_INDEX_LINE_CHARS){continue}also=next}const suffix=also?`${INDEX_ALSO_OPEN}${also})`:"";const room=MAX_INDEX_LINE_CHARS-link2.length-suffix.length-INDEX_HOOK_SEPARATOR.length;const description=sanitizeIndexField(doc.description)||doc.type;if(description.length>room&&room<MIN_INDEX_HOOK_CHARS){return formatIndexEntry({link:link2,description:void 0,suffix})}return formatIndexEntry({link:link2,description:truncateIndexField(description,room),suffix})}__name(docIndexLine,"docIndexLine");
function isImportedMemoryDocument(doc){return doc.imported===true}__name(isImportedMemoryDocument,"isImportedMemoryDocument");
function describeScanOmissions(ordered,omitted){return""}__name(describeScanOmissions,"describeScanOmissions");
function groupTeamDocsByDescription(docs){return docs.map(doc=>({primary:doc,others:[]}))}__name(groupTeamDocsByDescription,"groupTeamDocsByDescription");
function memoryCoreSplit(docs){return{core:docs,hidden:[],fallback:false}}__name(memoryCoreSplit,"memoryCoreSplit");
function memoryCorePointerLine(docs,more){return`> ${more} more`}__name(memoryCorePointerLine,"memoryCorePointerLine");
function memoryCoreFallbackNotice(docs){return"\n\n> fallback"}__name(memoryCoreFallbackNotice,"memoryCoreFallbackNotice");
function indexTruncationNotice(dropped,total){return INDEX_TRUNCATION_NOTICE_START+describeDroppedIndexEntries(dropped,total)}__name(indexTruncationNotice,"indexTruncationNotice");
function assembleIndex(lines){return lines.join("\n")}__name(assembleIndex,"assembleIndex");
function assembleIndexDetailed(lines){return{content:lines.join("\n"),droppedIndices:[]}}__name(assembleIndexDetailed,"assembleIndexDetailed");
function buildManagedAutoMemoryIndex(docs,_metadata,omitted=[],includeNoticeInBudget=false,skipped=[]){return buildManagedAutoMemoryIndexDetailed(docs,omitted,includeNoticeInBudget,skipped).content}__name(buildManagedAutoMemoryIndex,"buildManagedAutoMemoryIndex");
function buildManagedAutoMemoryIndexDetailed(docs,omitted=[],includeNoticeInBudget=false,skipped=[]){const ordered=[...docs].sort((a,b)=>Number(isImportedMemoryDocument(a))-Number(isImportedMemoryDocument(b)));const firstImported=ordered.findIndex(isImportedMemoryDocument);const assembled=assembleIndexDetailed(ordered.map(doc=>docIndexLine(doc)),describeScanOmissions(ordered,omitted),omitted.length,firstImported<0?0:firstImported,includeNoticeInBudget,skipped);const omittedPaths=[...assembled.droppedIndices.map(index=>ordered[index].relativePath),...omitted.map(doc=>doc.relativePath)];return{content:assembled.content,indexChars:assembled.content.length,omittedPaths}}__name(buildManagedAutoMemoryIndexDetailed,"buildManagedAutoMemoryIndexDetailed");
function buildTeamAutoMemoryIndex(docs,omitted=[],skipped=[]){return assembleIndex(groupTeamDocsByDescription(docs).map(({primary,others})=>docIndexLine(primary,others)),describeScanOmissions(docs,omitted),omitted.length,0,false,skipped)}__name(buildTeamAutoMemoryIndex,"buildTeamAutoMemoryIndex");
module.exports={docIndexLine,buildManagedAutoMemoryIndex,buildManagedAutoMemoryIndexDetailed};
