import createVerovioModule from 'verovio/wasm';
import { VerovioToolkit } from 'verovio/esm';
import { Midi } from '@tonejs/midi';
import { readEdition } from './edition.js';
import { createPiano } from './piano.js';
import { arrange, interpretationFor } from './performance.js';
const $ = id => document.getElementById(id);
import { createKeyboard } from './keyboard.js';
if(location.protocol==='pianolab:')document.body.classList.add('native');
const local=new URLSearchParams(location.search).get('score')==='local';
const project=window.pianoLabProject || (local ? {title:'本地曲谱',scoreURL:'/data/score.musicxml',pdfURL:'/data/source.pdf',badge:'MusicXML'} : null);
const scoreUrl=project?.scoreURL || '/demo.musicxml';
if(project){
 document.querySelector('h1').textContent=project.title;
 document.title=project.title+' · 曲谱试奏';
 const pdf=document.querySelector('#info-dialog a');
 pdf.href=project.pdfURL;
 if(local)fetch(pdf.href,{method:'HEAD'}).then(r=>pdf.hidden=!r.ok);
 else pdf.hidden=false;
 if(local){$('switch-score').textContent='返回示例';$('switch-score').href='/';}
}
let edition, midiUrl, pianoLoading, mode = 'practice', performanceSize = null;
const keyboard=createKeyboard($('keyboard'),async midi=>{
 try{await preparePiano();const voice=piano.play(midi,audio.currentTime,{gain:.72,duration:10,release:.35});return ()=>voice.stop();}
 catch(e){$('status').textContent=`音色加载失败：${e.message}`;}
});
async function preparePiano(){
 audio ||= new (window.AudioContext || window.webkitAudioContext)();await audio.resume();
 if(piano)return;
 pianoLoading ||= createPiano(audio,edition?.samples).catch(e=>{pianoLoading=null;throw e;});
 piano=await pianoLoading;
}
function soundNote(n,when,elapsed=0){
 const duration=((n.sustain??n.duration*n.hold)-elapsed)/rate;
 if(duration<=0)return;
 piano.play(n.midi,when+(elapsed?0:n.delay),{...n,duration:Math.max(.035,duration),offset:elapsed/rate});
}
let scoreTime,playTime,selectedNote,preview=[];
const noteGroups=new Map(),frames=[];
function pitch(id){return edition?.byId.get(id)?.midi??toolkit.getMIDIValuesForElement(id).pitch;}
function noteFrame(notes,held){
 const attacks=new Set(),sustained=new Set();
 for(const id of notes)(held.has(id)?sustained:attacks).add(pitch(id));
 for(const midi of attacks)sustained.delete(midi);
 return {notes,held,attacks,sustained};
}
function indexNotes({mei,events}){
 const ties=new Map();
 for(const tie of mei.querySelectorAll('tie[startid][endid]')){
  ties.set(tie.getAttribute('endid').slice(1),tie.getAttribute('startid').slice(1));
 }
 const original=id=>expansionMap[id]?.[0]??id;
 const down=new Set();
 let fresh=new Set();
 for(const {on=[],off=[],tstamp} of events){
  for(const id of off)down.delete(id);
  if(on.length){
   const released=new Set(off.map(original));
   fresh=new Set(on.filter(id=>!released.has(ties.get(original(id)))));
   for(const id of on)down.add(id);
  }
  if(!on.length && !off.length)continue;
  const ids=[...down].reverse();
  const frame=noteFrame(ids,new Set(ids.filter(id=>!fresh.has(id))));
  frame.tstamp=tstamp;
  frames.push(frame);
  for(const id of on)noteGroups.set(id,frame);
 }
}
let expansionMap={}, toolkit, notes = [], duration = 0, audio, piano, playing = false, offset = 0, origin = 0, rate = 1, next = 0, timer, loaded = false, highlighted = [], currentPage = 1, pageCache = new Map(), layoutSize = null;
const fmt = n => `${Math.floor(n / 60)}:${String(Math.floor(n % 60)).padStart(2,'0')}`;
function position(){return playing ? Math.min(duration, offset + (audio.currentTime - origin)*rate) : offset;}
function originalIds(id){return [id,...(expansionMap[id] || [])];}
function activePage(active){
 for(const id of active.notes || [])for(const candidate of originalIds(id)){
  const page=toolkit.getPageWithElement(candidate);if(page>0)return page;
 }
 return active.page>0?active.page:currentPage;
}
function showPage(page){
 if(!loaded)return;
 currentPage=Math.max(1,Math.min(toolkit.getPageCount(),page));
 if(!pageCache.has(currentPage))pageCache.set(currentPage,toolkit.renderToSVG(currentPage,{}));
 const sheet=document.createElement('div');sheet.className='sheet';sheet.innerHTML=pageCache.get(currentPage);
 $('score').replaceChildren(sheet);
 $('page-label').textContent=`${currentPage} / ${toolkit.getPageCount()} 页`;
 $('prev-page').disabled=currentPage===1;$('next-page').disabled=currentPage===toolkit.getPageCount();
 $('score-info').textContent=mode==='performance'?'固定分页 · 手动翻页 · 点音符定位':'左右滑动翻页 · 暂停时点音符试听';
}
function layoutOptions(){
 const rect=$('score').getBoundingClientRect(), scale=45;
 if(mode==='performance' && performanceSize)return performanceSize;
 return {pageWidth:Math.max(600,Math.floor(rect.width*100/scale)),pageHeight:Math.max(400,Math.floor(rect.height*100/scale)),scale,adjustPageHeight:false,breaks:'auto',footer:'none',header:'none',svgViewBox:true,pageMarginTop:25,pageMarginBottom:25,pageMarginLeft:25,pageMarginRight:25};
}
function reflow(force=false){
 if(!loaded)return;
 const options=layoutOptions(),size=`${options.pageWidth}:${options.pageHeight}`;
 if(size===layoutSize && !force)return;
 if(mode==='performance' && !performanceSize)performanceSize=options;
 const anchor=selectedNote?.id || $('score').querySelector('.measure')?.id;
 toolkit.setOptions(options);toolkit.redoLayout();layoutSize=size;pageCache.clear();
 const page=playing?activePage(activeAt(position())):anchor?toolkit.getPageWithElement(anchor):currentPage;
 showPage(page>0?page:currentPage);update();
}
function activeAt(t){
 if(edition){
  const current=notes.filter(n=>n.id && n.time<=t && t<n.time+n.duration).reverse();
  const latest=notes.findLast(n=>n.id && n.time<=t);
  const ids=current.map(n=>n.id);
  const held=new Set(ids.filter(id=>noteGroups.get(id)!==noteGroups.get(latest.id)));
  return {...noteFrame(ids,held),page:latest?toolkit.getPageWithElement(latest.id):1};
 }
 const ms=Math.round(scoreTime(t)*1000);
 const frame=frames.findLast(f=>f.tstamp<=ms);
 if(frame?.notes.length)return frame;
 return {notes:[],page:toolkit.getElementsAtTime(ms).page};
}
function update(follow=false){
 const t=position();
 if(edition && !selectedNote){
  const hint=$('keyboard-hint'), label=edition.pedalDown(t)?'延音踏板 ● 踩下':'延音踏板 ○ 抬起';
  if(hint.textContent!==label)hint.textContent=label;
 }
 $('seek').value=t;$('clock').textContent=`${fmt(t)} / ${fmt(duration)}`;
 highlighted.forEach(el=>el.classList.remove('active','held'));highlighted=[];
 if(toolkit && loaded){
  const active=selectedNote?.frame??activeAt(t);
  if((playing && mode==='practice') || follow){const page=activePage(active);if(page!==currentPage)showPage(page);}
  for(const id of active.notes){
   const el=originalIds(id).map(original=>document.getElementById(original)).find(Boolean);
   if(el){el.classList.add(active.held.has(id)?'held':'active');highlighted.push(el);}
  }
  const visible=playing || selectedNote || (t>0 && t<duration && highlighted.length>0);
  keyboard.highlight(visible && !selectedNote?active.attacks:undefined,visible?active.sustained:undefined);
 }
}
async function selectNote(id,group){
 for(const voice of preview)voice.stop(.045);
 const voices=preview=[];
 if(!id){selectedNote=null;keyboard.select(null);return;}
 const frame=group??noteFrame([id],new Set());
 selectedNote={id,frame};
 const pitches=[...frame.attacks].filter(m=>m>=21 && m<=108).sort((a,b)=>a-b);
 keyboard.select(pitch(id),pitches,frame.sustained);
 if(!pitches.length)return;
 try{
  await preparePiano();
  if(voices!==preview)return;
  const when=audio.currentTime,gain=.78/Math.sqrt(pitches.length);
  for(const midi of pitches){
   const n=edition?.expressive&&frame.notes.map(id=>edition.byId.get(id)).find(n=>n?.midi===midi);
   voices.push(piano.play(midi,when,n?{...n,duration:Math.min(.8,n.sustain)}:{gain,duration:.8,release:.35}));
  }
 }catch(e){if(voices===preview)$('keyboard-hint').textContent=`试听失败：${e.message}`;}
}
function turnPage(delta){
 if(!loaded)return;
 selectNote(null);
 if(mode==='practice')pause();showPage(currentPage+delta);update();
}
$('prev-page').onclick=()=>turnPage(-1);$('next-page').onclick=()=>turnPage(1);
$('info').onclick=()=>{$('info-dialog').showModal();};$('close-info').onclick=()=>$('info-dialog').close();
document.addEventListener('keydown',e=>{
 if($('info-dialog').open || /INPUT|SELECT|TEXTAREA/.test(e.target.tagName))return;
 if(e.key==='ArrowLeft'||e.key==='ArrowRight'){e.preventDefault();turnPage(e.key==='ArrowRight'?1:-1);}
});
$('mode').onchange=()=>{
 mode=$('mode').value;keyboard.release();selectNote(null);
 document.querySelector('.keyboard-dock').hidden=mode==='performance';
 // Capture one layout on entering performance mode. Resizing scales the same SVG pages.
 performanceSize=null;reflow(true);
};
function seekToNote(id){
 if(!loaded)return;
 const now=scoreTime(position())*1000;
 const group=originalIds(id).map(candidate=>noteGroups.get(candidate)).filter(Boolean)
  .reduce((a,b)=>!a||Math.abs(b.tstamp-now)<Math.abs(a.tstamp-now)?b:a,null);
 if(!playing && mode==='practice')selectNote(id,group);
 const target=edition?edition.byId.get(id).time*1000:group?.tstamp??toolkit.getTimeForElement(id);
 if(!Number.isFinite(target)||target<0){update();return;}
 const resume=playing;if(resume)pause();offset=Math.max(0,Math.min(duration,playTime(target/1000)));update();
 if(resume)play();
}
function tappedNote(e){
 const note=e.target.closest('.note');
 if(note || playing || mode!=='practice' || e.target.closest('.rest'))return note;
 let nearest,distance=e.pointerType==='touch'?18:10;
 for(const head of $('score').querySelectorAll('.notehead')){
  const r=head.getBoundingClientRect();
  const d=Math.hypot(e.clientX-r.x-r.width/2,e.clientY-r.y-r.height/2);
  if(d<distance){nearest=head;distance=d;}
 }
 return nearest?.closest('.note');
}
let swipe;
$('score').addEventListener('pointerdown',e=>{if(e.isPrimary)swipe={x:e.clientX,y:e.clientY,id:e.pointerId};});
$('score').addEventListener('pointerup',e=>{
 if(!swipe||e.pointerId!==swipe.id)return;
 const dx=e.clientX-swipe.x,dy=e.clientY-swipe.y;swipe=null;
 if(Math.abs(dx)>60&&Math.abs(dx)>Math.abs(dy)*1.5){turnPage(dx<0?1:-1);return;}
 if(Math.hypot(dx,dy)>12)return;
 const note=tappedNote(e);if(note?.id)seekToNote(note.id);
});
$('score').addEventListener('pointercancel',()=>{swipe=null;});
let layoutTimer;new ResizeObserver(()=>{clearTimeout(layoutTimer);layoutTimer=setTimeout(reflow,160);}).observe($('score'));
function pause(){if(playing)offset=position();playing=false;clearInterval(timer);preview=[];piano?.stop();$('play').textContent='▶ 播放'; update();}
async function play(){
 if(playing){pause();return;}
 $('play').disabled=true;

 try {
  if(!piano)$('play').textContent='加载音色…';await preparePiano();
  if(!loaded)return;
  if(offset>=duration)offset=0;
  selectNote(null);origin=audio.currentTime;playing=true;
  next=notes.findIndex(n=>n.time>=offset);if(next<0)next=notes.length;
  // Resume sustained notes intersecting the seek position.
  for(const n of notes)if(n.time<offset && n.time+(n.sustain??n.duration)>offset)soundNote(n,audio.currentTime,offset-n.time);
  $('play').textContent='Ⅱ 暂停';
  const tick=()=>{
   const t=position();
   while(next<notes.length && notes[next].time<=t+0.18*rate){const n=notes[next++];soundNote(n,Math.max(audio.currentTime,origin+(n.time-offset)/rate));}
   update();if(t>=duration){pause();offset=duration;update();}
  };tick();timer=setInterval(tick,25);
 }catch(e){pause();$('status').textContent=`播放失败：${e.message}`;}finally{$('play').disabled=!loaded;}
}
$('play').onclick=play;
$('stop').onclick=()=>{selectNote(null);pause();offset=0;showPage(1);update(true);};
$('seek').oninput=()=>{const target=Number($('seek').value);selectNote(null);pause();offset=target;update(true);};
$('speed').onchange=()=>{const resume=playing;pause();rate=Number($('speed').value);if(resume)play();};
document.addEventListener('visibilitychange',()=>{if(document.hidden){pause();keyboard.release();}});
async function load(){
 pause();loaded=false;
 $('badge').textContent=project?.badge || (project?'AI 识谱':'Piano OMR Lab · 原创示例');
 $('detail').textContent=project?.pages ? `来源 PDF 第 ${project.pages.join('、')} 页 · 识谱结果请对照原谱试听核对。` : (local?'本机文件 data/score.musicxml':'溪畔 · Brookside — 3/4 拍双手练习曲');
 $('score').innerHTML='<div class="empty">正在排版乐谱…</div>';
 try {
 const xml=await fetch(scoreUrl,{cache:'no-store'}).then(r=>{if(!r.ok)throw Error(local && r.status===404?'请先将乐谱保存为 data/score.musicxml 或完成 PDF 识谱':'曲谱文件读取失败');return r.text();});
 toolkit ||= new VerovioToolkit(await createVerovioModule());

 toolkit.setOptions({inputFrom:'musicxml',...layoutOptions()});
 // Audiveris repeats beam tags on every chord tone. Verovio expects them only on the chord head.
 // Normalize display input only; keep raw MusicXML, pitches, durations and voices unchanged.
 const documentXml=new DOMParser().parseFromString(xml,'application/xml');
 for(const note of documentXml.querySelectorAll('note')){
  if(note.querySelector(':scope > chord'))for(const beam of note.querySelectorAll(':scope > beam'))beam.remove();
 }
 edition=readEdition(documentXml);
 if(!toolkit.loadData(new XMLSerializer().serializeToString(documentXml)))throw Error('无法解析识别生成的 MusicXML');
 const base64=edition?null:toolkit.renderToMIDI();
 expansionMap=toolkit.renderToExpansionMap();
 const score={mei:new DOMParser().parseFromString(toolkit.getMEI(),'application/xml'),events:toolkit.renderToTimemap({includeMeasures:true})};
 indexNotes(score);
 const midi=edition?.midi??new Midi(Uint8Array.from(atob(base64),c=>c.charCodeAt(0)).buffer);
 if(midiUrl)URL.revokeObjectURL(midiUrl);
 const bytes=midi.toArray();
 midiUrl=URL.createObjectURL(new Blob([bytes],{type:'audio/midi'}));
 $('midi-download').href=midiUrl;$('midi-download').download='score.mid';
 if(window.webkit?.messageHandlers?.exportMIDI)$('midi-download').onclick=e=>{e.preventDefault();window.webkit.messageHandlers.exportMIDI.postMessage(base64??btoa(Array.from(bytes,b=>String.fromCharCode(b)).join('')));};
 $('download').href=scoreUrl;
 const interpretation=!edition&&interpretationFor(xml);
 const reportUrl=!edition&&!interpretation&&project?.reportURL;
 const report=reportUrl?await fetch(reportUrl).then(r=>{if(!r.ok)throw Error('演奏标记读取失败');return r.json();}):null;
 const swing=report?.other_markings.find(m=>m.kind==='swing');
 ({notes,scoreTime,playTime}=edition??arrange(midi,score,expansionMap,swing,interpretation));
 duration=edition?.duration??playTime(midi.duration);
 if(!notes.length || !Number.isFinite(duration) || duration<=0)throw Error('识谱结果未生成可播放音符');
 loaded=true;offset=0;pageCache.clear();layoutSize=null;reflow();
 $('play').disabled=false;$('stop').disabled=false;$('seek').disabled=false;$('seek').max=duration;$('download').hidden=false;
 if(edition){
  $('badge').textContent=edition.expressive?'演奏版 · 逐音表现力':'演奏版 · 录音转谱';
  $('detail').textContent=documentXml.querySelector('creator[type="arranger"]')?.textContent||project.title;
  document.querySelector('#info-dialog a').textContent='演奏版 PDF ↗';
  document.querySelector('#info-dialog .muted').textContent='根据录音转写，踏板和放键位置为听辨估计。谱面整理了节奏，播放与 MIDI 保留触键时差、力度和换踏板间隙。';
 }
 if(interpretation){
  $('badge').textContent=interpretation.label;
  $('detail').textContent+=' 播放加入参考演奏的速度变化和装饰音，导出保留原谱。';
 }
 $('status').textContent='曲谱已就绪'+(edition?.expressive?' · 已加载逐音演奏参数':'')+(edition?.samples?' · 包内 88 键钢琴采样':' · 原声钢琴采样');update();
 window.__pianoLab={get mode(){return mode},get page(){return currentPage},get pages(){return toolkit?.getPageCount()},get tempos(){return midi.header.tempos},get notes(){return notes.length},get duration(){return duration},get playing(){return playing},get position(){return position()},get audioState(){return audio?.state},get toolkit(){return toolkit},get audio(){return audio},get piano(){return piano}};
 }catch(e){$('status').textContent=`加载失败：${e.message}`;const message=document.createElement('div');message.className='empty';message.textContent=`曲谱加载失败：${e.message}。请返回项目重试。`;$('score').replaceChildren(message);}
}
load();

window.pianoLabPause=()=>{pause();keyboard.release();};
