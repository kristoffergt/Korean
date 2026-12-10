-- Suggestions for improvement, sent from the page footer and the tip jar
-- (11 Dec: signed-in people only; each one is saved, pushed to the admin and
-- emailed to the address in the vault secret admin_email, and listed in the
-- admin's Settings). The admin is whoever is_admin_user() says; no address is
-- written here.

create table if not exists public.suggestions (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 1 and 2000),
  lang text check (lang is null or char_length(lang) <= 10),
  page text check (page is null or char_length(page) <= 40),
  in_app boolean not null default false,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index if not exists suggestions_user_created on public.suggestions (user_id, created_at desc);

alter table public.suggestions enable row level security;
drop policy if exists suggestions_insert_own on public.suggestions;
create policy suggestions_insert_own on public.suggestions for insert to authenticated
  with check (user_id = auth.uid() and read_at is null);
drop policy if exists suggestions_admin_read on public.suggestions;
create policy suggestions_admin_read on public.suggestions for select to authenticated
  using (current_is_admin());
drop policy if exists suggestions_admin_update on public.suggestions;
create policy suggestions_admin_update on public.suggestions for update to authenticated
  using (current_is_admin()) with check (current_is_admin());
drop policy if exists suggestions_admin_delete on public.suggestions;
create policy suggestions_admin_delete on public.suggestions for delete to authenticated
  using (current_is_admin());
drop policy if exists mfa_required on public.suggestions;
create policy mfa_required on public.suggestions as restrictive for all to authenticated
  using ((select mfa_ok())) with check ((select mfa_ok()));

grant select, insert, update, delete on public.suggestions to authenticated;

-- At most 5 an hour from one person.
create or replace function public.suggestions_rate_limit()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from suggestions where user_id = new.user_id and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'suggestion_rate' using errcode = 'P0001';
  end if;
  new.body := btrim(new.body);
  return new;
end;
$$;
revoke all on function public.suggestions_rate_limit() from public;
drop trigger if exists suggestions_rate_limit on public.suggestions;
create trigger suggestions_rate_limit before insert on public.suggestions
  for each row execute function public.suggestions_rate_limit();

-- The bell row (which sends the push) and the email, in English: they only
-- ever go to the admin.
create or replace function public.notify_new_suggestion()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  api_key text;
  admin_to text;
  who text;
  admin_id uuid;
  snippet text;
begin
  select coalesce(nullif(display_name, ''), 'Someone') into who from profiles where id = new.user_id;
  who := coalesce(who, 'Someone');
  snippet := case when char_length(new.body) > 180 then left(new.body, 177) || '...' else new.body end;
  for admin_id in select id from auth.users where is_admin_user(id) loop
    perform create_notification(admin_id, 'suggestion', 'Suggestion from ' || who, snippet,
      jsonb_build_object('suggestion_id', new.id, 'name', who));
  end loop;

  select decrypted_secret into api_key from vault.decrypted_secrets where name = 'resend_api_key';
  select decrypted_secret into admin_to from vault.decrypted_secrets where name = 'admin_email';
  if api_key is null or admin_to is null then
    return new;
  end if;
  perform net.http_post(
    url := 'https://api.resend.com/emails',
    headers := jsonb_build_object('Authorization', 'Bearer ' || api_key, 'Content-Type', 'application/json'),
    body := jsonb_build_object(
      'from', 'Productivity Tracker <noreply@kristoffergt.com>',
      'to', admin_to,
      'subject', 'Suggestion from ' || who,
      'html', email_shell(
        'Internal notification: a suggestion was sent from the site.',
        '<p style="margin:0 0 6px;">' || html_escape(who) || ' sent a suggestion.</p>' ||
        '<p style="margin:0 0 10px;white-space:pre-wrap;">' || html_escape(new.body) || '</p>' ||
        '<p style="margin:0;color:#6B6D72;">Language: ' || html_escape(coalesce(new.lang, '-')) ||
        '<br>Page: ' || html_escape(coalesce(new.page, '-')) ||
        '<br>From: ' || case when new.in_app then 'the iPhone app' else 'the website' end || '</p>'
      )
    )
  );
  return new;
end;
$$;
revoke all on function public.notify_new_suggestion() from public;
drop trigger if exists suggestions_notify on public.suggestions;
create trigger suggestions_notify after insert on public.suggestions
  for each row execute function public.notify_new_suggestion();
