// SPDX-License-Identifier: AGPL-3.0-or-later

import { BrushPreview, type PreviewLook } from "../../../app/_lib/board/engine/brushPreview";
import type { Camera } from "../../../app/_lib/board/camera";
import { History } from "../../../app/_lib/board/history";
import { RecentStrokes } from "../../../app/_lib/board/input/doubleTap";
import { GestureTracker } from "../../../app/_lib/board/input/gestures";
import { HoldTimer, isStartHold, snapMinSize } from "../../../app/_lib/board/input/holdToSnap";
import { StrokeCapture } from "../../../app/_lib/board/input/strokeCapture";
import { StickerDigits } from "../../../app/_lib/board/stickerKeys";
import { StickerDrag } from "../../../app/_lib/board/stickerDrag";
import type { PointerKind } from "../../../app/_lib/board/input/pointers";
import type { Board } from "../../../app/_lib/board/types";
import { recognizeShape } from "../../../app/_lib/shapeSnap";
import { isTombstone } from "../../../app/_lib/codec/records";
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
        const live = op.live ? tokenBoard(items, op.live) : history.current;
        const foreign = new Set<string>(op.foreign ?? []);
        const isForeign = (id: string) => foreign.has(id);
        const board = op.op === "undo" ? history.undo(live, isForeign) : history.redo(live, isForeign);
        steps.push(state(board ? tokens(board) : null));
        break;
      }
      case "fold": {
        // Won records, as BoardReplica.applyTo puts them on a board: a
        // tombstone drops its id, an item replaces the one with its id or
        // is appended to its list.
        const tombstones = new Set<string>(op.tombstones ?? []);
        const put = (op.put ?? []) as { list: "images" | "strokes" | "texts"; token: string }[];
        const apply = (board: Board): Board => {
          let next = { ...board };
          for (const list of ["images", "strokes", "texts"] as const) {
            let entries = next[list] as { id: string }[];
            if (entries.some((item) => tombstones.has(item.id))) entries = entries.filter((item) => !tombstones.has(item.id));
            for (const entry of put) {
              if (entry.list !== list) continue;
              const item = items[entry.token];
              const index = entries.findIndex((other) => other.id === item.id);
              entries = index >= 0 ? entries.map((other, at) => (at === index ? item : other)) : [...entries, item];
            }
            next = { ...next, [list]: entries };
          }
          return next;
        };
        const live = apply(op.live ? tokenBoard(items, op.live) : history.current);
        history.fold(apply, live);
        steps.push(state(tokens(live)));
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

// ── Item-scoped undo with a replica (spec/collaboration.md §5) ─────────

/** JSON with sorted keys, to name a value by the pool token equal to it. */
function canonical(value: unknown): string {
  if (Array.isArray(value)) return `[${value.map(canonical).join(",")}]`;
  if (typeof value === "object" && value !== null) {
    const record = value as Record<string, unknown>;
    return `{${Object.keys(record)
      .filter((key) => record[key] !== undefined)
      .sort()
      .map((key) => `${JSON.stringify(key)}:${canonical(record[key])}`)
      .join(",")}}`;
  }
  return JSON.stringify(value);
}

/**
 * This device's history and replica together, as the engine and the store
 * drive them: a write is a step and a commit, a won remote record is folded
 * into history with applyTo, undo and redo skip items whose record another
 * device wrote, and their result is committed.
 */
function runItemScoped(i: In) {
  const items = i.items as Record<string, unknown>;
  const byValue = new Map<string, string>(Object.entries(items).map(([token, item]) => [canonical(item), token]));
  const name = (list: unknown[]) => list.map((item) => byValue.get(canonical(item)) ?? "?");
  const device = i.device as string;
  const replica = BoardReplica.restore(device, (i.saved as RecordSet | undefined) ?? null, (i.clock as number | undefined) ?? 0);
  let live = replica.board();
  const history = new History(live);
  const isForeign = (id: string) => {
    const record = replica.records.get(id);
    return record !== undefined && record.p !== device;
  };
  const hidden = history as unknown as { index: number; steps: Board[] };
  const stamps = (records: BoardRecord[]) =>
    records.map((record) => (isTombstone(record) ? { c: record.c, id: record.id, p: record.p, x: 1 } : { c: record.c, id: record.id, p: record.p }));
  const state = (returned: unknown, sent: BoardRecord[]) => ({
    board: { images: name(live.images), strokes: name(live.strokes), texts: name(live.texts) },
    canRedo: history.canRedo,
    canUndo: history.canUndo,
    k: hidden.index,
    n: hidden.steps.length - 1,
    returned,
    sent: stamps(sent),
  });
  const steps = [state(null, [])];
  for (const op of i.ops as In[]) {
    switch (op.op) {
      case "write":
      case "amend": {
        const board: Board = { ...live, ...tokenBoard(items, op.board) };
        const returned = op.op === "write" ? history.push(board) : history.amend(board);
        live = board;
        steps.push(state(returned, replica.commit(live)));
        break;
      }
      case "remote":
      case "foreign": {
        const won = replica.merge(clone(op.records) as BoardRecord[]);
        if (won.length > 0) {
          const next = replica.applyTo(live, won, true);
          if (op.op === "remote") history.fold((board) => replica.applyTo(board, won, true), next);
          live = next;
        }
        steps.push(state(won.map((record) => record.id), []));
        break;
      }
      case "undo":
      case "redo": {
        const board = op.op === "undo" ? history.undo(live, isForeign) : history.redo(live, isForeign);
        if (board) live = board;
        steps.push(state(board !== null, board ? replica.commit(live) : []));
        break;
      }
      default:
        throw new Error(`itemScoped: unknown op ${op.op}`);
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
        // What StrokeAction.onHold does when the hold timer fires: a hold at
        // the stroke start makes a line, otherwise shape recognition.
        if (capture.isFreehand && isStartHold(capture.freehandPoints, op.zoom)) {
          capture.startLine(op.pointer);
          steps.push(state("startLine"));
          break;
        }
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

// ── StickerDrag ────────────────────────────────────────────────────────

function runStickerDrag(i: In) {
  const drag = new StickerDrag(i.kind as PointerKind, i.scrollable as boolean, i.start, i.at as number);
  const steps = (i.ops as In[]).map((op) => {
    let returned: string;
    if (op.op === "move") returned = drag.move(op.position, op.at);
    else if (op.op === "wait") returned = drag.wait(op.at);
    else if (op.op === "release") returned = drag.release(op.position, op.at, op.overBoard);
    else if (op.op === "cancel") returned = drag.cancel();
    else throw new Error(`stickerDrag: unknown op ${op.op}`);
    return { phase: drag.phase, returned, showsPreview: drag.showsPreview };
  });
  return { steps, waitsForHold: drag.waitsForHold };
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
          '{ op: "rebase", remove?: token[], add?: { list, token, onlyCurrent? }[] } (apply = drop, then append unless onlyCurrent and the step is not the current one); ' +
          'undo and redo take optional live?: TokenBoard (the live board; default current) and foreign?: id[] (isForeign); ' +
          '{ op: "fold", tombstones?: id[], put?: { list, token }[], live?: TokenBoard } (won records: apply = drop the tombstoned ids, then replace the item with the same id or append; ' +
          'fold(apply, apply(live ?? current)))',
      },
      kind: "sequence",
      notes:
        "steps[0] is the state after construction; steps[n] the state after ops[n-1]. `returned` is the op's return value " +
        "(push: boolean; amend: string; undo/redo: the new live TokenBoard or null; fold: the live board after it; others null). index/length are the position in and size of the step list. " +
        "Undo and redo are item-scoped (spec/collaboration.md §5.4): only the step's items change, on the live board, foreign ids skipped.",
      output: "{ steps: { canRedo, canUndo, current: TokenBoard, index, length, returned, version }[] }",
      run: runHistory,
    },
    "history.itemScoped": {
      input: {
        clock: "number? — the replica's clock at the start",
        device: "string — this device's id (the replica writes it as p)",
        items: "{ [token]: BoardItem } — the item pool; boards name items by token",
        ops:
          'list of { op: "write" | "amend", board: TokenBoard } (history.push / amend, then replica.commit) | ' +
          '{ op: "remote", records: BoardRecord[] } (replica.merge; the won records go on the live board with applyTo(…, true) and into history with fold) | ' +
          '{ op: "foreign", records } (merged and put on the live board, history not folded) | ' +
          '{ op: "undo" | "redo" } (on the live board, an item being foreign when its record\'s p is not device; the result is committed)',
        saved: "RecordSet? — what the replica holds at the start (BoardReplica.restore(device, saved, clock)); history step 0 is its board",
        today: "string? — what the snapshot history did instead (not read)",
      },
      kind: "sequence",
      notes:
        "The worked examples of spec/collaboration.md §5.5 and their edge cases. steps[0] is the state at the start; steps[n] the state after ops[n-1]. " +
        "`board` names the live board's items by the pool token of equal value; k and n are the current step and the number of steps besides step 0. " +
        "`returned`: write → boolean; amend → string; remote/foreign → the ids of the records that won; undo/redo → whether there was a step. " +
        "`sent` lists the stamps of the records committed (a tombstone with x: 1).",
      output: "{ steps: { board: TokenBoard, canRedo, canUndo, k, n, returned, sent: { c, id, p, x? }[] }[] }",
      run: runItemScoped,
      symbol: "History",
    },
  }),
  ...area("strokeCapture", "_lib/board/input/strokeCapture.ts", {
    "strokeCapture.StrokeCapture": {
      input: {
        id: "string",
        ops:
          'list of { op: "addSamples", samples: Point[], zoom } | { op: "applySnap", snap: SnappedShape, pointer: Point } | ' +
          '{ op: "hold", pointer: Point, zoom } (the hold timer fired, as StrokeAction.onHold does it: if still freehand and isStartHold(freehandPoints, zoom), startLine(pointer); ' +
          'otherwise recognizeShape(freehandPoints, snapMinSize(zoom)), then applySnap if it found a shape) | ' +
          '{ op: "finish", up: Point | null, zoom }',
        shape: "ShapeChoice",
        start: "Point (board units)",
        style: "{ brush, color, opacity, width }",
      },
      kind: "sequence",
      notes:
        "The capture pipeline from input samples to the stored stroke. steps[0] is the state after construction. `returned`: addSamples → boolean, " +
        "hold → \"startLine\" for a hold at the stroke start, else the snapped shape's name or null; finish → the stored Stroke or null; applySnap → null. " +
        "After startLine the stroke is a line from the first point that follows the pen; finish stores the freehand points kept at the hold instead when that line is " +
        "shorter than 6 screen px at the finish zoom. Samples are board-unit points; the caller converts from the screen.",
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
    "stickerDrag.StickerDrag": {
      file: "_lib/board/stickerDrag.ts",
      input: {
        at: "ms (when the press began)",
        kind: "PointerKind",
        ops:
          'list of { op: "move", position: Point, at } | { op: "wait", at } | { op: "release", position, at, overBoard: boolean } | { op: "cancel" }',
        scrollable: "boolean (the drawer's grid scrolls)",
        start: "Point (screen px)",
      },
      kind: "sequence",
      notes:
        "move and wait return the phase; release and cancel return the outcome (\"tap\" | \"place\" | \"cancel\" | \"none\"). " +
        "Threshold 6 screen px (strictly more drags), hold 300 ms for a finger or the Pencil in a scrolling grid.",
      output: "{ steps: { phase, returned, showsPreview }[], waitsForHold }",
      run: runStickerDrag,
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
