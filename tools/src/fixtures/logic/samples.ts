// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Building blocks for the logic vectors: a seeded random source and small
 * constructors for points, strokes, boxes and boards. Random coordinates are
 * multiples of 1/8, which JSON and binary floating point both hold exactly.
 */

export type P = { x: number; y: number };
export type Case = { input: unknown; name: string; tolerance?: { abs: number; rel: number } };
export type Group = { cases: Case[]; file?: string; fn: string };

function hash(text: string): number {
  let h = 2166136261;
  for (let index = 0; index < text.length; index += 1) {
    h ^= text.charCodeAt(index);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

export class Rng {
  private state: number;

  constructor(seed: string) {
    this.state = hash(seed) || 1;
  }

  /** Uniform in [0, 1) (mulberry32). */
  next(): number {
    this.state = (this.state + 0x6d2b79f5) | 0;
    let t = this.state;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  }

  /** A multiple of `step` in [min, max]. */
  q(min: number, max: number, step = 0.125): number {
    const steps = Math.floor((max - min) / step);
    return min + Math.floor(this.next() * (steps + 1)) * step;
  }

  int(min: number, max: number): number {
    return min + Math.floor(this.next() * (max - min + 1));
  }

  pick<T>(list: readonly T[]): T {
    return list[Math.floor(this.next() * list.length)];
  }

  bool(chance = 0.5): boolean {
    return this.next() < chance;
  }

  point(min = -200, max = 200): P {
    return { x: this.q(min, max), y: this.q(min, max) };
  }
}

export const pt = (x: number, y: number): P => ({ x, y });

export type Geometry = Record<string, unknown> & { kind: string };
export type StrokeLike = {
  brush: "highlighter" | "pen";
  color: string;
  fill?: string;
  geometry: Geometry;
  id: string;
  opacity: number;
  precision?: number;
  width: number;
};

export const freehand = (...points: [number, number][]): Geometry => ({
  kind: "freehand",
  points: points.map(([x, y]) => pt(x, y)),
});
export const polygon = (...points: [number, number][]): Geometry => ({
  kind: "polygon",
  points: [...points, points[0]].map(([x, y]) => pt(x, y)),
});
export const line = (x0: number, y0: number, x1: number, y1: number): Geometry => ({
  from: pt(x0, y0),
  kind: "line",
  to: pt(x1, y1),
});
export const square = (x: number, y: number, side: number): Geometry => ({ kind: "square", side, x, y });
export const circle = (cx: number, cy: number, r: number): Geometry => ({ cx, cy, kind: "circle", r });
export const triangle = (x: number, y: number, w: number, h: number): Geometry => ({ h, kind: "triangle", w, x, y });
export const rightTriangle = (x0: number, y0: number, x1: number, y1: number): Geometry => ({
  kind: "rightTriangle",
  x0,
  x1,
  y0,
  y1,
});

export const stroke = (id: string, geometry: Geometry, extra: Partial<StrokeLike> = {}): StrokeLike => ({
  brush: "pen",
  color: "#ffffff",
  geometry,
  id,
  opacity: 1,
  width: 2,
  ...extra,
});

export const textBox = (id: string, x: number, y: number, width: number, height: number, text = "Text", extra = {}) => ({
  color: "#ffffff",
  fontSize: 18,
  height,
  id,
  text,
  width,
  x,
  y,
  ...extra,
});

export const image = (
  id: string,
  x: number,
  y: number,
  width: number,
  height: number,
  layer: "behind" | "front" = "behind",
  order = 0
) => ({ file: { format: "png" as const, hash: fileHash(id), height: 600, width: 800 }, height, id, layer, order, width, x, y });

/** A stand-in SHA-256 for a sample image: the id's bytes in hex, padded with zeros. */
export const fileHash = (id: string) =>
  Array.from(new TextEncoder().encode(id), (byte) => byte.toString(16).padStart(2, "0")).join("").padEnd(64, "0").slice(0, 64);

export const board = (strokes: unknown[] = [], texts: unknown[] = [], images: unknown[] = []) => ({
  images,
  strokes,
  texts,
  version: 1,
});

export const rect = (minX: number, minY: number, maxX: number, maxY: number) => ({ maxX, maxY, minX, minY });

/** One of every geometry kind, at friendly coordinates. */
export const EVERY_GEOMETRY: [string, Geometry][] = [
  ["freehand", freehand([0, 0], [10, 5], [20, -5], [30, 10])],
  ["freehand dot", freehand([7, -3])],
  ["line", line(-10, -10, 30, 20)],
  ["square", square(5, 5, 40)],
  ["circle", circle(10, -20, 25)],
  ["triangle", triangle(-30, -30, 60, 40)],
  ["rightTriangle", rightTriangle(0, 0, 50, 30)],
  ["rightTriangle flipped", rightTriangle(50, 30, 0, 0)],
  ["polygon", polygon([0, 0], [40, 0], [40, 30], [0, 30])],
];

export function randomGeometry(r: Rng): Geometry {
  switch (r.int(0, 6)) {
    case 0: {
      const count = r.int(1, 8);
      const points: [number, number][] = [];
      let p = r.point(-100, 100);
      for (let index = 0; index < count; index += 1) {
        points.push([p.x, p.y]);
        p = pt(p.x + r.q(-30, 30), p.y + r.q(-30, 30));
      }
      return freehand(...points);
    }
    case 1:
      return line(r.q(-100, 100), r.q(-100, 100), r.q(-100, 100), r.q(-100, 100));
    case 2:
      return square(r.q(-100, 100), r.q(-100, 100), r.q(1, 80));
    case 3:
      return circle(r.q(-100, 100), r.q(-100, 100), r.q(1, 60));
    case 4:
      return triangle(r.q(-100, 100), r.q(-100, 100), r.q(1, 80), r.q(1, 80));
    case 5:
      return rightTriangle(r.q(-100, 100), r.q(-100, 100), r.q(-100, 100), r.q(-100, 100));
    default: {
      const cx = r.q(-80, 80);
      const cy = r.q(-80, 80);
      const count = r.int(3, 6);
      const points: [number, number][] = [];
      for (let index = 0; index < count; index += 1) {
        const angle = (index / count) * Math.PI * 2;
        const radius = r.q(10, 50);
        points.push([cx + Math.round(Math.cos(angle) * radius * 8) / 8, cy + Math.round(Math.sin(angle) * radius * 8) / 8]);
      }
      return polygon(...points);
    }
  }
}

export function randomStroke(r: Rng, id: string): StrokeLike {
  return stroke(id, randomGeometry(r), {
    brush: r.bool(0.25) ? "highlighter" : "pen",
    width: r.pick([1, 1.5, 2, 4, 8, 20]),
  });
}

// ── Hand-drawn paths ───────────────────────────────────────────────────

/** Points along the polyline through `corners`, `perSide` steps per side, with a little wobble. */
export function drawnPath(r: Rng | null, corners: P[], perSide: number, wobble = 0): P[] {
  const out: P[] = [];
  for (let side = 0; side < corners.length - 1; side += 1) {
    const from = corners[side];
    const to = corners[side + 1];
    for (let step = side === 0 ? 0 : 1; step <= perSide; step += 1) {
      const t = step / perSide;
      const jx = r && wobble ? (r.next() - 0.5) * 2 * wobble : 0;
      const jy = r && wobble ? (r.next() - 0.5) * 2 * wobble : 0;
      out.push(pt(round6(from.x + (to.x - from.x) * t + jx), round6(from.y + (to.y - from.y) * t + jy)));
    }
  }
  return out;
}

/** Points on a circle from angle `from` sweeping `sweep` radians. */
export function drawnArc(r: Rng | null, center: P, radius: number, from: number, sweep: number, count: number, wobble = 0): P[] {
  const out: P[] = [];
  for (let index = 0; index <= count; index += 1) {
    const angle = from + (sweep * index) / count;
    const rr = radius + (r && wobble ? (r.next() - 0.5) * 2 * wobble : 0);
    out.push(pt(round6(center.x + Math.cos(angle) * rr), round6(center.y + Math.sin(angle) * rr)));
  }
  return out;
}

/** Inputs are rounded to 6 decimals so the files stay readable. */
export const round6 = (value: number) => Math.round(value * 1e6) / 1e6;
