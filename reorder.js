// Reorder by insertion slots, not by the card that happens to be under the pointer.
export function moveToSlot(ids, id, slot) {
 const from=ids.indexOf(id);
 if(from<0||!Number.isInteger(slot)||slot<0||slot>ids.length)return [...ids];
 const next=ids.filter(value=>value!==id);
 next.splice(slot>from?slot-1:slot,0,id);
 return next;
}
export function featuredOrder(packages, ids) {
 const featured=packages.filter(p=>p.featured&&p.published).map(p=>p.id);
 if(ids.length!==featured.length||new Set(ids).size!==ids.length||ids.some(id=>!featured.includes(id)))throw Error('Featured packages changed. Refresh and try again.');
 let index=0;
 return packages.map(p=>p.featured&&p.published?ids[index++]:p.id);
}
const middle=(a,b)=>(a+b)/2;
function verticalSlot(rects,y) {
 let slot=rects.findIndex(r=>y<middle(r.top,r.bottom));
 if(slot<0)slot=rects.length;
 const prev=rects[slot-1],next=rects[slot];
 const edge=prev&&next?middle(prev.bottom,next.top):next?next.top-4:prev.bottom+4;
 const anchor=next||prev;
 return {slot,left:anchor.left,top:edge-2,width:anchor.width,height:4};
}
export function insertionAt(rects,x,y,grid=false) {
 if(!rects.length)return null;
 if(!grid)return verticalSlot(rects,y);
 // Group the responsive grid into visual rows; DOM and visual ordering match.
 const rows=[];
 rects.forEach((r,index)=>{
  const row=rows.at(-1);
  if(row&&Math.abs(row.top-r.top)<8){row.items.push({...r,index});row.bottom=Math.max(row.bottom,r.bottom)}
  else rows.push({top:r.top,bottom:r.bottom,items:[{...r,index}]});
 });
 if(rows.every(r=>r.items.length===1))return verticalSlot(rects,y);
 let rowIndex=rows.findIndex((row,i)=>i===rows.length-1||y<middle(row.bottom,rows[i+1].top));
 const row=rows[Math.max(0,rowIndex)],items=row.items;
 let i=y>rows.at(-1).bottom?items.length:items.findIndex(r=>x<middle(r.left,r.right));if(i<0)i=items.length;
 const prev=items[i-1],next=items[i],anchor=next||prev;
 const edge=prev&&next?middle(prev.right,next.left):next?next.left-4:prev.right+4;
 return {slot:next?next.index:prev.index+1,left:edge-2,top:anchor.top,width:4,height:anchor.height};
}
const rectOf=el=>{const {left,right,top,bottom,width,height}=el.getBoundingClientRect();return {left,right,top,bottom,width,height}};
export function installPackageReorder({canReorder,onReorder}) {
 let drag=null,pending=null,marker=null,frame=0;
 const rows=container=>[...container.querySelectorAll(':scope > [data-reorder-id]')];
 function clearMarker(){marker?.remove();marker=null}
 function cleanup(){
  if(frame)cancelAnimationFrame(frame);frame=0;
  drag?.item.classList.remove('is-reordering');
  if(pending){try{if(pending.handle.hasPointerCapture(pending.pointerId))pending.handle.releasePointerCapture(pending.pointerId)}catch{}}
  drag=null;pending=null;clearMarker();
 }
 function start(item,mode){
  const container=item.closest('[data-reorder-list]');
  if(!container||!canReorder())return false;
  drag={item,container,id:item.dataset.reorderId,group:container.dataset.reorderList,mode,placement:null};
  item.classList.add('is-reordering');return true;
 }
 function aim(x,y){
  if(!drag)return null;
  const bounds=rectOf(drag.container),pad=12;
  if(x<bounds.left-pad||x>bounds.right+pad||y<bounds.top-pad||y>bounds.bottom+pad){
   drag.placement=null;clearMarker();return null;
  }
  const p=insertionAt(rows(drag.container).map(rectOf),x,y,drag.group==='featured');
  drag.placement=p;
  if(!p){clearMarker();return null}
  if(!marker){marker=document.createElement('div');marker.className='package-insertion-line';marker.setAttribute('aria-hidden','true');document.body.append(marker)}
  Object.assign(marker.style,{left:p.left+'px',top:p.top+'px',width:p.width+'px',height:p.height+'px'});
  return p;
 }
 function finish(x,y){
  if(!drag){cleanup();return}
  const p=aim(x,y),{group,id}=drag;
  cleanup();
  if(p&&canReorder())void onReorder(group,id,p.slot);
 }
 // Desktop: native dragging from the card or row, except other action buttons.
 document.addEventListener('dragstart',e=>{
  const item=e.target.closest?.('[data-reorder-id]');
  if(!item)return;
  if(pending||!canReorder()||e.target.closest('input,select,textarea,a,[data-reorder-handle]')||
     (e.target.closest('button')&&!e.target.closest('.featured-card'))){e.preventDefault();return}
  if(!start(item,'native')){e.preventDefault();return}
  e.dataTransfer.effectAllowed='move';e.dataTransfer.setData('text/plain',drag.id);
 });
 document.addEventListener('dragover',e=>{
  if(drag?.mode!=='native')return;
  if(aim(e.clientX,e.clientY)){e.preventDefault();e.dataTransfer.dropEffect='move'}
 });
 document.addEventListener('dragleave',e=>{
  if(drag?.mode==='native'&&!e.relatedTarget){drag.placement=null;clearMarker()}
 });
 document.addEventListener('drop',e=>{
  if(drag?.mode!=='native')return;
  e.preventDefault();finish(e.clientX,e.clientY);
 });
 document.addEventListener('dragend',()=>{if(drag?.mode==='native')cleanup()});
 // Grip uses Pointer Events for desktop, touch and pen, including Safari/iOS.
 document.addEventListener('pointerdown',e=>{
  const handle=e.target.closest?.('[data-reorder-handle]');
  if(!handle||e.button!==0||!e.isPrimary||!canReorder()||drag||pending)return;
  const item=handle.closest('[data-reorder-id]');if(!item)return;
  e.preventDefault();handle.focus({preventScroll:true});
  pending={handle,item,pointerId:e.pointerId,x:e.clientX,y:e.clientY,lastX:e.clientX,lastY:e.clientY};
  try{handle.setPointerCapture(e.pointerId)}catch{}
 });
 function scrollLoop(){
  frame=0;
  if(drag?.mode!=='pointer'||!pending)return;
  const {lastX:x,lastY:y}=pending;
  const bounds=rectOf(drag.container);
  if(x>=bounds.left-12&&x<=bounds.right+12){
   const edge=90,delta=y<edge?-Math.min(16,(edge-y)/4):y>window.innerHeight-edge?Math.min(16,(y-(window.innerHeight-edge))/4):0;
   if(delta){window.scrollBy(0,delta);aim(x,y)}
  }
  frame=requestAnimationFrame(scrollLoop);
 }
 document.addEventListener('pointermove',e=>{
  if(!pending||e.pointerId!==pending.pointerId)return;
  pending.lastX=e.clientX;pending.lastY=e.clientY;
  if(!drag&&Math.hypot(e.clientX-pending.x,e.clientY-pending.y)<6)return;
  if(!drag){if(!start(pending.item,'pointer')){cleanup();return}frame=requestAnimationFrame(scrollLoop)}
  e.preventDefault();aim(e.clientX,e.clientY);
 },{passive:false});
 document.addEventListener('pointerup',e=>{
  if(pending?.pointerId!==e.pointerId)return;
  if(drag?.mode==='pointer'){e.preventDefault();finish(e.clientX,e.clientY)}else cleanup();
 });
 document.addEventListener('pointercancel',e=>{if(pending?.pointerId===e.pointerId)cleanup()});
 document.addEventListener('lostpointercapture',e=>{if(pending?.pointerId===e.pointerId)cleanup()});
 document.addEventListener('keydown',e=>{
  if(e.key==='Escape'&&(drag||pending)){e.preventDefault();cleanup();return}
  const handle=e.target.closest?.('[data-reorder-handle]');
  if(!handle||!canReorder()||drag||pending||!['ArrowLeft','ArrowRight','ArrowUp','ArrowDown','Home','End'].includes(e.key))return;
  const item=handle.closest('[data-reorder-id]'),container=item?.closest('[data-reorder-list]');
  if(!container)return;
  const siblings=rows(container),i=siblings.indexOf(item);
  if(i<0)return;
  e.preventDefault();
  const slot=e.key==='Home'?0:e.key==='End'?siblings.length:
   ['ArrowLeft','ArrowUp'].includes(e.key)?Math.max(0,i-1):Math.min(siblings.length,i+2);
  void onReorder(container.dataset.reorderList,item.dataset.reorderId,slot,true);
 });
 window.addEventListener('blur',cleanup);
}
