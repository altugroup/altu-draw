// SPDX-License-Identifier: AGPL-3.0-or-later

// Run after `next build`: fails when a client bundle (.next/static) names a
// server secret (engineering checklist D4). Usage, from web/:
//
//   node scripts/check-bundle-secrets.mjs [directory]
//
// Exit 0: clean. Exit 1: a hit (listed). Exit 2: nothing to check (no build).

import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const NEEDLES = ["SUPABASE_SERVICE_ROLE_KEY", "service_role", "STRIPE_SECRET_KEY", "sk_live_", "sk_test_", "whsec_"];

const web = path.dirname(path.dirname(fileURLToPath(import.meta.url)));
const root = path.resolve(process.argv[2] ?? path.join(web, ".next", "static"));

if (!existsSync(root)) {
  console.error(`check-bundle-secrets: ${root} does not exist. Build first (pnpm --filter altu-canvas build).`);
  process.exit(2);
}

function walk(dir) {
  return readdirSync(dir).flatMap((name) => {
    const full = path.join(dir, name);
    return statSync(full).isDirectory() ? walk(full) : [full];
  });
}

const files = walk(root);
const hits = [];
for (const file of files) {
  // latin1 keeps every byte, so binary files are searched too.
  const text = readFileSync(file).toString("latin1");
  for (const needle of NEEDLES) {
    const at = text.indexOf(needle);
    if (at >= 0) hits.push({ file: path.relative(web, file), needle, offset: at });
  }
}

if (hits.length > 0) {
  console.error("check-bundle-secrets: server secrets are named in the client bundle:");
  for (const hit of hits) console.error(`  ${hit.file}: "${hit.needle}" at byte ${hit.offset}`);
  process.exit(1);
}
console.log(`check-bundle-secrets: ${files.length} files under ${path.relative(web, root) || "."} are clean.`);
