// SPDX-License-Identifier: AGPL-3.0-or-later

import { useSyncExternalStore } from "react";
import { translateContent } from "./board/content";
import type { BoardContent, BoardImage, Point, Stroke, TextBox } from "./board/types";
import { isBoardImage, isStroke, isTextBox } from "./board/validate";
import { createId } from "./createId";

/**
 * A saved piece of a board — ink, text and pictures — that can be dropped onto
 * any board of the account (spec §11). Stored with its top-left corner at the
 * origin, so placing it is a plain offset.
 */
export type Sticker = {
  createdAt: number;
  height: number;
  id: string;
  images: BoardImage[];
  /** Typed on the keyboard to place it. The lowest free number, from 1. */
  number: number;
  strokes: Stroke[];
  texts: TextBox[];
  width: number;
};

export type StickerContent = BoardContent;

type Bounds = { height: number; width: number; x: number; y: number };

/** Copy the content into a sticker, moved so its bounds start at 0,0. */
export function createSticker(
  content: StickerContent,
  bounds: Bounds,
  number = 0
): Sticker {
  const moved = translateContent(content, -bounds.x, -bounds.y);
  return {
    createdAt: Date.now(),
    height: bounds.height,
    id: createId(),
    images: moved.images,
    number,
    strokes: moved.strokes,
    texts: moved.texts,
    width: bounds.width,
  };
}

/** The sticker's content with fresh ids, centred on `center`. */
export function instantiateSticker(
  sticker: Sticker,
  center: Point
): StickerContent {
  return translateContent(
    sticker,
    center.x - sticker.width / 2,
    center.y - sticker.height / 2,
    true
  );
}

/** A sticker from JSON (the clipboard), or null if it is not one. */
export function readSticker(value: unknown): Sticker | null {
  if (typeof value !== "object" || value === null) return null;
  const raw = value as Partial<Sticker>;
  if (
    typeof raw.id !== "string" ||
    typeof raw.width !== "number" ||
    typeof raw.height !== "number" ||
    !Array.isArray(raw.strokes) ||
    !Array.isArray(raw.texts) ||
    !Array.isArray(raw.images)
  ) {
    return null;
  }
  return {
    createdAt: typeof raw.createdAt === "number" ? raw.createdAt : 0,
    height: raw.height,
    id: raw.id,
    images: raw.images.filter(isBoardImage),
    number: typeof raw.number === "number" ? raw.number : 0,
    strokes: raw.strokes.filter(isStroke),
    texts: raw.texts.filter(isTextBox),
    width: raw.width,
  };
}

export const lowestFreeNumber = (stickers: { number: number }[]) => {
  const taken = new Set(stickers.map((sticker) => sticker.number));
  let number = 1;
  while (taken.has(number)) number += 1;
  return number;
};

// ── The account's collection ──
// Kept by the store (store/stickers.ts: the `stickers` table, the device's
// copy and the outbox). The board only knows this port.

export type StickerBackend = {
  /** Save a sticker under the lowest free number, which is returned. */
  add(sticker: Sticker): Promise<number>;
  /** The stickers, in number order. A new array whenever they change. */
  list(): Sticker[];
  remove(id: string): Promise<void>;
  subscribe(listener: () => void): () => void;
};

const noStickers: Sticker[] = [];
const noBackend: StickerBackend = {
  add: () => Promise.reject(new Error("not signed in")),
  list: () => noStickers,
  remove: () => Promise.resolve(),
  subscribe: () => () => {},
};

let backend: StickerBackend = noBackend;
const backendListeners = new Set<() => void>();

export function setStickerBackend(next: StickerBackend | null) {
  backend = next ?? noBackend;
  for (const listener of backendListeners) listener();
}

export const addSticker = (sticker: Sticker) => backend.add(sticker);

export const removeSticker = (id: string) => backend.remove(id);

// ── The board clipboard ──
// Cmd+C puts a marker on the system clipboard and the content here. Paste
// only uses it while the marker is still what the system clipboard holds, so
// copying text elsewhere afterwards never pastes a stale selection.

const CLIPBOARD_MARKER = "altu-canvas-selection:";
const CLIPBOARD_STORAGE_KEY = "altu-canvas-clipboard";
let clipboard: Sticker | null = null;

/** Remember `content` and return the text to put on the system clipboard. */
export function copyToBoardClipboard(
  content: StickerContent,
  bounds: Bounds
): string {
  clipboard = createSticker(content, bounds);
  try {
    // Lets another tab paste it. Pictures can outgrow localStorage; then
    // only this tab can, from memory.
    window.localStorage.setItem(
      CLIPBOARD_STORAGE_KEY,
      JSON.stringify(clipboard)
    );
  } catch {
    try {
      window.localStorage.removeItem(CLIPBOARD_STORAGE_KEY);
    } catch {
      // Storage unavailable.
    }
  }
  return `${CLIPBOARD_MARKER}${clipboard.id}`;
}

/** Forget what was copied (sign-out: nothing of the account stays readable). */
export function clearBoardClipboard() {
  clipboard = null;
  try {
    window.localStorage.removeItem(CLIPBOARD_STORAGE_KEY);
  } catch {
    // Storage unavailable.
  }
}

/** The copied content for this clipboard text, or null if it isn't ours. */
export function readBoardClipboard(text: string): Sticker | null {
  if (!text.startsWith(CLIPBOARD_MARKER)) {
    return null;
  }
  const id = text.slice(CLIPBOARD_MARKER.length).trim();
  if (clipboard?.id === id) {
    return clipboard;
  }
  try {
    const stored = window.localStorage.getItem(CLIPBOARD_STORAGE_KEY);
    const parsed = stored ? readSticker(JSON.parse(stored)) : null;
    return parsed?.id === id ? parsed : null;
  } catch {
    return null;
  }
}

// ── The shared, live sticker list ──
// One copy for the whole page (the drawer and the number keys read it).

export function subscribeStickers(listener: () => void) {
  let stop = backend.subscribe(listener);
  // A different account's collection (sign-in, sign-out): follow it.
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

/** The stickers as last loaded, in number order. */
export const getStickers = () => backend.list();

/** The account's sticker collection, in number order. */
export function useStickers(): Sticker[] {
  return useSyncExternalStore(subscribeStickers, getStickers, () => noStickers);
}
