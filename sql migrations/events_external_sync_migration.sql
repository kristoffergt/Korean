-- Events from the Mac's calendars (Desk, the Mac app: desktop/mac), 15 Dec 2026.
-- Desk reads the calendars the person chooses (iCloud, Google through the
-- Mac's Internet Accounts, ...) and writes them into events through the
-- signed-in page, one row per event (each repeat of a series is its own
-- row). The Mac's id says which row is which, so a second sync updates and
-- removes instead of adding twice; a change made on the site goes back to
-- the Mac at the next sync, and when both sides changed the newer wins
-- (updated_at here against the Mac's own last-modified time).
--
--   ext_source   'mac' for these rows; null for every row made on the site
--   ext_id       the Mac's calendarItemExternalIdentifier (with '|' and the
--                first-meant date for one repeat of a series)
--   ext_calendar the Mac calendar's identifier (for unticking a calendar)
--   ext_updated  the Mac's last-modified time when it was last written here
--   updated_at   when the row last changed (new: events had none), kept by
--                the trigger below for every writer
--
-- RLS stays as it is (the events policies and the restrictive mfa_required
-- policy already cover every column). Realtime already carries events.

alter table public.events add column if not exists ext_source text;
alter table public.events add column if not exists ext_id text;
alter table public.events add column if not exists ext_calendar text;
alter table public.events add column if not exists ext_updated timestamptz;
alter table public.events add column if not exists updated_at timestamptz not null default now();

alter table public.events drop constraint if exists events_ext_source_check;
alter table public.events add constraint events_ext_source_check
  check (ext_source is null or ext_source in ('mac'));
alter table public.events drop constraint if exists events_ext_len;
alter table public.events add constraint events_ext_len
  check ((ext_id is null or length(ext_id) <= 500) and (ext_calendar is null or length(ext_calendar) <= 200));

-- One row per Mac event per person.
create unique index if not exists events_ext_unique
  on public.events (user_id, ext_source, ext_id) where ext_id is not null;

create or replace function public.events_touch()
returns trigger language plpgsql set search_path = public as $$
begin
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists events_touch on public.events;
create trigger events_touch before update on public.events
  for each row execute function public.events_touch();
