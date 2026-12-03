// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Point, StrokeGeometry } from "../board/types";
import { fromHex, Reader, toHex, Writer } from "./bytes";
import { readColor, writeColor } from "./colors";
import { fail } from "./errors";
import {
  clampPrecision,
  dequantize,
  fitPrecision,
  geometryNumbers,
  inferPrecision,
  MAX_PRECISION,
  MAX_QUANTUM,
  MIN_PRECISION,
  quantize,
} from "./quantize";
import type { CodecImage, CodecItem, CodecStroke, CodecText } from "./types";

/**
 * Item payloads (spec/board-format.md §6): what is inside a record's
 * length-prefixed body for each kind.
 */

export const KIND_STROKE = 1;
export const KIND_TEXT = 2;
export const KIND_IMAGE = 3;

const GEOMETRY_KINDS = ["freehand", "line", "square", "circle", "triangle", "rightTriangle", "polygon"] as const;
const BRUSH_NEON = 0x08;
const HAS_FILL = 0x10;
const OPACITY_STEPS = 200;
const WIDTH_SCALE = 64;
const MAX_COMPACT_WIDTH = 4294967296;

// ── Small encodings ─────────────────────────────────────────────────────

/** Opacity in 1/200 steps: floor(opacity × 200 + 0.5), kept within 0 … 200. */
export function quantizeOpacity(opacity: number): number {
  const scaled = opacity * OPACITY_STEPS;
  if (scaled !== scaled || scaled <= 0) return 0;
  if (scaled >= OPACITY_STEPS) return OPACITY_STEPS;
  return Math.floor(scaled + 0.5);
}

const compactWidth = (width: number) => {
  const scaled = width * WIDTH_SCALE;
  return Number.isInteger(scaled) && scaled >= 1 && scaled <= MAX_COMPACT_WIDTH ? scaled : 0;
};

export function writeWidth(writer: Writer, width: number) {
  if (!(width > 0) || width === Infinity) fail("model", `stroke width must be positive and finite: ${width}`);
  const compact = compactWidth(width);
  writer.varint(compact);
  if (compact === 0) writer.f64(width);
}

export function readWidth(reader: Reader): number {
  const compact = reader.varint();
  if (compact > MAX_COMPACT_WIDTH) fail("value", "compact width over 2^32");
  if (compact > 0) return compact / WIDTH_SCALE;
  const width = reader.f64();
  if (!(width > 0)) fail("value", "stroke width is not positive");
  if (compactWidth(width) !== 0) fail("canonical", "a width with a compact form written as a float");
  return width;
}

/** A coordinate that must stay within ±2^50 after adding a delta. */
function inRange(quantum: number): number {
  if (quantum > MAX_QUANTUM || quantum < -MAX_QUANTUM) fail("value", "coordinate outside ±2^50");
  return quantum;
}

function readSize(reader: Reader): number {
  const size = reader.varint();
  if (size === 0 || size > MAX_QUANTUM) fail("value", "a size must be 1 … 2^50");
  return size;
}

// ── Strokes ─────────────────────────────────────────────────────────────

function writePoints(writer: Writer, points: Point[], precision: number) {
  writer.varint(points.length);
  let px = 0;
  let py = 0;
  for (const point of points) {
    const x = quantize(point.x, precision);
    const y = quantize(point.y, precision);
    writer.zigzag(x - px);
    writer.zigzag(y - py);
    px = x;
    py = y;
  }
}

function readPoints(reader: Reader, precision: number, min: number): Point[] {
  const count = reader.varint();
  if (count < min) fail("value", `a path needs at least ${min} point(s)`);
  if (count * 2 > reader.remaining) fail("truncated", "point count runs past the item");
  const points = new Array<Point>(count);
  let x = 0;
  let y = 0;
  for (let i = 0; i < count; i += 1) {
    x = inRange(x + reader.zigzag());
    y = inRange(y + reader.zigzag());
    points[i] = { x: dequantize(x, precision), y: dequantize(y, precision) };
  }
  return points;
}

/** The precision a stroke is written with (spec §4.3). */
export function strokePrecision(stroke: CodecStroke): number {
  const asked = stroke.precision === undefined ? inferPrecision(stroke) : clampPrecision(stroke.precision);
  let maxAbs = 0;
  for (const value of geometryNumbers(stroke.geometry)) {
    const abs = Math.abs(value);
    if (abs > maxAbs) maxAbs = abs;
  }
  return fitPrecision(asked, maxAbs);
}

function writeStroke(writer: Writer, stroke: CodecStroke) {
  const geometry = stroke.geometry;
  const kind = GEOMETRY_KINDS.indexOf(geometry?.kind);
  if (kind < 0) fail("model", `unknown geometry: ${String(geometry?.kind)}`);
  if (stroke.brush !== "pen" && stroke.brush !== "neon") fail("model", `unknown brush: ${String(stroke.brush)}`);
  const precision = strokePrecision(stroke);
  const q = (value: number) => quantize(value, precision);
  const size = (value: number) => Math.max(1, q(value));

  writer.u8(kind | (stroke.brush === "neon" ? BRUSH_NEON : 0) | (stroke.fill !== undefined ? HAS_FILL : 0));
  writeColor(writer, stroke.color);
  if (stroke.fill !== undefined) writeColor(writer, stroke.fill);
  writer.u8(quantizeOpacity(stroke.opacity));
  writeWidth(writer, stroke.width);
  writer.zigzag(precision);

  switch (geometry.kind) {
    case "freehand":
    case "polygon": {
      const min = geometry.kind === "freehand" ? 1 : 3;
      if (!Array.isArray(geometry.points) || geometry.points.length < min) fail("model", `${geometry.kind} needs at least ${min} point(s)`);
      writePoints(writer, geometry.points, precision);
      break;
    }
    case "line": {
      const x = q(geometry.from.x);
      const y = q(geometry.from.y);
      writer.zigzag(x);
      writer.zigzag(y);
      writer.zigzag(q(geometry.to.x) - x);
      writer.zigzag(q(geometry.to.y) - y);
      break;
    }
    case "square":
      writer.zigzag(q(geometry.x));
      writer.zigzag(q(geometry.y));
      writer.varint(size(geometry.side));
      break;
    case "circle":
      writer.zigzag(q(geometry.cx));
      writer.zigzag(q(geometry.cy));
      writer.varint(size(geometry.r));
      break;
    case "triangle":
      writer.zigzag(q(geometry.x));
      writer.zigzag(q(geometry.y));
      writer.varint(size(geometry.w));
      writer.varint(size(geometry.h));
      break;
    case "rightTriangle": {
      const x0 = q(geometry.x0);
      const y0 = q(geometry.y0);
      writer.zigzag(x0);
      writer.zigzag(y0);
      writer.zigzag(q(geometry.x1) - x0);
      writer.zigzag(q(geometry.y1) - y0);
      break;
    }
  }
}

function readStroke(reader: Reader, id: string): CodecStroke {
  const flags = reader.u8();
  if (flags & 0xe0) fail("value", "reserved stroke flag set");
  const kind = GEOMETRY_KINDS[flags & 0x07];
  if (!kind) fail("value", "unknown geometry kind");
  const color = readColor(reader);
  const fill = flags & HAS_FILL ? readColor(reader) : undefined;
  const opacityByte = reader.u8();
  if (opacityByte > OPACITY_STEPS) fail("value", "opacity over 200");
  const width = readWidth(reader);
  const precision = reader.zigzag();
  if (precision < MIN_PRECISION || precision > MAX_PRECISION) fail("value", "precision outside -16 … 24");
  const d = (quantum: number) => dequantize(quantum, precision);

  let geometry: StrokeGeometry;
  switch (kind) {
    case "freehand":
      geometry = { kind, points: readPoints(reader, precision, 1) };
      break;
    case "polygon":
      geometry = { kind, points: readPoints(reader, precision, 3) };
      break;
    case "line": {
      const x = inRange(reader.zigzag());
      const y = inRange(reader.zigzag());
      const tx = inRange(x + reader.zigzag());
      const ty = inRange(y + reader.zigzag());
      geometry = { from: { x: d(x), y: d(y) }, kind, to: { x: d(tx), y: d(ty) } };
      break;
    }
    case "square": {
      const x = inRange(reader.zigzag());
      const y = inRange(reader.zigzag());
      geometry = { kind, side: d(readSize(reader)), x: d(x), y: d(y) };
      break;
    }
    case "circle": {
      const cx = inRange(reader.zigzag());
      const cy = inRange(reader.zigzag());
      geometry = { cx: d(cx), cy: d(cy), kind, r: d(readSize(reader)) };
      break;
    }
    case "triangle": {
      const x = inRange(reader.zigzag());
      const y = inRange(reader.zigzag());
      const w = readSize(reader);
      const h = readSize(reader);
      geometry = { h: d(h), kind, w: d(w), x: d(x), y: d(y) };
      break;
    }
    default: {
      const x0 = inRange(reader.zigzag());
      const y0 = inRange(reader.zigzag());
      const x1 = inRange(x0 + reader.zigzag());
      const y1 = inRange(y0 + reader.zigzag());
      geometry = { kind: "rightTriangle", x0: d(x0), x1: d(x1), y0: d(y0), y1: d(y1) };
      break;
    }
  }

  return {
    brush: flags & BRUSH_NEON ? "neon" : "pen",
    color,
    ...(fill === undefined ? {} : { fill }),
    geometry,
    id,
    opacity: opacityByte / OPACITY_STEPS,
    precision,
    width,
  };
}

// ── Text boxes ──────────────────────────────────────────────────────────

const utf8Encoder = new TextEncoder();
// `ignoreBOM` keeps a leading U+FEFF: it is part of the text.
const utf8Decoder = new TextDecoder("utf-8", { fatal: true, ignoreBOM: true });

function writeText(writer: Writer, box: CodecText) {
  if (typeof box.text !== "string") fail("model", "text must be a string");
  writeColor(writer, box.color);
  writer.f64(box.x);
  writer.f64(box.y);
  writer.f64(box.width);
  writer.f64(box.height);
  writer.f64(box.fontSize);
  // An unpaired surrogate is not text; it is written as U+FFFD.
  const bytes = utf8Encoder.encode(box.text);
  writer.varint(bytes.length);
  writer.bytes(bytes);
}

function readText(reader: Reader, id: string): CodecText {
  const color = readColor(reader);
  const x = reader.f64();
  const y = reader.f64();
  const width = reader.f64();
  const height = reader.f64();
  const fontSize = reader.f64();
  const length = reader.varint();
  if (length > reader.remaining) fail("truncated", "text runs past the item");
  let text: string;
  try {
    text = utf8Decoder.decode(reader.bytes(length));
  } catch {
    return fail("utf8", "text is not well-formed UTF-8");
  }
  return { color, fontSize, height, id, text, width, x, y };
}

// ── Images ──────────────────────────────────────────────────────────────

const FORMATS = ["jpeg", "png"] as const;
const LAYERS = ["behind", "front"] as const;
const MAX_PIXELS = 4294967295;

function writeImage(writer: Writer, image: CodecImage) {
  const file = image.file;
  const layer = LAYERS.indexOf(image.layer);
  const format = FORMATS.indexOf(file?.format);
  if (layer < 0) fail("model", `unknown layer: ${String(image.layer)}`);
  if (format < 0) fail("model", `unknown image format: ${String(file?.format)}`);
  const hash = typeof file.hash === "string" && file.hash.length === 64 ? fromHex(file.hash) : null;
  if (!hash) fail("model", "image hash must be 64 lower-case hex characters");
  for (const pixels of [file.width, file.height]) {
    if (!Number.isInteger(pixels) || pixels < 1 || pixels > MAX_PIXELS) fail("model", `bad pixel size: ${pixels}`);
  }
  writer.u8(layer);
  writer.u8(format);
  writer.bytes(hash!);
  writer.varint(file.width);
  writer.varint(file.height);
  writer.f64(image.x);
  writer.f64(image.y);
  writer.f64(image.width);
  writer.f64(image.height);
  writer.f64(image.order);
}

function readPixels(reader: Reader): number {
  const pixels = reader.varint();
  if (pixels < 1 || pixels > MAX_PIXELS) fail("value", "pixel size must be 1 … 2^32 - 1");
  return pixels;
}

function readImage(reader: Reader, id: string): CodecImage {
  const layer = LAYERS[reader.u8()];
  if (!layer) fail("value", "unknown layer");
  const format = FORMATS[reader.u8()];
  if (!format) fail("value", "unknown image format");
  const hash = toHex(reader.bytes(32));
  const pixelWidth = readPixels(reader);
  const pixelHeight = readPixels(reader);
  const x = reader.f64();
  const y = reader.f64();
  const width = reader.f64();
  const height = reader.f64();
  const order = reader.f64();
  return { file: { format, hash, height: pixelHeight, width: pixelWidth }, height, id, layer, order, width, x, y };
}

// ── Kind + length + payload ─────────────────────────────────────────────

/** Write `kind, length, payload` for an item. */
export function writeItem(writer: Writer, item: CodecItem) {
  if (item.k === "unknown") {
    if (!Number.isInteger(item.kind) || item.kind <= KIND_IMAGE || item.kind > 0xffffffff) fail("model", `bad unknown kind: ${item.kind}`);
    writer.varint(item.kind);
    writer.varint(item.raw.length);
    writer.bytes(item.raw);
    return;
  }
  if (item.d?.id !== item.id) fail("model", `item id ${String(item.d?.id)} does not match its record ${item.id}`);
  const payload = new Writer();
  if (item.k === "stroke") writeStroke(payload, item.d);
  else if (item.k === "text") writeText(payload, item.d);
  else if (item.k === "image") writeImage(payload, item.d);
  else fail("model", `unknown item kind: ${String((item as { k: unknown }).k)}`);
  if (item.extra) payload.bytes(item.extra);
  writer.varint(item.k === "stroke" ? KIND_STROKE : item.k === "text" ? KIND_TEXT : KIND_IMAGE);
  writer.varint(payload.length);
  writer.bytes(payload.finish());
}

/** Read `kind, length, payload` into an item with the given id. */
export function readItem(reader: Reader, id: string): CodecItem {
  const kind = reader.varint();
  if (kind === 0 || kind > 0xffffffff) fail("value", "item kind must be 1 … 2^32 - 1");
  const length = reader.varint();
  if (length > reader.remaining) fail("truncated", "item runs past the body");
  const payload = reader.sub(length);
  if (kind > KIND_IMAGE) return { id, k: "unknown", kind, raw: payload.bytes(length) };
  const rest = (item: CodecItem): CodecItem => {
    if (payload.remaining > 0 && item.k !== "unknown") item.extra = payload.bytes(payload.remaining);
    return item;
  };
  if (kind === KIND_STROKE) return rest({ d: readStroke(payload, id), id, k: "stroke" });
  if (kind === KIND_TEXT) return rest({ d: readText(payload, id), id, k: "text" });
  return rest({ d: readImage(payload, id), id, k: "image" });
}
