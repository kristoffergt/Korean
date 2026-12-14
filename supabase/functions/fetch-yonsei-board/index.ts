// Edge Function: server-side fetch + parse of the public Yonsei GSIS
// "Official Notices" board, replacing the r.jina.ai reader-proxy the client
// used previously (see index.html's fetchYonseiBoards()).
//
// No auth required: the board itself is public and unauthenticated, and this
// function does no writes -- it only proxies+parses a public page. Deployed
// with verify_jwt disabled for that reason.

import {
  extractEventWhen,
  type EventWhen,
  GSIS_BOARD_URLS,
  parseUnivEventListHtml,
  parseUnivEventViewHtml,
  parseUnivNoticeRss,
  parseUnivNoticeViewHtml,
  parseYonseiArticleHtml,
  parseYonseiBoardHtml,
  parseYonseiCalendarHtml,
  UNIV_EVENT_LIST_URL,
  UNIV_EVENT_VIEW_URL,
  UNIV_NOTICE_BASE,
  UNIV_NOTICE_RSS_URL,
  YONSEI_BOARD_URL,
  YONSEI_CALENDAR_URL,
} from "./parse.ts";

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

  // ?board= picks another source (14 Dec 2026). Without it every answer
  // below is the Official Notices board's, exactly as before, because the
  // live site, the notice emails and the course list sync call it that way.
  const board = params.get("board") || "";
  if (board) return await otherSource(board, params, CORS_HEADERS);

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

// ---- The other sources (?board=) ----
//
//   news, events    GSIS News and Events (boards2_01) and External Events
//                   (boards3_01): ?board=X&limit=N, &article=N, &article=N&file=M
//                   like the notices, plus &when=N,N,... (up to 20 article
//                   numbers) for each post's event date, time and place,
//                   read from the post itself (extractEventWhen).
//   notices         the same as no board at all.
//   uevents         Yonsei University's event calendar: &limit=N (events on
//                   now or coming, plus past ones, 10 a page), &article=SEQ.
//   unotices        Yonsei University notices (board 58) by RSS: &limit=N,
//                   &article=N, &article=N&file=M (a file of that notice).
// Nothing here is stored or sends a notification.
const JSON_HEADERS = { "Content-Type": "application/json" };
const whenCache = new Map<string, { at: number; when: EventWhen | null }>();
const WHEN_TTL_MS = 6 * 3600 * 1000;

function json(body: unknown, cors: Record<string, string>, maxAge = 0): Response {
  const headers: Record<string, string> = { ...cors, ...JSON_HEADERS };
  if (maxAge) headers["Cache-Control"] = `public, max-age=${maxAge}`;
  return new Response(JSON.stringify(body), { headers });
}

async function getText(url: string, init: RequestInit = {}): Promise<string> {
  const res = await fetch(url, { ...init, headers: { "User-Agent": UA, ...(init.headers || {}) } });
  if (!res.ok) throw new Error(`upstream status ${res.status}`);
  return await res.text();
}

async function passFile(url: string, cors: Record<string, string>): Promise<Response> {
  const up = await fetch(url, { headers: { "User-Agent": UA } });
  if (!up.ok || !up.body) return new Response("not found", { status: 404, headers: cors });
  const type = (up.headers.get("Content-Type") || "").split(";")[0].trim().toLowerCase();
  if (!INLINE_TYPES.includes(type)) {
    await up.body.cancel();
    return new Response("not viewable", { status: 415, headers: cors });
  }
  const size = Number(up.headers.get("Content-Length") || "0");
  if (size > MAX_FILE_BYTES) {
    await up.body.cancel();
    return new Response("too large", { status: 413, headers: cors });
  }
  const out: Record<string, string> = {
    ...cors,
    "Content-Type": type,
    "Content-Disposition": "inline",
    "Cache-Control": "public, max-age=3600",
    "X-Content-Type-Options": "nosniff",
  };
  if (size) out["Content-Length"] = String(size);
  return new Response(up.body, { headers: out });
}

function listLimit(params: URLSearchParams, fallback: number, max: number): number {
  const n = parseInt(params.get("limit") || "", 10);
  return Number.isFinite(n) && n > 0 ? Math.min(n, max) : fallback;
}

async function eventWhenFor(boardUrl: string, no: string): Promise<EventWhen | null> {
  const key = boardUrl + "|" + no;
  const hit = whenCache.get(key);
  if (hit && Date.now() - hit.at < WHEN_TTL_MS) return hit.when;
  const html = await getText(`${boardUrl}?mode=view&articleNo=${no}`);
  const a = parseYonseiArticleHtml(html, no, boardUrl);
  const when = a ? extractEventWhen(a.html, a.title, a.date ? a.date.replace(/\./g, "-") : null) : null;
  if (whenCache.size > 2000) whenCache.clear();
  whenCache.set(key, { at: Date.now(), when });
  return when;
}

async function otherSource(board: string, params: URLSearchParams, cors: Record<string, string>): Promise<Response> {
  const article = params.get("article") || "";
  const file = params.get("file") || "";
  if (article && !/^\d{1,10}$/.test(article)) return new Response("bad article", { status: 400, headers: cors });
  if (file && !/^\d{1,10}$/.test(file)) return new Response("bad file", { status: 400, headers: cors });
  const gsis = GSIS_BOARD_URLS[board];
  try {
    if (gsis) {
      if (article && file) return await passFile(`${gsis}?mode=download&articleNo=${article}&attachNo=${file}`, cors);
      if (article) {
        const a = parseYonseiArticleHtml(await getText(`${gsis}?mode=view&articleNo=${article}`), article, gsis);
        const out = a && board !== "notices"
          ? { ...a, when: extractEventWhen(a.html, a.title, a.date ? a.date.replace(/\./g, "-") : null) }
          : a;
        return json({ article: out, error: !a }, cors, 300);
      }
      const whenList = params.get("when");
      if (whenList !== null) {
        const nos = [...new Set(whenList.split(",").filter((n) => /^\d{1,10}$/.test(n)))].slice(0, 20);
        const when: Record<string, EventWhen | null> = {};
        // Four at a time, so a page of posts is not twenty requests at once.
        for (let i = 0; i < nos.length; i += 4) {
          await Promise.all(nos.slice(i, i + 4).map(async (no) => {
            try { when[no] = await eventWhenFor(gsis, no); } catch { /* left out: the site asks again later */ }
          }));
        }
        return json({ when }, cors, 1800);
      }
      const limit = listLimit(params, 50, 1000);
      const items = parseYonseiBoardHtml(await getText(`${gsis}?mode=list&articleLimit=${limit}`), limit, gsis)
        .map((it) => ({ ...it, no: (/articleNo=(\d+)/.exec(it.link) || [])[1] || "" }));
      return json({ items, error: items.length === 0 }, cors, 300);
    }
    if (board === "uevents") {
      if (file) return new Response("not found", { status: 404, headers: cors });
      if (article) {
        const a = parseUnivEventViewHtml(await getText(`${UNIV_EVENT_VIEW_URL}?artclSeq=${article}`), article);
        return json({ article: a, error: !a }, cors, 600);
      }
      // Events on now or coming first, then past ones, newest first.
      const pastPages = Math.min(8, Math.max(1, Math.ceil(listLimit(params, 30, 80) / 10)));
      const form = (closed: string, page: number) =>
        getText(UNIV_EVENT_LIST_URL, {
          method: "POST",
          headers: { "Content-Type": "application/x-www-form-urlencoded" },
          body: new URLSearchParams({ siteId: "sc", page: String(page), srchCloseFilter: closed }).toString(),
        });
      const pages = await Promise.all([form("", 1), ...Array.from({ length: pastPages }, (_, i) => form("Y", i + 1))]);
      const seen = new Set<string>();
      const items = pages.flatMap((h) => parseUnivEventListHtml(h)).filter((it) => !seen.has(it.no) && seen.add(it.no));
      items.sort((a, b) => (b.when?.start || "").localeCompare(a.when?.start || ""));
      return json({ items, error: items.length === 0 }, cors, 1800);
    }
    if (board === "unotices") {
      if (article) {
        const html = await getText(`${UNIV_NOTICE_BASE}${article}/artclView.do`);
        if (file) {
          // Only a file this notice lists, so this is no open door onto the board.
          if (!html.includes(`/bbs/sc/58/${file}/download.do`)) return new Response("not found", { status: 404, headers: cors });
          return await passFile(`${UNIV_NOTICE_BASE}${file}/download.do`, cors);
        }
        const a = parseUnivNoticeViewHtml(html, article);
        return json({ article: a, error: !a }, cors, 300);
      }
      const limit = listLimit(params, 50, 100);
      const items = parseUnivNoticeRss(await getText(`${UNIV_NOTICE_RSS_URL}?row=${limit}`), limit);
      return json({ items, error: items.length === 0 }, cors, 300);
    }
    return new Response("bad board", { status: 400, headers: cors });
  } catch (err) {
    console.error("fetch-yonsei-board", board, err);
    return json(article ? { article: null, error: true } : { items: [], error: true }, cors);
  }
}
