-- Sticky notes from the Mac app (desktop/mac), 15 Dec 2026.
-- One row per note. The app writes them through the signed-in page in its
-- web view; the site reads them for Home and Settings (show_web = "Also show
-- on the site and phone"). frames holds each Mac's window frame by device id:
-- {"<device uuid>": {"x":..,"y":..,"w":..,"h":..,"hidden":false}}.
-- Own rows only, and the 2FA gate every table with policies carries.

create table if not exists public.sticky_notes (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users on delete cascade,
  body text not null default '' check (length(body) <= 20000),
  color text not null default '#FFF2A8' check (length(color) <= 20),
  show_web boolean not null default false,
  frames jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists sticky_notes_user_idx on public.sticky_notes (user_id, created_at);

alter table public.sticky_notes enable row level security;

drop policy if exists sticky_notes_select on public.sticky_notes;
create policy sticky_notes_select on public.sticky_notes for select to authenticated
  using (user_id = auth.uid());
drop policy if exists sticky_notes_insert on public.sticky_notes;
create policy sticky_notes_insert on public.sticky_notes for insert to authenticated
  with check (user_id = auth.uid());
drop policy if exists sticky_notes_update on public.sticky_notes;
create policy sticky_notes_update on public.sticky_notes for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
drop policy if exists sticky_notes_delete on public.sticky_notes;
create policy sticky_notes_delete on public.sticky_notes for delete to authenticated
  using (user_id = auth.uid());

-- The database's 2FA gate (see the security audit of 9 Dec): restrictive, so
-- it ANDs with the policies above.
drop policy if exists mfa_required on public.sticky_notes;
create policy mfa_required on public.sticky_notes as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));

-- The page sets updated_at on every save; this keeps it honest for any other writer.
create or replace function public.sticky_notes_touch()
returns trigger language plpgsql set search_path = public as $$
begin
  new.updated_at := now();
  return new;
end $$;
drop trigger if exists sticky_notes_touch on public.sticky_notes;
create trigger sticky_notes_touch before update on public.sticky_notes
  for each row execute function public.sticky_notes_touch();

grant select, insert, update, delete on public.sticky_notes to authenticated;

-- The Mac app hears changes made on another Mac (and the site's switch).
do $$ begin
  alter publication supabase_realtime add table public.sticky_notes;
exception when duplicate_object then null; end $$;
