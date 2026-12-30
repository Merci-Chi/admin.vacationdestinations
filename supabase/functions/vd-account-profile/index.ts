import { createClient } from "npm:@supabase/supabase-js@2.89.0";

const origin = "https://admin.vacationdestinationfl.com";
const cors = {
  "Access-Control-Allow-Origin": origin,
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Cache-Control": "no-store",
  "Vary": "Origin",
};
const reply = (status: number, data: unknown) => new Response(JSON.stringify(data), {
  status, headers: { ...cors, "Content-Type": "application/json" },
});
const validPassword = (p: string) => p.length >= 8 &&
  new TextEncoder().encode(p).length <= 72 && /[A-Z]/.test(p) &&
  /[0-9]/.test(p) && /[^\p{L}\p{N}\s]/u.test(p);

Deno.serve(async (req: Request) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return reply(405, { error: "Method not allowed." });
  if (req.headers.get("origin") && req.headers.get("origin") !== origin)
    return reply(403, { error: "Origin not allowed." });
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  if (!url || !key || !anon) return reply(503, { error: "Account service unavailable." });
  const token = req.headers.get("authorization")?.match(/^Bearer (.+)$/i)?.[1];
  if (!token) return reply(401, { error: "Please sign in." });

  const db = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
  let uid: string | null = null;
  let lock: string | null = null;
  try {
    // Auth validates the exact token before any claims are trusted.
    const { data: auth, error: authError } = await db.auth.getUser(token);
    if (authError || !auth.user || !auth.user.email_confirmed_at)
      return reply(401, { error: "Please sign in with your verified account." });
    uid = auth.user.id;
    const b64 = token.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    const claims = JSON.parse(atob(b64.padEnd(Math.ceil(b64.length / 4) * 4, "=")));
    if (claims.sub !== uid || !["aal1", "aal2"].includes(claims.aal))
      return reply(403, { error: "Sign in with your verified account." });

    const { data: staff, error: staffError } = await db.from("vd_staff")
      .select("active,setup_required,setup_completed_at").eq("user_id", uid).maybeSingle();
    if (staffError) return reply(503, { error: "Unable to check account status." });
    if (!staff?.active) return reply(403, { error: "Staff access is not active." });
    if (staff.setup_completed_at && claims.iat <= Math.floor(Date.parse(staff.setup_completed_at) / 1000))
      return reply(401, { error: "Sign in again with your new password." });

    const body = await req.json();
    if (body.action !== "setup" && body.action !== "rename")
      return reply(400, { error: "Unsupported account action." });
    const name = typeof body.name === "string" ? body.name.trim() : "";
    if (!name || name.length > 60 || /[\u0000-\u001f\u007f]/.test(name))
      return reply(400, { error: "Enter a display name between 1 and 60 characters." });

    if (body.action === "rename") {
      if (staff.setup_required) return reply(409, { error: "Complete account setup first." });
      const { data, error } = await db.from("vd_staff").update({ name })
        .eq("user_id", uid).eq("active", true).eq("setup_required", false)
        .select("name").maybeSingle();
      if (error || !data) return reply(409, { error: "Unable to save your display name." });
      return reply(200, { name: data.name });
    }

    if (!staff.setup_required) return reply(409, { error: "Account setup is already complete." });
    const password = typeof body.password === "string" ? body.password : "";
    if (!validPassword(password))
      return reply(400, { error: "Use at least 8 characters, one uppercase letter, one number and one symbol (maximum 72 bytes)." });
    if (password !== body.confirmPassword)
      return reply(400, { error: "The passwords do not match." });

    // Only one setup request for this user can run at a time.
    const now = new Date().toISOString();
    const lease = new Date(Date.now() + 120000).toISOString();
    const { data: locked, error: lockError } = await db.from("vd_staff").update({ setup_lock_until: lease })
      .eq("user_id", uid).eq("active", true).eq("setup_required", true)
      .or("setup_lock_until.is.null,setup_lock_until.lt." + now)
      .select("user_id").maybeSingle();
    if (lockError || !locked) return reply(409, { error: "Setup is already in progress. Try again in a moment." });
    lock = lease;

    // Use the authenticated user's own Auth endpoint; it enforces native password
    // rules and rejects using the existing (temporary) password again.
    const authHeaders = { apikey: anon, Authorization: "Bearer " + token, "Content-Type": "application/json" };
    const result = await fetch(url + "/auth/v1/user", {
      method: "PUT", headers: authHeaders, body: JSON.stringify({ password }),
    });
    if (!result.ok) {
      const err = await result.json().catch(() => ({}));
      if (err.error_code === "same_password" || err.code === "same_password")
        return reply(400, { error: "Choose a different password from your temporary password." });
      if (err.error_code === "reauthentication_needed" || err.code === "reauthentication_needed")
        return reply(400, { error: "Please sign out and sign in again before setting your password." });
      return reply(400, { error: "Your password was not accepted. Choose a different, stronger password or sign in again." });
    }

    const { data: complete, error: completeError } = await db.from("vd_staff")
      .update({ name, setup_required: false, setup_completed_at: new Date().toISOString(), setup_lock_until: null })
      .eq("user_id", uid).eq("active", true).eq("setup_required", true).eq("setup_lock_until", lock)
      .select("name").maybeSingle();
    if (completeError || !complete)
      return reply(409, { error: "Password changed, but setup was not saved. Sign in with your new password and finish setup using a different password." });
    lock = null;
    // Invalidate refresh tokens; staff RLS also rejects pre-completion access tokens.
    await fetch(url + "/auth/v1/logout?scope=global", { method: "POST", headers: authHeaders }).catch(() => {});
    return reply(200, { name: complete.name, completed: true });
  } catch {
    return reply(500, { error: "Unable to update your account. Please try again." });
  } finally {
    if (uid && lock) {
      try {
        await db.from("vd_staff").update({ setup_lock_until: null }).eq("user_id", uid).eq("setup_lock_until", lock);
      } catch { /* lease expires automatically */ }
    }
  }
});
