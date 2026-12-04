// SPDX-License-Identifier: AGPL-3.0-or-later

// The computer algebra for the iPad's "Autocomplete" (spec/rebuild-spec.md
// §9.7): the web app's own code (web/src/app/_lib/board/math/cas.ts) with
// the Compute Engine it uses, bundled into one script that the app runs in
// JavaScriptCore. Both apps therefore offer the same results.
//
//   node ios/cas-sync.mjs           bundle cas.js
//   node ios/cas-sync.mjs --check   exit 1 if the bundle is missing or was made from other sources
//
// The bundle (ios/CanvasEngine/Sources/CanvasCas/Resources/cas) is not
// committed: it is built from committed code and a package `pnpm install`
// pins (MIT, THIRD_PARTY_NOTICES.md). `pnpm ios:generate` runs this.

import { createHash } from "node:crypto";
import { cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { createRequire } from "node:module";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const web = join(here, "../web");
const target = join(here, "CanvasEngine/Sources/CanvasCas/Resources/cas");
const entry = join(web, "src/app/_lib/board/math/cas.jsc.ts");
const sources = [entry, join(web, "src/app/_lib/board/math/cas.ts"), join(web, "src/app/_lib/board/math/autocomplete.ts")];
const enginePackage = join(web, "node_modules/@cortex-js/compute-engine/package.json");

if (!existsSync(enginePackage)) {
  console.error("@cortex-js/compute-engine is not installed: run `pnpm install` at the repository root first");
  process.exit(1);
}
const engineVersion = JSON.parse(readFileSync(enginePackage, "utf8")).version;
// What the bundle is made from: the engine's version and our sources.
const hash = createHash("sha256");
hash.update(engineVersion);
for (const file of sources) hash.update(readFileSync(file));
const stamp = `${engineVersion} ${hash.digest("hex").slice(0, 16)}`;
const stampFile = join(target, "VERSION");
const current = existsSync(stampFile) ? readFileSync(stampFile, "utf8").trim() : null;

if (process.argv.includes("--check")) {
  if (current !== stamp) {
    console.error(`The iPad's math engine is ${current ?? "missing"}, the web app's is ${stamp}: run \`node ios/cas-sync.mjs\``);
    process.exit(1);
  }
  console.log(`Math engine for iOS: ${stamp}, as the web app`);
} else {
  const esbuild = createRequire(join(web, "package.json"))("esbuild");
  rmSync(target, { force: true, recursive: true });
  mkdirSync(target, { recursive: true });
  esbuild.buildSync({
    bundle: true,
    entryPoints: [entry],
    format: "iife",
    legalComments: "eof",
    minify: true,
    outfile: join(target, "cas.js"),
    // JavaScriptCore of iPadOS 17, the app's minimum.
    target: "safari17",
  });
  cpSync(join(dirname(enginePackage), "LICENSE"), join(target, "LICENSE"));
  writeFileSync(stampFile, stamp + "\n");
  console.log(`Compute Engine ${engineVersion} with cas.ts → ${join(target, "cas.js")}`);
}
