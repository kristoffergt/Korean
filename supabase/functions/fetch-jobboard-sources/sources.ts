// Readers for the job board's outside sources: jobs open to international
// students in Korea, from public feeds that allow being read by a program.
// Dependency-free (no Deno APIs, no imports), so the same file runs under
// node for a dry run and inside the edge function.
//
// Each reader returns the postings it found, or throws; a thrown reader
// leaves that source's rows exactly as they were (see index.ts).
//
// What is kept is only what a listing shows: title, organisation, place,
// dates, type and the link to the posting on its own site. Descriptions are
// never copied (Study in Korea carries Saramin's postings: link out only).

export type SourceKey = "sik" | "gcf" | "mofa" | "undp" | "ivi" | "gggi" | "uncareers";

export type ExternalJob = {
  source: SourceKey;
  sourceId: string;
  link: string;
  title: string;
  company: string | null;
  location: string | null;
  industry: string;
  type: string;
  datePosted: string; // YYYY-MM-DD
  deadline: string | null; // YYYY-MM-DD
};

type Fetcher = (url: string, init?: RequestInit) => Promise<Response>;

// One ordinary browser identity and one request at a time with a short pause
// between pages: these are small public sites, and a daily read should look
// like one person paging through them.
const UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36";
const PAUSE_MS = 400;
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));

async function getText(f: Fetcher, url: string, init: RequestInit = {}): Promise<string> {
  const headers = { "User-Agent": UA, "Accept-Language": "en-US,en;q=0.9,ko;q=0.8", ...(init.headers || {}) };
  const res = await f(url, { ...init, headers });
  if (!res.ok) throw new Error(`${res.status} from ${new URL(url).host}`);
  return await res.text();
}
async function getJson(f: Fetcher, url: string, init: RequestInit = {}): Promise<any> {
  const text = await getText(f, url, { ...init, headers: { Accept: "application/json", ...(init.headers || {}) } });
  return JSON.parse(text);
}

const NAMED: Record<string, string> = { lt: "<", gt: ">", quot: '"', apos: "'", nbsp: " ", amp: "&", "#39": "'" };
export function decode(s: string): string {
  return s
    .replace(/&#x([0-9a-f]+);/gi, (_, h) => { const c = parseInt(h, 16); return c > 0 && c <= 0x10ffff ? String.fromCodePoint(c) : ""; })
    .replace(/&#(\d+);/g, (_, d) => { const c = Number(d); return c > 0 && c <= 0x10ffff ? String.fromCodePoint(c) : ""; })
    .replace(/&(lt|gt|quot|apos|nbsp|amp);/gi, (m, n) => NAMED[n.toLowerCase()] ?? m);
}
export function clean(s: string | null | undefined): string {
  return decode(String(s ?? "").replace(/<[^>]+>/g, " ")).replace(/[\u200B-\u200D\uFEFF]/g, "").replace(/\s+/g, " ").trim();
}
function isoDay(s: string | null | undefined): string | null {
  const m = String(s ?? "").match(/(\d{4})-(\d{2})-(\d{2})/);
  if (!m) return null;
  const y = Number(m[1]);
  // 1970-01-01 is Study in Korea's "no closing date"; 9999 is others' "open until filled".
  if (y < 2000 || y > 2100) return null;
  return `${m[1]}-${m[2]}-${m[3]}`;
}
const MONTHS: Record<string, string> = {
  jan: "01", feb: "02", mar: "03", apr: "04", may: "05", jun: "06",
  jul: "07", aug: "08", sep: "09", oct: "10", nov: "11", dec: "12",
};
// RFC 822 dates ("Tue, 01 Dec 2026 0:00:00 GMT"), read by hand: no time zone shift.
function rssDay(s: string): string | null {
  const m = s.match(/(\d{1,2})\s+([A-Za-z]{3})\w*\s+(\d{4})/);
  if (!m) return null;
  const mon = MONTHS[m[2].toLowerCase()];
  return mon ? `${m[3]}-${mon}-${m[1].padStart(2, "0")}` : null;
}
// The day the given instant falls on in Korea (UTC+9, no daylight saving).
function kstDay(iso: string | null | undefined): string | null {
  if (!iso) return null;
  const t = Date.parse(iso);
  if (isNaN(t)) return isoDay(iso);
  return new Date(t + 9 * 3600 * 1000).toISOString().slice(0, 10);
}

// The board's Type column, in the CDC board's own words where one fits, so
// the existing Type filter and its translations keep working.
export function typeFrom(text: string): string {
  const t = text.toLowerCase();
  if (/\binterns?(hip)?\b|인턴/.test(t)) return "Intern";
  if (/full[- ]?time|정규직|regular|staff/.test(t)) return "Full-Time Job";
  if (/part[- ]?time|파트타임|아르바이트/.test(t)) return "Part-Time Job";
  if (/consult|contract|계약|temporary|fixed[- ]term/.test(t)) return "Contract";
  return "Full-Time Job";
}
const INTL_ORG = "International Organization"; // a CDC industry the site already translates

// ---------------------------------------------------------------- Study in Korea
// NIIED's job list, filtered to postings open to visa holders. Two boards
// feed it: KOWORK and Saramin's KoMate. Its categories come in Korean (KOWORK)
// or English (KoMate); the Korean ones are put in KoMate's English words so
// the Industry filter does not list the same field twice.
const SIK_CATEGORY_EN: Record<string, string> = {
  "마케팅/광고": "Marketing / PR / Research", "마케팅": "Marketing / PR / Research", "광고": "Marketing / PR / Research",
  "영업/cs": "Sales / Customer Service", "영업": "Sales / Customer Service", "cs": "Sales / Customer Service",
  "생산": "Production / Manufacturing / Facilities", "제조": "Production / Manufacturing / Facilities",
  "연구·r&d": "Education / Languages / Research", "연구": "Education / Languages / Research", "교육": "Education / Languages / Research",
  "번역/통역": "Education / Languages / Research", "통역/번역": "Education / Languages / Research",
  "it/개발": "IT / Development", "개발": "IT / Development", "it": "IT / Development",
  "디자인": "Design", "무역/물류": "Trade / Logistics", "물류": "Trade / Logistics", "무역": "Trade / Logistics",
  "경영/사무": "Admin / HR / General Affairs", "사무": "Admin / HR / General Affairs", "인사": "Admin / HR / General Affairs",
  "회계/재무": "Finance / Accounting / Banking", "금융": "Finance / Accounting / Banking",
  "서비스": "Service / Others", "기타": "Service / Others", "미디어": "Media / Culture / Arts",
  "건설": "Construction / Architecture / Engineering",
};
function sikIndustry(eng: string | null, kor: string | null): string {
  const first = String(eng || kor || "").split(",")[0].trim();
  if (!first) return "Service / Others";
  if (/[a-z]/i.test(first) && !/[가-힣]/.test(first)) return first;
  const key = first.toLowerCase();
  if (SIK_CATEGORY_EN[key]) return SIK_CATEGORY_EN[key];
  for (const part of key.split(/[\/·,]/)) if (SIK_CATEGORY_EN[part.trim()]) return SIK_CATEGORY_EN[part.trim()];
  return "Service / Others";
}
// KOMATE (Saramin's site for foreign job seekers, most Study in Korea rows)
// has no closing date for some postings and passes a stand-in instead:
// 2033-01-01 is its "채용시 마감" (closes when filled) and 2033-12-31 its
// "상시 채용" (always hiring), as its own pages say (8 Dec 2026). Those
// rows get no deadline.
const SIK_NO_CLOSING_DATE = new Set(["2033-01-01", "2033-12-31"]);
function sikDeadline(closeDt: string | null | undefined): string | null {
  const day = isoDay(closeDt);
  return day && SIK_NO_CLOSING_DATE.has(day) ? null : day;
}
export async function fetchStudyInKorea(f: Fetcher): Promise<ExternalJob[]> {
  const out: ExternalJob[] = [];
  const seen = new Set<string>();
  let total = Infinity;
  for (let page = 1; page <= 120 && (page - 1) * 9 < total; page++) {
    if (page > 1) await sleep(PAUSE_MS);
    const j = await getJson(f, `https://www.studyinkorea.go.kr/work/getAllJobsList.do?page=${page}&attrVisa=true`);
    if (typeof j?.totalCount === "number") total = j.totalCount;
    const list: any[] = Array.isArray(j?.list) ? j.list : [];
    if (list.length === 0) break;
    for (const x of list) {
      if (x.statCd && x.statCd !== "ING") continue;
      const id = String(x.matchKey || `${x.platformCd}_${x.originId}`);
      const link = String(x.detailUrl || "");
      const title = clean(x.title);
      if (!id || seen.has(id) || !/^https:\/\//.test(link) || !title) continue;
      seen.add(id);
      out.push({
        source: "sik",
        sourceId: id,
        link,
        title,
        company: clean(x.companyName) || null,
        location: clean(x.locationName || x.attrLocationVal) || null,
        industry: sikIndustry(x.jobCategoryEng, x.jobCategoryKor),
        type: typeFrom(String(x.employmentTypeEng || x.employmentType || "")),
        datePosted: isoDay(x.createDt) || isoDay(x.updateDt) || new Date().toISOString().slice(0, 10),
        deadline: sikDeadline(x.closeDt),
      });
    }
  }
  if (total !== Infinity && out.length < total * 0.5) throw new Error(`Study in Korea: read ${out.length} of ${total}`);
  return out;
}

// ------------------------------------------------- Oracle Recruiting (GCF, UNDP)
async function fetchOracle(f: Fetcher, host: string, finder: string): Promise<any[]> {
  const url = `https://${host}/hcmRestApi/resources/latest/recruitingCEJobRequisitions?onlyData=true&expand=requisitionList.secondaryLocations&finder=findReqs;${finder},limit=100,sortBy=POSTING_DATES_DESC`;
  const j = await getJson(f, url);
  const item = j?.items?.[0];
  if (!item || !Array.isArray(item.requisitionList)) throw new Error(`${host}: no requisition list`);
  return item.requisitionList;
}
function oracleDeadline(x: any): string | null {
  return isoDay(x.PostingEndDate) || isoDay(x.ExternalPostedEndDate);
}

export async function fetchGcf(f: Fetcher): Promise<ExternalJob[]> {
  const out: ExternalJob[] = [];
  const reqs = await fetchOracle(f, "iaayou.fa.ocs.oraclecloud.com", "siteNumber=CX_1001");
  for (const x of reqs) {
    const title = clean(x.Title);
    if (!x.Id || !title) continue;
    out.push({
      source: "gcf",
      sourceId: `req-${x.Id}`,
      link: `https://iaayou.fa.ocs.oraclecloud.com/hcmUI/CandidateExperience/en/sites/CX_1001/job/${encodeURIComponent(x.Id)}`,
      title,
      company: "Green Climate Fund",
      location: clean(x.PrimaryLocation).replace(/, Korea, Republic of$/i, "") || "Incheon",
      industry: INTL_ORG,
      type: typeFrom(title),
      datePosted: isoDay(x.PostedDate) || new Date().toISOString().slice(0, 10),
      deadline: oracleDeadline(x),
    });
  }
  // Consultancies sit on a separate SuccessFactors board with an RSS feed.
  await sleep(PAUSE_MS);
  const xml = await getText(f, "https://jobs.consultant.greenclimate.fund/services/rss/job/?locale=en_US&keywords=");
  for (const item of xml.match(/<item>[\s\S]*?<\/item>/g) || []) {
    const rawTitle = clean((item.match(/<title>(?:<!\[CDATA\[)?([\s\S]*?)(?:\]\]>)?<\/title>/) || [])[1]);
    const link = decode((item.match(/<link>([\s\S]*?)<\/link>/) || [])[1] || "").trim();
    const id = (link.match(/\/(\d{6,})\//) || [])[1];
    if (!rawTitle || !id) continue;
    // "Liaison Officer for Iraq (Remote (Remote), KR)": the bracket is the place.
    const placeM = rawTitle.match(/^(.*)\s\(([^()]*(?:\([^()]*\))?[^()]*)\)$/);
    const title = placeM ? placeM[1].trim() : rawTitle;
    const place = placeM ? placeM[2].replace(/\s*\([^)]*\)/g, "").replace(/,\s*KR$/, "").trim() : null;
    out.push({
      source: "gcf",
      sourceId: `consultant-${id}`,
      link: link.replace(/\?.*$/, ""),
      title,
      company: "Green Climate Fund",
      location: place || null,
      industry: INTL_ORG,
      type: "Contract",
      datePosted: rssDay((item.match(/<pubDate>([\s\S]*?)<\/pubDate>/) || [])[1] || "") || new Date().toISOString().slice(0, 10),
      deadline: null,
    });
  }
  return out;
}

export async function fetchUndp(f: Fetcher): Promise<ExternalJob[]> {
  // locationId 300000000440728 = Republic of Korea on UNDP's Oracle site
  // (jobs.undp.org itself disallows robots; this is the board behind it).
  const reqs = await fetchOracle(f, "estm.fa.em2.oraclecloud.com", "siteNumber=CX_1,locationId=300000000440728");
  return reqs
    .filter((x) => /korea/i.test(String(x.PrimaryLocation || "")) || x.PrimaryLocationCountry === "KR")
    .map((x) => ({
      source: "undp" as SourceKey,
      sourceId: `req-${x.Id}`,
      link: `https://estm.fa.em2.oraclecloud.com/hcmUI/CandidateExperience/en/sites/CX_1/job/${encodeURIComponent(x.Id)}`,
      title: clean(x.Title),
      company: "UNDP",
      location: clean(x.PrimaryLocation).replace(/, Republic of Korea$/i, "") || "Seoul",
      industry: INTL_ORG,
      type: typeFrom(clean(x.Title)),
      datePosted: isoDay(x.PostedDate) || new Date().toISOString().slice(0, 10),
      deadline: oracleDeadline(x),
    }))
    .filter((x) => x.title);
}

// ------------------------------------------------------------------ MOFA centre
// The foreign ministry's international-organisation recruitment centre. Its
// notices mix posts in Korea ("[국내]") with posts abroad and with its own
// announcements; only the ones in Korea are kept. The list shows no closing
// date; a "(~12/1)" in the title is read as one.
const MOFA_BASE = "https://unrecruit.mofa.go.kr/new";
function mofaDeadline(title: string, posted: string): string | null {
  const m = title.match(/~\s*(\d{1,2})[\/.](\d{1,2})/);
  if (!m) return null;
  const mm = Number(m[1]), dd = Number(m[2]);
  if (mm < 1 || mm > 12 || dd < 1 || dd > 31) return null;
  let y = Number(posted.slice(0, 4));
  if (mm < Number(posted.slice(5, 7))) y += 1; // posted in December, closes in January
  return `${y}-${String(mm).padStart(2, "0")}-${String(dd).padStart(2, "0")}`;
}
export function parseMofaList(html: string): Array<{ seq: string; title: string; date: string }> {
  const body = (html.match(/<tbody>([\s\S]*?)<\/tbody>/) || [])[1] || "";
  const rows: Array<{ seq: string; title: string; date: string }> = [];
  for (const r of body.match(/<tr[^>]*>[\s\S]*?<\/tr>/g) || []) {
    const seq = (r.match(/goView\('(\d+)'\)/) || [])[1];
    const titleAttr = (r.match(/<a\b[^>]*title="([^"]*)"/) || [])[1];
    const date = (r.match(/<td>\s*(\d{4}-\d{2}-\d{2})\s*<\/td>/) || [])[1];
    if (!seq || titleAttr == null || !date) continue;
    rows.push({ seq, title: clean(titleAttr), date });
  }
  return rows;
}
export async function fetchMofa(f: Fetcher): Promise<ExternalJob[]> {
  const pages = [
    `${MOFA_BASE}/community/notice.jsp?p_page=1`,
    `${MOFA_BASE}/community/notice.jsp?p_page=2`,
    `${MOFA_BASE}/community/notice.jsp?p_page=3`,
    `${MOFA_BASE}/internship/notice.jsp`,
  ];
  const bySeq = new Map<string, ExternalJob>();
  let read = 0;
  for (let i = 0; i < pages.length; i++) {
    if (i > 0) await sleep(PAUSE_MS);
    const rows = parseMofaList(await getText(f, pages[i]));
    read += rows.length;
    for (const r of rows) {
      if (!/\[국내\]/.test(r.title) || bySeq.has(r.seq)) continue;
      const title = r.title.replace(/\[국내\]\s*/g, "").trim();
      bySeq.set(r.seq, {
        source: "mofa",
        sourceId: r.seq,
        link: `${MOFA_BASE}/community/notice_view.jsp?seq=${r.seq}`,
        title,
        company: null,
        location: null,
        industry: INTL_ORG,
        type: /\[인턴십\]|인턴/.test(r.title) ? "Intern" : typeFrom(title),
        datePosted: r.date,
        deadline: mofaDeadline(title, r.date),
      });
    }
  }
  if (read === 0) throw new Error("MOFA: no rows read (layout changed?)");
  return [...bySeq.values()];
}

// -------------------------------------------------------------------------- IVI
// The International Vaccine Institute posts openings as WordPress posts in
// category 30, many outside Korea ("[Based in Kigali]"); only Seoul ones are
// kept. Old posts stay in the category after they close, so anything older
// than IVI_MAX_AGE_DAYS is left out.
const IVI_MAX_AGE_DAYS = 120;
export async function fetchIvi(f: Fetcher): Promise<ExternalJob[]> {
  const j = await getJson(f, "https://www.ivi.int/wp-json/wp/v2/posts?categories=30&per_page=50&_fields=id,date,link,title");
  if (!Array.isArray(j)) throw new Error("IVI: not a list");
  const cutoff = new Date(Date.now() - IVI_MAX_AGE_DAYS * 86400000).toISOString().slice(0, 10);
  const out: ExternalJob[] = [];
  for (const p of j) {
    const title = clean(p?.title?.rendered);
    const day = isoDay(p?.date);
    if (!p?.id || !title || !day || day < cutoff) continue;
    if (!/seoul|korea/i.test(title)) continue;
    out.push({
      source: "ivi",
      sourceId: String(p.id),
      link: String(p.link || `https://www.ivi.int/?p=${p.id}`),
      title: title.replace(/\s*\[based in seoul\]\s*/i, " ").replace(/\s+/g, " ").trim(),
      company: "International Vaccine Institute",
      location: "Seoul",
      industry: INTL_ORG,
      type: typeFrom(title),
      datePosted: day,
      deadline: null,
    });
  }
  return out;
}

// ------------------------------------------------------------------------- GGGI
export async function fetchGggi(f: Fetcher): Promise<ExternalJob[]> {
  const j = await getJson(f, "https://boards-api.greenhouse.io/v1/boards/globalgreengrowthinstitute/jobs");
  if (!Array.isArray(j?.jobs)) throw new Error("GGGI: no jobs list");
  return j.jobs
    .filter((x: any) => /korea|seoul/i.test(String(x?.location?.name || "")))
    .map((x: any) => {
      const empType = (x.metadata || []).find((m: any) => /employment type/i.test(m?.name || ""))?.value || "";
      return {
        source: "gggi" as SourceKey,
        sourceId: String(x.id),
        link: String(x.absolute_url),
        title: clean(x.title),
        company: "Global Green Growth Institute",
        location: /seoul/i.test(x.location.name) ? "Seoul" : clean(x.location.name),
        industry: INTL_ORG,
        type: typeFrom(`${x.title} ${empType}`),
        datePosted: kstDay(x.first_published) || kstDay(x.updated_at) || new Date().toISOString().slice(0, 10),
        deadline: kstDay(x.application_deadline),
      };
    })
    .filter((x: ExternalJob) => x.title && /^https:\/\//.test(x.link));
}

// ------------------------------------------------------------------- UN Careers
// The UN Secretariat's own board. Nothing is posted in Korea most weeks
// (0 on 8 Dec 2026); the reader stays so new ones come in when they appear.
const UN_KOREA = /^(SEOUL|INCHEON|INCHEON CITY|BUSAN|DAEJEON|JEJU)$/i;
export async function fetchUnCareers(f: Fetcher): Promise<ExternalJob[]> {
  const out: ExternalJob[] = [];
  for (let page = 0; page < 6; page++) {
    if (page > 0) await sleep(PAUSE_MS);
    const j = await getJson(f, "https://careers.un.org/api/public/opening/jo/list/filteredV2/en", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ filterConfig: {}, pagination: { page, itemPerPage: 500, sortBy: "startDate", sortDirection: -1 } }),
    });
    const list: any[] = j?.data?.list;
    if (!Array.isArray(list)) throw new Error("UN Careers: no list");
    for (const x of list) {
      const stations: string[] = (x.dutyStation || []).map((d: any) => String(d?.description || "").trim());
      const here = stations.find((s) => UN_KOREA.test(s));
      if (!here || !x.jobId) continue;
      const title = clean(x.postingTitle || x.jobTitle);
      out.push({
        source: "uncareers",
        sourceId: String(x.jobId),
        link: `https://careers.un.org/jobSearchDescription/${encodeURIComponent(x.jobId)}?language=en`,
        title,
        company: clean(x?.dept?.name) || "United Nations",
        location: here.charAt(0) + here.slice(1).toLowerCase(),
        industry: INTL_ORG,
        type: typeFrom(`${title} ${x?.recrttype?.name || ""}`),
        datePosted: kstDay(x.startDate) || new Date().toISOString().slice(0, 10),
        deadline: kstDay(x.endDate),
      });
    }
    const count = Number(j?.data?.count) || 0;
    if ((page + 1) * 500 >= count) break;
  }
  return out;
}

export const SOURCES: Record<SourceKey, (f: Fetcher) => Promise<ExternalJob[]>> = {
  sik: fetchStudyInKorea,
  gcf: fetchGcf,
  mofa: fetchMofa,
  undp: fetchUndp,
  ivi: fetchIvi,
  gggi: fetchGggi,
  uncareers: fetchUnCareers,
};

// A stable row id for the board's bigint primary key, kept apart from the
// CDC board's own article numbers (positive, around 40 000) by being
// negative: FNV-1a 64 of "source:id", cut to 52 bits so it stays an exact
// JavaScript number on the page.
export function externalIdx(source: string, sourceId: string): number {
  let h = 0xcbf29ce484222325n;
  const bytes = new TextEncoder().encode(`${source}:${sourceId}`);
  for (const b of bytes) {
    h ^= BigInt(b);
    h = (h * 0x100000001b3n) & 0xffffffffffffffffn;
  }
  return -Number((h & 0xfffffffffffffn) + 1n);
}
