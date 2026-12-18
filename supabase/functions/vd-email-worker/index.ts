// Deploy only after configuring the dedicated project, verified sender and worker secret.
// Platform JWT verification OFF. The dedicated high-entropy worker secret is required on each request.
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
    const apiKey = required("VD_RESEND_API_KEY"), from = required("VD_FROM_EMAIL"), replyTo = required("VD_REPLY_TO");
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
        const base = (Deno.env.get("VD_BRAND_BASE_URL") || "https://merci-chi.github.io/admin.vacationdestinations/").replace(/\/?$/, "/");
        if (!base.startsWith("https://")) throw new Error("Invalid branding URL");
        const html = '<div style="font-family:Nunito Sans,Arial,sans-serif;background:#f3f5ef;padding:20px;color:#073844"><table role="presentation" cellspacing="0" cellpadding="0" width="100%" style="max-width:600px;margin:auto;background:#ffffff;border:1px solid #dce5da;border-radius:12px;overflow:hidden"><tr><td align="center" style="padding:22px;border-bottom:1px solid #e6ece4"><img width="49" height="49" style="vertical-align:middle;object-fit:contain;margin-right:16px" src="'+esc(base+'images/brand-logo.png')+'" alt=""><img width="166" style="vertical-align:middle;max-width:70%" src="'+esc(base+'images/heading-wordmark.png')+'" alt="Vacation Destinations"></td></tr><tr><td style="padding:28px 30px;font-size:15px;line-height:1.55"><h2 style="margin:0 0 14px;font-size:21px;color:#006058;font-weight:900;line-height:1.3">'+esc(job.subject)+'</h2>'+esc(job.body).replace(/\r?\n/g,'<br>')+'</td></tr><tr><td align="center" style="padding:19px;font-size:13px;line-height:1.5;background:#fdf6e8;color:#617b81">Vacation Destinations · (863) 345-0578<br>Reservations@vacationdestinationsfl.com</td></tr></table></div>';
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
