// SPDX-License-Identifier: AGPL-3.0-or-later

import { createItemId } from "../createId";
import type { Point, TextBox } from "./types";

/**
 * Text box rules (spec §9.6): the size of a new box, the font size the Size
 * slider sets, growing to fit, resizing, and splitting text into plain and
 * LaTeX parts. Pure.
 */

/** A new box on screen: 260 × 80 px. */
export const NEW_BOX_PX = { height: 80, width: 260 };
/** A resized box is never smaller than this on screen. */
export const MIN_BOX_PX = { height: 44, width: 130 };
/** Padding inside a box, in board units (vertical, horizontal). */
export const TEXT_PADDING = { x: 10, y: 6 };
export const TEXT_LINE_HEIGHT = 1.25;

/** Font size for a brush size, in screen px. */
export const fontSizePx = (size: number) => Math.max(18, 4 * size);

/** A new, empty box at `at`, sized for the current zoom so it always looks the same. */
export function newTextBox(at: Point, color: string, size: number, zoom: number): TextBox {
  return {
    color,
    fontSize: fontSizePx(size) / zoom,
    height: NEW_BOX_PX.height / zoom,
    id: createItemId(),
    text: "",
    width: NEW_BOX_PX.width / zoom,
    x: at.x,
    y: at.y,
  };
}

export const isBlankText = (box: TextBox) => box.text.trim() === "";

/** Corner names for the four resize handles. */
export type Corner = "nw" | "ne" | "se" | "sw";

/**
 * The box resized from `start` by dragging `corner` by (dx, dy) board
 * units: the opposite corner stays fixed, the font size doesn't change and
 * the box never gets smaller than the minimum.
 */
export function resizeBox(
  start: TextBox,
  corner: Corner,
  dx: number,
  dy: number,
  minWidth: number,
  minHeight: number
): TextBox {
  const west = corner === "nw" || corner === "sw";
  const north = corner === "nw" || corner === "ne";
  const width = Math.max(minWidth, start.width + (west ? -dx : dx));
  const height = Math.max(minHeight, start.height + (north ? -dy : dy));
  return {
    ...start,
    height,
    width,
    x: west ? start.x + start.width - width : start.x,
    y: north ? start.y + start.height - height : start.y,
  };
}

// ── LaTeX ──────────────────────────────────────────────────────────────

export type TextSegment =
  | { text: string; type: "text" }
  | { display: boolean; tex: string; type: "math" };

const DELIMITERS: { close: string; display: boolean; open: string }[] = [
  { close: "$$", display: true, open: "$$" },
  { close: "\\)", display: false, open: "\\(" },
  { close: "$", display: false, open: "$" },
  { close: "\\]", display: true, open: "\\[" },
];

/** Whether the character at `index` is preceded by an odd number of backslashes. */
function escaped(source: string, index: number): boolean {
  let count = 0;
  for (let i = index - 1; i >= 0 && source[i] === "\\"; i -= 1) count += 1;
  return count % 2 === 1;
}

/** The next unescaped `token` at or after `from`, or −1. */
function findUnescaped(source: string, token: string, from: number): number {
  let index = source.indexOf(token, from);
  while (index >= 0 && escaped(source, index)) index = source.indexOf(token, index + 1);
  return index;
}

/**
 * Split text into plain and math parts (spec §9.6). At each position the
 * delimiters are tried in the order `$$`, `\(`, `$`, `\[`; an escaped one is
 * plain text, and an opening delimiter with no closing one leaves the rest
 * as plain text.
 */
export function splitLatex(source: string): TextSegment[] {
  const segments: TextSegment[] = [];
  let plain = "";
  let index = 0;
  const flush = () => {
    if (plain) segments.push({ text: plain, type: "text" });
    plain = "";
  };
  while (index < source.length) {
    const match = DELIMITERS.find(
      (delimiter) => source.startsWith(delimiter.open, index) && !escaped(source, index)
    );
    if (!match) {
      plain += source[index];
      index += 1;
      continue;
    }
    const start = index + match.open.length;
    const end = findUnescaped(source, match.close, start);
    if (end < 0) {
      plain += source.slice(index);
      break;
    }
    flush();
    segments.push({ display: match.display, tex: source.slice(start, end), type: "math" });
    index = end + match.close.length;
  }
  flush();
  return segments;
}

/** Whether the text has any math in it. */
export const hasLatex = (source: string) => splitLatex(source).some((part) => part.type === "math");
