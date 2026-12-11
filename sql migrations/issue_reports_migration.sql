-- Issue reports beside suggestions (11 Dec: "report an issue next to
-- suggestions"). Same table, same rate limit (5 an hour, both kinds
-- together), same admin list; a report says which kind it is and the device
-- it was sent from, and the bell row and the email say "Issue report".

alter table public.suggestions
  add column if not exists kind text not null default 'suggestion',
  add column if not exists device text;
alter table public.suggestions drop constraint if exists suggestions_kind_check;
alter table public.suggestions add constraint suggestions_kind_check check (kind in ('suggestion', 'issue'));
alter table public.suggestions drop constraint if exists suggestions_device_check;
alter table public.suggestions add constraint suggestions_device_check check (device is null or char_length(device) <= 300);

create or replace function public.notify_new_suggestion()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  api_key text;
  admin_to text;
  who text;
  admin_id uuid;
  snippet text;
  what text;
begin
  select coalesce(nullif(display_name, ''), 'Someone') into who from profiles where id = new.user_id;
  who := coalesce(who, 'Someone');
  what := case when new.kind = 'issue' then 'Issue report' else 'Suggestion' end;
  snippet := case when char_length(new.body) > 180 then left(new.body, 177) || '...' else new.body end;
  for admin_id in select id from auth.users where is_admin_user(id) loop
    perform create_notification(admin_id, 'suggestion', what || ' from ' || who, snippet,
      jsonb_build_object('suggestion_id', new.id, 'name', who, 'kind', new.kind));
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
      'subject', what || ' from ' || who,
      'html', email_shell(
        'Internal notification: ' || lower(what) || ' sent from the site.',
        '<p style="margin:0 0 6px;">' || html_escape(who) || case when new.kind = 'issue' then ' reported an issue.' else ' sent a suggestion.' end || '</p>' ||
        '<p style="margin:0 0 10px;white-space:pre-wrap;">' || html_escape(new.body) || '</p>' ||
        '<p style="margin:0;color:#6B6D72;">Language: ' || html_escape(coalesce(new.lang, '-')) ||
        '<br>Page: ' || html_escape(coalesce(new.page, '-')) ||
        '<br>From: ' || case when new.in_app then 'the iPhone app' else 'the website' end ||
        case when new.device is not null then '<br>Device: ' || html_escape(new.device) else '' end || '</p>'
      )
    )
  );
  return new;
end;
$$;
revoke all on function public.notify_new_suggestion() from public;
