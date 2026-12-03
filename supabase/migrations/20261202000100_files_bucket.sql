-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Image files (docs/PLAN.md §5): a private bucket `files`, one file per
-- image at `{user id}/{hash}.jpg` or `.png`. Each account can read, add and
-- delete only inside its own folder. There is no update policy: a file's
-- name is its content hash, so files never change.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('files', 'files', false, 20971520, array['image/jpeg', 'image/png'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

create policy files_owner_read on storage.objects
  for select to authenticated
  using (
    bucket_id = 'files'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

create policy files_owner_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'files'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

create policy files_owner_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'files'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );
