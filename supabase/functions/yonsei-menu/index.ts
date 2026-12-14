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
type Line = { name?: string; item?: Item[] };
type Place = { name?: string; time?: string; info?: string; type?: Line[] };
type Campus = { cls?: string; refectory?: Place[] };

let cache: { at: number; body: string } | null = null;

Deno.serve(async (req) => {
  const cors = corsFor(req);
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  const headers = { ...cors, "Content-Type": "application/json", "Cache-Control": "public, max-age=1800" };
  if (cache && Date.now() - cache.at < 30 * 60 * 1000) return new Response(cache.body, { headers });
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
  const days = week.slice(0, 7).map((day, i) => {
    const d = new Date(mon); d.setUTCDate(mon.getUTCDate() + i);
    const sc = (Array.isArray(day) ? day as Campus[] : []).find((c) => c && c.cls === "sc");
    const places = (sc?.refectory || []).map((p) => ({
      name: text(p.name),
      hours: text(p.time),
      info: text(p.info),
      lines: (p.type || []).map((l) => ({
        name: text(l.name).replace(/\s*\n\s*/g, " "),
        items: (l.item || []).map((it) => ({
          name: String(it.name ?? "").split("\n").map((s) => s.trim()).filter(Boolean).join("\n"),
          price: String(it.price ?? "").trim(),
          meals: /^[OX]{3}$/.test(String(it.time ?? "")) ? String(it.time) : "",
        })).filter((it) => it.name),
      })).filter((l) => l.items.length),
    }));
    return { date: iso(d), places };
  });
  const body = JSON.stringify({ week: iso(mon), days });
  cache = { at: Date.now(), body };
  return new Response(body, { headers });
});
