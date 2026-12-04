-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Access rules and the patch functions (docs/PLAN.md §5, phase 0).
-- Run with `pnpm db:test` against the local stack.
--
-- Two accounts, Ann and Bob. Every block signs in as one of them the way
-- PostgREST does (role `authenticated` + JWT claims) and checks that Ann can
-- neither see nor change anything of Bob's.

begin;

create extension if not exists pgtap with schema extensions;

select plan(94);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create schema tests;
grant usage on schema tests to anon, authenticated;

create function tests.login(p_user uuid) returns void
language sql as $$
  select set_config('role', 'authenticated', true),
         set_config('request.jwt.claims',
                    json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

create function tests.login_anon() returns void
language sql as $$
  select set_config('role', 'anon', true),
         set_config('request.jwt.claims', '{"role":"anon"}', true);
$$;

create function tests.logout() returns void
language sql as $$
  select set_config('role', 'postgres', true),
         set_config('request.jwt.claims', '{}', true);
$$;

create function tests.ann() returns uuid language sql immutable as
  $$ select 'a0000000-0000-4000-8000-000000000001'::uuid $$;
create function tests.bob() returns uuid language sql immutable as
  $$ select 'b0000000-0000-4000-8000-000000000002'::uuid $$;

-- Fixed ids. a* belong to Ann, b* to Bob.
create function tests.id(p_name text) returns uuid language sql immutable as $$
  select case p_name
    when 'ann_folder'  then 'a1000000-0000-4000-8000-000000000001'
    when 'ann_canvas'  then 'a2000000-0000-4000-8000-000000000001'
    when 'ann_canvas2' then 'a3000000-0000-4000-8000-000000000001'
    when 'ann_sticker' then 'a4000000-0000-4000-8000-000000000001'
    when 'ann_canvas3' then 'a5000000-0000-4000-8000-000000000001'
    when 'b64patch1'   then 'c7000000-0000-4000-8000-000000000001'
    when 'bob_canvas'  then 'b2000000-0000-4000-8000-000000000002'
    when 'bob_sticker' then 'b4000000-0000-4000-8000-000000000002'
    when 'patch1'      then 'c1000000-0000-4000-8000-000000000001'
    when 'patch2'      then 'c2000000-0000-4000-8000-000000000001'
    when 'patch3'      then 'c3000000-0000-4000-8000-000000000001'
    when 'patch4'      then 'c4000000-0000-4000-8000-000000000001'
    when 'bob_patch'   then 'c5000000-0000-4000-8000-000000000002'
    when 'evil_patch'  then 'c6000000-0000-4000-8000-000000000001'
  end::uuid
$$;

create function tests.hash(p_digit text) returns text language sql immutable as
  $$ select repeat(p_digit, 64) $$;

insert into auth.users (id, instance_id, aud, role, email)
values
  (tests.ann(), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'ann@example.test'),
  (tests.bob(), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'bob@example.test');

-- ---------------------------------------------------------------------------
-- Schema shape
-- ---------------------------------------------------------------------------

select is(
  (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relrowsecurity
      and c.relname in ('library_nodes', 'boards', 'board_patches', 'board_files', 'stickers')),
  5::bigint,
  'row-level security is on for all five tables'
);

select is(
  (select count(*) from pg_attribute a
    where a.attstorage = 'e'
      and (a.attrelid, a.attname) in (
        ('public.boards'::regclass, 'snapshot'),
        ('public.board_patches'::regclass, 'body'),
        ('public.stickers'::regclass, 'body'))),
  3::bigint,
  'snapshot and body columns are STORAGE EXTERNAL (no second compression)'
);

select is(
  (select count(*) from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('append_patch', 'compact_board', 'board_changes',
                        'unused_board_files', 'library_nodes_create_board')
      and exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%')),
  5::bigint,
  'the functions pin search_path'
);

select is(
  (select public from storage.buckets where id = 'files'),
  false,
  'the files bucket exists and is private'
);

-- ---------------------------------------------------------------------------
-- Signed-out callers get nothing
-- ---------------------------------------------------------------------------

select tests.login_anon();

select throws_ok($$ select * from public.library_nodes $$, '42501', null, 'anon cannot read library_nodes');
select throws_ok($$ select * from public.boards $$,        '42501', null, 'anon cannot read boards');
select throws_ok($$ select * from public.board_patches $$, '42501', null, 'anon cannot read board_patches');
select throws_ok($$ select * from public.board_files $$,   '42501', null, 'anon cannot read board_files');
select throws_ok($$ select * from public.stickers $$,      '42501', null, 'anon cannot read stickers');
select throws_ok(
  $$ select public.append_patch(tests.id('bob_canvas'), tests.id('evil_patch'), '\x00') $$,
  '42501', null, 'anon cannot call append_patch');
select throws_ok(
  $$ select public.compact_board(tests.id('bob_canvas'), '\x00', 1) $$,
  '42501', null, 'anon cannot call compact_board');

-- ---------------------------------------------------------------------------
-- Each account creates its own rows
-- ---------------------------------------------------------------------------

select tests.login(tests.bob());

insert into public.library_nodes (id, kind, name) values (tests.id('bob_canvas'), 'canvas', 'Bob notes');
insert into public.stickers (id, number, width, height, body)
values (tests.id('bob_sticker'), 1, 10, 10, '\xb0b0');
insert into public.board_files (board_id, hash, ext, byte_size)
values (tests.id('bob_canvas'), tests.hash('b'), 'jpg', 100);
select is(
  public.append_patch(tests.id('bob_canvas'), tests.id('bob_patch'), '\xb0b0b0'),
  1::bigint, 'Bob appends his first patch');

select tests.login(tests.ann());

select lives_ok($$
  insert into public.library_nodes (id, kind, name) values (tests.id('ann_folder'), 'folder', 'Ann folder');
  insert into public.library_nodes (id, parent_id, kind, name)
  values (tests.id('ann_canvas'), tests.id('ann_folder'), 'canvas', 'Ann notes'),
         (tests.id('ann_canvas2'), null, 'canvas', 'Ann more');
$$, 'Ann creates a folder and two canvases with client-made ids');

select is(
  (select owner_id from public.library_nodes where id = tests.id('ann_canvas')),
  tests.ann(), 'owner_id defaults to the signed-in account');

select is(
  (select count(*) from public.boards where id in (tests.id('ann_canvas'), tests.id('ann_canvas2'))),
  2::bigint, 'each canvas node gets its board row');

select is(
  (select count(*) from public.boards where id = tests.id('ann_folder')),
  0::bigint, 'a folder gets no board row');

-- ---------------------------------------------------------------------------
-- library_nodes
-- ---------------------------------------------------------------------------

select is((select count(*) from public.library_nodes), 3::bigint, 'Ann sees only her 3 nodes');
select is(
  (select count(*) from public.library_nodes where id = tests.id('bob_canvas')),
  0::bigint, 'Ann cannot read Bob''s node');

select throws_ok(
  $$ insert into public.library_nodes (id, owner_id, kind, name)
     values (gen_random_uuid(), tests.bob(), 'canvas', 'planted') $$,
  '42501', null, 'Ann cannot insert a node owned by Bob');

select throws_ok(
  $$ insert into public.library_nodes (id, parent_id, kind, name)
     values (gen_random_uuid(), tests.id('bob_canvas'), 'canvas', 'child of Bob') $$,
  '23503', null, 'Ann cannot hang a node under Bob''s node');

update public.library_nodes set name = 'hacked', deleted = true where id = tests.id('bob_canvas');
delete from public.library_nodes where id = tests.id('bob_canvas');

select throws_ok(
  $$ update public.library_nodes set owner_id = tests.bob() where id = tests.id('ann_folder') $$,
  '42501', null, 'Ann cannot give a node to Bob');

select throws_ok(
  $$ update public.library_nodes set kind = 'folder' where id = tests.id('ann_canvas') $$,
  '42501', null, 'a node''s kind cannot change');

select lives_ok(
  $$ update public.library_nodes set name = 'Renamed', sort_order = 2.5, deleted = false
      where id = tests.id('ann_folder') $$,
  'Ann can rename and reorder her own node');

select tests.logout();

select is(
  (select name || '/' || deleted::text from public.library_nodes where id = tests.id('bob_canvas')),
  'Bob notes/false', 'Bob''s node is untouched by Ann''s update and delete');

-- ---------------------------------------------------------------------------
-- boards and board_patches: read-only for clients, own rows only
-- ---------------------------------------------------------------------------

select tests.login(tests.ann());

select is(
  (select count(*) from public.boards where id = tests.id('bob_canvas')),
  0::bigint, 'Ann cannot read Bob''s board');
select is(
  (select count(*) from public.board_patches where board_id = tests.id('bob_canvas')),
  0::bigint, 'Ann cannot read Bob''s patches');

select throws_ok(
  $$ insert into public.boards (id, owner_id) values (gen_random_uuid(), tests.ann()) $$,
  '42501', null, 'clients cannot insert into boards');
select throws_ok(
  $$ update public.boards set head_seq = 99 where id = tests.id('ann_canvas') $$,
  '42501', null, 'clients cannot update boards directly, not even their own');
select throws_ok(
  $$ delete from public.boards where id = tests.id('bob_canvas') $$,
  '42501', null, 'clients cannot delete from boards');
select throws_ok(
  $$ insert into public.board_patches (board_id, seq, author_id, patch_id, body)
     values (tests.id('bob_canvas'), 2, tests.bob(), gen_random_uuid(), '\x00') $$,
  '42501', null, 'clients cannot insert into board_patches');
select throws_ok(
  $$ update public.board_patches set body = '\x00' where board_id = tests.id('bob_canvas') $$,
  '42501', null, 'clients cannot update board_patches');
select throws_ok(
  $$ delete from public.board_patches where board_id = tests.id('bob_canvas') $$,
  '42501', null, 'clients cannot delete from board_patches');

-- ---------------------------------------------------------------------------
-- append_patch
-- ---------------------------------------------------------------------------

select is(public.append_patch(tests.id('ann_canvas'), tests.id('patch1'), '\x0101'),     1::bigint, 'first patch is seq 1');
select is(public.append_patch(tests.id('ann_canvas'), tests.id('patch2'), '\x020202'),   2::bigint, 'second patch is seq 2');
select is(public.append_patch(tests.id('ann_canvas'), tests.id('patch3'), '\x03030303'), 3::bigint, 'third patch is seq 3');
select is(public.append_patch(tests.id('ann_canvas'), tests.id('patch2'), '\x020202'),   2::bigint,
  'a retry with the same patch id returns the first seq');
select is(public.append_patch(tests.id('ann_canvas2'), tests.id('patch1'), '\xaa'),      1::bigint,
  'numbering is per board');

select is(
  (select head_seq::text || '/' || snapshot_seq::text || '/' || patch_bytes::text
     from public.boards where id = tests.id('ann_canvas')),
  '3/0/9', 'head_seq 3, no snapshot, 9 patch bytes; the retry stored nothing');

select results_eq(
  $$ select seq, body from public.board_patches where board_id = tests.id('ann_canvas') order by seq $$,
  $$ values (1::bigint, '\x0101'::bytea), (2, '\x020202'), (3, '\x03030303') $$,
  'the patches are stored in order with their bodies');

select throws_ok(
  $$ select public.append_patch(tests.id('bob_canvas'), tests.id('evil_patch'), '\xee') $$,
  'P0002', 'board not found', 'Ann cannot append to Bob''s board');
select throws_ok(
  $$ select public.append_patch(gen_random_uuid(), tests.id('evil_patch'), '\xee') $$,
  'P0002', 'board not found', 'a missing board gives the same error as another account''s');
select throws_ok(
  $$ select public.append_patch(tests.id('ann_canvas'), tests.id('patch4'), null) $$,
  '22004', null, 'a patch needs a body');

-- ---------------------------------------------------------------------------
-- compact_board
-- ---------------------------------------------------------------------------

select throws_ok(
  $$ select public.compact_board(tests.id('bob_canvas'), '\xee', 1) $$,
  'P0002', 'board not found', 'Ann cannot compact Bob''s board');
select throws_ok(
  $$ select public.compact_board(tests.id('ann_canvas'), '\x5a5a', 4) $$,
  '22023', null, 'cannot compact beyond the newest patch');

select is(public.compact_board(tests.id('ann_canvas'), '\x5a5a', 2), true, 'compacting at seq 2 writes the snapshot');

select is(
  (select encode(snapshot, 'hex') || '/' || snapshot_seq::text || '/' || head_seq::text || '/' || patch_bytes::text
     from public.boards where id = tests.id('ann_canvas')),
  '5a5a/2/3/4', 'snapshot stored at seq 2; head stays 3; only patch 3''s bytes remain');

select results_eq(
  $$ select seq from public.board_patches where board_id = tests.id('ann_canvas') order by seq $$,
  $$ values (3::bigint) $$,
  'the folded patches 1 and 2 are deleted, patch 3 stays');

select is(public.compact_board(tests.id('ann_canvas'), '\x0bad', 2), false, 'compacting at the same seq again is a no-op');
select is(public.compact_board(tests.id('ann_canvas'), '\x0bad', 1), false, 'compacting at an older seq is a no-op');
select is(
  (select encode(snapshot, 'hex') from public.boards where id = tests.id('ann_canvas')),
  '5a5a', 'a no-op compaction leaves the snapshot alone');

select is(public.append_patch(tests.id('ann_canvas'), tests.id('patch4'), '\x04'), 4::bigint,
  'numbering continues after a compaction');

-- ---------------------------------------------------------------------------
-- board_changes
-- ---------------------------------------------------------------------------

select results_eq(
  $$ select kind, seq, body from public.board_changes(tests.id('ann_canvas'), 0) $$,
  $$ values ('snapshot', 2::bigint, '\x5a5a'::bytea), ('patch', 3, '\x03030303'), ('patch', 4, '\x04') $$,
  'opening a board returns the snapshot then the patches after it');
select results_eq(
  $$ select kind, seq from public.board_changes(tests.id('ann_canvas'), 3) $$,
  $$ values ('patch', 4::bigint) $$,
  'a client at seq 3 gets only patch 4');
select is_empty(
  $$ select * from public.board_changes(tests.id('ann_canvas'), 4) $$,
  'a client that is up to date gets nothing');
select results_eq(
  $$ select kind, seq from public.board_changes(tests.id('ann_canvas'), 1) $$,
  $$ values ('snapshot', 2::bigint), ('patch', 3), ('patch', 4) $$,
  'a client behind the snapshot gets the snapshot again');
select is_empty(
  $$ select * from public.board_changes(tests.id('bob_canvas'), 0) $$,
  'Ann gets nothing from board_changes on Bob''s board');

-- ---------------------------------------------------------------------------
-- Base64 variants (what the clients call): same rules, text instead of bytea
-- ---------------------------------------------------------------------------

insert into public.library_nodes (id, kind, name)
values (tests.id('ann_canvas3'), 'canvas', 'Base64');

-- 80 bytes: long enough for encode(…, 'base64') to break the line.
select is(
  public.append_patch_b64(tests.id('ann_canvas3'), tests.id('b64patch1'),
                          encode(decode(repeat('ab', 80), 'hex'), 'base64')),
  1::bigint, 'append_patch_b64 stores a patch and returns its seq');
select is(
  (select body from public.board_patches where board_id = tests.id('ann_canvas3') and seq = 1),
  decode(repeat('ab', 80), 'hex'),
  'append_patch_b64 stores the decoded bytes');
select is(
  public.append_patch_b64(tests.id('ann_canvas3'), tests.id('b64patch1'), 'AA=='),
  1::bigint, 'append_patch_b64: a retry with the same patch id returns the first seq');
select results_eq(
  $$ select kind, seq, body from public.board_changes_b64(tests.id('ann_canvas3'), 0) $$,
  $$ select 'patch'::text, 1::bigint, repeat('q6ur', 26) || 'q6s=' $$,
  'board_changes_b64 returns the body as one unbroken base64 string');
select is(
  public.compact_board_b64(tests.id('ann_canvas3'), 'c25hcA==', 1),
  true, 'compact_board_b64 writes the snapshot');
select results_eq(
  $$ select kind, seq, body from public.board_changes_b64(tests.id('ann_canvas3')) $$,
  $$ values ('snapshot'::text, 1::bigint, 'c25hcA=='::text) $$,
  'board_changes_b64 returns the snapshot, and p_after_seq defaults to 0');
select throws_ok(
  $$ select public.append_patch_b64(tests.id('bob_canvas'), gen_random_uuid(), 'AA==') $$,
  'P0002', 'board not found', 'Ann cannot append to Bob''s board through append_patch_b64');
select throws_ok(
  $$ select public.compact_board_b64(tests.id('bob_canvas'), 'AA==', 1) $$,
  'P0002', 'board not found', 'Ann cannot compact Bob''s board through compact_board_b64');
select is_empty(
  $$ select * from public.board_changes_b64(tests.id('bob_canvas'), 0) $$,
  'Ann gets nothing from board_changes_b64 on Bob''s board');
select ok(
  not has_function_privilege('anon', 'public.append_patch_b64(uuid, uuid, text)', 'execute')
  and not has_function_privilege('anon', 'public.compact_board_b64(uuid, text, bigint)', 'execute')
  and not has_function_privilege('anon', 'public.board_changes_b64(uuid, bigint)', 'execute'),
  'signed-out callers cannot execute the base64 functions');
select is(
  (select count(*) from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('append_patch_b64', 'compact_board_b64', 'board_changes_b64', 'to_base64')
      and not p.prosecdef
      and exists (select 1 from unnest(p.proconfig) c where c like 'search_path=%')),
  4::bigint,
  'the base64 functions are security invoker and pin search_path');

-- ---------------------------------------------------------------------------
-- board_files and unused_board_files
-- ---------------------------------------------------------------------------

select lives_ok($$
  insert into public.board_files (board_id, hash, ext, byte_size, created_at) values
    (tests.id('ann_canvas'),  tests.hash('1'), 'jpg', 10, now() - interval '2 hours'),
    (tests.id('ann_canvas'),  tests.hash('2'), 'png', 20, now() - interval '2 hours'),
    (tests.id('ann_canvas'),  tests.hash('3'), 'jpg', 30, now() - interval '2 hours'),
    (tests.id('ann_canvas'),  tests.hash('4'), 'jpg', 40, now()),
    (tests.id('ann_canvas2'), tests.hash('1'), 'jpg', 10, now() - interval '2 hours');
$$, 'Ann records the files her boards use');

insert into public.stickers (id, number, width, height, body, file_hashes)
values (tests.id('ann_sticker'), 1, 5, 5, '\xa1', array[tests.hash('3')]);

select is(
  (select count(*) from public.board_files where board_id = tests.id('bob_canvas')),
  0::bigint, 'Ann cannot read Bob''s board_files');
select throws_ok(
  $$ insert into public.board_files (board_id, hash, ext, byte_size)
     values (tests.id('bob_canvas'), tests.hash('e'), 'jpg', 1) $$,
  '23503', null, 'Ann cannot record a file on Bob''s board');
select throws_ok(
  $$ insert into public.board_files (board_id, hash, owner_id, ext, byte_size)
     values (tests.id('bob_canvas'), tests.hash('e'), tests.bob(), 'jpg', 1) $$,
  '42501', null, 'Ann cannot insert a board_files row owned by Bob');
select throws_ok(
  $$ insert into public.board_files (board_id, hash, ext, byte_size)
     values (tests.id('ann_canvas'), 'not-a-hash', 'jpg', 1) $$,
  '23514', null, 'a file hash must be 64 lower-case hex digits');

delete from public.board_files where board_id = tests.id('bob_canvas');

select results_eq(
  $$ select hash, ext, path from public.unused_board_files(tests.id('ann_canvas')) $$,
  $$ select tests.hash('2'), 'png', tests.ann()::text || '/' || tests.hash('2') || '.png' $$,
  'unused files: not the one another board uses, not the one a sticker uses, not one recorded in the last hour');
select is_empty(
  $$ select * from public.unused_board_files(tests.id('ann_canvas'), array[tests.hash('2')]) $$,
  'unused files: the hashes the board keeps are left out');

-- A canvas in the trash (soft-deleted) still protects its files; only a
-- purge (hard delete) releases them. A deleted sticker holds nothing.
insert into public.board_files (board_id, hash, ext, byte_size)
values (tests.id('ann_canvas3'), tests.hash('2'), 'png', 20);
update public.library_nodes set deleted = true
 where id in (tests.id('ann_canvas2'), tests.id('ann_canvas3'));
update public.stickers set deleted = true where id = tests.id('ann_sticker');

select results_eq(
  $$ select hash from public.unused_board_files(tests.id('ann_canvas')) $$,
  $$ select tests.hash('3') $$,
  'unused files: a canvas in the trash still holds its files, a deleted sticker does not');

delete from public.library_nodes where id = tests.id('ann_canvas3');

select results_eq(
  $$ select hash from public.unused_board_files(tests.id('ann_canvas')) $$,
  $$ select tests.hash(d) from unnest(array['2', '3']) d $$,
  'unused files: purging a canvas releases the files only it used');
select is_empty(
  $$ select * from public.unused_board_files(tests.id('bob_canvas')) $$,
  'Ann gets nothing from unused_board_files on Bob''s board');

-- ---------------------------------------------------------------------------
-- stickers
-- ---------------------------------------------------------------------------

select is((select count(*) from public.stickers), 1::bigint, 'Ann sees only her own sticker');
select throws_ok(
  $$ insert into public.stickers (id, owner_id, number, width, height, body)
     values (gen_random_uuid(), tests.bob(), 2, 1, 1, '\x00') $$,
  '42501', null, 'Ann cannot insert a sticker owned by Bob');
select throws_ok(
  $$ update public.stickers set owner_id = tests.bob() where id = tests.id('ann_sticker') $$,
  '42501', null, 'Ann cannot give a sticker to Bob');

update public.stickers set number = 99, deleted = true where id = tests.id('bob_sticker');
delete from public.stickers where id = tests.id('bob_sticker');

-- ---------------------------------------------------------------------------
-- Storage: the files bucket, one folder per account
-- ---------------------------------------------------------------------------

select lives_ok(
  $$ insert into storage.objects (bucket_id, name, owner_id)
     values ('files', tests.ann()::text || '/' || tests.hash('1') || '.jpg', tests.ann()::text) $$,
  'Ann can add a file in her own folder');
select throws_ok(
  $$ insert into storage.objects (bucket_id, name, owner_id)
     values ('files', tests.bob()::text || '/' || tests.hash('e') || '.jpg', tests.ann()::text) $$,
  '42501', null, 'Ann cannot add a file in Bob''s folder');
select throws_ok(
  $$ insert into storage.objects (bucket_id, name, owner_id)
     values ('files', tests.hash('e') || '.jpg', tests.ann()::text) $$,
  '42501', null, 'Ann cannot add a file outside any folder');

select tests.login(tests.bob());
insert into storage.objects (bucket_id, name, owner_id)
values ('files', tests.bob()::text || '/' || tests.hash('b') || '.jpg', tests.bob()::text);

select tests.login(tests.ann());

select is(
  (select count(*) from storage.objects where bucket_id = 'files'),
  1::bigint, 'Ann sees only the file in her own folder');
select is(
  (select count(*) from storage.objects where name like tests.bob()::text || '/%'),
  0::bigint, 'Ann cannot read files in Bob''s folder');

update storage.objects set name = tests.ann()::text || '/stolen.jpg'
 where name like tests.bob()::text || '/%';
update storage.objects set metadata = '{"changed":true}'
 where name like tests.ann()::text || '/%';

-- Storage refuses direct SQL deletes unless this is set; the Storage API sets
-- it too. With it set, only row-level security stands between Ann and Bob's
-- file, which is what this checks.
set local storage.allow_delete_query = 'true';
delete from storage.objects where name like tests.bob()::text || '/%';

select tests.logout();

select is(
  (select count(*) from storage.objects
    where bucket_id = 'files' and name = tests.bob()::text || '/' || tests.hash('b') || '.jpg'),
  1::bigint, 'Bob''s file survives Ann''s rename and delete');
select is(
  (select count(*) from storage.objects where bucket_id = 'files' and metadata @> '{"changed":true}'),
  0::bigint, 'files cannot be changed after upload, not even by their owner');

-- ---------------------------------------------------------------------------
-- Bob's rows after everything Ann tried
-- ---------------------------------------------------------------------------

select is(
  (select head_seq::text || '/' || snapshot_seq::text || '/' || coalesce(encode(snapshot, 'hex'), 'null')
     from public.boards where id = tests.id('bob_canvas')),
  '1/0/null', 'Bob''s board is untouched');
select results_eq(
  $$ select seq, body from public.board_patches where board_id = tests.id('bob_canvas') $$,
  $$ values (1::bigint, '\xb0b0b0'::bytea) $$,
  'Bob''s patch is untouched');
select is(
  (select count(*) from public.board_files where board_id = tests.id('bob_canvas')),
  1::bigint, 'Bob''s board_files row is untouched');
select is(
  (select number::text || '/' || deleted::text from public.stickers where id = tests.id('bob_sticker')),
  '1/false', 'Bob''s sticker is untouched');

-- ---------------------------------------------------------------------------
-- Deleting for good
-- ---------------------------------------------------------------------------

select tests.login(tests.ann());
delete from public.library_nodes where id = tests.id('ann_folder');
select tests.logout();

select is(
  (select count(*) from public.library_nodes where id = tests.id('ann_canvas'))
  + (select count(*) from public.boards where id = tests.id('ann_canvas'))
  + (select count(*) from public.board_patches where board_id = tests.id('ann_canvas'))
  + (select count(*) from public.board_files where board_id = tests.id('ann_canvas')),
  0::bigint, 'deleting a folder for good removes its canvases, boards, patches and file rows');
select is(
  (select count(*) from public.boards where id = tests.id('ann_canvas2')),
  1::bigint, 'a canvas outside the folder is kept');

delete from auth.users where id = tests.bob();

select is(
  (select count(*) from public.library_nodes where owner_id = tests.bob())
  + (select count(*) from public.boards where owner_id = tests.bob())
  + (select count(*) from public.board_patches where author_id = tests.bob())
  + (select count(*) from public.board_files where owner_id = tests.bob())
  + (select count(*) from public.stickers where owner_id = tests.bob()),
  0::bigint, 'deleting an account removes all of its rows');

select * from finish();
rollback;
