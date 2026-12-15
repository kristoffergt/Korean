-- Each part of Yonsei > Boards has its own notification setting (15 Dec,
-- his ask: "also the notification setting should be different for each
-- board").
--
--   GSIS Board  : profiles.notify_yonsei_board + notify_yonsei_categories,
--                 notify_yonsei_board_new_items(), type 'yonsei_board'.
--                 Nothing here touches it.
--   Yonsei Board: the university's notices (board 'unotices'),
--                 profiles.notify_boards->'yonsei', type 'yonsei_unotice'.
--   Events      : Yonsei events ('uevents'), GSIS news and events ('news'),
--                 GSIS external events ('events'),
--                 profiles.notify_boards->'events' (the part's switch) and
--                 ->'event_sources' (an array of those three board names;
--                 absent or null = all three), type 'yonsei_event'.
--
-- notify_boards defaults to '{}', which is off for both new parts, so
-- nothing changes for anyone until they press a part's button.
--
-- The notify-yonsei-board edge function (already run every 30 minutes by
-- the cron job 'notify-yonsei-board-subscribers') reads the four boards
-- after the GSIS notices and hands each list to notify_board_new_items().
-- A board's first run only records what is there, so nobody gets a flood of
-- old posts. No cron change is needed.
--
-- Idempotent: safe to run again.

alter table public.profiles add column if not exists notify_boards jsonb not null default '{}'::jsonb;

-- Seen posts per board. RLS on with no client policy: only the function
-- below (SECURITY DEFINER) and the service role touch it.
create table if not exists public.board_notify_seen (
  board text not null check (board in ('unotices', 'uevents', 'news', 'events')),
  item_no text not null check (item_no ~ '^\d{1,12}$'),
  first_seen_at timestamptz not null default now(),
  primary key (board, item_no)
);
alter table public.board_notify_seen enable row level security;
revoke all on public.board_notify_seen from public, anon, authenticated;
-- The database's 2FA gate (see the security audit of 9 Dec). With no other
-- policy it grants nothing; it is here so the table matches every other.
drop policy if exists mfa_required on public.board_notify_seen;
create policy mfa_required on public.board_notify_seen as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));

-- p_items: [{no, title, link, date}], as fetch-yonsei-board lists them.
create or replace function public.notify_board_new_items(p_board text, p_items jsonb)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  item jsonb;
  v_no text;
  v_link text;
  new_items jsonb := '[]'::jsonb;
  primed boolean;
  ntype text;
  label text;
  title_one text;
  title_many text;
  intro text;
  open_one text;
  rec record;
  n int;
  brand text;
  one_no text;
  one_link text;
  list_html text;
  sent int := 0;
begin
  if p_board not in ('unotices', 'uevents', 'news', 'events') then
    raise exception 'unknown board %', p_board;
  end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' then
    return jsonb_build_object('board', p_board, 'new', 0);
  end if;

  -- A board seen for the first time: record what is there, tell nobody.
  primed := exists (select 1 from board_notify_seen where board = p_board);

  for item in select * from jsonb_array_elements(p_items)
  loop
    v_no := item->>'no';
    if v_no is null or v_no !~ '^\d{1,12}$' or coalesce(item->>'title', '') = '' then
      continue;
    end if;
    insert into board_notify_seen (board, item_no) values (p_board, v_no) on conflict do nothing;
    if found then
      v_link := item->>'link';
      if v_link is null or v_link !~ '^https://([a-z0-9-]+\.)*yonsei\.ac\.kr/' then v_link := null; end if;
      new_items := new_items || jsonb_build_array(jsonb_build_object(
        'no', v_no,
        'title', left(item->>'title', 300),
        'date', left(coalesce(item->>'date', ''), 40),
        'link', v_link));
    end if;
  end loop;

  if not primed then
    return jsonb_build_object('board', p_board, 'primed', true, 'seen', jsonb_array_length(new_items));
  end if;
  n := jsonb_array_length(new_items);
  if n = 0 then
    return jsonb_build_object('board', p_board, 'new', 0);
  end if;

  if p_board = 'unotices' then
    ntype := 'yonsei_unotice';
    label := 'the Yonsei notices board';
    title_one := 'New Yonsei notice';
    title_many := 'New Yonsei notices';
    intro := 'New on the Yonsei University notices board:';
    open_one := 'Open the notice';
  else
    ntype := 'yonsei_event';
    label := case p_board when 'uevents' then 'Yonsei events' when 'news' then 'GSIS news and events' else 'GSIS external events' end;
    title_one := case p_board when 'uevents' then 'New Yonsei event' when 'news' then 'New GSIS news post' else 'New GSIS external event' end;
    title_many := case p_board when 'uevents' then 'New Yonsei events' when 'news' then 'New GSIS news posts' else 'New GSIS external events' end;
    intro := 'New in ' || label || ':';
    open_one := 'Open the post';
  end if;

  one_no := case when n = 1 then new_items->0->>'no' else null end;
  one_link := case when n = 1 then new_items->0->>'link' else null end;
  list_html := (
    select string_agg(
      '<li style="margin-bottom:6px;"><a href="https://kristoffergt.com/?go=board&amp;src=' || p_board || '&amp;no=' || (elem->>'no') || '" style="color:#4F7563;">' || html_escape(elem->>'title') || '</a>'
        || case when coalesce(elem->>'date', '') <> '' then ' <span style="color:#6B6D72;font-size:13px;">(' || html_escape(elem->>'date') || ')</span>' else '' end
        || '</li>',
      '')
    from jsonb_array_elements(new_items) elem
  );

  for rec in
    select p.id as recipient_id, u.email as user_email, p.display_name
    from profiles p
    join auth.users u on u.id = p.id
    where tab_shown_for(p.id, 'yonsei.boards')
      and case when p_board = 'unotices'
            then coalesce(p.notify_boards->>'yonsei', 'false') = 'true'
            else coalesce(p.notify_boards->>'events', 'false') = 'true'
             and (jsonb_typeof(p.notify_boards->'event_sources') is distinct from 'array'
                  or p.notify_boards->'event_sources' ? p_board)
          end
  loop
    brand := email_brand(rec.recipient_id);

    if rec.user_email is not null and wants_email_notification(rec.recipient_id, ntype) then
      perform queue_email(jsonb_build_object(
        'from', email_from(brand),
        'to', rec.user_email,
        'headers', email_unsubscribe_headers(rec.recipient_id, ntype),
        'subject', case when n > 1 then title_many else title_one end,
        'html', email_shell(
          'You''re receiving this because notifications are turned on for ' || label || '. Change this anytime in the Boards tab.' || email_unsubscribe_footer(rec.recipient_id, ntype),
          '<p style="margin:0 0 14px;">Hi ' || html_escape(coalesce(rec.display_name, 'there')) || ',</p>' ||
          '<p style="margin:0 0 10px;">' || html_escape(intro) || '</p>' ||
          '<ul style="margin:0 0 4px;padding-left:20px;">' || list_html || '</ul>' ||
          case when one_no is not null
            then email_button(open_one, 'https://kristoffergt.com/?go=board&amp;src=' || p_board || '&amp;no=' || one_no)
            else email_button('Open the board', 'https://kristoffergt.com/?go=board&amp;src=' || p_board) end,
          brand
        )
      ));
    end if;

    if wants_in_app_notification(rec.recipient_id, ntype) then
      insert into notifications(user_id, type, title, body, params)
      values (
        rec.recipient_id, ntype,
        case when n > 1 then title_many else title_one end,
        (select string_agg(elem->>'title', ', ') from jsonb_array_elements(new_items) elem),
        jsonb_build_object('count', n, 'src', p_board)
          || case when one_no is not null then jsonb_build_object('no', one_no) else '{}'::jsonb end
          || case when one_link is not null then jsonb_build_object('link', one_link) else '{}'::jsonb end
      );
    end if;
    sent := sent + 1;
  end loop;

  return jsonb_build_object('board', p_board, 'new', n, 'people', sent);
end;
$$;
revoke all on function public.notify_board_new_items(text, jsonb) from public, anon, authenticated;
grant execute on function public.notify_board_new_items(text, jsonb) to service_role;

-- The unsubscribe link in the new emails switches off that kind only. Same
-- body as todos_migration.sql's version, with the two new kinds allowed.
create or replace function public.unsubscribe_email(p_uid uuid, p_kind text, p_token text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_expected text;
begin
  if p_uid is null or p_kind is null or p_token is null then
    return false;
  end if;
  if p_kind not in ('daily_recap', 'weekly_recap', 'reminder', 'yonsei_board', 'todo_reminder', 'yonsei_unotice', 'yonsei_event') then
    return false;
  end if;
  v_expected := public.email_unsubscribe_token(p_uid, p_kind);
  if v_expected is null or v_expected <> lower(p_token) then
    return false;
  end if;
  if not exists (select 1 from auth.users where id = p_uid) then
    return false;
  end if;

  if p_kind = 'daily_recap' then
    update public.profiles set notify_daily_recap_email = false where id = p_uid;
  elsif p_kind = 'weekly_recap' then
    update public.profiles set notify_weekly_recap_email = false where id = p_uid;
  else
    insert into public.notification_prefs (user_id, type, email)
    values (p_uid, p_kind, false)
    on conflict (user_id, type) do update set email = false;
  end if;
  return true;
end;
$$;
revoke all on function public.unsubscribe_email(uuid, text, text) from public, anon, authenticated;
grant execute on function public.unsubscribe_email(uuid, text, text) to service_role;
