# Altu Draw

An open-source infinite whiteboard for your own notes, with two clients that
look, feel and behave the same:

- a **native iPad app** (Swift, Apple Pencil first), and
- a **web app** (Next.js) for laptops,

on a **Supabase** backend (Postgres + Storage + Auth) that you can also
self-host. The plan and its phases are in [docs/PLAN.md](docs/PLAN.md).

**Status: phase 2** — the web app signs in with an emailed code and saves
to a Supabase account (library, boards, pictures, stickers), with a full
copy on the device for offline work. The iPad app is being built on the same
engine, format and backend (phases 3 onwards in the plan).

## Layout

```
spec/        behaviour spec, platform split, conformance, design tokens, pinned icons
fixtures/    sample boards, shared test vectors, golden renders   (from phase 1)
tools/       codegen (tokens → CSS + Swift, icons → asset catalog), licence headers, API smoke test
supabase/    SQL migrations, row-level security, SQL functions, access-rule tests
web/         Next.js app
ios/         CanvasEngine (Swift package) + the iPad app (XcodeGen project)
selfhost/    docker-compose + guide for self-hosting             (phase 3)
docs/        PLAN.md, DEVELOPMENT.md
```

## Quick start

Needs Node 24, pnpm 11, Docker, and for the iPad app Xcode 26 and
[XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
pnpm install
pnpm codegen          # tokens + icons → web and iOS
pnpm db:start         # local Supabase in Docker
pnpm db:test          # access rules
pnpm web:dev          # http://localhost:3000
pnpm ios:generate && open ios/Canvas.xcodeproj
```

Everything else — tests, ports, the browser checks — is in
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Licence

[AGPL-3.0-or-later](LICENSE). You may use, change and self-host Altu Draw; if you
distribute it, or run a changed copy as a service for others, you must publish
your source under the same licence.

- Contributions need a signed [CLA](CLA.md); see
  [CONTRIBUTING.md](CONTRIBUTING.md).
- The Altu Draw and Altu names and the app icon are not open; see
  [TRADEMARKS.md](TRADEMARKS.md).
- Third-party software and fonts: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
