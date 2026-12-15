-- Chat safety for App Review guideline 1.2 (16 Dec: "Well let's get this done
-- then"). Anyone who picks Yonsei joins the Yonsei GSIS group chat, so
-- strangers can write to each other there. Three things:
--
--   REPORT a message: rpc report_circle_message files it with the admin in
--   the suggestions table (kind 'report'), with the message's text, who sent
--   it and where, copied by the database so a report cannot be made up. The
--   bell row, the push and the email go out through notify_new_suggestion,
--   like suggestions and issue reports.
--
--   BLOCK a person: a row in chat_blocks, written only by rpc block_chat_user,
--   which also files a report (kind 'block'), so the admin hears of every
--   block. A block hides everything that person sends from the blocker in
--   every chat (can_see_circle_message) and stops direct messages between
--   the two either way (the insert policy). Unblocking is deleting the row.
--
--   The word filter is its own generated migration,
--   chat_word_filter_migration.sql.
--
-- All create-or-replace / if-not-exists: running it again is safe.

-- ---------- blocks ----------
create table if not exists public.chat_blocks (
  blocker uuid not null default auth.uid() references auth.users(id) on delete cascade,
  blocked uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker, blocked),
  constraint chat_blocks_not_self check (blocker <> blocked)
);
create index if not exists chat_blocks_blocked on public.chat_blocks (blocked);

alter table public.chat_blocks enable row level security;
-- Your own blocks only: nobody learns who blocked them from this table.
drop policy if exists chat_blocks_select_own on public.chat_blocks;
create policy chat_blocks_select_own on public.chat_blocks for select to authenticated
  using (blocker = auth.uid());
drop policy if exists chat_blocks_delete_own on public.chat_blocks;
create policy chat_blocks_delete_own on public.chat_blocks for delete to authenticated
  using (blocker = auth.uid());
-- No insert policy: a block goes in only through block_chat_user, which files
-- the report with it.
drop policy if exists mfa_required on public.chat_blocks;
create policy mfa_required on public.chat_blocks as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));

grant select, delete on public.chat_blocks to authenticated;

do $$
begin
  if not exists (select 1 from pg_publication_tables
                  where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'chat_blocks') then
    alter publication supabase_realtime add table public.chat_blocks;
  end if;
end;
$$;

-- Whether the signed-in person and p_other have a block between them, either
-- way. For the insert policy, so it answers only about the caller.
create or replace function public.chat_block_between(p_other uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(auth.uid() is not null and p_other is not null and exists (
    select 1 from chat_blocks
     where (blocker = auth.uid() and blocked = p_other)
        or (blocker = p_other and blocked = auth.uid())), false);
$$;
revoke all on function public.chat_block_between(uuid) from public, anon;
grant execute on function public.chat_block_between(uuid) to authenticated;

-- THE one answer to "may this person see this message", as in
-- circle_chat_groups_migration.sql, plus: never what somebody you blocked
-- sent. Realtime goes by the select policy too, so their new messages never
-- reach the blocker's devices.
create or replace function public.can_see_circle_message(p_viewer uuid, p_sender uuid, p_recipient uuid, p_group uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(p_viewer is not null and case
    when p_group is not null then in_chat_group(p_group, p_viewer)
    else p_sender = p_viewer
         or p_recipient = p_viewer
         or (p_recipient is null and shared_circle(p_viewer, p_sender))
  end
  and (p_sender is null or p_sender = p_viewer or not exists (
    select 1 from chat_blocks b where b.blocker = p_viewer and b.blocked = p_sender)), false);
$$;
revoke all on function public.can_see_circle_message(uuid, uuid, uuid, uuid) from public, anon;
grant execute on function public.can_see_circle_message(uuid, uuid, uuid, uuid) to authenticated;

-- The insert policy from circle_message_replies_history_migration.sql, plus:
-- no direct message across a block, either way.
drop policy if exists "circle_messages_insert" on public.circle_messages;
create policy "circle_messages_insert" on public.circle_messages for insert to authenticated
  with check (
    sender_id = auth.uid()
    and (case when group_id is not null
              then recipient_id is null and in_chat_group(group_id, auth.uid())
              else recipient_id is null or shared_circle(auth.uid(), recipient_id) end)
    and (recipient_id is null or chat_block_between(recipient_id) is not true)
    and kind = 'text' and ref_message is null
    and checks = '{}'::jsonb and reactions = '{}'::jsonb
    and edited_at is null
    and edit_history = '[]'::jsonb
    and (reply_to is null or circle_reply_ok(reply_to, sender_id, recipient_id, group_id))
  );

-- ---------- reports, in the suggestions table ----------
alter table public.suggestions
  add column if not exists report_message uuid,
  add column if not exists report_user uuid references auth.users(id) on delete set null,
  add column if not exists report_text text,
  add column if not exists report_where text;
alter table public.suggestions drop constraint if exists suggestions_kind_check;
alter table public.suggestions add constraint suggestions_kind_check
  check (kind in ('suggestion', 'issue', 'report', 'block'));
alter table public.suggestions drop constraint if exists suggestions_report_text_check;
alter table public.suggestions add constraint suggestions_report_text_check
  check (report_text is null or char_length(report_text) <= 4200);
-- A report or a block is written only by the two functions below (they run
-- as the table's owner), never by a plain insert.
drop policy if exists suggestions_insert_own on public.suggestions;
create policy suggestions_insert_own on public.suggestions for insert to authenticated
  with check (user_id = auth.uid() and read_at is null and kind in ('suggestion', 'issue')
              and report_message is null and report_user is null and report_text is null and report_where is null);

-- Suggestions and issue reports keep their 5 an hour; reports and blocks get
-- 30 an hour of their own, so a flood in a chat can still be reported.
create or replace function public.suggestions_rate_limit()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.kind in ('report', 'block') then
    if (select count(*) from suggestions where user_id = new.user_id and kind in ('report', 'block')
         and created_at > now() - interval '1 hour') >= 30 then
      raise exception 'suggestion_rate' using errcode = 'P0001';
    end if;
  elsif (select count(*) from suggestions where user_id = new.user_id and kind in ('suggestion', 'issue')
          and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'suggestion_rate' using errcode = 'P0001';
  end if;
  if exists (select 1 from jsonb_array_elements(coalesce(new.attachments, '[]'::jsonb)) e
             where coalesce(e->>'path', '') not like new.user_id::text || '/%'
                or char_length(coalesce(e->>'name', '')) > 200) then
    raise exception 'suggestion_files' using errcode = 'P0001';
  end if;
  new.body := btrim(new.body);
  return new;
end;
$$;
revoke all on function public.suggestions_rate_limit() from public;

-- Where a message was: 'Everyone', 'Group: <name>' or 'Direct message'.
create or replace function public.circle_message_where(p_recipient uuid, p_group uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select case
    when p_group is not null then 'Group: ' || coalesce((select name from circle_chat_groups where id = p_group), '?')
    when p_recipient is not null then 'Direct message'
    else 'Everyone'
  end;
$$;
revoke all on function public.circle_message_where(uuid, uuid) from public, anon;

-- Report a message somebody else sent, that you can see. The reason may be
-- empty. Answers the new report's id.
create or replace function public.report_circle_message(p_message uuid, p_reason text default null,
  p_lang text default null, p_in_app boolean default false)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  m circle_messages%rowtype;
  why text := left(btrim(coalesce(p_reason, '')), 1000);
  new_id bigint;
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  select * into m from circle_messages where id = p_message;
  if not found or m.sender_id = uid
     or can_see_circle_message(uid, m.sender_id, m.recipient_id, m.group_id) is not true then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  insert into suggestions (user_id, kind, body, lang, page, in_app, report_message, report_user, report_text, report_where)
  values (uid, 'report', coalesce(nullif(why, ''), 'No reason given.'), left(p_lang, 10), 'chat', coalesce(p_in_app, false),
          m.id, m.sender_id,
          left(coalesce(nullif(btrim(m.body), ''), m.attachment_name, ''), 4000),
          circle_message_where(m.recipient_id, m.group_id))
  returning id into new_id;
  return new_id;
end;
$$;
revoke all on function public.report_circle_message(uuid, text, text, boolean) from public, anon;
grant execute on function public.report_circle_message(uuid, text, text, boolean) to authenticated;

-- Block a person, and tell the admin. p_message is the message it was done
-- from, when there was one (its text goes into the report).
create or replace function public.block_chat_user(p_user uuid, p_message uuid default null,
  p_lang text default null, p_in_app boolean default false)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  m circle_messages%rowtype;
  have_msg boolean := false;
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if p_user is null or p_user = uid or not exists (select 1 from auth.users where id = p_user) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if p_message is not null then
    select * into m from circle_messages where id = p_message;
    have_msg := found and m.sender_id = p_user
      and can_see_circle_message(uid, m.sender_id, m.recipient_id, m.group_id) is true;
  end if;
  insert into chat_blocks (blocker, blocked) values (uid, p_user) on conflict do nothing;
  if not found then return; end if;
  insert into suggestions (user_id, kind, body, lang, page, in_app, report_message, report_user, report_text, report_where)
  values (uid, 'block', 'Blocked this person.', left(p_lang, 10), 'chat', coalesce(p_in_app, false),
          case when have_msg then m.id end, p_user,
          case when have_msg then left(coalesce(nullif(btrim(m.body), ''), m.attachment_name, ''), 4000) end,
          case when have_msg then circle_message_where(m.recipient_id, m.group_id) end);
end;
$$;
revoke all on function public.block_chat_user(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.block_chat_user(uuid, uuid, text, boolean) to authenticated;

-- The bell row (which sends the push) and the email to the admin, as in
-- issue_reports_migration.sql (now through queue_email), with the reported
-- message, who sent it, where, and a link to the admin's list.
create or replace function public.notify_new_suggestion()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  api_key text;
  admin_to text;
  who text;
  whom text;
  admin_id uuid;
  snippet text;
  what text;
  said text;
begin
  select coalesce(nullif(display_name, ''), 'Someone') into who from profiles where id = new.user_id;
  who := coalesce(who, 'Someone');
  if new.report_user is not null then
    select coalesce(nullif(display_name, ''), 'someone') into whom from profiles where id = new.report_user;
    whom := coalesce(whom, 'someone');
  end if;
  what := case new.kind when 'issue' then 'Issue report' when 'report' then 'Chat report'
                        when 'block' then 'Chat block' else 'Suggestion' end;
  said := case
    when new.kind = 'report' then who || ' reported a message from ' || whom || '.'
    when new.kind = 'block' then who || ' blocked ' || whom || '.'
    when new.kind = 'issue' then who || ' reported an issue.'
    else who || ' sent a suggestion.' end;
  snippet := case when new.kind in ('report', 'block')
    then coalesce(nullif(left(new.report_text, 180), ''), new.body)
    else case when char_length(new.body) > 180 then left(new.body, 177) || '...' else new.body end end;
  for admin_id in select id from auth.users where is_admin_user(id) loop
    perform create_notification(admin_id, 'suggestion', what || ' from ' || who, snippet,
      jsonb_build_object('suggestion_id', new.id, 'name', who, 'kind', new.kind, 'about', whom));
  end loop;

  select decrypted_secret into api_key from vault.decrypted_secrets where name = 'resend_api_key';
  select decrypted_secret into admin_to from vault.decrypted_secrets where name = 'admin_email';
  if api_key is null or admin_to is null then
    return new;
  end if;
  perform queue_email(jsonb_build_object(
      'from', 'Productivity Tracker <noreply@kristoffergt.com>',
      'to', admin_to,
      'subject', what || ' from ' || who,
      'html', email_shell(
        'Internal notification: ' || lower(what) || ' sent from the site.',
        '<p style="margin:0 0 6px;">' || html_escape(said) || '</p>' ||
        case when new.kind in ('report', 'block') then
          case when new.report_text is not null then
            '<p style="margin:0 0 4px;color:#6B6D72;">The message' ||
            case when new.report_where is not null then ' (' || html_escape(new.report_where) || ')' else '' end || ':</p>' ||
            '<p style="margin:0 0 10px;white-space:pre-wrap;border-left:3px solid #D4D4D8;padding-left:10px;">' || html_escape(new.report_text) || '</p>'
          else '' end ||
          case when new.kind = 'report' then
            '<p style="margin:0 0 10px;white-space:pre-wrap;">Reason: ' || html_escape(new.body) || '</p>'
          else '' end ||
          '<p style="margin:0 0 10px;"><a href="https://kristoffergt.com/?go=reports">Open the reports</a></p>'
        else
          '<p style="margin:0 0 10px;white-space:pre-wrap;">' || html_escape(new.body) || '</p>'
        end ||
        '<p style="margin:0;color:#6B6D72;">Language: ' || html_escape(coalesce(new.lang, '-')) ||
        '<br>Page: ' || html_escape(coalesce(new.page, '-')) ||
        '<br>From: ' || case when new.in_app then 'the iPhone app' else 'the website' end ||
        case when new.device is not null then '<br>Device: ' || html_escape(new.device) else '' end || '</p>'
      )
    )
  );
  return new;
end;
$$;
revoke all on function public.notify_new_suggestion() from public;
