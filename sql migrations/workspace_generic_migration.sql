-- Work projects and other schools get forms of their own, 22 Dec 2026.
--
-- courses (a row is a course for a school, a project at work):
--   client          text   work: the client or team
--   due_date        date   work: when the project is due (on the calendar)
--   project_status  text   work: planning | active | on_hold | done
--   milestones      jsonb  work: [{id, name, date, done}]
--   exams           jsonb  school: [{id, name, date}] (Midterm, Final, Quiz 1...)
--   term_id         text   school: the term picked by hand (else the dates decide)
--   class_skips     jsonb  school: ['YYYY-MM-DD', ...] weeks with no class (EXDATE of an imported calendar)
-- transcript_prefs (own rows only, as before):
--   grade_scale     jsonb  {kind: '4.0'|'4.3'|'4.5'|'5.0'|'100'|'custom', table: [[letter, points], ...]}
--   terms           jsonb  [{id, name, start, end}]
-- course_grades: grade and projected take any short grade (a letter of any
-- scale, or a score out of 100), not only Yonsei's list.
--
-- Old rows keep working: a school course's midterm/final dates are copied
-- into exams, and a work project's old status becomes its project_status
-- (planning -> planning, signed_up/locked_in -> active, finished -> done).
-- The old columns are left as they were.
--
-- Existing RLS is unchanged (no new table). Safe to re-run.

alter table public.courses add column if not exists client text;
alter table public.courses add column if not exists due_date date;
alter table public.courses add column if not exists project_status text;
alter table public.courses add column if not exists milestones jsonb not null default '[]'::jsonb;
alter table public.courses add column if not exists exams jsonb not null default '[]'::jsonb;
alter table public.courses add column if not exists term_id text;
alter table public.courses add column if not exists class_skips jsonb not null default '[]'::jsonb;

alter table public.courses drop constraint if exists courses_project_status_check;
alter table public.courses add constraint courses_project_status_check
  check (project_status is null or project_status in ('planning', 'active', 'on_hold', 'done'));
alter table public.courses drop constraint if exists courses_milestones_is_array;
alter table public.courses add constraint courses_milestones_is_array
  check (jsonb_typeof(milestones) = 'array' and jsonb_array_length(milestones) <= 100);
alter table public.courses drop constraint if exists courses_exams_is_array;
alter table public.courses add constraint courses_exams_is_array
  check (jsonb_typeof(exams) = 'array' and jsonb_array_length(exams) <= 50);
alter table public.courses drop constraint if exists courses_class_skips_is_array;
alter table public.courses add constraint courses_class_skips_is_array
  check (jsonb_typeof(class_skips) = 'array' and jsonb_array_length(class_skips) <= 200);
alter table public.courses drop constraint if exists courses_client_len;
alter table public.courses add constraint courses_client_len check (client is null or length(client) <= 200);
alter table public.courses drop constraint if exists courses_term_id_len;
alter table public.courses add constraint courses_term_id_len check (term_id is null or length(term_id) <= 40);

alter table public.transcript_prefs add column if not exists grade_scale jsonb;
alter table public.transcript_prefs add column if not exists terms jsonb not null default '[]'::jsonb;
alter table public.transcript_prefs drop constraint if exists transcript_prefs_scale_shape;
alter table public.transcript_prefs add constraint transcript_prefs_scale_shape
  check (grade_scale is null or (jsonb_typeof(grade_scale) = 'object' and length(grade_scale::text) <= 4000));
alter table public.transcript_prefs drop constraint if exists transcript_prefs_terms_shape;
alter table public.transcript_prefs add constraint transcript_prefs_terms_shape
  check (jsonb_typeof(terms) = 'array' and jsonb_array_length(terms) <= 60);

alter table public.course_grades drop constraint if exists course_grades_grade_check;
alter table public.course_grades add constraint course_grades_grade_check
  check (grade is null or grade ~ '^[A-Za-z0-9.+-]{1,8}$');
alter table public.course_grades drop constraint if exists course_grades_projected_check;
alter table public.course_grades add constraint course_grades_projected_check
  check (projected is null or projected ~ '^[A-Za-z0-9.+-]{1,8}$');

-- Old school rows: midterm and final into the named exams (only where exams is still empty).
update public.courses c
   set exams = (
     select coalesce(jsonb_agg(x), '[]'::jsonb) from (
       select jsonb_build_object('id', 'mid', 'name', 'Midterm', 'date', c.midterm_date::text) as x where c.midterm_date is not null
       union all
       select jsonb_build_object('id', 'fin', 'name', 'Final', 'date', c.final_date::text) where c.final_date is not null
     ) s)
  from public.profiles p
 where p.id = c.user_id and p.workspace_kind = 'school'
   and c.exams = '[]'::jsonb
   and (c.midterm_date is not null or c.final_date is not null);

-- Old work rows: the course status becomes the project status.
update public.courses c
   set project_status = case c.status when 'planning' then 'planning' when 'finished' then 'done' else 'active' end
  from public.profiles p
 where p.id = c.user_id and p.workspace_kind = 'work' and c.project_status is null;
