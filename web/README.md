# Altu Draw — web app

> Part of the Altu Draw monorepo. Install with `pnpm install` at the repository
> root; see [../docs/DEVELOPMENT.md](../docs/DEVELOPMENT.md).

An infinite whiteboard for the iPad with Apple Pencil (mouse, trackpad and
finger touch work too). You sign in with a code sent to your email; the library of folders and
canvases is saved to your account on Supabase and opens on every device you
sign in on. Each device keeps a copy, so it also works offline. Drawing, shapes with hold-to-snap, a highlighter, fill,
text boxes with LaTeX, images and PDFs, stickers, copy/paste and undo are all
in the browser on an HTML canvas.

The behaviour is specified in [../spec/rebuild-spec.md](../spec/rebuild-spec.md);
[../spec/conformance.md](../spec/conformance.md) maps every section to the code and
to how it is checked.

Stack: Next.js (App Router), React, TypeScript, canvas 2D, lucide-react,
KaTeX, pdf.js, Hanken Grotesk.

## Run it

The app needs a Supabase project. For development that is the local stack
(Docker): start it at the repository root and copy its address and
publishable key into `web/.env.local` (the names are in
[.env.example](.env.example)).

```sh
pnpm db:start                              # at the repository root
pnpm exec supabase status -o env           # API_URL and ANON_KEY (or PUBLISHABLE_KEY)
cp web/.env.example web/.env.local         # then fill in the two values

pnpm dev            # http://localhost:3000
pnpm check-types    # TypeScript
pnpm build          # production build (standalone output)
pnpm start          # serve the production build
```

Sign-in codes sent by the local stack arrive in Mailpit,
`http://127.0.0.1:44324`.

`NEXT_PUBLIC_SOURCE_URL` is where the "Source code" link points (sign-in page
and account menu). If you run a changed copy for other people, the AGPL asks
you to point it at your source.

Pick a port with `pnpm dev -p 3010`.

## Test on an iPad over the local network

1. Put the Mac and the iPad on the same Wi-Fi.
2. Start the dev server bound to every interface:

   ```sh
   pnpm dev -H 0.0.0.0 -p 3010
   ```

   Next prints a `Network:` address, e.g. `http://192.168.1.20:3010`. You can
   also find the Mac's address with `ipconfig getifaddr en0`.
3. On the iPad, open that address in Safari. Private network ranges
   (`10.*`, `172.*`, `192.168.*`) and `*.local` are allowed as dev origins in
   `next.config.ts`; add yours there if it is something else, otherwise the
   page loads but never comes alive.
4. The iPad must reach Supabase too: set `NEXT_PUBLIC_SUPABASE_URL` to the
   Mac's network address (`http://192.168.1.20:44321`), not `127.0.0.1`, and
   restart the dev server. Sign in with the same email on both; the code is
   in Mailpit on the Mac.

Things only a real iPad can check: Pencil pressure on the glass with a
resting palm, Pencil double-tap, Pencil-only auto-arming, the palm guard on
the toolbar, two-finger pinch, the safe areas, and that no text selection or
"Copy" callout ever appears. See the acceptance checklist in §21 of the spec.

## Browser checks (e2e)

The `e2e/` folder holds Playwright scripts that drive headless Chrome against
a running dev server on port 3010 and the local Supabase stack. Each signs in
as a fresh account (`e2e/lib.mjs` makes it through the admin API and the
emailed code; the service key is read from `supabase status` at test time and
is never part of the app). Each prints `PASS`/`FAIL` per check and a
total, and exits non-zero on a failure.

```sh
pnpm dev -p 3010                     # in one terminal
cd e2e                               # playwright-core comes with the root `pnpm install`
node run.mjs                         # drawing, shapes, Pencil-only, pinch, clear, reload
node run2.mjs                        # preview, wheel, hints, palm guard, tabs
node dbl.mjs                         # double-click / Pencil double-tap
node stage2.mjs                      # fill, select, clipboard, text, LaTeX, stickers, import
node stage2b.mjs                     # text/image resize, PDF page limit
node stage3.mjs                      # toolbar, menus, tokens, notices, keyboard, leaving
node account.mjs                     # two devices on one account: sign-in, saving, offline, conflicts, pictures
node shots.mjs [outDir]              # screenshots into docs/screenshots/
node server.mjs                      # a second dev server on :3011 with the local stack's server keys, for:
CANVAS_BASE=http://localhost:3011 node plan.mjs    # plans, paywall, Settings, export, Trash, purge, sign-out, delete account
CANVAS_BASE=http://localhost:3012 node hosted.mjs  # landing and legal links (server: ALTU_HOSTED=1 node server.mjs 3012)
```

They use the installed Google Chrome
(`/Applications/Google Chrome.app`); change `executablePath` in the scripts
for another browser.

## Addresses

- `/app` — the library (sign-in first). `/app?folder=<id>` a folder,
  `/app?trash=1` Recently deleted. `/c/<id>` a canvas.
- `/` — redirects to `/app`. With `ALTU_HOSTED=1` (Altu's own service) it is
  the landing page, and `/terms`, `/privacy`, `/cookies`, `/support` are
  linked from sign-in, the paywall and Settings.
- `/api/**` — the web server's own routes: Stripe checkout, portal, webhook
  and withdrawal, Apple notifications and sync, account deletion, the daily
  purge, renewal reminders. Each answers 404 until its keys are set
  ([../docs/BILLING.md](../docs/BILLING.md), `.env.example`).

**Notes, pictures and exports never pass through the web server.** The
browser talks to Supabase directly; the routes above handle identifiers only
(user ids, subscription ids, storage object names). `src/server/no-content.test.ts`
fails the build's tests if a route outside that list appears or one of them
reads board content.

## What is kept on the device

Signed in, the browser holds:

| Where | Name | What |
|---|---|---|
| IndexedDB | `altu-draw:<user id>` | the account's library, boards, stickers, cached picture bytes, unsent changes, the billing state, and this browser's device ids for the account (`meta` → `devices`) |
| localStorage | `altu-draw-auth` | the Supabase session |
| localStorage | `altu-draw.user` | which account's database to open while offline |
| localStorage | `altu-canvas-clipboard` | what was last copied on a board |
| localStorage | `canvas.pencilOnly` | the Pencil-only setting |
| localStorage | `canvas.importLayout` | the page layout for imports, once chosen |
| localStorage | `canvas.lastBackground` | the last board background chosen, for new boards |
| localStorage | `altu-draw.lang` | the language, when set |
| localStorage | `altu-draw.legacy-imported` | that boards from before accounts were taken in |

No cookies, no analytics. **Signing out (or deleting the account) removes
all of it** — every `altu-draw:*` database, Cache Storage, sessionStorage and
every localStorage key — except five settings that say nothing about the
account or the device: `canvas.pencilOnly`, `canvas.importLayout`,
`canvas.lastBackground`, `altu-draw.lang` and `altu-draw.legacy-imported`. The page then loads afresh, so nothing stays in
memory either. Device ids (the 8-byte ids that stamp changes) live in the
account's database and are made anew at each sign-in.

## Export

Settings → Export builds one zip **in the browser** (`_lib/export`), on every
plan: `README.txt`, `library.json` (the tree, and each canvas's file paths),
`boards/<folders>/<name>.acb` (the board format, `spec/board-format.md`: one
uncompressed snapshot message) and `.json`, `recently-deleted/…` for what is
in the Trash, `stickers.json` + `stickers/*.acb`, and `files/<sha256>.<jpg|png>`.

## Deploy

- **Self-hosting:** the image is [`Dockerfile`](Dockerfile), built from the
  repository root (`docker build -f web/Dockerfile -t altu-draw-web .`, or
  `docker compose build web` in `selfhost/`). The whole kit and its guide are
  in [../selfhost/README.md](../selfhost/README.md).
- **Altu's hosted service** deploys to Vercel ([`vercel.json`](vercel.json));
  it does not use the image.

## Notes

- `next.config.ts` sets `agentRules: false`, so `next dev` does not write an
  `AGENTS.md` into the project, and `devIndicators: false`, so the Next.js
  badge doesn't cover the notice cards in development.
