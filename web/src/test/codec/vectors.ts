// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  canonicalColor,
  CodecError,
  crc32,
  decodeMessage,
  dequantize,
  encodeContent,
  encodePatch,
  encodeSnapshot,
  idFromLegacy,
  inferPrecision,
  mergeAll,
  precisionForZoom,
  quantize,
  quantizeOpacity,
  strokePrecision,
  toHex,
  unpack,
} from "../../app/_lib/codec";
import type { CodecItem, CodecStroke, LiveRecord, RecordSet, Tombstone } from "../../app/_lib/codec";
import { BACKGROUND_ID, DEFAULT_BACKGROUND, type BoardBackground } from "../../app/_lib/board/background";
import type { BoardComment } from "../../app/_lib/board/comments";
import { Reader, Writer } from "../../app/_lib/codec/bytes";
import { FORMAT_PALETTE, writeColor } from "../../app/_lib/codec/colors";
import { readItem, writeItem } from "../../app/_lib/codec/items";
import { createRng } from "../fixtures/rng";
import {
  cat,
  CONTENT,
  contentBody,
  deflated,
  deflateStoredBlock,
  DEVICE_A,
  DEVICE_B,
  f64,
  ID_1,
  ID_2,
  ID_3,
  imagePayload,
  item,
  oneRecord,
  PATCH,
  record,
  recordBody,
  SNAPSHOT,
  stored,
  strokePayload,
  textPayload,
  tombstone,
  v,
  z,
} from "./assemble";
import { itemToJson, messageToJson, plain, setToJson } from "./jsonModel";
import { RandomDevice, toSet } from "./randomModel";

/**
 * The cross-platform codec vectors (fixtures/codec/*.json). Expected values
 * come from this implementation; the hand-written checks that pin the
 * implementation to the spec are in the codec's own unit tests.
 */

// ── Numbers in JSON ─────────────────────────────────────────────────────

/** A double as its bit pattern (big-endian hex), with the value for readers. */
function double(value: number) {
  const bytes = new Uint8Array(8);
  new DataView(bytes.buffer).setFloat64(0, value, false);
  return { bits: toHex(bytes), value: Number.isFinite(value) ? value : String(value) };
}

const varintHex = (value: number) => toHex(v(value));

// ── primitives.json ─────────────────────────────────────────────────────

function primitives() {
  const P50 = 2 ** 50;
  const quantizeCases: [number, number][] = [
    [0, 3], [-0, 3], [1, 3], [-1, 3], [0.5, 0], [-0.5, 0], [1.5, 0], [-1.5, 0], [2.5, 0], [-2.5, 0],
    [0.49999999999999994, 0], [-0.49999999999999994, 0], [0.5000000000000001, 0],
    [0.0625, 3], [-0.0625, 3], [0.1875, 3], [-0.1875, 3], [0.06249999999999999, 3],
    [123.456, 3], [-123.456, 3], [1e-9, 3], [-1e-9, 3], [0.1, 13], [-0.1, 13], [1 / 3, 24], [-1 / 3, 24],
    [1, 24], [1, -16], [32768, -16], [-32768, -16], [32767.999, -16], [98304, -16], [4e15, -16], [5e-324, 24], [-5e-324, 24],
    [P50, 0], [-P50, 0], [P50 - 1, 0], [P50 - 0.5, 0], [P50 - 0.75, 0], [-(P50 - 0.5), 0], [P50 + 1, 0], [P50 / 8, 3], [P50 / 8 + 0.125, 3],
    [1e300, 3], [-1e300, 3], [1.7976931348623157e308, 24], [Infinity, 3], [-Infinity, 3], [NaN, 3],
    [987654321012.3457, 13], [-3200000000.7, 3], [0.0009765625, 10], [0.00048828125, 10], [-0.00048828125, 10],
  ];
  const zooms = [1, 1.0000001, 0.9999999, 0.125, 0.1250001, 0.5, 2, 1.6, 0.37, 37.5, 1024, 1023.9, 0.001, 256, 3, 1e-9, 1e9, 2097152, 2097153, 0.00000762939453125, 0, -1, Infinity, NaN];
  const opacities = [1, 0.05, 0.1, 0.15000000000000002, 0.5, 0.35, 0.7, 0.0024, 0.0025, 0.9974, 0.9975, 0.0074999, 0, -1, 2, NaN, Infinity, 0.3333333333333333];
  const widths = [1.5, 1, 0.5, 0.015625, 2, 600, 1.984375, 67108864, 67108864.015625, 2.7182818284590455, 1e-7, 0.01, 0.0078125, 1e20];
  const colours = [
    ...FORMAT_PALETTE,
    "#FFFFFF", "#fff", "#FFFF", "#ffffffff", "#333b61", "#ffde59", "#F5C542",
    "#ff0066", "#00FF99", "#abc", "#ABCD", "#12345678", "#FFFFFF80", "#0f08", "#000000", "#fffffe", "#ffffff00",
  ];
  const legacyIds = [
    "0123456789abcdef",
    "5d0e2f6c-9a41-4c7e-b3a8-0f6d2c1e9b47",
    "5D0E2F6C-9A41-4C7E-B3A8-0F6D2C1E9B47",
    "00000000-0000-0000-0000-000000000000",
    "ffffffff-ffff-4fff-bfff-ffffffffffff",
    "",
    "a",
    "local-device",
    "0123456789ABCDEF",
    "stroke:42",
    "smörgås 🎨",
  ];
  const stroke = (geometry: CodecStroke["geometry"], width = 1.5): CodecStroke => ({ brush: "pen", color: "#ffffff", geometry, id: ID_1, opacity: 1, width });
  const inferCases: CodecStroke[] = [
    stroke({ kind: "freehand", points: [{ x: 0, y: 0 }, { x: 0.75, y: 0 }, { x: 1.5, y: 0.4 }] }),
    stroke({ kind: "freehand", points: [{ x: 10.2, y: 5.1 }, { x: 10.2007, y: 5.1004 }, { x: 10.2015, y: 5.1009 }] }),
    stroke({ kind: "freehand", points: [{ x: 0, y: 0 }, { x: 750, y: 10 }, { x: 1500, y: 800 }] }),
    stroke({ kind: "freehand", points: [{ x: 3, y: 4 }] }),
    stroke({ kind: "freehand", points: [{ x: 3, y: 4 }] }, 600),
    stroke({ kind: "freehand", points: [{ x: 3, y: 4 }, { x: 3, y: 4 }, { x: 4, y: 4 }] }),
    stroke({ kind: "freehand", points: [{ x: 0, y: 0 }, { x: 1, y: 0 }, { x: 1.375, y: 0 }] }),
    stroke({ from: { x: 0, y: 0 }, kind: "line", to: { x: 100, y: 40 } }),
    stroke({ from: { x: 5, y: 5 }, kind: "line", to: { x: 5, y: 5 } }),
    stroke({ kind: "square", side: 61.3, x: 210.05, y: 40.95 }),
    stroke({ kind: "square", side: 2048, x: 0, y: 0 }),
    stroke({ kind: "square", side: 2049, x: 0, y: 0 }),
    stroke({ cx: 0, cy: 0, kind: "circle", r: 0.001 }),
    stroke({ cx: 0, cy: 0, kind: "circle", r: 1e7 }),
    stroke({ h: 10, kind: "triangle", w: 300, x: 1, y: 2 }),
    stroke({ kind: "rightTriangle", x0: 10, x1: -70, y0: 0, y1: 55 }),
    stroke({ kind: "polygon", points: [{ x: 0, y: 0 }, { x: 180, y: 30 }, { x: 164, y: 120 }, { x: 0, y: 0 }] }),
    stroke({ kind: "polygon", points: [{ x: 1, y: 1 }, { x: 1, y: 1 }, { x: 1, y: 1 }] }, 4),
  ];
  const fitCases: CodecStroke[] = [
    { ...stroke({ kind: "freehand", points: [{ x: 1e9, y: -1e9 }] }), precision: 20 },
    { ...stroke({ kind: "freehand", points: [{ x: 2 ** 26, y: 0 }] }), precision: 24 },
    { ...stroke({ kind: "freehand", points: [{ x: 2 ** 26 + 1, y: 0 }] }), precision: 24 },
    { ...stroke({ kind: "freehand", points: [{ x: 9.87654321e11, y: -1.23456789e11 }] }), precision: 13 },
    { ...stroke({ kind: "square", side: 1e16, x: 0, y: 0 }), precision: 3 },
    { ...stroke({ kind: "freehand", points: [{ x: 1e300, y: 0 }] }), precision: 3 },
    { ...stroke({ kind: "freehand", points: [{ x: 5, y: 5 }] }), precision: 99 },
    { ...stroke({ kind: "freehand", points: [{ x: 5, y: 5 }] }), precision: -99 },
    { ...stroke({ kind: "freehand", points: [{ x: 5, y: 5 }] }), precision: 2.5 },
  ];
  const crcInputs = ["", "00", "313233343536373839", "ffffffff", toHex(Uint8Array.from({ length: 256 }, (_, i) => i))];

  return {
    about: "spec/board-format.md §2–§5. A double is given as { bits (IEEE-754 binary64, big-endian hex), value }.",
    varint: [0, 1, 127, 128, 255, 300, 16383, 16384, 2097151, 2097152, 268435456, 4294967295, 4294967296, 2 ** 35, 2 ** 49, 2 ** 53 - 1].map((value) => ({ hex: varintHex(value), value })),
    varintInvalid: [
      { error: "truncated", hex: "" },
      { error: "truncated", hex: "80" },
      { error: "truncated", hex: "ffffff" },
      { error: "canonical", hex: "8000" },
      { error: "canonical", hex: "ff00" },
      { error: "canonical", hex: "80808000" },
      { error: "value", hex: "ffffffffffffff10" },
      { error: "value", hex: "ffffffffffffff7f" },
      { error: "value", hex: "808080808080808001" },
      { error: "value", hex: "ffffffffffffffffff01" },
    ],
    zigzag: [0, -1, 1, -2, 2, 63, -64, 64, -65, 1000, -1000, 2 ** 50, -(2 ** 50), 2 ** 51, -(2 ** 51), 2 ** 52 - 1, -(2 ** 52)].map((value) => ({ hex: toHex(z(value)), value })),
    quantize: quantizeCases.map(([value, precision]) => {
      const quantum = quantize(value, precision);
      return { ...double(value), precision, quantum, back: dequantize(quantum, precision) };
    }),
    precisionForZoom: zooms.map((zoom) => ({ ...double(zoom), precision: precisionForZoom(zoom) })),
    opacity: opacities.map((opacity) => ({ ...double(opacity), byte: quantizeOpacity(opacity) })),
    width: widths.map((width) => {
      const hex = toHex(writeItemHexOf({ ...stroke({ kind: "freehand", points: [{ x: 0, y: 0 }] }), width }).subarray(5, -4));
      return { ...double(width), hex };
    }),
    colour: colours.map((colour) => {
      const writer = new Writer();
      writeColor(writer, colour);
      return { canonical: canonicalColor(colour), colour, hex: toHex(writer.finish()) };
    }),
    colourInvalid: ["red", "", "#", "#12", "#12345", "#1234567", "#gggggg", "ffffff", "rgb(0,0,0)", "#123456789"],
    crc32: crcInputs.map((hex) => ({ crc: crc32(cat(hex)), hex })),
    idFromLegacy: legacyIds.map((legacy) => ({ id: idFromLegacy(legacy), legacy })),
    inferPrecision: inferCases.map((s) => ({ precision: inferPrecision(s), stroke: { geometry: s.geometry, width: s.width } })),
    strokePrecision: fitCases.map((s) => ({ precision: strokePrecision(s), stroke: { geometry: s.geometry, precision: s.precision, width: s.width } })),
  };
}

/** `kind, length, payload` of one item. */
function writeItemHexOf(d: CodecStroke): Uint8Array {
  const writer = new Writer();
  writeItem(writer, { d, id: d.id, k: "stroke" });
  return writer.finish();
}

// ── items.json ──────────────────────────────────────────────────────────

const HASH = "3a07e9fa34ae22a164db2c4592a9c14706aa843613c0fa6572176950883e0633";

function sampleItems(): { item: CodecItem; name: string }[] {
  const base = { brush: "pen" as const, color: "#ffffff", opacity: 1, width: 1.5 };
  const stroke = (name: string, id: string, rest: Partial<CodecStroke> & Pick<CodecStroke, "geometry">) => ({
    item: { d: { ...base, id, ...rest }, id, k: "stroke" as const },
    name,
  });
  return [
    stroke("a dot", ID_1, { geometry: { kind: "freehand", points: [{ x: 0, y: 0 }] }, precision: 3 }),
    stroke("freehand, values between grid steps", ID_1, {
      geometry: { kind: "freehand", points: [{ x: 10.03, y: -4.96 }, { x: 10.9, y: -4.1 }, { x: 12.0625, y: -3.0625 }, { x: 11.9375, y: -3.1875 }, { x: 300.5, y: 200.25 }] },
      precision: 3,
    }),
    stroke("highlighter, filled, custom colours, half opacity", ID_2, {
      brush: "highlighter",
      color: "#ff0066",
      fill: "#12345678",
      geometry: { kind: "freehand", points: [{ x: 1, y: 1 }, { x: 2, y: 1 }, { x: 2, y: 2 }, { x: 1, y: 1.1 }] },
      opacity: 0.5,
      precision: 5,
      width: 12,
    }),
    stroke("drawn at 1024x", ID_1, {
      color: "#f5c542",
      geometry: { kind: "freehand", points: [{ x: 40.09814453125, y: -19.70703125 }, { x: 40.0989, y: -19.7064 }, { x: 40.1001, y: -19.7059 }] },
      precision: 13,
      width: 1,
    }),
    stroke("drawn at 0.001x", ID_1, {
      geometry: { kind: "freehand", points: [{ x: -310200, y: -400 }, { x: -309450, y: 110 }, { x: -308700.5, y: 700 }] },
      precision: -6,
      width: 600,
    }),
    stroke("far away: precision lowered to fit", ID_1, {
      geometry: { kind: "freehand", points: [{ x: 9.87654321e11, y: -1.23456789e11 }, { x: 9.87654321e11 + 0.01, y: -1.23456789e11 - 0.01 }] },
      precision: 13,
    }),
    stroke("no precision: inferred from the point spacing", ID_1, {
      geometry: { kind: "freehand", points: [{ x: 5.2, y: 7.1 }, { x: 5.58, y: 7.3 }, { x: 5.96, y: 7.7 }] },
    }),
    stroke("line", ID_1, { geometry: { from: { x: -50, y: -50 }, kind: "line", to: { x: 50.3, y: 49.7 } }, precision: 3, width: 2.7182818284590455 }),
    stroke("square", ID_1, { fill: "#2563eb", geometry: { kind: "square", side: 61.3, x: 210.05, y: 40.95 }, precision: 4 }),
    stroke("circle", ID_1, { color: "#00a6a6", geometry: { cx: 960.2, cy: 300.7, kind: "circle", r: 70.33 }, precision: 3, width: 2.5 }),
    stroke("circle smaller than a grid step", ID_1, { geometry: { cx: 0, cy: 0, kind: "circle", r: 0.01 }, precision: 3 }),
    stroke("triangle", ID_1, { fill: "#FFDE59", geometry: { h: 55, kind: "triangle", w: 60, x: 170, y: 850 }, precision: 3 }),
    stroke("right triangle, dragged up and left", ID_1, { geometry: { kind: "rightTriangle", x0: 145, x1: 75, y0: 115, y1: 65 }, precision: 3 }),
    stroke("snapped rectangle (closed polygon)", ID_1, {
      color: "#7ac943",
      geometry: { kind: "polygon", points: [{ x: 880.4, y: 600.9 }, { x: 1060.1, y: 630.2 }, { x: 1044.6, y: 720.3 }, { x: 864.9, y: 691 }, { x: 880.4, y: 600.9 }] },
      precision: 3,
      width: 3,
    }),
    stroke("opacity 5%, hairline width", ID_1, { geometry: { kind: "freehand", points: [{ x: 1, y: 2 }] }, opacity: 0.05, precision: 3, width: 1e-7 }),
    {
      item: { d: { ...base, geometry: { kind: "freehand", points: [{ x: 1, y: 2 }] }, id: ID_1, precision: 3 }, extra: cat("deadbeef"), id: ID_1, k: "stroke" },
      name: "stroke with bytes appended by a newer version",
    },
    { item: { d: { color: "#ffffff", fontSize: 18, height: 80, id: ID_2, text: "Plain text", width: 260, x: 40, y: 40 }, id: ID_2, k: "text" }, name: "text" },
    {
      item: { d: { color: "#66bfbf", fontSize: 24, height: 110, id: ID_2, text: "$$\\int_0^\\infty e^{-x^2}\\,dx$$\nRäksmörgås 日本語 🎨 é", width: 380.5, x: -400.125, y: 160.1 }, id: ID_2, k: "text" },
      name: "text with LaTeX, a newline and several scripts",
    },
    { item: { d: { color: "#8a2be2", fontSize: 0.017578125, height: 0, id: ID_2, text: "", width: 0, x: -0, y: 1e300 }, id: ID_2, k: "text" }, name: "empty text, custom colour, negative zero x" },
    { item: { d: { color: "#ffffff", fontSize: 18, height: 80, id: ID_2, text: "﻿starts with U+FEFF, has a NUL \u0000", width: 260, x: 0, y: 0 }, id: ID_2, k: "text" }, name: "text starting with a byte order mark" },
    {
      item: { d: { file: { format: "jpeg", hash: HASH, height: 64, width: 96 }, height: 160, id: ID_3, layer: "behind", order: 1.25, width: 240, x: 300, y: 420 }, id: ID_3, k: "image" },
      name: "image behind the ink",
    },
    {
      item: { d: { file: { format: "png", hash: "909033c80e74508fb90f80bc893c5df9a3280a23893aa3cba724a2d75e938e1f", height: 1600, width: 1131 }, height: 0.05, id: ID_3, layer: "front", order: -123456789.125, width: 0.05, x: 40.4, y: -19.6 }, id: ID_3, k: "image" },
      name: "image in front, PNG, fractional order",
    },
    { item: { id: ID_3, k: "unknown", kind: 6, raw: cat("0102030405") }, name: "an item kind from a newer version" },
    { item: { id: ID_3, k: "unknown", kind: 300, raw: new Uint8Array(0) }, name: "an unknown kind with an empty payload" },
    { item: { d: { ...DEFAULT_BACKGROUND }, id: BACKGROUND_ID, k: "background" }, name: "background: the default, written out" },
    {
      item: { d: { color: "#ffffff", grid: true, lineOpacity: 0.04, major: false, margin: true, pattern: "lined", spacing: "large" }, id: BACKGROUND_ID, k: "background" },
      name: "background: white lined paper with a margin, faint lines",
    },
    {
      item: { d: { color: "#F6F0E1", grid: false, lineOpacity: 0.16, major: true, margin: false, pattern: "isometric", spacing: "small" }, id: BACKGROUND_ID, k: "background" },
      name: "background: blank cream (isometric kept for the Grid tile), colour in upper case",
    },
    { item: { d: { color: "#333b61", grid: true, lineOpacity: 1, major: true, margin: false, pattern: "dot", spacing: "medium" }, id: BACKGROUND_ID, k: "background" }, name: "background: navy dots, a palette colour" },
    { item: { d: { color: "#0a0b0c", grid: true, lineOpacity: 0, major: false, margin: false, pattern: "graph", spacing: "small" }, extra: cat("77"), id: BACKGROUND_ID, k: "background" }, name: "background with bytes appended by a newer version" },
    // Comments (§6.5): appended, so the indices above stay.
    { item: { d: { ...COMMENT_ROOT, id: ID_1 }, id: ID_1, k: "comment" }, name: "comment: a root pinned at (10, -2.5), the spec's example" },
    {
      item: { d: { anchor: { x: -1234.5625, y: 1e6 }, at: 0, author: "", edited: true, id: ID_2, resolved: true, root: null, text: "Löst ✅\nrad två" }, id: ID_2, k: "comment" },
      name: "comment: a resolved, edited root with no author, two lines and an emoji",
    },
    {
      item: { d: { anchor: null, at: 1733312060000, author: AUTHOR_B, edited: false, id: ID_3, resolved: false, root: ID_1, text: "a reply" }, id: ID_3, k: "comment" },
      name: "comment: a reply naming its root",
    },
    {
      item: { d: { anchor: null, at: 9007199254740991, author: AUTHOR_B, edited: true, id: ID_3, resolved: false, root: ID_1, text: "" }, extra: cat("0102"), id: ID_3, k: "comment" },
      name: "comment: an edited reply at the largest time, empty text, bytes appended by a newer version",
    },
  ];
}

const AUTHOR_A = "0b7c4f8e-0000-4000-8000-000000000001";
const AUTHOR_B = "f00dcafe-1234-4abc-9def-0123456789ab";
const COMMENT_ROOT = { anchor: { x: 10, y: -2.5 }, at: 1733312000123, author: AUTHOR_A, edited: false, resolved: false, root: null, text: "hé" };

function items() {
  return {
    about: "spec/board-format.md §6. `hex` is the item's `kind, length, payload`; decoding it with the item's id gives `decoded`; encoding `item` or `decoded` gives `hex`.",
    items: sampleItems().map(({ item, name }) => {
      const writer = new Writer();
      writeItem(writer, item);
      const bytes = writer.finish();
      return { name, item: itemToJson(item), hex: toHex(bytes), decoded: itemToJson(readItem(new Reader(bytes), item.id)) };
    }),
  };
}

// ── messages.json ───────────────────────────────────────────────────────

function messages() {
  const sample = sampleItems();
  const live = (index: number, id: string, stamps: { c: number; oc: number; op: string; p: string }): LiveRecord => {
    const source = sample[index].item;
    const moved = source.k === "unknown" ? { ...source, id } : { ...source, d: { ...source.d, id }, id };
    return { ...(moved as CodecItem), ...stamps } as LiveRecord;
  };
  const A = DEVICE_A;
  const B = DEVICE_B;
  const dead = (id: string, c: number, p: string): Tombstone => ({ c, id, p, x: 1 });

  const cases: { input: RecordSet | CodecItem[]; kind: "snapshot" | "patch" | "content"; name: string }[] = [
    { input: { records: [], tombstones: [] }, kind: "snapshot", name: "empty snapshot" },
    { input: { records: [], tombstones: [] }, kind: "patch", name: "empty patch" },
    { input: [], kind: "content", name: "empty content" },
    { input: { records: [live(0, ID_1, { c: 1, oc: 1, op: A, p: A })], tombstones: [] }, kind: "patch", name: "patch: one new stroke" },
    { input: { records: [], tombstones: [dead(ID_1, 2, A)] }, kind: "patch", name: "patch: one deletion" },
    {
      input: {
        records: [live(1, "00000000000000f1", { c: 41, oc: 7, op: B, p: A }), live(16, "00000000000000f2", { c: 42, oc: 42, op: A, p: A })],
        tombstones: [dead("00000000000000f4", 43, A), dead("00000000000000f3", 43, A)],
      },
      kind: "patch",
      name: "patch: an edit of another device's stroke, a new text, two deletions",
    },
    {
      // Given out of order on purpose: the encoder sorts.
      input: {
        records: [
          live(20, "00000000000000c3", { c: 9, oc: 5, op: A, p: B }),
          live(8, "00000000000000c2", { c: 3, oc: 3, op: B, p: B }),
          live(1, "00000000000000c9", { c: 3, oc: 3, op: A, p: A }),
          live(17, "00000000000000c1", { c: 12, oc: 3, op: A, p: B }),
          live(22, "00000000000000c5", { c: 6, oc: 6, op: B, p: B }),
          live(15, "00000000000000c4", { c: 2 ** 53 - 1, oc: 2 ** 40, op: A, p: A }),
        ],
        tombstones: [dead("00000000000000d2", 10, B), dead("00000000000000d1", 10, B), dead("00000000000000d3", 10, A), dead("00000000000000d0", 4, B)],
      },
      kind: "snapshot",
      name: "snapshot: every kind, two devices, ties in the order, tombstones",
    },
    {
      input: [sample[13].item, sample[16].item, sample[20].item].map((entry, i) => {
        const id = `00000000000000e${i}`;
        return (entry.k === "unknown" ? entry : { ...entry, d: { ...entry.d, id }, id }) as CodecItem;
      }),
      kind: "content",
      name: "content: a sticker with a stroke, a text and a picture",
    },
    {
      input: {
        records: [
          { ...(sample[24].item as LiveRecord), c: 9, oc: 2, op: B, p: A },
          live(0, ID_1, { c: 1, oc: 1, op: A, p: A }),
        ],
        tombstones: [],
      },
      kind: "snapshot",
      name: "snapshot: a board with a background (§6.4), changed by another device than the one that made it",
    },
    {
      input: {
        records: [
          live(0, ID_1, { c: 1, oc: 1, op: A, p: A }),
          live(sample.length - 4, ID_2, { c: 4, oc: 2, op: A, p: A }),
          { d: { ...COMMENT_ROOT, anchor: null, at: 1733312060000, author: AUTHOR_B, id: ID_3, root: ID_2, text: "a reply" }, id: ID_3, k: "comment", c: 3, oc: 3, op: B, p: B } as LiveRecord,
        ],
        tombstones: [],
      },
      kind: "snapshot",
      name: "snapshot: a stroke and a comment thread (§6.5): a root and a reply from another device",
    },
    {
      input: [
        { d: { ...(sample[16].item as Extract<CodecItem, { k: "text" }>).d, id: ID_2 }, id: ID_2, k: "text" },
        { id: ID_3, k: "unknown", kind: 9, raw: cat("cafe") },
        { d: { ...(sample[0].item as Extract<CodecItem, { k: "stroke" }>).d, id: ID_1 }, id: ID_1, k: "stroke" },
      ],
      kind: "content",
      name: "content: items keep the order given",
    },
  ];

  return {
    about:
      "spec/board-format.md §7–§9. Encoding `input` gives `canonical` (hex); decoding `canonical` gives `decoded`; encoding `decoded` gives `canonical` again. Byte strings in the model (`extra`, `raw`) are hex.",
    messages: cases.map(({ input, kind, name }) => {
      const bytes = Array.isArray(input) ? encodeContent(input) : kind === "patch" ? encodePatch(input) : encodeSnapshot(input);
      return {
        name,
        kind,
        input: Array.isArray(input) ? { items: input.map(itemToJson) } : setToJson(input),
        canonical: toHex(bytes),
        decoded: messageToJson(decodeMessage(bytes)),
      };
    }),
    compressed: compressedExamples(),
  };
}

/**
 * Messages in DEFLATE form. Their bytes are written out here, not produced
 * by a compressor, so the file is the same whatever zlib is installed.
 */
function compressedExamples() {
  const body = recordBody([DEVICE_A], [record(ID_1, item(1, strokePayload()))]);
  const canonical = stored(PATCH, body);
  const empty = recordBody([], []);
  return [
    { name: "one stroke, one stored DEFLATE block", canonical: toHex(canonical), compressed: toHex(deflated(PATCH, body, deflateStoredBlock(body))) },
    {
      name: "one stroke, two stored DEFLATE blocks",
      canonical: toHex(canonical),
      compressed: toHex(deflated(PATCH, body, cat([0x00, 0x05, 0x00, 0xfa, 0xff], body.subarray(0, 5), deflateStoredBlock(body.subarray(5))))),
    },
    // "000000" with fixed Huffman codes: three literal zeros and end-of-block.
    { name: "empty snapshot, fixed Huffman codes", canonical: toHex(stored(SNAPSHOT, empty)), compressed: toHex(deflated(SNAPSHOT, empty, cat("6360600000"))) },
    { name: "empty content, an empty stored block before the data", canonical: toHex(stored(CONTENT, cat("00"))), compressed: toHex(deflated(CONTENT, cat("00"), cat("00 0000 ffff".replace(/ /g, ""), deflateStoredBlock(cat("00"))))) },
  ];
}

// ── merge.json ──────────────────────────────────────────────────────────

function merges() {
  const rng = createRng(2026);
  const scenarios: { name: string; patches: RecordSet[]; snapshot: RecordSet | null }[] = [];

  // Two devices, saving in turn; each sees what was merged so far.
  const scripted = (name: string, saves: number, compactAt: number | null, devices: number) => {
    const actors = Array.from({ length: devices }, () => new RandomDevice(rng));
    let snapshot: RecordSet | null = null;
    let patches: RecordSet[] = [];
    const all: RecordSet[] = [];
    for (let i = 0; i < saves; i += 1) {
      const seen = new Map(mergeAll(null, all).records.map((r) => [r.id, r]));
      const patch = toSet(rng.pick(actors).save(seen, 3));
      all.push(patch);
      patches.push(patch);
      if (compactAt !== null && i === compactAt) {
        snapshot = mergeAll(snapshot, patches);
        patches = [];
      }
    }
    scenarios.push({ name, patches, snapshot });
  };
  scripted("no snapshot yet: patches only", 5, null, 1);
  scripted("snapshot then patches, one device", 8, 3, 1);
  scripted("snapshot then patches, two devices", 10, 4, 2);
  scripted("three devices, everything compacted but the last save", 12, 10, 3);

  // Hand-made conflicts.
  const dot = (id: string, x: number, stamps: { c: number; oc: number; op: string; p: string }): LiveRecord => ({
    d: { brush: "pen", color: "#ffffff", geometry: { kind: "freehand", points: [{ x, y: 0 }] }, id, opacity: 1, precision: 3, width: 1.5 },
    id,
    k: "stroke",
    ...stamps,
  });
  const paper = (patch: Partial<BoardBackground>, stamps: { c: number; oc: number; op: string; p: string }): LiveRecord => ({
    d: { ...DEFAULT_BACKGROUND, ...patch },
    id: BACKGROUND_ID,
    k: "background",
    ...stamps,
  });
  const note = (id: string, stamps: { c: number; oc: number; op: string; p: string }, patch: Partial<BoardComment>): LiveRecord => ({
    d: { ...COMMENT_ROOT, anchor: null, root: ID_1, ...patch, id },
    id,
    k: "comment",
    ...stamps,
  });
  const A = DEVICE_A;
  const B = DEVICE_B;
  const base: RecordSet = { records: [dot(ID_1, 1, { c: 1, oc: 1, op: A, p: A }), dot(ID_2, 2, { c: 2, oc: 2, op: A, p: A })], tombstones: [] };
  scenarios.push(
    {
      name: "both devices move the same stroke: the higher clock wins",
      patches: [{ records: [dot(ID_1, 10, { c: 5, oc: 1, op: A, p: A })], tombstones: [] }, { records: [dot(ID_1, 20, { c: 4, oc: 1, op: A, p: B })], tombstones: [] }],
      snapshot: base,
    },
    {
      name: "equal clocks: the higher device id wins",
      patches: [{ records: [dot(ID_1, 10, { c: 5, oc: 1, op: A, p: A })], tombstones: [] }, { records: [dot(ID_1, 20, { c: 5, oc: 1, op: A, p: B })], tombstones: [] }],
      snapshot: base,
    },
    {
      name: "a late edit does not bring back a deleted stroke",
      patches: [{ records: [], tombstones: [{ c: 6, id: ID_1, p: B, x: 1 }] }, { records: [dot(ID_1, 10, { c: 4, oc: 1, op: A, p: A })], tombstones: [] }],
      snapshot: base,
    },
    {
      name: "an undo after the deletion does bring it back",
      patches: [{ records: [], tombstones: [{ c: 6, id: ID_1, p: B, x: 1 }] }, { records: [dot(ID_1, 1, { c: 7, oc: 1, op: A, p: B })], tombstones: [] }],
      snapshot: base,
    },
    {
      name: "the tombstone is in the snapshot; an old patch is stored again after compaction",
      patches: [{ records: [dot(ID_2, 30, { c: 3, oc: 2, op: A, p: B })], tombstones: [] }, { records: [dot(ID_3, 3, { c: 4, oc: 4, op: B, p: B })], tombstones: [] }],
      snapshot: { records: [dot(ID_1, 1, { c: 1, oc: 1, op: A, p: A })], tombstones: [{ c: 5, id: ID_2, p: A, x: 1 }] },
    },
    {
      name: "the same patch twice",
      patches: [{ records: [dot(ID_3, 3, { c: 3, oc: 3, op: B, p: B })], tombstones: [] }, { records: [dot(ID_3, 3, { c: 3, oc: 3, op: B, p: B })], tombstones: [] }],
      snapshot: base,
    },
    {
      name: "both devices change the background: the later write wins, its creation stamp stays",
      patches: [
        { records: [paper({ color: "#ffffff", pattern: "lined" }, { c: 8, oc: 3, op: A, p: B })], tombstones: [] },
        { records: [paper({ color: "#f6f0e1", pattern: "dot" }, { c: 6, oc: 3, op: A, p: A })], tombstones: [] },
      ],
      snapshot: { records: [...base.records, paper({}, { c: 3, oc: 3, op: A, p: A })], tombstones: [] },
    },
    {
      name: "comments: two replies written at once both survive; a resolve and an edit of the root, the later wins",
      patches: [
        { records: [note(ID_2, { c: 5, oc: 5, op: A, p: A }, { at: 2000, author: AUTHOR_A, text: "reply from A" }), note(ID_1, { c: 6, oc: 3, op: A, p: A }, { anchor: { x: 10, y: -2.5 }, resolved: true, root: null })], tombstones: [] },
        { records: [note(ID_3, { c: 5, oc: 5, op: B, p: B }, { at: 2000, author: AUTHOR_B, text: "reply from B" }), note(ID_1, { c: 5, oc: 3, op: A, p: B }, { anchor: { x: 10, y: -2.5 }, edited: true, root: null, text: "hé!" })], tombstones: [] },
      ],
      snapshot: { records: [note(ID_1, { c: 3, oc: 3, op: A, p: A }, { anchor: { x: 10, y: -2.5 }, root: null })], tombstones: [] },
    },
    {
      name: "comments: a reply written while the thread is deleted is kept as a record (an orphan)",
      patches: [
        { records: [], tombstones: [{ c: 7, id: ID_1, p: A, x: 1 }, { c: 8, id: ID_2, p: A, x: 1 }] },
        { records: [note(ID_3, { c: 6, oc: 6, op: B, p: B }, { at: 3000, author: AUTHOR_B, text: "late reply" })], tombstones: [] },
      ],
      snapshot: { records: [note(ID_1, { c: 3, oc: 3, op: A, p: A }, { anchor: { x: 10, y: -2.5 }, root: null }), note(ID_2, { c: 4, oc: 4, op: A, p: A }, { text: "first reply" })], tombstones: [] },
    },
    {
      name: "a stroke drawn offline lands between its neighbours in the paint order",
      patches: [{ records: [dot(ID_3, 3, { c: 1, oc: 1, op: B, p: B })], tombstones: [] }],
      snapshot: base,
    }
  );

  return {
    about:
      "spec/board-format.md §9. Decode `snapshot` (null: none yet) and each of `patches` (hex, canonical form), merge per item id keeping the record with the higher (c, p), and encode the result as a snapshot: it equals `merged`. Any order of the patches gives the same bytes. `strokes`, `texts`, `images`, `comments` are the ids on the board in creation order.",
    merges: scenarios.map(({ name, patches, snapshot }) => {
      const merged = mergeAll(snapshot, patches);
      const ids = (k: string) => merged.records.filter((r) => r.k === k).map((r) => r.id);
      return {
        name,
        snapshot: snapshot ? toHex(encodeSnapshot(snapshot)) : null,
        patches: patches.map((patch) => toHex(encodePatch(patch))),
        merged: toHex(encodeSnapshot(merged)),
        strokes: ids("stroke"),
        texts: ids("text"),
        images: ids("image"),
        comments: ids("comment"),
      };
    }),
  };
}

// ── malformed.json ──────────────────────────────────────────────────────

const AUTHOR_HEX = "0b7c4f8e000040008000000000000001";

/** A comment payload: `flags`, the author, at = 1, then an anchor (root) or `root`, text "x". */
function comment(flags: string, root?: string): Uint8Array {
  return Number.parseInt(flags, 16) & 1 ? cat(flags, AUTHOR_HEX, v(1), f64(1), f64(2), "0178") : cat(flags, AUTHOR_HEX, v(1), root ?? ID_2, "0178");
}

function malformedCases(): { error: string; message: Uint8Array; name: string }[] {
  const dot = item(1, strokePayload());
  const good = recordBody([DEVICE_A], [record(ID_1, dot)]);
  const stroke = (parts: Parameters<typeof strokePayload>[0]) => oneRecord(item(1, strokePayload(parts)));
  const text = (parts: Parameters<typeof textPayload>[0]) => oneRecord(item(2, textPayload(parts)));
  const image = (parts: Parameters<typeof imagePayload>[0]) => oneRecord(item(3, imagePayload(parts)));
  const background = (payload: string) => snap(recordBody([DEVICE_A], [record(BACKGROUND_ID, item(4, cat(payload)))]));
  const snap = (body: Uint8Array) => stored(SNAPSHOT, body);
  const numbers = (...values: number[]) => cat(...values.map(f64));
  const validMessage = snap(good);
  const flipped = validMessage.slice();
  flipped[flipped.length - 1] ^= 0x01;
  const stream = deflateStoredBlock(good);

  return [
    // Header
    { error: "magic", message: cat(""), name: "empty input" },
    { error: "magic", message: cat("4143"), name: "two bytes" },
    { error: "magic", message: stored(SNAPSHOT, good, { magic: "414358" }), name: "wrong magic" },
    { error: "magic", message: cat("7b22"), name: "JSON, not a board message" },
    { error: "truncated", message: cat("414342"), name: "magic only" },
    { error: "truncated", message: cat("4143420101"), name: "header cut before the flags" },
    { error: "version", message: stored(SNAPSHOT, good, { version: 0 }), name: "version 0" },
    { error: "version", message: stored(SNAPSHOT, good, { version: 2 }), name: "version 2" },
    { error: "kind", message: stored(SNAPSHOT, good, { kind: 0 }), name: "message kind 0" },
    { error: "kind", message: stored(SNAPSHOT, good, { kind: 4 }), name: "message kind 4" },
    { error: "flags", message: stored(SNAPSHOT, good, { flags: 0x02 }), name: "reserved flag bit 1" },
    { error: "flags", message: stored(SNAPSHOT, good, { flags: 0x81 }), name: "reserved flag bit 7 with DEFLATE" },
    { error: "canonical", message: stored(SNAPSHOT, good, { length: [0x80 | good.length, 0x00] }), name: "body length not in shortest form" },
    { error: "too-large", message: stored(SNAPSHOT, good, { length: v(268435457) }), name: "body length over 256 MiB" },
    { error: "truncated", message: cat("414342010100", v(good.length), "aabb"), name: "header cut inside the CRC" },
    { error: "truncated", message: validMessage.subarray(0, validMessage.length - 1), name: "stored body one byte short" },
    { error: "trailing", message: cat(validMessage, "00"), name: "one byte after the stored body" },
    { error: "checksum", message: flipped, name: "one bit of the body flipped" },
    { error: "checksum", message: stored(SNAPSHOT, good, { crc: 0 }), name: "CRC field zeroed" },
    // DEFLATE form
    { error: "inflate", message: deflated(SNAPSHOT, good, cat("ffffffffffff")), name: "not a DEFLATE stream" },
    { error: "inflate", message: deflated(SNAPSHOT, good, cat("")), name: "empty DEFLATE stream" },
    { error: "inflate", message: deflated(SNAPSHOT, good, stream.subarray(0, stream.length - 3)), name: "DEFLATE stream cut short" },
    { error: "inflate", message: deflated(SNAPSHOT, good, stream, { length: v(good.length - 1) }), name: "inflates to more than the declared length" },
    { error: "inflate", message: deflated(SNAPSHOT, good, stream, { length: v(good.length + 1) }), name: "inflates to less than the declared length" },
    { error: "inflate", message: deflated(SNAPSHOT, good, cat(stream, "00")), name: "a byte after the end of the DEFLATE stream" },
    { error: "checksum", message: deflated(SNAPSHOT, good, stream, { crc: 1 }), name: "DEFLATE form with a wrong CRC" },
    // Record-set body
    { error: "truncated", message: snap(cat("")), name: "empty body" },
    { error: "truncated", message: snap(cat("0000")), name: "body ends before the tombstone count" },
    { error: "truncated", message: snap(cat("02", DEVICE_A)), name: "device count runs past the body" },
    { error: "truncated", message: snap(cat("00", "05", "0000")), name: "record count runs past the body" },
    { error: "truncated", message: snap(cat("00", "00", "03", "0000")), name: "tombstone count runs past the body" },
    { error: "canonical", message: snap(cat("8000", "00", "00")), name: "device count not in shortest form" },
    { error: "value", message: snap(cat("808080808080808001", "00", "00")), name: "a nine-byte varint" },
    { error: "value", message: snap(cat("ffffffffffffff7f", "00", "00")), name: "a varint over 2^53 - 1" },
    { error: "canonical", message: snap(recordBody([DEVICE_B, DEVICE_A], [record(ID_1, dot, { op: 0, p: 1 })])), name: "device table not ascending" },
    { error: "canonical", message: snap(recordBody([DEVICE_A, DEVICE_A], [record(ID_1, dot, { op: 0, p: 1 })])), name: "device listed twice" },
    { error: "canonical", message: snap(recordBody([DEVICE_A, DEVICE_B], [record(ID_1, dot)])), name: "device table has an unused entry" },
    { error: "value", message: snap(recordBody([DEVICE_A], [record(ID_1, dot, { op: 1 })])), name: "creator index outside the device table" },
    { error: "value", message: snap(recordBody([DEVICE_A], [record(ID_1, dot, { p: 5 })])), name: "writer index outside the device table" },
    { error: "value", message: snap(recordBody([], [], [tombstone(ID_1)])), name: "tombstone with an empty device table" },
    { error: "canonical", message: snap(recordBody([DEVICE_A], [record(ID_2, dot), record(ID_1, dot, { step: 0 })])), name: "records with equal oc and op, ids descending" },
    { error: "canonical", message: snap(recordBody([DEVICE_A, DEVICE_B], [record(ID_1, dot, { op: 1, p: 1 }), record(ID_2, dot, { step: 0 })])), name: "records with equal oc, devices descending" },
    { error: "value", message: snap(recordBody([DEVICE_A], [record(ID_1, dot), record(ID_1, dot)])), name: "the same id on two records" },
    { error: "value", message: snap(recordBody([DEVICE_A], [record(ID_1, dot)], [tombstone(ID_1)])), name: "an id both live and deleted" },
    { error: "value", message: snap(recordBody([DEVICE_A], [], [tombstone(ID_1), tombstone(ID_1)])), name: "the same id on two tombstones" },
    { error: "canonical", message: snap(recordBody([DEVICE_A], [], [tombstone(ID_2), tombstone(ID_1, { step: 0 })])), name: "tombstones with equal c and p, ids descending" },
    { error: "value", message: snap(recordBody([DEVICE_A], [record(ID_1, dot, { step: 2 ** 53 - 1 }), record(ID_2, dot, { step: 1 })])), name: "creation clock over 2^53 - 1" },
    { error: "value", message: snap(recordBody([DEVICE_A], [record(ID_1, dot, { dc: 2 ** 53 - 1 })])), name: "write clock over 2^53 - 1" },
    { error: "value", message: snap(recordBody([DEVICE_A], [], [tombstone(ID_1, { step: 2 ** 53 - 1 }), tombstone(ID_2)])), name: "tombstone clock over 2^53 - 1" },
    { error: "trailing", message: snap(cat(good, "00")), name: "a byte after the tombstones" },
    { error: "value", message: oneRecord(item(0, "")), name: "item kind 0" },
    { error: "value", message: oneRecord(cat(v(4294967296), "00")), name: "item kind over 2^32 - 1" },
    { error: "truncated", message: oneRecord(cat("01", v(200), strokePayload())), name: "item length runs past the body" },
    // Strokes
    { error: "truncated", message: oneRecord(item(1, "")), name: "empty stroke payload" },
    { error: "value", message: stroke({ flags: 0x20 }), name: "reserved stroke flag" },
    { error: "value", message: stroke({ flags: 0x07 }), name: "geometry kind 7" },
    { error: "value", message: stroke({ color: "0f" }), name: "palette index 15" },
    { error: "value", message: stroke({ color: "fe" }), name: "palette index 254" },
    { error: "canonical", message: stroke({ color: "ffffffffff" }), name: "white written as RGBA" },
    { error: "canonical", message: stroke({ flags: 0x10, fill: "ff333b61ff" }), name: "a palette fill written as RGBA" },
    { error: "truncated", message: stroke({ color: "ffaabb", opacity: 200, width: "", precision: "", geometry: "" }), name: "RGBA colour cut short" },
    { error: "value", message: stroke({ opacity: 201 }), name: "opacity 201" },
    { error: "value", message: stroke({ width: v(4294967297) }), name: "compact width over 2^32" },
    { error: "canonical", message: stroke({ width: cat("00", f64(1.5)) }), name: "width 1.5 written as a float" },
    { error: "value", message: stroke({ width: cat("00", f64(0)) }), name: "width 0" },
    { error: "value", message: stroke({ width: cat("00", f64(-2.5)) }), name: "negative width" },
    { error: "value", message: stroke({ width: cat("00", f64(NaN)) }), name: "width NaN" },
    { error: "value", message: stroke({ precision: z(25) }), name: "precision 25" },
    { error: "value", message: stroke({ precision: z(-17) }), name: "precision -17" },
    { error: "value", message: stroke({ geometry: v(0) }), name: "freehand with no points" },
    { error: "value", message: stroke({ flags: 0x06, geometry: cat(v(2), z(0), z(0), z(8), z(8)) }), name: "polygon with two points" },
    { error: "truncated", message: stroke({ geometry: cat(v(3), z(0), z(0)) }), name: "point count runs past the item" },
    { error: "truncated", message: stroke({ geometry: cat(v(2), z(0), z(0), z(5)) }), name: "item ends in the middle of a point" },
    { error: "value", message: stroke({ geometry: cat(v(1), z(2 ** 50 + 1), z(0)) }), name: "first point outside 2^50" },
    { error: "value", message: stroke({ geometry: cat(v(2), z(2 ** 50), z(0), z(1), z(0)) }), name: "a delta carries a point outside 2^50" },
    { error: "value", message: stroke({ geometry: cat(v(2), z(0), z(-(2 ** 50)), z(0), z(-1)) }), name: "a delta carries y below -2^50" },
    { error: "value", message: stroke({ flags: 0x02, geometry: cat(z(0), z(0), v(0)) }), name: "square with side 0" },
    { error: "value", message: stroke({ flags: 0x03, geometry: cat(z(0), z(0), v(2 ** 50 + 1)) }), name: "circle radius over 2^50" },
    { error: "value", message: stroke({ flags: 0x04, geometry: cat(z(0), z(0), v(4), v(0)) }), name: "triangle with height 0" },
    { error: "truncated", message: stroke({ flags: 0x01, geometry: cat(z(0), z(0), z(4)) }), name: "line missing its last coordinate" },
    { error: "value", message: stroke({ flags: 0x05, geometry: cat(z(2 ** 50), z(0), z(1), z(0)) }), name: "right triangle corner outside 2^50" },
    // Texts
    { error: "value", message: text({ numbers: numbers(NaN, 0, 260, 80, 18) }), name: "text x is NaN" },
    { error: "value", message: text({ numbers: numbers(0, 0, 260, Infinity, 18) }), name: "text height is infinite" },
    { error: "canonical", message: text({ numbers: numbers(0, -0, 260, 80, 18) }), name: "text y is negative zero" },
    { error: "utf8", message: text({ text: "ff" }), name: "text byte 0xFF" },
    { error: "utf8", message: text({ text: "c080" }), name: "overlong encoding of NUL" },
    { error: "utf8", message: text({ text: "eda080" }), name: "an encoded surrogate" },
    { error: "utf8", message: text({ text: "e282" }), name: "a sequence cut short" },
    { error: "utf8", message: text({ text: "f4908080" }), name: "a code point over U+10FFFF" },
    { error: "truncated", message: text({ textLength: v(3) }), name: "text length runs past the item" },
    { error: "truncated", message: oneRecord(item(2, cat("00", f64(0), f64(0)))), name: "text payload cut inside the numbers" },
    // Images
    { error: "value", message: image({ layer: 2 }), name: "layer 2" },
    { error: "value", message: image({ format: 2 }), name: "image format 2" },
    { error: "value", message: image({ pixels: cat(v(0), v(64)) }), name: "pixel width 0" },
    { error: "value", message: image({ pixels: cat(v(96), v(4294967296)) }), name: "pixel height over 2^32 - 1" },
    { error: "value", message: image({ numbers: numbers(0, 0, 96, 64, Infinity) }), name: "order is infinite" },
    { error: "canonical", message: image({ numbers: numbers(-0, 0, 96, 64, 0) }), name: "image x is negative zero" },
    { error: "truncated", message: oneRecord(item(3, cat("0000", "ab".repeat(20)))), name: "image payload cut inside the hash" },
    // Background (§6.4)
    { error: "value", message: background("0800ff000000ff0110"), name: "background: reserved flag bit 3" },
    { error: "value", message: background("0305ff000000ff0110"), name: "background: pattern 5" },
    { error: "value", message: background("0300ff000000ff0310"), name: "background: spacing 3" },
    { error: "value", message: background("0300ff000000ff01c9"), name: "background: line opacity 201" },
    { error: "value", message: background("0300ff00000080 0110".replace(" ", "")), name: "background: a colour that is not opaque" },
    { error: "canonical", message: background("0300ffffffffff0110"), name: "background: white written as RGBA" },
    { error: "truncated", message: background("0300ff000000ff01"), name: "background: payload cut before the line opacity" },
    { error: "value", message: oneRecord(item(4, cat("0300ff000000ff0110"))), name: "background: a kind-4 item with another id" },
    { error: "value", message: stored(CONTENT, contentBody([[BACKGROUND_ID, item(4, cat("0300ff000000ff0110"))]])), name: "content: a background" },
    // Comments (§6.5)
    { error: "value", message: oneRecord(item(5, comment("09"))), name: "comment: reserved flag bit 3" },
    { error: "value", message: oneRecord(item(5, comment("02", ID_2))), name: "comment: a reply marked resolved" },
    { error: "value", message: oneRecord(item(5, comment("00", ID_1))), name: "comment: a reply naming itself as its root" },
    { error: "value", message: oneRecord(item(5, cat("01", AUTHOR_HEX, v(1), f64(Infinity), f64(0), "00"))), name: "comment: an anchor that is not finite" },
    { error: "truncated", message: oneRecord(item(5, cat("01", AUTHOR_HEX, v(1), f64(1)))), name: "comment: payload cut inside the anchor" },
    { error: "utf8", message: oneRecord(item(5, cat("01", AUTHOR_HEX, v(1), f64(1), f64(2), "01ff"))), name: "comment: text that is not UTF-8" },
    { error: "value", message: stored(CONTENT, contentBody([[ID_1, item(5, comment("01"))]])), name: "content: a comment" },
    // Content
    { error: "truncated", message: stored(CONTENT, cat("")), name: "content: empty body" },
    { error: "truncated", message: stored(CONTENT, cat("02", ID_1, dot)), name: "content: count runs past the body" },
    { error: "value", message: stored(CONTENT, contentBody([[ID_1, dot], [ID_1, dot]])), name: "content: the same id twice" },
    { error: "trailing", message: stored(CONTENT, cat(contentBody([[ID_1, dot]]), "00")), name: "content: a byte after the items" },
  ];
}

export async function malformed() {
  const cases = malformedCases();
  const out = [];
  for (const { error, message, name } of cases) {
    let actual = "none";
    try {
      await unpack(message);
    } catch (thrown) {
      actual = thrown instanceof CodecError ? thrown.code : `not a CodecError: ${String(thrown)}`;
    }
    // The expectation above is written from the spec; the decoder must agree.
    if (actual !== error) throw new Error(`malformed vector "${name}": the spec says ${error}, the decoder says ${actual}`);
    out.push({ name, error, hex: toHex(message) });
  }
  return {
    about: "spec/board-format.md §10. Each `hex` is a whole message with exactly one defect; decoding it must fail with `error`.",
    malformed: out,
  };
}

const json = (value: unknown) => `${JSON.stringify(plain(value), null, 1)}\n`;

/** One object per line under each top-level list: readable and compact. */
function listPerLine(value: Record<string, unknown>): string {
  const parts = Object.entries(value).map(([key, entry]) => {
    if (Array.isArray(entry) && entry.length > 0) return ` ${JSON.stringify(key)}: [\n${entry.map((e) => `  ${JSON.stringify(e)}`).join(",\n")}\n ]`;
    return ` ${JSON.stringify(key)}: ${JSON.stringify(entry)}`;
  });
  return `{\n${parts.join(",\n")}\n}\n`;
}

/** Every JSON vector file, by path under fixtures/. */
export async function vectorFiles(): Promise<Record<string, string>> {
  return {
    "codec/items.json": json(items()),
    "codec/malformed.json": listPerLine(await malformed()),
    "codec/merge.json": json(merges()),
    "codec/messages.json": json(messages()),
    "codec/primitives.json": listPerLine(plain(primitives())),
  };
}
