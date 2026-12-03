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

const clamp = (value: number, min: number, max: number) =>
  Math.min(max, Math.max(min, value));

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

export function drawStroke(ctx: CanvasRenderingContext2D, stroke: Stroke, scale: InkScale) {
  ctx.save();
  ctx.lineCap = "round";
  ctx.lineJoin = "round";
  if (stroke.brush === "neon") {
    drawNeon(ctx, stroke, scale);
  } else {
    ctx.globalAlpha = stroke.opacity;
    ctx.strokeStyle = stroke.color;
    ctx.fillStyle = stroke.color;
    paintPass(ctx, stroke.geometry, stroke.width, scale);
  }
  ctx.restore();
}

/** Neon: an aura, a tube drawn three times so the glow builds, a white core. */
function drawNeon(ctx: CanvasRenderingContext2D, stroke: Stroke, scale: InkScale) {
  const w = Math.max(1, stroke.width * scale.zoom);
  const { color, geometry, opacity, width } = stroke;

  ctx.shadowColor = color;
  ctx.strokeStyle = color;
  ctx.fillStyle = color;

  ctx.globalAlpha = 0.35 * opacity;
  ctx.shadowBlur = clamp(6 * w, 24, 240) * scale.dpr;
  paintPass(ctx, geometry, 2.2 * width, scale);

  ctx.globalAlpha = opacity;
  ctx.shadowBlur = clamp(3.5 * w, 12, 160) * scale.dpr;
  for (let pass = 0; pass < 3; pass += 1) paintPass(ctx, geometry, width, scale);

  ctx.shadowColor = "#ffffff";
  ctx.strokeStyle = "#ffffff";
  ctx.fillStyle = "#ffffff";
  ctx.shadowBlur = clamp(1.2 * w, 4, 60) * scale.dpr;
  // WebKit (27.2) paints at full alpha when, within one save level, the
  // shadow changed since the previous draw and `globalAlpha` did not: the
  // core of a translucent stroke came out solid white. Assigning the same
  // alpha again, or another value and back, changes nothing; a draw inside a
  // save level that was entered at a different alpha is painted correctly.
  // These are state changes only, so the draw list is the same
  // (`pnpm fixtures:golden:neon` checks the pixels in WebKit).
  ctx.globalAlpha = opacity < 1 ? 1 : 0;
  ctx.save();
  ctx.globalAlpha = opacity;
  paintPass(ctx, geometry, 0.45 * width, scale);
  ctx.restore();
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
