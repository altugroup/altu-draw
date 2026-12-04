// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Camera } from "../camera";
import {
  ImageCache,
  paintBoardLayer,
  paintFrontImages,
  paintStrokeOverlay,
  sizeCanvas,
  type Viewport,
} from "../render/scene";
import { backgroundOf, isLightColor } from "../background";
import type { Board, Stroke } from "../types";

/**
 * Owns the board's stacked canvases and repaints them (spec §1, §13):
 *
 *   board   background, grid, behind-ink images, fills, committed ink
 *   live    the in-progress stroke
 *   front   images in front of the ink
 *
 * Layers repaint independently. Camera moves and content changes are
 * batched to the next animation frame; the live stroke is painted at once
 * so the ink keeps up with the pen.
 */

export type RenderSource = {
  board(): Board;
  camera(): Camera;
  grid(): boolean;
  liveStrokes(): Stroke[];
};

export type LayerCanvases = {
  board: HTMLCanvasElement;
  front: HTMLCanvasElement;
  live: HTMLCanvasElement;
};

type Layer = keyof LayerCanvases;

export class Renderer {
  private canvases: LayerCanvases | null = null;
  private contexts: Partial<Record<Layer, CanvasRenderingContext2D>> = {};
  private viewport: Viewport = { dpr: 1, height: 0, width: 0 };
  private readonly dirty = new Set<Layer>();
  private frame: number | null = null;
  readonly images: ImageCache;

  constructor(private readonly source: RenderSource) {
    this.images = new ImageCache(() => this.invalidate("board", "front"));
  }

  attach(canvases: LayerCanvases) {
    this.canvases = canvases;
    this.contexts = {};
    for (const layer of Object.keys(canvases) as Layer[]) {
      const ctx = canvases[layer].getContext("2d");
      if (ctx) this.contexts[layer] = ctx;
    }
    this.invalidateAll();
  }

  detach() {
    if (this.frame !== null) cancelAnimationFrame(this.frame);
    this.frame = null;
    this.canvases = null;
    this.contexts = {};
  }

  get size() {
    return { height: this.viewport.height, width: this.viewport.width };
  }

  /** The view's CSS size or pixel ratio changed. */
  resize(viewport: Viewport) {
    this.viewport = viewport;
    if (!this.canvases) return;
    for (const canvas of Object.values(this.canvases)) sizeCanvas(canvas, viewport);
    this.invalidateAll();
    this.flush();
  }

  invalidate(...layers: Layer[]) {
    for (const layer of layers) this.dirty.add(layer);
    if (this.frame === null && typeof requestAnimationFrame === "function") {
      this.frame = requestAnimationFrame(() => {
        this.frame = null;
        this.flush();
      });
    }
  }

  invalidateAll() {
    this.invalidate("board", "live", "front");
  }

  /** Paint the live stroke now, not on the next frame. */
  paintLiveNow() {
    this.dirty.delete("live");
    this.paint("live");
  }

  /** Paint every dirty layer now. */
  flush() {
    const layers = [...this.dirty];
    this.dirty.clear();
    for (const layer of layers) this.paint(layer);
  }

  private paint(layer: Layer) {
    const ctx = this.contexts[layer];
    if (!ctx || this.viewport.width === 0) return;
    const camera = this.source.camera();
    switch (layer) {
      case "board":
        paintBoardLayer(ctx, {
          board: this.source.board(),
          camera,
          grid: this.source.grid(),
          images: this.images,
          viewport: this.viewport,
        });
        break;
      case "live":
        paintStrokeOverlay(
          ctx,
          this.source.liveStrokes(),
          camera,
          this.viewport,
          isLightColor(backgroundOf(this.source.board()).color)
        );
        break;
      case "front":
        paintFrontImages(ctx, this.source.board(), this.images, camera, this.viewport);
        break;
    }
  }
}
