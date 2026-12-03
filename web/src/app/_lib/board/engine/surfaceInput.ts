// SPDX-License-Identifier: AGPL-3.0-or-later

import { toBoard, wheelDeltaPx, wheelZoomFactor } from "../camera";
import type { GestureTracker } from "../input/gestures";
import {
  capturePointer,
  hasModifier,
  leaveIsMeaningful,
  localPoint,
  pointerKind,
} from "../input/pointers";
import { installWebkitGuards } from "../input/webkitGuards";
import { sizeAfterWheel } from "../tools";
import type { BoardEngine } from "./BoardEngine";

/**
 * Input on the board surface (the element that holds the canvases):
 * pan and pinch (via `GestureTracker`), the wheel (spec §2.4), WebKit
 * gesture suppression (§3.2), the last pointer position (§15) and resizing
 * (§2.1). Its pointer listeners run after the canvas's, in the bubble phase.
 */
export function attachSurfaceInput(
  surface: HTMLElement,
  engine: BoardEngine,
  gestures: GestureTracker
): () => void {
  const track = (event: PointerEvent) => {
    engine.lastPointer = toBoard(engine.camera, localPoint(surface, event));
  };

  const onDown = (event: PointerEvent) => {
    track(event);
    // Controls floating on the board (notice cards…) are not the board.
    if (event.target instanceof Element && event.target.closest("[data-board-ui]")) return;
    const kind = pointerKind(event);
    // On a read-only board a plain mouse or pen drag pans: there is nothing else it could do.
    const startedPan = gestures.down(event.pointerId, kind, localPoint(surface, event), hasModifier(event) || engine.readOnly);
    if (startedPan) {
      // The surface owns this drag. A mouse needs explicit capture; a touch
      // or touchscreen pen stays with the element it landed on (§3.3).
      capturePointer(surface, event);
      if (kind !== "touch") event.preventDefault();
    }
  };
  const onMove = (event: PointerEvent) => {
    track(event);
    gestures.move(event.pointerId, localPoint(surface, event));
  };
  const onEnd = (event: PointerEvent) => gestures.up(event.pointerId);
  const onLeave = (event: PointerEvent) => {
    // A mouse leaving the board ends its pan; touch and touchscreen-pen
    // leaves are WebKit noise mid-gesture (§3.4).
    if (leaveIsMeaningful(event)) gestures.endPan(event.pointerId);
  };

  const onWheel = (event: WheelEvent) => {
    // Native and non-passive: the page itself never scrolls or zooms.
    event.preventDefault();
    const at = localPoint(surface, event);
    const { dx, dy } = wheelDeltaPx(event, engine.viewport ?? { height: 800, width: 1200 });
    if (event.ctrlKey || event.metaKey) {
      // Includes trackpad pinch, reported as Ctrl + wheel.
      engine.zoomAt(at, engine.camera.zoom * wheelZoomFactor(dy));
    } else if (event.altKey) {
      engine.setSize(sizeAfterWheel(engine.state.size, event.deltaY, event.shiftKey));
      engine.preview.startSizing(at);
    } else {
      const camera = engine.camera;
      engine.setCamera({ ...camera, x: camera.x - dx, y: camera.y - dy });
    }
  };
  const onKeyUp = (event: KeyboardEvent) => {
    if (event.key === "Alt") engine.preview.stopSizing();
  };
  const onBlur = () => engine.preview.stopSizing();

  const measure = () => {
    const rect = surface.getBoundingClientRect();
    engine.resize(rect.width, rect.height, window.devicePixelRatio || 1);
  };
  const observer = new ResizeObserver(measure);
  observer.observe(surface);
  measure();

  const removeGuards = installWebkitGuards(surface);
  surface.addEventListener("pointerdown", onDown);
  surface.addEventListener("pointermove", onMove);
  surface.addEventListener("pointerup", onEnd);
  surface.addEventListener("pointercancel", onEnd);
  surface.addEventListener("pointerleave", onLeave);
  surface.addEventListener("wheel", onWheel, { passive: false });
  window.addEventListener("keyup", onKeyUp);
  window.addEventListener("blur", onBlur);
  // devicePixelRatio changes (browser zoom, moving between screens).
  window.addEventListener("resize", measure);

  return () => {
    observer.disconnect();
    removeGuards();
    surface.removeEventListener("pointerdown", onDown);
    surface.removeEventListener("pointermove", onMove);
    surface.removeEventListener("pointerup", onEnd);
    surface.removeEventListener("pointercancel", onEnd);
    surface.removeEventListener("pointerleave", onLeave);
    surface.removeEventListener("wheel", onWheel);
    window.removeEventListener("keyup", onKeyUp);
    window.removeEventListener("blur", onBlur);
    window.removeEventListener("resize", measure);
  };
}
