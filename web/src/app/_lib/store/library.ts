// SPDX-License-Identifier: AGPL-3.0-or-later

import type { BoardBackground } from "../board/background";
import { createId } from "../createId";
import { movePlan } from "./librarySelection";
import type { BoardStore } from "./boards";
import type { AccountFiles } from "./files";
import type { LocalDb, Write } from "./local";
import type { Outbox } from "./outbox";
import type { NodePatch, NodeRow, Remote } from "./remote";

/**
 * The library — folders and the canvases in them — as rows of
 * `library_nodes` (supabase/README.md), kept on the device and changed
 * through the outbox, so it works offline.
 *
 * - Ids are uuids made here, so a canvas can be created and opened before
 *   the server has heard of it.
 * - Changes are per field (rename, move, reorder, delete); on the server the
 *   last one to arrive wins.
 * - Deleting is a soft delete (`deleted = true`): the item is in the Trash
 *   ("Recently deleted"), from where it can be restored for 30 days or
 *   deleted for good at once. The row and the board stay on the server until
 *   then. After 30 days it is purged — by the server's daily job
 *   (/api/maintenance/purge), and by any signed-in device as a fallback.
 * - Catching up is a full reload of the account's rows (the library is
 *   small), with this device's unsent changes put back on top.
 */

export type LibraryKind = "folder" | "canvas";

export type LibraryItem = {
  createdAt: number;
  id: string;
  kind: LibraryKind;
  name: string;
  /** The folder this sits in; null at the top level. */
  parentId: string | null;
  sortOrder: number;
};

/** Something in the Trash: a deleted item whose folder (if any) is not itself deleted. */
export type TrashItem = {
  /** When it was deleted (ms). */
  deletedAt: number;
  id: string;
  /** How many other items went with it (a folder's contents). */
  inside: number;
  kind: LibraryKind;
  name: string;
};

/** How long a deleted canvas stays in the trash before it is purged. */
export const TRASH_DAYS = 30;
const DAY_MS = 24 * 60 * 60 * 1000;
/** At most this many purges per reload; the rest wait for the next one. */
const PURGE_BATCH = 20;

const itemOf = (row: NodeRow): LibraryItem => ({
  createdAt: Date.parse(row.created_at) || 0,
  id: row.id,
  kind: row.kind,
  name: row.name,
  parentId: row.parent_id,
  sortOrder: row.sort_order,
});

export type LibraryDeps = {
  boards: BoardStore;
  db: LocalDb;
  files: AccountFiles;
  /** Whether the canvas is read-only on the free plan (it cannot be renamed). */
  isReadOnly?: (id: string) => boolean;
  onChange: () => void;
  /**
   * Told the rows of other owners that the server returned with the
   * account's own (folders and boards shared with it, spec/collaboration.md
   * §2.14): they never join this library.
   */
  onForeignRows?: (rows: NodeRow[]) => void;
  outbox: Outbox;
  /** The account's id: its rows are its library; new rows carry it as `owner_id`. */
  ownerId?: string;
  remote: Remote;
};

export class LibraryStore {
  /** Every row this device knows, deleted ones included. */
  private rows = new Map<string, NodeRow>();
  private itemsCache: LibraryItem[] = [];
  private trashCache: TrashItem[] = [];
  private refreshing: Promise<void> | null = null;
  /** The library has been loaded from the server at least once, ever. */
  synced = false;
  trashDays = TRASH_DAYS;

  constructor(private readonly deps: LibraryDeps) {}

  async load() {
    for (const { value } of await this.deps.db.all<NodeRow>("nodes")) this.rows.set(value.id, value);
    this.synced = (await this.deps.db.get<boolean>("meta", "librarySynced")) === true;
    this.publish();
  }

  private publish() {
    this.itemsCache = [...this.rows.values()].filter((row) => !row.deleted).map(itemOf);
    this.trashCache = [...this.rows.values()]
      .filter((row) => row.deleted && this.rows.get(row.parent_id ?? "")?.deleted !== true)
      .map((row) => ({
        deletedAt: Date.parse(row.deleted_at ?? row.updated_at) || 0,
        id: row.id,
        inside: this.below(row.id).size - 1,
        kind: row.kind,
        name: row.name,
      }))
      .sort((a, b) => b.deletedAt - a.deletedAt || (a.id < b.id ? -1 : 1));
    this.deps.onChange();
  }

  /** `id` and everything under it, deleted or not. */
  private below(id: string): Set<string> {
    const found = new Set([id]);
    for (let grew = true; grew; ) {
      grew = false;
      for (const row of this.rows.values()) {
        if (row.parent_id && found.has(row.parent_id) && !found.has(row.id)) {
          found.add(row.id);
          grew = true;
        }
      }
    }
    return found;
  }

  /** Every row this device knows, the Trash included (for the account export). */
  allRows(): NodeRow[] {
    return [...this.rows.values()];
  }

  /** The Trash, newest first. */
  getTrash = () => this.trashCache;

  /** How many canvases are not in the Trash (what a plan limit counts). */
  liveCanvases(): number {
    let count = 0;
    for (const item of this.itemsCache) if (item.kind === "canvas") count += 1;
    return count;
  }

  /** How many canvases restoring `id` would bring back. */
  canvasesIn(id: string): number {
    let count = 0;
    for (const member of this.below(id)) {
      const row = this.rows.get(member);
      if (row?.kind === "canvas" && row.deleted) count += 1;
    }
    return count;
  }

  /** Every live folder and canvas. */
  getItems = () => this.itemsCache;

  get(id: string): LibraryItem | null {
    const row = this.rows.get(id);
    return row && !row.deleted ? itemOf(row) : null;
  }

  isDeleted = (id: string): boolean => this.rows.get(id)?.deleted === true;

  private commit(writes: Write[]) {
    this.publish();
    void this.deps.db
      .write(writes)
      .then(() => this.deps.outbox.flush())
      .catch((error) => console.error("[library] save failed", error));
  }

  /**
   * Create a folder or canvas and return its id. **The single place a
   * canvas is created** — a plan limit or paywall check belongs here.
   */
  create(kind: LibraryKind, name: string, parentId: string | null, background?: BoardBackground | null): string {
    const id = createId();
    const now = new Date().toISOString();
    const last = this.itemsCache.reduce((max, item) => Math.max(max, item.sortOrder), 0);
    const row: NodeRow = {
      created_at: now,
      deleted: false,
      id,
      kind,
      name,
      ...(this.deps.ownerId ? { owner_id: this.deps.ownerId } : {}),
      parent_id: parentId,
      sort_order: last + 1,
      updated_at: now,
    };
    this.rows.set(id, row);
    this.commit([
      { key: id, store: "nodes", value: row },
      ...(kind === "canvas" ? [this.deps.boards.createWrite(id, background)] : []),
      ...this.deps.outbox.queue([
        { row, t: "node-insert" },
        ...(kind === "canvas" && background ? [this.deps.boards.backgroundPatch(id, background)] : []),
      ]),
    ]);
    return id;
  }

  /** Add a row as it is (the legacy import); an id already here is left alone. */
  importNode(row: NodeRow) {
    if (this.rows.has(row.id)) return;
    this.rows.set(row.id, row);
    this.commit([{ key: row.id, store: "nodes", value: row }, ...this.deps.outbox.queue([{ legacy: true, row, t: "node-insert" }])]);
  }

  /** Rename, move or reorder. */
  update(id: string, change: Partial<Pick<LibraryItem, "name" | "parentId" | "sortOrder">>) {
    const row = this.rows.get(id);
    if (!row || row.deleted) return;
    const patch: NodePatch = {};
    const locked = row.kind === "canvas" && this.deps.isReadOnly?.(id) === true;
    if (change.name !== undefined && change.name !== row.name && !locked) patch.name = change.name;
    if (change.parentId !== undefined && change.parentId !== row.parent_id) patch.parent_id = change.parentId;
    if (change.sortOrder !== undefined && change.sortOrder !== row.sort_order) patch.sort_order = change.sortOrder;
    if (Object.keys(patch).length === 0) return;
    const next = { ...row, ...patch, updated_at: new Date().toISOString() };
    this.rows.set(id, next);
    this.commit([
      { key: id, store: "nodes", value: next },
      ...this.deps.outbox.queue([{ id, patch, t: "node-update" }]),
    ]);
  }

  /** Move a canvas, or a folder with everything inside it, to the trash. */
  remove(id: string) {
    this.removeMany([id]);
  }

  /**
   * Move several items — each with everything inside it — to the trash as
   * one change: one local write, queued together in the outbox (spec §17.2
   * "Selecting several"). Returns every id it marked deleted, for
   * {@link undoRemove}.
   */
  removeMany(ids: readonly string[]): string[] {
    const writes: Write[] = [];
    const changed: string[] = [];
    const now = new Date().toISOString();
    for (const id of ids) {
      for (const doomedId of this.below(id)) {
        const row = this.rows.get(doomedId);
        if (!row || row.deleted) continue;
        const next = { ...row, deleted: true, deleted_at: now, updated_at: now };
        this.rows.set(doomedId, next);
        changed.push(doomedId);
        writes.push({ key: doomedId, store: "nodes", value: next });
        if (row.kind === "canvas") writes.push(this.deps.boards.dropWrite(doomedId));
        writes.push(...this.deps.outbox.queue([{ id: doomedId, patch: { deleted: true }, t: "node-update" }]));
      }
    }
    if (writes.length > 0) this.commit(writes);
    return changed;
  }

  /**
   * Undo of {@link removeMany}: exactly the items it deleted come back (not
   * what was already in the Trash before), as one change. An item whose
   * folder is gone comes back at the top level, as with Restore. The caller
   * checks the plan first ({@link canvasesAmong}): it is a restore.
   */
  undoRemove(ids: readonly string[]) {
    const writes: Write[] = [];
    const now = new Date().toISOString();
    const back = new Set(ids);
    for (const id of ids) {
      const row = this.rows.get(id);
      if (!row || !row.deleted) continue;
      const parent = row.parent_id ? this.rows.get(row.parent_id) : undefined;
      const orphaned = row.parent_id !== null && (!parent || (parent.deleted && !back.has(parent.id)));
      const patch: NodePatch = { deleted: false };
      if (orphaned) patch.parent_id = null;
      const next = { ...row, ...patch, deleted_at: null, updated_at: now };
      this.rows.set(id, next);
      writes.push({ key: id, store: "nodes", value: next });
      writes.push(...this.deps.outbox.queue([{ id, patch, t: "node-update" }]));
    }
    if (writes.length > 0) this.commit(writes);
  }

  /** How many of these ids are canvases in the Trash (what undoing a delete would bring back). */
  canvasesAmong(ids: readonly string[]): number {
    let count = 0;
    for (const id of ids) {
      const row = this.rows.get(id);
      if (row?.kind === "canvas" && row.deleted) count += 1;
    }
    return count;
  }

  /**
   * Move several items into `target` (a folder, or null for the top level)
   * as one change. Returns how many moved, or null when the move is refused
   * (a folder into itself or below it): nothing changes then.
   */
  moveMany(ids: readonly string[], target: string | null): number | null {
    const plan = movePlan(ids, target, this.itemsCache);
    if (plan === null) return null;
    const writes: Write[] = [];
    const now = new Date().toISOString();
    for (const id of plan) {
      const row = this.rows.get(id);
      if (!row || row.deleted || row.parent_id === target) continue;
      const patch: NodePatch = { parent_id: target };
      const next = { ...row, ...patch, updated_at: now };
      this.rows.set(id, next);
      writes.push({ key: id, store: "nodes", value: next });
      writes.push(...this.deps.outbox.queue([{ id, patch, t: "node-update" }]));
    }
    if (writes.length > 0) this.commit(writes);
    return plan.length;
  }

  /**
   * Take an item out of the Trash, with everything that was deleted inside
   * it. If the folder it sat in is gone, it comes back at the top level.
   * The boards are fetched again when they are next opened or shown.
   */
  restore(id: string) {
    const root = this.rows.get(id);
    if (!root || !root.deleted) return;
    const writes: Write[] = [];
    const now = new Date().toISOString();
    const parent = root.parent_id ? this.rows.get(root.parent_id) : undefined;
    const orphaned = root.parent_id !== null && (!parent || parent.deleted);
    for (const member of this.below(id)) {
      const row = this.rows.get(member);
      if (!row || !row.deleted) continue;
      const patch: NodePatch = { deleted: false };
      if (member === id && orphaned) patch.parent_id = null;
      const next = { ...row, ...patch, deleted_at: null, updated_at: now };
      this.rows.set(member, next);
      writes.push({ key: member, store: "nodes", value: next });
      writes.push(...this.deps.outbox.queue([{ id: member, patch, t: "node-update" }]));
    }
    if (writes.length > 0) this.commit(writes);
  }

  /** The server refused a restore (a plan limit): the item is in the Trash again. */
  undoRestore(id: string) {
    const row = this.rows.get(id);
    if (!row || row.deleted) return;
    const next = { ...row, deleted: true, deleted_at: row.updated_at };
    this.rows.set(id, next);
    this.commit([{ key: id, store: "nodes", value: next }]);
  }

  /**
   * Delete something in the Trash for good, now: on this device at once,
   * and on the server through the outbox — each canvas's files that nothing
   * else uses, then its row; folders after what was in them.
   */
  purgeNow(id: string) {
    const root = this.rows.get(id);
    if (!root || !root.deleted) return;
    const members = [...this.below(id)].map((member) => this.rows.get(member)!).filter(Boolean);
    const writes: Write[] = [];
    const depth = (row: NodeRow) => {
      let steps = 0;
      for (let at = row.parent_id; at && steps < 64; at = this.rows.get(at)?.parent_id ?? null) steps += 1;
      return steps;
    };
    // Canvases first, then folders from the deepest up.
    const ordered = [
      ...members.filter((row) => row.kind === "canvas"),
      ...members.filter((row) => row.kind === "folder").sort((a, b) => depth(b) - depth(a)),
    ];
    for (const row of ordered) {
      writes.push({ key: row.id, store: "nodes", value: undefined });
      if (row.kind === "canvas") writes.push(this.deps.boards.dropWrite(row.id));
      writes.push(...this.deps.outbox.queue([{ id: row.id, kind: row.kind, t: "node-purge" }]));
    }
    for (const row of members) this.rows.delete(row.id);
    this.commit(writes);
  }

  /** Delete everything in the Trash for good. */
  emptyTrash() {
    for (const item of [...this.trashCache]) this.purgeNow(item.id);
  }

  /** Reload the library from the server. Concurrent calls share one reload. */
  refresh(): Promise<void> {
    this.refreshing ??= this.reload().finally(() => {
      this.refreshing = null;
    });
    return this.refreshing;
  }

  private async reload() {
    const all = await this.deps.remote.listNodes();
    // Shared rows of other owners come back too (with their tombstones):
    // only the account's own rows are its library.
    const owner = this.deps.ownerId;
    const server = owner ? all.filter((row) => !row.owner_id || row.owner_id === owner) : all;
    if (owner) this.deps.onForeignRows?.(all.filter((row) => row.owner_id && row.owner_id !== owner));
    const next = new Map<string, NodeRow>(server.map((row) => [row.id, row]));
    // This device's unsent changes, put back on top of what the server has.
    for (const op of this.deps.outbox.pendingOps()) {
      if (op.t === "node-insert" && !next.has(op.row.id) && (!owner || !op.row.owner_id || op.row.owner_id === owner)) {
        next.set(op.row.id, op.row);
      }
      if (op.t === "node-update") {
        const row = next.get(op.id);
        if (row) next.set(op.id, { ...row, ...op.patch });
      }
      if (op.t === "node-purge") next.delete(op.id);
    }
    const writes: Write[] = [{ key: "librarySynced", store: "meta", value: true }];
    for (const [id, row] of next) {
      const old = this.rows.get(id);
      if (!old || JSON.stringify(old) !== JSON.stringify(row)) writes.push({ key: id, store: "nodes", value: row });
      // Deleted on another device: this device's copy of the board goes too.
      if (row.kind === "canvas" && row.deleted && old && !old.deleted) writes.push(this.deps.boards.dropWrite(id));
    }
    for (const [id, old] of this.rows) {
      if (next.has(id)) continue;
      writes.push({ key: id, store: "nodes", value: undefined });
      if (old.kind === "canvas") writes.push(this.deps.boards.dropWrite(id));
    }
    this.rows = next;
    this.synced = true;
    this.publish();
    await this.deps.db.write(writes);
    void this.purge(server).catch(() => {});
  }

  /**
   * Empty the trash of what has been in it for `trashDays`: a canvas's
   * files that nothing else uses are deleted from Storage, then its row
   * (which takes the board, its patches and its file rows with it). A
   * folder goes once nothing is left inside it.
   */
  async purge(rows: NodeRow[], now = Date.now()) {
    const cutoff = now - this.trashDays * DAY_MS;
    const old = rows.filter((row) => row.deleted && Date.parse(row.deleted_at ?? row.updated_at) <= cutoff);
    let done = 0;
    for (const row of old) {
      if (done >= PURGE_BATCH) return;
      if (row.kind === "folder" && rows.some((other) => other.parent_id === row.id)) continue;
      if (row.kind === "canvas") {
        const unused = await this.deps.remote.unusedBoardFiles(row.id, []);
        await this.deps.remote.removeFiles(unused.map((file) => file.path));
      }
      await this.deps.remote.deleteNode(row.id);
      done += 1;
    }
  }
}

/**
 * Where an item really sits. A parent that was deleted, or a loop two devices
 * made by moving folders into each other at once, puts it at the top level.
 */
export function resolveParent(item: LibraryItem, byId: Map<string, LibraryItem>): string | null {
  const seen = new Set<string>([item.id]);
  let parentId = item.parentId;
  while (parentId) {
    const parent = byId.get(parentId);
    if (!parent || parent.kind !== "folder" || seen.has(parentId)) return null;
    seen.add(parentId);
    parentId = parent.parentId;
  }
  return item.parentId;
}
