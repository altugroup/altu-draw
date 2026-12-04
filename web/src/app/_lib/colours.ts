// SPDX-License-Identifier: AGPL-3.0-or-later

import { useSyncExternalStore } from "react";
import { DEFAULT_COLOUR_PREFS, normalizeColourPrefs, type ColourPrefs } from "./board/quickColours";

/**
 * The account's quick colours and "My colours" (spec §9.3), live for the
 * whole page. Kept by the store (store/preferences.ts: the
 * `user_preferences` row, the device's copy and the outbox); the toolbar
 * only knows this port. Signed out (a dev page) the colours live in memory.
 */

export type ColourBackend = {
  get(): ColourPrefs;
  /** Apply at once, keep on the device, send when online. */
  set(next: ColourPrefs): void;
  subscribe(listener: () => void): () => void;
};

function memoryBackend(): ColourBackend {
  let prefs = DEFAULT_COLOUR_PREFS;
  const listeners = new Set<() => void>();
  return {
    get: () => prefs,
    set: (next) => {
      prefs = normalizeColourPrefs(next);
      for (const listener of listeners) listener();
    },
    subscribe: (listener) => {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
  };
}

let fallback = memoryBackend();
let backend: ColourBackend = fallback;
const backendListeners = new Set<() => void>();

export function setColourBackend(next: ColourBackend | null) {
  if (!next) fallback = memoryBackend();
  backend = next ?? fallback;
  for (const listener of backendListeners) listener();
}

export const getColourPrefs = () => backend.get();

/** Change the colours (every rule is applied by the caller, quickColours.ts). */
export const setColourPrefs = (next: ColourPrefs) => backend.set(next);

/** Settings → "Reset colours to defaults": the six quick colours, no custom ones. */
export const resetColourPrefs = () => backend.set(DEFAULT_COLOUR_PREFS);

function subscribeColours(listener: () => void) {
  let stop = backend.subscribe(listener);
  const swap = () => {
    stop();
    stop = backend.subscribe(listener);
    listener();
  };
  backendListeners.add(swap);
  return () => {
    backendListeners.delete(swap);
    stop();
  };
}

export function useColourPrefs(): ColourPrefs {
  return useSyncExternalStore(subscribeColours, getColourPrefs, () => DEFAULT_COLOUR_PREFS);
}
