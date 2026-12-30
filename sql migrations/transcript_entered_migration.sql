-- When a student entered GSIS, for the transcript's fields, 30 Dec 2026.
-- From Spring 2027 PIC5 and ITFM4 are fields of their own; earlier students
-- keep the old ones. Read from the person's first course, and asked on the
-- page only when they have no course from before Spring 2027. Safe to re-run.
alter table public.transcript_prefs add column if not exists entered text
  check (entered in ('before-2027', 'from-2027'));
