-- Two-step sign-in enforced by the database, 9 Dec 2026.
--
-- Until now the page alone asked for the code: with the password only, the
-- REST API read and wrote everything at aal1, admin functions included, and
-- a backup code only hid the code screen. Now, for an account with a verified
-- factor, nothing goes through without an aal2 session:
--   - every REST and RPC request passes public.api_gate() first
--     (PostgREST's pre-request hook), so SECURITY DEFINER functions are
--     covered too;
--   - every table with policies gets a RESTRICTIVE policy, which is what
--     Realtime and Storage go by (they do not pass the pre-request hook).
-- Accounts without a factor are untouched.
--
-- A backup code no longer opens the app by itself (it cannot raise a session
-- to aal2): the mfa-recover edge function claims it, at most 5 tries in 15
-- minutes, and then removes the account's factor, so the account is back to
-- password-only until two-step sign-in is turned on again. Codes are made
-- from gen_random_bytes now (50 bits each).
--
-- Undo the gate alone, if it ever misbehaves:
--   alter role authenticator reset pgrst.db_pre_request; notify pgrst, 'reload config';

create or replace function public.mfa_ok() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce(auth.jwt() ->> 'aal', '') = 'aal2'
      or not exists (select 1 from auth.mfa_factors f where f.user_id = auth.uid() and f.status = 'verified');
$$;
revoke all on function public.mfa_ok() from public;
grant execute on function public.mfa_ok() to anon, authenticated, service_role;

create or replace function public.api_gate() returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is not null and not public.mfa_ok() then
    raise exception 'Two-step sign-in is needed first.' using errcode = '42501', hint = 'mfa_required';
  end if;
end;
$$;
revoke all on function public.api_gate() from public;
grant execute on function public.api_gate() to anon, authenticated, service_role;

do $$
declare r record;
begin
  for r in
    select c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind in ('r', 'p') and c.relrowsecurity
       and exists (select 1 from pg_policies p where p.schemaname = 'public' and p.tablename = c.relname)
  loop
    execute format('drop policy if exists mfa_required on public.%I', r.relname);
    execute format('create policy mfa_required on public.%I as restrictive for all to authenticated using ((select public.mfa_ok())) with check ((select public.mfa_ok()))', r.relname);
  end loop;
end $$;

drop policy if exists mfa_required on storage.objects;
create policy mfa_required on storage.objects as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));

-- Backup codes: tries are counted, a claim is one atomic update.
create table if not exists public.mfa_recover_attempts (
  user_id uuid not null references auth.users(id) on delete cascade,
  at timestamptz not null default now()
);
create index if not exists mfa_recover_attempts_user_at on public.mfa_recover_attempts (user_id, at);
alter table public.mfa_recover_attempts enable row level security;
revoke all on public.mfa_recover_attempts from anon, authenticated;

create or replace function public.mfa_recover_claim(p_user uuid, p_code text) returns text
language plpgsql security definer set search_path = '' as $$
declare s text; c text; tries int; hit bigint;
begin
  select count(*) into tries from public.mfa_recover_attempts
   where user_id = p_user and at > now() - interval '15 minutes';
  if tries >= 5 then return 'limited'; end if;
  -- Typed as shown or not: case, spaces and dashes do not matter, and the
  -- letters the codes never use read as the digits they look like.
  s := translate(regexp_replace(upper(coalesce(p_code, '')), '[^0-9A-Z]', '', 'g'), 'OIL', '011');
  c := case length(s) when 8 then substr(s, 1, 4) || '-' || substr(s, 5)
                      when 10 then substr(s, 1, 5) || '-' || substr(s, 6) end;
  if c is not null then
    update public.mfa_backup_codes set used_at = now()
     where user_id = p_user and used_at is null and code_hash = extensions.crypt(c, code_hash)
     returning id into hit;
  end if;
  if hit is null then
    insert into public.mfa_recover_attempts (user_id) values (p_user);
    return 'bad';
  end if;
  delete from public.mfa_recover_attempts where user_id = p_user;
  return 'ok';
end;
$$;
revoke all on function public.mfa_recover_claim(uuid, text) from public, anon, authenticated;
grant execute on function public.mfa_recover_claim(uuid, text) to service_role;

create or replace function public.mfa_backup_codes_generate() returns text[]
language plpgsql security definer set search_path = '' as $$
declare
  codes text[] := '{}';
  alphabet constant text := '0123456789ABCDEFGHJKMNPQRSTVWXYZ';
  b bytea; c text; i int; j int;
begin
  if auth.uid() is null then raise exception 'Not authenticated.'; end if;
  delete from public.mfa_backup_codes where user_id = auth.uid();
  for i in 1..3 loop
    b := extensions.gen_random_bytes(10);
    c := '';
    for j in 0..9 loop
      c := c || substr(alphabet, (get_byte(b, j) % 32) + 1, 1);
    end loop;
    c := substr(c, 1, 5) || '-' || substr(c, 6);
    insert into public.mfa_backup_codes (user_id, code_hash) values (auth.uid(), extensions.crypt(c, extensions.gen_salt('bf')));
    codes := array_append(codes, c);
  end loop;
  return codes;
end;
$$;

-- The old check only hid the screen; mfa-recover replaces it.
revoke execute on function public.mfa_backup_code_verify(text) from public, anon, authenticated;

alter role authenticator set pgrst.db_pre_request = 'public.api_gate';
notify pgrst, 'reload config';
