// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  board,
  circle,
  EVERY_GEOMETRY,
  freehand,
  image,
  line,
  polygon,
  pt,
  randomGeometry,
  randomStroke,
  rect,
  rightTriangle,
  Rng,
  square,
  stroke,
  textBox,
  triangle,
  type Case,
  type Group,
} from "../samples.ts";

const many = (seed: string, count: number, make: (r: Rng, index: number) => Case): Case[] => {
  const r = new Rng(seed);
  return Array.from({ length: count }, (_, index) => make(r, index));
};

// ── geometry.ts ────────────────────────────────────────────────────────

const geometry: Group[] = [
  {
    fn: "geometry.distance",
    cases: [
      { name: "same point", input: { a: pt(3, 4), b: pt(3, 4) } },
      { name: "3-4-5", input: { a: pt(0, 0), b: pt(3, 4) } },
      { name: "negative coordinates", input: { a: pt(-7.5, -2), b: pt(-1.5, 6) } },
      { name: "huge coordinates", input: { a: pt(1e9, -1e9), b: pt(-1e9, 1e9) } },
      { name: "tiny distance", input: { a: pt(0, 0), b: pt(1e-9, 0) } },
      ...many("geometry.distance", 6, (r, index) => ({ name: `random ${index + 1}`, input: { a: r.point(), b: r.point() } })),
    ],
  },
  {
    fn: "geometry.distanceToSegment",
    cases: [
      { name: "degenerate segment (a = b)", input: { a: pt(5, 5), b: pt(5, 5), p: pt(8, 9) } },
      { name: "projects inside", input: { a: pt(0, 0), b: pt(10, 0), p: pt(4, 3) } },
      { name: "before the start: clamps to a", input: { a: pt(0, 0), b: pt(10, 0), p: pt(-3, 4) } },
      { name: "past the end: clamps to b", input: { a: pt(0, 0), b: pt(10, 0), p: pt(13, -4) } },
      { name: "on the segment", input: { a: pt(-10, -10), b: pt(10, 10), p: pt(2, 2) } },
      { name: "at an end point", input: { a: pt(1, 2), b: pt(7, 9), p: pt(7, 9) } },
      { name: "projects exactly onto b (t = 1)", input: { a: pt(0, 0), b: pt(4, 0), p: pt(4, 7) } },
      { name: "vertical segment", input: { a: pt(2, -5), b: pt(2, 5), p: pt(-1, 0) } },
      ...many("geometry.distanceToSegment", 8, (r, index) => ({
        name: `random ${index + 1}`,
        input: { a: r.point(), b: r.point(), p: r.point() },
      })),
    ],
  },
  {
    fn: "geometry.segmentDistance",
    cases: [
      { name: "proper crossing", input: { a: pt(0, 0), b: pt(10, 10), c: pt(0, 10), d: pt(10, 0) } },
      { name: "T touch: end point on the other segment", input: { a: pt(0, 0), b: pt(10, 0), c: pt(5, 0), d: pt(5, 8) } },
      { name: "shared end point", input: { a: pt(0, 0), b: pt(10, 0), c: pt(10, 0), d: pt(20, 5) } },
      { name: "collinear, overlapping", input: { a: pt(0, 0), b: pt(10, 0), c: pt(4, 0), d: pt(14, 0) } },
      { name: "collinear, apart", input: { a: pt(0, 0), b: pt(10, 0), c: pt(13, 0), d: pt(20, 0) } },
      { name: "parallel", input: { a: pt(0, 0), b: pt(10, 0), c: pt(0, 3), d: pt(10, 3) } },
      { name: "both degenerate", input: { a: pt(1, 1), b: pt(1, 1), c: pt(4, 5), d: pt(4, 5) } },
      { name: "one degenerate, on the other", input: { a: pt(5, 0), b: pt(5, 0), c: pt(0, 0), d: pt(10, 0) } },
      { name: "skew, nearest at end points", input: { a: pt(0, 0), b: pt(4, 0), c: pt(7, 4), d: pt(9, 9) } },
      ...many("geometry.segmentDistance", 10, (r, index) => ({
        name: `random ${index + 1}`,
        input: { a: r.point(-50, 50), b: r.point(-50, 50), c: r.point(-50, 50), d: r.point(-50, 50) },
      })),
    ],
  },
  {
    fn: "geometry.segmentToRingDistance",
    cases: [
      { name: "segment outside the circle", input: { a: pt(20, 0), b: pt(30, 0), center: pt(0, 0), r: 10 } },
      { name: "segment wholly inside", input: { a: pt(-2, 0), b: pt(3, 0), center: pt(0, 0), r: 10 } },
      { name: "segment crosses the ring", input: { a: pt(0, 0), b: pt(20, 0), center: pt(0, 0), r: 10 } },
      { name: "tangent", input: { a: pt(-10, 10), b: pt(10, 10), center: pt(0, 0), r: 10 } },
      { name: "press at the centre", input: { a: pt(0, 0), b: pt(0, 0), center: pt(0, 0), r: 10 } },
      { name: "press on the ring", input: { a: pt(6, 8), b: pt(6, 8), center: pt(0, 0), r: 10 } },
      { name: "chord through both sides", input: { a: pt(-20, 3), b: pt(20, 3), center: pt(0, 0), r: 10 } },
      { name: "zero radius", input: { a: pt(3, 4), b: pt(6, 8), center: pt(0, 0), r: 0 } },
      ...many("geometry.segmentToRingDistance", 6, (r, index) => ({
        name: `random ${index + 1}`,
        input: { a: r.point(-60, 60), b: r.point(-60, 60), center: r.point(-20, 20), r: r.q(1, 40) },
      })),
    ],
  },
  {
    fn: "geometry.shapeFromDrag",
    cases: [
      ...(["line", "square", "circle", "triangle", "rightTriangle"] as const).flatMap((kind) => [
        { name: `${kind}: zero-size drag`, input: { end: pt(5, 5), kind, start: pt(5, 5) } },
        { name: `${kind}: down-right`, input: { end: pt(40, 30), kind, start: pt(10, 10) } },
        { name: `${kind}: up-left`, input: { end: pt(-20, -35), kind, start: pt(10, 10) } },
        { name: `${kind}: up-right`, input: { end: pt(30, -5), kind, start: pt(10, 10) } },
        { name: `${kind}: horizontal only`, input: { end: pt(60, 10), kind, start: pt(10, 10) } },
        { name: `${kind}: vertical only`, input: { end: pt(10, -40), kind, start: pt(10, 10) } },
      ]),
      { name: "square: taller than wide, dragged left", input: { end: pt(5, 50), kind: "square", start: pt(10, 10) } },
      { name: "square: equal sides", input: { end: pt(30, 30), kind: "square", start: pt(10, 10) } },
      { name: "circle: fractional radius", input: { end: pt(1.5, 2.25), kind: "circle", start: pt(0.25, -0.75) } },
    ],
  },
  {
    fn: "geometry.outlinePolyline",
    cases: EVERY_GEOMETRY.filter(([, g]) => g.kind !== "circle").map(([name, g]) => ({ name, input: { geometry: g } })),
  },
  {
    fn: "geometry.isClosedShape",
    cases: EVERY_GEOMETRY.map(([name, g]) => ({ name, input: { geometry: g } })),
  },
  {
    fn: "geometry.geometryBounds",
    cases: [
      ...EVERY_GEOMETRY.map(([name, g]) => ({ name, input: { geometry: g } })),
      ...many("geometry.geometryBounds", 8, (r, index) => ({ name: `random ${index + 1}`, input: { geometry: randomGeometry(r) } })),
    ],
  },
  {
    fn: "geometry.pointsBounds",
    cases: [
      { name: "no points", input: { points: [] } },
      { name: "one point", input: { points: [pt(-3, 9)] } },
      { name: "several", input: { points: [pt(1, 2), pt(-5, 7), pt(4, -8), pt(0, 0)] } },
      { name: "repeated point", input: { points: [pt(2, 2), pt(2, 2), pt(2, 2)] } },
    ],
  },
  {
    fn: "geometry.padRect",
    cases: [
      { name: "grow", input: { pad: 5, rect: rect(0, 0, 10, 20) } },
      { name: "zero", input: { pad: 0, rect: rect(-1, -2, 3, 4) } },
      { name: "negative pad inverts a small rect", input: { pad: -8, rect: rect(0, 0, 10, 10) } },
    ],
  },
  {
    fn: "geometry.unionRect",
    cases: [
      { name: "null first", input: { a: null, b: rect(1, 2, 3, 4) } },
      { name: "disjoint", input: { a: rect(0, 0, 1, 1), b: rect(5, 5, 9, 7) } },
      { name: "nested", input: { a: rect(0, 0, 10, 10), b: rect(2, 2, 3, 3) } },
      { name: "overlapping", input: { a: rect(-5, 0, 5, 10), b: rect(0, -5, 10, 5) } },
    ],
  },
  {
    fn: "geometry.rectsOverlap",
    cases: [
      { name: "apart", input: { a: rect(0, 0, 1, 1), b: rect(2, 2, 3, 3) } },
      { name: "overlap", input: { a: rect(0, 0, 5, 5), b: rect(4, 4, 9, 9) } },
      { name: "touching edge counts", input: { a: rect(0, 0, 5, 5), b: rect(5, 0, 9, 5) } },
      { name: "touching corner counts", input: { a: rect(0, 0, 5, 5), b: rect(5, 5, 9, 9) } },
      { name: "nested", input: { a: rect(0, 0, 10, 10), b: rect(2, 2, 3, 3) } },
      { name: "overlap in x only", input: { a: rect(0, 0, 5, 5), b: rect(2, 6, 4, 9) } },
      { name: "zero-size rect inside", input: { a: rect(3, 3, 3, 3), b: rect(0, 0, 10, 10) } },
    ],
  },
  {
    fn: "geometry.strokeInkBounds",
    cases: [
      { name: "pen line", input: { stroke: stroke("s", line(0, 0, 10, 0), { width: 4 }) } },
      { name: "highlighter line (half the width, like pen)", input: { stroke: stroke("s", line(0, 0, 10, 0), { brush: "highlighter", width: 4 }) } },
      { name: "pen circle", input: { stroke: stroke("s", circle(5, 5, 10), { width: 1.5 }) } },
      { name: "highlighter dot", input: { stroke: stroke("s", freehand([2, 2]), { brush: "highlighter", width: 20 }) } },
      ...many("geometry.strokeInkBounds", 6, (r, index) => ({ name: `random ${index + 1}`, input: { stroke: randomStroke(r, "s") } })),
    ],
  },
  {
    fn: "geometry.translateGeometry",
    cases: [
      ...EVERY_GEOMETRY.map(([name, g]) => ({ name, input: { dx: 12.5, dy: -7.25, geometry: g } })),
      { name: "zero move", input: { dx: 0, dy: 0, geometry: square(1, 2, 3) } },
    ],
  },
  {
    fn: "geometry.scaleGeometry",
    cases: [
      ...EVERY_GEOMETRY.map(([name, g]) => ({ name: `${name} × 1.5`, input: { factor: 1.5, geometry: g, origin: pt(10, -5) } })),
      ...EVERY_GEOMETRY.map(([name, g]) => ({ name: `${name} × 0.25`, input: { factor: 0.25, geometry: g, origin: pt(-40, 60) } })),
      { name: "factor 1", input: { factor: 1, geometry: circle(3, 4, 5), origin: pt(0, 0) } },
      { name: "tiny factor", input: { factor: 1e-6, geometry: square(10, 10, 40), origin: pt(10, 10) } },
    ],
  },
  {
    fn: "geometry.firstPoint",
    cases: EVERY_GEOMETRY.map(([name, g]) => ({ name, input: { geometry: g } })),
  },
];

// ── camera.ts ──────────────────────────────────────────────────────────

const cam = (x: number, y: number, zoom: number) => ({ x, y, zoom });
const NAN = Number.NaN;

const camera: Group[] = [
  { fn: "camera.constants", cases: [{ name: "values", input: {} }] },
  {
    fn: "camera.clampZoom",
    cases: [
      ...[1, 0.5, 0.001, 0.0009, 0, -3, 1024, 1024.5, 1e9].map((zoom) => ({ name: `zoom ${zoom}`, input: { zoom } })),
      { name: "NaN becomes 1", input: { zoom: NAN } },
      { name: "Infinity becomes 1", input: { zoom: Infinity } },
      { name: "-Infinity becomes 1", input: { zoom: -Infinity } },
    ],
  },
  {
    fn: "camera.toBoard",
    cases: [
      { name: "identity camera", input: { camera: cam(0, 0, 1), screen: pt(120, 80) } },
      { name: "panned and zoomed in", input: { camera: cam(-300, 150, 2.5), screen: pt(512, 384) } },
      { name: "minimum zoom", input: { camera: cam(10, 20, 0.001), screen: pt(100, 100) } },
      { name: "maximum zoom", input: { camera: cam(-5000, 2500, 1024), screen: pt(0, 0) } },
      ...many("camera.toBoard", 5, (r, index) => ({
        name: `random ${index + 1}`,
        input: { camera: cam(r.q(-2000, 2000), r.q(-2000, 2000), r.pick([0.125, 0.5, 1, 1.75, 3, 16])), screen: r.point(0, 1024) },
      })),
    ],
  },
  {
    fn: "camera.toScreen",
    cases: [
      { name: "identity camera", input: { board: pt(120, 80), camera: cam(0, 0, 1) } },
      { name: "panned and zoomed out", input: { board: pt(-400, 900), camera: cam(64, -32, 0.25) } },
      { name: "maximum zoom", input: { board: pt(0.5, -0.25), camera: cam(100, 100, 1024) } },
      ...many("camera.toScreen", 5, (r, index) => ({
        name: `random ${index + 1}`,
        input: { board: r.point(-500, 500), camera: cam(r.q(-2000, 2000), r.q(-2000, 2000), r.pick([0.125, 0.5, 1, 1.75, 3, 16])) },
      })),
    ],
  },
  {
    fn: "camera.zoomAround",
    cases: [
      { name: "zoom in around the view centre", input: { anchor: pt(512, 384), camera: cam(0, 0, 1), zoom: 2 } },
      { name: "zoom out around a corner", input: { anchor: pt(0, 0), camera: cam(-200, 300, 4), zoom: 0.5 } },
      { name: "same zoom", input: { anchor: pt(100, 100), camera: cam(7, 9, 1.5), zoom: 1.5 } },
      { name: "clamped at the maximum: the board does not slide", input: { anchor: pt(300, 200), camera: cam(-1000, -500, 1024), zoom: 5000 } },
      { name: "clamped at the minimum", input: { anchor: pt(300, 200), camera: cam(50, 50, 0.001), zoom: 0.00001 } },
      { name: "NaN zoom becomes 1", input: { anchor: pt(10, 10), camera: cam(5, 5, 3), zoom: NAN } },
      ...many("camera.zoomAround", 5, (r, index) => ({
        name: `random ${index + 1}`,
        input: {
          anchor: r.point(0, 1024),
          camera: cam(r.q(-2000, 2000), r.q(-2000, 2000), r.pick([0.25, 1, 2.5, 32])),
          zoom: r.pick([0.01, 0.3, 1, 7, 512]),
        },
      })),
    ],
  },
  {
    fn: "camera.pinToScreen",
    cases: [
      { name: "origin under the origin", input: { board: pt(0, 0), screen: pt(0, 0), zoom: 1 } },
      { name: "pinch frame", input: { board: pt(120.5, -64.25), screen: pt(400, 300), zoom: 1.75 } },
      { name: "zoom is not clamped here", input: { board: pt(1, 1), screen: pt(10, 10), zoom: 5000 } },
    ],
  },
  {
    fn: "camera.panBy",
    cases: [
      { name: "pan", input: { camera: cam(10, 20, 2), dx: -35.5, dy: 12 } },
      { name: "no movement", input: { camera: cam(10, 20, 2), dx: 0, dy: 0 } },
    ],
  },
  {
    fn: "camera.afterResize",
    cases: [
      { name: "view grew", input: { camera: cam(100, 50, 1.5), dh: 80, dw: 200 } },
      { name: "view shrank by an odd number of pixels", input: { camera: cam(0, 0, 1), dh: -1, dw: -301 } },
    ],
  },
  {
    fn: "camera.fitRect",
    cases: [
      { name: "wide content in a 4:3 view", input: { height: 768, margin: 0.08, maxZoom: 4, rect: rect(0, 0, 2000, 500), width: 1024 } },
      { name: "tall content", input: { height: 768, margin: 0.08, maxZoom: 4, rect: rect(-100, -900, 100, 900), width: 1024 } },
      { name: "small content stops at maxZoom", input: { height: 768, margin: 0.08, maxZoom: 4, rect: rect(10, 10, 30, 20), width: 1024 } },
      { name: "zero-size content counts as 1 × 1", input: { height: 200, margin: 0.08, maxZoom: 4, rect: rect(50, 50, 50, 50), width: 300 } },
      { name: "no margin, no zoom limit", input: { height: 100, margin: 0, maxZoom: 1024, rect: rect(0, 0, 10, 10), width: 100 } },
      { name: "thumbnail tile", input: { height: 120, margin: 0.08, maxZoom: 4, rect: rect(-340.5, 120.25, 812, 990), width: 180 } },
    ],
  },
  {
    fn: "camera.wheelZoomFactor",
    cases: [0, 1, -1, 100, -100, 53.5, 1200, -4000].map((deltaY) => ({ name: `deltaY ${deltaY}`, input: { deltaY } })),
  },
  {
    fn: "camera.wheelDeltaPx",
    cases: [
      { name: "pixels", input: { event: { deltaMode: 0, deltaX: 3.5, deltaY: -120 }, pageSize: { height: 768, width: 1024 } } },
      { name: "lines (16 px each)", input: { event: { deltaMode: 1, deltaX: 1, deltaY: -3 }, pageSize: { height: 768, width: 1024 } } },
      { name: "pages (90% of the view)", input: { event: { deltaMode: 2, deltaX: -1, deltaY: 1 }, pageSize: { height: 768, width: 1024 } } },
      { name: "unknown mode is pixels", input: { event: { deltaMode: 7, deltaX: 4, deltaY: 5 }, pageSize: { height: 768, width: 1024 } } },
    ],
  },
  {
    fn: "camera.zoomToSlider",
    cases: [0.001, 0.01, 0.5, 1, 2, 37.5, 1024].map((zoom) => ({ name: `zoom ${zoom}`, input: { zoom } })),
  },
  {
    fn: "camera.sliderToZoom",
    cases: [-20, -6.91, -6.9, -1, 0, 0.01, 3.3, 6.93, 6.94, 50].map((value) => ({ name: `value ${value}`, input: { value } })),
  },
  {
    fn: "camera.formatZoom",
    cases: [1, 0.1, 0.0999, 0.5, 0.995, 0.994, 1.005, 0.01, 0.0099, 0.0995, 0.001, 0.00105, 0.0125, 0.045, 10.24, 1024, 2.345].map(
      (zoom) => ({ name: `zoom ${zoom}`, input: { zoom } })
    ),
  },
];

// ── hitTest.ts and the eraser ──────────────────────────────────────────

const scene = () =>
  board(
    [
      stroke("line", line(0, 0, 100, 0), { width: 4 }),
      stroke("circle", circle(200, 0, 50), { width: 2 }),
      stroke("square", square(-100, -100, 60), { width: 6 }),
      stroke("dot", freehand([300, 300]), { width: 10 }),
      stroke("scribble", freehand([0, 100], [20, 120], [40, 100], [60, 120], [80, 100]), { brush: "highlighter", width: 3 }),
      stroke("triangle", triangle(-200, 50, 80, 60), { width: 1 }),
      stroke("right", rightTriangle(400, 0, 460, 80), { width: 2 }),
      stroke("poly", polygon([500, 0], [560, 0], [560, 40], [500, 40]), { width: 2 }),
    ],
    [textBox("t1", 0, 200, 260, 80), textBox("t2", 100, 240, 260, 80, "Above t1")],
    [
      image("i-back", -50, 300, 200, 150, "behind", 0),
      image("i-back2", 50, 350, 200, 150, "behind", 1),
      image("i-front", 100, 380, 100, 100, "front", 0),
    ]
  );

const hit: Group[] = [
  {
    fn: "hitTest.segmentToStrokeDistance",
    cases: [
      { name: "press on a line", input: { a: pt(50, 0), b: pt(50, 0), stroke: stroke("s", line(0, 0, 100, 0)) } },
      { name: "press beside a line", input: { a: pt(50, 7), b: pt(50, 7), stroke: stroke("s", line(0, 0, 100, 0)) } },
      { name: "sweep crossing a line", input: { a: pt(50, -5), b: pt(50, 5), stroke: stroke("s", line(0, 0, 100, 0)) } },
      { name: "inside a circle: distance to the ring", input: { a: pt(0, 0), b: pt(10, 0), stroke: stroke("s", circle(0, 0, 50)) } },
      { name: "sweep crossing a ring", input: { a: pt(40, 0), b: pt(60, 0), stroke: stroke("s", circle(0, 0, 50)) } },
      { name: "one-point stroke", input: { a: pt(3, 4), b: pt(3, 4), stroke: stroke("s", freehand([0, 0])) } },
      { name: "inside a square: distance to the nearest side", input: { a: pt(10, 20), b: pt(10, 20), stroke: stroke("s", square(0, 0, 40)) } },
      { name: "triangle edge", input: { a: pt(0, 0), b: pt(0, 0), stroke: stroke("s", triangle(-30, 10, 60, 40)) } },
      ...many("hitTest.segmentToStrokeDistance", 10, (r, index) => ({
        name: `random ${index + 1}`,
        input: { a: r.point(-120, 120), b: r.point(-120, 120), stroke: randomStroke(r, "s") },
      })),
    ],
  },
  {
    fn: "hitTest.sweepTouchesStroke",
    cases: [
      { name: "exactly at reach (radius + half width) touches", input: { a: pt(50, 7), b: pt(50, 7), radius: 5, stroke: stroke("s", line(0, 0, 100, 0), { width: 4 }) } },
      { name: "just outside reach", input: { a: pt(50, 7.125), b: pt(50, 7.125), radius: 5, stroke: stroke("s", line(0, 0, 100, 0), { width: 4 }) } },
      { name: "centre of a big circle does not touch", input: { a: pt(0, 0), b: pt(0, 0), radius: 6, stroke: stroke("s", circle(0, 0, 50)) } },
      { name: "sweep through a ring touches", input: { a: pt(0, 0), b: pt(80, 0), radius: 1, stroke: stroke("s", circle(0, 0, 50)) } },
      { name: "zero radius on the line", input: { a: pt(10, 0), b: pt(10, 0), radius: 0, stroke: stroke("s", line(0, 0, 100, 0), { width: 1 }) } },
    ],
  },
  {
    fn: "hitTest.isClickArtifact",
    cases: [
      { name: "a dot", input: { stroke: stroke("s", freehand([5, 5])), zoomWhenDrawn: 1 } },
      { name: "exactly 8 × 8 px", input: { stroke: stroke("s", freehand([0, 0], [8, 8])), zoomWhenDrawn: 1 } },
      { name: "8.125 px wide", input: { stroke: stroke("s", freehand([0, 0], [8.125, 2])), zoomWhenDrawn: 1 } },
      { name: "small on screen at zoom 0.25", input: { stroke: stroke("s", freehand([0, 0], [30, 30])), zoomWhenDrawn: 0.25 } },
      { name: "large on screen at zoom 4", input: { stroke: stroke("s", freehand([0, 0], [3, 3])), zoomWhenDrawn: 4 } },
      { name: "tall and thin", input: { stroke: stroke("s", line(0, 0, 1, 40)), zoomWhenDrawn: 1 } },
      { name: "tiny circle", input: { stroke: stroke("s", circle(0, 0, 4)), zoomWhenDrawn: 1 } },
    ],
  },
  {
    fn: "hitTest.textBoxAt",
    cases: [
      { name: "inside one box", input: { board: scene(), p: pt(10, 210) } },
      { name: "overlap: the later box wins", input: { board: scene(), p: pt(150, 250) } },
      { name: "on the edge", input: { board: scene(), p: pt(260, 200) } },
      { name: "outside", input: { board: scene(), p: pt(-1, 200) } },
      { name: "empty board", input: { board: board(), p: pt(0, 0) } },
    ],
  },
  {
    fn: "hitTest.imageAt",
    cases: [
      { name: "behind-ink image", input: { board: scene(), p: pt(-40, 310) } },
      { name: "overlap of two behind images: higher order wins", input: { board: scene(), p: pt(60, 360) } },
      { name: "front image beats behind images", input: { board: scene(), p: pt(120, 400) } },
      { name: "outside", input: { board: scene(), p: pt(1000, 1000) } },
      {
        name: "equal order: ids break the tie",
        input: { board: board([], [], [image("b", 0, 0, 10, 10, "front", 3), image("a", 0, 0, 10, 10, "front", 3)]), p: pt(5, 5) },
      },
    ],
  },
  {
    fn: "hitTest.segmentToBoxDistance",
    cases: [
      { name: "press inside", input: { a: pt(10, 10), b: pt(10, 10), box: { height: 20, width: 40, x: 0, y: 0 } } },
      { name: "press on the edge", input: { a: pt(40, 5), b: pt(40, 5), box: { height: 20, width: 40, x: 0, y: 0 } } },
      { name: "press right of the box", input: { a: pt(43, 10), b: pt(43, 10), box: { height: 20, width: 40, x: 0, y: 0 } } },
      { name: "press beyond a corner", input: { a: pt(43, 24), b: pt(43, 24), box: { height: 20, width: 40, x: 0, y: 0 } } },
      { name: "segment straight through, ends outside", input: { a: pt(-10, 10), b: pt(60, 10), box: { height: 20, width: 40, x: 0, y: 0 } } },
      { name: "segment passing above", input: { a: pt(-10, -6), b: pt(60, -6), box: { height: 20, width: 40, x: 0, y: 0 } } },
      { name: "diagonal across a corner", input: { a: pt(30, -10), b: pt(50, 10), box: { height: 20, width: 40, x: 0, y: 0 } } },
      { name: "zero-size box", input: { a: pt(0, 0), b: pt(10, 0), box: { height: 0, width: 0, x: 5, y: 3 } } },
      ...many("hitTest.segmentToBoxDistance", 6, (r, index) => ({
        name: `random ${index + 1}`,
        input: { a: r.point(-120, 120), b: r.point(-120, 120), box: { height: 40, width: 80, x: -20, y: -10 } },
      })),
    ],
  },
  {
    fn: "hitTest.pointInRect",
    cases: [
      { name: "inside", input: { box: { height: 10, width: 20, x: 0, y: 0 }, p: pt(5, 5) } },
      { name: "on the right edge", input: { box: { height: 10, width: 20, x: 0, y: 0 }, p: pt(20, 5) } },
      { name: "on the corner", input: { box: { height: 10, width: 20, x: 0, y: 0 }, p: pt(0, 10) } },
      { name: "outside", input: { box: { height: 10, width: 20, x: 0, y: 0 }, p: pt(20.125, 5) } },
      { name: "zero-size box at the point", input: { box: { height: 0, width: 0, x: 3, y: 3 }, p: pt(3, 3) } },
    ],
  },
  {
    fn: "eraser.strokesTouchedBy",
    cases: [
      { name: "press on the line", input: { a: pt(50, 1), b: pt(50, 1), radius: 6, strokes: scene().strokes } },
      { name: "press in the middle of the circle: nothing", input: { a: pt(200, 0), b: pt(200, 0), radius: 6, strokes: scene().strokes } },
      { name: "sweep across line and scribble", input: { a: pt(30, -20), b: pt(30, 130), radius: 3, strokes: scene().strokes } },
      { name: "long sweep across everything on the row", input: { a: pt(-250, 0), b: pt(600, 20), radius: 6, strokes: scene().strokes } },
      { name: "big radius press reaches the dot", input: { a: pt(280, 300), b: pt(280, 300), radius: 16, strokes: scene().strokes } },
      { name: "just beside the highlighter scribble: not touched", input: { a: pt(40, 96), b: pt(40, 96), radius: 1, strokes: scene().strokes } },
      { name: "no strokes", input: { a: pt(0, 0), b: pt(10, 10), radius: 5, strokes: [] } },
      ...many("eraser.strokesTouchedBy", 8, (r, index) => ({
        name: `random ${index + 1}`,
        input: {
          a: r.point(-120, 120),
          b: r.point(-120, 120),
          radius: r.pick([3, 6, 12.5, 40]),
          strokes: Array.from({ length: 6 }, (_, at) => randomStroke(r, `s${at}`)),
        },
      })),
    ],
  },
  {
    fn: "eraser.textsTouchedBy",
    cases: [
      { name: "press inside a box", input: { a: pt(10, 210), b: pt(10, 210), radius: 6, texts: scene().texts } },
      { name: "press in the overlap: both boxes", input: { a: pt(150, 250), b: pt(150, 250), radius: 6, texts: scene().texts } },
      { name: "press just left of t1, within reach", input: { a: pt(-5, 220), b: pt(-5, 220), radius: 6, texts: scene().texts } },
      { name: "press just left of t1, out of reach", input: { a: pt(-7, 220), b: pt(-7, 220), radius: 6, texts: scene().texts } },
      { name: "sweep crossing both boxes", input: { a: pt(-50, 300), b: pt(400, 230), radius: 3, texts: scene().texts } },
      { name: "sweep passing below t2", input: { a: pt(-50, 330), b: pt(400, 330), radius: 6, texts: scene().texts } },
      { name: "maths box", input: { a: pt(5, 5), b: pt(5, 5), radius: 6, texts: [textBox("m", 0, 0, 120, 60, "$$x^2$$")] } },
      { name: "no text boxes", input: { a: pt(0, 0), b: pt(10, 10), radius: 5, texts: [] } },
    ],
  },
];

// ── selection.ts, content.ts ───────────────────────────────────────────

const filledSquare = stroke("filled", square(0, 0, 100), { fill: "#2563eb", width: 2 });

const selection: Group[] = [
  { fn: "selection.constants", cases: [{ name: "values", input: {} }] },
  {
    fn: "selection.pressHitsStroke",
    cases: [
      { name: "on the ink", input: { p: pt(50, 2), stroke: stroke("s", line(0, 0, 100, 0), { width: 4 }), zoom: 1 } },
      { name: "at the reach limit (8 px + half width)", input: { p: pt(50, 10), stroke: stroke("s", line(0, 0, 100, 0), { width: 4 }), zoom: 1 } },
      { name: "just past the reach", input: { p: pt(50, 10.125), stroke: stroke("s", line(0, 0, 100, 0), { width: 4 }), zoom: 1 } },
      { name: "reach shrinks when zoomed in", input: { p: pt(50, 5), stroke: stroke("s", line(0, 0, 100, 0), { width: 4 }), zoom: 4 } },
      { name: "reach grows when zoomed out", input: { p: pt(50, 60), stroke: stroke("s", line(0, 0, 100, 0), { width: 4 }), zoom: 0.125 } },
      { name: "inside an unfilled square: miss", input: { p: pt(50, 50), stroke: stroke("s", square(0, 0, 100)), zoom: 1 } },
      { name: "inside a filled square: hit", input: { p: pt(50, 50), stroke: filledSquare, zoom: 1 } },
      { name: "inside a filled circle: hit", input: { p: pt(5, 5), stroke: stroke("s", circle(0, 0, 60), { fill: "#ffffff" }), zoom: 1 } },
      { name: "outside the padded box", input: { p: pt(300, 300), stroke: filledSquare, zoom: 1 } },
    ],
  },
  {
    fn: "selection.selectHitAt",
    cases: [
      { name: "text box first", input: { board: scene(), p: pt(150, 250), zoom: 1 } },
      { name: "front image before ink", input: { board: scene(), p: pt(150, 430), zoom: 1 } },
      { name: "ink before a behind image", input: { board: board([stroke("over", line(-40, 320, 100, 320))], [], scene().images), p: pt(0, 321), zoom: 1 } },
      { name: "behind image when nothing else", input: { board: scene(), p: pt(-40, 310), zoom: 1 } },
      { name: "topmost of two overlapping strokes", input: { board: board([stroke("a", line(0, 0, 100, 0)), stroke("b", line(50, -50, 50, 50))]), p: pt(50, 0), zoom: 1 } },
      { name: "nothing there", input: { board: scene(), p: pt(900, -900), zoom: 1 } },
      { name: "empty board", input: { board: board(), p: pt(0, 0), zoom: 1 } },
    ],
  },
  {
    fn: "selection.segmentMeetsRect",
    cases: [
      { name: "end point inside", input: { a: pt(5, 5), b: pt(50, 50), r: rect(0, 0, 10, 10) } },
      { name: "passes through, both ends outside", input: { a: pt(-5, 5), b: pt(15, 5), r: rect(0, 0, 10, 10) } },
      { name: "misses", input: { a: pt(-5, -5), b: pt(15, -1), r: rect(0, 0, 10, 10) } },
      { name: "clips a corner region without crossing an edge properly: touches the corner point", input: { a: pt(-5, 5), b: pt(5, -5), r: rect(0, 0, 10, 10) } },
      { name: "runs along an edge from outside", input: { a: pt(-5, 0), b: pt(-1, 0), r: rect(0, 0, 10, 10) } },
      { name: "diagonal through opposite corners", input: { a: pt(-10, -10), b: pt(20, 20), r: rect(0, 0, 10, 10) } },
    ],
  },
  {
    fn: "selection.strokeMeetsRect",
    cases: [
      { name: "line crossing the rect", input: { rect: rect(40, -10, 60, 10), stroke: stroke("s", line(0, 0, 100, 0)) } },
      { name: "line reached only through half its width", input: { rect: rect(40, 2, 60, 10), stroke: stroke("s", line(0, 0, 100, 0), { width: 4 }) } },
      { name: "line just out of reach", input: { rect: rect(40, 2.125, 60, 10), stroke: stroke("s", line(0, 0, 100, 0), { width: 4 }) } },
      { name: "rect wholly inside a circle: not caught", input: { rect: rect(-10, -10, 10, 10), stroke: stroke("s", circle(0, 0, 50)) } },
      { name: "rect crossing the ring", input: { rect: rect(40, -5, 60, 5), stroke: stroke("s", circle(0, 0, 50)) } },
      { name: "circle wholly inside the rect", input: { rect: rect(-100, -100, 100, 100), stroke: stroke("s", circle(0, 0, 50)) } },
      { name: "rect outside the circle's box", input: { rect: rect(60, 60, 90, 90), stroke: stroke("s", circle(0, 0, 50)) } },
      { name: "rect in the circle's box corner, outside the ring", input: { rect: rect(44, 44, 49, 49), stroke: stroke("s", circle(0, 0, 50), { width: 1 }) } },
      { name: "dot inside", input: { rect: rect(0, 0, 10, 10), stroke: stroke("s", freehand([5, 5])) } },
      { name: "dot outside", input: { rect: rect(0, 0, 10, 10), stroke: stroke("s", freehand([15, 5]), { width: 1 }) } },
      { name: "rect inside a square outline: not caught", input: { rect: rect(20, 20, 40, 40), stroke: stroke("s", square(0, 0, 100)) } },
      { name: "square wholly inside the rect", input: { rect: rect(-5, -5, 105, 105), stroke: stroke("s", square(0, 0, 100)) } },
      ...many("selection.strokeMeetsRect", 10, (r, index) => {
        const a = r.point(-120, 120);
        return { name: `random ${index + 1}`, input: { rect: rect(a.x, a.y, a.x + r.q(0, 120), a.y + r.q(0, 120)), stroke: randomStroke(r, "s") } };
      }),
    ],
  },
  {
    fn: "selection.marqueeSelection",
    cases: [
      { name: "catches ink, text and images", input: { board: scene(), rect: rect(-60, -10, 210, 420) } },
      { name: "empty area", input: { board: scene(), rect: rect(700, 700, 800, 800) } },
      { name: "zero-size marquee on a text box", input: { board: scene(), rect: rect(10, 210, 10, 210) } },
      { name: "everything", input: { board: scene(), rect: rect(-1000, -1000, 1000, 1000) } },
      { name: "touching a text box edge", input: { board: scene(), rect: rect(-50, 150, 0, 200) } },
    ],
  },
  {
    fn: "selection.rectFromPoints",
    cases: [
      { name: "down-right", input: { a: pt(0, 0), b: pt(10, 20) } },
      { name: "up-left", input: { a: pt(10, 20), b: pt(-5, -7) } },
      { name: "same point", input: { a: pt(3, 3), b: pt(3, 3) } },
    ],
  },
  {
    fn: "selection.selectedContent",
    cases: [
      { name: "mixed, in board order whatever the id order", input: { board: scene(), ids: ["i-front", "t2", "circle", "line", "missing"] } },
      { name: "nothing", input: { board: scene(), ids: [] } },
    ],
  },
  {
    fn: "selection.selectionBounds",
    cases: [
      { name: "no ids", input: { board: scene(), ids: [] } },
      { name: "ids that no longer exist", input: { board: scene(), ids: ["gone"] } },
      { name: "one thin stroke: padded by at least 4", input: { board: scene(), ids: ["triangle"] } },
      { name: "one thick stroke: padded by 2 × width", input: { board: scene(), ids: ["square"] } },
      { name: "a text box: no padding", input: { board: scene(), ids: ["t1"] } },
      { name: "ink, text and image together", input: { board: scene(), ids: ["line", "t2", "i-front"] } },
    ],
  },
  {
    fn: "selection.existingIds",
    cases: [
      { name: "drops unknown ids, keeps the given order", input: { board: scene(), ids: ["t2", "nope", "line", "i-back"] } },
      { name: "empty", input: { board: board(), ids: ["a"] } },
    ],
  },
  {
    fn: "selection.moveItems",
    cases: [
      { name: "move ink, text and image", input: { board: scene(), dx: 12.5, dy: -30, ids: ["circle", "right", "t1", "i-front", "scribble"] } },
      { name: "zero move", input: { board: scene(), dx: 0, dy: 0, ids: ["circle"] } },
      { name: "nothing selected", input: { board: scene(), dx: 5, dy: 5, ids: [] } },
    ],
  },
  {
    fn: "selection.scaleItems",
    cases: [
      { name: "scale up around a corner", input: { board: scene(), factor: 1.5, ids: ["circle", "square", "t1", "i-front", "poly", "triangle", "right", "dot"], origin: pt(-110, -110) } },
      { name: "scale down", input: { board: scene(), factor: 0.25, ids: ["line", "t2", "i-back"], origin: pt(300, 300) } },
      { name: "factor 1", input: { board: scene(), factor: 1, ids: ["line"], origin: pt(0, 0) } },
      { name: "scaling down raises a stroke's precision", input: { board: board([stroke("fine", line(0, 0, 10, 10), { precision: 3 }), stroke("old", line(0, 0, 5, 5))]), factor: 0.3, ids: ["fine", "old"], origin: pt(0, 0) } },
      { name: "scaling up keeps the precision", input: { board: board([stroke("fine", line(0, 0, 10, 10), { precision: 3 })]), factor: 4, ids: ["fine"], origin: pt(0, 0) } },
    ],
  },
  {
    fn: "selection.precisionAfterScale",
    cases: [
      { name: "enlarging: unchanged", input: { factor: 2, precision: 2 } },
      { name: "factor 1: unchanged", input: { factor: 1, precision: 2 } },
      { name: "half: one more bit", input: { factor: 0.5, precision: 2 } },
      { name: "just under a half: two more", input: { factor: 0.49, precision: 2 } },
      { name: "a quarter", input: { factor: 0.25, precision: 0 } },
      { name: "a tenth: four more", input: { factor: 0.1, precision: 5 } },
      { name: "capped at 24", input: { factor: 0.001, precision: 20 } },
      { name: "zero factor: unchanged", input: { factor: 0, precision: 2 } },
      { name: "negative factor: unchanged", input: { factor: -0.5, precision: 2 } },
      { name: "a negative precision rises too", input: { factor: 0.5, precision: -6 } },
    ],
  },
  {
    fn: "selection.deleteItems",
    cases: [
      { name: "delete across collections", input: { board: scene(), ids: ["line", "t1", "i-back2", "unknown"] } },
      { name: "no ids", input: { board: scene(), ids: [] } },
    ],
  },
  {
    fn: "selection.addContent",
    cases: [
      {
        name: "appended after what is there",
        input: {
          board: board([stroke("a", line(0, 0, 1, 1))], [textBox("t", 0, 0, 10, 10)], [image("i", 0, 0, 5, 5)]),
          content: { images: [image("i2", 9, 9, 5, 5, "front", 2)], strokes: [stroke("b", circle(0, 0, 3))], texts: [textBox("t2", 5, 5, 10, 10)] },
        },
      },
    ],
  },
  {
    fn: "selection.contentIds",
    cases: [{ name: "strokes, texts, images", input: { content: { images: scene().images, strokes: scene().strokes, texts: scene().texts } } }],
  },
  {
    fn: "selection.cornerScale",
    cases: [
      { name: "pointer on the corner: 1", input: { corner: pt(100, 50), frame: rect(0, 0, 100, 50), minSide: 12, origin: pt(0, 0), pointer: pt(100, 50) } },
      { name: "dragged out along the diagonal", input: { corner: pt(100, 50), frame: rect(0, 0, 100, 50), minSide: 12, origin: pt(0, 0), pointer: pt(200, 100) } },
      { name: "dragged off the diagonal: projection", input: { corner: pt(100, 50), frame: rect(0, 0, 100, 50), minSide: 12, origin: pt(0, 0), pointer: pt(150, 20) } },
      { name: "dragged past the origin: stops at the minimum, never flips", input: { corner: pt(100, 50), frame: rect(0, 0, 100, 50), minSide: 12, origin: pt(0, 0), pointer: pt(-80, -40) } },
      { name: "frame already smaller than the minimum is not forced bigger", input: { corner: pt(10, 5), frame: rect(0, 0, 10, 5), minSide: 12, origin: pt(0, 0), pointer: pt(1, 0.5) } },
      { name: "zero-size frame", input: { corner: pt(5, 5), frame: rect(5, 5, 5, 5), minSide: 12, origin: pt(5, 5), pointer: pt(9, 9) } },
      { name: "frame with a zero side", input: { corner: pt(100, 0), frame: rect(0, 0, 100, 0), minSide: 12, origin: pt(0, 0), pointer: pt(-10, 0) } },
      { name: "north-west handle", input: { corner: pt(0, 0), frame: rect(0, 0, 80, 60), minSide: 3, origin: pt(80, 60), pointer: pt(-40, -30) } },
    ],
  },
  {
    fn: "content.strokeSelectionPad",
    cases: [1, 1.5, 2, 2.5, 20].map((width) => ({ name: `width ${width}`, input: { stroke: stroke("s", line(0, 0, 1, 1), { width }) } })),
  },
  {
    fn: "content.contentBounds",
    cases: [
      { name: "empty", input: { content: { images: [], strokes: [], texts: [] } } },
      { name: "whole scene", input: { content: scene() } },
      { name: "one dot", input: { content: { images: [], strokes: [stroke("d", freehand([5, 5]), { width: 1 })], texts: [] } } },
    ],
  },
  {
    fn: "content.translateContent",
    cases: [
      { name: "move, ids kept", input: { content: scene(), dx: -40, dy: 15.5, freshIds: false } },
      { name: "move with fresh ids", input: { content: scene(), dx: 100, dy: 100, freshIds: true } },
    ],
  },
  {
    fn: "liveEdit.takeItems",
    cases: [
      {
        name: "only the dragged items are taken",
        input: {
          board: board([stroke("a", line(0, 0, 10, 0)), stroke("b", line(0, 5, 10, 5)), stroke("remote", circle(0, 0, 3))], [textBox("t", 0, 0, 10, 10)]),
          from: board([stroke("a", line(50, 50, 60, 50)), stroke("b", line(50, 55, 60, 55))], [textBox("t", 99, 99, 10, 10)]),
          ids: ["a", "t"],
        },
      },
      {
        name: "an item missing from `from` stays",
        input: { board: board([stroke("a", line(0, 0, 10, 0))]), from: board(), ids: ["a"] },
      },
      {
        name: "an item a peer deleted is not brought back",
        input: { board: board([stroke("b", line(0, 5, 10, 5))]), from: board([stroke("a", line(1, 1, 2, 2)), stroke("b", line(7, 7, 8, 8))]), ids: ["a", "b"] },
      },
    ],
  },
];

// ── fill.ts ────────────────────────────────────────────────────────────

const loop = (gapX: number) => freehand([0, 0], [100, 0], [100, 100], [0, 100], [gapX, 0]);
const figureEight = freehand([0, 0], [10, 10], [10, 0], [0, 10], [0, 0]);

const fills: Group[] = [
  {
    fn: "fill.isFillable",
    cases: [
      ...EVERY_GEOMETRY.map(([name, g]) => ({ name, input: { stroke: stroke("s", g) } })),
      { name: "freehand loop that closes exactly", input: { stroke: stroke("s", loop(0)) } },
      { name: "freehand loop, gap just inside the limit (0.2 × diagonal of the painted box)", input: { stroke: stroke("s", loop(28.75), { width: 2 }) } },
      { name: "freehand loop, gap too wide", input: { stroke: stroke("s", loop(40), { width: 2 }) } },
      { name: "thick stroke: gap within 2 × width", input: { stroke: stroke("s", freehand([0, 0], [20, 0], [20, 20], [0, 18]), { width: 20 }) } },
      { name: "two points never close", input: { stroke: stroke("s", freehand([0, 0], [1, 0])) } },
      { name: "circle with zero radius", input: { stroke: stroke("s", circle(0, 0, 0)) } },
    ],
  },
  {
    fn: "fill.pointInPolygonEvenOdd",
    cases: [
      { name: "inside a square", input: { p: pt(5, 5), polygon: [pt(0, 0), pt(10, 0), pt(10, 10), pt(0, 10)] } },
      { name: "outside", input: { p: pt(15, 5), polygon: [pt(0, 0), pt(10, 0), pt(10, 10), pt(0, 10)] } },
      { name: "on the left edge: inside", input: { p: pt(0, 5), polygon: [pt(0, 0), pt(10, 0), pt(10, 10), pt(0, 10)] } },
      { name: "on the right edge: outside", input: { p: pt(10, 5), polygon: [pt(0, 0), pt(10, 0), pt(10, 10), pt(0, 10)] } },
      { name: "level with the top vertices", input: { p: pt(5, 0), polygon: [pt(0, 0), pt(10, 0), pt(10, 10), pt(0, 10)] } },
      { name: "level with the bottom vertices", input: { p: pt(5, 10), polygon: [pt(0, 0), pt(10, 0), pt(10, 10), pt(0, 10)] } },
      { name: "closed ring with the first point repeated", input: { p: pt(5, 5), polygon: [pt(0, 0), pt(10, 0), pt(10, 10), pt(0, 10), pt(0, 0)] } },
      { name: "self-crossing: the doubly wound part is outside", input: { p: pt(5, 5), polygon: [pt(0, 0), pt(20, 0), pt(20, 20), pt(4, 20), pt(4, 4), pt(12, 4), pt(12, 12), pt(0, 12)] } },
      { name: "bow-tie lobe", input: { p: pt(2, 5), polygon: [pt(0, 0), pt(10, 10), pt(10, 0), pt(0, 10)] } },
      { name: "empty polygon", input: { p: pt(0, 0), polygon: [] } },
      { name: "two points", input: { p: pt(1, 1), polygon: [pt(0, 0), pt(2, 2)] } },
      ...many("fill.pointInPolygonEvenOdd", 8, (r, index) => ({
        name: `random ${index + 1}`,
        input: { p: pt(r.q(-60, 60) + 0.0625, r.q(-60, 60) + 0.0625), polygon: Array.from({ length: r.int(3, 8) }, () => r.point(-60, 60)) },
      })),
    ],
  },
  {
    fn: "fill.fillContains",
    cases: [
      { name: "circle: on the rim counts", input: { p: pt(30, 40), stroke: stroke("s", circle(0, 0, 50)) } },
      { name: "circle: outside", input: { p: pt(31, 40), stroke: stroke("s", circle(0, 0, 50)) } },
      { name: "line: never", input: { p: pt(5, 0), stroke: stroke("s", line(0, 0, 10, 0)) } },
      { name: "triangle: under the apex", input: { p: pt(0, 20), stroke: stroke("s", triangle(-30, 0, 60, 40)) } },
      { name: "triangle: beside the apex", input: { p: pt(-25, 5), stroke: stroke("s", triangle(-30, 0, 60, 40)) } },
      { name: "right triangle: inside", input: { p: pt(10, 25), stroke: stroke("s", rightTriangle(0, 0, 50, 30)) } },
      { name: "right triangle: beyond the hypotenuse", input: { p: pt(40, 5), stroke: stroke("s", rightTriangle(0, 0, 50, 30)) } },
      { name: "open freehand loop is closed with a straight line", input: { p: pt(50, 50), stroke: stroke("s", loop(20)) } },
      { name: "figure eight lobe", input: { p: pt(8, 5), stroke: stroke("s", figureEight) } },
    ],
  },
  {
    fn: "fill.regionArea",
    cases: [
      ...EVERY_GEOMETRY.map(([name, g]) => ({ name, input: { geometry: g } })),
      { name: "figure eight cancels out: falls back to its box", input: { geometry: figureEight } },
      { name: "clockwise and counter-clockwise give the same area", input: { geometry: polygon([0, 0], [0, 30], [40, 30], [40, 0]) } },
    ],
  },
  {
    fn: "fill.fillTargetAt",
    cases: [
      {
        name: "nested shapes: the smallest wins",
        input: { board: board([stroke("big", square(0, 0, 100)), stroke("mid", circle(50, 50, 30)), stroke("small", triangle(40, 40, 20, 20))]), p: pt(50, 55) },
      },
      { name: "between the nested shapes", input: { board: board([stroke("big", square(0, 0, 100)), stroke("mid", circle(50, 50, 30))]), p: pt(5, 5) } },
      { name: "equal areas: the earlier stroke wins", input: { board: board([stroke("first", square(0, 0, 10)), stroke("second", square(0, 0, 10))]), p: pt(5, 5) } },
      { name: "open scribble is not a target", input: { board: board([stroke("open", freehand([0, 0], [100, 0], [100, 100]))]), p: pt(80, 20) } },
      { name: "outside everything", input: { board: board([stroke("big", square(0, 0, 100))]), p: pt(-5, 50) } },
      { name: "a line is never a target", input: { board: board([stroke("l", line(0, 0, 10, 10))]), p: pt(5, 5) } },
    ],
  },
  {
    fn: "fill.applyFill",
    cases: [
      { name: "fills the target", input: { board: board([stroke("big", square(0, 0, 100)), stroke("mid", circle(50, 50, 30))]), color: "#e4572e", p: pt(50, 50) } },
      { name: "same colour again: unchanged", input: { board: board([stroke("big", square(0, 0, 100), { fill: "#e4572e" })]), color: "#e4572e", p: pt(50, 50) } },
      { name: "recolour", input: { board: board([stroke("big", square(0, 0, 100), { fill: "#e4572e" })]), color: "#2563eb", p: pt(50, 50) } },
      { name: "colour compared as the exact string", input: { board: board([stroke("big", square(0, 0, 100), { fill: "#E4572E" })]), color: "#e4572e", p: pt(50, 50) } },
      { name: "no target: unchanged", input: { board: board([stroke("big", square(0, 0, 100))]), color: "#e4572e", p: pt(500, 500) } },
    ],
  },
];

// ── layers.ts ──────────────────────────────────────────────────────────

const stack = () => [
  image("b2", 0, 0, 10, 10, "behind", 1),
  image("f1", 0, 0, 10, 10, "front", 0),
  image("b1", 0, 0, 10, 10, "behind", 0),
  image("f3", 0, 0, 10, 10, "front", 2),
  image("f2", 0, 0, 10, 10, "front", 1),
  image("b3", 0, 0, 10, 10, "behind", 2),
];
const tied = () => [image("a", 0, 0, 1, 1, "front", 5), image("b", 0, 0, 1, 1, "front", 5), image("c", 0, 0, 1, 1, "front", 5)];

const layers: Group[] = [
  {
    fn: "layers.imagesInLayer",
    cases: [
      { name: "behind", input: { images: stack(), layer: "behind" } },
      { name: "front", input: { images: stack(), layer: "front" } },
      { name: "equal orders: by id", input: { images: [tied()[2], tied()[0], tied()[1]], layer: "front" } },
      { name: "ids differing in case: upper case sorts first", input: { images: [image("a", 0, 0, 1, 1, "front", 0), image("B", 0, 0, 1, 1, "front", 0)], layer: "front" } },
      { name: "empty layer", input: { images: tied(), layer: "behind" } },
    ],
  },
  { fn: "layers.imagesBackToFront", cases: [{ name: "behind then front", input: { images: stack() } }, { name: "none", input: { images: [] } }] },
  {
    fn: "layers.backOrder",
    cases: [
      { name: "below the backmost", input: { images: stack(), layer: "behind" } },
      { name: "empty layer: 0", input: { images: tied(), layer: "behind" } },
      { name: "fractional orders", input: { images: [image("a", 0, 0, 1, 1, "front", -2.5)], layer: "front" } },
    ],
  },
  {
    fn: "layers.frontOrder",
    cases: [
      { name: "above the frontmost", input: { images: stack(), layer: "front" } },
      { name: "empty layer: 0", input: { images: [], layer: "front" } },
    ],
  },
  {
    fn: "layers.canMoveLayer",
    cases: [
      ...["b1", "b2", "b3", "f1", "f2", "f3", "missing"].flatMap((id) =>
        ([-1, 1] as const).map((direction) => ({ name: `${id} ${direction < 0 ? "back" : "forward"}`, input: { direction, id, images: stack() } }))
      ),
    ],
  },
  {
    fn: "layers.moveLayer",
    cases: [
      ...["b1", "b2", "b3", "f1", "f2", "f3", "missing"].flatMap((id) =>
        ([-1, 1] as const).map((direction) => ({ name: `${id} ${direction < 0 ? "back" : "forward"}`, input: { direction, id, images: stack() } }))
      ),
      { name: "only image: front goes behind the ink", input: { direction: -1, id: "a", images: [image("a", 0, 0, 1, 1, "front", 4)] } },
      { name: "only image: behind comes in front of the ink", input: { direction: 1, id: "a", images: [image("a", 0, 0, 1, 1, "behind", 4)] } },
      { name: "equal orders: steps half a unit", input: { direction: 1, id: "a", images: tied() } },
      { name: "equal orders, moving back", input: { direction: -1, id: "c", images: tied() } },
      { name: "passes between two neighbours: the midpoint", input: { direction: 1, id: "a", images: [image("a", 0, 0, 1, 1, "front", 0), image("b", 0, 0, 1, 1, "front", 1), image("c", 0, 0, 1, 1, "front", 4)] } },
    ],
  },
];

export const GEOMETRY_GROUPS: Group[] = [...geometry, ...camera, ...hit, ...selection, ...fills, ...layers];
