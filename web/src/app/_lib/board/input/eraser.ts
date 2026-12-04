// SPDX-License-Identifier: AGPL-3.0-or-later

import { padRect, pointsBounds, rectsOverlap, strokeInkBounds } from "../geometry";
import { sweepTouchesStroke, sweepTouchesTextBox } from "../hitTest";
import type { Point, Stroke, TextBox } from "../types";

/**
 * The stroke eraser's reach test (spec §6.7): the ids of every stroke that
 * the segment a–b touches with `radius` reach (board units). A press is the
 * zero-length segment a–a. Images are never erased; text boxes are tested
 * separately (`textsTouchedBy`).
 */
export function strokesTouchedBy(strokes: Stroke[], a: Point, b: Point, radius: number): string[] {
  const sweep = padRect(pointsBounds([a, b]), radius);
  const touched: string[] = [];
  for (const stroke of strokes) {
    if (!rectsOverlap(strokeInkBounds(stroke), sweep)) continue;
    if (sweepTouchesStroke(stroke, a, b, radius)) touched.push(stroke.id);
  }
  return touched;
}

/**
 * The text boxes the eraser removes (spec §6.7): the ids of every text box
 * (LaTeX boxes included) whose rectangle comes within `radius` of the
 * segment a–b. The whole box goes; nothing is split. Ids in board order.
 */
export function textsTouchedBy(texts: TextBox[], a: Point, b: Point, radius: number): string[] {
  const touched: string[] = [];
  for (const box of texts) {
    if (sweepTouchesTextBox(box, a, b, radius)) touched.push(box.id);
  }
  return touched;
}
