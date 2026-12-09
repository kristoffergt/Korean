// A backup code, used on the two-step screen instead of the authenticator.
//
// The database lets nothing through at aal1 for an account with a verified
// factor (public.api_gate and the mfa_required policies), and a backup code
// cannot raise a session to aal2. So the code is claimed here (one atomic
// update, at most 5 tries in 15 minutes: public.mfa_recover_claim) and the
// account's factors are then removed, which leaves it signed in with the
// password alone until two-step sign-in is turned on again. The other backup
// codes go with the factor.
//
// verify_jwt is on: the caller is signed in (at aal1), and the user is read
// from that session, never from the request body.

import { createClient } from "jsr:@supabase/supabase-js@2";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

const ALLOWED_ORIGINS = ["https://kristoffergt.com", "https://www.kristoffergt.com"];
function corsFor(req: Request): Record<string, string> {
  const origin = req.headers.get("Origin") || "";
  const ok = ALLOWED_ORIGINS.includes(origin) || /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin);
  return ok
    ? {
      "Access-Control-Allow-Origin": origin,
      "Access-Control-Allow-Methods": "POST, OPTIONS",
      "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
      "Vary": "Origin",
    }
    : { "Vary": "Origin" };
}

Deno.serve(async (req) => {
  const cors = corsFor(req);
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), {
      status,
      headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" },
    });
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return json({ error: "POST only" }, 405);

  const token = (req.headers.get("Authorization") || "").replace(/^Bearer\s+/i, "");
  const { data: who } = await admin.auth.getUser(token);
  const user = who?.user;
  if (!user) return json({ error: "signed_out" }, 401);

  let code = "";
  try { code = String((await req.json())?.code ?? ""); } catch { code = ""; }
  if (!code || code.length > 40) return json({ error: "bad" }, 400);

  const { data: verdict, error } = await admin.rpc("mfa_recover_claim", { p_user: user.id, p_code: code });
  if (error) return json({ error: "failed" }, 500);
  if (verdict === "limited") return json({ error: "limited" }, 429);
  if (verdict !== "ok") return json({ error: "bad" }, 400);

  const { data: list, error: listError } = await admin.auth.admin.mfa.listFactors({ userId: user.id });
  if (listError) return json({ error: "failed" }, 500);
  for (const f of list?.factors ?? []) {
    const { error: delError } = await admin.auth.admin.mfa.deleteFactor({ id: f.id, userId: user.id });
    if (delError) return json({ error: "failed" }, 500);
  }
  await admin.from("mfa_backup_codes").delete().eq("user_id", user.id);
  return json({ ok: true });
});
