// Sign in with Apple: keep what is needed to end the app's access later, and
// end it when the account is deleted (App Review guideline 5.1.1(v): an app
// with Sign in with Apple revokes the user's tokens on account deletion).
//
//   { action: "store", code, client: "web" | "app" }
//     Right after an Apple sign-in. The one-time authorization code (5 minutes)
//     is exchanged at Apple for a refresh token, which is kept in
//     public.apple_tokens (no policies: only this function reads or writes it).
//     The Apple account in Apple's answer must be the one the caller signed in
//     with, or nothing is kept.
//   { action: "revoke" }
//     When the account is deleted. Every kept token of the caller is revoked
//     at Apple and its row removed.
//
// verify_jwt is on: the user is read from the session, never from the body.
// Secrets: APPLE_TEAM_ID, APPLE_SIGNIN_KEY_ID, APPLE_SIGNIN_PRIVATE_KEY (the
// .p8 file of a key with Sign in with Apple enabled, PEM text as it is).

import { createClient } from "jsr:@supabase/supabase-js@2";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

// The website signs in through the Services ID, the iPhone app as itself.
const CLIENTS: Record<string, string> = { web: "com.kristoffergt.web", app: "com.kristoffergt.tracker" };
// The website's code was asked for with this return address (APPLE_REDIRECT_URI
// in index.html), and Apple wants the same one back when it is exchanged.
const REDIRECT: Record<string, string> = { web: "https://kristoffergt.com/" };
const APPLE = "https://appleid.apple.com";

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

const b64url = (bytes: Uint8Array) =>
  btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const b64urlText = (s: string) => b64url(new TextEncoder().encode(s));

let keyCache: CryptoKey | null = null;
async function signingKey(): Promise<CryptoKey> {
  if (keyCache) return keyCache;
  const pem = (Deno.env.get("APPLE_SIGNIN_PRIVATE_KEY") || "").replace(/\\n/g, "\n");
  const body = pem.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  if (!body) throw new Error("no key");
  const der = Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
  keyCache = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  return keyCache;
}

// Apple's client secret: an ES256 JWT signed with the Sign in with Apple key.
// WebCrypto gives the signature as r || s, which is the form JWS wants.
async function clientSecret(clientId: string): Promise<string> {
  const team = Deno.env.get("APPLE_TEAM_ID") || "";
  const kid = Deno.env.get("APPLE_SIGNIN_KEY_ID") || "";
  if (!team || !kid) throw new Error("no team or key id");
  const now = Math.floor(Date.now() / 1000);
  const head = b64urlText(JSON.stringify({ alg: "ES256", kid }));
  const claims = b64urlText(JSON.stringify({ iss: team, iat: now, exp: now + 300, aud: APPLE, sub: clientId }));
  const sig = await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, await signingKey(), new TextEncoder().encode(`${head}.${claims}`));
  return `${head}.${claims}.${b64url(new Uint8Array(sig))}`;
}

function jwtSub(jwt: string): string {
  try {
    const part = jwt.split(".")[1].replace(/-/g, "+").replace(/_/g, "/");
    return String(JSON.parse(atob(part + "===".slice((part.length + 3) % 4))).sub || "");
  } catch {
    return "";
  }
}

const form = (o: Record<string, string>) => new URLSearchParams(o).toString();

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

  let body: Record<string, unknown> = {};
  try { body = (await req.json()) ?? {}; } catch { body = {}; }
  const action = String(body.action || "");

  if (action === "store") {
    const clientId = CLIENTS[String(body.client || "")];
    const code = String(body.code || "");
    if (!clientId || !code || code.length > 400) return json({ error: "bad" }, 400);
    const appleId = (user.identities || []).find((i) => i.provider === "apple");
    const appleSub = String(appleId?.identity_data?.sub || appleId?.id || "");
    if (!appleSub) return json({ error: "not_apple" }, 400);
    let res: Response;
    try {
      res = await fetch(`${APPLE}/auth/token`, {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: form({
          client_id: clientId, client_secret: await clientSecret(clientId), code, grant_type: "authorization_code",
          ...(REDIRECT[String(body.client)] ? { redirect_uri: REDIRECT[String(body.client)] } : {}),
        }),
      });
    } catch {
      return json({ error: "apple_unreachable" }, 502);
    }
    const got = await res.json().catch(() => ({}));
    if (!res.ok || !got.refresh_token) return json({ error: "apple_refused", status: res.status, reason: got.error || "" }, 400);
    // Apple's own answer, over TLS from Apple: its id_token names the account.
    if (jwtSub(String(got.id_token || "")) !== appleSub) return json({ error: "other_account" }, 400);
    const { error } = await admin.from("apple_tokens").upsert({
      user_id: user.id, client_id: clientId, refresh_token: got.refresh_token, updated_at: new Date().toISOString(),
    });
    if (error) return json({ error: "failed" }, 500);
    return json({ ok: true });
  }

  if (action === "revoke") {
    const { data: rows, error } = await admin.from("apple_tokens").select("client_id, refresh_token").eq("user_id", user.id);
    if (error) return json({ error: "failed" }, 500);
    let revoked = 0, failed = 0;
    for (const r of rows ?? []) {
      try {
        const res = await fetch(`${APPLE}/auth/revoke`, {
          method: "POST",
          headers: { "Content-Type": "application/x-www-form-urlencoded" },
          body: form({ client_id: r.client_id, client_secret: await clientSecret(r.client_id), token: r.refresh_token, token_type_hint: "refresh_token" }),
        });
        if (res.ok) {
          revoked++;
          await admin.from("apple_tokens").delete().eq("user_id", user.id).eq("client_id", r.client_id);
        } else failed++;
      } catch {
        failed++;
      }
    }
    return json({ ok: failed === 0, revoked, failed });
  }

  return json({ error: "bad" }, 400);
});
