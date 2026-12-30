import {createClient} from "npm:@supabase/supabase-js@2.89.0";
const env=(k:string)=>Deno.env.get(k)||"";
const url="https://glonbvrcudwuzjundrii.supabase.co/functions/v1/vd-calendar-relay";
async function authorized(req:Request){
 const ts=req.headers.get("x-vd-cron-timestamp")||"",sig=req.headers.get("x-vd-cron-signature")||"",secret=env("VD_WORKER_SECRET");
 if(secret.length<32||!/^\d{10}$/.test(ts)||! /^[0-9a-f]{64}$/.test(sig)||Math.abs(Date.now()/1000-Number(ts))>120)return false;
 const e=new TextEncoder(),key=await crypto.subtle.importKey("raw",e.encode(secret),{name:"HMAC",hash:"SHA-256"},false,["verify"]);
 return crypto.subtle.verify("HMAC",key,Uint8Array.from(sig.match(/.{2}/g)!,h=>parseInt(h,16)),e.encode("vd-calendar-worker:process:"+ts));
}
async function relay(action:string,params:Record<string,unknown>={}){const r=await fetch(url,{method:"POST",headers:{"Content-Type":"application/json","x-vd-relay-secret":env("VD_MAIL_RELAY_SECRET")},body:JSON.stringify({action,...params}),signal:AbortSignal.timeout(23000)});const j=await r.json();if(!r.ok||!j.ok)throw Error("Calendar relay failed");return j;}
Deno.serve(async req=>{
 if(req.method!=="POST"||!await authorized(req))return Response.json({error:"Unauthorized"},{status:401});
 const db=createClient(env("SUPABASE_URL"),env("SUPABASE_SERVICE_ROLE_KEY"),{auth:{persistSession:false}});
 const stamp=new Date().toISOString();
 try{
  const s=await relay("sync"),{data:applied,error}=await db.rpc("vd_apply_google_calendar_snapshot",{p_connected:s.connected===true,p_account:s.email||null,p_generation:s.generation||null,p_busy:s.busy||[],p_snapshot_at:stamp});if(error)throw error;
  if(!s.connected||!applied)return Response.json({ok:true,connected:s.connected});
  const {data:jobs,error:e}=await db.from("vd_calendar_jobs").select("slot_id,desired,revision,attempts").eq("pending",true).lte("next_attempt_at",new Date().toISOString()).order("updated_at").limit(10);if(e)throw e;
  let synced=0,failed=0;
  for(const j of jobs||[]){
   const {data:slot,error:se}=await db.from("vd_call_slots").select("id,status,starts_at,ends_at").eq("id",j.slot_id).maybeSingle();if(se||!slot)continue;
   try{
    const action=j.desired==="delete"||slot.status==="cancelled"?"delete":"upsert";
    if(action==="delete"||Date.parse(slot.starts_at)>Date.now())await relay(action,{generation:s.generation,slot:slot.id,start:slot.starts_at,end:slot.ends_at});
    await db.from("vd_calendar_jobs").update({pending:false,attempts:0}).eq("slot_id",j.slot_id).eq("revision",j.revision);synced++;
   }catch{
    failed++;await db.from("vd_calendar_jobs").update({attempts:j.attempts+1,next_attempt_at:new Date(Date.now()+Math.min(60,Math.pow(2,Math.min(j.attempts,5)))*60000).toISOString()}).eq("slot_id",j.slot_id).eq("revision",j.revision);
   }
  }
  return Response.json({ok:true,connected:true,synced,failed});
 }catch{
  await db.from("vd_calendar_state").update({status:"needs_attention",updated_at:new Date().toISOString()}).eq("id",1).eq("connected",true).or("snapshot_at.is.null,snapshot_at.lte."+stamp);
  return Response.json({error:"Calendar sync failed"},{status:502});
 }
});
