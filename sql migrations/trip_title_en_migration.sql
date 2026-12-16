-- An English name beside a trip entry's own name (16 Dec, his ask: a plan made from a video keeps each
-- place's name in the language it was made in "+ an English version if it differs (and if you switch
-- back to English, it only shows that english name)"). NULL = the entry has one name only.
-- Read by the page as tripStopName(s) / the booking's name: title_en when the site is in English and
-- it is set, otherwise title. Existing rows keep NULL. RLS and the mfa_required policies already on
-- both tables cover the new column.
alter table public.trip_stops add column if not exists title_en text;
alter table public.trip_bookings add column if not exists title_en text;
alter table public.trip_stops drop constraint if exists trip_stops_title_en_len;
alter table public.trip_stops add constraint trip_stops_title_en_len check (title_en is null or char_length(title_en) <= 200);
alter table public.trip_bookings drop constraint if exists trip_bookings_title_en_len;
alter table public.trip_bookings add constraint trip_bookings_title_en_len check (title_en is null or char_length(title_en) <= 200);
