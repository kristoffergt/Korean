-- Sticky notes: room for files and text formatting in style (19 Dec 2026).
-- The 500-character cap refused any note with a dropped file (its path and
-- bookmark), and the page then stopped saving every note's style for the
-- session, so see-through and other changes snapped back. 16000 leaves room
-- for up to 20 files and the formatting runs; still an object only.
alter table public.sticky_notes drop constraint if exists sticky_notes_style_size;
alter table public.sticky_notes add constraint sticky_notes_style_size
  check (jsonb_typeof(style) = 'object' and length(style::text) <= 16000);
