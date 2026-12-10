-- Course listings straight from the GSIS board, 10 Dec 2026.
--
-- The school posts each semester's listing as a PDF on its "Course
-- Enrollment" notice ("2026-2 GSIS Course Listings (as of 20260804).pdf") and
-- swaps in a new file when it updates the list. The first Yonsei-workspace
-- device that sees a file nobody has read yet reads it with the same parser
-- as an upload and saves it through course_listing_from_board().
-- course_listing_sources records which board file filled each semester, so
-- every other device skips it and a later file replaces it.
--
-- A file that gives far fewer courses than the semester already has (a
-- changed layout the parser half reads) is refused, and the semester stays as
-- it was. Uploading by hand keeps working as before.
--
-- Safe to re-run.

create table if not exists public.course_listing_sources (
  school text not null default 'yonsei-gsis',
  year int not null check (year between 2000 and 2100),
  term text not null check (term in ('spring', 'summer', 'fall', 'winter')),
  article_no text not null check (article_no ~ '^[0-9]{1,10}$'),
  file_no text not null check (file_no ~ '^[0-9]{1,10}$'),
  file_name text not null check (length(file_name) between 1 and 300),
  courses int not null,
  imported_by uuid references auth.users(id) on delete set null,
  imported_at timestamptz not null default now(),
  primary key (school, year, term)
);
alter table public.course_listing_sources enable row level security;
drop policy if exists course_listing_sources_read on public.course_listing_sources;
create policy course_listing_sources_read on public.course_listing_sources for select to authenticated using (true);
drop policy if exists mfa_required on public.course_listing_sources;
create policy mfa_required on public.course_listing_sources as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));
revoke all on public.course_listing_sources from anon;
grant select on public.course_listing_sources to authenticated;

-- 'saved', 'same' (this file already filled the semester) or 'short'
-- (too few courses to trust). The checks on who may save are
-- course_listing_replace's own.
create or replace function public.course_listing_from_board(
  p_year int, p_term text, p_rows jsonb, p_article text, p_file text, p_file_name text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare had int; got int;
begin
  if auth.uid() is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  if coalesce(p_article, '') !~ '^[0-9]{1,10}$' or coalesce(p_file, '') !~ '^[0-9]{1,10}$'
     or length(coalesce(p_file_name, '')) not between 1 and 300 then
    raise exception 'Unknown board file.' using errcode = '22023';
  end if;
  if jsonb_typeof(p_rows) is distinct from 'array' then
    raise exception 'No courses to save.' using errcode = '22023';
  end if;
  -- Two devices reading the same new file at once: the second one waits,
  -- then finds the file recorded.
  perform pg_advisory_xact_lock(hashtext('course_listing_from_board:' || p_year || ':' || coalesce(p_term, '')));
  if exists (select 1 from public.course_listing_sources s
             where s.school = 'yonsei-gsis' and s.year = p_year and s.term = p_term and s.file_no = p_file) then
    return 'same';
  end if;
  select count(*) into had from public.course_listings l where l.school = 'yonsei-gsis' and l.year = p_year and l.term = p_term;
  got := jsonb_array_length(p_rows);
  if got < 20 or (had > 0 and got < had * 0.7) then
    return 'short';
  end if;
  perform public.course_listing_replace(p_year, p_term, p_rows);
  insert into public.course_listing_sources (year, term, article_no, file_no, file_name, courses, imported_by)
  values (p_year, p_term, p_article, p_file, p_file_name, got, auth.uid())
  on conflict (school, year, term) do update set
    article_no = excluded.article_no, file_no = excluded.file_no, file_name = excluded.file_name,
    courses = excluded.courses, imported_by = excluded.imported_by, imported_at = now();
  return 'saved';
end $$;
revoke all on function public.course_listing_from_board(int, text, jsonb, text, text, text) from public;
grant execute on function public.course_listing_from_board(int, text, jsonb, text, text, text) to authenticated;
