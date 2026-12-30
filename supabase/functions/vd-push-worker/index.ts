import {createClient} from "npm:@supabase/supabase-js@2.89.0";
import webpush from "npm:web-push@3.6.7";
const env=(key:string)=>Deno.env.get(key)||"";
async function authorized(req:Request){
 const ts=req.headers.get("x-vd-cron-timestamp")||"", sig=req.headers.get("x-vd-cron-signature")||"",secret=env("VD_WORKER_SECRET");
 if(secret.length<32||!/^\d{10}$/.test(ts)||! /^[0-9a-f]{64}$/.test(sig)||Math.abs(Date.now()/1000-Number(ts))>120)return false;
 const e=new TextEncoder(), key=await crypto.subtle.importKey("raw",e.encode(secret),{name:"HMAC",hash:"SHA-256"},false,["verify"]);
 return crypto.subtle.verify("HMAC",key,Uint8Array.from(sig.match(/.{2}/g)!,h=>parseInt(h,16)),e.encode("vd-push-worker:process:"+ts));
}
function allowedEndpoint(value:string){
 try{const u=new URL(value);return u.protocol==="https:"&&!u.port&&!u.username&&!u.password&&(["fcm.googleapis.com","updates.push.services.mozilla.com","web.push.apple.com","notify.windows.com"].some(h=>u.hostname===h||u.hostname.endsWith("."+h))||u.hostname.endsWith(".push.apple.com"));}catch{return false}
}
Deno.serve(async req=>{
 if(req.method!=="POST"||!await authorized(req))return Response.json({error:"Unauthorized"},{status:401});
 const db=createClient(env("SUPABASE_URL"),env("SUPABASE_SERVICE_ROLE_KEY"),{auth:{persistSession:false}});
 try{
  let {data:keys,error}=await db.from("vd_push_keys").select("*").eq("id",1).maybeSingle();if(error)throw error;
  if(!keys){const pair=webpush.generateVAPIDKeys();const {error:e}=await db.from("vd_push_keys").upsert({id:1,public_key:pair.publicKey,private_key:pair.privateKey},{onConflict:"id",ignoreDuplicates:true});if(e)throw e;
   const result=await db.from("vd_push_keys").select("*").eq("id",1).single();if(result.error)throw result.error;keys=result.data;}
  webpush.setVapidDetails("mailto:reservations@vacationdestinationsfl.com",keys.public_key,keys.private_key);
  const {data:jobs,error:je}=await db.rpc("vd_claim_push_jobs");if(je)throw je;
  let sent=0;
  for(const j of jobs||[]){
   const {data:s,error:se}=await db.from("vd_push_subscriptions").select("*").eq("id",j.subscription_id).maybeSingle();
   if(se)continue;
   const {data:staff}=s?await db.from("vd_staff").select("active,setup_required").eq("user_id",s.user_id).maybeSingle():{data:null};
   if(!s||!staff?.active||staff.setup_required||!allowedEndpoint(s.endpoint)){if(s)await db.from("vd_push_subscriptions").delete().eq("id",s.id);continue;}
   try{
    await webpush.sendNotification({endpoint:s.endpoint,keys:{p256dh:s.p256dh,auth:s.auth_key}},JSON.stringify({title:j.title,body:j.body,route:j.route,tag:j.id}),{TTL:3600,timeout:8000});
    await db.from("vd_push_jobs").update({status:"sent",lease_until:null}).eq("id",j.id);sent++;
   }catch(e:any){
    if([404,410].includes(e?.statusCode))await db.from("vd_push_subscriptions").delete().eq("id",s.id);
    else await db.from("vd_push_jobs").update({status:j.attempts>=3?"failed":"queued",lease_until:null}).eq("id",j.id);
   }
  }
  return Response.json({ok:true,sent});
 }catch{return Response.json({error:"Push processing failed"},{status:500})}
});
