// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import { placeBelow, readSafeInsets, type Placement } from "../../_lib/ui/floating";
import { registerOpenMenu } from "../../_lib/ui/openMenus";

/**
 * Shared behaviour of dropdowns and popovers (spec §14.8):
 * - the trigger toggles the panel;
 * - an outside `pointerdown` closes it (not mousedown: iOS skips mousedown
 *   when the canvas handles a touch);
 * - Escape closes it and returns focus to the trigger, and does nothing
 *   else while a menu is open;
 * - it repositions on any scroll (capture phase, so the toolbar's sideways
 *   scroll counts) and on resize.
 */
export function useFloatingPanel({ keepOpenWithin }: { keepOpenWithin?: string } = {}) {
  const [open, setOpen] = useState(false);
  const [placement, setPlacement] = useState<Placement | null>(null);
  const triggerRef = useRef<HTMLButtonElement | null>(null);
  const panelRef = useRef<HTMLDivElement | null>(null);

  const close = useCallback((returnFocus = false) => {
    setOpen(false);
    if (returnFocus) triggerRef.current?.focus({ preventScroll: true });
  }, []);

  const toggle = useCallback(() => setOpen((value) => !value), []);

  const reposition = useCallback(() => {
    const trigger = triggerRef.current;
    if (!trigger) return;
    setPlacement(
      placeBelow(
        trigger.getBoundingClientRect(),
        { height: window.innerHeight, width: window.innerWidth },
        readSafeInsets(),
        panelRef.current?.offsetWidth ?? 0
      )
    );
  }, []);

  useLayoutEffect(() => {
    if (open) reposition();
  }, [open, reposition]);

  useEffect(() => {
    if (!open) return;
    const unregister = registerOpenMenu(Symbol("menu"));

    const onPointerDown = (event: PointerEvent) => {
      const target = event.target as Node | null;
      if (!target) return;
      if (panelRef.current?.contains(target) || triggerRef.current?.contains(target)) return;
      // A press there is not "outside" (the quick colours for the palette, spec §14.8).
      if (keepOpenWithin && target instanceof Element && target.closest(keepOpenWithin)) return;
      setOpen(false);
    };
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== "Escape") return;
      event.preventDefault();
      event.stopPropagation();
      close(true);
    };

    window.addEventListener("pointerdown", onPointerDown, true);
    window.addEventListener("keydown", onKeyDown, true);
    window.addEventListener("scroll", reposition, true);
    window.addEventListener("resize", reposition);
    return () => {
      unregister();
      window.removeEventListener("pointerdown", onPointerDown, true);
      window.removeEventListener("keydown", onKeyDown, true);
      window.removeEventListener("scroll", reposition, true);
      window.removeEventListener("resize", reposition);
    };
  }, [close, keepOpenWithin, open, reposition]);

  return { close, open, panelRef, placement, setOpen, toggle, triggerRef };
}

export const placementStyle = (placement: Placement | null): React.CSSProperties =>
  placement
    ? {
        left: placement.left,
        maxHeight: placement.maxHeight,
        right: placement.right,
        top: placement.top,
      }
    : { visibility: "hidden" };
