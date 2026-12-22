const fs=require('fs');const T={icerik:['icerik1.txt','icerik2.txt','icerik3.txt'].map(f=>fs.readFileSync(f,'utf8')).join('\n'),turler:fs.readFileSync('turler.txt','utf8')};
global.document={getElementById:i=>({textContent:T[i]})};
const o=new Function(fs.readFileSync('veri.js','utf8')+';return{SORU,YZ,ESER,TUR,GRUP,sGrup,sYazar,sEser,duz}')();
const c={};for(const q of o.SORU)c[q.tip]=(c[q.tip]||0)+1;console.log(o.SORU.length,c);
console.log(Object.entries(o.sGrup).map(([k,v])=>k+':'+v.length).join(' '));
const keys=new Set;let bad=0,hh=[0,0,0,0];
for(const q of o.SORU){if(new Set(q.o).size!==4){bad++;console.log('OPT',q)}if(keys.has(q.key)){console.log('DUPKEY',q.id,q.m)}keys.add(q.key);hh[q.h.length]++;
 for(const h of q.h)if(q.o[0].length<60&&o.duz(h).includes(o.duz(q.o[0])))console.log('LEAK',q.id,h);
 if(/undefined|null|false/.test(JSON.stringify([q.m,q.o,q.h,q.n])))console.log('UNDEF',q.id);
 if(q.o[0].length>4&&!q.tip.startsWith('eş')&&o.duz(q.m).includes(o.duz(q.o[0])))console.log('CEVAP SORUDA',q.id,q.m,q.o[0])}
console.log('bad',bad,'ipucu sayıları',hh);for(const y of o.YZ)if(!o.sYazar[y.id]||o.sYazar[y.id].length<2)console.log('az',y.ad);
for(const e of o.ESER)if(!o.sEser[e.id])console.log('esersiz',e.ad);
for(const i of process.argv.slice(2)){const q=o.SORU.filter(q=>q.id.startsWith(i));for(let k=0;k<2;k++){const z=q[Math.floor(Math.random()*q.length)];console.log(z.id,'\n ',z.m,'\n ',z.o.join(' | '),'\n  İ:',z.h.join(' // '))}}
