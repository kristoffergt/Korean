// Push to the iPhone app through Apple (APNs), beside webpush.ts.
//
// Apple wants finished text, not a payload for the phone to word itself, so
// the text is written here with the strings the page registered for that
// phone (app_push_devices.strings: the same ones it hands the website's
// service worker), in the phone's language and time zone. pushText() below
// mirrors pushText() in sw.js; change the two together.
//
// Credentials are three Edge Function secrets, set in the dashboard, never
// in the repo: APNS_KEY_ID, APNS_TEAM_ID and APNS_PRIVATE_KEY (the whole
// .p8 file). Without them nothing is sent to Apple and web push carries on.
//
// The provider token (an ES256 JWT) is good for an hour, and Apple refuses a
// new one more often than every 20 minutes. This function starts cold often,
// so the token is kept in push_config and reused for 50 minutes.

// deno-lint-ignore-file no-explicit-any
const TOPIC = "com.kristoffergt.tracker";
const REUSE_MS = 50 * 60 * 1000;
const enc = new TextEncoder();

function b64url(input: Uint8Array | string): string {
  const bytes = typeof input === "string" ? enc.encode(input) : input;
  let s = "";
  for (let i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

export function apnsConfigured(): boolean {
  return !!(Deno.env.get("APNS_KEY_ID") && Deno.env.get("APNS_TEAM_ID") && Deno.env.get("APNS_PRIVATE_KEY"));
}

// The .p8 as pasted: PEM lines, or one line with the newlines written as \n.
function p8Der(pem: string): Uint8Array {
  const body = pem.replace(/\\n/g, "\n").replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const bin = atob(body);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

async function signProviderToken(): Promise<string> {
  const key = await crypto.subtle.importKey(
    "pkcs8", p8Der(Deno.env.get("APNS_PRIVATE_KEY")!), { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"],
  );
  const header = b64url(JSON.stringify({ alg: "ES256", kid: Deno.env.get("APNS_KEY_ID") }));
  const claims = b64url(JSON.stringify({ iss: Deno.env.get("APNS_TEAM_ID"), iat: Math.floor(Date.now() / 1000) }));
  // WebCrypto's ECDSA signature is already the raw r||s that JWS wants.
  const sig = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, enc.encode(header + "." + claims)));
  return `${header}.${claims}.${b64url(sig)}`;
}

function kidOf(jwt: string): string {
  try {
    const h = jwt.split(".")[0].replace(/-/g, "+").replace(/_/g, "/");
    return JSON.parse(atob(h + "=".repeat((4 - (h.length % 4)) % 4))).kid || "";
  } catch { return ""; }
}

let memo: { jwt: string; at: number } | null = null;

async function providerToken(admin: any, renew = false): Promise<string> {
  const now = Date.now();
  const kid = Deno.env.get("APNS_KEY_ID") || "";
  const usable = (jwt: string | null, at: number) => !!jwt && now - at < REUSE_MS && kidOf(jwt) === kid;
  if (!renew) {
    if (memo && usable(memo.jwt, memo.at)) return memo.jwt;
    const { data } = await admin.from("push_config").select("apns_jwt, apns_jwt_at").eq("id", 1).maybeSingle();
    const at = data?.apns_jwt_at ? Date.parse(data.apns_jwt_at) : 0;
    if (data && usable(data.apns_jwt, at)) {
      memo = { jwt: data.apns_jwt, at };
      return memo.jwt;
    }
  }
  const jwt = await signProviderToken();
  memo = { jwt, at: now };
  await admin.from("push_config").update({ apns_jwt: jwt, apns_jwt_at: new Date(now).toISOString() }).eq("id", 1);
  return jwt;
}

// ---- The text, as sw.js writes it ----
function pushDate(iso: string, lang: string): string {
  const parts = String(iso).split("-");
  if (parts.length !== 3) return String(iso);
  if (["ko", "ja", "zh-Hans", "zh-Hant"].includes(lang)) return parts[0] + "/" + parts[1] + "/" + parts[2];
  // German writes the day first with dots.
  return lang === "de" ? parts[2] + "." + parts[1] + "." + parts[0] : parts[2] + "/" + parts[1] + "/" + parts[0];
}

export interface PushRow { id?: number; type: string; title?: string | null; body?: string | null; params?: any; }

export function pushText(n: PushRow, s: Record<string, string>, lang: string, tz: string | null): { title: string; body: string } {
  const p = n.params || {};
  if (n.type === "push_test") return { title: s.testTitle || "Push notifications are on", body: s.testBody || "" };
  // An announcement from the admin: its own title and message, as written.
  if (n.type === "announcement") return { title: n.title || "kristoffergt", body: n.body || "" };
  if (n.type === "system" && p.key === "site_pin_required" && s.pinTitle) return { title: s.pinTitle, body: s.pinBody || "" };
  if (n.type === "reminder" && p.event_title && s.reminderTitleTpl) {
    return { title: s.reminderTitleTpl.replace("{title}", p.event_title), body: p.date ? pushDate(p.date, lang) : (n.body || "") };
  }
  if (n.type === "yonsei_board" && typeof p.count === "number" && s.yonseiOne) {
    return { title: p.count > 1 ? s.yonseiMany : s.yonseiOne, body: n.body || "" };
  }
  // The other Boards parts: Yonsei Board and Events.
  if ((n.type === "yonsei_unotice" || n.type === "yonsei_event") && typeof p.count === "number") {
    const one = n.type === "yonsei_unotice" ? s.yonseiUOne : s.yonseiEOne;
    const many = n.type === "yonsei_unotice" ? s.yonseiUMany : s.yonseiEMany;
    if (one) return { title: p.count > 1 ? (many || one) : one, body: n.body || "" };
  }
  if (n.type === "pt_reminder") {
    const localeTag = ({ ko: "ko-KR", ja: "ja-JP", vi: "vi-VN", "zh-Hans": "zh-CN", "zh-Hant": "zh-TW", fr: "fr-FR", de: "de-DE", es: "es-ES", id: "id-ID", ms: "ms-MY" } as Record<string, string>)[lang] || "en-US";
    let time = "";
    try {
      if (p.at) time = new Date(p.at).toLocaleTimeString(localeTag, { hour: "2-digit", minute: "2-digit", ...(tz ? { timeZone: tz } : {}) });
    } catch { /* no time then */ }
    const word = s.ptReminderTitle || "Reminder";
    return p.text ? { title: p.text, body: [word, time].filter(Boolean).join(" | ") } : { title: word, body: time };
  }
  if (n.type === "link_accepted" && p.name && s.linkAcceptedTpl) {
    return { title: s.linkAcceptedTpl.replace("{name}", p.name), body: n.body || "" };
  }
  if ((n.type === "daily_recap" || n.type === "weekly_recap") && typeof p.count === "number") {
    const daily = n.type === "daily_recap";
    const tpl = p.count === 1 ? (daily ? s.dailyOne : s.weeklyOne) : (daily ? s.dailyMany : s.weeklyMany);
    if (tpl) return { title: tpl.replace("{n}", String(p.count)), body: n.body || (p.date ? pushDate(p.date, lang) : "") };
  }
  return { title: n.title || "kristoffergt", body: n.body || "" };
}

// ---- Sending ----
export interface AppDevice { id: number; token: string; env: string; lang: string; tz: string | null; strings: Record<string, string> | null; }

// Apple's limit is 4 KB for the whole payload; Korean is three bytes a
// character, so the text is cut by bytes.
function cut(s: string, max: number): string {
  if (enc.encode(s).length <= max) return s;
  let out = s;
  while (out.length && enc.encode(out + "…").length > max) out = out.slice(0, -1);
  return out + "…";
}

async function sendOne(admin: any, d: AppDevice, n: PushRow, renewed = false): Promise<{ status: number; reason?: string }> {
  const text = pushText(n, d.strings || {}, d.lang || "en", d.tz);
  const payload = {
    aps: { alert: { title: cut(text.title, 400), body: cut(text.body, 1800) }, sound: "default", "thread-id": n.type },
    notif: n.id ?? null,
  };
  const host = d.env === "production" ? "https://api.push.apple.com" : "https://api.sandbox.push.apple.com";
  const headers: Record<string, string> = {
    "authorization": `bearer ${await providerToken(admin, renewed)}`,
    "apns-topic": TOPIC,
    "apns-push-type": "alert",
    "apns-priority": "10",
    "apns-expiration": String(Math.floor(Date.now() / 1000) + 86400),
    "content-type": "application/json",
  };
  if (n.id) headers["apns-collapse-id"] = "pt-notif-" + n.id;
  const res = await fetch(`${host}/3/device/${d.token}`, { method: "POST", headers, body: JSON.stringify(payload) });
  if (res.ok) {
    await res.body?.cancel();
    return { status: res.status };
  }
  let reason = "";
  try { reason = (await res.json()).reason || ""; } catch { /* no body */ }
  // A token kept from before a key change, or one Apple calls stale: once more with a new one.
  if (res.status === 403 && !renewed && (reason === "ExpiredProviderToken" || reason === "InvalidProviderToken")) {
    return sendOne(admin, d, n, true);
  }
  return { status: res.status, reason };
}

// 410, and a token Apple does not know for this app, mean the phone has gone
// (app deleted, notifications refused, token replaced): its row goes too.
export async function deliverApp(admin: any, devices: AppDevice[], n: PushRow) {
  return await Promise.all(devices.map(async (d) => {
    try {
      const r = await sendOne(admin, d, n);
      if (r.status === 410 || (r.status === 400 && (r.reason === "BadDeviceToken" || r.reason === "DeviceTokenNotForTopic"))) {
        await admin.from("app_push_devices").delete().eq("id", d.id);
        return { app: d.id, status: r.status, reason: r.reason, gone: true };
      }
      if (r.status === 200) {
        await admin.from("app_push_devices").update({ last_success_at: new Date().toISOString() }).eq("id", d.id);
      }
      return { app: d.id, status: r.status, reason: r.reason };
    } catch (e) {
      return { app: d.id, status: 0, reason: String(e).slice(0, 300) };
    }
  }));
}
