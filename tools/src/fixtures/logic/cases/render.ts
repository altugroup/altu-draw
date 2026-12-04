// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  board,
  circle,
  EVERY_GEOMETRY,
  fileHash,
  freehand,
  image,
  line,
  polygon,
  rightTriangle,
  square,
  stroke,
  textBox,
  triangle,
  type Group,
} from "../samples.ts";

const view = { dpr: 2, height: 300, width: 400 };
/** A background (spec §13): the default with some fields changed. */
const paper = (patch: Record<string, unknown> = {}) => ({
  color: "#000000",
  grid: true,
  lineOpacity: 0.08,
  major: true,
  margin: false,
  pattern: "square",
  spacing: "medium",
  ...patch,
});
const cam = (x = 0, y = 0, zoom = 1) => ({ x, y, zoom });

const sample = board(
  [
    stroke("big", square(20, 20, 200), { fill: "#333B61" }),
    stroke("small", circle(120, 120, 40), { fill: "#e4572e", width: 4 }),
    stroke("ink", freehand([30, 30], [60, 80], [120, 60], [180, 140]), { width: 3 }),
    stroke("marker", line(40, 200, 300, 240), { brush: "highlighter", color: "#f5c542", opacity: 0.5, width: 16 }),
    stroke("away", circle(5000, 5000, 30)),
    stroke("tri", triangle(250, 40, 100, 80), { fill: "#ffffff", opacity: 0.5 }),
  ],
  [textBox("t", 10, 10, 200, 40, "text is drawn by the text layer, not here")],
  [image("under", 0, 0, 160, 120, "behind", 2), image("under0", 100, 50, 160, 120, "behind", 1), image("over", 200, 100, 100, 100, "front", 0)]
);

export const RENDER_GROUPS: Group[] = [
  {
    fn: "scene.sizeCanvas",
    cases: [
      { name: "dpr 2", input: { viewport: view } },
      { name: "dpr 1", input: { viewport: { dpr: 1, height: 768, width: 1024 } } },
      { name: "fractional dpr rounds", input: { viewport: { dpr: 1.5, height: 333, width: 517 } } },
      { name: "dpr 3", input: { viewport: { dpr: 3, height: 834, width: 1194 } } },
      { name: "empty view is at least 1 px", input: { viewport: { dpr: 2, height: 0, width: 0 } } },
    ],
  },
  {
    fn: "scene.paintBoardLayer",
    cases: [
      { name: "empty board, no grid", input: { board: board(), camera: cam(), grid: false, viewport: view } },
      { name: "empty board with the grid", input: { board: board(), camera: cam(), grid: true, viewport: view } },
      { name: "everything at once", input: { board: sample, camera: cam(), grid: false, viewport: view } },
      { name: "everything, panned and zoomed, grid on", input: { board: sample, camera: cam(-60, 25, 1.75), grid: true, viewport: view } },
      { name: "zoomed in so most ink is outside the view", input: { board: sample, camera: cam(-900, -900, 8), grid: false, viewport: view } },
      { name: "an image that has not loaded is skipped", input: { board: sample, camera: cam(), grid: false, notLoaded: [fileHash("under")], viewport: view } },
      { name: "dpr 1", input: { board: sample, camera: cam(10, 10, 0.5), grid: false, viewport: { dpr: 1, height: 300, width: 400 } } },
      {
        name: "fills: largest first, equal areas keep their order",
        input: {
          board: board([
            stroke("a", square(0, 0, 50), { fill: "#111111" }),
            stroke("b", square(10, 10, 100), { fill: "#222222" }),
            stroke("c", square(60, 60, 50), { fill: "#333333" }),
            stroke("d", polygon([0, 0], [300, 0], [300, 200], [0, 200]), { fill: "#444444" }),
            stroke("e", rightTriangle(0, 0, 100, 100), { fill: "#555555" }),
          ]),
          camera: cam(),
          grid: false,
          viewport: view,
        },
      },
      {
        name: "highlighter beneath pen ink drawn before and after it, above fills",
        input: {
          board: board([
            stroke("pen1", freehand([20, 40], [120, 60], [220, 40]), { width: 2 }),
            stroke("hl1", line(10, 50, 230, 50), { brush: "highlighter", color: "#f5c542", opacity: 0.5, width: 16 }),
            stroke("box", square(150, 100, 80), { fill: "#333B61" }),
            stroke("pen2", line(10, 140, 300, 140), { color: "#2563eb", width: 3 }),
            stroke("hl2", freehand([20, 140], [160, 150], [300, 135]), { brush: "highlighter", color: "#7ac943", opacity: 0.4, width: 22 }),
          ]),
          camera: cam(),
          grid: false,
          viewport: view,
        },
      },
      {
        name: "light paper: its colour, black lines, white ink and fills shown near-black, other colours as stored",
        input: {
          board: {
            ...board([
              stroke("white", freehand([20, 40], [120, 60], [220, 40]), { width: 2 }),
              stroke("upper", line(10, 80, 200, 80), { color: "#FFFFFF", width: 3 }),
              stroke("filled", square(150, 100, 80), { color: "#2563eb", fill: "#ffffff" }),
              stroke("hl", line(10, 140, 300, 140), { brush: "highlighter", color: "#f5c542", opacity: 0.5, width: 16 }),
            ]),
            background: paper({ color: "#f6f0e1", margin: true, pattern: "lined" }),
          },
          camera: cam(),
          grid: true,
          viewport: view,
        },
      },
      {
        name: "navy paper, grid off by the view: the colour only",
        input: { board: { ...board([stroke("w", line(10, 10, 100, 10))]), background: paper({ color: "#333B61", pattern: "dot" }) }, camera: cam(), grid: false, viewport: view },
      },
      {
        name: "blank paper (the board's grid is off) even when the view shows the grid",
        input: { board: { ...board(), background: paper({ color: "#ffffff", grid: false }) }, camera: cam(), grid: true, viewport: view },
      },
      {
        name: "highlighter near the edge: half its width keeps it in view",
        input: { board: board([stroke("h", line(-12, 100, -6, 200), { brush: "highlighter", width: 20 }), stroke("p", line(-12, 100, -6, 200), { width: 20 })]), camera: cam(), grid: false, viewport: view },
      },
    ],
  },
  {
    fn: "scene.paintStrokeOverlay",
    cases: [
      { name: "nothing live", input: { camera: cam(), strokes: [], viewport: view } },
      { name: "a highlighter stroke being drawn: on the overlay, above the ink", input: { camera: cam(), strokes: [stroke("live", freehand([10, 50], [120, 55], [230, 48]), { brush: "highlighter", color: "#f5c542", opacity: 0.5, width: 16 })], viewport: view } },
      { name: "one live stroke", input: { camera: cam(30, -20, 2), strokes: [stroke("live", freehand([0, 0], [10, 5], [20, 0]))], viewport: view } },
      { name: "two peers' strokes, one far outside the view", input: { camera: cam(), strokes: [stroke("p1", circle(100, 100, 30), { width: 4 }), stroke("p2", line(9000, 9000, 9100, 9100))], viewport: view } },
      { name: "on light paper: white ink shown near-black while it is drawn", input: { camera: cam(), light: true, strokes: [stroke("live", freehand([0, 0], [10, 5], [20, 0])), stroke("blue", line(0, 20, 40, 20), { color: "#2563eb" })], viewport: view } },
    ],
  },
  {
    fn: "scene.paintFrontImages",
    cases: [
      { name: "no images", input: { board: board(), camera: cam(), viewport: view } },
      { name: "only front images, in order", input: { board: board([], [], [image("b", 50, 50, 80, 60, "front", 5), image("a", 0, 0, 80, 60, "front", 1), image("under", 10, 10, 50, 50, "behind", 9)]), camera: cam(15, 5, 1.25), viewport: view } },
      { name: "one not loaded", input: { board: board([], [], [image("a", 0, 0, 80, 60, "front", 1), image("b", 50, 50, 80, 60, "front", 2)]), camera: cam(), notLoaded: [fileHash("a")], viewport: view } },
    ],
  },
  {
    fn: "strokes.drawStroke",
    cases: [
      ...EVERY_GEOMETRY.map(([name, geometry]) => ({ name: `pen: ${name}`, input: { scale: { dpr: 2, zoom: 1 }, stroke: stroke("s", geometry, { width: 3 }) } })),
      ...EVERY_GEOMETRY.map(([name, geometry]) => ({ name: `highlighter: ${name}`, input: { scale: { dpr: 2, zoom: 1.5 }, stroke: stroke("s", geometry, { brush: "highlighter", color: "#f5c542", opacity: 0.5, width: 16 }) } })),
      { name: "pen with opacity", input: { scale: { dpr: 1, zoom: 1 }, stroke: stroke("s", line(0, 0, 100, 0), { color: "#e4572e", opacity: 0.35, width: 8 }) } },
      { name: "highlighter, thin, zoomed far out: at least 1 screen px", input: { scale: { dpr: 2, zoom: 0.01 }, stroke: stroke("s", line(0, 0, 100, 0), { brush: "highlighter", width: 1 }) } },
      { name: "highlighter, thick, zoomed far in", input: { scale: { dpr: 3, zoom: 64 }, stroke: stroke("s", circle(0, 0, 4), { brush: "highlighter", width: 600 }) } },
      { name: "a filled stroke: drawStroke draws only the outline", input: { scale: { dpr: 2, zoom: 1 }, stroke: stroke("s", square(0, 0, 40), { fill: "#333B61" }) } },
      { name: "two-point freehand", input: { scale: { dpr: 2, zoom: 1 }, stroke: stroke("s", freehand([0, 0], [1, 1])) } },
    ],
  },
  {
    fn: "strokes.inkPaintOrder",
    cases: [
      { name: "no strokes", input: { strokes: [] } },
      { name: "pen only: unchanged", input: { strokes: [stroke("a", line(0, 0, 1, 1)), stroke("b", line(0, 0, 2, 2))] } },
      { name: "highlighter only: unchanged", input: { strokes: [stroke("a", line(0, 0, 1, 1), { brush: "highlighter" }), stroke("b", line(0, 0, 2, 2), { brush: "highlighter" })] } },
      {
        name: "mixed: highlighters first, each group in creation order",
        input: {
          strokes: [
            stroke("p1", line(0, 0, 1, 1)),
            stroke("h1", line(0, 0, 1, 1), { brush: "highlighter" }),
            stroke("p2", line(0, 0, 1, 1)),
            stroke("h2", line(0, 0, 1, 1), { brush: "highlighter" }),
            stroke("p3", line(0, 0, 1, 1), { fill: "#333B61" }),
            stroke("h3", line(0, 0, 1, 1), { brush: "highlighter" }),
          ],
        },
      },
    ],
  },
  {
    fn: "strokes.drawFill",
    cases: [
      ...EVERY_GEOMETRY.map(([name, geometry]) => ({ name: `fill: ${name}`, input: { stroke: stroke("s", geometry, { fill: "#333B61", opacity: 0.5 }) } })),
      { name: "no fill colour", input: { stroke: stroke("s", square(0, 0, 40)) } },
    ],
  },
  {
    fn: "grid.drawGrid",
    cases: [
      { name: "100%", input: { camera: cam(), height: 300, width: 400 } },
      { name: "panned by a fraction", input: { camera: cam(13.5, -7.25, 1), height: 300, width: 400 } },
      { name: "zoom 2.5", input: { camera: cam(-100, 40, 2.5), height: 300, width: 400 } },
      { name: "zoom 0.3", input: { camera: cam(50, 50, 0.3), height: 300, width: 400 } },
      { name: "zoom 0.02: coarse levels only", input: { camera: cam(200, 150, 0.02), height: 300, width: 400 } },
      { name: "zoom 40", input: { camera: cam(-4000, -4000, 40), height: 300, width: 400 } },
      { name: "minimum zoom", input: { camera: cam(0, 0, 0.001), height: 200, width: 200 } },
      { name: "maximum zoom", input: { camera: cam(0, 0, 1024), height: 200, width: 200 } },
      { name: "default background given: the same as none", input: { background: paper(), camera: cam(13.5, -7.25, 1), height: 300, width: 400 } },
      { name: "square, small spacing, faint", input: { background: paper({ lineOpacity: 0.04, spacing: "small" }), camera: cam(5, 3, 1), height: 200, width: 300 } },
      { name: "square, large spacing, no major lines", input: { background: paper({ major: false, spacing: "large" }), camera: cam(-30, 10, 1.5), height: 200, width: 300 } },
      { name: "square on white: black lines", input: { background: paper({ color: "#ffffff" }), camera: cam(), height: 200, width: 300 } },
      { name: "blank: nothing", input: { background: paper({ grid: false }), camera: cam(), height: 200, width: 300 } },
      { name: "dots", input: { background: paper({ pattern: "dot" }), camera: cam(7, -3, 1), height: 130, width: 170 } },
      { name: "dots zoomed out: minor dots hidden under 12 px", input: { background: paper({ pattern: "dot", spacing: "small" }), camera: cam(0, 0, 0.5), height: 150, width: 210 } },
      { name: "lined with a margin", input: { background: paper({ margin: true, pattern: "lined" }), camera: cam(0, 4.5, 1), height: 200, width: 300 } },
      { name: "lined, margin out of view, major ignored", input: { background: paper({ margin: true, pattern: "lined", spacing: "large" }), camera: cam(-500, 0, 1), height: 200, width: 300 } },
      { name: "lined on cream, no margin", input: { background: paper({ color: "#f6f0e1", pattern: "lined", spacing: "small" }), camera: cam(0, 0, 2), height: 200, width: 300 } },
      { name: "graph paper at 100%: fine lines hidden, every 5 and 10", input: { background: paper({ pattern: "graph" }), camera: cam(3, 3, 1), height: 200, width: 300 } },
      { name: "graph paper at 250%", input: { background: paper({ pattern: "graph" }), camera: cam(-12.5, 40, 2.5), height: 200, width: 300 } },
      { name: "graph, strong lines capped at 1", input: { background: paper({ lineOpacity: 0.45, pattern: "graph", spacing: "large" }), camera: cam(0, 0, 1), height: 200, width: 300 } },
      { name: "isometric", input: { background: paper({ pattern: "isometric" }), camera: cam(), height: 200, width: 300 } },
      { name: "isometric, panned and zoomed, no major", input: { background: paper({ major: false, pattern: "isometric", spacing: "small" }), camera: cam(-71.3, 22.9, 1.37), height: 200, width: 300 } },
      { name: "isometric zoomed out: only every 5th", input: { background: paper({ pattern: "isometric" }), camera: cam(40, 40, 0.15), height: 200, width: 300 } },
    ],
  },
];
