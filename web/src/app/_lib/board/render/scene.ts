// SPDX-License-Identifier: AGPL-3.0-or-later

import { toBoard, type Camera } from "../camera";
import { rectsOverlap, strokeInkBounds, type Rect } from "../geometry";
import { imagesInLayer } from "../layers";
import { fileStore } from "../files";
import type { Board, BoardImage, FileRef, Stroke } from "../types";
import { backgroundOf, isLightColor, shownStroke } from "../background";
import { drawGrid } from "./grid";
import { drawFill, drawStroke, fillArea, inkPaintOrder } from "./strokes";

/**
 * Painting whole layers (spec §1 layer list, §13). Pure functions of the
 * data they are given: the caller owns the canvases and decides when to
 * repaint.
 */

export type Viewport = { dpr: number; height: number; width: number };

/** Size a canvas's backing store to CSS size × devicePixelRatio. */
export function sizeCanvas(canvas: HTMLCanvasElement, viewport: Viewport) {
  const width = Math.max(1, Math.round(viewport.width * viewport.dpr));
  const height = Math.max(1, Math.round(viewport.height * viewport.dpr));
  if (canvas.width !== width) canvas.width = width;
  if (canvas.height !== height) canvas.height = height;
}

/** Clear the canvas and leave the context in CSS-pixel space. */
export function clearLayer(ctx: CanvasRenderingContext2D, viewport: Viewport) {
  ctx.setTransform(1, 0, 0, 1, 0, 0);
  ctx.clearRect(0, 0, ctx.canvas.width, ctx.canvas.height);
  ctx.setTransform(viewport.dpr, 0, 0, viewport.dpr, 0, 0);
}

/** Map board units to device pixels. */
export function applyCamera(ctx: CanvasRenderingContext2D, camera: Camera, dpr: number) {
  ctx.setTransform(
    camera.zoom * dpr,
    0,
    0,
    camera.zoom * dpr,
    camera.x * dpr,
    camera.y * dpr
  );
}

/** The board-unit rectangle on screen. */
export function visibleRect(camera: Camera, viewport: Viewport): Rect {
  const topLeft = toBoard(camera, { x: 0, y: 0 });
  const bottomRight = toBoard(camera, { x: viewport.width, y: viewport.height });
  return { maxX: bottomRight.x, maxY: bottomRight.y, minX: topLeft.x, minY: topLeft.y };
}

// ── Images ─────────────────────────────────────────────────────────────

/** How soon a file that could not be fetched is asked for again. */
const MISSING_RETRY_MS = 5000;

/**
 * Decoded images by file hash. The bytes come from the file store (device
 * cache, then the server); `onLoad` is called when one finishes loading.
 */
export class ImageCache {
  private readonly images = new Map<string, HTMLImageElement>();

  constructor(private readonly onLoad: () => void) {}

  get(file: FileRef): HTMLImageElement | null {
    let image = this.images.get(file.hash);
    if (!image) {
      const created = new Image();
      image = created;
      created.decoding = "async";
      created.onload = () => this.onLoad();
      this.images.set(file.hash, created);
      const retryLater = () =>
        setTimeout(() => {
          if (this.images.get(file.hash) === created) this.images.delete(file.hash);
        }, MISSING_RETRY_MS);
      fileStore()
        .url(file)
        .then(
          (url) => {
            if (url) created.src = url;
            else retryLater();
          },
          () => retryLater()
        );
    }
    return image.complete && image.naturalWidth > 0 ? image : null;
  }
}

function drawImages(
  ctx: CanvasRenderingContext2D,
  images: BoardImage[],
  cache: ImageCache,
  view: Rect
) {
  for (const item of images) {
    const rect = { maxX: item.x + item.width, maxY: item.y + item.height, minX: item.x, minY: item.y };
    if (!rectsOverlap(rect, view)) continue;
    const image = cache.get(item.file);
    if (image) ctx.drawImage(image, item.x, item.y, item.width, item.height);
  }
}

// ── Layers ─────────────────────────────────────────────────────────────

export type BoardLayerInput = {
  board: Board;
  camera: Camera;
  grid: boolean;
  images: ImageCache;
  viewport: Viewport;
};

/**
 * The board canvas: background, grid, behind-ink images (back first), fills
 * (largest first), highlighter strokes, then pen strokes; each kind of ink in
 * creation order. Off-screen strokes are skipped.
 */
export function paintBoardLayer(ctx: CanvasRenderingContext2D, input: BoardLayerInput) {
  const { board, camera, viewport } = input;
  const background = backgroundOf(board);
  const light = isLightColor(background.color);
  clearLayer(ctx, viewport);
  ctx.fillStyle = background.color;
  ctx.fillRect(0, 0, viewport.width, viewport.height);
  if (input.grid) drawGrid(ctx, camera, viewport.width, viewport.height, background);

  const view = visibleRect(camera, viewport);
  applyCamera(ctx, camera, viewport.dpr);
  drawImages(ctx, imagesInLayer(board.images, "behind"), input.images, view);

  const visible = board.strokes.filter((stroke) => rectsOverlap(strokeInkBounds(stroke), view));
  const filled = visible.filter((stroke) => stroke.fill);
  if (filled.length > 0) {
    filled
      .map((stroke) => ({ area: fillArea(stroke.geometry), stroke }))
      .sort((a, b) => b.area - a.area)
      .forEach(({ stroke }) => drawFill(ctx, shownStroke(stroke, light)));
  }
  const scale = { dpr: viewport.dpr, zoom: camera.zoom };
  for (const stroke of inkPaintOrder(visible)) drawStroke(ctx, shownStroke(stroke, light), scale);
}

/**
 * An overlay of in-progress strokes (the one being drawn), above all ink:
 * a highlighter stroke shows on top while it is drawn and settles beneath
 * the pen ink when it is committed to the board layer.
 */
export function paintStrokeOverlay(
  ctx: CanvasRenderingContext2D,
  strokes: Stroke[],
  camera: Camera,
  viewport: Viewport,
  light = false
) {
  clearLayer(ctx, viewport);
  if (strokes.length === 0) return;
  applyCamera(ctx, camera, viewport.dpr);
  const scale = { dpr: viewport.dpr, zoom: camera.zoom };
  for (const stroke of strokes) drawStroke(ctx, shownStroke(stroke, light), scale);
}

/** Images in front of the ink. */
export function paintFrontImages(
  ctx: CanvasRenderingContext2D,
  board: Board,
  cache: ImageCache,
  camera: Camera,
  viewport: Viewport
) {
  clearLayer(ctx, viewport);
  const front = imagesInLayer(board.images, "front");
  if (front.length === 0) return;
  applyCamera(ctx, camera, viewport.dpr);
  drawImages(ctx, front, cache, visibleRect(camera, viewport));
}
