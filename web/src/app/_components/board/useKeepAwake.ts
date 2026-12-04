// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { type RefObject, useEffect, useState } from "react";
import { KeepAwake } from "../../_lib/board/keepAwake";
import { useDialogs } from "../../_lib/ui/dialogs";

/**
 * Keeps the screen awake while the board is showing (spec §17.9): a Screen
 * Wake Lock while the tab is visible, Settings and the paywall are closed and
 * there was a press or a key in the last 15 minutes. The browser lets go of
 * the lock when the tab is hidden; it is asked for again when it is visible.
 * A missing API or a refusal is ignored.
 */
export function useKeepAwake(rootRef: RefObject<HTMLElement | null>) {
  const { paywall, settings } = useDialogs();
  const covered = paywall !== null || settings !== null;
  const [keep] = useState(() => new KeepAwake(holdWakeLock()));

  useEffect(() => {
    const follow = () => keep.setShowing(document.visibilityState === "visible" && !covered);
    follow();
    document.addEventListener("visibilitychange", follow);
    return () => document.removeEventListener("visibilitychange", follow);
  }, [covered, keep]);

  useEffect(() => {
    const root = rootRef.current;
    const input = () => keep.input();
    root?.addEventListener("pointerdown", input, { capture: true, passive: true });
    window.addEventListener("keydown", input, { capture: true, passive: true });
    return () => {
      root?.removeEventListener("pointerdown", input, { capture: true });
      window.removeEventListener("keydown", input, { capture: true });
    };
  }, [keep, rootRef]);

  useEffect(() => () => keep.dispose(), [keep]);
}

/** `apply` for `KeepAwake`: takes or releases one screen wake lock. */
function holdWakeLock(): (awake: boolean) => void {
  let wanted = false;
  let sentinel: WakeLockSentinel | null = null;
  let asking = false;

  const ask = () => {
    if (asking || sentinel || typeof navigator === "undefined" || !("wakeLock" in navigator)) return;
    asking = true;
    let request: Promise<WakeLockSentinel>;
    try {
      request = navigator.wakeLock.request("screen");
    } catch {
      asking = false;
      return;
    }
    request.then(
      (lock) => {
        asking = false;
        if (!wanted) {
          lock.release().catch(() => {});
          return;
        }
        sentinel = lock;
        // Released by the browser (tab hidden, power saving): forget it, so
        // the next `apply(true)` asks again.
        lock.addEventListener("release", () => {
          if (sentinel === lock) sentinel = null;
        });
      },
      () => {
        asking = false;
      }
    );
  };

  return (awake) => {
    wanted = awake;
    if (awake) {
      ask();
      return;
    }
    const lock = sentinel;
    sentinel = null;
    lock?.release().catch(() => {});
  };
}
