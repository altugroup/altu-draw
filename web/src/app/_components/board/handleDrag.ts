// SPDX-License-Identifier: AGPL-3.0-or-later

import type { PointerEvent as ReactPointerEvent } from "react";
import { pencilOnlyStore } from "../../_lib/board/pencilOnly";

/**
 * A drag on a handle (text grip and corners, image grip and resize, the
 * selection frame and its corners). The handle captures the pointer on
 * itself and stops the press from reaching the board, so it never draws or
 * pans (spec §3.5). Only the pointer that pressed it moves it (§4.2); a
 * `pointercancel` reverts (§18.6).
 *
 * In Pencil-only mode a finger never edits: it is left alone to pan.
 * Returns false when the press was not taken.
 */
export function beginHandleDrag(
  event: ReactPointerEvent<Element>,
  handlers: {
    cancel(): void;
    end(): void;
    move(event: PointerEvent): void;
  }
): boolean {
  if (event.pointerType === "mouse" && event.button !== 0) return false;
  if (event.pointerType === "touch" && pencilOnlyStore.getSnapshot().enabled) return false;
  event.stopPropagation();
  event.preventDefault();
  const id = event.pointerId;
  const element = event.currentTarget;
  try {
    element.setPointerCapture(id);
  } catch {
    // Already gone.
  }
  const onMove = (e: PointerEvent) => {
    if (e.pointerId === id) handlers.move(e);
  };
  const finish = (e: PointerEvent, cancelled: boolean) => {
    if (e.pointerId !== id) return;
    window.removeEventListener("pointermove", onMove);
    window.removeEventListener("pointerup", onUp);
    window.removeEventListener("pointercancel", onCancel);
    if (cancelled) handlers.cancel();
    else handlers.end();
  };
  const onUp = (e: PointerEvent) => finish(e, false);
  const onCancel = (e: PointerEvent) => finish(e, true);
  window.addEventListener("pointermove", onMove);
  window.addEventListener("pointerup", onUp);
  window.addEventListener("pointercancel", onCancel);
  return true;
}
