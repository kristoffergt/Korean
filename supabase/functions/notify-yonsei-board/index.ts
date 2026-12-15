// Edge Function: fetches+parses the public Yonsei GSIS "Official Notices"
// board (same as fetch-yonsei-board) and hands the current item list to the
// notify_yonsei_board_new_items SQL function, which does the actual
// new-item bookkeeping and email sending (see
// sql migrations/yonsei_boards_notify_migration.sql for that logic and why
// it lives in SQL rather than here -- short version: it needs the
// 'resend_api_key' Vault secret, and email-sending was already established
// there by the pre-existing send_due_reminders() function).
//
// Since 15 Dec it also reads the other parts of Yonsei > Boards (his ask:
// "the notification setting should be different for each board"): the
// university's notices (unotices), Yonsei events (uevents), GSIS News and
// Events (news) and GSIS External Events (events). Each list goes to
// notify_board_new_items(board, items) (board_notify_per_part_migration.sql),
// which keeps its own seen-set per board, says nothing on a board's first
// run, and then tells whoever turned that part on. The GSIS notices run
// first and exactly as before; a failure on one of the other boards is
// reported in the answer and never stops the rest.
//
// Invoked on a schedule by pg_cron (every 30 minutes, see the migration
// above), not by end users -- verify_jwt is disabled the same way it is on
// fetch-yonsei-board, since this proxies a public page and every write it
// triggers is idempotent (new-item detection is keyed on Yonsei's own
// article numbers), so nothing bad happens if it's ever invoked out of
// band.

import {
  GSIS_BOARD_URLS,
  parseUnivEventListHtml,
  parseUnivNoticeRss,
  parseYonseiBoardHtml,
  UNIV_EVENT_LIST_URL,
  UNIV_NOTICE_RSS_URL,
  YONSEI_BOARD_URL,
} from "./parse.ts";
import { createClient, type SupabaseClient } from "jsr:@supabase/supabase-js@2";

const UA =
  "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36";

type Post = { no: string; title: string; link: string; date: string };

async function getText(url: string, init: RequestInit = {}): Promise<string> {
  const res = await fetch(url, { ...init, headers: { "User-Agent": UA, ...(init.headers || {}) } });
  if (!res.ok) throw new Error(`upstream status ${res.status}`);
  return await res.text();
}

// The newest posts of one of the other boards, as {no, title, link, date}.
async function boardPosts(board: string): Promise<Post[]> {
  const pick = (it: { no?: string; title: string; link: string; date: string }) => ({
    no: it.no || (/articleNo=(\d+)/.exec(it.link) || [])[1] || "",
    title: it.title,
    link: it.link,
    date: it.date,
  });
  if (board === "news" || board === "events") {
    const url = GSIS_BOARD_URLS[board];
    return parseYonseiBoardHtml(await getText(`${url}?mode=list&articleLimit=30`), 30, url).map(pick);
  }
  if (board === "unotices") {
    return parseUnivNoticeRss(await getText(`${UNIV_NOTICE_RSS_URL}?row=30`), 30).map(pick);
  }
  if (board === "uevents") {
    // Events on now or coming: where a new one shows up.
    const html = await getText(UNIV_EVENT_LIST_URL, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({ siteId: "sc", page: "1", srchCloseFilter: "" }).toString(),
    });
    return parseUnivEventListHtml(html).map(pick);
  }
  return [];
}

const OTHER_BOARDS = ["unotices", "uevents", "news", "events"];

async function notifyOtherBoards(supabase: SupabaseClient): Promise<Record<string, unknown>> {
  const out: Record<string, unknown> = {};
  for (const board of OTHER_BOARDS) {
    try {
      const items = (await boardPosts(board)).filter((p) => p.no && p.title);
      // An empty list is a parse or upstream problem, not "nothing new".
      if (items.length === 0) {
        out[board] = { ok: false, checked: 0 };
        continue;
      }
      const { data, error } = await supabase.rpc("notify_board_new_items", { p_board: board, p_items: items });
      if (error) throw error;
      out[board] = { ok: true, checked: items.length, result: data };
    } catch (err) {
      out[board] = { ok: false, message: err instanceof Error ? err.message : JSON.stringify(err) };
    }
  }
  return out;
}

Deno.serve(async (_req: Request) => {
  // Service-role client: bypasses RLS so it can call the SECURITY DEFINER
  // notify functions regardless of who (if anyone) is "logged in" to this
  // request -- there isn't a logged-in user, this is a cron-driven job.
  const supabase = createClient(
    Deno.env.get("SUPABASE_URL")!,
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  );

  // The GSIS Official Notices, as this function always did.
  let gsis: Record<string, unknown>;
  try {
    const res = await fetch(YONSEI_BOARD_URL, { headers: { "User-Agent": UA } });
    if (!res.ok) throw new Error(`upstream status ${res.status}`);
    const html = await res.text();
    const items = parseYonseiBoardHtml(html, 20);
    if (items.length > 0) {
      const { error } = await supabase.rpc("notify_yonsei_board_new_items", { items });
      if (error) throw error;
    }
    gsis = { ok: true, checked: items.length };
  } catch (err) {
    gsis = { ok: false, message: err instanceof Error ? err.message : JSON.stringify(err) };
  }

  const boards = await notifyOtherBoards(supabase);

  return new Response(JSON.stringify({ ...gsis, boards }), {
    status: 200,
    headers: { "Content-Type": "application/json" },
  });
});
