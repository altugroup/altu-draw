// SPDX-License-Identifier: AGPL-3.0-or-later

import type { PointerKind } from "./input/pointers";
import type { Point } from "./types";

/**
 * Dragging a sticker out of the drawer onto the board (spec §11).
 *
 * A press on a tile that moves more than {@link STICKER_DRAG_THRESHOLD_PX}
 * becomes a drag; one that doesn't is a tap (the tile's own click places the
 * sticker in the middle of the view). With a finger or the Pencil in a drawer
 * whose grid scrolls, a quick swipe scrolls the grid instead: the press has
 * to rest for {@link STICKER_DRAG_HOLD_MS} first. A mouse always drags.
 *
 * Releasing a drag over the board places the sticker centred on that point;
 * anywhere else (the drawer, the toolbar, outside the board) cancels.
 *
 * DOM-free: positions are screen points and times are passed in, so the
 * rules can be tested directly (logic vectors `stickerDrag.StickerDrag`).
 */

/** Movement, in screen px, that turns a press into a drag (or a scroll). */
export const STICKER_DRAG_THRESHOLD_PX = 6;
/** How long a finger or the Pencil rests before it can drag out of a scrolling grid. */
export const STICKER_DRAG_HOLD_MS = 300;

/**
 * - `pressed`: down, not moved past the threshold yet.
 * - `held`: rested long enough; the next movement drags.
 * - `dragging`: the sticker follows the pointer.
 * - `scrolling`: the movement was the grid's to scroll; nothing more happens.
 * - `ended`: released or cancelled.
 */
export type StickerDragPhase = "dragging" | "ended" | "held" | "pressed" | "scrolling";

/** What a release does: the tile's click places it, the drop places it, or nothing. */
export type StickerDragOutcome = "cancel" | "none" | "place" | "tap";

export class StickerDrag {
  private phaseValue: StickerDragPhase = "pressed";

  constructor(
    readonly kind: PointerKind,
    /** Whether the drawer's grid can scroll (it holds more than fits). */
    readonly scrollable: boolean,
    readonly start: Point,
    readonly startedAt: number
  ) {}

  get phase(): StickerDragPhase {
    return this.phaseValue;
  }

  /** Whether the press has to rest before it can drag. */
  get waitsForHold(): boolean {
    return this.kind !== "mouse" && this.scrollable;
  }

  /** Whether the preview follows the pointer (held or dragging). */
  get showsPreview(): boolean {
    return this.phaseValue === "held" || this.phaseValue === "dragging";
  }

  /** Time passes with the pointer still. */
  wait(at: number): StickerDragPhase {
    if (this.phaseValue === "pressed" && this.waitsForHold && at - this.startedAt >= STICKER_DRAG_HOLD_MS) {
      this.phaseValue = "held";
    }
    return this.phaseValue;
  }

  /** The pointer moved to `point` (screen px) at `at` (ms). */
  move(point: Point, at: number): StickerDragPhase {
    this.wait(at);
    if (this.phaseValue !== "pressed" && this.phaseValue !== "held") return this.phaseValue;
    const distance = Math.hypot(point.x - this.start.x, point.y - this.start.y);
    if (distance <= STICKER_DRAG_THRESHOLD_PX) return this.phaseValue;
    this.phaseValue = this.phaseValue === "pressed" && this.waitsForHold ? "scrolling" : "dragging";
    return this.phaseValue;
  }

  /**
   * The pointer was lifted at `point`. `overBoard`: whether that point is on
   * the board itself, not on the drawer, the toolbar or outside the board.
   */
  release(point: Point, at: number, overBoard: boolean): StickerDragOutcome {
    const phase = this.move(point, at);
    this.phaseValue = "ended";
    if (phase === "pressed" || phase === "held") return "tap";
    if (phase === "dragging") return overBoard ? "place" : "cancel";
    return "none";
  }

  /** The press was taken away (Escape, the system, another gesture). */
  cancel(): StickerDragOutcome {
    const dragging = this.phaseValue === "dragging";
    this.phaseValue = "ended";
    return dragging ? "cancel" : "none";
  }
}
