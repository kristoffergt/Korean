// The pure parts of video-itinerary: reading a YouTube link, a YouTube
// duration, and checking what Gemini sends back. Nothing here talks to the
// network, so it can be checked on its own (node --experimental-strip-types).
//
// The prompt, the schema and the recap are Welcome Korea's (its tests of
// 16 Dec, .claude/notes/video-trip/api/recap.mjs there), so both apps read
// the same recap. Stored as:
// { video_id, video_kind: "itinerary"|"places", title, days_count|null,
//   rows: [ { type: "stop"|"stay"|"activity"|"area"|"getting_there"|"stall",
//     name, name_ko?, near?, city?, day: n|null, at_s?, optional?, inside?,
//     note? } ] }
// day 0 is an arrival day before Day 1; places videos have day null.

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

One row per place the video visits or recommends, in the order the video shows them.
- MERGE parts of one place into one row (the cable car and the tower are N Seoul Tower; the Secret Garden is part of Changdeokgung).
- No rows for a whole city, a district as such, or an airport, unless the video spends its time there as the thing to do.
- type: "stop" a place you go to | "stay" where they sleep | "activity" something done with no set place ("lunch with a friend", a show with no venue named) | "area" a neighbourhood they walk around | "getting_there" a train, bus, ferry, or flight between places | "stall" a stall inside a market (put the market's name in "inside").
- name: the name as the video says or shows it, in English or romanized.
- name_ko: the Korean name EXACTLY as written on the sign, menu, receipt, or map shown on screen. If none is shown, the official Korean name only if you are sure. Otherwise "". Never guess a Korean name.
- near: the neighbourhood, street, or nearest station the video shows or says (e.g. "성수동", "Hongdae", "Euljiro 3-ga Station"). "" if unknown. Always fill it for restaurants, cafes, and shops when the video gives any hint.
- city: e.g. "Seoul", "Busan", "Jeju".
- day: the creator's day number for itinerary videos (0 when they count an arrival day before Day 1); null for places videos.
- at_s: seconds into the video where the place first appears.
- optional: true when the creator calls it optional or an alternative.
- note: what they do or recommend there, at most 15 words.`;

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
  at_s?: number;
  optional?: true;
  inside?: string;
  note?: string;
};
export type Recap = { video_id: string; video_kind: "itinerary" | "places"; title: string | null; days_count: number | null; rows: RecapRow[] };

// What Gemini sent, checked, or null when it is not a recap with at least
// one row. Unknown fields are dropped, empty strings left out, long text
// cut, at most 400 rows; a places video has no days.
export function cleanRecap(raw: unknown, videoId: string, durationS?: number | null): Recap | null {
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
    const ko = str(o.name_ko, 120);
    if (ko && ko !== name) row.name_ko = ko;
    for (const [k, n] of [["near", 120], ["city", 80], ["inside", 200], ["note", 500]] as const) {
      const v = str(o[k], n);
      if (v) row[k] = v;
    }
    const at = typeof o.at_s === "number" && Number.isFinite(o.at_s) ? Math.round(o.at_s) : null;
    if (at != null && at >= 0 && (durationS == null || at <= durationS)) row.at_s = at;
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
