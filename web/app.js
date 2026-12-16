import createVerovioModule from 'verovio/wasm';
import { VerovioToolkit } from 'verovio/esm';
import { Midi } from '@tonejs/midi';
import { readEdition } from './edition.js';
import { createPiano } from './piano.js';
import { arrange, interpretationFor } from './performance.js';
import { browserControls } from './controls.js';
import { nativeControls } from './ipad.js';
const $ = id => document.getElementById(id);
const ipad=typeof IPAD!=='undefined' && IPAD;
const local=new URLSearchParams(location.search).get('score')==='local';
const project=window.pianoLabProject || (local ? {title:'本地曲谱',scoreURL:'/data/score.musicxml',pdfURL:'/data/source.pdf',badge:'MusicXML'} : null);
const scoreUrl=ipad?'/score.musicxml':project?.scoreURL || '/demo.musicxml';
let edition, pianoLoading, mode = 'practice', performanceSize = null, pendingPlay;
const controls=(typeof IPAD!=='undefined' && IPAD?nativeControls:browserControls)({play,pause,rewind,seek,speed,mode:setMode,turnPage,press},project,scoreUrl,local);
async function press(midi){
 try{await preparePiano();const voice=piano.play(midi,audio.currentTime,{gain:.72,duration:10,release:.35});return ()=>voice.stop();}
 catch(e){controls.error(`音色加载失败：${e.message}`);}
}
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
 controls.page(currentPage,toolkit.getPageCount(),mode);
}
function layoutOptions(){
 const rect=$('score').getBoundingClientRect(), scale=45;
 if(mode==='performance' && performanceSize)return performanceSize;
 return {pageWidth:Math.max(600,Math.floor(rect.width*100/scale)),pageHeight:Math.max(400,Math.floor(rect.height*100/scale)),scale,adjustPageHeight:false,breaks:'auto',footer:'none',header:'none',svgViewBox:true,pageMarginTop:25,pageMarginBottom:25,pageMarginLeft:ipad?68:25,pageMarginRight:ipad?48:25};
}
function reflow(force=false){
 if(!loaded)return;
 const options=layoutOptions(),size=`${options.pageWidth}:${options.pageHeight}`;
 if(size===layoutSize && !force)return;
 if(mode==='performance' && !performanceSize && (!ipad || !force))performanceSize=options;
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
 highlighted.forEach(el=>el.classList.remove('active','held'));highlighted=[];
 if(toolkit && loaded){
  const active=selectedNote?.frame??activeAt(t);
  if((playing && mode==='practice') || follow){const page=activePage(active);if(page!==currentPage)showPage(page);}
  for(const id of active.notes){
   const el=originalIds(id).map(original=>document.getElementById(original)).find(Boolean);
   if(el){el.classList.add(active.held.has(id)?'held':'active');highlighted.push(el);}
  }
  const visible=playing || selectedNote || (t>0 && t<duration && highlighted.length>0);
  controls.highlight(visible && !selectedNote?active.attacks:undefined,visible?active.sustained:undefined);
 }
 controls.progress(t,duration,playing,!!pendingPlay,edition&&!selectedNote?edition.pedalDown(t):null);
}
async function selectNote(id,group){
 for(const voice of preview)voice.stop(.045);
 const voices=preview=[];
 if(!id){selectedNote=null;controls.select(null);return;}
 const frame=group??noteFrame([id],new Set());
 selectedNote={id,frame};
 const pitches=[...frame.attacks].filter(m=>m>=21 && m<=108).sort((a,b)=>a-b);
 controls.select(pitch(id),pitches,frame.sustained);
 if(!pitches.length)return;
 try{
  await preparePiano();
  if(voices!==preview)return;
  const when=audio.currentTime,gain=.78/Math.sqrt(pitches.length);
  for(const midi of pitches){
   const n=edition?.expressive&&frame.notes.map(id=>edition.byId.get(id)).find(n=>n?.midi===midi);
   voices.push(piano.play(midi,when,n?{...n,duration:Math.min(.8,n.sustain)}:{gain,duration:.8,release:.35}));
  }
 }catch(e){if(voices===preview)controls.error(`试听失败：${e.message}`);}
}
function turnPage(delta){
 if(!loaded)return;
 selectNote(null);
 if(mode==='practice')pause();showPage(currentPage+delta);update();
}
function setMode(value){
 mode=value;controls.release();selectNote(null);
 performanceSize=null;reflow(true);
}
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
function pause(){
 pendingPlay=null;
 if(playing)offset=position();
 playing=false;clearInterval(timer);preview=[];piano?.stop();controls.release();update();
}
async function play(){
 if(playing||pendingPlay){pause();return;}
 if(!loaded)return;
 const request=pendingPlay={};update();
 try {
  await preparePiano();
  if(request!==pendingPlay)return;
  pendingPlay=null;
  if(offset>=duration)offset=0;
  selectNote(null);origin=audio.currentTime;playing=true;
  next=notes.findIndex(n=>n.time>=offset);if(next<0)next=notes.length;
  // Resume sustained notes intersecting the seek position.
  for(const n of notes)if(n.time<offset && n.time+(n.sustain??n.duration)>offset)soundNote(n,audio.currentTime,offset-n.time);
  const tick=()=>{
   const t=position();
   while(next<notes.length && notes[next].time<=t+0.18*rate){const n=notes[next++];soundNote(n,Math.max(audio.currentTime,origin+(n.time-offset)/rate));}
   update();if(t>=duration){pause();offset=duration;update();}
  };tick();timer=setInterval(tick,25);
 }catch(e){pause();controls.error(`播放失败：${e.message}`);}
}
function rewind(){selectNote(null);pause();offset=0;showPage(1);update(true);}
function seek(target){selectNote(null);pause();offset=Math.min(duration,Math.max(0,target));update(true);}
function speed(value){const resume=playing;pause();rate=value;if(resume)play();}
document.addEventListener('visibilitychange',()=>{if(document.hidden)pause();});
async function load(){
 if(!ipad)$('score').innerHTML='<div class="empty">正在排版乐谱…</div>';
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
 const bytes=edition?edition.midi.toArray():Uint8Array.from(atob(base64),c=>c.charCodeAt(0));
 const midi=edition?.midi??new Midi(bytes.buffer);
 const interpretation=!edition&&interpretationFor(xml);
 const reportUrl=!edition&&!interpretation&&project?.reportURL;
 const report=reportUrl?await fetch(reportUrl).then(r=>{if(!r.ok)throw Error('演奏标记读取失败');return r.json();}):null;
 const swing=report?.other_markings.find(m=>m.kind==='swing');
 ({notes,scoreTime,playTime}=edition??arrange(midi,score,expansionMap,swing,interpretation));
 duration=edition?.duration??playTime(midi.duration);
 if(!notes.length || !Number.isFinite(duration) || duration<=0)throw Error('识谱结果未生成可播放音符');
 loaded=true;offset=0;pageCache.clear();layoutSize=null;reflow();
 const status='曲谱已就绪'+(edition?.expressive?' · 已加载逐音演奏参数':'')+(edition?.samples?' · 包内 88 键钢琴采样':' · 原声钢琴采样');
 const arranger=documentXml.querySelector('creator[type="arranger"]')?.textContent;
 controls.ready({bytes,duration,edition:edition&&{expressive:edition.expressive,arranger},interpretation,status});
 update();
 window.__pianoLab={get mode(){return mode},get page(){return currentPage},get pages(){return toolkit?.getPageCount()},get tempos(){return midi.header.tempos},get notes(){return notes.length},get duration(){return duration},get playing(){return playing},get position(){return position()},get audioState(){return audio?.state},get toolkit(){return toolkit},get audio(){return audio},get piano(){return piano}};
 }catch(e){
  loaded=false;controls.error(`曲谱加载失败：${e.message}`);
  if(!ipad){
   const message=document.createElement('div');message.className='empty';
   message.textContent=`曲谱加载失败：${e.message}。请返回项目重试。`;$('score').replaceChildren(message);
  }
 }
}
load();
window.pianoLabPause=pause;
