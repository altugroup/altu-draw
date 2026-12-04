-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Shared boards and folders (spec/collaboration.md §2.15, §3; migration
-- 20261204053500_collaboration.sql). Run with `pnpm db:test` against the
-- local stack, or selfhost/test-db.sh.
--
-- Olivia owns a tree:
--
--   F1/              ed_f (editor), vw_f (viewer)
--     F2/            ed_f2 (editor)
--       B2           (two folder levels below F1, one below F2)
--     F3/
--     B1             (one level below F1)
--   B0               ed_b (editor), vw_b (viewer), link members
--   OB, FX/          not shared
--
-- The realtime.messages tests are skipped where Realtime has not created
-- that table (a local stack with [realtime] disabled).

begin;

create extension if not exists pgtap with schema extensions;

select plan(237);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create schema tests;
grant usage on schema tests to anon, authenticated, service_role;

create function tests.login(p_user uuid) returns void
language sql as $$
  select set_config('role', 'authenticated', true),
         set_config('request.jwt.claims',
                    json_build_object('sub', p_user, 'role', 'authenticated')::text, true);
$$;

create function tests.logout() returns void
language sql as $$
  select set_config('role', 'postgres', true),
         set_config('request.jwt.claims', '{}', true);
$$;

create function tests.u(p_name text) returns uuid language sql immutable as
  $$ select md5('collab-user:' || p_name)::uuid $$;
create function tests.n(p_name text) returns uuid language sql immutable as
  $$ select md5('collab-node:' || p_name)::uuid $$;
create function tests.mail(p_name text) returns text language sql immutable as
  $$ select p_name || '@example.test' $$;
create function tests.epoch(p_node text) returns bigint language sql stable as
  $$ select channel_epoch from public.boards where id = tests.n(p_node) $$;
create function tests.topic(p_node text) returns text language sql stable as
  $$ select format('board:%s:%s', tests.n(p_node), tests.epoch(p_node)) $$;

create function tests.user(p_name text, p_verified boolean default true, p_profile boolean default true)
returns void language plpgsql as $$
begin
  insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at)
  values (tests.u(p_name), '00000000-0000-0000-0000-000000000000', 'authenticated',
          'authenticated', tests.mail(p_name), case when p_verified then now() end);
  if p_profile then
    insert into public.profiles (user_id, display_name, colour)
    values (tests.u(p_name), initcap(replace(p_name, '_', ' ')), 1);
  end if;
end;
$$;

-- Can p_user join p_topic for p_ext ('broadcast' | 'presence') to send
-- (p_mode 'write') or receive ('read')? Realtime's own check, on a probe
-- row. Skipped when realtime.messages does not exist.
create function tests.rt(p_user text, p_topic text, p_ext text, p_mode text,
                         p_expected boolean, p_desc text)
returns text language plpgsql as $$
declare
  v_ok boolean;
  v_id uuid := gen_random_uuid();
begin
  if to_regclass('realtime.messages') is null then
    return extensions.skip('Realtime is not running here: ' || p_desc, 1);
  end if;
  if p_mode = 'read' then
    execute 'insert into realtime.messages (id, topic, extension, payload, event, private)
             values ($1, $2, $3, ''{}'', ''probe'', true)' using v_id, p_topic, p_ext;
  end if;
  perform tests.login(tests.u(p_user));
  perform set_config('realtime.topic', p_topic, true);
  if p_mode = 'write' then
    begin
      execute 'insert into realtime.messages (id, topic, extension, payload, event, private)
               values ($1, $2, $3, ''{}'', ''probe'', true)' using v_id, p_topic, p_ext;
      v_ok := true;
    exception when insufficient_privilege then
      v_ok := false;
    end;
  else
    execute 'select count(*) = 1 from realtime.messages where id = $1' into v_ok using v_id;
  end if;
  perform tests.logout();
  return extensions.is(v_ok, p_expected, p_desc);
end;
$$;

update public.app_config
   set billing_enabled = false, free_max_canvases = 3, free_max_bytes = null,
       sharing_enabled = true, share_max_members = 30, share_max_invites_per_day = 50;

select tests.user('olivia');
select tests.user('ed_b');
select tests.user('vw_b');
select tests.user('ed_f');
select tests.user('vw_f');
select tests.user('ed_f2');
select tests.user('linker');
select tests.user('linker2');
select tests.user('stranger');
select tests.user('noprof', true, false);
select tests.user('unverified', false);

-- ---------------------------------------------------------------------------
-- Schema
-- ---------------------------------------------------------------------------

select is(
  (select count(*) from pg_class c
    where c.relnamespace = 'public'::regnamespace and c.relrowsecurity
      and c.relname in ('profiles', 'node_members', 'node_invites', 'node_link_access')),
  4::bigint, 'row-level security is on for the four new tables');

select is(
  (select count(*) from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('node_role', 'can_read_board', 'can_edit_board', 'can_edit_node',
                        'sharing_active', 'board_access', 'invite_to_node', 'redeem_invites',
                        'set_link_access', 'open_node_link', 'node_people', 'shared_with_me',
                        'library_nodes_member_guard', 'library_nodes_ancestors',
                        'can_read_board_topic', 'can_edit_board_topic', 'rotate_board_epochs')
      and exists (select 1 from unnest(p.proconfig) c where c = 'search_path=""')),
  17::bigint, 'the new functions pin an empty search_path');

select is(
  (select array_agg(privilege_type::text order by privilege_type)
     from information_schema.role_table_grants
    where table_schema = 'public' and table_name = 'node_members' and grantee = 'authenticated'),
  array['SELECT'], 'clients only read node_members');

select ok(
  not exists (select 1 from information_schema.columns
               where table_schema = 'public' and table_name = 'board_patches'
                 and column_name = 'owner_id')
  and exists (select 1 from information_schema.columns
               where table_schema = 'public' and table_name = 'board_patches'
                 and column_name = 'author_id' and is_nullable = 'YES'),
  'board_patches.owner_id is replaced by a nullable author_id');

select is(
  (select confdeltype from pg_constraint
    where conrelid = 'public.board_patches'::regclass and contype = 'f'
      and conkey = array[(select attnum from pg_attribute
                           where attrelid = 'public.board_patches'::regclass
                             and attname = 'author_id')]),
  'n'::"char", 'author_id is on delete set null');

select is(
  (select sharing_enabled from public.app_config where id)::text
  || (select column_default from information_schema.columns
       where table_schema = 'public' and table_name = 'app_config' and column_name = 'sharing_enabled'),
  'truefalse', 'sharing_enabled defaults to false (turned on for these tests)');

-- ---------------------------------------------------------------------------
-- profiles
-- ---------------------------------------------------------------------------

select tests.login(tests.u('noprof'));
select throws_ok(
  $$ insert into public.profiles (user_id, display_name, colour) values (tests.u('noprof'), '   ', 0) $$,
  '23514', null, 'a blank display name is refused');
select throws_ok(
  $$ insert into public.profiles (user_id, display_name, colour) values (tests.u('noprof'), repeat('x', 41), 0) $$,
  '23514', null, 'a display name over 40 characters is refused');
select throws_ok(
  $$ insert into public.profiles (user_id, display_name, colour) values (tests.u('stranger'), 'Fake', 0) $$,
  '42501', null, 'nobody writes another account''s profile');
select is((select count(*) from public.profiles), 0::bigint,
  'other people''s profiles are not readable directly');
select tests.logout();

-- ---------------------------------------------------------------------------
-- The tree and ancestors
-- ---------------------------------------------------------------------------

select tests.login(tests.u('olivia'));
insert into public.library_nodes (id, kind, name, parent_id, ancestors) values
  (tests.n('F1'), 'folder', 'Course',  null,           '{}'),
  (tests.n('F2'), 'folder', 'Week 3',  tests.n('F1'),  array[tests.n('OB')]),
  (tests.n('F3'), 'folder', 'Week 4',  tests.n('F1'),  '{}'),
  (tests.n('B1'), 'canvas', 'Intro',   tests.n('F1'),  '{}'),
  (tests.n('B2'), 'canvas', 'Lecture', tests.n('F2'),  '{}'),
  (tests.n('B0'), 'canvas', 'Shared',  null,           '{}'),
  (tests.n('OB'), 'canvas', 'Private', null,           '{}'),
  (tests.n('FX'), 'folder', 'Other',   null,           '{}');
select tests.logout();

select is((select ancestors from public.library_nodes where id = tests.n('B2')),
  array[tests.n('F1'), tests.n('F2')], 'ancestors after insert: the folders from the top down');
select is((select ancestors from public.library_nodes where id = tests.n('F2')),
  array[tests.n('F1')], 'a value sent by the client is ignored');
select is((select ancestors from public.library_nodes where id = tests.n('B0')),
  '{}'::uuid[], 'top level: no ancestors');

select tests.login(tests.u('olivia'));
update public.library_nodes set ancestors = array[tests.n('FX')] where id = tests.n('B1');
select tests.logout();
select is((select ancestors from public.library_nodes where id = tests.n('B1')),
  array[tests.n('F1')], 'a client cannot rewrite ancestors');

select tests.login(tests.u('olivia'));
select throws_ok(
  $$ update public.library_nodes set parent_id = tests.n('F2') where id = tests.n('F1') $$,
  '42P17', null, 'moving a folder into its own descendant is refused');
select throws_ok(
  $$ update public.library_nodes set parent_id = tests.n('F1') where id = tests.n('F1') $$,
  '42P17', null, 'moving a folder into itself is refused');
update public.library_nodes set parent_id = tests.n('FX') where id = tests.n('F2');
select tests.logout();
select is((select ancestors from public.library_nodes where id = tests.n('B2')),
  array[tests.n('FX'), tests.n('F2')], 'moving a folder rewrites its descendants'' ancestors');
select tests.login(tests.u('olivia'));
update public.library_nodes set parent_id = tests.n('F1') where id = tests.n('F2');
select tests.logout();
select is((select ancestors from public.library_nodes where id = tests.n('B2')),
  array[tests.n('F1'), tests.n('F2')], 'and moving it back restores them');

-- ---------------------------------------------------------------------------
-- invite_to_node
-- ---------------------------------------------------------------------------

select tests.login(tests.u('olivia'));
create temp table r (k text primary key, v jsonb) on commit drop;
grant all on r to authenticated;
insert into r values ('known',   public.invite_to_node(tests.n('B0'), '  ED_B@Example.test ', 'editor'));
insert into r values ('unknown', public.invite_to_node(tests.n('B0'), 'nobody@example.test', 'editor'));
select public.invite_to_node(tests.n('B0'), tests.mail('vw_b'),  'viewer');
select public.invite_to_node(tests.n('F1'), tests.mail('ed_f'),  'editor');
select public.invite_to_node(tests.n('F1'), tests.mail('vw_f'),  'viewer');
select public.invite_to_node(tests.n('F2'), tests.mail('ed_f2'), 'editor');
select tests.logout();

select is((select array_agg(j order by j) from r, jsonb_object_keys(r.v) j where r.k = 'known'),
          (select array_agg(j order by j) from r, jsonb_object_keys(r.v) j where r.k = 'unknown'),
  'invite_to_node answers with the same keys whether or not the address has an account');
select is((select v->>'status' from r where k = 'known') || (select v->>'status' from r where k = 'unknown'),
  'invitedinvited', 'and the same status');
select is((select role || '/' || source from public.node_members
            where node_id = tests.n('B0') and user_id = tests.u('ed_b')),
  'editor/email', 'an existing verified account (address normalised) gets a member row at once');
select ok((select accepted_at is not null and accepted_by = tests.u('ed_b') from public.node_invites
            where id = ((select v->>'inviteId' from r where k = 'known'))::uuid),
  'and its invite is recorded as accepted');
select ok((select accepted_at is null from public.node_invites
            where id = ((select v->>'inviteId' from r where k = 'unknown'))::uuid),
  'an address without an account gets a pending invite');

select tests.login(tests.u('olivia'));
select lives_ok($$ select public.invite_to_node(tests.n('B0'), 'nobody@example.test', 'viewer') $$,
  'inviting a pending address again renews it');
select tests.logout();
select is((select count(*) || '/' || max(role) from public.node_invites
            where node_id = tests.n('B0') and email_normalised = 'nobody@example.test'),
  '1/viewer', 'one invite, with the new role');

select tests.login(tests.u('olivia'));
select is((public.invite_to_node(tests.n('B0'), tests.mail('olivia'), 'editor'))->>'status', 'invited',
  'the owner''s own address: the same answer');
select throws_ok($$ select public.invite_to_node(tests.n('B0'), 'not-an-address', 'editor') $$,
  '22023', null, 'a malformed address is refused');
select throws_ok($$ select public.invite_to_node(tests.n('B0'), 'x@example.test', 'owner') $$,
  '22023', null, 'a role other than editor or viewer is refused');
select throws_ok($$ select public.invite_to_node(tests.n('B0'), null, 'editor') $$,
  '22004', null, 'a null argument is refused');
select tests.logout();
select is((select count(*) from public.node_members where user_id = tests.u('olivia')), 0::bigint,
  'the owner is never a member row');

select tests.login(tests.u('ed_b'));
select throws_ok($$ select public.invite_to_node(tests.n('B0'), 'x@example.test', 'editor') $$,
  'P0002', 'not found', 'a member cannot invite (owner only: not found)');
select tests.logout();

-- An owner without a profile.
select tests.login(tests.u('noprof'));
insert into public.library_nodes (id, kind, name) values (tests.n('NP'), 'canvas', 'No profile');
select throws_ok($$ select public.invite_to_node(tests.n('NP'), 'x@example.test', 'editor') $$,
  'PT428', 'profile_required', 'inviting needs a profile');
select tests.logout();

update public.app_config set sharing_enabled = false;
select tests.login(tests.u('olivia'));
select throws_ok($$ select public.invite_to_node(tests.n('B0'), 'x@example.test', 'editor') $$,
  'PT403', 'sharing_disabled', 'sharing_enabled off: invite_to_node is refused');
select throws_ok($$ select public.set_link_access(tests.n('B0'), 'link', 'viewer') $$,
  'PT403', 'sharing_disabled', 'and so is turning on link access');
select is((public.set_link_access(tests.n('OB'), 'restricted', 'viewer'))->>'mode', 'restricted',
  'Restricted is always allowed');
select tests.logout();
select tests.login(tests.u('ed_b'));
select is(public.redeem_invites(), 0, 'and redeem_invites redeems nothing');
select is((public.board_access(tests.n('B0')))->>'state', 'paused',
  'existing members see the share as paused');
select tests.logout();
update public.app_config set sharing_enabled = true;

-- Limits.
update public.app_config set share_max_members = 4;  -- B0: ed_b, vw_b, 1 pending
select tests.login(tests.u('olivia'));
select lives_ok($$ select public.invite_to_node(tests.n('B0'), 'fourth@example.test', 'viewer') $$,
  'the fourth person fits');
select throws_ok($$ select public.invite_to_node(tests.n('B0'), 'fifth@example.test', 'viewer') $$,
  'PT409', 'board_full', 'direct members + pending invites at share_max_members: board_full');
select lives_ok($$ select public.invite_to_node(tests.n('B0'), tests.mail('vw_b'), 'viewer') $$,
  'someone already on the node takes no new place');
select tests.logout();
update public.app_config set share_max_members = 30,
       share_max_invites_per_day = (select count(*) from public.node_invites where invited_by = tests.u('olivia'));
select tests.login(tests.u('olivia'));
select throws_ok($$ select public.invite_to_node(tests.n('B0'), 'many@example.test', 'viewer') $$,
  'PT429', 'invite_rate_limited', 'past share_max_invites_per_day in 24 h: invite_rate_limited');
select tests.logout();
update public.app_config set share_max_invites_per_day = 50;

-- ---------------------------------------------------------------------------
-- Roles and board_access
-- ---------------------------------------------------------------------------

select tests.login(tests.u('olivia'));
select is(public.board_access(tests.n('B0')) - 'realtime_tuning' - 'owner',
  jsonb_build_object('role', 'owner', 'state', 'ok', 'title', 'Shared', 'shareRoot', null,
                     'liveEligible', true, 'epoch', 0),
  'board_access: the owner');
select is((public.board_access(tests.n('B0')))->'owner'->>'displayName', 'Olivia',
  'with the owner''s display name');
select tests.logout();

select tests.login(tests.u('ed_b'));
select is((public.board_access(tests.n('B0')))->>'role', 'editor', 'editor on the board itself');
select is((public.board_access(tests.n('B0')))->>'shareRoot', tests.n('B0')::text, 'share root: the board');
select is((public.board_access(tests.n('B0')))->>'state', 'ok', 'state ok');
select is((public.board_access(tests.n('B0')))->'realtime_tuning', '{}'::jsonb, 'realtime_tuning from app_config');
select tests.logout();

select tests.login(tests.u('vw_b'));
select is((public.board_access(tests.n('B0')))->>'role', 'viewer', 'viewer on the board itself');
select tests.logout();

select tests.login(tests.u('ed_f'));
select is(((public.board_access(tests.n('B1')))->>'role') || '/' || ((public.board_access(tests.n('B1')))->>'shareRoot'),
  'editor/' || tests.n('F1'), 'editor through one folder level');
select is(((public.board_access(tests.n('B2')))->>'role') || '/' || ((public.board_access(tests.n('B2')))->>'shareRoot'),
  'editor/' || tests.n('F1'), 'editor through two folder levels');
select tests.logout();

select tests.login(tests.u('vw_f'));
select is((public.board_access(tests.n('B2')))->>'role', 'viewer', 'viewer through two folder levels');
select tests.logout();

select tests.login(tests.u('ed_f2'));
select is((public.board_access(tests.n('B2')))->>'shareRoot', tests.n('F2')::text,
  'share root: the nearest folder with a member row');
select is((public.board_access(tests.n('B1')))->>'state', 'gone', 'nothing beside the shared folder');
select tests.logout();

select tests.login(tests.u('stranger'));
select is(public.board_access(tests.n('B0')),
  jsonb_build_object('role', null, 'state', 'gone', 'title', null, 'owner', null, 'shareRoot', null,
                     'liveEligible', null, 'epoch', null, 'realtime_tuning', null),
  'a non-member: gone, every other key null');
select is(public.board_access(tests.n('B0')), public.board_access(gen_random_uuid()),
  'the same answer as for a board that does not exist');
select tests.logout();

-- A viewer on the folder who is an editor on one board inside it.
insert into public.node_members (node_id, user_id, role, source)
values (tests.n('B1'), tests.u('vw_f'), 'editor', 'email');
select tests.login(tests.u('vw_f'));
select is((public.board_access(tests.n('B1')))->>'role', 'editor',
  'the highest role on the board or a folder above wins');
select tests.logout();
delete from public.node_members where node_id = tests.n('B1') and user_id = tests.u('vw_f');

-- ---------------------------------------------------------------------------
-- library_nodes for members
-- ---------------------------------------------------------------------------

select tests.login(tests.u('ed_f'));
select is((select array_agg(name order by name) from public.library_nodes),
  array['Course', 'Intro', 'Lecture', 'Week 3', 'Week 4'],
  'an editor of F1 sees the shared subtree and nothing above or beside it');
select tests.logout();
select tests.login(tests.u('ed_f2'));
select is((select array_agg(name order by name) from public.library_nodes),
  array['Lecture', 'Week 3'], 'an editor of F2 sees F2 and below only');
select tests.logout();
select tests.login(tests.u('ed_b'));
select is((select array_agg(name order by name) from public.library_nodes),
  array['Shared'], 'a board member sees only the board');
select tests.logout();
select tests.login(tests.u('stranger'));
select is((select count(*) from public.library_nodes), 0::bigint, 'a non-member sees nothing');
select tests.logout();

-- Inserting.
select tests.login(tests.u('ed_f'));
select lives_ok(
  $$ insert into public.library_nodes (id, owner_id, kind, name, parent_id)
     values (tests.n('NEW'), tests.u('olivia'), 'canvas', 'By editor', tests.n('F2')) $$,
  'an editor creates a canvas inside the shared tree');
select throws_ok(
  $$ insert into public.library_nodes (id, owner_id, kind, name, parent_id)
     values (tests.n('NEW2'), tests.u('olivia'), 'canvas', 'Top', null) $$,
  '42501', null, 'but not at the owner''s top level');
select throws_ok(
  $$ insert into public.library_nodes (id, owner_id, kind, name, parent_id)
     values (tests.n('NEW3'), tests.u('olivia'), 'canvas', 'Outside', tests.n('FX')) $$,
  '42501', null, 'nor in a folder outside the tree');
select tests.logout();
select is((select owner_id from public.library_nodes where id = tests.n('NEW')), tests.u('olivia'),
  'the editor''s canvas is owned by the folder''s owner');
select is((select b.owner_id::text || '/' || array_to_string(n.ancestors, ',')
             from public.boards b join public.library_nodes n using (id) where id = tests.n('NEW')),
  tests.u('olivia') || '/' || tests.n('F1') || ',' || tests.n('F2'),
  'with a board row of the owner and its ancestors');

select tests.login(tests.u('vw_f'));
select throws_ok(
  $$ insert into public.library_nodes (id, owner_id, kind, name, parent_id)
     values (tests.n('NEW4'), tests.u('olivia'), 'canvas', 'Viewer', tests.n('F1')) $$,
  'PT403', 'owner_only', 'a viewer cannot create inside the tree');
select tests.logout();

-- Updating.
select tests.login(tests.u('ed_f'));
update public.library_nodes set name = 'Intro (edited)' where id = tests.n('B1');
select tests.logout();
select is((select name from public.library_nodes where id = tests.n('B1')), 'Intro (edited)',
  'an editor renames a board inside the tree');

select tests.login(tests.u('ed_f'));
update public.library_nodes set parent_id = tests.n('F3'), sort_order = 2 where id = tests.n('B1');
select tests.logout();
select is((select ancestors from public.library_nodes where id = tests.n('B1')),
  array[tests.n('F1'), tests.n('F3')], 'and moves it within the tree');

select tests.login(tests.u('ed_f'));
select throws_ok($$ update public.library_nodes set parent_id = null where id = tests.n('B1') $$,
  'PT403', 'owner_only', 'moving out of the tree is refused');
select throws_ok($$ update public.library_nodes set parent_id = tests.n('FX') where id = tests.n('B1') $$,
  'PT403', 'owner_only', 'moving to a folder outside the tree is refused');
select throws_ok($$ update public.library_nodes set name = 'Mine' where id = tests.n('F1') $$,
  'PT403', 'owner_only', 'renaming the share root is refused');
select throws_ok($$ update public.library_nodes set parent_id = tests.n('FX') where id = tests.n('F1') $$,
  'PT403', 'owner_only', 'moving the share root is refused');
select throws_ok($$ update public.library_nodes set deleted = true where id = tests.n('F1') $$,
  'PT403', 'owner_only', 'deleting the share root is refused');
select throws_ok($$ update public.library_nodes set created_at = now() - interval '1 year' where id = tests.n('B1') $$,
  'PT403', 'owner_only', 'other columns are the owner''s');
update public.library_nodes set deleted = true where id = tests.n('NEW');
select tests.logout();
select ok((select deleted and deleted_at is not null from public.library_nodes where id = tests.n('NEW')),
  'an editor soft-deletes inside the tree: into the owner''s Recently deleted');

select tests.login(tests.u('ed_f'));
select is((select deleted from public.library_nodes where id = tests.n('NEW')), true,
  'members get the tombstone of the deleted item');
select is((public.board_access(tests.n('NEW')))->>'state', 'gone',
  'but a board in the owner''s Trash is gone for members');
select throws_ok($$ update public.library_nodes set deleted = false where id = tests.n('NEW') $$,
  'PT403', 'owner_only', 'restoring is the owner''s');
select tests.logout();
select ok((select deleted from public.library_nodes where id = tests.n('NEW')),
  'restoring is not possible for a member');

select tests.login(tests.u('ed_b'));
select throws_ok($$ update public.library_nodes set name = 'Mine' where id = tests.n('B0') $$,
  'PT403', 'owner_only', 'a board''s editor cannot rename the shared board');
select tests.logout();
select tests.login(tests.u('vw_f'));
select throws_ok($$ update public.library_nodes set name = 'X' where id = tests.n('B2') $$,
  'PT403', 'owner_only', 'a viewer cannot rename inside the tree');
select tests.logout();
select tests.login(tests.u('stranger'));
update public.library_nodes set name = 'Hacked' where id = tests.n('B0');
select is((select count(*) from public.library_nodes where name = 'Hacked'), 0::bigint,
  'a non-member changes nothing');
select tests.logout();
select tests.login(tests.u('ed_b'));
delete from public.library_nodes where id = tests.n('B0');
select tests.logout();
select is((select count(*) from public.library_nodes where id = tests.n('B0')), 1::bigint,
  'a member cannot delete a node for good');

-- The canvas limit and usage count against the owner.
select tests.login(tests.u('olivia'));
select is(((public.get_billing_state())->'usage'->>'canvases')::int, 4,
  'usage: the owner''s live canvases (B0, B1, B2, OB); the editor''s NEW is in the owner''s Trash');
update public.library_nodes set deleted = false where id = tests.n('NEW');
select is(((public.get_billing_state())->'usage'->>'canvases')::int, 5,
  'restored by the owner, the editor''s canvas counts toward the owner');
select tests.logout();

-- ---------------------------------------------------------------------------
-- Patches, board_changes, compaction
-- ---------------------------------------------------------------------------

select tests.login(tests.u('ed_b'));
select is(public.append_patch(tests.n('B0'), tests.n('p1'), '\x01'), 1::bigint, 'an editor appends a patch');
select tests.logout();
select is((select author_id from public.board_patches where board_id = tests.n('B0') and seq = 1),
  tests.u('ed_b'), 'the patch records its author');

select tests.login(tests.u('vw_b'));
select throws_ok($$ select public.append_patch(tests.n('B0'), tests.n('p2'), '\x02') $$,
  'PT403', 'board_view_only', 'a viewer''s patch: board_view_only');
select throws_ok($$ select public.compact_board(tests.n('B0'), '\x09', 1) $$,
  'PT403', 'board_view_only', 'a viewer''s compaction: board_view_only');
select is((select count(*) from public.board_changes(tests.n('B0'), 0)), 1::bigint,
  'a viewer reads the board with board_changes');
select tests.logout();

select tests.login(tests.u('stranger'));
select throws_ok($$ select public.append_patch(tests.n('B0'), tests.n('p3'), '\x03') $$,
  'P0002', 'board not found', 'a non-member: board not found');
select throws_ok($$ select public.compact_board(tests.n('B0'), '\x09', 1) $$,
  'P0002', 'board not found', 'a non-member cannot compact');
select is((select count(*) from public.board_changes(tests.n('B0'), 0)), 0::bigint,
  'board_changes returns nothing to a non-member');
select is((select count(*) from public.board_patches), 0::bigint, 'nor does board_patches');
select tests.logout();

select tests.login(tests.u('ed_f'));
select is(public.append_patch(tests.n('B2'), tests.n('p4'), '\x04'), 1::bigint,
  'an editor through two folder levels appends');
select is(public.compact_board(tests.n('B2'), '\x44', 1), true, 'and compacts');
select tests.logout();

-- A downgraded editor's retry is still answered with its seq.
select tests.login(tests.u('olivia'));
select public.set_member_role(tests.n('B0'), tests.u('ed_b'), 'viewer');
select tests.logout();
select tests.login(tests.u('ed_b'));
select is(public.append_patch(tests.n('B0'), tests.n('p1'), '\x01'), 1::bigint,
  'a retry of a stored patch returns its seq whatever the access now');
select throws_ok($$ select public.append_patch(tests.n('B0'), tests.n('p5'), '\x05') $$,
  'PT403', 'board_view_only', 'but a new patch from the downgraded member is refused');
select tests.logout();
select tests.login(tests.u('olivia'));
select public.set_member_role(tests.n('B0'), tests.u('ed_b'), 'editor');
select tests.logout();

-- ---------------------------------------------------------------------------
-- board_files and Storage
-- ---------------------------------------------------------------------------

select tests.login(tests.u('ed_b'));
select lives_ok(
  $$ insert into public.board_files (board_id, hash, owner_id, ext, byte_size)
     values (tests.n('B0'), repeat('a', 64), tests.u('olivia'), 'png', 10) $$,
  'an editor records a file of the shared board, in the owner''s name');
select lives_ok(
  $$ insert into storage.objects (bucket_id, name, owner_id)
     values ('files', tests.u('olivia') || '/' || repeat('a', 64) || '.png', tests.u('ed_b')::text) $$,
  'and uploads it to the owner''s folder');
select throws_ok(
  $$ insert into storage.objects (bucket_id, name, owner_id)
     values ('files', tests.u('stranger') || '/' || repeat('b', 64) || '.png', tests.u('ed_b')::text) $$,
  '42501', null, 'but not to a folder of someone whose boards it cannot edit');
delete from public.board_files where board_id = tests.n('B0');
select tests.logout();
select is((select count(*) from public.board_files where board_id = tests.n('B0')), 1::bigint,
  'only the owner deletes file rows');

select tests.login(tests.u('vw_b'));
select is((select count(*) from public.board_files where board_id = tests.n('B0')), 1::bigint,
  'a viewer reads the board''s file rows');
select is((select count(*) from storage.objects
            where name = tests.u('olivia') || '/' || repeat('a', 64) || '.png'), 1::bigint,
  'and the file in the owner''s folder');
select throws_ok(
  $$ insert into public.board_files (board_id, hash, owner_id, ext, byte_size)
     values (tests.n('B0'), repeat('c', 64), tests.u('olivia'), 'png', 10) $$,
  '42501', null, 'a viewer cannot record files');
select throws_ok(
  $$ insert into storage.objects (bucket_id, name, owner_id)
     values ('files', tests.u('olivia') || '/' || repeat('c', 64) || '.png', tests.u('vw_b')::text) $$,
  '42501', null, 'nor upload to the owner''s folder');
select tests.logout();

select tests.login(tests.u('stranger'));
select is((select count(*) from public.board_files), 0::bigint, 'a non-member sees no file rows');
select is((select count(*) from storage.objects where bucket_id = 'files'), 0::bigint,
  'nor any file');
select tests.logout();

-- ---------------------------------------------------------------------------
-- redeem_invites
-- ---------------------------------------------------------------------------

select tests.login(tests.u('olivia'));
select public.invite_to_node(tests.n('B1'), 'late@example.test', 'editor');
select public.invite_to_node(tests.n('B1'), tests.mail('unverified'), 'editor');
select public.invite_to_node(tests.n('B1'), 'expired@example.test', 'viewer');
insert into r values ('cancel', public.invite_to_node(tests.n('B1'), 'cancelled@example.test', 'viewer'));
select public.cancel_invite(((select v->>'inviteId' from r where k = 'cancel'))::uuid);
select lives_ok($$ select public.cancel_invite(((select v->>'inviteId' from r where k = 'cancel'))::uuid) $$,
  'cancel_invite is idempotent');
select tests.logout();
update public.node_invites set expires_at = now() - interval '1 minute'
 where email_normalised = 'expired@example.test';
select tests.user('late');
select tests.user('expired');
select tests.user('cancelled');

select tests.login(tests.u('late'));
select is(public.redeem_invites(), 1, 'a verified address redeems its invite');
select tests.logout();
select is((select role || '/' || source from public.node_members
            where node_id = tests.n('B1') and user_id = tests.u('late')),
  'editor/email', 'as a member row with the invited role');
select tests.login(tests.u('unverified'));
select is(public.redeem_invites(), 0, 'an unverified address redeems nothing');
select tests.logout();
select tests.login(tests.u('expired'));
select is(public.redeem_invites(), 0, 'an expired invite is not redeemed');
select tests.logout();
select tests.login(tests.u('cancelled'));
select is(public.redeem_invites(), 0, 'a cancelled invite is not redeemed');
select tests.logout();
select tests.login(tests.u('stranger'));
select throws_ok($$ select public.cancel_invite(((select v->>'inviteId' from r where k = 'cancel'))::uuid) $$,
  'P0002', 'not found', 'cancel_invite is owner only');
select tests.logout();

-- ---------------------------------------------------------------------------
-- General access: set_link_access, reset_link, open_node_link
-- ---------------------------------------------------------------------------

select tests.login(tests.u('olivia'));
insert into r values ('get', public.get_sharing(tests.n('B0')));
insert into r values ('link', public.set_link_access(tests.n('B0'), 'link', 'editor'));
select tests.logout();
select is((select v->>'mode' from r where k = 'get'), 'restricted', 'get_sharing: Restricted by default');
select ok((select v->>'key' ~ '^[A-Za-z0-9_-]{22}$' from r where k = 'link'),
  'the link key is 22 base64url characters');
select is((select v->>'key' from r where k = 'get'), (select v->>'key' from r where k = 'link'),
  'turning the link on keeps the key');

select tests.login(tests.u('linker'));
select throws_ok(format($$ select public.open_node_link(%L, 'wrongwrongwrongwrongwr') $$, tests.n('B0')),
  'P0002', 'not found', 'a wrong key: not found');
select throws_ok(format($$ select public.open_node_link(%L, null) $$, tests.n('B0')),
  'P0002', 'not found', 'a missing key: not found');
select throws_ok(format($$ select public.open_node_link(%L, %L) $$, tests.n('OB'), (select v->>'key' from r where k = 'link')),
  'P0002', 'not found', 'another node''s key: not found');
select is((public.open_node_link(tests.n('B0'), (select v->>'key' from r where k = 'link')))->>'role', 'editor',
  'the right key: in, with the link''s role');
select tests.logout();
select is((select source from public.node_members where node_id = tests.n('B0') and user_id = tests.u('linker')),
  'link', 'as a link member');

select tests.login(tests.u('noprof'));
select throws_ok(format($$ select public.open_node_link(%L, %L) $$, tests.n('B0'), (select v->>'key' from r where k = 'link')),
  'PT428', 'profile_required', 'open_node_link needs a profile');
select tests.logout();

update public.app_config set share_max_members = (select public.node_people_count(tests.n('B0')));
select tests.login(tests.u('linker2'));
select throws_ok(format($$ select public.open_node_link(%L, %L) $$, tests.n('B0'), (select v->>'key' from r where k = 'link')),
  'PT409', 'board_full', 'a full node admits nobody new');
select tests.logout();
update public.app_config set share_max_members = 30;

-- Lower the link role: link members downgraded, email members untouched.
select tests.epoch('B0') as e0 \gset
select tests.login(tests.u('olivia'));
select public.set_link_access(tests.n('B0'), 'link', 'viewer');
select tests.logout();
select is((select role from public.node_members where node_id = tests.n('B0') and user_id = tests.u('linker')),
  'viewer', 'lowering the link role downgrades link members');
select is((select role from public.node_members where node_id = tests.n('B0') and user_id = tests.u('ed_b')),
  'editor', 'email members are untouched');
select is(tests.epoch('B0'), (:e0 + 1)::bigint, 'a downgrade rotates the epoch');
select tests.login(tests.u('olivia'));
select public.set_link_access(tests.n('B0'), 'link', 'editor');
select tests.logout();
select is((select role from public.node_members where node_id = tests.n('B0') and user_id = tests.u('linker')),
  'editor', 'raising it upgrades them');
select is(tests.epoch('B0'), (:e0 + 1)::bigint, 'an upgrade rotates nothing');

-- Reset link.
select tests.login(tests.u('olivia'));
insert into r values ('reset', public.reset_link(tests.n('B0')));
select tests.logout();
select isnt((select v->>'key' from r where k = 'reset'), (select v->>'key' from r where k = 'link'),
  'reset_link gives a new key');
select is(tests.epoch('B0'), (:e0 + 1)::bigint, 'reset_link rotates nothing');
select is((select count(*) from public.node_members where node_id = tests.n('B0') and source = 'link'),
  1::bigint, 'people who came in keep access');
select tests.login(tests.u('linker2'));
select throws_ok(format($$ select public.open_node_link(%L, %L) $$, tests.n('B0'), (select v->>'key' from r where k = 'link')),
  'P0002', 'not found', 'the old key admits nobody new');
select tests.logout();

-- Restricted.
select tests.login(tests.u('olivia'));
select public.set_link_access(tests.n('B0'), 'restricted', 'editor');
select tests.logout();
select is((select count(*) from public.node_members where node_id = tests.n('B0') and source = 'link'),
  0::bigint, 'Restricted removes every link member');
select is((select count(*) from public.node_members where node_id = tests.n('B0') and source = 'email'),
  2::bigint, 'and keeps the email members');
select is(tests.epoch('B0'), (:e0 + 2)::bigint, 'and rotates the epoch');
select tests.login(tests.u('linker2'));
select throws_ok(format($$ select public.open_node_link(%L, %L) $$, tests.n('B0'), (select v->>'key' from r where k = 'reset')),
  'P0002', 'not found', 'a Restricted node: not found, even with the current key');
select tests.logout();

-- A folder link; rotations on a folder bump every board beneath once.
select tests.login(tests.u('olivia'));
insert into r values ('flink', public.set_link_access(tests.n('F1'), 'link', 'editor'));
select tests.logout();
select tests.login(tests.u('linker'));
select is((public.open_node_link(tests.n('F1'), (select v->>'key' from r where k = 'flink')))->>'kind', 'folder',
  'a folder link admits to the folder');
select is((public.board_access(tests.n('B2')))->>'role', 'editor', 'and to everything in it');
select tests.logout();
create temp table e as select id, channel_epoch from public.boards;
select tests.login(tests.u('olivia'));
select public.set_link_access(tests.n('F1'), 'link', 'viewer');
select tests.logout();
select is((select array_agg(b.channel_epoch - e.channel_epoch order by b.id)
             from public.boards b join e using (id)
            where b.id in (tests.n('B1'), tests.n('B2'), tests.n('NEW'))),
  array[1, 1, 1]::bigint[], 'a folder downgrade rotates every board beneath it exactly once');
select is((select count(*) from public.boards b join e using (id)
            where b.channel_epoch <> e.channel_epoch
              and b.id not in (tests.n('B1'), tests.n('B2'), tests.n('NEW'))),
  0::bigint, 'and no board outside it');
select tests.login(tests.u('olivia'));
select public.set_link_access(tests.n('F1'), 'restricted', 'viewer');
select tests.logout();

select tests.login(tests.u('ed_b'));
select throws_ok($$ select public.set_link_access(tests.n('B0'), 'link', 'editor') $$,
  'P0002', 'not found', 'set_link_access is owner only');
select throws_ok($$ select public.reset_link(tests.n('B0')) $$, 'P0002', 'not found', 'reset_link is owner only');
select throws_ok($$ select public.get_sharing(tests.n('B0')) $$, 'P0002', 'not found', 'get_sharing is owner only');
select is((select count(*) from public.node_link_access), 0::bigint, 'members cannot read link keys');
select is((select count(*) from public.node_invites), 0::bigint, 'nor invites');
select tests.logout();

-- ---------------------------------------------------------------------------
-- node_people, mark_node_opened, shared_with_me, suggestions, counts
-- ---------------------------------------------------------------------------

select tests.login(tests.u('olivia'));
select is((select array_agg(coalesce(email, '-') || ':' || role || ':' || status || ':' || coalesce(via::text, 'here')
                            order by ord)
             from (select row_number() over () ord, * from public.node_people(tests.n('B2'))) p),
  array[tests.mail('olivia') || ':owner:member:here',
        tests.mail('ed_f2') || ':editor:invited:' || tests.n('F2'),
        tests.mail('ed_f') || ':editor:invited:' || tests.n('F1'),
        tests.mail('vw_f') || ':viewer:invited:' || tests.n('F1')],
  'node_people for the owner: the owner, then inherited people nearest first, with emails; unopened members show as invited');
select is((select count(*) from public.node_people(tests.n('B0')) where status = 'invited' and user_id is null),
  2::bigint, 'pending invites are listed for the owner');
select ok((select bool_and(display_name is null) from public.node_people(tests.n('B2')) where status = 'invited'),
  'an unopened member shows no display name');
select tests.logout();

select tests.login(tests.u('ed_f'));
select public.mark_node_opened(tests.n('B2'));
select is((select array_agg(coalesce(display_name, '-') || ':' || role || ':' || coalesce(email, 'no email')
                            order by ord)
             from (select row_number() over () ord, * from public.node_people(tests.n('B2'))) p),
  array['Olivia:owner:no email', 'Ed F:editor:no email'],
  'node_people for a member: no emails, no invites, no unopened members');
select tests.logout();
select ok((select opened_at is not null and last_opened_at is not null from public.node_members
            where node_id = tests.n('F1') and user_id = tests.u('ed_f')),
  'mark_node_opened records the open on the member row above');
select tests.login(tests.u('olivia'));
select is((select status || ':' || display_name from public.node_people(tests.n('B2')) where user_id = tests.u('ed_f')),
  'member:Ed F', 'after the first open the owner sees the display name');
select tests.logout();

select tests.login(tests.u('stranger'));
select is((select count(*) from public.node_people(tests.n('B2'))), 0::bigint,
  'node_people: nothing for someone who cannot read the node');
select tests.logout();

-- Nested shares collapse.
insert into public.node_members (node_id, user_id, role, source)
values (tests.n('B2'), tests.u('ed_f'), 'editor', 'email');
select tests.login(tests.u('ed_f'));
select is((select array_agg(node_id::text || ':' || kind || ':' || role || ':' || state)
             from public.shared_with_me()),
  array[tests.n('F1') || ':folder:editor:ok'],
  'shared_with_me: a share nested in an already shared folder is not a separate entry');
select tests.logout();
select tests.login(tests.u('ed_f2'));
select is((select array_agg(title || ':' || owner_name) from public.shared_with_me()),
  array['Week 3:Olivia'], 'shared_with_me gives the title and the owner''s name');
select tests.logout();
select tests.login(tests.u('ed_b'));
select is((select array_agg(node_id) from public.shared_with_me()), array[tests.n('B0')],
  'a board share is its own root');
select tests.logout();

select tests.login(tests.u('olivia'));
select is((select array_agg(email || ':' || coalesce(display_name, '-') order by email)
             from public.share_suggestions(' ED')),
  array[tests.mail('ed_b') || ':-', tests.mail('ed_f') || ':Ed F', tests.mail('ed_f2') || ':-'],
  'share_suggestions: people on the owner''s nodes; names only once they opened');
select is((select count(*) from public.share_suggestions('')), 0::bigint, 'an empty prefix suggests nothing');
select is((select count(*) from public.share_suggestions('nobody')), 1::bigint, 'pending invitees are suggested');
select is((select people from public.owned_share_counts() where node_id = tests.n('B0')), 4,
  'owned_share_counts: direct members plus pending invites');
select tests.logout();
select tests.login(tests.u('stranger'));
select is((select count(*) from public.share_suggestions('ed')), 0::bigint,
  'suggestions come only from one''s own nodes');
select tests.logout();

-- ---------------------------------------------------------------------------
-- Moving out of a shared folder (owner) rotates the moved boards
-- ---------------------------------------------------------------------------

drop table e;
create temp table e as select id, channel_epoch from public.boards;
select tests.login(tests.u('olivia'));
update public.library_nodes set parent_id = null where id = tests.n('F2');
select tests.logout();
select is((select array_agg(b.channel_epoch - e.channel_epoch order by b.id)
             from public.boards b join e using (id) where b.id in (tests.n('B2'), tests.n('NEW'))),
  array[1, 1]::bigint[], 'moving a folder out of a shared folder rotates each board in it once');
select is((select b.channel_epoch - e.channel_epoch from public.boards b join e using (id) where b.id = tests.n('B1')),
  0::bigint, 'boards left in the shared folder are not rotated');
select tests.login(tests.u('vw_f'));
select is((public.board_access(tests.n('B2')))->>'state', 'gone', 'the folder''s people lose access to it at once');
select tests.logout();
drop table e;
create temp table e as select id, channel_epoch from public.boards;
select tests.login(tests.u('olivia'));
update public.library_nodes set parent_id = tests.n('F1') where id = tests.n('F2');
select tests.logout();
select is((select b.channel_epoch - e.channel_epoch from public.boards b join e using (id) where b.id = tests.n('B2')),
  0::bigint, 'moving into a shared folder rotates nothing');

-- ---------------------------------------------------------------------------
-- Realtime channel policies
-- ---------------------------------------------------------------------------

select is((select count(*) from public.board_topic(format('board:%s:7', tests.n('B0')))), 1::bigint,
  'board_topic parses a canonical topic');
select is((select count(*) from public.board_topic(format('board:%s:7', upper(tests.n('B0')::text)))), 0::bigint,
  'an upper-case uuid is not a board topic');
select is((select count(*) from public.board_topic(format('board:%s', tests.n('B0'))))
        + (select count(*) from public.board_topic(format('board:%s:x', tests.n('B0'))))
        + (select count(*) from public.board_topic(format('board:%s:07', tests.n('B0'))))
        + (select count(*) from public.board_topic(format('board:%s:7:audience', tests.n('B0')))),
  0::bigint, 'missing, non-decimal or zero-padded epochs and extra parts are not board topics');

select tests.rt('olivia',   tests.topic('B0'), 'broadcast', 'write', true,  'owner may broadcast');
select tests.rt('ed_b',     tests.topic('B0'), 'broadcast', 'write', true,  'editor may broadcast');
select tests.rt('ed_b',     tests.topic('B0'), 'broadcast', 'read',  true,  'editor receives');
select tests.rt('vw_b',     tests.topic('B0'), 'broadcast', 'write', false, 'viewer may not broadcast');
select tests.rt('vw_b',     tests.topic('B0'), 'presence',  'write', true,  'viewer may track presence');
select tests.rt('vw_b',     tests.topic('B0'), 'broadcast', 'read',  true,  'viewer receives broadcasts');
select tests.rt('vw_b',     tests.topic('B0'), 'presence',  'read',  true,  'viewer receives presence');
select tests.rt('ed_f',     tests.topic('B2'), 'broadcast', 'write', true,  'editor through two folder levels may broadcast');
select tests.rt('vw_f',     tests.topic('B2'), 'broadcast', 'write', false, 'viewer through a folder may not broadcast');
select tests.rt('stranger', tests.topic('B0'), 'presence',  'write', false, 'a non-member may not join (presence)');
select tests.rt('stranger', tests.topic('B0'), 'broadcast', 'read',  false, 'a non-member receives nothing');
select tests.rt('ed_b', format('board:%s:%s', tests.n('B0'), tests.epoch('B0') - 1), 'broadcast', 'write', false,
  'a stale epoch: no broadcast');
select tests.rt('ed_b', format('board:%s:%s', tests.n('B0'), tests.epoch('B0') - 1), 'presence', 'read', false,
  'a stale epoch: no join');
select tests.rt('ed_b', 'board:' || tests.n('B0'), 'presence', 'read', false, 'a malformed topic: no join');

-- ---------------------------------------------------------------------------
-- Removing, leaving, member roles
-- ---------------------------------------------------------------------------

select tests.epoch('B0') as e1 \gset
select tests.login(tests.u('olivia'));
select public.set_member_role(tests.n('B0'), tests.u('vw_b'), 'editor');
select tests.logout();
select is(tests.epoch('B0'), (:e1)::bigint, 'viewer -> editor rotates nothing');
select tests.login(tests.u('olivia'));
select public.set_member_role(tests.n('B0'), tests.u('vw_b'), 'viewer');
select throws_ok($$ select public.set_member_role(tests.n('B0'), tests.u('vw_b'), 'admin') $$,
  '22023', null, 'set_member_role: a bad role');
select tests.logout();
select is(tests.epoch('B0'), (:e1 + 1)::bigint, 'editor -> viewer rotates the epoch');
select tests.login(tests.u('ed_b'));
select throws_ok($$ select public.set_member_role(tests.n('B0'), tests.u('vw_b'), 'editor') $$,
  'P0002', 'not found', 'set_member_role is owner only');
select throws_ok($$ select public.remove_member(tests.n('B0'), tests.u('vw_b')) $$,
  'P0002', 'not found', 'remove_member is owner only');
select tests.logout();

select tests.login(tests.u('olivia'));
select public.remove_member(tests.n('B0'), tests.u('ed_b'));
select lives_ok($$ select public.remove_member(tests.n('B0'), tests.u('ed_b')) $$, 'remove_member is idempotent');
select tests.logout();
select is(tests.epoch('B0'), (:e1 + 2)::bigint, 'removing a member rotates the epoch once');
create function tests.rotate_sent(p_topic text, p_epoch bigint) returns boolean
language plpgsql as $$
declare
  v boolean;
begin
  execute 'select exists (select 1 from realtime.messages
                           where event = ''rotate'' and topic = $1 and payload->>''epoch'' = $2)'
    into v using p_topic, p_epoch::text;
  return v;
end;
$$;
select case when to_regclass('realtime.messages') is null
            then skip('Realtime is not running here: rotate is sent on the old topic', 1)
            else ok(tests.rotate_sent(format('board:%s:%s', tests.n('B0'), :e1 + 1), :e1 + 2),
                    'rotate is sent on the old topic with the new epoch') end;
select tests.login(tests.u('ed_b'));
select is((public.board_access(tests.n('B0')))->>'state', 'gone', 'a removed member: gone');
select throws_ok($$ select public.append_patch(tests.n('B0'), tests.n('p6'), '\x06') $$,
  'P0002', 'board not found', 'a removed member''s patch: board not found');
select is((select count(*) from public.board_changes(tests.n('B0'), 0)), 0::bigint,
  'a removed member reads nothing');
select tests.logout();
select tests.rt('ed_b', tests.topic('B0'), 'presence', 'read', false, 'a removed member cannot join the new topic');

select tests.login(tests.u('vw_b'));
select public.leave_node(tests.n('B0'));
select lives_ok($$ select public.leave_node(tests.n('B0')) $$, 'leave_node is idempotent');
select is((public.board_access(tests.n('B0')))->>'state', 'gone', 'after leaving: gone');
select tests.logout();
select is(tests.epoch('B0'), (:e1 + 2)::bigint, 'leaving rotates nothing');

select throws_ok(
  $$ insert into public.node_members (node_id, user_id, role, source)
     values (tests.n('B0'), tests.u('olivia'), 'editor', 'email') $$,
  '23514', null, 'the owner cannot be made a member');
select tests.login(tests.u('stranger'));
select throws_ok(
  $$ insert into public.node_members (node_id, user_id, role, source)
     values (tests.n('B0'), tests.u('stranger'), 'editor', 'email') $$,
  '42501', null, 'nobody writes node_members directly');
select tests.logout();

-- ---------------------------------------------------------------------------
-- A node in the owner's Trash
-- ---------------------------------------------------------------------------

select tests.login(tests.u('olivia'));
update public.library_nodes set deleted = true where id = tests.n('F2');
update public.library_nodes set deleted = true where id = tests.n('B2');
select tests.logout();
select tests.login(tests.u('ed_f2'));
select is((public.board_access(tests.n('B2')))->>'state', 'gone', 'a member of a trashed node: gone');
select is((select count(*) from public.library_nodes), 0::bigint, 'and the trashed tree is invisible');
select is((select count(*) from public.shared_with_me()), 0::bigint, 'and not on Shared with me');
select throws_ok($$ select public.append_patch(tests.n('B2'), tests.n('p7'), '\x07') $$,
  'P0002', 'board not found', 'and cannot write');
select tests.logout();
select tests.rt('ed_f2', tests.topic('B2'), 'presence', 'read', false, 'nor join its channel');
select tests.login(tests.u('olivia'));
update public.library_nodes set deleted = false where id in (tests.n('F2'), tests.n('B2'));
select tests.logout();
select tests.login(tests.u('ed_f2'));
select is((public.board_access(tests.n('B2')))->>'role', 'editor', 'restoring gives access back');
select tests.logout();

-- ---------------------------------------------------------------------------
-- The owner's Plus ends: sharing paused (§3.2)
-- ---------------------------------------------------------------------------

-- Billing on without a canvas limit: Olivia is not entitled, nothing frozen.
update public.app_config set billing_enabled = true, free_max_canvases = null;
select tests.user('pending_p');
delete from public.node_members where user_id = tests.u('pending_p');
insert into public.node_invites (node_id, email_normalised, role, invited_by)
values (tests.n('B1'), tests.mail('pending_p'), 'viewer', tests.u('olivia'));

select tests.login(tests.u('ed_f'));
select is((public.board_access(tests.n('B1')))->>'state', 'paused', 'paused: board_access says so');
select throws_ok($$ select public.append_patch(tests.n('B1'), tests.n('p8'), '\x08') $$,
  'PT403', 'sharing_paused', 'paused: an editor''s patch is refused');
select throws_ok($$ select public.compact_board(tests.n('B1'), '\x08', 0) $$,
  'PT403', 'sharing_paused', 'paused: an editor''s compaction is refused');
select throws_ok($$ update public.library_nodes set name = 'Paused' where id = tests.n('B1') $$,
  'PT403', 'sharing_paused', 'paused: library changes in the tree are refused');
select throws_ok(
  $$ insert into public.library_nodes (id, owner_id, kind, name, parent_id)
     values (tests.n('NEW5'), tests.u('olivia'), 'canvas', 'Paused', tests.n('F1')) $$,
  'PT403', 'sharing_paused', 'paused: creating in the tree is refused');
select is((select count(*) from public.board_changes(tests.n('B2'), 0)), 1::bigint,
  'paused: reading still works');
select is((select state from public.shared_with_me()), 'paused', 'paused: Shared with me says so');
select tests.logout();
select tests.rt('ed_f', tests.topic('B1'), 'broadcast', 'write', false, 'paused: an editor may not broadcast');
select tests.rt('ed_f', tests.topic('B1'), 'presence',  'write', true,  'paused: but stays in presence');

select tests.login(tests.u('pending_p'));
select is(public.redeem_invites(), 0, 'paused: invites wait');
select tests.logout();
update public.node_link_access set mode = 'link' where node_id = tests.n('F1');
select link_key as fkey from public.node_link_access where node_id = tests.n('F1') \gset
select tests.login(tests.u('linker2'));
select throws_ok(format($$ select public.open_node_link(%L, %L) $$, tests.n('F1'), :'fkey'),
  'PT403', 'sharing_paused', 'paused: links admit nobody new');
select tests.logout();
select tests.login(tests.u('olivia'));
select throws_ok($$ select public.invite_to_node(tests.n('B1'), 'p2@example.test', 'viewer') $$,
  'PT402', 'plan_required_sharing', 'paused: the owner cannot invite');
select throws_ok($$ select public.set_link_access(tests.n('B1'), 'link', 'viewer') $$,
  'PT402', 'plan_required_sharing', 'paused: nor turn on link access');
select lives_ok($$ select public.set_link_access(tests.n('F1'), 'restricted', 'viewer') $$,
  'paused: Restricted works');
select lives_ok($$ select public.reset_link(tests.n('F1')) $$, 'paused: Reset link works');
select lives_ok($$ select public.set_member_role(tests.n('F1'), tests.u('vw_f'), 'viewer') $$,
  'paused: role changes work');
select is(public.append_patch(tests.n('B1'), tests.n('p9'), '\x09'), 1::bigint,
  'paused: the owner still edits (billing lapse rule only)');
select tests.logout();

-- Plus again: everything resumes.
insert into public.subscriptions (source, external_id, user_id, product_id, status, current_period_end)
values ('manual', 'collab-test', tests.u('olivia'), 'plus', 'active', now() + interval '30 days');
select tests.login(tests.u('ed_f'));
select is((public.board_access(tests.n('B1')))->>'state', 'ok', 'subscribing again resumes sharing');
select is(public.append_patch(tests.n('B1'), tests.n('p10'), '\x0a'), 2::bigint, 'and editing');
select tests.logout();
select tests.login(tests.u('pending_p'));
select is(public.redeem_invites(), 1, 'and pending invites are redeemed');
select tests.logout();
delete from public.subscriptions where external_id = 'collab-test';

-- A guest's own plan never matters: ed_f is not entitled either, and was
-- editing above. The owner of a plan-locked board:
update public.app_config set free_max_canvases = 1;
select tests.login(tests.u('olivia'));
select is((select count(*) from public.boards where read_only and owner_id = tests.u('olivia')), 0::bigint,
  'nothing frozen before the next write');
select tests.logout();
select tests.login(tests.u('ed_f'));
select throws_ok($$ select public.append_patch(tests.n('B2'), tests.n('p11'), '\x0b') $$,
  'PT403', 'board_read_only', 'a member''s write applies the OWNER''s lock first: board_read_only');
select tests.logout();
select tests.login(tests.u('olivia'));
select is((public.board_access(tests.n('B2')))->>'state', 'read_only', 'board_access: read_only for the owner');
select throws_ok($$ select public.append_patch(tests.n('B2'), tests.n('p12'), '\x0c') $$,
  'PT403', 'board_read_only', 'the owner''s frozen board refuses the owner too');
select tests.logout();
select tests.rt('olivia', tests.topic('B2'), 'broadcast', 'write', false,
  'the owner of a read-only board may not broadcast');
select tests.rt('olivia', tests.topic('B2'), 'presence', 'write', true, 'but may track presence');
select tests.login(tests.u('ed_f'));
select ok(((public.get_billing_state())->'usage'->>'canvases')::int = 0
          and ((public.get_billing_state())->'read_only_canvases') = '[]'::jsonb,
  'shared items never count toward or freeze the guest');
select tests.logout();

-- Billing off: nothing is paused.
update public.app_config set billing_enabled = false;
select tests.login(tests.u('ed_f'));
select is((public.board_access(tests.n('B2')))->>'state', 'ok', 'billing off: sharing is active');
select tests.logout();

-- ---------------------------------------------------------------------------
-- Account deletion
-- ---------------------------------------------------------------------------

delete from auth.users where id = tests.u('ed_b');
select is((select count(*) from public.board_patches where board_id = tests.n('B0') and seq = 1), 1::bigint,
  'a member''s account deletion keeps their strokes on the owner''s board');
select ok((select author_id is null from public.board_patches where board_id = tests.n('B0') and seq = 1),
  'and drops their name from them');
delete from auth.users where id = tests.u('ed_f');
select is((select count(*) from public.node_members where user_id = tests.u('ed_f')), 0::bigint,
  'their member rows go');

select * from finish();
rollback;
