// Quarter-hour availability editor. Persist duration and windows only on explicit Save.
const DAYS=['Sunday','Monday','Tuesday','Wednesday','Thursday','Friday','Saturday'];
const ORDER=[1,2,3,4,5,6,0];
const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const clone=v=>JSON.parse(JSON.stringify(v));
const emptyWeek=()=>Object.fromEntries(DAYS.map((_,i)=>[i,[]]));
const fmt=m=>{const h=Math.floor(m/60),n=m%60;return (h%12||12)+':'+String(n).padStart(2,'0')+' '+(h===24?'AM (next day)':h<12?'AM':'PM');};
const dateInEastern=(v=Date.now())=>{const p=Object.fromEntries(new Intl.DateTimeFormat('en-US',{timeZone:'America/New_York',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date(v)).map(x=>[x.type,x.value]));return p.year+'-'+p.month+'-'+p.day;};
const addDays=(date,n)=>new Date(Date.parse(date+'T12:00:00Z')+n*86400000).toISOString().slice(0,10);
const dow=date=>new Date(date+'T12:00:00Z').getUTCDay();
const durationText=n=>n<60?n+' minutes':Math.floor(n/60)+' hr'+(n%60?' '+n%60+' min':'');
const durationOptions=(value,inherit=false)=> (inherit?'<option value="">Use weekly appointment length</option>':'')+Array.from({length:8},(_,i)=>15*(i+1)).map(n=>'<option value="'+n+'" '+(Number(value)===n?'selected':'')+'>'+durationText(n)+'</option>').join('');
const sorted=arr=>[...arr].sort((a,b)=>a.start-b.start);
export function validateWindows(windows){
 if(!Array.isArray(windows)||windows.length>8)throw Error('Use up to eight time ranges per day.');
 let prev=-1;for(const w of sorted(windows)){if(!Number.isInteger(w.start)||!Number.isInteger(w.end)||w.start<0||w.end>1440||w.start%15||w.end%15||w.end<=w.start)throw Error('Choose start and end times on a 15-minute boundary.');if(w.start<prev)throw Error('Time ranges must not overlap.');prev=w.end;}return sorted(windows);
}
export function slotCount(windows,duration){return validateWindows(windows).reduce((sum,w)=>sum+Math.floor((w.end-w.start)/duration),0);}
export function addWindow(windows){
 const list=validateWindows(windows);if(!list.length)return [{start:540,end:1020}];if(list.length>=8)throw Error('Each day can have up to eight time ranges.');
 // Prefer a later one-hour gap, then another available gap. Never overlap.
 const gaps=[];let from=0;for(const w of list){if(w.start-from>=15)gaps.push([from,w.start]);from=w.end;}if(1440-from>=15)gaps.push([from,1440]);
 const gap=gaps.find(([a,b])=>a>=list.at(-1).end&&b-a>=60)||gaps.find(([a,b])=>a>=480&&b-a>=60)||gaps.find(([a,b])=>b-a>=60)||gaps[0];
 if(!gap)throw Error('This day is already fully covered. Shorten an existing range first.');
 return sorted([...list,{start:gap[0],end:Math.min(gap[0]+60,gap[1])}]);
}
const timeOptions=(current,isEnd)=>Array.from({length:96},(_,i)=>(i+(isEnd?1:0))*15).map(m=>'<option value="'+m+'" '+(m===current?'selected':'')+'>'+fmt(m)+'</option>').join('');
function block(w,kind,key,i,disabled){
 const attr=(disabled?' disabled':'');
 return '<div class="availability-block" data-av-kind="'+kind+'" data-av-key="'+key+'" data-av-index="'+i+'"><div class="availability-time-range" style="--range-start:'+w.start/14.4+'%;--range-end:'+w.end/14.4+'%"><span></span></div><div class="availability-controls"><label class="availability-slider"><span>From <select aria-label="Start time" data-av-edge="start"'+attr+'>'+timeOptions(w.start,false)+'</select></span><input type="range" min="0" max="1425" step="15" value="'+w.start+'" data-av-edge="start" aria-label="Start time" aria-valuetext="'+esc(fmt(w.start))+'"'+attr+'></label><label class="availability-slider"><span>To <select aria-label="End time" data-av-edge="end"'+attr+'>'+timeOptions(w.end,true)+'</select></span><input type="range" min="15" max="1440" step="15" value="'+w.end+'" data-av-edge="end" aria-label="End time" aria-valuetext="'+esc(fmt(w.end))+'"'+attr+'></label>'+(disabled?'':'<button type="button" class="btn small ghost availability-remove" data-av-command="remove" aria-label="Remove time range">×</button>')+'</div></div>';
}
const dayContent=(windows,kind,key,disabled)=>windows.length?windows.map((w,i)=>block(w,kind,key,i,disabled)).join(''):'<p class="availability-closed">Unavailable</p>';
const labels=(minutes,count)=>durationText(minutes)+' · '+count+' '+(count===1?'slot':'slots');
let editor=null, requestedDate=null;
export function selectAvailabilityDate(day){requestedDate=day;}
export function mountAvailability(root,{settings,overrides=[],summary=[],canEdit=false,saveWeek,saveDay,onError}){
 if(!root)return;
 if(!settings){root.innerHTML='<div class="empty"><strong>Availability service unavailable. Refresh to try again.</strong></div>';return;}
 const revision=Number(settings.revision);
 const today=dateInEastern(),max=addDays(today,90);
 if(!editor||editor.revision!==revision){editor={revision,weekly:clone(settings.weekly||emptyWeek()),duration:settings.duration_minutes,date:editor?.date||today,dayWindows:null,dayDuration:null};}
 if(requestedDate){editor.date=requestedDate;editor.dayWindows=null;requestedDate=null;}
 if(editor.date<today||editor.date>max)editor.date=today;
 function storedDay(){return overrides.find(o=>o.day===editor.date);}
 function resetDay(){const o=storedDay();editor.dayWindows=clone(o?o.windows:(settings.weekly?.[dow(editor.date)]||[]));editor.dayDuration=o?.duration_minutes??null;}
 if(editor.dayWindows===null)resetDay();
 const state=editor;
 const disabled=!canEdit;
 const statusFor=(arr,duration)=>{try{return arr.length?labels(duration,slotCount(arr,duration)):'Unavailable';}catch{return 'Check time ranges';}};
 const weeklyChanged=()=>JSON.stringify(state.weekly)!==JSON.stringify(settings.weekly)||state.duration!==settings.duration_minutes;
 const dayChanged=()=>{const o=storedDay();return JSON.stringify(state.dayWindows)!==JSON.stringify(o?.windows??settings.weekly?.[dow(state.date)]??[])||state.dayDuration!==(o?.duration_minutes??null);};
 const availCount=summary.reduce((sum,x)=>sum+Number(x.open_count||0),0);
 function draw(){
  root.innerHTML='<section class="panel availability-panel"><div class="panel-head availability-head"><div><h2>Recurring weekly availability</h2><p>Repeat these hours every week. All times are Eastern (Florida). Each slider snaps to 15-minute increments.</p></div><div class="availability-duration"><label class="field">Appointment length<select id="av-duration" '+(disabled?'disabled':'')+'>'+durationOptions(state.duration)+'</select></label></div></div><div class="panel-body"><div class="availability-week">'+ORDER.map(i=>{const arr=state.weekly[i]||[];return '<article class="availability-day" data-av-day="'+i+'"><div class="availability-day-heading"><strong>'+DAYS[i]+'</strong><span class="availability-status" data-av-week-label="'+i+'">'+esc(statusFor(arr,state.duration))+'</span></div><div class="availability-day-blocks">'+dayContent(arr,'week',i,disabled)+'</div><div class="availability-day-actions">'+(disabled?'': '<button type="button" class="btn small" data-av-command="add-week" data-av-day-index="'+i+'">'+(arr.length?'Add range':'Set hours')+'</button><button type="button" class="btn small ghost" data-av-command="clear-week" data-av-day-index="'+i+'" '+(!arr.length?'disabled':'')+'>Clear</button>')+'</div></article>';}).join('')+'</div><div class="availability-savebar"><span id="av-week-dirty" class="muted">'+(weeklyChanged()?'Unsaved changes':availCount+' available appointment times in the next 90 days')+'</span>'+(disabled?'':'<div class="actions"><button type="button" class="btn ghost" data-av-command="reset-week">Reset</button><button type="button" class="btn primary" data-av-command="save-week">Save weekly availability</button></div>')+'</div></div></section>'+
  '<section class="panel availability-panel"><div class="panel-head availability-head"><div><h2>Adjust a specific date</h2><p>Override a day for holidays, appointments, or different working hours. Confirmed calls are never removed.</p></div></div><div class="panel-body"><div class="availability-override-fields"><label class="field">Date<input type="date" id="av-date" min="'+today+'" max="'+max+'" value="'+esc(state.date)+'"></label><label class="field">Appointment length<select id="av-day-duration" '+(disabled?'disabled':'')+'>'+durationOptions(state.dayDuration,true)+'</select></label></div><article class="availability-day availability-date-editor"><div class="availability-day-heading"><strong>'+esc(new Intl.DateTimeFormat('en-US',{weekday:'long',month:'long',day:'numeric',timeZone:'UTC'}).format(new Date(state.date+'T12:00:00Z')))+'</strong><span id="av-date-label" class="availability-status">'+esc(statusFor(state.dayWindows,state.dayDuration||settings.duration_minutes))+'</span></div><div class="availability-day-blocks">'+dayContent(state.dayWindows,'date',0,disabled)+'</div><div class="availability-day-actions">'+(disabled?'':'<button type="button" class="btn small" data-av-command="add-date">'+(state.dayWindows.length?'Add range':'Set hours')+'</button><button type="button" class="btn small ghost" data-av-command="clear-date" '+(!state.dayWindows.length?'disabled':'')+'>Clear day</button>')+'</div></article><p id="av-date-status" class="muted">'+(dayChanged()?'Unsaved date changes.':storedDay()?'Custom availability saved for this date.':'This date currently follows the weekly schedule.')+' Saving custom hours replaces unbooked manual slots for this date.</p>'+(disabled?'':'<div class="availability-savebar"><button type="button" class="btn" data-av-command="restore-date" '+(!storedDay()?'disabled':'')+'>Restore weekly hours</button><button type="button" class="btn primary" data-av-command="save-date">Save date override</button></div>')+
  '<div class="availability-override-list"><h3>Upcoming date overrides</h3>'+(overrides.length?overrides.map(o=>'<button type="button" class="availability-override-chip" data-av-command="select-date" data-av-date="'+esc(o.day)+'"><strong>'+esc(o.day)+'</strong><span>'+esc(o.windows.length?statusFor(o.windows,o.duration_minutes||settings.duration_minutes):'Closed')+'</span></button>').join(''):'<p class="muted">No date overrides set.</p>')+'</div></div></section>';
 }
 function updateLabels(kind,key){
  if(kind==='week'){const label=root.querySelector('[data-av-week-label="'+key+'"]');if(label)label.textContent=statusFor(state.weekly[key],state.duration);const dirty=root.querySelector('#av-week-dirty');if(dirty)dirty.textContent='Unsaved changes';}
  else{root.querySelector('#av-date-label').textContent=statusFor(state.dayWindows,state.dayDuration||settings.duration_minutes);root.querySelector('#av-date-status').textContent='Unsaved date changes. Save to replace unbooked times for this date.';}
 }
 function edgeUpdate(input){
  const el=input.closest('[data-av-kind]');if(!el||!canEdit)return;const {avKind:kind,avKey:key,avIndex:index}=el.dataset,edge=input.dataset.avEdge,arr=kind==='week'?state.weekly[key]:state.dayWindows,w=arr[Number(index)];if(!w)return;
  const value=Number(input.value);if(edge==='start')w.start=Math.min(value,w.end-15);else w.end=Math.max(value,w.start+15);
  for(const i of el.querySelectorAll('[data-av-edge]')){i.value=w[i.dataset.avEdge];if(i.type==='range')i.setAttribute('aria-valuetext',fmt(Number(i.value)));}
  const track=el.querySelector('.availability-time-range');track.style.setProperty('--range-start',w.start/14.4+'%');track.style.setProperty('--range-end',w.end/14.4+'%');updateLabels(kind,key);
 }
 root.addEventListener('input',e=>{if(e.target.matches('[data-av-edge][type=range]'))edgeUpdate(e.target);});
 root.addEventListener('change',e=>{const t=e.target;if(t.matches('select[data-av-edge]'))edgeUpdate(t);if(t.id==='av-duration'&&canEdit){state.duration=Number(t.value);draw();}if(t.id==='av-day-duration'&&canEdit){state.dayDuration=t.value?Number(t.value):null;draw();}if(t.id==='av-date'){if(t.value<today||t.value>max){draw();return;}state.date=t.value;resetDay();draw();}});
 let saving=false;
 root.addEventListener('click',async e=>{
  const b=e.target.closest('[data-av-command]');if(!b||b.disabled||saving)return;const act=b.dataset.avCommand;
  try{
   if(act==='select-date'){state.date=b.dataset.avDate;resetDay();draw();root.querySelector('#av-date')?.focus();return;}
   if(!canEdit)return;
   if(act==='add-week'){const i=b.dataset.avDayIndex;state.weekly[i]=addWindow(state.weekly[i]);}
   if(act==='clear-week')state.weekly[b.dataset.avDayIndex]=[];
   if(act==='add-date')state.dayWindows=addWindow(state.dayWindows);
   if(act==='clear-date')state.dayWindows=[];
   if(act==='reset-week'){state.weekly=clone(settings.weekly||emptyWeek());state.duration=settings.duration_minutes;}
   if(act==='remove'){const el=b.closest('[data-av-kind]'),arr=el.dataset.avKind==='week'?state.weekly[el.dataset.avKey]:state.dayWindows;arr.splice(Number(el.dataset.avIndex),1);}
   if(act==='save-week'||act==='save-date'||act==='restore-date'){
    saving=true;b.disabled=true;
    try{
     if(act==='save-week'){const week=Object.fromEntries(ORDER.map(i=>[i,validateWindows(state.weekly[i]||[])]));await saveWeek(week,state.duration,revision);}
     else await saveDay(state.date,act==='restore-date'?[]:validateWindows(state.dayWindows),state.dayDuration,act==='restore-date',revision);
    }finally{saving=false;b.disabled=false;}
    return;
   }
   draw();
  }catch(err){onError?.(err.message||'Unable to save availability.');}
 });
 draw();
}
