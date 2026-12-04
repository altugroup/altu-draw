// SPDX-License-Identifier: AGPL-3.0-or-later

// The parity map of the iPad app: every browser check in spec/parity.md
// against its XCUITest twin (spec/parity.md §3).
//
//   node ios/parity-twins.mjs [xcodebuild-test.log]   writes ios/PARITY-TWINS.md
//   node ios/parity-twins.mjs --check                  fails when the map is incomplete or stale
//
// A twin is a test in ios/CanvasUITests whose name carries the check's id:
// `test_run_003_…` twins `run-003`; one test may carry several ids, or a
// span (`test_signin_007_to_signin_014_…` twins 007 through 014). With a
// log of `xcodebuild test`, each twin's result is filled in. A shared check
// without a twin must be named by a rule below, which says what covers it
// instead or why it does not apply — so a check can be set aside, but not
// forgotten.

import { readFileSync, readdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const here = dirname(fileURLToPath(import.meta.url));
const root = join(here, "..");
const OUT = join(here, "PARITY-TWINS.md");

// ── The checks (spec/parity.md) ─────────────────────────────────────────

const checks = [];
for (const line of readFileSync(join(root, "spec/parity.md"), "utf8").split("\n")) {
  const row = /^\| `([a-z0-9]+-\d{3})` \| (.*?) \| (Shared \(pointer device\)|Shared|Web only) \|/.exec(line);
  if (row) checks.push({ id: row[1], name: row[2], applies: row[3] });
}

// ── The twins (ios/CanvasUITests) ───────────────────────────────────────

const twins = new Map(); // id → [test name]
const tests = [];
for (const file of readdirSync(join(here, "CanvasUITests")).filter((name) => name.endsWith(".swift")).sort()) {
  const source = readFileSync(join(here, "CanvasUITests", file), "utf8");
  const suite = /final class (\w+)/.exec(source)?.[1] ?? file;
  for (const match of source.matchAll(/func (test_\w+)\(/g)) {
    const name = match[1];
    tests.push(`${suite}.${name}`);
    const keys = new Set();
    for (const id of name.matchAll(/(?<=_)([a-z]+[0-9]?[a-z]?)_(\d{3})(?=_)/g)) keys.add(`${id[1]}-${id[2]}`);
    // `signin_007_to_signin_014` twins every check from the first to the last.
    for (const span of name.matchAll(/(?<=_)([a-z]+[0-9]?[a-z]?)_(\d{3})_to_\1_(\d{3})(?=_)/g)) {
      for (let n = Number(span[2]); n <= Number(span[3]); n += 1) keys.add(`${span[1]}-${String(n).padStart(3, "0")}`);
    }
    for (const key of keys) twins.set(key, [...(twins.get(key) ?? []), `${suite}.${name}`]);
  }
}

// ── Results (an `xcodebuild test` log) ──────────────────────────────────

const logPath = process.argv.slice(2).find((arg) => !arg.startsWith("--"));
const results = new Map(); // "Suite.test" → "passed" | "failed"
if (logPath) {
  for (const match of readFileSync(logPath, "utf8").matchAll(/Test Case '-\[\w+\.(\w+) (\w+)\]' (passed|failed)/g)) {
    results.set(`${match[1]}.${match[2]}`, match[3]);
  }
}

// ── Shared checks without a twin: why, and which phase brings it ────────

const range = (suite, from, to) => (id) => {
  const [s, n] = id.split("-");
  return s === suite && Number(n) >= from && Number(n) <= to;
};
const ids = (...list) => (id) => list.includes(id);
const suite = (name) => (id) => id.startsWith(`${name}-`);

/** First match wins. `phase: 0` means covered at engine level; `"na"` that the check has no meaning on the iPad. */
const RULES = [
  // Pointer-device checks: no mouse, trackpad or hover in XCUITest on a simulator.
  { when: ids("run-025", "run2-003", "run2-004"), phase: 0, how: "session vector “wheel: pan, zoom, brush size”; real trackpad: REAL-DEVICE-CHECKLIST" },
  { when: ids("run2-001", "run2-002"), phase: 0, how: "vectors `brushPreview.BrushPreview` and the session's hover moves; real Pencil hover: REAL-DEVICE-CHECKLIST" },

  // Escape typed by XCUITest never reaches the app (BoardTestCase.escape()); the library has no test bridge for keys.
  { when: ids("library-010"), phase: 0, how: "the selection bar's Done carries the Escape shortcut (Done is checked by library-006); real keyboard: REAL-DEVICE-CHECKLIST 9.12" },

  // Not applicable on the iPad: the import of boards kept in a browser from
  // before accounts (spec §17.9). The iPad app never kept boards without an
  // account, so it has nothing to import, hold back or keep at sign-out. What
  // those checks protect on the web is covered where it exists on the iPad:
  // sign-out with changes on this device only (plan-082…084) and the plan
  // limit on new boards (plan-016, plan-045, plan-071).
  { when: range("plan", 88, 91), phase: "na", how: "not applicable on the iPad: it never kept boards without an account, so there is nothing to import (spec/platforms.md)" },
];

function deferral(id) {
  return RULES.find((rule) => rule.when(id)) ?? null;
}

// ── The map ─────────────────────────────────────────────────────────────

const rows = [];
const problems = [];
const counts = { twinned: 0, passed: 0, failed: 0, notRun: 0, engine: 0, na: 0, webOnly: 0 };
for (const check of checks) {
  const mine = twins.get(check.id) ?? [];
  let status;
  let where = "";
  if (check.applies === "Web only") {
    if (mine.length) problems.push(`${check.id}: is web-only but has a twin (${mine[0]})`);
    counts.webOnly += 1;
    status = "web only";
  } else if (mine.length) {
    counts.twinned += 1;
    where = mine.map((name) => `\`${name.split(".")[1]}\``).join(", ");
    const outcome = mine.map((name) => results.get(name));
    if (outcome.some((value) => value === "failed")) {
      status = "FAILED";
      counts.failed += 1;
    } else if (outcome.every((value) => value === "passed")) {
      status = "passed";
      counts.passed += 1;
    } else {
      status = "twinned (not run)";
      counts.notRun += 1;
    }
  } else {
    const rule = deferral(check.id);
    if (!rule) {
      problems.push(`${check.id} (${check.name}): shared, but has neither a twin nor a rule in ios/parity-twins.mjs`);
      status = "MISSING";
    } else if (rule.phase === 0) {
      counts.engine += 1;
      status = "engine level";
      where = rule.how;
    } else if (rule.phase === "na") {
      counts.na += 1;
      status = "not applicable";
      where = rule.how;
    } else {
      // A check waiting for a later phase: none at present.
      problems.push(`${check.id}: deferred to phase ${rule.phase}, which ios/parity-twins.mjs does not count`);
      status = `phase ${rule.phase}`;
      where = rule.how;
    }
  }
  rows.push(`| \`${check.id}\` | ${check.name} | ${check.applies} | ${status} | ${where} |`);
}
for (const id of twins.keys()) {
  if (!checks.some((check) => check.id === id)) problems.push(`${id}: a test is named after it, but spec/parity.md has no such check`);
}

const shared = checks.filter((check) => check.applies !== "Web only").length;
const summary = [
  `- Checks in spec/parity.md: **${checks.length}** (${shared} shared, ${counts.webOnly} web only).`,
  `- With an XCUITest twin: **${counts.twinned}**` +
    (logPath ? ` — ${counts.passed} passed, ${counts.failed} failed, ${counts.notRun} not in the log.` : " (no test log given: results not filled in)."),
  `- Covered at engine level instead (pointer-device checks, by logic vectors): **${counts.engine}**.`,
  `- Not applicable on the iPad (the import of boards from before accounts, \`plan-088\`…\`plan-091\`): **${counts.na}**.`,
  `- Deferred: **0**.`,
  `- XCUITest methods: ${tests.length}.`,
];

const text = `<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->
<!-- GENERATED by ios/parity-twins.mjs. Do not edit; run \`node ios/parity-twins.mjs <xcodebuild test log>\`. -->

# Parity twins on the iPad

Every browser check of [spec/parity.md](../spec/parity.md) against its
XCUITest twin in \`ios/CanvasUITests\` (a test whose name carries the id).

${summary.join("\n")}

| Id | Check | Applies to | iPad | Twin, or what covers it instead |
|---|---|---|---|---|
${rows.join("\n")}
`;

const check = process.argv.includes("--check");
if (check) {
  // Results come from a log, so only the mapping itself is compared.
  if (problems.length) {
    console.error(problems.join("\n"));
    process.exit(1);
  }
  console.log(`parity twins: ${counts.twinned} twinned, ${counts.engine} at engine level, ${counts.na} not applicable on the iPad, 0 deferred; nothing unaccounted for`);
} else {
  writeFileSync(OUT, text);
  console.log(summary.join("\n").replaceAll("**", ""));
  if (problems.length) {
    console.error("\n" + problems.join("\n"));
    process.exit(1);
  }
}
