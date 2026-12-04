// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Rect } from "./geometry";

/**
 * Where the move grip of the edited text box and of the active image goes
 * (spec §9.6, §10.5). Mirrors ios/CanvasEngine/Sources/CanvasEngine/Board/Grip.swift.
 */

/** The grip's size in screen px. */
export const GRIP_WIDTH = 36;
export const GRIP_HEIGHT = 22;

/**
 * The grip's top, in screen px, for a box whose top edge is at `top`: 28 px
 * above the box, or 4 px inside it when that would put the grip above
 * `clear` (the box's top above `clear`: then 4 px below `clear`, still over
 * the box). `clear` is the first line of the view a press can reach
 * (`gripClearLine`); 0 is the top of the view.
 */
export const gripTop = (top: number, clear = 0) => (top < clear + 26 ? Math.max(top, clear) + 4 : top - 28);

/**
 * The line a grip at `left` must stay below: the top of the view's safe
 * area, or the bottom of the toolbar, which floats over the board, when the
 * grip would sit under it. A grip above that line shows but cannot be
 * pressed (issue #9).
 */
export function gripClearLine(left: number, safeTop: number, toolbar: Rect | null): number {
  if (!toolbar || toolbar.maxY <= toolbar.minY || left >= toolbar.maxX || left + GRIP_WIDTH <= toolbar.minX) return safeTop;
  return Math.max(safeTop, toolbar.maxY);
}
