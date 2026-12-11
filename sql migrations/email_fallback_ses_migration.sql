-- Email through one door: Resend first, Amazon SES when Resend's quota is
-- used or it is down (his plan, 11 Dec; the SES account is Welcome Korea's,
-- shared, in Seoul). The senders hand each email to queue_email, which posts
-- it to the edge function send-email with a secret only the database and the
-- function know. Bounces and complaints come back through ses-feedback into
-- email_suppressions, and send-email never mails those addresses again.
-- None of these tables has a policy: only the service role (the functions)
-- and SECURITY DEFINER code read or write them.

create table if not exists public.email_config (
  id int primary key check (id = 1),
  webhook_secret text not null default (replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''))
);
insert into public.email_config (id) values (1) on conflict (id) do nothing;
alter table public.email_config enable row level security;
revoke all on public.email_config from anon, authenticated;

create table if not exists public.email_suppressions (
  email text primary key check (email = lower(email)),
  reason text not null check (reason in ('bounce', 'complaint', 'manual')),
  detail text,
  created_at timestamptz not null default now()
);
alter table public.email_suppressions enable row level security;
revoke all on public.email_suppressions from anon, authenticated;

-- Which way each email went (no addresses, no contents).
create table if not exists public.email_sends (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  provider text not null,
  ok boolean not null,
  code int,
  detail text
);
alter table public.email_sends enable row level security;
revoke all on public.email_sends from anon, authenticated;

-- For send-email only: the shared secret and the Resend key from the vault.
create or replace function public.email_sender_config()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'secret', (select webhook_secret from email_config where id = 1),
    'resend_key', (select decrypted_secret from vault.decrypted_secrets where name = 'resend_api_key'));
$$;
revoke all on function public.email_sender_config() from public, anon, authenticated;
grant execute on function public.email_sender_config() to service_role;

-- What the senders call in place of posting to Resend themselves. The body is
-- the one Resend takes ({from, to, subject, html, headers}).
create or replace function public.queue_email(p_body jsonb)
returns bigint language sql security definer set search_path = public as $$
  select net.http_post(
    url := 'https://kbqwitmxpmkueryjsyip.supabase.co/functions/v1/send-email',
    body := p_body,
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-mail-secret', (select webhook_secret from email_config where id = 1)),
    timeout_milliseconds := 20000);
$$;
revoke all on function public.queue_email(jsonb) from public, anon, authenticated;
