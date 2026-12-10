-- Courses from another school on your own course list (11 Dec: "make it very
-- easy to add a course from another uni (since inter gsis stuff is possible),
-- directly to their own private part of the course listing"). Each row is its
-- owner's alone: nobody else reads it. The school is required, the department
-- is not. Times use the course list's shape: [{ "day": "Mon", "periods": [1,2,3] }].
create table if not exists public.course_list_own (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  year int not null check (year between 2000 and 2100),
  term text not null check (term in ('spring', 'summer', 'fall', 'winter')),
  school text not null check (char_length(btrim(school)) between 1 and 120),
  department text check (department is null or char_length(department) <= 120),
  code text check (code is null or char_length(code) <= 40),
  title text not null check (char_length(btrim(title)) between 1 and 200),
  prof text check (prof is null or char_length(prof) <= 120),
  times jsonb not null default '[]'::jsonb check (jsonb_typeof(times) = 'array' and jsonb_array_length(times) <= 12),
  picked boolean not null default true,
  created_at timestamptz not null default now()
);
create index if not exists course_list_own_user on public.course_list_own (user_id, year, term);

alter table public.course_list_own enable row level security;
drop policy if exists course_list_own_select on public.course_list_own;
create policy course_list_own_select on public.course_list_own for select to authenticated
  using (user_id = (select auth.uid()));
drop policy if exists course_list_own_insert on public.course_list_own;
create policy course_list_own_insert on public.course_list_own for insert to authenticated
  with check (user_id = (select auth.uid()));
drop policy if exists course_list_own_update on public.course_list_own;
create policy course_list_own_update on public.course_list_own for update to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
drop policy if exists course_list_own_delete on public.course_list_own;
create policy course_list_own_delete on public.course_list_own for delete to authenticated
  using (user_id = (select auth.uid()));
drop policy if exists mfa_required on public.course_list_own;
create policy mfa_required on public.course_list_own as restrictive for all to authenticated
  using ((select mfa_ok())) with check ((select mfa_ok()));

-- At most 300 a person, so the table cannot be filled from one account.
create or replace function public.course_list_own_cap() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from public.course_list_own where user_id = new.user_id) >= 300 then
    raise exception 'course_list_own_full';
  end if;
  return new;
end $$;
revoke all on function public.course_list_own_cap() from public;
drop trigger if exists course_list_own_cap on public.course_list_own;
create trigger course_list_own_cap before insert on public.course_list_own
  for each row execute function public.course_list_own_cap();

grant select, insert, update, delete on public.course_list_own to authenticated;
