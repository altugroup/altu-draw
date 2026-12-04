// SPDX-License-Identifier: AGPL-3.0-or-later

// The on-device math model for "Convert to math" (spec/rebuild-spec.md §9.7):
// pix2text-mfr 1.5 (MIT, https://huggingface.co/breezedeus/pix2text-mfr-1.5)
// at a pinned revision, checked against its SHA-256, plus the ONNX Runtime
// Web files (MIT) from node_modules. The app serves them itself from /math/,
// so recognising handwriting never contacts anyone else.
//
//   node web/math-model.mjs           download the model (≈ 120 MB, once) and copy the runtime
//   node web/math-model.mjs --check   exit 1 if anything is missing or differs
//
// The copy (web/public/math) is not committed: the model is large third-party
// data. `pnpm math:model` runs this.

import { createHash } from "node:crypto";
import { cpSync, existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const target = join(here, "public/math");
const ortSource = join(here, "node_modules/onnxruntime-web/dist");

const MODEL = "breezedeus/pix2text-mfr-1.5";
const REVISION = "1cef9f0bdcd6a4c63df7de1311fb0894593340cc";
const FILES = {
  "encoder_model.onnx": "080a3f660f08bc9ebcacdd96e34be6b6400f8c7e62d7cd0dd8251badc37f610b",
  "decoder_model.onnx": "917deb98e91a0453c5f234f58a0f32f9fb037de8527c7eb4ed394daf9e692f2a",
  "tokenizer.json": "4ffbeb2143e6a38324bb6111b7a8109530d38a076a8439aa5777535f0a32758a",
};
const ORT_FILES = ["ort.wasm.min.mjs", "ort-wasm-simd-threaded.mjs", "ort-wasm-simd-threaded.wasm"];

const sha256 = (bytes) => createHash("sha256").update(bytes).digest("hex");
const check = process.argv.includes("--check");
let problems = 0;

mkdirSync(join(target, "ort"), { recursive: true });
const manifest = { files: {}, model: `${MODEL}@${REVISION}` };

for (const [name, hash] of Object.entries(FILES)) {
  const file = join(target, name);
  if (existsSync(file) && sha256(readFileSync(file)) === hash) {
    manifest.files[name] = { bytes: readFileSync(file).length, sha256: hash };
    continue;
  }
  if (check) {
    console.error(`math model: ${name} is missing or differs`);
    problems += 1;
    continue;
  }
  const url = `https://huggingface.co/${MODEL}/resolve/${REVISION}/${name}`;
  process.stdout.write(`downloading ${name}… `);
  const response = await fetch(url);
  if (!response.ok) throw new Error(`${url}: ${response.status}`);
  const bytes = new Uint8Array(await response.arrayBuffer());
  if (sha256(bytes) !== hash) throw new Error(`${name}: SHA-256 does not match the pinned file`);
  writeFileSync(file, bytes);
  manifest.files[name] = { bytes: bytes.length, sha256: hash };
  console.log(`${(bytes.length / 1e6).toFixed(1)} MB`);
}

if (!existsSync(join(ortSource, "ort.wasm.min.mjs"))) {
  console.error("onnxruntime-web is not installed: run `pnpm install` at the repository root first");
  process.exit(1);
}
for (const name of ORT_FILES) {
  const from = join(ortSource, name);
  const to = join(target, "ort", name);
  const same = existsSync(to) && sha256(readFileSync(to)) === sha256(readFileSync(from));
  if (same) continue;
  if (check) {
    console.error(`math model: ort/${name} is missing or not the installed onnxruntime-web`);
    problems += 1;
  } else cpSync(from, to);
}

if (check) {
  if (problems) process.exit(1);
  console.log(`math model: ${MODEL}@${REVISION.slice(0, 7)} and ONNX Runtime Web are in place`);
} else {
  writeFileSync(join(target, "manifest.json"), `${JSON.stringify(manifest, null, 2)}\n`);
  console.log(`math model ready in ${target}`);
}
