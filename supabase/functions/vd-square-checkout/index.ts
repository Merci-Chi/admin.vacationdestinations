import { createClient } from "npm:@supabase/supabase-js@2.89.0";
import {statesFor,cleanSpace,formatWords,formatNotes,validName,emailValue,validEmail,integer,formatPhone,validPhone,postalValue,validPostal,validDate,ageFromDob,digitsOnly} from "./guest-format.js";

const URL0=Deno.env.get("SUPABASE_URL")||"", SERVICE=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")||"";
const env=(name:string)=>Deno.env.get("VACATION_DESTINATIONS_FL_"+name)||"";
const TOKEN=env("SQUARE_ACCESS_TOKEN"), LOCATION=env("SQUARE_LOCATION_ID"), MERCHANT=env("SQUARE_MERCHANT_ID");
const ENV=env("SQUARE_ENVIRONMENT")||"production";
const API=ENV==="sandbox"?"https://connect.squareupsandbox.com":"https://connect.squareup.com";
const WEBSITE="https://vacationdestinationfl.com", ADMIN="https://admin.vacationdestinationfl.com";
const ORIGINS=new Set([WEBSITE,"https://www.vacationdestinationfl.com",ADMIN]);
const encoder=new TextEncoder();
const uuid=(v:unknown)=>typeof v==="string"&&/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(v);
class Failure extends Error {status:number;constructor(status:number,message:string){super(message);this.status=status}}
const fail=(status:number,message:string):never=>{throw new Failure(status,message)};
function reply(status:number, data:unknown,origin:string){
 const headers:Record<string,string>={"Content-Type":"application/json","Cache-Control":"no-store",Vary:"Origin"};
 if(ORIGINS.has(origin))Object.assign(headers,{"Access-Control-Allow-Origin":origin,"Access-Control-Allow-Methods":"POST, OPTIONS","Access-Control-Allow-Headers":"content-type, authorization, apikey, x-client-info"});
 return new Response(status===204?null:JSON.stringify(data),{status,headers});
}
const db=()=>createClient(URL0,SERVICE,{auth:{persistSession:false,autoRefreshToken:false}});
let checkoutKeyPromise:Promise<CryptoKey>|null=null;
async function checkoutHashKey(){
 if(!checkoutKeyPromise)checkoutKeyPromise=(async()=>{
  const {data,error}=await db().rpc("vd_get_square_checkout_salt");
  if(error||typeof data!=="string"||!/^[0-9a-f]{64}$/.test(data))fail(503,"Checkout security configuration is temporarily unavailable.");
  return crypto.subtle.importKey("raw",encoder.encode(data),{name:"HMAC",hash:"SHA-256"},false,["sign"]);
 })();
 try{return await checkoutKeyPromise}catch(e){checkoutKeyPromise=null;throw e}
}
async function hash(value:string){
 const key=await checkoutHashKey();
 const raw=await crypto.subtle.sign("HMAC",key,encoder.encode(value));
 return Array.from(new Uint8Array(raw)).map(x=>x.toString(16).padStart(2,"0")).join("");
}
async function square(path:string,method="GET",body?:unknown){
 if(!TOKEN||!LOCATION||!MERCHANT||!["production","sandbox"].includes(ENV))fail(503,"Square is not configured. Please contact reservations.");
 let r:Response;
 try{r=await fetch(API+path,{method,headers:{"Authorization":"Bearer "+TOKEN,"Square-Version":"2026-11-18","Content-Type":"application/json"},...(body?{body:JSON.stringify(body)}:{}),signal:AbortSignal.timeout(12000)})}catch{fail(503,"Square could not be reached. Check payment status before retrying.")}
 const result=await r!.json().catch(()=>({}));
 if(!r!.ok){if(r!.status===404)throw new Failure(404,"Square record could not be found.");fail(503,"Square could not confirm this operation. Please check payment status or contact reservations.")}
 return result;
}
async function checkLocation(client:any){
 try{
  const {location}=await square("/v2/locations/"+encodeURIComponent(LOCATION));
  if(location?.id!==LOCATION||location.merchant_id!==MERCHANT||location.currency!=="USD"||location.status!=="ACTIVE")fail(503,"Square merchant or location does not match the configured US payment account.");
  // A successful location read alone does not prove checkout permissions.
  await client.from("vd_integration_status").upsert({provider:"square",status:"connected",checked_at:new Date().toISOString()});
 }catch(e){
  await client.from("vd_integration_status").upsert({provider:"square",status:TOKEN&&LOCATION&&MERCHANT?"needs_attention":"not_connected",checked_at:new Date().toISOString()});
  throw e;
 }
}
function text(v:unknown,max:number,required=false):string|null{
 if(v==null||v===""){if(required)fail(422,"Complete the required guest information.");return null}
 if(typeof v!=="string"||v.trim().length>max||required&&!v.trim())fail(422,"Review the guest information.");
 return (v as string).trim()||null;
}
function guest(b:any){
 const adults=integer(b.adults,1,6),children=integer(b.children,0,6),ad=b.travelers?.adults,ch=b.travelers?.children;
 if(adults===null||children===null||!Array.isArray(ad)||ad.length!==adults||!Array.isArray(ch)||ch.length!==children||b.terms_accepted!==true)fail(422,"Review traveler information and accept the package terms.");
 const country=text(b.country,80,true)!;
 if(!["United States","Canada","Other"].includes(country))fail(422,"Select a valid country or region.");
 const stateRaw=text(b.state,80,true)!;
 const states=statesFor(country);
 const state=states.length?states.find(s=>s.toLowerCase()===stateRaw.toLowerCase()):formatWords(stateRaw);
 if(!state)fail(422,"Choose a valid state or province.");
 const name=(v:unknown,max:number,required=true)=>{const n=text(v,max,required);if(n!==null&&!validName(n))fail(422,"Use letters, spaces, apostrophes or hyphens for guest names.");return n===null?null:formatWords(n)};
 const date=(v:unknown)=>{if(v==null||v==="")return null;if(!validDate(v))fail(422,"Review the travel dates.");return v as string};
 const travelers={
  adults:ad.map((a:any)=>{const dob=date(a?.date_of_birth),age=ageFromDob(dob);if(!dob||age===null||age<18||age>120)fail(422,"Adult travelers must be ages 18 to 120.");return {name:name(a?.name,160),date_of_birth:dob,age}}),
  children:ch.map((a:any)=>{const age=integer(a?.age,0,17);if(age===null)fail(422,"Child traveler ages must be whole numbers from 0 to 17.");return {name:name(a?.name,160,false),age}})
 };
 const email=emailValue(text(b.email,150,true));
 const phoneRaw=text(b.phone,32,true)!;
 if(!validPhone(phoneRaw,country))fail(422,"Enter a complete phone number with up to 15 digits, including the country code.");
 const phone=formatPhone(phoneRaw,country,true);
 if(!validEmail(email)||!validPhone(phone,country))fail(422,"Enter a valid email and phone number.");
 const postalRaw=text(b.postal_code,20,true)!;
 const postal=postalValue(postalRaw,country);
 if(country==="United States"&&!/^\d{5}(?:-?\d{4})?$/.test(postalRaw)||country==="Canada"&&!/^[A-Za-z]\d[A-Za-z] ?\d[A-Za-z]\d$/.test(postalRaw)||country==="Other"&&!/^[A-Za-z0-9][A-Za-z0-9 -]{0,19}$/.test(postalRaw)||!validPostal(postal,country))fail(422,"Enter a valid ZIP or postal code.");
 const flexible=b.dates_undecided===true;
 const ci=flexible?null:date(b.check_in),co=flexible?null:date(b.check_out);
 let n=flexible||b.total_nights==null||b.total_nights===""?null:integer(b.total_nights,1,365);
 if(!flexible&&b.total_nights!=null&&b.total_nights!==""&&n===null)fail(422,"Enter a whole number of nights from 1 to 365.");
 if(ci&&co){const nights=(Date.parse(co+"T00:00:00Z")-Date.parse(ci+"T00:00:00Z"))/86400000;if(nights<1||nights>365)fail(422,"Check-out must be after check-in, within 365 nights.");n=nights}
 const card=text(b.major_credit_card,25);if(card&&!["yes","no","prefer_not_to_say"].includes(card))fail(422,"Review guest information.");
 const apartment=text(b.apartment,100),notes=text(b.notes,500);
 return {first_name:name(b.first_name,80),last_name:name(b.last_name,80),email,phone,adults,children,country,street_address:formatWords(text(b.street_address,160,true)),apartment:apartment?cleanSpace(apartment).toUpperCase():null,city:formatWords(text(b.city,80,true)),state,postal_code:postal,check_in:ci,check_out:co,total_nights:n,dates_undecided:flexible,travelers,marital_status:text(b.marital_status,50),annual_income:text(b.annual_income,80),major_credit_card:card,preferred_dates:flexible?"Undecided":[ci,co].filter(Boolean).join(" to ")||"Undecided",notes:notes?formatNotes(notes):null};
}
async function readOrder(client:any,id:string){
 const {data,error}=await client.from("vd_square_orders").select("*").eq("id",id).maybeSingle();
 if(error)fail(503,"Unable to check the order.");if(!data)fail(404,"Order not found.");return data;
}
async function attempt(client:any,orderId:string){
 const {data,error}=await client.from("vd_square_checkout_attempts").select("*").eq("order_id",orderId).in("status",["creating","open"]).maybeSingle();
 if(error)fail(503,"Unable to check the previous checkout.");return data;
}
async function saveAttempt(client:any,id:string,patch:object){
 const {data,error}=await client.from("vd_square_checkout_attempts").update(patch).eq("id",id).select("*").single();
 if(error||!data)fail(503,"Could not save checkout status. Check the order before retrying.");return data;
}
function result(o:any,extra:object={}){
 return {ok:true,order_id:o.id,status:o.status,amount_cents:o.amount_cents,environment:o.environment,package_slugs:o.package_slugs,...extra};
}
function paymentURL(value:unknown){
 try{const u=new URL(String(value));if(u.protocol==="https:"&&!u.username&&!u.password&&["square.link","square.site","squareup.com","squareupsandbox.com"].some(h=>u.hostname===h||u.hostname.endsWith("."+h)))return u.href}catch{}
 fail(503,"Square returned an invalid payment link.");
}
async function applyPayment(client:any,o:any,a:any,p:any){
 if(p.status!=="COMPLETED"||p.order_id!==a.square_order_id||p.location_id!==LOCATION||p.amount_money?.currency!=="USD"||p.amount_money?.amount!==o.amount_cents||p.total_money?.currency!=="USD"||p.total_money?.amount!==o.amount_cents)fail(409,"Payment amount or status requires verification. Do not pay again.");
 const {error}=await client.rpc("vd_apply_square_payment",{p_attempt:a.id,p_payment:p.id,p_square_order:a.square_order_id,p_cents:o.amount_cents,p_environment:o.environment});
 if(error)fail(409,"Payment received but reconciliation needs attention. Do not pay again.");
 return readOrder(client,o.id);
}
async function inspect(client:any,o:any,a:any){
 if(!a?.square_order_id)return {order:o,state:"UNKNOWN",clear:false};
 if(o.environment!==ENV)fail(409,"This order belongs to a different Square environment.");
 const {order:s}=await square("/v2/orders/"+encodeURIComponent(a.square_order_id));
 if(s?.id!==a.square_order_id||s.location_id!==LOCATION||s.total_money?.currency!=="USD"||s.total_money?.amount!==o.amount_cents)fail(409,"Square order or amount could not be verified.");
 const tenders=Array.isArray(s.tenders)?s.tenders:[];
 for(const t of tenders){
  const pid=t.payment_id||t.id;
  if(!pid)fail(409,"A payment may be processing. Check status again.");
  const {payment:p}=await square("/v2/payments/"+encodeURIComponent(pid));
  if(p?.status==="COMPLETED")return {order:await applyPayment(client,o,a,p),state:s.state,clear:false};
  if(!["CANCELED","FAILED"].includes(p?.status))fail(409,"A payment may be processing. Wait for confirmation before retrying.");
 }
 if(s.state==="COMPLETED")fail(409,"Square reports a completed order. Check payment status before retrying.");
 return {order:o,state:s.state,clear:s.state==="CANCELED"&&tenders.every((t:any)=>!!(t.payment_id||t.id))};
}
async function createLink(client:any,o:any,a:any){
 // The attempt UUID is Square's idempotency key. Ambiguous network failures
 // recover the same attempt before any replacement is allowed.
 const payload={idempotency_key:a.id,order:{location_id:LOCATION,reference_id:o.id,line_items:o.line_items.map((p:any)=>({name:String(p.name).slice(0,255),quantity:"1",base_price_money:{amount:p.amount_cents,currency:"USD"}}))},checkout_options:{redirect_url:WEBSITE+"/payment-return.html?order="+encodeURIComponent(o.id),allow_tipping:false,ask_for_shipping_address:false}};
 const {payment_link:l,related_resources:rr}=await square("/v2/online-checkout/payment-links","POST",payload);
 if(!l?.id||!l?.order_id)fail(503,"Square did not return a complete checkout link.");
 const url=paymentURL(l.url||l.long_url);
 // Persist IDs before exposing any URL; failed responses remain recoverable.
 a=await saveAttempt(client,a.id,{status:"open",square_order_id:l.order_id,square_link_id:l.id,payment_url:url});
 const sq=rr?.orders?.find((x:any)=>x.id===l.order_id)|| (await square("/v2/orders/"+encodeURIComponent(l.order_id))).order;
 if(sq?.location_id!==LOCATION||sq.total_money?.currency!=="USD"||sq.total_money?.amount!==o.amount_cents)fail(409,"Square checkout total does not match the order. Do not pay this link.");
 return a;
}
async function closeAttempt(client:any,o:any,a:any){
 if(a.status==="creating")a=await createLink(client,o,a);
 let checked=await inspect(client,o,a);if(checked.order.status==="paid")return checked.order;
 if(!checked.clear){
  // Delete only the known old link, then verify cancellation; never assume a
  // closed browser or an HTTP response means that a payment failed.
  try{await square("/v2/online-checkout/payment-links/"+encodeURIComponent(a.square_link_id),"DELETE")}catch(e){if(!(e instanceof Failure)||e.status!==404)throw e}
  checked=await inspect(client,o,a);
  if(checked.order.status==="paid")return checked.order;
  if(!checked.clear)fail(409,"The previous checkout could not be confirmed canceled. Please check payment status before retrying.");
 }
 await saveAttempt(client,a.id,{status:"cancelled",payment_url:null});
 await client.from("vd_square_orders").update({status:"pending_link",payment_url:null,square_order_id:null,square_payment_link_id:null}).eq("id",o.id).neq("status","paid");
 return readOrder(client,o.id);
}
async function withLease(client:any,id:string,fn:(o:any)=>Promise<any>){
 const lease=crypto.randomUUID(),now=new Date().toISOString(),until=new Date(Date.now()+120000).toISOString();
 const {data,error}=await client.from("vd_square_orders").update({lease_id:lease,lease_until:until}).eq("id",id).or("lease_until.is.null,lease_until.lt."+now).select("*").maybeSingle();
 if(error||!data)fail(409,"Another checkout operation is in progress. Check payment status and try again.");
 try{return await fn(data)}finally{await client.from("vd_square_orders").update({lease_id:null,lease_until:null}).eq("id",id).eq("lease_id",lease)}
}
async function persistLink(client:any,id:string,a:any){
  const {data:updated,error:saveError}=await client.from("vd_square_orders").update({status:"pending_payment",square_order_id:a.square_order_id,square_payment_link_id:a.square_link_id,payment_url:a.payment_url}).eq("id",id).neq("status","paid").select("*").maybeSingle();
  if(saveError)fail(503,"Could not save the checkout link. Retry the same attempt.");
  if(!updated)return result(await readOrder(client,id));
  return result(updated,{payment_url:paymentURL(a.payment_url),attempt_id:a.id});
}
async function renew(client:any,id:string,key:string,cancel=false,reuse=false){
 return withLease(client,id,async(o)=>{
  if(o.status==="paid")return result(o);
  if(o.environment!==ENV)fail(409,"Order environment changed. Contact reservations.");
  let a=await attempt(client,id);
  if(a&&(a.id===key||reuse)&&!cancel){
   // A retry of a lost response is not a new intentional click.
   if(a.status==="creating")a=await createLink(client,o,a);
   const checked=await inspect(client,o,a);if(checked.order.status==="paid")return result(checked.order);
   if(checked.state!=="CANCELED")return persistLink(client,id,a);
   if(!reuse||a.id===key)fail(409,"This attempt is canceled. Start a new checkout.");
   // A confirmed canceled attempt can be replaced with a new key.

  }
  if(a){o=await closeAttempt(client,o,a);if(o.status==="paid")return result(o)}
  if(cancel)return result(o,{status:"pending_link"});
  await checkLocation(client);
  const {error}=await client.rpc("vd_begin_square_attempt",{p_order:id,p_attempt:key});
  if(error)fail(409,"Could not confirm the reservation balance. Check the reservation or contact reservations.");
  const newAttempt=await attempt(client,id);
  if(!newAttempt||newAttempt.id!==key)fail(503,"Could not prepare checkout.");
  a=await createLink(client,o,newAttempt);
  return persistLink(client,id,a);
 });
}
async function status(client:any,o:any){
 if(o.status==="paid")return result(o);
 const a=await attempt(client,o.id);
 if(a?.status==="open"){const checked=await inspect(client,o,a);return result(checked.order,{status:checked.order.status==="paid"?"paid":checked.clear?"pending_link":"pending_payment"})}
 return result(o);
}
async function requireStaff(client:any,req:Request){
 const token=req.headers.get("authorization")?.match(/^Bearer (.+)$/i)?.[1];if(!token)fail(401,"Sign in first.");
 const {data,error}=await client.auth.getUser(token);if(error||!data.user)fail(401,"Sign in again.");
 const part=token!.split(".")[1].replace(/-/g,"+").replace(/_/g,"/"),claims=JSON.parse(atob(part.padEnd(Math.ceil(part.length/4)*4,"=")));
 if(claims.sub!==data.user.id||!["aal1","aal2"].includes(claims.aal))fail(403,"Sign in with your staff account.");
 const {data:s,error:se}=await client.from("vd_staff").select("role,active,setup_required,setup_completed_at").eq("user_id",data.user.id).maybeSingle();
 if(se||!s?.active||s.setup_required||!["owner","manager","agent"].includes(s.role)||s.setup_completed_at&&claims.iat<=Math.floor(Date.parse(s.setup_completed_at)/1000))fail(403,"Active staff access required.");
}
async function webhook(client:any,req:Request,raw:string){
 const sig=req.headers.get("x-square-hmacsha256-signature"),secret=env("SQUARE_WEBHOOK_SIGNATURE_KEY");
 if(!sig||!secret)fail(403,"Webhook signature required.");
 const key=await crypto.subtle.importKey("raw",encoder.encode(secret),{name:"HMAC",hash:"SHA-256"},false,["verify"]);
 let bytes;try{bytes=Uint8Array.from(atob(sig),x=>x.charCodeAt(0))}catch{fail(403,"Invalid signature.")}
 const valid=await crypto.subtle.verify("HMAC",key,bytes!,encoder.encode(URL0.replace(/\/$/,"")+"/functions/v1/vd-square-checkout"+raw));
 if(!valid)fail(403,"Invalid signature.");
 const event=JSON.parse(raw);if(event.merchant_id!==MERCHANT||!["payment.created","payment.updated"].includes(event.type))return {ok:true};
 const payment=event.data?.object?.payment;
 if(!payment?.id||!payment.order_id||payment.status!=="COMPLETED")return {ok:true};
 const {data:a,error}=await client.from("vd_square_checkout_attempts").select("*").eq("square_order_id",payment.order_id).maybeSingle();
 if(error)fail(503,"Unable to reconcile payment.");
 if(!a)return {ok:true}; // Ignore payments unrelated to this website's tracked links.
 const o=await readOrder(client,a.order_id);
 const verified=(await square("/v2/payments/"+encodeURIComponent(payment.id))).payment;
 await applyPayment(client,o,a,verified);return {ok:true};
}
Deno.serve(async(req:Request)=>{
 const origin=req.headers.get("origin")||"";
 try{
  if(req.method==="OPTIONS"){if(ORIGINS.has(origin))return reply(204,null,origin);return reply(403,{ok:false,error:"Open the secure HTTPS website."},origin);}
  if(req.method!=="POST")fail(405,"Method not allowed.");
  if(!URL0||!SERVICE||!["production","sandbox"].includes(ENV))fail(503,"Payment service is not configured.");
  if(!req.headers.get("x-square-hmacsha256-signature")&&!ORIGINS.has(origin))fail(403,"Origin not allowed.");
  const raw=await req.text();if(encoder.encode(raw).length>30000)fail(413,"Request too large.");
  const client=db();
  if(req.headers.has("x-square-hmacsha256-signature"))return reply(200,await webhook(client,req,raw),origin);
  const b=JSON.parse(raw);if(!b||typeof b!=="object"||Array.isArray(b))fail(400,"Invalid request.");
  if(b.action==="admin_connect"||b.action==="admin_create"||b.action==="admin_email_link"||b.action==="admin_status"||b.action==="admin_cancel"){
   if(origin!==ADMIN)fail(403,"Admin access required.");
   await requireStaff(client,req);
   if(b.action==="admin_connect"){await checkLocation(client);return reply(200,{ok:true,status:"connected"},origin)}
   const rid=text(b.reservation_id,150,true)!;
   if(b.action==="admin_create"||b.action==="admin_email_link"){
    if(b.action==="admin_email_link"&&ENV!=="production")fail(409,"Live payment links cannot be emailed in test mode.");
    if(!uuid(b.attempt_key))fail(400,"Invalid checkout attempt.");
    await checkLocation(client);
    const {data:id,error}=await client.rpc("vd_create_admin_square_order",{p_reservation:rid,p_environment:ENV});
    if(error||!id)fail(409,"No payable balance or the reservation has an existing payment that requires review.");
    if(b.action==="admin_email_link"){
     const order=await readOrder(client,id);
     if(order.admin_reservation_id!==rid){
      const {data:requests,error:qe}=await client.from("vd_checkout_requests").select("id").eq("payment_order_id",id);
      if(qe||!requests?.some((q:any)=>String(q.id)===rid))fail(409,"Reservation is not linked to this order.");
      const ids=requests.map((q:any)=>String(q.id));
      const {data:rows,error:re}=await client.from("vd_admin_records").select("record_id,body").eq("kind","reservation").in("record_id",ids);
      if(re||rows?.length!==ids.length)fail(409,"Could not verify every reservation in this checkout.");
      const selected=rows.find((r:any)=>r.record_id===rid)?.body;
      if(!selected?.email||rows.some((r:any)=>r.body?.email!==selected.email))fail(409,"These reservations have different guest email addresses. Review the order separately.");
     }
     const payment=await renew(client,id,b.attempt_key,false,true);
     return reply(200,{...payment,payment_items:order.line_items.map((item:any)=>({name:item.name,amount_cents:item.amount_cents}))},origin);
    }
    return reply(200,await renew(client,id,b.attempt_key),origin);
   }
   const {data:rec,error}=await client.from("vd_admin_records").select("body").eq("kind","reservation").eq("record_id",rid).maybeSingle();
   if(error||!rec)fail(404,"Reservation not found.");
   if(b.action==="admin_cancel"){
    // Resolve the trusted database relationships, not a client-provided order id.
    const ids=new Set<string>();
    const {data:staffOrders,error:staffError}=await client.from("vd_square_orders").select("id").eq("admin_reservation_id",rid);
    if(staffError)fail(503,"Could not verify reservation payment links.");
    for(const linked of staffOrders||[])ids.add(linked.id);
    if(uuid(rid)){
     const {data:webRequest,error:webError}=await client.from("vd_checkout_requests").select("payment_order_id").eq("id",rid).maybeSingle();
     if(webError)fail(503,"Could not verify reservation checkout.");
     if(webRequest?.payment_order_id)ids.add(webRequest.payment_order_id);
    }
    if(!ids.size)return reply(200,{ok:true,status:"no_order"},origin);
    let paid=false;
    for(const id of ids){
     const closed=await renew(client,id,crypto.randomUUID(),true);
     if(closed.status==="paid")paid=true;
     else if(closed.status!=="pending_link")fail(409,"An unpaid checkout is still open. Verify its status before cancelling.");
    }
    return reply(200,{ok:true,status:paid?"paid":"pending_link"},origin);
   }
   let oid=rec.body?.paymentOrderId;
   if(!oid){const {data:o,error:oe}=await client.from("vd_square_orders").select("id").eq("admin_reservation_id",rid).order("created_at",{ascending:false}).limit(1).maybeSingle();if(oe)fail(503,"Could not check reservation payment.");oid=o?.id}
   if(!oid)return reply(200,{ok:true,status:"no_order"},origin);
   return reply(200,await status(client,await readOrder(client,oid)),origin);
  }
  if(origin===ADMIN)fail(403,"Use the staff payment action.");
  if(b.action==="create"||b.action==="start"){
   if(b.website)fail(400,"Invalid request.");
   if(b.action==="start"&&!uuid(b.attempt_key))fail(400,"Invalid checkout attempt.");
   if(!uuid(b.checkout_key)||!Array.isArray(b.package_slugs)||b.package_slugs.length<1||b.package_slugs.length>17||b.package_slugs.some((s:any)=>typeof s!=="string"||!/^[a-z0-9_-]{2,100}$/.test(s))||new Set(b.package_slugs).size!==b.package_slugs.length||!Number.isSafeInteger(b.expected_amount_cents)||b.expected_amount_cents<=0)fail(422,"Review your cart.");
   const g=guest(b);
   await checkLocation(client);
   const slugs=[...b.package_slugs].sort(),key=await hash("checkout:"+b.checkout_key),fingerprint=await hash(JSON.stringify({slugs,amount:b.expected_amount_cents,g})),visitor=await hash("ip:"+((req.headers.get("x-forwarded-for")||"unknown").split(",")[0].trim())+":"+new Date().toISOString().slice(0,10));
   const {data:id,error}=await client.rpc("vd_create_web_square_order",{p_key:key,p_fingerprint:fingerprint,p_visitor:visitor,p_expected:b.expected_amount_cents,p_slugs:slugs,p_guest:g,p_environment:ENV});
   if(error||!id)fail(409,"Could not prepare checkout. Check current package prices or try again shortly.");
   // One click: create the server-priced reservation and immediately open its
   // Square checkout in the same request. A lost response keeps both keys.
   if(b.action==="start")return reply(200,await renew(client,id,b.attempt_key),origin);
   return reply(200,result(await readOrder(client,id)),origin);
  }
  if(!uuid(b.order_id))fail(400,"Order reference required.");
  const o=await readOrder(client,b.order_id);
  if(b.action==="status")return reply(200,await status(client,o),origin);
  if(!uuid(b.checkout_key)||!o.checkout_key_hash||o.checkout_key_hash!==await hash("checkout:"+b.checkout_key))fail(403,"This checkout belongs to a different session.");
  if(b.action==="renew"){if(!uuid(b.attempt_key))fail(400,"Invalid checkout attempt.");return reply(200,await renew(client,o.id,b.attempt_key),origin)}
  if(b.action==="cancel")return reply(200,await renew(client,o.id,crypto.randomUUID(),true),origin);
  fail(400,"Unsupported checkout action.");
 }catch(e){return reply(e instanceof Failure?e.status:500,{ok:false,error:e instanceof Failure?e.message:"Unable to process this payment request. Check payment status before retrying."},origin)}
});