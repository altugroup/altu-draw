// SPDX-License-Identifier: AGPL-3.0-or-later

import { readFileSync } from "node:fs";
import { shapeFromDrag, type ShapeKind } from "../../app/_lib/board/geometry";
import { translateContent } from "../../app/_lib/board/content";
import type { Brush, Point, StrokeGeometry, TextBox } from "../../app/_lib/board/types";
// The palette at the time the samples were drawn (format v1); the app's own has changed since.
import { FORMAT_PALETTE } from "../../app/_lib/codec/colors";
import { precisionForZoom } from "../../app/_lib/codec/quantize";
import { recognizeShape } from "../../app/_lib/shapeSnap";
import { fixturePath } from "../fixtures";
import { captureFreehand, penPolyline, penStroke, writeLines, writeWord, type Camera } from "./handwriting";
import { createRng, type Rng } from "./rng";
import type { FixtureBoard, FixtureFile, FixtureImage, FixtureSticker, FixtureStroke, FixtureSync } from "./types";

/**
 * The sample boards in fixtures/boards (and stickers, and one board as
 * today's web app stores it). Everything is built from seeded random numbers,
 * so `pnpm fixtures` rewrites identical files.
 */

// ── Image files (inputs: fixtures/files/<sha256>.<ext>) ─────────────────

const FILES = {
  diagram: { format: "png", hash: "909033c80e74508fb90f80bc893c5df9a3280a23893aa3cba724a2d75e938e1f", height: 64, width: 64 },
  page1: { format: "jpeg", hash: "84ef03d02faaedb019bec44ec72a398da6803281c3fa8f5d0e4d2e5738759600", height: 170, width: 120 },
  page2: { format: "jpeg", hash: "86376c29060151f504ef59bdd94b0fb681ad5c611dca6ddc47ee739717510fe9", height: 170, width: 120 },
  photo: { format: "jpeg", hash: "3a07e9fa34ae22a164db2c4592a9c14706aa843613c0fa6572176950883e0633", height: 64, width: 96 },
} as const satisfies Record<string, FixtureFile>;

export const FIXTURE_FILES: FixtureFile[] = Object.values(FILES);

export const fileName = (file: FixtureFile) => `${file.hash}.${file.format === "png" ? "png" : "jpg"}`;

/** The file as the data URL the web app kept in `src` before the binary format (legacy/). */
function dataUrl(file: FixtureFile): string {
  const bytes = readFileSync(fixturePath("files", fileName(file)));
  return `data:image/${file.format};base64,${bytes.toString("base64")}`;
}

// ── Builders ────────────────────────────────────────────────────────────

type Style = { brush?: Brush; color?: string; fill?: string; opacity?: number; width?: number };

const HOME: Camera = { x: 0, y: 0, zoom: 1 };

class Maker {
  readonly board: FixtureBoard = { images: [], strokes: [], texts: [], version: 1 };
  readonly rng: Rng;

  constructor(seed: number) {
    this.rng = createRng(seed);
  }

  id() {
    return this.rng.hex(8);
  }

  stroke(geometry: StrokeGeometry, zoom: number, style: Style = {}): FixtureStroke {
    const stroke: FixtureStroke = {
      brush: style.brush ?? "pen",
      color: style.color ?? "#ffffff",
      ...(style.fill ? { fill: style.fill } : {}),
      geometry,
      id: this.id(),
      opacity: style.opacity ?? 1,
      precision: precisionForZoom(zoom),
      width: style.width ?? 1.5,
    };
    this.board.strokes.push(stroke);
    return stroke;
  }

  /** A freehand stroke from screen samples, through the camera. */
  ink(screen: Point[], camera: Camera = HOME, style: Style = {}) {
    return this.stroke({ kind: "freehand", points: captureFreehand(screen, camera) }, camera.zoom, style);
  }

  /** A freehand stroke along control points given in screen px. */
  curve(control: Point[], camera: Camera = HOME, style: Style = {}) {
    return this.ink(penStroke(this.rng, control), camera, style);
  }

  /** A two-point shape dragged between two screen points (spec §9.2). */
  shape(kind: ShapeKind, from: Point, to: Point, camera: Camera = HOME, style: Style = {}) {
    const board = (p: Point) => ({ x: (p.x - camera.x) / camera.zoom, y: (p.y - camera.y) / camera.zoom });
    const geometry = shapeFromDrag(kind, board(from), board(to));
    if (!geometry) throw new Error("zero-size shape in a fixture");
    return this.stroke(geometry, camera.zoom, style);
  }

  /** A freehand outline held until it snapped (spec §7). */
  snapped(control: Point[], camera: Camera = HOME, style: Style = {}, straight = false) {
    const screen = straight ? penPolyline(this.rng, control, 260) : penStroke(this.rng, control, 260);
    const points = captureFreehand(screen, camera);
    const snap = recognizeShape(points, 24 / camera.zoom);
    if (!snap) throw new Error("fixture outline did not snap");
    return this.stroke(snap.geometry, camera.zoom, style);
  }

  text(box: Omit<TextBox, "id">): TextBox {
    const text = { ...box, id: this.id() };
    this.board.texts.push(text);
    return text;
  }

  image(file: FixtureFile, placed: { layer?: "behind" | "front"; order?: number; width: number; x: number; y: number }): FixtureImage {
    const image: FixtureImage = {
      file,
      height: (placed.width * file.height) / file.width,
      id: this.id(),
      layer: placed.layer ?? "behind",
      order: placed.order ?? 0,
      width: placed.width,
      x: placed.x,
      y: placed.y,
    };
    this.board.images.push(image);
    return image;
  }

  /** Pseudo-handwriting lines (screen px), written through `camera`. */
  handwriting(area: Parameters<typeof writeLines>[1], camera: Camera = HOME, style: Style = {}) {
    for (const screen of writeLines(this.rng, area)) this.ink(screen, camera, style);
  }
}

const circleOutline = (cx: number, cy: number, r: number, turns = 1.04): Point[] =>
  Array.from({ length: 13 }, (_, i) => {
    const a = (i / 12) * turns * 2 * Math.PI - 1.2;
    return { x: cx + r * Math.cos(a), y: cy + r * Math.sin(a) };
  });

// ── The boards ──────────────────────────────────────────────────────────

function penBasics(): FixtureBoard {
  const m = new Maker(101);
  // A row of waves, one per palette colour, growing in width.
  FORMAT_PALETTE.forEach((color, i) => {
    const y = 60 + i * 34;
    m.curve(
      Array.from({ length: 9 }, (_, k) => ({ x: 60 + k * 70, y: y + (k % 2 ? -12 : 12) })),
      HOME,
      { color, width: [1, 1.5, 2, 3, 4.5, 6, 8, 12][i % 8] }
    );
  });
  // Opacity steps, 5% to 100%.
  for (let i = 0; i < 20; i += 1) {
    m.curve([{ x: 700 + i * 22, y: 60 }, { x: 706 + i * 22, y: 300 }, { x: 700 + i * 22, y: 540 }], HOME, {
      color: "#2563eb",
      opacity: (i + 1) / 20,
      width: 10,
    });
  }
  // Dots (taps store one point), a two-point dash and a very wide stroke.
  for (let i = 0; i < 6; i += 1) m.ink([{ x: 80 + i * 30.5, y: 600.25 }], HOME, { width: 1 + i * 2 });
  m.ink([{ x: 300, y: 600 }, { x: 318.6, y: 604.2 }], HOME, { color: "#f5c542", width: 3 });
  m.curve([{ x: 420, y: 640 }, { x: 520, y: 600 }, { x: 640, y: 660 }], HOME, { color: "#64748b", opacity: 0.4, width: 60 });
  // A closed loop, filled.
  m.curve(circleOutline(200, 720, 48), HOME, { color: "#e4572e", fill: "#FFDE59", width: 2 });
  return m.board;
}

function highlighter(): FixtureBoard {
  const m = new Maker(102);
  const marker = (color: string, opacity: number, width: number): Style => ({ brush: "highlighter", color, opacity, width });
  // Handwriting first, then highlighter strokes over it: the board stores
  // them later, yet they are painted beneath every pen stroke (spec §13).
  m.handwriting({ left: 60, lineHeight: 40, lines: 5, top: 70, width: 460, xh: 10 }, HOME, { color: "#ffffff", width: 1.5 });
  [
    { color: "#f5c542", opacity: 0.5, width: 16, y: 72 },
    { color: "#7ac943", opacity: 0.4, width: 22, y: 112 },
    { color: "#d946ef", opacity: 0.35, width: 12, y: 152 },
    { color: "#00a6a6", opacity: 0.6, width: 28, y: 192 },
    { color: "#ff8a4c", opacity: 1, width: 8, y: 232 },
  ].forEach(({ color, opacity, width, y }, i) => {
    m.curve([{ x: 50, y }, { x: 220, y: y - 3 + i }, { x: 400 + i * 20, y: y + 2 }], HOME, marker(color, opacity, width));
  });
  // A page behind the ink, highlighted, with pen notes on it.
  m.image(FILES.page1, { layer: "behind", order: 0, width: 240, x: 600, y: 60 });
  m.curve([{ x: 610, y: 140 }, { x: 720, y: 138 }, { x: 830, y: 142 }], HOME, marker("#f5c542", 0.5, 16));
  m.curve([{ x: 615, y: 220 }, { x: 700, y: 222 }, { x: 790, y: 219 }], HOME, marker("#F7B5A6", 0.45, 20));
  m.handwriting({ left: 620, lineHeight: 30, lines: 2, top: 250, width: 200, xh: 8 }, HOME, { color: "#2563eb", width: 2 });
  // Crossing highlighter strokes, and one that loops over itself (it must
  // not darken where it crosses itself).
  m.curve([{ x: 80, y: 420 }, { x: 520, y: 560 }], HOME, marker("#2563eb", 0.5, 18));
  m.curve([{ x: 520, y: 410 }, { x: 90, y: 570 }], HOME, marker("#f5c542", 0.5, 24));
  m.curve(circleOutline(300, 640, 40, 1.3), HOME, marker("#7ac943", 0.5, 14));
  // A highlighter dot and highlighter shapes, one filled.
  m.ink([{ x: 640, y: 420 }], HOME, marker("#f5c542", 0.5, 30));
  m.shape("circle", { x: 760, y: 440 }, { x: 810, y: 470 }, HOME, marker("#66bfbf", 0.5, 10));
  m.shape("square", { x: 640, y: 520 }, { x: 740, y: 620 }, HOME, { ...marker("#7b2cbf", 0.5, 12), fill: "#333B61" });
  // A pen stroke drawn after all of them, still painted on top.
  m.curve([{ x: 60, y: 700 }, { x: 400, y: 600 }, { x: 860, y: 520 }], HOME, { color: "#ffffff", width: 2 });
  return m.board;
}

function shapes(): FixtureBoard {
  const m = new Maker(103);
  const kinds: ShapeKind[] = ["line", "square", "circle", "triangle", "rightTriangle"];
  // Every shape dragged in each of the four directions, at a fractional camera.
  const camera: Camera = { x: 13.7, y: -8.3, zoom: 1.25 };
  const directions = [
    { dx: 70, dy: 50 },
    { dx: -70, dy: 50 },
    { dx: 70, dy: -50 },
    { dx: -70, dy: -50 },
  ];
  kinds.forEach((kind, row) => {
    directions.forEach((d, column) => {
      const centre = { x: 110 + column * 180, y: 90 + row * 130 };
      m.shape(
        kind,
        { x: centre.x - d.dx / 2, y: centre.y - d.dy / 2 },
        { x: centre.x + d.dx / 2, y: centre.y + d.dy / 2 },
        camera,
        {
          color: FORMAT_PALETTE[(row * 4 + column) % FORMAT_PALETTE.length],
          // Closed shapes in the last two columns are filled.
          ...(column >= 2 && kind !== "line" ? { fill: FORMAT_PALETTE[(row + column + 5) % FORMAT_PALETTE.length] } : {}),
          width: 1.5 + column,
        }
      );
    });
  });
  // Hold-to-snap results: a line, a circle (as centre + radius), a triangle
  // and a tilted rectangle (closed polygons).
  m.snapped([{ x: 860, y: 80 }, { x: 930, y: 110 }, { x: 1010, y: 138 }, { x: 1090, y: 172 }], HOME, { color: "#f5c542", width: 2 });
  m.snapped(circleOutline(960, 300, 70), HOME, { color: "#00a6a6", fill: "#333B61", width: 2.5 });
  m.snapped(
    [{ x: 900, y: 520 }, { x: 960, y: 420 }, { x: 1020, y: 520 }, { x: 960, y: 524 }, { x: 902, y: 521 }],
    HOME,
    { color: "#d946ef", fill: "#7b2cbf", width: 2 },
    true
  );
  m.snapped(
    [{ x: 880, y: 600 }, { x: 1060, y: 630 }, { x: 1044, y: 720 }, { x: 864, y: 690 }, { x: 881, y: 602 }],
    HOME,
    { color: "#7ac943", width: 3 },
    true
  );
  // Nested filled shapes (smaller fills paint over larger ones) and a thin line.
  m.shape("square", { x: 80, y: 760 }, { x: 320, y: 1000 }, HOME, { color: "#ffffff", fill: "#2563eb", width: 2 });
  m.shape("circle", { x: 200, y: 880 }, { x: 280, y: 880 }, HOME, { color: "#ffffff", fill: "#e4572e", width: 2 });
  m.shape("triangle", { x: 170, y: 850 }, { x: 230, y: 905 }, HOME, { color: "#333B61", fill: "#FFDE59", width: 1 });
  m.shape("line", { x: 360, y: 770 }, { x: 760, y: 990 }, HOME, { color: "#64748b", opacity: 0.5, width: 1 });
  return m.board;
}

function textLatex(): FixtureBoard {
  const m = new Maker(104);
  const box = (text: string, x: number, y: number, extra: Partial<TextBox> = {}) =>
    m.text({ color: "#ffffff", fontSize: 18, height: 80, text, width: 260, x, y, ...extra });
  box("Plain text in a box", 40, 40);
  box("Two lines\nand a third\n\twith a tab", 340, 40, { color: "#f5c542", height: 96 });
  box("Inline $e^{i\\pi} + 1 = 0$ maths", 40, 160, { fontSize: 22, width: 320 });
  box("$$\\int_0^\\infty e^{-x^2}\\,dx = \\frac{\\sqrt{\\pi}}{2}$$", 400, 160, { color: "#66bfbf", fontSize: 24, height: 110, width: 380 });
  box("Brackets \\(a^2 + b^2 = c^2\\) and \\[\\sum_{k=1}^{n} k = \\frac{n(n+1)}{2}\\]", 40, 300, { height: 140, width: 420 });
  box("Costs \\$5, not maths; an unclosed $ stays text", 500, 300, { color: "#F7B5A6" });
  box("Räksmörgås, naïve, Ελληνικά, 日本語, עברית", 40, 470, { width: 420 });
  box("Emoji 🎨✏️ and a family 👨‍👩‍👧‍👦, é as two code points", 500, 470, { color: "#7ac943", height: 96, width: 320 });
  box("", 40, 600, { height: 44, width: 130 });
  box("Big", 220, 580, { color: "#e4572e", fontSize: 96, height: 150, width: 300 });
  box("tiny text drawn zoomed in", 560.125, 610.0625, { fontSize: 18 / 16, height: 5, width: 16.25 });
  box("A long paragraph that wraps inside its box. ".repeat(6).trim(), 40, 760, { color: "#c3c8da", fontSize: 14.5, height: 130, width: 520 });
  // A little ink next to the text, so the board is not text only.
  m.curve([{ x: 40, y: 150 }, { x: 180, y: 146 }, { x: 330, y: 151 }], HOME, { color: "#f5c542", width: 2 });
  return m.board;
}

function imagesLayers(): FixtureBoard {
  const m = new Maker(105);
  // Two PDF pages side by side, as the importer lays them out (6% gap).
  m.image(FILES.page1, { layer: "behind", order: 0, width: 360, x: 40, y: 40 });
  m.image(FILES.page2, { layer: "behind", order: 1, width: 360, x: 40 + 360 * 1.06, y: 40 });
  // Overlapping pictures behind the ink: fractional orders from "send
  // backward" steps, a negative one and a tie (broken by id).
  m.image(FILES.photo, { layer: "behind", order: 1.5, width: 240, x: 300, y: 420 });
  m.image(FILES.diagram, { layer: "behind", order: 1.25, width: 160, x: 420, y: 470 });
  m.image(FILES.photo, { layer: "behind", order: -1, width: 300, x: 180, y: 500 });
  m.image(FILES.diagram, { layer: "behind", order: 1.25, width: 120, x: 520, y: 400 });
  // Annotations over the pages.
  m.curve([{ x: 70, y: 120 }, { x: 200, y: 112 }, { x: 330, y: 122 }], HOME, { color: "#FFDE59", opacity: 0.45, width: 14 });
  m.shape("circle", { x: 600, y: 300 }, { x: 650, y: 330 }, HOME, { color: "#e4572e", width: 3 });
  m.handwriting({ left: 440, lineHeight: 30, lines: 3, top: 110, width: 300, xh: 9 }, HOME, { color: "#2563eb", width: 2 });
  // Pictures in front of the ink, the diagram (transparent) over the photo.
  m.image(FILES.photo, { layer: "front", order: 0, width: 200, x: 620, y: 520 });
  m.image(FILES.diagram, { layer: "front", order: 0.5, width: 150, x: 700, y: 560 });
  m.text({ color: "#ffffff", fontSize: 18, height: 60, text: "Pages behind, stickers in front", width: 300, x: 40, y: 600 });
  return m.board;
}

function customColours(): FixtureBoard {
  const m = new Maker(106);
  // Colours outside the palette, in every spelling a board may hold: lower
  // and upper case, short form, with alpha; and palette colours spelled in
  // the other case (they still become a palette index).
  const colours = ["#ff0066", "#00FF99", "#abc", "#12345678", "#FFFFFF80", "#0f08", "#000000", "#ffde59", "#333b61", "#F5C542", "#fffffe"];
  colours.forEach((color, i) => {
    m.curve([{ x: 60, y: 60 + i * 40 }, { x: 260, y: 40 + i * 40 }, { x: 460, y: 70 + i * 40 }], HOME, { color, width: 6 });
  });
  m.shape("square", { x: 520, y: 60 }, { x: 680, y: 220 }, HOME, { color: "#c0ffee", fill: "#bada55", width: 3 });
  m.shape("circle", { x: 600, y: 340 }, { x: 660, y: 380 }, HOME, { brush: "highlighter", color: "#Ff00fF", fill: "#10203040", width: 5 });
  m.text({ color: "#8a2be2", fontSize: 28, height: 60, text: "Custom colour text", width: 300, x: 500, y: 460 });
  m.text({ color: "#2e7d32cc", fontSize: 20, height: 50, text: "…with alpha", width: 300, x: 500, y: 530 });
  return m.board;
}

function extremes(): FixtureBoard {
  const m = new Maker(107);
  const curveAt = (camera: Camera, style: Style = {}) =>
    m.curve([{ x: 100, y: 300 }, { x: 300, y: 120 }, { x: 520, y: 380 }, { x: 760, y: 200 }], camera, style);
  // Zoomed all the way in (1024×): the stroke spans under one board unit.
  curveAt({ x: -40960.5, y: 20480.25, zoom: 1024 }, { color: "#f5c542", width: 1 });
  m.shape("circle", { x: 400, y: 300 }, { x: 430, y: 340 }, { x: -40960.5, y: 20480.25, zoom: 1024 }, { color: "#00a6a6", fill: "#333B61", width: 1 });
  // Zoomed all the way out (0.001×): hundreds of thousands of units long.
  curveAt({ x: 410.2, y: 300.4, zoom: 0.001 }, { color: "#e4572e", width: 600 });
  m.shape("square", { x: 200, y: 200 }, { x: 500, y: 450 }, { x: 410.2, y: 300.4, zoom: 0.001 }, { color: "#7ac943", width: 400 });
  // Odd zooms that are not powers of two.
  curveAt({ x: 5.5, y: 7.25, zoom: 0.37 }, { color: "#d946ef", width: 4 });
  curveAt({ x: -1234.56, y: 789.01, zoom: 37.5 }, { brush: "highlighter", color: "#2563eb", width: 1 });
  // Far from the origin, negative on both axes, at 100% and at 1024×.
  curveAt({ x: 3.2e9, y: 1.7e9, zoom: 1 }, { color: "#ffffff", width: 2 });
  curveAt({ x: 9.87654321e11, y: -1.23456789e11, zoom: 1024 }, { color: "#64748b", width: 1 });
  m.shape("rightTriangle", { x: 100, y: 100 }, { x: 180, y: 190 }, { x: -7.5e8, y: -7.5e8, zoom: 256 }, { color: "#ff8a4c", fill: "#F7B5A6", width: 1 });
  // Values exactly on, and exactly between, grid steps (ties round up).
  m.stroke(
    { kind: "freehand", points: [{ x: 0, y: 0 }, { x: 0.0625, y: -0.0625 }, { x: 0.1875, y: -0.1875 }, { x: -1.0625, y: 2.5 }, { x: 1e-9, y: -1e-9 }] },
    1,
    { color: "#ffffff", width: 1 }
  );
  // Widths that are not multiples of 1/64 (scaled strokes) and a hairline.
  m.stroke({ from: { x: -50, y: -50 }, kind: "line", to: { x: 50.3, y: 49.7 } }, 1, { width: 2.7182818284590455 });
  m.stroke({ from: { x: -50, y: 50 }, kind: "line", to: { x: 50, y: -50 } }, 1, { opacity: 0.05, width: 1e-7 });
  // Text and a picture at extreme places and sizes.
  m.text({ color: "#ffffff", fontSize: 18000, height: 80000, text: "Seen from far away", width: 260000, x: -410200, y: -300400 });
  m.text({ color: "#f5c542", fontSize: 0.017578125, height: 0.078125, text: "1024×", width: 0.25390625, x: 40.3916015625, y: -19.70703125 });
  m.image(FILES.diagram, { layer: "front", order: 1e-9, width: 0.05, x: 40.4, y: -19.6 });
  m.image(FILES.photo, { layer: "behind", order: -123456789.125, width: 96000, x: 2.5e6, y: -4.25e6 });
  return m.board;
}

function eraserUndo(): FixtureBoard {
  const m = new Maker(108);
  const A = "1f0e3a5c7b9d2e4f";
  const B = "c2d4e6f8a1b3c5d7";
  const sync: FixtureSync = { records: [], tombstones: [] };
  const line = (row: number) =>
    m.curve([{ x: 80, y: 80 + row * 60 }, { x: 300, y: 60 + row * 60 }, { x: 560, y: 95 + row * 60 }], HOME, {
      color: FORMAT_PALETTE[(row * 2) % FORMAT_PALETTE.length],
      width: 3,
    });
  const stamp = (id: string, oc: number, op: string, c = oc, p = op) => sync.records.push({ c, id, oc, op, p });

  // Device A draws five strokes (clocks 1–5); B, offline, draws two (its
  // clocks 3 and 4 tie with A's: the device id decides, A before B).
  const a = [0, 1, 2, 3, 4].map((row) => line(row));
  const b = [5, 6].map((row) => line(row));
  // A's fourth and fifth strokes were erased; B moved A's second stroke
  // (clock 9); A erased its fifth stroke and undid that (clock 12).
  stamp(a[0].id, 1, A);
  stamp(a[1].id, 2, A, 9, B);
  stamp(a[2].id, 3, A);
  stamp(b[0].id, 3, B);
  stamp(b[1].id, 4, B);
  stamp(a[4].id, 5, A, 12, A);
  sync.tombstones.push({ c: 10, id: a[3].id, p: B });
  // Erased long ago by either device, and a stroke drawn and undone.
  sync.tombstones.push({ c: 6, id: m.id(), p: A }, { c: 6, id: m.id(), p: B }, { c: 7, id: m.id(), p: A }, { c: 13, id: m.id(), p: A });
  // A text typed by A and edited by B; a picture A added that B sent backward.
  const text = m.text({ color: "#ffffff", fontSize: 18, height: 80, text: "edited on the other device", width: 260, x: 80, y: 520 });
  stamp(text.id, 8, A, 11, B);
  const image = m.image(FILES.photo, { layer: "behind", order: -1, width: 192, x: 400, y: 480 });
  stamp(image.id, 14, A, 15, B);

  // The board lists strokes in paint order: creation clock, then device.
  const live = new Set(sync.records.map((record) => record.id));
  const order = new Map(sync.records.map((record) => [record.id, record]));
  m.board.strokes = m.board.strokes
    .filter((stroke) => live.has(stroke.id))
    .sort((x, y) => {
      const s = order.get(x.id)!;
      const t = order.get(y.id)!;
      return s.oc - t.oc || (s.op < t.op ? -1 : s.op > t.op ? 1 : 0);
    });
  m.board.sync = sync;
  return m.board;
}

function starSticker(): FixtureSticker {
  const m = new Maker(109);
  const star: Point[] = Array.from({ length: 11 }, (_, i) => {
    const a = (i / 10) * 2 * Math.PI - Math.PI / 2;
    const r = i % 2 === 0 ? 60 : 25;
    return { x: 70 + r * Math.cos(a), y: 70 + r * Math.sin(a) };
  });
  m.stroke({ kind: "polygon", points: star }, 1, { color: "#f5c542", fill: "#FFDE59", width: 3 });
  m.shape("circle", { x: 70, y: 70 }, { x: 70, y: 138 }, HOME, { brush: "highlighter", color: "#ff8a4c", opacity: 0.8, width: 2 });
  return { createdAt: 1796198400000, height: 140, id: "5d0e2f6c-9a41-4c7e-b3a8-0f6d2c1e9b47", number: 1, width: 140, ...content(m) };
}

function cardSticker(): FixtureSticker {
  const m = new Maker(110);
  m.shape("square", { x: 4, y: 4 }, { x: 204, y: 204 }, HOME, { color: "#66bfbf", fill: "#333B61", width: 2 });
  m.image(FILES.diagram, { layer: "front", order: 0, width: 72, x: 120, y: 120 });
  m.text({ color: "#ffffff", fontSize: 20, height: 70, text: "$$x = \\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}$$", width: 180, x: 14, y: 16 });
  m.curve([{ x: 20, y: 100 }, { x: 60, y: 96 }, { x: 104, y: 101 }], HOME, { color: "#F7B5A6", width: 2 });
  return { createdAt: 1796284800000, height: 208, id: "a8c1e5f2-3b7d-4e9a-8c6f-1d2b3a4c5e6f", number: 2, width: 208, ...content(m) };
}

const content = (m: Maker) => ({ images: m.board.images, strokes: m.board.strokes, texts: m.board.texts });

/** Each sticker placed a few times, with fresh ids (spec §11). */
function stickersPlaced(stickers: FixtureSticker[]): FixtureBoard {
  const m = new Maker(111);
  const centres = [
    { x: 160, y: 160 },
    { x: 420.5, y: 200.25 },
    { x: 700, y: 330 },
    { x: 250, y: 470 },
    { x: 560, y: 560.5 },
  ];
  centres.forEach((centre, i) => {
    const sticker = stickers[i % stickers.length];
    const moved = translateContent(sticker, centre.x - sticker.width / 2, centre.y - sticker.height / 2);
    // translateContent keeps the fixture-only fields (precision, file).
    for (const stroke of moved.strokes as FixtureStroke[]) m.board.strokes.push({ ...stroke, id: m.id() });
    for (const text of moved.texts) m.board.texts.push({ ...text, id: m.id() });
    for (const image of moved.images as FixtureImage[]) m.board.images.push({ ...image, id: m.id(), order: i });
  });
  return m.board;
}

/** A lecture note: heading, handwriting at two zooms, a figure and a formula. */
function mixedNotes(): FixtureBoard {
  const m = new Maker(112);
  m.text({ color: "#FFDE59", fontSize: 40, height: 64, text: "Lecture 7: Fourier series", width: 520, x: 60, y: 40 });
  m.handwriting({ left: 60, lineHeight: 36, lines: 6, top: 160, width: 520, xh: 10 }, HOME, { color: "#ffffff", width: 1.5 });
  // Written zoomed in to 160%, at a camera that is not round.
  const zoomed: Camera = { x: -611.4, y: -520.9, zoom: 1.6 };
  m.handwriting({ left: 60, lineHeight: 44, lines: 4, top: 120, width: 760, xh: 13 }, zoomed, { color: "#66bfbf", width: 1.5 });
  // The figure: axes, a sine wave, a snapped circle and a highlighted region.
  m.shape("line", { x: 640, y: 300 }, { x: 1000, y: 300 }, HOME, { color: "#c3c8da", width: 1.5 });
  m.shape("line", { x: 660, y: 180 }, { x: 660, y: 420 }, HOME, { color: "#c3c8da", width: 1.5 });
  m.curve(
    Array.from({ length: 13 }, (_, k) => ({ x: 660 + k * 27, y: 300 - 80 * Math.sin((k / 12) * 4 * Math.PI) })),
    HOME,
    { color: "#e4572e", width: 2.5 }
  );
  m.snapped(circleOutline(930, 220, 34), HOME, { color: "#7ac943", width: 2 });
  m.shape("square", { x: 700, y: 330 }, { x: 760, y: 390 }, HOME, { color: "#2563eb", fill: "#333B61", width: 1.5 });
  m.curve([{ x: 64, y: 232 }, { x: 240, y: 228 }, { x: 420, y: 234 }], HOME, { brush: "highlighter", color: "#d946ef", opacity: 0.5, width: 16 });
  m.text({
    color: "#ffffff",
    fontSize: 22,
    height: 90,
    text: "$$f(x) = \\frac{a_0}{2} + \\sum_{n=1}^{\\infty} a_n \\cos nx + b_n \\sin nx$$",
    width: 520,
    x: 60,
    y: 400,
  });
  m.image(FILES.page1, { layer: "behind", order: 0, width: 300, x: 660, y: 460 });
  m.image(FILES.diagram, { layer: "front", order: 0, width: 96, x: 900, y: 440 });
  m.handwriting({ left: 680, lineHeight: 30, lines: 4, top: 560, width: 250, xh: 8 }, HOME, { color: "#2563eb", width: 2 });
  return m.board;
}

/**
 * Lined cream paper with a margin (spec §13): notes in the default white ink
 * and white text, both shown near-black on the light paper, with coloured
 * ink, a fill and a highlighter beside them.
 */
function paperLined(): FixtureBoard {
  const m = new Maker(114);
  m.board.background = { color: "#f6f0e1", grid: true, lineOpacity: 0.16, major: true, margin: true, pattern: "lined", spacing: "medium" };
  m.text({ color: "#ffffff", fontSize: 28, height: 44, text: "Notes on lined paper", width: 420, x: 120, y: 18 });
  m.handwriting({ left: 120, lineHeight: 32, lines: 7, top: 96, width: 520, xh: 9 }, HOME, { color: "#ffffff", width: 1.5 });
  m.curve([{ x: 124, y: 132 }, { x: 300, y: 128 }, { x: 460, y: 134 }], HOME, { brush: "highlighter", color: "#f5c542", opacity: 0.5, width: 16 });
  m.shape("circle", { x: 600, y: 340 }, { x: 700, y: 440 }, HOME, { color: "#e4572e", fill: "#ffffff", width: 3 });
  m.shape("square", { x: 560, y: 120 }, { x: 680, y: 240 }, HOME, { color: "#2563eb", width: 2 });
  m.text({ color: "#2e7d32", fontSize: 20, height: 40, text: "$x^2 + y^2 = r^2$", width: 300, x: 120, y: 340 });
  return m.board;
}

/** White isometric paper with strong lines and the default ink (spec §13). */
function paperIsometric(): FixtureBoard {
  const m = new Maker(115);
  m.board.background = { color: "#ffffff", grid: true, lineOpacity: 0.16, major: true, margin: false, pattern: "isometric", spacing: "medium" };
  m.shape("line", { x: 200, y: 400 }, { x: 200 + 4 * 34.64101615137754, y: 320 }, HOME, { width: 2 });
  m.shape("triangle", { x: 420, y: 160 }, { x: 560, y: 280 }, HOME, { color: "#333B61", fill: "#F7B5A6", width: 2 });
  m.curve([{ x: 80, y: 80 }, { x: 240, y: 60 }, { x: 360, y: 120 }], HOME, { width: 3 });
  m.text({ color: "#ffffff", fontSize: 22, height: 40, text: "Isometric", width: 200, x: 560, y: 420 });
  return m.board;
}

/**
 * A full page of handwriting at 100% zoom: about 50,000 points, the board
 * the size figures in docs/PLAN.md §4 are measured on.
 */
function handwritingPage(): FixtureBoard {
  const m = new Maker(113);
  const camera: Camera = { x: 37.3, y: -112.65, zoom: 1 };
  m.handwriting({ left: 60, lineHeight: 34, lines: 26, top: 80, width: 900, xh: 9 }, camera, { color: "#ffffff", width: 1.5 });
  // A few underlines and margin marks in a second colour.
  for (let i = 0; i < 6; i += 1) {
    const y = 90 + m.rng.int(0, 25) * 34;
    const x = 80 + m.rng.range(0, 500);
    m.curve([{ x, y }, { x: x + 120, y: y + 1.5 }, { x: x + 260, y: y - 1 }], camera, { color: "#e4572e", width: 2 });
  }
  return m.board;
}

/**
 * A board as the web app keeps it today (IndexedDB `boardSnapshot` +
 * `boardMeta`): UUID ids, no precision, pictures as data URLs. Phase 2
 * imports these.
 */
export function legacyBoard() {
  const rng = createRng(114);
  const device = rng.uuid();
  const other = rng.uuid();
  const camera: Camera = { x: -20.6, y: 14.2, zoom: 2 };
  const strokes = [0, 1, 2].map((row) => ({
    brush: "pen" as const,
    color: "#ffffff",
    geometry: {
      kind: "freehand" as const,
      points: captureFreehand(penStroke(rng, [{ x: 60, y: 80 + row * 50 }, { x: 200, y: 60 + row * 50 }, { x: 380, y: 90 + row * 50 }]), camera),
    },
    id: rng.uuid(),
    opacity: 1,
    width: 1.5,
  }));
  const square = {
    // The neon brush was removed before launch; the import reads it as pen.
    brush: "neon" as const,
    color: "#00a6a6",
    fill: "#FFDE59",
    geometry: { kind: "square" as const, side: 61.3, x: 210.05, y: 40.95 },
    id: rng.uuid(),
    opacity: 0.8,
    width: 3,
  };
  const dot = {
    brush: "pen" as const,
    color: "#e4572e",
    geometry: { kind: "freehand" as const, points: [{ x: 12.34, y: 56.78 }] },
    id: rng.uuid(),
    opacity: 1,
    width: 6,
  };
  const text = { color: "#ffffff", fontSize: 9, height: 40, id: rng.uuid(), text: "from before the binary format", width: 130, x: 30.3, y: 120.6 };
  const image = { height: 64, id: rng.uuid(), layer: "behind" as const, order: 0, src: dataUrl(FILES.photo), width: 96, x: 240, y: 120 };
  const all = [...strokes, square, dot];
  const records = [
    ...all.map((stroke, i) => ({ c: i + 1, id: stroke.id, k: "stroke" as const, oc: i + 1, op: device, p: device })),
    { c: 9, id: text.id, k: "text" as const, oc: 6, op: device, p: other },
    { c: 7, id: image.id, k: "image" as const, oc: 7, op: other, p: other },
    { c: 8, id: rng.uuid(), k: "stroke" as const, oc: 4, op: other, p: device, x: 1 as const },
  ];
  return {
    id: rng.uuid(),
    meta: { clock: 9, records },
    snapshot: { images: [image], strokes: all, texts: [text], version: 1 as const },
  };
}

export function sampleStickers(): Record<string, FixtureSticker> {
  return { "formula-card": cardSticker(), star: starSticker() };
}

/** Every sample board by file name (without `.json`). */
export function sampleBoards(): Record<string, FixtureBoard> {
  const stickers = sampleStickers();
  return {
    "custom-colours": customColours(),
    empty: { images: [], strokes: [], texts: [], version: 1 },
    "eraser-undo": eraserUndo(),
    extremes: extremes(),
    "handwriting-page": handwritingPage(),
    highlighter: highlighter(),
    "images-layers": imagesLayers(),
    "mixed-notes": mixedNotes(),
    "paper-isometric": paperIsometric(),
    "paper-lined": paperLined(),
    "pen-basics": penBasics(),
    shapes: shapes(),
    "stickers-placed": stickersPlaced([stickers.star, stickers["formula-card"]]),
    "text-latex": textLatex(),
  };
}
