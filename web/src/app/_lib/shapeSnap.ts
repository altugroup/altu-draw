// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Point as CanvasPoint, StrokeGeometry } from "./board/types";

/** How long the pen must rest at the end of a stroke before it snaps. */
export const SHAPE_SNAP_HOLD_MS = 500;
/** Screen pixels the pen may wander while still counting as holding. */
export const SHAPE_SNAP_HOLD_TOLERANCE_PX = 6;

/**
 * What a held stroke snapped to. Lines and circles keep following the pen
 * until it lifts; a triangle or rectangle is a closed polygon (first corner
 * repeated last) and is frozen.
 */
export type SnappedShape =
  | { geometry: Extract<StrokeGeometry, { kind: "line" }>; shape: "line" }
  | { geometry: Extract<StrokeGeometry, { kind: "circle" }>; shape: "circle" }
  | {
      geometry: Extract<StrokeGeometry, { kind: "polygon" }>;
      shape: "triangle" | "rectangle";
    };

/**
 * Recognise a hand-drawn straight line, circle, triangle or rectangle
 * (spec §7).
 *
 * `minSize` is in board units — anything smaller is a dot or a letter, not a
 * shape, and stays as drawn. Returns null when the stroke is none of these.
 */
export function recognizeShape(
  rawPoints: CanvasPoint[],
  minSize: number
): SnappedShape | null {
  if (rawPoints.length < 3) return null;

  const pathLength = getPathLength(rawPoints);
  if (pathLength < minSize) return null;

  // Hands draw unevenly: slow at the start and end (and the hold itself piles
  // up samples at one spot), fast in the middle. Even spacing stops those
  // clusters from dragging the fit towards them.
  const points = resample(rawPoints, 64);
  const start = points[0];
  const end = points[points.length - 1];

  // Line: the ends are nearly as far apart as the path is long, and no point
  // strays far from the chord between them.
  const chord = Math.hypot(end.x - start.x, end.y - start.y);
  if (chord >= minSize && pathLength / chord < 1.25) {
    const deviation = Math.max(
      ...points.map((point) => distanceToLine(point, start, end))
    );
    if (deviation <= Math.max(chord * 0.12, minSize * 0.3)) {
      return {
        geometry: { from: { ...start }, kind: "line", to: { ...end } },
        shape: "line",
      };
    }
  }

  const polygon = recognizePolygon(points, pathLength, minSize);
  if (polygon) return polygon;

  // Circle: least-squares fit, then require the outline to hug it and the pen
  // to have gone most of the way round (a "C" or an arc stays as drawn).
  const fit = fitCircle(points);
  if (!fit || fit.radius * 2 < minSize * 1.5) return null;
  const { center, radius } = fit;

  const residual = Math.sqrt(
    points.reduce(
      (sum, point) =>
        sum +
        (Math.hypot(point.x - center.x, point.y - center.y) - radius) ** 2,
      0
    ) / points.length
  );
  if (residual / radius > 0.2) return null;

  let swept = 0;
  for (let index = 1; index < points.length; index += 1) {
    let delta =
      Math.atan2(points[index].y - center.y, points[index].x - center.x) -
      Math.atan2(
        points[index - 1].y - center.y,
        points[index - 1].x - center.x
      );
    if (delta > Math.PI) delta -= Math.PI * 2;
    if (delta < -Math.PI) delta += Math.PI * 2;
    swept += delta;
  }
  const gap = Math.hypot(end.x - start.x, end.y - start.y);
  if (Math.abs(swept) < Math.PI * 1.5 && gap > radius * 0.6) return null;

  return {
    geometry: { cx: center.x, cy: center.y, kind: "circle", r: radius },
    shape: "circle",
  };
}

/**
 * A closed outline with three or four straight sides. Corners are found by
 * Douglas–Peucker on the loop; each side must then be straight on its own,
 * which is what keeps a circle (whose "sides" bulge) out.
 */
function recognizePolygon(
  points: CanvasPoint[],
  perimeter: number,
  minSize: number
): SnappedShape | null {
  const start = points[0];
  const end = points[points.length - 1];
  if (Math.hypot(end.x - start.x, end.y - start.y) > perimeter * 0.15) {
    return null;
  }

  // Begin the loop at the point farthest from the middle — always a corner
  // of a triangle or rectangle — so Douglas–Peucker never splits a side.
  const loop = points.slice(0, -1);
  const mid = {
    x: loop.reduce((sum, point) => sum + point.x, 0) / loop.length,
    y: loop.reduce((sum, point) => sum + point.y, 0) / loop.length,
  };
  let first = 0;
  loop.forEach((point, index) => {
    if (
      Math.hypot(point.x - mid.x, point.y - mid.y) >
      Math.hypot(loop[first].x - mid.x, loop[first].y - mid.y)
    ) {
      first = index;
    }
  });
  const ring = [...loop.slice(first), ...loop.slice(0, first), loop[first]];

  const keep = simplify(ring, perimeter * 0.045);
  // Drop corners that sit almost on the line between their neighbours, then
  // the closing duplicate.
  let corners = keep.slice(0, -1).map((index) => ring[index]);
  corners = corners.filter((corner, index) => {
    const before = corners[(index + corners.length - 1) % corners.length];
    const after = corners[(index + 1) % corners.length];
    return (
      distanceToLine(corner, before, after) >
      Math.hypot(after.x - before.x, after.y - before.y) * 0.12
    );
  });
  if (corners.length !== 3 && corners.length !== 4) return null;

  // Every side must be straight: no stretch of the drawing between two
  // corners may bow away from the chord joining them.
  const cornerIndices = corners.map((corner) => ring.indexOf(corner));
  cornerIndices.push(ring.length - 1);
  for (let side = 0; side < corners.length; side += 1) {
    const from = ring[cornerIndices[side]];
    const to = ring[cornerIndices[side + 1]];
    const length = Math.hypot(to.x - from.x, to.y - from.y);
    if (length < minSize * 0.5) return null;
    for (
      let index = cornerIndices[side];
      index <= cornerIndices[side + 1];
      index += 1
    ) {
      if (distanceToLine(ring[index], from, to) > length * 0.12) return null;
    }
  }

  if (corners.length === 3) {
    const triangle = straightenTriangle(corners).map((point) => ({ ...point }));
    return {
      geometry: { kind: "polygon", points: [...triangle, { ...triangle[0] }] },
      shape: "triangle",
    };
  }

  const rectangle = toRectangle(corners);
  return {
    geometry: { kind: "polygon", points: [...rectangle, { ...rectangle[0] }] },
    shape: "rectangle",
  };
}

/** Sides within ~12% of each other become an equilateral triangle. */
function straightenTriangle(corners: CanvasPoint[]) {
  const sides = corners.map((corner, index) => {
    const next = corners[(index + 1) % 3];
    return Math.hypot(next.x - corner.x, next.y - corner.y);
  });
  const mean = (sides[0] + sides[1] + sides[2]) / 3;
  if (sides.some((side) => Math.abs(side - mean) / mean > 0.12)) {
    return corners;
  }

  const center = {
    x: (corners[0].x + corners[1].x + corners[2].x) / 3,
    y: (corners[0].y + corners[1].y + corners[2].y) / 3,
  };
  const radius = mean / Math.sqrt(3);
  // Keep the corner nearest straight up (or whichever the drawing used) and
  // lay the other two at 120° from it, rounding a near-level base to level.
  let angle = Math.atan2(corners[0].y - center.y, corners[0].x - center.x);
  const step = (Math.PI * 2) / 3;
  const snapped = Math.round((angle + Math.PI / 2) / step) * step - Math.PI / 2;
  if (Math.abs(snapped - angle) < (8 * Math.PI) / 180) angle = snapped;
  const turn = Math.sign(cross(corners[0], corners[1], corners[2])) || 1;
  return [0, 1, 2].map((index) => ({
    x: center.x + Math.cos(angle + turn * index * step) * radius,
    y: center.y + Math.sin(angle + turn * index * step) * radius,
  }));
}

/**
 * The rectangle that best matches four drawn corners: its tilt is the mean
 * direction of the sides (folded onto 0–90°), rounded to level when it is
 * within 8°; sides within ~12% of each other make it a square.
 */
function toRectangle(corners: CanvasPoint[]) {
  let sumCos = 0;
  let sumSin = 0;
  corners.forEach((corner, index) => {
    const next = corners[(index + 1) % 4];
    const angle = Math.atan2(next.y - corner.y, next.x - corner.x);
    // ×4 folds the four side directions of a rectangle onto one.
    sumCos += Math.cos(angle * 4);
    sumSin += Math.sin(angle * 4);
  });
  let tilt = Math.atan2(sumSin, sumCos) / 4;
  if (Math.abs(tilt) < (8 * Math.PI) / 180) tilt = 0;

  const center = {
    x: corners.reduce((sum, point) => sum + point.x, 0) / 4,
    y: corners.reduce((sum, point) => sum + point.y, 0) / 4,
  };
  const cos = Math.cos(tilt);
  const sin = Math.sin(tilt);
  const local = corners.map((point) => ({
    u: (point.x - center.x) * cos + (point.y - center.y) * sin,
    v: -(point.x - center.x) * sin + (point.y - center.y) * cos,
  }));
  let halfWidth =
    local.reduce((sum, point) => sum + Math.abs(point.u), 0) / 4;
  let halfHeight =
    local.reduce((sum, point) => sum + Math.abs(point.v), 0) / 4;
  if (
    Math.abs(halfWidth - halfHeight) / Math.max(halfWidth, halfHeight) <
    0.12
  ) {
    halfWidth = halfHeight = (halfWidth + halfHeight) / 2;
  }

  // Walk the corners in the same direction the pen went round.
  const turn = Math.sign(cross(corners[0], corners[1], corners[2])) || 1;
  const startU = Math.sign(local[0].u) || 1;
  const startV = Math.sign(local[0].v) || 1;
  const signs: [number, number][] = [[startU, startV]];
  for (let index = 1; index < 4; index += 1) {
    const [u, v] = signs[index - 1];
    // Rotating a corner sign pair by ±90° steps to the neighbouring corner.
    signs.push(turn > 0 ? [-v, u] : [v, -u]);
  }

  return signs.map(([u, v]) => ({
    x: center.x + u * halfWidth * cos - v * halfHeight * sin,
    y: center.y + u * halfWidth * sin + v * halfHeight * cos,
  }));
}

function cross(a: CanvasPoint, b: CanvasPoint, c: CanvasPoint) {
  return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
}

/** Douglas–Peucker: the indices of the points worth keeping. */
function simplify(points: CanvasPoint[], tolerance: number): number[] {
  const keep = new Set([0, points.length - 1]);
  const stack: [number, number][] = [[0, points.length - 1]];

  while (stack.length > 0) {
    const [from, to] = stack.pop()!;
    let farthest = -1;
    let distance = tolerance;
    for (let index = from + 1; index < to; index += 1) {
      const next = distanceToLine(points[index], points[from], points[to]);
      if (next > distance) {
        distance = next;
        farthest = index;
      }
    }
    if (farthest !== -1) {
      keep.add(farthest);
      stack.push([from, farthest], [farthest, to]);
    }
  }

  return [...keep].sort((a, b) => a - b);
}

function getPathLength(points: CanvasPoint[]) {
  let length = 0;
  for (let index = 1; index < points.length; index += 1) {
    length += Math.hypot(
      points[index].x - points[index - 1].x,
      points[index].y - points[index - 1].y
    );
  }
  return length;
}

/** `count` points spaced evenly along the path. */
function resample(points: CanvasPoint[], count: number) {
  const step = getPathLength(points) / (count - 1);
  const result: CanvasPoint[] = [{ ...points[0] }];
  let carried = 0;

  for (let index = 1; index < points.length; index += 1) {
    let from = points[index - 1];
    const to = points[index];
    let segment = Math.hypot(to.x - from.x, to.y - from.y);

    while (carried + segment >= step && result.length < count) {
      const t = (step - carried) / segment;
      const point = {
        x: from.x + (to.x - from.x) * t,
        y: from.y + (to.y - from.y) * t,
      };
      result.push(point);
      from = point;
      segment = Math.hypot(to.x - from.x, to.y - from.y);
      carried = 0;
    }
    carried += segment;
  }

  if (result.length < count) result.push({ ...points[points.length - 1] });
  return result;
}

/** Algebraic (Kåsa) least-squares circle through the points. */
function fitCircle(points: CanvasPoint[]) {
  const meanX = points.reduce((sum, point) => sum + point.x, 0) / points.length;
  const meanY = points.reduce((sum, point) => sum + point.y, 0) / points.length;
  let suu = 0;
  let svv = 0;
  let suv = 0;
  let suuu = 0;
  let svvv = 0;
  let suvv = 0;
  let svuu = 0;

  for (const point of points) {
    const u = point.x - meanX;
    const v = point.y - meanY;
    suu += u * u;
    svv += v * v;
    suv += u * v;
    suuu += u * u * u;
    svvv += v * v * v;
    suvv += u * v * v;
    svuu += v * u * u;
  }

  const det = suu * svv - suv * suv;
  if (Math.abs(det) < 1e-9) return null;
  const bu = (suuu + suvv) / 2;
  const bv = (svvv + svuu) / 2;
  const uc = (bu * svv - bv * suv) / det;
  const vc = (bv * suu - bu * suv) / det;
  const radius = Math.sqrt(uc * uc + vc * vc + (suu + svv) / points.length);

  return { center: { x: meanX + uc, y: meanY + vc }, radius };
}

function distanceToLine(
  point: CanvasPoint,
  start: CanvasPoint,
  end: CanvasPoint
) {
  const dx = end.x - start.x;
  const dy = end.y - start.y;
  const length = Math.hypot(dx, dy);
  if (length === 0) return Math.hypot(point.x - start.x, point.y - start.y);
  return Math.abs(dy * point.x - dx * point.y + end.x * start.y - end.y * start.x) / length;
}
