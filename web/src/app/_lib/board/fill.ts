// SPDX-License-Identifier: AGPL-3.0-or-later

import { geometryBounds, outlinePolyline, padRect } from "./geometry";
import type { Board, Point, Stroke, StrokeGeometry } from "./types";

/**
 * The Fill tool's maths (spec §9.5): which strokes are closed, the region a
 * fill covers (even-odd, a freehand outline closed with a straight line) and
 * the smallest filled region under a point. Pure.
 */

/** Whether a freehand stroke's ends are close enough to count as closed. */
function freehandCloses(stroke: Stroke, points: Point[]): boolean {
  if (points.length < 3) return false;
  // The stroke's painted box: its points padded by half the line width.
  const box = padRect(geometryBounds(stroke.geometry), stroke.width / 2);
  const diagonal = Math.hypot(box.maxX - box.minX, box.maxY - box.minY);
  const first = points[0];
  const last = points[points.length - 1];
  const gap = Math.hypot(last.x - first.x, last.y - first.y);
  return gap <= Math.max(2 * stroke.width, 0.2 * diagonal);
}

/** Whether the stroke encloses an area a tap can fill. */
export function isFillable(stroke: Stroke): boolean {
  const geometry = stroke.geometry;
  switch (geometry.kind) {
    case "line":
      return false;
    case "circle":
      return geometry.r > 0;
    case "freehand":
      return freehandCloses(stroke, geometry.points);
    default:
      return true;
  }
}

/** The closed outline of a non-circle fillable geometry (last edge implied). */
function ring(geometry: Exclude<StrokeGeometry, { kind: "circle" }>): Point[] {
  return outlinePolyline(geometry);
}

/** Even-odd point-in-polygon; the polygon is closed implicitly. */
export function pointInPolygonEvenOdd(p: Point, polygon: Point[]): boolean {
  let inside = false;
  for (let i = 0, j = polygon.length - 1; i < polygon.length; j = i, i += 1) {
    const a = polygon[i];
    const b = polygon[j];
    if (a.y > p.y !== b.y > p.y) {
      const x = a.x + ((p.y - a.y) * (b.x - a.x)) / (b.y - a.y);
      if (p.x < x) inside = !inside;
    }
  }
  return inside;
}

/** Whether `p` lies in the region the stroke's fill covers. */
export function fillContains(stroke: Stroke, p: Point): boolean {
  const geometry = stroke.geometry;
  if (geometry.kind === "circle") {
    return Math.hypot(p.x - geometry.cx, p.y - geometry.cy) <= geometry.r;
  }
  if (geometry.kind === "line") return false;
  return pointInPolygonEvenOdd(p, ring(geometry));
}

/** The enclosed area (shoelace; a self-crossing loop counts its net area). */
export function regionArea(geometry: StrokeGeometry): number {
  if (geometry.kind === "circle") return Math.PI * geometry.r * geometry.r;
  if (geometry.kind === "line") return 0;
  const points = ring(geometry);
  let sum = 0;
  for (let i = 0, j = points.length - 1; i < points.length; j = i, i += 1) {
    sum += (points[j].x + points[i].x) * (points[j].y - points[i].y);
  }
  const area = Math.abs(sum / 2);
  if (area > 0) return area;
  // Degenerate (e.g. a figure eight that cancels out): use the box.
  const box = geometryBounds(geometry);
  return (box.maxX - box.minX) * (box.maxY - box.minY);
}

/** The smallest-area fillable stroke whose region contains `p`, or null. */
export function fillTargetAt(board: Board, p: Point): Stroke | null {
  let best: Stroke | null = null;
  let bestArea = Infinity;
  for (const stroke of board.strokes) {
    const box = geometryBounds(stroke.geometry);
    if (p.x < box.minX || p.x > box.maxX || p.y < box.minY || p.y > box.maxY) continue;
    if (!isFillable(stroke) || !fillContains(stroke, p)) continue;
    const area = regionArea(stroke.geometry);
    if (area < bestArea) {
      best = stroke;
      bestArea = area;
    }
  }
  return best;
}

/**
 * The board after a fill tap at `p` with `color`, or the same board when
 * nothing changes (no target, or the same colour again).
 */
export function applyFill(board: Board, p: Point, color: string): Board {
  const target = fillTargetAt(board, p);
  if (!target || target.fill === color) return board;
  return {
    ...board,
    strokes: board.strokes.map((stroke) => (stroke === target ? { ...stroke, fill: color } : stroke)),
  };
}
