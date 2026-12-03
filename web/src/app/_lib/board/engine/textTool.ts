// SPDX-License-Identifier: AGPL-3.0-or-later

import type { ToolPressHandler } from "./actions";
import type { BoardEngine } from "./BoardEngine";
import { createTextAt } from "./textEditing";

/**
 * The Text tool's press on an empty part of the board (spec §9.6). Presses
 * on a box go to the box itself, never here. While a box is being edited
 * the tap only stops editing; otherwise it makes a new box there.
 */
export function textPressHandler(engine: BoardEngine): ToolPressHandler {
  return (_event, at) => {
    if (engine.state.editingTextId) {
      engine.setEditingText(null);
      return { type: "consumed" };
    }
    createTextAt(engine, at);
    return { type: "consumed" };
  };
}
