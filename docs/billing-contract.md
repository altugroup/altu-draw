# Billing, account and maintenance: the contract

What the database, the web server routes and the two clients agree on
(phases 2b and 2c). The SQL is in `supabase/migrations/20261202000400_billing.sql`,
`…000500_plan_lock.sql`, `…000600_withdrawal_info.sql` and
`…000700_consent_retention.sql` (tests:
`supabase/tests/billing.test.sql`, `plan_lock.test.sql`, `consents.test.sql`); the routes
are in `web/src/app/api/**` on top of `web/src/server/**`.

## Rules

- Self-hosted copies run with billing off and everything unlocked. One flag
  decides: `app_config.billing_enabled` (default `false`).
- A free account keeps full read, export and delete of everything it has.
  What is refused, by the database:
  - creating (or restoring from the Trash) a canvas at or beyond
    `free_max_canvases` — `PT402` `plan_limit_canvases`;
  - recording a NEW image file beyond `free_max_bytes`, where one is set
    (none is at launch) — `PT402` `plan_limit_bytes`;
  - changing the content or the name of a **read-only** canvas — `PT403`
    `board_read_only` (see "Read-only canvases" below).
- **Read-only canvases.** When an account stops being entitled while it has
  MORE live canvases than `free_max_canvases`, the `free_max_canvases` most
  recently edited live canvases stay editable and every other canvas becomes
  read-only: open, export, move and delete work; drawing, compaction and
  renaming do not. The editable set is frozen at that moment; it is not a
  rolling "latest three" and the account cannot change it. An account that
  is within the limit when it lapses keeps editing everything.
- Notes, images and exports never pass through the web server. Server routes
  handle identifiers only (user ids, subscription ids, storage object names).

## Tables (all in `public`, row-level security on)

```
app_config        id boolean primary key default true check (id)      -- one row
                  billing_enabled boolean not null default false
                  free_max_canvases integer default 3                  -- null = unlimited
                  free_max_bytes bigint default null                   -- null = unlimited
                  -- Do not set free_max_bytes for the hosted service without first updating terms §3 (lapse paragraph) and the pre-purchase/landing text, per ALTU DRAW LAWYER.
                  updated_at timestamptz not null default now()
                  -- authenticated: select. service_role: all.

subscriptions     source text  check in ('apple','stripe','manual')
                  external_id text      -- Stripe subscription id / Apple originalTransactionId / free text
                  primary key (source, external_id)
                  user_id uuid null references auth.users on delete cascade   -- null: an Apple purchase not linked to an account yet
                  product_id text not null
                  status text check in ('active','grace','billing_retry','expired','revoked')
                  current_period_end timestamptz null     -- for 'grace' this is when the grace period ends
                  will_renew boolean not null default false
                  environment text not null default 'production'   -- 'production' | 'sandbox' | 'test'
                  created_at, updated_at timestamptz not null default now()
                  -- authenticated: select own rows. No client writes. service_role: all.

billing_customers user_id uuid primary key references auth.users on delete cascade
                  stripe_customer_id text unique not null
                  created_at timestamptz not null default now()
                  -- service_role only.

billing_events    source text check in ('apple','stripe','internal'), event_id text, primary key (source, event_id)
                  type text not null
                  received_at timestamptz not null default now()
                  processed_at timestamptz null    -- null: received, not finished; a redelivery is processed again
                  extract jsonb not null default '{}'   -- minimised: ids, status, dates. Never an email, never the raw payload.
                  -- service_role only. Rows older than 30 days are deleted (prune job / purge route).

billing_consents  id uuid primary key default gen_random_uuid()
                  user_id uuid null references auth.users on delete set null   -- null: the account was deleted (see below)
                  kind text check in ('immediate_start','withdrawal','withdrawal_info')
                  reference text null     -- checkout session id / subscription id; removed when the account is deleted
                  stripe_subscription_id text null   -- set by the webhook when the checkout completes, and by the withdrawal route
                  detached_at timestamptz null       -- when the account was deleted; check: user_id or detached_at is set
                  created_at timestamptz not null default now()
                  version text null       -- withdrawal_info: which version of the information was shown (required for that kind)
                  details jsonb not null default '{}'   -- a JSON object; withdrawal_info: { lang, plan, surface, confirmed_by_client }. Codes only.
                  -- service_role only. (Checklist B3/B4: stored with timestamp.)
                  -- version, details and the wider kind check: migration 20261202000600_withdrawal_info.sql.

account_deletions user_id uuid primary key, deleted_at timestamptz not null default now()
                  -- No foreign key. RLS on, no client grants. service_role: all. Rows older than 35 days are deleted.

boards            + edited_at timestamptz null    -- last content change (append_patch); null = never drawn on. Compaction does not count.
                  + read_only boolean not null default false   -- set and cleared by apply_plan_lock only
                  -- authenticated: select own rows (as before); no client writes.

plan_locks        user_id uuid primary key references auth.users on delete cascade   -- one row per account that is frozen now
                  frozen_at timestamptz not null    -- when the set was chosen
                  lapsed_at timestamptz not null    -- when the account stopped being entitled, as far as the data says
                  editable uuid[] not null          -- the canvases that stayed editable, most recent first; never changes
                  -- service_role only.

legacy_imports    user_id uuid primary key references auth.users on delete cascade
                  started_at timestamptz not null default now(), finished_at timestamptz null
                  -- the one import window of an account (see legacy_import_begin). service_role only.

library_nodes     + deleted_at timestamptz null   -- set by trigger when `deleted` becomes true, cleared when it becomes false
                  -- a value sent by a client is ignored; service_role may set it
```

## Functions

- `is_entitled(p_uid uuid) returns boolean` — `security definer`, `stable`.
  True when billing is disabled, or the account has a `subscriptions` row with
  status `active` or `grace` and `current_period_end` null or
  `> now() - interval '1 day'` (the slack). Execute: `service_role` only.
- `get_billing_state() returns jsonb` — for the signed-in caller
  (`authenticated`; `28000` when signed out):

  ```json
  { "billing_enabled": true, "entitled": false,
    "source": "apple" | "stripe" | "manual" | null,
    "product_id": "se.altu.draw.plus.yearly" | null,
    "status": "active" | "grace" | "billing_retry" | "expired" | "revoked" | null,
    "period_end": "2027-01-01T00:00:00+00:00" | null,
    "will_renew": false,
    "trial_eligible": true,
    "limits": { "max_canvases": 3, "max_bytes": null },
    "usage":  { "canvases": 2, "bytes": 123456 },
    "read_only_canvases": ["<canvas id>", "…"],
    "frozen_at": "2026-12-02T10:00:00+00:00" | null }
  ```

  `source`/`product_id`/`status`/`period_end`/`will_renew` describe the row
  that grants access (`active` before `grace`), else the newest row of the
  account (by `created_at`), else null/false. `period_end` is the JSON form
  of a `timestamptz` (ISO 8601 with offset).
  `trial_eligible` is true when the account has never had a subscription row.
  `limits` are the configured free-tier limits, always (a client gates only
  when `billing_enabled && !entitled`). `usage.canvases` counts canvases that
  are not in the Trash; `usage.bytes` is the sum of `byte_size` over the
  account's distinct file hashes in `board_files`.
  `read_only_canvases` holds the ids of the account's read-only canvases,
  the ones in the Trash included, sorted; `[]` when there are none (always
  `[]` for an entitled account and with billing off). `frozen_at` is when
  the set was chosen, else null. The function is `volatile` (call it with
  POST): it first runs `apply_plan_lock` for the caller, so the answer is
  current even when no store event arrived at the moment the plan ended.
  The same flag can be read as `boards.read_only` (select own rows).
- Enforcement triggers (`security definer`), error **SQLSTATE `PT402`**.
  PostgREST answers HTTP 402 with this body (match on `code` and `message`;
  `details` is for people and may change):

  ```json
  {"code":"PT402","details":"The free plan allows 3 boards.","hint":null,"message":"plan_limit_canvases"}
  ```

  The check goes by the row's owner, so it holds for `service_role` too. A
  request that names another account as owner is passed on to row-level
  security (`42501`).
  - `library_nodes`: before insert of `kind = 'canvas'` with `deleted = false`,
    and before an update that takes a canvas out of the Trash
    (`deleted` true → false): refused with message `plan_limit_canvases` when
    not entitled and the account already has `free_max_canvases` live canvases.
    An insert whose id already exists is not refused (`on conflict do nothing`
    retries from the outbox stay safe — the check runs before the conflict, so
    it must itself let an existing id through).
  - `board_files`: before insert, refused with message `plan_limit_bytes` when
    not entitled, `free_max_bytes` is not null, the hash is new to the
    account, and `usage.bytes + new.byte_size > free_max_bytes`.
    An insert is also let through while the account's legacy import window
    is open (`legacy_import_begin`).
  - Not checked by these two: selects, updates of parent/order, deletes,
    stickers.
- **Read-only canvases** (`20261202000500_plan_lock.sql`), error
  **SQLSTATE `PT403`**; PostgREST answers HTTP 403:

  ```json
  {"code":"PT403","details":"This board is read-only on the free plan.","hint":null,"message":"board_read_only"}
  ```

  Raised by `append_patch`, `append_patch_b64`, `compact_board`,
  `compact_board_b64` and by an update of `library_nodes.name` of a canvas,
  when `boards.read_only` is set. A retry of a patch that was stored before
  the freeze (same `patch_id`) is still answered with its seq. Everything
  else works on a read-only canvas: `board_changes(_b64)`, updates of
  `parent_id`/`sort_order` (a move is organisation, not content), moving it
  to the Trash, the hard delete, `unused_board_files` and file clean-up.
  `board_files` inserts are not refused (the file is uploaded before the
  patch that would show it; the patch is what is refused).
  - `apply_plan_lock(p_uid uuid) returns boolean` — `security definer`,
    `service_role` only; idempotent; returns whether the account is frozen
    afterwards. Entitled (or billing off, or `free_max_canvases` null): ends
    the freeze — deletes the `plan_locks` row and clears every `read_only`.
    Frozen and live canvases ≤ limit (the Trash is not counted): ends the
    freeze the same way, canvases in the Trash included. Frozen and a canvas
    exists that is neither in `editable` nor read-only (it arrived through
    the legacy import): makes it read-only. Not frozen, not entitled, live
    canvases > limit: **freezes** — keeps the `free_max_canvases` live
    canvases with the latest `coalesce(boards.edited_at, boards.created_at)`
    (ties: later `library_nodes.created_at`, then higher id), records them
    in `plan_locks.editable`, sets `read_only` on every other canvas of the
    account (also the ones in the Trash), and stores `lapsed_at` = the
    latest of the account's subscription ends (`current_period_end` + the
    one-day slack for `active`/`grace` rows whose period ran out; otherwise
    the earlier of `current_period_end` and the row's `updated_at`), never
    later than now; now when there was never a subscription.
  - When it runs: a trigger on every insert, update and delete of
    `subscriptions` (so every webhook and notification that changes a
    status applies it in the same transaction); `get_billing_state()`;
    `append_patch`/`compact_board` (before the board row is locked, for the
    caller's own account); before a canvas is renamed or moved to the
    Trash, and again after it went to the Trash; `legacy_import_end()`; the
    daily maintenance route through `apply_plan_locks(p_limit integer
    default 1000) returns integer` (`service_role` only: every frozen
    account and every account over the limit). Switching
    `billing_enabled` off clears every freeze at once (trigger on
    `app_config`). Because every write path applies the rule before it
    writes, no edit can land between the end of the plan and the freeze:
    the set is the one that was most recently edited when Plus ended, not
    when someone happened to call. A refused request rolls its own
    transaction back, so a freeze first computed inside a refused write is
    stored by the next `get_billing_state` or successful write; the result
    is the same either way.
  - Taking a canvas out of the Trash stays refused (`PT402`) while the
    account has `free_max_canvases` live canvases or more, so a frozen
    account can restore nothing, and the Trash is no way around the rule.
    Deleting an editable canvas does not make a read-only one editable.
  - Subscribing again ends the freeze at once; the next lapse chooses
    afresh. With billing off nothing is ever read-only.
  - `legacy_import_begin() returns timestamptz` / `legacy_import_end()
    returns void` — `authenticated`. The one-time import of what a web
    browser held before accounts: between the two calls (at most 24 hours,
    one window per account, ever; `begin` answers when it closes, or null
    when the account has had its window) canvases beyond the limit are
    accepted and no freeze is started, so every old canvas arrives with its
    content; `end` applies the rule. In an account that is already frozen
    the imported canvases become read-only at `end`. The iPad never calls
    these.
- `purge_candidates(p_days integer default 30, p_limit integer default 200)
  returns table (id uuid, owner_id uuid, kind text)` — `service_role` only:
  nodes with `deleted` and `deleted_at < now() - p_days days`, canvases first,
  then folders that have no child row left (no row at all with the folder as
  `parent_id`, deleted or not; a folder whose trashed canvases are purged in
  one round is listed in the next). Per canvas the route calls
  `unused_board_files(id)` (it works for `service_role`), deletes those
  objects, then the node.
- `orphan_files(p_limit integer default 500) returns table (path text)` —
  `service_role` only, reads `storage.objects` (never writes it): objects in
  bucket `files` older than one hour whose `{owner}/{hash}.{ext}` name has no
  `board_files` row of that owner and hash and no non-deleted sticker of that
  owner listing the hash.
- `prune_operational_data() returns void` — `service_role` only; deletes
  `auth.audit_log_entries` older than 30 days, `billing_events` older than
  30 days, `account_deletions` older than 35 days, and `billing_consents`
  rows of deleted accounts three years after `detached_at`. Scheduled daily with
  `pg_cron` (job `altu-draw-prune-operational-data`, 03:23 UTC) when that
  extension can be created; skipped with a notice otherwise (the purge route
  calls it too).

## Server routes

All are Node runtime, pinned to `arn1`, JSON in and out, errors as
`{ "error": "<code>" }`. Authenticated ones take
`Authorization: Bearer <Supabase access token>`. Each answers 404 when its
environment keys are absent. See `docs/BILLING.md` for the full table.

| Path | Auth | For |
|---|---|---|
| `POST /api/billing/stripe/checkout` | Bearer | `{ plan, lang?, immediate_start?, withdrawal_info_version? }` → `{ url }` |
| `POST /api/billing/stripe/portal` | Bearer | `{ lang? }` → `{ url }` |
| `POST /api/billing/stripe/webhook` | `Stripe-Signature` | Stripe events → `subscriptions` |
| `POST /api/billing/stripe/withdraw` | Bearer | `{}` → eligibility (`deadline`: the instant the period ends, exclusive; `last_day`: the date to show, `YYYY-MM-DD` in Swedish time); `{ confirm: true, email, lang? }` → withdrawn (plain Stripe only) |
| `GET\|POST /api/billing/renewal-reminders` | `Bearer $CRON_SECRET` | yearly renewal reminder emails (plain Stripe only) |
| `POST /api/billing/apple/notifications` | Apple's signature | App Store Server Notifications V2 → `subscriptions` |
| `POST /api/billing/apple/sync` | Bearer | `{ signedTransaction, signedRenewalInfo? }` → `{ entitled, status, product_id, period_end, will_renew }`; 409 `belongs_to_another_account` |
| `POST /api/account/delete` | Bearer, signed in again within 10 minutes | `{ confirm: true, acknowledge_apple? }` → `{ deleted: true, apple_subscription_active }`; 403 `reauth_required`, 409 `apple_subscription_active` |
| `GET\|POST /api/maintenance/purge` | `Bearer $CRON_SECRET` | → `{ canvases, folders, files, orphans, errors, more }`; also prunes the logs and runs `apply_plan_locks()` |

Conventions the routes share:

- `subscriptions.product_id` is `se.altu.draw.plus.monthly` or
  `se.altu.draw.plus.yearly` for every source; the Stripe webhook maps the
  two configured price ids to them.
- `revoked` is set by a withdrawal or a refund and is not overwritten by a
  later "cancelled" event.
- Deleting an account removes its `subscriptions` and `billing_customers`
  rows (foreign keys cascade). Its `billing_consents` rows outlive it,
  pseudonymised (`20261202000700_consent_retention.sql`): a row that names a
  Stripe subscription is kept with `user_id` and `reference` (the checkout
  session id) set to null and `detached_at` set; what is left is the kind,
  the version and details of what was shown, the times and the Stripe
  subscription id — no email, no account id. A row without a Stripe
  subscription (a checkout that was never completed) is deleted with the
  account. The database does this itself (foreign key `on delete set null`
  and two triggers), whichever way the auth user is deleted; the deletion
  route first asks Stripe for the subscription of any checkout whose rows
  the webhook has not linked yet. A kept row is deleted three years after
  `detached_at` by `prune_operational_data()`. Apart from these and the
  `account_deletions` row, nothing of the account is kept.
- A client that moves a folder to the Trash marks every folder and canvas
  inside it as deleted too; `purge_candidates` relies on it.

## What a client does with read-only canvases (web today; the iPad mirrors it)

- Read `read_only_canvases` from `get_billing_state()` whenever the plan is
  read (start, front, online, the library's 30 s timer, after any `PT402` or
  `PT403`), and keep it on the device so it is known offline. A canvas is
  read-only when `billing_enabled && !entitled` and its id is in the list.
- A read-only canvas opens, pans, zooms and exports; every tool, shortcut,
  paste, drop, undo and redo is off at the engine boundary; the board shows
  the persistent notice with Subscribe and Export; the library marks it and
  disables Rename. Move and Delete stay.
- A save the server answers with `PT403` (made offline, or just before the
  plan ended) is NOT dropped and does not block the queue: the device's copy
  of the board keeps it, the outbox entry is set aside, the board shows the
  second notice ("… saved on this device only …"), and that device's export
  contains it. Signing out while such changes (or any unsent ones) are on
  the device first warns that they are lost, with Export and Sign out
  anyway. It is sent when a later `get_billing_state` says the account
  is entitled, or no longer lists that canvas. A rename answered with
  `PT403` is taken back (the server's name is shown again).
- Before creating or restoring, the client checks the limit as before
  (`usage.canvases` + new ≤ `max_canvases`); the server decides.

## Sharing and lapse (issue #11; specified, not built)

The behaviour and the SQL contract are in
[spec/collaboration.md](../spec/collaboration.md) §2 and §3. Boards and
folders (library nodes) can be shared; everything inside a shared folder is
owned by the folder's owner. In short:

- **Sharing needs the owner's Plus.** `sharing_active(owner)` =
  `app_config.sharing_enabled and is_entitled(owner)`. It gates
  `invite_to_node` and turning on link access (`PT402`
  `plan_required_sharing`), `open_node_link` (`PT403` `sharing_paused`),
  `redeem_invites` (invites of a paused owner stay pending) and members'
  writes: patches (`append_patch` / `compact_board`) and library changes in
  a shared tree (`PT403` `sharing_paused`). Viewers' writes are `PT403`
  `board_view_only`.
- **Guests join free.** Shared items are the owner's nodes, not the
  guest's, so they are not counted in the guest's `usage.canvases` and never
  frozen by the guest's `apply_plan_lock`. A guest's own plan never affects
  items shared with them.
- **Ownership stays single.** A board or folder an editor creates inside a
  shared folder is owned by the folder's owner: it counts toward the
  owner's canvases (`library_nodes_plan_limit` counts against
  `new.owner_id`, also for an editor's insert), its images go to the
  owner's Storage folder and count against the owner (`board_files_plan_limit`
  checks `new.owner_id`, the board's owner), and it follows the owner's
  lapse rule and Trash.
- **The owner's Plus ends → sharing paused** for everything they share,
  whole folder trees included: members keep read and export, cannot edit,
  and are offered "Duplicate to my boards" (new canvases of their own,
  counted toward their limit, `PT402` `plan_limit_canvases` past it). Links
  admit nobody new and pending invites wait; nothing is revoked. The owner
  follows the frozen-3 rule above unchanged. Subscribing again resumes
  sharing with the same people, links and invites. `append_patch` and
  `compact_board` run `apply_plan_lock` for the **board's owner** (not the
  caller) before the row lock.
- **Billing off:** `is_entitled` is true, so sharing is active whenever
  `sharing_enabled` is on; nothing is paused.
- A member's refused save is set aside like a read-only one (above) and
  offered as "Save as copy" (collaboration.md §8.2).
- **Server route (phase 1b):** `POST /api/boards/invite-email` (lead-owned,
  Bearer, `{ invite_id }` only) sends the invitation email through Brevo
  with the inviter's display name and the board URL, never a title or a
  message (collaboration.md §1.7).
