export function createKeyboard(container, onPress) {
 const keys=new Map(), held=new Map();
 const names=['C','C♯','D','D♯','E','F','F♯','G','G♯','A','A♯','B'];
 let white=0;
 for(let midi=21;midi<=108;midi++){
  const black=[1,3,6,8,10].includes(midi%12), key=document.createElement('button');
  const name=names[midi%12]+(Math.floor(midi/12)-1);
  key.className=`key ${black?'black':'white'}`;key.dataset.midi=midi;key.setAttribute('aria-label',name);
  key.style.left=`${(black?white-.31:white)/52*100}%`;key.style.width=`${(black?.62:1)/52*100}%`;
  if(midi%12===0 || midi===21)key.textContent=name;
  if(!black)white++;container.append(key);keys.set(midi,key);
  key.onpointerdown=async e=>{
   e.preventDefault();key.setPointerCapture(e.pointerId);
   const token={key,stop:null};held.set(e.pointerId,token);key.classList.add('pressed');
   const stop=await onPress(midi);
   if(held.get(e.pointerId)===token)token.stop=stop;else stop?.();
  };
  const release=e=>{const token=held.get(e.pointerId);if(!token)return;held.delete(e.pointerId);token.stop?.();if(![...held.values()].some(t=>t.key===key))key.classList.remove('pressed');};
  key.onpointerup=release;key.onpointercancel=release;key.onlostpointercapture=release;
  key.onkeydown=async e=>{if((e.key==='Enter'||e.key===' ')&&!e.repeat){e.preventDefault();const stop=await onPress(midi);setTimeout(()=>stop?.(),500);}};
 }
 return {
  highlight(pitches){const active=new Set(pitches);for(const [midi,key] of keys)key.classList.toggle('sounding',active.has(midi));},
  release(){for(const token of held.values()){token.stop?.();token.key.classList.remove('pressed');}held.clear();}
 };
}
