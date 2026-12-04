-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- user_preferences: one row per account with the settings that follow the
-- account to every device (rebuild-spec §9.3, §20). Today: the toolbar's
-- quick colours and the palette's "My colours". Design notes:
-- supabase/README.md.
--
-- The apps keep a copy on the device, change it there at once and send the
-- whole row when they are online (an upsert on user_id). The last row to
-- reach the server wins; `updated_at` is the server's time of that write,
-- whatever a client sends. No row means the defaults (the six quick colours
-- of spec/tokens.json, no custom colours).

create table public.user_preferences (
  user_id         uuid primary key default auth.uid()
                  references auth.users (id) on delete cascade,
  -- The toolbar's quick colours, left to right: 1 to 8 "#rrggbb" colours.
  quick_colours   text[] not null
                  check (cardinality(quick_colours) between 1 and 8
                         and array_to_string(quick_colours, ',', '?') ~ '^#[0-9a-fA-F]{6}(,#[0-9a-fA-F]{6})*$'),
  -- "My colours" in the palette: up to 16 "#rrggbb" colours.
  custom_colours  text[] not null default '{}'
                  check (cardinality(custom_colours) <= 16
                         and (cardinality(custom_colours) = 0
                              or array_to_string(custom_colours, ',', '?') ~ '^#[0-9a-fA-F]{6}(,#[0-9a-fA-F]{6})*$')),
  updated_at      timestamptz not null default now()
);

-- The server's clock, on insert as on update (set_updated_at: canvas schema).
create trigger user_preferences_updated_at
  before insert or update on public.user_preferences
  for each row execute function public.set_updated_at();

alter table public.user_preferences enable row level security;

revoke all on public.user_preferences from public, anon, authenticated;
grant select, insert, update, delete on public.user_preferences to authenticated;
grant all on public.user_preferences to service_role;

create policy user_preferences_owner on public.user_preferences
  for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));
