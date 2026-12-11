-- Every sender hands its email to queue_email (email_fallback_ses_migration.sql)
-- instead of posting to Resend itself: the welcome email and its admin copy,
-- the deletion email, the daily and weekly recaps, event and to-do reminders,
-- the notice email and the suggestion email (9 sends in 8 functions). The
-- body stays the same; only the way out changes. Edited in place: the call is
-- matched by pattern, and the migration stops unless it finds exactly 9.

do $mig$
declare
  r record;
  d text;
  pat text := 'net\.http_post\(\s*url := ''https://api\.resend\.com/emails'',\s*headers := jsonb_build_object\(\s*''Authorization'', ''Bearer '' \|\| api_key,\s*''Content-Type'', ''application/json''\s*\),\s*body := ';
  total int := 0;
  n int;
begin
  for r in
    select p.oid::regprocedure as fn
    from pg_proc p join pg_namespace s on s.oid = p.pronamespace
    where s.nspname = 'public' and p.prokind = 'f' and pg_get_functiondef(p.oid) like '%api.resend.com/emails%'
  loop
    d := pg_get_functiondef(r.fn);
    n := regexp_count(d, pat);
    if n = 0 or n <> regexp_count(d, 'api\.resend\.com/emails') then
      raise exception '%: % of % Resend calls match', r.fn, n, regexp_count(d, 'api\.resend\.com/emails');
    end if;
    total := total + n;
    execute regexp_replace(d, pat, 'queue_email(', 'g');
  end loop;
  if total <> 9 then
    raise exception 'expected 9 Resend calls, found %', total;
  end if;
end
$mig$;
