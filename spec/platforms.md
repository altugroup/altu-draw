# Platform split of the behaviour spec

[rebuild-spec.md](rebuild-spec.md) is one behaviour spec for both apps. It was
written for the web rebuild, so parts of it name browser mechanisms. This file
says, section by section, what is **shared** (both apps must behave the same),
what is **web-only** and what is **iPad-only**, and what the iPad app builds
the shared behaviour with. "iPad app" means the native Swift app; the web app
also runs in Safari on an iPad.

Legend: **Shared** — same behaviour in both apps · **Web** — applies to the
web app only · **iPad** — applies to the native app only

| § | Section | Applies to | Notes for the native iPad app |
|---|---|---|---|
| 0 | Ground rules for the rebuild | Web | History of the web rebuild (clean room, allowed libraries). The native app's building blocks are in docs/PLAN.md §1 and §3. The rule "iPad with Apple Pencil is the primary device" is shared. |
| 1 | Page and surface | Shared look; Web mechanics | Shared: full-screen black board, light scheme always, Hanken Grotesk, brand colours, layer order 1–8, toolbar above content, menus above all, UI kept out of the safe areas. Web: viewport meta, CSS properties, page title, noindex. iPad: `safeAreaInsets`, bundled font, window title. |
| 2.1 | Camera model | Shared | Same numbers and limits; port of `camera.ts`. |
| 2.2 | One-finger pan | Shared | The mouse/pen modifier rules apply to a pointer device attached to the iPad. |
| 2.3 | Two-finger pinch | Shared | Computed from raw touches as on the web, not `UIPinchGestureRecognizer`, so the feel matches. |
| 2.4 | Wheel and trackpad | Shared | iPad: scroll and pinch from a trackpad or mouse (`UIPanGestureRecognizer` with `allowedScrollTypesMask`, `UIPinchGestureRecognizer` for trackpad pinch). Alt + wheel brush sizing needs a hardware keyboard. |
| 2.5 | Zoom slider | Shared | |
| 3.1 | Required CSS | Web | The outcome is shared: no text selection, no callout, no system gestures on the board. A UIKit view has none of these by default. |
| 3.2 | WebKit gesture suppression | Web | |
| 3.3 | Pointer capture | Web | UIKit delivers a touch to the view it began in until it ends; the outcome (a drag keeps going outside the element) is shared. |
| 3.4 | `pointerleave` during a gesture | Web | |
| 3.5 | Event order and pass-through | Shared outcome; Web mechanics | Which element gets a press (toolbar, text box, image handle, board) is shared. |
| 4 | Ownership and palm rejection | Shared | Same rules, driven by `UITouch.type` (`.pencil` / `.direct`) instead of `pointerType`. Needs a real iPad to confirm (§21). |
| 5 | Pencil-only mode | Shared | Persistence (§5.4): `UserDefaults` instead of `localStorage`; no cross-tab update. |
| 6.1–6.5, 6.7 | Stroke capture, eraser | Shared | Coalesced touches (`coalescedTouches(for:)`) are the web's coalesced pointer events. |
| 6.6 | Brush hover preview | Shared | iPad: `UIHoverGestureRecognizer` (Pencil hover and pointer devices). |
| 7 | Hold-to-snap | Shared | Port of `shapeSnap.ts`; shared test vectors. |
| 8.1, 8.3, 8.4 | Double-click, speck cleanup, consumed press | Shared | |
| 8.2 | Apple Pencil | Shared (tip) / iPad only (barrel) | The tip has no double-tap on either platform. iPad: the barrel double-tap and Pencil Pro squeeze use `UIPencilInteraction` and follow the system preference. |
| 9.1–9.5 | Brushes, shapes, colours, size and opacity, fill | Shared | Cursor names ("cell", arrow) apply when a pointer device is attached. |
| 9.6 | Text boxes | Shared | Editing in a `UITextView`; LaTeX through KaTeX in an offscreen `WKWebView`, snapshotted, so it matches the web pixel for pixel. |
| 9.7 | Select | Shared | "Autocomplete": the iPad runs the web app's own computer algebra (`cas.ts` with the Compute Engine, bundled by `ios/cas-sync.mjs`) in JavaScriptCore, so both offer the same results (fixtures/math/autocomplete.json). |
| 9.8 | Copy, cut and paste | Shared | iPad: `UIPasteboard`; the system paste permission prompt is platform behaviour. iPad adds a touch entry to Paste: a finger resting on an empty part of the board (below). |
| 10.1 | Import sources | Shared | iPad adds the Photos and Files pickers, behind the **Add photo** and **Add file** tiles of the ⋯ menu (below), and drag and drop from other apps; paste and drop work as on the web. "There is no Insert button" holds for the web. |
| 10.2 | Processing | Shared outcome | Web: canvas + pdf.js. iPad: ImageIO + PDFKit. Same rules: JPEG or PNG, at most 1600 px, PNG only with transparency, named by SHA-256, the page limit. Two devices may encode the same picture to different bytes; each is its own file. |
| 10.3–10.6 | Placement, layers, active image, rendering | Shared | |
| 11 | Stickers | Shared | Per account since phase 2. The device copy is IndexedDB on the web. |
| 12 | Undo and redo | Shared | Port of `history.ts`; shared test vectors. |
| 13 | Board rendering | Shared | Core Graphics calls mirror the web's canvas 2D calls one to one; checked with golden renders. |
| 14.1–14.5, 14.7, 14.8 | Toolbar, menus, sticker drawer, hints, dropdowns | Shared | SwiftUI, styled from the generated tokens (§14.3 is where the tokens came from). Sizes are the web's border-box sizes: a padding starts inside the 1 px border. Tooltips are the controls' accessibility hints. Hover looks apply with a pointer device. The Shortcuts tile shows with a hardware keyboard attached (the web: with a fine pointer). §14.4 on the iPad has two more tiles, **Add photo** and **Add file** (below). The keyboard focus ring and focus returning to a trigger are web only. |
| 14.6 | Account button and panel | Shared | The same states, texts and colours. iPad: the source link sits here and on the About screen. |
| 15 | Keyboard | Shared | `UIKeyCommand` with the same keys, for a hardware keyboard. |
| 16 | Data model | Shared | The in-memory model is shared; the stored form is the binary board format ([board-format.md](board-format.md)); images are file references. |
| 17 | Accounts, saving and how the canvas fits into the app | Shared | Sign-in, open, save, change checks, compaction, offline outbox, pictures, trash and sign-out are the same on both. Mechanics differ: web keeps its copy in IndexedDB and saves on `visibilitychange`/`pagehide` with a keep-alive request; iPad uses its own local store and a background task when the app leaves the foreground. §17.6 (data from before accounts) is web only. §17.9: web holds a Screen Wake Lock, iPad sets `isIdleTimerDisabled`. |
| 18 | Changes from the current canvas | Web | Review notes from the rebuild. The intended behaviours listed there are part of the shared spec. |
| 19 | Notices and import feedback | Shared | |
| 20 | Settings summary | Shared | The numbers that are tokens live in [tokens.json](tokens.json). |
| 21 | Acceptance checklist (iPad first) | Shared | Run on a real iPad for both apps: Safari for the web app, the native app in phases 5 and 8. |

## iPad-only behaviour

These belong to the native app only. The web app does not have them, and the
browser checks do not look for them.

### Add photo and Add file (⋯ menu, §14.4, §10.1)

- The ⋯ menu has two more tiles on the iPad. The tiles, in order: Back to
  start, Grid, LaTeX, Pencil only, Shortcuts (with a hardware keyboard),
  **Add photo**, **Add file**, Clear board. Without the two it is the web's
  list in the web's order.
- **Add photo:** Plus icon, hint "Add pictures from your photo library".
  Closes the menu and opens the system photo picker.
- **Add file:** FolderInput icon, hint "Add a picture or a PDF from Files".
  Closes the menu and opens the Files picker.
- What is picked is imported as a paste is (§10.2–§10.4): it continues the
  column below the content, one undo step per file, with the same progress,
  error and warning cards (§19).
- They look and behave as the other tiles (§14.4) and are behind the toolbar
  palm guard (§4.5).

### Paste by touch (§9.8)

The web pastes with ⌘/Ctrl + V; an iPad often has no keyboard.

- **A finger resting on an empty part of the board** for 0.5 s, without
  moving more than 10 px, shows the system edit menu at the finger with one
  entry, **Paste**.
- **Only when there is something to paste:** the pasteboard holds copied
  board content, a picture or a PDF. Plain text alone does not count: pasted
  onto the board it places nothing (§9.8). The pasteboard is asked what
  kinds it holds, never for its contents, so showing the menu never brings
  up the system's paste permission alert.
- **Only when the press drew, selected and moved nothing**, by the rules of
  §4.1 as the engine applied them to that press:
  - the canvas did not take the pointer — a finger in Pencil-only mode
    (§5.1), or a tool with nothing to act on there (Fill off any shape) — so
    the finger could only pan; or
  - the Select tool took it for a marquee on empty board, and the marquee is
    still no larger than the 10 px.
  - Never in the Draw tool with a finger that draws (the press is a stroke,
    and holding it still is hold-to-snap, §7), never on a text box, a
    picture or an item the Select tool hits, never while a text box is
    edited or a picture is active.
  - Never a Pencil or a pointer device, never with a second finger down, and
    never while the Pencil is on the glass or was within the last second
    (the palm guard's rule, §4.5): a resting hand is not a request.
- **Nothing else changes.** The press goes to the board as always and is not
  cancelled. If the finger then moves on it is the pan or the marquee it
  would have been, and the menu goes away. The next press on the board also
  dismisses it.
- **Choosing Paste** pastes exactly as ⌘V does with the pointer at the
  finger (§9.8): copied board content is centred there, as one undo step,
  and the tool switches to Select with the pasted items selected; pictures
  and PDFs are imported as a paste (§10.4). It is the system's own Paste
  command, so it shows no paste alert.

### Accounts on the iPad (§17)

The iPad app is one more device of the account: the same sign-in, the same
tables and functions, the same thresholds and the same merge as the web app
(§16, §17). Where the platform differs:

- **Sign-in** (§17.1) is the emailed code, and — where the build says so
  (`AUTH_PROVIDERS` in the xcconfig; default none) — Sign in with Apple and
  Sign in with Google above it, Apple first. The Apple button is the
  system's `ASAuthorizationAppleIDButton`, which draws its own title in the
  languages the app bundle declares (English today), so in Swedish it still
  reads "Sign in with Apple" while the web shows "Logga in med Apple". Apple is the system's own sheet
  and button (`ASAuthorizationAppleIDProvider`, email scope only, SHA-256 of
  a nonce; the identity token goes to Supabase Auth's `grant_type=id_token`
  with the raw nonce). Google has no SDK: the system's web sign-in sheet
  (`ASWebAuthenticationSession`, ephemeral, no cookies shared with Safari)
  opens Supabase Auth's `/authorize?provider=google` with a PKCE challenge
  and comes back to `se.altu.draw://auth-callback?code=…`, which the app
  exchanges with the verifier. The web does the same with a page redirect
  and PKCE for both providers. Every rule of the emailed-code sign-in holds
  for these (replica id per sign-in, one database per account, sign-out
  wipes). Deleting an account that uses Apple confirms with Apple instead of
  an emailed code, and the sheet's authorization code goes to the server,
  which exchanges it and revokes the grant at Apple (if Apple stays
  unreachable after one retry, "Delete anyway" deletes without revoking, as
  on the web). A sign-in link in an
  email is never used.
- **Where things are kept.** The session is in the Keychain (this device
  only, not in iCloud Keychain, not in backups). The account's data is in a
  SQLite database and a folder of picture files under Application Support,
  one folder per account, excluded from iCloud and device backups.
- **Leaving the foreground** (§17.4). There is no keep-alive request. When
  the app leaves the foreground it saves at once, an open stroke included,
  and asks the system for background time to finish sending; what is not
  sent stays in the outbox and goes when the app is next in front.
- **Checks for changes** (§17.3): on coming to the front, when the network
  returns, and every 30 s while in front. None in the background.
- **Sign-out** (§17.7) removes more than the web can: the database and the
  picture files, every other file the app wrote (Application Support,
  Caches, Documents, the temporary folder), the session in the Keychain,
  the URL cache and cookies, the web content cache of the formula renderer,
  every setting but the two that stay (Pencil only, language), and the
  pasteboard when what is on it is board content this app copied. Signing in
  to another account also removes any folder a different account left.
- **Replica id** (§16): made when the account's database is first opened on
  the device, stored in it, and removed with it at sign-out — never reused
  across accounts or sign-ins.
- **No import of device-only boards.** The web app offers boards made
  before accounts existed ("Add to my account"); the iPad app never had
  boards without an account.
- **The address of the server** is part of the build (`ios/Config.xcconfig`);
  a build without one shows the page that says so, as the web does.

### Settings, the plan and the purchase on the iPad (§17.8)

Settings, the paywall, read-only boards, export and account deletion are the
web's, with the same texts in English and Swedish. Where the platform
differs:

- **The seller is the App Store.** The paywall sells the two products of the
  subscription group "Altu Draw Plus" with StoreKit, at the App Store's
  prices for the customer's storefront, and offers Restore purchases. It
  never leads to a checkout on the web. Whether the yearly plan's free week
  is offered is the App Store's answer for the Apple Account (the web asks
  the server, `trial_eligible`). "Price incl. VAT." is shown only when the
  App Store storefront is an EU or EEA country.
- **Who has Plus is still the server's answer.** Every transaction is handed
  to the web server, which verifies it and writes the subscription; the app
  reads `get_billing_state` like the web. A purchase made while the server
  could not be reached is handed over again when the app comes to the front.
- **Managing.** A subscription bought in the app: "Manage subscription"
  opens Apple's own list over the app, and "Withdraw from contract" opens
  Apple's refund page (Apple is the seller). A subscription bought on the
  web: the app says where it is managed ("on the web at <host>") and has no
  button or link for it; the operator's withdrawal form is shown only when
  the operator is the seller.
- **Dialogs** sit in the upper part of the window, not in its centre, so
  that the keyboard never covers or moves them.
- **This iPad.** Settings has one section more: the language (English,
  Svenska; the drawing tools are in English) and Pencil only.
- **Export** goes to the system's share sheet (Save to Files, AirDrop, …)
  instead of a download. A board's card menu also has "Export" for that
  board alone.
- **Sign-out with unsent changes** asks "… Export first?" with "Export" and
  "Sign out anyway", as the web; "Export" opens Settings → Export.
- **With billing off** (a self-hosted server) there is no paywall, no
  Subscription section and no request to the App Store.

## iPad-only behaviour not in the spec yet

These belong to the native app and get spec text when their phase starts:

- Backgrounding: how long the app may keep sending after it leaves the foreground (the rule is in §17.4).
- Multitasking: Split View and Slide Over window sizes, Stage Manager resizing.
- Pencil Pro squeeze and barrel roll (squeeze maps to the double-tap action; roll is unused).
- Mac ("Designed for iPad"): not tried.
