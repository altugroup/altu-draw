// SPDX-License-Identifier: AGPL-3.0-or-later

import { createHash } from "node:crypto";
import zlib from "node:zlib";
import { describe, expect, it } from "vitest";
import { cat, DEVICE_A, DEVICE_B, f64, ID_1, ID_2, ID_3 } from "../../../test/codec/assemble";
import { readFixtureJson } from "../../../test/fixtures";
import { INK_PALETTE } from "../tokens.generated";
import { Reader, Writer } from "./bytes";
import {
  boardOfRecords,
  CodecError,
  crc32,
  decodeContent,
  decodeMessage,
  decodePatch,
  decodeSnapshot,
  deflateMessage,
  encodeContent,
  encodePatch,
  encodeSnapshot,
  FORMAT_PALETTE,
  idFromLegacy,
  inferPrecision,
  inflateMessage,
  isId,
  maxClock,
  mergeAll,
  packPatch,
  packSnapshot,
  precisionForZoom,
  quantize,
  randomId,
  readHeader,
  stampContent,
  toHex,
  unpackPatch,
  unpackSnapshot,
  type CodecItem,
  type CodecStroke,
  type LiveRecord,
  type RecordSet,
} from "./index";

/**
 * Checks written by hand from spec/board-format.md, with the expected bytes
 * typed out, so the encoder is not only compared with itself.
 */

const hex = (write: (writer: Writer) => void) => {
  const writer = new Writer();
  write(writer);
  return toHex(writer.finish());
};
const codeOf = (run: () => unknown): string => {
  try {
    run();
  } catch (error) {
    return error instanceof CodecError ? error.code : `threw ${String(error)}`;
  }
  return "none";
};

const dot = (id: string, x = 0, y = 0): CodecStroke => ({
  brush: "pen",
  color: "#ffffff",
  geometry: { kind: "freehand", points: [{ x, y }] },
  id,
  opacity: 1,
  precision: 3,
  width: 1.5,
});
type StrokeRecord = Extract<LiveRecord, { k: "stroke" }>;
const live = (d: CodecStroke, stamps: { c: number; oc: number; op: string; p: string }): StrokeRecord => ({ d, id: d.id, k: "stroke", ...stamps });
const strokeOf = (record: LiveRecord) => (record as StrokeRecord).d;
const A1 = { c: 1, oc: 1, op: DEVICE_A, p: DEVICE_A };

describe("primitives, by hand", () => {
  it("varints are LEB128", () => {
    expect(hex((w) => w.varint(0))).toBe("00");
    expect(hex((w) => w.varint(127))).toBe("7f");
    expect(hex((w) => w.varint(128))).toBe("8001");
    expect(hex((w) => w.varint(300))).toBe("ac02");
    expect(hex((w) => w.varint(2 ** 53 - 1))).toBe("ffffffffffffff0f");
  });

  it("zigzag puts the sign in the lowest bit", () => {
    expect([0, -1, 1, -2, 2, 63, -64, 64].map((n) => hex((w) => w.zigzag(n)))).toEqual(["00", "01", "02", "03", "04", "7e", "7f", "8001"]);
  });

  it("quantization rounds half up, never half away from zero", () => {
    expect(quantize(0.5, 0)).toBe(1);
    expect(quantize(-0.5, 0)).toBe(0);
    expect(quantize(-1.5, 0)).toBe(-1);
    expect(quantize(2.5, 0)).toBe(3);
    expect(quantize(0.0625, 3)).toBe(1);
    expect(quantize(-0.0625, 3)).toBe(0);
    // floor(x + 0.5) in doubles, as written in the spec.
    expect(quantize(0.49999999999999994, 0)).toBe(1);
    expect(quantize(1e300, 3)).toBe(2 ** 50);
    expect(quantize(-Infinity, 3)).toBe(-(2 ** 50));
    expect(quantize(NaN, 3)).toBe(0);
    expect(Object.is(quantize(-0, 3), 0)).toBe(true);
    expect(Object.is(quantize(-0.01, 3), 0)).toBe(true);
  });

  it("precision follows the zoom: one step is at most 1/8 screen pixel", () => {
    expect(precisionForZoom(1)).toBe(3);
    expect(precisionForZoom(1024)).toBe(13);
    expect(precisionForZoom(0.001)).toBe(-6);
    expect(precisionForZoom(2)).toBe(4);
    expect(precisionForZoom(1.5)).toBe(4);
    for (const zoom of [0.001, 0.02, 0.37, 1, 1.6, 7, 100, 1024]) {
      const step = 2 ** -precisionForZoom(zoom);
      expect(step * zoom).toBeLessThanOrEqual(1 / 8);
      expect(step * zoom).toBeGreaterThan(1 / 16);
    }
  });

  it("CRC-32 is zlib's", () => {
    expect(crc32(new TextEncoder().encode("123456789"))).toBe(0xcbf43926);
    const data = Uint8Array.from({ length: 1000 }, (_, i) => (i * 7919) & 0xff);
    expect(crc32(data)).toBe(zlib.crc32(data));
  });

  it("the palette table is frozen; the app's palette since differs only in the rebranded colours", () => {
    expect([...FORMAT_PALETTE]).toEqual([
      "#ffffff", "#333B61", "#FFDE59", "#F7B5A6", "#00a6a6", "#66bfbf", "#e4572e", "#ff8a4c",
      "#f5c542", "#2e7d32", "#7ac943", "#7b2cbf", "#d946ef", "#2563eb", "#64748b",
    ]);
    const tokens = readFixtureJson<{ ink: { palette: string[] } }>("..", "spec", "tokens.json").ink.palette;
    expect(tokens).toEqual(INK_PALETTE);
    // Ink navy, lime and lavender took the old brand colours' places; they are written as RGBA.
    expect(INK_PALETTE.filter((colour, i) => colour !== FORMAT_PALETTE[i])).toEqual(["#171C38", "#C8F169", "#B9ADFF"]);
  });

  it("ids", () => {
    expect(isId(randomId())).toBe(true);
    expect(randomId()).not.toBe(randomId());
    expect(idFromLegacy("00112233-4455-4677-8899-aabbccddeeff")).toBe("888888888888a888");
    expect(idFromLegacy("0123456789abcdef")).toBe("0123456789abcdef");
    // FNV-1a 64 test vectors: "" and "a".
    expect(idFromLegacy("")).toBe("cbf29ce484222325");
    expect(idFromLegacy("a")).toBe("af63dc4c8601ec8c");
  });
});

describe("a snapshot, byte by byte", () => {
  const stroke: CodecStroke = { ...dot(ID_1, 1.5, -2) };
  const text = { color: "#333B61", fontSize: 18, height: 80, id: ID_2, text: "hé", width: 260, x: 0.5, y: -1 };
  const image = {
    file: { format: "png" as const, hash: "ab".repeat(32), height: 300, width: 200 },
    height: 30,
    id: ID_3,
    layer: "front" as const,
    order: 1.5,
    width: 20,
    x: 4,
    y: 8,
  };
  const set: RecordSet = {
    records: [
      { c: 9, d: image, id: ID_3, k: "image", oc: 3, op: DEVICE_B, p: DEVICE_A },
      { d: text, id: ID_2, k: "text", ...{ c: 2, oc: 2, op: DEVICE_A, p: DEVICE_A } },
      live(stroke, A1),
    ],
    tombstones: [{ c: 300, id: "4444444444444444", p: DEVICE_B, x: 1 }],
  };

  const body = cat(
    "02", DEVICE_A, DEVICE_B, // two devices, ascending
    "03", // three records, by (oc, op, id)
    // stroke: id, oc +1, op 0, c +0, p 0, kind 1, 8 bytes
    ID_1, "01 00 00 00".replace(/ /g, ""), "01", "08",
    "00", // freehand, pen, no fill
    "00", // palette 0
    "c8", // opacity 200/200
    "60", // width 96/64
    "06", // precision 3
    "01", "18", "1f", // one point: 12, -16 → zigzag 24, 31
    // text: id, oc +1, op 0, c +0, p 0, kind 2, 45 bytes
    ID_2, "01000000", "02", "2d",
    "01", // palette 1
    f64(0.5), f64(-1), f64(260), f64(80), f64(18),
    "03", "68c3a9", // "hé"
    // image: id, oc +1, op 1, c +6, p 0, kind 3, 78 bytes
    ID_3, "01010600", "03", "4e",
    "01", "01", // front, png
    "ab".repeat(32),
    "c801", "ac02", // 200 × 300 px
    f64(4), f64(8), f64(20), f64(30), f64(1.5),
    "01", // one tombstone: c +300, p 1, id
    "ac02", "01", "4444444444444444"
  );
  const crc = new Uint8Array(4);
  new DataView(crc.buffer).setUint32(0, zlib.crc32(body), true);
  const expected = cat("414342", "01", "01", "00", "cb01", crc, body);

  it("has the layout the spec gives", () => {
    expect(body.length).toBe(203);
    expect(toHex(encodeSnapshot(set))).toBe(toHex(expected));
  });

  it("decodes to the same model", () => {
    const read = decodeSnapshot(expected);
    expect(read.records.map((record) => record.id)).toEqual([ID_1, ID_2, ID_3]);
    expect(read.records[0]).toEqual({ ...live(stroke, A1) });
    expect(read.records[1]).toEqual({ c: 2, d: text, id: ID_2, k: "text", oc: 2, op: DEVICE_A, p: DEVICE_A });
    expect(read.records[2]).toEqual({ c: 9, d: image, id: ID_3, k: "image", oc: 3, op: DEVICE_B, p: DEVICE_A });
    expect(read.tombstones).toEqual(set.tombstones);
    expect(maxClock(read)).toBe(300);
  });

  it("a patch and a content message differ in the kind byte only (and the body grammar)", () => {
    expect(encodePatch(set)[4]).toBe(2);
    expect(toHex(encodePatch(set).subarray(5))).toBe(toHex(expected.subarray(5)));
    expect(toHex(encodeContent([]))).toBe(`414342010300${"01"}${toHex(Uint8Array.of(0x8d, 0xef, 0x02, 0xd2))}00`);
  });

  it("an empty snapshot is 14 bytes", () => {
    const empty = encodeSnapshot({ records: [], tombstones: [] });
    expect(toHex(empty)).toBe("41434201010003" + toHex(crcBytes("000000")) + "000000");
    expect(empty.length).toBe(14);
  });
});

function crcBytes(bodyHex: string): Uint8Array {
  const out = new Uint8Array(4);
  new DataView(out.buffer).setUint32(0, zlib.crc32(cat(bodyHex)), true);
  return out;
}

describe("determinism", () => {
  it("the order records are given in does not matter", () => {
    const records = Array.from({ length: 20 }, (_, i) =>
      live(dot(`00000000000000${(i * 37 % 256).toString(16).padStart(2, "0")}`, i, -i), { c: 100 - i, oc: 1 + (i % 4), op: i % 2 ? DEVICE_A : DEVICE_B, p: DEVICE_A })
    );
    const tombstones = Array.from({ length: 6 }, (_, i) => ({ c: 5 + (i % 2), id: `aa000000000000${i}${i}`, p: i % 3 ? DEVICE_A : DEVICE_B, x: 1 as const }));
    const forward = encodeSnapshot({ records, tombstones });
    const backward = encodeSnapshot({ records: [...records].reverse(), tombstones: [...tombstones].reverse() });
    expect(toHex(backward)).toBe(toHex(forward));
    const read = decodeSnapshot(forward);
    for (let i = 1; i < read.records.length; i += 1) {
      const a = read.records[i - 1];
      const b = read.records[i];
      expect(a.oc < b.oc || (a.oc === b.oc && (a.op < b.op || (a.op === b.op && a.id < b.id)))).toBe(true);
    }
  });

  it("encoding is lossy once, then stable", () => {
    const rough: CodecStroke = { ...dot(ID_1), color: "#FFDE59".toLowerCase(), geometry: { kind: "freehand", points: [{ x: 10.03, y: -4.96 }, { x: 10.9, y: -4.1 }] }, opacity: 0.333 };
    const first = encodeSnapshot({ records: [live(rough, A1)], tombstones: [] });
    const read = decodeSnapshot(first);
    const stroke = strokeOf(read.records[0]);
    expect(stroke.geometry).toEqual({ kind: "freehand", points: [{ x: 10, y: -5 }, { x: 10.875, y: -4.125 }] });
    expect(stroke.color).toBe("#FFDE59");
    expect(stroke.opacity).toBe(0.335);
    expect(toHex(encodeSnapshot(read))).toBe(toHex(first));
  });

  it("a stroke without a precision gets one from its geometry, and keeps it", () => {
    const { precision: _dropped, ...bare } = { ...dot(ID_1), geometry: { kind: "freehand" as const, points: [{ x: 0, y: 0 }, { x: 0.375, y: 0.1 }, { x: 0.75, y: 0.3 }] } };
    expect(inferPrecision(bare)).toBe(5);
    const read = decodeSnapshot(encodeSnapshot({ records: [live(bare, A1)], tombstones: [] }));
    expect(strokeOf(read.records[0]).precision).toBe(5);
  });
});

describe("text", () => {
  const box = (text: string) => ({ color: "#ffffff", fontSize: 18, height: 80, id: ID_2, text, width: 260, x: 0, y: 0 });
  const roundTrip = (text: string) => (decodeContent(encodeContent([{ d: box(text), id: ID_2, k: "text" }]))[0] as Extract<CodecItem, { k: "text" }>).d.text;

  it("keeps every well-formed string exactly", () => {
    for (const text of ["", "plain", "﻿BOM", "\u0000", "é ≠ é", "👨‍👩‍👧‍👦", "\r\n\t", "$\\frac{1}{2}$"]) expect(roundTrip(text)).toBe(text);
  });

  it("writes an unpaired surrogate as U+FFFD", () => {
    expect(roundTrip("a\ud800b")).toBe("a�b");
  });
});

describe("forward compatibility", () => {
  const unknown: LiveRecord = { c: 4, id: ID_3, k: "unknown", kind: 9, oc: 4, op: DEVICE_B, p: DEVICE_B, raw: cat("0102030405") };
  const extended: LiveRecord = { ...live(dot(ID_1), A1), extra: cat("cafe") };

  it("keeps items of unknown kinds and unknown trailing fields through a compaction", () => {
    const snapshot = decodeSnapshot(encodeSnapshot({ records: [extended, unknown], tombstones: [] }));
    expect(snapshot.records[0].k === "stroke" && toHex(snapshot.records[0].extra!)).toBe("cafe");
    expect(snapshot.records[1]).toEqual(unknown);
    const patch = decodePatch(encodePatch({ records: [live(dot(ID_2), { c: 5, oc: 5, op: DEVICE_A, p: DEVICE_A })], tombstones: [] }));
    const merged = mergeAll(snapshot, [patch]);
    const again = decodeSnapshot(encodeSnapshot(merged));
    expect(again.records.find((record) => record.id === ID_3)).toEqual(unknown);
    expect(boardOfRecords(again).unknown).toHaveLength(1);
    expect(boardOfRecords(again).strokes.map((stroke) => stroke.id)).toEqual([ID_1, ID_2]);
  });

  it("an unknown item can still be deleted, and loses to a newer write like any other", () => {
    const merged = mergeAll({ records: [unknown], tombstones: [] }, [{ records: [], tombstones: [{ c: 5, id: ID_3, p: DEVICE_A, x: 1 }] }]);
    expect(merged.records).toHaveLength(0);
    expect(merged.tombstones).toHaveLength(1);
  });
});

describe("API", () => {
  const set: RecordSet = { records: [live(dot(ID_1), A1)], tombstones: [] };

  it("decoding as the wrong kind fails", () => {
    expect(codeOf(() => decodeSnapshot(encodePatch(set)))).toBe("kind");
    expect(codeOf(() => decodePatch(encodeContent([])))).toBe("kind");
    expect(codeOf(() => decodeContent(encodeSnapshot(set)))).toBe("kind");
  });

  it("rejects models it cannot write", () => {
    const bad = (change: Partial<CodecStroke>) => codeOf(() => encodeSnapshot({ records: [live({ ...dot(ID_1), ...change }, A1)], tombstones: [] }));
    expect(bad({ color: "red" })).toBe("model");
    expect(bad({ fill: "transparent" })).toBe("model");
    expect(bad({ width: 0 })).toBe("model");
    expect(bad({ width: NaN })).toBe("model");
    expect(bad({ brush: "marker" as never })).toBe("model");
    expect(bad({ geometry: { kind: "freehand", points: [] } })).toBe("model");
    expect(bad({ geometry: { kind: "polygon", points: [{ x: 0, y: 0 }, { x: 1, y: 1 }] } })).toBe("model");
    expect(codeOf(() => encodeSnapshot({ records: [{ ...live(dot(ID_1), A1), id: ID_2 }], tombstones: [] }))).toBe("model");
    expect(codeOf(() => encodeSnapshot({ records: [live(dot("not-an-id"), A1)], tombstones: [] }))).toBe("model");
    expect(codeOf(() => encodeSnapshot({ records: [live(dot(ID_1), { ...A1, p: "5d0e2f6c-9a41-4c7e-b3a8-0f6d2c1e9b47" })], tombstones: [] }))).toBe("model");
    expect(codeOf(() => encodeSnapshot({ records: [live(dot(ID_1), { ...A1, c: 0 })], tombstones: [] }))).toBe("model");
    expect(codeOf(() => encodeSnapshot({ records: [live(dot(ID_1), { ...A1, oc: 1.5, c: 2 })], tombstones: [] }))).toBe("model");
    expect(codeOf(() => encodeSnapshot({ records: [live(dot(ID_1), A1), live(dot(ID_1), A1)], tombstones: [] }))).toBe("model");
    expect(codeOf(() => encodeSnapshot({ records: [live(dot(ID_1), A1)], tombstones: [{ c: 2, id: ID_1, p: DEVICE_A, x: 1 }] }))).toBe("model");
    const text = { color: "#ffffff", fontSize: 18, height: Infinity, id: ID_2, text: "", width: 1, x: 0, y: 0 };
    expect(codeOf(() => encodeContent([{ d: text, id: ID_2, k: "text" }]))).toBe("model");
  });

  it("never fails on odd but finite geometry", () => {
    const odd: CodecStroke = { ...dot(ID_1), geometry: { kind: "square", side: 1e-12, x: 1e300, y: -1e300 }, opacity: 7, precision: 1000 };
    const read = decodeSnapshot(encodeSnapshot({ records: [live(odd, A1)], tombstones: [] }));
    const stroke = strokeOf(read.records[0]);
    expect(stroke.precision).toBe(-16);
    expect(stroke.geometry).toEqual({ kind: "square", side: 65536, x: 2 ** 66, y: -(2 ** 66) });
    expect(stroke.opacity).toBe(1);
  });

  it("stamps content that has none, in the engine's list order", () => {
    const records = stampContent({ images: [], strokes: [dot(ID_2), dot(ID_1)], texts: [] }, DEVICE_A, 10);
    expect(records.map(({ c, id, oc, op, p }) => ({ c, id, oc, op, p }))).toEqual([
      { c: 10, id: ID_2, oc: 10, op: DEVICE_A, p: DEVICE_A },
      { c: 11, id: ID_1, oc: 11, op: DEVICE_A, p: DEVICE_A },
    ]);
    expect(boardOfRecords({ records, tombstones: [] }).strokes.map((stroke) => stroke.id)).toEqual([ID_2, ID_1]);
  });
});

describe("compression", () => {
  const many: RecordSet = {
    records: Array.from({ length: 200 }, (_, i) => live(dot(i.toString(16).padStart(16, "0"), i, i), { c: i + 1, oc: i + 1, op: DEVICE_A, p: DEVICE_A })),
    tombstones: [],
  };

  it("pack compresses, unpack gives the same canonical bytes back", async () => {
    const canonical = encodeSnapshot(many);
    const packed = await packSnapshot(many);
    expect(readHeader(packed).compressed).toBe(true);
    expect(packed.length).toBeLessThan(canonical.length);
    expect(toHex(await inflateMessage(packed))).toBe(toHex(canonical));
    expect(toHex(encodeSnapshot(await unpackSnapshot(packed)))).toBe(toHex(canonical));
    // What Apple's Compression framework or any zlib writes is read too.
    const header = readHeader(canonical);
    const other = cat(canonical.subarray(0, 5), [1], canonical.subarray(6, header.bodyOffset), zlib.deflateRawSync(canonical.subarray(header.bodyOffset), { level: 1 }));
    expect(toHex(await inflateMessage(other))).toBe(toHex(canonical));
  });

  it("a message DEFLATE cannot shrink stays stored", async () => {
    const tiny: RecordSet = { records: [], tombstones: [{ c: 1, id: "c4e81f7a2b9d0356", p: "9f3a6c1e5b7d2048", x: 1 }] };
    const packed = await packPatch(tiny);
    expect(readHeader(packed).compressed).toBe(false);
    expect(toHex(packed)).toBe(toHex(encodePatch(tiny)));
    expect(await unpackPatch(packed)).toEqual(tiny);
    expect(toHex(await deflateMessage(packed))).toBe(toHex(packed));
    expect(toHex(await inflateMessage(packed))).toBe(toHex(packed));
  });

  it("the synchronous decoder refuses the compressed form by name", async () => {
    expect(codeOf(() => decodeMessage(new Uint8Array(0)))).toBe("magic");
    const packed = await packSnapshot(many);
    expect(codeOf(() => decodeMessage(packed))).toBe("compressed");
  });
});

describe("a board from before the binary format (fixtures/legacy)", () => {
  type Legacy = {
    meta: { clock: number; records: { c: number; id: string; k: "stroke" | "text" | "image"; oc: number; op: string; p: string; x?: 1 }[] };
    snapshot: {
      images: { height: number; id: string; layer: "behind" | "front"; order: number; src: string; width: number; x: number; y: number }[];
      strokes: CodecStroke[];
      texts: { color: string; fontSize: number; height: number; id: string; text: string; width: number; x: number; y: number }[];
    };
  };

  it("maps to 8-byte ids and inferred precisions, and round-trips", () => {
    const legacy = readFixtureJson<Legacy>("legacy", "board-v1.json");
    const stamps = new Map(legacy.meta.records.map((record) => [record.id, record]));
    const stamp = (oldId: string) => {
      const s = stamps.get(oldId)!;
      return { c: s.c, oc: s.oc, op: idFromLegacy(s.op), p: idFromLegacy(s.p) };
    };
    const records: LiveRecord[] = [
      ...legacy.snapshot.strokes.map((stroke): LiveRecord => {
        const id = idFromLegacy(stroke.id);
        // The neon brush was removed before launch; the import reads it as pen (store/legacy.ts).
        const brush = (stroke.brush as string) === "neon" ? "pen" : stroke.brush;
        return { d: { ...stroke, brush, id }, id, k: "stroke", ...stamp(stroke.id) };
      }),
      ...legacy.snapshot.texts.map((text): LiveRecord => {
        const id = idFromLegacy(text.id);
        return { d: { ...text, id }, id, k: "text", ...stamp(text.id) };
      }),
      ...legacy.snapshot.images.map(({ src, ...image }): LiveRecord => {
        const id = idFromLegacy(image.id);
        // Phase 2 uploads the file; here only its hash matters.
        const bytes = Buffer.from(src.slice(src.indexOf(",") + 1), "base64");
        const file = { format: "jpeg" as const, hash: createHash("sha256").update(bytes).digest("hex"), height: 64, width: 96 };
        return { d: { ...image, file, id }, id, k: "image", ...stamp(image.id) };
      }),
    ];
    const tombstones = legacy.meta.records.filter((record) => record.x).map((record) => ({ c: record.c, id: idFromLegacy(record.id), p: idFromLegacy(record.p), x: 1 as const }));
    const bytes = encodeSnapshot({ records, tombstones });
    const read = decodeSnapshot(bytes);
    expect(toHex(encodeSnapshot(read))).toBe(toHex(bytes));
    expect(read.records).toHaveLength(7);
    expect(read.tombstones).toHaveLength(1);
    const board = boardOfRecords(read);
    // Drawn at 200% zoom: points 0.375 apart at least, so a step of 1/32.
    expect(board.strokes.slice(0, 3).map((stroke) => stroke.precision)).toEqual([5, 5, 5]);
    expect(board.strokes[3].precision).toBe(6); // a 61.3 square: 61.3 / 2048 ≥ 1/64
    expect(board.strokes[4].precision).toBe(1); // a single point, width 6: 6 / 8 ≥ 1/2
    expect(board.images[0].file.hash).toBe("3a07e9fa34ae22a164db2c4592a9c14706aa843613c0fa6572176950883e0633");
    expect(new Set(read.records.map((record) => record.id)).size).toBe(7);
  });
});

it("readers and writers agree on floats", () => {
  const writer = new Writer();
  for (const value of [0, -0, 1, -1.5, 5e-324, 1.7976931348623157e308, 0.1]) writer.f64(value);
  const reader = new Reader(writer.finish());
  expect([0, 0, 1, -1.5, 5e-324, 1.7976931348623157e308, 0.1].every((value) => Object.is(reader.f64(), value))).toBe(true);
  expect(toHex(f64(1.5))).toBe("000000000000f83f");
});
