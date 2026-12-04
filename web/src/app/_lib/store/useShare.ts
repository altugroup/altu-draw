// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useSyncExternalStore } from "react";
import { getApp } from "./account";
import type { LiveBoard } from "./liveBoard";
import type { SharingStore } from "./sharing";
import { useAppState } from "./useStore";

/**
 * React's view of sharing: the account's sharing store (re-rendering when
 * it changes) and the open board's live state. Null without an account.
 */

const subscribeSharing = (listener: () => void) => getApp().subscribe(listener);

/** The sharing store; components re-render on every change of it. */
export function useSharing(): SharingStore | null {
  useAppState();
  useSyncExternalStore(
    subscribeSharing,
    () => getApp().account?.sharing.version ?? -1,
    () => -1
  );
  return getApp().account?.sharing ?? null;
}

/** Whether the service has sharing on (every sharing control is hidden otherwise). */
export function useSharingEnabled(): boolean {
  return useSharing()?.enabled ?? false;
}

/** The open board's live link, re-rendering when its channel, access or people change. */
export function useLiveBoard(): LiveBoard | null {
  useSharing();
  useSyncExternalStore(
    (listener) => getApp().account?.live.subscribe(listener) ?? (() => {}),
    () => {
      const live = getApp().account?.live;
      return `${live?.state ?? ""}/${live?.others ?? 0}/${live?.lost?.id ?? ""}/${live?.room?.key ?? ""}/${live?.room?.version ?? 0}/${live?.teaching?.version ?? 0}`;
    },
    () => ""
  );
  return getApp().account?.live ?? null;
}
