// SPDX-License-Identifier: AGPL-3.0-or-later

import { withAlpha } from "../../../app/_lib/board/engine/brushPreview";
import { selectionKey } from "../../../app/_lib/board/engine/contentOps";
import { initialUiState, styleSlotFor, switchStyleSlot } from "../../../app/_lib/board/engine/uiState";
import * as importLayout from "../../../app/_lib/board/importLayout";
import * as files from "../../../app/_lib/board/imports/files";
import * as doubleTap from "../../../app/_lib/board/input/doubleTap";
import * as holdToSnap from "../../../app/_lib/board/input/holdToSnap";
import { keyCommand } from "../../../app/_lib/board/input/keyboard";
import { shouldBlockFinger } from "../../../app/_lib/board/input/palmGuard";
import * as pointers from "../../../app/_lib/board/input/pointers";
import { decidePress } from "../../../app/_lib/board/input/pressPolicy";
import { MIN_SAMPLE_SPACING_PX } from "../../../app/_lib/board/input/strokeCapture";
import * as pencilOnly from "../../../app/_lib/board/pencilOnly";
import { visibleRect } from "../../../app/_lib/board/render/scene";
import { THUMBNAIL_MARGIN, THUMBNAIL_MAX_ZOOM } from "../../../app/_lib/board/render/thumbnail";
import { STICKER_DIGIT_WAIT_MS } from "../../../app/_lib/board/stickerKeys";
import * as text from "../../../app/_lib/board/text";
import * as tools from "../../../app/_lib/board/tools";
import { BOARD_COLLECTIONS, BOARD_VERSION, emptyBoard } from "../../../app/_lib/board/types";
import * as validate from "../../../app/_lib/board/validate";
import * as shapeSnap from "../../../app/_lib/shapeSnap";
import * as stickers from "../../../app/_lib/stickers";
import { resolveParent, type LibraryItem } from "../../../app/_lib/store/library";
import * as lww from "../../../app/_lib/sync/lww";
import { placeBelow } from "../../../app/_lib/ui/floating";
import { MAX_UNDO_STEPS, sameBoard } from "../../../app/_lib/board/history";
import { area, withIds, withWorld, type FnSpec, type In } from "../harness";

/** Rules that are plain functions of their input. */
export const RULE_FNS: FnSpec[] = [
  ...area("holdToSnap", "_lib/shapeSnap.ts", {
    "shapeSnap.constants": {
      input: {},
      kind: "constant",
      output: "{ SHAPE_SNAP_HOLD_MS, SHAPE_SNAP_HOLD_TOLERANCE_PX }",
      run: () => ({
        SHAPE_SNAP_HOLD_MS: shapeSnap.SHAPE_SNAP_HOLD_MS,
        SHAPE_SNAP_HOLD_TOLERANCE_PX: shapeSnap.SHAPE_SNAP_HOLD_TOLERANCE_PX,
      }),
      symbol: "SHAPE_SNAP_HOLD_MS, SHAPE_SNAP_HOLD_TOLERANCE_PX",
    },
    "shapeSnap.recognizeShape": {
      input: { minSize: "number (board units)", rawPoints: "Point[]" },
      notes:
        "Resamples to 64 points and accumulates sums, so results carry more rounding than single formulas: tolerance 1e-6. " +
        "The vectors keep clear of the recognition thresholds, so the shape decision never depends on the last bits.",
      output: "SnappedShape | null",
      run: (i: In) => shapeSnap.recognizeShape(i.rawPoints, i.minSize),
      tolerance: { abs: 1e-6, rel: 1e-6 },
    },
    "holdToSnap.snapMinSize": {
      file: "_lib/board/input/holdToSnap.ts",
      input: { zoom: "number" },
      output: "number",
      run: (i: In) => holdToSnap.snapMinSize(i.zoom),
    },
    "holdToSnap.isStartHold": {
      file: "_lib/board/input/holdToSnap.ts",
      input: { points: "Point[] (board units: the freehand points so far, first point first)", zoom: "number" },
      notes:
        "Hold at stroke start (spec §7): true when every point is within SHAPE_SNAP_HOLD_TOLERANCE_PX (6) screen px of the first point, " +
        "i.e. within 6 / zoom board units, inclusive. No points: false.",
      output: "boolean",
      run: (i: In) => holdToSnap.isStartHold(i.points, i.zoom),
    },
  }),

  ...area("text", "_lib/board/text.ts", {
    "text.constants": {
      input: {},
      kind: "constant",
      output: "{ MIN_BOX_PX, NEW_BOX_PX, TEXT_LINE_HEIGHT, TEXT_PADDING }",
      run: () => ({
        MIN_BOX_PX: text.MIN_BOX_PX,
        NEW_BOX_PX: text.NEW_BOX_PX,
        TEXT_LINE_HEIGHT: text.TEXT_LINE_HEIGHT,
        TEXT_PADDING: text.TEXT_PADDING,
      }),
      symbol: "NEW_BOX_PX, MIN_BOX_PX, TEXT_PADDING, TEXT_LINE_HEIGHT",
    },
    "text.fontSizePx": {
      input: { size: "number (brush size)" },
      output: "number",
      run: (i: In) => text.fontSizePx(i.size),
    },
    "text.newTextBox": {
      input: { at: "Point", color: "string", size: "number", zoom: "number" },
      notes: "The id is new-1.",
      output: "TextBox",
      run: (i: In) => withIds(() => text.newTextBox(i.at, i.color, i.size, i.zoom)),
    },
    "text.isBlankText": {
      input: { box: "TextBox" },
      notes: "Blank = empty after trimming JavaScript whitespace (String.prototype.trim).",
      output: "boolean",
      run: (i: In) => text.isBlankText(i.box),
    },
    "text.resizeBox": {
      input: {
        corner: '"nw" | "ne" | "se" | "sw"',
        dx: "number",
        dy: "number",
        minHeight: "number",
        minWidth: "number",
        start: "TextBox",
      },
      output: "TextBox",
      run: (i: In) => text.resizeBox(i.start, i.corner, i.dx, i.dy, i.minWidth, i.minHeight),
    },
    "text.splitLatex": {
      input: { source: "string" },
      notes: "Indexing is by UTF-16 code unit, as in JavaScript strings.",
      output: 'TextSegment[]: { type: "text", text } | { type: "math", display, tex }',
      run: (i: In) => text.splitLatex(i.source),
    },
    "text.hasLatex": {
      input: { source: "string" },
      output: "boolean",
      run: (i: In) => text.hasLatex(i.source),
    },
  }),

  ...area("tools", "_lib/board/tools.ts", {
    "tools.constants": {
      input: {},
      kind: "constant",
      notes: "Colours and brush ranges come from spec/tokens.json; they are repeated here so a stale token build fails.",
      output:
        "{ DEFAULT_COLOUR, HIGHLIGHTER_STYLE, MIN_SAMPLE_SPACING_PX, OPACITY, PALETTE, QUICK_COLOURS, SHAPE_KEYS, SHAPE_LABELS, SHAPE_ORDER, SIZE }",
      run: () => ({
        DEFAULT_COLOUR: tools.DEFAULT_COLOUR,
        HIGHLIGHTER_STYLE: tools.HIGHLIGHTER_STYLE,
        MIN_SAMPLE_SPACING_PX,
        OPACITY: tools.OPACITY,
        PALETTE: tools.PALETTE,
        QUICK_COLOURS: tools.QUICK_COLOURS,
        SHAPE_KEYS: tools.SHAPE_KEYS,
        SHAPE_LABELS: tools.SHAPE_LABELS,
        SHAPE_ORDER: tools.SHAPE_ORDER,
        SIZE: tools.SIZE,
      }),
      symbol: "QUICK_COLOURS, PALETTE, SIZE, OPACITY, DEFAULT_COLOUR, HIGHLIGHTER_STYLE, SHAPE_KEYS, SHAPE_LABELS, SHAPE_ORDER",
    },
    "tools.clampSize": {
      input: { size: "number" },
      output: "number",
      run: (i: In) => tools.clampSize(i.size),
    },
    "tools.clampOpacity": {
      input: { opacity: "number" },
      output: "number",
      run: (i: In) => tools.clampOpacity(i.opacity),
    },
    "tools.sizeStep": {
      input: { shift: "boolean", size: "number" },
      output: "number",
      run: (i: In) => tools.sizeStep(i.size, i.shift),
    },
    "tools.sizeAfterWheel": {
      input: { deltaY: "number", shift: "boolean", size: "number" },
      output: "number",
      run: (i: In) => tools.sizeAfterWheel(i.size, i.deltaY, i.shift),
    },
    "tools.eraserRadiusPx": {
      input: { size: "number", zoom: "number" },
      output: "number (screen px)",
      run: (i: In) => tools.eraserRadiusPx(i.size, i.zoom),
    },
    "uiState.initialUiState": {
      file: "_lib/board/engine/uiState.ts",
      input: {},
      kind: "constant",
      output: "BoardUiState (the settings every canvas opens with, spec §20)",
      run: () => initialUiState(),
    },
    "uiState.styleSlotFor": {
      file: "_lib/board/engine/uiState.ts",
      input: { brush: "BrushChoice", tool: "ToolMode" },
      notes: "Which colour/size/opacity slot is active (spec §9.4): highlighter only for the Draw tool with the Highlighter brush.",
      output: '"default" | "highlighter"',
      run: (i: In) => styleSlotFor(i.tool, i.brush),
    },
    "uiState.switchStyleSlot": {
      file: "_lib/board/engine/uiState.ts",
      input: {
        patch: "{ brush?: BrushChoice, tool?: ToolMode } (the change)",
        state: "{ brush, color, opacity, size, styleSlots: { default: InkStyle, highlighter: InkStyle }, tool } (InkStyle = { color, opacity, size })",
      },
      notes:
        "The UI-state patch for a tool and/or brush change. Same slot before and after: the patch as given. Another slot: the patch plus the new slot's color, opacity and size, " +
        "and styleSlots with the old slot's entry replaced by the current color, opacity and size.",
      output: "Partial<BoardUiState>",
      run: (i: In) => switchStyleSlot(i.state, i.patch),
    },
  }),

  ...area("validate", "_lib/board/validate.ts", {
    "types.constants": {
      file: "_lib/board/types.ts",
      input: {},
      kind: "constant",
      output: "{ BOARD_COLLECTIONS, BOARD_VERSION, emptyBoard }",
      run: () => ({ BOARD_COLLECTIONS, BOARD_VERSION, emptyBoard: emptyBoard() }),
      symbol: "BOARD_VERSION, BOARD_COLLECTIONS, emptyBoard",
    },
    "validate.isGeometry": {
      input: { value: "any JSON" },
      output: "boolean",
      run: (i: In) => validate.isGeometry(i.value),
    },
    "validate.isStroke": {
      input: { value: "any JSON" },
      output: "boolean",
      run: (i: In) => validate.isStroke(i.value),
    },
    "validate.isTextBox": {
      input: { value: "any JSON" },
      output: "boolean",
      run: (i: In) => validate.isTextBox(i.value),
    },
    "validate.isFileRef": {
      input: { value: "any JSON" },
      notes: "hash is exactly 64 lower-case hex characters; width and height are positive integers.",
      output: "boolean",
      run: (i: In) => validate.isFileRef(i.value),
    },
    "validate.isBoardImage": {
      input: { value: "any JSON" },
      output: "boolean",
      run: (i: In) => validate.isBoardImage(i.value),
    },
    "validate.isItemOfKind": {
      input: { kind: '"stroke" | "text" | "image"', value: "any JSON" },
      output: "boolean",
      run: (i: In) => validate.isItemOfKind(i.kind, i.value),
    },
    "validate.normalizeBoard": {
      input: { raw: "any JSON" },
      notes: "Invalid items are dropped; valid items are kept unchanged (unknown extra fields included).",
      output: "Board",
      run: (i: In) => validate.normalizeBoard(i.raw),
    },
  }),

  ...area("imports", "_lib/board/importLayout.ts", {
    "importLayout.constants": {
      input: {},
      kind: "constant",
      output: "{ DROP_STEP_PX, GAP_RATIO, GRID_COLUMNS, IMPORT_LAYOUT_STORAGE_KEY, IMPORT_TOP_MARGIN_PX }",
      run: () => ({
        DROP_STEP_PX: importLayout.DROP_STEP_PX,
        GAP_RATIO: importLayout.GAP_RATIO,
        GRID_COLUMNS: importLayout.GRID_COLUMNS,
        IMPORT_LAYOUT_STORAGE_KEY: importLayout.IMPORT_LAYOUT_STORAGE_KEY,
        IMPORT_TOP_MARGIN_PX: importLayout.IMPORT_TOP_MARGIN_PX,
      }),
      symbol: "GRID_COLUMNS, GAP_RATIO, DROP_STEP_PX, IMPORT_LAYOUT_STORAGE_KEY, IMPORT_TOP_MARGIN_PX",
    },
    "importLayout.defaultPageWidth": {
      input: { viewWidth: "number | null", zoom: "number" },
      output: "number",
      run: (i: In) => importLayout.defaultPageWidth(i.viewWidth, i.zoom),
    },
    "importLayout.gridLayout": {
      input: { layout: '"horizontal" | "vertical" (optional; horizontal)', pageWidth: "number", pages: "{ height, width }[]" },
      output: "{ height, pages: Placed[], width }",
      run: (i: In) => importLayout.gridLayout(i.pages, i.pageWidth, i.layout),
    },
    "importLayout.parsePageLayout": {
      input: { raw: "string | null" },
      output: '"horizontal" | "vertical" | null',
      run: (i: In) => importLayout.parsePageLayout(i.raw),
    },
    "importLayout.offsetPlaced": {
      input: { dx: "number", dy: "number", pages: "Placed[]" },
      output: "Placed[]",
      run: (i: In) => importLayout.offsetPlaced(i.pages, i.dx, i.dy),
    },
    "importLayout.placeDropped": {
      input: { center: "Point", layout: '"horizontal" | "vertical" (optional; horizontal)', pageWidth: "number", pages: "{ height, width }[]" },
      output: "Placed[]",
      run: (i: In) => importLayout.placeDropped(i.pages, i.pageWidth, i.center, i.layout),
    },
    "importLayout.pasteColumn": {
      input: { board: "Board", fallbackWidth: "number" },
      output: "{ pageWidth, x, y }",
      run: (i: In) => importLayout.pasteColumn(i.board, i.fallbackWidth),
    },
    "importLayout.importCamera": {
      input: { page: "Placed", view: "{ height, width }", zoom: "number" },
      output: "Camera",
      run: (i: In) => importLayout.importCamera(i.page, i.view, i.zoom),
    },
    "files.constants": {
      file: "_lib/board/imports/files.ts",
      input: {},
      kind: "constant",
      output:
        "{ JPEG_QUALITY, PASSTHROUGH_MAX_BYTES, PASSTHROUGH_MAX_EDGE, PASSTHROUGH_TYPES (sorted), PDF_MAX_UPSCALE, PDF_PAGE_LIMIT, PDF_RENDER_EDGE, REENCODE_MAX_EDGE }",
      run: () => ({
        JPEG_QUALITY: files.JPEG_QUALITY,
        PASSTHROUGH_MAX_BYTES: files.PASSTHROUGH_MAX_BYTES,
        PASSTHROUGH_MAX_EDGE: files.PASSTHROUGH_MAX_EDGE,
        PASSTHROUGH_TYPES: files.PASSTHROUGH_TYPES,
        PDF_MAX_UPSCALE: files.PDF_MAX_UPSCALE,
        PDF_PAGE_LIMIT: files.PDF_PAGE_LIMIT,
        PDF_RENDER_EDGE: files.PDF_RENDER_EDGE,
        REENCODE_MAX_EDGE: files.REENCODE_MAX_EDGE,
      }),
      symbol: "PASSTHROUGH_TYPES, PASSTHROUGH_MAX_BYTES, …",
    },
    "files.fileKind": {
      file: "_lib/board/imports/files.ts",
      input: { file: "{ name, type }" },
      output: '"image" | "pdf" | "other"',
      run: (i: In) => files.fileKind(i.file),
    },
    "files.keepsOriginal": {
      file: "_lib/board/imports/files.ts",
      input: { bytes: "number", height: "number", transparent: "boolean: the picture has a pixel with alpha < 255", type: "string", width: "number" },
      notes: "Only a JPEG, or a PNG that really is transparent, of at most 1.5 MiB and 1600 px on its longest edge is stored as it is.",
      output: "boolean",
      run: (i: In) => files.keepsOriginal(i.type, i.bytes, i.width, i.height, i.transparent),
    },
    "files.storedFormat": {
      file: "_lib/board/imports/files.ts",
      input: { transparent: "boolean" },
      notes: "The format a picture is re-encoded to: PNG only when it has transparency.",
      output: '"jpeg" | "png"',
      run: (i: In) => files.storedFormat(i.transparent),
    },
    "files.fitWithin": {
      file: "_lib/board/imports/files.ts",
      input: { height: "number", maxEdge: "number", width: "number" },
      notes: "Rounds like JavaScript's Math.round (half towards +Infinity).",
      output: "{ height, width }",
      run: (i: In) => files.fitWithin(i.width, i.height, i.maxEdge),
    },
    "files.pdfScale": {
      file: "_lib/board/imports/files.ts",
      input: { height: "number", width: "number" },
      output: "number",
      run: (i: In) => files.pdfScale(i.width, i.height),
    },
    "files.messages": {
      file: "_lib/board/imports/files.ts",
      input: { args: "(string | number)[]", key: "one of the message names" },
      notes: "The notice texts of spec §19. “…” is U+2026.",
      output: "string",
      run: (i: In) =>
        (files.messages as unknown as Record<string, (...args: unknown[]) => string>)[i.key](...i.args),
    },
  }),

  ...area("input", "_lib/board/input/pressPolicy.ts", {
    "pressPolicy.decidePress": {
      input: { facts: "PressFacts" },
      output: "PressDecision",
      run: (i: In) => decidePress(i.facts),
    },
    "doubleTap.speckIds": {
      file: "_lib/board/input/doubleTap.ts",
      input: { candidates: "{ stroke, zoom }[]", rect: "{ height, width, x, y }" },
      output: "string[] (ids, sorted)",
      run: (i: In) => doubleTap.speckIds(i.candidates, i.rect),
    },
    "palmGuard.shouldBlockFinger": {
      file: "_lib/board/input/palmGuard.ts",
      input: { lastPenAt: "number (ms; -Infinity when no pen yet)", touchStartedAt: "number (ms)" },
      output: "boolean",
      run: (i: In) => shouldBlockFinger(i.touchStartedAt, i.lastPenAt),
    },
    "keyboard.keyCommand": {
      file: "_lib/board/input/keyboard.ts",
      input: { event: "{ altKey, ctrlKey, key, metaKey, shiftKey }", typing: "boolean" },
      output: "KeyCommand | null",
      run: (i: In) => keyCommand(i.event, i.typing),
    },
    "pointers.pointerKind": {
      file: "_lib/board/input/pointers.ts",
      input: { event: "{ pointerType: string }" },
      output: '"mouse" | "pen" | "touch"',
      run: (i: In) => pointers.pointerKind(i.event),
    },
    "pointers.hasModifier": {
      file: "_lib/board/input/pointers.ts",
      input: { event: "{ altKey, ctrlKey, metaKey, shiftKey }" },
      output: "boolean",
      run: (i: In) => pointers.hasModifier(i.event),
    },
    "pencilOnly.parsePencilOnly": {
      file: "_lib/board/pencilOnly.ts",
      input: { raw: "string | null (the stored entry)" },
      output: "PencilOnlyState",
      run: (i: In) => pencilOnly.parsePencilOnly(i.raw),
    },
    "pencilOnly.afterPenPress": {
      file: "_lib/board/pencilOnly.ts",
      input: { state: "PencilOnlyState" },
      output: "{ armed: boolean, state: PencilOnlyState }",
      run: (i: In) => pencilOnly.afterPenPress(i.state),
    },
    "stickerKeys.constants": {
      file: "_lib/board/stickerKeys.ts",
      input: {},
      kind: "constant",
      output: "{ RECENT_WINDOW_MS, STICKER_DIGIT_WAIT_MS }",
      run: () => ({ RECENT_WINDOW_MS: doubleTap.RECENT_WINDOW_MS, STICKER_DIGIT_WAIT_MS }),
      symbol: "STICKER_DIGIT_WAIT_MS (and doubleTap.RECENT_WINDOW_MS)",
    },
  }),

  ...area("history", "_lib/board/history.ts", {
    "history.constants": {
      input: {},
      kind: "constant",
      output: "{ MAX_UNDO_STEPS }",
      run: () => ({ MAX_UNDO_STEPS }),
      symbol: "MAX_UNDO_STEPS",
    },
    "history.sameBoard": {
      input: {
        a: "TokenBoard",
        b: "TokenBoard",
        items: "{ [token]: BoardItem }",
        sameObject: "boolean: b is the very same board value as a",
      },
      notes:
        "Items are compared by identity in TypeScript. In the vectors an item is named by a token; the same token is the same item, " +
        "and two different tokens never have equal values, so comparing by value gives the same answers.",
      output: "boolean",
      run: (i: In) => {
        const a = tokenBoard(i.items, i.a);
        return sameBoard(a, i.sameObject ? a : tokenBoard(i.items, i.b));
      },
    },
  }),

  ...area("merge", "_lib/sync/lww.ts", {
    "lww.isNewer": {
      input: { a: "Stamp { c, p }", b: "Stamp" },
      notes: "Device ids compare as UTF-16 code units (plain string >).",
      output: "boolean",
      run: (i: In) => lww.isNewer(i.a, i.b),
    },
    "library.resolveParent": {
      file: "_lib/store/library.ts",
      input: { item: "LibraryItem", items: "LibraryItem[] (the whole library)" },
      notes: "Where an item really sits: a missing parent, a parent that is not a folder, or a loop puts it at the top level (null).",
      output: "string | null",
      run: (i: In) => resolveParent(i.item, new Map((i.items as LibraryItem[]).map((item) => [item.id, item]))),
      symbol: "resolveParent",
    },
  }),

  ...area("ui", "_lib/ui/floating.ts", {
    "floating.placeBelow": {
      input: {
        insets: "{ bottom, left, right, top }",
        panelWidth: "number",
        trigger: "{ bottom, left, right }",
        viewport: "{ height, width }",
      },
      output: "Placement { left? | right?, maxHeight, maxWidth, top }",
      run: (i: In) => placeBelow(i.trigger, i.viewport, i.insets, i.panelWidth),
    },
    "brushPreview.withAlpha": {
      file: "_lib/board/engine/brushPreview.ts",
      input: { alpha: "number", hex: "string" },
      notes: "The number is written as JavaScript prints it (shortest round-trip).",
      output: "string",
      run: (i: In) => withAlpha(i.hex, i.alpha),
    },
    "contentOps.selectionKey": {
      file: "_lib/board/engine/contentOps.ts",
      input: { ids: "string[]" },
      notes: "Ids sorted as UTF-16 code units, joined by commas.",
      output: "string",
      run: (i: In) => selectionKey(i.ids),
    },
    "stickers.createSticker": {
      file: "_lib/stickers.ts",
      input: { bounds: "{ height, width, x, y }", content: "BoardContent", now: "number (ms)", number: "number" },
      notes: "The sticker id is new-1; createdAt is the clock (`now`).",
      output: "Sticker",
      run: (i: In) => withWorld(() => stickers.createSticker(i.content, i.bounds, i.number), i.now),
    },
    "stickers.instantiateSticker": {
      file: "_lib/stickers.ts",
      input: { center: "Point", sticker: "Sticker" },
      notes: "Fresh ids as in content.translateContent.",
      output: "BoardContent",
      run: (i: In) => withIds(() => stickers.instantiateSticker(i.sticker, i.center)),
    },
  }),

  ...area("render", "_lib/board/render/scene.ts", {
    "render.constants": {
      file: "_lib/board/render/thumbnail.ts",
      input: {},
      kind: "constant",
      output: "{ THUMBNAIL_MARGIN, THUMBNAIL_MAX_ZOOM }",
      run: () => ({ THUMBNAIL_MARGIN, THUMBNAIL_MAX_ZOOM }),
      symbol: "THUMBNAIL_MARGIN, THUMBNAIL_MAX_ZOOM",
    },
    "scene.visibleRect": {
      input: { camera: "Camera", viewport: "{ dpr, height, width }" },
      output: "Rect (board units)",
      run: (i: In) => visibleRect(i.camera, i.viewport),
    },
  }),
];

export type TokenBoard = { images: string[]; strokes: string[]; texts: string[] };

/** A board made of the pool's item objects, so identity follows the tokens. */
export function tokenBoard(items: Record<string, unknown>, board: TokenBoard) {
  const pick = (tokens: string[]) =>
    tokens.map((token) => {
      if (!(token in items)) throw new Error(`unknown item token ${token}`);
      return items[token];
    });
  return {
    images: pick(board.images),
    strokes: pick(board.strokes),
    texts: pick(board.texts),
    version: 1,
  } as unknown as import("../../../app/_lib/board/types").Board;
}
