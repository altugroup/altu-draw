// SPDX-License-Identifier: AGPL-3.0-or-later

import { distance, shapeFromDrag } from "../geometry";
import { SHAPE_SNAP_HOLD_TOLERANCE_PX, type SnappedShape } from "../../shapeSnap";
import type { ShapeChoice } from "../tools";
import type { Brush, Point, Stroke, StrokeGeometry } from "../types";

/**
 * One stroke being drawn (spec §6.1–§6.5, §7 "after a snap"). No DOM: the
 * canvas feeds it board-unit samples and reads `stroke` to draw and send.
 *
 * - Freehand keeps every sample at least 0.75 screen px from the last kept
 *   point.
 * - Two-point shapes keep the down point and the latest point; a zero-size
 *   shape has no geometry (a tap with a shape tool stores nothing).
 * - After hold-to-snap, a line or circle keeps following the pen (end point
 *   or rim), and a triangle or rectangle is frozen.
 * - After a hold at the stroke start, the stroke is a line from the first
 *   point that follows the pen; the freehand points are kept, and a line
 *   shorter than 6 screen px at the end is stored as them instead.
 */

export const MIN_SAMPLE_SPACING_PX = 0.75;

export type StrokeStyle = {
  brush: Brush;
  color: string;
  opacity: number;
  /** The stroke's storage grid (spec/board-format.md §4.2). */
  precision?: number;
  width: number;
};

type Mode =
  | { points: Point[]; type: "freehand" }
  | { current: Point; shape: Exclude<ShapeChoice, "freehand">; type: "shape" }
  | {
      /** Hold at stroke start: the freehand points, stored if the line stays short. */
      fallback?: Point[];
      geometry: Extract<StrokeGeometry, { kind: "line" | "circle" }>;
      type: "follow";
    }
  | { geometry: StrokeGeometry; type: "frozen" };

export class StrokeCapture {
  readonly id: string;
  private mode: Mode;
  private readonly start: Point;
  private readonly style: StrokeStyle;
  /** The current stroke object; replaced whenever it changes. */
  private snapshot: Stroke | null = null;

  constructor(id: string, start: Point, shape: ShapeChoice, style: StrokeStyle) {
    this.id = id;
    this.start = { ...start };
    this.style = style;
    this.mode =
      shape === "freehand"
        ? { points: [{ ...start }], type: "freehand" }
        : { current: { ...start }, shape, type: "shape" };
    this.refresh();
  }

  /** The stroke as it stands, or null while a shape has no size yet. */
  get stroke(): Stroke | null {
    return this.snapshot;
  }

  /** Still an unsnapped freehand stroke (hold-to-snap may test it). */
  get isFreehand() {
    return this.mode.type === "freehand";
  }

  get freehandPoints(): Point[] {
    return this.mode.type === "freehand" ? this.mode.points : [];
  }

  /**
   * Feed samples from one pointermove (coalesced, for freehand). `zoom`
   * converts the screen-px spacing rule. Returns whether the stroke changed.
   */
  addSamples(samples: Point[], zoom: number): boolean {
    const mode = this.mode;
    if (samples.length === 0) return false;
    switch (mode.type) {
      case "freehand": {
        const minGap = MIN_SAMPLE_SPACING_PX / zoom;
        let added = false;
        for (const sample of samples) {
          const last = mode.points[mode.points.length - 1];
          if (distance(last, sample) >= minGap) {
            mode.points.push({ x: sample.x, y: sample.y });
            added = true;
          }
        }
        if (added) this.refresh();
        return added;
      }
      case "shape":
        // Shapes use only the latest position, not coalesced samples.
        mode.current = { ...samples[samples.length - 1] };
        this.refresh();
        return true;
      case "follow":
        this.follow(samples[samples.length - 1]);
        return true;
      case "frozen":
        return false;
    }
  }

  /** Replace the freehand stroke with a recognised shape (spec §7). */
  applySnap(snap: SnappedShape, pointer: Point) {
    if (this.mode.type !== "freehand") return;
    if (snap.shape === "line" || snap.shape === "circle") {
      this.mode = { geometry: snap.geometry, type: "follow" };
      this.follow(pointer);
    } else {
      this.mode = { geometry: snap.geometry, type: "frozen" };
      this.refresh();
    }
  }

  /**
   * Hold at stroke start (spec §7): replace the freehand stroke with a line
   * from its first point to `pointer` that keeps following the pen, like a
   * snapped line. The caller checks `isStartHold` first.
   */
  startLine(pointer: Point) {
    if (this.mode.type !== "freehand") return;
    this.mode = {
      fallback: this.mode.points.map((p) => ({ x: p.x, y: p.y })),
      geometry: { from: { ...this.start }, kind: "line", to: { ...this.start } },
      type: "follow",
    };
    this.follow(pointer);
  }

  /**
   * End of the stroke. `up` is the pointerup position (null for a cancel,
   * whose position is unreliable). Returns the finished stroke, or null when
   * there is nothing to store.
   */
  finish(up: Point | null, zoom: number): Stroke | null {
    // The lift point counts (a quick dash often lifts before its last move
    // reaches the page), with the usual spacing rule; frozen shapes ignore it.
    if (up) this.addSamples([up], zoom);
    // A hold at the start that never moved away (a slow dot): store the
    // freehand stroke as it was, not a line under 6 screen px.
    const mode = this.mode;
    if (mode.type === "follow" && mode.fallback && mode.geometry.kind === "line") {
      if (distance(mode.geometry.from, mode.geometry.to) * zoom < SHAPE_SNAP_HOLD_TOLERANCE_PX) {
        return structuredClone({ ...this.style, geometry: { kind: "freehand", points: mode.fallback }, id: this.id });
      }
    }
    const stroke = this.snapshot;
    if (!stroke) return null;
    // A fresh, independent object for the board.
    return structuredClone(stroke);
  }

  private follow(pointer: Point) {
    const mode = this.mode;
    if (mode.type !== "follow") return;
    mode.geometry =
      mode.geometry.kind === "line"
        ? { ...mode.geometry, to: { ...pointer } }
        : {
            ...mode.geometry,
            r: Math.max(1e-6, Math.hypot(pointer.x - mode.geometry.cx, pointer.y - mode.geometry.cy)),
          };
    this.refresh();
  }

  private refresh() {
    const geometry = this.currentGeometry();
    this.snapshot = geometry ? { ...this.style, geometry, id: this.id } : null;
  }

  private currentGeometry(): StrokeGeometry | null {
    const mode = this.mode;
    switch (mode.type) {
      case "freehand":
        // The same array keeps growing; consumers copy what they keep.
        return { kind: "freehand", points: mode.points };
      case "shape":
        return shapeFromDrag(mode.shape, this.start, mode.current);
      case "follow":
      case "frozen":
        return mode.geometry;
    }
  }
}
