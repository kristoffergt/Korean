-- A notification reaches the iPhone app even when the account has no web push
-- subscription (11 Dec: a test notice never arrived on his phone). The trigger
-- went on only when push_subscriptions had a row for the user, so an account
-- that signs in through the app alone (its token is in app_push_devices) was
-- never pushed: not the board notices, not the recaps. send-push already sends
-- to both; only this first check changes.
create or replace function public.notify_push_on_notification()
 returns trigger
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare
  secret text;
begin
  if not exists (select 1 from push_subscriptions where user_id = new.user_id)
     and not exists (select 1 from app_push_devices where user_id = new.user_id) then
    return new;
  end if;
  if not wants_push_notification(new.user_id, new.type) then
    return new;
  end if;
  select webhook_secret into secret from push_config where id = 1;
  if secret is null then
    return new;
  end if;
  perform net.http_post(
    url := 'https://kbqwitmxpmkueryjsyip.supabase.co/functions/v1/send-push',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', secret),
    body := jsonb_build_object('notification_id', new.id)
  );
  return new;
exception when others then
  raise warning 'push enqueue failed for notification %: %', new.id, sqlerrm;
  return new;
end;
$function$;
