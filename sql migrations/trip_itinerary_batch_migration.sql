-- Itinerary batch (15 Dec 2026), on top of trip_itinerary_migration.sql:
--   * trip_stops.alt_of: an alternative for another entry's slot (the pick).
--     Alternatives sit with their pick and are switched with it; only the
--     pick counts for the day's times, routes and the map. Deleting a pick
--     leaves its alternatives as ordinary entries (set null).
--   * trip_stops.warn_off: the warnings dismissed on an entry ('order',
--     'late', 'closed'), cleared by the page when its time changes.
--   * trip_stops.activity: the entry is an activity, and which kind.
--   * trip_stops.photos: pictures of the entry, [{id, p}] with p the path in
--     the private bucket trip-photos (<uploader uid>/<trip id>/<file>).
--   * trip_stops.leg_mode may be 'flight', trip_stops.kind may be 'airport'.
--   * trip_public leaves alternatives out of the view-only link.
-- The page checks for these columns and keeps working without them.

alter table public.trip_stops
  add column if not exists alt_of uuid references public.trip_stops(id) on delete set null,
  add column if not exists warn_off text[] check (warn_off is null or cardinality(warn_off) <= 10),
  add column if not exists activity text check (activity in ('tour', 'hike', 'show', 'class', 'sport', 'spa', 'water', 'event', 'other')),
  add column if not exists photos jsonb check (photos is null or (jsonb_typeof(photos) = 'array' and jsonb_array_length(photos) <= 12));
create index if not exists trip_stops_alt_of on public.trip_stops (alt_of) where alt_of is not null;

alter table public.trip_stops drop constraint if exists trip_stops_leg_mode_check;
alter table public.trip_stops add constraint trip_stops_leg_mode_check
  check (leg_mode in ('walk', 'transit', 'car', 'flight'));
alter table public.trip_stops drop constraint if exists trip_stops_kind_check;
alter table public.trip_stops add constraint trip_stops_kind_check
  check (kind in ('sight', 'museum', 'food', 'cafe', 'bar', 'shop', 'park', 'stay', 'transport', 'airport', 'other'));

-- An alternative belongs to an entry of the same trip, never to itself.
create or replace function trip_stops_alt_same_trip()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.alt_of is not null and (new.alt_of = new.id or not exists (
    select 1 from trip_stops s where s.id = new.alt_of and s.vacation_id = new.vacation_id
  )) then
    raise exception 'That entry is on another trip';
  end if;
  return new;
end;
$$;
drop trigger if exists trip_stops_alt_same_trip on public.trip_stops;
create trigger trip_stops_alt_same_trip before insert or update of alt_of, vacation_id on public.trip_stops
  for each row execute function trip_stops_alt_same_trip();

-- ---------------------------------------------------------------- pictures
-- Private bucket: the page shows them through signed links. The first folder
-- is the uploader, the second the trip, so a member of the trip can see them
-- and only someone who can edit it can add one.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('trip-photos', 'trip-photos', false, 10485760, array['image/jpeg', 'image/png', 'image/webp', 'image/heic', 'image/heif'])
on conflict (id) do nothing;

-- The trip id in a path, or NULL when the path has none.
create or replace function trip_photo_vid(p_name text)
returns uuid language sql immutable set search_path = public as $$
  select case when split_part(p_name, '/', 2) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    then split_part(p_name, '/', 2)::uuid else null end;
$$;
revoke all on function trip_photo_vid(text) from public;
grant execute on function trip_photo_vid(text) to authenticated;

drop policy if exists trip_photos_insert on storage.objects;
drop policy if exists trip_photos_select on storage.objects;
drop policy if exists trip_photos_delete on storage.objects;
create policy trip_photos_insert on storage.objects for insert to authenticated
  with check (
    bucket_id = 'trip-photos'
    and (storage.foldername(name))[1] = auth.uid()::text
    and coalesce(can_edit_trip(trip_photo_vid(name), auth.uid()), false)
  );
create policy trip_photos_select on storage.objects for select to authenticated
  using (
    bucket_id = 'trip-photos'
    and coalesce(is_vacation_member(trip_photo_vid(name), auth.uid()), false)
  );
-- Your own pictures, or any on a trip you own.
create policy trip_photos_delete on storage.objects for delete to authenticated
  using (
    bucket_id = 'trip-photos'
    and ((storage.foldername(name))[1] = auth.uid()::text
         or coalesce(is_vacation_owner(trip_photo_vid(name), auth.uid()), false))
  );

-- ---------------------------------------------------------------- view-only link
-- As in travel_planner_migration.sql, without alternatives.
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
      from trip_stops s where s.vacation_id = v.id and s.day is not null and s.alt_of is null), '[]'::jsonb),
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
