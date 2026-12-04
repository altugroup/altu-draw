// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * The board format (spec §16).
 *
 * A board is three flat collections of items. Every item carries its own id
 * and is self-contained, so the sync layer can merge each one on its own by
 * id. All coordinates and sizes are in board units (1 unit = 1 screen px at
 * 100% zoom).
 *
 * Items are treated as immutable: a change replaces the item object. That
 * lets undo history share unchanged items between steps.
 */

import type { BoardBackground } from "./background";

export const BOARD_VERSION = 1;

export type Point = { x: number; y: number };

/**
 * The stored ink brushes. The stroke eraser is a tool, never stored. A
 * highlighter stroke draws like a pen stroke but is painted beneath every pen
 * stroke (spec §9.1, §13).
 */
export type Brush = "pen" | "highlighter";

/**
 * Stroke geometry, exact for hit-testing and bounds:
 * - `freehand`: the drawn polyline.
 * - `line`: a segment.
 * - `square`: top-left corner and side (side > 0).
 * - `circle`: centre and radius (r > 0).
 * - `triangle`: the isosceles triangle filling this box, apex at top centre.
 * - `rightTriangle`: vertices (x0, y0), (x0, y1), (x1, y1); the right angle
 *   is at (x0, y1).
 * - `polygon`: a closed outline from hold-to-snap (first point repeated last).
 */
export type StrokeGeometry =
  | { kind: "freehand"; points: Point[] }
  | { kind: "line"; from: Point; to: Point }
  | { kind: "square"; side: number; x: number; y: number }
  | { cx: number; cy: number; kind: "circle"; r: number }
  | { h: number; kind: "triangle"; w: number; x: number; y: number }
  | { kind: "rightTriangle"; x0: number; x1: number; y0: number; y1: number }
  | { kind: "polygon"; points: Point[] };

export type GeometryKind = StrokeGeometry["kind"];

export type Stroke = {
  brush: Brush;
  color: string;
  /** Fill colour for closed strokes (spec §9.5); absent when unfilled. */
  fill?: string;
  geometry: StrokeGeometry;
  id: string;
  /** 0.05–1. */
  opacity: number;
  /**
   * The grid the stroke is stored on: 2^-precision board units
   * (spec/board-format.md §4). Set from the zoom the stroke is drawn at and
   * kept when it is moved or copied; raised when it is scaled down. Absent
   * only on strokes from before the binary format (the codec infers one).
   */
  precision?: number;
  /** Line width in board units. */
  width: number;
};

export type TextBox = {
  color: string;
  /** Font size in board units. */
  fontSize: number;
  height: number;
  id: string;
  text: string;
  width: number;
  x: number;
  y: number;
};

/** An image file in storage, named by its content: `{hash}.jpg` or `.png`. */
export type FileRef = {
  format: "jpeg" | "png";
  /** SHA-256 of the file, 64 lower-case hex characters. */
  hash: string;
  /** Pixel size of the file. */
  height: number;
  width: number;
};

/** Which side of the ink an image sits on. */
export type ImageLayer = "behind" | "front";

export type BoardImage = {
  /** The picture: a file in storage. The board never holds image bytes. */
  file: FileRef;
  height: number;
  id: string;
  layer: ImageLayer;
  /**
   * Position within its layer group, lower = further back. A plain number so
   * moving one image between two others only rewrites that image (pick a
   * value between its new neighbours); ties break by id.
   */
  order: number;
  width: number;
  x: number;
  y: number;
};

export type Board = {
  /**
   * The background colour and paper (spec §13). Absent: the default, black
   * with the square grid. Not an undo step; stored as one record.
   */
  background?: BoardBackground;
  images: BoardImage[];
  /** In creation order: later strokes paint over earlier ones. */
  strokes: Stroke[];
  texts: TextBox[];
  version: typeof BOARD_VERSION;
};

/** Content without the board wrapper: stickers and clipboard copies. */
export type BoardContent = Pick<Board, "images" | "strokes" | "texts">;

export const emptyBoard = (): Board => ({
  images: [],
  strokes: [],
  texts: [],
  version: BOARD_VERSION,
});

/** The item collections, by the name sync uses for each kind of record. */
export const BOARD_COLLECTIONS = [
  { kind: "stroke", list: "strokes" },
  { kind: "text", list: "texts" },
  { kind: "image", list: "images" },
] as const;

export type ItemKind = (typeof BOARD_COLLECTIONS)[number]["kind"];
export type CollectionKey = (typeof BOARD_COLLECTIONS)[number]["list"];
export type BoardItem = Stroke | TextBox | BoardImage;
