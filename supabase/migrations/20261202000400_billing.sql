-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Billing, account deletion log and maintenance helpers (phase 2b).
-- The contract is docs/billing-contract.md; notes are in supabase/README.md.
--
-- One flag decides everything: app_config.billing_enabled, default false.
-- With it off (every self-hosted copy) nothing here ever refuses a write.
-- With it on, an account without a subscription keeps full read, edit,
-- export and delete of what it has; only two things are refused, both with
-- SQLSTATE PT402 (PostgREST answers HTTP 402):
--   * creating a canvas, or taking one out of the Trash, beyond
--     free_max_canvases                      -> message plan_limit_canvases
--   * recording a NEW image file beyond free_max_bytes
--                                            -> message plan_limit_bytes
--
-- Clients read app_config and their own subscriptions rows and call
-- get_billing_state(). Everything else is for the server routes
-- (service_role) only.

-- ---------------------------------------------------------------------------
-- app_config: one row
-- ---------------------------------------------------------------------------

create table public.app_config (
  -- Always true: the primary key and the check allow exactly one row.
  id                 boolean primary key default true check (id),
  billing_enabled    boolean not null default false,
  -- Free-tier limits; null = unlimited.
  free_max_canvases  integer default 3 check (free_max_canvases >= 0),
  free_max_bytes     bigint default null check (free_max_bytes >= 0),
  updated_at         timestamptz not null default now()
);

insert into public.app_config (id) values (true);

create trigger app_config_updated_at
  before update on public.app_config
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- subscriptions: what each store says an account has paid for
-- ---------------------------------------------------------------------------

create table public.subscriptions (
  source              text not null check (source in ('apple', 'stripe', 'manual')),
  -- Stripe subscription id / Apple originalTransactionId / free text.
  external_id         text not null,
  -- Null: an Apple purchase that is not linked to an account yet.
  user_id             uuid references auth.users (id) on delete cascade,
  product_id          text not null,
  status              text not null
                      check (status in ('active', 'grace', 'billing_retry', 'expired', 'revoked')),
  -- For 'grace' this is when the grace period ends. Null = no end.
  current_period_end  timestamptz,
  will_renew          boolean not null default false,
  -- 'production' | 'sandbox' | 'test'
  environment         text not null default 'production',
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  primary key (source, external_id)
);

create index subscriptions_user_idx on public.subscriptions (user_id);

create trigger subscriptions_updated_at
  before update on public.subscriptions
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- billing_customers, billing_events, billing_consents: server routes only
-- ---------------------------------------------------------------------------

create table public.billing_customers (
  user_id             uuid primary key references auth.users (id) on delete cascade,
  stripe_customer_id  text unique not null,
  created_at          timestamptz not null default now()
);

-- Webhook deliveries, for idempotency. `extract` is minimised: ids, status,
-- dates. Never an email, never the raw payload. Rows older than 30 days are
-- deleted by prune_operational_data().
create table public.billing_events (
  source        text not null check (source in ('apple', 'stripe', 'internal')),
  event_id      text not null,
  type          text not null,
  received_at   timestamptz not null default now(),
  -- Null: received, not finished; a redelivery is processed again.
  processed_at  timestamptz,
  extract       jsonb not null default '{}',
  primary key (source, event_id)
);

create index billing_events_received_idx on public.billing_events (received_at);

create table public.billing_consents (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users (id) on delete cascade,
  kind        text not null check (kind in ('immediate_start', 'withdrawal')),
  -- Checkout session id / subscription id.
  reference   text,
  created_at  timestamptz not null default now()
);

create index billing_consents_user_idx on public.billing_consents (user_id);

-- ---------------------------------------------------------------------------
-- account_deletions: which accounts were erased, and when
-- ---------------------------------------------------------------------------
--
-- No foreign key: the account is gone. The self-host kit reads exactly these
-- two columns to erase an account again after a restore from a backup
-- (selfhost/reapply-erasures.sh). Rows older than 35 days are deleted by
-- prune_operational_data().

create table public.account_deletions (
  user_id     uuid primary key,
  deleted_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- library_nodes.deleted_at: when the node went into the Trash
-- ---------------------------------------------------------------------------

alter table public.library_nodes add column deleted_at timestamptz;

-- Nodes already in the Trash: their last change is the best guess. The
-- updated_at trigger is off for this one statement so the rows do not look
-- changed to the clients.
alter table public.library_nodes disable trigger library_nodes_updated_at;
update public.library_nodes set deleted_at = updated_at where deleted;
alter table public.library_nodes enable trigger library_nodes_updated_at;

create index library_nodes_deleted_at_idx
  on public.library_nodes (deleted_at) where deleted;

-- Set when `deleted` becomes true, cleared when it becomes false, otherwise
-- kept. A client cannot choose the value; the service role and the database
-- owner can (maintenance, tests).
create function public.library_nodes_deleted_at()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
  v_client boolean := current_user in ('authenticated', 'anon');
begin
  if not new.deleted then
    new.deleted_at := null;
  elsif tg_op = 'INSERT' or not old.deleted then
    if v_client or new.deleted_at is null then
      new.deleted_at := now();
    end if;
  elsif v_client or new.deleted_at is null then
    new.deleted_at := coalesce(old.deleted_at, now());
  end if;
  return new;
end;
$$;

create trigger library_nodes_deleted_at
  before insert or update on public.library_nodes
  for each row execute function public.library_nodes_deleted_at();

-- ---------------------------------------------------------------------------
-- Row-level security and privileges
-- ---------------------------------------------------------------------------

alter table public.app_config        enable row level security;
alter table public.subscriptions     enable row level security;
alter table public.billing_customers enable row level security;
alter table public.billing_events    enable row level security;
alter table public.billing_consents  enable row level security;
alter table public.account_deletions enable row level security;

revoke all on public.app_config, public.subscriptions, public.billing_customers,
              public.billing_events, public.billing_consents,
              public.account_deletions
  from public, anon, authenticated;

-- Clients read the configuration and their own subscriptions; they write
-- none of these tables.
grant select on public.app_config    to authenticated;
grant select on public.subscriptions to authenticated;

grant all on public.app_config, public.subscriptions, public.billing_customers,
             public.billing_events, public.billing_consents,
             public.account_deletions
  to service_role;

create policy app_config_read on public.app_config
  for select to authenticated
  using (true);

create policy subscriptions_owner_read on public.subscriptions
  for select to authenticated
  using (user_id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- is_entitled: may this account go beyond the free limits?
-- ---------------------------------------------------------------------------
--
-- True when billing is disabled, or the account has a subscription that is
-- `active` or `grace` and whose period has not ended more than a day ago
-- (the slack covers a renewal notice that arrives late).

create function public.is_entitled(p_uid uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select not coalesce((select c.billing_enabled from public.app_config c where c.id), false)
      or exists (
        select 1
          from public.subscriptions s
         where s.user_id = p_uid
           and s.status in ('active', 'grace')
           and (s.current_period_end is null
                or s.current_period_end > now() - interval '1 day')
      )
$$;

-- ---------------------------------------------------------------------------
-- get_billing_state: everything a client shows about the plan, in one call
-- ---------------------------------------------------------------------------

create function public.get_billing_state()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_config public.app_config;
  v_sub    public.subscriptions;
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;

  select c.* into v_config from public.app_config c where c.id;

  -- The row that grants access (same rule as is_entitled) ...
  select s.* into v_sub
    from public.subscriptions s
   where s.user_id = v_uid
     and s.status in ('active', 'grace')
     and (s.current_period_end is null
          or s.current_period_end > now() - interval '1 day')
   order by (s.status = 'active') desc,
            s.current_period_end desc nulls first,
            s.created_at desc
   limit 1;

  -- ... else the newest row of the account.
  if not found then
    select s.* into v_sub
      from public.subscriptions s
     where s.user_id = v_uid
     order by s.created_at desc, s.updated_at desc
     limit 1;
  end if;

  return jsonb_build_object(
    'billing_enabled', coalesce(v_config.billing_enabled, false),
    'entitled',        public.is_entitled(v_uid),
    'source',          v_sub.source,
    'product_id',      v_sub.product_id,
    'status',          v_sub.status,
    'period_end',      v_sub.current_period_end,
    'will_renew',      coalesce(v_sub.will_renew, false),
    'trial_eligible',  not exists (
                         select 1 from public.subscriptions s where s.user_id = v_uid),
    'limits', jsonb_build_object(
      'max_canvases', v_config.free_max_canvases,
      'max_bytes',    v_config.free_max_bytes),
    'usage', jsonb_build_object(
      'canvases', (select count(*)
                     from public.library_nodes n
                    where n.owner_id = v_uid and n.kind = 'canvas' and not n.deleted),
      'bytes',    (select coalesce(sum(f.byte_size), 0)::bigint
                     from (select max(b.byte_size) as byte_size
                             from public.board_files b
                            where b.owner_id = v_uid
                            group by b.hash) f))
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Enforcement
-- ---------------------------------------------------------------------------
--
-- SECURITY DEFINER: the checks read app_config and subscriptions and count
-- the account's rows whatever the caller may see. Both return early, before
-- any lock or count, when billing is off, the limit is null or the account
-- is entitled. When they do count, a per-account advisory lock makes two
-- simultaneous requests take turns, so they cannot both slip under the cap.
--
-- A request that names another account as owner is passed through to
-- row-level security, which refuses it; the limit of that other account is
-- never revealed.

create function public.library_nodes_plan_limit()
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

  perform pg_advisory_xact_lock(hashtextextended('altu.plan:' || new.owner_id::text, 0));

  if (select count(*)
        from public.library_nodes n
       where n.owner_id = new.owner_id
         and n.kind = 'canvas'
         and not n.deleted
         and n.id <> new.id) >= v_max then
    raise exception 'plan_limit_canvases'
      using errcode = 'PT402',
            detail  = format('The free plan holds %s canvases.', v_max);
  end if;
  return new;
end;
$$;

create trigger library_nodes_plan_limit_insert
  before insert on public.library_nodes
  for each row when (new.kind = 'canvas' and not new.deleted)
  execute function public.library_nodes_plan_limit();

-- Taking a canvas out of the Trash. Folders are never checked: the clients
-- flag every node inside a trashed folder itself, so restoring one un-trashes
-- its canvases row by row and each of those is checked here.
create trigger library_nodes_plan_limit_restore
  before update on public.library_nodes
  for each row when (new.kind = 'canvas' and old.deleted and not new.deleted)
  execute function public.library_nodes_plan_limit();

create function public.board_files_plan_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_max bigint;
begin
  select c.free_max_bytes into v_max
    from public.app_config c
   where c.id and c.billing_enabled;
  if v_max is null then
    return new;
  end if;
  if v_uid is not null and new.owner_id is distinct from v_uid then
    return new;
  end if;
  -- A file the account already has costs nothing more (it is stored once).
  if exists (select 1 from public.board_files f
              where f.owner_id = new.owner_id and f.hash = new.hash) then
    return new;
  end if;
  if public.is_entitled(new.owner_id) then
    return new;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('altu.plan:' || new.owner_id::text, 0));

  if (select coalesce(sum(f.byte_size), 0)
        from (select max(b.byte_size) as byte_size
                from public.board_files b
               where b.owner_id = new.owner_id
               group by b.hash) f) + new.byte_size > v_max then
    raise exception 'plan_limit_bytes'
      using errcode = 'PT402',
            detail  = format('The free plan holds %s bytes of images.', v_max);
  end if;
  return new;
end;
$$;

create trigger board_files_plan_limit
  before insert on public.board_files
  for each row execute function public.board_files_plan_limit();

-- ---------------------------------------------------------------------------
-- purge_candidates: what the purge route may hard-delete from the Trash
-- ---------------------------------------------------------------------------
--
-- Nodes that have been in the Trash for more than p_days days: canvases
-- first (oldest first), then folders. A folder is listed only when NO row
-- has it as parent, deleted or not: a hard delete cascades to child rows,
-- and a live canvas moved into the folder from another device must never go
-- with it. A folder whose trashed canvases are purged in this round shows up
-- in the next one.
--
-- For each canvas the route calls unused_board_files(id) (it works for the
-- service role: it filters by the row's owner, not by the caller), deletes
-- those objects through the Storage API, then deletes the node.

create function public.purge_candidates(
  p_days  integer default 30,
  p_limit integer default 200
)
returns table (id uuid, owner_id uuid, kind text)
language sql
stable
security definer
set search_path = ''
as $$
  select n.id, n.owner_id, n.kind
    from public.library_nodes n
   where n.deleted
     and n.deleted_at < now() - make_interval(days => greatest(coalesce(p_days, 30), 0))
     and (n.kind = 'canvas'
          or not exists (select 1 from public.library_nodes c where c.parent_id = n.id))
   order by (n.kind = 'canvas') desc, n.deleted_at, n.id
   limit greatest(coalesce(p_limit, 200), 0)
$$;

-- ---------------------------------------------------------------------------
-- orphan_files: Storage objects nothing refers to any more
-- ---------------------------------------------------------------------------
--
-- A client that dies between "delete the rows" and "delete the objects", or
-- between "upload" and "record", leaves files behind. Lists the objects in
-- bucket `files` that are more than an hour old (the same gap as in
-- unused_board_files) and that neither a board_files row nor a live sticker
-- of the same account names. Only names of the form `{owner}/{hash}.{ext}`
-- are considered; anything else is left alone. Reads storage.objects, never
-- writes it: the route deletes the paths through the Storage API.

create function public.orphan_files(p_limit integer default 500)
returns table (path text)
language sql
stable
security definer
set search_path = ''
as $$
  select o.name
    from (
      select s.name, s.created_at,
             -- CASE, so the cast is only ever tried on a name that matched.
             case when s.name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{64}\.(jpg|png)$'
                  then substring(s.name from 1 for 36)::uuid end as owner_id,
             substring(s.name from 38 for 64) as hash
        from storage.objects s
       where s.bucket_id = 'files'
         and s.created_at < now() - interval '1 hour'
    ) o
   where o.owner_id is not null
     and not exists (
       select 1 from public.board_files f
        where f.owner_id = o.owner_id and f.hash = o.hash
     )
     and not exists (
       select 1 from public.stickers k
        where k.owner_id = o.owner_id
          and not k.deleted
          and k.file_hashes @> array[o.hash]
     )
   order by o.created_at, o.name
   limit greatest(coalesce(p_limit, 500), 0)
$$;

-- ---------------------------------------------------------------------------
-- prune_operational_data: data minimisation for logs
-- ---------------------------------------------------------------------------

create function public.prune_operational_data()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  delete from public.billing_events    where received_at < now() - interval '30 days';
  delete from public.account_deletions where deleted_at  < now() - interval '35 days';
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
-- Function privileges
-- ---------------------------------------------------------------------------

revoke all on function public.is_entitled(uuid)                  from public, anon, authenticated;
revoke all on function public.get_billing_state()                from public, anon;
revoke all on function public.purge_candidates(integer, integer) from public, anon, authenticated;
revoke all on function public.orphan_files(integer)              from public, anon, authenticated;
revoke all on function public.prune_operational_data()           from public, anon, authenticated;
revoke all on function public.library_nodes_deleted_at()         from public, anon, authenticated;
revoke all on function public.library_nodes_plan_limit()         from public, anon, authenticated;
revoke all on function public.board_files_plan_limit()           from public, anon, authenticated;

grant execute on function public.is_entitled(uuid)                  to service_role;
grant execute on function public.get_billing_state()                to authenticated, service_role;
grant execute on function public.purge_candidates(integer, integer) to service_role;
grant execute on function public.orphan_files(integer)              to service_role;
grant execute on function public.prune_operational_data()           to service_role;

-- ---------------------------------------------------------------------------
-- Daily prune with pg_cron, where there is one
-- ---------------------------------------------------------------------------
--
-- A database without pg_cron (or where this role may not create it) migrates
-- all the same: the purge route calls prune_operational_data() too.

do $$
begin
  create extension if not exists pg_cron;
  execute $job$
    select cron.schedule(
      'altu-draw-prune-operational-data',
      '23 3 * * *',
      'select public.prune_operational_data()')
  $job$;
exception when others then
  raise notice 'pg_cron is not available (%); prune_operational_data() is not scheduled here.', sqlerrm;
end;
$$;
