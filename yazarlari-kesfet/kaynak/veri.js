/* İçerik metinlerini çözer ve soru havuzunu üretir. */
const DONEM=[],GRUP=[],YAZAR=[],ESER=[],TUR=[];
const dBy={},gBy={},yBy={},eBy={},tBy={};
{
  let d,g,y;
  for(const s of document.getElementById('icerik').textContent.split('\n')){
    const l=s.trim();if(!l)continue;
    if(l.startsWith('#P ')){const p=l.slice(3).split('|');d=dBy[p[0]]={id:p[0],ad:p[1],yil:p[2],alt:p[3],grup:[]};DONEM.push(d)}
    else if(l.startsWith('#G ')){const p=l.slice(3).split('|');g=gBy[p[0]]={id:p[0],ad:p[1],d:d.id,y:[]};GRUP.push(g);d.grup.push(g)}
    else if(l[0]==='@'){const p=l.slice(1).split('|'),an=p[0][0]==='!';y=yBy[an?p[0].slice(1):p[0]]={id:an?p[0].slice(1):p[0],ad:p[1],yil:p[2],oz:p[3],an,g:g.id,d:d.id,b:[],x:[],e:[]};YAZAR.push(y);g.y.push(y)}
    else if(l[0]==='-'){const [t,x]=l.slice(2).split(' ~');y.b.push(t);y.x.push(x?x.split(','):[])}
    else if(l[0]==='*'){const p=l.slice(2).split('|'),e={id:y.id+'.'+y.e.length,ad:p[0],tur:p[1].replace('~',''),ts:p[1][0]!=='~',oz:p[2],k:p[3]||'',y:y.id,g:g.id,d:d.id};y.e.push(e);ESER.push(e);eBy[e.id]=e}
  }
  d=dBy.turler={id:'turler',ad:'Türler ve Biçimler',yil:'Koşmadan epik tiyatroya',alt:'Nazım biçimleri, düzyazı ve tiyatro türleri',grup:[]};DONEM.push(d);
  for(const s of document.getElementById('turler').textContent.split('\n')){
    const l=s.trim();if(!l)continue;
    if(l.startsWith('#G ')){const p=l.slice(3).split('|');g=gBy[p[0]]={id:p[0],ad:p[1],d:'turler',y:[],t:[]};GRUP.push(g);d.grup.push(g)}
    else if(l[0]==='@'){const p=l.slice(1).split('|');y=tBy[p[0]]={id:p[0],ad:p[1],ait:p[2],g:g.id,b:[]};TUR.push(y);g.t.push(y)}
    else if(l[0]==='-')y.b.push(l.slice(2))
  }
}
const YZ=YAZAR.filter(y=>!y.an);
const kucuk=s=>s.toLocaleLowerCase('tr');
const duz=s=>kucuk(s).replace(/[âàá]/g,'a').replace(/[îı]/g,'i').replace(/[ûü]/g,'u').replace(/ö/g,'o').replace(/ş/g,'s').replace(/ç/g,'c').replace(/ğ/g,'g').replace(/[^a-z0-9 ]/g,'');

/* Soru kimliğinden üretilen sabit rastgelelik: aynı soru her cihazda aynı seçenekleri taşır. */
const tohum=s=>{let h=2166136261;for(const c of s)h=Math.imul(h^c.charCodeAt(0),16777619);return()=>{h=Math.imul(h^h>>>15,h|1);h^=h+Math.imul(h^h>>>7,h|61);return((h^h>>>14)>>>0)/4294967296}};
const kar=(a,r=Math.random)=>{a=[...a];for(let i=a.length-1;i>0;i--){const j=Math.floor(r()*(i+1));[a[i],a[j]]=[a[j],a[i]]}return a};
const SORU=[],sBy={};
{
  const ekle=(id,tip,m,c,y,k)=>{
    y=[...new Set(y)].filter(o=>o!==c).slice(0,3);if(y.length<3)return;
    const q={id,tip,m,o:[c,...y],y:[],e:[],...k};SORU.push(q);sBy[id]=q};
  /* Önce aynı gruptan, yetmezse aynı dönemden, en son bütün havuzdan çeldirici alınır. */
  const yakin=(L,o,r)=>[...kar(L.filter(a=>a.g===o.g),r),...kar(L.filter(a=>a.g!==o.g&&a.d===o.d),r),...kar(L.filter(a=>a.d!==o.d),r)];
  const catis=(a,b)=>{const S=[['Şiir','Mesnevi','Destan','Mensur şiir'],['Fıkra','Deneme','Makale','Eleştiri','Özdeyiş','Mizah'],['Gezi yazısı','Mektup','Anı'],['Anı','Biyografi','Deneme'],['Hikâye','Halk hikâyesi','Destan','Masal'],['Sözlük','Ansiklopedi','Biyografi']];return a===b||S.some(s=>s.includes(a)&&s.includes(b))};
  const TURLER=['Roman','Hikâye','Tiyatro','Şiir','Anı','Gezi yazısı','Deneme','Eleştiri','Fıkra','Sözlük','Mesnevi','Biyografi'];
  const sorulmaz=['Öğretici eser','Dinî metin','Mizah','Özdeyiş','Tarih'];
  const EY=ESER.filter(e=>!yBy[e.y].an);
  for(const y of YZ){
    const dg=(id)=>yakin(YZ.filter(a=>a!==y),y,tohum(id));
    y.b.forEach((b,i)=>{const id='f.'+y.id+'.'+i;ekle(id,'kimdir','“'+b+'” Bu bilgide sözü edilen sanatçı aşağıdakilerden hangisidir?',y.ad,dg(id).filter(a=>!y.x[i].includes(a.id)).map(a=>a.ad),{g:y.g,y:[y.id],h:[y.oz,...y.b.filter(x=>x!==b),...y.e.map(e=>'Eserlerinden biri: '+e.ad+'.')],n:y.ad+': '+y.oz+'.'})});
    const yan=(id)=>dg(id).map(a=>{const i=Math.floor(tohum(id+a.id)()*a.b.length);return{a,t:a.b[i],x:a.x[i]}}).filter(v=>!v.x.includes(y.id)&&!y.x.some(x=>x.includes(v.a.id)));
    {const id='d.'+y.id,i=Math.floor(tohum(id)()*y.b.length);ekle(id,'bilgi',y.ad+' ile ilgili aşağıdaki bilgilerden hangisi doğrudur?',y.b[i],yan(id).map(v=>v.t),{g:y.g,y:[y.id],h:[y.oz+'.',y.e[0]&&'Eserlerinden biri: '+y.e[0].ad+'.','Yaşadığı dönem: '+y.yil+'.',gBy[y.g].ad+' içinde yer alır.'],n:y.ad+': '+y.oz+'.'})}
    if(y.b.length>=3){const id='n.'+y.id,v=yan(id)[0];ekle(id,'bilgi',y.ad+' için aşağıdakilerden hangisi söylenemez?',v.t,kar(y.b,tohum(id+'k')),{g:y.g,y:[y.id],h:[y.ad+' için kısa tanım: '+y.oz+'.','Aranan cümle şu dönemde anılan başka bir sanatçıyı anlatır: '+gBy[v.a.g].ad+'.','Aranan cümledeki sanatçının özelliği: '+v.a.oz+'.'],n:'Bu bilgi '+v.a.ad+' ile ilgilidir.'})}
    if(y.e.length){const id='e.'+y.id,e=y.e[Math.floor(tohum(id)()*y.e.length)];ekle(id,'eser','Aşağıdaki eserlerden hangisi '+y.ad+' tarafından yazılmıştır?',e.ad,yakin(EY.filter(a=>a.y!==y.id),y,tohum(id)).map(a=>a.ad),{g:y.g,y:[y.id],e:[e.id],h:['Türü: '+e.tur+'.',e.oz,y.oz+'.'],n:e.ad+' ('+e.tur+'): '+e.oz})}
    if(y.e.length>=3){const id='h.'+y.id,e=yakin(EY.filter(a=>a.y!==y.id),y,tohum(id))[0],s=yBy[e.y];ekle(id,'eser','Aşağıdaki eserlerden hangisi '+y.ad+' tarafından yazılmamıştır?',e.ad,kar(y.e,tohum(id+'k')).map(a=>a.ad),{g:y.g,y:[y.id],h:['Aranan eserin türü: '+e.tur+'.',e.oz,'Aranan eserin yazarı: '+s.oz+'.'],n:e.ad+', '+s.ad+' imzasını taşır.'})}
  }
  for(const e of ESER){
    const y=yBy[e.y],an=y.an,bag=an?[]:[y.id],n=e.ad+(an?' (anonim)':', '+y.ad)+' – '+e.tur+'. '+e.oz;
    const oy=yakin(ESER.filter(a=>a!==e),e,tohum('o.'+e.id)),tl=[...oy.filter(a=>a.d===e.d&&a.tur===e.tur),...oy];
    ekle('o.'+e.id,'özet','“'+e.oz+'” Bu bilgi aşağıdaki eserlerden hangisine aittir?',e.ad,tl.map(a=>a.ad),{g:e.g,y:bag,e:[e.id],h:['Türü: '+e.tur+'.',!an&&'Yazarı: '+y.oz+'.',!an&&'Yazarının adı: '+y.ad+'.',e.k&&'Kişilerinden biri: '+e.k.split(', ')[0]+'.'],n});
    if(!an&&!duz(e.ad).includes(duz(y.ad))){const id='y.'+e.id;ekle(id,'yazar','“'+e.ad+'” adlı eser aşağıdaki sanatçılardan hangisine aittir?',y.ad,yakin(YZ.filter(a=>a!==y),y,tohum(id)).map(a=>a.ad),{g:e.g,y:bag,e:[e.id],h:[e.tur+' türündedir. '+e.oz,y.oz+'.',...y.b],n})}
    if(e.ts&&!sorulmaz.includes(e.tur)&&!duz(e.ad).includes(duz(e.tur).slice(0,5))&&!/Mersiye|Kaside|Türkçe Şiir/.test(e.ad)){const id='t.'+e.id;ekle(id,'tür',(an?'':y.ad+' imzalı ')+'“'+e.ad+'” hangi türde bir eserdir?',e.tur,kar(TURLER.filter(t=>!catis(t,e.tur)),tohum(id)),{g:e.g,y:bag,e:[e.id],h:[e.oz,e.k&&'Kişileri: '+e.k+'.',!an&&y.oz+'.'],n})}
    if(e.k&&e.k.includes(',')){const id='k.'+e.id;ekle(id,'kişi',e.k+' hangi eserin kişileridir?',e.ad,tl.filter(a=>!a.k||a.k!==e.k).map(a=>a.ad),{g:e.g,y:bag,e:[e.id],h:['Türü: '+e.tur+'.',e.oz,!an&&'Yazarının adı: '+y.ad+'.'],n})}
  }
  for(const g of GRUP){
    const L=EY.filter(e=>e.g===g.id),N=Math.floor(L.length/5);
    for(let i=0;i<N;i++){
      const id='x.'+g.id+'.'+i,r=tohum(id),K=kar(L,r),yn=[...new Set(K.map(e=>e.y))];if(yn.length<4)break;
      const s=yn.slice(0,4).map(a=>K.find(e=>e.y===a)),[w]=s,sahte=yBy[yn[4]||yn[1]],dogru=yBy[w.y];
      const p=(e,y)=>e.ad+' – '+y.ad;
      ekle(id,'eşleştirme','Aşağıdaki eser – sanatçı eşleştirmelerinden hangisi yanlıştır?',p(w,sahte),s.slice(1).map(e=>p(e,yBy[e.y])),{g:g.id,y:[w.y],e:[],h:['Yanlış eşleştirmedeki eserin türü: '+w.tur+'.',w.oz,'Bu eserin gerçek yazarı: '+dogru.oz+'.'],n:w.ad+' adlı eserin yazarı '+dogru.ad+' olmalıydı.'})
    }
  }
  for(const t of TUR)t.b.forEach((b,i)=>{const id='g.'+t.id+'.'+i,dd=yakin(TUR.filter(a=>a!==t).map(a=>({...a,d:'turler'})),{g:t.g,d:'turler'},tohum(id));
    ekle(id,'tür','“'+b+'” Özelliği verilen tür ya da biçim hangisidir?',t.ad,[...dd.filter(a=>a.ait===t.ait),...dd].map(a=>a.ad),{g:t.g,t:t.id,h:['Ait olduğu alan: '+t.ait+'.',...t.b.filter(x=>x!==b),'Adı '+t.ad.replace(/ /g,'').length+' harflidir.'],n:t.ad+' ('+t.ait+'): '+t.b.join(' ')})});
  /* İpuçları: cevabı (ya da cevabın ayırt edici bir sözcüğünü) içerenler atılır. */
  for(const q of SORU){
    q.d=gBy[q.g].d;q.key=q.tip==='eşleştirme'?q.id:q.m;
    const w=duz(q.o[0]).split(' ').filter(x=>x.length>3).map(x=>x.slice(0,6)),uzun=q.o[0].length>60;
    q.h=[...new Set(q.h.filter(Boolean))].filter(h=>{const k=duz(h);if(uzun)return!k.includes(duz(q.o[0]));return!w.some(x=>k.split(' ').some(z=>z.startsWith(x)))&&!q.m.includes(h.replace(/\.$/,''))}).slice(0,3);
  }
}
const sGrup={},sYazar={},sEser={};
for(const q of SORU){(sGrup[q.g]??=[]).push(q);for(const y of q.y)(sYazar[y]??=[]).push(q);for(const e of q.e)(sEser[e]??=[]).push(q)}
