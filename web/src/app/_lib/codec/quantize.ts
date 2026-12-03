// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Stroke, StrokeGeometry } from "../board/types";

/**
 * Coordinate quantization (spec/board-format.md §4).
 *
 * A stroke stores its coordinates as integers on a grid of 2^-precision
 * board units. Everything here is exact IEEE-754 double arithmetic with
 * powers of two, so Swift gets the same integers: no `Math.round`, no
 * logarithms, no `Math.pow`.
 */

export const MIN_PRECISION = -16;
export const MAX_PRECISION = 24;
/** One step = 1/8 board unit: what a stroke drawn at 100% zoom gets. */
export const DEFAULT_PRECISION = 3;
/** Largest magnitude of a quantized coordinate: 2^50. */
export const MAX_QUANTUM = 1125899906842624;

const POW2_OFFSET = 64;
const POW2: number[] = (() => {
  const table = new Array<number>(2 * POW2_OFFSET + 1);
  table[POW2_OFFSET] = 1;
  for (let i = 1; i <= POW2_OFFSET; i += 1) {
    table[POW2_OFFSET + i] = table[POW2_OFFSET + i - 1] * 2;
    table[POW2_OFFSET - i] = table[POW2_OFFSET - i + 1] / 2;
  }
  return table;
})();

/** 2^exponent, exact, for an integer exponent in −64…64. */
export function pow2(exponent: number): number {
  return POW2[exponent + POW2_OFFSET];
}

/** A usable precision from anything: integers are clamped, the rest is 3. */
export function clampPrecision(precision: unknown): number {
  if (typeof precision !== "number" || !Number.isInteger(precision)) return DEFAULT_PRECISION;
  return Math.min(MAX_PRECISION, Math.max(MIN_PRECISION, precision));
}

/**
 * The grid index of `value`: floor(value × 2^precision + 0.5), saturated at
 * ±2^50; NaN becomes 0. Ties go up (0.5 → 1, −0.5 → 0, −1.5 → −1).
 */
export function quantize(value: number, precision: number): number {
  const scaled = value * pow2(precision);
  if (scaled !== scaled) return 0;
  if (scaled >= MAX_QUANTUM) return MAX_QUANTUM;
  if (scaled <= -MAX_QUANTUM) return -MAX_QUANTUM;
  return Math.floor(scaled + 0.5);
}

/** The board-unit value of a grid index (exact). */
export function dequantize(quantum: number, precision: number): number {
  return quantum / pow2(precision);
}

/** The smallest integer e in range with 2^e ≥ value (value > 0, finite). */
function ceilLog2(value: number): number {
  let e = MIN_PRECISION;
  while (e < MAX_PRECISION && pow2(e) < value) e += 1;
  return e;
}

/**
 * The precision for a stroke drawn at `zoom`: one step is at most 1/8 screen
 * pixel, i.e. the smallest e with 2^e ≥ 8 × zoom. 100% → 3, 1024× → 13,
 * 0.001× → −6.
 */
export function precisionForZoom(zoom: number): number {
  if (!(zoom > 0) || zoom === Infinity) return DEFAULT_PRECISION;
  return ceilLog2(8 * zoom);
}

/**
 * `precision` lowered until `maxAbs × 2^precision ≤ 2^50`, so a far-away
 * stroke loses grid resolution instead of saturating.
 */
export function fitPrecision(precision: number, maxAbs: number): number {
  let p = precision;
  while (p > MIN_PRECISION && maxAbs * pow2(p) > MAX_QUANTUM) p -= 1;
  return p;
}

/** Every coordinate the geometry stores (sizes included). */
export function geometryNumbers(geometry: StrokeGeometry): number[] {
  switch (geometry.kind) {
    case "freehand":
    case "polygon": {
      const out: number[] = [];
      for (const point of geometry.points) out.push(point.x, point.y);
      return out;
    }
    case "line":
      return [geometry.from.x, geometry.from.y, geometry.to.x, geometry.to.y];
    case "square":
      return [geometry.x, geometry.y, geometry.side];
    case "circle":
      return [geometry.cx, geometry.cy, geometry.r];
    case "triangle":
      return [geometry.x, geometry.y, geometry.w, geometry.h];
    case "rightTriangle":
      return [geometry.x0, geometry.y0, geometry.x1, geometry.y1];
  }
}

/**
 * A precision for a stroke that has none (boards from before the binary
 * format). The grid step is at most:
 * - freehand: 1/8 of the smallest non-zero gap between neighbouring points
 *   (points are captured ≥ 0.75 screen px apart, so this recovers the zoom);
 *   a single point: 1/8 of the width;
 * - every other geometry: 1/2048 of its larger extent.
 */
export function inferPrecision(stroke: Pick<Stroke, "geometry" | "width">): number {
  const geometry = stroke.geometry;
  let target = 0; // the step must be ≤ target
  if (geometry.kind === "freehand") {
    let gap = Infinity;
    const points = geometry.points;
    for (let i = 1; i < points.length; i += 1) {
      const d = Math.max(Math.abs(points[i].x - points[i - 1].x), Math.abs(points[i].y - points[i - 1].y));
      if (d > 0 && d < gap) gap = d;
    }
    target = (gap === Infinity ? stroke.width : gap) / 8;
  } else {
    let extent = 0;
    switch (geometry.kind) {
      case "line":
        extent = Math.max(Math.abs(geometry.to.x - geometry.from.x), Math.abs(geometry.to.y - geometry.from.y));
        break;
      case "square":
        extent = geometry.side;
        break;
      case "circle":
        extent = 2 * geometry.r;
        break;
      case "triangle":
        extent = Math.max(geometry.w, geometry.h);
        break;
      case "rightTriangle":
        extent = Math.max(Math.abs(geometry.x1 - geometry.x0), Math.abs(geometry.y1 - geometry.y0));
        break;
      case "polygon": {
        let minX = Infinity, maxX = -Infinity, minY = Infinity, maxY = -Infinity;
        for (const point of geometry.points) {
          if (point.x < minX) minX = point.x;
          if (point.x > maxX) maxX = point.x;
          if (point.y < minY) minY = point.y;
          if (point.y > maxY) maxY = point.y;
        }
        extent = Math.max(maxX - minX, maxY - minY);
        break;
      }
    }
    target = (extent > 0 ? extent : stroke.width) / 2048;
  }
  if (!(target > 0) || target === Infinity) return DEFAULT_PRECISION;
  // Smallest e with 2^-e ≤ target, i.e. target × 2^e ≥ 1.
  let e = MIN_PRECISION;
  while (e < MAX_PRECISION && target * pow2(e) < 1) e += 1;
  return e;
}
