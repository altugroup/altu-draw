-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- A canvas in the trash keeps its files.
--
-- Deleting a canvas in the library is a soft delete (`library_nodes.deleted
-- = true`): the row, its board, patches and `board_files` rows all stay until
-- the canvas is purged (a hard delete of the node). Until then the canvas can
-- still be restored by clearing the flag, so its image files must not be
-- removed from Storage.
--
-- The first version of unused_board_files() ignored other boards whose node
-- was soft-deleted, so cleaning up board A (after a compaction, or when A is
-- purged) could delete a file that trashed board B still shows. Now every
-- other board that has a `board_files` row for the file protects it, deleted
-- or not. A purged board has no rows left (the hard delete cascades), so it
-- protects nothing.
--
-- Second change: a file recorded less than an hour ago is never listed.
-- A device records the file (upload + `board_files` row) just before it sends
-- the patch that shows it; another device compacting the board in between
-- would not see the image yet and would delete the file under it. An hour
-- covers that gap; the row stays, so a later cleanup still finds the file.
--
-- Purging a canvas: call unused_board_files(board) with the default p_keep
-- BEFORE deleting the node, delete those paths through the Storage API, then
-- delete the node.

create or replace function public.unused_board_files(
  p_board_id uuid,
  p_keep     text[] default '{}'
)
returns table (hash text, ext text, path text)
language sql
stable
security invoker
set search_path = ''
as $$
  select f.hash, f.ext, f.owner_id::text || '/' || f.hash || '.' || f.ext
    from public.board_files f
   where f.board_id = p_board_id
     and f.hash <> all (coalesce(p_keep, '{}'))
     and f.created_at < now() - interval '1 hour'
     and not exists (
       select 1
         from public.board_files o
        where o.owner_id = f.owner_id
          and o.hash = f.hash
          and o.board_id <> f.board_id
     )
     and not exists (
       select 1
         from public.stickers s
        where s.owner_id = f.owner_id
          and not s.deleted
          and s.file_hashes @> array[f.hash]
     )
   order by f.hash
$$;
