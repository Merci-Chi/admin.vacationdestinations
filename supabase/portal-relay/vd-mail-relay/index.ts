// Deploy ONLY in the Steady Hands portal project, after the owner authorizes the connector.
// The caller cannot choose a project, mailbox, provider, token, or sender. No credentials are returned.
import {createClient} from "npm:@supabase/supabase-js@2.95.0";
const env=(k:string)=>Deno.env.get(k)||"";
const PROJECT=env("VD_PORTAL_PROJECT_ID"); // Server-owned, fixed deployment mapping.
const SENDER="reservations@vacationdestinationsfl.com";
const PROVIDER="google";
const enc=new TextEncoder(),dec=new TextDecoder();
const b64=(data:Uint8Array)=>{let s="";for(let i=0;i<data.length;i+=8192)s+=String.fromCharCode(...data.subarray(i,i+8192));return btoa(s)};
const unb64=(s:string)=>Uint8Array.from(atob(s),c=>c.charCodeAt(0));
const base64url=(s:string)=>b64(enc.encode(s)).replace(/\+/g,"-").replace(/\//g,"_").replace(/=+$/,"");
const reply=(status:number,data:unknown)=>Response.json(data,{status,headers:{"Cache-Control":"no-store"}});
const validEmail=(s:unknown)=>typeof s==="string"&&s.length<=254&&/^[^\s@<>\r\n,;]+@[^\s@<>\r\n,;]+\.[^\s@<>\r\n,;]+$/.test(s);
const digest=async (s:string)=>new Uint8Array(await crypto.subtle.digest("SHA-256",enc.encode(s)));
async function authorized(req:Request){
 const key=env("VD_MAIL_RELAY_SECRET"),provided=req.headers.get("x-vd-relay-secret")||"";
 if(key.length<32||!provided||provided.length>512)return false;
 const a=await digest(key),b=await digest(provided);let diff=0;for(let i=0;i<a.length;i++)diff|=a[i]^b[i];return diff===0;
}
async function cryptoKey(){
 const raw=unb64(env("EMAIL_CONNECTION_KEY"));if(raw.length!==32)throw Error("Mailbox authorization is not configured.");
 return crypto.subtle.importKey("raw",raw,"AES-GCM",false,["encrypt","decrypt"]);
}
const aad=()=>enc.encode(PROJECT+":"+PROVIDER);
async function unseal(value:string){
 const [iv,data]=value.split(".");const plain=await crypto.subtle.decrypt({name:"AES-GCM",iv:unb64(iv),additionalData:aad()},await cryptoKey(),unb64(data));return JSON.parse(dec.decode(plain));
}
async function seal(value:unknown){
 const iv=crypto.getRandomValues(new Uint8Array(12));const cipher=await crypto.subtle.encrypt({name:"AES-GCM",iv,additionalData:aad()},await cryptoKey(),enc.encode(JSON.stringify(value)));return b64(iv)+"."+b64(new Uint8Array(cipher));
}
const allowedScopes=new Set(["openid","email","https://www.googleapis.com/auth/userinfo.email","https://www.googleapis.com/auth/gmail.send"]);
function scopeOK(value:unknown){const a=String(value||"").toLowerCase().split(/\s+/).filter(Boolean);return a.includes("https://www.googleapis.com/auth/gmail.send")&&a.every(s=>allowedScopes.has(s))}
async function activeConnection(db:any){
 if(!/^[a-f0-9-]{36}$/i.test(PROJECT))throw Error("Business profile mapping not configured.");
 const {data:p,error:pe}=await db.from("portal_website_projects").select("id,user_id,details").eq("id",PROJECT).maybeSingle();
 if(pe||!p||p.details?.__archived)throw Error("Business profile unavailable.");
 const {data:c,error:ce}=await db.from("portal_email_connections").select("email,connected_at,encrypted_credentials,acceptance_id").eq("project_id",PROJECT).eq("provider",PROVIDER).maybeSingle();
 if(ce||!c||String(c.email).toLowerCase()!==SENDER||!c.acceptance_id)throw Error("Reservations mailbox not authorized.");
 const {data:a,error:ae}=await db.from("portal_integration_acceptances").select("id").eq("id",c.acceptance_id).eq("project_id",PROJECT).eq("user_id",p.user_id).eq("provider",PROVIDER).not("connected_at","is",null).is("disconnected_at",null).maybeSingle();
 if(ae||!a)throw Error("Mailbox consent is no longer active.");
 return c;
}
async function token(db:any){
 let row=await activeConnection(db),saved=await unseal(row.encrypted_credentials);
 if(!scopeOK(saved.scope))throw Error("Sending permission missing.");
 if(!saved.access_token||!Number.isFinite(saved.expires_at)||saved.expires_at<=Date.now()+60000){
  if(!saved.refresh_token||!env("EMAIL_GOOGLE_CLIENT_ID")||!env("EMAIL_GOOGLE_CLIENT_SECRET"))throw Error("Google reauthorization required.");
  const form=new URLSearchParams({client_id:env("EMAIL_GOOGLE_CLIENT_ID"),client_secret:env("EMAIL_GOOGLE_CLIENT_SECRET"),refresh_token:saved.refresh_token,grant_type:"refresh_token"});
  const response=await fetch("https://oauth2.googleapis.com/token",{method:"POST",body:form,redirect:"error",signal:AbortSignal.timeout(10000)});
  if(!response.ok)throw Error("Google authorization could not be renewed.");
  const fresh=await response.json(),scope=fresh.scope||saved.scope,expiry=Number(fresh.expires_in);
  if(!fresh.access_token||!scopeOK(scope)||!Number.isFinite(expiry)||expiry<=60||expiry>86400)throw Error("Google authorization response invalid.");
  saved={...saved,access_token:fresh.access_token,refresh_token:fresh.refresh_token||saved.refresh_token,scope,expires_at:Date.now()+expiry*1000};
  const {data:changed,error}=await db.from("portal_email_connections").update({encrypted_credentials:await seal(saved)}).eq("project_id",PROJECT).eq("provider",PROVIDER).eq("acceptance_id",row.acceptance_id).eq("encrypted_credentials",row.encrypted_credentials).select("project_id").maybeSingle();
  if(error||!changed)throw Error("Mailbox authorization changed while refreshing.");
 }
 const info=await fetch("https://openidconnect.googleapis.com/v1/userinfo",{headers:{Authorization:"Bearer "+saved.access_token},redirect:"error",signal:AbortSignal.timeout(10000)});
 if(!info.ok)throw Error("Google identity could not be verified.");
 const profile=await info.json();if(profile.email_verified!==true||String(profile.email).toLowerCase()!==SENDER)throw Error("Google identity does not match reservations mailbox.");
 // Check revocation/connection again after the provider call.
 const current=await activeConnection(db);if(current.acceptance_id!==row.acceptance_id)throw Error("Authorization changed.");
 return saved.access_token;
}
function mime(b:any){
 const boundary="vd_"+crypto.randomUUID().replace(/-/g,"");
 const encoded=(value:string)=>b64(enc.encode(value)).match(/.{1,76}/g)?.join("\r\n")||"";
 const subject=Array.from(b.subject as string).reduce((groups:string[],ch:string)=>{if(!groups.length||enc.encode(groups.at(-1)!+ch).length>36)groups.push(ch);else groups[groups.length-1]+=ch;return groups},[]).map(x=>"=?UTF-8?B?"+b64(enc.encode(x))+"?=").join("\r\n ");
 return ["From: Vacation Destinations <"+SENDER+">","To: "+b.to,"Reply-To: "+SENDER,"Subject: "+subject,"Message-ID: <vd-"+b.job_id+"@vacationdestinationsfl.com>","MIME-Version: 1.0",'Content-Type: multipart/alternative; boundary="'+boundary+'"',"","--"+boundary,"Content-Type: text/plain; charset=UTF-8","Content-Transfer-Encoding: base64","",encoded(b.text),"--"+boundary,"Content-Type: text/html; charset=UTF-8","Content-Transfer-Encoding: base64","",encoded(b.html),"--"+boundary+"--",""].join("\r\n");
}
Deno.serve(async req=>{
 if(req.method!=="POST")return reply(405,{ok:false,error:"Method not allowed"});
 if(!await authorized(req))return reply(401,{ok:false,error:"Unauthorized"});
 try{
  const raw=await req.text();if(enc.encode(raw).length>180000)return reply(413,{ok:false,error:"Payload too large"});
  const b=JSON.parse(raw);
  const db=createClient(env("SUPABASE_URL"),env("SUPABASE_SERVICE_ROLE_KEY"),{auth:{persistSession:false,autoRefreshToken:false}});
  if(b.action==="health"){await token(db);return reply(200,{ok:true,mailbox:SENDER})}
  if(b.action!=="send"||!/^([a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})$/i.test(b.job_id)||!validEmail(b.to)||typeof b.subject!=="string"||!b.subject.trim()||b.subject.length>250||/[\r\n]/.test(b.subject)||typeof b.text!=="string"||!b.text.trim()||b.text.length>30000||typeof b.html!=="string"||b.html.length>100000)return reply(400,{ok:false,error:"Invalid mail job"});
  const payload_hash=Array.from(await digest(JSON.stringify([b.to,b.subject,b.text,b.html])),n=>n.toString(16).padStart(2,"0")).join("");
  const {data:prior,error:priorError}=await db.from("vd_mail_relay_receipts").select("status,payload_hash,provider_id").eq("job_id",b.job_id).maybeSingle();
  if(priorError)throw Error("Receipt store unavailable.");
  if(prior){if(prior.payload_hash===payload_hash&&prior.status==="sent"&&prior.provider_id)return reply(200,{ok:true,provider_id:prior.provider_id});return reply(409,{ok:false,error:"Previous send must be reconciled"});}
  const access=await token(db);
  const {error:claim}=await db.from("vd_mail_relay_receipts").insert({job_id:b.job_id,status:"sending",payload_hash});
  if(claim)return reply(409,{ok:false,error:"Job already claimed"});
  try{
   const response=await fetch("https://gmail.googleapis.com/gmail/v1/users/me/messages/send",{method:"POST",headers:{Authorization:"Bearer "+access,"Content-Type":"application/json"},body:JSON.stringify({raw:base64url(mime(b))}),redirect:"error",signal:AbortSignal.timeout(15000)});
   if(!response.ok)throw Error("Google did not confirm send.");
   const result=await response.json();if(typeof result.id!=="string"||!result.id)throw Error("Gmail returned no message ID.");
   const {error:finish}=await db.from("vd_mail_relay_receipts").update({status:"sent",provider_id:result.id}).eq("job_id",b.job_id).eq("status","sending");
   if(finish)throw Error("Receipt could not be saved.");
   return reply(200,{ok:true,provider_id:result.id});
  }catch{await db.from("vd_mail_relay_receipts").update({status:"failed"}).eq("job_id",b.job_id).eq("status","sending");return reply(502,{ok:false,error:"Delivery requires reconciliation"});}
 }catch{return reply(503,{ok:false,error:"Reservations mailbox is not ready; reconnect or verify configuration."})}
});
