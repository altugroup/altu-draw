# Altu Draw apps: native iPad (Swift) + web (Next.js) on Supabase

Product name: Altu Draw (working name was Canvas)

Status, 2026-12-02: phases 0–7 built and tested locally and in the simulator (web, billing, self-host kit, the whole iPad app). Phase 8 (real iPad, TestFlight, submission) not started. Hosted service: Supabase Cloud project and draw.altu.se exist, app routes not deployed yet.

Altu Draw is an open-source infinite whiteboard for your own notes. It has two
clients that look, feel and behave the same:

- **iPad app** in Swift, shipped through the App Store.
- **Web app** in Next.js for laptops, hosted on Vercel. It grows from
  `../altu-canvas-rebuild` (127/131 spec items done, 319/319 browser checks
  passing).

**Backend:** Supabase Postgres (SQL only) for boards and the library, and
Supabase Storage for images and PDF pages. Sign-in uses Supabase accounts.
There are no Edge Functions, no sync codes and no device-to-device sync.
Until issue #11 there is no Realtime and no live collaboration: it is a
personal notes app. Issue #11 adds shared boards and folders (Plus) with Supabase
Realtime as the live transport, behind an interface, while Postgres stays
the source of truth; see [spec/collaboration.md](../spec/collaboration.md)
(phase 0: specified, not built).

**Hosting**

| Version | Web | Backend | iPad |
|---|---|---|---|
| Ours (hosted) | Vercel | Supabase Cloud | App Store build, fixed to our Supabase project |
| Self-hosted (open source) | Docker image on your own server (e.g. Proxmox) | Self-hosted Supabase (Docker) on the same server | Built from source with your server's address |

Both run the same code and the same SQL migrations; only the address and key
change. The App Store and Vercel builds have no server setting.

---

## 1. Drawing on the iPad: Swift + UIKit, not PencilKit's canvas

PencilKit's canvas draws its own ink: pressure-varying widths, smoothing, its
own tool picker, and no highlighter beneath the ink or snapped shapes. The web can't reproduce
that, so the iPad app uses the same UIKit building blocks PencilKit uses:

| Need | UIKit API |
|---|---|
| Low-latency samples | `UITouch` + `coalescedTouches(for:)` + `predictedTouches(for:)` |
| Pencil vs finger (palm rejection, Pencil-only mode) | `touch.type == .pencil` |
| Pencil double-tap / squeeze (spec §8.2) | `UIPencilInteraction` |
| Brush hover preview (spec §6.6) | `UIHoverGestureRecognizer` |
| Drawing | Core Graphics, mirroring the web's canvas 2D calls one to one |

Safari's `<canvas>` runs on Core Graphics too, so the iPad app and Safari
draw near-identical ink from the same calls. Strokes have one width each
(no pressure), as today.

## 2. Keeping the two apps the same

One monorepo:

```
altu-canvas-apps/
  spec/            behaviour spec, board format, design tokens, pinned icons
  fixtures/        sample boards, JSON test vectors, golden renders
  tools/           codegen: tokens → CSS + Swift; icons → asset catalog
  supabase/        SQL migrations, row-level security, SQL functions
  web/             Next.js app (Vercel; Dockerfile for self-hosting)
  ios/             Xcode project (SwiftUI shell, UIKit canvas)
  selfhost/        docker-compose + guide: Supabase + web on Proxmox
```

What keeps them in step:

1. **Generated tokens:** colours, sizes, radii, shadows and durations come
   from `spec/tokens.json`, never typed by hand.
2. **Same font and icons:** Hanken Grotesk is bundled, and the lucide SVGs
   are pinned to one version.
3. **Shared logic tests:** JSON input → expected output for geometry,
   hit-testing, hold-to-snap, the eraser, selection, undo, merging and the
   codec. Vitest (web) and XCTest (iOS) run the same files.
4. **Golden renders:** each sample board is rendered by both apps and
   compared within a small tolerance.
5. **Behaviour scenarios:** each of the 319 Playwright checks gets an
   XCUITest twin. The conformance doc has a web column and an iOS column.
6. **Mirrored names:** Swift files and functions keep the TypeScript names.

Rule: spec and tests change first, then both apps, in the same PR.

## 3. What each app is built from

**Web:** copy `altu-canvas-rebuild`, then:

- remove `peer-mesh.ts`, `archive-link.ts`, `/api/sync`, `/api/archive/*`,
  `_lib/server/archive.ts`, the sync button and panel, and `deploy/`
  (replaced by `selfhost/`);
- add the board codec, the Supabase store, sign-in and blob images;
- configure it through `NEXT_PUBLIC_SUPABASE_URL` and
  `NEXT_PUBLIC_SUPABASE_ANON_KEY`, set in Vercel or in the self-host `.env`.

**iPad:** SwiftUI app, iPadOS 17+.

| Part | Built with |
|---|---|
| Library, toolbar, menus, notices, sticker drawer, sign-in | SwiftUI, styled from the tokens |
| Board surface | One UIKit view: touches, gestures, Core Graphics layers |
| Engine | Swift port of the pure TypeScript (~6k lines) |
| Text boxes | `UITextView` while editing |
| LaTeX | KaTeX in an offscreen `WKWebView`, snapshotted and cached, so it matches the web |
| PDF / images | PDFKit (pages at 1600 px) / ImageIO |
| Local copy and offline queue | SQLite (GRDB) |
| Keyboard shortcuts | `UIKeyCommand`, same keys as spec §15 |
| Server address | `Config.xcconfig`: ours in the App Store build; self-hosters set their own |

It also runs on Apple-silicon Macs as "Designed for iPad".

## 4. Compact board format

The format is binary and version-tagged, identical on both platforms, with
sample files both codecs must round-trip byte for byte.

- **Integers:** varints for everything; zigzag deltas for coordinates.
- **Ids:** 8 random bytes instead of 36-character UUIDs.
- **Colours:** a 1-byte palette index; RGBA only for custom colours.
- **Opacity:** 1 byte.
- **Coordinates:** each stroke stores its own precision, picked from the zoom
  it was drawn at (one step ≤ 1/8 screen pixel), so it stays sharp up to
  1024× zoom. This comes to about 2 bytes per point, against about 30 in
  today's JSON.
- **Compression:** the whole body is compressed with raw DEFLATE, built into
  both platforms. Postgres would otherwise compress it again, so those
  columns are set `STORAGE EXTERNAL`.
- **Images and PDF pages:** downscaled to at most 1600 px and saved as JPEG
  (PNG only with transparency). Each file is stored once in Supabase Storage,
  named by its content hash; boards hold only the hash, size and placement.
  Files never change, so clients cache them on the device forever and
  download each one at most once per device.

Rough size: a page of handwriting goes from ~2–3 MB (JSON) to ~100–200 KB.

## 5. Supabase

### Tables (owner-only row-level security on all of them)

| Table | Holds |
|---|---|
| `library_nodes` | Folders and canvases: parent, kind, name, sort order, deleted flag |
| `boards` | One row per canvas: compacted snapshot, `snapshot_seq`, `head_seq` |
| `board_patches` | Small changes since the snapshot: `(board_id, seq)` → encoded body |
| `board_files` | Which image files each board uses: `(board_id, hash)`, for cleanup |
| `stickers` | Per-account stickers (today they are per device) |

### Image files (Supabase Storage)

- **Bucket:** a private bucket `files`, one file per image at
  `{user id}/{hash}.jpg` or `.png`.
- **Access:** storage policies allow each user only their own folder
  (`(storage.foldername(name))[1] = auth.uid()::text`).
- **Upload:** hash the processed image, then upload with `upsert: false`. If
  the file already exists (a 409 response), it's the same image, so nothing
  more to do.
- **Download:** an authenticated download (or a short-lived signed URL),
  saved into the device cache by hash. Files are sent with long
  `Cache-Control` headers because their content never changes.
- **Cleanup:** when a board is deleted or compacted, the client lists its
  files that no board uses any more (one SQL query on `board_files`) and
  deletes them through the Storage API. Storage's own record rows are never
  edited directly.
- **Self-hosted:** Supabase's self-host stack includes the same Storage
  service, saving to local disk or any S3-compatible store.

### How data moves

- **Open:** read the snapshot plus the patches after it; merge per item,
  last writer wins (the existing `lww.ts`).
- **Save:** about 1.5 s after the last edit, and at once when leaving or
  backgrounding. One save is one patch holding only the changed items.
- **Order:** the SQL function `append_patch` numbers patches under a row
  lock, so readers never miss a late commit.
- **Other devices' changes:** check for new patches when a board opens, when
  the app or tab comes back to the front, and every ~30 s while a board is
  open and visible. The check is one indexed query that usually returns
  nothing. That's enough for one person moving between iPad and laptop.
- **Compaction:** past ~100 patches or ~64 KB of them, the client calls the
  SQL function `compact_board`. In one transaction it writes a new snapshot
  and deletes the folded patches.
- **Offline:** local copy plus an outbox of unsent patches on both clients
  (SQLite on iOS, IndexedDB on the web).

### Accounts

Supabase Auth with email one-time codes on both clients. Sign in with Apple
can come later.

## 6. Self-hosting (open source)

- `selfhost/docker-compose.yml` runs Supabase's own self-host stack plus the
  web app's Docker image. It fits one Proxmox VM or LXC container.
- `selfhost/README.md` covers: start it, apply `supabase/migrations`, set the
  `.env`, configure email for sign-in codes (SMTP), take backups
  (`pg_dump`), and build the iPad app with your server address.
- The App Store build and our Vercel deployment are fixed to our Supabase
  project, with no server setting.
- Releases are tested against both setups, so self-hosting keeps working.

## 7. Phases

| # | Phase | Done when |
|---|---|---|
| 0 | Repo skeleton, licence files + CLA bot (§8), spec moved and split by platform, tokens + codegen, Supabase dev project + migrations | Tokens generate into both apps; schema applied; access rules tested |
| 1 | Board format: spec, TypeScript codec, test vectors, sample boards | Every sample round-trips; sizes as in §4 |
| 2 | Web on Supabase: store, sign-in, blobs, change checks, compaction, offline outbox; old sync and `deploy/` removed; Vercel deployment | Edits on one browser show on another after a focus or ≤30 s; existing Playwright suites green; live on Vercel |
| 3 | Self-host kit: compose file, guide, web Docker image | Fresh install on a Proxmox VM works end to end with the web app |
| 4 | iOS skeleton: SwiftUI app, Swift codec, Core Graphics renderer | Samples pass the codec tests and render within the golden tolerance |
| 5 | iOS drawing: camera, pen/neon/eraser, shapes, hold-to-snap, undo, palm rejection, Pencil-only, double-tap | Drawing tests and XCUITests pass in the simulator; first real-iPad check |
| 6 | iOS content: text + LaTeX, select, fill, clipboard, images/PDF, layers, stickers | Matching XCUITests pass |
| 7 | iOS shell: toolbar, menus, notices, library, keyboard, sign-in, offline outbox, sync with Supabase | Screen-by-screen comparison with the web matches; boards move between iPad and web |
| 8 | Real-iPad parity pass (spec §21), TestFlight, App Store submission | Conformance doc all ✅ in both columns |

**Testing on this Mac:** Xcode 26.6 and the iPad simulators are installed.
They cover layout, touch, keyboard, the library and sync. Pencil behaviour
(palm, double-tap, hover, latency) needs a real iPad in phases 5 and 8.

## 8. Licence

**AGPL-3.0-or-later**, with a contributor licence agreement (CLA).

- **Why AGPL:** anyone may use, change and self-host Altu Draw. Anyone who
  distributes it, or runs a changed copy as a hosted service, must publish
  their source under AGPL. Most open-source notes apps do the same (Logseq,
  Standard Notes, AppFlowy, Trilium, SiYuan, Joplin).
- **Why a CLA:** Apple's App Store terms conflict with the GPL family. We can
  still ship our own build because we hold the rights to the code. The CLA
  keeps that true for outside contributions: contributors keep their
  copyright but give us the right to also release their code under other
  terms, which covers the App Store build. Signal does the same.
- **Trademark:** the code is open, but the "Altu Draw"/Altu name and the app
  icon are not. Forks must use their own name and icon.

Files added in phase 0:

| File | Holds |
|---|---|
| `LICENSE` | The full AGPL-3.0 text |
| `CLA.md` | The contributor agreement (based on a standard template such as Apache's individual CLA) |
| `CONTRIBUTING.md` | How to contribute; signing the CLA once, through the CLA Assistant bot on GitHub |
| `TRADEMARKS.md` | What the name and icon may and may not be used for |
| `THIRD_PARTY_NOTICES.md` | KaTeX (MIT), lucide (ISC), pdf.js (Apache-2.0), GRDB (MIT), Hanken Grotesk (OFL-1.1) |
| Source headers | `SPDX-License-Identifier: AGPL-3.0-or-later` in every source file |

The web app adds a "Source code" link in its menu, because AGPL requires
users of a hosted copy to be offered the source. The iPad app's About
screen links to the repo too.

Have a lawyer check the CLA wording before the repo goes public.

## 9. Open decisions

1. **Supabase for development:** a hosted dev project (simplest), or the
   Supabase CLI with Docker locally (also what self-hosters use).
