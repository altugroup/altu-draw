-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Shared boards and folders (issue #11, phase 1). The contract is
-- spec/collaboration.md §2–§4; the billing side is docs/billing-contract.md
-- ("Sharing and lapse"). Built behind app_config.sharing_enabled, which is
-- off by default (the hosted service turns it on when legal v1.4 is out;
-- selfhost/migrate.sh turns it on for self-hosted copies).
--
-- What this adds:
--   * profiles                  the display name and colour others see
--   * library_nodes.ancestors   the folders above each node, kept by trigger
--   * node_members, node_invites, node_link_access
--   * boards.channel_epoch      the live channel's epoch (§4.1)
--   * board_patches.author_id   replaces owner_id (on delete set null)
--   * app_config: sharing_enabled, share_max_members,
--     share_max_invites_per_day, share_max_live_editors, realtime_tuning
--   * access helpers (node_role, can_read_board, can_edit_board, …)
--   * row-level security of library_nodes, boards, board_patches,
--     board_files and the files bucket, rewritten for members
--   * append_patch and compact_board check edit rights and apply the
--     OWNER's plan lock
--   * the sharing functions of §2.8 and board_access (§2.6)
--   * RLS on realtime.messages for private board channels (§4.2) and epoch
--     rotation with realtime.send (§2.10)
--
-- Access to a node is the highest role of the caller's node_members rows
-- on the node or on any folder above it (its scope, S(n) = ancestors || id).
-- Everything inside a shared folder stays owned by the folder's owner.
-- "Not a member" and "does not exist" always look the same.

-- ---------------------------------------------------------------------------
-- profiles (§2.1)
-- ---------------------------------------------------------------------------

create table public.profiles (
  user_id       uuid primary key default auth.uid()
                references auth.users (id) on delete cascade,
  -- Chosen by the person, never copied from a sign-in provider.
  display_name  text not null
                check (char_length(btrim(display_name)) between 1 and 40
                       and display_name !~ '[[:cntrl:]]'),
  -- Index into the eight presence colours.
  colour        smallint not null check (colour between 0 and 7),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

create trigger profiles_updated_at
  before update on public.profiles
  for each row execute function public.set_updated_at();

alter table public.profiles enable row level security;
revoke all on public.profiles from public, anon, authenticated;
grant select, insert, update on public.profiles to authenticated;
grant all on public.profiles to service_role;

-- Other people's rows are read only through the definer functions below.
create policy profiles_own_read on public.profiles
  for select to authenticated
  using (user_id = (select auth.uid()));
create policy profiles_own_insert on public.profiles
  for insert to authenticated
  with check (user_id = (select auth.uid()));
create policy profiles_own_update on public.profiles
  for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- app_config (§2.13) and boards.channel_epoch (§4.1)
-- ---------------------------------------------------------------------------

alter table public.app_config
  add column sharing_enabled           boolean not null default false,
  -- Per node: direct members plus pending invites, owner not counted.
  add column share_max_members         integer default 30 check (share_max_members >= 0),
  add column share_max_invites_per_day integer default 50 check (share_max_invites_per_day >= 0),
  add column share_max_live_editors    integer default 10 check (share_max_live_editors >= 1),
  -- Overrides of the clients' realtime constants (§4.8).
  add column realtime_tuning           jsonb not null default '{}'
             check (jsonb_typeof(realtime_tuning) = 'object');

alter table public.boards
  add column channel_epoch bigint not null default 0;

-- ---------------------------------------------------------------------------
-- board_patches.author_id replaces owner_id (§2.11)
-- ---------------------------------------------------------------------------
--
-- The old column cascaded from auth.users, so a member deleting their
-- account would have deleted their patches from the owner's board. The
-- author is now dropped instead; patches still go with their board.

drop policy board_patches_owner_read on public.board_patches;

alter table public.board_patches
  add column author_id uuid references auth.users (id) on delete set null;
update public.board_patches set author_id = owner_id;
alter table public.board_patches drop column owner_id;

-- ---------------------------------------------------------------------------
-- library_nodes.ancestors (§2.2)
-- ---------------------------------------------------------------------------

alter table public.library_nodes
  add column ancestors uuid[] not null default '{}';

-- Existing rows. The updated_at trigger is off for this one statement so the
-- rows do not look changed to the clients.
alter table public.library_nodes disable trigger library_nodes_updated_at;
with recursive t (id, ancestors) as (
  select n.id, '{}'::uuid[]
    from public.library_nodes n
   where n.parent_id is null
  union all
  select c.id, t.ancestors || c.parent_id
    from public.library_nodes c
    join t on c.parent_id = t.id
)
update public.library_nodes n
   set ancestors = t.ancestors
  from t
 where t.id = n.id and n.ancestors is distinct from t.ancestors;
alter table public.library_nodes enable trigger library_nodes_updated_at;

create index library_nodes_ancestors_idx
  on public.library_nodes using gin (ancestors);

-- ---------------------------------------------------------------------------
-- node_invites, node_members, node_link_access (§2.4, §2.5)
-- ---------------------------------------------------------------------------

create table public.node_invites (
  id                uuid primary key default gen_random_uuid(),
  node_id           uuid not null references public.library_nodes (id) on delete cascade,
  -- NFC, trimmed, lower-case (§1.3).
  email_normalised  text not null,
  role              text not null check (role in ('editor', 'viewer')),
  invited_by        uuid not null references auth.users (id) on delete cascade,
  created_at        timestamptz not null default now(),
  expires_at        timestamptz not null default now() + interval '30 days',
  accepted_at       timestamptz,
  accepted_by       uuid references auth.users (id) on delete set null,
  cancelled_at      timestamptz
);

-- One open invite per node and address (pending, or expired and not yet
-- renewed).
create unique index node_invites_open_idx
  on public.node_invites (node_id, email_normalised)
  where accepted_at is null and cancelled_at is null;
create index node_invites_email_idx
  on public.node_invites (email_normalised)
  where accepted_at is null and cancelled_at is null;
create index node_invites_inviter_idx
  on public.node_invites (invited_by, created_at);

create table public.node_members (
  node_id         uuid not null references public.library_nodes (id) on delete cascade,
  user_id         uuid not null references auth.users (id) on delete cascade,
  role            text not null check (role in ('editor', 'viewer')),
  source          text not null check (source in ('email', 'link')),
  added_by        uuid references auth.users (id) on delete set null,
  invite_id       uuid references public.node_invites (id) on delete set null,
  -- "Date shared".
  created_at      timestamptz not null default now(),
  -- First time the member opened the node or anything under it.
  opened_at       timestamptz,
  last_opened_at  timestamptz,
  primary key (node_id, user_id)
);

create index node_members_user_idx on public.node_members (user_id);

create table public.node_link_access (
  node_id     uuid primary key references public.library_nodes (id) on delete cascade,
  mode        text not null default 'restricted' check (mode in ('restricted', 'link')),
  role        text not null default 'viewer' check (role in ('editor', 'viewer')),
  -- 22 characters: unpadded base64url of 16 random bytes (§1.2).
  link_key    text not null,
  updated_at  timestamptz not null default now()
);

create trigger node_link_access_updated_at
  before update on public.node_link_access
  for each row execute function public.set_updated_at();

-- The owner is never a member row.
create function public.node_members_not_owner()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from public.library_nodes n
              where n.id = new.node_id and n.owner_id = new.user_id) then
    raise exception 'node_members: the owner of a node cannot be its member'
      using errcode = '23514';
  end if;
  return new;
end;
$$;

create trigger node_members_not_owner
  before insert or update of node_id, user_id on public.node_members
  for each row execute function public.node_members_not_owner();

alter table public.node_invites     enable row level security;
alter table public.node_members     enable row level security;
alter table public.node_link_access enable row level security;

revoke all on public.node_invites, public.node_members, public.node_link_access
  from public, anon, authenticated;
-- No direct writes: the functions of §2.8 only.
grant select on public.node_invites, public.node_members, public.node_link_access
  to authenticated;
grant all on public.node_invites, public.node_members, public.node_link_access
  to service_role;

create policy node_members_read on public.node_members
  for select to authenticated
  using (user_id = (select auth.uid())
         or exists (select 1 from public.library_nodes n
                     where n.id = node_id and n.owner_id = (select auth.uid())));

create policy node_invites_owner_read on public.node_invites
  for select to authenticated
  using (exists (select 1 from public.library_nodes n
                  where n.id = node_id and n.owner_id = (select auth.uid())));

create policy node_link_access_owner_read on public.node_link_access
  for select to authenticated
  using (exists (select 1 from public.library_nodes n
                  where n.id = node_id and n.owner_id = (select auth.uid())));

-- ---------------------------------------------------------------------------
-- Access helpers (§2.6)
-- ---------------------------------------------------------------------------
--
-- All SECURITY DEFINER and STABLE; the caller is auth.uid(). A member row
-- counts only while the node it is on is not in the Trash: trashing a share
-- root takes the access it gives away, restoring gives it back.

-- The caller's highest role among their member rows on the given nodes.
create function public.member_role_in_scope(p_scope uuid[])
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case max(case m.role when 'editor' then 2 when 'viewer' then 1 end)
           when 2 then 'editor' when 1 then 'viewer' end
    from public.node_members m
    join public.library_nodes s on s.id = m.node_id
   where m.user_id = auth.uid()
     and m.node_id = any (p_scope)
     and not s.deleted
$$;

-- app_config.sharing_enabled and the owner's plan.
create function public.sharing_active(p_owner uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select c.sharing_enabled from public.app_config c where c.id), false)
     and public.is_entitled(p_owner)
$$;

-- 'owner' | 'editor' | 'viewer' | null.
create function public.node_role(p_node uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
           when n.owner_id = auth.uid() then 'owner'
           when n.deleted then null
           else public.member_role_in_scope(n.ancestors || n.id)
         end
    from public.library_nodes n
   where n.id = p_node
$$;

-- May the caller write in a tree whose folders (from the top) are p_scope?
create function public.can_edit_scope(p_scope uuid[], p_owner uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(p_owner = auth.uid(), false)
      or (coalesce(public.member_role_in_scope(p_scope) = 'editor', false)
          and public.sharing_active(p_owner))
$$;

create function public.can_edit_node(p_node uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select n.owner_id = auth.uid()
        or (not n.deleted
            and coalesce(public.member_role_in_scope(n.ancestors || n.id) = 'editor', false)
            and public.sharing_active(n.owner_id))
      from public.library_nodes n
     where n.id = p_node), false)
$$;

-- Pausing sharing does not affect reading.
create function public.can_read_board(p_board_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.boards b where b.id = p_board_id)
     and public.node_role(p_board_id) is not null
$$;

create function public.can_edit_board(p_board_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.boards b where b.id = p_board_id and not b.read_only)
     and public.can_edit_node(p_board_id)
$$;

-- Normalised address (§1.3): NFC, white space trimmed, lower case. Null when
-- malformed: one '@', a non-empty local part, a domain with a dot, no white
-- space or control characters, at most 254 characters.
create function public.normalise_email(p_email text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
           when e ~ '^[^@[:space:][:cntrl:]]+@[^@[:space:][:cntrl:]]+\.[^@[:space:][:cntrl:].][^@[:space:][:cntrl:]]*$'
                and char_length(e) <= 254
                and e !~ '@\.|\.\.'
           then e
         end
    from (select lower(regexp_replace(normalize(coalesce(p_email, ''), NFC),
                                      '^[[:space:]]+|[[:space:]]+$', '', 'g')
                       collate "und-x-icu") as e) x
$$;

-- 16 random bytes as unpadded base64url (22 characters).
create function public.new_link_key()
returns text
language sql
volatile
set search_path = ''
as $$
  select translate(rtrim(encode(extensions.gen_random_bytes(16), 'base64'), '='), '+/', '-_')
$$;

-- ---------------------------------------------------------------------------
-- Live channels: topic parsing and epoch rotation (§4.1, §4.2, §2.10)
-- ---------------------------------------------------------------------------

-- 'board:<canonical lower-case uuid>:<decimal epoch>'; no row otherwise.
create function public.board_topic(p_topic text)
returns table (board_id uuid, epoch bigint)
language sql
immutable
set search_path = ''
as $$
  select (m[1])::uuid, (m[2])::bigint
    from regexp_match(p_topic,
           '^board:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):(0|[1-9][0-9]{0,17})$') m
   where m is not null
$$;

create function public.can_read_board_topic(p_topic text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.board_topic(p_topic) t
      join public.boards b on b.id = t.board_id and b.channel_epoch = t.epoch
     where public.can_read_board(b.id))
$$;

create function public.can_edit_board_topic(p_topic text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.board_topic(p_topic) t
      join public.boards b on b.id = t.board_id and b.channel_epoch = t.epoch
     where public.can_edit_board(b.id))
$$;

-- Bumps the epoch of the board p_node, or of every board beneath the folder
-- p_node, once each, and sends `rotate` on each old topic. Returns how many
-- boards were rotated. realtime.send is skipped where Realtime is not
-- installed (it creates the function); it never raises.
create function public.rotate_board_epochs(p_node uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_send  boolean := to_regprocedure('realtime.send(jsonb, text, text, boolean)') is not null;
  v_row   record;
  v_count integer := 0;
begin
  for v_row in
    update public.boards b
       set channel_epoch = b.channel_epoch + 1
     where b.id in (select n.id from public.library_nodes n
                     where n.kind = 'canvas'
                       and (n.id = p_node or p_node = any (n.ancestors)))
    returning b.id, b.channel_epoch
  loop
    v_count := v_count + 1;
    if v_send then
      perform realtime.send(
        jsonb_build_object('v', 1, 'epoch', v_row.channel_epoch),
        'rotate',
        format('board:%s:%s', v_row.id, v_row.channel_epoch - 1),
        true);
    end if;
  end loop;
  return v_count;
end;
$$;

-- ---------------------------------------------------------------------------
-- library_nodes: ancestors, cycles and the member guard (§2.2, §2.7)
-- ---------------------------------------------------------------------------

-- Before insert, and before an update that moves the node: ancestors from
-- the parent; a move into the node itself or below it is refused (42P17).
-- A value sent by a client is ignored. Moves and inserts under a parent of
-- one owner take turns (an advisory lock per owner), so two concurrent moves
-- cannot make a cycle and an insert never reads a stale parent.
create function public.library_nodes_ancestors()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_parent uuid[];
begin
  if tg_op = 'UPDATE' and new.parent_id is not distinct from old.parent_id then
    -- Only rotate_board_epochs' sibling, the cascade below, may rewrite it.
    if pg_trigger_depth() <= 1 then
      new.ancestors := old.ancestors;
    end if;
    return new;
  end if;

  if new.parent_id is null then
    new.ancestors := '{}';
    return new;
  end if;

  perform pg_advisory_xact_lock(hashtextextended('altu.tree:' || new.owner_id::text, 0));

  if tg_op = 'UPDATE' and new.parent_id = new.id then
    raise exception 'a folder cannot be moved into itself' using errcode = '42P17';
  end if;

  select p.ancestors into v_parent
    from public.library_nodes p
   where p.id = new.parent_id;
  if not found then
    -- The foreign key refuses the row.
    new.ancestors := '{}';
    return new;
  end if;
  if tg_op = 'UPDATE' and new.id = any (v_parent) then
    raise exception 'a folder cannot be moved into a folder inside it' using errcode = '42P17';
  end if;
  new.ancestors := v_parent || new.parent_id;
  return new;
end;
$$;

create trigger library_nodes_ancestors
  before insert or update on public.library_nodes
  for each row execute function public.library_nodes_ancestors();

-- After a move: every descendant gets the new prefix, in one update; when
-- the node's scope lost a folder that had members (moved out of a shared
-- folder), every board in the moved subtree is rotated (§2.10).
create function public.library_nodes_moved()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.library_nodes d
     set ancestors = new.ancestors || new.id
                     || d.ancestors[array_position(d.ancestors, new.id) + 1 :]
   where new.id = any (d.ancestors);

  if exists (select 1 from public.node_members m
              where m.node_id = any (old.ancestors)
                and not (m.node_id = any (new.ancestors))) then
    perform public.rotate_board_epochs(new.id);
  end if;
  return null;
end;
$$;

create trigger library_nodes_moved
  after update of parent_id on public.library_nodes
  for each row when (old.parent_id is distinct from new.parent_id)
  execute function public.library_nodes_moved();

-- What a member (not the owner) may do to the owner's library rows.
--
-- Insert: under a parent the member can edit. A paused editor gets
-- PT403 sharing_paused, a viewer PT403 owner_only; anyone else is left to
-- row-level security (42501), which says nothing about the node.
--
-- Update: only with edit access through a folder strictly above the node
-- (so a share root cannot be renamed, moved or deleted by its members);
-- only name, sort_order, parent_id, and deleted from false to true; a new
-- parent must be in the shared tree too. Otherwise PT403 owner_only (or
-- sharing_paused while the owner is not entitled).
create function public.library_nodes_member_guard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_role   text;
  v_parent public.library_nodes;
  v_keys   text[] := array['name', 'sort_order', 'parent_id', 'deleted',
                           'updated_at', 'deleted_at', 'ancestors'];
begin
  -- Service role, maintenance, the owner, and the descendant cascade above.
  if v_uid is null or pg_trigger_depth() > 1 then
    return new;
  end if;

  if tg_op = 'INSERT' then
    if new.owner_id = v_uid or new.parent_id is null then
      return new;
    end if;
    select p.* into v_parent from public.library_nodes p where p.id = new.parent_id;
    if not found or v_parent.owner_id = v_uid or v_parent.deleted then
      return new;
    end if;
    v_role := public.member_role_in_scope(v_parent.ancestors || v_parent.id);
    if v_role = 'editor' and not public.sharing_active(v_parent.owner_id) then
      raise exception 'sharing_paused'
        using errcode = 'PT403',
              detail  = 'Sharing is paused: the owner''s Plus has ended.';
    elsif v_role = 'viewer' then
      raise exception 'owner_only'
        using errcode = 'PT403', detail = 'Only the owner can do that.';
    end if;
    return new;
  end if;

  if old.owner_id = v_uid then
    return new;
  end if;

  -- Edit access through a folder strictly above the node.
  v_role := public.member_role_in_scope(old.ancestors);
  if v_role is distinct from 'editor' then
    if public.member_role_in_scope(old.ancestors || old.id) is null then
      -- Not a member at all: row-level security refuses it.
      return new;
    end if;
    raise exception 'owner_only'
      using errcode = 'PT403', detail = 'Only the owner can do that.';
  end if;
  if not public.sharing_active(old.owner_id) then
    raise exception 'sharing_paused'
      using errcode = 'PT403',
            detail  = 'Sharing is paused: the owner''s Plus has ended.';
  end if;

  if (to_jsonb(new) - v_keys) is distinct from (to_jsonb(old) - v_keys)
     or (old.deleted and not new.deleted) then
    raise exception 'owner_only'
      using errcode = 'PT403', detail = 'Only the owner can do that.';
  end if;

  -- Inside a folder already in the Trash only the soft delete of the rest
  -- of it is accepted (clients flag a deleted folder's contents row by row).
  if exists (select 1 from public.library_nodes p where p.id = old.parent_id and p.deleted)
     and ((to_jsonb(new) - array['deleted', 'updated_at', 'deleted_at', 'ancestors'])
            is distinct from (to_jsonb(old) - array['deleted', 'updated_at', 'deleted_at', 'ancestors'])
          or not new.deleted) then
    raise exception 'owner_only'
      using errcode = 'PT403', detail = 'Only the owner can do that.';
  end if;

  if new.parent_id is distinct from old.parent_id
     and (new.parent_id is null or not public.can_edit_node(new.parent_id)) then
    raise exception 'owner_only'
      using errcode = 'PT403', detail = 'Only the owner can move items out of a shared folder.';
  end if;
  return new;
end;
$$;

create trigger library_nodes_member_guard
  before insert or update on public.library_nodes
  for each row execute function public.library_nodes_member_guard();

-- ---------------------------------------------------------------------------
-- Row-level security (§2.7)
-- ---------------------------------------------------------------------------

drop policy library_nodes_owner on public.library_nodes;

-- Members also see tombstones (deleted rows) inside a shared tree whose
-- share root is not in the Trash. Two reasons: Postgres checks the SELECT
-- policy against the NEW row of an UPDATE whose WHERE reads the table, so
-- an editor's soft delete would otherwise always be refused; and a member's
-- device learns from the tombstone that another editor deleted the item.
-- A trashed share root hides its whole tree (member_role_in_scope ignores
-- rows on trashed nodes), and the content of a trashed board stays
-- unreadable (can_read_board).
create policy library_nodes_read on public.library_nodes
  for select to authenticated
  using (owner_id = (select auth.uid())
         or public.member_role_in_scope(ancestors || id) is not null);

-- The foreign key (owner_id, parent_id) makes a member's row the parent
-- owner's, so clients send owner_id = the tree's owner.
create policy library_nodes_insert on public.library_nodes
  for insert to authenticated
  with check (owner_id = (select auth.uid())
              or (parent_id is not null and public.can_edit_node(parent_id)));

-- The member guard trigger decides what a member may change; the check
-- keeps the row inside a tree the member can edit (ancestors are set by the
-- trigger before the check runs).
create policy library_nodes_update on public.library_nodes
  for update to authenticated
  using (owner_id = (select auth.uid())
         or public.member_role_in_scope(ancestors || id) is not null)
  with check (owner_id = (select auth.uid())
              or (cardinality(ancestors) > 0 and public.can_edit_scope(ancestors, owner_id)));

create policy library_nodes_delete on public.library_nodes
  for delete to authenticated
  using (owner_id = (select auth.uid()));

drop policy boards_owner_read on public.boards;
create policy boards_read on public.boards
  for select to authenticated
  using (owner_id = (select auth.uid()) or public.can_read_board(id));

create policy board_patches_read on public.board_patches
  for select to authenticated
  using (public.can_read_board(board_id));

-- board_files: owner_id is the board's owner (foreign key). The owner keeps
-- today's rule; a member needs edit rights to record a file.
drop policy board_files_owner on public.board_files;
create policy board_files_read on public.board_files
  for select to authenticated
  using (owner_id = (select auth.uid()) or public.can_read_board(board_id));
create policy board_files_insert on public.board_files
  for insert to authenticated
  with check (owner_id = (select auth.uid()) or public.can_edit_board(board_id));
create policy board_files_delete on public.board_files
  for delete to authenticated
  using (owner_id = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- Storage: files of shared boards stay in the owner's folder (§2.12)
-- ---------------------------------------------------------------------------

-- `{owner}/{hash}.{ext}` is readable by anyone who can read a board of that
-- owner that records the file.
create function public.can_read_file(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.board_files f
     where split_part(p_name, '/', 1) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       and f.owner_id = split_part(p_name, '/', 1)::uuid
       and f.hash = split_part(split_part(p_name, '/', 2), '.', 1)
       and public.can_read_board(f.board_id))
$$;

-- An upload to `{owner}/…` by someone who can edit some board of that owner
-- (the patch that shows the file is checked separately).
create function public.can_upload_file(p_name text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.node_members m
      join public.library_nodes s on s.id = m.node_id
     where split_part(p_name, '/', 1) ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       and m.user_id = auth.uid()
       and m.role = 'editor'
       and s.owner_id = split_part(p_name, '/', 1)::uuid
       and not s.deleted
       and public.sharing_active(s.owner_id)
       and exists (
         select 1
           from public.library_nodes n
           join public.boards b on b.id = n.id
          where n.kind = 'canvas'
            and not n.deleted
            and not b.read_only
            and (n.id = s.id or s.id = any (n.ancestors))))
$$;

create policy files_shared_read on storage.objects
  for select to authenticated
  using (bucket_id = 'files' and public.can_read_file(name));

create policy files_shared_insert on storage.objects
  for insert to authenticated
  with check (bucket_id = 'files' and public.can_upload_file(name));

-- ---------------------------------------------------------------------------
-- Plan limits count against the node's owner (§2.3, §2.12)
-- ---------------------------------------------------------------------------
--
-- As last defined in 20261202000700 and 20261202000400, except the early
-- return for `new.owner_id <> auth.uid()` now applies only to a caller who
-- cannot edit there: an editor's insert in a shared folder (or file on a
-- shared board) is counted against the owner, while a request naming an
-- account the caller has no edit rights in is still left to row-level
-- security, so that account's limit is never revealed.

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
  if v_uid is not null and new.owner_id is distinct from v_uid
     and (new.parent_id is null or not public.can_edit_node(new.parent_id)) then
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

create or replace function public.board_files_plan_limit()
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
  if v_uid is not null and new.owner_id is distinct from v_uid
     and not public.can_edit_board(new.board_id) then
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

-- ---------------------------------------------------------------------------
-- append_patch and compact_board (§2.8)
-- ---------------------------------------------------------------------------
--
-- As in 20261202000500, except: the plan lock is applied for the board's
-- OWNER (a guest's own plan never matters), still before the row lock; a
-- caller who cannot read the board gets P0002; one who can read but not
-- edit gets PT403 board_read_only / board_view_only / sharing_paused, in
-- that order; a stored patch records its author.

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

  -- The owner's plan, before any row lock.
  select b.owner_id into v_owner from public.boards b where b.id = p_board_id;
  if found then
    perform public.apply_plan_lock(v_owner);
  end if;

  select b.owner_id, b.head_seq, b.read_only
    into v_owner, v_head, v_read_only
    from public.boards b
   where b.id = p_board_id
     for update;

  if not found or not public.can_read_board(p_board_id) then
    raise exception 'board not found' using errcode = 'P0002';
  end if;

  -- A retry of a save that already arrived: same number, nothing stored,
  -- whatever the caller's access is now.
  select p.seq into v_seq
    from public.board_patches p
   where p.board_id = p_board_id and p.patch_id = p_patch_id;
  if found then
    return v_seq;
  end if;

  perform public.raise_unless_can_edit_board(p_board_id, v_owner, v_read_only);

  v_seq := v_head + 1;

  insert into public.board_patches (board_id, seq, author_id, patch_id, body)
  values (p_board_id, v_seq, v_uid, p_patch_id, p_body);

  update public.boards
     set head_seq    = v_seq,
         patch_bytes = patch_bytes + octet_length(p_body),
         updated_at  = now(),
         edited_at   = clock_timestamp()
   where id = p_board_id;

  return v_seq;
end;
$$;

-- The refusals of a write by someone who can read the board, in the order
-- of §2.8: read_only, viewer, sharing not active.
create function public.raise_unless_can_edit_board(
  p_board_id  uuid,
  p_owner     uuid,
  p_read_only boolean
)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if p_read_only then
    raise exception 'board_read_only'
      using errcode = 'PT403',
            detail  = 'This board is read-only on the free plan.';
  end if;
  if p_owner = auth.uid() then
    return;
  end if;
  if public.node_role(p_board_id) is distinct from 'editor' then
    raise exception 'board_view_only'
      using errcode = 'PT403',
            detail  = 'You can view this board but not edit it.';
  end if;
  if not public.sharing_active(p_owner) then
    raise exception 'sharing_paused'
      using errcode = 'PT403',
            detail  = 'Sharing is paused: the owner''s Plus has ended.';
  end if;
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

  select b.owner_id into v_owner from public.boards b where b.id = p_board_id;
  if found then
    perform public.apply_plan_lock(v_owner);
  end if;

  select b.owner_id, b.head_seq, b.snapshot_seq, b.read_only
    into v_owner, v_head, v_snapshot_seq, v_read_only
    from public.boards b
   where b.id = p_board_id
     for update;

  if not found or not public.can_read_board(p_board_id) then
    raise exception 'board not found' using errcode = 'P0002';
  end if;
  perform public.raise_unless_can_edit_board(p_board_id, v_owner, v_read_only);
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
-- board_access (§2.6)
-- ---------------------------------------------------------------------------

create function public.board_access(p_board_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid     uuid := auth.uid();
  v_board   public.boards;
  v_node    public.library_nodes;
  v_role    text;
  v_config  public.app_config;
  v_profile public.profiles;
  v_root    uuid;
  v_live    boolean;
  v_gone    jsonb := jsonb_build_object(
                       'role', null, 'state', 'gone', 'title', null, 'owner', null,
                       'shareRoot', null, 'liveEligible', null, 'epoch', null,
                       'realtime_tuning', null);
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_board_id is null then
    raise exception 'board id is required' using errcode = '22004';
  end if;

  select b.* into v_board from public.boards b where b.id = p_board_id;
  if not found then
    return v_gone;
  end if;
  perform public.apply_plan_lock(v_board.owner_id);
  select b.* into v_board from public.boards b where b.id = p_board_id;

  v_role := public.node_role(p_board_id);
  if v_role is null then
    return v_gone;
  end if;

  select n.* into v_node from public.library_nodes n where n.id = p_board_id;
  select c.* into v_config from public.app_config c where c.id;
  select p.* into v_profile from public.profiles p where p.user_id = v_board.owner_id;

  if v_role = 'owner' then
    v_live := true;
  else
    -- The nearest node of S(board) carrying one of the caller's rows.
    select m.node_id into v_root
      from public.node_members m
      join public.library_nodes s on s.id = m.node_id and not s.deleted
      join unnest(v_node.ancestors || v_node.id) with ordinality as a (id, ord) on a.id = m.node_id
     where m.user_id = v_uid
     order by a.ord desc
     limit 1;
    v_live := public.in_live_set(v_node.ancestors || v_node.id, v_uid,
                                 v_config.share_max_members);
  end if;

  return jsonb_build_object(
    'role',  v_role,
    'state', case
               when v_role = 'owner' and v_board.read_only then 'read_only'
               when v_role = 'owner' then 'ok'
               when public.sharing_active(v_board.owner_id) then 'ok'
               else 'paused'
             end,
    'title', v_node.name,
    'owner', jsonb_build_object(
               'userId',      v_board.owner_id,
               'displayName', v_profile.display_name,
               'colour',      v_profile.colour),
    'shareRoot',       v_root,
    'liveEligible',    v_live,
    'epoch',           v_board.channel_epoch,
    'realtime_tuning', v_config.realtime_tuning
  );
end;
$$;

-- Is p_user among the first p_max + 1 effective people of the scope (§2.9)?
-- The owner first (counted, not listed here); then members on the node
-- itself by created_at; then those inherited from each folder above,
-- nearest first, each by created_at. Null p_max: unlimited.
create function public.in_live_set(p_scope uuid[], p_user uuid, p_max integer)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_max is null
      or coalesce((
           select r.rn <= p_max
             from (select x.user_id,
                          row_number() over (order by x.ord desc, x.created_at, x.user_id) as rn
                     from (select distinct on (m.user_id) m.user_id, a.ord, m.created_at
                             from public.node_members m
                             join public.library_nodes s on s.id = m.node_id and not s.deleted
                             join unnest(p_scope) with ordinality as a (id, ord) on a.id = m.node_id
                            order by m.user_id, a.ord desc, m.created_at) x) r
            where r.user_id = p_user), false)
$$;

-- ---------------------------------------------------------------------------
-- Sharing functions (§2.8)
-- ---------------------------------------------------------------------------
--
-- Owner-only functions answer P0002 `not found` to anyone else.

-- The node, when the caller owns it; else P0002.
create function public.owned_node(p_node uuid)
returns public.library_nodes
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
  v_node public.library_nodes;
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_node is null then
    raise exception 'node id is required' using errcode = '22004';
  end if;
  select n.* into v_node from public.library_nodes n where n.id = p_node;
  if not found or v_node.owner_id <> v_uid then
    raise exception 'not found' using errcode = 'P0002';
  end if;
  return v_node;
end;
$$;

-- Direct members plus pending invites of one node.
create function public.node_people_count(p_node uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select ((select count(*) from public.node_members m where m.node_id = p_node)
        + (select count(*) from public.node_invites i
            where i.node_id = p_node
              and i.accepted_at is null and i.cancelled_at is null
              and i.expires_at > now()))::integer
$$;

create function public.link_access_row(p_node uuid)
returns public.node_link_access
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.node_link_access;
begin
  insert into public.node_link_access (node_id, link_key)
  values (p_node, public.new_link_key())
  on conflict (node_id) do nothing;
  select a.* into v_row from public.node_link_access a where a.node_id = p_node;
  return v_row;
end;
$$;

create function public.invite_to_node(p_node uuid, p_email text, p_role text)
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

create function public.cancel_invite(p_invite uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid  uuid := auth.uid();
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_invite is null then
    raise exception 'invite id is required' using errcode = '22004';
  end if;
  if not exists (select 1 from public.node_invites i
                   join public.library_nodes n on n.id = i.node_id
                  where i.id = p_invite and n.owner_id = v_uid) then
    raise exception 'not found' using errcode = 'P0002';
  end if;
  update public.node_invites
     set cancelled_at = now()
   where id = p_invite and cancelled_at is null and accepted_at is null;
end;
$$;

create function public.redeem_invites()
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

create function public.set_link_access(p_node uuid, p_mode text, p_role text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_node     public.library_nodes;
  v_row      public.node_link_access;
  v_lost     integer := 0;
  v_down     integer := 0;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_node is null or p_mode is null or p_role is null then
    raise exception 'node, mode and role are required' using errcode = '22004';
  end if;
  v_node := public.owned_node(p_node);
  if p_mode not in ('restricted', 'link') or p_role not in ('editor', 'viewer') then
    raise exception 'malformed mode or role' using errcode = '22023';
  end if;
  if p_mode = 'link' then
    if not coalesce((select c.sharing_enabled from public.app_config c where c.id), false) then
      raise exception 'sharing_disabled'
        using errcode = 'PT403', detail = 'Sharing is not available on this service.';
    end if;
    if not public.is_entitled(v_node.owner_id) then
      raise exception 'plan_required_sharing'
        using errcode = 'PT402', detail = 'Sharing needs Altu Draw Plus.';
    end if;
  end if;

  perform public.link_access_row(p_node);
  update public.node_link_access
     set mode = p_mode, role = p_role
   where node_id = p_node
  returning * into v_row;

  if p_mode = 'restricted' then
    delete from public.node_members m where m.node_id = p_node and m.source = 'link';
    get diagnostics v_lost = row_count;
  else
    with changed as (
      update public.node_members m
         set role = p_role
       where m.node_id = p_node and m.source = 'link' and m.role <> p_role
      returning m.role
    )
    select count(*) into v_down from changed where p_role = 'viewer';
  end if;

  if v_lost > 0 or v_down > 0 then
    perform public.rotate_board_epochs(p_node);
  end if;

  return jsonb_build_object('mode', v_row.mode, 'role', v_row.role, 'key', v_row.link_key);
end;
$$;

create function public.reset_link(p_node uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.node_link_access;
begin
  perform public.owned_node(p_node);
  perform public.link_access_row(p_node);
  update public.node_link_access
     set link_key = public.new_link_key()
   where node_id = p_node
  returning * into v_row;
  return jsonb_build_object('mode', v_row.mode, 'role', v_row.role, 'key', v_row.link_key);
end;
$$;

create function public.get_sharing(p_node uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_row public.node_link_access;
begin
  perform public.owned_node(p_node);
  v_row := public.link_access_row(p_node);
  return jsonb_build_object('mode', v_row.mode, 'role', v_row.role, 'key', v_row.link_key);
end;
$$;

create function public.open_node_link(p_node uuid, p_key text)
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
     or p_key is null or p_key <> v_link.link_key then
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

create function public.leave_node(p_node uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_node is null then
    raise exception 'node id is required' using errcode = '22004';
  end if;
  delete from public.node_members m where m.node_id = p_node and m.user_id = auth.uid();
end;
$$;

create function public.set_member_role(p_node uuid, p_user uuid, p_role text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old text;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_node is null or p_user is null or p_role is null then
    raise exception 'node, user and role are required' using errcode = '22004';
  end if;
  perform public.owned_node(p_node);
  if p_role not in ('editor', 'viewer') then
    raise exception 'malformed role' using errcode = '22023';
  end if;
  select m.role into v_old from public.node_members m
   where m.node_id = p_node and m.user_id = p_user
     for update;
  if not found or v_old = p_role then
    return;
  end if;
  update public.node_members set role = p_role
   where node_id = p_node and user_id = p_user;
  if v_old = 'editor' and p_role = 'viewer' then
    perform public.rotate_board_epochs(p_node);
  end if;
end;
$$;

create function public.remove_member(p_node uuid, p_user uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  if auth.uid() is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_node is null or p_user is null then
    raise exception 'node and user are required' using errcode = '22004';
  end if;
  perform public.owned_node(p_node);
  delete from public.node_members m where m.node_id = p_node and m.user_id = p_user;
  get diagnostics v_count = row_count;
  if v_count > 0 then
    perform public.rotate_board_epochs(p_node);
  end if;
end;
$$;

create function public.mark_node_opened(p_node uuid)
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
  if p_node is null then
    raise exception 'node id is required' using errcode = '22004';
  end if;
  update public.node_members m
     set opened_at = coalesce(m.opened_at, now()),
         last_opened_at = now()
    from public.library_nodes n
   where n.id = p_node
     and not n.deleted
     and m.user_id = v_uid
     and m.node_id = any (n.ancestors || n.id);
end;
$$;

create function public.node_people(p_node uuid)
returns table (user_id uuid, display_name text, colour smallint, role text, source text,
               via uuid, via_name text, email text, status text, joined_at timestamptz)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid   uuid := auth.uid();
  v_role  text;
  v_node  public.library_nodes;
  v_owner boolean;
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_node is null then
    raise exception 'node id is required' using errcode = '22004';
  end if;
  v_role := public.node_role(p_node);
  if v_role is null then
    return;
  end if;
  select n.* into v_node from public.library_nodes n where n.id = p_node;
  v_owner := v_role = 'owner';

  return query
  with scope as (
    select a.id, a.ord
      from unnest(v_node.ancestors || v_node.id) with ordinality as a (id, ord)
  ),
  rows as (
    select m.user_id, m.role, m.source, m.created_at, m.opened_at, s.ord,
           case when m.node_id = v_node.id then null else m.node_id end as via,
           case when m.node_id = v_node.id then null else f.name end as via_name
      from public.node_members m
      join scope s on s.id = m.node_id
      join public.library_nodes f on f.id = m.node_id and not f.deleted
  ),
  people as (
    select distinct on (r.user_id)
           r.user_id, r.source, r.via, r.via_name, r.created_at, r.ord,
           (select case when bool_or(x.role = 'editor') then 'editor' else 'viewer' end
              from rows x where x.user_id = r.user_id) as role,
           (select bool_or(x.opened_at is not null) from rows x where x.user_id = r.user_id) as opened
      from rows r
     order by r.user_id, r.ord desc, r.created_at
  ),
  listed as (
    select 0 as grp, 0::bigint as ord, null::timestamptz as at,
           v_node.owner_id as user_id, op.display_name, op.colour, 'owner'::text as role,
           null::text as source, null::uuid as via, null::text as via_name,
           case when v_owner then ou.email::text end as email,
           'member'::text as status, null::timestamptz as joined_at
      from (select 1) one
      left join public.profiles op on op.user_id = v_node.owner_id
      left join auth.users ou on ou.id = v_node.owner_id
    union all
    select case when p.via is null then 1 else 2 end, -p.ord, p.created_at,
           p.user_id,
           case when p.opened then pr.display_name end,
           case when p.opened then pr.colour end,
           p.role, p.source, p.via, p.via_name,
           case when v_owner then u.email::text end,
           case when p.opened then 'member' else 'invited' end,
           p.created_at
      from people p
      left join public.profiles pr on pr.user_id = p.user_id
      left join auth.users u on u.id = p.user_id
     where v_owner or p.opened
    union all
    select case when i.node_id = v_node.id then 1 else 2 end, -s.ord, i.created_at,
           null, null, null, i.role, 'email',
           case when i.node_id = v_node.id then null else i.node_id end,
           case when i.node_id = v_node.id then null else f.name end,
           i.email_normalised, 'invited', i.created_at
      from public.node_invites i
      join scope s on s.id = i.node_id
      join public.library_nodes f on f.id = i.node_id and not f.deleted
     where v_owner
       and i.accepted_at is null and i.cancelled_at is null
       and i.expires_at > now()
  )
  select l.user_id, l.display_name, l.colour, l.role, l.source, l.via, l.via_name,
         l.email, l.status, l.joined_at
    from listed l
   order by l.grp, l.ord, (l.status = 'invited'), l.at, l.email;
end;
$$;

create function public.share_suggestions(p_prefix text)
returns table (email text, display_name text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid    uuid := auth.uid();
  v_prefix text;
begin
  if v_uid is null then
    raise exception 'not signed in' using errcode = '28000';
  end if;
  if p_prefix is null then
    raise exception 'prefix is required' using errcode = '22004';
  end if;
  v_prefix := lower(regexp_replace(normalize(p_prefix, NFC),
                                   '^[[:space:]]+|[[:space:]]+$', '', 'g') collate "und-x-icu");
  if char_length(v_prefix) < 1 then
    return;
  end if;

  return query
  select s.email, max(s.display_name)
    from (
      select public.normalise_email(u.email) as email,
             case when m.opened_at is not null then p.display_name end as display_name
        from public.node_members m
        join public.library_nodes n on n.id = m.node_id
        join auth.users u on u.id = m.user_id
        left join public.profiles p on p.user_id = m.user_id
       where n.owner_id = v_uid
      union all
      select i.email_normalised, null
        from public.node_invites i
        join public.library_nodes n on n.id = i.node_id
       where n.owner_id = v_uid
         and i.accepted_at is null and i.cancelled_at is null
         and i.expires_at > now()
    ) s
   where s.email is not null
     and left(s.email, char_length(v_prefix)) = v_prefix
   group by s.email
   order by s.email
   limit 8;
end;
$$;

create function public.shared_with_me()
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

create function public.owned_share_counts()
returns table (node_id uuid, people integer)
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
  select n.id, public.node_people_count(n.id)
    from public.library_nodes n
   where n.owner_id = v_uid
     and (exists (select 1 from public.node_members m where m.node_id = n.id)
          or exists (select 1 from public.node_invites i
                      where i.node_id = n.id
                        and i.accepted_at is null and i.cancelled_at is null
                        and i.expires_at > now()))
   order by n.id;
end;
$$;

-- ---------------------------------------------------------------------------
-- realtime.messages policies (§4.2)
-- ---------------------------------------------------------------------------
--
-- realtime.messages is created by the Realtime service when it first
-- starts. Where it exists (Supabase Cloud; the local stack and self-host
-- with Realtime running) this migration creates the two policies. Where it
-- does not yet, it says so and selfhost/migrate.sh (or an operator) calls
-- ensure_realtime_board_policies() once Realtime is up. Idempotent.
--
-- Viewers, paused editors and the owner of a read-only board may join and
-- use presence but cannot broadcast. Realtime evaluates these once per join
-- and per access-token refresh, on a probe row.

create function public.ensure_realtime_board_policies()
returns boolean
language plpgsql
set search_path = ''
as $$
begin
  if to_regclass('realtime.messages') is null then
    raise notice 'realtime.messages does not exist yet; board channel policies not created. Call public.ensure_realtime_board_policies() after Realtime has started.';
    return false;
  end if;
  execute 'drop policy if exists board_channel_read on realtime.messages';
  execute 'drop policy if exists board_channel_write on realtime.messages';
  execute $p$
    create policy board_channel_read on realtime.messages
      for select to authenticated
      using (realtime.messages.extension in ('broadcast', 'presence')
             and public.can_read_board_topic((select realtime.topic())))
  $p$;
  execute $p$
    create policy board_channel_write on realtime.messages
      for insert to authenticated
      with check (
        (realtime.messages.extension = 'presence'
           and public.can_read_board_topic((select realtime.topic())))
        or
        (realtime.messages.extension = 'broadcast'
           and public.can_edit_board_topic((select realtime.topic()))))
  $p$;
  return true;
exception when insufficient_privilege then
  -- realtime.messages belongs to supabase_realtime_admin; a role that is not
  -- its owner (or a member of it) cannot add policies. Run it as
  -- supabase_admin then (selfhost/migrate.sh does).
  raise warning 'board channel policies not created (%); run public.ensure_realtime_board_policies() as the owner of realtime.messages', sqlerrm;
  return false;
end;
$$;

select public.ensure_realtime_board_policies();

-- ---------------------------------------------------------------------------
-- Function privileges
-- ---------------------------------------------------------------------------

-- Triggers and internals: nobody calls them through the API.
revoke all on function public.node_members_not_owner()                 from public, anon, authenticated;
revoke all on function public.library_nodes_ancestors()                from public, anon, authenticated;
revoke all on function public.library_nodes_moved()                    from public, anon, authenticated;
revoke all on function public.library_nodes_member_guard()             from public, anon, authenticated;
revoke all on function public.rotate_board_epochs(uuid)                from public, anon, authenticated;
revoke all on function public.sharing_active(uuid)                     from public, anon, authenticated;
revoke all on function public.normalise_email(text)                    from public, anon, authenticated;
revoke all on function public.new_link_key()                           from public, anon, authenticated;
revoke all on function public.owned_node(uuid)                         from public, anon, authenticated;
revoke all on function public.node_people_count(uuid)                  from public, anon, authenticated;
revoke all on function public.link_access_row(uuid)                    from public, anon, authenticated;
revoke all on function public.in_live_set(uuid[], uuid, integer)       from public, anon, authenticated;
revoke all on function public.raise_unless_can_edit_board(uuid, uuid, boolean) from public, anon, authenticated;
revoke all on function public.ensure_realtime_board_policies()         from public, anon, authenticated, service_role;

grant execute on function public.sharing_active(uuid)                  to service_role;
grant execute on function public.rotate_board_epochs(uuid)             to service_role;
grant execute on function public.normalise_email(text)                 to service_role;

-- Helpers the row-level security policies call as the client role, and the
-- client-facing functions.
revoke all on function public.member_role_in_scope(uuid[])             from public, anon;
revoke all on function public.node_role(uuid)                          from public, anon;
revoke all on function public.can_edit_scope(uuid[], uuid)             from public, anon;
revoke all on function public.can_edit_node(uuid)                      from public, anon;
revoke all on function public.can_read_board(uuid)                     from public, anon;
revoke all on function public.can_edit_board(uuid)                     from public, anon;
revoke all on function public.can_read_file(text)                      from public, anon;
revoke all on function public.can_upload_file(text)                    from public, anon;
revoke all on function public.board_topic(text)                        from public, anon;
revoke all on function public.can_read_board_topic(text)               from public, anon;
revoke all on function public.can_edit_board_topic(text)               from public, anon;
revoke all on function public.board_access(uuid)                       from public, anon;
revoke all on function public.invite_to_node(uuid, text, text)         from public, anon;
revoke all on function public.cancel_invite(uuid)                      from public, anon;
revoke all on function public.redeem_invites()                         from public, anon;
revoke all on function public.set_link_access(uuid, text, text)        from public, anon;
revoke all on function public.reset_link(uuid)                         from public, anon;
revoke all on function public.get_sharing(uuid)                        from public, anon;
revoke all on function public.open_node_link(uuid, text)               from public, anon;
revoke all on function public.leave_node(uuid)                         from public, anon;
revoke all on function public.set_member_role(uuid, uuid, text)        from public, anon;
revoke all on function public.remove_member(uuid, uuid)                from public, anon;
revoke all on function public.mark_node_opened(uuid)                   from public, anon;
revoke all on function public.node_people(uuid)                        from public, anon;
revoke all on function public.share_suggestions(text)                  from public, anon;
revoke all on function public.shared_with_me()                         from public, anon;
revoke all on function public.owned_share_counts()                     from public, anon;

grant execute on function public.member_role_in_scope(uuid[])          to authenticated, service_role;
grant execute on function public.node_role(uuid)                       to authenticated, service_role;
grant execute on function public.can_edit_scope(uuid[], uuid)          to authenticated, service_role;
grant execute on function public.can_edit_node(uuid)                   to authenticated, service_role;
grant execute on function public.can_read_board(uuid)                  to authenticated, service_role;
grant execute on function public.can_edit_board(uuid)                  to authenticated, service_role;
grant execute on function public.can_read_file(text)                   to authenticated, service_role;
grant execute on function public.can_upload_file(text)                 to authenticated, service_role;
grant execute on function public.board_topic(text)                     to authenticated, service_role;
grant execute on function public.can_read_board_topic(text)            to authenticated, service_role;
grant execute on function public.can_edit_board_topic(text)            to authenticated, service_role;
grant execute on function public.board_access(uuid)                    to authenticated, service_role;
grant execute on function public.invite_to_node(uuid, text, text)      to authenticated, service_role;
grant execute on function public.cancel_invite(uuid)                   to authenticated, service_role;
grant execute on function public.redeem_invites()                      to authenticated, service_role;
grant execute on function public.set_link_access(uuid, text, text)     to authenticated, service_role;
grant execute on function public.reset_link(uuid)                      to authenticated, service_role;
grant execute on function public.get_sharing(uuid)                     to authenticated, service_role;
grant execute on function public.open_node_link(uuid, text)            to authenticated, service_role;
grant execute on function public.leave_node(uuid)                      to authenticated, service_role;
grant execute on function public.set_member_role(uuid, uuid, text)     to authenticated, service_role;
grant execute on function public.remove_member(uuid, uuid)             to authenticated, service_role;
grant execute on function public.mark_node_opened(uuid)                to authenticated, service_role;
grant execute on function public.node_people(uuid)                     to authenticated, service_role;
grant execute on function public.share_suggestions(text)               to authenticated, service_role;
grant execute on function public.shared_with_me()                      to authenticated, service_role;
grant execute on function public.owned_share_counts()                  to authenticated, service_role;
