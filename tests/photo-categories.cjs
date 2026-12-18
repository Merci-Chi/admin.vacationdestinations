const {JSDOM}=require('jsdom'),assert=require('node:assert/strict');
(async()=>{
const dom=new JSDOM('<div id="app"></div><dialog id="dialog"></dialog><div id="toast"></div>',{url:'http://localhost/'});
const w=dom.window;Object.assign(global,{document:w.document,window:w,location:w.location,localStorage:w.localStorage,FormData:w.FormData,HTMLImageElement:w.HTMLImageElement});
const d=document.querySelector('dialog');d.showModal=()=>d.setAttribute('open','');d.close=()=>d.removeAttribute('open');
const wait=()=>new Promise(r=>setTimeout(r,40));const q=(s,within=document)=>{const el=within.querySelector(s);assert.ok(el,s);return el};const click=async(s,within=document)=>{q(s,within).click();await wait()};
await import('../app.js');await wait();await click('[data-action="nav"][data-id="destinations"]');await click('[data-package-id="pkg-daytona-beach-fl"] [data-action="edit-package"]');
assert.equal(d.querySelectorAll('.gallery-card').length,1);
await click('[data-action="photo-tab"][data-id="hotel"]',d);assert.equal(d.querySelectorAll('.gallery-card').length,6);
await click('[data-action="photo-tab"][data-id="activities"]',d);assert.equal(d.querySelectorAll('.gallery-card').length,5);
q('[name="photo-url"]',d).value='https://example.com/new-activity.jpg';await click('[data-action="photo-add"]',d);assert.equal(d.querySelectorAll('.gallery-card').length,6);
const select=d.querySelector('.gallery-card:last-child [data-photo-category]');select.value='hotel';select.dispatchEvent(new w.Event('change',{bubbles:true}));await wait();assert.equal(d.querySelectorAll('.gallery-card').length,5);
await click('[data-action="photo-tab"][data-id="hotel"]',d);assert.equal(d.querySelectorAll('.gallery-card').length,7);
await click('.gallery-card:last-child [data-action="photo-up"]',d);
const f=q('form',d);f.dispatchEvent(new w.SubmitEvent('submit',{bubbles:true,cancelable:true,submitter:q('[type="submit"]',f)}));await wait();assert.ok(!d.open,q('#toast').textContent);
const p=JSON.parse(localStorage.getItem('vd-admin-demo-v2')).package.find(p=>p.id==='pkg-daytona-beach-fl');const hotel=p.photos.filter(x=>x.category==='hotel');assert.equal(hotel[5].url,'https://example.com/new-activity.jpg');assert.equal(p.photos.filter(x=>x.category==='activities').length,5);
console.log('PASS: existing category counts, add, move between galleries, reorder and persist');w.close();process.exit(0);
})().catch(e=>{console.error(e);process.exit(1)});
