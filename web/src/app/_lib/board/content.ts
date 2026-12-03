// SPDX-License-Identifier: AGPL-3.0-or-later

import { createItemId } from "../createId";
import { geometryBounds, padRect, unionRect, translateGeometry, type Rect } from "./geometry";
import type { BoardContent, Stroke } from "./types";

/**
 * Whole-content operations shared by stickers, the clipboard and (later)
 * selection: bounds, moving and re-identifying a set of items.
 */

/** Selection padding for a stroke's box (spec §9.7). */
export const strokeSelectionPad = (stroke: Stroke) => Math.max(4, 2 * stroke.width);

/** The combined box of the content, strokes padded as for a selection. */
export function contentBounds(content: BoardContent): Rect | null {
  let rect: Rect | null = null;
  for (const stroke of content.strokes) {
    rect = unionRect(rect, padRect(geometryBounds(stroke.geometry), strokeSelectionPad(stroke)));
  }
  for (const box of [...content.texts, ...content.images]) {
    rect = unionRect(rect, {
      maxX: box.x + box.width,
      maxY: box.y + box.height,
      minX: box.x,
      minY: box.y,
    });
  }
  return rect;
}

/** The content moved by (dx, dy); with `freshIds`, every item gets a new id. */
export function translateContent(
  content: BoardContent,
  dx: number,
  dy: number,
  freshIds = false
): BoardContent {
  const id = (old: string) => (freshIds ? createItemId() : old);
  return {
    images: content.images.map((image) => ({
      ...image,
      id: id(image.id),
      x: image.x + dx,
      y: image.y + dy,
    })),
    strokes: content.strokes.map((stroke) => ({
      ...stroke,
      geometry: translateGeometry(stroke.geometry, dx, dy),
      id: id(stroke.id),
    })),
    texts: content.texts.map((box) => ({
      ...box,
      id: id(box.id),
      x: box.x + dx,
      y: box.y + dy,
    })),
  };
}
