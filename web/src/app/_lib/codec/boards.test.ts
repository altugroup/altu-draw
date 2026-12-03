// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";
import { listFixtures, readFixtureJson } from "../../../test/fixtures";
import { fixtureRecords } from "../../../test/fixtures/toRecords";
import type { FixtureBoard } from "../../../test/fixtures/types";
import { expectQuantized } from "../../../test/codec/expectQuantized";
import {
  boardOfRecords,
  bytesEqual,
  canonicalColor,
  decodeSnapshot,
  encodeSnapshot,
  packSnapshot,
  unpackSnapshot,
} from "./index";

/**
 * Every sample board: model → bytes → model is equal within one
 * quantization, bytes → model → bytes is identical, and the sizes are what
 * docs/PLAN.md §4 promises.
 */

const names = listFixtures("boards").map((file) => file.replace(/\.json$/, ""));
const load = (name: string) => readFixtureJson<FixtureBoard>("boards", `${name}.json`);

describe("sample boards round-trip", () => {
  for (const name of names) {
    it(name, async () => {
      const board = load(name);
      const records = fixtureRecords(board);
      const canonical = encodeSnapshot(records);
      const read = decodeSnapshot(canonical);

      // bytes → model → bytes
      expect(bytesEqual(encodeSnapshot(read), canonical)).toBe(true);
      // through DEFLATE
      const packed = await packSnapshot(records);
      expect(bytesEqual(encodeSnapshot(await unpackSnapshot(packed)), canonical)).toBe(true);

      // model → bytes → model
      const after = boardOfRecords(read);
      expect(after.strokes.map((stroke) => stroke.id)).toEqual(board.strokes.map((stroke) => stroke.id));
      board.strokes.forEach((stroke, i) => expectQuantized(stroke, after.strokes[i]));
      expect(after.texts).toEqual(board.texts.map((text) => ({ ...text, color: canonicalColor(text.color) })));
      expect(after.images).toEqual(board.images);
      expect(read.tombstones.length).toBe(board.sync?.tombstones.length ?? 0);
    });
  }
});

describe("sizes (docs/PLAN.md §4)", () => {
  it("a page of handwriting", async () => {
    const rows: Record<string, unknown>[] = [];
    for (const name of names) {
      const board = load(name);
      const points = board.strokes.reduce((sum, stroke) => sum + ("points" in stroke.geometry ? stroke.geometry.points.length : 0), 0);
      const json = Buffer.byteLength(
        JSON.stringify({
          images: board.images.map(({ file: _file, ...image }) => image),
          strokes: board.strokes.map(({ precision: _precision, ...stroke }) => stroke),
          texts: board.texts,
          version: 1,
        })
      );
      const records = fixtureRecords(board);
      const canonical = encodeSnapshot(records).length;
      const packed = (await packSnapshot(records)).length;
      rows.push({ board: name, strokes: board.strokes.length, points, "JSON bytes": json, binary: canonical, deflated: packed, "B/point": points ? +(canonical / points).toFixed(2) : "", "B/point deflated": points ? +(packed / points).toFixed(2) : "" });
      if (name === "handwriting-page") {
        expect(points).toBeGreaterThan(40000);
        expect(json).toBeGreaterThan(2_000_000);
        // About 2 bytes a point for the coordinates, plus ~22 bytes a stroke.
        const pointBytes = canonical - 23 * board.strokes.length;
        expect(pointBytes / points).toBeLessThan(2.1);
        expect(canonical).toBeLessThan(200_000);
        expect(packed).toBeLessThan(100_000);
        expect(json / packed).toBeGreaterThan(25);
      }
    }
    console.table(rows);
  });
});
