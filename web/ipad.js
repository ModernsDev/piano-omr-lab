export function nativeControls(commands){
 const send=data=>window.webkit.messageHandlers.player.postMessage(data);
 const held=new Map();
 window.player={...commands,
  async press(key){
   const token={};
   held.set(key,token);
   const stop=await commands.press(key);
   if(held.get(key)===token)token.stop=stop;else stop?.();
  },
  release(key){held.get(key)?.stop?.();held.delete(key);}
 };
 let last='',focus=null,selected=[],attacks=[],sustained=[];
 return {
  release(){for(const voice of held.values())voice.stop?.();held.clear();},
  select(key,pitches=[]){focus=key;selected=pitches;},
  highlight(on,down){attacks=on?[...on]:selected;sustained=down?[...down]:[];},
  error(error){send({error});},
  page(page,pages,mode){send({page,pages,mode});},
  progress(time,duration,playing,busy,pedal){
   const state={time:Math.floor(time*10)/10,playing,busy,pedal,focus,attacks,sustained};
   const value=JSON.stringify(state);
   if(value!==last){last=value;send(state);}
  },
  ready({bytes,duration,edition,interpretation,status}){
   const midi=btoa(Array.from(bytes,b=>String.fromCharCode(b)).join(''));
   send({duration,midi,status,edition:!!edition,arranger:edition?.arranger||interpretation?.label||''});
  }
 };
}
