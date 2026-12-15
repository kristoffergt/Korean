-- Sign in with Apple refresh tokens, kept so the app's access can be revoked
-- at Apple when the account is deleted (App Review guideline 5.1.1(v)).
-- Written and read only by the edge function apple-token (service role):
-- RLS is on with no policy that lets a signed-in user see or change a row.
-- The restrictive mfa_required policy is there like on every other table.
-- A row goes with its account (on delete cascade), so the purge removes it.

create table if not exists public.apple_tokens (
  user_id uuid not null references auth.users(id) on delete cascade,
  client_id text not null check (client_id in ('com.kristoffergt.web', 'com.kristoffergt.tracker')),
  refresh_token text not null,
  updated_at timestamptz not null default now(),
  primary key (user_id, client_id)
);

alter table public.apple_tokens enable row level security;
revoke all on public.apple_tokens from anon, authenticated;

drop policy if exists mfa_required on public.apple_tokens;
create policy mfa_required on public.apple_tokens as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));
