export function createKeyboard(container, onPress) {
 const keys=new Map(), held=new Map();
 const names=['C','C♯','D','D♯','E','F','F♯','G','G♯','A','A♯','B'];
 const hint=document.getElementById('keyboard-hint');
 const prompt='点音符试听，查看同时按下的琴键';
 hint.textContent=prompt;
 hint.setAttribute('aria-live','polite');
 hint.nextElementSibling.innerHTML='<span class="attack-label">● 新按下</span>　<span class="hold-label">● 按住</span>';
 let focus;
 let selected=[];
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
  select(midi,pitches=[],sustained){
   focus?.removeAttribute('aria-current');
   for(const key of selected)key.classList.remove('selected');
   selected=pitches.map(m=>keys.get(m));
   for(const key of selected)key.classList.add('selected');
   focus=keys.get(midi);
   if(!focus){hint.textContent=midi===null?prompt:'该音不在 88 键范围内';return;}
   focus.setAttribute('aria-current','true');
   const flat=selected.length===1 && focus.classList.contains('selected') && focus.classList.contains('black')?` / ${names[midi%12+1]}♭${Math.floor(midi/12)-1}`:'';
   hint.textContent=selected.map(key=>key.getAttribute('aria-label')).join(' · ')+flat;
   if(sustained.size){
    const label=document.createElement('span');
    label.className='hold-label';
    label.textContent='　按住 '+[...sustained].sort((a,b)=>a-b).map(m=>keys.get(m)?.getAttribute('aria-label')).filter(Boolean).join(' · ');
    hint.append(label);
   }
  },
  highlight(attacks,sustained){
   for(const [midi,key] of keys){
    key.classList.toggle('sounding',!!attacks?.has(midi));
    key.classList.toggle('held',!!sustained?.has(midi));
   }
  },
  release(){for(const token of held.values()){token.stop?.();token.key.classList.remove('pressed');}held.clear();}
 };
}
