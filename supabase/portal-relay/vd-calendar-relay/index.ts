import {createClient} from "npm:@supabase/supabase-js@2.89.0";
const env=(k:string)=>Deno.env.get(k)||"";
const enc=new TextEncoder(), dec=new TextDecoder();
const callback="https://glonbvrcudwuzjundrii.supabase.co/functions/v1/vd-calendar-relay";
const admin="https://admin.vacationdestinationfl.com/";
const api="https://www.googleapis.com/calendar/v3";
const db=createClient(env("SUPABASE_URL"),env("SUPABASE_SERVICE_ROLE_KEY"),{auth:{persistSession:false}});
const b64=(a:Uint8Array)=>btoa(String.fromCharCode(...a));
const un64=(s:string)=>Uint8Array.from(atob(s),c=>c.charCodeAt(0));
const url64=(a:Uint8Array)=>b64(a).replace(/\+/g,"-").replace(/\//g,"_").replace(/=+$/,"");
const hash=async(s:string)=>url64(new Uint8Array(await crypto.subtle.digest("SHA-256",enc.encode(s))));
const rnd=()=>url64(crypto.getRandomValues(new Uint8Array(32)));
const aad=enc.encode("vd-calendar:"+env("VD_PORTAL_PROJECT_ID"));
async function key(){const k=un64(env("EMAIL_CONNECTION_KEY"));if(k.length!==32)throw Error("Calendar encryption unavailable");return crypto.subtle.importKey("raw",k,"AES-GCM",false,["encrypt","decrypt"]);}
async function seal(value:unknown){const iv=crypto.getRandomValues(new Uint8Array(12)),encrypted=await crypto.subtle.encrypt({name:"AES-GCM",iv,additionalData:aad},await key(),enc.encode(JSON.stringify(value)));return b64(iv)+"."+b64(new Uint8Array(encrypted));}
async function unseal(value:string){const [iv,ct]=value.split(".");return JSON.parse(dec.decode(await crypto.subtle.decrypt({name:"AES-GCM",iv:un64(iv),additionalData:aad},await key(),un64(ct))));}
async function request(url:string,init:RequestInit={}){return fetch(url,{...init,signal:AbortSignal.timeout(12000)});}
async function token(params:Record<string,string>){
 const res=await request("https://oauth2.googleapis.com/token",{method:"POST",body:new URLSearchParams({...params,client_id:env("EMAIL_GOOGLE_CLIENT_ID"),client_secret:env("EMAIL_GOOGLE_CLIENT_SECRET")})});
 if(!res.ok)throw Error("Google authorization failed");return res.json();
}
async function google(access:string,path:string,method="GET",body?:unknown){return request(api+path,{method,headers:{Authorization:"Bearer "+access,"Content-Type":"application/json"},...(body===undefined?{}:{body:JSON.stringify(body)})});}
async function busy(access:string,start:string,end:string){const r=await google(access,"/freeBusy","POST",{timeMin:start,timeMax:end,items:[{id:"primary"}]});if(!r.ok)throw Error("Google free/busy unavailable");const j=await r.json(),c=j.calendars?.primary;if(!c||c.errors?.length||!Array.isArray(c.busy))throw Error("Google free/busy unavailable");return c.busy.map((b:any)=>({start:b.start,end:b.end}));}
async function connection(){const {data,error}=await db.from("vd_calendar_connection").select("*").eq("id",1).maybeSingle();if(error)throw error;return data;}
async function access(row:any){
 const c=await unseal(row.encrypted_credentials);
 if(c.access_token&&Number(c.expires_at)>Date.now()+120000)return c.access_token;
 const t=await token({grant_type:"refresh_token",refresh_token:c.refresh_token});
 if(!t.access_token)throw Error("Google refresh failed");
 const updated=await seal({refresh_token:t.refresh_token||c.refresh_token,access_token:t.access_token,expires_at:Date.now()+Number(t.expires_in||3600)*1000});
 const {data,error}=await db.from("vd_calendar_connection").update({encrypted_credentials:updated,updated_at:new Date().toISOString()}).eq("id",1).eq("generation",row.generation).eq("encrypted_credentials",row.encrypted_credentials).select("id");
 if(error)throw error;if(!data?.length){const current=await connection();if(!current||current.generation!==row.generation)throw Error("Calendar connection changed");return access(current);}
 return t.access_token;
}
const redirect=(status:string)=>new Response(null,{status:303,headers:{Location:admin+"?calendar="+status+"#availability","Cache-Control":"no-store","Referrer-Policy":"no-referrer"}});
const json=(data:unknown,status=200)=>Response.json(data,{status,headers:{"Cache-Control":"no-store"}});
async function authorized(req:Request){
 const secret=env("VD_MAIL_RELAY_SECRET"),provided=req.headers.get("x-vd-relay-secret")||"";
 if(secret.length<32||provided.length>256)return false;
 const a=await hash(provided),b=await hash(secret);let d=0;for(let i=0;i<a.length;i++)d|=a.charCodeAt(i)^b.charCodeAt(i);return d===0;
}
const uuid=(s:unknown)=>typeof s==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(s);
function interval(p:any){const a=Date.parse(p.start),b=Date.parse(p.end);if(!Number.isFinite(a)||!Number.isFinite(b)||a>=b||b-a>2*3600000)throw Error("Invalid appointment range");return [new Date(a).toISOString(),new Date(b).toISOString()];}
Deno.serve(async req=>{
 if(req.method==="GET"){
  try{
   const u=new URL(req.url),state=u.searchParams.get("state"),code=u.searchParams.get("code");
   if(!state||state.length>100)return redirect("error");
   const {data,error}=await db.from("vd_calendar_oauth_states").delete().eq("state_hash",await hash(state)).gt("expires_at",new Date().toISOString()).select("verifier").maybeSingle();
   if(error||!data||!code||u.searchParams.has("error"))return redirect("error");
   const t=await token({grant_type:"authorization_code",code,redirect_uri:callback,code_verifier:data.verifier});
   if(!t.refresh_token||!t.access_token)throw Error("Offline access required");
   const user=await request("https://openidconnect.googleapis.com/v1/userinfo",{headers:{Authorization:"Bearer "+t.access_token}});
   const profile=await user.json();if(!user.ok||!profile.email_verified||typeof profile.email!=="string")throw Error("Account verification required");
   await busy(t.access_token,new Date().toISOString(),new Date(Date.now()+3600000).toISOString());
   const encrypted_credentials=await seal({refresh_token:t.refresh_token,access_token:t.access_token,expires_at:Date.now()+Number(t.expires_in||3600)*1000});
   const {error:e}=await db.from("vd_calendar_connection").upsert({id:1,email:profile.email,encrypted_credentials,generation:crypto.randomUUID(),updated_at:new Date().toISOString()});
   if(e)throw e;return redirect("connected");
  }catch{return redirect("error");}
 }
 if(req.method!=="POST"||!await authorized(req))return json({error:"Unauthorized"},401);
 try{
  const raw=await req.text();if(raw.length>4000)return json({error:"Invalid request"},400);const p=JSON.parse(raw);
  if(p.action==="start"){
   if(!env("EMAIL_GOOGLE_CLIENT_ID")||!env("EMAIL_GOOGLE_CLIENT_SECRET"))throw Error("Google OAuth not configured");
   await key();
   const state=rnd(),verifier=rnd();
   await db.from("vd_calendar_oauth_states").delete().lt("expires_at",new Date().toISOString());
   const {error}=await db.from("vd_calendar_oauth_states").insert({state_hash:await hash(state),verifier,expires_at:new Date(Date.now()+600000).toISOString()});if(error)throw error;
   const q=new URLSearchParams({client_id:env("EMAIL_GOOGLE_CLIENT_ID"),redirect_uri:callback,response_type:"code",scope:"openid email https://www.googleapis.com/auth/calendar.freebusy https://www.googleapis.com/auth/calendar.events.owned",access_type:"offline",prompt:"consent select_account",state,code_challenge:await hash(verifier),code_challenge_method:"S256"});
   return json({ok:true,url:"https://accounts.google.com/o/oauth2/v2/auth?"+q});
  }
  if(p.action==="disconnect"){const {error}=await db.from("vd_calendar_connection").delete().eq("id",1);if(error)throw error;return json({ok:true,connected:false});}
  const row=await connection();if(!row)return p.action==="sync"?json({ok:true,connected:false}):json({error:"Calendar not connected"},409);
  if(p.action!=="sync"&&p.generation!==row.generation)return json({error:"Calendar connection changed"},409);
  const a=await access(row);
  if(p.action==="sync"){const start=new Date().toISOString(),end=new Date(Date.now()+91*86400000).toISOString();return json({ok:true,connected:true,email:row.email,generation:row.generation,busy:await busy(a,start,end)});}
  if(p.action==="check"){const [start,end]=interval(p);return json({ok:true,free:(await busy(a,start,end)).length===0});}
  if((p.action==="upsert"||p.action==="delete")&&uuid(p.slot)){
   const id="vd"+p.slot.replaceAll("-","").toLowerCase(),path="/calendars/primary/events/"+id;
   const get=await google(a,path);const absent=[404,410].includes(get.status);
   if(!absent){if(!get.ok)throw Error("Calendar lookup failed");const event=await get.json();if(event.extendedProperties?.private?.vdAppointmentId!==p.slot)throw Error("Event ownership mismatch");}
   if(p.action==="delete"){if(!absent){const res=await google(a,path,"DELETE");if(!res.ok&&![404,410].includes(res.status))throw Error("Calendar event deletion failed");}return json({ok:true});}
   const [start,end]=interval(p);const event={id,summary:"Vacation Destinations phone appointment",description:"Manage this appointment in "+admin+"#appointments",start:{dateTime:start,timeZone:"America/New_York"},end:{dateTime:end,timeZone:"America/New_York"},visibility:"private",transparency:"opaque",extendedProperties:{private:{vdAppointmentId:p.slot}}};
   const res=await google(a,absent?"/calendars/primary/events":path,absent?"POST":"PATCH",event);if(!res.ok)throw Error("Calendar event write failed");
   return json({ok:true});
  }
  return json({error:"Invalid action"},400);
 }catch{return json({error:"Google Calendar request failed. Check connection and Google OAuth settings."},502);}
});
