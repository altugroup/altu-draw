// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * WebKit gesture suppression on the board surface (spec §3.2).
 *
 * - Safari's proprietary `gesturestart/change/end` events are cancelled:
 *   iPadOS ignores `touch-action` for pinch, so without this two fingers
 *   zoom the page and WebKit cancels the app's pointers.
 * - `touchstart`/`touchmove` are cancelled only while more than one touch is
 *   down. WebKit counts the Pencil as a touch, so a resting palm plus the
 *   Pencil is two contacts; while deciding whether that is a pinch it holds
 *   back the second contact's pointer events and cancels them if it claims
 *   the gesture, losing a quick dash written over the palm. The block has to
 *   happen at `touchstart` (`touchmove` is too late). A lone finger is never
 *   blocked, so taps on buttons inside the board still click.
 *
 * Returns a function that removes the listeners.
 */
export function installWebkitGuards(surface: HTMLElement): () => void {
  const cancel = (event: Event) => event.preventDefault();
  const multiTouch = (event: TouchEvent) => {
    if (event.touches.length > 1 && event.cancelable) event.preventDefault();
  };
  const active = { passive: false } as const;
  const gestureEvents = ["gesturestart", "gesturechange", "gestureend"];

  for (const type of gestureEvents) surface.addEventListener(type, cancel, active);
  surface.addEventListener("touchstart", multiTouch, active);
  surface.addEventListener("touchmove", multiTouch, active);

  return () => {
    for (const type of gestureEvents) surface.removeEventListener(type, cancel);
    surface.removeEventListener("touchstart", multiTouch);
    surface.removeEventListener("touchmove", multiTouch);
  };
}
