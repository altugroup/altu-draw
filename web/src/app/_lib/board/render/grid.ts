// SPDX-License-Identifier: AGPL-3.0-or-later

import { BOARD_BACKGROUND } from "../../tokens.generated";
import {
  DEFAULT_BACKGROUND,
  isLightColor,
  lineColor,
  patternSpacing,
  type BoardBackground,
} from "../background";
import type { Camera } from "../camera";

/**
 * The board's paper (spec §13): the pattern of the background, fixed in
 * board space so it pans and zooms with the content.
 *
 * Every pattern is drawn in levels (fine lines, then bolder ones over them).
 * A level is hidden when its lines would be closer than 8 px on screen (dots:
 * 12 px), and at most 900 lines (or rows and columns of dots) are drawn per
 * level and direction. Lines are white on a dark background and black on a
 * light one.
 *
 * Drawn in CSS pixels (the context is scaled by devicePixelRatio only), with
 * horizontal and vertical lines snapped to half pixels so 1 px lines stay
 * crisp.
 */

const MIN_SCREEN_SPACING = 8;
const MIN_DOT_SPACING = 12;
const MAX_LINES = 900;
const SQRT3 = Math.sqrt(3);
/** Slope of the isometric diagonals: tan 30°. */
const ISO_SLOPE = 1 / SQRT3;
/** The margin of lined paper sits this many line spacings from x = 0. */
export const MARGIN_SPACINGS = 3;
const MINOR_DOT_RADIUS = 1;
const MAJOR_DOT_RADIUS = 1.5;

const snap = (value: number) => Math.round(value - 0.5) + 0.5;

/** One level of a pattern: its spacing in board units, alpha and line width. */
export type GridLevel = { alpha: number; spacing: number; width: number };

/**
 * The levels of a background's pattern, finest first. `alpha` is a multiple
 * of the line opacity `a`: square, dot and isometric have fine lines (a, 1 px)
 * and, with major lines, every 5th (2a, 1.25 px); graph paper has fine lines,
 * every 5th (2a, 1 px) and every 10th (3a, 1.25 px); lined paper has one level.
 */
export function gridLevels(background: BoardBackground): GridLevel[] {
  const a = background.lineOpacity;
  const s = patternSpacing(background);
  const levels: GridLevel[] = [{ alpha: a, spacing: s, width: 1 }];
  if (!background.major || background.pattern === "lined") return levels;
  if (background.pattern === "graph") {
    levels.push({ alpha: Math.min(1, 2 * a), spacing: 5 * s, width: 1 });
    levels.push({ alpha: Math.min(1, 3 * a), spacing: 10 * s, width: 1.25 });
  } else {
    levels.push({ alpha: Math.min(1, 2 * a), spacing: 5 * s, width: 1.25 });
  }
  return levels;
}

/** First line index and count of lines `step` apart, offset `offset`, across `size`. */
function lineRange(offset: number, step: number, size: number): [number, number] {
  const first = Math.ceil(-offset / step);
  const count = Math.min(MAX_LINES, Math.floor((size - (first * step + offset)) / step) + 1);
  return [first, count];
}

function axisLines(
  ctx: CanvasRenderingContext2D,
  camera: Camera,
  width: number,
  height: number,
  step: number,
  vertical: boolean
) {
  if (vertical) {
    const [firstX, countX] = lineRange(camera.x, step, width);
    for (let i = 0; i < countX; i += 1) {
      const x = snap((firstX + i) * step + camera.x);
      ctx.moveTo(x, 0);
      ctx.lineTo(x, height);
    }
  }
  const [firstY, countY] = lineRange(camera.y, step, height);
  for (let i = 0; i < countY; i += 1) {
    const y = snap((firstY + i) * step + camera.y);
    ctx.moveTo(0, y);
    ctx.lineTo(width, y);
  }
}

/** The two families of isometric diagonals, y = ±x·tan 30° + k·spacing. */
function isoDiagonals(ctx: CanvasRenderingContext2D, camera: Camera, width: number, height: number, step: number) {
  for (const sign of [1, -1]) {
    const slope = sign * ISO_SLOPE;
    const left = camera.y - slope * camera.x;
    const right = left + slope * width;
    const low = Math.min(left, right);
    const high = Math.max(left, right);
    const first = Math.ceil(-high / step);
    const count = Math.min(MAX_LINES, Math.floor((height - low) / step) - first + 1);
    for (let i = 0; i < count; i += 1) {
      const offset = (first + i) * step;
      ctx.moveTo(0, left + offset);
      ctx.lineTo(width, right + offset);
    }
  }
}

function dots(ctx: CanvasRenderingContext2D, camera: Camera, width: number, height: number, step: number, radius: number) {
  const [firstX, countX] = lineRange(camera.x, step, width);
  const [firstY, countY] = lineRange(camera.y, step, height);
  for (let j = 0; j < countY; j += 1) {
    const y = (firstY + j) * step + camera.y;
    for (let i = 0; i < countX; i += 1) {
      const x = (firstX + i) * step + camera.x;
      ctx.moveTo(x + radius, y);
      ctx.arc(x, y, radius, 0, Math.PI * 2);
    }
  }
}

/**
 * The pattern of `background` (default: the square grid on black) over a
 * `width` × `height` CSS-pixel view. Draws nothing for a blank background;
 * the colour itself is the caller's (`paintBoardLayer`).
 */
export function drawGrid(
  ctx: CanvasRenderingContext2D,
  camera: Camera,
  width: number,
  height: number,
  background: BoardBackground = DEFAULT_BACKGROUND
) {
  if (!background.grid) return;
  const light = isLightColor(background.color);
  const pattern = background.pattern;
  const levels = gridLevels(background);
  levels.forEach((level, index) => {
    if (pattern === "dot") {
      const step = level.spacing * camera.zoom;
      if (step < MIN_DOT_SPACING) return;
      ctx.beginPath();
      dots(ctx, camera, width, height, step, index === 0 ? MINOR_DOT_RADIUS : MAJOR_DOT_RADIUS);
      ctx.fillStyle = lineColor(light, Math.min(1, 4 * level.alpha));
      ctx.fill();
      return;
    }
    if (pattern === "isometric") {
      // Vertical lines h = s·√3/2 apart; the diagonals are as far apart.
      const h = (level.spacing * SQRT3) / 2;
      if (h * camera.zoom < MIN_SCREEN_SPACING) return;
      ctx.beginPath();
      const [firstX, countX] = lineRange(camera.x, h * camera.zoom, width);
      for (let i = 0; i < countX; i += 1) {
        const x = snap((firstX + i) * h * camera.zoom + camera.x);
        ctx.moveTo(x, 0);
        ctx.lineTo(x, height);
      }
      isoDiagonals(ctx, camera, width, height, level.spacing * camera.zoom);
    } else {
      const step = level.spacing * camera.zoom;
      if (step < MIN_SCREEN_SPACING) return;
      ctx.beginPath();
      axisLines(ctx, camera, width, height, step, pattern !== "lined");
    }
    ctx.strokeStyle = lineColor(light, level.alpha);
    ctx.lineWidth = level.width;
    ctx.stroke();
  });

  if (pattern === "lined" && background.margin) {
    const x = snap(MARGIN_SPACINGS * patternSpacing(background) * camera.zoom + camera.x);
    if (x >= 0 && x <= width) {
      ctx.beginPath();
      ctx.moveTo(x, 0);
      ctx.lineTo(x, height);
      ctx.strokeStyle = BOARD_BACKGROUND.margin;
      ctx.lineWidth = 1.25;
      ctx.stroke();
    }
  }
}
