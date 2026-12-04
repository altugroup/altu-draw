// SPDX-License-Identifier: AGPL-3.0-or-later

import { firstPoint } from "../geometry";
import { isClickArtifact, pointInRect } from "../hitTest";
import type { Stroke } from "../types";

/**
 * Double-click support (spec §8.1, §8.3): the recently committed strokes and
 * click-speck selection. Pure apart from the small ring buffer. Two taps of
 * the Pencil tip are never a double-tap (§8.2).
 */

export const RECENT_WINDOW_MS = 800;
const RECENT_LIMIT = 4;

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
 * Click specks to remove when a double-click opens a box or image (§8.3): the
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
