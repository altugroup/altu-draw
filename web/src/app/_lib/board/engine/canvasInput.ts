// SPDX-License-Identifier: AGPL-3.0-or-later

import { toBoard } from "../camera";
import type { GestureTracker } from "../input/gestures";
import {
  capturePointer,
  hasModifier,
  leaveIsMeaningful,
  localPoint,
  pointerKind,
} from "../input/pointers";
import { decidePress } from "../input/pressPolicy";
import { pencilOnlyStore } from "../pencilOnly";
import type { PointerAction } from "./actions";
import { activateAt } from "./activation";
import { PENCIL_NOTICE, type BoardEngine } from "./BoardEngine";
import { EraserAction, StrokeAction } from "./drawActions";

/**
 * Pointer input on the board canvas (spec §3.5, §4.1, §4.2, §5, §8.1).
 *
 * Listeners sit on the canvas itself, so they run before the surface's
 * pan/pinch listeners in the bubble phase: a stroke is marked open before
 * the gesture layer sees the same pointerdown.
 *
 * At most one action is open. The pointer that opened it owns it; moves,
 * ups and cancels from any other pointer never reach it (iPadOS cancels
 * touches it decides are the resting hand, and the palm lifts on its own —
 * ending the pen's stroke on those would cut letters short).
 */
export class CanvasInput {
  private open: PointerAction | null = null;
  /** Pointers the canvas took for a tool action: they never pan. */
  private readonly claimed = new Set<number>();
  /** Kind of the last canvas press, so a pen's dblclick is ignored. */
  private lastPressKind: string | null = null;
  /** When a double-click was handled from pointerdown (dblclick dedupe). */
  private lastActivationAt = -Infinity;

  constructor(
    private readonly engine: BoardEngine,
    private readonly gestures: GestureTracker
  ) {}

  // ── Facts for the gesture layer ────────────────────────────────────

  isClaimed(pointerId: number) {
    return this.claimed.has(pointerId);
  }

  hasNonFingerAction() {
    return this.open !== null && this.open.kind !== "touch";
  }

  /** A second finger landed: abort an action a finger owns (spec §4.4). */
  abortFingerAction() {
    const open = this.open;
    if (!open || open.kind !== "touch") return;
    this.open = null;
    this.claimed.delete(open.pointerId);
    open.abort();
  }

  /** Wrap up the open action before undo/redo/clear jumps the board. */
  interrupt() {
    const open = this.open;
    if (!open) return;
    this.open = null;
    this.claimed.delete(open.pointerId);
    open.end({ type: "cancel" });
  }

  // ── Wiring ─────────────────────────────────────────────────────────

  attach(canvas: HTMLCanvasElement): () => void {
    const context = { canvas, engine: this.engine, isOpen: (a: PointerAction) => this.open === a };

    const onDown = (event: PointerEvent) => this.down(event, canvas, context);
    const onMove = (event: PointerEvent) => this.move(event, canvas);
    const onUp = (event: PointerEvent) =>
      this.finish(event, { at: localPoint(canvas, event), type: "up" });
    const onCancel = (event: PointerEvent) => this.finish(event, { type: "cancel" });
    const onLeave = (event: PointerEvent) => this.leave(event);
    const onDoubleClick = (event: MouseEvent) => this.doubleClick(event, canvas);

    canvas.addEventListener("pointerdown", onDown);
    canvas.addEventListener("pointermove", onMove);
    canvas.addEventListener("pointerup", onUp);
    canvas.addEventListener("pointercancel", onCancel);
    canvas.addEventListener("pointerleave", onLeave);
    canvas.addEventListener("dblclick", onDoubleClick);
    return () => {
      canvas.removeEventListener("pointerdown", onDown);
      canvas.removeEventListener("pointermove", onMove);
      canvas.removeEventListener("pointerup", onUp);
      canvas.removeEventListener("pointercancel", onCancel);
      canvas.removeEventListener("pointerleave", onLeave);
      canvas.removeEventListener("dblclick", onDoubleClick);
    };
  }

  // ── Press ──────────────────────────────────────────────────────────

  private down(
    event: PointerEvent,
    canvas: HTMLCanvasElement,
    context: ConstructorParameters<typeof StrokeAction>[0]
  ) {
    const engine = this.engine;
    const kind = pointerKind(event);
    // Only the primary mouse button acts on the board (right-click doesn't draw).
    if (kind === "mouse" && event.button !== 0) return;
    this.lastPressKind = kind;
    // A read-only board takes no tool action; the press is left to pan.
    if (engine.readOnly) return;

    // 1. Pen first: Pencil detection, whatever the tool and modifiers.
    if (kind === "pen" && pencilOnlyStore.notePen()) engine.showNotice(PENCIL_NOTICE);

    const pencilOnly = pencilOnlyStore.getSnapshot().enabled;
    const decision = decidePress({
      imageActive: engine.state.activeImageId !== null,
      kind,
      modifier: hasModifier(event),
      open: this.open ? { kind: this.open.kind, pointerId: this.open.pointerId } : null,
      otherFingerDown: kind === "touch" && this.gestures.fingerCount > 0,
      pencilOnly,
      pointerId: event.pointerId,
      pressConsumed: engine.pressConsumed,
    });

    if (decision.type === "pass" || decision.type === "ignore") return;

    if (decision.discardOpen && this.open) {
      const palm = this.open;
      this.open = null;
      this.claimed.delete(palm.pointerId);
      palm.discard();
    }

    if (decision.type === "consume") {
      engine.pressConsumed = false;
      this.claimPress(event, canvas);
      return;
    }
    if (decision.type === "deactivate-image") {
      engine.deactivateImage();
      this.claimPress(event, canvas);
      return;
    }

    // §8.1: a mouse or finger double-click (never a pen; never a finger
    // in Pencil-only mode) on a text box or image opens it.
    if (kind !== "pen" && event.detail >= 2 && !(pencilOnly && kind === "touch")) {
      const at = toBoard(engine.camera, localPoint(canvas, event));
      if (activateAt(engine, at, null)) {
        this.lastActivationAt = performance.now();
        this.claimPress(event, canvas);
        return;
      }
    }

    const tool = engine.state.tool;
    let action: PointerAction | null = null;
    const hooked = engine.pressHook?.(event, toBoard(engine.camera, localPoint(canvas, event)));
    if (hooked?.type === "consumed") {
      this.claimPress(event, canvas);
      return;
    }
    if (hooked?.type === "action") {
      event.preventDefault();
      capturePointer(canvas, event);
      this.open = hooked.action;
      this.claimed.add(event.pointerId);
      if (kind !== "touch") this.gestures.retireFingers();
      return;
    }
    if (tool === "draw") {
      action =
        engine.state.brush === "eraser"
          ? new EraserAction(context, event)
          : new StrokeAction(context, event);
    } else {
      const handler = engine.toolHandler(tool);
      const result = handler?.(event, toBoard(engine.camera, localPoint(canvas, event)));
      if (result?.type === "consumed") {
        this.claimPress(event, canvas, tool !== "text");
        return;
      }
      if (result?.type === "action") action = result.action;
    }
    if (!action) return; // Nothing to act on: a finger may pan.

    // The Text tool must not preventDefault: the tap focuses the new box.
    if (tool !== "text") event.preventDefault();
    this.open = action;
    this.claimed.add(event.pointerId);
    // A pen or mouse action stops every finger already down (spec §4.3).
    if (kind !== "touch") this.gestures.retireFingers();
  }

  /** The press is used up: no drawing, and a finger does not pan. */
  private claimPress(event: PointerEvent, canvas: HTMLCanvasElement, preventDefault = true) {
    if (preventDefault) event.preventDefault();
    capturePointer(canvas, event);
    this.claimed.add(event.pointerId);
  }

  // ── Move, end, leave ───────────────────────────────────────────────

  private move(event: PointerEvent, canvas: HTMLCanvasElement) {
    const open = this.open;
    if (open) {
      if (event.pointerId === open.pointerId) open.move(event);
      return;
    }
    // Hover preview: a hovering mouse or Pencil in the Draw tool.
    const kind = pointerKind(event);
    if (kind !== "touch" && event.buttons === 0 && this.engine.state.tool === "draw" && !this.engine.readOnly) {
      this.engine.preview.hover(localPoint(canvas, event));
    }
  }

  private finish(event: PointerEvent, reason: Parameters<PointerAction["end"]>[0]) {
    this.claimed.delete(event.pointerId);
    const open = this.open;
    if (!open || open.pointerId !== event.pointerId) return;
    this.open = null;
    open.end(reason);
  }

  private leave(event: PointerEvent) {
    if (!leaveIsMeaningful(event)) {
      // WebKit fires these mid-gesture for touches and touchscreen pens.
      // Only a hovering Pencil (nothing open) leaving hides the preview.
      if (event.pointerType === "pen" && event.buttons === 0 && !this.open) {
        this.engine.preview.hide();
      }
      return;
    }
    // A mouse left the canvas: end and commit its stroke, hide the preview.
    const open = this.open;
    if (open && open.pointerId === event.pointerId) {
      this.open = null;
      this.claimed.delete(event.pointerId);
      open.end({ type: "leave" });
    }
    this.engine.preview.hide();
  }

  /** The `dblclick` fallback (§8.1), unless it follows a pen press. */
  private doubleClick(event: MouseEvent, canvas: HTMLCanvasElement) {
    if (this.engine.readOnly) return;
    if (this.lastPressKind === "pen") return;
    if (performance.now() - this.lastActivationAt < 600) return;
    if (this.lastPressKind === "touch" && pencilOnlyStore.getSnapshot().enabled) return;
    activateAt(this.engine, toBoard(this.engine.camera, localPoint(canvas, event)), null);
  }
}
