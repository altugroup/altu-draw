// SPDX-License-Identifier: AGPL-3.0-or-later

import { BOARD_BACKGROUND } from "../tokens.generated";

/**
 * The board's background (spec §13, §16; spec/board-format.md §6.4): its
 * colour and the paper drawn on it. Stored in the board as one record with a
 * fixed id, so it syncs and is merged like any item (last writer wins). A
 * board without it has the default: black with the square grid.
 */

/** The kinds of paper. "Blank" is `grid: false` (the pattern is kept for the Grid tile). */
export const BACKGROUND_PATTERNS = ["square", "dot", "lined", "graph", "isometric"] as const;
export type BackgroundPattern = (typeof BACKGROUND_PATTERNS)[number];

export const BACKGROUND_SPACINGS = ["small", "medium", "large"] as const;
export type BackgroundSpacing = (typeof BACKGROUND_SPACINGS)[number];

export type BoardBackground = {
  /** Opaque hex colour (`#rrggbb`, or a palette colour's spelling, board-format §5.1). */
  color: string;
  /** Whether the pattern is drawn. Off = "Blank"; the Grid tile toggles it. */
  grid: boolean;
  /** Opacity of the finest lines, 0 … 1 in steps of 1/200. */
  lineOpacity: number;
  /** Bolder lines every 5 (and 10 on graph paper); not used by lined paper. */
  major: boolean;
  /** The vertical margin line of lined paper; not used by the other patterns. */
  margin: boolean;
  pattern: BackgroundPattern;
  spacing: BackgroundSpacing;
};

/** The fixed id of the background record (ASCII "backgrou"). */
export const BACKGROUND_ID = "6261636b67726f75";

/** The three steps of the Lines control: faint, normal, strong. */
export const LINE_OPACITY_STEPS = [0.04, 0.08, 0.16] as const;

export const DEFAULT_BACKGROUND: BoardBackground = Object.freeze({
  color: BOARD_BACKGROUND.default,
  grid: true,
  lineOpacity: 0.08,
  major: true,
  margin: false,
  pattern: "square",
  spacing: "medium",
});

/** The preset colours of the panel, in order: black, navy, white, cream. */
export const BACKGROUND_PRESETS: readonly string[] = BOARD_BACKGROUND.presets;

/** Default white ink as it is shown on a light background. */
export const LIGHT_BOARD_INK = BOARD_BACKGROUND.lightInk;

/** The colour that default ink becomes on a light background. */
const DEFAULT_INK = "#ffffff";

/**
 * The finest line spacing of each pattern, in board units, for small,
 * medium and large. Major lines are every 5 (graph: every 5 and 10).
 */
export const PATTERN_SPACING: Record<BackgroundPattern, readonly [number, number, number]> = {
  dot: [20, 40, 80],
  graph: [5, 8, 10],
  isometric: [20, 40, 80],
  lined: [24, 32, 48],
  square: [20, 40, 80],
};

export const patternSpacing = (background: BoardBackground) =>
  PATTERN_SPACING[background.pattern][BACKGROUND_SPACINGS.indexOf(background.spacing)];

export const backgroundOf = (board: { background?: BoardBackground }): BoardBackground =>
  board.background ?? DEFAULT_BACKGROUND;

export const sameBackground = (a: BoardBackground, b: BoardBackground) =>
  a.color.toLowerCase() === b.color.toLowerCase() &&
  a.grid === b.grid &&
  a.lineOpacity === b.lineOpacity &&
  a.major === b.major &&
  a.margin === b.margin &&
  a.pattern === b.pattern &&
  a.spacing === b.spacing;

/** `#rrggbb` (any case, or `#rgb`) → [r, g, b], else null. Alpha is not allowed. */
export function backgroundRgb(color: string): [number, number, number] | null {
  if (typeof color !== "string" || !/^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6})$/.test(color)) return null;
  const hex = color.length === 4 ? color.slice(1).replace(/./g, "$&$&") : color.slice(1);
  return [0, 2, 4].map((i) => parseInt(hex.slice(i, i + 2), 16)) as [number, number, number];
}

/**
 * Whether a colour is light: black text on it contrasts more than white
 * (WCAG relative luminance L, light when (L + 0.05)² > 0.0525).
 */
export function isLightColor(color: string): boolean {
  const rgb = backgroundRgb(color);
  if (!rgb) return false;
  const linear = (channel: number) => {
    const c = channel / 255;
    return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
  };
  const luminance = 0.2126 * linear(rgb[0]) + 0.7152 * linear(rgb[1]) + 0.0722 * linear(rgb[2]);
  return (luminance + 0.05) * (luminance + 0.05) > 0.0525;
}

/** The colour of the pattern's lines at `alpha`: white on dark, black on light. */
export const lineColor = (light: boolean, alpha: number) =>
  light ? `rgba(0, 0, 0, ${alpha})` : `rgba(255, 255, 255, ${alpha})`;

/**
 * The colour ink is shown in on this background. Stored colours never
 * change; on a light background the default white ink (`#ffffff`, any case)
 * is shown as near-black so it stays readable. Everything else is as stored.
 */
export function shownInk(color: string, light: boolean): string {
  return light && typeof color === "string" && color.toLowerCase() === DEFAULT_INK ? LIGHT_BOARD_INK : color;
}

/** A background from whatever was stored (JSON), or null when it is not one. */
export function parseBackground(raw: unknown): BoardBackground | null {
  if (typeof raw !== "object" || raw === null) return null;
  const value = raw as Record<string, unknown>;
  if (typeof value.color !== "string" || !backgroundRgb(value.color)) return null;
  if (!BACKGROUND_PATTERNS.includes(value.pattern as BackgroundPattern)) return null;
  if (!BACKGROUND_SPACINGS.includes(value.spacing as BackgroundSpacing)) return null;
  if (typeof value.grid !== "boolean" || typeof value.major !== "boolean" || typeof value.margin !== "boolean") return null;
  const opacity = value.lineOpacity;
  if (typeof opacity !== "number" || !(opacity >= 0 && opacity <= 1)) return null;
  return {
    color: value.color,
    grid: value.grid,
    lineOpacity: opacity,
    major: value.major,
    margin: value.margin,
    pattern: value.pattern as BackgroundPattern,
    spacing: value.spacing as BackgroundSpacing,
  };
}

/** A stroke as it is painted on this background: the same object when nothing changes. */
export function shownStroke<T extends { color: string; fill?: string }>(stroke: T, light: boolean): T {
  if (!light) return stroke;
  const color = shownInk(stroke.color, light);
  const fill = stroke.fill === undefined ? undefined : shownInk(stroke.fill, light);
  if (color === stroke.color && fill === stroke.fill) return stroke;
  return { ...stroke, color, ...(fill === undefined ? {} : { fill }) };
}
