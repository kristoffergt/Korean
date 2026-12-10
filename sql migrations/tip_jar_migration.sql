-- A tip jar, 10 Dec 2026.
--
-- One row: the KakaoPay link and the bank account a tip can be sent to. The
-- details themselves live only in this table, never in the repo (the repo is
-- public), the same as the resume's contact details. Signed-in people read
-- it; nobody writes it from the page (the row is set by SQL).
--
-- Safe to re-run.

create table if not exists public.tip_jar (
  id int primary key default 1 check (id = 1),
  kakaopay_url text check (kakaopay_url is null or kakaopay_url ~ '^https://qr\.kakaopay\.com/[A-Za-z0-9]{4,40}$'),
  bank_name text check (bank_name is null or length(bank_name) between 1 and 60),
  bank_name_ko text check (bank_name_ko is null or length(bank_name_ko) between 1 and 60),
  account_number text check (account_number is null or account_number ~ '^[0-9-]{6,30}$'),
  account_holder text check (account_holder is null or length(account_holder) between 1 and 80),
  updated_at timestamptz not null default now()
);
alter table public.tip_jar enable row level security;
drop policy if exists tip_jar_read on public.tip_jar;
create policy tip_jar_read on public.tip_jar for select to authenticated using (true);
drop policy if exists mfa_required on public.tip_jar;
create policy mfa_required on public.tip_jar as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));
revoke all on public.tip_jar from anon;
revoke all on public.tip_jar from authenticated;
grant select on public.tip_jar to authenticated;
