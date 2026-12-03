// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Point, Stroke, StrokeGeometry } from "./types";

/**
 * Pure geometry on board-unit points: distances, shape construction from a
 * drag (spec §9.2), outlines, bounds and transforms of stroke geometry.
 */

export type Rect = { maxX: number; maxY: number; minX: number; minY: number };

export const distance = (a: Point, b: Point) => Math.hypot(b.x - a.x, b.y - a.y);

/** Distance from `p` to the segment a–b. */
export function distanceToSegment(p: Point, a: Point, b: Point): number {
  const dx = b.x - a.x;
  const dy = b.y - a.y;
  const lengthSq = dx * dx + dy * dy;
  if (lengthSq === 0) return distance(p, a);
  const t = Math.max(0, Math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSq));
  return Math.hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy));
}

const orient = (a: Point, b: Point, c: Point) =>
  (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);

function segmentsCross(a: Point, b: Point, c: Point, d: Point): boolean {
  const d1 = orient(c, d, a);
  const d2 = orient(c, d, b);
  const d3 = orient(a, b, c);
  const d4 = orient(a, b, d);
  return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
    ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0));
}

/** Shortest distance between segments a–b and c–d. */
export function segmentDistance(a: Point, b: Point, c: Point, d: Point): number {
  if (segmentsCross(a, b, c, d)) return 0;
  return Math.min(
    distanceToSegment(a, c, d),
    distanceToSegment(b, c, d),
    distanceToSegment(c, a, b),
    distanceToSegment(d, a, b)
  );
}

/** Shortest distance from segment a–b to the ring of a circle. */
export function segmentToRingDistance(a: Point, b: Point, center: Point, r: number): number {
  const nearest = distanceToSegment(center, a, b);
  const farthest = Math.max(distance(center, a), distance(center, b));
  if (r < nearest) return nearest - r;
  if (r > farthest) return r - farthest;
  return 0;
}

// ── Shapes from a drag (spec §9.2) ─────────────────────────────────────

export type ShapeKind = "line" | "square" | "circle" | "triangle" | "rightTriangle";

/** The geometry a two-point shape tool makes; null for a zero-size shape. */
export function shapeFromDrag(kind: ShapeKind, start: Point, end: Point): StrokeGeometry | null {
  const dx = end.x - start.x;
  const dy = end.y - start.y;
  switch (kind) {
    case "line":
      return dx === 0 && dy === 0 ? null : { from: { ...start }, kind: "line", to: { ...end } };
    case "square": {
      const side = Math.max(Math.abs(dx), Math.abs(dy));
      if (side === 0) return null;
      return {
        kind: "square",
        side,
        x: dx < 0 ? start.x - side : start.x,
        y: dy < 0 ? start.y - side : start.y,
      };
    }
    case "circle": {
      const r = Math.hypot(dx, dy);
      return r === 0 ? null : { cx: start.x, cy: start.y, kind: "circle", r };
    }
    case "triangle":
      if (dx === 0 || dy === 0) return null;
      return {
        h: Math.abs(dy),
        kind: "triangle",
        w: Math.abs(dx),
        x: Math.min(start.x, end.x),
        y: Math.min(start.y, end.y),
      };
    case "rightTriangle":
      if (dx === 0 || dy === 0) return null;
      return { kind: "rightTriangle", x0: start.x, x1: end.x, y0: start.y, y1: end.y };
  }
}

// ── Outlines ───────────────────────────────────────────────────────────

/**
 * The outline of a non-circle geometry as a polyline. Closed shapes repeat
 * their first vertex at the end, so consecutive pairs are the edges.
 */
export function outlinePolyline(geometry: Exclude<StrokeGeometry, { kind: "circle" }>): Point[] {
  switch (geometry.kind) {
    case "freehand":
    case "polygon":
      return geometry.points;
    case "line":
      return [geometry.from, geometry.to];
    case "square": {
      const { side, x, y } = geometry;
      return [
        { x, y },
        { x: x + side, y },
        { x: x + side, y: y + side },
        { x, y: y + side },
        { x, y },
      ];
    }
    case "triangle": {
      const { h, w, x, y } = geometry;
      return [
        { x: x + w / 2, y },
        { x: x + w, y: y + h },
        { x, y: y + h },
        { x: x + w / 2, y },
      ];
    }
    case "rightTriangle": {
      const { x0, x1, y0, y1 } = geometry;
      return [
        { x: x0, y: y0 },
        { x: x0, y: y1 },
        { x: x1, y: y1 },
        { x: x0, y: y0 },
      ];
    }
  }
}

/** Whether the geometry is a closed outline (fillable shapes). */
export const isClosedShape = (geometry: StrokeGeometry) =>
  geometry.kind !== "freehand" && geometry.kind !== "line";

// ── Bounds ─────────────────────────────────────────────────────────────

/** Bounds of the geometry itself, without line width. */
export function geometryBounds(geometry: StrokeGeometry): Rect {
  if (geometry.kind === "circle") {
    const { cx, cy, r } = geometry;
    return { maxX: cx + r, maxY: cy + r, minX: cx - r, minY: cy - r };
  }
  return pointsBounds(outlinePolyline(geometry));
}

export function pointsBounds(points: Point[]): Rect {
  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  for (const p of points) {
    if (p.x < minX) minX = p.x;
    if (p.y < minY) minY = p.y;
    if (p.x > maxX) maxX = p.x;
    if (p.y > maxY) maxY = p.y;
  }
  return { maxX, maxY, minX, minY };
}

export const padRect = (rect: Rect, pad: number): Rect => ({
  maxX: rect.maxX + pad,
  maxY: rect.maxY + pad,
  minX: rect.minX - pad,
  minY: rect.minY - pad,
});

export const unionRect = (a: Rect | null, b: Rect): Rect =>
  a
    ? {
        maxX: Math.max(a.maxX, b.maxX),
        maxY: Math.max(a.maxY, b.maxY),
        minX: Math.min(a.minX, b.minX),
        minY: Math.min(a.minY, b.minY),
      }
    : b;

export const rectsOverlap = (a: Rect, b: Rect) =>
  a.minX <= b.maxX && a.maxX >= b.minX && a.minY <= b.maxY && a.maxY >= b.minY;

const inkBoundsCache = new WeakMap<Stroke, Rect>();

/**
 * Everything a stroke paints, in board units: the geometry plus half the
 * widest pass (the neon aura is 2.2 × width). Used for culling, so it errs
 * on the large side. Cached per (immutable) stroke object.
 */
export function strokeInkBounds(stroke: Stroke): Rect {
  let rect = inkBoundsCache.get(stroke);
  if (!rect) {
    const reach = (stroke.brush === "neon" ? 1.1 : 0.5) * stroke.width;
    rect = padRect(geometryBounds(stroke.geometry), reach);
    inkBoundsCache.set(stroke, rect);
  }
  return rect;
}

// ── Transforms ─────────────────────────────────────────────────────────

const shift = (p: Point, dx: number, dy: number): Point => ({ x: p.x + dx, y: p.y + dy });

export function translateGeometry(geometry: StrokeGeometry, dx: number, dy: number): StrokeGeometry {
  switch (geometry.kind) {
    case "freehand":
    case "polygon":
      return { ...geometry, points: geometry.points.map((p) => shift(p, dx, dy)) };
    case "line":
      return { ...geometry, from: shift(geometry.from, dx, dy), to: shift(geometry.to, dx, dy) };
    case "square":
    case "triangle":
      return { ...geometry, x: geometry.x + dx, y: geometry.y + dy };
    case "circle":
      return { ...geometry, cx: geometry.cx + dx, cy: geometry.cy + dy };
    case "rightTriangle":
      return {
        ...geometry,
        x0: geometry.x0 + dx,
        x1: geometry.x1 + dx,
        y0: geometry.y0 + dy,
        y1: geometry.y1 + dy,
      };
  }
}

/** Scale geometry by `factor` around `origin` (for selection resize). */
export function scaleGeometry(geometry: StrokeGeometry, origin: Point, factor: number): StrokeGeometry {
  const s = (p: Point): Point => ({
    x: origin.x + (p.x - origin.x) * factor,
    y: origin.y + (p.y - origin.y) * factor,
  });
  switch (geometry.kind) {
    case "freehand":
    case "polygon":
      return { ...geometry, points: geometry.points.map(s) };
    case "line":
      return { ...geometry, from: s(geometry.from), to: s(geometry.to) };
    case "square": {
      const p = s({ x: geometry.x, y: geometry.y });
      return { ...geometry, side: geometry.side * factor, x: p.x, y: p.y };
    }
    case "triangle": {
      const p = s({ x: geometry.x, y: geometry.y });
      return { ...geometry, h: geometry.h * factor, w: geometry.w * factor, x: p.x, y: p.y };
    }
    case "circle": {
      const c = s({ x: geometry.cx, y: geometry.cy });
      return { ...geometry, cx: c.x, cy: c.y, r: geometry.r * factor };
    }
    case "rightTriangle": {
      const a = s({ x: geometry.x0, y: geometry.y0 });
      const b = s({ x: geometry.x1, y: geometry.y1 });
      return { ...geometry, x0: a.x, x1: b.x, y0: a.y, y1: b.y };
    }
  }
}

/** The first point of a stroke's geometry (where the pen went down). */
export function firstPoint(geometry: StrokeGeometry): Point {
  if (geometry.kind === "circle") return { x: geometry.cx, y: geometry.cy };
  return outlinePolyline(geometry)[0];
}
