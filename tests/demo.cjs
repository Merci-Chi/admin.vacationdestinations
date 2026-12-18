const assert=require('node:assert/strict');
(async()=>{
 const store=new Map();
 global.localStorage={getItem:k=>store.get(k)||null,setItem:(k,v)=>store.set(k,v),removeItem:k=>store.delete(k)};
 const {seed,demoData}=await import('../data.js');
 const backend=await import('../backend.js');
 assert.equal(backend.isDemo,true);
 const first=await backend.load();
 assert.equal(first.reservation.length,5);
 assert.ok(first.reservation.every(r=>r.email.endsWith('@example.test')));
 assert.ok(seed.package.length>=16 && seed.policy.length>=8);
 assert.ok(seed.policy.find(p=>p.id==='package-terms').content.includes('GENERAL ELIGIBILITY'));
 assert.ok(seed.template.some(t=>t.id==='invite') && seed.template.some(t=>t.id==='welcome'));
 assert.equal(seed.package.find(p=>p.id==='intpkg-cancun-mx').title,'Williamsburg');
 const r={...first.reservation[0],eligible:'Qualified',notes:'Demo test'};
 await backend.save('reservation',r);
 const reloaded=await backend.load();
 assert.equal(reloaded.reservation.find(x=>x.id===r.id).notes,'Demo test');
 const rule={...reloaded.rule.find(x=>x.id==='welcome'),enabled:false};
 await backend.save('rule',rule);assert.equal((await backend.load()).rule.find(x=>x.id==='welcome').enabled,false);
 await backend.resetDemo();assert.equal((await backend.load()).rule.find(x=>x.id==='welcome').enabled,true);
 assert.equal(demoData().reservation[0].eligible,'Not reviewed');
 // Render each page via the actual UI module with a tiny DOM test double.
 const root={innerHTML:''},dialog={open:false,close(){}},toast={className:'',textContent:''};
 const events={};global.document={querySelector:s=>s==='#app'?root:s==='#dialog'?dialog:toast,addEventListener:(name,handler)=>events[name]=handler};
 global.location={hash:'',origin:'http://localhost',pathname:'/'};
 global.window={addEventListener(){}};
 await import('../app.js');await new Promise(r=>setTimeout(r,20));
 assert.match(root.innerHTML,/Good to see you, Jennifer/);
 const click=async(action,id)=>{await events.click({target:{closest:()=>({dataset:{action,id},disabled:false})}})};
 for(const [id,heading] of [['reservations','Reservations'],['calendar','Reservation calendar'],['customers','Customers'],['destinations','Destinations &amp; packages'],['payments','Payments'],['email','Email Center'],['automations','Automations'],['documents','Welcome letters'],['policies','Terms &amp; Policies'],['reports','Reports'],['staff','Employees &amp; access'],['settings','Settings']]){
  await click('nav',id);assert.ok(root.innerHTML.includes(heading),id+' render failed');
 }
 await click('open-res','1048');assert.ok(root.innerHTML.includes('Booking requirements'));
 await click('tab','Notes & history');assert.ok(root.innerHTML.includes('Activity history'));
 console.log('PASS demo isolation, catalog mapping, policy/template/rule seed, persistence, reset, all 12 views, reservation tabs');
})().catch(e=>{console.error(e);process.exit(1)});
