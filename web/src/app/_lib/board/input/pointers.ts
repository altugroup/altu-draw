// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Pointer facts the input rules depend on (spec §3.3, §3.4, §6.2).
 *
 * iPadOS Safari treats a touch, and a pen on a touchscreen (the Apple
 * Pencil), as implicitly captured by the element it landed on. Capturing such
 * a pointer on any *other* element stops or redirects its later moves, so a
 * stroke would get only its first point. Mouse pointers (and pens on devices
 * without a touchscreen) are not captured implicitly and need an explicit
 * `setPointerCapture` to keep a drag going outside the element.
 */

export type PointerKind = "mouse" | "pen" | "touch";

export const pointerKind = (event: { pointerType: string }): PointerKind =>
  event.pointerType === "pen" ? "pen" : event.pointerType === "touch" ? "touch" : "mouse";

export const isTouchscreenDevice = () =>
  typeof navigator !== "undefined" && navigator.maxTouchPoints > 0;

/** Touches and touchscreen pens: already captured where they landed. */
export const hasImplicitCapture = (event: { pointerType: string }) =>
  event.pointerType === "touch" || (event.pointerType === "pen" && isTouchscreenDevice());

/**
 * Capture `event`'s pointer on `owner`, the element that owns the drag,
 * following §3.3: an implicitly captured pointer is only (re)captured on the
 * element it landed on, never moved to a different one.
 */
export function capturePointer(owner: Element, event: PointerEvent) {
  if (hasImplicitCapture(event) && event.target !== owner) return;
  try {
    owner.setPointerCapture(event.pointerId);
  } catch {
    // The pointer is already gone (e.g. cancelled): nothing to capture.
  }
}

/**
 * Whether a `pointerleave` from this pointer means anything. WebKit fires
 * `pointerleave` mid-gesture for touches and touchscreen pens, whose own
 * `pointerup`/`pointercancel` still arrives, so those are ignored (§3.4).
 */
export const leaveIsMeaningful = (event: { pointerType: string }) => !hasImplicitCapture(event);

/** Any of the modifier keys that turn a mouse or pen press into a pan. */
export const hasModifier = (event: {
  altKey: boolean;
  ctrlKey: boolean;
  metaKey: boolean;
  shiftKey: boolean;
}) => event.metaKey || event.ctrlKey || event.altKey || event.shiftKey;

/**
 * Every sample the browser coalesced into this move (spec §6.2). The Pencil
 * samples at 240 Hz while `pointermove` arrives once per frame; without the
 * coalesced samples a fast dash would be a stub.
 */
export function coalescedSamples(event: PointerEvent): PointerEvent[] {
  const samples =
    typeof event.getCoalescedEvents === "function" ? event.getCoalescedEvents() : [];
  return samples.length > 0 ? samples : [event];
}

/** The pointer's position relative to `element`'s top-left, in CSS px. */
export function localPoint(element: Element, event: { clientX: number; clientY: number }) {
  const rect = element.getBoundingClientRect();
  return { x: event.clientX - rect.left, y: event.clientY - rect.top };
}
