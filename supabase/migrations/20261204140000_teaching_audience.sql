-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Collaborative boards, phase 4: the audience topic (spec/collaboration.md
-- §7.5). Reactions come from viewers too, and viewers cannot broadcast on a
-- board's main topic, so every device on a board also joins
-- 'board:<id>:<epoch>:audience', where anyone who can read the board may
-- broadcast. No presence is used on it. The main topic's parser and
-- policies are unchanged.
--
-- Comment pins (§7.6) are board items (kind 5). Their author is not the
-- account id but a per-board **author token** (§7.6.2): 16 random bytes per
-- (board, user), issued and resolved here. The row goes with the account
-- and with the board, so after an account is deleted its comments resolve
-- to nobody ("Former member"): what the person added stays, no longer
-- linked to their name or account (privacy policy §5).

-- 'board:<canonical lower-case uuid>:<decimal epoch>:audience'; no row otherwise.
create function public.board_audience_topic(p_topic text)
returns table (board_id uuid, epoch bigint)
language sql
immutable
set search_path = ''
as $$
  select (m[1])::uuid, (m[2])::bigint
    from regexp_match(p_topic,
           '^board:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}):(0|[1-9][0-9]{0,17}):audience$') m
   where m is not null
$$;

create function public.can_read_audience_topic(p_topic text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
      from public.board_audience_topic(p_topic) t
      join public.boards b on b.id = t.board_id and b.channel_epoch = t.epoch
     where public.can_read_board(b.id))
$$;

-- ---------------------------------------------------------------------------
-- Comment author tokens (§7.6.2)
-- ---------------------------------------------------------------------------

create table public.board_author_tokens (
  board_id   uuid not null references public.boards (id) on delete cascade,
  user_id    uuid not null references auth.users (id) on delete cascade,
  token      uuid not null unique default gen_random_uuid(),
  created_at timestamptz not null default now(),
  primary key (board_id, user_id)
);

-- Clients never read the table; only the two functions below do.
alter table public.board_author_tokens enable row level security;
revoke all on table public.board_author_tokens from public, anon, authenticated;

-- This account's token on the board (created on first use). Needs
-- can_edit_board: only those who may write comments get one.
create function public.get_or_create_author_token(p_board_id uuid)
returns uuid
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_user  uuid := auth.uid();
  v_token uuid;
begin
  if v_user is null then
    raise exception 'not signed in' using errcode = '42501';
  end if;
  if not public.can_edit_board(p_board_id) then
    raise exception 'cannot edit this board' using errcode = '42501';
  end if;
  insert into public.board_author_tokens (board_id, user_id)
       values (p_board_id, v_user)
  on conflict (board_id, user_id) do nothing;
  select t.token into v_token
    from public.board_author_tokens t
   where t.board_id = p_board_id and t.user_id = v_user;
  return v_token;
end;
$$;

-- Every author token of the board with the account it stands for and that
-- account's profile, for anyone who can read the board. A deleted account
-- has no row: its comments show "Former member". Whether the account is
-- still on the board is the client's question (node_people).
create function public.comment_authors(p_board_id uuid)
returns table (token uuid, user_id uuid, display_name text, colour smallint)
language sql
stable
security definer
set search_path = ''
as $$
  select t.token, t.user_id, p.display_name, p.colour
    from public.board_author_tokens t
    left join public.profiles p on p.user_id = t.user_id
   where t.board_id = p_board_id
     and public.can_read_board(p_board_id)
   order by t.token
$$;

-- The policies of every board topic, the audience topic's included
-- (replaces the phase-1 version; idempotent). Realtime evaluates them once
-- per join and per access-token refresh, on a probe row.
create or replace function public.ensure_realtime_board_policies()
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
  execute 'drop policy if exists board_audience_read on realtime.messages';
  execute 'drop policy if exists board_audience_write on realtime.messages';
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
  -- §7.5: everyone who can read the board may send and receive reactions.
  execute $p$
    create policy board_audience_read on realtime.messages
      for select to authenticated
      using (realtime.messages.extension = 'broadcast'
             and public.can_read_audience_topic((select realtime.topic())))
  $p$;
  execute $p$
    create policy board_audience_write on realtime.messages
      for insert to authenticated
      with check (realtime.messages.extension = 'broadcast'
                  and public.can_read_audience_topic((select realtime.topic())))
  $p$;
  return true;
exception when insufficient_privilege then
  raise warning 'board channel policies not created (%); run public.ensure_realtime_board_policies() as the owner of realtime.messages', sqlerrm;
  return false;
end;
$$;

select public.ensure_realtime_board_policies();

revoke all on function public.ensure_realtime_board_policies() from public, anon, authenticated, service_role;
revoke all on function public.board_audience_topic(text)       from public, anon;
revoke all on function public.can_read_audience_topic(text)    from public, anon;
grant execute on function public.board_audience_topic(text)    to authenticated, service_role;
grant execute on function public.can_read_audience_topic(text) to authenticated, service_role;
revoke all on function public.get_or_create_author_token(uuid) from public, anon;
revoke all on function public.comment_authors(uuid)            from public, anon;
grant execute on function public.get_or_create_author_token(uuid) to authenticated, service_role;
grant execute on function public.comment_authors(uuid)            to authenticated, service_role;
