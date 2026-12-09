// Edge Function: stores the text and files of the CDC job board's postings,
// so the app can show a posting without sending anyone to the CDC (which
// sits behind a Yonsei login). Companion to ingest-yonsei-jobboard (the
// list rows); called by scripts/yonsei_jobboard_sync.py after its list sync,
// from Kristoffer's Mac, signed in to the CDC with the Keychain login.
//
// One POST body per call, by op:
//   { op: "todo", limit }  -> { items: [{ idx, link }] }: open CDC postings
//       (deadline today or later, or no deadline and posted in the last 30
//       days) that have no details yet, newest first.
//   { op: "file", idx, no, name, type, b64 } -> { file }: puts one of a
//       posting's files in the private jobboard-files bucket as <idx>/<no>.<ext>.
//   { op: "store", idx, html, files } -> { ok }: writes the posting's HTML and
//       file list to yonsei_jobboard_details. The files are kept until the end
//       of the deadline day (Korea time), or 30 days without a deadline;
//       purge-orphan-files removes them after that.
//
// Checked against real CDC posting pages on 9 Dec 2026: the text is the
// page's #boardcontent, the files are the #BBSBoardViewAttach links
// (downloadfile.asp?uid=N, which needs the CDC login, so the script fetches
// them in its signed-in browser).
//
// Auth: the shared secret (Vault 'yonsei_jobboard_ingest_secret') in an
// X-Ingest-Secret header, checked by check_yonsei_jobboard_ingest_secret().
// verify_jwt is off: the caller is a local script with only the anon key.

import { createClient } from "jsr:@supabase/supabase-js@2";

const JSON_HEADERS = { "Content-Type": "application/json" };
const BUCKET = "jobboard-files";
const MAX_FILE_BYTES = 25 * 1024 * 1024;
const MAX_HTML_CHARS = 400_000;
const TODO_MAX = 60;
const TYPE_BY_EXT: Record<string, string> = {
  pdf: "application/pdf",
  png: "image/png",
  jpg: "image/jpeg",
  jpeg: "image/jpeg",
  gif: "image/gif",
  webp: "image/webp",
  doc: "application/msword",
  docx: "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
  xls: "application/vnd.ms-excel",
  xlsx: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
  ppt: "application/vnd.ms-powerpoint",
  pptx: "application/vnd.openxmlformats-officedocument.presentationml.presentation",
  hwp: "application/x-hwp",
  hwpx: "application/x-hwp",
  zip: "application/zip",
  txt: "text/plain",
};

function reply(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), { status, headers: JSON_HEADERS });
}

// Korea's date, which is what the CDC's dates are in.
function seoulToday(): string {
  return new Date(Date.now() + 9 * 3600 * 1000).toISOString().slice(0, 10);
}
function daysBefore(iso: string, n: number): string {
  const d = new Date(iso + "T00:00:00Z");
  d.setUTCDate(d.getUTCDate() - n);
  return d.toISOString().slice(0, 10);
}

function extOf(name: string): string {
  const m = /\.([a-z0-9]{1,5})$/i.exec(name || "");
  return m ? m[1].toLowerCase() : "";
}

// The app runs this through DOMPurify before showing it; this only makes
// sure nothing that runs is ever stored.
function stripActive(html: string): string {
  return html
    .replace(/<(script|style|iframe|object|embed|form)\b[\s\S]*?<\/\1\s*>/gi, "")
    .replace(/<(script|style|iframe|object|embed|form|meta|link|base)\b[^>]*>/gi, "")
    .replace(/\son[a-z]+\s*=\s*("[^"]*"|'[^']*'|[^\s>]+)/gi, "")
    .replace(/\b(href|src)\s*=\s*("|')\s*javascript:[^"']*\2/gi, "")
    .slice(0, MAX_HTML_CHARS);
}

Deno.serve(async (req: Request) => {
  if (req.method !== "POST") return reply({ ok: false, message: "POST only" }, 405);
  try {
    const supabase = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
      auth: { persistSession: false },
    });
    const { data: secretOk, error: secretErr } = await supabase.rpc("check_yonsei_jobboard_ingest_secret", {
      provided: req.headers.get("x-ingest-secret"),
    });
    if (secretErr || !secretOk) return reply({ ok: false, message: "unauthorized" }, 401);

    const body = await req.json();
    const op = String(body?.op || "");

    if (op === "todo") {
      const limit = Math.max(1, Math.min(TODO_MAX, Number(body?.limit) || 30));
      const today = seoulToday();
      const { data: rows, error } = await supabase
        .from("yonsei_jobboard_items")
        .select("idx, link")
        .eq("source", "cdc")
        .is("delisted_at", null)
        .or(`deadline.gte.${today},and(deadline.is.null,date_posted.gte.${daysBefore(today, 30)})`)
        .order("idx", { ascending: false })
        .limit(1000);
      if (error) throw error;
      const ids = (rows ?? []).map((r) => r.idx);
      const have = new Set<number>();
      for (let i = 0; i < ids.length; i += 200) {
        const { data: done, error: doneErr } = await supabase
          .from("yonsei_jobboard_details")
          .select("idx")
          .in("idx", ids.slice(i, i + 200));
        if (doneErr) throw doneErr;
        (done ?? []).forEach((d) => have.add(Number(d.idx)));
      }
      const items = (rows ?? []).filter((r) => !have.has(Number(r.idx))).slice(0, limit);
      return reply({ ok: true, items, waiting: (rows ?? []).length - have.size });
    }

    const idx = Number(body?.idx);
    if (!Number.isSafeInteger(idx) || idx <= 0) return reply({ ok: false, message: "bad idx" }, 400);
    const { data: item, error: itemErr } = await supabase
      .from("yonsei_jobboard_items")
      .select("idx, deadline, source")
      .eq("idx", idx)
      .maybeSingle();
    if (itemErr) throw itemErr;
    if (!item || item.source !== "cdc") return reply({ ok: false, message: "no such CDC posting" }, 404);

    if (op === "file") {
      const no = String(body?.no || "");
      const name = String(body?.name || "").slice(0, 200);
      if (!/^\d{1,12}$/.test(no) || !name) return reply({ ok: false, message: "bad file" }, 400);
      const bytes = Uint8Array.from(atob(String(body?.b64 || "")), (c) => c.charCodeAt(0));
      if (!bytes.length || bytes.length > MAX_FILE_BYTES) return reply({ ok: false, message: "bad size" }, 413);
      const ext = extOf(name);
      const given = String(body?.type || "").split(";")[0].trim().toLowerCase();
      // The CDC sends most files as a generic download; the name says what it is.
      const type = TYPE_BY_EXT[ext] || (given && given !== "application/octet-stream" ? given : "application/octet-stream");
      const path = `${idx}/${no}${ext ? "." + ext : ""}`;
      const { error: upErr } = await supabase.storage.from(BUCKET).upload(path, bytes, { contentType: type, upsert: true });
      if (upErr) throw upErr;
      return reply({ ok: true, file: { no, name, ext, path, type, size: bytes.length } });
    }

    if (op === "store") {
      const html = stripActive(typeof body?.html === "string" ? body.html : "");
      const files = (Array.isArray(body?.files) ? body.files : [])
        .filter((f: Record<string, unknown>) => f && typeof f.path === "string" && f.path.startsWith(`${idx}/`))
        .map((f: Record<string, unknown>) => ({
          no: String(f.no || ""),
          name: String(f.name || "").slice(0, 200),
          ext: String(f.ext || ""),
          path: String(f.path),
          type: String(f.type || ""),
          size: Number(f.size) || 0,
        }));
      const expires = item.deadline
        ? new Date(`${item.deadline}T23:59:59+09:00`).toISOString()
        : new Date(Date.now() + 30 * 86400 * 1000).toISOString();
      const { error: upErr } = await supabase.from("yonsei_jobboard_details").upsert({
        idx,
        description_html: html,
        attachments: files,
        files_expire_at: files.length ? expires : null,
        fetched_at: new Date().toISOString(),
      });
      if (upErr) throw upErr;
      return reply({ ok: true, chars: html.length, files: files.length });
    }

    return reply({ ok: false, message: "unknown op" }, 400);
  } catch (err) {
    const message = err instanceof Error ? err.message : JSON.stringify(err);
    console.error("ingest-yonsei-jobboard-detail", message);
    return reply({ ok: false, message }, 500);
  }
});
