// SPDX-License-Identifier: AGPL-3.0-or-later

import type { FileRef } from "./types";

/**
 * Where the board's pictures live (docs/PLAN.md §4): a board item names a
 * file by its content hash, and the bytes are kept elsewhere. The engine
 * only knows this port; the app plugs in the account's file store (device
 * cache + Supabase Storage), the golden-render page plugs in fixtures/files.
 */
export type FileStore = {
  /**
   * Keep a processed picture (already ≤ 1600 px, JPEG or PNG) and return
   * its reference. The single place every upload starts from.
   */
  put(bytes: Blob, format: FileRef["format"], width: number, height: number): Promise<FileRef>;
  /** A URL an <img> can load the file from, or null if it is unavailable. */
  url(file: FileRef): Promise<string | null>;
};

const none: FileStore = {
  put: () => Promise.reject(new Error("no file store")),
  url: () => Promise.resolve(null),
};

let current: FileStore = none;

export function setFileStore(store: FileStore | null) {
  current = store ?? none;
}

export const fileStore = (): FileStore => current;

/** The file's extension in storage. */
export const fileExt = (format: FileRef["format"]) => (format === "png" ? "png" : "jpg");
