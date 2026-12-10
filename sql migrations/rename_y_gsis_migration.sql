-- The app is renamed Y GSIS (10 Dec 2026, his call): every database function
-- that writes the old name into an email (the shell, welcome and deletion
-- emails in six languages, recaps, reminders, board notices, the From name)
-- is recreated from its own definition with the name swapped. Korean,
-- Japanese and Chinese particles after the name still read the same
-- ("Y GSIS에", "Y GSISへ", "使用 Y GSIS"). Grants, owner and SECURITY
-- DEFINER settings stay, since CREATE OR REPLACE keeps them.
do $$
declare f record;
begin
  for f in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.prosrc like '%Productivity Tracker%'
  loop
    execute replace(pg_get_functiondef(f.oid), 'Productivity Tracker', 'Y GSIS');
  end loop;
end $$;
