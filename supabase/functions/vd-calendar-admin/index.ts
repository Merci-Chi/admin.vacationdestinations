import {createClient} from "npm:@supabase/supabase-js@2.89.0";
const env=(k:string)=>Deno.env.get(k)||"";
const url="https://glonbvrcudwuzjundrii.supabase.co/functions/v1/vd-calendar-relay";
const origin="https://admin.vacationdestinationfl.com";
const headers={"Access-Control-Allow-Origin":origin,"Access-Control-Allow-Headers":"authorization,apikey,content-type,x-client-info","Access-Control-Allow-Methods":"POST, OPTIONS","Cache-Control":"no-store","Vary":"Origin"};
const json=(v:unknown,status=200)=>Response.json(v,{status,headers});
async function relay(action:string){const r=await fetch(url,{method:"POST",headers:{"Content-Type":"application/json","x-vd-relay-secret":env("VD_MAIL_RELAY_SECRET")},body:JSON.stringify({action}),signal:AbortSignal.timeout(22000)});const j=await r.json();if(!r.ok||!j.ok)throw Error("Google Calendar service unavailable. Check the connection and Google OAuth settings.");return j;}
Deno.serve(async req=>{
 if(req.method==="OPTIONS")return new Response(null,{headers});
 if(req.method!=="POST"||req.headers.get("origin")!==origin)return json({error:"Invalid request"},403);
 const token=(req.headers.get("authorization")||"").replace(/^Bearer /i,"");
 if(!token)return json({error:"Sign in first"},401);
 const client=createClient(env("SUPABASE_URL"),env("SUPABASE_ANON_KEY"),{auth:{persistSession:false},global:{headers:{Authorization:"Bearer "+token}}});
 try{
  const {data:u,error:e}=await client.auth.getUser(token);if(e||!u.user)return json({error:"Sign in first"},401);
  const claims=JSON.parse(atob(token.split(".")[1].replace(/-/g,"+").replace(/_/g,"/")));
  const {data:role,error:re}=await client.rpc("vd_staff_role");
  if(re||!["aal1","aal2"].includes(claims.aal)||!["owner","manager"].includes(role))return json({error:"Owner or manager access required"},403);
  const {action}=await req.json();if(!["connect","sync","disconnect"].includes(action))return json({error:"Invalid action"},400);
  if(action==="connect"){const result=await relay("start");return json({ok:true,url:result.url});}
  const db=createClient(env("SUPABASE_URL"),env("SUPABASE_SERVICE_ROLE_KEY"),{auth:{persistSession:false}});
  const stamp=new Date().toISOString(),result=await relay(action);
  const {error}=await db.rpc("vd_apply_google_calendar_snapshot",{p_connected:result.connected===true,p_account:result.email||null,p_generation:result.generation||null,p_busy:result.busy||[],p_snapshot_at:stamp});if(error)throw error;
  return json({ok:true,connected:result.connected===true});
 }catch{return json({error:"Calendar service unavailable. Check Google OAuth configuration or try again."},502);}
});
