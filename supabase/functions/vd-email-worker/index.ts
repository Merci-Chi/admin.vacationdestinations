// Deploy only after configuring the dedicated project, verified sender and worker secret.
// Set platform JWT verification as appropriate for the scheduler. The additional secret is required.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.89.0";

function required(name: string) {
  const v = Deno.env.get(name);
  if (!v) throw new Error("Missing required configuration: " + name);
  return v;
}
const esc = (v: string) => v.replace(/[&<>"']/g, (c) => ({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c] || c));
Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", {status:405});
  try {
    if (req.headers.get("x-vd-worker-secret") !== required("VD_WORKER_SECRET")) return new Response("Unauthorized", {status:401});
    const db = createClient(required("SUPABASE_URL"), required("SUPABASE_SERVICE_ROLE_KEY"));
    const apiKey = required("RESEND_API_KEY"), from = required("VD_FROM_EMAIL"), replyTo = required("VD_REPLY_TO");
    // Lost worker leases are surfaced for manual inspection, not automatically resent.
    await db.from("vd_email_jobs").update({status:"failed",last_error:"Worker lease expired; verify provider delivery before retry.",lease_until:null}).eq("status","sending").lt("lease_until",new Date().toISOString());
    const {data:jobs,error} = await db.rpc("vd_claim_email_jobs");
    if (error) throw error;
    let sent = 0, failed = 0;
    for (const job of jobs || []) {
      try {
        const {data:reservation,error:lookupError} = await db.from("vd_admin_records").select("body").eq("kind","reservation").eq("record_id",job.reservation_id).maybeSingle();
        if (lookupError) throw lookupError;
        const r = reservation?.body;
        if (!r || r.email!==job.recipient || (["Cancelled","Declined","Expired"].includes(r.status) && !["cancelled","declined","expired"].includes(job.template_id))) {
          await db.from("vd_email_jobs").update({status:"cancelled",lease_until:null}).eq("id",job.id).eq("status","sending");
          continue;
        }
        const html = '<div style="font-family:Arial;background:#f5f6f2;padding:24px;color:#073844"><div style="max-width:580px;margin:auto;background:#fff;border-radius:12px;overflow:hidden"><div style="background:#006058;color:white;padding:20px;font-size:20px;font-weight:bold">Vacation Destinations</div><div style="padding:24px"><h2>'+esc(job.subject)+'</h2><p style="white-space:pre-wrap;line-height:1.6">'+esc(job.body)+'</p></div><div style="padding:16px;background:#fff9ed;color:#073844">Questions? Reservations@vacationdestinationsfl.com · (863) 345-0578</div></div></div>';
        const response = await fetch("https://api.resend.com/emails", {
          method:"POST",
          headers:{Authorization:"Bearer "+apiKey,"Content-Type":"application/json","Idempotency-Key":"vd-"+job.id},
          body:JSON.stringify({from,to:[job.recipient],reply_to:replyTo,subject:job.subject,text:job.body,html})
        });
        if (!response.ok) throw new Error("Email provider HTTP "+response.status);
        const result=await response.json();
        const {error:finish}=await db.from("vd_email_jobs").update({status:"sent",provider_id:result.id,lease_until:null,last_error:null}).eq("id",job.id).eq("status","sending");
        if(finish)throw finish;
        sent++;
      }catch(_error){
        // Avoid unbounded resends where provider acceptance is uncertain.
        await db.from("vd_email_jobs").update({status:"failed",lease_until:null,last_error:"Delivery could not be verified. Inspect provider records before retrying."}).eq("id",job.id).eq("status","sending");
        failed++;
      }
    }
    return Response.json({processed:jobs?.length||0,sent,failed});
  }catch(_error){return Response.json({error:"Worker configuration or processing error"},{status:500});}
});
