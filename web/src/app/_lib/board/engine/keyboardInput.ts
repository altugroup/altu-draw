// SPDX-License-Identifier: AGPL-3.0-or-later

import { isAnyMenuOpen } from "../../ui/openMenus";
import { isTypingTarget, keyCommand, type KeyCommand } from "../input/keyboard";
import type { BoardEngine } from "./BoardEngine";

/**
 * Board shortcuts on the window (spec §15). The mapping is `keyCommand`;
 * this runs the commands. Stage 2 plugs in the commands whose features it
 * adds (selection delete, layers, stickers, new text box) through `extra`.
 */

export type KeyExtensions = {
  /** Backspace/Delete with a selection in the Select tool. Return true if handled. */
  deleteSelection?: () => boolean;
  /** Number keys: stickers. */
  digit?: (digit: number) => void;
  /** `[` and `]` with an active image. */
  layer?: (direction: -1 | 1) => void;
  /** T: create a text box at the last pointer position. */
  newText?: () => void;
};

export function attachKeyboard(engine: BoardEngine, extra: () => KeyExtensions): () => void {
  const run = (command: KeyCommand): boolean => {
    const ext = extra();
    // A read-only board (spec §17.8): only the keys that change nothing.
    if (engine.readOnly && command.type !== "escape" && command.type !== "toggle-hints" && command.type !== "home") {
      return false;
    }
    switch (command.type) {
      case "escape":
        engine.escape();
        return false; // Leave the key alone (e.g. a field's own Escape).
      case "delete":
        if (engine.state.tool === "select" && engine.state.selection.length > 0) {
          return ext.deleteSelection?.() ?? false;
        }
        if (engine.state.activeImageId) {
          engine.deleteActiveImage();
          return true;
        }
        return false;
      case "layer":
        if (!engine.state.activeImageId || !ext.layer) return false;
        ext.layer(command.direction);
        return true;
      case "undo":
        engine.undo();
        return true;
      case "redo":
        engine.redo();
        return true;
      case "toggle-hints":
        engine.toggleHints();
        return true;
      case "digit":
        // Digits are always consumed outside text fields.
        ext.digit?.(command.digit);
        return true;
      case "tool":
        engine.setTool(command.tool);
        return true;
      case "new-text":
        engine.setTool("text");
        ext.newText?.();
        return true;
      case "home":
        engine.resetCamera();
        return true;
      case "brush":
        engine.setBrush(command.brush);
        return true;
      case "shape":
        engine.setShape(command.shape);
        return true;
    }
  };

  const onKeyDown = (event: KeyboardEvent) => {
    if (event.defaultPrevented) return;
    // With a menu open, Escape only closes the menu (the menu handles it).
    if (event.key === "Escape" && isAnyMenuOpen()) return;
    const command = keyCommand(event, isTypingTarget(event.target));
    if (command && run(command)) event.preventDefault();
  };

  window.addEventListener("keydown", onKeyDown);
  return () => window.removeEventListener("keydown", onKeyDown);
}
