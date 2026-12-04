// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Puts the Supabase address and anon key, and which "Sign in with …"
// buttons to show (optional, default none), into the built JavaScript.
//
//   node runtime-config.mjs collect   at build: find every built file that
//                                     holds a placeholder and keep a copy
//   node runtime-config.mjs apply     at start: write each of those files
//                                     again from its copy, with the values
//                                     from the environment
//
// `apply` always starts from the untouched copies, so it gives the same
// result on a first start, a restart and after a changed value.

import { cpSync, mkdirSync, readdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { dirname, join, relative } from "node:path";

const APP = "/app";
const STORE = "/app/runtime-config";
const VALUES = {
  NEXT_PUBLIC_SUPABASE_URL: {
    placeholder: "http://altu-runtime-supabase-url.invalid",
    // An address only: nothing that could end a JavaScript string.
    pattern: /^https?:\/\/[A-Za-z0-9.\-_:[\]]+(\/[A-Za-z0-9.\-_~/]*)?$/,
    clean: (value) => value.replace(/\/+$/, ""),
    hint: "the address of your Supabase API, for example https://draw.example.com",
  },
  NEXT_PUBLIC_SUPABASE_ANON_KEY: {
    placeholder: "altu-runtime-supabase-anon-key",
    pattern: /^[A-Za-z0-9._\-]+$/,
    clean: (value) => value,
    hint: "the anon key of your Supabase server (ANON_KEY in selfhost/.env)",
  },
  NEXT_PUBLIC_AUTH_PROVIDERS: {
    placeholder: "altu-runtime-auth-providers",
    // Optional: empty means the emailed code only, as before.
    optional: true,
    pattern: /^((apple|google)(,(apple|google))*)?$/,
    clean: (value) => value.replace(/\s+/g, "").toLowerCase(),
    hint: "a comma list of apple, google (only providers your Supabase Auth has switched on), or nothing",
  },
};

function fail(message) {
  console.error(`runtime-config: ${message}`);
  process.exit(1);
}

function walk(dir) {
  return readdirSync(dir, { withFileTypes: true }).flatMap((entry) => {
    const path = join(dir, entry.name);
    if (entry.isSymbolicLink()) return [];
    if (entry.isDirectory()) return entry.name === "node_modules" ? [] : walk(path);
    return entry.isFile() ? [path] : [];
  });
}

function collect() {
  const found = Object.fromEntries(Object.keys(VALUES).map((name) => [name, 0]));
  const files = [];
  // The app's own build output; the script itself and node_modules lie outside.
  for (const path of walk(join(APP, "web"))) {
    if (statSync(path).size > 32 * 1024 * 1024) continue;
    const text = readFileSync(path, "latin1");
    const names = Object.keys(VALUES).filter((name) => text.includes(VALUES[name].placeholder));
    if (names.length === 0) continue;
    // Only JavaScript is rewritten. A placeholder in pre-rendered HTML or in
    // a React payload (those carry lengths) must stop the build instead.
    if (!path.endsWith(".js")) fail(`placeholder found in ${path}, which is not a .js file; the start-up rewrite would not be safe.`);
    for (const name of names) found[name] += 1;
    const rel = relative(APP, path);
    mkdirSync(dirname(join(STORE, "files", rel)), { recursive: true });
    cpSync(path, join(STORE, "files", rel));
    files.push(rel);
  }
  for (const [name, count] of Object.entries(found)) {
    if (count === 0) fail(`${name} was not compiled into any file; the image could not be configured at start.`);
  }
  writeFileSync(join(STORE, "files.json"), JSON.stringify(files.sort(), null, 1));
  console.log(`runtime-config: ${files.length} file(s) hold a placeholder:\n  ${files.join("\n  ")}`);
}

function apply() {
  const replacements = Object.entries(VALUES).map(([name, spec]) => {
    const raw = (process.env[name] ?? "").trim();
    if (!raw && !spec.optional) fail(`${name} is not set. Set it to ${spec.hint}.`);
    const value = spec.clean(raw);
    if (!spec.pattern.test(value)) fail(`${name} has characters that are not allowed. Set it to ${spec.hint}.`);
    return [spec.placeholder, value];
  });
  const files = JSON.parse(readFileSync(join(STORE, "files.json"), "utf8"));
  for (const rel of files) {
    let text = readFileSync(join(STORE, "files", rel), "utf8");
    for (const [placeholder, value] of replacements) text = text.replaceAll(placeholder, value);
    try {
      writeFileSync(join(APP, rel), text);
    } catch (error) {
      fail(`cannot write ${join(APP, rel)} (${error.code}). The container's file system must be writable.`);
    }
  }
  const providers = replacements[2][1] || "none";
  console.log(`runtime-config: Supabase at ${replacements[0][1]}, sign-in providers: ${providers} (${files.length} files)`);
}

const mode = process.argv[2];
if (mode === "collect") collect();
else if (mode === "apply") apply();
else fail("usage: runtime-config.mjs collect|apply");
