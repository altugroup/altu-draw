// SPDX-License-Identifier: AGPL-3.0-or-later

import { existsSync, readdirSync, statSync } from "node:fs";
import { join } from "node:path";
import { describe, expect, it } from "vitest";
import { fixturePath, readFixtureJson } from "../fixtures";
import { DEFAULT_TOLERANCE, mismatch, type Tolerance } from "./harness";
import { LOGIC_FNS, LOGIC_FN_BY_ID, runFn } from "./registry";

/**
 * Replays every logic vector under fixtures/logic against the TypeScript
 * engine (docs/PLAN.md §2 item 3). The iPad app runs the same files with
 * XCTest. Regenerate with `pnpm fixtures:logic`.
 */

type Case = { expected: unknown; fn: string; input: unknown; name: string; tolerance?: Tolerance };
type VectorFile = { area: string; cases: Case[]; schema: string };
type Index = {
  functions: { cases: number; files: string[]; id: string }[];
  schema: string;
  tolerance: Tolerance;
};

const ROOT = fixturePath("logic");

function vectorFiles(): string[] {
  if (!existsSync(ROOT)) return [];
  const out: string[] = [];
  for (const area of readdirSync(ROOT).sort()) {
    const dir = join(ROOT, area);
    if (!statSync(dir).isDirectory()) continue;
    for (const file of readdirSync(dir).sort()) {
      if (file.endsWith(".json")) out.push(`${area}/${file}`);
    }
  }
  return out;
}

const files = vectorFiles();
const seen = new Map<string, number>();

describe("logic vectors", () => {
  it("exist", () => {
    expect(files.length).toBeGreaterThan(0);
  });

  for (const file of files) {
    describe(file, () => {
      const vectors = readFixtureJson<VectorFile>("logic", file);
      it("has the vector schema", () => {
        expect(vectors.schema).toBe("altu-canvas/logic-vectors@1");
        expect(vectors.area).toBe(file.split("/")[0]);
        expect(vectors.cases.length).toBeGreaterThan(0);
      });
      for (const entry of vectors.cases) {
        seen.set(entry.fn, (seen.get(entry.fn) ?? 0) + 1);
        it(`${entry.fn} · ${entry.name}`, () => {
          const spec = LOGIC_FN_BY_ID.get(entry.fn);
          expect(spec, `unknown fn ${entry.fn}`).toBeDefined();
          const tolerance = entry.tolerance ?? spec!.tolerance ?? DEFAULT_TOLERANCE;
          const actual = runFn(entry.fn, entry.input);
          expect(mismatch(actual, entry.expected, tolerance)).toBeNull();
        });
      }
    });
  }
});

describe("logic vector index", () => {
  const index = readFixtureJson<Index>("logic", "index.json");

  it("lists exactly the functions the registry knows", () => {
    expect(index.schema).toBe("altu-canvas/logic-index@1");
    expect(index.functions.map((fn) => fn.id).sort()).toEqual(LOGIC_FNS.map((fn) => fn.id).sort());
    expect(index.tolerance).toEqual(DEFAULT_TOLERANCE);
  });

  it("has vectors for every function, in the files it names", () => {
    for (const fn of index.functions) {
      expect(seen.get(fn.id) ?? 0, fn.id).toBe(fn.cases);
      expect(fn.cases, fn.id).toBeGreaterThan(0);
      for (const file of fn.files) expect(files, fn.id).toContain(file);
    }
  });
});
