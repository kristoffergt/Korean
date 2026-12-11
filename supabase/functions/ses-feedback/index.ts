// Edge Function: Amazon SNS posts here what SES learned about our mail (the
// configuration set kristoffergt-feedback sends hard bounces and complaints,
// nothing else, to our own SNS topic). An address that bounced for good or
// complained goes into email_suppressions, and send-email never mails it
// again: the SES account is shared with Welcome Korea, so both sites' bounce
// and complaint rates count together.
//
// Every message is checked before anything is done with it: the topic must be
// ours (secret SES_FEEDBACK_TOPIC_ARN, the full arn:aws:sns:ap-northeast-2:...
// of our topic), and the signature must verify against Amazon's certificate,
// fetched only from sns.ap-northeast-2.amazonaws.com (SignatureVersion 1 =
// SHA-1, 2 = SHA-256). A subscription is confirmed the same way, so the HTTPS
// subscription is made only after this function is live.
//
// No JWT (SNS cannot send one), so verify_jwt is off.

import { createClient } from "jsr:@supabase/supabase-js@2";

const admin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { persistSession: false } },
);
const REGION = "ap-northeast-2";
const SNS_HOST = `sns.${REGION}.amazonaws.com`;
const TOPIC = Deno.env.get("SES_FEEDBACK_TOPIC_ARN") ?? "";

type Sns = Record<string, string | undefined>;
const ok = (status = 200) => new Response(null, { status });

// ---- The certificate's public key, read out of its DER (SubjectPublicKeyInfo) ----
function tlv(b: Uint8Array, i: number) {
  const tag = b[i];
  let len = b[i + 1];
  let body = i + 2;
  if (len & 0x80) {
    const n = len & 0x7f;
    len = 0;
    for (let k = 0; k < n; k++) len = len * 256 + b[body + k];
    body += n;
  }
  return { tag, start: i, end: body + len, body };
}
function spkiOf(der: Uint8Array): Uint8Array {
  const cert = tlv(der, 0);
  const tbs = tlv(der, cert.body);
  let el = tlv(der, tbs.body);
  if (el.tag === 0xa0) el = tlv(der, el.end); // version
  // serialNumber, signature, issuer, validity, subject, then the key
  for (let k = 0; k < 5; k++) el = tlv(der, el.end);
  return der.slice(el.start, el.end);
}
const certs = new Map<string, Uint8Array>();
async function certKey(url: string, hash: "SHA-1" | "SHA-256") {
  let spki = certs.get(url);
  if (!spki) {
    const pem = await (await fetch(url)).text();
    const b64 = pem.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
    spki = spkiOf(Uint8Array.from(atob(b64), (c) => c.charCodeAt(0)));
    certs.set(url, spki);
  }
  return crypto.subtle.importKey("spki", spki, { name: "RSASSA-PKCS1-v1_5", hash }, false, ["verify"]);
}

async function verified(m: Sns): Promise<boolean> {
  let url: URL;
  try { url = new URL(m.SigningCertURL ?? ""); } catch { return false; }
  if (url.protocol !== "https:" || url.hostname !== SNS_HOST || !url.pathname.endsWith(".pem")) return false;
  const hash = m.SignatureVersion === "2" ? "SHA-256" : m.SignatureVersion === "1" ? "SHA-1" : null;
  if (!hash || !m.Signature) return false;
  const fields = m.Type === "Notification"
    ? ["Message", "MessageId", "Subject", "Timestamp", "TopicArn", "Type"]
    : ["Message", "MessageId", "SubscribeURL", "Timestamp", "Token", "TopicArn", "Type"];
  const text = fields.filter((f) => m[f] !== undefined).map((f) => `${f}\n${m[f]}\n`).join("");
  try {
    const key = await certKey(url.href, hash);
    const sig = Uint8Array.from(atob(m.Signature), (c) => c.charCodeAt(0));
    return await crypto.subtle.verify("RSASSA-PKCS1-v1_5", key, sig, new TextEncoder().encode(text));
  } catch {
    return false;
  }
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return ok(405);
  let m: Sns;
  try { m = JSON.parse(await req.text()); } catch { return ok(400); }
  if (!TOPIC || m.TopicArn !== TOPIC) return ok(403);
  if (!(await verified(m))) return ok(403);

  if (m.Type === "SubscriptionConfirmation") {
    let url: URL;
    try { url = new URL(m.SubscribeURL ?? ""); } catch { return ok(400); }
    if (url.protocol !== "https:" || url.hostname !== SNS_HOST) return ok(403);
    await fetch(url.href);
    return ok();
  }
  if (m.Type !== "Notification" || !m.Message) return ok();

  let ev: Record<string, any>;
  try { ev = JSON.parse(m.Message); } catch { return ok(); }
  const kind = ev.eventType ?? ev.notificationType;
  let rows: { email: string; reason: string; detail: string }[] = [];
  if (kind === "Bounce" && ev.bounce?.bounceType === "Permanent") {
    rows = (ev.bounce.bouncedRecipients ?? []).map((r: any) => ({
      email: String(r.emailAddress ?? "").toLowerCase(),
      reason: "bounce",
      detail: String(r.diagnosticCode ?? ev.bounce.bounceSubType ?? "").slice(0, 300),
    }));
  } else if (kind === "Complaint") {
    rows = (ev.complaint?.complainedRecipients ?? []).map((r: any) => ({
      email: String(r.emailAddress ?? "").toLowerCase(),
      reason: "complaint",
      detail: String(ev.complaint?.complaintFeedbackType ?? "").slice(0, 300),
    }));
  }
  rows = rows.filter((r) => r.email.includes("@"));
  if (rows.length) await admin.from("email_suppressions").upsert(rows, { onConflict: "email", ignoreDuplicates: true });
  return ok();
});
