#!/bin/bash
# يجهّز نسخة الويب في المجلد _site. الاستخدام: web/build.sh <رابط الموقع> <رقم النشر>
set -euo pipefail
rm -rf _site && mkdir _site
cp www/index.html www/questions.js www/music.js www/config.js www/hero.jpg web/manifest.webmanifest web/sw.js web/advertise.html web/ads-i18n.js web/privacy.html web/icon-*.png web/_headers ads.json _site/
cp -r www/fonts _site/fonts
# حزم الأسئلة الجديدة، بعد فحصها
node web/packs/check.mjs
mkdir _site/packs && cp web/packs/*.json _site/packs/
[ -d ads ] && cp -r ads _site/ads
sed -i "s#BUILD#$2#" _site/sw.js
sed -i "s#adsUrl:'[^']*'#adsUrl:'ads.json'#;s#inviteUrl:'[^']*'#inviteUrl:'$1'#" _site/config.js
python3 - <<'P'
p='_site/index.html';h=open(p,encoding='utf8').read()
t='<link rel="manifest" href="manifest.webmanifest"><link rel="apple-touch-icon" href="icon-180.png"><link rel="icon" href="icon-192.png"><meta name="mobile-web-app-capable" content="yes"><meta name="apple-mobile-web-app-capable" content="yes"><meta name="apple-mobile-web-app-title" content="Climbrain"><meta name="theme-color" content="#12343b">'
# استقبال ملف اللاعب من العنوان القديم، فقط إن لم يكن هنا لاعب له نقاط
t+="""<script>if(location.hash.startsWith('#mv='))try{const o=JSON.parse(decodeURIComponent(location.hash.slice(4)));history.replaceState(null,'',location.pathname+location.search);
const old=document.referrer.startsWith('https://aalahmari27-cyber.github.io/'),has=(JSON.parse(localStorage.getItem('mt-players')||'[]')||[]).some(x=>x.p>0||x.best>0);
if(old&&!has)for(const k in o)if(/^mt-[a-z]+$/.test(k)&&typeof o[k]==='string')localStorage.setItem(k,o[k])}catch{history.replaceState(null,'',location.pathname)}</script>"""
s="<script>if('serviceWorker'in navigator)navigator.serviceWorker.register('sw.js').catch(()=>{})</script>"
assert '<title>' in h
h=h.replace('<title>',t+'<title>',1)
h=h.replace('</body>',s+'</body>',1) if '</body>' in h else h+s
open(p,'w',encoding='utf8').write(h)
P
# العنوان الذي يبدأ بـ www يحوّل إلى العنوان الأساسي حتى لا ينقسم ملف اللاعب بينهما
for f in index advertise privacy; do
  sed -i "0,/<title>/s#<title>#<script>if(location.hostname.startsWith('www.'))location.replace(location.href.replace('//www.','//'))</script><title>#" _site/$f.html
done
grep -q "api:{url:" _site/config.js
