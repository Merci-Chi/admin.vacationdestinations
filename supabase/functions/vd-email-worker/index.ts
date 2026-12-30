import { createClient } from "npm:@supabase/supabase-js@2.89.0";

const env = (name: string) => Deno.env.get(name) || "";

const relay =
  "https://glonbvrcudwuzjundrii.supabase.co/functions/v1/vd-mail-relay";

const provider = "google-workspace";

const esc = (v: unknown) =>
  String(v ?? "").replace(
    /[&<>"']/g,
    c => ({
      "&": "&amp;",
      "<": "&lt;",
      ">": "&gt;",
      '"': "&quot;",
      "'": "&#39;"
    }[c] || c)
  );

const isSquare = (v: string) => {
  try {
    const u = new URL(v);

    return u.protocol === "https:"
      && !u.username
      && !u.password
      && ["square.link", "square.site", "squareup.com"]
        .some(h =>
          u.hostname === h ||
          u.hostname.endsWith("." + h)
        );
  } catch {
    return false;
  }
};

function renderBody(body: string) {
  return body
    .split(/(https:\/\/[^\s<>"']+)/g)
    .map(part =>
      isSquare(part)
        ? '<a style="color:#006058;font-weight:bold;text-decoration:underline" href="'
          + esc(part) + '">' + esc(part) + '</a>'
        : esc(part)
    )
    .join("")
    .replace(/\r?\n/g, "<br>");
}

function html(job: any) {
  const base = "https://admin.vacationdestinationfl.com/";

  return '<div style="font-family:Arial,sans-serif;background:#f3f5ef;padding:20px;color:#073844"><table role="presentation" cellspacing="0" cellpadding="0" width="100%" style="max-width:600px;margin:auto;background:#fff;border:1px solid #dce5da;border-radius:12px"><tr><td align="center" style="padding:22px;border-bottom:1px solid #e6ece4"><img width="49" height="49" style="vertical-align:middle;margin-right:16px" src="'
    + base
    + 'images/brand-logo.png" alt=""><img width="166" style="vertical-align:middle" src="'
    + base
    + 'images/heading-wordmark.png" alt="Vacation Destinations"></td></tr><tr><td style="padding:28px 30px;font-size:15px;line-height:1.55"><h2 style="color:#006058">'
    + esc(job.subject)
    + '</h2>'
    + renderBody(job.body)
    + '</td></tr><tr><td align="center" style="padding:19px;background:#fdf6e8;color:#617b81">Vacation Destinations · (863) 345-0578<br>Reservations@vacationdestinationsfl.com</td></tr></table></div>';
}

async function callRelay(body: unknown) {
  const response = await fetch(relay, {
    method: "POST",
    redirect: "error",
    headers: {
      "Content-Type": "application/json",
      "x-vd-relay-secret": env("VD_MAIL_RELAY_SECRET")
    },
    body: JSON.stringify(body),
    signal: AbortSignal.timeout(40000)
  });

  const data = await response.json().catch(() => ({}));

  return {
    ok: response.ok && data.ok === true,
    status: response.status,
    data
  };
}

async function update(
  db: any,
  id: string,
  status: string,
  patch: any = {}
) {
  const { error } = await db
    .from("vd_email_jobs")
    .update({
      status,
      lease_until: null,
      ...patch
    })
    .eq("id", id)
    .eq("status", "sending");

  if (error) throw Error("Queue update failed.");
}

async function validPaymentLink(db: any, job: any, reservation: any) {
  const balance = Math.max(0, Number(reservation.price) + Number(reservation.fees || 0) - Number(reservation.paid || 0));
  if (!Number.isFinite(balance)) return false;
  const paymentTemplate = ["payment", "payment-reminder"].includes(job.template_id);
  const confirmation = job.template_id === "confirmation";
  const travelNotice = ["welcome","checkin","reminder-30","reminder-14","checkout","presentation","thanks","review","updated"].includes(job.template_id);
  const links = (
    String(job.body).match(/https:\/\/[^\s<>"']+/g) || []
  ).filter(isSquare);
  // Never send a stale payment request or a link-less unpaid confirmation.
  if (paymentTemplate && balance <= 0 || travelNotice && balance > 0 || confirmation && balance <= 0 && links.length) return false;
  if (!links.length) return !paymentTemplate && !(confirmation && balance > 0);

  const { data: orders, error } = await db
    .from("vd_square_orders")
    .select("id,admin_reservation_id,payment_url")
    .eq("status", "pending_payment")
    .eq("environment", "production")
    .in("payment_url", links);

  if (error) throw Error("Checkout lookup failed.");

  const valid = new Set<string>();

  for (const o of orders || []) {
    if (o.admin_reservation_id === job.reservation_id) {
      valid.add(o.payment_url);
      continue;
    }

    const { data: q, error: qe } = await db
      .from("vd_checkout_requests")
      .select("id")
      .eq("payment_order_id", o.id)
      .eq("id", job.reservation_id)
      .maybeSingle();

    if (qe) throw Error("Reservation checkout lookup failed.");

    if (q) valid.add(o.payment_url);
  }

  return links.every((link: string) => valid.has(link));
}

// Cron uses a short-lived, action-bound signature, never a reusable key in pg_net.
async function signedCronAction(req: Request, secret: string): Promise<string | null> {
  const ts = req.headers.get("x-vd-cron-timestamp") || "";
  const action = req.headers.get("x-vd-cron-action") || "";
  const sig = req.headers.get("x-vd-cron-signature") || "";
  if (secret.length < 32 || !/^\d{10}$/.test(ts) || !["process", "health"].includes(action) || !/^[0-9a-f]{64}$/.test(sig)) return null;
  const age = Math.floor(Date.now() / 1000) - Number(ts);
  if (age < -15 || age > 120) return null;
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey("raw", encoder.encode(secret), {name:"HMAC",hash:"SHA-256"}, false, ["verify"]);
  const bytes = Uint8Array.from(sig.match(/.{2}/g)!, h => parseInt(h, 16));
  return await crypto.subtle.verify("HMAC", key, bytes, encoder.encode("vd-email-worker:" + action + ":" + ts)) ? action : null;
}

Deno.serve(async req => {
  if (req.method !== "POST") {
    return Response.json(
      { error: "Method not allowed" },
      { status: 405 }
    );
  }

  const secret = env("VD_WORKER_SECRET");
  const legacyAuthorized = secret.length >= 32 && req.headers.get("x-vd-worker-secret") === secret;
  const cronAction = legacyAuthorized ? null : await signedCronAction(req, secret);
  if (!legacyAuthorized && !cronAction) {
    return Response.json(
      { error: "Unauthorized" },
      { status: 401 }
    );
  }

  const db = createClient(
    env("SUPABASE_URL"),
    env("SUPABASE_SERVICE_ROLE_KEY"),
    {
      auth: {
        persistSession: false,
        autoRefreshToken: false
      }
    }
  );

  async function health(status: string) {
    await db.from("vd_integration_status").upsert({
      provider,
      status,
      checked_at: new Date().toISOString()
    });
  }

  try {
    if (env("VD_MAIL_RELAY_SECRET").length < 32) {
      await health("not_connected");

      return Response.json(
        {
          ok: false,
          error: "Mailbox relay not configured"
        },
        { status: 503 }
      );
    }

    let verified: {ok:boolean; status?:number; data?:any};

    try {
      verified = await callRelay({ action: "health" });
    } catch {
      verified = { ok: false };
    }

    if (!verified.ok) {
      await health("needs_attention");

      return Response.json(
        {
          ok: false,
          error: "Authorized mailbox could not be verified; messages remain queued",
          reason: verified.status === 401 ? "relay_auth_failed" : verified.status === 404 ? "relay_not_deployed" : verified.status === 503 ? "mailbox_not_ready" : "relay_unavailable"
        },
        { status: 503 }
      );
    }

    await health("connected");

    const input = await req.json().catch(() => null);
    if (!input || (cronAction && input.action !== cronAction)) {
      return Response.json({ok:false,error:"Invalid signed request"}, {status:400});
    }

    if (input.action === "health") {
      return Response.json({
        ok: true,
        status: "connected"
      });
    }

    const { error: expired } = await db
      .from("vd_email_jobs")
      .update({
        status: "failed",
        last_error:
          "Delivery outcome unknown after worker interruption. Check the mailbox before retrying.",
        lease_until: null
      })
      .eq("status", "sending")
      .lt("lease_until", new Date().toISOString());

    if (expired) throw expired;

    const { data: jobs, error } =
      await db.rpc("vd_claim_email_jobs");

    if (error) throw error;

    let sent = 0;
    let failed = 0;
    let cancelled = 0;

    for (const job of jobs || []) {
      try {
        const isCall = ["call-confirmation","call-reminder","call-cancelled","call-manual"].includes(job.template_id);
        if (isCall) {
          const {data: slot,error: se}=await db.from("vd_call_slots").select("status,starts_at,inquiry_id").eq("inquiry_id",job.reservation_id).maybeSingle();
          if(se) throw se;
          const {data: inquiry,error: ie}=await db.from("vd_inquiries").select("email").eq("id",job.reservation_id).maybeSingle();
          if(ie) throw ie;
          const valid = slot && inquiry?.email===job.recipient && (job.template_id==="call-manual" || (job.template_id==="call-cancelled" ? slot.status==="cancelled" : slot.status==="booked" && Date.parse(slot.starts_at)>Date.now()));
          if(!valid){await update(db,job.id,"cancelled");cancelled++;continue;}
        } else {
        const { data: reservation, error: lookup } =
          await db
            .from("vd_admin_records")
            .select("body")
            .eq("kind", "reservation")
            .eq("record_id", job.reservation_id)
            .maybeSingle();

        if (lookup) throw lookup;

        const r = reservation?.body;

        if (
          !r ||
          r.archived === true ||
          r.email !== job.recipient ||
          (
            ["Cancelled", "Declined", "Expired"]
              .includes(r.status) &&
            !["cancelled", "declined", "expired"]
              .includes(job.template_id)
          )
        ) {
          await update(db, job.id, "cancelled");
          cancelled++;
          continue;
        }

        if (!await validPaymentLink(db, job, r)) {
          await update(db, job.id, "cancelled", {
            last_error:
              "Payment or reservation status changed, or the required link is missing. Review and compose a new message if needed."
          });

          cancelled++;
          continue;
        }

        }
        const answer = await callRelay({
          action: "send",
          job_id: job.id,
          to: job.recipient,
          subject: job.subject,
          text: job.body,
          html: html(job)
        });

        if (
          !answer.ok ||
          typeof answer.data.provider_id !== "string" ||
          !answer.data.provider_id
        ) {
          throw Error("Gmail delivery not confirmed");
        }

        await update(db, job.id, "sent", {
          provider_id: answer.data.provider_id,
          last_error: null
        });

        sent++;
      } catch {
        await update(db, job.id, "failed", {
          last_error:
            "Gmail did not confirm delivery. Check the mailbox before retrying to avoid duplicate messages."
        });

        failed++;
      }
    }

    return Response.json({
      ok: true,
      processed: jobs?.length || 0,
      sent,
      failed,
      cancelled
    });
  } catch {
    return Response.json(
      {
        ok: false,
        error: "Worker processing failed"
      },
      { status: 500 }
    );
  }
});