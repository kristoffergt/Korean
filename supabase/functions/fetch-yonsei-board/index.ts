// Edge Function: server-side fetch + parse of the public Yonsei GSIS
// "Official Notices" board, replacing the r.jina.ai reader-proxy the client
// used previously (see index.html's fetchYonseiBoards()).
//
// No auth required: the board itself is public and unauthenticated, and this
// function does no writes -- it only proxies+parses a public page. Deployed
// with verify_jwt disabled for that reason.

import { parseYonseiArticleHtml, parseYonseiBoardHtml, parseYonseiCalendarHtml, YONSEI_BOARD_URL, YONSEI_CALENDAR_URL } from "./parse.ts";

// Only this site may use it from a browser: without that, anyone's page
// could use this function as a free proxy onto Yonsei's server.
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

// Yonsei's server has been observed serving a different (non-list) response
// to requests with no browser-like User-Agent.
const UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36";
const INLINE_TYPES = ["application/pdf", "image/png", "image/jpeg", "image/gif", "image/webp"];
const MAX_FILE_BYTES = 25 * 1024 * 1024;

Deno.serve(async (req: Request) => {
  const CORS_HEADERS = corsFor(req);
  if (req.method === "OPTIONS") {
    return new Response(null, { headers: CORS_HEADERS });
  }

  // One notice, read inside the app: ?article=N gives its title, date, body
  // and file list; ?article=N&file=M passes one of its files through (PDFs
  // and pictures only, which the app draws inline; other files link to
  // Yonsei's own download, which needs no login). Nothing is stored.
  const params = new URL(req.url).searchParams;

  // The GSIS academic calendar: ?calendar=1 gives every dated event on
  // gsis.yonsei.ac.kr's Academic Calendar page (first day of class, add and
  // drop, exam weeks, holidays). The page changes a few times a year.
  if (params.get("calendar")) {
    try {
      const res = await fetch(YONSEI_CALENDAR_URL, { headers: { "User-Agent": UA } });
      if (!res.ok) throw new Error(`upstream status ${res.status}`);
      const events = parseYonseiCalendarHtml(await res.text());
      return new Response(JSON.stringify({ events, error: events.length === 0 }), {
        headers: { ...CORS_HEADERS, "Content-Type": "application/json", "Cache-Control": "public, max-age=21600" },
      });
    } catch (err) {
      console.error("fetch-yonsei-board calendar", err);
      return new Response(JSON.stringify({ events: [], error: true }), {
        status: 200, headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
      });
    }
  }

  const article = params.get("article") || "";
  if (article) {
    if (!/^\d{1,10}$/.test(article)) return new Response("bad article", { status: 400, headers: CORS_HEADERS });
    const file = params.get("file") || "";
    try {
      if (file) {
        if (!/^\d{1,10}$/.test(file)) return new Response("bad file", { status: 400, headers: CORS_HEADERS });
        const up = await fetch(`${YONSEI_BOARD_URL}?mode=download&articleNo=${article}&attachNo=${file}`, { headers: { "User-Agent": UA } });
        if (!up.ok || !up.body) return new Response("not found", { status: 404, headers: CORS_HEADERS });
        const type = (up.headers.get("Content-Type") || "").split(";")[0].trim().toLowerCase();
        if (!INLINE_TYPES.includes(type)) {
          await up.body.cancel();
          return new Response("not viewable", { status: 415, headers: CORS_HEADERS });
        }
        const size = Number(up.headers.get("Content-Length") || "0");
        if (size > MAX_FILE_BYTES) {
          await up.body.cancel();
          return new Response("too large", { status: 413, headers: CORS_HEADERS });
        }
        const out: Record<string, string> = {
          ...CORS_HEADERS,
          "Content-Type": type,
          "Content-Disposition": "inline",
          "Cache-Control": "public, max-age=3600",
          "X-Content-Type-Options": "nosniff",
        };
        if (size) out["Content-Length"] = String(size);
        return new Response(up.body, { headers: out });
      }
      const res = await fetch(`${YONSEI_BOARD_URL}?mode=view&articleNo=${article}`, { headers: { "User-Agent": UA } });
      if (!res.ok) throw new Error(`upstream status ${res.status}`);
      const parsed = parseYonseiArticleHtml(await res.text(), article);
      return new Response(JSON.stringify({ article: parsed, error: !parsed }), {
        headers: { ...CORS_HEADERS, "Content-Type": "application/json", "Cache-Control": "public, max-age=300" },
      });
    } catch (err) {
      console.error("fetch-yonsei-board article", err);
      return new Response(JSON.stringify({ article: null, error: true }), {
        status: 200, headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
      });
    }
  }

  try {
    // articleLimit asks the board's own server for its top N items in one
    // response instead of its default ~10-per-page slice -- confirmed live
    // that it honors this (up to the 478 that currently exist). The caller
    // passes ?limit= sized to whatever it actually needs right now (e.g.
    // just enough for the page it's displaying) rather than this function
    // always requesting everything -- a bigger articleLimit takes
    // meaningfully longer upstream (~0.1s for 10 items vs ~1.7s for 1000),
    // and there's no reason to pay that for history nobody's paging into.
    //
    // article.offset (which the site's own pagination links use) was tried
    // here too, hoping to fetch only a fresh slice when paging deeper
    // instead of re-requesting everything up to that point -- confirmed
    // live that it has NO effect on a plain unauthenticated request (same
    // top items come back regardless of offset), so windowed/incremental
    // fetching isn't available; "ask for the top N" is the only lever.
    const url = new URL(req.url);
    const requestedLimit = parseInt(url.searchParams.get("limit") || "", 10);
    const limit = Number.isFinite(requestedLimit) && requestedLimit > 0
      ? Math.min(requestedLimit, 1000)
      : 50;
    const res = await fetch(`${YONSEI_BOARD_URL}?mode=list&articleLimit=${limit}`, {
      headers: {
        // Yonsei's server has been observed serving a different (non-list)
        // response to requests with no browser-like User-Agent.
        "User-Agent":
          "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36",
      },
    });
    if (!res.ok) throw new Error(`upstream status ${res.status}`);
    const html = await res.text();
    const items = parseYonseiBoardHtml(html, limit);
    return new Response(JSON.stringify({ items, error: items.length === 0 }), {
      headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
    });
  } catch (err) {
    console.error("fetch-yonsei-board", err);
    return new Response(
      JSON.stringify({ items: [], error: true }),
      { status: 200, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
    );
  }
});
