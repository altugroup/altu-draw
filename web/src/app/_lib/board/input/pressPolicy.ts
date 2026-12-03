// SPDX-License-Identifier: AGPL-3.0-or-later

import type { PointerKind } from "./pointers";

/**
 * What a pointerdown on the canvas may do (spec §4.1), as a pure decision.
 *
 * The checks run in the spec's order. The Pencil-detection check (step 1)
 * is a side effect the caller performs for every pen press before asking.
 */

export type PressFacts = {
  /** An image is active (selected for move/resize). */
  imageActive: boolean;
  kind: PointerKind;
  modifier: boolean;
  /** The open canvas action, if any. */
  open: { kind: PointerKind; pointerId: number } | null;
  /** Another tracked finger is already down (this one would be a 2nd). */
  otherFingerDown: boolean;
  pencilOnly: boolean;
  pointerId: number;
  /** The previous action asked for the next press to be consumed (§8.4). */
  pressConsumed: boolean;
};

export type PressDecision =
  /** Do nothing on the canvas; the gesture layer may pan or pinch. */
  | { type: "pass" }
  /** Ignore the pointer completely (another pointer owns the canvas). */
  | { type: "ignore" }
  /** Only call preventDefault (a consumed press, §8.4). */
  | { discardOpen: boolean; type: "consume" }
  /** Only deactivate the active image; draw nothing. */
  | { discardOpen: boolean; type: "deactivate-image" }
  /** Run the tool. */
  | { discardOpen: boolean; type: "tool" };

// In the last three, `discardOpen` means: first drop the open finger action
// without committing it (the palm that landed just before the Pencil).

export function decidePress(facts: PressFacts): PressDecision {
  // 2. Modifier held: the press pans instead.
  if (facts.modifier) return { type: "pass" };
  // 3. Pencil-only: a finger navigates.
  if (facts.pencilOnly && facts.kind === "touch") return { type: "pass" };
  // 4. The second finger of a pinch.
  if (facts.kind === "touch" && facts.otherFingerDown) return { type: "pass" };

  // 5. Something is already open under a different pointer.
  let discardOpen = false;
  if (facts.open && facts.open.pointerId !== facts.pointerId) {
    if (facts.kind === "pen" && facts.open.kind === "touch") {
      // The finger stroke was the palm landing just before the Pencil.
      discardOpen = true;
    } else {
      return { type: "ignore" };
    }
  }

  // §8.4: the press after a double-tap action only calls preventDefault.
  if (facts.pressConsumed) return { discardOpen, type: "consume" };
  // 6. An active image: this press only deactivates it.
  if (facts.imageActive) return { discardOpen, type: "deactivate-image" };
  // 7. Dispatch by tool.
  return { discardOpen, type: "tool" };
}
