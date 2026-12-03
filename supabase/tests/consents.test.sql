-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- billing_consents after the account is deleted
-- (docs/billing-contract.md, migration 20261202000700_consent_retention.sql),
-- and the text of the canvas limit's refusal.
-- Run with `pnpm db:test` against the local stack.

begin;

create extension if not exists pgtap with schema extensions;

select plan(19);

create schema tests;

create function tests.uid(p_name text) returns uuid language sql immutable as
  $$ select md5('consent-user:' || p_name)::uuid $$;

create function tests.user(p_name text) returns void
language sql as $$
  insert into auth.users (id, instance_id, aud, role, email)
  values (tests.uid(p_name), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
          p_name || '@example.test');
$$;

-- ---------------------------------------------------------------------------
-- Shape
-- ---------------------------------------------------------------------------

select has_column('public', 'billing_consents', 'stripe_subscription_id', 'billing_consents has stripe_subscription_id');
select has_column('public', 'billing_consents', 'detached_at', 'billing_consents has detached_at');
select col_is_null('public', 'billing_consents', 'user_id', 'billing_consents.user_id may be null');
select ok(not has_function_privilege('authenticated', 'public.billing_consents_detach()', 'execute')
      and not has_function_privilege('anon', 'public.billing_consents_drop_unlinked()', 'execute'),
  'clients cannot call the trigger functions');
select throws_ok(
  $$ insert into public.billing_consents (user_id, kind) values (null, 'withdrawal') $$,
  '23514', null, 'a row without an account needs the time it was detached');

-- ---------------------------------------------------------------------------
-- Deleting the account
-- ---------------------------------------------------------------------------

select tests.user('kept');
select tests.user('other');

-- A completed purchase (the webhook linked both rows), a withdrawal, and an
-- abandoned checkout.
insert into public.billing_consents (user_id, kind, reference, version, details, stripe_subscription_id, created_at) values
  (tests.uid('kept'), 'immediate_start', 'cs_done', null, '{}', 'sub_1', now() - interval '10 days'),
  (tests.uid('kept'), 'withdrawal_info', 'cs_done', '2026-12-02', '{"lang":"sv","plan":"yearly"}', 'sub_1', now() - interval '10 days'),
  (tests.uid('kept'), 'withdrawal',      'sub_1',   null, '{}', 'sub_1', now() - interval '2 days'),
  (tests.uid('kept'), 'immediate_start', 'cs_left', null, '{}', null,    now() - interval '20 days'),
  (tests.uid('kept'), 'withdrawal_info', 'cs_left', '2026-12-02', '{}', null, now() - interval '20 days'),
  (tests.uid('other'), 'immediate_start', 'cs_other', null, '{}', 'sub_2', now());

delete from auth.users where id = tests.uid('kept');

select is((select count(*) from public.billing_consents where user_id = tests.uid('kept')), 0::bigint,
  'no row names the deleted account');
select is((select count(*) from public.billing_consents where stripe_subscription_id = 'sub_1' and user_id is null), 3::bigint,
  'the rows of the completed purchase are kept, without the account');
select is((select count(*) from public.billing_consents where detached_at is null and user_id is null), 0::bigint,
  'each kept row has the time it was detached');
select is((select count(*) from public.billing_consents where user_id is null and reference is not null), 0::bigint,
  'the checkout session id is removed from kept rows');
select is((select version || ':' || (details ->> 'lang') from public.billing_consents
            where stripe_subscription_id = 'sub_1' and kind = 'withdrawal_info'),
  '2026-12-02:sv', 'what was shown, and its version, are still there');
select is((select count(*) from public.billing_consents
            where user_id is null and created_at < now() - interval '1 day'), 3::bigint,
  'the times of the records are unchanged');
select is((select count(*) from public.billing_consents where stripe_subscription_id is null), 0::bigint,
  'the rows of the abandoned checkout went with the account');
select is((select count(*) from public.billing_consents where user_id = tests.uid('other') and reference = 'cs_other'), 1::bigint,
  'another account''s rows are untouched');
select ok(not exists (select 1 from public.billing_consents c
                       where c.user_id is null and to_jsonb(c)::text ~ ('example\.test|' || tests.uid('kept')::text)),
  'a kept row holds no email and no account id');

-- ---------------------------------------------------------------------------
-- Three years
-- ---------------------------------------------------------------------------

select public.prune_operational_data();
select is((select count(*) from public.billing_consents where user_id is null), 3::bigint,
  'pruning keeps a detached row younger than three years');

update public.billing_consents set detached_at = now() - interval '3 years 1 day'
 where user_id is null and kind = 'withdrawal';
update public.billing_consents set created_at = now() - interval '5 years' where user_id = tests.uid('other');
select public.prune_operational_data();
select is((select count(*) from public.billing_consents where user_id is null), 2::bigint,
  'pruning deletes a row detached more than three years ago');
select is((select count(*) from public.billing_consents where user_id = tests.uid('other')), 1::bigint,
  'pruning never touches the rows of an account that exists, however old');

-- ---------------------------------------------------------------------------
-- The canvas limit's text
-- ---------------------------------------------------------------------------

update public.app_config set billing_enabled = true, free_max_canvases = 3;
insert into public.library_nodes (id, owner_id, kind, name)
select md5('consent-canvas:' || i)::uuid, tests.uid('other'), 'canvas', i::text from generate_series(1, 3) i;

create function tests.limit_detail() returns text language plpgsql as $$
declare v_detail text; v_message text;
begin
  insert into public.library_nodes (id, owner_id, kind, name)
  values (md5('consent-canvas:4')::uuid, tests.uid('other'), 'canvas', '4');
  return 'accepted';
exception when sqlstate 'PT402' then
  get stacked diagnostics v_detail = pg_exception_detail, v_message = message_text;
  return v_message || ': ' || v_detail;
end;
$$;

select is(tests.limit_detail(), 'plan_limit_canvases: The free plan allows 3 boards.',
  'the fourth canvas is refused with PT402 and the new text');
select ok(not exists (select 1 from public.library_nodes where id = md5('consent-canvas:4')::uuid),
  'and was not made');

select * from finish();

rollback;
