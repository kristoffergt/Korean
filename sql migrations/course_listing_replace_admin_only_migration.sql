-- A course list PDF uploaded by hand replaces that semester's shared list for
-- everyone, with no size check, so only the site admin may do it (12 Dec,
-- Kristoffer: "dont let anyone do that ... only me"). The automatic copy from
-- the GSIS board (course_listing_from_board) is a separate function with its
-- own checks and still runs for every Yonsei account.
create or replace function public.course_listing_replace(p_year integer, p_term text, p_rows jsonb)
returns integer
language plpgsql
security definer
set search_path to ''
as $function$
declare n int;
begin
  if auth.uid() is null then
    raise exception 'Not signed in.' using errcode = '42501';
  end if;
  if not public.current_is_admin() then
    raise exception 'Only the site admin can upload a course list.' using errcode = '42501';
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
  where r->>'code' ~ '^[A-Z]{3}[0-9]{4}$'
    and coalesce(r->>'section', '') ~ '^([0-9]{2})?$'
    and length(coalesce(r->>'title', '')) > 0
  on conflict (school, year, term, code, section) do nothing;
  get diagnostics n = row_count;
  return n;
end
$function$;
