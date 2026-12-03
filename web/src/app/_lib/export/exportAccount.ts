// SPDX-License-Identifier: AGPL-3.0-or-later

import { fileExt } from "../board/files";
import type { Board } from "../board/types";
import { inflateMessage } from "../codec/compress";
import type { Account } from "../store/account";
import type { NodeRow } from "../store/remote";
import { PathNames, safeName, ZipWriter, type ZipSink } from "./zip";

/**
 * The account export (Settings → Export): everything the account holds, as
 * one zip file, put together **in the browser** — nothing of it passes
 * through the web server. It reads the device's copy and Supabase directly,
 * the same way the app does, and works on every plan.
 *
 * ```
 * README.txt                       what is in here and how to read it
 * library.json                     folders and canvases, and where each canvas's files are
 * boards/<folders>/<name>.acb      a canvas in the board format (spec/board-format.md): a snapshot message, uncompressed
 * boards/<folders>/<name>.json     the same canvas as JSON (strokes, texts, images)
 * recently-deleted/<name>.acb|json canvases in the Trash (still restorable)
 * stickers.json                    the stickers, as JSON
 * stickers/sticker-<n>.acb         each sticker in the board format (a content message)
 * files/<sha256>.<jpg|png>         every picture, named by the hash the canvases refer to
 * ```
 */

export const EXPORT_FORMAT = "altu-draw-export";
export const EXPORT_VERSION = 1;

export type ExportProgress = { done: number; total: number };

export type ExportManifest = {
  exported_at: string;
  format: typeof EXPORT_FORMAT;
  nodes: {
    /** Path of the canvas's `.acb` in the archive (its JSON is beside it); null for folders. */
    acb: string | null;
    created_at: string;
    deleted: boolean;
    deleted_at: string | null;
    id: string;
    json: string | null;
    kind: "folder" | "canvas";
    name: string;
    parent_id: string | null;
    sort_order: number;
    updated_at: string;
  }[];
  version: typeof EXPORT_VERSION;
};

export type BoardJson = { board: Board; format: "altu-draw-board"; id: string; name: string; version: 1 };

const README = `Altu Draw export
================

This archive holds everything in your Altu Draw account.

library.json
  Your folders and boards (id, name, parent folder, order, dates) and,
  for each board, the paths of its two files in this archive.

boards/  and  recently-deleted/
  Every board twice:
  - <name>.acb  the board in Altu Draw's open format: one "snapshot"
                message, not compressed. The format is documented in
                spec/board-format.md of the Altu Draw source code.
  - <name>.json the same board as plain JSON: its strokes, text boxes and
                images, in drawing order. Coordinates are board units.
  recently-deleted/ holds the boards that were in the Trash.

stickers.json  and  stickers/
  Your stickers as JSON, and each one in the board format (a "content"
  message, not compressed).

files/
  Every picture and PDF page on your boards and stickers, as JPEG or PNG.
  A file is named by the SHA-256 of its bytes; boards refer to pictures by
  that hash ("file": { "hash": ... }).

Altu Draw is open source (AGPL-3.0-or-later).
`;

const liveParent = (row: NodeRow, byId: Map<string, NodeRow>): NodeRow | null => {
  const parent = row.parent_id ? byId.get(row.parent_id) : undefined;
  return parent && parent.kind === "folder" && !parent.deleted ? parent : null;
};

/** The folder path of a live canvas inside `boards/`, e.g. "Maths/Week 1/". */
function folderPath(row: NodeRow, byId: Map<string, NodeRow>): string {
  const names: string[] = [];
  const seen = new Set<string>([row.id]);
  for (let at = liveParent(row, byId); at && !seen.has(at.id); at = liveParent(at, byId)) {
    seen.add(at.id);
    names.unshift(safeName(at.name, "Folder"));
  }
  return names.map((name) => `${name}/`).join("");
}

/**
 * Write the whole account to `sink` as a zip. Canvases are read one at a
 * time, and each picture once, so memory use stays at about one file.
 */
export async function exportAccount(
  account: Account,
  sink: ZipSink,
  onProgress: (progress: ExportProgress) => void = () => {},
  now = new Date()
): Promise<ExportManifest> {
  // The newest library and stickers, when the server can be reached.
  await Promise.all([account.library.refresh().catch(() => {}), account.stickers.refresh().catch(() => {})]);
  const rows = account.library.allRows();
  const byId = new Map(rows.map((row) => [row.id, row]));
  const inTrash = (row: NodeRow) => {
    const seen = new Set<string>();
    for (let at: NodeRow | undefined = row; at && !seen.has(at.id); at = at.parent_id ? byId.get(at.parent_id) : undefined) {
      if (at.deleted) return true;
      seen.add(at.id);
    }
    return false;
  };
  const canvases = rows.filter((row) => row.kind === "canvas").sort((a, b) => (a.id < b.id ? -1 : 1));
  const stickerRows = account.stickers.liveRows().sort((a, b) => a.number - b.number || (a.id < b.id ? -1 : 1));
  const stickers = account.stickers.list();

  const zip = new ZipWriter(sink, now);
  const names = new PathNames();
  const files = new Map<string, string>();
  const paths = new Map<string, { acb: string; json: string }>();
  let done = 0;
  // Pictures are only known once the canvases are read; the total grows.
  let total = canvases.length + stickerRows.length + 2;
  const step = () => {
    done += 1;
    onProgress({ done, total: Math.max(total, done) });
  };

  await zip.add("README.txt", README);
  step();

  for (const row of canvases) {
    const { board, bytes } = await account.boards.exportState(row.id);
    const dir = inTrash(row) ? "recently-deleted/" : `boards/${folderPath(row, byId)}`;
    const stem = names.take(dir, safeName(row.name, "Board"), [".acb", ".json"]);
    const json: BoardJson = { board, format: "altu-draw-board", id: row.id, name: row.name, version: 1 };
    await zip.add(`${stem}.acb`, bytes, true);
    await zip.add(`${stem}.json`, JSON.stringify(json));
    paths.set(row.id, { acb: `${stem}.acb`, json: `${stem}.json` });
    for (const image of board.images) {
      if (!files.has(image.file.hash)) {
        files.set(image.file.hash, fileExt(image.file.format));
        total += 1;
      }
    }
    step();
  }

  for (const row of stickerRows) {
    await zip.add(`stickers/sticker-${row.number}-${row.id.slice(0, 8)}.acb`, await inflateMessage(row.body), true);
    step();
  }
  for (const sticker of stickers) {
    for (const image of sticker.images) {
      if (!files.has(image.file.hash)) {
        files.set(image.file.hash, fileExt(image.file.format));
        total += 1;
      }
    }
  }
  await zip.add("stickers.json", JSON.stringify({ format: "altu-draw-stickers", stickers, version: 1 }));

  const missing: string[] = [];
  for (const [hash, ext] of [...files].sort()) {
    const bytes = await account.files.bytes(hash, ext);
    if (bytes) await zip.add(`files/${hash}.${ext}`, bytes, false);
    else missing.push(`${hash}.${ext}`);
    step();
  }
  if (missing.length > 0) {
    await zip.add("files/MISSING.txt", `These pictures could not be read from the server:\n${missing.join("\n")}\n`);
  }

  const manifest: ExportManifest = {
    exported_at: now.toISOString(),
    format: EXPORT_FORMAT,
    nodes: rows
      .slice()
      .sort((a, b) => (a.id < b.id ? -1 : 1))
      .map((row) => ({
        acb: paths.get(row.id)?.acb ?? null,
        created_at: row.created_at,
        deleted: inTrash(row),
        deleted_at: row.deleted_at ?? null,
        id: row.id,
        json: paths.get(row.id)?.json ?? null,
        kind: row.kind,
        name: row.name,
        parent_id: row.parent_id,
        sort_order: row.sort_order,
        updated_at: row.updated_at,
      })),
    version: EXPORT_VERSION,
  };
  await zip.add("library.json", JSON.stringify(manifest, null, 2));
  step();
  await zip.finish();
  return manifest;
}

/** Collects the archive in memory-backed parts and offers it as a download. */
export class BlobSink implements ZipSink {
  private readonly parts: Blob[] = [];

  write(chunk: Uint8Array) {
    // A Blob per chunk: the browser may keep it on disk rather than in memory.
    const copy = new Uint8Array(chunk);
    this.parts.push(new Blob([copy.buffer]));
  }

  blob(): Blob {
    return new Blob(this.parts, { type: "application/zip" });
  }
}

export const exportFileName = (now = new Date()) => `altu-draw-export-${now.toISOString().slice(0, 10)}.zip`;

/** Run the export and hand the zip to the browser as a download. */
export async function downloadExport(account: Account, onProgress: (progress: ExportProgress) => void): Promise<void> {
  const sink = new BlobSink();
  await exportAccount(account, sink, onProgress);
  const url = URL.createObjectURL(sink.blob());
  const link = document.createElement("a");
  link.href = url;
  link.download = exportFileName();
  document.body.append(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 60_000);
}
