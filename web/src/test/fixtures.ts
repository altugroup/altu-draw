// SPDX-License-Identifier: AGPL-3.0-or-later

import { readFileSync, readdirSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { join } from "node:path";

/** Absolute path of `<repo>/fixtures`. Test-only helper (Node). */
export const FIXTURES_DIR = fileURLToPath(new URL("../../../fixtures", import.meta.url));

export function fixturePath(...parts: string[]): string {
  return join(FIXTURES_DIR, ...parts);
}

export function readFixtureJson<T = unknown>(...parts: string[]): T {
  return JSON.parse(readFileSync(fixturePath(...parts), "utf8")) as T;
}

export function readFixtureBytes(...parts: string[]): Uint8Array {
  return new Uint8Array(readFileSync(fixturePath(...parts)));
}

/** File names (not paths) in a fixtures sub-folder, sorted, filtered by suffix. */
export function listFixtures(dir: string, suffix = ".json"): string[] {
  return readdirSync(fixturePath(dir))
    .filter((f) => f.endsWith(suffix))
    .sort();
}
