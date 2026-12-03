// SPDX-License-Identifier: AGPL-3.0-or-later

// KaTeX for the iPad app (docs/PLAN.md §3): the files the offscreen web view
// loads, copied from the package the web app is built with, so both apps
// render formulas with the same version.
//
//   node ios/katex-sync.mjs           copy katex.min.js, katex.min.css and the woff2 fonts
//   node ios/katex-sync.mjs --check   exit 1 if the copy is missing or of another version
//
// The copy (ios/CanvasEngine/Sources/CanvasLatex/Resources/katex) is not
// committed: it is third-party code (MIT; fonts OFL-1.1, THIRD_PARTY_NOTICES.md)
// and `pnpm install` already pins it. `pnpm ios:generate` runs this.

import { cpSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const source = join(here, "../web/node_modules/katex");
const target = join(here, "CanvasEngine/Sources/CanvasLatex/Resources/katex");

if (!existsSync(join(source, "package.json"))) {
  console.error("katex is not installed: run `pnpm install` at the repository root first");
  process.exit(1);
}
const version = JSON.parse(readFileSync(join(source, "package.json"), "utf8")).version;
const stamp = join(target, "VERSION");
const current = existsSync(stamp) ? readFileSync(stamp, "utf8").trim() : null;

if (process.argv.includes("--check")) {
  if (current !== version) {
    console.error(`KaTeX for iOS is ${current ?? "missing"}, the web app has ${version}: run \`node ios/katex-sync.mjs\``);
    process.exit(1);
  }
  console.log(`KaTeX for iOS: ${version}, as the web app`);
} else {
  rmSync(target, { force: true, recursive: true });
  mkdirSync(join(target, "fonts"), { recursive: true });
  for (const file of ["katex.min.js", "katex.min.css"]) cpSync(join(source, "dist", file), join(target, file));
  // WebKit takes the first format it knows of each @font-face: woff2.
  const fonts = readdirSync(join(source, "dist/fonts")).filter((name) => name.endsWith(".woff2"));
  for (const font of fonts) cpSync(join(source, "dist/fonts", font), join(target, "fonts", font));
  cpSync(join(source, "LICENSE"), join(target, "LICENSE"));
  writeFileSync(stamp, version + "\n");
  console.log(`KaTeX ${version}: 2 files and ${fonts.length} fonts → ${target}`);
}
