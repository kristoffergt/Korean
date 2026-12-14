// Edge Function: this week's menus at the Sinchon campus restaurants.
//
// Kristoffer, 14 Dec: "a 학생식당/Food tab as well under Yonsei, where it shows
// all the menus, updating when I'm on the site". Yonsei publishes the whole
// week (Monday to Sunday of the current week) for every restaurant on one
// public page, as JSON in an inline script (`var weekData = [...]`):
// https://www.yonsei.ac.kr/ysdiet/ytop/list.do (robots.txt does not list
// /ysdiet/). This function reads that page, keeps the Sinchon campus (cls
// "sc"), turns the HTML bits into text and dates the days.
//
// Answers { week: 'YYYY-MM-DD' (that Monday, Seoul), days: [{ date, places:
// [{ name, hours, info, lines: [{ name, items: [{ name, price, meals }] }] }]
// }] }. An item's name is Korean, then English on a second line when the
// page gives one; meals is the page's three-letter flag (breakfast, lunch,
// dinner: O or X). The answer is kept here for 30 minutes and the browser
// may keep it 30 minutes, so Yonsei's page is read at most a few times an hour.
//
// No auth and no writes: it proxies a public page. Deployed with verify_jwt
// off, and only this site may call it from a browser.
//
// DISH NAMES IN THE READER'S LANGUAGE (15 Dec, his decision with Welcome
// Korea): ?lang=<site language> adds to each item { ko, en, t, tf, dish }.
// ko/en are the Korean part and Yonsei's own English; t is the name in that
// language: Welcome Korea's menu dictionary first (our own copy: menu-core.ts
// here, the dictionary as i18n/menu-dictionary.json on the site, read once
// per start), then for what it does not read whole Welcome Korea's endpoint
// (server to server, secret MENU_SHARE_KEY; answers counted on the shared
// miss list), and Yonsei's English only where both say nothing. tf says
// where t came from (dictionary | ai | machine | yonsei). Without the key,
// or while the endpoint answers 503/401, only the dictionary and Yonsei's
// English are used. Counter names (the lines: 탕맛기픈, 공통메뉴) are never
// sent: they are few, fixed and mostly names, and the page names them from
// its own table (Welcome Korea's ask, 15 Dec). Taking a new bundle: replace
// menu-core.ts and i18n/menu-dictionary.json whole (never edit them), push,
// redeploy.
import { createMenuReader } from "./menu-core.ts";

const SRC = "https://www.yonsei.ac.kr/ysdiet/ytop/list.do";
const ALLOWED_ORIGINS = ["https://kristoffergt.com", "https://www.kristoffergt.com"];
function corsFor(req: Request): Record<string, string> {
  const origin = req.headers.get("Origin") || "";
  const ok = ALLOWED_ORIGINS.includes(origin) || /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin);
  return ok
    ? {
      "Access-Control-Allow-Origin": origin,
      "Access-Control-Allow-Methods": "GET, OPTIONS",
      "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
      "Vary": "Origin",
    }
    : { "Vary": "Origin" };
}

// The array after `var weekData =`, matched bracket by bracket (strings may
// hold brackets).
function weekData(html: string): unknown[] | null {
  const at = html.indexOf("var weekData");
  if (at < 0) return null;
  const start = html.indexOf("[", at);
  if (start < 0) return null;
  let depth = 0, inStr = false, esc = false;
  for (let i = start; i < html.length; i++) {
    const c = html[i];
    if (inStr) {
      if (esc) esc = false;
      else if (c === "\\") esc = true;
      else if (c === '"') inStr = false;
    } else if (c === '"') inStr = true;
    else if (c === "[") depth++;
    else if (c === "]") {
      depth--;
      if (depth === 0) {
        try { return JSON.parse(html.slice(start, i + 1)); } catch { return null; }
      }
    }
  }
  return null;
}

const ENT: Record<string, string> = { "&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": '"', "&#39;": "'" };
function text(h: unknown): string {
  return String(h ?? "")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<[^>]+>/g, "")
    .replace(/&nbsp;|&amp;|&lt;|&gt;|&quot;|&#39;/g, (m) => ENT[m])
    .split("\n").map((l) => l.replace(/[ \t ]+/g, " ").trim()).join("\n")
    .replace(/\n{3,}/g, "\n\n")
    .trim();
}

// Monday of this week in Seoul, as YYYY-MM-DD, and the days after it.
function seoulMonday(): Date {
  const now = new Date(Date.now() + 9 * 3600 * 1000);
  const d = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  const dow = (d.getUTCDay() + 6) % 7;
  d.setUTCDate(d.getUTCDate() - dow);
  return d;
}
const iso = (d: Date) => d.toISOString().slice(0, 10);

type Item = { name?: string; price?: string; time?: string };
type OutItem = { name: string; price: string; meals: string; ko: string; en: string; t?: string; tf?: string; dish?: string };
type OutLine = { name: string; items: OutItem[] };
type OutDay = { date: string; places: { name: string; hours: string; info: string; lines: OutLine[] }[] };

// "계란탕\nEgg Drop Soup", "라면  Ramen", "치즈사리 Add ( Cheese)": the
// Korean part and Yonsei's English. A line with no Hangul is all English.
const HANGUL = /[\uac00-\ud7a3]/;
function splitName(raw: string): { ko: string; en: string } {
  const parts = raw.split("\n").map((x) => x.trim()).filter(Boolean);
  if (parts.length > 1) return { ko: parts[0], en: parts.slice(1).join(" ") };
  const one = parts[0] || "";
  if (!HANGUL.test(one)) return { ko: "", en: one };
  const m = /^(.*?[\uac00-\ud7a3)\]][^A-Za-z]*?)\s+([A-Za-z].*)$/.exec(one);
  return m ? { ko: m[1].trim(), en: m[2].trim() } : { ko: one, en: "" };
}
const readKey = (ko: string) => ko.replace(/^\[\s*|\s*\]$/g, "").replace(/\s+/g, " ").trim();

// The site's language codes to the dictionary's.
const DICT_LANG: Record<string, string> = {
  en: "en", ko: "ko", ja: "ja", vi: "vi", "zh-Hans": "zh", "zh-Hant": "zh-hant", fr: "fr", de: "de", es: "es", id: "id", ms: "ms",
};
const DICT_URL = "https://kristoffergt.com/i18n/menu-dictionary.json";
const WK_URL = "https://welcomekorea.org/api/menu/read";

type Reading = { names: Record<string, string> | null; dish: string | null };
// deno-lint-ignore no-explicit-any
let reader: any = null;
let readerAt = 0;
async function getReader() {
  if (reader || Date.now() - readerAt < 10 * 60 * 1000) return reader;
  readerAt = Date.now();
  try {
    const res = await fetch(DICT_URL, { signal: AbortSignal.timeout(10000) });
    if (!res.ok) throw new Error("status " + res.status);
    reader = createMenuReader(await res.json(), { typed: true });
  } catch (e) {
    console.error("yonsei-menu dictionary", e);
  }
  return reader;
}
// A line read whole by our copy of the dictionary, or not.
const readings = new Map<string, Reading>();
function readLocal(key: string): Reading {
  const hit = readings.get(key);
  if (hit) return hit;
  let r: Reading = { names: null, dish: null };
  if (reader && key) {
    try {
      const x = reader.readLine(key);
      if (x && (x.kind === "dish" || x.kind === "word" || x.kind === "gloss") && x.names) {
        r = { names: x.names, dish: x.dish?.id || null };
      }
    } catch { /* unread */ }
  }
  if (readings.size > 5000) readings.clear();
  readings.set(key, r);
  return r;
}
// Welcome Korea's answers, per language and line, kept a week (a menu runs a
// week); null answers are asked again after six hours.
const remote = new Map<string, { at: number; said: string | null; from: string | null; dish: string | null }>();
// While the endpoint is not there yet (404 before Welcome Korea's deploy, 503
// without its key, 401, 429), nothing is stored and it is asked again only
// after ten minutes.
let remoteDownUntil = 0;
async function readRemote(keys: string[], lang: string): Promise<void> {
  const key = Deno.env.get("MENU_SHARE_KEY") || "";
  if (!key || lang === "ko") return;
  const now = Date.now();
  if (now < remoteDownUntil) return;
  const want = [...new Set(keys)].filter((k) => {
    const hit = remote.get(lang + "|" + k);
    return !hit || now - hit.at > (hit.said ? 7 * 864e5 : 6 * 3600e3);
  });
  for (let i = 0; i < want.length && i < 300; i += 100) {
    const batch = want.slice(i, i + 100);
    try {
      const res = await fetch(WK_URL, {
        method: "POST",
        headers: { "Content-Type": "application/json", "x-menu-key": key },
        body: JSON.stringify({ lines: batch, to: lang }),
        signal: AbortSignal.timeout(12000),
      });
      if (!res.ok) {
        console.error("yonsei-menu welcomekorea", res.status);
        remoteDownUntil = Date.now() + 10 * 60 * 1000;
        return;
      }
      const body = await res.json();
      for (const l of (body?.lines || []) as { text?: string; said?: string; from?: string; dish?: string }[]) {
        if (!l || typeof l.text !== "string") continue;
        remote.set(lang + "|" + l.text, { at: now, said: l.said || null, from: l.from || null, dish: l.dish || null });
      }
      if (body?.limited) return;
    } catch (e) {
      console.error("yonsei-menu welcomekorea", e);
      remoteDownUntil = Date.now() + 10 * 60 * 1000;
      return;
    }
  }
  if (remote.size > 20000) remote.clear();
}
async function translate(days: OutDay[], lang: string): Promise<OutDay[]> {
  const dl = DICT_LANG[lang] || "en";
  await getReader();
  const ask: string[] = [];
  for (const d of days) for (const p of d.places) for (const l of p.lines) {
    for (const it of l.items) {
      const k = readKey(it.ko);
      if (k && !readLocal(k).names) ask.push(k);
    }
  }
  if (ask.length) await readRemote(ask, lang);
  const said = (k: string) => {
    const loc = readLocal(k);
    if (loc.names && loc.names[dl]) return { t: loc.names[dl], tf: "dictionary", dish: loc.dish };
    const r = remote.get(lang + "|" + k);
    if (r && r.said) return { t: r.said, tf: r.from || "machine", dish: r.dish };
    return null;
  };
  return days.map((d) => ({
    ...d,
    places: d.places.map((p) => ({
      ...p,
      lines: p.lines.map((l) => ({
        ...l,
        items: l.items.map((it) => {
          const k = readKey(it.ko);
          if (lang === "ko" || !k) return it;
          const s = said(k);
          if (s) return { ...it, t: s.t, tf: s.tf, ...(s.dish ? { dish: s.dish } : {}) };
          return it.en ? { ...it, t: it.en, tf: "yonsei" } : it;
        }),
      })),
    })),
  }));
}
type Line = { name?: string; item?: Item[] };
type Place = { name?: string; time?: string; info?: string; type?: Line[] };
type Campus = { cls?: string; refectory?: Place[] };

let cache: { at: number; week: string; days: OutDay[] } | null = null;

Deno.serve(async (req) => {
  const cors = corsFor(req);
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  const headers = { ...cors, "Content-Type": "application/json", "Cache-Control": "public, max-age=1800" };
  const lang = new URL(req.url).searchParams.get("lang") || "";
  const answer = async (week: string, days: OutDay[]) =>
    new Response(JSON.stringify({ week, days: lang && DICT_LANG[lang] ? await translate(days, lang) : days }), { headers });
  if (cache && Date.now() - cache.at < 30 * 60 * 1000) return await answer(cache.week, cache.days);
  let html = "";
  try {
    const res = await fetch(SRC, {
      headers: { "User-Agent": "Mozilla/5.0 (compatible; kristoffergt.com menu reader)" },
      signal: AbortSignal.timeout(15000),
    });
    if (!res.ok) throw new Error("status " + res.status);
    html = await res.text();
  } catch (e) {
    return new Response(JSON.stringify({ error: "fetch", detail: String(e) }), { status: 502, headers: { ...cors, "Content-Type": "application/json" } });
  }
  const week = weekData(html);
  if (!Array.isArray(week)) {
    return new Response(JSON.stringify({ error: "parse" }), { status: 502, headers: { ...cors, "Content-Type": "application/json" } });
  }
  const mon = seoulMonday();
  const days: OutDay[] = week.slice(0, 7).map((day, i) => {
    const d = new Date(mon); d.setUTCDate(mon.getUTCDate() + i);
    const sc = (Array.isArray(day) ? day as Campus[] : []).find((c) => c && c.cls === "sc");
    const places = (sc?.refectory || []).map((p) => ({
      name: text(p.name),
      hours: text(p.time),
      info: text(p.info),
      lines: (p.type || []).map((l) => ({
        name: text(l.name).replace(/\s*\n\s*/g, " "),
        items: (l.item || []).map((it) => {
          const name = String(it.name ?? "").split("\n").map((s) => s.trim()).filter(Boolean).join("\n");
          return {
            name,
            ...splitName(name),
            price: String(it.price ?? "").trim(),
            meals: /^[OX]{3}$/.test(String(it.time ?? "")) ? String(it.time) : "",
          };
        }).filter((it) => it.name),
      })).filter((l) => l.items.length),
    }));
    return { date: iso(d), places };
  });
  cache = { at: Date.now(), week: iso(mon), days };
  return await answer(iso(mon), days);
});
