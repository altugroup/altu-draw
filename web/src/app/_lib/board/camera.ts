// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Point } from "./types";

/**
 * Camera maths (spec §2). Pure functions on an immutable camera value.
 *
 * screen = board × zoom + offset, measured from the board's top-left corner.
 */

export type Camera = { x: number; y: number; zoom: number };

export const MIN_ZOOM = 0.001;
export const MAX_ZOOM = 1024;

export const INITIAL_CAMERA: Camera = { x: 0, y: 0, zoom: 1 };

/** Clamp to the zoom limits; a non-finite zoom becomes 1. */
export function clampZoom(zoom: number): number {
  if (!Number.isFinite(zoom)) return 1;
  return Math.min(MAX_ZOOM, Math.max(MIN_ZOOM, zoom));
}

export const toBoard = (camera: Camera, screen: Point): Point => ({
  x: (screen.x - camera.x) / camera.zoom,
  y: (screen.y - camera.y) / camera.zoom,
});

export const toScreen = (camera: Camera, board: Point): Point => ({
  x: board.x * camera.zoom + camera.x,
  y: board.y * camera.zoom + camera.y,
});

/**
 * Zoom to `zoom` keeping the board point under the screen `anchor` fixed.
 * The zoom is clamped first, so at a limit the board does not slide.
 */
export function zoomAround(camera: Camera, anchor: Point, zoom: number): Camera {
  const next = clampZoom(zoom);
  const fixed = toBoard(camera, anchor);
  return { x: anchor.x - fixed.x * next, y: anchor.y - fixed.y * next, zoom: next };
}

/** Place the board point `board` under the screen point `screen` at `zoom`. */
export function pinToScreen(board: Point, screen: Point, zoom: number): Camera {
  return { x: screen.x - board.x * zoom, y: screen.y - board.y * zoom, zoom };
}

export const panBy = (camera: Camera, dx: number, dy: number): Camera => ({
  ...camera,
  x: camera.x + dx,
  y: camera.y + dy,
});

/** Keep the view centred when the view resizes by (dw, dh). */
export const afterResize = (camera: Camera, dw: number, dh: number): Camera =>
  panBy(camera, dw / 2, dh / 2);

/**
 * The camera that fits `rect` (board units) centred in a view of
 * `width` × `height` px, leaving `margin` (a fraction of the view) free on
 * every side and never zooming in past `maxZoom`. A rect thinner than one
 * unit is treated as one unit wide/tall.
 */
export function fitRect(
  rect: { maxX: number; maxY: number; minX: number; minY: number },
  width: number,
  height: number,
  margin: number,
  maxZoom: number
): Camera {
  const contentW = Math.max(1, rect.maxX - rect.minX);
  const contentH = Math.max(1, rect.maxY - rect.minY);
  const zoom = Math.min(
    (width * (1 - 2 * margin)) / contentW,
    (height * (1 - 2 * margin)) / contentH,
    maxZoom
  );
  return {
    x: width / 2 - ((rect.minX + rect.maxX) / 2) * zoom,
    y: height / 2 - ((rect.minY + rect.maxY) / 2) * zoom,
    zoom,
  };
}

// ── Wheel (spec §2.4) ──────────────────────────────────────────────────

/** ⌘/Ctrl + wheel zoom factor; scrolling down (positive deltaY) zooms out. */
export const wheelZoomFactor = (deltaY: number) => Math.exp(-0.002 * deltaY);

const LINE_PX = 16;

/** Wheel deltas in CSS px, whatever the event's deltaMode. */
export function wheelDeltaPx(
  event: { deltaMode: number; deltaX: number; deltaY: number },
  pageSize: { height: number; width: number }
): { dx: number; dy: number } {
  if (event.deltaMode === 1) {
    return { dx: event.deltaX * LINE_PX, dy: event.deltaY * LINE_PX };
  }
  if (event.deltaMode === 2) {
    return { dx: event.deltaX * pageSize.width * 0.9, dy: event.deltaY * pageSize.height * 0.9 };
  }
  return { dx: event.deltaX, dy: event.deltaY };
}

// ── Zoom slider and label (spec §2.5) ──────────────────────────────────

export const ZOOM_SLIDER = {
  max: Math.log(MAX_ZOOM),
  min: Math.log(MIN_ZOOM),
  step: 0.01,
};

export const zoomToSlider = (zoom: number) => Math.log(zoom);
export const sliderToZoom = (value: number) => clampZoom(Math.exp(value));

export function formatZoom(zoom: number): string {
  const percent = zoom * 100;
  if (percent >= 10) return `${Math.round(percent)}%`;
  if (percent >= 1) return `${percent.toFixed(1)}%`;
  return `${percent.toFixed(2)}%`;
}
