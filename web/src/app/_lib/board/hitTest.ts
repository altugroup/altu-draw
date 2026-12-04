// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  geometryBounds,
  outlinePolyline,
  segmentDistance,
  segmentToRingDistance,
} from "./geometry";
import { imagesBackToFront } from "./layers";
import type { Board, BoardImage, Point, Stroke, TextBox } from "./types";

/**
 * Pure hit-testing against board items. All distances are board units; the
 * callers convert screen-px reaches with the zoom.
 */

/** Shortest distance from segment a–b to the stroke's outline (spec §6.7). */
export function segmentToStrokeDistance(stroke: Stroke, a: Point, b: Point): number {
  const geometry = stroke.geometry;
  if (geometry.kind === "circle") {
    // The ring only: the inside of a circle is not part of it.
    return segmentToRingDistance(a, b, { x: geometry.cx, y: geometry.cy }, geometry.r);
  }
  const outline = outlinePolyline(geometry);
  if (outline.length === 1) return segmentDistance(a, b, outline[0], outline[0]);
  let best = Infinity;
  for (let index = 1; index < outline.length; index += 1) {
    const d = segmentDistance(a, b, outline[index - 1], outline[index]);
    if (d < best) {
      best = d;
      if (best === 0) break;
    }
  }
  return best;
}

/** Whether a sweep segment with `radius` reach touches the stroke. */
export const sweepTouchesStroke = (stroke: Stroke, a: Point, b: Point, radius: number) =>
  segmentToStrokeDistance(stroke, a, b) <= radius + stroke.width / 2;

/**
 * Shortest distance from segment a–b to a text box's rectangle, the inside
 * included: 0 when the segment touches or enters the box (spec §6.7).
 */
export function segmentToBoxDistance(
  box: { height: number; width: number; x: number; y: number },
  a: Point,
  b: Point
): number {
  if (inBox(a, box) || inBox(b, box)) return 0;
  const left = box.x;
  const top = box.y;
  const right = box.x + box.width;
  const bottom = box.y + box.height;
  const corners: Point[] = [
    { x: left, y: top },
    { x: right, y: top },
    { x: right, y: bottom },
    { x: left, y: bottom },
  ];
  let best = Infinity;
  for (let index = 0; index < 4; index += 1) {
    best = Math.min(best, segmentDistance(a, b, corners[index], corners[(index + 1) % 4]));
    if (best === 0) break;
  }
  return best;
}

/** Whether a sweep segment with `radius` reach touches the text box. */
export const sweepTouchesTextBox = (box: TextBox, a: Point, b: Point, radius: number) =>
  segmentToBoxDistance(box, a, b) <= radius;

/**
 * A click artifact (spec §6.5): a stroke whose points span at most 8 × 8
 * screen px at the zoom it was drawn at.
 */
export function isClickArtifact(stroke: Stroke, zoomWhenDrawn: number): boolean {
  const bounds = geometryBounds(stroke.geometry);
  const limit = 8 / zoomWhenDrawn;
  return bounds.maxX - bounds.minX <= limit && bounds.maxY - bounds.minY <= limit;
}

const inBox = (p: Point, box: { height: number; width: number; x: number; y: number }) =>
  p.x >= box.x && p.x <= box.x + box.width && p.y >= box.y && p.y <= box.y + box.height;

/** The topmost text box containing `p` (later boxes sit above). */
export function textBoxAt(board: Board, p: Point): TextBox | null {
  for (let index = board.texts.length - 1; index >= 0; index -= 1) {
    if (inBox(p, board.texts[index])) return board.texts[index];
  }
  return null;
}

/** The topmost image containing `p`, front layer first. */
export function imageAt(board: Board, p: Point): BoardImage | null {
  const stack = imagesBackToFront(board.images);
  for (let index = stack.length - 1; index >= 0; index -= 1) {
    if (inBox(p, stack[index])) return stack[index];
  }
  return null;
}

export const pointInRect = inBox;
