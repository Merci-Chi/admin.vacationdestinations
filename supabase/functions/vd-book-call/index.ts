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
  const db=createClient(Deno.env.get("SUPABASE_URL")!,Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,{auth:{persistSession:false}});
  const {data,error}=await db.rpc("vd_book_call",{p_slot:p.slot,p_name:p.name,p_email:p.email,p_phone:p.phone,p_interest:p.interest});
  if(error)return respond({error:/no longer available|already booked|Invalid contact details/.test(error.message)?error.message:"Unable to book this appointment. Please refresh or call Jennifer."},409);
  return respond({ok:true,appointment:data});
 }catch{return respond({error:"Unable to book this appointment. Please try again."},400)}
});
