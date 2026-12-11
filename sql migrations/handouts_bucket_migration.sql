-- A private bucket for class handouts that are shared for a few days only
-- (11 Dec 2026: the Intro to International Economics final review guide,
-- page /iie/). Nothing can read it: a handout is opened through a signed link
-- made when it is uploaded, and the storage server refuses that link once it
-- runs out. Applied as two migrations: the bucket with a policy letting the
-- site's public key upload and sign the one file, then the policies dropped
-- straight after the upload.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('handouts', 'handouts', false, 10485760, array['application/pdf'])
on conflict (id) do nothing;
-- (handouts_temp_insert / handouts_temp_select: created, used once, dropped)
drop policy if exists handouts_temp_insert on storage.objects;
drop policy if exists handouts_temp_select on storage.objects;
