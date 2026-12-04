// SPDX-License-Identifier: AGPL-3.0-or-later

import { DEFAULT_BACKGROUND, parseBackground, sameBackground, type BoardBackground } from "./background";

/**
 * The last background chosen on this device (spec §13, §20): a new board
 * starts with it. Per device and browser, `canvas.lastBackground` (JSON);
 * kept on sign-out like Pencil-only. Storage errors keep it in memory for
 * the session.
 */

export const LAST_BACKGROUND_KEY = "canvas.lastBackground";

let fallback: BoardBackground | null = null;

/** The stored choice, or null before the first one (or when it cannot be read). */
export function readLastBackground(): BoardBackground | null {
  if (typeof window === "undefined") return fallback;
  try {
    const raw = window.localStorage.getItem(LAST_BACKGROUND_KEY);
    if (raw === null) return fallback;
    return parseBackground(JSON.parse(raw)) ?? fallback;
  } catch {
    return fallback;
  }
}

/** Keep the background the person just chose on a board. */
export function rememberBackground(background: BoardBackground) {
  fallback = { ...background };
  try {
    window.localStorage.setItem(LAST_BACKGROUND_KEY, JSON.stringify(background));
  } catch {
    // Kept in memory for this session.
  }
}

/** What a new board starts with: the last choice unless it is the default (then nothing is stored). */
export function backgroundForNewBoard(): BoardBackground | null {
  const last = readLastBackground();
  return last && !sameBackground(last, DEFAULT_BACKGROUND) ? last : null;
}
