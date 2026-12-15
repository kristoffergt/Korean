// SIGN IN WITH KAKAO (and Naver, the same code, off until its keys exist).
// Supabase's own Kakao provider returns to the project's supabase.co address;
// this one returns to https://kristoffergt.com/ itself. A port of Welcome
// Korea's own login (lib/ownLogin.ts there); the rules are in rules.ts.
//
//   POST { action: "status" }
//     -> { kakao: bool, naver: bool }: which providers have their keys.
//   POST { action: "start", provider, state }
//     -> { url }: the provider's sign-in page. The page made the state and
//        keeps it (own.<provider>.<web|app>.<hex>); the provider sends the
//        browser back to https://kristoffergt.com/?code=...&state=...
//   POST { action: "finish", provider, code, state, lang, brand }
//     -> { token_hash } (redeemed by the page with verifyOtp, type
//        magiclink) or { error: off | failed | no_email | unverified }.
//        The page has already checked the state against the one it kept.
//   GET or POST ?hook=kakao-unlink
//     Kakao's unlink callback (Kakao Developers > App > Unlink callback),
//     with `Authorization: KakaoAK <admin key>`. Removes that Kakao link; the
//     account stays and can still sign in by email.
//
// verify_jwt is OFF (the caller is signed out, and Kakao calls the hook):
// every action checks what it needs itself. Secrets: KAKAO_CLIENT_ID (the
// REST API key), KAKAO_CLIENT_SECRET, KAKAO_ADMIN_KEY (the hook),
// NAVER_CLIENT_ID, NAVER_CLIENT_SECRET. A provider without both of its keys
// is off. Table public.own_logins and function own_login_user_for_email are
// in sql migrations/own_logins_migration.sql (service role only).

import { createClient } from "jsr:@supabase/supabase-js@2";
import {
  authorizeUrl,
  decide,
  isProvider,
  kakaoHookAuthorized,
  kakaoProfile,
  keysFrom,
  naverProfile,
  newUserMetadata,
  type LoginError,
  type Profile,
  type Provider,
  stateFits,
  tokenBody,
} from "./rules.ts";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false, autoRefreshToken: false },
});
const env = (name: string) => Deno.env.get(name);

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

function json(req: Request, body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsFor(req), "Content-Type": "application/json", "Cache-Control": "no-store" },
  });
}

/** The code for a token, and the token for who it is. Null on anything that
 *  is not a clean answer. */
async function profileForCode(p: Provider, code: string, state: string): Promise<Profile | null> {
  const keys = keysFrom(env, p);
  if (!keys) return null;
  try {
    const tokenRes = await fetch(p === "naver" ? "https://nid.naver.com/oauth2.0/token" : "https://kauth.kakao.com/oauth/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded;charset=utf-8" },
      body: tokenBody(p, keys, code, state),
      signal: AbortSignal.timeout(8000),
    });
    const token = (await tokenRes.json().catch(() => null)) as { access_token?: string } | null;
    if (!tokenRes.ok || !token?.access_token) return null;
    const meRes = await fetch(p === "naver" ? "https://openapi.naver.com/v1/nid/me" : "https://kapi.kakao.com/v2/user/me", {
      headers: { Authorization: `Bearer ${token.access_token}` },
      signal: AbortSignal.timeout(8000),
    });
    const me = (await meRes.json().catch(() => null)) as Record<string, unknown> | null;
    if (!meRes.ok) return null;
    return p === "naver" ? naverProfile(me) : kakaoProfile(me);
  } catch {
    return null;
  }
}

const randomPassword = () => {
  const b = crypto.getRandomValues(new Uint8Array(32));
  return btoa(String.fromCharCode(...b));
};

/** Which account this provider account opens, making one when there is none
 *  (the rules are decide() in rules.ts). */
async function accountFor(p: Provider, profile: Profile, lang: unknown, brand: unknown): Promise<{ userId: string } | { error: LoginError }> {
  const { data: known, error: knownError } = await admin
    .from("own_logins")
    .select("user_id")
    .eq("provider", p)
    .eq("provider_id", profile.id)
    .maybeSingle();
  if (knownError) return { error: "failed" };
  let byEmail: string | null = null;
  if (!known?.user_id && profile.email && profile.emailTrusted) {
    const { data, error } = await admin.rpc("own_login_user_for_email", { p_email: profile.email });
    if (error) return { error: "failed" };
    byEmail = typeof data === "string" ? data : null;
  }
  const d = decide(profile, (known?.user_id as string) || null, byEmail);
  if (d.kind === "refuse") return { error: d.error };
  if (d.kind === "linked") return { userId: d.userId };

  let userId: string;
  if (d.kind === "join") {
    userId = d.userId;
    /* ACCOUNT PRE-HIJACKING: an account on this address that was never
       confirmed was made by whoever typed the address at sign-up, with a
       password of their choosing. Joining it (and the sign-in confirming
       the address) would let that password in from then on, so it is
       replaced with one nobody knows. A password of its own is the reset
       link away. Supabase does the same for Google. */
    const { data: found, error: findError } = await admin.auth.admin.getUserById(userId);
    if (findError || !found.user) return { error: "failed" };
    if (!found.user.email_confirmed_at) {
      const { error: wipeError } = await admin.auth.admin.updateUserById(userId, { password: randomPassword(), email_confirm: true });
      if (wipeError) return { error: "failed" };
    }
  } else {
    const { data: made, error } = await admin.auth.admin.createUser({
      email: profile.email!,
      email_confirm: true,
      user_metadata: newUserMetadata(profile, lang, brand),
      app_metadata: { via: p },
    });
    if (error || !made.user) return { error: "failed" };
    userId = made.user.id;
  }
  // A second account of the same provider reaching for an account already
  // joined to another: the unique (provider, user_id) refuses it.
  const { error: linkError } = await admin.from("own_logins").insert({ provider: p, provider_id: profile.id, user_id: userId });
  if (linkError) return { error: "failed" };
  return { userId };
}

/** A one-time token that signs the browser into this account. Nothing is
 *  emailed: generateLink only makes the link. */
async function oneTimeToken(userId: string): Promise<string | null> {
  const { data: got } = await admin.auth.admin.getUserById(userId);
  const email = got?.user?.email;
  if (!email) return null;
  const { data, error } = await admin.auth.admin.generateLink({ type: "magiclink", email });
  if (error) return null;
  return data?.properties?.hashed_token ?? null;
}

/** Kakao's unlink callback: user_id (and app_id, referrer_type) in the query
 *  for GET, in a form body for POST. */
async function kakaoUnlink(req: Request): Promise<Response> {
  const plain = (text: string, status: number) => new Response(text, { status, headers: { "Content-Type": "text/plain" } });
  if (!kakaoHookAuthorized(req.headers.get("Authorization"), env("KAKAO_ADMIN_KEY"))) return plain("unauthorized", 401);
  const url = new URL(req.url);
  let userId = url.searchParams.get("user_id");
  if (!userId && req.method === "POST") {
    const text = await req.text().catch(() => "");
    try {
      userId = new URLSearchParams(text).get("user_id");
      if (!userId) userId = String((JSON.parse(text) as { user_id?: unknown }).user_id ?? "") || null;
    } catch { /* not JSON either */ }
  }
  if (!userId || !/^\d{1,20}$/.test(userId)) return plain("no user_id", 400);
  const { error } = await admin.from("own_logins").delete().eq("provider", "kakao").eq("provider_id", userId);
  return error ? plain("failed", 500) : plain("ok", 200);
}

Deno.serve(async (req) => {
  const url = new URL(req.url);
  if (url.searchParams.get("hook") === "kakao-unlink") return kakaoUnlink(req);
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: corsFor(req) });
  if (req.method !== "POST") return json(req, { error: "method" }, 405);
  const body = (await req.json().catch(() => null)) as Record<string, unknown> | null;
  const action = body?.action;

  if (action === "status") {
    return json(req, { kakao: !!keysFrom(env, "kakao"), naver: !!keysFrom(env, "naver") });
  }

  const p = body?.provider;
  if (!isProvider(p)) return json(req, { error: "off" }, 400);
  const keys = keysFrom(env, p);
  if (!keys) return json(req, { error: "off" });
  const state = body?.state;
  if (!stateFits(p, state)) return json(req, { error: "failed" }, 400);

  if (action === "start") return json(req, { url: authorizeUrl(p, keys, state as string) });

  if (action === "finish") {
    const code = body?.code;
    if (typeof code !== "string" || !code || code.length > 2000) return json(req, { error: "failed" }, 400);
    const profile = await profileForCode(p, code, state as string);
    if (!profile) return json(req, { error: "failed" });
    const account = await accountFor(p, profile, body?.lang, body?.brand);
    if ("error" in account) return json(req, { error: account.error });
    const token = await oneTimeToken(account.userId);
    return token ? json(req, { token_hash: token }) : json(req, { error: "failed" });
  }
  return json(req, { error: "action" }, 400);
});
