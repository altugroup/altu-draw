// SPDX-License-Identifier: AGPL-3.0-or-later

import { activateAt } from "../../../app/_lib/board/engine/activation";
import { BoardEngine, IDLE_COMMIT_MS, LIVE_GROUP_SEND_MS, PENCIL_NOTICE } from "../../../app/_lib/board/engine/BoardEngine";
import {
  deleteActive,
  deleteSelection,
  moveActiveImageLayer,
  placeContent,
} from "../../../app/_lib/board/engine/contentOps";
import { LiveEdit } from "../../../app/_lib/board/engine/liveEdit";
import { mountBoard } from "../../../app/_lib/board/engine/mount";
import {
  createTextAt,
  createTextAtPointer,
  deleteText,
  growText,
  setText,
} from "../../../app/_lib/board/engine/textEditing";
import { sameBoard } from "../../../app/_lib/board/history";
import { pencilOnlyStore } from "../../../app/_lib/board/pencilOnly";
import { moveItems, scaleItems } from "../../../app/_lib/board/selection";
import type { Board, BoardImage, Stroke, TextBox } from "../../../app/_lib/board/types";
import { area, withWorld, type FnSpec, type In, type VirtualClock } from "../harness";

/**
 * A whole board session, headless: the real `BoardEngine` mounted with
 * `mountBoard` on stand-in elements, driven by pointer, wheel and key events
 * on a virtual clock. This is the web's input pipeline end to end (canvas
 * input, gestures, tools, undo) without a browser.
 */

// ── Stand-in DOM ───────────────────────────────────────────────────────

type Listener = (event: In) => void;

class FakeTarget {
  private readonly listeners = new Map<string, Set<Listener>>();

  addEventListener(type: string, listener: Listener) {
    let set = this.listeners.get(type);
    if (!set) this.listeners.set(type, (set = new Set()));
    set.add(listener);
  }

  removeEventListener(type: string, listener: Listener) {
    this.listeners.get(type)?.delete(listener);
  }

  dispatch(type: string, event: In) {
    for (const listener of [...(this.listeners.get(type) ?? [])]) listener(event);
  }
}

class FakeElement extends FakeTarget {
  style: Record<string, string> = {};
  rect = { height: 0, left: 0, top: 0, width: 0 };

  getBoundingClientRect() {
    return this.rect;
  }

  setPointerCapture() {}

  closest() {
    return null;
  }

  getContext() {
    return null;
  }
}

/** The `storage` listener pencilOnly registered on its first hydrate. */
let pencilStorageListener: Listener | null = null;

const PENCIL_KEY = "canvas.pencilOnly";
const GLOBALS = ["window", "document", "navigator", "ResizeObserver", "Element", "HTMLElement"] as const;

function withFakeDom<T>(touchscreen: boolean, run: (dom: FakeDom) => T): T {
  const g = globalThis as Record<string, unknown>;
  const saved = GLOBALS.map((name) => Object.getOwnPropertyDescriptor(g, name));
  const dom = new FakeDom(touchscreen);
  const define = (name: string, value: unknown) =>
    Object.defineProperty(g, name, { configurable: true, value, writable: true });
  define("window", dom.window);
  define("document", dom.document);
  define("navigator", { maxTouchPoints: touchscreen ? 5 : 0 });
  define("ResizeObserver", dom.ResizeObserver);
  define("Element", FakeElement);
  define("HTMLElement", class {});
  try {
    return run(dom);
  } finally {
    GLOBALS.forEach((name, index) => {
      const descriptor = saved[index];
      if (descriptor) Object.defineProperty(g, name, descriptor);
      else delete g[name];
    });
  }
}

class FakeDom {
  readonly storage = new Map<string, string>();
  readonly window: FakeTarget & { devicePixelRatio: number };
  readonly document: FakeTarget;
  readonly resizeCallbacks: (() => void)[] = [];
  readonly ResizeObserver: unknown;
  readonly surface = new FakeElement();
  readonly board = new FakeElement();
  readonly live = new FakeElement();
  readonly front = new FakeElement();
  readonly preview = new FakeElement();

  constructor(readonly touchscreen: boolean) {
    const storage = this.storage;
    this.window = Object.assign(new FakeTarget(), {
      devicePixelRatio: 1,
      getSelection: () => null,
      localStorage: {
        getItem: (key: string) => storage.get(key) ?? null,
        removeItem: (key: string) => void storage.delete(key),
        setItem: (key: string, value: string) => void storage.set(key, value),
      },
    });
    this.document = Object.assign(new FakeTarget(), { activeElement: null });
    const callbacks = this.resizeCallbacks;
    this.ResizeObserver = class {
      constructor(private readonly callback: () => void) {}
      observe() {
        callbacks.push(this.callback);
      }
      disconnect() {
        const index = callbacks.indexOf(this.callback);
        if (index >= 0) callbacks.splice(index, 1);
      }
    };
  }

  setView(width: number, height: number, dpr: number) {
    this.surface.rect = { height, left: 0, top: 0, width };
    this.board.rect = { height, left: 0, top: 0, width };
    this.window.devicePixelRatio = dpr;
  }
}

// ── The session ────────────────────────────────────────────────────────

const ENGINE_CALLS = new Set([
  "centerOn",
  "clearBoard",
  "deactivateImage",
  "deleteActiveImage",
  "dismissNotice",
  "escape",
  "finishOpenActions",
  "forgetShownHeight",
  "noteShownHeight",
  "redo",
  "resetCamera",
  "select",
  "setBrush",
  "setCamera",
  "setColor",
  "setEditingText",
  "setOpacity",
  "setShape",
  "setSize",
  "setSliderPreview",
  "setTool",
  "showNotice",
  "toggleGrid",
  "toggleHints",
  "toggleLatex",
  "undo",
  "zoomAt",
  "zoomAtCenter",
]);

type Mods = { altKey?: boolean; ctrlKey?: boolean; metaKey?: boolean; shiftKey?: boolean };

const mods = (op: Mods) => ({
  altKey: op.altKey === true,
  ctrlKey: op.ctrlKey === true,
  metaKey: op.metaKey === true,
  shiftKey: op.shiftKey === true,
});

function runSession(i: In) {
  return withWorld((clock) => withFakeDom(i.touchscreen === true, (dom) => session(i, clock, dom)));
}

function session(i: In, clock: VirtualClock, dom: FakeDom) {
  const view = i.view ?? { dpr: 1, height: 768, width: 1024 };
  dom.setView(view.width, view.height, view.dpr);

  // Pencil-only flags: put them in storage and have the store read them.
  dom.storage.set(PENCIL_KEY, JSON.stringify(i.pencilOnly ?? { enabled: false, penSeen: false, userChose: false }));
  if (!pencilStorageListener) {
    const probe = dom.window.addEventListener.bind(dom.window);
    dom.window.addEventListener = (type: string, listener: Listener) => {
      if (type === "storage") pencilStorageListener = listener;
      probe(type, listener);
    };
    pencilOnlyStore.hydrate();
    dom.window.addEventListener = probe;
  }
  pencilStorageListener?.({ key: PENCIL_KEY });

  const engine = new BoardEngine(structuredClone(i.board) as Board);
  const sync = { commit: 0, saveSoon: 0 };
  engine.sync = {
    commit: () => void (sync.commit += 1),
    saveSoon: () => void (sync.saveSoon += 1),
  };
  const unmount = mountBoard(engine, {
    board: dom.board as unknown as HTMLCanvasElement,
    front: dom.front as unknown as HTMLCanvasElement,
    live: dom.live as unknown as HTMLCanvasElement,
    preview: dom.preview as unknown as HTMLElement,
    surface: dom.surface as unknown as HTMLElement,
  });

  const down = new Set<number>();
  let edit: LiveEdit | null = null;
  let editIds: string[] = [];
  let clipboardText: string | null = null;

  const pointerEvent = (op: In, type: string) => {
    const base = (x: number, y: number) => ({
      ...mods(op),
      button: op.button ?? 0,
      buttons: op.buttons ?? (type === "pointerup" || type === "pointercancel" ? 0 : down.has(op.id) || type === "pointerdown" ? 1 : 0),
      clientX: x,
      clientY: y,
      currentTarget: dom.board,
      defaultPrevented: false,
      detail: op.detail ?? (type === "pointerdown" ? 1 : 0),
      pointerId: op.id,
      pointerType: op.kind,
      preventDefault() {
        this.defaultPrevented = true;
      },
      stopImmediatePropagation() {},
      stopPropagation() {},
      target: dom.board,
      type,
    });
    const event = base(op.x, op.y) as In;
    const coalesced = (op.coalesced as [number, number][] | undefined)?.map(([x, y]) => base(x, y));
    event.getCoalescedEvents = () => coalesced ?? [];
    return event;
  };

  const preview = () => {
    const style = dom.preview.style;
    if (style.display !== "block") return null;
    const at = /translate\(([-0-9.e+]+)px, ([-0-9.e+]+)px\)/.exec(style.transform ?? "");
    return { diameter: Number.parseFloat(style.width), x: at ? Number(at[1]) : null, y: at ? Number(at[2]) : null };
  };

  const snapshot = () => {
    const hidden = engine as unknown as { history: { index: number; steps: Board[] }; localLive: Stroke | null };
    return structuredClone({
      at: clock.now,
      board: engine.board,
      camera: engine.camera,
      history: { index: hidden.history.index, length: hidden.history.steps.length },
      lastPointer: engine.lastPointer,
      live: hidden.localLive,
      pencilOnly: pencilOnlyStore.getSnapshot(),
      pressConsumed: engine.pressConsumed,
      preview: preview(),
      sync: { ...sync },
      ui: engine.state,
      unsaved: !sameBoard(engine.board, engine.committedBoard),
    });
  };

  const applyRemote = (op: In) => {
    const remove = new Set<string>(op.remove ?? []);
    const put = <T extends { id: string }>(list: T[], incoming: T[] | undefined, current: boolean): T[] => {
      let next = list.some((item) => remove.has(item.id)) ? list.filter((item) => !remove.has(item.id)) : list;
      for (const item of incoming ?? []) {
        const index = next.findIndex((entry) => entry.id === item.id);
        if (index >= 0) next = next.map((entry, at) => (at === index ? item : entry));
        else if (current || !op.onlyCurrent) next = [...next, item];
      }
      return next;
    };
    engine.applyRemote((board, current) => ({
      ...board,
      images: put(board.images, op.images as BoardImage[] | undefined, current),
      strokes: put(board.strokes, op.strokes as Stroke[] | undefined, current),
      texts: put(board.texts, op.texts as TextBox[] | undefined, current),
    }));
  };

  const returned: unknown[] = [];
  const snapshots: unknown[] = [];
  try {
    for (const op of i.ops as In[]) {
      let result: unknown = null;
      switch (op.op) {
        case "down":
        case "move":
        case "up":
        case "cancel":
        case "leave": {
          const type = { cancel: "pointercancel", down: "pointerdown", leave: "pointerleave", move: "pointermove", up: "pointerup" }[
            op.op as "down"
          ];
          const event = pointerEvent(op, type);
          // Capture phase on the window, then the canvas, then the surface.
          dom.window.dispatch(type, event);
          dom.board.dispatch(type, event);
          dom.surface.dispatch(type, event);
          if (op.op === "down") down.add(op.id);
          if (op.op === "up" || op.op === "cancel") down.delete(op.id);
          break;
        }
        case "dblclick":
          dom.board.dispatch("dblclick", { ...mods(op), clientX: op.x, clientY: op.y, target: dom.board });
          break;
        case "wheel": {
          const event = {
            ...mods(op),
            clientX: op.x,
            clientY: op.y,
            deltaMode: op.deltaMode ?? 0,
            deltaX: op.deltaX ?? 0,
            deltaY: op.deltaY ?? 0,
            preventDefault() {},
            target: dom.board,
          };
          dom.surface.dispatch("wheel", event);
          break;
        }
        case "key": {
          const event = {
            ...mods(op),
            defaultPrevented: false,
            key: op.key,
            preventDefault() {
              this.defaultPrevented = true;
            },
            target: dom.board,
          };
          dom.window.dispatch(op.up ? "keyup" : "keydown", event);
          result = event.defaultPrevented;
          break;
        }
        case "copy": {
          // Cmd+C / Cmd+X, then the browser's copy event carrying the marker.
          const key = { ...mods({ metaKey: true }), defaultPrevented: false, key: op.cut ? "x" : "c", preventDefault() {}, target: dom.board };
          dom.window.dispatch("keydown", key);
          const data = { setData: (_type: string, text: string) => void (clipboardText = text) };
          dom.document.dispatch(op.cut ? "cut" : "copy", { clipboardData: data, preventDefault() {}, target: dom.board });
          result = clipboardText !== null;
          break;
        }
        case "paste": {
          const data = { files: [], getData: () => op.text ?? clipboardText ?? "", items: [] };
          dom.document.dispatch("paste", { clipboardData: data, preventDefault() {}, target: dom.board });
          break;
        }
        case "blur":
          dom.window.dispatch("blur", {});
          break;
        case "resize":
          dom.setView(op.width, op.height, op.dpr ?? view.dpr);
          for (const callback of [...dom.resizeCallbacks]) callback();
          break;
        case "advance":
          clock.advance(op.ms);
          break;
        case "call": {
          if (!ENGINE_CALLS.has(op.method)) throw new Error(`session: BoardEngine.${op.method} is not callable here`);
          const method = (engine as unknown as Record<string, (...args: unknown[]) => unknown>)[op.method];
          method.apply(engine, op.args ?? []);
          break;
        }
        case "ui":
          engine.ui.set(op.patch);
          break;
        case "set":
          // Plain engine fields the UI layer writes.
          if ("pressConsumed" in op) engine.pressConsumed = op.pressConsumed;
          if ("lastPointer" in op) engine.lastPointer = op.lastPointer;
          break;
        case "content":
          switch (op.fn) {
            case "deleteSelection":
              result = deleteSelection(engine);
              break;
            case "deleteActive":
              deleteActive(engine);
              break;
            case "moveActiveImageLayer":
              moveActiveImageLayer(engine, op.direction);
              break;
            case "placeContent":
              placeContent(engine, op.source, op.center);
              break;
            case "createTextAt":
              createTextAt(engine, op.at);
              break;
            case "createTextAtPointer":
              createTextAtPointer(engine);
              break;
            case "setText":
              setText(engine, op.id, op.text);
              break;
            case "growText":
              growText(engine, op.id, op.height);
              break;
            case "deleteText":
              deleteText(engine, op.id);
              break;
            case "activateAt":
              result = activateAt(engine, op.point, null);
              break;
            default:
              throw new Error(`session: unknown content fn ${op.fn}`);
          }
          break;
        case "edit":
          // A handle drag (selection frame, text or image grip): LiveEdit.
          if (op.action === "start") {
            editIds = op.ids;
            edit = new LiveEdit(engine, editIds);
          } else if (!edit) {
            throw new Error("session: edit before start");
          } else if (op.action === "move") {
            edit.update(moveItems(edit.start, editIds, op.dx, op.dy));
          } else if (op.action === "scale") {
            edit.update(scaleItems(edit.start, editIds, op.origin, op.factor));
          } else if (op.action === "finish") {
            edit.finish();
          } else if (op.action === "cancel") {
            edit.cancel();
          } else {
            throw new Error(`session: unknown edit action ${op.action}`);
          }
          break;
        case "remote":
          applyRemote(op);
          break;
        case "snapshot":
          snapshots.push(snapshot());
          break;
        default:
          throw new Error(`session: unknown op ${op.op}`);
      }
      returned.push(result);
    }
    snapshots.push(snapshot());
  } finally {
    unmount();
    engine.dispose();
  }
  return { returned, snapshots };
}

export const SESSION_FNS: FnSpec[] = area("session", "_lib/board/engine/BoardEngine.ts", {
  "boardEngine.constants": {
    input: {},
    kind: "constant",
    notes: "IDLE_COMMIT_MS: a typing session becomes an undo step after this long without a change. LIVE_GROUP_SEND_MS is the web's send throttle (web plumbing). PENCIL_NOTICE: the notice shown when Pencil-only turns itself on.",
    output: "{ IDLE_COMMIT_MS, LIVE_GROUP_SEND_MS, PENCIL_NOTICE }",
    run: () => ({ IDLE_COMMIT_MS, LIVE_GROUP_SEND_MS, PENCIL_NOTICE }),
    symbol: "IDLE_COMMIT_MS, LIVE_GROUP_SEND_MS, PENCIL_NOTICE",
  },
  "boardEngine.session": {
    input: {
      board: "Board (the board the canvas opens with; history step 0)",
      ops: "list of session ops — see fixtures/logic/README.md § Sessions",
      pencilOnly: "PencilOnlyState (optional; default all false)",
      touchscreen: "boolean (optional): the device has a touchscreen, so a pen is implicitly captured like a touch",
      view: "{ dpr, height, width } (optional; default 1024 × 768 at 1)",
    },
    kind: "sequence",
    notes:
      "The engine with its input layers (mountBoard: CanvasInput, GestureTracker, surface input, keyboard, palm guard, content tools), on a virtual clock that starts at 0. " +
      "New ids are new-1, new-2, …. `returned` has one entry per op (null unless the op returns something); `snapshots` has one entry per snapshot op plus one at the end.",
    output: "{ returned: unknown[], snapshots: Snapshot[] }",
    run: runSession,
    symbol: "BoardEngine, mountBoard",
    tolerance: { abs: 1e-6, rel: 1e-6 },
  },
});
