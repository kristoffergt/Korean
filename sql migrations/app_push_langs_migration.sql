-- iPhone push devices may carry the three new interface languages
-- (Japanese, Simplified Chinese, Traditional Chinese), 9 Dec 2026, so a push
-- worded server-side (send-push/apns.ts) writes its date and time the way
-- that language does. The push text itself already comes from the page.
-- Safe to re-run.

alter table public.app_push_devices drop constraint if exists app_push_devices_lang_check;
alter table public.app_push_devices add constraint app_push_devices_lang_check
  check (lang in ('en', 'ko', 'ja', 'vi', 'zh-Hans', 'zh-Hant'));

create or replace function public.register_app_push(p_token text, p_env text, p_lang text, p_tz text, p_strings jsonb)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
begin
  if auth.uid() is null then
    raise exception 'not signed in';
  end if;
  insert into app_push_devices (user_id, token, env, lang, tz, strings)
  values (auth.uid(), lower(p_token), p_env,
          case when p_lang in ('en', 'ko', 'ja', 'vi', 'zh-Hans', 'zh-Hant') then p_lang else 'en' end,
          left(p_tz, 64), coalesce(p_strings, '{}'::jsonb))
  on conflict (token) do update
    set user_id = excluded.user_id, env = excluded.env, lang = excluded.lang,
        tz = excluded.tz, strings = excluded.strings, updated_at = now();
end;
$function$;
