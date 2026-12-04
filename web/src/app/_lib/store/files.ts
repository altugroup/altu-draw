// SPDX-License-Identifier: AGPL-3.0-or-later

import { fileExt, type FileStore } from "../board/files";
import type { FileRef } from "../board/types";
import { sha256Hex } from "./bytes";
import type { LocalDb } from "./local";
import type { Remote } from "./remote";

/**
 * The account's image files (docs/PLAN.md §4, §5 "Image files").
 *
 * A file is named by the SHA-256 of its bytes and never changes, so the
 * device keeps every file it has seen, forever, in the local database
 * (`files`: hash → bytes) and downloads each one at most once. On the server
 * it is `files/{user id}/{hash}.jpg|png` in Storage.
 */

export type CachedFile = {
  bytes: Uint8Array;
  ext: string;
  /** Known to be in Storage in the account's own folder (uploaded from here, or downloaded). */
  uploaded: boolean;
  /**
   * Storage paths it is known to be at, for folders other than the
   * account's own (a board shared with this account keeps its pictures in
   * its owner's folder, spec/collaboration.md §2.12).
   */
  uploadedTo?: string[];
};

/** supabase/migrations: unused_board_files skips files newer than this. */
export const FILE_GRACE_MS = 60 * 60 * 1000;

const mimeOf = (ext: string) => (ext === "png" ? "image/png" : "image/jpeg");

export class AccountFiles implements FileStore {
  private readonly urls = new Map<string, string>();
  private readonly loading = new Map<string, Promise<string | null>>();

  constructor(
    private readonly userId: string,
    private readonly db: LocalDb,
    private readonly remote: Remote
  ) {}

  /** The owner of a board, whose Storage folder holds its pictures (the account's own unless shared). */
  boardOwner: (boardId: string) => string = () => this.userId;
  /** Other owners' folders to look in for a picture this device does not have (open shared boards). */
  otherFolders: () => string[] = () => [];

  pathOf(hash: string, ext: string, owner: string = this.userId) {
    return `${owner}/${hash}.${ext}`;
  }

  /** Whether the file is known to be at `path`. */
  private isAt(cached: CachedFile, path: string) {
    return path.startsWith(`${this.userId}/`) ? cached.uploaded : (cached.uploadedTo ?? []).includes(path);
  }

  /** The file from the server: the account's folder first, then the other owners'. */
  private async download(hash: string, ext: string): Promise<{ blob: Blob; path: string } | null> {
    const folders = [this.userId, ...this.otherFolders().filter((folder) => folder !== this.userId)];
    for (const folder of folders) {
      const path = this.pathOf(hash, ext, folder);
      const blob = await this.remote.downloadFile(path).catch(() => null);
      if (blob) return { blob, path };
    }
    return null;
  }

  private cachedFrom(bytes: Uint8Array, ext: string, path: string): CachedFile {
    const own = path.startsWith(`${this.userId}/`);
    return { bytes, ext, uploaded: own, ...(own ? {} : { uploadedTo: [path] }) };
  }

  /**
   * Keep a processed picture on the device and name it by its hash. It is
   * uploaded when a board that shows it is saved (`ensureRemote`, through
   * the outbox), so this works offline. Every upload starts here.
   */
  async put(bytes: Blob, format: FileRef["format"], width: number, height: number): Promise<FileRef> {
    const data = new Uint8Array(await bytes.arrayBuffer());
    const hash = await sha256Hex(data);
    const existing = await this.db.get<CachedFile>("files", hash);
    if (!existing) {
      const cached: CachedFile = { bytes: data, ext: fileExt(format), uploaded: false };
      await this.db.write([{ key: hash, store: "files", value: cached }]);
    }
    return { format, hash, height, width };
  }

  /** An object URL for the file: from the device, else from the server. */
  url(file: FileRef): Promise<string | null> {
    const known = this.urls.get(file.hash);
    if (known) return Promise.resolve(known);
    let loading = this.loading.get(file.hash);
    if (!loading) {
      loading = this.load(file).finally(() => this.loading.delete(file.hash));
      this.loading.set(file.hash, loading);
    }
    return loading;
  }

  private async load(file: FileRef): Promise<string | null> {
    const ext = fileExt(file.format);
    let cached = await this.db.get<CachedFile>("files", file.hash);
    if (!cached) {
      const found = await this.download(file.hash, ext);
      if (!found) return null;
      cached = this.cachedFrom(new Uint8Array(await found.blob.arrayBuffer()), ext, found.path);
      await this.db.write([{ key: file.hash, store: "files", value: cached }]).catch(() => {});
    }
    const copy = new Uint8Array(cached.bytes);
    const url = URL.createObjectURL(new Blob([copy.buffer], { type: mimeOf(ext) }));
    this.urls.set(file.hash, url);
    return url;
  }

  /** The file's bytes (for the account export): from the device, else from the server. */
  async bytes(hash: string, ext: string): Promise<Uint8Array | null> {
    const cached = await this.db.get<CachedFile>("files", hash);
    if (cached) return cached.bytes;
    const found = await this.download(hash, ext);
    return found ? new Uint8Array(await found.blob.arrayBuffer()) : null;
  }

  /**
   * Keep a copy of the file on the device, fetched from `owner`'s folder if
   * it is not here yet ("Duplicate to my boards" copies pictures between
   * folders, §2.12). Returns whether the device has it now.
   */
  async fetchFrom(owner: string, hash: string, ext: string): Promise<boolean> {
    if (await this.db.get<CachedFile>("files", hash)) return true;
    const path = this.pathOf(hash, ext, owner);
    const blob = await this.remote.downloadFile(path).catch(() => null);
    if (!blob) return false;
    await this.db.write([{ key: hash, store: "files", value: this.cachedFrom(new Uint8Array(await blob.arrayBuffer()), ext, path) }]);
    return true;
  }

  /**
   * Outbox step for an image that was put on a board: the file is in
   * Storage and the board has its `board_files` row. Also repairs "undo
   * after cleanup": a file this device still has but the server deleted
   * (the board was compacted while the image was gone) is uploaded again.
   */
  async ensureRemote(boardId: string, hash: string, ext: string) {
    // In the board owner's folder, whoever put the picture there (§2.12).
    const owner = this.boardOwner(boardId);
    const path = this.pathOf(hash, ext, owner);
    let cached = await this.db.get<CachedFile>("files", hash);
    if (!cached && owner !== this.userId) {
      // Not on this device (placed from a sticker or paste of another
      // device): from the account's own folder first.
      const found = await this.download(hash, ext);
      if (found) {
        cached = this.cachedFrom(new Uint8Array(await found.blob.arrayBuffer()), ext, found.path);
        await this.db.write([{ key: hash, store: "files", value: cached }]).catch(() => {});
      }
    }
    if (cached) {
      const there = this.isAt(cached, path) && (await this.remote.fileExists(path));
      if (!there) {
        const copy = new Uint8Array(cached.bytes);
        await this.remote.uploadFile(path, new Blob([copy.buffer], { type: mimeOf(ext) }), mimeOf(ext));
        const marked: CachedFile =
          owner === this.userId
            ? { ...cached, uploaded: true }
            : { ...cached, uploadedTo: [...new Set([...(cached.uploadedTo ?? []), path])] };
        await this.db.write([{ key: hash, store: "files", value: marked }]).catch(() => {});
      }
    }
    await this.remote.recordBoardFile(boardId, hash, ext, cached?.bytes.length ?? 0, owner);
  }

  /**
   * After a compaction: delete from Storage the board's files that nothing
   * shows any more (`keep` = the hashes the board still shows), then drop
   * the board's rows for what it no longer shows.
   */
  async cleanupBoard(boardId: string, keep: string[]) {
    const unused = await this.remote.unusedBoardFiles(boardId, keep);
    await this.remote.removeFiles(unused.map((file) => file.path));
    // The server never lists a file recorded in the last hour (the patch
    // that shows it may still be on its way); leave those rows alone too.
    await this.remote.forgetBoardFiles(boardId, keep, new Date(Date.now() - FILE_GRACE_MS).toISOString());
  }

  dispose() {
    for (const url of this.urls.values()) URL.revokeObjectURL(url);
    this.urls.clear();
  }
}
