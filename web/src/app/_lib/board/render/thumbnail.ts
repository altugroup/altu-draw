// SPDX-License-Identifier: AGPL-3.0-or-later

import { fitRect } from "../camera";
import { contentBounds } from "../content";
import { backgroundOf, isLightColor, shownStroke, type BoardBackground } from "../background";
import type { BoardContent } from "../types";
import { drawGrid } from "./grid";
import { applyCamera, clearLayer, ImageCache, sizeCanvas } from "./scene";
import { drawFill, drawStroke, fillArea, inkPaintOrder } from "./strokes";
import { imagesInLayer } from "../layers";

/** Free space around the content, as a fraction of the thumbnail. */
export const THUMBNAIL_MARGIN = 0.08;
/** Small content is never enlarged past this. */
export const THUMBNAIL_MAX_ZOOM = 4;

/**
 * A small static picture of some board content, fitted to the canvas with a
 * margin (library cards and sticker tiles). Text boxes are shown as their
 * text in the box's colour, without LaTeX. A board (`paper`) is shown on its
 * background — colour and pattern, at the thumbnail's zoom with the board's
 * level-of-detail rules (spec §13); a sticker has none.
 */
export function paintThumbnail(
  canvas: HTMLCanvasElement,
  content: BoardContent & { background?: BoardBackground },
  cssWidth: number,
  cssHeight: number,
  images: ImageCache,
  paper = false
) {
  const dpr = typeof window === "undefined" ? 1 : window.devicePixelRatio || 1;
  const viewport = { dpr, height: cssHeight, width: cssWidth };
  sizeCanvas(canvas, viewport);
  const ctx = canvas.getContext("2d");
  if (!ctx) return;
  clearLayer(ctx, viewport);
  const background = paper ? backgroundOf(content) : null;
  const light = background ? isLightColor(background.color) : false;
  const bounds = contentBounds(content);
  if (background) {
    ctx.fillStyle = background.color;
    ctx.fillRect(0, 0, cssWidth, cssHeight);
  }
  if (!bounds) {
    if (background) drawGrid(ctx, { x: 0, y: 0, zoom: 1 }, cssWidth, cssHeight, background);
    return;
  }

  const camera = fitRect(bounds, cssWidth, cssHeight, THUMBNAIL_MARGIN, THUMBNAIL_MAX_ZOOM);
  const zoom = camera.zoom;
  if (background) drawGrid(ctx, camera, cssWidth, cssHeight, background);
  applyCamera(ctx, camera, dpr);

  const draw = (list: BoardContent["images"]) => {
    for (const item of list) {
      const image = images.get(item.file);
      if (image) ctx.drawImage(image, item.x, item.y, item.width, item.height);
    }
  };
  draw(imagesInLayer(content.images, "behind"));
  content.strokes
    .filter((stroke) => stroke.fill)
    .sort((a, b) => fillArea(b.geometry) - fillArea(a.geometry))
    .forEach((stroke) => drawFill(ctx, shownStroke(stroke, light)));
  const scale = { dpr, zoom };
  for (const stroke of inkPaintOrder(content.strokes)) drawStroke(ctx, shownStroke(stroke, light), scale);
  draw(imagesInLayer(content.images, "front"));

  // next/font registers the face under a generated family name: borrow it.
  const family = getComputedStyle(canvas).fontFamily || "system-ui, sans-serif";
  for (const box of content.texts) {
    if (!box.text.trim()) continue;
    ctx.save();
    ctx.fillStyle = shownStroke(box, light).color;
    ctx.font = `600 ${box.fontSize}px ${family}`;
    ctx.textBaseline = "top";
    const lines = box.text.split("\n");
    lines.forEach((line, index) => {
      ctx.fillText(line, box.x + 10, box.y + 6 + index * box.fontSize * 1.25, box.width - 20);
    });
    ctx.restore();
  }
}
