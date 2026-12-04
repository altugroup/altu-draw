// SPDX-License-Identifier: AGPL-3.0-or-later

import { clampZoom, pinToScreen, toBoard, type Camera } from "../camera";
import type { Point } from "../types";
import { easeInPan } from "./momentum";
import type { PointerKind } from "./pointers";

/**
 * Pan and pinch (spec §2.2, §2.3) with the finger rules of §4.3 and §4.4.
 *
 * A DOM-free state machine: the surface feeds it pointer downs, moves and
 * ups in surface-local CSS px, and it reads and writes the camera through
 * its host. It runs *after* the canvas has seen the same pointerdown, so a
 * stroke the canvas just opened is already visible through the host.
 *
 * Rules:
 * - A finger pans when the canvas did not claim it (it isn't drawing,
 *   selecting, filling…). A mouse or pen pans only when a modifier was held
 *   at press time.
 * - Pans are absolute: camera offset = offset at start + total movement.
 *   A finger's pan eases in over its first few px (`easeInPan`, §2.2.1).
 * - A second finger drops any pan, aborts a finger action on the canvas and
 *   starts a pinch from the two true finger positions. Each pinch frame is
 *   computed from the start values, never accumulated.
 * - Lifting a finger of a pinch leaves a pan with the remaining finger, or
 *   (with three down) restarts the pinch with the two that remain.
 * - A finger that lands while a pen/mouse action is open is a palm: it is
 *   ignored until it lifts. Fingers already down when a pen opens a stroke
 *   are retired the same way: they stop panning and never resume.
 */

export type GestureHost = {
  /** Abort a canvas action owned by a finger (a second finger landed). */
  abortFingerAction(): void;
  getCamera(): Camera;
  /** Whether the canvas has an open action owned by a pen or mouse. */
  hasNonFingerAction(): boolean;
  /** Whether the canvas has taken this pointer for a tool action. */
  isClaimed(pointerId: number): boolean;
  setCamera(camera: Camera): void;
};

/** `soft`: a finger's pan, which eases in (§2.2.1). */
type Pan = { id: number; soft: boolean; startCamera: Camera; startPointer: Point };

type Pinch = {
  boardPoint: Point;
  ids: [number, number];
  startDistance: number;
  startZoom: number;
};

const midpoint = (a: Point, b: Point): Point => ({ x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 });

export class GestureTracker {
  /** Fingers that count: down, not a palm, not retired. */
  private readonly fingers = new Map<number, Point>();
  /** Palms and retired fingers, ignored until they lift. */
  private readonly ignored = new Set<number>();
  private pan: Pan | null = null;
  private pinch: Pinch | null = null;

  constructor(private readonly host: GestureHost) {}

  /** Fingers currently tracked (palms excluded). */
  get fingerCount() {
    return this.fingers.size;
  }

  isTrackedFinger(id: number) {
    return this.fingers.has(id);
  }

  get isPinching() {
    return this.pinch !== null;
  }

  /** Whether this pointer is moving the camera. */
  isPanning(id: number) {
    return this.pan?.id === id;
  }

  /**
   * A pointer went down on the board. Returns true when it started a pan
   * owned by the surface (the caller captures a mouse pointer for it).
   */
  down(id: number, kind: PointerKind, position: Point, modifier: boolean): boolean {
    if (kind !== "touch") {
      if (!modifier) return false;
      this.pan = { id, soft: false, startCamera: this.host.getCamera(), startPointer: position };
      return true;
    }

    if (this.host.hasNonFingerAction()) {
      this.ignored.add(id); // A palm under the pen.
      return false;
    }
    this.fingers.set(id, position);

    if (this.fingers.size === 1) {
      if (!this.host.isClaimed(id)) {
        this.pan = { id, soft: true, startCamera: this.host.getCamera(), startPointer: position };
        return true;
      }
      return false;
    }

    if (this.fingers.size === 2) {
      this.pan = null;
      this.host.abortFingerAction();
      this.startPinch();
    }
    // A third finger joins nothing; the pinch keeps its two.
    return false;
  }

  move(id: number, position: Point) {
    if (this.ignored.has(id)) return;
    if (this.fingers.has(id)) this.fingers.set(id, position);

    if (this.pinch) {
      if (this.pinch.ids.includes(id)) this.applyPinch();
      return;
    }
    if (this.pan?.id === id) {
      const { soft, startCamera, startPointer } = this.pan;
      const dx = position.x - startPointer.x;
      const dy = position.y - startPointer.y;
      const moved = soft ? easeInPan(dx, dy) : { x: dx, y: dy };
      this.host.setCamera({ x: startCamera.x + moved.x, y: startCamera.y + moved.y, zoom: startCamera.zoom });
    }
  }

  /** The pointer lifted or was cancelled. */
  up(id: number) {
    if (this.ignored.delete(id)) return;
    if (this.pan?.id === id) this.pan = null;
    if (!this.fingers.delete(id)) return;

    if (this.pinch) {
      if (!this.pinch.ids.includes(id)) return;
      if (this.fingers.size >= 2) {
        this.startPinch();
      } else {
        this.pinch = null;
        const [rest] = this.fingers;
        if (rest && !this.host.isClaimed(rest[0])) {
          // Continue as a one-finger pan from where everything is now.
          this.pan = { id: rest[0], soft: true, startCamera: this.host.getCamera(), startPointer: rest[1] };
        }
      }
    }
  }

  /** A mouse left the board: its pan ends (spec §2.2). */
  endPan(id: number) {
    if (this.pan?.id === id) this.pan = null;
  }

  /**
   * A pen (or mouse) opened a stroke: every finger already down stops moving
   * the camera and never resumes; a new touch is needed (spec §4.3).
   */
  retireFingers() {
    for (const id of this.fingers.keys()) this.ignored.add(id);
    this.fingers.clear();
    this.pan = null;
    this.pinch = null;
  }

  /** Forget everything (e.g. the window lost focus). */
  reset() {
    this.fingers.clear();
    this.ignored.clear();
    this.pan = null;
    this.pinch = null;
  }

  private startPinch() {
    const [a, b] = [...this.fingers.entries()];
    const mid = midpoint(a[1], b[1]);
    const camera = this.host.getCamera();
    this.pinch = {
      boardPoint: toBoard(camera, mid),
      ids: [a[0], b[0]],
      startDistance: Math.max(1, Math.hypot(b[1].x - a[1].x, b[1].y - a[1].y)),
      startZoom: camera.zoom,
    };
  }

  private applyPinch() {
    const pinch = this.pinch!;
    const a = this.fingers.get(pinch.ids[0]);
    const b = this.fingers.get(pinch.ids[1]);
    if (!a || !b) return;
    const distance = Math.max(1, Math.hypot(b.x - a.x, b.y - a.y));
    const zoom = clampZoom((pinch.startZoom * distance) / pinch.startDistance);
    this.host.setCamera(pinToScreen(pinch.boardPoint, midpoint(a, b), zoom));
  }
}
