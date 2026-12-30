// Edge Function: keeps the course list in step with the school's Google Sheet.
//
// For Spring 2027 GSIS gave its course list as an online sheet that "will be
// updated from time to time", not as a PDF on the board. This reads each sheet
// in course_listing_sheets (public CSV export, no Google account) and saves it
// with course_listing_from_sheet(), which changes nothing when the courses are
// the same. The site reads only our own table, so the list stays up when the
// sheet or the school's site does not. pg_cron runs it every 30 minutes.
//
// It takes no input and reads only the sheets named in the table, so it runs
// without a sign-in; a sheet read in the last 5 minutes is skipped.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { parseSheet } from "./parse.ts";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

Deno.serve(async () => {
  const { data: sheets, error } = await db.from("course_listing_sheets").select("*").eq("active", true)
    .or(`tried_at.is.null,tried_at.lt.${new Date(Date.now() - 5 * 60 * 1000).toISOString()}`);
  if (error) {
    console.error("Sheets not read:", error.message);
    return Response.json({ error: "database" }, { status: 500 });
  }
  const out: Record<string, unknown>[] = [];
  for (const s of sheets || []) {
    const id = { year: s.year, term: s.term };
    let result = "", courses = 0, warnings: string[] = [];
    try {
      const r = await fetch(`https://docs.google.com/spreadsheets/d/${encodeURIComponent(s.sheet_id)}/export?format=csv&gid=${encodeURIComponent(s.gid)}`,
        { signal: AbortSignal.timeout(30000) });
      // A sheet closed to the public answers with a sign-in page.
      if (!r.ok || !/text\/csv/i.test(r.headers.get("content-type") || "")) result = "unreachable";
      else {
        const got = parseSheet(await r.text());
        if (!got) result = "unreadable";
        else if (got.year !== s.year || got.term !== s.term) result = "other semester";
        else {
          courses = got.rows.length;
          warnings = got.warnings.slice(0, 20);
          const { data, error: e } = await db.rpc("course_listing_from_sheet", { p_year: s.year, p_term: s.term, p_rows: got.rows });
          if (e) { console.error("Not saved:", e.message); result = "not saved"; } else result = String(data);
        }
      }
    } catch (e) {
      console.error("Sheet failed:", e);
      result = "unreachable";
    }
    if (warnings.length) console.warn(s.year, s.term, warnings.join("\n"));
    const { error: e2 } = await db.from("course_listing_sheets")
      .update({ tried_at: new Date().toISOString(), result, warnings, ...(result === "saved" || result === "same" ? { read_at: new Date().toISOString(), courses } : {}) }).match(id);
    if (e2) console.error("Sheet record not updated:", e2.message);
    out.push({ ...id, result, courses, warnings });
  }
  return Response.json({ sheets: out });
});
