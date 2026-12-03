// SPDX-License-Identifier: AGPL-3.0-or-later

import { eraserRadiusPx, type BrushChoice } from "../tools";
import type { Point } from "../types";

/**
 * The brush preview circle (spec §6.6), driven imperatively on one element
 * so hovering never re-renders React.
 *
 * It shows at a hovering mouse or Pencil in the Draw tool while no stroke is
 * open, at the cursor during Alt + wheel sizing, and at the view centre
 * while the Size or Opacity slider is dragged. While sizing or a slider drag
 * is in progress, a pointer leaving the canvas does not hide it.
 */

/** "#rrggbb" (or "#rgb") at `alpha`, as an rgba() colour. */
export function withAlpha(hex: string, alpha: number): string {
  let digits = hex.replace("#", "");
  if (digits.length === 3) digits = [...digits].map((d) => d + d).join("");
  const value = Number.parseInt(digits, 16);
  if (digits.length !== 6 || Number.isNaN(value)) return hex;
  return `rgba(${(value >> 16) & 255}, ${(value >> 8) & 255}, ${value & 255}, ${alpha})`;
}

export type PreviewLook = {
  brush: BrushChoice;
  color: string;
  opacity: number;
  size: number;
  zoom: number;
};

export class BrushPreview {
  private element: HTMLElement | null = null;
  private hoverAt: Point | null = null;
  /** Alt + wheel sizing is in progress. */
  private sizing = false;
  /** A Size/Opacity slider is being dragged: show at `center`. */
  private pinned = false;
  private center: Point = { x: 0, y: 0 };

  constructor(private readonly look: () => PreviewLook) {}

  attach(element: HTMLElement | null) {
    this.element = element;
    this.update();
  }

  /** A hovering pointer is at `screen` (CSS px in the surface). */
  hover(screen: Point) {
    this.hoverAt = screen;
    this.update();
  }

  /** The pointer left or started drawing; sizing modes keep it. */
  hide(force = false) {
    if (force) {
      this.sizing = false;
      this.pinned = false;
    }
    if (!force && (this.sizing || this.pinned)) return;
    this.hoverAt = null;
    this.update();
  }

  /** Alt + wheel sizing at `screen`. */
  startSizing(screen: Point) {
    this.sizing = true;
    this.hoverAt = screen;
    this.update();
  }

  stopSizing() {
    if (!this.sizing) return;
    this.sizing = false;
    this.update();
  }

  get isAdjusting() {
    return this.sizing || this.pinned;
  }

  /** Slider drag started or ended; `center` is the view centre. */
  setPinned(pinned: boolean, center: Point) {
    this.pinned = pinned;
    this.center = center;
    this.update();
  }

  /** Re-apply the look (size, colour, zoom changed). */
  update() {
    const element = this.element;
    if (!element) return;
    const at = this.pinned ? this.center : this.hoverAt;
    if (!at) {
      element.style.display = "none";
      return;
    }
    const look = this.look();
    let diameter: number;
    if (look.brush === "eraser") {
      diameter = 2 * eraserRadiusPx(look.size, look.zoom);
      element.style.background = "rgba(228, 87, 46, 0.12)";
      element.style.borderColor = "rgba(228, 87, 46, 0.7)";
    } else {
      diameter = Math.max(1, look.size * look.zoom);
      element.style.background = withAlpha(look.color, look.opacity);
      element.style.borderColor = "rgba(23, 32, 38, 0.16)";
    }
    element.style.display = "block";
    element.style.width = `${diameter}px`;
    element.style.height = `${diameter}px`;
    element.style.transform = `translate(${at.x - diameter / 2}px, ${at.y - diameter / 2}px)`;
  }
}
