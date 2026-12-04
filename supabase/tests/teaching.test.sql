-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Collaborative boards, phase 4 (spec/collaboration.md §7.5, §7.6.2;
-- migration 20261204140000_teaching_audience.sql): the audience topic and
-- comment author tokens. Run with `pnpm db:test` against the local stack.
--
-- Olivia owns board B (Eddie edits, Vera views) and board P (not shared).
-- Sam is a stranger. The realtime.messages tests are skipped where Realtime
-- has not created that table.

begin;

create extension if not exists pgtap with schema extensions;

select plan(34);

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
  $$ select md5('teach-user:' || p_name)::uuid $$;
create function tests.n(p_name text) returns uuid language sql immutable as
  $$ select md5('teach-node:' || p_name)::uuid $$;
create function tests.topic(p_node text, p_suffix text default '') returns text language sql stable as
  $$ select format('board:%s:%s%s', tests.n(p_node), (select channel_epoch from public.boards where id = tests.n(p_node)), p_suffix) $$;

create function tests.user(p_name text) returns void language plpgsql as $$
begin
  insert into auth.users (id, instance_id, aud, role, email, email_confirmed_at)
  values (tests.u(p_name), '00000000-0000-0000-0000-000000000000', 'authenticated',
          'authenticated', p_name || '@example.test', now());
  insert into public.profiles (user_id, display_name, colour)
  values (tests.u(p_name), initcap(p_name), 2);
end;
$$;

-- Realtime's own check on a probe row (as in collaboration.test.sql).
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
       sharing_enabled = true, share_max_members = 30;

select tests.user('olivia');
select tests.user('eddie');
select tests.user('vera');
select tests.user('sam');

select tests.login(tests.u('olivia'));
insert into public.library_nodes (id, kind, name) values
  (tests.n('B'), 'canvas', 'Lecture'),
  (tests.n('P'), 'canvas', 'Private');
select tests.logout();
insert into public.node_members (node_id, user_id, role, source) values
  (tests.n('B'), tests.u('eddie'), 'editor', 'email'),
  (tests.n('B'), tests.u('vera'), 'viewer', 'email');

-- ---------------------------------------------------------------------------
-- Schema
-- ---------------------------------------------------------------------------

select is(
  (select count(*) from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('board_audience_topic', 'can_read_audience_topic', 'get_or_create_author_token', 'comment_authors')
      and exists (select 1 from unnest(p.proconfig) c where c = 'search_path=""')),
  4::bigint, 'the new functions pin an empty search_path');
select ok((select relrowsecurity from pg_class where oid = 'public.board_author_tokens'::regclass),
  'row-level security is on for board_author_tokens');

-- ---------------------------------------------------------------------------
-- board_audience_topic (§7.5): the twin of share.parseAudienceTopic
-- ---------------------------------------------------------------------------

select is((select row(board_id, epoch)::text from public.board_audience_topic('board:3f2e8b1c-0d4a-4e5f-9a6b-7c8d9e0f1a2b:7:audience')),
  '(3f2e8b1c-0d4a-4e5f-9a6b-7c8d9e0f1a2b,7)', 'a well-formed audience topic');
select is((select count(*) from public.board_audience_topic('board:3f2e8b1c-0d4a-4e5f-9a6b-7c8d9e0f1a2b:7')),
  0::bigint, 'a main topic is not an audience topic');
select is((select count(*) from public.board_topic('board:3f2e8b1c-0d4a-4e5f-9a6b-7c8d9e0f1a2b:7:audience')),
  0::bigint, 'an audience topic is not a main topic');
select is((select count(*) from public.board_audience_topic('board:3f2e8b1c-0d4a-4e5f-9a6b-7c8d9e0f1a2b:07:audience')),
  0::bigint, 'a leading zero is refused');
select is((select count(*) from public.board_audience_topic('board:3F2E8B1C-0D4A-4E5F-9A6B-7C8D9E0F1A2B:7:audience')),
  0::bigint, 'upper case is refused');
select is((select count(*) from public.board_audience_topic('board:3f2e8b1c-0d4a-4e5f-9a6b-7c8d9e0f1a2b:7:audiences')),
  0::bigint, 'another suffix is refused');

-- ---------------------------------------------------------------------------
-- Audience policies (§7.5)
-- ---------------------------------------------------------------------------

select tests.rt('vera', tests.topic('B', ':audience'), 'broadcast', 'write', true, 'a viewer may broadcast on the audience topic');
select tests.rt('vera', tests.topic('B', ':audience'), 'broadcast', 'read', true, 'a viewer receives on the audience topic');
select tests.rt('vera', tests.topic('B'), 'broadcast', 'write', false, '… but still not on the main topic');
select tests.rt('eddie', tests.topic('B', ':audience'), 'broadcast', 'write', true, 'an editor may broadcast on the audience topic');
select tests.rt('olivia', tests.topic('B', ':audience'), 'broadcast', 'write', true, 'the owner may broadcast on the audience topic');
select tests.rt('sam', tests.topic('B', ':audience'), 'broadcast', 'write', false, 'a stranger may not broadcast on it');
select tests.rt('sam', tests.topic('B', ':audience'), 'broadcast', 'read', false, 'a stranger receives nothing on it');
select tests.rt('vera', tests.topic('B', ':audience'), 'presence', 'write', false, 'no presence on the audience topic');
select tests.rt('vera', format('board:%s:%s:audience', tests.n('B'), 99), 'broadcast', 'write', false, 'an old or wrong epoch is refused');

select public.rotate_board_epochs(tests.n('B'));
select tests.rt('vera', format('board:%s:0:audience', tests.n('B')), 'broadcast', 'write', false, 'after a rotation the old audience topic is closed');
select tests.rt('vera', tests.topic('B', ':audience'), 'broadcast', 'write', true, '… and the new one open');

-- ---------------------------------------------------------------------------
-- Comment author tokens (§7.6.2)
-- ---------------------------------------------------------------------------

select is((select count(*) from information_schema.role_table_grants
            where table_schema = 'public' and table_name = 'board_author_tokens'
              and grantee in ('anon', 'authenticated')), 0::bigint,
  'clients have no grant on board_author_tokens');

select tests.login(tests.u('olivia'));
create temporary table t_tokens (who text, token uuid) on commit drop;
grant all on t_tokens to authenticated;
insert into t_tokens select 'olivia', public.get_or_create_author_token(tests.n('B'));
select ok((select token from t_tokens where who = 'olivia') is not null, 'the owner gets a token');
select is(public.get_or_create_author_token(tests.n('B')), (select token from t_tokens where who = 'olivia'),
  'asking again gives the same token');
select isnt(public.get_or_create_author_token(tests.n('P')), (select token from t_tokens where who = 'olivia'),
  'another board gives another token');
select tests.logout();

select tests.login(tests.u('eddie'));
insert into t_tokens select 'eddie', public.get_or_create_author_token(tests.n('B'));
select ok((select token from t_tokens where who = 'eddie') is not null, 'an editor gets a token');
select tests.logout();

select tests.login(tests.u('vera'));
select throws_ok($$ select public.get_or_create_author_token(tests.n('B')) $$, '42501', null, 'a viewer gets no token');
select is((select count(*) from public.comment_authors(tests.n('B'))), 2::bigint, 'a viewer resolves both authors');
select is((select display_name from public.comment_authors(tests.n('B')) where token = (select token from t_tokens where who = 'eddie')),
  'Eddie', '… by display name');
select throws_ok($$ select count(*) from public.board_author_tokens $$, '42501', null, 'the table itself is not readable');
select tests.logout();

select tests.login(tests.u('sam'));
select throws_ok($$ select public.get_or_create_author_token(tests.n('B')) $$, '42501', null, 'a stranger gets no token');
select is((select count(*) from public.comment_authors(tests.n('B'))), 0::bigint, 'a stranger resolves no author');
select tests.logout();

select tests.login(null);
select throws_ok($$ select public.get_or_create_author_token(tests.n('B')) $$, '42501', null, 'signed out: no token');
select tests.logout();

-- Eddie deletes his account: his token resolves to nobody ("Former member").
delete from auth.users where id = tests.u('eddie');
select tests.login(tests.u('olivia'));
select is((select count(*) from public.comment_authors(tests.n('B')) where token = (select token from t_tokens where who = 'eddie')),
  0::bigint, 'after the account is deleted its token resolves to nothing');
select is((select count(*) from public.comment_authors(tests.n('B'))), 1::bigint, 'the other authors still resolve');
select tests.logout();

-- The board goes: its tokens go with it.
delete from public.library_nodes where id = tests.n('P');
select is((select count(*) from public.board_author_tokens where board_id = tests.n('P')), 0::bigint,
  'deleting a board deletes its tokens');

select * from finish();
rollback;
