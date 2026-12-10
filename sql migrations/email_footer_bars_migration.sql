-- The separators in the welcome and account-deletion emails' footers are
-- " | " (11 Dec: "for separators i prefer | rather than the dots"). The two
-- functions are rewritten in place from their own current definitions, so
-- nothing else in them changes.
do $$
declare f record;
begin
  for f in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in ('send_welcome_email', 'send_account_deletion_email') loop
    execute replace(pg_get_functiondef(f.oid), ' · ', ' | ');
  end loop;
end $$;
