-- Files on suggestions and issue reports (14 Dec: "Allow for file attachments
-- (pdf and pictures only ofc) on the suggestions and repoting"). Up to 4 per
-- message, 10 MB each, PDF or a picture, in a private bucket under the
-- sender's own folder. Only the sender and the admin can read them (the admin
-- opens them by signed link from the Moderator page); the sender or the admin
-- can delete them. storage.objects already carries the restrictive
-- mfa_required policy.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('suggestion-files', 'suggestion-files', false, 10485760,
        array['application/pdf', 'image/png', 'image/jpeg', 'image/webp', 'image/gif', 'image/heic', 'image/heif'])
on conflict (id) do update set public = false,
  file_size_limit = excluded.file_size_limit,
  allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists suggestion_files_insert_own on storage.objects;
create policy suggestion_files_insert_own on storage.objects for insert to authenticated
  with check (bucket_id = 'suggestion-files' and (storage.foldername(name))[1] = auth.uid()::text);
drop policy if exists suggestion_files_read on storage.objects;
create policy suggestion_files_read on storage.objects for select to authenticated
  using (bucket_id = 'suggestion-files' and ((storage.foldername(name))[1] = auth.uid()::text or current_is_admin()));
drop policy if exists suggestion_files_delete on storage.objects;
create policy suggestion_files_delete on storage.objects for delete to authenticated
  using (bucket_id = 'suggestion-files' and ((storage.foldername(name))[1] = auth.uid()::text or current_is_admin()));

-- Each entry: {path, name, type, size}; the path must be in the sender's folder.
alter table public.suggestions add column if not exists attachments jsonb not null default '[]'::jsonb;
alter table public.suggestions drop constraint if exists suggestions_attachments_shape;
alter table public.suggestions add constraint suggestions_attachments_shape
  check (jsonb_typeof(attachments) = 'array' and jsonb_array_length(attachments) <= 4);

create or replace function public.suggestions_rate_limit()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (select count(*) from suggestions where user_id = new.user_id and created_at > now() - interval '1 hour') >= 5 then
    raise exception 'suggestion_rate' using errcode = 'P0001';
  end if;
  if exists (select 1 from jsonb_array_elements(coalesce(new.attachments, '[]'::jsonb)) e
             where coalesce(e->>'path', '') not like new.user_id::text || '/%'
                or char_length(coalesce(e->>'name', '')) > 200) then
    raise exception 'suggestion_files' using errcode = 'P0001';
  end if;
  new.body := btrim(new.body);
  return new;
end;
$$;
revoke all on function public.suggestions_rate_limit() from public;
