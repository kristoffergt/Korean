// Edge Function: reads the job board's outside sources (sources.ts: Study in
// Korea, GCF, MOFA's international-organisation centre, UNDP Seoul, IVI,
// GGGI, UN Careers) and keeps their rows in yonsei_jobboard_items next to the
// CDC board's, each tagged with its source (see
// sql migrations/jobboard_sources_migration.sql).
//
// Who may run it (verify_jwt is off; it checks callers itself):
//   - the daily pg_cron job, which sends the Vault secret
//     'jobboard_sources_cron_secret' in an X-Cron-Secret header
//     (check_jobboard_sources_secret());
//   - a signed-in core member pressing Update on the job board (their own
//     session's access token, checked with auth.getUser + is_core_member).
// Anyone else gets 401. A run that started less than COOLDOWN_MIN minutes
// ago makes the next call return at once without fetching, so even an
// allowed caller cannot make it hammer the sources.
//
// Writes are kept to what changed: a row is only written when it is new or
// one of its shown fields differs, so a daily run with nothing new sends no
// realtime events. A posting a source stops listing gets delisted_at (the
// row stays, as closed CDC rows do; the page leaves it out), and gets it
// cleared if the source lists it again.
//
// Nothing on yonsei_jobboard_items sends notifications (no trigger, no
// function reads it; notify-yonsei-board watches the public notices board,
// instagram-post-signal only writes jobboard_instagram_signal), and this
// function writes nothing else, so neither the first fill nor later runs
// push, email or signal anyone.

import { createClient } from "jsr:@supabase/supabase-js@2";
import { externalIdx, SOURCES, type ExternalJob, type SourceKey } from "./sources.ts";

const admin = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});

const COOLDOWN_MIN = 10;
const SHOWN_FIELDS = ["link", "title", "company", "location", "industry", "type", "date_posted", "deadline"] as const;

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

async function callerFrom(req: Request): Promise<string | null> {
  const secret = req.headers.get("x-cron-secret");
  if (secret) {
    const { data, error } = await admin.rpc("check_jobboard_sources_secret", { provided: secret });
    return !error && data === true ? "cron" : null;
  }
  const token = (req.headers.get("authorization") || "").replace(/^Bearer\s+/i, "");
  if (!token) return null;
  const { data: u, error } = await admin.auth.getUser(token);
  if (error || !u?.user) return null;
  const { data: core, error: coreErr } = await admin.rpc("is_core_member", { uid: u.user.id });
  return !coreErr && core === true ? "member" : null;
}

type Row = Record<string, unknown> & { idx: number };

function toRow(j: ExternalJob): Row {
  return {
    idx: externalIdx(j.source, j.sourceId),
    source: j.source,
    source_id: j.sourceId,
    link: j.link,
    title: j.title.slice(0, 500),
    company: j.company ? j.company.slice(0, 200) : null,
    location: j.location ? j.location.slice(0, 200) : null,
    industry: j.industry.slice(0, 120),
    type: j.type,
    date_posted: j.datePosted,
    deadline: j.deadline,
  };
}

async function syncSource(source: SourceKey, jobs: ExternalJob[]) {
  const now = new Date().toISOString();
  const fresh = new Map<number, Row>();
  for (const j of jobs) {
    const r = toRow(j);
    if (!fresh.has(r.idx)) fresh.set(r.idx, r);
  }
  const { data: existing, error } = await admin
    .from("yonsei_jobboard_items")
    .select(["idx", "delisted_at", ...SHOWN_FIELDS].join(","))
    .eq("source", source);
  if (error) throw error;
  const old = new Map<number, Record<string, unknown>>();
  for (const e of (existing || []) as unknown as Row[]) old.set(Number(e.idx), e);

  const writes: Row[] = [];
  for (const [idx, r] of fresh) {
    const o = old.get(idx);
    const changed = !o || o.delisted_at != null || SHOWN_FIELDS.some((f) => (o[f] ?? null) !== (r[f] ?? null));
    if (changed) writes.push({ ...r, delisted_at: null, last_listed_at: now, updated_at: now });
  }
  for (let i = 0; i < writes.length; i += 200) {
    const { error: upErr } = await admin.from("yonsei_jobboard_items").upsert(writes.slice(i, i + 200), { onConflict: "idx" });
    if (upErr) throw upErr;
  }

  // Delist what is no longer listed, unless the read looks broken: nothing
  // read where several were open, or under a third of what was open.
  const openBefore = [...old.entries()].filter(([, o]) => o.delisted_at == null).map(([idx]) => idx);
  const gone = openBefore.filter((idx) => !fresh.has(idx));
  const suspicious = (fresh.size === 0 && openBefore.length > 3) ||
    (openBefore.length >= 10 && fresh.size < openBefore.length / 3);
  let delisted = 0;
  if (!suspicious) {
    for (let i = 0; i < gone.length; i += 200) {
      const { error: dErr } = await admin
        .from("yonsei_jobboard_items")
        .update({ delisted_at: now, updated_at: now })
        .eq("source", source)
        .in("idx", gone.slice(i, i + 200));
      if (dErr) throw dErr;
      delisted += Math.min(200, gone.length - i);
    }
  }
  return { listed: fresh.size, written: writes.length, delisted, delistSkipped: suspicious ? gone.length : 0 };
}

Deno.serve(async (req) => {
  const cors = corsFor(req);
  const json = (body: unknown, status = 200) =>
    new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (req.method !== "POST") return json({ ok: false, message: "POST only" }, 405);

  try {
    const caller = await callerFrom(req);
    if (!caller) return json({ ok: false, message: "unauthorized" }, 401);

    const since = new Date(Date.now() - COOLDOWN_MIN * 60000).toISOString();
    const { data: recent } = await admin
      .from("jobboard_fetch_runs")
      .select("id")
      .gte("started_at", since)
      .limit(1);
    if (recent && recent.length) return json({ ok: true, skipped: "recent" });

    const { data: run } = await admin.from("jobboard_fetch_runs").insert({ caller }).select("id").single();

    // Sources run side by side (each on its own host); inside each one the
    // pages are read one at a time with a pause.
    const keys = Object.keys(SOURCES) as SourceKey[];
    const settled = await Promise.allSettled(keys.map((k) => SOURCES[k](fetch)));
    const result: Record<string, unknown> = {};
    for (let i = 0; i < keys.length; i++) {
      const k = keys[i], s = settled[i];
      if (s.status === "rejected") {
        result[k] = { error: String(s.reason?.message || s.reason) };
        continue;
      }
      try {
        result[k] = await syncSource(k, s.value);
      } catch (e) {
        result[k] = { error: e instanceof Error ? e.message : JSON.stringify(e) };
      }
    }

    if (run?.id) {
      await admin.from("jobboard_fetch_runs").update({ finished_at: new Date().toISOString(), result }).eq("id", run.id);
    }
    return json({ ok: true, result });
  } catch (err) {
    const message = err instanceof Error ? err.message : JSON.stringify(err);
    return json({ ok: false, message }, 500);
  }
});
