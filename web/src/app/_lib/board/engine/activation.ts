// SPDX-License-Identifier: AGPL-3.0-or-later

import { imageAt, pointInRect } from "../hitTest";
import { isBlankText } from "../text";
import { RECENT_WINDOW_MS, speckIds } from "../input/doubleTap";
import type { Board, Point, Stroke } from "../types";
import type { BoardEngine } from "./BoardEngine";

/**
 * What a double-click or double-tap at P does (spec §8.1 steps 1–2, §8.3).
 *
 * 1. A text box contains P: remove click specks inside it, switch to Text,
 *    deactivate any image and edit that box (the text box UI focuses it,
 *    caret at the end, when `editingTextId` changes).
 * 2. Else an image contains P (topmost first): make it active, stop editing
 *    text, remove click specks inside it, and delete the most recently
 *    created text box if it is empty with its top-left inside the image
 *    (the first click made it in the Text tool).
 *
 * The removals are one undo step together with opening the box or image,
 * and go to sync like any other step. Returns whether anything was hit.
 *
 * Step 1 looks only at boxes with text: an empty box under P is the one the
 * double-click's own clicks just made in the Text tool, which step 2 removes.
 */
export function activateAt(engine: BoardEngine, point: Point, openStroke: Stroke | null): boolean {
  const board = engine.board;
  const now = performance.now();
  const candidates = [
    ...(openStroke ? [{ stroke: openStroke, zoom: engine.camera.zoom }] : []),
    ...engine.recent.list().filter((item) => now - item.at <= RECENT_WINDOW_MS),
  ];

  // Text boxes are hit at the size they are shown (rendered LaTeX).
  const shown = engine.hitBoard.texts;
  const box = [...shown].reverse().find((item) => !isBlankText(item) && pointInRect(point, item));
  if (box) {
    // Someone else is typing in it (collaboration §6.2): the toast, nothing else.
    if (engine.refuseLockedText(box.id)) return true;
    engine.commit(withoutStrokes(board, speckIds(candidates, box)));
    engine.setTool("text");
    engine.ui.set({ activeImageId: null });
    engine.setEditingText(box.id);
    return true;
  }

  const image = imageAt(board, point);
  if (image) {
    let next = withoutStrokes(board, speckIds(candidates, image));
    const newest = next.texts[next.texts.length - 1];
    if (
      newest &&
      !newest.text.trim() &&
      newest.x >= image.x &&
      newest.x <= image.x + image.width &&
      newest.y >= image.y &&
      newest.y <= image.y + image.height
    ) {
      next = { ...next, texts: next.texts.slice(0, -1) };
    }
    engine.commit(next);
    engine.setEditingText(null);
    engine.ui.set({ activeImageId: image.id });
    return true;
  }

  return false;
}

function withoutStrokes(board: Board, ids: Set<string>): Board {
  if (ids.size === 0) return board;
  return { ...board, strokes: board.strokes.filter((stroke) => !ids.has(stroke.id)) };
}
