-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- 1. billing_consents outlive the account, pseudonymised (legal review
--    2026-12): the record that the withdrawal information was shown, that an
--    immediate start was asked for, or that the contract was withdrawn from,
--    is evidence the operator may need after the account is gone.
--
--    When the auth user is deleted, a row that names a Stripe subscription
--    is kept with `user_id` removed: what is left is the kind, the version
--    and details of what was shown, the times, and the Stripe subscription
--    id. No email, no account id, no checkout session id. A row without a
--    Stripe subscription (a checkout that was never completed) goes with
--    the account, as before. A kept row is deleted three years after the
--    account was (prune_operational_data).
--
-- 2. The text of the canvas limit's refusal: "The free plan allows 3 boards."

-- ---------------------------------------------------------------------------
-- billing_consents
-- ---------------------------------------------------------------------------

alter table public.billing_consents
  -- The Stripe subscription the row belongs to: set by the webhook when the
  -- checkout completes (matched on `reference`, the session id), and by the
  -- withdrawal route. Null until then.
  add column stripe_subscription_id text,
  -- When the account was deleted and the row lost its `user_id`.
  add column detached_at timestamptz,
  alter column user_id drop not null;

alter table public.billing_consents
  drop constraint billing_consents_user_id_fkey;

alter table public.billing_consents
  add constraint billing_consents_user_id_fkey
    foreign key (user_id) references auth.users (id) on delete set null,
  -- A row is an account's, or a detached one with the time it was detached.
  add constraint billing_consents_owner_check
    check (user_id is not null or detached_at is not null);

create index billing_consents_reference_idx on public.billing_consents (reference);
create index billing_consents_detached_idx  on public.billing_consents (detached_at)
  where user_id is null;

-- The account is going (the foreign key sets user_id to null): strip what
-- pointed at it. The checkout session id goes too; the subscription id is
-- the one identifier that stays.
create function public.billing_consents_detach()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.detached_at := coalesce(new.detached_at, now());
  new.reference   := null;
  return new;
end;
$$;

create trigger billing_consents_detach
before update of user_id on public.billing_consents
for each row
when (old.user_id is not null and new.user_id is null)
execute function public.billing_consents_detach();

-- A detached row without a Stripe subscription is evidence of nothing that
-- happened: it goes with the account.
create function public.billing_consents_drop_unlinked()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.billing_consents c where c.id = new.id;
  return null;
end;
$$;

create trigger billing_consents_drop_unlinked
after update of user_id on public.billing_consents
for each row
when (new.user_id is null and new.stripe_subscription_id is null)
execute function public.billing_consents_drop_unlinked();

revoke all on function public.billing_consents_detach()        from public, anon, authenticated;
revoke all on function public.billing_consents_drop_unlinked() from public, anon, authenticated;

comment on table public.billing_consents is
  'Consent and information records of purchases. Kept after the account is deleted, without user_id, under the Stripe subscription id, for three years (prune_operational_data). Server routes only.';

-- ---------------------------------------------------------------------------
-- prune_operational_data: also the detached consent records, after 3 years
-- ---------------------------------------------------------------------------

create or replace function public.prune_operational_data()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.billing_events    where received_at < now() - interval '30 days';
  delete from public.account_deletions where deleted_at  < now() - interval '35 days';
  delete from public.billing_consents
   where user_id is null
     and (detached_at < now() - interval '3 years' or stripe_subscription_id is null);
  -- The sign-in log belongs to the Auth service. A database where this role
  -- may not touch it (or where it does not exist) still prunes the rest.
  begin
    delete from auth.audit_log_entries where created_at < now() - interval '30 days';
  exception when undefined_table or insufficient_privilege then
    raise notice 'prune_operational_data: auth.audit_log_entries not pruned (%)', sqlerrm;
  end;
end;
$$;

-- ---------------------------------------------------------------------------
-- The canvas limit's refusal says "allows" (the same word as the app's texts)
-- ---------------------------------------------------------------------------

create or replace function public.library_nodes_plan_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_max integer;
begin
  select c.free_max_canvases into v_max
    from public.app_config c
   where c.id and c.billing_enabled;
  if v_max is null then
    return new;
  end if;
  if v_uid is not null and new.owner_id is distinct from v_uid then
    return new;
  end if;
  -- A retry of an insert that already arrived (`on conflict do nothing` from
  -- the outbox): this trigger runs before the conflict is seen, so it has to
  -- let the existing id through itself.
  if tg_op = 'INSERT'
     and exists (select 1 from public.library_nodes n where n.id = new.id) then
    return new;
  end if;
  if public.is_entitled(new.owner_id) then
    return new;
  end if;
  if tg_op = 'INSERT' and public.legacy_import_open(new.owner_id) then
    return new;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('altu.plan:' || new.owner_id::text, 0));

  if (select count(*)
        from public.library_nodes n
       where n.owner_id = new.owner_id
         and n.kind = 'canvas'
         and not n.deleted
         and n.id <> new.id) >= v_max then
    raise exception 'plan_limit_canvases'
      using errcode = 'PT402',
            detail  = format('The free plan allows %s boards.', v_max);
  end if;
  return new;
end;
$$;
