// نسخة الويب: تحفظ ملفات اللعبة لتعمل دون اتصال. BUILD يتغير مع كل نشر
const C='ptm-BUILD',F=['./','index.html','questions.js','music.js','config.js','hero.jpg','manifest.webmanifest','icon-180.png','icon-192.png'];
self.addEventListener('install',e=>e.waitUntil(caches.open(C).then(c=>c.addAll(F.map(u=>new Request(u,{cache:'reload'})))).then(()=>self.skipWaiting())));
self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(k=>Promise.all(k.filter(x=>x.startsWith('ptm-')&&x!==C).map(x=>caches.delete(x)))).then(()=>self.clients.claim())));
self.addEventListener('fetch',e=>{const u=new URL(e.request.url);if(e.request.method!=='GET'||u.origin!==location.origin||u.pathname.endsWith('ads.json')||/\/(ads|packs)\//.test(u.pathname))return;
  e.respondWith(caches.open(C).then(c=>c.match(e.request,{ignoreSearch:true}).then(r=>r||fetch(e.request).then(x=>{if(x.ok&&u.pathname.includes('/fonts/'))c.put(e.request,x.clone());return x}))))});
