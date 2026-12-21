-- One date of a class marked Cancelled (Desk 0.31 and the site's quick view).
-- A list of dates (yyyy-mm-dd strings in a JSON array, the same shape as
-- excluded_dates): an occurrence whose date is in it is drawn struck through.
-- Works for a weekly class row and for a moved one-off copy alike.
--
-- No new table, so no new policy: events keeps its own RLS (own rows
-- written, circle read) and its restrictive mfa_required policy. The column
-- defaults to an empty list, so every existing row reads as "nothing
-- cancelled", and the page offers Cancelled only once the column is there.

alter table public.events
  add column if not exists cancelled_dates jsonb not null default '[]'::jsonb;

alter table public.events
  drop constraint if exists events_cancelled_dates_array;
alter table public.events
  add constraint events_cancelled_dates_array check (jsonb_typeof(cancelled_dates) = 'array');
