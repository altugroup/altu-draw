// SPDX-License-Identifier: AGPL-3.0-or-later

import { parseBackground } from "./background";
import {
  BOARD_VERSION,
  type Board,
  type BoardImage,
  type FileRef,
  type ItemKind,
  type Point,
  type Stroke,
  type StrokeGeometry,
  type TextBox,
} from "./types";

/**
 * Runtime checks for board data that arrives from storage or another device.
 * Anything that doesn't match the current format (including boards written by
 * older builds) is dropped item by item instead of crashing the renderer.
 */

const isNum = (value: unknown): value is number =>
  typeof value === "number" && Number.isFinite(value);

const isStr = (value: unknown): value is string => typeof value === "string";

const isObj = (value: unknown): value is Record<string, unknown> =>
  typeof value === "object" && value !== null && !Array.isArray(value);

const isPoint = (value: unknown): value is Point =>
  isObj(value) && isNum(value.x) && isNum(value.y);

const isPoints = (value: unknown, min: number): value is Point[] =>
  Array.isArray(value) && value.length >= min && value.every(isPoint);

export function isGeometry(value: unknown): value is StrokeGeometry {
  if (!isObj(value)) return false;
  switch (value.kind) {
    case "freehand":
      return isPoints(value.points, 1);
    case "polygon":
      return isPoints(value.points, 3);
    case "line":
      return isPoint(value.from) && isPoint(value.to);
    case "square":
      return isNum(value.x) && isNum(value.y) && isNum(value.side) && value.side > 0;
    case "circle":
      return isNum(value.cx) && isNum(value.cy) && isNum(value.r) && value.r > 0;
    case "triangle":
      return (
        isNum(value.x) && isNum(value.y) && isNum(value.w) && isNum(value.h) &&
        value.w > 0 && value.h > 0
      );
    case "rightTriangle":
      return isNum(value.x0) && isNum(value.y0) && isNum(value.x1) && isNum(value.y1);
    default:
      return false;
  }
}

export const isStroke = (value: unknown): value is Stroke =>
  isObj(value) &&
  isStr(value.id) &&
  (value.brush === "pen" || value.brush === "highlighter") &&
  isStr(value.color) &&
  isNum(value.width) &&
  value.width > 0 &&
  isNum(value.opacity) &&
  (value.fill === undefined || isStr(value.fill)) &&
  (value.precision === undefined ||
    (Number.isInteger(value.precision) && (value.precision as number) >= -16 && (value.precision as number) <= 24)) &&
  isGeometry(value.geometry);

export const isTextBox = (value: unknown): value is TextBox =>
  isObj(value) &&
  isStr(value.id) &&
  isStr(value.text) &&
  isStr(value.color) &&
  isNum(value.x) &&
  isNum(value.y) &&
  isNum(value.width) &&
  isNum(value.height) &&
  isNum(value.fontSize);

export const isFileRef = (value: unknown): value is FileRef =>
  isObj(value) &&
  isStr(value.hash) &&
  /^[0-9a-f]{64}$/.test(value.hash) &&
  (value.format === "jpeg" || value.format === "png") &&
  Number.isInteger(value.width) &&
  Number.isInteger(value.height) &&
  (value.width as number) > 0 &&
  (value.height as number) > 0;

export const isBoardImage = (value: unknown): value is BoardImage =>
  isObj(value) &&
  isStr(value.id) &&
  isFileRef(value.file) &&
  (value.layer === "behind" || value.layer === "front") &&
  isNum(value.order) &&
  isNum(value.x) &&
  isNum(value.y) &&
  isNum(value.width) &&
  isNum(value.height);

export function isItemOfKind(kind: ItemKind, value: unknown): boolean {
  if (kind === "stroke") return isStroke(value);
  if (kind === "text") return isTextBox(value);
  return isBoardImage(value);
}

/** A well-formed board from whatever was stored; invalid items are dropped. */
export function normalizeBoard(raw: unknown): Board {
  const source = isObj(raw) ? raw : {};
  const list = <T>(value: unknown, check: (item: unknown) => item is T): T[] =>
    Array.isArray(value) ? value.filter(check) : [];
  const background = parseBackground(source.background);
  return {
    ...(background ? { background } : {}),
    images: list(source.images, isBoardImage),
    strokes: list(source.strokes, isStroke),
    texts: list(source.texts, isTextBox),
    version: BOARD_VERSION,
  };
}
