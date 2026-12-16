import { parrinoChristmas } from './performances/parrino-christmas.js';

const interpretations=new Map([['934173:2035316443',parrinoChristmas]]);
export function interpretationFor(xml){
 let hash=2166136261;
 for(let i=0;i<xml.length;i++)hash=Math.imul(hash^xml.charCodeAt(i),16777619);
 return interpretations.get(xml.length+':'+(hash>>>0));
}

const dynamics={ppp:.48,pp:.58,p:.72,mp:.86,mf:1,f:1.16,ff:1.35,fff:1.48};

function phrasing({mei,events},expansionMap,header,swing,interpretation){
 const measures=new Map();
 for(const m of mei.querySelectorAll('measure')){
  const id=m.getAttribute('xml:id');
  measures.set(id,m);
  for(const copy of expansionMap[id]||[])measures.set(copy,m);
 }
 const levels=[{beat:0,value:1}],bars=[],swingBeats=[];
 const subdivisions=new Map();
 let bar;
 for(const event of events){
  const beat=event.qstamp;
  if(event.measureOn){
   if(bar&&!Number.isInteger(beat-bar.beat))subdivisions.delete(bar.beat+Math.floor(beat-bar.beat));
   const m=measures.get(event.measureOn);
   bar={beat,number:Number(m.getAttribute('n'))};
   bars.push(bar);
   for(const mark of m.querySelectorAll('dynam,hairpin')){
    const text=mark.textContent.trim();
    const value=Object.hasOwn(dynamics,text)?dynamics[text]:null;
    const ramp=mark.localName==='hairpin'||/^(cresc|dim|decresc)/i.test(text);
    if(value||ramp)levels.push({beat:beat+Number(mark.getAttribute('tstamp')||1)-1,value});
   }
  }
  if(!swing||!bar||bar.number<swing.measure||bar.number>swing.end_measure)continue;
  const start=bar.beat+Math.floor(beat-bar.beat);
  if(!subdivisions.has(start))subdivisions.set(start,new Set());
  subdivisions.get(start).add(beat-start);
 }
 for(const [beat,parts] of subdivisions){
  if(!parts.has(.5)||[...parts].some(x=>x!==0&&x!==.5))continue;
  const start=header.ticksToSeconds(beat*header.ppq);
  const end=header.ticksToSeconds((beat+1)*header.ppq);
  const ratio=interpretation?.swingRatio(beat)??swing.ratio[0]/(swing.ratio[0]+swing.ratio[1]);
  swingBeats.push({start,end,ratio});
 }
 const timing=interpretation?.timing(header);
 function warp(t,inverse){
  const beat=swingBeats.find(b=>t>=b.start&&t<b.end);
  if(!beat)return t;
  const {start,end,ratio}=beat,x=(t-start)/(end-start);
  const from=inverse?ratio:.5,to=inverse?.5:ratio;
  return x<from?start+(t-start)*to/from:end-(end-t)*(1-to)/(1-from);
 }
 levels.sort((a,b)=>a.beat-b.beat);
 let level=1;
 for(const [i,mark] of levels.entries()){
  if(mark.value)level=mark.value;
  else {mark.value=level;mark.target=levels[i+1];}
 }
 return {
  playTime:t=>{const swung=warp(t,false);return timing?timing.forward(swung):swung;},
  scoreTime:t=>warp(timing?timing.inverse(t):t,true),
  strength(beat){
   if(interpretation)return interpretation.strength(beat);
   const mark=levels.findLast(m=>m.beat<=beat);
   if(!mark.target)return mark.value;
   return mark.value+(mark.target.value-mark.value)*(beat-mark.beat)/(mark.target.beat-mark.beat);
  },
  pulse:beat=>beat-(bars.findLast(b=>b.beat<=beat)?.beat||0)
 };
}

export function arrange(midi,score,expansionMap,swing,interpretation){
 const {playTime,scoreTime,strength,pulse}=phrasing(score,expansionMap,midi.header,interpretation?.swing??swing,interpretation);
 const notes=[],ppq=midi.header.ppq;
 const tracks=midi.tracks.filter(t=>t.notes.length);
 for(const [staff,track] of tracks.entries()){
  const groups=new Map();
  for(const n of track.notes){
   if(!groups.has(n.ticks))groups.set(n.ticks,[]);
   groups.get(n.ticks).push(n);
  }
  const chords=[...groups.values()].map(group=>group.sort((a,b)=>b.midi-a.midi));
  const previous=new Map();
  for(const [i,chord] of chords.entries()){
   const top=chord[0],beat=top.ticks/ppq,phase=pulse(beat);
   const down=phase===0, onBeat=Number.isInteger(phase);
   const accent=down?1.1:onBeat?1.035:phase%1<.45?.84:.93;
   const before=chords[i-1]?.[0],after=chords[i+1]?.[0];
   const peak=before&&after&&top.midi>before.midi&&top.midi>after.midi;
   const lift=!after||after.ticks-top.ticks-top.durationTicks>ppq*.35;
   const phrase=lift?.92:peak?1.09:1;
   const repeated=before?.midi===top.midi&&before.ticks+before.durationTicks+1===top.ticks;
   const touch=strength(beat)*accent*phrase*(1+.032*Math.sin(beat*4.3+staff));
   const time=playTime(top.time);
   const lag=down?0:.004*(1+Math.sin(beat*3.7));
   for(const [j,n] of chord.entries()){
    const melody=staff===0&&j===0;
    const bass=j===chord.length-1&&(staff>0||n.midi<55);
    const weight=melody?1.09:bass?.78:staff===0?.69:.61;
    const gain=n.velocity*weight*touch*(repeated&&!onBeat?.91:1);
    const duration=playTime(n.time+n.duration)-time;
    const delay=lag+(chord.length-1-j)*.003+(melody&&tracks.length>1?.005:0);
    const release=lift?.35:melody?1.05:bass?.58:.72;
    const note={time,midi:n.midi,duration,gain,delay,hold:melody?1:.96,release};
    interpretation?.voice(note,beat,staff,j,chord.length);
    const prior=previous.get(n.midi);
    if(interpretation&&prior?.time===time){
     prior.duration=Math.max(prior.duration,duration);
     continue;
    }
    if(prior&&time-prior.time<prior.duration+.09){
     prior.hold=.85;
     prior.release=.21;
    }
    previous.set(n.midi,note);
    notes.push(note);
   }
  }
 }
 interpretation?.decorate(notes);
 notes.sort((a,b)=>a.time-b.time);
 return {notes,scoreTime,playTime};
}
