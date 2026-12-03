// SPDX-License-Identifier: AGPL-3.0-or-later

import { firstPoint } from "../geometry";
import { isClickArtifact, pointInRect } from "../hitTest";
import type { Stroke } from "../types";

/**
 * Double-tap support (spec §8.2, §8.3): the recently committed strokes, the
 * Pencil double-tap decision and click-speck selection. Pure apart from the
 * small ring buffer.
 */

export const RECENT_WINDOW_MS = 800;
const RECENT_LIMIT = 4;
/** The two taps of a Pencil double-tap must be this close on screen. */
const DOUBLE_TAP_DISTANCE_PX = 24;

export type RecentStroke = { at: number; stroke: Stroke; zoom: number };

export class RecentStrokes {
  private items: RecentStroke[] = [];

  add(stroke: Stroke, zoom: number, at: number) {
    this.items.push({ at, stroke, zoom });
    if (this.items.length > RECENT_LIMIT) this.items.shift();
  }

  /** Newest last. */
  list(): readonly RecentStroke[] {
    return this.items;
  }

  /** Committed within the last 800 ms. */
  within(now: number): RecentStroke[] {
    return this.items.filter((item) => now - item.at <= RECENT_WINDOW_MS);
  }
}

/**
 * Decide on lift whether the stroke just committed completes a Pencil
 * double-tap: both it and the previous stroke are click artifacts, the
 * previous one was committed within 800 ms, and the two are within 24 screen
 * px of each other (at the current zoom).
 */
export function isPencilDoubleTap(recent: readonly RecentStroke[], zoom: number): boolean {
  if (recent.length < 2) return false;
  const last = recent[recent.length - 1];
  const previous = recent[recent.length - 2];
  if (last.at - previous.at > RECENT_WINDOW_MS) return false;
  if (!isClickArtifact(last.stroke, last.zoom) || !isClickArtifact(previous.stroke, previous.zoom)) {
    return false;
  }
  const a = firstPoint(last.stroke.geometry);
  const b = firstPoint(previous.stroke.geometry);
  return Math.hypot(a.x - b.x, a.y - b.y) * zoom <= DOUBLE_TAP_DISTANCE_PX;
}

/**
 * Click specks to remove when a double-tap opens a box or image (§8.3): the
 * candidates that are click artifacts with their first point inside `rect`.
 * Larger ink is never removed.
 */
export function speckIds(
  candidates: { stroke: Stroke; zoom: number }[],
  rect: { height: number; width: number; x: number; y: number }
): Set<string> {
  const ids = new Set<string>();
  for (const { stroke, zoom } of candidates) {
    if (isClickArtifact(stroke, zoom) && pointInRect(firstPoint(stroke.geometry), rect)) {
      ids.add(stroke.id);
    }
  }
  return ids;
}
