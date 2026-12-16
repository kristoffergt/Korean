// Plan a trip from a YouTube video (16 Dec).
//
// POST { url } from a signed-in person (verify_jwt on). Answers
// { recap, title, cached, left } or { error } with one of:
//   bad_link, unavailable (private, unlisted, removed, live), too_long,
//   used (the free plan is gone), nothing (no trip in the video),
//   failed, signed_out, not_ready (a secret is missing), busy (another
//   call is still making this video's recap: ask again).
//
// The video is never scraped: its length and title come from the YouTube
// Data API (videos.list) or Gemini's token count, and Gemini watches the public video
// itself from its link. A video done before answers from video_recaps and
// costs nobody a plan. Everyone gets one plan from a video of up to 30
// minutes; the admin, the core members and the admin's circle get an hour
// and no limit (video_plan_big in sql migrations/video_itinerary_migration.sql).
//
// Secrets: GEMINI_API_KEY (Google AI Studio, paid tier; required).
// YOUTUBE_API_KEY (YouTube Data API v3) is better but not needed: with it the
// length, title and privacy come from videos.list; without it the length is
// Gemini's free token count. GEMINI_MODEL may name another model.
//
// How Gemini is asked (WK's tuning for 3.5 Flash-Lite, 16 Dec): prompt v2,
// low media resolution at the default 1 frame a second (half that garbled
// Korean signs), no thinking settings. A video over 15 minutes goes in parts
// of about 13 minutes, ONE AFTER ANOTHER, each told the day and place the
// last part ended on; the parts are merged (recap.ts mergeParts). If any
// part fails, nothing is kept and the plan is given back.
//
// Time: Supabase ends a request that has not answered in 150 s, so all the
// parts together get PLAN_BUDGET_MS (WK: an hour's video took about 45 s in
// five parts, a 15-minute one about 11 s in one call).
//
// The page may go away mid-run (the window closed and the page reloaded, the
// app sent to the background): the work is kept alive with
// EdgeRuntime.waitUntil, so the recap is still kept (and the plan spent, or
// given back on a failure). The page then asks again for the same video, and
// a call that finds the video's recap being made by another call (a pending
// use of it, younger than a run can last) waits for that recap instead of
// starting a second run: a free plan would read as used, and a big one would
// pay Gemini twice.

import { createClient } from "jsr:@supabase/supabase-js@2";
import { cleanRecap, geminiJson, isoSeconds, mergeParts, type Part, partNote, type Recap, type RecapRow, RECAP_PROMPT, RECAP_SCHEMA, videoIdFrom, videoParts } from "./recap.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const admin = createClient(SUPABASE_URL, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const MODEL = Deno.env.get("GEMINI_MODEL") || "gemini-3.5-flash-lite";

const ALLOWED_ORIGINS = ["https://kristoffergt.com", "https://www.kristoffergt.com"];
function corsFor(req: Request): Record<string, string> {
  const origin = req.headers.get("Origin") || "";
  const ok = ALLOWED_ORIGINS.includes(origin) || /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin);
  return ok
    ? {
      "Access-Control-Allow-Origin": origin,
      "Access-Control-Allow-Methods": "POST, OPTIONS",
      "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
      "Vary": "Origin",
    }
    : { "Vary": "Origin" };
}

type VideoInfo = { ok: true; title: string; duration: number } | { ok: false; error: string };
async function videoInfo(id: string, key: string): Promise<VideoInfo> {
  const q = new URLSearchParams({ part: "snippet,contentDetails,status", id, key });
  const res = await fetch("https://www.googleapis.com/youtube/v3/videos?" + q, { signal: AbortSignal.timeout(10000) });
  if (!res.ok) return { ok: false, error: "failed" };
  const v = (await res.json())?.items?.[0];
  if (!v) return { ok: false, error: "unavailable" };
  // Gemini reads public videos only.
  if (v.status?.privacyStatus !== "public" || v.status?.uploadStatus !== "processed") return { ok: false, error: "unavailable" };
  if (v.snippet?.liveBroadcastContent && v.snippet.liveBroadcastContent !== "none") return { ok: false, error: "unavailable" };
  const duration = isoSeconds(v.contentDetails?.duration);
  if (!duration) return { ok: false, error: "unavailable" };
  return { ok: true, title: String(v.snippet?.title || "").slice(0, 300), duration };
}

const PLAN_BUDGET_MS = 125000, PART_MAX_MS = 70000;
function geminiRequest(id: string, part?: Part, note = "") {
  const video: Record<string, unknown> = { fileData: { fileUri: "https://www.youtube.com/watch?v=" + id } };
  if (part && (part.start > 0 || part.end != null)) {
    video.videoMetadata = { startOffset: part.start + "s", ...(part.end != null ? { endOffset: part.end + "s" } : {}) };
  }
  return {
    contents: [{ role: "user", parts: [video, { text: RECAP_PROMPT + (note ? "\n\n" + note : "") }] }],
    generationConfig: { responseMimeType: "application/json", responseSchema: RECAP_SCHEMA, mediaResolution: "MEDIA_RESOLUTION_LOW" },
  };
}
const GEMINI = "https://generativelanguage.googleapis.com/v1beta/models/";

// Without a YouTube key the length is read from Gemini's own count of the
// video (free): about 5,700 tokens a minute at low resolution (WK, 16 Dec).
// The limit is 6,500 a minute to leave room for the prompt.
const TOKENS_PER_MIN = 5700;
async function videoTokens(id: string, key: string): Promise<number | null> {
  const res = await fetch(GEMINI + MODEL + ":countTokens", {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-goog-api-key": key },
    body: JSON.stringify({ generateContentRequest: { model: "models/" + MODEL, ...geminiRequest(id) } }),
    signal: AbortSignal.timeout(20000),
  });
  if (!res.ok) return null;
  const n = (await res.json())?.totalTokens;
  return typeof n === "number" ? n : null;
}

async function askGemini(id: string, key: string, part: Part, note: string, ms: number) {
  const res = await fetch(GEMINI + MODEL + ":generateContent", {
    method: "POST",
    headers: { "Content-Type": "application/json", "x-goog-api-key": key },
    body: JSON.stringify(geminiRequest(id, part, note)),
    signal: AbortSignal.timeout(ms),
  });
  if (!res.ok) {
    console.error("Gemini answered", res.status, (await res.text()).slice(0, 300));
    return null;
  }
  return geminiJson(await res.json());
}

// Every part in order. Null when a part fails or time runs out (then
// nothing is kept); an empty recap list when no part found anything.
async function readVideo(id: string, key: string, durationS: number | null, started: number): Promise<Recap[] | null> {
  const parts = videoParts(durationS);
  const out: Recap[] = [];
  let prev: RecapRow | null = null;
  for (let i = 0; i < parts.length; i++) {
    const left = PLAN_BUDGET_MS - (Date.now() - started);
    if (left < 5000) { console.error("Out of time at part", i + 1, "of", parts.length); return null; }
    let raw: unknown = null;
    try { raw = await askGemini(id, key, parts[i], partNote(i, parts.length, parts[i], durationS, prev), Math.min(PART_MAX_MS, left)); }
    catch (e) { console.error("Gemini call failed, part", i + 1, e); return null; }
    if (!raw) return null;
    const r = cleanRecap(raw, id);
    if (!r) continue;
    out.push(r);
    prev = [...r.rows].reverse().find((x) => x.day != null) ?? prev;
  }
  return out;
}

// A run that started at most this long ago may still be going.
const RUN_LIVE_MS = PLAN_BUDGET_MS + 15000;
// How long a call waits for another call's run (Supabase's 150 s, less room).
const RUN_WAIT_MS = 135000;
async function cachedRecap(id: string) {
  const { data } = await admin.from("video_recaps").select("recap,title,duration_s").eq("video_id", id).maybeSingle();
  return data;
}
async function runGoing(id: string): Promise<boolean> {
  const since = new Date(Date.now() - RUN_LIVE_MS).toISOString();
  const { data } = await admin.from("video_plan_uses").select("id").eq("video_id", id).eq("status", "pending").gt("created_at", since).limit(1);
  return !!(data && data.length);
}

// Kept alive past a closed connection (see the top).
function keepAlive(p: Promise<unknown>) {
  const rt = (globalThis as unknown as { EdgeRuntime?: { waitUntil(p: Promise<unknown>): void } }).EdgeRuntime;
  try { rt?.waitUntil(p); } catch { /* not this runtime */ }
}

Deno.serve((req) => {
  const p = handle(req);
  keepAlive(p.catch(() => {}));
  return p;
});

async function handle(req: Request): Promise<Response> {
  const cors = corsFor(req);
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" } });
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return json({ error: "POST only" }, 405);

  const started = Date.now();
  const auth = req.headers.get("Authorization") || "";
  const token = auth.replace(/^Bearer\s+/i, "");
  const { data: who } = await admin.auth.getUser(token);
  const user = who?.user;
  if (!user) return json({ error: "signed_out" }, 401);

  // Asked as the person, so the database's two-step check (api_gate,
  // mfa_required) applies here as on the page.
  const asUser = createClient(SUPABASE_URL, Deno.env.get("SUPABASE_ANON_KEY")!, {
    auth: { persistSession: false },
    global: { headers: { Authorization: auth } },
  });
  const { data: allow, error: allowErr } = await asUser.rpc("video_plan_allowance");
  if (allowErr || !allow) return json({ error: "signed_out" }, 401);

  let url = "";
  try { url = String((await req.json())?.url ?? ""); } catch { url = ""; }
  const id = url.length <= 500 ? videoIdFrom(url) : null;
  if (!id) return json({ error: "bad_link" }, 400);

  let cached = await cachedRecap(id);
  if (!cached && await runGoing(id)) {
    let going = true;
    while (!cached && going && Date.now() - started < RUN_WAIT_MS) {
      await new Promise((r) => setTimeout(r, 3000));
      cached = await cachedRecap(id);
      if (!cached) going = await runGoing(id);
    }
    // Still going: the page asks again (busy). Ended without a recap: the
    // other run failed and its plan was given back.
    if (!cached) return json({ error: going ? "busy" : "failed" }, going ? 503 : 502);
  }
  if (cached && (cached.duration_s == null || cached.duration_s <= allow.max_s)) {
    return json({ recap: cached.recap, title: cached.title, cached: true, left: allow.left });
  }

  if (!allow.big && !(allow.left > 0)) return json({ error: "used" }, 402);
  const gKey = Deno.env.get("GEMINI_API_KEY"), yKey = Deno.env.get("YOUTUBE_API_KEY");
  if (!gKey) return json({ error: "not_ready" }, 503);

  let info: { title: string; duration: number | null } = { title: "", duration: null };
  if (yKey) {
    let v: VideoInfo;
    try { v = await videoInfo(id, yKey); } catch { return json({ error: "failed" }, 502); }
    if (!v.ok) return json({ error: v.error }, v.error === "failed" ? 502 : 422);
    if (v.duration > allow.max_s) return json({ error: "too_long", max_s: allow.max_s }, 422);
    info = { title: v.title, duration: v.duration };
  } else {
    let n: number | null = null;
    try { n = await videoTokens(id, gKey); } catch { n = null; }
    // Gemini cannot count a private, unlisted or removed video.
    if (n == null) return json({ error: "unavailable" }, 422);
    if (n > (allow.max_s / 60) * 6500) return json({ error: "too_long", max_s: allow.max_s }, 422);
    // An estimate (within about a tenth): cuts the parts (the last part runs
    // to the end) and is kept with the recap, so a cached video still meets
    // the next person's limit.
    info.duration = Math.round((n / TOKENS_PER_MIN) * 60);
  }

  const { data: useId, error: claimErr } = await admin.rpc("video_plan_claim", { p_user: user.id, p_video: id });
  if (claimErr) {
    const used = /video_plan_used/.test(claimErr.message || "");
    return json({ error: used ? "used" : "failed" }, used ? 402 : 500);
  }

  // A failed part, no time left or an empty answer gives the plan back.
  let parts: Recap[] | null = null, recap: Recap | null = null;
  try {
    parts = await readVideo(id, gKey, info.duration, started);
    recap = parts ? mergeParts(parts, id) : null;
  } catch (e) {
    console.error("Recap not made:", e);
    parts = null; recap = null;
  }
  const title = info.title || recap?.title || "";
  if (!recap) {
    await admin.rpc("video_plan_release", { p_use: useId });
    return json({ error: parts ? "nothing" : "failed" }, parts ? 422 : 502);
  }
  const { error: finErr } = await admin.rpc("video_plan_finish", {
    p_use: useId, p_video: id, p_recap: recap, p_title: title, p_duration: info.duration, p_model: MODEL,
  });
  if (finErr) console.error("Recap not kept:", finErr.message);
  return json({ recap, title, cached: false, left: allow.big ? null : Math.max(0, allow.left - 1) });
}
