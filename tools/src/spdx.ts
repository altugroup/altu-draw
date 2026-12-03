// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Adds, or with --check verifies, the licence line at the top of every source
 * file (docs/PLAN.md §8):
 *
 *   SPDX-License-Identifier: AGPL-3.0-or-later
 *
 * Files come from git (tracked plus untracked, minus .gitignore), so build
 * output and node_modules are never touched. Third-party files keep their
 * own licence and are skipped: the lucide SVGs and the bundled font.
 *
 *   node src/spdx.ts           add the line where it is missing
 *   node src/spdx.ts --check   list files without it and exit 1
 */

import { execFileSync } from "node:child_process";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { basename, dirname, extname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
const CHECK = process.argv.includes("--check");
const ID = "SPDX-License-Identifier: AGPL-3.0-or-later";

type Style = (id: string) => string;
const slashes: Style = (id) => `// ${id}`;
const block: Style = (id) => `/* ${id} */`;
const dashes: Style = (id) => `-- ${id}`;
const hash: Style = (id) => `# ${id}`;
const xml: Style = (id) => `<!-- ${id} -->`;

const BY_EXTENSION: Record<string, Style> = {
  ".ts": slashes, ".tsx": slashes, ".js": slashes, ".mjs": slashes, ".cjs": slashes,
  ".swift": slashes, ".xcconfig": slashes,
  ".css": block,
  ".sql": dashes,
  ".yml": hash, ".yaml": hash, ".toml": hash, ".sh": hash,
  ".plist": xml,
};
const BY_NAME: Record<string, Style> = { Dockerfile: hash, ".dockerignore": hash, ".gitignore": hash };

/** Not ours, or not a file a comment can go in. */
const SKIP = [
  /^pnpm-lock\.yaml$/,
  /^spec\/icons\//,                 // lucide, ISC
  /\.xcassets\//,                   // generated from lucide + JSON
  /^ios\/Canvas\/Resources\/Fonts\//, // Hanken Grotesk, OFL-1.1
  /(^|\/)next-env\.d\.ts$/,
];

/** Lines that must stay first; the licence line goes right after them. */
const KEEP_FIRST = [/^#!/, /^\/\/ swift-tools-version:/, /^<\?xml /, /^<!DOCTYPE /];

function styleFor(file: string): Style | null {
  if (SKIP.some((pattern) => pattern.test(file))) return null;
  return BY_NAME[basename(file)] ?? BY_EXTENSION[extname(file)] ?? null;
}

function listFiles(): string[] {
  const out = execFileSync("git", ["ls-files", "-z", "--cached", "--others", "--exclude-standard"], {
    cwd: ROOT,
    encoding: "utf8",
    maxBuffer: 64 * 1024 * 1024,
  });
  return out.split("\0").filter((file) => file && existsSync(join(ROOT, file)));
}

const missing: string[] = [];
let checked = 0;

for (const file of listFiles()) {
  const style = styleFor(file);
  if (!style) continue;
  checked += 1;
  const path = join(ROOT, file);
  const text = readFileSync(path, "utf8");
  const lines = text.split("\n");
  if (lines.slice(0, 6).some((line) => line.includes(ID))) continue;

  missing.push(file);
  if (CHECK) continue;

  let at = 0;
  while (at < lines.length && KEEP_FIRST.some((pattern) => pattern.test(lines[at]))) at += 1;
  const header = [style(ID)];
  // A blank line between the header and code, unless a comment follows.
  if (lines[at] !== undefined && lines[at].trim() !== "") header.push("");
  lines.splice(at, 0, ...header);
  writeFileSync(path, lines.join("\n"));
}

if (CHECK) {
  for (const file of missing) console.error(`no SPDX line: ${file}`);
  if (missing.length > 0) {
    console.error(`\nspdx:check failed: ${missing.length} of ${checked} source files lack "${ID}". Run \`pnpm spdx\`.`);
    process.exit(1);
  }
  console.log(`spdx:check ok: all ${checked} source files carry "${ID}".`);
} else {
  console.log(`spdx: ${checked} source files checked, ${missing.length} headers added.`);
  for (const file of missing) console.log(`  + ${file}`);
}
