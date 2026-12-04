// SPDX-License-Identifier: AGPL-3.0-or-later

import { decodePatch, encodePatch } from "../codec/message";
import { mergeAll } from "../codec/records";
import { createId } from "../createId";
import type { LocalDb, Write } from "./local";
import { RemoteError, type NodePatch, type NodeRow, type PreferencesRow, type StickerRow } from "./remote";

/**
 * The outbox (docs/PLAN.md §5 "Offline"): every change that has to reach the
 * server, kept in the device's database until it has, and sent in the order
 * it was made.
 *
 * - An entry is written in the same local transaction as the change it
 *   carries, so a change is never on the device without being queued.
 * - Sending is one entry at a time. Every operation is safe to repeat (a
 *   patch by its `patch_id`, inserts that ignore an existing row, uploads
 *   that treat "already exists" as done), so an entry is only removed once
 *   the server has answered.
 * - A network or sign-in problem stops the queue; it is tried again later
 *   (`flush`). An entry the server refuses for good is set aside with the
 *   reason and the queue moves on.
 * - Patches of the same board that have not been tried yet are folded into
 *   one, so a long offline session sends a few requests, not thousands.
 */

export type OutboxOp =
  | { /** From the import of pre-account data (store/legacy.ts). */ legacy?: true; row: NodeRow; t: "node-insert" }
  | { id: string; patch: NodePatch; t: "node-update" }
  /** Delete a node from the Trash for good: its unused files, then its row. */
  | { id: string; kind: "folder" | "canvas"; t: "node-purge" }
  /** A save: `body` is a patch in canonical (uncompressed) form. */
  | { boardId: string; body: Uint8Array; patchId: string; t: "patch" }
  /** Make sure the file is in Storage and recorded for the board. */
  | { boardId: string; ext: string; hash: string; t: "file" }
  /** The legacy import starts or has been sent (the server's import window). */
  | { end: boolean; t: "legacy" }
  | { row: StickerRow; t: "sticker" }
  /** The account's preferences, whole (store/preferences.ts). */
  | { row: PreferencesRow; t: "preferences" };

export type OutboxEntry = {
  /** The server's error code for a refused entry (e.g. PT402, P0002). */
  code?: string;
  /** Set when the server refused the entry; it is kept but not sent again. */
  failed?: string;
  op: OutboxOp;
  tries: number;
};

export type OutboxState = { failed: number; pending: number };

const RETRY_MS = [2000, 5000, 15000, 30000];

/** Unique to this tab, so two tabs never write the same outbox key. */
const TAB = Math.random().toString(36).slice(2, 8);

export class Outbox {
  private entries: { entry: OutboxEntry; key: string }[] = [];
  /** Keys read from the database at start (not made by this tab). */
  private loaded = new Set<string>();
  private lastTime = 0;
  private counter = 0;
  private flushing: Promise<void> | null = null;
  private inFlight: string | null = null;
  private retryTimer: ReturnType<typeof setTimeout> | null = null;
  private retryStep = 0;
  private stopped = false;
  /** Why the last flush stopped early, if it did. */
  blocked: "offline" | "auth" | null = null;

  constructor(
    private readonly db: LocalDb,
    /** Carry out one entry against the server. */
    private readonly send: (op: OutboxOp) => Promise<void>,
    private readonly onChange: () => void = () => {},
    /** Told when the server refuses an entry for good. */
    private readonly onRejected: (op: OutboxOp, code: string | undefined) => void = () => {}
  ) {}

  async load() {
    const stored = await this.db.all<OutboxEntry>("outbox");
    this.entries = stored.map(({ key, value }) => ({ entry: { ...value, tries: 0 }, key }));
    this.loaded = new Set(stored.map(({ key }) => key));
    this.onChange();
  }

  get state(): OutboxState {
    let failed = 0;
    for (const { entry } of this.entries) if (entry.failed) failed += 1;
    return { failed, pending: this.entries.length - failed };
  }

  /** The ops waiting to be sent, oldest first. */
  pendingOps(): OutboxOp[] {
    return this.entries.filter(({ entry }) => !entry.failed).map(({ entry }) => entry.op);
  }

  /**
   * Queue ops. Returns the local writes that store them; the caller commits
   * them together with its own (`db.write([...own, ...queued])`).
   */
  queue(ops: OutboxOp[]): Write[] {
    const writes: Write[] = [];
    for (const op of ops) {
      const last = this.entries[this.entries.length - 1];
      if (
        op.t === "patch" &&
        last &&
        last.entry.op.t === "patch" &&
        last.entry.op.boardId === op.boardId &&
        last.entry.tries === 0 &&
        !last.entry.failed &&
        last.key !== this.inFlight
      ) {
        const merged = mergeAll(null, [decodePatch(last.entry.op.body), decodePatch(op.body)]);
        last.entry = {
          op: { boardId: op.boardId, body: encodePatch(merged), patchId: createId(), t: "patch" },
          tries: 0,
        };
        writes.push({ key: last.key, store: "outbox", value: last.entry });
        continue;
      }
      const item = { entry: { op, tries: 0 } as OutboxEntry, key: this.nextKey() };
      this.entries.push(item);
      writes.push({ key: item.key, store: "outbox", value: item.entry });
    }
    this.onChange();
    return writes;
  }

  /** Keys sort by the time they were made, across tabs. */
  private nextKey(): string {
    this.lastTime = Math.max(Date.now(), this.lastTime);
    this.counter += 1;
    return `${String(this.lastTime).padStart(14, "0")}-${String(this.counter).padStart(8, "0")}-${TAB}`;
  }

  /** Send what is queued. Resolves when the queue is empty or blocked. */
  flush(): Promise<void> {
    if (this.stopped) return Promise.resolve();
    this.flushing ??= this.run().finally(() => {
      this.flushing = null;
    });
    return this.flushing;
  }

  private async run() {
    if (this.retryTimer) clearTimeout(this.retryTimer);
    this.retryTimer = null;
    for (;;) {
      const item = this.entries.find(({ entry }) => !entry.failed);
      if (!item || this.stopped) {
        this.blocked = null;
        this.retryStep = 0;
        this.onChange();
        return;
      }
      // Another tab of this account may have sent it already.
      if (item.entry.tries === 0 && this.loaded.has(item.key)) {
        this.loaded.delete(item.key);
        const still = await this.db.get<OutboxEntry>("outbox", item.key).catch(() => item.entry);
        if (!still) {
          this.entries = this.entries.filter((other) => other !== item);
          continue;
        }
      }
      this.inFlight = item.key;
      item.entry.tries += 1;
      try {
        await this.send(item.entry.op);
      } catch (error) {
        this.inFlight = null;
        const failure = error instanceof RemoteError ? error.failure : "rejected";
        if (failure === "rejected") {
          console.error("[outbox] the server refused a change; it is set aside", item.entry.op.t, error);
          item.entry.failed = (error as Error).message || "refused";
          item.entry.code = error instanceof RemoteError ? error.code : undefined;
          await this.db.write([{ key: item.key, store: "outbox", value: item.entry }]).catch(() => {});
          this.onChange();
          this.onRejected(item.entry.op, item.entry.code);
          continue;
        }
        this.blocked = failure;
        await this.db.write([{ key: item.key, store: "outbox", value: item.entry }]).catch(() => {});
        this.onChange();
        if (!this.stopped) {
          const wait = RETRY_MS[Math.min(this.retryStep, RETRY_MS.length - 1)];
          this.retryStep += 1;
          this.retryTimer = setTimeout(() => void this.flush(), wait);
        }
        return;
      }
      this.inFlight = null;
      this.entries = this.entries.filter((other) => other !== item);
      await this.db.write([{ key: item.key, store: "outbox", value: undefined }]).catch(() => {});
      this.onChange();
    }
  }

  /** The entries the server refused, oldest first. */
  failedEntries(): OutboxEntry[] {
    return this.entries.filter(({ entry }) => entry.failed).map(({ entry }) => entry);
  }

  /**
   * Give refused entries another go, in their original order (the queue is
   * kept sorted by key). Used when the reason has gone away: a plan limit
   * (PT402) after subscribing, and what was refused behind it (a patch for a
   * canvas the server had not been allowed to create: P0002).
   */
  async retryFailed(match: (entry: OutboxEntry) => boolean): Promise<void> {
    const writes: Write[] = [];
    for (const item of this.entries) {
      if (!item.entry.failed || !match(item.entry)) continue;
      item.entry = { op: item.entry.op, tries: 0 };
      writes.push({ key: item.key, store: "outbox", value: item.entry });
    }
    if (writes.length === 0) return;
    await this.db.write(writes).catch(() => {});
    this.onChange();
    await this.flush();
  }

  /** Drop entries for good (what they carried was undone on the device). */
  async discard(match: (entry: OutboxEntry) => boolean): Promise<void> {
    const gone = this.entries.filter(({ entry }) => match(entry));
    if (gone.length === 0) return;
    this.entries = this.entries.filter((item) => !gone.includes(item));
    await this.db.write(gone.map(({ key }) => ({ key, store: "outbox" as const, value: undefined }))).catch(() => {});
    this.onChange();
  }

  stop() {
    this.stopped = true;
    if (this.retryTimer) clearTimeout(this.retryTimer);
    this.retryTimer = null;
  }
}
