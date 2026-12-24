import { createClient } from "npm:@supabase/supabase-js@2.95.0";

const env = (k: string) => Deno.env.get(k) || "";

const SENDER = "reservations@vacationdestinationsfl.com";

const enc = new TextEncoder();

const b64 = (data: Uint8Array) => {
  let s = "";

  for (let i = 0; i < data.length; i += 8192) {
    s += String.fromCharCode(
      ...data.subarray(i, i + 8192)
    );
  }

  return btoa(s);
};

const base64url = (s: string) =>
  b64(enc.encode(s))
    .replace(/\+/g, "-")
    .replace(/\//g, "_")
    .replace(/=+$/, "");

const reply = (status: number, data: unknown) =>
  Response.json(data, {
    status,
    headers: { "Cache-Control": "no-store" }
  });

const validEmail = (s: unknown) =>
  typeof s === "string" &&
  s.length <= 254 &&
  /^[^\s@<>\r\n,;]+@[^\s@<>\r\n,;]+\.[^\s@<>\r\n,;]+$/.test(s);

const digest = async (s: string) =>
  new Uint8Array(
    await crypto.subtle.digest("SHA-256", enc.encode(s))
  );

async function authorized(req: Request) {
  const key = env("VD_MAIL_RELAY_SECRET");
  const provided = req.headers.get("x-vd-relay-secret") || "";

  if (
    key.length < 32 ||
    !provided ||
    provided.length > 512
  ) return false;

  const a = await digest(key);
  const b = await digest(provided);

  let diff = 0;

  for (let i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }

  return diff === 0;
}

// Fresh, sender-specific Google authorization stored only in Client Sites function secrets.
type HealthReason = "google_credentials_missing" | "google_refresh_failed" |
  "google_scope_invalid" | "google_identity_failed" | "google_mailbox_mismatch";
class RelayHealthError extends Error {
  readonly reason: HealthReason;
  constructor(reason: HealthReason) { super(reason); this.reason = reason; }
}
const allowedScopes = new Set([
  "openid",
  "email",
  "https://www.googleapis.com/auth/userinfo.email",
  "https://www.googleapis.com/auth/gmail.send"
]);
function scopeOK(value: unknown) {
  const scopes = String(value || "").split(/\s+/).filter(Boolean);
  return scopes.includes("https://www.googleapis.com/auth/gmail.send")
    && scopes.every(s => allowedScopes.has(s));
}
async function token() {
  const clientId = env("VD_GOOGLE_CLIENT_ID");
  const clientSecret = env("VD_GOOGLE_CLIENT_SECRET");
  const refreshToken = env("VD_GOOGLE_REFRESH_TOKEN");
  if (!clientId.trim() || !clientSecret.trim() || !refreshToken.trim()) {
    throw new RelayHealthError("google_credentials_missing");
  }
  let fresh: any;
  try {
    const response = await fetch("https://oauth2.googleapis.com/token", {
      method: "POST",
      body: new URLSearchParams({
        client_id: clientId,
        client_secret: clientSecret,
        refresh_token: refreshToken,
        grant_type: "refresh_token"
      }),
      redirect: "error",
      signal: AbortSignal.timeout(10000)
    });
    if (!response.ok) throw Error("Refresh failed");
    fresh = await response.json();
    if (typeof fresh.access_token !== "string" || !fresh.access_token ||
        String(fresh.token_type || "").toLowerCase() !== "bearer" ||
        !Number.isFinite(Number(fresh.expires_in)) || Number(fresh.expires_in) <= 60) {
      throw Error("Invalid token");
    }
  } catch {
    // Never log or return Google's response body, which can contain credentials.
    throw new RelayHealthError("google_refresh_failed");
  }
  if (!scopeOK(fresh.scope)) throw new RelayHealthError("google_scope_invalid");
  let profile: any;
  try {
    const response = await fetch("https://openidconnect.googleapis.com/v1/userinfo", {
      headers: { Authorization: "Bearer " + fresh.access_token },
      redirect: "error",
      signal: AbortSignal.timeout(10000)
    });
    if (!response.ok) throw Error("Identity lookup failed");
    profile = await response.json();
  } catch {
    throw new RelayHealthError("google_identity_failed");
  }
  if (profile.email_verified !== true ||
      String(profile.email || "").toLowerCase() !== SENDER) {
    throw new RelayHealthError("google_mailbox_mismatch");
  }
  return fresh.access_token;
}

function mime(b: any) {
  const boundary = "vd_" + crypto.randomUUID().replace(/-/g, "");

  const encoded = (value: string) =>
    b64(enc.encode(value)).match(/.{1,76}/g)?.join("\r\n") || "";

  const subject = Array.from(b.subject as string)
    .reduce((groups: string[], ch: string) => {
      if (
        !groups.length ||
        enc.encode(groups.at(-1)! + ch).length > 36
      ) {
        groups.push(ch);
      } else {
        groups[groups.length - 1] += ch;
      }

      return groups;
    }, [])
    .map(x => "=?UTF-8?B?" + b64(enc.encode(x)) + "?=")
    .join("\r\n ");

  return [
    "From: Vacation Destinations <" + SENDER + ">",
    "To: " + b.to,
    "Reply-To: " + SENDER,
    "Subject: " + subject,
    "Message-ID: <vd-" + b.job_id + "@vacationdestinationsfl.com>",
    "MIME-Version: 1.0",
    'Content-Type: multipart/alternative; boundary="' + boundary + '"',
    "",
    "--" + boundary,
    "Content-Type: text/plain; charset=UTF-8",
    "Content-Transfer-Encoding: base64",
    "",
    encoded(b.text),
    "--" + boundary,
    "Content-Type: text/html; charset=UTF-8",
    "Content-Transfer-Encoding: base64",
    "",
    encoded(b.html),
    "--" + boundary + "--",
    ""
  ].join("\r\n");
}

Deno.serve(async req => {
  if (req.method !== "POST") {
    return reply(405, {
      ok: false,
      error: "Method not allowed"
    });
  }

  if (!await authorized(req)) {
    return reply(401, {
      ok: false,
      error: "Unauthorized"
    });
  }

  try {
    const raw = await req.text();

    if (enc.encode(raw).length > 180000) {
      return reply(413, {
        ok: false,
        error: "Payload too large"
      });
    }

    const b = JSON.parse(raw);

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

    if (b.action === "health") {
      await token();

      return reply(200, {
        ok: true,
        mailbox: SENDER
      });
    }

    if (
      b.action !== "send" ||
      !/^([a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})$/i.test(b.job_id) ||
      !validEmail(b.to) ||
      typeof b.subject !== "string" ||
      !b.subject.trim() ||
      b.subject.length > 250 ||
      /[\r\n]/.test(b.subject) ||
      typeof b.text !== "string" ||
      !b.text.trim() ||
      b.text.length > 30000 ||
      typeof b.html !== "string" ||
      b.html.length > 100000
    ) {
      return reply(400, {
        ok: false,
        error: "Invalid mail job"
      });
    }

    const payload_hash = Array.from(
      await digest(
        JSON.stringify([
          b.to, b.subject, b.text, b.html
        ])
      ),
      n => n.toString(16).padStart(2, "0")
    ).join("");

    const { data: prior, error: priorError } = await db
      .from("vd_mail_relay_receipts")
      .select("status,payload_hash,provider_id")
      .eq("job_id", b.job_id)
      .maybeSingle();

    if (priorError) {
      throw Error("Receipt store unavailable.");
    }

    if (prior) {
      if (
        prior.payload_hash === payload_hash &&
        prior.status === "sent" &&
        prior.provider_id
      ) {
        return reply(200, {
          ok: true,
          provider_id: prior.provider_id
        });
      }

      return reply(409, {
        ok: false,
        error: "Previous send must be reconciled"
      });
    }

    const access = await token();

    const { error: claim } = await db
      .from("vd_mail_relay_receipts")
      .insert({
        job_id: b.job_id,
        status: "sending",
        payload_hash
      });

    if (claim) {
      return reply(409, {
        ok: false,
        error: "Job already claimed"
      });
    }

    try {
      const response = await fetch(
        "https://gmail.googleapis.com/gmail/v1/users/me/messages/send",
        {
          method: "POST",
          headers: {
            Authorization: "Bearer " + access,
            "Content-Type": "application/json"
          },
          body: JSON.stringify({
            raw: base64url(mime(b))
          }),
          redirect: "error",
          signal: AbortSignal.timeout(15000)
        }
      );

      if (!response.ok) {
        throw Error("Google did not confirm send.");
      }

      const result = await response.json();

      if (typeof result.id !== "string" || !result.id) {
        throw Error("Gmail returned no message ID.");
      }

      const { error: finish } = await db
        .from("vd_mail_relay_receipts")
        .update({
          status: "sent",
          provider_id: result.id
        })
        .eq("job_id", b.job_id)
        .eq("status", "sending");

      if (finish) {
        throw Error("Receipt could not be saved.");
      }

      return reply(200, {
        ok: true,
        provider_id: result.id
      });
    } catch {
      await db
        .from("vd_mail_relay_receipts")
        .update({ status: "failed" })
        .eq("job_id", b.job_id)
        .eq("status", "sending");

      return reply(502, {
        ok: false,
        error: "Delivery requires reconciliation"
      });
    }
  } catch (error) {
    return reply(503, {
      ok: false,
      error: "Reservations mailbox is not ready; reconnect or verify configuration.",
      ...(error instanceof RelayHealthError ? { reason: error.reason } : {})
    });
  }
});