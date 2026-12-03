// SPDX-License-Identifier: AGPL-3.0-or-later

import { padRect, pointsBounds, rectsOverlap, strokeInkBounds } from "../geometry";
import { sweepTouchesStroke } from "../hitTest";
import type { Point, Stroke } from "../types";

/**
 * The stroke eraser's reach test (spec §6.7): the ids of every stroke that
 * the segment a–b touches with `radius` reach (board units). A press is the
 * zero-length segment a–a. Text boxes and images are never erased.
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
