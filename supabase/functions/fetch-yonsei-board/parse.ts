// Parser for the public Yonsei GSIS "Official Notices" board.
//
// Kept in its own dependency-free module (no Deno APIs, no imports) so it can
// be unit-tested against a saved copy of the board HTML outside the edge
// runtime. index.ts does the fetching and serving; this file only turns the
// page's HTML into structured items.
//
// The board renders one <tr> per notice. Pinned rows carry the extra class
// c-board-top-wrap, but their inner markup is identical to regular rows, so
// both are parsed by the same pass. The shape we rely on is:
//
//   <div class="c-board-title-wrap">
//     <a href="?mode=view&articleNo=476279&..." class="c-board-title">
//       <span class="c-board-top-num-m">[공지]</span>   (pinned rows only)
//       [Recruiting]
//       ODAR Assistant
//     </a>
//     <div class="c-board-info-m">
//       <span>국제학대학원</span>
//       <span>2026.08.10</span>
//     </div>
//   </div>
//
// Only the anchor (link + title) and the date that follows it are used. If
// Yonsei changes the board layout, this is the file to retune.

// category is always one of the canonical buckets below (never the raw
// bracket text, and never null) -- untagged notices and unrecognized tags
// both fall back to "General Notice" rather than going uncategorized, so
// every item is always filterable/notifiable by category. subTag is the
// second bracket some Academics notices carry right after the category
// (e.g. "[Academics] [GCC] ...", a course-code marker), kept raw/uncanon-
// icalized since it's just used as an opaque hide/show key, not displayed
// as a colored badge the way category is.
export type BoardItem = {
  title: string;
  link: string;
  date: string;
  category: string;
  subTag: string | null;
};

export const YONSEI_BOARD_CATEGORIES = [
  "Academics",
  "Recruiting",
  "Admission",
  "Event",
  "General Notice",
] as const;

export const YONSEI_BOARD_URL =
  "https://gsis.yonsei.ac.kr/gsis/community/boards1_01.do";

// The other GSIS community boards use the same page template as the
// notices (checked 14 Dec 2026): News and Events (newsletter articles,
// special lectures, colloquia) and External Events (outside webinars,
// symposiums, competitions). "notices" is the board above.
export const GSIS_BOARD_URLS: Record<string, string> = {
  notices: YONSEI_BOARD_URL,
  news: "https://gsis.yonsei.ac.kr/gsis/community/boards2_01.do",
  events: "https://gsis.yonsei.ac.kr/gsis/community/boards3_01.do",
};

// Anchor for one notice. Matched loosely on attribute order so an added
// attribute (target, title, data-*) does not break the match.
const ANCHOR_RE =
  /<a\b[^>]*href="([^"]*mode=view[^"]*)"[^>]*class="[^"]*c-board-title[^"]*"[^>]*>([\s\S]*?)<\/a>/gi;
// The "[공지]" badge that prefixes pinned titles. Dropped from the title
// text; the category tag that follows it ("[Recruiting]", "[Admission]") is
// plain text inside the anchor and is deliberately kept.
const PINNED_BADGE_RE =
  /<span\b[^>]*class="[^"]*c-board-top-num-m[^"]*"[^>]*>[\s\S]*?<\/span>/gi;
const TAG_RE = /<[^>]+>/g;
// Full date from the c-board-info-m block that follows the anchor.
const DATE_FULL_RE = /<span\b[^>]*>\s*(\d{4})\.(\d{2})\.(\d{2})\s*<\/span>/;
// Fallback: the plain YY.MM.DD cell further along the same row.
const DATE_SHORT_RE = /\b\d{2}\.\d{2}\.\d{2}\b/;
// How far past the anchor to look for that date, in characters. One row's
// remaining markup is well under this.
const DATE_LOOKAHEAD = 600;

const NAMED_ENTITIES: Record<string, string> = {
  "&lt;": "<",
  "&gt;": ">",
  "&quot;": '"',
  "&#39;": "'",
  "&apos;": "'",
  "&nbsp;": " ",
};

// &amp; is decoded last so that an escaped entity in the source ("&amp;lt;")
// survives as literal text ("&lt;") instead of being decoded twice.
function decodeEntities(s: string): string {
  return s
    .replace(/&(?:lt|gt|quot|apos|nbsp|#39);/gi, (m) => NAMED_ENTITIES[m.toLowerCase()] ?? m)
    .replace(/&#(\d+);/g, (_, d) => {
      const code = Number(d);
      return code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : "";
    })
    .replace(/&#x([0-9a-f]+);/gi, (_, h) => {
      const code = parseInt(h, 16);
      return code > 0 && code <= 0x10ffff ? String.fromCodePoint(code) : "";
    })
    .replace(/&amp;/gi, "&");
}

// Board hrefs are relative query strings ("?mode=view&articleNo=..."), so
// they only resolve against the board URL, not against the function's origin.
function absolutize(href: string, boardUrl = YONSEI_BOARD_URL): string {
  if (/^https?:\/\//i.test(href)) return href;
  if (href.startsWith("?")) return boardUrl + href;
  if (href.startsWith("/")) return new URL(boardUrl).origin + href;
  return boardUrl + "?" + href.replace(/^[?&]/, "");
}

function cleanTitle(innerHtml: string): string {
  const text = innerHtml.replace(PINNED_BADGE_RE, " ").replace(TAG_RE, " ");
  return decodeEntities(text).replace(/\s+/g, " ").trim();
}

const LEADING_BRACKET_RE = /^\[([^\]]+)\]\s*/;

// Raw bracket text -> canonical category. "[Current]" (seen on Dean's
// Scholarship/financial-aid notices) reads as an academics-adjacent status
// marker, not its own category, so it's folded into Academics. Anything not
// matched here -- an untagged notice, or a future tag Yonsei starts using --
// falls back to "General Notice" rather than left uncategorized.
function canonicalCategory(raw: string | null): string {
  if (!raw) return "General Notice";
  const c = raw.toLowerCase();
  if (/recruit/.test(c)) return "Recruiting";
  if (/academic/.test(c) || /current/.test(c)) return "Academics";
  if (/admission/.test(c)) return "Admission";
  if (/event/.test(c)) return "Event";
  return "General Notice";
}

// Only these second-bracket values are real course-code markers worth
// surfacing as a filterable sub-tag. Everything else seen in that position
// -- "RA Recruitment"/"ODAR"/"Recruiting" (redundant with the Recruiting
// category itself), "CALL FOR PAPERS"/"Announcement"/"Event", one-off
// hirer names ("NOVAsia Magazine is Hiring", "UIC Recruiting"), and a long
// tail of post-specific "updated as of <date>" stamps -- is noise that used
// to flood the sub-tag filter list with entries nobody would ever want to
// filter by. Case-insensitive match; the original casing is kept as the
// displayed/stored value so it lines up with subtags already saved in
// profiles.yonsei_hidden_subtags.
const SUBTAG_ALLOWLIST = new Set(["GCC", "GCSD"]);

// Splits a cleaned title into { category, subTag, title }: the leading
// "[Category]" bracket (if any) becomes the canonical category, a second
// leading bracket right after it (if any) becomes subTag only when it's one
// of SUBTAG_ALLOWLIST's real course-code markers. When it isn't (the common
// case), that bracket's text is folded back into the title instead of being
// discarded -- e.g. "[Academics] [YJIS - CALL FOR PAPERS]" has nothing else
// to show, so dropping the second bracket unconditionally (the old
// behavior) left the title blank.
function splitYonseiTitle(cleaned: string): { category: string; subTag: string | null; title: string } {
  const m1 = cleaned.match(LEADING_BRACKET_RE);
  if (!m1) return { category: canonicalCategory(null), subTag: null, title: cleaned };
  const rest1 = cleaned.slice(m1[0].length);
  const m2 = rest1.match(LEADING_BRACKET_RE);
  if (!m2) return { category: canonicalCategory(m1[1].trim()), subTag: null, title: rest1 };
  const rawSubTag = m2[1].trim();
  const remainder = rest1.slice(m2[0].length);
  if (SUBTAG_ALLOWLIST.has(rawSubTag.toUpperCase())) {
    return { category: canonicalCategory(m1[1].trim()), subTag: rawSubTag, title: remainder };
  }
  return {
    category: canonicalCategory(m1[1].trim()),
    subTag: null,
    title: remainder ? `${rawSubTag} ${remainder}` : rawSubTag,
  };
}

// Dates are normalised to YY.MM.DD, matching what the board's own list column
// shows and what the app rendered before this parser existed.
function dateAfter(html: string, from: number): string {
  const window = html.slice(from, from + DATE_LOOKAHEAD);
  const full = window.match(DATE_FULL_RE);
  if (full) return `${full[1].slice(2)}.${full[2]}.${full[3]}`;
  const short = window.match(DATE_SHORT_RE);
  return short ? short[0] : "";
}

// Yonsei's own list order pins certain notices (recruiting posts, etc.) to
// the top regardless of date, mixed in with the rest in reverse-chronological
// order. We always want newest-first on our side, so the collected items are
// re-sorted by date before being returned; items with an unparsed (empty)
// date are pushed to the end rather than sorted arbitrarily.
function compareDateDesc(a: BoardItem, b: BoardItem): number {
  if (!a.date && !b.date) return 0;
  if (!a.date) return 1;
  if (!b.date) return -1;
  return b.date.localeCompare(a.date);
}

export function parseYonseiBoardHtml(html: string, maxItems = 1000, boardUrl = YONSEI_BOARD_URL): BoardItem[] {
  const items: BoardItem[] = [];
  const seen = new Set<string>();
  ANCHOR_RE.lastIndex = 0;
  let m: RegExpExecArray | null;
  while ((m = ANCHOR_RE.exec(html)) !== null) {
    const link = absolutize(decodeEntities(m[1]), boardUrl);
    const articleNo = link.match(/articleNo=(\d+)/);
    const key = articleNo ? articleNo[1] : link;
    if (seen.has(key)) continue;
    const cleaned = cleanTitle(m[2]);
    if (!cleaned) continue;
    seen.add(key);
    const { category, subTag, title } = splitYonseiTitle(cleaned);
    items.push({ title, link, date: dateAfter(html, ANCHOR_RE.lastIndex), category, subTag });
    if (items.length >= maxItems) break;
  }
  return items.sort(compareDateDesc);
}

// ---- One notice's own page (?mode=view&articleNo=N) ----
//
// The page lays a notice out as a run of <dl class="board-write-box ...">
// boxes: Title (a <span class="category"> then the text), Date, Writer, the
// body (<div class="fr-view"> from the site's editor) and, when there are
// any, Attachments (<a class="file-down-btn <ext>" href="?mode=download&
// articleNo=N&attachNo=M">name</a>). Checked against the live board on
// 9 Dec 2026 (articles 486099, 486693). Only the body keeps its markup; the
// app runs it through DOMPurify before showing it.
export type BoardFile = { no: string; name: string; ext: string };
export type BoardArticle = {
  articleNo: string;
  title: string;
  category: string;
  date: string;
  writer: string;
  html: string;
  files: BoardFile[];
  link: string;
};

function boxText(html: string, label: string): string {
  const re = new RegExp("<dt>\\s*" + label + "\\s*</dt>\\s*<dd>([\\s\\S]*?)</dd>", "i");
  const m = re.exec(html);
  return m ? m[1] : "";
}

// Relative image and link addresses in the body point at Yonsei's site.
function absolutizeBody(html: string, boardUrl = YONSEI_BOARD_URL): string {
  return html.replace(/\b(src|href)="(?!https?:|mailto:|tel:|data:|#)([^"]*)"/gi, (_m, attr, url) =>
    `${attr}="${absolutize(url.replace(/&amp;/g, "&"), boardUrl)}"`
  );
}

export function parseYonseiArticleHtml(html: string, articleNo: string, boardUrl = YONSEI_BOARD_URL): BoardArticle | null {
  const titleInner = boxText(html, "Title");
  if (!titleInner) return null;
  const catM = /<span\b[^>]*class="[^"]*category[^"]*"[^>]*>([\s\S]*?)<\/span>/i.exec(titleInner);
  const category = catM ? decodeEntities(catM[1].replace(TAG_RE, "")).replace(/^\s*\[|\]\s*$/g, "").trim() : "";
  const title = decodeEntities(titleInner.replace(/<span\b[^>]*class="[^"]*category[^"]*"[^>]*>[\s\S]*?<\/span>/i, " ").replace(TAG_RE, " "))
    .replace(/\s+/g, " ").trim();
  const dateM = /<dd>\s*(\d{4}\.\d{2}\.\d{2})\s*<\/dd>/.exec(html);
  const writer = decodeEntities(boxText(html, "Writer").replace(TAG_RE, " ")).replace(/\s+/g, " ").trim();
  // The body runs from the editor's block to the end of its own box, which
  // is where the next box (Attachments) or the end of the notice begins.
  let body = "";
  const start = html.indexOf('<div class="fr-view">');
  if (start >= 0) {
    // A notice pasted from another notice carries that page's own boxes
    // (<dl class="board-write-box"> inside the editor's block), which cut
    // the body to nothing (16 Dec: the 2025 Spring and Summer library
    // assistant posts). The block ends at its own closing </div>, found by
    // counting; the old marks stay the fallback.
    let end = -1;
    {
      const tagRe = /<(\/?)div\b[^>]*>/gi;
      tagRe.lastIndex = start;
      let depth = 0, m: RegExpExecArray | null;
      while ((m = tagRe.exec(html))) {
        depth += m[1] ? -1 : 1;
        if (depth === 0) { end = m.index + m[0].length; break; }
      }
    }
    if (end < 0) end = html.indexOf('<dl class="board-write-box', start);
    if (end < 0) end = html.indexOf('<div class="board-btn', start);
    if (end < 0) end = Math.min(html.length, start + 200000);
    body = html.slice(start, end).replace(/<\/dd>\s*<\/dl>\s*$/i, "").trim();
    body = body.replace(/<script\b[\s\S]*?<\/script>/gi, "").replace(/<style\b[\s\S]*?<\/style>/gi, "");
    body = absolutizeBody(body, boardUrl);
  }
  const files: BoardFile[] = [];
  const fileRe = /<a\b[^>]*class="file-down-btn\s*([a-z0-9]*)"[^>]*href="[^"]*attachNo=(\d+)[^"]*"[^>]*>([\s\S]*?)<\/a>/gi;
  let fm: RegExpExecArray | null;
  while ((fm = fileRe.exec(html))) {
    const name = decodeEntities(fm[3].replace(TAG_RE, " ")).replace(/\s+/g, " ").trim();
    if (name && !files.some((f) => f.no === fm![2])) files.push({ no: fm[2], name, ext: (fm[1] || "").toLowerCase() });
  }
  return {
    articleNo,
    title,
    category,
    date: dateM ? dateM[1] : "",
    writer,
    html: body,
    files,
    link: `${boardUrl}?mode=view&articleNo=${articleNo}`,
  };
}

// ---- The GSIS academic calendar ----
//
// gsis.yonsei.ac.kr/gsis/academics/calender.do (their spelling) shows one
// panel per academic year ("2027 Spring & Fall Semester"), each a table of
// months. A month's first row carries the month cell ("2027.1" + "January",
// later just "2" + "February"; a "2028.1" inside the 2027 panel starts the
// next calendar year), then each row is a day or a range and what happens:
//
//   <tr><td rowspan="2"><h3>2027.1</h3><h3>January</h3></td>
//       <td><h3 style="...color:#ff0000;">1</h3></td>
//       <td><h3 style="...color:#ff0000;">New Year's Day (Public Holiday)</h3></td></tr>
//   <tr><td><h3>11 ~ Feb. 22</h3></td><td><h3>Application for Returning</h3></td></tr>
//
// Red rows are public holidays. Both panels list the January and February
// between them, so the same event can come twice; it is kept once.
export const YONSEI_CALENDAR_URL = "https://gsis.yonsei.ac.kr/gsis/academics/calender.do";
export type CalendarEvent = { start: string; end: string | null; title: string; holiday: boolean };

const MONTHS: Record<string, number> = {
  jan: 1, feb: 2, mar: 3, apr: 4, may: 5, jun: 6, jul: 7, aug: 8, sep: 9, oct: 10, nov: 11, dec: 12,
};

function isoDay(y: number, m: number, d: number): string | null {
  const t = new Date(Date.UTC(y, m - 1, d));
  if (t.getUTCFullYear() !== y || t.getUTCMonth() !== m - 1 || t.getUTCDate() !== d) return null;
  return `${y}-${String(m).padStart(2, "0")}-${String(d).padStart(2, "0")}`;
}

export function parseYonseiCalendarHtml(html: string): CalendarEvent[] {
  const out: CalendarEvent[] = [];
  const seen = new Set<string>();
  const panelRe = /<div class="gsis-year-panel" id="gsis-panel-(\d{4})">([\s\S]*?)<\/table>/g;
  let pm: RegExpExecArray | null;
  while ((pm = panelRe.exec(html))) {
    let year = Number(pm[1]);
    let month = 0;
    const rowRe = /<tr>([\s\S]*?)<\/tr>/g;
    let rm: RegExpExecArray | null;
    while ((rm = rowRe.exec(pm[2]))) {
      const cells = [...rm[1].matchAll(/<td\b[^>]*>([\s\S]*?)<\/td>/g)].map((c) => c[1]);
      if (cells.length < 2) continue;
      const texts = (cell: string) =>
        [...cell.matchAll(/<h3\b[^>]*>([\s\S]*?)<\/h3>/g)].map((h) => decodeEntities(h[1].replace(TAG_RE, " ")).replace(/\s+/g, " ").trim());
      if (cells.length >= 3) {
        const head = texts(cells[0]);
        const ym = /^(\d{4})\.(\d{1,2})$/.exec(head[0] || "");
        if (ym) { year = Number(ym[1]); month = Number(ym[2]); }
        else if (/^\d{1,2}$/.test(head[0] || "")) month = Number(head[0]);
        cells.shift();
      }
      if (!month) continue;
      const when = texts(cells[0])[0] || "";
      const title = texts(cells[1]).join(" ").trim();
      const dm = /^(\d{1,2})(?:\s*~\s*(?:([A-Za-z]{3})[a-z]*\.?\s*)?(\d{1,2}))?$/.exec(when);
      if (!dm || !title) continue;
      const start = isoDay(year, month, Number(dm[1]));
      let end: string | null = null;
      if (dm[3]) {
        const em = dm[2] ? MONTHS[dm[2].toLowerCase()] : month;
        if (!em) continue;
        end = isoDay(em < month ? year + 1 : year, em, Number(dm[3]));
      }
      if (!start) continue;
      const key = start + "|" + title.toLowerCase();
      if (seen.has(key)) continue;
      seen.add(key);
      out.push({ start, end, title: title.slice(0, 200), holiday: /color:\s*#ff0000/i.test(rm[1]) || /\(public holiday\)|substitute holiday/i.test(title) });
    }
  }
  return out.sort((a, b) => a.start.localeCompare(b.start));
}

// ---- When and where an event happens (the GSIS event boards) ----
//
// Neither GSIS event board has a date field: the date is a labelled line in
// the post ("Date: Thursday, November 12, 2026", "Time: 6:00 PM - 8:00 PM",
// "Venue: ...", "일시: 2026년 11월 28일(토) 10:30~17:00", "장소: ...",
// "기간: 2026년 11월 30일(월) ~ 12월 2일(수)") or in brackets in the title
// ("(Tue, July 21, 14:00 to 16:00)"). Only those are read: a date somewhere
// in a sentence is as likely a deadline or a report of a past talk. A date
// before the post's own date is a report, not an event, and is dropped. A
// time given in another time zone (EST, CET) is dropped too; its date stays.
export type EventWhen = {
  start: string; // YYYY-MM-DD
  end: string | null;
  time: string | null; // HH:MM, 24 h, Korea time
  endTime: string | null;
  place: string | null;
};

const MORE_ENTITIES: Record<string, string> = {
  ndash: "\u2013", mdash: "\u2014", rarr: "\u2192", larr: "\u2190", middot: "\u00b7", bull: "\u2022",
  rsquo: "\u2019", lsquo: "\u2018", ldquo: "\u201c", rdquo: "\u201d", hellip: "\u2026", tilde: "~",
  sim: "~", times: "\u00d7", lowast: "*",
};

function htmlLines(html: string): string[] {
  const text = html
    .replace(/<(script|style)\b[\s\S]*?<\/\1>/gi, " ")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<\/(p|div|li|tr|h\d|dd|dt|td|th|ul|ol|table)>/gi, "\n")
    .replace(TAG_RE, " ")
    .replace(/&([a-z]+);/gi, (m, n) => MORE_ENTITIES[n.toLowerCase()] ?? m);
  return decodeEntities(text)
    .split(/\n/)
    .map((l) => l.replace(/[\u00a0\s]+/g, " ").trim().replace(/^[-\u2022\u00b7*\u25b6\u25a0\u25a1\u25cb\u25cf\u25c6\u25c7\u203b>\u2023\u2043\u2219o\s]+(?=\S)/, "").trim())
    .filter(Boolean);
}

const MONTH_RE = "(jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\\.?";
const DASH = "(?:~|\u301c|\uff5e|\u2013|\u2014|-|\\bto\\b|\\bthrough\\b|\\buntil\\b)";

type DayHit = { y: number | null; m: number; d: number; at: number; len: number };

// The first date in s: 2026. 11. 9. | 2026-11-09 | 2026년 11월 9일 |
// November 12, 2026 | 12 November 2026 | 11월 24일 | 12/22(화).
function firstDay(s: string): DayHit | null {
  const hits: DayHit[] = [];
  const push = (m: RegExpExecArray | null, f: (m: RegExpExecArray) => [number | null, number, number]) => {
    if (!m) return;
    const [y, mo, d] = f(m);
    if (mo >= 1 && mo <= 12 && d >= 1 && d <= 31) hits.push({ y, m: mo, d, at: m.index, len: m[0].length });
  };
  push(/(\d{4})\s*[.\-\/\ub144]\s*(\d{1,2})\s*[.\-\/\uc6d4]\s*(\d{1,2})(?!\d)\s*[.\uc77c]?/.exec(s), (m) => [+m[1], +m[2], +m[3]]);
  push(new RegExp("\\b" + MONTH_RE + "\\s+(\\d{1,2})(?:st|nd|rd|th)?\\b(?!\\s*:)(?:\\s*\\([^)]*\\))?(?:,?\\s*(\\d{4}))?", "i").exec(s),
    (m) => [m[3] ? +m[3] : null, MONTHS[m[1].slice(0, 3).toLowerCase()], +m[2]]);
  push(new RegExp("\\b(\\d{1,2})(?:st|nd|rd|th)?\\s+" + MONTH_RE + ",?(?:\\s*(\\d{4}))?", "i").exec(s),
    (m) => [m[3] ? +m[3] : null, MONTHS[m[2].slice(0, 3).toLowerCase()], +m[1]]);
  push(/(\d{1,2})\s*\uc6d4\s*(\d{1,2})\s*\uc77c/.exec(s), (m) => [null, +m[1], +m[2]]);
  push(/(?<![\d.:])(\d{1,2})\s*[\/.]\s*(\d{1,2})\.?\s*(?=\()/.exec(s), (m) => [null, +m[1], +m[2]]);
  if (!hits.length) return null;
  hits.sort((a, b) => a.at - b.at || b.len - a.len);
  return hits[0];
}

function dayIso(y: number, m: number, d: number): string | null {
  return isoDay(y, m, d);
}

function addDays(iso: string, n: number): string {
  const t = new Date(iso + "T00:00:00Z");
  t.setUTCDate(t.getUTCDate() + n);
  return t.toISOString().slice(0, 10);
}

// A date without a year belongs to the post's year, or the next one when
// that would put it well before the post (a January event posted in December).
function withYear(h: DayHit, ref: string | null): string | null {
  if (h.y) return dayIso(h.y, h.m, h.d);
  const refY = ref ? Number(ref.slice(0, 4)) : new Date().getUTCFullYear();
  const iso = dayIso(refY, h.m, h.d);
  if (iso && ref && iso < addDays(ref, -30)) return dayIso(refY + 1, h.m, h.d);
  return iso;
}

const TIME_SRC = "(\uc624\uc804|\uc624\ud6c4)?\\s*(?<![\\d.:])(\\d{1,2})(?::(\\d{2})|\\s*\uc2dc(?:\\s*(\\d{1,2})\\s*\ubd84)?)?(?![\\d.])\\s*(a\\.?m\\.?|p\\.?m\\.?)?(?![a-z])";
const TIME_RE = new RegExp(TIME_SRC, "i");
// A bare "10" is not a time: it needs minutes, \uc2dc, or am/pm.
function timeHit(s: string): RegExpExecArray | null {
  const re = new RegExp(TIME_SRC, "gi");
  let m: RegExpExecArray | null;
  while ((m = re.exec(s))) {
    if (m[3] || /\uc2dc/.test(m[0]) || m[5]) return m;
    if (re.lastIndex === m.index) re.lastIndex++;
  }
  return null;
}
const FOREIGN_TZ_RE = /\b(EST|EDT|PST|PDT|CST|CDT|CET|CEST|GMT|UTC|BST|ET|PT|JST|ICT|IST)\b|\ub3d9\ubd80|\uc11c\ubd80|\ud604\uc9c0\s*\uc2dc\uac04|local time/i;

function hhmm(h: number, mi: number): string | null {
  if (h > 23 || mi > 59) return null;
  return String(h).padStart(2, "0") + ":" + String(mi).padStart(2, "0");
}

// "10:00-11:00 AM", "6:00 PM - 8:00 PM", "14:00 to 16:00", "오전 9:00-오후 1:35", "14시 30분".
function readTimes(s: string): { time: string | null; endTime: string | null } {
  if (FOREIGN_TZ_RE.test(s) && !/\bKST\b|\ud55c\uad6d\s*\uc2dc\uac04/i.test(s)) return { time: null, endTime: null };
  const a = timeHit(s);
  if (!a) return { time: null, endTime: null };
  const rest = s.slice(a.index + a[0].length);
  const dm = new RegExp("^\\s*" + DASH + "\\s*").exec(rest);
  const b = dm ? TIME_RE.exec(rest.slice(dm[0].length)) : null;
  const okB = b && b.index === 0 && (b[3] || /\uc2dc/.test(b[0]) || b[5]) ? b : null;
  const half = (x: RegExpExecArray | null) => {
    if (!x) return "";
    if (x[1]) return x[1] === "\uc624\ud6c4" ? "pm" : "am";
    if (x[5]) return x[5].toLowerCase().startsWith("p") ? "pm" : "am";
    return "";
  };
  const to24 = (x: RegExpExecArray, hf: string) => {
    let h = Number(x[2]);
    const mi = Number(x[3] || x[4] || 0);
    if (hf === "pm" && h < 12) h += 12;
    if (hf === "am" && h === 12) h = 0;
    return hhmm(h, mi);
  };
  const ha = half(a), hb = half(okB);
  let start = to24(a, ha || (hb && okB && Number(a[2]) <= Number(okB[2]) ? hb : ""));
  const end = okB ? to24(okB, hb || ha) : null;
  if (start && end && end < start && !ha && hb === "pm") start = to24(a, "");
  return { time: start, endTime: end && start && end > start ? end : null };
}

// One date (or a range) and its times out of a labelled value.
function readWhen(value: string, ref: string | null): { start: string; end: string | null; time: string | null; endTime: string | null } | null {
  const a = firstDay(value);
  if (!a) return null;
  const start = withYear(a, ref);
  if (!start) return null;
  let end: string | null = null;
  let after = value.slice(a.at + a.len);
  const dm = new RegExp("^\\s*(?:\\([^)]*\\)\\s*)?(?:\\d{1,2}:\\d{2}\\s*(?:a\\.?m\\.?|p\\.?m\\.?)?\\s*)?" + DASH + "\\s*").exec(after);
  if (dm) {
    const rest = after.slice(dm[0].length);
    const b = firstDay(rest);
    if (b && b.at <= 4) {
      const by = b.y ? b : { ...b, y: Number(start.slice(0, 4)) };
      let e = withYear(by, null);
      if (e && e < start && !b.y) e = dayIso(Number(start.slice(0, 4)) + 1, b.m, b.d);
      if (e && e > start && e <= addDays(start, 400)) end = e;
      if (end) after = rest.slice(b.at + b.len);
    } else {
      const bare = /^(\d{1,2})(?!\s*[:\uc2dc\d])(?:st|nd|rd|th)?\b/.exec(rest);
      if (bare) {
        const e = dayIso(Number(start.slice(0, 4)), Number(start.slice(5, 7)), Number(bare[1]));
        if (e && e > start) { end = e; after = rest.slice(bare[0].length); }
      }
    }
  }
  // Times are read from what is left once the dates are taken out.
  const t = readTimes(value.slice(0, a.at) + " " + after);
  return { start, end, ...t };
}

const DATE_LABEL_RE = /^(?:\d+[.)]\s*)?(?:event\s+)?(date\s*(?:&|and|\/)\s*time|date|when|schedule|\uc77c\s*\uc2dc|\ud589\uc0ac\s*\uc77c\uc2dc|\ud589\uc0ac\s*\uae30\uac04|\ud589\uc0ac\s*\uc77c\uc815|\uc77c\s*\uc815|\uae30\s*\uac04|\ub0a0\s*\uc9dc)\s*[:\uff1a]\s*(.+)$/i;
const TIME_LABEL_RE = /^(?:\d+[.)]\s*)?(time|\uc2dc\s*\uac04)\s*[:\uff1a]\s*(.+)$/i;
const PLACE_LABEL_RE = /^(?:\d+[.)]\s*)?(venue|location|place|where|\uc7a5\s*\uc18c|\ud589\uc0ac\s*\uc7a5\uc18c)\s*[:\uff1a]\s*(.+)$/i;
const FORMAT_LABEL_RE = /^(?:\d+[.)]\s*)?(format|\ud615\s*\uc2dd|\ubc29\s*\uc2dd|\uc9c4\ud589\s*\ubc29\uc2dd)\s*[:\uff1a]\s*(.+)$/i;
const ONLINE_RE = /online|zoom|webex|teams|youtube|webinar|\uc628\ub77c\uc778|\uc720\ud29c\ube0c/i;

function cleanPlace(s: string): string | null {
  const p = s.replace(/\s*(\ud83d[\s\S]|\(map\)|\uc9c0\ub3c4\s*\ubcf4\uae30)\s*$/i, "").replace(/\s+/g, " ").trim();
  if (!p || /^(tba|tbd|\ubbf8\uc815|\ucd94\ud6c4\s*\uacf5\uc9c0)|\ucc38\uc870$|\ucc38\uace0$/i.test(p)) return null;
  return p.length > 120 ? p.slice(0, 117).trim() + "..." : p;
}

// postDate is the post's own date (YYYY-MM-DD) when known.
export function extractEventWhen(bodyHtml: string, title: string, postDate: string | null): EventWhen | null {
  const lines = htmlLines(bodyHtml);
  let when: ReturnType<typeof readWhen> = null;
  let place: string | null = null;
  let online: string | null = null;
  let timeLine: string | null = null;
  for (const line of lines.slice(0, 400)) {
    let m: RegExpExecArray | null;
    if (!when && (m = DATE_LABEL_RE.exec(line))) when = readWhen(m[2], postDate);
    else if (!timeLine && (m = TIME_LABEL_RE.exec(line))) timeLine = m[2];
    else if (!place && (m = PLACE_LABEL_RE.exec(line))) place = cleanPlace(m[2]);
    else if (!online && (m = FORMAT_LABEL_RE.exec(line)) && ONLINE_RE.test(m[2])) online = cleanPlace(m[2]);
  }
  if (!when) {
    for (const pm of title.matchAll(/\(([^)]{4,80})\)/g)) {
      if (/^\s*~/.test(pm[1])) continue;
      when = readWhen(pm[1], postDate);
      if (when) break;
    }
  }
  if (!when) return null;
  if (!when.time && timeLine) Object.assign(when, readTimes(timeLine));
  if (postDate && (when.end || when.start) < addDays(postDate, -1)) return null;
  return { ...when, place: place || online };
}

// "26.12.07" (the list's date) -> "2026-12-07".
export function listDateIso(d: string): string | null {
  const m = /^(\d{2})\.(\d{2})\.(\d{2})$/.exec(d || "");
  return m ? `20${m[1]}-${m[2]}-${m[3]}` : null;
}

// ---- Yonsei University's own event calendar (행사일정) ----
//
// www.yonsei.ac.kr/eventCldr/sc/artclList.do answers a form POST with one
// card per event: <p class="eventDate">2026.05.15 ~ 2027.03.31</p>,
// <p class="eventTit"><strong>title</strong>, then eventInfoWrap boxes for
// place (행사장소), department (행사담당부서), categories and format. Each
// card opens with jf_viewArtcl('sc', '<seq>', ...); the event's own page is
// artclView.do?artclSeq=<seq> and also gives the times and a description.
// srchCloseFilter '' lists events running now or coming, 'Y' past ones
// (10 a page). Checked 14 Dec 2026.
export const UNIV_ORIGIN = "https://www.yonsei.ac.kr";
export const UNIV_EVENT_LIST_URL = UNIV_ORIGIN + "/eventCldr/sc/artclList.do";
export const UNIV_EVENT_VIEW_URL = UNIV_ORIGIN + "/eventCldr/sc/artclView.do";
export const UNIV_NOTICE_RSS_URL = UNIV_ORIGIN + "/bbs/sc/58/rssList.do";
export const UNIV_NOTICE_BASE = UNIV_ORIGIN + "/bbs/sc/58/";

export type ExtraItem = BoardItem & { no: string; writer?: string; when?: EventWhen | null };

function plain(html: string): string {
  return decodeEntities(html.replace(TAG_RE, " ").replace(/&([a-z]+);/gi, (m, n) => MORE_ENTITIES[n.toLowerCase()] ?? m)).replace(/\s+/g, " ").trim();
}

function infoBox(card: string, label: string): string {
  const re = new RegExp("<dt>\\s*<span[^>]*>\\s*" + label + "\\s*</span>\\s*</dt>\\s*<dd>([\\s\\S]*?)</dd>", "i");
  const m = re.exec(card);
  return m ? m[1] : "";
}

// "2026.05.15 15:00 ~ 2027.03.31 17:00" or "2026.05.15 ~ 2027.03.31" or one day.
function univRange(s: string): { start: string; end: string | null; time: string | null; endTime: string | null } | null {
  const m = /(\d{4})\.(\d{2})\.(\d{2})(?:\s+(\d{1,2}):(\d{2}))?(?:\s*~\s*(?:(\d{4})\.(\d{2})\.(\d{2}))?(?:\s*(\d{1,2}):(\d{2}))?)?/.exec(s);
  if (!m) return null;
  const start = isoDay(+m[1], +m[2], +m[3]);
  if (!start) return null;
  const endDay = m[6] ? isoDay(+m[6], +m[7], +m[8]) : null;
  const time = m[4] ? hhmm(+m[4], +m[5]) : null;
  const endTime = m[9] ? hhmm(+m[9], +m[10]) : null;
  return { start, end: endDay && endDay > start ? endDay : null, time: time === "00:00" && !endTime ? null : time, endTime };
}

export function parseUnivEventListHtml(html: string): ExtraItem[] {
  const out: ExtraItem[] = [];
  const re = /jf_viewArtcl\(\s*'sc'\s*,\s*'(\d+)'[^)]*\)([\s\S]*?)(?=jf_viewArtcl\(|<form\s+name="pageForm"|$)/g;
  let m: RegExpExecArray | null;
  while ((m = re.exec(html))) {
    const card = m[2];
    const tm = /<p class="eventTit">\s*<strong>([\s\S]*?)<\/strong>/i.exec(card);
    const dm = /<p class="eventDate">([\s\S]*?)<\/p>/i.exec(card);
    const title = tm ? plain(tm[1]) : "";
    const range = dm ? univRange(plain(dm[1])) : null;
    if (!title || !range || out.some((o) => o.no === m![1])) continue;
    const place = cleanPlace(plain(infoBox(card, "\ud589\uc0ac\uc7a5\uc18c")));
    const dept = plain(infoBox(card, "\ud589\uc0ac\ub2f4\ub2f9\ubd80\uc11c"));
    out.push({
      no: m[1],
      title,
      link: `${UNIV_EVENT_VIEW_URL}?artclSeq=${m[1]}`,
      date: `${range.start.slice(2, 4)}.${range.start.slice(5, 7)}.${range.start.slice(8, 10)}`,
      category: "Event",
      subTag: null,
      writer: dept,
      when: { start: range.start, end: range.end, time: null, endTime: null, place },
    });
  }
  return out;
}

function liValue(html: string, label: string): string {
  const re = new RegExp("<li[^>]*>\\s*<span[^>]*>\\s*" + label + "\\s*</span>([\\s\\S]*?)</li>", "i");
  const m = re.exec(html);
  return m ? plain(m[1]) : "";
}

function univBody(html: string): string {
  const start = html.indexOf('<div class="txt">');
  if (start < 0) return "";
  let end = html.indexOf('<div class="attachment">', start);
  if (end < 0) end = html.indexOf('<div class="btns">', start);
  if (end < 0) end = Math.min(html.length, start + 200000);
  return html.slice(start + '<div class="txt">'.length, end)
    .replace(/(\s*<\/div>)+\s*$/i, "")
    .replace(/<script\b[\s\S]*?<\/script>/gi, "")
    .replace(/<style\b[\s\S]*?<\/style>/gi, "")
    .replace(/\b(src|href)="(?!https?:|mailto:|tel:|data:|#)([^"]*)"/gi, (_m, attr, url) =>
      `${attr}="${url.startsWith("/") ? UNIV_ORIGIN + url : url}"`)
    .trim();
}

function univTitle(html: string): string {
  const m = /<div class="title">\s*<strong>([\s\S]*?)<\/strong>/i.exec(html);
  return m ? plain(m[1]) : "";
}

export type UnivArticle = BoardArticle & { when?: EventWhen | null; url?: string };

export function parseUnivEventViewHtml(html: string, seq: string): UnivArticle | null {
  const title = univTitle(html);
  if (!title) return null;
  const range = univRange(liValue(html, "\ud589\uc0ac\uc77c\uc815"));
  const box = (label: string) => {
    const m = new RegExp("<dt>\\s*" + label + "\\s*</dt>\\s*<dd>([\\s\\S]*?)</dd>", "i").exec(html);
    return m ? m[1] : "";
  };
  const place = cleanPlace(plain(box("\ud589\uc0ac\uc7a5\uc18c").replace(/<a\b[\s\S]*?<\/a>/gi, " ")));
  const linkM = /href="(https?:\/\/[^"]+)"/i.exec(box("\ud589\uc0ac\ub9c1\ud06c"));
  const linkText = plain(box("\ud589\uc0ac\ub9c1\ud06c"));
  const url = linkM ? linkM[1] : (/^https?:\/\/\S+$/.test(linkText) ? linkText : "");
  const dept = plain(box("\ud589\uc0ac\ub2f4\ub2f9\ubd80\uc11c"));
  return {
    articleNo: seq,
    title,
    category: "Event",
    date: range ? range.start.replace(/-/g, ".") : "",
    writer: dept,
    html: univBody(html),
    files: [],
    link: `${UNIV_EVENT_VIEW_URL}?artclSeq=${seq}`,
    when: range ? { ...range, place } : null,
    url: url || undefined,
  };
}

// ---- Yonsei University notices (공지사항, board 58) ----
//
// rssList.do is a plain RSS 2.0 feed, newest first; ?row=N asks for N items.
// Each item: title (CDATA, ends in a stray "}"), link (/bbs/sc/58/<id>/
// artclView.do), pubDate ("2026-12-14 09:26:19.0"), author (the office).
// The notice's own page has the title, its fields as <li><span>label</span>
// value</li>, the body in <div class="txt"> and files as
// /bbs/sc/58/<fileId>/download.do. Checked 14 Dec 2026.
export function parseUnivNoticeRss(xml: string, maxItems = 100): ExtraItem[] {
  const out: ExtraItem[] = [];
  const re = /<item>([\s\S]*?)<\/item>/g;
  const field = (s: string, tag: string) => {
    const m = new RegExp("<" + tag + ">\\s*(?:<!\\[CDATA\\[([\\s\\S]*?)\\]\\]>|([\\s\\S]*?))\\s*</" + tag + ">", "i").exec(s);
    return m ? (m[1] ?? m[2] ?? "") : "";
  };
  let m: RegExpExecArray | null;
  while ((m = re.exec(xml)) && out.length < maxItems) {
    const title = plain(field(m[1], "title")).replace(/\s*\}\s*$/, "").trim();
    const link = field(m[1], "link").trim();
    const no = /\/bbs\/sc\/58\/(\d+)\/artclView\.do/.exec(link);
    const pd = /(\d{4})-(\d{2})-(\d{2})/.exec(field(m[1], "pubDate"));
    if (!title || !no || out.some((o) => o.no === no[1])) continue;
    out.push({
      no: no[1],
      title,
      link: `${UNIV_NOTICE_BASE}${no[1]}/artclView.do`,
      date: pd ? `${pd[1].slice(2)}.${pd[2]}.${pd[3]}` : "",
      category: "General Notice",
      subTag: null,
      writer: plain(field(m[1], "author")),
    });
  }
  return out.sort(compareDateDesc);
}

export function parseUnivNoticeViewHtml(html: string, no: string): UnivArticle | null {
  const title = univTitle(html);
  if (!title) return null;
  const files: BoardFile[] = [];
  const fre = /<a\b[^>]*href="\/bbs\/sc\/58\/(\d+)\/download\.do"[^>]*>([\s\S]*?)<\/a>/gi;
  let fm: RegExpExecArray | null;
  while ((fm = fre.exec(html))) {
    const name = plain(fm[2]);
    const ext = (/\.([a-z0-9]+)$/i.exec(name) || [])[1] || "";
    if (name && !files.some((f) => f.no === fm![1])) files.push({ no: fm[1], name, ext: ext.toLowerCase() });
  }
  const cls = /<li class="cl">([\s\S]*?)<\/li>/i.exec(html);
  const date = liValue(html, "\uc791\uc131\uc77c");
  return {
    articleNo: no,
    title,
    category: cls ? plain(cls[1].replace(/<span[^>]*>[\s\S]*?<\/span>/i, "")).replace(/^\[|\]$/g, "") : "",
    date: /^\d{4}\.\d{2}\.\d{2}$/.test(date) ? date : "",
    writer: liValue(html, "\uc791\uc131\uc790"),
    html: univBody(html),
    files,
    link: `${UNIV_NOTICE_BASE}${no}/artclView.do`,
  };
}
