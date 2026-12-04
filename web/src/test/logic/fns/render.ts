// SPDX-License-Identifier: AGPL-3.0-or-later

import { drawGrid } from "../../../app/_lib/board/render/grid";
import {
  paintBoardLayer,
  paintFrontImages,
  paintStrokeOverlay,
  sizeCanvas,
  type ImageCache,
  type Viewport,
} from "../../../app/_lib/board/render/scene";
import type { FileRef, Stroke } from "../../../app/_lib/board/types";
import { drawFill, drawStroke, inkPaintOrder } from "../../../app/_lib/board/render/strokes";
import { area, type FnSpec, type In } from "../harness";

/**
 * The renderer as a list of resolved drawing operations.
 *
 * The paint functions are run against a recording 2D context. It keeps the
 * canvas state (transform, colours, line style, shadow, save/restore) and
 * emits one entry per operation that puts pixels on the canvas, with the
 * state that applied to it. The order of state changes between two draws
 * does not show, so a Core Graphics renderer that sets things in another
 * order still produces the same list.
 */

type PathStep = ["M", number, number] | ["L", number, number] | ["A", number, number, number, number, number] | ["Z"];

type State = {
  fillStyle: string;
  globalAlpha: number;
  lineCap: string;
  lineJoin: string;
  lineWidth: number;
  shadowBlur: number;
  shadowColor: string;
  strokeStyle: string;
  transform: number[];
};

const initialState = (): State => ({
  fillStyle: "#000000",
  globalAlpha: 1,
  lineCap: "butt",
  lineJoin: "miter",
  lineWidth: 1,
  shadowBlur: 0,
  shadowColor: "rgba(0, 0, 0, 0)",
  strokeStyle: "#000000",
  transform: [1, 0, 0, 1, 0, 0],
});

export class RecordingContext {
  readonly ops: Record<string, unknown>[] = [];
  readonly canvas: { height: number; width: number };
  private state = initialState();
  private readonly stack: State[] = [];
  private path: PathStep[] = [];

  constructor(width: number, height: number) {
    this.canvas = { height, width };
  }

  // State, as assignable properties.
  set fillStyle(value: string) { this.state.fillStyle = value; }
  set strokeStyle(value: string) { this.state.strokeStyle = value; }
  set globalAlpha(value: number) { this.state.globalAlpha = value; }
  set lineWidth(value: number) { this.state.lineWidth = value; }
  set lineCap(value: string) { this.state.lineCap = value; }
  set lineJoin(value: string) { this.state.lineJoin = value; }
  set shadowBlur(value: number) { this.state.shadowBlur = value; }
  set shadowColor(value: string) { this.state.shadowColor = value; }

  save() {
    this.stack.push({ ...this.state, transform: [...this.state.transform] });
  }

  restore() {
    const previous = this.stack.pop();
    if (previous) this.state = previous;
  }

  setTransform(a: number, b: number, c: number, d: number, e: number, f: number) {
    this.state.transform = [a, b, c, d, e, f];
  }

  beginPath() {
    this.path = [];
  }

  moveTo(x: number, y: number) {
    this.path.push(["M", x, y]);
  }

  lineTo(x: number, y: number) {
    this.path.push(["L", x, y]);
  }

  arc(cx: number, cy: number, r: number, from: number, to: number) {
    this.path.push(["A", cx, cy, r, from, to]);
  }

  closePath() {
    this.path.push(["Z"]);
  }

  private common() {
    return { alpha: this.state.globalAlpha, transform: [...this.state.transform] };
  }

  private shadow() {
    return { shadowBlur: this.state.shadowBlur, shadowColor: this.state.shadowBlur > 0 ? this.state.shadowColor : null };
  }

  clearRect(x: number, y: number, w: number, h: number) {
    this.ops.push({ op: "clearRect", rect: [x, y, w, h], transform: [...this.state.transform] });
  }

  fillRect(x: number, y: number, w: number, h: number) {
    this.ops.push({ op: "fillRect", ...this.common(), color: this.state.fillStyle, rect: [x, y, w, h] });
  }

  fill(rule: "evenodd" | "nonzero" = "nonzero") {
    this.ops.push({
      op: "fill",
      ...this.common(),
      color: this.state.fillStyle,
      path: this.path.map((step) => [...step]),
      rule,
      ...this.shadow(),
    });
  }

  stroke() {
    this.ops.push({
      op: "stroke",
      ...this.common(),
      color: this.state.strokeStyle,
      lineCap: this.state.lineCap,
      lineJoin: this.state.lineJoin,
      lineWidth: this.state.lineWidth,
      path: this.path.map((step) => [...step]),
      ...this.shadow(),
    });
  }

  drawImage(image: { file: string }, x: number, y: number, w: number, h: number) {
    this.ops.push({ op: "drawImage", ...this.common(), file: image.file, rect: [x, y, w, h] });
  }
}

const context = (viewport?: Viewport) => {
  const width = viewport ? Math.max(1, Math.round(viewport.width * viewport.dpr)) : 1;
  const height = viewport ? Math.max(1, Math.round(viewport.height * viewport.dpr)) : 1;
  return new RecordingContext(width, height);
};

const as2d = (ctx: RecordingContext) => ctx as unknown as CanvasRenderingContext2D;

/** Images are "loaded" unless their file's hash is listed in `notLoaded`. */
const images = (notLoaded: string[] | undefined) =>
  ({ get: (file: FileRef) => (notLoaded?.includes(file.hash) ? null : { file: file.hash }) }) as unknown as ImageCache;

const OPS =
  "DrawOp[]: { op: \"clearRect\", rect, transform } | { op: \"fillRect\", alpha, color, rect, transform } | " +
  "{ op: \"fill\", alpha, color, path, rule, shadowBlur, shadowColor, transform } | " +
  "{ op: \"stroke\", alpha, color, lineCap, lineJoin, lineWidth, path, shadowBlur, shadowColor, transform } | " +
  "{ op: \"drawImage\", alpha, file, rect, transform }";

export const RENDER_FNS: FnSpec[] = area("render", "_lib/board/render/scene.ts", {
  "scene.sizeCanvas": {
    input: { viewport: "{ dpr, height, width }" },
    notes: "The backing-store size in device pixels.",
    output: "{ height, width }",
    run: (i: In) => {
      const canvas = { height: 0, width: 0 };
      sizeCanvas(canvas as unknown as HTMLCanvasElement, i.viewport);
      return canvas;
    },
  },
  "scene.paintBoardLayer": {
    input: {
      board: "Board (an image is named by its file hash here)",
      camera: "Camera",
      grid: "boolean: the view shows the board's pattern (the golden 'zoom' view does not)",
      notLoaded: "string[] (optional): file hashes of images that have not loaded yet and are skipped",
      viewport: "{ dpr, height, width }",
    },
    notes:
      "The board canvas: clear, the board's background colour (default black), its pattern when both the view and the board show it, behind-ink images, fills (largest area first, stable), then highlighter strokes in order, then pen strokes in order; strokes whose ink bounds miss the view are skipped. On light paper, default white ink and fills are shown as the light-paper ink colour. " +
      "See fixtures/logic/README.md § Draw lists for the entry format.",
    output: OPS,
    run: (i: In) => {
      const ctx = context(i.viewport);
      paintBoardLayer(as2d(ctx), {
        board: i.board,
        camera: i.camera,
        grid: i.grid,
        images: images(i.notLoaded),
        viewport: i.viewport,
      });
      return ctx.ops;
    },
  },
  "scene.paintStrokeOverlay": {
    input: { camera: "Camera", light: "boolean (optional): the board's background is light", strokes: "Stroke[]", viewport: "{ dpr, height, width }" },
    notes: "The live-stroke overlay: clear, then every stroke (no culling). On light paper, default white ink is shown as the light-paper ink colour.",
    output: OPS,
    run: (i: In) => {
      const ctx = context(i.viewport);
      paintStrokeOverlay(as2d(ctx), i.strokes, i.camera, i.viewport, i.light ?? false);
      return ctx.ops;
    },
  },
  "scene.paintFrontImages": {
    input: { board: "Board", camera: "Camera", notLoaded: "string[] (optional)", viewport: "{ dpr, height, width }" },
    output: OPS,
    run: (i: In) => {
      const ctx = context(i.viewport);
      paintFrontImages(as2d(ctx), i.board, images(i.notLoaded), i.camera, i.viewport);
      return ctx.ops;
    },
  },
  "strokes.drawStroke": {
    file: "_lib/board/render/strokes.ts",
    input: { scale: "{ dpr, zoom }", stroke: "Stroke" },
    notes:
      "The context transform is left at identity here; in the app it maps board units to device pixels. Pen and highlighter: the same single pass at the stroke opacity (they differ only in paint order, strokes.inkPaintOrder).",
    output: OPS,
    run: (i: In) => {
      const ctx = context();
      drawStroke(as2d(ctx), i.stroke, i.scale);
      return ctx.ops;
    },
  },
  "strokes.inkPaintOrder": {
    file: "_lib/board/render/strokes.ts",
    input: { strokes: "Stroke[]" },
    notes: "The order the board layer, thumbnails and exports paint ink in (spec §13): highlighter strokes, then pen strokes, each in creation order. Returned as stroke ids.",
    output: "string[] (stroke ids)",
    run: (i: In) => inkPaintOrder(i.strokes as Stroke[]).map((stroke) => stroke.id),
  },
  "strokes.drawFill": {
    file: "_lib/board/render/strokes.ts",
    input: { stroke: "Stroke" },
    output: OPS,
    run: (i: In) => {
      const ctx = context();
      drawFill(as2d(ctx), i.stroke);
      return ctx.ops;
    },
  },
  "grid.drawGrid": {
    file: "_lib/board/render/grid.ts",
    input: { background: "BoardBackground (optional; absent: the default)", camera: "Camera", height: "number (CSS px)", width: "number (CSS px)" },
    notes:
      "The board's pattern (spec §13): one stroke (dots: one fill) per visible level, then lined paper's margin. Horizontal and vertical lines are snapped to half pixels with Math.round(v - 0.5) + 0.5; isometric diagonals are not.",
    output: OPS,
    run: (i: In) => {
      const ctx = context();
      drawGrid(as2d(ctx), i.camera, i.width, i.height, i.background);
      return ctx.ops;
    },
  },
});
