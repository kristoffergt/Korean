-- Guests (people trying the site without an account) read more, and admins
-- pin messages (11 Dec, his picks: guests "should have relative freedom";
-- the GSIS course list, the notice board and the grammar reference are open
-- to read; "Yonsei guests read the Y GSIS group (read-only) and everyone can
-- see the everyone chat"; "allow admins to pin messages in those group chats
-- if the admin is part of it"). The CDC job postings stay closed (they come
-- from behind a Yonsei login).

-- 1. Reads for visitors who are not signed in.
drop policy if exists course_listings_guest_read on public.course_listings;
create policy course_listings_guest_read on public.course_listings for select to anon using (true);
grant select on public.course_listings to anon;
drop policy if exists course_listing_sources_guest_read on public.course_listing_sources;
create policy course_listing_sources_guest_read on public.course_listing_sources for select to anon using (true);
grant select on public.course_listing_sources to anon;
drop policy if exists grammar_points_guest_read on public.grammar_points;
create policy grammar_points_guest_read on public.grammar_points for select to anon using (true);
grant select on public.grammar_points to anon;

-- 2. Pins: when and by whom. Set only through pin_circle_message.
alter table public.circle_messages
  add column if not exists pinned_at timestamptz,
  add column if not exists pinned_by uuid references auth.users(id) on delete set null;

-- An admin pins or unpins a message in a group chat or the circle chat they
-- can see; never a direct message.
create or replace function public.pin_circle_message(p_id uuid, p_pin boolean)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  m circle_messages;
  at timestamptz;
begin
  if not current_is_admin() then
    raise exception 'not_admin' using errcode = '42501';
  end if;
  select * into m from circle_messages where id = p_id;
  if not found then
    raise exception 'not_found' using errcode = 'P0002';
  end if;
  if m.recipient_id is not null or not can_see_circle_message(auth.uid(), m.sender_id, m.recipient_id, m.group_id) then
    raise exception 'not_member' using errcode = '42501';
  end if;
  at := case when p_pin then now() else null end;
  update circle_messages set pinned_at = at, pinned_by = case when p_pin then auth.uid() else null end where id = p_id;
  return at;
end;
$$;
revoke all on function public.pin_circle_message(uuid, boolean) from public;
grant execute on function public.pin_circle_message(uuid, boolean) to authenticated;

-- 3. The chats a guest reads: the circle chat as the admin sees it, and the
-- Y GSIS group when asked for. The newest 300 messages, with each sender's
-- name and colour; no file paths, edit history, mentions or cards.
create or replace function public.guest_chat(p_yonsei boolean)
returns jsonb language sql stable security definer set search_path = public as $$
  with admins as (select id from auth.users where is_admin_user(id)),
  grp as (select id, name from circle_chat_groups where system_key = 'yonsei' and p_yonsei limit 1),
  msgs as (
    select m.* from circle_messages m
    where m.recipient_id is null and (
      (m.group_id is null and exists (select 1 from admins a where a.id = m.sender_id or shared_circle(a.id, m.sender_id) is true))
      or (m.group_id is not null and m.group_id = (select id from grp)))
    order by m.created_at desc
    limit 300)
  select jsonb_build_object(
    'group', (select jsonb_build_object('id', g.id, 'name', g.name) from grp g),
    'messages', coalesce((select jsonb_agg(jsonb_build_object(
        'id', m.id, 'sender_id', m.sender_id, 'group_id', m.group_id, 'body', m.body, 'created_at', m.created_at,
        'kind', m.kind, 'reply_to', m.reply_to, 'edited_at', m.edited_at, 'attachment_name', m.attachment_name,
        'attachment_type', m.attachment_type, 'checklist', m.checklist, 'checks', m.checks, 'reactions', m.reactions,
        'checklist_split', m.checklist_split, 'pinned_at', m.pinned_at) order by m.created_at) from msgs m), '[]'::jsonb),
    'people', coalesce((select jsonb_object_agg(p.id, jsonb_build_object('name', p.display_name, 'color', p.color))
      from profiles p where p.id in (select sender_id from msgs)), '{}'::jsonb));
$$;
revoke all on function public.guest_chat(boolean) from public;
grant execute on function public.guest_chat(boolean) to anon, authenticated;
