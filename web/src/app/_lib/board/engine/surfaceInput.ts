// SPDX-License-Identifier: AGPL-3.0-or-later

import { toBoard, wheelDeltaPx, wheelZoomFactor, type Camera } from "../camera";
import type { GestureTracker } from "../input/gestures";
import { PanMomentum } from "../input/momentum";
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
 * (§2.1), and a finger pan's momentum after it lifts (§2.2.1). Its pointer
 * listeners run after the canvas's, in the bubble phase.
 */
export function attachSurfaceInput(
  surface: HTMLElement,
  engine: BoardEngine,
  gestures: GestureTracker
): () => void {
  const track = (event: PointerEvent) => {
    engine.lastPointer = toBoard(engine.camera, localPoint(surface, event));
  };

  // ── Momentum (§2.2.1): a finger pan that lifts while moving glides on ──
  const momentum = new PanMomentum();
  let frame: number | null = null;
  /** The camera the glide last set: anything else moving it ends the glide. */
  let glided: Camera | null = null;
  // Event and frame times share one base (the page's time origin).
  const timeOf = (event: { timeStamp?: number }) =>
    typeof event.timeStamp === "number" && event.timeStamp > 0 ? event.timeStamp : performance.now();
  const reduceMotion = () =>
    typeof window.matchMedia === "function" && window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const stopGlide = () => {
    momentum.stop();
    glided = null;
    if (frame !== null) cancelAnimationFrame(frame);
    frame = null;
  };
  const glide = (now: number) => {
    frame = null;
    const camera = engine.camera;
    if (glided && (camera.x !== glided.x || camera.y !== glided.y || camera.zoom !== glided.zoom)) {
      stopGlide();
      return;
    }
    const step = momentum.frame(now);
    if (step) engine.setCamera({ ...camera, x: camera.x + step.x, y: camera.y + step.y });
    glided = engine.camera;
    if (momentum.gliding) frame = requestAnimationFrame(glide);
    else glided = null;
  };

  const onDown = (event: PointerEvent) => {
    track(event);
    // Any press on the board stops a glide at once and starts a new pan's samples.
    stopGlide();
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
    const at = localPoint(surface, event);
    gestures.move(event.pointerId, at);
    if (gestures.isPanning(event.pointerId) && pointerKind(event) === "touch") momentum.track(timeOf(event), at);
  };
  const onUp = (event: PointerEvent) => {
    const fingerPan = gestures.isPanning(event.pointerId) && pointerKind(event) === "touch";
    gestures.up(event.pointerId);
    // Only the last finger off the glass lets the board glide.
    if (
      fingerPan &&
      gestures.fingerCount === 0 &&
      typeof requestAnimationFrame === "function" &&
      !reduceMotion() &&
      momentum.release(timeOf(event))
    ) {
      glided = engine.camera;
      frame = requestAnimationFrame(glide);
    } else {
      momentum.clear();
    }
  };
  const onCancel = (event: PointerEvent) => {
    gestures.up(event.pointerId);
    momentum.clear();
  };
  const onLeave = (event: PointerEvent) => {
    // A mouse leaving the board ends its pan; touch and touchscreen-pen
    // leaves are WebKit noise mid-gesture (§3.4).
    if (leaveIsMeaningful(event)) gestures.endPan(event.pointerId);
  };

  const onWheel = (event: WheelEvent) => {
    // Native and non-passive: the page itself never scrolls or zooms.
    event.preventDefault();
    stopGlide();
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
  const onBlur = () => {
    engine.preview.stopSizing();
    stopGlide();
  };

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
  surface.addEventListener("pointerup", onUp);
  surface.addEventListener("pointercancel", onCancel);
  surface.addEventListener("pointerleave", onLeave);
  surface.addEventListener("wheel", onWheel, { passive: false });
  window.addEventListener("keyup", onKeyUp);
  window.addEventListener("blur", onBlur);
  // devicePixelRatio changes (browser zoom, moving between screens).
  window.addEventListener("resize", measure);

  return () => {
    stopGlide();
    observer.disconnect();
    removeGuards();
    surface.removeEventListener("pointerdown", onDown);
    surface.removeEventListener("pointermove", onMove);
    surface.removeEventListener("pointerup", onUp);
    surface.removeEventListener("pointercancel", onCancel);
    surface.removeEventListener("pointerleave", onLeave);
    surface.removeEventListener("wheel", onWheel);
    window.removeEventListener("keyup", onKeyUp);
    window.removeEventListener("blur", onBlur);
    window.removeEventListener("resize", measure);
  };
}
