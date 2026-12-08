-- Itinerary upgrades (Dec 2026), on top of travel_planner_migration.sql:
--   * trip_stops.kind: what kind of place a stop is (our own list, guessed from
--     Google's place types when a place is picked, changeable by hand), and
--     trip_stops.link: a page of the stop's own (tickets, a menu);
--   * vacations.dest_*: the destination as a Google place, so place search is
--     aimed there and the map can show it before any stop has a pin (the
--     coordinates are fetched again after 30 days, like a stop's);
--   * trip_bookings.anchor: a stay with a place starts and ends each of its
--     days (the way out to the first stop and back from the last);
--   * expenses.trip_stop_id: the stop an expense was for, so a stop shows what
--     it cost and a day what it cost in all.

alter table trip_stops
  add column if not exists kind text check (kind in ('sight', 'museum', 'food', 'cafe', 'bar', 'shop', 'park', 'stay', 'transport', 'other')),
  add column if not exists link text check (char_length(link) <= 1000);

alter table vacations
  add column if not exists dest_place_id text check (char_length(dest_place_id) <= 300),
  add column if not exists dest_lat double precision check (dest_lat between -90 and 90),
  add column if not exists dest_lng double precision check (dest_lng between -180 and 180),
  add column if not exists dest_coords_at timestamptz;

alter table trip_bookings
  add column if not exists anchor boolean not null default true;

alter table expenses
  add column if not exists trip_stop_id uuid references trip_stops(id) on delete set null;
create index if not exists expenses_trip_stop on expenses (trip_stop_id) where trip_stop_id is not null;

-- An expense can only point at a stop of its own trip.
create or replace function expenses_stop_same_trip()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.trip_stop_id is not null and not exists (
    select 1 from trip_stops s where s.id = new.trip_stop_id and s.vacation_id = new.vacation_id
  ) then
    raise exception 'That stop is on another trip';
  end if;
  return new;
end;
$$;
drop trigger if exists expenses_stop_same_trip on expenses;
create trigger expenses_stop_same_trip before insert or update of trip_stop_id, vacation_id on expenses
  for each row execute function expenses_stop_same_trip();
