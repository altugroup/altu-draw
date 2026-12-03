// SPDX-License-Identifier: AGPL-3.0-or-later

import { contentBounds } from "./content";
import { fillContains } from "./fill";
import {
  distance,
  geometryBounds,
  outlinePolyline,
  padRect,
  rectsOverlap,
  scaleGeometry,
  segmentDistance,
  translateGeometry,
  type Rect,
} from "./geometry";
import { segmentToStrokeDistance } from "./hitTest";
import { imagesInLayer } from "./layers";
import type { Board, BoardContent, BoardImage, Point, Stroke, TextBox } from "./types";

/**
 * The Select tool's maths (spec §9.7): what a press hits, what a marquee
 * catches, the selection's frame, and moving, scaling and deleting the
 * selected items. Pure; all lengths in board units unless named `…Px`.
 *
 * A selection is a list of item ids. Ids are unique across all three
 * collections, so one flat list is enough.
 */

/** A press reaches ink this far (screen px) beyond half its width. */
export const SELECT_REACH_PX = 8;
/** The frame's smaller side never shrinks below this on screen. */
export const MIN_SELECTION_SIDE_PX = 12;

const boxRect = (box: { height: number; width: number; x: number; y: number }): Rect => ({
  maxX: box.x + box.width,
  maxY: box.y + box.height,
  minX: box.x,
  minY: box.y,
});

const inRect = (p: Point, r: Rect) => p.x >= r.minX && p.x <= r.maxX && p.y >= r.minY && p.y <= r.maxY;

// ── Press hit-test ─────────────────────────────────────────────────────

/** Whether a press at `p` lands on the stroke's ink (or its fill). */
export function pressHitsStroke(stroke: Stroke, p: Point, zoom: number): boolean {
  const reach = SELECT_REACH_PX / zoom + stroke.width / 2;
  const box = padRect(geometryBounds(stroke.geometry), reach);
  if (!inRect(p, box)) return false;
  if (segmentToStrokeDistance(stroke, p, p) <= reach) return true;
  return stroke.fill !== undefined && fillContains(stroke, p);
}

/**
 * The item a Select press at `p` picks, topmost first: a text box, then an
 * image in front of the ink, then ink, then an image behind the ink.
 */
export function selectHitAt(board: Board, p: Point, zoom: number): string | null {
  for (let index = board.texts.length - 1; index >= 0; index -= 1) {
    if (inRect(p, boxRect(board.texts[index]))) return board.texts[index].id;
  }
  const topmostImage = (images: BoardImage[]) => {
    for (let index = images.length - 1; index >= 0; index -= 1) {
      if (inRect(p, boxRect(images[index]))) return images[index].id;
    }
    return null;
  };
  const front = topmostImage(imagesInLayer(board.images, "front"));
  if (front) return front;
  for (let index = board.strokes.length - 1; index >= 0; index -= 1) {
    if (pressHitsStroke(board.strokes[index], p, zoom)) return board.strokes[index].id;
  }
  return topmostImage(imagesInLayer(board.images, "behind"));
}

// ── Marquee ────────────────────────────────────────────────────────────

/** Whether segment a–b meets the rectangle (inside or crossing an edge). */
export function segmentMeetsRect(a: Point, b: Point, r: Rect): boolean {
  if (inRect(a, r) || inRect(b, r)) return true;
  const corners = [
    { x: r.minX, y: r.minY },
    { x: r.maxX, y: r.minY },
    { x: r.maxX, y: r.maxY },
    { x: r.minX, y: r.maxY },
  ];
  for (let index = 0; index < 4; index += 1) {
    if (segmentDistance(a, b, corners[index], corners[(index + 1) % 4]) === 0) return true;
  }
  return false;
}

/**
 * Whether the stroke's drawn outline intersects the rectangle or lies inside
 * it, by its geometry (spec §9.7, §18.15). A circle counts only by its ring:
 * a rectangle drawn wholly inside a circle does not catch it.
 */
export function strokeMeetsRect(stroke: Stroke, rect: Rect): boolean {
  const r = padRect(rect, stroke.width / 2);
  const geometry = stroke.geometry;
  if (!rectsOverlap(geometryBounds(geometry), r)) return false;
  if (geometry.kind === "circle") {
    const c = { x: geometry.cx, y: geometry.cy };
    const nearest = {
      x: Math.min(Math.max(c.x, r.minX), r.maxX),
      y: Math.min(Math.max(c.y, r.minY), r.maxY),
    };
    const near = distance(c, nearest);
    const far = Math.max(
      ...[
        { x: r.minX, y: r.minY },
        { x: r.maxX, y: r.minY },
        { x: r.maxX, y: r.maxY },
        { x: r.minX, y: r.maxY },
      ].map((corner) => distance(c, corner))
    );
    return near <= geometry.r && geometry.r <= far;
  }
  const points = outlinePolyline(geometry);
  if (points.length === 1) return inRect(points[0], r);
  for (let index = 1; index < points.length; index += 1) {
    if (segmentMeetsRect(points[index - 1], points[index], r)) return true;
  }
  return false;
}

/** Every item a marquee over `rect` selects. */
export function marqueeSelection(board: Board, rect: Rect): string[] {
  const ids: string[] = [];
  for (const stroke of board.strokes) if (strokeMeetsRect(stroke, rect)) ids.push(stroke.id);
  for (const box of board.texts) if (rectsOverlap(boxRect(box), rect)) ids.push(box.id);
  for (const image of board.images) if (rectsOverlap(boxRect(image), rect)) ids.push(image.id);
  return ids;
}

/** The normalised rectangle between two corner points. */
export const rectFromPoints = (a: Point, b: Point): Rect => ({
  maxX: Math.max(a.x, b.x),
  maxY: Math.max(a.y, b.y),
  minX: Math.min(a.x, b.x),
  minY: Math.min(a.y, b.y),
});

// ── Selected content ───────────────────────────────────────────────────

/** The selected items, in board order. */
export function selectedContent(board: Board, ids: readonly string[]): BoardContent {
  const set = new Set(ids);
  return {
    images: board.images.filter((item) => set.has(item.id)),
    strokes: board.strokes.filter((item) => set.has(item.id)),
    texts: board.texts.filter((item) => set.has(item.id)),
  };
}

/** The selection frame: the selected items' combined (padded) box. */
export const selectionBounds = (board: Board, ids: readonly string[]): Rect | null =>
  ids.length === 0 ? null : contentBounds(selectedContent(board, ids));

/** Only the ids that still exist on the board. */
export function existingIds(board: Board, ids: readonly string[]): string[] {
  const all = new Set<string>();
  for (const item of board.strokes) all.add(item.id);
  for (const item of board.texts) all.add(item.id);
  for (const item of board.images) all.add(item.id);
  return ids.filter((id) => all.has(id));
}

// ── Transforms ─────────────────────────────────────────────────────────

function mapSelected(
  board: Board,
  ids: readonly string[],
  maps: {
    image: (item: BoardImage) => BoardImage;
    stroke: (item: Stroke) => Stroke;
    text: (item: TextBox) => TextBox;
  }
): Board {
  const set = new Set(ids);
  return {
    ...board,
    images: board.images.map((item) => (set.has(item.id) ? maps.image(item) : item)),
    strokes: board.strokes.map((item) => (set.has(item.id) ? maps.stroke(item) : item)),
    texts: board.texts.map((item) => (set.has(item.id) ? maps.text(item) : item)),
  };
}

/** The selected items moved by (dx, dy). */
export function moveItems(board: Board, ids: readonly string[], dx: number, dy: number): Board {
  if (dx === 0 && dy === 0) return board;
  return mapSelected(board, ids, {
    image: (item) => ({ ...item, x: item.x + dx, y: item.y + dy }),
    stroke: (item) => ({ ...item, geometry: translateGeometry(item.geometry, dx, dy) }),
    text: (item) => ({ ...item, x: item.x + dx, y: item.y + dy }),
  });
}

/**
 * A stroke's precision after scaling by `factor` (spec/board-format.md
 * §4.2): shrinking raises it by the smallest k with 2^k ≥ 1/factor, capped
 * at 24, so the smaller stroke keeps its detail. Enlarging leaves it.
 */
export function precisionAfterScale(precision: number, factor: number): number {
  if (!(factor > 0) || factor >= 1) return precision;
  let k = 0;
  let power = 1;
  while (power * factor < 1 && k < 40) {
    power *= 2;
    k += 1;
  }
  return Math.min(24, precision + k);
}

/**
 * The selected items scaled by `factor` around `origin`: point positions,
 * stroke widths, text boxes (position, size, font size) and images.
 */
export function scaleItems(board: Board, ids: readonly string[], origin: Point, factor: number): Board {
  if (factor === 1) return board;
  const s = (x: number, y: number) => ({
    x: origin.x + (x - origin.x) * factor,
    y: origin.y + (y - origin.y) * factor,
  });
  return mapSelected(board, ids, {
    image: (item) => ({ ...item, ...s(item.x, item.y), height: item.height * factor, width: item.width * factor }),
    stroke: (item) => ({
      ...item,
      geometry: scaleGeometry(item.geometry, origin, factor),
      ...(item.precision === undefined ? {} : { precision: precisionAfterScale(item.precision, factor) }),
      width: item.width * factor,
    }),
    text: (item) => ({
      ...item,
      ...s(item.x, item.y),
      fontSize: item.fontSize * factor,
      height: item.height * factor,
      width: item.width * factor,
    }),
  });
}

/** The board without the given items. */
export function deleteItems(board: Board, ids: readonly string[]): Board {
  if (ids.length === 0) return board;
  const set = new Set(ids);
  const keep = <T extends { id: string }>(list: T[]) =>
    list.some((item) => set.has(item.id)) ? list.filter((item) => !set.has(item.id)) : list;
  return { ...board, images: keep(board.images), strokes: keep(board.strokes), texts: keep(board.texts) };
}

/** Add content to the board (strokes on top, texts last, images kept as given). */
export const addContent = (board: Board, content: BoardContent): Board => ({
  ...board,
  images: [...board.images, ...content.images],
  strokes: [...board.strokes, ...content.strokes],
  texts: [...board.texts, ...content.texts],
});

/** Every id in the content. */
export const contentIds = (content: BoardContent): string[] => [
  ...content.strokes.map((item) => item.id),
  ...content.texts.map((item) => item.id),
  ...content.images.map((item) => item.id),
];

/**
 * Uniform scale for a corner drag (spec §9.7): the pointer's projection onto
 * the frame's diagonal from the fixed `origin` to the dragged `corner`.
 * Never flips, and stops when the smaller side reaches `minSide`.
 */
export function cornerScale(origin: Point, corner: Point, pointer: Point, frame: Rect, minSide: number): number {
  const d = { x: corner.x - origin.x, y: corner.y - origin.y };
  const lengthSq = d.x * d.x + d.y * d.y;
  if (lengthSq === 0) return 1;
  const raw = ((pointer.x - origin.x) * d.x + (pointer.y - origin.y) * d.y) / lengthSq;
  const smaller = Math.min(frame.maxX - frame.minX, frame.maxY - frame.minY);
  // A frame already below the limit is never forced bigger.
  const min = smaller > 0 ? Math.min(1, minSide / smaller) : 0;
  return Math.max(raw, min, 1e-6);
}
