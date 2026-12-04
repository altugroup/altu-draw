// SPDX-License-Identifier: AGPL-3.0-or-later

import { createItemId } from "../../createId";
import { deleteItems } from "../selection";
import { MIN_BOX_PX, TEXT_PADDING } from "../text";
import type { Board, Stroke, TextBox } from "../types";
import { inkBounds } from "./rasterize";

/**
 * "Convert to math" (spec §9.7): which selections can be converted, and the
 * board after a conversion. Pure; the recognizer is called elsewhere.
 */

/** The selected strokes when the selection is only strokes (and not empty); else null. */
export function convertibleStrokes(board: Board, ids: readonly string[]): Stroke[] | null {
  if (ids.length === 0) return null;
  const set = new Set(ids);
  if (board.texts.some((box) => set.has(box.id)) || board.images.some((image) => set.has(image.id))) return null;
  const strokes = board.strokes.filter((stroke) => set.has(stroke.id));
  return strokes.length === ids.length ? strokes : null;
}

/** The colour most of the ink is drawn in (ties: the first stroke's). */
function mainColour(strokes: readonly Stroke[]): string {
  const counts = new Map<string, number>();
  for (const stroke of strokes) counts.set(stroke.color, (counts.get(stroke.color) ?? 0) + 1);
  let best = strokes[0].color;
  for (const [color, count] of counts) if (count > (counts.get(best) ?? 0)) best = color;
  return best;
}

/** Font size from the handwriting's height: a formula about as tall as it was written. */
export const MATH_FONT_RATIO = 0.6;
/** Bounds of the font size, in screen px at the zoom of the conversion. */
const FONT_PX = { max: 160, min: 14 };

/**
 * The text box that replaces the handwriting: display math (`$$…$$`) in
 * the ink's main colour, over the ink's box, at least the minimum box size.
 */
export function mathTextBox(strokes: readonly Stroke[], latex: string, zoom: number): TextBox | null {
  const bounds = inkBounds(strokes);
  if (!bounds || strokes.length === 0) return null;
  const inkW = bounds.maxX - bounds.minX;
  const inkH = bounds.maxY - bounds.minY;
  const fontSize = Math.min(FONT_PX.max / zoom, Math.max(FONT_PX.min / zoom, inkH * MATH_FONT_RATIO));
  const width = Math.max(MIN_BOX_PX.width / zoom, inkW + 2 * TEXT_PADDING.x);
  const height = Math.max(MIN_BOX_PX.height / zoom, inkH + 2 * TEXT_PADDING.y);
  return {
    color: mainColour(strokes),
    fontSize,
    height,
    id: createItemId(),
    text: `$$${latex}$$`,
    width,
    x: bounds.minX + inkW / 2 - width / 2,
    y: bounds.minY + inkH / 2 - height / 2,
  };
}

/** The board with the strokes replaced by the box. */
export function replaceWithMath(board: Board, strokes: readonly Stroke[], box: TextBox): Board {
  const without = deleteItems(
    board,
    strokes.map((stroke) => stroke.id)
  );
  return { ...without, texts: [...without.texts, box] };
}
