// SPDX-License-Identifier: AGPL-3.0-or-later

import { toBoard } from "../camera";
import { precisionForZoom } from "../../codec/quantize";
import { createItemId } from "../../createId";
import { recognizeShape } from "../../shapeSnap";
import { strokesTouchedBy, textsTouchedBy } from "../input/eraser";
import { isStartHold, snapMinSize, HoldTimer } from "../input/holdToSnap";
import { capturePointer, coalescedSamples, localPoint, pointerKind, type PointerKind } from "../input/pointers";
import { StrokeCapture } from "../input/strokeCapture";
import { eraserRadiusPx } from "../tools";
import type { Point } from "../types";
import type { EndReason, PointerAction } from "./actions";
import type { BoardEngine } from "./BoardEngine";

/**
 * The Draw tool's two actions: a stroke (Pen/Highlighter, any shape; spec §6, §7)
 * and an eraser sweep that removes strokes and text boxes (spec §6.7). Ownership is enforced by the caller;
 * these only see their own pointer's events.
 */

type Context = {
  canvas: HTMLCanvasElement;
  engine: BoardEngine;
  /** Whether this action is still the canvas's open action. */
  isOpen: (action: PointerAction) => boolean;
};

const boardPoint = (ctx: Context, event: { clientX: number; clientY: number }): Point =>
  toBoard(ctx.engine.camera, localPoint(ctx.canvas, event));

// ── Stroke ─────────────────────────────────────────────────────────────

export class StrokeAction implements PointerAction {
  readonly kind: PointerKind;
  readonly pointerId: number;
  private readonly capture: StrokeCapture;
  private readonly hold: HoldTimer;
  private lastBoard: Point;
  private finished = false;
  /** The live channel's port, fixed for this stroke (collaboration §4.3 `live`). */
  private readonly out: BoardEngine["strokeOut"];

  constructor(private readonly ctx: Context, event: PointerEvent) {
    const { engine } = ctx;
    this.kind = pointerKind(event);
    this.pointerId = event.pointerId;
    capturePointer(ctx.canvas, event);
    // Hide the hover preview and leave sizing mode.
    engine.preview.hide(true);

    const state = engine.state;
    const start = boardPoint(ctx, event);
    this.lastBoard = start;
    const style = {
      brush: state.brush === "highlighter" ? ("highlighter" as const) : ("pen" as const),
      color: state.color,
      opacity: state.opacity,
      // One grid step is at most 1/8 screen px at the zoom it is drawn at.
      precision: precisionForZoom(engine.camera.zoom),
      // Board units: the same setting draws the same width at any zoom.
      width: state.size,
    };
    this.capture = new StrokeCapture(createItemId(), start, state.shape, style);
    this.hold = new HoldTimer(() => this.onHold());
    if (this.capture.isFreehand) this.hold.update(localPoint(ctx.canvas, event));
    engine.setLocalLive(this.capture.stroke);
    this.out = engine.strokeOut;
    this.out?.start(this.capture.id, style, this.capture.stroke?.geometry ?? null, start);
  }

  /** Tell the live channel the stroke changed. */
  private changed() {
    this.out?.update(this.capture.id, this.capture.stroke?.geometry ?? null, this.lastBoard);
  }

  move(event: PointerEvent) {
    const { canvas, engine } = this.ctx;
    const samples = this.capture.isFreehand ? coalescedSamples(event) : [event];
    const points = samples.map((sample) => boardPoint(this.ctx, sample));
    this.lastBoard = points[points.length - 1];
    if (this.capture.addSamples(points, engine.camera.zoom)) {
      engine.setLocalLive(this.capture.stroke);
      this.changed();
    }
    if (this.capture.isFreehand) this.hold.update(localPoint(canvas, event));
  }

  end(reason: EndReason) {
    if (this.finished) return;
    this.finished = true;
    const { engine } = this.ctx;
    this.hold.cancel();
    const zoom = engine.camera.zoom;
    const up = reason.type === "up" ? toBoard(engine.camera, reason.at) : null;
    const stroke = this.capture.finish(up, zoom);
    const committed = stroke !== null && engine.commit({ ...engine.board, strokes: [...engine.board.strokes, stroke] });
    if (stroke) engine.recent.add(stroke, zoom, performance.now());
    // A tap that stores nothing ends the stream as dropped (§4.3).
    this.out?.end(this.capture.id, committed ? "commit" : "abandon");
    engine.setLocalLive(null);
    // Two quick taps of the Pencil tip are writing (":", "=", "i"), never a
    // double-tap: they activate nothing (spec §8.2).
  }

  abort() {
    this.drop();
  }

  discard() {
    this.drop();
  }

  private drop() {
    if (this.finished) return;
    this.finished = true;
    this.hold.cancel();
    this.out?.end(this.capture.id, "abandon");
    this.ctx.engine.setLocalLive(null);
  }

  /**
   * The pen rested for 500 ms (spec §7): a hold at the stroke start makes a
   * straight line; otherwise try to snap the stroke to a shape.
   */
  private onHold() {
    const { engine } = this.ctx;
    if (this.finished || !this.ctx.isOpen(this) || !this.capture.isFreehand) return;
    const zoom = engine.camera.zoom;
    if (isStartHold(this.capture.freehandPoints, zoom)) {
      this.capture.startLine(this.lastBoard);
      engine.setLocalLive(this.capture.stroke);
      this.changed();
      return;
    }
    const snap = recognizeShape(this.capture.freehandPoints, snapMinSize(zoom));
    if (!snap) return;
    this.capture.applySnap(snap, this.lastBoard);
    engine.setLocalLive(this.capture.stroke);
    this.changed();
  }
}

// ── Stroke eraser ──────────────────────────────────────────────────────

export class EraserAction implements PointerAction {
  readonly kind: PointerKind;
  readonly pointerId: number;
  private last: Point;
  private removedAny = false;
  private finished = false;

  constructor(private readonly ctx: Context, event: PointerEvent) {
    this.kind = pointerKind(event);
    this.pointerId = event.pointerId;
    capturePointer(ctx.canvas, event);
    ctx.engine.preview.hide(true);
    // An open typing session is its own step, not part of this sweep's.
    ctx.engine.endGroup();
    this.last = boardPoint(ctx, event);
    this.sweep(this.last, this.last);
  }

  move(event: PointerEvent) {
    for (const sample of coalescedSamples(event)) {
      const next = boardPoint(this.ctx, sample);
      this.sweep(this.last, next);
      this.last = next;
    }
  }

  /** The whole sweep is one undo step, only if something was removed. */
  end() {
    if (this.finished) return;
    this.finished = true;
    if (this.removedAny) this.ctx.engine.commit(this.ctx.engine.board);
  }

  /** Pinch abort: keep what was already removed (spec §4.4). */
  abort() {
    this.end();
  }

  /** A palm's sweep: put back what it removed. */
  discard() {
    if (this.finished) return;
    this.finished = true;
    if (this.removedAny) this.ctx.engine.setLiveBoard(this.ctx.engine.committedBoard);
  }

  private sweep(a: Point, b: Point) {
    const { engine } = this.ctx;
    const zoom = engine.camera.zoom;
    const radius = eraserRadiusPx(engine.state.size, zoom) / zoom;
    const board = engine.board;
    const strokes = strokesTouchedBy(board.strokes, a, b, radius);
    // Text boxes are hit at the height they are shown (rendered LaTeX can
    // be taller than the stored box).
    const texts = textsTouchedBy(engine.hitBoard.texts, a, b, radius);
    if (strokes.length === 0 && texts.length === 0) return;
    const goneStrokes = new Set(strokes);
    const goneTexts = new Set(texts);
    this.removedAny = true;
    engine.setLiveBoard({
      ...board,
      strokes: strokes.length ? board.strokes.filter((s) => !goneStrokes.has(s.id)) : board.strokes,
      texts: texts.length ? board.texts.filter((t) => !goneTexts.has(t.id)) : board.texts,
    });
    // An erased box that was being edited stops being edited.
    const editing = engine.state.editingTextId;
    if (editing && goneTexts.has(editing)) engine.setEditingText(null);
  }
}
