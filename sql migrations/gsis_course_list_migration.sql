-- Yonsei GSIS course list, 9 Dec 2026.
--
-- The school's course listing PDF for a semester, read in the browser and
-- kept here so everyone on the Yonsei workspace sees the same list (one
-- upload serves everyone). A semester is replaced as a whole by
-- course_listing_replace(), callable by signed-in Yonsei-workspace accounts
-- and core members; the table itself is read-only to them.
--
-- course_list_picks are each person's own "want to take" marks, private to
-- them.
--
-- Safe to re-run.

create table if not exists public.course_listings (
  id uuid primary key default gen_random_uuid(),
  school text not null default 'yonsei-gsis',
  year int not null check (year between 2000 and 2100),
  term text not null check (term in ('spring', 'summer', 'fall', 'winter')),
  code text not null check (code ~ '^[A-Z]{3}[0-9]{4}$'),
  section text not null default '' check (section ~ '^([0-9]{2})?$'),
  title text not null check (length(title) between 1 and 300),
  prof_en text check (length(prof_en) <= 300),
  prof_ko text check (length(prof_ko) <= 300),
  times jsonb not null default '[]'::jsonb check (jsonb_typeof(times) = 'array'),
  time_text text check (length(time_text) <= 120),
  fields jsonb not null default '[]'::jsonb check (jsonb_typeof(fields) = 'array'),
  grp text check (length(grp) <= 200),
  sort_index int not null default 0,
  uploaded_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  unique (school, year, term, code, section)
);
alter table public.course_listings enable row level security;
drop policy if exists course_listings_read on public.course_listings;
create policy course_listings_read on public.course_listings for select to authenticated using (true);
drop policy if exists mfa_required on public.course_listings;
create policy mfa_required on public.course_listings as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));
revoke all on public.course_listings from anon;
grant select on public.course_listings to authenticated;

create or replace function public.course_listing_replace(p_year int, p_term text, p_rows jsonb)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare n int;
begin
  if auth.uid() is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  if not exists (select 1 from public.profiles p where p.id = auth.uid() and (p.workspace_kind = 'yonsei' or p.is_core_member)) then
    raise exception 'Only the Yonsei workspace can upload a course list.' using errcode = '42501';
  end if;
  if p_term not in ('spring', 'summer', 'fall', 'winter') or p_year not between 2000 and 2100 then
    raise exception 'Unknown semester.' using errcode = '22023';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) not between 1 and 800 then
    raise exception 'No courses to save.' using errcode = '22023';
  end if;
  delete from public.course_listings where school = 'yonsei-gsis' and year = p_year and term = p_term;
  insert into public.course_listings (year, term, code, section, title, prof_en, prof_ko, times, time_text, fields, grp, sort_index, uploaded_by)
  select p_year, p_term, r->>'code', coalesce(r->>'section', ''), left(r->>'title', 300),
    nullif(left(r->>'prof_en', 300), ''), nullif(left(r->>'prof_ko', 300), ''),
    case when jsonb_typeof(r->'times') = 'array' then r->'times' else '[]'::jsonb end,
    nullif(left(r->>'time_text', 120), ''),
    case when jsonb_typeof(r->'fields') = 'array' then r->'fields' else '[]'::jsonb end,
    nullif(left(r->>'grp', 200), ''), (x.ord - 1)::int, auth.uid()
  from jsonb_array_elements(p_rows) with ordinality as x(r, ord)
  where r->>'code' ~ '^[A-Z]{3}[0-9]{4}$' and coalesce(r->>'section', '') ~ '^([0-9]{2})?$' and length(coalesce(r->>'title', '')) > 0
  on conflict (school, year, term, code, section) do nothing;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.course_listing_replace(int, text, jsonb) from public;
grant execute on function public.course_listing_replace(int, text, jsonb) to authenticated;

create table if not exists public.course_list_picks (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  year int not null,
  term text not null,
  code text not null,
  section text not null default '',
  created_at timestamptz not null default now(),
  primary key (user_id, year, term, code, section)
);
alter table public.course_list_picks enable row level security;
drop policy if exists course_list_picks_own on public.course_list_picks;
create policy course_list_picks_own on public.course_list_picks for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists mfa_required on public.course_list_picks;
create policy mfa_required on public.course_list_picks as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));
revoke all on public.course_list_picks from anon;
grant select, insert, delete on public.course_list_picks to authenticated;
