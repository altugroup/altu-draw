// SPDX-License-Identifier: AGPL-3.0-or-later

import { describe, expect, it } from "vitest";
import { itemFromJson, itemToJson, messageToJson, plain, setFromJson } from "../../../test/codec/jsonModel";
import { listFixtures, readFixtureBytes, readFixtureJson } from "../../../test/fixtures";
import { fixtureItems, fixtureRecords } from "../../../test/fixtures/toRecords";
import type { FixtureBoard, FixtureSticker } from "../../../test/fixtures/types";
import { Reader, Writer } from "./bytes";
import { readColor, writeColor } from "./colors";
import {
  boardOfRecords,
  canonicalColor,
  CodecError,
  crc32,
  decodeMessage,
  decodeSnapshot,
  dequantize,
  encodeContent,
  encodePatch,
  encodeSnapshot,
  fromHex,
  idFromLegacy,
  inferPrecision,
  inflateMessage,
  mergeAll,
  precisionForZoom,
  quantize,
  quantizeOpacity,
  strokePrecision,
  toHex,
  unpack,
  type CodecStroke,
  type DecodedMessage,
} from "./index";
import { readItem, readWidth, writeItem, writeWidth } from "./items";

/**
 * Runs the cross-platform vectors in fixtures/codec. This file only reads
 * the fixture files; the XCTest twin (phase 4) does the same.
 */

type Json = Record<string, unknown>;
type Double = { bits: string; value: number | string };

const bytes = (hex: string) => fromHex(hex)!;
const double = (d: Double) => new DataView(bytes(d.bits).buffer).getFloat64(0, false);
const codeOf = (run: () => unknown): string => {
  try {
    run();
  } catch (error) {
    return error instanceof CodecError ? error.code : `threw ${String(error)}`;
  }
  return "none";
};
const written = (write: (writer: Writer) => void) => {
  const writer = new Writer();
  write(writer);
  return toHex(writer.finish());
};
const encode = (message: DecodedMessage) =>
  message.kind === "content" ? encodeContent(message.items) : message.kind === "patch" ? encodePatch(message) : encodeSnapshot(message);

describe("primitives.json", () => {
  const p = readFixtureJson<Record<string, Json[]>>("codec", "primitives.json");

  it("varint", () => {
    for (const { hex, value } of p.varint as { hex: string; value: number }[]) {
      expect(written((w) => w.varint(value))).toBe(hex);
      const reader = new Reader(bytes(hex));
      expect(reader.varint()).toBe(value);
      expect(reader.remaining).toBe(0);
    }
    for (const { error, hex } of p.varintInvalid as { error: string; hex: string }[]) {
      expect(codeOf(() => new Reader(bytes(hex)).varint()), hex).toBe(error);
    }
  });

  it("zigzag", () => {
    for (const { hex, value } of p.zigzag as { hex: string; value: number }[]) {
      expect(written((w) => w.zigzag(value))).toBe(hex);
      expect(new Reader(bytes(hex)).zigzag()).toBe(value);
    }
  });

  it("quantize", () => {
    for (const entry of p.quantize as unknown as (Double & { back: number; precision: number; quantum: number })[]) {
      const quantum = quantize(double(entry), entry.precision);
      expect(Object.is(quantum, entry.quantum), `${entry.value} @ ${entry.precision}`).toBe(true);
      expect(dequantize(quantum, entry.precision)).toBe(entry.back);
      // Stable: a value already on the grid stays where it is.
      expect(quantize(entry.back, entry.precision)).toBe(entry.quantum);
    }
  });

  it("precision for a zoom", () => {
    for (const entry of p.precisionForZoom as unknown as (Double & { precision: number })[]) {
      expect(precisionForZoom(double(entry)), String(entry.value)).toBe(entry.precision);
    }
  });

  it("opacity", () => {
    for (const entry of p.opacity as unknown as (Double & { byte: number })[]) {
      expect(quantizeOpacity(double(entry)), String(entry.value)).toBe(entry.byte);
      expect(quantizeOpacity(entry.byte / 200)).toBe(entry.byte);
    }
  });

  it("width", () => {
    for (const entry of p.width as unknown as (Double & { hex: string })[]) {
      expect(written((w) => writeWidth(w, double(entry)))).toBe(entry.hex);
      expect(readWidth(new Reader(bytes(entry.hex)))).toBe(double(entry));
    }
  });

  it("colour", () => {
    for (const { canonical, colour, hex } of p.colour as { canonical: string; colour: string; hex: string }[]) {
      expect(written((w) => writeColor(w, colour))).toBe(hex);
      expect(canonicalColor(colour)).toBe(canonical);
      expect(readColor(new Reader(bytes(hex)))).toBe(canonical);
    }
    for (const colour of p.colourInvalid as unknown as string[]) {
      expect(codeOf(() => canonicalColor(colour)), colour).toBe("model");
    }
  });

  it("crc32", () => {
    for (const { crc, hex } of p.crc32 as { crc: number; hex: string }[]) expect(crc32(bytes(hex))).toBe(crc);
  });

  it("ids from before the binary format", () => {
    for (const { id, legacy } of p.idFromLegacy as { id: string; legacy: string }[]) expect(idFromLegacy(legacy)).toBe(id);
  });

  it("precision of a stroke", () => {
    for (const { precision, stroke } of p.inferPrecision as { precision: number; stroke: CodecStroke }[]) {
      expect(inferPrecision(stroke), JSON.stringify(stroke)).toBe(precision);
    }
    for (const { precision, stroke } of p.strokePrecision as { precision: number; stroke: CodecStroke }[]) {
      expect(strokePrecision(stroke), JSON.stringify(stroke)).toBe(precision);
    }
  });
});

describe("items.json", () => {
  const { items } = readFixtureJson<{ items: { decoded: Json; hex: string; item: Json; name: string }[] }>("codec", "items.json");
  for (const { decoded, hex, item, name } of items) {
    it(name, () => {
      const model = itemFromJson(item);
      expect(written((w) => writeItem(w, model))).toBe(hex);
      const read = readItem(new Reader(bytes(hex)), model.id);
      expect(plain(itemToJson(read))).toEqual(decoded);
      expect(written((w) => writeItem(w, read))).toBe(hex);
      expect(written((w) => writeItem(w, itemFromJson(decoded)))).toBe(hex);
    });
  }
});

describe("messages.json", () => {
  const file = readFixtureJson<{
    compressed: { canonical: string; compressed: string; name: string }[];
    messages: { canonical: string; decoded: Json; input: Json; kind: "snapshot" | "patch" | "content"; name: string }[];
  }>("codec", "messages.json");

  for (const { canonical, decoded, input, kind, name } of file.messages) {
    it(name, () => {
      const model: DecodedMessage =
        kind === "content" ? { items: (input.items as Json[]).map(itemFromJson), kind } : { kind, ...setFromJson(input) };
      expect(toHex(encode(model))).toBe(canonical);
      const read = decodeMessage(bytes(canonical));
      expect(plain(messageToJson(read))).toEqual(decoded);
      expect(toHex(encode(read))).toBe(canonical);
    });
  }

  for (const { canonical, compressed, name } of file.compressed) {
    it(`compressed: ${name}`, async () => {
      expect(toHex(await inflateMessage(bytes(compressed)))).toBe(canonical);
      expect(toHex(encode(await unpack(bytes(compressed))))).toBe(canonical);
      expect(codeOf(() => decodeMessage(bytes(compressed)))).toBe("compressed");
    });
  }
});

describe("merge.json", () => {
  const { merges } = readFixtureJson<{
    merges: { images: string[]; merged: string; name: string; patches: string[]; snapshot: string | null; strokes: string[]; texts: string[] }[];
  }>("codec", "merge.json");
  for (const scenario of merges) {
    it(scenario.name, () => {
      const snapshot = scenario.snapshot === null ? null : decodeSnapshot(bytes(scenario.snapshot));
      const patches = scenario.patches.map((hex) => {
        const patch = decodeMessage(bytes(hex));
        if (patch.kind !== "patch") throw new Error("not a patch");
        return patch;
      });
      const merged = mergeAll(snapshot, patches);
      expect(toHex(encodeSnapshot(merged))).toBe(scenario.merged);
      expect(toHex(encodeSnapshot(mergeAll(snapshot, [...patches].reverse())))).toBe(scenario.merged);
      // Compacting part of the way and carrying on gives the same board.
      for (let cut = 0; cut <= patches.length; cut += 1) {
        const compacted = decodeSnapshot(encodeSnapshot(mergeAll(snapshot, patches.slice(0, cut))));
        expect(toHex(encodeSnapshot(mergeAll(compacted, patches.slice(cut))))).toBe(scenario.merged);
      }
      const board = boardOfRecords(merged);
      expect(board.strokes.map((item) => item.id)).toEqual(scenario.strokes);
      expect(board.texts.map((item) => item.id)).toEqual(scenario.texts);
      expect(board.images.map((item) => item.id)).toEqual(scenario.images);
    });
  }
});

describe("malformed.json", () => {
  const { malformed } = readFixtureJson<{ malformed: { error: string; hex: string; name: string }[] }>("codec", "malformed.json");
  for (const { error, hex, name } of malformed) {
    it(`${name} → ${error}`, async () => {
      let code = "none";
      try {
        await unpack(bytes(hex));
      } catch (thrown) {
        code = thrown instanceof CodecError ? thrown.code : `threw ${String(thrown)}`;
      }
      expect(code).toBe(error);
    });
  }
});

describe("encoded sample boards", () => {
  const index = readFixtureJson<{ canonicalBytes: number; decoded: boolean; name: string }[]>("codec", "boards", "index.json");

  it("the index lists every board", () => {
    expect(index.map((entry) => `${entry.name}.json`).sort()).toEqual(listFixtures("boards"));
  });

  for (const { canonicalBytes, decoded, name } of index) {
    it(name, async () => {
      const canonical = readFixtureBytes("codec", "boards", `${name}.acb`);
      expect(canonical.length).toBe(canonicalBytes);
      // model → bytes
      const board = readFixtureJson<FixtureBoard>("boards", `${name}.json`);
      expect(toHex(encodeSnapshot(fixtureRecords(board)))).toBe(toHex(canonical));
      // bytes → model → bytes
      const read = decodeMessage(canonical);
      expect(toHex(encode(read))).toBe(toHex(canonical));
      if (decoded) expect(plain(messageToJson(read))).toEqual(readFixtureJson("codec", "boards", `${name}.decoded.json`));
      // compressed → the same canonical bytes
      const compressed = readFixtureBytes("codec", "boards", `${name}.deflate.acb`);
      expect(toHex(await inflateMessage(compressed))).toBe(toHex(canonical));
    });
  }

  for (const file of listFixtures("stickers")) {
    const name = file.replace(/\.json$/, "");
    it(`sticker ${name}`, async () => {
      const canonical = readFixtureBytes("codec", "stickers", `${name}.acb`);
      const sticker = readFixtureJson<FixtureSticker>("stickers", file);
      expect(toHex(encodeContent(fixtureItems(sticker)))).toBe(toHex(canonical));
      const read = decodeMessage(canonical);
      expect(toHex(encode(read))).toBe(toHex(canonical));
      expect(plain(messageToJson(read))).toEqual(readFixtureJson("codec", "stickers", `${name}.decoded.json`));
      expect(toHex(await inflateMessage(readFixtureBytes("codec", "stickers", `${name}.deflate.acb`)))).toBe(toHex(canonical));
    });
  }
});
