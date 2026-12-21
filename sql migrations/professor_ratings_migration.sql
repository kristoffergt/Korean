-- PROFESSOR RATINGS (21 Dec, Kristoffer: '"Rate my professor" sort of thing
-- ... a whole platform under the Yonsei tab ... 1-5 stars, and it's
-- anonymous, unless they turn that on'; later the same day: "And people can
-- thumb up/thumb down and reply to rating comments. You dont have to comment
-- ofc").
--
-- WHO a professor is: the GSIS course list (course_listings) names each
-- teacher in English (prof_en) and Korean (prof_ko). The Korean name is the
-- steady one (the English spelling changes between semesters: 'Joon Gi Kim'
-- and 'Joongi Kim', 'Chaihark Hahm' and 'Jaehak Hahm' are one person each),
-- so a professor's key is 'ko:' + the Korean name without spaces, or, with no
-- Korean name, 'en:' + the English letters in lower case. Two Korean spellings
-- of one person are joined by hand in prof_key (임사무엘 = 임무영, 류상영 =
-- 유상영). A listing with several teachers ('A, B, C' | '가,나,다') counts for
-- each of them, by position. The page has the same function (profKey); change
-- both together.
--
-- WHAT is rated: a professor teaching one course (by its code), once per
-- person, editable and deletable by its author. Stars 1 to 5; a comment of up
-- to 500 characters is not required. Comments and replies go through the chat
-- word filter (chat_mask_text) in a trigger, as circle_messages do.
--
-- WHO: Yonsei accounts (workspace yonsei) and core members rate, vote, reply
-- and report. Everyone, signed out too, reads. Nobody reads the tables
-- themselves: every read is a SECURITY DEFINER function that answers averages,
-- counts and rows WITHOUT the author, unless the author turned on
-- 'Show my name' (then only their display name). Every write goes through a
-- function too, so the checks live in one place.
--
-- REPORTS land in suggestions (kind 'report', page 'professors') like chat
-- reports; report_message carries the rating's or reply's id and report_where
-- says which ('Professor rating | ...' / 'Professor reply | ...'). The admin
-- deletes any rating or reply (admin_prof_delete) from the Moderator page.
--
-- All create-or-replace / if-not-exists: running it again is safe.

-- ---------- who a professor is ----------
create or replace function public.prof_key(p_en text, p_ko text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when regexp_replace(coalesce(p_ko, ''), '\s', '', 'g') <> '' then
      'ko:' || case regexp_replace(p_ko, '\s', '', 'g')
                 when '임사무엘' then '임무영'
                 when '류상영' then '유상영'
                 else regexp_replace(p_ko, '\s', '', 'g') end
    when lower(regexp_replace(coalesce(p_en, ''), '[^A-Za-z]', '', 'g')) <> '' then
      'en:' || lower(regexp_replace(p_en, '[^A-Za-z]', '', 'g'))
  end;
$$;
grant execute on function public.prof_key(text, text) to anon, authenticated;

-- Every (professor, course) the course list has, one row per teacher.
create or replace function public.prof_listing_names()
returns table (k text, en text, ko text, code text, title text, year integer, term text, rk integer)
language sql
stable
security definer
set search_path = public
as $$
  select public.prof_key(btrim(x.en), btrim(x.ko)), nullif(btrim(x.en), ''), nullif(btrim(x.ko), ''),
         l.code, l.title, l.year, l.term,
         l.year * 10 + case l.term when 'spring' then 1 when 'summer' then 2 when 'fall' then 3 else 4 end
    from course_listings l
   cross join lateral unnest(string_to_array(coalesce(l.prof_en, ''), ','), string_to_array(coalesce(l.prof_ko, ''), ',')) as x(en, ko)
   where l.school = 'yonsei-gsis'
     and public.prof_key(btrim(x.en), btrim(x.ko)) is not null;
$$;
revoke all on function public.prof_listing_names() from public, anon, authenticated;

-- Whether the signed-in person may rate, vote and reply.
create or replace function public.prof_rater_ok()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(auth.uid() is not null and exists (
    select 1 from profiles p where p.id = auth.uid()
       and (p.workspace_kind = 'yonsei' or p.is_core_member is true)), false);
$$;
revoke all on function public.prof_rater_ok() from public, anon;
grant execute on function public.prof_rater_ok() to authenticated;

-- ---------- tables ----------
create table if not exists public.professor_ratings (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  prof_key text not null check (char_length(prof_key) between 4 and 80),
  course_code text not null check (course_code ~ '^[A-Z]{3}[0-9]{4}$'),
  stars smallint not null check (stars between 1 and 5),
  comment text check (comment is null or (char_length(comment) between 1 and 500)),
  semester text check (semester is null or semester ~ '^[0-9]{4}-(spring|summer|fall|winter)$'),
  show_name boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, prof_key, course_code)
);
create index if not exists professor_ratings_prof on public.professor_ratings (prof_key, course_code);

create table if not exists public.professor_rating_votes (
  rating_id uuid not null references public.professor_ratings(id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  vote smallint not null check (vote in (-1, 1)),
  created_at timestamptz not null default now(),
  primary key (rating_id, user_id)
);

create table if not exists public.professor_rating_replies (
  id uuid primary key default gen_random_uuid(),
  rating_id uuid not null references public.professor_ratings(id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 500),
  show_name boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists professor_rating_replies_rating on public.professor_rating_replies (rating_id, created_at);

-- Row security: own rows only, and 2FA like every other table. No grants to
-- anon or authenticated at all, so these policies are a second wall; the
-- functions below are the only way in.
alter table public.professor_ratings enable row level security;
alter table public.professor_rating_votes enable row level security;
alter table public.professor_rating_replies enable row level security;
revoke all on public.professor_ratings, public.professor_rating_votes, public.professor_rating_replies from anon, authenticated;

drop policy if exists professor_ratings_own on public.professor_ratings;
create policy professor_ratings_own on public.professor_ratings for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid() and public.prof_rater_ok());
drop policy if exists mfa_required on public.professor_ratings;
create policy mfa_required on public.professor_ratings as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));

drop policy if exists professor_rating_votes_own on public.professor_rating_votes;
create policy professor_rating_votes_own on public.professor_rating_votes for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid() and public.prof_rater_ok());
drop policy if exists mfa_required on public.professor_rating_votes;
create policy mfa_required on public.professor_rating_votes as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));

drop policy if exists professor_rating_replies_own on public.professor_rating_replies;
create policy professor_rating_replies_own on public.professor_rating_replies for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid() and public.prof_rater_ok());
drop policy if exists mfa_required on public.professor_rating_replies;
create policy mfa_required on public.professor_rating_replies as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));

-- The chat's word filter on comments and replies, on a new row and an edit.
create or replace function public.professor_ratings_mask_words()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if tg_table_name = 'professor_ratings' then
    if new.comment is not null and (tg_op = 'INSERT' or new.comment is distinct from old.comment) then
      new.comment := public.chat_mask_text(new.comment);
    end if;
  else
    if tg_op = 'INSERT' or new.body is distinct from old.body then
      new.body := public.chat_mask_text(new.body);
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.professor_ratings_mask_words() from public;
drop trigger if exists professor_ratings_mask_words on public.professor_ratings;
create trigger professor_ratings_mask_words before insert or update of comment on public.professor_ratings
  for each row execute function public.professor_ratings_mask_words();
drop trigger if exists professor_rating_replies_mask_words on public.professor_rating_replies;
create trigger professor_rating_replies_mask_words before insert or update of body on public.professor_rating_replies
  for each row execute function public.professor_ratings_mask_words();

-- The name a reader sees: the display name when the author shows it, else
-- nothing (the page says Anonymous).
create or replace function public.prof_shown_name(p_user uuid, p_show boolean)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select case when p_show then coalesce((select nullif(display_name, '') from profiles where id = p_user), '?') end;
$$;
revoke all on function public.prof_shown_name(uuid, boolean) from public, anon, authenticated;

-- ---------- reads (signed out too) ----------
-- Every professor on the course list, with their courses, each course's
-- average and count, the overall average and count, and (signed in) the
-- stars you gave each course. One call per visit: the page keeps it.
--   [{ k, en, ko, names: [every English spelling], n, avg,
--      courses: [{ c, t, y, tm, sems: ['2025-fall', ...], n, avg, mine }] }]
create or replace function public.prof_directory()
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  with names as (select * from prof_listing_names()),
  latest as (select distinct on (k) k, en, ko from names order by k, rk desc, en nulls last),
  spellings as (select k, jsonb_agg(distinct en) filter (where en is not null) en_all from names group by k),
  courses as (
    select distinct on (k, code) k, code, title, year, term, rk from names order by k, code, rk desc
  ),
  sems as (
    select k, code, jsonb_agg(distinct year || '-' || term) s from names group by k, code
  ),
  stats as (
    select prof_key k, course_code code, count(*)::int n, sum(stars)::int sm,
           max(case when user_id = auth.uid() then stars end) mine
      from professor_ratings group by 1, 2
  ),
  per_prof as (
    select l.k, l.en, l.ko, sp.en_all,
           coalesce(sum(s.n), 0)::int n,
           round(sum(s.sm)::numeric / nullif(sum(s.n), 0), 2) a,
           jsonb_agg(jsonb_build_object('c', c.code, 't', c.title, 'y', c.year, 'tm', c.term, 's', se.s,
             'n', coalesce(s.n, 0), 'avg', round(s.sm::numeric / nullif(s.n, 0), 2), 'mine', s.mine)
             order by c.rk desc, c.code) cs
      from latest l
      join courses c on c.k = l.k
      join sems se on se.k = c.k and se.code = c.code
      left join spellings sp on sp.k = l.k
      left join stats s on s.k = c.k and s.code = c.code
     group by l.k, l.en, l.ko, sp.en_all
  )
  select coalesce(jsonb_agg(jsonb_build_object('k', k, 'en', en, 'ko', ko, 'names', coalesce(en_all, '[]'::jsonb),
           'n', n, 'avg', a, 'courses', cs) order by coalesce(en, ko)), '[]'::jsonb)
    from per_prof;
$$;
revoke all on function public.prof_directory() from public;
grant execute on function public.prof_directory() to anon, authenticated;

-- One professor's ratings, newest first (the page sorts them again), each
-- with its votes and replies. No author ids: 'mine' says which are yours,
-- 'name' is set only when the author shows it.
create or replace function public.prof_ratings(p_key text)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', r.id, 'code', r.course_code, 'stars', r.stars, 'comment', r.comment, 'semester', r.semester,
      'name', prof_shown_name(r.user_id, r.show_name), 'show_name', case when r.user_id = auth.uid() then r.show_name end,
      'mine', r.user_id = auth.uid(), 'created_at', r.created_at, 'edited', r.updated_at > r.created_at + interval '1 minute',
      'up', (select count(*) from professor_rating_votes v where v.rating_id = r.id and v.vote = 1),
      'down', (select count(*) from professor_rating_votes v where v.rating_id = r.id and v.vote = -1),
      'my_vote', (select v.vote from professor_rating_votes v where v.rating_id = r.id and v.user_id = auth.uid()),
      'replies', (select coalesce(jsonb_agg(jsonb_build_object(
            'id', p.id, 'body', p.body, 'name', prof_shown_name(p.user_id, p.show_name),
            'show_name', case when p.user_id = auth.uid() then p.show_name end,
            'mine', p.user_id = auth.uid(), 'created_at', p.created_at,
            'edited', p.updated_at > p.created_at + interval '1 minute') order by p.created_at), '[]'::jsonb)
          from professor_rating_replies p where p.rating_id = r.id)
    ) order by r.created_at desc), '[]'::jsonb)
    from professor_ratings r
   where r.prof_key = p_key;
$$;
revoke all on function public.prof_ratings(text) from public;
grant execute on function public.prof_ratings(text) to anon, authenticated;

-- ---------- writes (Yonsei and core accounts) ----------
-- Rate a professor for a course they teach on the course list, or change
-- your rating of it. Answers the rating's id.
create or replace function public.prof_rate(p_key text, p_code text, p_stars integer,
  p_comment text default null, p_show_name boolean default false, p_semester text default null)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  c text := nullif(btrim(coalesce(p_comment, '')), '');
  rid uuid;
begin
  if uid is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if not prof_rater_ok() then raise exception 'only Yonsei accounts rate' using errcode = '42501'; end if;
  if p_stars is null or p_stars not between 1 and 5 then raise exception 'stars' using errcode = '22023'; end if;
  if c is not null and char_length(c) > 500 then raise exception 'comment too long' using errcode = '22023'; end if;
  if not exists (select 1 from prof_listing_names() n where n.k = p_key and n.code = p_code) then
    raise exception 'not on the course list' using errcode = '22023';
  end if;
  if p_semester is not null and not exists (
       select 1 from prof_listing_names() n where n.k = p_key and n.code = p_code and n.year || '-' || n.term = p_semester) then
    p_semester := null;
  end if;
  if not exists (select 1 from professor_ratings where user_id = uid and prof_key = p_key and course_code = p_code)
     and (select count(*) from professor_ratings where user_id = uid and created_at > now() - interval '1 hour') >= 30 then
    raise exception 'prof_rate_limit' using errcode = 'P0001';
  end if;
  insert into professor_ratings (user_id, prof_key, course_code, stars, comment, semester, show_name)
  values (uid, p_key, p_code, p_stars, c, p_semester, coalesce(p_show_name, false))
  on conflict (user_id, prof_key, course_code) do update
     set stars = excluded.stars, comment = excluded.comment, semester = excluded.semester,
         show_name = excluded.show_name, updated_at = now()
  returning id into rid;
  return rid;
end;
$$;
revoke all on function public.prof_rate(text, text, integer, text, boolean, text) from public, anon;
grant execute on function public.prof_rate(text, text, integer, text, boolean, text) to authenticated;

create or replace function public.prof_rating_delete(p_id uuid)
returns boolean
language sql
security definer
set search_path = public
as $$
  with d as (delete from professor_ratings where id = p_id and user_id = auth.uid() returning 1)
  select exists (select 1 from d);
$$;
revoke all on function public.prof_rating_delete(uuid) from public, anon;
grant execute on function public.prof_rating_delete(uuid) to authenticated;

-- Thumbs up (1) or down (-1) on someone else's rating with a comment; 0
-- takes your vote back. Answers the new counts.
create or replace function public.prof_vote(p_id uuid, p_vote integer)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  r professor_ratings%rowtype;
begin
  if uid is null or not prof_rater_ok() then raise exception 'not allowed' using errcode = '42501'; end if;
  select * into r from professor_ratings where id = p_id;
  if not found or r.user_id = uid or r.comment is null then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_vote = 0 then
    delete from professor_rating_votes where rating_id = p_id and user_id = uid;
  elsif p_vote in (1, -1) then
    insert into professor_rating_votes (rating_id, user_id, vote) values (p_id, uid, p_vote)
    on conflict (rating_id, user_id) do update set vote = excluded.vote, created_at = now();
  else
    raise exception 'vote' using errcode = '22023';
  end if;
  return jsonb_build_object(
    'up', (select count(*) from professor_rating_votes where rating_id = p_id and vote = 1),
    'down', (select count(*) from professor_rating_votes where rating_id = p_id and vote = -1),
    'my_vote', (select vote from professor_rating_votes where rating_id = p_id and user_id = uid));
end;
$$;
revoke all on function public.prof_vote(uuid, integer) from public, anon;
grant execute on function public.prof_vote(uuid, integer) to authenticated;

-- A reply under a rating's comment (p_id null), or a change to your own
-- reply. Answers the reply's id.
create or replace function public.prof_reply_save(p_rating uuid, p_id uuid, p_body text, p_show_name boolean default false)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  b text := btrim(coalesce(p_body, ''));
  rid uuid;
begin
  if uid is null or not prof_rater_ok() then raise exception 'not allowed' using errcode = '42501'; end if;
  if char_length(b) not between 1 and 500 then raise exception 'reply length' using errcode = '22023'; end if;
  if p_id is null then
    if not exists (select 1 from professor_ratings where id = p_rating and comment is not null) then
      raise exception 'not allowed' using errcode = '42501';
    end if;
    if (select count(*) from professor_rating_replies where user_id = uid and created_at > now() - interval '1 hour') >= 30 then
      raise exception 'prof_rate_limit' using errcode = 'P0001';
    end if;
    insert into professor_rating_replies (rating_id, user_id, body, show_name)
    values (p_rating, uid, b, coalesce(p_show_name, false))
    returning id into rid;
  else
    update professor_rating_replies set body = b, show_name = coalesce(p_show_name, false), updated_at = now()
     where id = p_id and user_id = uid
    returning id into rid;
    if rid is null then raise exception 'not allowed' using errcode = '42501'; end if;
  end if;
  return rid;
end;
$$;
revoke all on function public.prof_reply_save(uuid, uuid, text, boolean) from public, anon;
grant execute on function public.prof_reply_save(uuid, uuid, text, boolean) to authenticated;

create or replace function public.prof_reply_delete(p_id uuid)
returns boolean
language sql
security definer
set search_path = public
as $$
  with d as (delete from professor_rating_replies where id = p_id and user_id = auth.uid() returning 1)
  select exists (select 1 from d);
$$;
revoke all on function public.prof_reply_delete(uuid) from public, anon;
grant execute on function public.prof_reply_delete(uuid) to authenticated;

-- ---------- reports ----------
-- Report someone else's rating (p_kind 'rating') or reply ('reply') to the
-- admin. The database copies the words and who wrote them, so a report cannot
-- be made up. Answers the report's id.
create or replace function public.prof_report(p_kind text, p_id uuid, p_reason text default null,
  p_lang text default null, p_in_app boolean default false)
returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  uid uuid := auth.uid();
  author uuid;
  words text;
  v_pk text;
  v_code text;
  who text;
  why text := left(btrim(coalesce(p_reason, '')), 1000);
  new_id bigint;
begin
  if uid is null or not prof_rater_ok() then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_kind = 'rating' then
    select r.user_id, coalesce(r.comment, r.stars || ' stars'), r.prof_key, r.course_code into author, words, v_pk, v_code
      from professor_ratings r where r.id = p_id;
  elsif p_kind = 'reply' then
    select p.user_id, p.body, r.prof_key, r.course_code into author, words, v_pk, v_code
      from professor_rating_replies p join professor_ratings r on r.id = p.rating_id where p.id = p_id;
  end if;
  if author is null or author = uid then raise exception 'not allowed' using errcode = '42501'; end if;
  select coalesce(n.en, n.ko, v_pk) into who from prof_listing_names() n where n.k = v_pk order by n.rk desc limit 1;
  insert into suggestions (user_id, kind, body, lang, page, in_app, report_message, report_user, report_text, report_where)
  values (uid, 'report', coalesce(nullif(why, ''), 'No reason given.'), left(p_lang, 10), 'professors', coalesce(p_in_app, false),
          p_id, author, left(words, 4000),
          case p_kind when 'rating' then 'Professor rating' else 'Professor reply' end || ' | ' || coalesce(who, v_pk) || ' | ' || v_code)
  returning id into new_id;
  return new_id;
end;
$$;
revoke all on function public.prof_report(text, uuid, text, text, boolean) from public, anon;
grant execute on function public.prof_report(text, uuid, text, text, boolean) to authenticated;

-- ---------- the admin ----------
-- The newest ratings and replies (with words) for the Moderator page, with
-- who wrote them and how often each was reported.
create or replace function public.admin_prof_items(p_limit integer default 200)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if not current_is_admin() then raise exception 'not allowed' using errcode = '42501'; end if;
  return (
    select coalesce(jsonb_agg(q.x order by q.ts desc), '[]'::jsonb) from (
      select u.x, u.ts from (
        select jsonb_build_object('kind', 'rating', 'id', r.id, 'user_id', r.user_id, 'prof_key', r.prof_key, 'code', r.course_code,
                 'stars', r.stars, 'text', r.comment, 'created_at', r.created_at,
                 'reports', (select count(*) from suggestions s where s.page = 'professors' and s.report_message = r.id)) x,
               r.created_at ts
          from professor_ratings r
        union all
        select jsonb_build_object('kind', 'reply', 'id', p.id, 'user_id', p.user_id, 'prof_key', r.prof_key, 'code', r.course_code,
                 'stars', null, 'text', p.body, 'created_at', p.created_at,
                 'reports', (select count(*) from suggestions s where s.page = 'professors' and s.report_message = p.id)),
               p.created_at
          from professor_rating_replies p join professor_ratings r on r.id = p.rating_id
      ) u
      order by u.ts desc
      limit greatest(1, least(coalesce(p_limit, 200), 1000))
    ) q
  );
end;
$$;
revoke all on function public.admin_prof_items(integer) from public, anon;
grant execute on function public.admin_prof_items(integer) to authenticated;

create or replace function public.admin_prof_delete(p_kind text, p_id uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare n int;
begin
  if not current_is_admin() then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_kind = 'rating' then delete from professor_ratings where id = p_id;
  elsif p_kind = 'reply' then delete from professor_rating_replies where id = p_id;
  else raise exception 'kind' using errcode = '22023'; end if;
  get diagnostics n = row_count;
  return n > 0;
end;
$$;
revoke all on function public.admin_prof_delete(text, uuid) from public, anon;
grant execute on function public.admin_prof_delete(text, uuid) to authenticated;
