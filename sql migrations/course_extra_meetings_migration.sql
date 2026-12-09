-- A course that meets more than once a week (the Korean Language and
-- Communication classes, a few law courses). day_of_week and time_slot stay
-- the FIRST meeting, so everything that reads them keeps working; every
-- further meeting is one entry here: { "day": 1-6 (Mon-Sat), "slot": "H-H" }.
-- The existing RLS and mfa_required policies on courses cover the column.

alter table public.courses
  add column if not exists extra_meetings jsonb not null default '[]'::jsonb;

alter table public.courses
  drop constraint if exists courses_extra_meetings_is_array;
alter table public.courses
  add constraint courses_extra_meetings_is_array
  check (jsonb_typeof(extra_meetings) = 'array');
