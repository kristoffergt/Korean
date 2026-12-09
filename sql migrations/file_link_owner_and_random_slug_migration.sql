-- File short links (kristoffergt.com/f/<slug>), 9 Dec 2026.
--
-- 1. Every slug ends in 8 random characters (40 bits). The names used to be
--    made from a company or course name ("<company>-resume", "-2", ...), and
--    file-link signs a download for whatever a slug names, signed out, so a
--    stranger could guess their way to private CVs and cover letters.
--    Existing links are renamed in place: the readable part stays, a random
--    ending is added, and links sent out before today stop working.
-- 2. A link may only point at a file in its owner's own folder. The insert
--    policy only checked owner_id, so anyone who could read a partner's file
--    URL could mint a public link to it. file-link checks the same.

create or replace function public.short_link_tail() returns text
language sql volatile set search_path = '' as $$
  select string_agg(substr('0123456789abcdefghjkmnpqrstvwxyz', (get_byte(r.b, i) % 32) + 1, 1), '' order by i)
  from (select extensions.gen_random_bytes(8) as b) r, generate_series(0, 7) as i;
$$;
revoke all on function public.short_link_tail() from public, anon, authenticated;

update public.file_links
   set slug = rtrim(left(regexp_replace(slug, '-[0-9]+$', ''), 55), '-') || '-' || public.short_link_tail();

alter table public.file_links drop constraint if exists file_links_slug_format;
alter table public.file_links add constraint file_links_slug_format
  check (slug ~ '^[a-z0-9][a-z0-9-]{0,54}-[0-9a-hjkmnp-tv-z]{8}$');

drop policy if exists file_links_insert_own on public.file_links;
create policy file_links_insert_own on public.file_links for insert to authenticated
  with check (
    owner_id = auth.uid()
    and split_part(regexp_replace(url, '^.*/storage/v1/object/public/[^/]+/', ''), '/', 1) = auth.uid()::text
  );

drop policy if exists file_links_update_own on public.file_links;
create policy file_links_update_own on public.file_links for update to authenticated
  using (owner_id = auth.uid())
  with check (
    owner_id = auth.uid()
    and split_part(regexp_replace(url, '^.*/storage/v1/object/public/[^/]+/', ''), '/', 1) = auth.uid()::text
  );
