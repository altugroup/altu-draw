-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Nothing of a provider's profile is kept (migration
-- 20261203000000_minimal_identity_data.sql): what Sign in with Apple or
-- Google says about a person is cut down to the id and the address.
-- Run with `pnpm db:test` against the local stack.

begin;

create extension if not exists pgtap with schema extensions;

select plan(12);

create schema tests;

create function tests.uid(p_name text) returns uuid language sql immutable as
  $$ select md5('identity-user:' || p_name)::uuid $$;

select is(
  public.minimal_identity_data('{"sub":"1","provider_id":"1","email":"a@example.test","email_verified":true,"phone_verified":false,"iss":"https://accounts.google.com","name":"A B","full_name":"A B","given_name":"A","family_name":"B","picture":"https://example.test/p.png","avatar_url":"https://example.test/p.png","custom_claims":{"hd":"example.test"},"locale":"sv"}'),
  '{"sub":"1","provider_id":"1","email":"a@example.test","email_verified":true,"phone_verified":false,"iss":"https://accounts.google.com"}'::jsonb,
  'only the id, the address, the verified flags and the issuer stay');
select is(public.minimal_identity_data(null), '{}'::jsonb, 'no data gives an empty object');
select is(public.minimal_identity_data('"text"'), '{}'::jsonb, 'something that is not an object gives an empty object');
select ok(not has_function_privilege('authenticated', 'public.minimal_identity_data(jsonb)', 'execute')
      and not has_function_privilege('anon', 'public.keep_minimal_user_metadata()', 'execute')
      and not has_function_privilege('anon', 'public.keep_minimal_identity_data()', 'execute'),
  'clients cannot call the functions');
select ok(has_function_privilege('supabase_auth_admin', 'public.keep_minimal_user_metadata()', 'execute')
      and has_function_privilege('supabase_auth_admin', 'public.keep_minimal_identity_data()', 'execute')
      and has_function_privilege('supabase_auth_admin', 'public.minimal_identity_data(jsonb)', 'execute'),
  'the Auth server''s role can run them');

-- A first sign-in with Google, as Auth writes it.
insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data)
values (tests.uid('g'), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'g@example.test',
        '{"sub":"g-1","email":"g@example.test","email_verified":true,"name":"G Person","full_name":"G Person","picture":"https://example.test/g.png","avatar_url":"https://example.test/g.png","iss":"https://accounts.google.com","provider_id":"g-1"}');
insert into auth.identities (id, user_id, provider, provider_id, identity_data)
values (gen_random_uuid(), tests.uid('g'), 'google', 'g-1',
        '{"sub":"g-1","email":"g@example.test","email_verified":true,"name":"G Person","full_name":"G Person","picture":"https://example.test/g.png","avatar_url":"https://example.test/g.png","iss":"https://accounts.google.com","provider_id":"g-1"}');

select is((select raw_user_meta_data from auth.users where id = tests.uid('g')),
  '{"sub":"g-1","email":"g@example.test","email_verified":true,"iss":"https://accounts.google.com","provider_id":"g-1"}'::jsonb,
  'a new user''s metadata has no name and no picture');
select is((select identity_data from auth.identities where user_id = tests.uid('g')),
  '{"sub":"g-1","email":"g@example.test","email_verified":true,"iss":"https://accounts.google.com","provider_id":"g-1"}'::jsonb,
  'a new identity has no name and no picture');
select is((select email from auth.identities where user_id = tests.uid('g')), 'g@example.test',
  'the identity''s address (a column Auth derives from the data) is still there');

-- Every later sign-in writes the provider's data again.
update auth.users set raw_user_meta_data = raw_user_meta_data || '{"name":"G Person","picture":"https://example.test/g2.png"}'
  where id = tests.uid('g');
update auth.identities set identity_data = identity_data || '{"full_name":"G Person","avatar_url":"https://example.test/g2.png"}'
  where user_id = tests.uid('g');
select ok(not (select raw_user_meta_data ?| array['name', 'picture', 'full_name', 'avatar_url'] from auth.users where id = tests.uid('g')),
  'a later sign-in does not bring the name or the picture back into the metadata');
select ok(not (select identity_data ?| array['name', 'picture', 'full_name', 'avatar_url'] from auth.identities where user_id = tests.uid('g')),
  '…nor into the identity');

-- Other writes to the row are left alone.
update auth.users set last_sign_in_at = now() where id = tests.uid('g');
select is((select raw_user_meta_data ->> 'email' from auth.users where id = tests.uid('g')), 'g@example.test',
  'an update of another column leaves the metadata as it is');

-- An account made by emailed code has nothing to remove.
insert into auth.users (id, instance_id, aud, role, email, raw_user_meta_data)
values (tests.uid('e'), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', 'e@example.test',
        '{"sub":"e-1","email":"e@example.test","email_verified":true,"phone_verified":false}');
select is((select raw_user_meta_data from auth.users where id = tests.uid('e')),
  '{"sub":"e-1","email":"e@example.test","email_verified":true,"phone_verified":false}'::jsonb,
  'an emailed-code account''s metadata is unchanged');

select * from finish();
rollback;
