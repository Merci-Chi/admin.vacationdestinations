import {config} from './config.js?v=20261219-live-1';
import {demoData,seed} from './data.js?v=20261219-live-1';
import {normalizePackages} from './packages.js?v=20261219-live-1';
const configured=Boolean(config.supabaseUrl && config.supabasePublishableKey);
export const isDemo=false;
let db=null, records=null;
const DKEY='vd-admin-demo-v2';
export async function connect(){
 if(configured){try{localStorage.removeItem(DKEY)}catch{}const {createClient}=await import('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.89.0/+esm');db=createClient(config.supabaseUrl,config.supabasePublishableKey,{auth:{persistSession:true,autoRefreshToken:true,detectSessionInUrl:true}});}
 return db;
}
export function client(){return db}
export async function load(){
 if(isDemo){try{records=JSON.parse(localStorage.getItem(DKEY))||demoData()}catch{records=demoData()}records.package=normalizePackages(records.package||[],{defaultFeatured:true});records.policy??=[];if(!records.policy.some(p=>p.id==='cookie-policy'))records.policy.push(structuredClone(seed.policy.find(p=>p.id==='cookie-policy')));records.integrations=[];for(const r of records.reservation||[])for(const h of r.history||[])if(h.action==='Demo reservation created')h.action='Reservation created';for(const e of records.email||[])if(e.status==='Simulated')e.status='Unsynced';return records}
 if(!db)throw Error('Configure the Supabase project before signing in.');
 const {data,error}=await db.from('vd_admin_records').select('kind,record_id,body').order('updated_at',{ascending:false});
 if(error)throw Error(error.message);
 records={};for(const r of data){(records[r.kind]??=[]).push({...r.body,id:r.record_id})}
 const {data:jobs,error:je}=await db.from('vd_email_jobs').select('*').order('due_at',{ascending:false}).limit(500);
 if(je)throw Error(je.message);
 records.package=normalizePackages(records.package||[]);
 const {data:published,error:pe}=await db.from('vd_public_policies').select('id,version,published_at');
 if(!pe)for(const p of records.policy||[]){const row=published.find(x=>x.id===p.id&&x.version===p.version);if(row)p.publishedAt=p.version===1&&p.id==='privacy-policy'?'2024-01-01':p.version===1&&p.id==='cookie-policy'?'2026-12-18':row.published_at;}
 const {data:providers,error:ie}=await db.from('vd_integration_status').select('provider,status,checked_at');
 records.integrations=ie?null:(providers||[]);
 records.email=jobs.map(j=>({id:j.id,reservationId:j.reservation_id,to:j.recipient,subject:j.subject,body:j.body,status:j.status,due:j.due_at,templateId:j.template_id}));
 return records;
}
export async function identity(){
 if(isDemo)return {name:'Jennifer',role:'owner'};
 const {data:{user},error}=await db.auth.getUser();if(error||!user)return null;
 const {data,error:se}=await db.from('vd_staff').select('name,role,active,setup_required,setup_completed_at').eq('user_id',user.id).maybeSingle();
 if(se||!data?.active)throw Error('Your account does not have active Vacation Destinations staff access.');
 return data;
}
export async function saveAccountProfile(payload){
 if(!db)throw Error('Please sign in.');
 const {data,error}=await db.functions.invoke('vd-account-profile',{body:payload});
 if(error){let message='Unable to update your account. Try again.';try{const result=await error.context?.json();if(typeof result?.error==='string')message=result.error}catch{}throw Error(message)}
 if(!data?.name)throw Error('Account service did not confirm the update.');
 return data;
}
export async function save(kind,item){
 if(!item.id)throw Error('Record ID is required.');
 if(isDemo){const next=structuredClone(records);const list=next[kind]??=[];const i=list.findIndex(x=>x.id===item.id);if(kind==='package'&&item.featured&&list.filter(p=>p.featured&&p.id!==item.id).length>=5)throw Error('Only five packages can be featured.');if(i>=0)list[i]=structuredClone(item);else list.unshift(structuredClone(item));localStorage.setItem(DKEY,JSON.stringify(next));records=next;return item}
 if(kind==='email'){
  const {error}=await db.rpc('vd_queue_reviewed_email',{p_reservation:item.reservationId,p_template:item.templateId,p_subject:item.subject,p_body:item.body,p_request_id:item.id,p_recipient:item.to});if(error)throw Error(error.message);
 } else {
  const {error}=await db.from('vd_admin_records').upsert({kind,record_id:item.id,body:item},{onConflict:'kind,record_id'});if(error)throw Error(error.message);
 }
 return item;
}
export async function resetDemo(){if(!isDemo)return;localStorage.removeItem(DKEY);records=demoData();records.package=normalizePackages(records.package,{defaultFeatured:true});return records}

export async function reorderPackages(ids){
 if(ids.length!==records.package.length||new Set(ids).size!==ids.length||ids.some(id=>!records.package.some(p=>p.id===id)))throw Error('Package list changed. Refresh and try again.');
 if(isDemo){const next=structuredClone(records);next.package=ids.map((id,i)=>({...next.package.find(p=>p.id===id),sortOrder:i}));localStorage.setItem(DKEY,JSON.stringify(next));records=next;return}
 const {error}=await db.rpc('vd_reorder_packages',{p_ids:ids});if(error)throw Error(error.message);
}
export async function uploadPackagePhoto(file){
 if(!['image/jpeg','image/png','image/webp'].includes(file.type)||file.size>5*1024*1024)throw Error('Choose a JPG, PNG or WebP image under 5 MB.');
 if(isDemo){
  const bitmap=await createImageBitmap(file);const resize=Math.min(1,1000/Math.max(bitmap.width,bitmap.height));const c=document.createElement('canvas');c.width=Math.max(1,Math.round(bitmap.width*resize));c.height=Math.max(1,Math.round(bitmap.height*resize));c.getContext('2d').drawImage(bitmap,0,0,c.width,c.height);bitmap.close();return c.toDataURL('image/jpeg',.76);
 }
 const path='packages/'+crypto.randomUUID()+'.'+({'image/jpeg':'jpg','image/png':'png','image/webp':'webp'}[file.type]);const {error}=await db.storage.from('vd-package-media').upload(path,file,{contentType:file.type});if(error)throw Error(error.message);
 return db.storage.from('vd-package-media').getPublicUrl(path).data.publicUrl;
}

// Import the existing website's catalog, policies, templates and rules without sample guests.
export async function importWebsiteCatalog(){
 if(isDemo||!db)throw Error('Sign in to the connected workspace.');
 const me=await identity();if(me?.role!=='owner')throw Error('Owner permission required.');
 const packages=normalizePackages(seed.package,{defaultFeatured:!(records.package||[]).length});
 const initial={...seed,package:packages};
 const rows=Object.entries(initial).flatMap(([kind,items])=>items.filter(item=>!(records[kind]||[]).some(x=>x.id===item.id)).map(item=>({kind,record_id:item.id,body:item})));
 if(!rows.length)return 0;
 const {error}=await db.from('vd_admin_records').upsert(rows,{onConflict:'kind,record_id',ignoreDuplicates:true});if(error)throw Error(error.message);return rows.length;
}
