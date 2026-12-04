# Third-party notices

Altu Draw is licensed under [AGPL-3.0-or-later](LICENSE). It includes or depends
on the third-party software and assets below, each under its own licence.
Versions are the ones in `pnpm-lock.yaml`, `spec/icons/icons.json` and
`ios/` at the time of writing; the lockfiles are authoritative. The licences
below were checked against the `license` field and licence files of the
installed packages on 2026-12-02.

## Shipped in the apps

| Component | Used in | Licence | Source |
|---|---|---|---|
| Hanken Grotesk (font) | web (via `next/font`), iOS (`ios/Canvas/Resources/Fonts/HankenGrotesk.ttf`) | SIL Open Font License 1.1 — full text in `ios/Canvas/Resources/Fonts/HankenGrotesk-OFL.txt` | https://github.com/marcologous/hanken-grotesk |
| lucide icons 1.80.0 | web (`lucide-react`), iOS (`spec/icons/*.svg` → `Icons.xcassets`) | ISC (parts derived from Feather: MIT) | https://lucide.dev |
| KaTeX 0.16.47 | web; iOS (in an offscreen web view; `katex.min.js`, `katex.min.css` and the fonts are copied into the app at build time from the same npm package by `ios/katex-sync.mjs`, not committed) | MIT. The bundled KaTeX fonts (`katex/dist/fonts`) are published by the KaTeX project under SIL OFL 1.1; the package's own `license` field and `LICENSE` file name only MIT | https://katex.org |
| pix2text-mfr 1.5 (math formula recognition model: `encoder_model.onnx`, `decoder_model.onnx`, `tokenizer.json`, revision `1cef9f0`) | web and iOS ("Convert to math"; on the web served from `web/public/math`, fetched and checked by `web/math-model.mjs`; the iPad app downloads the same files on first use and checks their SHA-256; not committed) | MIT, © Breezedeus | https://huggingface.co/breezedeus/pix2text-mfr-1.5 |
| ONNX Runtime Web (`onnxruntime-web` 1.31.1) | web; iOS (in an offscreen web view) — runs the math model in WebAssembly; `ort.wasm.min.mjs` and its `.wasm` are copied to `web/public/math/ort` by `web/math-model.mjs` and into the iPad app by `ios/math-sync.mjs`, from the same npm package, not committed | MIT, © Microsoft | https://onnxruntime.ai |
| Compute Engine (`@cortex-js/compute-engine` 0.204.5), with what its published build includes: `complex.js` 2.4.3 (MIT, © Robert Eisele) and `@arnog/colors` 0.7.3 (MIT) | web ("Autocomplete": loaded on first use); iOS (the same code, bundled with `web/src/app/_lib/board/math/cas.ts` into `cas.js` by `ios/cas-sync.mjs` at build time and run in JavaScriptCore, not committed) | MIT, © 2019 CortexJS | https://cortexjs.io/compute-engine/ |
| pdf.js (`pdfjs-dist` 5.4.296) | web | Apache-2.0, with bundled components under their own licences (see "Bundled inside pdf.js" below) | https://mozilla.github.io/pdf.js/ |
| React, React DOM 19.3.1 | web | MIT | https://react.dev |
| Next.js 16.4.6 | web | MIT | https://nextjs.org |
| Packages Next.js brings into the web build or server: `@swc/helpers` (Apache-2.0), `styled-jsx`, `postcss`, `nanoid`, `@next/env`, `client-only` (MIT), `picocolors` (ISC), `source-map-js` (BSD-3-Clause), `tslib` (0BSD) | web | as listed | see each package |
| Browser data Next.js loads on the server: `caniuse-lite` 1.0.30001828 (data from caniuse.com) and `baseline-browser-mapping` 2.11.39 | web server (in the Docker image's `node_modules`; not in the JavaScript sent to browsers) | CC-BY-4.0; Apache-2.0 | https://github.com/browserslist/caniuse-lite, https://github.com/web-platform-dx/baseline-browser-mapping |
| `server-only` 0.0.1 | web (build-time marker) | MIT | https://www.npmjs.com/package/server-only |
| GRDB.swift 7.12.1 | iOS (Swift package `ios/CanvasEngine`, module `CanvasStore`: the account's SQLite database on the device; pinned in `ios/CanvasEngine/Package.resolved`). It uses the SQLite that ships with iPadOS (public domain); no SQLite is bundled | MIT, © 2015–2025 Gwendal Roué | https://github.com/groue/GRDB.swift |

Nothing in the iPad app is under a copyleft licence.

## Server side only: sharp and libvips (LGPL)

| Component | Licence | Source |
|---|---|---|
| `sharp` 0.35.5 and its platform package `@img/sharp-<platform>` | Apache-2.0 | https://github.com/lovell/sharp |
| `@img/colour` 1.1.0 | MIT | https://github.com/lovell/colour |
| `detect-libc` 2.1.2 | Apache-2.0 | https://github.com/lovell/detect-libc |
| `semver` 7.8.6 | ISC | https://github.com/npm/node-semver |
| **libvips and its bundled libraries**, as the prebuilt `@img/sharp-libvips-<platform>` 1.3.4 (in the Docker image: `@img/sharp-libvips-linuxmusl-<arch>`, libvips 8.18.7) | **LGPL-3.0-or-later** | https://github.com/lovell/sharp-libvips |

How it gets here: Altu Draw does not depend on these directly. `web/package.json`
depends on `next` 16.4.6; `next` lists `sharp` 0.35.5 as an **optional
dependency**; `sharp` lists the `@img/sharp-<platform>` and
`@img/sharp-libvips-<platform>` packages for the installing machine as
optional dependencies (see `pnpm-lock.yaml`). Next.js loads `sharp` on the
server for its image optimiser. Altu Draw does not use `next/image`, so the
library is installed but not called by our code.

It is never part of the iPad app or of the JavaScript sent to browsers. It
**is** part of what is distributed in one place: the web app's Docker image
(`web/Dockerfile`). Next.js copies `sharp` into its standalone server
output, and the image is that output. Checked in the image built on
2026-12-02 (linux/arm64), under `/app/node_modules/.pnpm/`:

- `sharp` 0.35.5 and `@img/sharp-linuxmusl-arm64` 0.35.5 (Apache-2.0);
- `@img/sharp-libvips-linuxmusl-arm64` 1.3.4, which is
  `lib/libvips-cpp.so.8.18.7` (LGPL-3.0-or-later);
- `@img/colour` 1.1.0, `detect-libc` 2.1.2, `semver` 7.8.6.

An image built for amd64 has the `linuxmusl-x64` packages instead. **Whoever
publishes or passes on that image distributes these binaries**, and must
then ship this notice and the LGPL text with it and offer the corresponding
source of the LGPL libraries. The upstream source and build scripts for the
exact binaries are at https://github.com/lovell/sharp-libvips (tag
`v1.3.4`). The library is a separate shared object that `sharp` loads at run
time, so it can be replaced with a modified build. Someone who only builds
and runs the image on their own server (the default in `selfhost/`)
distributes nothing.

The prebuilt libvips package contains, according to its own `README.md`:
under LGPL (LGPLv3, via the "any later version" clause of LGPLv2/2.1):
libvips, glib, fribidi, libexif, libheif, librsvg, pango, proxy-libintl;
under MPL-1.1: cairo; under MIT: cgif, expat, harfbuzz, lcms, libffi,
libnsgif, libultrahdr, libxml2, pixman; under BSD-style licences: aom
(BSD-2-Clause plus the Alliance for Open Media Patent License 1.0),
fontconfig, freetype (FreeType License), highway, libarchive,
libimagequant, libpng, libtiff, libwebp; under zlib / IJG / BSD-3-Clause:
mozjpeg, zlib-ng. The authoritative list for a given platform is the
`README.md` inside that platform's `@img/sharp-libvips-*` package.

## The web app's Docker image

`web/Dockerfile` builds an image that contains, besides the web app itself
and the packages named above (compiled into the server's JavaScript, or
under `/app/node_modules`; sharp and libvips as described above):

| Component | Licence | Source |
|---|---|---|
| Node.js 24.23.0 (the `node` binary only; no npm, yarn or corepack), with the libraries built into it: V8, libuv, OpenSSL, ICU, zlib, llhttp, nghttp2, c-ares, simdjson, Undici and others | MIT for Node.js; each built-in library under its own licence, all listed in Node's `LICENSE` file | https://github.com/nodejs/node/blob/v24.23.0/LICENSE |
| Alpine Linux 3.24.4 base image | each package under its own licence (below) | https://alpinelinux.org, package sources: https://gitlab.alpinelinux.org/alpine/aports (branch `3.24-stable`) |
| — `musl` 1.2.6 (the C library), `musl-utils` | MIT (`musl-utils`: MIT, BSD-2-Clause, GPL-2.0-or-later) | https://musl.libc.org |
| — `busybox` 1.37.0 (the shell and basic commands), `ssl_client` | **GPL-2.0-only** | https://busybox.net |
| — `libstdc++`, `libgcc` 15.2.0 (GCC's run-time libraries, which `node` needs) | GPL-3.0-or-later with the GCC Runtime Library Exception 3.1 (Alpine's package data says `GPL-2.0-or-later AND LGPL-2.1-or-later`) | https://gcc.gnu.org |
| — `apk-tools`, `libapk`, `alpine-baselayout`, `scanelf` | GPL-2.0-only | https://gitlab.alpinelinux.org/alpine |
| — `libcrypto3`, `libssl3` (OpenSSL 3.5.9) | Apache-2.0 | https://www.openssl.org |
| — `zlib` 1.3.2; `ca-certificates-bundle`; `alpine-keys`, `alpine-release` | Zlib; MPL-2.0 and MIT; MIT | see each package |

Versions are those of the image built on 2026-12-02 from the base images
pinned by digest in `web/Dockerfile` (`apk info -v` inside the image lists
them). The GPL programs are unmodified Alpine packages; whoever publishes
the image passes them on and must offer their source as the GPL asks (the
aports tree above has the build recipe and source address of each).

The image carries this file and the AGPL text at `/app/THIRD_PARTY_NOTICES.md`
and `/app/LICENSE`, and next to each package under `/app/node_modules` the
licence file that package ships. Two texts are **not** in the image and
must be added by whoever publishes it:

- Node's own `LICENSE` file (the official Node image has none to copy); the
  link above is the text for this version.
- The LGPL-3.0 text. The prebuilt libvips package ships no licence file,
  only its `README.md` (which lists the libraries inside it and is in the
  image): https://www.gnu.org/licenses/lgpl-3.0.txt

## The self-host kit (`selfhost/`)

`selfhost/docker-compose.yml`, `selfhost/volumes/kong/` (`kong.yml`,
`kong-entrypoint.sh`) and `selfhost/volumes/db/` (`roles.sql`, `jwt.sql`)
are adapted from Supabase's Docker self-host kit
(https://github.com/supabase/supabase, directory `docker/`, release of
2026-11-30), which is licensed under Apache-2.0, Copyright Supabase, Inc.
and contributors. They were changed for Altu Draw: services the product
does not use were removed, the web app and Caddy were added, and settings
were changed; the files say so at the top. The kit starts container images
that it pulls from their publishers (Supabase, Kong, PostgREST, Caddy,
Mailpit); those images are not redistributed by us and each carries its own
licences.

## Server side only: billing, mail and account routes

Used by the web server's routes (`web/src/app/api/**`, `web/src/server/**`);
none of it is in the JavaScript sent to browsers or in the iPad app. In the
Docker image it is compiled into the server's JavaScript
(`/app/web/.next/server`).

| Component | Licence | Source |
|---|---|---|
| `@apple/app-store-server-library` 3.1.0 (verifies App Store signed transactions and notifications) | MIT | https://github.com/apple/app-store-server-library-node |
| Packages it brings in: `jsrsasign` 11.1.5, `jsonwebtoken` 9.0.3, `jws` 4.0.1, `jwa` 2.0.1, `base64url` 3.0.1, `node-fetch` 2.7.0, `whatwg-url` 5.0.0, `tr46` 0.0.3, `ms` 2.1.3, `safe-buffer` 5.2.1, `form-data` 4.0.6 and its helpers, the `lodash.*` single-function packages (MIT); `ecdsa-sig-formatter` 1.0.11 (Apache-2.0); `buffer-equal-constant-time` 1.0.1 (BSD-3-Clause); `semver` 7.8.6 (ISC); `webidl-conversions` 3.0.1 (BSD-2-Clause) | as listed | see each package |
| Apple Root CA - G3 (the certificate App Store signatures chain to), embedded in `web/src/server/apple/certs/roots.ts` | a public root certificate published by Apple for this purpose | https://www.apple.com/certificateauthority/ |
| `nodemailer` 10.6.2 (sends the withdrawal receipt and the renewal reminder) | MIT-0 | https://nodemailer.com |
| `@supabase/supabase-js` 2.120.0 and its `@supabase/*` packages (also in the browser bundle) | MIT | https://github.com/supabase/supabase-js |

## Bundled inside pdf.js

`pdfjs-dist` 5.4.296 carries these components with their own licence files:

| Component | Licence | Licence file in `pdfjs-dist/` |
|---|---|---|
| OpenJPEG (JPEG 2000 decoder, WebAssembly) | BSD-2-Clause | `wasm/LICENSE_OPENJPEG`, `wasm/LICENSE_PDFJS_OPENJPEG` |
| qcms (colour management, WebAssembly) | MIT; Mozilla's wrapper BSD-style | `wasm/LICENSE_QCMS`, `wasm/LICENSE_PDFJS_QCMS` |
| Liberation fonts | SIL OFL 1.1 | `standard_fonts/LICENSE_LIBERATION` |
| Foxit fonts (PDFium) | BSD-3-Clause | `standard_fonts/LICENSE_FOXIT` |
| Adobe CMaps | BSD-3-Clause | `cmaps/LICENSE` |
| ICC colour profiles | CC0-1.0 | `iccs/LICENSE` |

Any of these that the web app serves must have its licence file served or
listed with it.

## Used to build and test, not shipped

| Component | Licence |
|---|---|
| TypeScript 5.9.2 | Apache-2.0 |
| Supabase CLI (`supabase` 2.122.1) | MIT |
| The local Supabase stack and the container images the self-host kit starts (pulled from upstream, not redistributed by us) | Apache-2.0 and others, per component |
| lucide-static 1.80.0 (source of the pinned SVGs) | ISC |
| playwright-core 1.65.1 | Apache-2.0 |
| vitest 5.1.2, vite 8.4.0 | MIT |
| esbuild 0.28.2 (bundles the iPad's `cas.js`, `ios/cas-sync.mjs`) | MIT |
| XcodeGen | MIT |
| pgTAP | PostgreSQL License |

## Licence texts

### lucide

Verbatim from `lucide-static@1.80.0/LICENSE`:

```
ISC License

Copyright (c) 2026 Lucide Icons and Contributors

Permission to use, copy, modify, and/or distribute this software for any
purpose with or without fee is hereby granted, provided that the above
copyright notice and this permission notice appear in all copies.

THE SOFTWARE IS PROVIDED "AS IS" AND THE AUTHOR DISCLAIMS ALL WARRANTIES
WITH REGARD TO THIS SOFTWARE INCLUDING ALL IMPLIED WARRANTIES OF
MERCHANTABILITY AND FITNESS. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR
ANY SPECIAL, DIRECT, INDIRECT, OR CONSEQUENTIAL DAMAGES OR ANY DAMAGES
WHATSOEVER RESULTING FROM LOSS OF USE, DATA OR PROFITS, WHETHER IN AN
ACTION OF CONTRACT, NEGLIGENCE OR OTHER TORTIOUS ACTION, ARISING OUT OF
OR IN CONNECTION WITH THE USE OR PERFORMANCE OF THIS SOFTWARE.

---

The following Lucide icons are derived from the Feather project:

airplay, alert-circle, alert-octagon, alert-triangle, aperture, arrow-down-circle, arrow-down-left, arrow-down-right, arrow-down, arrow-left-circle, arrow-left, arrow-right-circle, arrow-right, arrow-up-circle, arrow-up-left, arrow-up-right, arrow-up, at-sign, calendar, cast, check, chevron-down, chevron-left, chevron-right, chevron-up, chevrons-down, chevrons-left, chevrons-right, chevrons-up, circle, clipboard, clock, code, columns, command, compass, corner-down-left, corner-down-right, corner-left-down, corner-left-up, corner-right-down, corner-right-up, corner-up-left, corner-up-right, crosshair, database, divide-circle, divide-square, dollar-sign, download, external-link, feather, frown, hash, headphones, help-circle, info, italic, key, layout, life-buoy, link-2, link, loader, lock, log-in, log-out, maximize, meh, minimize, minimize-2, minus-circle, minus-square, minus, monitor, moon, more-horizontal, more-vertical, move, music, navigation-2, navigation, octagon, pause-circle, percent, plus-circle, plus-square, plus, power, radio, rss, search, server, share, shopping-bag, sidebar, smartphone, smile, square, table-2, tablet, target, terminal, trash-2, trash, triangle, tv, type, upload, x-circle, x-octagon, x-square, x, zoom-in, zoom-out

The MIT License (MIT) (for the icons listed above)

Copyright (c) 2013-present Cole Bemis

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

### Hanken Grotesk — SIL Open Font License 1.1

Copyright 2021 The Hanken Grotesk Project Authors
(https://github.com/marcologous/hanken-grotesk). The full licence text is
shipped next to the font file: `ios/Canvas/Resources/Fonts/HankenGrotesk-OFL.txt`.

### MIT and Apache-2.0 components

The MIT and Apache-2.0 licence texts and the copyright notices of KaTeX,
the Compute Engine (also copied beside the iPad's `cas.js` as `LICENSE`), pdf.js, React, Next.js and the other packages are included in each package
under `node_modules/<package>/LICENSE` after `pnpm install`. GRDB.swift's is in
its checkout (`ios/CanvasEngine/.build/checkouts/GRDB.swift/LICENSE`, or
Xcode's `SourcePackages/checkouts`) after the package is resolved. A full,
generated notices file for release builds is added with the first release
(phase 2 for the web app, phase 8 for the iPad app).
