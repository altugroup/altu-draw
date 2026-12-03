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
const cam = (x = 0, y = 0, zoom = 1) => ({ x, y, zoom });

const sample = board(
  [
    stroke("big", square(20, 20, 200), { fill: "#333B61" }),
    stroke("small", circle(120, 120, 40), { fill: "#e4572e", width: 4 }),
    stroke("ink", freehand([30, 30], [60, 80], [120, 60], [180, 140]), { width: 3 }),
    stroke("glow", line(40, 200, 300, 240), { brush: "neon", color: "#2563eb", opacity: 0.8, width: 10 }),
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
        name: "neon near the edge: the glow keeps it in view",
        input: { board: board([stroke("n", line(-60, 100, -30, 200), { brush: "neon", width: 20 }), stroke("p", line(-60, 100, -30, 200), { width: 20 })]), camera: cam(), grid: false, viewport: view },
      },
    ],
  },
  {
    fn: "scene.paintStrokeOverlay",
    cases: [
      { name: "nothing live", input: { camera: cam(), strokes: [], viewport: view } },
      { name: "one live stroke", input: { camera: cam(30, -20, 2), strokes: [stroke("live", freehand([0, 0], [10, 5], [20, 0]))], viewport: view } },
      { name: "two peers' strokes, one far outside the view", input: { camera: cam(), strokes: [stroke("p1", circle(100, 100, 30), { brush: "neon" }), stroke("p2", line(9000, 9000, 9100, 9100))], viewport: view } },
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
      ...EVERY_GEOMETRY.map(([name, geometry]) => ({ name: `neon: ${name}`, input: { scale: { dpr: 2, zoom: 1.5 }, stroke: stroke("s", geometry, { brush: "neon", color: "#2563eb", opacity: 0.7, width: 12 }) } })),
      { name: "pen with opacity", input: { scale: { dpr: 1, zoom: 1 }, stroke: stroke("s", line(0, 0, 100, 0), { color: "#e4572e", opacity: 0.35, width: 8 }) } },
      { name: "neon, thin, zoomed far out", input: { scale: { dpr: 2, zoom: 0.01 }, stroke: stroke("s", line(0, 0, 100, 0), { brush: "neon", width: 1 }) } },
      { name: "neon, thick, zoomed far in", input: { scale: { dpr: 3, zoom: 64 }, stroke: stroke("s", circle(0, 0, 4), { brush: "neon", width: 600 }) } },
      { name: "a filled stroke: drawStroke draws only the outline", input: { scale: { dpr: 2, zoom: 1 }, stroke: stroke("s", square(0, 0, 40), { fill: "#333B61" }) } },
      { name: "two-point freehand", input: { scale: { dpr: 2, zoom: 1 }, stroke: stroke("s", freehand([0, 0], [1, 1])) } },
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
    ],
  },
];
