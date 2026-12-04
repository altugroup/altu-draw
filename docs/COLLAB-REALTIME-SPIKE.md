# Issue #11, phase 0: Supabase Realtime spike

Status: research only (2026-12-04). No code, no migration, and no change to any
Supabase project was made. Plan: `~/.claude/plans/recursive-nibbling-pie.md`
(sections "Transport" and "Risks").

The question: is Supabase Realtime (Pro plan, project `altu-draw`,
`eu-north-1`, organisation Altu Group AB) viable and affordable for live boards,
and what throttling numbers should the clients use?

## Summary

1. **It works technically.** Private channels with RLS on `realtime.messages`
   fit the `can_read_board` / `can_edit_board` design. Limits on Pro are well
   above what we need per room: 3,000 KB payloads, 100 channels per connection,
   and binary payloads.
2. **Cost is set by message count, not by bytes.** Every broadcast is billed as
   1 send plus 1 per receiving client, at **$2.50 per million** above 5 M
   messages a month (the 5 M is shared by the whole organisation). With the
   plan's traffic as written (20 Hz strokes, 10 Hz cursors), a group of 4 costs
   about **$2.06 per room-hour**. That is far above budget.
3. **With the throttling proposed here** (250 ms stroke batches played back on
   the receiver, cursors piggybacked or at 2 Hz with idle suppression, presence
   only on change), the cost falls to about **$0.21 per room-hour**, roughly 10×
   less. Per Plus subscriber that is between **2.5 SEK and 10 SEK a month**,
   depending on how many people in each group are Plus subscribers (see
   scenario C). The 4.9 SEK target (10 % of 49 SEK) is met only when most group
   members are Plus or real drawing time is below the 40 % assumed. It is not
   met for a subscriber who brings three free guests to every session.
4. **Blocker before any launch: the organisation-wide quota.** Realtime peak
   connections are **summed across all projects in the organisation**, and the
   spend cap restricts the **whole organisation** once a quota is exceeded. The
   org is already at 2,044/500 because of another project. With the spend cap
   on, `altu-draw` is exposed to restrictions caused by that other project.
   Those restrictions include 402 responses for all API calls, so this affects
   today's REST and Auth too, not only Realtime. Fix before phase 1: move
   `altu-draw` to its own organisation, or turn the spend cap off. See §1.6.
5. **Kicking a member is not instant with Realtime.** Policies are cached per
   connection until the next join or `access_token` refresh, so a removed
   member keeps receiving until their JWT expires. Expiry is 3,600 s in this
   project. Use **topic-epoch rotation** (§2.3) to make a kick take effect
   within seconds.
6. **Data residency:** Realtime is a global cluster. Clients connect to the
   nearest node. Nothing is stored (unless we use Broadcast replay, which
   stores in our own database in eu-north-1), but transit is not guaranteed to
   be EU-only. Ask LAWYER (§3).
7. **Self-host:** the `supabase/realtime` image supports private channels and
   authorisation. Adding it back to `selfhost/` is a contained change (§4).
8. **Recommendation:** build on Realtime behind the `RealtimeTransport`
   interface, using the throttle profile **P2** below. Plan a self-run EU
   WebSocket relay for the high-rate `live` and `cursor` streams once Realtime
   overage passes about **$100 a month**, or once the measured cost per Plus
   subscriber passes **2.5 SEK**. Run the load test in §7 before phase 3.

## 1. Pricing and quotas (Pro)

Sources (all fetched 2026-12-03/04; none of the pages shows a "last updated"
date):

- [S1] Realtime limits, https://supabase.com/docs/guides/realtime/limits
- [S2] Realtime pricing, https://supabase.com/docs/guides/realtime/pricing
- [S3] Manage Realtime Messages usage, https://supabase.com/docs/guides/platform/manage-your-usage/realtime-messages
- [S4] Manage Realtime Peak Connections usage, https://supabase.com/docs/guides/platform/manage-your-usage/realtime-peak-connections
- [S5] Cost control / Spend cap, https://supabase.com/docs/guides/platform/cost-control
- [S6] Billing FAQ, https://supabase.com/docs/guides/platform/billing-faq
- [S7] Realtime settings, https://supabase.com/docs/guides/realtime/settings
- [S8] Pricing page, https://supabase.com/pricing
- [S9] Realtime Authorization, https://supabase.com/docs/guides/realtime/authorization
- [S10] Realtime architecture, https://supabase.com/docs/guides/realtime/architecture
- [S11] Broadcast, https://supabase.com/docs/guides/realtime/broadcast
- [S12] Presence, https://supabase.com/docs/guides/realtime/presence
- [S13] Realtime protocol, https://supabase.com/docs/guides/realtime/protocol
- [S14] Upstream self-host compose, https://github.com/supabase/supabase/blob/master/docker/docker-compose.yml (fetched 2026-12-04, `supabase/realtime:v2.177.1`)

### 1.1 Included quota and overage

| Item | Pro included | Overage | Source |
|---|---|---|---|
| Realtime messages | 5 million / month | $2.50 per 1 M, billed in whole 1 M packages | S2, S3, S8 |
| Realtime peak connections | 500 | $10 per 1,000, billed in whole packages | S2, S4, S8 |
| Max message size | 3 MB | none | S8 |

### 1.2 How messages are counted

- **Broadcast:** "one message sent plus one message per subscribed client that
  receives it". For example, one broadcast heard by 4 clients counts as 5
  messages. The sender is not counted as a recipient unless `self: true` is set
  (avoid `self`; use `ack` if confirmation is needed) [S3, S11].
- **Presence** counts too ("Includes database changes, Broadcast and
  Presence") [S3]. Every presence change is sent to every subscriber on the
  channel [S12].
- **Postgres Changes:** 1 message per listening client [S3]. We don't use them.
- **Server-side subscribers** are billed for every message they receive. To
  send from a server, use `httpSend` or REST and don't subscribe [S3, S11].
- **Heartbeats:** the Phoenix `heartbeat` (at least every 25 s, topic
  `phoenix`) is a protocol keepalive [S13]. It is not listed as a billed
  message type in [S3]. **Assumption: not billed; confirm in the load test.**
- **Cost is per message, not per byte.** Batching more points into fewer
  messages is the main lever. Bytes count only toward organisation egress
  (§1.7).
- **Rate limits count deliveries too.** In "Max events per second", "an event
  is a message sent by a client or delivered to one, so one broadcast to 100
  subscribers counts as 100 events" [S7].

### 1.3 Rate and size limits (per project) [S1]

| Limit | Pro, spend cap **on** | Pro, spend cap **off** |
|---|---|---|
| Concurrent connections | 500 | 10,000 |
| Messages per second (rolling 1-minute average, includes deliveries) | 500 | 2,500 |
| Channel joins per second | 500 | 2,500 |
| Channels per connection | 100 | 100 |
| Presence keys per object | 10 | 10 |
| Presence messages per second | 50 | 1,000 |
| Presence calls per client per 30 s | 5 | 5 |
| Broadcast payload size | 3,000 KB | 3,000 KB |
| Broadcast replay retention / messages per request | 72 h / 25 | 72 h / 25 |

What happens when a limit is exceeded [S1, S7]:
- A join over a limit is refused with `too_many_channels`,
  `too_many_connections` or `too_many_joins`.
- If the project sends too many messages per second, channels are closed with
  "Too many messages per second". supabase-js rejoins automatically.
- Too many presence events closes the channel. A client that goes over the
  per-client presence limit is closed with "Client presence rate limit
  exceeded".
- Oversized broadcasts are **dropped silently**; the sender learns about it only
  with `ack`.

The Realtime settings for rate and payload limits "are only editable while
your organization's spend cap is disabled" [S7]. They include Max concurrent
clients, Max events per second, Max presence events per second and Max
payload. **These are our server-side cost guard, and we can set them only when
the spend cap is off.**

Implication: **a single 31-person lecture with the plan's original traffic
(about 605 msg/s) already exceeds the 500 msg/s limit that applies with the
spend cap on.** With all 31 participants sending cursors it reaches about
9,900 msg/s, which exceeds even the 2,500 msg/s limit without the cap.

### 1.4 Per project or per organisation?

- **Plan and spend cap:** per organisation ("Each organization only has a
  single subscription", and the Spend Cap is configured per organisation)
  [S5, S6].
- **Messages:** usage is reported as "the organization's Realtime messages",
  so in practice the 5 M quota is shared by the org's projects [S3]. The page
  doesn't say this outright.
- **Peak connections:** tracked per project, **then "the totals from all
  projects are summed"** [S4]. The other project's 2,044 peak therefore uses up
  the org's 500 quota, and every `altu-draw` connection is overage.
- **Rate limits** (§1.3) are per project.

### 1.5 What the spend cap does

- Realtime Messages and Realtime Peak Connections are both covered by the cap.
  When a quota is exceeded, "further usage of that item is disallowed until the
  next billing cycle" [S5]. The docs don't say whether that means throttling,
  refused joins or disconnection. The per-project limits (500 connections,
  500 msg/s) are enforced as refused joins and closed channels (§1.3).
- The organisation gets an email and a grace period of unstated length. After
  that, the Fair Use Policy applies [S6]. Restrictions can include pausing
  projects, read-only databases, **402 for all API requests**, and blocked
  launches or transfers. They are "**generally applied to all projects of the
  restricted organization**" [S6]. There is no second grace period, and
  restrictions lift at the next billing cycle or when the cap is turned off.

### 1.6 Consequence for `altu-draw`: decision needed before phase 1

`altu-draw` is in Altu Group AB (`docs/SUPABASE-CLOUD-SETUP.md`), the same
organisation as the project that is at 2,044/500 with the spend cap on. A new
project would not escape that: connections are summed and restrictions apply to
the whole organisation. Options:

- **(a) Recommended: move `altu-draw` to its own organisation.** It then gets
  its own Pro subscription ($25 a month base plus compute) and its own 500
  connections and 5 M messages. Turn its spend cap **off**, so the 2,500 msg/s
  and 10,000-connection limits apply and the Realtime settings can be used as
  a hard ceiling. Add billing alerts. This also isolates `altu-draw` from the
  other project's fair-use exposure.
- **(b)** Turn the spend cap off for Altu Group AB. At today's level the other
  project's connection overage would be about $20 a month (1,544 over, so 2
  packages). This is cheap, but both projects' spend becomes uncapped and they
  share one message quota.

Either way, **the spend cap has to be off for phase 3 at scale**. Scenario C's
peak (§5) is above 500 msg/s. Plan ownership changes and project transfers go
through the user (lead session).

### 1.7 Egress

Realtime bytes count toward the organisation's egress quota, which is shared
with Storage, Auth and Functions [S6]. At the P2 profile, about 25 MB of
deliveries per room-hour (live batches about 300 B, cursors about 120 B,
patches about 1 KB) gives about 125 GB a month for scenario C (conservative
case). The amount of Pro's included egress and its overage price were not
re-verified in this spike; check them on [S8]. Even at about $0.09/GB, egress
is small next to the message cost.

## 2. Realtime Authorization (private channels)

### 2.1 How it works [S9, S7]

- RLS policies on `realtime.messages` decide who can join and use a topic.
  `realtime.topic()` returns the topic being joined. JWT claims are available
  as `auth.uid()` and `request.jwt.claims`. The column `realtime.messages.extension`
  is `'broadcast'` or `'presence'`.
  - **SELECT** means receiving broadcasts or presence. To join, a user needs at
    least one read or write permission on the topic.
  - **INSERT** means sending broadcasts, or tracking one's own presence.
- The client joins with `config: { private: true }`. Turn **"Allow public
  access to channels" off** in Realtime Settings. Joins that aren't private are
  then rejected with `PrivateOnly`. With the setting on, anyone holding the
  anon key can use any public channel. Changing Realtime settings disconnects
  all clients [S7].
- Authorisation runs once per join. Realtime inserts a probe row, reads it,
  and rolls back; nothing is stored [S9, S11]. Each private join, each
  `access_token` refresh and each private REST broadcast uses one connection
  from the "Database connection pool size" [S7]. Keep `can_read_board`
  cheap: `SECURITY DEFINER STABLE`, an indexed lookup on `board_members`.
- **Event-level checks are not possible.** The check runs on a probe row at
  join, not on each message, so a policy can't allow `cursor` but deny `patch`
  within broadcast. Granularity is per topic and per extension.
  Consequences:
  - Viewers get SELECT on broadcast and presence, plus INSERT on presence only
    (so their avatar shows). They get **no INSERT on broadcast**, which means
    viewers can't send cursors. That is what lecture mode needs anyway.
  - Phase 4 viewer actions (ping, reactions) would need a separate topic
    (for example `board:<id>:<epoch>:audience`) with its own INSERT policy.
  - Receivers must treat a broadcast `patch` as a hint. Postgres
    (`append_patch` and `board_changes`) stays the source of truth, as the plan
    already says. A `seq` gap or mismatch triggers catch-up.

Sketch of the policy, for the spec and not for a migration yet:

```sql
-- topic format: board:<board_uuid>:<epoch>
-- read (broadcast + presence)
using (
  realtime.messages.extension in ('broadcast','presence')
  and public.can_read_board_topic((select realtime.topic()))
)
-- write: presence for every reader; broadcast only for editors
with check (
  (realtime.messages.extension = 'presence'  and public.can_read_board_topic((select realtime.topic())))
  or
  (realtime.messages.extension = 'broadcast' and public.can_edit_board_topic((select realtime.topic())))
)
```

`can_*_board_topic` parses the topic, checks that the epoch equals
`boards.channel_epoch`, and then calls `can_read_board` or `can_edit_board`.

### 2.2 When policies are evaluated [S9]

"Client access policies are cached for the duration of the connection." The
cache is refreshed only when:
- a client connects and subscribes to a channel, or
- the client sends a new JWT with the `access_token` message.

"If you revoke a user's access … while they're still connected, they'll keep
receiving messages until their JWT expires or a new one is sent. If a new JWT
is never received on the Channel, the client will be disconnected when the JWT
expires. Make sure to keep the JWT expiration window short."

In this project `jwt_expiry` is 3,600 s (`supabase/config.toml`, and
`JWT_EXPIRY` in `selfhost/`). Today a removed member could therefore keep
listening for up to an hour.

### 2.3 How to revoke a live subscriber (recommended design)

Nothing a client is sent, such as a `kick` broadcast, can be relied on to make
a modified client leave. The server side has to do it:

1. **Topic-epoch rotation (primary).** The topic is `board:<id>:<epoch>`.
   Removing a member, or downgrading an editor to viewer, increments
   `boards.channel_epoch` in the same transaction.
   - The RLS check requires the current epoch, so the old topic accepts no new
     joins.
   - The server sends `rotate {epoch}` on the old topic (`realtime.send` from
     the RPC, or REST). Remaining clients leave it and join the new topic,
     which re-runs RLS. The removed member fails that join.
   - Clients that miss the rotate message notice it at the next poll or
     catch-up, because `board_changes` returns the epoch.
   - The removed client is left alone on a dead topic. It can still send there
     (its INSERT permission is cached), but nobody listens.
   - Cost: one rejoin per member per kick, which is negligible.
2. **Database writes are always checked again.** `append_patch` checks
   `can_edit_board` on every call, so a removed or downgraded editor can never
   persist anything.
3. **Backstop:** a shorter JWT expiry, for example 900 s. supabase-js refreshes
   tokens and passes them to Realtime itself. The hand-written iPad client must
   send `access_token` on every token refresh [S13]. This affects the whole
   app, so it is a separate decision for the lead.
4. **Client courtesy:** a `kick` broadcast so that well-behaved clients drop
   the cache and show "You were removed" right away (as in the plan).

## 3. Region and data residency

- "Realtime is a globally distributed Elixir cluster. Clients can connect to
  any node in the cluster … A client connected to a Realtime node in the United
  States can send a message to another client connected to a node in
  Singapore" [S10].
- Realtime "knows the region your database is in, and connects to it from the
  closest region possible". This applies to authorisation queries and Postgres
  Changes [S10].
- The docs don't list which regions have Realtime nodes, and the endpoint gave
  no hint. A read-only check of `https://inzflbiwtfdfawqhwsux.supabase.co/realtime/v1/api/health`
  answered from Cloudflare `CPH` (Copenhagen) with no region header
  (2026-12-04).
- **What we can claim:** Broadcast and Presence content is **not stored**. It
  passes through Supabase's Realtime servers, normally the ones nearest the
  users, which for users in Sweden means EU nodes. Transit is **not
  guaranteed** to stay in the EU, for example for a member travelling outside
  the EU or after a regional failover. Broadcast replay (stored in
  `realtime.messages` in our own database in eu-north-1, kept 72 h) is not
  needed, because `board_changes` already handles catch-up.
- **For LAWYER, privacy v1.4:** describe Realtime as "live messages pass
  through Supabase's real-time servers and are not stored". Supabase is
  already a listed processor. Confirm with LAWYER whether the existing
  transfer basis for Supabase (DPA/SCCs) covers this. If EU-only transit
  becomes a hard requirement, only the self-run EU relay (§6) guarantees it.

## 4. Self-hosted Realtime

- The `supabase/realtime` image is the same server. Private channels and RLS
  on `realtime.messages` work there. The "Allow public access" switch is a
  per-tenant setting: on self-host it is set on the seeded tenant (for example
  through Realtime's tenant API or `_realtime.tenants`), not in a dashboard.
  **Verify the exact field when building phase 1.**
- Today `selfhost/docker-compose.yml`, `selfhost/README.md` and
  `selfhost/volumes/kong/kong.yml` all say Realtime is deliberately dropped.
  Local `supabase/config.toml` has `[realtime] enabled = false`. The plan's
  line "local `supabase start` already includes Realtime" is therefore only
  true after flipping that setting.

What `selfhost/` would need, following upstream [S14] and keeping the image
version from the same upstream release as the other images:

1. **Service `realtime`**, `supabase/realtime:<release tag>`:
   - `container_name: realtime-dev.supabase-realtime`. This is required,
     because the tenant id is parsed from that host name.
   - `depends_on: db (healthy)`.
   - Healthcheck: `GET :4000/api/tenants/realtime-dev/health`.
   - Environment: `PORT=4000`, `DB_HOST`, `DB_PORT`, `DB_USER=supabase_admin`,
     `DB_PASSWORD`, `DB_NAME`, `DB_AFTER_CONNECT_QUERY='SET search_path TO _realtime'`,
     `DB_ENC_KEY`, `API_JWT_SECRET=${JWT_SECRET}` (plus `API_JWT_JWKS` if we
     move to asymmetric keys), `SECRET_KEY_BASE`, `METRICS_JWT_SECRET`,
     `APP_NAME=realtime`, `SEED_SELF_HOST=true`, `RUN_JANITOR=true`,
     `CLUSTER_STRATEGIES=""`, `GEN_RPC_SOCKET_IP=127.0.0.1`,
     `ERL_AFLAGS=-proto_dist inet_tcp`, `RLIMIT_NOFILE=10000`.
   - Upstream's `volumes/realtime/docker-entrypoint.sh` with
     `command: /app/bin/server`.
   - Plus our `x-logging` anchor and no published ports.
2. **Database init:** upstream's `volumes/db/realtime.sql` (creates the
   `_realtime` schema) in `/docker-entrypoint-initdb.d/migrations/`. Existing
   installs need a one-off step in `migrate.sh`, because init scripts run only
   on a fresh volume.
3. **`init.sh`:** generate `SECRET_KEY_BASE` (64+ characters) and
   `REALTIME_DB_ENC_KEY` (exactly 16 characters). Upstream's default
   `supabaserealtime` must not be used.
4. **Kong:** routes `/realtime/v1/` to `http://realtime-dev.supabase-realtime:4000/socket/`
   (WebSocket) and `/realtime/v1/api` to `:4000/api`, with the same key-auth
   and ACL pattern as the other routes. Update the "not routed" comment.
   Caddy's `reverse_proxy` passes WebSocket upgrades without extra settings.
5. **`migrate.sh`:** wait for `realtime` to be healthy before applying our
   migrations. Realtime creates `realtime.messages` on start, and our policies
   on it would fail if the table doesn't exist yet.
6. **After first start:** set the tenant to private-only (step 1).
   `test-db.sh` gets tests for the `realtime.messages` policies, run as the
   `authenticated` role with the topic set.
7. Expect roughly 200–300 MB more memory, against today's idle of about 1 GB.
   This is an estimate; measure it. Update the README's "Left out" section.

## 5. Cost model

### 5.1 Assumptions

- Message accounting as in §1.2. Each send to a room of N costs N messages
  (1 send plus N−1 deliveries). Heartbeats are not billed (to verify).
- Traffic from the brief: drawing duty cycle 40 % per drawer; committed patches
  1 per 2 s per active editor.
- Price $2.50 per 1 M above 5 M a month, organisation-wide. Results are shown
  both before the quota (gross) and after it.
- Exchange rate **1 USD ≈ 9.5 SEK** (an assumption; check it on the day).
  49 SEK includes 25 % VAT, so the net is 39.20 SEK. Apple also takes its
  commission on iPad subscriptions. The target of **10 % of 49 SEK = 4.90 SEK
  ≈ $0.52 per subscriber per month** is generous next to the net revenue, so
  "well under" means aiming at about **2.5 SEK (≈ $0.26)**.
- Model script (not in the repo):
  `/private/tmp/claude-501/s/702484005546/scratchpad/model.py`.

### 5.2 Throttle profiles

| Profile | `live` stroke batches | `cursor` | Presence |
|---|---|---|---|
| **P0 spec** (the plan as written) | every 50 ms (20 Hz) while drawing | 10 Hz for every participant, all the time, whenever others are present | re-track every 30 s |
| **P1** | 100 ms (10 Hz) | piggybacked on `live` while drawing; otherwise 5 Hz, only while moving (20 % of the time) | on change (≈ 1/min) |
| **P2 (recommended)** | 250 ms (4 Hz), timestamped points, played back on the receiver about 300 ms late | piggybacked while drawing; otherwise ≤ 2 Hz, only while moving, interpolated | on change, debounced 2 s |
| **P3** | none: strokes appear at pen-up (on the patch) | as P2 | as P2 |

In lecture rooms (more than 8 people, or role = viewer), viewers send **no**
cursor, which also follows from the RLS in §2.1. Committed patches stay at
1 per 2 s per active editor in all profiles.

### 5.3 Scenario A: study group, 4 people, 2 h, 2 drawing at once

| Profile | msg/s (room) | Messages per session | Cost per session (above quota) | Per room-hour |
|---|---|---|---|---|
| P0 | 228.5 (live 64, cursor 160, patch 4, presence 0.5) | 1.65 M | $4.11 | 823 k, $2.06 |
| P1 | 52.3 (live 32, cursor 16, patch 4, presence 0.3) | 376 k | $0.94 | 188 k, $0.47 |
| **P2** | **23.5** (live 12.8, cursor 6.4, patch 4, presence 0.3) | **169 k** | **$0.42** | **84.5 k, $0.21** |
| P3 | 10.7 | 77 k | $0.19 | 38 k, $0.10 |

### 5.4 Scenario B: lecture, 1 drawer and 30 viewers, 1 h

| Profile | msg/s | Messages per hour | Cost | Fits the 500 msg/s limit with spend cap on? |
|---|---|---|---|---|
| P0, everyone sends cursors | 9,906 | 35.7 M | $89 | **No**, not even the 2,500 limit without the cap |
| P0, drawer's cursor only | 605.5 (live 248, cursor 310, patch 15.5, presence 32) | 2.18 M | $5.45 | **No** |
| P1 | 186.5 | 671 k | $1.68 | Yes |
| **P2** | **93.5** (live 49.6, cursor 12.4, patch 15.5, presence 16) | **337 k** | **$0.84** | Yes |
| P3 | 43.9 | 158 k | $0.40 | Yes |

The join burst at lecture start costs about 31 × 31 ≈ 960 presence messages.
Averaged over the rolling minute, that stays under the presence rate limit.

### 5.5 Scenario C: 1,000 Plus subscribers, 5 collaborative hours a month, groups of 4

Two readings of the brief:
- **Conservative:** each subscriber's 5 h is a room they own, with 3 free
  guests. That is 5,000 room-hours a month.
- **Optimistic:** all 4 in a group are Plus subscribers, so the 5,000
  person-hours make 1,250 room-hours.

| Profile | Conservative: messages per month | Org cost per month | Per subscriber | Optimistic: messages | Org cost | Per subscriber |
|---|---|---|---|---|---|---|
| P0 | 4.11 B | $10,272 | $10.28 = **97.7 SEK** | 1.03 B | $2,558 | $2.57 = 24.4 SEK |
| P1 | 941 M | $2,340 | $2.35 = 22.3 SEK | 235 M | $576 | $0.59 = 5.6 SEK |
| **P2** | **422 M** | **$1,044** | **$1.06 = 10.0 SEK** | **106 M** | **$252** | **$0.26 = 2.5 SEK** |
| P3 | 192 M | $468 | $0.48 = 4.6 SEK | 48 M | $108 | $0.12 = 1.1 SEK |

- **Sensitivity:** if real drawing time is 20 % instead of 40 %, P2 drops to
  17.1 msg/s per room, or $0.15 per room-hour. That is 7.3 SEK (conservative)
  or 1.8 SEK (optimistic) per subscriber.
- **Peak load:** if the 5,000 room-hours fall in about 120 evening hours a
  month, about 42 rooms (≈ 170 connections) run at once.
  - P1 then gives about 2,200 msg/s and P2 about 990 msg/s. Both are above the
    500 msg/s limit that applies with the spend cap on, and P1 is close to the
    2,500 limit without it.
  - Peak connections stay small, roughly 170–400 including idle tabs. That is
    about $10 a month in overage once the org quota is used.

### 5.6 Proposed throttling (client numbers for `spec/collaboration.md`)

All of these are tunable through `app_config`.

1. **`live`: batch every 250 ms.** Send points with their capture timestamps.
   Receivers play them back at the original timing, one interval behind, so
   the ghost stroke looks smooth with about 300 ms of latency.
   - Strokes shorter than one interval send no `live` message; the committed
     patch alone draws them.
   - The batch carries the pen tip, so no separate cursor is sent while
     drawing (piggybacking).
   - For rooms of 2–3 people, 100 ms is affordable if tests show 250 ms feels
     sluggish (P1 cost for that room only).
2. **`cursor`:** at most 2 Hz; only when the pointer has moved at least 4 px on
   screen; stop 1 s after it goes still. Send only while at least one other
   member is present and the window is visible. Receivers interpolate. Viewers
   and lecture rooms (more than 8 people): editors only.
3. **`patch`:** one broadcast per committed outbox flush, at most one per 2 s
   per editor. If the patch is larger than about 256 KB, send `{seq}` only and
   let receivers catch up.
4. **Presence:** `track` only when the payload changes (tool, `editingTextId`,
   role), debounced 2 s. No periodic re-track: the Phoenix heartbeat keeps the
   connection open.
5. **Idle suppression:** when the tab or app has been hidden for 60 s, leave the
   channel (this also saves peak connections). Rejoin and catch up from the
   last `seq` when it is visible again. When a room has only one member, send
   nothing.
6. **Client safety valve:** a token bucket of 6 messages per second per client
   (burst 10). Excess `live` points are merged into the next batch and excess
   cursor updates are dropped.
7. **Server-side ceiling** (needs the spend cap off): set Realtime "Max events
   per second" to the expected peak × 2, for example 1,000 at launch, and add a
   billing alert at $50 a month of Realtime overage.
8. **Binary payloads** (supabase-js ≥ 2.91, supabase-swift ≥ 2.44, protocol
   2.0.0 binary frames) [S11, S13]. They cut egress and remove base64. They
   don't change the message count. The hand-written iPad Phoenix client needs
   the v2 binary frame format.

## 6. Recommendation

- **Go with Supabase Realtime for phases 1–3, with profile P2,** behind the
  `RealtimeTransport` interface as planned.
  - Phases 1–2 (patch push, presence, sparse cursors) cost almost nothing:
    under 10 msg/s per room.
  - Phase 3 live strokes at P2 cost about $0.21 per room-hour.
- **Precondition:** resolve §1.6 (own organisation, or spend cap off) before
  phase 1 ships. It is also worth doing now, because the other project's
  overage can lead to restrictions on `altu-draw`'s REST and Auth.
- **Plan the EU relay as the phase-3 scale-out, not as a day-one build.**
  Realtime is cheapest at our current size: the first 5 M messages a month are
  included, and there is nothing to run. Its per-delivery price grows linearly
  with use. A relay costs about the same whatever the traffic.
  - The relay: a small Node or Elixir WebSocket service on two small EU VMs,
    for example in Helsinki or Falkenstein. The infrastructure cost is an
    unsourced estimate of €10–40 a month, and scenario C's peak (about
    1,000 msg/s and 200–400 sockets) is light work for it.
  - It verifies the Supabase JWT (JWKS), calls `can_read_board` /
    `can_edit_board` at join and **re-checks every 30–60 s**, which gives real
    kicks. It forwards only `live` and `cursor`.
  - `patch`, presence and the kick signal can stay on Supabase Realtime, so
    authorisation and catch-up don't change.
  - It also gives EU-only transit, if LAWYER requires it.
- **When to switch** (whichever comes first):
  - Realtime overage above **about $100 a month**, which is about 40 M
    messages over quota, or about 500 P2 room-hours a month;
  - measured cost per Plus subscriber above **2.5 SEK a month**;
  - project peak above **1,750 msg/s** (70 % of 2,500);
  - LAWYER requires EU-only transit.

  At scenario C scale ($250–1,050 a month at P2) the relay is clearly cheaper.
  Its cost is engineering time (2–3 weeks including the iPad client, which
  could reuse the same Phoenix-like framing) and on-call responsibility.
- Fall back to P3 (strokes at pen-up) for a room if the budget ceiling is hit.
  Do this per room, controlled by the server through `app_config`.

## 7. Load-test design (before phase 3; local stack first, Cloud only with approval)

**Setup**
- A Node bot (`supabase-js`, private channels) per participant, with separate
  test accounts. It replays recorded Pencil traces (timestamped points
  captured from the iPad, or `fixtures/` boards converted to traces) at real
  speed, with the duty cycle set by a parameter.
- Each message carries `sentAt` and `seq`. Bots run on one host, so clocks
  match. Plus one real iPad and one browser, to judge how it feels.

**Runs**
1. **A**: 4 bots, 2 drawing, P2 and P1, 15 minutes each.
2. **B**: 1 drawer and 30 viewers, P2, 15 minutes, including a mass join and a
   mass reconnect (drop the network for 10 s).
3. **C-peak**: 40 rooms × 4 bots (160 sockets), P2, 15 minutes. This runs at
   about 1,000 msg/s, so it needs the spend cap off. Without it, expect the
   500 msg/s limit to be hit; that is a useful test of the failure mode in
   itself.
4. **Kick**: remove a member during run A and check epoch rotation.
5. **Network:** run A and B from a laptop on Chalmers eduroam and on 4G, with
   the bots and Supabase in eu-north-1.

**Measure**
- Delivery latency p50/p95/p99 per message type, excluding the playback delay.
- Messages billed: from the org usage page per project, compared with the
  model.
- Join latency with the RLS check, and DB pool use (watch for
  `IncreaseConnectionPool`).
- Drops: `seq` gaps, `too_many_*`, "Too many messages per second", and
  oversized-payload drops (measured with `ack` on in the test only).
- Whether heartbeats show up in the message count.
- Memory and CPU of self-hosted Realtime under run A.

**Pass criteria**
- p95 delivery under 150 ms within Sweden (under 250 ms on 4G).
- Billed messages within ±10 % of this model.
- No refused joins or closed channels in runs A and B.
- Kicked client receives nothing on the new epoch, and remaining clients have
  moved, within 2 s.
- Measured cost at most $0.21 per room-hour at P2.
- Ghost strokes judged smooth at 250 ms by two people on the iPad. If not,
  test 150 ms.

## 8. Open items for the user and lead

1. Own organisation for `altu-draw`, or spend cap off on Altu Group AB (§1.6)?
2. Should the JWT expiry be shortened, for example to 900 s, as a revocation
   backstop (§2.3)? This affects the whole app.
3. Accept P2 (strokes about 300 ms behind, cursors at 2 Hz) as the launch
   profile?
4. Wording on Realtime transit for LAWYER (§3).
5. Fix the plan text: local `supabase start` has Realtime **disabled** in
   `config.toml`. Add the topic epoch (`boards.channel_epoch`) to the data
   model, and add the viewer RLS rule (no broadcast INSERT).

## Local load test results (phase 3)

Run on 2026-12-04 against the **local** stack (self-hosted Realtime in Docker,
tenant `realtime-dev`). The harness is `web/e2e/loadtest/` (`run.mjs`,
`bots.mjs`). Each bot is its own `supabase-js` client on a private channel. It
drives the app's real senders (`LiveSender`, `CursorSender`, `PatchBroadcaster`,
one `DeviceSends` token bucket) with the P2 defaults from spec §4.8.

**What this does and does not measure.** A local run measures **message counts
and client logic**: how many sends and deliveries the app produces, and whether
batching, gating and throttling behave. It does **not** measure Cloud latency,
Cloud billing or Cloud rate limits. All bots and the server share one machine,
so latency here is loopback (single-digit ms). The §7 pass criteria for latency
and billed-vs-model still need a Cloud run, which requires approval.

**Assumptions**
- Billed = sends + deliveries (§1.2). Heartbeats are not counted. Presence
  counts the syncs each client sends and receives.
- The pen traces are synthetic, about 125 samples/s. Drawers draw 40 % of the
  time (each pause is 1.5 × the stroke). Non-drawing editors move the cursor
  2 s in every 10 s. A patch broadcast follows each commit after 500 ms. No DB
  writes are made for patches.
- Steady state is measured after joins settle. Join cost is reported
  separately. Sharing was on for the whole run; `app_config` was restored
  afterwards. Test accounts and boards (`loadtest-*`, "Load test …") were
  deleted.

**Results**

| Scenario | Clients | Sends (live / cursor / patch) | Deliveries | msg/s per room | Per room-hour | USD per room-hour above quota | Delivery | Latency p50 / p95 / p99 | Joins |
|---|---|---|---|---|---|---|---|---|---|
| A: group of 4, 2 drawing, 120 s | 4 | 682 (412 / 222 / 48) | 2,046 | **22.7** | **81.8 k** | **$0.205** | 100 % | 2 / 3 / 8 ms | 277 ms, 0 refused |
| B: lecture, 1 drawer + 30 viewers, 120 s | 31 | 230 (206 / 0 / 24) | 6,900 | 59.4 | 214 k | $0.535 | 100 % | 3 / 5 / 7 ms | 2.1 s, 0 refused |
| Many rooms: 4 × A at once, 60 s | 16 | 1,373 | 4,119 | 22.9 | 82.4 k | $0.206 | 100 % | 2 / 3 / 14 ms | 0 refused |
| Many rooms: 6 × A at once, 60 s | 24 | 1,057 | 3,057 | (11.5) | n/a | n/a | 96 % | 2 / 4 / 60 ms | 18 channels closed by the server |

USD uses $2.50 per million above the 5 M included messages.

- **Scenario A meets the target:** $0.205 per room-hour against the ≈ $0.21
  target, 3 % under the P2 model (§5.3: 23.5 msg/s, 84.5 k). Live is
  1.7 sends/s per drawer at 40 % duty (4/s while drawing, plus end markers). Cursor is 0.9 sends/s per non-drawing
  editor; the cursor rides inside `live` while drawing.
- **Lecture comes in below the model** (59 msg/s against 93.5, §5.4). This
  follows from the harness, not from savings in the app: the bot drawer sends
  no cursor between strokes (the model has 12.4), commits fewer patches (6.2
  against 15.5), and steady presence is 0 (the model has 16). Adding those
  back gives about 97 msg/s, about $0.87 per hour, which matches the model.
- **Join and reconnect cost.** The lecture join cost 1,023 messages, matching
  the 31² ≈ 960 estimate. In the reconnect storm, all 31 clients dropped and
  rejoined at once. All 31 were back in 2.0 s with 0 refused, at a cost of
  1,023 presence messages (≈ $0.003).
- **Room ceiling on the local stack: 4 group rooms.** The local tenant has
  `max_events_per_second = 100`. Four rooms (≈ 91 billed msg/s) run clean. At
  6 rooms (≈ 137/s), and also at 10, Realtime logs
  `MessagePerSecondRateLimitReached` after about 30 s of rolling average and
  closes about 3 of every 4 channels in each room. The limit counter tracks
  sends + deliveries closely. This is the §7 run-3 failure mode in small: on
  Cloud Pro, the 500 msg/s project limit (spend cap on) would allow about
  **22 concurrent group rooms at P2**. Above that, channels close instead of
  messages queueing. Confirm on Cloud before relying on it.
- **Refused joins and errors:** none in A, B, the storm, or 4 rooms.

**Harness findings worth keeping**
- A `supabase-js` client authorised only with `realtime.setAuth(jwt)` falls
  back to the anon key on its next socket reconnect: it reads the token from
  its own empty auth session. It then rejoins as anon and RLS refuses it
  ("Unauthorized … read from this Channel topic"). The app is not affected,
  because its clients hold a real session. Bots must pass the
  `accessToken: async () => jwt` option.
- Realtime evaluates the channel's RLS again on every rejoin (§2.2). A
  member's channel that rejoins after `sharing_enabled` was switched off is
  refused. A first 120 s run saw this when sharing was on only around the
  joins. This is the intended kill-switch behaviour.
