const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const source = fs.readFileSync(path.join(__dirname,'../app.js'),'utf8');
const start=source.indexOf('async function staffSession()');
const end=source.indexOf('async function authenticate(',start);
assert.ok(start>=0&&end>start);
assert.doesNotMatch(source,/auth\.mfa|authMode==='mfa'|invitation-only/i);
async function run(staff,role){
 let rendered=null,refreshed=false,signedOut=false,roleChecks=0;
 const c={rpc:async name=>{assert.equal(name,'vd_staff_role');roleChecks++;return {data:role,error:null}},auth:{signOut:async()=>{signedOut=true}}};
 const sandbox={user:null,authMode:'signin',identity:async()=>staff,client:()=>c,renderAuth:error=>{rendered=error||'auth'},refresh:async()=>{refreshed=true},render:()=>{rendered='workspace'},location:{search:''},URLSearchParams};
 await vm.runInNewContext(source.slice(start,end)+'\nstaffSession()',sandbox);
 return {sandbox,rendered,refreshed,signedOut,roleChecks};
}
(async()=>{
 const pending=await run({active:true,setup_required:true,role:'owner'},null);
 assert.equal(pending.sandbox.authMode,'setup');assert.equal(pending.roleChecks,0);assert.equal(pending.refreshed,false);
 for(const role of ['owner','manager','agent','viewer']){
  const active=await run({active:true,setup_required:false,role},role);
  assert.equal(active.rendered,'workspace');assert.equal(active.refreshed,true);assert.equal(active.roleChecks,1);
 }
 const denied=await run({active:true,setup_required:false,role:'owner'},null);
 assert.equal(denied.signedOut,true);assert.equal(denied.refreshed,false);
 const outsider=await run(null,null);
 assert.equal(outsider.roleChecks,0);assert.equal(outsider.refreshed,false);
 console.log('PASS: password-only login, required setup, active-role verification, and non-staff denial');
})().catch(e=>{console.error(e);process.exit(1)});
