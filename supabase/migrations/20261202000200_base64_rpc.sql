-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Base64 variants of the board functions (supabase/README.md "Over the
-- wire").
--
-- PostgREST sends and accepts `bytea` in JSON as a hex string ("\x0102…"),
-- twice the size of the bytes. Board bodies are already DEFLATE-compressed,
-- so HTTP compression gets little of that back. These wrappers carry the
-- same bodies as base64 text (4/3 of the size) and are what both clients
-- call; the bytea functions stay as the single implementation.
--
-- SECURITY INVOKER: each wrapper only converts its argument or result and
-- calls the function it wraps, which does its own checks (auth.uid() against
-- the board's owner, or row-level security). Signed-out callers cannot
-- execute them.

-- Postgres' encode(…, 'base64') breaks lines every 76 characters; clients
-- get one unbroken string. decode(…, 'base64') accepts either.
create function public.to_base64(p_bytes bytea)
returns text
language sql
immutable
strict
parallel safe
set search_path = ''
as $$
  select translate(encode(p_bytes, 'base64'), E'\n', '')
$$;

create function public.append_patch_b64(
  p_board_id uuid,
  p_patch_id uuid,
  p_body     text
)
returns bigint
language sql
security invoker
set search_path = ''
as $$
  select public.append_patch(p_board_id, p_patch_id, decode(p_body, 'base64'))
$$;

create function public.compact_board_b64(
  p_board_id uuid,
  p_snapshot text,
  p_seq      bigint
)
returns boolean
language sql
security invoker
set search_path = ''
as $$
  select public.compact_board(p_board_id, decode(p_snapshot, 'base64'), p_seq)
$$;

create function public.board_changes_b64(
  p_board_id  uuid,
  p_after_seq bigint default 0
)
returns table (kind text, seq bigint, body text)
language sql
stable
security invoker
set search_path = ''
as $$
  select c.kind, c.seq, public.to_base64(c.body)
    from public.board_changes(p_board_id, p_after_seq) c
   order by c.seq, c.kind desc
$$;

revoke all on function public.to_base64(bytea)                         from public, anon;
revoke all on function public.append_patch_b64(uuid, uuid, text)       from public, anon;
revoke all on function public.compact_board_b64(uuid, text, bigint)    from public, anon;
revoke all on function public.board_changes_b64(uuid, bigint)          from public, anon;

grant execute on function public.to_base64(bytea)                      to authenticated, service_role;
grant execute on function public.append_patch_b64(uuid, uuid, text)    to authenticated, service_role;
grant execute on function public.compact_board_b64(uuid, text, bigint) to authenticated, service_role;
grant execute on function public.board_changes_b64(uuid, bigint)       to authenticated, service_role;
