-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Billing, the Trash clock and the maintenance helpers
-- (docs/billing-contract.md, migration 20261202000400_billing.sql).
-- Run with `pnpm db:test` against the local stack.
--
-- Accounts: Ann (free, later lapsed), Bob (subscribed), Cat (free, at the
-- cap), Dan (walks through every subscription state), Eve (Trash and files).

begin;

create extension if not exists pgtap with schema extensions;

select plan(185);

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

create function tests.login_anon() returns void
language sql as $$
  select set_config('role', 'anon', true),
         set_config('request.jwt.claims', '{"role":"anon"}', true);
$$;

-- The server routes: the service-role key, no user.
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

create function tests.ann() returns uuid language sql immutable as
  $$ select 'a0000000-0000-4000-8000-000000000001'::uuid $$;
create function tests.bob() returns uuid language sql immutable as
  $$ select 'b0000000-0000-4000-8000-000000000002'::uuid $$;
create function tests.cat() returns uuid language sql immutable as
  $$ select 'c0000000-0000-4000-8000-000000000003'::uuid $$;
create function tests.dan() returns uuid language sql immutable as
  $$ select 'd0000000-0000-4000-8000-000000000004'::uuid $$;
create function tests.eve() returns uuid language sql immutable as
  $$ select 'e0000000-0000-4000-8000-000000000005'::uuid $$;

-- A fixed id per name.
create function tests.id(p_name text) returns uuid language sql immutable as
  $$ select md5('billing-test:' || p_name)::uuid $$;

create function tests.hash(p_digit text) returns text language sql immutable as
  $$ select repeat(p_digit, 64) $$;

-- Billing on or off, with the free limits (run as the database owner).
create function tests.billing(p_on boolean, p_canvases integer, p_bytes bigint) returns void
language sql as $$
  update public.app_config
     set billing_enabled = p_on, free_max_canvases = p_canvases, free_max_bytes = p_bytes;
$$;

-- 'ok' when the account may create one more canvas, else the error message.
-- Leaves nothing behind.
create function tests.try_canvas(p_owner uuid) returns text
language plpgsql as $$
declare
  v_id uuid := gen_random_uuid();
begin
  insert into public.library_nodes (id, owner_id, kind) values (v_id, p_owner, 'canvas');
  delete from public.library_nodes where id = v_id;
  return 'ok';
exception when sqlstate 'PT402' then
  return sqlerrm;
end;
$$;

-- Dan's one subscription row, replaced.
create function tests.dan_has(p_source text, p_status text, p_period_end timestamptz) returns void
language sql as $$
  delete from public.subscriptions where user_id = tests.dan();
  insert into public.subscriptions (source, external_id, user_id, product_id, status, current_period_end, will_renew)
  values (p_source, 'dan-1', tests.dan(), 'se.altu.draw.plus.yearly', p_status, p_period_end, p_status = 'active');
$$;

-- True when pg_cron is absent, or present with the daily prune job.
create function tests.cron_ok() returns boolean
language plpgsql as $$
declare
  v_ok boolean;
begin
  if to_regclass('cron.job') is null then
    return true;
  end if;
  execute $q$ select exists (
    select 1 from cron.job
     where jobname = 'altu-draw-prune-operational-data'
       and command = 'select public.prune_operational_data()') $q$ into v_ok;
  return v_ok;
end;
$$;

insert into auth.users (id, instance_id, aud, role, email)
values
  (tests.ann(), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'ann@example.test'),
  (tests.bob(), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'bob@example.test'),
  (tests.cat(), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'cat@example.test'),
  (tests.dan(), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'dan@example.test'),
  (tests.eve(), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'eve@example.test');

-- ---------------------------------------------------------------------------
-- Shape
-- ---------------------------------------------------------------------------

select is(
  (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relrowsecurity
      and c.relname in ('app_config', 'subscriptions', 'billing_customers',
                        'billing_events', 'billing_consents', 'account_deletions')),
  6::bigint,
  'row-level security is on for all six new tables'
);

select is(
  (select array_agg(c.relname::text order by c.relname)
     from pg_class c
    where c.relnamespace = 'public'::regnamespace and c.relkind = 'r' and not c.relrowsecurity),
  null,
  'no table in public is without row-level security'
);

select results_eq(
  $$ select billing_enabled, free_max_canvases, free_max_bytes from public.app_config $$,
  $$ values (false, 3, null::bigint) $$,
  'app_config has one row: billing off, 3 free canvases, no byte limit'
);

select throws_ok(
  $$ insert into public.app_config (id) values (false) $$,
  '23514', null, 'app_config cannot get a second row');

select is(
  (select string_agg(column_name || ' ' || data_type || ' ' || is_nullable, ', ' order by ordinal_position)
     from information_schema.columns
    where table_schema = 'public' and table_name = 'account_deletions'),
  'user_id uuid NO, deleted_at timestamp with time zone NO',
  'account_deletions is exactly (user_id uuid, deleted_at timestamptz)'
);

select col_is_pk('public', 'account_deletions', 'user_id', 'account_deletions: user_id is the primary key');
select col_default_is('public', 'account_deletions', 'deleted_at', 'now()', 'account_deletions: deleted_at defaults to now()');

-- The statement selfhost/reapply-erasures.sh runs, and the same account twice.
select lives_ok($$
  insert into public.account_deletions (user_id, deleted_at)
  select 'f0000000-0000-4000-8000-00000000000f', '2026-11-30T10:00:00Z'::timestamptz
   where not exists (select 1 from public.account_deletions
                      where user_id = 'f0000000-0000-4000-8000-00000000000f')
$$, 'the self-host kit''s insert into account_deletions works');
select throws_ok(
  $$ insert into public.account_deletions (user_id) values ('f0000000-0000-4000-8000-00000000000f') $$,
  '23505', null, 'an account is in account_deletions once');
delete from public.account_deletions;

select col_is_pk('public', 'subscriptions', array['source', 'external_id'], 'subscriptions: primary key (source, external_id)');
select col_is_pk('public', 'billing_events', array['source', 'event_id'], 'billing_events: primary key (source, event_id)');
select col_is_null('public', 'subscriptions', 'user_id', 'subscriptions.user_id may be null (an unlinked Apple purchase)');
select has_column('public', 'library_nodes', 'deleted_at', 'library_nodes has deleted_at');

select is(
  (select count(*) from pg_proc p
    where p.pronamespace = 'public'::regnamespace
      and p.proname in ('is_entitled', 'get_billing_state', 'purge_candidates', 'orphan_files',
                        'prune_operational_data', 'library_nodes_deleted_at',
                        'library_nodes_plan_limit', 'board_files_plan_limit')
      and exists (select 1 from unnest(p.proconfig) c where c = 'search_path=""')),
  8::bigint,
  'the eight new functions pin search_path'
);

select is(
  (select array_agg(r || ':' || f order by r, f)
     from unnest(array['anon', 'authenticated', 'service_role']) r,
          unnest(array['is_entitled(uuid)', 'get_billing_state()', 'purge_candidates(integer,integer)',
                       'orphan_files(integer)', 'prune_operational_data()']) f
    where has_function_privilege(r, 'public.' || f, 'execute')),
  array['authenticated:get_billing_state()',
        'service_role:get_billing_state()', 'service_role:is_entitled(uuid)',
        'service_role:orphan_files(integer)', 'service_role:prune_operational_data()',
        'service_role:purge_candidates(integer,integer)'],
  'execute: get_billing_state for signed-in callers, the rest for the service role only'
);

select is(
  (select array_agg(r || ':' || t || ':' || p order by r, t, p)
     from unnest(array['anon', 'authenticated']) r,
          unnest(array['app_config', 'subscriptions', 'billing_customers', 'billing_events',
                       'billing_consents', 'account_deletions']) t,
          unnest(array['select', 'insert', 'update', 'delete', 'truncate']) p
    where has_table_privilege(r, 'public.' || t, p)),
  array['authenticated:app_config:select', 'authenticated:subscriptions:select'],
  'table privileges: clients may only read app_config and subscriptions; anon nothing'
);

select ok(tests.cron_ok(), 'where pg_cron exists, the daily prune job is scheduled');

-- ---------------------------------------------------------------------------
-- Signed-out callers get nothing
-- ---------------------------------------------------------------------------

select tests.login_anon();

select throws_ok($$ select * from public.app_config $$,        '42501', null, 'anon cannot read app_config');
select throws_ok($$ select * from public.subscriptions $$,     '42501', null, 'anon cannot read subscriptions');
select throws_ok($$ select * from public.billing_customers $$, '42501', null, 'anon cannot read billing_customers');
select throws_ok($$ select * from public.billing_events $$,    '42501', null, 'anon cannot read billing_events');
select throws_ok($$ select * from public.billing_consents $$,  '42501', null, 'anon cannot read billing_consents');
select throws_ok($$ select * from public.account_deletions $$, '42501', null, 'anon cannot read account_deletions');
select throws_ok($$ select public.get_billing_state() $$,      '42501', null, 'anon cannot call get_billing_state');
select throws_ok($$ select public.is_entitled(tests.ann()) $$, '42501', null, 'anon cannot call is_entitled');

select tests.logout();

select throws_ok($$ select public.get_billing_state() $$, '28000', null,
  'get_billing_state without a user raises 28000');

-- ---------------------------------------------------------------------------
-- Signed-in callers: read the configuration and their own subscriptions
-- ---------------------------------------------------------------------------

insert into public.subscriptions (source, external_id, user_id, product_id, status, current_period_end, created_at)
values
  ('stripe', 'sub_ann', tests.ann(), 'se.altu.draw.plus.monthly', 'expired', now() - interval '60 days', now() - interval '90 days'),
  ('stripe', 'sub_bob', tests.bob(), 'se.altu.draw.plus.yearly',  'active',  now() + interval '200 days', now() - interval '10 days'),
  ('apple',  '2000000000000001', null, 'se.altu.draw.plus.yearly', 'active', now() + interval '200 days', now());
insert into public.billing_customers (user_id, stripe_customer_id) values (tests.ann(), 'cus_ann');
insert into public.billing_events (source, event_id, type) values ('stripe', 'evt_1', 'customer.subscription.updated');
insert into public.billing_consents (user_id, kind, reference) values (tests.ann(), 'immediate_start', 'cs_1');
insert into public.account_deletions (user_id) values ('f0000000-0000-4000-8000-00000000000f');

select tests.login(tests.ann());

select is((select count(*) from public.app_config), 1::bigint, 'Ann reads app_config');
select throws_ok($$ update public.app_config set billing_enabled = false $$, '42501', null, 'Ann cannot update app_config');
select throws_ok($$ insert into public.app_config (id) values (true) $$,     '42501', null, 'Ann cannot insert into app_config');
select throws_ok($$ delete from public.app_config $$,                        '42501', null, 'Ann cannot delete app_config');

select results_eq(
  $$ select external_id from public.subscriptions $$,
  $$ values ('sub_ann') $$,
  'Ann sees her own subscription only: not Bob''s, not the unlinked one'
);
select throws_ok($$
  insert into public.subscriptions (source, external_id, user_id, product_id, status)
  values ('manual', 'gift', tests.ann(), 'x', 'active')
$$, '42501', null, 'Ann cannot give herself a subscription');
select throws_ok($$ update public.subscriptions set status = 'active' $$, '42501', null, 'Ann cannot update subscriptions');
select throws_ok($$ delete from public.subscriptions $$,                  '42501', null, 'Ann cannot delete subscriptions');

select throws_ok($$ select * from public.billing_customers $$, '42501', null, 'Ann cannot read billing_customers');
select throws_ok($$ select * from public.billing_events $$,    '42501', null, 'Ann cannot read billing_events');
select throws_ok($$ select * from public.billing_consents $$,  '42501', null, 'Ann cannot read billing_consents');
select throws_ok($$ select * from public.account_deletions $$, '42501', null, 'Ann cannot read account_deletions');
select throws_ok($$ insert into public.billing_customers (user_id, stripe_customer_id) values (tests.ann(), 'cus_x') $$,
  '42501', null, 'Ann cannot write billing_customers');
select throws_ok($$ insert into public.billing_events (source, event_id, type) values ('internal', 'x', 'x') $$,
  '42501', null, 'Ann cannot write billing_events');
select throws_ok($$ insert into public.billing_consents (user_id, kind) values (tests.ann(), 'withdrawal') $$,
  '42501', null, 'Ann cannot write billing_consents');
select throws_ok($$ insert into public.account_deletions (user_id) values (tests.bob()) $$,
  '42501', null, 'Ann cannot write account_deletions');
select throws_ok($$ delete from public.account_deletions $$, '42501', null, 'Ann cannot delete from account_deletions');

select throws_ok($$ select public.is_entitled(tests.ann()) $$,   '42501', null, 'Ann cannot call is_entitled');
select throws_ok($$ select * from public.purge_candidates() $$,  '42501', null, 'Ann cannot call purge_candidates');
select throws_ok($$ select * from public.orphan_files() $$,      '42501', null, 'Ann cannot call orphan_files');
select throws_ok($$ select public.prune_operational_data() $$,   '42501', null, 'Ann cannot call prune_operational_data');

-- ---------------------------------------------------------------------------
-- The service role (server routes) reads and writes all of it
-- ---------------------------------------------------------------------------

select tests.login_service();

select is((select count(*) from public.subscriptions), 3::bigint, 'the service role sees every subscription');
select lives_ok($$
  insert into public.subscriptions (source, external_id, user_id, product_id, status)
  values ('manual', 'tmp', tests.cat(), 'gift', 'active');
$$, 'the service role writes subscriptions');
select lives_ok($$ delete from public.subscriptions where external_id = 'tmp' $$, 'and deletes them');
select lives_ok($$ update public.app_config set free_max_canvases = 3 $$, 'the service role writes app_config');
select is((select count(*) from public.billing_customers) + (select count(*) from public.billing_events)
        + (select count(*) from public.billing_consents) + (select count(*) from public.account_deletions),
  4::bigint, 'the service role reads the four server-only tables');

-- What was shown before the purchase (20261202000600_withdrawal_info.sql).
select has_column('public', 'billing_consents', 'version', 'billing_consents has a version column');
select col_type_is('public', 'billing_consents', 'details', 'jsonb', 'billing_consents.details is jsonb');
select is((select details from public.billing_consents where reference = 'cs_1'), '{}'::jsonb,
  'details defaults to an empty object');
select lives_ok($$ insert into public.billing_consents (user_id, kind, reference, version, details)
  values (tests.ann(), 'withdrawal_info', 'cs_1', '2026-12-02',
          '{"lang":"sv","plan":"yearly","surface":"web_checkout","confirmed_by_client":true}') $$,
  'a withdrawal_info row stores the version and what was shown');
select throws_ok($$ insert into public.billing_consents (user_id, kind, reference) values (tests.ann(), 'withdrawal_info', 'cs_1') $$,
  '23514', null, 'a withdrawal_info row needs a version');
select throws_ok($$ insert into public.billing_consents (user_id, kind, details) values (tests.ann(), 'withdrawal', '[]') $$,
  '23514', null, 'billing_consents.details is a JSON object');

select throws_ok($$ insert into public.billing_events (source, event_id, type) values ('stripe', 'evt_1', 'again') $$,
  '23505', null, 'a redelivered event id is a duplicate key (idempotency)');
select throws_ok($$ insert into public.billing_customers (user_id, stripe_customer_id) values (tests.bob(), 'cus_ann') $$,
  '23505', null, 'a Stripe customer belongs to one account');
select throws_ok($$ insert into public.billing_consents (user_id, kind) values (tests.ann(), 'other') $$,
  '23514', null, 'billing_consents.kind is immediate_start or withdrawal');
select throws_ok($$ insert into public.subscriptions (source, external_id, product_id, status) values ('paypal', 'x', 'x', 'active') $$,
  '23514', null, 'subscriptions.source is apple, stripe or manual');
select throws_ok($$ insert into public.subscriptions (source, external_id, product_id, status) values ('apple', 'x', 'x', 'trialing') $$,
  '23514', null, 'subscriptions.status is one of the five');

select tests.logout();

-- ---------------------------------------------------------------------------
-- Billing off (the default, and every self-hosted copy): nothing is refused
-- ---------------------------------------------------------------------------

-- Even with limits configured.
select tests.billing(false, 3, 10);

select tests.login(tests.ann());

select lives_ok($$
  insert into public.library_nodes (id, kind, name)
  select tests.id('ann_c' || i), 'canvas', 'Canvas ' || i from generate_series(1, 5) i
$$, 'billing off: Ann creates five canvases');
select lives_ok($$
  insert into public.board_files (board_id, hash, ext, byte_size)
  values (tests.id('ann_c1'), tests.hash('1'), 'png', 5000),
         (tests.id('ann_c2'), tests.hash('2'), 'jpg', 7000)
$$, 'billing off: files beyond free_max_bytes are recorded');
select lives_ok($$ update public.library_nodes set deleted = true  where id = tests.id('ann_c5') $$, 'billing off: trash');
select lives_ok($$ update public.library_nodes set deleted = false where id = tests.id('ann_c5') $$, 'billing off: restore');

select is(
  public.get_billing_state(),
  jsonb_build_object(
    'billing_enabled', false, 'entitled', true,
    'source', 'stripe', 'product_id', 'se.altu.draw.plus.monthly', 'status', 'expired',
    'period_end', (select current_period_end from public.subscriptions where external_id = 'sub_ann'),
    'will_renew', false, 'trial_eligible', false,
    'limits', jsonb_build_object('max_canvases', 3, 'max_bytes', 10),
    'usage', jsonb_build_object('canvases', 5, 'bytes', 12000),
    'read_only_canvases', '[]'::jsonb, 'frozen_at', null),
  'billing off: get_billing_state says entitled, with the limits and usage as they are'
);

select tests.logout();
select is(public.is_entitled(tests.cat()), true, 'billing off: is_entitled is true for an account with no subscription');

-- ---------------------------------------------------------------------------
-- Billing on: the canvas limit
-- ---------------------------------------------------------------------------

select tests.billing(true, 3, null);

select is(public.is_entitled(tests.cat()), false, 'billing on: no subscription, not entitled');
select is(public.is_entitled(tests.bob()), true,  'billing on: Bob''s active subscription entitles him');

select tests.login(tests.cat());

select is(
  public.get_billing_state(),
  jsonb_build_object(
    'billing_enabled', true, 'entitled', false,
    'source', null, 'product_id', null, 'status', null, 'period_end', null,
    'will_renew', false, 'trial_eligible', true,
    'limits', jsonb_build_object('max_canvases', 3, 'max_bytes', null),
    'usage', jsonb_build_object('canvases', 0, 'bytes', 0),
    'read_only_canvases', '[]'::jsonb, 'frozen_at', null),
  'get_billing_state for a new free account: nulls, trial_eligible, zero usage'
);

select throws_ok($$
  insert into public.library_nodes (id, kind)
  select tests.id('cat_many' || i), 'canvas' from generate_series(1, 4) i
$$, 'PT402', 'plan_limit_canvases', 'four canvases in one statement are refused as a whole');

select lives_ok($$
  insert into public.library_nodes (id, kind, name)
  select tests.id('cat_c' || i), 'canvas', 'Canvas ' || i from generate_series(1, 3) i
$$, 'Cat creates three canvases');

select throws_ok(
  $$ insert into public.library_nodes (id, kind) values (tests.id('cat_c4'), 'canvas') $$,
  'PT402', 'plan_limit_canvases', 'the fourth canvas is refused: PT402 plan_limit_canvases');

select lives_ok($$
  insert into public.library_nodes (id, kind, name)
  select tests.id('cat_f' || i), 'folder', 'Folder ' || i from generate_series(1, 5) i
$$, 'folders are never refused');

-- The outbox retries an insert that already arrived.
select lives_ok($$
  insert into public.library_nodes (id, kind, name) values (tests.id('cat_c2'), 'canvas', 'Canvas 2')
  on conflict do nothing
$$, 'a retry of an existing id (on conflict do nothing) is let through at the cap');
select throws_ok(
  $$ insert into public.library_nodes (id, kind) values (tests.id('cat_c2'), 'canvas') $$,
  '23505', null, 'a plain insert of an existing id is a duplicate key, not a plan error');
select is((select count(*) from public.library_nodes where kind = 'canvas'), 3::bigint, 'still three canvases');

select lives_ok($$
  update public.library_nodes set name = 'Renamed', sort_order = 9, parent_id = tests.id('cat_f1')
   where id = tests.id('cat_c1')
$$, 'at the cap: rename, reorder and move are fine');

-- A canvas that arrives already in the Trash is not live.
select lives_ok(
  $$ insert into public.library_nodes (id, kind, deleted) values (tests.id('cat_c4'), 'canvas', true) $$,
  'a canvas inserted already trashed is not counted');
select throws_ok(
  $$ update public.library_nodes set deleted = false where id = tests.id('cat_c4') $$,
  'PT402', 'plan_limit_canvases', 'taking it out of the Trash at the cap is refused');
select lives_ok(
  $$ update public.library_nodes set name = 'Still trashed' where id = tests.id('cat_c4') $$,
  'renaming a trashed canvas at the cap is fine');

-- Trashed canvases do not count.
select lives_ok($$ update public.library_nodes set deleted = true where id = tests.id('cat_c1') $$, 'Cat trashes a canvas');
select is((public.get_billing_state() -> 'usage' ->> 'canvases')::int, 2, 'usage.canvases leaves out the Trash');
select lives_ok(
  $$ insert into public.library_nodes (id, kind) values (tests.id('cat_c5'), 'canvas') $$,
  'with one in the Trash there is room for a new canvas');
select throws_ok(
  $$ update public.library_nodes set deleted = false where id = tests.id('cat_c1') $$,
  'PT402', 'plan_limit_canvases', 'restoring the trashed one is now refused');
select lives_ok($$ update public.library_nodes set deleted = true where id = tests.id('cat_c5') $$, 'trash another');
select lives_ok($$ update public.library_nodes set deleted = false where id = tests.id('cat_c1') $$,
  'and the first can be restored');
select lives_ok($$ delete from public.library_nodes where id in (tests.id('cat_c4'), tests.id('cat_c5')) $$,
  'hard deletes are never refused');

-- Naming another account as owner goes to row-level security, whatever that
-- account's plan (Ann is over the cap).
select throws_ok(
  $$ insert into public.library_nodes (id, owner_id, kind) values (tests.id('evil'), tests.ann(), 'canvas') $$,
  '42501', null, 'a canvas for another account is refused by row-level security, not by its plan');

select tests.logout();

-- Limit null = unlimited; limit 0 = none.
select tests.billing(true, null, null);
select is(tests.try_canvas(tests.cat()), 'ok', 'free_max_canvases null: unlimited');
select tests.billing(true, 0, null);
select is(tests.try_canvas(tests.eve()), 'plan_limit_canvases', 'free_max_canvases 0: no canvas at all');
select tests.billing(true, 3, null);
select is(tests.try_canvas(tests.cat()), 'plan_limit_canvases', 'back at 3: Cat is at the cap (the check also holds for the service role)');
select is(tests.try_canvas(tests.eve()), 'ok', 'Eve, with none, is not');

-- ---------------------------------------------------------------------------
-- Which subscriptions unlock
-- ---------------------------------------------------------------------------

insert into public.library_nodes (id, owner_id, kind)
select tests.id('dan_c' || i), tests.dan(), 'canvas' from generate_series(1, 3) i;

select is(tests.try_canvas(tests.dan()), 'plan_limit_canvases', 'Dan, no subscription: refused (Bob''s and the unlinked one do not count for him)');

select tests.dan_has('stripe', 'active', null);
select is(tests.try_canvas(tests.dan()), 'ok', 'active, no period end: unlocked');
select tests.dan_has('stripe', 'active', now() + interval '10 days');
select is(tests.try_canvas(tests.dan()), 'ok', 'active, period ends in 10 days: unlocked');
select tests.dan_has('stripe', 'active', now() - interval '23 hours');
select is(tests.try_canvas(tests.dan()), 'ok', 'active, period ended 23 hours ago: still unlocked (one day of slack)');
select is(public.is_entitled(tests.dan()), true, 'is_entitled agrees');
select tests.dan_has('stripe', 'active', now() - interval '25 hours');
select is(tests.try_canvas(tests.dan()), 'plan_limit_canvases', 'active, period ended 25 hours ago: refused');
select is(public.is_entitled(tests.dan()), false, 'is_entitled agrees');

select tests.dan_has('apple', 'grace', now() + interval '3 days');
select is(tests.try_canvas(tests.dan()), 'ok', 'grace, not over yet: unlocked');
select tests.dan_has('apple', 'grace', now() - interval '2 days');
select is(tests.try_canvas(tests.dan()), 'plan_limit_canvases', 'grace, over: refused');

select tests.dan_has('apple', 'billing_retry', now() + interval '10 days');
select is(tests.try_canvas(tests.dan()), 'plan_limit_canvases', 'billing_retry: refused');
select tests.dan_has('stripe', 'expired', now() + interval '10 days');
select is(tests.try_canvas(tests.dan()), 'plan_limit_canvases', 'expired: refused');
select tests.dan_has('apple', 'revoked', now() + interval '10 days');
select is(tests.try_canvas(tests.dan()), 'plan_limit_canvases', 'revoked: refused');

select tests.dan_has('manual', 'active', null);
select is(tests.try_canvas(tests.dan()), 'ok', 'a manual subscription unlocks');

-- get_billing_state in each state.
select tests.dan_has('stripe', 'active', '2027-01-01T00:00:00Z');
select tests.login(tests.dan());
set local timezone = 'UTC';
select is(
  public.get_billing_state(),
  '{"billing_enabled": true, "entitled": true, "source": "stripe", "product_id": "se.altu.draw.plus.yearly", "status": "active", "period_end": "2027-01-01T00:00:00+00:00", "will_renew": true, "trial_eligible": false, "limits": {"max_canvases": 3, "max_bytes": null}, "usage": {"canvases": 3, "bytes": 0}, "read_only_canvases": [], "frozen_at": null}'::jsonb,
  'get_billing_state, active: the exact document (period_end as an ISO string)'
);
select lives_ok(
  $$ insert into public.library_nodes (id, kind) values (tests.id('dan_c4'), 'canvas') $$,
  'subscribed: Dan creates a fourth canvas himself');
select tests.logout();

select tests.dan_has('apple', 'grace', now() + interval '3 days');
select tests.login(tests.dan());
select is(public.get_billing_state() - 'period_end' - 'usage' - 'limits' - 'frozen_at' - 'read_only_canvases',
  '{"billing_enabled": true, "entitled": true, "source": "apple", "status": "grace", "product_id": "se.altu.draw.plus.yearly", "will_renew": false, "trial_eligible": false}'::jsonb,
  'get_billing_state, grace: entitled');
select tests.logout();

select tests.dan_has('apple', 'billing_retry', now() - interval '3 days');
select tests.login(tests.dan());
select is(public.get_billing_state() - 'period_end' - 'usage' - 'limits' - 'frozen_at' - 'read_only_canvases',
  '{"billing_enabled": true, "entitled": false, "source": "apple", "status": "billing_retry", "product_id": "se.altu.draw.plus.yearly", "will_renew": false, "trial_eligible": false}'::jsonb,
  'get_billing_state, billing_retry: not entitled, the row is still described');
select tests.logout();

select tests.dan_has('stripe', 'expired', now() - interval '40 days');
select tests.login(tests.dan());
select is(public.get_billing_state() - 'period_end' - 'limits' - 'frozen_at' - 'read_only_canvases',
  '{"billing_enabled": true, "entitled": false, "source": "stripe", "status": "expired", "product_id": "se.altu.draw.plus.yearly", "will_renew": false, "trial_eligible": false, "usage": {"bytes": 0, "canvases": 4}}'::jsonb,
  'get_billing_state, expired: not entitled, not trial-eligible, usage over the limit is reported');
select tests.logout();

-- Several rows: the one that grants access wins over a newer one that does not.
insert into public.subscriptions (source, external_id, user_id, product_id, status, created_at)
values ('apple', 'dan-old-active', tests.dan(), 'apple.yearly', 'active', now() - interval '300 days');
update public.subscriptions set status = 'revoked', created_at = now() - interval '1 day' where external_id = 'dan-1';
select tests.login(tests.dan());
select is(public.get_billing_state() ->> 'product_id', 'apple.yearly',
  'with two rows, get_billing_state describes the one that grants access');
select tests.logout();
update public.subscriptions set status = 'expired' where external_id = 'dan-old-active';
select tests.login(tests.dan());
select is(public.get_billing_state() ->> 'status', 'revoked',
  'when none grants access, it describes the newest row');
select tests.logout();

-- ---------------------------------------------------------------------------
-- A lapsed account keeps everything it has; what it may still edit is in
-- plan_lock.test.sql
-- ---------------------------------------------------------------------------

-- Ann: five canvases, two files, a subscription that expired. Canvases 3, 4
-- and 5 were edited last, so they are the ones she keeps editing.
delete from public.plan_locks where user_id = tests.ann();
update public.boards set read_only = false where owner_id = tests.ann();
update public.boards set edited_at = clock_timestamp()
 where id in (tests.id('ann_c3'), tests.id('ann_c4'), tests.id('ann_c5'));
select tests.login(tests.ann());

select is((select count(*) from public.library_nodes where kind = 'canvas'), 5::bigint, 'lapsed: Ann reads all five canvases');
select is((select count(*) from public.boards), 5::bigint, 'lapsed: and their boards');
select is(
  public.append_patch(tests.id('ann_c5'), tests.id('ann_patch1'), '\x0102'::bytea), 1::bigint,
  'lapsed: append_patch works on a canvas beyond the limit');
select is(
  public.append_patch_b64(tests.id('ann_c5'), tests.id('ann_patch2'), 'AwQ='), 2::bigint,
  'lapsed: append_patch_b64 too');
select is(public.compact_board(tests.id('ann_c5'), '\x09'::bytea, 2), true, 'lapsed: compact_board works');
select is((select count(*) from public.board_changes(tests.id('ann_c5'), 0)), 1::bigint, 'lapsed: board_changes works');
select lives_ok($$ update public.library_nodes set name = 'Renamed', sort_order = 3 where id = tests.id('ann_c4') $$,
  'lapsed: rename and reorder');
select lives_ok($$
  insert into public.stickers (id, number, width, height, body) values (tests.id('ann_sticker'), 1, 10, 10, '\x01')
$$, 'lapsed: stickers are not limited');
select lives_ok($$
  insert into public.board_files (board_id, hash, ext, byte_size) values (tests.id('ann_c3'), tests.hash('3'), 'png', 900000)
$$, 'lapsed, no byte limit set: a new file is recorded');
select lives_ok($$ delete from public.board_files where hash = tests.hash('3') $$, 'lapsed: delete a file record');
select throws_ok(
  $$ insert into public.library_nodes (id, kind) values (tests.id('ann_c6'), 'canvas') $$,
  'PT402', 'plan_limit_canvases', 'lapsed: a new canvas is refused');
select lives_ok($$ update public.library_nodes set deleted = true where id = tests.id('ann_c5') $$, 'lapsed: trash a canvas');
select throws_ok(
  $$ update public.library_nodes set deleted = false where id = tests.id('ann_c5') $$,
  'PT402', 'plan_limit_canvases', 'lapsed, still four live: restoring it is refused');
select lives_ok($$ delete from public.library_nodes where id = tests.id('ann_c5') $$, 'lapsed: hard delete');
select is(
  public.get_billing_state() - 'period_end' - 'frozen_at',
  jsonb_build_object(
    'billing_enabled', true, 'entitled', false, 'source', 'stripe', 'status', 'expired',
    'product_id', 'se.altu.draw.plus.monthly', 'will_renew', false, 'trial_eligible', false,
    'limits', jsonb_build_object('max_canvases', 3, 'max_bytes', null),
    'usage', jsonb_build_object('canvases', 4, 'bytes', 12000),
    'read_only_canvases', (select jsonb_agg(i order by i)
                             from unnest(array[tests.id('ann_c1'), tests.id('ann_c2')]) i)),
  'lapsed: get_billing_state shows four canvases against a limit of three'
);

select tests.logout();

-- ---------------------------------------------------------------------------
-- The byte limit
-- ---------------------------------------------------------------------------

select tests.billing(true, 3, 1000);

select tests.login(tests.cat());

select lives_ok($$
  insert into public.board_files (board_id, hash, ext, byte_size) values (tests.id('cat_c1'), tests.hash('a'), 'png', 600)
$$, 'Cat records 600 bytes of 1000');
select throws_ok($$
  insert into public.board_files (board_id, hash, ext, byte_size) values (tests.id('cat_c1'), tests.hash('b'), 'png', 401)
$$, 'PT402', 'plan_limit_bytes', '401 more is refused: PT402 plan_limit_bytes');
select lives_ok($$
  insert into public.board_files (board_id, hash, ext, byte_size) values (tests.id('cat_c1'), tests.hash('b'), 'png', 400)
$$, '400 more is exactly the limit and fits');
select lives_ok($$
  insert into public.board_files (board_id, hash, ext, byte_size) values (tests.id('cat_c2'), tests.hash('a'), 'png', 600)
$$, 'at the limit: a file the account already has is recorded for another canvas');
select is((public.get_billing_state() -> 'usage' ->> 'bytes')::bigint, 1000::bigint, 'usage.bytes counts each file once');
select is(public.get_billing_state() -> 'limits', '{"max_canvases": 3, "max_bytes": 1000}'::jsonb, 'limits carry max_bytes');
select throws_ok($$
  insert into public.board_files (board_id, hash, ext, byte_size) values (tests.id('cat_c2'), tests.hash('c'), 'jpg', 1)
$$, 'PT402', 'plan_limit_bytes', 'one byte more is refused');
select lives_ok($$
  insert into public.board_files (board_id, hash, ext, byte_size) values (tests.id('cat_c2'), tests.hash('c'), 'jpg', 0)
$$, 'an empty file fits');
select lives_ok($$ delete from public.board_files where hash = tests.hash('c') $$, 'at the limit: deleting a file record is fine');
select lives_ok($$ delete from public.board_files where board_id = tests.id('cat_c1') and hash = tests.hash('b') $$, 'Cat removes 400 bytes');
select lives_ok($$
  insert into public.board_files (board_id, hash, ext, byte_size) values (tests.id('cat_c2'), tests.hash('d'), 'jpg', 400)
$$, 'and has room for 400 again');
select throws_ok($$
  insert into public.board_files (board_id, hash, owner_id, ext, byte_size) values (tests.id('ann_c1'), tests.hash('e'), tests.ann(), 'jpg', 1)
$$, '42501', null, 'a file for another account is refused by row-level security, not by its plan');

select tests.login(tests.ann());
select throws_ok($$
  insert into public.board_files (board_id, hash, ext, byte_size) values (tests.id('ann_c3'), tests.hash('4'), 'png', 1)
$$, 'PT402', 'plan_limit_bytes', 'Ann, already over the byte limit: a new file is refused');
select lives_ok($$
  insert into public.board_files (board_id, hash, ext, byte_size) values (tests.id('ann_c3'), tests.hash('1'), 'png', 5000)
$$, 'but a file she already has is recorded for another canvas');
select is((select count(*) from public.board_files), 3::bigint, 'over the byte limit: she still reads her file records');

select tests.login(tests.bob());
insert into public.library_nodes (id, kind) values (tests.id('bob_c1'), 'canvas');
select lives_ok($$
  insert into public.board_files (board_id, hash, ext, byte_size) values (tests.id('bob_c1'), tests.hash('f'), 'png', 5000000)
$$, 'subscribed: Bob is not limited in bytes');
select lives_ok($$
  insert into public.library_nodes (id, kind) select tests.id('bob_more' || i), 'canvas' from generate_series(1, 6) i
$$, 'subscribed: nor in canvases');

select tests.logout();
select tests.billing(true, 3, null);

-- ---------------------------------------------------------------------------
-- deleted_at: the Trash clock
-- ---------------------------------------------------------------------------

select tests.login(tests.cat());

select is((select deleted_at from public.library_nodes where id = tests.id('cat_f2')), null, 'a live node has no deleted_at');
select lives_ok($$ update public.library_nodes set deleted = true where id = tests.id('cat_f2') $$, 'Cat trashes a folder');
select is((select deleted_at from public.library_nodes where id = tests.id('cat_f2')), now(), 'deleted_at is set when deleted becomes true');

select tests.logout();
-- Forty days pass (the database owner may move the clock; a client may not).
update public.library_nodes set deleted_at = now() - interval '40 days' where id = tests.id('cat_f2');
select is((select deleted_at from public.library_nodes where id = tests.id('cat_f2')), now() - interval '40 days',
  'the database owner can set deleted_at');
select tests.login(tests.cat());

select lives_ok($$ update public.library_nodes set name = 'Old' where id = tests.id('cat_f2') $$, 'rename in the Trash');
select is((select deleted_at from public.library_nodes where id = tests.id('cat_f2')), now() - interval '40 days',
  'a change in the Trash keeps deleted_at');
select lives_ok($$ update public.library_nodes set deleted = true, deleted_at = now() + interval '10 years' where id = tests.id('cat_f2') $$,
  'a client writes deleted_at');
select is((select deleted_at from public.library_nodes where id = tests.id('cat_f2')), now() - interval '40 days',
  'and it is ignored');
select lives_ok($$ update public.library_nodes set deleted_at = null where id = tests.id('cat_f2') $$, 'a client clears deleted_at');
select is((select deleted_at from public.library_nodes where id = tests.id('cat_f2')), now() - interval '40 days',
  'and it is ignored too');
select lives_ok($$ update public.library_nodes set deleted = false where id = tests.id('cat_f2') $$, 'restore');
select is((select deleted_at from public.library_nodes where id = tests.id('cat_f2')), null, 'deleted_at is cleared when deleted becomes false');
select lives_ok($$ update public.library_nodes set deleted_at = now() - interval '1 year' where id = tests.id('cat_f2') $$,
  'a client writes deleted_at on a live node');
select is((select deleted_at from public.library_nodes where id = tests.id('cat_f2')), null, 'it stays null');
select lives_ok($$
  insert into public.library_nodes (id, kind, deleted, deleted_at) values (tests.id('cat_f9'), 'folder', true, now() - interval '1 year')
$$, 'a client inserts a node already trashed, with an old deleted_at');
select is((select deleted_at from public.library_nodes where id = tests.id('cat_f9')), now(), 'deleted_at is now, not what the client sent');
select lives_ok($$ update public.library_nodes set deleted = true where id = tests.id('cat_f3') $$, 'trash once more');
select is((select updated_at from public.library_nodes where id = tests.id('cat_f3')), now(), 'updated_at still moves on every update');

select tests.logout();

-- ---------------------------------------------------------------------------
-- purge_candidates
-- ---------------------------------------------------------------------------

-- Eve's Trash (the database owner sets the times):
--   old_canvas     trashed 40 days ago                      -> listed
--   fresh_canvas   trashed 29 days ago                      -> not yet
--   empty_folder   trashed 33 days ago, nothing inside      -> listed, after the canvases
--   busy_folder    trashed 50 days ago, a LIVE canvas inside (moved in from another device) -> never
--   full_folder    trashed 35 days ago, with child_canvas trashed 35 days ago
--                  -> the canvas is listed; the folder only once the canvas is gone
insert into public.library_nodes (id, owner_id, parent_id, kind, deleted, deleted_at) values
  (tests.id('old_canvas'),   tests.eve(), null, 'canvas', true, now() - interval '40 days'),
  (tests.id('fresh_canvas'), tests.eve(), null, 'canvas', true, now() - interval '29 days'),
  (tests.id('empty_folder'), tests.eve(), null, 'folder', true, now() - interval '33 days'),
  (tests.id('busy_folder'),  tests.eve(), null, 'folder', true, now() - interval '50 days'),
  (tests.id('full_folder'),  tests.eve(), null, 'folder', true, now() - interval '35 days');
insert into public.library_nodes (id, owner_id, parent_id, kind, deleted, deleted_at) values
  (tests.id('live_child'),   tests.eve(), tests.id('busy_folder'), 'canvas', false, null),
  (tests.id('child_canvas'), tests.eve(), tests.id('full_folder'), 'canvas', true, now() - interval '35 days');

select tests.login_service();

select results_eq(
  $$ select id, owner_id, kind from public.purge_candidates() $$,
  $$ values (tests.id('old_canvas'),   tests.eve(), 'canvas'),
            (tests.id('child_canvas'), tests.eve(), 'canvas'),
            (tests.id('empty_folder'), tests.eve(), 'folder') $$,
  'purge_candidates: old canvases first, then folders with no child row; nothing fresh, nothing live'
);
select results_eq(
  $$ select id from public.purge_candidates(30, 1) $$,
  $$ values (tests.id('old_canvas')) $$,
  'p_limit caps the list');
select is(
  (select count(*) from public.purge_candidates(36)), 1::bigint, 'p_days moves the line (36 days: one)');
select ok(
  tests.id('fresh_canvas') in (select id from public.purge_candidates(29 - 1)),
  'the fresh canvas is listed once its days are up');
select ok(
  tests.id('busy_folder') not in (select id from public.purge_candidates(0, 1000))
  and tests.id('live_child') not in (select id from public.purge_candidates(0, 1000)),
  'a folder with a live child is never listed, nor the child');

-- The route's order of work on a canvas: files, then the node.
select tests.logout();
insert into public.board_files (board_id, hash, owner_id, ext, byte_size, created_at)
values (tests.id('old_canvas'), tests.hash('9'), tests.eve(), 'png', 10, now() - interval '2 hours');
select tests.login_service();

select results_eq(
  $$ select path from public.unused_board_files(tests.id('old_canvas')) $$,
  array[tests.eve()::text || '/' || tests.hash('9') || '.png'],
  'unused_board_files works for the service role on someone''s board'
);
select lives_ok($$
  delete from public.library_nodes where id in (tests.id('old_canvas'), tests.id('child_canvas'))
$$, 'the service role hard-deletes the candidates');
select results_eq(
  $$ select id, kind from public.purge_candidates() $$,
  $$ values (tests.id('full_folder'), 'folder'), (tests.id('empty_folder'), 'folder') $$,
  'next round: the folder whose canvas was purged is now listed (oldest first)'
);
select lives_ok($$
  delete from public.library_nodes where id in (select id from public.purge_candidates())
$$, 'and purged');
select is((select count(*) from public.purge_candidates()), 0::bigint, 'nothing left to purge');
select is(
  (select count(*) from public.library_nodes where id in (tests.id('busy_folder'), tests.id('live_child'), tests.id('fresh_canvas'))),
  3::bigint, 'the busy folder, its live canvas and the fresh canvas are untouched');

select tests.logout();

-- ---------------------------------------------------------------------------
-- orphan_files
-- ---------------------------------------------------------------------------

-- Inserted directly for this test only (rolled back); the application never
-- writes storage tables with SQL.
insert into storage.buckets (id, name) values ('other', 'other');
insert into public.board_files (board_id, hash, owner_id, ext, byte_size)
values (tests.id('live_child'), tests.hash('b'), tests.eve(), 'png', 10);
insert into public.stickers (id, owner_id, number, width, height, body, file_hashes, deleted) values
  (tests.id('eve_sticker'),      tests.eve(), 1, 1, 1, '\x01', array[tests.hash('c')], false),
  (tests.id('eve_sticker_gone'), tests.eve(), 2, 1, 1, '\x01', array[tests.hash('d')], true);

insert into storage.objects (bucket_id, name, created_at) values
  -- nothing names it
  ('files', tests.eve()::text || '/' || tests.hash('a') || '.png', now() - interval '5 hours'),
  -- a board_files row names it
  ('files', tests.eve()::text || '/' || tests.hash('b') || '.png', now() - interval '5 hours'),
  -- a live sticker names it
  ('files', tests.eve()::text || '/' || tests.hash('c') || '.jpg', now() - interval '5 hours'),
  -- only a deleted sticker names it
  ('files', tests.eve()::text || '/' || tests.hash('d') || '.png', now() - interval '4 hours'),
  -- nothing names it, but it is 59 minutes old (an upload in progress)
  ('files', tests.eve()::text || '/' || tests.hash('e') || '.png', now() - interval '59 minutes'),
  -- Eve records this hash; Bob does not
  ('files', tests.bob()::text || '/' || tests.hash('b') || '.png', now() - interval '3 hours'),
  -- names that are not {owner}/{hash}.{ext}
  ('files', tests.eve()::text || '/notes.txt', now() - interval '5 hours'),
  ('files', 'garbage', now() - interval '5 hours'),
  ('files', 'not-a-uuid/' || tests.hash('a') || '.png', now() - interval '5 hours'),
  ('files', tests.eve()::text || '/' || upper(tests.hash('a')) || '.png', now() - interval '5 hours'),
  ('files', tests.eve()::text || '/sub/' || tests.hash('a') || '.png', now() - interval '5 hours'),
  ('files', tests.eve()::text || '/' || tests.hash('a') || '.gif', now() - interval '5 hours'),
  -- another bucket
  ('other', tests.eve()::text || '/' || tests.hash('f') || '.png', now() - interval '5 hours');

select tests.login_service();

select results_eq(
  $$ select path from public.orphan_files() $$,
  array[tests.eve()::text || '/' || tests.hash('a') || '.png',
        tests.eve()::text || '/' || tests.hash('d') || '.png',
        tests.bob()::text || '/' || tests.hash('b') || '.png'],
  'orphan_files: unnamed files older than an hour, per owner; odd names and other buckets are left alone'
);
select results_eq(
  $$ select path from public.orphan_files(1) $$,
  array[tests.eve()::text || '/' || tests.hash('a') || '.png'],
  'p_limit caps the list (oldest first)');

select tests.logout();
select is((select count(*) from storage.objects where bucket_id in ('files', 'other')
            and (name like tests.eve()::text || '%' or name like tests.bob()::text || '%' or name in ('garbage') or name like 'not-a-uuid/%')),
  13::bigint, 'orphan_files removed nothing from storage.objects');

-- ---------------------------------------------------------------------------
-- prune_operational_data
-- ---------------------------------------------------------------------------

delete from public.billing_events;
delete from public.account_deletions;
insert into public.billing_events (source, event_id, type, received_at) values
  ('stripe',   'old',   'x', now() - interval '31 days'),
  ('apple',    'fresh', 'x', now() - interval '29 days'),
  ('internal', 'now',   'x', now());
insert into public.account_deletions (user_id, deleted_at) values
  (gen_random_uuid(), now() - interval '36 days'),
  (gen_random_uuid(), now() - interval '34 days'),
  (gen_random_uuid(), now());
insert into auth.audit_log_entries (instance_id, id, payload, created_at) values
  ('00000000-0000-0000-0000-000000000000', tests.id('audit_old'),   '{"action":"login"}', now() - interval '31 days'),
  ('00000000-0000-0000-0000-000000000000', tests.id('audit_fresh'), '{"action":"login"}', now() - interval '29 days');

select tests.login_service();
select lives_ok($$ select public.prune_operational_data() $$, 'the service role calls prune_operational_data');
select results_eq(
  $$ select event_id from public.billing_events order by received_at $$,
  $$ values ('fresh'), ('now') $$,
  'billing_events older than 30 days are gone');
select is((select count(*) from public.account_deletions), 2::bigint, 'account_deletions older than 35 days are gone');
select tests.logout();
select is(
  (select array_agg(id order by created_at) from auth.audit_log_entries
    where id in (tests.id('audit_old'), tests.id('audit_fresh'))),
  array[tests.id('audit_fresh')],
  'sign-in log entries older than 30 days are gone');

-- ---------------------------------------------------------------------------
-- Deleting an account
-- ---------------------------------------------------------------------------

delete from auth.users where id in (tests.ann(), tests.dan());

select is(
  (select count(*) from public.subscriptions where user_id in (tests.ann(), tests.dan()))
  + (select count(*) from public.billing_customers where user_id = tests.ann())
  + (select count(*) from public.billing_consents where user_id = tests.ann()),
  0::bigint, 'deleting an account removes its subscriptions, customer and consent rows');
select is((select count(*) from public.subscriptions), 2::bigint, 'Bob''s and the unlinked subscription stay');

select * from finish();

rollback;
