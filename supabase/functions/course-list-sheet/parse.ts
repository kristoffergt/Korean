// Reads the GSIS course schedule sheet (its CSV export) into the rows
// course_listings holds. No network and no database here, so it can be run
// from Node against a saved copy of the sheet.

export type Meeting = { day: string; periods: number[] };
export type Field = { code: string; role: string | null; star?: boolean };
export type Row = {
  code: string; section: string; title: string; prof_en: string; prof_ko: string;
  times: Meeting[]; time_text: string; fields: Field[]; grp: string;
};
export type Listing = { year: number; term: string; rows: Row[]; warnings: string[] };

export function parseCsv(text: string): string[][] {
  const out: string[][] = [];
  let row: string[] = [], cell = "", quoted = false;
  const s = text.replace(/^\uFEFF/, "");
  for (let i = 0; i < s.length; i++) {
    const c = s[i];
    if (quoted) {
      if (c === '"') { if (s[i + 1] === '"') { cell += '"'; i++; } else quoted = false; }
      else cell += c;
    } else if (c === '"') quoted = true;
    else if (c === ",") { row.push(cell); cell = ""; }
    else if (c === "\n") { row.push(cell); out.push(row); row = []; cell = ""; }
    else if (c !== "\r") cell += c;
  }
  if (cell || row.length) { row.push(cell); out.push(row); }
  return out;
}

const clean = (s: unknown) => String(s ?? "").replace(/\s+/g, " ").trim();
const nothing = (s: string) => /^(-+|tba|tbd|n\/a|미정)?$/i.test(s);

// "456" -> [4,5,6], "1011" -> [10,11]: periods run on without commas.
function runOfPeriods(digits: string): number[] | null {
  const go = (i: number, acc: number[]): number[] | null => {
    if (i === digits.length) return acc;
    for (const len of [1, 2]) {
      if (i + len > digits.length || (digits[i] === "0")) continue;
      const n = +digits.slice(i, i + len);
      if (n < 1 || n > 15 || (acc.length && n !== acc[acc.length - 1] + 1)) continue;
      const hit = go(i + len, [...acc, n]);
      if (hit) return hit;
    }
    return null;
  };
  return go(0, []);
}

const DAYS: Record<string, string> = {
  mon: "Mon", tue: "Tue", wed: "Wed", thu: "Thu", fri: "Fri", sat: "Sat", sun: "Sun",
  "월": "Mon", "화": "Tue", "수": "Wed", "목": "Thu", "금": "Fri", "토": "Sat", "일": "Sun",
};

// "Tues.1,2,3", "Mon.10,11 / Thu10,11", "Wed.10,11 / Fri45", "Mon.1-3"
export function parseTimes(text: string): Meeting[] | null {
  const re = /(mon|tue|wed|thu|fri|sat|sun)[a-z]*\.?|[월화수목금토일]/gi;
  const hits = [...text.matchAll(re)];
  const out: Meeting[] = [];
  for (let i = 0; i < hits.length; i++) {
    const day = DAYS[(hits[i][1] || hits[i][0]).toLowerCase()];
    const rest = text.slice(hits[i].index! + hits[i][0].length, i + 1 < hits.length ? hits[i + 1].index! : undefined);
    const range = rest.match(/^\s*(\d{1,2})\s*[~\-\u2013]\s*(\d{1,2})/);
    let periods: number[] = [];
    if (range) for (let p = +range[1]; p <= +range[2] && p <= 15; p++) periods.push(p);
    else {
      for (const part of rest.match(/\d+/g) || []) {
        const n = +part;
        const got = n >= 1 && n <= 15 ? [n] : runOfPeriods(part);
        if (!got) return null;
        periods.push(...got);
      }
      // "12,3" can only be 1,2,3: read again as one run when the order breaks.
      if (periods.some((p, k) => k > 0 && p <= periods[k - 1])) {
        const again = runOfPeriods(rest.replace(/\D/g, ""));
        if (!again) return null;
        periods = again;
      }
    }
    if (!day || !periods.length) return null;
    out.push({ day, periods });
  }
  return out.length ? out : null;
}

export function splitProf(text: string): { en: string; ko: string } {
  const s = clean(text);
  if (nothing(s)) return { en: "", ko: "" };
  const ko = (s.match(/[가-힣]+/g) || []).join(",");
  const en = clean(s.replace(/[가-힣]+/g, " ").replace(/[()]/g, " ").replace(/\s*,\s*/g, ", ").replace(/(,\s*)+/g, ", "))
    .replace(/^[\s,]+|[\s,]+$/g, "");
  return { en: nothing(en) ? "" : en, ko };
}

// "PIC5(main) / PIC1(cross)*": the star marks a listing for students who
// entered before Spring 2027, kept as star: true (the transcript reads it).
export function parseFields(text: string): Field[] {
  return clean(text).split(/\s*\/\s*/).map((part) => {
    const m = clean(part.replace(/\*/g, "")).match(/^(.*?)\s*(?:\((main|cross)\))?$/i);
    let code = clean(m ? m[1] : "").replace(/^([A-Z]+)\s+(\d)$/, "$1$2");
    if (/^electives?$/i.test(code)) code = "ELECTIVE";
    if (/^ksp electives?$/i.test(code)) code = "KSP ELECTIVE";
    if (!code) return null;
    const f: Field = { code, role: m && m[2] ? m[2].toLowerCase() : null };
    if (part.includes("*")) f.star = true;
    return f;
  }).filter((x): x is Field => !!x);
}

// Whether a heading is the one a field's own courses stand under:
// PIC5 and "INTERNATIONAL COOPERATION / PIC 5. EMERGING SECURITY ...".
function headingOf(field: string, grp: string): boolean {
  const sub = grp.split(" / ").pop() || "";
  const m = field.match(/^([A-Z]+)(\d)$/);
  if (m) return new RegExp("^" + m[1] + "\\s*" + m[2] + "\\s*[.:]", "i").test(sub);
  return sub.toUpperCase().startsWith(field.toUpperCase());
}

export function parseSheet(csv: string): Listing | null {
  const lines = parseCsv(csv);
  const warnings: string[] = [];
  const head = lines.slice(0, 15).map((r) => clean(r.join(" "))).join(" ")
    .match(/(20\d\d)\s+(Spring|Summer|Fall|Autumn|Winter)\s+Semester/i);
  if (!head) return null;
  const word = head[2].toLowerCase();
  const term = word === "autumn" ? "fall" : word;

  // The columns by their names, so a column added or moved does no harm.
  const at = lines.findIndex((r) => r.some((c) => /^COURSE\s*No\.?$/i.test(clean(c))) && r.some((c) => /^COURSE\s*TITLE$/i.test(clean(c))));
  if (at < 0) return null;
  const col = (re: RegExp) => lines[at].findIndex((c) => re.test(clean(c)));
  const cCode = col(/^COURSE\s*No\.?$/i), cTitle = col(/^COURSE\s*TITLE$/i), cProf = col(/^PROFESSOR$/i),
    cTime = col(/^TIME$/i), cFields = col(/^FIELDS?$/i);
  if (cProf < 0 || cTime < 0 || cFields < 0) return null;

  const byKey = new Map<string, Row>();
  let top = "", sub = "";
  for (const r of lines.slice(at + 1)) {
    const first = r[cCode] || "";
    const m = clean(first).match(/^([A-Z]{3}\d{4})(?:-(\d{2}))?$/);
    if (!m) {
      if (r.some((c, i) => i !== cCode && clean(c))) { if (clean(first)) warnings.push("Row not read: " + clean(r.join(" | ")).slice(0, 120)); continue; }
      const h = first.match(/^\s*<\s*(.+?)\s*>\s*$/);
      if (h) { top = clean(h[1]); sub = ""; }
      else if (/^(KSP|PIC|ITFM|GS)\b/.test(first)) sub = clean(first);
      continue;
    }
    const title = clean(r[cTitle]);
    // A formula that has not finished loading, or broke: this copy is no good.
    if (r.some((c) => /^(#(REF|N\/A|VALUE|NAME|ERROR|DIV)|Loading\.\.\.)/i.test(clean(c)))) return null;
    if (!title) { warnings.push(m[0] + ": no title"); continue; }
    const time = clean(r[cTime]);
    const times = nothing(time) ? [] : parseTimes(time);
    if (!times) warnings.push(m[0] + ': time not read "' + time + '"');
    const prof = splitProf(r[cProf]);
    const row: Row = {
      code: m[1], section: m[2] || "", title: title.slice(0, 300), prof_en: prof.en.slice(0, 300), prof_ko: prof.ko.slice(0, 300),
      times: times || [], time_text: /^-*$/.test(time) ? "" : time.slice(0, 120), fields: parseFields(r[cFields]),
      grp: (top && sub ? top + " / " + sub : top || sub).slice(0, 200),
    };
    const key = row.code + "-" + row.section;
    const old = byKey.get(key);
    if (!old) { byKey.set(key, row); continue; }
    // Listed again under another field: one course, under its main field's heading.
    for (const f of row.fields) if (!old.fields.some((g) => g.code === f.code)) old.fields.push(f);
    const main = (old.fields.find((f) => f.role === "main") || old.fields[0])?.code;
    if (main && !headingOf(main, old.grp) && headingOf(main, row.grp)) old.grp = row.grp;
    if (!old.times.length && row.times.length) { old.times = row.times; old.time_text = row.time_text; }
    if (!old.prof_en && !old.prof_ko) { old.prof_en = row.prof_en; old.prof_ko = row.prof_ko; }
  }
  return { year: +head[1], term, rows: [...byKey.values()], warnings };
}
