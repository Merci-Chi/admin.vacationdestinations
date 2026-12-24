const vm=require('node:vm');
const fs=require('node:fs');
const assert=require('node:assert/strict');
const code=fs.readFileSync(require('node:path').join(__dirname,'../pwa.js'),'utf8');
const OLD={revision:'old-build-01',builtAt:100};
const NEW={revision:'new-build-02',builtAt:200};
const key='vd-pwa-release:/';
async function scenario({previous,first=NEW,path='/',modal=false,dirty=false,worker=false}={}){
 const store=new Map(previous?[[key,JSON.stringify(previous)]]:[]);
 const events={},docEvents={}; let release=first, notices=0,reloads=[],interval,activeModal=modal,forms=[],activations=0;
 const doc={
  currentScript:{src:'https://example.test/pwa.js?v=1'},visibilityState:'visible',activeElement:null,
  addEventListener:(name,fn)=>docEvents[name]=fn,
  querySelector:()=>activeModal?{}:null,
  createElement:()=>({setAttribute(){},querySelector(){return {}},remove(){}}),
  body:{append(){notices++}}
 };
 const nav={onLine:true};
 if(worker){
   const callbacks=new Map();
   const waiting={state:'installed',postMessage(){activations++;this.state='activated';reg.waiting=null;callbacks.get('controllerchange')?.()}};
   const reg={installing:null,waiting,addEventListener(){},async update(){}};
   nav.serviceWorker={register:async()=>reg,addEventListener:(name,fn)=>callbacks.set(name,fn),removeEventListener:name=>callbacks.delete(name)};
 }
 const loc={href:'https://example.test'+path,pathname:path,search:'',hash:'',replace:url=>reloads.push(url)};
 const ctx={URL,document:doc,window:{isSecureContext:true,addEventListener:(name,fn)=>events[name]=fn},navigator:nav,localStorage:{getItem:k=>store.get(k)||null,setItem:(k,v)=>store.set(k,v)},location:loc,history:{replaceState(){}},
   fetch:async()=>({ok:true,json:async()=>release}),setTimeout:fn=>setTimeout(fn,0),clearTimeout,setInterval:fn=>{interval=fn}};
 vm.runInNewContext(code,ctx);
 if(dirty){ const form={isConnected:true,closest:()=>null}; forms.push(form);docEvents.input({target:{closest:()=>form}}); }
 const flush=async()=>{for(let i=0;i<6;i++)await new Promise(r=>setTimeout(r,2));};
 await flush();
 return {get notices(){return notices},get reloads(){return reloads},get activations(){return activations},store,async update(v){release=v;events.focus();await flush()},async again(){interval();await flush()},async close(){activeModal=false;for(const f of forms)f.isConnected=false;docEvents.close();await flush()}};
}
(async()=>{
 let s=await scenario();assert.equal(s.notices,0);assert.equal(s.reloads.length,0);assert.equal(JSON.parse(s.store.get(key)).revision,NEW.revision);
 s=await scenario({previous:NEW});assert.equal(s.notices,0);assert.equal(s.reloads.length,0);
 s=await scenario({previous:OLD,first:OLD});await s.update(NEW);assert.equal(s.notices,1);assert.equal(s.reloads.length,1);assert.match(s.reloads[0],/__vd_app_update=new-build-02/);await s.again();assert.equal(s.reloads.length,1);
 s=await scenario({previous:OLD,worker:true});assert.equal(s.activations,1);assert.equal(s.notices,1);assert.equal(s.reloads.length,1);
 s=await scenario({previous:OLD,path:'/checkout.html'});assert.equal(s.notices,0);assert.equal(s.reloads.length,0);
 s=await scenario({previous:OLD,path:'/payment-return.html'});assert.equal(s.reloads.length,0);
 s=await scenario({previous:OLD,modal:true});assert.equal(s.reloads.length,0);await s.close();assert.equal(s.reloads.length,1);
 s=await scenario({previous:OLD,dirty:true});assert.equal(s.reloads.length,0);await s.close();assert.equal(s.reloads.length,1);
 s=await scenario({previous:OLD,first:OLD});s.store.set(key,JSON.stringify(NEW));await s.update(NEW);assert.equal(s.reloads.length,1);
 s=await scenario({previous:NEW,first:OLD});assert.equal(s.reloads.length,0);
 console.log('PASS: first install, same build, auto refresh once, service-worker activation, checkout safety, payment-return safety, modal/dirty-form safety, cross-tab update, stale-release rejection');
})().catch(error=>{console.error(error);process.exitCode=1});
