-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Read-only canvases on the free plan (phase 2c).
-- The contract is docs/billing-contract.md; notes are in supabase/README.md.
--
-- The rule. When an account stops being entitled (its subscription or trial
-- ends, a manual grant ends, billing is switched on) while it has MORE live
-- canvases than free_max_canvases, the free_max_canvases most recently
-- edited live canvases stay editable and every other canvas of the account
-- becomes read-only: it can still be opened, exported, moved and deleted;
-- its content and its name cannot be changed.
--
--   * The set is FROZEN: it is chosen once, when the account is first seen
--     "not entitled and over the limit", and kept in plan_locks.editable.
--     It never rolls and the account cannot change it.
--   * Moving an editable canvas to the Trash does not make a read-only one
--     editable.
--   * When the account is down to free_max_canvases live canvases or fewer
--     (the Trash does not count), the freeze ends: every canvas is editable
--     again, the ones in the Trash too. Taking one out of the Trash is
--     refused while the account is at the limit (20261202000400), so a
--     frozen account can never restore anything, and an account that is not
--     frozen never has more live canvases than the limit.
--   * An entitled account (or billing switched off) has no freeze. The next
--     time it stops being entitled the set is chosen afresh.
--   * With billing off (every self-hosted copy) nothing is ever read-only.
--
-- Refused writes raise SQLSTATE PT403 (PostgREST: HTTP 403), message
-- `board_read_only`: append_patch(_b64), compact_board(_b64) and a change of
-- a canvas's name.
--
-- Nothing here depends on a webhook arriving on time: apply_plan_lock() runs
-- from a trigger on every change of `subscriptions`, and lazily from
-- get_billing_state(), from every write attempt by an account that is not
-- entitled, from moving a canvas to the Trash, and from the daily
-- maintenance route (apply_plan_locks()). Every write path applies it
-- BEFORE writing, so no edit can land between the end of the subscription
-- and the freeze: "most recently edited when the freeze is applied" is
-- "most recently edited when Plus ended".

-- ---------------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------------

-- When the content last changed (append_patch); null = never drawn on.
-- Compaction does not count as an edit.
alter table public.boards add column edited_at timestamptz;
alter table public.boards add column read_only boolean not null default false;

-- Boards that already have content: their last change is the best guess.
update public.boards
   set edited_at = updated_at
 where head_seq > 0 or snapshot is not null;

create index boards_read_only_idx on public.boards (owner_id) where read_only;

-- One row per account that is frozen right now.
create table public.plan_locks (
  user_id     uuid primary key references auth.users (id) on delete cascade,
  -- When the freeze was applied.
  frozen_at   timestamptz not null default clock_timestamp(),
  -- When the account stopped being entitled, as closely as the data says:
  -- the end of the last subscription period plus the one-day slack, or the
  -- moment a store reported the end; frozen_at when there never was one.
  lapsed_at   timestamptz not null,
  -- The canvases that stayed editable. Fixed for as long as the row lives.
  editable    uuid[] not null
);

-- The one-time import of what a device held before accounts
-- (web/src/app/_lib/store/legacy.ts). While an account's window is open
-- (24 hours from its start, or until the client says it is done) the canvas
-- limit does not refuse new canvases and no freeze is started, so every old
-- canvas arrives with its content; then the rule applies. One window per
-- account, ever.
create table public.legacy_imports (
  user_id      uuid primary key references auth.users (id) on delete cascade,
  started_at   timestamptz not null default now(),
  finished_at  timestamptz
);

alter table public.plan_locks     enable row level security;
alter table public.legacy_imports enable row level security;

revoke all on public.plan_locks, public.legacy_imports from public, anon, authenticated;
grant all on public.plan_locks, public.legacy_imports to service_role;

create function public.legacy_import_open(p_uid uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.legacy_imports i
     where i.user_id = p_uid
       and i.finished_at is null
       and i.started_at > now() - interval '24 hours')
$$;

-- ---------------------------------------------------------------------------
-- apply_plan_lock: bring one account's freeze in line with its plan
-- ---------------------------------------------------------------------------
--
-- Idempotent. Returns whether the account is frozen afterwards.
--
--   entitled, or no canvas limit        -> end the freeze, if there is one
--   frozen, live canvases <= limit      -> end the freeze
--   frozen, a canvas outside the set    -> make that canvas read-only
--   not frozen, live canvases > limit   -> freeze: keep the `limit` most
--                                          recently edited live canvases
--
-- "Most recently edited": boards.edited_at, or boards.created_at for a
-- canvas never drawn on; ties go to the canvas created later
-- (library_nodes.created_at), then to the higher id.
--
-- The first pass only reads. When there is something to do it takes the
-- account's advisory lock (the one the limit triggers use) and looks again.
-- Callers take no row lock on `boards` before calling, so two requests
-- always lock in the same order.

create function public.apply_plan_lock(p_uid uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_max      integer;
  v_lock     public.plan_locks;
  v_frozen   boolean;
  v_live     integer;
  v_action   text;
  v_lapsed   timestamptz;
  v_editable uuid[];
begin
  if p_uid is null then
    return false;
  end if;

  for v_pass in 1..2 loop
    v_action := null;
    select c.free_max_canvases into v_max from public.app_config c where c.id;
    select l.* into v_lock from public.plan_locks l where l.user_id = p_uid;
    v_frozen := found;

    if v_max is null or public.is_entitled(p_uid) then
      if not v_frozen then
        return false;
      end if;
      v_action := 'end';
    else
      select count(*) into v_live
        from public.library_nodes n
       where n.owner_id = p_uid and n.kind = 'canvas' and not n.deleted;

      if v_frozen then
        if v_live <= v_max then
          v_action := 'end';
        elsif not public.legacy_import_open(p_uid)
              and exists (select 1 from public.boards b
                           where b.owner_id = p_uid
                             and not b.read_only
                             and b.id <> all (v_lock.editable)) then
          v_action := 'extend';
        else
          return true;
        end if;
      else
        if v_live <= v_max
           or public.legacy_import_open(p_uid)
           -- The account is being deleted: nothing to freeze.
           or not exists (select 1 from auth.users u where u.id = p_uid) then
          return false;
        end if;
        v_action := 'freeze';
      end if;
    end if;

    exit when v_pass = 2;
    perform pg_advisory_xact_lock(hashtextextended('altu.plan:' || p_uid::text, 0));
  end loop;

  if v_action = 'end' then
    delete from public.plan_locks l where l.user_id = p_uid;
    update public.boards b set read_only = false
     where b.owner_id = p_uid and b.read_only;
    return false;
  end if;

  if v_action = 'extend' then
    update public.boards b set read_only = true
     where b.owner_id = p_uid and not b.read_only and b.id <> all (v_lock.editable);
    return true;
  end if;

  -- Freeze.
  select least(clock_timestamp(), max(
           case when s.status in ('active', 'grace')
                then s.current_period_end + interval '1 day'
                else least(coalesce(s.current_period_end, s.updated_at), s.updated_at)
           end))
    into v_lapsed
    from public.subscriptions s
   where s.user_id = p_uid;

  select coalesce(array_agg(k.id), '{}')
    into v_editable
    from (
      select b.id
        from public.boards b
        join public.library_nodes n on n.id = b.id
       where b.owner_id = p_uid and n.kind = 'canvas' and not n.deleted
       order by coalesce(b.edited_at, b.created_at) desc, n.created_at desc, b.id desc
       limit v_max
    ) k;

  insert into public.plan_locks (user_id, frozen_at, lapsed_at, editable)
  values (p_uid, clock_timestamp(), coalesce(v_lapsed, clock_timestamp()), v_editable);

  update public.boards b set read_only = true
   where b.owner_id = p_uid and not b.read_only and b.id <> all (v_editable);

  return true;
end;
$$;

-- ---------------------------------------------------------------------------
-- apply_plan_locks: the daily sweep (maintenance route)
-- ---------------------------------------------------------------------------
--
-- Runs apply_plan_lock for every account whose state may be stale: frozen
-- accounts (re-subscribed, or down to the limit), and accounts with more
-- live canvases than the limit that are not frozen. Returns how many
-- accounts it looked at.

create function public.apply_plan_locks(p_limit integer default 1000)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_max   integer;
  v_on    boolean;
  v_count integer := 0;
  v_uid   uuid;
begin
  select c.billing_enabled, c.free_max_canvases into v_on, v_max
    from public.app_config c where c.id;

  for v_uid in
    select l.user_id from public.plan_locks l
    union
    select n.owner_id
      from public.library_nodes n
     where coalesce(v_on, false) and v_max is not null
       and n.kind = 'canvas' and not n.deleted
     group by n.owner_id
    having count(*) > v_max
     limit greatest(coalesce(p_limit, 1000), 0)
  loop
    perform public.apply_plan_lock(v_uid);
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- ---------------------------------------------------------------------------
-- Where it is applied
-- ---------------------------------------------------------------------------

-- Every change of a subscription row: the webhook and notification routes
-- write `subscriptions`, so each status change applies the rule in the same
-- transaction, whichever route (or person) made it.
create function public.subscriptions_plan_lock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op <> 'INSERT' then
    perform public.apply_plan_lock(old.user_id);
  end if;
  if tg_op <> 'DELETE' and (tg_op = 'INSERT' or new.user_id is distinct from old.user_id) then
    perform public.apply_plan_lock(new.user_id);
  end if;
  return null;
end;
$$;

create trigger subscriptions_plan_lock
  after insert or update or delete on public.subscriptions
  for each row execute function public.subscriptions_plan_lock();

-- Billing switched off: nothing is read-only any more, for anyone.
create function public.app_config_plan_lock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- A WHERE clause: the API roles run with safeupdate.
  delete from public.plan_locks where true;
  update public.boards set read_only = false where read_only;
  return null;
end;
$$;

create trigger app_config_plan_lock
  after update on public.app_config
  for each row when (old.billing_enabled and not new.billing_enabled)
  execute function public.app_config_plan_lock();

-- A canvas's name cannot change while it is read-only. Moving it to another
-- folder, reordering it and moving it to the Trash stay allowed. Before the
-- row changes the rule is applied (a freeze that is due is chosen among the
-- canvases as they were); after a move to the Trash it is applied again
-- (the account may be down to the limit).
create function public.library_nodes_plan_lock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_when = 'AFTER' then
    perform public.apply_plan_lock(new.owner_id);
    return null;
  end if;
  if not coalesce((select c.billing_enabled from public.app_config c where c.id), false)
     and not exists (select 1 from public.plan_locks l where l.user_id = new.owner_id) then
    return new;
  end if;
  perform public.apply_plan_lock(new.owner_id);
  if new.name is distinct from old.name
     and exists (select 1 from public.boards b where b.id = new.id and b.read_only) then
    raise exception 'board_read_only'
      using errcode = 'PT403',
            detail  = 'This board is read-only on the free plan.';
  end if;
  return new;
end;
$$;

create trigger library_nodes_plan_lock_before
  before update on public.library_nodes
  for each row when (new.kind = 'canvas'
                     and (new.name is distinct from old.name
                          or (new.deleted and not old.deleted)))
  execute function public.library_nodes_plan_lock();

create trigger library_nodes_plan_lock_after
  after update on public.library_nodes
  for each row when (new.kind = 'canvas' and new.deleted and not old.deleted)
  execute function public.library_nodes_plan_lock();

-- ---------------------------------------------------------------------------
-- The canvas limit lets the legacy import through
-- ---------------------------------------------------------------------------
--
-- As in 20261202000400, plus one early return: an account whose legacy
-- import window is open may create canvases beyond the limit.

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
            detail  = format('The free plan holds %s boards.', v_max);
  end if;
  return new;
end;
$$;

-- Open the account's import window. Returns when it closes; null when the
-- account has had its window (it is not opened twice).
create function public.legacy_import_begin()
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.legacy_imports;
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  insert into public.legacy_imports (user_id) values (v_uid)
  on conflict (user_id) do nothing;
  select i.* into v_row from public.legacy_imports i where i.user_id = v_uid;
  if v_row.finished_at is not null or v_row.started_at <= now() - interval '24 hours' then
    return null;
  end if;
  return v_row.started_at + interval '24 hours';
end;
$$;

-- The import has been sent: close the window and apply the rule.
create function public.legacy_import_end()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  update public.legacy_imports i
     set finished_at = now()
   where i.user_id = v_uid and i.finished_at is null;
  perform public.apply_plan_lock(v_uid);
end;
$$;

-- ---------------------------------------------------------------------------
-- append_patch and compact_board refuse a read-only board
-- ---------------------------------------------------------------------------
--
-- As in 20261202000000, plus: the rule is applied for the board's owner
-- BEFORE the board row is locked, a read-only board raises PT403, and a
-- stored patch stamps boards.edited_at. A retry of a patch that already
-- arrived is still answered with its number, read-only or not.

create or replace function public.append_patch(
  p_board_id uuid,
  p_patch_id uuid,
  p_body     bytea
)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid       uuid := auth.uid();
  v_owner     uuid;
  v_head      bigint;
  v_seq       bigint;
  v_read_only boolean;
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_board_id is null or p_patch_id is null or p_body is null then
    raise exception 'board id, patch id and body are required'
      using errcode = '22004';
  end if;
  if octet_length(p_body) > 16 * 1024 * 1024 then
    raise exception 'patch body too large' using errcode = '54000';
  end if;

  -- Only for the caller's own account, and before any row lock.
  perform public.apply_plan_lock(v_uid);

  select b.owner_id, b.head_seq, b.read_only
    into v_owner, v_head, v_read_only
    from public.boards b
   where b.id = p_board_id
     for update;

  if not found or v_owner <> v_uid then
    raise exception 'board not found' using errcode = 'P0002';
  end if;

  -- A retry of a save that already arrived: same number, nothing stored.
  select p.seq into v_seq
    from public.board_patches p
   where p.board_id = p_board_id and p.patch_id = p_patch_id;
  if found then
    return v_seq;
  end if;

  if v_read_only then
    raise exception 'board_read_only'
      using errcode = 'PT403',
            detail  = 'This board is read-only on the free plan.';
  end if;

  v_seq := v_head + 1;

  insert into public.board_patches (board_id, seq, owner_id, patch_id, body)
  values (p_board_id, v_seq, v_owner, p_patch_id, p_body);

  update public.boards
     set head_seq    = v_seq,
         patch_bytes = patch_bytes + octet_length(p_body),
         updated_at  = now(),
         edited_at   = clock_timestamp()
   where id = p_board_id;

  return v_seq;
end;
$$;

create or replace function public.compact_board(
  p_board_id uuid,
  p_snapshot bytea,
  p_seq      bigint
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid          uuid := auth.uid();
  v_owner        uuid;
  v_head         bigint;
  v_snapshot_seq bigint;
  v_read_only    boolean;
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_board_id is null or p_snapshot is null or p_seq is null then
    raise exception 'board id, snapshot and seq are required'
      using errcode = '22004';
  end if;
  if octet_length(p_snapshot) > 256 * 1024 * 1024 then
    raise exception 'snapshot too large' using errcode = '54000';
  end if;

  perform public.apply_plan_lock(v_uid);

  select b.owner_id, b.head_seq, b.snapshot_seq, b.read_only
    into v_owner, v_head, v_snapshot_seq, v_read_only
    from public.boards b
   where b.id = p_board_id
     for update;

  if not found or v_owner <> v_uid then
    raise exception 'board not found' using errcode = 'P0002';
  end if;
  if v_read_only then
    raise exception 'board_read_only'
      using errcode = 'PT403',
            detail  = 'This board is read-only on the free plan.';
  end if;
  if p_seq > v_head then
    raise exception 'seq % is beyond the newest patch %', p_seq, v_head
      using errcode = '22023';
  end if;
  if p_seq <= v_snapshot_seq then
    return false;
  end if;

  delete from public.board_patches p
   where p.board_id = p_board_id and p.seq <= p_seq;

  update public.boards b
     set snapshot     = p_snapshot,
         snapshot_seq = p_seq,
         patch_bytes  = coalesce((
           select sum(octet_length(p.body))
             from public.board_patches p
            where p.board_id = p_board_id
         ), 0),
         updated_at   = now()
   where b.id = p_board_id;

  return true;
end;
$$;

-- ---------------------------------------------------------------------------
-- get_billing_state: applies the rule, and says which canvases are read-only
-- ---------------------------------------------------------------------------
--
-- No longer STABLE: it may write (the lazy freeze). Two new keys:
--   read_only_canvases  ids of the account's read-only canvases, the ones in
--                       the Trash included; [] when there are none
--   frozen_at           when the set was chosen; null when not frozen

create or replace function public.get_billing_state()
returns jsonb
language plpgsql
volatile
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

  perform public.apply_plan_lock(v_uid);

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
                            group by b.hash) f)),
    'read_only_canvases', (select coalesce(jsonb_agg(b.id order by b.id), '[]'::jsonb)
                             from public.boards b
                            where b.owner_id = v_uid and b.read_only),
    'frozen_at',          (select l.frozen_at from public.plan_locks l where l.user_id = v_uid)
  );
end;
$$;

comment on column public.app_config.free_max_bytes is 'Do not set for the hosted service without first updating terms §3 (lapse paragraph) and the pre-purchase/landing text, per ALTU DRAW LAWYER.';

-- ---------------------------------------------------------------------------
-- Function privileges
-- ---------------------------------------------------------------------------

revoke all on function public.apply_plan_lock(uuid)        from public, anon, authenticated;
revoke all on function public.apply_plan_locks(integer)    from public, anon, authenticated;
revoke all on function public.legacy_import_open(uuid)     from public, anon, authenticated;
revoke all on function public.legacy_import_begin()        from public, anon;
revoke all on function public.legacy_import_end()          from public, anon;
revoke all on function public.subscriptions_plan_lock()    from public, anon, authenticated;
revoke all on function public.app_config_plan_lock()       from public, anon, authenticated;
revoke all on function public.library_nodes_plan_lock()    from public, anon, authenticated;

grant execute on function public.apply_plan_lock(uuid)     to service_role;
grant execute on function public.apply_plan_locks(integer) to service_role;
grant execute on function public.legacy_import_begin()     to authenticated, service_role;
grant execute on function public.legacy_import_end()       to authenticated, service_role;
