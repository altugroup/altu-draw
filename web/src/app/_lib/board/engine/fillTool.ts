// SPDX-License-Identifier: AGPL-3.0-or-later

import { applyFill, fillTargetAt } from "../fill";
import type { ToolPressHandler } from "./actions";
import type { BoardEngine } from "./BoardEngine";

/**
 * The Fill tool's press (spec §9.5): fill the smallest closed stroke under
 * the point with the active colour, as one undo step. A press with nothing
 * to fill lets a finger pan; one that hits a shape never pans, even when the
 * colour is already the same (no step then).
 */
export function fillPressHandler(engine: BoardEngine): ToolPressHandler {
  return (_event, at) => {
    const board = engine.board;
    if (!fillTargetAt(board, at)) return { type: "none" };
    const next = applyFill(board, at, engine.state.color);
    if (next !== board) engine.commit(next);
    return { type: "consumed" };
  };
}
