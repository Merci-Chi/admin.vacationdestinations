import {createClient} from "npm:@supabase/supabase-js@2.89.0";
const origins=new Set(["https://vacationdestinationfl.com","https://www.vacationdestinationfl.com"]);
Deno.serve(async req=>{
 const origin=req.headers.get("origin")||"";
 const headers={"Access-Control-Allow-Origin":origins.has(origin)?origin:"https://vacationdestinationfl.com","Access-Control-Allow-Headers":"content-type,apikey,authorization","Access-Control-Allow-Methods":"POST, OPTIONS","Vary":"Origin","Cache-Control":"no-store"};
 const respond=(data:unknown,status=200)=>Response.json(data,{status,headers});
 if(req.method==="OPTIONS")return new Response(null,{headers});
 if(req.method!=="POST"||!origins.has(origin))return respond({error:"Invalid request"},403);
 try {
  const raw=await req.text();if(raw.length>4000)return respond({error:"Invalid request"},400);
  const p=JSON.parse(raw);
  if(p.website||typeof p.slot!=="string"||typeof p.name!=="string"||typeof p.email!=="string"||typeof p.phone!=="string"||typeof p.interest!=="string")return respond({error:"Invalid contact details"},400);
  const preference=p.preference??"call";
  const timezone=p.timezone??"America/New_York";
  if(typeof timezone!=="string"||timezone.length>100)return respond({error:"Invalid time zone"},400);
  try{new Intl.DateTimeFormat("en-US",{timeZone:timezone});}catch{return respond({error:"Invalid time zone"},400);}
  if(!["call","text","email"].includes(preference))return respond({error:"Invalid contact details"},400);
  const db=createClient(Deno.env.get("SUPABASE_URL")!,Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,{auth:{persistSession:false}});
  // The database locks the slot; a live Google free/busy check additionally catches newly added conflicts.
  const {data:state,error:stateError}=await db.from("vd_calendar_state").select("connected,generation").eq("id",1).single();
  if(stateError)return respond({error:"Availability could not be verified. Please refresh."},503);
  if(state.connected){
   const {data:slot,error:slotError}=await db.from("vd_call_slots").select("starts_at,ends_at,status").eq("id",p.slot).maybeSingle();
   if(slotError||!slot||slot.status!=="open")return respond({error:"This appointment is no longer available"},409);
   try{
    const r=await fetch("https://glonbvrcudwuzjundrii.supabase.co/functions/v1/vd-calendar-relay",{method:"POST",headers:{"Content-Type":"application/json","x-vd-relay-secret":Deno.env.get("VD_MAIL_RELAY_SECRET")||""},body:JSON.stringify({action:"check",generation:state.generation,start:slot.starts_at,end:slot.ends_at}),signal:AbortSignal.timeout(20000)});
    const j=await r.json();
    if(!r.ok||!j.ok)return respond({error:"Calendar availability could not be verified. Please try again."},503);
    if(j.free!==true)return respond({error:"This appointment is no longer available. Choose another time."},409);
   }catch{return respond({error:"Calendar availability could not be verified. Please try again."},503);}
  }
  if(p.package_id!==undefined&&(typeof p.package_id!=="string"||!/^[a-z0-9_-]{2,100}$/.test(p.package_id)))return respond({error:"Invalid package selection"},400);
  const {data,error}=await db.rpc("vd_book_appointment_in_zone",{p_slot:p.slot,p_name:p.name,p_email:p.email,p_phone:p.phone,p_interest:p.interest,p_preference:preference,p_package_id:p.package_id??null,p_timezone:timezone});
  if(error)return respond({error:/no longer available|already booked|Invalid contact details|Invalid time zone|Invalid package selection|This package is no longer available/.test(error.message)?error.message:"Unable to book this appointment. Please refresh or call Jennifer."},409);
  return respond({ok:true,appointment:data});
 }catch{return respond({error:"Unable to book this appointment. Please try again."},400)}
});
