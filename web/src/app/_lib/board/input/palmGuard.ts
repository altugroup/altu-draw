// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Toolbar palm guard (spec §4.5).
 *
 * iPadOS rejects the palm only on the canvas: a hand resting on the toolbar
 * while writing would still press its buttons. So Pencil activity is tracked
 * on the window in the capture phase (pen pointerdown, pen pointermove with
 * a button pressed — a hovering Pencil does not count — and pen pointerup),
 * and a *finger* input inside a guarded zone is blocked when the Pencil was
 * active at any time from 1000 ms before that touch began until the input.
 *
 * Guarded zones are elements marked `data-palm-guard` (the toolbar and every
 * menu or popover opened from it). Blocked inputs: clicks, slider and other
 * input/change events, and the touch itself (cancelled at `touchstart`, which
 * stops a slider from moving and a click from being synthesised). Mouse and
 * pen input, and finger taps with no recent Pencil activity, pass.
 */

const LOOKBACK_MS = 1000;
const ZONE_SELECTOR = "[data-palm-guard]";

/** Pure rule: block when the latest Pencil activity is no older than one
 *  second before the touch began. */
export const shouldBlockFinger = (touchStartedAt: number, lastPenAt: number) =>
  lastPenAt >= touchStartedAt - LOOKBACK_MS;

const inZone = (target: EventTarget | null) =>
  target instanceof Element && target.closest(ZONE_SELECTOR) !== null;

/** The installed guard's rule for the finger touch in progress (none: never blocks). */
let currentTouchBlocked: () => boolean = () => false;

/**
 * Whether the finger touch that is down in a guarded zone right now comes
 * from a resting hand: for input the guard cannot cancel itself, such as a
 * sticker dragged out of the drawer (spec §11).
 */
export const isPalmTouch = () => currentTouchBlocked();

export function installPalmGuard(): () => void {
  let lastPenAt = -Infinity;
  /** The latest finger touch inside a zone, until shortly after it ends. */
  let touch: { endedAt: number | null; startedAt: number } | null = null;
  /** Slider values when the finger landed, to undo a blocked change. */
  const valueAtTouch = new WeakMap<HTMLInputElement, string>();

  const now = () => performance.now();
  const blockCurrent = () => touch !== null && shouldBlockFinger(touch.startedAt, lastPenAt);
  // A click or change from the finger arrives at or shortly after its lift.
  const touchIsRecent = () =>
    touch !== null && (touch.endedAt === null || now() - touch.endedAt < 600);

  const onPointerDown = (event: PointerEvent) => {
    if (event.pointerType === "pen") {
      // Not a reason to forget a palm already resting on the toolbar.
      lastPenAt = now();
    } else if (event.pointerType === "touch") {
      if (!inZone(event.target)) return;
      touch = { endedAt: null, startedAt: now() };
      if (event.target instanceof HTMLInputElement) {
        valueAtTouch.set(event.target, event.target.value);
      }
    } else {
      touch = null; // A mouse press is never blocked.
    }
  };
  const onPointerMove = (event: PointerEvent) => {
    if (event.pointerType === "pen" && event.buttons !== 0) lastPenAt = now();
  };
  const onPointerUp = (event: PointerEvent) => {
    if (event.pointerType === "pen") lastPenAt = now();
    else if (event.pointerType === "touch" && touch && touch.endedAt === null) touch.endedAt = now();
  };
  const onTouchStart = (event: TouchEvent) => {
    if (inZone(event.target) && shouldBlockFinger(now(), lastPenAt)) {
      event.preventDefault();
      event.stopPropagation();
    }
  };
  const blockIfPalm = (event: Event) => {
    if (!inZone(event.target) || !touchIsRecent() || !blockCurrent()) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    const target = event.target;
    if (target instanceof HTMLInputElement && valueAtTouch.has(target)) {
      target.value = valueAtTouch.get(target)!;
    }
  };

  const isBlocked = () => touch !== null && touch.endedAt === null && blockCurrent();
  currentTouchBlocked = isBlocked;

  const capture = { capture: true } as const;
  const activeCapture = { capture: true, passive: false } as const;
  window.addEventListener("pointerdown", onPointerDown, capture);
  window.addEventListener("pointermove", onPointerMove, capture);
  window.addEventListener("pointerup", onPointerUp, capture);
  window.addEventListener("touchstart", onTouchStart, activeCapture);
  for (const type of ["click", "input", "change"]) {
    window.addEventListener(type, blockIfPalm, capture);
  }

  return () => {
    if (currentTouchBlocked === isBlocked) currentTouchBlocked = () => false;
    window.removeEventListener("pointerdown", onPointerDown, capture);
    window.removeEventListener("pointermove", onPointerMove, capture);
    window.removeEventListener("pointerup", onPointerUp, capture);
    window.removeEventListener("touchstart", onTouchStart, activeCapture);
    for (const type of ["click", "input", "change"]) {
      window.removeEventListener(type, blockIfPalm, capture);
    }
  };
}
