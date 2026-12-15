-- SIGN IN WITH KAKAO (and Naver later) through our own edge function
-- own-login, which returns to https://kristoffergt.com/ instead of the
-- project's supabase.co address. What it has to remember: which provider
-- account opened which of ours, by the provider's own id, so a person whose
-- Kakao email changes still reaches the same account.
--
-- Written and read only by own-login (service role): RLS on, no policy that
-- lets a signed-in user see or change a row, the browser roles' grants taken
-- away. The restrictive mfa_required policy is there like on every other
-- table. Not in supabase_realtime. A row goes with its account (on delete
-- cascade), so the deletion purge removes it.

create table if not exists public.own_logins (
  provider text not null check (provider in ('kakao', 'naver')),
  provider_id text not null,
  user_id uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (provider, provider_id),
  -- One Kakao (or Naver) account per account here.
  unique (provider, user_id)
);

alter table public.own_logins enable row level security;
revoke all on public.own_logins from anon, authenticated;

drop policy if exists mfa_required on public.own_logins;
create policy mfa_required on public.own_logins as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));

-- WHICH ACCOUNT HAS THIS EMAIL, for a first sign-in whose provider vouches
-- for the address (own-login decides that; this only answers). Service role
-- only: it answers about anybody.
create or replace function public.own_login_user_for_email(p_email text)
returns uuid
language sql
security definer
set search_path = ''
stable
as $$
  select id from auth.users where lower(email) = lower(trim(p_email)) limit 1;
$$;
revoke all on function public.own_login_user_for_email(text) from public, anon, authenticated;
grant execute on function public.own_login_user_for_email(text) to service_role;
