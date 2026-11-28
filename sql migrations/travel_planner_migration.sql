-- Travel planner. A trip IS a vacation (the same row Expenses uses), so the
-- plan, the bookings and the expenses of one trip share its members, dates
-- and invites. Adds:
--   * vacations: destination, time zone, cover picture, updated_at
--   * vacation_members.can_edit: the owner's per-member edit switch
--     (default on, so every member can change the plan until it is turned off)
--   * trip_stops: the days' stops in order, plus the ideas list (day IS NULL)
--   * trip_bookings: flights, stays and other bookings
--   * trip_share_links + trip_public(): a view-only link that works signed out
--   * core members are added to each other's trips (new and existing)
--   * app_config + maps_browser_config(): the Google Maps browser key and map
--     id live in the database, not in the public repo
--
-- Google's terms: only a place's id may be kept for good; coordinates may be
-- cached for at most 30 days (coords_at says when they were fetched, and the
-- page refreshes them after that). Names are the user's own titles.

-- ---------------------------------------------------------------- vacations
alter table vacations
  add column if not exists destination text check (char_length(destination) <= 200),
  add column if not exists time_zone text check (char_length(time_zone) <= 64),
  add column if not exists cover_url text check (char_length(cover_url) <= 1000),
  add column if not exists updated_at timestamptz not null default now();

alter table vacation_members
  add column if not exists can_edit boolean not null default true;

-- Owner, or an accepted member whose edit switch is on.
create or replace function can_edit_trip(vid uuid, uid uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists(
    select 1 from vacation_members
    where vacation_id = vid and user_id = uid and status = 'accepted'
      and (role = 'owner' or can_edit)
  );
$$;
revoke all on function can_edit_trip(uuid, uuid) from public;
grant execute on function can_edit_trip(uuid, uuid) to authenticated;

-- Editors may now change the trip's details (name, dates, destination, cover);
-- deleting the trip stays the owner's.
drop policy if exists vacations_update on vacations;
create policy vacations_update on vacations for update to authenticated
  using (can_edit_trip(id, auth.uid()))
  with check (can_edit_trip(id, auth.uid()));

create or replace function trip_touch_updated_at()
returns trigger language plpgsql set search_path = public as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists vacations_touch on vacations;
create trigger vacations_touch before update on vacations
  for each row execute function trip_touch_updated_at();

-- The owner's switch. The owner's own row is never switched off.
create or replace function trip_set_member_edit(p_vacation_id uuid, p_user_id uuid, p_can_edit boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not is_vacation_owner(p_vacation_id, auth.uid()) then
    raise exception 'Only the owner can change who edits';
  end if;
  update vacation_members set can_edit = coalesce(p_can_edit, true)
  where vacation_id = p_vacation_id and user_id = p_user_id and role <> 'owner';
end;
$$;
revoke all on function trip_set_member_edit(uuid, uuid, boolean) from public;
grant execute on function trip_set_member_edit(uuid, uuid, boolean) to authenticated;

-- ---------------------------------------------------------------- stops
create table if not exists trip_stops (
  id uuid primary key default gen_random_uuid(),
  vacation_id uuid not null references vacations(id) on delete cascade,
  day date,                                   -- NULL = the ideas list
  sort_order double precision not null default 0,
  title text not null check (char_length(title) between 1 and 200),
  note text check (char_length(note) <= 4000),
  place_id text check (char_length(place_id) <= 300),
  lat double precision check (lat between -90 and 90),
  lng double precision check (lng between -180 and 180),
  coords_at timestamptz,
  start_time time,                            -- wall time at the place
  duration_min integer check (duration_min between 0 and 1440),
  leg_mode text check (leg_mode in ('walk', 'transit', 'car')),  -- how you get here from the stop before
  visited_at timestamptz,
  created_by uuid default auth.uid() references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists trip_stops_trip_day on trip_stops (vacation_id, day, sort_order);

alter table trip_stops enable row level security;
drop policy if exists trip_stops_select on trip_stops;
drop policy if exists trip_stops_insert on trip_stops;
drop policy if exists trip_stops_update on trip_stops;
drop policy if exists trip_stops_delete on trip_stops;
create policy trip_stops_select on trip_stops for select to authenticated
  using (is_vacation_member(vacation_id, auth.uid()));
create policy trip_stops_insert on trip_stops for insert to authenticated
  with check (can_edit_trip(vacation_id, auth.uid()));
create policy trip_stops_update on trip_stops for update to authenticated
  using (can_edit_trip(vacation_id, auth.uid()))
  with check (can_edit_trip(vacation_id, auth.uid()));
create policy trip_stops_delete on trip_stops for delete to authenticated
  using (can_edit_trip(vacation_id, auth.uid()));

drop trigger if exists trip_stops_touch on trip_stops;
create trigger trip_stops_touch before update on trip_stops
  for each row execute function trip_touch_updated_at();

-- "Visited" is a tick anyone on the trip may set, editor or not (it is what
-- the widget's check button sends, and a viewer is still on the trip).
create or replace function trip_set_visited(p_stop_id uuid, p_visited boolean)
returns void language plpgsql security definer set search_path = public as $$
declare vid uuid;
begin
  select vacation_id into vid from trip_stops where id = p_stop_id;
  if vid is null or not is_vacation_member(vid, auth.uid()) then
    raise exception 'Not on this trip';
  end if;
  update trip_stops set visited_at = case when p_visited then coalesce(visited_at, now()) else null end
  where id = p_stop_id;
end;
$$;
revoke all on function trip_set_visited(uuid, boolean) from public;
grant execute on function trip_set_visited(uuid, boolean) to authenticated;

-- ---------------------------------------------------------------- bookings
create table if not exists trip_bookings (
  id uuid primary key default gen_random_uuid(),
  vacation_id uuid not null references vacations(id) on delete cascade,
  kind text not null default 'other' check (kind in ('flight', 'stay', 'train', 'bus', 'car', 'other')),
  title text not null check (char_length(title) between 1 and 200),
  code text check (char_length(code) <= 100),          -- confirmation / booking reference
  starts_at timestamp,                                  -- wall time where it starts
  ends_at timestamp,                                    -- wall time where it ends
  from_text text check (char_length(from_text) <= 200),
  to_text text check (char_length(to_text) <= 200),
  place_id text check (char_length(place_id) <= 300),
  lat double precision check (lat between -90 and 90),
  lng double precision check (lng between -180 and 180),
  coords_at timestamptz,
  note text check (char_length(note) <= 4000),
  created_by uuid default auth.uid() references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists trip_bookings_trip on trip_bookings (vacation_id, starts_at);

alter table trip_bookings enable row level security;
drop policy if exists trip_bookings_select on trip_bookings;
drop policy if exists trip_bookings_insert on trip_bookings;
drop policy if exists trip_bookings_update on trip_bookings;
drop policy if exists trip_bookings_delete on trip_bookings;
create policy trip_bookings_select on trip_bookings for select to authenticated
  using (is_vacation_member(vacation_id, auth.uid()));
create policy trip_bookings_insert on trip_bookings for insert to authenticated
  with check (can_edit_trip(vacation_id, auth.uid()));
create policy trip_bookings_update on trip_bookings for update to authenticated
  using (can_edit_trip(vacation_id, auth.uid()))
  with check (can_edit_trip(vacation_id, auth.uid()));
create policy trip_bookings_delete on trip_bookings for delete to authenticated
  using (can_edit_trip(vacation_id, auth.uid()));

drop trigger if exists trip_bookings_touch on trip_bookings;
create trigger trip_bookings_touch before update on trip_bookings
  for each row execute function trip_touch_updated_at();

-- ---------------------------------------------------------------- view-only link
-- No client policies at all: made and removed through the two functions, so a
-- slug is always server-made and unguessable.
create table if not exists trip_share_links (
  vacation_id uuid primary key references vacations(id) on delete cascade,
  slug text not null unique,
  created_by uuid default auth.uid() references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table trip_share_links enable row level security;
drop policy if exists trip_share_links_select on trip_share_links;
create policy trip_share_links_select on trip_share_links for select to authenticated
  using (is_vacation_member(vacation_id, auth.uid()));

-- Turns the link on (returns the slug, the same one if it already exists) or
-- off (returns NULL). Editors only.
create or replace function trip_share_link(p_vacation_id uuid, p_on boolean)
returns text language plpgsql security definer set search_path = public as $$
declare s text;
begin
  if not can_edit_trip(p_vacation_id, auth.uid()) then
    raise exception 'Only someone who can edit this trip can share it';
  end if;
  if not coalesce(p_on, false) then
    delete from trip_share_links where vacation_id = p_vacation_id;
    return null;
  end if;
  select slug into s from trip_share_links where vacation_id = p_vacation_id;
  if s is null then
    s := replace(gen_random_uuid()::text, '-', '');
    insert into trip_share_links (vacation_id, slug) values (p_vacation_id, s);
  end if;
  return s;
end;
$$;
revoke all on function trip_share_link(uuid, boolean) from public;
grant execute on function trip_share_link(uuid, boolean) to authenticated;

-- What the link shows: the trip, its planned days (not the ideas list) and
-- its bookings without their confirmation codes or notes.
create or replace function trip_public(p_slug text)
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'trip', jsonb_build_object(
      'name', v.name, 'date_start', v.date_start, 'date_end', v.date_end,
      'destination', v.destination, 'time_zone', v.time_zone, 'cover_url', v.cover_url),
    'stops', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', s.id, 'day', s.day, 'sort_order', s.sort_order, 'title', s.title, 'note', s.note,
        'place_id', s.place_id, 'lat', s.lat, 'lng', s.lng, 'start_time', s.start_time,
        'duration_min', s.duration_min, 'leg_mode', s.leg_mode, 'visited', s.visited_at is not null)
        order by s.day, s.sort_order)
      from trip_stops s where s.vacation_id = v.id and s.day is not null), '[]'::jsonb),
    'bookings', coalesce((
      select jsonb_agg(jsonb_build_object(
        'kind', b.kind, 'title', b.title, 'starts_at', b.starts_at, 'ends_at', b.ends_at,
        'from_text', b.from_text, 'to_text', b.to_text)
        order by b.starts_at nulls last)
      from trip_bookings b where b.vacation_id = v.id), '[]'::jsonb))
  from trip_share_links l join vacations v on v.id = l.vacation_id
  where l.slug = p_slug and char_length(p_slug) = 32;
$$;
revoke all on function trip_public(text) from public;
grant execute on function trip_public(text) to anon, authenticated;

-- ---------------------------------------------------------------- core members
-- Core members are on each other's trips without an invite, like everything
-- else they share. create_vacation adds them as accepted members.
create or replace function create_vacation(p_name text, p_date_start date, p_date_end date, p_currency text)
returns uuid language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); vid uuid;
begin
  if me is null then raise exception 'Not authenticated'; end if;
  insert into vacations (name, date_start, date_end, currency, created_by)
    values (p_name, p_date_start, p_date_end, p_currency, me) returning id into vid;
  insert into vacation_members (vacation_id, user_id, status, role, invited_by, responded_at)
    values (vid, me, 'accepted', 'owner', me, now());
  if is_core_member(me) then
    insert into vacation_members (vacation_id, user_id, status, role, invited_by, responded_at)
      select vid, p.id, 'accepted', 'member', me, now()
      from profiles p where p.is_core_member and p.id <> me
    on conflict (vacation_id, user_id) do nothing;
  end if;
  return vid;
end;
$$;

-- The trips core members already have.
insert into vacation_members (vacation_id, user_id, status, role, invited_by, responded_at)
  select v.id, p.id, 'accepted', 'member', v.created_by, now()
  from vacations v join profiles p on p.is_core_member and p.id <> v.created_by
  where is_core_member(v.created_by)
on conflict (vacation_id, user_id) do update
  set status = 'accepted', responded_at = now()
  where vacation_members.status <> 'accepted';

-- ---------------------------------------------------------------- maps key
-- The browser key is public by nature (every visitor's page uses it); it is
-- restricted to this site's addresses and to two APIs in Google's console.
-- Kept here so it is not committed to the public repo. Set it with:
--   insert into app_config (key, value) values ('maps_browser_key', '<key>')
--   on conflict (key) do update set value = excluded.value, updated_at = now();
-- and optionally 'maps_map_id' (a Map ID from Google's console; without one
-- the page uses Google's DEMO_MAP_ID).
create table if not exists app_config (
  key text primary key,
  value text not null,
  updated_at timestamptz not null default now()
);
alter table app_config enable row level security;

create or replace function maps_browser_config()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'key', (select value from app_config where key = 'maps_browser_key'),
    'map_id', (select value from app_config where key = 'maps_map_id'));
$$;
revoke all on function maps_browser_config() from public;
grant execute on function maps_browser_config() to anon, authenticated;

-- ---------------------------------------------------------------- realtime
do $$
begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'trip_stops') then
    alter publication supabase_realtime add table trip_stops;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'trip_bookings') then
    alter publication supabase_realtime add table trip_bookings;
  end if;
end $$;
