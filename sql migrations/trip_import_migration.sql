-- Trips copied from Welcome Korea share links, 9 Dec 2026.
--
-- A copied trip keeps Welcome Korea's trip id (import_key, 'wk:<tripId>')
-- and the share tokens pasted for it (import_links), so pasting a link again,
-- or the same trip's other link, refreshes that trip instead of making a new
-- one. Every copied stop and booking keeps its Welcome Korea id (import_id),
-- so a refresh updates it in place (its visited tick and the expenses on it
-- stay); rows added here by hand have none and are never touched by it.
alter table public.vacations add column if not exists import_key text;
alter table public.vacations add column if not exists import_links text[];
alter table public.trip_stops add column if not exists import_id text;
alter table public.trip_bookings add column if not exists import_id text;
