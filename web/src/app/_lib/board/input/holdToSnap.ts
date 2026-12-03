// SPDX-License-Identifier: AGPL-3.0-or-later

import { SHAPE_SNAP_HOLD_MS, SHAPE_SNAP_HOLD_TOLERANCE_PX } from "../../shapeSnap";
import type { Point } from "../types";

/**
 * The hold timer of hold-to-snap (spec §7). Feed it the pointer's screen
 * position on every move; it fires once the pointer has rested within 6 px
 * of an anchor for 500 ms. Whether the stroke may still snap is the
 * caller's check when it fires.
 */
export class HoldTimer {
  private anchor: Point | null = null;
  private timer: ReturnType<typeof setTimeout> | null = null;

  constructor(private readonly onHold: () => void) {}

  update(screen: Point) {
    if (
      this.anchor &&
      Math.hypot(screen.x - this.anchor.x, screen.y - this.anchor.y) <= SHAPE_SNAP_HOLD_TOLERANCE_PX
    ) {
      return;
    }
    this.anchor = { ...screen };
    this.restart();
  }

  cancel() {
    if (this.timer) clearTimeout(this.timer);
    this.timer = null;
    this.anchor = null;
  }

  private restart() {
    if (this.timer) clearTimeout(this.timer);
    this.timer = setTimeout(() => {
      this.timer = null;
      this.onHold();
    }, SHAPE_SNAP_HOLD_MS);
  }
}

/** The minimum shape size: 24 screen px, in board units. */
export const snapMinSize = (zoom: number) => 24 / zoom;
