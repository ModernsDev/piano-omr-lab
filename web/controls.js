import {createKeyboard} from './keyboard.js';

const $=id=>document.getElementById(id);
const fmt=n=>Math.floor(n/60)+':'+String(Math.floor(n%60)).padStart(2,'0');

export function browserControls({play,pause,rewind,seek,speed,mode,turnPage,press},project,scoreUrl,local){
 if(project){
  document.querySelector('h1').textContent=project.title;
  document.title=project.title+' · 曲谱试奏';
  const pdf=document.querySelector('#info-dialog a');
  pdf.href=project.pdfURL;
  if(local)fetch(pdf.href,{method:'HEAD'}).then(r=>pdf.hidden=!r.ok);
  else pdf.hidden=false;
  if(local){$('switch-score').textContent='返回示例';$('switch-score').href='/';}
 }
 $('badge').textContent=project?.badge || (project?'AI 识谱':'Piano OMR Lab · 原创示例');
 $('detail').textContent=project?.pages ? `来源 PDF 第 ${project.pages.join('、')} 页 · 识谱结果请对照原谱试听核对。` : (local?'本机文件 data/score.musicxml':'溪畔 · Brookside — 3/4 拍双手练习曲');
 const keyboard=createKeyboard($('keyboard'),press);
 $('prev-page').onclick=()=>turnPage(-1);
 $('next-page').onclick=()=>turnPage(1);
 $('info').onclick=()=>$('info-dialog').showModal();
 $('close-info').onclick=()=>$('info-dialog').close();
 document.addEventListener('keydown',e=>{
  if($('info-dialog').open || /INPUT|SELECT|TEXTAREA/.test(e.target.tagName))return;
  if(e.key==='ArrowLeft'||e.key==='ArrowRight'){e.preventDefault();turnPage(e.key==='ArrowRight'?1:-1);}
 });
 $('mode').onchange=()=>{
  document.querySelector('.keyboard-dock').hidden=$('mode').value==='performance';
  mode($('mode').value);
 };
 $('play').onclick=play;
 $('stop').onclick=rewind;
 $('seek').oninput=()=>seek(Number($('seek').value));
 $('speed').onchange=()=>speed(Number($('speed').value));
 return {
  ...keyboard,
  error(message){$('status').textContent=message;$('keyboard-hint').textContent=message;},
  page(page,pages,mode){
   $('page-label').textContent=`${page} / ${pages} 页`;
   $('prev-page').disabled=page===1;$('next-page').disabled=page===pages;
   $('score-info').textContent=mode==='performance'?'固定分页 · 手动翻页 · 点音符定位':'左右滑动翻页 · 暂停时点音符试听';
  },
  progress(t,duration,playing,busy,pedal){
   $('seek').value=t;$('clock').textContent=`${fmt(t)} / ${fmt(duration)}`;
   const label=playing?'Ⅱ 暂停':busy?'加载音色…':'▶ 播放';
   if($('play').textContent!==label)$('play').textContent=label;
   $('play').disabled=busy||!duration;
   if(pedal!=null){
    const hint=$('keyboard-hint'),text=pedal?'延音踏板 ● 踩下':'延音踏板 ○ 抬起';
    if(hint.textContent!==text)hint.textContent=text;
   }
  },
  ready({bytes,duration,edition,interpretation,status}){
   $('midi-download').href=URL.createObjectURL(new Blob([bytes],{type:'audio/midi'}));
   $('midi-download').download='score.mid';$('download').href=scoreUrl;
   $('stop').disabled=false;$('seek').disabled=false;$('seek').max=duration;$('download').hidden=false;
   if(edition){
    $('badge').textContent=edition.expressive?'演奏版 · 逐音表现力':'演奏版 · 录音转谱';
    $('detail').textContent=edition.arranger||project?.title||'';
    document.querySelector('#info-dialog a').textContent='演奏版 PDF ↗';
    document.querySelector('#info-dialog .muted').textContent='根据录音转写，踏板和放键位置为听辨估计。谱面整理了节奏，播放与 MIDI 保留触键时差、力度和换踏板间隙。';
   }
   if(interpretation){
    $('badge').textContent=interpretation.label;
    $('detail').textContent+=' 播放加入参考演奏的速度变化和装饰音，导出保留原谱。';
   }
   $('status').textContent=status;
  }
 };
}
