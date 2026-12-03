// SPDX-License-Identifier: AGPL-3.0-or-later

import { toBoard } from "../camera";
import { capturePointer, localPoint, pointerKind, type PointerKind } from "../input/pointers";
import { marqueeSelection, moveItems, rectFromPoints, selectHitAt } from "../selection";
import type { Point } from "../types";
import type { EndReason, PointerAction, ToolPressHandler } from "./actions";
import type { BoardEngine } from "./BoardEngine";
import { LiveEdit } from "./liveEdit";

/**
 * The Select tool's canvas press (spec §9.7). A press that hits an item
 * selects it and starts moving it at once; a miss clears the selection and
 * starts a marquee. Either way the pointer is taken, so a finger that
 * selects never pans (the gesture layer sees it as claimed).
 */
export function selectPressHandler(engine: BoardEngine): ToolPressHandler {
  return (event, at) => {
    const canvas = event.currentTarget as HTMLCanvasElement;
    capturePointer(canvas, event);
    const hit = selectHitAt(engine.hitBoard, at, engine.camera.zoom);
    if (hit) {
      engine.select([hit]);
      return { action: new MoveItemsAction(engine, canvas, event, [hit]), type: "action" };
    }
    engine.ui.set({ selection: [] });
    return { action: new MarqueeAction(engine, canvas, event, at), type: "action" };
  };
}

/** Moving selected items by the pointer movement, in board units. */
export class MoveItemsAction implements PointerAction {
  readonly kind: PointerKind;
  readonly pointerId: number;
  private readonly edit: LiveEdit;
  private readonly origin: Point;

  constructor(
    private readonly engine: BoardEngine,
    private readonly canvas: HTMLElement,
    event: PointerEvent,
    private readonly ids: string[]
  ) {
    this.kind = pointerKind(event);
    this.pointerId = event.pointerId;
    this.origin = localPoint(canvas, event);
    this.edit = new LiveEdit(engine, ids);
  }

  move(event: PointerEvent) {
    const p = localPoint(this.canvas, event);
    const zoom = this.engine.camera.zoom;
    this.edit.update(
      moveItems(this.edit.start, this.ids, (p.x - this.origin.x) / zoom, (p.y - this.origin.y) / zoom)
    );
  }

  end(reason: EndReason) {
    if (reason.type === "cancel") this.edit.cancel();
    else this.edit.finish();
  }

  abort() {
    this.edit.cancel();
  }

  discard() {
    this.edit.cancel();
  }
}

/** A marquee: on release it selects what it caught; a cancel selects nothing. */
export class MarqueeAction implements PointerAction {
  readonly kind: PointerKind;
  readonly pointerId: number;
  private current: Point;

  constructor(
    private readonly engine: BoardEngine,
    private readonly canvas: HTMLElement,
    event: PointerEvent,
    private readonly start: Point
  ) {
    this.kind = pointerKind(event);
    this.pointerId = event.pointerId;
    this.current = start;
  }

  move(event: PointerEvent) {
    this.current = toBoard(this.engine.camera, localPoint(this.canvas, event));
    this.engine.ui.set({ marquee: rectFromPoints(this.start, this.current) });
  }

  end(reason: EndReason) {
    if (reason.type === "cancel") {
      this.clear();
      return;
    }
    if (reason.type === "up") this.current = toBoard(this.engine.camera, reason.at);
    const rect = rectFromPoints(this.start, this.current);
    this.engine.ui.set({ marquee: null, selection: marqueeSelection(this.engine.hitBoard, rect) });
  }

  abort() {
    this.clear();
  }

  discard() {
    this.clear();
  }

  private clear() {
    this.engine.ui.set({ marquee: null, selection: [] });
  }
}
