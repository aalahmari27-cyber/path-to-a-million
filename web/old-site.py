# نسخة العنوان القديم (github.io): تنقل الزائر إلى climbrain.com ومعه ملفه ونقاطه. دون اتصال تبقى اللعبة المحفوظة تعمل
import re
N='https://climbrain.com/'
MOVE="""<script>if(navigator.onLine&&location.hostname.endsWith('.github.io'))try{let o={},s='';for(let i=0;i<localStorage.length;i++){const k=localStorage.key(i);if(k.startsWith('mt-')&&!['mt-packs','mt-pkat','mt-ads','mt-tops'].includes(k))o[k]=localStorage.getItem(k)}
const c=()=>encodeURIComponent(JSON.stringify(o));s=c();if(s.length>6e4){delete o['mt-seen'];delete o['mt-hid'];s=c()}
location.replace('%s'+location.search+(o['mt-players']&&s.length<2e5?'#mv='+s:''))}catch{location.replace('%s')}</script>"""%(N,N)
GO="""<script>if(navigator.onLine&&location.hostname.endsWith('.github.io'))location.replace('%s'+location.search+location.hash)</script>"""
for f,s in(('index',MOVE),('advertise',GO%(N+'advertise')),('privacy',GO%(N+'privacy'))):
    p='_site/%s.html'%f;h=open(p,encoding='utf8').read();assert '<meta charset="utf-8">' in h or '<meta charset=' in h
    h=re.sub(r'(<meta charset=[^>]*>)',lambda m:m[1]+'<meta name="referrer" content="origin">'+s,h,count=1);open(p,'w',encoding='utf8').write(h)
