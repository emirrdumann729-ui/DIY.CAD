/* ---------- Kayıt: her değişiklik anında localStorage'a yazılır ---------- */
const ANAHTAR='yazarlari_kesfet_v1',$=s=>document.querySelector(s);
const bos=()=>({v:1,ad:'',adT:0,q:{},son:[],gun:{},not:{},kart:{},bas:{},tekrar:0,ipsiz:0,ses:null,sesT:0,sifir:0});
const esc=s=>String(s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const bugun=(d=new Date)=>d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0')+'-'+String(d.getDate()).padStart(2,'0');
const nesne=x=>x&&typeof x==='object'&&!Array.isArray(x)?x:{},say=x=>Number.isFinite(+x)?+x:0;
/* Dışarıdan gelen (yedek, başka sekme, bulut) kaydı doğrular. */
function temizle(x){
  x=nesne(x);const s=bos();
  s.ad=String(x.ad||'').slice(0,40);s.adT=say(x.adT);s.sifir=say(x.sifir);s.sesT=say(x.sesT);s.tekrar=say(x.tekrar);s.ipsiz=say(x.ipsiz);
  for(const[k,v]of Object.entries(nesne(x.q)))if(sBy[k]&&Array.isArray(v))s.q[k]=[say(v[0]),say(v[1]),say(v[2]),v[3]?1:0];
  if(Array.isArray(x.son))for(const r of x.son)if(r&&say(r.t))s.son.push({t:say(r.t),ad:String(r.ad||'').slice(0,80),d:say(r.d),n:say(r.n),sn:say(r.sn)});
  for(const[k,v]of Object.entries(nesne(x.gun)))if(/^\d{4}-\d\d-\d\d$/.test(k)&&Array.isArray(v))s.gun[k]=[say(v[0]),say(v[1]),say(v[2])];
  for(const[k,v]of Object.entries(nesne(x.not)))if((yBy[k]||k==='genel')&&Array.isArray(v))s.not[k]=[String(v[0]).slice(0,20000),say(v[1])];
  for(const[k,v]of Object.entries(nesne(x.kart)))if(yBy[k]&&Array.isArray(v))s.kart[k]=[v[0]?1:0,say(v[1])];
  for(const[k,v]of Object.entries(nesne(x.bas)))if(BASARIM.some(b=>b[0]===k))s.bas[k]=say(v);
  const e=x.ses;
  if(e&&Array.isArray(e.s)&&e.s.length&&e.s.every(i=>i&&sBy[i.q]&&Array.isArray(i.o)&&[...i.o].sort().join('')==='0123'))
    s.ses={t:say(e.t),ad:String(e.ad||'').slice(0,80),k:nesne(e.k),i:Math.min(Math.max(0,say(e.i)|0),e.s.length-1),sn:say(e.sn),bitti:!!e.bitti,s:e.s.map(i=>({q:i.q,o:i.o,c:[0,1,2,3].includes(i.c)?i.c:-1,h:say(i.h),e:(Array.isArray(i.e)?i.e:[]).filter(n=>[1,2,3].includes(n))}))};
  return s;
}
/* İki kaydı birleştirir: her soruda, notta ve kartta yeni olan kazanır, hiçbir ilerleme silinmez. */
function birlestir(a,b){
  const z=Math.max(a.sifir,b.sifir);if(a.sifir<z)a=bos();if(b.sifir<z)b=bos();
  const s=bos(),yeni=(k,i)=>{s[k]={...a[k]};for(const[n,v]of Object.entries(b[k]))if(!s[k][n]||v[i]>s[k][n][i])s[k][n]=v};
  s.sifir=z;yeni('q',2);yeni('not',1);yeni('kart',1);
  [s.ad,s.adT]=b.adT>a.adT?[b.ad,b.adT]:[a.ad,a.adT];[s.ses,s.sesT]=b.sesT>a.sesT?[b.ses,b.sesT]:[a.ses,a.sesT];
  const m=new Map;for(const r of[...a.son,...b.son])m.set(r.t,r);s.son=[...m.values()].sort((x,y)=>x.t-y.t);
  s.gun={...a.gun};for(const[k,v]of Object.entries(b.gun))s.gun[k]=s.gun[k]?v.map((x,i)=>Math.max(x,s.gun[k][i])):v;
  s.bas={...b.bas,...a.bas};s.tekrar=Math.max(a.tekrar,b.tekrar);s.ipsiz=Math.max(a.ipsiz,b.ipsiz);
  return s;
}
const BASARIM=[
  ['ilk','İlk adım','İlk testini bitir',s=>s.son.length>=1],
  ['tam','Kusursuz','10 soruluk bir testi 10 doğruyla bitir',s=>s.son.some(r=>r.n>=10&&r.d===r.n)],
  ['ipsiz','Kendi başına','Bir testi ipucu almadan en az 8 doğruyla bitir',s=>s.ipsiz>=1],
  ['on','Isındım','10 test bitir',s=>s.son.length>=10],
  ['elli','Test kurdu','50 test bitir',s=>s.son.length>=50],
  ['d100','Yüzler kulübü','100 farklı soruyu doğru cevapla',(s,o)=>o.dogru>=100],
  ['d500','Beş yüz sayfa','500 farklı soruyu doğru cevapla',(s,o)=>o.dogru>=500],
  ['d1500','Edebiyat denizi','1500 farklı soruyu doğru cevapla',(s,o)=>o.dogru>=1500],
  ['y10','Tanışma','10 yazarı öğren',(s,o)=>o.y.size>=10],
  ['y50','Edebî çevre','50 yazarı öğren',(s,o)=>o.y.size>=50],
  ['yhepsi','Bütün yazarlar','Bütün yazarları öğren',(s,o)=>o.y.size>=YZ.length],
  ['e50','Kitap rafı','50 eseri öğren',(s,o)=>o.e.size>=50],
  ['e200','Kütüphane','200 eseri öğren',(s,o)=>o.e.size>=200],
  ['g3','Üç gün üst üste','3 gün art arda soru çöz',(s,o)=>o.seriMax>=3],
  ['g7','Bir hafta','7 gün art arda soru çöz',(s,o)=>o.seriMax>=7],
  ['gezgin','Gezgin','Her dönemden en az bir soruyu doğru cevapla',(s,o)=>o.donem.size>=DONEM.length],
  ['tekrar','Hatadan ders','“Yanlışlarımı tekrar et” ile bir test bitir',s=>s.tekrar>=1],
  ['saat','Bir saatlik emek','Toplam 60 dakika çalış',(s,o)=>o.sn>=3600]
];
let S=bos(),yerel=true,bulut=null,bulutZ=0,bulutYaz=false,bulutSon='',giden='';
const oku=()=>{try{const v=localStorage.getItem(ANAHTAR);return v?temizle(JSON.parse(v)):null}catch(e){return null}};
function kaydet(){
  try{localStorage.setItem(ANAHTAR,JSON.stringify(S));yerel=true}catch(e){yerel=false}
  gosterge();bulutla();
}
function gosterge(){
  const k=$('#kayit'),ok=yerel||bulut;k.className='';void k.offsetWidth;k.className=ok?'yeni':'hata';
  k.lastElementChild.textContent=ok?'Kaydedildi':'Kaydedilemiyor';k.title=ok?'Son kayıt: '+new Date().toLocaleTimeString('tr-TR'):'Tarayıcı kayda izin vermiyor. Gizli sekmede olabilirsin.';
}
/* Sayfa Claude'da yayımlandıysa kayıt hesaba da yazılır; indirilen dosyada bu bölüm çalışmaz. */
function bulutla(){if(!bulut)return;clearTimeout(bulutZ);bulutZ=setTimeout(bulutGonder,900)}
async function bulutGonder(){
  if(bulutYaz)return bulutla();const j=JSON.stringify(S);if(j===bulutSon)return;
  bulutYaz=true;giden=j;try{await bulut.set({kayit:j,t:Date.now()});bulutSon=j}catch(e){}bulutYaz=false;
}
async function bulutAc(){
  try{
    if(!window.claude?.use)return;const[db,user]=await Promise.all([claude.use('db'),claude.use('user')]);
    const id=db&&user&&await user.id();if(!id)return;
    const doc=db.doc('data/users/'+id+'/ilerleme');
    doc.onSnapshot(sn=>{
      if(!sn.exists&&sn.metadata?.fromCache)return;
      if(sn.exists){const j=sn.data().kayit;if(j!==bulutSon&&j!==giden){bulutSon=j;try{al(temizle(JSON.parse(j)))}catch(e){}}}
      if(!bulut){bulut=doc;gosterge();bulutla()}
    },()=>{});
  }catch(e){}
}
function al(d){const o=JSON.stringify(S);S=birlestir(S,d);ozetle();if(JSON.stringify(S)!==o){kaydet();if(!/^(INPUT|TEXTAREA)$/.test(document.activeElement?.tagName))ciz()}}

/* ---------- Özet: öğrenilenler, seri, başarımlar ---------- */
let O;
function ozetle(){
  const y=new Set,e=new Set,donem=new Set;let dogru=0,yanlis=0,td=0,ty=0;const g={};
  for(const q of SORU){const v=S.q[q.id];g[q.g]??=[0,0,0,0];g[q.g][3]++;if(!v)continue;g[q.g][0]++;g[q.g][1]+=v[0];g[q.g][2]+=v[0]+v[1];td+=v[0];ty+=v[1];if(!v[3])yanlis++;if(v[0]){dogru++;donem.add(q.d);for(const x of q.e)e.add(x)}}
  for(const a of YZ){const L=sYazar[a.id]||[];if(L.filter(q=>S.q[q.id]?.[0]).length>=Math.min(2,L.length))y.add(a.id)}
  const G=Object.keys(S.gun).filter(k=>S.gun[k][1]>0).sort();let seriMax=0,n=0,on=null;
  for(const k of G){const t=new Date(k+'T12:00').getTime();n=on&&Math.round((t-on)/864e5)===1?n+1:1;on=t;seriMax=Math.max(seriMax,n)}
  const fark=on?Math.round((new Date(bugun()+'T12:00')-on)/864e5):9;
  O={y,e,donem,dogru,yanlis,td,ty,g,seriMax,seri:fark<=1?n:0,sn:Object.values(S.gun).reduce((a,v)=>a+v[0],0)};
}
function basarimlar(){for(const[k,ad,,f]of BASARIM)if(!S.bas[k]&&f(S,O)){S.bas[k]=Date.now();bildir('Yeni başarım: '+ad)}}
let bZ;const bildir=t=>{$('.bildir')?.remove();const d=document.createElement('div');d.className='bildir';d.setAttribute('role','status');d.textContent=t;document.body.append(d);clearTimeout(bZ);bZ=setTimeout(()=>d.remove(),3200)};

/* ---------- Test motoru ---------- */
/* Yeni sorular bitmeden soru tekrar gelmez: seçilen grup > aynı dönemin öbür grubu > yanlışlar > en eski çözülenler. */
function sec(k,n=10){
  let H;
  if(k.y)H=[sYazar[k.y]||[]];
  else if(k.yanlis)H=[SORU.filter(q=>S.q[q.id]&&!S.q[q.id][3])];
  else if(k.g){const d=gBy[k.g].d;H=[sGrup[k.g],SORU.filter(q=>q.d===d&&q.g!==k.g)]}
  else if(k.d)H=[SORU.filter(q=>q.d===k.d)];
  else H=[SORU];
  const T=H.flat(),yn=T.filter(q=>S.q[q.id]&&!S.q[q.id][3]),es=T.filter(q=>S.q[q.id]?.[3]);
  yn.sort((a,b)=>S.q[a.id][2]-S.q[b.id][2]);es.sort((a,b)=>S.q[a.id][2]-S.q[b.id][2]);
  const sira=k.yanlis?[kar(yn)]:[...H.map(h=>kar(h.filter(q=>!S.q[q.id]))),yn,es];
  const R=[],kul=new Set;
  for(const L of sira)for(const kat of[1,0]){
    for(const q of L){
      if(R.length>=n)break;if(kul.has(q.key))continue;
      if(kat){if(R.filter(r=>r.tip===q.tip).length>=3)continue;if(!k.y&&R.filter(r=>r.y[0]&&r.y[0]===q.y[0]).length>=2)continue;if(R.some(r=>r.e.some(x=>q.e.includes(x))||(q.t&&r.t===q.t)))continue}
      kul.add(q.key);R.push(q);
    }
    if(R.length>=n)break;
  }
  return kar(R);
}
const kapsamAd=k=>k.y?yBy[k.y].ad:k.yanlis?'Yanlışlarım':k.g?gBy[k.g].ad:k.d?dBy[k.d].ad:'Karışık test';
const kapsamD=k=>k.y?yBy[k.y].d:k.g?gBy[k.g].d:k.d||'genel';
function basla(k){
  const L=sec(k);if(!L.length)return bildir(k.yanlis?'Tekrar edilecek yanlışın yok':'Bu bölümde soru yok');
  S.ses={t:Date.now(),k,ad:kapsamAd(k),i:0,sn:0,bitti:false,s:L.map(q=>({q:q.id,o:kar([0,1,2,3]),c:-1,h:0,e:[]}))};S.sesT=Date.now();kaydet();
  if(location.hash==='#test')ciz();else location.hash='test';
}
function cevapla(c){
  const s=S.ses,it=s?.s[s.i];if(!it||it.c>=0||s.bitti||it.e.includes(c))return;
  it.c=c;const d=c===0,v=S.q[it.q]||[0,0,0,0];S.q[it.q]=[v[0]+(d?1:0),v[1]+(d?0:1),Date.now(),d?1:0];
  const g=S.gun[bugun()]||[0,0,0];S.gun[bugun()]=[g[0],g[1]+1,g[2]+(d?1:0)];
  S.sesT=Date.now();ozetle();basarimlar();kaydet();ciz(true);$('#ileri')?.focus({preventScroll:true});$('.geri-b')?.scrollIntoView({block:'nearest',behavior:matchMedia('(prefers-reduced-motion:reduce)').matches?'auto':'smooth'});
}
function ileri(){
  const s=S.ses;if(!s||s.s[s.i].c<0)return;
  if(s.i<s.s.length-1){s.i++;S.sesT=Date.now();kaydet();ciz()}
  else{
    const d=s.s.filter(i=>i.c===0).length;
    if(!s.bitti){s.bitti=true;S.son.push({t:Date.now(),ad:s.ad,d,n:s.s.length,sn:s.sn});if(s.k.yanlis)S.tekrar++;if(d>=8&&s.s.every(i=>!i.h))S.ipsiz++}
    S.sesT=Date.now();ozetle();basarimlar();kaydet();location.hash='sonuc';
  }
}
function ipucu(){
  const s=S.ses,it=s.s[s.i],q=sBy[it.q];if(it.c>=0)return;
  if(it.h<q.h.length)it.h++;else if(!it.e.length){it.h++;it.e=[1+Math.floor(Math.random()*3)]}else return;
  S.sesT=Date.now();kaydet();ciz(true);
}

/* ---------- Ekranlar ---------- */
const yz=(a,b)=>b?Math.round(100*a/b):0,cub=(p,c='')=>`<div class="cub ${c}"><i style="width:${p}%"></i></div>`;
const sure=s=>s<60?'1 dakikadan az':s<3600?Math.floor(s/60)+' dk':Math.floor(s/3600)+' sa '+Math.floor(s%3600/60)+' dk';
const dYaz=d=>YZ.filter(y=>y.d===d),dIl=d=>{const L=dBy[d].grup.map(g=>O.g[g.id]||[0,0,0,0]);return L.reduce((a,b)=>a.map((x,i)=>x+b[i]),[0,0,0,0])};
const harf=a=>a.split(' ').filter(w=>!/^(Hoca|Hacı|Âşık|Şeyh|Efendi|Paşa)$/.test(w)||a.split(' ').length<2).map(w=>w[0]).slice(0,2).join('')||a[0];
const ogr=(v,t='Öğrenildi')=>v?`<span class="ogr">${t}</span>`:'<span class="ogr y">Çalışılacak</span>';
const CINI='<svg class="cini" aria-hidden="true"><defs><pattern id="cn" width="96" height="96" patternUnits="userSpaceOnUse"><path d="M48 6q16 22 0 42-16-20 0-42zM48 90q16-22 0-42-16 20 0 42zM6 48q22-16 42 0-20 16-42 0zM90 48q-22-16-42 0 20 16 42 0z" fill="#fff"/><circle r="13" fill="none" stroke="#fff" stroke-width="5"/><circle cx="96" r="13" fill="none" stroke="#fff" stroke-width="5"/><circle cy="96" r="13" fill="none" stroke="#fff" stroke-width="5"/><circle cx="96" cy="96" r="13" fill="none" stroke="#fff" stroke-width="5"/></pattern></defs><rect width="100%" height="100%" fill="url(#cn)"/></svg>';
const yazarSat=y=>`<li><a href="#yazar-${y.id}"><span class="har" style="--r:${RENK[y.d]}">${harf(y.ad)}</span><span><b>${y.ad}</b><small>${y.yil} · ${y.oz}</small></span>${ogr(O.y.has(y.id))}</a></li>`;
const E={
ana(){
  const s=S.ses&&!S.ses.bitti?S.ses:null,b=S.gun[bugun()]||[0,0,0];
  return `<section class="hero">${CINI}<div class="ic"><div class="sol"><h1>${s?'Testin kaldığı yerde duruyor':O.td+O.ty?'Bugün hangi yazarı keşfediyoruz?':'Türk edebiyatını yazar yazar keşfet'}</h1>
  <div class="isim"><label for="ad">Adın</label><input id="ad" maxlength="40" autocomplete="given-name" placeholder="Adını yaz" value="${esc(S.ad)}"></div>
  <div class="sira">${s?`<a class="btn mer" href="#test">Devam et: ${esc(s.ad)}, soru ${s.i+1}/${s.s.length}</a><button class="btn bos" data-a="basla" data-k="{}">Yeni karışık test</button>`:`<button class="btn mer" data-a="basla" data-k="{}">Karışık teste başla</button>`}${O.yanlis?`<button class="btn bos" data-a="basla" data-k='{"yanlis":1}'>Yanlışlarımı tekrar et (${O.yanlis})</button>`:''}</div>
  <div class="ozet"><span><b>${b[1]}</b>soru bugün</span><span><b>${O.seri}</b>gün seri</span><span><b>${O.y.size}/${YZ.length}</b>yazar öğrenildi</span></div></div>${kedi('genel',s?'dusunen':'mutlu')}</div></section>
  <div class="ic bant"><h2 style="margin-bottom:18px">Dönemler</h2><div class="donemler">${DONEM.map(d=>{const i=dIl(d.id);return`<a class="donem" href="#donem-${d.id}" style="--r:${RENK[d.id]}"><span class="res">${kapak(d.id)}${kedi(d.id,'mutlu')}</span><span class="yz"><h3>${d.ad}</h3><p>${d.alt}</p><span class="kk">${i[0]}/${i[3]} soru çözüldü</span>${cub(yz(i[0],i[3]))}</span></a>`}).join('')}</div></div>`},
donem(id){
  const d=dBy[id];if(!d)return E.ana();const i=dIl(id),Y=dYaz(id);
  return `<section class="dbas" style="--r:${RENK[id]}">${kapak(id)}<div class="ic"><div class="sol"><a class="geri" href="#ana">Bütün dönemler</a><h1>${d.ad}</h1><p>${d.yil}. ${d.alt}.</p><div class="sira"><button class="btn mer" data-a="basla" data-k='{"d":"${id}"}'>Bu dönemden test</button></div></div>${kedi(id,'mutlu')}</div></section>
  <div class="ic bant"><p class="alt" style="margin-bottom:24px">${i[0]}/${i[3]} soru çözüldü${i[2]?`, başarı %${yz(i[1],i[2])}`:''}${Y.length?`. ${Y.filter(y=>O.y.has(y.id)).length}/${Y.length} yazar öğrenildi`:''}.</p><div class="gruplar">${d.grup.map(g=>{const v=O.g[g.id];return`<section style="--r:${RENK[id]}"><div class="ybas"><h2>${g.ad}</h2>${cub(yz(v[0],v[3]),'a')}<div class="sira"><button class="btn" data-a="basla" data-k='{"g":"${g.id}"}'>Test çöz</button>${g.t?'':`<a class="btn bos" href="#kartlar-${g.id}">Kartlarla çalış</a>`}</div></div>
  ${g.t?`<ul class="bilgi">${g.t.map(t=>`<li><b>${t.ad}</b> <span class="alt kk">${t.ait}</span><br>${t.b.map(esc).join(' ')}</li>`).join('')}</ul>`:`<ul class="yl">${g.y.filter(y=>!y.an).map(yazarSat).join('')}</ul>${g.y.filter(y=>y.an).map(y=>`<h3 style="margin-top:24px">Anonim eserler</h3>${eserL(y.e)}`).join('')}`}</section>`}).join('')}</div></div>`},
yazar(id){
  const y=yBy[id];if(!y||y.an)return E.kesfet();const L=sYazar[id]||[],c=L.filter(q=>S.q[q.id]?.[0]).length;
  return `<section class="dbas" style="--r:${RENK[y.d]}">${kapak(y.d)}<div class="ic"><div class="sol"><a class="geri" href="#donem-${y.d}">${dBy[y.d].ad}</a><h1>${y.ad}</h1><p>${y.yil}. ${y.oz}.</p><div class="sira"><button class="btn mer" data-a="basla" data-k='{"y":"${id}"}'>${y.ad.split(' ').length>2?'Bu sanatçıdan':y.ad+' için'} test</button></div></div>${kedi(y.d,O.y.has(id)?'mutlu':'dusunen')}</div></section>
  <div class="ic bant yazar" style="--r:${RENK[y.d]}"><div><section><h2>Bilmen gerekenler</h2><ul class="bilgi">${y.b.map(b=>`<li>${esc(b)}</li>`).join('')}</ul></section>${y.e.length?`<section><h2>Eserleri</h2>${eserL(y.e)}</section>`:''}</div>
  <div><section class="kutu"><h3>${O.y.has(id)?'Bu sanatçıyı öğrendin':'Öğrenme durumu'}</h3><p>${L.length} sorudan ${c} tanesini doğru cevapladın.${O.y.has(id)?'':' Öğrenildi sayılması için 2 farklı doğru gerekir.'}</p>${cub(yz(c,L.length),'a')}</section>
  <section class="kutu"><label for="not-${id}"><h3>Notların</h3></label><textarea id="not-${id}" data-not="${id}" placeholder="Aklında kalması için kısa bir not yaz. Yazdıkça kaydedilir.">${esc(S.not[id]?.[0]||'')}</textarea></section></div></div>`},
kesfet(){
  return `<div class="ic bant"><h1>Keşfet</h1><p class="alt" style="margin:8px 0 18px">${YZ.length} sanatçı, ${ESER.length} eser, ${TUR.length} tür ve biçim.</p><input class="ara" id="ara" type="search" autocomplete="off" aria-label="Yazar, eser, kişi ya da tür ara" placeholder="Yazar, eser, roman kişisi ya da tür ara" value="${esc(UI.ara)}">
  <div class="sek" role="group" aria-label="Liste">${[['yazar','Sanatçılar'],['eser','Eserler'],['tur','Türler'],['not','Notlarım']].map(([k,a])=>`<button data-a="sek" data-k="${k}" aria-pressed="${UI.sek===k}">${a}</button>`).join('')}</div><div id="liste">${liste()}</div></div>`},
test(){
  const s=S.ses;if(!s)return `<div class="ic bant test"><h1>Devam eden test yok</h1><p style="margin:12px 0 20px">Karışık bir testle başlayabilir ya da ana sayfadan dönem seçebilirsin.</p><div class="sira"><button class="btn" data-a="basla" data-k="{}">Karışık teste başla</button><a class="btn bos" href="#ana">Dönemlere git</a></div></div>`;
  if(s.bitti)return E.sonuc();
  const it=s.s[s.i],q=sBy[it.q],b=it.c>=0,d=it.c===0,son=s.s.slice(0,s.i+1).filter(x=>x.c>0).length;
  const duy=b?(d?'mutlu':son>=3?'kizgin':'uzgun'):it.e.length||it.h>1?'saskin':'dusunen',kd=kapsamD(s.k)==='genel'?q.d:kapsamD(s.k);
  return `<div class="ic bant test"><div class="sira" style="justify-content:space-between;margin-bottom:10px"><b>${esc(s.ad)}</b><span class="alt">Soru ${s.i+1}/${s.s.length}</span></div>
  <div class="noktalar" style="grid-template-columns:repeat(${s.s.length},1fr)">${s.s.map((x,i)=>`<i class="${x.c<0?i===s.i?'s':'':x.c===0?'d':'y'}"></i>`).join('')}</div>
  <div class="soru"><h1 class="m" style="font-family:inherit">${esc(q.m)}</h1>${kedi(kd,duy)}</div>
  <div class="sec">${it.o.map((o,i)=>{const e=it.e.includes(o),c=b?o===0?'d':o===it.c?'y':'':e?'e':'';return`<button data-a="cevap" data-k="${o}" class="${c}" ${b||e?'disabled':''}><i>${'ABCD'[i]}</i><span>${esc(q.o[o])}${b&&o===0?' <small>(doğru cevap)</small>':b&&o===it.c?' <small>(senin cevabın)</small>':''}</span></button>`}).join('')}</div>
  <div class="ipbar">${q.h.slice(0,it.h).map(h=>`<div class="ip">${esc(h)}</div>`).join('')}${it.e.length?'<div class="ip">Bir yanlış seçeneği eledim.</div>':''}
  ${b||it.e.length?'':`<button class="ipb" data-a="ipucu">${KAFA}${it.h<q.h.length?`İpucu al (${q.h.length-it.h} kaldı)`:'Bir yanlış seçeneği ele'}</button>`}</div>
  ${b?`<div class="geri-b ${d?'d':'y'}" role="status"><h3>${d?'Doğru':'Yanlış'}</h3><p>${d?'':'Doğru cevap: <b>'+esc(q.o[0])+'</b><br>'}${esc(q.n)}</p><div class="sira"><button class="btn" id="ileri" data-a="ileri">${s.i<s.s.length-1?'Sonraki soru':'Sonucu gör'}</button>${q.y[0]?`<a href="#yazar-${q.y[0]}">${yBy[q.y[0]].ad} kartını aç</a>`:''}</div></div>`:''}</div>`},
sonuc(){
  const s=S.ses;if(!s||!s.bitti)return E.test();const d=s.s.filter(i=>i.c===0).length,n=s.s.length,p=d/n,Y=s.s.filter(i=>i.c>0),kd=kapsamD(s.k);
  return `<section class="hero">${CINI}<div class="ic son">${kedi(kd,p>=.7?'mutlu':p>=.4?'saskin':'uzgun')}<div class="sol"><div class="puan">${d}/${n}</div><h1 style="font-size:clamp(24px,3.4vw,34px)">${p===1?'Hepsi doğru!':p>=.7?'Güzel gidiyor':p>=.4?'Fena değil, yanlışlara bir bak':'Bu konuyu kartlardan tekrar et'}</h1><p>${esc(s.ad)}, ${sure(s.sn)}. ${s.s.filter(i=>i.h).length} soruda ipucu kullandın.</p><div class="sira"><button class="btn mer" data-a="basla" data-k='${esc(JSON.stringify(s.k))}'>Yeni test</button>${O.yanlis?`<button class="btn bos" data-a="basla" data-k='{"yanlis":1}'>Yanlışlarımı tekrar et (${O.yanlis})</button>`:''}<a class="btn bos" href="#ana">Ana sayfa</a></div></div></div></section>
  <div class="ic bant test"><h2>${Y.length?'Yanlış yaptıkların':'Yanlışın yok'}</h2><ul class="cevap">${Y.map(i=>{const q=sBy[i.q];return`<li><b>${esc(q.m)}</b><span>Senin cevabın: ${esc(q.o[i.c])}</span><span>Doğru cevap: <b>${esc(q.o[0])}</b></span><span class="alt">${esc(q.n)}</span></li>`}).join('')}</ul></div>`},
kartlar(g){
  const G=gBy[g];if(!G||G.t)return E.ana();const L=G.y.filter(y=>!y.an);
  if(UI.kg!==g){UI.kg=g;UI.ks=L.map(y=>y.id).sort((a,b)=>(S.kart[a]?.[0]||0)-(S.kart[b]?.[0]||0)||(S.kart[a]?.[1]||0)-(S.kart[b]?.[1]||0));UI.ki=0;UI.kc=false}
  const bl=L.filter(y=>S.kart[y.id]?.[0]).length,y=yBy[UI.ks[UI.ki]];
  return `<div class="ic bant"><div class="fkart" style="--r:${RENK[G.d]}"><div class="sira" style="justify-content:space-between"><a href="#donem-${G.d}">${dBy[G.d].ad}</a><span class="alt">${bl}/${L.length} kartı biliyorsun</span></div><h1 style="font-size:28px;margin:10px 0 16px">${G.ad}</h1>
  ${y?`<button class="yuz ${UI.kc?'ar':''}" data-a="cevir">${UI.kc?`<h2>${y.ad}</h2><span class="alt">${y.yil}. ${y.oz}.</span><ul class="bilgi">${y.b.map(b=>`<li>${esc(b)}</li>`).join('')}</ul>${y.e.length?`<span><b>Eserleri:</b> ${y.e.map(e=>esc(e.ad)+' ('+kucuk(e.tur)+')').join(', ')}</span>`:''}`:`${kedi(y.d,'dusunen')}<h2>${y.ad}</h2><span>Dönemi, özellikleri ve eserleri? Hatırlayınca kartı çevir.</span>`}</button>
  <div class="sira" style="margin-top:16px;justify-content:center">${UI.kc?`<button class="btn bos" data-a="kart" data-k="0">Tekrar göster</button><button class="btn" data-a="kart" data-k="1">Biliyorum</button>`:`<button class="btn" data-a="cevir">Kartı çevir</button>`}</div>`:`<div class="kutu" style="justify-items:center;text-align:center"><div style="width:170px">${kedi(G.d,'mutlu')}</div><h2>Deste bitti</h2><div class="sira" style="justify-content:center"><button class="btn" data-a="basla" data-k='{"g":"${g}"}'>Şimdi test çöz</button><button class="btn bos" data-a="deste">Baştan başla</button></div></div>`}</div></div>`},
ilerleme(){
  const G=[];for(let i=27;i>=0;i--){const d=new Date;d.setDate(d.getDate()-i);const v=S.gun[bugun(d)]?.[1]||0;G.push(`<i class="${v>=30?'c':v>=10?'b':v?'a':''}" title="${d.toLocaleDateString('tr-TR',{day:'numeric',month:'long'})}: ${v} soru"></i>`)}
  return `<section class="hero">${CINI}<div class="ic bant" style="display:block;position:relative"><h1 style="margin-bottom:24px">${S.ad?esc(S.ad)+', ilerlemen':'İlerlemen'}</h1><div class="sayilar"><span><b>${S.son.length}</b>test bitti</span><span><b>%${yz(O.td,O.td+O.ty)}</b>doğruluk (${O.td+O.ty} cevap)</span><span><b>${O.y.size}/${YZ.length}</b>yazar öğrenildi</span><span><b>${O.e.size}/${ESER.length}</b>eser öğrenildi</span></div></div></section>
  <div class="ic bant gruplar"><section><h2 style="margin-bottom:14px">Son 28 gün</h2><div class="gun">${G.join('')}</div><p class="alt" style="margin-top:12px">Seri: ${O.seri} gün, en uzun ${O.seriMax} gün. Toplam çalışma ${sure(O.sn)}. Renk koyulaştıkça o gün çözülen soru artar; mercan rengi 30 ve üstüdür.</p></section>
  <section><h2 style="margin-bottom:6px">Dönemlere göre çözülen soru</h2><ul class="dcub">${DONEM.map(d=>{const i=dIl(d.id);return`<li><a href="#donem-${d.id}">${d.ad}</a>${cub(yz(i[0],i[3]),'a')}<span>${i[0]}/${i[3]}</span></li>`}).join('')}</ul></section></div>
  <div class="ic" style="padding-bottom:40px"><h2 style="margin-bottom:14px">Başarımlar (${Object.keys(S.bas).length}/${BASARIM.length})</h2><ul class="bsr">${BASARIM.map(([k,a,t],n)=>`<li class="${S.bas[k]?'':'k'}"><svg viewBox="0 0 52 52" aria-hidden="true"><path d="M14 30l-6 18 9-3 5 7 6-18zM38 30l6 18-9-3-5 7-6-18z" fill="#d33f2e"/><circle cx="26" cy="21" r="19" fill="#ffd23f" stroke="#c98a00" stroke-width="2.500"/><g transform="translate(26 21) scale(.17) translate(-100 -84)">${KAFA.replace(/<\/?svg[^>]*>/g,'')}</g></svg><span><b>${a}</b><small>${t}${S.bas[k]?'. '+new Date(S.bas[k]).toLocaleDateString('tr-TR'):''}</small></span></li>`).join('')}</ul>
  ${S.son.length?`<h2 style="margin:36px 0 6px">Son testler</h2><ul class="cevap">${S.son.slice(-10).reverse().map(r=>`<li class="sira" style="display:flex;justify-content:space-between"><span><b>${esc(r.ad)}</b> <span class="alt kk">${new Date(r.t).toLocaleString('tr-TR',{day:'numeric',month:'long',hour:'2-digit',minute:'2-digit'})}</span></span><b>${r.d}/${r.n}</b></li>`).join('')}</ul>`:''}</div>`},
ayarlar(){
  return `<div class="ic bant yazar"><div><h1 style="margin-bottom:18px">Kayıt ve ayarlar</h1><section class="kutu"><label for="ad2"><h3>Adın</h3></label><input class="ara" id="ad2" maxlength="40" value="${esc(S.ad)}" placeholder="Adını yaz"><label for="not-genel"><h3>Genel notların</h3></label><textarea id="not-genel" data-not="genel" placeholder="Çalışma planını ya da hatırlatmalarını yaz. Yazdıkça kaydedilir.">${esc(S.not.genel?.[0]||'')}</textarea></section>
  <section class="kutu"><h3>Kayıtlar nerede?</h3><p>${bulut?'Her cevabın, notun ve yarım kalan testin anında bu tarayıcıya, ardından Claude hesabına kaydedilir.':'Her cevabın, notun ve yarım kalan testin anında bu tarayıcıya kaydedilir. İnternet gerekmez.'} ${bulut?'':'Tarayıcı verilerini temizlersen ya da cihaz değiştirirsen kayıt gider; ara sıra yedek al.'}</p>${yerel||bulut?'':'<p><b>Şu an tarayıcı kayda izin vermiyor.</b> Gizli sekmeden çıkıp dosyayı yeniden aç.</p>'}</section></div>
  <div><section class="kutu"><h3>Yedek al</h3><p>Bütün ilerlemeni tek dosyada sakla ya da başka cihaza taşı.</p><div class="sira"><button class="btn" data-a="indir">Yedek dosyası indir</button><button class="btn bos" data-a="kopya">Yedeği kopyala</button></div></section>
  <section class="kutu"><h3>Yedeği geri yükle</h3><p>Yedek, buradaki ilerlemenle birleştirilir; hiçbir şey silinmez.</p><label for="dosya">Yedek dosyası seç</label><input id="dosya" type="file" accept=".json,application/json"><label for="yapis">ya da kopyaladığın yedeği yapıştır</label><textarea id="yapis" style="min-height:90px"></textarea><div class="sira"><button class="btn" data-a="yukle">Yapıştırılanı yükle</button></div></section>
  <section class="kutu"><h3>Her şeyi sıfırla</h3><p>Adın, notların, test sonuçların ve başarımların silinir.</p><div class="sira">${UI.sil?`<button class="btn" style="background:#b3261e" data-a="sifirla">Evet, hepsini sil</button><button class="btn bos" data-a="vazgec">Vazgeç</button>`:`<button class="btn bos" data-a="silsor">İlerlemeyi sıfırla</button>`}</div></section></div></div>`}
};
function eserL(L){return `<ul class="eser">${L.map(e=>`<li><div class="t"><b>${esc(e.ad)}</b><span class="alt kk">${e.tur}</span>${O.e.has(e.id)?'<span class="ogr">Öğrenildi</span>':''}</div><p>${esc(e.oz)}</p>${e.k?`<p class="alt kk">Kişileri: ${esc(e.k)}</p>`:''}</li>`).join('')}</ul>`}
const UI={ara:'',sek:'yazar',kg:'',ks:[],ki:0,kc:false,sil:false};
function liste(){
  const a=duz(UI.ara).trim(),t=s=>!a||duz(s).includes(a),yok=m=>`<p class="alt">${m}</p>`;
  if(UI.sek==='yazar')return DONEM.map(d=>{const L=dYaz(d.id).filter(y=>t(y.ad+' '+y.oz+' '+y.e.map(e=>e.ad).join(' ')));return L.length?`<section style="margin-bottom:28px"><h2>${d.ad}</h2><ul class="yl iki">${L.map(yazarSat).join('')}</ul></section>`:''}).join('')||yok('Bu aramaya uyan sanatçı yok. Başka bir sözcük dene.');
  if(UI.sek==='eser'){const L=ESER.filter(e=>t(e.ad+' '+e.tur+' '+e.k+' '+yBy[e.y].ad)).sort((x,y)=>x.ad.localeCompare(y.ad,'tr'));return L.length?`<ul class="eser iki">${L.map(e=>{const y=yBy[e.y];return`<li><div class="t"><b>${esc(e.ad)}</b><span class="alt kk">${e.tur}</span>${O.e.has(e.id)?'<span class="ogr">Öğrenildi</span>':''}</div><p>${esc(e.oz)}</p><p class="kk">${y.an?'Anonim':`<a href="#yazar-${y.id}">${y.ad}</a>`}${e.k?` <span class="alt">Kişileri: ${esc(e.k)}</span>`:''}</p></li>`}).join('')}</ul>`:yok('Bu aramaya uyan eser yok.')}
  if(UI.sek==='tur'){const L=TUR.filter(x=>t(x.ad+' '+x.ait+' '+x.b.join(' ')));return L.length?`<ul class="eser iki">${L.map(x=>`<li><div class="t"><b>${x.ad}</b><span class="alt kk">${x.ait}</span></div><p>${esc(x.b.join(' '))}</p></li>`).join('')}</ul>`:yok('Bu aramaya uyan tür yok.')}
  const L=YZ.filter(y=>S.not[y.id]?.[0].trim()&&t(y.ad+' '+S.not[y.id][0]));return L.length?`<ul class="eser">${L.map(y=>`<li><a href="#yazar-${y.id}"><b>${y.ad}</b></a><p style="white-space:pre-wrap">${esc(S.not[y.id][0])}</p></li>`).join('')}</ul>`:yok('Henüz notun yok. Bir sanatçının sayfasındaki “Notların” alanına yazdıkların burada toplanır.');
}
function ciz(yerinde){
  const[r,...p]=location.hash.slice(1).split('-'),f=Object.hasOwn(E,r)?r:'ana';
  $('main').innerHTML=E[f](p.join('-'));
  const n={ana:'ana',donem:'ana',kartlar:'ana',yazar:'kesfet',kesfet:'kesfet',test:'test',sonuc:'test',ilerleme:'ilerleme',ayarlar:'ayarlar'}[f];
  document.querySelectorAll('nav a').forEach(a=>a.hash==='#'+n?a.setAttribute('aria-current','page'):a.removeAttribute('aria-current'));
  if(!yerinde)scrollTo(0,0);
}

/* ---------- Olaylar ---------- */
const yedek=()=>JSON.stringify(S);
function geriYukle(m){try{const j=JSON.parse(m);if(!j||j.v!==1||!j.q)throw 0;const d=temizle(j);d.sifir=S.sifir;S=birlestir(S,d);ozetle();basarimlar();kaydet();ciz();bildir('Yedek yüklendi')}catch(e){bildir('Bu bir yedek dosyası değil ya da bozulmuş')}}
const A={
  basla:k=>basla(JSON.parse(k)),cevap:k=>cevapla(+k),ileri,ipucu,
  sek(k){UI.sek=k;document.querySelectorAll('.sek button').forEach(b=>b.setAttribute('aria-pressed',b.dataset.k===k));$('#liste').innerHTML=liste()},
  cevir(){UI.kc=!UI.kc;ciz(true)},kart(k){S.kart[UI.ks[UI.ki]]=[+k,Date.now()];UI.ki++;UI.kc=false;kaydet();ciz()},deste(){UI.kg='';ciz()},
  silsor(){UI.sil=true;ciz(true)},vazgec(){UI.sil=false;ciz(true)},sifirla(){S=bos();S.sifir=Date.now();UI.sil=false;UI.kg='';ozetle();kaydet();ciz();bildir('İlerleme sıfırlandı')},
  async kopya(){try{await navigator.clipboard.writeText(yedek());bildir('Yedek kopyalandı')}catch(e){const t=$('#yapis');t.value=yedek();t.select();bildir('Metni seçtim, kopyalayabilirsin')}},
  async indir(){const ad='yazarlari-kesfet-yedek-'+bugun()+'.json';
    if(window.claude?.use){try{const d=await claude.use('downloads');if(!d)throw 0;await d.save({filename:ad,data:yedek()})}catch(e){bildir('İndirilemedi. “Yedeği kopyala” ile alabilirsin')}return}
    const u=URL.createObjectURL(new Blob([yedek()],{type:'application/json'})),a=document.createElement('a');a.href=u;a.download=ad;a.click();setTimeout(()=>URL.revokeObjectURL(u),2000)},
  yukle(){geriYukle($('#yapis').value)}
};
let hareket=Date.now();
document.addEventListener('click',e=>{hareket=Date.now();const b=e.target.closest('[data-a]');if(b)A[b.dataset.a](b.dataset.k)});
document.addEventListener('input',e=>{hareket=Date.now();const t=e.target;
  if(t.id==='ad'||t.id==='ad2'){S.ad=t.value;S.adT=Date.now();kaydet()}
  else if(t.dataset.not){S.not[t.dataset.not]=[t.value,Date.now()];kaydet()}
  else if(t.id==='ara'){UI.ara=t.value;$('#liste').innerHTML=liste()}});
document.addEventListener('change',async e=>{if(e.target.id==='dosya'&&e.target.files[0])geriYukle(await e.target.files[0].text())});
document.addEventListener('keydown',e=>{hareket=Date.now();if(e.ctrlKey||e.metaKey||e.altKey||/^(INPUT|TEXTAREA)$/.test(e.target.tagName)||location.hash!=='#test'||!S.ses||S.ses.bitti)return;
  const i='1234'.indexOf(e.key)>=0?'1234'.indexOf(e.key):'abcd'.indexOf(e.key.toLowerCase());if(i>=0&&e.key.length===1)cevapla(S.ses.s[S.ses.i].o[i])});
addEventListener('hashchange',()=>{UI.sil=false;ciz()});
addEventListener('storage',e=>{if(e.key!==ANAHTAR||!e.newValue)return;try{const o=JSON.stringify(S);S=birlestir(S,temizle(JSON.parse(e.newValue)));ozetle();if(JSON.stringify(S)!==o&&!/^(INPUT|TEXTAREA)$/.test(document.activeElement?.tagName))ciz(true)}catch(x){}});
addEventListener('visibilitychange',()=>{if(document.hidden&&bulut)bulutGonder()});
/* Çalışma süresi: sayfa görünürken ve son 2 dakikada hareket varken sayılır. */
setInterval(()=>{if(document.hidden||Date.now()-hareket>12e4)return;const g=S.gun[bugun()]||[0,0,0];S.gun[bugun()]=[g[0]+5,g[1],g[2]];if(location.hash==='#test'&&S.ses&&!S.ses.bitti)S.ses.sn+=5;ozetle();kaydet()},5000);

{
  const k=oku();if(k)S=k;try{localStorage.setItem(ANAHTAR+'_dene','1');localStorage.removeItem(ANAHTAR+'_dene')}catch(e){yerel=false}
  ozetle();ciz();gosterge();
  const h=window.claude?.hot;h?.snapshot?.(()=>({S}));h?.ready?.(d=>{if(d?.S)al(temizle(d.S))});
  bulutAc();
}
