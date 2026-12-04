-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- user_preferences (migration 20261203184529_user_preferences.sql): one row
-- per account, only its owner sees or changes it, the colours are checked,
-- and `updated_at` is the server's time. Run with `pnpm db:test`.

begin;

create extension if not exists pgtap with schema extensions;

select plan(20);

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

create function tests.uid(p_name text) returns uuid language sql immutable as
  $$ select md5('prefs-user:' || p_name)::uuid $$;

insert into auth.users (id, instance_id, aud, role, email)
values
  (tests.uid('ann'), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'prefs-ann@example.test'),
  (tests.uid('bob'), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'prefs-bob@example.test');

select ok((select relrowsecurity from pg_class where oid = 'public.user_preferences'::regclass), 'row-level security is on');

-- Signed out: nothing at all.
select tests.login_anon();
select throws_ok($$ select * from public.user_preferences $$, '42501', null, 'anon cannot read user_preferences');
select throws_ok($$ insert into public.user_preferences (user_id, quick_colours) values ('00000000-0000-0000-0000-000000000000', '{"#ffffff"}') $$,
  '42501', null, 'anon cannot write user_preferences');
select tests.logout();

-- Ann writes her row the way the apps do: an upsert without user_id.
select tests.login(tests.uid('ann'));
select lives_ok($$
  insert into public.user_preferences (quick_colours, custom_colours, updated_at)
  values ('{"#ffffff","#333B61","#e4572e"}', '{"#123456"}', '2000-01-01T00:00:00Z')
  on conflict (user_id) do update set quick_colours = excluded.quick_colours, custom_colours = excluded.custom_colours
$$, 'an account inserts its own row (user_id defaults to auth.uid())');
select is((select user_id from public.user_preferences), tests.uid('ann'), 'the row is Ann''s');
select ok((select updated_at > '2001-01-01' from public.user_preferences), 'updated_at is the server''s time, not the client''s');
select lives_ok($$
  insert into public.user_preferences (quick_colours, custom_colours)
  values ('{"#e4572e","#ffffff"}', '{}')
  on conflict (user_id) do update set quick_colours = excluded.quick_colours, custom_colours = excluded.custom_colours
$$, 'a second upsert replaces the row');
select is((select quick_colours from public.user_preferences), '{"#e4572e","#ffffff"}'::text[], 'the last write wins');
select is((select count(*)::int from public.user_preferences), 1, 'still one row per account');

-- The colours are checked.
select throws_ok($$ update public.user_preferences set quick_colours = '{}' $$, '23514', null, 'at least one quick colour');
select throws_ok($$ update public.user_preferences set quick_colours = array_fill('#ffffff'::text, array[9]) $$, '23514', null,
  'at most eight quick colours');
select lives_ok($$ update public.user_preferences set quick_colours = array_fill('#ffffff'::text, array[8]) $$, 'eight quick colours are fine');
select throws_ok($$ update public.user_preferences set quick_colours = '{"red"}' $$, '23514', null, 'a quick colour is "#rrggbb"');
select throws_ok($$ update public.user_preferences set quick_colours = '{"#ffffff",null}' $$, '23514', null, 'no null colours');
select throws_ok($$ update public.user_preferences set custom_colours = array_fill('#123456'::text, array[17]) $$, '23514', null,
  'at most sixteen custom colours');
select throws_ok($$ update public.user_preferences set custom_colours = '{"#12345g"}' $$, '23514', null, 'a custom colour is "#rrggbb"');
select tests.logout();

-- Bob sees nothing of Ann's and cannot write a row for her.
select tests.login(tests.uid('bob'));
select is((select count(*)::int from public.user_preferences), 0, 'Bob does not see Ann''s row');
select throws_ok($$ insert into public.user_preferences (user_id, quick_colours) values (tests.uid('ann'), '{"#000000"}') $$,
  '42501', null, 'Bob cannot write a row for Ann');
update public.user_preferences set quick_colours = '{"#000000"}';
select tests.logout();
select is((select quick_colours from public.user_preferences where user_id = tests.uid('ann')),
  array_fill('#ffffff'::text, array[8]), 'Bob''s update did not reach Ann''s row');

-- Deleting the account deletes the row.
delete from auth.users where id = tests.uid('ann');
select is((select count(*)::int from public.user_preferences where user_id = tests.uid('ann')), 0, 'the row goes with the account');

select * from finish();
rollback;
