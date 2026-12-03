// SPDX-License-Identifier: AGPL-3.0-or-later

import { BrushPreview, type PreviewLook } from "../../../app/_lib/board/engine/brushPreview";
import type { Camera } from "../../../app/_lib/board/camera";
import { History } from "../../../app/_lib/board/history";
import { RecentStrokes } from "../../../app/_lib/board/input/doubleTap";
import { GestureTracker } from "../../../app/_lib/board/input/gestures";
import { HoldTimer, snapMinSize } from "../../../app/_lib/board/input/holdToSnap";
import { StrokeCapture } from "../../../app/_lib/board/input/strokeCapture";
import { StickerDigits } from "../../../app/_lib/board/stickerKeys";
import type { Board } from "../../../app/_lib/board/types";
import { recognizeShape } from "../../../app/_lib/shapeSnap";
import type { RecordSet } from "../../../app/_lib/codec/types";
import { BoardReplica, type BoardRecord } from "../../../app/_lib/sync/board-replica";
import { area, VirtualClock, type FnSpec, type In } from "../harness";
import { tokenBoard, type TokenBoard } from "./rules";

/**
 * Stateful classes, as operation sequences: the input lists the operations,
 * the expected value lists what each one returned and the state after it.
 */

const clone = <T>(value: T): T => (value === undefined ? value : structuredClone(value));

// ── History ────────────────────────────────────────────────────────────

function runHistory(i: In) {
  const items = i.items as Record<string, { id: string }>;
  const tokenOf = new Map<unknown, string>(Object.entries(items).map(([token, item]) => [item, token]));
  const tokens = (board: Board): TokenBoard => ({
    images: board.images.map((item) => tokenOf.get(item)!),
    strokes: board.strokes.map((item) => tokenOf.get(item)!),
    texts: board.texts.map((item) => tokenOf.get(item)!),
  });
  const history = new History(tokenBoard(items, i.initial));
  const hidden = history as unknown as { index: number; steps: Board[] };
  const state = (returned: unknown) => ({
    canRedo: history.canRedo,
    canUndo: history.canUndo,
    current: tokens(history.current),
    index: hidden.index,
    length: hidden.steps.length,
    returned,
    version: history.version,
  });
  const without = (board: Board, remove: Set<unknown>): Board => {
    const keep = <T>(list: T[]) => (list.some((item) => remove.has(item)) ? list.filter((item) => !remove.has(item)) : list);
    const next = { ...board, images: keep(board.images), strokes: keep(board.strokes), texts: keep(board.texts) };
    return next.images === board.images && next.strokes === board.strokes && next.texts === board.texts ? board : next;
  };
  const steps = [state(null)];
  for (const op of i.ops as In[]) {
    switch (op.op) {
      case "push":
        steps.push(state(history.push(tokenBoard(items, op.board))));
        break;
      case "amend":
        steps.push(state(history.amend(tokenBoard(items, op.board))));
        break;
      case "undo":
      case "redo": {
        const board = op.op === "undo" ? history.undo() : history.redo();
        steps.push(state(board ? tokens(board) : null));
        break;
      }
      case "rewriteAll": {
        const remove = new Set<unknown>((op.remove as string[]).map((token) => items[token]));
        history.rewriteAll((board) => without(board, remove));
        steps.push(state(null));
        break;
      }
      case "rebase": {
        const remove = new Set<unknown>(((op.remove ?? []) as string[]).map((token) => items[token]));
        const add = (op.add ?? []) as { list: "images" | "strokes" | "texts"; onlyCurrent?: boolean; token: string }[];
        history.rebase((board, isCurrent) => {
          let next = without(board, remove);
          for (const entry of add) {
            if (entry.onlyCurrent && !isCurrent) continue;
            const item = items[entry.token];
            const list = next[entry.list] as unknown[];
            if (!list.includes(item)) next = { ...next, [entry.list]: [...list, item] };
          }
          return next;
        });
        steps.push(state(null));
        break;
      }
      default:
        throw new Error(`history: unknown op ${op.op}`);
    }
  }
  return { steps };
}

// ── StrokeCapture ──────────────────────────────────────────────────────

function runStrokeCapture(i: In) {
  const capture = new StrokeCapture(i.id, i.start, i.shape, i.style);
  const state = (returned: unknown) => ({
    isFreehand: capture.isFreehand,
    returned,
    stroke: clone(capture.stroke),
  });
  const steps = [state(null)];
  for (const op of i.ops as In[]) {
    switch (op.op) {
      case "addSamples":
        steps.push(state(capture.addSamples(op.samples, op.zoom)));
        break;
      case "applySnap":
        capture.applySnap(op.snap, op.pointer);
        steps.push(state(null));
        break;
      case "hold": {
        // What StrokeAction.onHold does when the hold timer fires.
        const snap = capture.isFreehand ? recognizeShape(capture.freehandPoints, snapMinSize(op.zoom)) : null;
        if (snap) capture.applySnap(snap, op.pointer);
        steps.push(state(snap ? snap.shape : null));
        break;
      }
      case "finish":
        steps.push(state(clone(capture.finish(op.up, op.zoom))));
        break;
      default:
        throw new Error(`strokeCapture: unknown op ${op.op}`);
    }
  }
  return { steps };
}

// ── Timers ─────────────────────────────────────────────────────────────

function runHoldTimer(i: In) {
  const clock = new VirtualClock();
  clock.install();
  try {
    const fired: number[] = [];
    const timer = new HoldTimer(() => fired.push(clock.now));
    for (const op of i.ops as In[]) {
      const target = op.op === "wait" ? op.until : op.at;
      clock.advance(target - clock.now);
      if (op.op === "update") timer.update(op.screen);
      else if (op.op === "cancel") timer.cancel();
      else if (op.op !== "wait") throw new Error(`holdTimer: unknown op ${op.op}`);
    }
    return { fired };
  } finally {
    clock.uninstall();
  }
}

function runStickerDigits(i: In) {
  const clock = new VirtualClock();
  let numbers = i.numbers as number[];
  const placed: { at: number; number: number }[] = [];
  const digits = new StickerDigits(
    () => numbers,
    (number) => placed.push({ at: clock.now, number }),
    { clear: clock.clear, set: clock.set }
  );
  for (const op of i.ops as In[]) {
    const target = op.op === "wait" ? op.until : op.at;
    clock.advance(target - clock.now);
    if (op.op === "press") digits.press(op.digit);
    else if (op.op === "reset") digits.reset();
    else if (op.op === "setNumbers") numbers = op.numbers;
    else if (op.op !== "wait") throw new Error(`stickerDigits: unknown op ${op.op}`);
  }
  return { placed };
}

// ── GestureTracker ─────────────────────────────────────────────────────

function runGestures(i: In) {
  let camera = i.camera as Camera;
  let claimed = new Set<number>();
  let nonFingerAction = false;
  let aborts = 0;
  const ids = new Set<number>();
  const tracker = new GestureTracker({
    abortFingerAction: () => {
      aborts += 1;
    },
    getCamera: () => camera,
    hasNonFingerAction: () => nonFingerAction,
    isClaimed: (id) => claimed.has(id),
    setCamera: (next) => {
      camera = next;
    },
  });
  const state = (returned: unknown) => ({
    aborts,
    camera: { ...camera },
    fingerCount: tracker.fingerCount,
    isPinching: tracker.isPinching,
    panning: [...ids].filter((id) => tracker.isPanning(id)).sort((a, b) => a - b),
    returned,
    tracked: [...ids].filter((id) => tracker.isTrackedFinger(id)).sort((a, b) => a - b),
  });
  const steps = [];
  for (const op of i.ops as In[]) {
    if (typeof op.id === "number") ids.add(op.id);
    switch (op.op) {
      case "host":
        if (op.claimed) claimed = new Set(op.claimed);
        if (typeof op.nonFingerAction === "boolean") nonFingerAction = op.nonFingerAction;
        if (op.camera) camera = op.camera;
        steps.push(state(null));
        break;
      case "down":
        steps.push(state(tracker.down(op.id, op.kind, op.position, op.modifier)));
        break;
      case "move":
        tracker.move(op.id, op.position);
        steps.push(state(null));
        break;
      case "up":
        tracker.up(op.id);
        steps.push(state(null));
        break;
      case "endPan":
        tracker.endPan(op.id);
        steps.push(state(null));
        break;
      case "retireFingers":
        tracker.retireFingers();
        steps.push(state(null));
        break;
      case "reset":
        tracker.reset();
        steps.push(state(null));
        break;
      default:
        throw new Error(`gestures: unknown op ${op.op}`);
    }
  }
  return { steps };
}

// ── RecentStrokes ──────────────────────────────────────────────────────

function runRecent(i: In) {
  const recent = new RecentStrokes();
  const brief = (items: readonly { at: number; stroke: { id: string }; zoom: number }[]) =>
    items.map((item) => ({ at: item.at, id: item.stroke.id, zoom: item.zoom }));
  const steps = [];
  for (const op of i.ops as In[]) {
    if (op.op === "add") {
      recent.add(op.stroke, op.zoom, op.at);
      steps.push({ list: brief(recent.list()), returned: null });
    } else if (op.op === "within") {
      steps.push({ list: brief(recent.list()), returned: brief(recent.within(op.now)) });
    } else {
      throw new Error(`recentStrokes: unknown op ${op.op}`);
    }
  }
  return { steps };
}

// ── Replicas ───────────────────────────────────────────────────────────

/** `{"$ref": name}` anywhere in an op is replaced by an earlier op's result. */
function resolveRefs(value: unknown, slots: Map<string, unknown>): unknown {
  if (Array.isArray(value)) return value.map((item) => resolveRefs(item, slots));
  if (typeof value === "object" && value !== null) {
    const record = value as Record<string, unknown>;
    if (typeof record.$ref === "string" && Object.keys(record).length === 1) {
      if (!slots.has(record.$ref)) throw new Error(`unknown $ref ${record.$ref}`);
      return slots.get(record.$ref);
    }
    return Object.fromEntries(Object.entries(record).map(([key, item]) => [key, resolveRefs(item, slots)]));
  }
  return value;
}

const HEX_FIELDS = ["extra", "raw"];

/** Records in the vectors' JSON carry `extra` and `raw` bytes as lower-case hex. */
function bytesOfHex(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(bytesOfHex);
  if (typeof value !== "object" || value === null) return value;
  return Object.fromEntries(
    Object.entries(value as Record<string, unknown>).map(([key, item]) =>
      HEX_FIELDS.includes(key) && typeof item === "string"
        ? [key, Uint8Array.from(item.match(/../g) ?? [], (pair) => parseInt(pair, 16))]
        : [key, bytesOfHex(item)]
    )
  );
}

function hexOfBytes(value: unknown): unknown {
  if (value instanceof Uint8Array) return Array.from(value, (byte) => byte.toString(16).padStart(2, "0")).join("");
  if (Array.isArray(value)) return value.map(hexOfBytes);
  if (typeof value !== "object" || value === null) return value;
  return Object.fromEntries(Object.entries(value as Record<string, unknown>).map(([key, item]) => [key, hexOfBytes(item)]));
}

function runBoardReplica(i: In) {
  const replicas = new Map<string, BoardReplica>();
  for (const [name, init] of Object.entries(i.replicas as Record<string, In>)) {
    replicas.set(name, BoardReplica.restore(init.device, (bytesOfHex(init.saved) as RecordSet | undefined) ?? null, init.clock ?? 0));
  }
  const slots = new Map<string, unknown>();
  const steps = [];
  for (const raw of i.ops as In[]) {
    const op = bytesOfHex(resolveRefs(raw, slots)) as In;
    const replica = replicas.get(op.on);
    if (!replica) throw new Error(`boardReplica: unknown replica ${op.on}`);
    let returned: unknown;
    switch (op.op) {
      case "commit":
        returned = replica.commit(op.board);
        break;
      case "merge":
        returned = replica.merge(clone(op.records) as BoardRecord[]);
        break;
      case "applyTo":
        returned = replica.applyTo(op.board, op.won, op.current);
        break;
      case "records":
        returned = replica.toRecordSet();
        break;
      case "board":
        returned = replica.board();
        break;
      default:
        throw new Error(`boardReplica: unknown op ${op.op}`);
    }
    returned = hexOfBytes(clone(returned));
    if (raw.as) slots.set(raw.as, returned);
    steps.push({ clock: replica.clock, returned });
  }
  const final: Record<string, unknown> = {};
  for (const [name, replica] of replicas) {
    final[name] = { clock: replica.clock, ...(hexOfBytes(clone(replica.toRecordSet())) as object) };
  }
  return { final, steps };
}

// ── BrushPreview ───────────────────────────────────────────────────────

function runBrushPreview(i: In) {
  let look = i.look as PreviewLook;
  const preview = new BrushPreview(() => look);
  const element = { style: {} as Record<string, string> };
  let attached = false;
  const px = (value: string | undefined) => (value === undefined ? null : Number.parseFloat(value));
  const state = () => {
    const style = element.style;
    const shown = attached && style.display === "block";
    const at = /translate\(([-0-9.e+]+)px, ([-0-9.e+]+)px\)/.exec(style.transform ?? "");
    return {
      isAdjusting: preview.isAdjusting,
      preview: shown
        ? {
            background: style.background,
            borderColor: style.borderColor,
            diameter: px(style.width),
            x: at ? Number(at[1]) : null,
            y: at ? Number(at[2]) : null,
          }
        : null,
    };
  };
  const steps = [];
  for (const op of i.ops as In[]) {
    switch (op.op) {
      case "attach":
        attached = op.attached;
        preview.attach(attached ? (element as unknown as HTMLElement) : null);
        break;
      case "hover":
        preview.hover(op.screen);
        break;
      case "hide":
        preview.hide(op.force);
        break;
      case "startSizing":
        preview.startSizing(op.screen);
        break;
      case "stopSizing":
        preview.stopSizing();
        break;
      case "setPinned":
        preview.setPinned(op.pinned, op.center);
        break;
      case "setLook":
        look = { ...look, ...op.look };
        preview.update();
        break;
      default:
        throw new Error(`brushPreview: unknown op ${op.op}`);
    }
    steps.push(state());
  }
  return { steps };
}

export const SEQUENCE_FNS: FnSpec[] = [
  ...area("history", "_lib/board/history.ts", {
    "history.History": {
      input: {
        initial: "TokenBoard",
        items: "{ [token]: BoardItem } — the item pool; boards name items by token",
        ops:
          'list of { op: "push" | "amend", board: TokenBoard } | { op: "undo" | "redo" } | ' +
          '{ op: "rewriteAll", remove: token[] } (change = drop these items) | ' +
          '{ op: "rebase", remove?: token[], add?: { list, token, onlyCurrent? }[] } (apply = drop, then append unless onlyCurrent and the step is not the current one)',
      },
      kind: "sequence",
      notes:
        "steps[0] is the state after construction; steps[n] the state after ops[n-1]. `returned` is the op's return value " +
        "(push: boolean; amend: string; undo/redo: the TokenBoard or null; others null). index/length are the position in and size of the step list.",
      output: "{ steps: { canRedo, canUndo, current: TokenBoard, index, length, returned, version }[] }",
      run: runHistory,
    },
  }),
  ...area("strokeCapture", "_lib/board/input/strokeCapture.ts", {
    "strokeCapture.StrokeCapture": {
      input: {
        id: "string",
        ops:
          'list of { op: "addSamples", samples: Point[], zoom } | { op: "applySnap", snap: SnappedShape, pointer: Point } | ' +
          '{ op: "hold", pointer: Point, zoom } (the hold timer fired: recognizeShape(freehandPoints, snapMinSize(zoom)), then applySnap if it found a shape) | ' +
          '{ op: "finish", up: Point | null, zoom }',
        shape: "ShapeChoice",
        start: "Point (board units)",
        style: "{ brush, color, opacity, width }",
      },
      kind: "sequence",
      notes:
        "The capture pipeline from input samples to the stored stroke. steps[0] is the state after construction. `returned`: addSamples → boolean, " +
        "hold → the snapped shape's name or null, finish → the stored Stroke or null, applySnap → null. Samples are board-unit points; the caller converts from the screen.",
      output: "{ steps: { isFreehand, returned, stroke: Stroke | null }[] }",
      run: runStrokeCapture,
      tolerance: { abs: 1e-6, rel: 1e-6 },
    },
  }),
  ...area("holdToSnap", "_lib/board/input/holdToSnap.ts", {
    "holdToSnap.HoldTimer": {
      input: {
        ops: 'list of { op: "update", at: ms, screen: Point } | { op: "cancel", at: ms } | { op: "wait", until: ms }; times are absolute and never go back',
      },
      kind: "sequence",
      notes: "A virtual clock starts at 0. `fired` lists the times the hold callback ran.",
      output: "{ fired: number[] }",
      run: runHoldTimer,
    },
  }),
  ...area("input", "_lib/board/input/gestures.ts", {
    "stickerKeys.StickerDigits": {
      file: "_lib/board/stickerKeys.ts",
      input: {
        numbers: "number[] (the sticker numbers that exist)",
        ops: 'list of { op: "press", at: ms, digit } | { op: "reset", at } | { op: "setNumbers", at, numbers } | { op: "wait", until: ms }',
      },
      kind: "sequence",
      output: "{ placed: { at: ms, number }[] }",
      run: runStickerDigits,
    },
    "gestures.GestureTracker": {
      input: {
        camera: "Camera (the host's camera at the start)",
        ops:
          'list of { op: "down", id, kind, position: Point, modifier } | { op: "move", id, position } | { op: "up" | "endPan", id } | ' +
          '{ op: "retireFingers" | "reset" } | { op: "host", claimed?: id[], nonFingerAction?: boolean, camera?: Camera } (changes what the host answers)',
      },
      kind: "sequence",
      notes:
        "One step per op. `aborts` counts host.abortFingerAction calls; `panning` and `tracked` list the pointer ids (ascending) for which isPanning / isTrackedFinger is true.",
      output: "{ steps: { aborts, camera, fingerCount, isPinching, panning: id[], returned: boolean | null, tracked: id[] }[] }",
      run: runGestures,
    },
    "doubleTap.RecentStrokes": {
      file: "_lib/board/input/doubleTap.ts",
      input: { ops: 'list of { op: "add", stroke, zoom, at } | { op: "within", now }' },
      kind: "sequence",
      output: "{ steps: { list: { at, id, zoom }[], returned: { at, id, zoom }[] | null }[] }",
      run: runRecent,
    },
  }),
  ...area("merge", "_lib/sync/board-replica.ts", {
    "boardReplica.BoardReplica": {
      input: {
        ops:
          'list of { on: name, as?: slot, op: "commit", board } | { op: "merge", records: BoardRecord[] } | { op: "applyTo", board, won, current } | ' +
          '{ op: "records" } | { op: "board" }; any value may be { "$ref": slot } — an earlier op\'s result',
        replicas: "{ [name]: { device, saved?: RecordSet, clock?: number } } — made by BoardReplica.restore(device, saved, clock)",
      },
      kind: "sequence",
      notes:
        "Last-writer-wins merge per item id (spec/board-format.md §9). `steps[n].returned` is the result of ops[n] and `clock` the replica's clock after it; " +
        "`commit` returns the records to send (items in the board's list order strokes, texts, images, then tombstones in the order the replica holds the items), `merge` the records that won, " +
        "`records` the replica's RecordSet in canonical order, `board` the board those records describe. `final` holds every replica's clock and RecordSet. " +
        "`extra` and `raw` bytes are lower-case hex strings.",
      output: "{ final: { [name]: { clock, records: LiveRecord[], tombstones: Tombstone[] } }, steps: { clock, returned }[] }",
      run: runBoardReplica,
      symbol: "BoardReplica",
    },
  }),
  ...area("ui", "_lib/board/engine/brushPreview.ts", {
    "brushPreview.BrushPreview": {
      input: {
        look: "{ brush: BrushChoice, color, opacity, size, zoom }",
        ops:
          'list of { op: "attach", attached: boolean } | { op: "hover" | "startSizing", screen: Point } | { op: "hide", force: boolean } | ' +
          '{ op: "stopSizing" } | { op: "setPinned", pinned, center: Point } | { op: "setLook", look: partial look } (then update())',
      },
      kind: "sequence",
      notes:
        "`preview` is null while hidden or detached, else the circle: its diameter and top-left corner in screen px and its two CSS colours.",
      output: "{ steps: { isAdjusting, preview: { background, borderColor, diameter, x, y } | null }[] }",
      run: runBrushPreview,
    },
  }),
];
