// SPDX-License-Identifier: AGPL-3.0-or-later

import { addSticker, copyToBoardClipboard, createSticker, type Sticker } from "../../stickers";
import { translateContent } from "../content";
import type { Rect } from "../geometry";
import { frontOrder, moveLayer } from "../layers";
import {
  addContent,
  contentIds,
  deleteItems,
  selectedContent,
  selectionBounds,
} from "../selection";
import type { BoardContent, BoardImage, Point } from "../types";
import type { BoardEngine } from "./BoardEngine";
import { deleteText } from "./textEditing";

/**
 * Operations on whole pieces of board content: deleting the selection or
 * the active item, copying, placing pasted content and stickers, saving
 * stickers and moving the active image between layers.
 */

/** Normalised content: top-left at (0, 0), with its size. */
export type Normalised = BoardContent & { height: number; width: number };

const rectBox = (rect: Rect) => ({
  height: rect.maxY - rect.minY,
  width: rect.maxX - rect.minX,
  x: rect.minX,
  y: rect.minY,
});

/** Stable key for "this exact selection" (the sticker pill's saved state). */
export const selectionKey = (ids: readonly string[]) => [...ids].sort().join(",");

/** Delete the selection as one step. */
export function deleteSelection(engine: BoardEngine): boolean {
  const ids = engine.state.selection;
  if (ids.length === 0) return false;
  engine.commit(deleteItems(engine.board, ids));
  engine.ui.set({ selection: [] });
  return true;
}

/** The toolbar Delete button: the edited box, the active image, or the selection. */
export function deleteActive(engine: BoardEngine) {
  const { activeImageId, editingTextId, selection } = engine.state;
  if (editingTextId) deleteText(engine, editingTextId);
  else if (activeImageId) engine.deleteActiveImage();
  else if (selection.length > 0) deleteSelection(engine);
}

/** `[` / `]` and the layer buttons: move the active image one step. */
export function moveActiveImageLayer(engine: BoardEngine, direction: -1 | 1) {
  const id = engine.state.activeImageId;
  if (!id) return;
  const moved = moveLayer(engine.board.images, id, direction);
  if (!moved) return;
  engine.commit({
    ...engine.board,
    images: engine.board.images.map((image) => (image.id === id ? moved : image)),
  });
}

/**
 * Put copied or sticker content on the board centred on `center`, with
 * fresh ids, as one step; then switch to Select with the new items selected.
 * Pasted images keep their layer and their order among themselves, in front
 * of what is already in that layer.
 */
export function placeContent(engine: BoardEngine, source: Normalised, center: Point) {
  const moved = translateContent(source, center.x - source.width / 2, center.y - source.height / 2, true);
  const board = engine.board;
  const images: BoardImage[] = [];
  for (const layer of ["behind", "front"] as const) {
    const base = frontOrder(board.images, layer);
    moved.images
      .filter((image) => image.layer === layer)
      .sort((a, b) => a.order - b.order)
      .forEach((image, index) => images.push({ ...image, order: base + index }));
  }
  const content = { ...moved, images };
  engine.commit(addContent(board, content));
  engine.ui.set({ activeImageId: null });
  engine.setEditingText(null);
  engine.setTool("select");
  engine.select(contentIds(content));
}

/** Place a sticker centred on `center`. */
export const placeSticker = (engine: BoardEngine, sticker: Sticker, center: Point) =>
  placeContent(engine, sticker, center);

/** Copy the selection to the board clipboard; returns the clipboard marker text. */
export function copySelection(engine: BoardEngine): string | null {
  const ids = engine.state.selection;
  const bounds = selectionBounds(engine.board, ids);
  if (!bounds) return null;
  return copyToBoardClipboard(selectedContent(engine.board, ids), rectBox(bounds));
}

/** Save the selection as a sticker; resolves to its number. */
export async function saveSelectionAsSticker(engine: BoardEngine): Promise<number | null> {
  const ids = engine.state.selection;
  const bounds = selectionBounds(engine.board, ids);
  if (!bounds) return null;
  const sticker = createSticker(selectedContent(engine.board, ids), rectBox(bounds));
  const number = await addSticker(sticker);
  engine.ui.set({ savedSticker: { key: selectionKey(ids), number } });
  return number;
}
