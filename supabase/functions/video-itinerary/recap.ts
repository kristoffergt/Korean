// The pure parts of video-itinerary: reading a YouTube link, a YouTube
// duration, and checking what Gemini sends back. Nothing here talks to the
// network, so it can be checked on its own (node --experimental-strip-types).
//
// The prompt, the schema and the recap are Welcome Korea's, tuned for
// Gemini 3.5 Flash-Lite on 16 Dec (prompt v2, parts of about 13 minutes run
// in order, merged; its .claude/notes/video-trip/tests-16dec-api.md), so
// both apps read the same recap. Stored as:
// { video_id, video_kind: "itinerary"|"places", title, days_count|null,
//   rows: [ { type: "stop"|"stay"|"activity"|"area"|"getting_there"|"stall",
//     name, name_ko?, near?, city?, day: n|null, optional?, inside?, note? } ] }
// day 0 is an arrival day before Day 1; places videos have day null.
// at_s is asked for (the schema is WK's) but never kept: Flash-Lite's
// times are not to be trusted (117 minutes into a 65-minute video).

export const ROW_TYPES = ["stop", "stay", "activity", "area", "getting_there", "stall"] as const;

// The 11-character id from any YouTube link: watch?v=, youtu.be/, shorts/,
// live/, embed/, on www., m. or music. Anything else is refused.
export function videoIdFrom(text: unknown): string | null {
  let u: URL;
  try { u = new URL(String(text ?? "").trim()); } catch { return null; }
  if (u.protocol !== "https:" && u.protocol !== "http:") return null;
  const host = u.hostname.toLowerCase();
  const ok = (id: string | null | undefined) => (id && /^[A-Za-z0-9_-]{11}$/.test(id) ? id : null);
  if (host === "youtu.be") return ok(u.pathname.split("/")[1]);
  if (!/^(www\.|m\.|music\.)?youtube\.com$/.test(host)) return null;
  if (u.pathname === "/watch") return ok(u.searchParams.get("v"));
  const m = u.pathname.match(/^\/(shorts|live|embed|v)\/([^/?#]+)/);
  return m ? ok(m[2]) : null;
}

// "PT1H2M3S" -> 3723. "P0D" (a live stream) -> 0. Null when unreadable.
export function isoSeconds(text: unknown): number | null {
  const m = String(text ?? "").match(/^P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$/);
  if (!m) return null;
  const [d, h, mi, s] = m.slice(1).map((x) => (x ? Number(x) : 0));
  return d * 86400 + h * 3600 + mi * 60 + s;
}

export const RECAP_PROMPT = `You watch a travel video about Korea and write the recap a travel app uses to build an itinerary from it. Return JSON only, in the schema.

video_kind: "itinerary" when the creator follows days (Day 1, Day 2 ...), else "places" (a list, a ranking, a food tour grouped by kind).

COMPLETENESS COMES FIRST. Go through the video from start to end, minute by minute. Make a row for EVERY place that is named, shown with its sign, or visited, however briefly:
- places in quick montages and fast cuts, several in the same minute
- places the creator only suggests ("if you have time", "other things to do", "you could also") -> optional: true
- shops, cafes, bakeries, restaurants, bars, markets, museums, galleries, parks, mountains, islands, beaches, viewpoints, theme parks, shows, spas, streets, stairs, trails, bridges, and hotels
- places named again in a recap at the end: list each place only once, at its first appearance.
A one-hour video usually holds 80 to 130 places. Do not stop early, and do not drop the second half of the video.

Each row:
- type: "stop" a place you go to | "stay" where they sleep | "activity" something done with no set place ("lunch with a friend") | "area" a neighbourhood they walk around | "getting_there" a train, bus, ferry, or flight | "stall" a stall inside a market (the market's name in "inside").
- MERGE parts of one place into one row (the cable car and the tower are N Seoul Tower; the Secret Garden is part of Changdeokgung). No rows for a whole city, a district as such, or an airport.
- name: the name as the video says or shows it, in English or romanized.
- name_ko: the Korean name.
  - Famous sights, palaces, temples, markets, museums, parks, mountains, islands, beaches, stations, and big chains: ALWAYS give the official Korean name, even when no sign is shown (경복궁, 남산서울타워, 광장시장, 해운대해수욕장).
  - Small shops, cafes, restaurants, and bars: copy the Korean EXACTLY as written on the sign, menu, or map shown on screen. If no Korean is shown, give "". Never invent one.
  - A sign written only in Latin letters ("MALIC COFFEE") goes in name, and name_ko stays "".
- near: the neighbourhood, street, or nearest station shown or said ("성수동", "Hongdae", "Euljiro 3-ga Station"). Fill it for every small shop, cafe, and restaurant whenever the video gives any hint.
- city: "Seoul", "Busan", "Jeju", ...
- day: the creator's day number for itinerary videos (0 when they count an arrival day before Day 1); null for places videos.
- at_s: seconds into the video where the place first appears.
- optional: true when the creator only suggests it or calls it an alternative.
- note: what they do or recommend there, at most 10 words.`;

// generationConfig.responseSchema (Gemini's own schema form, as WK sends it).
const S = (type: string, extra: Record<string, unknown> = {}) => ({ type, ...extra });
export const RECAP_SCHEMA = S("OBJECT", {
  properties: {
    video_kind: S("STRING", { enum: ["itinerary", "places"] }),
    title: S("STRING"),
    days_count: S("INTEGER", { nullable: true }),
    rows: S("ARRAY", {
      items: S("OBJECT", {
        properties: {
          type: S("STRING", { enum: [...ROW_TYPES] }),
          name: S("STRING"),
          name_ko: S("STRING"),
          near: S("STRING"),
          city: S("STRING"),
          day: S("INTEGER", { nullable: true }),
          at_s: S("INTEGER"),
          optional: S("BOOLEAN"),
          inside: S("STRING"),
          note: S("STRING"),
        },
        required: ["type", "name", "name_ko", "near", "city", "at_s"],
      }),
    }),
  },
  required: ["video_kind", "title", "rows"],
});

const str = (v: unknown, n: number) => (typeof v === "string" && v.trim() ? v.trim().replace(/\s+/g, " ").slice(0, n) : null);

export type RecapRow = {
  type: typeof ROW_TYPES[number];
  name: string;
  name_ko?: string;
  near?: string;
  city?: string;
  day: number | null;
  optional?: true;
  inside?: string;
  note?: string;
};
export type Recap = { video_id: string; video_kind: "itinerary" | "places"; title: string | null; days_count: number | null; rows: RecapRow[] };

// What Gemini sent, checked, or null when it is not a recap with at least
// one row. Unknown fields (and at_s) are dropped, empty strings left out,
// long text cut, at most 400 rows; a places video has no days.
export function cleanRecap(raw: unknown, videoId: string): Recap | null {
  if (!raw || typeof raw !== "object") return null;
  const r = raw as Record<string, unknown>;
  const kind = r.video_kind === "places" ? "places" : r.video_kind === "itinerary" ? "itinerary" : null;
  if (!kind || !Array.isArray(r.rows)) return null;
  const rows: RecapRow[] = [];
  for (const it of r.rows) {
    if (rows.length >= 400) break;
    if (!it || typeof it !== "object") continue;
    const o = it as Record<string, unknown>;
    const type = ROW_TYPES.includes(o.type as typeof ROW_TYPES[number]) ? (o.type as RecapRow["type"]) : null;
    const name = str(o.name, 200);
    if (!type || !name) continue;
    const day = kind === "itinerary" && typeof o.day === "number" && Number.isInteger(o.day) && o.day >= 0 && o.day <= 60 ? o.day : null;
    const row: RecapRow = { type, name, day };
    // A Korean name has Korean letters: Flash-Lite still puts a Latin-only
    // sign ("MALIC COFFEE", "bhc") there now and then (real run, 16 Dec).
    const ko = str(o.name_ko, 120);
    if (ko && ko !== name && /[\u3131-\u318E\uAC00-\uD7A3]/.test(ko)) row.name_ko = ko;
    for (const [k, n] of [["near", 120], ["city", 80], ["inside", 200], ["note", 500]] as const) {
      const v = str(o[k], n);
      if (v) row[k] = v;
    }
    if (o.optional === true) row.optional = true;
    rows.push(row);
  }
  if (!rows.length) return null;
  const dc = typeof r.days_count === "number" && Number.isInteger(r.days_count) && r.days_count > 0 && r.days_count <= 60 ? r.days_count : null;
  return { video_id: videoId, video_kind: kind, title: str(r.title, 300), days_count: kind === "itinerary" ? dc : null, rows };
}

// The text of Gemini's answer (candidates[0].content.parts[].text), parsed.
export function geminiJson(body: unknown): unknown {
  const c = (body as { candidates?: { content?: { parts?: { text?: string }[] }; finishReason?: string }[] })?.candidates?.[0];
  if (!c || (c.finishReason && c.finishReason !== "STOP")) return null;
  const text = (c.content?.parts || []).map((p) => p.text || "").join("");
  try { return JSON.parse(text); } catch { return null; }
}

// ---- Long videos in parts ----
// A video over 15 minutes is read in parts of about 13 minutes, one after
// another (WK, 16 Dec: one call on a long video found ~80 or ~115 places at
// random; five parts in order found ~130 each time). The last part runs to
// the end of the video, so a length that is only estimated cannot cut it off.
export const PART_MAX_S = 900, PART_S = 792;
export type Part = { start: number; end: number | null };
export function videoParts(durationS: number | null): Part[] {
  if (!durationS || durationS <= PART_MAX_S) return [{ start: 0, end: null }];
  const n = Math.ceil(durationS / PART_S), step = Math.ceil(durationS / n);
  return Array.from({ length: n }, (_, i) => ({ start: i * step, end: i === n - 1 ? null : (i + 1) * step }));
}
const clock = (s: number) => Math.floor(s / 60) + ":" + String(s % 60).padStart(2, "0");
// What each part is told after the prompt. prev = the last row with a day
// in the parts before.
export function partNote(i: number, n: number, part: Part, durationS: number | null, prev: RecapRow | null): string {
  if (n <= 1) return "";
  const end = part.end ?? durationS ?? part.start;
  return `This is part ${i + 1} of ${n} of the video: you see only ${clock(part.start)} to ${clock(end)}. List only the places in this part.`
    + (prev && prev.day != null ? ` The previous part ended on Day ${prev.day}, at ${prev.name}.` : "")
    + " Day numbers continue from there: a new day starts only when the video shows or says a new day.";
}
// The parts' recaps as one, in part order (WK's merge.py): a row without a
// day in an itinerary takes the day of the row before it, and a place seen
// twice (same Korean or English name) is kept once. Getting-there rows may
// repeat (the same train twice is two trips).
export function mergeParts(parts: Recap[], videoId: string): Recap | null {
  const list = parts.filter(Boolean);
  if (!list.length) return null;
  const kind = list[0].video_kind;
  const nko = (s?: string) => (s || "").replace(/[\s·()[\]]/g, "");
  const nen = (s?: string) => (s || "").toLowerCase().replace(/[^a-z0-9]/g, "");
  const seen = new Set<string>();
  const rows: RecapRow[] = [];
  let day: number | null = null;
  for (const p of list) {
    for (const x of p.rows) {
      const r = { ...x };
      if (kind === "places") r.day = null;
      else if (r.day == null && day != null) r.day = day;
      day = r.day ?? day;
      const key = nko(r.name_ko) || nen(r.name);
      if (key && seen.has(key) && r.type !== "getting_there") continue;
      if (key) seen.add(key);
      rows.push(r);
      if (rows.length >= 400) break;
    }
  }
  if (!rows.length) return null;
  const counts = list.map((p) => p.days_count).filter((x): x is number => x != null);
  return { video_id: videoId, video_kind: kind, title: list[0].title ?? list.find((p) => p.title)?.title ?? null,
    days_count: kind === "itinerary" && counts.length ? Math.max(...counts) : null, rows };
}
