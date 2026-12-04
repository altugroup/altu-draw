// SPDX-License-Identifier: AGPL-3.0-or-later

import type { Point } from "../board/types";

/**
 * What the open board's page holds beside the engine (spec/collaboration.md
 * §7.3, §7.6.5): the page tool (Laser or Comment) that takes presses before
 * the engine's tool, the per-device comment switches, the draft pin and the
 * open thread. One board is open at a time, so one store.
 */

export type PageTool = "laser" | "comment";

const SHOW_KEY = "altu.showComments";
const RESOLVED_KEY = "altu.showResolvedComments";

type State = {
  draft: Point | null;
  openThread: string | null;
  showComments: boolean;
  showResolved: boolean;
  tool: PageTool | null;
};

function read(key: string, fallback: boolean): boolean {
  try {
    const value = window.localStorage.getItem(key);
    return value === null ? fallback : value === "1";
  } catch {
    return fallback;
  }
}

function write(key: string, value: boolean) {
  try {
    window.localStorage.setItem(key, value ? "1" : "0");
  } catch {
    // Private mode: the switch lasts for this page.
  }
}

class BoardExtras {
  private state: State = { draft: null, openThread: null, showComments: true, showResolved: false, tool: null };
  private hydrated = false;
  private readonly listeners = new Set<() => void>();

  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  get = (): State => this.state;

  private set(change: Partial<State>) {
    this.state = { ...this.state, ...change };
    for (const listener of this.listeners) listener();
  }

  /** Read the per-device switches (after mounting). */
  hydrate() {
    if (this.hydrated || typeof window === "undefined") return;
    this.hydrated = true;
    this.set({ showComments: read(SHOW_KEY, true), showResolved: read(RESOLVED_KEY, false) });
  }

  setTool(tool: PageTool | null) {
    if (this.state.tool === tool) return;
    this.set({ draft: null, tool });
  }

  setShowComments(on: boolean) {
    write(SHOW_KEY, on);
    this.set(on ? { showComments: true } : { draft: null, openThread: null, showComments: false });
  }

  setShowResolved(on: boolean) {
    write(RESOLVED_KEY, on);
    this.set({ showResolved: on });
  }

  /** A draft pin at a board point; the composer opens there. Adding turns pins on (§7.6.5). */
  draftAt(at: Point | null) {
    if (at && !this.state.showComments) this.setShowComments(true);
    this.set({ draft: at, openThread: null });
  }

  openThread(id: string | null) {
    this.set({ draft: null, openThread: id });
  }

  /** The board closed. */
  reset() {
    this.set({ draft: null, openThread: null, tool: null });
  }
}

export const boardExtras = new BoardExtras();
