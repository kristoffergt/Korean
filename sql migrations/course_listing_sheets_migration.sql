-- The course list from the school's Google Sheet, 30 Dec 2026.
--
-- For Spring 2027 GSIS posts its course list as an online sheet that changes
-- "from time to time", not as a PDF. The edge function course-list-sheet reads
-- the sheets named here every 30 minutes and hands the courses to
-- course_listing_from_sheet(). A semester's rows are only rewritten when a
-- course actually changed, so created_at stays the day of the last change.
--
-- Another semester's sheet: insert its row below. Safe to re-run.

create table if not exists public.course_listing_sheets (
  school text not null default 'yonsei-gsis',
  year int not null check (year between 2000 and 2100),
  term text not null check (term in ('spring', 'summer', 'fall', 'winter')),
  sheet_id text not null check (sheet_id ~ '^[A-Za-z0-9_-]{20,100}$'),
  gid text not null default '0' check (gid ~ '^[0-9]{1,12}$'),
  active boolean not null default true,
  courses int,
  result text,
  warnings jsonb not null default '[]'::jsonb,
  tried_at timestamptz,
  read_at timestamptz,
  primary key (school, year, term)
);
-- For the server alone: no policies and no grants for site accounts.
alter table public.course_listing_sheets enable row level security;
revoke all on public.course_listing_sheets from anon, authenticated;
grant select, update on public.course_listing_sheets to service_role;

-- 'saved', 'same' (nothing changed) or 'short' (too few courses to trust, such
-- as a sheet caught half edited; the semester stays as it was).
create or replace function public.course_listing_from_sheet(p_year int, p_term text, p_rows jsonb)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare had int; got int; is_new boolean;
begin
  if p_term not in ('spring', 'summer', 'fall', 'winter') or p_year not between 2000 and 2100
     or jsonb_typeof(p_rows) is distinct from 'array' or jsonb_array_length(p_rows) > 800 then
    raise exception 'Not a course list.' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtext('course_listing_from_board:' || p_year || ':' || p_term));

  create temp table _sheet on commit drop as
  select r->>'code' as code, coalesce(r->>'section', '') as section, left(r->>'title', 300) as title,
         nullif(left(r->>'prof_en', 300), '') as prof_en, nullif(left(r->>'prof_ko', 300), '') as prof_ko,
         case when jsonb_typeof(r->'times') = 'array' then r->'times' else '[]'::jsonb end as times,
         nullif(left(r->>'time_text', 120), '') as time_text,
         case when jsonb_typeof(r->'fields') = 'array' then r->'fields' else '[]'::jsonb end as fields,
         nullif(left(r->>'grp', 200), '') as grp, (x.ord - 1)::int as sort_index
  from jsonb_array_elements(p_rows) with ordinality as x(r, ord)
  where r->>'code' ~ '^[A-Z]{3}[0-9]{4}$' and coalesce(r->>'section', '') ~ '^([0-9]{2})?$' and length(coalesce(r->>'title', '')) > 0;

  select count(*) into got from pg_temp._sheet;
  select count(*) into had from public.course_listings l where l.school = 'yonsei-gsis' and l.year = p_year and l.term = p_term;
  if got < 20 or got < had * 0.7 then return 'short'; end if;

  select exists (
    (select code, section, title, prof_en, prof_ko, times, time_text, fields, grp, sort_index from pg_temp._sheet
     except
     select l.code, l.section, l.title, l.prof_en, l.prof_ko, l.times, l.time_text, l.fields, l.grp, l.sort_index
     from public.course_listings l where l.school = 'yonsei-gsis' and l.year = p_year and l.term = p_term)
  ) or got <> had into is_new;
  if not is_new then return 'same'; end if;

  delete from public.course_listings l where l.school = 'yonsei-gsis' and l.year = p_year and l.term = p_term;
  insert into public.course_listings (year, term, code, section, title, prof_en, prof_ko, times, time_text, fields, grp, sort_index)
  select p_year, p_term, s.code, s.section, s.title, s.prof_en, s.prof_ko, s.times, s.time_text, s.fields, s.grp, s.sort_index
  from pg_temp._sheet s;
  return 'saved';
end $$;
revoke all on function public.course_listing_from_sheet(int, text, jsonb) from public, anon, authenticated;
grant execute on function public.course_listing_from_sheet(int, text, jsonb) to service_role;

insert into public.course_listing_sheets (year, term, sheet_id, gid)
values (2027, 'spring', '1F1KoT3kURsbj202EqBJ-q5Bml_fEaWrkhlzjFwcdVCk', '0')
on conflict (school, year, term) do update set sheet_id = excluded.sheet_id, gid = excluded.gid, active = true;

select cron.unschedule('course-list-sheet') where exists (select 1 from cron.job where jobname = 'course-list-sheet');
select cron.schedule('course-list-sheet', '7,37 * * * *', $cron$
  select net.http_post(
    url := 'https://kbqwitmxpmkueryjsyip.supabase.co/functions/v1/course-list-sheet',
    headers := '{"Content-Type": "application/json"}'::jsonb,
    body := '{}'::jsonb,
    timeout_milliseconds := 60000
  );
$cron$);
