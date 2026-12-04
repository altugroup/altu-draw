# Development

How to run and check everything on a Mac. Commands are run at the repository
root unless a `cd` is shown.

## Tools

| Tool | Version used | Install |
|---|---|---|
| Node | 24 | nvm or nodejs.org |
| pnpm | 11.22 | `corepack enable` |
| Docker | 29 | Docker Desktop or OrbStack, running |
| Xcode | 26.6 with an iPad simulator | App Store |
| XcodeGen | 2.49 | `brew install xcodegen` |
| Google Chrome | any recent | for the browser checks |

The Supabase CLI is a dev dependency (`pnpm exec supabase …`); nothing to
install.

```sh
pnpm install
```

One pnpm workspace: `web`, `web/e2e` and `tools`.

## Codegen (tokens and icons)

```sh
pnpm codegen          # spec/tokens.json + spec/icons → web CSS/TS, Swift, asset catalog
pnpm codegen:check    # exit 1 if generated output is stale or a web stylesheet types a token colour by hand
```

Generated files are committed. What goes where: [spec/README.md](../spec/README.md).

## Local Supabase

```sh
pnpm db:start         # first run pulls images; applies supabase/migrations
pnpm db:status        # addresses and keys (`pnpm exec supabase status -o env` for KEY="value" lines)
pnpm db:reset         # wipe and re-apply all migrations from scratch
pnpm db:test          # pgTAP: supabase/tests/*.test.sql
pnpm db:smoke         # the access rules through the HTTP API
pnpm db:stop
```

API: `http://127.0.0.1:44321` · Postgres: `127.0.0.1:44322` · Studio:
`http://127.0.0.1:44323` · Mailpit: `http://127.0.0.1:44324`. Schema and
function reference: [supabase/README.md](../supabase/README.md).

Add a migration with `pnpm exec supabase migration new <name>`, then
`pnpm db:reset && pnpm db:test`.

## Web app

```sh
pnpm db:start                         # the app needs the local Supabase stack
cp web/.env.example web/.env.local    # once; fill in from `pnpm exec supabase status -o env`
pnpm web:dev                          # http://localhost:3000
pnpm --filter altu-canvas dev -p 3010 # another port
pnpm check-types                      # TypeScript, web and tools
pnpm web:build                        # production build
```

`web/.env.local` holds `NEXT_PUBLIC_SUPABASE_URL` (the API address above),
`NEXT_PUBLIC_SUPABASE_ANON_KEY` (the publishable/anon key — never the service
key) and optionally `NEXT_PUBLIC_SOURCE_URL`. Sign in with any email; the
6-digit code arrives in Mailpit (`http://127.0.0.1:44324`). The email text is
`supabase/templates/code.html`.

Development-only pages and hooks, absent from a production build:
`/dev/golden` (golden renders), `/dev/codec` (codec timing in the browser),
`window.__altu` (the store, read by the browser checks) and
`window.__altuCodec` (the board codec, for reading an export back).

**Math recognition** ("Convert to math", spec §9.7) needs its model in
`web/public/math` (≈ 135 MB, not committed): `pnpm math:model` downloads the
pinned pix2text-mfr 1.5 files from Hugging Face, checks their SHA-256 and
copies ONNX Runtime Web next to them; `pnpm math:model:check` exits 1 if
anything is missing. Without it the pill shows the load-failure notice. The
model test in `web/src/app/_lib/board/math/math.test.ts` is skipped when the
model is absent; `node web/e2e/math.mjs` checks the whole flow in Chrome.
On iPad the runtime is copied in by `node ios/math-sync.mjs` (part of
`pnpm ios:generate`); a Debug build bundles `web/public/math` when it is
there, so the simulator converts without a web server, while a Release build
downloads the model from WEB_URL. `MathTests` (including the real model in
WKWebView, skipped without it) run with `swift test`, and
`CanvasUITests/MathTwinTests` is the twin of `web/e2e/math.mjs`.

"Autocomplete" (spec §9.7) needs no download: the computer algebra
(`web/src/app/_lib/board/math/cas.ts`, with `@cortex-js/compute-engine`) is
part of the web build and loaded the first time it is used. The iPad runs the
same code: `node ios/cas-sync.mjs` (part of `pnpm ios:generate`,
`ios:test-engine` and `ios:test-app`) bundles it with esbuild into
`ios/CanvasEngine/Sources/CanvasCas/Resources/cas/cas.js` (not committed;
`--check` exits 1 when it is stale). `fixtures/math/autocomplete.json`
(`pnpm fixtures` rewrites it) holds what the web offers for a set of
formulas, and the iPad's `AutocompleteTests` check the bundled copy against
it in JavaScriptCore. `node web/e2e/autocomplete.mjs` checks the flow in
Chrome; `CanvasUITests/AutocompleteTwinTests` is its twin.

The library is at `/app`; `/` redirects there, or shows the landing page
when the server runs with `ALTU_HOSTED=1`. The web server's own routes
(`/api/**`: billing, webhooks, account deletion, the daily purge) answer 404
until their keys are set; the list is in `web/.env.example` and
[BILLING.md](BILLING.md). They handle identifiers only — no note, picture or
export ever passes through the web server (`web/src/server/no-content.test.ts`
checks it). The language is English; Swedish with `?lang=sv` or
`localStorage["altu-draw.lang"] = "sv"` (there is no visible switch yet).

### Unit tests (Vitest)

```sh
pnpm test                                  # every *.test.ts under web/src
pnpm --filter altu-canvas exec vitest run src/app/_lib/codec   # the board codec only
pnpm fixtures                              # rewrite generated fixtures (fixtures/README.md)
pnpm fixtures:logic                        # rewrite the logic vectors (fixtures/logic/README.md)
pnpm fixtures:logic:check                  # exit 1 if they are stale
```

Tests live beside the code (`web/src/app/_lib/**/**.test.ts`) and under
`web/src/test`. They run in Node, without a browser or a dev server. The
codec's property tests are seeded: `CODEC_FUZZ_SEED=7 CODEC_FUZZ_SCALE=10
pnpm test` runs ten times as many cases from another seed.

### Golden renders

```sh
pnpm fixtures:golden          # render fixtures/boards into fixtures/golden (headless browser)
pnpm fixtures:golden:check    # render again and compare with the stored pictures
```

Both use the dev server on `http://localhost:3010` (`CANVAS_BASE`) if one is
running and start one otherwise. Parameters, the image-diff tool and the
tolerance are in fixtures/golden/README.md.

### Browser checks (Playwright scripts)

`web/e2e` holds nine plain Node scripts that drive headless Google Chrome
(`playwright-core`, no test runner) against a **running dev server** and the
**local Supabase stack** (`pnpm db:start`). `lib.mjs` gives every run a fresh
account: it creates the user through the admin API, asks for a sign-in code
and reads it from Mailpit, or sets the session directly. The service key it
uses comes from `supabase status` at test time; it is not in the app. Each
prints `PASS`/`FAIL` per check and `n/n passed`, and exits non-zero on a
failure.

```sh
pnpm --filter altu-canvas dev -p 3010        # terminal 1

cd web/e2e                                   # terminal 2
node run.mjs          # 51  drawing, shapes, highlighter, hold at stroke start, Pencil-only, pinch, clear, reload
node run2.mjs         # 11  preview, wheel, hints, palm guard, tabs
node dbl.mjs          # 12  double-click / Pencil double-tap
node stage2.mjs       # 119 fill, select, clipboard, text, LaTeX, stickers (tap, keys, drag), import, page layout, eraser on text, colours (drag and drop, My colours, reset), backgrounds
node stage2b.mjs      # 17  text/image resize, PDF page limit
node stage3.mjs       # 130 toolbar, menus, tokens, notices, keyboard, leaving
node account.mjs      # 62  two devices on one account: sign-in, library, saving, offline, conflicts, pictures, stickers, compaction, trash, sign-out
node library.mjs      # 34  selecting several boards and folders, Move to…, Delete with Undo, dragging many, spring-open, drop on Recently deleted
node signin.mjs       # 21  the sign-in page: headline and benefits, split/stacked, dark, the six code boxes, paste, spam hint, the 60 s resend wait (fake clock)
node math.mjs         # 7   Convert to math: handwriting → one $$…$$ box, undo (needs `pnpm math:model`)
node autocomplete.mjs # 16  Autocomplete on a formula: Calculate, Solve, nothing to do, undo
node shots.mjs [dir]  # screenshots (no checks)

# Phase 2b. These need the web server's own routes, so a second dev server
# that has the LOCAL stack's service-role key and a cron secret:
node server.mjs       # terminal 3: next dev on :3011 (keys read from `supabase status`, never written to a file)
CANVAS_BASE=http://localhost:3011 node plan.mjs    # 124 plans, read-only boards and paywall, Settings EN/SV, export, change email, Trash and purge, sign-out wipe, device ids, delete account
ALTU_HOSTED=1 node server.mjs 3012                 # a copy that behaves as Altu's hosted service
CANVAS_BASE=http://localhost:3012 node hosted.mjs  # 9   landing at “/”, the terms line on sign-in
NEXT_PUBLIC_AUTH_PROVIDERS=apple,google node server.mjs 3014   # Sign in with Apple / Google switched on
CANVAS_BASE=http://localhost:3014 OFF_BASE=http://localhost:3010 node social.mjs  # 44 provider buttons on/off, PKCE redirect, callback, Settings, delete with Apple (and Delete anyway)
REVIEW_EMAIL=review@e2e.test REVIEW_CODE=424242 NEXT_PUBLIC_REVIEW_SIGNIN=1 node server.mjs 3015   # App Review sign-in on
CANVAS_BASE=http://localhost:3015 OFF_BASE=http://localhost:3010 node review.mjs  # 12  review route 404/401/429, account created, sign-in page with the review code

# Shared boards, phase 4 (spec/collaboration.md §7). Needs Realtime on the local
# stack; it turns `app_config.sharing_enabled` on and restores it at the end.
node server.mjs 3347                                 # terminal 3
CANVAS_BASE=http://localhost:3347 node teaching.mjs  # 23  follow, Bring everyone here, laser and ping, reactions, comment pins, show resolved
CANVAS_BASE=http://localhost:3347 node safety.mjs    # 21  reporting and blocking (§13): report board, comment and user, the 20-a-day limit, block and unblock, owner blocks a member
```

`plan.mjs` switches `app_config.billing_enabled` on and off for the whole
local stack: do not run it at the same time as another suite or `pnpm
db:smoke`. `server.mjs` keeps its build files in `web/.next-e2e/<port>`
(`NEXT_DIST_DIR`), so it runs beside the usual dev server; Next.js adds that
folder to `tsconfig.json`'s `include` when it starts — do not commit that.

**Baseline: 544/544** (367 in the first seven, 124 + 9 + 44 in `plan.mjs`, `hosted.mjs` and `social.mjs`). The 364 were measured after phase 2 (accounts
and saving on Supabase). Before it the baseline was 319 in eight scripts:
`sync.mjs` (10) and `stage3sync.mjs` (7) went with device-to-device sync,
seven sync-panel checks in `stage3.mjs` became seven account-panel checks,
and `account.mjs` (62) is new. `account.mjs` takes about two minutes (it
waits out a 30 s change check and writes 100 patches).

The scripts default to `http://localhost:3010`. To use another port or host:

```sh
CANVAS_BASE=http://localhost:3020 node run.mjs
```

All seven, with a summary:

```sh
cd web/e2e && for s in run run2 dbl stage2 stage2b stage3 account; do
  echo "== $s"; node $s.mjs | tail -1
done
```

Notes:

- Chrome is expected at `/Applications/Google Chrome.app`; change
  `executablePath` in the scripts for another browser.
- A sign-in code can be asked for once a second per address and the local
  stack sends at most 1000 emails an hour (`supabase/config.toml`); only
  `account.mjs` signs in through email.
- Run them against `next dev`, not a production build.

### Social sign-in on the local stack

Sign in with Apple and with Google are **switched on** in
`supabase/config.toml` with placeholder client ids
(`env(SUPABASE_AUTH_EXTERNAL_…)`, which stay literal when the variables are
unset). That is enough for Auth to answer `/auth/v1/authorize` with a
redirect to the provider and to run the app's code exchange, but nobody can
complete a sign-in at Apple or Google with it. The apps show the buttons
only when told: `NEXT_PUBLIC_AUTH_PROVIDERS=apple,google` for the web (dev
server environment; the self-host image reads it at start),
`AUTH_PROVIDERS = apple,google` in an xcconfig (or `UITEST_AUTH_PROVIDERS`
in a Debug launch) for the iPad. Without them both apps look as before.

To try real credentials locally, export
`SUPABASE_AUTH_EXTERNAL_GOOGLE_CLIENT_ID`, `…_GOOGLE_SECRET`,
`…_APPLE_CLIENT_ID` and `…_APPLE_SECRET` before `pnpm db:start` (never in a
committed file); Google's client then needs
`http://127.0.0.1:44321/auth/v1/callback` as a redirect URI. Apple does not
accept `http://` return URLs, so web Sign in with Apple cannot be tried
against the local stack at all.

`social.mjs` and the iPad UI tests cannot reach a provider, so they stand in
for the provider's leg: they stop the browser (or the Debug seam
`TestSocialProvider` on the iPad) where it would go to Apple or Google and
write the `auth.flow_state` row the Auth server's callback would write (an
auth code for the app's PKCE challenge), or answer the `id_token` grant for
a token the test names. The app's verifier, challenge, nonce, authorize URL,
callback parsing and the exchange with the real Auth server are exercised.
Account deletion's revoke call to Apple is covered by unit tests with a
stand-in for Apple (`src/server/apple/siwa.test.ts`).

## iPad app

```sh
pnpm ios:test-engine                   # cd ios/CanvasEngine && swift test — on macOS, no simulator
pnpm ios:generate                      # ios/project.yml → ios/Canvas.xcodeproj (not committed)
pnpm ios:test-app                      # generate, build, run the XCUITest suite on a simulator (about 30 minutes; the account tests need `pnpm db:start`; the plan tests are skipped)
node ios/e2e-plan.mjs --all            # the same suite with the plan, purchase and settings tests (see "App tests")
open ios/Canvas.xcodeproj              # scheme "Canvas", any iPad simulator

# or from the command line
cd ios && xcodebuild -project Canvas.xcodeproj -scheme Canvas \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' build
```

`pnpm ios:test-app` uses the simulator named in `IOS_SIMULATOR` (default
`iPad Pro 13-inch (M5)`; `xcrun simctl list devices available` lists yours).

**KaTeX is not committed for iOS.** The three `pnpm ios:*` commands first
run `node ios/katex-sync.mjs`, which copies `katex.min.js`, `katex.min.css`
and the fonts from `web/node_modules/katex` (so `pnpm install` comes first)
into `ios/CanvasEngine/Sources/CanvasLatex/Resources/katex`, which git
ignores. Run it by hand before `swift test` or a build from Xcode on a fresh
checkout.

### Layout

- `ios/CanvasEngine` — a local Swift package, four modules:
  - **`CanvasEngine`** (Foundation only, no UIKit): the port of the web
    engine, file for file — `Codec/` (`web/src/app/_lib/codec`), `Board/`
    (`_lib/board`: types, geometry, camera, fill, hit-testing, selection,
    layers, history, tools, `Render/` grid, strokes and scene), `Sync/Lww`,
    and the generated `Tokens.generated.swift`. The renderer does not draw:
    it produces the same **draw lists** the web renderer is checked against
    (`Board/Render/Canvas2D.swift`: `Canvas2D`, `RecordingContext`, `DrawOp`).
    One name differs from the web: `Codec/CodecTypes.swift` is `codec/types.ts`
    (SwiftPM allows one `Types.swift` per module).
  - **`CanvasRender`** (Core Graphics + ImageIO): executes draw lists
    (`DrawListRenderer`), bitmaps (`BitmapSurface`), decoded pictures by file
    hash (`ImageStore`), the board's layers (`BoardRenderer`), and text
    boxes in the board's font (`TextBoxes.swift`: `TextBoxLayout`,
    `TextBoxPainter`).
  - **`CanvasLatex`** (WebKit): `LatexRenderer` turns a text box with
    formulas into a picture with KaTeX in an offscreen `WKWebView`.
  - **`CanvasStore`** (Foundation, CryptoKit and [GRDB](https://github.com/groue/GRDB.swift),
    the package's one outside dependency): accounts, the device's copy and
    sync — the port of `web/src/app/_lib/store`, file for file. `Auth`
    (email one-time code against Supabase Auth), `SupabaseRemote` (the
    PostgREST RPCs and Storage requests of `remote.ts`, over plain
    `URLSession`: no Supabase SDK), `Local` (`SqliteDb`, one SQLite file per
    account with the six stores `meta`, `nodes`, `boards`, `outbox`,
    `stickers`, `files`; `MemoryDb` for tests), `Outbox`, `Boards`
    (`BoardStore`: local save after 0.4 s, upload after 1.5 s, compaction at
    100 patches or 64 KiB, checks every 30 s), `LibraryStore`, `StickerStore`,
    `Files`, `Billing`, and `Account` (`Account`, `AppStore`). The stores are
    `@MainActor` and use async/await where the web uses promises, so the
    interleavings are the web's. `Sync/BoardReplica` (in `CanvasEngine`) is
    the merge they share.
- `ios/Canvas` — the SwiftUI app (bundle id `se.altu.draw`, iPadOS 17+).
  - `App/` — `CanvasApp` and `RootView` (sign-in, or the library, or a
    board: the web's `AuthGate` and routes), `AppModel` (the one `AppStore`
    for SwiftUI, the Keychain for the session, the account's database folder,
    the network monitor, the sign-out wipe, the language, and what is open
    over the page: `openPaywall`, `openSettings`), `Strings` and
    `StringsSettings` (the texts shared with `web/src/app/_lib/i18n.ts`,
    English and Swedish), `AppConfig` (what the build names: server, web
    address, links, contact).
  - `Settings/` — `SettingsView` (Account, Export, Subscription, This iPad,
    About; change email, delete account, withdrawal), `PaywallView`,
    `SettingsParts` (the dialog and its rows, the share sheet),
    `PurchaseStore` (products, buying, restoring, handing every transaction
    to the web server) and `Storefront` (the App Store behind a protocol:
    `AppStorefront` is StoreKit 2; Debug builds can be given
    `Debug/TestStorefront.swift` instead). See docs/BILLING.md "How the iPad
    app does it".
  - `Library/` — `SignInView`, `LibraryView` (folders, boards, the card
    menu, move and delete dialogs, Recently deleted), `BoardPage` (one board
    of the account: open, the notices for a board that is gone), `AccountPanel`
    (who is signed in, the save state, sign-out), `BoardThumbnail`.
  - `Board/BoardSession.swift` — one open board: the engine, its input
    (`BoardMount`), Pencil only in `UserDefaults`, the open toolbar menu, and
    saving.
  - `Board/BoardSurfaceView.swift` — what the screen shows: the canvas, the
    text editor above it and the overlay above that; drops and pastes of
    files arrive here.
  - `Board/BoardCanvasView.swift` — the canvas. Touches, Pencil, hover,
    trackpad and keys go in; the cached layers and the live stroke come out
    (see "How the iPad app draws" below).
  - `Board/Text/` — `TextEditor` (the `UITextView` of the box being edited)
    and `LatexCache` (formula pictures by text, size, colour and width).
  - `Board/Overlay/BoardOverlayView.swift` — the selection frame and its
    handles, the marquee, text-box corners, the picture handles.
  - `Board/Imports/` — `Importer` and what it reads files with (`ImageImport`,
    ImageIO; `PdfImport`, PDFKit; `ImportSources`, the pasteboard, drops and
    the two pickers).
  - `Board/Stores/` — `FileStore` (picture files) and `StickerBackend`
    (stickers): the account's (`AccountFileStore`, `AccountStickers`, over
    `CanvasStore`) and the Debug scratch board's (`DeviceFileStore`,
    `DeviceStickerStore`).
  - `Board/LiveInkView.swift` — the stroke being drawn.
  - `Board/PalmGuard.swift` — the toolbar palm guard (spec §4.5).
  - `Board/BoardStore.swift` — `FileBoardStore`, the Debug scratch board's
    file (Application Support/Boards). An account's board is kept by
    `CanvasStore.BoardStore`; `BoardSession` is tied to it by a `BoardLink`.
  - `Board/BoardScreen.swift`, `Board/Toolbar/` — the board's screen, the
    toolbar and its menus in SwiftUI, from the generated tokens and icons.
  - `Resources/Icons.xcassets` and `Generated/Icons.generated.swift` are
    generated; Hanken Grotesk is bundled in `Resources/Fonts`.
- `ios/CanvasUITests` — XCUITest (see "App tests" below).
- **Sample boards.** Debug builds bundle `fixtures/codec/boards` and
  `fixtures/files`. `xcrun simctl launch <device> se.altu.draw -sampleBoard
  highlighter` opens a sample directly, with no account; `-sampleBoard local` opens
  the scratch board ("My board", kept in a file on the device, never sent
  anywhere), which is what the board twins draw on; `-sampleBoard list` shows
  the list. Without the argument the app opens as a Release build does: on
  sign-in, then the library. Release builds contain no samples and no scratch
  board.
- **Accounts on the simulator.** With the local stack running (`pnpm
  db:start`) the app signs in against it: type any address, read the code in
  Mailpit (<http://127.0.0.1:44324>). The same account in the web app (`pnpm
  web:dev`) shows the same boards.
- **What the device keeps, and sign-out.** The session is in the Keychain
  (this device only, not in backups); everything else of an account is in
  `Application Support/Accounts/<user id>/altu-draw.sqlite` (excluded from
  backups): library, boards, the outbox, stickers, cached picture bytes, and
  the replica id the device stamps its changes with, which is made when the
  account's database is and dies with it. Sign-out removes that folder, every
  other file the app wrote (Application Support, Caches, tmp, Documents),
  every setting except Pencil only and the language, web data, and the
  pasteboard if what is on it was copied from a board (`AppModel.wipeDevice`).
  Requests go to the configured Supabase, to the configured web server (two
  routes: `/api/billing/apple/sync` and `/api/account/delete`) and, when
  billing is on, to the App Store through StoreKit — nowhere else. There are
  no analytics and no SDKs besides GRDB. `Canvas/PrivacyInfo.xcprivacy`
  says the same to Apple.
- **Server address:** `ios/Config.xcconfig` sets `SUPABASE_URL` and
  `SUPABASE_ANON_KEY` (default: the local stack; the key is the Supabase
  CLI's public demo anon key — a service-role key never goes into the app),
  `SOURCE_URL` (the source link, AGPL §13) and `TERMS_URL` / `PRIVACY_URL`
  (empty: no terms line on the sign-in page), their `_SV` twins,
  `SUPPORT_URL`, `CONTACT_EMAIL`, `WEB_URL` (the web server of the same
  installation; default `http://127.0.0.1:3011`, the plan tests' server) and
  `STRIPE_MANAGED` (set when the web sells subscriptions through Stripe
  Managed Payments, which changes who the seller of a web-bought
  subscription is said to be). **Release builds** read
  `ios/Config.release.xcconfig` instead: the hosted service
  (`draw.altu.se`), with `Config.release.local.xcconfig` (not committed) for
  another one. `xcodebuild -scheme Canvas -configuration Release
  -destination 'generic/platform=iOS' build CODE_SIGNING_ALLOWED=NO` checks
  that it compiles; nothing of `Canvas/Debug` is in it. Plain http is allowed in
  Debug builds only, and only to this machine and the local network
  (Info.plist is preprocessed: `NSAllowsLocalNetworking` is there with
  `LOCAL_NETWORKING`, which Debug defines; a Release build has no
  transport-security exception). For another server, or for
  a real iPad that must reach your Mac by its network address, copy
  `Config.example.xcconfig` to `Config.local.xcconfig` (not committed) and
  set them there. In an xcconfig file `//` starts a comment, so URLs are
  written `http:/$()/host:port`.
- Re-run `pnpm ios:generate` after adding or removing Swift files or
  changing `project.yml`.

### Engine tests

`swift test` reads every fixture from `fixtures/` on disk at test time;
nothing is copied.

| Suite | What it runs |
|---|---|
| `CodecVectorsTests` | all of `fixtures/codec`: primitives, items, messages, merges, the 102 malformed messages, the encoded sample boards and stickers |
| `CodecFuzzTests` | seeded property tests (`CODEC_FUZZ_SEED`, `CODEC_FUZZ_SCALE`, as on the web) and the codec timing |
| `LogicVectorsTests` | `fixtures/logic` by function id |
| `GoldenRenderTests` | the 36 golden renders |
| `CanvasStoreTests` | the store against a server in memory (`FakeRemote`, the twin of the fake in `web/src/app/_lib/store/store.test.ts`): library sync, Trash and purge, the outbox offline and after a restart, patch folding, two devices on one board, last-writer-wins, compaction, pictures by hash, PT402 and PT403, stickers, SQLite, sign-out |

**Logic vectors.** A `shared` function in `fixtures/logic/index.json` must be
either registered in `Tests/CanvasEngineTests/Logic/LogicFns.swift` (or
`LogicFnsInput.swift`) or listed in `Logic/Pending.swift` with the phase that
ports it; anything else fails the run. The pending list only shrinks: port
the function, register it, delete its line. After phase 5: 123 of 146
functions run (1121 cases). After phase 6: 136 of 146 (1178 cases). After
phase 7a: all 146 (1292 cases); the pending list is empty.

**Engine sessions.** `engine.session` (76 cases) drives a whole engine with
pointer, wheel and key events and compares the board, the toolbar state and
the camera after every step (`Logic/SessionRunner.swift`). One field of the
expected state is not compared, `sync`: it counts messages to the web's sync
channel (`LOGIC_EXPECTED_FILTERS` in `LogicFnsInput.swift`); the store's own
tests cover what is sent.

**Codec speed** (handwriting-page, 1311 strokes, 131 kB; M-series Mac,
`swift test -c release --filter testHandwritingPageTiming`): decode 0.9 ms,
encode 1.9 ms, inflate 0.3 ms, deflate 3.2 ms.

### Golden renders on iPad

`GoldenRenderTests` renders each sample board with the camera and grid flag
from `fixtures/golden/index.json` into a 1600 × 1200 sRGB bitmap and compares
it with the web's picture under the rule of `pnpm fixtures:golden:diff`.

```sh
cd ios/CanvasEngine
swift test --filter GoldenRenderTests                    # prints the per-picture table
GOLDEN_OUT=/tmp/golden swift test --filter GoldenRenderTests   # also writes <picture>.actual.png and .diff.png
GOLDEN_ONLY=highlighter swift test --filter GoldenRenderTests   # one board
```

Without `GOLDEN_OUT`, the pictures of failing views go to a temporary folder
named in the failure.

**Tolerance** (`Tests/CanvasEngineTests/Golden/GoldenTolerance.swift`),
calibrated 2026-12-02 against goldens from WebKit (Playwright) 27.2:
threshold 48, at most **0.05%** of pixels; `handwriting-page@fit` 0.3% and
`handwriting-page@home` 0.16%. Measured share of pixels differing by more
than 48: 0.154% and 0.081% for those two, at most 0.022% for the other 34
(largest: `mixed-notes@home`). The handwriting page is 1311 strokes about two
device pixels wide; where a stroke doubles back, WebKit's canvas covers the
pixel fully and a Core Graphics bitmap context partly.

**Text** (phase 6). Plain text in Hanken Grotesk is set by
`CanvasRender/TextBoxes.swift` and compared like ink. Two rules make it land
on WebKit's pixels: a line is `floor(1.25 × size × 64) / 64` tall (WebKit's
layout unit), and the top of the first line is snapped to the device pixel
grid of the page, as a browser snaps a positioned box. One picture needs more
than the default: `text-latex@fit` (0.134% measured, 0.15% allowed) — at that
view's 59.3% zoom one line of the 14.5-unit paragraph has its baseline 0.1 px
from a pixel edge and lands one device pixel lower than in WebKit.

Boxes the platform draws are compared differently
(`GOLDEN_PLATFORM_TEXT`): boxes with LaTeX (KaTeX in the system's WebKit) and
boxes with letters Hanken Grotesk lacks (Greek, CJK, Hebrew, emoji — the
system's fallback fonts). The goldens come from Playwright's WebKit 27.2; the
system's WebKit sets a formula and the words around it up to a pixel away,
and the fallback fonts differ in weight. Those boxes are left out of the
strict comparison and compared forgivingly: a pixel differs only if nothing
within 2 pixels of it in the other picture is within 48 of its colour, and at
most 2% of the boxes' pixels may differ. Measured: at most 1.62%
(`stickers-placed@fit`), 1.17% (`text-latex@zoom`), under 0.7% for the other
seven views with such boxes. A missing formula or a line out of place is
several times that. Three boards have such boxes (`GOLDEN_TEXT_MASKED_BOARDS`:
`mixed-notes`, `stickers-placed`, `text-latex`; the list only shrinks).
`GOLDEN_PROBE=<board>@<view> swift test --filter GoldenTextProbe` prints
where each line of text landed.

The neon brush (removed before launch, 2026-12-03) drew with shadow blur,
which needed a WebKit workaround; pen and highlighter draw without shadows,
so the iOS test compares the plain draw list.

### How the iPad app draws

Input. `BoardCanvasView` gets raw `UITouch`es and turns each into the
engine's `PointerEvent` (finger, Pencil or mouse; coalesced samples in
order, as the web's coalesced pointer events). Everything after that —
who may draw, palm rejection, Pencil only, pan, pinch, hold-to-snap, the
eraser — is the ported engine, the same code the logic vectors check. Pan and
pinch are computed from the raw touches, not by gesture recognisers. Gesture
recognisers are used only for what has no touch: scrolling and pinching on a
trackpad or mouse (`mount.wheel`), and hover (the brush preview). Hardware
keys arrive in `pressesBegan`; undo, redo, copy, cut and paste are also
`UIKeyCommand`s so that holding ⌘ lists them. `UIPencilInteraction` follows
Settings › Apple Pencil for the barrel double-tap and squeeze.

Predicted touches are drawn and never stored: they are a separate shape
layer that is replaced with every batch of samples and removed on lift.

Drawing. Three things are on screen:

1. **The board bitmap** (and, when there are pictures in front, a second
   one): everything committed, rendered off the main thread by the same
   draw-list renderer the golden renders check.
2. **The live stroke** (`LiveInkView`): only the stroke being drawn. Each
   batch of samples repaints just the rectangle the new samples touch, with
   the engine's own `drawStroke`, so the live stroke and the committed one
   are the same pixels.
3. **The prediction layer** and the brush preview, above both.

While the camera moves, the bitmaps are not rendered again: their layers get
the transform that maps the camera they were rendered with onto the current
one, every frame, and a sharp render is started in the background; it
replaces the transformed bitmap when it is done. When a stroke is committed
it stays in the live view until a board bitmap that contains it is on
screen, so nothing flickers on lift.

Text and LaTeX. Text boxes are a fourth cached layer between the two
bitmaps, drawn by `TextBoxPainter` (the code the goldens check). A box with
formulas is a picture from `LatexCache`: one offscreen `WKWebView` loads a
page with KaTeX and Hanken Grotesk, lays the box out at its width, and the
picture is kept by text, size, colour, width and scale; the web view also
reports the height, which goes to the engine as the web's measured height
does (spec §9.6).
The box being edited is a `UITextView` placed over the board with the same
font, line height and padding, so the text does not move when editing
starts or ends.

Imports. `Importer` works on a serial queue, one file and one PDF page at a
time: ImageIO decodes a picture (at most 1600 px on the long side, JPEG and
transparent PNG kept as they are when they fit), PDFKit draws a page into a
bitmap that is encoded and released before the next. Files are named by
their SHA-256 and kept in Application Support/Files. A 50-page A4 PDF
(synthetic, nearly blank pages) took the app from 50 MB to a peak of 65 MB
in the simulator (`ContentTests`, printed as `MEMORY …`); scanned pages are
heavier and are on the device checklist.

### iPad performance

`PerfTests` draws three long strokes on the `handwriting-page` sample (1311
strokes on the board) and prints what the app measured. On the simulator
(iPad Pro 13-inch (M5), M-series Mac, 2026-12-02, Debug build):

| Measure | Result |
|---|---|
| Handling a batch of touch samples (main thread, engine included) | 0.13–0.16 ms on average, 0.40 ms at most (about 520 batches) |
| Repainting the live stroke for a batch | 0.07–0.08 ms on average, 0.18 ms at most |
| Frames while the finger was down | 564 frames, none longer than 1.5 frame times; longest 16.7 ms (60 Hz) |

After phase 6 the same test also runs on `mixed-notes` (330 strokes with
text boxes, formulas and pictures under the stroke): a batch 0.17 ms on
average and 0.37 ms at most, a repaint 0.09 ms, 565 frames with none slow,
longest 16.7 ms; `handwriting-page` 0.18 ms / 0.34 ms, 0.09 ms, 564 frames,
none slow. Text and pictures are cached layers and cost a stroke nothing.

```sh
cd ios && xcodebuild -project Canvas.xcodeproj -scheme Canvas \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' \
  test -only-testing:CanvasUITests/PerfTests 2>&1 | grep PERF
```

The simulator runs at 60 Hz with the Mac's CPU and has no Pencil (240
samples a second on a device against 60 here), so these numbers show that
the cost per batch does not grow with what is on the board; they do not show
120 Hz pacing. That is measured on an iPad:
[ios/REAL-DEVICE-CHECKLIST.md](../ios/REAL-DEVICE-CHECKLIST.md) § 3. The same
numbers are in `board-canvas`'s accessibility value on any Debug build
(`perfInputAvgUs`, `perfDrawAvgUs`, `perfSlowFrames` of `perfFrames`).

### App tests

`pnpm ios:test-app` runs `ios/CanvasUITests` on the simulator named in
`IOS_SIMULATOR`.

- **State through accessibility.** `board-canvas` has a value of
  `key value; key value; …` — camera, counts, the toolbar state, Pencil
  only, the last stroke, the measurements above
  (`BoardCanvasView.accessibilityValue`). Tests wait on it; toolbar controls
  have identifiers (`tool-pen`, `toolbar-more`, `tile-pencil-only`, …) and
  the value "on" when chosen.
- **Twins.** A test named `test_run_003_run_004_…` is the twin of the browser
  checks `run-003` and `run-004` of [spec/parity.md](../spec/parity.md).
  `node ios/parity-twins.mjs <xcodebuild log>` writes
  [ios/PARITY-TWINS.md](../ios/PARITY-TWINS.md): every check with its twin
  and result, or the phase that will build what it needs.
  `node ios/parity-twins.mjs --check` fails when a shared check is neither
  twinned nor deferred by name.
- **The test bridge** (`Canvas/Debug/UITestBridge.swift`, Debug builds,
  `-uiTestBridge YES`). XCUITest has no Apple Pencil and cannot hold a palm
  down while a second touch draws. The bridge adds three small controls:
  read the simulator's touches as a Pencil's (the real `UITouch` path), run a
  script of pointer and key events against the engine's entry points, and
  make the palm guard see a Pencil in motion. `-uiTestReset YES` empties the
  device's store, its picture files, its stickers, the pasteboard and the
  Pencil-only flags. For content the bridge also takes files and boards
  from the test's environment (`UITEST_FILE_<key>`, `UITEST_BOARD_<key>`)
  and has script lines to paste or drop them (`import paste`, `import
  drop x y`), put them on the pasteboard, seed a board, set the camera,
  double-click, and read the pasteboard back. `bridge-dump` holds the
  board as JSON (strokes, texts, pictures, selection, notices, memory).
- **What the simulator cannot do** and the bridge does instead: a drag from
  another app (the dropped files are handed to the importer), Backspace and
  Escape from XCUITest's keyboard (`key Backspace`, `key Escape`), and a
  mouse double-click (`dblclick x y`). After typing into the bridge's field
  the simulator drops the next key with a modifier — also in the next
  test — so the test helper types a plain "q" before the first key with a
  modifier of every test and after every script. The pasteboard is read only when a script asks:
  reading it from another launch brings up the system's paste alert.
- **Looks.** XCUITest reads no colour, radius or font. The look twins
  (`ShellLookTwinTests`, `AccountLookTwinTests`) check a look three ways:
  frames of the real elements for sizes, gaps and paddings; pixels of a
  screenshot for the colours of flat areas; and **look-dump**, where each
  control notes what its view is drawing with as it draws (`LookProbe`,
  Debug with the bridge on). The bridge's `window <w> <h>` gives the app's
  window the web check's 420 × 700, and `hover <identifier>` draws a control
  as with a pointer over it — XCUITest's `hover()` moves no pointer over
  SwiftUI's views on a simulator; a real pointer is on the device checklist.
- **Accounts** (`AccountTwinTests`, `AccountLookTwinTests`, `LibraryTests`)
  need the local stack (`pnpm db:start`) and nothing else: the app is built
  with its address by default (`ios/Config.xcconfig`), and the tests read the
  sign-in code from the stack's Mailpit. They never use the service-role
  key. The app is one device of an account; the second, "B", is the same
  store (`CanvasStore`'s `AppStore`) running in the test runner with its
  data in memory (`Device` in `AccountTestCase.swift`) — what the web's suite
  does with a second browser. One test signs in through the screen; the
  others sign in through the API once per class and hand the session to the
  app (`UITEST_SESSION`), since the local stack allows 30 sign-ins per five
  minutes. The **account bridge** (`Canvas/Debug/AccountBridge.swift`) adds
  `account-script` / `account-run` (cut the app's line to the server, sync,
  open a board by id, set the language) and `account-dump` (who is signed
  in, what is waiting, the library, and what the device keeps: files,
  settings, the Keychain item, the pasteboard).
- **The plan, the purchase and Settings** (`PlanTwinTests`, the twins of
  the web's `plan` suite; `PurchaseTests`; `OfflineCountTests`) need three
  more things, and `node ios/e2e-plan.mjs` provides them (`--all` for the
  whole suite, or `CanvasUITests/PlanTwinTests[/test]`; the same
  `IOS_DERIVED_DATA` and `IOS_TEST_ACTION` as below). It refuses any stack
  that is not on this machine.
  - *The service-role key of the local stack*, to switch billing on, give an
    account a subscription and look at what a deleted account left. The
    script reads it from `supabase status` and hands it to the test runner
    in the environment (`TEST_RUNNER_SERVICE_KEY`); it is never written to a
    file and never reaches the app. Without it these tests are skipped.
  - *The web server with the local stack's keys* for the two routes, told to
    accept Xcode's unsigned test transactions:
    `cd web/e2e && APPLE_BUNDLE_ID=se.altu.draw APPLE_ENVIRONMENT=Xcode node server.mjs`
    (port 3011; `PLAN_WEB_URL` names another).
  - *An App Store.* `storekitd` refuses an `SKTestSession` for an app that
    `xcodebuild` installed (Xcode 26.6: "not installed for development"),
    and without one the simulator asks the real App Store. So the tests give
    the app `TestStorefront` (`UITEST_STOREKIT`): it reads the products and
    prices from `ios/StoreKit/AltuDrawPlus.storekit` and makes the unsigned
    transactions Xcode's StoreKit testing makes, which the web server
    verifies and records as it would Apple's. The account bridge's `store
    mode pending|cancel|fail|offline`, `store approve` and `store clear`
    steer it; its storefront is Sweden unless `UITEST_STOREKIT_COUNTRY`
    names another (the paywall says "Price incl. VAT." only in EU and EEA
    storefronts). Running the app from Xcode uses the same `.storekit` file
    through the scheme, with StoreKit itself. Real StoreKit, the sandbox
    and Apple's sheets are on the device checklist.
- **The iPad and the web app on one account.** `node ios/e2e-web.mjs` draws
  a board in the web app (Playwright, the dev server on :3010 against the
  local stack), has the iPad app open it and add to it
  (`WebRoundTripTests`, skipped without that script's environment), then
  makes a board on the iPad and opens it in the web app.
  `IOS_DERIVED_DATA` names a build folder to reuse and
  `IOS_TEST_ACTION=test-without-building` skips the build.
- **Keys.** XCUITest types by US key position, and the simulator applies its
  own keyboard layout. Two things follow: "?" is typed as Shift + "/" and as
  Shift + "-" (its place on a Swedish keyboard), whichever the layout has;
  and Escape is sent through the bridge — typed by XCUITest (Xcode 26.6) it
  never reaches the app and the simulator then ignores every ⌘ shortcut
  until it is restarted (`xcrun simctl shutdown <device>` and `boot`). If
  the ⌘Z twin fails on a machine where it used to pass, restart the
  simulator.

### iPad screenshots

`CaptureTests` draws a board (pen, highlighter, two held shapes that snap), opens
the menus, erases, undoes, closes the app and opens it again, and saves a
picture of each step. It is skipped unless a folder is named:

```sh
xcrun simctl status_bar booted override --time "9:41" --batteryState charged \
  --batteryLevel 100 --wifiBars 3 --cellularBars 4 --dataNetwork wifi
cd ios && TEST_RUNNER_CAPTURE_DIR="$PWD/../design/captures/phase5" \
  xcodebuild -project Canvas.xcodeproj -scheme Canvas \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5)' \
  test -only-testing:CanvasUITests/CaptureTests
```

`ContentCaptureTests` does the same for phase 6 (a text box being edited,
text with LaTeX beside handwriting, a selection moved and scaled, copy and
paste, the sticker drawer, a PDF and a picture imported, closing and
reopening); name `design/captures/phase6` and
`-only-testing:CanvasUITests/ContentCaptureTests`. Use `--batteryState
discharging` so the battery is not green.

`AccountCaptureTests` does phase 7, against the local stack: sign-in, the
library with folders and boards (made by a second device of a new account),
Recently deleted, a board, and the account panel while offline; name
`design/captures/phase7` and `-only-testing:CanvasUITests/AccountCaptureTests`
(or `node ios/e2e-plan.mjs CanvasUITests/AccountCaptureTests`, which also
clears the account, anna@example.com, before and removes it after).

`PlanCaptureTests` does phase 7b (the paywall, Settings, a read-only board
with its notice, the library with read-only boards; the account is
anna@example.com on the local stack):
`TEST_RUNNER_CAPTURE_DIR="$PWD/design/captures/phase7b" node ios/e2e-plan.mjs CanvasUITests/PlanCaptureTests`.

The pictures are landscape, 2752 × 2064. If the clock reads "09:41", the
simulator has a 24-hour region: `xcrun simctl spawn booted defaults write -g
AppleLocale en_US`, restart the simulator, set the status bar again. An iPad
with the US region shows "9:41 AM". If the app does not turn to landscape
(the capture test says so), the simulator has stopped turning: `xcrun simctl
shutdown booted`, boot it again, set the status bar again. A small grey arc
in the bottom right corner is iPadOS 26's window-resize handle: set the
simulator to Settings → Multitasking & Gestures → Full Screen Apps and it
is gone.

## Licence headers

```sh
pnpm spdx             # add "SPDX-License-Identifier: AGPL-3.0-or-later" where missing
pnpm spdx:check       # exit 1 if a source file lacks it
```

## Everything, before a pull request

```sh
pnpm codegen:check && pnpm spdx:check && pnpm check-types && pnpm web:build
pnpm test && pnpm fixtures:logic:check && pnpm parity:check
pnpm db:reset && pnpm db:test && pnpm db:smoke
pnpm ios:test-engine
pnpm ios:test-app
# plus the browser checks above
```

## Self-hosting

`selfhost/` is the kit an outside self-hoster uses: the web app's Docker
image (`web/Dockerfile`) and Supabase's self-host stack cut down to Auth,
PostgREST, Storage, Postgres and Studio, behind Kong and Caddy. The guide is
[selfhost/README.md](../selfhost/README.md). To run it on a Mac next to the
CLI stack (other project name, other ports):

```sh
cd selfhost
./init.sh --public-url http://127.0.0.1:45380 --mailpit \
  --set COMPOSE_PROJECT_NAME=altudraw-selftest --set BIND_ADDRESS=127.0.0.1 \
  --set HTTP_PORT=45380 --set HTTPS_PORT=45443 \
  --set STUDIO_PORT=45323 --set MAILPIT_PORT=45324
docker compose up -d      # pnpm selfhost:up        builds the web image if there is none
./migrate.sh              # pnpm selfhost:migrate   applies supabase/migrations
./test-db.sh              # pnpm selfhost:test-db   pgTAP: supabase/tests
```

Web app and API: `http://127.0.0.1:45380` · Studio: `http://127.0.0.1:45323`
(user and password in `selfhost/.env`) · Mailpit: `http://127.0.0.1:45324`.
Postgres has no published port: `docker compose exec db psql -U postgres`.
Browsers treat `127.0.0.1` as secure, so plain HTTP is fine here; to try the
kit's HTTPS as a LAN install has it, use `--public-url
https://127.0.0.1:45443 --tls-internal` instead and accept the certificate
warning.

### The web image

`docker compose up -d` does not rebuild an image that exists. After changing
the web app:

```sh
pnpm selfhost:build       # docker compose build web (context: the repository root)
pnpm selfhost:up
```

- The build runs entirely in Docker (`pnpm install --frozen-lockfile` for
  the `web` package only, then `next build`); it never touches
  `node_modules` or `web/.next` on the host. What it may read is listed in
  the root `.dockerignore`: `web/` and `docs/legal/public/`, without
  `.env*` files, build output (`.next`, `.next-e2e`), `e2e/`, `*.test.ts(x)`,
  `src/test/` and fixtures. The generated token files are used as
  committed; codegen does not run in the image.
- `NEXT_PUBLIC_SUPABASE_URL` and `NEXT_PUBLIC_SUPABASE_ANON_KEY` are built
  in as placeholders and written into the compiled JavaScript when the
  container starts (`web/docker/runtime-config.mjs`). The build
  fails if a placeholder ends up anywhere but a `.js` file, or in none. Any
  other `NEXT_PUBLIC_*` value is fixed at build time (`NEXT_PUBLIC_SOURCE_URL`
  is a build argument).
- `ALTU_HOSTED` is not set, so the image is the self-hosted variant: `/`
  redirects to `/app`, Altu's legal pages answer 404, `/open-source` renders.
  Those pages are pre-rendered, so the switch is fixed at build time
  (`--build-arg ALTU_HOSTED=1` builds the other variant).
- Server-side settings (`SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`,
  `CRON_SECRET`, billing) are ordinary environment variables read at run
  time; the kit sets the first three and no billing ones.
- What the image contains from other projects (sharp and libvips, Node,
  Alpine) is in `THIRD_PARTY_NOTICES.md`, "The web app's Docker image".
  After a change of Next.js or of the base images, list the image again
  (`docker run --rm --entrypoint sh altu-draw-web:local -c 'ls /app/node_modules/.pnpm; apk info -v'`)
  and update that section.

### Sign-in, clean-up and erasure in the kit

- **Auth settings** in `selfhost/docker-compose.yml` mirror `[auth]` in
  `supabase/config.toml` (code length and lifetime, one code for a change of
  address, the three templates in `supabase/templates/`, which the kit
  mounts as they are). Change them in both places. The variable names are
  GoTrue's (`internal/conf/configuration.go` at the pinned version):
  `GOTRUE_MAILER_AUTOCONFIRM`, `GOTRUE_MAILER_OTP_LENGTH`,
  `GOTRUE_MAILER_OTP_EXP`, `GOTRUE_MAILER_SECURE_EMAIL_CHANGE_ENABLED`
  (GoTrue's default is `true`; ours is `false`),
  `GOTRUE_MAILER_TEMPLATES_{CONFIRMATION,MAGIC_LINK,EMAIL_CHANGE,REAUTHENTICATION}`
  and `GOTRUE_MAILER_SUBJECTS_…` for the same four. The kit keeps its own
  rate limits (one code a minute per address, 30 emails an hour); for a test
  run add `--set OTP_MIN_INTERVAL=1s` to `init.sh`.
- **The daily purge** is `selfhost/purge.sh`: it calls
  `/api/maintenance/purge` from inside the `web` container with the
  `CRON_SECRET` that `init.sh` generated. `schedule.sh install` adds a
  systemd timer for it (03:00).
- **Account deletion** is the web server's `/api/account/delete`; it writes
  `public.account_deletions`, which `backup.sh --deletion-log` copies out
  and `reapply-erasures.sh` applies after a restore. `backup.sh` refuses a
  `BACKUP_RETENTION_DAYS` above 35, the days a row stays in that table.

The HTTP smoke test takes the address and keys from the environment:

```sh
SUPABASE_URL=http://127.0.0.1:45380 \
SUPABASE_ANON_KEY=$(grep ^ANON_KEY= selfhost/.env | cut -d= -f2) \
SUPABASE_SERVICE_ROLE_KEY=$(grep ^SERVICE_ROLE_KEY= selfhost/.env | cut -d= -f2) \
pnpm db:smoke
```

It signs up with a password and expects a session at once, which the kit
refuses by default (an address counts as confirmed only after its code was
entered). For the smoke test only, start Auth with
`ENABLE_EMAIL_AUTOCONFIRM=true docker compose up -d auth`, and put it back
with `docker compose up -d auth`.

Backup and restore: `./backup.sh`, then `docker compose down -v` (deletes
the test data) and `./restore.sh latest --yes`. Remove everything with
`docker compose down -v` and delete `selfhost/.env` and `selfhost/backups`.

Before a release, run the three checks above against the kit as well as
against the CLI stack, and open the kit's web app in a browser: sign in,
draw, add an image, reload (PLAN §6).
