// SPDX-License-Identifier: AGPL-3.0-or-later

import { newTextBox } from "../text";
import type { Point } from "../types";
import { replaceText, type BoardEngine } from "./BoardEngine";

/**
 * Text box operations (spec §9.6) on top of the engine's change groups:
 * creating a box is one step, and a typing session is one step (committed
 * when editing stops or after 1 s without typing, amended while it goes on).
 */

/** Make a new, empty box at `at` and start editing it. */
export function createTextAt(engine: BoardEngine, at: Point) {
  const { color, size } = engine.state;
  const box = newTextBox(at, color, size, engine.camera.zoom);
  engine.noteLocalText(box.id);
  engine.ui.set({ activeImageId: null });
  engine.commit({ ...engine.board, texts: [...engine.board.texts, box] });
  engine.setEditingText(box.id);
  return box;
}

/** T: switch to Text and make a box at the last pointer position. */
export function createTextAtPointer(engine: BoardEngine) {
  engine.setTool("text");
  createTextAt(engine, engine.placementPoint());
}

/** The text of a box being edited changed. */
export function setText(engine: BoardEngine, id: string, text: string) {
  const box = engine.board.texts.find((item) => item.id === id);
  if (!box || box.text === text) return;
  engine.changeLive(replaceText(engine.board, { ...box, text }), `text:${id}`);
}

/** The box's content needs `height` board units: grow (never shrink). */
export function growText(engine: BoardEngine, id: string, height: number) {
  const box = engine.board.texts.find((item) => item.id === id);
  if (!box || height <= box.height + 0.01) return;
  const key = engine.groupKey?.endsWith(`:${id}`) ? engine.groupKey : `text:${id}`;
  engine.changeLive(replaceText(engine.board, { ...box, height }), key);
}

/** Delete a box as one step (toolbar Delete while it is being edited). */
export function deleteText(engine: BoardEngine, id: string) {
  engine.endGroup();
  engine.ui.set({ editingTextId: null });
  engine.commit({ ...engine.board, texts: engine.board.texts.filter((box) => box.id !== id) });
}
