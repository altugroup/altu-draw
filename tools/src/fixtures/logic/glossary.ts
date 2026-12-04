// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * The types the vector inputs and outputs are made of, in words. Written
 * into fixtures/logic/index.json. The TypeScript definitions are in
 * web/src/app/_lib/board/types.ts and next to each function.
 */
export const GLOSSARY: Record<string, string> = {
  Point: "{ x, y } in board units unless a field says screen px",
  Rect: "{ minX, minY, maxX, maxY }",
  Camera: "{ x, y, zoom }: screen = board × zoom + (x, y)",
  StrokeGeometry:
    'one of { kind: "freehand", points: Point[] } | { kind: "polygon", points: Point[] (first repeated last) } | { kind: "line", from, to } | ' +
    '{ kind: "square", x, y, side } | { kind: "circle", cx, cy, r } | { kind: "triangle", x, y, w, h } | { kind: "rightTriangle", x0, y0, x1, y1 }',
  ShapeKind: '"line" | "square" | "circle" | "triangle" | "rightTriangle"',
  ShapeChoice: '"freehand" | ShapeKind',
  Stroke: '{ id, brush: "pen" | "highlighter", color, opacity, width, geometry: StrokeGeometry, fill?, precision? } — `fill` is absent when unfilled, never null; `precision` (integer −16…24) is the grid the stroke is stored on (spec/board-format.md §4), set when it is drawn',
  TextBox: "{ id, text, color, x, y, width, height, fontSize }",
  ImageLayer: '"behind" | "front"',
  FileRef: '{ format: "jpeg" | "png", hash: 64 lower-case hex (SHA-256 of the file), width, height: the file\'s pixel size }',
  BoardImage: "{ id, file: FileRef, layer: ImageLayer, order, x, y, width, height }",
  BoardItem: "Stroke | TextBox | BoardImage",
  Board: "{ version: 1, strokes: Stroke[], texts: TextBox[], images: BoardImage[] }",
  BoardContent: "{ strokes, texts, images } (a Board without the version; extra fields are ignored)",
  TokenBoard: "{ strokes: token[], texts: token[], images: token[] } — items named by their key in the case's `items` pool",
  SnappedShape:
    '{ shape: "line", geometry: line } | { shape: "circle", geometry: circle } | { shape: "triangle" | "rectangle", geometry: polygon }',
  PressFacts: "{ imageActive, kind, modifier, open: { kind, pointerId } | null, otherFingerDown, pencilOnly, pointerId, pressConsumed }",
  PressDecision: '{ type: "pass" | "ignore" } | { type: "consume" | "deactivate-image" | "tool", discardOpen: boolean }',
  KeyCommand:
    '{ type: "escape" | "delete" | "undo" | "redo" | "toggle-hints" | "new-text" | "home" } | { type: "layer", direction } | { type: "digit", digit } | ' +
    '{ type: "tool", tool } | { type: "brush", brush } | { type: "shape", shape }',
  PencilOnlyState: "{ enabled, penSeen, userChose }",
  Stamp: "{ c: Lamport clock, p: device id }",
  LiveRecord: '{ id, k: "stroke" | "text" | "image", d: the item, extra?: hex, c, p, oc, op } | { id, k: "unknown", kind, raw: hex, c, p, oc, op } — c/p last write, oc/op creation (paint order)',
  Tombstone: "{ id, c, p, x: 1 } — a deleted item: only its id and the stamp of the deletion",
  BoardRecord: "LiveRecord | Tombstone",
  RecordSet: "{ records: LiveRecord[] by (oc, op, id), tombstones: Tombstone[] by (c, p, id) }",
  LibraryItem: '{ id, kind: "folder" | "canvas", name, parentId: string | null, createdAt, sortOrder }',
  Placed: "{ x, y, width, height }",
  Sticker: "{ id, number, createdAt, width, height, strokes, texts, images } with the content's top-left at (0, 0)",
  BoardUiState:
    "{ activeImageId, brush, canRedo, canUndo, color, editingTextId, grid, hints, importError, importProgress, importWarnings, latex, marquee, notice, opacity, savedSticker, selection, shape, size, tool, zoom }",
  Snapshot:
    "{ at (ms), board, camera, history: { index, length }, lastPointer, live: Stroke | null, pencilOnly, pressConsumed, preview: { diameter, x, y } | null, " +
    "sync: { commit, saveSoon } (calls so far), ui: BoardUiState, unsaved: boolean (the live board differs from the current undo step, item by item) }",
  DrawOp: "one resolved drawing operation; see README.md § Draw lists",
};
