// SPDX-License-Identifier: AGPL-3.0-or-later

import { IMPORT_LAYOUT_STORAGE_KEY, parsePageLayout, type PageLayout } from "./importLayout";

/**
 * The page layout for imports (spec §10.3, §20), per device and browser.
 *
 * Nothing is stored until the person chooses: the first import with more
 * than one page asks ("How should pages be laid out?") and the answer is
 * kept; later imports use it silently, and Settings changes it.
 *
 * Storage errors (Safari private mode) keep the choice in memory for the
 * session. Every open tab follows `storage` events for the entry.
 *
 * The snapshot starts empty and only reads storage in `hydrate()`, so the
 * server render and the first client render agree.
 */

export type ImportLayoutState = {
  /** The import is waiting for the person to choose. */
  asking: boolean;
  /** The stored choice, or null before the first one. */
  layout: PageLayout | null;
};

const EMPTY: ImportLayoutState = { asking: false, layout: null };

let state: ImportLayoutState = EMPTY;
let hydrated = false;
/** In memory when storage refuses it. */
let fallback: PageLayout | null = null;
/** The imports waiting for the answer. */
let waiting: ((layout: PageLayout) => void)[] = [];
const listeners = new Set<() => void>();

function read(): PageLayout | null {
  try {
    return parsePageLayout(window.localStorage.getItem(IMPORT_LAYOUT_STORAGE_KEY)) ?? fallback;
  } catch {
    return fallback;
  }
}

function update(next: Partial<ImportLayoutState>) {
  const merged = { ...state, ...next };
  if (merged.asking === state.asking && merged.layout === state.layout) return;
  state = merged;
  for (const listener of listeners) listener();
}

function onStorage(event: StorageEvent) {
  if (event.key !== null && event.key !== IMPORT_LAYOUT_STORAGE_KEY) return;
  update({ layout: read() });
}

export const importLayoutStore = {
  getSnapshot: () => state,
  getServerSnapshot: () => EMPTY,

  /** Read the stored choice and follow other tabs. Safe to call repeatedly. */
  hydrate() {
    if (hydrated || typeof window === "undefined") return;
    hydrated = true;
    window.addEventListener("storage", onStorage);
    update({ layout: read() });
  },

  subscribe(listener: () => void) {
    listeners.add(listener);
    return () => listeners.delete(listener);
  },

  /** Keep the person's choice (the prompt or Settings); a waiting import goes on with it. */
  set(layout: PageLayout) {
    fallback = layout;
    try {
      window.localStorage.setItem(IMPORT_LAYOUT_STORAGE_KEY, layout);
    } catch {
      // Kept in memory for this session.
    }
    const resolve = waiting;
    waiting = [];
    update({ asking: false, layout });
    for (const done of resolve) done(layout);
  },

  /**
   * The layout for an import: the stored choice, or, before the first one,
   * the person's answer to the prompt.
   */
  layoutForImport(): Promise<PageLayout> {
    const stored = typeof window === "undefined" ? fallback : read();
    if (stored) {
      update({ layout: stored });
      return Promise.resolve(stored);
    }
    return new Promise((resolve) => {
      waiting.push(resolve);
      update({ asking: true });
    });
  },

  /**
   * The board closed while asking: the waiting import goes on with the
   * horizontal grid, and nothing is stored (the next import asks again).
   */
  cancelAsk() {
    if (waiting.length === 0) return;
    const resolve = waiting;
    waiting = [];
    update({ asking: false });
    for (const done of resolve) done("horizontal");
  },
};
