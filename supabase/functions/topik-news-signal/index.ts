// Edge Function: weekly Korean news counts for phrases.
//
// The Q54 forecast weights current-affairs topics by a news SPIKE: what
// predicted 전동 킥보드 was that its coverage jumped to ~40 articles a week in
// the six weeks before the exam against its usual ~13, after a run of
// accidents -- not how much it was covered overall. The spike is computed in
// the browser from weekly counts; this function only counts.
//
// It has to be WEEKLY. Google News' Korean RSS samples each search and caps
// it at 100 items, so one search over six weeks returns far fewer articles
// than six one-week searches added up, and that undercount flattened the very
// spike being looked for (measured: x1.55 for 킥보드 one way, x2.78 the other).
//
// ?q=phrase|phrase&w=YYYY-MM-DD,YYYY-MM-DD  (w = week starts; each week is 7
// days from that date). Answers { counts: { phrase: { week: n } } }, n capped
// at 100 by the feed. A failed count is left out so the caller asks again.
//
// No auth and no writes: it proxies public pages. Deployed with verify_jwt
// off, and only this site may call it from a browser.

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

// ?schedule=1: the sittings topik.go.kr lists on its home page (the slides
// at the top right), read from the page's own script, where the server writes
// each one out: name ("한국어능력시험 제109회"), 국내시험일, 국내접수기간,
// 성적발표. The page sends a bare redirect without the timezone cookie its
// own script sets. Answers { exams: [{ kind, n, test, regStart, regEnd,
// results }] } with ISO dates; kind is paper (한국어능력시험), ibt, speaking
// or pilot (the 말하기 trial). Dates are Korean wall-clock days.
const TOPIK_HOME = "https://www.topik.go.kr/TWMAIN/TWMAIN0010.do";
type Exam = { kind: string; n: number; test: string; regStart: string | null; regEnd: string | null; results: string | null };
function ymd(y: number, m: number, d: number) {
  return `${y}-${String(m).padStart(2, "0")}-${String(d).padStart(2, "0")}`;
}
// "2026. 9. 1." -> 2026-09-01; "2026. 9. 1. ~ 9. 7." -> both ends (a second
// year is read when it is written, else it rolls over past December).
function dayOf(s: string): string | null {
  const m = s.match(/(20\d\d)\.\s*(\d{1,2})\.\s*(\d{1,2})/);
  return m ? ymd(+m[1], +m[2], +m[3]) : null;
}
function rangeOf(s: string): [string | null, string | null] {
  const m = s.match(/(20\d\d)\.\s*(\d{1,2})\.\s*(\d{1,2})\.?\s*~\s*(?:(20\d\d)\.\s*)?(\d{1,2})\.\s*(\d{1,2})/);
  if (!m) return [dayOf(s), null];
  const y1 = +m[1], m1 = +m[2], m2 = +m[5];
  const y2 = m[4] ? +m[4] : (m2 < m1 ? y1 + 1 : y1);
  return [ymd(y1, m1, +m[3]), ymd(y2, m2, +m[6])];
}
export function parseTopikHome(html: string): Exam[] {
  const bits = [...html.matchAll(/slideDiv \+= '(.*?)';/g)]
    .map((m) => m[1].replace(/<[^>]*>/g, "").replace(/&nbsp;/g, " ").trim()).filter(Boolean);
  const out: Exam[] = [];
  let cur: (Partial<Exam> & { name: string }) | null = null, field = "";
  const push = () => { if (cur && cur.test && cur.n) out.push({ kind: cur.kind!, n: cur.n, test: cur.test, regStart: cur.regStart ?? null, regEnd: cur.regEnd ?? null, results: cur.results ?? null }); };
  for (const b of bits) {
    const nm = b.match(/제\s*(\d+)\s*회/);
    if (nm) {
      push();
      const kind = /시범/.test(b) ? "pilot" : /말하기/.test(b) ? "speaking" : /IBT/i.test(b) ? "ibt" : /한국어능력시험/.test(b) ? "paper" : "other";
      cur = { name: b, kind, n: +nm[1] };
      field = "";
      continue;
    }
    if (!cur) continue;
    const label = b.replace(/\s+/g, "");
    if (["국내시험일", "국내접수기간", "국외접수기간", "성적발표"].includes(label)) { field = label; continue; }
    if (!/^20\d\d\./.test(b)) continue;
    if (field === "국내시험일" && !cur.test) cur.test = dayOf(b) || undefined;
    else if (field === "국내접수기간" && !cur.regStart) { const [a, z] = rangeOf(b); cur.regStart = a; cur.regEnd = z; }
    else if (field === "성적발표" && !cur.results) cur.results = dayOf(b);
    field = "";
  }
  push();
  const seen = new Set<string>();
  return out.filter((e) => { const k = e.kind + e.n; if (seen.has(k)) return false; seen.add(k); return true; })
    .sort((a, b) => a.test.localeCompare(b.test));
}
async function topikSchedule(): Promise<Exam[] | null> {
  const res = await fetch(TOPIK_HOME, {
    headers: {
      "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36",
      "Cookie": "timezone=Asia/Seoul",
    },
  });
  if (!res.ok) return null;
  const exams = parseTopikHome(await res.text());
  return exams.length ? exams : null;
}

const MAX_PAIRS = 120;
const CONCURRENCY = 8;
const DAY_MS = 86_400_000;
const iso = (t: number) => new Date(t).toISOString().slice(0, 10);

async function weekCount(phrase: string, week: string): Promise<number | null> {
  const from = Date.parse(week + "T00:00:00Z");
  const q = encodeURIComponent(`"${phrase}" after:${week} before:${iso(from + 7 * DAY_MS)}`);
  const res = await fetch(`https://news.google.com/rss/search?q=${q}&hl=ko&gl=KR&ceid=KR:ko`, {
    headers: { "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36" },
  });
  if (!res.ok) return null;
  const xml = await res.text();
  if (!xml.includes("<rss")) return null;
  return (xml.match(/<item>/g) || []).length;
}

Deno.serve(async (req: Request) => {
  const CORS_HEADERS = corsFor(req);
  if (req.method === "OPTIONS") return new Response(null, { headers: CORS_HEADERS });
  try {
    const url = new URL(req.url);
    if (url.searchParams.get("schedule")) {
      const exams = await topikSchedule().catch(() => null);
      return new Response(JSON.stringify(exams ? { exams, at: new Date().toISOString() } : { exams: [], error: true }), {
        headers: { ...CORS_HEADERS, "Content-Type": "application/json", ...(exams ? { "Cache-Control": "public, max-age=21600" } : {}) },
      });
    }
    const phrases = (url.searchParams.get("q") || "")
      .split("|").map((s) => s.trim()).filter((s) => s && s.length <= 40)
      .filter((s, i, a) => a.indexOf(s) === i);
    const weeks = (url.searchParams.get("w") || "")
      .split(",").map((s) => s.trim()).filter((s) => /^\d{4}-\d{2}-\d{2}$/.test(s))
      .filter((s, i, a) => a.indexOf(s) === i);
    const pairs = phrases.flatMap((p) => weeks.map((w) => [p, w] as const)).slice(0, MAX_PAIRS);
    const counts: Record<string, Record<string, number>> = {};
    for (let i = 0; i < pairs.length; i += CONCURRENCY) {
      const batch = pairs.slice(i, i + CONCURRENCY);
      const got = await Promise.all(batch.map(([p, w]) => weekCount(p, w).catch(() => null)));
      batch.forEach(([p, w], k) => {
        if (got[k] === null) return;
        (counts[p] = counts[p] || {})[w] = got[k] as number;
      });
    }
    return new Response(JSON.stringify({ counts, at: new Date().toISOString() }), {
      headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
    });
  } catch (err) {
    console.error("topik-news-signal", err);
    return new Response(JSON.stringify({ counts: {}, error: true }), {
      status: 200, headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
    });
  }
});
