-- Grades for the Yonsei tab's Transcript, 9 Dec 2026.
--
-- course_grades: one row per person per course: the grade received, a
-- projected grade for a course still under way, its credits, and which
-- subfield a cross-listed course counts toward (counts_as, e.g. 'ITFM1').
-- Private: only the person who entered them can read or change them (courses
-- are shared with a linked circle; grades are not).
--
-- transcript_prefs: the major field chosen after the first semester and any
-- major/minor subfield pinned by hand.
--
-- Safe to re-run.

create table if not exists public.course_grades (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  course_id uuid not null references public.courses(id) on delete cascade,
  grade text check (grade in ('A+','A0','A-','B+','B0','B-','C+','C0','C-','F','P','NP','W','WE','I')),
  projected text check (projected in ('A+','A0','A-','B+','B0','B-','C+','C0','C-','F','P','NP','W','WE','I')),
  credits numeric(3,1) not null default 3 check (credits >= 0 and credits <= 12),
  counts_as text check (counts_as ~ '^[A-Z]{2,5}[0-9]$'),
  updated_at timestamptz not null default now(),
  primary key (user_id, course_id)
);
alter table public.course_grades enable row level security;
drop policy if exists course_grades_own on public.course_grades;
create policy course_grades_own on public.course_grades for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists mfa_required on public.course_grades;
create policy mfa_required on public.course_grades as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));
revoke all on public.course_grades from anon;
grant select, insert, update, delete on public.course_grades to authenticated;

create table if not exists public.transcript_prefs (
  user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  major_field text check (major_field in ('KSP', 'PIC', 'ITFM')),
  major_sub text check (major_sub ~ '^[A-Z]{2,5}[0-9]$'),
  minor_sub text check (minor_sub ~ '^[A-Z]{2,5}[0-9]$'),
  updated_at timestamptz not null default now()
);
alter table public.transcript_prefs enable row level security;
drop policy if exists transcript_prefs_own on public.transcript_prefs;
create policy transcript_prefs_own on public.transcript_prefs for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists mfa_required on public.transcript_prefs;
create policy mfa_required on public.transcript_prefs as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));
revoke all on public.transcript_prefs from anon;
grant select, insert, update, delete on public.transcript_prefs to authenticated;
