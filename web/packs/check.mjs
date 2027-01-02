// فحص حزم الأسئلة قبل النشر: node web/packs/check.mjs . إذا وُجد خطأ يتوقف النشر
import fs from 'node:fs';import path from 'node:path';import {fileURLToPath} from 'node:url';
const D=path.dirname(fileURLToPath(import.meta.url));globalThis.window={};(0,eval)(fs.readFileSync(path.join(D,'../../www/questions.js'),'utf8'));
const LG=window.LANGS,M=window.QMETA,err=[],seen=new Map,key=(q,o,k)=>(q.split('|')[0]+(k>=22&&k<=23?o.join():'')).toLowerCase().replace(/\s+/g,' ');
const opts=(q,m)=>{const p=q.split('|');return p.length>1?p.slice(1):String(m[2]||'').split('|')};
LG.en.q.forEach((q,i)=>seen.set(key(q,opts(q,M[i]),M[i][3]),'bank '+i));
const ix=JSON.parse(fs.readFileSync(path.join(D,'index.json'),'utf8'));if(!Array.isArray(ix.packs)||!Array.isArray(ix.off))err.push('index.json');
const script={ar:/[\u0600-\u06ff]/,ur:/[\u0600-\u06ff]/,hi:/[\u0900-\u097f]/,ru:/[\u0400-\u04ff]/,zh:/[\u4e00-\u9fff]/};let n=0;
for(const id of ix.packs){let k;try{k=JSON.parse(fs.readFileSync(path.join(D,id+'.json'),'utf8'))}catch(e){err.push(id+' '+e.message);continue}
  if(k.id!==id||!/^[\w-]{1,20}$/.test(id))err.push(id+' id');if(!k.m?.length||k.m.length>200)err.push(id+' size');
  for(const l in LG){const a=k.q?.[l];if(a?.length!==k.m.length){err.push(id+' '+l+' count');continue}
    a.forEach((q,i)=>{const w=`${id} ${l} ${i}`,m=k.m[i],o=opts(q,m),h=q.split('|')[0];
      if(!(m[0]>=0&&m[0]<=5&&m[1]>=1&&m[1]<=3))err.push(w+' meta');
      if(o.length!==4||new Set(o.map(x=>x.trim().toLowerCase())).size!==4||o.some(x=>!x.trim()||x.length>60))err.push(w+' options');
      if(h.length<3||h.length>170||/[<>{}]|https?:/.test(q))err.push(w+' text');
      if(script[l]&&!/\u2066/.test(h)&&!script[l].test(h))err.push(w+' script');
      if(l==='en'){const y=key(q,o,m[3]);if(seen.has(y))err.push(w+' duplicate of '+seen.get(y));seen.set(y,w);n++}})}}
console.log(err.length?err.join('\n'):`packs ok: ${ix.packs.length} packs, ${n} questions`);process.exit(err.length?1:0);
