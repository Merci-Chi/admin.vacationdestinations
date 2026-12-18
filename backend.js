import {config} from './config.js';
import {demoData} from './data.js';
const configured=Boolean(config.supabaseUrl && config.supabasePublishableKey);
export const isDemo=!configured && config.allowDemo;
let db=null, records=null;
const DKEY='vd-admin-demo-v2';
export async function connect(){
 if(configured){const {createClient}=await import('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.89.0/+esm');db=createClient(config.supabaseUrl,config.supabasePublishableKey,{auth:{persistSession:true,autoRefreshToken:true,detectSessionInUrl:true}});}
 return db;
}
export function client(){return db}
export async function load(){
 if(isDemo){try{records=JSON.parse(localStorage.getItem(DKEY))||demoData()}catch{records=demoData()}return records}
 if(!db)throw Error('Configure the Supabase project before signing in.');
 const {data,error}=await db.from('vd_admin_records').select('kind,record_id,body').order('updated_at',{ascending:false});
 if(error)throw Error(error.message);
 records={};for(const r of data){(records[r.kind]??=[]).push({...r.body,id:r.record_id})}
 const {data:jobs,error:je}=await db.from('vd_email_jobs').select('*').order('due_at',{ascending:false}).limit(500);
 if(je)throw Error(je.message);
 records.email=jobs.map(j=>({id:j.id,reservationId:j.reservation_id,to:j.recipient,subject:j.subject,body:j.body,status:j.status,due:j.due_at,templateId:j.template_id}));
 return records;
}
export async function identity(){
 if(isDemo)return {name:'Jennifer',role:'owner'};
 const {data:{user},error}=await db.auth.getUser();if(error||!user)return null;
 const {data,error:se}=await db.from('vd_staff').select('name,role,active').eq('user_id',user.id).maybeSingle();
 if(se||!data?.active)throw Error('Your account does not have active Vacation Destinations staff access.');
 return data;
}
export async function save(kind,item){
 if(!item.id)throw Error('Record ID is required.');
 if(isDemo){const list=records[kind]??=[];const i=list.findIndex(x=>x.id===item.id);if(i>=0)list[i]=structuredClone(item);else list.unshift(structuredClone(item));localStorage.setItem(DKEY,JSON.stringify(records));return item}
 if(kind==='email'){
  const {error}=await db.rpc('vd_queue_manual_email',{p_reservation:item.reservationId,p_template:item.templateId});if(error)throw Error(error.message);
 } else {
  const {error}=await db.from('vd_admin_records').upsert({kind,record_id:item.id,body:item},{onConflict:'kind,record_id'});if(error)throw Error(error.message);
 }
 return item;
}
export async function resetDemo(){if(!isDemo)return;localStorage.removeItem(DKEY);records=demoData();return records}
