-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Reporting and blocking (spec/collaboration.md §13; migration
-- 20261205090000_report_block.sql). Run with `pnpm db:test` against the
-- local stack.
--
-- Olivia owns board B (Eddie edits, Vera views) and board P (not shared).
-- Bob owns board X, shared with Eddie, with a link. Sam is a stranger.

begin;

create extension if not exists pgtap with schema extensions;

select plan(39);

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
  $$ select md5('rb-user:' || p_name)::uuid $$;
create function tests.n(p_name text) returns uuid language sql immutable as
  $$ select md5('rb-node:' || p_name)::uuid $$;

create function tests.user(p_name text) returns void language plpgsql as $$
begin
  insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at)
  values (tests.u(p_name), '00000000-0000-0000-0000-000000000000', 'authenticated',
          'authenticated', p_name || '@example.test', now());
  insert into public.profiles (user_id, display_name, colour)
  values (tests.u(p_name), initcap(p_name), 2);
end;
$$;

update public.app_config
   set billing_enabled = false, free_max_canvases = 3, free_max_bytes = null,
       sharing_enabled = true, share_max_members = 30, share_max_invites_per_day = 50;

select tests.user('olivia');
select tests.user('eddie');
select tests.user('vera');
select tests.user('bob');
select tests.user('sam');

select tests.login(tests.u('olivia'));
insert into public.library_nodes (id, kind, name) values
  (tests.n('B'), 'canvas', 'Lecture'),
  (tests.n('P'), 'canvas', 'Private');
select tests.logout();
select tests.login(tests.u('bob'));
insert into public.library_nodes (id, kind, name) values (tests.n('X'), 'canvas', 'Bob''s');
select tests.logout();
insert into public.node_members (node_id, user_id, role, source) values
  (tests.n('B'), tests.u('eddie'), 'editor', 'email'),
  (tests.n('B'), tests.u('vera'), 'viewer', 'email'),
  (tests.n('X'), tests.u('eddie'), 'editor', 'email');
insert into public.node_link_access (node_id, mode, role, link_key)
values (tests.n('X'), 'link', 'viewer', 'bobs-link-key-000000000');

-- ---------------------------------------------------------------------------
-- Schema
-- ---------------------------------------------------------------------------

select is(
  (select count(*) from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('abuse_reports_rate_limit', 'has_blocked', 'block_user', 'unblock_user', 'blocked_users')
      and exists (select 1 from unnest(p.proconfig) c where c = 'search_path=""')),
  5::bigint, 'the new functions pin an empty search_path');
select ok((select relrowsecurity from pg_class where oid = 'public.abuse_reports'::regclass),
  'row-level security is on for abuse_reports');
select ok((select relrowsecurity from pg_class where oid = 'public.user_blocks'::regclass),
  'row-level security is on for user_blocks');
select is((select count(*) from information_schema.role_table_grants
            where table_schema = 'public' and table_name = 'abuse_reports'
              and grantee in ('anon', 'authenticated')), 0::bigint,
  'clients have no table-wide grant on abuse_reports (column inserts only)');

-- ---------------------------------------------------------------------------
-- Reports (§13.1)
-- ---------------------------------------------------------------------------

select tests.login(tests.u('vera'));
select lives_ok($$ insert into public.abuse_reports (board_id, reason) values (tests.n('B'), 'spam') $$,
  'a viewer reports a board shared with her');
select lives_ok($$ insert into public.abuse_reports (board_id, item_id, reported_user_id, reason, details)
                   values (tests.n('B'), 'c1', tests.u('eddie'), 'harassment', 'mean comment') $$,
  'a viewer reports a comment and its author');
select throws_ok($$ insert into public.abuse_reports (board_id, reason) values (tests.n('P'), 'spam') $$,
  '42501', null, 'a board she cannot read cannot be reported');
select throws_ok($$ insert into public.abuse_reports (board_id, reason) values (null, 'spam') $$,
  '42501', null, 'a report needs a board');
select throws_ok($$ insert into public.abuse_reports (board_id, reported_user_id, reason) values (tests.n('B'), tests.u('vera'), 'spam') $$,
  '42501', null, 'nobody reports themself');
select throws_ok($$ insert into public.abuse_reports (board_id, reason) values (tests.n('B'), 'rude') $$,
  '23514', null, 'an unknown reason is refused');
select throws_ok($$ insert into public.abuse_reports (board_id, reason, details) values (tests.n('B'), 'other', repeat('x', 1001)) $$,
  '23514', null, 'details over 1000 characters are refused');
select throws_ok($$ insert into public.abuse_reports (board_id, reason, reporter_id) values (tests.n('B'), 'spam', tests.u('eddie')) $$,
  '42501', null, 'the reporter cannot be set by the client');
select throws_ok($$ insert into public.abuse_reports (board_id, reason, status) values (tests.n('B'), 'spam', 'dismissed') $$,
  '42501', null, 'the status cannot be set by the client');
select throws_ok($$ select count(*) from public.abuse_reports $$, '42501', null, 'reports cannot be read back');
select throws_ok($$ update public.abuse_reports set reason = 'other' $$, '42501', null, '… nor changed');
select throws_ok($$ delete from public.abuse_reports $$, '42501', null, '… nor deleted');
select tests.logout();

select is((select count(*) from public.abuse_reports where reporter_id = tests.u('vera') and status = 'open'),
  2::bigint, 'the two reports are stored, open, under the reporter');

select tests.login(tests.u('sam'));
select throws_ok($$ insert into public.abuse_reports (board_id, reason) values (tests.n('B'), 'spam') $$,
  '42501', null, 'a stranger cannot report a board');
select tests.logout();

-- The rate limit: 20 in 24 hours.
select tests.login(tests.u('eddie'));
do $$ begin
  for i in 1..20 loop
    insert into public.abuse_reports (board_id, reason) values (md5('rb-node:B')::uuid, 'spam');
  end loop;
end $$;
select throws_ok($$ insert into public.abuse_reports (board_id, reason) values (tests.n('B'), 'spam') $$,
  'PT429', 'report_rate_limited', 'the 21st report in 24 hours is refused');
select tests.logout();
update public.abuse_reports set created_at = now() - interval '25 hours' where reporter_id = tests.u('eddie');
select tests.login(tests.u('eddie'));
select lives_ok($$ insert into public.abuse_reports (board_id, reason) values (tests.n('B'), 'spam') $$,
  'a day later reports are accepted again');
select tests.logout();

-- Retention: 12 months.
update public.abuse_reports set created_at = now() - interval '13 months' where reporter_id = tests.u('eddie');
select public.prune_operational_data();
select is((select count(*) from public.abuse_reports where reporter_id = tests.u('eddie')), 0::bigint,
  'reports older than 12 months are pruned');
select is((select count(*) from public.abuse_reports where reporter_id = tests.u('vera')), 2::bigint,
  '… newer ones are kept');

-- ---------------------------------------------------------------------------
-- Blocking (§13.2)
-- ---------------------------------------------------------------------------

select tests.login(tests.u('eddie'));
select throws_ok($$ select public.block_user(tests.u('eddie')) $$, '22023', null, 'nobody blocks themself');
select throws_ok($$ select public.block_user(gen_random_uuid()) $$, 'P0002', null, 'blocking a missing account is refused');
-- Eddie blocks Bob: he leaves Bob's board X.
select lives_ok($$ select public.block_user(tests.u('bob')) $$, 'Eddie blocks Bob');
select lives_ok($$ select public.block_user(tests.u('bob')) $$, '… twice is fine');
select is((select count(*) from public.node_members where user_id = tests.u('eddie') and node_id = tests.n('X')),
  0::bigint, 'blocking the owner leaves their board');
select is((select count(*) from public.shared_with_me() where node_id = tests.n('X')), 0::bigint,
  'the board is not in Shared with me');
select is((select array_agg(user_id) from public.blocked_users()), array[tests.u('bob')],
  'Blocked users lists Bob');
select is((select display_name from public.blocked_users()), 'Bob', '… with his display name');
select throws_ok(format($$ select public.open_node_link(%L, 'bobs-link-key-000000000') $$, tests.n('X')),
  'P0002', null, 'the link no longer admits him');
select tests.logout();

-- Bob invites Eddie again: the same answer, but no member row.
select tests.login(tests.u('bob'));
select is((public.invite_to_node(tests.n('X'), 'eddie@example.test', 'editor'))->>'status', 'invited',
  'an invite to someone who blocked the inviter gets the usual answer');
select is((select count(*) from public.node_members where node_id = tests.n('X') and user_id = tests.u('eddie')),
  0::bigint, '… and does not make him a member');
select is((select count(*) from public.user_blocks), 0::bigint, 'Bob cannot see who blocked him');
select tests.logout();

select tests.login(tests.u('eddie'));
select is(public.redeem_invites(), 0, 'redeeming skips invites from someone blocked');
select tests.logout();

-- Olivia blocks Eddie: he is removed from her board B.
select tests.login(tests.u('olivia'));
select lives_ok($$ select public.block_user(tests.u('eddie')) $$, 'Olivia blocks Eddie');
select tests.logout();
select is((select count(*) from public.node_members where node_id = tests.n('B') and user_id = tests.u('eddie')),
  0::bigint, 'blocking a member removes them from the blocker''s boards');

-- Unblocking adds nobody back.
select tests.login(tests.u('eddie'));
select lives_ok($$ select public.unblock_user(tests.u('bob')) $$, 'Eddie unblocks Bob');
select is((select count(*) from public.blocked_users()), 0::bigint, 'Blocked users is empty');
select tests.logout();

select * from finish();
rollback;
