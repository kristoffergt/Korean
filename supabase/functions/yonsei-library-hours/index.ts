// Edge Function: the opening hours of Yonsei's Sinchon libraries.
//
// Kristoffer, 16 Dec: "https://library.yonsei.ac.kr/local/html/openHours and
// then information for all the other libraries" (Yonsei > Libraries). The
// browser cannot read that page itself (no CORS), so this reads it, turns its
// tables into data (parse.ts) and keeps the answer 12 hours here; the
// browser may keep it 12 hours too. The page changes a few times a year.
//
// Answers { at, source, entrances: [...], rooms: [...], extendTo } (see
// parse.ts for the shapes), or { error } with status 502.
//
// No auth and no writes: it proxies a public page. Deployed with verify_jwt
// off, and only this site may call it from a browser.
import { parseLibraryHours } from "./parse.ts";
import { SECTIGO_OV_CA } from "./sectigo-ca.ts";

const SRC = "https://library.yonsei.ac.kr/local/html/openHours";
const TTL_MS = 12 * 3600 * 1000;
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

let cache: { at: number; body: string } | null = null;
// The library's server leaves out its intermediate certificate (sectigo-ca.ts),
// so this one fetch trusts it too; every other root stays as it is.
let client: Deno.HttpClient | undefined;
try { client = Deno.createHttpClient({ caCerts: [SECTIGO_OV_CA] }); } catch (_) { client = undefined; }

Deno.serve(async (req) => {
  const cors = corsFor(req);
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  const headers = { ...cors, "Content-Type": "application/json", "Cache-Control": "public, max-age=43200" };
  if (cache && Date.now() - cache.at < TTL_MS) return new Response(cache.body, { headers });
  let html = "";
  try {
    const res = await fetch(SRC, {
      client,
      headers: { "User-Agent": "Mozilla/5.0 (compatible; kristoffergt.com library hours reader)" },
      signal: AbortSignal.timeout(15000),
    });
    if (!res.ok) throw new Error("status " + res.status);
    html = await res.text();
  } catch (e) {
    // An older answer is better than none while Yonsei's page is down.
    if (cache) return new Response(cache.body, { headers });
    return new Response(JSON.stringify({ error: "fetch", detail: String(e) }), { status: 502, headers: { ...cors, "Content-Type": "application/json" } });
  }
  const data = parseLibraryHours(html);
  if (!data.rooms.length && !data.entrances.length) {
    if (cache) return new Response(cache.body, { headers });
    return new Response(JSON.stringify({ error: "parse" }), { status: 502, headers: { ...cors, "Content-Type": "application/json" } });
  }
  const body = JSON.stringify({ at: new Date().toISOString(), source: SRC, ...data });
  cache = { at: Date.now(), body };
  return new Response(body, { headers });
});
