// SPDX-License-Identifier: AGPL-3.0-or-later

import { geometryBounds, outlinePolyline, unionRect, type Rect } from "../geometry";
import type { Point, Stroke } from "../types";

/**
 * Handwriting → the picture the math model reads (spec §9.7, "Convert to
 * math"). Pure and platform-neutral, so the web app, the tests and the iPad
 * twin draw the same pixels.
 *
 * The model was trained on pictures of formulas that its processor squashes
 * to 384 × 384. To match that, the strokes are first drawn as a formula
 * picture would look (black ink on white, a fixed ink height, the stroke
 * width the writer used scaled with it), then that picture is resampled to
 * 384 × 384 without keeping the aspect ratio.
 */

/** The model's input side, in pixels. */
export const MODEL_SIDE = 384;
/** Height of the ink in the intermediate formula picture. */
const INK_HEIGHT = 96;
/** The intermediate picture is never wider than this. */
const MAX_WIDTH = 1536;
/** White margin around the ink in the intermediate picture. */
const MARGIN = 12;
/** Pen width in the intermediate picture, whatever the board width. */
const MIN_PEN = 2;
const MAX_PEN = 6;

/** A grey picture: one byte per pixel, 0 black … 255 white, row-major. */
export type GreyImage = { data: Uint8ClampedArray; height: number; width: number };

/** The polylines a stroke is drawn along (outlines for shapes). */
export function strokePolylines(stroke: Stroke): Point[][] {
  const geometry = stroke.geometry;
  if (geometry.kind === "circle") {
    const steps = 48;
    const ring: Point[] = [];
    for (let i = 0; i <= steps; i += 1) {
      const angle = (i / steps) * Math.PI * 2;
      ring.push({ x: geometry.cx + geometry.r * Math.cos(angle), y: geometry.cy + geometry.r * Math.sin(angle) });
    }
    return [ring];
  }
  return [outlinePolyline(geometry)];
}

/** The strokes' geometry bounds, unpadded; null for none. */
export function inkBounds(strokes: readonly Stroke[]): Rect | null {
  let rect: Rect | null = null;
  for (const stroke of strokes) rect = unionRect(rect, geometryBounds(stroke.geometry));
  return rect;
}

/** Draw the strokes as a formula picture: black ink, white ground. */
export function drawFormula(strokes: readonly Stroke[]): GreyImage | null {
  const bounds = inkBounds(strokes);
  if (!bounds) return null;
  const inkW = Math.max(bounds.maxX - bounds.minX, 1);
  const inkH = Math.max(bounds.maxY - bounds.minY, 1);
  // A dot or a dash has no height worth scaling up to INK_HEIGHT.
  const scale = Math.min(INK_HEIGHT / Math.max(inkH, inkW / 8), (MAX_WIDTH - 2 * MARGIN) / inkW);
  const width = Math.ceil(inkW * scale) + 2 * MARGIN;
  const height = Math.ceil(inkH * scale) + 2 * MARGIN;
  const data = new Uint8ClampedArray(width * height).fill(255);
  const map = (p: Point): Point => ({ x: (p.x - bounds.minX) * scale + MARGIN, y: (p.y - bounds.minY) * scale + MARGIN });

  for (const stroke of strokes) {
    const radius = Math.min(MAX_PEN, Math.max(MIN_PEN, stroke.width * scale)) / 2;
    for (const line of strokePolylines(stroke)) {
      const points = line.map(map);
      if (points.length === 1) points.push(points[0]);
      for (let i = 1; i < points.length; i += 1) drawSegment(data, width, height, points[i - 1], points[i], radius);
    }
  }
  return { data, height, width };
}

/** A round-capped segment, antialiased over one pixel; ink darkens, never lightens. */
function drawSegment(data: Uint8ClampedArray, width: number, height: number, a: Point, b: Point, radius: number) {
  const x0 = Math.max(0, Math.floor(Math.min(a.x, b.x) - radius - 1));
  const x1 = Math.min(width - 1, Math.ceil(Math.max(a.x, b.x) + radius + 1));
  const y0 = Math.max(0, Math.floor(Math.min(a.y, b.y) - radius - 1));
  const y1 = Math.min(height - 1, Math.ceil(Math.max(a.y, b.y) + radius + 1));
  const dx = b.x - a.x;
  const dy = b.y - a.y;
  const length2 = dx * dx + dy * dy;
  for (let y = y0; y <= y1; y += 1) {
    for (let x = x0; x <= x1; x += 1) {
      const px = x + 0.5;
      const py = y + 0.5;
      const t = length2 === 0 ? 0 : Math.max(0, Math.min(1, ((px - a.x) * dx + (py - a.y) * dy) / length2));
      const d = Math.hypot(px - (a.x + t * dx), py - (a.y + t * dy));
      const cover = Math.max(0, Math.min(1, radius + 0.5 - d));
      if (cover <= 0) continue;
      const index = y * width + x;
      const value = 255 * (1 - cover);
      if (value < data[index]) data[index] = value;
    }
  }
}

/**
 * Resample to `side` × `side`, ignoring the aspect ratio, by averaging the
 * source area under each output pixel (smooth when shrinking, bilinear-like
 * when growing).
 */
export function resampleSquare(image: GreyImage, side = MODEL_SIDE): Float32Array {
  const out = new Float32Array(side * side);
  const sx = image.width / side;
  const sy = image.height / side;
  const samples = 3;
  for (let y = 0; y < side; y += 1) {
    for (let x = 0; x < side; x += 1) {
      let sum = 0;
      for (let j = 0; j < samples; j += 1) {
        for (let i = 0; i < samples; i += 1) {
          sum += bilinear(image, (x + (i + 0.5) / samples) * sx - 0.5, (y + (j + 0.5) / samples) * sy - 0.5);
        }
      }
      out[y * side + x] = sum / (samples * samples);
    }
  }
  return out;
}

function bilinear(image: GreyImage, x: number, y: number): number {
  const cx = Math.max(0, Math.min(image.width - 1, x));
  const cy = Math.max(0, Math.min(image.height - 1, y));
  const x0 = Math.floor(cx);
  const y0 = Math.floor(cy);
  const x1 = Math.min(image.width - 1, x0 + 1);
  const y1 = Math.min(image.height - 1, y0 + 1);
  const fx = cx - x0;
  const fy = cy - y0;
  const at = (px: number, py: number) => image.data[py * image.width + px];
  const top = at(x0, y0) * (1 - fx) + at(x1, y0) * fx;
  const bottom = at(x0, y1) * (1 - fx) + at(x1, y1) * fx;
  return top * (1 - fy) + bottom * fy;
}

/**
 * The model's input tensor data, shape [1, 3, 384, 384]: each grey value
 * rescaled to 0…1 and normalised with mean 0.5 and std 0.5, in all three
 * channels. Null when there is no ink.
 */
export function modelInput(strokes: readonly Stroke[]): Float32Array | null {
  const picture = drawFormula(strokes);
  if (!picture) return null;
  const grey = resampleSquare(picture);
  const plane = grey.length;
  const tensor = new Float32Array(3 * plane);
  for (let i = 0; i < plane; i += 1) {
    const value = (grey[i] / 255 - 0.5) / 0.5;
    tensor[i] = value;
    tensor[plane + i] = value;
    tensor[2 * plane + i] = value;
  }
  return tensor;
}
