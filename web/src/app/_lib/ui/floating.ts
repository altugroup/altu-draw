// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Placement of a dropdown or popover below its trigger (spec §14.8), as a
 * pure function, plus a reader for the safe-area insets.
 */

export type Insets = { bottom: number; left: number; right: number; top: number };

export type Placement = {
  left?: number;
  maxHeight: number;
  /** The widest the panel may be (panels keep their own, narrower caps). */
  maxWidth: number;
  right?: number;
  top: number;
};

const GAP = 6;
const EDGE = 8;

/**
 * - The top edge sits 6 px below the trigger.
 * - A trigger whose centre is in the right half of the window lines up the
 *   right edges; otherwise the left edges line up.
 * - The aligned edge stays at least 8 px (plus the safe-area inset) inside
 *   the window.
 * - The height is capped at the viewport − 16 px − the top and bottom
 *   insets, and also by the room left below the trigger, so the panel never
 *   runs off the bottom; the content scrolls beyond that.
 * - Once the panel's width is known, the aligned edge also moves inwards
 *   if the far edge would leave the window, so the whole panel stays inside
 *   (spec §18.10); the width is capped the same way.
 */
export function placeBelow(
  trigger: { bottom: number; left: number; right: number },
  viewport: { height: number; width: number },
  insets: Insets,
  panelWidth = 0
): Placement {
  const top = trigger.bottom + GAP;
  const maxHeight = Math.max(
    80,
    Math.min(
      viewport.height - 16 - insets.top - insets.bottom,
      viewport.height - top - EDGE - insets.bottom
    )
  );
  const minLeft = EDGE + insets.left;
  const minRight = EDGE + insets.right;
  const maxWidth = Math.max(0, viewport.width - minLeft - minRight);
  const width = Math.min(panelWidth, maxWidth);
  const centre = (trigger.left + trigger.right) / 2;
  if (centre > viewport.width / 2) {
    const right = Math.max(minRight, viewport.width - trigger.right);
    return { maxHeight, maxWidth, right: Math.min(right, viewport.width - minLeft - width), top };
  }
  const left = Math.max(minLeft, trigger.left);
  return { left: Math.min(left, viewport.width - minRight - width), maxHeight, maxWidth, top };
}

let probe: HTMLDivElement | null = null;

/** The current safe-area insets, in CSS px (0 where unsupported). */
export function readSafeInsets(): Insets {
  if (typeof document === "undefined") return { bottom: 0, left: 0, right: 0, top: 0 };
  if (!probe || !probe.isConnected) {
    probe = document.createElement("div");
    probe.setAttribute("aria-hidden", "true");
    probe.style.cssText =
      "position:fixed;visibility:hidden;pointer-events:none;inset:0 auto auto 0;" +
      "padding:env(safe-area-inset-top,0px) env(safe-area-inset-right,0px) " +
      "env(safe-area-inset-bottom,0px) env(safe-area-inset-left,0px);";
    document.body.appendChild(probe);
  }
  const style = getComputedStyle(probe);
  return {
    bottom: parseFloat(style.paddingBottom) || 0,
    left: parseFloat(style.paddingLeft) || 0,
    right: parseFloat(style.paddingRight) || 0,
    top: parseFloat(style.paddingTop) || 0,
  };
}
