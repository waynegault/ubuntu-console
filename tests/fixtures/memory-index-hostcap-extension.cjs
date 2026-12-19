// Fixture: the HOST bundle's index writer, reduced to the two functions the hostcap hunk rewrites.
//
// Verbatim `vdt` and `cts` from a stock 0.29.0 dist/extension.cjs, plus shims for the identifiers
// they close over. The full bundle is ~10 MB; this carries the same 1222-byte `cts` the hunk
// anchors on, which is what the case is about.
const wdt = `  > WARNING: MEMORY.md is too large; only part of it was written.`;
const xrn = `  > WARNING: MEMORY.md does not list every topic file.`;
const krn = 272;
const w = (a) => (a.length ? `\n\nDropped ${a.length}.` : "");
function vdt(t,e=0,n=200,r=25e3){let o=t.slice(0,n),s=t.slice(n),a=o.join(`
`);if(a.length<=r)return{content:a,dropped:s};let l=new Set,c=0,u=Math.min(e,o.length);for(let[f,m]of[[0,u],[u,o.length]])for(let h of[150,r])for(let g=f;g<m;g++){let y=o[g];if(l.has(g)||y.length>h)continue;let A=c+(l.size>0?1:0)+y.length;A>r||(c=A,l.add(g))}let d=[],p=[];for(let[f,m]of o.entries())(l.has(f)?d:p).push(m);return{content:d.join(`
`),dropped:[...p,...s]}}
function cts(t,e="",n=0,r=0,o=!1){let{content:s,dropped:a}=vdt(t,r);if(a.length===0&&!e)return s;let l=[];t.length>200&&l.push(`${t.length} entries (limit: ${200})`);let c=t.slice(0,200),u=c.join(`
`).length,d=c.map(S=>S.slice(0,150)).join(`
`).length,p=u>25e3&&d<=25e3;u>256000&&l.push(`${u} UTF-16 code units (limit: ${25e3}) \u2014 ${p?"index entries are too long":"cumulative index entry length"}`);let f=l.length>0?` ${l.join("; ")}.`:"",m=l.length===0?"":p?" Overlong entries already omit descriptions. Shorten their topic-file paths or frontmatter names, or merge topic files/remove obsolete ones. Editing only the generated index will not survive a rebuild.":u>25e3?" Shorten topic-file paths or frontmatter names/descriptions, or merge/remove topic files. Editing only the generated index will not survive a rebuild.":" Merge topic files or remove obsolete ones to reduce the index. Editing only the generated index will not survive a rebuild.",h=n>0?" Merge topic files or remove obsolete ones to reduce the file count.":"",g=l.length===0&&n>0?xrn:wdt,y=`${e}${m}${h}`,A=`${g}${f}`,w=S=>`${A}${bdt(S,t.length)}${y}`;if(!o)return s+w(a);let b=vdt(t,r,198,25e3-A.length-y.length-krn);return b.content+w(b.dropped)}
module.exports = { cts, vdt };
