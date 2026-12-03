// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Camera } from "../camera";

/**
 * The board grid (spec §13): fixed in board space, minor lines every 40
 * units and major lines every 200, each level hidden when its lines would be
 * closer than 8 px on screen, at most 900 lines per level.
 *
 * Drawn in CSS pixels (the context is scaled by devicePixelRatio only), with
 * line positions snapped to half pixels so 1 px lines stay crisp.
 */

const LEVELS = [
  { alpha: 0.08, spacing: 40, width: 1 },
  { alpha: 0.16, spacing: 200, width: 1.25 },
];
const MIN_SCREEN_SPACING = 8;
const MAX_LINES = 900;

const snap = (value: number) => Math.round(value - 0.5) + 0.5;

export function drawGrid(
  ctx: CanvasRenderingContext2D,
  camera: Camera,
  width: number,
  height: number
) {
  for (const level of LEVELS) {
    const step = level.spacing * camera.zoom;
    if (step < MIN_SCREEN_SPACING) continue;
    const firstX = Math.ceil(-camera.x / step);
    const firstY = Math.ceil(-camera.y / step);
    const countX = Math.min(MAX_LINES, Math.floor((width - (firstX * step + camera.x)) / step) + 1);
    const countY = Math.min(MAX_LINES, Math.floor((height - (firstY * step + camera.y)) / step) + 1);

    ctx.beginPath();
    for (let i = 0; i < countX; i += 1) {
      const x = snap((firstX + i) * step + camera.x);
      ctx.moveTo(x, 0);
      ctx.lineTo(x, height);
    }
    for (let i = 0; i < countY; i += 1) {
      const y = snap((firstY + i) * step + camera.y);
      ctx.moveTo(0, y);
      ctx.lineTo(width, y);
    }
    ctx.strokeStyle = `rgba(255, 255, 255, ${level.alpha})`;
    ctx.lineWidth = level.width;
    ctx.stroke();
  }
}
