// SPDX-License-Identifier: AGPL-3.0-or-later

import { packContent, unpackContent } from "../codec/compress";
import { contentOfItems, itemsOfContent } from "../codec/records";
import { lowestFreeNumber, type Sticker, type StickerBackend } from "../stickers";
import type { LocalDb } from "./local";
import type { Outbox } from "./outbox";
import type { Remote, StickerRow } from "./remote";

/**
 * The account's stickers: rows of the `stickers` table (supabase/README.md),
 * kept on the device and changed through the outbox.
 *
 * A row is replaced as a whole. `body` is the sticker's content in the
 * binary board format; `file_hashes` lists its image files, so file cleanup
 * keeps them. Deleting is a soft delete.
 */

async function stickerOf(row: StickerRow): Promise<Sticker | null> {
  try {
    const { images, strokes, texts } = contentOfItems(await unpackContent(row.body));
    return {
      createdAt: Date.parse(row.created_at) || 0,
      height: row.height,
      id: row.id,
      images,
      number: row.number,
      strokes,
      texts,
      width: row.width,
    };
  } catch (error) {
    console.error("[stickers] a sticker could not be read", row.id, error);
    return null;
  }
}

export async function rowOfSticker(sticker: Sticker, deleted = false): Promise<StickerRow> {
  const at = new Date(sticker.createdAt || Date.now()).toISOString();
  return {
    body: await packContent(itemsOfContent(sticker)),
    created_at: at,
    deleted,
    file_hashes: [...new Set(sticker.images.map((image) => image.file.hash))],
    height: sticker.height,
    id: sticker.id,
    number: sticker.number,
    updated_at: new Date().toISOString(),
    width: sticker.width,
  };
}

export class StickerStore implements StickerBackend {
  private rows = new Map<string, StickerRow>();
  private stickers: Sticker[] = [];
  private readonly listeners = new Set<() => void>();
  /** Serialises changes so two quick saves can't take the same number. */
  private queue: Promise<unknown> = Promise.resolve();
  private refreshing: Promise<void> | null = null;

  constructor(
    private readonly db: LocalDb,
    private readonly remote: Remote,
    private readonly outbox: Outbox
  ) {}

  async load() {
    for (const { value } of await this.db.all<StickerRow>("stickers")) this.rows.set(value.id, value);
    await this.publish();
  }

  private async publish() {
    const live = [...this.rows.values()].filter((row) => !row.deleted);
    const stickers = (await Promise.all(live.map(stickerOf))).filter((sticker): sticker is Sticker => sticker !== null);
    this.stickers = stickers.sort((a, b) => a.number - b.number || a.createdAt - b.createdAt || (a.id < b.id ? -1 : 1));
    for (const listener of this.listeners) listener();
  }

  list = () => this.stickers;

  subscribe = (listener: () => void) => {
    this.listeners.add(listener);
    return () => {
      this.listeners.delete(listener);
    };
  };

  private change<T>(work: () => Promise<{ result: T; row: StickerRow } | null>): Promise<T | undefined> {
    const run = this.queue.then(async () => {
      const outcome = await work();
      if (!outcome) return undefined;
      this.rows.set(outcome.row.id, outcome.row);
      await this.db.write([
        { key: outcome.row.id, store: "stickers", value: outcome.row },
        ...this.outbox.queue([{ row: outcome.row, t: "sticker" }]),
      ]);
      await this.publish();
      void this.outbox.flush();
      return outcome.result;
    });
    this.queue = run.catch((error) => console.error("[stickers] save failed", error));
    return run;
  }

  /** Save a sticker under the lowest free number, which is returned. */
  async add(sticker: Sticker): Promise<number> {
    const number = await this.change(async () => {
      const free = lowestFreeNumber(this.stickers);
      return { result: free, row: await rowOfSticker({ ...sticker, createdAt: sticker.createdAt || Date.now(), number: free }) };
    });
    return number ?? 0;
  }

  async remove(id: string): Promise<void> {
    await this.change(async () => {
      const row = this.rows.get(id);
      if (!row || row.deleted) return null;
      return { result: undefined, row: { ...row, deleted: true, updated_at: new Date().toISOString() } };
    });
  }

  /** The rows of the stickers that are not deleted (for the account export). */
  liveRows(): StickerRow[] {
    return [...this.rows.values()].filter((row) => !row.deleted);
  }

  /** Add rows as they are (the legacy import); existing ids are left alone. */
  async importRows(rows: StickerRow[]) {
    for (const row of rows) {
      await this.change(async () => (this.rows.has(row.id) ? null : { result: undefined, row }));
    }
  }

  /** Reload the collection from the server, unsent changes on top. */
  refresh(): Promise<void> {
    this.refreshing ??= this.reload().finally(() => {
      this.refreshing = null;
    });
    return this.refreshing;
  }

  private async reload() {
    const server = await this.remote.listStickers();
    const next = new Map<string, StickerRow>(server.map((row) => [row.id, row]));
    for (const op of this.outbox.pendingOps()) {
      if (op.t === "sticker") next.set(op.row.id, op.row);
    }
    const stamp = (rows: Map<string, StickerRow>) =>
      [...rows.values()].map((row) => `${row.id}:${row.updated_at}:${row.deleted}:${row.number}`).sort().join("|");
    const same = stamp(next) === stamp(this.rows);
    const gone = [...this.rows.keys()].filter((id) => !next.has(id));
    this.rows = next;
    if (same) return;
    await this.db.write([
      ...[...next].map(([id, row]) => ({ key: id, store: "stickers" as const, value: row })),
      ...gone.map((id) => ({ key: id, store: "stickers" as const, value: undefined })),
    ]);
    await this.publish();
  }
}
