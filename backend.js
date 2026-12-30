import {config} from './config.js?v=20261219-live-1';
import {demoData,seed} from './data.js?v=20261219-live-1';
import {normalizePackages} from './packages.js?v=20261219-live-1';
import {preparePackagePhoto,blobAsDataURL} from './photo-media.js?v=20261220-mobile-photos';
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
 const [contact,inquiries,report]=await Promise.all([
  db.from('vd_website_contact').select('*').eq('id',1).maybeSingle(),
  db.from('vd_inquiries').select('*').order('created_at',{ascending:false}),
  db.rpc('vd_website_report')
 ]);
 const callToday=new Date().toISOString();
 const [booked,history,manual,availability,overrides,summary,calendarState]=await Promise.all([
  db.from('vd_call_slots').select('*').eq('status','booked').order('starts_at',{ascending:true}).limit(1000),
  db.from('vd_call_slots').select('*').in('status',['completed','cancelled']).order('starts_at',{ascending:false}).limit(300),
  db.from('vd_call_slots').select('*').eq('source','manual').eq('status','open').gte('starts_at',callToday).order('starts_at',{ascending:true}).limit(500),
  db.from('vd_call_availability').select('*').eq('id',1).maybeSingle(),
  db.from('vd_call_day_overrides').select('*').gte('day',new Date(Date.now()-86400000).toISOString().slice(0,10)).order('day'),
  db.rpc('vd_call_open_summary'),
  db.from('vd_calendar_state').select('*').eq('id',1).maybeSingle()
 ]);
 records.callSlots=booked.error||history.error||manual.error?null:[...(booked.data||[]),...(history.data||[]),...(manual.data||[])];
 records.callAvailability=availability.error?null:availability.data;
 records.callOverrides=overrides.error?[]:overrides.data;
 records.callSummary=summary.error?null:summary.data;
 records.callCalendarState=calendarState.error?null:calendarState.data;
 records.websiteContact=contact.error?null:contact.data;
 records.inquiry=inquiries.error?null:(inquiries.data||[]);
 records.websiteReport=report.error?null:(report.data||[]);
 records.email=jobs.map(j=>({id:j.id,reservationId:j.reservation_id,to:j.recipient,subject:j.subject,body:j.body,status:j.status,due:j.due_at,templateId:j.template_id,lastError:j.last_error||null,providerId:j.provider_id||null,attempts:j.attempts,leaseUntil:j.lease_until||null}));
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
  const {error}=await db.rpc('vd_queue_reviewed_email_at',{p_reservation:item.reservationId,p_template:item.templateId,p_subject:item.subject,p_body:item.body,p_request_id:item.id,p_recipient:item.to,p_due_at:item.scheduleAt??null});if(error)throw Error(error.message);
 } else {
  const {error}=await db.from('vd_admin_records').upsert({kind,record_id:item.id,body:item},{onConflict:'kind,record_id'});if(error)throw Error(error.message);
 }
 return item;
}
export async function manageScheduledEmail(job,action,changes={}){
 if(!db)throw Error('Please sign in.');
 const {error}=await db.rpc('vd_manage_scheduled_email',{p_job_id:job.id,p_action:action,p_expected_due_at:job.due,p_expected_subject:job.subject,p_expected_body:job.body,p_subject:changes.subject??null,p_body:changes.body??null,p_due_at:changes.due??null});
 if(error)throw Error(error.message);
}
export async function resetDemo(){if(!isDemo)return;localStorage.removeItem(DKEY);records=demoData();records.package=normalizePackages(records.package,{defaultFeatured:true});return records}

export async function reorderPackages(ids){
 if(ids.length!==records.package.length||new Set(ids).size!==ids.length||ids.some(id=>!records.package.some(p=>p.id===id)))throw Error('Package list changed. Refresh and try again.');
 if(isDemo){const next=structuredClone(records);next.package=ids.map((id,i)=>({...next.package.find(p=>p.id===id),sortOrder:i}));localStorage.setItem(DKEY,JSON.stringify(next));records=next;return}
 const {error}=await db.rpc('vd_reorder_packages',{p_ids:ids});if(error)throw Error(error.message);
}
export async function uploadPackagePhoto(file){
 const image=await preparePackagePhoto(file);
 if(isDemo)return blobAsDataURL(image);
 if(!db)throw Error('Sign in again before uploading photos.');
 const path='packages/'+crypto.randomUUID()+'.jpg';
 const {error}=await db.storage.from('vd-package-media').upload(path,image,{contentType:'image/jpeg',cacheControl:'3600',upsert:false});
 if(error)throw Error(/row.level security|unauthorized|permission|403/i.test(error.message)?'Upload requires owner or manager access and completed MFA. Sign in again if needed.':error.message);
 const url=db.storage.from('vd-package-media').getPublicUrl(path).data.publicUrl;
 if(!url)throw Error('Storage did not return a photo URL.');
 return url;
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

// Public website contact and lead management. Row access is enforced by database policies.
export async function saveContactSettings(values){
 if(!db)throw Error('Please sign in.');
 const {data,error}=await db.from('vd_website_contact').update(values).eq('id',1).select().maybeSingle();
 if(error||!data)throw Error(error?.message||'Website settings were not saved. Manager access is required.');
 return data;
}
export async function saveInquiry(item){
 if(!db)throw Error('Please sign in.');
 const {id,...values}=item;
 const request=id?db.from('vd_inquiries').update(values).eq('id',id):db.from('vd_inquiries').insert({...values,is_callback:false});
 const {data,error}=await request.select().single();
 if(error||!data)throw Error(error?.message||'Inquiry was not saved.');
 return data;
}
