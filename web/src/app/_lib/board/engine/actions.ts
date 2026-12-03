// SPDX-License-Identifier: AGPL-3.0-or-later

import type { PointerKind } from "../input/pointers";
import type { Point } from "../types";

/**
 * The contract between the canvas input layer and whatever a press starts.
 *
 * A press on the canvas may open one `PointerAction` (a stroke, an eraser
 * sweep, and in stage 2 a selection drag, a marquee…). The pointer that
 * opened it owns it (spec §4.2): only that pointer's moves, ups and cancels
 * reach it, enforced once in `CanvasInput`, never in the actions.
 */

export type EndReason =
  /** A real pointerup: `at` is the lift position. */
  | { at: Point; type: "up" }
  /** pointercancel: the position is unreliable and not used. */
  | { type: "cancel" }
  /** A mouse left the canvas (spec §3.4): end and commit, no last point. */
  | { type: "leave" };

export interface PointerAction {
  readonly kind: PointerKind;
  readonly pointerId: number;
  /**
   * A second finger landed during this finger's action (spec §4.4): a
   * stroke is dropped; an eraser sweep keeps and commits what it removed.
   */
  abort(): void;
  /**
   * A Pencil landed while this finger action was open (spec §4.1 step 5):
   * it was a palm, so it is dropped without committing anything.
   */
  discard(): void;
  end(reason: EndReason): void;
  move(event: PointerEvent): void;
}

/** What a tool does with a press it is allowed to handle. */
export type PressResult =
  /** An action now owns the pointer. */
  | { action: PointerAction; type: "action" }
  /** The press was used up without an ongoing action (e.g. a fill). */
  | { type: "consumed" }
  /** Nothing to act on: a finger may pan instead. */
  | { type: "none" };

/**
 * A tool's press handler. Stage 2 registers handlers for Select, Fill and
 * Text through `BoardEngine.registerTool`; Draw is built in.
 */
export type ToolPressHandler = (event: PointerEvent, board: Point) => PressResult;
