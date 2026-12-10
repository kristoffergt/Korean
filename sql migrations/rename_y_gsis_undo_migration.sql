-- Undoes rename_y_gsis the same day (10 Dec 2026, his call: "actually
-- Productivity Tracker is what it should be, unless you pick yonsei"): the
-- emails keep the name Productivity Tracker. Exact, since "Y GSIS" appeared
-- only where rename_y_gsis put it (same functions, same counts).
do $$
declare f record;
begin
  for f in select p.oid from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.prosrc like '%Y GSIS%'
  loop
    execute replace(pg_get_functiondef(f.oid), 'Y GSIS', 'Productivity Tracker');
  end loop;
end $$;
