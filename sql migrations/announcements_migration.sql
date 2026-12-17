-- Announcements: the admin tells people something in the app (16 Dec, his
-- ask: "I should be able to send notifications to users in the app (with
-- links to parts in the app)").
--
-- One notifications row per recipient, type 'announcement', with the
-- admin's own title and message. params carries the link (in the ?go= form
-- the emails and widgets already use) and the announcement's id:
--   {"announcement": 12, "link": "?go=tab&top=yonsei&view=boards"}
--   {"announcement": 13, "link": "?go=settings&page=notify"}
--   {"announcement": 14}                        (no link)
-- The bell, the website's service worker and the iPhone app (send-push's
-- apns.ts) show the title and message as written; pressing one opens the
-- notification by id (?notif=), and the page follows its link.
--
-- Push and in-app only, never email. A person who switched Announcements
-- off in Settings > Notifications (notification_prefs.in_app = false for
-- 'announcement') is skipped; push follows its own switch through the
-- existing notifications_push trigger. Accounts waiting out their 30-day
-- deletion are skipped too.
--
-- Audiences: 'all' (everyone), 'yonsei' (profiles.workspace_kind = 'yonsei'),
-- 'chosen' (the ids passed in).
--
-- Every function checks current_is_admin() itself. Only the two the page
-- calls are granted, to authenticated. The announcements table is the
-- admin's record of what went out (the "last sent" list); only the admin
-- reads it, nobody writes it directly.
--
-- Idempotent: safe to run again.

create table if not exists public.announcements (
  id bigint generated always as identity primary key,
  title text not null check (char_length(title) between 1 and 80),
  body text not null default '' check (char_length(body) <= 300),
  link text check (link is null or link ~ '^\?go=(tab&top=[a-z]{1,20}(&view=[a-z]{1,20})?|settings(&page=[a-z]{1,20})?)$'),
  audience text not null check (audience in ('all', 'yonsei', 'chosen')),
  sent_count integer not null default 0,
  sent_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create index if not exists announcements_created_idx on public.announcements (created_at desc);
alter table public.announcements enable row level security;
revoke all on public.announcements from public, anon, authenticated;
grant select on public.announcements to authenticated;

drop policy if exists announcements_admin_read on public.announcements;
create policy announcements_admin_read on public.announcements for select to authenticated
  using ((select public.current_is_admin()));
-- The database's 2FA gate, as on every other table (security audit, 9 Dec).
drop policy if exists mfa_required on public.announcements;
create policy mfa_required on public.announcements as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));

-- Who an announcement reaches. Not granted to anyone: only the two admin
-- functions below call it.
create or replace function public._announcement_recipients(p_audience text, p_user_ids uuid[])
returns table (user_id uuid)
language sql stable security definer set search_path = public, pg_temp as $$
  select p.id
  from profiles p
  join auth.users u on u.id = p.id
  where p.deletion_scheduled_at is null
    and case p_audience
          when 'all' then true
          when 'yonsei' then p.workspace_kind = 'yonsei'
          when 'chosen' then p.id = any (coalesce(p_user_ids, '{}'::uuid[]))
          else false
        end
    and wants_in_app_notification(p.id, 'announcement');
$$;
revoke execute on function public._announcement_recipients(text, uuid[]) from public, anon, authenticated;

-- How many people an announcement would reach right now (the page asks
-- "Send to {n} people?" with it).
create or replace function public.admin_announcement_count(p_audience text, p_user_ids uuid[] default null)
returns integer
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not current_is_admin() then
    raise exception 'Not authorized.';
  end if;
  if p_audience is null or p_audience not in ('all', 'yonsei', 'chosen') then
    raise exception 'unknown audience';
  end if;
  return (select count(*)::integer from _announcement_recipients(p_audience, p_user_ids));
end;
$$;
revoke execute on function public.admin_announcement_count(text, uuid[]) from public, anon;
grant execute on function public.admin_announcement_count(text, uuid[]) to authenticated;

-- Sends it: one notifications row per recipient (each one pushed by the
-- notifications_push trigger), and one announcements row for the record.
-- Returns {"id": <announcement id>, "sent": <rows written>}.
create or replace function public.admin_send_announcement(
  p_title text,
  p_body text,
  p_link text,
  p_audience text,
  p_user_ids uuid[] default null
)
returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_title text := btrim(coalesce(p_title, ''));
  v_body text := btrim(coalesce(p_body, ''));
  v_link text := nullif(btrim(coalesce(p_link, '')), '');
  v_id bigint;
  v_sent integer;
begin
  if not current_is_admin() then
    raise exception 'Not authorized.';
  end if;
  if v_title = '' then
    raise exception 'announcement_title_required';
  end if;
  if char_length(v_title) > 80 then
    raise exception 'announcement_title_too_long';
  end if;
  if char_length(v_body) > 300 then
    raise exception 'announcement_body_too_long';
  end if;
  if v_link is not null and v_link !~ '^\?go=(tab&top=[a-z]{1,20}(&view=[a-z]{1,20})?|settings(&page=[a-z]{1,20})?)$' then
    raise exception 'announcement_bad_link';
  end if;
  if p_audience is null or p_audience not in ('all', 'yonsei', 'chosen') then
    raise exception 'unknown audience';
  end if;
  if p_audience = 'chosen' and coalesce(cardinality(p_user_ids), 0) = 0 then
    raise exception 'announcement_no_recipients';
  end if;

  insert into announcements (title, body, link, audience, sent_by)
  values (v_title, v_body, v_link, p_audience, auth.uid())
  returning id into v_id;

  insert into notifications (user_id, type, title, body, params)
  select r.user_id, 'announcement', v_title, nullif(v_body, ''),
         jsonb_strip_nulls(jsonb_build_object('announcement', v_id, 'link', v_link))
  from _announcement_recipients(p_audience, p_user_ids) r;
  get diagnostics v_sent = row_count;

  update announcements set sent_count = v_sent where id = v_id;
  return jsonb_build_object('id', v_id, 'sent', v_sent);
end;
$$;
revoke execute on function public.admin_send_announcement(text, text, text, text, uuid[]) from public, anon;
grant execute on function public.admin_send_announcement(text, text, text, text, uuid[]) to authenticated;
