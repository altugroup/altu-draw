// SPDX-License-Identifier: AGPL-3.0-or-later

// ONNX Runtime Web for the iPad's "Convert to math" (spec/rebuild-spec.md
// §9.7): the files the offscreen web view loads, copied from the package the
// web app is built with, so both apps run the math model with the same
// runtime. The model itself is not bundled: the app downloads it on first
// use (ios/CanvasEngine/Sources/CanvasMath/MathModel.swift).
//
//   node ios/math-sync.mjs           copy ort.wasm.min.mjs and its WebAssembly
//   node ios/math-sync.mjs --check   exit 1 if the copy is missing or of another version
//
// The copy (ios/CanvasEngine/Sources/CanvasMath/Resources/ort) is not
// committed: it is third-party code (MIT, THIRD_PARTY_NOTICES.md) and
// `pnpm install` already pins it. `pnpm ios:generate` runs this.

import { cpSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const source = join(here, "../web/node_modules/onnxruntime-web");
const target = join(here, "CanvasEngine/Sources/CanvasMath/Resources/ort");
const FILES = ["ort.wasm.min.mjs", "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm"];

if (!existsSync(join(source, "package.json"))) {
  console.error("onnxruntime-web is not installed: run `pnpm install` at the repository root first");
  process.exit(1);
}
const version = JSON.parse(readFileSync(join(source, "package.json"), "utf8")).version;
const stamp = join(target, "VERSION");
const current = existsSync(stamp) ? readFileSync(stamp, "utf8").trim() : null;

if (process.argv.includes("--check")) {
  if (current !== version) {
    console.error(`ONNX Runtime Web for iOS is ${current ?? "missing"}, the web app has ${version}: run \`node ios/math-sync.mjs\``);
    process.exit(1);
  }
  console.log(`ONNX Runtime Web for iOS: ${version}, as the web app`);
} else {
  rmSync(target, { force: true, recursive: true });
  mkdirSync(target, { recursive: true });
  for (const file of FILES) cpSync(join(source, "dist", file), join(target, file));
  writeFileSync(stamp, `${version}\n`);
  console.log(`ONNX Runtime Web ${version} copied for iOS`);
}
