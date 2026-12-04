// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  board,
  circle,
  drawnArc,
  drawnPath,
  freehand,
  image,
  line,
  pt,
  Rng,
  square,
  stroke,
  textBox,
  type Case,
  type Group,
} from "../samples.ts";

const NAN = Number.NaN;

// ── Hold-to-snap recognition ───────────────────────────────────────────

const snapCases = (): Case[] => {
  const r = new Rng("shapeSnap.recognizeShape");
  const loopOf = (corners: [number, number][]) => [...corners, corners[0]].map(([x, y]) => pt(x, y));
  const turn = (points: { x: number; y: number }[], degrees: number, cx = 0, cy = 0) => {
    const a = (degrees * Math.PI) / 180;
    return points.map((p) =>
      pt(
        Math.round((cx + (p.x - cx) * Math.cos(a) - (p.y - cy) * Math.sin(a)) * 1e6) / 1e6,
        Math.round((cy + (p.x - cx) * Math.sin(a) + (p.y - cy) * Math.cos(a)) * 1e6) / 1e6
      )
    );
  };
  const rectLoop = loopOf([[0, 0], [200, 0], [200, 120], [0, 120]]);
  const squareLoop = loopOf([[0, 0], [150, 0], [150, 150], [0, 150]]);
  const triLoop = loopOf([[0, 0], [200, 0], [60, 160]]);
  const equilateral = loopOf([[0, 0], [200, 0], [100, 173.205081]]);
  return [
    { name: "fewer than three points", input: { minSize: 24, rawPoints: [pt(0, 0), pt(100, 0)] } },
    { name: "shorter than the minimum size", input: { minSize: 24, rawPoints: [pt(0, 0), pt(5, 0), pt(10, 0), pt(15, 0)] } },
    { name: "all points the same", input: { minSize: 24, rawPoints: [pt(5, 5), pt(5, 5), pt(5, 5), pt(5, 5)] } },

    { name: "straight line, exact", input: { minSize: 24, rawPoints: drawnPath(null, [pt(0, 0), pt(300, 120)], 20) } },
    { name: "straight line, wobbly", input: { minSize: 24, rawPoints: drawnPath(r, [pt(-50, 80), pt(240, -30)], 30, 3) } },
    { name: "vertical line drawn upwards", input: { minSize: 24, rawPoints: drawnPath(r, [pt(10, 200), pt(12, -100)], 25, 1.5) } },
    { name: "line with samples piled up at the end (the hold)", input: { minSize: 24, rawPoints: [...drawnPath(null, [pt(0, 0), pt(200, 0)], 10), ...Array.from({ length: 30 }, (_, i) => pt(200 + (i % 3) * 0.1, (i % 2) * 0.1))] } },
    { name: "gentle arc that still reads as a line", input: { minSize: 24, rawPoints: drawnArc(null, pt(0, 0), 600, -0.15, 0.3, 30) } },
    { name: "an L is not a line", input: { minSize: 24, rawPoints: drawnPath(null, [pt(0, 0), pt(200, 0), pt(200, 150)], 15) } },
    { name: "a V is nothing", input: { minSize: 24, rawPoints: drawnPath(null, [pt(0, 0), pt(100, 200), pt(200, 0)], 15) } },

    { name: "circle, exact, closed", input: { minSize: 24, rawPoints: drawnArc(null, pt(100, 100), 80, 0, Math.PI * 2, 48) } },
    { name: "circle, wobbly, counter-clockwise", input: { minSize: 24, rawPoints: drawnArc(r, pt(-40, 20), 120, 1, -Math.PI * 2, 60, 4) } },
    { name: "circle with overshoot (1.15 turns)", input: { minSize: 24, rawPoints: drawnArc(r, pt(0, 0), 60, 0.5, Math.PI * 2.3, 60, 1.5) } },
    { name: "circle not quite closed (0.9 of a turn)", input: { minSize: 24, rawPoints: drawnArc(null, pt(0, 0), 90, 0, Math.PI * 1.8, 50) } },
    { name: "a C (half turn) stays as drawn", input: { minSize: 24, rawPoints: drawnArc(null, pt(0, 0), 90, 0.4, Math.PI, 40) } },
    { name: "ellipse 2:1 is not a circle", input: { minSize: 24, rawPoints: drawnArc(null, pt(0, 0), 100, 0, Math.PI * 2, 48).map((p) => pt(p.x, Math.round(p.y * 0.5 * 1e6) / 1e6)) } },
    { name: "circle smaller than 1.5 × the minimum size", input: { minSize: 60, rawPoints: drawnArc(null, pt(0, 0), 40, 0, Math.PI * 2, 40) } },
    { name: "tiny circle at high zoom (minSize 0.1)", input: { minSize: 0.1, rawPoints: drawnArc(null, pt(5, 5), 0.5, 0, Math.PI * 2, 40) } },

    { name: "rectangle, exact, clockwise from a corner", input: { minSize: 24, rawPoints: drawnPath(null, rectLoop, 12) } },
    { name: "rectangle, wobbly", input: { minSize: 24, rawPoints: drawnPath(r, rectLoop, 14, 2.5) } },
    { name: "rectangle drawn the other way round", input: { minSize: 24, rawPoints: drawnPath(null, [...rectLoop].reverse(), 12) } },
    { name: "rectangle started mid-side", input: { minSize: 24, rawPoints: drawnPath(null, [pt(100, 0), pt(200, 0), pt(200, 120), pt(0, 120), pt(0, 0), pt(100, 0)], 10) } },
    { name: "rectangle tilted 5° snaps level", input: { minSize: 24, rawPoints: drawnPath(null, turn(rectLoop, 5, 100, 60), 12) } },
    { name: "rectangle tilted 30° keeps its tilt", input: { minSize: 24, rawPoints: drawnPath(null, turn(rectLoop, 30, 100, 60), 12) } },
    { name: "near-square becomes a square", input: { minSize: 24, rawPoints: drawnPath(null, loopOf([[0, 0], [150, 0], [150, 140], [0, 140]]), 12) } },
    { name: "square, wobbly, tilted 45°", input: { minSize: 24, rawPoints: drawnPath(r, turn(squareLoop, 45, 75, 75), 12, 2) } },
    { name: "rectangle left open by a small gap", input: { minSize: 24, rawPoints: drawnPath(null, [pt(0, 0), pt(200, 0), pt(200, 120), pt(0, 120), pt(0, 20)], 12) } },
    { name: "rectangle left open by a wide gap is nothing", input: { minSize: 24, rawPoints: drawnPath(null, [pt(0, 0), pt(200, 0), pt(200, 120), pt(0, 120), pt(0, 100)], 12) } },
    { name: "trapezoid becomes the best rectangle", input: { minSize: 24, rawPoints: drawnPath(null, loopOf([[0, 0], [200, 0], [170, 110], [30, 110]]), 12) } },

    { name: "triangle, exact", input: { minSize: 24, rawPoints: drawnPath(null, triLoop, 14) } },
    { name: "triangle, wobbly", input: { minSize: 24, rawPoints: drawnPath(r, triLoop, 16, 2) } },
    { name: "near-equilateral triangle is straightened", input: { minSize: 24, rawPoints: drawnPath(null, loopOf([[0, 0], [200, 0], [104, 168]]), 14) } },
    { name: "equilateral triangle, apex up, counter-clockwise", input: { minSize: 24, rawPoints: drawnPath(null, [...equilateral].reverse(), 14) } },
    { name: "equilateral triangle rotated 20° keeps its rotation", input: { minSize: 24, rawPoints: drawnPath(null, turn(equilateral, 20, 100, 58), 14) } },

    { name: "pentagon reads as a circle", input: { minSize: 24, rawPoints: drawnPath(null, loopOf([[100, 0], [195, 69], [159, 181], [41, 181], [5, 69]]), 10) } },
    { name: "scribble", input: { minSize: 24, rawPoints: [pt(0, 0), pt(40, 60), pt(80, -20), pt(120, 70), pt(160, -30), pt(200, 50), pt(150, 90), pt(60, 20)] } },
    { name: "handwritten S", input: { minSize: 24, rawPoints: [...drawnArc(null, pt(0, 0), 40, -0.3, -Math.PI * 1.2, 20), ...drawnArc(null, pt(0, 80), 40, -Math.PI / 2 - 0.3, Math.PI * 1.2, 20)] } },
    { name: "big shape with a big minimum size (zoomed far out)", input: { minSize: 24000, rawPoints: drawnPath(null, loopOf([[0, 0], [200000, 0], [200000, 120000], [0, 120000]]), 12) } },
    { name: "shape at large negative coordinates", input: { minSize: 24, rawPoints: drawnArc(null, pt(-90000, -45000), 150, 0, Math.PI * 2, 50) } },
  ];
};

const snap: Group[] = [
  { fn: "shapeSnap.constants", cases: [{ name: "values", input: {} }] },
  { fn: "shapeSnap.recognizeShape", cases: snapCases() },
  {
    fn: "holdToSnap.snapMinSize",
    cases: [1, 0.25, 4, 0.001, 1024].map((zoom) => ({ name: `zoom ${zoom}`, input: { zoom } })),
  },
  {
    fn: "holdToSnap.isStartHold",
    cases: [
      { name: "no points", input: { points: [], zoom: 1 } },
      { name: "one point (held still)", input: { points: [pt(10, 10)], zoom: 1 } },
      { name: "jitter within 6 px", input: { points: [pt(10, 10), pt(12, 11), pt(9, 7), pt(14, 13), pt(10.5, 10)], zoom: 1 } },
      { name: "exactly 6 px away counts", input: { points: [pt(10, 10), pt(16, 10)], zoom: 1 } },
      { name: "just over 6 px", input: { points: [pt(10, 10), pt(16.01, 10)], zoom: 1 } },
      { name: "moved away and returned", input: { points: [pt(10, 10), pt(30, 10), pt(11, 10)], zoom: 1 } },
      { name: "a drawn stroke", input: { points: [pt(0, 0), pt(10, 4), pt(25, 9), pt(40, 15)], zoom: 1 } },
      { name: "zoom 4: 1.5 units is 6 px", input: { points: [pt(0, 0), pt(1.5, 0), pt(-1, 1)], zoom: 4 } },
      { name: "zoom 4: 2 units is 8 px", input: { points: [pt(0, 0), pt(2, 0)], zoom: 4 } },
      { name: "zoom 0.25: 20 units is 5 px", input: { points: [pt(0, 0), pt(20, 0), pt(0, -20)], zoom: 0.25 } },
      { name: "zoom 0.25: 30 units is 7.5 px", input: { points: [pt(0, 0), pt(30, 0)], zoom: 0.25 } },
    ],
  },
];

// ── Text ───────────────────────────────────────────────────────────────

const box = textBox("t", 100, 50, 260, 80);

const text: Group[] = [
  { fn: "text.constants", cases: [{ name: "values", input: {} }] },
  { fn: "text.fontSizePx", cases: [1, 1.5, 4.5, 4.75, 12, 600].map((size) => ({ name: `size ${size}`, input: { size } })) },
  {
    fn: "text.newTextBox",
    cases: [
      { name: "at 100%", input: { at: pt(40, 60), color: "#ffffff", size: 1.5, zoom: 1 } },
      { name: "zoomed in: smaller in board units", input: { at: pt(-12.5, 7), color: "#e4572e", size: 10, zoom: 4 } },
      { name: "zoomed out", input: { at: pt(0, 0), color: "#333B61", size: 3, zoom: 0.125 } },
    ],
  },
  {
    fn: "text.isBlankText",
    cases: ["", "   ", "\n\t ", "a", " a ", " ", "​"].map((value, index) => ({
      name: `text ${index + 1}: ${JSON.stringify(value)}`,
      input: { box: textBox("t", 0, 0, 10, 10, value) },
    })),
  },
  {
    fn: "text.resizeBox",
    cases: [
      ...(["nw", "ne", "se", "sw"] as const).flatMap((corner) => [
        { name: `${corner}: grow`, input: { corner, dx: corner.includes("w") ? -40 : 40, dy: corner.includes("n") ? -25 : 25, minHeight: 44, minWidth: 130, start: box } },
        { name: `${corner}: shrink`, input: { corner, dx: corner.includes("w") ? 30 : -30, dy: corner.includes("n") ? 10 : -10, minHeight: 44, minWidth: 130, start: box } },
        { name: `${corner}: shrink past the minimum`, input: { corner, dx: corner.includes("w") ? 500 : -500, dy: corner.includes("n") ? 500 : -500, minHeight: 44, minWidth: 130, start: box } },
      ]),
      { name: "no movement", input: { corner: "se", dx: 0, dy: 0, minHeight: 44, minWidth: 130, start: box } },
      { name: "box already below the minimum grows to it", input: { corner: "se", dx: 0, dy: 0, minHeight: 44, minWidth: 130, start: textBox("t", 0, 0, 50, 20) } },
    ],
  },
  {
    fn: "text.splitLatex",
    cases: [
      "",
      "plain text",
      "$x^2$",
      "a $x$ b",
      "$$\\int_0^1 x\\,dx$$",
      "inline \\(a+b\\) and display \\[c\\]",
      "$$a$$$b$",
      "price \\$5 and \\$6",
      "escaped backslash \\\\$x$",
      "unclosed $x + 1",
      "unclosed $$x$",
      "$a$ then unclosed \\(b",
      "$$",
      "$$$$",
      "$ $",
      "$a\\$b$",
      "\\[x\\) y \\]",
      "line one\n$y$\nline three",
      "$x$$y$",
      "é $α$ 😀 $β$",
      "\\(a\\)\\(b\\)",
      "a \\) b",
    ].map((source, index) => ({ name: `source ${index + 1}: ${JSON.stringify(source)}`, input: { source } })),
  },
  {
    fn: "text.hasLatex",
    cases: ["", "no math", "$x$", "\\$5", "unclosed $x", "\\[a\\]"].map((source, index) => ({
      name: `source ${index + 1}: ${JSON.stringify(source)}`,
      input: { source },
    })),
  },
];

// ── Tools ──────────────────────────────────────────────────────────────

const tools: Group[] = [
  { fn: "tools.constants", cases: [{ name: "values", input: {} }] },
  { fn: "uiState.initialUiState", cases: [{ name: "values", input: {} }] },
  {
    fn: "uiState.styleSlotFor",
    cases: (["draw", "select", "fill", "text"] as const).flatMap((tool) =>
      (["pen", "highlighter", "eraser"] as const).map((brush) => ({ name: `${tool}, ${brush}`, input: { brush, tool } }))
    ),
  },
  {
    fn: "uiState.switchStyleSlot",
    cases: ((): Case[] => {
      const slots = { default: { color: "#ffffff", opacity: 1, size: 1.5 }, highlighter: { color: "#f5c542", opacity: 0.5, size: 16 } };
      const at = (tool: string, brush: string, color: string, size: number, opacity: number) => ({ brush, color, opacity, size, styleSlots: slots, tool });
      return [
        { name: "pen → highlighter: saves the default slot, loads the highlighter's", input: { patch: { brush: "highlighter", tool: "draw" }, state: at("draw", "pen", "#2563eb", 4, 0.8) } },
        { name: "highlighter → pen: saves the highlighter slot, loads the default's", input: { patch: { brush: "pen", tool: "draw" }, state: at("draw", "highlighter", "#7ac943", 30, 0.35) } },
        { name: "highlighter → eraser", input: { patch: { brush: "eraser", tool: "draw" }, state: at("draw", "highlighter", "#7ac943", 30, 0.35) } },
        { name: "highlighter → text tool (brush kept)", input: { patch: { tool: "text" }, state: at("draw", "highlighter", "#7ac943", 30, 0.35) } },
        { name: "select with the highlighter chosen → draw: loads the highlighter slot", input: { patch: { tool: "draw" }, state: at("select", "highlighter", "#e4572e", 2, 1) } },
        { name: "pen → eraser: same slot, the patch only", input: { patch: { brush: "eraser", tool: "draw" }, state: at("draw", "pen", "#2563eb", 4, 0.8) } },
        { name: "pen → fill: same slot", input: { patch: { tool: "fill" }, state: at("draw", "pen", "#2563eb", 4, 0.8) } },
        { name: "highlighter → highlighter: same slot", input: { patch: { brush: "highlighter", tool: "draw" }, state: at("draw", "highlighter", "#7ac943", 30, 0.35) } },
        { name: "text → select: same slot", input: { patch: { tool: "select" }, state: at("text", "highlighter", "#ffffff", 1.5, 1) } },
      ];
    })(),
  },
  { fn: "tools.clampSize", cases: [-5, 0, 0.99, 1, 1.5, 600, 600.5, 1e6].map((size) => ({ name: `size ${size}`, input: { size } })) },
  { fn: "tools.clampOpacity", cases: [-1, 0, 0.049, 0.05, 0.5, 1, 1.01].map((opacity) => ({ name: `opacity ${opacity}`, input: { opacity } })) },
  {
    fn: "tools.sizeStep",
    cases: [1, 3.5, 4, 19, 20, 59, 60, 199, 200, 600].flatMap((size) =>
      [false, true].map((shift) => ({ name: `size ${size}${shift ? " with Shift" : ""}`, input: { shift, size } }))
    ),
  },
  {
    fn: "tools.sizeAfterWheel",
    cases: [
      { name: "wheel down grows", input: { deltaY: 120, shift: false, size: 1.5 } },
      { name: "wheel up shrinks", input: { deltaY: -120, shift: false, size: 1.5 } },
      { name: "no vertical movement", input: { deltaY: 0, shift: true, size: 10 } },
      { name: "stops at the minimum", input: { deltaY: -1, shift: true, size: 1 } },
      { name: "stops at the maximum", input: { deltaY: 1, shift: true, size: 596 } },
      { name: "step changes at 4", input: { deltaY: 3, shift: false, size: 3.5 } },
      { name: "step taken from the size before the change", input: { deltaY: -3, shift: false, size: 4 } },
      { name: "Shift doubles the step", input: { deltaY: 50, shift: true, size: 20 } },
    ],
  },
  {
    fn: "tools.eraserRadiusPx",
    cases: [
      { name: "small brush: the 6 px floor", input: { size: 1.5, zoom: 1 } },
      { name: "exactly 12 px across", input: { size: 12, zoom: 1 } },
      { name: "big brush", input: { size: 40, zoom: 1 } },
      { name: "zoomed in", input: { size: 4, zoom: 8 } },
      { name: "zoomed far out: the floor again", input: { size: 600, zoom: 0.001 } },
    ],
  },
];

// ── Validation ─────────────────────────────────────────────────────────

const goodStroke = stroke("s", line(0, 0, 1, 1));
const goodText = textBox("t", 0, 0, 10, 10);
const goodImage = image("i", 0, 0, 10, 10);

const geometryValues: [string, unknown][] = [
  ["null", null],
  ["a string", "line"],
  ["an array", []],
  ["no kind", { points: [pt(0, 0)] }],
  ["unknown kind", { kind: "ellipse" }],
  ["freehand, one point", freehand([0, 0])],
  ["freehand, no points", { kind: "freehand", points: [] }],
  ["freehand, a bad point", { kind: "freehand", points: [pt(0, 0), { x: 1 }] }],
  ["freehand, NaN coordinate", { kind: "freehand", points: [pt(0, NAN)] }],
  ["polygon, two points", { kind: "polygon", points: [pt(0, 0), pt(1, 1)] }],
  ["polygon, three points", { kind: "polygon", points: [pt(0, 0), pt(1, 1), pt(0, 0)] }],
  ["line", line(0, 0, 0, 0)],
  ["line without to", { from: pt(0, 0), kind: "line" }],
  ["square", square(0, 0, 1)],
  ["square, side 0", square(0, 0, 0)],
  ["square, negative side", square(0, 0, -4)],
  ["circle", circle(0, 0, 0.001)],
  ["circle, r 0", circle(0, 0, 0)],
  ["circle, r Infinity", circle(0, 0, Infinity)],
  ["triangle", { h: 1, kind: "triangle", w: 1, x: 0, y: 0 }],
  ["triangle, w 0", { h: 1, kind: "triangle", w: 0, x: 0, y: 0 }],
  ["rightTriangle, zero size is allowed", { kind: "rightTriangle", x0: 0, x1: 0, y0: 0, y1: 0 }],
  ["rightTriangle, a string coordinate", { kind: "rightTriangle", x0: "0", x1: 0, y0: 0, y1: 0 }],
];

const validate: Group[] = [
  { fn: "types.constants", cases: [{ name: "values", input: {} }] },
  { fn: "validate.isGeometry", cases: geometryValues.map(([name, value]) => ({ name, input: { value } })) },
  {
    fn: "validate.isStroke",
    cases: [
      { name: "valid", input: { value: goodStroke } },
      { name: "valid with fill", input: { value: { ...goodStroke, fill: "#fff" } } },
      { name: "highlighter", input: { value: { ...goodStroke, brush: "highlighter" } } },
      { name: "neon is not a brush (removed before launch)", input: { value: { ...goodStroke, brush: "neon" } } },
      { name: "with a precision", input: { value: { ...goodStroke, precision: 4 } } },
      { name: "precision 24 is the upper limit", input: { value: { ...goodStroke, precision: 24 } } },
      { name: "precision -16 is the lower limit", input: { value: { ...goodStroke, precision: -16 } } },
      { name: "precision 25", input: { value: { ...goodStroke, precision: 25 } } },
      { name: "precision -17", input: { value: { ...goodStroke, precision: -17 } } },
      { name: "fractional precision", input: { value: { ...goodStroke, precision: 2.5 } } },
      { name: "eraser is not a stored brush", input: { value: { ...goodStroke, brush: "eraser" } } },
      { name: "width 0", input: { value: { ...goodStroke, width: 0 } } },
      { name: "opacity out of range is still valid", input: { value: { ...goodStroke, opacity: 7 } } },
      { name: "fill null", input: { value: { ...goodStroke, fill: null } } },
      { name: "numeric id", input: { value: { ...goodStroke, id: 5 } } },
      { name: "bad geometry", input: { value: { ...goodStroke, geometry: circle(0, 0, 0) } } },
      { name: "missing colour", input: { value: { brush: "pen", geometry: line(0, 0, 1, 1), id: "s", opacity: 1, width: 2 } } },
      { name: "extra fields are fine", input: { value: { ...goodStroke, pressure: [1, 2] } } },
      { name: "not an object", input: { value: 12 } },
    ],
  },
  {
    fn: "validate.isTextBox",
    cases: [
      { name: "valid", input: { value: goodText } },
      { name: "empty text", input: { value: { ...goodText, text: "" } } },
      { name: "negative size is still valid", input: { value: { ...goodText, width: -5 } } },
      { name: "missing fontSize", input: { value: { color: "#fff", height: 1, id: "t", text: "", width: 1, x: 0, y: 0 } } },
      { name: "NaN x", input: { value: { ...goodText, x: NAN } } },
      { name: "null", input: { value: null } },
    ],
  },
  {
    fn: "validate.isBoardImage",
    cases: [
      { name: "valid", input: { value: goodImage } },
      { name: "front", input: { value: { ...goodImage, layer: "front" } } },
      { name: "unknown layer", input: { value: { ...goodImage, layer: "middle" } } },
      { name: "order as a string", input: { value: { ...goodImage, order: "1" } } },
      { name: "missing file", input: { value: { height: 1, id: "i", layer: "front", order: 0, width: 1, x: 0, y: 0 } } },
      { name: "file hash too short", input: { value: { ...image("i", 0, 0, 1, 1), file: { format: "png", hash: "abc", height: 1, width: 1 } } } },
      { name: "file of another format", input: { value: { ...image("i", 0, 0, 1, 1), file: { format: "gif", hash: "0".repeat(64), height: 1, width: 1 } } } },
    ],
  },
  {
    fn: "validate.isFileRef",
    cases: [
      { name: "jpeg", input: { value: { format: "jpeg", hash: "0f".repeat(32), height: 600, width: 800 } } },
      { name: "png", input: { value: { format: "png", hash: "0f".repeat(32), height: 1, width: 1 } } },
      { name: "upper-case hash", input: { value: { format: "png", hash: "0F".repeat(32), height: 1, width: 1 } } },
      { name: "63 characters", input: { value: { format: "png", hash: "0".repeat(63), height: 1, width: 1 } } },
      { name: "webp", input: { value: { format: "webp", hash: "0".repeat(64), height: 1, width: 1 } } },
      { name: "zero width", input: { value: { format: "png", hash: "0".repeat(64), height: 1, width: 0 } } },
      { name: "fractional height", input: { value: { format: "png", hash: "0".repeat(64), height: 1.5, width: 1 } } },
      { name: "a string", input: { value: "0".repeat(64) } },
    ],
  },
  {
    fn: "validate.isItemOfKind",
    cases: [
      { name: "stroke as stroke", input: { kind: "stroke", value: goodStroke } },
      { name: "stroke as text", input: { kind: "text", value: goodStroke } },
      { name: "text as text", input: { kind: "text", value: goodText } },
      { name: "image as image", input: { kind: "image", value: goodImage } },
      { name: "text as image", input: { kind: "image", value: goodText } },
    ],
  },
  {
    fn: "validate.normalizeBoard",
    cases: [
      { name: "null", input: { raw: null } },
      { name: "a string", input: { raw: "board" } },
      { name: "empty object", input: { raw: {} } },
      { name: "valid board", input: { raw: board([goodStroke], [goodText], [goodImage]) } },
      { name: "wrong version is replaced", input: { raw: { ...board([goodStroke]), version: 7 } } },
      {
        name: "invalid items are dropped one by one",
        input: {
          raw: {
            images: [goodImage, { ...goodImage, layer: "x" }, null],
            strokes: [goodStroke, { ...goodStroke, id: "bad", width: -1 }, "junk", { ...goodStroke, id: "s2" }],
            texts: [{ ...goodText, text: 5 }, goodText],
          },
        },
      },
      { name: "collections that are not arrays", input: { raw: { images: "none", strokes: { 0: goodStroke }, texts: null } } },
      { name: "unknown fields on items are kept", input: { raw: board([{ ...goodStroke, legacy: true }]) } },
    ],
  },
];

// ── Imports ────────────────────────────────────────────────────────────

const pages = (count: number) =>
  Array.from({ length: count }, (_, index) => ({ height: [1100, 800, 1600, 600][index % 4], width: [850, 1200, 900, 600][index % 4] }));

const imports: Group[] = [
  { fn: "importLayout.constants", cases: [{ name: "values", input: {} }] },
  { fn: "files.constants", cases: [{ name: "values", input: {} }] },
  {
    fn: "importLayout.defaultPageWidth",
    cases: [
      { name: "typical view", input: { viewWidth: 1024, zoom: 1 } },
      { name: "narrow view: the 360 floor", input: { viewWidth: 320, zoom: 1 } },
      { name: "wide view: the 1000 cap", input: { viewWidth: 2560, zoom: 1 } },
      { name: "unknown view width assumes 900", input: { viewWidth: null, zoom: 1 } },
      { name: "zero view width assumes 900", input: { viewWidth: 0, zoom: 2 } },
      { name: "zoomed out", input: { viewWidth: 1024, zoom: 0.25 } },
    ],
  },
  {
    fn: "importLayout.gridLayout",
    cases: [
      { name: "no pages", input: { pageWidth: 800, pages: [] } },
      { name: "one page", input: { pageWidth: 800, pages: pages(1) } },
      { name: "four pages: one full row", input: { pageWidth: 800, pages: pages(4) } },
      { name: "five pages: wraps", input: { pageWidth: 800, pages: pages(5) } },
      { name: "nine pages, fractional width", input: { pageWidth: 333.5, pages: pages(9) } },
      { name: "a page with zero width is square", input: { pageWidth: 400, pages: [{ height: 100, width: 0 }, { height: 50, width: 100 }] } },
      { name: "horizontal, said: the same grid", input: { layout: "horizontal", pageWidth: 800, pages: pages(5) } },
      { name: "vertical: no pages", input: { layout: "vertical", pageWidth: 800, pages: [] } },
      { name: "vertical: one page", input: { layout: "vertical", pageWidth: 800, pages: pages(1) } },
      { name: "vertical: five pages in one column", input: { layout: "vertical", pageWidth: 800, pages: pages(5) } },
      { name: "vertical: fractional width", input: { layout: "vertical", pageWidth: 333.5, pages: pages(3) } },
      { name: "vertical: a page with zero width is square", input: { layout: "vertical", pageWidth: 400, pages: [{ height: 100, width: 0 }, { height: 50, width: 100 }] } },
    ],
  },
  {
    fn: "importLayout.parsePageLayout",
    cases: [null, "", "horizontal", "vertical", "Vertical", '"vertical"', "grid"].map((raw, index) => ({
      name: `entry ${index + 1}: ${JSON.stringify(raw)}`,
      input: { raw },
    })),
  },
  {
    fn: "importLayout.offsetPlaced",
    cases: [{ name: "shift", input: { dx: -25, dy: 40.5, pages: [{ height: 10, width: 20, x: 0, y: 0 }, { height: 10, width: 20, x: 21.2, y: 0 }] } }],
  },
  {
    fn: "importLayout.placeDropped",
    cases: [
      { name: "one page centred on the drop", input: { center: pt(500, 300), pageWidth: 800, pages: pages(1) } },
      { name: "six pages centred on the drop", input: { center: pt(-120, 64), pageWidth: 400, pages: pages(6) } },
      { name: "vertical: three pages centred on the drop", input: { center: pt(-120, 64), layout: "vertical", pageWidth: 400, pages: pages(3) } },
    ],
  },
  {
    fn: "importLayout.pasteColumn",
    cases: [
      { name: "empty board", input: { board: board(), fallbackWidth: 720 } },
      { name: "ink only: below the ink, at x 0", input: { board: board([stroke("s", line(40, 10, 90, 200), { width: 4 })]), fallbackWidth: 720 } },
      { name: "highlighter ink: half the width, like pen", input: { board: board([stroke("s", line(40, 10, 90, 200), { brush: "highlighter", width: 10 })]), fallbackWidth: 720 } },
      { name: "images: continues the lowest image's column", input: { board: board([], [], [image("a", 100, 0, 500, 700), image("b", 700, 0, 300, 900)]), fallbackWidth: 720 } },
      { name: "text below the images sets the row", input: { board: board([], [textBox("t", 0, 1500, 260, 80)], [image("a", 100, 0, 500, 700)]), fallbackWidth: 720 } },
      { name: "text only", input: { board: board([], [textBox("t", 30, 40, 260, 80)]), fallbackWidth: 720 } },
    ],
  },
  {
    fn: "importLayout.importCamera",
    cases: [
      { name: "a short page: centred", input: { page: { height: 300, width: 400, x: 0, y: 0 }, view: { height: 834, width: 1210 }, zoom: 1 } },
      { name: "a page that centred would sit under the toolbar: top at the margin", input: { page: { height: 731, width: 975, x: 0, y: 0 }, view: { height: 834, width: 1210 }, zoom: 1 } },
      { name: "a page taller than the view (issue #9): from its top", input: { page: { height: 1300, width: 975, x: 0, y: 0 }, view: { height: 834, width: 1210 }, zoom: 1 } },
      { name: "further down the column, zoomed out", input: { page: { height: 2600, width: 1950, x: 100, y: 1800 }, view: { height: 834, width: 1210 }, zoom: 0.5 } },
      { name: "portrait view, zoomed in: fits, centred", input: { page: { height: 300, width: 400, x: -50, y: 700 }, view: { height: 1210, width: 834 }, zoom: 2 } },
      { name: "exactly fits below the margin twice", input: { page: { height: 626, width: 800, x: 0, y: 0 }, view: { height: 834, width: 1210 }, zoom: 1 } },
    ],
  },
  {
    fn: "files.fileKind",
    cases: [
      { name: "pdf by type", input: { file: { name: "notes", type: "application/pdf" } } },
      { name: "pdf by name, upper case", input: { file: { name: "NOTES.PDF", type: "" } } },
      { name: "png", input: { file: { name: "a.png", type: "image/png" } } },
      { name: "svg", input: { file: { name: "a.svg", type: "image/svg+xml" } } },
      { name: "an image named .pdf is a pdf", input: { file: { name: "scan.pdf", type: "image/jpeg" } } },
      { name: "word document", input: { file: { name: "a.docx", type: "application/vnd.openxmlformats-officedocument.wordprocessingml.document" } } },
      { name: "no type, no extension", input: { file: { name: "README", type: "" } } },
    ],
  },
  {
    fn: "files.keepsOriginal",
    cases: [
      { name: "small jpeg", input: { bytes: 300000, height: 900, transparent: false, type: "image/jpeg", width: 1200 } },
      { name: "transparent png exactly at both limits", input: { bytes: 1572864, height: 1600, transparent: true, type: "image/png", width: 1600 } },
      { name: "opaque png is re-encoded", input: { bytes: 1000, height: 100, transparent: false, type: "image/png", width: 100 } },
      { name: "one byte too big", input: { bytes: 1572865, height: 100, transparent: true, type: "image/png", width: 100 } },
      { name: "one pixel too long", input: { bytes: 1000, height: 1601, transparent: false, type: "image/jpeg", width: 10 } },
      { name: "webp is re-encoded", input: { bytes: 1000, height: 10, transparent: true, type: "image/webp", width: 10 } },
      { name: "gif is re-encoded", input: { bytes: 1000, height: 10, transparent: true, type: "image/gif", width: 10 } },
    ],
  },
  {
    fn: "files.storedFormat",
    cases: [
      { name: "transparent", input: { transparent: true } },
      { name: "opaque", input: { transparent: false } },
    ],
  },
  {
    fn: "files.fitWithin",
    cases: [
      { name: "already small: unchanged", input: { height: 600, maxEdge: 1600, width: 800 } },
      { name: "landscape", input: { height: 3000, maxEdge: 1600, width: 4000 } },
      { name: "portrait with rounding", input: { height: 4032, maxEdge: 1600, width: 3024 } },
      { name: "half rounds up", input: { height: 3200, maxEdge: 1600, width: 3 } },
      { name: "extreme strip keeps at least 1 px", input: { height: 10, maxEdge: 1600, width: 100000 } },
      { name: "exactly the limit", input: { height: 1600, maxEdge: 1600, width: 1600 } },
    ],
  },
  {
    fn: "files.pdfScale",
    cases: [
      { name: "A4 in points", input: { height: 842, width: 595 } },
      { name: "US letter landscape", input: { height: 612, width: 792 } },
      { name: "tiny page: capped at 4×", input: { height: 100, width: 80 } },
      { name: "huge page: scaled down", input: { height: 4000, width: 6400 } },
    ],
  },
  {
    fn: "files.messages",
    cases: [
      { name: "adding", input: { args: ["photo.jpg"], key: "adding" } },
      { name: "addingPage", input: { args: [3, 12], key: "addingPage" } },
      { name: "noPages", input: { args: ["empty.pdf"], key: "noPages" } },
      { name: "notDecodable", input: { args: ["broken.heic"], key: "notDecodable" } },
      { name: "pageLimit", input: { args: [80, 213], key: "pageLimit" } },
      { name: "reading", input: { args: ["big.pdf"], key: "reading" } },
      { name: "rendering", input: { args: [4, 80], key: "rendering" } },
      { name: "unsupported", input: { args: ["notes.docx"], key: "unsupported" } },
    ],
  },
];

// ── Input rules ────────────────────────────────────────────────────────

const facts = (over: Record<string, unknown> = {}) => ({
  imageActive: false,
  kind: "pen",
  modifier: false,
  open: null,
  otherFingerDown: false,
  pencilOnly: false,
  pointerId: 1,
  pressConsumed: false,
  ...over,
});

const key = (k: string, over: Record<string, boolean> = {}) => ({ altKey: false, ctrlKey: false, key: k, metaKey: false, shiftKey: false, ...over });
const speck = (id: string, x: number, y: number) => stroke(id, freehand([x, y], [x + 1, y + 1]));

const input: Group[] = [
  {
    fn: "pressPolicy.decidePress",
    cases: [
      { name: "pen draws", input: { facts: facts() } },
      { name: "mouse draws", input: { facts: facts({ kind: "mouse" }) } },
      { name: "finger draws when Pencil-only is off", input: { facts: facts({ kind: "touch" }) } },
      { name: "modifier: pass (pan)", input: { facts: facts({ kind: "mouse", modifier: true }) } },
      { name: "modifier beats everything else", input: { facts: facts({ imageActive: true, modifier: true, pressConsumed: true }) } },
      { name: "Pencil-only: a finger passes", input: { facts: facts({ kind: "touch", pencilOnly: true }) } },
      { name: "Pencil-only: the pen still draws", input: { facts: facts({ pencilOnly: true }) } },
      { name: "Pencil-only: the mouse still draws", input: { facts: facts({ kind: "mouse", pencilOnly: true }) } },
      { name: "second finger: pass (pinch)", input: { facts: facts({ kind: "touch", otherFingerDown: true }) } },
      { name: "pen while a finger action is open: discard the palm", input: { facts: facts({ open: { kind: "touch", pointerId: 9 } }) } },
      { name: "finger while a pen action is open: ignore", input: { facts: facts({ kind: "touch", open: { kind: "pen", pointerId: 9 }, pointerId: 2 }) } },
      { name: "mouse while a finger action is open: ignore", input: { facts: facts({ kind: "mouse", open: { kind: "touch", pointerId: 9 } }) } },
      { name: "pen while another pen action is open: ignore", input: { facts: facts({ open: { kind: "pen", pointerId: 9 } }) } },
      { name: "same pointer as the open action", input: { facts: facts({ open: { kind: "pen", pointerId: 1 } }) } },
      { name: "consumed press", input: { facts: facts({ pressConsumed: true }) } },
      { name: "consumed press wins over an active image", input: { facts: facts({ imageActive: true, pressConsumed: true }) } },
      { name: "active image: deactivate only", input: { facts: facts({ imageActive: true, kind: "mouse" }) } },
      { name: "pen over a palm with an active image", input: { facts: facts({ imageActive: true, open: { kind: "touch", pointerId: 9 } }) } },
      { name: "pen over a palm, consumed", input: { facts: facts({ open: { kind: "touch", pointerId: 9 }, pressConsumed: true }) } },
    ],
  },
  {
    fn: "doubleTap.speckIds",
    cases: [
      {
        name: "specks inside the box go; bigger ink and specks outside stay",
        input: {
          candidates: [
            { stroke: speck("in1", 10, 10), zoom: 1 },
            { stroke: speck("out", 500, 500), zoom: 1 },
            { stroke: stroke("big", line(10, 10, 90, 10)), zoom: 1 },
            { stroke: speck("in0", 99, 49), zoom: 1 },
            { stroke: speck("edge", 100, 50), zoom: 1 },
          ],
          rect: { height: 50, width: 100, x: 0, y: 0 },
        },
      },
      { name: "no candidates", input: { candidates: [], rect: { height: 50, width: 100, x: 0, y: 0 } } },
    ],
  },
  {
    fn: "palmGuard.shouldBlockFinger",
    cases: [
      { name: "no pen yet", input: { lastPenAt: -Infinity, touchStartedAt: 5000 } },
      { name: "pen 999 ms before the touch", input: { lastPenAt: 4001, touchStartedAt: 5000 } },
      { name: "pen exactly 1000 ms before", input: { lastPenAt: 4000, touchStartedAt: 5000 } },
      { name: "pen 1000.5 ms before", input: { lastPenAt: 3999.5, touchStartedAt: 5000 } },
      { name: "pen after the touch began", input: { lastPenAt: 5200, touchStartedAt: 5000 } },
    ],
  },
  {
    fn: "keyboard.keyCommand",
    cases: [
      ...["Escape", "Backspace", "Delete", "[", "]", "?", "0", "7", "c", "d", "f", "g", "k", "l", "n", "o", "p", "r", "s", "t", "v", "x", "z", "y", "q", "Enter", " ", "ArrowLeft", "é"].map(
        (k) => ({ name: `key ${JSON.stringify(k)}`, input: { event: key(k), typing: false } })
      ),
      { name: "upper-case letter (Shift+V)", input: { event: key("V", { shiftKey: true }), typing: false } },
      { name: "Cmd+Z", input: { event: key("z", { metaKey: true }), typing: false } },
      { name: "Ctrl+Z", input: { event: key("z", { ctrlKey: true }), typing: false } },
      { name: "Cmd+Shift+Z", input: { event: key("Z", { metaKey: true, shiftKey: true }), typing: false } },
      { name: "Ctrl+Y", input: { event: key("y", { ctrlKey: true }), typing: false } },
      { name: "Cmd+Z while typing", input: { event: key("z", { metaKey: true }), typing: true } },
      { name: "Cmd+Shift+Z while typing", input: { event: key("z", { metaKey: true, shiftKey: true }), typing: true } },
      { name: "a letter while typing", input: { event: key("v"), typing: true } },
      { name: "Backspace while typing", input: { event: key("Backspace"), typing: true } },
      { name: "Escape while typing", input: { event: key("Escape"), typing: true } },
      { name: "Cmd+[ is not a layer key", input: { event: key("[", { metaKey: true }), typing: false } },
      { name: "Alt+] is not a layer key", input: { event: key("]", { altKey: true }), typing: false } },
      { name: "Shift+] is a layer key", input: { event: key("]", { shiftKey: true }), typing: false } },
      { name: "Cmd+C is left to the clipboard", input: { event: key("c", { metaKey: true }), typing: false } },
      { name: "Alt+V does nothing", input: { event: key("v", { altKey: true }), typing: false } },
      { name: "Cmd+Backspace still deletes", input: { event: key("Backspace", { metaKey: true }), typing: false } },
      { name: "? with Shift", input: { event: key("?", { shiftKey: true }), typing: false } },
      { name: "Cmd+? toggles hints", input: { event: key("?", { metaKey: true, shiftKey: true }), typing: false } },
      { name: "Cmd+5 is not a digit", input: { event: key("5", { metaKey: true }), typing: false } },
      { name: "Cmd+Alt+Z still undoes", input: { event: key("z", { altKey: true, metaKey: true }), typing: false } },
    ],
  },
  {
    fn: "pointers.pointerKind",
    cases: ["pen", "touch", "mouse", "", "eraser"].map((pointerType) => ({ name: `pointerType ${JSON.stringify(pointerType)}`, input: { event: { pointerType } } })),
  },
  {
    fn: "pointers.hasModifier",
    cases: [
      { name: "none", input: { event: { altKey: false, ctrlKey: false, metaKey: false, shiftKey: false } } },
      ...["altKey", "ctrlKey", "metaKey", "shiftKey"].map((held) => ({
        name: held,
        input: { event: { altKey: false, ctrlKey: false, metaKey: false, shiftKey: false, [held]: true } },
      })),
    ],
  },
  {
    fn: "pencilOnly.parsePencilOnly",
    cases: [
      null,
      "",
      "{}",
      '{"enabled":true,"penSeen":true,"userChose":false}',
      '{"enabled":true}',
      '{"enabled":"true","penSeen":1,"userChose":true}',
      "not json",
      "null",
      "[true,true,true]",
      "5",
      '{"enabled":true,"penSeen":true,"userChose":true,"extra":1}',
    ].map((raw, index) => ({ name: `entry ${index + 1}: ${JSON.stringify(raw)}`, input: { raw } })),
  },
  {
    fn: "pencilOnly.afterPenPress",
    cases: [false, true].flatMap((enabled) =>
      [false, true].flatMap((penSeen) =>
        [false, true].map((userChose) => ({
          name: `enabled ${enabled}, penSeen ${penSeen}, userChose ${userChose}`,
          input: { state: { enabled, penSeen, userChose } },
        }))
      )
    ),
  },
  { fn: "stickerKeys.constants", cases: [{ name: "values", input: {} }] },
];

// ── History, merge ─────────────────────────────────────────────────────

const pool = {
  a: stroke("a", line(0, 0, 1, 1)),
  "a'": stroke("a", line(0, 0, 2, 2)),
  b: stroke("b", line(5, 5, 6, 6)),
  i: image("i", 0, 0, 1, 1),
  t: textBox("t", 0, 0, 10, 10),
};
const tb = (strokes: string[] = [], texts: string[] = [], images: string[] = []) => ({ images, strokes, texts });

const lib = (id: string, kind: string, parentId: string | null) => ({ createdAt: 1, id, kind, name: id, parentId, sortOrder: 0 });

const merge: Group[] = [
  { fn: "history.constants", cases: [{ name: "values", input: {} }] },
  {
    fn: "history.sameBoard",
    cases: [
      { name: "the same board", input: { a: tb(["a", "b"]), b: tb(["a", "b"]), items: pool, sameObject: true } },
      { name: "same items in new lists", input: { a: tb(["a", "b"], ["t"], ["i"]), b: tb(["a", "b"], ["t"], ["i"]), items: pool, sameObject: false } },
      { name: "an item was replaced", input: { a: tb(["a", "b"]), b: tb(["a'", "b"]), items: pool, sameObject: false } },
      { name: "different order", input: { a: tb(["a", "b"]), b: tb(["b", "a"]), items: pool, sameObject: false } },
      { name: "one more stroke", input: { a: tb(["a"]), b: tb(["a", "b"]), items: pool, sameObject: false } },
      { name: "text differs", input: { a: tb(["a"], ["t"]), b: tb(["a"]), items: pool, sameObject: false } },
      { name: "image differs", input: { a: tb(["a"]), b: tb(["a"], [], ["i"]), items: pool, sameObject: false } },
      { name: "both empty", input: { a: tb(), b: tb(), items: pool, sameObject: false } },
    ],
  },
  {
    fn: "lww.isNewer",
    cases: [
      { name: "higher clock", input: { a: { c: 5, p: "a" }, b: { c: 4, p: "z" } } },
      { name: "lower clock", input: { a: { c: 4, p: "z" }, b: { c: 5, p: "a" } } },
      { name: "same clock: higher device id wins", input: { a: { c: 5, p: "dev-b" }, b: { c: 5, p: "dev-a" } } },
      { name: "same clock: lower device id loses", input: { a: { c: 5, p: "dev-a" }, b: { c: 5, p: "dev-b" } } },
      { name: "identical stamps: not newer", input: { a: { c: 5, p: "dev-a" }, b: { c: 5, p: "dev-a" } } },
      { name: "device ids compare by code unit: Z < a", input: { a: { c: 1, p: "a" }, b: { c: 1, p: "Z" } } },
      { name: "a longer id with the same prefix is higher", input: { a: { c: 1, p: "dev-10" }, b: { c: 1, p: "dev-1" } } },
      { name: "digits compare as text: 9 > 10", input: { a: { c: 1, p: "9" }, b: { c: 1, p: "10" } } },
    ],
  },
  {
    fn: "library.resolveParent",
    cases: [
      { name: "top level", input: { item: lib("c", "canvas", null), items: [lib("c", "canvas", null)] } },
      { name: "in a folder", input: { item: lib("c", "canvas", "f"), items: [lib("c", "canvas", "f"), lib("f", "folder", null)] } },
      { name: "nested two deep", input: { item: lib("c", "canvas", "g"), items: [lib("c", "canvas", "g"), lib("g", "folder", "f"), lib("f", "folder", null)] } },
      { name: "parent was deleted", input: { item: lib("c", "canvas", "gone"), items: [lib("c", "canvas", "gone")] } },
      { name: "grandparent was deleted", input: { item: lib("c", "canvas", "g"), items: [lib("c", "canvas", "g"), lib("g", "folder", "gone")] } },
      { name: "parent is a canvas", input: { item: lib("c", "canvas", "d"), items: [lib("c", "canvas", "d"), lib("d", "canvas", null)] } },
      { name: "two folders inside each other", input: { item: lib("f", "folder", "g"), items: [lib("f", "folder", "g"), lib("g", "folder", "f")] } },
      { name: "a canvas under a folder loop", input: { item: lib("c", "canvas", "f"), items: [lib("c", "canvas", "f"), lib("f", "folder", "g"), lib("g", "folder", "f")] } },
      { name: "a folder inside itself", input: { item: lib("f", "folder", "f"), items: [lib("f", "folder", "f")] } },
    ],
  },
];

// ── UI helpers ─────────────────────────────────────────────────────────

const noInsets = { bottom: 0, left: 0, right: 0, top: 0 };
const view = { height: 768, width: 1024 };

const ui: Group[] = [
  {
    fn: "floating.placeBelow",
    cases: [
      { name: "trigger on the left: left edges line up", input: { insets: noInsets, panelWidth: 240, trigger: { bottom: 50, left: 100, right: 140 }, viewport: view } },
      { name: "trigger on the right: right edges line up", input: { insets: noInsets, panelWidth: 240, trigger: { bottom: 50, left: 900, right: 940 }, viewport: view } },
      { name: "trigger centred exactly: left", input: { insets: noInsets, panelWidth: 240, trigger: { bottom: 50, left: 492, right: 532 }, viewport: view } },
      { name: "trigger at the left edge: 8 px in", input: { insets: noInsets, panelWidth: 240, trigger: { bottom: 50, left: 0, right: 40 }, viewport: view } },
      { name: "trigger at the right edge: 8 px in", input: { insets: noInsets, panelWidth: 240, trigger: { bottom: 50, left: 990, right: 1024 }, viewport: view } },
      { name: "wide panel from the left would overflow: pulled in", input: { insets: noInsets, panelWidth: 700, trigger: { bottom: 50, left: 400, right: 440 }, viewport: view } },
      { name: "wide panel from the right would overflow: pulled in", input: { insets: noInsets, panelWidth: 700, trigger: { bottom: 50, left: 560, right: 600 }, viewport: view } },
      { name: "panel wider than the window", input: { insets: noInsets, panelWidth: 2000, trigger: { bottom: 50, left: 100, right: 140 }, viewport: view } },
      { name: "safe-area insets", input: { insets: { bottom: 21, left: 44, right: 44, top: 24 }, panelWidth: 240, trigger: { bottom: 70, left: 10, right: 50 }, viewport: view } },
      { name: "trigger near the bottom: the 80 px floor", input: { insets: noInsets, panelWidth: 240, trigger: { bottom: 740, left: 100, right: 140 }, viewport: view } },
      { name: "panel width unknown yet (0)", input: { insets: noInsets, panelWidth: 0, trigger: { bottom: 50, left: 900, right: 940 }, viewport: view } },
      { name: "phone-sized window", input: { insets: { bottom: 34, left: 0, right: 0, top: 47 }, panelWidth: 320, trigger: { bottom: 100, left: 300, right: 340 }, viewport: { height: 667, width: 375 } } },
    ],
  },
  {
    fn: "brushPreview.withAlpha",
    cases: [
      { name: "#rrggbb", input: { alpha: 0.5, hex: "#e4572e" } },
      { name: "upper case", input: { alpha: 1, hex: "#333B61" } },
      { name: "#rgb", input: { alpha: 0.25, hex: "#fa0" } },
      { name: "without the hash", input: { alpha: 0.75, hex: "2563eb" } },
      { name: "not a hex colour: returned as is", input: { alpha: 0.5, hex: "rebeccapurple" } },
      { name: "eight digits: returned as is", input: { alpha: 0.5, hex: "#11223344" } },
      { name: "black", input: { alpha: 0.05, hex: "#000000" } },
    ],
  },
  {
    fn: "contentOps.selectionKey",
    cases: [
      { name: "sorted and joined", input: { ids: ["b", "a", "c"] } },
      { name: "one id", input: { ids: ["only"] } },
      { name: "none", input: { ids: [] } },
      { name: "code-unit order: upper case and digits first", input: { ids: ["b", "B", "10", "9", "a"] } },
    ],
  },
  {
    fn: "stickers.createSticker",
    cases: [
      {
        name: "content moved so its bounds start at 0,0",
        input: {
          bounds: { height: 120, width: 300, x: 40, y: -20 },
          content: { images: [image("i", 60, 0, 50, 50, "front", 3)], strokes: [stroke("s", line(40, -20, 340, 100))], texts: [textBox("t", 100, 10, 80, 30)] },
          now: 1764662400000,
          number: 0,
        },
      },
    ],
  },
  {
    fn: "stickers.instantiateSticker",
    cases: [
      {
        name: "centred on the point, fresh ids",
        input: {
          center: pt(500, 400),
          sticker: {
            createdAt: 5,
            height: 120,
            id: "st",
            images: [image("i", 20, 20, 50, 50, "front", 3)],
            number: 2,
            strokes: [stroke("s", line(0, 0, 300, 120)), stroke("s2", circle(150, 60, 20))],
            texts: [textBox("t", 60, 30, 80, 30)],
            width: 300,
          },
        },
      },
    ],
  },
];

const render: Group[] = [
  { fn: "render.constants", cases: [{ name: "values", input: {} }] },
  {
    fn: "scene.visibleRect",
    cases: [
      { name: "identity camera", input: { camera: { x: 0, y: 0, zoom: 1 }, viewport: { dpr: 2, height: 768, width: 1024 } } },
      { name: "panned and zoomed in", input: { camera: { x: -300, y: 120, zoom: 2.5 }, viewport: { dpr: 2, height: 768, width: 1024 } } },
      { name: "zoomed far out", input: { camera: { x: 512, y: 384, zoom: 0.001 }, viewport: { dpr: 1, height: 768, width: 1024 } } },
    ],
  },
];

export const RULE_GROUPS: Group[] = [...snap, ...text, ...tools, ...validate, ...imports, ...input, ...merge, ...ui, ...render];
