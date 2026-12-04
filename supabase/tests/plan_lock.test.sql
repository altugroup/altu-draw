-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Read-only canvases on the free plan
-- (docs/billing-contract.md, migration 20261202000500_plan_lock.sql).
-- Run with `pnpm db:test` against the local stack.
--
-- One account per case. Each starts with five canvases named 1…5, where a
-- higher number was edited later, so the three that stay editable are
-- 3, 4 and 5 and the read-only ones are "1,2".

begin;

create extension if not exists pgtap with schema extensions;

select plan(123);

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

create function tests.login_service() returns void
language sql as $$
  select set_config('role', 'service_role', true),
         set_config('request.jwt.claims', '{"role":"service_role"}', true);
$$;

create function tests.logout() returns void
language sql as $$
  select set_config('role', 'postgres', true),
         set_config('request.jwt.claims', '{}', true);
$$;

create function tests.uid(p_name text) returns uuid language sql immutable as
  $$ select md5('plan-lock-user:' || p_name)::uuid $$;

-- The id of canvas `p_n` of account `p_name`.
create function tests.c(p_name text, p_n integer) returns uuid language sql immutable as
  $$ select md5('plan-lock-canvas:' || p_name || ':' || p_n)::uuid $$;

create function tests.billing(p_on boolean, p_canvases integer) returns void
language sql as $$
  update public.app_config
     set billing_enabled = p_on, free_max_canvases = p_canvases, free_max_bytes = null;
$$;

-- An account with canvases 1…p_n; canvas i was last edited i minutes after
-- ten days ago. Run while billing is off.
create function tests.account(p_name text, p_n integer default 5) returns void
language plpgsql as $$
begin
  insert into auth.users (id, instance_id, aud, role, email)
  values (tests.uid(p_name), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          p_name || '@example.test');
  insert into public.library_nodes (id, owner_id, kind, name, created_at)
  select tests.c(p_name, i), tests.uid(p_name), 'canvas', i::text, now() - interval '20 days'
    from generate_series(1, p_n) i;
  update public.boards b
     set edited_at = now() - interval '10 days' + make_interval(mins => n.name::int)
    from public.library_nodes n
   where n.id = b.id and b.owner_id = tests.uid(p_name);
end;
$$;

-- The account's one subscription row, replaced. With p_quiet the trigger is
-- off: the row changes as if no webhook had told the database anything.
create function tests.sub(p_name text, p_status text, p_end timestamptz, p_quiet boolean default false,
                          p_source text default 'stripe') returns void
language plpgsql as $$
begin
  if p_quiet then
    alter table public.subscriptions disable trigger subscriptions_plan_lock;
  end if;
  delete from public.subscriptions where user_id = tests.uid(p_name);
  if p_status is not null then
    insert into public.subscriptions (source, external_id, user_id, product_id, status, current_period_end)
    values (p_source, 'sub-' || p_name, tests.uid(p_name), 'se.altu.draw.plus.yearly', p_status, p_end);
  end if;
  if p_quiet then
    alter table public.subscriptions enable trigger subscriptions_plan_lock;
  end if;
end;
$$;

-- The names of the account's read-only canvases, e.g. '1,2'; '' for none.
-- The Trash is included.
create function tests.ro(p_name text) returns text
language sql security definer as $$
  select coalesce(string_agg(n.name, ',' order by n.name), '')
    from public.boards b join public.library_nodes n on n.id = b.id
   where b.owner_id = tests.uid(p_name) and b.read_only;
$$;

create function tests.frozen(p_name text) returns boolean
language sql security definer as $$
  select exists (select 1 from public.plan_locks where user_id = tests.uid(p_name));
$$;

-- 'ok' or the error's SQLSTATE and message. A write that succeeds stays.
create function tests.try(p_sql text) returns text
language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return sqlstate || ' ' || sqlerrm;
end;
$$;

-- Append one patch to canvas p_n as the account itself.
create function tests.patch(p_name text, p_n integer) returns text
language plpgsql as $$
declare
  v text;
begin
  perform tests.login(tests.uid(p_name));
  v := tests.try(format('select public.append_patch(%L, gen_random_uuid(), ''\x01'')', tests.c(p_name, p_n)));
  perform tests.logout();
  return v;
end;
$$;

-- get_billing_state as the account: the names of read_only_canvases.
create function tests.state_ro(p_name text) returns text
language plpgsql as $$
declare
  v jsonb;
begin
  perform tests.login(tests.uid(p_name));
  v := public.get_billing_state();
  perform tests.logout();
  return (select coalesce(string_agg(n.name, ',' order by n.name), '')
            from jsonb_array_elements_text(v -> 'read_only_canvases') e
            join public.library_nodes n on n.id = e::uuid);
end;
$$;

select tests.billing(false, 3);

select tests.account(n) from unnest(array[
  'off', 'lapse', 'ties', 'fresh', 'trash', 'resub', 'never', 'lazy1', 'lazy2', 'lazy3',
  'trial', 'grace', 'manual', 'gone', 'nolimit', 'frozenimport']) n;
select tests.account('three', 3);
select tests.account('legacy', 3);

-- Everyone who subscribes in these cases is subscribed before billing goes on.
select tests.sub(n, 'active', now() + interval '20 days')
  from unnest(array['lapse', 'ties', 'fresh', 'trash', 'resub', 'lazy1', 'lazy2', 'lazy3', 'gone',
                    'nolimit', 'frozenimport']) n;
select tests.sub('trial', 'active', now() + interval '7 days');
select tests.sub('grace', 'grace', now() + interval '3 days', false, 'apple');
select tests.sub('manual', 'active', null, false, 'manual');
select tests.sub('off', 'expired', now() - interval '30 days');

-- ---------------------------------------------------------------------------
-- Shape and privileges
-- ---------------------------------------------------------------------------

select is(
  (select count(*) from pg_class c
    where c.relnamespace = 'public'::regnamespace and c.relrowsecurity
      and c.relname in ('plan_locks', 'legacy_imports')),
  2::bigint, 'row-level security is on for plan_locks and legacy_imports');

select is(
  (select array_agg(r.rolname || ':' || p.proname order by r.rolname, p.proname)
     from pg_proc p
     cross join (select unnest(array['anon', 'authenticated', 'service_role']) as rolname) r
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('apply_plan_lock', 'apply_plan_locks', 'legacy_import_open', 'legacy_import_begin',
                        'legacy_import_end', 'subscriptions_plan_lock', 'app_config_plan_lock',
                        'library_nodes_plan_lock')
      and has_function_privilege(r.rolname, p.oid, 'execute')),
  array['authenticated:legacy_import_begin', 'authenticated:legacy_import_end',
        'service_role:app_config_plan_lock', 'service_role:apply_plan_lock', 'service_role:apply_plan_locks',
        'service_role:legacy_import_begin', 'service_role:legacy_import_end', 'service_role:legacy_import_open',
        'service_role:library_nodes_plan_lock', 'service_role:subscriptions_plan_lock'],
  'execute: only the two import calls for signed-in callers; everything else for the service role only');

select is(
  (select bool_and(p.prosecdef and p.proconfig @> array['search_path=""'])
     from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('apply_plan_lock', 'apply_plan_locks', 'legacy_import_open', 'legacy_import_begin',
                        'legacy_import_end', 'subscriptions_plan_lock', 'app_config_plan_lock',
                        'library_nodes_plan_lock', 'append_patch', 'compact_board', 'get_billing_state',
                        'library_nodes_plan_limit')),
  true, 'every function here is security definer with an empty search_path');

select is(
  (select array_agg(privilege_type::text order by privilege_type)
     from information_schema.role_table_grants
    where table_schema = 'public' and table_name in ('boards', 'board_patches') and grantee = 'authenticated'),
  array['SELECT', 'SELECT'], 'clients still have select only on boards and board_patches');

select is(
  (select count(*) from information_schema.role_table_grants
    where table_schema = 'public' and table_name in ('plan_locks', 'legacy_imports')
      and grantee in ('anon', 'authenticated')),
  0::bigint, 'clients have no access to plan_locks and legacy_imports');

-- ---------------------------------------------------------------------------
-- Billing off: nothing is ever read-only
-- ---------------------------------------------------------------------------

select is(tests.state_ro('off'), '', 'billing off, five canvases, an expired subscription: none read-only');
select is(tests.patch('off', 1), 'ok', 'billing off: every canvas takes a patch');
select is(tests.frozen('off'), false, 'billing off: no freeze is recorded');
select is((select count(*) from public.plan_locks), 0::bigint, 'billing off: no account is frozen');

select tests.billing(true, 3);

-- ---------------------------------------------------------------------------
-- A subscription ends (the store says so): the trigger freezes at once
-- ---------------------------------------------------------------------------

select is(tests.frozen('lapse'), false, 'subscribed with five canvases: not frozen');
select is(tests.patch('lapse', 1), 'ok', 'subscribed: every canvas takes a patch');
-- That patch made canvas 1 the most recently edited; put it back.
update public.boards set edited_at = now() - interval '10 days' + interval '1 minute' where id = tests.c('lapse', 1);

update public.subscriptions set status = 'expired', current_period_end = now() - interval '2 hours'
 where user_id = tests.uid('lapse');

select is(tests.frozen('lapse'), true, 'the status change itself freezes the account (no call from a client needed)');
select is(tests.ro('lapse'), '1,2', 'the three most recently edited stay editable; the other two are read-only');
select is(
  (select editable from public.plan_locks where user_id = tests.uid('lapse')),
  array[tests.c('lapse', 5), tests.c('lapse', 4), tests.c('lapse', 3)],
  'plan_locks.editable holds the three, most recent first');
select ok(
  (select lapsed_at between now() - interval '2 hours 1 minute' and now() - interval '1 hour 59 minutes'
     from public.plan_locks where user_id = tests.uid('lapse')),
  'lapsed_at is the end of the period the store reported, not the time of the call');
select is(tests.state_ro('lapse'), '1,2', 'get_billing_state lists the read-only canvases');

select tests.login(tests.uid('lapse'));
select isnt(public.get_billing_state() ->> 'frozen_at', null, 'get_billing_state carries frozen_at');
select is(
  (select array_agg(n.name order by n.name) from public.boards b join public.library_nodes n on n.id = b.id where b.read_only),
  array['1', '2'], 'a client can also read boards.read_only');

-- Writes to a read-only canvas.
select throws_ok(
  format($$ select public.append_patch(%L, gen_random_uuid(), '\x01') $$, tests.c('lapse', 1)),
  'PT403', 'board_read_only', 'append_patch on a read-only canvas: PT403 board_read_only');
select throws_ok(
  format($$ select public.append_patch_b64(%L, gen_random_uuid(), 'AQ==') $$, tests.c('lapse', 1)),
  'PT403', 'board_read_only', 'append_patch_b64 too');
select throws_ok(
  format($$ select public.compact_board(%L, '\x09', 1) $$, tests.c('lapse', 1)),
  'PT403', 'board_read_only', 'compact_board too');
select throws_ok(
  format($$ select public.compact_board_b64(%L, 'CQ==', 1) $$, tests.c('lapse', 1)),
  'PT403', 'board_read_only', 'compact_board_b64 too');
select throws_ok(
  format($$ update public.library_nodes set name = 'New name' where id = %L $$, tests.c('lapse', 2)),
  'PT403', 'board_read_only', 'renaming a read-only canvas: PT403');
select throws_ok(
  format($$ update public.library_nodes set name = 'New name', sort_order = 9 where id = %L $$, tests.c('lapse', 2)),
  'PT403', 'board_read_only', 'a rename hidden in a move is refused too');
select is((select head_seq from public.boards where id = tests.c('lapse', 1)), 1::bigint,
  'nothing was stored on the read-only canvas');

-- A patch that arrived before the freeze is still answered when it is retried.
select tests.logout();
select patch_id as retry from public.board_patches where board_id = tests.c('lapse', 1) \gset
select tests.login(tests.uid('lapse'));
select is(public.append_patch(tests.c('lapse', 1), :'retry', '\x01'), 1::bigint,
  'a retry of a patch stored before the freeze gets its number, not an error');

-- What still works on a read-only canvas.
select is((select count(*) from public.board_changes(tests.c('lapse', 1), 0)), 1::bigint, 'reading a read-only canvas works');
select is((select count(*) from public.board_changes_b64(tests.c('lapse', 1), 0)), 1::bigint, 'and through the base64 call');
select lives_ok(
  format($$ insert into public.library_nodes (id, kind, name) values (%L, 'folder', 'F') $$, tests.c('lapse', 90)),
  'folders are not affected');
select lives_ok(
  format($$ update public.library_nodes set parent_id = %L, sort_order = 7 where id = %L $$, tests.c('lapse', 90), tests.c('lapse', 2)),
  'a read-only canvas can be moved to a folder and reordered');
select lives_ok(
  format($$ select * from public.unused_board_files(%L) $$, tests.c('lapse', 1)),
  'file clean-up of a read-only canvas can be asked for');

-- Direct writes.
select throws_ok(
  format($$ update public.boards set read_only = false where id = %L $$, tests.c('lapse', 1)),
  '42501', null, 'a client cannot clear boards.read_only');
select throws_ok(
  format($$ insert into public.board_patches (board_id, seq, author_id, patch_id, body) values (%L, 2, %L, gen_random_uuid(), '\x01') $$,
         tests.c('lapse', 1), tests.uid('lapse')),
  '42501', null, 'a client cannot insert a patch row directly');
select throws_ok($$ delete from public.plan_locks $$, '42501', null, 'a client cannot delete its freeze');
select throws_ok($$ select * from public.plan_locks $$, '42501', null, 'nor read plan_locks');
select throws_ok(
  format($$ select public.apply_plan_lock(%L) $$, tests.uid('lapse')),
  '42501', null, 'nor call apply_plan_lock');
select throws_ok($$ select public.apply_plan_locks() $$, '42501', null, 'nor apply_plan_locks');

-- The editable ones.
select is(public.append_patch(tests.c('lapse', 3), gen_random_uuid(), '\x01'), 1::bigint, 'an editable canvas takes a patch');
select lives_ok(
  format($$ update public.library_nodes set name = 'Three' where id = %L $$, tests.c('lapse', 3)),
  'an editable canvas can be renamed');
select throws_ok(
  format($$ insert into public.library_nodes (id, kind) values (%L, 'canvas') $$, tests.c('lapse', 6)),
  'PT402', 'plan_limit_canvases', 'a new canvas is still refused with PT402');
select tests.logout();
update public.library_nodes set name = '3' where id = tests.c('lapse', 3);

-- The set does not roll: canvas 3 is now the newest edit and 5 the oldest of
-- the three, and nothing changes however often the rule is applied.
select is(tests.patch('lapse', 4), 'ok', 'editing an editable canvas …');
select tests.login_service();
select is(public.apply_plan_lock(tests.uid('lapse')), true, 'apply_plan_lock again: still frozen (service role may call it)');
select tests.logout();
select is(tests.state_ro('lapse'), '1,2', '… leaves the set as it was: it is frozen, not "the latest three"');
select is(
  (select editable from public.plan_locks where user_id = tests.uid('lapse')),
  array[tests.c('lapse', 5), tests.c('lapse', 4), tests.c('lapse', 3)],
  'plan_locks.editable is unchanged');

-- ---------------------------------------------------------------------------
-- Ties and canvases never drawn on
-- ---------------------------------------------------------------------------

-- All five edited at the same instant: the canvas created later wins, then
-- the higher id.
update public.boards set edited_at = now() - interval '5 days' where owner_id = tests.uid('ties');
update public.library_nodes set created_at = now() - interval '19 days' where id = tests.c('ties', 2);
select tests.sub('ties', 'expired', now() - interval '1 hour');
select is(
  (select editable from public.plan_locks where user_id = tests.uid('ties')),
  (select array[tests.c('ties', 2)] || array_agg(i order by i desc)
     from (select i from unnest(array[tests.c('ties', 1), tests.c('ties', 3), tests.c('ties', 4), tests.c('ties', 5)]) i
            order by i desc limit 2) t),
  'ties: the canvas created later first, then by id, highest first');

-- Canvases 4 and 5 were never drawn on: they rank by when they were made.
update public.boards set edited_at = null where id in (tests.c('fresh', 4), tests.c('fresh', 5));
update public.boards set created_at = now() - interval '12 days' where id = tests.c('fresh', 4);
update public.boards set created_at = now() - interval '1 day'   where id = tests.c('fresh', 5);
select tests.sub('fresh', 'expired', now() - interval '1 hour');
select is(tests.ro('fresh'), '1,4', 'a canvas never drawn on ranks by its creation: the new one stays, the old one does not');

-- ---------------------------------------------------------------------------
-- The Trash
-- ---------------------------------------------------------------------------

select tests.sub('trash', 'expired', now() - interval '1 hour');
select is(tests.ro('trash'), '1,2', 'trash: frozen with 1 and 2 read-only');

select tests.login(tests.uid('trash'));
select lives_ok(
  format($$ update public.library_nodes set deleted = true where id = %L $$, tests.c('trash', 5)),
  'an editable canvas can be moved to the Trash');
select tests.logout();
select is(tests.ro('trash'), '1,2', 'deleting an editable canvas does not make a read-only one editable');
select is(tests.frozen('trash'), true, 'four live canvases: still frozen');
select is(tests.patch('trash', 1), 'PT403 board_read_only', 'and canvas 1 still refuses a patch');

select tests.login(tests.uid('trash'));
select throws_ok(
  format($$ update public.library_nodes set deleted = false where id = %L $$, tests.c('trash', 5)),
  'PT402', 'plan_limit_canvases', 'while frozen nothing can be restored (the account is over the limit)');
select lives_ok(
  format($$ update public.library_nodes set deleted = true where id = %L $$, tests.c('trash', 1)),
  'a read-only canvas can be moved to the Trash');
select tests.logout();

select is(tests.frozen('trash'), false, 'down to three live canvases: the freeze ends in the same statement');
select is(tests.ro('trash'), '', 'every canvas is editable again, the ones in the Trash too');
select is(tests.patch('trash', 2), 'ok', 'canvas 2, read-only a moment ago, takes a patch');
select is(tests.state_ro('trash'), '', 'get_billing_state: none read-only');

select tests.login(tests.uid('trash'));
select throws_ok(
  format($$ update public.library_nodes set deleted = false where id = %L $$, tests.c('trash', 1)),
  'PT402', 'plan_limit_canvases', 'at the limit a restore is refused, so the Trash is no way around the rule');
select lives_ok(
  format($$ update public.library_nodes set deleted = true where id = %L $$, tests.c('trash', 2)),
  'trash another');
select lives_ok(
  format($$ update public.library_nodes set deleted = false where id = %L $$, tests.c('trash', 1)),
  'with room, a canvas that was read-only before can be restored');
select tests.logout();
select is(tests.patch('trash', 1), 'ok', 'and it is editable: an account at the limit is an ordinary free account');
select is(tests.frozen('trash'), false, 'three live canvases: not frozen');

-- An account that never had more than the limit is never frozen.
select is(tests.state_ro('three'), '', 'three canvases, no subscription: none read-only');
select is(tests.frozen('three'), false, 'and no freeze');

-- ---------------------------------------------------------------------------
-- Subscribing again, and the next lapse
-- ---------------------------------------------------------------------------

select tests.sub('resub', 'expired', now() - interval '1 hour');
select is(tests.ro('resub'), '1,2', 'resub: first lapse, 1 and 2 read-only');
select tests.sub('resub', 'active', now() + interval '30 days');
select is(tests.frozen('resub'), false, 'subscribing again ends the freeze at once');
select is(tests.ro('resub'), '', 'and every canvas is editable');
select is(tests.patch('resub', 1), 'ok', 'canvas 1 takes a patch');
select is(tests.patch('resub', 2), 'ok', 'canvas 2 too');
select tests.sub('resub', 'expired', now() - interval '1 minute');
select is(tests.ro('resub'), '3,4', 'the next lapse chooses afresh: 1 and 2 are now among the latest three');

-- ---------------------------------------------------------------------------
-- Over the limit without ever having subscribed
-- ---------------------------------------------------------------------------

select is(tests.frozen('never'), false, 'billing was switched on while the account had five canvases: not frozen yet');
select is(tests.patch('never', 2), 'PT403 board_read_only', 'its first write attempt applies the rule');
select is(tests.state_ro('never'), '1,2', 'the latest three stay editable');
select ok(
  (select lapsed_at = frozen_at or lapsed_at <= clock_timestamp() from public.plan_locks where user_id = tests.uid('never')),
  'with no subscription ever, lapsed_at is the moment it was first seen');

-- ---------------------------------------------------------------------------
-- No webhook at the moment of expiry: applied lazily
-- ---------------------------------------------------------------------------

-- Within the one-day slack nothing happens.
select tests.sub('lazy1', 'active', now() - interval '12 hours', true);
select is(tests.state_ro('lazy1'), '', 'period ended 12 hours ago (inside the slack): nothing read-only');
select is(tests.frozen('lazy1'), false, 'and no freeze');

-- Past the slack, with nobody having told the database: get_billing_state.
select tests.sub('lazy1', 'active', now() - interval '3 days', true);
select is(tests.frozen('lazy1'), false, 'period ended three days ago, no event arrived: not frozen yet');
select is(tests.state_ro('lazy1'), '1,2', 'the first get_billing_state applies the freeze');
select ok(
  (select lapsed_at between now() - interval '2 days 1 minute' and now() - interval '1 day 23 hours 59 minutes'
     from public.plan_locks where user_id = tests.uid('lazy1')),
  'lapsed_at is the period end plus the one-day slack, not the time of the call');

-- The first write attempt.
select tests.sub('lazy2', 'active', now() - interval '3 days', true);
select is(tests.patch('lazy2', 1), 'PT403 board_read_only',
  'the first write after expiry is refused: the freeze is applied before the patch is looked at');
select is(tests.frozen('lazy2'), false, 'a refused request leaves nothing behind (its transaction is rolled back) …');
select is(tests.patch('lazy2', 2), 'PT403 board_read_only', '… and the next attempt is refused the same way');
select is(tests.patch('lazy2', 5), 'ok', 'an editable canvas takes its patch');
select is(tests.ro('lazy2'), '1,2', 'and that write recorded the freeze, chosen by the edits made before Plus ended');
select is(tests.patch('lazy2', 1), 'PT403 board_read_only', 'canvas 1 stays read-only though canvas 5 was edited after it');

-- The daily sweep.
select tests.sub('lazy3', 'active', now() - interval '3 days', true);
select tests.login_service();
select cmp_ok(public.apply_plan_locks(), '>=', 1, 'apply_plan_locks (the maintenance route) runs');
select tests.logout();
select is(tests.ro('lazy3'), '1,2', 'the sweep froze an account nobody had opened');

-- ---------------------------------------------------------------------------
-- Trial, grace period, a manual grant, a deleted row
-- ---------------------------------------------------------------------------

select is(tests.state_ro('trial'), '', 'during the trial: nothing read-only');
select tests.sub('trial', 'expired', now() - interval '1 minute');
select is(tests.ro('trial'), '1,2', 'the trial ended without a purchase: frozen like any lapse');

select is(tests.state_ro('grace'), '', 'in the grace period: nothing read-only');
select is(tests.patch('grace', 1), 'ok', 'in the grace period: every canvas takes a patch');
update public.boards set edited_at = now() - interval '10 days' + interval '1 minute' where id = tests.c('grace', 1);
select is(tests.frozen('grace'), false, 'no freeze during grace');
select tests.sub('grace', 'grace', now() - interval '3 days', true, 'apple');
select is(tests.state_ro('grace'), '1,2', 'the grace period ran out (plus slack), no event: frozen lazily');
select tests.sub('grace', 'billing_retry', now() - interval '3 days', false, 'apple');
select is(tests.ro('grace'), '1,2', 'billing_retry keeps the same freeze');

select is(tests.state_ro('manual'), '', 'a manual grant: nothing read-only');
update public.subscriptions set status = 'revoked' where user_id = tests.uid('manual');
select is(tests.ro('manual'), '1,2', 'the manual grant ends: frozen');

delete from public.subscriptions where user_id = tests.uid('gone');
select is(tests.ro('gone'), '1,2', 'a subscription row that is deleted freezes too');

-- ---------------------------------------------------------------------------
-- The limit and the switch
-- ---------------------------------------------------------------------------

select tests.sub('nolimit', 'expired', now() - interval '1 hour');
select is(tests.ro('nolimit'), '1,2', 'nolimit: frozen');
select tests.billing(true, null);
select is(tests.state_ro('nolimit'), '', 'free_max_canvases null (unlimited): the freeze ends when next looked at');
select tests.billing(true, 5);
select is(tests.state_ro('lapse'), '', 'limit raised to the number of canvases: the freeze ends');
select tests.billing(true, 3);
select is(tests.state_ro('lapse'), '1,2', 'limit back at three: frozen afresh');

select tests.billing(false, 3);
select is((select count(*) from public.plan_locks), 0::bigint, 'switching billing off ends every freeze');
select is((select count(*) from public.boards where read_only), 0::bigint, 'and no canvas is read-only');
select is(tests.patch('gone', 1), 'ok', 'billing off: a canvas that was read-only takes a patch');
select tests.billing(true, 3);

-- ---------------------------------------------------------------------------
-- The legacy import: everything arrives, then the rule applies
-- ---------------------------------------------------------------------------

select tests.login(tests.uid('legacy'));
select throws_ok(
  format($$ insert into public.library_nodes (id, kind, name) values (%L, 'canvas', '4') $$, tests.c('legacy', 4)),
  'PT402', 'plan_limit_canvases', 'legacy: at the limit a fourth canvas is refused');
select isnt(public.legacy_import_begin(), null, 'legacy_import_begin opens the window and says when it closes');
select lives_ok(
  format($$ insert into public.library_nodes (id, kind, name) values (%L, 'canvas', '4'), (%L, 'canvas', '5'), (%L, 'canvas', '6') $$,
         tests.c('legacy', 4), tests.c('legacy', 5), tests.c('legacy', 6)),
  'in the window old canvases beyond the limit are taken in');
select is(public.get_billing_state() -> 'read_only_canvases', '[]'::jsonb, 'in the window no freeze is started');
select is(public.append_patch(tests.c('legacy', 4), gen_random_uuid(), '\x01'), 1::bigint, 'the content of old canvas 4 arrives');
select is(public.append_patch(tests.c('legacy', 6), gen_random_uuid(), '\x01'), 1::bigint, 'and of 6');
select is(public.append_patch(tests.c('legacy', 5), gen_random_uuid(), '\x01'), 1::bigint, 'and of 5');
select lives_ok($$ select public.legacy_import_end() $$, 'legacy_import_end closes the window');
select tests.logout();
select is(tests.ro('legacy'), '1,2,3', 'then the rule applies: the three edited last stay editable');
select tests.login(tests.uid('legacy'));
select is(public.legacy_import_begin(), null, 'the window is not opened a second time');
select throws_ok(
  format($$ insert into public.library_nodes (id, kind) values (%L, 'canvas') $$, tests.c('legacy', 7)),
  'PT402', 'plan_limit_canvases', 'and new canvases are refused again');
select tests.logout();

-- An account that is already frozen imports old canvases: they arrive with
-- their content and are read-only once the window closes; the set is kept.
select tests.sub('frozenimport', 'expired', now() - interval '1 hour');
select tests.login(tests.uid('frozenimport'));
select isnt(public.legacy_import_begin(), null, 'frozen account: the window opens');
select lives_ok(
  format($$ insert into public.library_nodes (id, kind, name) values (%L, 'canvas', '6') $$, tests.c('frozenimport', 6)),
  'frozen account: an old canvas is taken in');
select is(public.append_patch(tests.c('frozenimport', 6), gen_random_uuid(), '\x01'), 1::bigint, 'with its content');
select throws_ok(
  format($$ select public.append_patch(%L, gen_random_uuid(), '\x01') $$, tests.c('frozenimport', 1)),
  'PT403', 'board_read_only', 'the read-only ones stay read-only during the window');
select lives_ok($$ select public.legacy_import_end() $$, 'the window closes');
select tests.logout();
select is(tests.ro('frozenimport'), '1,2,6', 'the imported canvas is read-only; the frozen set did not change');

-- ---------------------------------------------------------------------------
-- Deleting a frozen account
-- ---------------------------------------------------------------------------

select lives_ok(
  format($$ delete from auth.users where id in (%L, %L, %L) $$, tests.uid('lapse'), tests.uid('never'), tests.uid('legacy')),
  'a frozen account (with and without a subscription row) can be deleted');
select is(
  (select count(*) from public.plan_locks where user_id in (tests.uid('lapse'), tests.uid('never')))
  + (select count(*) from public.legacy_imports where user_id = tests.uid('legacy')),
  0::bigint, 'its freeze and import rows are gone');

select * from finish();

rollback;
