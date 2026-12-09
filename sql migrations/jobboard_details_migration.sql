-- The CDC job board's postings, readable inside the app (real-user request,
-- 9 Dec: "Text + attachments, cuz sometimes the whole job posting is just a
-- picture (attachment)"). The CDC sits behind a Yonsei login, so the sync on
-- Kristoffer's Mac (scripts/yonsei_jobboard_sync.py, signed in with the
-- Keychain login) opens each open posting after the list sync and sends its
-- text and files to ingest-yonsei-jobboard-detail, which writes them here.
--
-- Its own table, so the board's list (read with select * and re-read on
-- every realtime change) stays as light as it was.

create table if not exists public.yonsei_jobboard_details (
  idx bigint primary key references public.yonsei_jobboard_items(idx) on delete cascade,
  -- The posting's own HTML; the app cleans it with DOMPurify before showing it.
  description_html text not null default '',
  -- [{ no, name, ext, path, type, size }], path inside the jobboard-files bucket.
  attachments jsonb not null default '[]'::jsonb,
  -- The files are kept until the end of the deadline day (Korea time), or 30
  -- days when a posting has no deadline; the daily purge-orphan-files run
  -- removes them after that. The text stays.
  files_expire_at timestamptz,
  fetched_at timestamptz not null default now(),
  constraint yonsei_jobboard_details_attachments_is_array check (jsonb_typeof(attachments) = 'array')
);

alter table public.yonsei_jobboard_details enable row level security;

-- Same as the listings: any signed-in account may read, only the ingest
-- function (service role) writes.
drop policy if exists "yonsei_jobboard_details readable by authenticated" on public.yonsei_jobboard_details;
create policy "yonsei_jobboard_details readable by authenticated"
  on public.yonsei_jobboard_details for select to authenticated using (true);

drop policy if exists mfa_required on public.yonsei_jobboard_details;
create policy mfa_required on public.yonsei_jobboard_details
  as restrictive for all to authenticated
  using ((select public.mfa_ok())) with check ((select public.mfa_ok()));

-- The files: private, opened through signed links. storage.objects already
-- carries the restrictive mfa_required policy.
insert into storage.buckets (id, name, public, file_size_limit)
values ('jobboard-files', 'jobboard-files', false, 26214400)
on conflict (id) do nothing;

drop policy if exists "jobboard files readable by authenticated" on storage.objects;
create policy "jobboard files readable by authenticated"
  on storage.objects for select to authenticated
  using (bucket_id = 'jobboard-files');

-- purge-orphan-files (daily cron, 18:17 UTC) removes whatever this returns.
-- A job board file goes once no posting whose files are still kept names it.
create or replace function public.orphaned_storage_objects()
 returns table(bucket_id text, name text)
 language sql
 stable security definer
 set search_path to 'public', 'storage'
as $function$
  select o.bucket_id, o.name from storage.objects o
  where split_part(o.name, '/', 1) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
    and not exists (select 1 from auth.users u where u.id::text = split_part(o.name, '/', 1))
  union
  select o.bucket_id, o.name from storage.objects o
  where o.bucket_id = 'circle-attachments'
    and o.created_at < now() - interval '1 day'
    and not exists (select 1 from public.circle_messages m where m.attachment_path = o.name)
  union
  select o.bucket_id, o.name from storage.objects o
  where o.bucket_id = 'jobboard-files'
    and o.created_at < now() - interval '1 day'
    and not exists (
      select 1 from public.yonsei_jobboard_details d
      where d.files_expire_at > now()
        and d.attachments @> jsonb_build_array(jsonb_build_object('path', o.name))
    );
$function$;
