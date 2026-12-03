// SPDX-License-Identifier: AGPL-3.0-or-later

import { fitRect } from "../camera";
import { contentBounds } from "../content";
import type { BoardContent } from "../types";
import { applyCamera, clearLayer, ImageCache, sizeCanvas } from "./scene";
import { drawFill, drawStroke, fillArea } from "./strokes";
import { imagesInLayer } from "../layers";

/** Free space around the content, as a fraction of the thumbnail. */
export const THUMBNAIL_MARGIN = 0.08;
/** Small content is never enlarged past this. */
export const THUMBNAIL_MAX_ZOOM = 4;

/**
 * A small static picture of some board content, fitted to the canvas with a
 * margin (library cards and sticker tiles). Text boxes are shown as their
 * text in the box's colour, without LaTeX.
 */
export function paintThumbnail(
  canvas: HTMLCanvasElement,
  content: BoardContent,
  cssWidth: number,
  cssHeight: number,
  images: ImageCache
) {
  const dpr = typeof window === "undefined" ? 1 : window.devicePixelRatio || 1;
  const viewport = { dpr, height: cssHeight, width: cssWidth };
  sizeCanvas(canvas, viewport);
  const ctx = canvas.getContext("2d");
  if (!ctx) return;
  clearLayer(ctx, viewport);
  const bounds = contentBounds(content);
  if (!bounds) return;

  const camera = fitRect(bounds, cssWidth, cssHeight, THUMBNAIL_MARGIN, THUMBNAIL_MAX_ZOOM);
  const zoom = camera.zoom;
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
    .forEach((stroke) => drawFill(ctx, stroke));
  const scale = { dpr, zoom };
  for (const stroke of content.strokes) drawStroke(ctx, stroke, scale);
  draw(imagesInLayer(content.images, "front"));

  // next/font registers the face under a generated family name: borrow it.
  const family = getComputedStyle(canvas).fontFamily || "system-ui, sans-serif";
  for (const box of content.texts) {
    if (!box.text.trim()) continue;
    ctx.save();
    ctx.fillStyle = box.color;
    ctx.font = `600 ${box.fontSize}px ${family}`;
    ctx.textBaseline = "top";
    const lines = box.text.split("\n");
    lines.forEach((line, index) => {
      ctx.fillText(line, box.x + 10, box.y + 6 + index * box.fontSize * 1.25, box.width - 20);
    });
    ctx.restore();
  }
}
