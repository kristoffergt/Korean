-- Each sticky note's own look (15 Dec 2026): chosen in the Desk app's More
-- menu (Mac and Windows) and drawn the same on the site's Home tiles.
-- style = {"paper": "plain"|"lined"|"grid", "font": "rounded"|"hand"|"serif"|"mono",
--          "size": "s"|"m"|"l", "see": true|false}; a missing key = the default
-- (plain, rounded, m, false). The clients treat a missing column as {}.

alter table public.sticky_notes
  add column if not exists style jsonb not null default '{}'::jsonb;

alter table public.sticky_notes drop constraint if exists sticky_notes_style_size;
alter table public.sticky_notes add constraint sticky_notes_style_size
  check (jsonb_typeof(style) = 'object' and length(style::text) <= 500);
