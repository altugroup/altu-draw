// SPDX-License-Identifier: AGPL-3.0-or-later

"use client";

import { useCallback, useEffect, useRef, useSyncExternalStore } from "react";
import type { Board } from "../board/types";
import { getApp, type AppState } from "./account";
import type { ActiveBoardHandlers } from "./boards";
import type { LibraryItem, TrashItem } from "./library";

/**
 * React's view of the store: who is signed in, the library, how much is
 * waiting to be sent, and the open board's hookup. The store itself lives
 * for the whole page.
 */

const noItems: LibraryItem[] = [];
const serverState: AppState = {
  accountReady: false,
  billing: null,
  blocked: null,
  failed: 0,
  legacyRefused: 0,
  pending: 0,
  ready: false,
  sessionEnded: false,
  signInProblem: null,
  user: null,
};
const subscribeNothing = () => () => {};
const subscribeApp = (listener: () => void) => getApp().subscribe(listener);

export function useAppState(): AppState {
  return useSyncExternalStore(subscribeApp, () => getApp().getState(), () => serverState);
}

export function useLibraryItems(): LibraryItem[] {
  return useSyncExternalStore(
    subscribeApp,
    () => getApp().account?.library.getItems() ?? noItems,
    () => noItems
  );
}

const noTrash: TrashItem[] = [];

export function useTrash(): TrashItem[] {
  return useSyncExternalStore(
    subscribeApp,
    () => getApp().account?.library.getTrash() ?? noTrash,
    () => noTrash
  );
}

/** Whether this render is on the client, where the store exists. */
export function useIsClient(): boolean {
  return useSyncExternalStore(subscribeNothing, () => true, () => false);
}

/** While mounted, the library is kept fresh on the 30 s timer too. */
export function useWatchLibrary() {
  const { accountReady } = useAppState();
  useEffect(() => {
    const account = getApp().account;
    if (!account) return;
    account.libraryWatchers += 1;
    return () => {
      account.libraryWatchers -= 1;
    };
  }, [accountReady]);
}

/** A number that changes whenever a board's copy on the device changes. */
export function useBoardsVersion(): number {
  return useSyncExternalStore(
    (listener) => getApp().account?.boards.subscribe(listener) ?? (() => {}),
    () => getApp().account?.boards.version ?? 0,
    () => 0
  );
}

/**
 * Hook the open canvas up to the store (spec §17). With no `canvasId` every
 * call is a no-op.
 */
export function useBoardSync(canvasId: string | null, handlers: ActiveBoardHandlers) {
  const handlersRef = useRef(handlers);
  useEffect(() => {
    handlersRef.current = handlers;
  });

  // Deferred a tick so the board's own mount effects have put the loaded
  // board in place before other devices' changes land on it.
  useEffect(() => {
    if (!canvasId) return;
    let detach = () => {};
    const timer = setTimeout(() => {
      detach =
        getApp().account?.boards.attach(canvasId, {
          applyRemote: (apply) => handlersRef.current.applyRemote(apply),
          getBoard: () => handlersRef.current.getBoard(),
        }) ?? detach;
    }, 0);
    return () => {
      clearTimeout(timer);
      detach();
    };
  }, [canvasId]);

  /** Call with the board after every local change that lands in history. */
  const commitLocal = useCallback(
    (board: Board) => {
      if (canvasId) getApp().account?.boards.commitLocal(canvasId, board);
    },
    [canvasId]
  );

  /** Save the board soon, for changes that don't land in history. */
  const saveSoon = useCallback(() => {
    if (canvasId) getApp().account?.boards.saveSoon();
  }, [canvasId]);

  /** Whether another device has written the item since this one (undo skips it). */
  const isForeign = useCallback(
    (itemId: string) => (canvasId ? (getApp().account?.boards.isForeign(canvasId, itemId) ?? false) : false),
    [canvasId]
  );

  return { commitLocal, isForeign, saveSoon };
}
