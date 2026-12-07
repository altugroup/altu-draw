# Collaborative boards (Plus)

How several accounts share boards and folders and see each other work on
them: roles, people and links, the Shared with me page, the database contract, Plus gating, the live transport, item-scoped
undo, presence and the teaching tools. Issue #11. Both apps implement it;
nothing here is web-only or iPad-only unless it says so.

This document is normative in the same way as [board-format.md](board-format.md):
"MUST", "MUST NOT" and "MAY" are used as in RFC 2119. It **adds to**
[rebuild-spec.md](rebuild-spec.md) (§12 undo, §16 model, §17 saving) and
[board-format.md](board-format.md) (§9 merging); where they say "another
device", that now includes devices of other accounts.

**Status:** phases 1–3 are built (see the implementation notes at the end);
phase 4 (§7) is specified and being built. Phase 1 ships
only after legal v1.4 (terms, privacy policy, App Store label, ROPA) is
approved and published. Until then it is built behind
`app_config.sharing_enabled` (§3.1), which is off on the hosted service.

Contents: [0 Summary](#0-summary) · [1 Roles and sharing](#1-roles-and-sharing) ·
[2 Data model](#2-data-model) · [3 Plus gating and lapse](#3-plus-gating-and-lapse) ·
[4 Transport](#4-transport) · [5 Item-scoped undo](#5-item-scoped-undo) ·
[6 Presence, soft lock and ghosts](#6-presence-soft-lock-and-ghosts) ·
[7 Follow mode and teaching tools](#7-follow-mode-and-teaching-tools-phase-4) ·
[8 Losing access, offline and deletion](#8-losing-access-offline-and-account-deletion) ·
[9 Self-host](#9-self-host) · [10 Phases](#10-phases) ·
[11 Conformance vectors](#11-conformance-vectors) · [12 Risks and limits of the design](#12-risks-and-limits-of-the-design) ·
[13 Reporting and blocking](#13-reporting-and-blocking)

## 0. Summary

- **No new merge model.** Boards already merge per item, last writer wins
  (board-format §1.2, §9). Several accounts writing one board is the same
  as several devices of one account: every device has its own device id
  (`p`), and merging does not look at accounts. **The board format does not
  change** in phases 1–3; comment pins (phase 4) are item kind 5
  (board-format §6.5, §12), within version 1.
- **Postgres stays the source of truth.** Every edit is a patch stored with
  `append_patch`; the live transport only makes it arrive sooner. A device
  that misses live messages catches up with `board_changes` as today.
- **Transport:** one Supabase Realtime private channel per open board,
  authorised by RLS on `realtime.messages`, with a topic epoch that is
  rotated to cut a removed member off, throttled to the spike's profile P2,
  behind a `RealtimeTransport` interface so a dedicated relay can replace
  it (§4).
- **Ephemeral data** (strokes in progress, cursors, presence) is never
  stored and never becomes a board item.
- **Undo becomes item-scoped:** a step changes back only the items it
  changed, and never an item another device has written since (§5).
- **Sharing like Google Docs and Drive** (§1): people by email (with
  invites for addresses without an account) and general access ("Anyone
  with the link"), on a board or a folder; a folder shares everything in
  it, and everything inside stays the folder owner's.
- **Nothing passes through the web server.** Clients talk to Supabase
  directly. The only new `/api` route is the invitation email of phase 1b
  (§1.7), which handles ids and addresses only. The link key is in the URL
  fragment, which browsers never send to a server (§1.2).

```
owner (Plus) ──invite_to_node(email)──▶ node_members row, or pending node_invites ──redeem_invites()──▶ row
owner (Plus) ──set_link_access(link)──▶ https://<app>/c/<id>#k=<key>  ──open_node_link──▶ row (source link)
access to a board = highest role on it or on any folder above it (library_nodes.ancestors)
everyone on the board ──▶ channel board:<id>:<epoch>      (viewers: presence only)
     patch  {seq, patch_b64?}   after append_patch, ≤ 1 per 2 s per device
     live   timestamped stroke points every 250 ms, played back ~300 ms behind; never stored
     cursor pointer, Pencil tip, viewport; ≤ 2 Hz, only while moving
     kick   "check your access" (courtesy)     rotate  new epoch (server)
     summon, laser, ping (phase 4, §7)
everyone on the board ──▶ channel board:<id>:<epoch>:audience   react (phase 4, viewers too, §7.5)
     presence {userId, displayName, colourIndex, device, role, editingTextId, tool, …}
```

## 1. Roles and sharing

Sharing works like Google Docs and Drive: the owner adds **people** by
email, and can also open an item to **anyone with the link**. Signing in is
always required. An item is a **board or a folder**; everything below is
written for a board and holds for a folder too, with the differences in
§1.8.

### 1.1 Roles

| Role | Who | Can |
|---|---|---|
| **owner** | `boards.owner_id` (= the canvas's `library_nodes.owner_id`). Exactly one per node; never a `node_members` row. Owns everything inside a folder it owns (§2.3). | Everything on their own boards as today (§17 of the behaviour spec), plus: invite people by email, set general access, reset the link, change roles, remove people and cancel invites, see members' and invitees' email addresses. Inviting and turning on link access need the owner's Plus (§3). |
| **editor** | the highest of the person's `node_members` rows on the item or a folder above it is `editor` | Open, view and export the board; draw, type, erase, import images, paste, place stickers, undo/redo their own work; send live strokes and cursors; compact the board. Leave the board. |
| **viewer** | that highest role is `viewer` | Open, view, pan, zoom; follow someone (§7); appear in presence; "Duplicate to my boards" (§3.3). Leave the board. Nothing that writes. |

A member row has a **source**: `email` (the owner added the person, or an
invite was redeemed) or `link` (the person came in through general access,
§1.2). Both kinds appear on the person's Shared with me page (§1.9) and in
the owner's people list. They differ only in what happens when general
access changes (§1.2).

Rules that hold for every role other than the owner:

- **The board's name and place are the owner's.** Members cannot rename,
  move, trash or delete a shared board; it is not in their library tree
  (§1.9). Its title is the owner's canvas name.
- **Only the owner shares** in v1: members cannot invite people or change
  general access. (A "commenter" role is not defined; it may come with
  comment pins, §7.6.)
- **A viewer's board is read-only in the engine**, exactly like a read-only
  canvas on the free plan (behaviour spec §17.8 "On the board"), with the
  notice "You can view this board. Ask the owner if you need to edit it." /
  "Du kan titta på den här tavlan. Be ägaren om du behöver redigera den."
  and no Subscribe button. The server refuses a viewer's writes whatever
  the app does (`PT403 board_view_only`, §3.4).
- **Identity others see:** the display name and colour from `profiles`
  (§2.1), shown as initials avatars. Members see each other by display name
  only; **only the owner sees email addresses** (members' and pending
  invitees').

### 1.2 The board link and general access

- **The board's URL is stable:** `https://<app origin>/c/<board uuid>`, the
  canvas route both apps already use (web `app/c/[id]`; the iPad opens the
  same URL as a universal link, the web serving
  `apple-app-site-association` for `/c/*`, phase 1). It opens the board
  for anyone who can read it: the owner and every member.
- **General access** is one of:
  - **Restricted** (the default): only the owner and members can open it.
  - **Anyone with the link**, with a role: **Can view** or **Can edit**.
    Anyone signed in who opens the link gets in with that role.
- **The link key.** With general access on, the URL must also carry the
  board's **link key** in its fragment:
  `https://draw.altu.se/c/3f2e…#k=Zq0b7Wm1xR4tYc9LpE2sAg`. The key is 16
  random bytes from the server's CSPRNG as unpadded base64url
  (22 characters, 128 bits), so the link cannot be guessed from the board
  id. It is in the **fragment**, so it is never sent to Vercel or any other
  server in a request line, never in an access log and never in a
  `Referer`. The page reads it, removes it from the address bar
  (`history.replaceState`), and passes it to `open_node_link` (§2.8).
- **Copy link** (owner): always the URL with the current key
  (`/c/<uuid>#k=<key>`), whatever general access is; while Restricted it
  works only for people who already have access, exactly as in Google
  Docs. **Copy link** for a member gives the URL without the key: it works
  for the other people on the board. A folder's URL is §1.8.
- **Link joiners become members.** The first time someone opens the board
  through general access, `open_node_link` adds a member row with
  `source = 'link'` and the link's role, so the board shows on their Shared
  with me page and in the owner's people list.
- **Link members follow general access:**
  - switching to **Restricted** removes **all** link-source members at
    once;
  - changing the link role sets **all** link-source members to the new
    role (lowering Can edit → Can view downgrades them, raising upgrades
    them);
  - both rotate the channel epoch (§4.1) when anyone loses access or is
    downgraded.
  Email-source members are never changed by general access. A link member
  whom the owner then invites by email becomes an email member with the
  invited role.
- **Reset link** gives the board a new key. Copied links with the old key
  stop admitting new people; people who already came in keep their access
  (unless general access is also set to Restricted). Nobody loses access,
  so the epoch is not rotated.
- **Opening without access** (Restricted and not a member, a missing or old
  key, or a board that does not exist): the page "You need access — Ask the
  owner to share this board with you." / "Du behöver behörighet — Be ägaren
  att dela tavlan med dig." with a link to All boards. Requesting access is
  not in v1. The answer never says whether the board exists.

### 1.3 Inviting by email

- The owner types an address in "Add people" and picks **Can edit** or
  **Can view**. **Suggestions** while typing come only from people already
  on the owner's other boards (members and pending invitees,
  `share_suggestions`, §2.8); no directory is searched.
- `invite_to_node(board, email, role)` records an invite and returns the
  same answer whatever the address is:
  - an **existing account** whose verified email equals the address gets a
    member row at once (`source = 'email'`), and the invite is marked
    accepted;
  - **otherwise** the invite stays **pending** for 30 days and is redeemed
    when an account with that verified email signs in (`redeem_invites()`,
    called after every sign-in, on app start, and when the app comes to the
    front; also after "Change email" succeeds).
- **No account enumeration:** the owner's people list shows the person as
  **"Invited"** with the address, and nothing else, until the person first
  opens the board, whether a member row exists already or the invite is
  pending. Only after their first open does the list show their display
  name. No answer of any function differs between "has an account" and "has
  none".
- **The invitation message.**
  - **Phase 1:** the dialog offers **Copy invite message**: "I've shared a
    board with you on Altu Draw. Sign in with {email} to open it: {url}" /
    "Jag har delat en tavla med dig i Altu Draw. Logga in med {email} för
    att öppna den: {url}", where `{url}` is the board URL without key. No
    board title. Nothing is sent by the app.
  - **Phase 1b:** an email sent by the service (§1.7).
- A pending invite can be **resent** (its 30 days start again; phase 1b
  sends the email again) or **cancelled** (`cancel_invite`).
- Addresses are compared **normalised**: Unicode NFC, white space trimmed,
  lower-cased. No provider-specific rewriting (dots, `+tags`) is done.

### 1.4 Opening a shared board

1. **Signed out:** the sign-in page (behaviour spec §17.1) with the line
   "Sign in to open the board shared with you." / "Logga in för att öppna
   tavlan som delats med dig." in place of "New here?". After signing in,
   `redeem_invites()` runs and the board opens. The web keeps the requested
   URL (and key) in `sessionStorage` under `altu.pendingBoard` until then;
   the iPad keeps it in memory.
2. **No profile yet** (`profiles` row missing): before a shared board opens
   the first time, and before the owner first shares, a dialog "How should
   others see you?" / "Hur ska andra se dig?" with a **Display name** field
   (empty; 1–40 characters, §2.1) and the eight presence colours (one
   preselected, §2.1). **Continue** writes the profile. The dialog comes
   only once access is certain (a member) or about to be gained (a URL with
   a key): someone with neither sees "You need access" (step 5), never the
   name prompt.
3. **Member already** (email or link): the board opens (behaviour spec §17.3
   "A canvas this device has never held") and `mark_node_opened` records
   the open (§2.8).
4. **Not a member, URL with a key:** `open_node_link(board, key)`; on
   success the board opens. Errors:

| Server answer | Text (English / Swedish) |
|---|---|
| `P0002 board not found` | "You need access — Ask the owner to share this board with you." / "Du behöver behörighet — Be ägaren att dela tavlan med dig." |
| `PT403 sharing_paused` | "Sharing is paused — The owner's Altu Draw Plus has ended. You can open the board when they subscribe again." / "Delningen är pausad — Ägarens Altu Draw Plus har upphört. Du kan öppna tavlan när de prenumererar igen." |
| `PT409 board_full` | "This board is full — It already has 30 people." (number from the server) / "Tavlan är full — Den har redan 30 personer." |
| `PT403 sharing_disabled` | "Sharing isn't available on this service." / "Delning är inte tillgängligt på den här tjänsten." |
| `PT428 profile_required` | (the profile dialog, step 2, then a retry) |
| network | "You're offline — Connect to the internet to open this board." / "Du är offline — Anslut till internet för att öppna tavlan." |

5. **The owner opens their own URL:** the board opens; nothing is written.

### 1.5 Limits

| Limit | Default | Where | Enforced by |
|---|---|---|---|
| People per board or folder: its direct members (both sources) plus pending invites, owner not counted (§2.9 for the effective count of a board) | 30 | `app_config.share_max_members` | `invite_to_node`, `open_node_link` (`PT409 board_full`) |
| Invites per owner per 24 h | 50 | `app_config.share_max_invites_per_day` | `invite_to_node` (`PT429 invite_rate_limited`) |
| Live editors at once (owner included) | 10 | `app_config.share_max_live_editors` | clients, through presence (§6.1) |

All are tunable without a release; `null` means unlimited (self-host). The
live-editor limit is a courtesy enforced by clients: Realtime has no server
hook that could refuse the eleventh editor without a relay (§12). The
invite limit bounds both abuse and probing.

### 1.6 The share dialog (owner)

Opened from a **Share** button on the owner's board and from the canvas's
"⋯" menu in the library (placement fixed in the behaviour spec in phase 1).
Title "Share “{title}”" / "Dela ”{title}”". Words in English / Swedish:

- **Add people** / **Lägg till personer**: an email field ("Add people by
  email" / "Lägg till personer via e-post") with suggestions (§1.3), a role
  picker **Can edit** / **Kan redigera**, **Can view** / **Kan visa**, and
  **Invite** / **Bjud in**.
- **People with access** / **Personer med åtkomst**: the owner first ("You
  · Owner" / "Du · Ägare"), then members by display name (with their email,
  owner only) and a role picker; then "Invited" / "Inbjuden" entries by
  email (§1.3) with their role, **Resend** / **Skicka igen** and **Cancel
  invite** / **Avbryt inbjudan**. Each member has **Remove** / **Ta bort**.
  Link-source members carry "Joined with the link" / "Gick med via länken".
  A count "12 of 30 people" / "12 av 30 personer".
- **General access** / **Allmän åtkomst**: **Restricted** / **Begränsad**
  ("Only people with access can open with the link" / "Bara personer med
  åtkomst kan öppna med länken") or **Anyone with the link** / **Alla som
  har länken** ("Anyone who is signed in can open it" / "Alla som är
  inloggade kan öppna den") with **Can view** / **Can edit**. Switching to
  Restricted, or lowering the role, while link members exist asks first:
  "{n} people who joined with the link will lose access." / "{n} personer
  som gick med via länken förlorar åtkomst." (or "… can only view" / "…
  kan bara visa").
- **Copy link** / **Kopiera länk** (toast "Link copied" / "Länken har
  kopierats"), **Reset link** / **Återställ länk** ("Links you've already
  shared will stop letting new people in. People who already joined keep
  access." / "Länkar du redan har delat släpper inte in fler. De som redan
  gått med behåller åtkomsten."), and **Copy invite message** /
  **Kopiera inbjudan** (phase 1; replaced by the email in phase 1b).
- With the owner not entitled: "Sharing is paused because your Plus has
  ended. Subscribe to let people edit and join again." / "Delningen är
  pausad eftersom din Plus har upphört. Prenumerera för att låta andra
  redigera och gå med igen." with **Subscribe**; Add people, Anyone with
  the link and the role pickers are disabled; Remove, Cancel invite,
  Restricted and Reset link work.

Removing a member deletes their row, rotates the channel epoch (§4.1) and
broadcasts `kick` (§4.3). Changing a member from editor to viewer also
rotates the epoch; any role change broadcasts `kick` with `reason: "role"`
so the member re-reads their access. A member's own **Leave board** (Shared
with me card menu and the board's account panel) calls `leave_node` and
drops the board from that account's devices (§8.1).

**Members** can open a read-only "People with access" list from the avatar
menu (§6.1): display names, initials and roles, no emails and no invites.

### 1.7 The invitation email (phase 1b)

Blocked until mail moves to Amazon SES (no open/click tracking;
docs/SMTP.md §10–§11) and the `invite-email` flag is turned on. Until
then, Copy invite message (§1.3) is the only way.

- A **lead-owned** route `POST /api/boards/invite-email` (agreed with the
  lead session "ALTU DRAW"), Node runtime, `arn1`, `Authorization: Bearer
  <Supabase access token>`, body `{ "invite_id": "<uuid>" }` and nothing
  else. It answers `{ "sent": true }`, or `{ "error": "<code>" }`:
  `not_found` (404) when the invite is not the caller's or not pending,
  `rate_limited` (429), `not_configured` (404, no mail keys).
- It looks up, with the service role, the invite's `email_normalised`, the
  inviter's `display_name`, and the board id; checks that the caller is the
  inviter and the owner is entitled; and sends through SES (SMTP)
  one email:
  - subject "{name} invited you to a board on Altu Draw" / "{name} har
    bjudit in dig till en tavla i Altu Draw";
  - body: that sentence, the button **Open the board** / **Öppna tavlan**
    with the board URL (no key), "Sign in with this address to open it." /
    "Logga in med den här adressen för att öppna den.", and the service's
    footer.
  - **No board title, no free-text message, no content**: the no-content
    stance (docs/PLAN.md; server routes handle identifiers only). No open
    or click tracking.
- At most one email per invite per 10 minutes, and the per-owner invite
  limit (§1.5).
- `web/src/server/no-content.test.ts` allows routes by an allowlist: this
  route must be added there by the lead, with a test that the route never
  reads `library_nodes.name` or any board body.
- `invite_to_node` returns the invite id for this call; the dialog calls
  the route after the RPC succeeds, the same way whether or not the address
  has an account (the route sends either way: an existing account is
  reminded, a new person is invited).

### 1.8 Sharing folders

A folder is shared exactly like a board (people, general access, link,
invites), and what is shared is **everything in it**, now and later, like
Google Drive.

- **Inherited access:** a person's role on a board or folder is the highest
  role they have on it **or on any folder above it** (§2.6). A board inside
  a shared folder may have extra people of its own, or give someone more
  (Can edit where the folder gives Can view). **Giving someone less on one
  item than its folder gives is not supported in v1**, and nothing can be
  hidden from the folder's people except by moving it out.
- **Everything inside belongs to the folder's owner** (§2.3): a board or
  subfolder an editor makes there is the owner's, with the owner's storage,
  plan, lapse and Trash.
- **Editors of a shared folder** can, inside it: make boards and folders,
  rename, move them between the folders of the shared tree, and delete
  them. A deleted item goes to the **owner's** Recently deleted; only the
  owner restores it or deletes it for good. Only the owner moves items out
  of the shared tree. Editors cannot rename, move or delete the shared
  folder itself (§2.7). **Viewers** browse, open and duplicate.
- **Moving in:** moving a board or folder into a shared folder (the owner,
  or an editor within the tree) asks first: "People with access to
  “{folder}” will be able to see this." / "Personer med åtkomst till
  ”{folder}” kommer att kunna se det här." with **Move** / **Flytta**.
- **Moving out** (the owner only) removes the inherited access at once and
  rotates the channels of the moved boards (§2.10).
- **Changing a folder's people or general access** applies to everything
  beneath it at once and rotates the channels of all boards beneath it when
  anyone loses access (§2.10).
- **The folder link:** `https://<app origin>/app?folder=<folder uuid>`, with
  `#k=<key>` for general access (§1.2). The owner's library opens there; a
  member is taken to the folder on their Shared with me page (§1.9).
- **The share dialog for a folder** is titled "Share folder “{name}”" /
  "Dela mappen ”{name}”" and says under Add people "Everyone you add can
  see everything in this folder." / "Alla du lägger till kan se allt i den
  här mappen." For a board inside a shared folder, People with access also
  lists the people it inherits, under "From “{folder}”" / "Från
  ”{folder}”" (`node_people.via`, owner and members alike); they are
  changed on the folder, not here.
- **Duplicate to my boards** on a shared folder copies its whole subtree
  (folders and boards, in their order) into a new folder at the top of the
  member's library. It is refused with the paywall when the boards would
  take the member past their canvas limit (counted before anything is
  copied; `PT402 plan_limit_canvases` from the server otherwise).

### 1.9 The Shared with me page

A page of its own, modelled on Recently deleted (behaviour spec §17.2).

- **Opening it:** a link **Shared with me** / **Delat med mig** in the
  library header, beside Recently deleted, with a small lavender pill counting
  shares never opened (`opened_at` null), hidden at 0. Route: web
  `/app/shared` (`/app/shared?folder=<uuid>` inside a shared folder); iPad
  a library screen of its own.
- **What it lists:** the caller's **share roots** (`shared_with_me()`): every
  board and folder shared with this account, by email, accepted invite or
  link. It is **flat**: no folders of one's own, no nesting of share roots. A
  board reachable through a shared folder is not listed separately, and a
  share nested inside an already shared folder makes no extra card.
- **Sort:** a toggle **Last opened** / **Senast öppnad** (default) and
  **Date shared** / **Datum delat**. Last opened: by `last_opened_at`, newest
  first, never opened last, ties by date shared; Date shared: by
  `shared_at`, newest first. The choice is remembered on the device.
- **Card:** the background thumbnail from the device's copy (a folder card
  looks like a library folder card, with its count of items), the title,
  the owner's initials avatar and display name, and a badge **Can edit** /
  **Kan redigera** or **Can view** / **Kan visa**. Marks: **New** / **Ny**
  (never opened), **Paused** / **Pausad** (the owner's Plus has ended),
  **Not saved** / **Inte sparad** (set-aside edits on this device, §8.2).
- **Card menu (⋯):** **Open** / **Öppna**, **Duplicate to my boards** /
  **Duplicera till mina tavlor**, **Leave** / **Lämna** ("Leave “{title}”?
  You'll lose access until someone shares it with you again." / "Lämna
  ”{title}”? Du förlorar åtkomsten tills någon delar den med dig igen.",
  **Leave** / **Cancel**). A "Not saved" card has **Save as copy** /
  **Spara som kopia** and **Discard** / **Släng** instead (§8.1).
- **Inside a shared folder:** the page shows that folder's items like the
  library (folders first, then boards), with breadcrumbs that start at the
  shared folder ("Shared with me › Course notes › Week 3"), never above it.
  Editors get **New board** and **New folder** there, and rename, move
  (within the tree) and delete from the "⋯" menus; viewers get Open and
  Duplicate only. Leave is offered only on the share root.
- **Not here:** shared items cannot be moved into one's own folders or
  trashed; leaving is how one removes them. **Multi-select is not offered
  on this page in v1** (one Leave at a time keeps an irreversible action
  deliberate); inside a shared folder an editor's selection works as in the
  library but only within the tree, and Delete sends to the owner's Trash.
- **Empty:** "Boards and folders people share with you appear here." /
  "Tavlor och mappar som andra delar med dig visas här."
- **Free plan:** shared items never count toward the 3-board limit (they
  are not the account's nodes).
- **The owner's side:** in the owner's own library, a board or folder with
  direct people shows a small people icon (lucide `users`) and the count
  (`owned_share_counts()`, members plus pending invites) at the bottom left
  of its card; items inside a shared folder show the icon without a count.
- **Parity:** the page is shared behaviour (web and iPad), with browser
  checks and XCUITest twins (spec/parity.md, "Planned: shared boards").

## 2. Data model

One new migration (`supabase/migrations/2026120x_collaboration.sql`, local
first; Supabase Cloud only with the user's approval). It redefines
`append_patch` and `compact_board` (last in `20261202000500_plan_lock.sql`),
`library_nodes_plan_limit` (last in `20261202000700_consent_retention.sql`),
`board_files_plan_limit` (`20261202000400_billing.sql`), the RLS policies of
`library_nodes`, `boards`, `board_patches` and `board_files`
(`20261202000000_canvas_schema.sql`) and the Storage policies
(`20261202000100_files_bucket.sql`). The contract below is what the
migration must satisfy; the SQL is written in phase 1. Every new function
is `set search_path = ''`, as all existing ones are. Every new table has
row-level security on and starts from `revoke all … from public, anon,
authenticated`.

**Sharing lives on library nodes.** A folder or a canvas (a **node**) can
be shared; a canvas's node id is its board id. Access to a node is the
highest role from that node **or any folder above it**. Everything inside
a shared folder is owned by the folder's owner (§2.3), so storage, plan
limits, lapse and deletion keep the single-owner model.

### 2.1 profiles

```
profiles   user_id      uuid primary key references auth.users on delete cascade
           display_name text not null
                        check (char_length(btrim(display_name)) between 1 and 40
                               and display_name !~ '[[:cntrl:]]')
           colour       smallint not null check (colour between 0 and 7)
           created_at   timestamptz not null default now()
           updated_at   timestamptz not null default now()   -- set_updated_at trigger
           -- authenticated: select, insert, update OWN row (user_id = auth.uid()).
           -- Other people's rows are read only through the definer functions below.
           -- service_role: all.
```

- The display name is **chosen by the user**, never copied from a sign-in
  provider (social-login names stay stripped,
  `20261203000000_minimal_identity_data.sql`). The client trims it before
  saving.
- **Colour** is an index into the eight presence colours (`collab.colours`
  in `spec/tokens.json`, added in phase 2; until then clients use the first
  eight entries of `ink.palette` that are not black or white). The default
  offered is `fnv1a32(userId as lower-case text) mod 8`.
- **Initials:** the first grapheme of the first word and, when the name has
  two or more words, the first grapheme of the last word, upper-cased with
  the root locale ("Anna Lind" → "AL", "anna" → "A", "Åsa-Britt Ek" → "ÅE").
  Words are separated by Unicode white space. No profile pictures.
- Editable in Settings → Account ("Name others see" / "Namn som andra ser")
  once it exists.

### 2.2 library_nodes.ancestors

```
library_nodes  + ancestors uuid[] not null default '{}'
                 -- the node's folders from the top level down to its parent; '{}' at the top level
                 -- maintained only by trigger; a value sent by a client is ignored
                 gin index on (ancestors)
```

- **Insert:** `ancestors = parent.ancestors || parent.id`, or `'{}'` without
  a parent (`before insert` trigger, `security definer`, reading the parent
  row).
- **Move** (`parent_id` changes): the node gets the new value as on insert,
  and every descendant (`old node id = any(ancestors)`) has its prefix up to
  and including the node replaced, in one `update` (`after update of
  parent_id` trigger). Moving a folder into itself or below itself is
  refused (`42P17`; the check `parent_id <> id` exists, this adds the
  descendant case).
- Existing rows are filled by the migration (recursive query over
  `parent_id`).
- **Scope of a node** `S(n)` = `n.ancestors || n.id`. Every access check is
  "is there a `node_members` row for the caller with `node_id = any(S(n))`",
  an index lookup on `node_members (user_id)` plus an array test, cheap
  enough for RLS on every row. Library depth is small.

### 2.3 Ownership inside a shared folder

- Every node keeps exactly one `owner_id`, and **a node's owner is its
  parent's owner** (already enforced: the foreign key `(owner_id, parent_id)
  → library_nodes (owner_id, id)`). So a canvas or folder an editor creates
  inside a shared folder is **owned by the folder's owner**: its board row,
  its image files (in the owner's Storage folder), its place in the owner's
  canvas count, the owner's lapse rule and the owner's Trash.
- Clients therefore send `owner_id` explicitly when inserting a node (the
  owner of the parent), instead of relying on `default auth.uid()` (web
  `store/remote.ts` `insertNode` sends no `owner_id` today).
- The canvas limit (`library_nodes_plan_limit`, `PT402 plan_limit_canvases`)
  counts against `new.owner_id`, also when an editor inserts. Its early
  return now applies only when the caller has **no edit right** on the
  target (the parent's tree): such an insert is left to row-level security,
  so a stranger gets `42501`, not `PT402`. (Editors can write only while the
  owner is entitled, §2.6, so for them the check is defensive.)

### 2.4 node_members

```
node_members  node_id    uuid not null references library_nodes (id) on delete cascade
              user_id    uuid not null references auth.users on delete cascade
              role       text not null check (role in ('editor', 'viewer'))
              source     text not null check (source in ('email', 'link'))
              added_by   uuid null references auth.users on delete set null
              invite_id  uuid null references node_invites (id) on delete set null
              created_at timestamptz not null default now()   -- "date shared"
              opened_at  timestamptz null    -- first time the member opened the node or anything under it
              last_opened_at timestamptz null
              primary key (node_id, user_id)
              index on (user_id)
              -- trigger: user_id is not the node's owner
              -- authenticated: select rows where user_id = auth.uid(), or the node's owner is auth.uid().
              --   No direct writes: the functions of §2.8 only.
```

The owner is never a member row. When a node is purged (hard delete) its
rows cascade.

### 2.5 node_invites and node_link_access

```
node_invites  id               uuid primary key default gen_random_uuid()
              node_id          uuid not null references library_nodes (id) on delete cascade
              email_normalised text not null      -- §1.3: NFC, trimmed, lower-case
              role             text not null check (role in ('editor', 'viewer'))
              invited_by       uuid not null references auth.users on delete cascade
              created_at       timestamptz not null default now()
              expires_at       timestamptz not null default now() + interval '30 days'
              accepted_at      timestamptz null
              accepted_by      uuid null references auth.users on delete set null
              cancelled_at     timestamptz null
              unique index on (node_id, email_normalised) where accepted_at is null and cancelled_at is null
              index on (email_normalised) where accepted_at is null and cancelled_at is null
              -- authenticated: select invites of nodes the caller owns. No direct writes.
              -- service_role: all (the phase 1b email route reads it).

node_link_access  node_id    uuid primary key references library_nodes (id) on delete cascade
                  mode       text not null default 'restricted' check (mode in ('restricted', 'link'))
                  role       text not null default 'viewer' check (role in ('editor', 'viewer'))
                  link_key   text not null      -- 22-char base64url of 16 random bytes (§1.2)
                  updated_at timestamptz not null default now()
                  -- created on first use; no row = Restricted, no key yet
                  -- authenticated: select rows of nodes the caller owns. No direct writes.
```

An invite is **pending** while `accepted_at`, `cancelled_at` are null and
`expires_at > now()`. The link key is stored as it is (the owner must be
able to copy the link from any device); only the owner can read it.
Comparison in `open_node_link` is of the whole string.

### 2.6 Access helpers

All `security definer`, `stable`, execute for `authenticated` and
`service_role`, caller = `auth.uid()`.

- **`member_role_in_scope(p_scope uuid[]) returns text`**: the highest role
  (`editor` > `viewer`) among the caller's `node_members` rows with
  `node_id = any(p_scope)` **whose node is not in the Trash**. A member row on
  a trashed node gives no access: trashing a share root takes away the access
  it gives (its whole tree), restoring gives it back.
- **`node_role(p_node uuid) returns text`**: `'owner'` when the caller owns
  the node (whether or not it is in the Trash); null when the node is
  deleted; otherwise `member_role_in_scope(S(node))`.
- **`can_edit_scope(p_scope uuid[], p_owner uuid) returns boolean`**: the
  caller is `p_owner`, or `member_role_in_scope(p_scope)` is `editor` and
  `sharing_active(p_owner)`. Used by the library policies and guard.
- **`sharing_active(p_owner uuid) returns boolean`** (`service_role` and the
  definer functions only): `app_config.sharing_enabled and
  is_entitled(p_owner)`. With billing off `is_entitled` is true.
- **`can_read_board(p_board_id uuid) returns boolean`**: the board exists and
  `node_role(board id)` is not null. Sharing being paused does not affect
  reading.
- **`can_edit_node(p_node uuid) returns boolean`**: the caller owns the
  node, or the node is not deleted, `member_role_in_scope(S(node))` is
  `editor` and `sharing_active(owner)`.
- **`can_edit_board(p_board_id uuid) returns boolean`**: `can_edit_node`
  and `boards.read_only` is false (the existing plan lock, unchanged; it is
  only ever true while the owner is not entitled, which pauses members
  anyway).
- **`board_access(p_board_id uuid) returns jsonb`** (`authenticated`,
  `volatile`, POST): what the client needs to show and enforce, in one call.
  It first runs `apply_plan_lock(owner)`.

  ```json
  { "role": "owner" | "editor" | "viewer" | null,
    "state": "ok" | "read_only" | "paused" | "gone",
    "title": "Linear algebra week 3" | null,
    "owner": { "userId": "…", "displayName": "Anna Lind", "colour": 2 } | null,
    "shareRoot": "<node id the caller's access comes from, nearest first>" | null,
    "liveEligible": true,
    "epoch": 7 | null,
    "realtime_tuning": { } }
  ```

  | Caller | `state` |
  |---|---|
  | owner, `read_only` false | `ok` |
  | owner, `read_only` true | `read_only` (behaviour spec §17.8) |
  | editor or viewer, `sharing_active(owner)` | `ok` |
  | editor or viewer, not `sharing_active(owner)` | `paused` |
  | anyone else, a removed member, a node in the owner's Trash, a board that does not exist | `gone`, every other key null |

  `shareRoot` is the nearest node in `S(board)` that carries one of the
  caller's member rows (the board itself first). `liveEligible` is §2.9.
  `epoch` is `boards.channel_epoch`; `realtime_tuning` is
  `app_config.realtime_tuning` (§4.8). "Not a member" and "does not exist"
  are deliberately the same answer.

### 2.7 Row-level security

**library_nodes** (replaces `library_nodes_owner`):

| Operation | Allowed when |
|---|---|
| select | `owner_id = auth.uid()`, or `member_role_in_scope(S(node))` is not null. **No `not deleted` condition:** members also read tombstones (deleted rows) inside a shared tree whose share root is not in the Trash, and clients filter them out (they also tell a member's device that another editor deleted an item). Postgres checks the select policy against the new row of an update, so without this an editor's soft delete would always be refused. A trashed share root hides its whole tree, and a trashed board's content stays unreadable (`can_read_board`). |
| insert | `owner_id = auth.uid()` (as today), or `parent_id` is not null and `can_edit_node(parent_id)` (the foreign key makes `owner_id` the parent's owner) |
| update | using: the owner, or `member_role_in_scope(S(node))` not null; with check: the owner, or the row has ancestors and `can_edit_scope(ancestors, owner_id)`. What a member may change is decided by the guard below. |
| delete (hard) | the owner only |

Guard for members (`before insert or update` trigger
`library_nodes_member_guard`, `security definer`; skipped for the service
role, the owner, and the trigger's own descendant updates):

- **Insert** under someone else's folder: a **viewer** of that tree gets
  `PT403 owner_only`; a **paused editor** gets `PT403 sharing_paused`;
  anyone without a role is left to row-level security.
- **Update:** edit rights come from the node's **ancestors**:
  `member_role_in_scope(old.ancestors)` must be `editor` (edit access
  through a folder strictly above the node). The node a share was made on
  (a member's share root) therefore cannot be renamed, moved or deleted by
  its members. A member with only a viewer role there, or a role only on
  the node itself, gets `PT403 owner_only`; a non-member is left to
  row-level security. An editor while sharing is paused gets `PT403
  sharing_paused`.
- Columns that may change: `name`, `sort_order`, `parent_id`, and `deleted`
  from false to true (plus the trigger-maintained `updated_at`,
  `deleted_at`, `ancestors`). Anything else, and `deleted` from true to
  false (restoring is the owner's), raises `PT403 owner_only`. Changing
  `owner_id` or `kind` is refused earlier by the existing
  `library_nodes_guard` with `42501`.
- **Inside a folder already in the Trash** only the soft delete of the rest
  of its contents is accepted (clients flag a deleted folder's contents row
  by row); any other change there raises `PT403 owner_only`.
- A new `parent_id` must satisfy `can_edit_node(new parent)`: members move
  items **within** the shared tree; only the owner moves items out of it.
- Deleting is the soft delete as today: the item goes to the **owner's**
  Recently deleted (it is the owner's row; `deleted_at` is set by the
  existing trigger). A client that deletes a folder marks everything inside
  it deleted too (billing-contract, "Conventions"), which the policy allows
  because those rows are inside the same tree.
- The existing plan-lock trigger (renaming a read-only canvas) and the
  restore limit run as today.

**boards, board_patches:** select `using (public.can_read_board(id))` /
`using (public.can_read_board(board_id))`. `board_changes(_b64)` stays
`security invoker`, so it returns a shared board to its members and no rows
to anyone else.

**node_members, node_invites, node_link_access:** as in §2.4–2.5.

**board_files:** select: `owner_id = auth.uid()` or `can_read_board(board_id)`;
insert: `owner_id = auth.uid()` (the owner keeps today's rule, so an owner
can still record files on their own read-only boards; the patch that shows
the file is what is refused) or `can_edit_board(board_id)` (members; the
foreign key forces `owner_id` = the board's owner); delete: `owner_id =
auth.uid()` (owner only).

**realtime.messages:** §4.2.

### 2.8 Functions

All `security definer`, `authenticated` + `service_role`, `28000` signed
out, `22004` for a null argument. "Owner only" failures are `P0002 not
found` for anyone else (nothing reveals that a node exists).

| Function | Does | Refuses |
|---|---|---|
| `invite_to_node(p_node uuid, p_email text, p_role text) returns jsonb` | Owner only. Normalises the address. If it is the owner's own address: returns a random `inviteId` that is not saved, and does nothing. If an account has this address **verified** (`auth.users.email_confirmed_at` not null): inserts or changes its member row (`source = 'email'`, the invited role; a link member becomes an email member, and if that lowers its role the board epochs are rotated, §2.10) and records the invite as accepted. Otherwise inserts a pending invite, or **renews in place** an existing open one, pending or expired (new role, new `expires_at`). Returns `{ "inviteId": "…", "status": "invited" }` in every case. | `22023` malformed address or role; no profile → `PT428 profile_required`; `sharing_enabled` off → `PT403 sharing_disabled`; owner not entitled → `PT402 plan_required_sharing`; direct members + pending invites of the node ≥ `share_max_members` → `PT409 board_full`; more than `share_max_invites_per_day` new invites by this owner in 24 h → `PT429 invite_rate_limited` (renewals do not count) |
| `cancel_invite(p_invite uuid) returns void` | Owner only; sets `cancelled_at` (idempotent). | — |
| `redeem_invites() returns integer` | For the caller's address from `auth.users` with `email_confirmed_at` not null (the same address as the JWT's `email` claim): every pending invite for it whose node is not deleted and whose owner has `sharing_active` becomes a member row (`source = 'email'`, never lowering an existing role) and is marked accepted. Invites of paused owners stay pending (and may expire). Returns how many were redeemed; never errors on content. | — |
| `set_link_access(p_node uuid, p_mode text, p_role text) returns jsonb` | Owner only. Creates the row (with a new key) if missing, sets mode and role. Switching to `restricted` deletes every `source = 'link'` member row of **this node**; changing the role sets every link member row of this node to it. Returns `{ "mode", "role", "key" }`. Rotates epochs when anyone loses access or is downgraded (§2.10). | `link` mode: `sharing_enabled` off → `PT403 sharing_disabled`; owner not entitled → `PT402 plan_required_sharing`. `restricted` is always allowed. |
| `reset_link(p_node uuid) returns jsonb` | Owner only. A new key; members unchanged. Returns `{ "mode", "role", "key" }`. Allowed whatever the plan. | — |
| `get_sharing(p_node uuid) returns jsonb` | Owner only. `{ "mode", "role", "key" }` (creating the row with a key if missing, mode `restricted`). | — |
| `open_node_link(p_node uuid, p_key text) returns jsonb` | A caller who already has access (the owner, or a member through `S(node)`) gets their role back first, and nothing changes. Otherwise requires `node_link_access` of **this node** with `mode = 'link'` and the key equal, takes the node row `for update` (serialises the count), and inserts a member row `source = 'link'` with the link role. Returns `{ "nodeId", "kind", "role" }`. | checked in this order: no profile → `PT428 profile_required`; `sharing_enabled` off → `PT403 sharing_disabled`; no such node, node deleted, mode restricted, key null, missing or wrong → `P0002 not found`; not `sharing_active(owner)` → `PT403 sharing_paused`; node full → `PT409 board_full` |
| `leave_node(p_node uuid) returns void` | Deletes the caller's member row on this node (idempotent). | — |
| `set_member_role(p_node uuid, p_user uuid, p_role text) returns void` | Owner only. Allowed while paused (takes effect on resume). | `22023` bad role |
| `remove_member(p_node uuid, p_user uuid) returns void` | Owner only; deletes the row (idempotent). | — |
| `mark_node_opened(p_node uuid) returns void` | For each of the caller's member rows on `S(node)`: `opened_at = coalesce(opened_at, now())`, `last_opened_at = now()`. Called when a shared board or folder is opened (online). | — |
| `node_people(p_node uuid) returns table (user_id uuid, display_name text, colour smallint, role text, source text, via uuid, via_name text, email text, status text, joined_at timestamptz)` | For anyone who can read the node: the owner (`role = 'owner'`), then the members **on this node** (`via` null), then members inherited from folders above (`via` = that folder, nearest first; a person on several levels is listed once, with their highest role and nearest `via`). For the **owner only**: `email` filled, and pending invites listed with `status = 'invited'` (those on this node, and those on folders above it with `via` set); a member row with `opened_at` null is also shown as `status = 'invited'`, with `display_name` null (§1.3). For members: no email, no invites, no unopened members; `status = 'member'`. | not readable → no rows |
| `share_suggestions(p_prefix text) returns table (email text, display_name text)` | Owner's helper: addresses of people on any node the caller owns (members whose `opened_at` is set: email and display name; pending invitees and unopened members: email only) starting with the normalised prefix (at least 1 character), at most 8. | — |
| `shared_with_me() returns table (node_id uuid, kind text, title text, role text, source text, state text, owner_id uuid, owner_name text, owner_colour smallint, shared_at timestamptz, opened_at timestamptz, last_opened_at timestamptz, edited_at timestamptz, set_aside boolean)` | The caller's **share roots**: nodes with a member row of the caller, not deleted, and with no other member row of the caller on a folder above them (a share nested in an already shared folder is not a separate entry). `role` is the effective role, `state` `ok` / `paused`, `title` the node's name, `edited_at` the board's (null for a folder). `set_aside` is always false here (clients fill it from their own state, §1.9). | — |
| `owned_share_counts() returns table (node_id uuid, people integer)` | For the caller's own nodes that have direct members or pending invites: their number. Feeds the owner's badges (§1.9). | — |

`append_patch(_b64)` and `compact_board(_b64)` change as follows;
everything else about them is unchanged (row lock order, `patch_id`
retries, size limits, `edited_at`):

1. Look up the board's owner without a lock; run `apply_plan_lock(owner)`
   (not the caller's account: a guest's own plan never matters) **before**
   the row lock, as today.
2. Lock the board row `for update`.
3. Not `can_read_board` → `P0002 board not found` (as today for another
   account's board).
4. A retry of a stored `patch_id` → its seq, whatever the caller's access
   now (append only).
5. Not `can_edit_board`, in this order: `read_only` → `PT403
   board_read_only`; caller is a viewer → `PT403 board_view_only`; sharing
   not active → `PT403 sharing_paused`.
6. `append_patch` stores `author_id = auth.uid()`.

`compact_board` by an editor is allowed (so a shared board does not grow
without bound while the owner is away). File clean-up after a compaction
stays the **owner's** (§2.12): a member's device compacts but skips
`cleanupBoard`.

### 2.9 Limits per node and the live set of a board

- **Per node:** direct members (both sources) plus pending invites of one
  node ≤ `share_max_members` (30), owner not counted. Checked by
  `invite_to_node` and `open_node_link` on the node being shared.
- **Effective people of a board** = the owner plus the distinct users with a
  member row on any node of `S(board)`. Nested shares can make it more than
  30 (a folder's 30 plus a board's own).
- **The live set** is the first `share_max_members` + 1 of the board's
  effective people in this order: the owner; members on the board itself by
  `created_at`; then members inherited from each folder above, nearest folder
  first, each by `created_at`. `board_access.liveEligible` says whether the
  caller is in it.
- Only the live set **joins the board's channel** (§4.1). Someone outside it
  opens and edits the board as always (patches through the outbox, the
  30 s change check), with the notice "This board has more than 30 people.
  Live updates are on for the first 30; your changes still save." /
  "Tavlan har fler än 30 personer. Liveuppdateringar visas för de första
  30; dina ändringar sparas ändå." The live-editor limit (§6.1) then
  applies within the channel.

### 2.10 Epoch rotation for nodes

A board's channel epoch (`boards.channel_epoch`, §4.1) is incremented, and
`rotate` sent on its old topic, whenever someone may lose or reduce access
to it:

- `remove_member`, `set_member_role` editor → viewer, and `set_link_access`
  when it removes or downgrades link members (cancelling a pending invite
  and `reset_link` take access from nobody and rotate nothing);
- on a **folder**, each of these rotates **every board beneath it**: `update
  public.boards set channel_epoch = channel_epoch + 1 where id in (select
  n.id from public.library_nodes n where n.kind = 'canvas' and (n.id =
  p_node or p_node = any(n.ancestors))) returning id, channel_epoch`, then
  one `realtime.send` per returned board;
- **moving** a node so that its scope loses a shared folder (out of a shared
  folder, by the owner) rotates every board in the moved subtree, from the
  `after update of parent_id` trigger;
- moving **into** a shared folder grants access and rotates nothing;
- a member leaving (`leave_node`) rotates nothing (the leaver's own device
  leaves the channel).

### 2.11 board_patches.author_id

`board_patches.owner_id` (`not null references auth.users on delete
cascade`) is replaced by **`author_id uuid null references auth.users on
delete set null`**, filled from `owner_id` for existing rows. The old
cascade would delete a member's patches from the owner's board when the
member deletes their account; `set null` keeps the strokes and drops the
name (§8.4). Patches still cascade with their board.

### 2.12 Images on shared boards

Image files stay **in the board owner's folder** `{owner}/{hash}.{ext}`,
whoever adds them, so they survive a collaborator deleting their account,
count toward the owner's storage, and the owner's existing clean-up
(`unused_board_files`, `orphan_files`, the purge route) keeps working
unchanged.

- `board_files.owner_id` already must equal the board's owner (its foreign
  key is `(owner_id, board_id) → boards (owner_id, id)`). The client sends
  the board's owner as `owner_id` instead of relying on `default
  auth.uid()`.
- `board_files_plan_limit` (PT402 `plan_limit_bytes`) counts against
  `new.owner_id`, the board's owner, also when an editor inserts; like the
  canvas limit (§2.3) it returns early only when the caller has no edit
  right on the board, leaving that insert to row-level security (`42501`).
  No limit is set at launch.
- Storage policies on `storage.objects` for bucket `files`, in addition to
  the owner-folder ones:
  - **read:** a `board_files` row exists with `owner_id` = the folder,
    `hash` = the name's hash, on a board the caller `can_read_board`;
  - **insert:** the caller `can_edit_board` some board whose owner is the
    folder's owner (the patch that shows the file is checked separately);
    the owner keeps the own-folder rule;
  - **delete:** unchanged, owner folder only.
- **Clients** build a file's path from the **board's owner**, not the
  signed-in account (web `store/files.ts` `pathOf`, iPad
  `CanvasStore/Files.swift`). The local file cache stays keyed by hash, but
  "uploaded" is remembered per path, since the same picture may be needed
  in two folders.
- **Copying between folders:** placing a sticker, pasting, or importing onto
  someone else's board uploads to the owner's folder (from the device's
  cache, else downloaded from one's own folder first). Copying from a shared
  board to one's own (paste, "Save as sticker", "Duplicate to my boards")
  uploads to one's own folder the same way.

### 2.13 New columns on boards and app_config

```
boards      + channel_epoch              bigint not null default 0     -- §4.1, §2.10
app_config  + sharing_enabled            boolean not null default false
            + share_max_members          integer default 30 check (share_max_members >= 0)       -- per node; null = unlimited
            + share_max_invites_per_day  integer default 50 check (share_max_invites_per_day >= 0)
            + share_max_live_editors     integer default 10 check (share_max_live_editors >= 1)  -- null = unlimited
            + realtime_tuning            jsonb not null default '{}'   -- §4.8
```

`sharing_enabled` is the phase-1 feature flag: off, `invite_to_node`,
`set_link_access(…, 'link', …)` and `open_node_link` answer `PT403
sharing_disabled`, `redeem_invites` redeems nothing, `sharing_active` is
false for everyone (existing members see shares as paused) and clients hide
every sharing control. The hosted service turns it on when legal v1.4 is
published; `selfhost/init.sh` turns it on.

### 2.14 How recipients see library changes

- A member's client reads the shared subtrees with the same query as the
  own library, `library_nodes` (RLS returns the shared rows too, tombstones
  included, §2.7: a row with `deleted` set is dropped from the device's
  copy of the shared tree), and **separates them by `owner_id`**: own rows build the library; others'
  rows build the Shared with me page and its folders. (Web
  `store/remote.ts` `listNodes` selects without `owner_id` today and must
  add it; the iPad's `SupabaseRemote.swift` likewise.)
- They are refreshed when the Shared with me page or a shared folder is
  opened, when the app comes to the front or goes online, and every 30 s
  while such a page is on screen, together with `shared_with_me()`. Local
  copies of shared nodes are kept on the device like own ones (offline
  browsing), in their own store so they never mix with the account's tree.
- Editors' changes to a shared tree (create, rename, move, delete) go
  through the outbox as today's library changes (behaviour spec §17.2),
  with `owner_id` set to the tree's owner.
- A library broadcast channel (per share root) is a later improvement, not
  v1.

### 2.15 Tests (RLS)

`supabase/tests/collaboration.test.sql` (run by `selfhost/test-db.sh` and
`pnpm db:*`) covers, for each of owner, editor and viewer (each on the board
itself and through one and two folder levels), link member, non-member,
removed member, member of a trashed node, member while the owner has lapsed,
owner of a plan-locked board, and with billing off:

- `library_nodes`: select of the shared subtree (tombstones included) and
  nothing above it, and nothing at all under a trashed share root; a
  viewer's insert or update (`PT403 owner_only`), a paused editor's insert
  (`PT403 sharing_paused`), a stranger's insert (`42501`, not `PT402`), only
  soft deletes inside a trashed folder;
  editor insert inside the tree (owned by the folder owner), rename, move
  within, move out (refused), delete (soft) and restore (refused), renaming
  or moving the share root (refused); the canvas limit counted against the
  owner;
- `ancestors` after insert, move of a folder with descendants, and the
  refused move into its own descendant;
- `board_changes`, `append_patch` (with the exact error), `compact_board`,
  `board_files` insert and select, Storage read and upload in the owner's
  folder;
- `invite_to_node` (same answer with and without an existing account, the
  limits), `redeem_invites` (verified address only, paused owner, expired,
  cancelled), `set_link_access` (link members removed / downgraded /
  upgraded, email members untouched), `reset_link`, `open_node_link` (right,
  old and missing key, restricted, full, paused);
- `node_people` (emails and invites for the owner only, unopened members
  shown as invited), `shared_with_me` (nested shares collapse),
  `share_suggestions`;
- the two `realtime.messages` policies (§4.2) for each role with the current
  and a stale epoch, and that each rotating action bumps every board beneath
  a folder exactly once.

## 3. Plus gating and lapse

The billing contract is [docs/billing-contract.md](../docs/billing-contract.md)
("Sharing and lapse"); this section is the behaviour.

### 3.1 Who needs Plus

- **Sharing needs the owner's Plus:** inviting people
  (`invite_to_node`), turning on "Anyone with the link"
  (`set_link_access`), people coming in through a link (`open_node_link`),
  invites being redeemed (`redeem_invites`) and members editing, all depend
  on `sharing_active(owner)`. An owner without Plus who presses **Share**
  gets the paywall, opened with "Share boards and folders with Altu Draw
  Plus. People you invite join for free." / "Dela tavlor och mappar med
  Altu Draw Plus. De du bjuder in är med gratis."
- **Guests join free.** Opening, viewing and editing someone else's board or
  folder need no plan of one's own. **Shared items do not count** toward a
  guest's 3-board limit: they are the owner's nodes, not the guest's. Boards
  an editor makes inside a shared folder are the owner's too (§2.3).
- **A guest's own plan never affects items shared with them:** a guest whose
  Plus lapses keeps editing what they are an editor on, and the frozen-3 rule
  (behaviour spec §17.8) looks only at the boards they own.
- **Billing switched off** (every self-hosted copy, or
  `billing_enabled = false`): `is_entitled` is true for everyone, so
  sharing is active whenever `sharing_enabled` is on. Nothing is paused and
  no paywall is shown.
- Copy (site, paywall, terms §3) MUST NOT imply that guests need Plus, or
  that sharing continues after the owner's Plus ends.

### 3.2 The owner's Plus ends: sharing paused

When the owner stops being entitled, **everything they share is paused**,
every shared board and every shared folder's whole tree, at once and
without a webhook arriving on time (`sharing_active` is evaluated on every
call):

| Who | What happens |
|---|---|
| **Members** (editors and viewers) | Can still open, browse, view, pan, zoom and export; cannot edit, create, rename, move or delete anything (`PT403 sharing_paused`). They stay in presence but broadcast nothing (§4.2). A board shows the notice "Sharing is paused: the owner's Plus has ended. You can still view this board." / "Delningen är pausad: ägarens Plus har upphört. Du kan fortfarande titta på tavlan." with **Duplicate to my boards** (§3.3). The Shared with me card shows "Paused". |
| **Links and invites** | Links admit nobody new (`PT403 sharing_paused`) and pending invites are not redeemed (they wait, and may expire). Nothing is revoked or cancelled. |
| **The owner** | Follows the existing lapse rule unchanged: a board stays editable for the owner only if it is one of the 3 frozen at lapse (`apply_plan_lock`, behaviour spec §17.8); boards editors made inside shared folders count as the owner's. The share dialog shows the paused note (§1.6). |
| **Owner subscribes again** | Sharing resumes with the same people, roles, links and pending invites; nothing has to be re-shared. Members' devices learn it from the next `board_access` / `shared_with_me()` read (open, the 30 s refresh, reconnect). |

Removing people, cancelling invites, Restricted and Reset link stay possible
while paused.

### 3.3 Duplicate to my boards

Available to any member (always for viewers, and for editors when paused or
when access has been lost with unsent edits, §8.2):

- **A board** becomes a **new canvas in the member's own library**, at the
  top level, named "{title} (copy)" / "{title} (kopia)". **A folder**
  becomes a new folder of that name with copies of everything in it (§1.8).
  The new boards **count toward the member's canvas limit**: when they would
  pass it, nothing is copied and the paywall opens (`PT402
  plan_limit_canvases` from the server for an offline attempt, handled as
  today).
- A board's content is the board as this device holds it (the merged
  replica, including its own unsent edits; a board of a folder this device
  has not opened is fetched first), written as fresh items: new item ids,
  new stamps from this device at clock 1, 2, … in paint order; the
  background is copied. It is an ordinary new board; nothing links it to the
  original.
- Images are copied into the member's own Storage folder (§2.12).
- **There is no duplicate RPC.** Duplicating is done by the client: it
  re-encodes the content with new ids and creates the nodes, boards and
  files through the ordinary library and board paths. The only server guard
  is the canvas limit on each new canvas (`PT402 plan_limit_canvases`).

### 3.4 Error codes

Existing codes are reused; the new messages are matched on `code` **and**
`message`, like the billing ones. `details` is for people and may change.

| SQLSTATE (HTTP) | `message` | Raised by | Client |
|---|---|---|---|
| `PT402` (402) | `plan_limit_canvases` | as today, now counted against the node's owner; also "Duplicate to my boards" past the limit | paywall |
| `PT402` (402) | `plan_required_sharing` | `invite_to_node`, `set_link_access(…, 'link', …)` when the owner is not entitled | paywall (§3.1) |
| `PT403` (403) | `board_read_only` | as today: the owner's frozen board; also any write to a `read_only` board | as today |
| `PT403` (403) | `board_view_only` | `append_patch`/`compact_board` by a viewer | set aside (§8.2), refresh access |
| `PT403` (403) | `sharing_paused` | members' writes (patches, library changes in a shared tree) and `open_node_link` while the owner is not entitled | set aside (§8.2), paused notice |
| `PT403` (403) | `sharing_disabled` | `invite_to_node`, `set_link_access(…, 'link', …)`, `open_node_link` with `sharing_enabled` off | hide sharing |
| `PT403` (403) | `owner_only` | a member's library change only the owner may make: any insert or update by a viewer, restoring from the Trash, moving out of the shared tree, renaming, moving or deleting the share root, anything but the soft delete inside a trashed folder. (Changing `owner_id` or `kind` is `42501` from the existing guard.) | take the change back, toast "Only the owner can do that." / "Bara ägaren kan göra det." |
| `PT409` (409) | `board_full` | `invite_to_node`, `open_node_link` at `share_max_members` for the node | §1.4 / dialog error |
| `PT428` (428) | `profile_required` | `invite_to_node` (the inviter), `open_node_link` without a `profiles` row | profile dialog, retry |
| `PT429` (429) | `invite_rate_limited` | `invite_to_node` past `share_max_invites_per_day` | "You've invited many people today. Try again tomorrow." / "Du har bjudit in många i dag. Försök igen i morgon." |
| `P0002` (404) | `board not found` / `not found` | as today; also a removed member, a node in the owner's Trash, `open_node_link` with a wrong, old or missing key or on a Restricted item, and owner-only functions called by anyone else | "You need access" (§1.4) or access lost (§8.1) |

## 4. Transport

The numbers here come from the Realtime spike
([docs/COLLAB-REALTIME-SPIKE.md](../docs/COLLAB-REALTIME-SPIKE.md), profile
**P2**): Realtime bills every broadcast as one send plus one per receiver,
so the clients send few, well-filled messages. Every number is a tunable
constant (§4.8).

### 4.1 Channel and epoch

- **One Supabase Realtime channel per open board**, topic
  **`board:<board id>:<epoch>`**: the board's uuid in lower-case canonical
  form and `boards.channel_epoch` in decimal (`board:3f2e…:7`). The channel
  is **private** (Realtime Authorization; "Allow public access to channels"
  is off on the project and on the self-hosted tenant), with
  `broadcast: { self: false, ack: false }` and presence key
  `<userId>:<deviceId>` (one person on two devices is two entries).
- **`boards.channel_epoch bigint not null default 0`**. It is incremented,
  in the same transaction, by every action that may take access away
  (§2.10: removing a member, editor → viewer, Restricted or a lower link
  role, moving out of a shared folder; on a folder, for every board beneath
  it). The RLS check (§4.2)
  accepts only the current epoch, so the old topic takes no new joins.
  The function then sends `rotate` on the old topic
  (`realtime.send(jsonb_build_object('v', 1, 'epoch', <new>), 'rotate',
  'board:<id>:<old>', true)`); every client still allowed leaves the old
  topic and joins the new one, which runs RLS again; a removed member's
  join is `denied`. This is what makes a kick take effect: Realtime caches
  a connection's policies until it rejoins or sends a new access token, so
  without the rotation a removed member would keep receiving until their
  token expires (3,600 s in this project).
- A client that missed `rotate` learns the epoch from `board_access`
  (§2.6, key `epoch`), which the store calls on every change check of a
  shared board (§4.4), and moves then. The removed member is left alone on
  a dead topic: it may still send there (its cached permission), but nobody
  listens.
- **When a device joins:** while a board is open and visible, the board is
  shared (`node_people` returns more than the owner, directly or through a
  folder, or this account is not the owner), and `board_access.liveEligible`
  is true (§2.9). A board nobody shares opens no channel, so single-owner
  use costs nothing in Realtime.
- **When it leaves:** when the board is closed, and after
  `HIDDEN_LEAVE_MS` = 60 s with the tab or app hidden. On coming back it
  rejoins and catches up (§4.4).
- Everything goes from the client straight to Supabase. No Next.js route
  sees board bytes, presence or cursors.

### 4.2 Authorisation (RLS on `realtime.messages`)

```
board_topic(p_topic text) returns table (board_id uuid, epoch bigint)
  -- immutable parse of 'board:<canonical lower-case uuid>:<decimal epoch>'; no row otherwise

can_read_board_topic(p_topic text) returns boolean   -- security definer, stable
  -- parses the topic, requires epoch = boards.channel_epoch, then can_read_board(board_id)
can_edit_board_topic(p_topic text) returns boolean   -- the same with can_edit_board(board_id)

policy board_channel_read  on realtime.messages for select to authenticated
  using (realtime.messages.extension in ('broadcast', 'presence')
         and public.can_read_board_topic((select realtime.topic())))

policy board_channel_write on realtime.messages for insert to authenticated
  with check (
    (realtime.messages.extension = 'presence'
       and public.can_read_board_topic((select realtime.topic())))
    or
    (realtime.messages.extension = 'broadcast'
       and public.can_edit_board_topic((select realtime.topic()))))
```

Realtime evaluates these once per join (and per `access_token` refresh), on
a probe row; it cannot tell one broadcast event from another. Hence:

- **Viewers, paused editors and an owner of a read-only board receive
  everything but broadcast nothing.** They may join and use presence (their
  avatar shows); they send no `patch`, `live` or `cursor`. This keeps a
  viewer from pushing content to other screens without storing it.
- Server-originated events (`rotate`) are sent by the definer functions with
  `realtime.send`, not by clients.
- **Creating the policies:** `realtime.messages` exists only once the
  Realtime service has started, so the migration defines
  `ensure_realtime_board_policies()`, which creates the two policies (and
  does nothing when the table is missing) and is called by the migration
  when the table exists. Self-host's `migrate.sh` calls it after Realtime is
  healthy.
- Reactions (phase 4), which viewers send too, go on a second topic with its
  own policies (`board:<id>:<epoch>:audience`, §7.5). Ping is an editor's
  action (§7.4) and stays on the main topic.
- Every database write is checked again regardless (`append_patch` checks
  `can_edit_board` on each call), so a stale channel permission can never
  persist anything.
- `can_read_board` MUST stay cheap (indexed lookups on `node_members`, the
  `ancestors` array and `boards`): each private join takes a database connection from Realtime's
  pool.

### 4.3 Messages

Broadcast events with JSON payloads. Every payload has `v: 1`; a receiver
ignores an event it does not know and a payload whose `v` it does not know.
Coordinates are board units (rebuild-spec §2.1) as JSON numbers rounded to
1/1000. Ids are the 16-hex item ids of board-format §3. (Binary payloads,
Realtime protocol 2.0.0, may replace JSON later; they cut bytes, not the
message count.)

**`patch`** — the device that stored patches tells the others:

```json
{ "v": 1, "seq": 1234, "patch_b64": "<base64 of the patch as stored>" }
```

- At most **one per `PATCH_BROADCAST_MIN_MS` = 2 s per device**. A patch
  stored sooner after the previous broadcast waits for the 2 s mark. If
  more than one is waiting then, one `patch` is sent with the **highest**
  seq and **no** `patch_b64`; receivers catch up (§4.4).
- `patch_b64` is also omitted when it would be longer than
  `PATCH_BROADCAST_MAX` = 262,144 characters.
- Sent only for patches this device's outbox stored just now, not for a
  retry answered with an older seq.

**`live`** — the stroke being drawn (phase 3), never stored:

```json
{ "v": 1, "id": "3f9c0a1b2c3d4e5f", "n": 0, "t0": 1733312000123,
  "style": { "brush": "pen", "color": "#ffffff", "opacity": 1, "width": 2, "fill": null },
  "shape": null,
  "points": [[10.5, 20.25, 0], [11, 21.125, 16]],
  "tip": { "x": 11, "y": 21.125, "hover": false },
  "end": false }
```

- `id` is the id the committed stroke will have (the engine creates it when
  the stroke starts, `createItemId` in `drawActions.ts`). `n` counts the
  stroke's batches from 0. `t0` is the sender's clock (ms since the epoch)
  at the stroke's first point, in batch 0 only.
- `points` are the freehand points **added since the previous batch**,
  each `[x, y, t]` with `t` = ms since `t0` (integer). For a shape
  (rebuild-spec §6.3, §7) `points` is empty and `shape` is the whole current
  geometry in board-format §1.1 form (`{"kind": "circle", "cx": …, "cy": …,
  "r": …}`); a snap replaces it.
- **Batched every `LIVE_BATCH_MS` = 250 ms** while points are added; no
  message when nothing changed; at most 512 points a batch (more wait for
  the next). **A stroke committed before its first batch was due sends no
  `live` at all**: the committed patch alone draws it.
- `tip` is the sender's pointer or Pencil tip at the end of the batch.
  **While drawing, the cursor rides in `live`**: no separate `cursor` is
  sent.
- `end` is `false` in every batch but the last: `"commit"` when a stroke
  that has sent batches is committed, `"abandon"` when it is dropped (palm,
  second finger, Escape, a tap that stores nothing), with `points` empty.
- An eraser sweep, a fill, a move and other edits are **not** streamed;
  they arrive as the patch. Typing is not streamed either: a text box's
  change group is committed every `LIVE_GROUP_SEND_MS` = 150 ms
  (`BoardEngine.ts`) and reaches others with the next patch broadcast.

**`cursor`** — where an editor points and looks (phase 2), when not drawing:

```json
{ "v": 1, "x": 512.25, "y": 300, "tip": { "x": 510, "y": 298, "hover": true },
  "view": { "x": -120, "y": 40, "w": 1366, "h": 1024 } }
```

- `x, y`: the last pointer position over the board (mouse, finger or
  Pencil), `null` when it left the board. `tip`: the Apple Pencil tip with
  `hover: true` while it hovers (iPads with Pencil hover), else `null`.
  `view`: the sender's visible board rectangle (top-left and size, board
  units) from its camera and viewport.
- Sent at most `CURSOR_HZ` = 2 per second, only after the pointer moved at
  least `CURSOR_MIN_MOVE_PX` = 4 screen px since the last one sent (or the
  camera changed), and not once the pointer has been still for
  `CURSOR_IDLE_MS` = 1 s.
- Sent only while at least one other presence entry is on the channel and
  the window or app is visible. **Viewers never send it** (they cannot
  broadcast), and **in a room of more than `CURSOR_ROOM_MAX` = 8 presence
  entries nobody sends it** (lecture mode; except the follow leader, §7.1).
- Receivers interpolate between positions over the interval.

**`kick`** — a courtesy from the owner's device (phase 2; phase 1 clients
act on it too):

```json
{ "v": 1, "userId": "<uuid>" | "*", "reason": "removed" | "role" | "deleted" }
```

Sent after `remove_member` / `set_member_role` (`userId` = that member) and,
best effort, before the owner deletes the canvas for good (`"*"`,
`"deleted"`), so well-behaved clients react at once. The rotation (§4.1) is
what actually cuts a member off. A broadcast's fields are not authenticated
(§12), so a receiver never acts on the payload alone: a device whose user
matches (or `"*"`) calls `board_access` and acts on that answer (§8.1).

**`rotate`** — sent by the server only (§4.1): `{ "v": 1, "epoch": 8 }`.
Receivers call `board_access`; if it confirms the epoch and still grants
access, they leave the old topic and join `board:<id>:8`.

**Phase 4** adds `summon` (§7.2), `laser` (§7.3) and `ping` (§7.4) on this
topic and `react` (§7.5) on the audience topic; their payloads are given
there.

**Client rate limit:** every device sends at most `CLIENT_MSG_PER_S` = 6
broadcasts per second with bursts of `CLIENT_MSG_BURST` = 10 (a token
bucket). When the bucket is empty, `live` points are kept for the next
batch and `cursor` updates are dropped; `patch` and `kick` wait for a
token.

### 4.4 Receiving patches, ordering and gaps

The board's row keeps `seq`, the highest seq merged (store `BoardRow.seq`).
For a `patch` message with seq `s`:

| Condition | Action |
|---|---|
| `s ≤ row.seq` | ignore (already merged) |
| `s = row.seq + 1` and `patch_b64` present | decode, merge (`BoardReplica.merge`, then `applyRemote`, as for any catch-up), `row.seq = s`, `row.patchBytes += byte length` |
| `s > row.seq + 1`, or `patch_b64` absent, or the body fails to decode | schedule a catch-up, `board_changes(row.seq)`, after `GAP_WAIT_MS` = 250 ms (messages that arrive meanwhile and fill the gap cancel it; several gaps make one call) |

A broadcast patch is a hint; Postgres stays the source of truth. Patches
can arrive out of order (two devices store seq 7 and 8; 8's broadcast
arrives first): the gap rule covers it, and merging is idempotent and
order-independent (board-format §9.1). All of it runs in the board's queue
(`withBoard` in `store/boards.ts`), like every other merge. The sender's
own `patchSent` already advances `row.seq` or catches up; it is unchanged.

- **Catch-up on (re)join:** every time the channel becomes joined (first
  join, reconnect, rotation, coming back after being hidden) the device
  runs `board_changes(row.seq)` once, **after** the join is confirmed.
- **The poll stays as a safety net:** the existing change check (30 s while
  open and visible, behaviour spec §17.3) keeps running while the channel is
  not joined. While joined it runs every `LIVE_RESYNC_MS` = 120 s. For a
  shared board each check also calls `board_access` (role, state, epoch).

### 4.5 Saving while others are present

The outbox sends a board's patch `UPLOAD_MS` = 1.5 s after the last change
(behaviour spec §17.4). While the channel is joined **and at least one
other presence entry is on it**, the board uses `LIVE_UPLOAD_MS` = 500 ms;
the broadcast limit (§4.3) still applies, so others see committed changes
within about 2.5 s at worst, and strokes much sooner through `live`.
Everything else about saving is unchanged. Alone on a board, nothing
changes.

### 4.6 Presence

Each device on the channel tracks one presence entry:

```json
{ "v": 1, "userId": "<uuid>", "deviceId": "<16 hex: the device's board device id>",
  "displayName": "Anna Lind", "colourIndex": 2, "device": "ipad" | "web",
  "role": "owner" | "editor" | "viewer", "editingTextId": "<item id>" | null,
  "tool": "draw" | "highlighter" | "eraser" | "text" | "select" | "fill" | "shape",
  "since": 1733312000123, "following": "<userId>:<deviceId>" | null }
```

- `following` is phase 4 (§7.1); earlier clients send `null`. `tool` may
  also be `"laser"` and `"comment"` (phase 4).
- `since`: when this device joined the channel (its own clock, ms); used
  to rank live editors (§6.1). `deviceId` lets a device tell whose an
  item's `p` is (soft lock, §6.2).
- **`track` only when a field changes**, at most once per
  `PRESENCE_MIN_MS` = 2 s (leading edge: the first change goes at once,
  later ones within the 2 s are folded into one call at the mark). No
  periodic re-track; the Phoenix heartbeat keeps the connection.
- **Names and colours shown come from `node_people`** (§2.8) by `userId`,
  not from the presence payload; presence `displayName` / `colourIndex` are
  used only until `node_people` has been read, and for a `userId` it does
  not list nothing is shown.

### 4.7 RealtimeTransport

The apps talk to the channel only through this interface, so a dedicated
EU relay (verifying the Supabase JWT, checking `can_read_board` /
`can_edit_board` at join and every 30–60 s, and stamping the sender) can
take over the high-rate `live` and `cursor` streams without touching the
store or the engine:

```ts
interface RealtimeTransport {
  join(topic: string, presence: PresenceState, handlers: ChannelHandlers): BoardChannel;
}

interface BoardChannel {
  readonly state: "joining" | "joined" | "closed" | "denied";
  send(event: "patch" | "live" | "cursor" | "kick", payload: object): void; // through the token bucket; dropped unless joined
  track(presence: PresenceState): void;   // replace this device's presence (rate-limited, §4.6)
  peers(): PresenceState[];               // everyone else's, by presence key
  refreshToken(accessToken: string): void;
  leave(): void;
}

type ChannelHandlers = {
  onMessage(event: string, payload: unknown): void;
  onPresence(peers: PresenceState[]): void;
  onState(state: BoardChannel["state"]): void; // "denied": the join was refused by RLS
};
```

- **Web:** supabase-js `channel(topic, { config: { private: true, broadcast:
  { self: false }, presence: { key } } })` in a new `sync/realtime.ts`;
  supabase-js passes refreshed tokens to Realtime itself.
- **iPad:** `Realtime.swift` in `CanvasStore`, a `URLSessionWebSocketTask`
  speaking Supabase Realtime's Phoenix channel protocol by hand
  (`/realtime/v1/websocket?apikey=…&vsn=1.0.0`, `phx_join` with the channel
  config and `access_token`, `heartbeat` every 25 s, `broadcast`,
  `presence_state` / `presence_diff`, and **`access_token` on every token
  refresh**), matching the hand-written REST client
  (`SupabaseRemote.swift`). Its framing is checked against frames recorded
  from the local stack (`fixtures/realtime/*.json`, phase 1).
- **Reconnect:** after a drop, rejoin with back-off 1, 2, 5, 10, then every
  30 s, and at once when the app comes to the front or goes online.
  `denied` is not retried: the device calls `board_access` (§8.1).

### 4.8 Tunable constants

Defaults below. The server may override any of them through
**`app_config.realtime_tuning jsonb not null default '{}'`** (keys as
named, numbers; unknown keys ignored, missing keys take the default).
Clients read it with `app_config` at start and with each `board_access`
call. Two switches work without a release, for cost control:
`live_enabled: false` keeps every client off the channel (changes come by
polling only, §4.4); `live_strokes: false` keeps the channel (patches,
presence, cursors) but turns `live` stroke streaming off, so strokes appear
on the patch (profile P3).

| Constant | Default | Meaning |
|---|---|---|
| `LIVE_BATCH_MS` | 250 | interval between `live` batches while drawing |
| `LIVE_PLAYBACK_DELAY_MS` | 300 | how far behind the sender a receiver plays a ghost stroke (§6.3) |
| `LIVE_MAX_POINTS` | 512 | points per `live` batch |
| `live_enabled` | true | join the channel at all (false: polling only) |
| `live_strokes` | true | send and draw `live` (false: strokes appear on the patch) |
| `CURSOR_HZ` | 2 | most `cursor` messages per second |
| `CURSOR_MIN_MOVE_PX` | 4 | screen distance the pointer must move before a new `cursor` |
| `CURSOR_IDLE_MS` | 1000 | stop sending this long after the pointer went still |
| `CURSOR_ROOM_MAX` | 8 | above this many presence entries, no cursors (except the follow leader) |
| `PATCH_BROADCAST_MIN_MS` | 2000 | least time between two `patch` broadcasts from one device |
| `PATCH_BROADCAST_MAX` | 262144 | longest `patch_b64` sent; longer is sent without a body |
| `PRESENCE_MIN_MS` | 2000 | least time between two presence `track` calls |
| `HIDDEN_LEAVE_MS` | 60000 | leave the channel after the app has been hidden this long |
| `CLIENT_MSG_PER_S` | 6 | token-bucket rate of broadcasts per device |
| `CLIENT_MSG_BURST` | 10 | token-bucket size |
| `GAP_WAIT_MS` | 250 | wait before catching up on a seq gap |
| `LIVE_RESYNC_MS` | 120000 | change-check interval while the channel is joined (30 s while not) |
| `LIVE_UPLOAD_MS` | 500 | outbox delay while others are present (1.5 s alone) |
| `GHOST_TIMEOUT_MS` | 5000 | a ghost (or a laser trail that never drew) with no news for this long is removed (§6.3, §7.3) |
| `teaching_enabled` | true | follow, bring everyone here, laser, ping, reactions and the audience topic (false: none of them; comment pins unaffected) (§7.0) |
| `LASER_FADE_MS` | 1500 | a laser point fades to nothing over this long after it is drawn (§7.3) |
| `PING_HOLD_MS` | 500 | a still press with the Laser tool this long sends a ping (§7.4) |
| `PING_MS` | 1000 | how long a ping's ring takes to grow and fade (§7.4) |
| `REACTION_MS` | 3000 | how long a reaction bubble shows (§7.5) |
| `REACTION_MIN_MS` | 1000 | least time between two reactions from one device (§7.5) |
| `share_max_members` | 30 | `app_config` column (§2.13) |
| `share_max_live_editors` | 10 | `app_config` column (§2.13) |

## 5. Item-scoped undo

Replaces the history model of rebuild-spec §12 for every board, shared or
not (one device of one account behaves exactly as before unless a change
from another device arrives). Phase 1. Web `board/history.ts`, iPad
`CanvasEngine/Board/History.swift`; vectors in `fixtures/logic/history/`
and `session/boardEngine.session.json` (§11).

**Why.** Today a step is a whole board, and undo puts that board back.
Remote changes are folded into every stored board
(`BoardReplica.applyTo(board, won, false)`): a remote edit or delete
replaces or removes the item in every step that holds it, and a remote
item is inserted into every step unless this device created it. That
already keeps most remote work, but not all of it: undoing the step that
created an item removes it even if someone else has edited it since
(example 1), and undoing past a remote edit to an item this device also
edited later loses the remote edit (example 5). With several people on a
board those cases are common.

### 5.1 Model

- **Device:** "this device" is the device id `D` the replica writes as `p`
  (board-format §9.2). Every other device id is **another device**, whether
  it belongs to another account or to the same account. Nothing in this
  section looks at accounts.
- **History:** step 0 (the board as opened), then steps 1 … n, and the
  index `k` of the current step (0 ≤ k ≤ n). At most 200 steps besides
  step 0, the oldest dropped first (unchanged).
- **A step's change set:** step `i ≥ 1` holds, for each item id it changed,
  `before(id)` and `after(id)`: the item as it was just before and just
  after the step, or **absent** (the item did not exist / was deleted).
  An implementation that stores whole boards has the change set implicitly:
  the items that differ (by identity, `sameBoard`) between step `i − 1` and
  step `i`. Either representation MUST give the results below.
- **Recording** is unchanged: what makes one step is rebuild-spec §12
  ("Each of these is one step"); `push` records a new step and drops redo
  steps; `amend` extends the current step (a typing session). An id that
  enters a step's change set takes as `before` the item's value on the live
  board just before this device's write.
- The background and items of an unknown kind are never in a change set
  (rebuild-spec §12, board-format §12).

### 5.2 Foreign items

An item `id` is **foreign** to a step when the replica's current record for
`id` (live or tombstone) has `p ≠ D`.

Because the step wrote `id` with `p = D` and the replica keeps only the
newest record (board-format §9.1), a current record with `p ≠ D` is always
newer than that write: another device has written the item since (edited,
moved, recoloured, deleted it, or undone its own creation of it).
Equivalently: its `p` is not this device and its stamp is newer than the
stamp this device gave the item in the step. A write from another device
that **lost** to this device's write (an older concurrent stamp) leaves
the record with `p = D`, so it does not make the item foreign.

### 5.3 Folding remote changes into history

When `BoardReplica.merge` returns a record for `id` that **won**, before
the live board is updated:

1. **Every** step that has `id` in its change set, on both sides of `k`,
   loses `id` from its change set.
2. A step whose change set becomes empty is removed. For each removed step
   `j ≤ k`, `k` decreases by 1. (Step 0 is never removed.)
3. The live board gets the record as today (rebuild-spec §17.3: only
   changed items are touched, deactivated if active or selected, new items
   by creation order).

Remote **creations** never enter a change set, so undo and redo never
touch them. Records of this device that come back from the server change
nothing (they do not win). A record that did not win changes nothing.

### 5.4 Undo and redo

**Undo** (when `k > 0`), for step `S = k`:

1. Start from the **live board** (not a stored board).
2. For each `id` in `S`'s change set that is **not foreign** (§5.2):
   - `before(id)` absent: remove the item;
   - `before(id)` present and the item is on the board: replace it in place;
   - `before(id)` present and not on the board: insert it at its place in
     the paint order (board-format §1.3: by `(oc, op, id)`, from the
     replica's record or the origin it kept when the item was deleted,
     `BoardReplica.origins`); an image also keeps its own `layer` and
     `order`.
   Foreign ids are **skipped**: they keep what the other device wrote.
3. `k := k − 1`.
4. Then as rebuild-spec §12 "After undo or redo": deactivate, clear the
   selection, and commit the result as an ordinary change (the replica
   writes the restored items with new stamps, `p = D`).

**Redo** (when `k < n`), for step `S = k + 1`: the same with `after(id)`,
then `k := k + 1`.

- If every id of the step is foreign (possible only when §5.3 did not run,
  for example a record merged before the step was recorded), the step
  changes nothing and `k` still moves; no empty step is created.
- `canUndo` = `k > 0`; `canRedo` = `k < n`.
- A step recorded **after** a remote change contains the item with
  `before` = the remote version, so undoing it brings back the other
  device's version, not an older one.
- Undo on a read-only, viewer, paused or live-editor-limited board is off
  (as for read-only boards today).

### 5.5 Worked examples

`A` = `aaaaaaaaaaaaaaaa` is this device, `B` = `bbbbbbbbbbbbbbbb` another
one (another account or the same, it makes no difference). `s1@P` is
stroke `s1` at position `P`; stamps are `(c, p)`. "Today" is the current
snapshot behaviour, for contrast. These are the cases the history vectors
pin (§11).

**1. Someone edits what I drew.**
A draws `s1@P` (step 1 = {s1: absent → s1@P}; record (1, A)). B moves it
to `Q` (record (2, B) wins; §5.3 empties step 1, which is removed; k = 0).
A presses undo: nothing to undo. Board: `s1@Q`.
*Today:* undo goes to step 0 and deletes `s1`, taking B's move with it.

**2. Someone deletes what I drew.**
A draws `s1` (step 1) and `s2` (step 2). B erases `s1` (tombstone (3, B)
wins; step 1 is removed; k = 1). A undo → `s2` removed, k = 0, canUndo
false. Redo → `s2` back. `s1` never comes back.

**3. A step with two items, one of them taken over.**
B drew `s1@P1`, `s2@P2`. A moves both by the same offset (step 1 =
{s1: @P1 → @Q1, s2: @P2 → @Q2}; records (3, A), (4, A)). B recolours `s2`
red (record (5, B), which B wrote after seeing A's move: `s2@Q2` red; §5.3
removes `s2` from step 1). A undo → `s1@P1` (record (6, A)); `s2@Q2` red
stays. A redo → `s1@Q1` (record (7, A)); `s2` untouched.

**4. A concurrent edit that lost.**
B drew `s1@P` (1, B). A moves it to `Q` (step 1; record (5, A)). B,
before seeing that, recolours it (record (3, B)): on A it does not win,
nothing is folded. A undo → `s1@P` with A's colour (record (6, A)). B's
recolour was lost to last writer wins, as it would have been without undo.

**5. A remote edit between two of my steps.**
A creates text box `t` "one" (step 1). B changes it to "one two" (record
wins; step 1 is emptied and removed; k = 0). A types: "one two three"
(step 1 = {t: "one two" → "one two three"}). A undo → `t` "one two"
(B's words kept); canUndo false.
*Today:* the steps are [no t, "one two", "one two three"]; a second undo
deletes `t`, B's words included.

**6. The redo side.**
B drew `s1@P`. A moves it to `Q` (step 1), then undoes (s1@P, record
(6, A), k = 0). B moves it to `R` (record (7, B); step 1, on the redo
side, is emptied and removed). canRedo false. Board: `s1@R`.

**7. Never bring back what another device deleted.**
B drew `s1`. A erases it (step 1 = {s1: s1 → absent}; tombstone (5, A)).
B undoes drawing `s1` on B's device (tombstone (6, B), which wins on A;
step 1 is removed). A cannot undo the erase; `s1` stays gone, as B wanted.

**8. Foreign check without a fold.**
A draws `s1` (step 1, record (1, A)). Before A's history sees it, the
replica's record is replaced by (4, B) without §5.3 running (a vector can
set this up directly). A undo: `s1` is foreign, skipped; k = 0; the board
keeps B's `s1`.

## 6. Presence, soft lock and ghosts

Rendering and engine behaviour driven by the channel. None of it is stored
and none of it becomes a board item.

### 6.1 People on the board (phase 2)

- **Avatar stack** at the top right of the board, left of the account
  button: one 28 px circle per person (presence entries grouped by
  `userId`; the owner first, then by `since`), initials (§2.1) in white on
  the person's colour, a 2 px white ring; at most 5, then "+n". This device's
  own person is not shown. Tapping an avatar opens a menu with the name and
  role, **Go to** (centres this view on their `view`, phase 2) and
  **Follow** (phase 4, §7.1).
- **Live editors.** The people allowed to edit right now are, among
  presence entries with role owner or editor and state `ok`, grouped by
  `userId`: the owner, then the others by earliest `since` (ties: presence
  key as bytes), up to `share_max_live_editors`. A device whose person is
  past the limit treats the board as read-only, with the notice "{n} people
  are editing this board. You can watch, and you can edit when someone
  leaves." It becomes editable by itself when a place frees up. A device
  that is not joined (offline, no channel) is not limited: its edits merge
  later as always.
- **Cursors:** for each `cursor` (or the `tip` of a `live` batch) an arrow
  in the sender's colour with their name in a pill beside it (12 px, white
  text on the colour), interpolated over `1000 / CURSOR_HZ` ms. A Pencil
  tip is a 6 px ring while hovering and a filled 4 px dot while touching.
  A cursor is hidden when `x` is `null`, when its entry leaves presence,
  and `CURSOR_IDLE_MS + 4 s` after its last update.
- **Viewport outlines:** another editor's `view` is drawn as a 1.5 px
  outline in their colour, their name at its top-left corner, only while
  the rectangle is at least partly visible and smaller than 90 % of this
  view in both directions (otherwise it adds nothing).
- **Overview** (phase 2): from the avatar menu, "Where is everyone" opens a
  160 × 120 px panel showing the bounding box of the board's content and
  everyone's last `view` as outlines in their colours; tapping a point
  centres this view there.

### 6.2 Text box soft lock (phase 2)

A whole text box is one record (board-format §6.2), so two people typing in
one box would overwrite each other. Presence prevents most of it:

- While **another** presence entry (another person, or this person on
  another device) has `editingTextId = X`, this device **cannot start
  editing X**: a double-click or tap that would open it (rebuild-spec §8.1,
  §9.6) shows the toast "{name} is typing in this box." / "{name} skriver
  i den här rutan." and does nothing else. X shows a 2 px outline in that
  person's colour and the label "{name} is typing…" above its top-left
  corner.
- X can still be **moved, resized, recoloured and deleted**: those are
  ordinary last-writer-wins edits.
- This device sets its own `editingTextId` when a text box becomes active
  for editing and clears it when editing ends (presence updates are
  rate-limited, §4.6; the first change goes at once).
- **Race:** two devices that start editing X within the presence delay both
  keep editing; there is no tie-break. While this device is editing X and a
  remote record for X wins, the open editor keeps what this person typed,
  and the next commit (within `LIVE_GROUP_SEND_MS`) writes it with a newer
  stamp, so the typist who keeps typing wins. The other person's
  concurrent typing in that box is lost. Accepted for v1; a character-level
  text merge is deferred until real use shows the need.

### 6.3 Ghost strokes (phase 3)

- A **ghost** is a remote stroke in progress, keyed by the `live` message's
  `id`. Batch 0 creates it; later batches append points or replace the
  shape. A batch for an unknown id with `n > 0` (batch 0 was lost) starts a
  ghost from that batch.
- **Playback:** let `a0` be the local time batch 0 arrived. A point with
  time `t` is drawn at local time `a0 + t + (LIVE_PLAYBACK_DELAY_MS −
  LIVE_BATCH_MS)` (50 ms with the defaults); a point whose time has passed
  is drawn at once. So the ghost moves at the speed it was drawn, about
  `LIVE_PLAYBACK_DELAY_MS` plus the network delay behind the pen.
- **Drawn** with the stroke's style, the way the engine draws its own stroke
  in progress (rebuild-spec §6, §9.1), in the same layer as this device's
  own stroke in progress and beneath it. A ghost is never hit-tested,
  selected, erased, filled, saved, exported or undone.
- **Removed** when a record with the ghost's id is merged (whether or not
  it won), in the same frame in which the committed stroke appears; at once
  on `end: "abandon"`; and `GHOST_TIMEOUT_MS` after its last message
  otherwise (the sender went away, or the stroke's patch is still on its
  way and the next patch broadcast will draw it).
- Remote changes (`applyRemote`) arriving while this device draws do not
  disturb its stroke in progress, its selection, an open text box or the
  camera (rebuild-spec §17.3); the session vectors check this at a high
  rate of remote patches (§11).

## 7. Follow mode and teaching tools (phase 4)

### 7.0 Common rules

- **Where.** Follow, Bring everyone here, Laser, Ping and Reactions need the
  live channel: they exist only on a shared board whose channel is joined
  (§4.1), and only while **`realtime_tuning.teaching_enabled`** (default
  `true`, §4.8) and `live_enabled` are on. With `teaching_enabled: false` a
  client sends no `summon`, `laser`, `ping` or `react`, ignores arriving
  ones, hides Follow, Bring everyone here, the Laser tool and the reaction
  button, stops following (silently), and does not join the audience topic
  (§7.5). The channel, presence, cursors, `live` and patches are not
  affected. Comment pins (§7.6) are board items and need neither switch:
  they work on every board, shared or not, online or offline.
- **Who sent it.** Every phase-4 broadcast carries the sender's presence key
  `"key": "<userId>:<deviceId>"`, like `cursor` and `live`. A receiver
  ignores a message whose key is not a presence entry it trusts on the
  board's **main** channel (the phase-2 `node_people` rule). The audience
  topic has no presence of its own; a `react` is checked against the main
  channel's presence.
- **The bucket.** Every phase-4 broadcast of a device takes its token from
  the device's one bucket (`DeviceSends`, §4.3), on the main and the
  audience topic alike: `summon` and a laser end batch wait for a token (in
  order, like `kick`); a laser batch is refused when the bucket is empty
  (its points wait for the next batch); `ping` and `react` are dropped when
  it is empty.
- **New constants** (§4.8, all overridable in `realtime_tuning`):
  `LASER_FADE_MS` = 1500, `PING_HOLD_MS` = 500, `PING_MS` = 1000,
  `REACTION_MS` = 3000, `REACTION_MIN_MS` = 1000, and the switch
  `teaching_enabled` = true.
- None of it is stored, undone, exported or drawn in a thumbnail, except
  comment pins, which are stored and are none of the others.

### 7.1 Follow mode

**Starting.** The avatar menu (§6.1) shows **Follow** / **Följ** beside
Go to for every person whose trusted role is owner or editor (a viewer
cannot broadcast, so cannot lead). It is not shown for viewers, nor when
teaching is off. Choosing it makes this device follow that person's
**leading device**: of that person's presence entries, the one whose
`cursor` (with a view) arrived last; failing that, the one with the earliest
`since` (ties: key). This device then tracks presence `following` = that
entry's key (§4.6; through the presence throttle, first change at once).
Viewers may follow. Following another person replaces the current leader.

**The leader.** A device **leads** while at least one trusted presence
entry on the channel has `following` equal to its own key. While leading,
its `CursorSender` (§4.3, phase-2 notes):

- ignores `CURSOR_ROOM_MAX` (lectures) — the leader sends in any room;
- sends a `cursor` on **every camera change** (still at most `CURSOR_HZ`,
  a change inside the interval going at its mark), also when the pointer is
  idle and also when the pointer has never been over the board (then
  `x: null, y: null`);
- sends its current view **once at once** when it starts leading (a first
  follower appeared), so a new follower moves without waiting for the
  leader to move. (Strictly: the next allowed send; the `CURSOR_HZ` spacing
  still applies.)
- The `drawing` gate (a stroke or laser streaming) still holds the cursor
  back; a camera change during a stroke goes after it.
- A leader that cannot broadcast (a viewer, a paused editor) sends
  nothing; its followers' cameras stay where they are. (A device past the
  live-editor limit is read-only but may still broadcast, so it can lead.)

The leader sees the chip **"{n} following you"** / **"{n} följer dig"**
(n = trusted entries following it; "1 following you" / "1 följer dig")
in the board's top bar while n ≥ 1.

**The follower's camera.** Each new `view` from the leading key (a
`cursor` message; not the `tip` of `live` or `laser`) sets the target
camera `followCamera(view, W, H)` (`fitRect` of the view rectangle into
this viewport with no margin, the zoom clamped to the zoom limits around
the rectangle's centre; a rectangle thinner than one unit counts as one
unit; vector `presence.followCamera`). The camera moves from where it is
to the target over `1000 / CURSOR_HZ` ms, every one of `x`, `y` and
`zoom` linearly (instantly with reduced motion). A target that arrives
during a move starts a new move from the camera as it is then. When
following starts and the leader's newest view is already known, the
camera moves to it at once (same easing); otherwise it waits for the first
`cursor`.

*Example:* leader view `{x: 0, y: 0, w: 1000, h: 800}`, follower
500 × 500 px → zoom = min(500/1000, 500/800) = 0.5, camera
`{x: 250 − 500·0.5, y: 250 − 400·0.5, zoom: 0.5}` = `{x: 0, y: 50, zoom: 0.5}`.

While this device has a stroke, a laser trail, a selection drag or a text
box being edited in progress, the camera does not move; it moves to the
newest target when that ends.

**Stopping.** Following stops (presence `following` back to `null`) when:

| Event | Toast |
|---|---|
| the follower pans or zooms by any means (drag with the pan tool or two fingers, Shift-drag, wheel, pinch, zoom slider or buttons, keyboard zoom, Back to start, Go to, the overview) | — |
| the follower **presses** on the board with any tool (a press that began before following started does not count) | — |
| the follower chooses **Stop** on the chip, or follows someone else | — |
| the leading key leaves presence | "{name} left" / "{name} lämnade" |
| the leader's trusted role becomes viewer, or the leader's person is no longer listed by `node_people` | — |
| the channel is no longer joined (left, hidden, denied, rotated), or teaching goes off | — |

A rotation (§4.1) rejoins with `following: null`: following does not
survive a new topic. A summon (§7.2) received while following switches to
the summoner.

While following, the chip **"Following {name} · Stop"** / **"Följer {name}
· Sluta"** shows in the board's top bar; Stop ends it. Following is a
camera rule only: the follower keeps every tool and may draw (pressing on
the board stops following first).

Vector `presence.followState`: a sequence of events (follow, summon,
pan / zoom / press / stop, presence changes, role changes, channel state,
teaching switch) → the `following` key after each and the toast, if any.
Vector `realtime.cursorThrottle` gains cases with the gate field
`leading: true`.

### 7.2 Bring everyone here

The avatar menu shows **Bring everyone here** / **Ta hit alla** to a device
that can broadcast (owner, or editor with access `ok`), when anyone else is
on the channel. It sends

```json
{ "v": 1, "key": "<userId>:<deviceId>", "view": { "x": -120, "y": 40, "w": 1366, "h": 1024 } }
```

as `summon` (waits for a token), `view` being the sender's current visible
rectangle (rounded to 1/1000). The sender shows the toast "Everyone is
following you" / "Alla följer dig".

Every receiver (viewers included; another device of the sender's own
person too) whose key check passes starts following the summon's `key`
(§7.1: presence `following` = that key), takes the summon's `view` as the
first target, and shows the toast **"{name} brought everyone here. Pan to
look around on your own."** / **"{name} tog hit alla. Panorera för att se
dig omkring på egen hand."** A summon whose sender is not owner or editor in
`node_people` is ignored. The summoner does not follow itself.

### 7.3 Laser

**The tool.** **Laser** / **Laserpekare** in the More menu, for the owner
and editors with access `ok` on a shared, joined board with teaching on;
hidden otherwise (and the tool falls back to the previous one when the
board stops qualifying). It draws with mouse, finger or Pencil; a second
finger pans and zooms as with every tool. It stores nothing, makes no undo
step, is not selected, erased or exported, and never touches the board.
Presence `tool` is `"laser"` while it is chosen.

**What this device sees.** Its own trail is drawn at once (no delay) and
fades like everyone else's.

**The press.** A press with the Laser tool does nothing visible and sends
nothing until the pointer has moved at least `CURSOR_MIN_MOVE_PX` screen px
from where it went down. Then the trail starts: its points are every
sample since the press, `t0` the time of the press. A press held still
(moving less than that) for `PING_HOLD_MS` sends a ping (§7.4) instead; the
rest of that press draws nothing. A press released before either sends
nothing. (Vector `presence.pingHold`.)

**The message.** `laser`, batched like `live` (§4.3, phase-3 notes: the
grid every `LIVE_BATCH_MS` from `t0`, relative integer `t`, at most
`LIVE_MAX_POINTS` points a batch, a batch only when points were added):

```json
{ "v": 1, "key": "<userId>:<deviceId>", "id": "<16 hex, random per trail>", "n": 0,
  "t0": 1733312000123, "points": [[10.5, 20.25, 0], [11, 21.125, 16]], "end": false }
```

- `t0` in batch 0 only; coordinates in board units rounded to 1/1000.
- `end` is `false`, or `"commit"` on the last batch when the press ends; a
  laser has no `"abandon"`: a cancelled pointer, a second finger or Escape
  ends the trail with `"commit"` too.
- **Unlike `live`, a short trail is sent:** nothing else would draw it. A
  trail that ends before its first batch was due sends one batch with all
  its points and `end: "commit"` (it takes a token at once; if there is
  none, it waits for one like an end batch). A trail that sent batches
  ends with a batch holding the points not yet sent (possibly none) and
  `end: "commit"`; it waits for a token.
- **The gate** is the `live` gate without `live_strokes`: owner or editor
  with access `ok`, the page visible, at least one other presence entry,
  the channel joined, and teaching on. `CURSOR_ROOM_MAX` does not apply.
  While a trail streams, no `cursor` is sent (`drawing`, as for `live`).

Vector `realtime.laserBatches`: a timed point stream → the `laser`
messages (the `live` cases, plus the short trail and the end batch with
points).

**Receivers** play a trail back like a ghost (§6.3, phase-3 notes): a point
with time `t` is drawn at `a0 + t + (LIVE_PLAYBACK_DELAY_MS −
LIVE_BATCH_MS)`, `a0` being the local arrival of batch 0 (for a trail first
seen at batch n > 0: arrival − `t` of its first point). A batch whose `n`
is not above the trail's last one, or for a known id from another key, is
ignored.

**Drawing:** a polyline in `#ff3b30` (system red), 4 screen px wide at any
zoom, round caps and joins, with a 6 px glow of the same colour at 30 %
opacity, above the board, ghosts and comment pins and below the cursors.
Each point fades from opacity 1 to 0 linearly over `LASER_FADE_MS` from the
moment it is drawn; the segment from point i − 1 to point i takes point i's
opacity. A trail is gone when its last point has faded, and after
`GHOST_TIMEOUT_MS` without a message if its points never came. The
sender's arrow (§6.1) moves to the last point of each batch, interpolated
over `LIVE_BATCH_MS`, as for the `tip` of `live`. The channel dropping
clears every trail. Vector `presence.laserFade`: batches and their arrival
times, and sample times → each point's opacity then.

### 7.4 Ping

A press with the Laser tool held still for `PING_HOLD_MS` (§7.3) sends

```json
{ "v": 1, "key": "<userId>:<deviceId>", "x": 512.25, "y": 300 }
```

as `ping` (dropped when the bucket is empty), at the press point in board
units, rounded to 1/1000. Every device (the sender's too, at once) draws a
ring at that board point in the sender's colour (§2.1): its radius grows
from 0 to 40 screen px and its opacity falls from 1 to 0, both ease-out,
over `PING_MS`; 3 px wide. Reduced motion: a still ring at 24 px that fades
over `PING_MS`. A ping outside this view is not drawn. Same gate as the
laser.

### 7.5 Reactions

**The audience topic.** Reactions come from viewers too, and viewers
cannot broadcast on the board's channel (§4.2). So every device that has
joined the main channel also joins **`board:<id>:<epoch>:audience`** (same
board, same epoch; private; `broadcast: { self: false, ack: false }`; no
presence key, and no presence is tracked on it), and leaves it with the
main channel; a rotation moves both. Its RLS (in a new migration and in
`ensure_realtime_board_policies()`):

```
board_audience_topic(p_topic text) returns table (board_id uuid, epoch bigint)
  -- immutable parse of 'board:<canonical lower-case uuid>:<decimal epoch>:audience'; no row otherwise
can_read_audience_topic(p_topic text) returns boolean   -- security definer, stable
  -- parses it, requires epoch = boards.channel_epoch, then can_read_board(board_id)

policy board_audience_read  on realtime.messages for select to authenticated
  using (realtime.messages.extension = 'broadcast'
         and public.can_read_audience_topic((select realtime.topic())))
policy board_audience_write on realtime.messages for insert to authenticated
  with check (realtime.messages.extension = 'broadcast'
              and public.can_read_audience_topic((select realtime.topic())))
```

The main-topic parser `board_topic` and its policies are unchanged; an
audience topic is not a main topic and the reverse. The audience topic's
denied or dropped state does not affect the main channel. The client's
builder is `audienceTopic(boardId, epoch)`; vector `realtime.topic` gains
audience cases.

**Sending.** A **reaction button** (a smiley, label "React" / "Reagera")
sits left of the avatar stack on a shared board while the audience topic is
joined and teaching is on, for everyone including viewers. It opens four
reactions:

| `r` | Shown | Label |
|---|---|---|
| `thumbs` | 👍 | "Thumbs up" / "Tummen upp" |
| `question` | ❓ | "Question" / "Fråga" |
| `party` | 🎉 | "Celebrate" / "Fira" |
| `hand` | ✋ | "Raise hand" / "Räck upp handen" |

Choosing one sends `react` `{ "v": 1, "key": "<userId>:<deviceId>", "r":
"thumbs" }` on the audience topic (dropped when the bucket is empty) and
closes the picker. At most one reaction per `REACTION_MIN_MS` per device:
the reactions are disabled until it has passed. The sender sees its own
reaction as a bubble on the reaction button for `REACTION_MS`.

**Receiving.** A `react` with an unknown `r`, or whose key is not a
trusted entry of the main channel's presence, is ignored. Otherwise a
bubble with the emoji shows on the sender's avatar (bottom right, 20 px)
for `REACTION_MS`; a newer reaction from the same person replaces it and
restarts the time. A person beyond the five avatars shown puts the bubble
on the "+n" circle. Screen readers hear "{name}: {label}" (polite live
region).

### 7.6 Comment pins

A **comment pin** marks a point on the board and carries a thread of
comments: a root comment and replies. Owner and editors add, reply,
resolve, edit and delete; viewers (and every read-only board: paused, past
the live-editor limit, the owner's lapse-locked board) see pins and read
threads but cannot add or change anything (they can still react, §7.5).
There is no "commenter" role. Pins are **free** and work on **any board**,
shared or not, with or without Plus, online or offline.

#### 7.6.1 The item

Every comment — the root and each reply — is **its own item of kind 5**
(board-format §6.5, added within version 1; older apps keep pins as opaque
items, §12). Under per-item last writer wins, concurrent replies are
therefore never lost: two people replying at the same moment write two
items, and both survive every merge order.

| Field | Root | Reply |
|---|---|---|
| `id` | its item id | its item id |
| `anchor` | `{x, y}`, the pinned board point | `null` |
| `root` | `null` | the root's id |
| `author` | the writer's **author token** on this board (§7.6.2), or `""` for none | same |
| `at` | ms since the Unix epoch on the author's device when it was first written | same |
| `text` | the comment, plain text | same |
| `edited` | whether its text was changed after it was posted | same |
| `resolved` | whether the thread is resolved | always `false` |

- **Resolve and Reopen** rewrite the root with `resolved` changed. A
  change of the root's text at the same moment as a resolve keeps only the
  later of the two (the root is one record); accepted.
- **Editing** rewrites the comment's `text` and sets `edited`; `at` and
  `author` never change.
- **Deleting a reply** writes its tombstone. **Deleting the root deletes
  the thread:** the root's tombstone and, in the same patch, the tombstones
  of every reply to it this device holds.
- A reply whose root is missing, a tombstone, or not a root (a reply, or
  another kind) is an **orphan**: kept and merged like any record, never
  shown, never counted. (A reply written while another device deleted the
  thread becomes one.) Nothing deletes orphans automatically.
- Comments are **not undo steps**, like the background: undo and redo
  never add, change or remove one, and committing the engine's board never
  writes or deletes them (they are not in the engine's lists). The eraser,
  selection, Select all, Clear, copy, paste, stickers, fill, hit-testing,
  exports, PDFs, thumbnails, Duplicate and Save as copy all leave them out.
  A copy of a board (Duplicate, Save as copy, Duplicate to my boards, §3.3)
  has no comments.

#### 7.6.2 The author: a per-board token

A comment never holds an account id. `author` is the writer's **author
token** on this board: 16 random bytes (written as a lower-case uuid), one
per (board, account), kept in `public.board_author_tokens` (migration
`20261204140000_teaching_audience.sql`). The row is deleted with the
account and with the board. So once an account is deleted, its comments
stay on the board but resolve to nobody: what the person added stays, no
longer linked to their name or account (privacy policy §5, §8.4).

- **Getting one.** `get_or_create_author_token(p_board_id uuid) returns
  uuid` (security definer) returns this account's token on the board,
  creating it the first time; it needs `can_edit_board` (signed out, a
  viewer or a stranger: `42501`). A device asks for it when it opens a
  board it may edit (online), keeps it with the board's copy, and asks
  again only if it has none. A comment written before the device has its
  token (offline on first use, or signed out) gets `author = ""`.
- **Resolving.** `comment_authors(p_board_id uuid) returns table (token,
  user_id, display_name, colour)` (security definer) lists every token of
  the board with its account and that account's profile, for callers with
  `can_read_board`; nobody else gets a row. The table itself has no client
  grant. Clients read it when the board opens and again (at most every
  5 s) when a comment arrives with a token they cannot resolve.

The name shown for a comment's `author`:

1. this device's own token on the board → this account's profile name, or
   **"You"** / **"Du"** without one; also `""` on a board nobody else has
   opened;
2. a token `comment_authors` resolves to an account that `node_people`
   still lists → that person's display name and colour (from
   `node_people`, §4.6 trust rule);
3. anything else → **"Former member"** / **"Tidigare medlem"** in grey
   with the initials "?": a deleted account (no row), someone no longer on
   the board, `""` on a shared board, a token not resolved yet or not of
   this board.

`author` is written by the client and is not checked by the server
(`append_patch` cannot read bodies): an editor can copy another member's
token into a comment (§12).

#### 7.6.3 Threads

`threadsOf(records)` (vector `comments.threads`) turns the comment records
of a board into its threads:

- a thread for every live root; its replies are the live comments whose
  `root` is that root's id;
- threads ordered by the root's `(at, oc, op, id)`; replies by `(at, oc,
  op, id)` (`at` first: people expect wall-clock order; the creation stamp
  breaks ties and covers skewed clocks deterministically);
- orphans dropped; resolved threads included with `resolved: true` (the
  page decides whether to show them).

The vector merges the same records from several devices in every order,
including two concurrent replies, a reply racing the thread's deletion, a
resolve racing a reply, and an edit, and checks the threads are the same.

#### 7.6.4 Who may do what

`commentAllowed(action, …)` (vector `comments.canAct`): `writable` is
whether this device may change the board now (owner or editor, access
`ok`, not past the live-editor limit, not lapse-locked; on an unshared
board: the board is editable).

| Action | Allowed when |
|---|---|
| add a pin, reply | `writable` |
| resolve, reopen (root) | `writable` |
| edit a comment | `writable` and the comment's `author` is this device's own token on the board (or `""` on an unshared board) |
| delete a reply | `writable` and (its author is this device's own token, or this account owns the board) |
| delete the thread (root) | `writable` and (the root's author is this device's own token, or this account owns the board) |

Text: trimmed of white space at both ends; at least 1 and at most
**2000** characters (Unicode scalar values) after trimming; line breaks
kept. Post and Save are disabled outside that (vector `comments.validText`:
text → the text stored, or null).

#### 7.6.5 On the board

- **Pin marker.** A speech-bubble marker, 28 × 28 screen px at every zoom,
  its pointed bottom-left corner on the anchor; inside, the root author's
  initials (§2.1) in white on their colour ("Former member": grey, "?"). A
  small count badge at its top right shows the number of replies when
  there are any. Pins are drawn above the board's content, ghosts and
  viewport outlines, and below laser trails, pings, cursors and the text
  editor. A pin is a button ("Comment by {name}" / "Kommentar av {name}")
  that opens its thread. Pins are not hit by tools: a press on a pin with
  any tool opens it, and draws nothing.
- **Resolved** threads are hidden. **"Show resolved comments"** / **"Visa
  lösta kommentarer"** (More menu, a check; per device, default off) shows
  them at 50 % opacity with a check mark. **"Show comments"** / **"Visa
  kommentarer"** (More menu, a check; per device, default on) hides or
  shows every pin; adding a pin turns it on.
- **Adding.** The **Comment** / **Kommentar** tool in the More menu (when
  `writable`). With it, a click or tap on the board places a draft pin
  there and opens the composer ("Add a comment…" / "Skriv en
  kommentar…", **Post** / **Publicera**, **Cancel** / **Avbryt**; Escape
  cancels, Cmd/Ctrl+Enter posts). Nothing is stored before Post. Posting
  writes the root (saved like any edit) and returns to the previous tool;
  Cancel only returns. Presence `tool` is `"comment"` while it is chosen.
- **The thread** opens in a popover beside the pin (a sheet on narrow
  screens): each comment with the author's avatar and name, its time
  (relative: "now" / "nu", "{n} min", "{n} h", then the date), "(edited)" /
  "(redigerad)", and the text (plain; no Markdown, LaTeX or links). Below,
  "Reply…" / "Svara…" with **Reply** / **Svara** when `writable`. The
  root's menu: **Resolve** / **Markera som löst** or **Reopen** / **Öppna
  igen**, **Edit** / **Redigera**, **Delete thread** / **Radera tråden**
  (asks first: "Delete this thread?" / "Radera tråden?"). A reply's menu:
  **Edit**, **Delete** / **Radera**. Items are shown only when allowed
  (§7.6.4). Resolving closes the popover when resolved threads are hidden.
  A thread that is deleted or resolved elsewhere while open closes it
  (resolved: only when hidden), with no message.
- Remote comments arrive with patches like any item; an open thread updates
  in place, keeping the reply being typed.

#### 7.6.6 Strings

| Key | English | Swedish |
|---|---|---|
| tool | Comment | Kommentar |
| composer placeholder | Add a comment… | Skriv en kommentar… |
| reply placeholder | Reply… | Svara… |
| post / reply | Post / Reply | Publicera / Svara |
| resolve / reopen | Resolve / Reopen | Markera som löst / Öppna igen |
| edit / save | Edit / Save | Redigera / Spara |
| delete / delete thread | Delete / Delete thread | Radera / Radera tråden |
| confirm | Delete this thread? | Radera tråden? |
| edited | (edited) | (redigerad) |
| former | Former member | Tidigare medlem |
| you | You | Du |
| replies badge label | {n} replies / 1 reply | {n} svar |
| show / show resolved | Show comments / Show resolved comments | Visa kommentarer / Visa lösta kommentarer |
| too long | {n} characters too long | {n} tecken för långt |

## 8. Losing access, offline and account deletion

### 8.1 Losing access

A device learns that this account can no longer read a shared board from
`board_access` → `gone`, from `P0002 board not found` on any call for it,
or from a channel join answered `denied` (each confirmed with
`board_access`). It then, at once:

1. closes the board if open, with "You no longer have access to this board
   — The owner removed you or stopped sharing it." (or, after a `kick` with
   `reason: "deleted"`, "This board was deleted by its owner"), linking to
   "All boards";
2. leaves the channel;
3. **drops the board from the device:** its `boards` row, its outbox
   entries, its thumbnail, and its entry in Shared with me; cached image
   files no board on the device still uses go at the next cache sweep. When
   access to a **shared folder** ends (`shared_with_me()` no longer lists
   its root, or its nodes stop coming back), every board and node of that
   tree is dropped the same way;
4. unless it has **set-aside edits** (§8.2): then the board is kept on the
   device, closed, as a Shared with me card marked "Not saved" whose only
   actions are **Save as copy** and **Discard**.

`board_access` → `paused` or a role of `viewer` instead makes the open
board read-only with the matching notice (§3.2, §1.1); `ok` again makes it
editable and re-sends what was set aside.

### 8.2 Offline edits on a shared board

Editors work offline as on their own boards; their patches wait in the
outbox and merge on reconnect (board-format §9). When the server refuses a
member's patch:

| Answer | Outbox | Board |
|---|---|---|
| `PT403 sharing_paused` | set aside, kept in the device's copy; re-sent when `board_access` says `ok` | paused notice, plus "Your latest changes are saved on this device only." with **Save as copy** |
| `PT403 board_view_only` | set aside, kept; re-sent if the role becomes editor again | viewer notice, plus the same line and **Save as copy** |
| `P0002 board not found` | set aside, kept | §8.1 with set-aside edits |

A member's **library change** inside a shared folder (create, rename,
move, delete) refused with `PT403 sharing_paused` is set aside like a
paused patch and re-sent on resume; one refused with `PT403 owner_only` is
taken back (§3.4); one refused because access is gone is dropped with the
tree.

**Save as copy** is "Duplicate to my boards" (§3.3) made from the device's
copy, set-aside edits included; afterwards the shared board's set-aside
entries are discarded (and, if access is gone, the board is dropped).
Signing out warns about set-aside edits on shared boards like any other
unsent change (rebuild-spec §17.7).

### 8.3 Shared items deleted

- **The owner** moving a shared board or folder (or one inside a shared
  folder) to Recently deleted is asked first: "{n} people can see this.
  They lose access while it is in Recently deleted." / "{n} personer kan se
  det här. De förlorar åtkomsten medan det ligger i Nyligen raderade."
  Members get `gone` for what was deleted (§8.1), and the owner's device
  sends `kick` `"*"` `"deleted"` on each affected open board. Restoring
  gives everyone access again.
- **An editor** deleting inside a shared folder sends the item to the
  owner's Recently deleted (§1.8) with the confirmation "“{name}” will be
  moved to {owner}'s Recently deleted. Only {owner} can restore it." /
  "”{name}” flyttas till {owner}s Nyligen raderade. Bara {owner} kan
  återställa det."
- Deleting for good (purge, Delete now, by the owner) cascades to
  `node_members`, `node_invites`, `node_link_access` and the board's
  patches, as everything else of the node.

### 8.4 Deleting an account

- **An owner:** the "Delete your account?" dialog (rebuild-spec §17.8)
  adds, when the account owns shared items: "These boards and folders are
  shared and will be deleted for everyone, with everything in them:" /
  "De här tavlorna och mapparna är delade och raderas för alla, med allt
  innehåll:" with each share root's title and its number of people (boards
  editors made in shared folders are the owner's and go too).
  Deleting removes them as today (the `auth.users` cascade); members then
  get `gone` (§8.1). Transferring ownership is deferred to v2.
- **A member:** their `node_members` rows and `profiles` row cascade (their pending invites as an inviter cannot exist: only owners invite); the
  `author_id` of their patches becomes null (§2.11). What they drew, typed
  and imported **stays in the boards they contributed to**, as part of the
  owner's board, and is no longer linked to any name (images are already
  in the owner's folder, §2.12). The device ids in those records (`op`, `p`)
  are random and not linked to the account after this. The privacy policy
  must say so (v1.4; to confirm with LAWYER).
- `processDeletion` (`web/src/server/account/delete.ts`) needs no change:
  it deletes the account's own folder and rows; memberships and profile go
  with the `auth.users` cascade.
- **Export:** "Export everything" (rebuild-spec §17.8) contains only the
  account's own boards; shared items are not in it. A member keeps a copy
  with "Duplicate to my boards".

## 9. Self-host

- **Realtime is required for live features** (pushed patches, presence,
  cursors, ghosts, follow mode). Without it, sharing still works: the join
  fails, and boards converge through the change check (§4.4) as today.
- `selfhost/docker-compose.yml` gets the `realtime` service back (the
  `supabase/realtime` image from the same upstream release as the other
  images, `container_name: realtime-dev.supabase-realtime`, which the tenant
  id is parsed from), with upstream's `_realtime` schema init, `init.sh`
  generating `SECRET_KEY_BASE` and a 16-character `REALTIME_DB_ENC_KEY`,
  Kong routes `/realtime/v1/` (WebSocket) and `/realtime/v1/api`, and
  `migrate.sh` waiting for Realtime to be healthy (it creates
  `realtime.messages`) and then calling `ensure_realtime_board_policies()`
  (§4.2), so the policies exist whichever started first. The tenant is
  set to private channels only. `test-db.sh` runs the
  `realtime.messages` policy tests. Details: the spike, §4.
- **Local development:** `supabase/config.toml` has `[realtime] enabled =
  false` today, so `supabase start` does not run Realtime yet. Enabling it
  (and private-only channels) is a phase 1 task.
- `init.sh` sets `app_config.sharing_enabled = true`; billing stays off, so
  everything is unlocked (§3.1).

## 10. Phases

Each phase: spec and vectors first, then web and iPad twins at parity
(`ios/PARITY-TWINS.md`), the user's approval for a Cloud migration, and
legal approval where noted.

| Phase | Sections | Scope | Gate |
|---|---|---|---|
| **0. Groundwork** | all | This document; cross-references in rebuild-spec §12, §16, §17, board-format §9, billing-contract; legal v1.4 draft; the Realtime spike (done: docs/COLLAB-REALTIME-SPIKE.md) | the user approves the spec; the legal draft goes to LAWYER; the Supabase organisation / spend-cap question (spike §1.6) is decided |
| **1. Sharing, permissions, pushed sync** | §1 (not §1.7), §2, §3, §4.1–4.5 (`patch`, `kick`, `rotate`), §4.7, §4.8, §5, §8, §9 | profiles, node members, email invites with Copy invite message, general access and link keys, folder sharing with `ancestors`, library and board RLS, Storage rewrite, the Shared with me page, the share dialog, viewer boards, Plus gating and pause, deletion screens, item-scoped undo, `patch` broadcast with catch-up and epoch rotation, Realtime in local and self-hosted stacks | legal v1.4 approved and published (terms, privacy, App Store label, ROPA); Cloud migration approved; `sharing_enabled` turned on |
| **1b. Invitation email** | §1.7 | the lead-owned `/api/boards/invite-email` route with SES; `no-content.test.ts` allowlist | mail moved to SES (no tracking); the lead session agrees the route |
| **2. Presence** | §4.3 `cursor`, §4.6, §6.1, §6.2 | avatars, cursors and Pencil tips, viewport outlines and overview, live-editor limit, text-box soft lock | — |
| **3. Live editing** | §4.3 `live`, §6.3 | ghost strokes with playback, offline polish, the spike's load test (spike §7) | Realtime cost measured and acceptable |
| **4. Teaching tools** | §7, board-format §6.5 | follow mode, bring everyone here, laser, ping, reactions (audience topic and its RLS), comment pins (item kind 5) | — |

## 11. Conformance vectors

New logic vectors (format: fixtures/logic/README.md; generators under
`tools/src/fixtures/logic/cases/`), run by `pnpm fixtures:logic:check` on
the web and `pnpm ios:test-engine` on the iPad.

**`fixtures/logic/history/`** (phase 1)

- `history.History` (extended): change-set recording through `push` and
  `amend`; undo and redo applying only the step's items to a live board
  that differs from the stored step; skipping foreign items; removing
  emptied steps on both sides of `k` with the index adjusted; the 200-step
  cap with folding. Inputs name this device's id and give, per operation,
  `push` / `amend` / `undo` / `redo` / `remote` (a won record, stamps
  included) / `foreign` (replace the replica's record without folding);
  expected: the live board, `k`, `n`, `canUndo`, `canRedo` after each.
- `history.itemScoped`: the eight worked examples of §5.5, exactly as
  written there, each also with "today's" result recorded as a comment so
  the change is visible.

**`fixtures/logic/merge/`** (phase 1, phase 3)

- `boardReplica.BoardReplica` (extended): two and three authors on one
  board (records from three device ids interleaved in every order converge
  to the same snapshot bytes); a member's undo writes; `applyTo` while a
  stroke is in progress.
- `realtime.patchMessage`: the decision table of §4.4 (`s` against
  `row.seq`, body present or not, decodable or not) → merge / ignore /
  catch up.
- `realtime.patchThrottle`: stored-patch times and seqs → the `patch`
  broadcasts sent (§4.3: at most one per 2 s, highest seq without body
  when several waited, the size limit).
- `realtime.liveBatches`: a timed point stream → the `live` messages
  (250 ms batches, relative `t`, 512-point split, no `live` for a stroke
  shorter than one batch, `end` values).
- `realtime.cursorThrottle`: timed pointer and camera samples, room size,
  role, visibility → the `cursor` messages sent (§4.3 rules).
- `realtime.tokenBucket`: send attempts → sent / merged / dropped (§4.3).
- `realtime.topic`: `board_topic` parsing (valid, upper-case uuid, missing
  or non-decimal epoch, extra parts) for the client-side builder and the
  SQL parser alike.

**`fixtures/logic/share/`** (new area; phase 1)

- `share.normaliseEmail`: addresses → normalised form (§1.3: NFC, trim,
  lower case; no dot or `+tag` rewriting), and malformed ones refused.
- `share.itemUrl`: building and parsing board and folder URLs with and
  without `#k=` (§1.2, §1.8), including a stray key on a board without
  general access and a malformed key.
- `share.effectiveRole`: a node tree, member rows (with sources) and a
  node → the role and `shareRoot` (§2.6), including extra access on a
  board inside a shared folder and a node in the Trash.
- `share.liveSet`: effective people of a board → the live set (§2.9).
- `share.shareRoots`: member rows on a tree → the Shared with me entries
  (nested shares collapse, §1.9).
- `share.generalAccessChange`: members (both sources) and a general-access
  change → the members after it and whether epochs rotate (§1.2, §2.10).
- `share.memberGuard`: a member's proposed library change → allowed or
  `owner_only` / `sharing_paused` (§2.7), the same table the SQL guard is
  tested against.
- `share.sharedPageSort`: entries with `shared_at`, `last_opened_at` → the
  order for Last opened and Date shared; and the marks New / Paused /
  Not saved.
- `share.duplicatePlan`: a shared folder subtree and the member's usage →
  copy or paywall (§3.3).

**`fixtures/logic/presence/`** (new area; phases 2–4)

- `presence.initials`: display names → initials (§2.1), including
  one-word names, combining marks, Å/Ä/Ö, emoji and extra white space.
- `presence.defaultColour`: user ids → `fnv1a32 mod 8`.
- `presence.liveEditors`: presence entries → who may edit (§6.1).
- `presence.softLock`: presence entries and a text box id → locked by whom,
  or free (§6.2).
- `presence.ghostSchedule`: batch arrival times and point times → draw
  times (§6.3), and ghost removal (merge, abandon, timeout).
- `presence.followCamera`: leader view and follower viewport → camera
  (§7.1), including the zoom clamps and a rect thinner than one unit.
- `presence.followState` (phase 4): follow events → `following` and the
  toast (§7.1, §7.2).
- `presence.followEase` (phase 4): camera, target, start time and sample
  times → the camera then (§7.1).
- `presence.pingHold` (phase 4): pointer samples of one Laser press → when
  the trail starts, or the ping (§7.3, §7.4).
- `presence.laserFade` (phase 4): laser batches with arrival times and
  sample times → each point's opacity (§7.3).
- `realtime.laserBatches` (phase 4, in `merge/`): a timed point stream →
  the `laser` messages (§7.3).
- `realtime.cursorThrottle` (phase 4 cases, in `merge/`): the leader's
  sends (§7.1, gate field `leading`).
- `share.audienceTopic`, `share.parseAudienceTopic` (phase 4, in `share/`):
  the audience topic (§7.5), the twin of the SQL `board_audience_topic`.
- `presence.leadingDevice` (phase 4): a person's entries and when their
  views arrived → the device to follow (§7.1).
- `share.tuningFrom` gains the phase-4 keys (§4.8).

**`fixtures/logic/comments/`** (new area; phase 4)

- `comments.threads`: comment records from several devices, merged in
  every order (concurrent replies, a reply racing the thread's deletion, a
  resolve racing a reply, an edit) → the threads (§7.6.3).
- `comments.canAct`: action, role and authorship → allowed (§7.6.4).
- `comments.validText`: text → the text stored, or null (§7.6.4).
- `comments.deleteThread`: a root and the records → the tombstones written
  (§7.6.1).

**Codec** (phase 4): `fixtures/codec/items.json`, `messages.json`,
`merge.json` and `malformed.json` gain kind-5 cases (board-format §6.5).

**Sessions** (`session/boardEngine.session.json`): undo after a remote
edit and after a remote delete (examples 1, 2, 5 driven through the real
engine); remote patches applied every 50 ms while a stroke is being drawn,
a selection is being dragged and a text box is being edited, with the
stroke, selection, editor and camera unchanged; a viewer board refusing
every tool.

**Behaviour checks:** a new browser suite `share.mjs` with XCUITest twins
(spec/parity.md, "Planned: shared boards").
**Database:** `supabase/tests/collaboration.test.sql` (§2.15).
**iPad transport:** `fixtures/realtime/*.json`, recorded Phoenix frames
for join, presence state and diff, broadcast and token refresh (§4.7).

## 12. Risks and limits of the design

- **Broadcast fields are not authenticated.** Realtime does not stamp the
  sender, so an editor's client could put another member's `userId` in a
  message or presence. Names and colours come from `node_people` (§4.6),
  `kick` and `rotate` are only triggers to ask the server (§4.3), and a
  broadcast `patch` is a hint that Postgres confirms (§4.4); impersonating a
  cursor within one board remains possible. A relay (§4.7) would stamp the
  sender.
- **A broadcast patch can differ from what was stored.** An editor's client
  could broadcast records it never stored. Receivers merge them as a hint;
  the editor could have stored them anyway, and the next compaction by
  another device reads the server's board. Accepted.
- **Cached channel permissions** last until rotation or token refresh. The
  epoch (§4.1) closes the gap for removals and downgrades; a shorter JWT
  expiry (for example 900 s) as a backstop is an app-wide decision for the
  lead (spike §2.3).
- **Live-editor limit and the live set** are enforced by clients only
  (§1.5, §2.9).
- **Folder sharing cost:** an access change on a large shared folder
  rotates every board beneath it and sends one `rotate` per board (§2.10);
  library RLS evaluates the `ancestors` test on every row a recipient
  reads (§2.2). Both are bounded by the size of one owner's tree.
- **No "less access" on an item inside a shared folder** (§1.8): someone
  who must not see one board has to have it moved out of the folder.
- **Link keys are stored readable** for the owner (§2.5), so a database
  leak exposes them; Reset link replaces a key.
- **Text boxes** edited at the same time can lose typing (§6.2).
- **A comment's author can be forged** (§7.6.2): `author` is written by the
  client and the server cannot check it, so any editor can post a comment
  that shows another member's name. Clients and support MUST NOT treat a
  comment's author as proof of who wrote it (for example in moderation or
  abuse reports); `board_patches.author_id` of the patch that stored it is
  the only server-side record, and only until compaction. The author token
  is per board and resolves only for people who can read the board, so a
  forged token reveals nothing new. A resolve and an edit of the root at
  the same moment keep only the later one (§7.6.1).
- **Followers trust the leader's view**; a malicious editor could make
  followers' cameras jump around (they stop by panning).
- **Cost and quota:** message counts drive cost (spike §5); the
  organisation-wide peak-connection quota and spend cap (spike §1.6) must
  be resolved before phase 1 ships. `realtime_tuning` (§4.8) can throttle
  or turn off streaming without a release.
- **Data residency:** Realtime is a global cluster; live messages are not
  stored, but their transit is not guaranteed to stay in the EU (spike §3).
  For LAWYER, privacy v1.4.

## 13. Reporting and blocking

App Store guideline 1.2 (user-generated content): shared boards show other
people's strokes, text, comment pins and display names, so both apps let a
person **report** objectionable content or people and **block** abusive
people, and the support page publishes a contact address (it does). Both
apps implement this section the same way; it is free and not gated by Plus.
Migration: `supabase/migrations/20261205090000_report_block.sql`.

### 13.1 Reporting

**Where.**

| Action | Where | Shown when |
|---|---|---|
| **Report board…** / **Rapportera tavlan…** | the board's More menu (⋯), a tile | the open board is shared with this account (role editor or viewer); never on the account's own boards |
| **Report comment…** / **Rapportera kommentaren…** | a comment's actions in the open thread (root and replies) | the board is shared (this account is a member, or owns a board with people on it) and the comment's author is not this account |
| **Report user…** / **Rapportera användaren…** | beside each person in the presence menu (§6.1) and in a board's People with access (§1.6), the owner's row included for members | every person other than this account; not pending invites or members who have not opened it yet (shown as "Invited"). A folder's People with access offers Block user only: a report needs a board |

**The sheet.** Title "Report board" / "Rapportera tavlan", "Report
comment" / "Rapportera kommentaren", or "Report {name}" / "Rapportera
{name}". A required choice of reason, in this order:

| Code | English | Swedish |
|---|---|---|
| `spam` | Spam | Skräppost |
| `harassment` | Harassment or hate | Trakasserier eller hat |
| `sexual` | Sexual content | Sexuellt innehåll |
| `violence` | Violence or threats | Våld eller hot |
| `illegal` | Illegal content | Olagligt innehåll |
| `other` | Something else | Något annat |

then **Details (optional)** / **Detaljer (frivilligt)**, a multi-line field
of at most **1000** characters (the field stops there; trimmed, and not
sent when empty), and **Send** /
**Skicka** (disabled until a reason is chosen) and **Cancel** / **Avbryt**.
Nothing is stored before Send.

**Sent.** The sheet shows "Thanks. We review reports within 24 hours and
may remove content or accounts." / "Tack. Vi går igenom anmälningar inom
24 timmar och kan ta bort innehåll eller konton." with **Done** / **Klar**
and, when the report names a person (Report user, or Report comment whose
author resolves to an account, §7.6.2) who is not blocked yet, **Also
block {name}** / **Blockera även {name}** (§13.2; it does not ask again).

**Refused.** Offline: "You're offline — Connect to the internet to send the
report." / "Du är offline — Anslut till internet för att skicka
anmälan." The sheet stays open with what was typed. `PT429
report_rate_limited`: "You've sent many reports today. Try again
tomorrow." / "Du har skickat många anmälningar i dag. Försök igen i
morgon." Anything else (a board the account can no longer read): "The
report couldn't be sent." / "Anmälan kunde inte skickas."

**What is stored** (`abuse_reports`, one row per Send): the reporter's
account id, the board id, the comment's item id (Report comment), the
reported account id (Report user; Report comment: the account the
comment's author token resolves to, if any), the reason code, the details,
the time, and `status = 'open'`. **No copy of the board or comment
content** is stored: the reviewer reads the board as it is (service role).
A comment's author is a client-written claim (§12): a report on a comment
names the account its author token resolves to, which is not proof of who
wrote it; reviewers check `board_patches.author_id`.

- Insert only, through row-level security: `reporter_id = auth.uid()` (the
  column defaults to it and clients cannot set it), `board_id` not null and
  `can_read_board(board_id)`, `reported_user_id` not the reporter. Clients
  may insert only `board_id`, `item_id`, `reported_user_id`, `reason` and
  `details`. Nobody but the service role reads, changes or deletes a
  report.
- **At most 20 reports per reporter in 24 hours** (a trigger raises `PT429
  report_rate_limited`).
- `reporter_id` and `reported_user_id` become null when that account is
  deleted; the report stays until it is pruned.
- **Kept 12 months**, then deleted by `prune_operational_data()` (daily).
- Reviewed by Altu within 24 hours (a support process, outside the apps);
  `status` is `open`, `reviewing`, `actioned` or `dismissed`.

### 13.2 Blocking

**Where.** **Block user** / **Blockera användaren** beside Report user
(presence menu, People with access), and **Also block {name}** after a
report. It asks first: "Block {name}?" / "Blockera {name}?" with "You
won't get their invitations, boards they own leave your Shared with me,
and they are removed from boards you own. They aren't told." / "Du får
inte deras inbjudningar, tavlor som de äger försvinner från Delat med mig
och de tas bort från tavlor som du äger. De meddelas inte." and **Block** /
**Blockera**, **Cancel** / **Avbryt**. Done: the toast "{name} is blocked"
/ "{name} är blockerad". Refused or offline: "Couldn't block. Check your
connection and try again." / "Det gick inte att blockera. Kontrollera
anslutningen och försök igen."

**Effects** (`block_user(p_user)`, one transaction):

1. A `user_blocks` row (blocker = the caller).
2. The caller **leaves** every node the blocked person owns (their member
   rows there are deleted; the boards' epochs rotate, §2.10). Those boards
   and folders disappear from Shared with me and are dropped from the
   device (§8.1); one of them that is open closes with "You no longer have
   access to this board".
3. The blocked person is **removed** from every node the caller owns (as
   `remove_member`, epochs rotated), and the caller's pending invites to
   the blocked person's address are cancelled.
4. From then on, while the block lasts:
   - **invites from the blocked person are not accepted:** `redeem_invites()`
     skips invites on nodes the blocked person owns (they stay pending and
     expire); `invite_to_node` by the blocked person to the blocker's
     address leaves a pending invite instead of a member row. The answer is
     the same as for any address (§1.3), so the blocked person cannot tell.
   - **links do not admit** between them: `open_node_link` answers `P0002
     not found` when the caller blocked the node's owner or the owner
     blocked the caller.
   - `shared_with_me()` leaves out nodes owned by someone the caller
     blocked.
5. The blocked person is not told. They see the caller leave their boards
   (as after Leave) or lose access to the caller's (as after Remove).

Blocking does **not** hide the blocked person on a board a third person
owns where both are members (their strokes, comments and presence stay
visible there); the blocker can leave that board, or report it.

**Settings → Blocked users** / **Blockerade användare** (both apps, under
Account, while sharing is on): each blocked person's initials avatar and
display name ("Former member" / "Tidigare medlem" without a profile) with
**Unblock** / **Avblockera**; empty: "You haven't blocked anyone." / "Du
har inte blockerat någon." If the list cannot be read or Unblock fails:
"Couldn't update the list. Check your connection and try again." / "Det
gick inte att uppdatera listan. Kontrollera anslutningen och försök igen."
Unblocking deletes the row and nothing else: nobody is added back to any
board.

### 13.3 Database contract

```
abuse_reports  id               uuid primary key default gen_random_uuid()
               reporter_id      uuid null default auth.uid() references auth.users on delete set null
               board_id         uuid null            -- no foreign key: the report outlives the board
               item_id          text null            -- 1–64 characters
               reported_user_id uuid null references auth.users on delete set null
               reason           text not null check (reason in ('spam','harassment','sexual','violence','illegal','other'))
               details          text null            -- at most 1000 characters
               created_at       timestamptz not null default now()
               status           text not null default 'open'
                                check (status in ('open','reviewing','actioned','dismissed'))
               -- authenticated: insert (board_id, item_id, reported_user_id, reason, details) only,
               --   with check reporter_id = auth.uid() and can_read_board(board_id)
               --   and reported_user_id is distinct from auth.uid(). No select, update or delete.
               -- trigger abuse_reports_rate_limit: a 21st in 24 h → PT429 report_rate_limited
               -- service_role: all.

user_blocks    blocker_id uuid not null references auth.users on delete cascade
               blocked_id uuid not null references auth.users on delete cascade
               created_at timestamptz not null default now()
               primary key (blocker_id, blocked_id), check (blocker_id <> blocked_id)
               -- authenticated: select and delete own rows (blocker_id = auth.uid());
               --   rows are added by block_user only. service_role: all.
```

| Function | Does | Refuses |
|---|---|---|
| `block_user(p_user uuid) returns void` | §13.2 effects 1–3; idempotent. | `28000`, `22004`; `22023` the caller themself; `P0002` no such account |
| `unblock_user(p_user uuid) returns void` | Deletes the caller's row (idempotent). | `28000`, `22004` |
| `blocked_users() returns table (user_id uuid, display_name text, colour smallint, blocked_at timestamptz)` | The caller's blocks, newest first, with the blocked person's profile (null without one). | `28000` |

`redeem_invites`, `invite_to_node`, `open_node_link` and `shared_with_me`
are redefined with the rules of §13.2 step 4; nothing else about them
changes. **Owners can already remove members** (§1.6, `remove_member`);
nothing new is needed for that.

**Tests:** `supabase/tests/report_block.test.sql`; browser suite
`web/e2e/safety.mjs` with XCUITest twins (`SafetyUITests`).

## Implementation notes (phase 1)

Behaviour the sections above leave open, as the web client does it; the
iPad should match.

- **Duplicate / Save as copy stamps.** Copied items get fresh ids (the
  item's own `id` inside the record too) and stamps `c = oc = 1…n` in paint
  order (`byCreation`), `p = op =` this device; the background comes from
  the new board's creation at clock 1. Records of an unknown kind are left
  out of a copy. The copy order is `share.duplicatePlan`: the root, then
  depth first, a folder's folders before its boards, each by `sort_order`
  then id. From the board's notice the app opens the copy; from Shared with
  me it stays on the page and confirms with a short note.
- **Losing one board inside a share.** `board_access` answering `gone` for a
  board whose share root is still listed drops that board (its copy, its
  outbox entries, its row); the share root stays until `shared_with_me`
  says otherwise. A board dropped while open is not written back when the
  page closes.
- **`live_enabled: false`** (`realtime_tuning`) keeps every client off the
  channel: `board_access` is still asked; changes come by polling only.
  (Phase 3 added `live_strokes` for turning off only the `live` stream,
  §4.8.)
- **Presence in phase 1** is tracked (minimal entry, §4.6) only so others
  can be counted for `LIVE_UPLOAD_MS`; nothing of it is shown. Clients do
  not send `kick` in phase 1.
- **A member's Share button** opens the people list read-only (names and
  roles, no addresses, no link key, no controls).
- **Folder links** reuse the board pages' texts ("You need access", paused,
  full); an opened folder link lands on the folder in Shared with me.
- **Sign-in with a link.** The key is kept for the sign-in round trip
  (web: session storage, one hour) and removed from the address bar; the
  sign-in page shows "Sign in to open the board shared with you" for any
  item link.
- **Shared with me sort** is remembered per device and account, and is
  cleared at sign-out.
- **"Copy invite message"** uses the address just invited (or typed); each
  pending invite row has its own.

iPad (phase 1), where it differs or adds:

- **Presence is not tracked yet** on the iPad: it joins the channel without
  a presence entry, so it is not counted by others for `LIVE_UPLOAD_MS` and
  it saves on its normal debounce while others are present. It receives
  presence like any client.
- **The Phoenix join** sends `config: {broadcast: {self: false, ack: false},
  presence: {key}, private: true, postgres_changes: []}` and the user's
  access token; checked against the local stack's Realtime
  (ios/CanvasEngine/Tests/CanvasStoreTests/RealtimeLocalTests.swift).
- **The Share button** sits in the board toolbar before the account button,
  as on the web; the library's card menu has **Share…** for the owner.
- **The people mark** on the owner's cards uses the system's people symbol
  until the icon set has `users`.

## Implementation notes (phase 2)

Behaviour §4.3, §4.6, §6.1 and §6.2 leave open, as the web client does it;
the iPad should match. Vectors: `fixtures/logic/presence/`,
`fixtures/logic/merge/realtime.cursorThrottle.json`, and the phase-1 gaps
`share.liveSet`, `share.memberGuard`, `share.generalAccessChange`.

- **`cursor` carries the sender's presence key.** Realtime does not say who
  sent a broadcast, so the payload has one more field, `"key":
  "<userId>:<deviceId>"`: `{ "v": 1, "key": "…", "x", "y", "tip", "view" }`.
  A receiver ignores a cursor whose key is not a presence entry on the
  channel (or whose user `node_people` does not list). Like every broadcast
  field it is not authenticated (§12).
- **When a cursor is sent** (`CursorSender`, vector `realtime.cursorThrottle`):
  a pointer sample or a camera change is considered at once when the last
  message is at least `1000 / CURSOR_HZ` ms old, else at that mark (one
  timer; the latest state goes). It is sent when the pointer moved at least
  `CURSOR_MIN_MOVE_PX` screen px from the last sent position, left or came
  back to the board, or the view rectangle changed (compared rounded to
  1/1000). A pointer still for `CURSOR_IDLE_MS` sends nothing more unless the
  camera changes; nothing at all is sent before the pointer has been over
  the board once. While drawing, phase 2 still sends `cursor` (there is no
  `live` yet). The gate counts `room` = other entries + 1. Cursors go
  through the transport's token bucket and are dropped when it is empty.
- **The presence throttle** (`PresenceThrottle`, vector
  `presence.trackThrottle`): the entry sent with the join counts as the
  first track; a change within `PRESENCE_MIN_MS` of the last track waits for
  the mark, and nothing is tracked if the entry is back to the last tracked
  one by then. `since` is set once per join and kept on every track; after a
  rotation or rejoin the device's current tool and editing box go with the
  new join.
- **Trust.** Until `node_people` has been read, names, colours and roles come
  from presence. After that: names, colours **and roles** come from
  `node_people`; entries of users it does not list are left out of
  everything (avatars, cursors, outlines, the live-editor count and the soft
  lock). An unknown user in presence makes the device read `node_people`
  again, at most every 5 s (the owner's list shows a member only once they
  have opened the board).
- **Live editors** (vector `presence.liveEditors`): the owner is whoever
  `node_people` (or, before it, presence) says is the owner; a person's
  `since` is their earliest entry's, ties by that entry's key. The owner
  counts toward `share_max_live_editors`. Presence has no access `state`, so
  a paused editor is counted like any editor (paused boards are read-only
  for every editor anyway). The client reads `share_max_live_editors` from
  `app_config` at each sharing refresh. A device past the limit is
  read-only with the notice and the chip "Watching" / "Tittar"; with
  n = 1 the notice says "1 person is editing this board. …". Swedish
  notice: "{n} personer redigerar den här tavlan. Du kan titta, och du kan
  redigera när någon lämnar."
- **Soft lock** (vector `presence.softLock`): with several holders, the one
  shown is the earliest `since`, ties by key. The toast is the board notice
  card (8 s). A double-click or tap on a locked box changes nothing (no
  speck removal, no tool switch). **The race:** the open editor keeps its
  own text over a remote record that won only while this person has typed
  in that box within the last `IDLE_COMMIT_MS` (1 s); it then writes it again
  on the next turn (within `LIVE_GROUP_SEND_MS`). A person who stopped typing
  for longer takes the remote text, so two typists cannot overwrite each
  other forever. Only the text is kept; a remote move, size or colour of the
  box stays.
- **Avatar stack** (vector `presence.avatarStack`): five circles, then "+n"
  for the rest (six people: five and "+1"). The menu lists everyone on the
  channel (not only the five) with name, role ("Owner" / "Can edit" /
  "Can view"), **Go to** (disabled until that person has sent a `view`),
  then **Where is everyone** and **People with access** (the share dialog;
  read-only for members). **Follow** is not shown before phase 4.
- **Go to** centres this view on the centre of their newest `view`, keeping
  this zoom. A person's `view` is the newest from any of their devices.
- **Viewport outlines** (vector `presence.outlineShown`): "partly visible"
  means overlapping with positive area; drawn for anyone who sent a `view`
  (only editors and the owner can). The outline stays while that person
  is in presence, after their arrow is hidden.
- **Overview** (vector `presence.overviewCamera`): `fitRect` of the union of
  the content bounds and every view (this device's own as a dashed
  outline) into 160 × 120 px with a 6 % margin; a tap centres this view on
  that board point, keeping the zoom. It stays open until closed.
- **Cursor drawing:** an arrow with the name pill; the position moves
  linearly from where it was drawn to the new one over `1000 / CURSOR_HZ`
  ms. The Pencil tip is drawn at its own (not interpolated) position.
- **`kick`** is sent by the owner's device after `remove_member` or
  `set_member_role` from the share dialog, only when the open board is that
  item or inside it and the channel is joined (`reason` `"removed"` /
  `"role"`). The `"deleted"` kick before deleting for good is not sent on
  the web: a canvas in the Trash cannot be open, so its channel is never
  joined then; the rotation and `P0002` cover it.
- **Name others see** (Settings → Account, only while sharing is on): the
  current name with its avatar and **Change**, which opens the profile
  dialog of §1.4. Note under it: "Shown to people you share boards with,
  and to the people who share with you." / "Visas för dem du delar tavlor
  med och för dem som delar med dig."
- **Colours** still come from the ink palette fallback (§2.1); the
  `collab.colours` token has not been added.
- **Vector placement:** `presence.initials` and `presence.defaultColour` of
  §11 are the phase-1 `share.initials` and `share.defaultColour` (not
  duplicated); `realtime.cursorThrottle` is in `merge/` as §11 says.

### iPad (phase 2)

The iPad follows every note above (the `cursor` key, roles from
`node_people`, the throttles, the soft-lock race, `kick`, Name others see
only while sharing is on). What only the iPad needed:

- **Pencil tip.** With Pencil hover (M2 iPads and later) the tip is the hover
  location (`hover: true`, drawn as a ring); while the Pencil touches it is
  the touch (`hover: false`, a dot); when the Pencil lifts out of hover
  range the last position is sent without a tip. Without hover, the tip is
  the last touch. A finger or trackpad pointer sends `x`/`y` only; the
  pointer leaving the board (hover ended, no touch) sends `x: null`.
- **Where the people sit.** The avatar stack is in the board toolbar before
  the Share button, on every shared board (the owner's too). The menu and
  the overview are toolbar panels; the overview sits under the toolbar at
  the right. Cursors, tips, outlines and the "{name} is typing…" frames are
  one non-interactive layer over the canvas, under the text editor.
- **Past the limit** the board is read-only through the same check as a
  paused or viewer board (`isReadOnlyBoard`), with the notice in the shared
  banner and the chip "Watching" / "Tittar".
- **Leave board** ("Leave board" / "Lämna tavlan") is in the board's account
  panel only when the open board is itself a share root (a board inside a
  shared folder is left by leaving the folder, from Shared with me). It
  asks first, then goes to Shared with me.
- **`kick`** is sent from the share dialog after a role change or removal,
  on the open board's channel when the open board is the item or inside it
  (the library parent chain); not for deleting, as on the web.
- **Multi-select and drag and drop inside a shared folder** (§1.9) are not
  built on the iPad yet, as on the web's Shared with me page.

## Implementation notes (phase 3)

Behaviour §4.3 `live`, §6.3 and §8.2 leave open, as the web client does it;
the iPad should match. Vectors: `fixtures/logic/merge/realtime.liveBatches.json`,
`realtime.tokenBucket.json`, `fixtures/logic/presence/presence.ghostSchedule.json`;
`realtime.cursorThrottle` gained a `drawing` gate case and `share.tuningFrom`
the new keys. Code: `web/src/app/_lib/sync/live.ts` (pure),
`store/livePresence.ts`, `store/liveBoard.ts`.

- **Two switches.** `live_enabled: false` still keeps every client off the
  channel (phase-1 note). The new key **`live_strokes`** (default `true`)
  turns only the `live` stream off: no `live` is sent, an arriving one is
  ignored, the channel, presence, cursors and patches stay, and strokes
  appear on the patch (P3). The other new keys: `LIVE_BATCH_MS`,
  `LIVE_PLAYBACK_DELAY_MS`, `LIVE_MAX_POINTS`, `GHOST_TIMEOUT_MS` (§4.8).
- **`live` carries the sender's presence key** like `cursor`: `"key":
  "<userId>:<deviceId>"`. A receiver ignores a batch whose key is not a
  presence entry it trusts (the phase-2 `node_people` rule). `style` is in
  every batch (a ghost may start from a later batch); `t0` only in batch 0.
  `style.fill` is `null` for a stroke without fill.
- **When batches go** (`LiveSender`): on a grid every `LIVE_BATCH_MS` from
  the stroke's first point (the first `LIVE_BATCH_MS` after it); a batch is
  due only when something changed since the last one sent; after a quiet
  spell the next batch is the next grid point. A point's `t` is the time
  (ms since `t0`, rounded) this device first saw it, so the samples of one
  pointer event share one `t`. A snap or hold-to-line turns the stream into
  `shape` batches (unsent freehand points are dropped); a shape tool streams
  `shape` only, nothing while it has no size. When the bucket has no token
  at a batch, its points wait for the next grid point. The end batch has
  `points: []` and `shape: null`, carries the last tip, and waits for a
  token (like `kick`); it goes only if a batch went and the gate is open.
  A tap that stores nothing, a second finger and a palm send `"abandon"`;
  pointercancel still commits the stroke (rebuild-spec §3), so it sends
  `"commit"`.
- **The `live` gate:** owner or editor with access `ok`, the page visible,
  at least one other presence entry, the channel joined, and `live_strokes`
  on. `CURSOR_ROOM_MAX` does not apply (a lecture's drawer streams). If the
  gate closes mid-stroke nothing more is sent; if it opens again before the
  stroke ends, the points not yet sent go at the next grid point.
- **The cursor rides in `live`:** while a stroke is streamed (gate open), no
  `cursor` is sent (`CursorGate.drawing`); the next pointer move after the
  stroke sends one as usual. With `live_strokes` off, cursors keep going
  while drawing (phase-2 behaviour). A receiver moves the sender's arrow to
  each batch's `tip`, interpolated over `LIVE_BATCH_MS` (no Pencil dot); an
  arrow that has only come from `live` has no view (no outline, not used by
  Go to) until a `cursor` arrives.
- **One token bucket per device** (`DeviceSends`): `cursor` is dropped when
  it is empty, a `live` batch is refused (its points wait), `kick` and the
  `live` end batch wait in order, and `PatchBroadcaster` takes from the same
  bucket. `BoardChannel.send` is now raw; the bucket sits in front of it.
- **Ghost playback** (`GhostStrokes`): `a0` is the local arrival time of
  batch 0; for a ghost started from batch n > 0, `a0 = arrival − t` of its
  first point (that point plays at arrival + the lag). A `shape` replaces
  the drawing at its batch's arrival + `LIVE_PLAYBACK_DELAY_MS −
  LIVE_BATCH_MS`. A batch whose `n` is not above the last one of that ghost
  is ignored; a batch for a known id from another key is ignored; `end:
  "commit"` only refreshes the timeout. Nothing is drawn before the first
  point is due. Ghosts are drawn oldest first, beneath this device's own
  stroke, in the engine's live layer (one canvas; a frame repaints only
  when what a ghost shows changed). A ghost of someone who left presence
  stays until its timeout (their patch may still be on its way).
- **Ghost removal on merge:** the board store reports the ids of every
  record it merged into the open board (won or not: a pushed patch, a
  catch-up, a compaction) before handing the won ones to the engine, in the
  same task, so the committed stroke and the ghost's removal land in the
  same frame. The channel dropping (any state but joined) clears all ghosts.
- **Typing** is not streamed in phase 3 (§4.3): a text box's change group
  is committed every `LIVE_GROUP_SEND_MS` and reaches others with the next
  patch broadcast, as before.
- **Offline polish (§8.2, §4.7, §6.1):** a library change in a shared folder
  refused with `PT403 sharing_paused` is now sent again when the share is
  active (`retrySetAside` also covers `node-insert` by its parent and
  `node-update` by its node); coming to the front or going online wakes a
  channel waiting in its reconnect back-off at once (`transport.wake`); the
  live-editor limit applies only while the channel is joined (a device that
  dropped off is not held read-only by a stale room).
- **No new strings** in phase 3.

### iPad (phase 3)

Code: `ios/CanvasEngine/Sources/CanvasStore/LiveStrokeLogic.swift`
(`LiveBatcher`, the twin of `LiveSender`), `GhostLogic.swift`
(`GhostStrokes`), `Realtime.swift` (`BroadcastBucket`, the twin of
`DeviceSends`), `Live.swift`; the layer is `ios/Canvas/Board/GhostInk.swift`.

- **The bucket sits in the transport.** `PhoenixChannel.send` takes every
  broadcast through one `BroadcastBucket` per device and returns whether it
  went: `cursor` and a non-end `live` take a token now or are refused (a
  refused batch keeps its points); `patch`, `kick` and a `live` end batch
  wait in order. A `patch` therefore waits for its token in the queue, not
  in a PatchBroadcaster-style timer; the `realtime.tokenBucket` vector's
  harness models the web's broadcaster and both pass.
- **The engine reports how a stroke ended:** `SyncPort.endLive(committed)`
  after the engine's commit (stored or not) and on a drop (a cancelled
  touch, a second finger, a palm), so the end batch says `commit` only when
  the stroke was stored, and `abandon` otherwise.
- **Shape tools** start their stream at the first stroke with a size (the
  engine's first non-nil stroke for the drag); a hold-to-line turns the
  stream into `shape` batches as on the web.
- **`tip`** is the last pointer position over the board (the cursor's), and
  failing that the stroke's last point.
- **Merge hook:** `BoardStore.onMerged(boardId, ids)` gives the ids of every
  record merged into the open board (catch-up and pushed patches, won or
  not) before the won ones reach the engine; `LiveSync` drops those ghosts.
- **The layer:** a second `LiveInkView` just beneath the own live stroke,
  never the board bitmap. A display link runs only while a ghost still has
  points to play (or a handoff is pending); each frame repaints only the
  rectangles the newly due segments cover; at most `GHOST_DRAW_MAX` = 8
  ghosts are drawn (the newest). A merged ghost stays in the layer until the
  board bitmap that contains its stroke is on screen (the own stroke's
  handoff), so it never blinks out. A ghost first seen after its stroke is
  already on the board (a late batch) is not drawn.
- **Departures:** a ghost of someone who left presence stays until its
  timeout, as on the web; a batch from a key that is not a trusted presence
  entry starts no ghost.
- **The test bridge's dump** lists `ghosts: [{id, points, drawn}]` for UI tests.
