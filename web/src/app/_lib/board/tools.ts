// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  INK_DEFAULT_COLOUR,
  INK_HIGHLIGHTER,
  INK_OPACITY,
  INK_PALETTE,
  INK_QUICK_COLOURS,
  INK_SIZE,
} from "../tokens.generated";
import type { ShapeKind } from "./geometry";

/**
 * Tool vocabulary and the numbers behind the toolbar (spec §9, §20).
 */

export type ToolMode = "draw" | "select" | "fill" | "text";

/** The Draw tool's brush choice; the eraser is a brush you pick, not ink. */
export type BrushChoice = "pen" | "highlighter" | "eraser";

export type ShapeChoice = "freehand" | ShapeKind;

// Colours and brush ranges come from spec/tokens.json (`pnpm codegen`), so the
// iPad app offers exactly the same ones.
export const QUICK_COLOURS = INK_QUICK_COLOURS;
export const PALETTE = INK_PALETTE;
export const SIZE = INK_SIZE;
export const OPACITY = INK_OPACITY;
export const DEFAULT_COLOUR = INK_DEFAULT_COLOUR;
/** The highlighter slot's starting colour, size and opacity (spec §9.4). */
export const HIGHLIGHTER_STYLE = {
  color: INK_HIGHLIGHTER.colour,
  opacity: INK_HIGHLIGHTER.opacity,
  size: INK_HIGHLIGHTER.size,
};

export const clampSize = (size: number) => Math.min(SIZE.max, Math.max(SIZE.min, size));
export const clampOpacity = (opacity: number) =>
  Math.min(OPACITY.max, Math.max(OPACITY.min, opacity));

/** One Alt + wheel step at the current size (spec §2.4); Shift doubles it. */
export function sizeStep(size: number, shift: boolean): number {
  const step = size < 4 ? 0.5 : size < 20 ? 1 : size < 60 ? 2 : size < 200 ? 4 : 8;
  return shift ? step * 2 : step;
}

/** The size after one Alt + wheel event: wheel down grows the brush. */
export function sizeAfterWheel(size: number, deltaY: number, shift: boolean): number {
  if (deltaY === 0) return size;
  const step = sizeStep(size, shift);
  return clampSize(size + (deltaY > 0 ? step : -step));
}

/** Stroke eraser reach on screen (spec §6.7). */
export const eraserRadiusPx = (size: number, zoom: number) => Math.max((size * zoom) / 2, 6);

export const SHAPE_KEYS: Record<ShapeChoice, string> = {
  circle: "C",
  freehand: "F",
  line: "L",
  rightTriangle: "R",
  square: "S",
  triangle: "G",
};

export const SHAPE_LABELS: Record<ShapeChoice, string> = {
  circle: "Circle",
  freehand: "Freehand",
  line: "Line",
  rightTriangle: "Right Triangle",
  square: "Square",
  triangle: "Triangle",
};

export const SHAPE_ORDER: ShapeChoice[] = [
  "freehand",
  "line",
  "square",
  "circle",
  "triangle",
  "rightTriangle",
];
