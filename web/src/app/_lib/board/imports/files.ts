// SPDX-License-Identifier: AGPL-3.0-or-later

/**
 * Import sources (spec §10.1): which files the board takes, and the
 * messages shown for problems. Pure.
 */

import type { FileRef } from "../types";

export type FileKind = "image" | "pdf" | "other";

export function fileKind(file: { name: string; type: string }): FileKind {
  if (file.type === "application/pdf" || /\.pdf$/i.test(file.name)) return "pdf";
  if (file.type.startsWith("image/")) return "image";
  return "other";
}

/** One rendered page or picture, ready to become an image box. */
export type ImportedPage = { file: FileRef; height: number; width: number };

/** A problem that stops one file (shown as the error card). */
export class ImportError extends Error {}

export const messages = {
  adding: (name: string) => `Adding ${name}…`,
  addingPage: (index: number, count: number) => `Adding page ${index} of ${count}…`,
  noPages: (name: string) => `${name} had no pages to add.`,
  notDecodable: (name: string) => `${name} is not an image this browser can open`,
  pageLimit: (limit: number, total: number) => `Only the first ${limit} of ${total} pages were added.`,
  reading: (name: string) => `Reading ${name}…`,
  rendering: (done: number, count: number) => `Rendering pages ${done}/${count}…`,
  unsupported: (name: string) => `${name} is not an image or a PDF. Export it to PDF to add it.`,
};

/** The image types that may be kept exactly as they are (the stored formats). */
export const PASSTHROUGH_TYPES = new Set(["image/jpeg", "image/png"]);
export const PASSTHROUGH_MAX_BYTES = 1.5 * 1024 * 1024;
/** No stored picture is larger than this on its longest edge (PLAN §4). */
export const PASSTHROUGH_MAX_EDGE = 1600;
export const REENCODE_MAX_EDGE = 1600;
export const PDF_PAGE_LIMIT = 80;
export const PDF_RENDER_EDGE = 1600;
export const PDF_MAX_UPSCALE = 4;
export const JPEG_QUALITY = 0.85;

/**
 * Whether an image file may be stored unchanged (spec §10.2): a small JPEG,
 * or a small PNG that really has transparent pixels. Everything else is
 * drawn at ≤ 1600 px and re-encoded.
 */
export const keepsOriginal = (type: string, bytes: number, width: number, height: number, transparent = true) =>
  PASSTHROUGH_TYPES.has(type) &&
  bytes <= PASSTHROUGH_MAX_BYTES &&
  Math.max(width, height) <= PASSTHROUGH_MAX_EDGE &&
  (type !== "image/png" || transparent);

/** The stored format of a picture: PNG only when it has transparency. */
export const storedFormat = (transparent: boolean): FileRef["format"] => (transparent ? "png" : "jpeg");

/** Size for drawing with the longest edge at most `maxEdge`, never enlarged. */
export function fitWithin(width: number, height: number, maxEdge: number) {
  const scale = Math.min(1, maxEdge / Math.max(width, height));
  return { height: Math.max(1, Math.round(height * scale)), width: Math.max(1, Math.round(width * scale)) };
}

/** PDF render scale: longest edge at 1600 px, enlarged at most 4×. */
export const pdfScale = (width: number, height: number) =>
  Math.min(PDF_MAX_UPSCALE, PDF_RENDER_EDGE / Math.max(width, height));
