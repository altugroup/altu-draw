// SPDX-License-Identifier: AGPL-3.0-or-later

import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { expect } from "vitest";
import { fixturePath } from "../fixtures";

/**
 * Generated fixture files are checked in. A normal test run fails when one
 * is stale; `pnpm fixtures` (UPDATE_FIXTURES=1) rewrites them.
 */
export const UPDATE = process.env.UPDATE_FIXTURES === "1";

export function checkOrWrite(relative: string, content: string | Uint8Array) {
  const path = fixturePath(relative);
  const bytes = typeof content === "string" ? Buffer.from(content, "utf8") : Buffer.from(content);
  if (UPDATE) {
    mkdirSync(dirname(path), { recursive: true });
    if (!existsSync(path) || !readFileSync(path).equals(bytes)) writeFileSync(path, bytes);
    return;
  }
  expect(existsSync(path), `${relative} is missing; run \`pnpm fixtures\``).toBe(true);
  expect(readFileSync(path).equals(bytes), `${relative} is stale; run \`pnpm fixtures\``).toBe(true);
}

/**
 * JSON with one array element per line for the listed top-level keys:
 * small enough to measure honestly, still readable in a diff.
 */
export function itemPerLine(value: Record<string, unknown>): string {
  const parts = Object.keys(value).map((key) => {
    const entry = value[key];
    if (Array.isArray(entry) && entry.length > 0) {
      return `${JSON.stringify(key)}:[\n${entry.map((item) => JSON.stringify(item)).join(",\n")}\n]`;
    }
    return `${JSON.stringify(key)}:${JSON.stringify(entry)}`;
  });
  return `{${parts.join(",\n")}}\n`;
}
