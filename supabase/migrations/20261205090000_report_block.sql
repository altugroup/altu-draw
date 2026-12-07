-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Reporting and blocking (App Store guideline 1.2). The contract is
-- spec/collaboration.md §13.
--
-- What this adds:
--   * abuse_reports    reports of boards, comments and people; insert only
--                      for clients (RLS), at most 20 per reporter in 24 h,
--                      kept 12 months (prune_operational_data)
--   * user_blocks      who blocked whom; read and delete own rows
--   * block_user, unblock_user, blocked_users
--   * redeem_invites, invite_to_node, open_node_link and shared_with_me
--     honour blocks (§13.2 step 4); nothing else about them changes

-- ---------------------------------------------------------------------------
-- abuse_reports (§13.1, §13.3)
-- ---------------------------------------------------------------------------

create table public.abuse_reports (
  id               uuid primary key default gen_random_uuid(),
  -- The account that sent it; null once that account is deleted.
  reporter_id      uuid default auth.uid()
                   references auth.users (id) on delete set null,
  -- No foreign key: the report outlives the board it is about.
  board_id         uuid null,
  -- A comment's item id (Report comment).
  item_id          text null check (item_id is null or char_length(item_id) between 1 and 64),
  reported_user_id uuid null references auth.users (id) on delete set null,
  reason           text not null
                   check (reason in ('spam', 'harassment', 'sexual', 'violence', 'illegal', 'other')),
  details          text null check (details is null or char_length(details) <= 1000),
  created_at       timestamptz not null default now(),
  status           text not null default 'open'
                   check (status in ('open', 'reviewing', 'actioned', 'dismissed'))
);

create index abuse_reports_reporter_created on public.abuse_reports (reporter_id, created_at);
create index abuse_reports_open on public.abuse_reports (created_at) where status = 'open';

comment on table public.abuse_reports is
  'Reports of shared boards, comments and people (spec/collaboration.md §13.1). Clients insert only; the service role reviews. Kept 12 months (prune_operational_data).';

alter table public.abuse_reports enable row level security;
revoke all on public.abuse_reports from public, anon, authenticated;
-- Clients name what they report; id, reporter, time and status are the server's.
grant insert (board_id, item_id, reported_user_id, reason, details)
  on public.abuse_reports to authenticated;
grant all on public.abuse_reports to service_role;

create policy abuse_reports_insert on public.abuse_reports
  for insert to authenticated
  with check (
    reporter_id = (select auth.uid())
    and board_id is not null
    and public.can_read_board(board_id)
    and reported_user_id is distinct from (select auth.uid())
  );

-- At most 20 reports per reporter in 24 hours.
create function public.abuse_reports_rate_limit()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.reporter_id is null then
    return new;
  end if;
  if (select count(*) from public.abuse_reports r
       where r.reporter_id = new.reporter_id
         and r.created_at > now() - interval '24 hours') >= 20 then
    raise exception 'report_rate_limited'
      using errcode = 'PT429', detail = 'Too many reports in 24 hours.';
  end if;
  return new;
end;
$$;

create trigger abuse_reports_rate_limit
  before insert on public.abuse_reports
  for each row execute function public.abuse_reports_rate_limit();

-- ---------------------------------------------------------------------------
-- user_blocks (§13.2, §13.3)
-- ---------------------------------------------------------------------------

create table public.user_blocks (
  blocker_id uuid not null references auth.users (id) on delete cascade,
  blocked_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);

create index user_blocks_blocked on public.user_blocks (blocked_id);

alter table public.user_blocks enable row level security;
revoke all on public.user_blocks from public, anon, authenticated;
grant select, delete on public.user_blocks to authenticated;
grant all on public.user_blocks to service_role;

create policy user_blocks_own_read on public.user_blocks
  for select to authenticated
  using (blocker_id = (select auth.uid()));
create policy user_blocks_own_delete on public.user_blocks
  for delete to authenticated
  using (blocker_id = (select auth.uid()));

-- Whether a blocked b.
create function public.has_blocked(p_a uuid, p_b uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.user_blocks b
                  where b.blocker_id = p_a and b.blocked_id = p_b)
$$;

create function public.block_user(p_user uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid   uuid := auth.uid();
  v_email text;
  v_node  uuid;
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_user is null then
    raise exception 'user id is required' using errcode = '22004';
  end if;
  if p_user = v_uid then
    raise exception 'cannot block yourself' using errcode = '22023';
  end if;
  select public.normalise_email(u.email) into v_email from auth.users u where u.id = p_user;
  if not found then
    raise exception 'not found' using errcode = 'P0002';
  end if;

  insert into public.user_blocks (blocker_id, blocked_id)
  values (v_uid, p_user)
  on conflict do nothing;

  -- The caller leaves everything the blocked person owns.
  for v_node in
    delete from public.node_members m
     using public.library_nodes n
     where n.id = m.node_id and n.owner_id = p_user and m.user_id = v_uid
    returning m.node_id
  loop
    perform public.rotate_board_epochs(v_node);
  end loop;

  -- The blocked person is removed from everything the caller owns.
  for v_node in
    delete from public.node_members m
     using public.library_nodes n
     where n.id = m.node_id and n.owner_id = v_uid and m.user_id = p_user
    returning m.node_id
  loop
    perform public.rotate_board_epochs(v_node);
  end loop;

  -- The caller's pending invites to their address.
  if v_email is not null then
    update public.node_invites i
       set cancelled_at = now()
      from public.library_nodes n
     where n.id = i.node_id and n.owner_id = v_uid
       and i.email_normalised = v_email
       and i.accepted_at is null and i.cancelled_at is null;
  end if;
end;
$$;

create function public.unblock_user(p_user uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_user is null then
    raise exception 'user id is required' using errcode = '22004';
  end if;
  delete from public.user_blocks b where b.blocker_id = auth.uid() and b.blocked_id = p_user;
end;
$$;

create function public.blocked_users()
returns table (user_id uuid, display_name text, colour smallint, blocked_at timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  return query
  select b.blocked_id, p.display_name, p.colour, b.created_at
    from public.user_blocks b
    left join public.profiles p on p.user_id = b.blocked_id
   where b.blocker_id = auth.uid()
   order by b.created_at desc, b.blocked_id;
end;
$$;

-- ---------------------------------------------------------------------------
-- The sharing functions honour blocks (§13.2 step 4)
-- ---------------------------------------------------------------------------

-- As in 20261204053500_collaboration.sql, plus: invites on nodes owned by
-- someone the caller blocked are skipped (they stay pending and expire).
create or replace function public.redeem_invites()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid   uuid := auth.uid();
  v_email text;
  v_inv   record;
  v_count integer := 0;
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if not coalesce((select c.sharing_enabled from public.app_config c where c.id), false) then
    return 0;
  end if;

  select public.normalise_email(u.email) into v_email
    from auth.users u
   where u.id = v_uid and u.email_confirmed_at is not null;
  if v_email is null then
    return 0;
  end if;

  for v_inv in
    select i.id, i.node_id, i.role, i.invited_by
      from public.node_invites i
      join public.library_nodes n on n.id = i.node_id
     where i.email_normalised = v_email
       and i.accepted_at is null and i.cancelled_at is null
       and i.expires_at > now()
       and not n.deleted
       and n.owner_id <> v_uid
       and public.sharing_active(n.owner_id)
       and not public.has_blocked(v_uid, n.owner_id)
       and not public.has_blocked(v_uid, i.invited_by)
     order by i.created_at
       for update of i
  loop
    insert into public.node_members (node_id, user_id, role, source, added_by, invite_id)
    values (v_inv.node_id, v_uid, v_inv.role, 'email', v_inv.invited_by, v_inv.id)
    on conflict (node_id, user_id) do update
      set role      = case when public.node_members.role = 'editor' or excluded.role = 'editor'
                           then 'editor' else 'viewer' end,
          source    = 'email',
          invite_id = excluded.invite_id;
    update public.node_invites
       set accepted_at = now(), accepted_by = v_uid
     where id = v_inv.id;
    v_count := v_count + 1;
  end loop;
  return v_count;
end;
$$;

-- As in 20261204053500_collaboration.sql, plus: an account that blocked the
-- inviter is treated like an address without an account (a pending invite,
-- the same answer).
create or replace function public.invite_to_node(p_node uuid, p_email text, p_role text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_node    public.library_nodes;
  v_email   text;
  v_config  public.app_config;
  v_target  uuid;
  v_invite  uuid;
  v_member  public.node_members;
  v_new     text;
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_node is null or p_email is null or p_role is null then
    raise exception 'node, email and role are required' using errcode = '22004';
  end if;
  v_node := public.owned_node(p_node);

  v_email := public.normalise_email(p_email);
  if v_email is null or p_role not in ('editor', 'viewer') then
    raise exception 'malformed address or role' using errcode = '22023';
  end if;
  if not exists (select 1 from public.profiles p where p.user_id = v_uid) then
    raise exception 'profile_required'
      using errcode = 'PT428', detail = 'Choose how others see you first.';
  end if;
  select c.* into v_config from public.app_config c where c.id;
  if not coalesce(v_config.sharing_enabled, false) then
    raise exception 'sharing_disabled'
      using errcode = 'PT403', detail = 'Sharing is not available on this service.';
  end if;
  if not public.is_entitled(v_uid) then
    raise exception 'plan_required_sharing'
      using errcode = 'PT402', detail = 'Sharing needs Altu Draw Plus.';
  end if;

  -- The owner's own address: the same answer, nothing done.
  if exists (select 1 from auth.users u
              where u.id = v_uid and public.normalise_email(u.email) = v_email) then
    return jsonb_build_object('inviteId', gen_random_uuid(), 'status', 'invited');
  end if;

  -- Serialises the count of this node.
  perform 1 from public.library_nodes n where n.id = p_node for update;

  select u.id into v_target
    from auth.users u
   where u.email = v_email
     and u.email_confirmed_at is not null
     and u.deleted_at is null
   limit 1;

  -- Someone who blocked the inviter: as if the address had no account.
  if v_target is not null and public.has_blocked(v_target, v_uid) then
    v_target := null;
  end if;

  -- Someone new on the node takes a place.
  if not exists (select 1 from public.node_members m
                  where m.node_id = p_node and m.user_id = v_target)
     and not exists (select 1 from public.node_invites i
                      where i.node_id = p_node and i.email_normalised = v_email
                        and i.accepted_at is null and i.cancelled_at is null
                        and i.expires_at > now())
     and v_config.share_max_members is not null
     and public.node_people_count(p_node) >= v_config.share_max_members then
    raise exception 'board_full'
      using errcode = 'PT409',
            detail  = format('It already has %s people.', v_config.share_max_members);
  end if;

  if v_config.share_max_invites_per_day is not null
     and (select count(*) from public.node_invites i
           where i.invited_by = v_uid
             and i.created_at > now() - interval '24 hours') >= v_config.share_max_invites_per_day then
    raise exception 'invite_rate_limited'
      using errcode = 'PT429', detail = 'Too many invites in 24 hours.';
  end if;

  -- The open invite of this address (pending, or expired), if any.
  select i.id into v_invite
    from public.node_invites i
   where i.node_id = p_node and i.email_normalised = v_email
     and i.accepted_at is null and i.cancelled_at is null
     for update;

  if v_target is null then
    if v_invite is null then
      insert into public.node_invites (node_id, email_normalised, role, invited_by)
      values (p_node, v_email, p_role, v_uid)
      returning id into v_invite;
    else
      update public.node_invites
         set role = p_role, expires_at = now() + interval '30 days', invited_by = v_uid
       where id = v_invite;
    end if;
    return jsonb_build_object('inviteId', v_invite, 'status', 'invited');
  end if;

  -- An account with this verified address: a member row at once.
  if v_invite is null then
    insert into public.node_invites (node_id, email_normalised, role, invited_by,
                                     accepted_at, accepted_by)
    values (p_node, v_email, p_role, v_uid, now(), v_target)
    returning id into v_invite;
  else
    update public.node_invites
       set role = p_role, accepted_at = now(), accepted_by = v_target
     where id = v_invite;
  end if;

  select m.* into v_member from public.node_members m
   where m.node_id = p_node and m.user_id = v_target
     for update;
  if not found then
    insert into public.node_members (node_id, user_id, role, source, added_by, invite_id)
    values (p_node, v_target, p_role, 'email', v_uid, v_invite);
  else
    -- An email member is only raised; a link member becomes an email member
    -- with the invited role.
    v_new := case
               when v_member.source = 'link' then p_role
               when v_member.role = 'editor' or p_role = 'editor' then 'editor'
               else 'viewer'
             end;
    update public.node_members
       set role = v_new, source = 'email', invite_id = v_invite,
           added_by = coalesce(added_by, v_uid)
     where node_id = p_node and user_id = v_target;
    if v_member.role = 'editor' and v_new = 'viewer' then
      perform public.rotate_board_epochs(p_node);
    end if;
  end if;

  return jsonb_build_object('inviteId', v_invite, 'status', 'invited');
end;
$$;

-- As in 20261204053500_collaboration.sql, plus: a link does not admit
-- between an owner and someone either of them blocked (P0002, like any
-- wrong key).
create or replace function public.open_node_link(p_node uuid, p_key text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_role   text;
  v_node   public.library_nodes;
  v_link   public.node_link_access;
  v_max    integer;
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_node is null then
    raise exception 'node id is required' using errcode = '22004';
  end if;

  -- Access already: the role, nothing changes.
  v_role := public.node_role(p_node);
  if v_role is not null then
    select n.* into v_node from public.library_nodes n where n.id = p_node;
    return jsonb_build_object('nodeId', p_node, 'kind', v_node.kind, 'role', v_role);
  end if;

  if not exists (select 1 from public.profiles p where p.user_id = v_uid) then
    raise exception 'profile_required'
      using errcode = 'PT428', detail = 'Choose how others see you first.';
  end if;
  if not coalesce((select c.sharing_enabled from public.app_config c where c.id), false) then
    raise exception 'sharing_disabled'
      using errcode = 'PT403', detail = 'Sharing is not available on this service.';
  end if;

  -- Takes the node row: concurrent joins are counted one at a time.
  select n.* into v_node from public.library_nodes n where n.id = p_node for update;
  select a.* into v_link from public.node_link_access a where a.node_id = p_node;
  if v_node.id is null or v_node.deleted
     or v_link.node_id is null or v_link.mode <> 'link'
     or p_key is null or p_key <> v_link.link_key
     or public.has_blocked(v_uid, v_node.owner_id)
     or public.has_blocked(v_node.owner_id, v_uid) then
    raise exception 'not found' using errcode = 'P0002';
  end if;
  if not public.sharing_active(v_node.owner_id) then
    raise exception 'sharing_paused'
      using errcode = 'PT403',
            detail  = 'Sharing is paused: the owner''s Plus has ended.';
  end if;
  select c.share_max_members into v_max from public.app_config c where c.id;
  if v_max is not null and public.node_people_count(p_node) >= v_max then
    raise exception 'board_full'
      using errcode = 'PT409', detail = format('It already has %s people.', v_max);
  end if;

  insert into public.node_members (node_id, user_id, role, source)
  values (p_node, v_uid, v_link.role, 'link')
  on conflict (node_id, user_id) do nothing;

  return jsonb_build_object('nodeId', p_node, 'kind', v_node.kind,
                            'role', public.node_role(p_node));
end;
$$;

-- As in 20261204053500_collaboration.sql, plus: nothing owned by someone
-- the caller blocked.
create or replace function public.shared_with_me()
returns table (node_id uuid, kind text, title text, role text, source text, state text,
               owner_id uuid, owner_name text, owner_colour smallint,
               shared_at timestamptz, opened_at timestamptz, last_opened_at timestamptz,
               edited_at timestamptz, set_aside boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  return query
  select n.id, n.kind, n.name, m.role, m.source,
         case when public.sharing_active(n.owner_id) then 'ok' else 'paused' end,
         n.owner_id, p.display_name, p.colour,
         m.created_at, m.opened_at, m.last_opened_at,
         b.edited_at, false
    from public.node_members m
    join public.library_nodes n on n.id = m.node_id
    left join public.boards b on b.id = n.id
    left join public.profiles p on p.user_id = n.owner_id
   where m.user_id = v_uid
     and not n.deleted
     and n.owner_id <> v_uid
     and not public.has_blocked(v_uid, n.owner_id)
     -- Not inside another share root of the caller.
     and not exists (
       select 1
         from public.node_members o
         join public.library_nodes f on f.id = o.node_id and not f.deleted
        where o.user_id = v_uid
          and o.node_id = any (n.ancestors))
   order by m.created_at desc, n.id;
end;
$$;

-- ---------------------------------------------------------------------------
-- prune_operational_data: also reports older than 12 months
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
  delete from public.abuse_reports     where created_at  < now() - interval '12 months';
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

revoke all on function public.abuse_reports_rate_limit() from public, anon, authenticated;
revoke all on function public.has_blocked(uuid, uuid)    from public, anon, authenticated;
revoke all on function public.block_user(uuid)           from public, anon;
revoke all on function public.unblock_user(uuid)         from public, anon;
revoke all on function public.blocked_users()            from public, anon;

grant execute on function public.has_blocked(uuid, uuid) to service_role;
grant execute on function public.block_user(uuid)        to authenticated, service_role;
grant execute on function public.unblock_user(uuid)      to authenticated, service_role;
grant execute on function public.blocked_users()         to authenticated, service_role;
