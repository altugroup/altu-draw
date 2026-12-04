// SPDX-License-Identifier: AGPL-3.0-or-later

import { regionArea } from "../fill";
import { outlinePolyline } from "../geometry";
import type { Stroke, StrokeGeometry } from "../types";

/**
 * Drawing strokes and fills (spec §9.1, §9.5).
 *
 * Every function here expects the context transform to already map board
 * units to device pixels (see `applyCamera`). `zoom` and `dpr` are passed
 * separately because shadow blur ignores the transform and minimum widths
 * are defined in screen pixels.
 */

export type InkScale = { dpr: number; zoom: number };

/** A one-point freehand stroke: drawn as a dot. */
const isDot = (geometry: StrokeGeometry) =>
  geometry.kind === "freehand" && geometry.points.length === 1;

/** Add the geometry's outline to the current path. */
export function traceGeometry(ctx: CanvasRenderingContext2D, geometry: StrokeGeometry) {
  if (geometry.kind === "circle") {
    ctx.moveTo(geometry.cx + geometry.r, geometry.cy);
    ctx.arc(geometry.cx, geometry.cy, geometry.r, 0, Math.PI * 2);
    ctx.closePath();
    return;
  }
  const points = outlinePolyline(geometry);
  ctx.moveTo(points[0].x, points[0].y);
  for (let index = 1; index < points.length; index += 1) {
    ctx.lineTo(points[index].x, points[index].y);
  }
  if (geometry.kind !== "freehand" && geometry.kind !== "line") ctx.closePath();
}

/** Stroke (or, for a dot, fill) the geometry at `width` board units. */
function paintPass(
  ctx: CanvasRenderingContext2D,
  geometry: StrokeGeometry,
  width: number,
  scale: InkScale
) {
  // Never thinner than one screen pixel.
  const w = Math.max(width, 1 / scale.zoom);
  ctx.beginPath();
  if (isDot(geometry)) {
    const p = (geometry as { points: { x: number; y: number }[] }).points[0];
    ctx.arc(p.x, p.y, w / 2, 0, Math.PI * 2);
    ctx.fill();
    return;
  }
  traceGeometry(ctx, geometry);
  ctx.lineWidth = w;
  ctx.stroke();
}

/**
 * Pen and highlighter draw the same way: one pass along the geometry at the
 * stroke opacity, round caps and joins. They differ only in paint order
 * (`inkPaintOrder`).
 */
export function drawStroke(ctx: CanvasRenderingContext2D, stroke: Stroke, scale: InkScale) {
  ctx.save();
  ctx.lineCap = "round";
  ctx.lineJoin = "round";
  ctx.globalAlpha = stroke.opacity;
  ctx.strokeStyle = stroke.color;
  ctx.fillStyle = stroke.color;
  paintPass(ctx, stroke.geometry, stroke.width, scale);
  ctx.restore();
}

/**
 * The order ink is painted in (spec §13): every highlighter stroke first,
 * then every pen stroke, each group in creation order. Returns the same
 * array when there is nothing to move.
 */
export function inkPaintOrder<T extends Pick<Stroke, "brush">>(strokes: T[]): T[] {
  if (!strokes.some((stroke) => stroke.brush === "highlighter")) return strokes;
  return [
    ...strokes.filter((stroke) => stroke.brush === "highlighter"),
    ...strokes.filter((stroke) => stroke.brush !== "highlighter"),
  ];
}

// ── Fills ──────────────────────────────────────────────────────────────

/** The filled area, for drawing larger fills first. */
export const fillArea = (geometry: StrokeGeometry): number => regionArea(geometry);

/** Paint a stroke's fill: fully opaque, even-odd (spec §9.5). A freehand
 *  outline is closed with a straight line. */
export function drawFill(ctx: CanvasRenderingContext2D, stroke: Stroke) {
  if (!stroke.fill || stroke.geometry.kind === "line") return;
  ctx.save();
  ctx.globalAlpha = 1;
  ctx.fillStyle = stroke.fill;
  ctx.beginPath();
  traceGeometry(ctx, stroke.geometry);
  ctx.closePath();
  ctx.fill("evenodd");
  ctx.restore();
}
