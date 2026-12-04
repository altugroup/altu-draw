// SPDX-License-Identifier: AGPL-3.0-or-later

import { BACKGROUND_ID, BACKGROUND_PATTERNS, BACKGROUND_SPACINGS, type BoardBackground } from "../../app/_lib/board/background";
import type { Point, StrokeGeometry } from "../../app/_lib/board/types";
import { FORMAT_PALETTE } from "../../app/_lib/codec";
import type { BoardRecord, CodecImage, CodecItem, CodecStroke, CodecText, LiveRecord, RecordSet } from "../../app/_lib/codec";
import type { Rng } from "../fixtures/rng";

/** Random boards and edits for the property tests. */

const TEXTS = ["", "a", "Hello", "två rader\nhär", "$x^2$", "日本語 🎨", "﻿BOM first", "tab\there", "é", "\u0000nul"];

export function randomColor(rng: Rng): string {
  const roll = rng.next();
  if (roll < 0.6) return rng.pick(FORMAT_PALETTE);
  if (roll < 0.7) return rng.pick(FORMAT_PALETTE).toUpperCase();
  if (roll < 0.85) return `#${rng.hex(3)}`;
  if (roll < 0.95) return `#${rng.hex(4)}`;
  return `#${rng.hex(2).slice(0, 3)}`;
}

/** A coordinate: mostly screen-sized, sometimes far away or tiny. */
export function randomCoordinate(rng: Rng): number {
  const roll = rng.next();
  if (roll < 0.7) return rng.range(-2000, 2000);
  if (roll < 0.8) return rng.int(-500, 500) / 8;
  if (roll < 0.9) return rng.range(-1e9, 1e9);
  if (roll < 0.95) return rng.range(-1e-3, 1e-3);
  return rng.range(-1e15, 1e15);
}

function randomPoints(rng: Rng, count: number): Point[] {
  const points: Point[] = [{ x: randomCoordinate(rng), y: randomCoordinate(rng) }];
  const step = rng.pick([0.001, 0.1, 1, 3, 200]);
  for (let i = 1; i < count; i += 1) {
    const last = points[i - 1];
    points.push({ x: last.x + rng.range(-step, step), y: last.y + rng.range(-step, step) });
  }
  return points;
}

export function randomGeometry(rng: Rng): StrokeGeometry {
  const size = () => rng.pick([1e-6, 0.5, 20, 300, 1e6]) * rng.range(0.5, 1.5);
  switch (rng.int(0, 6)) {
    case 0:
      return { kind: "freehand", points: randomPoints(rng, rng.pick([1, 1, 2, 5, 40, 200])) };
    case 1:
      return { from: { x: randomCoordinate(rng), y: randomCoordinate(rng) }, kind: "line", to: { x: randomCoordinate(rng), y: randomCoordinate(rng) } };
    case 2:
      return { kind: "square", side: size(), x: randomCoordinate(rng), y: randomCoordinate(rng) };
    case 3:
      return { cx: randomCoordinate(rng), cy: randomCoordinate(rng), kind: "circle", r: size() };
    case 4:
      return { h: size(), kind: "triangle", w: size(), x: randomCoordinate(rng), y: randomCoordinate(rng) };
    case 5:
      return { kind: "rightTriangle", x0: randomCoordinate(rng), x1: randomCoordinate(rng), y0: randomCoordinate(rng), y1: randomCoordinate(rng) };
    default:
      return { kind: "polygon", points: randomPoints(rng, rng.int(3, 8)) };
  }
}

export function randomStroke(rng: Rng, id: string): CodecStroke {
  const stroke: CodecStroke = {
    brush: rng.pick(["pen", "highlighter"] as const),
    color: randomColor(rng),
    geometry: randomGeometry(rng),
    id,
    opacity: rng.next() < 0.5 ? rng.int(1, 20) / 20 : rng.next(),
    width: rng.next() < 0.7 ? rng.int(2, 1200) / 2 : rng.range(1e-4, 900),
  };
  if (rng.next() < 0.3) stroke.fill = randomColor(rng);
  // Usually set, as the engine will; sometimes left to the encoder.
  if (rng.next() < 0.8) stroke.precision = rng.int(-16, 24);
  return stroke;
}

export function randomText(rng: Rng, id: string): CodecText {
  return {
    color: randomColor(rng),
    fontSize: rng.pick([18, 22.5, 0.017578125, 1800]),
    height: rng.range(0, 500),
    id,
    text: rng.pick(TEXTS) + (rng.next() < 0.2 ? "x".repeat(rng.int(0, 300)) : ""),
    width: rng.range(0, 800),
    x: randomCoordinate(rng),
    y: rng.next() < 0.05 ? -0 : randomCoordinate(rng),
  };
}

export function randomImage(rng: Rng, id: string): CodecImage {
  return {
    file: { format: rng.pick(["jpeg", "png"] as const), hash: rng.hex(32), height: rng.int(1, 4000), width: rng.int(1, 4000) },
    height: rng.range(1, 2000),
    id,
    layer: rng.pick(["behind", "front"] as const),
    order: rng.pick([0, 1, -1, 0.5, 1.25, rng.range(-10, 10)]),
    width: rng.range(1, 2000),
    x: randomCoordinate(rng),
    y: randomCoordinate(rng),
  };
}

export function randomBytes(rng: Rng, max: number): Uint8Array {
  return Uint8Array.from({ length: rng.int(0, max) }, () => rng.int(0, 255));
}

type Kind = CodecItem["k"];

const randomKind = (rng: Rng): Kind => {
  const roll = rng.next();
  return roll < 0.6 ? "stroke" : roll < 0.8 ? "text" : roll < 0.95 ? "image" : "unknown";
};

/** An item of the given kind, sometimes with bytes from a "newer version". */
export function randomItem(rng: Rng, id: string, k: Kind = randomKind(rng)): CodecItem {
  let item: CodecItem;
  if (k === "stroke") item = { d: randomStroke(rng, id), id, k };
  else if (k === "text") item = { d: randomText(rng, id), id, k };
  else if (k === "image") item = { d: randomImage(rng, id), id, k };
  else if (k === "background") return randomBackground(rng);
  else return { id, k: "unknown", kind: rng.pick([7, 6, 77, 300, 4294967295]), raw: randomBytes(rng, 40) };
  if (rng.next() < 0.08) {
    const extra = randomBytes(rng, 12);
    if (extra.length > 0) item.extra = extra;
  }
  return item;
}

/** A board background (§6.4) with any colour and settings, sometimes with newer bytes. */
export function randomBackground(rng: Rng): Extract<CodecItem, { k: "background" }> {
  const d: BoardBackground = {
    color: rng.next() < 0.3 ? rng.pick(["#000000", "#ffffff", "#333B61", "#f6f0e1"]) : `#${rng.hex(3)}`,
    grid: rng.next() < 0.7,
    lineOpacity: rng.int(0, 200) / 200,
    major: rng.next() < 0.6,
    margin: rng.next() < 0.3,
    pattern: rng.pick(BACKGROUND_PATTERNS),
    spacing: rng.pick(BACKGROUND_SPACINGS),
  };
  const item: Extract<CodecItem, { k: "background" }> = { d, id: BACKGROUND_ID, k: "background" };
  if (rng.next() < 0.1) {
    const extra = randomBytes(rng, 6);
    if (extra.length > 0) item.extra = extra;
  }
  return item;
}

/**
 * A device working on a board: it knows a clock and a set of live items,
 * and each call makes one save's worth of records (creates, edits, deletes).
 */
export class RandomDevice {
  clock = 0;
  readonly id: string;
  private readonly rng: Rng;

  constructor(rng: Rng, id = rng.hex(8)) {
    this.rng = rng;
    this.id = id;
  }

  /** One save against what this device currently sees. */
  save(seen: Map<string, BoardRecord>, maxChanges = 6): BoardRecord[] {
    const rng = this.rng;
    for (const record of seen.values()) this.clock = Math.max(this.clock, record.c, "oc" in record ? record.oc : 0);
    const live = [...seen.values()].filter((record): record is LiveRecord => !("x" in record));
    const out: BoardRecord[] = [];
    const touched = new Set<string>();
    const changes = rng.int(1, maxChanges);
    if (rng.next() < 0.1) {
      // The board's background: one record with a fixed id, changed in place.
      touched.add(BACKGROUND_ID);
      const existing = seen.get(BACKGROUND_ID);
      const clock = (this.clock += 1);
      const origin = existing && !("x" in existing) ? existing : null;
      out.push({ ...randomBackground(rng), c: clock, oc: origin?.oc ?? clock, op: origin?.op ?? this.id, p: this.id });
    }
    for (let i = 0; i < changes; i += 1) {
      const roll = rng.next();
      const target = live.length > 0 ? rng.pick(live) : null;
      if (roll < 0.5 || !target || touched.has(target.id)) {
        const id = rng.hex(8);
        const clock = (this.clock += 1);
        out.push({ ...randomItem(rng, id), c: clock, oc: clock, op: this.id, p: this.id });
      } else if (roll < 0.8) {
        touched.add(target.id);
        // An edit keeps the item's kind (and, for an unknown kind, its number).
        const item = target.k === "unknown" ? { id: target.id, k: target.k, kind: target.kind, raw: randomBytes(rng, 40) } : randomItem(rng, target.id, target.k);
        out.push({ ...item, c: (this.clock += 1), oc: target.oc, op: target.op, p: this.id } as LiveRecord);
      } else {
        touched.add(target.id);
        out.push({ c: (this.clock += 1), id: target.id, p: this.id, x: 1 });
      }
    }
    return out;
  }
}

export const toSet = (records: BoardRecord[]): RecordSet => ({
  records: records.filter((record): record is LiveRecord => !("x" in record)),
  tombstones: records.filter((record) => "x" in record) as RecordSet["tombstones"],
});

/** A whole random board: a few devices saving in turn. */
export function randomBoard(rng: Rng, saves = rng.int(0, 12)): Map<string, BoardRecord> {
  const devices = Array.from({ length: rng.int(1, 3) }, () => new RandomDevice(rng));
  const map = new Map<string, BoardRecord>();
  for (let i = 0; i < saves; i += 1) {
    for (const record of rng.pick(devices).save(map)) map.set(record.id, record);
  }
  return map;
}
