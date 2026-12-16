import { Midi } from '@tonejs/midi';

const pitch={C:0,D:2,E:4,F:5,G:7,A:9,B:11};
const identity=t=>t;

function readExpression(xml){
 const field=xml.querySelector('miscellaneous-field[name="pianolab-expression-v1"]');
 if(!field)return null;
 const values=JSON.parse(field.textContent);
 field.remove();
 const entries=new Map(Object.entries(values));
 const valid=(v,min,max)=>Number.isFinite(v)&&v>=min&&v<=max;
 for(const [id,v] of entries){
  if(!valid(v?.gain,0,2)||!valid(v.attack,.001,.1)||!valid(v.trebleDb,-24,6)||!valid(v.release,.01,4))throw Error('无效的演奏参数：'+id);
 }
 return entries;
}

export function readEdition(xml){
 if(xml.querySelector('miscellaneous-field[name="pianolab-performance"]')?.textContent!=='1')return null;
 const bank=xml.querySelector('miscellaneous-field[name="pianolab-piano-mp3"]');
 const samples=bank?JSON.parse(bank.textContent):null;
 if(bank && (!Array.isArray(samples) || samples.length!==88 || samples.some(s=>typeof s!=='string'||!s.length)))throw Error('曲谱包缺少完整的 88 键钢琴采样');
 bank?.remove();
 const expression=readExpression(xml);
 const midi=new Midi(), track=midi.addTrack(), ids=new Map();
 const unit=midi.header.ppq/Number(xml.querySelector('divisions').textContent);
 midi.header.timeSignatures.push({ticks:0,timeSignature:[4,4]});
 let cursor=0, onset=0;
 for(const measure of xml.querySelectorAll('part > measure')){
  const bpm=Number(measure.querySelector(':scope > sound[tempo]')?.getAttribute('tempo'));
  if(!(bpm>0 && Number.isFinite(bpm)))throw Error('演奏版缺少小节速度');
  midi.header.tempos.push({ticks:cursor,bpm});
  for(const sound of measure.querySelectorAll(':scope > sound[damper-pedal]')){
   track.addCC({number:64,ticks:cursor+Math.round(Number(sound.textContent)*unit),value:sound.getAttribute('damper-pedal')==='yes'?1:0});
  }
  for(const item of measure.querySelectorAll(':scope > note, :scope > backup')){
   const length=Math.round(Number(item.querySelector('duration').textContent)*unit);
   if(item.localName==='backup'){cursor-=length;continue;}
   if(!item.querySelector('chord')){onset=cursor;cursor+=length;}
   const p=item.querySelector('pitch');
   if(!p)continue;
   const key=pitch[p.querySelector('step').textContent]+Number(p.querySelector('alter')?.textContent||0)+12*(1+Number(p.querySelector('octave').textContent));
   const ticks=onset+Math.round(Number(item.getAttribute('attack'))*unit);
   const durationTicks=onset+length+Math.round(Number(item.getAttribute('release'))*unit)-ticks;
   const velocity=Math.round(Number(item.getAttribute('dynamics'))*.9)/127;
   if(!(ticks>=0 && durationTicks>0 && key>=21 && key<=108 && velocity>0 && velocity<=1))throw Error('演奏版音符数据无效');
   track.addNote({ticks,durationTicks,midi:key,velocity});
   const voice=expression?.get(item.id);
   if(expression&&!voice)throw Error('缺少音符的演奏参数：'+item.id);
   expression?.delete(item.id);
   ids.set(ticks*128+key,{id:item.getAttribute('print-object')==='no'?undefined:item.id,voice});
  }
  const ornaments=measure.querySelectorAll('note[print-object="no"]');
  if(ornaments.length){
   ornaments[0].previousElementSibling.remove();
   for(const note of ornaments)note.remove();
  }
 }
 if(expression?.size)throw Error('演奏参数和曲谱不匹配');
 for(const pedal of xml.querySelectorAll('pedal[type="change"]')){
  const direction=pedal.closest('direction'), stop=direction.cloneNode(true);
  stop.querySelector('pedal').setAttribute('type','stop');
  direction.before(stop);
  pedal.setAttribute('type','start');
 }
 midi.header.update();
 const pedals=track.controlChanges[64]||[], byId=new Map();
 const nextKey=new Map();
 const notes=track.notes.slice().reverse().map(n=>{
  const {time,duration}=n, end=time+duration;
  const up=pedals.find(cc=>cc.time>end);
  const sustain=up?.value===0?Math.min(up.time,nextKey.get(n.midi)??Infinity)-time:duration;
  nextKey.set(n.midi,time);
  const {id,voice}=ids.get(n.ticks*128+n.midi);
  const note={id,time,duration,sustain,midi:n.midi,delay:0,...(voice??{gain:.88*(n.velocity*1.13)**1.7,release:.24})};
  if(id)byId.set(id,note);
  return note;
 }).reverse();
 return {midi,notes,byId,samples,expressive:!!expression,scoreTime:identity,playTime:identity,
  duration:Math.max(midi.duration,pedals.at(-1)?.time||0),
  pedalDown:t=>pedals.findLast(cc=>cc.time<=t)?.value===1};
}
