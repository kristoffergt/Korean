-- One Yonsei group chat that people join by choosing the Yonsei affiliation
-- (real-user request, 9 Dec: "when people sign up and they choose yonsei
-- affiliation add them automatically to a yonsei group chat ... like just the
-- chat thing, not friends"). Only the chat: nobody is linked or shares
-- anything by being in it. Accounts that had already chosen Yonsei before this
-- are not added (his answer, 9 Dec); they join by switching to Yonsei again.
--
-- The group is a circle_chat_groups row with system_key 'yonsei'. Picking
-- Yonsei (on the setup screen or later in settings) adds the account;
-- switching to another kind takes it out. Nobody can rename the group or add
-- people to it by hand, anyone can leave, and only an admin
-- (is_admin_user) can remove someone. It is never deleted when it empties.

alter table public.circle_chat_groups add column if not exists system_key text;
create unique index if not exists circle_chat_groups_system_key_idx
  on public.circle_chat_groups(system_key) where system_key is not null;

insert into public.circle_chat_groups (name, created_by, system_key)
select 'Yonsei GSIS', null, 'yonsei'
where not exists (select 1 from public.circle_chat_groups where system_key = 'yonsei');

create or replace function public.profiles_yonsei_chat()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  gid uuid;
  was boolean := tg_op = 'UPDATE' and old.workspace_kind is not distinct from 'yonsei';
  now_yonsei boolean := new.workspace_kind is not distinct from 'yonsei';
begin
  if was = now_yonsei then return new; end if;
  select id into gid from circle_chat_groups where system_key = 'yonsei';
  if gid is null then return new; end if;
  if now_yonsei then
    insert into circle_chat_group_members (group_id, user_id, added_by)
    values (gid, new.id, null)
    on conflict do nothing;
  else
    delete from circle_chat_group_members where group_id = gid and user_id = new.id;
  end if;
  return new;
end;
$$;
revoke all on function public.profiles_yonsei_chat() from public, anon, authenticated;

drop trigger if exists profiles_yonsei_chat on public.profiles;
create trigger profiles_yonsei_chat
  after insert or update of workspace_kind on public.profiles
  for each row execute function public.profiles_yonsei_chat();

-- The hand-made group actions, with the system group's limits.
create or replace function public.rename_chat_group(p_group uuid, p_name text)
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  nm text := btrim(coalesce(p_name, ''));
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if not in_chat_group(p_group, uid) then raise exception 'not allowed' using errcode = '42501'; end if;
  if exists (select 1 from circle_chat_groups where id = p_group and system_key is not null) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if nm = '' or length(nm) > 60 then raise exception 'bad name' using errcode = '22023'; end if;
  update circle_chat_groups set name = nm where id = p_group;
  return nm;
end;
$$;

create or replace function public.add_chat_group_members(p_group uuid, p_members uuid[])
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  x uuid;
  n integer;
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if not in_chat_group(p_group, uid) then raise exception 'not allowed' using errcode = '42501'; end if;
  if exists (select 1 from circle_chat_groups where id = p_group and system_key is not null) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  foreach x in array coalesce(p_members, '{}'::uuid[]) loop
    if x is not null and x <> uid and shared_circle(uid, x) is not true then
      raise exception 'not in your circle' using errcode = '42501';
    end if;
  end loop;
  if (select count(*) from circle_chat_group_members where group_id = p_group)
     + coalesce(array_length(p_members, 1), 0) > 31 then
    raise exception 'too many' using errcode = '22023';
  end if;
  insert into circle_chat_group_members (group_id, user_id, added_by)
    select p_group, v, uid from unnest(coalesce(p_members, '{}'::uuid[])) as v
     where v is not null and v <> uid
    on conflict do nothing;
  get diagnostics n = row_count;
  return n;
end;
$$;

create or replace function public.remove_chat_group_member(p_group uuid, p_user uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  g circle_chat_groups%rowtype;
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  select * into g from circle_chat_groups where id = p_group for update;
  if not found or not in_chat_group(p_group, uid) then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_user = uid then raise exception 'leave instead' using errcode = '22023'; end if;
  if g.system_key is not null then
    if is_admin_user(uid) is not true then raise exception 'not allowed' using errcode = '42501'; end if;
  elsif g.created_by is distinct from uid then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  delete from circle_chat_group_members where group_id = p_group and user_id = p_user;
end;
$$;

create or replace function public.leave_chat_group(p_group uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  g circle_chat_groups%rowtype;
  heir uuid;
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  select * into g from circle_chat_groups where id = p_group for update;
  if not found or not in_chat_group(p_group, uid) then raise exception 'not allowed' using errcode = '42501'; end if;
  delete from circle_chat_group_members where group_id = p_group and user_id = uid;
  -- The Yonsei group stays, with no owner, however many leave.
  if g.system_key is not null then return; end if;
  select user_id into heir from circle_chat_group_members
   where group_id = p_group order by added_at, user_id limit 1;
  if heir is null then
    delete from circle_chat_groups where id = p_group;
  elsif g.created_by is not distinct from uid then
    update circle_chat_groups set created_by = heir where id = p_group;
  end if;
end;
$$;

revoke all on function public.rename_chat_group(uuid, text) from public, anon;
revoke all on function public.add_chat_group_members(uuid, uuid[]) from public, anon;
revoke all on function public.remove_chat_group_member(uuid, uuid) from public, anon;
revoke all on function public.leave_chat_group(uuid) from public, anon;
grant execute on function public.rename_chat_group(uuid, text) to authenticated;
grant execute on function public.add_chat_group_members(uuid, uuid[]) to authenticated;
grant execute on function public.remove_chat_group_member(uuid, uuid) to authenticated;
grant execute on function public.leave_chat_group(uuid) to authenticated;
