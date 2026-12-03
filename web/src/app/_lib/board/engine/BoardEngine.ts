// SPDX-License-Identifier: AGPL-3.0-or-later

import {
  afterResize,
  clampZoom,
  INITIAL_CAMERA,
  toBoard,
  zoomAround,
  type Camera,
} from "../camera";
import { History, sameBoard } from "../history";
import { existingIds } from "../selection";
import { fontSizePx, isBlankText } from "../text";
import { RecentStrokes } from "../input/doubleTap";
import {
  clampOpacity,
  clampSize,
  type BrushChoice,
  type ShapeChoice,
  type ToolMode,
} from "../tools";
import type { Board, Point, Stroke, TextBox } from "../types";
import type { ToolPressHandler } from "./actions";
import { BrushPreview } from "./brushPreview";
import { Renderer } from "./renderer";
import { UiStore, type BoardUiState } from "./uiState";

/**
 * The board's state and the operations on it, independent of React and of
 * the DOM event plumbing (which lives in `canvasInput`, `surfaceInput` and
 * `keyboardInput`).
 *
 * - `board` is the live board. It equals the current history step except
 *   while an action is changing it in place (an eraser sweep).
 * - Every history step is handed to sync (`commit`); content changes outside
 *   history ask sync to save soon.
 * - The camera is a plain field, so every write builds on the latest value
 *   (spec §2.1) — two writes in one event see each other.
 */

/** What the board tells the sync layer (spec §17). */
export type SyncPort = {
  /** A new history step (including undo and redo). */
  commit(board: Board): void;
  /** Content changed outside history: save soon. */
  saveSoon(): void;
};

const noSync: SyncPort = {
  commit: () => {},
  saveSoon: () => {},
};

export const PENCIL_NOTICE =
  "Pencil detected — a finger now pans the board instead of drawing. " +
  "Turn “Pencil only” off in the toolbar to go back.";
const NOTICE_MS = 8000;
/** A typing session (or a run of size changes) commits after this much quiet. */
export const IDLE_COMMIT_MS = 1000;
/**
 * While a change group is open (typing, a font-size drag), the live board
 * goes to peers at most this often, so they see the text as it is typed.
 * It travels the ordinary sync path, which peers fold into every history
 * step: no undo step appears on their side. This device's own undo step is
 * still recorded when the group ends.
 */
export const LIVE_GROUP_SEND_MS = 150;

type Listener = () => void;

export class BoardEngine {
  readonly ui = new UiStore();
  readonly renderer: Renderer;
  readonly preview: BrushPreview;
  /** Strokes committed lately, for double-taps and click specks (§8). */
  readonly recent = new RecentStrokes();

  sync: SyncPort = noSync;
  /** Last pointer position over the board, in board units (spec §15). */
  lastPointer: Point | null = null;
  /** The next canvas press only calls preventDefault (spec §8.4). */
  pressConsumed = false;

  private live: Board;
  private readonly history: History;
  private cameraValue: Camera = INITIAL_CAMERA;
  private viewSize: { height: number; width: number } | null = null;
  private localLive: Stroke | null = null;
  private readOnlyValue = false;
  private noticeTimer: ReturnType<typeof setTimeout> | null = null;
  private readonly tools = new Map<ToolMode, ToolPressHandler>();
  /** Called before history jumps so an open action can be wrapped up. */
  private interruptOpen: () => void = () => {};
  private readonly boardListeners = new Set<Listener>();
  /** Open handle drags, cancelled by undo, redo and clear. */
  private readonly interrupts = new Set<Listener>();
  private readonly cameraListeners = new Set<Listener>();

  /**
   * A change that keeps going (typing, a size drag while editing) lands on
   * the live board at once and becomes one undo step: committed after 1 s
   * of quiet or when something else happens, and amended while the same
   * group continues and nothing else was recorded in between.
   */
  private group: { dirty: boolean; key: string; version: number | null } | null = null;
  private groupTimer: ReturnType<typeof setTimeout> | null = null;
  /** Text boxes created or edited on this device (empty-box cleanup). */
  private readonly localTexts = new Set<string>();
  private liveSendTimer: ReturnType<typeof setTimeout> | null = null;
  private liveSendAt = 0;
  /**
   * Heights text boxes are shown at when that is more than their stored
   * height (rendered LaTeX can be taller than the source was), in board
   * units. Display-only: hit-testing and the selection frame use it, the
   * board data does not change.
   */
  private readonly shownHeights = new Map<string, number>();
  private shownVersion = 0;
  private hitCache: { board: Board; result: Board; version: number } | null = null;
  private readonly shownListeners = new Set<Listener>();

  constructor(initial: Board) {
    this.live = initial;
    this.history = new History(initial);
    this.renderer = new Renderer({
      board: () => this.live,
      camera: () => this.cameraValue,
      grid: () => this.ui.get().grid,
      liveStrokes: () => (this.localLive ? [this.localLive] : []),
    });
    this.preview = new BrushPreview(() => {
      const state = this.ui.get();
      return {
        brush: state.brush,
        color: state.color,
        opacity: state.opacity,
        size: state.size,
        zoom: this.cameraValue.zoom,
      };
    });
  }

  get state(): BoardUiState {
    return this.ui.get();
  }

  // ── Board and history ──────────────────────────────────────────────

  get board(): Board {
    return this.live;
  }

  /** The board as of the current history step (no in-place changes). */
  get committedBoard(): Board {
    return this.history.current;
  }

  /** Board changes (live board replaced), for the DOM layers. */
  subscribeBoard = (listener: Listener) => {
    this.boardListeners.add(listener);
    return () => {
      this.boardListeners.delete(listener);
    };
  };

  private setLive(next: Board) {
    if (next === this.live) return;
    this.live = next;
    this.renderer.invalidate("board", "front");
    for (const listener of this.boardListeners) listener();
  }

  /**
   * Make the board read-only or editable again (spec §17.8). Going
   * read-only first wraps up whatever is in progress, so nothing is lost;
   * from then on every change from this device is refused here, whichever
   * tool, key or paste asked for it. Changes from other devices still land.
   */
  setReadOnly(readOnly: boolean) {
    if (this.readOnlyValue === readOnly) return;
    if (readOnly) {
      this.interruptAll();
      this.endGroup();
      this.setLocalLive(null);
      this.preview.hide(true);
      this.ui.set({ activeImageId: null, editingTextId: null, marquee: null, selection: [] });
    }
    this.readOnlyValue = readOnly;
  }

  /** The board can be looked at, panned and zoomed; nothing on it changes. */
  get readOnly(): boolean {
    return this.readOnlyValue;
  }

  /** Change the live board without a history step (e.g. mid-sweep). */
  setLiveBoard(next: Board) {
    if (this.readOnly) return;
    if (next === this.live) return;
    this.setLive(next);
    this.sync.saveSoon();
  }

  /**
   * Make `next` the live board and a new undo step, and hand it to sync.
   * An action that changed nothing records no step. Returns whether a step
   * was recorded. A pending typing session is recorded first, as its own step.
   */
  commit(next: Board): boolean {
    if (this.readOnly) return false;
    this.flushGroup();
    const pushed = this.history.push(next);
    if (!sameBoard(next, this.live)) this.setLive(next);
    if (pushed) {
      this.sync.commit(this.live);
      this.syncHistoryFlags();
    }
    return pushed;
  }

  /**
   * Put `next` on the live board as part of the change group `key` (see
   * `group`). A different key first records the previous group.
   */
  changeLive(next: Board, key: string) {
    if (this.readOnly) return;
    if (this.group?.key !== key) {
      this.flushGroup();
      this.group = { dirty: false, key, version: null };
    }
    if (next === this.live) return;
    this.group.dirty = true;
    this.setLive(next);
    this.sync.saveSoon();
    this.sendGroupLive();
    if (this.groupTimer) clearTimeout(this.groupTimer);
    this.groupTimer = setTimeout(() => this.flushGroup(), IDLE_COMMIT_MS);
  }

  /** Send the live board to peers, throttled (see LIVE_GROUP_SEND_MS). */
  private sendGroupLive() {
    if (this.liveSendTimer) return;
    const send = () => {
      this.liveSendTimer = null;
      if (!this.group?.dirty) return;
      this.liveSendAt = performance.now();
      this.sync.commit(this.live);
    };
    const wait = LIVE_GROUP_SEND_MS - (performance.now() - this.liveSendAt);
    if (wait <= 0) send();
    else this.liveSendTimer = setTimeout(send, wait);
  }

  /** The open change group's key, if any. */
  get groupKey(): string | null {
    return this.group?.key ?? null;
  }

  /** Record the pending change group now (it stays open for amending). */
  flushGroup() {
    if (this.groupTimer) clearTimeout(this.groupTimer);
    this.groupTimer = null;
    if (this.liveSendTimer) clearTimeout(this.liveSendTimer);
    this.liveSendTimer = null;
    const group = this.group;
    if (!group || !group.dirty) return;
    group.dirty = false;
    const amending = group.version !== null && group.version === this.history.version;
    let recorded: boolean;
    if (amending) {
      const outcome = this.history.amend(this.live);
      recorded = outcome !== "unchanged";
      // Folded back into the step before: the next change starts a new step.
      group.version = outcome === "removed" ? null : this.history.version;
    } else {
      recorded = this.history.push(this.live);
      if (recorded) group.version = this.history.version;
    }
    if (recorded) {
      this.sync.commit(this.live);
      this.syncHistoryFlags();
    }
  }

  /** Record the pending group and close it: the next change is a new step. */
  endGroup() {
    this.flushGroup();
    this.group = null;
  }

  undo() {
    this.jump(() => this.history.undo());
  }

  redo() {
    this.jump(() => this.history.redo());
  }

  private jump(step: () => Board | null) {
    if (this.readOnly) return;
    this.interruptAll();
    this.endGroup();
    const board = step();
    if (!board) return;
    this.setLive(board);
    this.ui.set({ activeImageId: null, editingTextId: null, marquee: null, selection: [] });
    this.syncHistoryFlags();
    this.sync.commit(board);
  }

  /** Remove all strokes, text and images as one undo step. */
  clearBoard() {
    if (this.readOnly) return;
    this.interruptAll();
    this.endGroup();
    this.commit({ ...this.live, images: [], strokes: [], texts: [] });
    this.ui.set({ activeImageId: null, editingTextId: null, marquee: null, selection: [] });
  }

  /**
   * A change from another device (spec §12, §17): applied to the live board
   * and folded into every history step, and items a peer removed are no
   * longer active.
   */
  applyRemote(apply: (board: Board, current: boolean) => Board) {
    this.setLive(apply(this.live, true));
    this.history.rebase(apply);
    const { activeImageId, editingTextId, selection } = this.ui.get();
    const ids = new Set<string>([
      ...this.live.strokes.map((item) => item.id),
      ...this.live.texts.map((item) => item.id),
      ...this.live.images.map((item) => item.id),
    ]);
    this.ui.set({
      activeImageId: activeImageId && ids.has(activeImageId) ? activeImageId : null,
      editingTextId: editingTextId && ids.has(editingTextId) ? editingTextId : null,
      selection: selection.every((id) => ids.has(id))
        ? selection
        : selection.filter((id) => ids.has(id)),
    });
  }

  private syncHistoryFlags() {
    this.ui.set({ canRedo: this.history.canRedo, canUndo: this.history.canUndo });
  }

  /** Register a drag to cancel if undo, redo or clear jumps the board. */
  onInterrupt(cancel: Listener): () => void {
    this.interrupts.add(cancel);
    return () => {
      this.interrupts.delete(cancel);
    };
  }

  private interruptAll() {
    this.interruptOpen();
    for (const cancel of [...this.interrupts]) cancel();
  }

  /** Lets the input layer finish its open action before undo/redo/clear. */
  setInterruptHandler(handler: () => void) {
    this.interruptOpen = handler;
  }

  /**
   * Wrap up whatever is in progress: an open stroke or sweep is committed,
   * a handle drag is cancelled and a typing session is recorded. Used when
   * the canvas is left, before sync saves and lets go of the board.
   */
  finishOpenActions() {
    this.interruptAll();
    this.endGroup();
  }

  // ── Shown text sizes ───────────────────────────────────────────────

  /** A text box is shown `height` board units tall (see `shownHeights`). */
  noteShownHeight(id: string, height: number) {
    const box = this.live.texts.find((item) => item.id === id);
    const extra = box !== undefined && height > box.height + 0.5;
    const previous = this.shownHeights.get(id);
    if (extra ? previous !== undefined && Math.abs(previous - height) < 0.5 : previous === undefined) return;
    if (extra) this.shownHeights.set(id, height);
    else this.shownHeights.delete(id);
    this.shownVersion += 1;
    for (const listener of this.shownListeners) listener();
  }

  /** A box stopped being shown (removed, or now being edited). */
  forgetShownHeight(id: string) {
    if (!this.shownHeights.delete(id)) return;
    this.shownVersion += 1;
    for (const listener of this.shownListeners) listener();
  }

  subscribeShown = (listener: Listener) => {
    this.shownListeners.add(listener);
    return () => {
      this.shownListeners.delete(listener);
    };
  };

  getShownVersion = () => this.shownVersion;

  /**
   * The live board with text boxes at the size they are shown, for
   * hit-testing, marquees and the selection frame. Never stored.
   */
  get hitBoard(): Board {
    const cache = this.hitCache;
    if (cache && cache.board === this.live && cache.version === this.shownVersion) return cache.result;
    let result = this.live;
    if (this.shownHeights.size > 0) {
      const texts = this.live.texts.map((box) => {
        const shown = this.shownHeights.get(box.id);
        return shown !== undefined && shown > box.height ? { ...box, height: shown } : box;
      });
      result = { ...this.live, texts };
    }
    this.hitCache = { board: this.live, result, version: this.shownVersion };
    return result;
  }

  // ── Live stroke ────────────────────────────────────────────────────

  /** The stroke in progress: painted at once. It stays on this device. */
  setLocalLive(stroke: Stroke | null) {
    this.localLive = this.readOnly ? null : stroke;
    this.renderer.paintLiveNow();
  }

  // ── Camera ─────────────────────────────────────────────────────────

  get camera(): Camera {
    return this.cameraValue;
  }

  /** Camera changes, for the DOM layers that follow the board. */
  subscribeCamera = (listener: Listener) => {
    this.cameraListeners.add(listener);
    return () => {
      this.cameraListeners.delete(listener);
    };
  };

  getCamera = () => this.cameraValue;

  /** Centre the view on a board point, keeping the zoom. */
  centerOn(point: Point) {
    const center = this.viewCenterScreen();
    const zoom = this.cameraValue.zoom;
    this.setCamera({ x: center.x - point.x * zoom, y: center.y - point.y * zoom, zoom });
  }

  setCamera(next: Camera) {
    const zoom = clampZoom(next.zoom);
    const camera = { x: next.x, y: next.y, zoom };
    if (
      camera.x === this.cameraValue.x &&
      camera.y === this.cameraValue.y &&
      camera.zoom === this.cameraValue.zoom
    ) {
      return;
    }
    this.cameraValue = camera;
    this.renderer.invalidateAll();
    for (const listener of this.cameraListeners) listener();
    if (this.ui.get().zoom !== zoom) {
      this.ui.set({ zoom });
      this.preview.update();
    }
  }

  /** "Back to start": the initial camera. */
  resetCamera() {
    this.setCamera(INITIAL_CAMERA);
  }

  zoomAt(anchor: Point, zoom: number) {
    this.setCamera(zoomAround(this.cameraValue, anchor, zoom));
  }

  /** The zoom slider: zoom around the centre of the view. */
  zoomAtCenter(zoom: number) {
    this.zoomAt(this.viewCenterScreen(), zoom);
  }

  viewCenterScreen(): Point {
    const size = this.viewSize ?? { height: 0, width: 0 };
    return { x: size.width / 2, y: size.height / 2 };
  }

  /** Where T, paste and stickers go: the last pointer, or the view centre. */
  placementPoint(): Point {
    return this.lastPointer ?? toBoard(this.cameraValue, this.viewCenterScreen());
  }

  get viewport() {
    return this.viewSize;
  }

  /** The view was measured; later size changes keep the view centred. */
  resize(width: number, height: number, dpr: number) {
    const previous = this.viewSize;
    this.viewSize = { height, width };
    if (previous) {
      const dw = width - previous.width;
      const dh = height - previous.height;
      if (dw !== 0 || dh !== 0) this.setCamera(afterResize(this.cameraValue, dw, dh));
    }
    this.renderer.resize({ dpr, height, width });
  }

  // ── Toolbar settings ───────────────────────────────────────────────

  setTool(tool: ToolMode) {
    const patch: Partial<BoardUiState> = { tool };
    // Any tool but Select clears the selection and any marquee.
    if (tool !== "select") {
      patch.selection = [];
      patch.marquee = null;
    }
    // Draw deactivates the active text box or image.
    if (tool === "draw") {
      patch.activeImageId = null;
      this.setEditingText(null);
    }
    this.ui.set(patch);
    this.preview.hide(true);
  }

  /** Picking a brush also switches to Draw. */
  setBrush(brush: BrushChoice) {
    this.ui.set({ brush });
    this.setTool("draw");
  }

  /** Picking a shape also switches to Draw. */
  setShape(shape: ShapeChoice) {
    this.ui.set({ shape });
    this.setTool("draw");
  }

  /** The active colour; a box being edited is recoloured as one step. */
  setColor(color: string) {
    this.ui.set({ color });
    this.preview.update();
    const box = this.editingBox();
    if (box && box.color !== color) {
      this.commit(replaceText(this.live, { ...box, color }));
    }
  }

  /** The brush size; a box being edited takes the matching font size. */
  setSize(size: number) {
    const clamped = clampSize(size);
    this.ui.set({ size: clamped });
    this.preview.update();
    const box = this.editingBox();
    if (box) {
      const fontSize = fontSizePx(clamped) / this.cameraValue.zoom;
      if (fontSize !== box.fontSize) {
        // A slider drag is many changes: one step, recorded on release.
        this.changeLive(replaceText(this.live, { ...box, fontSize }), `font:${box.id}`);
      }
    }
  }

  setOpacity(opacity: number) {
    this.ui.set({ opacity: clampOpacity(opacity) });
    this.preview.update();
  }

  toggleGrid() {
    this.ui.set({ grid: !this.ui.get().grid });
    this.renderer.invalidate("board");
  }

  toggleLatex() {
    this.ui.set({ latex: !this.ui.get().latex });
  }

  toggleHints() {
    this.ui.set({ hints: !this.ui.get().hints });
  }

  /** Show the Size/Opacity preview at the view centre while dragging. */
  setSliderPreview(active: boolean) {
    this.preview.setPinned(active, this.viewCenterScreen());
    if (!active && this.group?.key.startsWith("font:")) this.endGroup();
  }

  // ── Active items ───────────────────────────────────────────────────

  deactivateImage() {
    this.ui.set({ activeImageId: null });
  }

  /** The text box being edited, if it still exists. */
  editingBox(): TextBox | null {
    const id = this.ui.get().editingTextId;
    return id ? this.live.texts.find((box) => box.id === id) ?? null : null;
  }

  /**
   * Start editing a box, or stop (null). The open typing session is
   * recorded first; then every other empty box this device made is removed
   * as part of the current step, not a step of its own (spec §9.6).
   */
  setEditingText(id: string | null) {
    if (id !== null && this.readOnly) return;
    if (this.ui.get().editingTextId === id) return;
    this.endGroup();
    if (id) this.localTexts.add(id);
    this.ui.set({ editingTextId: id });
    this.removeBlankTexts(id);
  }

  /** Remember a box made here, so it is cleaned up if left empty. */
  noteLocalText(id: string) {
    this.localTexts.add(id);
  }

  private removeBlankTexts(keep: string | null) {
    if (this.readOnly) return;
    const blank = new Set(
      this.live.texts
        .filter((box) => box.id !== keep && this.localTexts.has(box.id) && isBlankText(box))
        .map((box) => box.id)
    );
    if (blank.size === 0) return;
    const strip = (board: Board): Board =>
      board.texts.some((box) => blank.has(box.id) && isBlankText(box))
        ? { ...board, texts: board.texts.filter((box) => !(blank.has(box.id) && isBlankText(box))) }
        : board;
    const atStep = this.history.current === this.live;
    this.history.rewriteAll(strip);
    this.setLive(atStep ? this.history.current : strip(this.live));
    for (const id of blank) this.localTexts.delete(id);
    this.sync.commit(this.live);
    this.syncHistoryFlags();
  }

  /** Escape: the active text box or image first, else the selection. */
  escape() {
    const { activeImageId, editingTextId, selection } = this.ui.get();
    if (activeImageId || editingTextId) {
      this.ui.set({ activeImageId: null });
      this.setEditingText(null);
    } else if (selection.length > 0) {
      this.ui.set({ selection: [] });
    }
  }

  /** Select these items (switches nothing; the caller picks the tool). */
  select(ids: string[]) {
    if (this.readOnly) return;
    this.ui.set({ selection: existingIds(this.live, ids) });
  }

  /** Delete the active image as one undo step. */
  deleteActiveImage() {
    const id = this.ui.get().activeImageId;
    if (!id) return;
    this.commit({ ...this.live, images: this.live.images.filter((image) => image.id !== id) });
    this.ui.set({ activeImageId: null });
  }

  // ── Tools registry (stage 2 extension point) ───────────────────────

  /** Install the press handler for Select, Fill or Text. */
  registerTool(tool: ToolMode, handler: ToolPressHandler) {
    this.tools.set(tool, handler);
  }

  toolHandler(tool: ToolMode): ToolPressHandler | undefined {
    return this.tools.get(tool);
  }

  // ── Notices ────────────────────────────────────────────────────────

  /** Show the board notice; it hides itself after 8 s (restarted on show). */
  showNotice(text: string) {
    if (this.noticeTimer) clearTimeout(this.noticeTimer);
    this.ui.set({ notice: text });
    this.noticeTimer = setTimeout(() => this.dismissNotice(), NOTICE_MS);
  }

  dismissNotice() {
    if (this.noticeTimer) clearTimeout(this.noticeTimer);
    this.noticeTimer = null;
    this.ui.set({ notice: null });
  }

  dispose() {
    if (this.noticeTimer) clearTimeout(this.noticeTimer);
    if (this.liveSendTimer) clearTimeout(this.liveSendTimer);
    this.endGroup();
    this.renderer.detach();
  }
}

/** The board with one text box replaced (matched by id). */
export const replaceText = (board: Board, box: TextBox): Board => ({
  ...board,
  texts: board.texts.map((item) => (item.id === box.id ? box : item)),
});
