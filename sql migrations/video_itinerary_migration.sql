-- Plan a trip from a YouTube video (16 Dec). The edge function
-- video-itinerary asks Gemini for a recap of the video and keeps it here,
-- one row per video, so a video that was done before costs nothing and
-- uses up nobody's free plan.
--
--   * video_recaps: the cache. Only the edge function (service_role) reads
--     and writes it; no policy lets a signed-in person at it directly.
--   * video_plan_uses: one row per plan made by Gemini for a person. A row is
--     'pending' while the call runs and 'done' after it; a call that fails
--     takes its row back out.
--
-- Who gets what: everyone gets ONE plan from a video of up to 30 minutes.
-- The admin, the core members and anyone in a link group with the admin
-- ("for me and my circle, bigger") get videos up to an hour and no limit.
-- The admin is whoever is_admin_user() says; no account is named here.

create table if not exists public.video_recaps (
  video_id text primary key check (video_id ~ '^[A-Za-z0-9_-]{11}$'),
  recap jsonb not null check (jsonb_typeof(recap) = 'object'),
  title text check (title is null or char_length(title) <= 300),
  duration_s integer check (duration_s is null or duration_s between 0 and 86400),
  model text check (model is null or char_length(model) <= 80),
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
alter table public.video_recaps enable row level security;
drop policy if exists mfa_required on public.video_recaps;
create policy mfa_required on public.video_recaps as restrictive for all to authenticated
  using ((select mfa_ok())) with check ((select mfa_ok()));

create table if not exists public.video_plan_uses (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  video_id text not null check (video_id ~ '^[A-Za-z0-9_-]{11}$'),
  free boolean not null default true,          -- false = an unlimited account's plan
  status text not null default 'pending' check (status in ('pending', 'done')),
  created_at timestamptz not null default now()
);
create index if not exists video_plan_uses_user on public.video_plan_uses (user_id, created_at desc);
alter table public.video_plan_uses enable row level security;
drop policy if exists video_plan_uses_own on public.video_plan_uses;
create policy video_plan_uses_own on public.video_plan_uses for select to authenticated
  using (user_id = auth.uid());
drop policy if exists mfa_required on public.video_plan_uses;
create policy mfa_required on public.video_plan_uses as restrictive for all to authenticated
  using ((select mfa_ok())) with check ((select mfa_ok()));
grant select on public.video_plan_uses to authenticated;

-- The bigger allowance: the admin, a core member, or someone the admin
-- shares a circle with. shared_circle() returns NULL for a missing id, so
-- it is compared with "is true".
create or replace function public.video_plan_big(p_user uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select p_user is not null and (
    is_admin_user(p_user) or is_core_member(p_user)
    or exists (select 1 from auth.users a where is_admin_user(a.id) and shared_circle(a.id, p_user) is true)
  );
$$;
revoke all on function public.video_plan_big(uuid) from public;
grant execute on function public.video_plan_big(uuid) to service_role;

-- What the page shows on the button: { big, max_s, left } for the person
-- asking (left is null when there is no limit).
create or replace function public.video_plan_allowance()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  uid uuid := auth.uid();
  big boolean;
  used integer;
begin
  if uid is null then raise exception 'signed_out'; end if;
  big := video_plan_big(uid);
  if big then return jsonb_build_object('big', true, 'max_s', 3600, 'left', null); end if;
  select count(*) into used from video_plan_uses where user_id = uid and free and (status = 'done' or created_at > now() - interval '10 minutes');
  return jsonb_build_object('big', false, 'max_s', 1800, 'left', greatest(0, 1 - used));
end;
$$;
revoke all on function public.video_plan_allowance() from public;
grant execute on function public.video_plan_allowance() to authenticated;

-- Takes a plan for a person before Gemini is asked (one at a time per
-- person, so two quick presses cannot both be free). Returns the use's id,
-- or raises video_plan_used when the free plan is gone.
create or replace function public.video_plan_claim(p_user uuid, p_video text)
returns bigint language plpgsql security definer set search_path = public as $$
declare
  big boolean := video_plan_big(p_user);
  new_id bigint;
begin
  perform pg_advisory_xact_lock(hashtext('video_plan:' || p_user::text));
  if not big and exists (select 1 from video_plan_uses where user_id = p_user and free and (status = 'done' or created_at > now() - interval '10 minutes')) then
    raise exception 'video_plan_used' using errcode = 'P0001';
  end if;
  insert into video_plan_uses (user_id, video_id, free) values (p_user, p_video, not big) returning id into new_id;
  return new_id;
end;
$$;
revoke all on function public.video_plan_claim(uuid, text) from public;
grant execute on function public.video_plan_claim(uuid, text) to service_role;

-- Keeps the recap (the first one for a video stays) and marks the use done.
create or replace function public.video_plan_finish(p_use bigint, p_video text, p_recap jsonb, p_title text, p_duration integer, p_model text)
returns void language plpgsql security definer set search_path = public as $$
declare who uuid;
begin
  update video_plan_uses set status = 'done' where id = p_use returning user_id into who;
  insert into video_recaps (video_id, recap, title, duration_s, model, created_by)
  values (p_video, p_recap, left(p_title, 300), p_duration, left(p_model, 80), who)
  on conflict (video_id) do nothing;
end;
$$;
revoke all on function public.video_plan_finish(bigint, text, jsonb, text, integer, text) from public;
grant execute on function public.video_plan_finish(bigint, text, jsonb, text, integer, text) to service_role;

-- A call that failed gives the plan back. Only a pending use can go.
create or replace function public.video_plan_release(p_use bigint)
returns void language sql security definer set search_path = public as $$
  delete from video_plan_uses where id = p_use and status = 'pending';
$$;
revoke all on function public.video_plan_release(bigint) from public;
grant execute on function public.video_plan_release(bigint) to service_role;
