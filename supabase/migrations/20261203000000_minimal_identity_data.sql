-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Sign in with Apple and with Google (docs/SUPABASE-CLOUD-SETUP.md §1.8):
-- nothing of a person's profile is kept.
--
-- Supabase Auth copies what a sign-in provider says about a person into two
-- JSON columns: `auth.identities.identity_data` (per provider) and
-- `auth.users.raw_user_meta_data` (merged, and repeated in every access
-- token as `user_metadata`). For Google that includes the name and the
-- address of the profile picture, because Auth always asks Google for the
-- `profile` scope. The apps use neither.
--
-- Two triggers keep only what sign-in needs, whatever the provider sent:
--
--   sub, provider_id   who this is at the provider
--   email              the address (Apple: possibly a private relay address)
--   email_verified, phone_verified
--   iss                which provider said so
--
-- Every other key (name, full_name, picture, avatar_url, custom_claims, …)
-- is removed before the row is written, on insert and on every update (Auth
-- writes the provider's data again at each sign-in). The rule is a list of
-- what stays, so a claim a provider adds later is not kept by accident.

create function public.minimal_identity_data(p_data jsonb)
returns jsonb
language sql
immutable
set search_path = ''
as $$
  select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb)
  from jsonb_each(case when jsonb_typeof(p_data) = 'object' then p_data else '{}'::jsonb end) as e
  where e.key in ('sub', 'provider_id', 'email', 'email_verified', 'phone_verified', 'iss');
$$;

create function public.keep_minimal_user_metadata()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.raw_user_meta_data is not null
     and new.raw_user_meta_data is distinct from public.minimal_identity_data(new.raw_user_meta_data) then
    new.raw_user_meta_data := public.minimal_identity_data(new.raw_user_meta_data);
  end if;
  return new;
end;
$$;

create function public.keep_minimal_identity_data()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.identity_data is distinct from public.minimal_identity_data(new.identity_data) then
    new.identity_data := public.minimal_identity_data(new.identity_data);
  end if;
  return new;
end;
$$;

revoke all on function public.minimal_identity_data(jsonb) from public, anon, authenticated;
revoke all on function public.keep_minimal_user_metadata() from public, anon, authenticated;
revoke all on function public.keep_minimal_identity_data() from public, anon, authenticated;
-- The triggers run as the Auth server's own database role.
grant execute on function public.minimal_identity_data(jsonb) to supabase_auth_admin;
grant execute on function public.keep_minimal_user_metadata() to supabase_auth_admin;
grant execute on function public.keep_minimal_identity_data() to supabase_auth_admin;

create trigger keep_minimal_user_metadata
  before insert or update of raw_user_meta_data on auth.users
  for each row execute function public.keep_minimal_user_metadata();

create trigger keep_minimal_identity_data
  before insert or update of identity_data on auth.identities
  for each row execute function public.keep_minimal_identity_data();

-- Rows from before this migration (none had a provider's profile: sign-in
-- was by emailed code only).
update auth.users set raw_user_meta_data = raw_user_meta_data where raw_user_meta_data is not null;
update auth.identities set identity_data = identity_data;
