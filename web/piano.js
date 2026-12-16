import Soundfont from 'soundfont-player';

async function decodePiano(audio,samples){
 const entries=await Promise.all(samples.map(async (sample,index)=>{
  const bytes=Uint8Array.from(atob(sample),c=>c.charCodeAt(0));
  return [index+21,await audio.decodeAudioData(bytes.buffer)];
 }));
 return Object.fromEntries(entries);
}

export async function createPiano(audio,samples){
 const buffers=samples?await decodePiano(audio,samples):(await Soundfont.instrument(audio,'/vendor/acoustic_grand_piano-mp3.js')).buffers;
 const trims={};
 for(const [key,buffer] of Object.entries(buffers)){
  const frames=Math.round(buffer.sampleRate*.18);
  let energy=0;
  for(let ch=0;ch<buffer.numberOfChannels;ch++){
   const samples=buffer.getChannelData(ch);
   for(let i=0;i<frames;i++)energy+=samples[i]*samples[i];
  }
  const rms=Math.sqrt(energy/(frames*buffer.numberOfChannels));
  trims[key]=Math.max(.68,Math.min(1.55,(.019/rms)**.6));
 }
 const compressor=audio.createDynamicsCompressor();
 compressor.threshold.value=-14;compressor.knee.value=12;compressor.ratio.value=4;compressor.connect(audio.destination);
 const out=audio.createGain();out.gain.value=1.24;out.connect(compressor);
 const room=audio.createConvolver(),wet=audio.createGain(),damping=audio.createBiquadFilter();
 damping.frequency.value=4300;wet.gain.value=.31;
 const impulse=audio.createBuffer(2,Math.floor(audio.sampleRate*1.65),audio.sampleRate);
 let seed=23;
 for(let ch=0;ch<2;ch++){
  const data=impulse.getChannelData(ch);
  for(let i=Math.floor(.014*audio.sampleRate);i<data.length;i++){
   seed=(1664525*seed+1013904223)>>>0;
   data[i]=(seed/2147483648-1)*Math.exp(-6*i/data.length);
  }
 }
 room.buffer=impulse;out.connect(damping);damping.connect(room);room.connect(wet);wet.connect(compressor);
 const active=new Set();
 function play(midi,when,{gain,duration,release,offset=0,attack,trebleDb}){
  const buffer=buffers[midi];
  if(offset>=buffer.duration)return;
  const source=audio.createBufferSource(),tone=audio.createBiquadFilter(),level=audio.createGain();
  const touch=Math.min(1,gain);
  source.buffer=buffer;
  tone.type='highshelf';tone.frequency.value=1450;tone.gain.value=trebleDb??-13*(1-touch);
  source.connect(tone);tone.connect(level);level.connect(out);
  level.gain.setValueAtTime(0,when);
  level.gain.linearRampToValueAtTime(gain*trims[midi],when+(attack??.002+.01*(1-touch)));
  level.gain.setTargetAtTime(0,when+duration,release/6);
  source.start(when,offset);
  source.stop(when+duration+release);
  function stop(fade=release){
   const now=audio.currentTime;
   if(now<=when){source.stop(now);return;}
   level.gain.cancelAndHoldAtTime(now);
   level.gain.setTargetAtTime(0,now,fade/6);
   source.stop(now+fade);
  }
  active.add(stop);
  source.onended=()=>{active.delete(stop);level.disconnect();};
  return {stop};
 }
 return {buffers,out,play,stop(){for(const stop of active)stop(.055);active.clear();}};
}
