// Reads Yonsei's library hours page (library.yonsei.ac.kr/local/html/openHours)
// into plain data. Pure: no fetch, no Deno, so a node check can run it.
//
// The page has five tables under <h3 class="guideTit1"> heads:
//   도서관 출입구 개방시간       entrances: building | floor | weekday | weekend/holiday
//   중앙도서관 이용시간          rooms: floor | name | kind | weekday | Saturday | Sunday/holiday
//   연세·삼성 학술정보관 이용시간  the same for the Yonsei-Samsung Library
//   분관 이용시간               branches: "name (where)" | "평일 : ..." lines
//   기타 도서관 이용시간         others, the same shape as the branches
// A room cell reads "09:00~21:00(09:00~18:00)": the hours in term, then in a
// break; a cell without the parentheses is the same in both. "휴실", "휴무"
// and "폐쇄" are closed, "24시간" and "00:00~24:00" all day.
//
// Hours are lists of [from, to] in "HH:MM" ([] = closed, null = the cell
// said something this reader does not know). Names stay Korean, with an
// English name beside them for the rooms we know; an unknown row still comes
// through with its Korean name and a null English one.

export type Range = [string, string];
export type Hours = Range[] | null;
export type TermBreak = { term: Hours; brk: Hours };
export type Room = {
  id: string;
  group: "central" | "samsung" | "branch" | "other";
  building: string;
  building_en: string | null;
  floor: string;
  floor_en: string | null;
  name: string;
  name_en: string | null;
  kind: string;
  wd: TermBreak;
  sat: TermBreak;
  sun: TermBreak;
  // The break hours run to 20:00 in a break's first and last two weeks.
  ext: boolean;
};
export type Entrance = {
  building: string;
  building_en: string | null;
  floor: string;
  floor_en: string | null;
  wd: Hours;
  we: Hours;
};
export type LibraryHours = { entrances: Entrance[]; rooms: Room[]; extendTo: string | null };

const BUILDING_EN: Record<string, string> = {
  "중앙도서관": "Central Library",
  "연세·삼성 학술정보관": "Yonsei-Samsung Library",
  "음악도서관": "Music Library",
  "법학도서관": "Law Library",
  "수학과 도서실": "Mathematics Reading Room",
  "국제학 도서관": "GSIS Library",
};
const NAME_EN: Record<string, string> = {
  "24시열람실": "24-hour Reading Room",
  "인문자료실": "Humanities Collection",
  "사회·역사자료실": "Social Sciences and History Collection",
  "과학기술자료실": "Science and Technology Collection",
  "특수자료실": "Special Collections",
  "국학자료실": "Korean Studies Collection",
  "대학원열람실": "Graduate Reading Room",
  "6층 1열람실": "Reading Room 1",
  "6층 2열람실": "Reading Room 2",
  "Y-Valley/Y-Smart Space": "Y-Valley | Y-Smart Space",
  "Y-Scape": "Y-Scape",
  "Information Commons": "Information Commons",
  "Media Commons": "Media Commons",
  "대열람실": "Main Reading Room",
  "Research Commons": "Research Commons",
  "법학도서관": "Law Library",
  "음악도서관": "Music Library",
  "수학과 도서실": "Mathematics Reading Room",
  "국제학 도서관": "GSIS Library",
};
const WHERE_EN: Record<string, string> = {
  "도서관 정문": "main gate",
  "백양누리 연결": "to Baekyang Nuri",
  "광복관 방향": "Gwangbok Hall side",
  "과학관 방향": "Science Hall side",
  "중도-학술관 연결통로": "passage to the Yonsei-Samsung Library",
  "음악대학 B동 2F": "Music B, 2F",
  "연세·삼성 학술정보관 6층": "Yonsei-Samsung Library, 6F",
  "이과대 과학관 226A호": "Science Hall 226A",
  "새천년관 3층": "New Millennium Hall, 3F",
};

const ENT: Record<string, string> = { "&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": '"', "&#39;": "'", "&middot;": "·" };
function decode(s: string): string {
  return s.replace(/&(nbsp|amp|lt|gt|quot|#39|middot);/g, (m) => ENT[m] || m)
    .replace(/&#(\d+);/g, (_, n) => String.fromCharCode(+n));
}
// A cell's text: footnote marks out, <br> as a new line, spaces folded.
function cellText(html: string): string {
  const s = html
    .replace(/<span\b[^>]*class="[^"]*textBlue[^"]*"[^>]*>[\s\S]*?<\/span>/gi, "")
    .replace(/<br\s*\/?>/gi, "\n")
    .replace(/<\/span>\s*<span\b/gi, "</span><span")
    .replace(/<[^>]+>/g, "");
  return decode(s).split("\n").map((l) => l.replace(/[ \t\u00a0]+/g, " ").trim()).filter(Boolean).join("\n");
}
function rowsOf(tableHtml: string): string[][] {
  const body = (/<tbody\b[^>]*>([\s\S]*?)<\/tbody>/i.exec(tableHtml) || [])[1] || tableHtml;
  const rows: string[][] = [];
  const trRe = /<tr\b[^>]*>([\s\S]*?)<\/tr>/gi;
  let m: RegExpExecArray | null;
  while ((m = trRe.exec(body))) {
    const cells: string[] = [];
    const tdRe = /<td\b[^>]*>([\s\S]*?)<\/td>/gi;
    let c: RegExpExecArray | null;
    while ((c = tdRe.exec(m[1]))) cells.push(cellText(c[1]));
    if (cells.length) rows.push(cells);
  }
  return rows;
}

const pad = (h: string) => (h.length === 1 ? "0" + h : h);
const RANGE_RE = /(\d{1,2}):(\d{2})\s*[~\-]\s*(\d{1,2}):(\d{2})/g;
export function rangesIn(s: string): Range[] {
  const out: Range[] = [];
  let m: RegExpExecArray | null;
  RANGE_RE.lastIndex = 0;
  while ((m = RANGE_RE.exec(s))) out.push([pad(m[1]) + ":" + m[2], pad(m[3]) + ":" + m[4]]);
  return out;
}
export function hoursOf(s: string): Hours {
  const t = String(s || "").trim();
  if (!t) return null;
  if (/휴실|휴무|폐쇄|휴관/.test(t)) return [];
  if (/24\s*시간/.test(t)) return [["00:00", "24:00"]];
  const r = rangesIn(t);
  return r.length ? r : null;
}
// "09:00~21:00(09:00~18:00)" -> term and break.
export function termBreak(s: string): TermBreak {
  const t = String(s || "");
  const p = /^([^(（]*)[(（]([^)）]*)[)）]/.exec(t);
  if (p && rangesIn(p[2]).length) return { term: hoursOf(p[1]), brk: hoursOf(p[2]) };
  const h = hoursOf(t);
  return { term: h, brk: h };
}
// Takes a lunch break out of a day's hours.
function minus(h: Hours, gap: Range | null): Hours {
  if (!h || !gap) return h;
  const out: Range[] = [];
  for (const [a, b] of h) {
    if (gap[1] <= a || gap[0] >= b) { out.push([a, b]); continue; }
    if (gap[0] > a) out.push([a, gap[0]]);
    if (gap[1] < b) out.push([gap[1], b]);
  }
  return out;
}

function floorEn(floor: string): string | null {
  const parts = floor.split("\n").map((x) => x.replace(/^\(|\)$/g, "").trim()).filter(Boolean);
  const en = parts.map((p) => {
    if (WHERE_EN[p]) return WHERE_EN[p];
    let m = /^지하\s*(\d+)\s*층$/.exec(p);
    if (m) return "B" + m[1];
    m = /^(\d+)\s*층$/.exec(p);
    if (m) return m[1] + "F";
    m = /^(\d+)층\s*(.+)$/.exec(p);
    if (m && NAME_EN[p]) return NAME_EN[p];
    return null;
  });
  return en.every(Boolean) ? en.join(", ") : null;
}

// "음악도서관 (음악대학 B동 2F)" + its lines.
function freeTextRoom(group: "branch" | "other", head: string, text: string): Room {
  const hm = /^(.*?)\s*[(（]([^)）]*)[)）]\s*$/.exec(head);
  const name = (hm ? hm[1] : head).trim();
  const where = hm ? hm[2].trim() : "";
  const line = (re: RegExp) => {
    for (const l of text.split("\n")) {
      const m = re.exec(l);
      if (m) return l.slice(m.index + m[0].length).trim();
    }
    return "";
  };
  const wdText = line(/평일\s*[:：]?/);
  const lunchM = /점심\s*시간\s*[(（]?\s*(\d{1,2}:\d{2})\s*[~\-]\s*(\d{1,2}:\d{2})/.exec(text);
  const lunch: Range | null = lunchM ? [pad(lunchM[1].split(":")[0]) + ":" + lunchM[1].split(":")[1], pad(lunchM[2].split(":")[0]) + ":" + lunchM[2].split(":")[1]] : null;
  const brkM = /방학\s*중?\s*[:：]?\s*(\d{1,2}:\d{2}\s*[~\-]\s*\d{1,2}:\d{2})/.exec(wdText);
  const termText = wdText.split(/[(（]\s*방학/)[0];
  let term = hoursOf(termText);
  let brk = brkM ? hoursOf(brkM[1]) : term;
  term = minus(term, lunch);
  brk = minus(brk, lunch);
  const sat = hoursOf(line(/토요일\s*[:：]?/));
  const sun = hoursOf(line(/일요일\s*\/?\s*공휴일\s*[:：]?/) || line(/일요일\s*[:：]?/));
  return {
    id: group + ":" + name,
    group,
    building: name,
    building_en: BUILDING_EN[name] || null,
    floor: where,
    floor_en: where ? (WHERE_EN[where] || null) : null,
    name,
    name_en: NAME_EN[name] || null,
    kind: group === "branch" ? "분관" : "",
    wd: { term, brk },
    sat: { term: sat, brk: sat },
    sun: { term: sun, brk: sun },
    ext: /20:00\s*까지\s*연장/.test(wdText),
  };
}

export function parseLibraryHours(html: string): LibraryHours {
  const out: LibraryHours = { entrances: [], rooms: [], extendTo: null };
  // The page's own rule for a break's first and last two weeks.
  const ext = /방학\s*시작\s*직후\s*2주와\s*종료\s*직전\s*2주[^<]*?(\d{1,2}:\d{2})\s*까지/.exec(html);
  if (ext) out.extendTo = ext[1];
  const parts = html.split(/<h3\b[^>]*class="[^"]*guideTit1[^"]*"[^>]*>/i).slice(1);
  for (const part of parts) {
    const title = cellText(part.slice(0, part.indexOf("</h3>")));
    const tm = /<table\b[\s\S]*?<\/table>/i.exec(part);
    if (!tm) continue;
    const rows = rowsOf(tm[0]);
    if (/출입구/.test(title)) {
      for (const r of rows) {
        if (r.length < 4) continue;
        const building = r[0].replace(/\n/g, " ");
        out.entrances.push({
          building, building_en: BUILDING_EN[building] || null,
          floor: r[1].replace(/\n/g, " "), floor_en: floorEn(r[1]),
          wd: hoursOf(r[2]), we: hoursOf(r[3]),
        });
      }
    } else if (/중앙도서관|학술정보관/.test(title) && !/분관|기타/.test(title)) {
      const group = /중앙도서관/.test(title) ? "central" : "samsung";
      const building = group === "central" ? "중앙도서관" : "연세·삼성 학술정보관";
      for (const r of rows) {
        if (r.length < 6) continue;
        const name = r[1].replace(/\n/g, " ").replace(/\s*\((.*)\)$/, "").trim();
        const wd = termBreak(r[3].replace(/\n/g, ""));
        const kind = r[2].replace(/\n/g, " ");
        out.rooms.push({
          id: group + ":" + r[0] + ":" + name,
          group, building, building_en: BUILDING_EN[building],
          floor: r[0], floor_en: floorEn(r[0]),
          name, name_en: NAME_EN[name] || null, kind,
          wd, sat: termBreak(r[4].replace(/\n/g, "")), sun: termBreak(r[5].replace(/\n/g, "")),
          ext: !!out.extendTo && JSON.stringify(wd.term) !== JSON.stringify(wd.brk) && /자료|분관/.test(kind),
        });
      }
    } else if (/분관|기타/.test(title)) {
      const group = /분관/.test(title) ? "branch" : "other";
      for (const r of rows) {
        if (r.length < 2) continue;
        const room = freeTextRoom(group, r[0].replace(/\n/g, " "), r[1]);
        // The Law Library is both a branch and a row of the Samsung Library's table.
        if (out.rooms.some((x) => x.name === room.name)) continue;
        out.rooms.push(room);
      }
    }
  }
  return out;
}
