// Edge Function: every email the database sends comes through here
// (public.queue_email, sql migrations/email_fallback_ses_migration.sql).
// Resend first, as before; Amazon SES (Seoul, the account shared with
// Welcome Korea) when Resend says its quota is used or rate-limited (429), is
// down (5xx) or cannot be reached. An address that hard-bounced or complained
// (email_suppressions, filled by ses-feedback) is never sent to again: the
// SES account's reputation is shared with Welcome Korea.
//
// Called by pg_net with the shared secret in x-mail-secret (no JWT, so
// verify_jwt is off). Body: { from, to, subject, html, headers? } as Resend
// takes it; { dry: true } answers what would happen without sending;
// { via: "ses" } sends through SES alone (to try it once it is set up).
//
// Secrets (Supabase, Edge Functions, Secrets): AWS_SES_ACCESS_KEY_ID and
// AWS_SES_SECRET_ACCESS_KEY, from the send-only IAM user that may send only
// as kristoffergt.com. Without them there is no fallback, and Resend's answer
// stands.

import { createClient } from "jsr:@supabase/supabase-js@2";

const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false } },
);
const SES_REGION = "ap-northeast-2";
const SES_CONFIGURATION_SET = "kristoffergt-feedback";
const AWS_KEY_ID = Deno.env.get("AWS_SES_ACCESS_KEY_ID") ?? "";
const AWS_SECRET = Deno.env.get("AWS_SES_SECRET_ACCESS_KEY") ?? "";
const SES_READY = !!(AWS_KEY_ID && AWS_SECRET);

type Mail = {
  from: string;
  to: string | string[];
  subject: string;
  html: string;
  headers?: Record<string, string>;
  dry?: boolean;
  via?: "ses";
};
type Sent = { ok: boolean; code: number; detail: string; retry: boolean };

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

function sameSecret(a: string | null, b: string | null): boolean {
  if (!a || !b) return false;
  const x = new TextEncoder().encode(a), y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

let configCache: { secret: string; resendKey: string | null } | null = null;
async function loadConfig() {
  if (configCache) return configCache;
  const { data, error } = await admin.rpc("email_sender_config");
  if (error || !data?.secret) throw new Error("email_sender_config unavailable");
  configCache = { secret: data.secret, resendKey: data.resend_key ?? null };
  return configCache;
}

const recipients = (to: string | string[]) =>
  (Array.isArray(to) ? to : [to]).map((a) => String(a).trim()).filter(Boolean);
// "Name <a@b>" or "a@b" -> "a@b", lower case: the form email_suppressions keeps.
const bare = (a: string) => (/<([^>]+)>/.exec(a)?.[1] ?? a).trim().toLowerCase();

async function log(provider: string, r: Sent) {
  await admin.from("email_sends").insert({ provider, ok: r.ok, code: r.code, detail: r.detail.slice(0, 300) });
}

async function viaResend(key: string, m: Mail, to: string[]): Promise<Sent> {
  try {
    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({ from: m.from, to, subject: m.subject, html: m.html, ...(m.headers ? { headers: m.headers } : {}) }),
    });
    const text = await res.text();
    return { ok: res.ok, code: res.status, detail: text, retry: res.status === 429 || res.status >= 500 };
  } catch (e) {
    return { ok: false, code: 0, detail: String(e), retry: true };
  }
}

// ---- Amazon SES v2 SendEmail, signed with Signature Version 4 ----
const enc = new TextEncoder();
const hex = (b: Uint8Array) => Array.from(b, (x) => x.toString(16).padStart(2, "0")).join("");
async function sha256Hex(s: string) {
  return hex(new Uint8Array(await crypto.subtle.digest("SHA-256", enc.encode(s))));
}
async function hmac(key: Uint8Array, data: string) {
  const k = await crypto.subtle.importKey("raw", key, { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  return new Uint8Array(await crypto.subtle.sign("HMAC", k, enc.encode(data)));
}

async function viaSes(m: Mail, to: string[]): Promise<Sent> {
  const host = `email.${SES_REGION}.amazonaws.com`;
  const path = "/v2/email/outbound-emails";
  const headers = Object.entries(m.headers ?? {}).map(([Name, Value]) => ({ Name, Value: String(Value) }));
  const payload = JSON.stringify({
    FromEmailAddress: m.from,
    Destination: { ToAddresses: to },
    Content: {
      Simple: {
        Subject: { Data: m.subject, Charset: "UTF-8" },
        Body: { Html: { Data: m.html, Charset: "UTF-8" } },
        ...(headers.length ? { Headers: headers } : {}),
      },
    },
    ConfigurationSetName: SES_CONFIGURATION_SET,
  });
  const amzDate = new Date().toISOString().replace(/[:-]|\.\d{3}/g, "");
  const day = amzDate.slice(0, 8);
  const signedHeaders = "content-type;host;x-amz-date";
  const canonical = [
    "POST", path, "",
    `content-type:application/json\nhost:${host}\nx-amz-date:${amzDate}\n`,
    signedHeaders, await sha256Hex(payload),
  ].join("\n");
  const scope = `${day}/${SES_REGION}/ses/aws4_request`;
  const toSign = ["AWS4-HMAC-SHA256", amzDate, scope, await sha256Hex(canonical)].join("\n");
  let key = await hmac(enc.encode("AWS4" + AWS_SECRET), day);
  key = await hmac(key, SES_REGION);
  key = await hmac(key, "ses");
  key = await hmac(key, "aws4_request");
  const signature = hex(await hmac(key, toSign));
  try {
    const res = await fetch(`https://${host}${path}`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-amz-date": amzDate,
        Authorization: `AWS4-HMAC-SHA256 Credential=${AWS_KEY_ID}/${scope}, SignedHeaders=${signedHeaders}, Signature=${signature}`,
      },
      body: payload,
    });
    return { ok: res.ok, code: res.status, detail: await res.text(), retry: false };
  } catch (e) {
    return { ok: false, code: 0, detail: String(e), retry: false };
  }
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return json({ error: "method" }, 405);
  let config;
  try { config = await loadConfig(); } catch (e) { return json({ ok: false, error: String(e) }, 500); }
  if (!sameSecret(req.headers.get("x-mail-secret"), config.secret)) return json({ error: "forbidden" }, 403);

  let m: Mail;
  try { m = await req.json(); } catch { return json({ ok: false, error: "bad json" }, 400); }
  const all = recipients(m.to ?? []);
  if (!all.length || typeof m.subject !== "string" || typeof m.html !== "string" || !/@kristoffergt\.com>?$/.test(String(m.from ?? ""))) {
    return json({ ok: false, error: "bad mail" }, 400);
  }

  // Never again to an address that bounced for good or complained.
  const { data: blocked } = await admin.from("email_suppressions").select("email").in("email", all.map(bare));
  const stop = new Set((blocked ?? []).map((r: { email: string }) => r.email));
  const to = all.filter((a) => !stop.has(bare(a)));

  if (m.dry) {
    return json({ ok: true, dry: true, suppressed: all.length - to.length, resend: !!config.resendKey, ses: SES_READY });
  }
  if (!to.length) {
    await log("none", { ok: false, code: 0, detail: "suppressed", retry: false });
    return json({ ok: false, suppressed: true });
  }

  if (m.via === "ses" || !config.resendKey) {
    if (!SES_READY) return json({ ok: false, error: "ses not set up" });
    const r = await viaSes(m, to);
    await log("ses", r);
    return json({ ok: r.ok, provider: "ses", code: r.code });
  }

  let first = await viaResend(config.resendKey, m, to);
  // Resend's per-second limit (a recap going to everyone at once) is waited
  // out once; its daily or monthly quota goes to SES.
  if (first.code === 429 && /rate_limit/.test(first.detail)) {
    await new Promise((r) => setTimeout(r, 1100));
    first = await viaResend(config.resendKey, m, to);
  }
  await log("resend", first);
  if (first.ok || !first.retry || !SES_READY) {
    return json({ ok: first.ok, provider: "resend", code: first.code });
  }
  const second = await viaSes(m, to);
  await log("ses", second);
  return json({ ok: second.ok, provider: "ses", code: second.code, resend: first.code });
});
